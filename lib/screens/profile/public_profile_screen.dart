import 'package:flutter/material.dart';
import 'package:vibeshort/core/theme/app_theme.dart';
import 'package:vibeshort/models/vibe_user.dart';
import 'package:vibeshort/models/vibe_video.dart';
import 'package:vibeshort/services/auth_service.dart';
import 'package:vibeshort/services/firestore_service.dart';
import 'package:vibeshort/screens/home/video_viewer_screen.dart';
import 'package:vibeshort/screens/inbox/chat_screen.dart';
import 'package:vibeshort/screens/profile/user_list_screen.dart';
import 'package:vibeshort/widgets/report_sheet.dart';

/// Public creator profile (Phase 1 basic): info, stats,
/// Follow/Unfollow and their videos grid. Phase 4 adds the safety
/// actions (blueprint Section 9): Report user and Block / Unblock
/// in the app-bar overflow menu.
///
/// Launch build: a Message button (friend request → chat once
/// accepted), a Views stat (sum of the profile's video views),
/// and a Visitors list. Visiting another profile records one
/// visit per day (see FirestoreService.recordProfileVisit).
class PublicProfileScreen extends StatefulWidget {
  final String uid;

  const PublicProfileScreen({super.key, required this.uid});

  @override
  State<PublicProfileScreen> createState() => _PublicProfileScreenState();
}

class _PublicProfileScreenState extends State<PublicProfileScreen> {
  String get uid => widget.uid;

