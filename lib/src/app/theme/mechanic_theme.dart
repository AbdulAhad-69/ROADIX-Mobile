import 'package:flutter/material.dart';
import 'app_colors.dart';

/// Role-specific design tokens for the ROADIX Field Mechanic Industrial Theme.
///
/// Aligned with SRS §2.3, §3.3.1, and NFR-09:
/// - Deep Asphalt (`#1E293B`)
/// - Steel Border (`#334155`)
/// - Safety Hazard Amber (`#D97706`)
/// - WCAG AAA foreground contrast (>= 7.0:1) against the asphalt background
@immutable
class MechanicThemeExtension extends ThemeExtension<MechanicThemeExtension> {
  const MechanicThemeExtension({
    required this.asphaltBackground,
    required this.elevatedSurface,
    required this.steelBorder,
    required this.hazardAccent,
    required this.hazardTextOnAsphalt,
    required this.dutyActiveColor,
    required this.minTouchTarget,
  });

  final Color asphaltBackground;
  final Color elevatedSurface;
  final Color steelBorder;
  final Color hazardAccent;
  final Color hazardTextOnAsphalt;
  final Color dutyActiveColor;
  final double minTouchTarget;

  static const MechanicThemeExtension defaults = MechanicThemeExtension(
    asphaltBackground: AppColors.asphaltBg,
    elevatedSurface: AppColors.asphaltSurface,
    steelBorder: AppColors.steelBorder,
    hazardAccent: AppColors.hazardAmber,
    hazardTextOnAsphalt: AppColors.hazardAmberBright,
    dutyActiveColor: AppColors.emeraldGps,
    minTouchTarget: 52.0,
  );

  @override
  MechanicThemeExtension copyWith({
    Color? asphaltBackground,
    Color? elevatedSurface,
    Color? steelBorder,
    Color? hazardAccent,
    Color? hazardTextOnAsphalt,
    Color? dutyActiveColor,
    double? minTouchTarget,
  }) {
    return MechanicThemeExtension(
      asphaltBackground: asphaltBackground ?? this.asphaltBackground,
      elevatedSurface: elevatedSurface ?? this.elevatedSurface,
      steelBorder: steelBorder ?? this.steelBorder,
      hazardAccent: hazardAccent ?? this.hazardAccent,
      hazardTextOnAsphalt: hazardTextOnAsphalt ?? this.hazardTextOnAsphalt,
      dutyActiveColor: dutyActiveColor ?? this.dutyActiveColor,
      minTouchTarget: minTouchTarget ?? this.minTouchTarget,
    );
  }

  @override
  MechanicThemeExtension lerp(
    covariant ThemeExtension<MechanicThemeExtension>? other,
    double t,
  ) {
    if (other is! MechanicThemeExtension) return this;
    return MechanicThemeExtension(
      asphaltBackground:
          Color.lerp(asphaltBackground, other.asphaltBackground, t) ??
              asphaltBackground,
      elevatedSurface:
          Color.lerp(elevatedSurface, other.elevatedSurface, t) ??
              elevatedSurface,
      steelBorder:
          Color.lerp(steelBorder, other.steelBorder, t) ?? steelBorder,
      hazardAccent:
          Color.lerp(hazardAccent, other.hazardAccent, t) ?? hazardAccent,
      hazardTextOnAsphalt:
          Color.lerp(hazardTextOnAsphalt, other.hazardTextOnAsphalt, t) ??
              hazardTextOnAsphalt,
      dutyActiveColor:
          Color.lerp(dutyActiveColor, other.dutyActiveColor, t) ??
              dutyActiveColor,
      minTouchTarget:
          minTouchTarget + (other.minTouchTarget - minTouchTarget) * t,
    );
  }
}

/// Dedicated Material 3 theme contract for the ROADIX Mechanic Experience.
class MechanicTheme {
  const MechanicTheme._();

