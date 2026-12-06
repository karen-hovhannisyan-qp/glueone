import 'package:flutter/material.dart';
import 'package:gluone_sdk/gluone_sdk.dart';

import '../../app.dart';
import '../../core/format.dart';
import '../../core/glucose.dart';
import '../../core/theme.dart';
import '../../l10n/strings.dart';

extension AppContext on BuildContext {
  S get s => S.of(this);
  GluColors get c => GluColors.of(this);
  TextTheme get text => Theme.of(this).textTheme;
  AppScope get app => AppScope.of(this);
  Fmt get fmt => Fmt(app.settings.language, use24h: app.settings.use24h);
  Units get units => app.settings.units;
  Targets get targets => app.settings.targets;
}

/// A titled block. Sections are separated by space and a hairline, not by shadowed cards.
class Section extends StatelessWidget {
  const Section({super.key, this.title, this.trailing, required this.child, this.padding = const EdgeInsets.fromLTRB(20, 20, 20, 20)});
  final String? title;
  final Widget? trailing;
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(children: [
                Expanded(child: Text(title!, style: context.text.titleMedium)),
                if (trailing != null) trailing!,
              ]),
            ),
          child,
        ],
      ),
    );
  }
}

/// White surface with a hairline border. Radius depends on role: 20 for panels, 14 for rows.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.padding = const EdgeInsets.all(18), this.radius = 20, this.onTap, this.color});
  final Widget child;
  final EdgeInsets padding;
  final double radius;
  final VoidCallback? onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final body = Padding(padding: padding, child: child);
    return Material(
      color: color ?? c.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius), side: BorderSide(color: c.line)),
      clipBehavior: Clip.antiAlias,
      child: onTap == null ? body : InkWell(onTap: onTap, child: body),
    );
  }
}

/// A number with a label under it.
class Stat extends StatelessWidget {
  const Stat({super.key, required this.value, required this.label, this.color, this.suffix});
  final String value;
  final String label;
  final String? suffix;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text.rich(
          TextSpan(children: [
            TextSpan(text: value, style: context.text.headlineSmall?.copyWith(color: color, fontWeight: FontWeight.w400)),
            if (suffix != null) TextSpan(text: ' $suffix', style: context.text.labelSmall),
          ]),
          textDirection: TextDirection.ltr,
        ),
        const SizedBox(height: 2),
        Text(label, style: context.text.labelSmall),
      ],
    );
  }
}

/// Connection state as a coloured dot + short text.
class LinkStatus extends StatelessWidget {
  const LinkStatus({super.key, required this.state, this.compact = false});
  final CgmLinkState state;
  final bool compact;

  static (String, Color Function(GluColors)) describe(CgmLinkState s) {
    switch (s) {
      case CgmLinkState.connected:
        return ('link_connected', (c) => c.inRangeText);
      case CgmLinkState.syncing:
        return ('link_syncing', (c) => c.inRangeText);
      case CgmLinkState.handshake:
      case CgmLinkState.connecting:
        return ('link_connecting', (c) => c.brand);
      case CgmLinkState.searching:
      case CgmLinkState.disconnected:
        return ('link_searching', (c) => c.highText);
      case CgmLinkState.bluetoothOff:
        return ('link_bt_off', (c) => c.lowText);
      case CgmLinkState.permissionMissing:
        return ('link_permission', (c) => c.lowText);
      case CgmLinkState.noSensor:
        return ('link_no_sensor', (c) => c.muted);
    }
  }

  @override
  Widget build(BuildContext context) {
    final (key, color) = describe(state);
    final col = color(context.c);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(width: 8, height: 8, decoration: BoxDecoration(color: col, shape: BoxShape.circle)),
      const SizedBox(width: 8),
      Text(context.s.t(key), style: (compact ? context.text.labelSmall : context.text.labelMedium)?.copyWith(color: col)),
    ]);
  }
}

/// Inline message strip for warnings and next steps (e.g. Bluetooth off).
class Notice extends StatelessWidget {
  const Notice({super.key, required this.text, this.action, this.onAction, this.tone = NoticeTone.info, this.icon});
  final String text;
  final String? action;
  final VoidCallback? onAction;
  final NoticeTone tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final fg = switch (tone) { NoticeTone.info => c.brand, NoticeTone.warn => c.highText, NoticeTone.danger => c.low };
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      decoration: BoxDecoration(color: fg.withAlpha(20), borderRadius: BorderRadius.circular(14)),
      child: Row(children: [
        Icon(icon ?? Icons.info_outline, size: 20, color: fg),
        const SizedBox(width: 12),
        Expanded(child: Text(text, style: context.text.bodyMedium?.copyWith(color: c.ink))),
        if (action != null) TextButton(onPressed: onAction, child: Text(action!)),
      ]),
    );
  }
}

enum NoticeTone { info, warn, danger }

/// "3 min ago" / "just now".
String agoText(BuildContext context, DateTime t) {
  final m = DateTime.now().difference(t).inMinutes;
  if (m < 1) return context.s.t('just_now');
  if (m < 60) return context.s.t('min_ago', {'m': m});
  final h = m ~/ 60;
  if (h < 24) return context.s.t('hours_ago', {'h': h});
  return context.fmt.day(t);
}

/// "9 d 4 h" remaining.
String durationText(BuildContext context, Duration d) {
  if (d.isNegative) return context.s.t('duration_dh', {'d': 0, 'h': 0});
  if (d.inHours < 1) return context.s.t('duration_m', {'m': d.inMinutes});
  if (d.inDays < 1) return context.s.t('duration_hm', {'h': d.inHours, 'm': d.inMinutes % 60});
  return context.s.t('duration_dh', {'d': d.inDays, 'h': d.inHours % 24});
}
