// lib/core/beast/eternal/eternal_privacy.dart
//
// 🐺 الفصل السابع: الأمان الكامل (The Security)
// - Local Differential Privacy (Laplace mechanism)
// - ميزانية الخصوصية (Privacy Budget)
// - توقيع HMAC + Nonce ضد إعادة التشغيل
// - مفاتيح لكل مستخدم

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' as crypt;
import 'package:shared_preferences/shared_preferences.dart';

/// الخصوصية التفاضلية المحلية — نضيف ضوضاء قبل إرسال أي بيانات حساسة
/// بحيث لا يمكن استنتاج القيم الحقيقية أبدًا.
class LocalDifferentialPrivacy {
  LocalDifferentialPrivacy._();
  static final LocalDifferentialPrivacy instance =
      LocalDifferentialPrivacy._();

  final Random _random = Random.secure();

  /// الميزانية الكلية لكل مستخدم (epsilon budget).
  static const double maxBudget = 10.0;

  double _budgetUsed = 0;
  double get budgetUsed => _budgetUsed;
  double get budgetRemaining => maxBudget - _budgetUsed;

  /// عينة Laplace بمقياس = sensitivity / epsilon.
  double _laplaceSample(double scale) {
    final u = _random.nextDouble() - 0.5;
    return -scale * (u < 0 ? -1 : 1) * log(1 - 2 * u.abs());
  }

  /// هل يمكن صرف هذا القدر من ميزانية الخصوصية؟
  bool canSpend(double amount) => (_budgetUsed + amount) <= maxBudget;

  /// أرسل قيمة مجمّعة بضوضاء — يُستدعى قبل أي إرسال سحابي.
  ///
  /// [metric] اسم المقياس، [value] القيمة الحقيقية (لا تُرسل أبدًا)،
  /// [sensitivity] أقصى تأثير لمستخدم واحد، [epsilon] قوة الخصوصية
  /// (أصغر = خصوصية أعلى وضوضاء أكثر).
  double? privatize({
    required String metric,
    required double value,
    required double sensitivity,
    double epsilon = 1.0,
  }) {
    if (!canSpend(epsilon)) {
      // نفدت الميزانية — نرفض الإرسال بدل خيانة المستخدم.
      return null;
    }
    _budgetUsed += epsilon;
    final scale = sensitivity / epsilon;
    return value + _laplaceSample(scale);
  }

  /// Randomized Response لقيمة منطقية حساسة.
  bool privatizeBool(bool value, {double epsilon = 1.0}) {
    final p = exp(epsilon) / (exp(epsilon) + 1);
    final truthful = _random.nextDouble() < p;
    return truthful ? value : !value;
  }
}

/// التوقيع والتشفير للنقل (Layer 2 من الأمان).
class EternalEventSigner {
  EternalEventSigner({required this.secretKey});

  /// مفتاح لكل مستخدم (يُخزَّن في Keychain/Keystore).
  final String secretKey;

  /// توقيع HMAC-SHA256 + nonce + timestamp لمنع إعادة التشغيل.
  Map<String, String> sign(Map<String, dynamic> eventJson) {
    final nonce = _generateNonce();
    final ts = DateTime.now().millisecondsSinceEpoch.toString();
    final body = jsonEncode(eventJson);
    final payload = '$body|$nonce|$ts';
    final signature = Hmac(sha256, utf8.encode(secretKey))
        .convert(utf8.encode(payload))
        .toString();
    return <String, String>{
      'nonce': nonce,
      'timestamp': ts,
      'signature': signature,
    };
  }

  String _generateNonce() {
    final r = Random.secure();
    return List<int>.generate(16, (_) => r.nextInt(256))
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  /// تحقق من توقيع حدث وارد (للاستخدام الخادمي).
  static bool verify({
    required Map<String, dynamic> eventJson,
    required String nonce,
    required String timestamp,
    required String signature,
    required String secretKey,
    Duration maxAge = const Duration(minutes: 5),
  }) {
    final age = DateTime.now().millisecondsSinceEpoch -
        (int.tryParse(timestamp) ?? 0);
    if (age > maxAge.inMilliseconds || age < 0) return false;
    final body = jsonEncode(eventJson);
    final expected = Hmac(sha256, utf8.encode(secretKey))
        .convert(utf8.encode('$body|$nonce|$timestamp'))
        .toString();
    return expected == signature;
  }
}

/// AES-256-GCM sealing for sensitive payloads.
///
/// This REPLACES the old XOR+SHA placeholder, which was obfuscation, not
/// encryption: XOR with a repeating SHA-256-derived keystream has no
/// authentication, reuses its keystream, and leaks plaintext patterns.
/// Nothing in the app called the old helper (verified: zero call sites),
/// so the API change below breaks no caller.
///
/// KEY HANDLING — READ THIS BEFORE CHANGING IT:
/// * The AES key lives ONLY in memory for this app session. It is
///   generated with `AesGcm.newSecretKey()` (backed by Random.secure)
///   the first time [sessionInstance] is called. It is never written to
///   disk, never uploaded, and never shared with any server.
/// * Consequence, by design: anything sealed in one session CANNOT be
///   opened after the app restarts. That is the honest trade-off of a
///   local-only build with no backend and no key exchange.
/// * Do NOT "fix" this by persisting the key in SharedPreferences: that
///   storage is not encrypted and would turn a real key into a false
///   promise. When cross-session sealing is genuinely needed, add
///   flutter_secure_storage (Keystore / Keychain) FIRST and store the
///   key there — never in SharedPreferences.
/// * The server cannot decrypt sealed payloads either (it never receives
///   the key). Transport upload therefore still relies on HTTPS for
///   in-transit protection; see the batch sender in
///   eternal_transport.dart. Sealing is for sensitive payloads held
///   locally, not for a server round-trip.
/// * No Keystore / Keychain / SQLCipher is used or claimed here.
class SensitivePayloadBox {
  SensitivePayloadBox._(this._secretKey);

