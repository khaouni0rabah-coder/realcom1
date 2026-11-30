// lib/core/beast/eternal/eternal_transport.dart
//
// 🐺 الفصل الرابع: النقل الفائق (The Transport)
// خط أنابيب: Encrypt → Compress → Sign → Batch → Upload → ACK
// الدفعة الذكية تتكيف مع: الشبكة، البطارية، الشحن، وقت الليل، الأهمية.

import 'dart:async';
import 'dart:convert';
import 'dart:io' show gzip;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:http/http.dart' as http;

import 'eternal_memory.dart';
import 'eternal_privacy.dart';

/// حالة البطارية والشحن (يُغذّى من طبقة المنصة).
class PowerState {
  int batteryLevel = 100;
  bool isCharging = true;
}

/// مرسل الدفعات الذكي.
class IntelligentBatchSender {
  IntelligentBatchSender({
    required this.endpoint,
    required this.signer,
    // Phase 4: the user whose events this sender may upload. The
    // sender must never upload another user's rows (see
    // EternalMemoryEngine.pendingUpload, which filters by this id).
    this.userId = 'anonymous',
    PowerState? power,
  }) : power = power ?? PowerState();

  final Uri endpoint;
  final EternalEventSigner signer;
  final String userId;
  final PowerState power;

  Timer? _flushTimer;
  bool _sending = false;
  bool _running = false;
  int _consecutiveFailures = 0;

  /// True while the background flush loop is armed. [stop] clears it.
  bool get isRunning => _running;

  final _memory = EternalMemoryEngine.instance;

  /// حجم الدفعة يتكيف مع البيئة.
  Future<int> _calculateBatchSize() async {
    var size = 100;

    // connectivity_plus 5.x returns a LIST of results.
    final results = await Connectivity().checkConnectivity();
    final isWifi = results.contains(ConnectivityResult.wifi);

    if (isWifi) size = 500;
    if (power.batteryLevel < 20) size = size ~/ 2;
    if (isWifi && power.isCharging) size = 1000;

    // ساعات الليل → أصغر (احترام المستخدم)
    final hour = DateTime.now().hour;
    if (hour >= 1 && hour <= 5) size = size ~/ 3;

    return size;
  }

  /// جدولة الإرسال تتكيف مع الضغط.
  Future<Duration> _nextFlush() async {
    final pending =
        await _memory.pendingUpload(userId: userId, limit: 1);
    if (pending.isEmpty) return const Duration(minutes: 5);

    final count =
        (await _memory.pendingUpload(userId: userId, limit: 501)).length;
    if (count > 500) return const Duration(seconds: 3);  // عاجل
    if (count > 100) return const Duration(seconds: 12); // عادي
    return const Duration(seconds: 30);                  // مرتاح
  }

  /// ابدأ حلقة الإرسال الخلفية.
  ///
  /// Silently refuses to start when the endpoint has no scheme/host:
  /// a sender built without a real server must never attempt a call.
  void start() {
    if (endpoint.scheme.isEmpty || endpoint.host.isEmpty) return;
    _running = true;
    _flushTimer?.cancel();
    _scheduleNext();
  }

  void stop() {
    _running = false;
    _flushTimer?.cancel();
    _flushTimer = null;
  }

  /// Stop the loop permanently (same as [stop]; kept for symmetry with
  /// other long-lived Beast components).
  void dispose() => stop();

  Future<void> _scheduleNext() async {
    // A stop() issued while a flush was in flight must not resurrect
    // the loop: the timer callback below re-enters here.
    if (!_running) return;
    final delay = await _nextFlush();
    if (!_running) return;
    _flushTimer = Timer(delay, () async {
      await flush();
      _scheduleNext();
    });
  }

  /// إرسال دفعة واحدة الآن.
  ///
  /// No-op unless the loop was started via [start] and the endpoint is
  /// a real URL — this keeps a stray direct call from ever uploading
  /// while consent is off or no server is configured.
  Future<void> flush() async {
    if (!_running || _sending) return;
    if (endpoint.scheme.isEmpty || endpoint.host.isEmpty) return;
    _sending = true;
    try {
      final batchSize = await _calculateBatchSize();
      final rows =
          await _memory.pendingUpload(userId: userId, limit: batchSize);
      if (rows.isEmpty) return;

      final events = rows
          .map((r) => <String, dynamic>{
                'event_id': r['event_id'],
                'user_id': r['user_id'],
                'session_id': r['session_id'],
                'event_type': r['event_type'],
                'subtype': r['subtype'],
                'device_ts': r['device_ts'],
                'payload': jsonDecode(r['payload'] as String),
                'priority': r['priority'],
              })
          .toList();

      // Phase 4: the signature must cover the actual event content.
      // The old code signed {'count': events.length} only, so a
      // tampered batch (events swapped, edited, or dropped) would
      // still verify. The signed body is now exactly the body that
      // is sent (events + client_ts); the server verifies by
      // re-encoding those same fields in the same insertion order
      // (Dart maps preserve insertion order) and checking the HMAC.
      // Nonce + timestamp inside the signature still prevent replays.
      final signedBody = <String, dynamic>{
        'events': events,
        'client_ts': DateTime.now().millisecondsSinceEpoch,
      };
      final envelope = <String, dynamic>{
        ...signedBody,
        'signature_meta': signer.sign(signedBody),
      };

      final response = await http
          .post(
            endpoint,
            headers: const <String, String>{
              'Content-Type': 'application/json',
              'Content-Encoding': 'gzip',
            },
            body: gzipEncode(jsonEncode(envelope)),
          )
          .timeout(const Duration(seconds: 20));

      if (response.statusCode == 200) {
        await _memory.markUploaded(
          rows.map((r) => r['event_id'] as String).toList(),
        );
        _consecutiveFailures = 0;
      } else {
        _consecutiveFailures++;
        // exponential backoff: نأخّر الدورة التالية
        await Future<void>.delayed(
          Duration(seconds: min(300, 1 << _consecutiveFailures.clamp(0, 8))),
        );
      }
    } catch (_) {
      // الشبكة غائبة؟ لا مشكلة — الأحداث باقية في SQLite (لا نسيان).
      _consecutiveFailures++;
    } finally {
      _sending = false;
    }
  }

  List<int> gzipEncode(String data) => gzip.encode(utf8.encode(data));

  int min(int a, int b) => a < b ? a : b;
}
