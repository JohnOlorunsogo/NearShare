# Near Share

An offline-first, cross-platform peer-to-peer file-sharing application built with **Flutter** (UI) and **Rust** (protocol, cryptography, discovery, QUIC transport, transfer engine, resume, and local history).

## Target Platforms
- Android, iOS, macOS, Windows, Linux

## Architecture
- `rust/crates/ns_proto` — Pure protocol types, CBOR control framing, commit-reveal SAS, and filename sanitization (no I/O).
- `rust/crates/ns_core` — Core Rust engine: Ed25519 identity, mTLS certificate pinning over QUIC (`quinn` + `rustls`), mDNS + external peer discovery, parallel streaming transfer engine with BLAKE3 verification and byte-offset resume, and SQLite (`rusqlite`) local history/device trust store.
- `rust/crates/ns_cli` — Headless CLI peer for testing and debugging without a second GUI.
- `app/` — Flutter application (Riverpod + `go_router` + `flutter_rust_bridge` v2) with thin native platform shims (Android `MulticastLock`, iOS `NWBrowser`/`NWListener`).

## Documentation
- [Original Specification](docs/spec.md)
- [Specification Review](docs/spec_review.md)
- [Wire Protocol v1](docs/protocol.md)

## Quick Test
```bash
./scripts/test_all.sh
```
