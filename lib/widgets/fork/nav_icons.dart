import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'nav_highlight_motion.dart';

/// The nav pill's icons the fork draws itself, so their parts can move when
/// a tab is picked: Home's roof hops and its door opens, Explore's needle
/// swings round, Library's back page slides out and its lines write in,
/// Podcasts' waves ripple out, Stats' bars grow, Settings' gear turns.
enum ForkNavIconKind { home, explore, library, podcasts, stats, settings }

/// The kind drawn for a nav destination's icon, or null for one the fork
/// doesn't draw (it keeps upstream's icon).
ForkNavIconKind? forkNavIconKind(Widget icon) {
  if (icon is! Icon) return null;
  return switch (icon.icon) {
    Icons.home_outlined || Icons.home_rounded => ForkNavIconKind.home,
    Icons.explore_outlined || Icons.explore_rounded => ForkNavIconKind.explore,
    Icons.library_books_outlined ||
    Icons.library_books_rounded => ForkNavIconKind.library,
    Icons.podcasts_outlined ||
    Icons.podcasts_rounded => ForkNavIconKind.podcasts,
    Icons.bar_chart_rounded => ForkNavIconKind.stats,
    Icons.settings_outlined ||
    Icons.settings_rounded => ForkNavIconKind.settings,
    _ => null,
  };
}

/// One drawn nav icon: outlined when not picked, filled when picked, and
/// playing its move once each time it is picked. Still with animations off.
class ForkNavIcon extends StatefulWidget {
  final ForkNavIconKind kind;
  final bool selected;
  final Color color;
  final double size;

  const ForkNavIcon({
    super.key,
    required this.kind,
    required this.selected,
    required this.color,
    this.size = 24,
  });

  @override
  State<ForkNavIcon> createState() => _ForkNavIconState();
}

class _ForkNavIconState extends State<ForkNavIcon>
    with TickerProviderStateMixin {
  late final AnimationController _move = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 800),
    value: 1,
  );
  late final AnimationController _fill = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 150),
    value: widget.selected ? 1 : 0,
  );

  @override
  void didUpdateWidget(ForkNavIcon old) {
    super.didUpdateWidget(old);
    if (old.selected == widget.selected) return;
    final still = MediaQuery.disableAnimationsOf(context);
    if (widget.selected) {
      if (still) {
        _fill.value = 1;
      } else {
        _fill.forward();
        // Picked again before the last move ended, it carries on.
        if (!_move.isAnimating) _move.forward(from: 0);
      }
    } else {
      still ? _fill.value = 0 : _fill.reverse();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Animations turned off mid-move.
    if (MediaQuery.disableAnimationsOf(context) &&
        (_move.isAnimating || _fill.isAnimating)) {
      _move.value = 1;
      _fill.value = widget.selected ? 1 : 0;
    }
  }

  @override
  void dispose() {
    _move.dispose();
    _fill.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: widget.size,
      child: CustomPaint(
        painter: _NavIconPainter(
          kind: widget.kind,
          color: widget.color,
          move: _move,
          fill: _fill,
        ),
      ),
    );
  }
}

class _NavIconPainter extends CustomPainter {
  final ForkNavIconKind kind;
  final Color color;
  final Animation<double> move;
  final Animation<double> fill;

