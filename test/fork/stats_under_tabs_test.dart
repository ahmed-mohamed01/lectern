import 'package:absorb/l10n/app_localizations.dart';
import 'package:absorb/providers/auth_provider.dart';
import 'package:absorb/providers/library_provider.dart';
import 'package:absorb/screens/fork/awards_view.dart';
import 'package:absorb/screens/stats_screen.dart';
import 'package:absorb/services/achievements.dart';
import 'package:absorb/services/api_service.dart';
import 'package:absorb/services/native_tab_bar.dart';
import 'package:absorb/widgets/fork/stats_media_pill.dart';
import 'package:absorb/screens/fork/history_screen.dart'
    show ForkStatsPane, forkStatsPane;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends ApiService {
  _Api() : super(baseUrl: 'http://bookorbit.test', token: 't');

  @override
  Future<Map<String, dynamic>?> getListeningStats() async => {
    'totalTime': 3600,
    'days': <String, dynamic>{},
    'bookOrbit': <String, dynamic>{},
  };
  @override
  Future<Map<String, dynamic>?> getListeningSessions({
    int page = 0,
    int itemsPerPage = 10,
  }) async => null;
  @override
  Future<AchievementCatalogue?> achievements({bool fresh = false}) async =>
      null;
  @override
  Future<List<AchievementHint>> achievementHints() async => const [];
  @override
  Future<bool?> achievementsEnabled() async => false;
}

class _Auth extends AuthProvider {
  final _api = _Api();
  @override
  ApiService? get apiService => _api;
  @override
  String? get activeServerUrl => 'http://bookorbit.test';
  @override
  String? get userId => 'reader';
}

/// The room the tabs' bar takes at the bottom, and the phone's height.
const _bar = 100.0;
const _height = 800.0;

void main() {
  Future<void> open(
    WidgetTester tester, {
    required bool floating,
    required ForkStatsPane pane,
  }) async {
    SharedPreferences.setMockInitialValues({});
    tester.view
      ..physicalSize = const Size(400, _height)
      ..devicePixelRatio = 1;
    NativeTabBar.floatingPill = floating;
    forkStatsPane.value = pane;
    addTearDown(() {
      tester.view.reset();
      NativeTabBar.floatingPill = false;
      forkStatsPane.value = ForkStatsPane.stats;
      forkAwardsForget();
    });
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>(create: (_) => _Auth()),
          ChangeNotifierProvider<LibraryProvider>(
            create: (_) => LibraryProvider(),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            extendBody: floating,
            body: const StatsScreen(),
            bottomNavigationBar: const SizedBox(height: _bar),
          ),
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  double bottomPadding(WidgetTester tester) => tester
      .widget<BoxScrollView>(find.byType(ListView).first)
      .padding!
      .resolve(TextDirection.ltr)
      .bottom;

  // What each list ends with besides the tabs' room: Stats and Activity keep
  // their own switcher's room too.
  const ends = {
    ForkStatsPane.stats: 32 + forkStatsMediaPillClearance,
    ForkStatsPane.activity: 32 + forkStatsMediaPillClearance,
    ForkStatsPane.awards: 32.0,
  };
  for (final MapEntry(key: pane, value: end) in ends.entries) {
    testWidgets(
      '${pane.name} runs on under the floating tabs and ends clear of them',
      (tester) async {
        await open(tester, floating: true, pane: pane);
        expect(tester.getBottomLeft(find.byType(ListView).first).dy, _height);
        expect(bottomPadding(tester), _bar + end);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets('${pane.name} stops at tabs that take their own room', (
      tester,
    ) async {
      await open(tester, floating: false, pane: pane);
      expect(
        tester.getBottomLeft(find.byType(ListView).first).dy,
        _height - _bar,
      );
      expect(bottomPadding(tester), end);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('the Stats switcher keeps its place over the floating tabs', (
    tester,
  ) async {
    await open(tester, floating: true, pane: ForkStatsPane.stats);
    expect(
      tester.getBottomLeft(find.byType(ForkStatsMediaPill)).dy,
      _height - _bar - 12,
    );
    await tester.pumpWidget(const SizedBox());
  });
}
