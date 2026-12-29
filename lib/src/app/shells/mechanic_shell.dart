import 'package:flutter/material.dart';
import '../theme/mechanic_theme.dart';

/// Dedicated application shell for the ROADIX Mechanic experience.
///
/// Injects [MechanicTheme.industrialLight] (Porcelain canvas with Deep Asphalt /
/// Hazard Amber accents and [MechanicThemeExtension] tokens) to match the
/// light-coded cards currently used in MechanicHomeScreen. Switch to
/// [MechanicTheme.dark] in Phase 12 once MechanicHomeScreen cards are migrated
/// off hardcoded light colors.
class MechanicShell extends StatelessWidget {
  const MechanicShell({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: MechanicTheme.industrialLight,
      child: child,
    );
  }
}
