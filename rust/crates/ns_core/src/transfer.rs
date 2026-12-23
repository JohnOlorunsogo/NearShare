use crate::error::{EngineError, Result};
use crate::identity::DeviceId;
use crate::store::{
    Store, TransferDirection, TransferFileRecord, TransferRecord, TransferStatus,
};
use crate::transport::{recv_control, send_control};
use ns_proto::{
    CancelReason, Control, DATA_STREAM_HEADER_LEN, DataStreamHeader, FileMeta, RejectReason,
    decode_data_header, encode_data_header, sanitize_filename, sanitize_relative_path,
};
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};
use tokio::fs::{File, OpenOptions};
use tokio::io::{AsyncReadExt, AsyncSeekExt, AsyncWriteExt, SeekFrom};
use tokio::sync::{Mutex, Notify, Semaphore};
use tracing::{debug, warn};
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

/// Run the sender side of a file batch after `Hello` and (optional) SAS have completed.
#[allow(clippy::too_many_arguments)]
pub async fn run_sender<F>(
    conn: quinn::Connection,
    mut ctrl_send: quinn::SendStream,
    mut ctrl_recv: quinn::RecvStream,
    transfer_id: Uuid,
    peer_id: DeviceId,
    peer_name: String,
    files: Vec<(FileMeta, ResolvedSendFile)>,
    store: Store,
    cancel: CancelToken,
    thermal_throttled: Arc<AtomicBool>,
    on_progress: F,
) -> Result<()>
where
    F: Fn(ProgressUpdate) + Send + Sync + 'static,
{
    let total_bytes: u64 = files.iter().map(|(m, _)| m.size).sum();
    let total_files = files.len() as u32;
    let metas: Vec<FileMeta> = files.iter().map(|(m, _)| m.clone()).collect();

    // Persist outgoing transfer record (Pending -> InProgress after Accept).
    let record = TransferRecord {
        id: transfer_id,
        peer_id: peer_id.clone(),
        peer_name: peer_name.clone(),
        direction: TransferDirection::Send,
        status: TransferStatus::Pending,
        created_at: unix_now(),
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
    };
    store.create_transfer(&record)?;

    send_control(
        &mut ctrl_send,
        &Control::Offer {
            transfer_id,
            files: metas,
        },
    )
    .await?;

    // Wait for Accept / Reject / Cancel from receiver.
    let offsets_map: HashMap<u32, u64> = tokio::select! {
        _ = cancel.cancelled() => {
            let _ = send_control(&mut ctrl_send, &Control::Cancel { reason: CancelReason::UserCancelled }).await;
            store.update_transfer_status(transfer_id, TransferStatus::Cancelled, Some(unix_now()))?;
            return Err(EngineError::Cancelled(CancelReason::UserCancelled));
        }
        msg = recv_control(&mut ctrl_recv) => {
            match msg? {
                Control::Accept { offsets } => offsets.into_iter().collect(),
                Control::Reject { reason } => {
                    store.update_transfer_status(transfer_id, TransferStatus::Rejected, Some(unix_now()))?;
                    return Err(EngineError::Rejected(reason));
                }
                Control::Cancel { reason } => {
                    store.update_transfer_status(transfer_id, TransferStatus::Cancelled, Some(unix_now()))?;
                    return Err(EngineError::Cancelled(reason));
                }
                other => {
                    return Err(EngineError::Protocol(format!("expected Accept/Reject, got {other:?}")));
                }
            }
        }
    };

    store.update_transfer_status(transfer_id, TransferStatus::InProgress, None)?;

    // Account for already-resumed bytes in initial progress.
    let initial_done: u64 = files
        .iter()
        .map(|(m, _)| offsets_map.get(&m.id).copied().unwrap_or(0).min(m.size))
        .sum();
    let bytes_done = Arc::new(AtomicU64::new(initial_done));
    let files_done = Arc::new(AtomicU32::new(0));
    let start_time = Instant::now();
    let on_progress = Arc::new(on_progress);

    // Background progress ticker.
    let progress_cancel = cancel.clone();
    let progress_done = Arc::new(AtomicBool::new(false));
    let progress_task = {
        let bytes_done = bytes_done.clone();
        let files_done = files_done.clone();
        let on_progress = on_progress.clone();
        let progress_done = progress_done.clone();
        tokio::spawn(async move {
            let mut interval = tokio::time::interval(PROGRESS_THROTTLE);
            while !progress_done.load(Ordering::Relaxed) && !progress_cancel.is_cancelled() {
                interval.tick().await;
                let done = bytes_done.load(Ordering::Relaxed);
                let elapsed = start_time.elapsed().as_secs_f64().max(0.001);
                let transferred_this_session = done.saturating_sub(initial_done);
                let speed_bps = (transferred_this_session as f64 / elapsed) as u64;
                on_progress(ProgressUpdate {
                    transfer_id,
                    bytes_done: done,
                    total_bytes,
                    files_done: files_done.load(Ordering::Relaxed),
                    total_files,
                    speed_bps,
                });
            }
        })
    };

    // Listen for remote Cancel while streaming.
    let remote_cancel = cancel.clone();
    let remote_cancel_reason: Arc<Mutex<Option<CancelReason>>> = Arc::new(Mutex::new(None));
    let cancel_watch = {
        let remote_cancel_reason = remote_cancel_reason.clone();
        tokio::spawn(async move {
            while let Ok(msg) = recv_control(&mut ctrl_recv).await {
                if let Control::Cancel { reason } = msg {
                    *remote_cancel_reason.lock().await = Some(reason);
                    remote_cancel.cancel();
                    break;
                }
            }
        })
    };

    let ctrl_send = Arc::new(Mutex::new(ctrl_send));
    let sem = Arc::new(Semaphore::new(MAX_PARALLEL_FILES));
    let mut handles = Vec::with_capacity(files.len());

    for (meta, source) in files {
        let offset = offsets_map.get(&meta.id).copied().unwrap_or(0).min(meta.size);
        let permit = sem.clone().acquire_owned().await.expect("semaphore open");
        let conn = conn.clone();
        let ctrl_send = ctrl_send.clone();
        let store = store.clone();
        let cancel = cancel.clone();
        let bytes_done = bytes_done.clone();
        let files_done = files_done.clone();
        let thermal_throttled = thermal_throttled.clone();

        handles.push(tokio::spawn(async move {
            let _permit = permit;
            let res = send_single_file(
                &conn,
                &ctrl_send,
                transfer_id,
                &meta,
                source,
                offset,
                &bytes_done,
                &cancel,
                &thermal_throttled,
            )
            .await;
            match res {
                Ok(hash) => {
                    files_done.fetch_add(1, Ordering::Relaxed);
                    let _ = store.update_file_progress(
                        transfer_id,
                        meta.id,
                        meta.size,
                        TransferStatus::Completed,
                        Some(hash),
                    );
                    Ok(())
                }
                Err(e) => {
                    let _ = store.update_file_progress(
                        transfer_id,
                        meta.id,
                        bytes_done.load(Ordering::Relaxed).min(meta.size),
                        TransferStatus::Failed,
                        None,
                    );
                    Err(e)
                }
            }
        }));
    }

    let mut first_err: Option<EngineError> = None;
    for h in handles {
        match h.await {
            Ok(Ok(())) => {}
            Ok(Err(e)) => {
                if first_err.is_none() {
                    first_err = Some(e);
                }
            }
            Err(e) => {
                if first_err.is_none() {
                    first_err = Some(EngineError::Transport(format!("send task join: {e}")));
                }
            }
        }
    }

    progress_done.store(true, Ordering::Relaxed);
    progress_task.abort();
    cancel_watch.abort();

    if let Some(reason) = *remote_cancel_reason.lock().await {
        store.update_transfer_status(transfer_id, TransferStatus::Cancelled, Some(unix_now()))?;
        return Err(EngineError::Cancelled(reason));
    }

    if cancel.is_cancelled() {
        let mut guard = ctrl_send.lock().await;
        let _ = send_control(
            &mut guard,
            &Control::Cancel {
                reason: CancelReason::UserCancelled,
            },
        )
        .await;
        store.update_transfer_status(transfer_id, TransferStatus::Cancelled, Some(unix_now()))?;
        return Err(EngineError::Cancelled(CancelReason::UserCancelled));
    }

    if let Some(err) = first_err {
        store.update_transfer_status(transfer_id, TransferStatus::Failed, Some(unix_now()))?;
        return Err(err);
    }

    // All files sent + FileDone emitted; send Complete and finish control stream.
    {
        let mut guard = ctrl_send.lock().await;
        send_control(&mut guard, &Control::Complete).await?;
        let _ = guard.finish();
    }

    // Final 100% progress emit.
    let elapsed = start_time.elapsed().as_secs_f64().max(0.001);
    let speed_bps = (total_bytes.saturating_sub(initial_done) as f64 / elapsed) as u64;
    on_progress(ProgressUpdate {
        transfer_id,
        bytes_done: total_bytes,
        total_bytes,
        files_done: total_files,
        total_files,
        speed_bps,
    });

    store.update_transfer_status(transfer_id, TransferStatus::Completed, Some(unix_now()))?;
    // Allow peer to finish reading Complete before connection drops.
    let _ = tokio::time::timeout(Duration::from_secs(2), conn.closed()).await;
    Ok(())
}

