use crate::discovery::external::ExternalDiscovery;
use crate::discovery::mdns::MdnsDiscovery;
use crate::discovery::{Advert, DiscoveredPeer, Discovery, PeerEvent};
use crate::error::{EngineError, Result};
use crate::identity::{DeviceId, Identity};
use crate::pairing::{
    ActivePinSession, PairingQrInfo, PinPairingInfo, QrPairOutcome, local_lan_addrs,
    run_pake_initiator, verified_device_id,
};
use crate::session::{
    CodeAnswer, InboundGate, PendingCodes, PendingOffer, end_transfer, exchange_hello,
    handle_inbound_connection, register_transfer, run_outbound_session,
};
use crate::store::{KnownDevice, Store, TransferDirection, TransferRecord, TransferStatus};
use crate::tls::peer_pubkey_from_connection;
use crate::transfer::{CancelToken, SendSource, build_send_sources, unix_now};
use crate::transport::Transport;
use futures::StreamExt;
use ns_proto::{
    DeviceInfo, FileMeta, HotspotCredentials, PairingPayload, decode_bootstrap_cbor,
    decode_pairing_uri, encode_bootstrap_cbor, encode_pairing_uri, encode_wifi_qr, normalize_pin,
    render_qr_matrix,
};
use std::collections::HashMap;
use std::net::SocketAddr;
use std::path::PathBuf;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};
use tokio::sync::{Mutex, broadcast};
use tracing::{debug, info, warn};
use uuid::Uuid;

/// How often a nearby peer is greeted to check that both sides still see each other.
const GREET_INTERVAL: Duration = Duration::from_secs(30);
/// How often the peer list is checked for peers due a greeting.
const PRESENCE_TICK: Duration = Duration::from_secs(5);
/// Time allowed for one greeting.
const GREET_TIMEOUT: Duration = Duration::from_secs(5);
/// Unanswered greetings before a peer that discovery does not report is dropped.
const MAX_MISSED_GREETINGS: u8 = 3;
/// Waits before each greeting of a newly paired peer. Joining its hotspot can
/// take a while, so the first ones may not get through.
const PAIRED_GREET_DELAYS: [u64; 5] = [0, 2, 4, 8, 15];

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
    /// A transfer began, or one that had failed is being resumed. Incoming
    /// ones start once the offer was accepted.
    TransferStarted {
        transfer_id: Uuid,
        peer_name: String,
        is_send: bool,
    },
    PeerPaired {
        peer_id: DeviceId,
        peer_name: String,
    },
}

/// What is known about the reachability of a peer in the nearby list.
pub(crate) struct Presence {
    /// Last time the peer was heard from or greeted.
    last_contact: Instant,
    missed: u8,
    /// Whether mDNS or a platform shim currently reports this peer, and so will
    /// also report when it leaves.
    announced: bool,
}

