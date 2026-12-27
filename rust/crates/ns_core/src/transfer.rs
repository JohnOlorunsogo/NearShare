use crate::error::{EngineError, Result};
use crate::identity::DeviceId;
use crate::offer::{send_offer, validate_offer};
use crate::store::{Store, TransferDirection, TransferFileRecord, TransferRecord, TransferStatus};
use crate::transport::{recv_control, send_control};
use ns_proto::{
    CancelReason, Control, DATA_STREAM_HEADER_LEN, DataStreamHeader, FileMeta, RejectReason,
    decode_data_header, encode_data_header, sanitize_filename, sanitize_relative_path,
};
use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};
use tokio::fs::{File, OpenOptions};
use tokio::io::{AsyncReadExt, AsyncSeekExt, AsyncWriteExt, SeekFrom};
use tokio::sync::{Mutex, Notify, Semaphore, mpsc, oneshot};
use tokio::task::{JoinHandle, JoinSet};
use tracing::debug;
use uuid::Uuid;

/// Read/write streaming buffer size (256 KiB).
const IO_BUF_SIZE: usize = 256 * 1024;
/// Maximum number of files streamed in parallel over separate QUIC uni-streams.
const MAX_PARALLEL_FILES: usize = 4;
/// SQLite checkpoint interval per file (8 MiB).
const CHECKPOINT_INTERVAL_BYTES: u64 = 8 * 1024 * 1024;
/// Minimum interval between progress UI events.
const PROGRESS_THROTTLE: Duration = Duration::from_millis(100);
/// 15% duty-cycle pacing delay inserted per chunk when thermal throttling (> 42°C) is active.
const THERMAL_PACING_DELAY: Duration = Duration::from_millis(3);

/// Time allowed for the other side to read a last message before disconnecting.
const FLUSH_TIMEOUT: Duration = Duration::from_secs(2);
/// Time allowed for the sender to disconnect after hearing that all went well.
const CLOSE_TIMEOUT: Duration = Duration::from_secs(5);
/// Time allowed for the reason to arrive after the other side stopped a stream.
const REASON_TIMEOUT: Duration = Duration::from_secs(2);

/// Progress snapshot emitted periodically during an active transfer.
#[derive(Debug, Clone)]
pub struct ProgressUpdate {
    pub transfer_id: Uuid,
    pub bytes_done: u64,
    pub total_bytes: u64,
    pub files_done: u32,
    pub total_files: u32,
    pub speed_bps: u64,
}

/// Shared cancellation flag for an active transfer.
#[derive(Clone, Default)]
pub struct CancelToken {
    cancelled: Arc<AtomicBool>,
    notify: Arc<Notify>,
}

impl CancelToken {
    pub fn cancel(&self) {
        self.cancelled.store(true, Ordering::SeqCst);
        self.notify.notify_waiters();
    }

    pub fn is_cancelled(&self) -> bool {
        self.cancelled.load(Ordering::SeqCst)
    }

    pub async fn cancelled(&self) {
        // Register before checking, so a cancel() in between is not missed.
        let notified = self.notify.notified();
        if self.is_cancelled() {
            return;
        }
        notified.await;
    }
}

pub fn unix_now() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

/// Input source for sending a file or directory.
#[derive(Debug)]
pub enum SendSource {
    /// Regular file or directory on the local filesystem.
    Path(PathBuf),
    /// Detached Unix file descriptor (e.g. from Android `content://` `ParcelFileDescriptor`).
    #[cfg(unix)]
    RawFd {
        fd: std::os::fd::RawFd,
        name: String,
        size: u64,
        /// Path inside a shared folder, starting with the folder's own name.
        rel_path: Option<String>,
    },
}

/// Resolved single-file send item ready to stream.
pub enum ResolvedSendFile {
    Path(PathBuf),
    #[cfg(unix)]
    File(std::fs::File),
}

impl ResolvedSendFile {
    fn display_path(&self, fallback_name: &str) -> String {
        match self {
            Self::Path(p) => p.to_string_lossy().into_owned(),
            #[cfg(unix)]
            Self::File(_) => format!("fd://{fallback_name}"),
        }
    }

    async fn open_async(self) -> Result<File> {
        match self {
            Self::Path(p) => Ok(File::open(p).await?),
            #[cfg(unix)]
            Self::File(std_file) => Ok(File::from_std(std_file)),
        }
    }
}

/// Build `FileMeta` descriptors for a list of local files or directories.
/// Directories are walked recursively, preserving POSIX-style `rel_path`.
pub async fn build_file_metas(paths: &[PathBuf]) -> Result<Vec<(FileMeta, ResolvedSendFile)>> {
    let sources: Vec<SendSource> = paths.iter().cloned().map(SendSource::Path).collect();
    build_send_sources(sources).await
}

