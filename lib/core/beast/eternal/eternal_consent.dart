// lib/core/beast/eternal/eternal_consent.dart
// Explicit, granular, local consent policy for Beast/Eternal telemetry.

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

enum ConsentScope {
  smartRecommendations,
  experienceImprovement,
  notifications,
  location,
  personalizedAds,
}

class ConsentState {
  ConsentState({
    Map<ConsentScope, bool>? scopes,
    this.tosVersion = '',
    this.consentedAt,
    this.ipHash = '',
  }) : scopes = scopes ??
            <ConsentScope, bool>{
              for (final scope in ConsentScope.values) scope: false,
            };

  final Map<ConsentScope, bool> scopes;
  String tosVersion;
  DateTime? consentedAt;
  String ipHash;

  bool isGranted(ConsentScope scope) => scopes[scope] ?? false;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'scopes': scopes.map((key, value) => MapEntry(key.name, value)),
        'tos_version': tosVersion,
        'consented_at': consentedAt?.millisecondsSinceEpoch,
        'ip_hash': ipHash,
      };

  factory ConsentState.fromJson(Map<String, dynamic> json) {
    final raw = json['scopes'] as Map? ?? const {};
    return ConsentState(
      scopes: <ConsentScope, bool>{
        for (final scope in ConsentScope.values)
          scope: raw[scope.name] == true,
      },
      tosVersion: json['tos_version'] as String? ?? '',
      consentedAt: json['consented_at'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              json['consented_at'] as int,
            ),
      ipHash: json['ip_hash'] as String? ?? '',
    );
  }
}

class BeastConsentService {
  BeastConsentService._();
  static final BeastConsentService instance = BeastConsentService._();

  static const String _prefsKey = 'beast_consent_v1';
  static const String currentTosVersion = '1.1.0';

  ConsentState? _state;
  ConsentState? get currentState => _state;
  bool get hasConsented => _state?.consentedAt != null;

  /// Either scope explicitly permits in-app behavioral event collection.
  bool get allowsTracking =>
      hasConsented &&
      (allows(ConsentScope.smartRecommendations) ||
          allows(ConsentScope.experienceImprovement));

  bool get allowsExperienceTracking =>
      hasConsented && allows(ConsentScope.experienceImprovement);

  bool allows(ConsentScope scope) =>
      hasConsented && (_state?.isGranted(scope) ?? false);

  Future<ConsentState> load() async {
    if (_state != null) return _state!;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    if (raw == null) {
      _state = ConsentState();
      return _state!;
    }
    try {
      _state = ConsentState.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } catch (_) {
      // Corrupt or unsupported consent data fails closed.
      _state = ConsentState();
    }
    return _state!;
  }

  Future<void> grant(ConsentState state) async {
    state.tosVersion = currentTosVersion;
    state.consentedAt = DateTime.now();
    _state = state;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(state.toJson()));
  }

  Future<void> revoke(ConsentScope scope) async {
    await setScope(scope, false);
  }

  Future<void> setScope(ConsentScope scope, bool value) async {
    final state = await load();
    state.scopes[scope] = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(state.toJson()));
  }
}

class TrackingPauseService {
  TrackingPauseService._();
  static final TrackingPauseService instance = TrackingPauseService._();

  static const String _prefsKey = 'beast_paused_until';
  DateTime? _pausedUntil;

  bool get isPaused =>
      _pausedUntil != null && DateTime.now().isBefore(_pausedUntil!);
  DateTime? get pausedUntil => _pausedUntil;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final ts = prefs.getInt(_prefsKey);
    _pausedUntil = ts == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(ts);
  }

  Future<void> pauseFor(Duration duration) async {
    _pausedUntil = DateTime.now().add(duration);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_prefsKey, _pausedUntil!.millisecondsSinceEpoch);
  }

  Future<void> pauseIndefinitely() =>
      pauseFor(const Duration(days: 36500));

  Future<void> resume() async {
    _pausedUntil = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefsKey);
  }
}
