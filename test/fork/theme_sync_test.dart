import 'dart:convert';

import 'package:absorb/main.dart' show applyThemeMode;
import 'package:absorb/services/api_service.dart';
import 'package:absorb/services/fork/theme/bo_theme.dart';
import 'package:absorb/services/fork/theme/theme_store.dart';
import 'package:absorb/services/user_account_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A BookOrbit server holding one account's theme, as `/auth/me` and
/// `/user-preferences/theme` serve it.
class _Server {
  bool accountSync = true;
  bool failWrites = false;
  Duration readDelay = Duration.zero;
  Map<String, Object>? theme;
  final List<Map<String, dynamic>> writes = [];

  http.Client get client => MockClient((req) async {
    const json = {'content-type': 'application/json'};
    if (req.url.path.endsWith('/auth/me')) {
      return http.Response(
        jsonEncode({
          'settings': {'syncThemePreferences': accountSync},
        }),
        200,
        headers: json,
      );
    }
    if (req.url.path.endsWith('/user-preferences/theme')) {
      if (req.method == 'PUT') {
        if (failWrites) return http.Response('{"message":"down"}', 500, headers: json);
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        writes.add(Map<String, dynamic>.from(body['settings'] as Map));
        theme = Map<String, Object>.from(body['settings'] as Map);
        return http.Response('{}', 200, headers: json);
      }
      await Future<void>.delayed(readDelay);
      return http.Response(jsonEncode({'settings': theme}), 200, headers: json);
    }
    return http.Response('{"message":"not found"}', 404, headers: json);
  });

  BookOrbitApiService api() => BookOrbitApiService(baseUrl: 'https://bookorbit.test', token: 't', httpClient: client);
}

/// Long enough for the send delay (shortened below) and the requests behind it.
Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 150));

