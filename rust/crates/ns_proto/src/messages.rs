use serde::{Deserialize, Serialize};
use uuid::Uuid;

/// QUIC Application-Layer Protocol Negotiation identifier.
pub const ALPN: &[u8] = b"nearshare/2";

/// Current wire protocol version.
pub const PROTOCOL_VERSION: u16 = 2;

/// Maximum allowed control frame payload size (1 MiB).
pub const MAX_CONTROL_FRAME: u32 = 1 << 20;

/// Length of the binary header on each file data uni-stream (`file_id: u32` + `offset: u64`).
pub const DATA_STREAM_HEADER_LEN: usize = 12;

/// Metadata describing a device on the network.
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq, Eq)]
pub struct DeviceInfo {
    pub id: String,
    pub name: String,
    pub model: String,
}

/// Metadata describing a single file in a transfer offer.
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq, Eq)]
pub struct FileMeta {
    pub id: u32,
    pub name: String,
    pub size: u64,
    pub mime: Option<String>,
    /// Optional POSIX-style relative path inside a shared folder (e.g. `"docs/sub/a.txt"`).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub rel_path: Option<String>,
}

/// Structured reason for rejecting a transfer offer.
#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum RejectReason {
    Declined,
    InsufficientStorage,
    Busy,
    Unsupported,
}

/// Structured reason for cancelling an active transfer.
#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum CancelReason {
    UserCancelled,
    IoError,
    HashMismatch,
    ProtocolError,
    SasMismatch,
    /// Too many requests from this device are waiting already.
    Busy,
}

/// Control messages exchanged over QUIC bi-stream 0 (CBOR encoded, length-prefixed).
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq, Eq)]
#[serde(tag = "t", rename_all = "snake_case")]
pub enum Control {
    /// First message in both directions. A connection that ends right after it
    /// only told the other side that this device is here.
    Hello {
        proto: u16,
        device: DeviceInfo,
        /// Whether the speaker trusts the device it is talking to. `None` from
        /// versions that did not say.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        trusts_peer: Option<bool>,
    },
    SasCommit {
        #[serde(with = "serde_bytes")]
        hash: [u8; 32],
    },
    SasNonce {
        #[serde(with = "serde_bytes")]
        nonce: [u8; 32],
    },
    SasReveal {
        #[serde(with = "serde_bytes")]
        nonce: [u8; 32],
    },
    /// The user on this side confirmed that the codes match. Nothing is trusted
    /// or offered before both sides have said so.
    SasConfirmed,
    /// Announces an offer. Its file list follows in one or more `OfferFiles`,
    /// so that large folders fit the frame limit.
    Offer {
        transfer_id: Uuid,
        file_count: u32,
        total_bytes: u64,
    },
    OfferFiles {
        files: Vec<FileMeta>,
    },
    Accept {
        /// Pairs of `(file_id, resume_byte_offset)`. Files not listed start at 0.
        offsets: Vec<(u32, u64)>,
        /// Files the receiver already has from an earlier attempt.
        done: Vec<u32>,
    },
    Reject {
        reason: RejectReason,
    },
    FileDone {
        file_id: u32,
        #[serde(with = "serde_bytes")]
        blake3: [u8; 32],
    },
    /// The sender has sent every file.
    Complete,
    /// The receiver has verified and saved every file. Only now did the
    /// transfer succeed.
    Received,
    Cancel {
        reason: CancelReason,
    },
    /// SPAKE2 PAKE handshake message (for 6-digit PIN pairing).
    PakeInit {
        #[serde(with = "serde_bytes")]
        msg: Vec<u8>,
    },
    /// Key confirmation MAC binding SPAKE2 shared key to the TLS session exporter.
    PakeConfirm {
        #[serde(with = "serde_bytes")]
        mac: [u8; 32],
    },
    /// Mutual confirmation that PIN pairing succeeded and peer is now trusted.
    PakeOk,
}

/// Header at the start of each unidirectional QUIC data stream.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct DataStreamHeader {
    pub file_id: u32,
    pub offset: u64,
}
