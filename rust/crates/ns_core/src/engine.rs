use crate::discovery::external::ExternalDiscovery;
use crate::discovery::mdns::MdnsDiscovery;
use crate::discovery::{Advert, DiscoveredPeer, Discovery, PeerEvent};
use crate::error::{EngineError, Result};
use crate::identity::{DeviceId, Identity};
use crate::pairing::{
    ActivePinSession, PairingQrInfo, PinPairingInfo, QrPairOutcome, local_lan_addrs,
    run_pake_initiator, run_pake_responder, verified_device_id,
};
use crate::store::{KnownDevice, Store, TransferRecord, TransferStatus};
use crate::tls::{export_sas_keying_material, peer_pubkey_from_connection};
use crate::transfer::{
    CancelToken, ResolvedSendFile, SendSource, build_send_sources, run_receiver, run_sender,
    unix_now,
};
use crate::transport::{Transport, recv_control, send_control};
use futures::StreamExt;
use ns_proto::{
    CancelReason, Control, DeviceInfo, FileMeta, HotspotCredentials, PROTOCOL_VERSION,
    PairingPayload, RejectReason, commit, decode_bootstrap_cbor, decode_pairing_uri,
    encode_bootstrap_cbor, encode_pairing_uri, encode_wifi_qr, format_sas_code, normalize_pin,
    render_qr_matrix, sas_code, verify_commit,
};
use rand::RngCore;
use std::collections::HashMap;
use std::net::SocketAddr;
use std::path::PathBuf;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use tokio::sync::{Mutex, broadcast, oneshot};
use tracing::{debug, info, warn};
use uuid::Uuid;

/// Configuration required to start a Near Share `Engine`.
#[derive(Debug, Clone)]
pub struct EngineConfig {
    /// Persistent 32-byte Ed25519 seed (stored in Keychain/Keystore by the host).
    pub seed: [u8; 32],
    pub device_name: String,
    pub device_model: String,
    pub data_dir: PathBuf,
    pub download_dir: PathBuf,
    /// Enable Rust `mdns-sd` discovery. Disable on iOS when using the native Bonjour shim
    /// or in loopback tests.
    pub enable_mdns: bool,
    /// Automatically accept incoming offers from already-trusted devices.
    pub auto_accept_trusted: bool,
    /// UDP port to bind (0 for ephemeral).
    pub bind_port: u16,
}

/// High-level events pushed from the Rust engine to the UI / CLI.
#[derive(Debug, Clone)]
pub enum EngineEvent {
    PeerFound(DiscoveredPeer),
    PeerLost(DeviceId),
    SasRequired {
        session_id: Uuid,
        peer_id: DeviceId,
        peer_name: String,
        sas_code: String,
        is_initiator: bool,
    },
    IncomingOffer {
        transfer_id: Uuid,
        peer_id: DeviceId,
        peer_name: String,
        files: Vec<FileMeta>,
        total_bytes: u64,
        peer_trusted: bool,
    },
    TransferProgress {
        transfer_id: Uuid,
        bytes_done: u64,
        total_bytes: u64,
        files_done: u32,
        total_files: u32,
        speed_bps: u64,
    },
    TransferFinished {
        transfer_id: Uuid,
        status: TransferStatus,
        error: Option<String>,
    },
    PeerPaired {
        peer_id: DeviceId,
        peer_name: String,
    },
}

struct SasDecision {
    matches: bool,
    trust: bool,
}

struct SharedState {
    identity: Identity,
    device_name: Mutex<String>,
    device_model: String,
    download_dir: Mutex<PathBuf>,
    auto_accept_trusted: Mutex<bool>,
    transport: Transport,
    store: Store,
    external_discovery: ExternalDiscovery,
    mdns_discovery: Option<MdnsDiscovery>,
    peers: Mutex<HashMap<DeviceId, DiscoveredPeer>>,
    events_tx: broadcast::Sender<EngineEvent>,
    pending_sas: Mutex<HashMap<Uuid, oneshot::Sender<SasDecision>>>,
    pending_offers: Mutex<HashMap<Uuid, oneshot::Sender<bool>>>,
    active_cancels: Mutex<HashMap<Uuid, CancelToken>>,
    active_pin: Mutex<Option<ActivePinSession>>,
    thermal_throttled: Arc<AtomicBool>,
}

/// Main Near Share engine handle. Thread-safe and cloneable.
#[derive(Clone)]
pub struct Engine {
    state: Arc<SharedState>,
}

