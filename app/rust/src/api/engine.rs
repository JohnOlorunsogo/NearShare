use crate::frb_generated::StreamSink;
use anyhow::{Context, Result, anyhow};
use flutter_rust_bridge::frb;
use ns_core::{
    DeviceId, DiscoveredPeer, Engine, EngineConfig, EngineEvent, KnownDevice, TransferDirection,
    TransferFileRecord, TransferRecord, TransferStatus,
};
use std::net::SocketAddr;
use std::path::PathBuf;
use std::sync::OnceLock;
use tokio::sync::RwLock;
use uuid::Uuid;

static ENGINE: OnceLock<RwLock<Option<Engine>>> = OnceLock::new();

fn engine_slot() -> &'static RwLock<Option<Engine>> {
    ENGINE.get_or_init(|| RwLock::new(None))
}

async fn current_engine() -> Result<Engine> {
    engine_slot()
        .read()
        .await
        .clone()
        .ok_or_else(|| anyhow!("Near Share engine has not been started"))
}

/// Proximity protocol constants exported from Rust as a single source of truth.
pub struct ProximityConstantsDto {
    pub ble_service_uuid: String,
    pub ble_bootstrap_char_uuid: String,
    pub nfc_aid_hex: String,
    pub nfc_mime_type: String,
    pub ble_scan_timeout_secs: u32,
    pub default_rssi_threshold_dbm: i32,
}

#[frb(sync)]
pub fn proximity_constants() -> ProximityConstantsDto {
    ProximityConstantsDto {
        ble_service_uuid: ns_proto::BLE_SERVICE_UUID.to_string(),
        ble_bootstrap_char_uuid: ns_proto::BLE_BOOTSTRAP_CHAR_UUID.to_string(),
        nfc_aid_hex: ns_proto::NFC_HCE_AID_HEX.to_string(),
        nfc_mime_type: ns_proto::NFC_MIME_TYPE.to_string(),
        ble_scan_timeout_secs: ns_proto::BLE_ACTIVE_SCAN_TIMEOUT_SECS,
        default_rssi_threshold_dbm: ns_proto::DEFAULT_RSSI_THRESHOLD_DBM,
    }
}

/// Returns the Rust core engine version string (smoke test / diagnostics).
#[frb(sync)]
pub fn engine_version() -> String {
    format!("ns_core {}", env!("CARGO_PKG_VERSION"))
}

/// Information returned after successfully starting the engine.
pub struct EngineStartResultDto {
    pub device_id: String,
    pub pubkey_hex: String,
    pub port: u16,
}

/// Discovered peer DTO exposed to Dart.
pub struct PeerDto {
    pub id: String,
    pub pubkey_hex: String,
    pub name: String,
    pub model: String,
    pub addrs: Vec<String>,
    pub trusted: bool,
}

impl From<DiscoveredPeer> for PeerDto {
    fn from(p: DiscoveredPeer) -> Self {
        Self {
            id: p.id.0,
            pubkey_hex: hex::encode(p.pubkey),
            name: p.name,
            model: p.model,
            addrs: p.addrs.into_iter().map(|a| a.to_string()).collect(),
            trusted: p.trusted,
        }
    }
}

/// File metadata DTO for offers.
pub struct FileMetaDto {
    pub id: u32,
    pub name: String,
    pub size: u64,
    pub mime: Option<String>,
}

/// Persisted device DTO.
pub struct KnownDeviceDto {
    pub id: String,
    pub pubkey_hex: String,
    pub name: String,
    pub model: String,
    pub trusted: bool,
    pub last_seen: i64,
}

impl From<KnownDevice> for KnownDeviceDto {
    fn from(d: KnownDevice) -> Self {
        Self {
            id: d.id.0,
            pubkey_hex: hex::encode(d.pubkey),
            name: d.name,
            model: d.model,
            trusted: d.trusted,
            last_seen: d.last_seen,
        }
    }
}

/// Persisted file record within a transfer.
pub struct TransferFileDto {
    pub transfer_id: String,
    pub file_id: u32,
    pub name: String,
    pub size: u64,
    pub path: String,
    pub bytes_done: u64,
    pub status: String,
}