/// Build `FileMeta` descriptors from mixed `SendSource` entries (files, folders, or Unix FDs).
pub async fn build_send_sources(
    sources: Vec<SendSource>,
) -> Result<Vec<(FileMeta, ResolvedSendFile)>> {
    let mut out = Vec::new();
    let mut next_id: u32 = 0;

    for src in sources {
        match src {
            SendSource::Path(path) => {
                let meta = tokio::fs::symlink_metadata(&path).await?;
                if meta.is_file() {
                    let name = path
                        .file_name()
                        .and_then(|n| n.to_str())
                        .unwrap_or("unnamed")
                        .to_string();
                    out.push((
                        FileMeta {
                            id: next_id,
                            name,
                            size: meta.len(),
                            mime: None,
                            rel_path: None,
                        },
                        ResolvedSendFile::Path(path),
                    ));
                    next_id += 1;
                } else if meta.is_dir() {
                    let root_name = path
                        .file_name()
                        .and_then(|n| n.to_str())
                        .unwrap_or("folder")
                        .to_string();
                    collect_dir_recursive(&path, &root_name, &mut out, &mut next_id).await?;
                } else {
                    return Err(EngineError::Protocol(format!(
                        "unsupported file type (symlink/special): {}",
                        path.display()
                    )));
                }
            }
            #[cfg(unix)]
            SendSource::RawFd {
                fd,
                name,
                size,
                rel_path,
            } => {
                use std::os::fd::FromRawFd;
                // SAFETY: Caller transferred ownership of a detached valid FD.
                let std_file = unsafe { std::fs::File::from_raw_fd(fd) };
                let actual_size = std_file.metadata().map(|m| m.len()).unwrap_or(size);
                out.push((
                    FileMeta {
                        id: next_id,
                        name,
                        size: actual_size,
                        mime: None,
                        rel_path,
                    },
                    ResolvedSendFile::File(std_file),
                ));
                next_id += 1;
            }
        }
    }

    if out.is_empty() {
        return Err(EngineError::Protocol("no files to send".into()));
    }
    Ok(out)
}

async fn collect_dir_recursive(
    root: &Path,
    root_prefix: &str,
    out: &mut Vec<(FileMeta, ResolvedSendFile)>,
    next_id: &mut u32,
) -> Result<()> {
    let mut stack: Vec<(PathBuf, String)> = vec![(root.to_path_buf(), root_prefix.to_string())];
    while let Some((dir, prefix)) = stack.pop() {
        let mut rd = tokio::fs::read_dir(&dir).await?;
        let mut entries = Vec::new();
        while let Some(entry) = rd.next_entry().await? {
            entries.push(entry);
        }
        entries.sort_by_key(|e| e.file_name());

        for entry in entries {
            let file_type = entry.file_type().await?;
            if file_type.is_symlink() {
                continue;
            }
            let name = entry.file_name().to_string_lossy().into_owned();
            let rel = format!("{prefix}/{name}");
            let path = entry.path();
            if file_type.is_dir() {
                stack.push((path, rel));
            } else if file_type.is_file() {
                let meta = entry.metadata().await?;
                out.push((
                    FileMeta {
                        id: *next_id,
                        name,
                        size: meta.len(),
                        mime: None,
                        rel_path: Some(rel),
                    },
                    ResolvedSendFile::Path(path),
                ));
                *next_id += 1;
            }
        }
    }
    Ok(())
}

/// Receives progress snapshots.
pub type ProgressSink = Arc<dyn Fn(ProgressUpdate) + Send + Sync>;

/// A background task that ends when this is dropped, on every way out.
struct BackgroundTask(JoinHandle<()>);

impl BackgroundTask {
    fn spawn(task: impl Future<Output = ()> + Send + 'static) -> Self {
        Self(tokio::spawn(task))
    }

    /// End the task and wait until it is gone.
    async fn stop(mut self) {
        self.0.abort();
        let _ = (&mut self.0).await;
    }
}

impl Drop for BackgroundTask {
    fn drop(&mut self) {
        self.0.abort();
    }
}

/// Counters shared by the tasks of one transfer.
struct Progress {
    transfer_id: Uuid,
    total_bytes: u64,
    total_files: u32,
    /// Bytes that were already there from an earlier attempt.
    initial_bytes: u64,
    bytes_done: AtomicU64,
    files_done: AtomicU32,
    started: Instant,
    sink: ProgressSink,
}

impl Progress {
    fn emit(&self) {
        let bytes_done = self.bytes_done.load(Ordering::Relaxed);
        let elapsed = self.started.elapsed().as_secs_f64().max(0.001);
        let new_bytes = bytes_done.saturating_sub(self.initial_bytes);
        (self.sink)(ProgressUpdate {
            transfer_id: self.transfer_id,
            bytes_done,
            total_bytes: self.total_bytes,
            files_done: self.files_done.load(Ordering::Relaxed),
            total_files: self.total_files,
            speed_bps: (new_bytes as f64 / elapsed) as u64,
        });
    }

    /// Report regularly until the returned task is dropped.
    fn report(self: &Arc<Self>) -> BackgroundTask {
        let progress = self.clone();
        BackgroundTask::spawn(async move {
            let mut interval = tokio::time::interval(PROGRESS_THROTTLE);
            loop {
                interval.tick().await;
                progress.emit();
            }
        })
    }
}

/// What both directions of a transfer need.
pub struct TransferContext {
    pub conn: quinn::Connection,
    pub ctrl_send: quinn::SendStream,
    pub ctrl_recv: quinn::RecvStream,
    pub transfer_id: Uuid,
    pub peer_id: DeviceId,
    pub peer_name: String,
    pub store: Store,
    pub cancel: CancelToken,
    pub thermal_throttled: Arc<AtomicBool>,
    pub on_progress: ProgressSink,
}

