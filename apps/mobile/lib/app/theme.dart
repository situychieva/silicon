import 'package:material_ui/material_ui.dart';

/// Colors from the packing design (`PackCheck-Demo.pdf`) and the spec's
/// feedback table.
abstract final class PackColors {
  /// Brand green of the PackCheck logo.
  static const brand = Color(0xFF0A7D5E);

  // Website brand (packcheck-blush.vercel.app): app icon, splash and logo.
  /// Paper yellow behind the logo, the app icon and the launch screens.
  static const paper = Color(0xFFFFE483);

  /// Ink of the logo mark, the wordmark and the mascot.
  static const logoInk = Color(0xFF141414);

  /// Cream cards on paper.
  static const cream = Color(0xFFFFFAF0);

  /// Body text on paper.
  static const onPaperMuted = Color(0xFF342E23);

  // Feedback screens.
  static const correct = Color(0xFF00744F);
  static const wrong = Color(0xFFC4241A);
  static const missing = Color(0xFFFFBA35);
  static const onMissing = Color(0xFF2A1A0B);
  static const uncertain = Color(0xFFFDB022);

  // Packing screen surfaces and text.
  static const surface = Color(0xFFFBFBFB);
  static const ink = Color(0xFF15181E);
  static const muted = Color(0xFF6B7079);
  static const hairline = Color(0xFFD9DADC);
  static const track = Color(0xFFD0D1D3);
  static const caption = Color(0xFF1B5FE8);

  // Receipt scanning.
  static const navy = Color(0xFF18202F);
  static const onNavyMuted = Color(0xFFC6CDD9);
  static const scanFrame = Color(0xFF5DEFC0);
  static const logoOnDark = Color(0xFF7FE0C2);
}

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: PackColors.brand);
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
