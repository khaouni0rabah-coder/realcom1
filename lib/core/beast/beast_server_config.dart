// lib/core/beast/beast_server_config.dart

import 'beast.dart';

/// إعدادات اتصال الوحش بالخادم (Big Beast).
///
/// غيّر [serverUrl] إلى عنوان خادمك الفعلي.
/// الخادم يجب أن يوفّر نقاط النهاية:
/// - POST /v2/beast/events/batch     (استقبال دفعات الأحداث)
/// - POST /v2/beast/experience/batch (استقبال خبرات التعلم)
/// - GET  /v2/beast/model            (تحديثات النموذج)
/// - POST /v2/beast/recommend        (توصيات الخادم)
///
/// إذا بقي العنوان فارغًا أو تعذر الوصول للخادم،
/// يستمر الوحش بالعمل محليًا بالكامل بدون أي عطل.
class BeastServerConfig {
  BeastServerConfig._();

  /// Backend URL stays empty unless the deployment supplies a real endpoint.
  /// Example: --dart-define=BEAST_SERVER_URL=https://api.example.com
  static const String serverUrl = String.fromEnvironment(
    'BEAST_SERVER_URL',
    defaultValue: '',
  );

  /// هل الاتصال بالخادم مفعّل؟
  static bool get enabled =>
      Uri.tryParse(serverUrl)?.hasScheme == true && serverUrl.trim().isNotEmpty;

  /// يبني إعدادات Beast الافتراضية للتطبيق.
  static BeastConfig buildConfig() {
    return const BeastConfig(
      serverUrl: serverUrl,
      flushInterval: Duration(seconds: 12),
      batchSize: 100,
      privacy: BeastPrivacy.standard,
      autoRoutes: true,
      autoLifecycle: true,
      autoNetwork: false,
      autoPerformance: false,
      autoCrashTracking: false,
      autoTouchSummary: false,
      enableGzip: true,
    );
  }
}
