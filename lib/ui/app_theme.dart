import 'package:material_ui/material_ui.dart';

/// Accent colours the user can pick under Settings > Appearance.
enum AccentColor {
  orange('Orange', Colors.deepOrange),
  red('Red', Colors.red),
  pink('Pink', Colors.pink),
  purple('Purple', Colors.deepPurple),
  blue('Blue', Colors.blue),
  teal('Teal', Colors.teal),
  green('Green', Colors.green),
  gold('Gold', Colors.amber),
  slate('Slate', Colors.blueGrey);

  final String label;
  final Color color;
  const AccentColor(this.label, this.color);

  static AccentColor byName(String? name) =>
      AccentColor.values.where((a) => a.name == name).firstOrNull ?? AccentColor.orange;
}

/// Light / dark / follow Windows.
enum AppearanceMode {
  dark('Dark', ThemeMode.dark),
  light('Light', ThemeMode.light),
  system('Match Windows', ThemeMode.system);

  final String label;
  final ThemeMode themeMode;
  const AppearanceMode(this.label, this.themeMode);

  static AppearanceMode byName(String? name) =>
      AppearanceMode.values.where((m) => m.name == name).firstOrNull ?? AppearanceMode.dark;
}

/// Neutral greys like App Shortcuts (user: the accent-tinted brown
/// background was "atrocious"); the accent colour only marks what's
/// selected and the main actions.
ThemeData buildTheme(AccentColor accent, Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final base = ColorScheme.fromSeed(seedColor: accent.color, brightness: brightness);
  final scheme = dark
      ? base.copyWith(
          surface: const Color(0xFF14161C),
          surfaceDim: const Color(0xFF14161C),
          surfaceBright: const Color(0xFF383E4E),
          surfaceContainerLowest: const Color(0xFF101217),
          surfaceContainerLow: const Color(0xFF181A20),
          surfaceContainer: const Color(0xFF1E2129),
          surfaceContainerHigh: const Color(0xFF262A34),
          surfaceContainerHighest: const Color(0xFF383E4E),
          onSurface: const Color(0xFFECEEF2),
          onSurfaceVariant: const Color(0xFFACB4C4),
          outline: const Color(0xFF5A6274),
          outlineVariant: const Color(0xFF383E4E),
          surfaceTint: Colors.transparent,
        )
      : base.copyWith(
          surface: const Color(0xFFF3F4F7),
          surfaceDim: const Color(0xFFE2E4E9),
          surfaceBright: const Color(0xFFFFFFFF),
          surfaceContainerLowest: const Color(0xFFFFFFFF),
          surfaceContainerLow: const Color(0xFFF8F9FB),
          surfaceContainer: const Color(0xFFEDEFF3),
          surfaceContainerHigh: const Color(0xFFFFFFFF),
          surfaceContainerHighest: const Color(0xFFE2E4E9),
          onSurface: const Color(0xFF181A20),
          onSurfaceVariant: const Color(0xFF4E5668),
          outline: const Color(0xFF8A92A4),
          outlineVariant: const Color(0xFFD5D8DF),
          surfaceTint: Colors.transparent,
        );
  return ThemeData(colorScheme: scheme, scaffoldBackgroundColor: scheme.surface);
}
