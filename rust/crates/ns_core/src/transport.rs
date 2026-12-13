use crate::error::{EngineError, Result};
use crate::identity::Identity;
use crate::tls::build_quic_configs;
use ns_proto::{Control, decode_control_payload, encode_control, validate_frame_len};
use std::net::{Ipv4Addr, Ipv6Addr, SocketAddr, UdpSocket};
use std::time::Duration;
use tokio::task::JoinSet;

/// Dual-stack QUIC endpoint acting as both listener and dialer.
#[derive(Clone)]
pub struct Transport {
    endpoint: quinn::Endpoint,
    local_addr: SocketAddr,
}

impl Transport {
    /// Bind a new QUIC endpoint on an ephemeral port (`[::]:0` with IPv4 fallback).
    pub fn bind(identity: &Identity, bind_port: u16) -> Result<Self> {
        let (server_config, client_config) = build_quic_configs(identity)?;

        let socket = bind_dual_stack_udp(bind_port)?;
        let local_addr = socket.local_addr()?;

        let runtime = quinn::default_runtime()
            .ok_or_else(|| EngineError::Transport("no async runtime available for quinn".into()))?;
        let mut endpoint = quinn::Endpoint::new(
            quinn::EndpointConfig::default(),
            Some(server_config),
            socket,
            runtime,
        )
        .map_err(|e| EngineError::Transport(format!("quinn endpoint init: {e}")))?;
        endpoint.set_default_client_config(client_config);

        Ok(Self {
            endpoint,
            local_addr,
        })
    }

    pub fn local_addr(&self) -> SocketAddr {
        self.local_addr
    }

    pub fn port(&self) -> u16 {
        self.local_addr.port()
    }

    /// Accept the next incoming QUIC connection, or `None` if the endpoint closed.
    pub async fn accept(&self) -> Option<quinn::Incoming> {
        self.endpoint.accept().await
    }

    /// Connect to a peer by racing all advertised addresses (happy-eyeballs style).
    pub async fn connect_any(
        &self,
        addrs: &[SocketAddr],
        server_name: &str,
    ) -> Result<quinn::Connection> {
        if addrs.is_empty() {
            return Err(EngineError::Transport(
                "peer has no reachable addresses".into(),
            ));
        }

        let mut join_set = JoinSet::new();
        for &addr in addrs {
            let ep = self.endpoint.clone();
            let sni = server_name.to_string();
            join_set.spawn(async move {
                let connecting = ep
                    .connect(addr, &sni)
                    .map_err(|e| EngineError::Transport(format!("connect {addr}: {e}")))?;
                tokio::time::timeout(Duration::from_secs(8), connecting)
                    .await
                    .map_err(|_| EngineError::Transport(format!("connect {addr} timed out")))?
                    .map_err(|e| EngineError::Transport(format!("handshake {addr}: {e}")))
            });
        }

        let mut last_err = EngineError::Transport("connection failed".into());
        while let Some(res) = join_set.join_next().await {
            match res {
                Ok(Ok(conn)) => {
                    join_set.abort_all();
                    return Ok(conn);
                }
                Ok(Err(e)) => last_err = e,
                Err(e) => last_err = EngineError::Transport(format!("connect task panic: {e}")),
            }
        }
        Err(last_err)
    }

    pub fn close(&self) {
        self.endpoint.close(0u32.into(), b"shutdown");
    }
}

/// Bind a UDP socket on `[::]:port` if supported, falling back to `0.0.0.0:port`.
fn bind_dual_stack_udp(port: u16) -> Result<UdpSocket> {
    let v6_addr = SocketAddr::from((Ipv6Addr::UNSPECIFIED, port));
    if let Ok(sock) = UdpSocket::bind(v6_addr) {
        return Ok(sock);
    }
    let v4_addr = SocketAddr::from((Ipv4Addr::UNSPECIFIED, port));
    Ok(UdpSocket::bind(v4_addr)?)
}

/// Write a single length-prefixed CBOR `Control` frame to a QUIC send stream.
pub async fn send_control(send: &mut quinn::SendStream, msg: &Control) -> Result<()> {
    let frame = encode_control(msg)?;
    send.write_all(&frame)
        .await
        .map_err(|e| EngineError::Transport(format!("write control frame: {e}")))?;
    Ok(())
}

/// Read a single length-prefixed CBOR `Control` frame from a QUIC recv stream.
pub async fn recv_control(recv: &mut quinn::RecvStream) -> Result<Control> {
    let mut len_buf = [0u8; 4];
    recv.read_exact(&mut len_buf)
        .await
        .map_err(|e| EngineError::Transport(format!("read control frame len: {e}")))?;
    let len = u32::from_be_bytes(len_buf);
    let payload_len = validate_frame_len(len)?;
    let mut payload = vec![0u8; payload_len];
    recv.read_exact(&mut payload)
        .await
        .map_err(|e| EngineError::Transport(format!("read control frame payload: {e}")))?;
    Ok(decode_control_payload(&payload)?)
}