/// Send a last message and give the other side time to read it, since dropping
/// the connection discards whatever has not arrived.
pub(crate) async fn send_last(send: &mut quinn::SendStream, msg: &Control) {
    if send_control(send, msg).await.is_ok() {
        let _ = send.finish();
        let _ = tokio::time::timeout(FLUSH_TIMEOUT, send.stopped()).await;
    }
}

/// The reason to give the other side for an error that happened here, or
/// `None` if it already knows or can no longer be told.
fn reason_for(err: &EngineError) -> Option<CancelReason> {
    match err {
        EngineError::Cancelled(_) => Some(CancelReason::UserCancelled),
        EngineError::HashMismatch { .. } => Some(CancelReason::HashMismatch),
        EngineError::Io(_) | EngineError::Database(_) => Some(CancelReason::IoError),
        EngineError::Protocol(_) | EngineError::Codec(_) => Some(CancelReason::ProtocolError),
        _ => None,
    }
}

/// How the receiver says a transfer ended.
enum Verdict {
    Received,
    Stopped(CancelReason),
    Lost,
}

/// Run the sender side of a file batch after `Hello` and (optional) SAS have completed.
/// Succeeds only once the receiver has confirmed that every file was saved.
pub async fn run_sender(
    ctx: TransferContext,
    files: Vec<(FileMeta, ResolvedSendFile)>,
) -> Result<()> {
    let TransferContext {
        conn,
        mut ctrl_send,
        mut ctrl_recv,
        transfer_id,
        peer_id,
        peer_name,
        store,
        cancel,
        thermal_throttled,
        on_progress,
    } = ctx;
    let metas: Vec<FileMeta> = files.iter().map(|(m, _)| m.clone()).collect();
    let total_bytes = validate_offer(&metas)?;

    // Persist outgoing transfer record (Pending -> InProgress after Accept).
    let earlier = store.get_transfer(transfer_id)?;
    store.create_transfer(&TransferRecord {
        id: transfer_id,
        peer_id,
        peer_name,
        direction: TransferDirection::Send,
        status: TransferStatus::Pending,
        created_at: earlier.map_or_else(unix_now, |e| e.created_at),
        finished_at: None,
        total_bytes,
        files: files
            .iter()
            .map(|(m, src)| TransferFileRecord {
                transfer_id,
                file_id: m.id,
                name: m.rel_path.clone().unwrap_or_else(|| m.name.clone()),
                size: m.size,
                path: src.display_path(&m.name),
                bytes_done: 0,
                blake3: None,
                status: TransferStatus::Pending,
            })
            .collect(),
    })?;

    send_offer(&mut ctrl_send, transfer_id, &metas).await?;

    // Wait for Accept / Reject / Cancel from receiver.
    let answer = tokio::select! {
        _ = cancel.cancelled() => {
            let reason = CancelReason::UserCancelled;
            send_last(&mut ctrl_send, &Control::Cancel { reason }).await;
            return Err(EngineError::Cancelled(reason));
        }
        msg = recv_control(&mut ctrl_recv) => msg?,
    };
    let (offsets, done): (HashMap<u32, u64>, HashSet<u32>) = match answer {
        Control::Accept { offsets, done } => {
            (offsets.into_iter().collect(), done.into_iter().collect())
        }
        Control::Reject { reason } => return Err(EngineError::Rejected(reason)),
        Control::Cancel { reason } => return Err(EngineError::from_peer(reason)),
        other => {
            return Err(EngineError::Protocol(format!(
                "expected Accept/Reject, got {other:?}"
            )));
        }
    };
    if let Some(m) = metas
        .iter()
        .find(|m| offsets.get(&m.id).is_some_and(|o| *o > m.size))
    {
        return Err(EngineError::Protocol(format!(
            "resume offset exceeds the size of {}",
            m.name
        )));
    }
    store.update_transfer_status(transfer_id, TransferStatus::InProgress, None)?;

    let already = |m: &FileMeta| {
        if done.contains(&m.id) {
            m.size
        } else {
            offsets.get(&m.id).copied().unwrap_or(0)
        }
    };
    let initial_bytes = metas.iter().map(already).sum();
    let progress = Arc::new(Progress {
        transfer_id,
        total_bytes,
        total_files: metas.len() as u32,
        initial_bytes,
        bytes_done: AtomicU64::new(initial_bytes),
        files_done: AtomicU32::new(0),
        started: Instant::now(),
        sink: on_progress,
    });
    let reporter = progress.report();

    // Ends the remaining files after a cancel on either side or a failed file.
    let stop = CancelToken::default();
    let _cancel_watch = {
        let (cancel, stop) = (cancel.clone(), stop.clone());
        BackgroundTask::spawn(async move {
            cancel.cancelled().await;
            stop.cancel();
        })
    };
    let (verdict_tx, mut verdict_rx) = oneshot::channel();
    let _verdict_watch = {
        let stop = stop.clone();
        BackgroundTask::spawn(async move {
            let verdict = loop {
                match recv_control(&mut ctrl_recv).await {
                    Ok(Control::Received) => break Verdict::Received,
                    Ok(Control::Cancel { reason }) => break Verdict::Stopped(reason),
                    Ok(other) => debug!(?other, "unexpected control frame while sending"),
                    Err(_) => break Verdict::Lost,
                }
            };
            if !matches!(verdict, Verdict::Received) {
                stop.cancel();
            }
            let _ = verdict_tx.send(verdict);
        })
    };

    let ctrl_send = Arc::new(Mutex::new(ctrl_send));
    let first_err = Arc::new(Mutex::new(None::<EngineError>));
    let sem = Arc::new(Semaphore::new(MAX_PARALLEL_FILES));
    let mut sending = JoinSet::new();

    for (meta, source) in files {
        if done.contains(&meta.id) {
            progress.files_done.fetch_add(1, Ordering::Relaxed);
            store.update_file_progress(
                transfer_id,
                meta.id,
                meta.size,
                TransferStatus::Completed,
                None,
            )?;
            continue;
        }
        let offset = offsets.get(&meta.id).copied().unwrap_or(0);
        let permit = tokio::select! {
            _ = stop.cancelled() => break,
            permit = sem.clone().acquire_owned() => permit.expect("semaphore open"),
        };
        let sender = FileSender {
            conn: conn.clone(),
            ctrl_send: ctrl_send.clone(),
            progress: progress.clone(),
            stop: stop.clone(),
            thermal_throttled: thermal_throttled.clone(),
        };
        let store = store.clone();
        let first_err = first_err.clone();
        sending.spawn(async move {
            let _permit = permit;
            let mut file_done = offset;
            match sender.send(&meta, source, &mut file_done).await {
                Ok(hash) => {
                    sender.progress.files_done.fetch_add(1, Ordering::Relaxed);
                    let _ = store.update_file_progress(
                        transfer_id,
                        meta.id,
                        meta.size,
                        TransferStatus::Completed,
                        Some(hash),
                    );
                }
                Err(e) => {
                    first_err.lock().await.get_or_insert(e);
                    sender.stop.cancel();
                    let _ = store.update_file_progress(
                        transfer_id,
                        meta.id,
                        file_done,
                        TransferStatus::Failed,
                        None,
                    );
                }
            }
        });
    }
    while let Some(joined) = sending.join_next().await {
        if let Err(e) = joined {
            let err = EngineError::Transport(format!("send task join: {e}"));
            first_err.lock().await.get_or_insert(err);
            stop.cancel();
        }
    }
    let mut ctrl_send = ctrl_send.lock().await;
    let failure = first_err.lock().await.take();

    let outcome = if cancel.is_cancelled() {
        Err(EngineError::Cancelled(CancelReason::UserCancelled))
    } else if stop.is_cancelled() {
        // A stream that broke is usually the other side stopping, and its
        // reason says more than the broken stream does.
        let local = failure.as_ref().is_some_and(|e| reason_for(e).is_some());
        let wait = if local {
            Duration::ZERO
        } else {
            REASON_TIMEOUT
        };
        match tokio::time::timeout(wait, &mut verdict_rx).await {
            Ok(Ok(Verdict::Stopped(reason))) => Err(EngineError::from_peer(reason)),
            _ if local => Err(failure.expect("checked above")),
            _ => Err(EngineError::Transport(
                "connection to the receiver was lost".into(),
            )),
        }
    } else {
        send_control(&mut ctrl_send, &Control::Complete).await?;
        tokio::select! {
            _ = cancel.cancelled() => Err(EngineError::Cancelled(CancelReason::UserCancelled)),
            verdict = &mut verdict_rx => match verdict {
                Ok(Verdict::Received) => Ok(()),
                Ok(Verdict::Stopped(reason)) => Err(EngineError::from_peer(reason)),
                _ => Err(EngineError::Transport(
                    "connection lost before the receiver confirmed the files".into(),
                )),
            },
        }
    };

    reporter.stop().await;
    match &outcome {
        Ok(()) => {
            progress.emit();
            store.update_transfer_status(
                transfer_id,
                TransferStatus::Completed,
                Some(unix_now()),
            )?;
            conn.close(0u32.into(), b"complete");
        }
        Err(e) => {
            if let Some(reason) = reason_for(e) {
                send_last(&mut ctrl_send, &Control::Cancel { reason }).await;
            }
        }
    }
    outcome
}

