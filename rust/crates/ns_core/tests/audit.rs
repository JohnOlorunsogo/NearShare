//! Transfers and trust when something goes wrong, or when the other device does
//! not follow the protocol.

use ns_core::offer::send_offer;
use ns_core::transport::{recv_control, send_control};
use ns_core::*;
use ns_proto::*;
use std::net::{Ipv4Addr, SocketAddr};
use std::path::{Path, PathBuf};
use std::time::Duration;
use tempfile::TempDir;
use tokio::sync::broadcast;
use uuid::Uuid;

type Events = broadcast::Receiver<EngineEvent>;

async fn engine_in(dir: &Path, seed: u8, auto_accept: bool) -> Engine {
    Engine::start(EngineConfig {
        seed: [seed; 32],
        device_name: format!("dev{seed}"),
        device_model: "test".into(),
        data_dir: dir.join("data"),
        download_dir: dir.join("dl"),
        enable_mdns: false,
        auto_accept_trusted: auto_accept,
        bind_port: 0,
    })
    .await
    .unwrap()
}

async fn engine(seed: u8, auto_accept: bool) -> (TempDir, Engine) {
    let dir = TempDir::new().unwrap();
    let engine = engine_in(dir.path(), seed, auto_accept).await;
    (dir, engine)
}

fn store(dir: &TempDir) -> Store {
    Store::open(&dir.path().join("data/near_share.db")).unwrap()
}

fn trust(dir: &TempDir, pubkey: [u8; 32]) {
    store(dir)
        .upsert_device(&KnownDevice {
            id: DeviceId::from_pubkey(&pubkey),
            pubkey,
            name: "peer".into(),
            model: "test".into(),
            trusted: true,
            last_seen: 1,
        })
        .unwrap();
}

fn loopback(port: u16) -> SocketAddr {
    SocketAddr::from((Ipv4Addr::LOCALHOST, port))
}

fn announced(id: DeviceId, pubkey: [u8; 32], port: u16) -> DiscoveredPeer {
    DiscoveredPeer {
        id,
        pubkey,
        name: "peer".into(),
        model: "test".into(),
        addrs: vec![loopback(port)],
        trusted: false,
    }
}

async fn introduce(a: &Engine, b: &Engine) {
    a.push_external_peer(announced(
        b.device_id().clone(),
        b.public_key_bytes(),
        b.local_port(),
    ));
    tokio::time::sleep(Duration::from_millis(150)).await;
}

/// Two engines that trust each other and accept without asking.
async fn trusted_pair(seed: u8) -> (TempDir, Engine, TempDir, Engine) {
    let (da, a) = engine(seed, true).await;
    let (db, b) = engine(seed + 1, true).await;
    trust(&da, b.public_key_bytes());
    trust(&db, a.public_key_bytes());
    introduce(&a, &b).await;
    (da, a, db, b)
}

async fn wait_for<T>(rx: &mut Events, mut pick: impl FnMut(EngineEvent) -> Option<T>) -> T {
    tokio::time::timeout(Duration::from_secs(60), async {
        loop {
            match rx.recv().await {
                Ok(event) => {
                    if let Some(found) = pick(event) {
                        return found;
                    }
                }
                Err(broadcast::error::RecvError::Lagged(_)) => {}
                Err(e) => panic!("{e}"),
            }
        }
    })
    .await
    .expect("the expected event did not arrive")
}

async fn finished(rx: &mut Events) -> (TransferStatus, String) {
    wait_for(rx, |e| match e {
        EngineEvent::TransferFinished { status, error, .. } => {
            Some((status, error.unwrap_or_default()))
        }
        _ => None,
    })
    .await
}

async fn code_prompt(rx: &mut Events) -> Uuid {
    wait_for(rx, |e| match e {
        EngineEvent::SasRequired { session_id, .. } => Some(session_id),
        _ => None,
    })
    .await
}

