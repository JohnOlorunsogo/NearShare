import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'app_colors.dart';

/// Bundled brand, duotone SVG, spot illustration, and Lottie asset paths.
abstract final class AppAssets {
  /// App icon artwork, including its background.
  static const String brandLogoSvg = 'assets/brand/near_share_logo.svg';

  /// The brand mark on its own.
  static const String brandMarkSvg = 'assets/brand/near_share_mark.svg';

  /// Spatial radar empty-state spot illustration.
  static const String illustRadar =
      'assets/illustrations/illust_radar_discovery.svg';

  /// Encrypted QUIC packet stream spot illustration.
  static const String illustTransfer =
      'assets/illustrations/illust_transfer_stream.svg';

  /// Zero-knowledge transfer ledger spot illustration.
  static const String illustHistory =
      'assets/illustrations/illust_history_ledger.svg';

  /// Trusted Ed25519 device vault spot illustration.
  static const String illustVault =
      'assets/illustrations/illust_trusted_vault.svg';

  /// Concentric radar sweep Lottie animation.
  static const String animRadar = 'assets/animations/radar_scan.json';

  /// Directional encrypted packet beam Lottie animation.
  static const String animTransferBeam = 'assets/animations/transfer_beam.json';

  /// Cryptographic SAS shield verification Lottie animation.
  static const String animShieldLock = 'assets/animations/sas_shield_lock.json';

  /// Router-free direct-link hotspot beacon Lottie animation.
  static const String animHotspotBeacon =
      'assets/animations/hotspot_beacon.json';

  /// Duotone BLAKE3 verification shield badge SVG.
  static const String badgeBlake3 = 'assets/icons/shield_blake3.svg';

  /// Duotone QUIC transport lightning badge SVG.
  static const String badgeQuic = 'assets/icons/bolt_quic.svg';

  /// Duotone Direct Mesh topology badge SVG.
  static const String badgeMesh = 'assets/icons/mesh_direct.svg';

  /// Duotone folder badge SVG.
  static const String fileFolder = 'assets/icons/file_folder.svg';

  /// Resolves the bespoke duotone hardware SVG path for a peer [model].
  static String deviceSvgForModel(String model) {
    final normalized = model.toLowerCase();
    if (normalized.contains('ipad')) {
      return 'assets/icons/device_ipad.svg';
    }
    if (normalized.contains('iphone') || normalized.contains('ios')) {
      return 'assets/icons/device_iphone.svg';
    }
    if (normalized.contains('android') || normalized.contains('pixel')) {
      return 'assets/icons/device_android.svg';
    }
    // Checked before Windows because "darwin" contains "win".
    if (normalized.contains('mac') || normalized.contains('darwin')) {
      return 'assets/icons/device_mac.svg';
    }
    if (normalized.contains('win')) {
      return 'assets/icons/device_windows.svg';
    }
    if (normalized.contains('linux')) {
      return 'assets/icons/device_linux.svg';
    }
    return 'assets/icons/device_generic.svg';
  }

  /// Resolves the bespoke duotone file-category SVG path for a file [name].
  static String fileSvgForName(String name) {
    final lower = name.toLowerCase();
    if (_hasAnyExt(lower, [
      '.png',
      '.jpg',
      '.jpeg',
      '.webp',
      '.heic',
      '.svg',
    ])) {
      return 'assets/icons/file_image.svg';
    }
    if (_hasAnyExt(lower, ['.mp4', '.mov', '.mkv', '.webm', '.avi'])) {
      return 'assets/icons/file_video.svg';
    }
    if (_hasAnyExt(lower, ['.mp3', '.wav', '.flac', '.m4a', '.aac'])) {
      return 'assets/icons/file_audio.svg';
    }
    if (lower.endsWith('.pdf')) {
      return 'assets/icons/file_pdf.svg';
    }
    if (_hasAnyExt(lower, ['.zip', '.tar', '.gz', '.7z', '.rar', '.dmg'])) {
      return 'assets/icons/file_archive.svg';
    }
    if (_hasAnyExt(lower, [
      '.rs',
      '.dart',
      '.py',
      '.ts',
      '.js',
      '.json',
      '.toml',
      '.yaml',
      '.md',
    ])) {
      return 'assets/icons/file_code.svg';
    }
    return 'assets/icons/file_doc.svg';
  }

  static bool _hasAnyExt(String lower, List<String> extensions) {
    for (final ext in extensions) {
      if (lower.endsWith(ext)) return true;
    }
    return false;
  }
}

/// Centralized `LucideIcons` catalog replacing generic Material glyphs with
/// crisp `1.75px` geometric enterprise strokes.
abstract final class AppIcons {
  /// Nearby spatial discovery radar icon.
  static const IconData nearby = LucideIcons.radar;

  /// Active transfers bidirectional stream icon.
  static const IconData transfers = LucideIcons.arrowUpDown;

  /// Offline audit history ledger icon.
  static const IconData history = LucideIcons.clock;

  /// Verified device trust vault icon.
  static const IconData devices = LucideIcons.shieldCheck;

  /// Studio preferences icon.
  static const IconData settings = LucideIcons.slidersHorizontal;

  /// QR pairing code icon.
  static const IconData qrCode = LucideIcons.qrCode;

  /// Camera scanner icon.
  static const IconData scan = LucideIcons.scanLine;

