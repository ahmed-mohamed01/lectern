import 'package:absorb/main.dart' show einkModeNotifier, flatNotifier;
import 'package:absorb/services/fork/theme/bo_theme.dart';
import 'package:absorb/services/fork/theme/format_colors.dart';
import 'package:absorb/services/fork/theme/theme_store.dart';
import 'package:absorb/widgets/fork/theme/backdrop.dart';
import 'package:absorb/widgets/fork/theme/format_chip.dart';
import 'package:absorb/widgets/adaptive_modal.dart';
import 'package:absorb/widgets/fork/theme/route_backdrop.dart';
import 'package:absorb/widgets/fork/theme/surfaces.dart';
import 'package:absorb/widgets/settings_tiles.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Finder _findBackdrop({bool skipOffstage = true}) => find.byWidgetPredicate(
  (widget) =>
      widget is DecoratedBox && widget.decoration is ForkBackdropDecoration,
  skipOffstage: skipOffstage,
);

final _backdrop = _findBackdrop();

ThemeData _routeTheme() => ForkTheme.dress(
  ThemeData(
    scaffoldBackgroundColor: const Color(0xffeae8e2),
    pageTransitionsTheme: ForkBackdropTransitions(const PageTransitionsTheme()),
  ),
  isEink: einkModeNotifier.value,
);