impl From<TransferFileRecord> for TransferFileDto {
    fn from(f: TransferFileRecord) -> Self {
        Self {
            transfer_id: f.transfer_id.to_string(),
            file_id: f.file_id,
            name: f.name,
            size: f.size,
            path: f.path,
            bytes_done: f.bytes_done,
            status: f.status.as_str().to_string(),
        }
    }
}

/// Persisted transfer history record.
pub struct TransferRecordDto {
    pub id: String,
    pub peer_id: String,
    pub peer_name: String,
    pub direction: String,
    pub status: String,
    pub created_at: i64,
    pub finished_at: Option<i64>,
    pub total_bytes: u64,
    pub files: Vec<TransferFileDto>,
}

impl From<TransferRecord> for TransferRecordDto {
    fn from(r: TransferRecord) -> Self {
        Self {
            id: r.id.to_string(),
            peer_id: r.peer_id.0,
            peer_name: r.peer_name,
            direction: match r.direction {
                TransferDirection::Send => "send".to_string(),
                TransferDirection::Receive => "receive".to_string(),
            },
            status: r.status.as_str().to_string(),
            created_at: r.created_at,
            finished_at: r.finished_at,
            total_bytes: r.total_bytes,
            files: r.files.into_iter().map(Into::into).collect(),
        }
    }
}

/// Event discriminator for `EngineEventDto`.
pub enum EngineEventKind {
    PeerFound,
    PeerLost,
    SasRequired,
    IncomingOffer,
    TransferStarted,
    TransferProgress,
    TransferFinished,
    PeerPaired,
}

/// Ephemeral Wi-Fi hotspot or Wi-Fi Direct credentials embedded in a QR code.
pub struct HotspotCredentialsDto {
    pub ssid: String,
    pub psk: String,
    pub gateway: String,
    pub port: u16,
}

/// QR code pairing payload + pre-rendered boolean matrix generated in Rust.
pub struct PairingQrDto {
    pub uri: String,
    pub qr_size: u32,
    pub qr_modules: Vec<bool>,
    pub addrs: Vec<String>,
    pub expires_at: i64,
    pub wifi_qr_uri: Option<String>,
    pub wifi_qr_size: Option<u32>,
    pub wifi_qr_modules: Option<Vec<bool>>,
}

/// Result of decoding a pairing QR URI (peer + optional hotspot credentials).
pub struct QrPairOutcomeDto {
    pub peer: PeerDto,
    pub hotspot: Option<HotspotCredentialsDto>,
}

/// What a pairing link claims, read before the user agrees to pair.
pub struct PairingPreviewDto {
    pub id: String,
    pub name: String,
    pub model: String,
    pub hotspot_ssid: Option<String>,
}

/// Active 6-digit PIN pairing window info.
pub struct PinPairingDto {
    pub pin: String,
    pub addrs: Vec<String>,
    pub expires_at: i64,
}

/// Detached Unix file descriptor descriptor (for Android `content://` streaming).
pub struct FdItemDto {
    pub fd: i32,
    pub name: String,
    pub size: u64,
    /// Path inside a shared folder, starting with the folder's own name.
    pub rel_path: Option<String>,
}

/// High-level events pushed from Rust to Dart via `StreamSink` (flat DTO; no Freezed codegen needed).
pub struct EngineEventDto {
    pub kind: EngineEventKind,
    pub peer: Option<PeerDto>,
    pub peer_id: Option<String>,
    pub peer_name: Option<String>,
    pub session_id: Option<String>,
    pub sas_code: Option<String>,
    pub is_initiator: Option<bool>,
    pub is_send: bool,
    pub transfer_id: Option<String>,
    pub files: Vec<FileMetaDto>,
    pub total_bytes: u64,
    pub bytes_done: u64,
    pub files_done: u32,
    pub total_files: u32,
    pub speed_bps: u64,
    pub peer_trusted: bool,
    pub status: Option<String>,
    pub error: Option<String>,
}