fn names_in(dir: &Path) -> Vec<String> {
    let mut names: Vec<_> = std::fs::read_dir(dir)
        .unwrap()
        .map(|e| e.unwrap().file_name().into_string().unwrap())
        .collect();
    names.sort();
    names
}

/// A device driven by hand, to say things the engine never would.
struct Raw {
    conn: quinn::Connection,
    send: quinn::SendStream,
    recv: quinn::RecvStream,
    _transport: Transport,
}

fn hello(id: &Identity) -> Control {
    Control::Hello {
        proto: PROTOCOL_VERSION,
        device: DeviceInfo {
            id: id.device_id().to_string(),
            name: "raw".into(),
            model: "test".into(),
        },
        trusts_peer: Some(true),
    }
}

impl Raw {
    async fn try_connect(id: &Identity, to: &Engine) -> Result<Self> {
        let transport = Transport::bind(id, 0)?;
        let conn = transport
            .connect_any(&[loopback(to.local_port())], "x.nearshare.local")
            .await?;
        let (mut send, mut recv) = conn.open_bi().await.unwrap();
        send_control(&mut send, &hello(id)).await?;
        recv_control(&mut recv).await?;
        Ok(Self {
            conn,
            send,
            recv,
            _transport: transport,
        })
    }

    async fn connect(id: &Identity, to: &Engine) -> Self {
        Self::try_connect(id, to).await.unwrap()
    }

    async fn say(&mut self, msg: Control) {
        send_control(&mut self.send, &msg).await.unwrap();
    }

    async fn hear(&mut self) -> Result<Control> {
        tokio::time::timeout(Duration::from_secs(10), recv_control(&mut self.recv))
            .await
            .expect("no reply")
    }

    async fn offer(&mut self, id: Uuid, files: &[(&str, u64)]) -> Result<Control> {
        let files: Vec<_> = (0..).zip(files).map(|(i, (n, s))| meta(i, n, *s)).collect();
        send_offer(&mut self.send, id, &files).await.unwrap();
        self.hear().await
    }

    async fn stream(&self, file_id: u32, offset: u64, data: &[u8]) {
        let mut uni = self.conn.open_uni().await.unwrap();
        let header = encode_data_header(DataStreamHeader { file_id, offset });
        uni.write_all(&header).await.unwrap();
        // The other side may stop reading at any point.
        if uni.write_all(data).await.is_ok() {
            let _ = uni.finish();
            let _ = uni.stopped().await;
        }
    }

    async fn file_done(&mut self, file_id: u32, data: &[u8]) {
        let blake3 = *blake3::hash(data).as_bytes();
        let _ = send_control(&mut self.send, &Control::FileDone { file_id, blake3 }).await;
    }
}

fn meta(id: u32, name: &str, size: u64) -> FileMeta {
    FileMeta {
        id,
        name: name.into(),
        size,
        mime: None,
        rel_path: None,
    }
}

/// An engine and a device it trusts that is driven by hand.
async fn raw_sender(seed: u8) -> (TempDir, Engine, Identity) {
    let (dir, engine) = engine(seed, true).await;
    let id = Identity::from_seed([seed + 1; 32]).unwrap();
    trust(&dir, id.public_key_bytes());
    (dir, engine, id)
}

#[tokio::test]
async fn files_with_the_same_name_all_survive() {
    let (da, a, db, b) = trusted_pair(1).await;
    let mut paths = vec![];
    for (folder, name) in [
        ("one", "photo.jpg"),
        ("two", "photo.jpg"),
        ("three", "Photo.JPG"),
    ] {
        let dir = da.path().join(folder);
        std::fs::create_dir(&dir).unwrap();
        std::fs::write(dir.join(name), folder).unwrap();
        paths.push(dir.join(name));
    }
    let mut rx = b.subscribe();
    a.send(b.device_id().clone(), paths).await.unwrap();
    assert_eq!(finished(&mut rx).await.0, TransferStatus::Completed);

    let dl = db.path().join("dl");
    let mut contents: Vec<_> = names_in(&dl)
        .iter()
        .map(|n| std::fs::read_to_string(dl.join(n)).unwrap())
        .collect();
    contents.sort();
    assert_eq!(contents, ["one", "three", "two"]);
    // History points at the names that were really used.
    for file in &b.history(1).unwrap()[0].files {
        assert!(Path::new(&file.path).is_file(), "{}", file.path);
    }
}

