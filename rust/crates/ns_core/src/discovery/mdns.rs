use crate::discovery::{Advert, DiscoveredPeer, Discovery, MDNS_SERVICE_TYPE, PeerEvent};
use crate::error::{EngineError, Result};
use crate::identity::DeviceId;
use async_trait::async_trait;
use futures::StreamExt;
use futures::stream::BoxStream;
use mdns_sd::{ServiceDaemon, ServiceEvent, ServiceInfo};
use std::collections::HashMap;
use std::net::SocketAddr;
use std::sync::{Arc, Mutex};
use tokio::sync::broadcast;
use tracing::{debug, warn};

/// Local-network peer discovery backed by `mdns-sd`.
pub struct MdnsDiscovery {
    daemon: ServiceDaemon,
    tx: broadcast::Sender<PeerEvent>,
    fullname_to_id: Arc<Mutex<HashMap<String, DeviceId>>>,
    registered_fullname: Mutex<Option<String>>,
}

impl MdnsDiscovery {
    pub fn new(self_id: DeviceId) -> Result<Self> {
        let daemon = ServiceDaemon::new()
            .map_err(|e| EngineError::Discovery(format!("mdns daemon init: {e}")))?;
        let (tx, _) = broadcast::channel(64);
        let fullname_to_id = Arc::new(Mutex::new(HashMap::new()));

        let receiver = daemon
            .browse(MDNS_SERVICE_TYPE)
            .map_err(|e| EngineError::Discovery(format!("mdns browse: {e}")))?;

        let tx_clone = tx.clone();
        let map_clone = fullname_to_id.clone();
        let own_id = self_id.clone();

        tokio::spawn(async move {
            while let Ok(event) = receiver.recv_async().await {
                match event {
                    ServiceEvent::ServiceResolved(info) => {
                        if let Some(peer) = parse_service_info(&info, &own_id) {
                            map_clone
                                .lock()
                                .expect("mdns map lock")
                                .insert(info.get_fullname().to_string(), peer.id.clone());
                            let _ = tx_clone.send(PeerEvent::Found(peer));
                        }
                    }
                    ServiceEvent::ServiceRemoved(_ty, fullname) => {
                        if let Some(id) = map_clone
                            .lock()
                            .expect("mdns map lock")
                            .remove(&fullname)
                        {
                            let _ = tx_clone.send(PeerEvent::Lost(id));
                        }
                    }
                    other => {
                        debug!(?other, "mdns event");
                    }
                }
            }
        });

        Ok(Self {
            daemon,
            tx,
            fullname_to_id,
            registered_fullname: Mutex::new(None),
        })
    }
}

#[async_trait]
impl Discovery for MdnsDiscovery {
    async fn advertise(&self, advert: &Advert) -> Result<()> {
        let instance_name = format!("ns-{}", advert.device_id.as_str());
        let host_name = format!("{}.local.", instance_name);
        let fp_hex = hex::encode(advert.pubkey);

        let properties = [
            ("id", advert.device_id.as_str()),
            ("fp", fp_hex.as_str()),
            ("name", advert.name.as_str()),
            ("model", advert.model.as_str()),
            ("v", "1"),
        ];

        let service_info = ServiceInfo::new(
            MDNS_SERVICE_TYPE,
            &instance_name,
            &host_name,
            "",
            advert.port,
            &properties[..],
        )
        .map_err(|e| EngineError::Discovery(format!("mdns service info: {e}")))?
        .enable_addr_auto();

        let fullname = service_info.get_fullname().to_string();
        self.daemon
            .register(service_info)
            .map_err(|e| EngineError::Discovery(format!("mdns register: {e}")))?;
        *self.registered_fullname.lock().expect("mdns reg lock") = Some(fullname);
        Ok(())
    }

    fn events(&self) -> BoxStream<'static, PeerEvent> {
        let rx = self.tx.subscribe();
        tokio_stream::wrappers::BroadcastStream::new(rx)
            .filter_map(|res| async move { res.ok() })
            .boxed()
    }

    async fn shutdown(&self) {
        if let Some(fullname) = self
            .registered_fullname
            .lock()
            .expect("mdns reg lock")
            .take()
        {
            if let Err(e) = self.daemon.unregister(&fullname) {
                warn!(error = %e, "mdns unregister failed");
            }
        }
        let _ = self.daemon.shutdown();
        self.fullname_to_id.lock().expect("mdns map lock").clear();
    }
}

fn parse_service_info(info: &ServiceInfo, self_id: &DeviceId) -> Option<DiscoveredPeer> {
    let props = info.get_properties();
    let id_str = props.get_property_val_str("id")?;
    let id = DeviceId(id_str.to_string());
    if &id == self_id {
        return None;
    }

    let fp_hex = props.get_property_val_str("fp")?;
    let pubkey_vec = hex::decode(fp_hex).ok()?;
    let pubkey: [u8; 32] = pubkey_vec.try_into().ok()?;

    // Verify the claimed DeviceId matches the advertised public key.
    if DeviceId::from_pubkey(&pubkey) != id {
        warn!(claimed = %id, "ignoring mDNS peer with mismatched id/pubkey");
        return None;
    }

    let name = props
        .get_property_val_str("name")
        .unwrap_or("Unknown Device")
        .to_string();
    let model = props
        .get_property_val_str("model")
        .unwrap_or("Unknown")
        .to_string();
    let port = info.get_port();

    let mut addrs: Vec<SocketAddr> = info
        .get_addresses()
        .iter()
        .map(|ip| SocketAddr::new(*ip, port))
        .collect();
    if addrs.is_empty() {
        return None;
    }
    // Prefer IPv4 addresses first for reliable LAN connectivity.
    addrs.sort_by_key(|a| if a.is_ipv4() { 0 } else { 1 });

    Some(DiscoveredPeer {
        id,
        pubkey,
        name,
        model,
        addrs,
        trusted: false,
    })
}
