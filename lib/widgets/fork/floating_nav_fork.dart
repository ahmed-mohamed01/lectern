import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../../services/fork/haptics.dart';
import '../../services/native_tab_bar.dart';
import '../expressive_floating_nav.dart';
import 'frosted_pill.dart';
import 'highlight_slide.dart';
import 'nav_icons.dart';

/// The pill's side padding, which the tab slots sit inside. Upstream's.
const _sidePadding = 8.0;

/// Fork: `ExpressiveFloatingNav.build` returns this instead of its own pill
/// (one-line hook). A copy of upstream's build and `_tab`, except that:
/// - there is no gap over the pill;
/// - the pill is frosted glass ([ForkFrostedPill]) instead of a 94% fill;
/// - one highlight behind the picked tab's whole slot, icon and label,
///   slides and stretches to a new tab ([_ForkNavHighlight]), instead of
///   `ExpressiveNavHighlight`'s rolling shape round the icon;
/// - the icons are drawn and move when picked ([ForkNavIcon]), and sit closer
///   to their labels;
/// - a tap gives haptic feedback.
///
/// Its other sizes, shrink-on-scroll and the `NativeTabBar` widths are
/// upstream's; see FORK_NOTES.md, Copies and bypasses.
Widget forkFloatingNav(BuildContext context, ExpressiveFloatingNav nav) {
  // Upstream's private sizes, copied, less its 4 dp gap above the pill: the
  // mini player's own margin is the gap there, the same as over the card.
  const tall = 64.0;
  const short = 48.0;
  const gapBelow = 8.0;

  final mq = MediaQuery.of(context);
  final count = nav.destinations.length;
  final available = mq.size.width - mq.padding.left - mq.padding.right - 40;
  final wide = math.min(available, 560.0);
  final narrow = math.min(wide, count * 60.0 + _sidePadding * 2);
  final textScaler = mq.textScaler.clamp(maxScaleFactor: 1.15);
  NativeTabBar.pillWide = wide;
  NativeTabBar.pillNarrow = nav.compact ? wide : narrow;

  return SizedBox(
    height: (nav.compact ? short : tall) + gapBelow + mq.padding.bottom,
    child: Padding(
      padding: EdgeInsets.only(bottom: gapBelow + mq.padding.bottom),
      child: Align(
        alignment: Alignment.bottomCenter,
        child: AnimatedBuilder(
          animation: nav.reveal,
          builder: (context, _) {
            final t = nav.compact
                ? 0.0
                : Curves.easeOut.transform(nav.reveal.value.clamp(0.0, 1.0));
            // Not grouped: what slides away under it (the mini player, the
            // pages' switchers) shows blurred through it.
            return ForkFrostedPill(
              grouped: false,
              tucksAway: false,
              child: SizedBox(
                width: lerpDouble(narrow, wide, t),
                height: lerpDouble(short, tall, t),
                // The sliding highlight repaints only the tabs, not the
                // pill's shadow and glass or what shares their layer.
                child: RepaintBoundary(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: _sidePadding,
                    ),
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned.fill(
                          child: _ForkNavHighlight(
                            index: nav.selectedIndex,
                            count: count,
                          ),
                        ),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var i = 0; i < count; i++)
                              Expanded(
                                key: _tabKey(nav, i),
                                child: _tab(context, nav, i, t, textScaler),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
}

/// Keeps a tab's state its own when a tab before it comes or goes, so one that
/// only moved doesn't replay its bounce.
Key _tabKey(ExpressiveFloatingNav nav, int i) {
  final label = nav.destinations[i].label;
  final first = nav.destinations.indexWhere((d) => d.label == label);
  return first == i ? ValueKey(label) : ValueKey(i);
}

Widget _tab(
  BuildContext context,
  ExpressiveFloatingNav nav,
  int i,
  double t,
  TextScaler textScaler,
) {
  final theme = Theme.of(context);
  final cs = theme.colorScheme;
  final barTheme = theme.navigationBarTheme;
  final d = nav.destinations[i];
  final selected = i == nav.selectedIndex;
  // Drawn by the fork so its parts can move when picked; others as is.
  final kind = forkNavIconKind(d.icon);
  final states = <WidgetState>{if (selected) WidgetState.selected};
  final iconTheme =
      barTheme.iconTheme?.resolve(states) ??
      IconThemeData(
        size: 24,
        color: selected ? cs.primary : cs.onSurfaceVariant,
      );
  final baseLabel =
      barTheme.labelTextStyle?.resolve(states) ??
      theme.textTheme.labelMedium?.copyWith(
        color: cs.onSurfaceVariant,
        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
      );
  // The app's theme has one grey for every label, too faint on the highlight.
  final labelStyle = selected
      ? baseLabel?.copyWith(color: ForkSlidingSwitcher.inkOf(cs, true))
      : baseLabel;
  return Semantics(
    button: true,
    selected: selected,
    label: d.label,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      // Upstream's pill taps silently; the fork's switchers tap back.
      onTap: () {
        ForkHaptics.tap();
        nav.onSelected(i);
      },
      onLongPress: () => nav.onLongPress(i),
      // Icon and label sit close together, centred in the highlight, so its
      // gap above them matches the gap below.
      child: ForkTabBounce(
        active: selected,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              width: 56,
              height: 24,
              child: Center(
                child: kind != null
                    ? ForkNavIcon(
                        kind: kind,
                        selected: selected,
                        color: iconTheme.color ?? cs.onSurfaceVariant,
                        size: iconTheme.size ?? 24,
                      )
                    : IconTheme.merge(
                        data: iconTheme,
                        child: selected ? (d.selectedIcon ?? d.icon) : d.icon,
                      ),
              ),
            ),
            if (t > 0)
              ClipRect(
                child: Align(
                  alignment: Alignment.topCenter,
                  heightFactor: t,
                  child: Opacity(
                    opacity: t,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 2, left: 2, right: 2),
                      child: ExcludeSemantics(
                        child: Text(
                          d.label,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.fade,
                          textScaler: textScaler,
                          style: labelStyle,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

/// The picked tab's highlight: fills its slot (inset a little from the
/// pill's edge) and slides to a new pick, stretching on the way
/// and bouncing as it lands ([HighlightSlide]). Jumps with animations off. Draws nothing for an
/// index outside the tabs.
class _ForkNavHighlight extends StatefulWidget {
  final int index;
  final int count;

  const _ForkNavHighlight({required this.index, required this.count});

  @override
  State<_ForkNavHighlight> createState() => _ForkNavHighlightState();
}

class _ForkNavHighlightState extends State<_ForkNavHighlight>
    with SingleTickerProviderStateMixin, HighlightSlide {
  /// The gap round the highlight, the same on every side of the pill: its
  /// corners then run parallel to the pill's.
  static const _inset = 6.0;

  @override
  void didUpdateWidget(_ForkNavHighlight old) {
    super.didUpdateWidget(old);
    slideTo(
      widget.index,
      old: old.index,
      count: widget.count,
      oldCount: old.count,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.index < 0 || widget.index >= widget.count) {
      return const SizedBox.shrink();
    }
    final color = forkHighlightColor(Theme.of(context));
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return LayoutBuilder(
      builder: (context, box) {
        final slot = box.maxWidth / widget.count;
        return AnimatedBuilder(
          animation: slide,
          builder: (context, _) {
            final e = edgesTo(widget.index);
            // Reaches past the slot into the side padding, so an end tab's
            // gap to the pill's edge matches the top and bottom.
            const reach = _sidePadding - _inset;
            final from = e.left * slot - reach;
            final to = e.right * slot + reach;
            return Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fromRect(
                  rect: bouncedRect(
                    Rect.fromLTRB(
                      rtl ? box.maxWidth - to : from,
                      _inset,
                      rtl ? box.maxWidth - from : to,
                      box.maxHeight - _inset,
                    ),
                    bounce,
                  ),
                  child: DecoratedBox(
                    decoration: ShapeDecoration(
                      color: color,
                      shape: const StadiumBorder(),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
