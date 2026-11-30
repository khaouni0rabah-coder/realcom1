// lib/core/beast/beast_tracker.dart

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'beast.dart';
import 'eternal/eternal_consent.dart';
import 'eternal/eternal_events.dart';
import 'eternal/eternal_tracker.dart';

/// بوابة آمنة للأحداث التي تستدعيها الشاشات صراحةً.
///
/// لا تعني هذه الواجهة أن كل زر أو وظيفة في التطبيق موصولة تلقائيًا.
/// مراقب التنقل يسجل تغييرات المسارات، بينما مستمع الإيماءات العام
/// يلتقط إيماءة عامة من دون معرفة عنصر الواجهة المستهدف. يجب توصيل كل حدث
/// دلالي (مثل فتح محتوى أو حفظه أو البحث) من موضعه في الواجهة.
///
/// تُرسل الأعمال في الخلفية مع ابتلاع الأخطاء، وتُرفض عند غياب الجاهزية أو
/// الموافقة المناسبة. راجع call sites في الشاشات للتحقق من التغطية الفعلية.
class BeastTracker {
  BeastTracker._();

  static final BeastTracker instance = BeastTracker._();

  BeastUltimate get _beast => BeastUltimate();

  /// مراقب التنقل التلقائي — أضفه إلى MaterialApp.navigatorObservers.
  NavigatorObserver get navigatorObserver =>
      _beast.navigatorObserver;

  /// هل الوحش مستعد لاستقبال الأحداث الآن؟
  bool get isActive =>
      _beast.ready && _beast.analyticsEnabled;

  /// منفذ تنفيذ آمن لأي حدث.
  ///
  /// لا يفعل شيئًا إذا كان الوحش غير جاهز،
  /// ويبتلع أي خطأ حتى لا يتأثر مسار المستخدم.
  void _track(
    String label,
    Future<void> Function(BeastUltimate beast) action,
  ) {
    if (!_beast.ready) {
      return;
    }

    try {
      unawaited(
        action(_beast).catchError(
          (Object error, StackTrace stackTrace) {
            debugPrint(
              'BeastTracker.$label failed: $error',
            );
          },
        ),
      );
    } catch (error) {
      // خطأ متزامن (نادر) — لا نسمح له بالصعود أبدًا.
      debugPrint(
        'BeastTracker.$label sync failure: $error',
      );
    }
  }

  void _mirror(
    EternalEventType type,
    Map<String, dynamic> payload, {
    String subtype = '',
    int priority = 1,
  }) {
    unawaited(_mirrorAsync(
      type,
      payload,
      subtype: subtype,
      priority: priority,
    ));
  }

  Future<void> _mirrorAsync(
    EternalEventType type,
    Map<String, dynamic> payload, {
    String subtype = '',
    int priority = 1,
  }) async {
    try {
      await EternalTracker.instance.recordSemanticEvent(
        type: type,
        payload: payload,
        subtype: subtype,
        priority: priority,
      );
    } catch (error) {
      debugPrint('BeastTracker Eternal mirror failed: $error');
    }
  }

  // ---------------------------------------------------------------------------
  // الشاشات
  // ---------------------------------------------------------------------------

  /// شاشة ظهرت للمستخدم (يُستدعى تلقائيًا عبر navigatorObserver،
  /// ويمكن استدعاؤه يدويًا للشاشات داخل Tabs أو BottomSheets).
  void screenViewed(String screenName) {
    _beast.rememberTrackedScreen(screenName);
    _track(
      'screenViewed',
      (beast) => beast.screen(screenName),
    );
  }

  // ---------------------------------------------------------------------------
  // النقرات
  // ---------------------------------------------------------------------------

  /// نقرة على زر أو عنصر واجهة.
  void tap(
    String name, {
    Map<String, dynamic>? extra,
  }) {
    _track(
      'tap',
      (beast) => beast.button(name, extra: extra),
    );
  }

  // ---------------------------------------------------------------------------
  // دورة المحتوى: ظهور → فتح → مدة → تخطي
  // ---------------------------------------------------------------------------

  void impression({
    required String itemId,
    List<String> tags = const <String>[],
    String? category,
    String? creatorId,
    int position = 0,
    String source = 'unknown',
  }) {
    _mirror(EternalEventType.impression, <String, dynamic>{
      'item_id': itemId,
      'tags': tags,
      if (category != null) 'category': category,
      if (creatorId != null) 'creator_id': creatorId,
      'position': position,
      'source': source,
    });
    _track(
      'impression',
      (beast) => beast.impression(
        itemId: itemId,
        tags: tags,
        category: category,
        creatorId: creatorId,
        position: position,
        source: source,
      ),
    );
  }

