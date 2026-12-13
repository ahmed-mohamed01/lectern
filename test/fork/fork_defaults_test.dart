import 'dart:convert';

import 'package:absorb/services/api_service.dart';
import 'package:absorb/services/ebook_annotation_service.dart';
import 'package:absorb/main.dart' show rootNavigatorKey;
import 'package:absorb/providers/fork/account_look.dart';
import 'package:absorb/services/fork/settings_sync_bookorbit.dart';
import 'package:absorb/services/fork/theme/bo_theme.dart';
import 'package:absorb/services/fork/theme/theme_store.dart';
import 'package:absorb/services/player_settings.dart';
import 'package:absorb/services/scoped_prefs.dart';
import 'package:absorb/services/settings_sync_service.dart';
import 'package:absorb/services/server_backend.dart';
import 'package:absorb/services/user_account_service.dart';
import 'package:absorb/widgets/fork/settings_restore_prompt.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A BookOrbit server holding one account's settings copy.
class _Server {
  Map<String, dynamic>? stored;
  int reads = 0;
  int writes = 0;
  bool disabled = false;
  bool down = false;

  /// Answers this many reads, then fails.
  int? failAfterReads;

  /// Every request that could change something, the settings copy aside.
  final otherWrites = <String>[];

  BookOrbitApiService api() => BookOrbitApiService(
    baseUrl: 'https://bookorbit.test',
    token: 't',
    httpClient: MockClient((req) async {
      const json = {'content-type': 'application/json'};
      http.Response answer(Object body, int status) => http.Response(jsonEncode(body), status, headers: json);
      if (!req.url.path.endsWith('/absorb-settings-sync') && req.method != 'GET') otherWrites.add('${req.method} ${req.url.path}');
      if (!req.url.path.endsWith('/absorb-settings-sync')) return answer({'message': 'not found'}, 404);
      if (down) return answer({'message': 'down'}, 500);
      if (disabled) return answer({'errorCode': kForkBoSyncDisabledCode}, 403);
      if (req.method == 'PUT') {
        writes++;
        stored = Map<String, dynamic>.from((jsonDecode(req.body) as Map)['settings'] as Map);
        return answer({}, 200);
      }
      if (reads == failAfterReads) return answer({'message': 'down'}, 500);
      reads++;
      return stored == null
          ? answer({'message': 'none'}, 404)
          : answer({'settings': stored, 'updatedAt': '2026-12-01T00:00:00Z'}, 200);
    }),
  );
}

