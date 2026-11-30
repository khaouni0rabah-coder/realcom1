import 'package:flutter/material.dart';

import '../core/theme/app_colors.dart';
import '../core/theme/app_text_styles.dart';
import '../widgets/glass_button.dart';
import '../widgets/liquid_background.dart';
import '../widgets/liquid_glass_container.dart';
import 'local/local_players_screen.dart';
import 'online/online_app_shell.dart';
import 'settings/settings_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Stack(
        children: [
          const LiquidBackground(),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      LiquidGlassContainer(
                        child: Column(
                          children: [
                            const Icon(
                              Icons.casino_outlined,
                              size: 56,
                              color: AppColors.primary,
                            ),
                            const SizedBox(height: 16),
                            Text(
                              'عجلة الأسئلة',
                              style: AppTextStyles.displayLarge,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'أونلاين بالسحب، أو محلي مع الأصدقاء',
                              style: AppTextStyles.caption,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 32),
                      GlassButton(
                        text: 'التصفح الأونلاين',
                        icon: Icons.swipe_outlined,
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              settings: const RouteSettings(name: 'OnlineAppShell'),
                              builder: (_) => const OnlineAppShell(),
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 16),
                      GlassButton(
                        text: 'الوضع المحلي',
                        icon: Icons.people_outline,
                        isPrimary: false,
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              settings: const RouteSettings(name: 'LocalPlayersScreen'),
                              builder: (_) => const LocalPlayersScreen(),
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 16),
                      GlassButton(
                        text: 'الملف الشخصي',
                        icon: Icons.person_outline_rounded,
                        isPrimary: false,
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              settings: const RouteSettings(name: 'OnlineAppShell'),
                              builder: (_) => const OnlineAppShell(
                                initialIndex: 3,
                              ),
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 16),
                      GlassButton(
                        text: 'الإعدادات والخصوصية',
                        icon: Icons.settings_outlined,
                        isPrimary: false,
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              settings: const RouteSettings(name: 'SettingsScreen'),
                              builder: (_) => const SettingsScreen(),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