/// Everything needed to send one file of a batch.
struct FileSender {
    conn: quinn::Connection,
    ctrl_send: Arc<Mutex<quinn::SendStream>>,
    progress: Arc<Progress>,
    stop: CancelToken,
    thermal_throttled: Arc<AtomicBool>,
}

impl FileSender {
    /// Send `source` from `done` onwards, moving `done` along.
    async fn send(
        &self,
        meta: &FileMeta,
        source: ResolvedSendFile,
        done: &mut u64,
    ) -> Result<[u8; 32]> {
        let mut file = source.open_async().await?;
        let mut hasher = blake3::Hasher::new();
        let mut buf = vec![0u8; IO_BUF_SIZE];

        // Hash what the receiver already has, so that `FileDone` carries the
        // digest of the whole file.
        let offset = *done;
        let mut hashed = 0;
        while hashed < offset {
            if self.stop.is_cancelled() {
                return Err(stopped());
            }
            hashed += read_part(&mut file, &mut buf, offset - hashed, meta, &mut hasher).await?;
        }

        let mut uni = tokio::select! {
            _ = self.stop.cancelled() => return Err(stopped()),
            uni = self.conn.open_uni() => {
                uni.map_err(|e| EngineError::Transport(format!("open uni stream: {e}")))?
            }
        };
        let streamed = tokio::select! {
            _ = self.stop.cancelled() => Err(stopped()),
            res = self.stream(meta, &mut file, &mut uni, &mut buf, &mut hasher, done) => res,
        };
        if let Err(e) = streamed {
            // Dropping the stream would end it as if the file were complete.
            let _ = uni.reset(1u32.into());
            return Err(e);
        }

        let digest = *hasher.finalize().as_bytes();
        let msg = Control::FileDone {
            file_id: meta.id,
            blake3: digest,
        };
        send_control(&mut *self.ctrl_send.lock().await, &msg).await?;
        Ok(digest)
    }

