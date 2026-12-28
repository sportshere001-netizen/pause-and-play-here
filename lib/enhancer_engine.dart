import 'dart:io';
import 'package:media_kit/media_kit.dart';

enum VideoEnhancerMode {
  eco(
    'Eco Safe (Off)',
    'Original picture, lowest GPU/CPU load & battery use',
  ),
  crispHd(
    'Crisp HD+',
    'Spline36 GPU scaling + debanding + subtle clarity (safe for all devices)',
  ),
  ultra4k8k(
    'Cinema 4K / 8K Ultra',
    'EWA LanczosSharp + sigmoid upscaling + crisp detail (mid/high GPUs)',
  ),
  master16k(
    'Master 8K–16K Shader',
    'Max GPU precision scaling & sharpening for high-VRAM GPUs (auto-safe)',
  );

  final String label;
  final String description;
  const VideoEnhancerMode(this.label, this.description);
}

enum AudioEnhancerMode {
  direct(
    'Pure Direct (Off)',
    'Untouched bit-accurate audio output',
  ),
  studioClean(
    'Studio Clean & Voice',
    'Removes low rumble, clarifies dialogue & balances levels cleanly',
  ),
  cinemaSpatial(
    'Cinema Spatial & Bass',
    'Warm deep bass, airy treble, subtle wide soundstage & anti-clip limiter',
  ),
  nightMode(
    'Night Mode (Balanced)',
    'Compresses loud explosions while keeping whispers crystal clear',
  );

  final String label;
  final String description;
  const AudioEnhancerMode(this.label, this.description);
}

enum AudioSampleRateMode {
  nativeAuto('Native / Auto', 0),
  hiRes96k('Hi-Res 96 kHz (SOXR)', 96000),
  studio192k('Studio 192 kHz (SOXR)', 192000);

  final String label;
  final int hz;
  const AudioSampleRateMode(this.label, this.hz);
}

class MediaStats {
  final String videoCodec;
  final String resolution;
  final String fps;
  final String hwdec;
  final String audioCodec;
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
    required this.audioChannels,
    required this.sampleRate,
    required this.droppedFrames,
    required this.videoBitrate,
  });
}

class EnhancerEngine {
  static bool get isMobile => Platform.isAndroid || Platform.isIOS;

  /// Returns the most glitch-free GPU decoder flag for each OS.
  static String preferredHwdecMode() {
    if (Platform.isAndroid) return 'mediacodec-copy';
    if (Platform.isIOS || Platform.isMacOS) return 'videotoolbox-copy';
    return 'auto-copy';
  }

  /// Configures libmpv for both security hardening (disabling scripts, unsafe
  /// playlist chaining, external ytdl binaries) and stability on large files.
  static Future<void> applyStabilityBaseline(
    NativePlayer player, {
    required bool hwDecodeEnabled,
    required bool fastSeekEnabled,
  }) async {
    // Security hardening: block untrusted scripts, unsafe playlist chaining, and external ytdl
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

    // Keep RAM buffer lighter on phones/tablets so Android/iOS never OOM-kill the app
    await _safeSet(player, 'cache', 'yes');
    await _safeSet(
        player, 'demuxer-max-bytes', isMobile ? '48MiB' : '120MiB');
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

      case VideoEnhancerMode.ultra4k8k:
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

      case VideoEnhancerMode.master16k:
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

  static Future<void> applyAudioEnhancer(
    NativePlayer player, {
    required AudioEnhancerMode mode,
    required AudioSampleRateMode sampleRate,
    required bool passthroughEnabled,
  }) async {
    if (!isMobile && passthroughEnabled) {
      await _safeSet(player, 'af', '');
      await _safeSet(player, 'audio-samplerate', '0');
      await _safeSet(player, 'audio-spdif', 'ac3,eac3,dts-hd,truehd');
      return;
    }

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
    if (sampleRate.hz > 0) {
      await _safeSet(player, 'audio-swresample-o', 'resampler=soxr');
    } else {
      await _safeSet(player, 'audio-swresample-o', '');
    }
  }

  static Future<int> readDroppedFrames(NativePlayer player) async {
    final raw = await _safeGet(player, 'vo-drop-frame-count');
    return int.tryParse(raw) ?? 0;
  }

  static Future<MediaStats> readStats(NativePlayer player) async {
    final vCodec = await _safeGet(player, 'video-codec');
    final w = await _safeGet(player, 'width');
    final h = await _safeGet(player, 'height');
    final fpsRaw = await _safeGet(player, 'container-fps');
    final hwdec = await _safeGet(player, 'hwdec-current');
    final aCodec = await _safeGet(player, 'audio-codec-name');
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
      hwdec: hwdec.isEmpty ? 'Software (CPU)' : hwdec,
      audioCodec: aCodec.isEmpty ? 'N/A' : aCodec.toUpperCase(),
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
    } catch (_) {
      // Skip unsupported property safely
    }
  }

  static Future<String> _safeGet(NativePlayer player, String key) async {
    try {
      return await player.getProperty(key);
    } catch (_) {
      return '';
    }
  }
}
