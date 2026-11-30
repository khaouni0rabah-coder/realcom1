// lib/screens/beast/beast_control_screen.dart
//
// 🐺 الفصل السادس: التحكم الكامل (The Control)
// SEE • EDIT • DELETE • PAUSE • TUNE • EXPORT
// "القوة الكاملة ≠ التجاوز. كل تتبع له مبرر. كل شيء يمكن حذفه."

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/beast/beast.dart';
import '../../core/beast/beast_user_session.dart';
import '../../core/beast/eternal/eternal.dart';

class BeastControlScreen extends StatefulWidget {
  const BeastControlScreen({super.key, required this.userId});

  final String userId;

  @override
  State<BeastControlScreen> createState() => _BeastControlScreenState();
}

class _BeastControlScreenState extends State<BeastControlScreen> {
  final _memory = EternalMemoryEngine.instance;
  final _consent = BeastConsentService.instance;
  final _pause = TrackingPauseService.instance;

  List<Map<String, Object?>> _interests = const [];
  int _eventsLastHour = 0;
  ConsentState? _consentState;
  bool _loading = true;

  // Phase 2: live "now" snapshot for the SEE section.
  String _currentScreen = 'unknown';
  String? _sessionId;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final interests = await _memory.topInterests(widget.userId);
    final count = await _memory.eventsLastHour(widget.userId);
    final consent = await _consent.load();
    if (mounted) {
      setState(() {
        _interests = interests;
        _eventsLastHour = count;
        _consentState = consent;
        _currentScreen = EternalTracker.instance.currentScreen;
        _sessionId = _memory.currentSessionId;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('🐺 ذاكرتك — تحكمك')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                // ═══ 🔍 SEE: الآن ═══
                _section(theme, 'الآن', [
                  _row('الشاشة الحالية', _currentScreen),
                  _row(
                    'الجلسة الحالية',
                    _sessionId == null
                        ? 'لا جلسة'
                        : _sessionId!.length > 13
                            ? '${_sessionId!.substring(0, 13)}…'
                            : _sessionId!,
                  ),
                  _row(
                    'حالة التتبع',
                    _pause.isPaused
                        ? 'متوقف مؤقتًا'
                        : _consent.allowsTracking
                            ? 'مفعّل'
                            : 'متوقف (لا موافقة)',
                  ),
                  _row('الأحداث في آخر ساعة', '$_eventsLastHour حدث'),
                  _row('الأحداث في الذاكرة اللحظية',
                      '${_memory.instantEvents.length} حدث'),
                  _row('ميزانية الخصوصية المتبقية',
                      LocalDifferentialPrivacy.instance.budgetRemaining
                          .toStringAsFixed(1)),
                ]),
                const SizedBox(height: 16),

                // ═══ 🔍 SEE: ما تعلمناه عنك ═══
                _section(theme, 'أهم اهتماماتك', [
                  if (_interests.isEmpty)
                    const Text('لا بيانات بعد — الوحش ما زال يتعرف عليك 🐺'),
                  for (final i in _interests.take(10))
                    _interestRow(i),
                ]),
                const SizedBox(height: 16),

                // ═══ ⚙️ TUNE: نطاقات الموافقة ═══
                _section(theme, 'نطاقات الموافقة', [
                  const Text(
                    'التوصيات الذكية تتعلم محليًا؛ تفعيلها مع «تحسين التجربة» يسمح بمزامنة إشارات التعلم وطلب توصيات من خادم هذا البناء. تسجيل الأحداث العامة يحتاج «تحسين التجربة» فقط. الموقع والإعلانات والإشعارات المستقلة غير موصولة هنا.',
                  ),
                  const SizedBox(height: 8),
                  for (final scope in ConsentScope.values)
                    SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(_scopeLabel(scope)),
                      subtitle: _isSupportedScope(scope)
                          ? null
                          : const Text('غير موصول في هذه النسخة'),
                      value: _isSupportedScope(scope) &&
                          (_consentState?.isGranted(scope) ?? false),
                      onChanged: _isSupportedScope(scope) ? (v) async {
                        await _consent.setScope(scope, v);
                        await BeastUserSession.instance.refreshConsent();
                        await _reload();
                      } : null,
                    ),
                ]),
                const SizedBox(height: 16),

                // ═══ 🔒 PAUSE ═══
                _section(theme, 'إيقاف مؤقت', [
                  Wrap(spacing: 8, children: [
                    OutlinedButton(
                      onPressed: () => _pauseFor(const Duration(hours: 1)),
                      child: const Text('ساعة'),
                    ),
                    OutlinedButton(
                      onPressed: () => _pauseFor(const Duration(days: 1)),
                      child: const Text('يوم'),
                    ),
                    OutlinedButton(
                      onPressed: _pauseIndefinitely,
                      child: const Text('حتى أعود'),
                    ),
                    if (_pause.isPaused)
                      FilledButton(
                        onPressed: () async {
                          await _pause.resume();
                          await BeastUserSession.instance.refreshConsent();
                          await _reload();
                        },
                        child: const Text('استئناف الآن'),
                      ),
                  ]),
                ]),
                const SizedBox(height: 16),

                // ═══ 🎁 EXPORT ═══
                _section(theme, 'خذ بياناتك معك', [
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.download),
                    label: const Text('تصدير JSON كامل (GDPR)'),
                    onPressed: () async {
                      final data = await _exportData();
                      if (!context.mounted) return;
                      showDialog(
                        context: context,
                        routeSettings: const RouteSettings(name: 'BeastExportDialog'),
                        builder: (c) => AlertDialog(
                          title: const Text('بياناتك'),
                          content: SingleChildScrollView(
                            child: Text(
                              const JsonEncoder.withIndent('  ').convert(data),
                              style: const TextStyle(
                                  fontFamily: 'monospace', fontSize: 10),
                            ),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(c),
                              child: const Text('إغلاق'),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.copy),
                    label: const Text('نسخ JSON إلى الحافظة'),
                    onPressed: () => _copyExportToClipboard(context),
                  ),
                ]),
                const SizedBox(height: 16),

                // ═══ 🗑️ DELETE ═══
                _section(theme, 'الحذف', [
                  OutlinedButton.icon(
                    icon: const Icon(Icons.logout),
                    label: const Text('مسح الجلسة الحالية وبدء جلسة جديدة'),
                    onPressed: _sessionId == null
                        ? null
                        : () async {
                            await _memory.deleteSession(_sessionId!);
                            await EternalBeast.instance.startFreshSession();
                            await _reload();
                          },
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.history),
                    label: const Text('مسح أحداث Eternal لآخر ساعة'),
                    onPressed: () async {
                      final now = DateTime.now().millisecondsSinceEpoch;
                      await _memory.deleteEventsInRange(
                        widget.userId,
                        now - const Duration(hours: 1).inMilliseconds,
                        now,
                      );
                      await _reload();
                    },
                  ),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                        backgroundColor: theme.colorScheme.error),
                    icon: const Icon(Icons.delete_forever),
                    label: const Text('مسح كل شيء — نهائيًا'),
                    onPressed: () => _confirmDeleteAll(context),
                  ),
                ]),
              ],
            ),
    );
  }

  Future<Map<String, dynamic>> _exportData() async {
    return <String, dynamic>{
      'eternal': await _memory.exportAll(widget.userId),
      'beast': await BeastUltimate().exportLocalData(),
    };
  }

  Future<void> _copyExportToClipboard(BuildContext context) async {
    final data = await _exportData();
    final json = const JsonEncoder.withIndent('  ').convert(data);
    await Clipboard.setData(ClipboardData(text: json));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('تم نسخ بياناتك JSON إلى الحافظة')),
    );
  }
  Future<void> _confirmDeleteAll(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      routeSettings: const RouteSettings(name: 'BeastDeleteAllDialog'),
      builder: (c) => AlertDialog(
        title: const Text('مسح كل شيء؟'),
        content: const Text(
            'سيُحذف كل ما يعرفه الوحش عنك، بما فيه الملف الأبدي. لا رجعة.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('تراجع')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('امسح كل شيء')),
        ],
      ),
    );
    if (ok == true) {
      await _memory.deleteEverything(widget.userId);
      await BeastUltimate().deleteAllLocalData();
      await EternalBeast.instance.startFreshSession();
      await _reload();
    }
  }

  Future<void> _pauseFor(Duration duration) async {
    await _pause.pauseFor(duration);
    await BeastUserSession.instance.refreshConsent();
    await _reload();
  }

  Future<void> _pauseIndefinitely() async {
    await _pause.pauseIndefinitely();
    await BeastUserSession.instance.refreshConsent();
    await _reload();
  }

  bool _isSupportedScope(ConsentScope scope) =>
      scope == ConsentScope.smartRecommendations ||
      scope == ConsentScope.experienceImprovement;

  String _scopeLabel(ConsentScope scope) {
    switch (scope) {
      case ConsentScope.smartRecommendations:
        return '✨ التوصيات الذكية';
      case ConsentScope.experienceImprovement:
        return '📊 تحسين التجربة';
      case ConsentScope.notifications:
        return '🔔 الإشعارات';
      case ConsentScope.location:
        return '📍 الموقع';
      case ConsentScope.personalizedAds:
        return '🎯 الإعلانات المخصصة';
    }
  }

  Widget _section(ThemeData theme, String title, List<Widget> children) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title,
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          ...children,
        ]),
      ),
    );
  }

  Widget _row(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(child: Text(label)),
          Text(value, style: const TextStyle(fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }

  /// Phase 2 — EDIT: one interest row with a delete button ("I am not
  /// interested in this"). Removing it also removes its influence on
  /// future recommendations, because the interest graph is rebuilt
  /// from the remaining rows.
  Widget _interestRow(Map<String, Object?> interest) {
    final type = '${interest['interest_type']}';
    final key = '${interest['interest_key']}';
    final weight = (interest['weight'] as num?)?.toDouble() ?? 0;
    final evidence = (interest['evidence_count'] as num?)?.toInt() ?? 0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: Text('$type: $key'),
          ),
          Text(
            '${weight.toStringAsFixed(2)} ($evidence دليل)',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          IconButton(
            tooltip: 'إزالة هذا الاهتمام',
            icon: const Icon(Icons.close, size: 18),
            onPressed: () async {
              await _memory.deleteInterest(widget.userId, type, key);
              await _reload();
            },
          ),
        ],
      ),
    );
  }
}
