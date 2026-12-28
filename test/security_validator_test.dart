import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pause_and_play/security_validator.dart';

void main() {
  group('SecurityValidator stream URL allowlist', () {
    test('allows valid HTTPS, HTTP, and RTSP streams', () {
      expect(
        SecurityValidator.validateStreamUrl('https://example.com/live/stream.m3u8').isValid,
        isTrue,
      );
      expect(
        SecurityValidator.validateStreamUrl('rtsp://192.168.1.25:554/stream1').isValid,
        isTrue,
      );
    });

    test('blocks unsafe libmpv & local schemes', () {
      for (final bad in [
        'file:///C:/Windows/System32/drivers/etc/hosts',
        'edl://%0%test.mkv',
        'lavfi://testsrc',
        'lua://malicious',
        'smb://10.0.0.5/share/video.mp4',
        'javascript:alert(1)',
      ]) {
        expect(SecurityValidator.validateStreamUrl(bad).isValid, isFalse, reason: bad);
        expect(SecurityValidator.validateLaunchMediaTarget(bad).isValid, isFalse, reason: bad);
      }
    });

    test('blocks cloud metadata SSRF and CRLF header injection', () {
      expect(
        SecurityValidator.validateStreamUrl('http://169.254.169.254/latest/meta-data/').isValid,
        isFalse,
      );
      expect(
        SecurityValidator.validateStreamUrl('http://metadata.google.internal/computeMetadata/v1/').isValid,
        isFalse,
      );
      expect(
        SecurityValidator.validateStreamUrl('https://example.com/v.mp4\r\nX-Injected: 1').isValid,
        isFalse,
      );
      expect(
        SecurityValidator.validateStreamUrl('https://example.com/${'a' * 2100}').isValid,
        isFalse,
      );
    });
  });

  group('SecurityValidator snapshot path traversal containment', () {
    test('neutralizes traversal tokens and stays inside baseDir', () {
      final base = Directory.systemTemp.createTempSync('pph_sec_test_');
      try {
        final file = SecurityValidator.buildSafeSnapshotFile(
          baseDir: base,
          mediaTitle: '../../../Windows/System32/evil\x00.exe',
          timestamp: DateTime(2026, 12, 28, 13, 0, 0),
        );
        expect(file, isNotNull);
        expect(file!.parent.absolute.path, equals(base.absolute.path));
        expect(file.path.contains('..'), isFalse);
      } finally {
        base.deleteSync(recursive: true);
      }
    });
  });
}
