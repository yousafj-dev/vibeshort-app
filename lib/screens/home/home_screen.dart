import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:vibeshort/core/theme/app_theme.dart';
import 'package:vibeshort/models/vibe_video.dart';
import 'package:vibeshort/screens/discover/discover_screen.dart';
import 'package:vibeshort/services/ad_service.dart';
import 'package:vibeshort/services/firestore_service.dart';
import 'package:vibeshort/services/prefs_service.dart';
import 'package:vibeshort/services/upload_manager_service.dart';
import 'package:vibeshort/widgets/feed_banner_ad.dart';
import 'package:vibeshort/widgets/upload_progress_circle.dart';
import 'package:vibeshort/widgets/video_feed.dart';

/// Home: full-screen vertical feed with TikTok-style top tabs —
/// "Following" (videos from creators I follow, newest first) and
/// "For You" (the whole pool, in a per-session shuffled order).
/// For You is the default tab.
///
/// Feed refresh (fix round, items 7 + 8): re-tapping the Home tab
/// in the bottom nav calls [HomeScreenState.refreshFeed], and
/// pulling down on the first video triggers the same reload per
/// pane. A refresh bumps the pane's tick, which re-subscribes the
/// feed stream (a fresh query) and rebuilds the pager at page 0.
///
/// Feed freshness (test-apk-17): the For You pool is shuffled
/// ONCE per session (and once per manual refresh), so reopening
/// the app never lands on the same starting video — the id of
/// the previous session's opener is kept in PrefsService and a
/// fresh shuffle that would repeat it is swapped away from it.
/// The Following pane is untouched: still newest-first.
///
/// Refresh UI (test-apk-18, user's explicit spec): there is NO
/// on-screen refresh button anywhere — the build-17 "Refresh"
/// pill at the top of the feed is removed. Refresh is triggered
/// only by the pull-down gesture on the first video (or by
/// re-tapping Home). While it runs, a small popup at the top
/// reads "Refreshing…"; when it completes the popup turns into
/// "Feed refreshed — new videos" for ~2 s, then dismisses.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => HomeScreenState();
}