#[allow(clippy::too_many_arguments)]
async fn send_single_file(
    conn: &quinn::Connection,
    ctrl_send: &Arc<Mutex<quinn::SendStream>>,
    _transfer_id: Uuid,
    meta: &FileMeta,
    source: ResolvedSendFile,
    offset: u64,
    total_bytes_done: &Arc<AtomicU64>,
    cancel: &CancelToken,
    thermal_throttled: &Arc<AtomicBool>,
) -> Result<[u8; 32]> {
    let mut file = source.open_async().await?;
    let mut hasher = blake3::Hasher::new();
    let mut buf = vec![0u8; IO_BUF_SIZE];

    // If resuming from offset > 0, hash the prefix [0..offset] locally so FileDone
    // carries the authentic full-file BLAKE3 digest.
    if offset > 0 {
        let mut remaining = offset;
        while remaining > 0 {
            if cancel.is_cancelled() {
                return Err(EngineError::Cancelled(CancelReason::UserCancelled));
            }
            let to_read = (remaining as usize).min(buf.len());
            let n = file.read(&mut buf[..to_read]).await?;
            if n == 0 {
                return Err(EngineError::Protocol(format!(
                    "resume offset {offset} exceeds file length for {}",
                    meta.name
                )));
            }
            hasher.update(&buf[..n]);
            remaining -= n as u64;
        }
    }

    let mut uni = conn
        .open_uni()
        .await
        .map_err(|e| EngineError::Transport(format!("open uni stream: {e}")))?;
    let hdr = encode_data_header(DataStreamHeader {
        file_id: meta.id,
        offset,
    });
    uni.write_all(&hdr)
        .await
        .map_err(|e| EngineError::Transport(format!("write data header: {e}")))?;

    loop {
        if cancel.is_cancelled() {
            let _ = uni.reset(1u32.into());
            return Err(EngineError::Cancelled(CancelReason::UserCancelled));
        }
        let n = file.read(&mut buf).await?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
        uni.write_all(&buf[..n])
            .await
            .map_err(|e| EngineError::Transport(format!("write data chunk: {e}")))?;
        total_bytes_done.fetch_add(n as u64, Ordering::Relaxed);
        if thermal_throttled.load(Ordering::Relaxed) {
            tokio::time::sleep(THERMAL_PACING_DELAY).await;
        }
    }

    uni.finish()
        .map_err(|e| EngineError::Transport(format!("finish uni stream: {e}")))?;
    let _ = uni.stopped().await;

    let digest: [u8; 32] = *hasher.finalize().as_bytes();
    let mut guard = ctrl_send.lock().await;
    send_control(
        &mut guard,
        &Control::FileDone {
            file_id: meta.id,
            blake3: digest,
        },
    )
    .await?;
    Ok(digest)
}

