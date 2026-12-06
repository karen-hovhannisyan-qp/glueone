import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/glucose.dart';
import '../../core/stats.dart';
import '../../core/theme.dart';

// All charts are drawn left-to-right (time flows rightward) in every language, as on printed AGP reports.

class _Scale {
  _Scale(this.from, this.to, this.yMin, this.yMax, this.rect);
  final DateTime from;
  final DateTime to;
  final double yMin;
  final double yMax;
  final Rect rect;

  double x(DateTime t) {
    final span = to.difference(from).inMilliseconds;
    if (span <= 0) return rect.right;
    return rect.left + t.difference(from).inMilliseconds / span * rect.width;
  }

  double y(num mg) => rect.bottom - ((mg - yMin) / (yMax - yMin)).clamp(0.0, 1.0).toDouble() * rect.height;
}

Color lineColor(GluColors c, GRange r, bool dark) {
  switch (r) {
    case GRange.inRange:
      return c.brand;
    case GRange.high:
      return dark ? c.high : Color.lerp(c.high, c.highText, 0.4)!;
    default:
      return rangeColor(c, r);
  }
}

TextPainter _text(String s, TextStyle style) =>
    TextPainter(text: TextSpan(text: s, style: style), textDirection: TextDirection.ltr, maxLines: 1)..layout();

void _band(Canvas canvas, _Scale s, Targets t, GluColors c) {
  final top = s.y(t.high), bottom = s.y(t.low);
  canvas.drawRect(Rect.fromLTRB(s.rect.left, top, s.rect.right, bottom), Paint()..color = c.band);
  final edge = Paint()
    ..color = c.bandEdge
    ..strokeWidth = 1;
  canvas.drawLine(Offset(s.rect.left, top), Offset(s.rect.right, top), edge);
  canvas.drawLine(Offset(s.rect.left, bottom), Offset(s.rect.right, bottom), edge);
}

void _trace(Canvas canvas, _Scale s, List<GPoint> pts, Targets t, GluColors c, bool dark, double width) {
  final p = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round;
  for (var i = 1; i < pts.length; i++) {
    final a = pts[i - 1], b = pts[i];
    if (b.time.difference(a.time).inMinutes > 10) continue; // gap: don't invent data
    p.color = lineColor(c, t.classify(((a.mgdl + b.mgdl) / 2).round()), dark);
    canvas.drawLine(Offset(s.x(a.time), s.y(a.mgdl)), Offset(s.x(b.time), s.y(b.mgdl)), p);
  }
}

/// Draws a trend arrow centred on [center]; [angle] 0 = steady (pointing right). Fast trends get a double head.
void paintTrendArrow(Canvas canvas, Offset center, double size, double angle, Color color, {bool fast = false}) {
  canvas.save();
  canvas.translate(center.dx, center.dy);
  canvas.rotate(angle);
  final p = Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = size * 0.13
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  final h = size / 2;
  canvas.drawLine(Offset(-h, 0), Offset(h, 0), p);
  void head(double x) {
    canvas.drawPath(
      Path()
        ..moveTo(x - h * 0.6, -h * 0.6)
        ..lineTo(x, 0)
        ..lineTo(x - h * 0.6, h * 0.6),
      p,
    );
  }

  head(h);
  if (fast) head(h * 0.35);
  canvas.restore();
}

class TrendArrow extends StatelessWidget {
  const TrendArrow({super.key, required this.trend, required this.color, this.size = 22});
  final int trend;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final a = Trend.angle(trend);
    if (a == null) return SizedBox(width: size, height: size);
    return CustomPaint(
      size: Size.square(size),
      painter: _ArrowPainter(a, color, Trend.isFast(trend)),
    );
  }
}

class _ArrowPainter extends CustomPainter {
  _ArrowPainter(this.angle, this.color, this.fast);
  final double angle;
  final Color color;
  final bool fast;
  @override
  void paint(Canvas canvas, Size size) =>
      paintTrendArrow(canvas, size.center(Offset.zero), size.width * 0.8, angle, color, fast: fast);
  @override
  bool shouldRepaint(_ArrowPainter old) => old.angle != angle || old.color != color || old.fast != fast;
}

