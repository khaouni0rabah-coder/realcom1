// lib/core/beast/eternal/eternal_events.dart
//
// 🐺 الفصل الثاني: التقاط كل شيء (The Capture)
// نموذج الحدث الكامل + كل أنواع الميكرو-أحداث.
//
// القاعدة الذهبية من الوثيقة: "لا نرسل الحرف نفسه — نرسل فقط إحصاءات".

import 'dart:convert';

/// كل نوع حدث يمكن أن يلتقطه الوحش.
enum EternalEventType {
  // ═══ الميكرو-أحداث: كل حرف ═══
  keyDown, keyUp, keyHold,
  autocorrect, autocomplete, predictiveText,
  pasteEvent, cutEvent, copyEvent, undoEvent,

  // ═══ كل نقرة ═══
  tapDown, tapUp, tapCancel, doubleTap, tripleTap,
  longPressStart, longPressEnd, longPressCancel,
  forceTouch, hapticFeedback,

  // ═══ كل حركة ═══
  dragStart, dragUpdate, dragEnd, dragCancel,
  scrollStart, scrollUpdate, scrollEnd, scrollVelocity,
  pinchStart, pinchUpdate, pinchEnd,
  rotationStart, rotationUpdate, rotationEnd,

  // ═══ كل تركيز ═══
  fieldFocus, fieldBlur, fieldFilled, fieldCleared,
  formStart, formSubmit, formAbandon,

  // ═══ أحداث المحتوى ═══
  impression, visibility50, visibility100, fullyVisible,
  open, close, expand, collapse, preview,
  dwell, pause, resume, rewind, fastForward,
  like, unlike, save, unsave, share, report,

  // ═══ أحداث الجلسة ═══
  sessionStart, sessionResume, sessionEnd, sessionTimeout,
  screenEnter, screenExit, screenBackground, screenForeground,
  idle1s, idle5s, idle30s, idle1m, idle5m, idle30m,

  // ═══ أحداث الجهاز ═══
  networkChange, batteryLow, batteryCritical, chargingStart,
  thermalHigh, thermalCritical, memoryWarning, memoryCritical,
  orientationChange, accessibilityChange, localeChange,

  // ═══ أحداث الأداء ═══
  frameDropped, frameJank, anrDetected, crashDetected,
  slowQuery, timeoutEvent, retryEvent,

  // ═══ أحداث السياق ═══
  appForeground, appBackground, appInactive,
  notificationReceived, notificationOpened, notificationDismissed,
  deepLinkOpened, universalLinkOpened,

  // ═══ أحداث مخصصة ═══
  businessEvent, customEvent, milestoneReached,
}

/// جودة الحدث: كامل / جزئي / منخفض (عند ضعف الموارد).
enum EventQuality { full, partial, degraded }

/// حدث أبدي كامل — يُخزَّن للأبد، لا يُحذف، لا يُنسى.
class EternalEvent {
  EternalEvent({
    required this.eventId,
    required this.userId,
    required this.sessionId,
    this.parentEventId,
    required this.type,
    this.subtype = '',
    required this.deviceTimestamp,
    this.serverTimestamp,
    this.monotonicTimestamp,
    this.timeSinceSession,
    this.payload = const <String, dynamic>{},
    this.context = const <String, dynamic>{},
    this.quality = EventQuality.full,
    this.priority = 1,
    this.flags = const <String>[],
    this.encryptedPayload,
    this.signature,
  });

  final String eventId;            // UUID v7 (time-ordered)
  final String userId;
  final String sessionId;
  final String? parentEventId;     // للتسلسل السببي

  final EternalEventType type;
  final String subtype;

  final int deviceTimestamp;       // ms since epoch
  final int? serverTimestamp;
  final int? monotonicTimestamp;   // عالي الدقة
  final Duration? timeSinceSession;

  final Map<String, dynamic> payload;
  final Map<String, dynamic> context;

  final EventQuality quality;
  final int priority;              // 0-3 (3 = عاجل)
  final List<String> flags;        // tracked, sampled, sensitive

  final String? encryptedPayload;  // للبيانات الحساسة
  final String? signature;         // HMAC للتحقق

  bool get isSensitive => flags.contains('sensitive');

  Map<String, dynamic> toJson() => <String, dynamic>{
        'event_id': eventId,
        'user_id': userId,
        'session_id': sessionId,
        'parent_event_id': parentEventId,
        'event_type': type.name,
        'subtype': subtype,
        'device_ts': deviceTimestamp,
        'server_ts': serverTimestamp,
        'mono_ts': monotonicTimestamp,
        'since_session_ms': timeSinceSession?.inMilliseconds,
        'payload': payload,
        'context': context,
        'quality': quality.name,
        'priority': priority,
        'flags': flags,
      };

  factory EternalEvent.fromJson(Map<String, dynamic> json) {
    return EternalEvent(
      eventId: json['event_id'] as String,
      userId: json['user_id'] as String,
      sessionId: json['session_id'] as String,
      parentEventId: json['parent_event_id'] as String?,
      type: EternalEventType.values.firstWhere(
        (t) => t.name == json['event_type'],
        orElse: () => EternalEventType.customEvent,
      ),
      subtype: json['subtype'] as String? ?? '',
      deviceTimestamp: json['device_ts'] as int,
      serverTimestamp: json['server_ts'] as int?,
      monotonicTimestamp: json['mono_ts'] as int?,
      timeSinceSession: json['since_session_ms'] == null
          ? null
          : Duration(milliseconds: json['since_session_ms'] as int),
      payload: json['payload'] is String
          ? jsonDecode(json['payload'] as String) as Map<String, dynamic>
          : (json['payload'] as Map<String, dynamic>? ?? const {}),
      context: json['context'] is String
          ? jsonDecode(json['context'] as String) as Map<String, dynamic>
          : (json['context'] as Map<String, dynamic>? ?? const {}),
      quality: EventQuality.values.firstWhere(
        (q) => q.name == json['quality'],
        orElse: () => EventQuality.full,
      ),
      priority: json['priority'] as int? ?? 1,
      flags: json['flags'] is String
          ? (jsonDecode(json['flags'] as String) as List).cast<String>()
          : (json['flags'] as List?)?.cast<String>() ?? const [],
    );
  }
}

/// مولّد UUID v7 مبسّط (time-ordered) — بدون حزم خارجية.
class UuidV7 {
  static int _counter = 0;

  static String next() {
    final ms = DateTime.now().millisecondsSinceEpoch;
    _counter = (_counter + 1) & 0xFFFFF;
    final rand = DateTime.now().microsecondsSinceEpoch % 0xFFFFFF;
    final hex = (String s, int w) => s.padLeft(w, '0');
    return '${hex(ms.toRadixString(16), 12)}'
        '-7${hex(_counter.toRadixString(16), 5).substring(1)}'
        '-a${hex(rand.toRadixString(16), 6).substring(1)}'
        '-${hex((rand * 2654435761 % 0xFFFFFFFF).toInt().toRadixString(16), 8)}';
  }
}
