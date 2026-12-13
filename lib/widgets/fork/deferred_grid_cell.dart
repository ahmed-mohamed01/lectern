import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../services/player_settings.dart';
import '../books_sheet_shared.dart' show coverGridTileWidth;
import 'fast_scroller.dart';

export 'fast_scroller.dart'
    show ForkFastScroll, ForkSparsePages, ForkSparsePlaceholder;

/// A grid cell that spreads tile builds across frames during a scroll.
///
/// Flutter builds a grid row in the frame it scrolls into the cache area, so a
/// fling paid for three tiles at once every few frames and that frame ran past
/// 120 Hz's 8.3 ms. Native lists prepare the next row ahead in spare frame
/// time; this does the same thing within Flutter. While the user drags or
/// flings, a new cell holds its slot empty and the tile is built a frame or two
/// later, one or two per frame. The grid builds a screen ahead of the
/// viewport (see [coverGridCacheExtent]), so the tile is in place long before
/// it is seen. Cells built while the grid is still (first load, a jump, a
/// programmatic scroll) build at once, so nothing shows up late on screen.
/// During a fast-scroller jump, a new cell shows a cover placeholder until
/// the thumb pauses or is released.
///
/// [memo] identifies what the tile shows. When the grid rebuilds around a cell
/// whose memo is unchanged (a new page of results arriving, a selection
/// elsewhere), the existing tile is kept instead of rebuilding every tile on
/// screen at once. The tile still rebuilds on its own when anything it reads
/// changes.
class DeferredGridCell extends StatefulWidget {
  final Object memo;
  final WidgetBuilder builder;

  final ForkFastScroll? fastScroll;
  final double placeholderRatio;

  const DeferredGridCell({
    super.key,
    required this.memo,
    required this.builder,
    this.fastScroll,
    this.placeholderRatio = 1,
  });

  @override
  State<DeferredGridCell> createState() => _DeferredGridCellState();
}

class _DeferredGridCellState extends State<DeferredGridCell> {
  bool _decided = false;
  bool _ready = false;
  Widget? _child;
  Object? _childMemo;

  ValueListenable<bool>? _heldForJump;

  bool _holdForJump() {
    final moving = widget.fastScroll?.moving;
    if (moving == null || !moving.value) return false;
    _heldForJump = moving;
    moving.addListener(_resumeAfterJump);
    return true;
  }

  void _resumeAfterJump() {
    if (_heldForJump!.value) return;
    _heldForJump!.removeListener(_resumeAfterJump);
    _heldForJump = null;
    _release();
  }

  void _release() {
    if (mounted && !_ready && !_holdForJump()) {
      setState(() => _ready = true);
    }
  }

  @override
  void dispose() {
    _heldForJump?.removeListener(_resumeAfterJump);
    _CellQueue.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_decided) {
      _decided = true;
      final position = Scrollable.maybeOf(context)?.position;
      if (!_holdForJump()) {
        _ready = position == null || !_CellQueue.userScrolling(position);
        if (!_ready) _CellQueue.add(this, position!);
      }
    }
    if (!_ready) {
      // A tile taking over from a placeholder on screen keeps it meanwhile.
      return _heldForJump == null && widget.fastScroll?.hasSparseGrid != true
          ? const SizedBox.expand()
          : ForkCoverPlaceholder(ratio: widget.placeholderRatio);
    }
    if (_child == null || _childMemo != widget.memo) {
      _child = widget.builder(context);
      _childMemo = widget.memo;
    }
    return _child!;
  }
}

/// Pending cells, released oldest first at the start of each frame.
class _CellQueue {
  _CellQueue._();

  static final _pending = <_DeferredGridCellState>[];
  static ScrollPosition? _position;
  static bool _scheduled = false;

  static bool userScrolling(ScrollPosition position) =>
      position.userScrollDirection != ScrollDirection.idle;

  static void add(_DeferredGridCellState cell, ScrollPosition position) {
    _pending.add(cell);
    _position = position;
    _schedule();
  }

  static void remove(_DeferredGridCellState cell) {
    _pending.remove(cell);
    if (_pending.isEmpty) _position = null;
  }

  static void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    SchedulerBinding.instance.scheduleFrameCallback((_) => _tick());
  }

  static void _tick() {
    _scheduled = false;
    if (_pending.isEmpty) return;
    final position = _position;
    final stillScrolling = position != null &&
        position.hasPixels &&
        userScrolling(position);
    // Half the backlog a frame, at most [maxPerFrame]: a tile or two a frame
    // keeps up with a steady fling, and a long fling's backlog still clears
    // in a handful of frames. Once the scroll has stopped the rest go
    // together.
    final n = !stillScrolling
        ? _pending.length
        : math.min(maxPerFrame, (_pending.length / 2).ceil());
    for (var i = 0; i < n && _pending.isNotEmpty; i++) {
      _pending.removeAt(0)._release();
    }
    if (_pending.isNotEmpty) {
      _schedule();
    } else {
      // Don't keep a scroll position (possibly since disposed) alive.
      _position = null;
    }
  }

  /// Most tiles released in one frame while the user is still scrolling.
  static const maxPerFrame = 8;

  @visibleForTesting
  static int get pendingCount => _pending.length;

  @visibleForTesting
  static bool get holdsPosition => _position != null;
}

/// Pending-cell queue inspection for tests.
@visibleForTesting
abstract final class DeferredGridCellQueue {
  static int get pending => _CellQueue.pendingCount;
  static bool get holdsPosition => _CellQueue.holdsPosition;
}

/// Settings outside the item that change how a cover-grid tile looks: the
/// tile width (cover size setting and screen), the badge toggles and e-ink
/// mode. Part of each grid cell's [DeferredGridCell.memo], so changing one of
/// these rebuilds tiles instead of keeping the old ones.
Object coverGridTileSettings(BuildContext context) => (
      coverGridTileWidth(context),
      PlayerSettings.showEbookBadge,
      PlayerSettings.showExplicitBadge,
      PlayerSettings.einkMode,
    );

/// How far past the viewport cover grids build: a screen, so tiles staggered
/// by [DeferredGridCell] are finished before they scroll into view.
double coverGridCacheExtent(BuildContext context) =>
    MediaQuery.sizeOf(context).height;