// =====================================================================================================
// Hero: the last 3 hours, with the current value set large at the tip of the trace.

class HeroTrace extends StatelessWidget {
  const HeroTrace({
    super.key,
    required this.points,
    required this.targets,
    required this.valueText,
    required this.unitText,
    required this.valueColor,
    required this.trend,
    required this.hourLabel,
    this.height = 210,
    this.hours = 3,
  });

  final List<GPoint> points;
  final Targets targets;

  /// e.g. "124" or "—".
  final String valueText;
  final String unitText;
  final Color valueColor;
  final int trend;
  final String Function(DateTime) hourLabel;
  final double height;
  final int hours;

  @override
  Widget build(BuildContext context) {
    final c = GluColors.of(context);
    final theme = Theme.of(context);
    return Directionality(
      textDirection: TextDirection.ltr,
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: CustomPaint(
          painter: _HeroPainter(
            points: points,
            now: DateTime.now(),
            hours: hours,
            targets: targets,
            colors: c,
            dark: theme.brightness == Brightness.dark,
            valueText: valueText,
            unitText: unitText,
            valueColor: valueColor,
            trend: trend,
            hourLabel: hourLabel,
            fontFamily: theme.textTheme.bodyMedium?.fontFamily ?? 'Plex',
          ),
        ),
      ),
    );
  }
}

class _HeroPainter extends CustomPainter {
  _HeroPainter({
    required this.points,
    required this.now,
    required this.hours,
    required this.targets,
    required this.colors,
    required this.dark,
    required this.valueText,
    required this.unitText,
    required this.valueColor,
    required this.trend,
    required this.hourLabel,
    required this.fontFamily,
  });

  final List<GPoint> points;
  final DateTime now;
  final int hours;
  final Targets targets;
  final GluColors colors;
  final bool dark;
  final String valueText;
  final String unitText;
  final Color valueColor;
  final int trend;
  final String Function(DateTime) hourLabel;
  final String fontFamily;

  @override
  void paint(Canvas canvas, Size size) {
    final c = colors;
    final traceRight = size.width * 0.58;
    final rect = Rect.fromLTRB(0, 14, traceRight, size.height - 24);
    final from = now.subtract(Duration(hours: hours));
    var lo = 60.0, hi = targets.high + 50.0;
    for (final p in points) {
      lo = math.min(lo, p.mgdl - 12.0);
      hi = math.max(hi, p.mgdl + 18.0);
    }
    final s = _Scale(from, now, math.max(40.0, lo), math.min(400.0, hi), rect);

    _band(canvas, s, targets, c);

    // Hour ticks along the bottom.
    final labelStyle = TextStyle(fontFamily: fontFamily, fontSize: 11, color: c.muted);
    var tick = DateTime(from.year, from.month, from.day, from.hour + 1);
    while (tick.isBefore(now)) {
      final x = s.x(tick);
      final tp = _text(hourLabel(tick), labelStyle);
      if (x - tp.width / 2 > 0 && x + tp.width / 2 < traceRight - 8) tp.paint(canvas, Offset(x - tp.width / 2, size.height - 16));
      canvas.drawLine(Offset(x, rect.bottom), Offset(x, rect.bottom + 4), Paint()..color = c.line);
      tick = tick.add(const Duration(hours: 1));
    }

    _trace(canvas, s, points, targets, c, dark, 2.6);

    // Tip of the trace and the value attached to it.
    double tipY = s.y((targets.low + targets.high) / 2);
    double tipX = traceRight;
    if (points.isNotEmpty && now.difference(points.last.time).inMinutes <= 15) {
      final last = points.last;
      tipX = s.x(last.time);
      tipY = s.y(last.mgdl);
      canvas.drawCircle(Offset(tipX, tipY), 7, Paint()..color = c.surface);
      canvas.drawCircle(Offset(tipX, tipY), 5.5, Paint()..color = valueColor);
    }

    final available = size.width - traceRight - 20;
    final fontSize = math.min(size.height * 0.44, available * 0.52);
    final value = _text(
      valueText,
      TextStyle(fontFamily: fontFamily, fontSize: fontSize, fontWeight: FontWeight.w300, height: 1.0, color: valueColor, letterSpacing: -fontSize * 0.03),
    );
    final unit = _text(unitText, TextStyle(fontFamily: fontFamily, fontSize: 13, color: c.muted));
    final blockH = value.height + 6 + unit.height;
    final top = (tipY - value.height / 2).clamp(4.0, math.max(4.0, size.height - blockH - 4)).toDouble();
    final x = traceRight + 20;

    // Leader from the tip to the number.
    final leader = Paint()
      ..color = valueColor.withAlpha(110)
      ..strokeWidth = 1.2;
    final leaderY = top + value.height / 2;
    for (var lx = tipX + 10; lx < x - 6; lx += 6) {
      canvas.drawLine(Offset(lx, tipY + (leaderY - tipY) * (lx - tipX) / math.max(1, x - tipX)),
          Offset(math.min(lx + 3, x - 6), tipY + (leaderY - tipY) * (math.min(lx + 3, x - 6) - tipX) / math.max(1, x - tipX)), leader);
    }

    value.paint(canvas, Offset(x, top));
    unit.paint(canvas, Offset(x + 2, top + value.height + 6));
    final angle = Trend.angle(trend);
    if (angle != null) {
      final arrowSize = math.max(18.0, fontSize * 0.32);
      paintTrendArrow(canvas, Offset(x + unit.width + 14 + arrowSize / 2, top + value.height + 6 + unit.height / 2), arrowSize, angle,
          valueColor, fast: Trend.isFast(trend));
    }
  }

