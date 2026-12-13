import 'package:flutter/material.dart';

import '../../../core/engine/engine_models.dart';

/// Modal dialog presenting the 6-digit commit-reveal SAS code for mutual peer
/// verification on first contact.
class SasVerificationDialog extends StatefulWidget {
  const SasVerificationDialog({
    required this.prompt,
    required this.onDecision,
    super.key,
  });

  final SasPrompt prompt;
  final void Function({required bool matches, required bool trust}) onDecision;

  @override
  State<SasVerificationDialog> createState() => _SasVerificationDialogState();
}

class _SasVerificationDialogState extends State<SasVerificationDialog> {
  bool _trustDevice = true;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Verify security code'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Confirm this 6-digit code matches the one shown on '
              '${widget.prompt.peerName}.',
            ),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Semantics(
                label: 'Security code ${widget.prompt.sasCode}',
                child: Text(
                  widget.prompt.sasCode,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: 4,
                    color: theme.colorScheme.onPrimaryContainer,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _trustDevice,
              onChanged: (v) => setState(() => _trustDevice = v ?? false),
              title: const Text('Trust this device'),
              subtitle: const Text(
                'Skip code verification for future transfers',
              ),
              controlAffinity: ListTileControlAffinity.leading,
            ),
          ],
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
