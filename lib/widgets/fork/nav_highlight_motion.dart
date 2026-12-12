import 'dart:math' as math;

/// The tab pill highlight's slide, in tab slots (tab i spans i to i + 1).
///
/// The edge on the side it heads to leaves at once and the other follows a
/// beat later, so the highlight stretches across the tabs it passes and
/// draws back in as it lands.
class NavHighlightEdges {
  final double left;
  final double right;

  const NavHighlightEdges(this.left, this.right);

  /// Resting on tab [index].
  const NavHighlightEdges.at(int index)
    : left = index * 1.0,
      right = index + 1.0;

  double get center => (left + right) / 2;

  /// The edges at [t] (0 to 1) of a move from [from], which may be mid-slide
  /// when a tap interrupts one, to rest on tab [to].
  static NavHighlightEdges lerp(NavHighlightEdges from, int to, double t) {
    final target = NavHighlightEdges.at(to);
    final lead = navEaseOut(navPart(t, 0, 0.7));
    final trail = navEaseOut(navPart(t, 0.2, 1));
    final rightward = target.center >= from.center;
    final l = rightward ? trail : lead;
    final r = rightward ? lead : trail;
    return NavHighlightEdges(
      from.left + (target.left - from.left) * l,
      from.right + (target.right - from.right) * r,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is NavHighlightEdges && other.left == left && other.right == right;

  @override
  int get hashCode => Object.hash(left, right);

  @override
  String toString() => 'NavHighlightEdges($left, $right)';
}

/// A pick's whole motion, slide and bounce, and the slide's part of it at the
/// start.
const navMotion = Duration(milliseconds: 700);
const navSlide = Duration(milliseconds: 300);

/// How far the slide has got at [t] (0 to 1) of the whole motion.
double navSlidePart(double t) =>
    navPart(t, 0, navSlide.inMilliseconds / navMotion.inMilliseconds);

/// How much of the slide is still to go at [t] (1 to 0), eased: what is left
/// of an offset that melts away over it.
double navSlideLeft(double t) => 1 - navEaseOut(navSlidePart(t));

/// The bounce as the highlight lands: the tab squashes wide and flat, springs
/// back a little tall and narrow, then settles. A gentler `ExpressivePop`,
/// since it moves the whole tab and not just a box round the icon.
class NavBounce {
  final double wide;
  final double tall;

  const NavBounce(this.wide, this.tall);

  static const none = NavBounce(1, 1);

  /// When in a pick's motion the bounce begins: while the slide is still
  /// drawing in, so the two run into each other.
  static const start = 0.25;

  /// The scale at [t] (0 to 1) of a pick's motion. [from] is where an
  /// interrupted bounce had got to, which eases out over the new slide
  /// rather than snapping back; without [swings] that is all there is.
  static NavBounce at(double t, {NavBounce from = none, bool swings = true}) {
    final b = swings ? navPart(t, start, 1) : 0.0;
    final swing = math.sin(2 * math.pi * b) * (1 - b);
    final left = navSlideLeft(t);
    return NavBounce(
      1 + 0.12 * swing + (from.wide - 1) * left,
      1 - 0.1 * swing + (from.tall - 1) * left,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is NavBounce && other.wide == wide && other.tall == tall;

  @override
  int get hashCode => Object.hash(wide, tall);
}

/// [t]'s progress through the part of a motion from [start] to [end].
double navPart(double t, double start, double end) =>
    ((t - start) / (end - start)).clamp(0.0, 1.0);

double navEaseOut(double x) {
  final y = 1 - x;
  return 1 - y * y * y;
}
