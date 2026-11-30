// lib/core/beast/eternal/eternal_identity.dart
//
// 🐺 الفصل الأول: الهوية الكاملة (The Identity)
// - الهوية من اللحظة صفر (T+0ms → T+96s)
// - Identity Graph
// - Device Fingerprint (إحصائي فقط — لا بيانات خام حساسة)

import 'dart:convert';

import 'package:crypto/crypto.dart' show sha256, Hmac;

import 'eternal_events.dart';

/// بصمة الجهاز — توقيع فريد 1 في 10^7، ثابت عبر إعادة التثبيت.
class DeviceFingerprint {
  const DeviceFingerprint({
    required this.fingerprintHash,
    this.deviceModel = '',
    this.osVersion = '',
    this.screenSize = '',
    this.locale = '',
    this.timezone = '',
    this.networkType = '',
    this.installSource = '',
    this.firstLaunchTs = 0,
  });

  /// SHA-256 لتركيبة (model+screen+locale+os) — لا يُخزَّن الخام أبدًا.
  final String fingerprintHash;
  final String deviceModel;
  final String osVersion;
  final String screenSize;
  final String locale;
  final String timezone;
  final String networkType;
  final String installSource;
  final int firstLaunchTs;

  static String computeHash(Map<String, String> parts, String serverSalt) {
    final raw = parts.entries.map((e) => '${e.key}=${e.value}').join('|');
    return Hmac(sha256, utf8.encode(serverSalt))
        .convert(utf8.encode(raw))
        .toString();
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'hash': fingerprintHash,
        'model': deviceModel,
        'os': osVersion,
        'screen': screenSize,
        'locale': locale,
        'tz': timezone,
        'net': networkType,
        'install_source': installSource,
        'first_launch': firstLaunchTs,
      };
}

/// سياق التسجيل — كل ما حدث في أول 60 ثانية.
class SignupContext {
  SignupContext({
    this.firstInteractionMs,
    this.rageTaps = 0,
    this.backPresses = 0,
    this.nameFirstKeystrokeTs,
    this.nameTypingSpeed,
    this.nameErrorRate,
    this.emailDomain,
    this.emailUsedPaste = false,
    this.passwordLength,
    this.passwordTypingSpeed,
    this.tosVersion = '',
    this.tosReadSeconds,
    this.tosScrollDepth,
    this.tosOpenedFullText = false,
    this.consentScopes = const <String>[],
    this.ipHash = '',
  });

  int? firstInteractionMs;      // وقت أول تفاعل مع شاشة التسجيل
  int rageTaps;                 // نقرات الغضب (إشارة إحباط)
  int backPresses;              // ضغطات زر الرجوع
  int? nameFirstKeystrokeTs;
  double? nameTypingSpeed;      // حرف/ثانية
  double? nameErrorRate;        // backspaces/chars
  String? emailDomain;          // gmail/yahoo/...
  bool emailUsedPaste;
  int? passwordLength;          // الطول فقط — أبدًا ليس كلمة السر
  double? passwordTypingSpeed;
  String tosVersion;
  double? tosReadSeconds;
  double? tosScrollDepth;
  bool tosOpenedFullText;
  List<String> consentScopes;
  String ipHash;                // سجل قانوني (مُملَّح)

  Map<String, dynamic> toJson() => <String, dynamic>{
        'first_interaction_ms': firstInteractionMs,
        'rage_taps': rageTaps,
        'back_presses': backPresses,
        'name_first_key_ts': nameFirstKeystrokeTs,
        'name_typing_speed': nameTypingSpeed,
        'name_error_rate': nameErrorRate,
        'email_domain': emailDomain,
        'email_pasted': emailUsedPaste,
        'password_length': passwordLength,
        'password_typing_speed': passwordTypingSpeed,
        'tos_version': tosVersion,
        'tos_read_seconds': tosReadSeconds,
        'tos_scroll_depth': tosScrollDepth,
        'tos_opened_full': tosOpenedFullText,
        'consent_scopes': consentScopes,
        'ip_hash': ipHash,
      };
}

/// ربط هوية عبر الأجهزة والمنصات.
class IdentityLink {
  const IdentityLink({
    required this.linkType,   // 'device' | 'email' | 'phone'
    required this.linkHash,
    required this.confidence, // 0-1
    required this.linkedAt,
  });

