//! Wire protocol types, CBOR framing codec, commit-reveal SAS, and filename
//! sanitization for Near Share. Pure Rust with no I/O dependencies.

pub mod codec;
pub mod messages;
pub mod sanitize;
pub mod sas;

pub use codec::{
    CodecError, decode_control_frame, decode_control_payload, decode_data_header, encode_control,
    encode_data_header, validate_frame_len,
};
pub use messages::{
    ALPN, CancelReason, Control, DATA_STREAM_HEADER_LEN, DataStreamHeader, DeviceInfo, FileMeta,
    MAX_CONTROL_FRAME, PROTOCOL_VERSION, RejectReason,
};
pub use sanitize::sanitize_filename;
pub use sas::{TLS_SAS_EXPORTER_LABEL, commit, format_sas_code, sas_code, verify_commit};
