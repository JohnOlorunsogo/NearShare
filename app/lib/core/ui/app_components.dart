import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../engine/engine_models.dart' show formatBytes;
import 'app_colors.dart';
import 'app_icons.dart';
import 'app_layout.dart';
import 'app_motion.dart';
import 'app_typography.dart';

/// A tonal surface that groups related content.
class Panel extends StatelessWidget {
  const Panel({
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.color,
    this.radius = AppRadius.panel,
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color ?? context.colors.surface,
      borderRadius: BorderRadius.circular(radius),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding, child: child),
    );
  }
}

/// Section heading with an optional trailing control.
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.title, {this.trailing, super.key});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// A small status label. Always carries an icon so colour is never the only cue.
class StatusTag extends StatelessWidget {
  const StatusTag({
    required this.label,
    required this.icon,
    required this.color,
    required this.background,
    super.key,
  });

  StatusTag.trusted(BuildContext context, {super.key})
    : label = 'Trusted',
      icon = AppIcons.trusted,
      color = context.colors.trust,
      background = context.colors.trustSoft;

  final String label;
  final IconData icon;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: background,
        shape: const StadiumBorder(),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 10, 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExcludeSemantics(child: Icon(icon, size: 13, color: color)),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium
                    ?.copyWith(color: color),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A round tinted holder for an icon.
class IconDisc extends StatelessWidget {
  const IconDisc({
    required this.child,
    required this.background,
    this.border,
    this.size = 44,
    super.key,
  });

  /// An arrow showing which way files moved, in the sender's colour.
  IconDisc.direction(
    BuildContext context, {
    required bool isSend,
    this.size = 44,
    super.key,
  }) : background = context.colors.softForDirection(isSend: isSend),
       border = null,
       child = Icon(
         isSend ? AppIcons.send : AppIcons.receive,
         size: size * 0.44,
         color: context.colors.forDirection(isSend: isSend),
       );

  final Widget child;
  final Color background;
  final Color? border;
  final double size;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: background,
          border: border == null ? null : Border.all(color: border!, width: 2),
        ),
        child: child,
      ),
    );
  }
}

@immutable
class TabOption<T> {
  const TabOption({
    required this.value,
    required this.label,
    required this.icon,
  });

  final T value;
  final String label;
  final IconData icon;
}

/// A segmented switch with a sliding thumb.
class SlidingTabs<T> extends StatelessWidget {
  const SlidingTabs({
    required this.options,
    required this.selected,
    required this.onChanged,
    super.key,
  });

  final List<TabOption<T>> options;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final index = math.max(0, options.indexWhere((o) => o.value == selected));
    final x = options.length == 1 ? 0.0 : index / (options.length - 1) * 2 - 1;