impl EngineEventDto {
    fn empty(kind: EngineEventKind) -> Self {
        Self {
            kind,
            peer: None,
            peer_id: None,
            peer_name: None,
            session_id: None,
            sas_code: None,
            is_initiator: None,
            is_send: false,
            transfer_id: None,
            files: Vec::new(),
            total_bytes: 0,
            bytes_done: 0,
            files_done: 0,
            total_files: 0,
            speed_bps: 0,
            peer_trusted: false,
            status: None,
            error: None,
        }
    }
}

fn map_event(ev: EngineEvent) -> EngineEventDto {
    match ev {
        EngineEvent::PeerFound(peer) => {
            let mut dto = EngineEventDto::empty(EngineEventKind::PeerFound);
            dto.peer_id = Some(peer.id.0.clone());
            dto.peer = Some(peer.into());
            dto
        }
        EngineEvent::PeerLost(id) => {
            let mut dto = EngineEventDto::empty(EngineEventKind::PeerLost);
            dto.peer_id = Some(id.0);
            dto
        }
        EngineEvent::SasRequired {
            session_id,
            peer_id,
            peer_name,
            sas_code,
            is_initiator,
        } => {
            let mut dto = EngineEventDto::empty(EngineEventKind::SasRequired);
            dto.session_id = Some(session_id.to_string());
            dto.peer_id = Some(peer_id.0);
            dto.peer_name = Some(peer_name);
            dto.sas_code = Some(sas_code);
            dto.is_initiator = Some(is_initiator);
            dto
        }
        EngineEvent::IncomingOffer {
            transfer_id,
            peer_id,
            peer_name,
            files,
            total_bytes,
            peer_trusted,
        } => {
            let mut dto = EngineEventDto::empty(EngineEventKind::IncomingOffer);
            dto.transfer_id = Some(transfer_id.to_string());
            dto.peer_id = Some(peer_id.0);
            dto.peer_name = Some(peer_name);
            dto.files = files
                .into_iter()
                .map(|f| FileMetaDto {
                    id: f.id,
                    name: f.name,
                    size: f.size,
                    mime: f.mime,
                })
                .collect();
            dto.total_bytes = total_bytes;
            dto.peer_trusted = peer_trusted;
            dto
        }
        EngineEvent::TransferProgress {
            transfer_id,
            bytes_done,
            total_bytes,
            files_done,
            total_files,
            speed_bps,
        } => {
            let mut dto = EngineEventDto::empty(EngineEventKind::TransferProgress);
            dto.transfer_id = Some(transfer_id.to_string());
            dto.bytes_done = bytes_done;
            dto.total_bytes = total_bytes;
            dto.files_done = files_done;
            dto.total_files = total_files;
            dto.speed_bps = speed_bps;
            dto
        }
        EngineEvent::TransferFinished {
            transfer_id,
            status,
            error,
        } => {
            let mut dto = EngineEventDto::empty(EngineEventKind::TransferFinished);
            dto.transfer_id = Some(transfer_id.to_string());
            dto.status = Some(status_str(status));
            dto.error = error;
            dto
        }
        EngineEvent::TransferStarted {
            transfer_id,
            peer_name,
            is_send,
        } => {
            let mut dto = EngineEventDto::empty(EngineEventKind::TransferStarted);
            dto.transfer_id = Some(transfer_id.to_string());
            dto.peer_name = Some(peer_name);
            dto.is_send = is_send;
            dto
        }
        EngineEvent::PeerPaired { peer_id, peer_name } => {
            let mut dto = EngineEventDto::empty(EngineEventKind::PeerPaired);
            dto.peer_id = Some(peer_id.0);
            dto.peer_name = Some(peer_name);
            dto
        }
    }
}

fn status_str(s: TransferStatus) -> String {
    s.as_str().to_string()
}

