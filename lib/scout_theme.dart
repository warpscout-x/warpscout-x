import 'package:flutter/material.dart';

abstract final class ScoutTheme {
  static const space = 12.0;
  static const inset = 16.0;
  static const radius = 12.0;
  static const wideLayout = 880.0;

  static const _light = (
    background: Color(0xfff4f7fa),
    surface: Color(0xffffffff),
    raised: Color(0xffe8eff3),
    border: Color(0xffa7b8c2),
    text: Color(0xff142631),
    muted: Color(0xff485d69),
    primary: Color(0xff006d7c),
    onPrimary: Color(0xffffffff),
    selected: Color(0xffd7eff2),
    error: Color(0xffa12633),
    focus: Color(0xff006d7c),
  );
  static const _dark = (
    background: Color(0xff10161e),
    surface: Color(0xff192430),
    raised: Color(0xff243240),
    border: Color(0xff3c5261),
    text: Color(0xffeaf1f5),
    muted: Color(0xffadbfcc),
    primary: Color(0xff77dae7),
    onPrimary: Color(0xff092932),
    selected: Color(0xff244450),
    error: Color(0xffff9a9d),
    focus: Color(0xffa6e5f0),
  );

  static Color success(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? const Color(0xff66d6a4)
      : const Color(0xff14663f);

  static ThemeData build(Brightness brightness) {
    final tokens = brightness == Brightness.dark ? _dark : _light;
    final scheme =
        ColorScheme.fromSeed(
          seedColor: tokens.primary,
          brightness: brightness,
        ).copyWith(
          primary: tokens.primary,
          onPrimary: tokens.onPrimary,
          surface: tokens.surface,
          surfaceContainerLow: tokens.surface,
          surfaceContainer: tokens.raised,
          surfaceContainerHigh: tokens.raised,
          surfaceContainerHighest: tokens.raised,
          onSurface: tokens.text,
          onSurfaceVariant: tokens.muted,
          secondaryContainer: tokens.selected,
          onSecondaryContainer: tokens.text,
          outline: tokens.border,
          outlineVariant: tokens.border,
          error: tokens.error,
        );
    const shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(radius)),
    );
    const buttonSize = Size(0, 48);
    final focus = WidgetStateProperty.resolveWith<Color?>(
      (states) => states.contains(WidgetState.focused)
          ? tokens.focus.withValues(alpha: 0.18)
          : null,
    );
    const inputRadius = BorderRadius.all(Radius.circular(8));
    return ThemeData(
      colorScheme: scheme,
      scaffoldBackgroundColor: tokens.background,
      appBarTheme: AppBarTheme(
        backgroundColor: tokens.background,
        foregroundColor: tokens.text,
        scrolledUnderElevation: 0,
      ),
      cardTheme: CardThemeData(
        color: tokens.surface,
        elevation: 0,
        shape: shape,
        margin: EdgeInsets.zero,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          shape: const WidgetStatePropertyAll(shape),
          minimumSize: const WidgetStatePropertyAll(buttonSize),
          overlayColor: focus,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          shape: const WidgetStatePropertyAll(shape),
          minimumSize: const WidgetStatePropertyAll(buttonSize),
          overlayColor: focus,
        ),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: tokens.surface,
        border: OutlineInputBorder(borderRadius: inputRadius),
        enabledBorder: OutlineInputBorder(
          borderRadius: inputRadius,
          borderSide: BorderSide(color: tokens.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: inputRadius,
          borderSide: BorderSide(color: tokens.focus, width: 2),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: tokens.surface,
        indicatorColor: tokens.selected,
        height: 64,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: tokens.surface,
        indicatorColor: tokens.selected,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: tokens.primary,
        linearTrackColor: tokens.raised,
        linearMinHeight: 6,
        borderRadius: const BorderRadius.all(Radius.circular(3)),
      ),
    );
  }
}
