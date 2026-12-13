import 'package:absorb/providers/auth_provider.dart';
import 'package:absorb/services/fork/fork_settings.dart';
import 'package:absorb/services/fork/haptics.dart';
import 'package:absorb/widgets/fork/fork_settings_screen.dart';
import 'package:absorb/widgets/fork/lectern_search.dart';
import 'package:absorb/widgets/settings_search.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

List<String> _titles({
  bool bookOrbit = false,
  bool phone = true,
  bool android = true,
  bool web = false,
  bool nightOnly = true,
  bool haptics = true,
}) => forkLecternSearchRows(
  bookOrbit: bookOrbit,
  phone: phone,
  android: android,
  web: web,
  nightOnly: nightOnly,
  haptics: haptics,
).map((r) => r.$1).toList();

void main() {
  test('every Lectern row is searchable, gated as the page shows it', () {
    final abs = _titles();
    expect(abs, contains("Show each book's own cover shape"));
    expect(abs, contains('Ask if still listening'));
    expect(abs, contains('Vibrate on taps'));
    expect(abs, contains('Text to speech'));
    expect(abs, isNot(contains('Watchlist')));
    expect(abs, isNot(contains('Cache Library for offline viewing')));

    final orbit = _titles(bookOrbit: true);
    expect(orbit, contains('Watchlist'));
    expect(orbit, contains('Notifications'));
    expect(abs, isNot(contains('Notifications')));
    expect(
      _titles(bookOrbit: true, android: false),
      isNot(contains('Notifications')),
    );
    expect(orbit, contains('Cache Library for offline viewing'));
    expect(
      _titles(bookOrbit: true, phone: false),
      isNot(contains('Cache Library for offline viewing')),
    );
    expect(_titles(web: true), isNot(contains('Text to speech')));
    expect(_titles(nightOnly: false), isNot(contains('Night hours')));
    expect(_titles(haptics: false), isNot(contains('Vibrate on taps')));
    expect(_titles(haptics: false), contains('Vibration feedback'));
  });

  test('a search for a Lectern setting finds it under Lectern', () {
    final entries = forkLecternSearchRows(
      bookOrbit: true,
      phone: true,
      android: true,
      web: false,
      nightOnly: true,
      haptics: true,
    ).map((r) => forkLecternEntry(r.$1, r.$2)).toList();
    final hits = filterSettingEntries(entries, 'vibrat');
    expect(hits.first.title, 'Vibration feedback');
    expect(hits.first.sectionId, forkLecternTitle);
    expect(
      filterSettingEntries(entries, 'read aloud').single.title,
      'Text to speech',
    );
  });

  testWidgets('opening a result lands on Lectern with the row shown', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    ForkHaptics.enabled = true;
    ForkSettings.unattendedNightOnly = true;
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => AuthProvider(),
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => forkOpenLectern(
                context,
                highlight: 'Bump at the end of a list',
              ),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle(const Duration(seconds: 2));
    expect(find.byType(ForkSettingsScreen), findsOneWidget);
    // The row sits below the fold on a phone; the highlight scrolls to it.
    expect(
      tester.getRect(find.text('Bump at the end of a list')).bottom,
      lessThan(800),
    );
  });
}
