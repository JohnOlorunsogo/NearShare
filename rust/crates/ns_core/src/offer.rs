//! Sending and checking the list of offered files.

use crate::error::{EngineError, Result};
use crate::transport::{recv_control, send_control};
use ns_proto::{Control, FileMeta};
use std::collections::HashSet;
use std::time::Duration;
use uuid::Uuid;

/// Most files one offer may list.
pub const MAX_OFFER_FILES: usize = 100_000;
/// Most memory the file list of one offer may take.
const MAX_OFFER_LIST_BYTES: usize = 64 * 1024 * 1024;
/// File list data put in one frame, well below the frame limit.
const OFFER_FRAME_BYTES: usize = 512 * 1024;
/// Time allowed for each part of the file list.
const OFFER_FRAME_TIMEOUT: Duration = Duration::from_secs(30);

/// Upper bound for the encoded size of one entry.
fn encoded_len(meta: &FileMeta) -> usize {
    let texts = [Some(&meta.name), meta.mime.as_ref(), meta.rel_path.as_ref()];
    64 + texts.into_iter().flatten().map(String::len).sum::<usize>()
}

/// Check that a file list is acceptable and return its total size.
pub fn validate_offer(files: &[FileMeta]) -> Result<u64> {
    let invalid = |why: &str| Err(EngineError::Protocol(format!("invalid offer: {why}")));
    if files.is_empty() {
        return invalid("no files to send");
    }
    if files.len() > MAX_OFFER_FILES {
        return invalid(&format!("too many files, the limit is {MAX_OFFER_FILES}"));
    }
    if files.iter().map(encoded_len).sum::<usize>() > MAX_OFFER_LIST_BYTES {
        return invalid("file list too long");
    }
    let mut ids = HashSet::with_capacity(files.len());
    if !files.iter().all(|f| ids.insert(f.id)) {
        return invalid("repeated file ID");
    }
    let total = files
        .iter()
        .try_fold(0u64, |sum, f| sum.checked_add(f.size));
    match total {
        // SQLite stores sizes as signed integers.
        Some(total) if i64::try_from(total).is_ok() => Ok(total),
        _ => invalid("impossible total size"),
    }
}

/// Send an offer and its file list.
pub async fn send_offer(
    send: &mut quinn::SendStream,
    transfer_id: Uuid,
    files: &[FileMeta],
) -> Result<()> {
    let total_bytes = validate_offer(files)?;
    let offer = Control::Offer {
        transfer_id,
        file_count: files.len() as u32,
        total_bytes,
    };
    send_control(send, &offer).await?;

    let mut frame = Vec::new();
    let mut frame_bytes = 0;
    for meta in files {
        let len = encoded_len(meta);
        if !frame.is_empty() && frame_bytes + len > OFFER_FRAME_BYTES {
            let files = std::mem::take(&mut frame);
            send_control(send, &Control::OfferFiles { files }).await?;
            frame_bytes = 0;
        }
        frame_bytes += len;
        frame.push(meta.clone());
    }
    send_control(send, &Control::OfferFiles { files: frame }).await
}

/// Read the file list that follows an `Offer`, and check it against what the
/// offer announced.
pub async fn recv_offer_files(
    recv: &mut quinn::RecvStream,
    file_count: u32,
    total_bytes: u64,
) -> Result<Vec<FileMeta>> {
    let count = file_count as usize;
    if count == 0 || count > MAX_OFFER_FILES {
        return Err(EngineError::Protocol(format!(
            "invalid offer: {count} files"
        )));
    }
    let mut files: Vec<FileMeta> = Vec::new();
    let mut list_bytes = 0;
    while files.len() < count {
        let msg = tokio::time::timeout(OFFER_FRAME_TIMEOUT, recv_control(recv))
            .await
            .map_err(|_| EngineError::Transport("file list timed out".into()))??;
        let more = match msg {
            Control::OfferFiles { files } if !files.is_empty() => files,
            Control::Cancel { reason } => return Err(EngineError::from_peer(reason)),
            other => {
                return Err(EngineError::Protocol(format!(
                    "expected OfferFiles, got {other:?}"
                )));
            }
        };
        list_bytes += more.iter().map(encoded_len).sum::<usize>();
        if list_bytes > MAX_OFFER_LIST_BYTES {
            return Err(EngineError::Protocol("file list too long".into()));
        }
        files.extend(more);
    }
    if files.len() != count || validate_offer(&files)? != total_bytes {
        return Err(EngineError::Protocol(
            "file list does not match the offer".into(),
        ));
    }
    Ok(files)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn file(id: u32, size: u64) -> FileMeta {
        FileMeta {
            id,
            name: "a".into(),
            size,
            mime: None,
            rel_path: None,
        }
    }

    #[test]
    fn offers_are_checked() {
        assert_eq!(validate_offer(&[file(0, 1), file(1, 2)]).unwrap(), 3);
        assert!(validate_offer(&[]).is_err());
        assert!(validate_offer(&[file(0, 1), file(0, 1)]).is_err());
        assert!(validate_offer(&[file(0, u64::MAX), file(1, 2)]).is_err());
        assert!(validate_offer(&[file(0, i64::MAX as u64), file(1, 1)]).is_err());
        let many: Vec<_> = (0..=MAX_OFFER_FILES as u32).map(|i| file(i, 0)).collect();
        assert!(validate_offer(&many).is_err());
        assert!(validate_offer(&many[1..]).is_ok());
    }
}
