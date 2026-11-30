// lib/core/beast/eternal/eternal_tracker.dart
//
// 🐺 الفصل الثاني (تطبيقيًا): EternalTracker
// يلتقط كل حرف (إحصاءات فقط!)، كل نقرة، كل تمرير، كل ثانية مشاهدة.
// + أفكار إضافية: كاشف نقرات الغضب، كاشف المزاج من إيقاع التمرير.
//
// يوفّر التقاطًا محليًا، بينما BeastTracker ينسخ الأحداث الدلالية إلى هنا.

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../beast.dart';
import '../beast_tracker.dart';
import 'eternal_consent.dart';
import 'eternal_events.dart';
import 'eternal_memory.dart';

class EternalTracker {
  EternalTracker._();
  static final EternalTracker instance = EternalTracker._();

  final _memory = EternalMemoryEngine.instance;
  // Phase 4: NO _learning field here any more. EternalTracker used to
  // call InstantLearningEngine.learn() on every captured event, which
  // updated the same Brain/Thompson/LinUCB a second time (BeastUltimate
  // had already learned the event once). Single learning path: only
  // BeastUltimate learns; Eternal persists and aggregates (see
  // EternalMemoryEngine.persist). InstantLearningEngine now only runs
  // its decay/prune timers.

  String _userId = 'anonymous';
  String _currentScreen = 'unknown';
  String _rootScreen = 'AuthGate';
  String? _onlineAppShellScreen;
  String? _profileTabScreen;
  int? _screenStartedAt;
  String get _sessionId => _memory.currentSessionId ?? 'no-session';
  String get currentScreen => _currentScreen;
  String get rootScreenName => _rootScreen;
  String? get onlineAppShellScreen => _onlineAppShellScreen;
  String? get profileTabScreen => _profileTabScreen;

  BeastUltimate get _beast => BeastUltimate();

  bool get _allowed =>
      _memory.initialized &&
      BeastConsentService.instance.allowsTracking &&
      !TrackingPauseService.instance.isPaused;

  NavigatorObserver get navigatorObserver => _EternalNavigatorObserver(this);

  void bindUser(String userId) {
    final normalized = userId.trim();
    if (normalized.isNotEmpty) _userId = normalized;
  }

  void _rememberScreen(String screenName) {
    if (screenName == 'HomeScreen' || screenName == 'AccountSwitchScreen') {
      _rootScreen = screenName;
    } else if (screenName.startsWith('OnlineAppShell.')) {
      _onlineAppShellScreen = screenName;
    } else if (screenName.startsWith('ProfileScreen.')) {
      _profileTabScreen = screenName;
    }
  }

  void screenViewed(String screenName) {
    final normalized = screenName.trim();
    if (normalized.isEmpty) return;
    _rememberScreen(normalized);

    if (!BeastConsentService.instance.allowsExperienceTracking || !_allowed) {
      _currentScreen = 'unknown';
      _screenStartedAt = null;
      return;
    }
    if (normalized == _currentScreen) return;

    final now = DateTime.now().millisecondsSinceEpoch;
    final previous = _currentScreen;
    final startedAt = _screenStartedAt;
    if (previous != 'unknown' && startedAt != null) {
      unawaited(_capture(
        EternalEventType.screenExit,
        <String, dynamic>{
          'screen': previous,
          'duration_ms': (now - startedAt).clamp(0, 86400000),
        },
        subtype: previous,
        experienceOnly: true,
      ));
    }

    _currentScreen = normalized;
    _screenStartedAt = now;
    unawaited(_capture(
      EternalEventType.screenEnter,
      <String, dynamic>{'screen': normalized},
      subtype: normalized,
      experienceOnly: true,
    ));
  }

  /// Pointer gestures are reduced to one event per completed gesture. No raw
  /// coordinates, text, widget values, or high-frequency move samples are kept.
  void captureGesture({
    required EternalEventType type,
    required String subtype,
    required int durationMs,
    int? distanceBucket,
  }) {
    if (!BeastConsentService.instance.allowsExperienceTracking) return;
    _capture(
      type,
      <String, dynamic>{
        'screen': _currentScreen,
        'duration_ms': durationMs.clamp(0, 120000),
        if (distanceBucket != null) 'distance_bucket': distanceBucket,
      },
      subtype: subtype,
    );
  }

