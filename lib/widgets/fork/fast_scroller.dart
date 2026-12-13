import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/fork/fast_scroll_model.dart';
import '../../services/fork/haptics.dart';
import '../../services/fork/single_book_series.dart';
import '../../services/player_settings.dart';

export '../../services/fork/fast_scroll_model.dart';
export '../../services/fork/title_days.dart';
export '../../services/fork/title_listing.dart';
export 'scroll_haptics.dart' show forkLibraryScrollTick, ForkHaptics;

class ForkFastScroll extends ChangeNotifier {
  static final books = Expando<ForkFastScroll>('library fast scroller');
  static const travelPause = Duration(milliseconds: 100);
  static const _hideDelay = Duration(milliseconds: 1500);

  final sparse = ForkSparsePages();
  int orderedCount = 0;
  Object? sparseListing;
  final _wishes = <Object, int>{};
  VoidCallback? onWishesChanged;
  final moving = ValueNotifier(false);

  Timer? _hideTimer;
  Timer? _pauseTimer;
  bool _visible = false;
  bool _dragging = false;
  bool _disposed = false;
  bool get visible => _visible;
  bool get dragging => _dragging;
  Iterable<int> get wanted => _wishes.values.toList().reversed;
  bool get hasSparseGrid => sparseListing != null && sparse.total > 0;

  Map<String, dynamic>? sparseItemAt(int index) {
    final item = sparse.itemAt(index);
    return item == null ? null : forkUncollapseSingles([item]).single;
  }

  static bool canScroll(ScrollMetrics metrics) =>
      metrics.viewportDimension > 0 &&
      metrics.maxScrollExtent - metrics.minScrollExtent >
          2 * metrics.viewportDimension;

  /// Returns true when the handle first appears.
  bool noteScroll(ScrollNotification notification) {
    if (_dragging || !canScroll(notification.metrics)) return false;
    if (notification is ScrollEndNotification && _visible) _hideLater();
    if (notification is! ScrollUpdateNotification ||
        (notification.scrollDelta ?? 0) == 0) {
      return false;
    }
    _hideLater();
    if (_visible) return false;
    _visible = true;
    notifyListeners();
    return true;
  }

  void _hideLater() {
    _hideTimer?.cancel();
    _hideTimer = Timer(_hideDelay, () {
      _visible = false;
      notifyListeners();
    });
  }

  void beginDrag() {
    _hideTimer?.cancel();
    _dragging = true;
    notifyListeners();
  }

  void markJump() {
    _pauseTimer?.cancel();
    moving.value = true;
    _pauseTimer = Timer(travelPause, () => moving.value = false);
  }

  void endDrag() {
    _dragging = false;
    _pauseTimer?.cancel();
    moving.value = false;
    _hideLater();
    notifyListeners();
  }

  /// Called as the active tab or listing changes during the screen's build.
  void resetHandle() {
    _hideTimer?.cancel();
    _pauseTimer?.cancel();
    _visible = false;
    _dragging = false;
    // Cells can still be mounted on an inactive tab when its drag ends.
    if (moving.value) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_disposed && !_dragging) moving.value = false;
      });
    }
  }

  void wish(Object owner, int? index) {
    _wishes.remove(owner);
    if (index != null) _wishes[owner] = index;
    if (!_disposed) onWishesChanged?.call();
  }

  double? _cellExtent;
  void preserveGridFraction(double extent, ScrollController controller) {
    final old = _cellExtent;
    _cellExtent = extent;
    if (old == null || old == extent) return;
    final position = forkOnlyPosition(controller);
    if (position == null ||
        position.pixels <= 0 ||
        position.maxScrollExtent <= 0) {
      return;
    }
    final fraction = _scrollFraction(position);
    final listing = sparseListing;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_disposed ||
          listing != sparseListing ||
          !identical(forkOnlyPosition(controller), position) ||
          _cellExtent != extent) {
        return;
      }
      position.jumpTo(position.maxScrollExtent * fraction);
    });
  }

  void resetGridGeometry() => _cellExtent = null;

  @override
  void dispose() {
    _disposed = true;
    _hideTimer?.cancel();
    _pauseTimer?.cancel();
    moving.dispose();
    super.dispose();
  }
}

/// The list's position, or null while it has none or two: as the grid swaps
/// its loading view for the books, both are attached for a frame, and
/// [ScrollController.position] throws.
ScrollPosition? forkOnlyPosition(ScrollController controller) {
  final positions = controller.positions;
  if (positions.length != 1) return null;
  final position = positions.first;
  return position.hasContentDimensions ? position : null;
}

double _scrollFraction(ScrollPosition position) =>
    (position.pixels / position.maxScrollExtent).clamp(0.0, 1.0).toDouble();

class ForkFastScroller extends StatefulWidget {
  final ForkFastScroll state;
  final ScrollController controller;
  final List<ForkJumpBucket> buckets;
  final int total;
  final VoidCallback? onDragEnd;

