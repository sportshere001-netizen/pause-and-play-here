import 'dart:io';
import 'package:media_kit/media_kit.dart';

/// Honest GPU scaling & sharpening presets (explicitly not AI super-resolution).
enum VideoEnhancerMode {
  eco(
    'Standard (Eco)',
    'Bilinear scaling — original picture, lowest GPU & battery use',
  ),
  crispHd(
    'Crisp GPU Scaling',
    'Spline36 GPU scaling + debanding + subtle sharpening (safe for most GPUs)',
  ),
  highPrecision(
    'High-Precision GPU Scaling',
    'EWA LanczosSharp + sigmoid upscaling + debanding (mid/high GPUs)',
  ),
  maxDetail(
    'Max GPU Precision & Detail',
    'Dual-plane EWA LanczosSharp + strong sharpening (high-VRAM desktop GPUs)',
  );

  final String label;
  final String description;
  const VideoEnhancerMode(this.label, this.description);

  VideoEnhancerMode stepDown() {
    switch (this) {
      case VideoEnhancerMode.maxDetail:
        return VideoEnhancerMode.highPrecision;
      case VideoEnhancerMode.highPrecision:
        return VideoEnhancerMode.crispHd;
      case VideoEnhancerMode.crispHd:
      case VideoEnhancerMode.eco:
        return VideoEnhancerMode.eco;
    }
  }
}

enum AudioEnhancerMode {
  direct(
    'Pure Direct (Off)',
    'Untouched PCM audio output',
  ),
  studioClean(
    'Studio Clean & Voice',
    'High-pass rumble filter, dialogue boost & dynamic level balance',
  ),
  cinemaSpatial(
    'Cinema Spatial & Bass',
    'Warm bass, airy treble, subtle stereo width & anti-clip limiter',
  ),
  nightMode(
    'Night Mode (Balanced)',
    'Compresses loud peaks while keeping quiet dialogue clear',
  );

  final String label;
  final String description;
  const AudioEnhancerMode(this.label, this.description);
}

enum AudioSampleRateMode {
  nativeAuto('Native / Auto', 0),
  hiRes96k('96 kHz (SOXR)', 96000),
  studio192k('192 kHz (SOXR)', 192000);

  final String label;
  final int hz;
  const AudioSampleRateMode(this.label, this.hz);
}

enum PassthroughProfile {
  off('Off (PCM)', ''),
  standard('Standard (AC3 / E-AC3 / DTS)', 'ac3,eac3,dts'),
  extended('Extended (+ TrueHD / DTS-HD)', 'ac3,eac3,dts,dts-hd,truehd');

  final String label;
  final String mpvValue;
  const PassthroughProfile(this.label, this.mpvValue);
}

class EngineVerificationResult {
  final bool active;
  final String activeBackend;
  final String message;

  const EngineVerificationResult({
    required this.active,
    required this.activeBackend,
    required this.message,
  });
}

class FrameStepResult {
  final bool supported;
  final Duration? position;
  final String? frameNumber;

  const FrameStepResult({
    required this.supported,
    this.position,
    this.frameNumber,
  });
}

/// Evaluates frame-drop percentage over sustained windows with seek cooldown,
/// preventing false downgrades from brief spikes or 60fps vs 24fps differences.
class GpuWatchdogEvaluator {
  final double dropRateThreshold;
  final int requiredConsecutiveWindows;
  final Duration seekCooldown;

  int _consecutiveElevated = 0;
  DateTime _ignoreUntil = DateTime.fromMillisecondsSinceEpoch(0);

  GpuWatchdogEvaluator({
    this.dropRateThreshold = 0.10, // >= 10% dropped frames
    this.requiredConsecutiveWindows = 2, // 2 consecutive windows (8 seconds)
    this.seekCooldown = const Duration(seconds: 4),
  });

  void notifySeekOrOpen(DateTime now) {
    _consecutiveElevated = 0;
    _ignoreUntil = now.add(seekCooldown);
  }

  void reset() {
    _consecutiveElevated = 0;
  }