  // ---------------------------------------------------------------------------
  // نقطة الالتقاط المركزية: تحفظ فقط (Phase 4: لا تعلم هنا — التعلم
  // الوحيد في BeastUltimate). تجسر الأحداث الدلالية من BeastTracker
  // إلى التخزين الأبدي.
  // ---------------------------------------------------------------------------

  Future<void> _capture(
    EternalEventType type,
    Map<String, dynamic> payload, {
    String subtype = '',
      int priority = 1,
    List<String> flags = const <String>[],
    bool experienceOnly = false,
  }) async {
    if (experienceOnly &&
        !BeastConsentService.instance.allowsExperienceTracking) {
      return;
    }
    if (!_allowed) return;
    final event = EternalEvent(
      eventId: UuidV7.next(),
      userId: _userId,
      sessionId: _sessionId,
      type: type,
      subtype: subtype,
      deviceTimestamp: DateTime.now().millisecondsSinceEpoch,
      payload: payload,
      context: <String, dynamic>{
        'app_id': 'welibre',
        'app_name': 'WeLibre',
        'app_version': '1.0.0+1',
        'screen': _currentScreen,
      },
      priority: priority,
      flags: flags,
    );
    // Phase 4: persist only. Learning is NOT done here — see the
    // class comment above. The event was already learned exactly once
    // by BeastUltimate (Gateway -> BeastUltimate, or BeastTracker ->
    // BeastUltimate + this mirror for storage). [updateLearning] below
    // only gates the Eternal-side interest aggregates inside
    // EternalMemoryEngine.persist (storage, not a Brain update); it is
    // kept under the smart-recommendations scope as before.
    final updateEternalAggregates = BeastConsentService.instance
        .allows(ConsentScope.smartRecommendations);
    await _memory.persist(event, updateLearning: updateEternalAggregates);
  }

  /// Mirrors an already classified app action from Beast. Callers must pass
  /// identifiers/metrics only; user-entered text must never be included.
  static const Set<EternalEventType> _recommendationEventTypes =
      <EternalEventType>{
    EternalEventType.impression,
    EternalEventType.open,
    EternalEventType.dwell,
    EternalEventType.close,
    EternalEventType.like,
    EternalEventType.unlike,
    EternalEventType.save,
    EternalEventType.unsave,
    EternalEventType.share,
  };
  static const Set<String> _recommendationBusinessSubtypes = <String>{
    'swiped_away',
    'hidden',
    'like',
    'unlike',
    'save',
    'share',
    'not_interested',
    'vote',
    'comment',
    'reply',
    'follow',
    'unfollow',
    'search',
  };

  Future<void> recordSemanticEvent({
    required EternalEventType type,
    required Map<String, dynamic> payload,
    String subtype = '',
    int priority = 1,
  }) async {
    final consent = BeastConsentService.instance;
    final hasExperienceConsent = consent.allowsExperienceTracking;
    final recommendationSignal =
        _recommendationEventTypes.contains(type) ||
            (type == EternalEventType.businessEvent &&
                _recommendationBusinessSubtypes.contains(subtype));
    final hasRecommendationConsent =
        consent.allows(ConsentScope.smartRecommendations) &&
            recommendationSignal;
    if (!hasExperienceConsent && !hasRecommendationConsent) return;

    await _capture(
      type,
      payload,
      subtype: subtype,
      priority: priority,
      experienceOnly: !hasRecommendationConsent,
    );
  }

  // ---------------------------------------------------------------------------
  // ⌨️ كل حرف — إحصاءات فقط، أبدًا ليس الحرف نفسه
  // ---------------------------------------------------------------------------

  final Map<String, _FieldTypingState> _fields = <String, _FieldTypingState>{};

  void fieldFocus(String fieldId) {
    if (!BeastConsentService.instance.allowsExperienceTracking) return;
    _fields[fieldId] = _FieldTypingState();
    unawaited(_capture(
      EternalEventType.fieldFocus,
      {'field_id': fieldId},
      experienceOnly: true,
    ));
  }