Widget _app(ThemeData theme, WidgetBuilder page) => MaterialApp(
  theme: theme,
  themeAnimationStyle: AnimationStyle.noAnimation,
  builder: (_, child) => ForkThemeScope(child: child!),
  home: Scaffold(
    body: Builder(
      builder: (context) => TextButton(
        onPressed: () =>
            Navigator.of(context).push(MaterialPageRoute<void>(builder: page)),
        child: const Text('Open'),
      ),
    ),
  ),
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ForkTheme.resetForTest();
    ForkTheme.useAbsorbLook();
  });
  tearDown(() {
    flatNotifier.value = false;
    einkModeNotifier.value = false;
  });

  testWidgets('the route backdrop is present on the first settings frame', (
    tester,
  ) async {
    ForkTheme.applyTemplate(boThemeTemplates.first);
    final theme = _routeTheme();
    await tester.pumpWidget(
      _app(
        theme,
        (_) => const SettingsPage(
          title: 'Appearance',
          child: Text('Settings content'),
        ),
      ),
    );
    expect(_backdrop, findsNothing);
    expect(
      Theme.of(tester.element(find.text('Open'))).scaffoldBackgroundColor,
      theme.scaffoldBackgroundColor,
    );

    await tester.tap(find.text('Open'));
    await tester.pump();

    // MaterialApp's Hero controller measures the pushed route offstage first.
    expect(
      find.ancestor(
        of: find.byType(SettingsPage, skipOffstage: false),
        matching: _findBackdrop(skipOffstage: false),
      ),
      findsOneWidget,
    );
    await tester.pump(const Duration(milliseconds: 16));
    expect(_backdrop, findsOneWidget);
    expect(find.text('Settings content'), findsOneWidget);
    final settings = tester.element(find.byType(SettingsPage));
    expect(Theme.of(settings).scaffoldBackgroundColor, Colors.transparent);
    expect(forkSolidGround(Theme.of(settings)), theme.scaffoldBackgroundColor);
  });

  testWidgets(
    'shared sheets paint on their first frame and restore solid ground',
    (tester) async {
      ForkTheme.applyTemplate(boThemeTemplates.first);
      final theme = _routeTheme();
      // Exercise the mobile adaptive route even on a desktop test host.
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(480, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        _app(theme, (_) => const Scaffold(body: Text('Pushed content'))),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      final page = tester.element(find.text('Pushed content'));
      expect(Theme.of(page).scaffoldBackgroundColor, Colors.transparent);
      const sheetKey = ValueKey('shared sheet');
      final result = showAdaptiveActionMenu<int>(
        context: page,
        builder: (context) => SizedBox(
          key: sheetKey,
          height: 100,
          child: TextButton(
            onPressed: () => Navigator.pop(context, 3),
            child: const Text('Sheet action'),
          ),
        ),
      );
      await tester.pump();

      final painted = find.descendant(
        of: find.byType(BottomSheet),
        matching: _backdrop,
      );
      expect(painted, findsOneWidget);
      expect(tester.getSize(painted).height, 100);
      expect(
        Theme.of(tester.element(find.byKey(sheetKey))).scaffoldBackgroundColor,
        theme.scaffoldBackgroundColor,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sheet action'));
      await tester.pumpAndSettle();
      expect(await result, 3);
    },
  );

  testWidgets('raw sheets use the themed surface colour from Material', (
    tester,
  ) async {
    ForkTheme.applyTemplate(boThemeTemplates.first);
    final theme = _routeTheme();
    await tester.pumpWidget(_app(theme, (_) => const SizedBox()));
    showModalBottomSheet<void>(
      context: tester.element(find.text('Open')),
      builder: (_) => const SizedBox(height: 100),
    );
    await tester.pump();
    expect(
      tester.widget<BottomSheet>(find.byType(BottomSheet)).backgroundColor,
      theme.colorScheme.surfaceContainerLow,
    );
    expect(_backdrop, findsNothing);
  });

  for (final mode in ['Absorb', 'black background', 'e-ink']) {
    testWidgets('$mode keeps the original page and sheet surfaces', (
      tester,
    ) async {
      if (mode != 'Absorb') ForkTheme.applyTemplate(boThemeTemplates.first);
      flatNotifier.value = mode == 'black background';
      einkModeNotifier.value = mode == 'e-ink';
      final theme = _routeTheme();
      await tester.pumpWidget(
        _app(theme, (_) => const Scaffold(body: Text('Pushed content'))),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      final page = tester.element(find.text('Pushed content'));
      expect(
        Theme.of(page).scaffoldBackgroundColor,
        theme.scaffoldBackgroundColor,
      );
      expect(Theme.of(page).appBarTheme, theme.appBarTheme);
      expect(_backdrop, findsNothing);

      showAdaptiveActionMenu<void>(
        context: page,
        builder: (_) =>
            const SizedBox(height: 100, child: Text('Original sheet')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Original sheet'), findsOneWidget);
      expect(_backdrop, findsNothing);
      const original = Text('Format fallback');
      expect(
        forkFormatChip(page, format: 'EPUB', label: 'EPUB', original: original),
        same(original),
      );
    });
  }

  testWidgets('format tags pick ink and fill from the worn theme', (
    tester,
  ) async {
    const label = 'M4B';
    for (final nostalgia in [false, true]) {
      ForkTheme.applyTemplate(
        boThemeTemplates.firstWhere(
          (template) => (template.style == boStyleNostalgia) == nostalgia,
        ),
      );
      for (final brightness in Brightness.values) {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            themeAnimationStyle: AnimationStyle.noAnimation,
            home: Scaffold(
              body: Builder(
                builder: (context) => forkFormatChip(
                  context,
                  format: label,
                  label: label,
                  original: const Text('neutral'),
                ),
              ),
            ),
          ),
        );
        final text = find.text(label);
        expect(Theme.of(tester.element(text)).brightness, brightness);
        final colors = forkFormatChipColors(
          label,
          brightness: brightness,
          nostalgia: nostalgia,
        );
        final expectedInk = switch ((brightness, nostalgia)) {
          (Brightness.light, _) => const Oklch(0.58, 0.13, 75).toColor(),
          (Brightness.dark, false) => const Oklch(0.79, 0.13, 75).toColor(),
          (Brightness.dark, true) => Colors.white,
        };
        expect(tester.widget<Text>(text).style!.color, expectedInk);
        final boxes = tester.widgetList<DecoratedBox>(
          find.ancestor(of: text, matching: find.byType(DecoratedBox)),
        );
        expect(
          boxes.map((widget) => widget.decoration).whereType<BoxDecoration>(),
          contains(
            isA<BoxDecoration>()
                .having((box) => box.color, 'fill', colors.fill)
                .having(
                  (box) => box.border,
                  'border',
                  Border.all(color: colors.border),
                ),
          ),
        );
      }
    }
  });

  test('format colours match the BookOrbit tokens and aliases', () {
    expect(forkFormatColor('EPUB:plain'), const Color(0xff16a34a));
    expect(forkFormatColor('epub:readalong'), const Color(0xff0f766e));
    expect(forkFormatColor('JPG'), const Color(0xff6b7280));

    final bookOrbit = forkFormatChipColors(
      'epub',
      brightness: Brightness.light,
      nostalgia: false,
    );
    const lightEpub = Oklch(0.55, 0.14, 150);
    expect(bookOrbit.fill, lightEpub.toColor(0.1));
    expect(bookOrbit.border, lightEpub.toColor(0.4));
    expect(bookOrbit.ink, lightEpub.toColor());

    final lightNostalgia = forkFormatChipColors(
      'epub',
      brightness: Brightness.light,
      nostalgia: true,
    );
    expect(lightNostalgia.fill.a, 0.18);
    expect(lightNostalgia.border.a, 0.55);

    final darkNostalgia = forkFormatChipColors(
      'PDF',
      brightness: Brightness.dark,
      nostalgia: true,
    );
    expect(darkNostalgia.fill, const Oklch(0.5, 0.15, 25).toColor());
    expect(darkNostalgia.border, darkNostalgia.fill);
    expect(darkNostalgia.ink, Colors.white);
  });

  for (final (corners, want) in [
    ('sharp', 2.0),
    ('default', 6.0),
    ('rounded', 6.0),
  ]) {
    testWidgets('card covers nest inside $corners card corners', (
      tester,
    ) async {
      ForkTheme.applyTemplate(boThemeTemplates.first);
      ForkTheme.update((p) => p.copyWith(radius: corners));
      late Widget out;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              out = forkCardCover(
                context,
                const SizedBox(width: 10, height: 10),
              );
              return out;
            },
          ),
        ),
      );
      final clip = (out as Padding).child! as ClipRRect;
      expect(clip.borderRadius, BorderRadius.circular(want));
    });
  }

  for (final mode in ['BookOrbit', 'Absorb', 'black background', 'e-ink']) {
    testWidgets('page helpers follow the $mode look', (tester) async {
      if (mode != 'Absorb') ForkTheme.applyTemplate(boThemeTemplates.first);
      flatNotifier.value = mode == 'black background';
      einkModeNotifier.value = mode == 'e-ink';
      const chip = BoxDecoration(shape: BoxShape.circle, color: Colors.red);
      const shape = RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(14)),
      );
      const heading = Text('original heading');
      late BoxDecoration chipOut;
      late RoundedRectangleBorder shapeOut;
      late Widget coverOut;
      late CrossAxisAlignment rowOut;
      const cover = SizedBox(width: 100, height: 100);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                chipOut = forkChipDecoration(context, chip);
                shapeOut = forkCardShape(context, shape);
                coverOut = forkCardCover(context, cover);
                rowOut = forkCardRowAlignment(
                  context,
                  CrossAxisAlignment.start,
                );
                return forkSectionHeading(
                  context,
                  heading,
                  text: 'Section',
                  trailing: const Text('3'),
                );
              },
            ),
          ),
        ),
      );
      if (mode == 'BookOrbit') {
        expect(chipOut.shape, BoxShape.rectangle);
        expect(chipOut.borderRadius, isNotNull);
        expect(chipOut.color, Colors.red);
        expect(shapeOut.side, isNot(BorderSide.none));
        expect(find.text('Section'), findsOneWidget);
        expect(find.text('3'), findsOneWidget);
        expect(find.text('original heading'), findsNothing);
        expect(coverOut, isA<Padding>());
        final clip = (coverOut as Padding).child! as ClipRRect;
        expect(clip.child, same(cover));
        expect(rowOut, CrossAxisAlignment.center);
      } else {
        expect(coverOut, same(cover));
        expect(rowOut, CrossAxisAlignment.start);
        expect(chipOut, same(chip));
        expect(shapeOut, same(shape));
        expect(find.text('original heading'), findsOneWidget);
      }
    });
  }

  testWidgets('a backdrop inside a bordered box keeps the border corners', (
    tester,
  ) async {
    ForkTheme.applyTemplate(boThemeTemplates.first);
    final inner = BorderRadius.circular(19);
    late Widget clipped, plain;
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => ForkThemeScope(child: child!),
        home: Builder(
          builder: (context) {
            clipped = forkGlowOr(
              context,
              const SizedBox(),
              borderRadius: inner,
            );
            plain = forkGlowOr(context, const SizedBox());
            return const SizedBox();
          },
        ),
      ),
    );
    expect(clipped, isA<ClipRRect>());
    expect((clipped as ClipRRect).borderRadius, inner);
    expect(plain, isNot(isA<ClipRRect>()));
  });

  testWidgets('the Absorb look keeps upstream glow in a bordered box', (
    tester,
  ) async {
    const glow = SizedBox(key: Key('glow'));
    late Widget out;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            out = forkGlowOr(
              context,
              glow,
              borderRadius: BorderRadius.circular(19),
            );
            return const SizedBox();
          },
        ),
      ),
    );
    expect(out, same(glow));
  });
}