#[tokio::test]
async fn an_offer_limits_what_is_written() {
    let (dir, b, id) = raw_sender(3).await;
    let mut rx = b.subscribe();
    let mut raw = Raw::connect(&id, &b).await;
    let reply = raw.offer(Uuid::new_v4(), &[("tiny", 1)]).await;
    assert!(matches!(reply, Ok(Control::Accept { .. })));
    let data = vec![7u8; 20 << 20];
    raw.stream(0, 0, &data).await;
    raw.file_done(0, &data).await;

    let (status, error) = finished(&mut rx).await;
    assert_eq!(status, TransferStatus::Failed, "{error}");
    for name in names_in(&dir.path().join("dl")) {
        let len = std::fs::metadata(dir.path().join("dl").join(&name))
            .unwrap()
            .len();
        assert!(len <= 1, "{name} has {len} bytes");
    }
}

#[tokio::test]
async fn short_repeated_and_misplaced_streams_fail_the_transfer() {
    let (dir, b, id) = raw_sender(5).await;
    let streams: [&[(u64, &[u8])]; 3] =
        [&[(0, b"ab")], &[(0, b"abcd"), (0, b"abcd")], &[(2, b"cd")]];
    for parts in streams {
        let mut rx = b.subscribe();
        let mut raw = Raw::connect(&id, &b).await;
        raw.offer(Uuid::new_v4(), &[("f", 4)]).await.unwrap();
        for (offset, data) in parts {
            raw.stream(0, *offset, data).await;
        }
        let (status, error) = finished(&mut rx).await;
        assert_eq!(status, TransferStatus::Failed, "{error}");
        assert!(matches!(
            raw.hear().await,
            Ok(Control::Cancel {
                reason: CancelReason::ProtocolError
            })
        ));
    }
    assert!(!dir.path().join("dl/f").exists());
}

#[tokio::test]
async fn impossible_sizes_are_refused() {
    let (_dir, b, id) = raw_sender(7).await;
    let mut raw = Raw::connect(&id, &b).await;
    raw.say(Control::Offer {
        transfer_id: Uuid::new_v4(),
        file_count: 2,
        total_bytes: 1,
    })
    .await;
    let files = vec![meta(0, "a", u64::MAX), meta(1, "b", 2)];
    raw.say(Control::OfferFiles { files }).await;
    assert!(matches!(raw.hear().await, Ok(Control::Cancel { .. })));
}

#[tokio::test]
async fn revoked_trust_stays_revoked() {
    let (_dir, b, id) = raw_sender(9).await;
    let mut raw = Raw::connect(&id, &b).await; // held open after hello
    b.set_trusted(id.device_id(), false).await.unwrap();
    let reply = raw.offer(Uuid::new_v4(), &[("a", 1)]).await;
    assert!(matches!(reply, Ok(Control::Cancel { .. })), "{reply:?}");
    assert!(!b.devices().unwrap()[0].trusted);
}

/// The two sides of a code comparison, up to where both prompts are open.
struct Codes {
    a: (TempDir, Engine, Events, Uuid),
    b: (TempDir, Engine, Events, Uuid),
}

async fn comparing_codes(seed: u8) -> Codes {
    let (da, a) = engine(seed, false).await;
    let (db, b) = engine(seed + 1, false).await;
    introduce(&a, &b).await;
    let file = da.path().join("f");
    std::fs::write(&file, b"x").unwrap();
    let (mut ra, mut rb) = (a.subscribe(), b.subscribe());
    a.send(b.device_id().clone(), vec![file]).await.unwrap();
    let sb = code_prompt(&mut rb).await;
    let sa = code_prompt(&mut ra).await;
    Codes {
        a: (da, a, ra, sa),
        b: (db, b, rb, sb),
    }
}