Map<String, dynamic> _copy({required double speed}) => {
  'version': 3,
  'syncedAt': 1000,
  'settings': <String, dynamic>{'defaultSpeed': speed},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Server server;
  var asked = 0;
  bool? answer;
  bool? winner;
  var backUpAsked = 0;
  bool? backUp = true;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(appName: 'Lectern', packageName: 'test', version: '1.0.0', buildNumber: '1', buildSignature: '');
    server = _Server();
    asked = 0;
    answer = null;
    winner = null;
    backUpAsked = 0;
    backUp = true;
    ForkBoSettingsSync.askBackUp = ({required wanted}) async {
      backUpAsked++;
      return await wanted() ? backUp : null;
    };
    ForkTheme.resetForTest();
    ForkBoSettingsSync.askTurnOn = ({device, savedAt}) async {
      asked++;
      return winner;
    };
    ForkBoSettingsSync.askRestore = ({device, savedAt, required wanted}) async {
      asked++;
      return await wanted() ? answer : null;
    };
  });

  tearDown(() async {
    SettingsSyncService().stop();
    ForkBoSettingsSync.attach(null);
    // Leave no account signed in for the next test.
    SharedPreferences.setMockInitialValues({});
    await UserAccountService().init();
  });

  var users = 0;
  Future<void> activate({ServerBackend backend = ServerBackend.bookorbit}) => UserAccountService().saveAccount(
    SavedAccount(serverUrl: 'https://bookorbit.test', username: 'reader${users++}', token: 't', backend: backend),
  );

  Future<void> attach() async {
    ForkBoSettingsSync.attach(server.api());
    await ForkBoSettingsSync.firstSync;
  }

  test('Expressive and opening details from Home are on until turned off', () async {
    await activate();
    expect(await PlayerSettings.getMaterialExpressive(), isTrue);
    expect(await PlayerSettings.getHomeCardsOpenDetails(), isTrue);
    await PlayerSettings.setMaterialExpressive(false);
    await PlayerSettings.setHomeCardsOpenDetails(false);
    expect(await PlayerSettings.getMaterialExpressive(), isFalse);
    expect(await PlayerSettings.getHomeCardsOpenDetails(), isFalse);
  });

  test('an Audiobookshelf account starts as upstream does', () async {
    await activate(backend: ServerBackend.audiobookshelf);
    expect(await PlayerSettings.getMaterialExpressive(), isFalse);
    expect(await PlayerSettings.getHomeCardsOpenDetails(), isFalse);
    await ForkTheme.load();
    expect(ForkTheme.absorbLook, isTrue);
    expect((await SettingsSyncService().buildPayload()).containsKey('fork'), isFalse);
  });

  test('an Audiobookshelf session wears upstream\'s look before its account is read', () async {
    SharedPreferences.setMockInitialValues({'server_url': 'https://abs.test', 'server_backend': 'abs'});
    await ForkTheme.load();
    expect(ForkTheme.absorbLook, isTrue);
    SharedPreferences.setMockInitialValues({});
    await ForkTheme.load();
    expect(ForkTheme.absorbLook, isFalse);
  });

  test('signing in to a second account wears its own theme, not the first one\'s', () async {
    await activate();
    await forkApplyAccountLook();
    ForkTheme.applyTemplate(boThemeTemplates[1]);
    ForkTheme.setFollowBookOrbit(true);
    await ForkTheme.pendingSaves;

    await activate();
    await forkApplyAccountLook();
    expect(ForkTheme.notifier.value.style?.name, 'BookOrbit');
    expect(ForkTheme.notifier.value.followBookOrbit, isFalse);
    expect(await ScopedPrefs.getBool('fork_settings_sync_new_here'), isTrue);

    // Its own first pick is kept whole.
    ForkTheme.applyTemplate(boThemeTemplates[2]);
    final picked = ForkTheme.notifier.value;
    await ForkTheme.pendingSaves;
    await ForkTheme.load();
    expect(ForkTheme.notifier.value, picked);
  });

  group('turning sync on by hand', () {
    Future<void> startedFresh() async {
      server.stored = _copy(speed: 1.7);
      answer = false;
      await activate();
      await ForkBoSettingsSync.noteSignIn();
      await attach();
      await PlayerSettings.setDefaultSpeed(1.3);
      asked = 0;
    }

    test('asks first, and the stored copy can win', () async {
      await startedFresh();
      winner = true;
      expect(await ForkBoSettingsSync.turnOn(), isTrue);
      expect(asked, 1);
      expect(await PlayerSettings.getDefaultSpeed(), 1.7);
      expect(server.writes, 0);
      // Synced now, so switching it off and on again asks nothing.
      expect(await ForkBoSettingsSync.turnOn(), isTrue);
      expect(asked, 1);
    });

    test('this device can win', () async {
      await startedFresh();
      winner = false;
      expect(await ForkBoSettingsSync.turnOn(), isTrue);
      expect(await PlayerSettings.getDefaultSpeed(), 1.3);
      expect((server.stored!['settings'] as Map)['defaultSpeed'], 1.3);
    });

    test('cancel, or a server that does not answer, changes nothing', () async {
      await startedFresh();
      expect(await ForkBoSettingsSync.turnOn(), isFalse);
      server.down = true;
      winner = false;
      expect(await ForkBoSettingsSync.turnOn(), isFalse);
      expect(await SettingsSyncService().getEnabled(), isFalse);
      expect(server.writes, 0);
      expect(await PlayerSettings.getDefaultSpeed(), 1.3);
    });
  });

  group('sync on by default', () {
    test('a restore that fails leaves sync off and asks again', () async {
      server
        ..stored = _copy(speed: 1.7)
        ..failAfterReads = 1;
      answer = true;
      await activate();
      await ForkBoSettingsSync.noteSignIn();
      await attach();
      expect(asked, 1);
      expect(await SettingsSyncService().getEnabled(), isFalse);
      expect(await PlayerSettings.getDefaultSpeed(), 1.0);
      expect(server.writes, 0);
      server.failAfterReads = null;
      ForkBoSettingsSync.attach(null);
      await attach();
      expect(asked, 2);
      expect(await PlayerSettings.getDefaultSpeed(), 1.7);
    });

    test('a restore brings Lectern\'s own settings, theme and mode', () async {
      final theme = boThemeTemplates[2].applyTo(BoThemePrefs.defaults);
      server.stored = _copy(speed: 1.7)
        ..['fork'] = {
          'global': {'fork_haptics_level': 'strong', 'fork_bt_auto_offset': true},
          'scoped': {
            'fork_corner_style': 'absorb',
            'fork_tts_engine': 'device',
            'forkThemeAbsorbLook': false,
            'forkThemeFollowBookOrbit': false,
            'forkThemePrefs': jsonEncode(theme.toJson()),
          },
        };
      (server.stored!['settings'] as Map)['themeMode'] = 'light';
      answer = true;
      await activate();
      await ForkBoSettingsSync.noteSignIn();
      await attach();
      expect(ForkTheme.prefs, theme.copyWith(theme: 'light'));
      expect(await ScopedPrefs.getString('fork_corner_style'), 'absorb');
      expect((await SharedPreferences.getInstance()).getString('fork_haptics_level'), 'strong');
      final sent = (await SettingsSyncService().buildPayload())['fork'] as Map;
      expect((sent['scoped'] as Map)['fork_corner_style'], 'absorb');
      // The speech engine and Bluetooth matching stay with each phone.
      await ScopedPrefs.setString('fork_tts_engine', 'server');
      final again = (await SettingsSyncService().buildPayload())['fork'] as Map;
      expect((again['scoped'] as Map).containsKey('fork_tts_engine'), isFalse);
      expect((again['global'] as Map).containsKey('fork_bt_auto_offset'), isFalse);
    });

    test('restoring takes the stored copy, turns sync on and writes nothing to BookOrbit', () async {
      server.stored = _copy(speed: 1.7);
      answer = true;
      await activate();
      await ForkBoSettingsSync.noteSignIn();
      await attach();
      expect(asked, 1);
      expect(await SettingsSyncService().getEnabled(), isTrue);
      expect(await PlayerSettings.getDefaultSpeed(), 1.7);
      expect(server.writes, 0);
      expect(server.otherWrites, isEmpty);
    });

    test('starting fresh keeps the defaults, leaves the copy alone and is not asked again', () async {
      final copy = _copy(speed: 1.7);
      server.stored = copy;
      answer = false;
      await activate();
      await ForkBoSettingsSync.noteSignIn();
      await attach();
      expect(await SettingsSyncService().getEnabled(), isFalse);
      expect(await PlayerSettings.getDefaultSpeed(), 1.0);
      ForkBoSettingsSync.attach(null);
      await attach();
      expect(asked, 1);
      expect(server.stored, copy);
      expect(server.writes, 0);
      expect(server.otherWrites, isEmpty);
    });

    test('a question left unanswered comes back on the next start', () async {
      server.stored = _copy(speed: 1.7);
      await activate();
      await ForkBoSettingsSync.noteSignIn();
      await attach();
      expect(await SettingsSyncService().getEnabled(), isFalse);
      expect(await PlayerSettings.getDefaultSpeed(), 1.0);
      ForkBoSettingsSync.attach(null);
      answer = true;
      await attach();
      expect(asked, 2);
      expect(await PlayerSettings.getDefaultSpeed(), 1.7);
    });

    test('a copy carrying reading progress or logins restores neither', () async {
      server.stored = _copy(speed: 1.7)
        ..addAll({
          'pendingSyncs': ['{"itemId":"1","currentTime":5}'],
          'pendingEbookProgress': '{"1":0.5}',
          'offlineListening': {'1': 60},
          'accounts': [
            {'serverUrl': 'https://elsewhere.test', 'username': 'x', 'token': 'y'},
          ],
        });
      answer = true;
      await activate();
      await ForkBoSettingsSync.noteSignIn();
      await attach();
      final keys = (await SharedPreferences.getInstance()).getKeys();
      for (final part in ['pending_syncs', 'pending_ebook_progress', 'offline_listening_']) {
        expect(keys.where((k) => k.contains(part)), isEmpty, reason: part);
      }
      expect(UserAccountService().accounts.map((a) => a.serverUrl), isNot(contains('https://elsewhere.test')));
    });

    Map<String, dynamic> note(String id, {String type = 'highlight', String? sid}) =>
        {'id': id, 'type': type, 'cfi': 'epubcfi(/6/$id)', 'text': 't', 'color': 'yellow', 'sid': ?sid, 'ts': 1};

    test('a highlight another device never sent is kept back here but not lost', () async {
      server.stored = _copy(speed: 1.7)
        ..['ebookAnnotations'] = {
          'mixed': jsonEncode([note('1'), note('2', sid: '9'), note('3', type: 'bookmark')]),
          'unsent': jsonEncode([note('1')]),
        };
      answer = true;
      await activate();
      await ForkBoSettingsSync.noteSignIn();
      await attach();
      final notes = EbookAnnotationService();
      expect((await notes.getAnnotations('mixed')).map((a) => a.id), unorderedEquals(['2', '3']));
      expect(await notes.getAnnotations('unsent'), isEmpty);

      // The next upload still carries both, for the device that made them.
      expect((await SettingsSyncService().push()).ok, isTrue);
      final sent = server.stored!['ebookAnnotations'] as Map;
      List<Object?> ids(String item) => [for (final a in jsonDecode(sent[item] as String) as List) (a as Map)['id']];
      expect(ids('mixed'), unorderedEquals(['1', '2', '3']));
      expect(ids('unsent'), ['1']);

      // A later sync holds them back as well.
      server.stored!['syncedAt'] = DateTime.now().millisecondsSinceEpoch + 60000;
      await SettingsSyncService().pull();
      expect(await notes.getAnnotations('unsent'), isEmpty);
    });

    test('an unsent highlight made on this device survives a download', () async {
      await activate();
      await attach();
      await ScopedPrefs.setString('ebook_annotations_book', jsonEncode([note('1')]));
      await SettingsSyncService().push();
      server.stored!['syncedAt'] = DateTime.now().millisecondsSinceEpoch + 60000;
      await SettingsSyncService().pull(force: true);
      expect(await EbookAnnotationService().getAnnotations('book'), hasLength(1));
    });

    test('a new sign-in with nothing stored asks, then backs up', () async {
      await activate();
      await ForkBoSettingsSync.noteSignIn();
      await attach();
      expect(backUpAsked, 1);
      expect(await SettingsSyncService().getEnabled(), isTrue);
      expect(server.writes, 1);
    });

    test('not now leaves sync off, sends nothing and is not asked again', () async {
      backUp = false;
      await activate();
      await ForkBoSettingsSync.noteSignIn();
      await attach();
      expect(await SettingsSyncService().getEnabled(), isFalse);
      expect(server.writes, 0);
      ForkBoSettingsSync.attach(null);
      await attach();
      expect(backUpAsked, 1);
      expect(server.writes, 0);
    });

    test('an unanswered backup question comes back on the next start', () async {
      backUp = null;
      await activate();
      await ForkBoSettingsSync.noteSignIn();
      await attach();
      expect(await SettingsSyncService().getEnabled(), isFalse);
      backUp = true;
      ForkBoSettingsSync.attach(null);
      await attach();
      expect(backUpAsked, 2);
      expect(await SettingsSyncService().getEnabled(), isTrue);
    });

    test('a device in use sends its settings when nothing is stored', () async {
      await activate();
      await PlayerSettings.setDefaultSpeed(1.3);
      await attach();
      expect(backUpAsked, 0);
      expect(await SettingsSyncService().getEnabled(), isTrue);
      expect((server.stored!['settings'] as Map)['defaultSpeed'], 1.3);
    });

    test('a device in use stays off when a copy is stored, even after signing in again', () async {
      server.stored = _copy(speed: 1.7);
      await activate();
      await PlayerSettings.setDefaultSpeed(1.3);
      await ForkBoSettingsSync.noteSignIn();
      await attach();
      expect(await SettingsSyncService().getEnabled(), isFalse);
      expect(await PlayerSettings.getDefaultSpeed(), 1.3);
      expect(asked, 0);
      expect(server.writes, 0);
    });

    test('a switch turned off stays off', () async {
      await activate();
      await ScopedPrefs.setBool('settingsSyncEnabled', false);
      await attach();
      expect(await SettingsSyncService().getEnabled(), isFalse);
      expect(server.reads + server.writes, 0);
    });

    test('a server that is down or has sync off leaves it off', () async {
      for (final setUp in [() => server.down = true, () => server.disabled = true]) {
        server = _Server();
        setUp();
        await activate();
        await ForkBoSettingsSync.noteSignIn();
        await attach();
        expect(await SettingsSyncService().getEnabled(), isFalse);
        expect(server.writes, 0);
        ForkBoSettingsSync.attach(null);
      }
    });

    test('an Audiobookshelf account stays off', () async {
      await activate(backend: ServerBackend.audiobookshelf);
      await ForkBoSettingsSync.noteSignIn();
      ForkBoSettingsSync.attach(ApiService(baseUrl: 'https://abs.test', token: 't'));
      expect(await SettingsSyncService().getEnabled(), isFalse);
    });
  });

  testWidgets('the question waits for Home and stops when it no longer applies', (tester) async {
    await tester.pumpWidget(MaterialApp(navigatorKey: rootNavigatorKey, home: const Text('home')));
    final navigator = rootNavigatorKey.currentState!;
    navigator.push(MaterialPageRoute<void>(builder: (_) => const Text('welcome')));
    await tester.pumpAndSettle();
    bool? result;
    forkAskRestoreSettings(wanted: () async => true).then((v) => result = v);
    await tester.pump(const Duration(seconds: 10));
    expect(find.text(kForkRestoreSettingsTitle), findsNothing);
    navigator.pop();
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    await tester.pumpAndSettle();
    await tester.tap(find.text(kForkRestoreSettingsYes));
    await tester.pumpAndSettle();
    expect(result, isTrue);

    var done = false;
    forkAskRestoreSettings(wanted: () async => false).then((v) => done = v == null);
    await tester.pump(const Duration(seconds: 1));
    expect(done, isTrue);
    expect(find.text(kForkRestoreSettingsTitle), findsNothing);
  });

  testWidgets('switching sync on offers both sides and a way out', (tester) async {
    await tester.pumpWidget(MaterialApp(navigatorKey: rootNavigatorKey, home: const Text('home')));
    for (final (label, want) in [(kForkTurnOnSyncStored, true), (kForkTurnOnSyncMine, false), ('Cancel', null)]) {
      Object? result = 'waiting';
      forkAskTurnOnSync(device: 'Google Pixel 9').then((v) => result = v);
      await tester.pumpAndSettle();
      expect(find.text('Google Pixel 9'), findsOneWidget);
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(result, want);
    }
  });

  testWidgets('the question names the copy, and back does not answer it', (tester) async {
    bool? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => result = await showDialog<bool>(
            context: context,
            barrierDismissible: false,
            builder: (_) => ForkRestoreSettingsDialog(device: 'Google Pixel 9', savedAt: DateTime(2026, 12, 9)),
          ),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Google Pixel 9'), findsOneWidget);
    expect(find.text('Saved 9 Dec 2026'), findsOneWidget);
    expect(find.textContaining('Reading progress is not affected'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(kForkRestoreSettingsTitle), findsOneWidget);
    await tester.tap(find.text(kForkRestoreSettingsNo));
    await tester.pumpAndSettle();
    expect(result, isFalse);
  });

  test('the saved date reads as today, yesterday or a date', () {
    final now = DateTime(2026, 12, 13, 9);
    expect(forkSavedLabel(null, now: now), isNull);
    expect(forkSavedLabel(DateTime(2026, 12, 13, 1), now: now), 'Saved today');
    expect(forkSavedLabel(DateTime(2026, 12, 12, 23), now: now), 'Saved yesterday');
    expect(forkSavedLabel(DateTime(2026, 12, 9), now: now), 'Saved 9 Dec 2026');
  });

  testWidgets('the backup question says where to change it, and back does not answer it', (tester) async {
    bool? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => result = await showDialog<bool>(
            context: context,
            barrierDismissible: false,
            builder: (_) => const ForkBackUpSettingsDialog(),
          ),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Settings > Backup and sync'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(kForkBackUpSettingsTitle), findsOneWidget);
    await tester.tap(find.text(kForkBackUpSettingsNo));
    await tester.pumpAndSettle();
    expect(result, isFalse);
  });
}
