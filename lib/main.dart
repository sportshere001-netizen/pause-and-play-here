import 'dart:async';
import 'dart:io';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_selector/file_selector.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'android_library_view.dart';
import 'enhancer_engine.dart';
import 'media_library.dart';
import 'playback_store.dart';
import 'security_validator.dart';

String? _extractInitialMediaPath(List<String> args) {
  for (final raw in args) {
    final result = SecurityValidator.validateLaunchMediaTarget(raw);
    if (result.isValid && result.value != null) {
      return result.value;
    }
  }
  return null;
}

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  if (Platform.isAndroid || Platform.isIOS) {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }
  final initialPath = _extractInitialMediaPath(args);
  runApp(PauseAndPlayApp(initialMediaPath: initialPath));
}

class PauseAndPlayApp extends StatelessWidget {
  final String? initialMediaPath;
  const PauseAndPlayApp({super.key, this.initialMediaPath});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Pause&PlayHere',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF00D4B8),
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: Colors.black,
      ),
      home: PlayerHomeScreen(
        initialMediaPath: initialPathOrNull(initialMediaPath),
      ),
    );
  }

  static String? initialPathOrNull(String? p) =>
      (p == null || p.isEmpty) ? null : p;
}

// ==================== Custom Pause&PlayHere Vector Logo ====================

class PausePlayHereLogo extends StatelessWidget {
  final double size;
  const PausePlayHereLogo({super.key, this.size = 76});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _PausePlayHereLogoPainter()),
    );
  }
}

class _PausePlayHereLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final radius = Radius.circular(size.width * 0.24);
    final rrect = RRect.fromRectAndRadius(rect, radius);

    final bgPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF00E5C3), Color(0xFF0095D9), Color(0xFF1545C7)],
      ).createShader(rect);
    canvas.drawRRect(rrect, bgPaint);

    final borderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * 0.03
      ..color = const Color.fromRGBO(255, 255, 255, 0.28);
    canvas.drawRRect(rrect.deflate(size.width * 0.015), borderPaint);

    final symbolPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;

    final barWidth = size.width * 0.105;
    final barHeight = size.height * 0.44;
    final barTop = size.height * 0.28;
    final barRadius = Radius.circular(barWidth * 0.45);

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(size.width * 0.20, barTop, barWidth, barHeight),
        barRadius,
      ),
      symbolPaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(size.width * 0.34, barTop, barWidth, barHeight),
        barRadius,
      ),
      symbolPaint,
    );

    final playPath = Path()
      ..moveTo(size.width * 0.53, size.height * 0.27)
      ..lineTo(size.width * 0.82, size.height * 0.50)
      ..lineTo(size.width * 0.53, size.height * 0.73)
      ..close();
    canvas.drawPath(playPath, symbolPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

// ==================== Fail-Closed Network Stream Dialog ====================

class _StreamUrlDialog extends StatefulWidget {
  const _StreamUrlDialog();

  @override
  State<_StreamUrlDialog> createState() => _StreamUrlDialogState();
}

class _StreamUrlDialogState extends State<_StreamUrlDialog> {
  final TextEditingController _controller = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final res = SecurityValidator.validateStreamUrl(_controller.text);
    if (res.isValid && res.value != null) {
      Navigator.pop(context, res.value);
    } else {
      setState(() => _errorText = res.safeError);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Open Network Stream'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _controller,
            autofocus: true,
            decoration: InputDecoration(
              hintText: 'https://... (.m3u8, .mpd, .mp4, rtsp://)',
              border: const OutlineInputBorder(),
              errorText: _errorText,
            ),
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 8),
          const Text(
            'Streams with usernames, passwords, or auth tokens are never saved to history and are masked on screen.',
            style: TextStyle(fontSize: 11.5, color: Colors.white60),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Play Stream'),
        ),
      ],
    );
  }
}

// ==================== Main Player Screen ====================

class PlayerHomeScreen extends StatefulWidget {
  final String? initialMediaPath;
  const PlayerHomeScreen({super.key, this.initialMediaPath});

  @override
  State<PlayerHomeScreen> createState() => _PlayerHomeScreenState();
}