Future<void> idle() => Future<void>.delayed(const Duration(milliseconds: 50));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Server server;

  setUp(() async {
    // An account that follows its BookOrbit theme, under the Absorb look.
    SharedPreferences.setMockInitialValues({'forkThemeAbsorbLook': true});
    forkPerfTestReset();
    ForkTheme.resetForTest();
    ForkThemeSync.sendDelay = const Duration(milliseconds: 20);
    await ForkTheme.load();
    server = _Server()..theme = BoThemePrefs.defaults.copyWith(accent: 'orange', style: 'bookorbit').toJson();
  });

  test('a new service for the same account keeps a queued change', () async {
    ForkThemeSync.attach(server.api());
    await idle();
    expect(ForkTheme.prefs.accent, 'orange');
    ForkTheme.update((p) => p.copyWith(accent: 'lime'));
    // The auth provider hands over a new object, as on a token refresh.
    ForkThemeSync.attach(server.api());
    await settle();
    expect(server.writes, hasLength(1));
    expect(server.theme!['accent'], 'lime');
    expect(ForkTheme.prefs.accent, 'lime');
  });

  test(
    'without extra settings the PUT body is the merged preferences JSON',
    () {
      final merged = BoThemePrefs.defaults.copyWith(accent: 'lime');
      expect(
        boThemePutSettings(BoThemePrefs.defaults.toJson(), merged),
        merged.toJson(),
      );
    },
  );

  test("a send keeps what BookOrbit changed since Absorb read it", () async {
    ForkThemeSync.attach(server.api());
    await idle();
    // Changed in BookOrbit on the web after Absorb's read.
    server.theme = {
      ...server.theme!,
      'background': 'mesh',
      'glowReach': 120,
      'glowTexture': 'x',
    };
    ForkTheme.update((p) => p.copyWith(accent: 'lime'));
    await settle();
    expect(server.theme!['accent'], 'lime');
    expect(server.theme!['background'], 'mesh');
    expect(server.theme!['glowReach'], 120);
    expect(server.writes.single['glowTexture'], 'x');
    expect(ForkTheme.prefs.background, 'mesh');
  });

  test('a change that could not be sent goes out on the next read, not lost', () async {
    ForkThemeSync.attach(server.api());
    await idle();
    server.failWrites = true;
    ForkTheme.update((p) => p.copyWith(accent: 'lime'));
    await settle();
    expect(ForkTheme.status.value, ForkThemeSyncStatus.failed);
    expect(server.theme!['accent'], 'orange');
    // Back online; resuming the app reads the account again.
    server.failWrites = false;
    await ForkThemeSync.pull();
    expect(server.theme!['accent'], 'lime');
    expect(ForkTheme.prefs.accent, 'lime');
  });

  test('the unsent change survives a restart', () async {
    ForkThemeSync.attach(server.api());
    await idle();
    server.failWrites = true;
    ForkTheme.update((p) => p.copyWith(accent: 'lime'));
    await settle();
    // The app restarts: the store is read back, then the account attached.
    ForkThemeSync.attach(null);
    await ForkTheme.load();
    server.failWrites = false;
    ForkThemeSync.attach(server.api());
    await idle();
    expect(server.theme!['accent'], 'lime');
  });

  test('nothing is written while BookOrbit keeps the theme on the device', () async {
    server.accountSync = false;
    ForkThemeSync.attach(server.api());
    await idle();
    expect(ForkTheme.status.value, ForkThemeSyncStatus.accountDeviceOnly);
    ForkTheme.update((p) => p.copyWith(accent: 'lime'));
    await settle();
    expect(server.writes, isEmpty);
  });

  test('turning BookOrbit sync off is seen before the next write', () async {
    ForkThemeSync.attach(server.api());
    await idle();
    server.accountSync = false;
    ForkTheme.update((p) => p.copyWith(accent: 'lime'));
    await settle();
    expect(server.writes, isEmpty);
    expect(ForkTheme.status.value, ForkThemeSyncStatus.accountDeviceOnly);
  });

  test('a switch to another account drops the send queued for the last one', () async {
    ForkThemeSync.attach(server.api());
    await idle();
    ForkTheme.update((p) => p.copyWith(accent: 'lime'));
    // ForkSettings.load runs this for the next account before attach.
    await ForkTheme.load();
    await settle();
    expect(server.writes, isEmpty);
  });

  test("a switch while the last account's read is out still reads the new account", () async {
    Future<void> signInAs(String scope) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('active_account_scope', scope);
      await UserAccountService().init();
    }

    addTearDown(() => signInAs(''));
    await signInAs('a@one');
    server.readDelay = const Duration(milliseconds: 60);
    ForkThemeSync.attach(server.api());
    await idle();
    final other = _Server()..theme = BoThemePrefs.defaults.copyWith(accent: 'teal', style: 'bookorbit').toJson();
    await signInAs('b@one');
    ForkThemeSync.attach(other.api());
    await settle();
    expect(ForkTheme.prefs.accent, 'teal');
    expect(ForkTheme.status.value, ForkThemeSyncStatus.synced);
  });

  test('a new install neither takes nor sends a theme until sync is turned on', () async {
    SharedPreferences.setMockInitialValues({});
    await ForkTheme.load();
    ForkThemeSync.attach(server.api());
    await idle();
    expect(ForkTheme.notifier.value.style?.name, 'BookOrbit');
    ForkTheme.applyTemplate(boThemeTemplates[1]);
    await settle();
    expect(server.writes, isEmpty);
    ForkTheme.setFollowBookOrbit(true);
    await settle();
    expect(ForkTheme.prefs.accent, 'orange');
    expect(server.writes, isEmpty);
  });

  test('an empty account is left empty under the Absorb theme, and seeded on a pick', () async {
    server.theme = null;
    ForkThemeSync.attach(server.api());
    await idle();
    expect(ForkTheme.absorbLook, isTrue);
    expect(server.writes, isEmpty);
    ForkTheme.applyTemplate(boThemeTemplates[1]);
    await settle();
    expect(server.theme!.keys.toSet(), BoThemePrefs.defaults.toJson().keys.toSet());
    expect(server.theme!['accent'], boThemeTemplates[1].applyTo(BoThemePrefs.defaults).accent);
  });

  test('a mode picked in Appearance is sent', () async {
    ForkThemeSync.attach(server.api());
    await idle();
    // Appearance's picker applies the mode first, then hands it over.
    applyThemeMode('light');
    ForkTheme.userPickedMode('light');
    await settle();
    expect(server.theme!['theme'], 'light');
    await ForkThemeSync.pull();
    expect(ForkTheme.prefs.theme, 'light');
  });

  test('a change made while a slow read is out is sent once it is back', () async {
    server.readDelay = const Duration(milliseconds: 120);
    ForkThemeSync.attach(server.api());
    await idle();
    // The send comes due while the read is still out, and gives way to it.
    ForkTheme.setAccent('lime');
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(server.theme!['accent'], 'lime');
  });

  test('a theme from BookOrbit plays no reveal', () async {
    ForkThemeSync.attach(server.api());
    await idle();
    ForkTheme.setBackground('topo');
    await settle();
    var reveals = 0;
    ForkTheme.beforeChange = () => reveals++;
    server.theme = {...server.theme!, 'background': 'dots', 'accent': 'lime'};
    await ForkThemeSync.syncNow();
    expect(ForkTheme.notifier.value.background, 'dots');
    expect(ForkTheme.prefs.accent, 'lime');
    expect(reveals, 0);
  });

  test('Absorb-only parts never reach the server', () async {
    ForkThemeSync.attach(server.api());
    await idle();
    ForkTheme.setBackground('topo');
    ForkTheme.setFromCover(true);
    await settle();
    expect(server.theme!['background'], 'vinyl');
    expect(server.theme!.keys.toSet(), BoThemePrefs.defaults.toJson().keys.toSet());
    expect(ForkTheme.notifier.value.background, 'topo');
  });
}
