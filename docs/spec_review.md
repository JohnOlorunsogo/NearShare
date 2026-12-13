# Spec Review: Proximity-Based File Sharing (Flutter + Rust)

Review of [Technical Architecture & Specification_ Proximity-Based File Sharing Application.md](file:///Users/johnolorunsogo/Projects/near_share/Technical%20Architecture%20&%20Specification_%20Proximity-Based%20File%20Sharing%20Application.md).

## Verdict

**The idea holds up and can be built, but only in phases.** The core (a Rust engine handling QUIC transport, crypto, transfer, resume and history) is very buildable. Similar products already ship: Google Quick Share, LocalSend (Flutter), and iroh (Rust, QUIC + BLAKE3). The weak part is the radio layer. Wi-Fi Direct, SoftAP, AWDL, BLE and NFC each work very differently on each OS, and in places the spec assumes they all behave the same. Some flows in the spec cannot work as written on iOS.

| Area | Buildable? | Notes |
|---|---|---|
| Rust core: QUIC, crypto, BLAKE3, resume, history | ✅ High | `quinn`, `rustls`, `blake3`, `rusqlite` are mature |
| Discovery on a shared LAN (mDNS) | ✅ High | `mdns-sd` in Rust; iOS needs native Bonjour (see below) |
| QR code + 6-digit PIN pairing (SPAKE2) | ✅ High | Pure Rust (`spake2`, `qrcode`); camera scanning stays in Flutter |
| Android hotspot fallback (LocalOnlyHotspot) | 🟡 Medium | Android only creates it; iOS/desktop can join |
| Wi-Fi Direct | 🟡 Android ↔ Android only (in practice) | Windows has an API; on Linux it's fragile; iOS has none |
| AWDL | 🟡 Apple ↔ Apple only | Only through `Network.framework` with peer-to-peer enabled |
| BLE discovery | 🟡 Medium/Low | iOS can't advertise custom payloads; it can't be seen in background by non-iOS devices |
| NFC tap | 🔴 Low value | Android HCE ↔ reader only; iOS can only read. Defer |
| 80–120 MB/s throughput | 🟡 Optimistic | Expect 20–60 MB/s on phones; desktops can go higher |

## Things the spec gets right
- **Two-plane split** (discovery separate from transport). This is the correct design and keeps the transport independent of how peers find each other.
- **Not using NFC for data.** The reasoning is correct (Beam was removed; iOS can only read).
- **A shared Rust core** with QUIC (`quinn`), BLAKE3, X25519/Ed25519 and Zeroize.
- **Keys delivered out of band** (QR/NFC) and SPAKE2 for PIN mode. These are well-known, sound constructions.

## Issues and corrections

### 1. Stack mismatch: the spec uses native UIs + UniFFI, but you want Flutter
The spec puts Compose, SwiftUI and WinUI shells on top of UniFFI. With Flutter, use **`flutter_rust_bridge` v2 (2.13)**. It supports async Rust and Rust→Dart `Stream`s, and builds for all 5 platforms through Cargokit. Kotlin and Swift are still needed for radio and OS APIs that Rust can't reach (hotspot, Bonjour on iOS, BLE peripheral, NFC, Android `content://` file descriptors). These are thin platform channels, not separate UIs.

### 2. Double encryption: a custom AEAD layered on top of QUIC/TLS
The wire format adds a ChaCha20-Poly1305 tag, nonces and a separate HKDF key schedule to every frame, yet QUIC already runs TLS 1.3. That means double encryption, and it is hand-made crypto, which is a common source of security bugs.
**Fix:** let QUIC/TLS 1.3 handle all encryption. Authenticate peers by **pinning their Ed25519 identity key** (from the self-signed cert) to the key received out of band (QR/mDNS TXT/PIN). Drop the per-frame AEAD tag, the magic bytes and the stream IDs, since QUIC streams already provide multiplexing.

### 3. The SAS check as specified can be beaten by a MitM ⚠️
A 4-digit SAS taken straight from the key schedule (or from a TLS exporter) can be brute-forced by an active attacker. The attacker completes the session with B first, then tries handshake values against A (~10⁴ tries, done offline) until both SAS codes match. The spec mentions a `Commit_Hash` but never defines it.
**Fix:** use a commit-then-reveal nonce exchange inside the TLS channel, the same idea as Bluetooth SSP numeric comparison:
`A→B: H(nA)`, `B→A: nB`, `A→B: nA`, `SAS = BLAKE3(tls_exporter ‖ nA ‖ nB) mod 10⁶`. The attacker then gets one guess (1-in-10⁶ chance) instead of unlimited offline tries. Use **6 digits**.

### 4. BLE details are wrong
- `0xFEF4` is a 16-bit UUID assigned by the Bluetooth SIG (to Google). `0x2A01` is the standard *Appearance* characteristic. Use **custom 128-bit UUIDs** instead.
- **iOS peripherals can only advertise a local name and service UUIDs.** No service data or manufacturer data is allowed, so the "ephemeral token in the advertisement" can't be done on iOS. In the background, iOS moves the UUIDs to an Apple-only "overflow area" that **Android, Windows and Linux cannot see**. The token has to come from a GATT read, and iOS can only be discovered over BLE while the app is in the foreground.
- A fixed −60 dBm RSSI cutoff varies a lot between devices. Make it adaptive or configurable.

### 5. The "no shared network" tiers are very uneven across OSes
| Creates link → / Joins ↓ | Android | iOS | macOS | Windows | Linux |
|---|---|---|---|---|---|
| **Android LocalOnlyHotspot** | ✅ | ✅ `NEHotspotConfiguration` (user prompt) | ✅ | ✅ | ✅ (NetworkManager) |
| **Wi-Fi Direct** | ✅ | ❌ | ❌ | 🟡 WinRT | 🟡 wpa_supplicant, fragile |
| **AWDL** | ❌ | ✅ | ✅ | ❌ | ❌ |
| **iOS/macOS create SoftAP** | — | ❌ no API | ❌ no public API | — | — |

So for Android ↔ iOS with no router, the only automatic path is *Android creates a hotspot and iOS joins it*. iPhone ↔ Windows with no router has **no automatic path**. The user has to turn on their personal hotspot manually, after which it is just a normal LAN case. The plan treats a manual hotspot as the universal fallback and adds automatic tiers later.
Also, LocalOnlyHotspot picks its own SSID and password; you can't set the ones the spec lists. That's fine, because we send whatever it generates through the QR code.

### 6. iOS local network restrictions
Rust's `mdns-sd` uses raw multicast sockets. On iOS that needs the **restricted entitlement `com.apple.developer.networking.multicast`**, which Apple grants on request. Without it, iOS discovery has to use `NWBrowser`/`NWListener` (Bonjour) through a small Swift bridge. In both cases the app also needs `NSLocalNetworkUsageDescription` and `NSBonjourServices`. Android needs a `WifiManager.MulticastLock` to receive mDNS.

### 7. Background behaviour is unrealistic on iOS
"Wakes via OS background URL sessions" won't work: `URLSession` background transfers only work over HTTP to servers, not P2P sockets. iOS suspends the app about 30 s after it goes to the background (`beginBackgroundTask`). The realistic design is to **resume transfers when the app comes back to the foreground**, which the resume feature already supports. Android can use a foreground service.

### 8. Redundant or overbuilt transport features
- **Adaptive chunk sizing based on RTT** and **`CHUNK_ACK`** duplicate QUIC's own congestion control and reliability. Drop them. Each file goes on its own QUIC uni-stream as raw bytes; resume uses saved checkpoints.
- **Per-chunk BLAKE3 tree verification** is Bao verified streaming (`bao-tree` crate). TLS already stops tampering in transit. MVP: hash the whole file with BLAKE3 while streaming and send the hash in `FILE_DONE`, which avoids the latency of hashing everything before sending; on resume, rehash the partial file. Add Bao later.
- **Root hash in `FILE_OFFER`** forces the sender to read every file once before sending. That is slow for large files on phones, so send the hash at the end instead.

### 9. Missing from the spec
- **Long-term device identity and trusted devices.** With only ephemeral keys, users have to verify every single transfer. Add a per-device Ed25519 identity (seed kept in Keychain/Keystore), pin trusted devices locally, and skip SAS for known peers. This is a big part of the offline-first UX.
- **Mobile file access.** Rust can't open Android `content://` URIs or iOS security-scoped URLs. Bridge them by passing a file descriptor (`openFileDescriptor().detachFd()` → `File::from_raw_fd`) so streaming stays in Rust with no copying.
- **Share-sheet integration** (Android intents, iOS Share Extension) and where received files are saved (MediaStore Downloads; iOS Files app).
- **Networks with client isolation** (guest/hotel/enterprise Wi-Fi) block LAN traffic between devices completely. The UI should detect this and suggest the hotspot fallback.
- **Name collision:** Microsoft already used the name "Near Share" (Windows Nearby Sharing). Fine as a working name, but don't ship with it.
