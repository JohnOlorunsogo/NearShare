import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Platform capabilities for router-free direct links.
@immutable
class DirectLinkCapabilities {
  const DirectLinkCapabilities({
    required this.canHostHotspot,
    required this.canHostWifiDirect,
    required this.canJoinHotspot,
    required this.supportsAwdl,
  });

  const DirectLinkCapabilities.none()
    : canHostHotspot = false,
      canHostWifiDirect = false,
      canJoinHotspot = false,
      supportsAwdl = false;

  final bool canHostHotspot;
  final bool canHostWifiDirect;
  final bool canJoinHotspot;
  final bool supportsAwdl;
}

/// Ephemeral hotspot / Wi-Fi Direct host credentials returned by the OS.
@immutable
class DirectLinkHostSession {
  const DirectLinkHostSession({
    required this.mode,
    required this.ssid,
    required this.psk,
    required this.gateway,
  });

  final String mode; // 'hotspot' or 'wifi_direct'
  final String ssid;
  final String psk;
  final String gateway;
}

/// Platform channel bridge to Android (`LocalOnlyHotspot`, `WifiP2pManager`,
/// `WifiNetworkSpecifier`) and Apple (`NEHotspotConfigurationManager`, AWDL).
class DirectLinkShim {
  static const _channel = MethodChannel('dev.nearshare.app/direct_link');

  Future<DirectLinkCapabilities> capabilities() async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'capabilities',
      );
      if (raw == null) return const DirectLinkCapabilities.none();
      return DirectLinkCapabilities(
        canHostHotspot: raw['canHostHotspot'] == true,
        canHostWifiDirect: raw['canHostWifiDirect'] == true,
        canJoinHotspot: raw['canJoinHotspot'] == true,
        supportsAwdl: raw['supportsAwdl'] == true,
      );
    } on MissingPluginException {
      return const DirectLinkCapabilities.none();
    }
  }

  Future<DirectLinkHostSession> startLocalHotspot() async {
    final raw = await _channel.invokeMapMethod<String, dynamic>(
      'startLocalHotspot',
    );
    if (raw == null) {
      throw PlatformException(
        code: 'HOTSPOT_FAILED',
        message: 'No hotspot credentials returned',
      );
    }
    return DirectLinkHostSession(
      mode: 'hotspot',
      ssid: raw['ssid'] as String,
      psk: raw['psk'] as String,
      gateway: raw['gateway'] as String,
    );
  }

  Future<void> stopLocalHotspot() async {
    try {
      await _channel.invokeMethod<void>('stopLocalHotspot');
    } on MissingPluginException {
      // Unsupported platform; nothing to stop.
    }
  }

  Future<DirectLinkHostSession> startWifiDirectGroup() async {
    final raw = await _channel.invokeMapMethod<String, dynamic>(
      'startWifiDirectGroup',
    );
    if (raw == null) {
      throw PlatformException(
        code: 'P2P_FAILED',
        message: 'No Wi-Fi Direct group credentials returned',
      );
    }
    return DirectLinkHostSession(
      mode: 'wifi_direct',
      ssid: raw['ssid'] as String,
      psk: raw['psk'] as String,
      gateway: raw['gateway'] as String,
    );
  }

  Future<void> stopWifiDirectGroup() async {
    try {
      await _channel.invokeMethod<void>('stopWifiDirectGroup');
    } on MissingPluginException {
      // Unsupported platform; nothing to stop.
    }
  }

  Future<bool> joinHotspot({required String ssid, required String psk}) async {
    final ok = await _channel.invokeMethod<bool>('joinHotspot', {
      'ssid': ssid,
      'psk': psk,
    });
    return ok == true;
  }

  Future<void> disconnectHotspot() async {
    try {
      await _channel.invokeMethod<void>('disconnectHotspot');
    } on MissingPluginException {
      // Unsupported platform; nothing to disconnect.
    }
  }
}

final directLinkShimProvider = Provider<DirectLinkShim>(
  (ref) => DirectLinkShim(),
);
