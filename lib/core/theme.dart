import 'package:flutter/material.dart';

/// Neutral dual theme shared with ScreenBridge design language.
/// Light default (warm off-white), dark neutral; user selectable.
class AppTheme {
  static const fontStack = [
    'Segoe UI',
    'PingFang SC',
    'Hiragino Sans GB',
    'Microsoft YaHei UI',
    'Microsoft YaHei',
    'Noto Sans CJK SC',
    'Source Han Sans SC',
  ];
  static const lightBg = Color(0xFFF7F7F5);
  // Softer slate ladder (2026-12-18 feedback: #1E1F22 still too black /
  // uncomfortable). Bg luminance ~2x the old one; text/muted contrast
  // on bg 11.7 / 7.2 (WCAG AA). Shared with ScreenBridge.
  static const darkBg = Color(0xFF2C2E35);

  static ThemeData light() => _base(
        brightness: Brightness.light,
        bg: lightBg,
        panel: Colors.white,
        panel2: const Color(0xFFEEEEEC),
        text: const Color(0xFF17181A),
        muted: const Color(0xFF6E6F73),
        border: const Color(0xFFE3E3E0),
        accent: const Color(0xFF17181A),
        onAccent: Colors.white,
      );

  static ThemeData dark() => _base(
        brightness: Brightness.dark,
        bg: darkBg,
        panel: const Color(0xFF363943),
        panel2: const Color(0xFF414551),
        text: const Color(0xFFECEEF3),
        muted: const Color(0xFFB9BDC9),
        border: const Color(0xFF545966),
        accent: const Color(0xFFECEEF3),
        onAccent: const Color(0xFF26282F),
      );

  static ThemeData _base({
    required Brightness brightness,
    required Color bg,
    required Color panel,
    required Color panel2,
    required Color text,
    required Color muted,
    required Color border,
    required Color accent,
    required Color onAccent,
  }) {
    final scheme = ColorScheme(
      brightness: brightness,
      primary: accent,
      onPrimary: onAccent,
      secondary: muted,
      onSecondary: bg,
      error: brightness == Brightness.dark
          ? const Color(0xFFF0A08F)
          : const Color(0xFFB3261E),
      onError: Colors.white,
      surface: panel,
      onSurface: text,
      surfaceContainerHighest: panel2,
      outline: border,
    );
    return ThemeData(
      useMaterial3: true,
      // Unified CJK font stack (prototype): without this Windows
      // fallback is inconsistent and zh/en baselines drift.
      fontFamilyFallback: fontStack,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      // D-pad (TV remote) focus must be obvious from the sofa.
      focusColor: accent.withValues(alpha: 0.22),
      cardColor: panel,
      dividerColor: border,
      appBarTheme: AppBarTheme(
        backgroundColor: bg,
        foregroundColor: text,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: TextStyle(
            color: text, fontSize: 17, fontWeight: FontWeight.w600),
      ),
      textTheme: TextTheme(
        headlineSmall: TextStyle(
            color: text, fontSize: 22, height: 1.3, fontWeight: FontWeight.w700),
        titleMedium: TextStyle(
            color: text, fontSize: 16, height: 1.35, fontWeight: FontWeight.w700),
        titleSmall: TextStyle(
            color: text, fontSize: 14, height: 1.35, fontWeight: FontWeight.w600),
        bodyMedium: TextStyle(color: text, fontSize: 14, height: 1.45),
        bodySmall: TextStyle(color: muted, fontSize: 12, height: 1.45),
        labelSmall: TextStyle(color: muted, fontSize: 11),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: muted,
        textColor: text,
        subtitleTextStyle: TextStyle(color: muted, fontSize: 12),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: panel,
        hintStyle: TextStyle(color: muted, fontSize: 13),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: accent),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: onAccent,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: panel,
        side: BorderSide(color: border),
        labelStyle: TextStyle(color: text, fontSize: 11, height: 1.3),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: accent,
        thumbColor: accent,
        inactiveTrackColor: panel2,
      ),
    );
  }
}
