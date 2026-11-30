// lib/core/beast/eternal/eternal_learning.dart
//
// 🐺 الفصل الخامس: النموذج الحيّ (The Learning Model)
// التعلم في 5 مستويات سرعة + تحديث لحظي على كل حدث.
//
// PHASE 4 — SINGLE LEARNING PATH (read before changing this file):
// There is exactly ONE engine that learns from a semantic event:
// BeastUltimate (brain.ingest + Thompson + LinUCB, with BeastBrain's
// own FTRL configuration). Every UI path reaches it exactly once —
// either directly (BeastEventGateway -> BeastUltimate) or through
// BeastTracker, which calls BeastUltimate AND mirrors the event into
// Eternal for storage.
//
// The old code ALSO updated the same Brain here, in
// InstantLearningEngine.learn(): a second FTRL update with DIFFERENT
// hyperparameters (l1 = 0.1 here vs 0.001 in BeastBrain), a second
// Thompson update, and a second, private LinUCB map whose arms were
// never used by the ranker. Every mirrored event was therefore
// counted twice, with inconsistent weights, and session interests
// were promoted into long-term interests a second time by the
// minute timer. That duplicate path is REMOVED, not moved:
// learn() is now a documented no-op kept only so existing callers
// do not break, and the minute timer only prunes (never promotes).
// Eternal still persists every event and still aggregates interests
// into the Eternal tables (see EternalMemoryEngine.persist) — that
// is storage, not a second Brain update, and it stays.
// If a second learning engine is ever wanted, it must REPLACE
// BeastUltimate's learning, never run beside it.

import 'dart:async';

import '../beast.dart';
import 'eternal_events.dart';

/// محرك التعلم اللحظي — كل حدث يُحدّث النموذج فورًا.
class InstantLearningEngine {
  InstantLearningEngine._();
  static final InstantLearningEngine instance = InstantLearningEngine._();

  BeastUltimate get _beast => BeastUltimate();

  Timer? _tickTimer;     // SPEED LAYER 1: كل 10 ثوان
  Timer? _minuteTimer;   // SPEED LAYER 2: كل دقيقة
  int _tickCount = 0;

  /// ابدأ طبقات السرعة.
  void start() {
    _tickTimer ??=
        Timer.periodic(const Duration(seconds: 10), (_) => _tick());
    _minuteTimer ??=
        Timer.periodic(const Duration(minutes: 1), (_) => _minute());
  }

  void stop() {
    _tickTimer?.cancel();
    _minuteTimer?.cancel();
    _tickTimer = null;
    _minuteTimer = null;
  }

  // ---------------------------------------------------------------------------
  // تعلم على كل حدث — PHASE 4: intentionally a no-op (see header).
  //
  // DO NOT re-add a Brain/Thompson/LinUCB update here. The event has
  // already been learned exactly once by BeastUltimate by the time it
  // reaches Eternal (BeastTracker mirrors AFTER calling BeastUltimate;
  // the Gateway calls BeastUltimate directly). Any update here would
  // be the second count of the same event.
  // ---------------------------------------------------------------------------

  Future<void> learn(EternalEvent event) async {
    // No-op by design. Kept as a public method so EternalTracker and
    // any future single-engine hook can call it without a signature
    // change; it must never mutate Brain, Thompson, LinUCB, or the
    // session interests.
    return;
  }

  // ---------------------------------------------------------------------------
  // SPEED LAYER 1: TICK (10 ثوان) — decay, prune, persist, rerank
  // ---------------------------------------------------------------------------

  Future<void> _tick() async {
    _tickCount++;
    if (!_beast.ready) return;
    final brain = _beast.brain;

    // decay لاهتمامات الجلسة
    brain.sessionInterests.updateAll((_, v) => v * 0.98);
    brain.sessionDislikes.updateAll((_, v) => v * 0.98);

    // prune: احذف ما اقترب من الصفر
    brain.sessionInterests.removeWhere((_, v) => v.abs() < 0.01);
    brain.sessionDislikes.removeWhere((_, v) => v.abs() < 0.01);
  }

  // ---------------------------------------------------------------------------
  // SPEED LAYER 2: MINUTE — prune only (Phase 4).
  //
  // The old code PROMOTED strong session interests into the long-term
  // interests map here (brain.interests[tag] += v * 0.1). That was a
  // second count: BeastBrain.ingest already adds the same event to
  // BOTH interests and sessionInterests at learn time. Promotion is
  // removed; this timer now only drops near-zero session values.
  // ---------------------------------------------------------------------------

  Future<void> _minute() async {
    if (!_beast.ready) return;
    final brain = _beast.brain;

    brain.sessionInterests.removeWhere((_, v) => v.abs() < 0.01);
    brain.sessionDislikes.removeWhere((_, v) => v.abs() < 0.01);
  }
}