  void fieldBlur(String fieldId) {
    if (!BeastConsentService.instance.allowsExperienceTracking) return;
    final s = _fields.remove(fieldId);
    if (s != null && s.chars > 0) {
      _capture(EternalEventType.fieldFilled, {
        'field_id': fieldId,
        'chars': s.chars,
        'backspaces': s.backspaces,
        'error_rate': s.chars == 0 ? 0 : s.backspaces / s.chars,
        'chars_per_sec': s.charsPerSec,
        'avg_gap_ms': s.avgGapMs,
        'autocorrects': s.autocorrects,
        'pastes': s.pastes,
      }, flags: const <String>['sensitive']);
    } else {
      _capture(EternalEventType.fieldBlur, {'field_id': fieldId});
    }
  }

  /// يُستدعى عند كل تغيير في حقل نصي. لا تمرّر النص أبدًا.
  void keystroke(String fieldId,
      {bool isBackspace = false, bool isAutocorrect = false, bool isPaste = false}) {
    if (!BeastConsentService.instance.allowsExperienceTracking) return;
    final s = _fields.putIfAbsent(fieldId, _FieldTypingState.new);
    s.register(isBackspace: isBackspace, isAutocorrect: isAutocorrect, isPaste: isPaste);
    if (isPaste) {
      _capture(EternalEventType.pasteEvent, {'field_id': fieldId},
          flags: const <String>['sensitive']);
    }
  }

  // ---------------------------------------------------------------------------
  // 👆 كل نقرة + كاشف الغضب (فكرة إضافية 🔥)
  // ---------------------------------------------------------------------------

  final List<DateTime> _recentTaps = <DateTime>[];

  void tap({
    required String target,
    double? x,
    double? y,
    double? pressure,
    int? durationMs,
  }) {
    if (!BeastConsentService.instance.allowsExperienceTracking) return;
    unawaited(_capture(EternalEventType.tapUp, {
      'target': target,
      if (x != null) 'x': x,
      if (y != null) 'y': y,
      if (pressure != null) 'pressure': pressure,
      if (durationMs != null) 'duration_ms': durationMs,
    }, subtype: target, experienceOnly: true));
    BeastTracker.instance.tap(target);
    _detectRageTaps(target);
  }

  /// 4+ نقرات في ثانيتين على نفس الهدف = إحباط.
  void _detectRageTaps(String target) {
    final now = DateTime.now();
    _recentTaps.add(now);
    _recentTaps.removeWhere((t) => now.difference(t).inSeconds > 2);
    if (_recentTaps.length >= 4) {
      _capture(EternalEventType.customEvent, {
        'signal': 'rage_tap',
        'target': target,
        'count': _recentTaps.length,
      }, subtype: 'frustration', priority: 3);
      _recentTaps.clear();
    }
  }

  // ---------------------------------------------------------------------------
  // 🌀 كل تمرير + كاشف المزاج من الإيقاع (فكرة إضافية 🔥)
  // ---------------------------------------------------------------------------

  DateTime? _scrollStart;
  double _scrollDistance = 0;
  double _maxVelocity = 0;

  void scrollStarted() {
    if (!BeastConsentService.instance.allowsExperienceTracking) return;
    _scrollStart = DateTime.now();
    _scrollDistance = 0;
    _maxVelocity = 0;
    _capture(EternalEventType.scrollStart, const {});
  }

  void scrollUpdated(double deltaY, double velocity) {
    if (!BeastConsentService.instance.allowsExperienceTracking) return;
    _scrollDistance += deltaY.abs();
    if (velocity.abs() > _maxVelocity) _maxVelocity = velocity.abs();
    // التمرير نفسه عالي التردد — نلتقط الملخص عند النهاية فقط
  }

