use ns_core::{
    DiscoveredPeer, Engine, EngineConfig, EngineEvent, Identity, Store, TransferDirection,
    TransferFileRecord, TransferRecord, TransferStatus,
};
use std::net::{IpAddr, Ipv4Addr, SocketAddr};
use std::path::PathBuf;
use std::time::Duration;
use tempfile::TempDir;
use tokio::sync::broadcast;
use uuid::Uuid;

async fn spawn_pair(seed_a: [u8; 32], seed_b: [u8; 32]) -> (TempDir, TempDir, Engine, Engine) {
    let dir_a = TempDir::new().unwrap();
    let dir_b = TempDir::new().unwrap();

    let engine_a = Engine::start(EngineConfig {
        seed: seed_a,
        device_name: "Device A".into(),
        device_model: "TestMac".into(),
        data_dir: dir_a.path().join("data"),
        download_dir: dir_a.path().join("downloads"),
        enable_mdns: false,
        auto_accept_trusted: false,
        bind_port: 0,
    })
    .await
    .unwrap();

    let engine_b = Engine::start(EngineConfig {
        seed: seed_b,
        device_name: "Device B".into(),
        device_model: "TestAndroid".into(),
        data_dir: dir_b.path().join("data"),
        download_dir: dir_b.path().join("downloads"),
        enable_mdns: false,
        auto_accept_trusted: false,
        bind_port: 0,
    })
    .await
    .unwrap();

    // Introduce B to A over loopback.
    engine_a.push_external_peer(DiscoveredPeer {
        id: engine_b.device_id().clone(),
        pubkey: engine_b.public_key_bytes(),
        name: "Device B".into(),
        model: "TestAndroid".into(),
        addrs: vec![SocketAddr::new(
            IpAddr::V4(Ipv4Addr::LOCALHOST),
            engine_b.local_port(),
        )],
        trusted: false,
    });

    // Wait briefly for external discovery consumer to register peer.
    tokio::time::sleep(Duration::from_millis(50)).await;
    (dir_a, dir_b, engine_a, engine_b)
}

async fn next_event(rx: &mut broadcast::Receiver<EngineEvent>) -> EngineEvent {
    tokio::time::timeout(Duration::from_secs(10), rx.recv())
        .await
        .expect("timed out waiting for EngineEvent")
        .expect("event channel closed")
}

