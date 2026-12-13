import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:absorb/services/api_service.dart';
import 'package:absorb/services/fork/fork_backup.dart';
import 'package:absorb/services/fork/notification_interval.dart';
import 'package:absorb/services/fork/phone_notifications.dart';
import 'package:absorb/services/player_settings.dart';
import 'package:absorb/services/server_backend.dart';
import 'package:absorb/services/server_notifications.dart';
import 'package:flutter/material.dart' show Color, Icons;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _releases = ForkNotifChannel.releases;
const _ready = ForkNotifChannel.ready;
const _attention = ForkNotifChannel.attention;
const _guides = ForkNotifChannel.guides;

ServerNotification _n(
  String type, {
  int id = 7,
  String? url,
  Map<String, dynamic> meta = const {},
  int at = 0,
  bool read = false,
}) => ServerNotification(
  id: id,
  type: type,
  title: 'Title',
  message: 'Message',
  actionUrl: url,
  meta: meta,
  read: read,
  updatedAt: DateTime.fromMillisecondsSinceEpoch(at),
);

const _both = ['ebook', 'audiobook'];

String _payload(
  ServerNotification n,
  String scope, [
  List<String> wanted = _both,
]) => forkNotificationPayload((notification: n, scope: scope, wanted: wanted));

/// A BookOrbit that keeps the account's settings and lists one notification.
class _Server {
  Map<String, dynamic> prefs;
  bool down = false;
  bool requestsHidden = false;
  int writes = 0;
  List<int> listed;
  _Server({this.prefs = const {}, this.listed = const []});

  late final api = BookOrbitApiService(
    baseUrl: 'https://bookorbit.test',
    token: 't',
    httpClient: MockClient((req) async {
      http.Response json(Object? o) => http.Response(
        jsonEncode(o),
        200,
        headers: {'content-type': 'application/json'},
      );
      if (down) return http.Response('', 503);
      if (req.url.path.endsWith('/auth/me')) {
        return json({
          'id': 1,
          'permissions': ['notification_access'],
          'settings': {
            'notificationPreferences': prefs,
            if (requestsHidden) 'showBookRequests': false,
          },
        });
      }
      if (req.url.path.endsWith('/users/me/settings')) {
        writes++;
        prefs =
            ((jsonDecode(req.body) as Map)['settings']
                as Map)['notificationPreferences'];
        return json({});
      }
      if (req.url.path.endsWith('/notifications')) {
        return json({
          'items': [
            for (final at in listed)
              {
                'id': at,
                'type': 'scan_completed',
                'title': 'Scan',
                'updatedAt': DateTime.fromMillisecondsSinceEpoch(
                  at,
                  isUtc: true,
                ).toIso8601String(),
              },
          ],
          'total': listed.length,
        });
      }
      return http.Response('{}', 404);
    }),
  );
}

