import 'package:flutter/material.dart';

import '../../core/auth/auth_session.dart';
import '../../core/beast/beast_server_config.dart';
import '../../core/beast/beast_tracker.dart';
import '../../core/beast/beast_user_session.dart';
import '../../core/beast/eternal/eternal.dart';

class BeastConsentGate extends StatefulWidget {
  const BeastConsentGate({
    required this.child,
    super.key,
  });

  final Widget child;

  @override
  State<BeastConsentGate> createState() => _BeastConsentGateState();
}

class _BeastConsentGateState extends State<BeastConsentGate> {
  final Map<ConsentScope, bool> _selected = <ConsentScope, bool>{
    for (final scope in ConsentScope.values) scope: false,
  };
  bool _loaded = false;
  bool _saving = false;
  bool _decided = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final consent = await BeastConsentService.instance.load();
    if (!mounted) return;
    setState(() {
      for (final scope in ConsentScope.values) {
        _selected[scope] =
            consent.consentedAt != null && consent.isGranted(scope);
      }
      _decided = consent.consentedAt != null;
      _loaded = true;
    });
  }

  Future<void> _save({required bool allowSelected}) async {
    if (_saving) return;
    setState(() => _saving = true);

    final state = ConsentState(
      scopes: <ConsentScope, bool>{
        for (final scope in ConsentScope.values)
          scope: allowSelected && (_selected[scope] ?? false),
      },
    );
    await BeastConsentService.instance.grant(state);

    final auth = AuthSession.instance;
    final userId = auth.isAuthenticated ? auth.currentUser.id : null;
    await EternalBeast.instance.refreshConsent(userId: userId);
    await BeastUserSession.instance.refreshConsent();

    if (!mounted) return;
    setState(() {
      _decided = true;
      _saving = false;
    });

    final homeScreen = auth.isAuthenticated ? 'HomeScreen' : 'AccountSwitchScreen';
    EternalTracker.instance.screenViewed(homeScreen);
    BeastTracker.instance.screenViewed(homeScreen);
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    if (_decided) return widget.child;

    final theme = Theme.of(context);
    final destinationNotice = BeastServerConfig.enabled
        ? 'لا تُرسل أحداث القياس العامة إلى الخادم إلا مع «تحسين التجربة». التوصيات وحدها تتعلم محلياً؛ وطلب توصيات الخادم ومزامنة إشارات التعلم يتطلبان أيضاً «التوصيات الذكية».'
        : 'لا يوجد خادم تحليل مهيّأ في هذه النسخة؛ تبقى الأحداث على الجهاز فقط.';
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: ListView(
              padding: const EdgeInsets.all(24),
              shrinkWrap: true,
              children: [
                Icon(
                  Icons.privacy_tip_outlined,
                  size: 52,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(height: 16),
                Text(
                  'اختيارات الخصوصية',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'اختر ما تسمح به لمنظومة Beast داخل WeLibre. لا يبدأ حفظ أحداث الاستخدام قبل اختيارك. يمكنك تعديل هذه الخيارات أو إيقاف التتبع لاحقًا من الإعدادات.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 20),
                _scopeTile(
                  theme,
                  ConsentScope.smartRecommendations,
                  'التوصيات الذكية',
                  'استخدام تفاعلات المحتوى محليًا لتحسين ترتيب التوصيات لهذا الحساب.',
                ),
                _scopeTile(
                  theme,
                  ConsentScope.experienceImprovement,
                  'تحسين التجربة وقياس التفاعل',
                  'تسجيل اسم الشاشة ونوع النقرة أو السحب ومدتهما بصورة مجمعة؛ لا تُحفظ إحداثيات اللمس أو النص المكتوب.',
                ),
                _scopeTile(
                  theme,
                  ConsentScope.notifications,
                  'تحليلات الإشعارات (غير موصولة)',
                  'لا يوجد تتبع مستقل للإشعارات في هذه النسخة؛ أي تفاعل عام يخضع لخيار تحسين التجربة.',
                  enabled: false,
                ),
                _scopeTile(
                  theme,
                  ConsentScope.location,
                  'الموقع',
                  'معطّل افتراضيًا، ولا يُجمع حاليًا بواسطة هذا الربط.',
                  enabled: false,
                ),
                _scopeTile(
                  theme,
                  ConsentScope.personalizedAds,
                  'الإعلانات المخصصة',
                  'معطّل افتراضيًا، ولا يوجد مزوّد إعلانات موصول حاليًا.',
                  enabled: false,
                ),
                const SizedBox(height: 12),
                Text(
                  'تُربط الأحداث بمعرّف الحساب المتاح داخل التطبيق وبمعرّف WeLibre. $destinationNotice',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: _saving ? null : () => _save(allowSelected: true),
                  child: _saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('حفظ اختياراتي والمتابعة'),
                ),
                TextButton(
                  onPressed: _saving ? null : () => _save(allowSelected: false),
                  child: const Text('المتابعة دون تفعيل التتبع'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _scopeTile(
    ThemeData theme,
    ConsentScope scope,
    String title,
    String description,
    {bool enabled = true}
  ) {
    return Card(
      child: SwitchListTile.adaptive(
        value: _selected[scope] ?? false,
        onChanged: _saving || !enabled
            ? null
            : (value) => setState(() => _selected[scope] = value),
        title: Text(title, style: theme.textTheme.titleSmall),
        subtitle: Text(description),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      ),
    );
  }
}
