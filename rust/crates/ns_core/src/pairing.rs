use crate::discovery::DiscoveredPeer;
use crate::error::{EngineError, Result};
use crate::identity::DeviceId;
use crate::tls::export_sas_keying_material;
use crate::transport::{recv_control, send_control};
use ns_proto::{
    Control, HotspotCredentials, PairingPayload, QrMatrix, decode_bootstrap_cbor,
    decode_pairing_uri, format_pin, pake_confirm_mac,
};
use rand::Rng;
use spake2::{Ed25519Group, Identity as SpakeIdentity, Password, Spake2};
use std::net::{IpAddr, SocketAddr};
use zeroize::Zeroizing;

const SPAKE_INIT_ID: &[u8] = b"nearshare-pake-init-v1";
const SPAKE_RESP_ID: &[u8] = b"nearshare-pake-resp-v1";
const MAX_PIN_ATTEMPTS: u8 = 3;

/// Generated QR code pairing metadata ready for UI rendering.
#[derive(Debug, Clone)]
pub struct PairingQrInfo {
    pub uri: String,
    pub qr: QrMatrix,
    pub addrs: Vec<String>,
    pub expires_at: i64,
    /// Optional standard Wi-Fi QR string + matrix when hosting a hotspot / Wi-Fi Direct group.
    pub wifi_qr_uri: Option<String>,
    pub wifi_qr: Option<QrMatrix>,
}

/// Outcome of scanning/decoding a pairing QR URI.
#[derive(Debug, Clone)]
pub struct QrPairOutcome {
    pub peer: DiscoveredPeer,
    pub hotspot: Option<HotspotCredentials>,
}

/// What a pairing link claims, read without pairing or saving anything.
///
/// The name and model are chosen by whoever made the link. Only `id` is bound
/// to the key that pairing would pin.
#[derive(Debug, Clone)]
pub struct PairingPreview {
    pub id: DeviceId,
    pub name: String,
    pub model: String,
    /// Network the link asks this device to join, if any.
    pub hotspot_ssid: Option<String>,
}

/// Read a pairing link so the user can be asked before anything happens.
pub fn preview_pairing_uri(uri: &str, now_epoch_sec: i64) -> Result<PairingPreview> {
    let payload =
        decode_pairing_uri(uri, now_epoch_sec).map_err(|e| EngineError::Pairing(e.to_string()))?;
    preview(payload)
}

/// Read a payload received over Bluetooth or NFC without pairing.
pub fn preview_proximity_bootstrap(cbor: &[u8], now_epoch_sec: i64) -> Result<PairingPreview> {
    let payload = decode_bootstrap_cbor(cbor, now_epoch_sec)
        .map_err(|e| EngineError::Pairing(e.to_string()))?;
    preview(payload)
}

fn preview(payload: PairingPayload) -> Result<PairingPreview> {
    Ok(PairingPreview {
        id: verified_device_id(&payload)?,
        name: payload.name,
        model: payload.model,
        hotspot_ssid: payload.hotspot.map(|h| h.ssid),
    })
}

/// The payload's device ID, once it is known to belong to its public key.
pub(crate) fn verified_device_id(payload: &PairingPayload) -> Result<DeviceId> {
    let id = DeviceId::from_pubkey(&payload.pubkey);
    if id.as_str() != payload.device_id {
        return Err(EngineError::Pairing(
            "pairing payload device_id does not match public key".into(),
        ));
    }
    Ok(id)
}

/// Active 6-digit PIN pairing session shown on the responder device.
#[derive(Debug, Clone)]
pub struct PinPairingInfo {
    pub pin: String,
    pub addrs: Vec<String>,
    pub expires_at: i64,
}

/// Internal state for an active responder PIN pairing window.
pub struct ActivePinSession {
    pub normalized_pin: Zeroizing<String>,
    pub formatted_pin: String,
    pub expires_at: i64,
    pub attempts_left: u8,
}

impl ActivePinSession {
    pub fn generate(now_epoch: i64, ttl_secs: u64) -> Self {
        let pin_num: u32 = rand::thread_rng().gen_range(0..1_000_000);
        let normalized = format!("{pin_num:06}");
        let formatted = format_pin(pin_num);
        Self {
            normalized_pin: Zeroizing::new(normalized),
            formatted_pin: formatted,
            expires_at: now_epoch + ttl_secs as i64,
            attempts_left: MAX_PIN_ATTEMPTS,
        }
    }
}

/// Enumerate reachable local LAN socket addresses (`ip:port`), preferring non-loopback IPv4.
pub fn local_lan_addrs(port: u16) -> Vec<String> {
    let mut v4 = Vec::new();
    let mut v6 = Vec::new();
    if let Ok(ifaces) = if_addrs::get_if_addrs() {
        for iface in ifaces {
            if iface.is_loopback() {
                continue;
            }
            match iface.ip() {
                IpAddr::V4(ip) if !ip.is_link_local() => {
                    v4.push(SocketAddr::new(IpAddr::V4(ip), port).to_string());
                }
                IpAddr::V6(ip) if !ip.is_unicast_link_local() => {
                    v6.push(SocketAddr::new(IpAddr::V6(ip), port).to_string());
                }
                _ => {}
            }
        }
    }
    v4.extend(v6);
    if v4.is_empty() {
        v4.push(format!("127.0.0.1:{port}"));
    }
    v4
}

