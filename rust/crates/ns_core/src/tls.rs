use crate::error::{EngineError, Result};
use crate::identity::{Identity, extract_ed25519_pubkey};
use ns_proto::ALPN;
use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::crypto::{CryptoProvider, verify_tls12_signature, verify_tls13_signature};
use rustls::pki_types::{CertificateDer, ServerName, UnixTime};
use rustls::server::danger::{ClientCertVerified, ClientCertVerifier};
use rustls::{DigitallySignedStruct, DistinguishedName, Error as TlsError, SignatureScheme};
use std::sync::Arc;
use std::time::Duration;

/// Build the `quinn::ServerConfig` and `quinn::ClientConfig` for mutual TLS 1.3
/// using self-signed Ed25519 certificates.
///
/// Certificate chain verification accepts any well-formed Ed25519 self-signed
/// certificate and verifies the TLS handshake signature; peer authorization
/// (trust store / discovery fingerprint / SAS) is enforced immediately after
/// the handshake using the extracted Ed25519 public key.
pub fn build_quic_configs(
    identity: &Identity,
) -> Result<(quinn::ServerConfig, quinn::ClientConfig)> {
    #[allow(deprecated)]
    let provider = Arc::new(rustls::crypto::ring::default_provider());
    let cert_chain = vec![identity.cert_der()];

    // Server TLS config (requires client certificate for mutual authentication).
    let client_verifier = Arc::new(PeerEd25519CertVerifier::new(provider.clone()));
    let mut server_tls = rustls::ServerConfig::builder_with_provider(provider.clone())
        .with_protocol_versions(&[&rustls::version::TLS13])
        .map_err(|e| EngineError::Tls(format!("server protocol versions: {e}")))?
        .with_client_cert_verifier(client_verifier)
        .with_single_cert(cert_chain.clone(), identity.private_key_der())
        .map_err(|e| EngineError::Tls(format!("server cert: {e}")))?;
    server_tls.alpn_protocols = vec![ALPN.to_vec()];
    server_tls.max_early_data_size = 0;

    let quic_server_crypto = quinn::crypto::rustls::QuicServerConfig::try_from(server_tls)
        .map_err(|e| EngineError::Tls(format!("quinn server config: {e}")))?;
    let mut server_config = quinn::ServerConfig::with_crypto(Arc::new(quic_server_crypto));
    server_config.transport_config(Arc::new(build_transport_config()));

    // Client TLS config (presents client certificate for mutual authentication).
    let server_verifier = Arc::new(PeerEd25519CertVerifier::new(provider.clone()));
    let mut client_tls = rustls::ClientConfig::builder_with_provider(provider)
        .with_protocol_versions(&[&rustls::version::TLS13])
        .map_err(|e| EngineError::Tls(format!("client protocol versions: {e}")))?
        .dangerous()
        .with_custom_certificate_verifier(server_verifier)
        .with_client_auth_cert(cert_chain, identity.private_key_der())
        .map_err(|e| EngineError::Tls(format!("client cert: {e}")))?;
    client_tls.alpn_protocols = vec![ALPN.to_vec()];

    let quic_client_crypto = quinn::crypto::rustls::QuicClientConfig::try_from(client_tls)
        .map_err(|e| EngineError::Tls(format!("quinn client config: {e}")))?;
    let mut client_config = quinn::ClientConfig::new(Arc::new(quic_client_crypto));
    client_config.transport_config(Arc::new(build_transport_config()));

    Ok((server_config, client_config))
}

fn build_transport_config() -> quinn::TransportConfig {
    let mut cfg = quinn::TransportConfig::default();
    cfg.max_idle_timeout(Some(
        Duration::from_secs(15)
            .try_into()
            .expect("15s fits VarInt"),
    ));
    cfg.keep_alive_interval(Some(Duration::from_secs(5)));
    // Generous flow-control windows for high-throughput LAN transfers.
    cfg.stream_receive_window((16u32 * 1024 * 1024).into());
    cfg.receive_window((32u32 * 1024 * 1024).into());
    cfg.send_window(32 * 1024 * 1024);
    cfg
}

