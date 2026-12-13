import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import '../../services/fork/haptics.dart';

import '../../services/audio_player_service.dart';
import '../../services/download_service.dart';
import '../../utils/app_platform.dart';

import 'back_gesture.dart';
import 'held_insets.dart';
import 'motion.dart';

/// The full-screen player's route with the fork's motion: the phone shell
/// pushes it around upstream's full-screen `AbsorbingCard` in place of
/// `AbsorbingCard.fullScreenRoute`.
class ForkExpandedCardRoute extends ForkPlayerRoute {
  ForkExpandedCardRoute({
    required this.child,
    super.collapseFrom,
    super.openAt,
    super.openVelocity,
  });

  final Widget child;

  @override
  Color? get barrierColor => null;
  @override
  String? get barrierLabel => null;
  @override
  bool get maintainState => true;
  @override
  bool get opaque => true;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => ForkHeldInsets(child: child);
}

/// The full-screen player's route motion.
///
/// It opens with a short spring. A swipe down plays the old close (the
/// player dropping a little and fading, showing the Now Playing card behind)
/// in step with the finger, and on release it springs back or finishes the
/// close at the finger's speed. Android's back gesture moves it the same
/// way. Before, a swipe did nothing until it was released fast enough, and
/// then ran a fixed exit.
///
/// Opened from the mini player ([collapseFrom]) it morphs instead: its frame
/// grows out of the card's and shrinks back into it, the cover flies
/// between the card's and the player's, and the player's own content fades
/// in late. A swipe up on the card draws the first half itself
/// ([ForkPlayerMorphPreview]) and hands over to the route at [openAt].
abstract class ForkPlayerRoute extends PageRoute<void> {
  ForkPlayerRoute({this.collapseFrom, this.openAt, this.openVelocity = 0});

  /// Where the player grows from and shrinks back into: the mini player
  /// card, measured when each transition starts. Null, or a null result
  /// (the card scrolled away), keeps the drop-and-fade.
  final ForkPlayerAnchor? Function()? collapseFrom;

  /// Opened by a swipe that has drawn the morph this far itself: the route
  /// carries on from here at [openVelocity] (route values a second).
  /// Pushing a route cancels the finger, so the swipe hands over rather
  /// than driving the route.
  final double? openAt;
  final double openVelocity;

  /// Where the player's cover box was last seen, for a swipe's preview
  /// drawn before the player is built.
  static Rect? _lastCoverTarget;

  /// How far the player drops as it closes, as a share of the screen.
  static const _drop = 0.15;

  /// How far a finger travels across the whole transition, so the player
  /// stays under it: the drop, or the card's top edge to the screen's top.
  double _dragSpan(Size screen) => _anchor != null
      ? ForkPlayerMorphPreview.span(_anchor!, screen)
      : screen.height * _drop;

  /// The card this transition morphs from, measured as it starts.
  ForkPlayerAnchor? _anchor;
  bool _anchorTaken = false;

  final _contentKey = GlobalKey();
  final _coverKey = GlobalKey();

  @override
  Duration get transitionDuration => Motion.long;
  @override
  Duration get reverseTransitionDuration => Motion.longExit;

  /// Set when a swipe let the player go: its speed in route values a
  /// second, which the exit then carries on from.
  double? _releaseVelocity;
  bool _dragging = false;

  /// The navigator this route told a gesture had started, kept so the
  /// gesture can still be ended after the route has left it.
  NavigatorState? _heldBy;

  /// Counts springs, so one that a new drag interrupted doesn't end the
  /// gesture the new drag holds.
  int _spring = 0;

  bool get _gesture => navigator?.userGestureInProgress ?? false;

  void _holdGesture() {
    if (_heldBy != null) return;
    _heldBy = navigator;
    _heldBy?.didStartUserGesture();
  }

  void _releaseGesture() {
    final nav = _heldBy;
    _heldBy = null;
    if (nav != null && nav.mounted) nav.didStopUserGesture();
  }

  void _dragStart() {
    final c = controller;
    if (_dragging ||
        !isCurrent ||
        !isActive ||
        c == null ||
        PlayerSettings.einkMode)
      return;
    // Grabbing the player while it is still opening would swap its opening
    // motion for the finger's in one frame; only a settled player, or one
    // springing back from an earlier swipe, can be caught.
    if (!c.isCompleted && _heldBy == null) return;
    // The close's card, measured now: the first step under the finger is
    // scaled by it, before the next frame would measure it.
    if (!_anchorTaken) {
      _anchorTaken = true;
      _anchor = collapseFrom?.call();
    }
    _dragging = true;
    _spring++;
    c.stop();
    _holdGesture();
  }

