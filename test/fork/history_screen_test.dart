import 'dart:async';
import 'dart:convert';

import 'package:absorb/screens/fork/history_screen.dart';
import 'package:absorb/services/api_service.dart';
import 'package:absorb/services/fork/history_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _narrow(Widget child, {double scale = 2}) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: const Size(320, 800), textScaler: TextScaler.linear(scale)),
        child: Scaffold(body: SizedBox(width: 320, child: child)),
      ),
    );

const _long = 'An Extremely Long Book Title That Would Never Fit On One Line Of A Small Phone';

void main() {
  group('rows fit a small phone with large text', () {
    testWidgets('the calendar, a week and a month', (tester) async {
      String? opened;
      var stepped = 0;
      Widget calendar(bool month) => _narrow(ListView(children: [
            ForkActivityCalendar(
              selected: '2026-11-09',
              month: month,
              today: '2026-11-09',
              daySeconds: const {'2026-11-06': 4200, '2026-11-07': 20000},
              finishedDays: const {'2026-11-07'},
              onDay: (d) => opened = d,
              onStep: (by) => stepped += by,
              onExpand: () {},
            ),
          ]));
      await tester.pumpWidget(calendar(false));
      expect(tester.takeException(), isNull);
      expect(find.text('Nov 8 – 14'), findsOneWidget);
      expect(find.text('7'), findsNothing);
      await tester.tap(find.text('8'));
      expect(opened, '2026-11-08');
      await tester.tap(find.text('10'));
      expect(opened, '2026-11-08');
      await tester.tap(find.byTooltip('Previous week'));
      expect(stepped, -1);
      expect(tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.chevron_right_rounded)).onPressed, isNull);

      await tester.pumpWidget(calendar(true));
      expect(tester.takeException(), isNull);
      expect(find.text('November 2026'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Saturday, November 7, finished a book'));
      expect(opened, '2026-11-07');
    });

    testWidgets('a read\'s details', (tester) async {
      tester.view.physicalSize = const Size(320, 2400) * tester.view.devicePixelRatio;
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(_narrow(const ForkReadSheet(
        api: null,
        read: ForkHistoryRead(
          id: 1,
          bookId: 1,
          title: _long,
          authors: ['Someone With A Long Name'],
          format: 'epub',
          startedOn: '2026-11-01',
          endedOn: '2026-11-09',
          readNumber: 2,
          completedReads: 3,
          sessions: 12,
          seconds: 32580,
          rating: 4,
          highlightCount: 1,
        ),
        marks: ForkHistoryMarks(
          items: [ForkHistoryMark(text: 'A highlighted line', chapter: 'Chapter One', highlight: true)],
          total: 3,
        ),
      )));
      expect(tester.takeException(), isNull);
      expect(find.text('2nd of 3 reads'), findsOneWidget);
      expect(find.text('9 days'), findsOneWidget);
      expect(find.text('2 more'), findsOneWidget);
    });

    testWidgets('a read without marks says so', (tester) async {
      tester.view.physicalSize = const Size(320, 2400) * tester.view.devicePixelRatio;
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(_narrow(const ForkReadSheet(api: null, read: ForkHistoryRead(id: 1))));
      expect(find.text('No highlights or journal entries from this read.'), findsOneWidget);
    });

    testWidgets('a timeline', (tester) async {
      await tester.pumpWidget(_narrow(ForkHistoryDayTimeline(
        day: ForkHistoryDay(
          day: '2026-11-06',
          usualSeconds: 3180,
          sessions: [
            ForkHistorySession(
              id: 1,
              bookId: '1',
              title: _long,
              listening: false,
              source: 'audiobookshelf',
              startedAt: DateTime.utc(2026, 11, 6, 0, 23),
              seconds: 42,
              progressDelta: 2.3,
            ),
            ForkHistorySession(
              id: 2,
              bookId: '2',
              title: 'Short',
              listening: true,
              source: 'android',
              startedAt: DateTime.utc(2026, 11, 6, 0, 40),
              seconds: 36000,
            ),
          ],
        ),
        coverOf: (_, _) => const SizedBox(width: 44, height: 44),
        onSession: (_) {},
      )));
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('the tabs open on Activity, first on the left, and switch to Stats, Awards and back', (tester) async {
    addTearDown(() => forkStatsPane.value = ForkStatsPane.activity);
    var changes = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: StatefulBuilder(builder: (context, setState) => ForkStatsTabs(onChanged: () => setState(() => changes++)))),
    ));
    expect(forkStatsPane.value, ForkStatsPane.activity);
    double x(String label) => tester.getCenter(find.text(label)).dx;
    expect(x('Activity'), lessThan(x('Stats')));
    expect(x('Stats'), lessThan(x('Awards')));
    await tester.tap(find.text('Stats'));
    await tester.pump();
    expect(forkStatsPane.value, ForkStatsPane.stats);
    await tester.tap(find.text('Stats'));
    await tester.pump();
    expect(changes, 1);
    await tester.tap(find.text('Awards'));
    await tester.pump();
    expect(forkStatsPane.value, ForkStatsPane.awards);
    await tester.tap(find.text('Activity'));
    expect(forkStatsPane.value, ForkStatsPane.activity);
  });

  testWidgets('a timeline lists the finished books above its sessions', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ForkHistoryDayTimeline(
          day: ForkHistoryDay(day: '2026-11-06', sessions: const []),
          finished: const [Text('Finished book')],
          coverOf: (_, _) => const SizedBox(width: 44, height: 44),
          onSession: (_) {},
        ),
      ),
    ));
    expect(find.text('Finished'), findsOneWidget);
    expect(find.text('Finished book'), findsOneWidget);
    expect(find.text('No sessions on this day.'), findsOneWidget);
  });

  testWidgets('a timeline marks each hour once and reports the tapped session', (tester) async {
    ForkHistorySession? tapped;
    ForkHistorySession at(int id, int hour, int minute) => ForkHistorySession(
          id: id,
          bookId: '$id',
          title: 'Book $id',
          listening: false,
          startedAt: DateTime.utc(2026, 11, 6, hour, minute),
          seconds: 60,
        );
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(size: Size(400, 800)),
        child: Scaffold(
          body: ForkHistoryDayTimeline(
            day: ForkHistoryDay(
              day: '2026-11-06',
              sessions: [
                ForkHistorySession(
                  id: 0,
                  bookId: '0',
                  title: 'Overnight',
                  listening: true,
                  startedAt: DateTime.utc(2026, 11, 5, 20, 25),
                  seconds: 60,
                ),
                at(1, 1, 0),
                at(2, 1, 30),
                at(3, 2, 0),
              ],
            ),
            coverOf: (_, _) => const SizedBox(width: 44, height: 44),
            onSession: (s) => tapped = s,
          ),
        ),
      ),
    ));
    expect(find.text('12 AM'), findsOneWidget);
    expect(find.textContaining('From Thu 8:25 PM'), findsOneWidget);
    expect(find.text('1 AM'), findsOneWidget);
    expect(find.text('2 AM'), findsOneWidget);
    expect(find.text('4 sessions · 4 books'), findsOneWidget);
    await tester.tap(find.text('Book 2'));
    expect(tapped?.id, 2);
  });

  testWidgets('a long day lists every session, to scroll, with no button', (tester) async {
    final sessions = [
      for (var h = 0; h < 9; h++)
        ForkHistorySession(
          id: h,
          bookId: '$h',
          title: 'Book $h',
          listening: true,
          startedAt: DateTime.utc(2026, 11, 6, h * 2),
          seconds: 60,
        ),
    ];
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(size: Size(400, 800)),
        child: Scaffold(
          body: ListView(
            children: [
              ForkHistoryDayTimeline(
                day: ForkHistoryDay(day: '2026-11-06', sessions: sessions),
                embedded: true,
                coverOf: (_, _) => const SizedBox(width: 44, height: 44),
                onSession: (_) {},
              ),
            ],
          ),
        ),
      ),
    ));
    for (var h = 0; h < 9; h++) {
      expect(find.text('Book $h', skipOffstage: false), findsOneWidget);
    }
    expect(find.text('Show the whole day'), findsNothing);
  });

  testWidgets('the day reads newest first, and a reading row asks for the ebook cover', (tester) async {
    final covers = <String, bool>{};
    ForkHistorySession at(int id, int hour, bool listening) => ForkHistorySession(
          id: id,
          bookId: '$id',
          title: 'Book $id',
          listening: listening,
          startedAt: DateTime.utc(2026, 11, 6, hour),
          seconds: 60,
        );
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(size: Size(400, 800)),
        child: Scaffold(
          body: ForkHistoryDayTimeline(
            day: ForkHistoryDay(day: '2026-11-06', sessions: [at(1, 1, true), at(2, 5, false), at(3, 9, true)]),
            coverOf: (id, listening) {
              covers[id] = listening;
              return const SizedBox(width: 44, height: 44);
            },
            onSession: (_) {},
          ),
        ),
      ),
    ));
    final tops = [for (final id in [3, 2, 1]) tester.getTopLeft(find.text('Book $id')).dy];
    expect(tops, orderedEquals([...tops]..sort()));
    expect(covers, {'1': true, '2': false, '3': true});
  });

  testWidgets('a book read in one hour is one row that opens to its sessions', (tester) async {
    ForkHistorySession? tapped;
    ForkHistorySession at(int id, int minute, num seconds) => ForkHistorySession(
          id: id,
          bookId: '7',
          title: 'Armageddon',
          listening: true,
          source: 'android',
          startedAt: DateTime.utc(2026, 11, 6, 1, minute),
          seconds: seconds,
          progressDelta: 1,
        );
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(size: Size(400, 800)),
        child: Scaffold(
          body: ForkHistoryDayTimeline(
            day: ForkHistoryDay(day: '2026-11-06', sessions: [at(1, 3, 600), at(2, 12, 600), at(3, 52, 4260)]),
            coverOf: (_, _) => const SizedBox(width: 44, height: 44),
            onSession: (s) => tapped = s,
          ),
        ),
      ),
    ));
    expect(find.text('Armageddon'), findsOneWidget);
    expect(find.textContaining('3 sessions'), findsWidgets);
    expect(find.text('1h 31m'), findsOneWidget);
    await tester.tap(find.text('Armageddon'));
    await tester.pump();
    expect(tapped, isNull);
    expect(find.textContaining('1:12 AM'), findsOneWidget);
    await tester.tap(find.textContaining('1:12 AM'));
    expect(tapped?.id, 2);
  });

  group('routes', () {
    http.Response ok(Object body) =>
        http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      BookOrbitApiService.clearCaches();
    });

    test('marks and ratings use the open routes, and a rating reloads the quarter', () async {
      final calls = <String>[];
      var version = 'v9';
      var rating = 2;
      final api = BookOrbitApiService(
        baseUrl: 'https://history-rating.test',
        token: 't',
        httpClient: MockClient((req) async {
          final path = req.url.path.replaceFirst('/api/v1', '');
          calls.add('${req.method} $path ${req.body}');
          if (path == '/reading-history') {
            return ok({
              'items': [
                {'id': 7, 'bookId': 5, 'title': 'A', 'endedOn': '2026-11-09', 'rating': rating, 'coverVersion': version},
              ],
              'total': 1,
            });
          }
          if (path == '/reading-history/7/marks') {
            return ok({'highlights': [], 'highlightCount': 0, 'journal': [{'id': 1, 'body': 'Note'}], 'journalCount': 1});
          }
          if (path == '/reading-history/7/rating') {
            rating = 4;
            return ok({'rating': 4, 'bookRatingChanged': true});
          }
          return http.Response('{}', 404);
        }),
      );
      expect((await api.forkHistoryReadsOn('2026-11-09')).single.rating, 2);
      expect(api.getCoverUrl('5', width: 200), contains('t=v9'));
      expect((await api.forkHistoryMarks(7)).items.single.text, 'Note');
      expect(await api.forkHistorySetRating(7, 4), 4);
      expect(calls.last, 'PATCH /reading-history/7/rating {"rating":4}');
      // The quarter is read again with the new stars, and a version already
      // known (a book card's own) is never replaced by a history one.
      version = 'v10';
      expect((await api.forkHistoryReadsOn('2026-11-09')).single.rating, 4);
      expect(api.getCoverUrl('5', width: 200), contains('t=v9'));
    });

    test('a day lists every read finished on it, from its quarter', () async {
      final queries = <Map<String, String>>[];
      final api = BookOrbitApiService(
        baseUrl: 'https://history-quarter.test',
        token: 't',
        httpClient: MockClient((req) async {
          queries.add(req.url.queryParameters);
          return ok({
            'items': [
              {'id': 1, 'title': 'A', 'endedOn': '2026-08-14'},
              {'id': 2, 'title': 'B', 'endedOn': '2026-08-15'},
            ],
            'total': 2,
          });
        }),
      );
      final reads = await api.forkHistoryReadsOn('2026-08-14');
      expect(reads.map((r) => r.id), [1]);
      expect(queries.single, {'year': '2026', 'quarter': '3', 'limit': '200', 'offset': '0'});
    });

    testWidgets('a rating saved after its sheet closed still reaches the list', (tester) async {
      final saved = Completer<http.Response>();
      // Made on the real clock: a new service starts the media proxy, whose
      // server keeps a timer the fake clock would report as pending.
      final api = (await tester.runAsync(() async {
        final made = BookOrbitApiService(
          baseUrl: 'https://history-closed.test',
          token: 't',
          httpClient: MockClient((req) => saved.future),
        );
        await Future<void>.delayed(const Duration(milliseconds: 200));
        return made;
      }))!;
      ForkHistoryRead? heard;
      await tester.pumpWidget(_narrow(
        ForkReadSheet(api: api, read: const ForkHistoryRead(id: 7), onRated: (r) => heard = r),
        scale: 1,
      ));
      await tester.tap(find.bySemanticsLabel('3 stars'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        saved.complete(ok({'rating': 3, 'bookRatingChanged': true}));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      expect(heard?.rating, 3);
    });

    test('a day never asks a route kept for the official app, and survives a book failing', () async {
      final paths = <String>[];
      final now = DateTime.now().toUtc();
      final day =
          '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      final api = BookOrbitApiService(
        baseUrl: 'https://history-day.test',
        token: 't',
        httpClient: MockClient((req) async {
          final path = req.url.path.replaceFirst('/api/v1', '');
          paths.add(path);
          if (path.contains('/user-statistics/activity-')) {
            return http.Response(jsonEncode({'errorCode': 'APP_ATTEST_REQUIRED'}), 403);
          }
          if (path == '/user-statistics/session-timeline') {
            return ok({
              'items': [
                {
                  'sessionId': 1,
                  'bookId': 5,
                  'bookTitle': 'A',
                  'bookFormat': 'm4b',
                  'bookSource': 'android',
                  'startedAt': '${day}T12:00:00.000Z',
                  'endedAt': '${day}T12:01:00.000Z',
                  'durationSeconds': 60,
                },
                {
                  'sessionId': 2,
                  'bookId': 6,
                  'bookTitle': 'B',
                  'bookFormat': 'm4b',
                  'bookSource': 'ios',
                  'startedAt': '${day}T12:10:00.000Z',
                  'endedAt': '${day}T12:11:00.000Z',
                  'durationSeconds': 60,
                },
              ],
            });
          }
          if (path == '/books/5/sessions') {
            return ok({
              'items': [
                {'id': 1, 'progressDelta': 1.5},
              ],
            });
          }
          if (path == '/users/me/settings' || path.endsWith('/settings')) return ok({'timezone': 'UTC'});
          return http.Response(jsonEncode({'message': 'no'}), 500);
        }),
      );
      final result = await api.forkHistoryDay(day);
      expect(paths.where((p) => p.contains('/user-statistics/activity-')), isEmpty);
      expect(result.sessions.map((s) => s.title), ['A', 'B']);
      expect(result.sessions.first.progressLabel, '+1.5%');
      expect(result.sessions.last.progressLabel, isNull);
      expect(result.sessions.first.detail?['id'], 'bo-session-1');
    });

    test("a read's sessions are read newest first, stop once all are in, and reload after a change", () async {
      final asked = <Map<String, String>>[];
      final api = BookOrbitApiService(
        baseUrl: 'https://history-read.test',
        token: 't',
        httpClient: MockClient((req) async {
          final path = req.url.path.replaceFirst('/api/v1', '');
          if (path == '/books/5/sessions' && req.method == 'GET') {
            asked.add(req.url.queryParameters);
            final page = int.parse(req.url.queryParameters['page']!);
            return ok({
              'items': [
                for (var i = 0; i < 100; i++)
                  {
                    'id': page * 1000 + i,
                    'attemptId': i < 50 ? 9 : 8,
                    'startedAt': '2026-10-01T12:00:00.000Z',
                    'endedAt': '2026-10-01T12:10:00.000Z',
                    'durationSeconds': 600,
                    'format': 'm4b',
                  },
              ],
              'total': 1000,
            });
          }
          if (path == '/books/5/sessions/1001' && req.method == 'DELETE') return ok({});
          if (path.endsWith('/settings')) return ok({'timezone': 'UTC'});
          return ok({});
        }),
      );
      const read = ForkHistoryRead(id: 9, bookId: 5, endedOn: '2026-10-02', sessions: 100);
      final days = await api.forkHistoryReadDays(read);
      expect(days.single.sessions, hasLength(100));
      expect(asked, hasLength(2));
      expect(asked.first['sortDir'], 'desc');
      expect(asked.first.containsKey('dateFrom'), isFalse);
      await api.forkHistoryReadDays(read);
      expect(asked, hasLength(2));
      expect(await api.deleteListeningSession('bo-session-1001', itemId: '5'), isTrue);
      await api.forkHistoryReadDays(read);
      expect(asked, hasLength(4));
    });
  });
}
