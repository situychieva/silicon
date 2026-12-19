import 'package:material_ui/material_ui.dart';

/// Semantic colors from the spec's feedback table.
abstract final class PackColors {
  static const correct = Color(0xFF1FA45B);
  static const wrong = Color(0xFFD92D20);
  static const missing = Color(0xFFF79009);
  static const uncertain = Color(0xFFFDB022);
}

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: PackColors.correct);
  return ThemeData(
    colorScheme: scheme,
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(56),
        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
      ),
    ),
  );
}