  _NavIconPainter({
    required this.kind,
    required this.color,
    required this.move,
    required this.fill,
  }) : super(repaint: Listenable.merge([move, fill]));

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final t = move.value;
    final f = fill.value;
    // The picked icon's cut-outs (door, needle, page lines, gear hole) are
    // punched through its fill, so a layer keeps them from cutting the bar.
    // Only then: a layer costs on every frame the bar is drawn.
    final layered =
        f > 0 &&
        kind != ForkNavIconKind.podcasts &&
        kind != ForkNavIconKind.stats;
    if (layered) canvas.saveLayer(const Rect.fromLTWH(-4, -4, 32, 32), Paint());
    switch (kind) {
      case ForkNavIconKind.home:
        _home(canvas, t, f);
      case ForkNavIconKind.explore:
        _explore(canvas, t, f);
      case ForkNavIconKind.library:
        _library(canvas, t, f);
      case ForkNavIconKind.podcasts:
        _podcasts(canvas, t, f);
      case ForkNavIconKind.stats:
        _stats(canvas, t);
      case ForkNavIconKind.settings:
        _settings(canvas, t, f);
    }
    if (layered) canvas.restore();
    canvas.restore();
  }

  Paint get _stroke => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  Paint _solid([double alpha = 1]) =>
      Paint()..color = color.withValues(alpha: color.a * alpha);

  /// Paints through what is drawn so far, as much as [amount].
  Paint _cut(double amount, {double? stroke}) {
    final p = Paint()
      ..blendMode = BlendMode.dstOut
      ..color = Colors.black.withValues(alpha: amount);
    if (stroke != null) {
      p
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round;
    }
    return p;
  }

  // Home: the roof hops up and lands with a little bounce, the walls reaching
  // up after it so the house never splits, while the door grows into place.
  void _home(Canvas canvas, double t, double f) {
    final double hop =
        -3 *
        math.sin(2 * math.pi * navPart(t, 0, 0.8)) *
        math.pow(1 - navPart(t, 0, 0.8), 1.5);
    final wallTop = 11 + math.min<double>(hop, 0);
    final walls = Path()
      ..moveTo(5, wallTop)
      ..lineTo(5, 19)
      ..quadraticBezierTo(5, 20, 6, 20)
      ..lineTo(18, 20)
      ..quadraticBezierTo(19, 20, 19, 19)
      ..lineTo(19, wallTop);
    final roof = Path()
      ..moveTo(3, 12 + hop)
      ..lineTo(12, 4 + hop)
      ..lineTo(21, 12 + hop);
    if (f > 0) {
      // One shape, so no seam shows between roof and walls.
      canvas.drawPath(
        Path()
          ..moveTo(4.2, 11.6 + hop)
          ..lineTo(12, 4.6 + hop)
          ..lineTo(19.8, 11.6 + hop)
          ..lineTo(19, 11.6 + hop)
          ..lineTo(19, 20)
          ..lineTo(5, 20)
          ..lineTo(5, 11.6 + hop)
          ..close(),
        _solid(f),
      );
    }
    canvas.drawPath(walls, _stroke);
    canvas.drawPath(roof, _stroke);
    final door = 6 * _easeOutBack(navPart(t, 0.25, 1));
    final doorRect = Rect.fromLTRB(10, 20 - door, 14, 20);
    if (door > 0.1) {
      canvas.drawRect(doorRect, _cut(f));
      if (f < 1) {
        canvas.drawPath(
          Path()
            ..moveTo(10, 20)
            ..lineTo(10, 20 - door)
            ..lineTo(14, 20 - door)
            ..lineTo(14, 20),
          _stroke..color = color.withValues(alpha: color.a * (1 - f)),
        );
      }
    }
  }

  // Explore: the needle swings most of a turn and settles past its mark.
  void _explore(Canvas canvas, double t, double f) {
    const c = Offset(12, 12);
    if (f > 0) canvas.drawCircle(c, 9, _solid(f));
    canvas.drawCircle(c, 9, _stroke);
    final turn = (1 - _easeOutBack(t, 1.4)) * -1.5 * math.pi;
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(turn);
    final needle = Path()
      ..moveTo(4, -4)
      ..lineTo(1.4, 1.4)
      ..lineTo(-4, 4)
      ..lineTo(-1.4, -1.4)
      ..close();
    canvas.drawPath(needle, _solid(1 - f));
    canvas.drawPath(needle, _cut(f));
    canvas.restore();
  }

  // Library: the back page slides out from under the front one and the
  // front page's lines write in one after another.
  void _library(Canvas canvas, double t, double f) {
    final slide = 1 - _easeOutBack(navPart(t, 0, 0.7), 2);
    final back = Path()
      ..moveTo(4 + 3 * slide, 7 - 3 * slide)
      ..lineTo(4 + 3 * slide, 19 - 3 * slide)
      ..quadraticBezierTo(
        4 + 3 * slide,
        20 - 3 * slide,
        5 + 3 * slide,
        20 - 3 * slide,
      )
      ..lineTo(17 + 3 * slide, 20 - 3 * slide);
    canvas.drawPath(back, _stroke);
    final front = RRect.fromLTRBR(8, 3, 21, 16, const Radius.circular(1.5));
    if (f > 0) canvas.drawRRect(front, _solid(f));
    canvas.drawRRect(front, _stroke);
    const lines = [(7.0, 18.0), (10.0, 18.0), (13.0, 15.0)];
    for (var i = 0; i < lines.length; i++) {
      final grow = navEaseOut(navPart(t, 0.2 + i * 0.12, 0.6 + i * 0.12));
      if (grow <= 0) continue;
      final (y, end) = lines[i];
      final a = Offset(11, y);
      final b = Offset(11 + (end - 11) * grow, y);
      canvas.drawLine(
        a,
        b,
        Paint()
          ..color = color.withValues(alpha: color.a * (1 - f))
          ..strokeWidth = 1.6
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawLine(a, b, _cut(f, stroke: 1.6));
    }
  }

  // Podcasts: the waves ripple out from the dot, the near pair first.
  void _podcasts(Canvas canvas, double t, double f) {
    const c = Offset(12, 12);
    canvas.drawCircle(c, 2 + 0.6 * f, _solid());
    for (final (r, start, end) in const [(5.0, 0.0, 0.55), (9.0, 0.2, 0.75)]) {
      final p = navPart(t, start, end);
      final rr = r * (0.55 + 0.45 * _easeOutBack(p, 2));
      final paint = _stroke
        ..strokeWidth = 2 + 0.4 * f
        ..color = color.withValues(alpha: color.a * navEaseOut(p));
      final box = Rect.fromCircle(center: c, radius: rr);
      canvas.drawArc(box, -math.pi / 4, math.pi / 2, false, paint);
      canvas.drawArc(box, math.pi * 3 / 4, math.pi / 2, false, paint);
    }
  }

  // Stats: the bars grow up from the base one after another, overshooting a
  // touch.
  void _stats(Canvas canvas, double t) {
    const bars = [(4.0, 13.0), (10.0, 4.0), (16.0, 9.0)];
    for (var i = 0; i < bars.length; i++) {
      final (x, top) = bars[i];
      final grow = _easeOutBack(navPart(t, i * 0.15, 0.55 + i * 0.15), 1.8);
      final y = 20 - (20 - top) * grow;
      if (y >= 19.9) continue;
      canvas.drawRRect(
        RRect.fromLTRBR(x, y, x + 4, 20, const Radius.circular(2)),
        _solid(),
      );
    }
  }

  // Settings: the gear makes a quarter turn and settles past its mark.
  void _settings(Canvas canvas, double t, double f) {
    const c = Offset(12, 12);
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate((1 - _easeOutBack(t, 2)) * -math.pi / 2);
    final gear = Path();
    const teeth = 8;
    for (var i = 0; i < teeth; i++) {
      final a = i * 2 * math.pi / teeth;
      Offset at(double r, double d) => Offset(
        r * math.cos(a + d * math.pi / 180),
        r * math.sin(a + d * math.pi / 180),
      );
      final p0 = at(7.4, -15);
      if (i == 0) {
        gear.moveTo(p0.dx, p0.dy);
      } else {
        gear.lineTo(p0.dx, p0.dy);
      }
      for (final p in [at(9.8, -9), at(9.8, 9), at(7.4, 15)]) {
        gear.lineTo(p.dx, p.dy);
      }
    }
    gear.close();
    if (f > 0) canvas.drawPath(gear, _solid(f));
    canvas.drawPath(gear, _stroke);
    canvas.drawCircle(Offset.zero, 3, _cut(f));
    canvas.drawCircle(
      Offset.zero,
      3,
      _stroke..color = color.withValues(alpha: color.a * (1 - f)),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_NavIconPainter old) =>
      old.kind != kind ||
      old.color != color ||
      old.move != move ||
      old.fill != fill;
}

/// Overshoots its end a little and settles back, as Curves.easeOutBack.
double _easeOutBack(double x, [double s = 1.7]) {
  final y = x - 1;
  return 1 + (s + 1) * y * y * y + s * y * y;
}
