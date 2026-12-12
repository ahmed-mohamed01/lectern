import 'dart:convert';

import 'package:absorb/services/fork/corner_style.dart';
import 'package:absorb/services/fork/theme/bo_palette.dart';
import 'package:absorb/services/fork/theme/bo_theme.dart';
import 'package:absorb/services/fork/theme/fork_styles.dart';
import 'package:absorb/services/fork/theme/theme_store.dart';
import 'package:absorb/widgets/fork/theme/backdrop.dart';
import 'package:absorb/widgets/fork/theme/theme_reveal.dart';
import 'package:absorb/widgets/fork/theme/theme_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

int _hex(Color c) => c.toARGB32() & 0xFFFFFF;

void main() {
  // Each test starts as a new install: no saved theme, the default look worn.
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ForkTheme.resetForTest();
  });

  group('Oklch', () {
    test('matches the sRGB values browsers draw', () {
      // Tailwind's neutral-50 and neutral-950, which BookOrbit's tokens use.
      expect(_hex(const Oklch(0.985, 0, 0).toColor()), 0xFAFAFA);
      expect(_hex(const Oklch(0.145, 0, 0).toColor()), 0x0A0A0A);
      expect(_hex(const Oklch(1, 0, 0).toColor()), 0xFFFFFF);
    });

    test('round-trips through sRGB', () {
      for (final o in const [Oklch(0.6, 0.12, 250), Oklch(0.72, 0.1, 40), Oklch(0.4, 0.08, 150)]) {
        final back = Oklch.fromColor(o.toColor());
        expect(back.l, closeTo(o.l, 0.005));
        expect(back.c, closeTo(o.c, 0.005));
        expect(back.h, closeTo(o.h, 1));
      }
    });
  });

  group('accents and surfaces', () {
    test('carry all 64 BookOrbit accents once', () {
      expect(boAccents, hasLength(64));
      expect(boAccentById.keys, containsAll(['white', 'grey', 'teal', 'orange', 'rose-quartz']));
      expect(boAccentPickerOrder.toSet(), hasLength(64));
      expect(boAccentPickerOrder.skip(62).map((a) => a.id), containsAll(['white', 'grey']));
      expect(boAccentPickerOrder.take(32).map((a) => a.id), contains('raspberry'));
    });

    test('carry the 18 surface palettes', () {
      expect(boSurfaces, hasLength(18));
      expect(boSurfaceById['midnight-blue']!.label, 'Midnight blue');
    });
  });

  group('BoThemePrefs', () {
    test('writes exactly the keys the server accepts', () {
      expect(BoThemePrefs.defaults.toJson().keys.toSet(), {
        'theme',
        'accent',
        'radius',
        'background',
        'brightness',
        'surfaceOpacity',
        'style',
        'surfacePalette',
        'glowReach',
      });
    });

    test('reads a server theme', () {
      final p = BoThemePrefs.fromJson({
        'theme': 'dark',
        'accent': 'orange',
        'radius': 'sharp',
        'background': 'glow',
        'brightness': 40,
        'surfaceOpacity': 90,
        'style': 'bookorbit',
        'surfacePalette': 'pine',
        'glowReach': 120,
      });
      expect(p.accent, 'orange');
      expect(p.style, 'bookorbit');
      expect(p.glowReach, 120);
      expect(BoThemePrefs.fromJson(p.toJson()), p);
    });

    test('keeps the current value for anything the server would reject', () {
      const base = BoThemePrefs(accent: 'blue', glowReach: 70);
      final p = BoThemePrefs.fromJson({'accent': 'chartreuse-ish', 'glowReach': 999, 'brightness': 12.5}, base: base);
      expect(p.accent, 'blue');
      expect(p.glowReach, 70);
      expect(p.brightness, base.brightness);
      expect(BoThemePrefs.fromJson('nope', base: base), base);
    });

    test('Nostalgia pins no pattern and no lift', () {
      const p = BoThemePrefs(style: 'nostalgia', background: 'mesh', brightness: 80);
      expect(p.appliedBackground, 'none');
      expect(p.appliedBrightness, 0);
    });
  });

  group('templates', () {
    test('use real ids and match themselves once applied', () {
      for (final t in boThemeTemplates) {
        expect(boStyleIds, contains(t.style), reason: t.name);
        expect(boAccentById, contains(t.accent), reason: t.name);
        expect(boSurfaceById, contains(t.surfacePalette), reason: t.name);
        expect(boBackgroundIds, contains(t.background), reason: t.name);
        final p = t.applyTo(const BoThemePrefs(theme: 'light', radius: 'sharp'));
        expect(t.matches(p), isTrue, reason: t.name);
        expect(p.theme, 'light');
        expect(p.radius, 'sharp');
      }
      expect(boThemeTemplates.map((t) => t.name).toSet(), hasLength(boThemeTemplates.length));
    });
  });

  group('Topo', () {
    test('sits beside Vinyl in the picker with Orbit, and both send Vinyl', () {
      final i = absorbBackgroundPickerIds.indexOf('vinyl');
      expect(absorbBackgroundPickerIds.sublist(i + 1, i + 3), ['orbit', 'topo']);
      expect(absorbBackgroundPickerIds, hasLength(boBackgroundIds.length + 2));
      expect(absorbOnlyBackgrounds['topo'], 'vinyl');
      expect(absorbOnlyBackgrounds['orbit'], 'vinyl');
    });

    test('is drawn in BookOrbit style only, and makes the theme Custom', () {
      final orbit = boThemeTemplates.first.applyTo(BoThemePrefs.defaults);
      final s = ForkThemeState(prefs: orbit, absorbBackground: 'topo');
      expect(s.background, 'topo');
      expect(s.pickedBackground, 'topo');
      expect(s.template, isNull);
      expect(ForkThemeState(prefs: orbit).template, boThemeTemplates.first);
      final nostalgia = s.copyWith(prefs: orbit.copyWith(style: 'nostalgia'));
      expect(nostalgia.background, 'none');
    });

    test('picking it keeps Vinyl in what BookOrbit sees, and a template clears it', () {
      SharedPreferences.setMockInitialValues({});
      ForkTheme.update((p) => p.copyWith(style: 'bookorbit'));
      ForkTheme.setBackground('topo');
      expect(ForkTheme.notifier.value.background, 'topo');
      expect(ForkTheme.prefs.toJson()['background'], 'vinyl');
      ForkTheme.setBackground('dots');
      expect(ForkTheme.notifier.value.absorbBackground, isNull);
      expect(ForkTheme.prefs.background, 'dots');
      ForkTheme.setBackground('topo');
      ForkTheme.applyTemplate(boThemeTemplates[1]);
      expect(ForkTheme.notifier.value.absorbBackground, isNull);
      expect(ForkTheme.notifier.value.template, boThemeTemplates[1]);
    });
  });

  group('BoPalette', () {
    test('BookOrbit dark lifts with surface brightness', () {
      final low = BoPalette.resolve(const BoThemePrefs(style: 'bookorbit', brightness: 0), Brightness.dark);
      final high = BoPalette.resolve(const BoThemePrefs(style: 'bookorbit', brightness: 100), Brightness.dark);
      expect(Oklch.fromColor(high.ground).l, greaterThan(Oklch.fromColor(low.ground).l + 0.1));
    });

    test('the black background turns the dark ground black', () {
      final p = BoPalette.resolve(BoThemePrefs.defaults, Brightness.dark, flat: true);
      expect(_hex(p.ground), 0x000000);
    });

    test('Nostalgia dark lifts accents to at least 0.78', () {
      final p = BoPalette.resolve(const BoThemePrefs(style: 'nostalgia', accent: 'blue'), Brightness.dark);
      expect(Oklch.fromColor(p.primary).l, closeTo(0.78, 0.01));
    });

    test('a cover accent replaces the preset', () {
      const cover = Color(0xFF2E7D32);
      final p = BoPalette.resolve(const BoThemePrefs(accent: 'pink'), Brightness.dark, coverAccent: cover);
      expect(Oklch.fromColor(p.primary).h, closeTo(Oklch.fromColor(cover).h, 2));
    });

    test('builds a scheme on the palette', () {
      final pal = BoPalette.resolve(const BoThemePrefs(style: 'bookorbit', accent: 'orange'), Brightness.dark);
      final cs = pal.toScheme();
      expect(cs.primary, pal.primary);
      expect(cs.surface, pal.ground);
      expect(cs.surfaceContainerHigh, pal.card);
    });
  });

  testWidgets('every background pattern paints', (tester) async {
    final pal = BoPalette.resolve(const BoThemePrefs(style: 'bookorbit'), Brightness.dark);
    await tester.pumpWidget(
      MaterialApp(
        home: Wrap(
          children: [
            for (final id in boBackgroundIds)
              SizedBox(
                width: 90,
                height: 120,
                child: DecoratedBox(
                  decoration: ForkBackdropDecoration(
                    palette: pal,
                    prefs: const BoThemePrefs(style: 'nostalgia'),
                    pattern: id,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  group('a new install', () {
    setUp(ForkTheme.resetForTest);

    test('starts on the BookOrbit style in dark, with theme sync off', () async {
      SharedPreferences.setMockInitialValues({});
      await ForkTheme.load();
      final s = ForkTheme.notifier.value;
      expect(s.style?.name, 'BookOrbit');
      expect(s.background, 'orbit');
      expect(s.tint, const Color(0xFFE5C275));
      expect(s.prefs.theme, 'dark');
      expect(s.followBookOrbit, isFalse);
    });

    test('keeps the first pick whole after a restart, sync still off', () async {
      SharedPreferences.setMockInitialValues({});
      await ForkTheme.load();
      ForkTheme.applyTemplate(boThemeTemplates[1]);
      final picked = ForkTheme.notifier.value;
      await ForkTheme.pendingSaves;
      await ForkTheme.load();
      expect(ForkTheme.notifier.value, picked);
      expect(picked.tint, isNull);
      expect(picked.followBookOrbit, isFalse);
    });

    test('a theme picked before this default keeps its look and its sync', () async {
      final old = boThemeTemplates[1].applyTo(BoThemePrefs.defaults);
      SharedPreferences.setMockInitialValues({
        'forkThemeAbsorbLook': false,
        'forkThemePrefs': jsonEncode(old.toJson()),
      });
      await ForkTheme.load();
      final s = ForkTheme.notifier.value;
      expect(s.prefs, old);
      expect(s.tint, isNull);
      expect(s.absorbBackground, isNull);
      expect(s.followBookOrbit, isTrue);
    });

    test('a mode changed offline while following by choice is still owed after a restart', () async {
      SharedPreferences.setMockInitialValues({});
      await ForkTheme.load();
      ForkTheme.setFollowBookOrbit(true);
      ForkTheme.userPickedMode('light');
      await ForkTheme.pendingSaves;
      await ForkTheme.load();
      await ForkTheme.pendingSaves;
      expect((await SharedPreferences.getInstance()).getStringList('forkThemeUnsent'), ['theme']);
    });

    test('a change left unsent under the old default is never sent', () async {
      SharedPreferences.setMockInitialValues({
        'forkThemeUnsent': ['theme'],
      });
      await ForkTheme.load();
      await ForkTheme.pendingSaves;
      expect((await SharedPreferences.getInstance()).getStringList('forkThemeUnsent'), isNull);
    });
  });

  group('Absorb theme', () {
    test('stays for an account that chose it', () async {
      SharedPreferences.setMockInitialValues({'forkThemeAbsorbLook': true});
      await ForkTheme.load();
      expect(ForkTheme.absorbLook, isTrue);
      expect(ForkTheme.notifier.value.followBookOrbit, isTrue);
    });

    final upLight = ColorScheme.fromSeed(seedColor: const Color(0xFF7C6FBF));
    final upDark = ColorScheme.fromSeed(seedColor: const Color(0xFF7C6FBF), brightness: Brightness.dark);

    test('wears upstream Absorb as it is', () {
      SharedPreferences.setMockInitialValues({});
      ForkTheme.applyTemplate(boThemeTemplates.first);
      expect(ForkTheme.schemes(light: upLight, dark: upDark, flat: false).dark, isNot(upDark));
      ForkTheme.useAbsorbLook();
      final s = ForkTheme.schemes(light: upLight, dark: upDark, flat: false);
      expect(s.light, upLight);
      expect(s.dark, upDark);
      // Absorb corners: upstream's theme exactly (corner_style_test covers the rest).
      ForkCorners.style.value = ForkCornerStyle.absorb;
      final t = ThemeData(colorScheme: upDark);
      expect(ForkTheme.dress(t), same(t));
      expect(ForkTheme.headingFont, isNull);
      expect(ForkTheme.replacesUpstreamColor, isFalse);
      expect(ForkTheme.notifier.value.template, isNull);
    });

    test('keeps through a mode change and a restart, and a theme pick ends it', () async {
      SharedPreferences.setMockInitialValues({});
      ForkTheme.applyTemplate(boThemeTemplates.first);
      ForkTheme.useAbsorbLook();
      final account = ForkTheme.prefs.toJson()..remove('theme');
      ForkTheme.update((p) => p.copyWith(theme: 'light'), mode: true);
      expect(ForkTheme.absorbLook, isTrue);
      // BookOrbit's theme is left as it was.
      expect(ForkTheme.prefs.toJson()..remove('theme'), account);
      await ForkTheme.pendingSaves;
      await ForkTheme.load();
      expect(ForkTheme.absorbLook, isTrue);
      ForkTheme.applyTemplate(boThemeTemplates[1]);
      expect(ForkTheme.absorbLook, isFalse);
      expect(ForkTheme.replacesUpstreamColor, isTrue);
      ForkTheme.useAbsorbLook();
      ForkTheme.update((p) => p.copyWith(accent: 'lime'));
      expect(ForkTheme.absorbLook, isFalse);
    });
  });

  group('changes', () {
    test('a pick that matches the hidden prefs still leaves the Absorb theme', () {
      ForkTheme.useAbsorbLook();
      ForkTheme.update((p) => p.copyWith(theme: 'light'), mode: true);
      expect(ForkTheme.absorbLook, isTrue);
      ForkTheme.setAccent(ForkTheme.prefs.accent);
      expect(ForkTheme.absorbLook, isFalse);
    });

    test('a template is one change: one rebuild and one reveal', () {
      var rebuilds = 0, reveals = 0;
      void count() => rebuilds++;
      ForkTheme.notifier.addListener(count);
      addTearDown(() => ForkTheme.notifier.removeListener(count));
      ForkTheme.beforeChange = () => reveals++;
      ForkTheme.setBackground('topo');
      ForkTheme.setFromCover(true);
      rebuilds = reveals = 0;
      ForkTheme.applyTemplate(boThemeTemplates[2]);
      expect((rebuilds, reveals), (1, 1));
      expect(ForkTheme.notifier.value.template, boThemeTemplates[2]);
    });

    test('a change of accent ends From cover', () {
      ForkTheme.setFromCover(true);
      ForkTheme.setAccent('lime');
      expect(ForkTheme.notifier.value.fromCover, isFalse);
      expect(ForkTheme.prefs.accent, 'lime');
    });

    test('palettes are shared, so an unchanged background keeps its drawing', () {
      final p = boThemeTemplates.first.applyTo(BoThemePrefs.defaults);
      expect(BoPalette.resolve(p, Brightness.dark), same(BoPalette.resolve(p, Brightness.dark)));
    });
  });

  testWidgets('a slider drag changes the theme a few times, not on every step', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    ForkTheme.applyTemplate(boThemeTemplates.first);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: ForkCustomThemeScreen())));
    await tester.scrollUntilVisible(
      find.text('Top glow'.toUpperCase()),
      300,
      scrollable: find.descendant(of: find.byType(ForkCustomThemeScreen), matching: find.byType(Scrollable)).first,
    );
    await tester.pumpAndSettle();
    // Surface brightness, then Top glow.
    final slider = find.byType(Slider).last;
    var changes = 0;
    void count() => changes++;
    ForkTheme.notifier.addListener(count);
    addTearDown(() => ForkTheme.notifier.removeListener(count));
    final gesture = await tester.startGesture(tester.getCenter(slider));
    for (var i = 0; i < 20; i++) {
      await gesture.moveBy(const Offset(-8, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(ForkTheme.prefs.glowReach, lessThan(boThemeTemplates.first.applyTo(BoThemePrefs.defaults).glowReach));
    expect(changes, inInclusiveRange(1, 5));
  });

  group('saved themes', () {
    test('save, wear, rename, delete and come back after a restart', () async {
      SharedPreferences.setMockInitialValues({});
      await ForkTheme.load();
      ForkTheme.update((p) => p.copyWith(style: 'bookorbit', accent: 'lime', glowReach: 140));
      ForkTheme.setBackground('topo');
      ForkTheme.setFromCover(true);
      ForkTheme.saveCurrent('  Mine ');
      final mine = ForkTheme.saved.value.single;
      expect(mine.name, 'Mine');
      expect(ForkTheme.wornSaved, same(mine));

      ForkTheme.applyTemplate(boThemeTemplates.first);
      expect(ForkTheme.wornSaved, isNull);
      ForkTheme.update((p) => p.copyWith(theme: 'light'));
      ForkTheme.applySaved(mine);
      final s = ForkTheme.notifier.value;
      expect(s.prefs.accent, 'lime');
      expect(s.prefs.glowReach, 140);
      expect(s.background, 'topo');
      expect(s.fromCover, isTrue);
      // The mode stays Absorb's own.
      expect(s.prefs.theme, 'light');
      expect(ForkTheme.wornSaved, same(mine));

      ForkTheme.renameSaved(mine, 'Lime');
      await ForkTheme.pendingSaves;
      await ForkTheme.load();
      expect(ForkTheme.saved.value.single.name, 'Lime');
      expect(ForkTheme.wornSaved?.name, 'Lime');

      final lime = ForkTheme.saved.value.single;
      ForkTheme.deleteSaved(lime);
      expect(ForkTheme.saved.value, isEmpty);
      ForkTheme.restoreSaved(lime, 0);
      expect(ForkTheme.saved.value.single.name, 'Lime');
    });

    test('a damaged store reads as none', () async {
      SharedPreferences.setMockInitialValues({'forkThemeSaved': '[{"name": 3}, "x", {'});
      await ForkTheme.load();
      expect(ForkTheme.saved.value, isEmpty);
      SharedPreferences.setMockInitialValues({
        'forkThemeSaved': '[{"prefs": {}}, {"name": "Ok", "prefs": {"accent": "lime"}}]',
      });
      await ForkTheme.load();
      expect(ForkTheme.saved.value.single.prefs.accent, 'lime');
    });
  });

  testWidgets('a theme saved on the Custom sheet shows as a tile and can be deleted', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    await tester.runAsync(ForkTheme.load);
    ForkTheme.applyTemplate(boThemeTemplates.first);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: ForkThemeScreen())));
    final customTile = find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Custom theme');
    await tester.ensureVisible(customTile);
    await tester.pumpAndSettle();
    await tester.tap(customTile);
    await tester.pumpAndSettle();
    final save = find.ancestor(
      of: find.text('Save theme'),
      matching: find.byWidgetPredicate((w) => w is OutlinedButton),
    );
    await tester.scrollUntilVisible(
      find.text('Save theme'),
      300,
      scrollable: find.descendant(of: find.byType(ForkCustomThemeScreen), matching: find.byType(Scrollable)).first,
    );
    // A ready-made theme is already there to pick.
    expect(tester.widget<ButtonStyleButton>(save).onPressed, isNull);
    ForkTheme.update((p) => p.copyWith(accent: 'lime'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Lime glass');
    await tester.tap(find.widgetWithText(TextButton, 'Save'));
    await tester.pumpAndSettle();
    expect(find.text('Saved as Lime glass.'), findsOneWidget);
    expect(tester.widget<ButtonStyleButton>(save).onPressed, isNull);

    // Close the Custom sheet, back to Themes.
    Navigator.of(tester.element(find.byType(ForkCustomThemeScreen))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Lime glass'), findsWidgets);
    final tile = find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Lime glass theme');
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    await tester.longPress(tile);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(ForkTheme.saved.value, isEmpty);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(ForkTheme.saved.value.single.name, 'Lime glass');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the Absorb tile picks the Absorb theme and drops the backdrop', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    ForkTheme.applyTemplate(boThemeTemplates.first);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: ForkThemeScreen())));
    expect(find.byType(ForkBackdropDecoration), findsNothing);
    BuildContext ctx() => tester.element(find.byType(ListView).first);
    expect(forkBackdrop(ctx()), isNotNull);
    await tester.tap(find.text('Absorb'));
    await tester.pumpAndSettle();
    expect(ForkTheme.absorbLook, isTrue);
    expect(forkBackdrop(ctx()), isNull);
    expect(find.textContaining('Its colour is set'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  test('a Style wears its template, type and Absorb-only background', () {
    ForkTheme.resetForTest();
    final lectern = forkStyles.firstWhere((st) => st.name == 'Lectern');
    ForkTheme.applyStyle(lectern);
    final s = ForkTheme.notifier.value;
    expect(s.style, same(lectern));
    expect(s.background, 'topo');
    // BookOrbit gets the stand-in, never Topo or the font.
    expect(s.prefs.background, 'vinyl');
    expect(s.prefs.toJson().containsKey('type'), isFalse);
    expect(ForkTheme.headingFont, forkTypeById['source']!.heading);
    // A colour theme drops the Style's type.
    ForkTheme.applyTemplate(boThemeTemplates.first);
    expect(ForkTheme.notifier.value.type, isNull);
    expect(ForkTheme.notifier.value.style, isNull);
    // Changing the type by hand leaves the Style for Custom.
    ForkTheme.applyStyle(forkStyles.first);
    expect(ForkTheme.notifier.value.style, same(forkStyles.first));
    ForkTheme.setType('mono');
    expect(ForkTheme.notifier.value.style, isNull);
    expect(ForkTheme.notifier.value.template, isNull);
  });

  test('the BookOrbit style wears BookOrbit\'s own gold, and sends Marigold', () {
    ForkTheme.resetForTest();
    ForkTheme.applyStyle(forkStyles.first);
    final schemes = ForkTheme.schemes(
      light: ColorScheme.fromSeed(seedColor: Colors.teal),
      dark: ColorScheme.fromSeed(seedColor: Colors.teal, brightness: Brightness.dark),
      flat: false,
    );
    final gold = Oklch.fromColor(schemes.dark.primary);
    expect(gold.l, closeTo(0.828, 0.01));
    expect(gold.c, closeTo(0.104, 0.01));
    expect(gold.h, closeTo(85.7, 1));
    expect(ForkTheme.prefs.accent, 'marigold');
  });

  test('every Style is distinct and names a known type and background', () {
    expect(forkStyles.map((st) => st.name).toSet().length, forkStyles.length);
    expect(forkStyles.map((st) => st.sample).toSet().length, forkStyles.length);
    for (final st in forkStyles) {
      if (st.type != null) expect(forkTypeById, contains(st.type));
      expect(boBackgroundIds, contains(st.template.background));
      if (st.absorbBackground != null) expect(absorbOnlyBackgrounds[st.absorbBackground], st.template.background);
      // No Style is also a colour theme.
      expect(boThemeTemplates.where((t) => t.matches(st.template.applyTo(BoThemePrefs.defaults))), isEmpty);
    }
  });

  test('a saved theme keeps its type and tint', () {
    const gold = Color(0xFFE5C275);
    final t = ForkSavedTheme.of('Mono', const ForkThemeState(prefs: BoThemePrefs.defaults, type: 'mono', tint: gold));
    final back = ForkSavedTheme.fromJson(t.toJson());
    expect(back?.type, 'mono');
    expect(back?.tint, gold);
    expect(ForkSavedTheme.fromJson({...t.toJson(), 'type': 'comic-sans'})?.type, isNull);
  });

  test('a Style\'s tint keeps through a slider and a restart, and an accent pick ends it', () async {
    SharedPreferences.setMockInitialValues({});
    ForkTheme.resetForTest();
    final bookOrbit = forkStyles.first;
    ForkTheme.applyStyle(bookOrbit);
    ForkTheme.update((p) => p.copyWith(brightness: 60), reveal: false);
    expect(ForkTheme.notifier.value.tint, bookOrbit.tint);
    await ForkTheme.pendingSaves;
    await ForkTheme.load();
    expect(ForkTheme.notifier.value.tint, bookOrbit.tint);
    ForkTheme.setAccent('marigold');
    expect(ForkTheme.notifier.value.tint, isNull);
    // So does any change of accent.
    ForkTheme.applyStyle(bookOrbit);
    ForkTheme.update((p) => p.copyWith(accent: 'lime'));
    expect(ForkTheme.notifier.value.tint, isNull);
  });

  testWidgets('the Themes sheet shows the Styles', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    ForkTheme.resetForTest();
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: ForkThemeScreen())));
    expect(find.text('Absorb'), findsWidgets);
    for (final st in forkStyles) {
      expect(find.text(st.name, skipOffstage: false), findsWidgets);
    }
    final blueprint = find.byWidgetPredicate(
      (w) => w is Semantics && (w.properties.label?.startsWith('Blueprint style') ?? false),
    );
    await tester.ensureVisible(blueprint);
    await tester.pumpAndSettle();
    await tester.tap(blueprint);
    await tester.pumpAndSettle();
    expect(ForkTheme.notifier.value.style?.name, 'Blueprint');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the Themes sheet shows eight themes and Custom', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: ForkThemeScreen())));
    for (final t in boThemeTemplates) {
      expect(find.text(t.name, skipOffstage: false), findsWidgets);
    }
    expect(find.text('Custom', skipOffstage: false), findsWidgets);
    final customTile = find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Custom theme');
    await tester.ensureVisible(customTile);
    await tester.pumpAndSettle();
    await tester.tap(customTile);
    await tester.pumpAndSettle();
    expect(find.byType(ForkCustomThemeScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the Custom sheet lays out in both styles', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    // Orbit: teal and Vinyl, both above the fold.
    SharedPreferences.setMockInitialValues({});
    ForkTheme.applyTemplate(boThemeTemplates.first);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: ForkCustomThemeScreen())));
    await tester.tap(find.descendant(of: find.byType(SegmentedButton<String>), matching: find.text('Nostalgia')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('SURFACE'), 300, scrollable: find.byType(Scrollable).first);
    await tester.scrollUntilVisible(find.text('STYLE'), -300, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.descendant(of: find.byType(SegmentedButton<String>), matching: find.text('BookOrbit')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('BACKGROUND'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('Eclipse', skipOffstage: false), findsNothing);
    final showAll = find.text('Show all ${absorbBackgroundPickerIds.length}');
    await tester.scrollUntilVisible(showAll, 300, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(showAll);
    await tester.pumpAndSettle();
    await tester.tap(showAll);
    await tester.pumpAndSettle();
    expect(find.text('Eclipse', skipOffstage: false), findsOneWidget);
    expect(find.text('Show all ${boAccentPickerOrder.length}', skipOffstage: false), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the Sync switch turns off and on', (tester) async {
    SharedPreferences.setMockInitialValues({});
    ForkTheme.status.value = ForkThemeSyncStatus.synced;
    ForkTheme.setFollowBookOrbit(true);
    addTearDown(() {
      ForkTheme.setFollowBookOrbit(false);
      ForkTheme.status.value = ForkThemeSyncStatus.offServer;
    });
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: ForkThemeScreen())));
    final sync = find.widgetWithText(SwitchListTile, 'Sync with BookOrbit');
    expect(tester.widget<SwitchListTile>(sync).value, isTrue);
    await tester.tap(sync);
    await tester.pump();
    expect(tester.widget<SwitchListTile>(sync).value, isFalse);
    expect(ForkTheme.notifier.value.followBookOrbit, isFalse);
    await tester.tap(sync);
    await tester.pump();
    expect(tester.widget<SwitchListTile>(sync).value, isTrue);
  });

  testWidgets('a picked theme plays the reveal, a slider does not', (tester) async {
    SharedPreferences.setMockInitialValues({});
    ForkTheme.applyTemplate(boThemeTemplates.first);
    await tester.pumpWidget(
      const MaterialApp(
        builder: forkThemeRevealBuilder,
        home: Scaffold(body: Text('page')),
      ),
    );
    final overlay = find.byKey(ForkThemeReveal.overlayKey);
    expect(overlay, findsNothing);
    ForkTheme.applyTemplate(boThemeTemplates[1]);
    await tester.pump();
    expect(overlay, findsOneWidget);
    await tester.pumpAndSettle();
    expect(overlay, findsNothing);
    ForkTheme.update((p) => p.copyWith(glowReach: 90), reveal: false);
    await tester.pump();
    expect(overlay, findsNothing);
    expect(tester.takeException(), isNull);
  });
}
