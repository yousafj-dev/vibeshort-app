import 'package:flutter/material.dart';
import 'package:vibeshort/core/theme/app_theme.dart';
import 'package:vibeshort/models/vibe_chat.dart';
import 'package:vibeshort/models/vibe_notification.dart';
import 'package:vibeshort/models/vibe_user.dart';
import 'package:vibeshort/services/auth_service.dart';
import 'package:vibeshort/services/firestore_service.dart';
import 'package:vibeshort/screens/home/video_viewer_screen.dart';
import 'package:vibeshort/screens/inbox/chat_screen.dart';
import 'package:vibeshort/screens/profile/public_profile_screen.dart';
import 'package:vibeshort/widgets/user_avatar.dart';

/// Inbox tab (launch build): two sections matching the approved
/// mockup — Messages (friend requests on top, then 1:1 chats)
/// and Notifications (likes, comments, new followers and new
/// videos from people I follow).
///
/// A chat opens only after a friend request is accepted; the
/// Messages tab is where pending requests are answered.
/// Becoming the visible tab marks notifications as read only
/// while the Notifications section is showing; entries that
/// were unread when the screen opened stay highlighted for the
/// rest of this visit.
class InboxScreen extends StatefulWidget {
  /// True while Inbox is the shell's selected tab. (The shell keeps
  /// every tab mounted in an IndexedStack, so visibility — not
  /// initState — is what "opening the Inbox" means.)
  final bool active;

  const InboxScreen({super.key, this.active = false});

