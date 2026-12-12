import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';
import 'package:vibeshort/core/route_observer.dart';
import 'package:vibeshort/core/theme/app_theme.dart';
import 'package:vibeshort/services/offline_service.dart';
import 'package:vibeshort/services/prefs_service.dart';
import 'package:vibeshort/models/vibe_video.dart';
import 'package:vibeshort/services/auth_service.dart';
import 'package:vibeshort/services/firestore_service.dart';
import 'package:vibeshort/screens/discover/hashtag_videos_screen.dart';
import 'package:vibeshort/screens/profile/public_profile_screen.dart';
import 'package:vibeshort/screens/profile/user_list_screen.dart';
import 'package:vibeshort/screens/sound/sound_page_screen.dart';
import 'package:vibeshort/widgets/comments_sheet.dart';
import 'package:vibeshort/widgets/own_video_sheet.dart';
import 'package:vibeshort/widgets/report_sheet.dart';

/// Lighter Cloudinary delivery for playback: phones record big
/// files, and the feed only needs a 720p-wide stream. The original
/// file stays untouched in storage. Non-Cloudinary URLs play as-is.
/// Settings pack: with Data Saver on, an even lighter 540p variant
/// is used instead.
String playbackUrlFor(String url) {
  if (!url.contains('/upload/')) return url;
  final variant = PrefsService.dataSaver
      ? '/upload/q_auto:low,w_540,c_limit,vc_auto/'
      : '/upload/q_auto:low,w_720,c_limit,vc_auto/';
  return url.replaceFirst('/upload/', variant);
}

/// Compact count for the right rail: 1,234 → "1.2K", 2,500,000
/// → "2.5M". Used for the per-video views count (launch build).
String _formatCount(int n) {
  if (n < 1000) return '$n';
  if (n < 1000000) {
    final v = n / 1000;
    return '${v.toStringAsFixed(v >= 10 ? 0 : 1)}K';
  }
  final v = n / 1000000;
  return '${v.toStringAsFixed(v >= 10 ? 0 : 1)}M';
}

/// One full-screen video in the feed: player + right rail
/// (avatar / like / comment / share) + caption block.
///
/// Playback suspension (bug fix): the shell keeps every tab
/// mounted in an IndexedStack, so a feed video used to keep
/// playing — sound included — after the user left Home, and a
/// pushed page (profile, hashtag, upload) never stopped it
/// either. Playback is now suspended while ANY blocker in
/// [_blockers] is present:
///  - 'tab': the shell says the Home tab is not selected
///    (drives [VideoCard.hostVisible]);
///  - 'route': a page route covers this card's route
///    (RouteAware via [appRouteObserver]);
///  - 'lifecycle': the app is backgrounded.
/// Suspending only pauses — the controller is never disposed or
/// re-seeked — and when the LAST blocker clears, playback
/// resumes from the preserved position ONLY if the video was
/// playing when the first blocker arrived, so a manual
/// single-tap pause survives leaving and returning.
class VideoCard extends StatefulWidget {
  final VibeVideo video;
  final bool isActive;

  /// Driven by the shell through the home feed: false while a
  /// different bottom-nav tab is selected. Null outside the
  /// shell feed (the standalone viewer), where tab state does
  /// not apply.
  final ValueListenable<bool>? hostVisible;

  const VideoCard({
    super.key,
    required this.video,
    required this.isActive,
    this.hostVisible,
  });

  @override
  State<VideoCard> createState() => _VideoCardState();
}