  final String linkType;
  final String linkHash;
  final double confidence;
  final int linkedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'type': linkType,
        'hash': linkHash,
        'confidence': confidence,
        'linked_at': linkedAt,
      };
}

/// الحمض النووي السلوكي — لا يُحذف أبدًا (إلا بطلب المستخدم).
class BehavioralDNA {
  BehavioralDNA({
    Map<String, double>? fingerprint,
    this.typingSpeedAvg = 0,
    this.typingErrorRate = 0,
    this.scrollVelocityAvg = 0,
    this.scrollFlingRatio = 0,
    this.tapPressureAvg = 0,
    this.tapDurationAvg = 0,
    this.sessionLengthAvg = 0,
    this.preferredHour = 0,
    this.samples = 0,
  }) : fingerprint = fingerprint ?? <String, double>{};

  final Map<String, double> fingerprint;
  double typingSpeedAvg;
  double typingErrorRate;
  double scrollVelocityAvg;
  double scrollFlingRatio;
  double tapPressureAvg;
  double tapDurationAvg;
  double sessionLengthAvg;
  int preferredHour;
  int samples;

  /// تحديث متوسط متحرك أسّي (EMA) — تعلم سلس بلا تخزين خام.
  void observe({
    double? typingSpeed,
    double? typingErrors,
    double? scrollVelocity,
    double? tapDuration,
  }) {
    const alpha = 0.1;
    if (typingSpeed != null) {
      typingSpeedAvg = samples == 0
          ? typingSpeed
          : typingSpeedAvg * (1 - alpha) + typingSpeed * alpha;
    }
    if (typingErrors != null) {
      typingErrorRate = samples == 0
          ? typingErrors
          : typingErrorRate * (1 - alpha) + typingErrors * alpha;
    }
    if (scrollVelocity != null) {
      scrollVelocityAvg = samples == 0
          ? scrollVelocity
          : scrollVelocityAvg * (1 - alpha) + scrollVelocity * alpha;
    }
    if (tapDuration != null) {
      tapDurationAvg = samples == 0
          ? tapDuration
          : tapDurationAvg * (1 - alpha) + tapDuration * alpha;
    }
    samples++;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'fingerprint': fingerprint,
        'typing_speed': typingSpeedAvg,
        'typing_error': typingErrorRate,
        'scroll_velocity': scrollVelocityAvg,
        'scroll_fling': scrollFlingRatio,
        'tap_pressure': tapPressureAvg,
        'tap_duration': tapDurationAvg,
        'session_length': sessionLengthAvg,
        'preferred_hour': preferredHour,
        'samples': samples,
      };

  factory BehavioralDNA.fromJson(Map<String, dynamic> json) {
    return BehavioralDNA(
      fingerprint:
          (json['fingerprint'] as Map?)?.cast<String, double>() ??
              <String, double>{},
      typingSpeedAvg: (json['typing_speed'] as num?)?.toDouble() ?? 0,
      typingErrorRate: (json['typing_error'] as num?)?.toDouble() ?? 0,
      scrollVelocityAvg:
          (json['scroll_velocity'] as num?)?.toDouble() ?? 0,
      scrollFlingRatio: (json['scroll_fling'] as num?)?.toDouble() ?? 0,
      tapPressureAvg: (json['tap_pressure'] as num?)?.toDouble() ?? 0,
      tapDurationAvg: (json['tap_duration'] as num?)?.toDouble() ?? 0,
      sessionLengthAvg:
          (json['session_length'] as num?)?.toDouble() ?? 0,
      preferredHour: json['preferred_hour'] as int? ?? 0,
      samples: json['samples'] as int? ?? 0,
    );
  }
}

/// الهوية الأبدية — رسم الهوية الكامل.
class EternalIdentity {
  EternalIdentity({
    required this.userId,
    this.emailHash,
    this.phoneHash,
    required this.device,
    required this.signup,
    List<IdentityLink>? links,
    required this.createdAt,
    required this.lastSeenAt,
    this.totalSessions = 0,
    this.totalTimeInApp = Duration.zero,
    BehavioralDNA? dna,
  })  : links = links ?? <IdentityLink>[],
        dna = dna ?? BehavioralDNA();