  /// Light-surface-compatible industrial Mechanic theme for existing Milestone 2
  /// workshop screens and sheets (preserves crisp dark-on-light contrast while
  /// attaching [MechanicThemeExtension] industrial tokens and Asphalt/Amber accents).
  static ThemeData get industrialLight => ThemeData(
        useMaterial3: true,
        brightness: Brightness.light,
        fontFamily: 'sans-serif',
        scaffoldBackgroundColor: AppColors.porcelainBg,
        colorScheme: const ColorScheme(
          brightness: Brightness.light,
          primary: AppColors.asphaltBg,
          onPrimary: AppColors.industrialTextPrimary,
          secondary: AppColors.hazardAmber,
          onSecondary: AppColors.cardWhite,
          surface: AppColors.cardWhite,
          onSurface: AppColors.chassisText,
          error: AppColors.caliperCrimson,
          onError: AppColors.cardWhite,
          outline: AppColors.slateBorder,
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.chassisText,
            side: const BorderSide(color: AppColors.asphaltBg, width: 1.4),
            minimumSize: const Size(48, 44),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            textStyle: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.asphaltBg,
            foregroundColor: AppColors.industrialTextPrimary,
            minimumSize: const Size(48, 48),
            elevation: 0,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            textStyle: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            foregroundColor: AppColors.asphaltBg,
            minimumSize: const Size(48, 44),
            textStyle: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        extensions: const <ThemeExtension<dynamic>>[
          MechanicThemeExtension.defaults,
        ],
      );

  static ThemeData get dark => ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        fontFamily: 'sans-serif',
        scaffoldBackgroundColor: AppColors.asphaltBg,
        colorScheme: const ColorScheme(
          brightness: Brightness.dark,
          primary: AppColors.hazardAmber,
          onPrimary: AppColors.chassisText,
          secondary: AppColors.hazardAmberBright,
          onSecondary: AppColors.chassisText,
          surface: AppColors.asphaltSurface,
          onSurface: AppColors.industrialTextPrimary,
          error: AppColors.caliperCrimson,
          onError: AppColors.industrialTextPrimary,
          outline: AppColors.steelBorder,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: AppColors.asphaltSurface,
          foregroundColor: AppColors.industrialTextPrimary,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          centerTitle: false,
          iconTheme: IconThemeData(color: AppColors.industrialTextPrimary),
          titleTextStyle: TextStyle(
            color: AppColors.industrialTextPrimary,
            fontSize: 17,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.2,
          ),
        ),
        cardTheme: CardThemeData(
          color: AppColors.asphaltSurface,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: AppColors.steelBorder),
          ),
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.hazardAmberBright,
            foregroundColor: AppColors.chassisText,
            disabledBackgroundColor: AppColors.steelBorder,
            disabledForegroundColor: AppColors.industrialTextSecondary,
            minimumSize: const Size(52, 52),
            elevation: 0,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            textStyle: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.4,
            ),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.industrialTextPrimary,
            side: const BorderSide(color: AppColors.steelBorder, width: 1.5),
            minimumSize: const Size(52, 48),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            textStyle: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            foregroundColor: AppColors.hazardAmberBright,
            minimumSize: const Size(48, 48),
            textStyle: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: AppColors.asphaltSurface,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: AppColors.steelBorder),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: AppColors.steelBorder),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide:
                const BorderSide(color: AppColors.hazardAmberBright, width: 1.5),
          ),
          labelStyle: const TextStyle(
            color: AppColors.industrialTextSecondary,
            fontSize: 13,
          ),
          hintStyle: const TextStyle(
            color: AppColors.industrialTextSecondary,
            fontSize: 13,
          ),
        ),
        dividerTheme: const DividerThemeData(
          color: AppColors.steelBorder,
          thickness: 1,
          space: 1,
        ),
        extensions: const <ThemeExtension<dynamic>>[
          MechanicThemeExtension.defaults,
        ],
      );
}
