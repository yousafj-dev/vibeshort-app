import 'dart:io';

import 'package:dio/dio.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:vibeshort/models/vibe_video.dart';

/// One built-in sound for the Create flow (fix round, item 6).
///
/// ONLY royalty-free tracks are listed: every entry is a CC0 /
/// public-domain track (Kevin MacLeod, FreePD.com and friends —
/// the same library the project's other apps draw from).
/// Nov 30 2026 expansion (+29): more FreePD.com CC0 tracks, taken
/// from the CC0 mirror at archive.org/details/abook-music-freepd-cc0
/// (item license CC0 1.0; per-track credits in that item's
/// ATTRIBUTION.txt), each trimmed to a 60-second clip; plus the
/// Qaumi Tarana performed by the U.S. Navy Band (public domain,
/// via Wikimedia Commons). The audio
/// files are hosted on the project's Cloudinary next to the
/// uploaded videos — nothing is bundled into the APK, so the app
/// stays slim; a track is downloaded once, on first selection, and
/// cached on the device from then on.
class VibeSound {
  final String id;
  final String name;
  final String artist;
  final String url;
  final int durationSec;

  const VibeSound({
    required this.id,
    required this.name,
    required this.artist,
    required this.url,
    required this.durationSec,
  });

  String get durationLabel {
    final m = durationSec ~/ 60;
    final s = (durationSec % 60).toString().padLeft(2, '0');
    return m > 0 ? '$m:$s' : '0:$s';
  }
}

class BuiltInSounds {
  BuiltInSounds._();

