use data_encoding::BASE64URL_NOPAD;
use qrcode::{Color, QrCode};
use serde::{Deserialize, Serialize};
use thiserror::Error;

/// URI prefix for QR-based out-of-band pairing payloads.
pub const PAIRING_URI_PREFIX: &str = "nearshare://pair?v=1&d=";

/// Maximum allowed pairing URI length (4 KiB).
pub const MAX_PAIRING_URI_LEN: usize = 4096;

/// Errors produced when encoding, decoding, or rendering pairing payloads.
#[derive(Debug, Error)]
pub enum PairingError {
    #[error("pairing URI exceeds maximum allowed length")]
    UriTooLong,

    #[error("pairing URI has invalid scheme or prefix")]
    InvalidPrefix,

    #[error("pairing URI contains forbidden path traversal segment")]
    UnsafeUri,

    #[error("base64url decode failed: {0}")]
    Base64(String),

    #[error("CBOR codec failed: {0}")]
    Cbor(String),

    #[error("unsupported pairing payload version: {0}")]
    UnsupportedVersion(u16),

    #[error("pairing QR code has expired")]
    Expired,

    #[error("QR code generation failed: {0}")]
    QrEncode(String),
}

/// Ephemeral Wi-Fi hotspot or Wi-Fi Direct group credentials embedded in a QR
/// pairing payload for router-free transfers.
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq, Eq)]
pub struct HotspotCredentials {
    pub ssid: String,
    pub psk: String,
    pub gateway: String,
    pub port: u16,
}

/// Out-of-band pairing payload encoded into a QR code (`nearshare://pair?v=1&d=<b64u>`).
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq, Eq)]
pub struct PairingPayload {
    pub version: u16,
    pub device_id: String,
    #[serde(with = "serde_bytes")]
    pub pubkey: [u8; 32],
    pub name: String,
    pub model: String,
    pub addrs: Vec<String>,
    pub expires_at: i64,
    /// Optional ephemeral hotspot / Wi-Fi Direct credentials for no-router pairing.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub hotspot: Option<HotspotCredentials>,
}

/// Compact boolean QR matrix rendered in Rust so Flutter can paint it natively.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct QrMatrix {
    pub size: u32,
    pub modules: Vec<bool>,
}

/// Encode a `PairingPayload` into a compact `nearshare://pair?v=1&d=<base64url>` URI.
pub fn encode_pairing_uri(payload: &PairingPayload) -> Result<String, PairingError> {
    let mut cbor = Vec::new();
    ciborium::into_writer(payload, &mut cbor).map_err(|e| PairingError::Cbor(e.to_string()))?;
    let encoded = BASE64URL_NOPAD.encode(&cbor);
    let uri = format!("{PAIRING_URI_PREFIX}{encoded}");
    if uri.len() > MAX_PAIRING_URI_LEN {
        return Err(PairingError::UriTooLong);
    }
    Ok(uri)
}

/// Decode and validate a pairing URI against the current Unix timestamp.
pub fn decode_pairing_uri(uri: &str, now_epoch_sec: i64) -> Result<PairingPayload, PairingError> {
    let trimmed = uri.trim();
    if trimmed.len() > MAX_PAIRING_URI_LEN {
        return Err(PairingError::UriTooLong);
    }
    let lower = trimmed.to_ascii_lowercase();
    if lower.contains("..") || lower.contains("%2e%2e") {
        return Err(PairingError::UnsafeUri);
    }
    let data = trimmed
        .strip_prefix(PAIRING_URI_PREFIX)
        .ok_or(PairingError::InvalidPrefix)?;
    let raw = BASE64URL_NOPAD
        .decode(data.as_bytes())
        .map_err(|e| PairingError::Base64(e.to_string()))?;
    let payload: PairingPayload =
        ciborium::from_reader(raw.as_slice()).map_err(|e| PairingError::Cbor(e.to_string()))?;
    if payload.version != 1 {
        return Err(PairingError::UnsupportedVersion(payload.version));
    }
    if payload.expires_at > 0 && now_epoch_sec > payload.expires_at {
        return Err(PairingError::Expired);
    }
    Ok(payload)
}

/// Format standard WPA2/WPA3 Wi-Fi QR string (`WIFI:T:WPA;S:<ssid>;P:<psk>;;`)
/// with proper escaping of `\`, `;`, `,`, `"`, and `:`.
pub fn encode_wifi_qr(ssid: &str, psk: &str) -> String {
    fn escape(s: &str) -> String {
        let mut out = String::with_capacity(s.len());
        for c in s.chars() {
            if matches!(c, '\\' | ';' | ',' | '"' | ':') {
                out.push('\\');
            }
            out.push(c);
        }
        out
    }
    format!("WIFI:T:WPA;S:{};P:{};;", escape(ssid), escape(psk))
}

