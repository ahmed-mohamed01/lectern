import 'package:flutter/widgets.dart';

/// The covers still loading, and where each one is, so the cover on screen
/// downloads before the one below it.
///
/// A grid builds a screen past what it shows. Asked for newest first, those
/// rows downloaded ahead of the ones being looked at, which filled in from
/// the bottom in no order the eye could follow.
abstract final class CoverSight {
  static final _loading = <WaitingCover>{};

  static void add(WaitingCover cover) => _loading.add(cover);
  static void remove(WaitingCover cover) => _loading.remove(cover);

  /// Which of [waiting] to download next: those on screen from the top left,
  /// then the nearest to the screen. Null when no tile shows any of them,
  /// as for covers already scrolled away.
  static String? next(Iterable<String> waiting) {
    if (_loading.isEmpty) return null;
    final asked = waiting.toSet();
    String? best;
    (double, double, double)? bestAt;
    for (final cover in _loading) {
      if (!asked.contains(cover.url)) continue;
      final at = _place(cover);
      if (at == null || (bestAt != null && !_before(at, bestAt))) continue;
      best = cover.url;
      bestAt = at;
    }
    return best;
  }

  /// How far off screen, then top, then left. Null when it isn't showing.
  static (double, double, double)? _place(WaitingCover cover) {
    if (!cover.showing) return null;
    final context = cover.context;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final at = box.localToGlobal(Offset.zero);
    // Read without depending on it: this runs outside a build.
    final height = context.getInheritedWidgetOfExactType<MediaQuery>()?.data.size.height;
    if (height == null) return null;
    final bottom = at.dy + box.size.height;
    final off = bottom <= 0
        ? -bottom
        : at.dy >= height
            ? at.dy - height
            : -1.0;
    return (off, at.dy, at.dx);
  }

  static bool _before((double, double, double) a, (double, double, double) b) {
    if (a.$1 != b.$1) return a.$1 < b.$1;
    if (a.$2 != b.$2) return a.$2 < b.$2;
    return a.$3 < b.$3;
  }
}

/// A tile waiting for its cover.
abstract interface class WaitingCover {
  String get url;

  /// False on a tab that isn't the one open.
  bool get showing;
  BuildContext get context;
}