  @override
  void initState() {
    super.initState();
    // Launch build: record this visit (once per day, not my own
    // profile). Best-effort — a failure is swallowed inside.
    if (uid != AuthService.instance.uid) {
      FirestoreService.instance.recordProfileVisit(uid);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isMe = uid == AuthService.instance.uid;
    return Scaffold(
      backgroundColor: AppTheme.bg,
      appBar: AppBar(
        title: const Text('Profile'),
        actions: [
          if (!isMe) _overflowMenu(context),
        ],
      ),
      body: StreamBuilder(
        stream: FirestoreService.instance.userProfile(uid),
        builder: (context, snap) {
          final profile = snap.data;
          if (snap.connectionState == ConnectionState.waiting) {
            return Center(
                child: CircularProgressIndicator(color: AppTheme.accent));
          }
          if (profile == null) {
            return Center(
              child: Text('This profile is not available yet.',
                  style: TextStyle(color: AppTheme.muted)),
            );
          }
          final name = profile.displayOrFallback;
          return StreamBuilder<List<VibeVideo>>(
            stream: FirestoreService.instance.userVideos(uid),
            builder: (context, vsnap) {
              final videos = vsnap.data ?? const <VibeVideo>[];
              final likesTotal =
                  videos.fold<int>(0, (sum, v) => sum + v.likes);
              // Launch build: total profile views = the sum of
              // this profile's video views (real data only).
              final viewsTotal =
                  videos.fold<int>(0, (sum, v) => sum + v.views);
              return ListView(
                children: [
                  const SizedBox(height: 12),
                  Center(
                    child: CircleAvatar(
                      onBackgroundImageError: (_, __) {},
                      radius: 46,
                      backgroundColor: AppTheme.card,
                      backgroundImage: profile.photoUrl.isNotEmpty
                          ? NetworkImage(profile.photoUrl)
                          : null,
                      child: profile.photoUrl.isEmpty
                          ? Text(
                              name.isNotEmpty ? name[0].toUpperCase() : '?',
                              style: const TextStyle(
                                  fontSize: 34,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white),
                            )
                          : null,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Center(
                    child: Text(name,
                        style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.text)),
                  ),
                  if (profile.username.isNotEmpty)
                    Center(
                      child: Text('@${profile.username}',
                          style: TextStyle(color: AppTheme.muted)),
                    ),
                  if (profile.bio.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 32),
                      child: Text(
                        profile.bio,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppTheme.text.withOpacity(0.7)),
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _stat('${videos.length}', 'Videos'),
                      _countStat(
                        FirestoreService.instance.followingCount(uid),
                        'Following',
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => UserListScreen(
                              title: 'Following',
                              // Following-list visibility pref
                              // (settings pack): 'Only me' hides the
                              // list from everyone but the owner.
                              hidden: profile.followingVisibility ==
                                      'Only me' &&
                                  !isMe,
                              users: FirestoreService.instance
                                  .followingUsers(uid),
                            ),
                          ),
                        ),
                      ),
                      _countStat(
                        FirestoreService.instance.followersCount(uid),
                        'Followers',
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => UserListScreen(
                              title: 'Followers',
                              users: FirestoreService.instance
                                  .followersUsers(uid),
                            ),
                          ),
                        ),
                      ),
                      _stat('$likesTotal', 'Likes'),
                    ],
                  ),
                  // Launch build: total profile views = the sum of
                  // this profile's video views; Visitors (own
                  // profile only) opens the who-visited list.
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _stat('$viewsTotal', 'Views'),
                      if (isMe) ...[
                        const SizedBox(width: 56),
                        _countStat(
                          FirestoreService.instance
                              .profileVisitorsCount(uid),
                          'Visitors',
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => UserListScreen(
                                title: 'Profile visitors',
                                users: FirestoreService.instance
                                    .profileVisitors(uid),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (!isMe) ...[
                    const SizedBox(height: 18),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Row(
                        children: [
                          Expanded(child: _FollowButton(targetUid: uid)),
                          const SizedBox(width: 10),
                          Expanded(child: _MessageButton(targetUid: uid)),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  Divider(height: 1, color: AppTheme.hairline),
                  _videosSection(context, profile, videos, isMe),
                ],
              );
            },
          );
        },
      ),
    );
  }

  Widget _overflowMenu(BuildContext context) {
    return StreamBuilder<bool>(
      stream: FirestoreService.instance.isBlocked(uid),
      builder: (context, snap) {
        final blocked = snap.data ?? false;
        return PopupMenuButton<String>(
          icon: Icon(Icons.more_vert, color: AppTheme.text),
          color: AppTheme.card,
          onSelected: (value) async {
            if (value == 'report') {
              final profile =
                  await FirestoreService.instance.getUserProfile(uid);
              if (!context.mounted) return;
              showReportSheet(
                context,
                targetType: 'user',
                targetId: uid,
                targetOwnerId: uid,
                targetLabel: '@${profile?.username ?? 'user'}',
              );
            } else if (value == 'block') {
              final profile =
                  await FirestoreService.instance.getUserProfile(uid);
              if (!context.mounted) return;
              final done = await confirmAndBlockUser(
                context,
                targetUid: uid,
                targetName: '@${profile?.username ?? 'user'}',
              );
              if (done && context.mounted) {
                Navigator.of(context).pop();
              }
            } else if (value == 'unblock') {
              try {
                await FirestoreService.instance.unblockUser(uid);
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('User unblocked.')),
                );
              } catch (e) {
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text(
                        e.toString().replaceFirst('Exception: ', ''))));
              }
            }
          },
          itemBuilder: (ctx) => [
            PopupMenuItem(
              value: 'report',
              child: Text('Report user',
                  style: TextStyle(color: AppTheme.text)),
            ),
            PopupMenuItem(
              value: blocked ? 'unblock' : 'block',
              child: Text(blocked ? 'Unblock user' : 'Block user',
                  style: TextStyle(color: AppTheme.text)),
            ),
          ],
        );
      },
    );
  }

  Widget _stat(String value, String label) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(value,
            style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: AppTheme.text)),
        const SizedBox(height: 2),
        Text(label,
            style: TextStyle(fontSize: 12.5, color: AppTheme.muted)),
      ],
    );
  }

  Widget _countStat(Stream<int> stream, String label,
      {VoidCallback? onTap}) {
    return StreamBuilder<int>(
      stream: stream,
      builder: (context, snap) {
        final stat = _stat('${snap.data ?? 0}', label);
        if (onTap == null) return stat;
        return GestureDetector(onTap: onTap, child: stat);
      },
    );
  }

  /// The videos area of a public profile. Private accounts
  /// (settings pack) show their grid only to themselves and
  /// their followers; everyone else gets the private note.
  Widget _videosSection(BuildContext context, VibeUser profile,
      List<VibeVideo> videos, bool isMe) {
    if (!profile.isPrivate || isMe) return _gridOrEmpty(context, videos);
    return StreamBuilder<bool>(
      stream: FirestoreService.instance.isFollowing(profile.uid),
      builder: (context, snap) {
        if (snap.data == true) return _gridOrEmpty(context, videos);
        return Padding(
          padding: EdgeInsets.all(40),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.lock_outline, size: 44, color: AppTheme.muted),
                SizedBox(height: 12),
                Text(
                  'This account is private',
                  style: TextStyle(
                      color: AppTheme.text,
                      fontSize: 16,
                      fontWeight: FontWeight.w700),
                ),
                SizedBox(height: 6),
                Text(
                  'Follow this account to see their videos.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppTheme.muted),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _gridOrEmpty(BuildContext context, List<VibeVideo> videos) {
    if (videos.isEmpty) {
      return Padding(
        padding: EdgeInsets.all(40),
        child: Center(
          child: Text('No videos yet.',
              style: TextStyle(color: AppTheme.muted)),
        ),
      );
    }
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: videos.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        childAspectRatio: 3 / 4,
        crossAxisSpacing: 2,
        mainAxisSpacing: 2,
      ),
      itemBuilder: (context, i) => _gridTile(context, videos, i),
    );
  }

  Widget _gridTile(BuildContext context, List<VibeVideo> videos, int i) {
    final v = videos[i];
    return GestureDetector(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) =>
              VideoViewerScreen(videos: videos, initialPage: i),
        ),
      ),
      child: v.thumbUrl.isNotEmpty
          ? Image.network(v.thumbUrl,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => _thumbFallback())
          : _thumbFallback(),
    );
  }

  Widget _thumbFallback() {
    return Container(
      decoration: BoxDecoration(gradient: AppTheme.primaryGradient),
      child: const Center(
        child:
            Icon(Icons.play_circle_outline, color: Colors.white70, size: 30),
      ),
    );
  }
}

