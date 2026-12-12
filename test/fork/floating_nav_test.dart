import 'package:absorb/services/fork/theme/bo_palette.dart';
import 'package:absorb/services/fork/theme/bo_theme.dart';
import 'package:absorb/widgets/expressive_floating_nav.dart';
import 'package:absorb/widgets/fork/frosted_pill.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _home = NavigationDestination(
  icon: Icon(Icons.home_outlined),
  label: 'Home',
);
const _library = NavigationDestination(
  icon: Icon(Icons.library_books_outlined),
  label: 'Library',
);
const _stats = NavigationDestination(
  icon: Icon(Icons.bar_chart_rounded),
  label: 'Stats',
);
const _settings = NavigationDestination(
  icon: Icon(Icons.settings_outlined),
  label: 'Settings',
);
const _all = [_home, _library, _stats, _settings];

Widget _nav(
  int index, {
  List<NavigationDestination> tabs = _all,
  TextDirection direction = TextDirection.ltr,
  bool still = false,
  ValueChanged<int>? onSelected,
  ThemeData? theme,
}) => MaterialApp(
  theme: theme,
  themeAnimationDuration: Duration.zero,
  home: Builder(
    builder: (context) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: still),
      child: Directionality(
        textDirection: direction,
        child: Align(
          alignment: Alignment.bottomCenter,
          child: ExpressiveFloatingNav(
            reveal: const AlwaysStoppedAnimation(1),
            selectedIndex: index,
            destinations: tabs,
            onSelected: onSelected ?? (_) {},
            onLongPress: (_) {},
          ),
        ),
      ),
    ),
  ),
);

Rect _highlight(WidgetTester tester) => tester.getRect(
  find.byWidgetPredicate(
    (w) =>
        w is DecoratedBox &&
        w.child == null &&
        w.decoration is ShapeDecoration &&
        (w.decoration as ShapeDecoration).shadows == null,
  ),
);

Rect _label(WidgetTester tester, String tab) => tester.getRect(find.text(tab));

void _marks(WidgetTester tester, String tab) => expect(
  _highlight(tester).center.dx,
  closeTo(_label(tester, tab).center.dx, 2.1),
);

void main() {
  testWidgets('the highlight slides to the picked tab and settles', (
    tester,
  ) async {
    await tester.pumpWidget(_nav(0));
    _marks(tester, 'Home');
    final start = _highlight(tester);
    await tester.pumpWidget(_nav(3));
    expect(_highlight(tester), start);
    await tester.pump(const Duration(milliseconds: 100));
    expect(_highlight(tester).width, greaterThan(start.width * 1.5));
    await tester.pumpAndSettle();
    _marks(tester, 'Settings');
    expect(_highlight(tester).size, start.size);
  });

  testWidgets('a tap mid-slide carries on from where it is', (tester) async {
    await tester.pumpWidget(_nav(0));
    await tester.pumpWidget(_nav(3));
    await tester.pump(const Duration(milliseconds: 120));
    final mid = _highlight(tester);
    await tester.pumpWidget(_nav(1));
    expect(_highlight(tester), rectMoreOrLessEquals(mid));
    await tester.pumpAndSettle();
    _marks(tester, 'Library');
  });

  testWidgets('a tab left before the highlight lands does not bounce', (
    tester,
  ) async {
    await tester.pumpWidget(_nav(0));
    await tester.pumpWidget(_nav(1));
    await tester.pump(const Duration(milliseconds: 100));
    final rest = _label(tester, 'Library').width;
    await tester.pumpWidget(_nav(3));
    for (var i = 0; i < 14; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      expect(_label(tester, 'Library').width, closeTo(rest, 0.01));
    }
  });

  testWidgets('a tab that comes or goes jumps the highlight, not slides it', (
    tester,
  ) async {
    const without = [_home, _library, _settings];
    await tester.pumpWidget(_nav(2, tabs: without));
    await tester.pumpWidget(_nav(3));
    _marks(tester, 'Settings');
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.hasRunningAnimations, isFalse);
    await tester.pumpWidget(_nav(2, tabs: without));
    _marks(tester, 'Settings');
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('marks the picked tab right to left', (tester) async {
    await tester.pumpWidget(_nav(0, direction: TextDirection.rtl));
    _marks(tester, 'Home');
    await tester.pumpWidget(_nav(2, direction: TextDirection.rtl));
    await tester.pumpAndSettle();
    _marks(tester, 'Stats');
  });

  testWidgets('animations turned off mid-slide settle it at once', (
    tester,
  ) async {
    await tester.pumpWidget(_nav(0));
    await tester.pumpWidget(_nav(3));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(_nav(3, still: true));
    await tester.pump();
    _marks(tester, 'Settings');
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('a tap picks at once', (tester) async {
    final picks = <int>[];
    await tester.pumpWidget(_nav(0, onSelected: picks.add));
    await tester.tap(find.text('Stats'));
    expect(picks, [2]);
  });

  testWidgets(
    "the picked tab's label reads on its highlight with every accent",
    (tester) async {
      double contrast(Color a, Color b) {
        final (x, y) = (
          a.computeLuminance() + 0.05,
          b.computeLuminance() + 0.05,
        );
        return x > y ? x / y : y / x;
      }

      final faint = <String>[];
      for (final style in ['nostalgia', 'bookorbit']) {
        for (final (brightness, flat) in [
          (Brightness.light, false),
          (Brightness.light, true),
          (Brightness.dark, false),
          (Brightness.dark, true),
        ]) {
          for (final accent in boAccents) {
            final cs = BoPalette.resolve(
              BoThemePrefs(style: style, accent: accent.id),
              brightness,
              flat: flat,
            ).toScheme();
            // As main.dart and ForkTheme set them: one grey for every label.
            final highlight = cs.primary.withValues(
              alpha: brightness == Brightness.dark ? 0.2 : 0.16,
            );
            await tester.pumpWidget(
              _nav(
                0,
                theme: ThemeData(
                  colorScheme: cs,
                  navigationBarTheme: NavigationBarThemeData(
                    indicatorColor: highlight,
                    labelTextStyle: WidgetStatePropertyAll(
                      TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                    ),
                  ),
                ),
              ),
            );
            final label = tester.widget<Text>(find.text('Home')).style!.color!;
            final behind = Color.alphaBlend(
              highlight,
              ForkGlass.tint(cs).withValues(alpha: 1),
            );
            if (contrast(label, behind) < 4.5) {
              faint.add('$style ${brightness.name} flat:$flat ${accent.id}');
            }
          }
        }
      }
      expect(faint, isEmpty, reason: '${faint.length} too faint');
    },
  );
}