  /// Returns true only when sustained frame-drop ratio exceeds threshold.
  bool evaluateWindow({
    required int droppedDelta,
    required double fps,
    required double windowSeconds,
    required DateTime now,
  }) {
    if (now.isBefore(_ignoreUntil) || droppedDelta <= 0 || windowSeconds <= 0) {
      _consecutiveElevated = 0;
      return false;
    }
    final effectiveFps = (fps > 1.0 && fps <= 240.0) ? fps : 30.0;
    final expectedFrames = effectiveFps * windowSeconds;
    final dropRatio = droppedDelta / expectedFrames;

    if (dropRatio >= dropRateThreshold) {
      _consecutiveElevated++;
      if (_consecutiveElevated >= requiredConsecutiveWindows) {
        _consecutiveElevated = 0;
        return true;
      }
    } else {
      _consecutiveElevated = 0;
    }
    return false;
  }
}

class MediaStats {
  final String videoCodec;
  final String resolution;
  final String fps;
  final String hwdec;
  final String audioCodec;
  final String audioOutFormat;
  final String audioChannels;
  final String sampleRate;
  final String droppedFrames;
  final String videoBitrate;

  const MediaStats({
    required this.videoCodec,
    required this.resolution,
    required this.fps,
    required this.hwdec,
    required this.audioCodec,
    required this.audioOutFormat,
    required this.audioChannels,
    required this.sampleRate,
    required this.droppedFrames,
    required this.videoBitrate,
  });
}

class EnhancerEngine {
  static bool get isMobile => Platform.isAndroid || Platform.isIOS;

  static const Set<String> passthroughCapableCodecs = {
    'ac3',
    'eac3',
    'dts',
    'dca',
    'truehd',
    'mlp',
  };

  static bool isCodecPassthroughEligible(String codecName) {
    final c = codecName.trim().toLowerCase();
    return passthroughCapableCodecs.any((k) => c.contains(k));
  }

  static String preferredHwdecMode() {
    if (Platform.isAndroid) return 'mediacodec-copy';
    if (Platform.isIOS || Platform.isMacOS) return 'videotoolbox-copy';
    return 'auto-copy';
  }

  static Future<void> applyStabilityBaseline(
    NativePlayer player, {
    required bool hwDecodeEnabled,
    required bool fastSeekEnabled,
  }) async {
    await _safeSet(player, 'load-scripts', 'no');
    await _safeSet(player, 'load-unsafe-playlists', 'no');
    await _safeSet(player, 'ytdl', 'no');
    await _safeSet(player, 'network-timeout', '15');

    await _safeSet(player, 'volume-max', '200');
    await _safeSet(player, 'audio-pitch-correction', 'yes');
    await _safeSet(player, 'reset-on-next-file', 'speed');

    await _safeSet(
        player, 'hwdec', hwDecodeEnabled ? preferredHwdecMode() : 'no');

    await _safeSet(player, 'vd-lavc-fast', 'no');
    await _safeSet(player, 'vd-lavc-threads', '0');

    await _safeSet(player, 'cache', 'yes');
    await _safeSet(player, 'demuxer-max-bytes', isMobile ? '48MiB' : '120MiB');
    await _safeSet(
        player, 'demuxer-max-back-bytes', isMobile ? '16MiB' : '40MiB');
    await _safeSet(player, 'demuxer-readahead-secs', isMobile ? '8' : '15');
    await _safeSet(player, 'video-sync', 'audio');
    await _safeSet(player, 'framedrop', 'vo');

    await _safeSet(player, 'hr-seek', fastSeekEnabled ? 'no' : 'yes');
    await _safeSet(player, 'demuxer-mkv-subtitle-preroll', 'yes');
    await _safeSet(player, 'demuxer-mkv-subtitle-preroll-secs', '5');
    await _safeSet(player, 'demuxer-mkv-subtitle-preroll-secs-index', '10');
    await _safeSet(player, 'sub-auto', 'fuzzy');
  }

