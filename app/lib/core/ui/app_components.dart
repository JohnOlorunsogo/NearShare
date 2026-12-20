import 'package:flutter/material.dart';

import 'app_motion.dart';

/// Compact semantic pill displaying an icon and label with animated state
/// transitions.
class AnimatedStatusPill extends StatelessWidget {
  /// Creates an [AnimatedStatusPill].
  const AnimatedStatusPill({
    required this.label,
    required this.icon,
    required this.backgroundColor,
    required this.foregroundColor,
    super.key,
  });

  /// Visible status text.
  final String label;

  /// Supporting status icon so meaning is never conveyed by color alone.
  final IconData icon;

  /// Pill container fill color.
  final Color backgroundColor;

  /// Icon and text foreground color.
  final Color foregroundColor;

  @override
  Widget build(BuildContext context) {
    final duration = AppMotion.duration(context, AppMotion.fast);
    return AnimatedContainer(
      duration: duration,
      curve: AppMotion.enterCurve,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(999),
      ),
      child: AnimatedSwitcher(
        duration: duration,
        switchInCurve: AppMotion.enterCurve,
        switchOutCurve: AppMotion.exitCurve,
        child: Row(
          key: ValueKey<String>(label),
          mainAxisSize: MainAxisSize.min,
          children: [
            ExcludeSemantics(
              child: Icon(icon, size: 14, color: foregroundColor),
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: foregroundColor,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Minimalist empty-state card with an animated focal badge, headline,
/// supporting description, and optional primary action.
class EmptyStateView extends StatelessWidget {
  /// Creates an [EmptyStateView].
  const EmptyStateView({
    required this.icon,
    required this.title,
    required this.description,
    this.action,
    this.useRadar = false,
    this.pulseTrigger = 0,
    super.key,
  });

  /// Vector icon representing the empty state.
  final IconData icon;

  /// Primary concise headline.
  final String title;

  /// Helpful plain-language explanation.
  final String description;

  /// Optional call-to-action widget below [description].
  final Widget? action;

  /// Whether to render [RadarPulseAvatar] around [icon].
  final bool useRadar;

  /// Pulse trigger passed to [RadarPulseAvatar] when [useRadar] is true.
  final int pulseTrigger;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return FadeSlideEntrance(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (useRadar)
                    RadarPulseAvatar(
                      icon: icon,
                      radius: 28,
                      pulseTrigger: pulseTrigger,
                    )
                  else
                    Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: scheme.primaryContainer.withValues(alpha: 0.65),
                      ),
                      child: ExcludeSemantics(
                        child: Icon(
                          icon,
                          size: 26,
                          color: scheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                  const SizedBox(height: 16),
                  Text(
                    title,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    description,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                      height: 1.45,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  if (action != null) ...[const SizedBox(height: 20), action!],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Clean section header with an optional trailing badge or action button.
class SectionHeader extends StatelessWidget {
  /// Creates a [SectionHeader].
  const SectionHeader({required this.title, this.trailing, super.key});

  /// Section title text.
  final String title;

  /// Optional widget aligned to the trailing edge.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: 0.1,
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}
