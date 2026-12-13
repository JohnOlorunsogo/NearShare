# **Technical Architecture & Specification: Proximity-Based File Sharing Application**

# **1\. Executive Summary & Architectural Philosophy**

This document defines the production engineering specification for a zero-configuration, cross-platform (Android, iOS, macOS, Windows, Linux), local-first proximity file-sharing system. The engine operates entirely peer-to-peer across ad-hoc, untrusted, or non-existent network topologies without reliance on intermediary cloud servers, external signaling infrastructure, or account registries.

## **Core Architectural Principle: Two-Plane Separation**

The foundational primitive of this architecture is the absolute segregation between discovery/bootstrapping and payload transport:

* **Plane 1: Discovery & Handshake Plane (Out-of-Band Pairing):** An ultra-low-bandwidth, connectionless or low-overhead channel utilized strictly to broadcast identity commitments, advertise ephemeral cryptographic parameters, and negotiate connection capabilities.  
* **Plane 2: High-Bandwidth Data Transport Plane:** A dedicated high-throughput, encrypted local peer-to-peer transport pipeline instantiated dynamically following out-of-band parameter verification.

```
+-----------------------------------------------------------------------------------+

|               Plane 1: Out-of-Band Discovery & Handshake Plane                    |
|---|
|                                                                                   |
|  [Ephemeral X25519 PubKey] + [Transport Capabilities] + [Session Nonce / Tokens]  |
+------------------------------------------+----------------------------------------+
                                           | Authenticated Endpoint Handoff
                                           v
+-----------------------------------------------------------------------------------+
|                   Plane 2: High-Bandwidth Data Transport Plane                     |
|                                                                                   |
|   Tier 1: Shared LAN Direct Socket (QUIC / TLS 1.3 TCP over mDNS-resolved IP)     |
|   Tier 2: Peer-to-Peer Wi-Fi Link (Wi-Fi Direct P2P Group / Apple AWDL)           |
|   Tier 3: Local Hotspot Fallback (Ephemeral SoftAP WPA2/WPA3 Hotspot)             |
|                                                                                   |
|   [Frame Multiplexer] -> [Adaptive Chunker] -> [BLAKE3 Tree] -> [ChaCha20-Poly]  |
+-----------------------------------------------------------------------------------+
```

## **Justification for Rejecting Pure NFC Transport**

While Near Field Communication (NFC) offers superior ergonomics for physical intent signaling ("tap-to-share"), it is structurally incapable of serving as a data transport mechanism for generic file distribution:

* **Severe Throughput Ceilings:** NFC forum standards define physical bit rates of 106 kbps, 212 kbps, and 424 kbps. In real-world operation with APDU protocol encapsulation overhead, achievable throughput caps at approximately 30–40 KB/s. Transferring a standard 50 MB mobile camera video over pure NFC requires more than 22 minutes of continuous physical contact.  
* **Deprecation of Native P2P (Android Beam):** Google deprecated Android Beam in Android 10 and formally stripped the underlying NFC P2P initiator/target exchange mode (LLCP/SNEP) from the Android Open Source Project (AOSP) codebase in Android 14, rendering OS-level peer-to-peer NFC tap-to-transfer unviable on modern devices.  
* **Host Operating System Restrictions (iOS CoreNFC):** Apple CoreNFC does not permit arbitrary Host Card Emulation (HCE) or generic peer-to-peer NFC exchanges between non-entitled third-party apps. iOS acts exclusively as a Reader/Writer for NDEF tags or requires Apple-approved card-emulation entitlements reserved for wallet/transit operations.  
* **Mechanical Alignment Sensitivity:** NFC requires continuous physical proximity within 1–4 cm. For transfers exceeding fractional seconds, any hand jitter, mechanical repositioning, or surface slippage abruptly severs the physical link layer without atomic transaction recovery.

Multi-modal discovery solves this friction by repurposing NFC as an instantaneous (sub-250ms) Out-of-Band Handshake bootstrap trigger that immediately hands off payload transfer to high-speed 802.11 physical links (yielding 40–100+ MB/s).

# **2\. System Architecture & Two-Plane Design**

## **Plane 1: Discovery & Handshake Plane (Out-of-Band Pairing)**

Plane 1 exchanges identity tokens, transient session public keys, and network routing descriptors. It operates across three interchangeable channels:

* **Primary Default: Bluetooth Low Energy (BLE) Advertisement & GATT Handshake:** Broadcasts a proprietary, service-specific 16-bit Service UUID alongside a rotating ephemeral token. Central devices scan for advertisements, read proximity metrics via Received Signal Strength Indication (RSSI), and establish an ephemeral BLE GATT connection to exchange structured network capabilities.  
* **Secondary / Station Mode: NFC NDEF Tag & Host Card Emulation (HCE):** Utilized for fixed desk tags, public print stations, or Android-to-Android physical tap interactions. A static or dynamic NDEF record supplies the pairing payload directly to the initiator's NFC reader interface.  
* **Universal Fallback: Dynamic QR Code & 6-Digit Short Numeric Code:** Employs an animated or high-density static QR code rendering a compact Base64/CBOR string. When optical scanning is unavailable, a 6-digit numeric PIN mediated via a Password-Authenticated Key Exchange (PAKE) allows manual bootstrapping across isolated subnets.

## **Plane 2: High-Bandwidth Data Transport Plane**

Plane 2 instantiates an encrypted, high-throughput socket negotiated via Plane 1 metadata, adhering to a strict fallback priority cascade:

* **Tier 1: Local Wi-Fi / LAN Direct Socket (TCP/QUIC):** If both devices share an identical Layer 2 broadcast domain or accessible routed subnet (verified via the exchange of active interface IP lists in Plane 1), the receiver establishes an inbound TLS 1.3 TCP or QUIC listener on a dynamic high-order ephemeral port. The sender connects directly to this socket.  
* **Tier 2: Wi-Fi Direct (P2P Group Owner Negotiation) & Apple AWDL:** When no shared local network infrastructure exists:  
  * *Android / Windows / Linux:* The devices negotiate an autonomous Wi-Fi Direct group using the Wi-Fi P2P framework. The designated Group Owner (GO) provisions a software-defined access point, while the Client station links to its programmatic SSID/PSK.  
  * *iOS / macOS:* Leverages native peer-to-peer Wi-Fi via `Network.framework` Bonjour browsing over Apple Wireless Direct Link (AWDL), operating without a shared external router.  
* **Tier 3: Local Hotspot / SoftAP Fallback:** When Wi-Fi Direct group negotiation fails or is blocked by system policy, the sender initializes an ephemeral local 802.11 access point (SoftAP) with a randomized WPA2/WPA3 Pre-Shared Key (PSK). The receiver connects programmatically using network credentials supplied during the Plane 1 discovery phase.

# **3\. Discovery & Pairing Mechanisms**

## **Discovery Modality Matrix**

| Dimension | BLE Proximity \+ GATT | NFC Tap-to-Pair (NDEF / HCE) | Dynamic QR Code / 6-Digit PIN |
| :---- | :---- | :---- | :---- |
| **Platform Matrix** | Android, iOS, macOS, Windows, Linux | Android (HCE \+ Reader), iOS (Reader Only) | Cross-Platform (All OS with Camera / Display) |
| **User Friction** | Zero-touch; tap-free auto-discovery | Ultra-low; physical tap required | Low-to-Medium; camera alignment or manual entry |
| **Physical Range** | 0.5 to 10 meters (RSSI-filtered) | 0 to 4 centimeters | Line-of-sight optical (\~1m) or keyboard range |
| **Setup Latency** | 400 ms – 1200 ms | 150 ms – 350 ms | 500 ms (QR scan) / 3–5 s (manual PIN) |
| **Radio / Hardware** | Bluetooth 4.2+ Controller | NFC Controller (ISO/IEC 14443 Type A/B) | Camera, Display, or Standard Keypad |
| **Primary Use Case** | Ad-hoc mobile & desktop discovery | Kiosks, desk tags, Android-to-Android pairing | Air-gapped networks, camera kiosks, fallback |

## **Sequence Flows**

### **Flow A: BLE Proximity \+ Auto-Discovery (Recommended Primary UX)**

```
Sender (Advertiser)                                           Receiver (Scanner)
   |                                                                  |
   |--- [BLE Adv: Service UUID 0xFEF4 | Ephemeral Token (12B)] ------>|  (Scanning: SCAN_MODE_LOW_LATENCY)
   |                                                                  |  Filter: RSSI >= -60 dBm
   |<-- [BLE Connect Request (GATT)] ---------------------------------|  (Proximity threshold met)
   |                                                                  |
   |<-- [GATT Read: Characteristics 0x2A01 (Capability Vector)] ------|
   |--- [GATT Response: Handshake Bootstrap Payload (CBOR)] --------->|  (Extracts IP, Port, X25519 PK)
   |                                                                  |
   | [Tear down BLE connection]                                       | [Tear down BLE connection]
   |                                                                  |
   |<=== [QUIC Handshake / TLS 1.3 over Shared LAN Socket] ===========>|  (High-bandwidth transport up)
```