#[tokio::test]
async fn multi_file_transfer_with_sas_and_trust_skip() {
    let (dir_a, dir_b, a, b) = spawn_pair([1u8; 32], [2u8; 32]).await;

    let file1 = dir_a.path().join("hello.txt");
    let file2 = dir_a.path().join("binary.bin");
    let data1 = b"Hello Near Share over QUIC + BLAKE3!".to_vec();
    let data2: Vec<u8> = (0..(512 * 1024)).map(|i| (i % 251) as u8).collect();
    std::fs::write(&file1, &data1).unwrap();
    std::fs::write(&file2, &data2).unwrap();

    let mut rx_a = a.subscribe();
    let mut rx_b = b.subscribe();

    let tid = a
        .send(b.device_id().clone(), vec![file1.clone(), file2.clone()])
        .await
        .unwrap();

    // Both sides must receive SasRequired with the EXACT same 6-digit code.
    let sas_a = loop {
        if let EngineEvent::SasRequired {
            session_id,
            sas_code,
            is_initiator,
            ..
        } = next_event(&mut rx_a).await
        {
            assert!(is_initiator);
            break (session_id, sas_code);
        }
    };
    let sas_b = loop {
        if let EngineEvent::SasRequired {
            session_id,
            sas_code,
            is_initiator,
            ..
        } = next_event(&mut rx_b).await
        {
            assert!(!is_initiator);
            break (session_id, sas_code);
        }
    };
    assert_eq!(sas_a.1, sas_b.1, "SAS codes must match on both peers");

    // Confirm SAS and trust on both sides.
    a.confirm_sas(sas_a.0, true, true).await.unwrap();
    b.confirm_sas(sas_b.0, true, true).await.unwrap();

    // Receiver gets IncomingOffer and accepts.
    loop {
        if let EngineEvent::IncomingOffer {
            transfer_id,
            files,
            peer_trusted,
            ..
        } = next_event(&mut rx_b).await
        {
            assert_eq!(transfer_id, tid);
            assert_eq!(files.len(), 2);
            assert!(peer_trusted);
            b.respond_offer(transfer_id, true).await.unwrap();
            break;
        }
    }

    // Wait for both sides to finish.
    loop {
        if let EngineEvent::TransferFinished {
            transfer_id,
            status,
            error,
        } = next_event(&mut rx_a).await
        {
            assert_eq!(transfer_id, tid);
            assert_eq!(status, TransferStatus::Completed, "sender err: {error:?}");
            break;
        }
    }
    loop {
        if let EngineEvent::TransferFinished {
            transfer_id,
            status,
            error,
        } = next_event(&mut rx_b).await
        {
            assert_eq!(transfer_id, tid);
            assert_eq!(status, TransferStatus::Completed, "receiver err: {error:?}");
            break;
        }
    }

    // Verify byte-for-byte equality on disk.
    let recv_dir = dir_b.path().join("downloads");
    assert_eq!(std::fs::read(recv_dir.join("hello.txt")).unwrap(), data1);
    assert_eq!(std::fs::read(recv_dir.join("binary.bin")).unwrap(), data2);
    assert_eq!(a.history(10).unwrap().len(), 1);
    assert_eq!(b.history(10).unwrap().len(), 1);

    // Second transfer between now-trusted devices must SKIP SAS!
    let tid2 = a.send(b.device_id().clone(), vec![file1]).await.unwrap();
    loop {
        match next_event(&mut rx_b).await {
            EngineEvent::SasRequired { .. } => panic!("trusted peer should skip SAS"),
            EngineEvent::IncomingOffer { transfer_id, .. } => {
                assert_eq!(transfer_id, tid2);
                b.respond_offer(transfer_id, true).await.unwrap();
                break;
            }
            _ => {}
        }
    }
    loop {
        if let EngineEvent::TransferFinished {
            transfer_id,
            status,
            ..
        } = next_event(&mut rx_b).await
            && transfer_id == tid2
        {
            assert_eq!(status, TransferStatus::Completed);
            break;
        }
    }

    a.shutdown().await;
    b.shutdown().await;
}

#[tokio::test]
async fn wrong_pinned_pubkey_aborts_connection() {
    let (dir_a, _dir_b, a, b) = spawn_pair([3u8; 32], [4u8; 32]).await;

    // Another device is announced at B's address.
    let absent = Identity::from_seed([33u8; 32]).unwrap();
    a.push_external_peer(DiscoveredPeer {
        id: absent.device_id().clone(),
        pubkey: absent.public_key_bytes(),
        name: "Absent".into(),
        model: "Test".into(),
        addrs: vec![SocketAddr::new(
            IpAddr::V4(Ipv4Addr::LOCALHOST),
            b.local_port(),
        )],
        trusted: false,
    });
    tokio::time::sleep(Duration::from_millis(50)).await;

    let file = dir_a.path().join("secret.txt");
    std::fs::write(&file, b"top secret").unwrap();

    let mut rx_a = a.subscribe();
    let tid = a
        .send(absent.device_id().clone(), vec![file])
        .await
        .unwrap();

    loop {
        if let EngineEvent::TransferFinished {
            transfer_id,
            status,
            error,
        } = next_event(&mut rx_a).await
        {
            assert_eq!(transfer_id, tid);
            assert_eq!(status, TransferStatus::Failed);
            assert!(
                error.unwrap_or_default().contains("mismatch"),
                "expected key mismatch error"
            );
            break;
        }
    }

    a.shutdown().await;
    b.shutdown().await;
}

