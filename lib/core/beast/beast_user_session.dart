// lib/core/beast/beast_user_session.dart

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../auth/auth_session.dart';
import 'beast.dart';
import 'beast_server_config.dart';
import 'eternal/eternal.dart';

/// يربط هوية المستخدم بدورة حياة 🐺 Beast.
///
/// المسؤوليات:
/// - مراقبة المستخدم الحالي في AuthSession.
/// - تهيئة Beast للمستخدم المسجل (مع إعدادات الخادم).
/// - تبديل المستخدم بأمان عبر BeastUltimate.switchUser.
/// - إنهاء الجلسة عند تسجيل الخروج.
/// - منع التهيئة المكررة أو خلط ذاكرة مستخدم بآخر.
///
/// الخصوصية:
/// - لا تُمنح الموافقة تلقائيًا هنا أبدًا.
/// - الموافقة تُقرأ من التخزين الدائم (setConsent يحفظها)،
///   أو تُطلب من المستخدم عبر واجهة الخصوصية في الإعدادات.
class BeastUserSession extends ChangeNotifier {
  BeastUserSession._();

  static final BeastUserSession instance =
      BeastUserSession._();

  final AuthSession _auth =
      AuthSession.instance;

  final BeastUltimate _beast =
      BeastUltimate();

  bool _attached = false;
  bool _reconcileRequested = false;
  Future<void>? _reconcileFuture;
  Timer? _pauseResumeTimer;

  String? _boundUserId;

  bool get attached => _attached;

  String? get boundUserId => _boundUserId;

  BeastUltimate get beast => _beast;

  /// يبدأ مراقبة AuthSession.
  ///
  /// يجب استدعاؤها مرة واحدة أثناء bootstrap.
  Future<void> attach() async {
    if (_attached) {
      await reconcile();
      return;
    }

    _attached = true;
    _auth.addListener(_onAuthChanged);
    await reconcile();
  }

  /// يوقف مراقبة AuthSession.
  Future<void> detach() async {
    if (!_attached) {
      return;
    }

    _auth.removeListener(_onAuthChanged);
    _attached = false;
    _pauseResumeTimer?.cancel();
    _pauseResumeTimer = null;

    await logout();

    notifyListeners();
  }

  void _onAuthChanged() {
    unawaited(
      reconcile(),
    );
  }

  /// يجعل Beast متوافقًا مع المستخدم الحالي، ويجمع أي تغييرات متزامنة
  /// في دورة واحدة حتى لا يبقى المحرك مربوطًا بحساب سابق.
  Future<void> reconcile() async {
    _reconcileRequested = true;
    final inFlight = _reconcileFuture;
    if (inFlight != null) {
      await inFlight;
      return;
    }

    final completer = Completer<void>();
    _reconcileFuture = completer.future;
    try {
      while (_reconcileRequested) {
        _reconcileRequested = false;
        await _applyCurrentSnapshot();
      }
    } catch (error, stackTrace) {
      debugPrint(
        'BeastUserSession.reconcile failed: '
        '$error\n$stackTrace',
      );
    } finally {
      _reconcileFuture = null;
      completer.complete();
    }
  }

  Future<void> _applyCurrentSnapshot() async {
    if (!_auth.isAuthenticated ||
        !BeastConsentService.instance.allowsTracking ||
        TrackingPauseService.instance.isPaused) {
      await logout();
      return;
    }

    final userId = _auth.currentUser.id.trim();
    if (userId.isEmpty) {
      await logout();
      return;
    }

    if (_boundUserId == userId &&
        _beast.ready &&
        _beast.userId == userId) {
      return;
    }
    await login(userId);
  }

  /// يربط Beast بالمستخدم.
  ///
  /// BeastUltimate.init يتعامل داخليًا مع حالتي
  /// "غير مهيأ" و"مستخدم مختلف" (عبر switchUser)،
  /// لذلك لا نحتاج منطق تبديل هنا.
  Future<void> login(
    String userId,
  ) async {
    final normalized =
        userId.trim();

    if (normalized.isEmpty) {
      return;
    }

    if (_boundUserId == normalized &&
        _beast.ready &&
        _beast.userId == normalized) {
      return;
    }

    try {
      await _beast.init(
        userId: normalized,
        config: BeastServerConfig.buildConfig(),
      );

      if (_beast.consent != BeastConsent.granted) {
        await _beast.setConsent(BeastConsent.granted);
      }

      await EternalBeast.instance.refreshConsent(userId: normalized);
      await _configureEternalTransport(userId: normalized);
      _boundUserId = normalized;

      // Mirror only an already validated, explicit consent state into the
      // legacy engine; this method never creates or grants consent itself.
      notifyListeners();
    } catch (error, stackTrace) {
      debugPrint(
        'BeastUserSession.login failed: '
        '$error\n$stackTrace',
      );
    }
  }

