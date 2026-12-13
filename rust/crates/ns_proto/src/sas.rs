/// Domain separation string for commit-reveal SAS derivation.
const SAS_DERIVE_CONTEXT: &str = "nearshare sas v1";

/// TLS exporter label used to bind the SAS to the active mTLS session.
pub const TLS_SAS_EXPORTER_LABEL: &[u8] = b"nearshare-sas";

/// Compute the commitment `BLAKE3(nonce)` sent in `SasCommit`.
pub fn commit(nonce: &[u8; 32]) -> [u8; 32] {
    *blake3::hash(nonce).as_bytes()
}

/// Verify in constant time that a revealed nonce matches a prior commitment.
pub fn verify_commit(expected_hash: &[u8; 32], revealed_nonce: &[u8; 32]) -> bool {
    let actual = blake3::hash(revealed_nonce);
    actual == blake3::Hash::from(*expected_hash)
}

/// Derive a 6-digit Short Authentication String (`0..=999_999`) bound to the TLS
/// session exporter and both peers' nonces.
pub fn sas_code(exporter: &[u8; 32], nonce_initiator: &[u8; 32], nonce_responder: &[u8; 32]) -> u32 {
    let mut hasher = blake3::Hasher::new_derive_key(SAS_DERIVE_CONTEXT);
    hasher.update(exporter);
    hasher.update(nonce_initiator);
    hasher.update(nonce_responder);
    let digest = hasher.finalize();
    let bytes: [u8; 4] = digest.as_bytes()[..4].try_into().expect("32 >= 4");
    u32::from_be_bytes(bytes) % 1_000_000
}

/// Format a 6-digit SAS code for display as `"XXX XXX"`.
pub fn format_sas_code(code: u32) -> String {
    let clamped = code % 1_000_000;
    format!("{:03} {:03}", clamped / 1_000, clamped % 1_000)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn commit_verify_succeeds_and_rejects_tampering() {
        let nonce = [0x42u8; 32];
        let hash = commit(&nonce);
        assert!(verify_commit(&hash, &nonce));

        let mut bad_nonce = nonce;
        bad_nonce[0] ^= 0x01;
        assert!(!verify_commit(&hash, &bad_nonce));
    }

    #[test]
    fn sas_code_is_deterministic_and_sensitive_to_inputs() {
        let exporter = [0x11u8; 32];
        let n_a = [0x22u8; 32];
        let n_b = [0x33u8; 32];

        let code1 = sas_code(&exporter, &n_a, &n_b);
        let code2 = sas_code(&exporter, &n_a, &n_b);
        assert_eq!(code1, code2);
        assert!(code1 < 1_000_000);

        // Swapping initiator/responder nonces must produce a different code.
        let swapped = sas_code(&exporter, &n_b, &n_a);
        assert_ne!(code1, swapped);

        // Changing a single bit in exporter or nonce changes the code.
        let mut alt_exp = exporter;
        alt_exp[31] ^= 1;
        assert_ne!(code1, sas_code(&alt_exp, &n_a, &n_b));

        let mut alt_na = n_a;
        alt_na[0] ^= 1;
        assert_ne!(code1, sas_code(&exporter, &alt_na, &n_b));
    }

    #[test]
    fn format_sas_pads_leading_zeros() {
        assert_eq!(format_sas_code(42), "000 042");
        assert_eq!(format_sas_code(123_456), "123 456");
        assert_eq!(format_sas_code(0), "000 000");
    }
}