impl Engine {
    /// Initialize identity, SQLite store, QUIC endpoint, and discovery, and start
    /// the background listener loop.
    pub async fn start(cfg: EngineConfig) -> Result<Self> {
        let identity = Identity::from_seed(cfg.seed)?;
        let db_path = cfg.data_dir.join("near_share.db");
        let store = Store::open(&db_path)?;
        store.fail_unfinished_transfers(unix_now())?;
        tokio::fs::create_dir_all(&cfg.download_dir).await?;

        let transport = Transport::bind(&identity, cfg.bind_port)?;
        let external_discovery = ExternalDiscovery::new();
        let mdns_discovery = if cfg.enable_mdns {
            match MdnsDiscovery::new(identity.device_id().clone()) {
                Ok(m) => {
                    let advert = Advert {
                        device_id: identity.device_id().clone(),
                        pubkey: identity.public_key_bytes(),
                        name: cfg.device_name.clone(),
                        model: cfg.device_model.clone(),
                        port: transport.port(),
                    };
                    if let Err(e) = m.advertise(&advert).await {
                        warn!(error = %e, "mDNS advertise failed; continuing without mDNS");
                    }
                    Some(m)
                }
                Err(e) => {
                    warn!(error = %e, "mDNS init failed; continuing without mDNS");
                    None
                }
            }
        } else {
            None
        };

        let (events_tx, _) = broadcast::channel(256);

        let state = Arc::new(SharedState {
            identity,
            device_name: Mutex::new(cfg.device_name),
            device_model: cfg.device_model,
            download_dir: Mutex::new(cfg.download_dir),
            auto_accept_trusted: Mutex::new(cfg.auto_accept_trusted),
            transport,
            store,
            external_discovery,
            mdns_discovery,
            peers: Mutex::new(HashMap::new()),
            events_tx,
            pending_sas: Mutex::new(HashMap::new()),
            pending_offers: Mutex::new(HashMap::new()),
            active_cancels: Mutex::new(HashMap::new()),
            active_pin: Mutex::new(None),
            thermal_throttled: Arc::new(AtomicBool::new(false)),
        });

        let engine = Self { state };
        engine.spawn_discovery_loops();
        engine.spawn_accept_loop();

        info!(
            device_id = %engine.device_id(),
            port = engine.local_port(),
            "Near Share engine started"
        );
        Ok(engine)
    }

    pub fn device_id(&self) -> &DeviceId {
        self.state.identity.device_id()
    }

    pub fn public_key_bytes(&self) -> [u8; 32] {
        self.state.identity.public_key_bytes()
    }

    pub fn local_port(&self) -> u16 {
        self.state.transport.port()
    }

    pub fn local_addr(&self) -> SocketAddr {
        self.state.transport.local_addr()
    }

    /// Subscribe to the live stream of engine events.
    pub fn subscribe(&self) -> broadcast::Receiver<EngineEvent> {
        self.state.events_tx.subscribe()
    }

    /// Push a peer discovered by an external platform shim (e.g., iOS Bonjour) or tests.
    pub fn push_external_peer(&self, peer: DiscoveredPeer) {
        self.state.external_discovery.push_found(peer);
    }

    /// Notify that an externally discovered peer disappeared.
    pub fn remove_external_peer(&self, id: DeviceId) {
        self.state.external_discovery.push_lost(id);
    }

    /// Return the current snapshot of discovered nearby peers.
    pub async fn nearby_peers(&self) -> Vec<DiscoveredPeer> {
        self.state.peers.lock().await.values().cloned().collect()
    }

    /// Update the local display name.
    pub async fn set_device_name(&self, name: String) {
        *self.state.device_name.lock().await = name.clone();
        if let Some(ref mdns) = self.state.mdns_discovery {
            let advert = Advert {
                device_id: self.device_id().clone(),
                pubkey: self.public_key_bytes(),
                name,
                model: self.state.device_model.clone(),
                port: self.local_port(),
            };
            if let Err(e) = mdns.advertise(&advert).await {
                warn!(error = %e, "could not advertise the new device name");
            }
        }
    }

    /// Update the download directory for future received transfers.
    pub async fn set_download_dir(&self, dir: PathBuf) -> Result<()> {
        tokio::fs::create_dir_all(&dir).await?;
        *self.state.download_dir.lock().await = dir;
        Ok(())
    }

    /// Toggle auto-accepting incoming transfers from trusted devices.
    pub async fn set_auto_accept_trusted(&self, enabled: bool) {
        *self.state.auto_accept_trusted.lock().await = enabled;
    }

    /// Initiate sending files or directories to a discovered peer with a freshly generated transfer ID.
    pub async fn send(&self, peer_id: DeviceId, files: Vec<PathBuf>) -> Result<Uuid> {
        self.send_with_id(peer_id, files, Uuid::new_v4()).await
    }

    /// Initiate (or resume) sending files or directories using an explicit `transfer_id`.
    pub async fn send_with_id(
        &self,
        peer_id: DeviceId,
        files: Vec<PathBuf>,
        transfer_id: Uuid,
    ) -> Result<Uuid> {
        let sources = files.into_iter().map(SendSource::Path).collect();
        self.send_sources_with_id(peer_id, sources, transfer_id).await
    }

    /// Initiate sending from mixed sources (file paths, directories, or Unix file descriptors).
    pub async fn send_sources(&self, peer_id: DeviceId, sources: Vec<SendSource>) -> Result<Uuid> {
        self.send_sources_with_id(peer_id, sources, Uuid::new_v4()).await
    }