/// Render an arbitrary string (typically a pairing URI) into a QR code boolean matrix.
pub fn render_qr_matrix(data: &str) -> Result<QrMatrix, PairingError> {
    let code = QrCode::new(data.as_bytes()).map_err(|e| PairingError::QrEncode(e.to_string()))?;
    let size = code.width() as u32;
    let modules = code
        .into_colors()
        .into_iter()
        .map(|c| c == Color::Dark)
        .collect();
    Ok(QrMatrix { size, modules })
}

/// Format a 6-digit PIN as `"XXX XXX"`.
pub fn format_pin(pin: u32) -> String {
    let clamped = pin % 1_000_000;
    format!("{:03} {:03}", clamped / 1_000, clamped % 1_000)
}

/// Normalize a user-entered 6-digit PIN (strips spaces and dashes) into `"XXXXXX"`.
pub fn normalize_pin(raw: &str) -> Option<String> {
    let digits: String = raw
        .chars()
        .filter(|c| !c.is_whitespace() && *c != '-')
        .collect();
    if digits.len() == 6 && digits.bytes().all(|b| b.is_ascii_digit()) {
        Some(digits)
    } else {
        None
    }
}

/// Derive a key-confirmation MAC binding the SPAKE2 shared key to the TLS session exporter.
pub fn pake_confirm_mac(shared_key: &[u8], tls_exporter: &[u8; 32], role: &str) -> [u8; 32] {
    let mut hasher = blake3::Hasher::new_derive_key("nearshare pake confirm v1");
    hasher.update(role.as_bytes());
    hasher.update(tls_exporter);
    hasher.update(shared_key);
    *hasher.finalize().as_bytes()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pairing_uri_round_trip_and_qr_render() {
        let payload = PairingPayload {
            version: 1,
            device_id: "abc123def456".into(),
            pubkey: [0x55u8; 32],
            name: "MacBook Pro".into(),
            model: "macos".into(),
            addrs: vec!["192.168.1.42:52188".into()],
            expires_at: 2_000_000_000,
            hotspot: None,
        };
        let uri = encode_pairing_uri(&payload).unwrap();
        assert!(uri.starts_with(PAIRING_URI_PREFIX));

        let decoded = decode_pairing_uri(&uri, 1_900_000_000).unwrap();
        assert_eq!(decoded, payload);

        let qr = render_qr_matrix(&uri).unwrap();
        assert!(qr.size >= 21);
        assert_eq!(qr.modules.len(), (qr.size * qr.size) as usize);
    }

    #[test]
    fn hotspot_pairing_uri_and_wifi_qr_escaping() {
        let payload = PairingPayload {
            version: 1,
            device_id: "abc123".into(),
            pubkey: [0x77u8; 32],
            name: "Pixel 9".into(),
            model: "android".into(),
            addrs: vec!["192.168.43.1:52188".into()],
            expires_at: 2_000_000_000,
            hotspot: Some(HotspotCredentials {
                ssid: "AndroidShare_42".into(),
                psk: "pass;with:special\\chars".into(),
                gateway: "192.168.43.1".into(),
                port: 52188,
            }),
        };
        let uri = encode_pairing_uri(&payload).unwrap();
        let decoded = decode_pairing_uri(&uri, 1_900_000_000).unwrap();
        assert_eq!(decoded, payload);

        let wifi_qr = encode_wifi_qr("My;Net:1", "p\\w,1\"");
        assert_eq!(wifi_qr, r#"WIFI:T:WPA;S:My\;Net\:1;P:p\\w\,1\";;"#);
    }

    #[test]
    fn pairing_uri_rejects_expired_and_traversal() {
        let payload = PairingPayload {
            version: 1,
            device_id: "id".into(),
            pubkey: [1u8; 32],
            name: "A".into(),
            model: "ios".into(),
            addrs: vec![],
            expires_at: 100,
            hotspot: None,
        };
        let uri = encode_pairing_uri(&payload).unwrap();
        assert!(matches!(
            decode_pairing_uri(&uri, 200),
            Err(PairingError::Expired)
        ));
        assert!(matches!(
            decode_pairing_uri("nearshare://pair?v=1&d=..%2e%2e", 0),
            Err(PairingError::UnsafeUri)
        ));
    }

    #[test]
    fn pin_normalization_and_pake_mac() {
        assert_eq!(format_pin(42_007), "042 007");
        assert_eq!(normalize_pin("042 007").as_deref(), Some("042007"));
        assert_eq!(normalize_pin("042-007").as_deref(), Some("042007"));
        assert_eq!(normalize_pin("12345"), None);
        assert_eq!(normalize_pin("12345a"), None);

        let exp = [0xAAu8; 32];
        let m_init = pake_confirm_mac(b"secret", &exp, "initiator");
        let m_resp = pake_confirm_mac(b"secret", &exp, "responder");
        assert_ne!(m_init, m_resp);
        assert_eq!(m_init, pake_confirm_mac(b"secret", &exp, "initiator"));
    }
}
