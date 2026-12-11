import 'package:flutter/material.dart';
import 'package:wolt_modal_sheet/wolt_modal_sheet.dart';

/// The Hobíci design system from Google Stitch uses warm neutrals, sage for
/// primary actions and terracotta for states that need attention.
///
/// Shape rule: buttons and chips are pills, text fields 14, cards and list
/// rows 16, sheets and dialogs 24 (full-screen sheets on phones are square).
abstract final class HobsTheme {
  /// Geist for all text, Geist Mono for code and SOUL.md (bundled, see
  /// pubspec.yaml).
  static const fontFamily = 'Geist';
  static const monoFamily = 'GeistMono';

  static const light = ColorScheme(
    brightness: Brightness.light,
    primary: Color(0xFF3A6945),
    onPrimary: Color(0xFFE8FFE8),
    primaryContainer: Color(0xFFBAEFC2),
    onPrimaryContainer: Color(0xFF2C5B39),
    secondary: Color(0xFF954A2C),
    onSecondary: Color(0xFFFFF7F5),
    secondaryContainer: Color(0xFFFFDBCF),
    onSecondaryContainer: Color(0xFF843D20),
    tertiary: Color(0xFF596432),
    onTertiary: Color(0xFFF3FFC1),
    tertiaryContainer: Color(0xFFEBF7B7),
    onTertiaryContainer: Color(0xFF545F2D),
    error: Color(0xFFA83836),
    onError: Color(0xFFFFF7F6),
    errorContainer: Color(0xFFFA746F),
    onErrorContainer: Color(0xFF6E0A12),
    surface: Color(0xFFFEF9F0),
    surfaceDim: Color(0xFFDFDACB),
    surfaceBright: Color(0xFFFEF9F0),
    surfaceContainerLowest: Color(0xFFFFFFFF),
    surfaceContainerLow: Color(0xFFF9F3E8),
    surfaceContainer: Color(0xFFF3EDE1),
    surfaceContainerHigh: Color(0xFFEDE8DB),
    surfaceContainerHighest: Color(0xFFE8E2D3),
    onSurface: Color(0xFF353228),
    onSurfaceVariant: Color(0xFF625F53),
    outline: Color(0xFF7E7B6E),
    outlineVariant: Color(0xFFB7B2A4),
    inverseSurface: Color(0xFF0F0E0A),
    onInverseSurface: Color(0xFFA09C95),
    inversePrimary: Color(0xFFC8FED0),
    surfaceTint: Colors.transparent,
  );

  static const dark = ColorScheme(
    brightness: Brightness.dark,
    primary: Color(0xFFA9D0AD),
    onPrimary: Color(0xFF25472D),
    primaryContainer: Color(0xFF375A3F),
    onPrimaryContainer: Color(0xFFC5EDC9),
    secondary: Color(0xFFFFB59A),
    onSecondary: Color(0xFF6E2C11),
    secondaryContainer: Color(0xFF67280C),
    onSecondaryContainer: Color(0xFFFFAB8C),
    tertiary: Color(0xFFF5FFC6),
    onTertiary: Color(0xFF596432),
    tertiaryContainer: Color(0xFFE5F1B2),
    onTertiaryContainer: Color(0xFF515B2A),
    error: Color(0xFFFA746F),
    onError: Color(0xFF490006),
    errorContainer: Color(0xFF871F21),
    onErrorContainer: Color(0xFFFF9993),
    surface: Color(0xFF0F0E0A),
    surfaceDim: Color(0xFF0F0E0A),
    surfaceBright: Color(0xFF2E2C22),
    // Keep text-bearing panels off pure black, as specified by Stitch.
    surfaceContainerLowest: Color(0xFF0F0E0A),
    surfaceContainerLow: Color(0xFF15130D),
    surfaceContainer: Color(0xFF1B1A12),
    surfaceContainerHigh: Color(0xFF212018),
    surfaceContainerHighest: Color(0xFF28261C),
    onSurface: Color(0xFFEBE5D6),
    onSurfaceVariant: Color(0xFFB0AB9D),
    outline: Color(0xFF797569),
    outlineVariant: Color(0xFF4B483D),
    inverseSurface: Color(0xFFFEF9F0),
    onInverseSurface: Color(0xFF57554E),
    inversePrimary: Color(0xFF43674B),
    surfaceTint: Colors.transparent,
  );