    /// Initiate (or resume) sending from mixed sources using an explicit `transfer_id`.
    pub async fn send_sources_with_id(
        &self,
        peer_id: DeviceId,
        sources: Vec<SendSource>,
        transfer_id: Uuid,
    ) -> Result<Uuid> {
        let peer = self
            .state
            .peers
            .lock()
            .await
            .get(&peer_id)
            .cloned()
            .ok_or_else(|| EngineError::PeerNotFound(peer_id.to_string()))?;

        let file_metas = build_send_sources(sources).await?;
        let cancel = CancelToken::default();
        self.state
            .active_cancels
            .lock()
            .await
            .insert(transfer_id, cancel.clone());

        let state = self.state.clone();
        tokio::spawn(async move {
            let res = run_outbound_session(
                state.clone(),
                peer,
                file_metas,
                transfer_id,
                cancel,
            )
            .await;
            state.active_cancels.lock().await.remove(&transfer_id);
            match res {
                Ok(()) => {
                    let _ = state.events_tx.send(EngineEvent::TransferFinished {
                        transfer_id,
                        status: TransferStatus::Completed,
                        error: None,
                    });
                }
                Err(e) => {
                    let status = match &e {
                        EngineError::Cancelled(_) => TransferStatus::Cancelled,
                        EngineError::Rejected(_) => TransferStatus::Rejected,
                        _ => TransferStatus::Failed,
                    };
                    // Early exits (lost connection, protocol error) would
                    // otherwise leave the record pending or in progress forever.
                    let _ = state.store.update_transfer_status(
                        transfer_id,
                        status,
                        Some(unix_now()),
                    );
                    let _ = state.events_tx.send(EngineEvent::TransferFinished {
                        transfer_id,
                        status,
                        error: Some(e.to_string()),
                    });
                }
            }
        });

        Ok(transfer_id)
    }

    /// Confirm or reject a pending SAS verification prompt.
    pub async fn confirm_sas(&self, session_id: Uuid, matches: bool, trust: bool) -> Result<()> {
        let tx = self
            .state
            .pending_sas
            .lock()
            .await
            .remove(&session_id)
            .ok_or_else(|| EngineError::TransferNotFound(session_id.to_string()))?;
        let _ = tx.send(SasDecision { matches, trust });
        Ok(())
    }

    /// Accept or decline an incoming transfer offer.
    pub async fn respond_offer(&self, transfer_id: Uuid, accept: bool) -> Result<()> {
        let tx = self
            .state
            .pending_offers
            .lock()
            .await
            .remove(&transfer_id)
            .ok_or_else(|| EngineError::TransferNotFound(transfer_id.to_string()))?;
        let _ = tx.send(accept);
        Ok(())
    }

    /// Cancel an active transfer (sending or receiving).
    pub async fn cancel(&self, transfer_id: Uuid) -> Result<()> {
        if let Some(token) = self.state.active_cancels.lock().await.get(&transfer_id) {
            token.cancel();
            return Ok(());
        }
        if let Some(tx) = self.state.pending_offers.lock().await.remove(&transfer_id) {
            let _ = tx.send(false);
            return Ok(());
        }
        Err(EngineError::TransferNotFound(transfer_id.to_string()))
    }

    /// Retrieve recent transfer history from SQLite.
    pub fn history(&self, limit: u32) -> Result<Vec<TransferRecord>> {
        self.state.store.list_history(limit)
    }

    /// Retrieve all known and trusted devices from SQLite.
    pub fn devices(&self) -> Result<Vec<KnownDevice>> {
        self.state.store.list_devices()
    }

    /// Mark or unmark a known device as trusted.
    pub async fn set_trusted(&self, id: &DeviceId, trusted: bool) -> Result<()> {
        apply_trust(&self.state, id, trusted).await
    }

    /// Rename a known/trusted device locally.
    pub async fn rename_device(&self, id: &DeviceId, name: String) -> Result<()> {
        let trimmed = name.trim();
        if trimmed.is_empty() {
            return Err(EngineError::Protocol("device name cannot be empty".into()));
        }
        self.state.store.rename_device(id, trimmed)?;
        if let Some(peer) = self.state.peers.lock().await.get_mut(id) {
            peer.name = trimmed.to_string();
            let _ = self.state.events_tx.send(EngineEvent::PeerFound(peer.clone()));
        }
        Ok(())
    }

    /// Generate a QR code pairing URI and boolean matrix for this device.
    pub async fn create_pairing_qr(&self, ttl_secs: u64) -> Result<PairingQrInfo> {
        let addrs = local_lan_addrs(self.local_port());
        let expires_at = unix_now() + ttl_secs as i64;
        let payload = PairingPayload {
            version: 1,
            device_id: self.device_id().to_string(),
            pubkey: self.public_key_bytes(),
            name: self.state.device_name.lock().await.clone(),
            model: self.state.device_model.clone(),
            addrs: addrs.clone(),
            expires_at,
            hotspot: None,
        };
        let uri = encode_pairing_uri(&payload)
            .map_err(|e| EngineError::Pairing(e.to_string()))?;
        let qr = render_qr_matrix(&uri)
            .map_err(|e| EngineError::Pairing(e.to_string()))?;
        Ok(PairingQrInfo {
            uri,
            qr,
            addrs,
            expires_at,
            wifi_qr_uri: None,
            wifi_qr: None,
        })
    }