/// Internal state for a single file being received.
struct RecvFileState {
    meta: FileMeta,
    part_path: PathBuf,
    final_path: PathBuf,
    expected_offset: u64,
    computed_hash: Mutex<Option<[u8; 32]>>,
    error: Mutex<Option<String>>,
    done_notify: Notify,
}

/// Run the receiver side of a file batch after `Offer` has been accepted by the user.
#[allow(clippy::too_many_arguments)]
pub async fn run_receiver<F>(
    conn: quinn::Connection,
    mut ctrl_send: quinn::SendStream,
    mut ctrl_recv: quinn::RecvStream,
    transfer_id: Uuid,
    peer_id: DeviceId,
    peer_name: String,
    files: Vec<FileMeta>,
    download_dir: PathBuf,
    store: Store,
    cancel: CancelToken,
    thermal_throttled: Arc<AtomicBool>,
    on_progress: F,
) -> Result<()>
where
    F: Fn(ProgressUpdate) + Send + Sync + 'static,
{
    tokio::fs::create_dir_all(&download_dir).await?;

    // Check available disk space before accepting.
    let total_bytes: u64 = files.iter().map(|f| f.size).sum();
    if let Ok(avail) = fs4::available_space(&download_dir) {
        if avail < total_bytes {
            let _ = send_control(
                &mut ctrl_send,
                &Control::Reject {
                    reason: RejectReason::InsufficientStorage,
                },
            )
            .await;
            return Err(EngineError::InsufficientStorage {
                needed: total_bytes,
                available: avail,
            });
        }
    }

    // Determine resume offsets from any existing `.nspart` files for this transfer_id.
    let existing = store.get_transfer(transfer_id)?;
    let mut offsets: Vec<(u32, u64)> = Vec::with_capacity(files.len());
    let mut file_states: HashMap<u32, Arc<RecvFileState>> = HashMap::new();
    let mut db_files: Vec<TransferFileRecord> = Vec::with_capacity(files.len());
    let mut initial_done: u64 = 0;

    for meta in &files {
        let (target_dir, safe_name, display_name) = if let Some(ref rel) = meta.rel_path {
            let segments = sanitize_relative_path(rel);
            let leaf = segments.last().cloned().unwrap_or_else(|| "unnamed".into());
            let mut sub_dir = download_dir.clone();
            for seg in &segments[..segments.len().saturating_sub(1)] {
                sub_dir.push(seg);
            }
            tokio::fs::create_dir_all(&sub_dir).await?;
            (sub_dir, leaf, segments.join("/"))
        } else {
            let safe = sanitize_filename(&meta.name);
            (download_dir.clone(), safe.clone(), safe)
        };

        let part_path = part_path(&target_dir, transfer_id, meta.id, &safe_name);
        let final_path = unique_destination_path(&target_dir, &safe_name);

        let resume_offset = if let Some(ref prev) = existing {
            let prev_file = prev.files.iter().find(|f| f.file_id == meta.id);
            if prev_file.is_some() && part_path.exists() {
                tokio::fs::metadata(&part_path)
                    .await
                    .map(|m| m.len().min(meta.size))
                    .unwrap_or(0)
            } else {
                0
            }
        } else {
            0
        };

        initial_done += resume_offset;
        offsets.push((meta.id, resume_offset));

        db_files.push(TransferFileRecord {
            transfer_id,
            file_id: meta.id,
            name: display_name,
            size: meta.size,
            path: final_path.to_string_lossy().into_owned(),
            bytes_done: resume_offset,
            blake3: None,
            status: TransferStatus::InProgress,
        });

        file_states.insert(
            meta.id,
            Arc::new(RecvFileState {
                meta: meta.clone(),
                part_path,
                final_path,
                expected_offset: resume_offset,
                computed_hash: Mutex::new(None),
                error: Mutex::new(None),
                done_notify: Notify::new(),
            }),
        );
    }

    let record = TransferRecord {
        id: transfer_id,
        peer_id,
        peer_name,
        direction: TransferDirection::Receive,
        status: TransferStatus::InProgress,
        created_at: existing.map(|e| e.created_at).unwrap_or_else(unix_now),
        finished_at: None,
        total_bytes,
        files: db_files,
    };
    store.create_transfer(&record)?;

    send_control(&mut ctrl_send, &Control::Accept { offsets }).await?;

    let total_files = files.len() as u32;
    let bytes_done = Arc::new(AtomicU64::new(initial_done));
    let files_done = Arc::new(AtomicU32::new(0));
    let start_time = Instant::now();
    let on_progress = Arc::new(on_progress);
    let progress_done = Arc::new(AtomicBool::new(false));

    let progress_task = {
        let bytes_done = bytes_done.clone();
        let files_done = files_done.clone();
        let on_progress = on_progress.clone();
        let progress_done = progress_done.clone();
        let cancel = cancel.clone();
        tokio::spawn(async move {
            let mut interval = tokio::time::interval(PROGRESS_THROTTLE);
            while !progress_done.load(Ordering::Relaxed) && !cancel.is_cancelled() {
                interval.tick().await;
                let done = bytes_done.load(Ordering::Relaxed);
                let elapsed = start_time.elapsed().as_secs_f64().max(0.001);
                let speed_bps = (done.saturating_sub(initial_done) as f64 / elapsed) as u64;
                on_progress(ProgressUpdate {
                    transfer_id,
                    bytes_done: done,
                    total_bytes,
                    files_done: files_done.load(Ordering::Relaxed),
                    total_files,
                    speed_bps,
                });
            }
        })
    };

    // Spawn accept loop for incoming file uni-streams.
    let file_states = Arc::new(file_states);
    let uni_task = {
        let conn = conn.clone();
        let file_states = file_states.clone();
        let store = store.clone();
        let bytes_done = bytes_done.clone();
        let cancel = cancel.clone();
        let thermal_throttled = thermal_throttled.clone();
        tokio::spawn(async move {
            loop {
                let uni = tokio::select! {
                    _ = cancel.cancelled() => break,
                    res = conn.accept_uni() => match res {
                        Ok(s) => s,
                        Err(_) => break,
                    }
                };
                let file_states = file_states.clone();
                let store = store.clone();
                let bytes_done = bytes_done.clone();
                let cancel = cancel.clone();
                let thermal_throttled = thermal_throttled.clone();
                tokio::spawn(async move {
                    if let Err(e) = receive_single_stream(
                        uni,
                        transfer_id,
                        &file_states,
                        &store,
                        &bytes_done,
                        &cancel,
                        &thermal_throttled,
                    )
                    .await
                    {
                        debug!(error = %e, "uni stream receive ended with error");
                    }
                });
            }
        })
    };

    // Read control messages (`FileDone`, `Complete`, `Cancel`).
    let mut verified_count: u32 = 0;
    let outcome: Result<()> = loop {
        let msg = tokio::select! {
            _ = cancel.cancelled() => {
                let _ = send_control(&mut ctrl_send, &Control::Cancel { reason: CancelReason::UserCancelled }).await;
                break Err(EngineError::Cancelled(CancelReason::UserCancelled));
            }
            res = recv_control(&mut ctrl_recv) => match res {
                Ok(m) => m,
                Err(e) => break Err(e),
            }
        };

        match msg {
            Control::FileDone { file_id, blake3 } => {
                let Some(state) = file_states.get(&file_id) else {
                    break Err(EngineError::Protocol(format!(
                        "FileDone for unknown file_id {file_id}"
                    )));
                };

                // Wait for the uni-stream for this file to finish writing and hashing.
                loop {
                    // Register before checking, so a stream finishing in between
                    // does not leave this loop waiting forever.
                    let notified = state.done_notify.notified();
                    if state.computed_hash.lock().await.is_some()
                        || state.error.lock().await.is_some()
                    {
                        break;
                    }
                    tokio::select! {
                        _ = cancel.cancelled() => break,
                        _ = notified => {}
                    }
                }

                if let Some(err_msg) = state.error.lock().await.clone() {
                    break Err(EngineError::Transport(err_msg));
                }
                let Some(computed) = *state.computed_hash.lock().await else {
                    break Err(EngineError::Cancelled(CancelReason::UserCancelled));
                };

                if computed != blake3 {
                    let _ = tokio::fs::remove_file(&state.part_path).await;
                    let _ = store.update_file_progress(
                        transfer_id,
                        file_id,
                        0,
                        TransferStatus::Failed,
                        None,
                    );
                    let _ = send_control(
                        &mut ctrl_send,
                        &Control::Cancel {
                            reason: CancelReason::HashMismatch,
                        },
                    )
                    .await;
                    break Err(EngineError::HashMismatch { file_id });
                }

                // Atomically rename verified part file to its final destination.
                tokio::fs::rename(&state.part_path, &state.final_path).await?;
                store.update_file_progress(
                    transfer_id,
                    file_id,
                    state.meta.size,
                    TransferStatus::Completed,
                    Some(blake3),
                )?;
                verified_count += 1;
                files_done.store(verified_count, Ordering::Relaxed);
            }
            Control::Complete => {
                if verified_count != total_files {
                    break Err(EngineError::Protocol(format!(
                        "Complete received with {verified_count}/{total_files} files verified"
                    )));
                }
                break Ok(());
            }
            Control::Cancel { reason } => {
                cancel.cancel();
                break Err(EngineError::Cancelled(reason));
            }
            other => {
                warn!(?other, "unexpected control frame during receive");
                break Err(EngineError::Protocol(format!(
                    "unexpected control frame: {other:?}"
                )));
            }
        }
    };

    progress_done.store(true, Ordering::Relaxed);
    progress_task.abort();
    uni_task.abort();

    match outcome {
        Ok(()) => {
            let elapsed = start_time.elapsed().as_secs_f64().max(0.001);
            let speed_bps = (total_bytes.saturating_sub(initial_done) as f64 / elapsed) as u64;
            on_progress(ProgressUpdate {
                transfer_id,
                bytes_done: total_bytes,
                total_bytes,
                files_done: total_files,
                total_files,
                speed_bps,
            });
            store.update_transfer_status(transfer_id, TransferStatus::Completed, Some(unix_now()))?;
            let _ = ctrl_send.finish();
            conn.close(0u32.into(), b"complete");
            Ok(())
        }
        Err(e) => {
            let status = match e {
                EngineError::Cancelled(_) => TransferStatus::Cancelled,
                _ => TransferStatus::Failed,
            };
            let _ = store.update_transfer_status(transfer_id, status, Some(unix_now()));
            if status == TransferStatus::Cancelled {
                // Nobody resumes a cancelled transfer.
                for state in file_states.values() {
                    let _ = tokio::fs::remove_file(&state.part_path).await;
                }
            }
            Err(e)
        }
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
        for f in t.files.iter().filter(|f| f.status != TransferStatus::Completed) {
            let Some(dir) = Path::new(&f.path).parent() else { continue };
            let safe_name = f.name.rsplit('/').next().unwrap_or(&f.name);
            let _ = tokio::fs::remove_file(part_path(dir, t.id, f.file_id, safe_name)).await;
        }
    }
    Ok(())
}