    async fn stream(
        &self,
        meta: &FileMeta,
        file: &mut File,
        uni: &mut quinn::SendStream,
        buf: &mut [u8],
        hasher: &mut blake3::Hasher,
        done: &mut u64,
    ) -> Result<()> {
        let hdr = encode_data_header(DataStreamHeader {
            file_id: meta.id,
            offset: *done,
        });
        uni.write_all(&hdr)
            .await
            .map_err(|e| EngineError::Transport(format!("write data header: {e}")))?;
        while *done < meta.size {
            let n = read_part(file, buf, meta.size - *done, meta, hasher).await?;
            uni.write_all(&buf[..n as usize])
                .await
                .map_err(|e| EngineError::Transport(format!("write data chunk: {e}")))?;
            *done += n;
            self.progress.bytes_done.fetch_add(n, Ordering::Relaxed);
            if self.thermal_throttled.load(Ordering::Relaxed) {
                tokio::time::sleep(THERMAL_PACING_DELAY).await;
            }
        }
        uni.finish()
            .map_err(|e| EngineError::Transport(format!("finish uni stream: {e}")))?;
        match uni.stopped().await {
            Ok(None) => Ok(()),
            Ok(Some(_)) => Err(EngineError::Transport(
                "the receiver stopped reading".into(),
            )),
            Err(e) => Err(EngineError::Transport(format!("finish uni stream: {e}"))),
        }
    }
}

/// Reported by files that end because another one failed or a user cancelled.
fn stopped() -> EngineError {
    EngineError::Transport("stopped with the rest of the transfer".into())
}

/// Read and hash up to `left` bytes of a file that must still have them.
async fn read_part(
    file: &mut File,
    buf: &mut [u8],
    left: u64,
    meta: &FileMeta,
    hasher: &mut blake3::Hasher,
) -> Result<u64> {
    let want = usize::try_from(left).unwrap_or(usize::MAX).min(buf.len());
    let n = file.read(&mut buf[..want]).await?;
    if n == 0 {
        return Err(EngineError::Io(std::io::Error::new(
            std::io::ErrorKind::UnexpectedEof,
            format!("file changed while sending: {}", meta.name),
        )));
    }
    hasher.update(&buf[..n]);
    Ok(n as u64)
}

/// A file being received.
struct RecvFile {
    meta: FileMeta,
    dir: PathBuf,
    safe_name: String,
    part_path: PathBuf,
    offset: u64,
    /// Whether a stream for this file has arrived.
    started: AtomicBool,
    /// Digest of the received data, or why it could not be received.
    outcome: Mutex<Option<std::result::Result<[u8; 32], String>>>,
    finished: Notify,
}

/// What is already here, and what is still needed, for an offer.
struct ReceivePlan {
    files: HashMap<u32, Arc<RecvFile>>,
    records: Vec<TransferFileRecord>,
    offsets: Vec<(u32, u64)>,
    done: Vec<u32>,
    initial_bytes: u64,
    created_at: i64,
}

/// Work out what an earlier attempt at this transfer left behind.
async fn plan_receive(
    transfer_id: Uuid,
    files: Vec<FileMeta>,
    download_dir: &Path,
    store: &Store,
) -> Result<ReceivePlan> {
    let earlier = store.get_transfer(transfer_id)?;
    let created_at = earlier.as_ref().map_or_else(unix_now, |e| e.created_at);
    let earlier: HashMap<u32, TransferFileRecord> = earlier
        .into_iter()
        .flat_map(|t| t.files)
        .map(|f| (f.file_id, f))
        .collect();
    let mut plan = ReceivePlan {
        files: HashMap::with_capacity(files.len()),
        records: Vec::with_capacity(files.len()),
        offsets: Vec::new(),
        done: Vec::new(),
        initial_bytes: 0,
        created_at,
    };

    for meta in files {
        let (dir, safe_name, display_name) = if let Some(ref rel) = meta.rel_path {
            let segments = sanitize_relative_path(rel);
            let (leaf, folders) = match segments.split_last() {
                Some((leaf, folders)) => (leaf.clone(), folders),
                None => ("unnamed".into(), &[][..]),
            };
            let dir = folders
                .iter()
                .fold(download_dir.to_path_buf(), |d, s| d.join(s));
            (dir, leaf, segments.join("/"))
        } else {
            let safe = sanitize_filename(&meta.name);
            (download_dir.to_path_buf(), safe.clone(), safe)
        };
        let part_path = part_path(&dir, transfer_id, meta.id, &safe_name);
        let mut record = TransferFileRecord {
            transfer_id,
            file_id: meta.id,
            name: display_name,
            size: meta.size,
            // Only the folder is certain until the file is saved.
            path: dir.join(&safe_name).to_string_lossy().into_owned(),
            bytes_done: 0,
            blake3: None,
            status: TransferStatus::InProgress,
        };

        // File IDs only mean the same file if the sender still has the same
        // files, so check the rest too.
        let earlier = earlier
            .get(&meta.id)
            .filter(|f| f.name == record.name && f.size == record.size);
        if let Some(saved) = earlier.filter(|f| f.status == TransferStatus::Completed)
            && file_len(Path::new(&saved.path)).await == Some(meta.size)
        {
            plan.initial_bytes += meta.size;
            plan.done.push(meta.id);
            plan.records.push(saved.clone());
            continue;
        }
        let offset = match earlier {
            Some(_) => file_len(&part_path)
                .await
                .filter(|len| *len <= meta.size)
                .unwrap_or(0),
            None => 0,
        };
        if offset > 0 {
            plan.initial_bytes += offset;
            plan.offsets.push((meta.id, offset));
            record.bytes_done = offset;
        }
        plan.records.push(record);
        plan.files.insert(
            meta.id,
            Arc::new(RecvFile {
                meta,
                dir,
                safe_name,
                part_path,
                offset,
                started: AtomicBool::new(false),
                outcome: Mutex::new(None),
                finished: Notify::new(),
            }),
        );
    }
    Ok(plan)
}