  void scrollEnded(int itemStartIndex, int itemEndIndex) {
    if (!BeastConsentService.instance.allowsExperienceTracking) return;
    final duration = _scrollStart == null
        ? Duration.zero
        : DateTime.now().difference(_scrollStart!);
    final items = itemEndIndex - itemStartIndex;
    final mood = _moodFromScroll(_maxVelocity);

    _capture(EternalEventType.scrollEnd, {
      'distance': _scrollDistance,
      'max_velocity': _maxVelocity,
      'duration_ms': duration.inMilliseconds,
      'items_scrolled': items,
      'items_per_second': duration.inMilliseconds == 0
          ? 0
          : items / (duration.inMilliseconds / 1000),
      'velocity': _maxVelocity,
      'mood_hint': mood,
    }, subtype: _maxVelocity > 3000
        ? 'fast'
        : _maxVelocity > 500
            ? 'medium'
            : 'slow');
  }

  /// تمرير سريع متكرر = ملل/بحث؛ بطيء متوقف = انغماس.
  String _moodFromScroll(double velocity) {
    if (velocity > 3000) return 'restless';
    if (velocity > 800) return 'exploring';
    return 'immersed';
  }

  // ---------------------------------------------------------------------------
  // 👁️ كل ثانية مشاهدة
  // ---------------------------------------------------------------------------

  void dwell({
    required String itemId,
    required int dwellMs,
    double visibilityPercent = 100,
    bool isFullscreen = false,
    bool isFocused = true,
    List<String> tags = const <String>[],
    String? category,
  }) {
    _capture(EternalEventType.dwell, {
      'item_id': itemId,
      'dwell_ms': dwellMs,
      'visibility': visibilityPercent,
      'fullscreen': isFullscreen,
      'focused': isFocused,
      'tags': tags,
      if (category != null) 'category': category,
    }, subtype: dwellMs > 15000
        ? 'deep'
        : dwellMs > 3000
            ? 'engaged'
            : 'glance');
  }

  // ---------------------------------------------------------------------------
  // Phase 2 aliases — same metadata-only capture, named the way the
  // architecture document names them. No typed text is ever accepted here.
  // ---------------------------------------------------------------------------

  /// Stats-only keystroke (alias of [keystroke]): counts/timings only.
  void trackKeystroke(String fieldId,
      {bool isBackspace = false,
      bool isAutocorrect = false,
      bool isPaste = false}) {
    keystroke(
      fieldId,
      isBackspace: isBackspace,
      isAutocorrect: isAutocorrect,
      isPaste: isPaste,
    );
  }

  /// Named tap with a semantic target (alias of [tap]).
  void trackTap({
    required String target,
    double? x,
    double? y,
    double? pressure,
    int? durationMs,
  }) {
    tap(
      target: target,
      x: x,
      y: y,
      pressure: pressure,
      durationMs: durationMs,
    );
  }

  /// One-shot scroll summary (for lists that do not use the
  /// scrollStarted/scrollUpdated/scrollEnded sequence).
  void trackScroll({
    required double deltaY,
    required double velocity,
    int itemStartIndex = 0,
    int itemEndIndex = 0,
  }) {
    if (!BeastConsentService.instance.allowsExperienceTracking) return;
    final items = itemEndIndex - itemStartIndex;
    _capture(EternalEventType.scrollEnd, {
      'distance': deltaY.abs(),
      'max_velocity': velocity.abs(),
      'duration_ms': 0,
      'items_scrolled': items,
      'items_per_second': 0,
      'velocity': velocity.abs(),
      'mood_hint': _moodFromScroll(velocity.abs()),
    }, subtype: velocity.abs() > 3000
        ? 'fast'
        : velocity.abs() > 500
            ? 'medium'
            : 'slow');
  }

  /// Dwell alias (alias of [dwell]).
  void trackDwell({
    required String itemId,
    required int dwellMs,
    double visibilityPercent = 100,
    bool isFullscreen = false,
    bool isFocused = true,
    List<String> tags = const <String>[],
    String? category,
  }) {
    dwell(
      itemId: itemId,
      dwellMs: dwellMs,
      visibilityPercent: visibilityPercent,
      isFullscreen: isFullscreen,
      isFocused: isFocused,
      tags: tags,
      category: category,
    );
  }

