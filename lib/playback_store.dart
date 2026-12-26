import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';

class ResumeEntry {
  final String path;
  final String title;
  final int positionMs;
  final int durationMs;
  final int updatedAtMs;

  const ResumeEntry({
    required this.path,
    required this.title,
    required this.positionMs,
    required this.durationMs,
    required this.updatedAtMs,
  });

  double get progress =>
      durationMs > 0 ? (positionMs / durationMs).clamp(0.0, 1.0) : 0.0;

  Map<String, dynamic> toJson() => {
        'path': path,
        'title': title,
        'positionMs': positionMs,
        'durationMs': durationMs,
        'updatedAtMs': updatedAtMs,
      };

  static ResumeEntry? fromJson(Map<String, dynamic> map) {
    final path = map['path'];
    final title = map['title'];
    final pos = map['positionMs'];
    final dur = map['durationMs'];
    final upd = map['updatedAtMs'];
    if (path is! String || title is! String || pos is! int || dur is! int) {
      return null;
    }
    return ResumeEntry(
      path: path,
      title: title,
      positionMs: pos,
      durationMs: dur,
      updatedAtMs: upd is int ? upd : 0,
    );
  }
}

class PlaybackStore {
  static const Set<String> supportedExtensions = {
    // Audio
    'wav', 'aiff', 'aif', 'au', 'mp1', 'mp2', 'mp3', 'ac3', 'eac3', 'ac4',
    'aac', 'm4a', 'wma', 'ogg', 'oga', 'amr', 'spx', 'flac', 'ape', 'wv',
    'tta', 'thd', 'dts', 'dtshd', 'opus', 'iamf', 'mid', 'midi', 'pcm',
    // Video
    'mov', 'qt', 'avi', 'mpg', 'mpeg', 'vob', 'ts', 'm2ts', 'mts', 'wmv',
    'asf', 'rm', 'rmvb', 'mjpeg', 'mjpg', 'mp4', 'm4v', 'mkv', '3gp', '3g2',
    'flv', 'f4v', 'divx', 'ogv', 'webm', 'h264', 'h265', 'hevc', 'vvc',
    'h266', 'av1', 'ivf', 'y4m',
  };

  final Map<String, ResumeEntry> _entries = {};
  File? _cachedHistoryFile;

  /// Resolves a sandbox-safe persistent storage file across Windows, Android,
  /// iOS, macOS, and Linux.
  Future<File> _getHistoryFile() async {
    if (_cachedHistoryFile != null) return _cachedHistoryFile!;
    try {
      final supportDir = await getApplicationSupportDirectory();
      if (!supportDir.existsSync()) {
        supportDir.createSync(recursive: true);
      }
      _cachedHistoryFile =
          File('${supportDir.path}${Platform.pathSeparator}resume_history.json');
      return _cachedHistoryFile!;
    } catch (_) {
      final baseDir = Platform.environment['LOCALAPPDATA'] ??
          Platform.environment['APPDATA'] ??
          Platform.environment['HOME'] ??
          Directory.systemTemp.path;
      final dir = Directory('$baseDir${Platform.pathSeparator}PauseAndPlayHere');
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      _cachedHistoryFile =
          File('${dir.path}${Platform.pathSeparator}resume_history.json');
      return _cachedHistoryFile!;
    }
  }

  String _normalizeKey(String path) =>
      Platform.isWindows ? path.toLowerCase().trim() : path.trim();

  Future<void> load() async {
    try {
      final file = await _getHistoryFile();
      if (!file.existsSync()) return;
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      _entries.clear();
      for (final entry in decoded.entries) {
        if (entry.value is Map<String, dynamic>) {
          final parsed =
              ResumeEntry.fromJson(entry.value as Map<String, dynamic>);
          if (parsed != null) {
            _entries[entry.key] = parsed;
          }
        }
      }
    } catch (_) {
      // Ignore corrupt cache safely
    }
  }

  Future<void> _persist() async {
    try {
      if (_entries.length > 120) {
        final sorted = _entries.entries.toList()
          ..sort((a, b) => b.value.updatedAtMs.compareTo(a.value.updatedAtMs));
        _entries
          ..clear()
          ..addEntries(sorted.take(100));
      }
      final file = await _getHistoryFile();
      final payload = _entries.map((k, v) => MapEntry(k, v.toJson()));
      await file.writeAsString(jsonEncode(payload));
    } catch (_) {
      // Non-fatal if storage is temporarily unavailable
    }
  }

  Duration? getSavedPosition(String path) {
    final entry = _entries[_normalizeKey(path)];
    if (entry == null) return null;
    if (entry.positionMs < 5000) return null;
    if (entry.durationMs > 0 && entry.positionMs >= entry.durationMs * 0.95) {
      return null;
    }
    return Duration(milliseconds: entry.positionMs);
  }