async fn file_len(path: &Path) -> Option<u64> {
    let meta = tokio::fs::metadata(path).await.ok()?;
    meta.is_file().then_some(meta.len())
}

/// Run the receiver side of a file batch after `Offer` has been accepted by the user.
/// `files` must have passed [`validate_offer`].
pub async fn run_receiver(
    ctx: TransferContext,
    files: Vec<FileMeta>,
    download_dir: PathBuf,
) -> Result<()> {
    let TransferContext {
        conn,
        mut ctrl_send,
        mut ctrl_recv,
        transfer_id,
        peer_id,
        peer_name,
        store,
        cancel,
        thermal_throttled,
        on_progress,
    } = ctx;
    let total_bytes = validate_offer(&files)?;
    let total_files = files.len() as u32;
    let plan = plan_receive(transfer_id, files, &download_dir, &store).await?;
    store.create_transfer(&TransferRecord {
        id: transfer_id,
        peer_id,
        peer_name,
        direction: TransferDirection::Receive,
        status: TransferStatus::InProgress,
        created_at: plan.created_at,
        finished_at: None,
        total_bytes,
        files: plan.records,
    })?;

    tokio::fs::create_dir_all(&download_dir).await?;
    let needed = total_bytes - plan.initial_bytes;
    if let Ok(available) = fs4::available_space(&download_dir)
        && available < needed
    {
        let reason = RejectReason::InsufficientStorage;
        send_last(&mut ctrl_send, &Control::Reject { reason }).await;
        return Err(EngineError::InsufficientStorage { needed, available });
    }

    let progress = Arc::new(Progress {
        transfer_id,
        total_bytes,
        total_files,
        initial_bytes: plan.initial_bytes,
        bytes_done: AtomicU64::new(plan.initial_bytes),
        files_done: AtomicU32::new(plan.done.len() as u32),
        started: Instant::now(),
        sink: on_progress,
    });
    let files = Arc::new(plan.files);
    let accept = Control::Accept {
        offsets: plan.offsets,
        done: plan.done,
    };
    let reporter = progress.report();
    let (failure_tx, failures) = mpsc::channel(1);
    let streams = StreamReceiver {
        conn: conn.clone(),
        transfer_id,
        files: files.clone(),
        store: store.clone(),
        progress: progress.clone(),
        thermal_throttled,
        failures: failure_tx,
    };
    let streams = BackgroundTask::spawn(streams.run());

    let outcome = async {
        for dir in files.values().map(|f| &f.dir).collect::<HashSet<_>>() {
            tokio::fs::create_dir_all(dir).await?;
        }
        send_control(&mut ctrl_send, &accept).await?;
        receive_files(
            &conn,
            &mut ctrl_recv,
            &files,
            &store,
            &cancel,
            &progress,
            failures,
        )
        .await
    }
    .await;
    reporter.stop().await;
    streams.stop().await;

    match outcome {
        Ok(()) => {
            progress.emit();
            store.update_transfer_status(
                transfer_id,
                TransferStatus::Completed,
                Some(unix_now()),
            )?;
            if send_control(&mut ctrl_send, &Control::Received)
                .await
                .is_ok()
            {
                let _ = ctrl_send.finish();
                let _ = tokio::time::timeout(CLOSE_TIMEOUT, conn.closed()).await;
            }
            conn.close(0u32.into(), b"complete");
            Ok(())
        }
        Err(e) => {
            if let Some(reason) = reason_for(&e) {
                send_last(&mut ctrl_send, &Control::Cancel { reason }).await;
            }
            if matches!(e, EngineError::Cancelled(_)) {
                // Nobody resumes a cancelled transfer.
                for file in files.values() {
                    let _ = tokio::fs::remove_file(&file.part_path).await;
                }
            }
            Err(e)
        }
    }
}

