//! Discovery must work both ways even when only one device can see the other,
//! as happens on phones that drop incoming multicast.

use ns_core::{DiscoveredPeer, Engine, EngineConfig, EngineEvent, TransferStatus};
use std::net::{IpAddr, Ipv4Addr, SocketAddr};
use std::time::Duration;
use tempfile::TempDir;
use tokio::sync::broadcast;

async fn spawn(seed: [u8; 32], name: &str) -> (TempDir, Engine) {
    let dir = TempDir::new().unwrap();
    let engine = Engine::start(EngineConfig {
        seed,
        device_name: name.into(),
        device_model: "android".into(),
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

/// What mDNS would report about `engine`.
fn advert_of(engine: &Engine, name: &str) -> DiscoveredPeer {
    DiscoveredPeer {
        id: engine.device_id().clone(),
        pubkey: engine.public_key_bytes(),
        name: name.into(),
        model: "android".into(),
        addrs: vec![SocketAddr::new(
            IpAddr::V4(Ipv4Addr::LOCALHOST),
            engine.local_port(),
        )],
        trusted: false,
    }
}

async fn next_event(rx: &mut broadcast::Receiver<EngineEvent>) -> EngineEvent {
    tokio::time::timeout(Duration::from_secs(15), rx.recv())
        .await
        .expect("timed out waiting for EngineEvent")
        .expect("event channel closed")
}

async fn wait_for_peer(rx: &mut broadcast::Receiver<EngineEvent>, name: &str) -> DiscoveredPeer {
    loop {
        if let EngineEvent::PeerFound(peer) = next_event(rx).await {
            if peer.name == name {
                return peer;
            }
        }
    }
}

#[tokio::test]
async fn a_discovered_device_discovers_back_and_can_reply() {
    let (_da, samsung) = spawn([91; 32], "Samsung").await;
    let (_db, redmi) = spawn([92; 32], "Redmi").await;
    let mut rx = redmi.subscribe();

    samsung.push_external_peer(advert_of(&redmi, "Redmi"));

    let found = wait_for_peer(&mut rx, "Samsung").await;
    assert_eq!(found.id, *samsung.device_id());
    assert!(!found.trusted);
    // The address must lead back to the other device's listening port.
    assert!(found.addrs.iter().all(|a| a.port() == samsung.local_port()));
    assert!(found.addrs[0].is_ipv4(), "IPv4 must not stay IPv6-mapped");
    // Merely being nearby is not a reason to be saved.
    assert!(redmi.devices().unwrap().is_empty());

    samsung.shutdown().await;
    redmi.shutdown().await;
}

#[tokio::test]
async fn renaming_reaches_devices_that_cannot_hear_mdns() {
    let (_da, samsung) = spawn([93; 32], "localhost").await;
    let (_db, redmi) = spawn([94; 32], "Redmi").await;
    let mut rx = redmi.subscribe();

    samsung.push_external_peer(advert_of(&redmi, "Redmi"));
    wait_for_peer(&mut rx, "localhost").await;
    samsung.set_device_name("Galaxy".into()).await;
    wait_for_peer(&mut rx, "Galaxy").await;

    samsung.shutdown().await;
    redmi.shutdown().await;
}

#[tokio::test]
async fn scanning_a_code_makes_the_scanned_device_discover_the_scanner() {
    let (_da, samsung) = spawn([95; 32], "Samsung").await;
    let (_db, redmi) = spawn([96; 32], "Redmi").await;
    let mut rx = redmi.subscribe();

    let qr = redmi.create_pairing_qr(300).await.unwrap();
    samsung.pair_from_qr(&qr.uri, true).await.unwrap();

    let found = wait_for_peer(&mut rx, "Samsung").await;
    // Showing a code proves nothing about who scanned it.
    assert!(!found.trusted);

    samsung.shutdown().await;
    redmi.shutdown().await;
}

#[tokio::test]
async fn sending_after_a_one_way_scan_asks_for_codes_instead_of_failing() {
    let (da, samsung) = spawn([97; 32], "Samsung").await;
    let (db, redmi) = spawn([98; 32], "Redmi").await;

    let qr = redmi.create_pairing_qr(300).await.unwrap();
    samsung.pair_from_qr(&qr.uri, true).await.unwrap();

    let mut rx_s = samsung.subscribe();
    let mut rx_r = redmi.subscribe();
    let file = da.path().join("photo.jpg");
    std::fs::write(&file, b"hello redmi").unwrap();
    let tid = samsung
        .send(redmi.device_id().clone(), vec![file])
        .await
        .unwrap();

    let mut codes = Vec::new();
    for (engine, rx) in [(&samsung, &mut rx_s), (&redmi, &mut rx_r)] {
        loop {
            match next_event(rx).await {
                EngineEvent::SasRequired {
                    session_id,
                    sas_code,
                    ..
                } => {
                    codes.push(sas_code);
                    engine.confirm_sas(session_id, true, true).await.unwrap();
                    break;
                }
                EngineEvent::TransferFinished { error, .. } => panic!("transfer ended: {error:?}"),
                _ => {}
            }
        }
    }
    assert_eq!(codes[0], codes[1]);

    loop {
        if let EngineEvent::TransferFinished {
            transfer_id,
            status,
            error,
        } = next_event(&mut rx_r).await
        {
            assert_eq!(transfer_id, tid);
            assert_eq!(status, TransferStatus::Completed, "err: {error:?}");
            break;
        }
    }
    let got = std::fs::read(db.path().join("downloads").join("photo.jpg")).unwrap();
    assert_eq!(got, b"hello redmi");

    samsung.shutdown().await;
    redmi.shutdown().await;
}

#[tokio::test]
async fn a_lost_announcement_does_not_hide_a_reachable_device() {
    let (_da, a) = spawn([99; 32], "A").await;
    let (_db, b) = spawn([100; 32], "B").await;
    let mut rx = a.subscribe();

    a.push_external_peer(advert_of(&b, "B"));
    wait_for_peer(&mut rx, "B").await;
    a.remove_external_peer(b.device_id().clone());
    tokio::time::sleep(Duration::from_secs(1)).await;
    assert_eq!(a.nearby_peers().await.len(), 1);

    // Once it really is gone, it goes.
    b.shutdown().await;
    a.remove_external_peer(b.device_id().clone());
    loop {
        if let EngineEvent::PeerLost(id) = next_event(&mut rx).await {
            assert_eq!(id, *b.device_id());
            break;
        }
    }
    assert!(a.nearby_peers().await.is_empty());

    a.shutdown().await;
}
