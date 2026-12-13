import 'package:absorb/services/fork/fast_scroll_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  List<ForkJumpBucket> server(
    List<Object?> rows, {
    String kind = 'temporal',
    String unit = 'month',
    int step = 1,
  }) => forkJumpBucketsFromServer({
    'buckets': rows,
    'total': 100,
    'kind': kind,
    'granularity': {'unit': unit, 'step': step},
  }, locale: 'en');

  Map<String, Object> row(String key, int index) => {
    'key': key,
    'label': 'raw label',
    'index': index,
    if (key == '__unknown__') 'isUnknown': true,
  };

  test(
    'server buckets validate dates and indexes before laying out the rail',
    () {
      final buckets = server([
        row('2019-09', 45),
        row('2019-10', 15),
        row('2020-01', 0),
        row('2019-13', 60),
        row('2018-01', 100),
        row('2018-01', -1),
        null,
        {'key': 12, 'index': 2},
        row('__unknown__', 95),
      ]);
      expect(buckets.map((b) => b.index), [0, 15, 45, 95]);
      expect(buckets.map((b) => b.rail), buckets.map((b) => b.bubble));
      expect(buckets.map((b) => b.bubble), [
        'January 2020',
        'October 2019',
        'September 2019',
        'No date',
      ]);
      expect(buckets.map((b) => b.major), [true, true, false, false]);
      expect(forkBucketAt(buckets, 44)?.key, '2019-10');
      expect(forkBucketAt(buckets, -1), isNull);
    },
  );

  test('formats day, year, decade, letter and category buckets', () {
    expect(
      server([
        row('2019-10-07', 0),
        row('2019-10-08', 1),
      ], unit: 'day').map((b) => (b.rail, b.bubble)),
      [
        ('7 October 2019', '7 October 2019'),
        ('8 October 2019', '8 October 2019'),
      ],
    );
    expect(server([row('2019-02-30', 0)], unit: 'day'), isEmpty);
    expect(server([row('2019', 0)], unit: 'year').single.bubble, '2019');
    final decade = server([row('1990', 0)], unit: 'year', step: 10).single;
    expect((decade.rail, decade.bubble), ('1990', '1990–1999'));
    expect(server([row('A', 0)], kind: 'letter').single.bubble, 'A');
    expect(
      server([row('ebook', 0)], kind: 'category').single.bubble,
      'raw label',
    );
  });

  test('memory buckets keep first occurrences and fold accented initials', () {
    final buckets = forkLetterBuckets([
      ' Éclair',
      '9 Lives',
      'Čapek',
      '猫',
      'Eve',
      '!Art',
      '',
    ]);
    expect(buckets.map((b) => (b.key, b.index)), [
      ('E', 0),
      ('#', 1),
      ('C', 2),
      ('猫', 3),
    ]);
    expect(buckets.every((b) => b.major), isTrue);
  });

  test('memory dates are always by month and preserve unknown rows', () {
    int epoch(int year, [int month = 1]) =>
        DateTime(year, month).millisecondsSinceEpoch;
    expect(
      forkDateBuckets([
        epoch(2020, 9),
        epoch(2020, 8),
        null,
      ], locale: 'en').map((b) => b.bubble),
      ['September 2020', 'August 2020', 'No date'],
    );
    expect(
      forkDateBuckets([
        epoch(2020),
        epoch(2010),
      ], locale: 'en').map((b) => b.key),
      ['2020-01', '2010-01'],
    );
    expect(
      forkYearBuckets([
        2020,
        2020,
        2010,
        null,
      ], locale: 'en').map((b) => b.index),
      [0, 2, 3],
    );
  });

  test('rail places majors first then sorts by position', () {
    final buckets = server([
      row('2020-01', 0),
      row('2020-02', 40),
      row('2019-12', 48),
      row('2019-11', 80),
    ]);
    final labels = forkRailLabels(buckets, total: 100, height: 100, minGap: 12);
    expect(labels.map((l) => (l.bucket.rail, l.position)), [
      ('January 2020', 0.0),
      ('December 2019', 48.0),
      ('November 2019', 80.0),
    ]);
  });

  test(
    'sparse pages retain offsets, prioritize wishes, and reset on changes',
    () {
      final pages = ForkSparsePages()..reset('listing', 325);
      expect(pages.pagesFor({322, 161, 12, 325}, 80), [4, 2]);
      pages.markLoading(4);
      expect(pages.pagesFor({322, 161}, 80), [2]);
      pages.markFailed(4);
      expect(pages.pagesFor({322}, 80), isEmpty);
      pages.clearFailed(4);
      expect(pages.pagesFor({322}, 80), [4]);
      pages.put(4, [
        {'id': 'ordered'},
        {'id': 'extra'},
      ]);
      expect(pages.itemAt(321)?['id'], 'extra');
      expect(pages.itemAt(322), isNull);
      expect(pages.extras({'ordered'}).single['id'], 'extra');
      expect(pages.pagesFor({321, 322}, 80), [4]);
      expect(pages.pagesFor({321}, 80), isEmpty);
      pages.reset('listing', 325);
      expect(pages.itemAt(321), isNotNull);
      pages.reset('listing', 324);
      expect(pages.itemAt(321), isNull);
      pages.put(4, [
        {'id': 'extra'},
      ]);
      pages.reset('other', 324);
      expect(pages.itemAt(320), isNull);
    },
  );

  group('forkWithRecentMonths', () {
    ForkJumpBucket b(String key, int index) => ForkJumpBucket(
      key: key,
      rail: key,
      bubble: key,
      index: index,
      major: key.length == 4,
    );
    List<(String, int)> rows(List<ForkJumpBucket> list) => [
      for (final x in list) (x.key, x.index),
    ];

    test('newest first: recent years split, older years kept', () {
      final merged = forkWithRecentMonths(
        years: [b('2026', 0), b('2025', 900), b('2020', 950)],
        total: 1000,
        recent: [
          b('2026-12', 0),
          b('2026-03', 700),
          b('2025-06', 900),
          // Pulled in by the day of slack before the range.
          b('2021-12', 950),
        ],
        recentTotal: 951,
        fromYear: 2022,
        newestFirst: true,
      );
      expect(rows(merged), [
        ('2026-12', 0),
        ('2026-03', 700),
        ('2025-06', 900),
        ('2020', 950),
      ]);
    });

    test('oldest first: recent rows sit before the undated ones', () {
      final merged = forkWithRecentMonths(
        years: [b('2020', 0), b('2026', 50), b('__unknown__', 90)],
        total: 100,
        recent: [b('2026-01', 0), b('2026-04', 10)],
        recentTotal: 40,
        fromYear: 2022,
        newestFirst: false,
      );
      expect(rows(merged), [
        ('2020', 0),
        ('2026-01', 50),
        ('2026-04', 60),
        ('__unknown__', 90),
      ]);
    });

    test('an answer that does not line up keeps the years', () {
      final years = [b('2026', 0), b('2025', 900), b('2020', 950)];
      for (final recent in [
        [b('2026-12', 0), b('2025-06', 901)],
        [b('2026-12', 0)],
        <ForkJumpBucket>[],
      ]) {
        expect(
          forkWithRecentMonths(
            years: years,
            total: 1000,
            recent: recent,
            recentTotal: 950,
            fromYear: 2022,
            newestFirst: true,
          ),
          same(years),
        );
      }
    });

    test('the range is asked for only when the answer came in years', () {
      Map<String, Object?> answer(String unit, int step) => {
        'granularity': {'unit': unit, 'step': step},
      };
      final years = [b('2020', 0), b('2026', 5), b('__unknown__', 9)];
      expect(forkRecentFromYear(answer('year', 1), years), 2022);
      expect(forkRecentFromYear(answer('year', 10), years), isNull);
      expect(forkRecentFromYear(answer('month', 1), years), isNull);
      expect(forkRecentFromYear(answer('year', 1), const []), isNull);
    });

    test('a month holding most of the list splits into days', () {
      final months = [b('2026-08', 0), b('2026-07', 10), b('2026-06', 90)];
      expect(forkFullMonths(months, 100), ['2026-07']);
      expect(forkFullMonths([b('2026', 0)], 100), isEmpty);
      final days = [
        b('2026-08-01', 0),
        b('2026-07-20', 4),
        b('2026-07-02', 60),
        b('2026-06-30', 84),
      ];
      List<ForkJumpBucket> split(int total) => forkWithParts(
        buckets: months,
        total: 100,
        period: '2026-07',
        parts: days.take(total).toList(),
        partsTotal: 90,
      );
      expect(rows(split(4)), [
        ('2026-08', 0),
        ('2026-07-20', 10),
        ('2026-07-02', 66),
        ('2026-06', 90),
      ]);
      // The month keeps its label, and its place on a crowded rail.
      expect(split(4)[1].rail, '2026-07');
      expect(
        forkRailLabels(
          split(4),
          total: 100,
          height: 200,
          minGap: 28,
        ).map((l) => l.bucket.rail),
        ['2026-07', '2026-07-02', '2026-06'],
      );
      // The days don't add up to the month.
      expect(split(3), same(months));
    });

    test('the first day takes over its month label', () {
      final split = forkWithParts(
        buckets: [b('2025', 0)].followedBy([
          const ForkJumpBucket(
            key: '2026-07',
            rail: 'July 2026',
            bubble: 'July 2026',
            index: 5,
            major: true,
          ),
        ]).toList(),
        total: 20,
        period: '2026-07',
        parts: [b('2026-07-01', 0), b('2026-07-02', 3)],
        partsTotal: 15,
      );
      expect(split.map((x) => (x.rail, x.major)), [
        ('2025', true),
        ('July 2026', true),
        ('2026-07-02', false),
      ]);
    });

    test('an old year splits into its months', () {
      final years = [b('2026-01', 0), b('2020', 60), b('2019', 90)];
      expect(forkWholeYears(years, 95), ['2020', '2019']);
      final split = forkWithParts(
        buckets: years,
        total: 95,
        period: '2020',
        parts: [b('2021-01', 0), b('2020-11', 2), b('2020-03', 12)],
        partsTotal: 32,
      );
      expect(split.map((x) => (x.key, x.rail, x.index, x.month)), [
        ('2026-01', '2026-01', 0, false),
        ('2020-11', '2020-11', 60, false),
        ('2020-03', '2020-03', 70, false),
        ('2019', '2019', 90, false),
      ]);
    });

    test('the rail names the import, not the stray book after it', () {
      final labels = forkRailLabels(
        [b('2026-07-16', 0), b('2026-07-15', 490), b('2026-07-04', 500)],
        total: 1000,
        height: 500,
        minGap: 28,
      );
      expect(labels.map((l) => l.bucket.key), ['2026-07-16', '2026-07-04']);
    });
  });

  group('filling a tab in order', () {
    var page = 0;
    var loads = 0;
    setUp(() => page = loads = 0);
    Future<ForkFillEnd> fill({
      bool Function()? current,
      bool loading = false,
      int works = 99,
    }) => forkFillInOrder(
      current: current ?? () => true,
      look: () => (loading: loading, done: page == 5, page: page),
      load: () async {
        if (++loads <= works) page++;
      },
      frame: () async {},
    );

    test('loads every page', () async {
      expect(await fill(), ForkFillEnd.done);
      expect(page, 5);
    });

    test('a page that fails or is already loading can be picked up', () async {
      expect(await fill(works: 2), ForkFillEnd.failed);
      expect(loads, 3);
      expect(await fill(loading: true), ForkFillEnd.waiting);
      expect(await fill(), ForkFillEnd.done);
    });

    test('stops when the tab changes', () async {
      expect(await fill(current: () => page < 2), ForkFillEnd.left);
      expect(page, 2);
    });
  });

  test('a day is named in full', () {
    expect(forkDayName('2026-07-16', locale: 'en'), '16 July 2026');
  });

  test('sparse pages count their changes', () {
    final pages = ForkSparsePages()..reset('a', 200);
    final before = pages.revision;
    pages.put(1, const []);
    expect(pages.revision, isNot(before));
    final put = pages.revision;
    pages.reset('a', 200);
    expect(pages.revision, put);
    pages.reset('b', 200);
    expect(pages.revision, isNot(put));
  });

  group('ForkReadAgain', () {
    const second = Duration(seconds: 1);

    test('reads once for each new total', () {
      final again = ForkReadAgain();
      expect(again.start(100, Duration.zero), isTrue);
      expect(again.start(100, second * 90), isFalse, reason: 'on its way');
      expect(again.start(101, second * 90), isTrue);
    });

    test('a failed read is tried again, less and less often', () {
      final again = ForkReadAgain();
      var now = Duration.zero;
      for (final wait in [2, 4, 8, 16, 32, 60, 60]) {
        expect(again.start(100, now), isTrue);
        again.failed(100, now);
        expect(again.start(100, now + second * (wait - 1)), isFalse);
        now += second * wait;
      }
    });

    test('a new total is read at once and starts the waits over', () {
      final again = ForkReadAgain()..start(100, Duration.zero);
      again.failed(100, Duration.zero);
      expect(again.start(101, second), isTrue);
      again.failed(100, second);
      expect(again.start(101, second * 90), isFalse, reason: 'still reading');
      again.failed(101, second * 90);
      expect(again.start(101, second * 92), isTrue);
    });
  });
}