/// Verify and save files as the sender finishes them, until it says it is done.
async fn receive_files(
    conn: &quinn::Connection,
    ctrl_recv: &mut quinn::RecvStream,
    files: &HashMap<u32, Arc<RecvFile>>,
    store: &Store,
    cancel: &CancelToken,
    progress: &Progress,
    mut failures: mpsc::Receiver<EngineError>,
) -> Result<()> {
    let transfer_id = progress.transfer_id;
    let mut saved: HashSet<u32> = HashSet::with_capacity(files.len());
    loop {
        let msg = tokio::select! {
            _ = cancel.cancelled() => {
                return Err(EngineError::Cancelled(CancelReason::UserCancelled));
            }
            Some(e) = failures.recv() => return Err(e),
            msg = recv_control(ctrl_recv) => msg?,
        };
        let (file_id, expected) = match msg {
            Control::FileDone { file_id, blake3 } => (file_id, blake3),
            Control::Complete if saved.len() == files.len() => return Ok(()),
            Control::Cancel { reason } => return Err(EngineError::from_peer(reason)),
            other => {
                return Err(EngineError::Protocol(format!(
                    "unexpected control frame with {}/{} files received: {other:?}",
                    saved.len(),
                    files.len()
                )));
            }
        };
        let Some(file) = files.get(&file_id).filter(|_| saved.insert(file_id)) else {
            return Err(EngineError::Protocol(format!(
                "unexpected FileDone for file_id {file_id}"
            )));
        };

        let received = tokio::select! {
            _ = cancel.cancelled() => {
                return Err(EngineError::Cancelled(CancelReason::UserCancelled));
            }
            Some(e) = failures.recv() => return Err(e),
            res = file.wait() => res.map_err(EngineError::Transport)?,
            _ = conn.closed() => {
                return Err(EngineError::Transport("connection to the sender was lost".into()));
            }
        };
        if received != expected {
            let _ = tokio::fs::remove_file(&file.part_path).await;
            store.update_file_progress(transfer_id, file_id, 0, TransferStatus::Failed, None)?;
            return Err(EngineError::HashMismatch { file_id });
        }

        let path = publish(&file.part_path, &file.dir, &file.safe_name).await?;
        store.set_file_path(transfer_id, file_id, &path)?;
        store.update_file_progress(
            transfer_id,
            file_id,
            file.meta.size,
            TransferStatus::Completed,
            Some(expected),
        )?;
        progress.files_done.fetch_add(1, Ordering::Relaxed);
    }
}

impl RecvFile {
    /// Wait until the file's stream has ended.
    async fn wait(&self) -> std::result::Result<[u8; 32], String> {
        loop {
            // Register before checking, so a stream ending in between is not missed.
            let finished = self.finished.notified();
            tokio::pin!(finished);
            finished.as_mut().enable();
            if let Some(outcome) = self.outcome.lock().await.clone() {
                return outcome;
            }
            finished.await;
        }
    }
}

/// Receives the data streams of a transfer.
#[derive(Clone)]
struct StreamReceiver {
    conn: quinn::Connection,
    transfer_id: Uuid,
    files: Arc<HashMap<u32, Arc<RecvFile>>>,
    store: Store,
    progress: Arc<Progress>,
    thermal_throttled: Arc<AtomicBool>,
    /// Reports what must end the transfer without waiting for `FileDone`.
    failures: mpsc::Sender<EngineError>,
}

impl StreamReceiver {
    /// Accept streams until the connection ends. Dropping this drops them all.
    async fn run(self) {
        let mut streams = JoinSet::new();
        loop {
            tokio::select! {
                uni = self.conn.accept_uni() => match uni {
                    Ok(uni) => { streams.spawn(self.clone().receive(uni)); }
                    Err(_) => break,
                },
                Some(_) = streams.join_next() => {}
            }
        }
        while streams.join_next().await.is_some() {}
    }

    async fn receive(self, mut uni: quinn::RecvStream) {
        let file = match self.identify(&mut uni).await {
            Ok(file) => file,
            Err(e) => return self.fail(&mut uni, e).await,
        };
        let result = self.store_data(&file, &mut uni).await;
        let outcome = match &result {
            Ok(digest) => Ok(*digest),
            Err(e) => Err(e.to_string()),
        };
        *file.outcome.lock().await = Some(outcome);
        file.finished.notify_waiters();
        if let Err(e) = result {
            self.fail(&mut uni, e).await;
        }
    }

    async fn fail(&self, uni: &mut quinn::RecvStream, err: EngineError) {
        debug!(error = %err, "uni stream receive ended with error");
        let _ = uni.stop(1u32.into());
        // A broken stream is explained by a `Cancel` or the lost connection.
        if !matches!(err, EngineError::Transport(_)) {
            let _ = self.failures.try_send(err);
        }
    }

    /// Find out which file a stream carries, allowing each only once.
    async fn identify(&self, uni: &mut quinn::RecvStream) -> Result<Arc<RecvFile>> {
        let mut bytes = [0u8; DATA_STREAM_HEADER_LEN];
        uni.read_exact(&mut bytes)
            .await
            .map_err(|e| EngineError::Transport(format!("read data header: {e}")))?;
        let hdr = decode_data_header(&bytes);
        let file = self
            .files
            .get(&hdr.file_id)
            .filter(|f| f.offset == hdr.offset && !f.started.swap(true, Ordering::Relaxed));
        file.cloned().ok_or_else(|| {
            EngineError::Protocol(format!(
                "unexpected data stream for file_id {} at {}",
                hdr.file_id, hdr.offset
            ))
        })
    }

