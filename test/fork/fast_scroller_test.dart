import 'package:absorb/widgets/fork/deferred_grid_cell.dart';
import 'package:absorb/widgets/fork/fast_scroller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _buckets = [
  ForkJumpBucket(key: 'A', rail: 'A', bubble: 'A books', index: 0, major: true),
  ForkJumpBucket(
    key: 'M',
    rail: 'M',
    bubble: 'M books',
    index: 11,
    major: true,
  ),
  ForkJumpBucket(
    key: 'Z',
    rail: 'Z',
    bubble: 'Z books',
    index: 44,
    major: true,
  ),
];

void main() {
  late ForkFastScroll state;
  late ScrollController controller;

  setUp(() {
    state = ForkFastScroll();
    controller = ScrollController();
  });

  Future<void> mount(
    WidgetTester tester, {
    int count = 50,
    bool deferred = false,
    VoidCallback? onBackgroundTap,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onBackgroundTap,
                child: NotificationListener<ScrollNotification>(
                  onNotification: (notification) {
                    state.noteScroll(notification);
                    return false;
                  },
                  child: ListView.builder(
                    controller: controller,
                    itemCount: count,
                    itemExtent: 100,
                    cacheExtent: 0,
                    itemBuilder: (_, index) => deferred
                        ? DeferredGridCell(
                            fastScroll: state,
                            memo: index,
                            builder: (_) => Text('Cell $index'),
                          )
                        : Text('Cell $index'),
                  ),
                ),
              ),
              Positioned(
                top: 136,
                bottom: 80,
                right: 0,
                width: 132,
                child: ForkFastScroller(
                  state: state,
                  controller: controller,
                  total: count,
                  buckets: _buckets,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> show(WidgetTester tester) async {
    controller.jumpTo(100);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    state.dispose();
    controller.dispose();
  }

  testWidgets('shows on scroll and the hidden handle passes touches through', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    var taps = 0;
    await mount(tester, onBackgroundTap: () => taps++);
    expect(find.bySemanticsLabel('Fast scroll'), findsNothing);
    await show(tester);
    expect(find.bySemanticsLabel('Fast scroll'), findsOneWidget);
    final handle = tester.getCenter(find.byIcon(Icons.unfold_more));
    await tester.pump(const Duration(milliseconds: 1290));
    expect(state.visible, isTrue);
    await tester.pump(const Duration(milliseconds: 10));
    expect(state.visible, isFalse);
    // The live tree: the widget finder reads the handle's stale node.
    expect(find.semantics.byLabel('Fast scroll'), findsNothing);
    await tester.tapAt(handle);
    expect(taps, 1);
    semantics.dispose();
    await unmount(tester);
  });

  testWidgets('a screen reader steps through the labels', (tester) async {
    final semantics = tester.ensureSemantics();
    await mount(tester);
    await show(tester);
    final handle = find.semantics.byLabel('Fast scroll');
    expect(
      tester.getSemantics(find.bySemanticsLabel('Fast scroll')),
      matchesSemantics(
        label: 'Fast scroll',
        value: 'A books',
        increasedValue: 'M books',
        decreasedValue: 'A books',
        hasIncreaseAction: true,
        hasDecreaseAction: true,
      ),
    );
    tester.semantics.increase(handle);
    await tester.pump();
    expect(
      tester.getSemantics(find.bySemanticsLabel('Fast scroll')).value,
      'M books',
    );
    semantics.dispose();
    await tester.pump(const Duration(seconds: 2));
    await unmount(tester);
  });

  testWidgets('survives the frame where two lists share the controller', (
    tester,
  ) async {
    Widget list(int count) => ListView.builder(
      controller: controller,
      itemCount: count,
      itemExtent: 100,
      itemBuilder: (_, index) => Text('$index'),
    );
    Widget page(List<Widget> lists) => MaterialApp(
      home: Scaffold(
        body: Stack(
          children: [
            ...lists,
            Positioned(
              top: 136,
              bottom: 80,
              right: 0,
              width: 132,
              child: ForkFastScroller(
                state: state,
                controller: controller,
                total: 50,
                buckets: _buckets,
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pumpWidget(page([list(50), list(50)]));
    expect(controller.positions, hasLength(2));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(page([list(50)]));
    expect(forkOnlyPosition(controller), isNotNull);
    await unmount(tester);
  });

  testWidgets('stays hidden on short lists', (tester) async {
    await mount(tester, count: 12);
    await show(tester);
    expect(state.visible, isFalse);
    expect(find.byIcon(Icons.unfold_more), findsNothing);
    await unmount(tester);
  });

  testWidgets(
    'any scroll shows the bubble, a drag adds the rail and reaches the end',
    (tester) async {
      await mount(tester);
      double bubble(String text) => tester
          .widget<AnimatedOpacity>(
            find.ancestor(
              of: find.text(text),
              matching: find.byType(AnimatedOpacity),
            ),
          )
          .opacity;
      await tester.pump();
      expect(bubble('A books'), 0);
      await show(tester);
      expect(bubble('A books'), 1);
      expect(find.text('A'), findsNothing);
      final gesture = await tester.startGesture(
        tester.getCenter(find.byIcon(Icons.unfold_more)),
      );
      await tester.pump();
      expect(find.text('A'), findsOneWidget);
      expect(find.text('A books'), findsOneWidget);
      await gesture.moveBy(const Offset(0, 130));
      await tester.pump();
      expect(find.text('M books'), findsOneWidget);
      await gesture.moveBy(const Offset(0, 300));
      await tester.pump();
      expect(controller.offset, controller.position.maxScrollExtent);
      expect(find.text('Z books'), findsOneWidget);
      await gesture.up();
      await tester.pump();
      expect(find.text('A'), findsNothing);
      expect(bubble('Z books'), 1);
      await tester.pump(const Duration(seconds: 2));
      expect(bubble('Z books'), 0);
      await unmount(tester);
    },
  );

  testWidgets(
    'new cells are held while the thumb moves and resume on pause or release',
    (tester) async {
      await mount(tester, deferred: true);
      await show(tester);
      final gesture = await tester.startGesture(
        tester.getCenter(find.byIcon(Icons.unfold_more)),
      );
      await gesture.moveBy(const Offset(0, 170));
      await tester.pump();
      expect(state.moving.value, isTrue);
      expect(find.byType(ForkCoverPlaceholder), findsWidgets);
      await tester.pump(ForkFastScroll.travelPause);
      expect(find.byType(ForkCoverPlaceholder), findsNothing);
      await gesture.moveBy(const Offset(0, 140));
      await tester.pump();
      expect(find.byType(ForkCoverPlaceholder), findsWidgets);
      await gesture.up();
      await tester.pump();
      expect(state.moving.value, isFalse);
      expect(find.byType(ForkCoverPlaceholder), findsNothing);
      await unmount(tester);
    },
  );
}
