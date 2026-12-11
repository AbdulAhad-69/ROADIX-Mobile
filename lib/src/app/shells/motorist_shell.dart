import 'package:flutter/material.dart';
import '../theme/motorist_theme.dart';

/// Dedicated application shell for the ROADIX Motorist experience.
///
/// Injects [MotoristTheme.light] so every Motorist route (emergency home, SOS,
/// triage wizard, dispatch tracking, activity, and profile) runs under the
/// Motorist Porcelain/Crimson emergency design system, isolated from the
/// Mechanic industrial experience.
class MotoristShell extends StatelessWidget {
  const MotoristShell({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: MotoristTheme.light,
      child: child,
    );
  }
}
