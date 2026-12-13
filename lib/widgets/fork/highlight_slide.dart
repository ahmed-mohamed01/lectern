import 'package:flutter/material.dart';

import 'nav_highlight_motion.dart';

/// The colour of the highlight behind a floating bar's picked tab.
Color forkHighlightColor(ThemeData theme) =>
    theme.navigationBarTheme.indicatorColor ??
    theme.colorScheme.secondaryContainer;

/// The most the bounce pushes out each side, so a wide tab's highlight stays
/// inside the bar's gap.
const _maxSwell = 4.0;

/// [rect], the highlight at rest, as [bounce] squashes it.
Rect bouncedRect(Rect rect, NavBounce bounce) {
  double swell(double size, double scale) =>
      (size * (scale - 1) / 2).clamp(-_maxSwell, _maxSwell);
  final dx = swell(rect.width, bounce.wide);
  final dy = swell(rect.height, bounce.tall);
  return Rect.fromLTRB(
    rect.left - dx,
    rect.top - dy,
    rect.right + dx,
    rect.bottom + dy,
  );
}

/// The state of a floating bar's sliding highlight, shared by the nav pill
/// and the switchers: where its edges are and how far its landing bounce has
/// got. Call [slideTo] from didUpdateWidget and repaint on [slide].
mixin HighlightSlide<T extends StatefulWidget>
    on State<T>, SingleTickerProviderStateMixin<T> {
  late final AnimationController slide = AnimationController(
    vsync: this,
    duration: navMotion,
    value: 1,
  );
  NavHighlightEdges? _from;
  NavBounce _bounceFrom = NavBounce.none;

  /// Counts the slides, so a painter can tell a new one from the next frame
  /// of the last.
  int get pick => _pick;
  int _pick = 0;

  /// The highlight's edges, in tab slots, on its way to [index].
  NavHighlightEdges edgesTo(int index) => NavHighlightEdges.lerp(
    _from ?? NavHighlightEdges.at(index),
    index,
    navSlidePart(slide.value),
  );

  NavBounce get bounce => NavBounce.at(slide.value, from: _bounceFrom);

  /// Heads for tab [index] from wherever the slide to [old] had got to. With
  /// no tab picked before there is nothing to slide from, so the highlight
  /// appears in place and only bounces. A tab added or removed shifts every
  /// slot, so then, as with animations off, it jumps.
  void slideTo(
    int index, {
    required int old,
    required int count,
    required int oldCount,
  }) {
    bool valid(int i) => i >= 0 && i < count;
    if (count != oldCount) return _settle();
    if (index == old) return;
    if (!valid(index) || MediaQuery.disableAnimationsOf(context)) {
      return _settle();
    }
    _bounceFrom = valid(old) ? bounce : NavBounce.none;
    _from = valid(old) ? edgesTo(old) : null;
    _pick++;
    slide.forward(from: 0);
  }

  void _settle() {
    _from = null;
    _bounceFrom = NavBounce.none;
    slide.value = 1;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Animations turned off mid-slide.
    if (MediaQuery.disableAnimationsOf(context) && slide.isAnimating) _settle();
  }

  @override
  void dispose() {
    slide.dispose();
    super.dispose();
  }
}

/// Bounces a tab's icon and label each time [active] turns on, in step with
/// the highlight landing behind them. Still with animations off.
class ForkTabBounce extends StatefulWidget {
  final bool active;
  final Widget child;

  const ForkTabBounce({super.key, required this.active, required this.child});

  @override
  State<ForkTabBounce> createState() => _ForkTabBounceState();
}

class _ForkTabBounceState extends State<ForkTabBounce>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: navMotion,
    value: 1,
  );
  NavBounce _from = NavBounce.none;
  bool _swings = true;

  NavBounce get _bounce =>
      NavBounce.at(_controller.value, from: _from, swings: _swings);

  @override
  void didUpdateWidget(ForkTabBounce old) {
    super.didUpdateWidget(old);
    if (widget.active == old.active) return;
    if (!widget.active) {
      // Left before the highlight landed: nothing to bounce for. Left
      // mid-bounce, it settles by itself.
      if (_controller.value < NavBounce.start) _swings = false;
    } else if (!MediaQuery.disableAnimationsOf(context)) {
      _from = _bounce;
      _swings = true;
      _controller.forward(from: 0);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) && _controller.isAnimating) {
      _controller.value = 1;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    builder: (context, child) {
      final b = _bounce;
      return Transform(
        alignment: Alignment.center,
        transform: Matrix4.diagonal3Values(b.wide, b.tall, 1),
        // A swelled tab must not take taps meant for the one beside it.
        transformHitTests: false,
        child: child,
      );
    },
    child: widget.child,
  );
}
