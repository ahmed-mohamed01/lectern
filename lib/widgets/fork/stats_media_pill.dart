import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../services/fork/haptics.dart';
import '../../services/native_tab_bar.dart';
import 'frosted_pill.dart';

// Fork-owned: the Stats screen's All / Listening / Reading picker as a
// floating pill at the bottom, drawn like the Library's Series / Authors tabs
// (see FORK_NOTES.md).

/// Room the Stats list leaves below its last card so it scrolls clear of the pill.
const double forkStatsMediaPillClearance = 84;

class ForkStatsMediaPill extends StatelessWidget {
  const ForkStatsMediaPill({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.hideOnScroll = false,
  });

  /// The picked option's value.
  final String value;

  /// Each option's value and label, in order.
  final List<({String value, String label})> options;
  final ValueChanged<String> onChanged;

  /// Slides away under the page's edge as a scroll down shrinks the nav
  /// pill, narrowing with it, and back with it: the Library switcher's
  /// motion. Only on a tab in the shell, whose scrolling drives the pill.
  final bool hideOnScroll;

  @override
  Widget build(BuildContext context) {
    // Beside Expressive's floating tab pill, the Library switcher's look and
    // motion; otherwise the older rounded bar.
    if (!NativeTabBar.floatingPill) return _rounded(context);
    final cs = Theme.of(context).colorScheme;
    final bar = RepaintBoundary(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: ForkFrostedPill(
            padding: const EdgeInsets.all(5),
            tucksAway: hideOnScroll,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: ForkSlidingSwitcher(
                index: options.indexWhere((o) => o.value == value),
                children: [for (final option in options) _tab(cs, option)],
              ),
            ),
          ),
        ),
      ),
    );
    if (!hideOnScroll) return bar;
    // As `library_screen.dart` moves its switcher: translate only (no
    // Opacity layer over the blur), nothing drawn once basically hidden.
    return ValueListenableBuilder<double>(
      valueListenable: NativeTabBar.pillReveal,
      child: bar,
      builder: (_, reveal, child) {
        if (reveal < 0.02) return const SizedBox.shrink();
        return IgnorePointer(
          ignoring: reveal < 0.5,
          child: Transform.translate(
            offset: Offset(0, (1 - reveal) * 80),
            child: NativeTabBar.pillWide > 0
                ? Center(
                    child: SizedBox(
                      width: NativeTabBar.pillWidthAt(reveal),
                      child: FittedBox(fit: BoxFit.scaleDown, child: child),
                    ),
                  )
                : child,
          ),
        );
      },
    );
  }

  Widget _tab(ColorScheme cs, ({String value, String label}) option) {
    final active = option.value == value;
    return Semantics(
      button: true,
      selected: active,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: active
            ? null
            : () {
                ForkHaptics.tap();
                onChanged(option.value);
              },
        child: Padding(
          padding: ForkSlidingSwitcher.tabPadding,
          child: Text(
            option.label,
            maxLines: 1,
            softWrap: false,
            style: TextStyle(
              fontSize: 13,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color: ForkSlidingSwitcher.inkOf(cs, active),
            ),
          ),
        ),
      ),
    );
  }

  Widget _rounded(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return RepaintBoundary(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: cs.surface.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: cs.primary.withValues(alpha: 0.25)),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [for (final option in options) _pill(cs, option)],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _pill(ColorScheme cs, ({String value, String label}) option) {
    final active = option.value == value;
    return Semantics(
      button: true,
      selected: active,
      child: GestureDetector(
        onTap: active
            ? null
            : () {
                ForkHaptics.tap();
                onChanged(option.value);
              },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeInOut,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: active
                ? cs.primary.withValues(alpha: 0.15)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            option.label,
            maxLines: 1,
            softWrap: false,
            style: TextStyle(
              fontSize: 13,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color: active ? cs.primary : cs.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}
