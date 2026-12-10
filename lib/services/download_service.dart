import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';

/// Saves a feed video to the device gallery (fix round, items 2
/// and 3). Downloads the file to a temp path first, then hands it
/// to the system gallery via `gal`. When the gallery refuses
/// (permission denied on old Android), the file is kept in the
/// app's external folder and the returned message says where.
class DownloadService {
  DownloadService._();

  /// Downloads [videoUrl] and saves it to the gallery. Returns a
  /// user-facing result message ('Saved to your gallery' on
  /// success). Throws nothing — failures come back as messages.
  ///
  /// Launch build: the downloaded file carries the VibeShort
  /// watermark — the Cloudinary URL is rewritten with a lightly
  /// transparent "VibeShort" text overlay in the bottom-right
  /// corner, so the watermark is burned into the saved file
  /// itself. Feed playback is untouched: only downloads use
  /// this URL.
  static Future<String> downloadVideo(
    String videoUrl, {
    void Function(double progress)? onProgress,
  }) async {
    if (videoUrl.isEmpty) return 'This video cannot be downloaded.';
    try {
      final tmp = await getTemporaryDirectory();
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final file = File('${tmp.path}/vibeshort_$stamp.mp4');
      await Dio().download(
        _watermarkedUrl(videoUrl),
        file.path,
        options: Options(
          receiveTimeout: const Duration(minutes: 3),
          sendTimeout: const Duration(seconds: 30),
        ),
        onReceiveProgress: (received, total) {
          if (onProgress != null && total > 0) {
            onProgress(received / total);
          }
        },
      );
      if (!await file.exists() || await file.length() == 0) {
        return 'Download failed. Please try again.';
      }
      try {
        if (!await Gal.hasAccess(toAlbum: false)) {
          await Gal.requestAccess(toAlbum: false);
        }
        await Gal.putVideo(file.path);
        return 'Saved to your gallery';
      } on GalException catch (e) {
        debugPrint('Gal save failed: ${e.type}');
        // Fallback: keep the file where the user can still find it.
        final ext = await getExternalStorageDirectory();
        if (ext != null) {
          final kept = await file.copy('${ext.path}/vibeshort_$stamp.mp4');
          return 'Saved to ${kept.path}';
        }
        return 'Could not save to the gallery.';
      }
    } catch (e) {
      debugPrint('downloadVideo failed: $e');
      return 'Download failed. Check your connection and try again.';
    }
  }

  /// Adds the "VibeShort" watermark overlay to a Cloudinary
  /// video URL (bottom-right, small, lightly transparent). A
  /// non-Cloudinary URL is returned unchanged. The
  /// transformation runs once per video on Cloudinary's side
  /// and is cached for later downloads.
  static String _watermarkedUrl(String url) {
    const marker = '/upload/';
    final i = url.indexOf(marker);
    if (i < 0) return url;
    // Text overlay: "VibeShort", white, 70% opacity, 24px,
    // bottom-right with 20px margins. Layer syntax:
    // l_text:<font>_<size>:<text>,o_<opacity>,g_south_east,x_20,y_20
    const overlay =
        'l_text:arial_24:VibeShort,o_70,g_south_east,x_20,y_20/';
    return url.substring(0, i + marker.length) +
        overlay +
        url.substring(i + marker.length);
  }
}
