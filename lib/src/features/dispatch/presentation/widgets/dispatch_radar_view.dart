import 'package:flutter/material.dart';
import '../../../../app/theme/app_colors.dart';

/// Animated sonar pulse radar visualizing expanding dispatch search radius (5/10/15 km).
class DispatchRadarCanvas extends StatelessWidget {
  final Animation<double> sonarAnimation;
  final double searchRadiusKm;

  const DispatchRadarCanvas({
    super.key,
    required this.sonarAnimation,
    required this.searchRadiusKm,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 250,
      height: 250,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: 240,
            height: 240,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: searchRadiusKm >= 15.0
                    ? AppColors.caliperCrimson.withAlpha(90)
                    : AppColors.slateBorder,
                width: 1.5,
              ),
              color: searchRadiusKm >= 15.0
                  ? AppColors.crimsonLight.withAlpha(30)
                  : Colors.transparent,
            ),
          ),
          const Positioned(
            top: 6,
            child: Text(
              '15 KM',
              style: TextStyle(
                color: AppColors.slateMuted,
                fontSize: 8.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.5,
              ),
            ),
          ),
          Container(
            width: 175,
            height: 175,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: searchRadiusKm >= 10.0
                    ? AppColors.caliperCrimson.withAlpha(120)
                    : AppColors.slateBorder,
                width: 1.5,
              ),
              color: searchRadiusKm >= 10.0
                  ? AppColors.crimsonLight.withAlpha(50)
                  : Colors.transparent,
            ),
          ),
          const Positioned(
            top: 40,
            child: Text(
              '10 KM',
              style: TextStyle(
                color: AppColors.slateMuted,
                fontSize: 8.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.5,
              ),
            ),
          ),
          Container(
            width: 110,
            height: 110,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: AppColors.caliperCrimson.withAlpha(160),
                width: 1.5,
              ),
              color: AppColors.crimsonLight.withAlpha(80),
            ),
          ),
          const Positioned(
            top: 72,
            child: Text(
              '5 KM',
              style: TextStyle(
                color: AppColors.slateMuted,
                fontSize: 8,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.5,
              ),
            ),
          ),
          AnimatedBuilder(
            animation: sonarAnimation,
            builder: (context, child) {
              final double maxSpan = (searchRadiusKm <= 5.0)
                  ? 110.0
                  : ((searchRadiusKm <= 10.0) ? 175.0 : 240.0);
              final double currentSpan =
                  50.0 + (sonarAnimation.value * (maxSpan - 50.0));
              final double alphaVal =
                  ((1.0 - sonarAnimation.value) * 220).clamp(0, 255);
              return Container(
                width: currentSpan,
                height: currentSpan,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: AppColors.caliperCrimson.withAlpha(alphaVal.round()),
                    width: 2.0,
                  ),
                ),
              );
            },
          ),
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: const RadialGradient(
                colors: [
                  Color(0xFFEF4444),
                  AppColors.caliperCrimson,
                  Color(0xFF991B1B),
                ],
              ),
              boxShadow: [
                BoxShadow(
                  color: AppColors.caliperCrimson.withAlpha(120),
                  blurRadius: 16,
                  spreadRadius: 2,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: const Icon(Icons.radar, color: Colors.white, size: 26),
          ),
          Positioned(
            bottom: 92,
            right: 92,
            child: Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: AppColors.emeraldGps,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.emeraldGps.withAlpha(140),
                    blurRadius: 6,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
