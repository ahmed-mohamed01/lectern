import 'package:absorb/services/fork/title_days.dart';
import 'package:absorb/services/fork/title_listing.dart';
import 'package:flutter_test/flutter_test.dart';

/// A library newest first whose [import] (first row, rows) is one day.
class _Library implements ForkTitleSource {
  _Library({this.before = 30});

  int before;
  int imported = 70;
  final after = 45;
  bool dayFails = false;
  bool listingFails = false;
  Duration dayTakes = Duration.zero;
  int placed = 0;
  int listingAsks = 0;

  int get total => before + imported + after;
  ForkTitleDay get day => ForkTitleDay(
    key: '2026-07-16',
    index: before,
    count: imported,
    from: DateTime.utc(2026, 7, 16),
    to: DateTime.utc(2026, 7, 16, 23, 59, 59, 999),
  );
  ForkTitleOrder get order => ForkTitleOrder(total: total, days: [day]);

  /// The import arrived in reverse title order.
  List<Map<String, dynamic>> get newestFirst => [
    for (var i = 0; i < before; i++) _row('new ${before - i}'),
    for (var i = imported; i > 0; i--) _row('day ${'$i'.padLeft(3, '0')}'),
    for (var i = 0; i < after; i++) _row('old $i'),
  ];
  List<String> get byTitle {
    final ids = [for (final r in newestFirst) r['id'] as String];
    return [
      ...ids.take(before),
      ...ids.skip(before).take(imported).toList().reversed,
      ...ids.skip(before + imported),
    ];
  }

  static Map<String, dynamic> _row(String id) => {'id': id};

  @override
  Future<Map<String, dynamic>?> listing(int page, int limit) async {
    listingAsks++;
    // A collapsed day is read in pages of 200.
    if (limit == 200) await Future<void>.delayed(dayTakes);
    if (listingFails) return null;
    return {
      'results': newestFirst.skip(page * limit).take(limit).toList(),
      'total': total,
    };
  }

  @override
  Future<ForkDayRows?> dayBooks(ForkTitleDay day, int offset, int count) async {
    await Future<void>.delayed(dayTakes);
    if (dayFails) return null;
    final rows = newestFirst.skip(before).take(imported).toList().reversed;
    return (rows: rows.skip(offset).take(count).toList(), total: imported);
  }

  @override
  Future<ForkTitleOrder?> placeAgain(List<ForkTitleDay> days) async {
    placed++;
    return order;
  }
}

