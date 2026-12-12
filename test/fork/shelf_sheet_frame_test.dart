import 'package:absorb/main.dart' show einkModeNotifier, flatNotifier, gradientIntensityNotifier;
import 'package:absorb/services/fork/theme/bo_theme.dart';
import 'package:absorb/services/fork/theme/theme_store.dart';
import 'package:absorb/widgets/cover_glow.dart';
import 'package:absorb/widgets/fork/shelf_sheet_frame.dart';
import 'package:absorb/widgets/fork/theme/backdrop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ForkTheme.resetForTest();
    ForkTheme.useAbsorbLook();
  });

  final theme = ThemeData(
    colorScheme: ColorScheme.fromSeed(seedColor: Colors.amber, brightness: Brightness.dark),
    scaffoldBackgroundColor: const Color(0xFF101010),
  );

  Future<List<Decoration>> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: const Scaffold(body: ForkShelfSheetFrame(child: Text('content'))),
      ),
    );
    expect(find.text('content'), findsOneWidget);
    return tester
        .widgetList<DecoratedBox>(
          find.descendant(of: find.byType(ForkShelfSheetFrame), matching: find.byType(DecoratedBox)),
        )
        .map((b) => b.decoration)
        .toList();
  }

  tearDown(() {
    einkModeNotifier.value = false;
    flatNotifier.value = false;
    gradientIntensityNotifier.value = 0.06;
  });

  testWidgets('the sheet wears the theme\'s page background, as Home does', (tester) async {
    ForkTheme.applyTemplate(boThemeTemplates.first);
    final decorations = await pump(tester);
    expect(decorations.whereType<ForkBackdropDecoration>(), hasLength(1));
  });

  testWidgets('under the Absorb theme the sheet keeps upstream\'s cover glow', (tester) async {
    final decorations = await pump(tester);
    expect(decorations.whereType<ForkBackdropDecoration>(), isEmpty);
    expect(find.byType(CoverGlow), findsOneWidget);
  });

  testWidgets('the sheet follows a background change without anything else rebuilding it', (tester) async {
    ForkTheme.applyTemplate(boThemeTemplates.first);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: ForkThemeScope(
          child: const Scaffold(body: ForkShelfSheetFrame(child: Text('content'))),
        ),
      ),
    );
    ForkBackdropDecoration backdrop() => tester
        .widgetList<DecoratedBox>(
          find.descendant(of: find.byType(ForkShelfSheetFrame), matching: find.byType(DecoratedBox)),
        )
        .map((b) => b.decoration)
        .whereType<ForkBackdropDecoration>()
        .single;
    expect(backdrop().pattern, 'vinyl');
    ForkTheme.setBackground('dots');
    await tester.pump();
    expect(backdrop().pattern, 'dots');
  });

  testWidgets('the flat background paints no glow, as on Home', (tester) async {
    flatNotifier.value = true;
    final decorations = await pump(tester);
    expect(decorations.whereType<ForkBackdropDecoration>(), isEmpty);
    expect(find.byType(CoverGlow), findsNothing);
  });

  testWidgets('a plain sheet paints the theme on its first frame and keeps its size', (tester) async {
    ForkTheme.applyTemplate(boThemeTemplates.first);
    const content = SizedBox(width: 140, height: 100);
    await tester.pumpWidget(MaterialApp(
      theme: theme,
      home: Scaffold(
        body: Builder(builder: (context) => forkSheetBackdropBehind(context, content)),
      ),
    ));

    final backdrop = find.byWidgetPredicate(
      (widget) => widget is DecoratedBox && widget.decoration is ForkBackdropDecoration,
    );
    expect(backdrop, findsOneWidget);
    expect(tester.getSize(backdrop), const Size(140, 100));
    expect(find.ancestor(of: backdrop, matching: find.byType(ClipRRect)), findsOneWidget);
    expect(find.byType(CoverGlow), findsNothing);
  });

  testWidgets('plain sheets keep the original body in Absorb, black and e-ink modes', (tester) async {
    const content = SizedBox(width: 140, height: 100);
    const key = ValueKey('backdrop-context');
    await tester.pumpWidget(const MaterialApp(home: SizedBox(key: key)));
    final context = tester.element(find.byKey(key));
    expect(forkSheetBackdropBehind(context, content), same(content));

    ForkTheme.applyTemplate(boThemeTemplates.first);
    flatNotifier.value = true;
    expect(forkSheetBackdropBehind(context, content), same(content));

    flatNotifier.value = false;
    einkModeNotifier.value = true;
    expect(forkSheetBackdropBehind(context, content), same(content));
  });
}