1. Sender activates BLE advertising using an ephemeral random private Bluetooth MAC address. The packet payload contains a 16-bit proprietary Service UUID (`0xFEF4`) and an 8-byte rotating ephemeral token derived from the active session identifier.  
2. Receiver scans with `SCAN_MODE_LOW_LATENCY`. Advertisements are evaluated through a sliding-window RSSI filter. Packets below `-60 dBm` are suppressed to simulate a physical "huddle/proximity" boundary.  
3. Receiver establishes a standard GATT client connection to the Sender's GATT server.  
4. Receiver issues a read on custom Characteristic `0x0001` to fetch the complete Handshake Bootstrap Payload serialized in CBOR.  
5. The BLE connection is terminated immediately to release radio hardware resources. Both devices bind directly to the IP endpoints resolved in the bootstrap manifest.

### **Flow B: NFC Tap-to-Pair Flow**

```
Sender (NFC Reader / HCE)                                     Receiver / Station (Passive / HCE)
   |                                                                  |
   |>>> Physical Contact / Tap (Distance < 4 cm) <<<<<<<<<<<<<<<<<<<<|
   |                                                                  |
   |--- [ISO-DEP / SELECT APDU: AID: 0xF0, 0x01, 0x02, 0x03, 0x04] ->|  (Selects App HCE Service)
   |<-- [APDU Response: NDEF Record (application/vnd.app.pair)] ------|  (Or passive NDEF read)
   |                                                                  |
   | [Payload Decoded: X25519 PK, Local IP, Wi-Fi Direct Config]      |
   |                                                                  |
   |<=== [Direct Wi-Fi / QUIC Connection Established] ================>|  (Data plane opens sub-400ms)
```

1. Sender (configured as an NFC reader or initiator) is brought within 4 cm of the Receiver (configured as an Android HCE host or passive NDEF tag).  
2. The initiator issues an ISO-DEP (ISO 14443-4) `SELECT APPLICATION` command using the custom Application Identifier (`AID: 0xF0, 0x01, 0x02, 0x03, 0x04, 0x05`).  
3. Receiver returns an NDEF record with MIME type `application/vnd.app.pair`. The payload contains the compact binary-encoded Handshake Bootstrap Payload.  
4. Both devices terminate NFC polling. The initiator launches a high-throughput QUIC connection directly against the advertised Wi-Fi Direct or LAN IP endpoint.

### **Flow C: QR Code & Short Code Fallback**

```
Displaying Device (Receiver)                                  Capturing Device (Sender)
   |                                                                  |
   | [Renders Dynamic QR Code with Base64URL-encoded CBOR Bootstrap]  |
   |                                | Optical Capture (Camera)        |
   |                                |<--------------------------------|
   |                                                                  |
   |-- OR --                                                          |
   |                                                                  |
   | [Displays 6-Digit PIN: "849 201"]                                |
   |                                | Manual Numeric Input            |
   |                                |<--------------------------------|
   |                                                                  |
   |<==== [SPAKE2 PAKE Authentication Exchange over Unicast Socket] ==|  (Mutual auth via short PIN)
   |<==== [Encrypted Data Channel Ready] =============================>|
```

1. Optical Flow: Receiver displays a high-contrast QR code encoding the compact URI: `app://pair?v=1&sid=<UUID>&pk=<Base64URL>&ep=<Endpoints>`. Sender captures the QR code via camera, extracts cryptographic and network parameters, and initiates socket negotiation.  
2. Short Code (PAKE) Flow: When optical framing is impossible, Receiver displays an ephemeral 6-digit PIN. Sender inputs the PIN. Both devices execute a Symmetric Password-Authenticated Key Exchange (SPAKE2 or CPace) over a raw TCP/UDP broadcast channel, deriving a mutual session key without transmitting the cleartext PIN over the air.

# **4\. Handshake Payload & Wire Protocol Specification**

## **Pairing Bootstrap Payload Schema**