void main() {
  List<String> ids(Map<String, dynamic>? page) => [
    for (final row in page!['results'] as List) row['id'] as String,
  ];
  ForkTitleListing open(
    _Library library, {
    bool collapsed = false,
    Duration wait = const Duration(milliseconds: 60),
  }) => ForkTitleListing(
    nameOf: collapsed ? (row) => row['id'] as String : null,
    wait: wait,
  )..settle(library.order);

  for (final collapsed in [false, true]) {
    group(collapsed ? 'series collapsed' : 'books', () {
      test('the whole list is in one order, each row once', () async {
        final library = _Library();
        final listing = open(library, collapsed: collapsed);
        expect([
          for (var page = 0; page * 20 < library.total; page++)
            ...ids(await listing.page(library, page: page, limit: 20)),
        ], library.byTitle);
      });

      test(
        'a failed page stays failed, and its retry keeps the order',
        () async {
          final library = _Library();
          final listing = open(library, collapsed: collapsed);
          final seen = [
            ...ids(await listing.page(library, page: 0, limit: 20)),
            if (!collapsed)
              ...ids(await listing.page(library, page: 1, limit: 20)),
          ];
          library.dayFails = library.listingFails = true;
          expect(
            await listing.page(library, page: collapsed ? 1 : 2, limit: 20),
            isNull,
          );
          library.dayFails = library.listingFails = false;
          for (
            var page = collapsed ? 1 : 2;
            page * 20 < library.total;
            page++
          ) {
            seen.addAll(
              ids(await listing.page(library, page: page, limit: 20)),
            );
          }
          expect(seen, library.byTitle);
        },
      );

      test('a book removed from the day keeps the rest by title', () async {
        final library = _Library();
        final listing = open(library, collapsed: collapsed);
        for (var page = 0; page < 3; page++) {
          await listing.page(library, page: page, limit: 20);
        }
        library.imported--;
        final next = await listing.page(library, page: 5, limit: 20);
        expect(ids(next), library.byTitle.skip(100).take(20));
        expect(next!['total'], library.total);
        expect(library.placed, 1);
        expect(listing.order.total, library.total);
      });

      test('a book added above the day moves the day', () async {
        final library = _Library();
        final listing = open(library, collapsed: collapsed);
        await listing.page(library, page: 1, limit: 20);
        library.before++;
        // Wholly newest-first rows notice too.
        final last = await listing.page(library, page: 7, limit: 20);
        expect(ids(last), library.byTitle.skip(140));
        expect(listing.order.days.single.index, 31);
      });

      test('pages asked for at once place the days once', () async {
        final library = _Library();
        final listing = open(library, collapsed: collapsed);
        library.imported--;
        final pages = await Future.wait([
          for (final page in [2, 3, 4])
            listing.page(library, page: page, limit: 20),
        ]);
        expect(pages.expand(ids), library.byTitle.skip(40).take(60));
        expect(library.placed, 1);
      });

      // The scroller asks in bigger pages, so page 0 can come round again.
      test('the first page asked for again never changes the order', () async {
        final library = _Library(before: 0);
        final listing = open(library, collapsed: collapsed);
        final shown = ids(await listing.page(library, page: 0, limit: 20));
        expect(shown, library.byTitle.take(20));

        library.dayFails = library.listingFails = true;
        expect(await listing.page(library, page: 0, limit: 80), isNull);
        library.dayFails = library.listingFails = false;
        library.dayTakes = const Duration(milliseconds: 200);
        expect(
          ids(await listing.page(library, page: 0, limit: 80)),
          library.byTitle.take(80),
        );
        expect(listing.order.days, isNotEmpty);
      });

      test('a list opening on the day never waits past the cap', () async {
        final library = _Library(before: 0)
          ..dayTakes = const Duration(seconds: 5);
        final listing = open(library, collapsed: collapsed);
        final first = await listing.page(library, page: 0, limit: 20);
        final newest = [
          for (final row in library.newestFirst) row['id'] as String,
        ];
        expect(ids(first), newest.take(20));
        // Settled for good: the pages after it are newest first as well.
        expect(listing.order.days, isEmpty);
        expect(
          ids(await listing.page(library, page: 1, limit: 20)),
          newest.skip(20).take(20),
        );
      });
    });
  }

  test('two first pages at once end in one order', () async {
    final library = _Library(before: 0)
      ..dayTakes = const Duration(milliseconds: 20);
    final listing = open(library);
    final shown = listing.page(library, page: 0, limit: 20);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    library.dayTakes = const Duration(milliseconds: 35);
    final late = listing.page(library, page: 0, limit: 80);
    expect(ids(await shown), library.byTitle.take(20));
    library.dayFails = true;
    expect(await late, isNull);
    expect(listing.order.days, isNotEmpty);
  });

  test('a day from before the library changed is not read', () async {
    final library = _Library();
    final listing = open(library, collapsed: true);
    final stale = library.day;
    await listing.page(library, page: 0, limit: 20);
    library.before++;
    await listing.page(library, page: 7, limit: 20);
    expect(listing.order.days.single.index, 31);

    expect(await listing.tilesOf(library, stale), isNull);
    expect(
      ids(await listing.page(library, page: 2, limit: 20)),
      library.byTitle.skip(40).take(20),
    );
    expect(
      await listing.tilesOf(library, listing.order.days.single),
      hasLength(70),
    );
  });

  test('a list opening on a day that fails shows newest first', () async {
    final library = _Library(before: 0)..dayFails = true;
    final listing = open(library);
    expect(
      ids(await listing.page(library, page: 0, limit: 20)),
      library.newestFirst.take(20).map((r) => r['id']),
    );
    expect(listing.order.days, isEmpty);
  });

  test('rows above the days never wait for them', () async {
    final library = _Library();
    final listing = ForkTitleListing(wait: const Duration(seconds: 5))
      ..from(30);
    expect(
      ids(await listing.page(library, page: 0, limit: 20)),
      library.byTitle.take(20),
    );
    expect(library.listingAsks, 1);
  });

  test('days that come too late leave the list newest first', () async {
    final library = _Library(before: 0);
    final listing = ForkTitleListing(wait: const Duration(milliseconds: 10));
    final newest = [for (final row in library.newestFirst) row['id']];
    expect(
      ids(await listing.page(library, page: 0, limit: 20)),
      newest.take(20),
    );
    listing.settle(library.order);
    expect(
      ids(await listing.page(library, page: 1, limit: 20)),
      newest.skip(20).take(20),
    );
  });
}
