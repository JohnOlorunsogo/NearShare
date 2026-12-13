pub mod external;
pub mod mdns;

use crate::error::Result;
use crate::identity::DeviceId;
use async_trait::async_trait;
use futures::stream::BoxStream;
use std::net::SocketAddr;

/// mDNS service type advertised on the local network.
pub const MDNS_SERVICE_TYPE: &str = "_nearshare._udp.local.";

/// Information this device advertises to nearby peers.
#[derive(Debug, Clone)]
pub struct Advert {
    pub device_id: DeviceId,
    pub pubkey: [u8; 32],
    pub name: String,
    pub model: String,
    pub port: u16,
}

/// A peer discovered via mDNS or an external platform shim (e.g., iOS Bonjour).
#[derive(Debug, Clone, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct DiscoveredPeer {
    pub id: DeviceId,
    pub pubkey: [u8; 32],
    pub name: String,
    pub model: String,
    pub addrs: Vec<SocketAddr>,
    pub trusted: bool,
}

/// Discovery lifecycle events emitted by a `Discovery` implementation.
#[derive(Debug, Clone)]
pub enum PeerEvent {
    Found(DiscoveredPeer),
    Lost(DeviceId),
}

/// Abstraction over peer discovery mechanisms (mDNS, iOS Bonjour shim, QR/manual).
#[async_trait]
pub trait Discovery: Send + Sync {
    async fn advertise(&self, advert: &Advert) -> Result<()>;
    fn events(&self) -> BoxStream<'static, PeerEvent>;
    async fn shutdown(&self);
}