  /// A search was submitted. Only the query *length* and the result count
  /// are recorded — the query text itself is never stored in Eternal.
  /// NOTE: no search UI exists in this build yet, so nothing calls this
  /// today; it is here so the first search field can wire it without a
  /// tracker change.
  void searchSubmitted({required String query, int resultCount = 0}) {
    if (!BeastConsentService.instance.allowsExperienceTracking) return;
    unawaited(recordSemanticEvent(
      type: EternalEventType.businessEvent,
      payload: <String, dynamic>{
        'action': 'search',
        'query_length': query.trim().length,
        'result_count': resultCount,
      },
      subtype: 'search',
    ));
  }

  // ---------------------------------------------------------------------------
  // محتوى
  // ---------------------------------------------------------------------------

  void impression({
    required String itemId,
    List<String> tags = const <String>[],
    String? category,
    String? creatorId,
    int position = 0,
  }) {
    _capture(EternalEventType.impression, {
      'item_id': itemId,
      'tags': tags,
      if (category != null) 'category': category,
      if (creatorId != null) 'creator_id': creatorId,
      'position': position,
    });
  }

  void like(String itemId, {List<String> tags = const <String>[]}) {
    _capture(EternalEventType.like, {'item_id': itemId, 'tags': tags},
        priority: 2);
  }

  void save(String itemId, {List<String> tags = const <String>[]}) {
    _capture(EternalEventType.save, {'item_id': itemId, 'tags': tags},
        priority: 2);
  }

  // ---------------------------------------------------------------------------
  // 💤 الخمول — إشارة مزاجية قوية
  // ---------------------------------------------------------------------------

  Timer? _idleTimer;

  /// Phase 4: cancel the idle timer (called from EternalBeast.shutdown
  // so a revoked/paused tracker cannot fire an idle event afterwards).
  /// The tracker is a singleton and is never disposed for good; this
  /// only stops the pending timer, which is recreated on the next
  /// [userTouchedScreen] call.
  void dispose() {
    _idleTimer?.cancel();
    _idleTimer = null;
  }

  void userTouchedScreen() {
    if (!BeastConsentService.instance.allowsExperienceTracking) return;
    _idleTimer?.cancel();
    _idleTimer = Timer(const Duration(seconds: 30), () {
      _capture(
        EternalEventType.idle30s,
        const {},
        subtype: 'idle',
        experienceOnly: true,
      );
    });
  }
}

class _EternalNavigatorObserver extends NavigatorObserver {
  _EternalNavigatorObserver(this._tracker);

  final EternalTracker _tracker;

  String _routeName(Route<dynamic>? route) {
    final name = route?.settings.name;
    if (name == '/') return _tracker.rootScreenName;
    if (name == 'OnlineAppShell' && _tracker.onlineAppShellScreen != null) {
      return _tracker.onlineAppShellScreen!;
    }
    if (name == 'ProfileScreen' && _tracker.profileTabScreen != null) {
      return _tracker.profileTabScreen!;
    }
    return name == null || name.isEmpty
        ? route?.runtimeType.toString() ?? 'unknown'
        : name;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _tracker.screenViewed(_routeName(route));
    super.didPush(route, previousRoute);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _tracker.screenViewed(_routeName(previousRoute));
    super.didPop(route, previousRoute);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _tracker.screenViewed(_routeName(newRoute));
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
  }
}

class _FieldTypingState {
  int chars = 0;
  int backspaces = 0;
  int autocorrects = 0;
  int pastes = 0;
  int? firstTs;
  int? lastTs;
  int totalGapMs = 0;
  int gaps = 0;

  void register({bool isBackspace = false, bool isAutocorrect = false, bool isPaste = false}) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (lastTs != null) {
      totalGapMs += now - lastTs!;
      gaps++;
    }
    firstTs ??= now;
    lastTs = now;
    if (isBackspace) {
      backspaces++;
    } else if (isPaste) {
      pastes++;
    } else {
      chars++;
    }
    if (isAutocorrect) autocorrects++;
  }

  double get charsPerSec {
    if (firstTs == null || lastTs == null || lastTs == firstTs) return 0;
    return chars / ((lastTs! - firstTs!) / 1000);
  }

  double get avgGapMs => gaps == 0 ? 0 : totalGapMs / gaps;
}