    /// Generate a hotspot / Wi-Fi Direct pairing QR containing both the pinned
    /// Ed25519 identity and the ephemeral Wi-Fi credentials, plus a standard
    /// `WIFI:T:WPA;...` QR matrix for native OS cameras.
    pub async fn create_hotspot_pairing_qr(
        &self,
        ssid: String,
        psk: String,
        gateway: String,
        ttl_secs: u64,
    ) -> Result<PairingQrInfo> {
        let port = self.local_port();
        let addr = format!("{gateway}:{port}");
        let addrs = vec![addr];
        let expires_at = unix_now() + ttl_secs as i64;
        let payload = PairingPayload {
            version: 1,
            device_id: self.device_id().to_string(),
            pubkey: self.public_key_bytes(),
            name: self.state.device_name.lock().await.clone(),
            model: self.state.device_model.clone(),
            addrs: addrs.clone(),
            expires_at,
            hotspot: Some(HotspotCredentials {
                ssid: ssid.clone(),
                psk: psk.clone(),
                gateway,
                port,
            }),
        };
        let uri = encode_pairing_uri(&payload)
            .map_err(|e| EngineError::Pairing(e.to_string()))?;
        let qr = render_qr_matrix(&uri)
            .map_err(|e| EngineError::Pairing(e.to_string()))?;
        let wifi_uri = encode_wifi_qr(&ssid, &psk);
        let wifi_qr = render_qr_matrix(&wifi_uri)
            .map_err(|e| EngineError::Pairing(e.to_string()))?;
        Ok(PairingQrInfo {
            uri,
            qr,
            addrs,
            expires_at,
            wifi_qr_uri: Some(wifi_uri),
            wifi_qr: Some(wifi_qr),
        })
    }

    /// Parse a scanned/pasted QR pairing URI, verify its key commitment, persist
    /// the peer, and add it to the nearby peers list immediately.
    pub async fn pair_from_qr(&self, uri: &str, trust: bool) -> Result<DiscoveredPeer> {
        Ok(self.pair_from_qr_detailed(uri, trust).await?.peer)
    }

    /// Update battery temperature (°C) from OS telemetry. Enables 15% backpressure
    /// pacing above 42.0°C and releases it once cooled below 39.0°C (hysteresis).
    pub fn set_battery_temp_celsius(&self, temp_c: f32) -> bool {
        let was = self.state.thermal_throttled.load(Ordering::Relaxed);
        let next = if temp_c > 42.0 {
            true
        } else if temp_c < 39.0 {
            false
        } else {
            was
        };
        self.state.thermal_throttled.store(next, Ordering::Relaxed);
        next
    }

    pub fn is_thermal_throttled(&self) -> bool {
        self.state.thermal_throttled.load(Ordering::Relaxed)
    }

    /// Encode this device's compact CBOR proximity bootstrap payload for BLE GATT
    /// characteristic reads and Android NFC HCE responses.
    pub async fn encode_proximity_bootstrap(&self, ttl_secs: u64) -> Result<Vec<u8>> {
        let addrs = local_lan_addrs(self.local_port());
        let payload = PairingPayload {
            version: 1,
            device_id: self.device_id().to_string(),
            pubkey: self.public_key_bytes(),
            name: self.state.device_name.lock().await.clone(),
            model: self.state.device_model.clone(),
            addrs,
            expires_at: unix_now() + ttl_secs as i64,
            hotspot: None,
        };
        encode_bootstrap_cbor(&payload).map_err(|e| EngineError::Pairing(e.to_string()))
    }

    /// Decode and validate a compact CBOR bootstrap payload received over BLE GATT
    /// or NFC tap, pinning the peer and adding it to Nearby immediately.
    pub async fn ingest_proximity_bootstrap(
        &self,
        cbor: &[u8],
        trust: bool,
    ) -> Result<QrPairOutcome> {
        let payload = decode_bootstrap_cbor(cbor, unix_now())
            .map_err(|e| EngineError::Pairing(e.to_string()))?;
        self.ingest_pairing_payload(payload, trust).await
    }

    /// Parse a QR pairing URI and also return any embedded hotspot credentials
    /// so the caller can programmatically join the peer's Wi-Fi hotspot.
    pub async fn pair_from_qr_detailed(&self, uri: &str, trust: bool) -> Result<QrPairOutcome> {
        let payload = decode_pairing_uri(uri, unix_now())
            .map_err(|e| EngineError::Pairing(e.to_string()))?;
        self.ingest_pairing_payload(payload, trust).await
    }

    async fn ingest_pairing_payload(
        &self,
        payload: PairingPayload,
        trust: bool,
    ) -> Result<QrPairOutcome> {
        let peer_id = verified_device_id(&payload)?;
        let addrs: Vec<SocketAddr> = payload
            .addrs
            .iter()
            .filter_map(|s| s.parse().ok())
            .collect();
        if addrs.is_empty() {
            return Err(EngineError::Pairing(
                "pairing payload contains no valid socket addresses".into(),
            ));
        }

        self.state.store.upsert_device(&KnownDevice {
            id: peer_id.clone(),
            pubkey: payload.pubkey,
            name: payload.name.clone(),
            model: payload.model.clone(),
            trusted: trust,
            last_seen: unix_now(),
        })?;

        let peer = DiscoveredPeer {
            id: peer_id.clone(),
            pubkey: payload.pubkey,
            name: payload.name.clone(),
            model: payload.model,
            addrs,
            trusted: trust,
        };
        self.state
            .peers
            .lock()
            .await
            .insert(peer_id.clone(), peer.clone());
        let _ = self.state.events_tx.send(EngineEvent::PeerFound(peer.clone()));
        let _ = self.state.events_tx.send(EngineEvent::PeerPaired {
            peer_id,
            peer_name: payload.name,
        });
        Ok(QrPairOutcome {
            peer,
            hotspot: payload.hotspot,
        })
    }