    return Material(
      color: c.surface,
      shape: const StadiumBorder(),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Stack(
          children: [
            Positioned.fill(
              child: AnimatedAlign(
                alignment: AlignmentDirectional(x, 0),
                duration: AppMotion.duration(context, AppMotion.medium),
                curve: AppMotion.enterCurve,
                child: FractionallySizedBox(
                  widthFactor: 1 / options.length,
                  heightFactor: 1,
                  child: DecoratedBox(
                    decoration: ShapeDecoration(
                      color: c.selfSoft,
                      shape: const StadiumBorder(),
                    ),
                  ),
                ),
              ),
            ),
            Row(
              children: [
                for (final option in options)
                  Expanded(
                    child: Semantics(
                      button: true,
                      selected: option.value == selected,
                      child: InkWell(
                        onTap: () => onChanged(option.value),
                        customBorder: const StadiumBorder(),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 48),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                ExcludeSemantics(
                                  child: Icon(
                                    option.icon,
                                    size: 16,
                                    color: option.value == selected
                                        ? c.self
                                        : c.inkMuted,
                                  ),
                                ),
                                const SizedBox(width: 7),
                                Flexible(
                                  child: Text(
                                    option.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelLarge
                                        ?.copyWith(
                                          color: option.value == selected
                                              ? c.ink
                                              : c.inkMuted,
                                        ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A six-digit code split into two groups of three, large enough to read out
/// or compare across a table. Shrinks to fit rather than wrapping.
class CodeDigits extends StatelessWidget {
  const CodeDigits({
    required this.code,
    this.semanticPrefix = 'Security code',
    super.key,
  });

  /// The code as formatted by the engine, e.g. `482 910`.
  final String code;
  final String semanticPrefix;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final digits = code.replaceAll(RegExp(r'\s'), '').split('');
    final half = digits.length ~/ 2;

    return Semantics(
      // Spaces make screen readers say each digit.
      label: '$semanticPrefix ${digits.join(' ')}',
      child: ExcludeSemantics(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < digits.length; i++) ...[
                if (i == half) const SizedBox(width: 18),
                Container(
                  width: 46,
                  height: 60,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: c.raised,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    digits[i],
                    textScaler: TextScaler.noScaling,
                    style: AppTypography.mono(
                      color: c.ink,
                      fontSize: 30,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Speed over the life of a transfer. Draws nothing until there are two samples.
class SpeedTrace extends StatelessWidget {
  const SpeedTrace({
    required this.samples,
    required this.color,
    this.height = 36,
    super.key,
  });

  final List<double> samples;
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: CustomPaint(
          painter: _TracePainter(samples: samples, color: color),
        ),
      ),
    );
  }
}

class _TracePainter extends CustomPainter {
  const _TracePainter({required this.samples, required this.color});

  final List<double> samples;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (samples.length < 2) return;
    final top = math.max(samples.reduce(math.max) * 1.1, 1);
    final step = size.width / (samples.length - 1);
    double y(int i) => size.height * (1 - samples[i] / top).clamp(0.03, 0.97);

    final line = Path()..moveTo(0, y(0));
    for (var i = 1; i < samples.length; i++) {
      final mid = (i - 0.5) * step;
      line.cubicTo(mid, y(i - 1), mid, y(i), i * step, y(i));
    }
    final area = Path.from(line)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();

    canvas
      ..drawPath(
        area,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [color.withValues(alpha: 0.22), color.withValues(alpha: 0)],
          ).createShader(Offset.zero & size),
      )
      ..drawPath(
        line,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round,
      );
  }

  @override
  bool shouldRepaint(covariant _TracePainter old) =>
      old.samples != samples || old.color != color;
}

/// Explains an empty screen and offers the next step.
class EmptyState extends StatelessWidget {
  const EmptyState({
    required this.illustration,
    required this.title,
    required this.description,
    this.action,
    super.key,
  });

  final String illustration;
  final String title;
  final String description;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Column(
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: AspectRatio(
              aspectRatio: 320 / 200,
              child: ThemedSvg(illustration),
            ),
          ),
          const SizedBox(height: 20),
          Text(title, style: text.titleLarge, textAlign: TextAlign.center),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Text(
              description,
              style: text.bodyMedium,
              textAlign: TextAlign.center,
            ),
          ),
          if (action != null) ...[const SizedBox(height: 22), action!],
        ],
      ),
    );
  }
}

/// An error with what to do about it.
class ErrorNotice extends StatelessWidget {
  const ErrorNotice({
    required this.message,
    this.actionLabel,
    this.onAction,
    super.key,
  });

  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Semantics(
      liveRegion: true,
      child: Panel(
        color: c.dangerSoft,
        radius: AppRadius.row,
        padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              ExcludeSemantics(
                child: Icon(AppIcons.error, size: 18, color: c.danger),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  message,
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(color: c.ink),
                ),
              ),
              if (onAction != null)
                TextButton(
                  onPressed: onAction,
                  style: TextButton.styleFrom(foregroundColor: c.danger),
                  child: Text(actionLabel ?? 'Dismiss'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shows a short confirmation, replacing any that is still on screen.
void showNotice(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// Asks before something that cannot be undone. Returns whether to go ahead.
Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
}) async {
  final agreed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(action),
        ),
      ],
    ),
  );
  return agreed ?? false;
}

/// Turns an engine or platform error into something a person can act on.
String describeError(Object error) {
  final raw = error.toString();
  final lower = raw.toLowerCase();
  bool has(String s) => lower.contains(s);

  if (has('expired')) return 'That code has expired. Ask for a new one.';
  if (has('sasmismatch') ||
      has('max attempts') ||
      has('pin mismatch') ||
      has('sas verification')) {
    return "The codes didn't match. Check the digits, or start again with a "
        'new code.';
  }
  if (has('nobody confirmed the codes')) {
    return 'Nobody confirmed the codes in time. Send again to get new ones.';
  }
  if (has(': busy') || has('too many code prompts')) {
    return 'The other device is busy with other requests. Try again in a '
        'moment.';
  }
  if (has(': ioerror')) {
    return "The other device couldn't read or save a file. Check its free "
        'space and try again.';
  }
  if (has('changed while sending')) {
    return 'A file changed while it was being sent. Send it again.';
  }
  if (has('cannot be resumed')) {
    return "This transfer can't be resumed. Send the files again.";
  }
  if (has('too many files') || has('file list too long')) {
    return 'That is too many files for one transfer. Send fewer at once.';
  }
  if (has('exactly 6 digits')) return 'Enter all 6 digits of the PIN.';
  if (has('host:port')) {
    return 'Enter the address as shown on the other device, '
        'for example 192.168.1.42:52188.';
  }
  if (has('invalid scheme') || has('pairing uri') || has('base64url')) {
    return "That isn't a complete Near Share link. Copy it again from the "
        'other device.';
  }
  if (has('does not match public key') || has('cbor codec')) {
    return "That pairing link isn't valid. Ask for a new one.";
  }
  if (has('public key mismatch')) {
    return "This device's identity doesn't match the one you paired with. "
        'Pair again to continue.';
  }
  if (has('open_failed')) {
    return "A file couldn't be opened. It may have been moved or deleted. "
        'Remove it and add it again.';
  }
  if (has('peer not found')) return 'That device is no longer nearby.';
  if (has('storage')) return 'The receiving device is out of space.';
  if (has('hash verification') || has('hashmismatch')) {
    return 'A file was damaged on the way and was not saved. Send it again.';
  }
  if (has('rejected by peer')) return 'The other device declined.';
  if (has('transfer cancelled')) return 'Cancelled before it finished.';
  if (has('no files to send')) return 'There are no files in that selection.';
  if (has('has not been started')) {
    return 'Near Share is still starting. Try again in a moment.';
  }
  if (has('timed out') || has('handshake') || has('no reachable')) {
    return "Couldn't reach the other device. Check that both are on the same "
        'network and Near Share is open.';
  }
  if (has('transport error')) {
    return 'The connection was lost before it finished.';
  }
  final cleaned = raw
      .replaceFirst(
        RegExp(r'^(AnyhowException|PlatformException|Exception|FrbException)'),
        '',
      )
      .replaceAll(RegExp(r'^[:(\s]+|[)\s]+$'), '')
      .split('\n')
      .first;
  return cleaned.isEmpty ? 'Something went wrong. Try again.' : cleaned;
}

/// One file in a list: type icon, name, and an optional size or action.
class FileRow extends StatelessWidget {
  const FileRow({
    required this.name,
    this.icon,
    this.size,
    this.trailing,
    super.key,
  });

  final String name;

  /// Overrides the icon chosen from the file extension.
  final String? icon;
  final int? size;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 6, trailing == null ? 16 : 4, 6),
      child: Row(
        children: [
          ThemedSvg(
            icon ?? AppAssets.fileSvgForName(name),
            width: 26,
            height: 26,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: text.titleSmall,
            ),
          ),
          if (size != null) ...[
            const SizedBox(width: 12),
            Text(formatBytes(size!), style: text.bodySmall),
          ],
          ?trailing,
        ],
      ),
    );
  }
}

/// Placeholder while a list loads.
class LoadingBlock extends StatelessWidget {
  const LoadingBlock({super.key});

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.symmetric(vertical: 80),
    child: Center(child: CircularProgressIndicator()),
  );
}
