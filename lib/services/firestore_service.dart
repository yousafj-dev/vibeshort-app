import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:vibeshort/models/vibe_moderation.dart';
import 'package:vibeshort/models/vibe_notification.dart';
import 'package:vibeshort/models/vibe_chat.dart';
import 'package:vibeshort/models/vibe_user.dart';
import 'package:vibeshort/models/vibe_video.dart';
import 'package:vibeshort/models/vibe_wallet.dart';
import 'package:vibeshort/models/vibe_comment.dart';
import 'package:vibeshort/services/auth_service.dart';
import 'package:vibeshort/services/prefs_service.dart';

/// One page of the For You feed (F7): the visible videos, the
/// cursor for the next page, and whether more pages exist.
class VideoFeedPage {
  final List<VibeVideo> videos;

  /// Last RAW document of the page — the cursor for the next
  /// page. Null when the page is empty.
  final DocumentSnapshot<Object?>? lastDoc;

  /// True when the query returned a full page (so another page
  /// may exist). A short page means the end of the feed.
  final bool hasMore;

  const VideoFeedPage({
    required this.videos,
    required this.lastDoc,
    required this.hasMore,
  });
}

/// Outcome of a daily check-in claim attempt. `failed` (offline,
/// permission denied, device clock far off) must not be shown to
/// the user as "already claimed".
enum CheckInResult { credited, alreadyClaimed, failed }

/// Firestore access for VibeShort. All collections are namespaced
/// (`vibeshort_users`, `vibeshort_videos`) inside the shared
/// quizistan-academy Firebase project.
///
/// Every method throws [AuthService.offlineMsg] when Firebase is not
/// ready, so callers can show one friendly message instead of raw
/// errors.
class FirestoreService {
  FirestoreService._();

  static final FirestoreService instance = FirestoreService._();

  FirebaseFirestore? _db;

  FirebaseFirestore get _dbSafe {
    if (!AuthService.firebaseReady) throw Exception(AuthService.offlineMsg);
    _db ??= FirebaseFirestore.instance;
    return _db!;
  }

  CollectionReference get _videos => _dbSafe.collection('vibeshort_videos');

  CollectionReference get _users => _dbSafe.collection('vibeshort_users');

  CollectionReference get _notifications =>
      _dbSafe.collection('vibeshort_notifications');

  CollectionReference _followingCol(String uid) =>
      _users.doc(uid).collection('following');

  // ---------------------------------------------------------------
  // Profiles
  // ---------------------------------------------------------------

  /// Live profile of one user (`vibeshort_users/{uid}`). Emits null
  /// when the doc does not exist yet or Firebase is not ready.
  Stream<VibeUser?> userProfile(String uid) {
    try {
      return _users
          .doc(uid)
          .snapshots()
          .map((doc) => doc.exists ? VibeUser.fromDoc(doc) : null);
    } catch (e) {
      debugPrint('userProfile failed: $e');
      return Stream.value(null);
    }
  }

  /// One-shot read of `vibeshort_users/{uid}`; null when missing.
  Future<VibeUser?> getUserProfile(String uid) async {
    try {
      final doc = await _users.doc(uid).get();
      return doc.exists ? VibeUser.fromDoc(doc) : null;
    } catch (e) {
      debugPrint('getUserProfile failed: $e');
      return null;
    }
  }

  /// True when some account already uses [username] (best-effort
  /// uniqueness check at signup; not transactional).
  Future<bool> usernameTaken(String username) async {
    try {
      final q = await _users
          .where('username', isEqualTo: username)
          .limit(1)
          .get();
      return q.docs.isNotEmpty;
    } catch (e) {
      debugPrint('usernameTaken failed: $e');
      return false;
    }
  }

  /// Creates the profile doc for a freshly signed-up user.
  ///
  /// The username is claimed in a Firestore transaction on
  /// vibeshort_usernames/{username}: two sign-ups racing for the same
  /// name cannot both win — the loser gets 'This username is taken'
  /// and must pick another name (the sign-up screen deletes the
  /// just-created empty auth account so the user can retry with a new
  /// username). [usernameTaken] still runs before sign-up as the fast
  /// path; the transaction is the server-side guarantee. Rules also
  /// refuse a claim doc that already exists, so the name stays unique
  /// even if the client is bypassed.
  Future<void> createUserProfile({
    required String uid,
    required String displayName,
    required String username,
    required String email,
  }) async {
    await _dbSafe.runTransaction((txn) async {
      final claimRef =
          _dbSafe.collection('vibeshort_usernames').doc(username);
      final existing = await txn.get(claimRef);
      if (existing.exists) {
        throw Exception('This username is taken. Please pick another one.');
      }
      txn.set(claimRef, {
        'uid': uid,
        'username': username,
        'createdAt': FieldValue.serverTimestamp(),
      });
      txn.set(_users.doc(uid), {
        'displayName': displayName,
        'username': username,
        'photoUrl': '',
        'bio': '',
        'email': email,
        // Phase 4 safety defaults (blueprint Sections 5 + 9). The
        // role is only ever CHANGED directly in Firestore — no app
        // UI can grant admin.
        'role': 'user',
        'status': 'active',
        'suspensionReason': '',
        'createdAt': FieldValue.serverTimestamp(),
      });
    });
  }

  /// Signup self-heal: creates the profile doc for the signed-in
  /// user when signup's own write failed after the Auth account
  /// was created (the chosen identity is stashed in PrefsService
  /// at signup), and clears the stash once a real profile is in
  /// place. Called from MainShell on every entry; a no-op for
  /// the normal case where the doc already exists. A bare doc
  /// holding only a referral code (the Wallet's ensure step can
  /// merge-create one) gets the identity filled in by merge, so
  /// nothing already stored is wiped. Never throws.
  Future<void> ensureProfileFromPending() async {
    final uid = AuthService.instance.uid;
    if (uid == null) return;
    try {
      final ref = _users.doc(uid);
      final doc = await ref.get();
      if (doc.exists) {
        final data = doc.data() as Map<String, dynamic>? ?? {};
        if (((data['username'] ?? '') as String).isNotEmpty) {
          await PrefsService.clearPendingProfile();
          return;
        }
        final pending = await PrefsService.pendingProfile();
        if (pending == null) return;
        await ref.set(
          {
            'displayName': pending['displayName'],
            'username': pending['username'],
            'email': pending['email'],
          },
          SetOptions(merge: true),
        );
        await PrefsService.clearPendingProfile();
        return;
      }
      final pending = await PrefsService.pendingProfile();
      if (pending == null) return;
      await createUserProfile(
        uid: uid,
        displayName: pending['displayName']!,
        username: pending['username']!,
        email: pending['email']!,
      );
      await PrefsService.clearPendingProfile();
    } catch (e) {
      debugPrint('ensureProfileFromPending failed: $e');
    }
  }

  /// Merges the editable profile fields into `vibeshort_users/{uid}`.
  Future<void> updateUserProfile({
    required String uid,
    required String displayName,
    required String photoUrl,
    required String bio,
  }) async {
    await _users.doc(uid).set(
      {
        'displayName': displayName,
        'photoUrl': photoUrl,
        'bio': bio,
        'updatedAt': FieldValue.serverTimestamp(),
      },
      SetOptions(merge: true),
    );
  }

  // ---------------------------------------------------------------
  // Videos
  // ---------------------------------------------------------------

  /// Newest-first video feed. Phase 4: removed videos and videos
  /// from creators the signed-in user blocked are filtered out.
  /// Settings pack: private accounts' videos are filtered out
  /// too (see [_isVisible]).
  Stream<List<VibeVideo>> videoFeed({int limit = 50}) {
    _ensureBlockedCache();
    _ensurePrivacyCaches();
    try {
      return _videos
          .orderBy('createdAt', descending: true)
          .limit(limit)
          .snapshots()
          .map((s) => s.docs
              .map(VibeVideo.fromDoc)
              .where(_isVisible)
              .toList());
    } catch (e) {
      debugPrint('videoFeed failed: $e');
      return Stream.value(const []);
    }
  }

  /// One page of the For You feed, newest first, via a document
  /// cursor (F7). One-time read — unlike [videoFeed], this is
  /// NOT a live stream: cursor pagination and a live stream
  /// cannot share one query without re-reading every earlier
  /// page on each update. New videos arrive on a manual refresh
  /// (pull-down / Home re-tap), which re-runs page 1.
  ///
  /// The cursor is the last RAW document of the previous page
  /// (not the last visible video): visibility filtering happens
  /// client-side ([_isVisible]), so a page can hold fewer than
  /// [limit] visible videos while more pages still exist.
  /// [hasMore] is true when the query returned a full page.
  /// Throws on a failed read (offline) so the caller can show
  /// a connection error instead of an empty feed.
  Future<VideoFeedPage> videoFeedPage({
    int limit = 15,
    DocumentSnapshot<Object?>? startAfter,
  }) async {
    _ensureBlockedCache();
    _ensurePrivacyCaches();
    var q = _videos.orderBy('createdAt', descending: true).limit(limit);
    if (startAfter != null) q = q.startAfterDocument(startAfter);
    final snap = await q.get();
    final videos =
        snap.docs.map(VibeVideo.fromDoc).where(_isVisible).toList();
    return VideoFeedPage(
      videos: videos,
      lastDoc: snap.docs.isEmpty ? null : snap.docs.last,
      hasMore: snap.docs.length == limit,
    );
  }

  /// Whether [v] may appear in a feed for the signed-in user:
  /// not removed by moderation, not posted by someone they
  /// blocked, and — for a private account's video — only when
  /// the viewer is the owner or follows the owner.
  bool _isVisible(VibeVideo v) {
    if (v.isRemoved) return false;
    if (_blockedIdsCache.contains(v.uid)) return false;
    final myUid = AuthService.instance.uid;
    if (v.uid != myUid &&
        _privateIdsCache.contains(v.uid) &&
        !_myFollowingCache.contains(v.uid)) {
      return false;
    }
    return true;
  }

  /// Videos uploaded by one user, newest first.
  ///
  /// NOTE: this intentionally does NOT use orderBy in the query —
  /// `where('uid') + orderBy('createdAt')` requires a composite
  /// index that does not exist in this project. The equality filter
  /// uses the automatic single-field index and sorting happens
  /// client-side instead. (Lesson carried over from Chaska.)
  Stream<List<VibeVideo>> userVideos(String uid) {
    try {
      return _videos.where('uid', isEqualTo: uid).snapshots().map((s) {
        final list = s.docs
            .map(VibeVideo.fromDoc)
            .where((v) => !v.isRemoved)
            .toList()
          ..sort((a, b) {
            // Fix round: pinned videos first (most recently
            // pinned first), then newest first.
            if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
            if (a.pinned && b.pinned) {
              final pa = a.pinnedAt ?? a.createdAt;
              final pb = b.pinnedAt ?? b.createdAt;
              return pb.compareTo(pa);
            }
            return b.createdAt.compareTo(a.createdAt);
          });
        return list;
      });
    } catch (e) {
      debugPrint('userVideos failed: $e');
      return Stream.value(const []);
    }
  }

  Future<String> addVideo({
    required String videoUrl,
    required String caption,
    String? soundName,
    String? soundId,
    String? soundSourceVideoId,
    String? soundOwnerId,
  }) async {
    final auth = AuthService.instance;
    final uid = auth.uid;
    if (uid == null) throw Exception('Please log in first.');
    // Prefer the profile doc's username/photo (the user may have
    // edited them); fall back to the auth profile.
    var username = auth.displayName;
    var photo = auth.photoUrl ?? '';
    final profile = await getUserProfile(uid);
    if (profile != null) {
      // Phase 4 (blueprint Section 9): a suspended account cannot
      // post. The app shell already shows the suspended screen;
      // this is the service-level backstop.
      if (profile.isSuspended) {
        throw Exception(
            'Your account is suspended. You cannot post videos.');
      }
      if (profile.username.isNotEmpty) username = profile.username;
      if (profile.photoUrl.isNotEmpty) photo = profile.photoUrl;
    }
    final doc = await _videos.add(VibeVideo(
      id: '',
      videoUrl: videoUrl,
      caption: caption.trim(),
      uid: uid,
      username: username,
      userPhoto: photo,
      // Editing phase: a video posted with picked music is named
      // after that track; everything else keeps the default.
      soundName: (soundName != null && soundName.trim().isNotEmpty)
          ? soundName.trim()
          : 'Original sound',
      // Fix round: built-in sound attribution, stored alongside
      // the display name so the sound can be re-opened later.
      soundId: soundId ?? '',
      // Sound page round: "Use this sound" attribution when the
      // audio came from another video's original sound.
      soundSourceVideoId: soundSourceVideoId ?? '',
      soundOwnerId: soundOwnerId ?? '',
      createdAt: DateTime.now(),
    ).toMap());
    final videoId = doc.id;
    // Launch build: tell my followers about the new video
    // (in-app notification only — never blocks the upload
    // result, and never throws).
    unawaited(_notifyFollowersOfNewVideo(
      videoId,
      VibeVideo(
        id: videoId,
        videoUrl: videoUrl,
        caption: caption,
        uid: uid,
        username: username,
        createdAt: DateTime.now(),
      ).thumbUrl,
    ));
    return videoId;
  }

