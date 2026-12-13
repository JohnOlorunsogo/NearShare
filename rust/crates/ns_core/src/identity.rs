use crate::error::{EngineError, Result};
use data_encoding::BASE32_NOPAD;
use ed25519_dalek::{SigningKey, VerifyingKey};
use rcgen::{CertificateParams, DistinguishedName, KeyPair, PKCS_ED25519};
use rustls::pki_types::{CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer};
use x509_parser::prelude::*;
use zeroize::Zeroizing;

/// Short, human-displayable device identifier: base32(BLAKE3(pubkey)[0..16]).
#[derive(Debug, Clone, PartialEq, Eq, Hash, serde::Serialize, serde::Deserialize)]
pub struct DeviceId(pub String);

impl DeviceId {
    /// Derive a `DeviceId` deterministically from a 32-byte Ed25519 public key.
    pub fn from_pubkey(pubkey: &[u8; 32]) -> Self {
        let hash = blake3::hash(pubkey);
        let encoded = BASE32_NOPAD.encode(&hash.as_bytes()[..16]).to_lowercase();
        Self(encoded)
    }

    pub fn as_str(&self) -> &str {
        &self.0
    }
}

impl std::fmt::Display for DeviceId {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(&self.0)
    }
}

/// Persistent device cryptographic identity backed by a 32-byte Ed25519 seed.
pub struct Identity {
    verifying_key: VerifyingKey,
    device_id: DeviceId,
    cert_der: CertificateDer<'static>,
    key_der: Zeroizing<Vec<u8>>,
}

impl Identity {
    /// Build an `Identity` from a host-supplied 32-byte Ed25519 seed and
    /// generate a fresh self-signed X.509 certificate for TLS 1.3.
    pub fn from_seed(seed_bytes: [u8; 32]) -> Result<Self> {
        let seed = Zeroizing::new(seed_bytes);
        let signing_key = SigningKey::from_bytes(&seed);
        let verifying_key = signing_key.verifying_key();
        let pubkey_bytes = verifying_key.to_bytes();
        let device_id = DeviceId::from_pubkey(&pubkey_bytes);

        // Encode Ed25519 seed as PKCS#8 v1 DER (RFC 8410) for rcgen & rustls.
        let pkcs8_der = Zeroizing::new(ed25519_seed_to_pkcs8(&seed));
        let key_pair = KeyPair::from_pkcs8_der_and_sign_algo(
            &PrivatePkcs8KeyDer::from(pkcs8_der.as_slice()),
            &PKCS_ED25519,
        )
        .map_err(|e| EngineError::Identity(format!("rcgen keypair: {e}")))?;

        let mut params = CertificateParams::new(vec![format!("{}.nearshare.local", device_id)])
            .map_err(|e| EngineError::Identity(format!("cert params: {e}")))?;
        let mut dn = DistinguishedName::new();
        dn.push(rcgen::DnType::CommonName, device_id.as_str());
        params.distinguished_name = dn;

        let cert = params
            .self_signed(&key_pair)
            .map_err(|e| EngineError::Identity(format!("self_signed cert: {e}")))?;

        Ok(Self {
            verifying_key,
            device_id,
            cert_der: cert.der().clone(),
            key_der: pkcs8_der,
        })
    }

    pub fn device_id(&self) -> &DeviceId {
        &self.device_id
    }

    pub fn public_key_bytes(&self) -> [u8; 32] {
        self.verifying_key.to_bytes()
    }

    pub fn public_key_hex(&self) -> String {
        hex::encode(self.public_key_bytes())
    }

    pub fn cert_der(&self) -> CertificateDer<'static> {
        self.cert_der.clone()
    }

    pub fn private_key_der(&self) -> PrivateKeyDer<'static> {
        PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(self.key_der.as_slice().to_vec()))
    }
}

/// Extract the 32-byte Ed25519 public key from a peer's DER-encoded X.509 certificate.
pub fn extract_ed25519_pubkey(cert_der: &[u8]) -> Result<[u8; 32]> {
    let (_, cert) = X509Certificate::from_der(cert_der)
        .map_err(|e| EngineError::Tls(format!("invalid peer x509 cert: {e}")))?;
    let spki = cert.public_key();
    let raw = spki.subject_public_key.data.as_ref();
    let key_bytes: [u8; 32] = raw.try_into().map_err(|_| {
        EngineError::Tls(format!(
            "peer certificate key is not 32-byte Ed25519 (got {} bytes)",
            raw.len()
        ))
    })?;
    VerifyingKey::from_bytes(&key_bytes)
        .map_err(|e| EngineError::Tls(format!("invalid Ed25519 public key: {e}")))?;
    Ok(key_bytes)
}

/// Construct a standard PKCS#8 v1 DER structure for an Ed25519 private key seed (RFC 8410).
fn ed25519_seed_to_pkcs8(seed: &[u8; 32]) -> Vec<u8> {
    const PREFIX: [u8; 16] = [
        0x30, 0x2e, // SEQUENCE (46 bytes)
        0x02, 0x01, 0x00, // INTEGER 0 (version)
        0x30, 0x05, // SEQUENCE (5 bytes)
        0x06, 0x03, 0x2b, 0x65, 0x70, // OID 1.3.101.112 (id-Ed25519)
        0x04, 0x22, // OCTET STRING (34 bytes)
        0x04, 0x20, // OCTET STRING (32 bytes)
    ];
    let mut out = Vec::with_capacity(48);
    out.extend_from_slice(&PREFIX);
    out.extend_from_slice(seed);
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn identity_round_trips_pubkey_through_x509_cert() {
        let seed = [0xABu8; 32];
        let id = Identity::from_seed(seed).unwrap();

        let extracted = extract_ed25519_pubkey(id.cert_der().as_ref()).unwrap();
        assert_eq!(extracted, id.public_key_bytes());
        assert_eq!(DeviceId::from_pubkey(&extracted), *id.device_id());
    }

    #[test]
    fn different_seeds_produce_different_device_ids() {
        let id1 = Identity::from_seed([1u8; 32]).unwrap();
        let id2 = Identity::from_seed([2u8; 32]).unwrap();
        assert_ne!(id1.device_id(), id2.device_id());
        assert_ne!(id1.public_key_bytes(), id2.public_key_bytes());
    }
}