fn trusts_anyone(engine: &Engine) -> bool {
    engine.devices().unwrap().iter().any(|d| d.trusted)
}

#[tokio::test]
async fn a_code_rejected_by_the_receiver_closes_the_senders_prompt() {
    let Codes { a, b } = comparing_codes(11).await;
    let (_da, a, mut ra, sa) = a;
    let (_db, b, _rb, sb) = b;
    b.confirm_sas(sb, false, false).await.unwrap();
    let (status, error) = finished(&mut ra).await;
    assert_eq!(status, TransferStatus::Failed);
    assert!(error.contains("SasMismatch"), "{error}");
    assert!(a.confirm_sas(sa, true, true).await.is_err());
    assert!(!trusts_anyone(&a) && !trusts_anyone(&b));
}

#[tokio::test]
async fn a_code_rejected_after_the_other_side_confirmed_trusts_nobody() {
    for (seed, sender_confirms) in [(13, true), (15, false)] {
        let Codes { a, b } = comparing_codes(seed).await;
        let (_da, a, mut ra, sa) = a;
        let (_db, b, _rb, sb) = b;
        let (first, second) = if sender_confirms {
            ((&a, sa), (&b, sb))
        } else {
            ((&b, sb), (&a, sa))
        };
        first.0.confirm_sas(first.1, true, true).await.unwrap();
        tokio::time::sleep(Duration::from_millis(200)).await;
        assert!(!trusts_anyone(first.0), "one answer is not enough");
        second.0.confirm_sas(second.1, false, false).await.unwrap();
        assert_eq!(finished(&mut ra).await.0, TransferStatus::Failed);
        tokio::time::sleep(Duration::from_millis(200)).await;
        assert!(!trusts_anyone(&a) && !trusts_anyone(&b));
    }
}

/// Send one file to a receiver that reads it and then says `last`.
async fn send_to_raw_receiver(seed: u8, last: Option<Control>) -> (TransferStatus, String) {
    let (da, a) = engine(seed, true).await;
    let id = Identity::from_seed([seed + 1; 32]).unwrap();
    trust(&da, id.public_key_bytes());
    let transport = Transport::bind(&id, 0).unwrap();
    let port = transport.port();
    let own_hello = hello(&id);
    tokio::spawn(async move {
        while let Some(incoming) = transport.accept().await {
            let (own_hello, last) = (own_hello.clone(), last.clone());
            tokio::spawn(async move {
                let conn = incoming.await.unwrap();
                let (mut send, mut recv) = conn.accept_bi().await.unwrap();
                recv_control(&mut recv).await.unwrap();
                send_control(&mut send, &own_hello).await.unwrap();
                let Ok(Control::Offer { .. }) = recv_control(&mut recv).await else {
                    return; // a greeting
                };
                recv_control(&mut recv).await.unwrap();
                let accept = Control::Accept {
                    offsets: vec![],
                    done: vec![],
                };
                send_control(&mut send, &accept).await.unwrap();
                let mut uni = conn.accept_uni().await.unwrap();
                uni.read_to_end(1 << 20).await.unwrap();
                while !matches!(recv_control(&mut recv).await.unwrap(), Control::Complete) {}
                if let Some(last) = last {
                    send_control(&mut send, &last).await.unwrap();
                    conn.closed().await;
                }
            });
        }
    });
    a.push_external_peer(announced(
        id.device_id().clone(),
        id.public_key_bytes(),
        port,
    ));
    tokio::time::sleep(Duration::from_millis(150)).await;
    let file = da.path().join("f");
    std::fs::write(&file, b"data").unwrap();
    let mut rx = a.subscribe();
    a.send(id.device_id().clone(), vec![file]).await.unwrap();
    finished(&mut rx).await
}

