import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'back_gesture.dart';
import 'held_insets.dart';
import 'motion.dart';

export 'reader_opening.dart' show ForkOpeningScreen, forkOpeningCover;

/// The button under the last tap, so a book opened by it can grow out of
/// that button and close back into it.
///
/// The binding hands over every pointer down's hit test (see
/// [ForkHapticsBinding]), so finding the button costs one walk up the path
/// the tap already took.
abstract final class ForkTapOrigin {
  static WeakReference<RenderBox>? _button;
  static double _radius = 12;
  static DateTime _when = DateTime(0);

  static void note(HitTestResult result) {
    _button = null;
    for (final entry in result.path) {
      final target = entry.target;
      final radius = _shapeRadius(target);
      if (radius == null) continue;
      final box = target as RenderBox;
      if (!box.hasSize || box.size.width < 24 || box.size.height < 24) continue;
      _button = WeakReference(box);
      _radius = radius;
      _when = DateTime.now();
      return;
    }
  }

  /// The corner of a button's shape, or null when [target] is not one.
  static double? _shapeRadius(HitTestTarget target) {
    BorderRadiusGeometry? corners;
    if (target is RenderPhysicalShape) {
      final clipper = target.clipper;
      if (clipper is ShapeBorderClipper) {
        final shape = clipper.shape;
        if (shape is RoundedRectangleBorder) corners = shape.borderRadius;
        if (shape is StadiumBorder) return 999;
      }
      return corners?.resolve(TextDirection.ltr).topLeft.x ?? 0;
    }
    if (target is RenderPhysicalModel) {
      return target.borderRadius?.resolve(TextDirection.ltr).topLeft.x ?? 0;
    }
    if (target is RenderClipRRect) {
      return target.borderRadius.resolve(TextDirection.ltr).topLeft.x;
    }
    // The cards' wide buttons are a rounded Container.
    if (target is RenderDecoratedBox) {
      final decoration = target.decoration;
      if (decoration is BoxDecoration && decoration.borderRadius != null) {
        return decoration.borderRadius!.resolve(TextDirection.ltr).topLeft.x;
      }
      return null;
    }
    // A plain icon button has no shape of
    // its own, only its touch target, marked as a button for screen readers.
    if (target is RenderSemanticsAnnotations &&
        target.properties.button == true) {
      return 12;
    }
    return null;
  }

  /// The tapped button if the tap was recent and the button is still on
  /// screen (a menu item has gone with its menu).
  static (RenderBox, double)? recent() {
    final box = _button?.target;
    if (box == null ||
        DateTime.now().difference(_when) > const Duration(seconds: 8) ||
        !box.attached ||
        !box.hasSize) {
      return null;
    }
    return (box, _radius);
  }
}

/// The global rect of [box], or null once it has left the screen.
Rect? _rectOf(RenderBox box) {
  if (!box.attached || !box.hasSize) return null;
  try {
    return MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
  } catch (_) {
    return null;
  }
}

/// The route a book opens in: out of the Read button that was tapped, and
/// back into it on close, following Android's back swipe. Falls back to the
/// app's usual page slide when no button was tapped, off Android, and on
/// e-ink (instant pages).
Route<T> forkReaderRoute<T>(BuildContext context, WidgetBuilder builder) {
  final origin = ForkTapOrigin.recent();
  final theme = Theme.of(context);
  final slides =
      theme.pageTransitionsTheme.builders[TargetPlatform.android]
          is ForkPageTransitionsBuilder;
  final start = origin == null ? null : _rectOf(origin.$1);
  if (origin == null ||
      start == null ||
      theme.platform != TargetPlatform.android ||
      !slides) {
    return _ForkReaderPageRoute<T>(builder: builder);
  }
  return _ForkReaderRoute<T>(
    builder: builder,
    button: WeakReference(origin.$1),
    lastRect: start,
    radius: origin.$2,
  );
}

/// Where the book's frame is at openness [t], between its [button] (0) and
/// the [full] screen (1).
///
/// The frame shrinks evenly but travels an S, as the player's cover does on
/// its way to the mini player: closing, it drops first, sweeps across, and
/// drops into the button. Its size runs ahead of its travel, which leaves
/// the room to swing without crossing the screen's edges.
Rect forkBookFrame(Rect button, Rect full, double t) {
  if (t >= 1) return full;
  if (t <= 0) return button;
  final size = Size.lerp(button.size, full.size, t)!;
  // How far along its way to the button it is.
  final p = 1 - math.pow(t, 2 / 3).toDouble();
  final across = p * p * p * (p * (p * 6 - 15) + 10);
  final down = 1.5 * p * (1 - p) + p * p * p;
  final from = full.center;
  final way = button.center - from;
  final frame = Rect.fromCenter(
    center: from + Offset(way.dx * across, way.dy * down),
    width: size.width,
    height: size.height,
  );
  // A button partly off the screen has no room beside it to keep to.
  if (!_inside(button, full)) return frame;
  return frame.shift(
    Offset(
      math.max(0, full.left - frame.left) -
          math.max(0, frame.right - full.right),
      math.max(0, full.top - frame.top) -
          math.max(0, frame.bottom - full.bottom),
    ),
  );
}

