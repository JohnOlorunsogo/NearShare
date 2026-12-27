use ns_proto::CodecError;
use thiserror::Error;

/// Unified error type for the Near Share core engine.
#[derive(Debug, Error)]
pub enum EngineError {
    #[error("invalid identity seed or key: {0}")]
    Identity(String),

    #[error("TLS configuration or certificate error: {0}")]
    Tls(String),

    #[error("peer public key mismatch (expected {expected}, got {actual})")]
    PeerKeyMismatch { expected: String, actual: String },

    #[error("peer not found: {0}")]
    PeerNotFound(String),

    #[error("transfer not found: {0}")]
    TransferNotFound(String),

    #[error("protocol framing error: {0}")]
    Codec(#[from] CodecError),

    #[error("protocol error: {0}")]
    Protocol(String),

    #[error("SAS verification failed or rejected")]
    SasRejected,

    #[error("pairing failed: {0}")]
    Pairing(String),

    #[error("transfer rejected by peer: {0:?}")]
    Rejected(ns_proto::RejectReason),

    #[error("transfer cancelled: {0:?}")]
    Cancelled(ns_proto::CancelReason),

    #[error("peer stopped the transfer: {0:?}")]
    PeerStopped(ns_proto::CancelReason),

    #[error("insufficient storage: need {needed} bytes, available {available} bytes")]
    InsufficientStorage { needed: u64, available: u64 },

    #[error("hash verification failed for file {file_id}")]
    HashMismatch { file_id: u32 },

    #[error("network transport error: {0}")]
    Transport(String),

    #[error("discovery error: {0}")]
    Discovery(String),

    #[error("database error: {0}")]
    Database(#[from] rusqlite::Error),

    #[error("I/O error: {0}")]
    Io(#[from] std::io::Error),
}

impl EngineError {
    /// What a peer's `Cancel` means here. Only a person cancelling counts as
    /// cancelled; anything else is a failure that can be tried again.
    pub(crate) fn from_peer(reason: ns_proto::CancelReason) -> Self {
        match reason {
            ns_proto::CancelReason::UserCancelled => Self::Cancelled(reason),
            other => Self::PeerStopped(other),
        }
    }
}

pub type Result<T> = std::result::Result<T, EngineError>;