void main() {
  test('the check is on every 15 minutes for BookOrbit and off elsewhere', () {
    expect(forkNotifDefaultFor(ServerBackend.bookorbit), 15);
    expect(forkNotifDefaultFor(ServerBackend.audiobookshelf), 0);
  });

  group('the first check', () {
    Future<int?> startWith(
      Map<String, Object> stored, {
      _Server? server,
    }) async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues(stored);
      await forkNoteNotificationStart(
        server?.api,
        now: DateTime.fromMillisecondsSinceEpoch(5000),
      );
      return (await SharedPreferences.getInstance()).getInt(
        kForkNotifiedThroughKey,
      );
    }

    const on = {
      'server_backend': 'bookorbit',
      'episodeNotifIntervalMinutes': 15,
    };

    test("counts from sign-in, by BookOrbit's clock", () async {
      expect(await startWith(on, server: _Server(listed: [3000, 2000])), 3000);
      expect(await startWith(on, server: _Server()), 0);
    });
    test("goes by the phone's clock when BookOrbit can't be read", () async {
      expect(await startWith(on, server: _Server()..down = true), 5000);
    });
    test('keeps the time an earlier check reached', () async {
      final stored = {...on, kForkNotifiedThroughKey: 1000};
      final server = _Server(listed: [3000]);
      expect(await startWith(stored, server: server), 1000);
    });
    test('starts over when the check is turned back on', () async {
      final server = _Server(listed: [3000]);
      final off = {
        ...on,
        'episodeNotifIntervalMinutes': 0,
        kForkNotifiedThroughKey: 1000,
      };
      expect(await startWith(off, server: server), isNull);
      await PlayerSettings.setEpisodeNotifIntervalMinutes(15);
      await forkNoteNotificationStart(server.api);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(kForkNotifiedThroughKey), 3000);
    });
    test('is left alone when the check is off or signed out', () async {
      final off = {...on, 'episodeNotifIntervalMinutes': 0};
      expect(await startWith(off, server: _Server(listed: [3000])), isNull);
      expect(await startWith(on), isNull);
    });
  });

  test('podcasts wait until the account picks an interval', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await forkNotifIntervalChosen(), isFalse);
    SharedPreferences.setMockInitialValues({'episodeNotifIntervalMinutes': 15});
    expect(await forkNotifIntervalChosen(), isTrue);
  });

  test('a backup keeps the interval only when it was picked', () async {
    const key = 'episodeNotifIntervalMinutes';
    SharedPreferences.setMockInitialValues({});
    expect(await forkNotifIntervalToKeep(15), isNull);
    // Upstream's own default, as it has always been saved.
    expect(await forkNotifIntervalToKeep(0), 0);
    SharedPreferences.setMockInitialValues({key: 15});
    expect(await forkNotifIntervalToKeep(15), 15);
  });

  test('two that come at once are both noted as shown', () async {
    SharedPreferences.setMockInitialValues({});
    final a = _n('scan_failed', id: 1), b = _n('scan_failed', id: 2);
    await [forkNotificationSeen(a), forkNotificationSeen(b)].wait;
    expect(await forkSeenNotifications(), {
      forkNotifArrival(a),
      forkNotifArrival(b),
    });
  });

  group('what a check shows', () {
    final items = [
      _n('story_guide_ready', id: 4, at: 400),
      _n('book_request_available', id: 3, at: 300),
      _n('monitored_release_available', id: 2, at: 200, read: true),
      _n('monitored_release_available', id: 1, at: 100),
    ];

    test('unread and newer ones of the types on, oldest first', () {
      final plan = forkPlanNotifications(
        items,
        through: 50,
        on: {_releases, _ready},
      );
      expect(plan.shown.map((n) => n.id), [1, 3]);
      expect((plan.folded, plan.fresh, plan.through), (0, 3, 400));
    });

    test('not what an earlier check or the open app showed', () {
      expect(
        forkPlanNotifications(items, through: 100, on: {_releases}).shown,
        isEmpty,
      );
      final seen = {forkNotifArrival(items[1])};
      ForkNotifPlan plan(List<ServerNotification> items) =>
          forkPlanNotifications(items, through: 250, on: {_ready}, seen: seen);
      expect(plan(items).shown, isEmpty);
      // The same one happening again is news.
      final again = _n('book_request_available', id: 3, at: 500);
      expect(plan([again]).shown, [again]);
    });

    test('nothing new leaves the time alone', () {
      final plan = forkPlanNotifications(items, through: 900, on: {_ready});
      expect((plan.shown.length, plan.through), (0, 900));
    });

    test('five on their own, and more folded under the newest four', () {
      ForkNotifPlan plan(int count) => forkPlanNotifications(
        [
          for (var i = 1; i <= count; i++)
            _n('book_request_available', id: i, at: i),
        ],
        through: 0,
        on: {_ready},
      );
      expect((plan(5).shown.length, plan(5).folded), (5, 0));
      expect(plan(7).shown.map((n) => n.id), [4, 5, 6, 7]);
      expect(plan(7).folded, 3);
    });
  });

  group('what leaves the shade', () {
    final showing = {
      for (final i in [1, 2, 3]) forkPhoneNotificationId(i),
    };
    final items = [
      _n('scan_failed', id: 1),
      _n('scan_failed', id: 2, read: true),
    ];

    test('what was read, and what was cleared when the list is whole', () {
      expect(forkStaleNotifications(showing, items, 2), {
        forkPhoneNotificationId(2),
        forkPhoneNotificationId(3),
      });
    });
    test('only what was read when there is more than was listed', () {
      expect(forkStaleNotifications(showing, items, 40), {
        forkPhoneNotificationId(2),
      });
    });
    test("ids stay clear of the header's and the fold's", () {
      for (final id in [0, 1, 65535, 65536, 0xFFFFFF]) {
        expect(forkPhoneNotificationId(id), lessThan(kForkNotifHeaderId));
      }
      expect(forkPhoneNotificationId(1), isNot(forkPhoneNotificationId(65537)));
    });
  });

  group('a phone notification payload', () {
    ForkTappedNotification? roundTrip(ServerNotification n) =>
        forkParseNotificationPayload(_payload(n, 'https://server.test|reader'));

    test('keeps the notification, where it leads and its account', () {
      final tapped = roundTrip(_n('book_request_available', url: '/book/42'))!;
      expect(tapped.scope, 'https://server.test|reader');
      expect(tapped.notification.id, 7);
      final link = forkNotificationLink(tapped.notification)!;
      expect((link.kind, link.bookId), (NotificationLinkKind.book, '42'));
    });

    test('opens the book in the details when there is no link', () {
      for (final id in [42, '42']) {
        final link = forkNotificationLink(
          roundTrip(_n('read_aloud_ready', meta: {'bookId': id}))!.notification,
        )!;
        expect((link.kind, link.bookId), (NotificationLinkKind.book, '42'));
      }
    });

    test('opens requests, Awards and releases', () {
      expect(
        forkNotificationLink(
          roundTrip(
            _n('book_request_approved', url: '/requests'),
          )!.notification,
        )?.kind,
        NotificationLinkKind.requests,
      );
      expect(
        forkNotificationLink(
          roundTrip(_n('achievement_unlocked'))!.notification,
        )?.kind,
        NotificationLinkKind.achievements,
      );
      expect(
        forkIsReleaseNotification(
          roundTrip(_n('monitored_release_available'))!.notification,
        ),
        isTrue,
      );
    });

    test('leads nowhere for a scan', () {
      expect(
        forkNotificationLink(
          roundTrip(_n('scan_completed', url: '/library/1'))!.notification,
        ),
        isNull,
      );
    });

    test('keeps the watched book and the formats it is out in', () {
      final n = roundTrip(
        _n(
          'monitored_release_available',
          meta: {
            'workId': 'w1',
            'formats': ['audiobook', 'ebook'],
          },
        ),
      )!.notification;
      expect(forkReleaseWorkId(n), 'w1');
      expect(forkRequestActions(n).single.label, 'Request both');
    });

    test('keeps the formats to ask for, both when it names none', () {
      List<String>? wanted(String payload) =>
          forkParseNotificationPayload(payload)?.wanted;
      final n = _n('monitored_release_available');
      expect(wanted(_payload(n, 's', ['audiobook'])), ['audiobook']);
      expect(wanted('bonotif:{"id":7,"type":"x","title":"T"}'), _both);
    });

    test("leaves upstream's payloads and broken ones alone", () {
      for (final p in [
        null,
        'bonotif',
        'upcoming',
        'show:1',
        'bonotif:',
        'bonotif:{',
        'bonotif:[]',
        'bonotif:{}',
        'bonotif:{"id":"seven"}',
      ]) {
        expect(forkParseNotificationPayload(p), isNull, reason: '$p');
      }
    });
  });

  group('covers', () {
    ServerNotification release() => _n(
      'monitored_release_available',
      meta: {'workId': 'w1', 'formats': _both},
    );

    test("a release has the Watchlist's cover", () {
      const art = {
        'coverUrl': 'https://a.test/book.jpg?x=1&y=2',
        'audioCoverUrl': 'https://a.test/audio.jpg',
      };
      String? path(Map<String, dynamic>? work) =>
          forkNotificationCoverPath(release(), work);
      expect(
        path(art),
        '/monitored/cover?url=https%3A%2F%2Fa.test%2Faudio.jpg',
      );
      expect(
        path({'coverUrl': art['coverUrl']}),
        '/monitored/cover?url=https%3A%2F%2Fa.test%2Fbook.jpg%3Fx%3D1%26y%3D2',
      );
      expect(
        path({
          ...art,
          'matchedBookIds': {'audiobook': 5},
        }),
        '/books/5/thumbnail?medium=audio',
      );
      expect(path(const {}), isNull);
      expect(path(null), isNull);
    });

    test('one about a library book has its cover, others none', () {
      expect(
        forkNotificationCoverPath(
          _n('book_request_available', url: '/book/42'),
        ),
        '/books/42/thumbnail',
      );
      expect(
        forkNotificationCoverPath(
          _n('read_aloud_ready', meta: {'bookId': '42/../../users'}),
        ),
        isNull,
      );
      expect(
        forkNotificationCoverPath(
          _n('book_request_approved', url: '/requests'),
        ),
        isNull,
      );
    });

    testWidgets('a tall cover fits whole in the square', (tester) async {
      await tester.runAsync(() async {
        Future<ui.Image> decode(Uint8List bytes) async =>
            (await (await ui.instantiateImageCodec(
              bytes,
            )).getNextFrame()).image;
        final recorder = ui.PictureRecorder();
        ui.Canvas(recorder).drawPaint(ui.Paint());
        final tall = await recorder.endRecording().toImage(400, 600);
        final png = await tall.toByteData(format: ui.ImageByteFormat.png);

        final square = await decode(
          (await forkSquareCover(png!.buffer.asUint8List()))!,
        );
        expect((square.width, square.height), (192, 192));
        final pixels = (await square.toByteData())!;
        int alpha(int x, int y) => pixels.getUint8((y * 192 + x) * 4 + 3);
        expect([alpha(5, 96), alpha(186, 96)], [0, 0]);
        expect([alpha(96, 1), alpha(96, 190), alpha(40, 96)], [255, 255, 255]);

        expect(await forkSquareCover(Uint8List.fromList([1, 2, 3])), isNull);

        // A problem's cover carries a mark in its colour, in the corner.
        final marked = await decode(
          (await forkSquareCover(
            png.buffer.asUint8List(),
            badge: const Color(0xFFD32F2F),
          ))!,
        );
        final m = (await marked.toByteData())!;
        int at(int x, int y, int c) => m.getUint8((y * 192 + x) * 4 + c);
        expect([at(140, 165, 0), at(140, 165, 3)], [0xD3, 255]);
        expect(at(5, 96, 3), 0);
      });
    });

    test("a request's cover: the book it became, then the one asked with", () {
      expect(
        forkNotificationRequestId(
          _n('book_request_submitted', meta: {'requestId': 9}),
        ),
        9,
      );
      expect(forkNotificationRequestId(_n('scan_completed')), isNull);
      expect(
        forkRequestCoverPaths({
          'matchedBookId': 5,
          'mediaKind': 'audiobook',
          'coverUrl': 'https://assets.hardcover.app/a.jpg?x=1',
        }),
        [
          '/books/5/thumbnail?medium=audio',
          '/monitored/cover?url=https%3A%2F%2Fassets.hardcover.app%2Fa.jpg%3Fx%3D1',
        ],
      );
      expect(forkRequestCoverPaths({'mediaKind': 'ebook'}), isEmpty);
      // Never one that isn't secure.
      expect(
        forkRequestCoverPaths({'coverUrl': 'http://192.168.1.2/c.jpg'}),
        isEmpty,
      );
    });

    test('a cover BookOrbit refuses falls to the next', () async {
      final asked = <String>[];
      final api = BookOrbitApiService(
        baseUrl: 'https://bookorbit.test',
        token: 't',
        httpClient: MockClient((req) async {
          asked.add(req.url.path);
          if (req.url.path.endsWith('/book-requests/9')) {
            return http.Response(
              jsonEncode({
                'id': 9,
                'matchedBookId': 5,
                'coverUrl': 'https://assets.hardcover.app/a.jpg',
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (req.url.path.endsWith('/monitored/cover')) {
            return http.Response.bytes([1, 2, 3], 200);
          }
          if (req.url.path.endsWith('/books/7/thumbnail')) {
            return http.Response.bytes([7], 200);
          }
          return http.Response('', 403);
        }),
      );
      final bytes = await forkNotificationCoverBytes(
        api,
        _n('book_request_approved', url: '/requests', meta: {'requestId': 9}),
        null,
      );
      expect(bytes, [1, 2, 3]);
      expect(asked.map((p) => p.split('/v1').last), [
        '/book-requests/9',
        '/books/5/thumbnail',
        '/monitored/cover',
      ]);
      expect(
        await forkNotificationCoverBytes(api, _n('scan_completed'), null),
        isNull,
      );

      // Its own book's cover first; the request isn't read when that works.
      asked.clear();
      expect(
        await forkNotificationCoverBytes(
          api,
          _n('book_request_available', url: '/book/7', meta: {'requestId': 9}),
          null,
        ),
        [7],
      );
      expect(asked.map((p) => p.split('/v1').last), ['/books/7/thumbnail']);
    });

    test('one without a cover has its icon, in the colours of the list', () {
      expect(
        forkNotificationIcon(
          _n(
            'achievement_unlocked',
            meta: {'iconName': 'flame', 'rarity': 'epic'},
          ),
        ),
        (Icons.local_fire_department_rounded, const Color(0xFFA855F7)),
      );
      expect(forkNotificationIcon(_n('achievement_unlocked')), (
        Icons.emoji_events_rounded,
        const Color(0xFF7C8B99),
      ));
      expect(forkNotificationIcon(_n('scan_completed')), (
        Icons.document_scanner_rounded,
        const Color(0xFF4A62A8),
      ));
      expect(
        forkNotificationIcon(_n('book_dock_digest_needs_review')).$1,
        Icons.move_to_inbox_rounded,
      );
      expect(
        forkNotificationIcon(_n('email_failed')).$2,
        const Color(0xFFD32F2F),
      );
      // Types upstream's table lacks have icons and severities of their own.
      expect(forkNotificationIcon(_n('monitored_release_available')), (
        Icons.new_releases_rounded,
        const Color(0xFF4A62A8),
      ));
      expect(forkNotificationIcon(_n('web_serial_completed_with_gaps')), (
        Icons.rss_feed_rounded,
        const Color(0xFFFFA000),
      ));
      expect(forkProblemColor(_n('read_aloud_ready')), isNull);
      expect(
        forkProblemColor(_n('read_aloud_failed')),
        const Color(0xFFD32F2F),
      );
    });

    testWidgets('an icon is drawn on a tinted square', (tester) async {
      await tester.runAsync(() async {
        final png = await forkIconPicture((
          Icons.move_to_inbox_rounded,
          const Color(0xFF4A62A8),
        ));
        final image = (await (await ui.instantiateImageCodec(
          png!,
        )).getNextFrame()).image;
        expect((image.width, image.height), (192, 192));
        final pixels = (await image.toByteData())!;
        int alpha(int x, int y) => pixels.getUint8((y * 192 + x) * 4 + 3);
        // Rounded corners stay clear; the square's edge is tinted.
        expect(alpha(1, 1), 0);
        expect(alpha(96, 2), inInclusiveRange(30, 50));
      });
    });
  });

  group('request buttons', () {
    const both = {
      'workId': 'w1',
      'formats': ['audiobook', 'ebook'],
    };
    const pending = ForkRequestState.pending;
    const done = ForkRequestState.done;
    List<String> labels(
      ServerNotification n, {
      String setting = 'both',
      Map<String, ForkRequestState> requests = const {},
    }) => [
      for (final a in forkRequestActions(
        n,
        wanted: forkWantedFormats(setting),
        requests: requests,
      ))
        a.label,
    ];
    ServerNotification out(List<String> formats) => _n(
      'monitored_release_available',
      meta: {'workId': 'w1', 'formats': formats},
    );

    test("one, for the Watchlist setting's formats", () {
      final n = out(['audiobook', 'ebook']);
      expect(labels(n), ['Request both']);
      expect(labels(n, setting: 'ebook'), ['Request ebook']);
      expect(labels(n, setting: 'audiobook'), ['Request audiobook']);
    });

    test('plain when the book is out in one format', () {
      expect(labels(out(['ebook'])), ['Request']);
      expect(labels(out(['ebook']), setting: 'ebook'), ['Request']);
      expect(labels(out(['ebook']), setting: 'audiobook'), isEmpty);
    });

    test('its tap names the formats back', () {
      List<String> asks(String setting) => forkRequestedFormats(
        forkRequestActions(
          out(_both),
          wanted: forkWantedFormats(setting),
        ).single.id,
      );
      expect(asks('both'), _both);
      expect(asks('audiobook'), ['audiobook']);
      expect(forkRequestedFormats('request:else'), isEmpty);
      expect(forkRequestedFormats(null), isEmpty);
    });

    test('back for the format that failed, gone once all are asked for', () {
      final n = out(_both);
      expect(labels(n, requests: {'ebook': done}), ['Request audiobook']);
      expect(labels(n, requests: {'ebook': pending}), ['Request audiobook']);
      expect(
        labels(n, requests: {'ebook': done, 'audiobook': pending}),
        isEmpty,
      );
      expect(labels(n, setting: 'ebook', requests: {'ebook': done}), isEmpty);
    });

    test('both at once keep their own state', () async {
      SharedPreferences.setMockInitialValues({});
      await forkSetRequest('a|me', 7, 'ebook', pending);
      await forkSetRequest('a|me', 7, 'audiobook', pending);
      await forkSetRequest('a|me', 7, 'ebook', done);
      expect(await forkRequestsFor('a|me', 7), {
        'ebook': done,
        'audiobook': pending,
      });
      expect(await forkRequestsFor('b|me', 7), isEmpty);
      await forkSetRequest('a|me', 7, 'audiobook', null);
      expect(await forkRequestsFor('a|me', 7), {'ebook': done});
    });

    test('the notification says how each stands, a short line for each', () {
      expect(forkRequestStatus({'ebook': pending}), ['Ebook being requested…']);
      expect(forkRequestStatus({'audiobook': done, 'ebook': done}), [
        'Ebook and audiobook requested',
      ]);
      expect(
        forkRequestStatus({'ebook': done}, failed: {'audiobook': 'No room.'}),
        ['Ebook requested', 'Audiobook not requested: No room'],
      );
    });

    test('what failed is said once when both failed alike', () {
      expect(
        forkRequestStatus({}, failed: {'ebook': 'No', 'audiobook': 'No'}),
        ['Ebook and audiobook not requested: No'],
      );
      expect(
        forkRequestStatus({}, failed: {'ebook': 'No', 'audiobook': 'Full'}),
        ['Ebook not requested: No', 'Audiobook not requested: Full'],
      );
    });

    test('none without a watched book, or on another type', () {
      expect(labels(_n('book_request_available', meta: both)), isEmpty);
      expect(
        labels(
          _n(
            'monitored_release_available',
            meta: {
              'formats': ['ebook'],
            },
          ),
        ),
        isEmpty,
      );
      expect(
        labels(_n('monitored_release_available', meta: {'workId': 'w1'})),
        isEmpty,
      );
    });
  });

  test('a Dock notification leads to the Dock, from the shade too', () {
    ServerNotification dock(String? url) => ServerNotification(
      id: 1,
      type: 'book_dock_digest_needs_review',
      title: 'Title',
      actionUrl: url,
    );
    final tapped = forkParseNotificationPayload(
      _payload(dock('/book-dock'), ''),
    )!.notification;
    expect(forkIsDockNotification(tapped), isTrue);
    expect(forkIsDockNotification(dock(null)), isFalse);
    expect(forkIsDockNotification(dock('/book/5')), isFalse);
  });

  group('types', () {
    test('every notification has one', () {
      for (final (type, channel) in [
        ('monitored_release_available', ForkNotifChannel.releases),
        ('book_request_available', ForkNotifChannel.ready),
        ('book_request_approved', ForkNotifChannel.requests),
        ('story_guide_ready', ForkNotifChannel.guides),
        ('read_aloud_ready', ForkNotifChannel.readAlongs),
        ('achievement_unlocked', ForkNotifChannel.achievements),
        ('book_dock_finalized', ForkNotifChannel.imports),
        ('web_serial_completed', ForkNotifChannel.imports),
        ('scan_completed', ForkNotifChannel.server),
        // Better shown than lost.
        ('something_new', ForkNotifChannel.attention),
      ]) {
        expect(ForkNotifChannel.of(_n(type)), channel, reason: type);
      }
    });

    test('what failed or waits for you is kept apart from good news', () {
      for (final type in [
        'story_guide_failed',
        'story_guides_imported_needs_review',
        'read_aloud_needs_review',
        'book_dock_digest_needs_review',
        'book_dock_finalized_with_errors',
        'book_request_submitted',
        'book_request_needs_review',
        'book_request_needs_release',
        'book_request_rejected',
        'book_request_failed',
        'web_serial_completed_with_gaps',
        'web_serial_failed',
        'scan_failed',
        'something_new_failed',
      ]) {
        expect(
          ForkNotifChannel.of(_n(type)),
          ForkNotifChannel.attention,
          reason: type,
        );
      }
    });

    test('every switch is in the backup', () async {
      SharedPreferences.setMockInitialValues({
        for (final c in ForkNotifChannel.values) c.prefsKey: true,
      });
      final scoped = (await forkBackupExport())['scoped'] as Map;
      expect(
        scoped.keys,
        containsAll(ForkNotifChannel.values.map((c) => c.prefsKey)),
      );
    });
  });

  group("BookOrbit's settings", () {
    const on = {_releases, _ready, _attention};
    ForkNotifLevels all([Map<String, String> but = const {}]) => {
      for (final c in forkNotifCategories) c: 'all',
      ...but,
    };

    test('follow a type turned off or on there', () {
      // The first read only takes away: what the phone has off stays off.
      expect(forkFollowLevels(on: on, levels: all()), on);
      expect(forkFollowLevels(on: on, levels: all({'monitored': 'off'})), {
        _ready,
        _attention,
      });
      expect(
        forkFollowLevels(
          on: on,
          levels: all(),
          before: all({'storyGuides': 'problems'}),
        ),
        {...on, _guides},
      );
    });

    test("keep the phone's own choice when nothing changed there", () {
      expect(forkFollowLevels(on: {_ready}, levels: all(), before: all()), {
        _ready,
      });
    });

    ForkNotifLevels changes(
      ForkNotifChannel type,
      bool turnOn,
      Set<ForkNotifChannel> left, {
      Map<String, String> but = const {},
      bool approves = false,
    }) => forkLevelChanges(
      type,
      turnOn: turnOn,
      on: left,
      levels: all(but),
      approves: approves,
    );

    test('a type turned off keeps its problems while those are wanted', () {
      expect(changes(_guides, false, on), {'storyGuides': 'problems'});
      expect(changes(_guides, false, {_ready}), {'storyGuides': 'off'});
      expect(changes(_releases, false, {_ready, _attention}), {
        'monitored': 'off',
      });
    });

    test('a category another type needs is left alone', () {
      expect(changes(_ready, false, {ForkNotifChannel.requests}), isEmpty);
      expect(changes(_ready, false, {_attention}), {
        'bookRequests': 'problems',
      });
      // Requests to approve come as good news, so problems would lose them.
      expect(changes(_ready, false, {_attention}, approves: true), isEmpty);
    });

    test('a type turned on gets all, one off there already stays off', () {
      expect(changes(_guides, true, {_guides}, but: {'storyGuides': 'off'}), {
        'storyGuides': 'all',
      });
      expect(
        changes(ForkNotifChannel.imports, false, on, but: {'bookDock': 'off'}),
        {'webSerials': 'problems'},
      );
    });

    test('requests to approve go off with the last type that needs them', () {
      final left = changes(_attention, false, {_guides}, approves: true);
      expect(left, {'bookRequests': 'off'});
      expect(changes(_attention, false, {_ready}, approves: true), isEmpty);
      expect(changes(_attention, false, {_guides}), isEmpty);
    });

    test('problems turned off or on leave the good news alone', () {
      final but = {'storyGuides': 'problems', 'email': 'off'};
      expect(changes(_attention, false, {_ready}, but: but), {
        'storyGuides': 'off',
      });
      expect(changes(_attention, true, on, but: but), {'email': 'problems'});
      expect(changes(_attention, true, on, but: {'monitored': 'off'}), isEmpty);
    });

    test('a switch changes BookOrbit and keeps the rest of it', () async {
      SharedPreferences.setMockInitialValues({});
      final server = _Server(prefs: {'email': 'off', 'later': 'all'});
      expect(await forkTurnNotification(server.api, _releases, false), isTrue);
      expect(server.prefs, {
        'email': 'off',
        'later': 'all',
        'monitored': 'off',
      });
      expect(await forkEnabledNotifications(), {_ready, _attention});

      // Turned back on in the web app, it comes back on here.
      server.prefs = {...server.prefs, 'monitored': 'all'};
      final read = (await server.api.forkNotificationLevels(fresh: true))!;
      expect(await forkFollowBookOrbit(read.levels), on);
      expect(await forkEnabledNotifications(), on);
    });

    test('a switch restored on goes off again when BookOrbit is off', () async {
      SharedPreferences.setMockInitialValues({});
      final levels = all({'monitored': 'off'});
      expect(await forkFollowBookOrbit(levels), {_ready, _attention});
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_releases.prefsKey, true);
      expect(await forkFollowBookOrbit(levels), {_ready, _attention});
      expect(await forkEnabledNotifications(), {_ready, _attention});
    });

    test('hidden book requests read as off and lock their switches', () async {
      SharedPreferences.setMockInitialValues({});
      final server = _Server()..requestsHidden = true;
      final read = (await server.api.forkNotificationLevels(fresh: true))!;
      expect(read.requestsHidden, isTrue);
      // As stored; only following reads it as off.
      expect(read.levels['bookRequests'], 'all');
      expect(await forkFollowBookOrbit(read.levels, requestsHidden: true), {
        _releases,
        _attention,
      });
      expect(
        [
          for (final t in ForkNotifChannel.values)
            if (t.hiddenWith(requestsHidden: true)) t,
        ],
        [_ready, ForkNotifChannel.requests],
      );
      expect(await forkTurnNotification(server.api, _ready, true), isFalse);
      expect(server.writes, 0);
      // Off still works, and others are untouched.
      expect(await forkTurnNotification(server.api, _releases, false), isTrue);
    });

    test('hidden book requests keep their stored level', () async {
      SharedPreferences.setMockInitialValues({});
      final server = _Server(prefs: {'bookRequests': 'all', 'email': 'off'})
        ..requestsHidden = true;
      await forkTurnNotification(server.api, _attention, false);
      expect(await forkTurnNotification(server.api, _attention, true), isTrue);
      expect(server.prefs['bookRequests'], 'all');
      expect(server.prefs['email'], 'problems');

      server.prefs = {...server.prefs, 'bookRequests': 'problems'};
      expect(await forkTurnNotification(server.api, _attention, false), isTrue);
      expect(server.prefs['bookRequests'], 'problems');
      expect(server.prefs['email'], 'off');
    });

    test('a switch changes nothing when BookOrbit is away', () async {
      SharedPreferences.setMockInitialValues({});
      final server = _Server()..down = true;
      expect(await forkTurnNotification(server.api, _releases, false), isFalse);
      expect(await forkTurnNotification(null, _releases, false), isFalse);
      expect(await forkEnabledNotifications(), on);
    });
  });
}
