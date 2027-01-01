import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vibeshort/core/theme/app_theme.dart';

/// Local device preferences (settings pack). Kept in
/// SharedPreferences — they describe THIS device's playback, not
/// the account, so they apply instantly and work offline.
class PrefsService {
  PrefsService._();

  static const String _dataSaverKey = 'vibeshort_data_saver';
  static const String _lightThemeKey = 'vibeshort_light_theme';
  static const String _accentKey = 'vibeshort_accent_color';
  static const String _lastFeedFirstKey = 'vibeshort_last_feed_first_id';
  static const String _pendingNameKey = 'vibeshort_pending_profile_name';
  static const String _pendingUsernameKey =
      'vibeshort_pending_profile_username';
  static const String _pendingEmailKey = 'vibeshort_pending_profile_email';

  /// Data Saver: when true the feed plays the lighter 360p
  /// Cloudinary variant instead of the default 540p one
  /// (performance fixes, 25 Dec 2026). Read
  /// synchronously by the video card, so it is loaded once at
  /// startup (see main.dart) and mirrored here on every change.
  static bool dataSaver = false;

  /// Light theme (Settings → Appearance, build 16): false =
  /// dark (the default look). Loaded before the first frame so
  /// the app never flashes the wrong theme; [themeNotifier]
  /// fires on every change so the root widget can swap the
  /// MaterialApp theme and rebuild the tree.
  static bool lightTheme = false;
  static final ValueNotifier<bool> themeNotifier =
      ValueNotifier<bool>(false);

  /// Accent colour (Settings → Appearance → Accent color): a
  /// DEVICE preference like the theme. The ARGB value is mirrored
  /// here and in [AppTheme.accent]; [accentNotifier] fires on
  /// every change so the root widget rebuilds with the new colour.
  static final ValueNotifier<int> accentNotifier =
      ValueNotifier<int>(0xFF00C2FF);

  /// Id of the video the For You feed opened on in the most
  /// recent session (test-apk-17 feed freshness). The home feed
  /// reads it synchronously when a session's shuffled order is
  /// established and never starts a new session on this video
  /// when the pool offers an alternative. Null on first run.
  static String? lastFeedFirstId;

  static Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      dataSaver = p.getBool(_dataSaverKey) ?? false;
      lightTheme = p.getBool(_lightThemeKey) ?? false;
      AppTheme.lightMode = lightTheme;
      themeNotifier.value = lightTheme;
      final accentValue = p.getInt(_accentKey);
      if (accentValue != null) {
        AppTheme.accent = Color(accentValue);
        accentNotifier.value = accentValue;
      }
      lastFeedFirstId = p.getString(_lastFeedFirstKey);
    } catch (e) {
      debugPrint('PrefsService.load failed: $e');
    }
  }

  static Future<void> setLastFeedFirstId(String id) async {
    lastFeedFirstId = id;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_lastFeedFirstKey, id);
    } catch (e) {
      debugPrint('PrefsService.setLastFeedFirstId failed: $e');
    }
  }

  static Future<void> setDataSaver(bool value) async {
    dataSaver = value;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_dataSaverKey, value);
    } catch (e) {
      debugPrint('PrefsService.setDataSaver failed: $e');
    }
  }

  static Future<void> setAccent(Color color) async {
    AppTheme.accent = color;
    accentNotifier.value = color.value;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setInt(_accentKey, color.value);
    } catch (e) {
      debugPrint('PrefsService.setAccent failed: $e');
    }
  }

  static Future<void> setLightTheme(bool value) async {
    lightTheme = value;
    AppTheme.lightMode = value;
    themeNotifier.value = value;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_lightThemeKey, value);
    } catch (e) {
      debugPrint('PrefsService.setLightTheme failed: $e');
    }
  }

  /// Signup self-heal stash: the identity chosen at signup,
  /// saved ONLY when the profile-doc write failed after the
  /// Auth account was already created, so a later launch can
  /// create the doc (FirestoreService.ensureProfileFromPending).
  /// Cleared as soon as the doc exists. Never throws — a stash
  /// failure must not break the signup that just succeeded.
  static Future<void> savePendingProfile({
    required String displayName,
    required String username,
    required String email,
  }) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_pendingNameKey, displayName);
      await p.setString(_pendingUsernameKey, username);
      await p.setString(_pendingEmailKey, email);
    } catch (e) {
      debugPrint('PrefsService.savePendingProfile failed: $e');
    }
  }

  /// The stashed signup identity, or null when there is none.
  /// The username is the load-bearing field — without it there
  /// is nothing worth healing.
  static Future<Map<String, String>?> pendingProfile() async {
    try {
      final p = await SharedPreferences.getInstance();
      final username = p.getString(_pendingUsernameKey) ?? '';
      if (username.isEmpty) return null;
      return {
        'displayName': p.getString(_pendingNameKey) ?? '',
        'username': username,
        'email': p.getString(_pendingEmailKey) ?? '',
      };
    } catch (e) {
      debugPrint('PrefsService.pendingProfile failed: $e');
      return null;
    }
  }

  static Future<void> clearPendingProfile() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.remove(_pendingNameKey);
      await p.remove(_pendingUsernameKey);
      await p.remove(_pendingEmailKey);
    } catch (e) {
      debugPrint('PrefsService.clearPendingProfile failed: $e');
    }
  }
}