  @override
  bool shouldRepaint(_HeroPainter old) =>
      old.points != points || old.valueText != valueText || old.valueColor != valueColor || old.trend != trend || old.colors != colors;
}

// =====================================================================================================
// Full chart with scrubbing.

class ChartMarker {
  const ChartMarker(this.time, this.kind);
  final DateTime time;

  /// 'meal' or 'activity'.
  final String kind;
}

class GlucoseChart extends StatefulWidget {
  const GlucoseChart({
    super.key,
    required this.points,
    required this.from,
    required this.to,
    required this.targets,
    required this.units,
    required this.hourLabel,
    required this.timeLabel,
    this.markers = const [],
    this.height = 240,
  });

  final List<GPoint> points;
  final DateTime from;
  final DateTime to;
  final Targets targets;
  final Units units;
  final String Function(DateTime) hourLabel;
  final String Function(DateTime) timeLabel;
  final List<ChartMarker> markers;
  final double height;

  @override
  State<GlucoseChart> createState() => _GlucoseChartState();
}

class _GlucoseChartState extends State<GlucoseChart> {
  double? _scrubX;

  void _scrub(Offset p) => setState(() => _scrubX = p.dx);

  @override
  Widget build(BuildContext context) {
    final c = GluColors.of(context);
    final theme = Theme.of(context);
    return Directionality(
      textDirection: TextDirection.ltr,
      child: GestureDetector(
        onPanDown: (d) => _scrub(d.localPosition),
        onPanUpdate: (d) => _scrub(d.localPosition),
        onPanEnd: (_) => setState(() => _scrubX = null),
        onPanCancel: () => setState(() => _scrubX = null),
        child: SizedBox(
          height: widget.height,
          width: double.infinity,
          child: CustomPaint(
            painter: _ChartPainter(
              w: widget,
              colors: c,
              dark: theme.brightness == Brightness.dark,
              scrubX: _scrubX,
              fontFamily: theme.textTheme.bodyMedium?.fontFamily ?? 'Plex',
            ),
          ),
        ),
      ),
    );
  }
}

class _ChartPainter extends CustomPainter {
  _ChartPainter({required this.w, required this.colors, required this.dark, required this.scrubX, required this.fontFamily});
  final GlucoseChart w;
  final GluColors colors;
  final bool dark;
  final double? scrubX;
  final String fontFamily;

