import 'package:absorb/widgets/fork/nav_highlight_motion.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const fromHome = NavHighlightEdges.at(0);

  test('starts where it was and lands on the new tab', () {
    expect(NavHighlightEdges.lerp(fromHome, 2, 0), fromHome);
    expect(
      NavHighlightEdges.lerp(fromHome, 2, 1),
      const NavHighlightEdges.at(2),
    );
  });

  test('moving right, the right edge leads and it stretches mid-way', () {
    final mid = NavHighlightEdges.lerp(fromHome, 2, 0.3);
    expect(mid.right - 1, greaterThan(mid.left));
    expect(mid.right - mid.left, greaterThan(1));
  });

  test('moving left, the left edge leads', () {
    const fromStats = NavHighlightEdges.at(3);
    final mid = NavHighlightEdges.lerp(fromStats, 0, 0.3);
    expect(3 - mid.left, greaterThan(4 - mid.right));
    expect(mid.right - mid.left, greaterThan(1));
  });

  test('never narrower than a tab while it moves', () {
    for (var t = 0.0; t <= 1; t += 0.05) {
      final e = NavHighlightEdges.lerp(fromHome, 3, t);
      expect(e.right - e.left, greaterThanOrEqualTo(1 - 1e-9), reason: 't=$t');
    }
  });

  test('an interrupted slide carries on from where it is', () {
    final mid = NavHighlightEdges.lerp(fromHome, 3, 0.4);
    expect(NavHighlightEdges.lerp(mid, 1, 0), mid);
    expect(NavHighlightEdges.lerp(mid, 1, 1), const NavHighlightEdges.at(1));
  });

  group('bounce', () {
    test('is at rest before the slide lands and at the end', () {
      for (final t in [0.0, 0.2, 1.0]) {
        expect(NavBounce.at(t).wide, closeTo(1, 1e-9), reason: 't=$t');
        expect(NavBounce.at(t).tall, closeTo(1, 1e-9), reason: 't=$t');
      }
    });

    test('squashes wide, then springs back narrow, and stays subtle', () {
      final wide = [for (var t = 0.0; t <= 1; t += 0.01) NavBounce.at(t).wide];
      final most = wide.reduce((a, b) => a > b ? a : b);
      final least = wide.reduce((a, b) => a < b ? a : b);
      expect(most, inInclusiveRange(1.05, 1.12));
      expect(least, inInclusiveRange(0.95, 0.99));
      expect(wide.indexOf(most), lessThan(wide.indexOf(least)));
    });

    test('an interrupted bounce carries on from where it is', () {
      final mid = NavBounce.at(0.4);
      expect(NavBounce.at(0, from: mid).wide, closeTo(mid.wide, 1e-9));
      expect(NavBounce.at(1, from: mid).wide, closeTo(1, 1e-9));
    });
  });

  test('the slide itself ends at 300 ms', () {
    expect(navSlidePart(300 / 700), closeTo(1, 1e-9));
    expect(navSlidePart(150 / 700), closeTo(0.5, 1e-9));
  });
}