    async fn store_data(&self, file: &RecvFile, uni: &mut quinn::RecvStream) -> Result<[u8; 32]> {
        let size = file.meta.size;
        let mut hasher = blake3::Hasher::new();
        let mut buf = vec![0u8; IO_BUF_SIZE];
        let mut out = OpenOptions::new()
            .create(true)
            .read(true)
            .write(true)
            .truncate(file.offset == 0)
            .open(&file.part_path)
            .await?;
        out.set_len(file.offset).await?;
        let mut hashed = 0;
        while hashed < file.offset {
            hashed += read_part(
                &mut out,
                &mut buf,
                file.offset - hashed,
                &file.meta,
                &mut hasher,
            )
            .await?;
        }
        out.seek(SeekFrom::Start(file.offset)).await?;

        let mut received = file.offset;
        let mut since_checkpoint: u64 = 0;
        while let Some(n) = uni
            .read(&mut buf)
            .await
            .map_err(|e| EngineError::Transport(format!("read data chunk: {e}")))?
        {
            if n as u64 > size - received {
                return Err(EngineError::Protocol(format!(
                    "more data than the {size} bytes offered for {}",
                    file.meta.name
                )));
            }
            hasher.update(&buf[..n]);
            out.write_all(&buf[..n]).await?;
            received += n as u64;
            since_checkpoint += n as u64;
            self.progress
                .bytes_done
                .fetch_add(n as u64, Ordering::Relaxed);
            if self.thermal_throttled.load(Ordering::Relaxed) {
                tokio::time::sleep(THERMAL_PACING_DELAY).await;
            }
            if since_checkpoint >= CHECKPOINT_INTERVAL_BYTES {
                out.flush().await?;
                self.checkpoint(file, received);
                since_checkpoint = 0;
            }
        }
        if received != size {
            return Err(EngineError::Protocol(format!(
                "{} ended after {received} of {size} bytes",
                file.meta.name
            )));
        }
        out.flush().await?;
        self.checkpoint(file, received);
        Ok(*hasher.finalize().as_bytes())
    }

    fn checkpoint(&self, file: &RecvFile, received: u64) {
        let _ = self.store.update_file_progress(
            self.transfer_id,
            file.meta.id,
            received,
            TransferStatus::InProgress,
            None,
        );
    }
}

/// Where the unfinished data of a file being received is kept.
fn part_path(dir: &Path, transfer_id: Uuid, file_id: u32, safe_name: &str) -> PathBuf {
    dir.join(format!(".{transfer_id}.{file_id}.{safe_name}.nspart"))
}

/// Delete what failed or cancelled transfers from more than a day ago left
/// behind. Newer ones can still be resumed.
pub(crate) async fn remove_stale_parts(store: &Store) -> Result<()> {
    const KEEP_SECS: i64 = 24 * 60 * 60;
    let cutoff = unix_now() - KEEP_SECS;
    for t in store.list_history(1000)? {
        let ended = matches!(t.status, TransferStatus::Cancelled | TransferStatus::Failed);
        if t.direction != TransferDirection::Receive || !ended || t.created_at > cutoff {
            continue;
        }
        remove_parts(&t).await;
    }
    Ok(())
}

/// Delete the unfinished data of a transfer that was being received.
async fn remove_parts(t: &TransferRecord) {
    for f in t
        .files
        .iter()
        .filter(|f| f.status != TransferStatus::Completed)
    {
        let Some(dir) = Path::new(&f.path).parent() else {
            continue;
        };
        let safe_name = f.name.rsplit('/').next().unwrap_or(&f.name);
        let _ = tokio::fs::remove_file(part_path(dir, t.id, f.file_id, safe_name)).await;
    }
}

/// Forget transfers that have ended, with what they left unfinished. Received
/// files stay where they are.
pub(crate) async fn clear_history(store: &Store) -> Result<()> {
    let ended = [TransferStatus::Cancelled, TransferStatus::Failed];
    for t in store.list_history(u32::MAX)? {
        if t.direction == TransferDirection::Receive && ended.contains(&t.status) {
            remove_parts(&t).await;
        }
    }
    store.clear_history()
}

/// Move a verified file to a free name in `dir` (e.g. `photo (1).jpg`).
///
/// The name is reserved by creating it, which also holds against files that
/// arrive at the same time and disks that ignore case.
async fn publish(part: &Path, dir: &Path, filename: &str) -> Result<PathBuf> {
    let path = Path::new(filename);
    let stem = path
        .file_stem()
        .and_then(|s| s.to_str())
        .unwrap_or(filename);
    let ext = path
        .extension()
        .and_then(|e| e.to_str())
        .map(|e| format!(".{e}"))
        .unwrap_or_default();
    let mut target = dir.join(filename);
    for n in 1u32.. {
        match OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&target)
            .await
        {
            Ok(_) => break,
            // Windows reports an existing folder as a permission problem.
            Err(e)
                if e.kind() == std::io::ErrorKind::AlreadyExists
                    || tokio::fs::symlink_metadata(&target).await.is_ok() =>
            {
                target = if n < 10_000 {
                    dir.join(format!("{stem} ({n}){ext}"))
                } else {
                    dir.join(format!("{}{ext}", Uuid::new_v4()))
                };
            }
            Err(e) => return Err(e.into()),
        }
    }
    if let Err(e) = tokio::fs::rename(part, &target).await {
        let _ = tokio::fs::remove_file(&target).await;
        return Err(e.into());
    }
    Ok(target)
}