#[tokio::test]
async fn a_send_succeeds_only_when_the_receiver_says_so() {
    let mismatch = Control::Cancel {
        reason: CancelReason::HashMismatch,
    };
    let (ok, failed, silent) = tokio::join!(
        send_to_raw_receiver(17, Some(Control::Received)),
        send_to_raw_receiver(19, Some(mismatch)),
        send_to_raw_receiver(21, None),
    );
    assert_eq!(ok.0, TransferStatus::Completed, "{}", ok.1);
    assert_eq!(failed.0, TransferStatus::Failed);
    assert!(failed.1.contains("HashMismatch"), "{}", failed.1);
    assert_eq!(silent.0, TransferStatus::Failed);
}

#[tokio::test]
async fn progress_ends_when_saving_fails() {
    let (dir, b, id) = raw_sender(23).await;
    let mut rx = b.subscribe();
    let mut raw = Raw::connect(&id, &b).await;
    raw.offer(Uuid::new_v4(), &[("a", 1)]).await.unwrap();
    raw.stream(0, 0, b"z").await;
    tokio::time::sleep(Duration::from_millis(100)).await;
    std::fs::remove_dir_all(dir.path().join("dl")).unwrap();
    raw.file_done(0, b"z").await;

    assert_eq!(finished(&mut rx).await.0, TransferStatus::Failed);
    assert!(matches!(
        raw.hear().await,
        Ok(Control::Cancel {
            reason: CancelReason::IoError
        })
    ));
    tokio::time::sleep(Duration::from_secs(1)).await;
    while let Ok(event) = rx.try_recv() {
        assert!(!matches!(event, EngineEvent::TransferProgress { .. }));
    }
}

#[tokio::test]
async fn a_folder_with_many_files_can_be_sent() {
    const COUNT: usize = 15_000;
    let (da, a, db, b) = trusted_pair(25).await;
    let folder = da.path().join("Photos");
    std::fs::create_dir(&folder).unwrap();
    for i in 0..COUNT {
        std::fs::write(folder.join(format!("IMG_{i:06}.jpg")), b"").unwrap();
    }
    let mut rx = a.subscribe();
    a.send(b.device_id().clone(), vec![folder]).await.unwrap();
    let (status, error) = finished(&mut rx).await;
    assert_eq!(status, TransferStatus::Completed, "{error}");
    assert_eq!(names_in(&db.path().join("dl/Photos")).len(), COUNT);
}

#[tokio::test]
async fn a_borrowed_id_is_not_listed() {
    let (dir, a) = engine(27, true).await;
    let known = Identity::from_seed([28; 32]).unwrap();
    let other = Identity::from_seed([29; 32]).unwrap();
    trust(&dir, known.public_key_bytes());
    a.push_external_peer(announced(
        known.device_id().clone(),
        other.public_key_bytes(),
        9,
    ));
    tokio::time::sleep(Duration::from_millis(200)).await;
    assert!(a.nearby_peers().await.is_empty());
}

#[tokio::test]
async fn cancelling_a_send_leaves_nothing_behind() {
    let (da, a, db, b) = trusted_pair(30).await;
    let file: PathBuf = da.path().join("big");
    std::fs::File::create(&file)
        .unwrap()
        .set_len(3 << 30)
        .unwrap();
    let mut rx = b.subscribe();
    let id = a.send(b.device_id().clone(), vec![file]).await.unwrap();
    wait_for(&mut rx, |e| match e {
        EngineEvent::TransferProgress { bytes_done, .. } if bytes_done > 0 => Some(()),
        _ => None,
    })
    .await;
    a.cancel(id).await.unwrap();
    assert_eq!(finished(&mut rx).await.0, TransferStatus::Cancelled);
    assert!(names_in(&db.path().join("dl")).is_empty());
}

