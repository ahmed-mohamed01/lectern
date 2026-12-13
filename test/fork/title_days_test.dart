import 'dart:convert';

import 'package:absorb/services/api_service.dart';
import 'package:absorb/services/fork/fast_scroll_model.dart';
import 'package:absorb/services/fork/title_days.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  ForkJumpBucket b(String key, int index) => ForkJumpBucket(
    key: key,
    rail: key,
    bubble: key,
    index: index,
    major: false,
  );
  ForkTitleDay day(int index, int count) => ForkTitleDay(
    key: '2026-07-16',
    index: index,
    count: count,
    from: DateTime.utc(2026, 7, 16),
    to: DateTime.utc(2026, 7, 16, 23, 59, 59, 999),
  );

  test('only days holding an import are listed by title', () {
    expect(
      forkBigDays([
        b('2026-08', 0),
        b('2026-07-16', 100),
        b('2026-07-15', 1049),
        b('2026-07-04', 1050),
      ], 1200),
      [
        (key: '2026-07-16', index: 100, count: 949),
        (key: '2026-07-04', index: 1050, count: 150),
      ],
    );
  });

  test('every row comes up once, whatever the page size', () {
    final days = [day(105, 949), day(1077, 557)];
    const total = 1839;
    for (final limit in [20, 40, 80]) {
      final seen = <int>[];
      for (var at = 0; at < total; at += limit) {
        final parts = forkPageParts(at, limit, total, days);
        final want = at + limit < total ? limit : total - at;
        expect(parts.fold(0, (n, p) => n + p.count), want);
        for (final p in parts) {
          final start = p.offset + (p.day?.index ?? 0);
          seen.addAll([for (var i = 0; i < p.count; i++) start + i]);
        }
      }
      expect(seen, List.generate(total, (i) => i));
    }
    expect(forkPageParts(1840, 80, total, days), isEmpty);
  });

  test('page requests cover exactly the rows wanted', () {
    for (var offset = 0; offset < 400; offset += 7) {
      for (final count in [1, 20, 55, 80]) {
        final ask = forkPagesFor(offset, count);
        expect(ask.size, lessThanOrEqualTo(200));
        final rows = [
          for (final page in ask.pages)
            for (var i = 0; i < ask.size; i++) page * ask.size + i,
        ];
        expect(
          rows.skip(ask.skip).take(count),
          List.generate(count, (i) => offset + i),
        );
      }
    }
  });

  test('a day splits into letters and keeps its own label first', () {
    final split = forkWithLetters(
      [b('2026-08', 0), b('2026-07-16', 10), b('2026-06', 90)],
      day(10, 80),
      [b('#', 0), b('A', 3), b('M', 40)],
    );
    expect(split.map((x) => (x.rail, x.bubble, x.index, x.letter)), [
      ('2026-08', '2026-08', 0, false),
      ('2026-07-16', '2026-07-16 · #', 10, false),
      ('A', '2026-07-16 · A', 13, true),
      ('M', '2026-07-16 · M', 50, true),
      ('2026-06', '2026-06', 90, false),
    ]);
  });

  test('rows above any import need not wait for the days', () {
    expect(
      forkTitleDaysFrom([
        b('2026-08', 0),
        b('2026-07', 85),
        b('2020', 740),
      ], 930),
      85,
    );
    expect(forkTitleDaysFrom([b('2026-08', 0), b('2020', 10)], 12), 0);
    expect(
      forkTitleDaysFrom([
        for (var i = 1; i < 9; i++) b('2026-0$i', i * 10),
      ], 90),
      90,
    );
    expect(forkTitleDaysFrom([b('2026-07-16', 0)], 70), 0);
  });

  test('a day is cut out of its month, which keeps its name either side', () {
    var split = [b('2026-08', 0), b('2026-07', 85), b('2026-06', 742)];
    ForkTitleDay at(String key, int index, int count) => ForkTitleDay(
      key: key,
      index: index,
      count: count,
      from: DateTime.utc(2026),
      to: DateTime.utc(2026),
    );
    split = forkWithDay(
      split,
      930,
      at('2026-07-16', 95, 400),
      label: '16 July',
    );
    split = forkWithDay(
      split,
      930,
      at('2026-07-04', 500, 242),
      label: '4 July',
    );
    expect(split.map((x) => (x.bubble, x.index, x.month)), [
      ('2026-08', 0, false),
      ('2026-07', 85, true),
      ('16 July', 95, false),
      ('2026-07', 495, false),
      ('4 July', 500, false),
      ('2026-06', 742, false),
    ]);
    expect(
      forkRailLabels(
        split,
        total: 930,
        height: 930,
        minGap: 4,
      ).map((l) => l.bucket.rail),
      ['2026-08', '2026-07', '16 July', '4 July', '2026-06'],
    );
    final first = forkWithDay(
      [b('2026-07', 0)],
      300,
      at('2026-07-16', 0, 300),
      label: '16 July',
    ).single;
    expect(
      (first.rail, first.bubble, first.month),
      ('2026-07', '16 July', true),
    );
  });

  test('titles sort as their letters are filed', () {
    const names = [
      'Zoo',
      'écho',
      '1984',
      'Dune',
      'apple',
      'The Expanse',
      'Echo',
    ];
    final order = forkTitleOrder(names);
    expect(order.map((i) => names[i]), [
      '1984',
      'apple',
      'Dune',
      'écho',
      'Echo',
      'The Expanse',
      'Zoo',
    ]);
    expect(forkLetterBuckets(order.map((i) => names[i])).map((x) => x.key), [
      '#',
      'A',
      'D',
      'E',
      'T',
      'Z',
    ]);
  });

  group('BookOrbit', () {
    BookOrbitApiService api(MockClientHandler handler) => BookOrbitApiService(
      baseUrl: 'https://bookorbit.test',
      token: 'test-token',
      httpClient: MockClient(handler),
    );
    List<dynamic> rules(http.Request r) =>
        ((jsonDecode(r.body) as Map)['filter'] as Map)['rules'] as List;

    test('a day counts only when it holds what the listing says', () async {
      var total = 70;
      final client = api(
        (r) async => http.Response(
          r.url.path.endsWith('/jump-buckets')
              ? '{"total":$total,"kind":"letter","buckets":[]}'
              : '{}',
          200,
        ),
      );
      const wanted = (key: '2026-07-16', index: 5, count: 70);
      final found = await client.forkTitleDay('7', day: wanted);
      expect(found?.day.index, 5);
      expect(
        found?.day.to.difference(found.day.from),
        const Duration(hours: 24) - const Duration(milliseconds: 1),
      );
      total = 69;
      expect(await client.forkTitleDay('7', day: wanted), isNull);
    });

    test('a collapsed day is placed by the tiles after its edges', () async {
      final client = api((r) async {
        final body = jsonDecode(r.body) as Map;
        expect(body['collapseSeries'], isTrue);
        final rule = rules(r).single as Map;
        expect(rule['operator'], 'after');
        final since = rule['value'] == '2026-07-15T23:59:59.999Z';
        return http.Response('{"total":${since ? 495 : 95}}', 200);
      });
      Future<(int, int)?> place(bool newestFirst, [int total = 930]) async {
        final placed = await client.forkCollapsedDay(
          '7',
          day: day(105, 949),
          total: total,
          newestFirst: newestFirst,
        );
        return placed == null ? null : (placed.index, placed.count);
      }

      expect(await place(true), (95, 400));
      expect(await place(false), (435, 400));
      expect(await place(true, 400), isNull);
    });

    test("asks for the day's books by title", () async {
      final requests = <http.Request>[];
      const total = 80;
      final client = api((r) async {
        requests.add(r);
        final page = (jsonDecode(r.body) as Map)['pagination'] as Map;
        final size = page['size'] as int;
        return http.Response(
          jsonEncode({
            'total': total,
            'items': [
              for (var i = 0; i < size; i++)
                {'id': page['page'] * size + i, 'title': 'Book $i'},
            ],
          }),
          200,
        );
      });
      final rows = await client.forkDayBooks(
        '7',
        day: day(105, 80),
        offset: 20,
        count: 20,
      );
      expect(rows?.rows, hasLength(20));
      expect(requests.single.url.path, '/api/v1/libraries/7/books');
      expect(rules(requests.single), [
        {
          'type': 'rule',
          'field': 'addedAt',
          'operator': 'between',
          'value': '2026-07-16T00:00:00.000Z',
          'valueTo': '2026-07-16T23:59:59.999Z',
        },
      ]);
      expect((jsonDecode(requests.single.body) as Map)['sort'], [
        {'field': 'title', 'dir': 'asc'},
      ]);
    });

    test('a day that changed is told from a request that failed', () async {
      var status = 200;
      final client = api(
        (r) async => http.Response('{"total":79,"items":[]}', status),
      );
      Future<ForkDayRows?> ask() =>
          client.forkDayBooks('7', day: day(105, 80), offset: 0, count: 20);
      expect((await ask())?.total, 79);
      status = 500;
      expect(await ask(), isNull);
    });

    test('a day is placed again after the library changes', () async {
      var imported = 79;
      final client = api((r) async {
        final rule = rules(r).single as Map;
        return http.Response(
          '{"total":${rule['operator'] == 'between' ? imported : 106}}',
          200,
        );
      });
      Future<(int, int)?> place(bool newestFirst) async {
        final moved = await client.forkMovedDay(
          '7',
          day: day(105, 80),
          total: 930,
          collapseSeries: false,
          newestFirst: newestFirst,
        );
        return moved == null ? null : (moved.index, moved.count);
      }

      expect(await place(true), (106, 79));
      expect(await place(false), (745, 79));
      imported = 0;
      expect(await place(true), (106, 0));
    });
  });
}
