import 'package:absorb/l10n/app_localizations.dart';
import 'package:absorb/main.dart' show rootNavigatorKey;
import 'package:absorb/screens/settings_search_index.dart';
import 'package:absorb/services/player_settings.dart';
import 'package:absorb/widgets/beta_logging_notice.dart';
import 'package:absorb/widgets/fork/logging_prompt.dart';
import 'package:absorb/widgets/fork/settings_restore_prompt.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  var asked = 0;
  bool? answer;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    asked = 0;
    answer = null;
    forkAskLogging = ({required wanted}) async {
      asked++;
      return await wanted() ? answer : null;
    };
  });

  Future<void> app(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(navigatorKey: rootNavigatorKey, home: const Text('home')),
  );

  testWidgets('yes turns logging on and is not asked again', (tester) async {
    await app(tester);
    answer = true;
    await tester.runAsync(forkAskLoggingOnce);
    expect(await PlayerSettings.getLoggingEnabled(), isTrue);
    await tester.runAsync(forkAskLoggingOnce);
    expect(asked, 1);
  });

  testWidgets('no leaves logging off and is not asked again', (tester) async {
    await app(tester);
    answer = false;
    await forkAskLoggingOnce();
    expect(await PlayerSettings.loggingChosen(), isTrue);
    expect(await PlayerSettings.getLoggingEnabled(), isFalse);
    await forkAskLoggingOnce();
    expect(asked, 1);
  });

  testWidgets('an unanswered question comes back next sign-in', (tester) async {
    await app(tester);
    await forkAskLoggingOnce();
    expect(await PlayerSettings.loggingChosen(), isFalse);
    answer = false;
    await forkAskLoggingOnce();
    expect(asked, 2);
  });

  testWidgets('a switch already set is never asked about', (tester) async {
    await app(tester);
    await PlayerSettings.setLoggingEnabled(true);
    await forkAskLoggingOnce();
    expect(asked, 0);
  });

  test('without an app on screen nothing is asked', () async {
    await forkAskLoggingOnce();
    expect(asked, 0);
  });

  test('a beta build no longer switches logging on by itself', () async {
    await BetaLoggingNotice.applyDefault('1.15.1+31202');
    expect(await PlayerSettings.loggingChosen(), isFalse);
  });

  testWidgets('the question waits while another one is up', (tester) async {
    await app(tester);
    var busy = true;
    bool? result;
    forkAskOnCalmHome(
      () async => true,
      (_) => const ForkLoggingDialog(),
      calmPolls: 2,
      busy: () => busy,
    ).then((v) => result = v);
    await tester.pump(const Duration(seconds: 5));
    expect(find.text(kForkLoggingTitle), findsNothing);
    busy = false;
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.textContaining('Nothing is shared unless you export'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(kForkLoggingTitle), findsOneWidget);
    await tester.tap(find.text(kForkLoggingYes));
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });

  testWidgets('settings search sends the Logs rows to Advanced', (tester) async {
    late List<SettingSearchEntry> moved;
    late AppLocalizations l;
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(builder: (context) {
        l = AppLocalizations.of(context)!;
        moved = forkMoveLogEntries([
          for (final t in [l.enableLogging, l.sendLogs, l.clearLogs, l.bugsAndFeatureRequests])
            SettingSearchEntry('Issues & Support', l.sectionIssuesAndSupport, t, const []),
        ], context);
        return const SizedBox();
      }),
    ));
    String sectionOf(String title) => moved.firstWhere((e) => e.title == title).sectionId;
    expect(sectionOf(l.enableLogging), 'Advanced');
    expect(sectionOf(l.sendLogs), 'Advanced');
    expect(sectionOf(l.clearLogs), 'Advanced');
    expect(sectionOf(l.bugsAndFeatureRequests), 'Issues & Support');
  });
}
