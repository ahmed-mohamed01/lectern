import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../services/native_tab_bar.dart';

export 'sliding_switcher.dart';

/// Fork: the glass every floating bar wears (the tab pill, the pages'
/// switchers, the mini player), in one place so they stay alike. Thick
/// enough that a busy, bright cover grid behind it reads as a hint rather
/// than competing with the bar's labels, with a shadow and a clear edge to
/// lift it off the page on any theme.
abstract final class ForkGlass {
  static final blur = ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20);

  /// A step off the page: paper white in light themes and a lighter grey in
  /// dark ones. On black no shadow shows, so there the glass and its edge
  /// carry the bar alone.
  static Color tint(ColorScheme cs) => Color.alphaBlend(
    _dark(cs)
        ? cs.onSurface.withValues(alpha: 0.2)
        : Colors.white.withValues(alpha: 0.8),
    cs.surface,
  ).withValues(alpha: 0.75);

  static Color edge(ColorScheme cs) => _dark(cs)
      ? cs.onSurface.withValues(alpha: 0.4)
      : cs.outlineVariant.withValues(alpha: 0.8);

  /// A tight shadow that draws the bar's outline on what is under it, and a
  /// wide one below that lifts it. [strength] fades them, 1 being whole.
  static List<BoxShadow> shadow(ColorScheme cs, [double strength = 1]) {
    BoxShadow layer(double alpha, double blur, double drop) => BoxShadow(
      color: cs.shadow.withValues(alpha: alpha * strength),
      blurRadius: blur,
      offset: Offset(0, drop),
    );
    return _dark(cs)
        ? [layer(0.6, 6, 1), layer(0.65, 24, 8)]
        : [layer(0.2, 6, 1), layer(0.28, 24, 8)];
  }

  static bool _dark(ColorScheme cs) => cs.brightness == Brightness.dark;
}

/// A floating bar's shadow, drawn only round the bar: under see-through glass
/// it would show through and dull the bar it is there to lift.
class ForkGlassShadow extends CustomPainter {
  final List<BoxShadow> shadows;

  /// The bar's corners; a stadium by default.
  final double radius;

  const ForkGlassShadow(this.shadows, {this.radius = double.infinity});

  @override
  void paint(Canvas canvas, Size size) {
    final bar = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(math.min(radius, size.shortestSide / 2)),
    );
    canvas.save();
    canvas.clipPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect((Offset.zero & size).inflate(80))
        // Just inside the edge, so no hairline shows between the two.
        ..addRRect(bar.deflate(0.5)),
    );
    for (final s in shadows) {
      canvas.drawRRect(bar.shift(s.offset), s.toPaint());
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(ForkGlassShadow old) =>
      old.radius != radius || !listEquals(old.shadows, shadows);
}

/// Fork: the frosted glass the floating bars wear with Material Expressive
/// on (the tab pill, Library's and Stats' switchers), in place of upstream's
/// near-solid fill: the page blurred behind a [ForkGlass] tint, edge and
/// shadow.
///
/// The switchers' and the mini player's blurs are [grouped]: under the
/// shell's [BackdropGroup] they blur one shared copy of the page instead of
/// each taking its own. The tab pill is not, so the card and switchers that
/// slide away under it show blurred through it rather than vanishing.
class ForkFrostedPill extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final bool grouped;

  /// Whether the bar slides away under the tab pill as that shrinks. Its
  /// shadow then fades on the way, or it would ring the pill and blink out
  /// as the bar stops being drawn.
  final bool tucksAway;

  const ForkFrostedPill({
    super.key,
    this.padding = EdgeInsets.zero,
    this.grouped = true,
    this.tucksAway = true,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final glass = DecoratedBox(
      decoration: ShapeDecoration(
        color: ForkGlass.tint(cs),
        shape: StadiumBorder(side: BorderSide(color: ForkGlass.edge(cs))),
      ),
      child: Padding(padding: padding, child: child),
    );
    final clipped = ClipRRect(
      borderRadius: BorderRadius.circular(100),
      child: grouped
          ? BackdropFilter.grouped(filter: ForkGlass.blur, child: glass)
          : BackdropFilter(filter: ForkGlass.blur, child: glass),
    );
    Widget shadowed(double strength, Widget? child) => CustomPaint(
      painter: ForkGlassShadow(ForkGlass.shadow(cs, strength)),
      child: child,
    );
    if (!tucksAway) return shadowed(1, clipped);
    return ValueListenableBuilder<double>(
      valueListenable: NativeTabBar.pillReveal,
      child: clipped,
      builder: (_, reveal, child) =>
          shadowed(((reveal - 0.02) / 0.28).clamp(0.0, 1.0), child),
    );
  }
}