  /// [fraction] of the drag span the finger moved, down positive.
  void _dragUpdate(double fraction) {
    if (!_dragging) return;
    // Kept a hair above 0: at 0 the route would report itself dismissed while
    // still on the navigator, and could then never finish leaving.
    controller!.value = (controller!.value - fraction).clamp(0.001, 1.0);
    // Past half way, letting go closes the player (see _dragEnd).
    _threshold.update(controller!.value < 0.5);
  }

  final _threshold = ForkSwipeThreshold();

  /// Lets go of a drag moving [flick] screen heights a second and
  /// [velocity] drag spans a second, down positive. Returns whether the
  /// player should close; the caller then pops it and the exit carries on
  /// from the finger's speed.
  bool _dragEnd(double flick, double velocity, {bool cancelled = false}) {
    if (!_dragging) return false;
    _dragging = false;
    final dismiss =
        !cancelled &&
        (flick > 0.35 || (flick > -0.35 && controller!.value < 0.5));
    _threshold.release(dismiss);
    if (!dismiss) {
      _springBack(-velocity);
      return false;
    }
    _releaseVelocity = -velocity;
    // The caller may decide not to pop after all; then the player goes back.
    scheduleMicrotask(() {
      final v = _releaseVelocity;
      if (v == null || !isActive) return;
      _releaseVelocity = null;
      _springBack(v);
    });
    return true;
  }

  void _springBack(double velocity) {
    final c = controller!;
    final id = ++_spring;
    c.animateWith(routeSpring(c.value, 1, velocity)).whenCompleteOrCancel(() {
      if (id != _spring || _dragging) return;
      // A spring stops within a hair of its end; land the page exactly.
      if (c.value > 0.99 && !c.isAnimating) c.value = 1;
      _releaseGesture();
    });
  }

  @override
  TickerFuture didPush() {
    final f = super.didPush();
    final at = openAt;
    if (at != null) {
      // On from where the swipe's preview left it, at its speed; held as a
      // gesture so the morph runs linearly, as under the finger.
      controller!.value = at.clamp(0.001, 1.0);
      _holdGesture();
      _springBack(openVelocity);
    }
    return f;
  }

  /// The morph value shown in the last frame, and, for a close that began
  /// before the player had finished opening, that value and the route's
  /// when it began: the close carries on from what was on screen.
  double _shownT = 0;
  (double, double)? _closeFrom;

  @override
  bool didPop(void result) {
    final c0 = controller;
    _closeFrom = c0 != null && !c0.isCompleted && c0.value > 0
        ? (_shownT, c0.value)
        : null;
    // Popped by something else mid-swipe: the swipe no longer owns the page.
    final v = _releaseVelocity ?? (_dragging ? 0.0 : null);
    _dragging = false;
    _releaseVelocity = null;
    _spring++;
    final popped = super.didPop(result);
    final c = controller;
    if (c != null && _heldBy != null) {
      if (v != null && c.value > 0) {
        c
            .animateBackWith(routeSpring(c.value, 0, v))
            .whenCompleteOrCancel(_releaseGesture);
      } else {
        _releaseGesture();
      }
    }
    return popped;
  }

