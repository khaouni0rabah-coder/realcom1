// lib/core/beast/eternal/eternal_memory.dart
//
// 🐺 الفصل الثالث: الذاكرة الأبدية (The Eternal Memory)
// الطبقات الخمس: Instant → Session → Recent → Historical → Eternal.
//
// نظام "لا نسيان" الحقيقي:
// - SQLite WAL = آمن ضد الانهيار
// - كل حدث له event_id (idempotent)
// - تخزين محلي قبل الشبكة
// - Retry مع exponential backoff

import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'eternal_events.dart';
import 'eternal_identity.dart';

/// الذاكرة الأبدية — الوحش الذي لا ينسى.
class EternalMemoryEngine {
  EternalMemoryEngine._();
  static final EternalMemoryEngine instance = EternalMemoryEngine._();

  Database? _db;

  // ═══ LAYER 1: INSTANT (Ring Buffer في RAM، آخر 1000 حدث) ═══
  final Queue<EternalEvent> _instantBuffer = Queue<EternalEvent>();
  static const int _instantCapacity = 1000;

  // ═══ LAYER 2: SESSION ═══
  String? _currentSessionId;
  int _sessionEventsCount = 0;
  final List<String> _sessionScreens = <String>[];
  DateTime? _sessionStart;

  bool _initialized = false;

  bool get initialized => _initialized;
  String? get currentSessionId => _currentSessionId;
  List<EternalEvent> get instantEvents =>
      List<EternalEvent>.unmodifiable(_instantBuffer);

  // ---------------------------------------------------------------------------
  // INIT — Schema كامل (الطبقات 2-5)
  // ---------------------------------------------------------------------------