  @override
  void paint(Canvas canvas, Size size) {
    final c = colors;
    final rect = Rect.fromLTRB(0, 10, size.width - 36, size.height - 22);
    var hi = 300.0;
    for (final p in w.points) {
      hi = math.max(hi, p.mgdl + 20.0);
    }
    final s = _Scale(w.from, w.to, 40, math.min(400.0, hi), rect);
    final small = TextStyle(fontFamily: fontFamily, fontSize: 11, color: c.muted);

    _band(canvas, s, w.targets, c);

    // Y labels: only the numbers that mean something (target limits and the top of the scale).
    for (final v in [w.targets.low, w.targets.high, if (s.yMax >= 300) 300]) {
      final tp = _text(w.units.value(v), small.copyWith(color: v == 300 ? c.muted : c.inRangeText));
      tp.paint(canvas, Offset(rect.right + 6, s.y(v) - tp.height / 2));
    }

    // X ticks.
    final spanH = w.to.difference(w.from).inMinutes / 60.0;
    final step = spanH <= 4 ? 1 : spanH <= 8 ? 2 : spanH <= 14 ? 3 : 6;
    var tick = DateTime(w.from.year, w.from.month, w.from.day, w.from.hour);
    while (tick.isBefore(w.from) || tick.hour % step != 0) {
      tick = tick.add(const Duration(hours: 1));
    }
    while (!tick.isAfter(w.to)) {
      final x = s.x(tick);
      canvas.drawLine(Offset(x, rect.top), Offset(x, rect.bottom), Paint()..color = c.line.withAlpha(120));
      final tp = _text(w.hourLabel(tick), small);
      final lx = (x - tp.width / 2).clamp(0.0, math.max(0.0, rect.right - tp.width)).toDouble();
      tp.paint(canvas, Offset(lx, size.height - 16));
      tick = tick.add(Duration(hours: step));
    }

    // Meal / activity markers on the baseline.
    for (final m in w.markers) {
      if (m.time.isBefore(w.from) || m.time.isAfter(w.to)) continue;
      final x = s.x(m.time);
      final color = m.kind == 'meal' ? c.brand : c.inRange;
      canvas.drawLine(Offset(x, rect.top + 8), Offset(x, rect.bottom), Paint()
        ..color = color.withAlpha(60)
        ..strokeWidth = 1);
      canvas.drawCircle(Offset(x, rect.bottom), 4.5, Paint()..color = c.surface);
      canvas.drawCircle(Offset(x, rect.bottom), 3.5, Paint()..color = color);
    }

    _trace(canvas, s, w.points, w.targets, c, dark, 2.2);

    // Scrubbing: nearest point, vertical rule and a value bubble.
    final sx = scrubX;
    if (sx != null && w.points.isNotEmpty) {
      GPoint? best;
      var bestD = double.infinity;
      for (final p in w.points) {
        final d = (s.x(p.time) - sx).abs();
        if (d < bestD) {
          bestD = d;
          best = p;
        }
      }
      if (best != null && bestD < 30) {
        final px = s.x(best.time), py = s.y(best.mgdl);
        canvas.drawLine(Offset(px, rect.top), Offset(px, rect.bottom), Paint()
          ..color = c.ink.withAlpha(90)
          ..strokeWidth = 1);
        final col = lineColor(c, w.targets.classify(best.mgdl), dark);
        canvas.drawCircle(Offset(px, py), 6, Paint()..color = c.surface);
        canvas.drawCircle(Offset(px, py), 4.5, Paint()..color = col);
        final v = _text('${w.units.value(best.mgdl)} ${w.units.label}',
            TextStyle(fontFamily: fontFamily, fontSize: 14, fontWeight: FontWeight.w600, color: c.onBrand));
        final t = _text(w.timeLabel(best.time), TextStyle(fontFamily: fontFamily, fontSize: 11, color: c.onBrand.withAlpha(200)));
        final bw = math.max(v.width, t.width) + 20, bh = v.height + t.height + 14;
        final bx = (px - bw / 2).clamp(0.0, math.max(0.0, size.width - bw)).toDouble();
        final by = py - bh - 14 < 0 ? py + 14 : py - bh - 14;
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(bx, by, bw, bh), const Radius.circular(10)), Paint()..color = c.ink);
        v.paint(canvas, Offset(bx + 10, by + 7));
        t.paint(canvas, Offset(bx + 10, by + 7 + v.height));
      }
    }
  }

  @override
  bool shouldRepaint(_ChartPainter old) => old.w != w || old.scrubX != scrubX || old.colors != colors;
}