The bootstrap payload is structured as an explicit schema capable of being serialized into JSON or zero-copy CBOR:

```
{
  "version": 1,
  "session_id": "a5d8b72e-3f6c-48b0-a29d-4e92b31f00b1",
  "ephemeral_pubkey": "b64u_32ByteCurve25519PointRepresentationHere",
  "device_name": "Pixel-8-Pro-Local",
  "device_model": "Google Pixel 8 Pro",
  "transports": [
    {
      "type": "lan",
      "ipv4": "192.168.1.145",
      "ipv6": "fe80::1034:56ff:fe78:9abc",
      "port": 52188
    },
    {
      "type": "wifi_direct",
      "p2p_mac": "02:1A:11:F2:C3:D4",
      "listen_channel": 6,
      "port": 52188
    },
    {
      "type": "softap",
      "ssid": "DIRECT-xy-LocalShare",
      "psk": "w8k9#m2P$xL7",
      "ipv4_gateway": "192.168.49.1",
      "port": 52188
    }
  ],
  "capabilities": {
    "quic": true,
    "tls13_tcp": true,
    "max_chunk_size": 1048576,
    "compression": ["none", "zstd"]
  },
  "expires_at": 1711209660
}
```

## **Control & Data Framing Protocol (Wire Format)**

All socket-level communication (QUIC or TLS 1.3 TCP streams) is segmented into explicit binary frames.

```
 0                   1                   2                   3
 0 1 2 3 4 5 6 7 8 9 0 1 2 3 4 5 6 7 8 9 0 1 2 3 4 5 6 7 8 9 0 1
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|          Magic (0x50, 0x58)   |  Version (1)  | FrameType (1) |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|                          Stream ID                            |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|                        Payload Length                         |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|                                                               |
+                     Payload Data (Variable)                   +
|                                                               |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|                                                               |
+                   AEAD Authentication Tag                     +
|                          (16 Bytes)                           |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
```

### **Binary Frame Layout Field Specifications**

* `Magic`: 2 Bytes (`0x50, 0x58` ASCII "PX"). Fast verification of protocol framing alignment.  
* `Version`: 1 Byte. Identifies active wire schema iteration (`0x01`).  
* `FrameType`: 1 Byte. Enumerated control or transport identifier:  
  * `0x01`: `HELLO` — Mutual protocol handshake and feature flag negotiation.  
  * `0x02`: `FILE_OFFER` — Manifest array containing metadata, sizes, and root hashes.  
  * `0x03`: `FILE_ACCEPT` — Receiver approval containing accepted indices and resume offsets.  
  * `0x04`: `FILE_REJECT` — Receiver denial with structured rejection code.  
  * `0x05`: `DATA_CHUNK` — Raw file slice encapsulating offset and sequence metadata.  
  * `0x06`: `CHUNK_ACK` — Cumulative or selective block acknowledgement.  
  * `0x07`: `RESUME_REQUEST` — Client inquiry to resume partially transferred files.  
  * `0x08`: `TRANSFER_COMPLETE` — Explicit termination marker for batch transfers.  
  * `0xFF`: `ERROR` — Terminal protocol violation or unrecoverable disk error.  
* `StreamID`: 4 Bytes (Big-Endian uint32). Identifies target file or control multiplexing channel.  
* `PayloadLength`: 4 Bytes (Big-Endian uint32). Byte length of Payload Data (excluding 16-byte AEAD tag).  
* `Payload`: Variable length raw bytes (control struct or encrypted data chunk).  
* `AEAD Tag`: 16 Bytes. Poly1305 or AES-GCM MAC authenticating the frame header and payload.

## **Chunking & Streaming Engine**

* **Adaptive Chunk Sizing:** The transfer pipeline employs dynamic window sizing. Transfers initialize with 256 KB chunk partitions. If the Round-Trip Time (RTT) variance remains below 10% across four consecutive ACK intervals, chunk size scales incrementally up to 1024 KB (1 MB) to amortize framing overhead. Conversely, if packet loss or TCP window reduction occurs, the engine throttles chunk size back down to 128 KB.  
* **Parallel QUIC Streams:** Under QUIC transports, each file within a batch payload is bound to an isolated unidirectional QUIC data stream, while bidirectional control signals occupy Stream 0\. Head-of-line blocking across distinct files is fully eliminated.  
* **BLAKE3 Tree Hashing:** File integrity is validated via BLAKE3 hierarchical tree hashing. A 32-byte BLAKE3 root hash is transmitted inside `FILE_OFFER`. Each individual `DATA_CHUNK` encapsulates an incremental BLAKE3 chunk verification node. The receiver verifies chunk authenticity immediately upon reception in memory prior to committing bytes to physical disk storage.  
* **Byte-Offset Resume Mechanism:** If a radio drop occurs, the sender re-executes Plane 1 discovery or reconnects to the cached IP endpoint within a 60-second window. Upon socket re-establishment, the receiver transmits a `RESUME_REQUEST` specifying the exact verified byte offset corresponding to the last continuous verified BLAKE3 block. Transmission resumes instantaneously at that offset without discarding previously verified chunks.