#[tokio::test]
async fn resume_from_partial_file_completes_verified() {
    let (dir_a, dir_b, a, b) = spawn_pair([5u8; 32], [6u8; 32]).await;

    // Pre-trust each other so test focuses cleanly on resume.
    a.set_auto_accept_trusted(true).await;
    b.set_auto_accept_trusted(true).await;

    let file = dir_a.path().join("resume_me.bin");
    let full_data: Vec<u8> = (0..(1024 * 1024)).map(|i| ((i * 31) % 256) as u8).collect();
    std::fs::write(&file, &full_data).unwrap();

    // Simulate a previous interrupted transfer of the first 400 KiB on receiver B.
    let tid = Uuid::new_v4();
    let partial_len = 400 * 1024usize;
    let recv_downloads = dir_b.path().join("downloads");
    let part_path = recv_downloads.join(format!(".{tid}.0.resume_me.bin.nspart"));
    std::fs::write(&part_path, &full_data[..partial_len]).unwrap();

    // Record the interrupted transfer in B's SQLite store.
    let store_b = Store::open(&dir_b.path().join("data").join("near_share.db")).unwrap();
    store_b
        .create_transfer(&TransferRecord {
            id: tid,
            peer_id: a.device_id().clone(),
            peer_name: "Device A".into(),
            direction: TransferDirection::Receive,
            status: TransferStatus::InProgress,
            created_at: 1,
            finished_at: None,
            total_bytes: full_data.len() as u64,
            files: vec![TransferFileRecord {
                transfer_id: tid,
                file_id: 0,
                name: "resume_me.bin".into(),
                size: full_data.len() as u64,
                path: recv_downloads
                    .join("resume_me.bin")
                    .to_string_lossy()
                    .into_owned(),
                bytes_done: partial_len as u64,
                blake3: None,
                status: TransferStatus::InProgress,
            }],
        })
        .unwrap();

    let mut rx_a = a.subscribe();
    let mut rx_b = b.subscribe();

    a.send_with_id(b.device_id().clone(), vec![PathBuf::from(&file)], tid)
        .await
        .unwrap();

    // Confirm SAS on both sides.
    let sas_a = loop {
        if let EngineEvent::SasRequired { session_id, .. } = next_event(&mut rx_a).await {
            break session_id;
        }
    };
    let sas_b = loop {
        if let EngineEvent::SasRequired { session_id, .. } = next_event(&mut rx_b).await {
            break session_id;
        }
    };
    a.confirm_sas(sas_a, true, false).await.unwrap();
    b.confirm_sas(sas_b, true, false).await.unwrap();

    // Accept offer on B.
    loop {
        if let EngineEvent::IncomingOffer { transfer_id, .. } = next_event(&mut rx_b).await {
            assert_eq!(transfer_id, tid);
            b.respond_offer(transfer_id, true).await.unwrap();
            break;
        }
    }

    // Wait for completion.
    loop {
        if let EngineEvent::TransferFinished {
            transfer_id,
            status,
            error,
        } = next_event(&mut rx_b).await
        {
            assert_eq!(transfer_id, tid);
            assert_eq!(status, TransferStatus::Completed, "resume err: {error:?}");
            break;
        }
    }

    let final_bytes = std::fs::read(recv_downloads.join("resume_me.bin")).unwrap();
    assert_eq!(final_bytes.len(), full_data.len());
    assert_eq!(final_bytes, full_data);
    assert!(!part_path.exists(), "part file should be renamed away");

    a.shutdown().await;
    b.shutdown().await;
}

