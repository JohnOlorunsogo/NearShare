//! Wire protocol types, CBOR framing codec, commit-reveal SAS, and filename
//! sanitization for Near Share. Pure Rust with no I/O dependencies.

pub mod codec;
pub mod messages;
pub mod pairing;
pub mod proximity;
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
pub use pairing::{
    HotspotCredentials, MAX_PAIRING_URI_LEN, PAIRING_URI_PREFIX, PairingError, PairingPayload,
    QrMatrix, decode_pairing_uri, encode_pairing_uri, encode_wifi_qr, format_pin, normalize_pin,
    pake_confirm_mac, render_qr_matrix,
};
pub use proximity::{
    BLE_ACTIVE_SCAN_TIMEOUT_SECS, BLE_BOOTSTRAP_CHAR_UUID, BLE_SERVICE_UUID, ChunkManifest,
    DEFAULT_RSSI_THRESHOLD_DBM, MAX_BOOTSTRAP_CBOR_LEN, NFC_HCE_AID_HEX, NFC_MIME_TYPE,
    RssiProximityFilter, VERIFIED_CHUNK_SIZE, decode_bootstrap_cbor, encode_bootstrap_cbor,
};
pub use sanitize::{sanitize_filename, sanitize_relative_path};
pub use sas::{TLS_SAS_EXPORTER_LABEL, commit, format_sas_code, sas_code, verify_commit};