  static const List<VibeSound> all = [
    VibeSound(
      id: 'sound_silly_intro',
      name: 'Silly Intro',
      artist: 'Alexander Nakarada',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1792772196/vibeshort_sounds/paxlipioawepffjtprab.m4a',
      durationSec: 25,
    ),
    VibeSound(
      id: 'sound_tuba_plum_fairy',
      name: 'Dance of the Tuba Plum Fairy',
      artist: 'Kevin MacLeod',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1792772197/vibeshort_sounds/wrimfam9ofbauaw0ygqy.m4a',
      durationSec: 29,
    ),
    VibeSound(
      id: 'sound_comic_mischief',
      name: 'Comic Game Loop – Mischief',
      artist: 'Kevin MacLeod',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1792772199/vibeshort_sounds/rcjcoeqt5mi4uzhwtyhq.m4a',
      durationSec: 43,
    ),
    VibeSound(
      id: 'sound_baltic_levity',
      name: 'Baltic Levity',
      artist: 'Kevin MacLeod',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1792772201/vibeshort_sounds/tgyc62wrw5vhjyiyfrpl.m4a',
      durationSec: 48,
    ),
    VibeSound(
      id: 'sound_barroom_ballet',
      name: 'Barroom Ballet',
      artist: 'Kevin MacLeod',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1792772203/vibeshort_sounds/cgrz3erjpfv2k4g3hibm.m4a',
      durationSec: 56,
    ),
    VibeSound(
      id: 'sound_backbeat',
      name: 'Backbeat',
      artist: 'Kevin MacLeod',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1792772207/vibeshort_sounds/wkh6o7zsngcvbaxplwrq.m4a',
      durationSec: 46,
    ),
    VibeSound(
      id: 'sound_bit_bit_loop',
      name: 'Bit Bit Loop',
      artist: 'Kevin MacLeod',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1792772208/vibeshort_sounds/psgvny08eovvt9tlrd1o.m4a',
      durationSec: 77,
    ),
    VibeSound(
      id: 'sound_happy_ukulele',
      name: 'Happy Whistling Ukulele',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1792772205/vibeshort_sounds/rudtkf17g60qbb13mrxi.m4a',
      durationSec: 123,
    ),
    VibeSound(
      id: 'sound_barnville',
      name: 'Barnville',
      artist: 'Rafael Krux',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1792772216/vibeshort_sounds/l5axbmeyrohnqtx06eq2.m4a',
      durationSec: 102,
    ),
    VibeSound(
      id: 'sound_and_just_like_that',
      name: 'And Just Like That',
      artist: 'Bryan Teoh',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1792772212/vibeshort_sounds/p5kvwozdudk2ttiiutvn.m4a',
      durationSec: 114,
    ),
    VibeSound(
      id: 'sound_advertime',
      name: 'Advertime',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1792772210/vibeshort_sounds/meryskanbgsaj7l24yfn.m4a',
      durationSec: 134,
    ),
    VibeSound(
      id: 'sound_bebop_for_joey',
      name: 'BeBop for Joey',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1792772214/vibeshort_sounds/ixar3hni2hecvzykvfnr.m4a',
      durationSec: 139,
    ),
    // --- Beats & upbeat (library expansion, Nov 30 2026) ---
    VibeSound(
      id: 'sound_meditating_beat',
      name: 'Meditating Beat',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1796020846/vibeshort_sounds/ojh2lnfcy78imdtvilin.m4a',
      durationSec: 60,
    ),
    VibeSound(
      id: 'sound_be_chillin',
      name: 'Be Chillin',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1796020855/vibeshort_sounds/gabwb4f7lavawll8tokx.m4a',
      durationSec: 60,
    ),
    VibeSound(
      id: 'sound_be_jammin',
      name: 'Be Jammin',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1796020856/vibeshort_sounds/nzwx4gqrfl7beh8rf2z0.m4a',
      durationSec: 60,
    ),
    VibeSound(
      id: 'sound_stereotype_news',
      name: 'Stereotype News',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1796020858/vibeshort_sounds/dmcqdfecdsbvptiw119v.m4a',
      durationSec: 60,
    ),
    VibeSound(
      id: 'sound_energizing',
      name: 'Energizing',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1796020859/vibeshort_sounds/nrcyyxi0tjebstc76ao5.m4a',
      durationSec: 60,
    ),
    VibeSound(
      id: 'sound_drop_point',
      name: 'Drop Point',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1796020861/vibeshort_sounds/qm4easx14ss3xn1cbr1b.m4a',
      durationSec: 60,
    ),
    // --- Funny / comedy (library expansion, Nov 30 2026) ---
    VibeSound(
      id: 'sound_night_in_the_castle',
      name: 'Night in the Castle',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1796020864/vibeshort_sounds/v0ztifzcy4kqlzqidd5c.m4a',
      durationSec: 60,
    ),
    VibeSound(
      id: 'sound_attic_secrets',
      name: 'Attic Secrets',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1796020865/vibeshort_sounds/acb9lgebvjxm6dqkulsr.m4a',
      durationSec: 60,
    ),
    VibeSound(
      id: 'sound_joeys_song',
      name: 'Joey\'s Song',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1796020866/vibeshort_sounds/d3vjgyz7gmbvumqjtm7k.m4a',
      durationSec: 60,
    ),
    VibeSound(
      id: 'sound_monsters_in_hotel',
      name: 'Monsters in Hotel',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1796020868/vibeshort_sounds/xoa8klyckql3md9a7qcn.m4a',
      durationSec: 60,
    ),
    VibeSound(
      id: 'sound_holiday_weasel',
      name: 'Holiday Weasel',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1796020870/vibeshort_sounds/ym5j7olqtgonawmpjgb0.m4a',
      durationSec: 60,
    ),
    // --- Motivational / epic (library expansion, Nov 30 2026) ---
    VibeSound(
      id: 'sound_big_eyes',
      name: 'Big Eyes',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1796020871/vibeshort_sounds/agwenka6ky0sgbardcfy.m4a',
      durationSec: 60,
    ),
    VibeSound(
      id: 'sound_night_vigil',
      name: 'Night Vigil',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1796020873/vibeshort_sounds/nygrf4thdfunjrl8dzni.m4a',
      durationSec: 60,
    ),
    VibeSound(
      id: 'sound_emotional_blockbuster',
      name: 'Emotional Blockbuster 2',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1796020874/vibeshort_sounds/nflugdnlvaf0srgzhyp5.m4a',
      durationSec: 60,
    ),
    VibeSound(
      id: 'sound_black_knight',
      name: 'Black Knight',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1796020876/vibeshort_sounds/yftm9wegcdl3hn50h7tz.m4a',
      durationSec: 60,
    ),
    VibeSound(
      id: 'sound_inspiration',
      name: 'Inspiration',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1796020877/vibeshort_sounds/nameiwc13vwh454so24m.m4a',
      durationSec: 60,
    ),
    VibeSound(
      id: 'sound_inventing_flight',
      name: 'Inventing Flight',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1796020879/vibeshort_sounds/ueb2rm6ourn4zxxniftf.m4a',
      durationSec: 60,
    ),
    // --- Desert / ambient (Islamic-safe instrumental) (library expansion, Nov 30 2026) ---
    VibeSound(
      id: 'sound_nomadic_sunset',
      name: 'Nomadic Sunset',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1796020880/vibeshort_sounds/udpep5r6q4wh7pf6xuwm.m4a',
      durationSec: 60,
    ),
    VibeSound(
      id: 'sound_desert_conflict',
      name: 'Desert Conflict',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1796020882/vibeshort_sounds/q6tpbfbuzpryb0pkd5cr.m4a',
      durationSec: 60,
    ),
    VibeSound(
      id: 'sound_desert_fox',
      name: 'Desert Fox',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1796020884/vibeshort_sounds/snylpwrbwochucywvd3l.m4a',
      durationSec: 60,
    ),
    VibeSound(
      id: 'sound_waltz_for_naseem',
      name: 'A Waltz For Naseem',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1796020885/vibeshort_sounds/ebqx4x6h9u0justeu5fy.m4a',
      durationSec: 60,
    ),
    VibeSound(
      id: 'sound_midnight_green_house',
      name: 'Midnight in the Green House',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1796020887/vibeshort_sounds/wem40evtjbfgzl8q5gzo.m4a',
      durationSec: 60,
    ),
    // --- Chill / poetry (library expansion, Nov 30 2026) ---
    VibeSound(
      id: 'sound_parhelion',
      name: 'Parhelion',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1796020888/vibeshort_sounds/sm0svbbwjubienby8ik4.m4a',
      durationSec: 60,
    ),
    VibeSound(
      id: 'sound_romantic_inspiration',
      name: 'Romantic Inspiration',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1796020889/vibeshort_sounds/wagdrbtfoadzxcj5wupy.m4a',
      durationSec: 60,
    ),
    VibeSound(
      id: 'sound_pina_colada',
      name: 'Pina Colada',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1796020891/vibeshort_sounds/wrrciazddcq3wjhhnogr.m4a',
      durationSec: 60,
    ),
    VibeSound(
      id: 'sound_river_meditation',
      name: 'River Meditation',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1796020892/vibeshort_sounds/x6r65fvvkji4v1oabvy9.m4a',
      durationSec: 60,
    ),
    VibeSound(
      id: 'sound_elf_meditation',
      name: 'Elf Meditation',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1796020894/vibeshort_sounds/lnjrgyrcykkx4xyzvvpk.m4a',
      durationSec: 60,
    ),
    VibeSound(
      id: 'sound_connecting_rainbows',
      name: 'Connecting Rainbows',
      artist: 'FreePD.com',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1796020895/vibeshort_sounds/up6ypipbh4rdur3u77cy.m4a',
      durationSec: 60,
    ),
    // --- Patriotic (library expansion, Nov 30 2026) ---
    VibeSound(
      id: 'sound_qaumi_tarana',
      name: 'Qaumi Tarana (National Anthem)',
      artist: 'U.S. Navy Band',
      url:
          'https://res.cloudinary.com/q76vpymr/video/upload/v1796020897/vibeshort_sounds/rpgrhxd3emwxbssj9avf.m4a',
      durationSec: 60,
    ),
  ];

