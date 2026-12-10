import 'package:flutter/material.dart';

import 'home_page.dart';

const _accent = Color(0xFF34D399);
const _background = Color(0xFF0A0D11);
const _surface = Color(0xFF12171D);

ThemeData buildAppTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: _accent,
    brightness: Brightness.dark,
  ).copyWith(
    primary: _accent,
    surface: _surface,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: _background,
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
    ),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
    ),
    dividerTheme: const DividerThemeData(color: Colors.white12, space: 24),
  );
}

class ArpApp extends StatelessWidget {
  const ArpApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'arsalanConfs',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      // The UI is Persian: force RTL for every route and sheet.
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child ?? const SizedBox.shrink(),
      ),
      home: const HomePage(),
    );
  }
}
