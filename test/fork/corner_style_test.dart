import 'package:absorb/services/fork/corner_style.dart';
import 'package:absorb/services/fork/theme/bo_theme.dart';
import 'package:absorb/services/fork/theme/theme_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

double _topLeft(ShapeBorder? s) =>
    ((s as RoundedRectangleBorder).borderRadius as BorderRadius).topLeft.x;

double _buttonRadius(ButtonStyle? s) =>
    _topLeft(s!.shape!.resolve(const <WidgetState>{}));

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ForkTheme.resetForTest();
    ForkTheme.useAbsorbLook();
  });

  group('choice', () {
    test("defaults to the theme's corners, also for an unknown saved id", () {
      expect(forkCornerStyleDefault, ForkCornerStyle.theme);
      expect(forkCornerStyleFromId(null), ForkCornerStyle.theme);
      expect(forkCornerStyleFromId('pill'), ForkCornerStyle.theme);
      expect(forkCornerStyleFromId('absorb'), ForkCornerStyle.absorb);
      // A new install wears BookOrbit's Default, 10 px.
      expect(ForkTheme.prefs.radius, 'default');
      expect(ForkCorners.base, 10);
    });

    test('shows Absorb, or the theme radius with Round as Rounded', () {
      expect(forkCornersShown(ForkCornerStyle.absorb, 'sharp'), 'absorb');
      expect(forkCornersShown(ForkCornerStyle.theme, 'sharp'), 'sharp');
      expect(forkCornersShown(ForkCornerStyle.theme, 'pill'), 'rounded');
    });

    test('radii keep controls small at any base', () {
      expect(forkCornerRadii(10), (card: 10.0, control: 8.0, sheet: 16.0, dialog: 14.0));
      expect(forkCornerRadii(2).control, 2);
      expect(forkCornerRadii(16).control, 8);
    });

    test('the grow corner ends on the sheet corner, or leaves upstream alone', () {
      expect(forkGrowCorner(0.5, sheet: null), isNull);
      expect(forkGrowCorner(0, sheet: 16), 10);
      expect(forkGrowCorner(1, sheet: 16), 16);
      expect(forkGrowCorner(0.5, sheet: 16), 13);
      // A sheet sharper than a cover never swells past its own corner.
      expect(forkGrowCorner(0, sheet: 8), 8);
      expect(forkGrowCorner(1.4, sheet: 16), 16);
    });

    test('is saved and read back under a fork_ key', () async {
      await ForkCorners.set(ForkCornerStyle.absorb);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('fork_corner_style'), 'absorb');
      ForkCorners.style.value = ForkCornerStyle.theme;
      await ForkCorners.load();
      expect(ForkCorners.style.value, ForkCornerStyle.absorb);
    });

    test('a Corners pick keeps the Absorb theme, and Absorb leaves the synced radius alone', () async {
      expect(ForkTheme.absorbLook, isTrue);
      var reveals = 0;
      ForkTheme.beforeChange = () => reveals++;
      ForkTheme.setCorners('sharp');
      expect(ForkTheme.absorbLook, isTrue);
      expect(ForkTheme.prefs.radius, 'sharp');
      expect(ForkCorners.base, 2);
      ForkTheme.setCorners(forkAbsorbCornersId);
      expect(ForkTheme.absorbLook, isTrue);
      expect(ForkCorners.style.value, ForkCornerStyle.absorb);
      expect(ForkTheme.prefs.radius, 'sharp');
      expect(ForkCorners.base, isNull);
      // The theme radius again, though it did not change underneath.
      ForkTheme.setCorners('sharp');
      expect(ForkCorners.style.value, ForkCornerStyle.theme);
      // The same pick again does nothing.
      ForkTheme.setCorners('sharp');
      expect(reveals, 3);
      await ForkTheme.pendingSaves;
    });
  });

  group('theme', () {
    final upstream = ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF7C6FBF)),
      cardTheme: CardThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Colors.black38),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
    );

    test('Default gives the Absorb look small corners and keeps the card outline', () {
      expect(ForkTheme.absorbLook, isTrue);
      final t = ForkTheme.dress(upstream);
      expect(_topLeft(t.cardTheme.shape), 10);
      expect((t.cardTheme.shape as RoundedRectangleBorder).side.color, Colors.black38);
      expect(_topLeft(t.bottomSheetTheme.shape), 16);
      expect(_topLeft(t.dialogTheme.shape), 14);
      expect(_buttonRadius(t.filledButtonTheme.style), 8);
      expect(_buttonRadius(t.segmentedButtonTheme.style), 8);
      expect(ForkCorners.sheet, 16);
      // Colours stay upstream's.
      expect(t.colorScheme, upstream.colorScheme);
    });

    test('Absorb corners leave the Absorb look exactly as upstream', () {
      ForkCorners.style.value = ForkCornerStyle.absorb;
      expect(ForkTheme.dress(upstream), same(upstream));
      expect(ForkCorners.sheet, isNull);
      expect(ForkCorners.grow(0.5), isNull);
    });

    test('a BookOrbit theme wears the same choice', () {
      ForkTheme.applyTemplate(boThemeTemplates.first);
      ForkTheme.update((p) => p.copyWith(radius: 'sharp'));
      expect(ForkTheme.absorbLook, isFalse);
      final t = ForkTheme.dress(upstream);
      expect(_topLeft(t.cardTheme.shape), 2);
      expect(_topLeft(t.bottomSheetTheme.shape), 8);
      expect(ForkCorners.sheet, 8);
      expect(ForkCorners.grow(0), 8);
      ForkCorners.style.value = ForkCornerStyle.absorb;
      final up = ForkTheme.dress(upstream);
      expect(_topLeft(up.cardTheme.shape), 16);
      expect(_topLeft(up.bottomSheetTheme.shape), 24);
    });
  });
}
