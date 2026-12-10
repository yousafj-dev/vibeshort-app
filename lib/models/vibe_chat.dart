import 'package:cloud_firestore/cloud_firestore.dart';

DateTime _ts(dynamic raw) =>
    raw is Timestamp ? raw.toDate() : DateTime(2000);

/// One friend request. Stored in `vibeshort_friend_requests`.
/// A chat opens only after the recipient accepts the request;
/// a declined request can never message.
class VibeFriendRequest {
  final String id;
  final String fromUid;
  final String toUid;

  /// 'pending' | 'accepted' | 'declined'.
  final String status;

  /// Who decided an accepted/declined request — the recipient.
  /// Empty while pending.
  final String decidedByUid;
  final DateTime createdAt;

  const VibeFriendRequest({
    required this.id,
    required this.fromUid,
    required this.toUid,
    this.status = 'pending',
    this.decidedByUid = '',
    required this.createdAt,
  });

  factory VibeFriendRequest.fromDoc(DocumentSnapshot doc) {
    final d = doc.data() as Map<String, dynamic>? ?? {};
    return VibeFriendRequest(
      id: doc.id,
      fromUid: (d['fromUid'] ?? '') as String,
      toUid: (d['toUid'] ?? '') as String,
      status: (d['status'] ?? 'pending') as String,
      decidedByUid: (d['decidedByUid'] ?? '') as String,
      createdAt: _ts(d['createdAt']),
    );
  }
}

/// One 1:1 chat. Stored in `vibeshort_chats`, doc id is the two
/// participant uids sorted and joined with '_' — the same pair
/// can never have two chats.
class VibeChat {
  final String id;
  final List<String> participants;

  /// Preview of the newest message ('📷 Photo' for photo
  /// messages); empty until the first message is sent.
  final String lastMessage;

  /// 'text' | 'photo' — the type of the newest message.
  final String lastMessageType;
  final String lastMessageSenderId;
  final DateTime lastMessageAt;

  /// Unread counts per participant uid.
  final Map<String, int> unreadCounts;

  const VibeChat({
    required this.id,
    this.participants = const [],
    this.lastMessage = '',
    this.lastMessageType = 'text',
    this.lastMessageSenderId = '',
    required this.lastMessageAt,
    this.unreadCounts = const {},
  });

  int unreadCountFor(String uid) => unreadCounts[uid] ?? 0;

  /// The other participant's uid, relative to [myUid].
  String otherUid(String myUid) {
    for (final id in participants) {
      if (id != myUid) return id;
    }
    return '';
  }

  factory VibeChat.fromDoc(DocumentSnapshot doc) {
    final d = doc.data() as Map<String, dynamic>? ?? {};
    final rawCounts = d['unreadCounts'] as Map<String, dynamic>? ?? {};
    return VibeChat(
      id: doc.id,
      participants: ((d['participants'] ?? []) as List)
          .map((e) => e.toString())
          .toList(),
      lastMessage: (d['lastMessage'] ?? '') as String,
      lastMessageType: (d['lastMessageType'] ?? 'text') as String,
      lastMessageSenderId: (d['lastMessageSenderId'] ?? '') as String,
      lastMessageAt: _ts(d['lastMessageAt']),
      unreadCounts: rawCounts.map(
        (k, v) => MapEntry(k, (v as num?)?.toInt() ?? 0),
      ),
    );
  }
}

/// One message inside `vibeshort_chats/{chatId}/messages`.
/// Type 'text' carries [text]; type 'photo' carries [photoUrl].
class VibeMessage {
  final String id;
  final String senderId;

  /// 'text' | 'photo'.
  final String type;
  final String text;
  final String photoUrl;
  final DateTime createdAt;

  const VibeMessage({
    required this.id,
    required this.senderId,
    this.type = 'text',
    this.text = '',
    this.photoUrl = '',
    required this.createdAt,
  });

  factory VibeMessage.fromDoc(DocumentSnapshot doc) {
    final d = doc.data() as Map<String, dynamic>? ?? {};
    return VibeMessage(
      id: doc.id,
      senderId: (d['senderId'] ?? '') as String,
      type: (d['type'] ?? 'text') as String,
      text: (d['text'] ?? '') as String,
      photoUrl: (d['photoUrl'] ?? '') as String,
      createdAt: _ts(d['createdAt']),
    );
  }
}
