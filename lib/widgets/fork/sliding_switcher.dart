import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'highlight_slide.dart';
import 'nav_highlight_motion.dart';

/// Fork: a row of tabs for a floating switcher (Library's Library / Series /
/// Authors bar, Stats' media pill, the podcast and requests pills), marked
/// as the nav pill marks its picked tab: one highlight behind the whole tab
/// that slides to a new pick, stretches on the way and bounces as it lands
/// ([HighlightSlide]).
///
/// The highlight fills the row's height, so the bar's padding round the row
/// is the gap on every side. Tabs may differ in width, and may change width
/// as they are picked; the highlight follows them each frame. With [index]
/// outside the tabs the highlight fades away. Jumps with animations off. Give
/// each set of tabs shown in one place its own key, so the highlight never
/// slides from one set to another.
class ForkSlidingSwitcher extends StatefulWidget {
  final int index;
  final List<Widget> children;

  const ForkSlidingSwitcher({
    super.key,
    required this.index,
    required this.children,
  });

  /// The padding inside each tab, round its label.
  static const tabPadding = EdgeInsets.symmetric(horizontal: 14, vertical: 9);

  /// The colour of a tab's label or icon.
  static Color inkOf(ColorScheme cs, bool active) =>
      active ? cs.onSecondaryContainer : cs.onSurfaceVariant;

  @override
  State<ForkSlidingSwitcher> createState() => _ForkSlidingSwitcherState();
}

class _ForkSlidingSwitcherState extends State<ForkSlidingSwitcher>
    with SingleTickerProviderStateMixin, HighlightSlide {
  /// The tab last marked, which the highlight fades out on when none is.
  late int _marked = widget.index;

  bool get _marks => widget.index >= 0 && widget.index < widget.children.length;

  @override
  void didUpdateWidget(ForkSlidingSwitcher old) {
    super.didUpdateWidget(old);
    if (_marks) _marked = widget.index;
    slideTo(
      widget.index,
      old: old.index,
      count: widget.children.length,
      oldCount: old.children.length,
    );
  }

  @override
  Widget build(BuildContext context) {
    final color = forkHighlightColor(Theme.of(context));
    final tabs = [
      for (final (i, tab) in widget.children.indexed)
        ForkTabBounce(key: tab.key, active: i == widget.index, child: tab),
    ];
    return TweenAnimationBuilder<double>(
      tween: Tween(end: _marks ? 1 : 0),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 200),
      builder: (context, shown, _) => AnimatedBuilder(
        animation: slide,
        builder: (context, _) => _SlidingRow(
          highlight: (
            edges: edgesTo(_marked),
            bounce: bounce,
            pick: pick,
            left: navSlideLeft(slide.value),
            color: color.withValues(alpha: color.a * shown),
          ),
          direction: Directionality.of(context),
          children: tabs,
        ),
      ),
    );
  }
}

/// The highlight at one moment: its edges in tab slots, its bounce, which
/// slide this is and how much of it is left, and its colour.
typedef _Highlight = ({
  NavHighlightEdges edges,
  NavBounce bounce,
  int pick,
  double left,
  Color color,
});

class _SlidingRow extends MultiChildRenderObjectWidget {
  final _Highlight highlight;
  final TextDirection direction;

  const _SlidingRow({
    required this.highlight,
    required this.direction,
    required super.children,
  });

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSlidingRow(highlight, direction);

  @override
  void updateRenderObject(BuildContext context, _RenderSlidingRow row) {
    row
      ..highlight = highlight
      ..direction = direction;
  }
}

class _RowParentData extends ContainerBoxParentData<RenderBox> {}

/// Lays its tabs out side by side at their own widths, centred on the
/// tallest, and paints the highlight behind them.
class _RenderSlidingRow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _RowParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _RowParentData> {
  _RenderSlidingRow(this._highlight, this._direction);

  _Highlight _highlight;
  set highlight(_Highlight v) {
    if (v == _highlight) return;
    _highlight = v;
    markNeedsPaint();
  }

