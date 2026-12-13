import 'package:absorb/widgets/fork/back_gesture.dart';
import 'package:absorb/widgets/fork/held_insets.dart';
import 'package:absorb/widgets/fork/reader_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// Taps [finder] and returns the box [ForkTapOrigin] picked as the button.
Future<(Size, double)?> _pickedFor(WidgetTester tester, Finder finder) async {
  final at = tester.getCenter(finder);
  final result = HitTestResult();
  tester.binding.hitTestInView(result, at, tester.view.viewId);
  ForkTapOrigin.note(result);
  final picked = ForkTapOrigin.recent();
  return picked == null ? null : (picked.$1.size, picked.$2);
}

Widget _app(Widget child) => MaterialApp(home: Scaffold(body: Center(child: child)));

void main() {
  testWidgets('a Material Read button: its rounded shape', (tester) async {
    await tester.pumpWidget(_app(SizedBox(
      width: 300,
      height: 52,
      child: Material(
        color: Colors.orange,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(onTap: () {}, child: const Center(child: Icon(Icons.menu_book_rounded))),
      ),
    )));
    final picked = await _pickedFor(tester, find.byIcon(Icons.menu_book_rounded));
    expect(picked, isNotNull);
    expect(picked!.$1, const Size(300, 52));
    expect(picked.$2, 16);
  });

  testWidgets('a card button drawn as a rounded Container', (tester) async {
    await tester.pumpWidget(_app(GestureDetector(
      onTap: () {},
      child: Container(
        width: 160,
        height: 44,
        decoration: BoxDecoration(color: Colors.grey, borderRadius: BorderRadius.circular(10)),
        child: const Row(children: [Icon(Icons.menu_book_rounded), Text('Read')]),
      ),
    )));
    final picked = await _pickedFor(tester, find.text('Read'));
    expect(picked, isNotNull);
    expect(picked!.$1, const Size(160, 44));
    expect(picked.$2, 10);
  });

  testWidgets('a plain icon button: its touch target', (tester) async {
    await tester.pumpWidget(_app(Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {},
        child: const SizedBox(width: 48, height: 48, child: Center(child: Icon(Icons.menu_book_outlined))),
      ),
    )));
    final picked = await _pickedFor(tester, find.byIcon(Icons.menu_book_outlined));
    expect(picked, isNotNull);
    expect(picked!.$1, const Size(48, 48));
  });

  testWidgets('a button gone from the screen is not used', (tester) async {
    await tester.pumpWidget(_app(Material(
      borderRadius: BorderRadius.circular(8),
      child: const SizedBox(width: 100, height: 40, child: Icon(Icons.menu_book_rounded)),
    )));
    await _pickedFor(tester, find.byIcon(Icons.menu_book_rounded));
    await tester.pumpWidget(_app(const SizedBox()));
    expect(ForkTapOrigin.recent(), isNull);
  });

  group('the way a closing book travels', () {
    const full = Rect.fromLTWH(0, 0, 400, 900);

    for (final (side, button) in [
      ('right', const Rect.fromLTWH(332, 780, 48, 48)),
      ('left', const Rect.fromLTWH(20, 780, 48, 48)),
      ('top right', const Rect.fromLTWH(332, 60, 48, 48)),
    ]) {
      test('to a button on the $side: an S, inside the screen', () {
        expect(forkBookFrame(button, full, 1), full);
        expect(forkBookFrame(button, full, 0), button);
        final way = button.center - full.center;
        var across = 0.0, along = 0.0;
        var dropsFirst = false, sweepsAhead = false;
        for (var i = 99; i > 0; i--) {
          final frame = forkBookFrame(button, full, i / 100);
          expect(frame.left, greaterThanOrEqualTo(-0.001));
          expect(frame.top, greaterThanOrEqualTo(-0.001));
          expect(frame.right, lessThanOrEqualTo(400.001));
          expect(frame.bottom, lessThanOrEqualTo(900.001));
          final x = (frame.center.dx - 200) / way.dx;
          final y = (frame.center.dy - 450) / way.dy;
          // Never back the way it came.
          expect(x, greaterThanOrEqualTo(across - 0.001));
          expect(y, greaterThanOrEqualTo(along - 0.001));
          across = x;
          along = y;
          if (y - x > 0.1) {
            dropsFirst = true;
            expect(sweepsAhead, isFalse);
          }
          if (x - y > 0.1) sweepsAhead = true;
        }
        expect(dropsFirst, isTrue);
        expect(sweepsAhead, isTrue);
      });
    }
  });

  testWidgets('a book opens out of its button and closes back into it', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(
        platform: TargetPlatform.android,
        pageTransitionsTheme: const PageTransitionsTheme(builders: {
          TargetPlatform.android: ForkPageTransitionsBuilder(),
        }),
      ),
      home: Scaffold(
        body: Center(
          child: Builder(builder: (context) => SizedBox(
            width: 200,
            height: 52,
            child: Material(
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                onTap: () => Navigator.of(context).push(
                  forkReaderRoute<void>(context, (_) => const Scaffold(body: Text('page'))),
                ),
                child: const Center(child: Text('Read')),
              ),
            ),
          )),
        ),
      ),
    ));
    // Test taps skip the app's binding, which notes the button itself.
    await _pickedFor(tester, find.text('Read'));
    final before = tester.getTopLeft(find.text('Read'));
    await tester.tap(find.text('Read'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    // The screen behind stays put while the book grows over it.
    expect(tester.getTopLeft(find.text('Read', skipOffstage: false)), before);
    await tester.pumpAndSettle();
    expect(find.text('page'), findsOneWidget);
    final route = ModalRoute.of(tester.element(find.text('page')))!;
    expect(route.runtimeType.toString(), startsWith('_ForkReaderRoute'));
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pump();
    // Shrinking, not a jump to gone.
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.text('page'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('page'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pump(ForkHeldInsets.grace);
  });

  for (final grown in [true, false]) {
    final kind = grown ? 'grown from its button' : 'opened as a page';
    testWidgets('a book $kind leaves the bars\' room to the screen behind', (tester) async {
      const bars = FakeViewPadding(top: 72, bottom: 96);
      tester.view.padding = bars;
      tester.view.viewPadding = bars;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(
          platform: TargetPlatform.android,
          pageTransitionsTheme: const PageTransitionsTheme(builders: {
            TargetPlatform.android: ForkPageTransitionsBuilder(),
          }),
        ),
        home: ForkHeldInsets(
          child: Material(
            child: SafeArea(
              child: Align(
                alignment: Alignment.bottomRight,
                child: Builder(builder: (context) => InkWell(
                  onTap: () => Navigator.of(context).push(
                    forkReaderRoute<void>(context, (_) => const Scaffold(body: Text('page'))),
                  ),
                  child: const SizedBox.square(dimension: 48, child: Text('Read')),
                )),
              ),
            ),
          ),
        ),
      ));
      final button = find.byType(InkWell, skipOffstage: false);
      // Only its height: opened as a page, the screen behind slides aside.
      final before = tester.getRect(button).top;
      if (grown) await _pickedFor(tester, find.text('Read'));
      await tester.tap(find.text('Read'));
      await tester.pumpAndSettle();

      // The reader hides the bars: it gets their room, the button stays.
      tester.view.padding = FakeViewPadding.zero;
      tester.view.viewPadding = FakeViewPadding.zero;
      await tester.pump();
      expect(MediaQuery.paddingOf(tester.element(find.text('page'))), EdgeInsets.zero);
      expect(tester.getRect(button).top, before);

      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      expect(find.text('page'), findsNothing);
      expect(tester.getRect(button).top, before, reason: 'the bars are not back yet');

      tester.view.padding = bars;
      tester.view.viewPadding = bars;
      await tester.pump();
      expect(tester.getRect(button).top, before);

      // Held no longer than it takes the bars to return.
      await tester.pump(ForkHeldInsets.grace);
      tester.view.padding = FakeViewPadding.zero;
      tester.view.viewPadding = FakeViewPadding.zero;
      await tester.pump();
      expect(tester.getRect(button).top, isNot(before));
    });
  }

  testWidgets('turning the phone while reading never holds the barless room', (tester) async {
    const bars = FakeViewPadding(top: 72, bottom: 96);
    void show(Size size, FakeViewPadding padding) {
      tester.view.physicalSize = size;
      tester.view.padding = padding;
      tester.view.viewPadding = padding;
    }

    const upright = Size(1200, 2400), sideways = Size(2400, 1200);
    addTearDown(tester.view.reset);
    show(upright, bars);
    late EdgeInsets room;
    await tester.pumpWidget(MaterialApp(
      home: ForkHeldInsets(child: Builder(builder: (context) {
        room = MediaQuery.paddingOf(context);
        return const SizedBox();
      })),
    ));
    final before = room;
    expect(before.top, greaterThan(0));

    ForkHeldInsets.readerOpened();
    show(upright, FakeViewPadding.zero);
    await tester.pump();
    expect(room, before);
    show(sideways, FakeViewPadding.zero);
    await tester.pump();
    expect(room, EdgeInsets.zero);
    // Turned back: the room from before the book again.
    show(upright, FakeViewPadding.zero);
    await tester.pump();
    expect(room, before);

    // Closed sideways: the bars' room returns with them, not a second later.
    show(sideways, FakeViewPadding.zero);
    await tester.pump();
    ForkHeldInsets.readerClosed();
    show(sideways, bars);
    await tester.pump();
    expect(room, before);
    await tester.pump(ForkHeldInsets.grace);
    expect(room, before);
  });

  testWidgets('a closing page is snapshotted only once it is still', (tester) async {
    late BuildContext page;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(
        platform: TargetPlatform.android,
        pageTransitionsTheme: const PageTransitionsTheme(builders: {
          TargetPlatform.android: ForkPageTransitionsBuilder(),
        }),
      ),
      home: Builder(builder: (context) => Material(child: Center(child: InkWell(
        onTap: () => Navigator.of(context).push(forkReaderRoute<void>(context, (_) => Builder(builder: (context) {
          page = context;
          return const Scaffold(body: Text('page'));
        }))),
        child: Semantics(button: true, child: const SizedBox.square(dimension: 48, child: Text('Read'))),
      )))),
    ));
    await _pickedFor(tester, find.text('Read'));
    await tester.tap(find.text('Read'));
    await tester.pumpAndSettle();
    bool snapshots() => tester.widget<SnapshotWidget>(find.byType(SnapshotWidget).last).controller.allowSnapshotting;
    expect(snapshots(), isFalse);

    const ForkPageStill(false, color: Colors.white).dispatch(page);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(snapshots(), isFalse, reason: 'the live web view still shows');
    const ForkPageStill(true, color: Colors.white).dispatch(page);
    await tester.pump(const Duration(milliseconds: 16));
    expect(snapshots(), isTrue);
    await tester.pumpAndSettle();
    await tester.pump(ForkHeldInsets.grace);
    expect(tester.takeException(), isNull);
  });
}
