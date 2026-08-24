import 'package:flutter/material.dart';

/// One seed colour, Material 3 defaults, and a larger minimum tap target: the
/// attendance screen is used one-handed, at speed, often on a cheap phone.
final payRozgarTheme = ThemeData(
  useMaterial3: true,
  colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF00695C)),
  visualDensity: VisualDensity.standard,
  inputDecorationTheme: const InputDecorationTheme(
    border: OutlineInputBorder(),
  ),
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
  ),
);