  static VibeSound? byId(String id) {
    for (final s in all) {
      if (s.id == id) return s;
    }
    return null;
  }
}

/// A sound chosen OUTSIDE the Create flow (sound page round):
/// "Use this sound" on a sound page hands one of these to the
/// camera so the track is already attached when recording
/// starts. [filePath] is a local audio file — played during
/// recording and mixed in at post time, exactly like a sound
/// picked inside the Create flow.
///
/// For a library sound, [soundId] is set and the source fields
/// stay null. For an ORIGINAL sound, [soundId] is null and
/// [sourceVideoId] / [ownerId] carry the attribution that gets
/// stored on the posted video; [displayName] is then
/// 'original sound — @<owner>'.
class PreselectedSound {
  final String displayName;
  final String? soundId;
  final String filePath;
  final String? sourceVideoId;
  final String? ownerId;

  const PreselectedSound({
    required this.displayName,
    required this.filePath,
    this.soundId,
    this.sourceVideoId,
    this.ownerId,
  });
}

/// Downloads a built-in sound to the app's documents folder on
/// first use and returns the cached file afterwards. The cache is
/// what gets played during camera recording and what FFmpeg mixes
/// into the posted video.
class SoundCache {
  SoundCache._();

  static Future<File> fileFor(VibeSound sound) async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/sounds');
    if (!await dir.exists()) await dir.create(recursive: true);
    final file = File('${dir.path}/${sound.id}.m4a');
    if (await file.exists() && await file.length() > 10000) return file;
    debugPrint('Downloading sound ${sound.id} …');
    await Dio().download(
      sound.url,
      file.path,
      options: Options(
        receiveTimeout: const Duration(seconds: 120),
        sendTimeout: const Duration(seconds: 30),
      ),
    );
    if (!await file.exists() || await file.length() <= 10000) {
      throw Exception('Could not download the sound. Check your connection.');
    }
    return file;
  }
}