  /// Applies hardware decoding and verifies actual active `hwdec-current` from libmpv.
  static Future<EngineVerificationResult> setAndVerifyHardwareDecode(
    NativePlayer player, {
    required bool enable,
    required bool hasActiveVideo,
  }) async {
    final requested = enable ? preferredHwdecMode() : 'no';
    await _safeSet(player, 'hwdec', requested);
    if (!enable) {
      return const EngineVerificationResult(
        active: false,
        activeBackend: 'Software (CPU)',
        message: 'Software CPU Decode active',
      );
    }

    if (!hasActiveVideo) {
      return EngineVerificationResult(
        active: true,
        activeBackend: requested,
        message: 'HW Decode armed ($requested)',
      );
    }

    await Future<void>.delayed(const Duration(milliseconds: 220));
    final actual = (await _safeGet(player, 'hwdec-current')).trim();
    if (actual.isNotEmpty && actual.toLowerCase() != 'no') {
      return EngineVerificationResult(
        active: true,
        activeBackend: actual,
        message: 'HW Decode verified: $actual',
      );
    }
    return const EngineVerificationResult(
      active: false,
      activeBackend: 'Software (Fallback)',
      message: 'GPU rejected HW decode for this codec — running Software CPU',
    );
  }

  /// Queries live `hwdec-current` after a video starts playing.
  static Future<String> readActiveHwdec(NativePlayer player) async {
    final actual = (await _safeGet(player, 'hwdec-current')).trim();
    return (actual.isEmpty || actual.toLowerCase() == 'no')
        ? 'Software (CPU)'
        : actual;
  }

  /// True native libmpv single-frame stepping (respects 23.976/24/30/60/120fps).
  static Future<FrameStepResult> stepSingleFrame(
    NativePlayer player, {
    required bool forward,
  }) async {
    try {
      final hasVideo = (await _safeGet(player, 'video-codec')).trim().isNotEmpty;
      if (!hasVideo) {
        return const FrameStepResult(supported: false);
      }
      await player.command([forward ? 'frame-step' : 'frame-back-step']);
      await Future<void>.delayed(const Duration(milliseconds: 70));
      final posSec = double.tryParse(await _safeGet(player, 'time-pos'));
      final frameNum =
          (await _safeGet(player, 'estimated-frame-number')).trim();
      return FrameStepResult(
        supported: true,
        position: posSec != null
            ? Duration(milliseconds: (posSec * 1000).round())
            : null,
        frameNumber: frameNum.isEmpty ? null : frameNum,
      );
    } catch (_) {
      return const FrameStepResult(supported: false);
    }
  }

  /// Applies HDMI passthrough with codec detection, sink verification, and
  /// automatic fallback to PCM if the audio device or track does not support it.
  static Future<EngineVerificationResult> applyAndVerifyAudioEnhancer(
    NativePlayer player, {
    required AudioEnhancerMode mode,
    required AudioSampleRateMode sampleRate,
    required PassthroughProfile passthrough,
    required bool hasActiveMedia,
  }) async {
    if (!isMobile && passthrough != PassthroughProfile.off) {
      final codec = (await _safeGet(player, 'audio-codec-name')).trim();
      if (hasActiveMedia &&
          codec.isNotEmpty &&
          !isCodecPassthroughEligible(codec)) {
        await _applyPcmFilters(player, mode: mode, sampleRate: sampleRate);
        return EngineVerificationResult(
          active: false,
          activeBackend: 'PCM ($codec)',
          message:
              'Track codec ${codec.toUpperCase()} is not bitstream-compatible — using PCM',
        );
      }

      await _safeSet(player, 'af', '');
      await _safeSet(player, 'audio-samplerate', '0');
      await _safeSet(player, 'audio-spdif', passthrough.mpvValue);

      if (!hasActiveMedia) {
        return EngineVerificationResult(
          active: true,
          activeBackend: passthrough.label,
          message: 'HDMI Passthrough armed (${passthrough.label})',
        );
      }

      await Future<void>.delayed(const Duration(milliseconds: 260));
      final outFmt =
          (await _safeGet(player, 'audio-out-params/format')).toLowerCase();
      if (outFmt.startsWith('spdif')) {
        return EngineVerificationResult(
          active: true,
          activeBackend: outFmt.toUpperCase(),
          message: 'HDMI Passthrough verified: ${outFmt.toUpperCase()}',
        );
      }

      // Sink rejected bitstream — fall back cleanly to PCM so audio never mutes
      await _applyPcmFilters(player, mode: mode, sampleRate: sampleRate);
      return const EngineVerificationResult(
        active: false,
        activeBackend: 'PCM (Fallback)',
        message: 'Audio output rejected HDMI bitstream — fell back to PCM',
      );
    }

    await _applyPcmFilters(player, mode: mode, sampleRate: sampleRate);
    return EngineVerificationResult(
      active: false,
      activeBackend: 'PCM',
      message: 'Audio: ${mode.label}',
    );
  }

