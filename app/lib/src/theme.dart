import 'package:flutter/material.dart';

/// Colors shared across navigation, connection status and server quality.
class AppColors {
  static const mint = Color(0xFF12D6A4);
  static const mintDeep = Color(0xFF007D68);
  static const cyan = Color(0xFF16C4E8);
  static const pink = Color(0xFFF06CA8);
  static const ink = Color(0xFF142E43);
  static const muted = Color(0xFF576676);
  static const faint = Color(0xFF606E7C);
  static const section = Color(0xFFF0F5F9);
  static const border = Color(0xFFE9ECEF);
  static const gradientStart = Color(0xFFEEDFF9);
  static const gradientEnd = Color(0xFFD5EDF9);
  static const softMint = Color(0xFFE9FBF5);
  static const softCyan = Color(0xFFE6F9FD);
  static const softPink = Color(0xFFFDEBF3);
  static const softPurple = Color(0xFFF2EAFB);
  static const softAmber = Color(0xFFFEF5E5);
  static const danger = Color(0xFFE25563);
  static const dangerSoft = Color(0xFFFDEDEF);
  static const star = Color(0xFFB9C0C8);
}

ThemeData buildAppTheme() {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: AppColors.mint,
        brightness: Brightness.light,
      ).copyWith(
        primary: const Color(0xFF087865),
        onPrimary: Colors.white,
        secondary: AppColors.cyan,
        surface: Colors.white,
        error: AppColors.danger,
      );

  return ThemeData(
    useMaterial3: true,
    visualDensity: VisualDensity.standard,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    navigationBarTheme: const NavigationBarThemeData(
      labelTextStyle: WidgetStatePropertyAll(TextStyle(
        fontFamily: 'Vazirmatn', fontSize: 11, fontWeight: FontWeight.w600,
        color: AppColors.ink,
      )),
    ),
    fontFamily: 'Vazirmatn',
    colorScheme: scheme,
    scaffoldBackgroundColor: const Color(0xFFF3F6F9),
    splashFactory: InkSparkle.splashFactory,
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.white,
      foregroundColor: AppColors.ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
    ),
    dividerTheme: const DividerThemeData(
      color: AppColors.border,
      thickness: 1,
      space: 1,
    ),
    drawerTheme: const DrawerThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      width: 300,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadiusDirectional.horizontal(
          end: Radius.circular(24),
        ),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppColors.ink,
      contentTextStyle: const TextStyle(
        fontFamily: 'Vazirmatn',
        color: Colors.white,
        fontSize: 13,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      constraints: BoxConstraints(maxWidth: 390, maxHeight: 740),
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.section,
      hintStyle: const TextStyle(
        fontFamily: 'Vazirmatn',
        fontSize: 13,
        color: AppColors.faint,
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: AppColors.mint, width: 1.4),
      ),
    ),
    textTheme: const TextTheme(
      bodyLarge: TextStyle(fontSize: 15, height: 1.6, color: AppColors.ink),
      bodyMedium: TextStyle(fontSize: 14, height: 1.6, color: AppColors.ink),
      bodySmall: TextStyle(fontSize: 12, height: 1.6, color: AppColors.muted),
      titleLarge: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w700,
        color: AppColors.ink,
      ),
      titleMedium: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w700,
        color: AppColors.ink,
      ),
      titleSmall: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w500,
        color: AppColors.ink,
      ),
      labelLarge: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: AppColors.ink,
      ),
    ),
    iconTheme: const IconThemeData(color: AppColors.ink),
  );
}
