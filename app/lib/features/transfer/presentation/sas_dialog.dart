import 'package:material_ui/material_ui.dart';

import '../../../core/engine/engine_models.dart';
import '../../../core/ui/app_components.dart';
import '../../../core/ui/app_icons.dart';
import '../../../core/ui/app_motion.dart';

/// Asks whether both devices show the same six digits.
class SasVerificationDialog extends StatefulWidget {
  const SasVerificationDialog({
    required this.prompt,
    required this.onDecision,
    super.key,
  });

  final SasPrompt prompt;

  /// Called once with the user's answer. The caller closes the dialog.
  final void Function({required bool matches, required bool trust}) onDecision;

  @override
  State<SasVerificationDialog> createState() => _SasVerificationDialogState();
}

class _SasVerificationDialogState extends State<SasVerificationDialog> {
  bool _trust = true;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    // The other device is waiting, so this needs an answer, not a back button.
    return PopScope(
      canPop: false,
      child: Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Center(
                  child: MotionClip(
                    assetPath: AppAssets.animShieldLock,
                    width: 88,
                    height: 88,
                    restProgress: 0.98,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Do these codes match?',
                  style: text.titleLarge,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  '${widget.prompt.peerName} should show the same six digits.',
                  style: text.bodyMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 22),
                CodeDigits(code: widget.prompt.sasCode),
                const SizedBox(height: 16),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _trust,
                  onChanged: (v) => setState(() => _trust = v ?? false),
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text('Trust this device', style: text.titleSmall),
                  subtitle: Text(
                    "You won't need to compare codes with it again.",
                    style: text.bodySmall,
                  ),
                ),
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: () =>
                      widget.onDecision(matches: true, trust: _trust),
                  child: const Text('Codes match'),
                ),
                const SizedBox(height: 4),
                TextButton(
                  onPressed: () =>
                      widget.onDecision(matches: false, trust: false),
                  child: const Text('Codes are different'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