/// Execute initiator side of SPAKE2 6-digit PIN pairing inside an mTLS QUIC connection.
pub async fn run_pake_initiator(
    conn: &quinn::Connection,
    ctrl_send: &mut quinn::SendStream,
    ctrl_recv: &mut quinn::RecvStream,
    normalized_pin: &str,
) -> Result<()> {
    let (state_a, msg_a) = Spake2::<Ed25519Group>::start_a(
        &Password::new(normalized_pin.as_bytes()),
        &SpakeIdentity::new(SPAKE_INIT_ID),
        &SpakeIdentity::new(SPAKE_RESP_ID),
    );

    send_control(ctrl_send, &Control::PakeInit { msg: msg_a }).await?;

    let msg_b = match recv_control(ctrl_recv).await? {
        Control::PakeInit { msg } => msg,
        Control::Cancel { reason } => return Err(EngineError::Cancelled(reason)),
        other => {
            return Err(EngineError::Pairing(format!(
                "expected PakeInit response, got {other:?}"
            )));
        }
    };

    let shared_key = Zeroizing::new(
        state_a
            .finish(&msg_b)
            .map_err(|e| EngineError::Pairing(format!("SPAKE2 finish: {e:?}")))?,
    );
    let exporter = export_sas_keying_material(conn)?;

    let init_mac = pake_confirm_mac(&shared_key, &exporter, "initiator");
    send_control(ctrl_send, &Control::PakeConfirm { mac: init_mac }).await?;

    let resp_mac = match recv_control(ctrl_recv).await? {
        Control::PakeConfirm { mac } => mac,
        Control::Cancel { reason } => return Err(EngineError::Cancelled(reason)),
        other => {
            return Err(EngineError::Pairing(format!(
                "expected PakeConfirm, got {other:?}"
            )));
        }
    };

    let expected_resp = pake_confirm_mac(&shared_key, &exporter, "responder");
    if blake3::Hash::from(resp_mac) != blake3::Hash::from(expected_resp) {
        return Err(EngineError::Pairing(
            "PIN mismatch (key confirmation failed)".into(),
        ));
    }

    match recv_control(ctrl_recv).await? {
        Control::PakeOk => Ok(()),
        Control::Cancel { reason } => Err(EngineError::Cancelled(reason)),
        other => Err(EngineError::Pairing(format!(
            "expected PakeOk, got {other:?}"
        ))),
    }
}

/// Execute responder side of SPAKE2 6-digit PIN pairing inside an mTLS QUIC connection.
pub async fn run_pake_responder(
    conn: &quinn::Connection,
    ctrl_send: &mut quinn::SendStream,
    ctrl_recv: &mut quinn::RecvStream,
    msg_a: &[u8],
    normalized_pin: &str,
) -> Result<()> {
    let (state_b, msg_b) = Spake2::<Ed25519Group>::start_b(
        &Password::new(normalized_pin.as_bytes()),
        &SpakeIdentity::new(SPAKE_INIT_ID),
        &SpakeIdentity::new(SPAKE_RESP_ID),
    );

    send_control(ctrl_send, &Control::PakeInit { msg: msg_b }).await?;

    let shared_key = Zeroizing::new(
        state_b
            .finish(msg_a)
            .map_err(|e| EngineError::Pairing(format!("SPAKE2 finish: {e:?}")))?,
    );
    let exporter = export_sas_keying_material(conn)?;

    let init_mac = match recv_control(ctrl_recv).await? {
        Control::PakeConfirm { mac } => mac,
        Control::Cancel { reason } => return Err(EngineError::Cancelled(reason)),
        other => {
            return Err(EngineError::Pairing(format!(
                "expected PakeConfirm from initiator, got {other:?}"
            )));
        }
    };

    let expected_init = pake_confirm_mac(&shared_key, &exporter, "initiator");
    if blake3::Hash::from(init_mac) != blake3::Hash::from(expected_init) {
        let _ = send_control(
            ctrl_send,
            &Control::Cancel {
                reason: ns_proto::CancelReason::SasMismatch,
            },
        )
        .await;
        let _ = ctrl_send.finish();
        let _ = tokio::time::timeout(std::time::Duration::from_secs(1), ctrl_send.stopped()).await;
        return Err(EngineError::Pairing("PIN mismatch".into()));
    }

    let resp_mac = pake_confirm_mac(&shared_key, &exporter, "responder");
    send_control(ctrl_send, &Control::PakeConfirm { mac: resp_mac }).await?;
    send_control(ctrl_send, &Control::PakeOk).await?;
    let _ = ctrl_send.finish();
    let _ = tokio::time::timeout(std::time::Duration::from_secs(2), ctrl_send.stopped()).await;
    Ok(())
}
