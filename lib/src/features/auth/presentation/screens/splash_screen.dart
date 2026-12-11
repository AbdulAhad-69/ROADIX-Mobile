import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../core/network/supabase_service.dart';
import '../../../../app/router/app_routes.dart';
import '../../../../app/router/route_guards.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../mechanic/presentation/screens/mechanic_home_screen.dart';
import '../../../motorist_home/presentation/screens/emergency_home_screen.dart';
import 'account_status_screen.dart';
import 'login_screen.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _progressController;
  Timer? _navTimer;

  @override
  void initState() {
    super.initState();
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
      ),
    );

    _progressController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat();

    _navTimer = Timer(const Duration(milliseconds: 1600), _routeFromSplash);
  }

  Future<void> _routeFromSplash() async {
    if (!mounted) return;
    final db = SupabaseService();
    if (db.currentSession != null) {
      final ctx = await db.getAccountContext();
      if (!mounted) return;
      if (ctx == null || !ctx.canAccessMobileExperience) {
        navigateRoot(
          context,
          route: AppRoutes.accountStatus,
          fallbackWidget: AccountStatusScreen(accountContext: ctx),
        );
        return;
      }
      if (ctx.isActiveMechanic) {
        navigateRoot(
          context,
          route: AppRoutes.mechanic,
          fallbackWidget: const MechanicHomeScreen(),
        );
      } else {
        navigateRoot(
          context,
          route: AppRoutes.home,
          fallbackWidget: const EmergencyHomeScreen(),
        );
      }
      return;
    }

    navigateRoot(
      context,
      route: AppRoutes.login,
      fallbackWidget: const LoginScreen(),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _progressController.stop();
    }
  }

  @override
  void dispose() {
    _navTimer?.cancel();
    _progressController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.porcelainBg,
      body: SafeArea(
        child: Column(
          children: [
            const Spacer(flex: 3),
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Image.asset(
                    'assets/images/logo.png',
                    width: 96,
                    height: 76,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => const Icon(
                      Icons.alt_route,
                      color: AppColors.caliperCrimson,
                      size: 68,
                    ),
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'ROADIX',
                    style: TextStyle(
                      color: AppColors.chassisText,
                      fontSize: 32,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 2.5,
                      height: 1.0,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    "HELP WHEN THE ROAD DOESN'T.",
                    style: TextStyle(
                      color: AppColors.slateMuted,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 2.0,
                    ),
                  ),
                ],
              ),
            ),
            const Spacer(flex: 3),
            Padding(
              padding: const EdgeInsets.only(bottom: 32.0),
              child: Container(
                width: 112,
                height: 3,
                decoration: BoxDecoration(
                  color: AppColors.slateBorder,
                  borderRadius: BorderRadius.circular(2),
                ),
                clipBehavior: Clip.antiAlias,
                child: AnimatedBuilder(
                  animation: _progressController,
                  builder: (context, child) {
                    return FractionallySizedBox(
                      alignment: Alignment(
                        -1.0 + (_progressController.value * 2.0),
                        0.0,
                      ),
                      widthFactor: 0.35,
                      child: Container(
                        decoration: BoxDecoration(
                          color: AppColors.caliperCrimson,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
