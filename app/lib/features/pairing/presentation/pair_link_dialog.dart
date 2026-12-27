import 'package:material_ui/material_ui.dart';

import '../../../core/engine/engine_models.dart';
import '../../../core/ui/app_icons.dart';
import '../../../core/ui/app_layout.dart';
import '../../../core/ui/app_typography.dart';

/// Asks before using a pairing link that was opened from outside the app, or
/// what was read from an NFC tag or device.
///
/// Pops with `true` only if the user agrees.
class PairLinkDialog extends StatelessWidget {
  const PairLinkDialog({
    required this.preview,
    this.joinsWifi = false,
    this.viaNfc = false,
    super.key,
  });

  final PairingPreview preview;

  /// Whether this device will join the link's Wi-Fi network by itself.
  final bool joinsWifi;

  /// Whether this came from an NFC tap instead of a link.
  final bool viaNfc;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final name = _plain(preview.name, fallback: 'Unnamed device');
    final model = formatDeviceModel(_plain(preview.model, fallback: ''));
    final ssid = preview.hotspotSsid;

    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(child: ThemedSvg.device(preview.model, size: 44)),
              const SizedBox(height: 14),
              Text(
                'Pair with $name?',
                style: text.titleLarge,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 4),
              Text(
                '$model · ${formatKeyFingerprint(preview.id)}',
                style: AppTypography.mono(
                  color: text.bodySmall?.color ?? text.bodyMedium!.color!,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              Text(
                viaNfc
                    ? 'You tapped an NFC tag or device. Anyone can make a tag '
                          'and choose the name it shows, so continue only if '
                          'this is the device you meant to tap.'
                    : 'You opened a pairing link. Anyone can make one and '
                          'choose the name it shows, so continue only if you '
                          'know who it came from.',
                style: text.bodyMedium,
              ),
              const SizedBox(height: 10),
              Text(
                'Pairing trusts the other device. You may be asked to compare '
                'codes once, so that it can trust this one too.',
                style: text.bodyMedium,
              ),
              if (ssid != null && joinsWifi) ...[
                const SizedBox(height: 10),
                Text(
                  'This device will also join the Wi-Fi network '
                  '"${_plain(ssid, fallback: 'Unnamed network')}".',
                  style: text.bodyMedium,
                ),
              ],
              const SizedBox(height: 22),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Pair and trust'),
              ),
              const SizedBox(height: 4),
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The link's author controls this text, so drop characters that could
  /// reorder or break up the question, and keep it short.
  static String _plain(String raw, {required String fallback}) {
    final clean = raw
        .replaceAll(RegExp(r'[\p{C}\p{Z}]+', unicode: true), ' ')
        .trim();
    if (clean.isEmpty) return fallback;
    final chars = clean.characters;
    return chars.length <= 40 ? clean : '${chars.take(40)}…';
  }
}