/// The audio side of "Use this sound" for ORIGINAL sounds
/// (sound page round): the source is another video's own audio
/// track. The source video is downloaded once, its audio is
/// extracted to an .m4a with FFmpeg, and that file is cached —
/// from then on it behaves exactly like a library track (played
/// during recording, mixed in at post time).
class OriginalSoundCache {
  OriginalSoundCache._();

  static Future<File> audioFileFor(VibeVideo source) async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/original_sounds');
    if (!await dir.exists()) await dir.create(recursive: true);
    final out = File('${dir.path}/${source.id}_v2.m4a');
    if (await out.exists() && await out.length() > 10000) return out;

    final srcFile = File('${dir.path}/${source.id}_src.mp4');
    try {
      debugPrint('Downloading source video for its sound …');
      await Dio().download(
        source.videoUrl,
        srcFile.path,
        options: Options(
          receiveTimeout: const Duration(seconds: 180),
          sendTimeout: const Duration(seconds: 30),
        ),
      );
      if (!await srcFile.exists() || await srcFile.length() <= 10000) {
        throw Exception(
            'Could not download that video. Check your connection.');
      }
      final session = await FFmpegKit.executeWithArguments([
        '-y',
        '-i', srcFile.path,
        '-vn',
        '-af', 'aresample=48000:async=1,'
            'aformat=channel_layouts=stereo,alimiter=limit=0.95',
        '-c:a', 'aac',
        '-b:a', '192k',
        '-ac', '2',
        '-ar', '48000',
        out.path,
      ]);
      final rc = await session.getReturnCode();
      if (!ReturnCode.isSuccess(rc) ||
          !await out.exists() ||
          await out.length() <= 10000) {
        if (await out.exists()) await out.delete();
        throw Exception('That video has no sound to reuse.');
      }
      return out;
    } finally {
      // The extracted audio is the cache; the video copy goes.
      if (await srcFile.exists()) {
        try {
          await srcFile.delete();
        } catch (_) {}
      }
    }
  }
}
