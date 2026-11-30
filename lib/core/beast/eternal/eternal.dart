// lib/core/beast/eternal/eternal.dart
// Consent-gated coordinator for the Eternal Beast layers.

export 'eternal_consent.dart';
export 'eternal_events.dart';
export 'eternal_identity.dart';
export 'eternal_learning.dart';
export 'eternal_memory.dart';
export 'eternal_privacy.dart';
export 'eternal_tracker.dart';
export 'eternal_transport.dart';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'eternal_consent.dart';
import 'eternal_learning.dart';
import 'eternal_memory.dart';
import 'eternal_privacy.dart';
import 'eternal_tracker.dart';
import 'eternal_transport.dart';

class EternalBeast {
  EternalBeast._();
  static final EternalBeast instance = EternalBeast._();

  bool _booted = false;
  bool _trackingStarted = false;
  Database? _database;
  String? _userId;

  /// The Eternal event uploader. Null until a real server is configured
  /// (see [configureServer]); the default build has no server, so this
  /// stays null and no network call is ever attempted.
  IntelligentBatchSender? _batchSender;

  /// Last configured server base URL (without the batch path), if any.
  String? _serverUrl;

  /// Last configured HMAC signing secret, if any.
  String? _signerSecret;

  /// Last configured upload user (whose rows the sender may upload).
  String _uploadUserId = 'anonymous';

  bool get trackingStarted => _trackingStarted;

  /// True while the Eternal batch uploader loop is armed.
  bool get batchSenderRunning => _batchSender?.isRunning ?? false;

  /// Point the Eternal event uploader at a server (or at nothing).
  ///
  /// Called by BeastUserSession from `BeastServerConfig` — Eternal
  /// itself never imports the server config and never hardcodes a URL.
  /// An empty or scheme-less [serverUrl] stops any sender and guarantees
  /// NO network call is ever attempted. A real URL only takes effect
  /// when consent + pause policy also allow uploads (see
  /// [_syncTransport]); configuring a server alone starts nothing.
  /// No server is invented here.
  /// [userId] scopes the upload: the sender only ever uploads that
  /// user's pending events (Phase 4).
  Future<void> configureServer({
    required String serverUrl,
    required String signerSecret,
    String userId = 'anonymous',
  }) async {
    final trimmed =
        serverUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = trimmed.isEmpty
        ? null
        : Uri.tryParse('$trimmed/v2/beast/events/batch');
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      _stopBatchSender();
      _serverUrl = null;
      _signerSecret = null;
      _uploadUserId = 'anonymous';
      return;
    }
    final normalizedUser =
        userId.trim().isEmpty ? 'anonymous' : userId.trim();
    if (_serverUrl == trimmed &&
        _signerSecret == signerSecret &&
        _uploadUserId == normalizedUser &&
        _batchSender != null) {
      _syncTransport();
      return;
    }
    _stopBatchSender();
    _serverUrl = trimmed;
    _signerSecret = signerSecret;
    _uploadUserId = normalizedUser;
    _batchSender = IntelligentBatchSender(
      endpoint: uri,
      signer: EternalEventSigner(secretKey: signerSecret),
      userId: normalizedUser,
    );
    _syncTransport();
  }

  /// Start/stop the batch uploader from consent + pause policy.
  ///
  /// Uploads (unlike local capture) additionally require the
  /// `experienceImprovement` scope — the same rule BeastUltimate uses
  /// for its own sync, and the rule the consent screen promises the
  /// user ("no general measurement events leave the device without
  /// experience improvement").
  void _syncTransport() {
    final sender = _batchSender;
    if (sender == null) return;
    final allowed = _trackingStarted &&
        BeastConsentService.instance.allowsExperienceTracking &&
        !TrackingPauseService.instance.isPaused;
    if (allowed) {
      sender.start();
    } else {
      sender.stop();
    }
  }

  void _stopBatchSender() {
    _batchSender?.stop();
    _batchSender = null;
  }

  /// Loads policy state only. No event DB, session, or learning starts until
  /// an explicit consent scope is enabled and tracking is not paused.
  Future<void> boot({Database? database, String? userId}) async {
    if (!_booted) {
      _booted = true;
      _database = database;
      await BeastConsentService.instance.load();
      await TrackingPauseService.instance.load();
    }
    await refreshConsent(userId: userId);
  }

  Future<void> refreshConsent({String? userId}) async {
    if (!_booted) {
      await boot(userId: userId);
      return;
    }

    final requestedUser = userId?.trim();
    final normalizedUser = requestedUser == null || requestedUser.isEmpty
        ? null
        : requestedUser;
    final allowed = BeastConsentService.instance.allowsTracking &&
        !TrackingPauseService.instance.isPaused;

    if (!allowed) {
      await shutdown();
      return;
    }

    if (_trackingStarted) {
      if (BeastConsentService.instance
          .allows(ConsentScope.smartRecommendations)) {
        InstantLearningEngine.instance.start();
      } else {
        InstantLearningEngine.instance.stop();
      }
    }

    if (_trackingStarted && normalizedUser != _userId) {
      await EternalMemoryEngine.instance.endSession('user_switch');
      _trackingStarted = false;
    }

    if (!_trackingStarted) {
      final db = _database ?? await openDatabase(
        p.join(await getDatabasesPath(), 'eternal_beast.db'),
        version: 1,
      );
      _database = db;
      await EternalMemoryEngine.instance.init(db);
      _userId = normalizedUser;
      if (normalizedUser != null) {
        EternalTracker.instance.bindUser(normalizedUser);
        await EternalMemoryEngine.instance.startSession(normalizedUser);
      } else {
        EternalTracker.instance.bindUser('anonymous');
      }
      if (BeastConsentService.instance
          .allows(ConsentScope.smartRecommendations)) {
        InstantLearningEngine.instance.start();
      }
      _trackingStarted = true;
      _syncTransport();
      return;
    }

    _userId = normalizedUser;
    _syncTransport();
  }

  Future<void> shutdown() async {
    // The uploader must stop even when tracking never started (e.g. a
    // sender was configured, then consent was revoked before boot
    // finished). Never early-return before this line.
    _stopBatchSender();
    // Phase 4: also stop the tracker's idle timer, so no idle event
    // can fire after tracking was revoked/paused.
    EternalTracker.instance.dispose();
    if (!_trackingStarted) return;
    InstantLearningEngine.instance.stop();
    await EternalMemoryEngine.instance.endSession('tracking_disabled');
    _trackingStarted = false;
  }

  Future<void> startFreshSession() async {
    final userId = _userId;
    if (!_trackingStarted || userId == null) return;
    await EternalMemoryEngine.instance.startSession(userId);
  }
}