async fn receive_single_stream(
    mut uni: quinn::RecvStream,
    transfer_id: Uuid,
    file_states: &HashMap<u32, Arc<RecvFileState>>,
    store: &Store,
    total_bytes_done: &Arc<AtomicU64>,
    cancel: &CancelToken,
    thermal_throttled: &Arc<AtomicBool>,
) -> Result<()> {
    let mut hdr_bytes = [0u8; DATA_STREAM_HEADER_LEN];
    uni.read_exact(&mut hdr_bytes)
        .await
        .map_err(|e| EngineError::Transport(format!("read data header: {e}")))?;
    let hdr = decode_data_header(&hdr_bytes);

    let Some(state) = file_states.get(&hdr.file_id) else {
        return Err(EngineError::Protocol(format!(
            "data stream for unknown file_id {}",
            hdr.file_id
        )));
    };

    let result = async {
        let mut hasher = blake3::Hasher::new();
        let mut buf = vec![0u8; IO_BUF_SIZE];

        let mut file = if hdr.offset > 0 && hdr.offset == state.expected_offset {
            let mut f = OpenOptions::new()
                .read(true)
                .write(true)
                .open(&state.part_path)
                .await?;
            f.set_len(hdr.offset).await?;
            f.seek(SeekFrom::Start(0)).await?;
            let mut remaining = hdr.offset;
            while remaining > 0 {
                let to_read = (remaining as usize).min(buf.len());
                let n = f.read(&mut buf[..to_read]).await?;
                if n == 0 {
                    return Err(EngineError::Protocol(
                        "partial file shorter than resume offset".into(),
                    ));
                }
                hasher.update(&buf[..n]);
                remaining -= n as u64;
            }
            f.seek(SeekFrom::Start(hdr.offset)).await?;
            f
        } else {
            OpenOptions::new()
                .create(true)
                .write(true)
                .truncate(true)
                .open(&state.part_path)
                .await?
        };

        let mut file_bytes: u64 = hdr.offset;
        let mut since_checkpoint: u64 = 0;

        loop {
            if cancel.is_cancelled() {
                return Err(EngineError::Cancelled(CancelReason::UserCancelled));
            }
            match uni
                .read(&mut buf)
                .await
                .map_err(|e| EngineError::Transport(format!("read data chunk: {e}")))?
            {
                Some(0) => continue,
                Some(n) => {
                    hasher.update(&buf[..n]);
                    file.write_all(&buf[..n]).await?;
                    file_bytes += n as u64;
                    since_checkpoint += n as u64;
                    total_bytes_done.fetch_add(n as u64, Ordering::Relaxed);
                    if thermal_throttled.load(Ordering::Relaxed) {
                        tokio::time::sleep(THERMAL_PACING_DELAY).await;
                    }

                    if since_checkpoint >= CHECKPOINT_INTERVAL_BYTES {
                        file.flush().await?;
                        let _ = store.update_file_progress(
                            transfer_id,
                            hdr.file_id,
                            file_bytes,
                            TransferStatus::InProgress,
                            None,
                        );
                        since_checkpoint = 0;
                    }
                }
                None => break,
            }
        }

        file.flush().await?;
        let _ = store.update_file_progress(
            transfer_id,
            hdr.file_id,
            file_bytes,
            TransferStatus::InProgress,
            None,
        );
        Ok::<[u8; 32], EngineError>(*hasher.finalize().as_bytes())
    }
    .await;

    match result {
        Ok(digest) => {
            *state.computed_hash.lock().await = Some(digest);
            state.done_notify.notify_waiters();
            Ok(())
        }
        Err(e) => {
            *state.error.lock().await = Some(e.to_string());
            state.done_notify.notify_waiters();
            Err(e)
        }
    }
}

/// Choose a non-colliding destination path inside `dir` (e.g. `photo (1).jpg`).
fn unique_destination_path(dir: &Path, filename: &str) -> PathBuf {
    let candidate = dir.join(filename);
    if !candidate.exists() {
        return candidate;
    }
    let path = Path::new(filename);
    let stem = path
        .file_stem()
        .and_then(|s| s.to_str())
        .unwrap_or(filename);
    let ext = path.extension().and_then(|e| e.to_str());

    for n in 1u32..10_000 {
        let next_name = match ext {
            Some(e) => format!("{stem} ({n}).{e}"),
            None => format!("{stem} ({n})"),
        };
        let next = dir.join(next_name);
        if !next.exists() {
            return next;
        }
    }
    dir.join(format!("{}_{filename}", Uuid::new_v4()))
}
