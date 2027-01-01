import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:vibeshort/core/theme/app_theme.dart';
import 'package:vibeshort/models/vibe_chat.dart';
import 'package:vibeshort/models/vibe_notification.dart';
import 'package:vibeshort/models/vibe_user.dart';
import 'package:vibeshort/services/auth_service.dart';
import 'package:vibeshort/services/firestore_service.dart';
import 'package:vibeshort/services/storage_service.dart';
import 'package:vibeshort/screens/profile/public_profile_screen.dart';
import 'package:vibeshort/widgets/report_sheet.dart';
import 'package:vibeshort/widgets/user_avatar.dart';

/// 1:1 chat screen (launch build). A chat only exists after a
/// friend request was accepted — the service refuses sends
/// otherwise. Messages are text + photos (photo upload reuses
/// the profile-photo Cloudinary path). Block / Report live in
/// the header menu, reusing the existing safety flows.
class ChatScreen extends StatefulWidget {
  final String chatId;
  final String otherUid;

  const ChatScreen({super.key, required this.chatId, required this.otherUid});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _controller = TextEditingController();
  bool _sending = false;
  bool _uploadingPhoto = false;

  @override
  void initState() {
    super.initState();
    FirestoreService.instance.markChatRead(widget.chatId);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _sendText() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await FirestoreService.instance.sendChatMessage(
        chatId: widget.chatId,
        otherUid: widget.otherUid,
        type: 'text',
        text: text,
      );
      _controller.clear();
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _sendPhoto() async {
    if (_uploadingPhoto) return;
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 85,
      );
      if (picked == null) return;
      setState(() => _uploadingPhoto = true);
      final url = await StorageService.instance
          .uploadProfileImage(File(picked.path));
      await FirestoreService.instance.sendChatMessage(
        chatId: widget.chatId,
        otherUid: widget.otherUid,
        type: 'photo',
        photoUrl: url,
      );
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _uploadingPhoto = false);
    }
  }

  void _openPhoto(String url) {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(16),
        child: Stack(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Image.network(
                url,
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => Container(
                  height: 220,
                  color: AppTheme.card,
                  child: Center(
                    child: Icon(Icons.broken_image,
                        color: AppTheme.muted, size: 40),
                  ),
                ),
              ),
            ),
            Positioned(
              right: 6,
              top: 6,
              child: IconButton(
                icon: const Icon(Icons.close, color: Colors.white),
                style: IconButton.styleFrom(
                    backgroundColor: Colors.black54),
                onPressed: () => Navigator.of(ctx).pop(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final myUid = AuthService.instance.uid;
    return Scaffold(
      backgroundColor: AppTheme.bg,
      appBar: AppBar(
        title: StreamBuilder<VibeUser?>(
          stream:
              FirestoreService.instance.userProfile(widget.otherUid),
          builder: (context, snap) {
            final p = snap.data;
            final name = p?.displayOrFallback ?? 'user';
            // UX fix (final APK round): tapping the chat
            // header avatar/name fully opens their profile.
            return GestureDetector(
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) =>
                      PublicProfileScreen(uid: widget.otherUid),
                ),
              ),
              behavior: HitTestBehavior.opaque,
              child: Row(
              children: [
                UserAvatar(
                  photoUrl: (p != null && p.photoUrl.isNotEmpty)
                      ? p.photoUrl
                      : '',
                  name: name,
                  radius: 19,
                  backgroundColor: AppTheme.accent2,
                  textStyle: TextStyle(
                      color: AppTheme.text,
                      fontWeight: FontWeight.w700),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: AppTheme.text,
                              fontSize: 16.5,
                              fontWeight: FontWeight.w800)),
                      if (p != null && p.username.isNotEmpty)
                        Text('@${p.username}',
                            style: TextStyle(
                                color: AppTheme.muted, fontSize: 12)),
                    ],
                  ),
                ),
              ],
              ),
            );
          },
        ),
        actions: [
          PopupMenuButton<String>(
            icon: Icon(Icons.more_vert, color: AppTheme.text),
            color: AppTheme.card,
            onSelected: (value) async {
              if (value == 'report') {
                final profile = await FirestoreService.instance
                    .getUserProfile(widget.otherUid);
                if (!context.mounted) return;
                showReportSheet(
                  context,
                  targetType: 'user',
                  targetId: widget.otherUid,
                  targetOwnerId: widget.otherUid,
                  targetLabel: '@${profile?.username ?? 'user'}',
                );
              } else if (value == 'block') {
                final profile = await FirestoreService.instance
                    .getUserProfile(widget.otherUid);
                if (!context.mounted) return;
                await confirmAndBlockUser(
                  context,
                  targetUid: widget.otherUid,
                  targetName: '@${profile?.username ?? 'user'}',
                );
              }
            },
            itemBuilder: (ctx) => [
              PopupMenuItem(
                value: 'block',
                child: Text('Block user',
                    style: TextStyle(color: AppTheme.text)),
              ),
              PopupMenuItem(
                value: 'report',
                child: Text('Report user',
                    style: TextStyle(color: AppTheme.text)),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: StreamBuilder<List<VibeMessage>>(
              stream: FirestoreService.instance
                  .chatMessages(widget.chatId),
              builder: (context, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return Center(
                      child: CircularProgressIndicator(
                          color: AppTheme.accent));
                }
                final messages = snap.data ?? const <VibeMessage>[];
                if (messages.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.chat_bubble_outline,
                              size: 52, color: AppTheme.muted),
                          const SizedBox(height: 12),
                          Text(
                            'Say hello 👋',
                            style: TextStyle(
                                color: AppTheme.text,
                                fontSize: 17,
                                fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'You are now friends — send the first message.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: AppTheme.muted),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                final reversed = messages.reversed.toList();
                return ListView.builder(
                  reverse: true,
                  padding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 12),
                  itemCount: reversed.length,
                  itemBuilder: (context, i) {
                    final m = reversed[i];
                    final mine = m.senderId == myUid;
                    return Align(
                      alignment: mine
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: Column(
                        crossAxisAlignment: mine
                            ? CrossAxisAlignment.end
                            : CrossAxisAlignment.start,
                        children: [
                          if (m.type == 'photo' &&
                              m.photoUrl.isNotEmpty)
                            GestureDetector(
                              onTap: () => _openPhoto(m.photoUrl),
                              child: Container(
                                constraints: const BoxConstraints(
                                    maxWidth: 220, maxHeight: 260),
                                margin:
                                    const EdgeInsets.only(bottom: 2),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(16),
                                  child: Image.network(
                                    m.photoUrl,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) => Container(
                                      width: 200,
                                      height: 140,
                                      color: AppTheme.card,
                                      child: Icon(Icons.broken_image,
                                          color: AppTheme.muted),
                                    ),
                                  ),
                                ),
                              ),
                            )
                          else
                            Container(
                              constraints: BoxConstraints(
                                maxWidth:
                                    MediaQuery.of(context).size.width * 0.72,
                              ),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 13, vertical: 10),
                              decoration: BoxDecoration(
                                gradient: mine
                                    ? AppTheme.primaryGradient
                                    : null,
                                color: mine ? null : AppTheme.card,
                                borderRadius: BorderRadius.only(
                                  topLeft: const Radius.circular(18),
                                  topRight: const Radius.circular(18),
                                  bottomLeft:
                                      Radius.circular(mine ? 18 : 6),
                                  bottomRight:
                                      Radius.circular(mine ? 6 : 18),
                                ),
                              ),
                              child: Text(
                                m.text,
                                style: TextStyle(
                                    color: AppTheme.text,
                                    fontSize: 14.5,
                                    height: 1.4),
                              ),
                            ),
                          Padding(
                            padding:
                                const EdgeInsets.only(top: 3, bottom: 8),
                            child: Text(
                              timeAgoLabel(m.createdAt),
                              style: TextStyle(
                                  color: AppTheme.muted, fontSize: 11),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
          StreamBuilder<bool>(
            stream: FirestoreService.instance.isBlocked(widget.otherUid),
            builder: (context, snap) {
              return StreamBuilder<bool>(
                stream:
                    FirestoreService.instance.isBlockedBy(widget.otherUid),
                builder: (context, bsnap) {
                  final iBlocked = snap.data == true;
                  final blockedByMe = bsnap.data == true;
                  if (iBlocked || blockedByMe) {
                    return Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 14),
                      color: AppTheme.card,
                      child: Text(
                        iBlocked
                            ? 'You blocked this user. Unblock them from their profile to message again.'
                            : 'This user blocked you. You cannot message them.',
                        textAlign: TextAlign.center,
                        style:
                            TextStyle(color: AppTheme.muted, fontSize: 13),
                      ),
                    );
                  }
                  return SafeArea(
                    top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
                  child: Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: AppTheme.card,
                          shape: BoxShape.circle,
                        ),
                        child: IconButton(
                          icon: Icon(Icons.photo_camera_outlined,
                              color: AppTheme.text, size: 21),
                          onPressed:
                              _uploadingPhoto ? null : _sendPhoto,
                          tooltip: 'Send a photo',
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Container(
                          decoration: BoxDecoration(
                            color: AppTheme.card,
                            borderRadius: BorderRadius.circular(24),
                          ),
                          child: TextField(
                            controller: _controller,
                            style: TextStyle(color: AppTheme.text),
                            decoration: InputDecoration(
                              hintText: 'Message…',
                              hintStyle:
                                  TextStyle(color: AppTheme.muted),
                              border: InputBorder.none,
                              contentPadding:
                                  const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 11),
                            ),
                            textInputAction: TextInputAction.send,
                            onSubmitted: (_) => _sendText(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          gradient: AppTheme.primaryGradient,
                          shape: BoxShape.circle,
                        ),
                        child: _sending || _uploadingPhoto
                            ? const Padding(
                                padding: EdgeInsets.all(11),
                                child: CircularProgressIndicator(
                                    strokeWidth: 2.5,
                                    color: Colors.white),
                              )
                            : IconButton(
                                icon: const Icon(Icons.send,
                                    color: Colors.white, size: 20),
                                onPressed: _sendText,
                              ),
                      ),
                    ],
                  ),
                ),
              );
                },
              );
            },
          ),
        ],
      ),
    );
  }
}
