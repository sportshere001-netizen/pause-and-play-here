import 'dart:io';
import 'package:flutter/services.dart';

class MediaLibraryItem {
  final String path;
  final String title;
  final String folder;
  final bool isVideo;
  final int sizeBytes;
  final int durationMs;
  final int modifiedSec;
  final int width;
  final int height;

  const MediaLibraryItem({
    required this.path,
    required this.title,
    required this.folder,
    required this.isVideo,
    required this.sizeBytes,
    required this.durationMs,
    required this.modifiedSec,
    required this.width,
    required this.height,
  });

  String get resolutionBadge {
    if (height >= 2100) return '4K';
    if (height >= 1400) return '2K';
    if (height >= 1000) return '1080p';
    if (height >= 700) return '720p';
    if (height > 0) return '${height}p';
    return isVideo ? 'VIDEO' : 'AUDIO';
  }
}

class ParsedEpisode {
  final String seriesName;
  final int season;
  final int episode;

  const ParsedEpisode({
    required this.seriesName,
    required this.season,
    required this.episode,
  });
}

class SeriesGroup {
  final String seriesName;
  final List<MediaLibraryItem> episodes;

  const SeriesGroup({
    required this.seriesName,
    required this.episodes,
  });
}

class FolderGroup {
  final String folderName;
  final List<MediaLibraryItem> items;

  const FolderGroup({
    required this.folderName,
    required this.items,
  });
}

/// Automatically categorizes TV Shows / Anime / Course episodes like VLC & MX Player.
class MediaCategorizer {
  static final RegExp _sXeY = RegExp(
    r'^(.*?)[\s._-]+S(\d{1,2})[\s._-]*E(\d{1,3})\b',
    caseSensitive: false,
  );
  static final RegExp _xFormat = RegExp(
    r'^(.*?)[\s._-]+(\d{1,2})x(\d{1,3})\b',
    caseSensitive: false,
  );
  static final RegExp _epFormat = RegExp(
    r'^(.*?)[\s._-]+(?:Episode|Ep|E)[\s._-]*(\d{1,3})\b',
    caseSensitive: false,
  );
  static final RegExp _animeDash = RegExp(
    r'^(?:\[[^\]]+\]\s*)?(.+?)\s+-\s+(\d{1,4})(?:\s|\[|\(|v\d|\.)',
    caseSensitive: false,
  );