  // ---------------------------------------------------------------
  // Own-video management (fix round)
  // ---------------------------------------------------------------

  /// Edits the caption (and its derived hashtags) of one of MY
  /// videos. Ownership is verified against the signed-in uid.
  Future<void> updateVideoCaption(String videoId, String caption) async {
    final uid = AuthService.instance.uid;
    if (uid == null) throw Exception('Please log in first.');
    final ref = _videos.doc(videoId);
    final doc = await ref.get();
    if (!doc.exists) throw Exception('Video not found.');
    final data = doc.data() as Map<String, dynamic>? ?? {};
    if ((data['uid'] ?? '') != uid) {
      throw Exception('You can only edit your own videos.');
    }
    final trimmed = caption.trim();
    await ref.update({
      'caption': trimmed,
      'hashtags': VibeVideo.parseHashtags(trimmed),
    });
  }

  /// Pins / unpins one of MY videos on my profile grid.
  Future<void> setVideoPinned(String videoId, bool pinned) async {
    final uid = AuthService.instance.uid;
    if (uid == null) throw Exception('Please log in first.');
    final ref = _videos.doc(videoId);
    final doc = await ref.get();
    if (!doc.exists) throw Exception('Video not found.');
    final data = doc.data() as Map<String, dynamic>? ?? {};
    if ((data['uid'] ?? '') != uid) {
      throw Exception('You can only pin your own videos.');
    }
    await ref.update({
      'pinned': pinned,
      'pinnedAt': pinned ? FieldValue.serverTimestamp() : null,
    });
  }

  /// Deletes one of MY videos: its comments go first (bounded
  /// batch), then the video doc itself, which removes it from
  /// every feed and profile. The Cloudinary media file is NOT
  /// deleted — uploads use an unsigned preset, which cannot
  /// delete assets; the orphaned file is unreachable once the
  /// doc is gone.
  Future<void> deleteOwnVideo(String videoId) async {
    final uid = AuthService.instance.uid;
    if (uid == null) throw Exception('Please log in first.');
    final ref = _videos.doc(videoId);
    final doc = await ref.get();
    if (!doc.exists) throw Exception('Video not found.');
    final data = doc.data() as Map<String, dynamic>? ?? {};
    if ((data['uid'] ?? '') != uid) {
      throw Exception('You can only delete your own videos.');
    }
    try {
      final comments = await ref.collection('comments').limit(200).get();
      if (comments.docs.isNotEmpty) {
        final batch = _dbSafe.batch();
        for (final c in comments.docs) {
          batch.delete(c.reference);
        }
        await batch.commit();
      }
    } catch (e) {
      // Comment cleanup is best-effort; deleting the video doc
      // itself is what removes it from every feed.
      debugPrint('deleteOwnVideo comments cleanup failed: $e');
    }
    await ref.delete();
  }

  // ---------------------------------------------------------------
  // Likes & comments
  // ---------------------------------------------------------------

  /// Toggle like for the current user. Returns the new liked state.
  /// A fresh like (not an unlike) also drops a notification in the
  /// video owner's Inbox.
  ///
  /// Transactional (audit, 10 Dec 2026): the likedBy list and the
  /// likes counter are read and updated inside one transaction, so
  /// a rapid double-tap can no longer double-increment the counter
  /// — the second tap sees the first tap's write and unlikes.
  Future<bool> toggleLike(VibeVideo video) async {
    final myUid = AuthService.instance.uid;
    if (myUid == null) throw Exception('Please log in first.');
    final ref = _videos.doc(video.id);
    try {
      final likedNow = await _dbSafe.runTransaction<bool>((tx) async {
        final snap = await tx.get(ref);
        if (!snap.exists) throw Exception('Video not found.');
        final data = snap.data() as Map<String, dynamic>? ?? {};
        final likedBy = ((data['likedBy'] ?? []) as List)
            .map((e) => e.toString())
            .toList();
        final likes = (data['likes'] ?? 0) as num;
        final alreadyLiked = likedBy.contains(myUid);
        if (alreadyLiked) {
          tx.update(ref, {
            'likes': likes.toInt() > 0 ? likes.toInt() - 1 : 0,
            'likedBy': FieldValue.arrayRemove([myUid]),
          });
        } else {
          tx.update(ref, {
            'likes': likes.toInt() + 1,
            'likedBy': FieldValue.arrayUnion([myUid]),
          });
        }
        return !alreadyLiked;
      });
      if (likedNow) {
        await createNotification(
          recipientId: video.uid,
          type: 'like',
          videoId: video.id,
          videoThumb: video.thumbUrl.isEmpty ? null : video.thumbUrl,
        );
      }
      return likedNow;
    } catch (e) {
      debugPrint('toggleLike failed: $e');
      rethrow;
    }
  }

  Stream<List<VibeComment>> comments(String videoId) {
    try {
      return _videos
          .doc(videoId)
          .collection('comments')
          .orderBy('createdAt', descending: false)
          .snapshots()
          .map((s) => s.docs.map(VibeComment.fromDoc).toList());
    } catch (e) {
      debugPrint('comments failed: $e');
      return Stream.value(const []);
    }
  }

  /// Client-side duplicate guard for comments (audit, 10 Dec
  /// 2026): the last posted comment (video + exact text + time).
  /// An identical comment within 10 seconds is ignored — a
  /// double-tap on Send must not post the same comment twice.
  static String _lastCommentVideoId = '';
  static String _lastCommentText = '';
  static DateTime _lastCommentAt = DateTime(2000);

  Future<void> addComment({
    required VibeVideo video,
    required String text,
  }) async {
    final auth = AuthService.instance;
    final myUid = auth.uid;
    if (myUid == null) throw Exception('Please log in first to comment.');
    final trimmed = text.trim();
    if (trimmed.isEmpty) throw Exception('Write something first.');
    if (_lastCommentVideoId == video.id &&
        _lastCommentText == trimmed &&
        DateTime.now().difference(_lastCommentAt).inSeconds < 10) {
      return;
    }
    // Prefer the profile username so comments match the profile.
    var name = auth.displayName;
    final profile = await getUserProfile(myUid);
    if (profile != null && profile.username.isNotEmpty) {
      name = profile.username;
    }
    await _videos.doc(video.id).collection('comments').add(VibeComment(
          id: '',
          uid: myUid,
          username: name,
          text: trimmed,
          createdAt: DateTime.now(),
        ).toMap());
    // Record the post for the duplicate guard above — only after
    // the write succeeded, so a failed post can be retried.
    _lastCommentVideoId = video.id;
    _lastCommentText = trimmed;
    _lastCommentAt = DateTime.now();
    await _videos.doc(video.id).update({
      'commentCount': FieldValue.increment(1),
    });
    await createNotification(
      recipientId: video.uid,
      type: 'comment',
      videoId: video.id,
      videoThumb: video.thumbUrl.isEmpty ? null : video.thumbUrl,
      text: trimmed.length > 80 ? '${trimmed.substring(0, 80)}…' : trimmed,
    );
  }

  // ---------------------------------------------------------------
  // Following (basic — Phase 1)
  // Data: vibeshort_users/{myUid}/following/{targetUid}
  // ---------------------------------------------------------------

  /// Whether the signed-in user follows [targetUid].
  Stream<bool> isFollowing(String targetUid) {
    final myUid = AuthService.instance.uid;
    if (myUid == null) return Stream.value(false);
    try {
      return _followingCol(myUid)
          .doc(targetUid)
          .snapshots()
          .map((d) => d.exists);
    } catch (e) {
      debugPrint('isFollowing failed: $e');
      return Stream.value(false);
    }
  }

  /// Follow / unfollow [targetUid] for the signed-in user. The doc
  /// carries a `targetUid` field so follower counts can be computed
  /// with a collection-group query over `following`.
  Future<void> setFollowing(String targetUid, bool follow) async {
    final myUid = AuthService.instance.uid;
    if (myUid == null) throw Exception('Please log in first.');
    if (follow) {
      await _followingCol(myUid).doc(targetUid).set({
        'targetUid': targetUid,
        'createdAt': FieldValue.serverTimestamp(),
      });
      await createNotification(recipientId: targetUid, type: 'follow');
    } else {
      await _followingCol(myUid).doc(targetUid).delete();
    }
  }

  /// How many creators [uid] follows — exact aggregate count.
  Stream<int> followingCount(String uid) {
    try {
      return _followingCol(uid).snapshots().asyncMap((_) async {
        final agg = await _followingCol(uid).count().get();
        return agg.count ?? 0;
      });
    } catch (e) {
      debugPrint('followingCount failed: $e');
      return Stream.value(0);
    }
  }

  /// How many users follow [uid]: aggregate count over every
  /// `following` doc whose targetUid is [uid].
  Stream<int> followersCount(String uid) {
    try {
      final q =
          _dbSafe.collectionGroup('following').where('targetUid', isEqualTo: uid);
      return q.snapshots().asyncMap((_) async {
        final agg = await q.count().get();
        return agg.count ?? 0;
      });
    } catch (e) {
      debugPrint('followersCount failed: $e');
      return Stream.value(0);
    }
  }

  // ---------------------------------------------------------------
  // Following feed, search & hashtags (Phase 2)
  // ---------------------------------------------------------------

  /// "Following" home tab: videos posted by everyone the signed-in
  /// user follows, newest first.
  ///
  /// The inner video query deliberately avoids orderBy (a
  /// whereIn + orderBy pair would need a composite index); results
  /// are sorted client-side instead.
  Stream<List<VibeVideo>> followingFeed() {
    final myUid = AuthService.instance.uid;
    if (myUid == null) return Stream.value(const []);
    _ensureBlockedCache();
    _ensurePrivacyCaches();
    try {
      return _followingCol(myUid).snapshots().asyncExpand((snap) {
        final uids = snap.docs.map((d) => d.id).toList();
        if (uids.isEmpty) return Stream.value(const <VibeVideo>[]);
        // Firestore whereIn takes at most 30 values: split a long
        // following list into 30-uid chunks and merge one live query
        // stream per chunk, re-sorted client-side (no composite index
        // needed, same as before). Previously only the first 30
        // followed accounts ever appeared in the feed.
        final chunks = <List<String>>[];
        for (var i = 0; i < uids.length; i += 30) {
          chunks.add(uids.sublist(
              i, i + 30 > uids.length ? uids.length : i + 30));
        }
        final controller = StreamController<List<VibeVideo>>();
        final latest = <int, List<VibeVideo>>{};
        // Raw StreamSubscription: the video query's snapshot type is
        // QuerySnapshot<Object?> here; the generic form does not match.
        final subs = <StreamSubscription>[];
        controller.onListen = () {
          for (var c = 0; c < chunks.length; c++) {
            final idx = c;
            final sub = _videos
                .where('uid', whereIn: chunks[idx])
                .snapshots()
                .listen(
              (s) {
                latest[idx] = s.docs
                    .map(VibeVideo.fromDoc)
                    .where(_isVisible)
                    .toList();
                final merged = latest.values.expand((l) => l).toList()
                  ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
                if (!controller.isClosed) controller.add(merged);
              },
              onError: (Object e) {
                if (!controller.isClosed) controller.addError(e);
              },
            );
            subs.add(sub);
          }
        };
        controller.onCancel = () async {
          for (final s in subs) {
            await s.cancel();
          }
        };
        return controller.stream;
      });
    } catch (e) {
      debugPrint('followingFeed failed: $e');
      return Stream.value(const []);
    }
  }

  /// All user profiles (bounded) for client-side Discover search —
  /// Firestore has no substring search, so filtering happens in the
  /// UI over this list.
  Stream<List<VibeUser>> allUsers({int limit = 300}) {
    try {
      return _users
          .limit(limit)
          .snapshots()
          .map((s) => s.docs.map(VibeUser.fromDoc).toList());
    } catch (e) {
      debugPrint('allUsers failed: $e');
      return Stream.value(const []);
    }
  }

  /// Videos carrying [tag] (compared against each video's effective
  /// hashtags, so pre-Phase-2 docs without a stored field still
  /// match via caption parsing). Newest first.
  Stream<List<VibeVideo>> videosByHashtag(String tag) {
    final t = tag.toLowerCase();
    return videoFeed(limit: 300).map((videos) =>
        videos.where((v) => v.effectiveHashtags.contains(t)).toList());
  }

  // ---------------------------------------------------------------
  // Sound pages (sound page round)
  // ---------------------------------------------------------------

  /// All videos using one built-in library sound, newest first.
  /// Like [userVideos], the query avoids orderBy (no composite
  /// index exists for it) and sorting happens client-side.
  Stream<List<VibeVideo>> videosWithSoundId(String soundId) {
    _ensureBlockedCache();
    _ensurePrivacyCaches();
    try {
      return _videos
          .where('soundId', isEqualTo: soundId)
          .snapshots()
          .map((s) => s.docs
              .map(VibeVideo.fromDoc)
              .where(_isVisible)
              .toList()
            ..sort((a, b) => b.createdAt.compareTo(a.createdAt)));
    } catch (e) {
      debugPrint('videosWithSoundId failed: $e');
      return Stream.value(const []);
    }
  }

