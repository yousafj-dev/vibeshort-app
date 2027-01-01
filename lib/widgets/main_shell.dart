import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:vibeshort/core/theme/app_theme.dart';
import 'package:vibeshort/models/vibe_moderation.dart';
import 'package:vibeshort/models/vibe_user.dart';
import 'package:vibeshort/services/auth_service.dart';
import 'package:vibeshort/services/firestore_service.dart';
import 'package:vibeshort/screens/auth/auth_screen.dart';
import 'package:vibeshort/screens/discover/discover_screen.dart';
import 'package:vibeshort/screens/home/home_screen.dart';
import 'package:vibeshort/screens/inbox/inbox_screen.dart';
import 'package:vibeshort/screens/profile/profile_screen.dart';
import 'package:vibeshort/screens/upload/upload_screen.dart';

/// Bottom-nav shell (TikTok style, 5 tabs):
/// Home | Discover | Create (+) | Inbox | Profile.
/// The Inbox icon carries a live unread-notification badge.
///
/// Phase 4 wraps the shell in two safety gates (blueprint
/// Sections 5 + 9): a suspended account gets a full-screen
/// suspended state instead of the app, and an admin-enabled
/// maintenance notice shows as a banner to normal users.
class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _index = 0;

  /// UX fix (final APK round): when the first Back was pressed
  /// on the feed. A second Back within ~2 s exits the app;
  /// after that window the next Back is a fresh first press.
  DateTime? _lastBackPress;

  /// Back handling for the shell root ONLY (pushed screens keep
  /// their normal Back-to-pop behaviour, because this PopScope
  /// sits on the shell route underneath them):
  /// - on any non-Home tab, Back returns to the Home feed
  ///   instead of leaving the app;
  /// - on the feed, the first Back only shows the
  ///   'dobara dabao' hint, and a second Back within ~2 s
  ///   exits.
  void _onBackPressed() {
    if (_index != 0) {
      _lastBackPress = null;
      _homeKey.currentState?.setHostVisible(true);
      setState(() => _index = 0);
      return;
    }
    final now = DateTime.now();
    final last = _lastBackPress;
    if (last != null &&
        now.difference(last) <= const Duration(seconds: 2)) {
      SystemNavigator.pop();
      return;
    }
    _lastBackPress = now;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        const SnackBar(
          content: Text('Exit karne ke liye Back dobara dabao'),
          duration: Duration(seconds: 2),
        ),
      );
  }

  @override
  void initState() {
    super.initState();
    // Signup self-heal: if this account's profile doc could not
    // be written during signup (a post-create Firestore
    // failure), create it now from the identity stashed at
    // signup. Fire-and-forget — the shell renders fine without
    // the doc meanwhile (every reader has an Auth fallback).
    FirestoreService.instance.ensureProfileFromPending();
  }

  /// Lets the bottom nav re-tap on Home reach the feed
  /// (fix round, item 7: TikTok-style tap-Home-to-refresh).
  final _homeKey = GlobalKey<HomeScreenState>();

  @override
  Widget build(BuildContext context) {
    final uid = AuthService.instance.uid;
    if (uid == null) return _shell();
    return StreamBuilder<VibeUser?>(
      stream: FirestoreService.instance.userProfile(uid),
      builder: (context, snap) {
        final profile = snap.data;
        if (profile != null && profile.isSuspended) {
          return _suspendedScreen(profile);
        }
        return _shell(isAdmin: profile?.isAdmin ?? false);
      },
    );
  }

  Widget _shell({bool isAdmin = false}) {
    return PopScope(
      // The shell route itself never pops on Back; _onBackPressed
      // decides (tab -> Home, feed -> hint, double Back -> exit).
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBackPressed();
      },
      child: Scaffold(
      backgroundColor: AppTheme.bg,
      body: Column(
        children: [
          if (!isAdmin) _maintenanceBanner(),
          Expanded(
            child: IndexedStack(
              index: _index,
              children: [
                HomeScreen(key: _homeKey),
                const DiscoverScreen(),
                UploadScreen(onPosted: () {
                  // Jumping back to Home after a post must also
                  // lift the feed's playback suspension.
                  _homeKey.currentState?.setHostVisible(true);
                  setState(() => _index = 0);
                }),
                InboxScreen(active: _index == 3),
                const ProfileScreen(),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _index,
        onTap: (i) {
          // Item 7: re-tapping Home while already on Home
          // refreshes the For You feed (scroll to first video +
          // reload) instead of doing nothing.
          if (i == 0 && _index == 0) {
            _homeKey.currentState?.refreshFeed();
            return;
          }
          // Playback gate: leaving Home suspends the feed video
          // (position preserved); returning resumes it if it was
          // playing when we left.
          _homeKey.currentState?.setHostVisible(i == 0);
          setState(() => _index = i);
        },
        items: [
          const BottomNavigationBarItem(
            icon: Icon(Icons.home_outlined),
            activeIcon: Icon(Icons.home),
            label: 'Home',
          ),
          const BottomNavigationBarItem(
            icon: Icon(Icons.explore_outlined),
            activeIcon: Icon(Icons.explore),
            label: 'Discover',
          ),
          BottomNavigationBarItem(
            icon: Container(
              width: 46,
              height: 32,
              decoration: BoxDecoration(
                // Solid BLACK create button in both themes
                // (build 16, user-approved). A faint hairline
                // border keeps the pill defined against the
                // near-black dark nav bar. The button's size and
                // shape are unchanged in test-apk-18 — only the
                // white "+" glyph grows a bit and gets bolder
                // (drawn from two thick rounded bars instead of
                // the thin icon-font glyph, user's request).
                color: Colors.black,
                border: Border.all(color: AppTheme.hairline),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Center(child: _BoldPlusGlyph()),
            ),
            label: 'Create',
          ),
          BottomNavigationBarItem(
            icon: _inboxIcon(active: false),
            activeIcon: _inboxIcon(active: true),
            label: 'Inbox',
          ),
          const BottomNavigationBarItem(
            icon: Icon(Icons.person_outline),
            activeIcon: Icon(Icons.person),
            label: 'Profile',
          ),
        ],
      ),
      ),
    );
  }

  /// The admin-controlled maintenance notice (Phase 4): visible
  /// to normal users only, never to the admin who set it.
  Widget _maintenanceBanner() {
    return StreamBuilder<VibeSettings>(
      stream: FirestoreService.instance.appSettings(),
      builder: (context, snap) {
        final s = snap.data;
        if (s == null ||
            !s.maintenanceOn ||
            s.maintenanceNotice.trim().isEmpty) {
          return const SizedBox.shrink();
        }
        return Container(
          width: double.infinity,
          color: const Color(0xFFFFB340),
          padding: EdgeInsets.only(
            top: MediaQuery.of(context).padding.top + 8,
            left: 14,
            right: 14,
            bottom: 9,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.campaign_outlined,
                  size: 18, color: Colors.black87),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  s.maintenanceNotice.trim(),
                  style: const TextStyle(
                      color: Colors.black87,
                      fontSize: 13,
                      fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// Full-screen state for a suspended account (blueprint Section
  /// 9): the reason recorded by the admin is shown, and the only
  /// action is Log out.
  Widget _suspendedScreen(VibeUser profile) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.block, size: 64, color: Color(0xFFFF5C7A)),
              const SizedBox(height: 18),
              Text(
                'Account suspended',
                style: TextStyle(
                    color: AppTheme.text,
                    fontSize: 22,
                    fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 10),
              Text(
                profile.suspensionReason.isNotEmpty
                    ? 'Reason: ${profile.suspensionReason}'
                    : 'Your account has been suspended by the VibeShort team for breaking the community rules.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppTheme.muted, height: 1.45),
              ),
              const SizedBox(height: 6),
              Text(
                'While suspended you cannot watch, post or interact. If you think this is a mistake, contact the VibeShort team.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppTheme.muted, height: 1.45),
              ),
              const SizedBox(height: 26),
              OutlinedButton.icon(
                onPressed: () async {
                  await AuthService.instance.signOut();
                  if (!mounted) return;
                  Navigator.of(context).pushAndRemoveUntil(
                    MaterialPageRoute(builder: (_) => const AuthScreen()),
                    (_) => false,
                  );
                },
                icon: const Icon(Icons.logout, size: 18),
                label: const Text('Log out'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFFF5C7A),
                  minimumSize: const Size(180, 48),
                  side: BorderSide(color: AppTheme.hairline),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Inbox icon with a live unread-count badge (hidden at zero).
  /// Launch build: the badge counts unread notifications AND
  /// unread chat messages together.
  Widget _inboxIcon({required bool active}) {
    return StreamBuilder<int>(
      stream: FirestoreService.instance.unreadNotificationCount(),
      builder: (context, nsnap) {
        return StreamBuilder<int>(
          stream: FirestoreService.instance.unreadChatCount(),
          builder: (context, csnap) {
            final count = (nsnap.data ?? 0) + (csnap.data ?? 0);
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Icon(active ? Icons.inbox : Icons.inbox_outlined),
            if (count > 0)
              Positioned(
                right: -9,
                top: -5,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  constraints:
                      const BoxConstraints(minWidth: 17, minHeight: 17),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFF3B5C),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Text(
                    count > 99 ? '99+' : '$count',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
          ],
        );
          },
        );
      },
    );
  }
}

/// The create button's "+" glyph (test-apk-18): two thick,
/// rounded white bars — visibly bigger and bolder than the
/// Icons.add font glyph it replaced, so the plus reads bold at
/// a glance. Sized to sit inside the unchanged 46×32 black pill.
class _BoldPlusGlyph extends StatelessWidget {
  const _BoldPlusGlyph();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 23,
      height: 23,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: 23,
            height: 6.5,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(3.25),
            ),
          ),
          Container(
            width: 6.5,
            height: 23,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(3.25),
            ),
          ),
        ],
      ),
    );
  }
}