/// Start the global Near Share engine with host-provided Ed25519 seed and directories.
pub async fn start_engine(
    seed: Vec<u8>,
    device_name: String,
    device_model: String,
    data_dir: String,
    download_dir: String,
    enable_mdns: bool,
    auto_accept_trusted: bool,
) -> Result<EngineStartResultDto> {
    let seed_arr: [u8; 32] = seed
        .try_into()
        .map_err(|_| anyhow!("identity seed must be exactly 32 bytes"))?;

    let mut slot = engine_slot().write().await;
    if let Some(existing) = slot.take() {
        existing.shutdown().await;
    }

    let engine = Engine::start(EngineConfig {
        seed: seed_arr,
        device_name,
        device_model,
        data_dir: PathBuf::from(data_dir),
        download_dir: PathBuf::from(download_dir),
        enable_mdns,
        auto_accept_trusted,
        bind_port: 0,
    })
    .await?;

    let info = EngineStartResultDto {
        device_id: engine.device_id().to_string(),
        pubkey_hex: hex::encode(engine.public_key_bytes()),
        port: engine.local_port(),
    };
    *slot = Some(engine);
    Ok(info)
}

/// Stream live engine events to Dart.
pub async fn subscribe_events(sink: StreamSink<EngineEventDto>) -> Result<()> {
    let engine = current_engine().await?;
    let mut rx = engine.subscribe();
    tokio::spawn(async move {
        loop {
            match rx.recv().await {
                Ok(ev) => {
                    if sink.add(map_event(ev)).is_err() {
                        break;
                    }
                }
                // A slow UI only loses the oldest events; keep streaming.
                Err(tokio::sync::broadcast::error::RecvError::Lagged(_)) => continue,
                Err(tokio::sync::broadcast::error::RecvError::Closed) => break,
            }
        }
    });
    Ok(())
}

pub async fn nearby_peers() -> Result<Vec<PeerDto>> {
    let engine = current_engine().await?;
    Ok(engine
        .nearby_peers()
        .await
        .into_iter()
        .map(Into::into)
        .collect())
}

/// The ID for a send: that of the failed one it resumes, or a new one.
fn send_id(resume_id: Option<String>) -> Result<Uuid> {
    resume_id.map_or_else(
        || Ok(Uuid::new_v4()),
        |id| Uuid::parse_str(&id).context("invalid resume_id UUID"),
    )
}

pub async fn send_files(
    peer_id: String,
    file_paths: Vec<String>,
    resume_id: Option<String>,
) -> Result<String> {
    let engine = current_engine().await?;
    let paths = file_paths.into_iter().map(PathBuf::from).collect();
    let tid = engine
        .send_with_id(DeviceId(peer_id), paths, send_id(resume_id)?)
        .await?;
    Ok(tid.to_string())
}

pub async fn confirm_sas(session_id: String, matches: bool, trust: bool) -> Result<()> {
    let engine = current_engine().await?;
    let id = Uuid::parse_str(&session_id).context("invalid session_id UUID")?;
    engine.confirm_sas(id, matches, trust).await?;
    Ok(())
}

pub async fn respond_offer(transfer_id: String, accept: bool) -> Result<()> {
    let engine = current_engine().await?;
    let id = Uuid::parse_str(&transfer_id).context("invalid transfer_id UUID")?;
    engine.respond_offer(id, accept).await?;
    Ok(())
}

pub async fn cancel_transfer(transfer_id: String) -> Result<()> {
    let engine = current_engine().await?;
    let id = Uuid::parse_str(&transfer_id).context("invalid transfer_id UUID")?;
    engine.cancel(id).await?;
    Ok(())
}

pub async fn get_history(limit: u32) -> Result<Vec<TransferRecordDto>> {
    let engine = current_engine().await?;
    Ok(engine.history(limit)?.into_iter().map(Into::into).collect())
}

pub async fn clear_history() -> Result<()> {
    let engine = current_engine().await?;
    engine.clear_history().await?;
    Ok(())
}

pub async fn forget_device(device_id: String) -> Result<()> {
    let engine = current_engine().await?;
    engine.forget_device(&DeviceId(device_id)).await?;
    Ok(())
}

pub async fn get_devices() -> Result<Vec<KnownDeviceDto>> {
    let engine = current_engine().await?;
    Ok(engine.devices()?.into_iter().map(Into::into).collect())
}