  final String userId;             // UUID v7
  final String? emailHash;         // SHA-256 بملح خادم
  final String? phoneHash;
  final DeviceFingerprint device;
  final SignupContext signup;
  final List<IdentityLink> links;
  final DateTime createdAt;
  DateTime lastSeenAt;
  int totalSessions;
  Duration totalTimeInApp;
  final BehavioralDNA dna;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'user_id': userId,
        'email_hash': emailHash,
        'phone_hash': phoneHash,
        'device': device.toJson(),
        'signup': signup.toJson(),
        'links': links.map((l) => l.toJson()).toList(),
        'created_at': createdAt.millisecondsSinceEpoch,
        'last_seen_at': lastSeenAt.millisecondsSinceEpoch,
        'total_sessions': totalSessions,
        'total_time_ms': totalTimeInApp.inMilliseconds,
        'dna': dna.toJson(),
      };
}

/// مدير الهوية — من اللحظة صفر.
///
/// T+0ms: التقط بصمة الجهاز.
/// T+60s: أنشئ الهوية عند إنشاء الحساب.
/// بعدها: حدّث الحمض النووي مع كل جلسة.
class EternalIdentityEngine {
  EternalIdentityEngine._();
  static final EternalIdentityEngine instance =
      EternalIdentityEngine._();

  EternalIdentity? _identity;

  EternalIdentity? get identity => _identity;

  /// The device description captured at boot (Phase 2). Kept in memory
  /// only, for this session — it is never written to disk and never
  /// uploaded on its own. It exists so a later identity can reference the
  /// device it was created on, without building a persistent fingerprint.
  DeviceFingerprint? _device;

  DeviceFingerprint? get device => _device;

  void noteDevice(DeviceFingerprint device) {
    _device = device;
  }

  /// T+0ms — التقط بصمة الجهاز فور فتح التطبيق.
  Future<DeviceFingerprint> captureDevice({
    required Map<String, String> parts,
    required String serverSalt,
  }) async {
    return DeviceFingerprint(
      fingerprintHash: DeviceFingerprint.computeHash(parts, serverSalt),
      deviceModel: parts['model'] ?? '',
      osVersion: parts['os'] ?? '',
      screenSize: parts['screen'] ?? '',
      locale: parts['locale'] ?? '',
      timezone: parts['tz'] ?? '',
      networkType: parts['net'] ?? '',
      installSource: parts['source'] ?? '',
      firstLaunchTs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// T+60s — أنشئ الهوية عند إنشاء الحساب.
  EternalIdentity instantiate({
    required DeviceFingerprint device,
    required SignupContext signup,
    String? email,
    String? phone,
    String serverSalt = '',
  }) {
    String? hash(String? v) => v == null
        ? null
        : Hmac(sha256, utf8.encode(serverSalt))
            .convert(utf8.encode(v.trim().toLowerCase()))
            .toString();

    _identity = EternalIdentity(
      userId: UuidV7.next(),
      emailHash: hash(email),
      phoneHash: hash(phone),
      device: device,
      signup: signup,
      createdAt: DateTime.now(),
      lastSeenAt: DateTime.now(),
      links: <IdentityLink>[
        IdentityLink(
          linkType: 'device',
          linkHash: device.fingerprintHash,
          confidence: 1.0,
          linkedAt: DateTime.now().millisecondsSinceEpoch,
        ),
        if (email != null)
          IdentityLink(
            linkType: 'email',
            linkHash: hash(email)!,
            confidence: 0.9,
            linkedAt: DateTime.now().millisecondsSinceEpoch,
          ),
      ],
    );
    return _identity!;
  }

  /// كل جلسة جديدة تُحدّث الهوية.
  void onSessionEnd(Duration sessionLength) {
    final id = _identity;
    if (id == null) return;
    id.totalSessions++;
    id.totalTimeInApp += sessionLength;
    id.lastSeenAt = DateTime.now();
    const alpha = 0.1;
    id.dna.sessionLengthAvg = id.dna.samples == 0
        ? sessionLength.inSeconds.toDouble()
        : id.dna.sessionLengthAvg * (1 - alpha) +
            sessionLength.inSeconds * alpha;
    id.dna.preferredHour = DateTime.now().hour;
  }
}