  static String _cleanSeriesName(String raw) {
    return raw
        .replaceAll(RegExp(r'^\[[^\]]+\]\s*'), '')
        .replaceAll(RegExp(r'[._]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static ParsedEpisode? parseEpisode(String fileName) {
    final base = fileName.replaceFirst(RegExp(r'\.[^.]+$'), '');

    final m1 = _sXeY.firstMatch(base);
    if (m1 != null) {
      final name = _cleanSeriesName(m1.group(1)!);
      if (name.length >= 2) {
        return ParsedEpisode(
          seriesName: name,
          season: int.tryParse(m1.group(2)!) ?? 1,
          episode: int.tryParse(m1.group(3)!) ?? 0,
        );
      }
    }

    final m2 = _xFormat.firstMatch(base);
    if (m2 != null) {
      final name = _cleanSeriesName(m2.group(1)!);
      if (name.length >= 2) {
        return ParsedEpisode(
          seriesName: name,
          season: int.tryParse(m2.group(2)!) ?? 1,
          episode: int.tryParse(m2.group(3)!) ?? 0,
        );
      }
    }

    final m3 = _epFormat.firstMatch(base);
    if (m3 != null) {
      final name = _cleanSeriesName(m3.group(1)!);
      if (name.length >= 2) {
        return ParsedEpisode(
          seriesName: name,
          season: 1,
          episode: int.tryParse(m3.group(2)!) ?? 0,
        );
      }
    }

    final m4 = _animeDash.firstMatch(base);
    if (m4 != null) {
      final name = _cleanSeriesName(m4.group(1)!);
      if (name.length >= 2) {
        return ParsedEpisode(
          seriesName: name,
          season: 1,
          episode: int.tryParse(m4.group(2)!) ?? 0,
        );
      }
    }
    return null;
  }

  static List<SeriesGroup> groupIntoSeries(List<MediaLibraryItem> videos) {
    final map = <String, List<(ParsedEpisode, MediaLibraryItem)>>{};
    final displayNames = <String, String>{};

    for (final v in videos) {
      final parsed = parseEpisode(v.title);
      if (parsed == null) continue;
      final key = parsed.seriesName.toLowerCase();
      displayNames.putIfAbsent(key, () => parsed.seriesName);
      map.putIfAbsent(key, () => []).add((parsed, v));
    }

    final groups = <SeriesGroup>[];
    for (final entry in map.entries) {
      entry.value.sort((a, b) {
        final s = a.$1.season.compareTo(b.$1.season);
        return s != 0 ? s : a.$1.episode.compareTo(b.$1.episode);
      });
      groups.add(SeriesGroup(
        seriesName: displayNames[entry.key]!,
        episodes: entry.value.map((e) => e.$2).toList(),
      ));
    }
    groups.sort(
      (a, b) => a.seriesName.toLowerCase().compareTo(b.seriesName.toLowerCase()),
    );
    return groups;
  }

  static List<FolderGroup> groupByFolder(List<MediaLibraryItem> items) {
    final map = <String, List<MediaLibraryItem>>{};
    for (final item in items) {
      map.putIfAbsent(item.folder, () => []).add(item);
    }
    final groups = map.entries
        .map((e) => FolderGroup(folderName: e.key, items: e.value))
        .toList()
      ..sort((a, b) =>
          a.folderName.toLowerCase().compareTo(b.folderName.toLowerCase()));
    return groups;
  }
}

/// Native Android bridge for MediaStore, Permissions, Hardware Brightness, WakeLock & PiP.
class AndroidNativeBridge {
  static const MethodChannel _ch =
      MethodChannel('pause_and_play/android_native');

  static void listenExternalIntents(void Function(String path) onPath) {
    if (!Platform.isAndroid) return;
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'onExternalMediaIntent' && call.arguments is String) {
        onPath(call.arguments as String);
      }
    });
  }

  static Future<String?> consumeInitialIntent() async {
    if (!Platform.isAndroid) return null;
    try {
      return await _ch.invokeMethod<String>('consumeInitialIntent');
    } catch (_) {
      return null;
    }
  }

  static Future<bool> hasMediaPermission() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _ch.invokeMethod<bool>('hasMediaPermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> requestMediaPermission() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _ch.invokeMethod<bool>('requestMediaPermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> openAppSettings() async {
    if (!Platform.isAndroid) return;
    try {
      await _ch.invokeMethod<bool>('openAppSettings');
    } catch (_) {}
  }

  static Future<List<MediaLibraryItem>> scanMediaLibrary() async {
    if (!Platform.isAndroid) return const [];
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>('scanMediaLibrary');
      if (raw == null) return const [];
      return raw.whereType<Map>().map((m) {
        return MediaLibraryItem(
          path: (m['path'] ?? '') as String,
          title: (m['title'] ?? '') as String,
          folder: (m['folder'] ?? 'Storage') as String,
          isVideo: (m['isVideo'] ?? true) as bool,
          sizeBytes: (m['sizeBytes'] as num?)?.toInt() ?? 0,
          durationMs: (m['durationMs'] as num?)?.toInt() ?? 0,
          modifiedSec: (m['modifiedSec'] as num?)?.toInt() ?? 0,
          width: (m['width'] as num?)?.toInt() ?? 0,
          height: (m['height'] as num?)?.toInt() ?? 0,
        );
      }).toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<void> setKeepScreenOn(bool on) async {
    if (!Platform.isAndroid) return;
    try {
      await _ch.invokeMethod<bool>('setKeepScreenOn', {'on': on});
    } catch (_) {}
  }

  static Future<void> setHardwareBrightness(double value) async {
    if (!Platform.isAndroid) return;
    try {
      await _ch.invokeMethod<bool>('setHardwareBrightness', {'value': value});
    } catch (_) {}
  }

  static Future<bool> enterPipMode({int width = 16, int height = 9}) async {
    if (!Platform.isAndroid) return false;
    try {
      return await _ch.invokeMethod<bool>(
            'enterPipMode',
            {'width': width, 'height': height},
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }
}