  void opened({
    required String itemId,
    List<String> tags = const <String>[],
    String? category,
    String? creatorId,
    int position = 0,
    String source = 'unknown',
  }) {
    _mirror(EternalEventType.open, <String, dynamic>{
      'item_id': itemId,
      'tags': tags,
      if (category != null) 'category': category,
      if (creatorId != null) 'creator_id': creatorId,
      'position': position,
      'source': source,
    });
    _track(
      'opened',
      (beast) => beast.openContent(
        itemId: itemId,
        tags: tags,
        category: category,
        creatorId: creatorId,
        position: position,
        source: source,
      ),
    );
  }

  /// مدة بقاء المستخدم على محتوى (بالمللي ثانية).
  void duration({
    required String itemId,
    required int durationMs,
    List<String> tags = const <String>[],
    String? category,
    String? creatorId,
  }) {
    if (durationMs <= 0) {
      return;
    }

    _mirror(EternalEventType.dwell, <String, dynamic>{
      'item_id': itemId,
      'dwell_ms': durationMs,
      'tags': tags,
      if (category != null) 'category': category,
      if (creatorId != null) 'creator_id': creatorId,
    });

    _track(
      'duration',
      (beast) => beast.duration(
        itemId: itemId,
        durationMs: durationMs,
        tags: tags,
        category: category,
        creatorId: creatorId,
      ),
    );
  }

  /// سحب/تخطي البطاقة بدون تفاعل.
  void swipedAway({
    required String itemId,
    List<String> tags = const <String>[],
  }) {
    _mirror(EternalEventType.close, <String, dynamic>{
      'item_id': itemId,
      'tags': tags,
    }, subtype: 'swiped_away');
    _track(
      'swipedAway',
      (beast) => beast.skip(itemId, tags: tags),
    );
  }

  void hidden({required String itemId, String? reason}) {
    _mirror(EternalEventType.close, <String, dynamic>{
      'item_id': itemId,
    }, subtype: 'hidden');
    _track(
      'hidden',
      (beast) => beast.hide(itemId, reason: reason),
    );
  }

  // ---------------------------------------------------------------------------
  // التفاعلات الدلالية
  // ---------------------------------------------------------------------------

  void _reaction({
    required String reaction,
    required String itemId,
    List<String> tags,
    String? category,
    String? creatorId,
  }) {
    final type = switch (reaction) {
      'like' => EternalEventType.like,
      'unlike' => EternalEventType.unlike,
      'save' => EternalEventType.save,
      'share' => EternalEventType.share,
      _ => EternalEventType.businessEvent,
    };
    _mirror(type, <String, dynamic>{
      'item_id': itemId,
      'reaction': reaction,
      if (tags != null) 'tags': tags,
      if (category != null) 'category': category,
      if (creatorId != null) 'creator_id': creatorId,
    }, subtype: reaction, priority: 2);
    _track(
      'reaction:$reaction',
      (beast) => beast.reaction(
        itemId: itemId,
        reaction: reaction,
        tags: tags,
        category: category,
        creatorId: creatorId,
      ),
    );
  }

  void liked({
    required String itemId,
    List<String> tags = const <String>[],
    String? category,
    String? creatorId,
  }) {
    _reaction(
      reaction: 'like',
      itemId: itemId,
      tags: tags,
      category: category,
      creatorId: creatorId,
    );
  }

  void unliked({
    required String itemId,
    List<String> tags = const <String>[],
    String? category,
    String? creatorId,
  }) {
    _reaction(
      reaction: 'unlike',
      itemId: itemId,
      tags: tags,
      category: category,
      creatorId: creatorId,
    );
  }

  void saved({
    required String itemId,
    List<String> tags = const <String>[],
    String? category,
    String? creatorId,
  }) {
    _reaction(
      reaction: 'save',
      itemId: itemId,
      tags: tags,
      category: category,
      creatorId: creatorId,
    );
  }

  void shared({
    required String itemId,
    List<String> tags = const <String>[],
    String? category,
    String? creatorId,
  }) {
    _reaction(
      reaction: 'share',
      itemId: itemId,
      tags: tags,
      category: category,
      creatorId: creatorId,
    );
  }

  void notInterested({
    required String itemId,
    List<String> tags = const <String>[],
    String? category,
    String? creatorId,
  }) {
    _reaction(
      reaction: 'not_interested',
      itemId: itemId,
      tags: tags,
      category: category,
      creatorId: creatorId,
    );
  }

  // ---------------------------------------------------------------------------
  // التصويت والتعليقات والردود
  // ---------------------------------------------------------------------------

  void voted({
    required String itemId,
    String? option,
    String? category,
    String? creatorId,
  }) {
    _mirror(EternalEventType.businessEvent, <String, dynamic>{
      'item_id': itemId,
      'action': 'vote',
      if (option != null) 'option_id': option,
      if (category != null) 'category': category,
      if (creatorId != null) 'creator_id': creatorId,
    }, subtype: 'vote', priority: 2);
    _track(
      'voted',
      (beast) => beast.vote(
        itemId,
        option: option,
        category: category,
        creatorId: creatorId,
      ),
    );
  }