  @override
  void dispose() {
    // A spring still running ends here; its callback must not touch the
    // controller this disposes.
    _spring++;
    // Removed before its exit finished: the gesture still has to end.
    final nav = _heldBy;
    _heldBy = null;
    if (nav != null) {
      scheduleMicrotask(() {
        // Not when the whole navigator went with it (signing out).
        if (nav.mounted) nav.didStopUserGesture();
      });
    }
    super.dispose();
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return BackGestureFollower(
      route: this,
      child: AnimatedBuilder(
        animation: animation,
        child: child,
        builder: (context, child) {
          // Under the finger the close follows it linearly; otherwise it
          // springs in, and on the way out the arrival curve runs backwards.
          final from = _closeFrom;
          final t = _gesture
              ? animation.value
              : animation.status == AnimationStatus.reverse && from != null
              // Closed mid-open: down from what was shown, without a jump
              // to the close curve.
              ? from.$1 * animation.value / from.$2
              : animation.status == AnimationStatus.reverse
              ? _anchor != null
                    // Morphing, it leaves at once and settles into the
                    // card. An ease-in-out here sat still, then dropped
                    // the player's content in a single frame.
                    ? 1 - Curves.easeOutCubic.transform(1 - animation.value)
                    : Motion.enter.transform(animation.value)
              : Motion.slide.transform(animation.value);
          _shownT = t;
          // A transition starting from rest measures the card afresh.
          if (animation.value >= 1 || animation.value <= 0) {
            _anchorTaken = false;
          } else if (!_anchorTaken) {
            _anchorTaken = true;
            _anchor = collapseFrom?.call();
          }
          final anchor = collapseFrom == null ? null : _anchor;
          if (collapseFrom != null) {
            // One tree shape at rest and in motion, so the player isn't
            // rebuilt when it settles; settled, nothing clips or fades.
            return _ForkPlayerScope(
              route: this,
              child: _morph(context, anchor, t.clamp(0.0, 1.0), child!),
            );
          }
          return FractionalTranslation(
            translation: Offset(0, _drop * (1 - t)),
            child: Opacity(opacity: t.clamp(0.0, 1.0), child: child),
          );
        },
      ),
    );
  }

  Widget _morph(
    BuildContext context,
    ForkPlayerAnchor? anchor,
    double t,
    Widget child,
  ) {
    var target = _coverTarget();
    if (target != null && t >= 1) _lastCoverTarget = target;
    target ??= _lastCoverTarget;
    return _morphLayer(
      context,
      anchor: anchor,
      t: t,
      target: target,
      content: KeyedSubtree(key: _contentKey, child: child),
    );
  }

  /// The player's cover box in the player's own (unscaled) layout, or null
  /// before it is laid out.
  Rect? _coverTarget() {
    final cover = _coverKey.currentContext?.findRenderObject();
    final root = _contentKey.currentContext?.findRenderObject();
    if (cover is! RenderBox || root is! RenderBox) return null;
    if (!cover.hasSize || !cover.attached || !root.attached) return null;
    final o = cover.localToGlobal(Offset.zero, ancestor: root);
    return o & cover.size;
  }
}

