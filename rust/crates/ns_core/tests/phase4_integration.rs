use ns_core::{Engine, EngineConfig, EngineEvent, TransferStatus};
use std::net::{IpAddr, Ipv4Addr, SocketAddr};
use std::time::Duration;
use tempfile::TempDir;
use tokio::sync::broadcast;

async fn spawn(seed: [u8; 32], name: &str) -> (TempDir, Engine) {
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
async fn proximity_bootstrap_cbor_round_trip_and_peer_discovery() {
    let (_dir_a, a) = spawn([71u8; 32], "BleScanner").await;
    let (_dir_b, b) = spawn([72u8; 32], "BleAdvertiser").await;

    let cbor = b.encode_proximity_bootstrap(120).await.unwrap();
    assert!(cbor.len() < 512, "BLE/NFC bootstrap must stay compact");

    let outcome = a.ingest_proximity_bootstrap(&cbor, false).await.unwrap();
    assert_eq!(outcome.peer.id, *b.device_id());
    assert_eq!(outcome.peer.pubkey, b.public_key_bytes());
    assert!(!outcome.peer.trusted);

    let peers = a.nearby_peers().await;
    assert_eq!(peers.len(), 1);
    assert_eq!(peers[0].id, *b.device_id());

    a.shutdown().await;
    b.shutdown().await;
}

#[tokio::test]
async fn thermal_throttling_hysteresis_and_paced_transfer() {
    let (dir_a, a) = spawn([81u8; 32], "WarmSender").await;
    let (dir_b, b) = spawn([82u8; 32], "CoolReceiver").await;

    assert!(!a.is_thermal_throttled());
    assert!(!a.set_battery_temp_celsius(41.5));
    assert!(a.set_battery_temp_celsius(43.2));
    assert!(a.is_thermal_throttled());
    // Hysteresis: stays throttled at 40.0°C until below 39.0°C.
    assert!(a.set_battery_temp_celsius(40.0));
    assert!(!a.set_battery_temp_celsius(38.5));
    assert!(!a.is_thermal_throttled());

    // Enable throttling and run a real transfer to verify paced streaming completes cleanly.
    assert!(a.set_battery_temp_celsius(44.0));
    let pin = b.start_pin_pairing(300).await;
    let b_addr = SocketAddr::new(IpAddr::V4(Ipv4Addr::LOCALHOST), b.local_port());
    a.pair_with_pin(b_addr, &pin.pin, true).await.unwrap();

    let file = dir_a.path().join("paced.bin");
    let data = vec![0x99u8; 600 * 1024];
    std::fs::write(&file, &data).unwrap();

    let mut rx_b = b.subscribe();
    let tid = a.send(b.device_id().clone(), vec![file]).await.unwrap();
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

    assert_eq!(
        std::fs::read(dir_b.path().join("downloads").join("paced.bin")).unwrap(),
        data
    );

    a.shutdown().await;
    b.shutdown().await;
}
