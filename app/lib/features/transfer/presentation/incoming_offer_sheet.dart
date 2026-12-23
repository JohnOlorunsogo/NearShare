import 'package:material_ui/material_ui.dart';

import '../../../core/engine/engine_models.dart';
import '../../../core/ui/app_colors.dart';
import '../../../core/ui/app_components.dart';
import '../../../core/ui/app_layout.dart';

/// Asks whether to accept files another device wants to send.
class IncomingOfferSheet extends StatelessWidget {
  const IncomingOfferSheet({
    required this.offer,
    required this.onRespond,
    super.key,
  });

  final IncomingOffer offer;

  /// Called once with the user's answer. The caller closes the sheet.
  final void Function({required bool accept}) onRespond;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    final count = offer.files.length;

    // The sender is waiting, so this needs an answer, not a back button.
    return PopScope(
      canPop: false,
      child: SafeArea(
        child: Align(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 560,
              maxHeight: MediaQuery.sizeOf(context).height * 0.85,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      IconDisc.direction(context, isSend: false, size: 52),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${offer.peerName} wants to send you '
                              '$count ${count == 1 ? 'file' : 'files'}',
                              style: text.titleLarge,
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 10,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  '${formatBytes(offer.totalBytes)} in total',
                                  style: text.bodyMedium,
                                ),
                                if (offer.peerTrusted)
                                  StatusTag.trusted(context),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Flexible(
                    child: Panel(
                      color: c.inset,
                      radius: AppRadius.row,
                      padding: EdgeInsets.zero,
                      child: ListView.builder(
                        shrinkWrap: true,
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        itemCount: count,
                        itemBuilder: (context, i) => FileRow(
                          name: offer.files[i].name,
                          size: offer.files[i].size,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => onRespond(accept: false),
                          child: const Text('Decline'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton(
                          onPressed: () => onRespond(accept: true),
                          child: const Text('Accept'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