  Future<void> init(Database db) async {
    if (_initialized) return;
    _db = db;

    await db.execute('PRAGMA journal_mode=WAL'); // آمن ضد الانهيار

    // LAYER 2: SESSION
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sessions (
        session_id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        started_at INTEGER NOT NULL,
        ended_at INTEGER,
        duration_ms INTEGER,
        events_count INTEGER DEFAULT 0,
        screens_visited TEXT,
        features_used TEXT,
        quality_score REAL,
        ended_reason TEXT
      )
    ''');

    // LAYER 3: RECENT
    await db.execute('''
      CREATE TABLE IF NOT EXISTS events (
        event_id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        session_id TEXT NOT NULL,
        event_type TEXT NOT NULL,
        subtype TEXT,
        device_ts INTEGER NOT NULL,
        server_ts INTEGER,
        payload TEXT NOT NULL,
        context TEXT,
        priority INTEGER DEFAULT 1,
        flags TEXT,
        uploaded INTEGER DEFAULT 0,
        retry_count INTEGER DEFAULT 0,
        created_at INTEGER NOT NULL
      )
    ''');
    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_events_upload ON events(uploaded, priority DESC, created_at)');
    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_events_session ON events(session_id)');
    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_events_user_time ON events(user_id, device_ts DESC)');

    // LAYER 4: HISTORICAL
    await db.execute('''
      CREATE TABLE IF NOT EXISTS user_interests (
        user_id TEXT NOT NULL,
        interest_type TEXT NOT NULL,
        interest_key TEXT NOT NULL,
        weight REAL NOT NULL,
        confidence REAL NOT NULL,
        first_seen INTEGER NOT NULL,
        last_seen INTEGER NOT NULL,
        evidence_count INTEGER DEFAULT 0,
        decay_factor REAL DEFAULT 1.0,
        PRIMARY KEY (user_id, interest_type, interest_key)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS user_behaviors (
        user_id TEXT NOT NULL,
        behavior_type TEXT NOT NULL,
        behavior_data TEXT NOT NULL,
        confidence REAL NOT NULL,
        updated_at INTEGER NOT NULL,
        PRIMARY KEY (user_id, behavior_type)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS user_experiences (
        experience_id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        item_id TEXT NOT NULL,
        event_type TEXT NOT NULL,
        reward REAL NOT NULL,
        prediction REAL NOT NULL,
        error REAL NOT NULL,
        features TEXT NOT NULL,
        context TEXT NOT NULL,
        model_version TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        uploaded INTEGER DEFAULT 0
      )
    ''');
    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_exp_user_time ON user_experiences(user_id, created_at DESC)');

    // LAYER 5: ETERNAL — لا يُحذف إلا بطلب المستخدم
    await db.execute('''
      CREATE TABLE IF NOT EXISTS eternal_profile (
        user_id TEXT PRIMARY KEY,
        total_sessions INTEGER DEFAULT 0,
        total_time_ms INTEGER DEFAULT 0,
        total_events INTEGER DEFAULT 0,
        first_seen INTEGER NOT NULL,
        last_seen INTEGER NOT NULL,
        lifetime_value_score REAL,
        churn_risk REAL,
        segment TEXT,
        behavioral_dna TEXT,
        privacy_budget_used REAL DEFAULT 0,
        created_at INTEGER NOT NULL
      )
    ''');
    // الهوية الأبدية
    await db.execute('''
      CREATE TABLE IF NOT EXISTS eternal_identity (
        user_id TEXT PRIMARY KEY,
        identity_json TEXT NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');

    _initialized = true;
  }

  // ---------------------------------------------------------------------------
  // الجلسات
  // ---------------------------------------------------------------------------

  Future<void> startSession(String userId) async {
    _currentSessionId = UuidV7.next();
    _sessionEventsCount = 0;
    _sessionScreens.clear();
    _sessionStart = DateTime.now();
    await _db?.insert('sessions', <String, dynamic>{
      'session_id': _currentSessionId,
      'user_id': userId,
      'started_at': _sessionStart!.millisecondsSinceEpoch,
      'events_count': 0,
    });
  }

  Future<void> endSession(String reason) async {
    final sid = _currentSessionId;
    final start = _sessionStart;
    if (sid == null || start == null) return;
    final duration = DateTime.now().difference(start);
    EternalIdentityEngine.instance.onSessionEnd(duration);
    await _db?.update(
      'sessions',
      <String, dynamic>{
        'ended_at': DateTime.now().millisecondsSinceEpoch,
        'duration_ms': duration.inMilliseconds,
        'events_count': _sessionEventsCount,
        'screens_visited': jsonEncode(_sessionScreens),
        'ended_reason': reason,
      },
      where: 'session_id = ?',
      whereArgs: <Object?>[sid],
    );
    _currentSessionId = null;
  }

  // ---------------------------------------------------------------------------
  // الكتابة الدائمة — كل حدث يُكتب في 3 أماكن
  // ---------------------------------------------------------------------------

  Future<void> persist(
    EternalEvent event, {
    bool updateLearning = true,
  }) async {
    // Layer 1: Instant
    _instantBuffer.add(event);
    if (_instantBuffer.length > _instantCapacity) {
      _instantBuffer.removeFirst();
    }

    if (event.type == EternalEventType.screenEnter ||
        event.type == EternalEventType.impression) {
      final screen = event.payload['screen'] ?? event.payload['item_id'];
      if (screen != null) _sessionScreens.add(screen.toString());
    }
    _sessionEventsCount++;

    // Layer 2 & 3: SQLite (idempotent عبر event_id PRIMARY KEY)
    final db = _db;
    if (db != null) {
      await db.insert(
        'events',
        <String, dynamic>{
          'event_id': event.eventId,
          'user_id': event.userId,
          'session_id': event.sessionId,
          'event_type': event.type.name,
          'subtype': event.subtype,
          'device_ts': event.deviceTimestamp,
          'payload': jsonEncode(event.payload),
          'context': jsonEncode(event.context),
          'priority': event.priority,
          'flags': jsonEncode(event.flags),
          'created_at': DateTime.now().millisecondsSinceEpoch,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }

    // Layer 4 & 5: تحديثات تزايدية
    if (updateLearning) {
      await _updateInterestGraph(event);
      await _updateBehavioralDNA(event);
      await _updateEternalProfile(event);
    }
  }

  // ---------------------------------------------------------------------------
  // Layer 4: رسم الاهتمامات الحيّ
  // ---------------------------------------------------------------------------

  Future<void> _updateInterestGraph(EternalEvent event) async {
    final db = _db;
    final itemId = event.payload['item_id'];
    if (db == null || itemId == null) return;

    final reward = _rewardFor(event.type);
    if (reward == 0) return;

    final now = DateTime.now().millisecondsSinceEpoch;
    final key = itemId.toString();

    await db.rawInsert('''
      INSERT INTO user_interests
        (user_id, interest_type, interest_key, weight, confidence,
         first_seen, last_seen, evidence_count, decay_factor)
      VALUES (?, 'item', ?, ?, 0.5, ?, ?, 1, 1.0)
      ON CONFLICT(user_id, interest_type, interest_key) DO UPDATE SET
        weight = MIN(10.0, MAX(-10.0, weight + ?)),
        confidence = MIN(1.0, confidence + 0.05),
        last_seen = ?,
        evidence_count = evidence_count + 1
    ''', <Object?>[event.userId, key, reward, now, now, reward, now]);

    final tags = event.payload['tags'];
    if (tags is List) {
      for (final tag in tags) {
        await db.rawInsert('''
          INSERT INTO user_interests
            (user_id, interest_type, interest_key, weight, confidence,
             first_seen, last_seen, evidence_count, decay_factor)
          VALUES (?, 'tag', ?, ?, 0.3, ?, ?, 1, 1.0)
          ON CONFLICT(user_id, interest_type, interest_key) DO UPDATE SET
            weight = MIN(10.0, MAX(-10.0, weight + ?)),
            last_seen = ?,
            evidence_count = evidence_count + 1
        ''', <Object?>[event.userId, tag.toString(), reward * 0.5, now, now, reward * 0.5, now]);
      }
    }
  }

  double _rewardFor(EternalEventType type) {
    switch (type) {
      case EternalEventType.like:
      case EternalEventType.save:
        return 2.0;
      case EternalEventType.share:
        return 2.5;
      case EternalEventType.open:
        return 1.0;
      case EternalEventType.dwell:
        return 0.5;
      case EternalEventType.unlike:
      case EternalEventType.report:
        return -2.0;
      default:
        return 0.0;
    }
  }

  // ---------------------------------------------------------------------------
  // Layer 5: الحمض النووي + الملف الأبدي
  // ---------------------------------------------------------------------------

  Future<void> _updateBehavioralDNA(EternalEvent event) async {
    final dna = EternalIdentityEngine.instance.identity?.dna;
    if (dna == null) return;
    final p = event.payload;
    dna.observe(
      typingSpeed: (p['chars_per_sec'] as num?)?.toDouble(),
      typingErrors: (p['error_rate'] as num?)?.toDouble(),
      scrollVelocity: (p['velocity'] as num?)?.toDouble(),
      tapDuration: (p['duration_ms'] as num?)?.toDouble(),
    );
  }

  int _eternalUpdateCounter = 0;

  Future<void> _updateEternalProfile(EternalEvent event) async {
    final db = _db;
    if (db == null) return;
    // تحديث دفعات (كل 50 حدث) لتوفير الكتابة
    if (++_eternalUpdateCounter % 50 != 0) return;

    final now = DateTime.now().millisecondsSinceEpoch;
    final dna = EternalIdentityEngine.instance.identity?.dna;
    await db.rawInsert('''
      INSERT INTO eternal_profile
        (user_id, total_sessions, total_time_ms, total_events,
         first_seen, last_seen, behavioral_dna, created_at)
      VALUES (?, 0, 0, 50, ?, ?, ?, ?)
      ON CONFLICT(user_id) DO UPDATE SET
        total_events = total_events + 50,
        last_seen = ?,
        behavioral_dna = ?
    ''', <Object?>[
      event.userId, now, now, jsonEncode(dna?.toJson() ?? {}), now,
      now, jsonEncode(dna?.toJson() ?? {}),
    ]);
  }

  // ---------------------------------------------------------------------------
  // حفظ الهوية الأبدية
  // ---------------------------------------------------------------------------

  Future<void> persistIdentity(EternalIdentity identity) async {
    await _db?.insert(
      'eternal_identity',
      <String, dynamic>{
        'user_id': identity.userId,
        'identity_json': jsonEncode(identity.toJson()),
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // ---------------------------------------------------------------------------
  // قراءات للوحة التحكم (الفصل السادس)
  // ---------------------------------------------------------------------------

  Future<List<Map<String, Object?>>> topInterests(String userId,
      {int limit = 20}) async {
    return await _db?.query(
          'user_interests',
          where: 'user_id = ?',
          whereArgs: <Object?>[userId],
          orderBy: 'weight DESC',
          limit: limit,
        ) ??
        <Map<String, Object?>>[];
  }

  Future<int> eventsLastHour(String userId) async {
    final since =
        DateTime.now().subtract(const Duration(hours: 1)).millisecondsSinceEpoch;
    final rows = await _db?.rawQuery(
      'SELECT COUNT(*) AS c FROM events WHERE user_id = ? AND device_ts > ?',
      <Object?>[userId, since],
    );
    return (rows?.first['c'] as int?) ?? 0;
  }

  /// Pending (not yet uploaded) events for ONE user only.
  ///
  /// Phase 4: the old signature had no user filter, so the batch
  /// sender would have uploaded every user's events together — a
  /// cross-user leak the moment a server was configured. Callers must
  /// pass the current user id; [userId] is optional only so legacy
  /// call sites keep compiling, and the sender always passes it.
  Future<List<Map<String, Object?>>> pendingUpload(
      {String? userId, int limit = 2000}) async {
    final normalized = userId?.trim() ?? '';
    if (normalized.isNotEmpty) {
      return await _db?.query(
            'events',
            where: 'uploaded = 0 AND user_id = ?',
            whereArgs: <Object?>[normalized],
            orderBy: 'priority DESC, created_at ASC',
            limit: limit,
          ) ??
          <Map<String, Object?>>[];
    }
    return await _db?.query(
          'events',
          where: 'uploaded = 0',
          orderBy: 'priority DESC, created_at ASC',
          limit: limit,
        ) ??
        <Map<String, Object?>>[];
  }

  Future<void> markUploaded(List<String> eventIds) async {
    if (eventIds.isEmpty) return;
    final db = _db;
    if (db == null) return;
    final batch = db.batch();
    for (final id in eventIds) {
      batch.update('events', <String, dynamic>{'uploaded': 1},
          where: 'event_id = ?', whereArgs: <Object?>[id]);
    }
    await batch.commit(noResult: true);
    // Phase 4: retention — uploaded rows are now safe to age out
    // (see pruneRetention). One cheap delete per successful batch.
    await pruneRetention();
  }

  // ---------------------------------------------------------------------------
  // Phase 4 — RETENTION / TTL (the document's Layer TTLs, implemented
  // honestly for a local-only build):
  // * Layer 1 (Instant ring buffer): already capped at 1000 events.
  // * Layer 3 (Recent events table): uploaded events older than
  //   [maxAge] (default 7 days) are deleted. They have already been
  //   delivered to the server (uploaded = 1); keeping them forever
  //   would grow the local DB without bound.
  // * NOT deleted here: events that were never uploaded (uploaded = 0)
  //   — deleting them would lose data that was never delivered — and
  //   NOT the Layer 5 eternal_profile aggregates (counts, not events;
  //   they are only removed by an explicit user deleteEverything).
  // * Layer 4 (Historical, 2 years) has no server to sync to in this
  //   build, so its rows live in the same events table and follow the
  //   same rule once uploaded.
  // ---------------------------------------------------------------------------

  /// Delete uploaded events older than [maxAge]. Returns rows deleted.
  Future<int> pruneRetention({
    Duration maxAge = const Duration(days: 7),
    DateTime? now,
  }) async {
    final db = _db;
    if (db == null) return 0;
    final cutoff = (now ?? DateTime.now())
        .subtract(maxAge)
        .millisecondsSinceEpoch;
    return await db.delete(
      'events',
      where: 'uploaded = 1 AND created_at < ?',
      whereArgs: <Object?>[cutoff],
    );
  }

  // ---------------------------------------------------------------------------
  // Phase 2 — edit interests from the User Control Panel.
  // ---------------------------------------------------------------------------

  /// Remove one learned interest (user edit: "I am not interested in this").
  Future<void> deleteInterest(
    String userId,
    String interestType,
    String interestKey,
  ) async {
    await _db?.delete(
      'user_interests',
      where: 'user_id = ? AND interest_type = ? AND interest_key = ?',
      whereArgs: <Object?>[userId, interestType, interestKey],
    );
  }

  // ---------------------------------------------------------------------------
  // 🗑️ حذف بضغطة واحدة (USER IS KING)
  // ---------------------------------------------------------------------------

  Future<void> deleteEventsInRange(String userId, int fromTs, int toTs) async {
    await _db?.delete('events',
        where: 'user_id = ? AND device_ts BETWEEN ? AND ?',
        whereArgs: <Object?>[userId, fromTs, toTs]);
  }

  Future<void> deleteSession(String sessionId) async {
    await _db?.delete('events',
        where: 'session_id = ?', whereArgs: <Object?>[sessionId]);
    await _db?.delete('sessions',
        where: 'session_id = ?', whereArgs: <Object?>[sessionId]);
    // Phase 4: the in-memory ring buffer is a layer too — a deleted
    // session must not survive there either. Session ids are UUIDv7,
    // so matching on session_id alone cannot hit another user's data.
    _instantBuffer.removeWhere((event) => event.sessionId == sessionId);
    if (_currentSessionId == sessionId) {
      _currentSessionId = null;
      _sessionEventsCount = 0;
      _sessionScreens.clear();
    }
  }

  /// حذف كل شيء — بما فيه الطبقة الأبدية. حق المستخدم المطلق.
  Future<void> deleteEverything(String userId) async {
    final db = _db;
    if (db != null) {
      final batch = db.batch();
      batch.delete('events', where: 'user_id = ?', whereArgs: <Object?>[userId]);
      batch.delete('sessions', where: 'user_id = ?', whereArgs: <Object?>[userId]);
      batch.delete('user_interests',
          where: 'user_id = ?', whereArgs: <Object?>[userId]);
      batch.delete('user_behaviors',
          where: 'user_id = ?', whereArgs: <Object?>[userId]);
      batch.delete('user_experiences',
          where: 'user_id = ?', whereArgs: <Object?>[userId]);
      batch.delete('eternal_profile',
          where: 'user_id = ?', whereArgs: <Object?>[userId]);
      batch.delete('eternal_identity',
          where: 'user_id = ?', whereArgs: <Object?>[userId]);
      await batch.commit(noResult: true);
    }
    _instantBuffer.removeWhere((event) => event.userId == userId);
    _sessionEventsCount = 0;
    _sessionScreens.clear();
    // Phase 4: the batched profile-update counter belongs to the
    // deleted user too; a fresh user must start counting from zero.
    _eternalUpdateCounter = 0;
  }

  // ---------------------------------------------------------------------------
  // 🎁 تصدير كامل (GDPR machine-readable)
  // ---------------------------------------------------------------------------

  Future<Map<String, dynamic>> exportAll(String userId) async {
    final db = _db;
    if (db == null) return <String, dynamic>{};
    return <String, dynamic>{
      'exported_at': DateTime.now().toIso8601String(),
      'user_id': userId,
      'identity': await db.query('eternal_identity',
          where: 'user_id = ?', whereArgs: <Object?>[userId]),
      'profile': await db.query('eternal_profile',
          where: 'user_id = ?', whereArgs: <Object?>[userId]),
      'interests': await db.query('user_interests',
          where: 'user_id = ?', whereArgs: <Object?>[userId]),
      'behaviors': await db.query('user_behaviors',
          where: 'user_id = ?', whereArgs: <Object?>[userId]),
      'sessions': await db.query('sessions',
          where: 'user_id = ?', whereArgs: <Object?>[userId]),
      'events_count': Sqflite.firstIntValue(await db.rawQuery(
          'SELECT COUNT(*) FROM events WHERE user_id = ?',
          <Object?>[userId])),
    };
  }
}
