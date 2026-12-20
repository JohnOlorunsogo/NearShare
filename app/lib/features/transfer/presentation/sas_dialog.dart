import 'package:flutter/material.dart';

import '../../../core/engine/engine_models.dart';
import '../../../core/ui/app_motion.dart';

/// Modal dialog presenting the 6-digit commit-reveal SAS code for mutual peer
/// verification on first contact.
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
    final scheme = theme.colorScheme;

    return AlertDialog(
      icon: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: scheme.primaryContainer,
        ),
        child: ExcludeSemantics(
          child: Icon(Icons.shield_outlined, color: scheme.onPrimaryContainer),
        ),
      ),
      title: const Text('Verify security code', textAlign: TextAlign.center),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: SingleChildScrollView(
          child: FadeSlideEntrance(
            offsetY: 8,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Make sure this 6-digit code matches the one displayed on '
                  '${widget.prompt.peerName}.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 20),
                Container(
                  padding: const EdgeInsets.symmetric(
                    vertical: 18,
                    horizontal: 16,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Semantics(
                    label: 'Security code ${widget.prompt.sasCode}',
                    child: Text(
                      widget.prompt.sasCode,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: 5,
                        color: scheme.onPrimaryContainer,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  value: _trustDevice,
                  onChanged: (v) => setState(() => _trustDevice = v ?? false),
                  title: const Text(
                    'Trust this device',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: const Text('Skip code verification next time'),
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
        FilledButton(
          onPressed: () {
            Navigator.of(context).pop();
            widget.onDecision(matches: true, trust: _trustDevice);
          },
          child: const Text('Codes match'),
        ),
      ],
    );
  }
}