// =====================================================================================================
// Time in range bar (5 consensus ranges, bottom-to-top order rendered left-to-right).

class TirBar extends StatelessWidget {
  const TirBar({super.key, required this.stats, this.height = 14});
  final GlucoseStats stats;
  final double height;

  @override
  Widget build(BuildContext context) {
    final c = GluColors.of(context);
    final parts = [
      (stats.veryLow, c.veryLow),
      (stats.low, c.low),
      (stats.inRange, c.inRange),
      (stats.high, c.high),
      (stats.veryHigh, c.veryHigh),
    ];
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(height / 2),
        child: SizedBox(
          height: height,
          child: stats.isEmpty
              ? ColoredBox(color: c.line)
              : Row(children: [
                  for (final (pct, color) in parts)
                    if (pct > 0) Expanded(flex: math.max(1, (pct * 10).round()), child: ColoredBox(color: color)),
                ]),
        ),
      ),
    );
  }
}

// =====================================================================================================
// Ambulatory glucose profile.

class AgpChart extends StatelessWidget {
  const AgpChart({super.key, required this.profile, required this.targets, required this.units, required this.hourLabel, this.height = 220});
  final AgpProfile profile;
  final Targets targets;
  final Units units;
  final String Function(DateTime) hourLabel;
  final double height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Directionality(
      textDirection: TextDirection.ltr,
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: CustomPaint(
          painter: _AgpPainter(this, GluColors.of(context), theme.textTheme.bodyMedium?.fontFamily ?? 'Plex'),
        ),
      ),
    );
  }
}

class _AgpPainter extends CustomPainter {
  _AgpPainter(this.w, this.colors, this.fontFamily);
  final AgpChart w;
  final GluColors colors;
  final String fontFamily;

  @override
  void paint(Canvas canvas, Size size) {
    final c = colors;
    final rect = Rect.fromLTRB(0, 8, size.width - 36, size.height - 22);
    final day = DateTime(2000);
    final s = _Scale(day, day.add(const Duration(days: 1)), 40, 350, rect);
    final small = TextStyle(fontFamily: fontFamily, fontSize: 11, color: c.muted);
    _band(canvas, s, w.targets, c);
    for (final v in [w.targets.low, w.targets.high]) {
      final tp = _text(w.units.value(v), small.copyWith(color: c.inRangeText));
      tp.paint(canvas, Offset(rect.right + 6, s.y(v) - tp.height / 2));
    }
    for (var h = 0; h <= 24; h += 6) {
      final t = day.add(Duration(hours: h));
      final x = s.x(t);
      canvas.drawLine(Offset(x, rect.top), Offset(x, rect.bottom), Paint()..color = c.line.withAlpha(120));
      final tp = _text(w.hourLabel(DateTime(2000, 1, 1, h % 24)), small);
      tp.paint(canvas, Offset((x - tp.width / 2).clamp(0.0, math.max(0.0, rect.right - tp.width)).toDouble(), size.height - 16));
    }

    Path band(double Function(AgpSlot) top, double Function(AgpSlot) bottom) {
      final path = Path();
      final idx = <int>[];
      for (var i = 0; i < 96; i++) {
        if (w.profile.slots[i] != null) idx.add(i);
      }
      if (idx.isEmpty) return path;
      Offset at(int i, double v) => Offset(rect.left + (i + 0.5) / 96 * rect.width, s.y(v));
      path.moveTo(at(idx.first, top(w.profile.slots[idx.first]!)).dx, at(idx.first, top(w.profile.slots[idx.first]!)).dy);
      for (final i in idx) {
        final p = at(i, top(w.profile.slots[i]!));
        path.lineTo(p.dx, p.dy);
      }
      for (final i in idx.reversed) {
        final p = at(i, bottom(w.profile.slots[i]!));
        path.lineTo(p.dx, p.dy);
      }
      path.close();
      return path;
    }

    canvas.drawPath(band((a) => a.p95, (a) => a.p5), Paint()..color = c.brand.withAlpha(34));
    canvas.drawPath(band((a) => a.p75, (a) => a.p25), Paint()..color = c.brand.withAlpha(80));
    final median = Paint()
      ..color = c.brand
      ..strokeWidth = 2.2
      ..style = PaintingStyle.stroke;
    final path = Path();
    var started = false;
    for (var i = 0; i < 96; i++) {
      final a = w.profile.slots[i];
      if (a == null) {
        started = false;
        continue;
      }
      final p = Offset(rect.left + (i + 0.5) / 96 * rect.width, s.y(a.p50));
      if (started) {
        path.lineTo(p.dx, p.dy);
      } else {
        path.moveTo(p.dx, p.dy);
        started = true;
      }
    }
    canvas.drawPath(path, median);
  }

