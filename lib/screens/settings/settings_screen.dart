import 'package:flutter/material.dart';

import '../../core/auth/auth_session.dart';
import '../../core/beast/beast_tracker.dart';
import '../../core/beast/beast_user_session.dart';
import '../../core/beast/eternal/eternal_consent.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_radius.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_text_styles.dart';
import '../auth/account_switch_screen.dart';
import '../beast/beast_control_screen.dart';
import '../notifications/notifications_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({
    super.key,
  });

  Future<void> _logout(
    BuildContext context,
  ) async {
    final shouldLogout =
        await showDialog<bool>(
      context: context,
      routeSettings: const RouteSettings(name: 'LogoutConfirmDialog'),
      builder: (context) {
        return AlertDialog(
          title:
              const Text('تسجيل الخروج'),
          content:
              const Text(
            'هل تريد تسجيل الخروج من هذا الحساب؟',
          ),
          actions: [
            TextButton(
              onPressed: () =>
                  Navigator.pop(
                context,
                false,
              ),
              child:
                  const Text('إلغاء'),
            ),
            ElevatedButton(
              onPressed: () =>
                  Navigator.pop(
                context,
                true,
              ),
              child:
                  const Text('خروج'),
            ),
          ],
        );
      },
    );

    if (shouldLogout != true) {
      return;
    }

    // 🐺 تتبع الخروج قبل قطع الجلسة.
    final userId =
        AuthSession.instance.currentUser.id;

    await BeastTracker.instance.loggedOut(userId);

    AuthSession.instance.logout();
    await BeastUserSession.instance.reconcile();

    if (!context.mounted) {
      return;
    }

    // Remove settings from the navigation
    // stack. AuthGate in main.dart will now
    // display the account screen.
    Navigator.of(context)
        .popUntil(
      (route) => route.isFirst,
    );
  }

  Future<void> _switchAccount(
    BuildContext context,
  ) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        settings: const RouteSettings(name: 'AccountSwitchScreen'),
        builder: (_) =>
            const AccountSwitchScreen(),
      ),
    );
  }

  Widget _sectionTitle(
    String title,
  ) {
    return Padding(
      padding:
          const EdgeInsets.only(
        right: 4,
        bottom: 8,
      ),
      child: Text(
        title,
        style:
            AppTextStyles.caption
                .copyWith(
          color:
              AppColors.textSecondary,
          fontWeight:
              FontWeight.w600,
        ),
      ),
    );
  }

  Widget _settingTile({
    required IconData icon,
    required String title,
    String? subtitle,
    Color? iconColor,
    VoidCallback? onTap,
    Widget? trailing,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius:
          BorderRadius.circular(
        AppRadius.button,
      ),
      child: Container(
        constraints:
            const BoxConstraints(
          minHeight: 60,
        ),
        padding:
            const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 12,
        ),
        decoration:
            BoxDecoration(
          color:
              AppColors.surface,
          borderRadius:
              BorderRadius.circular(
            AppRadius.button,
          ),
          border:
              Border.all(
            color: AppColors
                .divider
                .withOpacity(
              0.60,
            ),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration:
                  BoxDecoration(
                shape:
                    BoxShape.circle,
                color:
                    (iconColor ??
                            AppColors
                                .textPrimary)
                        .withOpacity(
                  0.10,
                ),
              ),
              child: Icon(
                icon,
                size: 21,
                color:
                    iconColor ??
                        AppColors
                            .textPrimary,
              ),
            ),
            const SizedBox(
              width: 12,
            ),
            Expanded(
              child:
                  Column(
                crossAxisAlignment:
                    CrossAxisAlignment
                        .start,
                children: [
                  Text(
                    title,
                    style:
                        AppTextStyles
                            .bodyLarge,
                  ),
                  if (subtitle !=
                      null) ...[
                    const SizedBox(
                      height: 3,
                    ),
                    Text(
                      subtitle,
                      style:
                          AppTextStyles
                              .caption,
                    ),
                  ],
                ],
              ),
            ),
            trailing ??
                const Icon(
                  Icons
                      .chevron_left_rounded,
                  color:
                      AppColors
                          .textSecondary,
                ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(
    BuildContext context,
  ) {
    final user =
        AuthSession.instance
            .currentUser;

    return Scaffold(
      backgroundColor:
          AppColors.background,
      appBar: AppBar(
        title:
            const Text('الإعدادات'),
      ),
      body: SafeArea(
        child:
            ListView(
          padding:
              const EdgeInsets.fromLTRB(
            AppSpacing.x16,
            AppSpacing.x12,
            AppSpacing.x16,
            AppSpacing.x24,
          ),
          children: [
            _sectionTitle(
              'الحساب',
            ),

            _settingTile(
              icon:
                  Icons.person_outline_rounded,
              title:
                  'الحساب الحالي',
              subtitle:
                  '@${user.username}',
            ),

            const SizedBox(
              height: AppSpacing.x8,
            ),

            _settingTile(
              icon:
                  Icons.swap_horiz_rounded,
              title:
                  'تبديل الحساب',
              subtitle:
                  'تجريبي حاليًا',
              onTap: () =>
                  _switchAccount(
                context,
              ),
            ),

            const SizedBox(
              height: AppSpacing.x24,
            ),

            _sectionTitle(
              'التطبيق',
            ),

            _settingTile(
              icon:
                  Icons.notifications_outlined,
              title:
                  'الإشعارات',
              subtitle:
                  'عرض الإشعارات والتحديثات',
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    settings: const RouteSettings(name: 'NotificationsScreen'),
                    builder: (_) =>
                        const NotificationsScreen(),
                  ),
                );
              },
            ),

            const SizedBox(
              height: AppSpacing.x8,
            ),

            _settingTile(
              icon:
                  Icons.dark_mode_outlined,
              title:
                  'المظهر',
              subtitle:
                  'سنضيف System / Dark / Light هنا',
              onTap: () {},
            ),

            const SizedBox(
              height: AppSpacing.x24,
            ),

            _sectionTitle(
              'الخصوصية',
            ),

            const BeastPrivacyTile(),

            _settingTile(
              icon: Icons.tune_rounded,
              title: 'إدارة بيانات Beast',
              subtitle: 'الموافقة، الإيقاف، التصدير والحذف',
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    settings: const RouteSettings(
                      name: 'BeastControlScreen',
                    ),
                    builder: (_) => BeastControlScreen(
                      userId: AuthSession.instance.currentUser.id,
                    ),
                  ),
                );
              },
            ),

            const SizedBox(
              height: AppSpacing.x24,
            ),

            _sectionTitle(
              'الحساب والأمان',
            ),

            _settingTile(
              icon:
                  Icons.logout_rounded,
              title:
                  'تسجيل الخروج',
              subtitle:
                  'الخروج من الحساب الحالي',
              iconColor:
                  AppColors.error,
              onTap: () =>
                  _logout(context),
              trailing:
                  const Icon(
                Icons
                    .chevron_left_rounded,
                color:
                    AppColors.error,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 🐺 بطاقة التحكم بخصوصية الوحش (التوصيات والتعلم).
///
/// تعرض حالة الموافقة الحالية وتسمح بتفعيل التوصيات أو إيقاف النطاقات الفعالة.
class BeastPrivacyTile extends StatefulWidget {
  const BeastPrivacyTile({super.key});

  @override
  State<BeastPrivacyTile> createState() =>
      _BeastPrivacyTileState();
}

class _BeastPrivacyTileState
    extends State<BeastPrivacyTile> {
  final _session = BeastUserSession.instance;

  @override
  void initState() {
    super.initState();
    _session.addListener(_onChanged);
  }

  @override
  void dispose() {
    _session.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final consent = BeastConsentService.instance;
    final trackingAllowed = consent.allowsTracking;
    final recommendationsAllowed =
        consent.allows(ConsentScope.smartRecommendations);
    final trackingPaused = TrackingPauseService.instance.isPaused;

    final String statusText;
    final Color statusColor;

    if (trackingPaused) {
      statusText = 'التتبع متوقف مؤقتًا';
      statusColor = AppColors.textSecondary;
    } else if (recommendationsAllowed) {
      statusText = 'التوصيات الذكية مفعّلة — التعلم محلي';
      statusColor = AppColors.success;
    } else if (trackingAllowed) {
      statusText = 'قياس تحسين التجربة فقط — التخصيص متوقف';
      statusColor = AppColors.textSecondary;
    } else if (consent.hasConsented) {
      statusText = 'جمع السلوك متوقف';
      statusColor = AppColors.error;
    } else {
      statusText = 'لم توافق بعد — التتبع متوقف';
      statusColor = AppColors.textSecondary;
    }

    return Container(
      padding: const EdgeInsets.all(
        AppSpacing.x16,
      ),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius:
            BorderRadius.circular(
          AppRadius.card,
        ),
        border: Border.all(
          color: AppColors.divider,
        ),
      ),
      child: Column(
        crossAxisAlignment:
            CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons
                    .psychology_alt_outlined,
                color: statusColor,
              ),
              const SizedBox(
                width: AppSpacing.x8,
              ),
              Expanded(
                child: Text(
                  'التوصيات الذكية',
                  style:
                      AppTextStyles.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(
            height: AppSpacing.x8,
          ),
          Text(
            statusText,
            style:
                AppTextStyles.caption.copyWith(
              color: statusColor,
            ),
          ),
          const SizedBox(
            height: AppSpacing.x12,
          ),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () =>
                      _session.denyConsent(),
                  child: const Text('إيقاف الكل'),
                ),
              ),
              const SizedBox(
                width: AppSpacing.x8,
              ),
              Expanded(
                child: ElevatedButton(
                  onPressed: () =>
                      _session.grantConsent(),
                  child:
                      const Text('تفعيل'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