#[tokio::test]
async fn offer_rejection_reports_rejected_status() {
    let (dir_a, _dir_b, a, b) = spawn_pair([7u8; 32], [8u8; 32]).await;

    let file = dir_a.path().join("decline.txt");
    std::fs::write(&file, b"nope").unwrap();

    let mut rx_a = a.subscribe();
    let mut rx_b = b.subscribe();
    let tid = a.send(b.device_id().clone(), vec![file]).await.unwrap();

    let sas_a = loop {
        if let EngineEvent::SasRequired { session_id, .. } = next_event(&mut rx_a).await {
            break session_id;
        }
    };
    let sas_b = loop {
        if let EngineEvent::SasRequired { session_id, .. } = next_event(&mut rx_b).await {
            break session_id;
        }
    };
    a.confirm_sas(sas_a, true, false).await.unwrap();
    b.confirm_sas(sas_b, true, false).await.unwrap();

    loop {
        if let EngineEvent::IncomingOffer { transfer_id, .. } = next_event(&mut rx_b).await {
            b.respond_offer(transfer_id, false).await.unwrap();
            break;
        }
    }

    loop {
        if let EngineEvent::TransferFinished {
            transfer_id,
            status,
            ..
        } = next_event(&mut rx_a).await
        {
            assert_eq!(transfer_id, tid);
            assert_eq!(status, TransferStatus::Rejected);
            break;
        }
    }

    a.shutdown().await;
    b.shutdown().await;
}

async fn spawn_named(seed: [u8; 32], name: &str) -> (TempDir, Engine) {
    let dir = TempDir::new().unwrap();
    let engine = Engine::start(EngineConfig {
        seed,
        device_name: name.into(),
        device_model: "TestOS".into(),
        data_dir: dir.path().join("data"),
        download_dir: dir.path().join("downloads"),
        enable_mdns: false,
        auto_accept_trusted: false,
        bind_port: 0,
    })
    .await
    .unwrap();
    (dir, engine)
}

#[tokio::test]
async fn cancelled_sender_withdraws_the_receivers_prompt() {
    let (dir_a, a) = spawn_named([71u8; 32], "Alice").await;
    let (_dir_b, b) = spawn_named([72u8; 32], "Bob").await;
    let mut rx_a = a.subscribe();
    let mut rx_b = b.subscribe();
    let pin = b.start_pin_pairing(300).await;
    let addr = std::net::SocketAddr::from(([127, 0, 0, 1], b.local_port()));
    a.pair_with_pin(addr, &pin.pin, true).await.unwrap();

    let file = dir_a.path().join("note.txt");
    std::fs::write(&file, b"hello").unwrap();
    let tid = a.send(b.device_id().clone(), vec![file]).await.unwrap();
    loop {
        if let EngineEvent::IncomingOffer { transfer_id, .. } = next_event(&mut rx_b).await {
            assert_eq!(transfer_id, tid);
            break;
        }
    }
    a.cancel(tid).await.unwrap();

    for rx in [&mut rx_a, &mut rx_b] {
        loop {
            if let EngineEvent::TransferFinished {
                transfer_id,
                status,
                ..
            } = next_event(rx).await
            {
                assert_eq!(transfer_id, tid);
                assert_eq!(status, TransferStatus::Cancelled);
                break;
            }
        }
    }
    assert!(b.respond_offer(tid, true).await.is_err());
    a.shutdown().await;
    b.shutdown().await;
}

#[tokio::test]
async fn renamed_device_keeps_its_name_after_reconnecting() {
    let (_dir_a, a) = spawn_named([73u8; 32], "Alice").await;
    let (_dir_b, b) = spawn_named([74u8; 32], "Bob").await;
    let addr = std::net::SocketAddr::from(([127, 0, 0, 1], b.local_port()));
    for round in 0..2 {
        let pin = b.start_pin_pairing(300).await;
        a.pair_with_pin(addr, &pin.pin, true).await.unwrap();
        if round == 0 {
            a.rename_device(b.device_id(), "Kitchen tablet".into())
                .await
                .unwrap();
        }
    }
    assert_eq!(a.devices().unwrap()[0].name, "Kitchen tablet");
    a.shutdown().await;
    b.shutdown().await;
}