  /// Point Eternal's batch uploader at the configured server (if any).
  ///
  /// Empty URL (the default build) stops the uploader — no network is
  /// attempted. A real `BEAST_SERVER_URL` (via --dart-define) only takes
  /// effect when Eternal's consent + pause policy also allow uploads;
  /// see `EternalBeast._syncTransport`. The HMAC signing secret is the
  /// per-install interim secret from [LocalSigningSecret] — app-private
  /// storage, NOT Keystore/Keychain (see its own warning comment).
  /// Phase 4: [userId] scopes the upload to that user only.
  Future<void> _configureEternalTransport({String? userId}) async {
    try {
      // No server configured (the default build): stop the uploader
      // without even creating a signing secret — nothing is persisted
      // for a transport that will never run.
      if (!BeastServerConfig.enabled) {
        await EternalBeast.instance.configureServer(
          serverUrl: '',
          signerSecret: '',
        );
        return;
      }
      final secret = await LocalSigningSecret.loadOrCreate();
      // Phase 4: never fall back to the previously bound user here.
      // On logout refreshConsent() passes userId: null, and scoping
      // the sender to the just-logged-out user could upload their
      // pending events after logout. 'anonymous' scopes it to the
      // anonymous session instead.
      await EternalBeast.instance.configureServer(
        serverUrl: BeastServerConfig.serverUrl,
        signerSecret: secret,
        userId: userId ?? 'anonymous',
      );
    } catch (error, stackTrace) {
      debugPrint(
        'BeastUserSession.configureTransport failed: '
        '$error\n$stackTrace',
      );
    }
  }

  /// يمنح موافقة التتبع — تُستدعى من واجهة المستخدم فقط.
  Future<void> grantConsent() async {
    try {
      final consent = await BeastConsentService.instance.load();
      if (consent.consentedAt == null) {
        consent.scopes[ConsentScope.smartRecommendations] = true;
        await BeastConsentService.instance.grant(consent);
      } else {
        await BeastConsentService.instance.setScope(
          ConsentScope.smartRecommendations,
          true,
        );
      }
      await refreshConsent();
    } catch (error) {
      debugPrint(
        'BeastUserSession.grantConsent failed: $error',
      );
    }
  }

  /// يوقف نطاقات التتبع الفعالة؛ الحذف الشامل إجراء مستقل من لوحة الخصوصية.
  Future<void> denyConsent() async {
    try {
      final consent = await BeastConsentService.instance.load();
      if (consent.consentedAt == null) {
        await BeastConsentService.instance.grant(consent);
      }
      await BeastConsentService.instance.setScope(
        ConsentScope.smartRecommendations,
        false,
      );
      await BeastConsentService.instance.setScope(
        ConsentScope.experienceImprovement,
        false,
      );
      await refreshConsent();
    } catch (error) {
      debugPrint(
        'BeastUserSession.denyConsent failed: $error',
      );
    }
  }

  /// Applies consent and pause policy to both engines. A finite pause is
  /// resumed only after its saved expiry; indefinite pauses need an explicit
  /// user action.
  Future<void> refreshConsent() async {
    final userId = _auth.isAuthenticated ? _auth.currentUser.id : null;
    await EternalBeast.instance.refreshConsent(userId: userId);
    await _configureEternalTransport(userId: userId);
    if (_beast.ready) _beast.refreshConsentScopes();

    final consentAllowsTracking =
        BeastConsentService.instance.allowsTracking;
    final pauseService = TrackingPauseService.instance;
    final trackingPaused = pauseService.isPaused;

    if (!consentAllowsTracking) {
      _pauseResumeTimer?.cancel();
      _pauseResumeTimer = null;
      if (_beast.ready && _beast.consent != BeastConsent.denied) {
        await _beast.setConsent(BeastConsent.denied);
      }
      await logout();
    } else if (trackingPaused) {
      _schedulePauseResume(pauseService.pausedUntil);
      await logout();
    } else {
      _pauseResumeTimer?.cancel();
      _pauseResumeTimer = null;
      if (userId != null) await reconcile();
    }
    notifyListeners();
  }

  void _schedulePauseResume(DateTime? pausedUntil) {
    _pauseResumeTimer?.cancel();
    _pauseResumeTimer = null;
    if (pausedUntil == null) return;
    final remaining = pausedUntil.difference(DateTime.now());
    if (remaining <= Duration.zero || remaining > const Duration(days: 2)) {
      return;
    }
    _pauseResumeTimer = Timer(remaining, () {
      _pauseResumeTimer = null;
      unawaited(refreshConsent());
    });
  }

  /// تسجيل خروج منطقي من طبقة المستخدم.
  ///
  /// لا يستدعي dispose() هنا، لأن BeastUltimate يحتوي
  /// على موارد طويلة العمر وسياسة lifecycle خاصة به.
  Future<void> logout() async {
    if (_boundUserId == null) {
      await EternalBeast.instance.refreshConsent(userId: null);
      if (_beast.ready && _beast.userId != 'anonymous') {
        await _beast.switchUser('anonymous');
      }
      return;
    }

    try {
      if (_beast.ready &&
          _beast.consent ==
              BeastConsent.granted) {
        await _beast.onBackground();
      }
      await EternalBeast.instance.refreshConsent(userId: null);
      if (_beast.ready && _beast.userId != 'anonymous') {
        await _beast.switchUser('anonymous');
      }
    } catch (error, stackTrace) {
      debugPrint(
        'BeastUserSession.logout background failed: '
        '$error\n$stackTrace',
      );
    }

    _boundUserId = null;

    notifyListeners();
  }
}