# **5\. Security & Cryptographic Model**

## **Threat Model**

The protocol assumes the underlying network plane (public coffee shop Wi-Fi, unencrypted SoftAPs, shared enterprise routers) is entirely adversarial:

* **Passive Eavesdropping:** Adversaries capturing all 802.11 frames via raw monitor interfaces must gain zero visibility into file contents, directory names, or cleartext metadata.  
* **Man-in-the-Middle (MitM) Attacks:** Active attackers injecting frames or running rogue ARP/DNS spoofers must be cryptographically prevented from injecting payloads or impersonating peers.  
* **Rogue Radio Spoofing:** Attackers broadcasting spoofed BLE beacons or cloning NFC AID endpoints must not bypass mutual peer verification.  
* **Replay Attacks:** Captured handshake frames replayed at a later time must be rejected via temporal nonces and monotonic session counters.

## **Key Exchange & Mutual Authentication**

The security perimeter is built upon an Out-of-Band (OOB) authenticated Diffie-Hellman construction:

```
[Peer A: Initiator]                                             [Peer B: Responder]
  Generate:                                                       Generate:
  - Ephemeral Keypair (sk_A, pk_A)                                - Ephemeral Keypair (sk_B, pk_B)
  - Nonce_A (32 Bytes)                                            - Nonce_B (32 Bytes)

                    --- Out-of-Band Channel (BLE/NFC/QR) --->
                    [Transmits: pk_A, Nonce_A, Commit_Hash]

                    <--- Out-of-Band Channel (BLE/NFC/QR) ---
                    [Transmits: pk_B, Nonce_B, Commit_Hash]

  Compute Shared Secret:                                          Compute Shared Secret:
  K_shared = X25519(sk_A, pk_B)                                   K_shared = X25519(sk_B, pk_A)

  Derive Session Keys via HKDF-Extract & HKDF-Expand:
  PRK = HKDF-Extract(salt: Nonce_A || Nonce_B, IKM: K_shared)
  tx_key_A / rx_key_B = HKDF-Expand(PRK, info: "app-p2p-tx", len: 32)
  rx_key_A / tx_key_B = HKDF-Expand(PRK, info: "app-p2p-rx", len: 32)

  SAS Verification (Visual 4-digit numeric or 4-emoji sequence):
  SAS_Code = Truncate(HKDF-Expand(PRK, info: "app-p2p-sas", len: 4), 10000)
```

* **X25519 ECDH:** Every transfer initiates a fresh, non-reusable X25519 scalar multiplication yielding a 256-bit shared point.  
* **OOB Public Key Commitment:** In NFC and QR operations, the authentic public key is transmitted directly through the physically constrained optical or magnetic channel, eliminating MitM vectors entirely.  
* **Short Authentication String (SAS):** For BLE discovery where an active RF attacker could theoretically position between peers, both devices compute and display a short 4-digit or emoji verification token derived from the HKDF expand stage (`info: "app-p2p-sas"`). Physical proximity confirms identical visual state.  
* **PAKE for Manual PIN Mode:** When pairing occurs via a manual 6-digit numeric input, peers execute the SPAKE2 (or CPace) Password-Authenticated Key Exchange. A passive eavesdropper cannot execute an offline dictionary search against the 6-digit PIN space; each incorrect guess requires an active online interaction that aborts after 3 failed attempts.

## **Transport Encryption & Ephemerality**