/// Follow / Following toggle for a public profile.
class _FollowButton extends StatelessWidget {
  final String targetUid;

  const _FollowButton({required this.targetUid});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<bool>(
      stream: FirestoreService.instance.isFollowing(targetUid),
      builder: (context, snap) {
        final following = snap.data ?? false;
        return SizedBox(
          height: 46,
          child: following
              ? OutlinedButton(
                  onPressed: () => _set(context, false),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.text,
                    side: BorderSide(color: AppTheme.hairline),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text('Following'),
                )
              : ElevatedButton(
                  onPressed: () => _set(context, true),
                  style: ElevatedButton.styleFrom(
                      minimumSize: const Size.fromHeight(46)),
                  child: const Text('Follow'),
                ),
        );
      },
    );
  }

  Future<void> _set(BuildContext context, bool follow) async {
    try {
      await FirestoreService.instance.setFollowing(targetUid, follow);
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', ''))));
    }
  }
}

/// Message button for a public profile (launch build). A chat
/// opens only after a friend request is accepted, so the button
/// reflects the connection state:
/// - no request yet: "Message" sends a friend request.
/// - request sent: "Request sent" (disabled).
/// - request received: opens the Inbox to answer it.
/// - accepted: "Message" opens the chat.
/// - declined: "Request declined" (disabled).
class _MessageButton extends StatefulWidget {
  final String targetUid;

  const _MessageButton({required this.targetUid});

  @override
  State<_MessageButton> createState() => _MessageButtonState();
}

class _MessageButtonState extends State<_MessageButton> {
  late Future<String> _statusFuture;

  @override
  void initState() {
    super.initState();
    _statusFuture =
        FirestoreService.instance.connectionStatus(widget.targetUid);
  }

  void _refresh() {
    setState(() {
      _statusFuture =
          FirestoreService.instance.connectionStatus(widget.targetUid);
    });
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String>(
      future: _statusFuture,
      builder: (context, snap) {
        final status = snap.data ?? 'none';
        final busy = snap.connectionState == ConnectionState.waiting;
        return SizedBox(
          height: 46,
          child: switch (status) {
            'accepted' => ElevatedButton.icon(
                onPressed: () {
                  final myUid = AuthService.instance.uid;
                  if (myUid == null) return;
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => ChatScreen(
                        chatId: FirestoreService.chatIdFor(
                            myUid, widget.targetUid),
                        otherUid: widget.targetUid,
                      ),
                    ),
                  );
                },
                icon: const Icon(Icons.message_outlined, size: 19),
                label: const Text('Message'),
                style: ElevatedButton.styleFrom(
                    minimumSize: const Size.fromHeight(46)),
              ),
            'pending_sent' => OutlinedButton(
                onPressed: null,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.text,
                  side: BorderSide(color: AppTheme.hairline),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                child: const Text('Request sent'),
              ),
            'pending_received' => OutlinedButton(
                onPressed: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content: Text(
                            'They sent you a friend request — answer it in your Inbox.')),
                  );
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.text,
                  side: BorderSide(color: AppTheme.hairline),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                child: const Text('Request received'),
              ),
            'declined' => OutlinedButton(
                onPressed: null,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.text,
                  side: BorderSide(color: AppTheme.hairline),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                child: const Text('Request declined'),
              ),
            _ => ElevatedButton.icon(
                onPressed: busy
                    ? null
                    : () async {
                        try {
                          final result = await FirestoreService.instance
                              .sendFriendRequest(widget.targetUid);
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(result == 'accepted'
                                  ? 'You are already connected.'
                                  : 'Friend request sent — you can chat once they accept.'),
                            ),
                          );
                          _refresh();
                        } catch (e) {
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                                content: Text(e
                                    .toString()
                                    .replaceFirst('Exception: ', ''))),
                          );
                        }
                      },
                icon: const Icon(Icons.message_outlined, size: 19),
                label: const Text('Message'),
                style: ElevatedButton.styleFrom(
                    minimumSize: const Size.fromHeight(46)),
              ),
          },
        );
      },
    );
  }
}
