import 'dart:io';

class ValidationResult {
  final bool isValid;
  final String? value;
  final String? safeError;

  const ValidationResult._({
    required this.isValid,
    this.value,
    this.safeError,
  });

  factory ValidationResult.ok(String value) =>
      ValidationResult._(isValid: true, value: value);

  factory ValidationResult.reject(String safeError) =>
      ValidationResult._(isValid: false, safeError: safeError);
}

/// Fail-closed input validation, credential protection, and path sanitization.
class SecurityValidator {
  static const int maxUrlLength = 2048;
  static const int maxPathLength = 4096;
  static const int maxHistoryBytes = 2 * 1024 * 1024; // 2 MiB hard cap

  static const Set<String> allowedStreamSchemes = {
    'https',
    'http',
    'rtsp',
    'rtsps',
  };

  static const Set<String> blockedMetadataHosts = {
    '169.254.169.254',
    'metadata.google.internal',
    'metadata.goog',
    '169.254.170.2',
    'fd00:ec2::254',
  };

  /// Query parameter names that commonly carry bearer tokens, signatures, or passwords.
  static const Set<String> sensitiveQueryKeys = {
    'token',
    'access_token',
    'auth',
    'auth_token',
    'authorization',
    'key',
    'apikey',
    'api_key',
    'sig',
    'signature',
    'pass',
    'password',
    'pwd',
    'secret',
    'jwt',
    'session',
    'session_id',
    'sid',
    'ticket',
    'hmac',
    'x-amz-signature',
    'x-amz-credential',
    'x-amz-security-token',
    'x-goog-signature',
    'x-goog-credential',
  };

  static final RegExp _controlChars = RegExp(r'[\x00-\x1F\x7F]');
  static final RegExp _windowsDrivePrefix = RegExp(r'^[a-zA-Z]:[\\/]');

  static bool isNetworkUrl(String path) {
    final lower = path.trim().toLowerCase();
    return lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        lower.startsWith('rtsp://') ||
        lower.startsWith('rtsps://');
  }

  /// Returns true if a URL embeds user:pass credentials or sensitive auth/token
  /// query parameters. Such URLs MUST NOT be saved to disk in resume history.
  static bool containsSensitiveCredentials(String rawUrl) {
    if (!isNetworkUrl(rawUrl)) return false;
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null) return true; // Fail closed on unparseable network URLs

    if (uri.userInfo.isNotEmpty) return true;

    for (final key in uri.queryParameters.keys) {
      final k = key.toLowerCase();
      if (sensitiveQueryKeys.contains(k) ||
          k.contains('token') ||
          k.contains('pass') ||
          k.contains('secret') ||
          k.contains('auth') ||
          k.contains('sig')) {
        return true;
      }
    }