class _VideoCardState extends State<VideoCard>
    with WidgetsBindingObserver, RouteAware {
  VideoPlayerController? _ctrl;
  bool _ready = false;
  bool _failed = false;
  bool _retrying = false;
  bool _showPlayIcon = false;

  /// Active playback blockers — see the [VideoCard] doc.
  final Set<String> _blockers = {};

  /// Captured when the first blocker arrives: was the video
  /// playing (or about to autoplay as the active page)? Only
  /// then does clearing the last blocker resume playback.
  bool _resumeWhenUnblocked = false;

  /// Double-tap like: tap point of the current heart burst, and
  /// a counter so every burst restarts its animation.
  Offset? _burstAt;
  int _burstId = 0;

  // Fix round, item 3 (feed long-press menu) state.
  double _speed = 1.0;
  bool _clearDisplay = false;
  bool _captionsOn = true;

  // Optimistic like state, reconciled with the stream below.
  late bool _liked;
  late int _likes;

  /// Coins earning: true once this card has reported a
  /// (near-)complete watch to the service — reported at most
  /// once per card, however long the video loops.
  bool _completionReported = false;

  /// Tap recognizers for the caption's hashtag spans; rebuilt with
  /// the spans and disposed with the card.
  final List<TapGestureRecognizer> _captionRecognizers = [];

  @override
  void initState() {
    super.initState();
    _liked = widget.video.likedByMe(AuthService.instance.uid);
    _likes = widget.video.likes;
    WidgetsBinding.instance.addObserver(this);
    final hostVisible = widget.hostVisible;
    if (hostVisible != null) {
      hostVisible.addListener(_onHostVisibleChanged);
      if (!hostVisible.value) _addBlocker('tab');
    }
    _initPlayer();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Subscribe to this card's enclosing route: a page pushed on
    // top of it (profile, hashtag page, settings...) suspends
    // playback until it pops again.
    final route = ModalRoute.of(context);
    if (route is PageRoute) {
      appRouteObserver.subscribe(this, route);
    }
  }

  @override
  void didPushNext() => _addBlocker('route');

  @override
  void didPopNext() => _removeBlocker('route');

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _removeBlocker('lifecycle');
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _addBlocker('lifecycle');
    }
  }

  void _onHostVisibleChanged() {
    final hostVisible = widget.hostVisible;
    if (hostVisible == null) return;
    if (hostVisible.value) {
      _removeBlocker('tab');
    } else {
      _addBlocker('tab');
    }
  }

  /// Suspend playback for [reason]. Only the FIRST blocker
  /// captures the was-playing state and pauses; later blockers
  /// just stack, so overlapping suspensions (tab switch while a
  /// page is open, backgrounding on top of that) all have to
  /// clear before anything resumes.
  void _addBlocker(String reason) {
    if (!_blockers.add(reason)) return;
    if (_blockers.length > 1) return;
    final ctrl = _ctrl;
    if (ctrl != null && _ready) {
      _resumeWhenUnblocked = ctrl.value.isPlaying;
      if (_resumeWhenUnblocked) ctrl.pause();
    } else {
      // Player not ready yet: the active page would autoplay on
      // init, so remember to start it once unblocked (init
      // itself checks the blockers before playing).
      _resumeWhenUnblocked = widget.isActive;
    }
  }

  /// Lift one suspension. When the LAST blocker clears, resume
  /// from the preserved position — but only if the video was
  /// playing when it was suspended; a manual pause stays paused.
  void _removeBlocker(String reason) {
    if (!_blockers.remove(reason)) return;
    if (_blockers.isNotEmpty) return;
    final shouldResume = _resumeWhenUnblocked;
    _resumeWhenUnblocked = false;
    if (shouldResume && widget.isActive && _ready) {
      _ctrl?.play();
      if (_showPlayIcon && mounted) {
        setState(() => _showPlayIcon = false);
      }
    }
  }

  Future<void> _initPlayer() async {
    final url = playbackUrlFor(widget.video.videoUrl);
    final ctrl = VideoPlayerController.networkUrl(Uri.parse(url));
    _ctrl = ctrl;
    try {
      await ctrl.initialize();
      await ctrl.setLooping(true);
      await ctrl.setPlaybackSpeed(_speed);
      ctrl.addListener(_onPlaybackTick);
      if (!mounted) {
        ctrl.dispose();
        return;
      }
      setState(() => _ready = true);
      if (widget.isActive) {
        _onBecameActive();
        if (_blockers.isEmpty) {
          ctrl.play();
        } else {
          // Became ready while suspended (off-tab, covered or
          // backgrounded): start when the last blocker clears.
          _resumeWhenUnblocked = true;
        }
      }
    } catch (e) {
      debugPrint('VideoCard init failed: $e');
      if (mounted) setState(() => _failed = true);
    }
  }

  /// Retry after a failed load (audit, 10 Dec 2026): dispose the
  /// dead controller and initialise a fresh one. A tap on the
  /// video itself only toggles play/pause, so without this the
  /// failed state was a dead end.
  Future<void> _retryPlayer() async {
    if (_retrying) return;
    setState(() {
      _retrying = true;
      _failed = false;
    });
    _ctrl?.removeListener(_onPlaybackTick);
    await _ctrl?.dispose();
    _ctrl = null;
    _ready = false;
    await _initPlayer();
    if (mounted) setState(() => _retrying = false);
  }

  @override
  void didUpdateWidget(VideoCard old) {
    super.didUpdateWidget(old);
    // Reconcile like state when the stream delivers fresh data.
    final freshLiked = widget.video.likedByMe(AuthService.instance.uid);
    if (freshLiked != _liked || widget.video.likes != _likes) {
      _liked = freshLiked;
      _likes = widget.video.likes;
    }
    if (old.isActive != widget.isActive && _ready) {
      if (widget.isActive) {
        _onBecameActive();
        if (_blockers.isEmpty) {
          _ctrl?.play();
        } else {
          // Swiped to while suspended: play once unblocked.
          _resumeWhenUnblocked = true;
        }
      } else {
        _ctrl?.pause();
        // A page that lost focus must never auto-resume later.
        _resumeWhenUnblocked = false;
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    appRouteObserver.unsubscribe(this);
    widget.hostVisible?.removeListener(_onHostVisibleChanged);
    for (final r in _captionRecognizers) {
      r.dispose();
    }
    _ctrl?.removeListener(_onPlaybackTick);
    _ctrl?.dispose();
    super.dispose();
  }

  /// Coins earning: the player loops, so a "completed" watch is
  /// detected by position — once playback passes 80% of the
  /// duration, this card reports it (the service turns that into
  /// the watch reward and, for a referred user's first completed
  /// video, the referral qualification). Guarded so it fires
  /// exactly once per card.
  void _onPlaybackTick() {
    if (_completionReported || !_ready) return;
    final ctrl = _ctrl;
    if (ctrl == null) return;
    final duration = ctrl.value.duration;
    if (duration.inMilliseconds <= 0) return;
    if (ctrl.value.position >= duration * 0.8) {
      _completionReported = true;
      FirestoreService.instance.reportWatchCompleted(widget.video);
    }
  }

  /// Memoised caption span (test-apk-19): [build] runs again on
  /// every like toggle / state change, and rebuilding the span
  /// disposes and recreates a TapGestureRecognizer per hashtag
  /// every time. The span only depends on the caption text, so
  /// it is built once per distinct caption and reused.
  String? _spanForCaption;
  InlineSpan? _spanCached;

  /// Caption as rich text: `#tags` in the accent color, tappable to
  /// open that hashtag's video grid.
  InlineSpan _captionSpan(String caption) {
    final cached = _spanCached;
    if (cached != null && _spanForCaption == caption) return cached;
    for (final r in _captionRecognizers) {
      r.dispose();
    }
    _captionRecognizers.clear();
    const base = TextStyle(
      color: Colors.white,
      fontSize: 14,
      shadows: [Shadow(color: Colors.black87, blurRadius: 6)],
    );
    final spans = <InlineSpan>[];
    var last = 0;
    for (final m in RegExp(r'#[A-Za-z0-9_]+').allMatches(caption)) {
      if (m.start > last) {
        spans.add(TextSpan(text: caption.substring(last, m.start)));
      }
      final tag = m.group(0)!.substring(1).toLowerCase();
      final recognizer = TapGestureRecognizer()
        ..onTap = () {
          Navigator.of(context).push(
            MaterialPageRoute(
                builder: (_) => HashtagVideosScreen(tag: tag)),
          );
        };
      _captionRecognizers.add(recognizer);
      spans.add(TextSpan(
        text: m.group(0),
        style: TextStyle(
          color: AppTheme.accent,
          fontWeight: FontWeight.w700,
        ),
        recognizer: recognizer,
      ));
      last = m.end;
    }
    if (last < caption.length) {
      spans.add(TextSpan(text: caption.substring(last)));
    }
    final result = TextSpan(style: base, children: spans);
    _spanForCaption = caption;
    _spanCached = result;
    return result;
  }

  /// Tap on the video: in Clear display mode a tap only brings
  /// the UI back; otherwise it toggles play/pause as before.
  /// (With onDoubleTap registered, a single tap fires after the
  /// double-tap window — the standard GestureDetector pattern.)
  void _handleTap() {
    if (_clearDisplay) {
      setState(() => _clearDisplay = false);
      return;
    }
    _togglePlay();
  }

  /// Double-tap on the video (bug fix): toggles the like exactly
  /// like the rail heart — like when not liked, unlike when
  /// already liked — through the same optimistic like path.
  /// Liking also bursts a heart at the tap point (TikTok style);
  /// unliking has no burst.
  void _onDoubleTapDown(TapDownDetails details) {
    _burstAt = details.localPosition;
  }

  void _onDoubleTap() {
    final wasLiked = _liked;
    _toggleLike();
    if (!wasLiked) {
      setState(() => _burstId++);
    } else if (_burstAt != null) {
      setState(() => _burstAt = null);
    }
  }

  /// Long-press menu (fix round, item 3): Download, Playback
  /// speed, Clear display, Captions on/off, Share — plus the
  /// own-video actions when this is my video.
  void _openFeedMenu() {
    final video = widget.video;
    final isMine = video.uid == AuthService.instance.uid;
    showModalBottomSheet(
      context: context,
      backgroundColor: AppTheme.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        Widget row(IconData icon, String label,
            {String? subtitle, VoidCallback? onTap}) {
          return ListTile(
            leading: Icon(icon, color: AppTheme.text),
            title: Text(label, style: TextStyle(color: AppTheme.text)),
            subtitle: subtitle == null
                ? null
                : Text(subtitle,
                    style: TextStyle(color: AppTheme.muted)),
            onTap: onTap,
          );
        }

        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              row(Icons.download, 'Download video',
                  subtitle: 'Save to your gallery', onTap: () {
                Navigator.of(sheetCtx).pop();
                downloadVideoAction(context, video);
              }),
              row(Icons.offline_pin_outlined, 'Watch offline',
                  subtitle: 'Save inside the app for offline viewing',
                  onTap: () {
                Navigator.of(sheetCtx).pop();
                _downloadOffline();
              }),
              row(Icons.speed, 'Playback speed',
                  subtitle: '${_speed}x', onTap: () {
                Navigator.of(sheetCtx).pop();
                _openSpeedMenu();
              }),
              row(Icons.visibility_off_outlined, 'Clear display',
                  subtitle: 'Hide all buttons and text', onTap: () {
                Navigator.of(sheetCtx).pop();
                setState(() => _clearDisplay = true);
              }),
              row(
                _captionsOn
                    ? Icons.closed_caption
                    : Icons.closed_caption_off_outlined,
                _captionsOn ? 'Captions: On' : 'Captions: Off',
                onTap: () {
                  Navigator.of(sheetCtx).pop();
                  setState(() => _captionsOn = !_captionsOn);
                },
              ),
              row(Icons.share_outlined, 'Share', onTap: () {
                Navigator.of(sheetCtx).pop();
                _share();
              }),
              if (isMine) ...[
                Divider(color: AppTheme.hairline, height: 1),
                row(
                  video.pinned
                      ? Icons.push_pin
                      : Icons.push_pin_outlined,
                  video.pinned ? 'Unpin video' : 'Pin video',
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    pinVideoAction(context, video);
                  },
                ),
                row(Icons.edit_outlined, 'Edit captions', onTap: () {
                  Navigator.of(sheetCtx).pop();
                  editCaptionAction(context, video);
                }),
                ListTile(
                  leading: const Icon(Icons.delete_outline,
                      color: Color(0xFFFF5C7A)),
                  title: const Text('Delete video',
                      style: TextStyle(color: Color(0xFFFF5C7A))),
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    deleteVideoAction(context, video);
                  },
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  /// Playback-speed chooser for the long-press menu.
  void _openSpeedMenu() {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppTheme.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(20, 16, 20, 6),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Playback speed',
                      style: TextStyle(
                          color: AppTheme.text,
                          fontSize: 16,
                          fontWeight: FontWeight.w800)),
                ),
              ),
              for (final s in const [0.5, 1.0, 1.5, 2.0])
                ListTile(
                  title: Text('${s}x',
                      style: TextStyle(color: AppTheme.text)),
                  trailing: _speed == s
                      ? Icon(Icons.check, color: AppTheme.accent)
                      : null,
                  onTap: () async {
                    Navigator.of(sheetCtx).pop();
                    setState(() => _speed = s);
                    await _ctrl?.setPlaybackSpeed(s);
                  },
                ),
            ],
          ),
        );
      },
    );
  }

  /// This card just became the feed's active playing page
  /// (settings pack): record the watch for Activity center →
  /// Watch history, and count one view (the service guards:
  /// non-owner only, once per session per video).
  void _onBecameActive() {
    FirestoreService.instance.recordWatch(widget.video.id);
    FirestoreService.instance.recordView(widget.video);
  }

  /// Downloads this video into the offline folder with a
  /// progress dialog (settings pack → Offline videos).
  Future<void> _downloadOffline() async {
    final progress = ValueNotifier<double>(0);
    var dialogOpen = true;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Saving offline…'),
        content: ValueListenableBuilder<double>(
          valueListenable: progress,
          builder: (_, value, __) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LinearProgressIndicator(
                value: value > 0 ? value : null,
                color: AppTheme.accent,
              ),
              const SizedBox(height: 10),
              Text('${(value * 100).round()}%',
                  style: TextStyle(color: AppTheme.muted)),
            ],
          ),
        ),
      ),
    ).then((_) => dialogOpen = false);
    final msg = await OfflineService.download(
      widget.video,
      onProgress: (p) => progress.value = p,
    );
    if (!mounted) return;
    // Only dismiss the progress dialog if it is still up (the
    // system back button can close it first).
    if (dialogOpen) Navigator.of(context).pop();
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg)));
  }

  void _togglePlay() {
    final ctrl = _ctrl;
    if (ctrl == null || !_ready) return;
    setState(() {
      if (ctrl.value.isPlaying) {
        ctrl.pause();
        _showPlayIcon = true;
      } else {
        ctrl.play();
        _showPlayIcon = false;
      }
    });
  }

  Future<void> _toggleLike() async {
    final wasLiked = _liked;
    setState(() {
      _liked = !_liked;
      _likes += _liked ? 1 : -1;
    });
    try {
      await FirestoreService.instance.toggleLike(widget.video);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _liked = wasLiked;
        _likes = widget.video.likes;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content:
              Text(e.toString().replaceFirst('Exception: ', ''))));
    }
  }

  void _openComments() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => CommentsSheet(video: widget.video),
    );
  }

  Future<void> _share() async {
    try {
      await Share.share(widget.video.videoUrl,
          subject: 'Watch on VibeShort');
    } catch (e) {
      debugPrint('share failed: $e');
    }
  }

  void _openProfile() {
    final uid = widget.video.uid;
    if (uid.isEmpty || uid == AuthService.instance.uid) return;
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => PublicProfileScreen(uid: uid)),
    );
  }

  /// Opens the sound page for this video's sound (sound page
  /// round): the library track page, or the original-sound page
  /// anchored at the video that first carried the audio.
  void _openSoundPage() {
    Navigator.of(context).push(
      MaterialPageRoute(
          builder: (_) => SoundPageScreen(video: widget.video)),
    );
  }

  /// Overflow menu (Phase 4, blueprint Section 9): report this
  /// video, or block its creator so their videos leave my feeds.
  void _openMoreMenu() {
    final video = widget.video;
    final isMine = video.uid == AuthService.instance.uid;
    // Fix round, item 2: my own videos get the own-video action
    // sheet (Download / Pin / Edit captions / Share / Delete)
    // instead of the report/block menu.
    if (isMine) {
      showOwnVideoActions(context, video);
      return;
    }
    showModalBottomSheet(
      context: context,
      backgroundColor: AppTheme.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Launch build: who liked this video + its views.
              ListTile(
                leading: Icon(Icons.favorite_outline,
                    color: AppTheme.text),
                title: Text('Liked by',
                    style: TextStyle(color: AppTheme.text)),
                subtitle: Text(
                    '${video.likes} ${video.likes == 1 ? 'like' : 'likes'}',
                    style: TextStyle(color: AppTheme.muted)),
                onTap: () {
                  Navigator.of(sheetCtx).pop();
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => UserListScreen(
                        title: 'Liked by',
                        users: FirestoreService.instance
                            .likersOfVideo(video.id),
                      ),
                    ),
                  );
                },
              ),
              ListTile(
                leading: Icon(Icons.visibility_outlined,
                    color: AppTheme.text),
                title: Text('Views',
                    style: TextStyle(color: AppTheme.text)),
                subtitle: Text(
                    '${video.views} ${video.views == 1 ? 'view' : 'views'}',
                    style: TextStyle(color: AppTheme.muted)),
              ),
              ListTile(
                leading: Icon(Icons.flag_outlined,
                    color: AppTheme.text),
                title: Text('Report video',
                    style: TextStyle(color: AppTheme.text)),
                onTap: () {
                  Navigator.of(sheetCtx).pop();
                  showReportSheet(
                    context,
                    targetType: 'video',
                    targetId: video.id,
                    targetOwnerId: video.uid,
                    targetLabel: 'video',
                  );
                },
              ),
              if (!isMine)
                ListTile(
                  leading: Icon(Icons.block, color: AppTheme.text),
                  title: Text('Block @${video.username}',
                      style: TextStyle(color: AppTheme.text)),
                  onTap: () async {
                    Navigator.of(sheetCtx).pop();
                    await confirmAndBlockUser(
                      context,
                      targetUid: video.uid,
                      targetName: '@${video.username}',
                    );
                  },
                ),
              ListTile(
                leading:
                    Icon(Icons.close, color: AppTheme.text),
                title: Text('Cancel',
                    style: TextStyle(color: AppTheme.text)),
                onTap: () => Navigator.of(sheetCtx).pop(),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final video = widget.video;
    // RepaintBoundary (test-apk-19): the video texture repaints
    // continuously while playing; isolating the whole card keeps
    // those repaints from invalidating sibling cards and the
    // shell chrome during scrolls.
    return RepaintBoundary(
      child: Container(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Player (cover-fit) or states
          GestureDetector(
            onTap: _handleTap,
            onDoubleTapDown: _onDoubleTapDown,
            onDoubleTap: _onDoubleTap,
            onLongPress: _openFeedMenu,
            child: _failed
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.error_outline,
                            color: AppTheme.muted, size: 40),
                        SizedBox(height: 8),
                        Text('Could not play this video',
                            style: TextStyle(color: AppTheme.muted)),
                        const SizedBox(height: 14),
                        ElevatedButton.icon(
                          onPressed: _retrying ? null : _retryPlayer,
                          icon: _retrying
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2, color: Colors.white),
                                )
                              : const Icon(Icons.refresh, size: 20),
                          label: Text(
                              _retrying ? 'Retrying…' : 'Retry'),
                        ),
                      ],
                    ),
                  )
                : _ready && _ctrl != null
                    ? FittedBox(
                        fit: BoxFit.cover,
                        child: SizedBox(
                          width: _ctrl!.value.size.width,
                          height: _ctrl!.value.size.height,
                          child: VideoPlayer(_ctrl!),
                        ),
                      )
                    : Stack(
                        // Poster while the player initialises
                        // (test-apk-19): the video's first-frame
                        // thumbnail fills the screen immediately,
                        // so a swipe lands on a picture instead of
                        // a black screen with a spinner — the
                        // "jammed" feel. The player swaps in over
                        // it as soon as it is ready (and, with
                        // the pager's preloading, it usually
                        // already is). Non-Cloudinary videos have
                        // no thumbnail: spinner on black, as
                        // before.
                        fit: StackFit.expand,
                        children: [
                          if (video.thumbUrl.isNotEmpty)
                            Image.network(
                              video.thumbUrl,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) =>
                                  const SizedBox.shrink(),
                            ),
                          Center(
                            child: CircularProgressIndicator(
                                color: AppTheme.accent),
                          ),
                        ],
                      ),
          ),
          if (_showPlayIcon && _ready && !_clearDisplay)
            const Center(
              child: Icon(Icons.play_arrow,
                  size: 84, color: Colors.white70),
            ),
          // Double-tap heart burst, centred on the tap point.
          if (_burstAt != null)
            Positioned.fill(
              child: IgnorePointer(
                child: _HeartBurst(
                  key: ValueKey(_burstId),
                  center: _burstAt!,
                  onDone: () {
                    if (mounted) setState(() => _burstAt = null);
                  },
                ),
              ),
            ),
          // Bottom gradient for caption readability
          if (!_clearDisplay)
          const Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 180,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [Colors.black87, Colors.transparent],
                ),
              ),
            ),
          ),
          // Caption block (bottom-left, clear of the rail)
          if (!_clearDisplay)
          Positioned(
            left: 14,
            right: 92,
            bottom: 18,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                GestureDetector(
                  onTap: _openProfile,
                  child: Text(
                    '@${video.username}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                      shadows: [Shadow(color: Colors.black87, blurRadius: 6)],
                    ),
                  ),
                ),
                if (_captionsOn && video.caption.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  RichText(
                    text: _captionSpan(video.caption),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                const SizedBox(height: 8),
                // Sound line (sound page round): library sounds
                // show the track name, everything else shows the
                // TikTok-style original-sound attribution. The
                // whole line opens the sound page.
                GestureDetector(
                  onTap: _openSoundPage,
                  behavior: HitTestBehavior.opaque,
                  child: Row(
                    children: [
                      const Icon(Icons.music_note,
                          size: 15, color: Colors.white),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          video.feedSoundLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // Right rail
          if (!_clearDisplay)
          Positioned(
            right: 10,
            bottom: 90,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _avatarButton(),
                const SizedBox(height: 22),
                _railButton(
                  icon: _liked ? Icons.favorite : Icons.favorite,
                  color: _liked ? const Color(0xFFFF3B5C) : Colors.white,
                  label: '$_likes',
                  semanticLabel: 'Like, $_likes likes',
                  onTap: _toggleLike,
                ),
                const SizedBox(height: 20),
                _railButton(
                  icon: Icons.mode_comment,
                  color: Colors.white,
                  label: '${video.commentCount}',
                  semanticLabel: 'Comments, ${video.commentCount} comments',
                  onTap: _openComments,
                ),
                const SizedBox(height: 20),
                // Launch build: per-video views count on the rail.
                // Display-only: no action, so not announced as a button.
                _railButton(
                  icon: Icons.visibility_outlined,
                  color: Colors.white,
                  label: _formatCount(video.views),
                  semanticLabel: 'Views, ${_formatCount(video.views)} views',
                  isButton: false,
                  onTap: () {},
                ),
                const SizedBox(height: 20),
                _railButton(
                  icon: Icons.share,
                  color: Colors.white,
                  label: 'Share',
                  semanticLabel: 'Share video',
                  onTap: _share,
                ),
                const SizedBox(height: 20),
                _railButton(
                  icon: Icons.more_vert,
                  color: Colors.white,
                  label: 'More',
                  semanticLabel: 'More options',
                  onTap: _openMoreMenu,
                ),
              ],
            ),
          ),
          // Playback progress line (build 16, user-approved from
          // the splash-test mock): pinned to the very bottom edge
          // of the card — directly above the shell's bottom nav —
          // and fills with the real playback position, bright
          // pink → violet over a faint remainder. The controller
          // is per-card, so swiping to another video starts its
          // own line from zero. IgnorePointer keeps it out of
          // every gesture; it also stays visible in Clear
          // display mode (it is neither a button nor text).
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: IgnorePointer(
              child: SizedBox(
                height: 3,
                child: _ctrl == null
                    ? Container(color: Colors.white.withOpacity(0.25))
                    : ValueListenableBuilder<VideoPlayerValue>(
                        valueListenable: _ctrl!,
                        builder: (context, value, _) {
                          final total = value.duration.inMilliseconds;
                          final pos = value.position.inMilliseconds;
                          final frac = total > 0
                              ? (pos / total).clamp(0.0, 1.0)
                              : 0.0;
                          return Stack(
                            fit: StackFit.expand,
                            children: [
                              Container(
                                  color: Colors.white.withOpacity(0.25)),
                              FractionallySizedBox(
                                widthFactor: frac.toDouble(),
                                alignment: Alignment.centerLeft,
                                child: Container(
                                  decoration: const BoxDecoration(
                                    gradient: LinearGradient(
                                      colors: [
                                        Color(0xFFFF3B5C),
                                        AppTheme.accent2,
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
              ),
            ),
          ),
        ],
      ),
      ),
    );
  }

  Widget _avatarButton() {
    final photo = widget.video.userPhoto;
    return Semantics(
      button: true,
      label: "Open ${widget.video.username}'s profile",
      child: GestureDetector(
        onTap: _openProfile,
        child: Container(
          width: 50,
          height: 50,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2),
            gradient: photo.isEmpty ? AppTheme.primaryGradient : null,
            color: AppTheme.card,
          ),
          child: ClipOval(
            child: photo.isNotEmpty
                ? Image.network(photo, fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => _avatarLetter())
                : _avatarLetter(),
          ),
        ),
      ),
    );
  }

  Widget _avatarLetter() {
    final name = widget.video.username;
    return Center(
      child: Text(
        name.isNotEmpty ? name[0].toUpperCase() : '?',
        style: const TextStyle(
            color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800),
      ),
    );
  }

  Widget _railButton({
    required IconData icon,
    required Color color,
    required String label,
    required VoidCallback onTap,
    // TalkBack label; when null the visible count/label is read out.
    // Views is display-only (no action), so it is announced as text,
    // not as a button.
    String? semanticLabel,
    bool isButton = true,
  }) {
    return Semantics(
      button: isButton,
      label: semanticLabel ?? label,
      child: GestureDetector(
        onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.black38,
            ),
            child: Icon(icon, color: color, size: 27),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              shadows: [Shadow(color: Colors.black87, blurRadius: 4)],
            ),
          ),
        ],
        ),
      ),
    );
  }
}

