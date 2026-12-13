import 'package:absorb/services/native_tab_bar.dart';
import 'package:absorb/widgets/fork/frosted_pill.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

ColorScheme _scheme(Brightness b, Color surface) => ColorScheme.fromSeed(
  seedColor: Colors.teal,
  brightness: b,
).copyWith(surface: surface);

void main() {
  test('the glass is a step lighter than the page on every theme', () {
    for (final cs in [
      _scheme(Brightness.dark, const Color(0xFF0E0E0E)),
      _scheme(Brightness.dark, Colors.black),
      _scheme(Brightness.light, const Color(0xFFF6F6F6)),
    ]) {
      final glass = ForkGlass.tint(cs).withValues(alpha: 1);
      expect(
        glass.computeLuminance(),
        greaterThan(cs.surface.computeLuminance()),
      );
    }
  });

  testWidgets('a switcher loses its shadow as it tucks away', (tester) async {
    addTearDown(() => NativeTabBar.pillReveal.value = 1);
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: ForkFrostedPill(child: SizedBox(width: 80, height: 40)),
        ),
      ),
    );
    double shadow() => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((p) => p.painter)
        .whereType<ForkGlassShadow>()
        .expand((p) => p.shadows)
        .fold(0, (sum, s) => sum + s.color.a);
    expect(shadow(), greaterThan(0));
    NativeTabBar.pillReveal.value = 0.02;
    await tester.pump();
    expect(shadow(), 0);
  });

  test('on black, where no shadow shows, the glass and its edge stand out', () {
    final cs = _scheme(Brightness.dark, Colors.black);
    double contrast(Color a, Color b) =>
        (a.computeLuminance() + 0.05) / (b.computeLuminance() + 0.05);
    final glass = ForkGlass.tint(cs).withValues(alpha: 1);
    expect(contrast(glass, Colors.black), greaterThan(1.4));
    expect(
      contrast(Color.alphaBlend(ForkGlass.edge(cs), glass), Colors.black),
      greaterThan(3),
    );
    // And the labels still read on it.
    expect(contrast(cs.onSurfaceVariant, glass), greaterThan(4.5));
  });

  testWidgets('the shadow falls round the bar, never behind its glass', (
    tester,
  ) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      Center(
        child: RepaintBoundary(
          key: key,
          child: const Padding(
            padding: EdgeInsets.all(40),
            child: CustomPaint(
              painter: ForkGlassShadow([
                BoxShadow(
                  color: Colors.black,
                  blurRadius: 24,
                  offset: Offset(0, 8),
                ),
              ]),
              child: SizedBox(width: 120, height: 40, child: SizedBox.expand()),
            ),
          ),
        ),
      ),
    );
    final box =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final alphaAt = await tester.runAsync(() async {
      final image = await box.toImage();
      final data = await image.toByteData();
      return (int x, int y) => data!.getUint8((y * image.width + x) * 4 + 3);
    });
    expect(alphaAt!(100, 60), 0);
    expect(alphaAt(100, 86), greaterThan(40));
  });
}