pub(crate) struct SharedState {
    pub(crate) identity: Identity,
    pub(crate) device_name: Mutex<String>,
    pub(crate) device_model: String,
    pub(crate) download_dir: Mutex<PathBuf>,
    pub(crate) auto_accept_trusted: Mutex<bool>,
    pub(crate) transport: Transport,
    pub(crate) store: Store,
    pub(crate) external_discovery: ExternalDiscovery,
    pub(crate) mdns_discovery: Option<MdnsDiscovery>,
    pub(crate) peers: Mutex<HashMap<DeviceId, DiscoveredPeer>>,
    pub(crate) presence: Mutex<HashMap<DeviceId, Presence>>,
    pub(crate) stopped: CancelToken,
    pub(crate) events_tx: broadcast::Sender<EngineEvent>,
    pub(crate) pending_sas: Mutex<HashMap<Uuid, PendingCodes>>,
    pub(crate) pending_offers: Mutex<HashMap<Uuid, PendingOffer>>,
    pub(crate) active_cancels: Mutex<HashMap<Uuid, CancelToken>>,
    pub(crate) gate: Arc<InboundGate>,
    pub(crate) active_pin: Mutex<Option<ActivePinSession>>,
    pub(crate) thermal_throttled: Arc<AtomicBool>,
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
            presence: Mutex::new(HashMap::new()),
            stopped: CancelToken::default(),
            events_tx,
            pending_sas: Mutex::new(HashMap::new()),
            pending_offers: Mutex::new(HashMap::new()),
            active_cancels: Mutex::new(HashMap::new()),
            gate: Arc::default(),
            active_pin: Mutex::new(None),
            thermal_throttled: Arc::new(AtomicBool::new(false)),
        });

        let engine = Self { state };
        engine.spawn_discovery_loops();
        engine.spawn_accept_loop();
        engine.spawn_presence_loop();
        let store = engine.state.store.clone();
        tokio::spawn(async move {
            if let Err(e) = crate::transfer::remove_stale_parts(&store).await {
                warn!(error = %e, "could not clean up old partial files");
            }
        });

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
        // Peers that miss the announcement would keep showing the old name.
        for peer in self.nearby_peers().await {
            let state = self.state.clone();
            tokio::spawn(async move { greet(&state, &peer).await });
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
        self.send_sources_with_id(peer_id, sources, transfer_id)
            .await
    }

    /// Initiate sending from mixed sources (file paths, directories, or Unix file descriptors).
    pub async fn send_sources(&self, peer_id: DeviceId, sources: Vec<SendSource>) -> Result<Uuid> {
        self.send_sources_with_id(peer_id, sources, Uuid::new_v4())
            .await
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

        // Checked before the sources are opened, which takes over descriptors.
        if let Some(earlier) = self.state.store.get_transfer(transfer_id)?
            && (earlier.direction != TransferDirection::Send
                || earlier.peer_id != peer_id
                || earlier.status != TransferStatus::Failed)
        {
            return Err(EngineError::Protocol(
                "this transfer cannot be resumed".into(),
            ));
        }
        let cancel = CancelToken::default();
        if !register_transfer(&self.state, transfer_id, &cancel).await {
            return Err(EngineError::Protocol(
                "this transfer is already running".into(),
            ));
        }
        let files = match build_send_sources(sources).await {
            Ok(files) => files,
            Err(e) => {
                self.state.active_cancels.lock().await.remove(&transfer_id);
                return Err(e);
            }
        };

        let state = self.state.clone();
        tokio::spawn(async move {
            let _ = state.events_tx.send(EngineEvent::TransferStarted {
                transfer_id,
                peer_name: peer.name.clone(),
                is_send: true,
            });
            let res = run_outbound_session(&state, peer, files, transfer_id, cancel).await;
            end_transfer(&state, transfer_id, &res).await;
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
        let _ = tx.answer.send(CodeAnswer { matches, trust });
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
        let _ = tx.answer.send(accept);
        Ok(())
    }

    /// Cancel an active transfer (sending or receiving).
    pub async fn cancel(&self, transfer_id: Uuid) -> Result<()> {
        if let Some(token) = self.state.active_cancels.lock().await.get(&transfer_id) {
            token.cancel();
            return Ok(());
        }
        if let Some(tx) = self.state.pending_offers.lock().await.remove(&transfer_id) {
            let _ = tx.answer.send(false);
            return Ok(());
        }
        Err(EngineError::TransferNotFound(transfer_id.to_string()))
    }

    /// Retrieve recent transfer history from SQLite.
    pub fn history(&self, limit: u32) -> Result<Vec<TransferRecord>> {
        self.state.store.list_history(limit)
    }

    /// Forget every transfer that has ended. Received files are kept.
    pub async fn clear_history(&self) -> Result<()> {
        crate::transfer::clear_history(&self.state.store).await
    }

    /// Forget a device, its trust and the name the user gave it. It may still
    /// be nearby, and is then listed as untrusted.
    pub async fn forget_device(&self, id: &DeviceId) -> Result<()> {
        let own_name = self.state.store.forget_device(id)?;
        if let Some(peer) = self.state.peers.lock().await.get_mut(id) {
            peer.trusted = false;
            if let Some(name) = own_name {
                peer.name = name;
            }
            let _ = self
                .state
                .events_tx
                .send(EngineEvent::PeerFound(peer.clone()));
        }
        Ok(())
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
            let _ = self
                .state
                .events_tx
                .send(EngineEvent::PeerFound(peer.clone()));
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
        let uri = encode_pairing_uri(&payload).map_err(|e| EngineError::Pairing(e.to_string()))?;
        let qr = render_qr_matrix(&uri).map_err(|e| EngineError::Pairing(e.to_string()))?;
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
        let uri = encode_pairing_uri(&payload).map_err(|e| EngineError::Pairing(e.to_string()))?;
        let qr = render_qr_matrix(&uri).map_err(|e| EngineError::Pairing(e.to_string()))?;
        let wifi_uri = encode_wifi_qr(&ssid, &psk);
        let wifi_qr =
            render_qr_matrix(&wifi_uri).map_err(|e| EngineError::Pairing(e.to_string()))?;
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
        let payload =
            decode_pairing_uri(uri, unix_now()).map_err(|e| EngineError::Pairing(e.to_string()))?;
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
        if trust {
            self.state.store.set_trusted(&peer_id, true)?;
        }

        let peer = DiscoveredPeer {
            id: peer_id.clone(),
            pubkey: payload.pubkey,
            name: payload.name.clone(),
            model: payload.model,
            addrs,
            trusted: is_trusted(&self.state, &peer_id, &payload.pubkey),
        };
        self.state
            .peers
            .lock()
            .await
            .insert(peer_id.clone(), peer.clone());
        note_contact(&self.state, &peer_id, None).await;
        let _ = self
            .state
            .events_tx
            .send(EngineEvent::PeerFound(peer.clone()));
        let _ = self.state.events_tx.send(EngineEvent::PeerPaired {
            peer_id,
            peer_name: payload.name,
        });
        // Reading a code tells the other device nothing, so say hello.
        tokio::spawn(greet_until_answered(self.state.clone(), peer.clone()));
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

        let (mut ctrl_send, mut ctrl_recv, hello) =
            exchange_hello(&self.state, &conn, None).await?;
        let peer_device = hello.device;

        run_pake_initiator(&conn, &mut ctrl_send, &mut ctrl_recv, &normalized).await?;

        self.state.store.upsert_device(&KnownDevice {
            id: peer_id.clone(),
            pubkey: peer_pubkey,
            name: peer_device.name.clone(),
            model: peer_device.model.clone(),
            trusted: trust,
            last_seen: unix_now(),
        })?;
        if trust {
            self.state.store.set_trusted(&peer_id, true)?;
        }

        let peer = DiscoveredPeer {
            id: peer_id.clone(),
            pubkey: peer_pubkey,
            name: peer_device.name.clone(),
            model: peer_device.model,
            addrs: vec![addr],
            trusted: is_trusted(&self.state, &peer_id, &peer_pubkey),
        };
        self.state
            .peers
            .lock()
            .await
            .insert(peer_id.clone(), peer.clone());
        note_contact(&self.state, &peer_id, None).await;
        let _ = self
            .state
            .events_tx
            .send(EngineEvent::PeerFound(peer.clone()));
        let _ = self.state.events_tx.send(EngineEvent::PeerPaired {
            peer_id,
            peer_name: peer_device.name,
        });
        conn.close(0u32.into(), b"paired");
        Ok(peer)
    }

    /// Gracefully shut down discovery and the QUIC endpoint.
    pub async fn shutdown(&self) {
        self.state.stopped.cancel();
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

    fn spawn_peer_event_consumer(
        &self,
        mut stream: futures::stream::BoxStream<'static, PeerEvent>,
    ) {
        let state = self.state.clone();
        tokio::spawn(async move {
            while let Some(ev) = stream.next().await {
                match ev {
                    PeerEvent::Found(mut peer) => {
                        // Not every platform's discovery checks this. Without
                        // it, any device could appear as one the user knows.
                        if DeviceId::from_pubkey(&peer.pubkey) != peer.id {
                            debug!(peer = %peer.id, "ignored a peer whose ID is not its own");
                            continue;
                        }
                        peer.trusted = is_trusted(&state, &peer.id, &peer.pubkey);
                        if let Ok(Some(alias)) = state.store.device_alias(&peer.id) {
                            peer.name = alias;
                        }
                        let previous = state
                            .peers
                            .lock()
                            .await
                            .insert(peer.id.clone(), peer.clone());
                        note_contact(&state, &peer.id, Some(true)).await;
                        let _ = state.events_tx.send(EngineEvent::PeerFound(peer.clone()));

                        // Multicast often works in one direction only, so a
                        // peer seen here may not see this device. Tell it.
                        if previous.is_none_or(|old| !same_addrs(&old.addrs, &peer.addrs)) {
                            let state = state.clone();
                            tokio::spawn(async move { greet(&state, &peer).await });
                        }
                    }
                    PeerEvent::Lost(id) => {
                        // Records also expire when multicast is unreliable, so
                        // check before hiding a device that is still here.
                        let Some(peer) = state.peers.lock().await.get(&id).cloned() else {
                            continue;
                        };
                        note_contact(&state, &id, Some(false)).await;
                        let state = state.clone();
                        tokio::spawn(async move {
                            if !greet(&state, &peer).await {
                                drop_unannounced(&state, &id).await;
                            }
                        });
                    }
                }
            }
        });
    }

    fn spawn_presence_loop(&self) {
        let state = self.state.clone();
        tokio::spawn(async move {
            loop {
                tokio::select! {
                    _ = state.stopped.cancelled() => return,
                    _ = tokio::time::sleep(PRESENCE_TICK) => check_presence(&state).await,
                }
            }
        });
    }

    fn spawn_accept_loop(&self) {
        let state = self.state.clone();
        tokio::spawn(async move {
            while let Some(incoming) = state.transport.accept().await {
                let state = state.clone();
                let Some(slot) = state.gate.enter(incoming.remote_address().ip()) else {
                    incoming.refuse();
                    continue;
                };
                tokio::spawn(async move {
                    if let Err(e) = handle_inbound_connection(state, incoming, slot).await {
                        debug!(error = %e, "inbound connection ended");
                    }
                });
            }
        });
    }
}

/// Record that a peer was just heard from or reported. `announced` changes
/// whether discovery is vouching for it; `None` leaves that as it was.
async fn note_contact(state: &SharedState, id: &DeviceId, announced: Option<bool>) {
    let mut presence = state.presence.lock().await;
    let entry = presence.entry(id.clone()).or_insert(Presence {
        last_contact: Instant::now(),
        missed: 0,
        announced: false,
    });
    entry.last_contact = Instant::now();
    entry.missed = 0;
    if let Some(announced) = announced {
        entry.announced = announced;
    }
}

/// Remove a peer that did not answer, unless discovery reports it again.
async fn drop_unannounced(state: &SharedState, id: &DeviceId) {
    {
        let mut presence = state.presence.lock().await;
        if presence.get(id).is_some_and(|p| p.announced) {
            return;
        }
        presence.remove(id);
    }
    if state.peers.lock().await.remove(id).is_some() {
        let _ = state.events_tx.send(EngineEvent::PeerLost(id.clone()));
    }
}

fn same_addrs(a: &[SocketAddr], b: &[SocketAddr]) -> bool {
    a.len() == b.len() && a.iter().all(|addr| b.contains(addr))
}

/// Add or refresh a peer that is connected to this device right now. Its key
/// was proven by the TLS handshake, and both sides dial from the port they
/// listen on, so the connection's address can be used to reach it later.
pub(crate) async fn note_connected_peer(
    state: &SharedState,
    conn: &quinn::Connection,
    pubkey: [u8; 32],
    device: &DeviceInfo,
) {
    let id = DeviceId::from_pubkey(&pubkey);
    let remote = conn.remote_address();
    // A dual-stack socket reports IPv4 peers as `::ffff:a.b.c.d`.
    let addr = match remote.ip().to_canonical() {
        ip @ std::net::IpAddr::V4(_) => SocketAddr::new(ip, remote.port()),
        std::net::IpAddr::V6(_) => remote,
    };
    let name = match state.store.device_alias(&id) {
        Ok(Some(alias)) => alias,
        _ => device.name.clone(),
    };
    let trusted = is_trusted(state, &id, &pubkey);

    note_contact(state, &id, None).await;
    let mut peers = state.peers.lock().await;
    let known_addrs = peers.get(&id).map(|p| p.addrs.clone()).unwrap_or_default();
    let addrs = if known_addrs.contains(&addr) {
        known_addrs
    } else {
        // The same host on another port is an earlier run of the app.
        let others = known_addrs.into_iter().filter(|a| a.ip() != addr.ip());
        std::iter::once(addr).chain(others).collect()
    };
    let peer = DiscoveredPeer {
        id: id.clone(),
        pubkey,
        name,
        model: device.model.clone(),
        addrs,
        trusted,
    };
    if peers.get(&id) != Some(&peer) {
        peers.insert(id, peer.clone());
        let _ = state.events_tx.send(EngineEvent::PeerFound(peer));
    }
}

/// Connect to a peer and check that it holds the key it was discovered with.
pub(crate) async fn connect_pinned(
    state: &SharedState,
    peer: &DiscoveredPeer,
) -> Result<quinn::Connection> {
    let sni = format!("{}.nearshare.local", peer.id);
    let conn = state.transport.connect_any(&peer.addrs, &sni).await?;
    let actual = peer_pubkey_from_connection(&conn)?;
    if actual != peer.pubkey {
        conn.close(1u32.into(), b"key mismatch");
        return Err(EngineError::PeerKeyMismatch {
            expected: hex::encode(peer.pubkey),
            actual: hex::encode(actual),
        });
    }
    Ok(conn)
}

/// Say hello to a peer so it lists this device too. Returns whether it answered.
async fn greet(state: &SharedState, peer: &DiscoveredPeer) -> bool {
    let greeting = async {
        let conn = connect_pinned(state, peer).await?;
        let (_send, _recv, hello) = exchange_hello(state, &conn, None).await?;
        note_connected_peer(state, &conn, peer.pubkey, &hello.device).await;
        conn.close(0u32.into(), b"hello");
        Ok::<_, EngineError>(())
    };
    match tokio::time::timeout(GREET_TIMEOUT, greeting).await {
        Ok(Ok(())) => true,
        Ok(Err(e)) => {
            debug!(peer = %peer.id, error = %e, "greeting failed");
            false
        }
        Err(_) => {
            debug!(peer = %peer.id, "greeting timed out");
            false
        }
    }
}

async fn greet_until_answered(state: Arc<SharedState>, peer: DiscoveredPeer) {
    for delay in PAIRED_GREET_DELAYS {
        tokio::select! {
            _ = state.stopped.cancelled() => return,
            _ = tokio::time::sleep(Duration::from_secs(delay)) => {}
        }
        if greet(&state, &peer).await {
            return;
        }
    }
}

/// Greet peers not heard from lately, and drop those that stopped answering.
async fn check_presence(state: &Arc<SharedState>) {
    let due: Vec<DeviceId> = {
        let mut presence = state.presence.lock().await;
        presence
            .iter_mut()
            .filter(|(_, p)| p.last_contact.elapsed() >= GREET_INTERVAL)
            .map(|(id, p)| {
                p.last_contact = Instant::now();
                id.clone()
            })
            .collect()
    };
    for id in due {
        let Some(peer) = state.peers.lock().await.get(&id).cloned() else {
            continue;
        };
        let state = state.clone();
        tokio::spawn(async move {
            if greet(&state, &peer).await {
                return;
            }
            let gone = match state.presence.lock().await.get_mut(&id) {
                Some(p) => {
                    p.missed = p.missed.saturating_add(1);
                    p.missed >= MAX_MISSED_GREETINGS
                }
                None => false,
            };
            if gone {
                drop_unannounced(&state, &id).await;
            }
        });
    }
}

/// Whether the user trusts this device now. Always asks the store, because
/// trust can be withdrawn while a connection is open.
pub(crate) fn is_trusted(state: &SharedState, id: &DeviceId, pubkey: &[u8; 32]) -> bool {
    matches!(state.store.get_device(id), Ok(Some(d)) if d.trusted && d.pubkey == *pubkey)
}

/// Persist a trust change and refresh the peer in the nearby list, so the UI
/// does not keep showing the old state until the peer is rediscovered.
pub(crate) async fn apply_trust(state: &SharedState, id: &DeviceId, trusted: bool) -> Result<()> {
    state.store.set_trusted(id, trusted)?;
    if let Some(peer) = state.peers.lock().await.get_mut(id) {
        peer.trusted = trusted;
        let _ = state.events_tx.send(EngineEvent::PeerFound(peer.clone()));
    }
    Ok(())
}
