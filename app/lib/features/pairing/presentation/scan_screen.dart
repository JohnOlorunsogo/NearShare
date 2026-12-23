import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../../core/platform/system_shim.dart';
import '../../../core/ui/app_colors.dart';
import '../../../core/ui/app_components.dart';
import '../../../core/ui/app_icons.dart';
import '../../../core/ui/app_layout.dart';

/// Whether [text] looks like a Near Share pairing link. The engine still
/// checks the contents.
bool isPairingLink(String text) {
  final uri = Uri.tryParse(text.trim());
  return uri != null && uri.scheme == 'nearshare' && uri.host == 'pair';
}

/// Scans a pairing code with the camera and pops with the link it holds.
class ScanScreen extends ConsumerStatefulWidget {
  const ScanScreen({super.key});

  @override
  ConsumerState<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends ConsumerState<ScanScreen>
    with WidgetsBindingObserver {
  final _camera = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
  );
  String? _wrongCode;
  bool _done = false;
  bool _openedSettings = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_camera.dispose());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) {
      unawaited(_camera.stop());
    } else if (state == AppLifecycleState.resumed) {
      // The permission question also pauses the app. Starting again right
      // after a "no" would ask a second time, so wait for a reason to.
      if (_camera.value.hasCameraPermission || _openedSettings) _start();
      _openedSettings = false;
    }
  }

  void _start() {
    if (_camera.value.isStarting || _camera.value.isRunning) return;
    unawaited(_camera.start());
  }

  Future<void> _openSettings() async {
    _openedSettings = true;
    await ref.read(systemShimProvider).openAppSettings();
  }

  void _onDetect(BarcodeCapture capture) {
    // A prompt may be open on top of this screen; leave it alone.
    if (_done || !mounted || ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    final codes = capture.barcodes.map((b) => b.rawValue).nonNulls;
    if (codes.isEmpty) return;
    final link = codes.where(isPairingLink).firstOrNull;
    if (link != null) {
      _done = true;
      Navigator.of(context).pop(link.trim());
      return;
    }
    final message = codes.first.startsWith('WIFI:')
        ? 'That code only joins the Wi-Fi network. On the other device, tap '
              '"Show pairing code".'
        : "That isn't a Near Share code. On the other device, open Near Share "
              'and tap Pair.';
    if (message != _wrongCode) setState(() => _wrongCode = message);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final wrongCode = _wrongCode;

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PageHeader(
                title: 'Scan a code',
                leading: IconButton(
                  tooltip: 'Back',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(AppIcons.back),
                ),
              ),
              const SizedBox(height: 16),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.panel),
                  child: MobileScanner(
                    controller: _camera,
                    onDetect: _onDetect,
                    overlayBuilder: (context, _) => Padding(
                      padding: const EdgeInsets.all(12),
                      child: Stack(
                        children: [
                          Align(
                            alignment: Alignment.topRight,
                            child: _TorchButton(camera: _camera),
                          ),
                          Align(
                            alignment: Alignment.bottomCenter,
                            child: Panel(
                              radius: AppRadius.row,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              child: Text(
                                'Point the camera at the pairing code on the '
                                'other device.',
                                style: text.bodyMedium,
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    placeholderBuilder: (context) => ColoredBox(
                      color: context.colors.surface,
                      child: const Center(child: CircularProgressIndicator()),
                    ),
                    errorBuilder: (context, error) => _CameraProblem(
                      code: error.errorCode,
                      onOpenSettings: _openSettings,
                      onRetry: _start,
                    ),
                  ),
                ),
              ),
              if (wrongCode != null) ...[
                const SizedBox(height: 16),
                ErrorNotice(message: wrongCode),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Turns the camera light on and off. Hidden when there is none.
class _TorchButton extends StatelessWidget {
  const _TorchButton({required this.camera});

  final MobileScannerController camera;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: camera,
      builder: (context, state, _) {
        if (!state.isRunning || state.torchState == TorchState.unavailable) {
          return const SizedBox.shrink();
        }
        final on = state.torchState == TorchState.on;
        return IconButton.filledTonal(
          tooltip: on ? 'Turn light off' : 'Turn light on',
          onPressed: camera.toggleTorch,
          icon: Icon(on ? AppIcons.torchOn : AppIcons.torchOff),
        );
      },
    );
  }
}

/// Explains why there is no camera picture and what to do about it.
class _CameraProblem extends StatelessWidget {
  const _CameraProblem({
    required this.code,
    required this.onOpenSettings,
    required this.onRetry,
  });

  final MobileScannerErrorCode code;
  final VoidCallback onOpenSettings;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    final denied = code == MobileScannerErrorCode.permissionDenied;
    final (title, body) = switch (code) {
      MobileScannerErrorCode.permissionDenied => (
        'Camera access is off',
        'Allow the camera for Near Share in Settings to scan a code. Or go '
            'back and paste the pairing link instead.',
      ),
      MobileScannerErrorCode.unsupported => (
        'No camera found',
        'Go back and paste the pairing link instead.',
      ),
      _ => (
        "The camera didn't start",
        'Close other apps that use the camera, then try again. Or go back '
            'and paste the pairing link instead.',
      ),
    };
    // iOS asks only once, so asking again there would do nothing.
    final canRetry = denied
        ? defaultTargetPlatform == TargetPlatform.android
        : code != MobileScannerErrorCode.unsupported;

    return ColoredBox(
      color: c.surface,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(
                child: Icon(AppIcons.cameraOff, size: 32, color: c.inkMuted),
              ),
              const SizedBox(height: 16),
              Text(title, style: text.titleMedium, textAlign: TextAlign.center),
              const SizedBox(height: 6),
              Text(body, style: text.bodyMedium, textAlign: TextAlign.center),
              if (denied) ...[
                const SizedBox(height: 18),
                FilledButton(
                  onPressed: onOpenSettings,
                  child: const Text('Open settings'),
                ),
              ],
              if (canRetry) ...[
                const SizedBox(height: 10),
                OutlinedButton(
                  onPressed: onRetry,
                  child: const Text('Try again'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
