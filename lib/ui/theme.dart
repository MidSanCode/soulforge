import 'package:flutter/material.dart';

/// SoulForge 视觉主题：深色「锻造炉」风格，琥珀色强调。
class SoulForgeTheme {
  static const Color ember = Color(0xFFE0A458);
  static const Color emberBright = Color(0xFFFFC773);
  static const Color coal = Color(0xFF12141A);
  static const Color coalLight = Color(0xFF1A1D25);
  static const Color coalLighter = Color(0xFF232833);
  static const Color ash = Color(0xFF8C93A3);
  static const Color soul = Color(0xFF7C5CFF);
  static const Color soulSoft = Color(0xFFA08BFF);
  static const Color blood = Color(0xFFE05C5C);
  static const Color mint = Color(0xFF5CE0A8);

  static ThemeData dark() {
    const scheme = ColorScheme.dark(
      primary: ember,
      onPrimary: Color(0xFF1A1208),
      secondary: soul,
      onSecondary: Colors.white,
      surface: coalLight,
      onSurface: Color(0xFFE6E8EE),
      surfaceContainerHighest: coalLighter,
      error: blood,
      outline: Color(0xFF3A4152),
    );

    return _base(scheme, Brightness.dark).copyWith(
      scaffoldBackgroundColor: coal,
      appBarTheme: const AppBarTheme(
        backgroundColor: coal,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w600,
          color: Color(0xFFE6E8EE),
          letterSpacing: 0.3,
        ),
      ),
      navigationRailTheme: const NavigationRailThemeData(
        backgroundColor: coalLight,
        indicatorColor: Color(0x33E0A458),
        selectedIconTheme: IconThemeData(color: ember),
        unselectedIconTheme: IconThemeData(color: ash),
        selectedLabelTextStyle: TextStyle(color: ember, fontSize: 12),
        unselectedLabelTextStyle: TextStyle(color: ash, fontSize: 12),
      ),
      cardTheme: CardThemeData(
        color: coalLight,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: Color(0xFF2A3040)),
        ),
        margin: EdgeInsets.zero,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: coalLighter,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: Color(0xFF323A4C)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: Color(0xFF323A4C)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: ember, width: 1.6),
        ),
        labelStyle: const TextStyle(color: ash),
        hintStyle: const TextStyle(color: Color(0xFF5A6275)),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: ember,
          foregroundColor: const Color(0xFF1A1208),
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: ember,
          side: const BorderSide(color: Color(0xFF3A4152)),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: ember),
      ),
      dividerTheme: const DividerThemeData(color: Color(0xFF252B38), thickness: 1),
      chipTheme: ChipThemeData(
        backgroundColor: coalLighter,
        selectedColor: const Color(0x33E0A458),
        labelStyle: const TextStyle(fontSize: 12, color: Color(0xFFC6CBDA)),
        side: const BorderSide(color: Color(0xFF323A4C)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: coalLight,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: coalLighter,
        contentTextStyle: const TextStyle(color: Color(0xFFE6E8EE)),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStateProperty.all(const Color(0xFF3A4152)),
        radius: const Radius.circular(8),
        thickness: WidgetStateProperty.all(8),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: coalLighter,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: const Color(0xFF3A4152)),
        ),
        textStyle: const TextStyle(color: Color(0xFFE6E8EE), fontSize: 12),
      ),
    );
  }

  static ThemeData light() {
    const scheme = ColorScheme.light(
      primary: Color(0xFFB87333),
      secondary: Color(0xFF6B4EE6),
      surface: Colors.white,
      error: Color(0xFFC0392B),
    );
    return _base(scheme, Brightness.light);
  }

  static ThemeData _base(ColorScheme scheme, Brightness brightness) {
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      brightness: brightness,
      visualDensity: VisualDensity.standard,
      fontFamily: _defaultFont(),
    );
  }

  static String? _defaultFont() {
    // 交给平台默认字体，确保中文渲染正常
    return null;
  }
}

/// 常用间距。
class Gaps {
  static const Widget h4 = SizedBox(height: 4);
  static const Widget h8 = SizedBox(height: 8);
  static const Widget h12 = SizedBox(height: 12);
  static const Widget h16 = SizedBox(height: 16);
  static const Widget h24 = SizedBox(height: 24);
  static const Widget w4 = SizedBox(width: 4);
  static const Widget w8 = SizedBox(width: 8);
  static const Widget w12 = SizedBox(width: 12);
  static const Widget w16 = SizedBox(width: 16);
}
