import 'dart:convert';

import 'package:absorb/l10n/app_localizations.dart';
import 'package:absorb/services/api_service.dart';
import 'package:absorb/services/backup_service.dart';
import 'package:absorb/services/fork/settings_sync_bookorbit.dart';
import 'package:absorb/services/player_settings.dart';
import 'package:absorb/services/scoped_prefs.dart';
import 'package:absorb/services/server_backend.dart';
import 'package:absorb/services/settings_sync_service.dart';
import 'package:absorb/services/user_account_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _url = 'https://copies.test';

class _Server {
  var ids = [9, 4];
  var deleteStatus = 204;
  var lists = 0;
  var disabled = false;
  final deleted = <String>[];

  http.Client get client => MockClient((req) async {
    const headers = {'content-type': 'application/json'};
    if (disabled) {
      return http.Response(
        '{"errorCode":"ABSORB_SETTINGS_SYNC_DISABLED"}',
        403,
        headers: headers,
      );
    }
    if (req.method == 'DELETE') {
      deleted.add(req.url.path);
      if (deleteStatus != 204) {
        return http.Response('{}', deleteStatus, headers: headers);
      }
      ids = [...ids.where((id) => !req.url.path.endsWith('/$id'))];
      return http.Response('', 204);
    }
    lists++;
    return http.Response(
      jsonEncode({
        'versions': [
          for (final id in ids)
            {
              'id': id,
              'createdAt': '2026-12-0${id}T10:00:00Z',
              'deviceName': 'Phone $id',
              'devicePlatform': 'android',
              'bytes': 2048,
            },
        ],
      }),
      200,
      headers: headers,
    );
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Server server;

  Future<void> signIn(String username) async {
    await UserAccountService().saveAccount(
      SavedAccount(
        serverUrl: _url,
        username: username,
        token: 't',
        backend: ServerBackend.bookorbit,
      ),
    );
    ForkBoSettingsSync.attach(
      BookOrbitApiService(baseUrl: _url, token: 't', httpClient: server.client),
    );
  }

  Future<void> openSheet(WidgetTester tester) async {
    // A settled switch keeps the first sync of a new account out of the way.
    SharedPreferences.setMockInitialValues({
      for (final user in ['sam', 'kim'])
        'copies.test_$user:settingsSyncEnabled': false,
    });
    server = _Server();
    await tester.runAsync(() => signIn('sam'));
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ForkSettingsCopiesTile(onSyncChanged: () async {}),
        ),
      ),
    );
    await tester.tap(find.byType(ListTile));
    await tester.pumpAndSettle();
  }

  Future<void> delete(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.delete_outline_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await tester.pumpAndSettle();
  }

  tearDown(() async {
    ForkBoSettingsSync.attach(null);
    // Leave no account signed in for the next test.
    SharedPreferences.setMockInitialValues({});
    await UserAccountService().init();
  });

  test('a copy exported on the web restores as a backup file', () async {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Lectern',
      packageName: 'test',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    final account = SavedAccount(
      serverUrl: _url,
      username: 'sam',
      token: 't',
      backend: ServerBackend.bookorbit,
    );
    await UserAccountService().saveAccount(account);
    await PlayerSettings.setDefaultSpeed(1.7);
    await ScopedPrefs.setString('fork_corner_style', 'absorb');
    final exported = jsonEncode({
      ...await SettingsSyncService().buildPayload(),
      'syncedAt': 1000,
      'device': {'name': 'Phone', 'platform': 'android'},
      'createdAt': '2026-12-10T18:51:00',
    });

    SharedPreferences.setMockInitialValues({});
    await UserAccountService().saveAccount(account);
    await BackupService.importSettings(
      jsonDecode(exported) as Map<String, dynamic>,
    );

    expect(await PlayerSettings.getDefaultSpeed(), 1.7);
    expect(await ScopedPrefs.getString('fork_corner_style'), 'absorb');
  });

  testWidgets('deletes an older copy, and only offers it there', (
    tester,
  ) async {
    await openSheet(tester);
    expect(find.textContaining('Phone 9'), findsOneWidget);
    expect(find.byIcon(Icons.delete_outline_rounded), findsOneWidget);

    await delete(tester);

    expect(server.deleted, ['/api/v1/absorb-settings-sync/versions/4']);
    expect(find.textContaining('Phone 4'), findsNothing);
    expect(find.textContaining('Phone 9'), findsOneWidget);
  });

  testWidgets('keeps the copy and says so when the server refuses', (
    tester,
  ) async {
    await openSheet(tester);
    server.deleteStatus = 500;
    await delete(tester);

    expect(find.text('Could not delete this settings copy'), findsOneWidget);
    expect(find.textContaining('Phone 4'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
  });

  testWidgets('says so once an admin has turned sync off', (tester) async {
    await openSheet(tester);
    server.disabled = true;
    await delete(tester);

    expect(find.text('Sync is off on your server'), findsOneWidget);
    expect(find.textContaining('Phone 4'), findsNothing);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
  });

  testWidgets('never deletes after the account changed', (tester) async {
    await openSheet(tester);
    await tester.runAsync(() => signIn('kim'));
    await delete(tester);

    expect(server.deleted, isEmpty);
    expect(
      server.lists,
      1,
      reason: "the other account's copies must not fill this sheet",
    );
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
  });
}
