use crate::messages::{Control, DATA_STREAM_HEADER_LEN, DataStreamHeader, MAX_CONTROL_FRAME};
use thiserror::Error;

/// Errors produced during wire framing and CBOR encoding/decoding.
#[derive(Debug, Error)]
pub enum CodecError {
    #[error("control frame length {0} exceeds maximum {MAX_CONTROL_FRAME}")]
    FrameTooLarge(u32),

    #[error("control frame payload is empty")]
    EmptyFrame,

    #[error("incomplete frame: expected {expected} bytes, got {actual}")]
    IncompleteFrame { expected: usize, actual: usize },

    #[error("CBOR serialization failed: {0}")]
    Encode(String),

    #[error("CBOR deserialization failed: {0}")]
    Decode(String),
}

/// Encode a `Control` message into a length-prefixed frame (`u32 BE || CBOR`).
pub fn encode_control(msg: &Control) -> Result<Vec<u8>, CodecError> {
    let mut payload = Vec::new();
    ciborium::into_writer(msg, &mut payload).map_err(|e| CodecError::Encode(e.to_string()))?;

    let len = u32::try_from(payload.len()).map_err(|_| CodecError::FrameTooLarge(u32::MAX))?;
    if len == 0 {
        return Err(CodecError::EmptyFrame);
    }
    if len > MAX_CONTROL_FRAME {
        return Err(CodecError::FrameTooLarge(len));
    }

    let mut frame = Vec::with_capacity(4 + payload.len());
    frame.extend_from_slice(&len.to_be_bytes());
    frame.extend_from_slice(&payload);
    Ok(frame)
}

/// Decode a length-prefixed control frame (`u32 BE || CBOR`).
pub fn decode_control_frame(buf: &[u8]) -> Result<(Control, usize), CodecError> {
    if buf.len() < 4 {
        return Err(CodecError::IncompleteFrame {
            expected: 4,
            actual: buf.len(),
        });
    }
    let len = u32::from_be_bytes([buf[0], buf[1], buf[2], buf[3]]);
    validate_frame_len(len)?;

    let total = 4 + len as usize;
    if buf.len() < total {
        return Err(CodecError::IncompleteFrame {
            expected: total,
            actual: buf.len(),
        });
    }
    let msg = decode_control_payload(&buf[4..total])?;
    Ok((msg, total))
}

/// Validate a 4-byte length prefix before allocating a receive buffer.
pub fn validate_frame_len(len: u32) -> Result<usize, CodecError> {
    if len == 0 {
        return Err(CodecError::EmptyFrame);
    }
    if len > MAX_CONTROL_FRAME {
        return Err(CodecError::FrameTooLarge(len));
    }
    Ok(len as usize)
}

/// Decode a raw CBOR control payload (without the 4-byte length prefix).
pub fn decode_control_payload(payload: &[u8]) -> Result<Control, CodecError> {
    if payload.is_empty() {
        return Err(CodecError::EmptyFrame);
    }
    if payload.len() > MAX_CONTROL_FRAME as usize {
        return Err(CodecError::FrameTooLarge(
            u32::try_from(payload.len()).unwrap_or(u32::MAX),
        ));
    }
    ciborium::from_reader(payload).map_err(|e| CodecError::Decode(e.to_string()))
}

/// Encode a 12-byte data uni-stream header (`file_id: u32 BE || offset: u64 BE`).
pub fn encode_data_header(header: DataStreamHeader) -> [u8; DATA_STREAM_HEADER_LEN] {
    let mut out = [0u8; DATA_STREAM_HEADER_LEN];
    out[..4].copy_from_slice(&header.file_id.to_be_bytes());
    out[4..12].copy_from_slice(&header.offset.to_be_bytes());
    out
}