class HomeScreenState extends State<HomeScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  final _forYouKey = GlobalKey<_FeedPaneState>();

  /// Selected feed tab (0 = Following, 1 = For You), mirrored
  /// from [_tabs] so build can mark the other feed inactive
  /// (performance fixes, fix 9): the TabBarView keeps BOTH
  /// feeds mounted, and without this the hidden feed's current
  /// card stayed "active" — holding a decoder and able to
  /// overlap audio. The inactive feed's cards now pause, mute
  /// and dispose (poster only); the single-player guard in
  /// VideoCard is the second line of defence.
  int _activeTab = 1;

  /// Playback gate for the whole home feed, driven by the shell:
  /// false while a different bottom-nav tab is selected. The
  /// shell's IndexedStack keeps Home mounted off-tab, so without
  /// this the current video kept playing (with sound) on other
  /// tabs. Cards suspend on false and resume on true — but only
  /// if they were playing when suspended.
  final ValueNotifier<bool> hostVisible = ValueNotifier<bool>(true);

  /// Refresh popup (test-apk-18): hidden → refreshing while a
  /// manual refresh (pull-down, Home re-tap) runs → done for
  /// ~2 s once it completes. Never shown on an ordinary app open.
  _RefreshPopup _popup = _RefreshPopup.hidden;
  Timer? _popupTimer;

  /// Guards Home re-tap against spam while a refresh is already
  /// running.
  bool _topRefreshing = false;

  /// Last upload phase seen by [_onUploadPhase], so the result
  /// toasts fire only on the transition into done/failed.
  UploadPhase _lastUploadPhase = UploadPhase.idle;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, initialIndex: 1, vsync: this);
    _tabs.addListener(_onTabChanged);
    UploadManagerService.instance.addListener(_onUploadPhase);
  }

  /// Mirror the tab index into [_activeTab] (fix 9). The
  /// controller notifies throughout its animation; only an
  /// actual index change rebuilds the feeds.
  void _onTabChanged() {
    if (_tabs.index == _activeTab || !mounted) return;
    setState(() => _activeTab = _tabs.index);
  }

  @override
  void dispose() {
    _tabs.removeListener(_onTabChanged);
    UploadManagerService.instance.removeListener(_onUploadPhase);
    _popupTimer?.cancel();
    hostVisible.dispose();
    _tabs.dispose();
    super.dispose();
  }

  /// Background-upload results (UploadManagerService): a short
  /// toast when the upload lands ("Video uploaded") or fails
  /// (the error text; the feed circle stays as the retry
  /// affordance). The progress itself is the circle overlay.
  void _onUploadPhase() {
    final mgr = UploadManagerService.instance;
    final phase = mgr.phase;
    if (phase == _lastUploadPhase) return;
    _lastUploadPhase = phase;
    if (!mounted) return;
    if (phase == UploadPhase.done) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Video uploaded')),
      );
    } else if (phase == UploadPhase.failed) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content:
              Text(mgr.error ?? 'Upload failed. Please try again.'),
        ),
      );
    }
  }

  /// Called by the shell on every bottom-nav switch.
  void setHostVisible(bool visible) {
    if (hostVisible.value != visible) hostVisible.value = visible;
  }

  /// Item 7: Home tab re-tapped while already on Home — jump to
  /// the For You tab and reload its feed from the first video.
  /// (test-apk-18: the only triggers are this and the pull-down
  /// gesture — there is no refresh button.)
  void refreshFeed() {
    if (_tabs.index != 1) _tabs.animateTo(1);
    final pane = _forYouKey.currentState;
    if (pane == null || _topRefreshing) return;
    _topRefreshing = true;
    pane.refresh().whenComplete(() => _topRefreshing = false);
  }

  /// A pane started a manual refresh: the popup switches to its
  /// "Refreshing…" state.
  void _onRefreshStarted() {
    if (!mounted) return;
    _popupTimer?.cancel();
    setState(() => _popup = _RefreshPopup.refreshing);
  }

  /// A pane finished a manual refresh: the popup switches to
  /// "Feed refreshed — new videos" and dismisses after ~2 s.
  void _onRefreshed() {
    if (!mounted) return;
    setState(() => _popup = _RefreshPopup.done);
    _popupTimer?.cancel();
    _popupTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _popup = _RefreshPopup.hidden);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
          TabBarView(
            controller: _tabs,
            children: [
              _FeedPane(
                  followingOnly: true,
                  hostVisible: hostVisible,
                  feedActive: _activeTab == 0,
                  onRefreshStarted: _onRefreshStarted,
                  onRefreshed: _onRefreshed),
              _FeedPane(
                  key: _forYouKey,
                  followingOnly: false,
                  hostVisible: hostVisible,
                  feedActive: _activeTab == 1,
                  onRefreshStarted: _onRefreshStarted,
                  onRefreshed: _onRefreshed),
            ],
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              child: SizedBox(
                height: 48,
                child: Stack(
                  children: [
                    Center(
                      child: SizedBox(
                        width: 210,
                        child: TabBar(
                          controller: _tabs,
                          labelColor: Colors.white,
                          unselectedLabelColor: Colors.white60,
                          labelStyle: const TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            shadows: [
                              Shadow(color: Colors.black87, blurRadius: 6)
                            ],
                          ),
                          unselectedLabelStyle: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            shadows: [
                              Shadow(color: Colors.black87, blurRadius: 6)
                            ],
                          ),
                          indicator: const UnderlineTabIndicator(
                            borderSide:
                                BorderSide(color: Colors.white, width: 3),
                            insets: EdgeInsets.symmetric(horizontal: 34),
                          ),
                          dividerColor: Colors.transparent,
                          tabs: const [
                            Tab(text: 'Following'),
                            Tab(text: 'For You'),
                          ],
                        ),
                      ),
                    ),
                    // Search (user's order, Nov 24): a search
                    // button on the LEFT side of the feed header,
                    // opening the Discover/search page.
                    Positioned(
                      left: 2,
                      top: 0,
                      bottom: 0,
                      child: IconButton(
                        icon: const Icon(
                          Icons.search,
                          color: Colors.white,
                          size: 27,
                          shadows: [
                            Shadow(color: Colors.black87, blurRadius: 6)
                          ],
                        ),
                        tooltip: 'Search',
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const DiscoverScreen(),
                          ),
                        ),
                      ),
                    ),
                    // test-apk-18: NO refresh button here —
                    // the build-17 pill is removed per the
                    // user's spec. Pull down on the first video
                    // (or re-tap Home) to refresh; the popup
                    // below reports progress.
                  ],
                ),
              ),
            ),
          ),
          // Background-upload indicator: right edge of the
          // feed, UPPER area below the tabs (user's order,
          // Nov 24: the circle sat too low at the bottom —
          // move it up on the right side). Counts the bake /
          // upload percentage in a ring while
          // UploadManagerService works in the background;
          // check state on success, tap-to-retry on failure.
          const Positioned(
            right: 12,
            top: 108,
            child: UploadProgressCircle(),
          ),
          // Refresh popup (test-apk-18): a small pill popup under
          // the tabs. It appears when a pull-down (or Home
          // re-tap) refresh starts — spinner + "Refreshing…" —
          // and turns into "Feed refreshed — new videos" for
          // ~2 s when the refresh completes, then dismisses.
          // IgnorePointer throughout, so it never blocks a swipe
          // or a tap on the video behind it.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.only(top: 54),
                child: Center(
                  child: IgnorePointer(
                    child: AnimatedOpacity(
                      opacity: _popup == _RefreshPopup.hidden ? 0.0 : 1.0,
                      duration: const Duration(milliseconds: 250),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 13, vertical: 7),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: Colors.white24),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_popup == _RefreshPopup.refreshing) ...[
                              const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.2,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(width: 7),
                              const Text(
                                'Refreshing…',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ] else ...[
                              Icon(Icons.check_circle,
                                  size: 15, color: AppTheme.accent),
                              const SizedBox(width: 6),
                              const Text(
                                'Feed refreshed — new videos',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
              ],
            ),
          ),
          // Anchored AdMob banner strip under the feed (above
          // the shell's bottom nav). Collapses to zero height
          // while no ad is available, so the feed is unchanged
          // until serving starts.
          const FeedBannerAd(),
        ],
      ),
    );
  }
}

