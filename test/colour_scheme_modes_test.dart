import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/utils/dynamic_color_utils.dart';

const _seed = Color(0xFF6438B5);

bool _isGrey(Color c) {
  final r = (c.r * 255).round();
  final g = (c.g * 255).round();
  final b = (c.b * 255).round();
  return (r - g).abs() <= 2 && (g - b).abs() <= 2 && (r - b).abs() <= 2;
}

void main() {
  group('monochrome colour scheme', () {
    test('is appended so stored scheme indexes keep their meaning', () {
      expect(ColourSchemeMode.values.last, ColourSchemeMode.monochrome);
      expect(ColourSchemeMode.materialYou.index, 3);
    });

    test('pure black dark theme: black background, pure white text', () {
      final schemes = buildAppColourSchemes(
        mode: ColourSchemeMode.monochrome,
        seedColor: _seed,
        useBlackTheme: true,
      );
      expect(schemes.dark.surface, Colors.black);
      expect(schemes.dark.onSurface, Colors.white);
    });

    test('light theme: white background, pure black text', () {
      final schemes = buildAppColourSchemes(
        mode: ColourSchemeMode.monochrome,
        seedColor: _seed,
        useBlackTheme: false,
      );
      expect(schemes.light.surface, Colors.white);
      expect(schemes.light.onSurface, Colors.black);
      expect(schemes.dark.onSurface, Colors.white);
    });

    test('has no colour in its accents, whatever the seed', () {
      final schemes = buildAppColourSchemes(
        mode: ColourSchemeMode.monochrome,
        seedColor: _seed,
        useBlackTheme: true,
      );
      for (final scheme in [schemes.light, schemes.dark]) {
        for (final role in [
          scheme.primary,
          scheme.secondary,
          scheme.tertiary,
          scheme.primaryContainer,
          scheme.surfaceContainer,
        ]) {
          expect(_isGrey(role), isTrue, reason: '$role is not grey');
        }
      }
    });
  });

  group('existing colour schemes', () {
    test('standard is the tonal spot scheme of the seed', () {
      final schemes = buildAppColourSchemes(
        mode: ColourSchemeMode.standard,
        seedColor: _seed,
        useBlackTheme: false,
      );
      expect(schemes.light, ColorScheme.fromSeed(seedColor: _seed));
      expect(
        schemes.dark,
        ColorScheme.fromSeed(seedColor: _seed, brightness: Brightness.dark),
      );
      expect(_isGrey(schemes.light.primary), isFalse);
    });

    test('pure black only changes the dark background', () {
      final plain = buildAppColourSchemes(
        mode: ColourSchemeMode.vibrant,
        seedColor: _seed,
        useBlackTheme: false,
      );
      final black = buildAppColourSchemes(
        mode: ColourSchemeMode.vibrant,
        seedColor: _seed,
        useBlackTheme: true,
      );
      expect(black.dark.surface, Colors.black);
      expect(black.dark.onSurface, plain.dark.onSurface);
      expect(black.light, plain.light);
    });

    test('Material You uses the system schemes when they exist', () {
      final light = ColorScheme.fromSeed(seedColor: Colors.green);
      final dark = ColorScheme.fromSeed(
        seedColor: Colors.green,
        brightness: Brightness.dark,
      );
      final schemes = buildAppColourSchemes(
        mode: ColourSchemeMode.materialYou,
        seedColor: _seed,
        useBlackTheme: false,
        lightDynamic: light,
        darkDynamic: dark,
      );
      expect(schemes.light.primary, light.primary);
      expect(schemes.dark.primary, dark.primary);
    });
  });
}