  /// All videos made with "Use this sound" on one ORIGINAL
  /// sound — i.e. whose audio source is the video
  /// [sourceVideoId]. The source video itself is NOT part of
  /// this result; the sound page adds it as the first tile.
  Stream<List<VibeVideo>> videosUsingOriginalSound(String sourceVideoId) {
    _ensureBlockedCache();
    _ensurePrivacyCaches();
    try {
      return _videos
          .where('soundSourceVideoId', isEqualTo: sourceVideoId)
          .snapshots()
          .map((s) => s.docs
              .map(VibeVideo.fromDoc)
              .where(_isVisible)
              .toList()
            ..sort((a, b) => b.createdAt.compareTo(a.createdAt)));
    } catch (e) {
      debugPrint('videosUsingOriginalSound failed: $e');
      return Stream.value(const []);
    }
  }

  /// One-shot fetch of a single video (Inbox deep-links).
  Future<VibeVideo?> getVideo(String videoId) async {
    try {
      final doc = await _videos.doc(videoId).get();
      return doc.exists ? VibeVideo.fromDoc(doc) : null;
    } catch (e) {
      debugPrint('getVideo failed: $e');
      return null;
    }
  }

  // ---------------------------------------------------------------
  // Notifications / Inbox (Phase 2)
  // Data: vibeshort_notifications/{id}
  // ---------------------------------------------------------------