/// Interrupt a transfer of a small and a big file once the small one is saved,
/// by restarting the receiver. Returns what is needed to resume it.
async fn interrupted(seed: u8) -> (TempDir, Engine, TempDir, Engine, Uuid, Vec<PathBuf>) {
    let (da, a, db, b) = trusted_pair(seed).await;
    let paths = vec![da.path().join("small"), da.path().join("big")];
    std::fs::write(&paths[0], b"small").unwrap();
    let big: Vec<u8> = (0..48 << 20).map(|i: u32| (i / 7) as u8).collect();
    std::fs::write(&paths[1], &big).unwrap();
    a.set_battery_temp_celsius(50.0); // slows sending down

    let (mut ra, mut rb) = (a.subscribe(), b.subscribe());
    let id = a.send(b.device_id().clone(), paths.clone()).await.unwrap();
    wait_for(&mut rb, |e| match e {
        EngineEvent::TransferProgress {
            files_done: 1,
            bytes_done,
            ..
        } if bytes_done > 4 << 20 => Some(()),
        _ => None,
    })
    .await;
    b.shutdown().await;
    let (status, error) = finished(&mut ra).await;
    assert_eq!(status, TransferStatus::Failed, "{error}");
    assert_eq!(finished(&mut rb).await.0, TransferStatus::Failed);

    a.set_battery_temp_celsius(20.0);
    let b = engine_in(db.path(), seed + 1, true).await;
    introduce(&a, &b).await;
    (da, a, db, b, id, paths)
}

#[tokio::test]
async fn an_interrupted_transfer_resumes_without_repeating_files() {
    let (_da, a, db, b, id, paths) = interrupted(32).await;
    let mut ra = a.subscribe();
    a.send_with_id(b.device_id().clone(), paths.clone(), id)
        .await
        .unwrap();
    let first = wait_for(&mut ra, |e| match e {
        EngineEvent::TransferProgress { bytes_done, .. } => Some(bytes_done),
        _ => None,
    })
    .await;
    assert!(first > 4 << 20, "started over at {first}");
    let (status, error) = finished(&mut ra).await;
    assert_eq!(status, TransferStatus::Completed, "{error}");

    let dl = db.path().join("dl");
    assert_eq!(names_in(&dl), ["big", "small"]);
    assert!(std::fs::read(dl.join("big")).unwrap() == std::fs::read(&paths[1]).unwrap());
    // A finished transfer is not resumed again.
    let again = a.send_with_id(b.device_id().clone(), paths, id).await;
    assert!(again.is_err());
}

#[tokio::test]
async fn resuming_a_changed_file_fails_once_and_then_starts_over() {
    let (_da, a, db, b, id, paths) = interrupted(34).await;
    let mut changed = std::fs::read(&paths[1]).unwrap();
    changed[0] ^= 1;
    std::fs::write(&paths[1], &changed).unwrap();
    for expected in [TransferStatus::Failed, TransferStatus::Completed] {
        let mut ra = a.subscribe();
        a.send_with_id(b.device_id().clone(), paths.clone(), id)
            .await
            .unwrap();
        let (status, error) = finished(&mut ra).await;
        assert_eq!(status, expected, "{error}");
    }
    let dl = db.path().join("dl");
    assert_eq!(names_in(&dl), ["big", "small"]);
    assert!(std::fs::read(dl.join("big")).unwrap() == changed);
}

#[tokio::test]
async fn a_lost_confirmation_does_not_send_files_twice() {
    let (dir, b, id) = raw_sender(36).await;
    let transfer = Uuid::new_v4();
    let mut raw = Raw::connect(&id, &b).await;
    raw.offer(transfer, &[("f", 4)]).await.unwrap();
    raw.stream(0, 0, b"data").await;
    raw.file_done(0, b"data").await;
    raw.say(Control::Complete).await;
    assert!(matches!(raw.hear().await, Ok(Control::Received)));
    drop(raw); // as if `Received` had never arrived
    tokio::time::sleep(Duration::from_millis(300)).await;

    let mut raw = Raw::connect(&id, &b).await;
    match raw.offer(transfer, &[("f", 4)]).await {
        Ok(Control::Accept { offsets, done }) => {
            assert!(offsets.is_empty());
            assert_eq!(done, [0]);
        }
        other => panic!("{other:?}"),
    }
    raw.say(Control::Complete).await;
    assert!(matches!(raw.hear().await, Ok(Control::Received)));
    assert_eq!(names_in(&dir.path().join("dl")), ["f"]);
}

