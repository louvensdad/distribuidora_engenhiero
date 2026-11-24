import 'package:material_ui/material_ui.dart';
import 'tokens.dart';

/// Tema claro do redesign v2 (ADR-036): fundo claro, cartões brancos, destaque verde floresta, alvos de toque >= 48.
ThemeData engTheme() {
  const scheme = ColorScheme.light(
    primary: EngColors.green,
    onPrimary: EngColors.onPrimary,
    primaryContainer: EngColors.selected,
    onPrimaryContainer: EngColors.forest,
    secondary: EngColors.cyan,
    onSecondary: EngColors.onPrimary,
    tertiary: EngColors.violet,
    onTertiary: EngColors.onPrimary,
    error: EngColors.error,
    onError: EngColors.onPrimary,
    surface: EngColors.surface,
    onSurface: EngColors.text,
    onSurfaceVariant: EngColors.muted,
    surfaceContainerHighest: EngColors.surfaceRaised,
    outline: EngColors.border,
  );
  final base = ThemeData(useMaterial3: true, colorScheme: scheme, brightness: Brightness.light);
  const minTouch = Size(EngSize.touchTarget, EngSize.touchTarget);
  final control = RoundedRectangleBorder(borderRadius: BorderRadius.circular(EngSize.radiusControl));
  return base.copyWith(
    scaffoldBackgroundColor: EngColors.background,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    textTheme: base.textTheme.apply(bodyColor: EngColors.text, displayColor: EngColors.text).copyWith(
          bodyMedium: base.textTheme.bodyMedium?.copyWith(fontSize: EngSize.bodyMobile, color: EngColors.text),
          bodySmall: base.textTheme.bodySmall?.copyWith(fontSize: EngSize.caption, color: EngColors.muted),
          labelSmall: base.textTheme.labelSmall?.copyWith(fontSize: EngSize.caption),
          headlineSmall: base.textTheme.headlineSmall?.copyWith(
              fontSize: EngSize.headingMobile, fontWeight: FontWeight.w700, color: EngColors.text),
        ),
    appBarTheme: const AppBarTheme(
      backgroundColor: EngColors.surface,
      foregroundColor: EngColors.text,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
    ),
    cardTheme: CardThemeData(
      color: EngColors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(EngSize.radiusPanel),
        side: const BorderSide(color: EngColors.border),
      ),
    ),
    listTileTheme: const ListTileThemeData(minTileHeight: EngSize.touchTarget, iconColor: EngColors.green),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: EngColors.surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: EngColors.selected,
      labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(
          fontSize: 12,
          color: s.contains(WidgetState.selected) ? EngColors.forest : EngColors.muted,
          fontWeight: s.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w500)),
      iconTheme: WidgetStateProperty.resolveWith(
          (s) => IconThemeData(color: s.contains(WidgetState.selected) ? EngColors.green : EngColors.muted)),
    ),
    navigationRailTheme: const NavigationRailThemeData(
      backgroundColor: EngColors.surface,
      indicatorColor: EngColors.selected,
      selectedIconTheme: IconThemeData(color: EngColors.green),
      unselectedIconTheme: IconThemeData(color: EngColors.muted),
      selectedLabelTextStyle: TextStyle(fontSize: 12, color: EngColors.forest, fontWeight: FontWeight.w700),
      unselectedLabelTextStyle: TextStyle(fontSize: 12, color: EngColors.muted),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: EngColors.green,
        foregroundColor: EngColors.onPrimary,
        minimumSize: const Size(EngSize.touchTarget, 52),
        shape: control,
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: minTouch,
        foregroundColor: EngColors.forest,
        side: const BorderSide(color: EngColors.border),
        shape: control,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(minimumSize: minTouch, foregroundColor: EngColors.green, shape: control),
    ),
    iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom(minimumSize: minTouch)),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: EngColors.green,
      foregroundColor: EngColors.onPrimary,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: EngColors.surface,
      labelStyle: const TextStyle(color: EngColors.muted),
      helperStyle: const TextStyle(color: EngColors.muted, fontSize: EngSize.caption),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(EngSize.radiusControl),
        borderSide: const BorderSide(color: EngColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(EngSize.radiusControl),
        borderSide: const BorderSide(color: EngColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(EngSize.radiusControl),
        borderSide: const BorderSide(color: EngColors.cyan, width: 2),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: EngColors.forest,
      contentTextStyle: TextStyle(color: EngColors.onPrimary),
    ),
    dividerTheme: const DividerThemeData(color: EngColors.border, space: 1),
  );
}