  static Future<void> _applyPcmFilters(
    NativePlayer player, {
    required AudioEnhancerMode mode,
    required AudioSampleRateMode sampleRate,
  }) async {
    if (!isMobile) {
      await _safeSet(player, 'audio-spdif', '');
    }

    String af = '';
    switch (mode) {
      case AudioEnhancerMode.direct:
        af = '';
        break;
      case AudioEnhancerMode.studioClean:
        af = 'highpass=f=35,'
            'dynaudnorm=f=150:g=15:p=0.90,'
            'equalizer=f=2800:t=q:w=1.2:g=3,'
            'alimiter=limit=0.95';
        break;
      case AudioEnhancerMode.cinemaSpatial:
        af = 'equalizer=f=55:t=q:w=1.0:g=4.5,'
            'equalizer=f=10000:t=q:w=1.2:g=3.5,'
            'extrastereo=m=1.22,'
            'alimiter=limit=0.95';
        break;
      case AudioEnhancerMode.nightMode:
        af = 'acompressor=threshold=-20dB:ratio=4:attack=10:release=150,'
            'dynaudnorm=f=150:g=15:p=0.88,'
            'alimiter=limit=0.92';
        break;
    }

    await _safeSet(player, 'af', af);
    await _safeSet(player, 'audio-samplerate', '${sampleRate.hz}');
    await _safeSet(
      player,
      'audio-swresample-o',
      sampleRate.hz > 0 ? 'resampler=soxr' : '',
    );
  }

  static Future<void> applyVideoEnhancer(
    NativePlayer player,
    VideoEnhancerMode mode, {
    required int userBrightness,
    required int userContrast,
    required int userSaturation,
    required int userGamma,
  }) async {
    int presetContrast = 0;
    int presetSaturation = 0;

    switch (mode) {
      case VideoEnhancerMode.eco:
        await _safeSet(player, 'scale', 'bilinear');
        await _safeSet(player, 'cscale', 'bilinear');
        await _safeSet(player, 'dscale', 'bilinear');
        await _safeSet(player, 'sigmoid-upscaling', 'no');
        await _safeSet(player, 'correct-downscaling', 'no');
        await _safeSet(player, 'deband', 'no');
        await _safeSet(player, 'sharpen', '0.0');
        break;

      case VideoEnhancerMode.crispHd:
        await _safeSet(player, 'scale', 'spline36');
        await _safeSet(player, 'cscale', 'spline36');
        await _safeSet(player, 'dscale', 'mitchell');
        await _safeSet(player, 'sigmoid-upscaling', 'yes');
        await _safeSet(player, 'correct-downscaling', 'yes');
        await _safeSet(player, 'deband', 'yes');
        await _safeSet(player, 'deband-iterations', '1');
        await _safeSet(player, 'sharpen', '0.35');
        presetContrast = 3;
        presetSaturation = 5;
        break;

      case VideoEnhancerMode.highPrecision:
        await _safeSet(player, 'scale', 'ewa_lanczossharp');
        await _safeSet(player, 'cscale', 'spline36');
        await _safeSet(player, 'dscale', 'mitchell');
        await _safeSet(player, 'sigmoid-upscaling', 'yes');
        await _safeSet(player, 'correct-downscaling', 'yes');
        await _safeSet(player, 'deband', 'yes');
        await _safeSet(player, 'deband-iterations', '2');
        await _safeSet(player, 'sharpen', '0.65');
        presetContrast = 5;
        presetSaturation = 8;
        break;

      case VideoEnhancerMode.maxDetail:
        await _safeSet(player, 'scale', 'ewa_lanczossharp');
        await _safeSet(player, 'cscale', 'ewa_lanczossharp');
        await _safeSet(player, 'dscale', 'mitchell');
        await _safeSet(player, 'sigmoid-upscaling', 'yes');
        await _safeSet(player, 'correct-downscaling', 'yes');
        await _safeSet(player, 'deband', 'yes');
        await _safeSet(player, 'deband-iterations', '2');
        await _safeSet(player, 'sharpen', '0.90');
        presetContrast = 6;
        presetSaturation = 10;
        break;
    }

    await applyColorAdjustments(
      player,
      brightness: userBrightness,
      contrast: (userContrast + presetContrast).clamp(-100, 100),
      saturation: (userSaturation + presetSaturation).clamp(-100, 100),
      gamma: userGamma,
    );
  }

