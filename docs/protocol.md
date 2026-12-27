# Near Share Wire Protocol v2

## Transport & Security
- **Transport:** QUIC over UDP (`quinn`), ALPN `nearshare/2`. Versions do not mix: a v1 device cannot connect.
- **Encryption & Authentication:** Mutual TLS 1.3 (`rustls`) with self-signed Ed25519 X.509 certificates generated from each device's persistent 32-byte Ed25519 seed.
- **Peer Authorization:**
  - `DeviceId` = base32(first 16 bytes of `BLAKE3(ed25519_pubkey)`).
  - If both sides trust each other's Ed25519 public key, transfer proceeds without SAS. If either side's `hello` says it does not trust the other, SAS runs.
  - Otherwise, if it matches the discovery fingerprint (or is newly discovered), both peers execute the commit-reveal 6-digit SAS verification before accepting files.
  - Any key mismatch against a known/advertised fingerprint aborts immediately.

## Control Channel (QUIC Bi-Stream 0)
Messages are CBOR-encoded (`ciborium`) and length-prefixed:
`[u32 big-endian length (max 1 MiB)] || [CBOR payload]`

Message types:
- `hello` — `{ proto: 2, device: DeviceInfo, trusts_peer?: bool }`. `trusts_peer` says whether the speaker already trusts the other side.
- `sas_commit` — `{ hash: [u8; 32] }` (`BLAKE3(nA)` from initiator)
- `sas_nonce` — `{ nonce: [u8; 32] }` (`nB` from responder)
- `sas_reveal` — `{ nonce: [u8; 32] }` (`nA` from initiator)
- `sas_confirmed` — this side's user confirmed the codes
- `offer` — `{ transfer_id: Uuid, file_count: u32, total_bytes: u64 }`
- `offer_files` — `{ files: [FileMeta] }`, repeated until `file_count` files were listed. At most 100,000 files and 64 MiB of file list; IDs are unique and sizes add up to `total_bytes`.
- `accept` — `{ offsets: [(file_id, byte_offset)], done: [file_id] }`. Files missing from `offsets` start at 0; those in `done` are not sent again.
- `reject` — `{ reason: declined | insufficient_storage | busy | unsupported }`
- `file_done` — `{ file_id: u32, blake3: [u8; 32] }`
- `complete` — the sender has sent every file
- `received` — the receiver has verified and saved every file. The sender reports success only after this.
- `cancel` — `{ reason: user_cancelled | io_error | hash_mismatch | protocol_error | sas_mismatch | busy }`. Only `user_cancelled` discards partial files.

### Commit-Reveal SAS
Using 32 bytes from TLS `export_keying_material(label = b"nearshare-sas", context = b"")`:
1. Initiator generates random 32-byte `nA`, sends `SasCommit { hash: BLAKE3(nA) }`.
2. Responder generates random 32-byte `nB`, sends `SasNonce { nonce: nB }`.
3. Initiator sends `SasReveal { nonce: nA }`.
4. Responder verifies `BLAKE3(nA) == commit_hash`.
5. Both compute:
   `h = BLAKE3::derive_key("nearshare sas v1", exporter || nA || nB)`
   `sas_code = u32::from_be_bytes(h[0..4]) % 1_000_000` (formatted as `000 000`).
6. Each side sends `SasConfirmed` once its user confirms, or `Cancel { sas_mismatch }`. Neither trusts the other, and nothing is offered, before both have confirmed.

## Data Channels (QUIC Uni-Streams)
One unidirectional QUIC stream per file:
- Header: `[file_id: u32 BE] || [offset: u64 BE]` (12 bytes)
- Body: raw file bytes starting from `offset` until stream FIN. The body must end exactly at the offered size; a longer, shorter or repeated stream fails the transfer.
- Sender hashes the full file with BLAKE3 while streaming and sends `FileDone { file_id, blake3 }` on the control stream.
- Receiver writes to `<sanitized_name>.nspart`, checkpoints every 8 MiB to SQLite, verifies the full-file BLAKE3 hash upon `FileDone`, and then renames it to a name that is free at that moment.

## Limits for unverified devices
- 10 seconds for the handshake and `hello`, 30 seconds for each message that needs no user, 2 minutes to confirm codes
- 32 unverified connections in total and 4 per IP address
- 1 waiting code prompt per device and 3 in total; 3 waiting offers per device

## Discovery (LAN mDNS)
- Service type: `_nearshare._udp.local.`
- TXT records:
  - `id`: DeviceId (base32)
  - `fp`: hex-encoded 32-byte Ed25519 public key (or 16-byte BLAKE3 fingerprint; we include full 32-byte hex pubkey so peers can pin directly)
  - `name`: user-facing device name
  - `model`: device model / OS
  - `v`: `1`

### Mutual discovery
Multicast may get through in one direction only, so discovery does not rely on it alone:
- A device that discovers a peer (mDNS, QR, BLE, NFC) or changes its own name connects to the peer, swaps `hello`, and closes. This is a greeting.
- On any valid `hello`, the receiver lists the sender as nearby, untrusted unless already trusted, using the TLS-proven key and the connection's source address.
- Peers not heard from for 30 seconds are greeted again. A peer that mDNS does not report is dropped after 3 unanswered greetings. When mDNS reports a peer lost, it is dropped only if it does not answer a greeting.
