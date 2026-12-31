import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

/// iOS 风格主题：浅色清爽、分组背景、毛玻璃、圆角卡片。
ThemeData iosTheme(ThemeData base) {
  final dark = base.brightness == Brightness.dark;
  final scheme = base.colorScheme.copyWith(
    surface: dark ? const Color(0xFF1C1C1E) : Colors.white,
    onSurface: dark ? Colors.white : Colors.black,
    surfaceContainerLowest: dark ? Colors.black : const Color(0xFFF2F2F7),
    surfaceContainerLow: dark ? const Color(0xFF1C1C1E) : Colors.white,
    surfaceContainer: dark ? const Color(0xFF2C2C2E) : const Color(0xFFE5E5EA),
    outlineVariant: dark ? const Color(0xFF38383A) : const Color(0xFFD1D1D6),
  );
  final bg = dark ? Colors.black : const Color(0xFFF2F2F7);
  final fg = dark ? Colors.white : Colors.black;
  return base.copyWith(
    colorScheme: scheme,
    scaffoldBackgroundColor: bg,
    cupertinoOverrideTheme: CupertinoThemeData(
      brightness: base.brightness,
      primaryColor: scheme.primary,
      scaffoldBackgroundColor: bg,
      barBackgroundColor: (dark ? const Color(0xFF1C1C1E) : Colors.white).withValues(alpha: 0.72),
      textTheme: CupertinoTextThemeData(
        primaryColor: scheme.primary,
        textStyle: TextStyle(fontSize: 17, letterSpacing: -0.4, color: fg),
        navLargeTitleTextStyle: TextStyle(fontSize: 34, fontWeight: FontWeight.w700, letterSpacing: 0.4, color: fg),
        navTitleTextStyle: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, letterSpacing: -0.4, color: fg),
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      foregroundColor: fg,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      titleTextStyle: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, letterSpacing: -0.4, color: fg),
    ),
    cardTheme: CardThemeData(
      color: dark ? const Color(0xFF1C1C1E) : Colors.white,
      elevation: 0,
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    listTileTheme: ListTileThemeData(
      tileColor: dark ? const Color(0xFF1C1C1E) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      titleTextStyle: TextStyle(fontSize: 17, letterSpacing: -0.4, color: fg),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Colors.transparent,
      elevation: 0,
      height: 62,
      indicatorColor: Colors.transparent,
      labelTextStyle: WidgetStateProperty.resolveWith((states) => TextStyle(
        fontSize: 10, fontWeight: FontWeight.w500,
        color: states.contains(WidgetState.selected) ? scheme.primary : const Color(0xFF8E8E93))),
      iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
        size: 26,
        color: states.contains(WidgetState.selected) ? scheme.primary : const Color(0xFF8E8E93))),
    ),
    dividerTheme: DividerThemeData(
      color: dark ? const Color(0xFF38383A) : const Color(0xFFD1D1D6),
      thickness: 0.5, space: 0.5),
    switchTheme: SwitchThemeData(
      thumbColor: const WidgetStatePropertyAll(Colors.white),
      trackColor: WidgetStateProperty.resolveWith((states) =>
        states.contains(WidgetState.selected) ? const Color(0xFF34C759)
        : (dark ? const Color(0xFF39393D) : const Color(0xFFE9E9EA))),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? const Color(0xFF1C1C1E) : const Color(0xFFE5E5EA),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    ),
    textTheme: base.textTheme.copyWith(
      displayLarge: base.textTheme.displayLarge?.copyWith(fontSize: 34, fontWeight: FontWeight.w700),
      headlineMedium: base.textTheme.headlineMedium?.copyWith(fontSize: 28, fontWeight: FontWeight.w700),
      titleLarge: base.textTheme.titleLarge?.copyWith(fontSize: 22, fontWeight: FontWeight.w700),
      titleMedium: base.textTheme.titleMedium?.copyWith(fontSize: 17, fontWeight: FontWeight.w600),
      bodyLarge: base.textTheme.bodyLarge?.copyWith(fontSize: 17),
      bodyMedium: base.textTheme.bodyMedium?.copyWith(fontSize: 15),
      bodySmall: base.textTheme.bodySmall?.copyWith(fontSize: 13, color: const Color(0xFF8E8E93)),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: CupertinoPageTransitionsBuilder(),
      TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
      TargetPlatform.windows: CupertinoPageTransitionsBuilder(),
      TargetPlatform.linux: CupertinoPageTransitionsBuilder(),
    }),
  );
}

ThemeData oledDarkTheme(ThemeData defaultDarkTheme) {
  return defaultDarkTheme.copyWith(
    scaffoldBackgroundColor: Colors.black,
    colorScheme: defaultDarkTheme.colorScheme.copyWith(
      onPrimary: Colors.black,
      onSecondary: Colors.black,
      surface: Colors.black,
      onSurface: Colors.white,
    ),
  );
}
