import 'package:absorb/services/player_settings.dart';
import 'package:absorb/widgets/fork/cached_text.dart';
import 'package:absorb/widgets/fork/deferred_grid_cell.dart';
import 'package:absorb/widgets/fork/eased_progress.dart';
import 'package:absorb/widgets/fork/fast_scroller.dart' show ForkCoverPlaceholder;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:absorb/services/fork/cover_cache.dart';

double _barValue(WidgetTester tester) => tester
    .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
    .value!;

void main() {
  late bool ebook, explicit, eink;
  setUp(() {
    ebook = PlayerSettings.showEbookBadge;
    explicit = PlayerSettings.showExplicitBadge;
    eink = PlayerSettings.einkMode;
  });
  tearDown(() {
    PlayerSettings.showEbookBadge = ebook;
    PlayerSettings.showExplicitBadge = explicit;
    PlayerSettings.einkMode = eink;
  });

  testWidgets('a badge setting change rebuilds a memoized tile',
      (tester) async {
    var builds = 0;
    Widget cell() => MaterialApp(
          home: Builder(
            builder: (context) => DeferredGridCell(
              memo: ('item', coverGridTileSettings(context)),
              builder: (_) {
                builds++;
                return const SizedBox();
              },
            ),
          ),
        );
    await tester.pumpWidget(cell());
    expect(builds, 1);
    await tester.pumpWidget(cell());
    expect(builds, 1, reason: 'same item and settings keep the tile');
    PlayerSettings.showEbookBadge = !PlayerSettings.showEbookBadge;
    await tester.pumpWidget(cell());
    expect(builds, 2);
    PlayerSettings.showExplicitBadge = !PlayerSettings.showExplicitBadge;
    await tester.pumpWidget(cell());
    expect(builds, 3);
  });

  group('cells queued during a scroll', () {
    final controller = ScrollController();

    Widget grid(int cells) => MaterialApp(
          home: SingleChildScrollView(
            controller: controller,
            child: Column(children: [
              for (var i = 0; i < cells; i++)
                SizedBox(
                  height: 10,
                  child: DeferredGridCell(
                      memo: i, builder: (_) => Text('$i')),
                ),
            ]),
          ),
        );

    Future<void> queue30(WidgetTester tester) async {
      await tester.pumpWidget(grid(0));
      (controller.position as ScrollPositionWithSingleContext)
          .updateUserScrollDirection(ScrollDirection.reverse);
      await tester.pumpWidget(grid(30));
      expect(DeferredGridCellQueue.pending, 30);
      expect(find.byType(Text), findsNothing);
    }

    testWidgets('a long backlog clears within a few frames', (tester) async {
      await queue30(tester);
      var frames = 0;
      while (DeferredGridCellQueue.pending > 0 && frames < 20) {
        await tester.pump(const Duration(milliseconds: 8));
        frames++;
      }
      expect(frames, lessThanOrEqualTo(6));
      expect(find.byType(Text), findsNWidgets(30));
      expect(DeferredGridCellQueue.holdsPosition, isFalse);
    });

    testWidgets('a tile taking over from a placeholder never blinks', (tester) async {
      final state = ForkFastScroll()..sparseListing = 'books';
      addTearDown(state.dispose);
      state.sparse.reset('books', 200);
      Widget cell(Widget child) => MaterialApp(
            home: SingleChildScrollView(
              controller: controller,
              child: SizedBox(height: 900, width: 100, child: child),
            ),
          );
      await tester.pumpWidget(
          cell(ForkSparsePlaceholder(state: state, index: 90, ratio: 1)));
      (controller.position as ScrollPositionWithSingleContext)
          .updateUserScrollDirection(ScrollDirection.reverse);
      await tester.pumpWidget(cell(DeferredGridCell(
          memo: 0, fastScroll: state, builder: (_) => const Text('tile'))));
      expect(find.byType(ForkCoverPlaceholder), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 8));
      expect(find.text('tile'), findsOneWidget);
      expect(find.byType(ForkCoverPlaceholder), findsNothing);
    });

    testWidgets('the queue lets go of the scroll position', (tester) async {
      await queue30(tester);
      expect(DeferredGridCellQueue.holdsPosition, isTrue);
      await tester.pumpWidget(const SizedBox());
      expect(DeferredGridCellQueue.pending, 0);
      expect(DeferredGridCellQueue.holdsPosition, isFalse);
    });
  });

  testWidgets('a tile\'s cached lines read as one label', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: Semantics(
          container: true,
          child: const SizedBox(
            width: 120,
            child: Column(children: [
              CachedLineText('Dune'),
              CachedLineText('Frank Herbert'),
            ]),
          ),
        ),
      ),
    ));
    expect(find.bySemanticsLabel('Dune\nFrank Herbert'), findsOneWidget);
    handle.dispose();
  });

  group('cover progress', () {
    Widget bar(String id, double value) => MaterialApp(
          home: SizedBox(
            width: 100,
            child: EasedCoverProgress(
                key: ValueKey(id), value: value, color: Colors.blue),
          ),
        );

    testWidgets('a reordered tile shows its own progress at once',
        (tester) async {
      await tester.pumpWidget(bar('a', 0.2));
      await tester.pumpWidget(bar('b', 0.9));
      expect(_barValue(tester), 0.9);
    });

    testWidgets('the same book eases to its new position', (tester) async {
      PlayerSettings.einkMode = false;
      await tester.pumpWidget(bar('a', 0.2));
      await tester.pumpWidget(bar('a', 0.9));
      await tester.pump(const Duration(milliseconds: 50));
      expect(_barValue(tester), allOf(greaterThan(0.2), lessThan(0.9)));
      await tester.pumpAndSettle();
    });

    testWidgets('e-ink mode jumps', (tester) async {
      PlayerSettings.einkMode = true;
      await tester.pumpWidget(bar('a', 0.2));
      await tester.pumpWidget(bar('a', 0.9));
      await tester.pump();
      expect(_barValue(tester), 0.9);
    });
  });

  test('a cover keeps its cache key when the media proxy moves port', () {
    const a = 'http://127.0.0.1:40123/0a1b2c3d4e5f/api/v1/books/7/thumbnail?medium=audio';
    const b = 'http://127.0.0.1:51877/0a1b2c3d4e5f/api/v1/books/7/thumbnail?medium=audio';
    expect(CoverCache.keyFor(a), CoverCache.keyFor(b));
    expect(CoverCache.keyFor(a), isNot(CoverCache.keyFor(a.replaceFirst('/7/', '/8/'))));
    const abs = 'https://abs.example.com/api/items/7/cover?width=400';
    expect(CoverCache.keyFor(abs), abs);
  });
}