  /// Camera light on and off icons.
  static const IconData torchOn = LucideIcons.flashlight;
  static const IconData torchOff = LucideIcons.flashlightOff;

  /// Blocked camera icon.
  static const IconData cameraOff = LucideIcons.cameraOff;

  /// 6-digit SPAKE2 PIN keypad icon.
  static const IconData pinKey = LucideIcons.keyRound;

  /// Router-free direct wireless link icon.
  static const IconData directWifi = LucideIcons.radio;

  /// Outbound send / beam action icon.
  static const IconData send = LucideIcons.arrowUpRight;

  /// Inbound receive action icon.
  static const IconData receive = LucideIcons.arrowDownLeft;

  /// Stage / attach files icon.
  static const IconData stageFiles = LucideIcons.filePlus2;

  /// Send directory / folder icon.
  static const IconData folder = LucideIcons.folderUp;

  /// Plain folder path icon.
  static const IconData folderPath = LucideIcons.folder;

  /// Share intent tray icon.
  static const IconData shareTray = LucideIcons.share2;

  /// Bluetooth Low Energy proximity scan icon.
  static const IconData ble = LucideIcons.bluetooth;

  /// Active BLE scanning icon.
  static const IconData bleScanning = LucideIcons.bluetoothSearching;

  /// NFC tap-to-pair icon.
  static const IconData nfc = LucideIcons.smartphoneNfc;

  /// Verified trust shield badge icon.
  static const IconData trusted = LucideIcons.shieldCheck;

  /// Security lock ceremony icon.
  static const IconData shieldAlert = LucideIcons.shield;

  /// Copy to clipboard icon.
  static const IconData copy = LucideIcons.copy;

  /// Refresh / regenerate icon.
  static const IconData refresh = LucideIcons.refreshCw;

  /// Confirm / accept checkmark icon.
  static const IconData check = LucideIcons.check;

  /// Status verified circle icon.
  static const IconData checkCircle = LucideIcons.circleCheck;

  /// Close / clear / cancel icon.
  static const IconData close = LucideIcons.x;

  /// Error / warning circle icon.
  static const IconData error = LucideIcons.circleAlert;

  /// Waiting / pending clock icon.
  static const IconData pending = LucideIcons.hourglass;

  /// High-speed throughput lightning icon.
  static const IconData bolt = LucideIcons.zap;

  /// Return to the previous screen.
  static const IconData back = LucideIcons.arrowLeft;

  /// Search filter input icon.
  static const IconData search = LucideIcons.search;

  /// Expandable drawer chevron icon.
  static const IconData chevronDown = LucideIcons.chevronDown;

  /// Rename / edit pencil icon.
  static const IconData edit = LucideIcons.pencil;

  /// More actions for one item.
  static const IconData more = LucideIcons.ellipsisVertical;

  /// Fingerprint / public key icon.
  static const IconData fingerprint = LucideIcons.fingerprintPattern;

  /// Helpful tip / info icon.
  static const IconData tip = LucideIcons.sparkles;

  /// Core Rust engine CPU icon.
  static const IconData engine = LucideIcons.cpu;

  /// Network port / node hub icon.
  static const IconData networkNode = LucideIcons.network;

  /// Thermal backpressure sensor icon.
  static const IconData thermal = LucideIcons.thermometer;

  /// System auto brightness icon.
  static const IconData themeSystem = LucideIcons.monitor;

  /// Light mode sun icon.
  static const IconData themeLight = LucideIcons.sun;

  /// Dark mode moon icon.
  static const IconData themeDark = LucideIcons.moon;
}

/// Draws a bundled SVG, swapping its palette keys for the theme's colours.
class ThemedSvg extends StatelessWidget {
  const ThemedSvg(this.asset, {this.width, this.height, super.key});

  /// The operating system icon for a device [model].
  ThemedSvg.device(String model, {double size = 28, super.key})
    : asset = AppAssets.deviceSvgForModel(model),
      width = size,
      height = size;

  /// The file type icon for a file [name].
  ThemedSvg.file(String name, {double size = 28, super.key})
    : asset = AppAssets.fileSvgForName(name),
      width = size,
      height = size;

  final String asset;
  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: SvgPicture.asset(
        asset,
        width: width,
        height: height,
        colorMapper: _ThemeColorMapper(context.colors),
      ),
    );
  }
}

/// Maps the generator's palette keys (scripts/generate_ui_assets.py).
@immutable
class _ThemeColorMapper extends ColorMapper {
  const _ThemeColorMapper(this.colors);

  final AppColors colors;

  @override
  Color substitute(
    String? id,
    String elementName,
    String attributeName,
    Color color,
  ) {
    final mapped = switch (color.toARGB32() & 0xFFFFFF) {
      0x4FB3FF => colors.self,
      0xFF9A62 => colors.peer,
      0xDCE9F2 => colors.inkSoft,
      0x16293A => colors.inset,
      0x6FE3A5 => colors.trust,
      _ => color,
    };
    return mapped.withValues(alpha: color.a);
  }

  @override
  bool operator ==(Object other) =>
      other is _ThemeColorMapper && other.colors == colors;

  @override
  int get hashCode => colors.hashCode;
}

/// The app icon in a rounded tile.
class BrandTile extends StatelessWidget {
  const BrandTile({this.size = 44, super.key});

  final double size;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.28),
        child: SvgPicture.asset(
          AppAssets.brandLogoSvg,
          width: size,
          height: size,
        ),
      ),
    );
  }
}