bool _inside(Rect inner, Rect outer) =>
    inner.left >= outer.left &&
    inner.top >= outer.top &&
    inner.right <= outer.right &&
    inner.bottom <= outer.bottom;

class _ForkReaderPageRoute<T> extends MaterialPageRoute<T>
    with ForkHoldsInsetsBehind<T> {
  _ForkReaderPageRoute({required super.builder});
}

class _ForkReaderRoute<T> extends MaterialPageRoute<T>
    with ForkHoldsInsetsBehind<T> {
  _ForkReaderRoute({
    required super.builder,
    required this.button,
    required this.lastRect,
    required this.radius,
  });

  final WeakReference<RenderBox> button;
  Rect lastRect;
  final double radius;

  // Opens in the full player's time (player_route.dart) and leaves quicker
  // than it came, though not as quickly as the player: the S it travels
  // (forkBookFrame) needs a moment to be seen.
  @override
  Duration get transitionDuration => Motion.long;

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 340);

  /// Where the button is now: the screen behind can have moved while the
  /// book was open, so it is looked up each frame.
  Rect get buttonRect {
    final box = button.target;
    final rect = box == null ? null : _rectOf(box);
    if (rect != null && !rect.isEmpty) lastRect = rect;
    return lastRect;
  }

  /// The screen behind stays where it is: the book grows out of a button on
  /// it, and a still screen is cheaper to draw under the closing page.
  @override
  bool canTransitionFrom(TransitionRoute<dynamic> previousRoute) => false;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return BackGestureFollower(
      route: this,
      child: _GrowFromButton(route: this, animation: animation, child: child),
    );
  }
}

class _GrowFromButton extends StatefulWidget {
  const _GrowFromButton({
    required this.route,
    required this.animation,
    required this.child,
  });

  final _ForkReaderRoute<dynamic> route;
  final Animation<double> animation;
  final Widget child;

  @override
  State<_GrowFromButton> createState() => _GrowFromButtonState();
}

class _GrowFromButtonState extends State<_GrowFromButton> {
  // While the book closes, the page is drawn once into a picture and that
  // picture is what shrinks. Drawn live, the reader's layers took the phone's
  // GPU 7-14 ms a frame, over the 8.3 ms a 120 Hz frame has, so the close
  // ran in steps.
  final _snapshot = SnapshotController();

  /// What the page last said about its web view ([ForkPageStill]): null for
  /// a page that never says, false while the live web view still shows, true
  /// once a still picture stands in for it. The snapshot waits for true, or
  /// it would keep the web view as it caught it. The other readers never
  /// say: they are snapshotted at once, or drawn live where a web view can't
  /// be (SnapshotMode.permissive).
  bool? _still;

  /// The page's background, as the page last reported it.
  Color? _pageColor;

  /// The close started from the open book (a back key, button or swipe),
  /// rather than as a back press during the opening.
  bool _fromFull = false;

  Animation<double> get _animation => widget.animation;

  @override
  void initState() {
    super.initState();
    _animation.addStatusListener(_statusChanged);
  }

  @override
  void didUpdateWidget(_GrowFromButton old) {
    super.didUpdateWidget(old);
    if (!identical(old.animation, widget.animation)) {
      old.animation.removeStatusListener(_statusChanged);
      widget.animation.addStatusListener(_statusChanged);
    }
  }

  @override
  void dispose() {
    _animation.removeStatusListener(_statusChanged);
    _snapshot.dispose();
    super.dispose();
  }

  _ForkReaderRoute<dynamic> get route => widget.route;

  bool get _held => route.navigator?.userGestureInProgress ?? false;

  void _statusChanged(AnimationStatus status) {
    if (status == AnimationStatus.reverse && _animation.value >= 1) {
      _fromFull = true;
    } else if (status == AnimationStatus.completed) {
      _fromFull = false;
    }
    _updateSnapshot();
  }

  /// Snapshots from the first frame of a close. Not while opening: the
  /// loading spinner would be pictured every frame.
  void _updateSnapshot() {
    final closing =
        _animation.status == AnimationStatus.reverse ||
        (_held && _animation.value < 1);
    final allow = closing && _still != false;
    if (allow && !_snapshot.allowSnapshotting) _snapshot.clear();
    _snapshot.allowSnapshotting = allow;
  }

  bool _pageSaid(ForkPageStill note) {
    _pageColor = note.color;
    if (_still != note.still) {
      _still = note.still;
      // A picture that came late replaces whatever was caught before it.
      if (note.still) _snapshot.clear();
      _updateSnapshot();
    }
    return true;
  }

  /// A close that started during the opening: the openness and route value
  /// it started from, so it comes down from what was shown without a jump.
  (double, double)? _closeFrom;
  double _shownT = 0;

