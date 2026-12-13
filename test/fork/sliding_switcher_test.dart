import 'package:absorb/widgets/fork/sliding_switcher.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _widths = [40.0, 80.0, 60.0];

Widget _bar(
  int index, {
  List<double> widths = _widths,
  TextDirection direction = TextDirection.ltr,
  bool still = false,
  ValueChanged<int>? onTap,
}) => MediaQuery(
  data: MediaQueryData(disableAnimations: still),
  child: Directionality(
    textDirection: direction,
    child: Center(
      child: ForkSlidingSwitcher(
        index: index,
        children: [
          for (final (i, w) in widths.indexed)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onTap?.call(i),
              child: SizedBox(
                key: ValueKey('tab$i'),
                width: w,
                height: i == 2 ? 20 : 30,
              ),
            ),
        ],
      ),
    ),
  ),
);

final _row = find.descendant(
  of: find.byType(ForkSlidingSwitcher),
  matching: find.byWidgetPredicate((w) => w is MultiChildRenderObjectWidget),
);

/// The highlight as painted, in the row's own coordinates.
RRect? _painted(WidgetTester tester) {
  RRect? found;
  expect(
    tester.renderObject(_row),
    paints..everything((method, args) {
      if (method == #drawRRect) found = args.first as RRect;
      return true;
    }),
  );
  return found;
}

void _expectAt(WidgetTester tester, double left, double right) {
  final r = _painted(tester)!;
  expect(r.left, closeTo(left, 0.01));
  expect(r.right, closeTo(right, 0.01));
}

void main() {
  testWidgets('lays tabs side by side at their own widths', (tester) async {
    await tester.pumpWidget(_bar(0));
    final row = tester.getRect(find.byType(ForkSlidingSwitcher));
    expect(row.size, const Size(180, 30));
    final short = tester.getRect(find.byKey(const ValueKey('tab2')));
    expect(short.left - row.left, 120);
    expect(short.top - row.top, 5);
  });

  testWidgets('the highlight slides to a new pick and settles', (tester) async {
    await tester.pumpWidget(_bar(0));
    _expectAt(tester, 0, 40);
    await tester.pumpWidget(_bar(2));
    _expectAt(tester, 0, 40);
    await tester.pump(const Duration(milliseconds: 100));
    final mid = _painted(tester)!;
    expect(mid.right, greaterThan(80));
    expect(mid.left, lessThan(60));
    await tester.pumpAndSettle();
    _expectAt(tester, 120, 180);
  });

  testWidgets('a tab that shrinks as it is left does not jump it', (
    tester,
  ) async {
    await tester.pumpWidget(_bar(0, widths: [58, 80, 60]));
    _expectAt(tester, 0, 58);
    await tester.pumpWidget(_bar(1, widths: [40, 98, 60]));
    _expectAt(tester, 0, 58);
    await tester.pumpAndSettle();
    _expectAt(tester, 40, 138);
  });

  testWidgets('jumps when the number of tabs changes', (tester) async {
    await tester.pumpWidget(_bar(2));
    await tester.pumpWidget(_bar(1, widths: [40, 80]));
    _expectAt(tester, 40, 120);
  });

  testWidgets('fades away for no pick and comes back in place', (tester) async {
    await tester.pumpWidget(_bar(0));
    await tester.pumpWidget(_bar(-1));
    await tester.pump(const Duration(milliseconds: 100));
    _expectAt(tester, 0, 40);
    await tester.pumpAndSettle();
    expect(tester.renderObject(_row), paintsNothing);
    await tester.pumpWidget(_bar(1));
    await tester.pump(const Duration(milliseconds: 50));
    _expectAt(tester, 40, 120);
    await tester.pumpAndSettle();
    _expectAt(tester, 40, 120);
  });

  testWidgets('the picked tab bounces, and its highlight stays in the gap', (
    tester,
  ) async {
    final tab = find.byKey(const ValueKey('tab1'));
    await tester.pumpWidget(_bar(0));
    await tester.pumpWidget(_bar(1));
    var widest = 0.0;
    for (var i = 0; i < 14; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      widest = [
        widest,
        tester.getRect(tab).width,
      ].reduce((a, b) => a > b ? a : b);
      expect(_painted(tester)!.right, lessThanOrEqualTo(124.01));
    }
    expect(widest, greaterThan(84));
    await tester.pumpAndSettle();
    expect(tester.getRect(tab).width, closeTo(80, 1e-6));
  });

  testWidgets('a bouncing tab takes no taps meant for its neighbour', (
    tester,
  ) async {
    final taps = <int>[];
    await tester.pumpWidget(_bar(0, onTap: taps.add));
    final row = tester.getRect(find.byType(ForkSlidingSwitcher));
    await tester.pumpWidget(_bar(2, onTap: taps.add));
    await tester.pump(const Duration(milliseconds: 280));
    await tester.tapAt(Offset(row.left + 119, row.center.dy));
    expect(taps, [1]);
    await tester.pumpAndSettle();
  });

  testWidgets('reads right to left', (tester) async {
    await tester.pumpWidget(_bar(0, direction: TextDirection.rtl));
    final row = tester.getRect(find.byType(ForkSlidingSwitcher));
    expect(tester.getRect(find.byKey(const ValueKey('tab0'))).right, row.right);
    _expectAt(tester, 140, 180);
  });

  testWidgets('jumps with animations off', (tester) async {
    await tester.pumpWidget(_bar(0, still: true));
    await tester.pumpWidget(_bar(1, still: true));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
    _expectAt(tester, 40, 120);
  });
}