/// TikTok-style heart burst shown at the double-tap point when a
/// video is liked: pops in with a slight tilt, drifts up a
/// little, then fades out (~650 ms) and reports [onDone] so the
/// card can remove it.
class _HeartBurst extends StatefulWidget {
  final Offset center;
  final VoidCallback onDone;

  const _HeartBurst({super.key, required this.center, required this.onDone});

  @override
  State<_HeartBurst> createState() => _HeartBurstState();
}

class _HeartBurstState extends State<_HeartBurst>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed) widget.onDone();
      });
    _anim.forward();
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        AnimatedBuilder(
          animation: _anim,
          builder: (context, _) {
            final t = _anim.value;
            // Pop: overshoot to 1.15 by 35%, settle at 1.0.
            final scale = t < 0.35
                ? Curves.easeOutBack.transform(t / 0.35) * 1.15
                : 1.15 - 0.15 * ((t - 0.35) / 0.65);
            // Fade out over the last 40%.
            final opacity = t < 0.6 ? 1.0 : 1.0 - (t - 0.6) / 0.4;
            return Positioned(
              left: widget.center.dx - 45,
              top: widget.center.dy - 45 - 14 * t,
              width: 90,
              height: 90,
              child: Opacity(
                opacity: opacity.clamp(0.0, 1.0),
                child: Transform.rotate(
                  angle: -0.16,
                  child: Transform.scale(
                    scale: scale,
                    child: const Icon(
                      Icons.favorite,
                      size: 90,
                      color: Color(0xFFFF3B5C),
                      shadows: [
                        Shadow(color: Colors.black54, blurRadius: 18),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