  /// Writes one Inbox entry for [recipientId] from the signed-in
  /// user. Silently skipped for self-actions (liking/commenting on
  /// my own video, following myself) and any failure — a
  /// notification must never break the action that triggered it.
  Future<void> createNotification({
    required String recipientId,
    required String type,
    String? videoId,
    String? videoThumb,
    String? text,
  }) async {
    final auth = AuthService.instance;
    final myUid = auth.uid;
    if (myUid == null || recipientId.isEmpty || recipientId == myUid) {
      return;
    }
    try {
      var name = auth.displayName;
      var photo = auth.photoUrl ?? '';
      final profile = await getUserProfile(myUid);
      if (profile != null) {
        if (profile.username.isNotEmpty) name = profile.username;
        if (profile.photoUrl.isNotEmpty) photo = profile.photoUrl;
      }
      await _notifications.add({
        'recipientId': recipientId,
        'actorId': myUid,
        'actorName': name,
        'actorPhoto': photo,
        'type': type,
        'videoId': videoId,
        'videoThumb': videoThumb,
        'text': text,
        'read': false,
        'createdAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      debugPrint('createNotification failed: $e');
    }
  }

  /// My Inbox, newest first. Sorted client-side: a
  /// where + orderBy query would need a composite index.
  Stream<List<VibeNotification>> notifications() {
    final myUid = AuthService.instance.uid;
    if (myUid == null) return Stream.value(const []);
    try {
      return _notifications
          .where('recipientId', isEqualTo: myUid)
          .snapshots()
          .map((s) {
        final list = s.docs.map(VibeNotification.fromDoc).toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        return list.take(80).toList();
      });
    } catch (e) {
      debugPrint('notifications failed: $e');
      return Stream.value(const []);
    }
  }

  /// Live unread count for the Inbox bottom-nav badge.
  Stream<int> unreadNotificationCount() {
    return notifications()
        .map((list) => list.where((n) => !n.read).length);
  }

  /// Marks every unread notification of mine as read (one batch).
  /// Called when the Inbox is opened.
  Future<void> markAllNotificationsRead() async {
    final myUid = AuthService.instance.uid;
    if (myUid == null) return;
    try {
      final q = await _notifications
          .where('recipientId', isEqualTo: myUid)
          .get();
      final unread = q.docs.where((d) {
        final data = d.data() as Map<String, dynamic>? ?? {};
        return (data['read'] ?? false) != true;
      }).toList();
      if (unread.isEmpty) return;
      final batch = _dbSafe.batch();
      for (final d in unread) {
        batch.update(d.reference, {'read': true});
      }
      await batch.commit();
    } catch (e) {
      debugPrint('markAllNotificationsRead failed: $e');
    }
  }

  // ---------------------------------------------------------------
  // Wallet, ledger & referrals (Phase 3)
  // Data: vibeshort_wallets/{uid}, vibeshort_transactions/{id},
  //       vibeshort_withdrawal_requests/{id}, vibeshort_referrals/{id}
  //
  // Blueprint Sections 4 + 8: the LEDGER is the source of truth.
  // Balances shown in the app are always derived by summing
  // `vibeshort_transactions`; the wallet doc only caches the same
  // numbers and is refreshed inside the same batched write that
  // adds a ledger entry — a balance is never edited on its own.
  //
  // All list queries filter on ONE field and sort client-side: a
  // where + orderBy pair would need a composite index that does
  // not exist in this project (same lesson as the Following feed).
  // ---------------------------------------------------------------

  CollectionReference get _wallets => _dbSafe.collection('vibeshort_wallets');

  CollectionReference get _transactions =>
      _dbSafe.collection('vibeshort_transactions');

  CollectionReference get _withdrawalRequests =>
      _dbSafe.collection('vibeshort_withdrawal_requests');

  CollectionReference get _referrals =>
      _dbSafe.collection('vibeshort_referrals');

  /// The referral code for [uid]: stored on the profile doc so it
  /// can be looked up at signup. Deterministic from the username +
  /// a uid fragment — stable across calls, unique per account.
  String referralCodeFor(String uid, String username) {
    final base = username.trim().isEmpty
        ? 'USER'
        : username.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    final suffix =
        (uid.length >= 6 ? uid.substring(0, 6) : uid).toUpperCase();
    return 'VIBE-$base-$suffix';
  }

  /// Creates `vibeshort_wallets/{uid}` with zero balances when it
  /// does not exist yet, and makes sure the profile doc carries a
  /// referral code. Safe to call every time the Wallet opens —
  /// existing data is never overwritten.
  Future<void> ensureWalletAndReferralCode() async {
    final uid = AuthService.instance.uid;
    if (uid == null) return;
    try {
      final wref = _wallets.doc(uid);
      final w = await wref.get();
      if (!w.exists) {
        await wref.set({
          'user_id': uid,
          'currency': WalletRules.currency,
          'cached_pending': 0,
          'cached_available': 0,
          'cached_paid': 0,
          'created_at': FieldValue.serverTimestamp(),
          'updated_at': FieldValue.serverTimestamp(),
        });
      }
      final uref = _users.doc(uid);
      final u = await uref.get();
      final data = u.data() as Map<String, dynamic>? ?? {};
      final existing = (data['referralCode'] ?? '') as String;
      if (existing.isEmpty) {
        final username = (data['username'] ?? '') as String;
        await uref.set(
          {'referralCode': referralCodeFor(uid, username)},
          SetOptions(merge: true),
        );
      }
    } catch (e) {
      debugPrint('ensureWalletAndReferralCode failed: $e');
    }
  }

  /// My referral code, live (empty until the profile doc has one).
  Stream<String> myReferralCode() {
    final uid = AuthService.instance.uid;
    if (uid == null) return Stream.value('');
    try {
      return _users.doc(uid).snapshots().map((doc) {
        final d = doc.data() as Map<String, dynamic>? ?? {};
        return (d['referralCode'] ?? '') as String;
      });
    } catch (e) {
      debugPrint('myReferralCode failed: $e');
      return Stream.value('');
    }
  }

  /// My full ledger, newest first (bounded). Balances are derived
  /// from this list via [WalletBalances.fromTransactions].
  Stream<List<VibeTransaction>> myTransactions() {
    final uid = AuthService.instance.uid;
    if (uid == null) return Stream.value(const []);
    try {
      return _transactions
          .where('user_id', isEqualTo: uid)
          .snapshots()
          .map((s) {
        final list = s.docs.map(VibeTransaction.fromDoc).toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        return list.take(100).toList();
      });
    } catch (e) {
      debugPrint('myTransactions failed: $e');
      return Stream.value(const []);
    }
  }

  /// My withdrawal requests, newest first.
  Stream<List<VibeWithdrawal>> myWithdrawals() {
    final uid = AuthService.instance.uid;
    if (uid == null) return Stream.value(const []);
    try {
      return _withdrawalRequests
          .where('user_id', isEqualTo: uid)
          .snapshots()
          .map((s) {
        final list = s.docs.map(VibeWithdrawal.fromDoc).toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        return list.take(50).toList();
      });
    } catch (e) {
      debugPrint('myWithdrawals failed: $e');
      return Stream.value(const []);
    }
  }

  /// People who signed up with MY referral code.
  Stream<List<VibeReferral>> myReferrals() {
    final uid = AuthService.instance.uid;
    if (uid == null) return Stream.value(const []);
    try {
      return _referrals
          .where('referrer_id', isEqualTo: uid)
          .snapshots()
          .map((s) {
        final list = s.docs.map(VibeReferral.fromDoc).toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        return list.take(100).toList();
      });
    } catch (e) {
      debugPrint('myReferrals failed: $e');
      return Stream.value(const []);
    }
  }

  /// MY team: everyone who signed up with my referral code, each
  /// paired with the friend's username resolved from their
  /// profile doc ('VibeShort user' when the profile has no
  /// username yet or cannot be read). Built on [myReferrals] plus
  /// one profile read per member — team sizes are small, so no
  /// extra query or index is needed.
  Stream<List<VibeTeamMember>> myTeam() {
    return myReferrals().asyncMap((refs) async {
      final members = <VibeTeamMember>[];
      for (final r in refs) {
        var name = 'VibeShort user';
        final profile = await getUserProfile(r.referredUserId);
        final username = profile?.username.trim() ?? '';
        if (username.isNotEmpty) name = username;
        members.add(VibeTeamMember(referral: r, username: name));
      }
      return members;
    });
  }

  /// Submits a withdrawal request (blueprint Section 3 journey):
  /// the user checks their AVAILABLE balance against the minimum
  /// payout rule, then submits amount + payout method + account
  /// number. Writes, in ONE batch:
  ///   1. the request doc (status: pending review — approvals are
  ///      the later Admin phase, never faked here),
  ///   2. the matching ledger entry (type withdrawal, negative
  ///      amount, status pending = funds on hold),
  ///   3. the wallet doc's refreshed cached balances.
  /// The [idempotencyKey] makes a double-tap or a retried submit
  /// return the existing request instead of creating a duplicate
  /// (blueprint Section 4).
  Future<void> submitWithdrawal({
    required double amount,
    required String payoutMethod,
    required String payoutAccount,
    String payoutAccountTitle = '',
    required String idempotencyKey,
  }) async {
    final uid = AuthService.instance.uid;
    if (uid == null) throw Exception('Please log in first.');
    // Mirror the Firestore rules bounds here so the user gets a
    // clear message instead of a raw permission-denied batch
    // failure (rules: amount Rs 500..100,000, title <= 128 chars,
    // payout method <= 32 chars, non-empty idempotency key).
    if (!amount.isFinite || amount < WalletRules.minWithdrawalPkr) {
      throw Exception(
          'Minimum withdrawal is ${formatPkr(WalletRules.minWithdrawalPkr.toDouble())}.');
    }
    if (amount > 100000) {
      throw Exception('Maximum withdrawal per request is Rs 100,000.');
    }
    if (!WalletRules.payoutMethods.contains(payoutMethod)) {
      throw Exception('Please choose a payout method.');
    }
    if (idempotencyKey.isEmpty) {
      throw Exception('Please try again.');
    }
    final title = payoutAccountTitle.trim();
    if (title.length < 3) {
      throw Exception('Please enter the account title (account holder name).');
    }
    if (title.length > 128) {
      throw Exception('Account title is too long.');
    }
    // Mobile wallets take a digits-only number; bank transfers
    // take an IBAN (letters + digits, spaces ignored).
    final String account;
    if (payoutMethod == WalletRules.bankMethod) {
      account = payoutAccount.replaceAll(' ', '').toUpperCase();
      if (account.length < 15 ||
          account.length > 34 ||
          !RegExp(r'^[A-Z0-9]+$').hasMatch(account)) {
        throw Exception('Please enter a valid IBAN for the bank transfer.');
      }
    } else {
      account = payoutAccount.replaceAll(RegExp(r'[^0-9]'), '');
      if (account.length < 10 || account.length > 15) {
        throw Exception('Please enter a valid account number.');
      }
    }
    // Idempotency: same key already submitted -> nothing to do.
    // The user_id filter is required for the rules to allow this
    // query at all (read is owner/admin only; a query filtered
    // only by idempotency_key cannot be proven owner-only).
    final dup = await _withdrawalRequests
        .where('user_id', isEqualTo: uid)
        .where('idempotency_key', isEqualTo: idempotencyKey)
        .limit(1)
        .get();
    if (dup.docs.isNotEmpty) return;
    // Available balance derived from the ledger, never from a
    // stored editable number.
    final txSnap =
        await _transactions.where('user_id', isEqualTo: uid).get();
    final txs = txSnap.docs.map(VibeTransaction.fromDoc).toList();
    final balances = WalletBalances.fromTransactions(txs);
    if (amount > balances.available) {
      throw Exception(
          'Insufficient available balance. Pending rewards cannot be withdrawn.');
    }
    final reqRef = _withdrawalRequests.doc();
    final txRef = _transactions.doc();
    final now = DateTime.now();
    final hold = VibeTransaction(
      id: txRef.id,
      userId: uid,
      type: 'withdrawal',
      amount: -amount,
      status: 'pending',
      idempotencyKey: idempotencyKey,
      reference: reqRef.id,
      createdAt: now,
    );
    final newBalances =
        WalletBalances.fromTransactions([...txs, hold]);
    final batch = _dbSafe.batch();
    batch.set(reqRef, {
      'user_id': uid,
      'amount': amount,
      'currency': WalletRules.currency,
      'payout_method': payoutMethod,
      'payout_account': account,
      'payout_account_title': title,
      'status': VibeWithdrawal.statusPendingReview,
      'idempotency_key': idempotencyKey,
      'reviewed_at': null,
      'created_at': FieldValue.serverTimestamp(),
    });
    batch.set(txRef, {
      'user_id': uid,
      'type': 'withdrawal',
      'amount': -amount,
      'currency': WalletRules.currency,
      'status': 'pending',
      'idempotency_key': idempotencyKey,
      'reference': reqRef.id,
      'created_at': FieldValue.serverTimestamp(),
    });
    batch.set(
      _wallets.doc(uid),
      {
        'user_id': uid,
        'currency': WalletRules.currency,
        'cached_pending': newBalances.pending,
        'cached_available': newBalances.available,
        'cached_paid': newBalances.paid,
        'updated_at': FieldValue.serverTimestamp(),
      },
      SetOptions(merge: true),
    );
    await batch.commit();
  }

  /// Records a referral for a freshly signed-up user who entered
  /// someone's code (blueprint Section 8). Returns true when a
  /// referral was recorded, false when the code matched nobody
  /// (or was a self-referral / duplicate) — the sign-up screen
  /// uses the result to tell the user "code not found" instead
  /// of failing silently (user's order, Nov 24). A failure here
  /// must NEVER break signup. No reward is created —
  /// qualification is decided later under the published rules,
  /// with abuse checks.
  ///
  /// The code is accepted with or without its "VIBE-" prefix
  /// (user's order, Nov 24): users often type only the part
  /// after the dash, so both forms are tried.
  Future<bool> recordReferral({
    required String newUid,
    required String rawCode,
  }) async {
    final typed = rawCode.trim().toUpperCase();
    if (typed.isEmpty) return false;
    final candidates = <String>[
      typed,
      if (!typed.startsWith('VIBE-')) 'VIBE-$typed',
    ];
    try {
      String? referrerId;
      String? matchedCode;
      for (final code in candidates) {
        final q = await _users
            .where('referralCode', isEqualTo: code)
            .limit(1)
            .get();
        if (q.docs.isNotEmpty) {
          referrerId = q.docs.first.id;
          matchedCode = code;
          break;
        }
      }
      if (referrerId == null || referrerId == newUid) return false;
      final existing = await _referrals
          .where('referred_user_id', isEqualTo: newUid)
          .limit(1)
          .get();
      if (existing.docs.isNotEmpty) return false;
      // Doc id = the new user's uid (security hardening,
      // 26 Dec 2026): one account can only ever have ONE referral
      // doc, so referral rewards cannot be farmed by creating
      // referral after referral. The Firestore rules enforce this
      // id; the existing-referral check above keeps a retry from
      // turning this set() into a denied update.
      await _referrals.doc(newUid).set({
        'referrer_id': referrerId,
        'referred_user_id': newUid,
        'code': matchedCode,
        'qualification_status': 'pending',
        'reward_transaction_id': null,
        'created_at': FieldValue.serverTimestamp(),
      });
      return true;
    } catch (e) {
      debugPrint('recordReferral failed: $e');
      return false;
    }
  }

  // ---------------------------------------------------------------
  // Coins earning (approved Oct 27, 2026)
  // Data: vibeshort_earn_claims/{claimId} — one doc per claim,
  //       used ONLY as an idempotency / daily-cap guard. The
  //       money itself always lands in the ledger
  //       (vibeshort_transactions) inside the SAME Firestore
  //       transaction, so a credit can never happen twice and a
  //       balance is never edited on its own. All reward numbers
  //       come from CoinRules (lib/models/vibe_wallet.dart).
  //
  // Claim doc ids:
  //   checkin:  {uid}_checkin_{yyyyMMdd}
  //   watchcap: {uid}_watch_{yyyyMMdd}   (field: coins = today's
  //                                        watch coins so far)
  // Ledger doc ids are deterministic for the same reason:
  //   checkin_{uid}_{yyyyMMdd}
  //   watch_{uid}_{yyyyMMdd}_{slot}   (slot 1-25, security
  //     hardening 26 Dec 2026: the old _{videoId} suffix let a
  //     forged client mint unlimited watch credits under made-up
  //     video ids; 25 slots x 2 coins is exactly the daily cap,
  //     and the rules only accept slot ids. The video id now
  //     rides in the entry's `reference` field.)
  //   refinv_{referralId} / refwel_{referralId}
  // ---------------------------------------------------------------

  CollectionReference get _earnClaims =>
      _dbSafe.collection('vibeshort_earn_claims');

  /// Asia/Karachi (UTC+5) calendar-day key — the check-in /
  /// watch-cap day boundary. Computed from UTC, NOT the device
  /// timezone, so it always matches the centre of the rules'
  /// +/-1 day Pakistan window (a device set to another timezone
  /// can no longer shift its earning day; a device clock that is
  /// wrong by more than a day is still refused by the rules).
  String _dayKey([DateTime? when]) {
    final d = (when ?? DateTime.now()).toUtc().add(
          const Duration(hours: 5),
        );
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '${d.year}$m$day';
  }

  Map<String, dynamic> _coinTxData({
    required String userId,
    required String type,
    required int coins,
    required String idempotencyKey,
    String reference = '',
  }) {
    return {
      'user_id': userId,
      'type': type,
      'amount': CoinRules.pkrForCoins(coins),
      'currency': WalletRules.currency,
      'status': 'available',
      'idempotency_key': idempotencyKey,
      'reference': reference,
      'created_at': FieldValue.serverTimestamp(),
    };
  }

  /// Recomputes one user's wallet cache from their full ledger
  /// (the cache is a cross-check copy; the ledger stays the
  /// source of truth). Used after coin credits, whose writes
  /// span users and cannot ride the withdrawal batch helper.
  Future<void> _refreshWalletCache(String uid) async {
    try {
      final snap =
          await _transactions.where('user_id', isEqualTo: uid).get();
      final txs = snap.docs.map(VibeTransaction.fromDoc).toList();
      final b = WalletBalances.fromTransactions(txs);
      await _wallets.doc(uid).set(
        {
          'user_id': uid,
          'currency': WalletRules.currency,
          'cached_pending': b.pending,
          'cached_available': b.available,
          'cached_paid': b.paid,
          'updated_at': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );
    } catch (e) {
      debugPrint('_refreshWalletCache failed: $e');
    }
  }

  /// Has today's daily check-in already been claimed?
  Stream<bool> dailyCheckInClaimed() {
    final uid = AuthService.instance.uid;
    if (uid == null) return Stream.value(false);
    try {
      return _earnClaims
          .doc('${uid}_checkin_${_dayKey()}')
          .snapshots()
          .map((d) => d.exists);
    } catch (e) {
      debugPrint('dailyCheckInClaimed failed: $e');
      return Stream.value(false);
    }
  }

  /// Claims today's +10 check-in coins. The claim doc and the
  /// ledger entry are written in one transaction keyed by
  /// uid+day, so a double-tap or retry can never pay twice.
  /// A denied/failed write reports [CheckInResult.failed], never
  /// "already claimed".
  Future<CheckInResult> claimDailyCheckIn() async {
    final uid = AuthService.instance.uid;
    if (uid == null) return CheckInResult.failed;
    final day = _dayKey();
    final claimRef = _earnClaims.doc('${uid}_checkin_$day');
    final txRef = _transactions.doc('checkin_${uid}_$day');
    try {
      final credited = await _dbSafe.runTransaction<bool>((tx) async {
        final claim = await tx.get(claimRef);
        if (claim.exists) return false;
        final existing = await tx.get(txRef);
        if (existing.exists) return false;
        tx.set(claimRef, {
          'user_id': uid,
          'kind': 'checkin',
          'day': day,
          'coins': CoinRules.dailyCheckInCoins,
          'created_at': FieldValue.serverTimestamp(),
        });
        tx.set(
          txRef,
          _coinTxData(
            userId: uid,
            type: CoinRules.typeDailyCheckIn,
            coins: CoinRules.dailyCheckInCoins,
            idempotencyKey: 'checkin_${uid}_$day',
          ),
        );
        return true;
      });
      if (credited) await _refreshWalletCache(uid);
      return credited
          ? CheckInResult.credited
          : CheckInResult.alreadyClaimed;
    } catch (e) {
      debugPrint('claimDailyCheckIn failed: $e');
      return CheckInResult.failed;
    }
  }

  /// Called by the feed player when a video has been watched to
  /// (near-)completion — once per video card. Two best-effort
  /// jobs, each idempotent; a failure here must NEVER disturb
  /// playback:
  ///   1. my referral qualification — if I signed up with
  ///      someone's code, this first completed watch qualifies
  ///      the referral: the inviter gets +100 coins and I get
  ///      +50 welcome coins, in one transaction.
  ///   2. my watch reward — +2 coins for this video (never for
  ///      my own videos), capped per day by CoinRules.
  Future<void> reportWatchCompleted(VibeVideo video) async {
    final uid = AuthService.instance.uid;
    if (uid == null) return;
    await _qualifyMyReferralIfNeeded(uid);
    if (video.uid != uid) {
      await _creditWatchReward(uid, video.id);
    }
  }

  Future<void> _qualifyMyReferralIfNeeded(String uid) async {
    try {
      final q = await _referrals
          .where('referred_user_id', isEqualTo: uid)
          .get();
      if (q.docs.isEmpty) return;
      // One account must only ever qualify ONE referral. New
      // referrals use doc id == uid; legacy ones have random ids.
      // If duplicates exist (only possible from before the
      // doc-id rule, or a forged client), qualify only the
      // uid-id doc and never a second one — an unordered
      // limit(1) pick could otherwise pay a duplicate pair.
      // Duplicates with no uid-id doc need admin cleanup first.
      QueryDocumentSnapshot<Object?>? refDoc;
      for (final d in q.docs) {
        if (d.id == uid) refDoc = d;
      }
      refDoc ??= q.docs.length == 1 ? q.docs.first : null;
      if (refDoc == null) {
        debugPrint(
            '_qualifyMyReferralIfNeeded: duplicate referral docs '
            'for $uid, skipping until cleaned up');
        return;
      }
      final data = refDoc.data() as Map<String, dynamic>? ?? {};
      final refDocId = refDoc.id;
      if ((data['qualification_status'] ?? 'pending') != 'pending') {
        return;
      }
      final referrerId = (data['referrer_id'] ?? '') as String;
      if (referrerId.isEmpty || referrerId == uid) return;
      final refRef = _referrals.doc(refDocId);
      final inviterTxRef = _transactions.doc('refinv_$refDocId');
      final welcomeTxRef = _transactions.doc('refwel_$refDocId');
      final done = await _dbSafe.runTransaction<bool>((tx) async {
        final fresh = await tx.get(refRef);
        final d = fresh.data() as Map<String, dynamic>? ?? {};
        if ((d['qualification_status'] ?? 'pending') != 'pending') {
          return false;
        }
        final inviterExisting = await tx.get(inviterTxRef);
        if (!inviterExisting.exists) {
          tx.set(
            inviterTxRef,
            _coinTxData(
              userId: referrerId,
              type: CoinRules.typeReferralInviter,
              coins: CoinRules.inviteRewardCoins,
              idempotencyKey: 'refinv_$refDocId',
              reference: refDocId,
            ),
          );
        }
        final welcomeExisting = await tx.get(welcomeTxRef);
        if (!welcomeExisting.exists) {
          tx.set(
            welcomeTxRef,
            _coinTxData(
              userId: uid,
              type: CoinRules.typeReferralWelcome,
              coins: CoinRules.welcomeRewardCoins,
              idempotencyKey: 'refwel_$refDocId',
              reference: refDocId,
            ),
          );
        }
        tx.update(refRef, {
          'qualification_status': 'qualified',
          'reward_transaction_id': inviterTxRef.id,
          'qualified_at': FieldValue.serverTimestamp(),
        });
        return true;
      });
      if (done) {
        await _refreshWalletCache(referrerId);
        await _refreshWalletCache(uid);
      }
    } catch (e) {
      debugPrint('_qualifyMyReferralIfNeeded failed: $e');
    }
  }

  Future<void> _creditWatchReward(String uid, String videoId) async {
    // The rules require the ledger `reference` (video id) to be
    // non-empty and <= 128 chars; anything else can never credit.
    if (videoId.isEmpty || videoId.length > 128) return;
    final day = _dayKey();
    final capRef = _earnClaims.doc('${uid}_watch_$day');
    try {
      // One reward per video per day (the slot id below no longer
      // carries the video id, so check the ledger reference).
      // Best-effort: if this read fails, the daily slot ceiling
      // in the rules still bounds the total.
      try {
        final sameVideo = await _transactions
            .where('user_id', isEqualTo: uid)
            .where('reference', isEqualTo: videoId)
            .get();
        final alreadyPaidToday = sameVideo.docs
            .map(VibeTransaction.fromDoc)
            .any((t) =>
                t.type == CoinRules.typeWatchReward &&
                _dayKey(t.createdAt) == day);
        if (alreadyPaidToday) return;
      } catch (e) {
        debugPrint('_creditWatchReward video check failed: $e');
      }
      final credited = await _dbSafe.runTransaction<bool>((tx) async {
        final capSnap = await tx.get(capRef);
        final capData = capSnap.data() as Map<String, dynamic>? ?? {};
        final soFar = (capData['coins'] as num?)?.toInt() ?? 0;
        if (soFar + CoinRules.watchRewardCoins >
            CoinRules.watchDailyCapCoins) {
          return false; // daily watch cap reached
        }
        // Slot 1-25 for today (2 coins each = the 50/day cap).
        // The rules only accept these ids, so no client can mint
        // more than 25 watch credits a day. Skip slots that
        // already exist (a forged/pre-created slot must not wedge
        // earning for the rest of the day).
        var slot = soFar ~/ CoinRules.watchRewardCoins + 1;
        DocumentReference? txRef;
        while (slot * CoinRules.watchRewardCoins <=
            CoinRules.watchDailyCapCoins) {
          final candidate =
              _transactions.doc('watch_${uid}_${day}_$slot');
          final existing = await tx.get(candidate);
          if (!existing.exists) {
            txRef = candidate;
            break;
          }
          slot++;
        }
        if (txRef == null) return false; // all of today's slots used
        tx.set(
          capRef,
          {
            'user_id': uid,
            'kind': 'watch_cap',
            'day': day,
            'coins': soFar + CoinRules.watchRewardCoins,
            'updated_at': FieldValue.serverTimestamp(),
          },
          SetOptions(merge: true),
        );
        tx.set(
          txRef,
          _coinTxData(
            userId: uid,
            type: CoinRules.typeWatchReward,
            coins: CoinRules.watchRewardCoins,
            idempotencyKey: txRef.id,
            reference: videoId,
          ),
        );
        return true;
      });
      if (credited) await _refreshWalletCache(uid);
    } catch (e) {
      debugPrint('_creditWatchReward failed: $e');
    }
  }

  // ---------------------------------------------------------------
  // Safety: reports & blocks (Phase 4)
  // Data: vibeshort_reports/{id}, vibeshort_blocks/{id}
  //
  // Blueprint Section 9 (report + block mechanisms) and Section 8
  // (reports schema). Blocks are stored as flat docs
  // `{blocker_id}_{blocked_id}`; a blocked creator's videos are
  // filtered out of every feed the blocker sees.
  // ---------------------------------------------------------------

  CollectionReference get _reports => _dbSafe.collection('vibeshort_reports');

  CollectionReference get _blocks => _dbSafe.collection('vibeshort_blocks');

  CollectionReference get _auditLogs =>
      _dbSafe.collection('vibeshort_audit_logs');

  CollectionReference get _settingsCol =>
      _dbSafe.collection('vibeshort_settings');

  /// In-memory cache of the creators the signed-in user blocked,
  /// kept fresh by a snapshot listener so feed filters stay cheap.
  Set<String> _blockedIdsCache = {};
  String? _blockedCacheUid;
  StreamSubscription<QuerySnapshot>? _blockedSub;

  void _ensureBlockedCache() {
    final uid = AuthService.instance.uid;
    if (uid == null) {
      _blockedIdsCache = {};
      return;
    }
    if (_blockedCacheUid == uid) return;
    _blockedCacheUid = uid;
    _blockedIdsCache = {};
    _blockedSub?.cancel();
    try {
      _blockedSub = _blocks
          .where('blocker_id', isEqualTo: uid)
          .snapshots()
          .listen((s) {
        _blockedIdsCache = s.docs
            .map((d) =>
                ((d.data() as Map<String, dynamic>? ?? {})['blocked_id'] ??
                        '')
                    .toString())
            .where((id) => id.isNotEmpty)
            .toSet();
      }, onError: (Object e) => debugPrint('blocked cache failed: $e'));
    } catch (e) {
      debugPrint('blocked cache setup failed: $e');
    }
  }

  /// Whether the signed-in user has blocked [targetUid] (live).
  Stream<bool> isBlocked(String targetUid) {
    final uid = AuthService.instance.uid;
    if (uid == null) return Stream.value(false);
    try {
      return _blocks
          .doc('${uid}_$targetUid')
          .snapshots()
          .map((d) => d.exists);
    } catch (e) {
      debugPrint('isBlocked failed: $e');
      return Stream.value(false);
    }
  }

  /// Whether [targetUid] has blocked the signed-in user (live).
  /// Launch build: DMs are refused in both directions when a
  /// block exists (audit, 10 Dec 2026 — a blocked ex-friend
  /// must not be able to keep messaging).
  Stream<bool> isBlockedBy(String targetUid) {
    final uid = AuthService.instance.uid;
    if (uid == null) return Stream.value(false);
    try {
      return _blocks
          .doc('${targetUid}_$uid')
          .snapshots()
          .map((d) => d.exists);
    } catch (e) {
      debugPrint('isBlockedBy failed: $e');
      return Stream.value(false);
    }
  }

  /// Blocks [targetUid]: their videos disappear from my feeds and
  /// I stop following them.
  Future<void> blockUser(String targetUid) async {
    final uid = AuthService.instance.uid;
    if (uid == null) throw Exception('Please log in first.');
    if (targetUid == uid) {
      throw Exception('You cannot block your own account.');
    }
    await _blocks.doc('${uid}_$targetUid').set({
      'blocker_id': uid,
      'blocked_id': targetUid,
      'created_at': FieldValue.serverTimestamp(),
    });
    _blockedIdsCache = {..._blockedIdsCache, targetUid};
    try {
      await setFollowing(targetUid, false);
    } catch (_) {
      // Unfollow is best-effort; the block itself already stands.
    }
    // Blocking ends the connection: an ACCEPTED friend request is
    // deleted (unfriend) so unblocking does not silently restore
    // DMs — a fresh request is needed to message again. The rules
    // allow either party to delete an accepted request; a pending
    // request is left alone (it was never accepted). Best-effort:
    // until the updated rules are published live, the delete is
    // refused and the block itself still stands.
    try {
      final req = await _latestRequestBetween(uid, targetUid);
      if (req != null) {
        final data = req.data() as Map<String, dynamic>? ?? {};
        if ((data['status'] ?? '') == 'accepted') {
          await _friendRequests.doc(req.id).delete();
        }
      }
    } catch (_) {}
  }

  Future<void> unblockUser(String targetUid) async {
    final uid = AuthService.instance.uid;
    if (uid == null) throw Exception('Please log in first.');
    await _blocks.doc('${uid}_$targetUid').delete();
    _blockedIdsCache = {..._blockedIdsCache}..remove(targetUid);
  }

  /// Submits a report (blueprint Section 9). One open report per
  /// reporter per target: a repeat submit quietly succeeds without
  /// creating a duplicate queue entry.
  Future<void> submitReport({
    required String targetType,
    required String targetId,
    required String targetOwnerId,
    required String reason,
  }) async {
    final uid = AuthService.instance.uid;
    if (uid == null) throw Exception('Please log in first.');
    final existing = await _reports
        .where('reporter_id', isEqualTo: uid)
        .where('target_id', isEqualTo: targetId)
        .where('status', isEqualTo: VibeReport.statusOpen)
        .limit(1)
        .get();
    if (existing.docs.isNotEmpty) return;
    await _reports.add({
      'reporter_id': uid,
      'target_type': targetType,
      'target_id': targetId,
      'target_owner_id': targetOwnerId,
      'reason': reason,
      'status': VibeReport.statusOpen,
      'resolution': '',
      'resolved_by': '',
      'resolved_at': null,
      'created_at': FieldValue.serverTimestamp(),
    });
  }

  // ---------------------------------------------------------------
  // Admin panel (Phase 4)
  // Blueprint Section 5 modules + Section 9 moderation. EVERY
  // action first verifies the signed-in user's role in Firestore
  // ([_assertAdmin]) and writes an audit entry
  // (`vibeshort_audit_logs`). Balance changes go ONLY through
  // ledger entries — the same rule as Phase 3: approving a
  // withdrawal flips its hold entry to 'paid', rejecting flips it
  // to 'rejected'; the wallet cache is refreshed in the same
  // batch from the recomputed ledger.
  // ---------------------------------------------------------------

  /// Live admin check for UI gating: true only while the signed-in
  /// user's own doc carries role == 'admin'.
  Stream<bool> myIsAdmin() {
    final uid = AuthService.instance.uid;
    if (uid == null) return Stream.value(false);
    return userProfile(uid).map((p) => p?.isAdmin ?? false);
  }

  /// Hard gate used by every admin action: re-reads the caller's
  /// own profile doc and refuses when the role is not admin.
  Future<String> _assertAdmin() async {
    final uid = AuthService.instance.uid;
    if (uid == null) throw Exception('Please log in first.');
    final profile = await getUserProfile(uid);
    if (profile == null || !profile.isAdmin) {
      throw Exception('Admin access required.');
    }
    return uid;
  }

  /// Appends one audit entry. Called inside the same flow as the
  /// action it records (blueprint Section 5: audit trail).
  Future<void> _writeAudit(
    String adminId, {
    required String action,
    required String targetType,
    required String targetId,
    String reason = '',
  }) async {
    await _auditLogs.add({
      'admin_id': adminId,
      'action': action,
      'target_type': targetType,
      'target_id': targetId,
      'reason': reason,
      'created_at': FieldValue.serverTimestamp(),
    });
  }

  // ---- Dashboard ----

  Future<int> _countAll(CollectionReference col) async {
    final agg = await col.count().get();
    return agg.count ?? 0;
  }

  Future<int> _countWhere(
      CollectionReference col, String field, Object value) async {
    final agg = await col.where(field, isEqualTo: value).count().get();
    return agg.count ?? 0;
  }

  /// Dashboard totals (blueprint Section 5: user totals, uploads,
  /// views, reports). Views are summed over a bounded recent slice
  /// of videos (no per-view counter collection exists).
  Future<Map<String, int>> adminDashboardTotals() async {
    await _assertAdmin();
    final results = await Future.wait([
      _countAll(_users),
      _countAll(_videos),
      _countWhere(_reports, 'status', VibeReport.statusOpen),
      _countWhere(_withdrawalRequests, 'status',
          VibeWithdrawal.statusPendingReview),
    ]);
    var views = 0;
    try {
      final snap = await _videos.limit(500).get();
      for (final d in snap.docs) {
        final data = d.data() as Map<String, dynamic>? ?? {};
        views += (data['views'] as num?)?.toInt() ?? 0;
      }
    } catch (e) {
      debugPrint('adminDashboardTotals views failed: $e');
    }
    return {
      'users': results[0],
      'videos': results[1],
      'openReports': results[2],
      'pendingWithdrawals': results[3],
      'views': views,
    };
  }

  // ---- Reports queue & video moderation ----

  /// All reports, open first then newest (client-side ordering —
  /// where + orderBy would need a composite index).
  Stream<List<VibeReport>> adminReports() {
    try {
      return _reports.limit(300).snapshots().map((s) {
        final list = s.docs.map(VibeReport.fromDoc).toList()
          ..sort((a, b) {
            if (a.isOpen != b.isOpen) return a.isOpen ? -1 : 1;
            return b.createdAt.compareTo(a.createdAt);
          });
        return list;
      });
    } catch (e) {
      debugPrint('adminReports failed: $e');
      return Stream.value(const []);
    }
  }

  /// Open reports for one target (video moderation actions act on
  /// the video's whole open queue).
  Future<List<QueryDocumentSnapshot>> _openReportsFor(
      String targetType, String targetId) async {
    final q = await _reports
        .where('target_type', isEqualTo: targetType)
        .where('target_id', isEqualTo: targetId)
        .where('status', isEqualTo: VibeReport.statusOpen)
        .get();
    return q.docs;
  }

  /// Resolves or dismisses one report, recording the decision
  /// reason (blueprint Section 5: "decision reason ... audit
  /// trail").
  Future<void> resolveReport(
    VibeReport report, {
    required bool dismiss,
    required String reason,
  }) async {
    final adminId = await _assertAdmin();
    final status =
        dismiss ? VibeReport.statusDismissed : VibeReport.statusResolved;
    await _reports.doc(report.id).update({
      'status': status,
      'resolution': reason,
      'resolved_by': adminId,
      'resolved_at': FieldValue.serverTimestamp(),
    });
    await _writeAudit(
      adminId,
      action: dismiss ? 'report_dismiss' : 'report_resolve',
      targetType: 'report',
      targetId: report.id,
      reason: reason,
    );
  }

  /// Video moderation — Keep: the video stays; its open reports
  /// are dismissed with the review decision recorded.
  Future<void> keepVideo(String videoId, {required String reason}) async {
    final adminId = await _assertAdmin();
    final open = await _openReportsFor('video', videoId);
    final batch = _dbSafe.batch();
    for (final d in open) {
      batch.update(d.reference, {
        'status': VibeReport.statusDismissed,
        'resolution': reason,
        'resolved_by': adminId,
        'resolved_at': FieldValue.serverTimestamp(),
      });
    }
    await batch.commit();
    await _writeAudit(
      adminId,
      action: 'video_keep',
      targetType: 'video',
      targetId: videoId,
      reason: reason,
    );
  }

  /// Video moderation — Remove: moderation_status becomes
  /// 'removed', which filters the video out of every feed; its
  /// open reports are resolved as actioned.
  Future<void> removeVideo(String videoId, {required String reason}) async {
    final adminId = await _assertAdmin();
    await _videos.doc(videoId).update({'moderationStatus': 'removed'});
    final open = await _openReportsFor('video', videoId);
    if (open.isNotEmpty) {
      final batch = _dbSafe.batch();
      for (final d in open) {
        batch.update(d.reference, {
          'status': VibeReport.statusResolved,
          'resolution': 'Video removed. $reason'.trim(),
          'resolved_by': adminId,
          'resolved_at': FieldValue.serverTimestamp(),
        });
      }
      await batch.commit();
    }
    await _writeAudit(
      adminId,
      action: 'video_remove',
      targetType: 'video',
      targetId: videoId,
      reason: reason,
    );
  }

  // ---- User management ----

  /// Suspends an account with a recorded reason (blueprint
  /// Section 5). The suspended user sees the suspended screen and
  /// cannot post.
  Future<void> suspendUser(String targetUid,
      {required String reason}) async {
    final adminId = await _assertAdmin();
    if (targetUid == adminId) {
      throw Exception('You cannot suspend your own admin account.');
    }
    await _users.doc(targetUid).set(
      {
        'status': 'suspended',
        'suspensionReason': reason,
        'suspendedBy': adminId,
        'suspendedAt': FieldValue.serverTimestamp(),
      },
      SetOptions(merge: true),
    );
    await _writeAudit(
      adminId,
      action: 'user_suspend',
      targetType: 'user',
      targetId: targetUid,
      reason: reason,
    );
  }

  Future<void> restoreUser(String targetUid) async {
    final adminId = await _assertAdmin();
    await _users.doc(targetUid).set(
      {
        'status': 'active',
        'suspensionReason': '',
        'restoredBy': adminId,
        'restoredAt': FieldValue.serverTimestamp(),
      },
      SetOptions(merge: true),
    );
    await _writeAudit(
      adminId,
      action: 'user_restore',
      targetType: 'user',
      targetId: targetUid,
    );
  }

  // ---- Withdrawals review ----

  /// All withdrawal requests for the Admin panel, pending review
  /// first, then newest.
  Stream<List<VibeWithdrawal>> adminWithdrawals() {
    try {
      return _withdrawalRequests.limit(200).snapshots().map((s) {
        final list = s.docs.map(VibeWithdrawal.fromDoc).toList()
          ..sort((a, b) {
            final ap = a.status == VibeWithdrawal.statusPendingReview;
            final bp = b.status == VibeWithdrawal.statusPendingReview;
            if (ap != bp) return ap ? -1 : 1;
            return b.createdAt.compareTo(a.createdAt);
          });
        return list;
      });
    } catch (e) {
      debugPrint('adminWithdrawals failed: $e');
      return Stream.value(const []);
    }
  }

  /// All referrals for the Admin panel, newest first.
  Stream<List<VibeReferral>> adminReferrals() {
    try {
      return _referrals.limit(300).snapshots().map((s) {
        final list = s.docs.map(VibeReferral.fromDoc).toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        return list;
      });
    } catch (e) {
      debugPrint('adminReferrals failed: $e');
      return Stream.value(const []);
    }
  }

  /// The single ledger hold entry created with a withdrawal
  /// request (type 'withdrawal', reference = request id).
  Future<QueryDocumentSnapshot?> _withdrawalHold(String requestId) async {
    final q = await _transactions
        .where('type', isEqualTo: 'withdrawal')
        .where('reference', isEqualTo: requestId)
        .limit(1)
        .get();
    return q.docs.isEmpty ? null : q.docs.first;
  }

  /// Refreshes a wallet doc's cached balances inside [batch],
  /// recomputed from the full ledger with [statusOverrides]
  /// applied (the batch's own writes are not visible to reads
  /// yet, so the pending hold flip is applied in memory).
  Future<void> _refreshWalletCacheInBatch(
    WriteBatch batch,
    String uid, {
    Map<String, String> statusOverrides = const {},
  }) async {
    final snap = await _transactions.where('user_id', isEqualTo: uid).get();
    final txs = snap.docs.map((d) {
      final t = VibeTransaction.fromDoc(d);
      final override = statusOverrides[t.id];
      if (override == null) return t;
      return VibeTransaction(
        id: t.id,
        userId: t.userId,
        type: t.type,
        amount: t.amount,
        currency: t.currency,
        status: override,
        idempotencyKey: t.idempotencyKey,
        reference: t.reference,
        createdAt: t.createdAt,
      );
    }).toList();
    final b = WalletBalances.fromTransactions(txs);
    batch.set(
      _wallets.doc(uid),
      {
        'user_id': uid,
        'currency': WalletRules.currency,
        'cached_pending': b.pending,
        'cached_available': b.available,
        'cached_paid': b.paid,
        'updated_at': FieldValue.serverTimestamp(),
      },
      SetOptions(merge: true),
    );
  }

  /// Approves a pending withdrawal (blueprint Sections 4 + 5):
  /// records the provider reference, flips the request to 'paid'
  /// and its ledger hold to 'paid' in one batch. Idempotent: an
  /// already-reviewed request is left untouched, so a double tap
  /// can never pay twice.
  Future<void> approveWithdrawal(
    VibeWithdrawal w, {
    required String providerReference,
  }) async {
    final adminId = await _assertAdmin();
    final reqRef = _withdrawalRequests.doc(w.id);
    final fresh = await reqRef.get();
    if (!fresh.exists) throw Exception('Request not found.');
    final current = VibeWithdrawal.fromDoc(fresh);
    if (current.status != VibeWithdrawal.statusPendingReview) return;
    final hold = await _withdrawalHold(w.id);
    if (hold == null) {
      throw Exception('Ledger hold entry not found for this request.');
    }
    final batch = _dbSafe.batch();
    batch.update(reqRef, {
      'status': VibeWithdrawal.statusPaid,
      'provider_reference': providerReference,
      'reviewed_by': adminId,
      'reviewed_at': FieldValue.serverTimestamp(),
    });
    batch.update(hold.reference, {'status': 'paid'});
    await _refreshWalletCacheInBatch(batch, current.userId,
        statusOverrides: {hold.id: 'paid'});
    await batch.commit();
    await _writeAudit(
      adminId,
      action: 'withdrawal_approve',
      targetType: 'withdrawal',
      targetId: w.id,
      reason: 'Provider reference: $providerReference',
    );
  }

  /// Rejects a pending withdrawal: the request is marked rejected
  /// with the reason and the ledger hold flips to 'rejected',
  /// which releases the held funds back to the user's available
  /// balance (ledger-derived, exactly as Phase 3 defined).
  Future<void> rejectWithdrawal(
    VibeWithdrawal w, {
    required String reason,
  }) async {
    final adminId = await _assertAdmin();
    final reqRef = _withdrawalRequests.doc(w.id);
    final fresh = await reqRef.get();
    if (!fresh.exists) throw Exception('Request not found.');
    final current = VibeWithdrawal.fromDoc(fresh);
    if (current.status != VibeWithdrawal.statusPendingReview) return;
    final hold = await _withdrawalHold(w.id);
    if (hold == null) {
      throw Exception('Ledger hold entry not found for this request.');
    }
    final batch = _dbSafe.batch();
    batch.update(reqRef, {
      'status': VibeWithdrawal.statusRejected,
      'review_reason': reason,
      'reviewed_by': adminId,
      'reviewed_at': FieldValue.serverTimestamp(),
    });
    batch.update(hold.reference, {'status': 'rejected'});
    await _refreshWalletCacheInBatch(batch, current.userId,
        statusOverrides: {hold.id: 'rejected'});
    await batch.commit();
    await _writeAudit(
      adminId,
      action: 'withdrawal_reject',
      targetType: 'withdrawal',
      targetId: w.id,
      reason: reason,
    );
  }

  // ---- Referral controls ----

  /// Marks a referral ineligible (blueprint Section 5: track
  /// referrals, detect abuse, reverse ineligible rewards). Phase
  /// 3 created no reward money, so this records the status change
  /// plus the audit entry; if a reward transaction ever exists
  /// for it, its id stays on the referral doc for reversal.
  Future<void> markReferralIneligible(
    VibeReferral referral, {
    required String reason,
  }) async {
    final adminId = await _assertAdmin();
    await _referrals.doc(referral.id).update({
      'qualification_status': 'rejected',
      'reviewed_by': adminId,
      'reviewed_at': FieldValue.serverTimestamp(),
    });
    await _writeAudit(
      adminId,
      action: 'referral_ineligible',
      targetType: 'referral',
      targetId: referral.id,
      reason: reason,
    );
  }

  // ---- Audit log & app settings ----

  /// The audit trail, newest first (read-only in the panel).
  Stream<List<VibeAuditLog>> auditLogs() {
    try {
      return _auditLogs.limit(200).snapshots().map((s) {
        final list = s.docs.map(VibeAuditLog.fromDoc).toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        return list;
      });
    } catch (e) {
      debugPrint('auditLogs failed: $e');
      return Stream.value(const []);
    }
  }

  /// Live app settings (maintenance notice). Emits defaults when
  /// the doc does not exist or Firebase is not ready.
  Stream<VibeSettings> appSettings() {
    try {
      return _settingsCol
          .doc('app')
          .snapshots()
          .map((d) => d.exists ? VibeSettings.fromDoc(d) : const VibeSettings());
    } catch (e) {
      debugPrint('appSettings failed: $e');
      return Stream.value(const VibeSettings());
    }
  }

  Future<void> updateAppSettings({
    required bool maintenanceOn,
    required String maintenanceNotice,
  }) async {
    final adminId = await _assertAdmin();
    await _settingsCol.doc('app').set({
      'maintenance_on': maintenanceOn,
      'maintenance_notice': maintenanceNotice.trim(),
      'updated_by': adminId,
      'updated_at': FieldValue.serverTimestamp(),
    });
    await _writeAudit(
      adminId,
      action: 'settings_update',
      targetType: 'settings',
      targetId: 'app',
      reason: maintenanceOn
          ? 'Maintenance notice ON: ${maintenanceNotice.trim()}'
          : 'Maintenance notice OFF',
    );
  }

  // ---------------------------------------------------------------
  // Settings pack: privacy caches, preferences, activity,
  // views and account deletion.
  // ---------------------------------------------------------------

  /// Ids of accounts whose profile is private, kept fresh by a
  /// snapshot listener so [_isVisible] stays cheap (same pattern
  /// as the blocked cache above).
  Set<String> _privateIdsCache = {};

  /// Ids the signed-in user follows, for the same filter.
  Set<String> _myFollowingCache = {};
  String? _privacyCacheUid;
  StreamSubscription<QuerySnapshot>? _privateSub;
  StreamSubscription<QuerySnapshot>? _followingCacheSub;

  void _ensurePrivacyCaches() {
    final uid = AuthService.instance.uid;
    if (uid == null) {
      _privateIdsCache = {};
      _myFollowingCache = {};
      return;
    }
    if (_privacyCacheUid == uid) return;
    _privacyCacheUid = uid;
    _privateIdsCache = {};
    _myFollowingCache = {};
    _privateSub?.cancel();
    _followingCacheSub?.cancel();
    try {
      _privateSub = _users
          .where('isPrivate', isEqualTo: true)
          .snapshots()
          .listen((s) {
        _privateIdsCache = s.docs.map((d) => d.id).toSet();
      }, onError: (Object e) => debugPrint('private cache failed: $e'));
      _followingCacheSub = _followingCol(uid).snapshots().listen((s) {
        _myFollowingCache = s.docs.map((d) => d.id).toSet();
      },
          onError: (Object e) =>
              debugPrint('following cache failed: $e'));
    } catch (e) {
      debugPrint('privacy cache setup failed: $e');
    }
  }

  /// Merges settings/preference fields into my profile doc
  /// (`isPrivate`, `notifLikes`, visibility prefs...).
  Future<void> updateMySettings(Map<String, dynamic> fields) async {
    final uid = AuthService.instance.uid;
    if (uid == null) throw Exception('Please log in first.');
    await _users.doc(uid).set(
      {...fields, 'updatedAt': FieldValue.serverTimestamp()},
      SetOptions(merge: true),
    );
  }

  /// Videos I liked (Activity center), newest first. Removed
  /// videos are filtered out.
  Stream<List<VibeVideo>> likedVideos() {
    final myUid = AuthService.instance.uid;
    if (myUid == null) return Stream.value(const []);
    try {
      return _videos
          .where('likedBy', arrayContains: myUid)
          .snapshots()
          .map((s) {
        final list = s.docs
            .map(VibeVideo.fromDoc)
            .where((v) => !v.isRemoved)
            .toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        return list;
      });
    } catch (e) {
      debugPrint('likedVideos failed: $e');
      return Stream.value(const []);
    }
  }

  CollectionReference _historyCol(String uid) =>
      _users.doc(uid).collection('history');

  /// Records that the signed-in user watched [videoId] now
  /// (Activity center → Watch history). Best-effort: a failed
  /// write must never disturb playback.
  Future<void> recordWatch(String videoId) async {
    final uid = AuthService.instance.uid;
    if (uid == null || videoId.isEmpty) return;
    try {
      await _historyCol(uid).doc(videoId).set({
        'videoId': videoId,
        'watchedAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      debugPrint('recordWatch failed: $e');
    }
  }

  /// My watch history, most recently watched first (bounded).
  /// Entries whose video was deleted or removed are skipped.
  Stream<List<VibeVideo>> watchHistory({int limit = 60}) {
    final uid = AuthService.instance.uid;
    if (uid == null) return Stream.value(const []);
    try {
      return _historyCol(uid).snapshots().asyncMap((snap) async {
        final entries = snap.docs.map((d) {
          final data = d.data() as Map<String, dynamic>? ?? {};
          final ts = data['watchedAt'];
          return (
            id: (data['videoId'] ?? d.id).toString(),
            at: ts is Timestamp ? ts.toDate() : DateTime(2000),
          );
        }).toList()
          ..sort((a, b) => b.at.compareTo(a.at));
        final out = <VibeVideo>[];
        for (final e in entries.take(limit)) {
          final v = await getVideo(e.id);
          if (v != null && !v.isRemoved) out.add(v);
        }
        return out;
      });
    } catch (e) {
      debugPrint('watchHistory failed: $e');
      return Stream.value(const []);
    }
  }

  /// Videos already counted as viewed in this app session — the
  /// view counter moves at most once per video per session.
  final Set<String> _viewedThisSession = {};

  /// Counts one view of [video] for the Creator dashboard: only
  /// for a non-owner viewer, only once per session per video.
  ///
  /// The count is no longer client-only: a marker doc
  /// vibeshort_video_views/{videoId}_{uid} is written FIRST, and
  /// rules refuse a second marker for the same pair — so a replayed
  /// or bot write cannot inflate the counter. Only after the marker
  /// lands does the +1 increment run (itself rules-limited to +1 on
  /// the views field only). If the marker is refused, the increment
  /// never happens. The session set stays as the cheap first filter.
  Future<void> recordView(VibeVideo video) async {
    final myUid = AuthService.instance.uid;
    if (myUid == null || video.uid == myUid) return;
    if (!_viewedThisSession.add(video.id)) return;
    try {
      await _dbSafe
          .collection('vibeshort_video_views')
          .doc('${video.id}_$myUid')
          .set({
        'uid': myUid,
        'videoId': video.id,
        'createdAt': FieldValue.serverTimestamp(),
      });
      await _videos
          .doc(video.id)
          .update({'views': FieldValue.increment(1)});
    } catch (e) {
      debugPrint('recordView failed: $e');
    }
  }

  /// Users I blocked (Settings → Blocked accounts), with their
  /// profiles resolved.
  Stream<List<VibeUser>> blockedUsers() {
    final uid = AuthService.instance.uid;
    if (uid == null) return Stream.value(const []);
    try {
      return _blocks
          .where('blocker_id', isEqualTo: uid)
          .snapshots()
          .asyncMap((snap) async {
        final out = <VibeUser>[];
        for (final d in snap.docs) {
          final data = d.data() as Map<String, dynamic>? ?? {};
          final blockedId = (data['blocked_id'] ?? '').toString();
          if (blockedId.isEmpty) continue;
          final profile = await getUserProfile(blockedId);
          if (profile != null) out.add(profile);
        }
        return out;
      });
    } catch (e) {
      debugPrint('blockedUsers failed: $e');
      return Stream.value(const []);
    }
  }

  /// Profiles of everyone [uid] follows (user-list screens).
  Stream<List<VibeUser>> followingUsers(String uid) {
    try {
      return _followingCol(uid).snapshots().asyncMap((snap) async {
        final out = <VibeUser>[];
        for (final d in snap.docs) {
          final profile = await getUserProfile(d.id);
          if (profile != null) out.add(profile);
        }
        return out;
      });
    } catch (e) {
      debugPrint('followingUsers failed: $e');
      return Stream.value(const []);
    }
  }

  /// Profiles of everyone who follows [uid]. The follower's uid
  /// is the parent user doc of each collection-group hit.
  Stream<List<VibeUser>> followersUsers(String uid) {
    try {
      final q = _dbSafe
          .collectionGroup('following')
          .where('targetUid', isEqualTo: uid);
      return q.snapshots().asyncMap((snap) async {
        final out = <VibeUser>[];
        final seen = <String>{};
        for (final d in snap.docs) {
          final followerUid = d.reference.parent.parent?.id ?? '';
          if (followerUid.isEmpty || !seen.add(followerUid)) continue;
          final profile = await getUserProfile(followerUid);
          if (profile != null) out.add(profile);
        }
        return out;
      });
    } catch (e) {
      debugPrint('followersUsers failed: $e');
      return Stream.value(const []);
    }
  }

  /// Deletes the signed-in user's Firestore data ahead of the
  /// Auth user deletion (Settings → Delete account). Matches
  /// what the live privacy policy §6 promises: profile, videos,
  /// comments, likes, follows and wallet records are removed
  /// from the app's database. NOTE: the video FILES stay in
  /// Cloudinary — the unsigned upload preset cannot delete
  /// files, so only the app-side records go (the policy says
  /// the same: after deletion the media is no longer linked to
  /// the account or shown anywhere in the app).
  ///
  /// Covered here, beyond the profile/videos/history/following
  /// the old version removed: wallet doc + coin ledger +
  /// withdrawal requests + referrals (both sides), my likes on
  /// OTHER users' videos (uid removed from their likedBy arrays
  /// and their likes counts decremented), followers (other
  /// users' following docs pointing at me), comments I posted
  /// on others' videos (with their commentCount decremented),
  /// friend requests in both directions, chats + their
  /// messages, profile visits in both directions, reports I
  /// filed, notifications addressed to me, and my block list.
  Future<void> deleteMyAccountData() async {
    final uid = AuthService.instance.uid;
    if (uid == null) throw Exception('Please log in first.');
    final db = _dbSafe;

    Future<void> deleteAll(QuerySnapshot snap) async {
      var batch = db.batch();
      var n = 0;
      for (final d in snap.docs) {
        batch.delete(d.reference);
        if (++n % 400 == 0) {
          await batch.commit();
          batch = db.batch();
        }
      }
      if (n % 400 != 0 || n == 0) await batch.commit();
    }

    // My videos + their comments.
    final myVideos = await _videos.where('uid', isEqualTo: uid).get();
    for (final v in myVideos.docs) {
      final comments =
          await _videos.doc(v.id).collection('comments').get();
      await deleteAll(comments);
    }
    await deleteAll(myVideos);

    // My likes on OTHER users' videos (my own videos are gone
    // above): pull my uid out of their likedBy arrays and drop
    // their likes counts by one each.
    final likedVideos =
        await _videos.where('likedBy', arrayContains: uid).get();
    for (final v in likedVideos.docs) {
      await _videos.doc(v.id).update({
        'likes': FieldValue.increment(-1),
        'likedBy': FieldValue.arrayRemove([uid]),
      });
    }

    // Comments I posted on others' videos (comments on my own
    // videos went with the video docs above). Each delete also
    // decrements that video's commentCount.
    final myComments = await db
        .collectionGroup('comments')
        .where('uid', isEqualTo: uid)
        .get();
    var commentBatch = db.batch();
    var commentN = 0;
    for (final c in myComments.docs) {
      commentBatch.delete(c.reference);
      final videoRef = c.reference.parent.parent;
      if (videoRef != null) {
        commentBatch.update(
            videoRef, {'commentCount': FieldValue.increment(-1)});
      }
      if (++commentN % 200 == 0) {
        await commentBatch.commit();
        commentBatch = db.batch();
      }
    }
    if (commentN % 200 != 0 || commentN == 0) {
      await commentBatch.commit();
    }

    // Wallet: wallet doc, coin ledger, withdrawal requests,
    // referrals where I am the referrer or the referred user.
    await _wallets.doc(uid).delete();
    await deleteAll(
        await _transactions.where('user_id', isEqualTo: uid).get());
    await deleteAll(await _withdrawalRequests
        .where('user_id', isEqualTo: uid)
        .get());
    await deleteAll(
        await _referrals.where('referrer_id', isEqualTo: uid).get());
    await deleteAll(await _referrals
        .where('referred_user_id', isEqualTo: uid)
        .get());

    // Followers: other users' following docs pointing at me.
    await deleteAll(await db
        .collectionGroup('following')
        .where('targetUid', isEqualTo: uid)
        .get());

    // Friend requests, both directions.
    await deleteAll(
        await _friendRequests.where('fromUid', isEqualTo: uid).get());
    await deleteAll(
        await _friendRequests.where('toUid', isEqualTo: uid).get());

    // Chats I am in, plus their messages.
    final myChats =
        await _chats.where('participants', arrayContains: uid).get();
    for (final c in myChats.docs) {
      await deleteAll(
          await _chats.doc(c.id).collection('messages').get());
    }
    await deleteAll(myChats);

    // Profile visits, both directions (I visited them / they
    // visited me).
    await deleteAll(
        await _profileVisits.where('visitorUid', isEqualTo: uid).get());
    await deleteAll(
        await _profileVisits.where('profileUid', isEqualTo: uid).get());

    // Reports I filed.
    await deleteAll(
        await _reports.where('reporter_id', isEqualTo: uid).get());

    // Notifications addressed to me.
    await deleteAll(
        await _notifications.where('recipientId', isEqualTo: uid).get());

    // My block list (blocks I created).
    await deleteAll(
        await _blocks.where('blocker_id', isEqualTo: uid).get());

    // Subcollections of my profile doc + the doc itself.
    await deleteAll(await _historyCol(uid).get());
    await deleteAll(await _followingCol(uid).get());
    await _users.doc(uid).delete();
  }

  // ---------------------------------------------------------------
  // Inbox / DMs (launch build)
  // Data: vibeshort_friend_requests/{id},
  //       vibeshort_chats/{sortedUidA_sortedUidB},
  //       vibeshort_chats/{chatId}/messages/{id}
  //
  // Rule (user's order, 10 Dec 2026): a direct message opens
  // ONLY after a friend request is accepted. Sending a message
  // without an accepted request is refused by [sendChatMessage].
  // Declined requests can never message. All list queries filter
  // on ONE field and sort client-side (no composite index exists
  // in this project — the same lesson as the Following feed).
  // ---------------------------------------------------------------

  CollectionReference get _friendRequests =>
      _dbSafe.collection('vibeshort_friend_requests');

  CollectionReference get _chats => _dbSafe.collection('vibeshort_chats');

  CollectionReference get _profileVisits =>
      _dbSafe.collection('vibeshort_profile_visits');

  /// Deterministic 1:1 chat id — the two uids sorted and joined,
  /// so the same pair can never have two chats.
  static String chatIdFor(String a, String b) {
    final pair = [a, b]..sort();
    return '${pair[0]}_${pair[1]}';
  }

  DateTime _docDate(Map<String, dynamic> d, String field) {
    final raw = d[field];
    return raw is Timestamp ? raw.toDate() : DateTime(2000);
  }

  /// The newest friend request between the signed-in user and
  /// [otherUid] in either direction, or null when there is none.
  /// Each query filters on ONE field only (this project has no
  /// composite indexes) — the other side is filtered
  /// client-side. Both queries only return docs the caller is a
  /// party to (fromUid == me or toUid == me), so they pass the
  /// firestore.rules read check on vibeshort_friend_requests.
  Future<QueryDocumentSnapshot?> _latestRequestBetween(
      String myUid, String otherUid) async {
    final sent = await _friendRequests
        .where('fromUid', isEqualTo: myUid)
        .get();
    final received = await _friendRequests
        .where('toUid', isEqualTo: myUid)
        .get();
    QueryDocumentSnapshot? latest;
    DateTime latestAt = DateTime(2000);
    bool isBetween(QueryDocumentSnapshot d) {
      final data = d.data() as Map<String, dynamic>? ?? {};
      final from = (data['fromUid'] ?? '') as String;
      final to = (data['toUid'] ?? '') as String;
      return (from == myUid && to == otherUid) ||
          (from == otherUid && to == myUid);
    }

    for (final d in [...sent.docs, ...received.docs]) {
      if (!isBetween(d)) continue;
      final at = _docDate(d.data() as Map<String, dynamic>? ?? {},
          'createdAt');
      if (latest == null || at.isAfter(latestAt)) {
        latest = d;
        latestAt = at;
      }
    }
    return latest;
  }

  /// Connection state with [otherUid], from the signed-in user's
  /// side: 'none' | 'pending_sent' | 'pending_received' |
  /// 'accepted' | 'declined'.
  Future<String> connectionStatus(String otherUid) async {
    final myUid = AuthService.instance.uid;
    if (myUid == null) throw Exception('Please log in first.');
    if (otherUid == myUid) return 'accepted';
    final latest = await _latestRequestBetween(myUid, otherUid);
    if (latest == null) return 'none';
    final data = latest.data() as Map<String, dynamic>? ?? {};
    final status = (data['status'] ?? 'pending') as String;
    if (status == 'accepted') return 'accepted';
    if (status == 'declined') return 'declined';
    final fromUid = (data['fromUid'] ?? '') as String;
    return fromUid == myUid ? 'pending_sent' : 'pending_received';
  }

  /// Sends a friend request to [toUid]. Returns the resulting
  /// connection state: 'pending' for a fresh request, 'accepted'
  /// when already connected, 'pending' when one is already
  /// waiting, 'declined' when they already declined mine. When I
  /// declined THEIR request before, the old request is replaced
  /// by a fresh one from me.
  Future<String> sendFriendRequest(String toUid) async {
    final myUid = AuthService.instance.uid;
    if (myUid == null) throw Exception('Please log in first.');
    if (toUid == myUid) throw Exception('You cannot message yourself.');
    final status = await connectionStatus(toUid);
    if (status == 'accepted') return 'accepted';
    if (status == 'pending_sent' || status == 'pending_received') {
      return 'pending';
    }
    if (status == 'declined') {
      final latest = await _latestRequestBetween(myUid, toUid);
      final decidedBy = latest == null
          ? ''
          : ((latest.data() as Map<String, dynamic>? ?? {})['decidedByUid'] ??
                  '')
              as String;
      if (decidedBy != myUid) return 'declined';
      if (latest != null) await _friendRequests.doc(latest.id).delete();
    }
    await _friendRequests.add({
      'fromUid': myUid,
      'toUid': toUid,
      'status': 'pending',
      'decidedByUid': '',
      'createdAt': FieldValue.serverTimestamp(),
    });
    return 'pending';
  }

  /// Friend requests waiting for ME to answer, newest first.
  /// Requests from users I blocked are hidden.
  Stream<List<VibeFriendRequest>> incomingFriendRequests() {
    final myUid = AuthService.instance.uid;
    if (myUid == null) return Stream.value(const []);
    _ensureBlockedCache();
    try {
      return _friendRequests
          .where('toUid', isEqualTo: myUid)
          .snapshots()
          .map((s) {
        final list = s.docs.map(VibeFriendRequest.fromDoc).toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        return list
            .where((r) =>
                r.status == 'pending' &&
                !_blockedIdsCache.contains(r.fromUid))
            .toList();
      });
    } catch (e) {
      debugPrint('incomingFriendRequests failed: $e');
      return Stream.value(const []);
    }
  }

  /// Answers a friend request addressed to me. Accepting also
  /// creates the chat doc so the conversation shows in the
  /// Inbox list right away. A second answer is a no-op.
  Future<void> respondToFriendRequest(String requestId, bool accept) async {
    final myUid = AuthService.instance.uid;
    if (myUid == null) throw Exception('Please log in first.');
    final ref = _friendRequests.doc(requestId);
    final doc = await ref.get();
    if (!doc.exists) throw Exception('Request not found.');
    final data = doc.data() as Map<String, dynamic>? ?? {};
    if ((data['toUid'] ?? '') != myUid) {
      throw Exception('This request is not for you.');
    }
    if ((data['status'] ?? '') != 'pending') return;
    final fromUid = (data['fromUid'] ?? '') as String;
    await ref.update({
      'status': accept ? 'accepted' : 'declined',
      'decidedByUid': myUid,
      'decidedAt': FieldValue.serverTimestamp(),
    });
    if (accept && fromUid.isNotEmpty) {
      await _ensureChatDoc(fromUid);
    }
  }

  /// Creates the chat doc for the pair when it does not exist
  /// yet (empty last message = "Say hello" state in the list).
  Future<void> _ensureChatDoc(String otherUid) async {
    final myUid = AuthService.instance.uid;
    if (myUid == null) return;
    final ref = _chats.doc(chatIdFor(myUid, otherUid));
    final doc = await ref.get();
    if (doc.exists) return;
    await ref.set({
      'participants': [myUid, otherUid],
      'lastMessage': '',
      'lastMessageType': 'text',
      'lastMessageSenderId': '',
      'lastMessageAt': FieldValue.serverTimestamp(),
      'unreadCounts': {myUid: 0, otherUid: 0},
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  /// My chats, most recent message first.
  Stream<List<VibeChat>> myChats() {
    final myUid = AuthService.instance.uid;
    if (myUid == null) return Stream.value(const []);
    try {
      return _chats
          .where('participants', arrayContains: myUid)
          .snapshots()
          .map((s) {
        final list = s.docs.map(VibeChat.fromDoc).toList()
          ..sort((a, b) => b.lastMessageAt.compareTo(a.lastMessageAt));
        return list;
      });
    } catch (e) {
      debugPrint('myChats failed: $e');
      return Stream.value(const []);
    }
  }

  /// Messages of one chat, oldest first.
  Stream<List<VibeMessage>> chatMessages(String chatId) {
    try {
      return _chats
          .doc(chatId)
          .collection('messages')
          .orderBy('createdAt')
          .snapshots()
          .map((s) => s.docs.map(VibeMessage.fromDoc).toList());
    } catch (e) {
      debugPrint('chatMessages failed: $e');
      return Stream.value(const []);
    }
  }

  /// Sends a message (text or photo) in [chatId]. Refused when
  /// the pair has no accepted friend request, or when I blocked
  /// the other user. Updates the chat doc's preview, timestamp
  /// and the other side's unread count.
  Future<void> sendChatMessage({
    required String chatId,
    required String otherUid,
    required String type,
    String text = '',
    String photoUrl = '',
  }) async {
    final myUid = AuthService.instance.uid;
    if (myUid == null) throw Exception('Please log in first.');
    // The caller-supplied chat id must be the deterministic id
    // for this pair — a forged or mistyped id must never write
    // into someone else's chat (audit, 10 Dec 2026).
    if (chatId != chatIdFor(myUid, otherUid)) {
      throw Exception('Invalid chat.');
    }
    if (type == 'text' && text.trim().isEmpty) {
      throw Exception('Write something first.');
    }
    if (type == 'text' && text.trim().length > 1000) {
      throw Exception('Message is too long (max 1000 characters).');
    }
    if (type == 'photo' && photoUrl.isEmpty) {
      throw Exception('Photo upload failed. Please try again.');
    }
    final status = await connectionStatus(otherUid);
    if (status != 'accepted') {
      throw Exception(
          'Send a friend request first — messaging opens after it is accepted.');
    }
    final blockedDoc = await _blocks.doc('${myUid}_$otherUid').get();
    if (blockedDoc.exists) {
      throw Exception('You blocked this user.');
    }
    // Block works both ways: when THEY blocked me, I cannot
    // message them either (audit, 10 Dec 2026).
    final reverseBlockedDoc =
        await _blocks.doc('${otherUid}_$myUid').get();
    if (reverseBlockedDoc.exists) {
      throw Exception('This user blocked you.');
    }
    final preview =
        type == 'photo' ? '📷 Photo' : text.trim();
    await _ensureChatDoc(otherUid);
    final msgRef = _chats.doc(chatId).collection('messages').doc();
    await msgRef.set({
      'senderId': myUid,
      'type': type,
      'text': type == 'text' ? text.trim() : '',
      'photoUrl': type == 'photo' ? photoUrl : '',
      'createdAt': FieldValue.serverTimestamp(),
    });
    try {
      await _chats.doc(chatId).update({
        'lastMessage':
            preview.length > 80 ? '${preview.substring(0, 80)}…' : preview,
        'lastMessageType': type,
        'lastMessageSenderId': myUid,
        'lastMessageAt': FieldValue.serverTimestamp(),
        'unreadCounts.$otherUid': FieldValue.increment(1),
      });
    } catch (e) {
      debugPrint('sendChatMessage chat update failed: $e');
    }
  }

  /// Clears my unread count on [chatId] (called when the chat
  /// is opened).
  Future<void> markChatRead(String chatId) async {
    final myUid = AuthService.instance.uid;
    if (myUid == null) return;
    try {
      await _chats.doc(chatId).update({'unreadCounts.$myUid': 0});
    } catch (e) {
      debugPrint('markChatRead failed: $e');
    }
  }

  /// Live total of my unread chat messages (Inbox badge).
  Stream<int> unreadChatCount() {
    return myChats().map((chats) {
      final myUid = AuthService.instance.uid;
      var total = 0;
      for (final c in chats) {
        total += c.unreadCountFor(myUid ?? '');
      }
      return total;
    });
  }

  // ---------------------------------------------------------------
  // Friend-post notifications (launch build)
  //
  // When I upload a video, every follower gets an in-app
  // notification ("X posted a new video") in
  // `vibeshort_notifications`, type 'new_video'. Best-effort:
  // a failure never breaks the upload. Push notifications (FCM)
  // are NOT wired yet — firebase_messaging is not integrated —
  // so these are in-app only until the FCM setup lands.
  // ---------------------------------------------------------------

  Future<void> _notifyFollowersOfNewVideo(
      String videoId, String thumb) async {
    final myUid = AuthService.instance.uid;
    if (myUid == null) return;
    try {
      final snap = await _dbSafe
          .collectionGroup('following')
          .where('targetUid', isEqualTo: myUid)
          .limit(100)
          .get();
      if (snap.docs.isEmpty) return;
      var name = AuthService.instance.displayName;
      var photo = AuthService.instance.photoUrl ?? '';
      final profile = await getUserProfile(myUid);
      if (profile != null) {
        if (profile.username.isNotEmpty) name = profile.username;
        if (profile.photoUrl.isNotEmpty) photo = profile.photoUrl;
      }
      final batch = _dbSafe.batch();
      for (final d in snap.docs) {
        final followerUid = d.reference.parent.parent?.id ?? '';
        if (followerUid.isEmpty || followerUid == myUid) continue;
        batch.set(_notifications.doc(), {
          'recipientId': followerUid,
          'actorId': myUid,
          'actorName': name,
          'actorPhoto': photo,
          'type': 'new_video',
          'videoId': videoId,
          'videoThumb': thumb.isEmpty ? null : thumb,
          'text': null,
          'read': false,
          'createdAt': FieldValue.serverTimestamp(),
        });
      }
      await batch.commit();
    } catch (e) {
      debugPrint('_notifyFollowersOfNewVideo failed: $e');
    }
  }

  // ---------------------------------------------------------------
  // Profile stats (launch build)
  //
  // - Total profile views = the sum of `views` over the owner's
  //   videos (read from the videos already loaded by the profile
  //   screens — no new counter collection).
  // - Who liked a video = the video's `likedBy` uid list,
  //   resolved to profiles.
  // - Profile visitors = `vibeshort_profile_visits`, one doc per
  //   visitor + profile + day (idempotent), written when someone
  //   opens a profile that is not their own. There is deliberately
  //   NO who-viewed list per video (TikTok does not show it).
  // ---------------------------------------------------------------

  /// Records that I viewed [profileUid]'s profile — once per
  /// day per visitor (deterministic doc id). Never throws, never
  /// records my own profile.
  Future<void> recordProfileVisit(String profileUid) async {
    final myUid = AuthService.instance.uid;
    if (myUid == null || myUid == profileUid) return;
    try {
      await _profileVisits.doc('${myUid}_${profileUid}_${_dayKey()}').set(
        {
          'visitorUid': myUid,
          'profileUid': profileUid,
          'visitedAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );
    } catch (e) {
      debugPrint('recordProfileVisit failed: $e');
    }
  }

  /// Who visited [uid]'s profile, most recent visit first
  /// (one row per visitor).
  Stream<List<VibeUser>> profileVisitors(String uid) {
    try {
      return _profileVisits
          .where('profileUid', isEqualTo: uid)
          .snapshots()
          .asyncMap((snap) async {
        final rows = snap.docs.map((d) {
          final data = d.data() as Map<String, dynamic>? ?? {};
          return (
            uid: (data['visitorUid'] ?? '').toString(),
            at: _docDate(data, 'visitedAt'),
          );
        }).where((r) => r.uid.isNotEmpty).toList()
          ..sort((a, b) => b.at.compareTo(a.at));
        final out = <VibeUser>[];
        final seen = <String>{};
        for (final r in rows) {
          if (!seen.add(r.uid)) continue;
          final p = await getUserProfile(r.uid);
          if (p != null) out.add(p);
          if (out.length >= 100) break;
        }
        return out;
      });
    } catch (e) {
      debugPrint('profileVisitors failed: $e');
      return Stream.value(const []);
    }
  }

  /// Live count of profile visitors (badge on the profile).
  Stream<int> profileVisitorsCount(String uid) {
    return profileVisitors(uid).map((list) => list.length);
  }

  /// Who liked one video (live from the video's `likedBy` list).
  Stream<List<VibeUser>> likersOfVideo(String videoId) {
    try {
      return _videos.doc(videoId).snapshots().asyncMap((doc) async {
        final data = doc.data() as Map<String, dynamic>? ?? {};
        final ids = ((data['likedBy'] ?? []) as List)
            .map((e) => e.toString())
            .toList();
        final out = <VibeUser>[];
        for (final id in ids.take(100)) {
          final p = await getUserProfile(id);
          if (p != null) out.add(p);
        }
        return out;
      });
    } catch (e) {
      debugPrint('likersOfVideo failed: $e');
      return Stream.value(const []);
    }
  }
}
