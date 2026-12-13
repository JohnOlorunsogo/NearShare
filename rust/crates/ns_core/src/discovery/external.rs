use crate::discovery::{Advert, DiscoveredPeer, Discovery, PeerEvent};
use crate::error::Result;
use crate::identity::DeviceId;
use async_trait::async_trait;
use futures::StreamExt;
use futures::stream::BoxStream;
use tokio::sync::broadcast;

/// Discovery source fed externally (e.g., from an iOS `NWBrowser` Swift shim,
/// QR code pairing, or integration tests).
#[derive(Clone)]
pub struct ExternalDiscovery {
    tx: broadcast::Sender<PeerEvent>,
}

impl ExternalDiscovery {
    pub fn new() -> Self {
        let (tx, _) = broadcast::channel(64);
        Self { tx }
    }

    pub fn push_found(&self, peer: DiscoveredPeer) {
        let _ = self.tx.send(PeerEvent::Found(peer));
    }

    pub fn push_lost(&self, id: DeviceId) {
        let _ = self.tx.send(PeerEvent::Lost(id));
    }
}

impl Default for ExternalDiscovery {
    fn default() -> Self {
        Self::new()
    }
}

#[async_trait]
impl Discovery for ExternalDiscovery {
    async fn advertise(&self, _advert: &Advert) -> Result<()> {
        Ok(())
    }

    fn events(&self) -> BoxStream<'static, PeerEvent> {
        let rx = self.tx.subscribe();
        tokio_stream::wrappers::BroadcastStream::new(rx)
            .filter_map(|res| async move { res.ok() })
            .boxed()
    }

    async fn shutdown(&self) {}
}