/// One home tab's feed body. [followingOnly] switches the stream and
/// the empty state. [hostVisible] is the shell's playback gate,
/// forwarded to the pager. [onRefreshStarted] / [onRefreshed]
/// bracket a manual refresh (pull-down or Home re-tap), so the
/// home screen can drive its refresh popup (test-apk-18).
class _FeedPane extends StatefulWidget {
  final bool followingOnly;
  final ValueListenable<bool> hostVisible;

  /// False while the other home tab is selected (fix 9):
  /// forwarded to the pager so this feed's cards go
  /// poster-only instead of holding players behind the
  /// visible feed.
  final bool feedActive;
  final VoidCallback? onRefreshStarted;
  final VoidCallback? onRefreshed;

  const _FeedPane({
    super.key,
    required this.followingOnly,
    required this.hostVisible,
    this.feedActive = true,
    this.onRefreshStarted,
    this.onRefreshed,
  });

  @override
  State<_FeedPane> createState() => _FeedPaneState();
}

class _FeedPaneState extends State<_FeedPane> {
  /// Bumped on every refresh: re-keys the stream subscription and
  /// the pager so the feed reloads and restarts at the first video.
  int _tick = 0;

  final Random _rng = Random();

  /// For You pagination (F7): one-time cursor pages, newest
  /// first, 15 per page. The Following pane does not use these —
  /// it keeps its live stream.
  static const int _forYouPageSize = 15;

  /// How many videos from the end trigger the next page load.
  static const int _forYouPrefetchDistance = 3;

  /// Cursor = last raw doc of the last loaded page; null until
  /// page 1 lands. [_forYouHasMore] false means the query
  /// returned a short page, so there is nothing left to load.
  DocumentSnapshot<Object?>? _forYouCursor;
  bool _forYouHasMore = true;

  /// A page load in flight; [_forYouFirstLoad] is true until
  /// page 1 lands (success or failure). [_forYouError] holds a
  /// first-page failure for the connection-error UI.
  /// [_forYouGeneration] guards against a stale page load
  /// landing after a refresh reset it.
  bool _forYouLoading = false;
  bool _forYouFirstLoad = true;
  Object? _forYouError;
  int _forYouGeneration = 0;

  @override
  void initState() {
    super.initState();
    if (!widget.followingOnly) _loadForYouPage();
  }

