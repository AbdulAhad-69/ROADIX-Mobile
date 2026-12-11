import 'package:flutter/material.dart';
import 'app_colors.dart';
import 'app_theme.dart';

/// Role-specific design tokens for the ROADIX Motorist Emergency Experience.
///
/// Aligned with SRS §2.3, §3.3.1, and NFR-08:
/// - Showroom Porcelain (`#F8FAFC`)
/// - Chassis Slate (`#0F172A`)
/// - Caliper Red (`#DC2626`)
/// - Minimum 48×48 dp interactive touch targets
@immutable
class MotoristThemeExtension extends ThemeExtension<MotoristThemeExtension> {
  const MotoristThemeExtension({
    required this.emergencyAccent,
    required this.emergencySurface,
    required this.emergencyBorder,
    required this.minTouchTarget,
  });

  final Color emergencyAccent;
  final Color emergencySurface;
  final Color emergencyBorder;
  final double minTouchTarget;

  static const MotoristThemeExtension defaults = MotoristThemeExtension(
    emergencyAccent: AppColors.caliperCrimson,
    emergencySurface: AppColors.crimsonLight,
    emergencyBorder: AppColors.crimsonBorder,
    minTouchTarget: 48.0,
  );

  @override
  MotoristThemeExtension copyWith({
    Color? emergencyAccent,
    Color? emergencySurface,
    Color? emergencyBorder,
    double? minTouchTarget,
  }) {
    return MotoristThemeExtension(
      emergencyAccent: emergencyAccent ?? this.emergencyAccent,
      emergencySurface: emergencySurface ?? this.emergencySurface,
      emergencyBorder: emergencyBorder ?? this.emergencyBorder,
      minTouchTarget: minTouchTarget ?? this.minTouchTarget,
    );
  }

  @override
  MotoristThemeExtension lerp(
    covariant ThemeExtension<MotoristThemeExtension>? other,
    double t,
  ) {
    if (other is! MotoristThemeExtension) return this;
    return MotoristThemeExtension(
      emergencyAccent:
          Color.lerp(emergencyAccent, other.emergencyAccent, t) ??
              emergencyAccent,
      emergencySurface:
          Color.lerp(emergencySurface, other.emergencySurface, t) ??
              emergencySurface,
      emergencyBorder:
          Color.lerp(emergencyBorder, other.emergencyBorder, t) ??
              emergencyBorder,
      minTouchTarget:
          minTouchTarget + (other.minTouchTarget - minTouchTarget) * t,
    );
  }
}

/// Dedicated Material 3 theme contract for the ROADIX Motorist Experience.
class MotoristTheme {
  const MotoristTheme._();

  static ThemeData get light {
    final base = AppTheme.light;
    return base.copyWith(
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: base.outlinedButtonTheme.style?.copyWith(
          minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: base.textButtonTheme.style?.copyWith(
          minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
        ),
      ),
      extensions: const <ThemeExtension<dynamic>>[
        MotoristThemeExtension.defaults,
      ],
    );
  }
}