  static ThemeData lightTheme() => _build(light, HobsColors.light);
  static ThemeData darkTheme() => _build(dark, HobsColors.dark);

  static ThemeData _build(ColorScheme cs, HobsColors extra) {
    const pill = StadiumBorder();
    final field = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: cs.outline),
    );
    return ThemeData(
      colorScheme: cs,
      fontFamily: fontFamily,
      scaffoldBackgroundColor: cs.surface,
      extensions: [
        extra,
        // Sheets, side sheets and their dialogs (see sheets.dart) share
        // the bottom sheet's surface and the 24 corner of the shape rule.
        WoltModalSheetThemeData(
          backgroundColor: cs.surfaceContainerLow,
          surfaceTintColor: Colors.transparent,
          modalBarrierColor: cs.scrim.withValues(alpha: 0.32),
          dragHandleColor: cs.outline,
          topBarShadowColor: Colors.transparent,
          topBarElevation: 0,
          shadowColor: cs.shadow.withValues(alpha: 0.18),
          modalElevation: 8,
          hasTopBarLayer: false,
          useSafeArea: true,
        ),
      ],
      appBarTheme: AppBarTheme(
        backgroundColor: cs.surface,
        foregroundColor: cs.onSurface,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: cs.surfaceContainer,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      listTileTheme: ListTileThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(shape: pill),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(shape: pill, elevation: 0),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: pill,
          side: BorderSide(color: cs.outline),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(shape: pill),
      ),
      // Choice chips (filters, reasoning level): flat, the picked one in
      // sage. Plain chips keep a hairline.
      chipTheme: ChipThemeData(
        shape: pill,
        side: BorderSide(color: cs.outlineVariant),
        showCheckmark: false,
        selectedColor: cs.primary,
        secondarySelectedColor: cs.primary,
        // Spelled out in full: a chip's label style replaces the theme's
        // (labelLarge in Geist). The second one is for the picked chip.
        labelStyle: TextStyle(
          fontFamily: fontFamily,
          fontSize: 14,
          height: 20 / 14,
          letterSpacing: 0.1,
          fontWeight: FontWeight.w500,
          color: cs.onSurfaceVariant,
        ),
        secondaryLabelStyle: TextStyle(
          fontFamily: fontFamily,
          fontSize: 14,
          height: 20 / 14,
          letterSpacing: 0.1,
          fontWeight: FontWeight.w600,
          color: cs.onPrimary,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: cs.surfaceContainerLowest,
        border: field,
        enabledBorder: field,
        focusedBorder: field.copyWith(
          borderSide: BorderSide(color: cs.primary, width: 2),
        ),
        errorBorder: field.copyWith(borderSide: BorderSide(color: cs.error)),
      ),
      dividerTheme: DividerThemeData(color: cs.outlineVariant, space: 1),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: cs.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: cs.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }
}

/// Shared status colors for icon and text treatments.
@immutable
class HobsColors extends ThemeExtension<HobsColors> {
  const HobsColors({required this.working, required this.attention});

  /// A hob that is online or busy; also used as text ("pracuje").
  final Color working;

  /// Unread, connecting, and waiting for input.
  final Color attention;

  static final light = HobsColors(
    working: HobsTheme.light.primary,
    attention: HobsTheme.light.secondary,
  );

  static final dark = HobsColors(
    working: HobsTheme.dark.primary,
    attention: HobsTheme.dark.secondary,
  );

  static HobsColors of(BuildContext context) =>
      Theme.of(context).extension<HobsColors>() ?? light;

  @override
  HobsColors copyWith({Color? working, Color? attention}) => HobsColors(
    working: working ?? this.working,
    attention: attention ?? this.attention,
  );

  @override
  HobsColors lerp(HobsColors? other, double t) {
    if (other == null) return this;
    return HobsColors(
      working: Color.lerp(working, other.working, t)!,
      attention: Color.lerp(attention, other.attention, t)!,
    );
  }
}

/// A height for a bar holding text: [rest] (padding, icons) plus [text]
/// grown with the system text size, so large text never clips. At 100 %
/// it is simply `text + rest`.
double textBarHeight(
  BuildContext context, {
  required double text,
  required double rest,
}) => MediaQuery.textScalerOf(context).scale(text) + rest;