/// The morph at [t] from [anchor] to full screen: the frame, its fill, the
/// flying cover landing on [target] (the player's cover box in its unscaled
/// layout), and [content] scaled into the frame. Without content it is the
/// swipe's preview, which looks the same until the content fades in.
Widget _morphLayer(
  BuildContext context, {
  required ForkPlayerAnchor? anchor,
  required double t,
  Rect? target,
  Widget? content,
}) {
  final screen = Offset.zero & MediaQuery.sizeOf(context);
  final moving = anchor != null && t < 1;
  final card = anchor?.card ?? screen;
  final frame = moving ? Rect.lerp(card, screen, t)! : screen;
  final scale = screen.width > 0 ? frame.width / screen.width : 1.0;
  // The card's corners, opening up to a sheet's while it rises, and square
  // only as it fills the screen.
  final radius = moving
      ? (anchor.radius + (20 - anchor.radius) * (t * 4).clamp(0.0, 1.0)) *
            (1 - ((t - 0.85) / 0.15).clamp(0.0, 1.0))
      : 0.0;
  final cs = Theme.of(context).colorScheme;
  // Over the card's own content, which fades in while the frame settles
  // onto the card (from half again the card's height), so the two arrive
  // as one. Fading by time left either an empty outline far bigger than
  // the card or an empty box the content popped into.
  final covering = moving
      ? ((frame.height - card.height) / (card.height * 0.5)).clamp(0.0, 1.0)
      : 0.0;
  final fill = Color.lerp(
    cs.surfaceContainerHigh,
    cs.surfaceContainerLowest,
    t,
  )!.withValues(alpha: covering);
  // The player's own content arrives once the cover is nearly in place.
  // With no card to morph from (scrolled away), the drop-and-fade.
  final shown = moving ? ((t - 0.5) / 0.35).clamp(0.0, 1.0) : t;
  final drop = anchor == null
      ? screen.height * ForkPlayerRoute._drop * (1 - t)
      : 0.0;
  // The content sits on the frame's bottom edge, the card's, so the player
  // rises out of the card and its cover is always above the card's: the
  // flying cover travels straight between the two.
  final contentTop = frame.bottom - screen.height * scale;
  Rect? flight;
  if (moving) {
    // Before the player has ever been measured: a square across the
    // screen's width, near the top, as the player lays it out.
    final box =
        target ??
        Rect.fromLTWH(
          32,
          screen.height * 0.2,
          screen.width - 64,
          screen.width - 64,
        );
    final land = Rect.fromLTWH(
      frame.left + box.left * scale,
      contentTop + box.top * scale,
      box.width * scale,
      box.height * scale,
    );
    // In place by 70%, before the content shows its own cover there.
    var f = Rect.lerp(
      anchor.cover,
      land,
      Motion.standard.transform((t / 0.7).clamp(0.0, 1.0)),
    )!;
    // The cover stays inside the frame, riding its top edge and never
    // taller than it, so the two move as one piece.
    final inset = anchor.cover.top - anchor.card.top;
    final room = frame.height - inset * 2;
    if (f.height > room && room > 0) {
      final k = room / f.height;
      f = Rect.fromCenter(center: f.center, width: f.width * k, height: room);
    }
    final minTop = frame.top + inset;
    if (f.top < minTop) f = f.shift(Offset(0, minTop - f.top));
    flight = f;
  }
  final edge = BorderRadius.circular(radius);
  return Stack(
    fit: StackFit.expand,
    children: [
      // A shadow under the moving frame, so it reads as a sheet over the
      // page; nothing at rest.
      Positioned.fromRect(
        rect: moving ? frame : Rect.zero,
        child: moving
            ? DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: edge,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: 0.45 * (t / 0.2).clamp(0.0, 1.0) * covering,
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
        // A clipper replaces borderRadius, so the corners travel with it.
        clipper: _FrameClip(frame, radius),
        clipBehavior: moving ? Clip.antiAlias : Clip.none,
        child: ColoredBox(
          color: fill,
          child: content == null
              ? const SizedBox.expand()
              : Transform(
                  transform: Matrix4.translationValues(
                    frame.left,
                    contentTop + drop,
                    0,
                  )..scale(scale, scale, 1),
                  child: Opacity(opacity: shown, child: content),
                ),
        ),
      ),
      // Its hairline edge, as the card's.
      Positioned.fromRect(
        rect: moving ? frame : Rect.zero,
        child: moving
            ? IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: edge,
                    border: Border.all(
                      // Gone by the time the frame sits on the card, whose own edge
                      // shows through: drawn over it, the two edges doubled
                      // and the card looked to dim as the player left.
                      color: cs.outlineVariant.withValues(
                        alpha: 0.5 * (1 - t) * covering,
                      ),
                    ),
                  ),
                ),
              )
            : const SizedBox(),
      ),
      if (flight != null)
        Positioned.fromRect(
          rect: flight,
          child: IgnorePointer(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6 + 10 * t),
              child: anchor!.coverImage,
            ),
          ),
        )
      else
        const Positioned(
          left: 0,
          top: 0,
          width: 0,
          height: 0,
          child: SizedBox(),
        ),
    ],
  );
}

/// The morph's first half, drawn by a swipe up on the mini player before
/// the player's route exists (pushing a route cancels the finger). It looks
/// as the route does there; the swipe then pushes the route at the same
/// point ([ForkPlayerRoute.openAt]).
class ForkPlayerMorphPreview extends StatelessWidget {
  final ForkPlayerAnchor anchor;
  final Animation<double> t;
  const ForkPlayerMorphPreview({
    super.key,
    required this.anchor,
    required this.t,
  });

  /// How far a finger travels across the whole morph, so the frame's top
  /// stays under it.
  static double span(ForkPlayerAnchor anchor, Size screen) =>
      anchor.card.top.clamp(120.0, screen.height);

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: AnimatedBuilder(
      animation: t,
      builder: (context, _) => t.value <= 0
          ? const SizedBox.shrink()
          : _morphLayer(
              context,
              anchor: anchor,
              t: t.value,
              target: ForkPlayerRoute._lastCoverTarget,
            ),
    ),
  );
}

/// The mini player card a [ForkPlayerRoute] morphs from, on the screen.
class ForkPlayerAnchor {
  final Rect card;
  final Rect cover;
  final double radius;

  /// The card's cover image, flown to the player's.
  final Widget coverImage;

