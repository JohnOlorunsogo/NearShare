import 'package:flutter/material.dart';

import '../../../core/engine/engine_models.dart';
import '../../../core/ui/app_components.dart';
import '../../../core/ui/app_icons.dart';
import '../../../core/ui/app_motion.dart';
import '../../../core/ui/app_typography.dart';
import '../../../core/ui/prism_tokens.dart';

/// Enterprise modal bottom sheet presented when a nearby peer offers files.
class IncomingOfferSheet extends StatelessWidget {
  /// Creates an [IncomingOfferSheet].
  const IncomingOfferSheet({
    required this.offer,
    required this.onRespond,
    super.key,
  });

  /// Metadata describing the sender and offered files.
  final IncomingOffer offer;

  /// Callback invoked when the user accepts or declines the offer.
  final void Function({required bool accept}) onRespond;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final prism = context.prism;
    final noun = offer.files.length == 1 ? 'file' : 'files';

    return SafeArea(
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: FadeSlideEntrance(
            offsetY: 16,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 12, 22, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(
                        color: prism.borderStrong,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: prism.brandSoft,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: prism.brand.withValues(alpha: 0.3),
                          ),
                        ),
                        child: const PrismLottie(
                          assetPath: AppAssets.animTransferBeam,
                          width: 46,
                          height: 24,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'INCOMING PAYLOAD',
                              style: AppTypography.overline(prism.inkMuted),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${offer.peerName} wants to share',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: prism.inkPrimary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${offer.files.length} $noun • '
                              '${formatBytes(offer.totalBytes)}',
                              style: AppTypography.mono(
                                color: prism.inkSecondary,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (offer.peerTrusted)
                        AnimatedStatusPill(
                          label: 'Trusted',
                          icon: AppIcons.trusted,
                          backgroundColor: prism.signalTrustSoft,
                          foregroundColor: prism.signalTrust,
                        ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 230),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: prism.surface2,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: prism.borderSubtle),
                      ),
                      child: ListView.separated(
                        shrinkWrap: true,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        itemCount: offer.files.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (context, index) {
                          final file = offer.files[index];
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Row(
                              children: [
                                DuotoneSvgBadge.forFileName(
                                  file.name,
                                  size: 36,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    file.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13.5,
                                      color: prism.inkPrimary,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Text(
                                  formatBytes(file.size),
                                  style: AppTypography.mono(
                                    color: prism.inkMuted,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () {
                            Navigator.of(context).pop();
                            onRespond(accept: false);
                          },
                          child: const Text('Decline'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: () {
                            Navigator.of(context).pop();
                            onRespond(accept: true);
                          },
                          icon: const Icon(AppIcons.check, size: 17),
                          label: const Text('Accept'),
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
