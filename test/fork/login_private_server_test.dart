import 'dart:async';
import 'dart:convert';

import 'package:absorb/l10n/app_localizations.dart';
import 'package:absorb/providers/auth_provider.dart';
import 'package:absorb/screens/login_screen.dart';
import 'package:absorb/services/fork/home_server.dart';
import 'package:absorb/services/server_backend.dart';
import 'package:absorb/services/user_account_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Every request fails in a widget test (the test HttpClient answers 400), so
// these also cover the server being unreachable.
Future<void> _open(
  WidgetTester tester, {
  String? prefillServerUrl,
  SavedAccount? prefillAccount,
  List<SavedAccount> saved = const [],
}) async {
  SharedPreferences.setMockInitialValues({
    'saved_accounts': jsonEncode([for (final a in saved) a.toJson()]),
  });
  await UserAccountService().init();
  tester.view.physicalSize = const Size(1170, 4800);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider(
      create: (_) => AuthProvider(),
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: LoginScreen(
          prefillServerUrl: prefillServerUrl,
          prefillAccount: prefillAccount,
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(seconds: 2));
  await tester.pump(const Duration(seconds: 1));
}

/// Takes the screen down so its timers stop before the test ends.
Future<void> _close(WidgetTester tester) =>
    tester.pumpWidget(const SizedBox.shrink());

void main() {
  setUp(() => ForkHomeServer.debugUrl = 'https://books.example.com');
  tearDown(() => ForkHomeServer.debugUrl = null);

  final address = find.textContaining('books.example', findRichText: true);

  testWidgets('opens on the private server and never names it', (t) async {
    await _open(t);
    expect(find.text('Private server'), findsOneWidget);
    expect(find.text('Server address'), findsNothing);
    expect(find.text('Advanced'), findsNothing);
    expect(find.text('Username'), findsOneWidget);
    expect(find.text('Sign in to Audiobookshelf instead'), findsNothing);
    expect(find.text("Can't reach the server"), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(address, findsNothing);
    await _close(t);
  });

  testWidgets('signing in while unreachable shows one error', (t) async {
    await _open(t);
    await t.enterText(find.byType(TextFormField).first, 'reader');
    await t.tap(find.text('Sign In'));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(find.text("Can't reach the server"), findsOneWidget);
    expect(find.text('Could not reach server'), findsNothing);
    await _close(t);
  });

  testWidgets('another server starts from an empty address, and back', (
    t,
  ) async {
    await _open(t);
    await t.tap(find.text('Use another server'));
    await t.pump();
    expect(find.text('Server address'), findsOneWidget);
    expect(find.text('Connect to BookOrbit server'), findsOneWidget);
    expect(find.text('Sign in to Audiobookshelf instead'), findsOneWidget);
    expect(address, findsNothing);

    await t.tap(find.text('Sign in to Audiobookshelf instead'));
    await t.pump();
    await t.tap(find.text('Back to private server'));
    await t.pump();
    expect(find.text('Private server'), findsOneWidget);
    expect(find.text('Server address'), findsNothing);
    await _close(t);
  });

  testWidgets('a request for another server opens the full form', (t) async {
    await _open(t, prefillServerUrl: 'https://other.example.com');
    expect(find.text('Private server'), findsNothing);
    expect(find.text('other.example.com'), findsOneWidget);
    await _close(t);
  });

  testWidgets('a build without one asks for an address', (t) async {
    ForkHomeServer.debugUrl = null;
    await _open(t);
    expect(find.text('Server address'), findsOneWidget);
    expect(find.text('Private server'), findsNothing);
    expect(find.byKey(const Key('fork-private-server-link')), findsNothing);
    expect(find.text('Sign in to Audiobookshelf instead'), findsOneWidget);
    await _close(t);
  });

  SavedAccount account(
    String server, {
    ServerBackend backend = ServerBackend.bookorbit,
    Map<String, String> headers = const {},
  }) => SavedAccount(
    serverUrl: server,
    username: 'reader',
    token: '',
    backend: backend,
    customHeaders: headers,
  );

  testWidgets('an expired account on another server drops the private card', (
    t,
  ) async {
    await _open(t, saved: [account('https://other.example.com')]);
    expect(find.text('Private server'), findsOneWidget);
    await t.tap(find.text('reader'));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Private server'), findsNothing);
    expect(find.text('other.example.com'), findsWidgets);
    await _close(t);
  });

  testWidgets('signing in again keeps the private card only for its server', (
    t,
  ) async {
    await _open(t, prefillAccount: account('https://books.example.com'));
    expect(find.text('Private server'), findsOneWidget);
    expect(find.text('reader'), findsOneWidget);
    await _close(t);

    for (final other in [
      account('https://other.example.com'),
      account('http://books.example.com'),
      account(
        'https://books.example.com',
        backend: ServerBackend.audiobookshelf,
      ),
    ]) {
      await _open(t, prefillAccount: other);
      expect(find.text('Private server'), findsNothing);
      expect(find.text('Server address'), findsOneWidget);
      await _close(t);
    }
  });

  testWidgets('headers and credentials stay with their own server', (t) async {
    await _open(
      t,
      prefillAccount: account(
        'https://books.example.com',
        headers: {'X-Proxy': 'abc'},
      ),
    );
    await t.enterText(find.byType(TextFormField).last, 'secret');
    await t.tap(find.text('Use another server'));
    await t.pump();
    expect(find.text('reader'), findsNothing);
    expect(find.text('secret'), findsNothing);
    await t.tap(find.text('Advanced'));
    await t.pump();
    expect(find.text('X-Proxy'), findsNothing);

    await t.tap(find.text('Back to private server'));
    await t.pump();
    expect(find.text('reader'), findsOneWidget);
    expect(find.text('secret'), findsNothing);
    await _close(t);
  });

  testWidgets('the private server gets its headers back after a detour', (
    t,
  ) async {
    final seen = <String?>[];
    await http.runWithClient(
      () async {
        await _open(
          t,
          prefillAccount: account(
            'https://books.example.com',
            headers: {'X-Proxy': 'abc'},
          ),
        );
        await t.tap(find.text('Use another server'));
        await t.pump();
        await t.tap(find.text('Back to private server'));
        seen.clear();
        await t.pump(const Duration(seconds: 2));
        await _close(t);
      },
      () => MockClient((r) async {
        if (r.url.path.endsWith('login-options'))
          seen.add(r.headers['X-Proxy']);
        return http.Response('{"passwordLoginEnabled":true}', 200);
      }),
    );
    expect(seen, isNotEmpty);
    expect(seen, everyElement('abc'));
  });

  testWidgets('a sign-in left waiting never takes its password along', (
    t,
  ) async {
    final posts = <String>[];
    final slow = Completer<void>();
    await http.runWithClient(
      () async {
        await _open(t);
        await t.tap(find.text('Use another server'));
        await t.pump();
        final fields = find.byType(TextFormField);
        await t.enterText(fields.at(0), 'slow.example.com');
        await t.enterText(fields.at(1), 'other-user');
        await t.enterText(fields.at(2), 'other-secret');
        await t.tap(find.text('Sign In'));
        await t.pump();
        await t.tap(find.text('Back to private server'));
        await t.pump(const Duration(seconds: 2));
        slow.complete();
        await t.pump(const Duration(seconds: 1));
        await t.pump(const Duration(seconds: 1));
        await _close(t);
      },
      () => MockClient((r) async {
        if (r.method == 'POST') posts.add('${r.url.host} ${r.body}');
        if (r.url.host == 'slow.example.com') {
          await slow.future;
          throw http.ClientException('gone', r.url);
        }
        return http.Response('{"passwordLoginEnabled":true}', 200);
      }),
    );
    expect(posts.where((p) => p.contains('other-')), isEmpty);
  });

  testWidgets('a server lost during sign-in is not named', (t) async {
    var up = true;
    await http.runWithClient(
      () async {
        await _open(t);
        expect(find.text("Can't reach the server"), findsNothing);
        up = false;
        await t.enterText(find.byType(TextFormField).first, 'reader');
        await t.tap(find.text('Sign In'));
        await t.pump(const Duration(seconds: 1));
        await t.pump(const Duration(seconds: 1));
        expect(find.textContaining('[private-server]'), findsOneWidget);
        expect(address, findsNothing);
        await _close(t);
      },
      () => MockClient((r) async {
        if (!up) throw http.ClientException('Failed host lookup', r.url);
        return http.Response('{"passwordLoginEnabled":true}', 200);
      }),
    );
  });
}
