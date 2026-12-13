import 'package:absorb/services/api_service.dart';
import 'package:absorb/widgets/fork/finished_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> book(String id, String title, {String? format = 'epub'}) =>
    {
      'id': id,
      'media': {
        'ebookFormat': format,
        'metadata': {'title': title},
      },
    };

/// A server that answers with what it is given.
class _Api extends ApiService {
  _Api({this.series = const [], this.shelves})
    : super(baseUrl: 'https://end.test', token: 'test');

  final List<dynamic> series;
  final List<dynamic>? shelves;

  @override
  Future<Map<String, dynamic>?> getLibraryItem(String itemId) async => {
    'id': itemId,
    'libraryId': 'lib',
    'media': {
      'metadata': {
        'title': 'One',
        'series': {'id': 's', 'name': 'Anne', 'sequence': '1'},
      },
    },
  };

  @override
  Future<List<dynamic>> getAllBooksBySeries(
    String libraryId,
    String seriesId,
  ) async => series;

  @override
  Future<List<dynamic>?> getPersonalizedView(
    String libraryId, {
    bool minified = true,
    List<String> include = const ['numEpisodesIncomplete'],
    List<String>? shelves,
    int? limit,
  }) async => this.shelves;
}

void main() {
  final opened = <String>[];
  setUp(opened.clear);

  Widget page(ForkAfterBook after) => ForkFinishedPage(
    title: 'Anne of Green Gables',
    after: after,
    background: const Color(0xfff9f7f1),
    ink: const Color(0xff243743),
    cover: (_) => null,
    onOpen: (b) => opened.add('${b['id']}'),
  );

  Future<void> pump(WidgetTester tester, Widget child, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: Material(child: child)));
  }

  final next = ForkAfterBook(
    author: 'L. M. Montgomery',
    next: book('2', 'Anne of Avonlea'),
    nextPlace: 'Book 2 · Anne of Green Gables',
  );
  final picks = ForkAfterBook(
    picks: [
      book('a', 'Jane Eyre'),
      book('b', 'North and South: a much longer title'),
      book('c', 'Emma'),
    ],
  );

  // Phones upright and on their side, a small one with large text, a tablet.
  for (final (name, size, scale) in const [
    ('phone', Size(360, 700), 1.0),
    ('sideways', Size(740, 320), 1.0),
    ('large text', Size(320, 560), 1.8),
    ('tablet', Size(1000, 760), 1.0),
  ]) {
    testWidgets('fits a $name', (tester) async {
      for (final after in [next, picks, const ForkAfterBook()]) {
        await pump(
          tester,
          MediaQuery(
            data: MediaQueryData(
              size: size,
              textScaler: TextScaler.linear(scale),
            ),
            child: page(after),
          ),
          size,
        );
        expect(tester.takeException(), isNull);
        expect(find.text('You have finished'), findsOneWidget);
        expect(find.text('Anne of Green Gables'), findsOneWidget);
      }
    });
  }

  testWidgets('the next book leads and opens', (tester) async {
    await pump(tester, page(next), const Size(390, 800));
    expect(find.text('Next in the series'), findsOneWidget);
    expect(find.text('Discover something new'), findsNothing);
    await tester.tap(find.text('Start reading'));
    expect(opened, ['2']);
  });

  testWidgets('a next book with no ebook offers its page instead', (
    tester,
  ) async {
    await pump(
      tester,
      page(ForkAfterBook(next: book('2', 'Avonlea', format: null))),
      const Size(390, 800),
    );
    expect(find.text('View book'), findsOneWidget);
  });

  testWidgets('with nothing to offer there is no card', (tester) async {
    await pump(tester, page(const ForkAfterBook()), const Size(390, 800));
    expect(find.byType(FilledButton), findsNothing);
  });

  group('ForkBookEnd', () {
    test('takes a turn on only at the end, and any turn once shown', () {
      final end = ForkBookEnd();
      expect(end.takes(true), isFalse);
      end.atEnd = true;
      expect(end.takes(true), isTrue);
      expect(end.takes(false), isFalse);
      end.show(true);
      expect(end.takes(false), isTrue);
    });

    test('a tap repeated right after the page came up is not a tap back', () {
      final end = ForkBookEnd();
      expect(end.justCameUp, isFalse);
      end.show(true);
      expect(end.justCameUp, isTrue);
    });

    test('a drag knows its finger lifted, even before the drag began', () {
      final end = ForkBookEnd();
      addTearDown(end.dispose);
      expect(end.lifted(5, held: true), isNull);
      // A flick during the turn before, so recorded under that turn.
      end.letGo = (4, true);
      expect(end.lifted(5, held: false, decision: true), isTrue);
      expect(end.lifted(5, held: false), isFalse);
      expect(end.lifted(5, held: true), isNull);
      end.letGo = (5, false);
      expect(end.lifted(5, held: true, decision: true), isFalse);
    });

    test('what comes in late waits for the next time', () {
      final end = ForkBookEnd()..show(true);
      end.after = next;
      expect(end.shownAfter.isEmpty, isTrue);
      end
        ..show(false)
        ..show(true);
      expect(end.shownAfter, next);
    });
  });

  testWidgets('the layer slides in, and a pull back puts it away', (
    tester,
  ) async {
    final end = ForkBookEnd();
    addTearDown(end.dispose);
    await pump(
      tester,
      ForkFinishedLayer(
        end: end,
        from: const Offset(1, 0),
        dragBack: true,
        child: (_) => const ColoredBox(
          color: Colors.white,
          child: Center(child: Text('done')),
        ),
      ),
      const Size(400, 800),
    );
    expect(find.text('done'), findsNothing);
    end.show(true, instant: false);
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.text('done')).dx, 200);

    await tester.drag(find.text('done'), const Offset(40, 0));
    await tester.pumpAndSettle();
    expect(end.shown, isTrue);

    await tester.drag(find.text('done'), const Offset(200, 0));
    await tester.pumpAndSettle();
    expect(end.shown, isFalse);
    expect(find.text('done'), findsNothing);
  });

  testWidgets('without page turns it stays put until the finger lifts', (
    tester,
  ) async {
    final end = ForkBookEnd();
    addTearDown(end.dispose);
    await pump(
      tester,
      ForkFinishedLayer(
        end: end,
        from: const Offset(1, 0),
        dragBack: true,
        child: (_) => const ColoredBox(
          color: Colors.white,
          child: Center(child: Text('done')),
        ),
      ),
      const Size(400, 800),
    );
    end.show(true);
    await tester.pump();
    final finger = await tester.startGesture(const Offset(100, 400));
    for (var i = 0; i < 5; i++) {
      await finger.moveBy(const Offset(40, 0));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(tester.getCenter(find.text('done')).dx, 200);
    await finger.up();
    await tester.pump();
    expect(end.shown, isFalse);
    expect(find.text('done'), findsNothing);
  });

  group('forkLoadAfterBook', () {
    final shelves = [
      {
        'id': 'discover',
        'entities': [book('d', 'Emma')],
      },
    ];
    Future<ForkAfterBook> load(_Api api) =>
        forkLoadAfterBook(api, '1', finished: (_) => false);

    test('a series that could not be read is no reason for picks', () async {
      final after = await load(_Api(shelves: shelves));
      expect(after.failed, isTrue);
      expect(after.picks, isEmpty);
    });

    test('picks once the series is known to end', () async {
      final after = await load(
        _Api(series: [book('1', 'One')], shelves: shelves),
      );
      expect(after.failed, isFalse);
      expect(after.picks.single['id'], 'd');
    });

    test('a shelf that could not be read is looked up again', () async {
      final after = await load(_Api(series: [book('1', 'One')]));
      expect(after.failed, isTrue);
    });
  });

  test('the turn that led here landing late is not the reader leaving', () {
    final end = ForkBookEnd();
    addTearDown(end.dispose);
    end
      ..moved(1)
      ..show(true)
      ..moved(2);
    expect(end.movedSince, isFalse);
  });

  testWidgets('a move once it has been up closes it', (tester) async {
    final end = ForkBookEnd();
    addTearDown(end.dispose);
    end
      ..moved(1)
      ..show(true);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 950)),
    );
    end.moved(1);
    expect(end.movedSince, isFalse);
    end.moved(2);
    expect(end.movedSince, isTrue);
  });

  testWidgets('a long page pulled past its top goes back when scrolling', (
    tester,
  ) async {
    final end = ForkBookEnd();
    addTearDown(end.dispose);
    await pump(
      tester,
      ForkFinishedLayer(
        end: end,
        from: const Offset(0, 1),
        dragBack: true,
        child: (_) => const SingleChildScrollView(
          physics: ClampingScrollPhysics(),
          child: SizedBox(height: 2000, child: Text('done')),
        ),
      ),
      const Size(400, 800),
    );
    end.show(true, instant: false);
    await tester.pumpAndSettle();
    await tester.dragFrom(const Offset(200, 600), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(end.shown, isTrue);
    await tester.dragFrom(const Offset(200, 200), const Offset(0, 200));
    await tester.pumpAndSettle();
    expect(end.shown, isTrue);
    await tester.dragFrom(const Offset(200, 200), const Offset(0, 500));
    await tester.pumpAndSettle();
    expect(end.shown, isFalse);
  });

  testWidgets('a remote can start on the first button', (tester) async {
    final first = FocusNode();
    addTearDown(first.dispose);
    await pump(
      tester,
      ForkFinishedPage(
        title: 'One',
        after: picks,
        background: Colors.white,
        ink: Colors.black,
        cover: (_) => null,
        onOpen: (b) => opened.add('${b['id']}'),
        firstButton: first,
      ),
      const Size(1000, 700),
    );
    first.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(opened, ['a']);
  });
}