* **AEAD Cipher Suite:** Symmetric encryption defaults to ChaCha20-Poly1305 (`RFC 8439`). Devices supporting hardware-accelerated AES (Intel AES-NI or ARMv8 Cryptography Extensions) may negotiate `AES-256-GCM` via capability bitflags during `HELLO`.  
* **Directional Key Derivation:** The key schedule derives distinct, unidirectional 256-bit symmetric keys: Sender-to-Receiver (`tx_key`) and Receiver-to-Sender (`rx_key`), paired with unique 96-bit monotonic nonces incremented per frame.  
* **Radio Privacy:** BLE advertisements utilize Resolvable Private Addresses (RPAs) rotating every 15 minutes. The internal UUIDs broadcasted in the clear contain no static device fingerprints, MAC commitments, or user profile handles.  
* **Zero Cloud Footprint & Forward Secrecy:** Symmetric keys and ephemeral X25519 private keys reside exclusively in volatile RAM and are overwritten with cryptographic zeroes (`memset_s` / `Zeroize`) immediately upon transfer termination or session teardown.

# **6\. Cross-Platform Implementation Considerations**

```
+-----------------------------------------------------------------------------------+
|               Cross-Platform Native Shells (Android, iOS, Desktop)                 |
|      (Jetpack Compose / SwiftUI / WinUI 3 / Qt / Tauri Native Radio Controllers)  |
+------------------------------------------+----------------------------------------+
                                           | FFI (UniFFI / C-ABI / JNI)
                                           v
+-----------------------------------------------------------------------------------+
|                     Shared Core Engine (Rust Native Crate)                        |
|                                                                                   |
|  +--------------------+  +----------------------+  +---------------------------+  |
|  | Cryptography Core  |  | Framing & Pipeline   |  | Transport Engine          |  |
|  | - X25519 / Ed25519 |  | - Chunk State Mach.  |  | - Quinn (QUIC / UDP)      |  |
|  | - ChaCha20Poly1305 |  | - Adaptive Window    |  | - Tokio Async TCP TLS1.3  |  |
|  | - BLAKE3 Streaming |  | - Resume Engine      |  | - Zero-Copy RingBuffer    |  |
|  +--------------------+  +----------------------+  +---------------------------+  |
+-----------------------------------------------------------------------------------+
```

## **Android Native Layer**

* **NFC & HCE:** Android implements `NfcAdapter` paired with a custom `HostApduService`. When tapped against an active reader, the service executes `processCommandApdu()`, matching the registered AID and dispatching the CBOR bootstrap payload as an ISO 7816-4 response.  
* **BLE Subsystem:** Operates `BluetoothLeScanner` configured with `ScanSettings.SCAN_MODE_LOW_LATENCY` during active pairing search, dropping to `SCAN_MODE_LOW_POWER` after 30 seconds. Advertising relies on `BluetoothLeAdvertiser` with `AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY`.  
* **Wi-Fi Direct & SoftAP:** Leverages `WifiP2pManager` to manage autonomous Group Owner negotiation. To link with programmatic SoftAPs, Android utilizes `ConnectivityManager.requestNetwork()` binding an explicit `WifiNetworkSpecifier` containing the ephemeral SSID and PSK credentials obtained via Plane 1\.

## **iOS & macOS Native Layer**

* **NFC Mechanics:** Utilizes Apple's `CoreNFC` framework executing an `NFCNDEFReaderSession`. iOS is constrained to reader mode; it cannot emulate an arbitrary card for external readers. When sharing between two mobile phones, Android acts as HCE host while iOS operates as the tap reader.  
* **BLE Management:** Built upon `CoreBluetooth` using `CBPeripheralManager` to broadcast the custom 16-bit service UUID and `CBCentralManager` for background and foreground discovery. Proximity is gauged via CoreBluetooth peripheral RSSI updates.  
* **Local Networking:** Direct networking binds through Apple's native `Network.framework`. For peer-to-peer Wi-Fi discovery absent an access point, `NWBrowser` and `NWListener` traverse Bonjour services using the custom service record `_fileshare._tcp` over Apple Wireless Direct Link (AWDL). Connecting to standard SoftAPs utilizes `NEHotspotConfigurationManager`.

## **Shared Core Engine (Rust)**

To guarantee absolute protocol consistency, cryptographic hygiene, and cross-platform performance, all state machine logic is consolidated into a single cross-compiled Rust engine:

* **Cryptographic Primitives:** Implemented via `ring` (or `x25519-dalek`) and `blake3` with SIMD AVX2/NEON optimizations.  
* **Networking Subsystem:** Employs `quinn` (native async QUIC in Rust over `tokio`) or secure TCP falling back to `rustls`.  
* **Binary Serialization:** Schema serialization is maintained via zero-copy CBOR (`ciborium`).  
* **Cross-Language FFI:** Exposed through Mozilla's `uniffi-rs` generator, outputting clean Kotlin (Android/JNI), Swift (iOS/macOS), and C/C++ bindings for Desktop platforms.