  void commented({
    required String itemId,
    required String text,
    String? category,
    String? creatorId,
  }) {
    _mirror(EternalEventType.businessEvent, <String, dynamic>{
      'item_id': itemId,
      'action': 'comment',
      if (category != null) 'category': category,
      if (creatorId != null) 'creator_id': creatorId,
    }, subtype: 'comment', priority: 2);
    _track(
      'commented',
      (beast) => beast.comment(
        itemId: itemId,
        text: text,
        category: category,
        creatorId: creatorId,
      ),
    );
  }

  void replied({
    required String itemId,
    String? category,
    String? creatorId,
    String? parentCommentId,
  }) {
    _mirror(EternalEventType.businessEvent, <String, dynamic>{
      'item_id': itemId,
      'action': 'reply',
      'has_parent': parentCommentId != null,
      if (category != null) 'category': category,
      if (creatorId != null) 'creator_id': creatorId,
    }, subtype: 'reply', priority: 2);
    _track(
      'replied',
      (beast) => beast.reply(
        itemId,
        category: category,
        creatorId: creatorId,
        parentCommentId: parentCommentId,
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // الاجتماعي والبحث والإشعارات
  // ---------------------------------------------------------------------------

  void followed({required String userId, String? category}) {
    _mirror(EternalEventType.businessEvent, <String, dynamic>{
      'action': 'follow',
      if (category != null) 'category': category,
    }, subtype: 'follow', priority: 2);
    _track(
      'followed',
      (beast) => beast.follow(userId, category: category),
    );
  }

  void unfollowed({required String userId}) {
    _mirror(EternalEventType.businessEvent, const <String, dynamic>{
      'action': 'unfollow',
    }, subtype: 'unfollow', priority: 2);
    _track(
      'unfollowed',
      (beast) => beast.button(
        'unfollow',
        extra: <String, dynamic>{'target_user': userId},
      ),
    );
  }

  void searched({required String query, int resultCount = 0}) {
    final trimmed = query.trim();

    if (trimmed.isEmpty) {
      return;
    }

    _mirror(EternalEventType.businessEvent, <String, dynamic>{
      'action': 'search',
      'query_length': trimmed.length,
      'result_count': resultCount,
    }, subtype: 'search');

    _track(
      'searched',
      (beast) => beast.search(trimmed, resultCount: resultCount),
    );
  }

  void notificationOpened(String notificationId) {
    if (!BeastConsentService.instance.allowsExperienceTracking) return;
    _mirror(EternalEventType.notificationOpened, const <String, dynamic>{},
        subtype: 'notification_open');
    _track(
      'notificationOpened',
      (beast) => beast.notificationOpened(notificationId),
    );
  }

  // ---------------------------------------------------------------------------
  // الجلسة والحساب
  // ---------------------------------------------------------------------------

  /// دخول مستخدم — يرسل حدثًا دلاليًا، بينما ربط الهوية نفسه
  /// مسؤولية BeastUserSession.
  void loggedIn(String userId) {
    _mirror(EternalEventType.businessEvent, const <String, dynamic>{
      'action': 'login',
    }, subtype: 'login');
    _track(
      'loggedIn',
      (beast) => beast.button(
        'auth_login',
        extra: <String, dynamic>{'user_id': userId},
      ),
    );
  }

  Future<void> loggedOut(String userId) async {
    await _mirrorAsync(EternalEventType.businessEvent, const <String, dynamic>{
      'action': 'logout',
    }, subtype: 'logout');
    if (!_beast.ready) return;
    try {
      await _beast.button(
        'auth_logout',
        extra: <String, dynamic>{'user_id': userId},
      );
    } catch (error) {
      debugPrint('BeastTracker.loggedOut failed: $error');
    }
  }

  void accountSwitched({
    required String fromUserId,
    required String toUserId,
  }) {
    _mirror(EternalEventType.businessEvent, const <String, dynamic>{
      'action': 'account_switch',
    }, subtype: 'account_switch');
    _track(
      'accountSwitched',
      (beast) => beast.button(
        'auth_switch',
        extra: <String, dynamic>{
          'from_user_id': fromUserId,
          'to_user_id': toUserId,
        },
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // التحكم في التوصيات (واجهة المستخدم)
  // ---------------------------------------------------------------------------

  void moreLikeThis({
    required String itemId,
    List<String> tags = const <String>[],
  }) {
    _track(
      'moreLikeThis',
      (beast) => beast.moreLikeThis(itemId, tags: tags),
    );
  }

  void lessLikeThis({
    required String itemId,
    List<String> tags = const <String>[],
  }) {
    _track(
      'lessLikeThis',
      (beast) => beast.lessLikeThis(itemId, tags: tags),
    );
  }

  void recommendationFeedback({
    required String itemId,
    required String feedback,
  }) {
    _track(
      'recommendationFeedback',
      (beast) => beast.recommendationFeedback(
        itemId,
        feedback: feedback,
      ),
    );
  }
}