  @override
  State<InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends State<InboxScreen> {
  /// Ids that arrived unread during this visit — kept highlighted
  /// even after the mark-as-read batch lands.
  final Set<String> _sessionUnread = {};

  /// 0 = Messages, 1 = Notifications.
  int _tab = 0;

  /// UX fix (final APK round): the two sides open by finger
  /// slide/swipe, not only by tapping the tab buttons. The
  /// buttons animate this same pager, so button and swipe can
  /// never disagree about which side is showing.
  final _pageCtrl = PageController();

  @override
  void dispose() {
    _pageCtrl.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(InboxScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active && _tab == 1) {
      FirestoreService.instance.markAllNotificationsRead();
    }
  }

  /// Tab-button tap: slide the pager to that side. The actual
  /// tab switch (and mark-as-read) happens in [_onPageChanged]
  /// when the page settles, exactly as for a finger swipe.
  void _selectTab(int i) {
    if (i == _tab) return;
    _pageCtrl.animateToPage(
      i,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOut,
    );
  }

  void _onPageChanged(int i) {
    if (_tab != i) setState(() => _tab = i);
    if (i == 1) {
      FirestoreService.instance.markAllNotificationsRead();
    }
  }

  Future<void> _openNotification(
      BuildContext context, VibeNotification n) async {
    if (n.type == 'follow') {
      if (n.actorId.isEmpty) return;
      Navigator.of(context).push(
        MaterialPageRoute(
            builder: (_) => PublicProfileScreen(uid: n.actorId)),
      );
      return;
    }
    final videoId = n.videoId;
    if (videoId == null || videoId.isEmpty) return;
    final video = await FirestoreService.instance.getVideo(videoId);
    if (!context.mounted) return;
    if (video == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('This video is no longer available.')));
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => VideoViewerScreen(videos: [video])),
    );
  }

  /// Settings pack: notification-type prefs (Settings → In-app
  /// notifications). A type whose toggle is off is filtered out
  /// of the list. Unknown types always show.
  bool _typeEnabled(VibeNotification n, VibeUser? prefs) {
    if (prefs == null) return true;
    return switch (n.type) {
      'like' => prefs.notifLikes,
      'comment' => prefs.notifComments,
      'follow' => prefs.notifFollows,
      _ => true,
    };
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      appBar: AppBar(title: const Text('Inbox')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Row(
              children: [
                Expanded(child: _tabButton(0, 'Messages')),
                const SizedBox(width: 8),
                Expanded(child: _tabButton(1, 'Notifications')),
              ],
            ),
          ),
          Expanded(
            child: PageView(
              controller: _pageCtrl,
              onPageChanged: _onPageChanged,
              children: [
                _messagesTab(),
                _notificationsTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _tabButton(int index, String label) {
    final on = _tab == index;
    final child = Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: on ? Colors.white : AppTheme.muted,
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
    return GestureDetector(
      onTap: () => _selectTab(index),
      child: Container(
        decoration: BoxDecoration(
          gradient: on ? AppTheme.primaryGradient : null,
          color: on ? null : AppTheme.card,
          borderRadius: BorderRadius.circular(10),
        ),
        child: child,
      ),
    );
  }

  // ---------------------------------------------------------------
  // Messages tab: friend requests + chat list
  // ---------------------------------------------------------------

  Widget _messagesTab() {
    final myUid = AuthService.instance.uid;
    if (myUid == null) {
      return Center(
        child: Text('Please log in.',
            style: TextStyle(color: AppTheme.muted)),
      );
    }
    return StreamBuilder<List<VibeFriendRequest>>(
      stream: FirestoreService.instance.incomingFriendRequests(),
      builder: (context, rsnap) {
        final requests = rsnap.data ?? const <VibeFriendRequest>[];
        return StreamBuilder<List<VibeChat>>(
          stream: FirestoreService.instance.myChats(),
          builder: (context, csnap) {
            if (csnap.connectionState == ConnectionState.waiting &&
                !csnap.hasData) {
              return Center(
                  child: CircularProgressIndicator(color: AppTheme.accent));
            }
            final chats = csnap.data ?? const <VibeChat>[];
            if (requests.isEmpty && chats.isEmpty) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.chat_bubble_outline,
                          size: 56, color: AppTheme.muted),
                      const SizedBox(height: 14),
                      Text(
                        'No messages yet',
                        style: TextStyle(
                            color: AppTheme.text,
                            fontSize: 18,
                            fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Send a friend request from someone\'s profile — once they accept, you can chat here.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppTheme.muted),
                      ),
                    ],
                  ),
                ),
              );
            }
            return ListView(
              children: [
                if (requests.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
                    child: Text(
                      'FRIEND REQUESTS • ${requests.length} NEW',
                      style: TextStyle(
                        color: AppTheme.muted,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ),
                  for (final r in requests) _RequestRow(request: r),
                ],
                if (chats.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 2),
                    child: Text(
                      'MESSAGES',
                      style: TextStyle(
                        color: AppTheme.muted,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ),
                  for (final c in chats)
                    _ChatRow(chat: c, myUid: myUid),
                ],
              ],
            );
          },
        );
      },
    );
  }

  // ---------------------------------------------------------------
  // Notifications tab: the previous Inbox list, unchanged
  // ---------------------------------------------------------------

  Widget _notificationsTab() {
    final myUid = AuthService.instance.uid;
    return StreamBuilder<VibeUser?>(
      stream: myUid == null
          ? Stream.value(null)
          : FirestoreService.instance.userProfile(myUid),
      builder: (context, psnap) {
        final prefs = psnap.data;
        return StreamBuilder<List<VibeNotification>>(
          stream: FirestoreService.instance.notifications(),
          builder: (context, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return Center(
                  child: CircularProgressIndicator(color: AppTheme.accent));
            }
            if (snap.hasError) {
              // A stream error is NOT an empty inbox (audit
              // fix, Nov 24).
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.wifi_off,
                          size: 56, color: AppTheme.muted),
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
                        'Your inbox could not load. Check your internet connection and open this tab again.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppTheme.muted),
                      ),
                    ],
                  ),
                ),
              );
            }
            final items = (snap.data ?? const <VibeNotification>[])
                .where((n) => _typeEnabled(n, prefs))
                .toList();
            for (final n in items) {
              if (!n.read) _sessionUnread.add(n.id);
            }
            if (items.isEmpty) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.notifications_none,
                          size: 56, color: AppTheme.muted),
                      const SizedBox(height: 14),
                      Text(
                        'No notifications yet',
                        style: TextStyle(
                            color: AppTheme.text,
                            fontSize: 18,
                            fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Likes, comments, new followers and new videos from people you follow will show up here.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppTheme.muted),
                      ),
                    ],
                  ),
                ),
              );
            }
            return ListView.builder(
              itemCount: items.length,
              itemBuilder: (context, i) => _row(context, items[i]),
            );
          },
        );
      },
    );
  }

  Widget _row(BuildContext context, VibeNotification n) {
    final unread = !n.read || _sessionUnread.contains(n.id);
    final thumb = n.videoThumb;
    return InkWell(
      onTap: () => _openNotification(context, n),
      child: Container(
        color: unread ? AppTheme.card : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            UserAvatar(
              photoUrl: n.actorPhoto,
              name: n.actorName,
              radius: 22,
              backgroundColor: AppTheme.accent2,
              textStyle: TextStyle(
                  color: AppTheme.text, fontWeight: FontWeight.w700),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  RichText(
                    text: TextSpan(
                      style:
                          TextStyle(color: AppTheme.text, fontSize: 14.5),
                      children: [
                        TextSpan(
                          text: n.actorName,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        TextSpan(text: ' ${n.actionText}'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    timeAgoLabel(n.createdAt),
                    style:
                        TextStyle(color: AppTheme.muted, fontSize: 12),
                  ),
                ],
              ),
            ),
            if (thumb != null && thumb.isNotEmpty) ...[
              const SizedBox(width: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Image.network(
                  thumb,
                  width: 42,
                  height: 54,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => Container(
                    width: 42,
                    height: 54,
                    color: AppTheme.card,
                    child: Icon(Icons.play_circle_outline,
                        color: AppTheme.text.withOpacity(0.38), size: 20),
                  ),
                ),
              ),
            ],
            if (unread)
              Container(
                margin: const EdgeInsets.only(left: 8, top: 6),
                width: 8,
                height: 8,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Color(0xFFFF3B5C),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// One pending friend request: sender, Accept / Decline.
class _RequestRow extends StatefulWidget {
  final VibeFriendRequest request;

  const _RequestRow({required this.request});

  @override
  State<_RequestRow> createState() => _RequestRowState();
}

class _RequestRowState extends State<_RequestRow> {
  bool _busy = false;

  Future<void> _answer(bool accept) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await FirestoreService.instance
          .respondToFriendRequest(widget.request.id, accept);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content:
              Text(e.toString().replaceFirst('Exception: ', ''))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<VibeUser?>(
      stream: FirestoreService.instance
          .userProfile(widget.request.fromUid),
      builder: (context, snap) {
        final p = snap.data;
        final name = p?.displayOrFallback ?? 'user';
        return Container(
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppTheme.card,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              UserAvatar(
                photoUrl: (p != null && p.photoUrl.isNotEmpty)
                    ? p.photoUrl
                    : '',
                name: name,
                radius: 23,
                backgroundColor: AppTheme.accent2,
                textStyle: TextStyle(
                    color: AppTheme.text,
                    fontWeight: FontWeight.w700),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name,
                        style: TextStyle(
                            color: AppTheme.text,
                            fontSize: 15,
                            fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text('wants to message you',
                        style: TextStyle(
                            color: AppTheme.muted, fontSize: 12.5)),
                  ],
                ),
              ),
              ElevatedButton(
                onPressed: _busy ? null : () => _answer(true),
                style: ElevatedButton.styleFrom(
                  // Theme minimumSize is Size.fromHeight(52) = infinite
                  // width; in this Row it would squeeze the Expanded name
                  // column to ~0 (vertical text). Bound the WIDTH here
                  // (Size(0, …)); the 48dp height is the Play
                  // accessibility minimum and does not re-squeeze.
                  minimumSize: const Size(0, 48),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20)),
                ),
                child: const Text('Accept', style: TextStyle(fontSize: 13)),
              ),
              const SizedBox(width: 6),
              OutlinedButton(
                onPressed: _busy ? null : () => _answer(false),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.text,
                  side: BorderSide(color: AppTheme.hairline),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20)),
                ),
                child: const Text('Decline', style: TextStyle(fontSize: 13)),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// One chat in the Messages list: avatar, name, last message,
/// time and unread badge.
class _ChatRow extends StatelessWidget {
  final VibeChat chat;
  final String myUid;

  const _ChatRow({required this.chat, required this.myUid});

  @override
  Widget build(BuildContext context) {
    final otherUid = chat.otherUid(myUid);
    final unread = chat.unreadCountFor(myUid);
    return StreamBuilder<VibeUser?>(
      stream: FirestoreService.instance.userProfile(otherUid),
      builder: (context, snap) {
        final p = snap.data;
        final name = p?.displayOrFallback ?? 'user';
        final preview = chat.lastMessage.isEmpty
            ? 'Say hello 👋'
            : chat.lastMessage;
        return InkWell(
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) =>
                  ChatScreen(chatId: chat.id, otherUid: otherUid),
            ),
          ),
          child: Padding(
            padding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
            child: Row(
              children: [
                UserAvatar(
                  photoUrl: (p != null && p.photoUrl.isNotEmpty)
                      ? p.photoUrl
                      : '',
                  name: name,
                  radius: 24,
                  backgroundColor: AppTheme.accent2,
                  textStyle: TextStyle(
                      color: AppTheme.text,
                      fontWeight: FontWeight.w700),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(name,
                              style: TextStyle(
                                  color: AppTheme.text,
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w700)),
                          if (chat.lastMessage.isNotEmpty)
                            Text(
                              timeAgoLabel(chat.lastMessageAt),
                              style: TextStyle(
                                  color: AppTheme.muted, fontSize: 11.5),
                            ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        preview,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: unread > 0
                              ? AppTheme.text
                              : AppTheme.muted,
                          fontSize: 13.5,
                          fontWeight: unread > 0
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ),
                if (unread > 0) ...[
                  const SizedBox(width: 8),
                  Container(
                    constraints: const BoxConstraints(
                        minWidth: 21, minHeight: 21),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    decoration: BoxDecoration(
                      gradient: AppTheme.primaryGradient,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      unread > 99 ? '99+' : '$unread',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