/// Extract the peer's 32-byte Ed25519 public key from an established QUIC connection.
pub fn peer_pubkey_from_connection(conn: &quinn::Connection) -> Result<[u8; 32]> {
    let peer_identity = conn
        .peer_identity()
        .ok_or_else(|| EngineError::Tls("missing peer TLS identity".into()))?;
    let certs = peer_identity
        .downcast::<Vec<CertificateDer<'static>>>()
        .map_err(|_| EngineError::Tls("unexpected peer identity type".into()))?;
    let leaf = certs
        .first()
        .ok_or_else(|| EngineError::Tls("empty peer certificate chain".into()))?;
    extract_ed25519_pubkey(leaf.as_ref())
}

/// Export 32 bytes of keying material from the active TLS 1.3 session for SAS derivation.
pub fn export_sas_keying_material(conn: &quinn::Connection) -> Result<[u8; 32]> {
    let mut out = [0u8; 32];
    conn.export_keying_material(&mut out, ns_proto::TLS_SAS_EXPORTER_LABEL, b"")
        .map_err(|e| EngineError::Tls(format!("export_keying_material failed: {e:?}")))?;
    Ok(out)
}

#[derive(Debug)]
struct PeerEd25519CertVerifier {
    provider: Arc<CryptoProvider>,
}

impl PeerEd25519CertVerifier {
    fn new(provider: Arc<CryptoProvider>) -> Self {
        Self { provider }
    }

    fn validate_ed25519_leaf(cert: &CertificateDer<'_>) -> std::result::Result<(), TlsError> {
        extract_ed25519_pubkey(cert.as_ref())
            .map(|_| ())
            .map_err(|_| TlsError::InvalidCertificate(rustls::CertificateError::BadEncoding))
    }
}

impl ServerCertVerifier for PeerEd25519CertVerifier {
    fn verify_server_cert(
        &self,
        end_entity: &CertificateDer<'_>,
        _intermediates: &[CertificateDer<'_>],
        _server_name: &ServerName<'_>,
        _ocsp_response: &[u8],
        _now: UnixTime,
    ) -> std::result::Result<ServerCertVerified, TlsError> {
        Self::validate_ed25519_leaf(end_entity)?;
        Ok(ServerCertVerified::assertion())
    }

    fn verify_tls12_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> std::result::Result<HandshakeSignatureValid, TlsError> {
        verify_tls12_signature(
            message,
            cert,
            dss,
            &self.provider.signature_verification_algorithms,
        )
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> std::result::Result<HandshakeSignatureValid, TlsError> {
        verify_tls13_signature(
            message,
            cert,
            dss,
            &self.provider.signature_verification_algorithms,
        )
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        self.provider
            .signature_verification_algorithms
            .supported_schemes()
    }
}

impl ClientCertVerifier for PeerEd25519CertVerifier {
    fn root_hint_subjects(&self) -> &[DistinguishedName] {
        &[]
    }

    fn verify_client_cert(
        &self,
        end_entity: &CertificateDer<'_>,
        _intermediates: &[CertificateDer<'_>],
        _now: UnixTime,
    ) -> std::result::Result<ClientCertVerified, TlsError> {
        Self::validate_ed25519_leaf(end_entity)?;
        Ok(ClientCertVerified::assertion())
    }

    fn verify_tls12_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> std::result::Result<HandshakeSignatureValid, TlsError> {
        verify_tls12_signature(
            message,
            cert,
            dss,
            &self.provider.signature_verification_algorithms,
        )
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> std::result::Result<HandshakeSignatureValid, TlsError> {
        verify_tls13_signature(
            message,
            cert,
            dss,
            &self.provider.signature_verification_algorithms,
        )
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        self.provider
            .signature_verification_algorithms
            .supported_schemes()
    }

    fn client_auth_mandatory(&self) -> bool {
        true
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn builds_server_and_client_quic_configs() {
        let id = Identity::from_seed([7u8; 32]).unwrap();
        let (_server, _client) = build_quic_configs(&id).unwrap();
    }
}
