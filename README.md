<p align="center">
  <img src="docs/brand/readme_banner.png" alt="Near Share: send files straight between nearby devices. Three phones in front of a radar show the Nearby, Transfers and History screens." width="100%">
</p>

<p align="center">
  <img alt="Platforms: Android, iOS, macOS, Windows, Linux" src="https://img.shields.io/badge/platforms-Android%20%7C%20iOS%20%7C%20macOS%20%7C%20Windows%20%7C%20Linux-4FB3FF?labelColor=07131F">
  <img alt="Interface: Flutter" src="https://img.shields.io/badge/interface-Flutter-4FB3FF?labelColor=07131F&logo=flutter&logoColor=white">
  <img alt="Engine: Rust" src="https://img.shields.io/badge/engine-Rust-FF9A62?labelColor=07131F&logo=rust&logoColor=white">
</p>

Near Share sends files directly from one device to another over your local network. Nothing is uploaded, there is no account to create, and it works without an internet connection.

> [!NOTE]
> Near Share is in active development and has no published release yet. To try it, [build it from source](#build-it-yourself).

## What it does

- **Finds devices around you.** Open the app on two devices on the same network and each one appears on the other's radar.
- **Works between different systems.** A phone can send to a laptop, whichever systems they run.
- **Checks who you're talking to.** New devices show the same six digits on both screens. Trust a device once and you won't be asked again.
- **Encrypts every transfer** from end to end, and verifies each file when it arrives.
- **Picks up where it stopped.** If a transfer is interrupted, the sender can resume it for as long as the app stays open.
- **Works without a router.** Supported Android phones can start their own hotspot or Wi-Fi Direct link for the other device to join.

In the app, blue always means this device and what it sends. Orange always means the other device and what it sends you. The radar shows who is nearby, not which direction they are in.

## Screens

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/desktop_nearby_dark.png">
    <img src="docs/screenshots/desktop_nearby_light.png" alt="The Nearby screen on a desktop: a radar with this device in the middle and three others around it" width="100%">
  </picture>
</p>

| Find a device | Compare codes | Watch it arrive | Look back |
|:---:|:---:|:---:|:---:|
| <img src="docs/screenshots/phone_nearby.png" alt="The radar on a phone, with three devices nearby" width="200"> | <img src="docs/screenshots/phone_pair_code.png" alt="Six-digit security code to compare" width="200"> | <img src="docs/screenshots/phone_transfer.png" alt="A transfer at 62 percent" width="200"> | <img src="docs/screenshots/phone_history.png" alt="Transfer history in light mode, with a button to clear it" width="200"> |

<p align="center"><sub>Screens are shown with sample data.</sub></p>

## Ways to pair

Devices on the same network usually find each other without help. When they don't:

| Method | How it works |
|---|---|
| QR code | Scan it from Near Share on Android or iOS |
| Link | Open a `nearshare://pair` link on Android, iOS or macOS, or paste it on any device |
| PIN | Type the address and one-time PIN shown on the other device |
| Bluetooth | On phones that support it |
| NFC | Tap two Android phones together |

## Build it yourself

You need:

- [Flutter](https://docs.flutter.dev/get-started/install) with Dart 3.13.7 or later
- [Rust](https://rustup.rs) (stable, 2024 edition)
- The usual tools for your target: Android Studio, Xcode, Visual Studio, or the Linux desktop packages and GStreamer (`libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev`) for sounds

Then, with a device connected or a desktop target enabled:

```bash
git clone https://github.com/JohnOlorunsogo/NearShare.git
cd NearShare/app
flutter pub get
flutter run
```

The Rust engine is compiled as part of the Flutter build. The minimum versions are Android 7.0, iOS 15 and macOS 12.

On an iPhone, keep Near Share open until a transfer is done. The screen stays on by itself, but iOS pauses the app soon after you leave it.

### Run the checks

From the repository root:

```bash
./scripts/test_all.sh
```

### Update the pictures

After changing how the app looks, render the screenshots and banner again. This needs macOS and Google Chrome:

```bash
./scripts/export_screenshots.sh
./scripts/export_readme_banner.sh
```

`python3 scripts/generate_ui_assets.py --png` redraws the logo, icons, illustrations and store graphic.

### Try it from a terminal

`ns_cli` is a small command-line peer, useful for testing without a second device. From `rust/`:

```bash
cargo run -p ns_cli -- listen --dir ./received
```

Run `cargo run -p ns_cli -- --help` to see how to discover devices and send files.

## How it works

```mermaid
flowchart LR
  UI["Flutter app"] <-->|flutter_rust_bridge| Core["ns_core<br>Rust engine"]
  Core --- Proto["ns_proto<br>message types"]
  Core <-->|"QUIC, mutual TLS 1.3"| Peer["Another device"]
```

- **Discovery:** mDNS on the local network, with QR, link, PIN, Bluetooth and Android NFC as alternatives.
- **Identity:** each device has its own Ed25519 key, and trusted devices are recognised by it.
- **Transport:** QUIC with mutual TLS 1.3, one stream per file.
- **Verification:** a BLAKE3 hash of every file is checked before the file gets its final name.

| Path | What's inside |
|---|---|
| [`app/`](app) | The Flutter app and its native platform code |
| [`app/rust/`](app/rust) | The bridge between Flutter and the engine |
| [`rust/crates/ns_core`](rust/crates/ns_core) | Discovery, pairing, transfers, history and trusted devices |
| [`rust/crates/ns_proto`](rust/crates/ns_proto) | Protocol messages, security codes and file name checks |
| [`rust/crates/ns_cli`](rust/crates/ns_cli) | The command-line peer |
| [`docs/brand/`](docs/brand) | Banner and store artwork |
| [`docs/screenshots/`](docs/screenshots) | The screenshots above |

To go deeper, read the [wire protocol](docs/protocol.md), the [original specification](docs/spec.md) and its [review](docs/spec_review.md).

## License

Licensed under either the [Apache License 2.0](LICENSE-APACHE) or the [MIT License](LICENSE-MIT), whichever you prefer.
