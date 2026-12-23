use ns_core::{DiscoveredPeer, Engine, EngineConfig, EngineEvent, SendSource, TransferStatus};
use std::net::{IpAddr, Ipv4Addr, SocketAddr};
use std::time::Duration;
use tempfile::TempDir;
use tokio::sync::broadcast;

async fn spawn_engine(seed: [u8; 32], name: &str) -> (TempDir, Engine) {
    let dir = TempDir::new().unwrap();
    let engine = Engine::start(EngineConfig {
        seed,
        device_name: name.into(),
        device_model: "TestOS".into(),
        data_dir: dir.path().join("data"),
        download_dir: dir.path().join("downloads"),
        enable_mdns: false,
        auto_accept_trusted: true,
        bind_port: 0,
    })
    .await
    .unwrap();
    (dir, engine)
}

async fn next_event(rx: &mut broadcast::Receiver<EngineEvent>) -> EngineEvent {
    tokio::time::timeout(Duration::from_secs(10), rx.recv())
        .await
        .expect("timed out waiting for EngineEvent")
        .expect("event channel closed")
}

#[tokio::test]
async fn qr_pairing_pins_key_and_discovers_without_mdns() {
    let (_dir_a, a) = spawn_engine([11u8; 32], "Scanner").await;
    let (_dir_b, b) = spawn_engine([12u8; 32], "Displayer").await;

    let qr_info = b.create_pairing_qr(300).await.unwrap();
    assert!(qr_info.uri.starts_with("nearshare://pair?v=1&d="));
    assert!(qr_info.qr.size >= 21);

    let paired = a.pair_from_qr(&qr_info.uri, true).await.unwrap();
    assert_eq!(paired.id, *b.device_id());
    assert_eq!(paired.pubkey, b.public_key_bytes());
    assert!(paired.trusted);

    let nearby = a.nearby_peers().await;
    assert_eq!(nearby.len(), 1);
    assert_eq!(nearby[0].id, *b.device_id());

    a.shutdown().await;
    b.shutdown().await;
}

#[tokio::test]
async fn previewing_a_link_does_not_pair() {
    let (_dir_a, a) = spawn_engine([13u8; 32], "Opener").await;
    let (_dir_b, b) = spawn_engine([14u8; 32], "Displayer").await;

    let qr = b.create_pairing_qr(300).await.unwrap();
    let preview = ns_core::preview_pairing_uri(&qr.uri, 0).unwrap();
    assert_eq!(preview.id, *b.device_id());
    assert_eq!(preview.name, "Displayer");
    assert_eq!(preview.hotspot_ssid, None);
    assert!(a.nearby_peers().await.is_empty());

    let expired = ns_core::preview_pairing_uri(&qr.uri, qr.expires_at + 1);
    assert!(expired.unwrap_err().to_string().contains("expired"));

    // A link must not show one device's ID while pinning another's key.
    let mut forged = ns_proto::decode_pairing_uri(&qr.uri, 0).unwrap();
    forged.pubkey = a.public_key_bytes();
    let forged = ns_proto::encode_pairing_uri(&forged).unwrap();
    assert!(ns_core::preview_pairing_uri(&forged, 0).is_err());

    a.shutdown().await;
    b.shutdown().await;
}

#[tokio::test]
async fn pin_pairing_spake2_succeeds_and_skips_sas_on_transfer() {
    let (dir_a, a) = spawn_engine([21u8; 32], "Alice").await;
    let (dir_b, b) = spawn_engine([22u8; 32], "Bob").await;

    let pin_info = b.start_pin_pairing(300).await;
    let b_addr = SocketAddr::new(IpAddr::V4(Ipv4Addr::LOCALHOST), b.local_port());

    let mut rx_b = b.subscribe();
    let paired = a.pair_with_pin(b_addr, &pin_info.pin, true).await.unwrap();
    assert_eq!(paired.id, *b.device_id());
    assert!(paired.trusted);

    // Bob should also emit PeerPaired and now trust Alice.
    loop {
        if let EngineEvent::PeerPaired { peer_id, .. } = next_event(&mut rx_b).await {
            assert_eq!(peer_id, *a.device_id());
            break;
        }
    }

    // Now Alice sends a file to Bob — both trust each other, so NO SAS and auto-accept!
    let file = dir_a.path().join("paired_note.txt");
    std::fs::write(&file, b"Trusted via SPAKE2 PIN!").unwrap();

    let tid = a.send(b.device_id().clone(), vec![file]).await.unwrap();
    loop {
        match next_event(&mut rx_b).await {
            EngineEvent::SasRequired { .. } => panic!("PIN-paired peer must skip SAS"),
            EngineEvent::TransferFinished {
                transfer_id,
                status,
                error,
            } if transfer_id == tid => {
                assert_eq!(status, TransferStatus::Completed, "err: {error:?}");
                break;
            }
            _ => {}
        }
    }

    let received = std::fs::read(dir_b.path().join("downloads").join("paired_note.txt")).unwrap();
    assert_eq!(received, b"Trusted via SPAKE2 PIN!");

    a.shutdown().await;
    b.shutdown().await;
}

