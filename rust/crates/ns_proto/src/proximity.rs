use crate::pairing::{PairingError, PairingPayload};

/// Custom 128-bit BLE GATT Service UUID (avoids SIG-assigned 16-bit collisions).
pub const BLE_SERVICE_UUID: &str = "7e4f0001-8c2d-4a91-b3f0-9a1c5e2b7d01";

/// Custom 128-bit BLE GATT Characteristic UUID serving the CBOR bootstrap payload.
pub const BLE_BOOTSTRAP_CHAR_UUID: &str = "7e4f0002-8c2d-4a91-b3f0-9a1c5e2b7d01";

/// NFC ISO-DEP Application Identifier (`F0` + ASCII `"NSHARE"`).
pub const NFC_HCE_AID_HEX: &str = "F04E5348415245";

/// NDEF MIME type for Near Share out-of-band pairing records.
pub const NFC_MIME_TYPE: &str = "application/vnd.nearshare.pair";

/// Default BLE active-scan hardware timeout (seconds) to preserve battery.
pub const BLE_ACTIVE_SCAN_TIMEOUT_SECS: u32 = 30;

/// Default RSSI proximity threshold (dBm) for nearby huddle filtering.
pub const DEFAULT_RSSI_THRESHOLD_DBM: i32 = -65;

/// Maximum CBOR bootstrap payload length accepted over BLE GATT / NFC.
pub const MAX_BOOTSTRAP_CBOR_LEN: usize = 2048;

/// Encode a `PairingPayload` directly into compact binary CBOR for BLE GATT / NFC.
pub fn encode_bootstrap_cbor(payload: &PairingPayload) -> Result<Vec<u8>, PairingError> {
    let mut buf = Vec::new();
    ciborium::into_writer(payload, &mut buf).map_err(|e| PairingError::Cbor(e.to_string()))?;
    if buf.len() > MAX_BOOTSTRAP_CBOR_LEN {
        return Err(PairingError::UriTooLong);
    }
    Ok(buf)
}

/// Decode and validate a compact binary CBOR bootstrap payload received over BLE GATT or NFC.
pub fn decode_bootstrap_cbor(
    bytes: &[u8],
    now_epoch_sec: i64,
) -> Result<PairingPayload, PairingError> {
    if bytes.is_empty() || bytes.len() > MAX_BOOTSTRAP_CBOR_LEN {
        return Err(PairingError::UriTooLong);
    }
    let payload: PairingPayload =
        ciborium::from_reader(bytes).map_err(|e| PairingError::Cbor(e.to_string()))?;
    if payload.version != 1 {
        return Err(PairingError::UnsupportedVersion(payload.version));
    }
    if payload.expires_at > 0 && now_epoch_sec > payload.expires_at {
        return Err(PairingError::Expired);
    }
    Ok(payload)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bootstrap_cbor_round_trip_and_expiry() {
        let payload = PairingPayload {
            version: 1,
            device_id: "prox1234".into(),
            pubkey: [0x33u8; 32],
            name: "Pixel".into(),
            model: "android".into(),
            addrs: vec!["192.168.1.50:52188".into()],
            expires_at: 5000,
            hotspot: None,
        };
        let cbor = encode_bootstrap_cbor(&payload).unwrap();
        assert!(cbor.len() < 256);
        assert_eq!(decode_bootstrap_cbor(&cbor, 4000).unwrap(), payload);
        assert!(matches!(
            decode_bootstrap_cbor(&cbor, 6000),
            Err(PairingError::Expired)
        ));
    }
}