    /// Start a 6-digit PIN pairing window (single-use, max 3 attempts).
    pub async fn start_pin_pairing(&self, ttl_secs: u64) -> PinPairingInfo {
        let session = ActivePinSession::generate(unix_now(), ttl_secs);
        let info = PinPairingInfo {
            pin: session.formatted_pin.clone(),
            addrs: local_lan_addrs(self.local_port()),
            expires_at: session.expires_at,
        };
        *self.state.active_pin.lock().await = Some(session);
        info
    }

    /// Cancel any active 6-digit PIN pairing window.
    pub async fn stop_pin_pairing(&self) {
        *self.state.active_pin.lock().await = None;
    }

    /// Pair with a remote device over QUIC using its socket address and 6-digit PIN (SPAKE2).
    pub async fn pair_with_pin(
        &self,
        addr: SocketAddr,
        pin: &str,
        trust: bool,
    ) -> Result<DiscoveredPeer> {
        let normalized = normalize_pin(pin)
            .ok_or_else(|| EngineError::Pairing("PIN must be exactly 6 digits".into()))?;

        let conn = self
            .state
            .transport
            .connect_any(&[addr], "pin.nearshare.local")
            .await?;
        let peer_pubkey = peer_pubkey_from_connection(&conn)?;
        let peer_id = DeviceId::from_pubkey(&peer_pubkey);

        let (mut ctrl_send, mut ctrl_recv) = conn
            .open_bi()
            .await
            .map_err(|e| EngineError::Transport(format!("open pake bi-stream: {e}")))?;

        let my_name = self.state.device_name.lock().await.clone();
        send_control(
            &mut ctrl_send,
            &Control::Hello {
                proto: PROTOCOL_VERSION,
                device: DeviceInfo {
                    id: self.device_id().to_string(),
                    name: my_name,
                    model: self.state.device_model.clone(),
                },
            },
        )
        .await?;

        let peer_device = match recv_control(&mut ctrl_recv).await? {
            Control::Hello { proto, device } if proto == PROTOCOL_VERSION => device,
            other => {
                return Err(EngineError::Protocol(format!(
                    "expected Hello v{PROTOCOL_VERSION}, got {other:?}"
                )));
            }
        };

        run_pake_initiator(&conn, &mut ctrl_send, &mut ctrl_recv, &normalized).await?;

        self.state.store.upsert_device(&KnownDevice {
            id: peer_id.clone(),
            pubkey: peer_pubkey,
            name: peer_device.name.clone(),
            model: peer_device.model.clone(),
            trusted: trust,
            last_seen: unix_now(),
        })?;

        let peer = DiscoveredPeer {
            id: peer_id.clone(),
            pubkey: peer_pubkey,
            name: peer_device.name.clone(),
            model: peer_device.model,
            addrs: vec![addr],
            trusted: trust,
        };
        self.state
            .peers
            .lock()
            .await
            .insert(peer_id.clone(), peer.clone());
        let _ = self.state.events_tx.send(EngineEvent::PeerFound(peer.clone()));
        let _ = self.state.events_tx.send(EngineEvent::PeerPaired {
            peer_id,
            peer_name: peer_device.name,
        });
        conn.close(0u32.into(), b"paired");
        Ok(peer)
    }

    /// Gracefully shut down discovery and the QUIC endpoint.
    pub async fn shutdown(&self) {
        if let Some(ref mdns) = self.state.mdns_discovery {
            mdns.shutdown().await;
        }
        self.state.external_discovery.shutdown().await;
        self.state.transport.close();
    }

    fn spawn_discovery_loops(&self) {
        let ext_stream = self.state.external_discovery.events();
        self.spawn_peer_event_consumer(ext_stream);

        if let Some(ref mdns) = self.state.mdns_discovery {
            let mdns_stream = mdns.events();
            self.spawn_peer_event_consumer(mdns_stream);
        }
    }

    fn spawn_peer_event_consumer(&self, mut stream: futures::stream::BoxStream<'static, PeerEvent>) {
        let state = self.state.clone();
        tokio::spawn(async move {
            while let Some(ev) = stream.next().await {
                match ev {
                    PeerEvent::Found(mut peer) => {
                        if let Ok(Some(known)) = state.store.get_device(&peer.id) {
                            peer.trusted = known.trusted;
                        }
                        if let Ok(Some(alias)) = state.store.device_alias(&peer.id) {
                            peer.name = alias;
                        }
                        state
                            .peers
                            .lock()
                            .await
                            .insert(peer.id.clone(), peer.clone());
                        let _ = state.events_tx.send(EngineEvent::PeerFound(peer));
                    }
                    PeerEvent::Lost(id) => {
                        state.peers.lock().await.remove(&id);
                        let _ = state.events_tx.send(EngineEvent::PeerLost(id));
                    }
                }
            }
        });
    }