  const ForkPlayerAnchor({
    required this.card,
    required this.cover,
    required this.radius,
    required this.coverImage,
  });
}

/// The key for the full player's cover box, so its route can fly the mini
/// player's cover to it. Null outside a [ForkPlayerRoute].
Key? forkPlayerCoverKey(BuildContext context) =>
    context.getInheritedWidgetOfExactType<_ForkPlayerScope>()?.route._coverKey;

class _ForkPlayerScope extends InheritedWidget {
  final ForkPlayerRoute route;
  const _ForkPlayerScope({required this.route, required super.child});
  @override
  bool updateShouldNotify(_ForkPlayerScope old) => false;
}

class _FrameClip extends CustomClipper<RRect> {
  final Rect frame;
  final double radius;
  _FrameClip(this.frame, this.radius);
  @override
  RRect getClip(Size size) =>
      RRect.fromRectAndRadius(frame, Radius.circular(radius));
  @override
  bool shouldReclip(_FrameClip old) =>
      old.frame != frame || old.radius != radius;
}

ForkPlayerRoute? _playerRoute(BuildContext context) {
  final route = ModalRoute.of(context);
  return route is ForkPlayerRoute ? route : null;
}

double _screenHeight(BuildContext context) => MediaQuery.sizeOf(context).height;

void forkPlayerDragStart(BuildContext context) =>
    _playerRoute(context)?._dragStart();

void forkPlayerDragUpdate(BuildContext context, DragUpdateDetails details) {
  final route = _playerRoute(context);
  route?._dragUpdate(
    (details.primaryDelta ?? 0) / route._dragSpan(MediaQuery.sizeOf(context)),
  );
}

/// Whether the released swipe closes the player.
bool forkPlayerDragEnd(BuildContext context, DragEndDetails details) {
  final velocity = (details.primaryVelocity ?? 0) / _screenHeight(context);
  final route = _playerRoute(context);
  // Without a swipe being followed (e-ink, or not this route), a quick flick
  // closes the player as before.
  if (route == null || !route._dragging)
    return velocity * _screenHeight(context) > 300;
  final span = route._dragSpan(MediaQuery.sizeOf(context));
  return route._dragEnd(velocity, (details.primaryVelocity ?? 0) / span);
}

/// The caller's own close rule, [fallback], outside a [ForkPlayerRoute].
/// Inside one it runs [forkPlayerDragEnd] and pops the route itself, there
/// and then, so the exit carries on at the finger's speed (a `maybePop`
/// waits a turn, and the route would spring back first); it then returns
/// false, leaving the caller nothing to do.
bool forkPlayerDragEndOr(BuildContext context, DragEndDetails details, bool fallback) {
  final route = _playerRoute(context);
  if (route == null) return fallback;
  if (forkPlayerDragEnd(context, details) && route.isCurrent) {
    route.navigator?.pop();
  }
  return false;
}

void forkPlayerDragCancel(BuildContext context) =>
    _playerRoute(context)?._dragEnd(0, 0, cancelled: true);

/// Whether the full player, shown in a [ForkPlayerRoute], stays open when
/// playback moves to another book or episode: the phone shell swaps it to
/// the new one in place (`ForkFollowPlayback`). It closes, as upstream's
/// does, once nothing is loaded.
bool forkPlayerFollows(BuildContext context, AudioPlayerService player) =>
    _playerRoute(context) != null && player.hasBook;

/// The full player's cover inside a [ForkPlayerRoute]: the downloaded cover
/// of the book or episode ([key], `itemId` or `itemId-episodeId`), then the
/// player's own while it plays this one ([active]), then [fallback], the
/// library's. Elsewhere, [fallback] as upstream has it.
String? forkPlayerCoverOr(
  BuildContext context,
  AudioPlayerService player,
  String key,
  bool active,
  String? fallback,
) {
  // Looked up without a dependency, so every card doesn't rebuild on route
  // status changes.
  if (context.getInheritedWidgetOfExactType<_ForkPlayerScope>() == null) return fallback;
  if (!AppPlatform.lacksPhonePlugins) {
    final local = DownloadService().getInfo(key).localCoverPath;
    if (local != null && File(local).existsSync()) return local;
  }
  if (active) {
    final playing = player.currentCoverUrl;
    if (playing != null && playing.isNotEmpty) return playing;
  }
  return fallback;
}