  /// For You session order (test-apk-17): the shuffled order the
  /// pager actually renders. Null until the session's first
  /// snapshot lands (and again right after a refresh, until the
  /// fresh snapshot lands), at which point the pool is shuffled
  /// once and stored here. Later snapshots are reconciled INTO
  /// this order — objects refreshed, removed videos dropped,
  /// brand-new arrivals appended at the end — so scrolling
  /// within a session never reshuffles or repeats. Unused by
  /// the Following pane, which renders the stream order as-is.
  List<VibeVideo>? _sessionOrder;

  Future<void> refresh() async {
    if (!mounted) return;
    widget.onRefreshStarted?.call();
    if (widget.followingOnly) {
      setState(() {
        _tick++;
        // Test-apk-17: dropping the session order makes the fresh
        // snapshot reshuffle — a refresh always brings new videos,
        // never just the same list reloaded.
        _sessionOrder = null;
      });
    } else {
      // For You (F7): reset pagination and reload page 1; the
      // tick bump re-keys the pager so it restarts at the
      // first video.
      setState(() => _tick++);
      await _loadForYouPage(reset: true);
    }
    // Brief beat so the reload (and its spinner) is perceptible —
    // the fresh stream snapshot follows immediately after.
    await Future<void>.delayed(const Duration(milliseconds: 600));
    if (mounted) widget.onRefreshed?.call();
  }

  /// Loads the next For You page (F7). With [reset], discards
  /// everything and loads page 1 (manual refresh). Guarded
  /// against double-loads and against loading past the end; a
  /// reset bumps the generation so a stale in-flight page
  /// landing afterwards is ignored instead of appended.
  Future<void> _loadForYouPage({bool reset = false}) async {
    if (_forYouLoading && !reset) return;
    final generation = reset ? ++_forYouGeneration : _forYouGeneration;
    if (reset) {
      _forYouCursor = null;
      _forYouHasMore = true;
      _sessionOrder = null;
      _forYouError = null;
      _forYouFirstLoad = true;
    }
    _forYouLoading = true;
    try {
      final page = await FirestoreService.instance.videoFeedPage(
        limit: _forYouPageSize,
        startAfter: _forYouCursor,
      );
      if (!mounted || generation != _forYouGeneration) return;
      _forYouCursor = page.lastDoc;
      _forYouHasMore = page.hasMore;
      _mergeForYouPage(page.videos);
    } catch (e) {
      debugPrint('For You page load failed: $e');
      if (!mounted || generation != _forYouGeneration) return;
      // Only a first-page failure is an error screen; a later
      // page failing just leaves the loaded videos in place
      // (the next swipe near the end retries the load).
      if (_forYouFirstLoad) _forYouError = e;
    }
    if (!mounted) return;
    setState(() {
      _forYouLoading = false;
      _forYouFirstLoad = false;
    });
  }

  /// Merges one newly loaded For You page into the session
  /// order (F7). First page: shuffle once, with the
  /// different-opener rule (test-apk-17) — if the shuffle would
  /// open on the same video as last session and the page has an
  /// alternative, swap the opener. Later pages: append unseen
  /// videos in query (newest-first) order, so the order the
  /// user already scrolled through never reshuffles.
  void _mergeForYouPage(List<VibeVideo> page) {
    final order = _sessionOrder;
    if (order == null) {
      final shuffled = List<VibeVideo>.of(page)..shuffle(_rng);
      if (shuffled.length > 1) {
        final lastFirst = PrefsService.lastFeedFirstId;
        if (lastFirst != null && shuffled.first.id == lastFirst) {
          final swapIdx =
              shuffled.indexWhere((v) => v.id != lastFirst, 1);
          if (swapIdx > 0) {
            final tmp = shuffled[0];
            shuffled[0] = shuffled[swapIdx];
            shuffled[swapIdx] = tmp;
          }
        }
      }
      _sessionOrder = shuffled;
      if (shuffled.isNotEmpty &&
          shuffled.first.id != PrefsService.lastFeedFirstId) {
        PrefsService.setLastFeedFirstId(shuffled.first.id);
      }
      return;
    }
    final seen = <String>{for (final v in order) v.id};
    for (final v in page) {
      if (seen.add(v.id)) order.add(v);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.followingOnly) return _buildFollowingPane();
    return _buildForYouPane();
  }