  static final crypt.AesGcm _algorithm = crypt.AesGcm.with256bits();

  final crypt.SecretKey _secretKey;

  static SensitivePayloadBox? _sessionInstance;

  /// The per-session box. The key is generated once per app launch.
  static Future<SensitivePayloadBox> sessionInstance() async {
    final existing = _sessionInstance;
    if (existing != null) return existing;
    final created =
        SensitivePayloadBox._(await _algorithm.newSecretKey());
    _sessionInstance = created;
    return created;
  }

  /// Explicit-key constructor for tests / callers that manage their own
  /// key. [keyBytes] must be exactly 32 bytes (AES-256).
  factory SensitivePayloadBox.fromKeyBytes(List<int> keyBytes) {
    if (keyBytes.length != 32) {
      throw ArgumentError.value(
        keyBytes.length,
        'keyBytes',
        'AES-256 requires exactly 32 bytes',
      );
    }
    return SensitivePayloadBox._(crypt.SecretKey(keyBytes));
  }

  /// Seal [plaintext] with AES-256-GCM. A fresh random 12-byte nonce is
  /// generated for every call by the algorithm; the returned base64
  /// holds nonce || ciphertext || GCM tag, so [open] needs nothing else.
  /// Tampering is detected on open (authentication failure).
  Future<String> seal(String plaintext) async {
    final box = await _algorithm.encrypt(
      utf8.encode(plaintext),
      secretKey: _secretKey,
    );
    return base64Encode(box.concatenation());
  }

  /// Open a value produced by [seal] with the same box. Throws
  /// [crypt.SecretBoxAuthenticationError] if the bytes were tampered
  /// with, or were sealed with a different key / session.
  Future<String> open(String sealed) async {
    final bytes = base64Decode(sealed);
    final box = crypt.SecretBox.fromConcatenation(
      bytes,
      nonceLength: _algorithm.nonceLength,
      macLength: 16,
    );
    final clear = await _algorithm.decrypt(box, secretKey: _secretKey);
    return utf8.decode(clear);
  }

  /// Round-trip self-check. This is a callable check, NOT a test run —
  /// run it from a real `flutter test` or a debug screen, e.g.:
  /// ```dart
  /// assert(await SensitivePayloadBox.selfTest());
  /// ```
  static Future<bool> selfTest() async {
    try {
      final box = await sessionInstance();
      const probe = 'eternal-beast-roundtrip-probe';
      return await box.open(await box.seal(probe)) == probe;
    } catch (_) {
      return false;
    }
  }
}

/// Per-install HMAC signing secret (INTERIM storage — read the note).
///
/// The event-batch signature must be verifiable by a server across app
/// restarts, so — unlike the AES sealing key above — this secret HAS to
/// survive a restart. It is generated once with Random.secure (32 bytes,
/// base64) and kept in SharedPreferences (app-private storage).
///
/// HONEST LIMIT: SharedPreferences is NOT encrypted storage and is NOT
/// the Keychain/Keystore. It keeps the secret away from other apps on a
/// non-rooted device, but not from root / physical access / backup
/// extraction. Treat it as an interim step: before any production server
/// verifies signatures, move this to flutter_secure_storage (Keystore /
/// Keychain) and rotate the secret. The secret is never logged and never
/// sent in a payload — only HMACs computed with it are sent.
class LocalSigningSecret {
  LocalSigningSecret._();

  static const String _prefsKey = 'eternal_beast_signing_secret_v1';

  static String? _cached;

  static Future<String> loadOrCreate() async {
    final cached = _cached;
    if (cached != null && cached.isNotEmpty) return cached;
    final prefs = await SharedPreferences.getInstance();
    var raw = prefs.getString(_prefsKey);
    if (raw == null || raw.isEmpty) {
      final bytes = List<int>.generate(
        32,
        (_) => Random.secure().nextInt(256),
      );
      raw = base64Encode(bytes);
      await prefs.setString(_prefsKey, raw);
    }
    _cached = raw;
    return raw;
  }
}