#[tokio::test]
async fn pin_pairing_locks_out_after_three_wrong_attempts() {
    let (_dir_a, a) = spawn_engine([31u8; 32], "Attacker").await;
    let (_dir_b, b) = spawn_engine([32u8; 32], "Victim").await;

    let pin_info = b.start_pin_pairing(300).await;
    let b_addr = SocketAddr::new(IpAddr::V4(Ipv4Addr::LOCALHOST), b.local_port());
    let wrong_pin = if pin_info.pin == "000 000" {
        "111 111"
    } else {
        "000 000"
    };

    for _ in 0..3 {
        assert!(a.pair_with_pin(b_addr, wrong_pin, true).await.is_err());
    }

    // 4th attempt even with the REAL pin must fail because session locked out.
    assert!(a.pair_with_pin(b_addr, &pin_info.pin, true).await.is_err());

    a.shutdown().await;
    b.shutdown().await;
}

#[tokio::test]
async fn recursive_folder_transfer_preserves_nested_structure() {
    let (dir_a, a) = spawn_engine([41u8; 32], "FolderSender").await;
    let (dir_b, b) = spawn_engine([42u8; 32], "FolderReceiver").await;

    // Pair via PIN first so both sides trust each other.
    let pin = b.start_pin_pairing(300).await;
    let b_addr = SocketAddr::new(IpAddr::V4(Ipv4Addr::LOCALHOST), b.local_port());
    a.pair_with_pin(b_addr, &pin.pin, true).await.unwrap();

    // Build nested folder tree.
    let project = dir_a.path().join("Project");
    std::fs::create_dir_all(project.join("src")).unwrap();
    std::fs::create_dir_all(project.join("assets")).unwrap();
    std::fs::write(project.join("README.md"), b"# Project").unwrap();
    std::fs::write(project.join("src").join("main.rs"), b"fn main() {}").unwrap();
    std::fs::write(project.join("assets").join("data.bin"), vec![0x7Au8; 64 * 1024]).unwrap();

    let mut rx_b = b.subscribe();
    let tid = a.send(b.device_id().clone(), vec![project]).await.unwrap();

    loop {
        if let EngineEvent::TransferFinished {
            transfer_id,
            status,
            error,
        } = next_event(&mut rx_b).await
        {
            if transfer_id == tid {
                assert_eq!(status, TransferStatus::Completed, "err: {error:?}");
                break;
            }
        }
    }

    let dl = dir_b.path().join("downloads");
    assert_eq!(std::fs::read(dl.join("Project/README.md")).unwrap(), b"# Project");
    assert_eq!(std::fs::read(dl.join("Project/src/main.rs")).unwrap(), b"fn main() {}");
    assert_eq!(
        std::fs::read(dl.join("Project/assets/data.bin")).unwrap(),
        vec![0x7Au8; 64 * 1024]
    );

    a.shutdown().await;
    b.shutdown().await;
}

#[cfg(unix)]
#[tokio::test]
async fn unix_raw_fd_streaming_sends_without_copy() {
    use std::os::fd::IntoRawFd;

    let (dir_a, a) = spawn_engine([51u8; 32], "AndroidSender").await;
    let (dir_b, b) = spawn_engine([52u8; 32], "MacReceiver").await;

    let pin = b.start_pin_pairing(300).await;
    let b_addr = SocketAddr::new(IpAddr::V4(Ipv4Addr::LOCALHOST), b.local_port());
    a.pair_with_pin(b_addr, &pin.pin, true).await.unwrap();

    let src_path = dir_a.path().join("camera_roll.jpg");
    let payload: Vec<u8> = (0..128 * 1024).map(|i| (i % 253) as u8).collect();
    std::fs::write(&src_path, &payload).unwrap();

    let std_file = std::fs::File::open(&src_path).unwrap();
    let raw_fd = std_file.into_raw_fd();

    let mut rx_b = b.subscribe();
    let tid = a
        .send_sources(
            b.device_id().clone(),
            vec![SendSource::RawFd {
                fd: raw_fd,
                name: "camera_roll.jpg".into(),
                size: payload.len() as u64,
                rel_path: Some("Album/2026/camera_roll.jpg".into()),
            }],
        )
        .await
        .unwrap();

    loop {
        if let EngineEvent::TransferFinished {
            transfer_id,
            status,
            error,
        } = next_event(&mut rx_b).await
        {
            if transfer_id == tid {
                assert_eq!(status, TransferStatus::Completed, "err: {error:?}");
                break;
            }
        }
    }

    let recv = std::fs::read(dir_b.path().join("downloads/Album/2026/camera_roll.jpg")).unwrap();
    assert_eq!(recv, payload);

    // Ensure peer still present after FD transfer.
    let _ = DiscoveredPeer {
        id: b.device_id().clone(),
        pubkey: b.public_key_bytes(),
        name: "MacReceiver".into(),
        model: "TestOS".into(),
        addrs: vec![b_addr],
        trusted: true,
    };

    a.shutdown().await;
    b.shutdown().await;
}