#[tokio::test]
async fn another_device_cannot_take_over_a_transfer() {
    let (dir, b, id) = raw_sender(38).await;
    let other = Identity::from_seed([40; 32]).unwrap();
    trust(&dir, other.public_key_bytes());
    let transfer = Uuid::new_v4();
    let mut raw = Raw::connect(&id, &b).await;
    raw.offer(transfer, &[("f", 4)]).await.unwrap();

    // Neither while it runs nor after it failed.
    for _ in 0..2 {
        let mut thief = Raw::connect(&other, &b).await;
        let reply = thief.offer(transfer, &[("g", 4)]).await;
        assert!(matches!(reply, Ok(Control::Cancel { .. })), "{reply:?}");
        raw.conn.close(0u32.into(), b"");
        tokio::time::sleep(Duration::from_millis(200)).await;
    }
    let record = store(&dir).get_transfer(transfer).unwrap().unwrap();
    assert_eq!(&record.peer_id, id.device_id());
    assert_eq!(record.files[0].name, "f");
}

#[tokio::test]
async fn unverified_devices_can_only_open_so_much() {
    let (_dir, b) = engine(41, true).await;
    let id = Identity::from_seed([42; 32]).unwrap();
    let mut rx = b.subscribe();
    let mut open = vec![];
    for _ in 0..4 {
        open.push(Raw::connect(&id, &b).await);
    }
    assert!(Raw::try_connect(&id, &b).await.is_err());

    // One device gets one code prompt.
    for (i, raw) in open.iter_mut().take(2).enumerate() {
        let nonce = [i as u8; 32];
        raw.say(Control::SasCommit {
            hash: commit(&nonce),
        })
        .await;
        assert!(matches!(raw.hear().await, Ok(Control::SasNonce { .. })));
        raw.say(Control::SasReveal { nonce }).await;
        if i == 0 {
            code_prompt(&mut rx).await;
        }
    }
    assert!(matches!(
        open[1].hear().await,
        Ok(Control::Cancel {
            reason: CancelReason::Busy
        })
    ));

    // Places are given back.
    drop(open);
    tokio::time::sleep(Duration::from_millis(500)).await;
    Raw::connect(&id, &b).await;
}

#[tokio::test]
async fn clearing_history_keeps_received_files() {
    let (_da, _a, db, b, _id, _paths) = interrupted(43).await;
    let dl = db.path().join("dl");
    assert_eq!(names_in(&dl).len(), 2, "one saved and one unfinished file");
    b.clear_history().await.unwrap();
    assert!(b.history(10).unwrap().is_empty());
    assert_eq!(names_in(&dl), ["small"]);

    let db = rusqlite::Connection::open(db.path().join("data/near_share.db")).unwrap();
    let files: u32 = db
        .query_row("SELECT count(*) FROM transfer_files", [], |r| r.get(0))
        .unwrap();
    assert_eq!(files, 0);
}

#[tokio::test]
async fn a_forgotten_device_is_a_stranger_again() {
    let (_da, a, _db, b) = trusted_pair(45).await;
    a.rename_device(b.device_id(), "Desk".into()).await.unwrap();
    assert_eq!(a.nearby_peers().await[0].name, "Desk");

    let mut rx = a.subscribe();
    a.forget_device(b.device_id()).await.unwrap();
    let peer = wait_for(&mut rx, |e| match e {
        EngineEvent::PeerFound(peer) => Some(peer),
        _ => None,
    })
    .await;
    assert!(!peer.trusted);
    assert_ne!(peer.name, "Desk");
    assert!(a.devices().unwrap().iter().all(|d| !d.trusted));
}