pub async fn set_trusted(device_id: String, trusted: bool) -> Result<()> {
    let engine = current_engine().await?;
    engine.set_trusted(&DeviceId(device_id), trusted).await?;
    Ok(())
}

pub async fn rename_device(device_id: String, name: String) -> Result<()> {
    let engine = current_engine().await?;
    engine.rename_device(&DeviceId(device_id), name).await?;
    Ok(())
}

pub async fn create_pairing_qr(ttl_secs: u64) -> Result<PairingQrDto> {
    let engine = current_engine().await?;
    let info = engine.create_pairing_qr(ttl_secs).await?;
    Ok(PairingQrDto {
        uri: info.uri,
        qr_size: info.qr.size,
        qr_modules: info.qr.modules,
        addrs: info.addrs,
        expires_at: info.expires_at,
        wifi_qr_uri: None,
        wifi_qr_size: None,
        wifi_qr_modules: None,
    })
}

pub async fn create_hotspot_pairing_qr(
    ssid: String,
    psk: String,
    gateway: String,
    ttl_secs: u64,
) -> Result<PairingQrDto> {
    let engine = current_engine().await?;
    let info = engine
        .create_hotspot_pairing_qr(ssid, psk, gateway, ttl_secs)
        .await?;
    Ok(PairingQrDto {
        uri: info.uri,
        qr_size: info.qr.size,
        qr_modules: info.qr.modules,
        addrs: info.addrs,
        expires_at: info.expires_at,
        wifi_qr_uri: info.wifi_qr_uri,
        wifi_qr_size: info.wifi_qr.as_ref().map(|q| q.size),
        wifi_qr_modules: info.wifi_qr.map(|q| q.modules),
    })
}

pub async fn pair_from_qr(uri: String, trust: bool) -> Result<PeerDto> {
    let engine = current_engine().await?;
    let peer = engine.pair_from_qr(&uri, trust).await?;
    Ok(peer.into())
}

/// Read a pairing link without pairing, trusting or saving anything.
pub async fn preview_pairing_uri(uri: String) -> Result<PairingPreviewDto> {
    Ok(ns_core::preview_pairing_uri(&uri, unix_now())?.into())
}

/// Read what a nearby device or tag sent, without pairing, trusting or saving anything.
pub async fn preview_proximity_bootstrap(cbor: Vec<u8>) -> Result<PairingPreviewDto> {
    Ok(ns_core::preview_proximity_bootstrap(&cbor, unix_now())?.into())
}

fn unix_now() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |d| d.as_secs() as i64)
}

impl From<ns_core::PairingPreview> for PairingPreviewDto {
    fn from(p: ns_core::PairingPreview) -> Self {
        Self {
            id: p.id.to_string(),
            name: p.name,
            model: p.model,
            hotspot_ssid: p.hotspot_ssid,
        }
    }
}

pub async fn pair_from_qr_detailed(uri: String, trust: bool) -> Result<QrPairOutcomeDto> {
    let engine = current_engine().await?;
    let outcome = engine.pair_from_qr_detailed(&uri, trust).await?;
    Ok(QrPairOutcomeDto {
        peer: outcome.peer.into(),
        hotspot: outcome.hotspot.map(|h| HotspotCredentialsDto {
            ssid: h.ssid,
            psk: h.psk,
            gateway: h.gateway,
            port: h.port,
        }),
    })
}

pub async fn start_pin_pairing(ttl_secs: u64) -> Result<PinPairingDto> {
    let engine = current_engine().await?;
    let info = engine.start_pin_pairing(ttl_secs).await;
    Ok(PinPairingDto {
        pin: info.pin,
        addrs: info.addrs,
        expires_at: info.expires_at,
    })
}

pub async fn stop_pin_pairing() -> Result<()> {
    let engine = current_engine().await?;
    engine.stop_pin_pairing().await;
    Ok(())
}

