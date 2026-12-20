import 'package:flutter/material.dart';

import '../../../core/engine/engine_models.dart';
import '../../../core/ui/app_components.dart';
import '../../../core/ui/app_icons.dart';
import '../../../core/ui/app_motion.dart';
import '../../../core/ui/prism_tokens.dart';

/// Cryptographic commit-reveal SAS verification ceremony dialog presenting
/// 6 individual monospaced keycap tiles for mutual peer authentication.
class SasVerificationDialog extends StatefulWidget {
  /// Creates a [SasVerificationDialog].
  const SasVerificationDialog({
    required this.prompt,
    required this.onDecision,
    super.key,
  });

  /// Active SAS session details and 6-digit code.
  final SasPrompt prompt;

  /// Callback invoked with the user's match decision and trust preference.
  final void Function({required bool matches, required bool trust}) onDecision;

  @override
  State<SasVerificationDialog> createState() => _SasVerificationDialogState();
}

class _SasVerificationDialogState extends State<SasVerificationDialog> {
  bool _trustDevice = true;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final prism = context.prism;

    return AlertDialog(
      icon: Center(
        child: Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: prism.signalTrustSoft,
            border: Border.all(
              color: prism.signalTrust.withValues(alpha: 0.35),
            ),
          ),
          child: const Center(
            child: PrismLottie(
              assetPath: AppAssets.animShieldLock,
              width: 52,
              height: 52,
            ),
          ),
        ),
      ),
      title: Text(
        'Verify security code',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontWeight: FontWeight.w800,
          color: prism.inkPrimary,
          letterSpacing: -0.3,
        ),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: SingleChildScrollView(
          child: FadeSlideEntrance(
            offsetY: 8,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Confirm these 6 digits match the mTLS handshake code shown '
                  'on ${widget.prompt.peerName}.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: prism.inkSecondary,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 18),
                Container(
                  padding: const EdgeInsets.symmetric(
                    vertical: 16,
                    horizontal: 12,
                  ),
                  decoration: BoxDecoration(
                    color: prism.surface2,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: prism.borderStrong),
                  ),
                  child: CryptoDigitKeycaps(code: widget.prompt.sasCode),
                ),
                const SizedBox(height: 14),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  value: _trustDevice,
                  onChanged: (v) => setState(() => _trustDevice = v ?? false),
                  title: Text(
                    'Trust this device',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: prism.inkPrimary,
                    ),
                  ),
                  subtitle: Text(
                    'Pin Ed25519 certificate for future transfers',
                    style: TextStyle(fontSize: 12.5, color: prism.inkMuted),
                  ),
                  controlAffinity: ListTileControlAffinity.leading,
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            Navigator.of(context).pop();
            widget.onDecision(matches: false, trust: false);
          },
          child: const Text('Codes differ'),
        ),
        FilledButton.icon(
          onPressed: () {
            Navigator.of(context).pop();
            widget.onDecision(matches: true, trust: _trustDevice);
          },
          icon: const Icon(AppIcons.check, size: 17),
          label: const Text('Codes match'),
        ),
      ],
    );
  }
}
