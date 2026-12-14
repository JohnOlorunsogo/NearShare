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

/// Sliding-window median RSSI filter that rejects noisy single-packet RF spikes.
#[derive(Debug, Clone)]
pub struct RssiProximityFilter {
    window_size: usize,
    threshold_dbm: i32,
    samples: Vec<i32>,
}

impl RssiProximityFilter {
    pub fn new(window_size: usize, threshold_dbm: i32) -> Self {
        Self {
            window_size: window_size.max(1),
            threshold_dbm,
            samples: Vec::with_capacity(window_size.max(1)),
        }
    }

    /// Push a new RSSI reading (dBm) and return whether the smoothed median meets
    /// the proximity threshold (`median >= threshold_dbm`).
    pub fn push(&mut self, rssi_dbm: i32) -> bool {
        if self.samples.len() == self.window_size {
            self.samples.remove(0);
        }
        self.samples.push(rssi_dbm);
        self.median().is_some_and(|m| m >= self.threshold_dbm)
    }

    pub fn median(&self) -> Option<i32> {
        if self.samples.is_empty() {
            return None;
        }
        let mut sorted = self.samples.clone();
        sorted.sort_unstable();
        Some(sorted[sorted.len() / 2])
    }
}

/// Incremental BLAKE3 chunked integrity verifier (256 KiB slices) allowing
/// in-memory verification of each chunk prior to committing bytes to disk.
pub const VERIFIED_CHUNK_SIZE: usize = 256 * 1024;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ChunkManifest {
    pub chunk_hashes: Vec<[u8; 32]>,
    pub root_hash: [u8; 32],
}

impl ChunkManifest {
    /// Build a chunk manifest and Merkle-style BLAKE3 root over `data`.
    pub fn from_bytes(data: &[u8]) -> Self {
        let mut chunk_hashes = Vec::new();
        for slice in data.chunks(VERIFIED_CHUNK_SIZE) {
            chunk_hashes.push(*blake3::hash(slice).as_bytes());
        }
        if chunk_hashes.is_empty() {
            chunk_hashes.push(*blake3::hash(&[]).as_bytes());
        }
        let root_hash = Self::compute_root(&chunk_hashes);
        Self {
            chunk_hashes,
            root_hash,
        }
    }

    /// Compute the BLAKE3 root hash over an ordered list of chunk digests.
    pub fn compute_root(chunk_hashes: &[[u8; 32]]) -> [u8; 32] {
        let mut hasher = blake3::Hasher::new_derive_key("nearshare chunk root v1");
        for h in chunk_hashes {
            hasher.update(h);
        }
        *hasher.finalize().as_bytes()
    }

    /// Verify a single chunk in memory against its expected digest.
    pub fn verify_chunk(&self, chunk_index: usize, bytes: &[u8]) -> bool {
        let Some(expected) = self.chunk_hashes.get(chunk_index) else {
            return false;
        };
        blake3::hash(bytes) == blake3::Hash::from(*expected)
    }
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

    #[test]
    fn rssi_filter_smooths_spikes() {
        let mut f = RssiProximityFilter::new(5, -65);
        assert!(!f.push(-80));
        assert!(!f.push(-78));
        // Single strong spike should not trigger when median is still -78.
        assert!(!f.push(-45));
        assert!(!f.push(-75));
        // Once close readings dominate, median crosses -65.
        assert!(!f.push(-55));
        assert!(f.push(-52));
        assert!(f.push(-50));
    }

    #[test]
    fn chunk_manifest_verifies_valid_and_rejects_corrupted_chunk() {
        let mut data = vec![0x41u8; VERIFIED_CHUNK_SIZE * 2 + 100];
        data[VERIFIED_CHUNK_SIZE] = 0x42;
        let manifest = ChunkManifest::from_bytes(&data);
        assert_eq!(manifest.chunk_hashes.len(), 3);
        assert!(manifest.verify_chunk(0, &data[..VERIFIED_CHUNK_SIZE]));
        assert!(manifest.verify_chunk(1, &data[VERIFIED_CHUNK_SIZE..VERIFIED_CHUNK_SIZE * 2]));
        assert!(manifest.verify_chunk(2, &data[VERIFIED_CHUNK_SIZE * 2..]));

        let mut corrupted = data[..VERIFIED_CHUNK_SIZE].to_vec();
        corrupted[1234] ^= 0xFF;
        assert!(!manifest.verify_chunk(0, &corrupted));
    }
}