  /// Following pane: unchanged — a live stream of the creators
  /// I follow, newest first, rendered as-is.
  Widget _buildFollowingPane() {
    final fs = FirestoreService.instance;
    return StreamBuilder<List<VibeVideo>>(
      key: ValueKey('pane_true_$_tick'),
      stream: fs.followingFeed(),
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return Center(
              child: CircularProgressIndicator(color: AppTheme.accent));
        }
        if (snap.hasError) {
          // A stream error (usually a dropped connection) is
          // NOT an empty feed: never show "No videos yet" for
          // it (audit fix, Nov 24).
          return _buildConnectionError();
        }
        final pool = snap.data ?? const <VibeVideo>[];
        if (pool.isEmpty) {
          return _buildEmptyFeed(followingOnly: true);
        }
        return PagedVideoFeed(
          key: ValueKey('feed_true_$_tick'),
          videos: pool,
          onRefresh: refresh,
          hostVisible: widget.hostVisible,
          feedActive: widget.feedActive,
          // AdMob interstitial cadence: every settled video
          // change in the home feed counts toward the next
          // full-screen ad (see AdService for the guards).
          onVideoChanged: AdService.instance.onFeedVideoChanged,
        );
      },
    );
  }

  /// For You pane (F7): paged one-time loads, not a live stream.
  /// First load → spinner; first-page failure → connection
  /// error; empty → "No videos yet"; otherwise the pager, with
  /// the next page prefetched when the user gets within
  /// [_forYouPrefetchDistance] of the end.
  Widget _buildForYouPane() {
    if (_forYouFirstLoad && _sessionOrder == null) {
      if (_forYouError != null) return _buildConnectionError();
      return Center(
          child: CircularProgressIndicator(color: AppTheme.accent));
    }
    final videos = _sessionOrder ?? const <VibeVideo>[];
    if (videos.isEmpty) {
      if (_forYouError != null) return _buildConnectionError();
      return _buildEmptyFeed(followingOnly: false);
    }
    final feed = PagedVideoFeed(
      key: ValueKey('feed_false_$_tick'),
      videos: videos,
      onRefresh: refresh,
      hostVisible: widget.hostVisible,
      feedActive: widget.feedActive,
      // AdMob interstitial cadence: every settled video
      // change in the home feed counts toward the next
      // full-screen ad (see AdService for the guards).
      onVideoChanged: AdService.instance.onFeedVideoChanged,
      onPageChanged: (i) {
        if (_forYouHasMore &&
            i >= videos.length - _forYouPrefetchDistance) {
          _loadForYouPage();
        }
      },
    );
    // While the next page loads, a small pill at the bottom says
    // more videos are on the way — the pager otherwise just
    // stops at the last loaded video until they land.
    if (!_forYouLoading || !_forYouHasMore) return feed;
    return Stack(
      children: [
        feed,
        Positioned(
          left: 0,
          right: 0,
          bottom: 12,
          child: Center(
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Colors.white24),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: Colors.white,
                    ),
                  ),
                  SizedBox(width: 7),
                  Text(
                    'Loading more videos…',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// Connection-error UI (audit fix, Nov 24): a stream/page
  /// error is NOT an empty feed — never show "No videos yet"
  /// for it.
  Widget _buildConnectionError() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.wifi_off, size: 56, color: AppTheme.muted),
            const SizedBox(height: 14),
            Text(
              'Connection problem',
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: AppTheme.text,
                  fontSize: 18,
                  fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              'Check your internet connection, then pull down to try again.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppTheme.muted),
            ),
          ],
        ),
      ),
    );
  }

  /// Empty-feed UI for one pane.
  Widget _buildEmptyFeed({required bool followingOnly}) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              followingOnly
                  ? Icons.people_outline
                  : Icons.video_library_outlined,
              size: 56,
              color: AppTheme.muted,
            ),
            const SizedBox(height: 14),
            Text(
              followingOnly
                  ? 'Follow creators to see their videos here'
                  : 'No videos yet',
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: AppTheme.text,
                  fontSize: 18,
                  fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              followingOnly
                  ? 'Tap a creator\'s avatar in the feed and hit Follow.'
                  : 'Tap the + button below to post the first video.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppTheme.muted),
            ),
          ],
        ),
      ),
    );
  }
}

/// States of the top refresh popup (test-apk-18).
enum _RefreshPopup { hidden, refreshing, done }
