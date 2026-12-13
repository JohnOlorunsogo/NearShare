//! Core peer-to-peer engine for Near Share.

pub mod error;
pub mod identity;
pub mod store;
pub mod tls;

pub use error::{EngineError, Result};
pub use identity::{DeviceId, Identity, extract_ed25519_pubkey};
pub use store::{
    KnownDevice, Store, TransferDirection, TransferFileRecord, TransferRecord, TransferStatus,
};