/// Decode a 12-byte data uni-stream header.
pub fn decode_data_header(bytes: &[u8; DATA_STREAM_HEADER_LEN]) -> DataStreamHeader {
    let file_id = u32::from_be_bytes([bytes[0], bytes[1], bytes[2], bytes[3]]);
    let offset = u64::from_be_bytes([
        bytes[4], bytes[5], bytes[6], bytes[7], bytes[8], bytes[9], bytes[10], bytes[11],
    ]);
    DataStreamHeader { file_id, offset }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::messages::{CancelReason, DeviceInfo, FileMeta, RejectReason};
    use proptest::prelude::*;
    use uuid::Uuid;

    fn arb_device_info() -> impl Strategy<Value = DeviceInfo> {
        ("[a-z0-9]{1,32}", ".{0,64}", ".{0,64}").prop_map(|(id, name, model)| DeviceInfo {
            id,
            name,
            model,
        })
    }

    fn arb_file_meta() -> impl Strategy<Value = FileMeta> {
        (
            any::<u32>(),
            ".{1,64}",
            any::<u64>(),
            prop::option::of("[a-z]+/[a-z0-9.+-]+"),
            prop::option::of("[a-z0-9_/.-]{1,64}"),
        )
            .prop_map(|(id, name, size, mime, rel_path)| FileMeta {
                id,
                name,
                size,
                mime,
                rel_path,
            })
    }

    fn arb_control() -> impl Strategy<Value = Control> {
        prop_oneof![
            (any::<u16>(), arb_device_info(), any::<Option<bool>>()).prop_map(
                |(proto, device, trusts_peer)| Control::Hello {
                    proto,
                    device,
                    trusts_peer,
                }
            ),
            any::<[u8; 32]>().prop_map(|hash| Control::SasCommit { hash }),
            any::<[u8; 32]>().prop_map(|nonce| Control::SasNonce { nonce }),
            any::<[u8; 32]>().prop_map(|nonce| Control::SasReveal { nonce }),
            Just(Control::SasConfirmed),
            (any::<[u8; 16]>(), any::<u32>(), any::<u64>()).prop_map(
                |(u, file_count, total_bytes)| Control::Offer {
                    transfer_id: Uuid::from_bytes(u),
                    file_count,
                    total_bytes,
                }
            ),
            prop::collection::vec(arb_file_meta(), 0..8)
                .prop_map(|files| Control::OfferFiles { files }),
            (
                prop::collection::vec((any::<u32>(), any::<u64>()), 0..8),
                prop::collection::vec(any::<u32>(), 0..8)
            )
                .prop_map(|(offsets, done)| Control::Accept { offsets, done }),
            prop_oneof![
                Just(RejectReason::Declined),
                Just(RejectReason::InsufficientStorage),
                Just(RejectReason::Busy),
                Just(RejectReason::Unsupported),
            ]
            .prop_map(|reason| Control::Reject { reason }),
            (any::<u32>(), any::<[u8; 32]>())
                .prop_map(|(file_id, blake3)| Control::FileDone { file_id, blake3 }),
            Just(Control::Complete),
            Just(Control::Received),
            prop_oneof![
                Just(CancelReason::UserCancelled),
                Just(CancelReason::IoError),
                Just(CancelReason::HashMismatch),
                Just(CancelReason::ProtocolError),
                Just(CancelReason::SasMismatch),
                Just(CancelReason::Busy),
            ]
            .prop_map(|reason| Control::Cancel { reason }),
        ]
    }

    proptest! {
        #[test]
        fn control_round_trip(msg in arb_control()) {
            let encoded = encode_control(&msg).unwrap();
            let (decoded, consumed) = decode_control_frame(&encoded).unwrap();
            prop_assert_eq!(consumed, encoded.len());
            prop_assert_eq!(decoded, msg);
        }

        #[test]
        fn data_header_round_trip(file_id in any::<u32>(), offset in any::<u64>()) {
            let hdr = DataStreamHeader { file_id, offset };
            let bytes = encode_data_header(hdr);
            prop_assert_eq!(decode_data_header(&bytes), hdr);
        }
    }

    #[test]
    fn rejects_oversized_frame_header() {
        let len = (MAX_CONTROL_FRAME + 1).to_be_bytes();
        let err = decode_control_frame(&len).unwrap_err();
        assert!(matches!(err, CodecError::FrameTooLarge(n) if n == MAX_CONTROL_FRAME + 1));
    }

    #[test]
    fn rejects_empty_frame() {
        let err = decode_control_frame(&0u32.to_be_bytes()).unwrap_err();
        assert!(matches!(err, CodecError::EmptyFrame));
    }

    #[test]
    fn hello_works_with_versions_that_do_not_mention_trust() {
        #[derive(serde::Serialize, serde::Deserialize)]
        #[serde(tag = "t", rename_all = "snake_case")]
        enum OldControl {
            Hello { proto: u16, device: DeviceInfo },
        }
        let device = DeviceInfo {
            id: "id".into(),
            name: "Redmi".into(),
            model: "android".into(),
        };

        let mut old = Vec::new();
        ciborium::into_writer(
            &OldControl::Hello {
                proto: 1,
                device: device.clone(),
            },
            &mut old,
        )
        .unwrap();
        let new = Control::Hello {
            proto: 1,
            device: device.clone(),
            trusts_peer: None,
        };
        assert_eq!(decode_control_payload(&old).unwrap(), new);

        let frame = encode_control(&Control::Hello {
            proto: 1,
            device: device.clone(),
            trusts_peer: Some(false),
        })
        .unwrap();
        let OldControl::Hello { device: read, .. } = ciborium::from_reader(&frame[4..]).unwrap();
        assert_eq!(read, device);
    }

    #[test]
    fn rejects_truncated_frame() {
        let msg = Control::Complete;
        let encoded = encode_control(&msg).unwrap();
        let err = decode_control_frame(&encoded[..encoded.len() - 1]).unwrap_err();
        assert!(matches!(err, CodecError::IncompleteFrame { .. }));
    }
}