  Future<void> saveProgress({
    required String path,
    required String title,
    required Duration position,
    required Duration duration,
    bool completed = false,
  }) async {
    if (path.isEmpty) return;
    final key = _normalizeKey(path);
    final durMs = duration.inMilliseconds;
    final posMs = position.inMilliseconds;

    if (completed || (durMs > 15000 && posMs >= durMs * 0.95)) {
      _entries.remove(key);
      await _persist();
      return;
    }

    if (posMs < 5000) return;

    _entries[key] = ResumeEntry(
      path: path,
      title: title,
      positionMs: posMs,
      durationMs: durMs,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    await _persist();
  }

  Future<void> removeEntry(String path) async {
    _entries.remove(_normalizeKey(path));
    await _persist();
  }

  List<ResumeEntry> getRecentEntries({int limit = 6}) {
    final list = _entries.values.where((e) {
      final lower = e.path.toLowerCase();
      if (lower.startsWith('http://') ||
          lower.startsWith('https://') ||
          lower.startsWith('rtsp://') ||
          lower.startsWith('content://')) {
        return true;
      }
      return File(e.path).existsSync();
    }).toList()
      ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
    return list.take(limit).toList();
  }

  /// Scans parent folder for sibling episodes/media and sorts naturally
  /// (e.g., Ep 2 before Ep 10). Falls back cleanly on mobile sandboxes.
  static List<String> scanSiblingMedia(String filePath) {
    final lower = filePath.toLowerCase();
    if (lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        lower.startsWith('rtsp://') ||
        lower.startsWith('content://')) {
      return [filePath];
    }

    try {
      final file = File(filePath);
      final dir = file.parent;
      if (!dir.existsSync()) return [filePath];

      final siblings = <String>[];
      for (final entity in dir.listSync(followLinks: false)) {
        if (entity is File) {
          final ext = _extensionOf(entity.path);
          if (supportedExtensions.contains(ext)) {
            siblings.add(entity.path);
          }
        }
      }

      if (siblings.isEmpty) return [filePath];
      siblings.sort(naturalCompare);
      return siblings;
    } catch (_) {
      // Mobile/macOS sandboxes may restrict listing parent folders
      return [filePath];
    }
  }

  static String _extensionOf(String path) {
    final dot = path.lastIndexOf('.');
    if (dot == -1 || dot == path.length - 1) return '';
    return path.substring(dot + 1).toLowerCase();
  }

  static int naturalCompare(String a, String b) {
    final nameA = _fileNameOf(a).toLowerCase();
    final nameB = _fileNameOf(b).toLowerCase();
    final reg = RegExp(r'(\d+|\D+)');
    final tokensA = reg.allMatches(nameA).map((m) => m.group(0)!).toList();
    final tokensB = reg.allMatches(nameB).map((m) => m.group(0)!).toList();
    final minLen =
        tokensA.length < tokensB.length ? tokensA.length : tokensB.length;

    for (int i = 0; i < minLen; i++) {
      final tA = tokensA[i];
      final tB = tokensB[i];
      final numA = int.tryParse(tA);
      final numB = int.tryParse(tB);
      int cmp;
      if (numA != null && numB != null) {
        cmp = numA.compareTo(numB);
      } else {
        cmp = tA.compareTo(tB);
      }
      if (cmp != 0) return cmp;
    }
    return tokensA.length.compareTo(tokensB.length);
  }

  static String _fileNameOf(String path) {
    final parts = path.split(RegExp(r'[/\\]')).where((p) => p.isNotEmpty);
    return parts.isEmpty ? path : parts.last;
  }

  static Future<String?> saveScreenshot(
    List<int> pngBytes,
    String mediaTitle,
  ) async {
    try {
      Directory dir;
      if (Platform.isWindows || Platform.isLinux) {
        final home = Platform.environment['USERPROFILE'] ??
            Platform.environment['HOME'] ??
            Directory.systemTemp.path;
        dir = Directory(
            '$home${Platform.pathSeparator}Pictures${Platform.pathSeparator}Pause&PlayHere');
      } else {
        // Android, iOS, and sandboxed macOS use app Documents directory safely
        final docs = await getApplicationDocumentsDirectory();
        dir = Directory('${docs.path}${Platform.pathSeparator}Snapshots');
      }
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      final safeBase = mediaTitle
          .replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_')
          .replaceAll(RegExp(r'_+'), '_');
      final trimmed =
          safeBase.length > 28 ? safeBase.substring(0, 28) : safeBase;
      final now = DateTime.now();
      final stamp =
          '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_'
          '${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}';
      final file = File(
          '${dir.path}${Platform.pathSeparator}Snap_${trimmed}_$stamp.png');
      await file.writeAsBytes(pngBytes);
      return file.path;
    } catch (_) {
      return null;
    }
  }
}
