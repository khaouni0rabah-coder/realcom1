import 'package:flutter/material.dart';

import '../../core/auth/auth_session.dart';
import '../../core/beast/beast_event_gateway.dart';
import '../../core/beast/beast_recommendation_service.dart';
import '../../core/beast/eternal/eternal_tracker.dart';
import '../../core/online/feed_interaction_store.dart';
import '../../core/online/question_pack_store.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/categories.dart';
import '../../core/utils/haptics.dart';
import '../../data/mock_online_data.dart';
import '../../models/feed_card.dart';
import '../../models/publisher.dart';
import '../../models/question.dart';
import '../../widgets/liquid_background.dart';
import '../../widgets/liquid_glass_container.dart';
import '../../widgets/swipeable_card.dart';
import '../../widgets/visible_fraction_tracker.dart';
import '../profile/profile_screen.dart';
import 'pack_question_flow_screen.dart';
import 'publisher_wheel_screen.dart';

class OnlineFeedScreen extends StatefulWidget {
  const OnlineFeedScreen({
    super.key,
  });

  @override
  State<OnlineFeedScreen> createState() =>
      _OnlineFeedScreenState();
}

class _OnlineFeedScreenState
    extends State<OnlineFeedScreen> {
  final _packStore =
      QuestionPackStore.instance;

  final _session =
      AuthSession.instance;

  final _interactions =
      FeedInteractionStore.instance;

  final Set<String> _impressionLogged = {};

  late List<FeedCard> _cards;

  int _currentIndex = 0;

  bool _isTransitioning = false;

  double _dragProgress = 0.0;

  /// When the current card became visible, for dwell measurement.
  DateTime _currentCardShownAt = DateTime.now();

  /// Last measured visible fraction (0.0..1.0) of the current card,
  /// from VisibleFractionTracker. 1.0 until the first measurement.
  double _currentCardVisibility = 1.0;

  @override
  void initState() {
    super.initState();

    _rebuildFeed();
  }

  /// Phase 2: log how long the current card was looked at before the user
  /// moved on. Dwell only — no text, no coordinates.
  void _logDwellForCurrent() {
    if (_cards.isEmpty ||
        _currentIndex < 0 ||
        _currentIndex >= _cards.length) {
      return;
    }
    final card = _cards[_currentIndex];
    final dwellMs =
        DateTime.now().difference(_currentCardShownAt).inMilliseconds;
    if (dwellMs <= 0) return;
    BeastEventGateway.instance.contentDuration(
      itemId: card.question.id,
      durationMs: dwellMs,
      tags: card.question.hashtags,
      category: card.question.categoryId.toString(),
      creatorId: card.publisher.id,
    );
    // Phase 4: the visibility-aware dwell record. contentDuration
    // above is the learning signal; this Eternal record carries the
    // measured visible fraction (50%/100% thresholds from
    // VisibleFractionTracker). It does not learn twice: Eternal's
    // InstantLearningEngine no longer updates the Brain (single
    // learning path — see eternal_learning.dart).
    EternalTracker.instance.dwell(
      itemId: card.question.id,
      dwellMs: dwellMs,
      visibilityPercent: _currentCardVisibility * 100,
      tags: card.question.hashtags,
      category: card.question.categoryId.toString(),
    );
  }

  /// Phase 4: an impression is only real once the card is actually
  /// visible. The old code logged it from inside build() the first
  /// time the card was laid out, even if it was mostly off-screen.
  /// The tracker reports threshold crossings (50% / 100%); the
  /// impression is logged the first time >= 50% is visible.
  void _onCardVisibility(FeedCard card, double fraction) {
    if (!mounted) return;
    _currentCardVisibility = fraction;
    if (fraction < 0.5) return;
    if (_impressionLogged.contains(card.id)) return;
    _impressionLogged.add(card.id);
    BeastEventGateway.instance.contentImpression(
      itemId: card.question.id,
      tags: card.question.hashtags,
      category: card.question.categoryId.toString(),
      creatorId: card.publisher.id,
      position: _currentIndex,
      source: 'online_feed',
    );
  }

  // ─────────────────────────────────────
  // Feed data
  // ─────────────────────────────────────

  void _rebuildFeed() {
    final cards = <FeedCard>[];

    // Built-in packs.
    for (final pack
        in MockOnlineData.packs) {
      if (pack.questions.isEmpty) {
        continue;
      }

      if (_interactions.isNotInterested(
        'pack_card_${pack.id}',
      )) {
        continue;
      }

      Publisher? publisher;

      for (final item
          in MockOnlineData.publishers) {
        if (item.id ==
            pack.publisherId) {
          publisher = item;
          break;
        }
      }

      if (publisher == null) {
        continue;
      }

      cards.add(
        FeedCard(
          id:
              'pack_card_${pack.id}',
          publisher:
              publisher,
          pack:
              pack,
          question:
              pack.questions.first,
        ),
      );
    }

    // User-created packs.
    for (final pack
        in _packStore.publishedPacks) {
      if (pack.questions.isEmpty) {
        continue;
      }

      if (_interactions.isNotInterested(
        'pack_card_${pack.id}',
      )) {
        continue;
      }

      final author =
          _session.findUser(
        pack.publisherId,
      );

      if (author == null) {
        continue;
      }

      final category =
          AppCategories.byId(
        pack.questions
            .first
            .categoryId,
      );

      final publisher =
          Publisher(
        id: author.id,
        name:
            author.displayName,
        handle:
            '@${author.username}',
        accentColor:
            category.color,
      );

      cards.add(
        FeedCard(
          id:
              'pack_card_${pack.id}',
          publisher:
              publisher,
          pack:
              pack,
          question:
              pack.questions.first,
        ),
      );
    }

    _cards = cards;

    if (_cards.isEmpty) {
      _currentIndex = 0;
      return;
    }

    if (_currentIndex >=
        _cards.length) {
      _currentIndex =
          _cards.length - 1;
    }

    // Phase 4: order the cards with Beast instead of ignoring it.
    // BeastRecommendationService.rankInBackground falls back to the
    // grouping order above when Beast is not ready or personalization
    // is off, so the feed can never come back empty or crash here.
    _rankFeedCards();
  }

  /// Order [_cards] with Beast's ranking (async, background).
  void _rankFeedCards() {
    if (_cards.length < 2) return;
    BeastRecommendationService.instance.rankInBackground<FeedCard>(
      items: List<FeedCard>.of(_cards),
      idOf: (c) => c.question.id,
      tagsOf: (c) => c.question.hashtags,
      categoryOf: (c) => c.question.categoryId.toString(),
      creatorIdOf: (c) => c.publisher.id,
      context: 'online_feed',
      isAlive: () => mounted,
      onRanked: (ranked) {
        setState(() {
          _cards = ranked;
          if (_currentIndex >= _cards.length) {
            _currentIndex = _cards.length - 1;
          }
          _currentCardShownAt = DateTime.now();
          _currentCardVisibility = 1.0;
        });
      },
    );
  }

  // ─────────────────────────────────────
  // Swipe
  // ─────────────────────────────────────

  void _markInterested(
    FeedCard card,
  ) {
    if (_isTransitioning) {
      return;
    }

    _logDwellForCurrent();

    _interactions.markInterested(
      card.id,
    );

    BeastEventGateway.instance.liked(
      itemId: card.question.id,
      tags: card.question.hashtags,
      category:
          card.question.categoryId.toString(),
      creatorId:
          card.publisher.id,
    );

    Haptics.light();

    _showNextPack();
  }

  void _markNotInterested(
    FeedCard card,
  ) {
    if (_isTransitioning) {
      return;
    }

    _logDwellForCurrent();

    _interactions.markNotInterested(
      card.id,
    );

    BeastEventGateway.instance.contentSkipped(
      itemId: card.question.id,
      tags: card.question.hashtags,
    );

    Haptics.light();

    _showNextPack();
  }

  void _showNextPack() {
    if (_isTransitioning) {
      return;
    }

    setState(() {
      _isTransitioning = true;
    });

    if (_currentIndex <
        _cards.length) {
      setState(() {
        _currentIndex++;
        _dragProgress = 0.0;
        _isTransitioning = false;
        _currentCardShownAt = DateTime.now();
        _currentCardVisibility = 1.0;
      });
    }
  }

  // ─────────────────────────────────────
  // Save
  // ─────────────────────────────────────

  void _toggleSave(
    FeedCard card,
  ) {
    final wasSaved =
        _interactions.isSaved(
      card.id,
    );

    setState(() {
      _interactions.toggleSave(
        card.id,
      );
    });

    BeastEventGateway.instance.saved(
      itemId: card.question.id,
      tags: card.question.hashtags,
      category:
          card.question.categoryId.toString(),
      creatorId:
          card.publisher.id,
    );

    Haptics.medium();

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration:
              const Duration(
            milliseconds: 1200,
          ),
          backgroundColor:
              AppColors.surface,
          content: Text(
            wasSaved
                ? 'تم الحذف من المحفوظات'
                : 'تم الحفظ للإجابة لاحقًا',
            style:
                AppTextStyles
                    .bodyMedium,
          ),
          behavior:
              SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(
            borderRadius:
                BorderRadius.circular(
              14,
            ),
          ),
        ),
      );
  }

  // ─────────────────────────────────────
  // Open Pack
  // ─────────────────────────────────────

  Future<void> _openQuestion(
    FeedCard card,
  ) async {
    _logDwellForCurrent();

    _interactions.markOpened(
      card.id,
    );

    BeastEventGateway.instance.contentOpened(
      itemId: card.question.id,
      tags: card.question.hashtags,
      category:
          card.question.categoryId.toString(),
      creatorId:
          card.publisher.id,
    );

    await Navigator.push(
      context,
      MaterialPageRoute(
        settings: const RouteSettings(name: 'PackQuestionFlowScreen'),
        builder: (_) =>
            PackQuestionFlowScreen(
          publisher:
              card.publisher,
          pack:
              card.pack,
        ),
      ),
    );

    if (!mounted) {
      return;
    }

    setState(() {
      _rebuildFeed();
      _currentCardShownAt = DateTime.now();
      _currentCardVisibility = 1.0;
    });
  }

  /// Phase 2: the orphan PublisherWheelScreen gets its entry point here —
  /// spin the wheel for this pack instead of answering in order.
  Future<void> _openWheel(
    FeedCard card,
  ) async {
    _logDwellForCurrent();

    // No contentOpened here: the wheel screen logs the pack open on spin
    // and the landed question on open, so the question is not counted twice.
    await Navigator.push(
      context,
      MaterialPageRoute(
        settings: const RouteSettings(name: 'PublisherWheelScreen'),
        builder: (_) => PublisherWheelScreen(
          publisher: card.publisher,
          pack: card.pack,
          questions: card.pack.questions,
        ),
      ),
    );

    if (!mounted) {
      return;
    }

    setState(() {
      _rebuildFeed();
      _currentCardShownAt = DateTime.now();
      _currentCardVisibility = 1.0;
    });
  }

  // ─────────────────────────────────────
  // Profile
  // ─────────────────────────────────────

  void _openPublisherProfile(
    FeedCard card,
  ) {
    Navigator.push(
      context,
      MaterialPageRoute(
        settings: const RouteSettings(name: 'ProfileScreen'),
        builder: (_) =>
            ProfileScreen(
          userId:
              card.publisher.id,
        ),
      ),
    );
  }

  // ─────────────────────────────────────
  // Hashtags
  // ─────────────────────────────────────

  Widget _hashtags(
    Question question,
  ) {
    if (question.hashtags.isEmpty) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding:
          const EdgeInsets.only(
        top: 14,
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        alignment:
            WrapAlignment.center,
        children:
            question.hashtags
                .map(
          (tag) {
            return Text(
              '#$tag',
              style:
                  AppTextStyles
                      .caption
                      .copyWith(
                color:
                    AppColors
                        .textSecondary,
              ),
            );
          },
        )
                .toList(),
      ),
    );
  }

  // ─────────────────────────────────────
  // Pack Card
  // ─────────────────────────────────────

  Widget _buildPackCard(
    FeedCard card,
  ) {
    final category =
        AppCategories.byId(
      card.question.categoryId,
    );

    return LiquidGlassContainer(
      padding:
          const EdgeInsets.all(
        24,
      ),
      child: Column(
        mainAxisAlignment:
            MainAxisAlignment
                .center,
        children: [
          Container(
            padding:
                const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 8,
            ),
            decoration:
                BoxDecoration(
              color:
                  category.color
                      .withOpacity(
                0.12,
              ),
              borderRadius:
                  BorderRadius.circular(
                999,
              ),
              border:
                  Border.all(
                color:
                    category.color
                        .withOpacity(
                  0.65,
                ),
              ),
            ),
            child: Text(
              category.name,
              style:
                  AppTextStyles
                      .caption
                      .copyWith(
                color:
                    category.color,
              ),
            ),
          ),

          const SizedBox(
            height: 28,
          ),

          Text(
            card.pack.title,
            textAlign:
                TextAlign.center,
            style:
                AppTextStyles
                    .titleMedium,
          ),

          const SizedBox(
            height: 14,
          ),

          Text(
            card.question.text,
            textAlign:
                TextAlign.center,
            style:
                AppTextStyles
                    .displayLarge,
          ),

          _hashtags(
            card.question,
          ),

          const SizedBox(
            height: 26,
          ),

          Container(
            padding:
                const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 9,
            ),
            decoration:
                BoxDecoration(
              color: AppColors
                  .surface
                  .withOpacity(
                0.58,
              ),
              borderRadius:
                  BorderRadius.circular(
                999,
              ),
              border:
                  Border.all(
                color:
                    AppColors
                        .divider,
              ),
            ),
            child: Row(
              mainAxisSize:
                  MainAxisSize.min,
              children: [
                const Icon(
                  Icons
                      .layers_outlined,
                  size: 18,
                  color:
                      AppColors
                          .textSecondary,
                ),
                const SizedBox(
                  width: 6,
                ),
                Text(
                  '${card.pack.questions.length} أسئلة',
                  style:
                      AppTextStyles
                          .caption,
                ),
              ],
            ),
          ),

          const SizedBox(
            height: 20,
          ),

          Text(
            'اضغط لفتح المجموعة',
            style:
                AppTextStyles
                    .caption,
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────
  // Card stack
  // ─────────────────────────────────────

  Widget _buildStack() {
    final visibleCards =
        <Widget>[];

    final end =
        (_currentIndex + 3)
            .clamp(
      0,
      _cards.length,
    );

    for (
      var index = end - 1;
      index >= _currentIndex;
      index--
    ) {
      final card =
          _cards[index];

      final depth =
          index - _currentIndex;

      final baseScale =
          1.0 -
              (depth * 0.035);

      final baseOffset =
          depth * 12.0;

      final baseInset =
          depth * 10.0;

      final reveal =
          depth == 1
              ? _dragProgress
              : _dragProgress * 0.65;

      final scale =
          baseScale +
              (reveal * 0.035);

      final verticalOffset =
          baseOffset -
              (reveal * 10.0);

      final horizontalInset =
          baseInset -
              (reveal * 8.0);

      final isCurrent =
          depth == 0;

      Widget content =
          Padding(
        padding:
            EdgeInsets.fromLTRB(
          16 + horizontalInset,
          12 + verticalOffset,
          16 + horizontalInset,
          16,
        ),
        child: _buildPackCard(
          card,
        ),
      );

      if (isCurrent) {
        // Phase 4: the impression is no longer logged from inside
        // build() (the old code counted a card the moment it was laid
        // out, even if mostly off-screen). VisibleFractionTracker
        // measures the real on-screen fraction after layout and calls
        // _onCardVisibility on 50%/100% crossings; the impression is
        // logged there, the first time >= 50% is visible.
        content = VisibleFractionTracker(
          onVisibilityChanged: (fraction) =>
              _onCardVisibility(card, fraction),
          child: SwipeableCard(
            key: ValueKey(
              card.id,
            ),
            onDragProgress: (progress) {
              if (!mounted) {
                return;
              }

              setState(() {
                _dragProgress = progress;
              });
            },
            onSwipeLeft: () => _markNotInterested(
              card,
            ),
            onSwipeRight: () => _markInterested(
              card,
            ),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _openQuestion(
                card,
              ),
              child: content,
            ),
          ),
        );
      } else {
        content =
            IgnorePointer(
          child:
              Transform.scale(
            scale: scale,
            alignment:
                Alignment.topCenter,
            child: content,
          ),
        );
      }

      visibleCards.add(
        content,
      );
    }

    return Stack(
      fit: StackFit.expand,
      children:
          visibleCards,
    );
  }

  // ─────────────────────────────────────
  // Feed action button
  // ─────────────────────────────────────

  Widget _buildFeedActionButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    bool primary = false,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          width: primary ? 58 : 50,
          height: primary ? 58 : 50,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: primary
                ? AppColors.primary.withOpacity(0.14)
                : AppColors.surface.withOpacity(0.06),
            border: Border.all(
              color: primary
                  ? AppColors.primary.withOpacity(0.50)
                  : AppColors.titaniumBorder.withOpacity(0.50),
              width: 1,
            ),
          ),
          child: Tooltip(
            message: tooltip,
            child: Icon(
              icon,
              size: primary ? 25 : 22,
              color: primary
                  ? AppColors.primary
                  : AppColors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }

  // ─────────────────────────────────────
  // Empty / Finished state
  // ─────────────────────────────────────

  Widget _buildFinishedState(
    BuildContext context,
  ) {
    return Center(
      child: Padding(
        padding:
            const EdgeInsets.all(
          32,
        ),
        child: Column(
          mainAxisSize:
              MainAxisSize.min,
          children: [
            const Icon(
              Icons
                  .done_all_rounded,
              size: 58,
              color:
                  AppColors.primary,
            ),

            const SizedBox(
              height: 18,
            ),

            Text(
              'انتهى الاستكشاف',
              style:
                  AppTextStyles
                      .titleLarge,
              textAlign:
                  TextAlign.center,
            ),

            const SizedBox(
              height: 8,
            ),

            Text(
              'مررت على جميع المجموعات المتاحة حاليًا.',
              style:
                  AppTextStyles
                      .bodyMedium,
              textAlign:
                  TextAlign.center,
            ),

            const SizedBox(
              height: 22,
            ),

            OutlinedButton.icon(
              onPressed: () {
                setState(() {
                  _currentIndex = 0;
                  _dragProgress = 0.0;
                  _rebuildFeed();
                });
              },
              icon:
                  const Icon(
                Icons.refresh_rounded,
              ),
              label:
                  const Text(
                'ابدأ من جديد',
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ─────────────────────────────────────
  // Build
  // ─────────────────────────────────────

  @override
  Widget build(
    BuildContext context,
  ) {
    final hasCards =
        _cards.isNotEmpty;

    final finished =
        hasCards &&
            _currentIndex >=
                _cards.length;

    return Scaffold(
      backgroundColor:
          AppColors.background,
      appBar: AppBar(
        title:
            const Text('الرئيسية'),
        centerTitle: true,
      ),
      body: Stack(
        children: [
          const LiquidBackground(),

          SafeArea(
            child: !hasCards
                ? Center(
                    child:
                        Padding(
                      padding:
                          const EdgeInsets
                              .all(
                        32,
                      ),
                      child:
                          Column(
                        mainAxisSize:
                            MainAxisSize
                                .min,
                        children: [
                          const Icon(
                            Icons
                                .inbox_outlined,
                            size: 56,
                            color:
                                AppColors
                                    .textSecondary,
                          ),
                          const SizedBox(
                            height: 16,
                          ),
                          Text(
                            'لا توجد مجموعات حاليًا',
                            style:
                                AppTextStyles
                                    .titleLarge,
                          ),
                          const SizedBox(
                            height: 8,
                          ),
                          Text(
                            'أنشئ أول مجموعة لتظهر هنا.',
                            textAlign:
                                TextAlign
                                    .center,
                            style:
                                AppTextStyles
                                    .bodyMedium,
                          ),
                        ],
                      ),
                    ),
                  )
                : finished
                    ? _buildFinishedState(
                        context,
                      )
                    : Column(
                        children: [
                          Expanded(
                            child:
                                _buildStack(),
                          ),

                          const SizedBox(
                            height: 8,
                          ),

                          if (!finished)
                            Builder(
                              builder: (context) {
                                final card =
                                    _cards[
                                        _currentIndex];

                                final saved =
                                    _interactions
                                        .isSaved(
                                  card.id,
                                );

                                return Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment
                                          .center,
                                  children: [
                                    _buildFeedActionButton(
                                      icon:
                                          Icons.close_rounded,
                                      tooltip:
                                          'غير مهتم',
                                      onTap: () {
                                        _markNotInterested(
                                          card,
                                        );
                                      },
                                    ),

                                    const SizedBox(
                                      width: 16,
                                    ),

                                    _buildFeedActionButton(
                                      icon: saved
                                          ? Icons.bookmark_rounded
                                          : Icons.bookmark_border_rounded,
                                      tooltip: saved
                                          ? 'إزالة من المحفوظات'
                                          : 'حفظ',
                                      onTap: () {
                                        _toggleSave(
                                          card,
                                        );
                                      },
                                    ),

                                    const SizedBox(
                                      width: 16,
                                    ),

                                    _buildFeedActionButton(
                                      icon:
                                          Icons.open_in_new_rounded,
                                      tooltip:
                                          'فتح المجموعة',
                                      onTap: () {
                                        _openQuestion(
                                          card,
                                        );
                                      },
                                      primary: true,
                                    ),

                                    const SizedBox(
                                      width: 16,
                                    ),

                                    _buildFeedActionButton(
                                      icon:
                                          Icons.casino_outlined,
                                      tooltip:
                                          'عجلة الأسئلة',
                                      onTap: () {
                                        _openWheel(
                                          card,
                                        );
                                      },
                                    ),

                                    const SizedBox(
                                      width: 16,
                                    ),

                                    _buildFeedActionButton(
                                      icon:
                                          Icons.favorite_rounded,
                                      tooltip:
                                          'مهتم',
                                      onTap: () {
                                        _markInterested(
                                          card,
                                        );
                                      },
                                    ),
                                  ],
                                );
                              },
                            ),

                          const SizedBox(
                            height: 8,
                          ),

                          Text(
                            '${_currentIndex + 1} / ${_cards.length}',
                            style:
                                AppTextStyles
                                    .caption,
                          ),

                          const SizedBox(
                            height: 12,
                          ),
                        ],
                      ),
          ),
        ],
      ),
    );
  }
}
