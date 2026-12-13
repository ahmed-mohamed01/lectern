import 'dart:ui' as ui;

import 'package:absorb/widgets/fork/nav_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _icon(ForkNavIconKind kind, bool selected) => MaterialApp(
  home: Center(
    child: ForkNavIcon(kind: kind, selected: selected, color: Colors.white),
  ),
);

void main() {
  test('draws the nav bar\'s own icons and leaves others alone', () {
    expect(
      forkNavIconKind(const Icon(Icons.home_outlined)),
      ForkNavIconKind.home,
    );
    expect(
      forkNavIconKind(const Icon(Icons.library_books_rounded)),
      ForkNavIconKind.library,
    );
    expect(
      forkNavIconKind(const Icon(Icons.settings_outlined)),
      ForkNavIconKind.settings,
    );
    expect(forkNavIconKind(const Icon(Icons.star)), isNull);
    expect(forkNavIconKind(const SizedBox()), isNull);
  });

  for (final kind in ForkNavIconKind.values) {
    testWidgets('$kind plays its move once when picked', (tester) async {
      await tester.pumpWidget(_icon(kind, false));
      await tester.pumpWidget(_icon(kind, true));
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.hasRunningAnimations, isTrue);
      await tester.pumpAndSettle();
      expect(tester.hasRunningAnimations, isFalse);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('stays still with animations off', (tester) async {
    Widget still(bool selected) => MediaQuery(
      data: const MediaQueryData(disableAnimations: true),
      child: _icon(ForkNavIconKind.settings, selected),
    );
    await tester.pumpWidget(still(false));
    await tester.pumpWidget(still(true));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('the house stays in one piece as its roof hops', (tester) async {
    final key = GlobalKey();
    Widget house(bool selected) => MaterialApp(
      home: Center(
        child: RepaintBoundary(
          key: key,
          child: ForkNavIcon(
            kind: ForkNavIconKind.home,
            selected: selected,
            color: Colors.white,
            size: 240,
          ),
        ),
      ),
    );
    await tester.pumpWidget(house(false));
    await tester.pumpWidget(house(true));
    // Filled by now, with the roof still near the top of its hop.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    final box =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final alphas = await tester.runAsync(() async {
      final image = await box.toImage();
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      // Down a line beside the door, from under the roof to the floor.
      return [
        for (var y = 80; y < 200; y++)
          data!.getUint8((y * image.width + 80) * 4 + 3),
      ];
    });
    expect(alphas, everyElement(greaterThan(250)));
  });

  testWidgets('an icon left mid-move finishes it', (tester) async {
    await tester.pumpWidget(_icon(ForkNavIconKind.settings, false));
    await tester.pumpWidget(_icon(ForkNavIconKind.settings, true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpWidget(_icon(ForkNavIconKind.settings, false));
    // Past the fill's fade, so only the move can still be running.
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpAndSettle();
  });

  testWidgets('opens a layer only for a filled icon with cut-outs', (
    tester,
  ) async {
    Future<bool> layered(ForkNavIconKind kind, bool selected) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_icon(kind, selected));
      var found = false;
      expect(
        tester.renderObject(
          find.descendant(
            of: find.byType(ForkNavIcon),
            matching: find.byType(CustomPaint),
          ),
        ),
        paints..everything((method, args) {
          if (method == #saveLayer) found = true;
          return true;
        }),
      );
      return found;
    }

    expect(await layered(ForkNavIconKind.home, false), isFalse);
    expect(await layered(ForkNavIconKind.home, true), isTrue);
    expect(await layered(ForkNavIconKind.stats, true), isFalse);
  });
}