    fn spawn_accept_loop(&self) {
        let state = self.state.clone();
        tokio::spawn(async move {
            while let Some(incoming) = state.transport.accept().await {
                let state = state.clone();
                tokio::spawn(async move {
                    if let Err(e) = handle_inbound_connection(state, incoming).await {
                        debug!(error = %e, "inbound connection ended");
                    }
                });
            }
        });
    }
}

/// Persist a trust change and refresh the peer in the nearby list, so the UI
/// does not keep showing the old state until the peer is rediscovered.
async fn apply_trust(state: &SharedState, id: &DeviceId, trusted: bool) -> Result<()> {
    state.store.set_trusted(id, trusted)?;
    if let Some(peer) = state.peers.lock().await.get_mut(id) {
        peer.trusted = trusted;
        let _ = state.events_tx.send(EngineEvent::PeerFound(peer.clone()));
    }
    Ok(())
}

/// Tell the UI that a prompt no longer needs an answer because the peer left.
fn withdraw_prompt(state: &SharedState, id: Uuid) -> EngineError {
    let err = EngineError::Cancelled(CancelReason::UserCancelled);
    let _ = state.events_tx.send(EngineEvent::TransferFinished {
        transfer_id: id,
        status: TransferStatus::Cancelled,
        error: Some(err.to_string()),
    });
    err
}

async fn run_outbound_session(
    state: Arc<SharedState>,
    peer: DiscoveredPeer,
    files: Vec<(FileMeta, ResolvedSendFile)>,
    transfer_id: Uuid,
    cancel: CancelToken,
) -> Result<()> {
    let sni = format!("{}.nearshare.local", peer.id);
    let conn = state.transport.connect_any(&peer.addrs, &sni).await?;

    // Pin peer's TLS Ed25519 public key against discovered key.
    let actual_pubkey = peer_pubkey_from_connection(&conn)?;
    if actual_pubkey != peer.pubkey {
        conn.close(1u32.into(), b"key mismatch");
        return Err(EngineError::PeerKeyMismatch {
            expected: hex::encode(peer.pubkey),
            actual: hex::encode(actual_pubkey),
        });
    }

    let (mut ctrl_send, mut ctrl_recv) = conn
        .open_bi()
        .await
        .map_err(|e| EngineError::Transport(format!("open control bi-stream: {e}")))?;

    // Mutual Hello exchange.
    let my_name = state.device_name.lock().await.clone();
    send_control(
        &mut ctrl_send,
        &Control::Hello {
            proto: PROTOCOL_VERSION,
            device: DeviceInfo {
                id: state.identity.device_id().to_string(),
                name: my_name,
                model: state.device_model.clone(),
            },
        },
    )
    .await?;

    let peer_device = match recv_control(&mut ctrl_recv).await? {
        Control::Hello { proto, device } if proto == PROTOCOL_VERSION => device,
        other => {
            return Err(EngineError::Protocol(format!(
                "expected Hello v{PROTOCOL_VERSION}, got {other:?}"
            )));
        }
    };

    let known = state.store.get_device(&peer.id)?;
    let is_trusted = known.as_ref().is_some_and(|d| d.trusted && d.pubkey == actual_pubkey);
    state.store.upsert_device(&KnownDevice {
        id: peer.id.clone(),
        pubkey: actual_pubkey,
        name: peer_device.name.clone(),
        model: peer_device.model.clone(),
        trusted: is_trusted,
        last_seen: unix_now(),
    })?;

    // Commit-reveal SAS if peer is not yet trusted.
    if !is_trusted {
        let mut n_a = [0u8; 32];
        rand::thread_rng().fill_bytes(&mut n_a);
        send_control(&mut ctrl_send, &Control::SasCommit { hash: commit(&n_a) }).await?;

        let n_b = match recv_control(&mut ctrl_recv).await? {
            Control::SasNonce { nonce } => nonce,
            Control::Cancel { reason } => return Err(EngineError::Cancelled(reason)),
            other => {
                return Err(EngineError::Protocol(format!(
                    "expected SasNonce, got {other:?}"
                )));
            }
        };

        send_control(&mut ctrl_send, &Control::SasReveal { nonce: n_a }).await?;

        let exporter = export_sas_keying_material(&conn)?;
        let code = format_sas_code(sas_code(&exporter, &n_a, &n_b));

        let (tx, rx) = oneshot::channel();
        state.pending_sas.lock().await.insert(transfer_id, tx);
        let _ = state.events_tx.send(EngineEvent::SasRequired {
            session_id: transfer_id,
            peer_id: peer.id.clone(),
            peer_name: peer_device.name.clone(),
            sas_code: code,
            is_initiator: true,
        });

        let decision = tokio::select! {
            _ = cancel.cancelled() => {
                state.pending_sas.lock().await.remove(&transfer_id);
                let _ = send_control(&mut ctrl_send, &Control::Cancel { reason: CancelReason::UserCancelled }).await;
                return Err(EngineError::Cancelled(CancelReason::UserCancelled));
            }
            res = rx => res.unwrap_or(SasDecision { matches: false, trust: false }),
        };

        if !decision.matches {
            let _ = send_control(
                &mut ctrl_send,
                &Control::Cancel {
                    reason: CancelReason::SasMismatch,
                },
            )
            .await;
            return Err(EngineError::SasRejected);
        }
        if decision.trust {
            let _ = apply_trust(&state, &peer.id, true).await;
        }
    }

    let events_tx = state.events_tx.clone();
    run_sender(
        conn,
        ctrl_send,
        ctrl_recv,
        transfer_id,
        peer.id,
        peer_device.name,
        files,
        state.store.clone(),
        cancel,
        state.thermal_throttled.clone(),
        move |p| {
            let _ = events_tx.send(EngineEvent::TransferProgress {
                transfer_id: p.transfer_id,
                bytes_done: p.bytes_done,
                total_bytes: p.total_bytes,
                files_done: p.files_done,
                total_files: p.total_files,
                speed_bps: p.speed_bps,
            });
        },
    )
    .await
}