fn parts_in(dir: &std::path::Path) -> usize {
    std::fs::read_dir(dir)
        .unwrap()
        .filter(|e| {
            e.as_ref()
                .unwrap()
                .path()
                .extension()
                .is_some_and(|x| x == "nspart")
        })
        .count()
}

#[tokio::test]
async fn cancelled_receive_uses_the_new_folder_and_leaves_nothing() {
    let (dir_a, dir_b, a, b) = spawn_pair([41u8; 32], [42u8; 32]).await;
    let chosen = dir_b.path().join("chosen");
    b.set_download_dir(chosen.clone()).await.unwrap();

    let file = dir_a.path().join("big.bin");
    std::fs::File::create(&file)
        .unwrap()
        .set_len(8 << 30)
        .unwrap();
    let mut rx_a = a.subscribe();
    let mut rx_b = b.subscribe();
    let tid = a.send(b.device_id().clone(), vec![file]).await.unwrap();
    for (engine, rx) in [(&a, &mut rx_a), (&b, &mut rx_b)] {
        loop {
            if let EngineEvent::SasRequired { session_id, .. } = next_event(rx).await {
                engine.confirm_sas(session_id, true, false).await.unwrap();
                break;
            }
        }
    }
    loop {
        match next_event(&mut rx_b).await {
            EngineEvent::IncomingOffer { transfer_id, .. } => {
                b.respond_offer(transfer_id, true).await.unwrap();
            }
            EngineEvent::TransferProgress { bytes_done, .. } if bytes_done > 0 => break,
            _ => {}
        }
    }
    assert_eq!(parts_in(&chosen), 1);
    b.cancel(tid).await.unwrap();
    loop {
        if let EngineEvent::TransferFinished { status, .. } = next_event(&mut rx_b).await {
            assert_eq!(status, TransferStatus::Cancelled);
            break;
        }
    }
    assert_eq!(parts_in(&chosen), 0);
    a.shutdown().await;
    b.shutdown().await;
}

#[tokio::test]
async fn old_partial_files_are_removed_at_start() {
    let dir = TempDir::new().unwrap();
    let downloads = dir.path().join("downloads");
    std::fs::create_dir_all(downloads.join("Trip")).unwrap();
    std::fs::create_dir_all(dir.path().join("data")).unwrap();
    let store = Store::open(&dir.path().join("data").join("near_share.db")).unwrap();
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_secs() as i64;
    let mut parts = Vec::new();
    for created_at in [now - 3 * 86_400, now - 60] {
        let id = Uuid::new_v4();
        let part = downloads.join("Trip").join(format!(".{id}.0.a.jpg.nspart"));
        std::fs::write(&part, b"half").unwrap();
        parts.push(part);
        store
            .create_transfer(&TransferRecord {
                id,
                peer_id: ns_core::Identity::from_seed([9u8; 32])
                    .unwrap()
                    .device_id()
                    .clone(),
                peer_name: "Device A".into(),
                direction: TransferDirection::Receive,
                status: TransferStatus::Failed,
                created_at,
                finished_at: Some(created_at),
                total_bytes: 10,
                files: vec![TransferFileRecord {
                    transfer_id: id,
                    file_id: 0,
                    name: "Trip/a.jpg".into(),
                    size: 10,
                    path: downloads.join("Trip/a.jpg").to_string_lossy().into_owned(),
                    bytes_done: 4,
                    blake3: None,
                    status: TransferStatus::Failed,
                }],
            })
            .unwrap();
    }
    let engine = Engine::start(EngineConfig {
        seed: [43u8; 32],
        device_name: "Device".into(),
        device_model: "TestOS".into(),
        data_dir: dir.path().join("data"),
        download_dir: downloads,
        enable_mdns: false,
        auto_accept_trusted: false,
        bind_port: 0,
    })
    .await
    .unwrap();
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert!(!parts[0].exists(), "an old partial file should be removed");
    assert!(parts[1].exists(), "a recent one can still be resumed");
    engine.shutdown().await;
}
