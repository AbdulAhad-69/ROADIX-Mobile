import 'package:flutter/material.dart';
import '../theme/mechanic_theme.dart';

/// Dedicated application shell for the ROADIX Mechanic experience.
///
/// Injects [MechanicTheme.dark] (Deep Asphalt / Steel Border / Hazard Amber)
/// so Mechanic workflows (duty dispatch console, KYC verification, workshop
/// editor, GPS telemetry, quotations, earnings/history) operate in a distinct
/// professional environment isolated from Motorist navigation and screens.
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