  static Future<void> applyColorAdjustments(
    NativePlayer player, {
    required int brightness,
    required int contrast,
    required int saturation,
    required int gamma,
  }) async {
    await _safeSet(player, 'brightness', brightness.clamp(-100, 100).toString());
    await _safeSet(player, 'contrast', contrast.clamp(-100, 100).toString());
    await _safeSet(player, 'saturation', saturation.clamp(-100, 100).toString());
    await _safeSet(player, 'gamma', gamma.clamp(-100, 100).toString());
  }

  static Future<void> applyRotation(NativePlayer player, int degrees) async {
    await _safeSet(player, 'video-rotate', '${degrees % 360}');
  }

  static Future<void> applySyncDelays(
    NativePlayer player, {
    required double audioDelaySec,
    required double subDelaySec,
  }) async {
    await _safeSet(player, 'audio-delay', audioDelaySec.toStringAsFixed(3));
    await _safeSet(player, 'sub-delay', subDelaySec.toStringAsFixed(3));
  }

  static Future<int> readDroppedFrames(NativePlayer player) async {
    final raw = await _safeGet(player, 'vo-drop-frame-count');
    return int.tryParse(raw) ?? 0;
  }

  static Future<double> readVideoFps(NativePlayer player) async {
    final raw = await _safeGet(player, 'container-fps');
    final parsed = double.tryParse(raw);
    if (parsed != null && parsed > 1.0) return parsed;
    final est = double.tryParse(await _safeGet(player, 'estimated-vf-fps'));
    return (est != null && est > 1.0) ? est : 30.0;
  }

  static Future<MediaStats> readStats(NativePlayer player) async {
    final vCodec = await _safeGet(player, 'video-codec');
    final w = await _safeGet(player, 'width');
    final h = await _safeGet(player, 'height');
    final fpsRaw = await _safeGet(player, 'container-fps');
    final hwdec = await _safeGet(player, 'hwdec-current');
    final aCodec = await _safeGet(player, 'audio-codec-name');
    final aOutFmt = await _safeGet(player, 'audio-out-params/format');
    final aCh = await _safeGet(player, 'audio-params/channel-count');
    final aRate = await _safeGet(player, 'audio-params/samplerate');
    final drops = await _safeGet(player, 'vo-drop-frame-count');
    final vBitrateRaw = await _safeGet(player, 'video-bitrate');

    final fpsNum = double.tryParse(fpsRaw);
    final bitrateNum = double.tryParse(vBitrateRaw);
    final rateNum = int.tryParse(aRate);

    return MediaStats(
      videoCodec: vCodec.isEmpty ? 'Audio Only / N/A' : vCodec,
      resolution: (w.isNotEmpty && h.isNotEmpty) ? '$w × $h' : 'N/A',
      fps: fpsNum != null ? '${fpsNum.toStringAsFixed(2)} fps' : 'N/A',
      hwdec: (hwdec.isEmpty || hwdec == 'no') ? 'Software (CPU)' : hwdec,
      audioCodec: aCodec.isEmpty ? 'N/A' : aCodec.toUpperCase(),
      audioOutFormat: aOutFmt.isEmpty ? 'PCM' : aOutFmt.toUpperCase(),
      audioChannels: aCh.isEmpty ? 'N/A' : '$aCh ch',
      sampleRate: rateNum != null
          ? '${(rateNum / 1000).toStringAsFixed(1)} kHz'
          : 'N/A',
      droppedFrames: drops.isEmpty ? '0' : drops,
      videoBitrate: bitrateNum != null
          ? '${(bitrateNum / 1000000).toStringAsFixed(2)} Mbps'
          : 'N/A',
    );
  }

  static Future<void> _safeSet(
      NativePlayer player, String key, String value) async {
    try {
      await player.setProperty(key, value);
    } catch (_) {}
  }

  static Future<String> _safeGet(NativePlayer player, String key) async {
    try {
      return await player.getProperty(key);
    } catch (_) {
      return '';
    }
  }
}