class _PlayerHomeScreenState extends State<PlayerHomeScreen>
    with WidgetsBindingObserver {
  late final Player _player;
  late final VideoController _videoController;
  final FocusNode _focusNode = FocusNode();
  final PlaybackStore _store = PlaybackStore();

  bool get _isDesktop =>
      Platform.isWindows || Platform.isMacOS || Platform.isLinux;
  bool get _isMobile => Platform.isAndroid || Platform.isIOS;

  final ValueNotifier<Duration> _positionNotifier =
      ValueNotifier<Duration>(Duration.zero);
  final ValueNotifier<Duration> _durationNotifier =
      ValueNotifier<Duration>(Duration.zero);

  // Playback & Window state
  bool _isPlaying = false;
  bool _isBuffering = false;
  bool _hasMedia = false;
  bool _isFullscreen = false;
  String _currentPath = '';
  String _currentTitle = 'Pause&PlayHere';
  List<ResumeEntry> _recentEntries = [];

  // Resume playback state
  Duration? _pendingResumeSeek;
  DateTime _lastProgressSave = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastUiTick = DateTime.fromMillisecondsSinceEpoch(0);

  // Queue & Auto-Play Next Episode
  List<String> _playlistPaths = [];
  int _currentPlaylistIndex = -1;
  bool _autoPlayNext = true;
  bool _completionHandled = false;
  Timer? _upNextTimer;
  int _upNextCountdown = 0;

  // Fast keyframe seeking state
  bool _fastSeekEnabled = true;
  Duration? _seekAnchorPosition;
  int _accumulatedSeekSec = 0;
  Timer? _seekDebounceTimer;
  Timer? _seekSessionResetTimer;
  DateTime _lastKeyRepeatSeek = DateTime.fromMillisecondsSinceEpoch(0);

  // Speed & Hold-to-Boost (Keyboard + Touch Slide)
  double _normalSpeed = 1.0;
  double _boostSpeed = 2.0;
  bool _isSpeedBoostActive = false;
  bool _isHoldKeyDown = false;
  Timer? _holdKeyTimer;
  static const List<double> _boostSteps = [1.5, 2.0, 3.0, 4.0, 5.0];

  // Gestures: Volume (0–200%) & Brightness (hardware on Android, overlay fallback on desktop)
  double _volume = 100.0;
  bool _isMuted = false;
  double _brightness = 1.0;
  bool _isLocked = false;
  bool _backgroundAudioPlay = false;

  // Aspect ratio cycling
  int _aspectIndex = 0;
  final List<String> _aspectLabels = ['Fit', 'Fill', '16:9', '4:3', '21:9'];
  final List<double?> _aspectRatios = [null, null, 16 / 9, 4 / 3, 21 / 9];

  // Verified Hardware Decode, Passthrough & GPU Enhancer State
  bool _hwDecodeRequested = true;
  bool _hwDecodeVerified = false;
  String _activeHwdecLabel = 'HW+';
  PassthroughProfile _passthroughProfile = PassthroughProfile.off;
  bool _passthroughVerified = false;
  String _activeAudioOutputLabel = 'PCM';
  VideoEnhancerMode _videoEnhancer = VideoEnhancerMode.eco;
  AudioEnhancerMode _audioEnhancer = AudioEnhancerMode.direct;
  AudioSampleRateMode _sampleRateMode = AudioSampleRateMode.nativeAuto;
  Timer? _gpuWatchdogTimer;
  final GpuWatchdogEvaluator _watchdog = GpuWatchdogEvaluator();
  int _lastDroppedFrames = 0;

  // Power Tools (A-B Loop, Sync Delays, GPU Color, Rotate, Sleep Timer)
  Duration? _loopA;
  Duration? _loopB;
  DateTime _lastAbLoopJump = DateTime.fromMillisecondsSinceEpoch(0);
  double _audioDelaySec = 0.0;
  double _subDelaySec = 0.0;
  int _gpuBrightness = 0;
  int _gpuContrast = 0;
  int _gpuSaturation = 0;
  int _gpuGamma = 0;
  int _rotationDegrees = 0;
  Timer? _sleepTimer;
  bool _sleepAfterCurrentVideo = false;
  String _sleepTimerLabel = 'Off';

  // Controls & HUD visibility
  bool _showControls = true;
  Timer? _hideControlsTimer;
  String? _hudMessage;
  IconData? _hudIcon;
  Timer? _hudTimer;

  final List<StreamSubscription<dynamic>> _subs = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _player = Player(
      configuration: const PlayerConfiguration(
        osc: false,
        title: 'Pause&PlayHere',
      ),
    );
    _videoController = VideoController(
      _player,
      configuration: const VideoControllerConfiguration(
        enableHardwareAcceleration: true,
      ),
    );

    _bindStreams();
    _startGpuSafetyWatchdog();
    _bootstrapApp();
  }

  Future<void> _bootstrapApp() async {
    await _store.load();
    await _configureNativeEngine();
    if (mounted) {
      setState(() => _recentEntries = _store.getRecentEntries());
    }

    AndroidNativeBridge.listenExternalIntents((path) {
      if (mounted) _openMediaPath(path);
    });
    final androidIntentPath = await AndroidNativeBridge.consumeInitialIntent();
    final initialPath = widget.initialMediaPath ?? androidIntentPath;

    if (initialPath != null && mounted) {
      await _openMediaPath(initialPath);
    }
  }

  Future<void> _configureNativeEngine() async {
    final platform = _player.platform;
    if (platform is NativePlayer) {
      await EnhancerEngine.applyStabilityBaseline(
        platform,
        hwDecodeEnabled: _hwDecodeRequested,
        fastSeekEnabled: _fastSeekEnabled,
      );
      await EnhancerEngine.applyVideoEnhancer(
        platform,
        _videoEnhancer,
        userBrightness: _gpuBrightness,
        userContrast: _gpuContrast,
        userSaturation: _gpuSaturation,
        userGamma: _gpuGamma,
      );
      final audioRes = await EnhancerEngine.applyAndVerifyAudioEnhancer(
        platform,
        mode: _audioEnhancer,
        sampleRate: _sampleRateMode,
        passthrough: _passthroughProfile,
        hasActiveMedia: _hasMedia,
      );
      _passthroughVerified = audioRes.active;
      _activeAudioOutputLabel = audioRes.activeBackend;
    }
  }

  void _startGpuSafetyWatchdog() {
    _gpuWatchdogTimer?.cancel();
    _gpuWatchdogTimer = Timer.periodic(const Duration(seconds: 4), (_) async {
      if (!_hasMedia || !_isPlaying || _videoEnhancer == VideoEnhancerMode.eco) {
        return;
      }
      final platform = _player.platform;
      if (platform is! NativePlayer) return;
      final drops = await EnhancerEngine.readDroppedFrames(platform);
      final delta = drops - _lastDroppedFrames;
      _lastDroppedFrames = drops;
      final fps = await EnhancerEngine.readVideoFps(platform);

      if (_watchdog.evaluateWindow(
            droppedDelta: delta,
            fps: fps,
            windowSeconds: 4.0,
            now: DateTime.now(),
          ) &&
          mounted) {
        _videoEnhancer = _videoEnhancer.stepDown();
        await _reapplyVideoEnhancer();
        if (mounted) {
          setState(() {});
          _showHud(
            'Sustained frame drops — stepped down to ${_videoEnhancer.label}',
            icon: Icons.shield_outlined,
          );
        }
      }
    });
  }

  void _bindStreams() {
    _subs.add(_player.stream.playing.listen((v) {
      if (!mounted) return;
      setState(() => _isPlaying = v);
      AndroidNativeBridge.setKeepScreenOn(v);
      if (!v && _hasMedia) {
        _saveCurrentProgress(force: true);
      }
    }));

    _subs.add(_player.stream.buffering.listen((v) {
      if (mounted) setState(() => _isBuffering = v);
    }));

    _subs.add(_player.stream.duration.listen((dur) {
      if (!mounted) return;
      _durationNotifier.value = dur;
      if (dur.inMilliseconds > 0 && _pendingResumeSeek != null) {
        final resumeTarget = _pendingResumeSeek!;
        _pendingResumeSeek = null;
        if (resumeTarget.inMilliseconds < dur.inMilliseconds * 0.95) {
          _player.seek(resumeTarget);
          _positionNotifier.value = resumeTarget;
          _showHud(
            'Resumed from ${_formatDuration(resumeTarget)}',
            icon: Icons.history,
          );
        }
      }
    }));

    _subs.add(_player.stream.position.listen((pos) {
      if (!mounted) return;

      if (_loopA != null && _loopB != null && pos >= _loopB!) {
        final now = DateTime.now();
        if (now.difference(_lastAbLoopJump).inMilliseconds > 300) {
          _lastAbLoopJump = now;
          _player.seek(_loopA!);
          return;
        }
      }

      final now = DateTime.now();
      if (_seekDebounceTimer?.isActive != true &&
          now.difference(_lastUiTick).inMilliseconds >= 250) {
        _lastUiTick = now;
        _positionNotifier.value = pos;
      }

      if (_hasMedia &&
          _isPlaying &&
          now.difference(_lastProgressSave).inSeconds >= 5) {
        _saveCurrentProgress();
      }
    }));

    _subs.add(_player.stream.completed.listen((done) {
      if (!mounted || !done || !_hasMedia || _completionHandled) return;
      _completionHandled = true;
      _handlePlaybackCompleted();
    }));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _saveCurrentProgress(force: true);
      if (_isMobile &&
          !_backgroundAudioPlay &&
          state == AppLifecycleState.paused &&
          _isPlaying) {
        _player.pause();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AndroidNativeBridge.setKeepScreenOn(false);
    AndroidNativeBridge.setHardwareBrightness(-1.0);
    _holdKeyTimer?.cancel();
    _hideControlsTimer?.cancel();
    _hudTimer?.cancel();
    _seekDebounceTimer?.cancel();
    _seekSessionResetTimer?.cancel();
    _upNextTimer?.cancel();
    _gpuWatchdogTimer?.cancel();
    _sleepTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _positionNotifier.dispose();
    _durationNotifier.dispose();
    _focusNode.dispose();
    _player.dispose();
    super.dispose();
  }

  // -------------------- Resume Persistence & Desktop Clean Exit --------------------

  Future<void> _saveCurrentProgress({
    bool force = false,
    bool completed = false,
  }) async {
    if (!_hasMedia || _currentPath.isEmpty) return;
    if (SecurityValidator.containsSensitiveCredentials(_currentPath)) return;
    final now = DateTime.now();
    if (!force && !completed && now.difference(_lastProgressSave).inSeconds < 5) {
      return;
    }
    _lastProgressSave = now;
    await _store.saveProgress(
      path: _currentPath,
      title: _currentTitle,
      position: _positionNotifier.value,
      duration: _durationNotifier.value,
      completed: completed,
    );
    if (mounted) {
      setState(() => _recentEntries = _store.getRecentEntries());
    }
  }

  /// Desktop-only clean quit (never invoked on iOS/Android per Apple HIG).
  Future<void> _closeAppCleanly() async {
    if (!_isDesktop) return;
    await _saveCurrentProgress(force: true);
    if (_isFullscreen) {
      await defaultExitNativeFullscreen();
    }
    await _player.dispose();
    exit(0);
  }

  Future<void> _returnToHomeScreen() async {
    _cancelUpNext();
    await _saveCurrentProgress(force: true);
    await _resetSpeedState(resetNormalSpeed: true);
    await _player.stop();
    AndroidNativeBridge.setKeepScreenOn(false);
    AndroidNativeBridge.setHardwareBrightness(-1.0);
    if (_isMobile && _isFullscreen) {
      await _setFullscreen(false);
    }
    if (!mounted) return;
    setState(() {
      _hasMedia = false;
      _currentPath = '';
      _currentTitle = 'Pause&PlayHere';
      _loopA = null;
      _loopB = null;
      _recentEntries = _store.getRecentEntries();
    });
    _focusNode.requestFocus();
  }

  // -------------------- Auto-Play Next & Folder/Series Queue --------------------

  bool get _hasNextEpisode =>
      _playlistPaths.length > 1 &&
      _currentPlaylistIndex >= 0 &&
      _currentPlaylistIndex < _playlistPaths.length - 1;

  bool get _hasPreviousEpisode =>
      _playlistPaths.length > 1 && _currentPlaylistIndex > 0;

  String get _nextEpisodeName => _hasNextEpisode
      ? _extractFileName(_playlistPaths[_currentPlaylistIndex + 1])
      : '';

  Future<void> _handlePlaybackCompleted() async {
    await _saveCurrentProgress(force: true, completed: true);

    if (_sleepAfterCurrentVideo) {
      if (!mounted) return;
      setState(() {
        _sleepAfterCurrentVideo = false;
        _sleepTimerLabel = 'Off';
      });
      _showHud('Sleep Timer: Paused at end of video', icon: Icons.bedtime);
      return;
    }

    if (_autoPlayNext && _hasNextEpisode && mounted) {
      _upNextTimer?.cancel();
      setState(() => _upNextCountdown = 3);
      _upNextTimer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted) {
          t.cancel();
          return;
        }
        if (_upNextCountdown <= 1) {
          t.cancel();
          setState(() => _upNextCountdown = 0);
          _playNextEpisode();
        } else {
          setState(() => _upNextCountdown -= 1);
        }
      });
    }
  }

  void _cancelUpNext() {
    _upNextTimer?.cancel();
    if (_upNextCountdown != 0 && mounted) {
      setState(() => _upNextCountdown = 0);
    }
  }

  Future<void> _playNextEpisode() async {
    _cancelUpNext();
    if (!_hasNextEpisode) {
      _showHud('Last item in queue', icon: Icons.skip_next);
      return;
    }
    final nextPath = _playlistPaths[_currentPlaylistIndex + 1];
    await _openMediaPath(nextPath, rescanFolder: false);
  }

  Future<void> _playPreviousEpisode() async {
    _cancelUpNext();
    if (!_hasPreviousEpisode) {
      _showHud('First item in queue', icon: Icons.skip_previous);
      return;
    }
    final prevPath = _playlistPaths[_currentPlaylistIndex - 1];
    await _openMediaPath(prevPath, rescanFolder: false);
  }

  // -------------------- Speed Reset Safety --------------------

  Future<void> _resetSpeedState({bool resetNormalSpeed = false}) async {
    _holdKeyTimer?.cancel();
    _isHoldKeyDown = false;
    _isSpeedBoostActive = false;
    _boostSpeed = 2.0;
    if (resetNormalSpeed) {
      _normalSpeed = 1.0;
    }
    await _player.setRate(_normalSpeed);
    final platform = _player.platform;
    if (platform is NativePlayer) {
      await platform.setProperty('speed', _normalSpeed.toStringAsFixed(2));
    }
    if (mounted && _hudIcon == Icons.fast_forward) {
      setState(() {
        _hudMessage = null;
        _hudIcon = null;
      });
    }
  }

  // -------------------- Cross-Platform Fullscreen Engine --------------------

  Future<void> _setFullscreen(bool enter) async {
    if (_isFullscreen == enter) return;
    setState(() => _isFullscreen = enter);

    if (_isMobile) {
      if (enter) {
        await SystemChrome.setEnabledSystemUIMode(
            SystemUiMode.immersiveSticky);
        await SystemChrome.setPreferredOrientations([
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
        if (!mounted) return;
        _showHud('Landscape Fullscreen ON', icon: Icons.fullscreen);
      } else {
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
        await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
        if (!mounted) return;
        _showHud('Fullscreen OFF', icon: Icons.fullscreen_exit);
      }
    } else {
      if (enter) {
        await defaultEnterNativeFullscreen();
        if (!mounted) return;
        _showHud('Fullscreen ON  (Press F11 or Esc to exit)',
            icon: Icons.fullscreen);
      } else {
        await defaultExitNativeFullscreen();
        if (!mounted) return;
        _showHud('Fullscreen OFF', icon: Icons.fullscreen_exit);
      }
    }

    _bumpControlsVisibility();
    _focusNode.requestFocus();
  }

  // -------------------- HUD & UI Controls --------------------

  void _showHud(String message, {IconData? icon, bool persistent = false}) {
    _hudTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _hudMessage = message;
      _hudIcon = icon;
    });
    if (!persistent) {
      _hudTimer = Timer(const Duration(milliseconds: 1500), () {
        if (mounted && !_isSpeedBoostActive) {
          setState(() {
            _hudMessage = null;
            _hudIcon = null;
          });
        }
      });
    }
  }

  void _bumpControlsVisibility() {
    _hideControlsTimer?.cancel();
    if (!_showControls) setState(() => _showControls = true);
    _hideControlsTimer = Timer(const Duration(seconds: 3), () {
      if (mounted &&
          _isPlaying &&
          !_isSpeedBoostActive &&
          _upNextCountdown == 0) {
        setState(() => _showControls = false);
      }
    });
  }

  // -------------------- File & Network Opening --------------------

  String _extractFileName(String path) {
    final parts = path.split(RegExp(r'[/\\]')).where((p) => p.isNotEmpty);
    return parts.isEmpty ? path : parts.last;
  }

  Future<void> _openMediaPath(
    String path, {
    String? displayName,
    bool rescanFolder = true,
    bool ignoreResume = false,
    List<String>? customQueue,
  }) async {
    final check = SecurityValidator.validateLaunchMediaTarget(path);
    if (!check.isValid || check.value == null) {
      _showHud(
        check.safeError ?? 'Cannot open media source.',
        icon: Icons.gpp_bad_outlined,
      );
      return;
    }
    final safePath = check.value!;

    _cancelUpNext();
    if (_hasMedia && _currentPath.isNotEmpty) {
      await _saveCurrentProgress(force: true);
    }

    _seekAnchorPosition = null;
    _accumulatedSeekSec = 0;
    _completionHandled = false;
    _loopA = null;
    _loopB = null;
    _audioDelaySec = 0.0;
    _subDelaySec = 0.0;
    _rotationDegrees = 0;
    _lastDroppedFrames = 0;
    _watchdog.notifySeekOrOpen(DateTime.now());

    if (customQueue != null && customQueue.isNotEmpty) {
      _playlistPaths = List<String>.from(customQueue);
    } else if (rescanFolder) {
      _playlistPaths = PlaybackStore.scanSiblingMedia(safePath);
    }

    final normalized = safePath.toLowerCase();
    _currentPlaylistIndex =
        _playlistPaths.indexWhere((p) => p.toLowerCase() == normalized);
    if (_currentPlaylistIndex == -1) {
      _playlistPaths = [safePath];
      _currentPlaylistIndex = 0;
    }

    _pendingResumeSeek = ignoreResume ? null : _store.getSavedPosition(safePath);
    await _resetSpeedState(resetNormalSpeed: true);

    final platform = _player.platform;
    if (platform is NativePlayer) {
      await EnhancerEngine.applySyncDelays(platform,
          audioDelaySec: 0, subDelaySec: 0);
      await EnhancerEngine.applyRotation(platform, 0);
    }

    _positionNotifier.value = Duration.zero;
    _durationNotifier.value = Duration.zero;

    await _player.open(Media(safePath));
    await _resetSpeedState(resetNormalSpeed: true);
    await _applyVolume(_volume);

    final rawTitle = displayName ?? _extractFileName(safePath);
    final safeTitle = SecurityValidator.redactUrlForDisplay(rawTitle);

    if (!mounted) return;
    setState(() {
      _hasMedia = true;
      _currentPath = safePath;
      _currentTitle = safeTitle;
    });

    // Verify actual engine hardware decode & audio passthrough state after open
    if (platform is NativePlayer) {
      final hwRes = await EnhancerEngine.setAndVerifyHardwareDecode(
        platform,
        enable: _hwDecodeRequested,
        hasActiveVideo: true,
      );
      final audioRes = await EnhancerEngine.applyAndVerifyAudioEnhancer(
        platform,
        mode: _audioEnhancer,
        sampleRate: _sampleRateMode,
        passthrough: _passthroughProfile,
        hasActiveMedia: true,
      );
      if (mounted) {
        setState(() {
          _hwDecodeVerified = hwRes.active;
          _activeHwdecLabel = hwRes.active ? 'HW (${hwRes.activeBackend})' : 'SW';
          _passthroughVerified = audioRes.active;
          _activeAudioOutputLabel = audioRes.activeBackend;
        });
      }
    }

    _bumpControlsVisibility();
    _focusNode.requestFocus();
  }

  Future<void> _openLocalFile() async {
    await _resetSpeedState(resetNormalSpeed: true);
    final typeGroup = XTypeGroup(
      label: 'All Audio & Video Media',
      extensions: PlaybackStore.supportedExtensions.toList(),
      uniformTypeIdentifiers: const [
        'public.audiovisual-content',
        'public.audio',
        'public.movie',
        'public.data',
      ],
    );
    const anyGroup = XTypeGroup(label: 'All Files (*.*)');
    final XFile? file = await openFile(
      acceptedTypeGroups: Platform.isIOS ? [typeGroup] : [typeGroup, anyGroup],
    );
    if (file == null) {
      _focusNode.requestFocus();
      return;
    }
    await _openMediaPath(file.path, displayName: file.name);
  }

  Future<void> _openNetworkUrlDialog() async {
    await _resetSpeedState(resetNormalSpeed: true);
    if (!mounted) return;
    final validUrl = await showDialog<String>(
      context: context,
      builder: (_) => const _StreamUrlDialog(),
    );
    if (validUrl == null || validUrl.isEmpty) {
      _focusNode.requestFocus();
      return;
    }
    await _openMediaPath(
      validUrl,
      displayName: SecurityValidator.redactUrlForDisplay(validUrl),
    );
  }

  Future<void> _loadExternalSubtitle() async {
    const subGroup = XTypeGroup(
      label: 'Subtitle Files',
      extensions: ['srt', 'ass', 'ssa', 'vtt', 'sub'],
      uniformTypeIdentifiers: ['public.text', 'public.data'],
    );
    final XFile? file = await openFile(acceptedTypeGroups: [subGroup]);
    if (file == null) return;
    await _player.setSubtitleTrack(SubtitleTrack.uri(file.path));
    if (_hasMedia) {
      await _player.seek(_positionNotifier.value);
    }
    _showHud('Loaded subtitle: ${file.name}', icon: Icons.subtitles);
  }

  // -------------------- Speed Boost (Keyboard + Mobile Touch Slide) --------------------

  Future<void> _startSpeedBoost() async {
    if (!_hasMedia || _isLocked) return;
    _isSpeedBoostActive = true;
    _boostSpeed = 2.0;
    await _player.setRate(_boostSpeed);
    if (!_isPlaying) await _player.play();
    _showHud(
      _isMobile
          ? '2.0x  (Slide right for 3x → 5x)'
          : '2.0x  (Press Right Arrow for 3x+)',
      icon: Icons.fast_forward,
      persistent: true,
    );
  }

  Future<void> _updateTouchSlideSpeed(double dxFromOrigin) async {
    if (!_isSpeedBoostActive) return;
    double target = 2.0;
    if (dxFromOrigin < -45) {
      target = 1.5;
    } else if (dxFromOrigin >= 150) {
      target = 5.0;
    } else if (dxFromOrigin >= 100) {
      target = 4.0;
    } else if (dxFromOrigin >= 45) {
      target = 3.0;
    }
    if (target != _boostSpeed) {
      _boostSpeed = target;
      await _player.setRate(_boostSpeed);
      _showHud(
        '${_boostSpeed.toStringAsFixed(1)}x Speed Boost',
        icon: Icons.fast_forward,
        persistent: true,
      );
    }
  }

  Future<void> _stepBoostSpeed(int direction) async {
    if (!_isSpeedBoostActive) return;
    int idx = _boostSteps.indexOf(_boostSpeed);
    if (idx == -1) idx = 1;
    final nextIdx = (idx + direction).clamp(0, _boostSteps.length - 1);
    _boostSpeed = _boostSteps[nextIdx];
    await _player.setRate(_boostSpeed);
    _showHud(
      '${_boostSpeed.toStringAsFixed(1)}x Speed Boost',
      icon: Icons.fast_forward,
      persistent: true,
    );
  }

  Future<void> _endSpeedBoost() async {
    if (!_isSpeedBoostActive) return;
    _isSpeedBoostActive = false;
    await _player.setRate(_normalSpeed);
    _showHud('${_normalSpeed.toStringAsFixed(2)}x Normal', icon: Icons.speed);
  }

  // -------------------- Fast Keyframe Seeking & True Native Frame Step --------------------

  void _seekRelative(int seconds) {
    final duration = _durationNotifier.value;
    if (!_hasMedia || duration.inMilliseconds <= 0) return;

    _watchdog.notifySeekOrOpen(DateTime.now());
    final bool isFreshSeek = _seekAnchorPosition == null;
    final Duration base = _seekAnchorPosition ?? _positionNotifier.value;
    final int targetMs = (base.inMilliseconds + seconds * 1000)
        .clamp(0, duration.inMilliseconds);
    final Duration target = Duration(milliseconds: targetMs);

    _seekAnchorPosition = target;
    _accumulatedSeekSec += seconds;
    _positionNotifier.value = target;

    final sign = _accumulatedSeekSec >= 0 ? '+' : '';
    _showHud(
      '$sign${_accumulatedSeekSec}s  (${_formatDuration(target)})',
      icon: seconds > 0 ? Icons.forward_10 : Icons.replay_10,
    );

    _seekSessionResetTimer?.cancel();
    _seekSessionResetTimer = Timer(const Duration(milliseconds: 550), () {
      _seekAnchorPosition = null;
      _accumulatedSeekSec = 0;
    });

    _seekDebounceTimer?.cancel();
    if (isFreshSeek) {
      _player.seek(target);
    } else {
      _seekDebounceTimer = Timer(const Duration(milliseconds: 85), () {
        _player.seek(target);
      });
    }
  }

  /// True libmpv native single-frame stepping (respects actual video frame rate).
  Future<void> _stepSingleFrame(int direction) async {
    if (!_hasMedia) return;
    final platform = _player.platform;
    if (platform is! NativePlayer) return;

    final res = await EnhancerEngine.stepSingleFrame(
      platform,
      forward: direction > 0,
    );
    if (!res.supported) {
      _showHud('Frame stepping unavailable for audio-only media',
          icon: Icons.filter_frames);
      return;
    }
    if (res.position != null) {
      _positionNotifier.value = res.position!;
    }
    final frameTag = res.frameNumber != null
        ? 'Frame #${res.frameNumber}'
        : (direction > 0 ? 'Frame +1' : 'Frame -1');
    _showHud(
      res.position != null
          ? '$frameTag  (${_formatDuration(res.position!)})'
          : frameTag,
      icon: Icons.filter_frames,
    );
  }

  Future<void> _takeScreenshot() async {
    if (!_hasMedia) return;
    final bytes = await _player.screenshot();
    if (bytes == null || bytes.isEmpty) {
      _showHud('Screenshot unavailable on audio-only stream',
          icon: Icons.camera_alt_outlined);
      return;
    }
    final savedPath = await PlaybackStore.saveScreenshot(bytes, _currentTitle);
    if (savedPath != null) {
      _showHud(
        _isMobile
            ? 'Snapshot saved to App Documents/Snapshots'
            : 'Saved snapshot to Pictures/Pause&PlayHere',
        icon: Icons.camera_alt,
      );
    } else {
      _showHud('Could not save screenshot', icon: Icons.error_outline);
    }
  }

  void _setLoopPointA() {
    if (!_hasMedia) return;
    setState(() {
      _loopA = _positionNotifier.value;
      if (_loopB != null && _loopB! <= _loopA!) _loopB = null;
    });
    _showHud('A-B Loop Start (A): ${_formatDuration(_loopA!)}',
        icon: Icons.repeat);
  }

  void _setLoopPointB() {
    if (!_hasMedia || _loopA == null) {
      _showHud('Set Point A first', icon: Icons.repeat);
      return;
    }
    final pos = _positionNotifier.value;
    if (pos <= _loopA!) {
      _showHud('Point B must be after Point A', icon: Icons.repeat);
      return;
    }
    setState(() => _loopB = pos);
    _showHud(
      'Looping ${_formatDuration(_loopA!)} → ${_formatDuration(_loopB!)}',
      icon: Icons.repeat_on,
    );
  }

  void _clearAbLoop() {
    setState(() {
      _loopA = null;
      _loopB = null;
    });
    _showHud('A-B Loop Cleared', icon: Icons.repeat);
  }

  Future<void> _rotateVideo() async {
    _rotationDegrees = (_rotationDegrees + 90) % 360;
    final platform = _player.platform;
    if (platform is NativePlayer) {
      await EnhancerEngine.applyRotation(platform, _rotationDegrees);
    }
    if (mounted) setState(() {});
    _showHud('Rotation: $_rotationDegrees°', icon: Icons.rotate_90_degrees_cw);
  }

  void _setSleepTimer(String mode) {
    _sleepTimer?.cancel();
    _sleepAfterCurrentVideo = false;
    _sleepTimerLabel = mode;

    int? minutes;
    if (mode == '15 min') minutes = 15;
    if (mode == '30 min') minutes = 30;
    if (mode == '60 min') minutes = 60;
    if (mode == 'End of Video') _sleepAfterCurrentVideo = true;

    if (minutes != null) {
      _sleepTimer = Timer(Duration(minutes: minutes), () async {
        if (!mounted) return;
        await _player.pause();
        await _saveCurrentProgress(force: true);
        if (!mounted) return;
        setState(() => _sleepTimerLabel = 'Off');
        _showHud('Sleep Timer reached — Playback paused', icon: Icons.bedtime);
      });
    }
    setState(() {});
    _showHud('Sleep Timer: $mode', icon: Icons.bedtime);
  }

  Future<void> _applyVolume(double newVolume) async {
    final clamped = newVolume.clamp(0.0, 200.0);
    if (mounted) {
      setState(() {
        _volume = clamped;
        _isMuted = clamped == 0;
      });
    }
    final platform = _player.platform;
    if (platform is NativePlayer) {
      await platform.setProperty('volume', clamped.toStringAsFixed(0));
    } else {
      await _player.setVolume(clamped.clamp(0.0, 100.0));
    }
  }

  Future<void> _toggleFastSeek() async {
    final platform = _player.platform;
    _fastSeekEnabled = !_fastSeekEnabled;
    if (platform is NativePlayer) {
      await platform.setProperty('hr-seek', _fastSeekEnabled ? 'no' : 'yes');
    }
    if (mounted) setState(() {});
    _showHud(
      _fastSeekEnabled ? 'Fast Keyframe Seek: ON' : 'Frame-Exact Seek: ON',
      icon: Icons.bolt,
    );
  }

  Future<void> _toggleHardwareDecode() async {
    final platform = _player.platform;
    _hwDecodeRequested = !_hwDecodeRequested;
    if (platform is NativePlayer) {
      final res = await EnhancerEngine.setAndVerifyHardwareDecode(
        platform,
        enable: _hwDecodeRequested,
        hasActiveVideo: _hasMedia,
      );
      _hwDecodeVerified = res.active;
      _activeHwdecLabel = res.active ? 'HW (${res.activeBackend})' : 'SW';
      if (mounted) setState(() {});
      _showHud(res.message, icon: Icons.memory);
    }
  }

  Future<void> _setPassthroughProfile(PassthroughProfile profile) async {
    _passthroughProfile = profile;
    await _reapplyAudioEnhancer(showNotification: true);
  }

  Future<void> _reapplyVideoEnhancer() async {
    final platform = _player.platform;
    if (platform is NativePlayer) {
      _watchdog.reset();
      _lastDroppedFrames = await EnhancerEngine.readDroppedFrames(platform);
      await EnhancerEngine.applyVideoEnhancer(
        platform,
        _videoEnhancer,
        userBrightness: _gpuBrightness,
        userContrast: _gpuContrast,
        userSaturation: _gpuSaturation,
        userGamma: _gpuGamma,
      );
    }
  }

  Future<void> _reapplyAudioEnhancer({bool showNotification = false}) async {
    final platform = _player.platform;
    if (platform is NativePlayer) {
      final res = await EnhancerEngine.applyAndVerifyAudioEnhancer(
        platform,
        mode: _audioEnhancer,
        sampleRate: _sampleRateMode,
        passthrough: _passthroughProfile,
        hasActiveMedia: _hasMedia,
      );
      if (mounted) {
        setState(() {
          _passthroughVerified = res.active;
          _activeAudioOutputLabel = res.activeBackend;
        });
      }
      if (showNotification) {
        _showHud(res.message, icon: Icons.surround_sound);
      }
    }
  }

  void _cycleAspectRatio() {
    setState(() {
      _aspectIndex = (_aspectIndex + 1) % _aspectLabels.length;
    });
    _showHud('Aspect: ${_aspectLabels[_aspectIndex]}', icon: Icons.aspect_ratio);
  }

  // -------------------- Keyboard Engine --------------------

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    final shiftDown = HardwareKeyboard.instance.isShiftPressed;

    if (event is KeyDownEvent && shiftDown) {
      if (key == LogicalKeyboardKey.keyS && _hasMedia && !_isLocked) {
        _takeScreenshot();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyR && _hasMedia && !_isLocked) {
        _player.seek(Duration.zero);
        _positionNotifier.value = Duration.zero;
        _showHud('Restarted from 00:00', icon: Icons.replay);
        return KeyEventResult.handled;
      }
    }

    if (key == LogicalKeyboardKey.space ||
        (key == LogicalKeyboardKey.keyS && !shiftDown)) {
      if (event is KeyDownEvent && !_isHoldKeyDown) {
        _isHoldKeyDown = true;
        _holdKeyTimer?.cancel();
        _holdKeyTimer = Timer(const Duration(milliseconds: 220), () {
          if (_isHoldKeyDown) _startSpeedBoost();
        });
        return KeyEventResult.handled;
      } else if (event is KeyRepeatEvent) {
        return KeyEventResult.handled;
      } else if (event is KeyUpEvent) {
        _holdKeyTimer?.cancel();
        _isHoldKeyDown = false;
        if (_isSpeedBoostActive) {
          _endSpeedBoost();
        } else if (key == LogicalKeyboardKey.space && _hasMedia && !_isLocked) {
          _player.playOrPause();
          _showHud(_isPlaying ? 'Paused' : 'Playing',
              icon: _isPlaying ? Icons.pause : Icons.play_arrow);
        }
        return KeyEventResult.handled;
      }
    }

    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }

    if (event is KeyDownEvent) {
      if (key == LogicalKeyboardKey.f11 || key == LogicalKeyboardKey.keyF) {
        _setFullscreen(!_isFullscreen);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.escape && _isFullscreen) {
        _setFullscreen(false);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyG || key == LogicalKeyboardKey.f1) {
        _openUserGuideDialog();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyL) {
        setState(() => _isLocked = !_isLocked);
        _showHud(_isLocked ? 'Controls Locked' : 'Controls Unlocked',
            icon: _isLocked ? Icons.lock : Icons.lock_open);
        return KeyEventResult.handled;
      }
    }

    if (_isLocked) return KeyEventResult.handled;

    if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.arrowLeft) {
      final isRight = key == LogicalKeyboardKey.arrowRight;
      if (_isSpeedBoostActive) {
        if (event is KeyDownEvent) _stepBoostSpeed(isRight ? 1 : -1);
      } else {
        if (event is KeyRepeatEvent) {
          final now = DateTime.now();
          if (now.difference(_lastKeyRepeatSeek).inMilliseconds < 200) {
            return KeyEventResult.handled;
          }
          _lastKeyRepeatSeek = now;
        }
        _seekRelative(isRight ? 10 : -10);
      }
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.arrowUp) {
      _applyVolume(_volume + 10);
      _showHud('Volume ${_volume.round()}%', icon: Icons.volume_up);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _applyVolume(_volume - 10);
      _showHud('Volume ${_volume.round()}%', icon: Icons.volume_down);
      return KeyEventResult.handled;
    }

    if (event is KeyDownEvent) {
      if (key == LogicalKeyboardKey.keyM) {
        _applyVolume(_isMuted ? 100 : 0);
        _showHud(_isMuted ? 'Muted' : 'Unmuted',
            icon: _isMuted ? Icons.volume_off : Icons.volume_up);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyA) {
        _cycleAspectRatio();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyH) {
        _toggleHardwareDecode();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyO) {
        _openLocalFile();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyU) {
        _openNetworkUrlDialog();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyN ||
          key == LogicalKeyboardKey.pageDown) {
        _playNextEpisode();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyP || key == LogicalKeyboardKey.pageUp) {
        _playPreviousEpisode();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyE) {
        _openEnhancerSheet();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyT) {
        _openVlcToolsSheet();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyI && _hasMedia) {
        _openMediaInspectorDialog();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyR && !shiftDown && _hasMedia) {
        _rotateVideo();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.period && _hasMedia) {
        _stepSingleFrame(1);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.comma && _hasMedia) {
        _stepSingleFrame(-1);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.bracketLeft && _hasMedia) {
        _setLoopPointA();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.bracketRight && _hasMedia) {
        _setLoopPointB();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.backslash && _hasMedia) {
        _clearAbLoop();
        return KeyEventResult.handled;
      }
    }

    return KeyEventResult.ignored;
  }

  // -------------------- Sheets & Dialogs --------------------

  void _openPlaylistSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => SafeArea(
          child: SizedBox(
            height: 460,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 12, 6),
                  child: Row(
                    children: [
                      const Icon(Icons.playlist_play, color: Color(0xFF00D4B8)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Queue (${_playlistPaths.length} items)',
                          style: const TextStyle(
                              fontSize: 17, fontWeight: FontWeight.bold),
                        ),
                      ),
                      Row(
                        children: [
                          const Text('Auto-Play',
                              style: TextStyle(fontSize: 12.5)),
                          Switch(
                            value: _autoPlayNext,
                            onChanged: (v) {
                              setState(() => _autoPlayNext = v);
                              setModalState(() {});
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView.builder(
                    itemCount: _playlistPaths.length,
                    itemBuilder: (_, idx) {
                      final path = _playlistPaths[idx];
                      final isCurrent = idx == _currentPlaylistIndex;
                      return ListTile(
                        leading: Icon(
                          isCurrent
                              ? Icons.play_arrow_rounded
                              : Icons.movie_outlined,
                          color: isCurrent
                              ? const Color(0xFF00D4B8)
                              : Colors.white54,
                        ),
                        title: Text(
                          _extractFileName(path),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight:
                                isCurrent ? FontWeight.bold : FontWeight.normal,
                            color: isCurrent
                                ? const Color(0xFF00E5C3)
                                : Colors.white,
                          ),
                        ),
                        subtitle: Text(
                            'Item ${idx + 1} of ${_playlistPaths.length}',
                            style: const TextStyle(fontSize: 11.5)),
                        onTap: () {
                          Navigator.pop(ctx);
                          _openMediaPath(path, rescanFolder: false);
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ).then((_) => _focusNode.requestFocus());
  }

  void _openEnhancerSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Row(
                  children: [
                    Icon(Icons.auto_awesome, color: Color(0xFF00D4B8)),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'GPU Video Scaling & Audio Filters',
                        style: TextStyle(
                            fontSize: 18, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                const Text(
                  'Uses real-time libmpv GPU scaling & sharpening shaders (not AI super-resolution) with sustained drop-rate protection.',
                  style: TextStyle(fontSize: 12, color: Colors.white60),
                ),
                const Divider(height: 22),
                const Text('Video Scaling & Sharpening Preset',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                RadioGroup<VideoEnhancerMode>(
                  groupValue: _videoEnhancer,
                  onChanged: (val) async {
                    if (val == null) return;
                    _videoEnhancer = val;
                    await _reapplyVideoEnhancer();
                    if (mounted) setState(() {});
                    if (ctx.mounted) setModalState(() {});
                    _showHud('Video Scaling: ${val.label}',
                        icon: Icons.auto_awesome);
                  },
                  child: Column(
                    children: [
                      for (final mode in VideoEnhancerMode.values)
                        RadioListTile<VideoEnhancerMode>(
                          dense: true,
                          activeColor: const Color(0xFF00D4B8),
                          title: Text(mode.label),
                          subtitle: Text(mode.description,
                              style: const TextStyle(fontSize: 12)),
                          value: mode,
                        ),
                    ],
                  ),
                ),
                const Divider(height: 22),
                const Text('Studio Audio Filters',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                RadioGroup<AudioEnhancerMode>(
                  groupValue: _audioEnhancer,
                  onChanged: (val) async {
                    if (_passthroughVerified || val == null) return;
                    _audioEnhancer = val;
                    await _reapplyAudioEnhancer();
                    if (mounted) setState(() {});
                    if (ctx.mounted) setModalState(() {});
                    _showHud('Audio Filter: ${val.label}',
                        icon: Icons.graphic_eq);
                  },
                  child: Column(
                    children: [
                      for (final mode in AudioEnhancerMode.values)
                        RadioListTile<AudioEnhancerMode>(
                          dense: true,
                          enabled: !_passthroughVerified,
                          activeColor: const Color(0xFF00D4B8),
                          title: Text(mode.label),
                          subtitle: Text(mode.description,
                              style: const TextStyle(fontSize: 12)),
                          value: mode,
                        ),
                    ],
                  ),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('SOXR Audio Resampling'),
                  subtitle: Text(_passthroughVerified
                      ? 'Disabled while verified HDMI Passthrough is active'
                      : 'Open-source SOXR resampler'),
                  trailing: DropdownButton<AudioSampleRateMode>(
                    value: _sampleRateMode,
                    items: AudioSampleRateMode.values
                        .map((m) =>
                            DropdownMenuItem(value: m, child: Text(m.label)))
                        .toList(),
                    onChanged: _passthroughVerified
                        ? null
                        : (val) async {
                            if (val == null) return;
                            _sampleRateMode = val;
                            await _reapplyAudioEnhancer();
                            if (mounted) setState(() {});
                            if (ctx.mounted) setModalState(() {});
                            _showHud('Audio Rate: ${val.label}',
                                icon: Icons.high_quality);
                          },
                  ),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      _videoEnhancer = VideoEnhancerMode.eco;
                      _audioEnhancer = AudioEnhancerMode.direct;
                      _sampleRateMode = AudioSampleRateMode.nativeAuto;
                      _gpuBrightness = 0;
                      _gpuContrast = 0;
                      _gpuSaturation = 0;
                      _gpuGamma = 0;
                      await _reapplyVideoEnhancer();
                      await _reapplyAudioEnhancer();
                      if (mounted) setState(() {});
                      if (ctx.mounted) setModalState(() {});
                      _showHud('Reset all filters to Standard Eco',
                          icon: Icons.restart_alt);
                    },
                    icon: const Icon(Icons.restart_alt),
                    label: const Text('Reset to Standard'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ).then((_) => _focusNode.requestFocus());
  }

  void _openVlcToolsSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Row(
                  children: [
                    Icon(Icons.build_circle_outlined, color: Color(0xFF00D4B8)),
                    SizedBox(width: 8),
                    Text('Playback Power Tools',
                        style: TextStyle(
                            fontSize: 18, fontWeight: FontWeight.bold)),
                  ],
                ),
                const Divider(height: 20),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _takeScreenshot();
                      },
                      icon: const Icon(Icons.camera_alt, size: 18),
                      label: const Text('Snapshot'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () async {
                        await _rotateVideo();
                        if (ctx.mounted) setModalState(() {});
                      },
                      icon: const Icon(Icons.rotate_90_degrees_cw, size: 18),
                      label: Text('Rotate ($_rotationDegrees°)'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _openMediaInspectorDialog();
                      },
                      icon: const Icon(Icons.info_outline, size: 18),
                      label: const Text('Media Info'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _stepSingleFrame(-1),
                      icon: const Icon(Icons.skip_previous, size: 18),
                      label: const Text('Prev Frame'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _stepSingleFrame(1),
                      icon: const Icon(Icons.skip_next, size: 18),
                      label: const Text('Next Frame'),
                    ),
                  ],
                ),
                const Divider(height: 22),
                const Text('A-B Segment Loop',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton.tonal(
                      onPressed: () {
                        _setLoopPointA();
                        setModalState(() {});
                      },
                      child: Text(_loopA == null
                          ? 'Set A'
                          : 'A: ${_formatDuration(_loopA!)}'),
                    ),
                    FilledButton.tonal(
                      onPressed: () {
                        _setLoopPointB();
                        setModalState(() {});
                      },
                      child: Text(_loopB == null
                          ? 'Set B'
                          : 'B: ${_formatDuration(_loopB!)}'),
                    ),
                    TextButton(
                      onPressed: () {
                        _clearAbLoop();
                        setModalState(() {});
                      },
                      child: const Text('Clear'),
                    ),
                  ],
                ),
                const Divider(height: 22),
                const Text('Audio & Subtitle Sync Adjustment',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                Row(
                  children: [
                    const SizedBox(width: 84, child: Text('Audio:')),
                    IconButton(
                      icon: const Icon(Icons.remove_circle_outline),
                      onPressed: () async {
                        _audioDelaySec -= 0.05;
                        final p = _player.platform;
                        if (p is NativePlayer) {
                          await EnhancerEngine.applySyncDelays(p,
                              audioDelaySec: _audioDelaySec,
                              subDelaySec: _subDelaySec);
                        }
                        if (ctx.mounted) setModalState(() {});
                      },
                    ),
                    Text('${(_audioDelaySec * 1000).round()} ms'),
                    IconButton(
                      icon: const Icon(Icons.add_circle_outline),
                      onPressed: () async {
                        _audioDelaySec += 0.05;
                        final p = _player.platform;
                        if (p is NativePlayer) {
                          await EnhancerEngine.applySyncDelays(p,
                              audioDelaySec: _audioDelaySec,
                              subDelaySec: _subDelaySec);
                        }
                        if (ctx.mounted) setModalState(() {});
                      },
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () async {
                        _audioDelaySec = 0;
                        final p = _player.platform;
                        if (p is NativePlayer) {
                          await EnhancerEngine.applySyncDelays(p,
                              audioDelaySec: 0, subDelaySec: _subDelaySec);
                        }
                        if (ctx.mounted) setModalState(() {});
                      },
                      child: const Text('Reset'),
                    ),
                  ],
                ),
                Row(
                  children: [
                    const SizedBox(width: 84, child: Text('Subtitle:')),
                    IconButton(
                      icon: const Icon(Icons.remove_circle_outline),
                      onPressed: () async {
                        _subDelaySec -= 0.05;
                        final p = _player.platform;
                        if (p is NativePlayer) {
                          await EnhancerEngine.applySyncDelays(p,
                              audioDelaySec: _audioDelaySec,
                              subDelaySec: _subDelaySec);
                        }
                        if (ctx.mounted) setModalState(() {});
                      },
                    ),
                    Text('${(_subDelaySec * 1000).round()} ms'),
                    IconButton(
                      icon: const Icon(Icons.add_circle_outline),
                      onPressed: () async {
                        _subDelaySec += 0.05;
                        final p = _player.platform;
                        if (p is NativePlayer) {
                          await EnhancerEngine.applySyncDelays(p,
                              audioDelaySec: _audioDelaySec,
                              subDelaySec: _subDelaySec);
                        }
                        if (ctx.mounted) setModalState(() {});
                      },
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () async {
                        _subDelaySec = 0;
                        final p = _player.platform;
                        if (p is NativePlayer) {
                          await EnhancerEngine.applySyncDelays(p,
                              audioDelaySec: _audioDelaySec, subDelaySec: 0);
                        }
                        if (ctx.mounted) setModalState(() {});
                      },
                      child: const Text('Reset'),
                    ),
                  ],
                ),
                const Divider(height: 22),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.bedtime_outlined,
                      color: Color(0xFF00D4B8)),
                  title: const Text('Sleep Timer'),
                  trailing: DropdownButton<String>(
                    value: _sleepTimerLabel,
                    items: const [
                      'Off',
                      '15 min',
                      '30 min',
                      '60 min',
                      'End of Video',
                    ]
                        .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                        .toList(),
                    onChanged: (val) {
                      if (val != null) {
                        _setSleepTimer(val);
                        setModalState(() {});
                      }
                    },
                  ),
                ),
                const Divider(height: 20),
                const Text('GPU Color Tuner',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                _colorSlider(
                  label: 'Brightness',
                  value: _gpuBrightness,
                  onChanged: (v) async {
                    _gpuBrightness = v;
                    await _reapplyVideoEnhancer();
                    if (ctx.mounted) setModalState(() {});
                  },
                ),
                _colorSlider(
                  label: 'Contrast',
                  value: _gpuContrast,
                  onChanged: (v) async {
                    _gpuContrast = v;
                    await _reapplyVideoEnhancer();
                    if (ctx.mounted) setModalState(() {});
                  },
                ),
                _colorSlider(
                  label: 'Saturation',
                  value: _gpuSaturation,
                  onChanged: (v) async {
                    _gpuSaturation = v;
                    await _reapplyVideoEnhancer();
                    if (ctx.mounted) setModalState(() {});
                  },
                ),
                _colorSlider(
                  label: 'Gamma',
                  value: _gpuGamma,
                  onChanged: (v) async {
                    _gpuGamma = v;
                    await _reapplyVideoEnhancer();
                    if (ctx.mounted) setModalState(() {});
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    ).then((_) => _focusNode.requestFocus());
  }

  Widget _colorSlider({
    required String label,
    required int value,
    required ValueChanged<int> onChanged,
  }) {
    return Row(
      children: [
        SizedBox(
            width: 82,
            child: Text(label, style: const TextStyle(fontSize: 13))),
        Expanded(
          child: Slider(
            value: value.toDouble(),
            min: -40,
            max: 40,
            divisions: 80,
            activeColor: const Color(0xFF00D4B8),
            onChanged: (v) => onChanged(v.round()),
          ),
        ),
        SizedBox(
          width: 34,
          child: Text('$value',
              textAlign: TextAlign.right,
              style: const TextStyle(fontSize: 12)),
        ),
      ],
    );
  }

  Future<void> _openMediaInspectorDialog() async {
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    final stats = await EnhancerEngine.readStats(platform);
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.analytics_outlined, color: Color(0xFF00D4B8)),
            SizedBox(width: 8),
            Expanded(child: Text('Media & Hardware Inspector')),
          ],
        ),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _statRow('Source', _currentTitle),
                _statRow('Video Codec', stats.videoCodec),
                _statRow('Resolution', stats.resolution),
                _statRow('Frame Rate', stats.fps),
                _statRow('Video Bitrate', stats.videoBitrate),
                _statRow('Verified Decoder', stats.hwdec),
                _statRow('Dropped Frames', stats.droppedFrames),
                const Divider(),
                _statRow('Audio Codec', stats.audioCodec),
                _statRow('Audio Output', stats.audioOutFormat),
                _statRow('Channels / Rate',
                    '${stats.audioChannels}  •  ${stats.sampleRate}'),
                _statRow('Video Scaling', _videoEnhancer.label),
                _statRow('Audio Filter', _audioEnhancer.label),
              ],
            ),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    ).then((_) => _focusNode.requestFocus());
  }

  Widget _statRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 118,
            child: Text(label,
                style: const TextStyle(color: Colors.white60, fontSize: 13)),
          ),
          Expanded(
            child: Text(value,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontWeight: FontWeight.w500, fontSize: 13)),
          ),
        ],
      ),
    );
  }

  void _openAudioTracksSheet() {
    final tracks = _player.state.tracks.audio;
    final current = _player.state.track.audio;
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(16),
          children: [
            const Text('Audio Tracks',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const Divider(),
            for (final t in tracks)
              ListTile(
                leading: Icon(
                  t.id == current.id
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  color: const Color(0xFF00D4B8),
                ),
                title: Text(t.title ?? t.language ?? 'Track ${t.id}'),
                subtitle: Text('${t.codec ?? ''} ${t.channels ?? ''}'),
                onTap: () {
                  _player.setAudioTrack(t);
                  Navigator.pop(ctx);
                },
              ),
          ],
        ),
      ),
    ).then((_) => _focusNode.requestFocus());
  }

  void _openSubtitleTracksSheet() {
    final tracks = _player.state.tracks.subtitle;
    final current = _player.state.track.subtitle;
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Subtitles',
                    style:
                        TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                TextButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _loadExternalSubtitle();
                  },
                  icon: const Icon(Icons.folder_open),
                  label: const Text('Load .srt / .ass'),
                ),
              ],
            ),
            const Divider(),
            for (final t in tracks)
              ListTile(
                leading: Icon(
                  t.id == current.id
                      ? Icons.check_circle
                      : Icons.circle_outlined,
                  color: const Color(0xFF00D4B8),
                ),
                title: Text(t.title ?? t.language ?? 'Subtitle ${t.id}'),
                onTap: () async {
                  Navigator.pop(ctx);
                  await _player.setSubtitleTrack(t);
                  if (_hasMedia) {
                    await _player.seek(_positionNotifier.value);
                  }
                  _showHud('Subtitle: ${t.title ?? t.language ?? t.id}',
                      icon: Icons.subtitles);
                },
              ),
          ],
        ),
      ),
    ).then((_) => _focusNode.requestFocus());
  }

  void _openSettingsSheet() {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(16),
            children: [
              const Text('Pause&PlayHere Engine Settings',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              const Divider(),
              SwitchListTile(
                title: const Text('Auto-Play Next Episode'),
                subtitle: const Text('Plays next video after 3s countdown'),
                value: _autoPlayNext,
                onChanged: (v) {
                  setState(() => _autoPlayNext = v);
                  setModalState(() {});
                },
              ),
              if (_isMobile)
                SwitchListTile(
                  title: const Text('Background Audio Playback'),
                  subtitle:
                      const Text('Keep playing audio when switching apps'),
                  value: _backgroundAudioPlay,
                  onChanged: (v) {
                    setState(() => _backgroundAudioPlay = v);
                    setModalState(() {});
                  },
                ),
              SwitchListTile(
                title: const Text('Fast Keyframe Seek'),
                subtitle: const Text(
                    'Snaps to nearest keyframe on skips (speed depends on file GOP & storage)'),
                value: _fastSeekEnabled,
                onChanged: (_) async {
                  await _toggleFastSeek();
                  if (ctx.mounted) setModalState(() {});
                },
              ),
              SwitchListTile(
                title: const Text('GPU Hardware Acceleration'),
                subtitle: Text(
                  _hasMedia
                      ? 'Verified active: $_activeHwdecLabel'
                      : 'Preferred backend: ${EnhancerEngine.preferredHwdecMode()}',
                ),
                value: _hasMedia ? _hwDecodeVerified : _hwDecodeRequested,
                onChanged: (_) async {
                  await _toggleHardwareDecode();
                  if (ctx.mounted) setModalState(() {});
                },
              ),
              if (_isDesktop)
                ListTile(
                  title: const Text('HDMI Bitstream Passthrough'),
                  subtitle: Text(
                    'Active output: $_activeAudioOutputLabel (auto-falls back to PCM if unsupported)',
                  ),
                  trailing: DropdownButton<PassthroughProfile>(
                    value: _passthroughProfile,
                    items: PassthroughProfile.values
                        .map((p) =>
                            DropdownMenuItem(value: p, child: Text(p.label)))
                        .toList(),
                    onChanged: (val) async {
                      if (val != null) {
                        await _setPassthroughProfile(val);
                        if (ctx.mounted) setModalState(() {});
                      }
                    },
                  ),
                ),
              ListTile(
                title: const Text('Normal Playback Speed'),
                trailing: DropdownButton<double>(
                  value: _normalSpeed,
                  items: const [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
                      .map((s) =>
                          DropdownMenuItem(value: s, child: Text('${s}x')))
                      .toList(),
                  onChanged: (val) async {
                    if (val != null) {
                      _normalSpeed = val;
                      await _player.setRate(val);
                      if (mounted) setState(() {});
                      if (ctx.mounted) setModalState(() {});
                    }
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    ).then((_) => _focusNode.requestFocus());
  }

  void _openUserGuideDialog() {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: const Color(0xFF14181F),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720, maxHeight: 590),
          child: DefaultTabController(
            length: 4,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
                  child: Row(
                    children: [
                      const PausePlayHereLogo(size: 36),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Pause&PlayHere v1.3.0 Guide',
                                style: TextStyle(
                                    fontSize: 19, fontWeight: FontWeight.bold)),
                            Text(
                              'Controls, honest GPU scaling, platform maturity & open-source legal notices',
                              style: TextStyle(
                                  fontSize: 12, color: Colors.white60),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                ),
                const TabBar(
                  isScrollable: true,
                  indicatorColor: Color(0xFF00D4B8),
                  labelColor: Color(0xFF00D4B8),
                  unselectedLabelColor: Colors.white70,
                  tabs: [
                    Tab(icon: Icon(Icons.fast_forward), text: 'Speed & Queue'),
                    Tab(icon: Icon(Icons.keyboard), text: 'Shortcuts'),
                    Tab(icon: Icon(Icons.auto_awesome), text: 'Scaling & Audio'),
                    Tab(icon: Icon(Icons.gavel_rounded), text: 'Legal & Platforms'),
                  ],
                ),
                Expanded(
                  child: TabBarView(
                    children: [
                      ListView(
                        padding: const EdgeInsets.all(20),
                        children: [
                          _guideCard(
                            icon: Icons.bolt,
                            title: 'Hold-to-Boost (1.5x → 5.0x)',
                            body:
                                'Desktop: Hold Spacebar, S, or Left Click for 2x and tap Right Arrow for 3x–5x.\n'
                                'Mobile / Touch: Long-press anywhere for 2x, then slide right while holding to climb to 3x → 4x → 5x (or slide left for 1.5x).',
                          ),
                          _guideCard(
                            icon: Icons.history,
                            title: 'Private Offline Resume & Credential Safety',
                            body:
                                'Saves local playback progress in private app storage. Network URLs containing usernames, passwords, or auth tokens are never saved to history.',
                          ),
                          _guideCard(
                            icon: Icons.touch_app,
                            title: 'Touch & Desktop Gestures',
                            body:
                                'Drag left half vertically for brightness (hardware screen brightness on Android), right half for 200% volume boost, double-tap left/right to skip ±10s, or lock controls.',
                          ),
                        ],
                      ),
                      ListView(
                        padding: const EdgeInsets.all(20),
                        children: [
                          _shortcutRow('F or F11 / Esc', 'Toggle Fullscreen'),
                          _shortcutRow('Space (Tap / Hold)',
                              'Pause-Play / Hold for 2x–5x Boost'),
                          _shortcutRow('→ / ←',
                              'Fast Keyframe Skip ±10s (or Step Speed if holding)'),
                          _shortcutRow('N / P', 'Next / Previous Video'),
                          _shortcutRow('E / T', 'GPU Scaling / Power Tools'),
                          _shortcutRow('Shift + S', 'Save PNG Snapshot'),
                          _shortcutRow('Shift + R / R', 'Restart / Rotate 90°'),
                          _shortcutRow('[ / ] / \\', 'A-B Loop Start / End / Clear'),
                          _shortcutRow('. / ,', 'Native Single Frame Forward / Back'),
                          _shortcutRow('I', 'Verified Codec & Decoder Inspector'),
                          _shortcutRow('↑ / ↓ / M', 'Volume (0%–200%) / Mute'),
                          _shortcutRow('A / H / L / G', 'Aspect / HW+ / Lock / Guide'),
                        ],
                      ),
                      ListView(
                        padding: const EdgeInsets.all(20),
                        children: [
                          _guideCard(
                            icon: Icons.auto_awesome,
                            title: 'GPU Scaling & Sharpening (Not AI Super-Resolution)',
                            body:
                                'Applies real-time libmpv GPU scaling kernels (Bilinear, Spline36, EWA LanczosSharp) and debanding. A sustained drop-rate watchdog steps down one tier if dropped frames exceed 10% across two consecutive windows.',
                          ),
                          _guideCard(
                            icon: Icons.graphic_eq,
                            title: 'Verified HDMI Passthrough & Studio Audio',
                            body:
                                'Checks track codec eligibility and audio sink output format, automatically falling back to PCM if unsupported. Includes Studio Clean, Cinema Spatial, Night Mode, and SOXR resampling.',
                          ),
                        ],
                      ),
                      ListView(
                        padding: const EdgeInsets.all(20),
                        children: [
                          _guideCard(
                            icon: Icons.devices_other,
                            title: 'Platform Maturity Status',
                            body:
                                '• Windows x64: Tested (Primary — Microsoft Store & GitHub).\n'
                                '• Android ARM64/ARMv7: Active Beta (MediaStore library, Series, PiP, Open-With).\n'
                                '• Linux x64 & macOS: CI-Built / Community Tested.\n'
                                '• iOS: Experimental (Unsigned CI build; requires Xcode signing).',
                          ),
                          _guideCard(
                            icon: Icons.verified_user,
                            title: '100% Open-Source & Global Legal Compliance',
                            body:
                                'Pause&PlayHere is free, offline-first open-source software (MIT License). It dynamically links FFmpeg (LGPLv3) and libmpv (LGPLv2.1+) with zero ads, zero telemetry, and zero personal data collection.',
                          ),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: OutlinedButton.icon(
                              onPressed: () {
                                showLicensePage(
                                  context: ctx,
                                  applicationName: 'Pause&PlayHere',
                                  applicationVersion: '1.3.0',
                                  applicationIcon: const Padding(
                                    padding: EdgeInsets.all(8),
                                    child: PausePlayHereLogo(size: 48),
                                  ),
                                  applicationLegalese:
                                      'Open-Source Cross-Platform Media Player (MIT License).\n'
                                      'Uses FFmpeg (LGPLv3) and libmpv (LGPLv2.1+) dynamically linked.',
                                );
                              },
                              icon: const Icon(Icons.description_outlined),
                              label: const Text('View All Open-Source Licenses'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Got it'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ).then((_) => _focusNode.requestFocus());
  }

  Widget _guideCard({
    required IconData icon,
    required String title,
    required String body,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color.fromRGBO(255, 255, 255, 0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color.fromRGBO(255, 255, 255, 0.08)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: const Color(0xFF00D4B8), size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: const TextStyle(
                        fontWeight: FontWeight.w600, fontSize: 14)),
                const SizedBox(height: 4),
                Text(body,
                    style: const TextStyle(
                        color: Colors.white70, fontSize: 13, height: 1.45)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _shortcutRow(String keys, String action) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Container(
            width: 145,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: const Color.fromRGBO(0, 212, 184, 0.14),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color.fromRGBO(0, 212, 184, 0.4)),
            ),
            child: Text(
              keys,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Color(0xFF00E5C3),
                fontWeight: FontWeight.w600,
                fontSize: 12,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(action,
                style: const TextStyle(color: Colors.white, fontSize: 13)),
          ),
        ],
      ),
    );
  }

  String _formatDuration(Duration d) {
    final hours = d.inHours;
    final mins = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final secs = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$mins:$secs' : '$mins:$secs';
  }

  // -------------------- Build UI --------------------

  @override
  Widget build(BuildContext context) {
    final forcedRatio = _aspectRatios[_aspectIndex];
    final fitMode = _aspectIndex == 1 ? BoxFit.cover : BoxFit.contain;
    final subtitleConfig = SubtitleViewConfiguration(
      padding: EdgeInsets.fromLTRB(
        24,
        0,
        24,
        (_hasMedia && _showControls && !_isLocked) ? 124 : 32,
      ),
    );

    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onFocusChange: (hasFocus) {
        if (!hasFocus && (_isHoldKeyDown || _isSpeedBoostActive)) {
          _resetSpeedState();
        }
      },
      onKeyEvent: _handleKeyEvent,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: MouseRegion(
          onHover: (_) => _bumpControlsVisibility(),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (_hasMedia)
                Center(
                  child: forcedRatio != null
                      ? AspectRatio(
                          aspectRatio: forcedRatio,
                          child: Video(
                            controller: _videoController,
                            controls: NoVideoControls,
                            subtitleViewConfiguration: subtitleConfig,
                            fit: BoxFit.fill,
                          ),
                        )
                      : Video(
                          controller: _videoController,
                          controls: NoVideoControls,
                          subtitleViewConfiguration: subtitleConfig,
                          fit: fitMode,
                        ),
                )
              else
                _buildWelcomeView(),

              // Software brightness dimmer used only on non-Android platforms
              if (!Platform.isAndroid)
                IgnorePointer(
                  child: Container(
                    color: Color.fromRGBO(
                        0, 0, 0, (1.0 - _brightness).clamp(0.0, 0.8)),
                  ),
                ),

              if (_hasMedia)
                LayoutBuilder(
                  builder: (ctx, constraints) => GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: () {
                      _focusNode.requestFocus();
                      setState(() => _showControls = !_showControls);
                    },
                    onDoubleTapDown: (details) {
                      if (_isLocked) return;
                      final isRight =
                          details.localPosition.dx > constraints.maxWidth / 2;
                      _seekRelative(isRight ? 10 : -10);
                    },
                    onLongPressStart: (_) => _startSpeedBoost(),
                    onLongPressMoveUpdate: (details) {
                      _updateTouchSlideSpeed(details.localOffsetFromOrigin.dx);
                    },
                    onLongPressEnd: (_) => _endSpeedBoost(),
                    onVerticalDragUpdate: (details) {
                      if (_isLocked) return;
                      final isRight =
                          details.localPosition.dx > constraints.maxWidth / 2;
                      final delta = -details.delta.dy;
                      if (isRight) {
                        _applyVolume(_volume + delta * 0.6);
                        _showHud('Volume ${_volume.round()}%',
                            icon: Icons.volume_up);
                      } else {
                        setState(() {
                          _brightness =
                              (_brightness + delta * 0.004).clamp(0.05, 1.0);
                        });
                        if (Platform.isAndroid) {
                          AndroidNativeBridge.setHardwareBrightness(
                              _brightness);
                        }
                        _showHud('Brightness ${(_brightness * 100).round()}%',
                            icon: Icons.brightness_6);
                      }
                    },
                    onHorizontalDragEnd: (details) {
                      if (_isLocked) return;
                      final vx = details.primaryVelocity ?? 0;
                      if (vx.abs() > 150) {
                        _seekRelative(vx > 0 ? 10 : -10);
                      }
                    },
                  ),
                ),

              if (_isBuffering)
                const Center(
                  child: CircularProgressIndicator(color: Color(0xFF00D4B8)),
                ),

              if (_hudMessage != null)
                SafeArea(
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 66),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 18, vertical: 10),
                        decoration: BoxDecoration(
                          color: const Color.fromRGBO(0, 0, 0, 0.82),
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(color: const Color(0xFF00D4B8)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_hudIcon != null) ...[
                              Icon(_hudIcon,
                                  color: const Color(0xFF00D4B8), size: 20),
                              const SizedBox(width: 8),
                            ],
                            Flexible(
                              child: Text(
                                _hudMessage!,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

              if (_upNextCountdown > 0 && _hasNextEpisode)
                SafeArea(
                  child: Align(
                    alignment: Alignment.bottomRight,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 118),
                      child: Container(
                        width: 310,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color.fromRGBO(18, 24, 32, 0.94),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0xFF00D4B8)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Up Next in ${_upNextCountdown}s',
                              style: const TextStyle(
                                color: Color(0xFF00E5C3),
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _nextEpisodeName,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 14),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                TextButton(
                                  onPressed: _cancelUpNext,
                                  child: const Text('Cancel'),
                                ),
                                const SizedBox(width: 8),
                                FilledButton.icon(
                                  onPressed: _playNextEpisode,
                                  icon: const Icon(Icons.skip_next, size: 18),
                                  label: const Text('Play Now'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

              if (_hasMedia && _showControls) _buildOverlayControls(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildWelcomeView() {
    if (Platform.isAndroid) {
      return AndroidLibraryView(
        recentEntries: _recentEntries,
        onOpenItem: (path, {title, queue}) {
          _openMediaPath(
            path,
            displayName: title,
            customQueue: queue,
            rescanFolder: queue == null,
          );
        },
        onOpenSystemPicker: _openLocalFile,
        onOpenNetworkUrl: _openNetworkUrlDialog,
        onOpenGuide: _openUserGuideDialog,
        onRemoveResume: (path) async {
          await _store.removeEntry(path);
          if (mounted) {
            setState(() => _recentEntries = _store.getRecentEntries());
          }
        },
      );
    }

    return SafeArea(
      child: Stack(
        children: [
          Positioned(
            top: 8,
            right: 12,
            child: Row(
              children: [
                IconButton(
                  tooltip: _isFullscreen ? 'Exit Fullscreen' : 'Fullscreen',
                  icon: Icon(
                    _isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                    color: Colors.white70,
                  ),
                  onPressed: () => _setFullscreen(!_isFullscreen),
                ),
                if (_isDesktop && _isFullscreen)
                  IconButton(
                    tooltip: 'Close Pause&PlayHere',
                    icon: const Icon(Icons.close, color: Colors.redAccent),
                    onPressed: _closeAppCleanly,
                  ),
              ],
            ),
          ),
          Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const PausePlayHereLogo(size: 80),
                    const SizedBox(height: 16),
                    const Text(
                      'Pause&PlayHere',
                      style:
                          TextStyle(fontSize: 32, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Open-Source Cross-Platform Media Player • v1.3.0',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white70, fontSize: 14),
                    ),
                    const SizedBox(height: 22),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      alignment: WrapAlignment.center,
                      children: [
                        FilledButton.icon(
                          onPressed: _openLocalFile,
                          icon: const Icon(Icons.folder_open),
                          label: const Text('Open File'),
                        ),
                        OutlinedButton.icon(
                          onPressed: _openNetworkUrlDialog,
                          icon: const Icon(Icons.wifi_tethering),
                          label: const Text('Open Stream'),
                        ),
                        OutlinedButton.icon(
                          onPressed: _openEnhancerSheet,
                          icon: const Icon(Icons.auto_awesome),
                          label: const Text('GPU Scaling'),
                        ),
                        OutlinedButton.icon(
                          onPressed: _openUserGuideDialog,
                          icon: const Icon(Icons.menu_book_rounded),
                          label: const Text('Guide'),
                        ),
                      ],
                    ),
                    if (_recentEntries.isNotEmpty) ...[
                      const SizedBox(height: 24),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Continue Watching',
                          style: TextStyle(
                            color: Colors.tealAccent.shade200,
                            fontWeight: FontWeight.w600,
                            fontSize: 15,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      for (final entry in _recentEntries)
                        Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          decoration: BoxDecoration(
                            color: const Color.fromRGBO(255, 255, 255, 0.06),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: const Color.fromRGBO(255, 255, 255, 0.08),
                            ),
                          ),
                          child: ListTile(
                            dense: true,
                            leading: const Icon(Icons.play_circle_outline,
                                color: Color(0xFF00D4B8)),
                            title: Text(
                              entry.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const SizedBox(height: 4),
                                LinearProgressIndicator(
                                  value: entry.progress,
                                  minHeight: 3,
                                  backgroundColor: Colors.white12,
                                  color: const Color(0xFF00D4B8),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  'Stopped at ${_formatDuration(Duration(milliseconds: entry.positionMs))} / ${_formatDuration(Duration(milliseconds: entry.durationMs))}',
                                  style: const TextStyle(
                                      fontSize: 11.5, color: Colors.white60),
                                ),
                              ],
                            ),
                            trailing: IconButton(
                              tooltip: 'Remove',
                              icon: const Icon(Icons.close,
                                  size: 16, color: Colors.white54),
                              onPressed: () async {
                                await _store.removeEntry(entry.path);
                                if (mounted) {
                                  setState(() => _recentEntries =
                                      _store.getRecentEntries());
                                }
                              },
                            ),
                            onTap: () => _openMediaPath(entry.path,
                                displayName: entry.title),
                          ),
                        ),
                    ],
                    const SizedBox(height: 18),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color.fromRGBO(255, 255, 255, 0.05),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Text(
                        'Quick Controls:\n'
                        '• F / F11 = Fullscreen (with Top-Right Close X)  |  N / P = Next / Prev\n'
                        '• Hold Spacebar / S / Click = 2x Speed  |  Hold + Right Arrow = 3x → 5x\n'
                        '• E = GPU Scaling & Audio  |  T = Power Tools (Native Frame Step, A-B Loop, Sync)',
                        style: TextStyle(color: Colors.white70, height: 1.55),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOverlayControls() {
    if (_isLocked) {
      return SafeArea(
        child: Align(
          alignment: Alignment.topLeft,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: FloatingActionButton.small(
              onPressed: () => setState(() => _isLocked = false),
              backgroundColor: Colors.black87,
              child: const Icon(Icons.lock, color: Color(0xFF00D4B8)),
            ),
          ),
        ),
      );
    }

    final isCompact = MediaQuery.sizeOf(context).width < 720;

    return SafeArea(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.black87, Colors.transparent],
              ),
            ),
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Back to Home',
                  icon: const Icon(Icons.home_outlined),
                  onPressed: _returnToHomeScreen,
                ),
                if (!isCompact) ...[
                  const PausePlayHereLogo(size: 26),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _currentTitle,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w600),
                      ),
                      if (_playlistPaths.length > 1 ||
                          _videoEnhancer != VideoEnhancerMode.eco ||
                          _loopB != null)
                        Text(
                          [
                            if (_playlistPaths.length > 1)
                              'Ep ${_currentPlaylistIndex + 1}/${_playlistPaths.length}',
                            if (_videoEnhancer != VideoEnhancerMode.eco)
                              _videoEnhancer.label,
                            if (_audioEnhancer != AudioEnhancerMode.direct)
                              _audioEnhancer.label,
                            if (_loopB != null) 'A-B Loop',
                            if (_sleepTimerLabel != 'Off')
                              'Sleep: $_sleepTimerLabel',
                          ].join(' • '),
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 11, color: Color(0xFF00E5C3)),
                        ),
                    ],
                  ),
                ),
                if (Platform.isAndroid)
                  IconButton(
                    tooltip: 'Picture-in-Picture',
                    icon: const Icon(Icons.picture_in_picture_alt),
                    onPressed: () => AndroidNativeBridge.enterPipMode(),
                  ),
                if (isCompact) ...[
                  IconButton(
                    tooltip: 'Subtitles',
                    icon: const Icon(Icons.subtitles),
                    onPressed: _openSubtitleTracksSheet,
                  ),
                  IconButton(
                    tooltip: 'GPU Scaling & Audio',
                    icon: Icon(
                      Icons.auto_awesome,
                      color: _videoEnhancer != VideoEnhancerMode.eco ||
                              _audioEnhancer != AudioEnhancerMode.direct
                          ? const Color(0xFF00E5C3)
                          : Colors.white,
                    ),
                    onPressed: _openEnhancerSheet,
                  ),
                  PopupMenuButton<String>(
                    icon: const Icon(Icons.more_vert),
                    onSelected: (choice) {
                      switch (choice) {
                        case 'file':
                          _openLocalFile();
                        case 'url':
                          _openNetworkUrlDialog();
                        case 'queue':
                          _openPlaylistSheet();
                        case 'tools':
                          _openVlcToolsSheet();
                        case 'audio':
                          _openAudioTracksSheet();
                        case 'settings':
                          _openSettingsSheet();
                        case 'guide':
                          _openUserGuideDialog();
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'file', child: Text('Open File')),
                      PopupMenuItem(
                          value: 'url', child: Text('Open Stream URL')),
                      PopupMenuItem(
                          value: 'queue', child: Text('Queue & Auto-Play')),
                      PopupMenuItem(
                          value: 'tools', child: Text('Power Tools')),
                      PopupMenuItem(
                          value: 'audio', child: Text('Audio Tracks')),
                      PopupMenuItem(
                          value: 'settings', child: Text('Engine Settings')),
                      PopupMenuItem(
                          value: 'guide', child: Text('User Guide & Legal')),
                    ],
                  ),
                ] else ...[
                  IconButton(
                    tooltip: 'Open File (O)',
                    icon: const Icon(Icons.folder_open),
                    onPressed: _openLocalFile,
                  ),
                  IconButton(
                    tooltip: 'Open Stream URL (U)',
                    icon: const Icon(Icons.link),
                    onPressed: _openNetworkUrlDialog,
                  ),
                  IconButton(
                    tooltip: 'Queue & Auto-Play',
                    icon: const Icon(Icons.playlist_play),
                    onPressed: _openPlaylistSheet,
                  ),
                  IconButton(
                    tooltip: 'GPU Scaling & Audio (E)',
                    icon: Icon(
                      Icons.auto_awesome,
                      color: _videoEnhancer != VideoEnhancerMode.eco ||
                              _audioEnhancer != AudioEnhancerMode.direct
                          ? const Color(0xFF00E5C3)
                          : Colors.white,
                    ),
                    onPressed: _openEnhancerSheet,
                  ),
                  IconButton(
                    tooltip: 'Power Tools (T)',
                    icon: const Icon(Icons.build_circle_outlined),
                    onPressed: _openVlcToolsSheet,
                  ),
                  IconButton(
                    tooltip: 'Audio Tracks',
                    icon: const Icon(Icons.audiotrack),
                    onPressed: _openAudioTracksSheet,
                  ),
                  IconButton(
                    tooltip: 'Subtitles',
                    icon: const Icon(Icons.subtitles),
                    onPressed: _openSubtitleTracksSheet,
                  ),
                  IconButton(
                    tooltip: 'Engine Settings',
                    icon: const Icon(Icons.tune),
                    onPressed: _openSettingsSheet,
                  ),
                  IconButton(
                    tooltip: 'User Guide (G / F1)',
                    icon: const Icon(Icons.help_outline_rounded,
                        color: Color(0xFF00D4B8)),
                    onPressed: _openUserGuideDialog,
                  ),
                ],
                if (_isDesktop && _isFullscreen) ...[
                  const SizedBox(width: 4),
                  Container(width: 1, height: 22, color: Colors.white24),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: 'Exit Fullscreen (F11 / Esc)',
                    icon: const Icon(Icons.fullscreen_exit),
                    onPressed: () => _setFullscreen(false),
                  ),
                  IconButton(
                    tooltip: 'Save & Close App',
                    style: IconButton.styleFrom(
                      hoverColor: const Color.fromRGBO(229, 57, 53, 0.85),
                    ),
                    icon: const Icon(Icons.close, color: Colors.white),
                    onPressed: _closeAppCleanly,
                  ),
                ],
              ],
            ),
          ),

          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: [Colors.black87, Colors.transparent],
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ValueListenableBuilder<Duration>(
                  valueListenable: _durationNotifier,
                  builder: (_, duration, _) {
                    final maxMs = duration.inMilliseconds > 0
                        ? duration.inMilliseconds.toDouble()
                        : 1.0;
                    return ValueListenableBuilder<Duration>(
                      valueListenable: _positionNotifier,
                      builder: (_, position, _) {
                        final curMs = position.inMilliseconds
                            .toDouble()
                            .clamp(0.0, maxMs);
                        return Row(
                          children: [
                            Text(_formatDuration(position),
                                style: const TextStyle(fontSize: 12)),
                            Expanded(
                              child: Slider(
                                value: curMs,
                                min: 0,
                                max: maxMs,
                                activeColor: const Color(0xFF00D4B8),
                                onChanged: (val) {
                                  _watchdog.notifySeekOrOpen(DateTime.now());
                                  final target =
                                      Duration(milliseconds: val.round());
                                  _positionNotifier.value = target;
                                  _player.seek(target);
                                },
                              ),
                            ),
                            Text(_formatDuration(duration),
                                style: const TextStyle(fontSize: 12)),
                          ],
                        );
                      },
                    );
                  },
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Lock Screen (L)',
                          icon: const Icon(Icons.lock_open, size: 22),
                          onPressed: () => setState(() => _isLocked = true),
                        ),
                        if (!isCompact) ...[
                          TextButton(
                            onPressed: _toggleHardwareDecode,
                            child: Text(
                              _activeHwdecLabel,
                              style: TextStyle(
                                color: _hwDecodeVerified
                                    ? const Color(0xFF00D4B8)
                                    : Colors.amberAccent,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Take Snapshot (Shift+S)',
                            icon:
                                const Icon(Icons.camera_alt_outlined, size: 20),
                            onPressed: _takeScreenshot,
                          ),
                        ],
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_playlistPaths.length > 1 || !isCompact)
                          IconButton(
                            tooltip: 'Previous Video (P)',
                            icon: Icon(
                              Icons.skip_previous_rounded,
                              size: 28,
                              color: _hasPreviousEpisode
                                  ? Colors.white
                                  : Colors.white30,
                            ),
                            onPressed: _hasPreviousEpisode
                                ? _playPreviousEpisode
                                : null,
                          ),
                        IconButton(
                          tooltip: '-10s',
                          icon: const Icon(Icons.replay_10, size: 26),
                          onPressed: () => _seekRelative(-10),
                        ),
                        IconButton(
                          icon: Icon(
                            _isPlaying
                                ? Icons.pause_circle_filled
                                : Icons.play_circle_filled,
                            size: 44,
                            color: const Color(0xFF00D4B8),
                          ),
                          onPressed: () => _player.playOrPause(),
                        ),
                        IconButton(
                          tooltip: '+10s',
                          icon: const Icon(Icons.forward_10, size: 26),
                          onPressed: () => _seekRelative(10),
                        ),
                        if (_playlistPaths.length > 1 || !isCompact)
                          IconButton(
                            tooltip: 'Next Video (N)',
                            icon: Icon(
                              Icons.skip_next_rounded,
                              size: 28,
                              color: _hasNextEpisode
                                  ? Colors.white
                                  : Colors.white30,
                            ),
                            onPressed:
                                _hasNextEpisode ? _playNextEpisode : null,
                          ),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!isCompact)
                          Text('${_volume.round()}%',
                              style: const TextStyle(fontSize: 12)),
                        IconButton(
                          tooltip: 'Aspect Ratio (A)',
                          icon: const Icon(Icons.aspect_ratio, size: 22),
                          onPressed: _cycleAspectRatio,
                        ),
                        IconButton(
                          tooltip: _isFullscreen
                              ? 'Exit Fullscreen'
                              : 'Fullscreen',
                          icon: Icon(
                            _isFullscreen
                                ? Icons.fullscreen_exit
                                : Icons.fullscreen,
                            size: 24,
                          ),
                          onPressed: () => _setFullscreen(!_isFullscreen),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