  @override
  bool shouldRepaint(_AgpPainter old) => old.w.profile != w.profile || old.colors != colors;
}

// =====================================================================================================
// Meal response mini-curve.

class MealCurve extends StatelessWidget {
  const MealCurve({super.key, required this.response, required this.meal, required this.targets, this.width = 104, this.height = 44});
  final MealResponse? response;
  final DateTime meal;
  final Targets targets;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Directionality(
      textDirection: TextDirection.ltr,
      child: SizedBox(
        width: width,
        height: height,
        child: CustomPaint(painter: _MealPainter(response, meal, targets, GluColors.of(context), theme.brightness == Brightness.dark)),
      ),
    );
  }
}

class _MealPainter extends CustomPainter {
  _MealPainter(this.r, this.meal, this.targets, this.colors, this.dark);
  final MealResponse? r;
  final DateTime meal;
  final Targets targets;
  final GluColors colors;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final c = colors;
    final rect = Rect.fromLTRB(2, 4, size.width - 2, size.height - 4);
    final resp = r;
    if (resp == null || resp.points.length < 2) {
      canvas.drawLine(Offset(rect.left, rect.center.dy), Offset(rect.right, rect.center.dy), Paint()..color = c.line);
      return;
    }
    var lo = resp.baseline - 10.0, hi = resp.baseline + 70.0;
    for (final p in resp.points) {
      lo = math.min(lo, p.mgdl - 5.0);
      hi = math.max(hi, p.mgdl + 5.0);
    }
    final s = _Scale(meal.subtract(const Duration(minutes: 15)), meal.add(const Duration(hours: 2)), lo, hi, rect);
    final base = Paint()
      ..color = c.muted.withAlpha(120)
      ..strokeWidth = 1;
    for (var x = rect.left; x < rect.right; x += 5) {
      canvas.drawLine(Offset(x, s.y(resp.baseline)), Offset(math.min(x + 2.5, rect.right), s.y(resp.baseline)), base);
    }
    final curveColor = resp.grade == MealGrade.steady
        ? c.inRange
        : resp.grade == MealGrade.moderate
            ? (dark ? c.high : Color.lerp(c.high, c.highText, 0.4)!)
            : c.veryHigh;
    final p = Paint()
      ..color = curveColor
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final path = Path()..moveTo(s.x(resp.points.first.time), s.y(resp.points.first.mgdl));
    for (final pt in resp.points.skip(1)) {
      path.lineTo(s.x(pt.time), s.y(pt.mgdl));
    }
    canvas.drawPath(path, p);
    canvas.drawCircle(Offset(s.x(resp.peakAt), s.y(resp.peak)), 3, Paint()..color = curveColor);
    canvas.drawLine(Offset(s.x(meal), rect.top), Offset(s.x(meal), rect.bottom), Paint()
      ..color = c.brand.withAlpha(70)
      ..strokeWidth = 1);
  }

  @override
  bool shouldRepaint(_MealPainter old) => old.r != r || old.colors != colors;
}
