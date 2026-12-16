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

ThemeData buildTheme(AccentColor accent, Brightness brightness) => ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: accent.color, brightness: brightness),
    );
