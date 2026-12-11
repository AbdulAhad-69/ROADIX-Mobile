import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'config/app_config.dart';
import 'router/app_router.dart';
import 'theme/motorist_theme.dart';

/// Root application widget configuring base [MotoristTheme] and role-isolated [GoRouter].
class RoadixApp extends ConsumerWidget {
  const RoadixApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(appRouterProvider);

    return MaterialApp.router(
      title: AppConfig.appTitle,
      debugShowCheckedModeBanner: false,
      routerConfig: router,
      theme: MotoristTheme.light,
    );
  }
}
