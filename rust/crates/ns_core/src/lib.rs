//! Core peer-to-peer engine for Near Share.

pub mod discovery;
pub mod engine;
pub mod error;
pub mod identity;
pub mod offer;
pub mod pairing;
mod session;
pub mod store;
pub mod tls;
pub mod transfer;
pub mod transport;

pub use discovery::{Advert, DiscoveredPeer, Discovery, PeerEvent};
pub use engine::{Engine, EngineConfig, EngineEvent};
pub use error::{EngineError, Result};
pub use identity::{DeviceId, Identity, extract_ed25519_pubkey};
pub use pairing::{
    PairingPreview, PairingQrInfo, PinPairingInfo, QrPairOutcome, local_lan_addrs,
    preview_pairing_uri, preview_proximity_bootstrap,
};
pub use store::{
    KnownDevice, Store, TransferDirection, TransferFileRecord, TransferRecord, TransferStatus,
};
pub use transfer::SendSource;
pub use transport::Transport;