# **7\. Failure Modes, Edge Cases & Recovery Matrix**

| Failure Scenario | Detection Mechanism | Automated Fallback / Recovery Action |
| :---- | :---- | :---- |
| **No Shared Wi-Fi Infrastructure** | Transport probe fails; LAN IPs return `EHOSTUNREACH` or connection timeout (250 ms). | Transition automatically to Tier 2 (Wi-Fi Direct P2P Group formation) or Tier 3 (Sender spins up SoftAP; receiver connects via programmatic Wi-Fi API). |
| **NFC Disabled / Antenna Misalignment** | System NFC adapter disabled or ISO-DEP transaction timeout (\> 500 ms). | Seamlessly drop back to BLE background advertisement scanning; notify UI to suggest optical QR fallback. |
| **iOS-to-iOS Direct Tap Attempt** | iOS CoreNFC limitation (neither iOS node can emulate generic third-party HCE tags). | Both devices suppress NFC tap affordance in UI; system defaults cleanly to BLE discovery or dynamic QR code rendering. |
| **Mid-Transfer Wi-Fi Severance** | Socket closure (`ECONNRESET`), QUIC connection idle timeout, or interface loss. | Trigger 60-second connection persistence. Preserve verified BLAKE3 blocks. Re-discover on alternative interface and issue `RESUME_REQUEST` with verified byte offset. |
| **Insufficient Target Storage** | Target pre-allocation checks free space vs. `FILE_OFFER` aggregate byte size. | Emit `FILE_REJECT` frame with error code `ERR_INSUFFICIENT_STORAGE` prior to allocating physical chunk buffers. |
| **Receiver App Suspended (Background)** | OS lifecycle notification triggers background grace period expiration. | Core engine initiates a 10-second warning packet to sender to pause stream; persists transfer state to local storage; wakes on system resume via OS background URL sessions. |

# **8\. Performance Targets & Telemetry Benchmarks**

```
+------------------------------------------------------------------------------------+
|                         Target Latency & Throughput Envelope                       |
+---------------------------------------+--------------------------------------------+
| Handshake Latency (NFC -> Socket)     | < 400 ms                                   |
| Handshake Latency (BLE -> Socket)     | < 800 ms                                   |
| Direct Wi-Fi Link Setup (SoftAP / P2P)| < 2500 ms                                  |
| Peak Data Throughput (Wi-Fi 6 / 5GHz) | 80 - 120 MB/s                              |
| Peak Data Throughput (Wi-Fi 5 / 5GHz) | 40 - 75 MB/s                               |
| Legacy Raw NFC Throughput (Rejected)  | ~0.04 MB/s (Cap: 424 kbps)                 |
+---------------------------------------+--------------------------------------------+
```

## **Telemetry & Operational Metrics**

* **Socket Establishment Latency:** The interval bounded between initial discovery trigger (NFC read or BLE discovery threshold match) and the receipt of the authenticated `HELLO` frame over Plane 2 must register below 800 ms on shared LAN, and below 2.5 seconds during cold Wi-Fi Direct / SoftAP negotiations.  
* **Sustained Wire Throughput:** Across modern 802.11ac/ax dual-band hardware, the chunk streaming pipeline must sustain continuous read-write throughput between 40 MB/s and 120 MB/s, constrained solely by flash NAND write endurance and radio modulation limits.  
* **Battery & Power Guardrails:**  
  * BLE continuous scanning duty cycles are restricted to active pairing UI states, enforced with a strict 30-second hardware timeout.  
  * Idle application states must drop all radio polling down to OS-managed passive intervals (\< 0.1% battery drain per hour).  
  * Data transport sockets hold an explicit OS wake-lock (`PARTIAL_WAKE_LOCK` on Android, `beginBackgroundTask` on iOS) solely during active chunk processing, releasing all kernel locks within 500 ms of session completion.  
* **Thermal Management:** If device battery temperature metrics report exceeding 42°C during high-volume gigabyte-scale transfers, the streaming engine introduces an artificial 15% duty cycle backpressure pacing mechanism between chunk writes to prevent thermal CPU throttling and physical battery stress.