  TextDirection _direction;
  set direction(TextDirection v) {
    if (v == _direction) return;
    _direction = v;
    markNeedsLayout();
  }

  // The sliding highlight repaints only this row, not the bar's shadow and
  // glass or what shares their layer.
  @override
  bool get isRepaintBoundary => true;

  /// Each tab's leading edge, then the last one's trailing edge, measured
  /// from the side the row reads from.
  final List<double> _bounds = [];

  /// The highlight as last painted, before its bounce, and the slide that was
  /// part of.
  Rect? _painted;
  int? _paintedPick;

  /// How far this slide's start was from [_painted]: a tab that loses its
  /// sort icon as it is left shrinks at once, and the highlight must not
  /// jump with it.
  double _leftGap = 0;
  double _rightGap = 0;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _RowParentData) {
      child.parentData = _RowParentData();
    }
  }

  /// The tabs' room, each sized by [layout].
  Size _measure(BoxConstraints constraints, ChildLayouter layout) {
    final loose = BoxConstraints(maxHeight: constraints.maxHeight);
    var width = 0.0;
    var height = 0.0;
    for (var c = firstChild; c != null; c = childAfter(c)) {
      final s = layout(c, loose);
      width += s.width;
      if (s.height > height) height = s.height;
    }
    return Size(width, height);
  }

  @override
  void performLayout() {
    final room = _measure(constraints, ChildLayoutHelper.layoutChild);
    _bounds.clear();
    var x = 0.0;
    for (var c = firstChild; c != null; c = childAfter(c)) {
      _bounds.add(x);
      (c.parentData! as _RowParentData).offset = Offset(
        _direction == TextDirection.rtl ? room.width - x - c.size.width : x,
        (room.height - c.size.height) / 2,
      );
      x += c.size.width;
    }
    _bounds.add(x);
    size = constraints.constrain(room);
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.constrain(
    _measure(constraints, ChildLayoutHelper.dryLayoutChild),
  );

  /// A position in tab slots (tab i spans i to i + 1) in pixels.
  double _x(double slot) {
    final i = slot.floor().clamp(0, _bounds.length - 2);
    final x = _bounds[i] + (_bounds[i + 1] - _bounds[i]) * (slot - i);
    return _direction == TextDirection.rtl ? _bounds.last - x : x;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final h = _highlight;
    if (h.color.a > 0 && _bounds.length > 1) {
      final a = _x(h.edges.left);
      final b = _x(h.edges.right);
      final slots = Rect.fromLTRB(
        math.min(a, b),
        0,
        math.max(a, b),
        size.height,
      );
      if (h.pick != _paintedPick) {
        final before = _painted ?? slots;
        _leftGap = before.left - slots.left;
        _rightGap = before.right - slots.right;
        _paintedPick = h.pick;
      }
      final rest = Rect.fromLTRB(
        slots.left + _leftGap * h.left,
        0,
        slots.right + _rightGap * h.left,
        size.height,
      );
      _painted = rest;
      final rect = bouncedRect(rest, h.bounce).shift(offset);
      context.canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(rect.height / 2)),
        Paint()..color = h.color,
      );
    } else {
      _painted = null;
    }
    defaultPaint(context, offset);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  double computeMinIntrinsicWidth(double height) =>
      _sum((c) => c.getMinIntrinsicWidth(height));

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _sum((c) => c.getMaxIntrinsicWidth(height));

  @override
  double computeMinIntrinsicHeight(double width) =>
      _max((c) => c.getMinIntrinsicHeight(double.infinity));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _max((c) => c.getMaxIntrinsicHeight(double.infinity));

  double _sum(double Function(RenderBox) f) {
    var total = 0.0;
    var child = firstChild;
    while (child != null) {
      total += f(child);
      child = childAfter(child);
    }
    return total;
  }

  double _max(double Function(RenderBox) f) {
    var most = 0.0;
    var child = firstChild;
    while (child != null) {
      final v = f(child);
      if (v > most) most = v;
      child = childAfter(child);
    }
    return most;
  }
}