  const ForkFastScroller({
    super.key,
    required this.state,
    required this.controller,
    required this.buckets,
    required this.total,
    this.onDragEnd,
  });

  @override
  State<ForkFastScroller> createState() => _ForkFastScrollerState();
}

class _ForkFastScrollerState extends State<ForkFastScroller> {
  static const _target = 48.0;
  static const _width = 28.0;
  // Labels are solid, not frosted: a blur for each of a dozen of them would
  // be paid on every frame of a drag.
  static const _labelHeight = 24.0;
  static const _labelGap = 28.0;
  static const _labelRight = _target + 8;
  int? _pointer;
  double _startY = 0;
  double _startFraction = 0;
  int _dragTotal = 0;
  List<ForkJumpBucket> _dragBuckets = const [];
  List<ForkRailLabel> _rail = const [];
  String? _lastBucket;

  ForkJumpBucket? _bucket(
    List<ForkJumpBucket> buckets,
    int total,
    double fraction,
  ) => total <= 0
      ? null
      : forkBucketAt(
          buckets,
          (total * fraction).floor().clamp(0, total - 1).toInt(),
        );

  void _start(PointerDownEvent event, double fraction, double travel) {
    final position = forkOnlyPosition(widget.controller);
    if (_pointer != null || position == null) return;
    _pointer = event.pointer;
    _startY = event.position.dy;
    _startFraction = fraction;
    _dragTotal = widget.total;
    _dragBuckets = widget.buckets;
    _rail = forkRailLabels(
      _dragBuckets,
      total: _dragTotal,
      height: travel,
      minGap: _labelGap,
    );
    _lastBucket = _bucket(_dragBuckets, _dragTotal, fraction)?.key;
    widget.state.beginDrag();
    // Stop a fling as soon as the thumb is grabbed.
    position.jumpTo(
      position.pixels.clamp(0.0, position.maxScrollExtent).toDouble(),
    );
  }

  void _move(PointerMoveEvent event, double travel) {
    final position = forkOnlyPosition(widget.controller);
    if (_pointer != event.pointer ||
        !widget.state.dragging ||
        position == null ||
        travel <= 0) {
      return;
    }
    final fraction = (_startFraction + (event.position.dy - _startY) / travel)
        .clamp(0.0, 1.0)
        .toDouble();
    final pixels = position.maxScrollExtent * fraction;
    if (pixels == position.pixels) return;
    widget.state.markJump();
    position.jumpTo(pixels);
    final key = _bucket(_dragBuckets, _dragTotal, fraction)?.key;
    if (key != _lastBucket && key != null) ForkHaptics.frequentTick();
    _lastBucket = key;
  }

  void _end(PointerEvent event) {
    if (_pointer != event.pointer) return;
    _pointer = null;
    if (!widget.state.dragging) return;
    widget.state.endDrag();
    widget.onDragEnd?.call();
  }

  /// Where a screen reader's step lands: the next label, or a tenth of the
  /// list without labels.
  double _stepTarget(double fraction, {required bool forward}) {
    final total = widget.total;
    final buckets = widget.buckets;
    if (buckets.isEmpty || total <= 0) {
      return (fraction + (forward ? .1 : -.1)).clamp(0.0, 1.0).toDouble();
    }
    final current = _bucket(buckets, total, fraction);
    final index = current == null ? -1 : buckets.indexOf(current);
    final next = index + (forward ? 1 : -1);
    if (next < 0) return 0;
    if (next >= buckets.length) return 1;
    // Just inside the bucket, so rounding can't land in the one before.
    return ((buckets[next].index + .000001) / total).clamp(0.0, 1.0).toDouble();
  }

  void _step(double fraction, {required bool forward}) {
    final position = forkOnlyPosition(widget.controller);
    if (position == null) return;
    position.jumpTo(
      position.maxScrollExtent * _stepTarget(fraction, forward: forward),
    );
  }

  String _spoken(double fraction) =>
      _bucket(widget.buckets, widget.total, fraction)?.bubble ??
      '${(fraction * 100).round()}%';