pub async fn pair_with_pin(addr: String, pin: String, trust: bool) -> Result<PeerDto> {
    let engine = current_engine().await?;
    let parsed: SocketAddr = addr
        .trim()
        .parse()
        .context("address must be in host:port format (e.g. 192.168.1.42:52188)")?;
    let peer = engine.pair_with_pin(parsed, &pin, trust).await?;
    Ok(peer.into())
}

pub async fn send_fds(
    peer_id: String,
    fds: Vec<FdItemDto>,
    resume_id: Option<String>,
) -> Result<String> {
    #[cfg(unix)]
    {
        let engine = current_engine().await?;
        let sources = fds
            .into_iter()
            .map(|f| ns_core::SendSource::RawFd {
                fd: f.fd,
                name: f.name,
                size: f.size,
                rel_path: f.rel_path,
            })
            .collect();
        let tid = engine
            .send_sources_with_id(DeviceId(peer_id), sources, send_id(resume_id)?)
            .await?;
        Ok(tid.to_string())
    }
    #[cfg(not(unix))]
    {
        let _ = (peer_id, fds, resume_id);
        Err(anyhow!("FD streaming is only supported on Unix platforms"))
    }
}

pub async fn set_device_name(name: String) -> Result<()> {
    let engine = current_engine().await?;
    engine.set_device_name(name).await;
    Ok(())
}

/// Changes where files from transfers that start after this are saved.
pub async fn set_download_dir(dir: String) -> Result<()> {
    let engine = current_engine().await?;
    engine.set_download_dir(PathBuf::from(dir)).await?;
    Ok(())
}

pub async fn set_auto_accept_trusted(enabled: bool) -> Result<()> {
    let engine = current_engine().await?;
    engine.set_auto_accept_trusted(enabled).await;
    Ok(())
}

/// Push a peer discovered by a native platform shim (e.g., iOS Bonjour `NWBrowser`).
pub async fn push_external_peer(
    id: String,
    pubkey_hex: String,
    name: String,
    model: String,
    addrs: Vec<String>,
) -> Result<()> {
    let engine = current_engine().await?;
    let key_vec = hex::decode(&pubkey_hex).context("invalid pubkey hex")?;
    let pubkey: [u8; 32] = key_vec
        .try_into()
        .map_err(|_| anyhow!("pubkey must be 32 bytes"))?;
    let parsed_addrs: Vec<SocketAddr> = addrs.into_iter().filter_map(|s| s.parse().ok()).collect();
    engine.push_external_peer(DiscoveredPeer {
        id: DeviceId(id),
        pubkey,
        name,
        model,
        addrs: parsed_addrs,
        trusted: false,
    });
    Ok(())
}

pub async fn remove_external_peer(peer_id: String) -> Result<()> {
    let engine = current_engine().await?;
    engine.remove_external_peer(DeviceId(peer_id));
    Ok(())
}

pub async fn shutdown_engine() -> Result<()> {
    if let Some(engine) = engine_slot().write().await.take() {
        engine.shutdown().await;
    }
    Ok(())
}

pub async fn encode_proximity_bootstrap(ttl_secs: u64) -> Result<Vec<u8>> {
    let engine = current_engine().await?;
    Ok(engine.encode_proximity_bootstrap(ttl_secs).await?)
}

pub async fn ingest_proximity_bootstrap(cbor: Vec<u8>, trust: bool) -> Result<QrPairOutcomeDto> {
    let engine = current_engine().await?;
    let outcome = engine.ingest_proximity_bootstrap(&cbor, trust).await?;
    Ok(QrPairOutcomeDto {
        peer: outcome.peer.into(),
        hotspot: outcome.hotspot.map(|h| HotspotCredentialsDto {
            ssid: h.ssid,
            psk: h.psk,
            gateway: h.gateway,
            port: h.port,
        }),
    })
}

pub async fn set_battery_temp_celsius(temp_c: f32) -> Result<bool> {
    let engine = current_engine().await?;
    Ok(engine.set_battery_temp_celsius(temp_c))
}

pub async fn is_thermal_throttled() -> Result<bool> {
    let engine = current_engine().await?;
    Ok(engine.is_thermal_throttled())
}