    // Fragment tokens (e.g., #access_token=...)
    if (uri.fragment.isNotEmpty) {
      final frag = uri.fragment.toLowerCase();
      if (frag.contains('token') ||
          frag.contains('pass') ||
          frag.contains('secret') ||
          frag.contains('auth')) {
        return true;
      }
    }
    return false;
  }

  /// Strips userinfo, query parameters, and fragments for safe on-screen display
  /// (top bar, HUD, Media Inspector) so credentials never leak in screenshots.
  static String redactUrlForDisplay(String rawPath) {
    if (!isNetworkUrl(rawPath)) return rawPath;
    final uri = Uri.tryParse(rawPath.trim());
    if (uri == null) return 'Network Stream';
    final portPart = uri.hasPort ? ':${uri.port}' : '';
    final pathPart = uri.path.isEmpty ? '' : uri.path;
    final redactedSuffix =
        (uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment)
            ? ' [protected]'
            : '';
    return '${uri.scheme}://${uri.host}$portPart$pathPart$redactedSuffix';
  }

  /// Validates user-entered stream URLs against a strict allowlist.
  static ValidationResult validateStreamUrl(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      return ValidationResult.reject('Please enter a stream URL.');
    }
    if (trimmed.length > maxUrlLength) {
      return ValidationResult.reject('Stream URL exceeds maximum length.');
    }
    if (_controlChars.hasMatch(trimmed) || trimmed.contains(RegExp(r'\s'))) {
      return ValidationResult.reject('Stream URL contains invalid characters.');
    }

    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme) {
      return ValidationResult.reject('Invalid stream URL format.');
    }

    final scheme = uri.scheme.toLowerCase();
    if (!allowedStreamSchemes.contains(scheme)) {
      return ValidationResult.reject(
        'Unsupported protocol. Only HTTP, HTTPS, RTSP, and RTSPS are allowed.',
      );
    }

    final host = uri.host.toLowerCase();
    if (host.isEmpty) {
      return ValidationResult.reject('Stream URL must include a valid host.');
    }
    if (blockedMetadataHosts.contains(host)) {
      return ValidationResult.reject('Blocked network address.');
    }

    return ValidationResult.ok(trimmed);
  }

  /// Validates paths passed via CLI arguments, file picker, or OS intents.
  static ValidationResult validateLaunchMediaTarget(String rawArg) {
    final cleaned = rawArg.trim().replaceAll('"', '');
    if (cleaned.isEmpty ||
        cleaned.startsWith('-') ||
        cleaned.length > maxPathLength ||
        _controlChars.hasMatch(cleaned)) {
      return ValidationResult.reject('Invalid media path.');
    }

    final lower = cleaned.toLowerCase();
    if (lower.startsWith('content://')) {
      return ValidationResult.ok(cleaned);
    }

    final hasScheme =
        cleaned.contains('://') && !_windowsDrivePrefix.hasMatch(cleaned);
    if (hasScheme) {
      return validateStreamUrl(cleaned);
    }

    if (cleaned.contains(':') && !_windowsDrivePrefix.hasMatch(cleaned)) {
      return ValidationResult.reject('Unsupported media scheme.');
    }

    if (File(cleaned).existsSync()) {
      return ValidationResult.ok(cleaned);
    }
    return ValidationResult.reject('Media file not found.');
  }

  static String sanitizeFilenameSegment(String rawTitle, {int maxLen = 28}) {
    final safe = rawTitle
        .replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    if (safe.isEmpty) return 'media';
    return safe.length > maxLen ? safe.substring(0, maxLen) : safe;
  }

  /// Builds a snapshot path guaranteed to stay strictly inside [baseDir].
  static File? buildSafeSnapshotFile({
    required Directory baseDir,
    required String mediaTitle,
    required DateTime timestamp,
  }) {
    final safeSegment = sanitizeFilenameSegment(mediaTitle);
    final stamp =
        '${timestamp.year}${timestamp.month.toString().padLeft(2, '0')}${timestamp.day.toString().padLeft(2, '0')}_'
        '${timestamp.hour.toString().padLeft(2, '0')}${timestamp.minute.toString().padLeft(2, '0')}${timestamp.second.toString().padLeft(2, '0')}';
    final fileName = 'Snap_${safeSegment}_$stamp.png';

    if (fileName.contains('/') ||
        fileName.contains('\\') ||
        fileName.contains('..')) {
      return null;
    }

    final baseAbs = baseDir.absolute.path;
    final candidate = File('$baseAbs${Platform.pathSeparator}$fileName');
    final candidateAbs = candidate.absolute.path;

    final normalizedBase = Platform.isWindows ? baseAbs.toLowerCase() : baseAbs;
    final normalizedCand =
        Platform.isWindows ? candidateAbs.toLowerCase() : candidateAbs;
    final prefix = normalizedBase.endsWith(Platform.pathSeparator)
        ? normalizedBase
        : '$normalizedBase${Platform.pathSeparator}';

    if (!normalizedCand.startsWith(prefix)) {
      return null;
    }
    return candidate;
  }
}
