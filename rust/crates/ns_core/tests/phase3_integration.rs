use ns_core::{Engine, EngineConfig};
use tempfile::TempDir;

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

#[tokio::test]
async fn hotspot_pairing_qr_embeds_credentials_and_pins_peer() {
    let (_dir_a, a) = spawn([61u8; 32], "iPhoneJoiner").await;
    let (_dir_b, b) = spawn([62u8; 32], "PixelHotspot").await;

    let qr = b
        .create_hotspot_pairing_qr(
            "AndroidShare_9182".into(),
            "k8m2-p9x4".into(),
            "192.168.43.1".into(),
            300,
        )
        .await
        .unwrap();

    assert!(qr.uri.starts_with("nearshare://pair?v=1&d="));
    assert_eq!(
        qr.wifi_qr_uri.as_deref(),
        Some("WIFI:T:WPA;S:AndroidShare_9182;P:k8m2-p9x4;;")
    );
    assert!(qr.wifi_qr.as_ref().unwrap().size >= 21);

    let outcome = a.pair_from_qr_detailed(&qr.uri, true).await.unwrap();
    assert_eq!(outcome.peer.id, *b.device_id());
    assert_eq!(outcome.peer.pubkey, b.public_key_bytes());
    assert!(outcome.peer.trusted);

    let hs = outcome.hotspot.expect("hotspot credentials must be present");
    assert_eq!(hs.ssid, "AndroidShare_9182");
    assert_eq!(hs.psk, "k8m2-p9x4");
    assert_eq!(hs.gateway, "192.168.43.1");
    assert_eq!(hs.port, b.local_port());

    a.shutdown().await;
    b.shutdown().await;
}