async fn handle_inbound_connection(
    state: Arc<SharedState>,
    incoming: quinn::Incoming,
) -> Result<()> {
    let conn = incoming
        .await
        .map_err(|e| EngineError::Transport(format!("accept quic conn: {e}")))?;

    let peer_pubkey = peer_pubkey_from_connection(&conn)?;
    let peer_id = DeviceId::from_pubkey(&peer_pubkey);

    // Reject if we already know this DeviceId under a different public key.
    let known = state.store.get_device(&peer_id)?;
    if let Some(ref dev) = known {
        if dev.pubkey != peer_pubkey {
            conn.close(1u32.into(), b"key mismatch");
            return Err(EngineError::PeerKeyMismatch {
                expected: hex::encode(dev.pubkey),
                actual: hex::encode(peer_pubkey),
            });
        }
    }
    let mut is_trusted = known.as_ref().is_some_and(|d| d.trusted);

    let (mut ctrl_send, mut ctrl_recv) = conn
        .accept_bi()
        .await
        .map_err(|e| EngineError::Transport(format!("accept control bi-stream: {e}")))?;

    let peer_device = match recv_control(&mut ctrl_recv).await? {
        Control::Hello { proto, device } if proto == PROTOCOL_VERSION => device,
        other => {
            return Err(EngineError::Protocol(format!(
                "expected Hello v{PROTOCOL_VERSION}, got {other:?}"
            )));
        }
    };

    let my_name = state.device_name.lock().await.clone();
    send_control(
        &mut ctrl_send,
        &Control::Hello {
            proto: PROTOCOL_VERSION,
            device: DeviceInfo {
                id: state.identity.device_id().to_string(),
                name: my_name,
                model: state.device_model.clone(),
            },
        },
    )
    .await?;

    state.store.upsert_device(&KnownDevice {
        id: peer_id.clone(),
        pubkey: peer_pubkey,
        name: peer_device.name.clone(),
        model: peer_device.model.clone(),
        trusted: is_trusted,
        last_seen: unix_now(),
    })?;

    // Next control frame is `PakeInit` (PIN pairing), `SasCommit` (untrusted transfer), or `Offer`.
    let next_msg = recv_control(&mut ctrl_recv).await?;
    let offer_msg = match next_msg {
        Control::PakeInit { msg: msg_a } => {
            // Check active PIN session and decrement attempts immediately (max 3 attempts).
            let pin_opt = {
                let mut guard = state.active_pin.lock().await;
                let now = unix_now();
                if let Some(sess) = guard.as_mut() {
                    if now > sess.expires_at || sess.attempts_left == 0 {
                        *guard = None;
                        None
                    } else {
                        sess.attempts_left -= 1;
                        let pin = (*sess.normalized_pin).clone();
                        if sess.attempts_left == 0 {
                            *guard = None;
                        }
                        Some(pin)
                    }
                } else {
                    None
                }
            };

            let Some(pin) = pin_opt else {
                let _ = send_control(
                    &mut ctrl_send,
                    &Control::Cancel {
                        reason: CancelReason::SasMismatch,
                    },
                )
                .await;
                let _ = ctrl_send.finish();
                let _ =
                    tokio::time::timeout(std::time::Duration::from_secs(1), ctrl_send.stopped())
                        .await;
                return Err(EngineError::Pairing(
                    "no active PIN pairing session or max attempts exceeded".into(),
                ));
            };

            run_pake_responder(&conn, &mut ctrl_send, &mut ctrl_recv, &msg_a, &pin).await?;

            // Single-use PIN succeeded: clear session and trust peer.
            // Leave a newer PIN alone if one was generated in the meantime.
            {
                let mut guard = state.active_pin.lock().await;
                if guard.as_ref().is_some_and(|sess| *sess.normalized_pin == pin) {
                    *guard = None;
                }
            }
            apply_trust(&state, &peer_id, true).await?;
            let _ = state.events_tx.send(EngineEvent::PeerPaired {
                peer_id,
                peer_name: peer_device.name,
            });
            return Ok(());
        }
        Control::SasCommit { hash } => {
            let mut n_b = [0u8; 32];
            rand::thread_rng().fill_bytes(&mut n_b);
            send_control(&mut ctrl_send, &Control::SasNonce { nonce: n_b }).await?;

            let n_a = match recv_control(&mut ctrl_recv).await? {
                Control::SasReveal { nonce } => nonce,
                Control::Cancel { reason } => return Err(EngineError::Cancelled(reason)),
                other => {
                    return Err(EngineError::Protocol(format!(
                        "expected SasReveal, got {other:?}"
                    )));
                }
            };

            if !verify_commit(&hash, &n_a) {
                let _ = send_control(
                    &mut ctrl_send,
                    &Control::Cancel {
                        reason: CancelReason::ProtocolError,
                    },
                )
                .await;
                return Err(EngineError::Protocol("SAS commitment verification failed".into()));
            }

            let exporter = export_sas_keying_material(&conn)?;
            let code = format_sas_code(sas_code(&exporter, &n_a, &n_b));
            let session_id = Uuid::new_v4();

            let (tx, rx) = oneshot::channel();
            state.pending_sas.lock().await.insert(session_id, tx);
            let _ = state.events_tx.send(EngineEvent::SasRequired {
                session_id,
                peer_id: peer_id.clone(),
                peer_name: peer_device.name.clone(),
                sas_code: code,
                is_initiator: false,
            });

            let decision = tokio::select! {
                res = rx => res.unwrap_or(SasDecision { matches: false, trust: false }),
                _ = conn.closed() => {
                    state.pending_sas.lock().await.remove(&session_id);
                    return Err(withdraw_prompt(&state, session_id));
                }
            };
            if !decision.matches {
                let _ = send_control(
                    &mut ctrl_send,
                    &Control::Cancel {
                        reason: CancelReason::SasMismatch,
                    },
                )
                .await;
                return Err(EngineError::SasRejected);
            }
            if decision.trust {
                let _ = apply_trust(&state, &peer_id, true).await;
                is_trusted = true;
            }

            recv_control(&mut ctrl_recv).await?
        }
        other => {
            if !is_trusted {
                let _ = send_control(
                    &mut ctrl_send,
                    &Control::Cancel {
                        reason: CancelReason::ProtocolError,
                    },
                )
                .await;
                return Err(EngineError::Protocol(
                    "untrusted peer attempted to skip SAS verification".into(),
                ));
            }
            other
        }
    };

    let (transfer_id, files) = match offer_msg {
        Control::Offer { transfer_id, files } => (transfer_id, files),
        Control::Cancel { reason } => return Err(EngineError::Cancelled(reason)),
        other => {
            return Err(EngineError::Protocol(format!(
                "expected Offer, got {other:?}"
            )));
        }
    };

    let total_bytes: u64 = files.iter().map(|f| f.size).sum();
    let auto_accept = *state.auto_accept_trusted.lock().await;

    let accepted = if is_trusted && auto_accept {
        true
    } else {
        let (tx, rx) = oneshot::channel();
        state.pending_offers.lock().await.insert(transfer_id, tx);
        let _ = state.events_tx.send(EngineEvent::IncomingOffer {
            transfer_id,
            peer_id: peer_id.clone(),
            peer_name: peer_device.name.clone(),
            files: files.clone(),
            total_bytes,
            peer_trusted: is_trusted,
        });
        tokio::select! {
            res = rx => res.unwrap_or(false),
            _ = conn.closed() => {
                state.pending_offers.lock().await.remove(&transfer_id);
                return Err(withdraw_prompt(&state, transfer_id));
            }
        }
    };

    if !accepted {
        let _ = send_control(
            &mut ctrl_send,
            &Control::Reject {
                reason: RejectReason::Declined,
            },
        )
        .await;
        let _ = ctrl_send.finish();
        let _ = tokio::time::timeout(std::time::Duration::from_secs(2), ctrl_send.stopped()).await;
        let _ = state.events_tx.send(EngineEvent::TransferFinished {
            transfer_id,
            status: TransferStatus::Rejected,
            error: None,
        });
        return Ok(());
    }

    let cancel = CancelToken::default();
    state
        .active_cancels
        .lock()
        .await
        .insert(transfer_id, cancel.clone());
    let download_dir = state.download_dir.lock().await.clone();
    let events_tx = state.events_tx.clone();

    let res = run_receiver(
        conn,
        ctrl_send,
        ctrl_recv,
        transfer_id,
        peer_id,
        peer_device.name,
        files,
        download_dir,
        state.store.clone(),
        cancel,
        state.thermal_throttled.clone(),
        move |p| {
            let _ = events_tx.send(EngineEvent::TransferProgress {
                transfer_id: p.transfer_id,
                bytes_done: p.bytes_done,
                total_bytes: p.total_bytes,
                files_done: p.files_done,
                total_files: p.total_files,
                speed_bps: p.speed_bps,
            });
        },
    )
    .await;

    state.active_cancels.lock().await.remove(&transfer_id);
    match res {
        Ok(()) => {
            let _ = state.events_tx.send(EngineEvent::TransferFinished {
                transfer_id,
                status: TransferStatus::Completed,
                error: None,
            });
            Ok(())
        }
        Err(e) => {
            let status = match &e {
                EngineError::Cancelled(_) => TransferStatus::Cancelled,
                EngineError::Rejected(_) => TransferStatus::Rejected,
                _ => TransferStatus::Failed,
            };
            let _ =
                state
                    .store
                    .update_transfer_status(transfer_id, status, Some(unix_now()));
            let _ = state.events_tx.send(EngineEvent::TransferFinished {
                transfer_id,
                status,
                error: Some(e.to_string()),
            });
            Err(e)
        }
    }
}