  /// How open the page is for route value [v], as the full player does it:
  /// a finger moves it straight, it opens on [Motion.slide], and a close
  /// leaves at once and settles into the button.
  double _openness(double v) {
    if (_held) return v;
    final status = _animation.status;
    if (status != AnimationStatus.reverse) {
      _closeFrom = null;
      return Motion.slide.transform(v);
    }
    if (_fromFull) return 1 - Curves.easeOutCubic.transform(1 - v);
    final from = _closeFrom ??= (_shownT, v);
    return from.$2 <= 0 ? 0 : from.$1 * v / from.$2;
  }

  @override
  Widget build(BuildContext context) {
    final animation = _animation;
    final cs = Theme.of(context).colorScheme;
    // The tree keeps one shape from start to end, so the book underneath is
    // never rebuilt from scratch as the animation runs or settles.
    return NotificationListener<ForkPageStill>(
      onNotification: _pageSaid,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final full = Offset.zero & constraints.biggest;
          return AnimatedBuilder(
            animation: animation,
            child: widget.child,
            builder: (context, page) {
              final v = animation.value;
              final t = _openness(v).clamp(0.0, 1.0);
              _shownT = t;
              final moving = v < 1;
              final button = moving ? route.buttonRect : full;
              // The morph the full player makes out of the mini player: a
              // plain frame grows out of the button and shrinks back into it,
              // along an S (forkBookFrame), with the book in it for most of
              // the way, so it is the book that is seen to travel.
              final frame = moving ? forkBookFrame(button, full, t) : full;
              final scale = full.width <= 0 ? 1.0 : frame.width / full.width;
              // The button's corners, opening up to a sheet's while it grows,
              // and square only as it fills the screen.
              final r = math.min(route.radius, button.shortestSide / 2);
              final corner = moving
                  ? (r + (20 - r) * (t * 4).clamp(0.0, 1.0)) *
                        (1 - ((t - 0.85) / 0.15).clamp(0.0, 1.0))
                  : 0.0;
              // The fill gives way to the button itself as the frame settles
              // onto it (from half again the button's height), so the two
              // arrive as one.
              final covering = moving && button.height > 0
                  ? ((frame.height - button.height) / (button.height * 0.5))
                        .clamp(0.0, 1.0)
                  : 0.0;
              // The page's own colour, so the frame reads as the page.
              final fill = (_pageColor ?? cs.surface).withValues(
                alpha: covering,
              );
              // The book shows until the frame is nearly the button.
              final shown = moving ? ((t - 0.06) / 0.2).clamp(0.0, 1.0) : 1.0;
              final edge = BorderRadius.circular(corner);
              final pageTop = frame.center.dy - full.height * scale / 2;
              _updateSnapshot();
              return Stack(
                fit: StackFit.expand,
                children: [
                  // A shadow under the moving frame, so it reads as a sheet over
                  // the page; nothing at rest.
                  Positioned.fromRect(
                    rect: moving ? frame : Rect.zero,
                    child: moving
                        ? DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: edge,
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(
                                    alpha:
                                        0.45 *
                                        (t / 0.2).clamp(0.0, 1.0) *
                                        covering,
                                  ),
                                  blurRadius: 24,
                                  offset: const Offset(0, -2),
                                ),
                              ],
                            ),
                          )
                        : const SizedBox(),
                  ),
                  ClipRRect(
                    clipper: _FrameClip(frame, corner),
                    clipBehavior: moving ? Clip.antiAlias : Clip.none,
                    child: ColoredBox(
                      color: fill,
                      child: Transform(
                        transform: Matrix4.translationValues(
                          frame.left,
                          pageTop,
                          0,
                        )..scaleByDouble(scale, scale, 1, 1),
                        child: Opacity(
                          opacity: shown,
                          child: SnapshotWidget(
                            controller: _snapshot,
                            mode: SnapshotMode.permissive,
                            child: page!,
                          ),
                        ),
                      ),
                    ),
                  ),
                  // Its hairline edge, gone by the time it sits on the button,
                  // whose own edge shows through.
                  Positioned.fromRect(
                    rect: moving ? frame : Rect.zero,
                    child: moving
                        ? IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: edge,
                                border: Border.all(
                                  color: cs.outlineVariant.withValues(
                                    alpha: 0.5 * (1 - t) * covering,
                                  ),
                                ),
                              ),
                            ),
                          )
                        : const SizedBox(),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

/// [frame] with [corner] as the clip, in the screen's coordinates.
class _FrameClip extends CustomClipper<RRect> {
  _FrameClip(this.frame, this.corner);
  final Rect frame;
  final double corner;
  @override
  RRect getClip(Size size) =>
      RRect.fromRectAndRadius(frame, Radius.circular(corner));
  @override
  bool shouldReclip(_FrameClip old) =>
      old.frame != frame || old.corner != corner;
}

/// Sent up by a page with a web view as it closes: [still] is true once a
/// still picture stands in for the web view, false while the live web view
/// still shows. The reader route snapshots the page only when it is still.
class ForkPageStill extends Notification {
  const ForkPageStill(this.still, {required this.color});
  final bool still;

  /// The page's background, which the closing frame is filled with.
  final Color color;
}
