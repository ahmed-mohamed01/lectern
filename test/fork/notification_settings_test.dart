import 'dart:convert';

import 'package:absorb/providers/auth_provider.dart';
import 'package:absorb/services/api_service.dart';
import 'package:absorb/services/fork/phone_notifications.dart';
import 'package:absorb/services/player_settings.dart';
import 'package:absorb/widgets/fork/notification_settings_screen.dart';
import 'package:absorb/widgets/settings_tiles.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Auth extends AuthProvider {
  _Auth(this.api);
  final ApiService api;
  @override
  ApiService? get apiService => api;
}

void main() {
  late Map<String, dynamic> saved;
  late bool down;

  Future<void> pump(
    WidgetTester tester,
    int minutes, {
    Map<String, dynamic> levels = const {},
    Map<String, Object> stored = const {},
  }) async {
    saved = levels;
    down = false;
    SharedPreferences.setMockInitialValues({
      'server_backend': 'bookorbit',
      'episodeNotifIntervalMinutes': minutes,
      ...stored,
    });
    tester.view.physicalSize = const Size(1080, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Outside the fake clock, for the media proxy it starts.
    final api = (await tester.runAsync(
      () async => BookOrbitApiService(
        baseUrl: 'https://bookorbit.test',
        token: 't',
        httpClient: MockClient((req) async {
          if (down) return http.Response('', 503);
          if (req.url.path.endsWith('/users/me/settings')) {
            saved =
                ((jsonDecode(req.body) as Map)['settings']
                    as Map)['notificationPreferences'];
          }
          return http.Response(
            jsonEncode({
              'permissions': ['notification_access'],
              'settings': {'notificationPreferences': saved},
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      ),
    ))!;
    await tester.pumpWidget(
      ChangeNotifierProvider<AuthProvider>(
        create: (_) => _Auth(api),
        child: const MaterialApp(home: ForkNotificationSettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  SettingsSwitchTile row(WidgetTester tester, ForkNotifChannel type) =>
      tester.widget(find.widgetWithText(SettingsSwitchTile, type.title));

  testWidgets('releases, new books and problems start on', (tester) async {
    await pump(tester, 15);
    for (final type in ForkNotifChannel.values) {
      expect(row(tester, type).value, type.onByDefault, reason: type.name);
    }
    expect(saved, isEmpty, reason: 'opening the page changes nothing');
  });

  testWidgets('a switch is saved in BookOrbit too', (tester) async {
    await pump(tester, 15);
    await tester.tap(find.text(ForkNotifChannel.releases.title));
    await tester.pumpAndSettle();
    expect(row(tester, ForkNotifChannel.releases).value, isFalse);
    expect(saved, {'monitored': 'off'});
  });

  testWidgets('one turned off in BookOrbit shows off', (tester) async {
    await pump(tester, 15, levels: {'monitored': 'off'});
    expect(row(tester, ForkNotifChannel.releases).value, isFalse);
    expect(row(tester, ForkNotifChannel.ready).value, isTrue);
  });

  testWidgets('a switch goes back when BookOrbit is away', (tester) async {
    await pump(tester, 15);
    down = true;
    await tester.tap(find.text(ForkNotifChannel.releases.title));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.textContaining("Couldn't reach BookOrbit"), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(row(tester, ForkNotifChannel.releases).value, isTrue);
  });

  testWidgets('the switches wait while nothing is checked', (tester) async {
    await pump(tester, 0);
    expect(
      find.text('Nothing is checked while Lectern is closed'),
      findsOneWidget,
    );
    expect(row(tester, ForkNotifChannel.releases).onChanged, isNull);
  });

  testWidgets('the page says when it last checked', (tester) async {
    await pump(tester, 15);
    expect(find.text('Not checked yet'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await pump(
      tester,
      15,
      stored: {
        'fork_notify_checked': DateTime(2020, 5, 4).millisecondsSinceEpoch,
      },
    );
    expect(find.textContaining('Last checked on May 4, 2020'), findsOneWidget);
    expect(find.textContaining('battery'), findsOneWidget);
  });

  testWidgets('the interval row opens a menu and keeps the pick', (
    tester,
  ) async {
    await pump(tester, 15);
    await tester.tap(find.text('Check every'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    await tester.tap(find.text('3 hours'));
    await tester.pumpAndSettle();
    expect(find.text('3 hours'), findsOneWidget);
    expect(await PlayerSettings.getEpisodeNotifIntervalMinutes(), 180);
  });
}