  Widget _labels(BuildContext context) {
    final style = Theme.of(context).textTheme.labelSmall;
    final colors = Theme.of(context).colorScheme;
    return IgnorePointer(
      child: ExcludeSemantics(
        child: Stack(
          children: [
            for (final label in _rail)
              Positioned(
                right: _labelRight,
                top: _target / 2 + label.position - _labelHeight / 2,
                height: _labelHeight,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.surfaceContainer.withValues(
                      alpha: PlayerSettings.einkMode ? 1 : .92,
                    ),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Center(
                      widthFactor: 1,
                      child: Text(
                        label.bucket.rail,
                        textScaler: TextScaler.noScaling,
                        style: style?.copyWith(
                          color: label.bucket.major
                              ? colors.onSurface
                              : colors.onSurfaceVariant,
                          fontWeight: label.bucket.major
                              ? FontWeight.bold
                              : null,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final travel = constraints.maxHeight - _target;
      if (travel <= 0) return const SizedBox.shrink();
      return AnimatedBuilder(
        animation: widget.state,
        builder: (context, _) {
          final dragging = widget.state.dragging;
          return Stack(
            fit: StackFit.expand,
            children: [
              if (dragging) _labels(context),
              AnimatedBuilder(
                animation: widget.controller,
                builder: (context, _) {
                  final position = forkOnlyPosition(widget.controller);
                  if (position == null || !ForkFastScroll.canScroll(position)) {
                    return const SizedBox.shrink();
                  }
                  final fraction = _scrollFraction(position);
                  final visible = widget.state.visible;
                  final bucket = _bucket(
                    dragging ? _dragBuckets : widget.buckets,
                    dragging ? _dragTotal : widget.total,
                    fraction,
                  );
                  final fade =
                      PlayerSettings.einkMode ||
                          MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 200);
                  return Stack(
                    children: [
                      // Up for any scroll, not only a drag, so the month is
                      // always in view while the list moves.
                      if (bucket != null)
                        Positioned(
                          right: _labelRight,
                          top: fraction * travel,
                          height: _target,
                          child: IgnorePointer(
                            child: ExcludeSemantics(
                              child: AnimatedOpacity(
                                opacity: visible || dragging ? 1 : 0,
                                duration: fade,
                                child: Center(
                                  child: _ScrollTab(
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 6,
                                      ),
                                      child: Text(
                                        bucket.bubble,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(
                                          context,
                                        ).textTheme.titleSmall,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      Positioned(
                        top: fraction * travel,
                        right: 0,
                        width: _target,
                        height: _target,
                        child: IgnorePointer(
                          ignoring: !visible,
                          child: ExcludeSemantics(
                            excluding: !visible,
                            child: AnimatedSlide(
                              offset: visible
                                  ? Offset.zero
                                  : const Offset(1, 0),
                              duration: fade,
                              child: Semantics(
                                label: 'Fast scroll',
                                value: _spoken(fraction),
                                increasedValue: _spoken(
                                  _stepTarget(fraction, forward: true),
                                ),
                                decreasedValue: _spoken(
                                  _stepTarget(fraction, forward: false),
                                ),
                                onIncrease: () =>
                                    _step(fraction, forward: true),
                                onDecrease: () =>
                                    _step(fraction, forward: false),
                                child: Listener(
                                  behavior: HitTestBehavior.opaque,
                                  onPointerDown: (e) =>
                                      _start(e, fraction, travel),
                                  onPointerMove: (e) => _move(e, travel),
                                  onPointerUp: _end,
                                  onPointerCancel: _end,
                                  child: const Align(
                                    alignment: Alignment.centerRight,
                                    child: SizedBox(
                                      width: _width,
                                      height: _target,
                                      child: _ScrollTab(
                                        edge: true,
                                        child: Icon(
                                          Icons.unfold_more,
                                          size: 22,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          );
        },
      );
    },
  );
}

class _ScrollTab extends StatelessWidget {
  final Widget child;
  final bool edge;

  const _ScrollTab({required this.child, this.edge = false});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final radius = edge
        ? const BorderRadius.horizontal(left: Radius.circular(8))
        : BorderRadius.circular(8);
    // Solid rather than blurred: the handle is up for the whole of every
    // scroll, and a blur behind it would be drawn again on each frame.
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(color: colors.outlineVariant),
        color: colors.surfaceContainerHigh,
      ),
      child: child,
    );
  }
}

class ForkSparsePlaceholder extends StatefulWidget {
  final ForkFastScroll state;
  final int index;
  final double ratio;

  const ForkSparsePlaceholder({
    super.key,
    required this.state,
    required this.index,
    required this.ratio,
  });

  @override
  State<ForkSparsePlaceholder> createState() => _ForkSparsePlaceholderState();
}

class _ForkSparsePlaceholderState extends State<ForkSparsePlaceholder> {
  @override
  void initState() {
    super.initState();
    widget.state.wish(this, widget.index);
  }

  @override
  void didUpdateWidget(ForkSparsePlaceholder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state == widget.state && oldWidget.index == widget.index)
      return;
    oldWidget.state.wish(this, null);
    widget.state.wish(this, widget.index);
  }

  @override
  void dispose() {
    widget.state.wish(this, null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ForkCoverPlaceholder(ratio: widget.ratio);
}

class ForkCoverPlaceholder extends StatelessWidget {
  final double ratio;
  const ForkCoverPlaceholder({super.key, required this.ratio});

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: FractionallySizedBox(
      widthFactor: 1,
      heightFactor: .83,
      child: Align(
        alignment: Alignment.topCenter,
        child: AspectRatio(
          aspectRatio: ratio,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              color: Theme.of(
                context,
              ).colorScheme.surfaceContainerHighest.withValues(alpha: .45),
            ),
          ),
        ),
      ),
    ),
  );
}
