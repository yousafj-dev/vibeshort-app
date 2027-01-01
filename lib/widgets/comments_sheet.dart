import 'package:flutter/material.dart';
import 'package:vibeshort/core/theme/app_theme.dart';
import 'package:vibeshort/models/vibe_video.dart';
import 'package:vibeshort/services/auth_service.dart';
import 'package:vibeshort/services/firestore_service.dart';
import 'package:vibeshort/screens/profile/public_profile_screen.dart';
import 'package:vibeshort/widgets/report_sheet.dart';

/// Comments bottom sheet: live list + add-comment box.
class CommentsSheet extends StatefulWidget {
  final VibeVideo video;

  const CommentsSheet({super.key, required this.video});

  @override
  State<CommentsSheet> createState() => _CommentsSheetState();
}

class _CommentsSheetState extends State<CommentsSheet> {
  final _inputCtrl = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _inputCtrl.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await FirestoreService.instance
          .addComment(video: widget.video, text: text);
      _inputCtrl.clear();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', ''))));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// UX fix (final APK round): tapping a commenter's avatar or
  /// username fully opens their profile. The sheet closes first
  /// so the profile is the top screen (Back returns to the
  /// video, not to a half-open comments sheet).
  void _openProfile(String uid) {
    if (uid.isEmpty) return;
    final navigator = Navigator.of(context);
    navigator.pop();
    navigator.push(
      MaterialPageRoute(builder: (_) => PublicProfileScreen(uid: uid)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Container(
      height: MediaQuery.of(context).size.height * 0.68,
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: Column(
        children: [
          Padding(
            padding: EdgeInsets.symmetric(vertical: 14),
            child: Text(
              'Comments',
              style: TextStyle(
                  color: AppTheme.text,
                  fontSize: 16,
                  fontWeight: FontWeight.w700),
            ),
          ),
          Divider(height: 1, color: AppTheme.hairline),
          Expanded(
            child: StreamBuilder(
              stream: FirestoreService.instance.comments(widget.video.id),
              builder: (context, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return Center(
                      child:
                          CircularProgressIndicator(color: AppTheme.accent));
                }
                final comments = snap.data ?? const [];
                if (comments.isEmpty) {
                  return Center(
                    child: Text(
                      'No comments yet.\nBe the first to comment!',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppTheme.muted),
                    ),
                  );
                }
                return ListView.builder(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 10),
                  itemCount: comments.length,
                  itemBuilder: (context, i) {
                    final c = comments[i];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          GestureDetector(
                            onTap: () => _openProfile(c.uid),
                            child: CircleAvatar(
                              radius: 17,
                              backgroundColor: AppTheme.accent2,
                              child: Text(
                                c.username.isNotEmpty
                                    ? c.username[0].toUpperCase()
                                    : '?',
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                GestureDetector(
                                  onTap: () => _openProfile(c.uid),
                                  behavior: HitTestBehavior.opaque,
                                  child: Text(
                                    '@${c.username}',
                                    style: TextStyle(
                                        color: AppTheme.muted,
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  c.text,
                                  style: TextStyle(
                                      color: AppTheme.text, fontSize: 14.5),
                                ),
                              ],
                            ),
                          ),
                          // Report another user's comment (audit,
                          // 10 Dec 2026): reason picker reuses the
                          // video-report reasons; the report lands
                          // in vibeshort_reports with targetType
                          // 'comment' and targetId
                          // 'videoId/commentId' so the admin can
                          // find the comment to remove it.
                          if (c.uid != AuthService.instance.uid)
                            PopupMenuButton<String>(
                              icon: Icon(Icons.more_vert,
                                  color: AppTheme.muted, size: 20),
                              color: AppTheme.card,
                              padding: EdgeInsets.zero,
                              onSelected: (_) {
                                showReportSheet(
                                  context,
                                  targetType: 'comment',
                                  targetId: '${widget.video.id}/${c.id}',
                                  targetOwnerId: c.uid,
                                  targetLabel: 'comment',
                                );
                              },
                              itemBuilder: (_) => [
                                PopupMenuItem<String>(
                                  value: 'report',
                                  child: Row(
                                    children: [
                                      Icon(Icons.flag_outlined,
                                          color: AppTheme.text, size: 18),
                                      const SizedBox(width: 10),
                                      Text('Report comment',
                                          style: TextStyle(
                                              color: AppTheme.text)),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(12, 8, 12, 10 + bottomInset),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _inputCtrl,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _send(),
                    decoration:
                        const InputDecoration(hintText: 'Add a comment…'),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  onPressed: _sending ? null : _send,
                  icon: _sending
                      ? SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: AppTheme.accent),
                        )
                      : Icon(Icons.send, color: AppTheme.accent),
                ),
              ],
            ),
          ),
          if (AuthService.instance.uid == null)
            Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: Text('Please log in to comment.',
                  style: TextStyle(color: AppTheme.muted, fontSize: 12)),
            ),
        ],
      ),
    );
  }
}
