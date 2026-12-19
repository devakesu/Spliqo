/// Strict allowlisted builder and parser for Spliqo invite deep links and codes.
///
/// SECURITY: Deep links never perform a privileged action by themselves.
/// Parsed codes are untrusted user input used only to prefill the join sheet;
/// the Backend still validates invite hash, expiry, session status, and cap.
abstract final class SpliqoInviteLink {
  static const String scheme = 'devakesu-spliqo';
  static const String host = 'join';
  static const String legacyHttpsHost = 'spliqo.app';
  static const int minCodeLength = 4;
  static const int maxCodeLength = 128;

  static final RegExp _validCodePattern = RegExp(r'^[A-Za-z0-9_-]{4,128}$');
  static final RegExp _shortAlphanumericPattern = RegExp(
    r'^[A-Za-z0-9]{4,10}$',
  );

  /// Builds the canonical `devakesu-spliqo://join/<code>` deep link.
  static String buildDeepLink(String code) {
    final normalized = code.trim();
    if (!_validCodePattern.hasMatch(normalized)) {
      throw ArgumentError.value(code, 'code', 'Invalid Spliqo invite code.');
    }
    return Uri(
      scheme: scheme,
      host: host,
      pathSegments: [normalized],
    ).toString();
  }

  /// Returns true when [uri] targets Spliqo's join entry point (with or without a code).
  static bool isJoinDeepLink(Uri uri) {
    final normalizedScheme = uri.scheme.toLowerCase();
    final normalizedHost = uri.host.toLowerCase();
    if (normalizedScheme == scheme) {
      if (normalizedHost == host) {
        return uri.pathSegments.length <= 1;
      }
      if (normalizedHost.isEmpty &&
          uri.pathSegments.isNotEmpty &&
          uri.pathSegments.first == host &&
          uri.pathSegments.length <= 2) {
        return true;
      }
      return false;
    }
    if (normalizedScheme == 'https' &&
        normalizedHost == legacyHttpsHost &&
        uri.pathSegments.isNotEmpty &&
        uri.pathSegments.first == host &&
        uri.pathSegments.length <= 2) {
      return true;
    }
    return false;
  }

  /// Extracts a validated invite code/token from an allowlisted Spliqo [uri].
  ///
  /// Returns `null` if the URI scheme, host, path structure, or code fails validation.
  static String? extractCodeFromUri(Uri uri) {
    if (!isJoinDeepLink(uri)) {
      return null;
    }

    final normalizedScheme = uri.scheme.toLowerCase();
    final normalizedHost = uri.host.toLowerCase();
    String? candidate;

    if (normalizedScheme == scheme && normalizedHost == host) {
      if (uri.pathSegments.length == 1) {
        candidate = uri.pathSegments.first;
      } else if (uri.pathSegments.isEmpty) {
        candidate = uri.queryParameters['code'] ?? uri.queryParameters['token'];
      }
    } else if (uri.pathSegments.length == 2 && uri.pathSegments.first == host) {
      candidate = uri.pathSegments[1];
    }

    if (candidate == null) {
      return null;
    }
    final trimmed = candidate.trim();
    return _validCodePattern.hasMatch(trimmed) ? trimmed : null;
  }

  /// Extracts a validated invite code from a scanned QR payload or pasted link.
  ///
  /// Rejects non-Spliqo URLs/schemes so scanning arbitrary QR codes never fills garbage.
  static String? extractCodeFromQr(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme) {
      return null;
    }
    return extractCodeFromUri(uri);
  }

  /// Extracts a validated invite code from manual input, pasted link, or QR text.
  ///
  /// Preserves case for long cryptographic URL-safe tokens while allowing
  /// human-typed short room codes.
  static String? extractCode(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    if (trimmed.contains('://')) {
      return extractCodeFromQr(trimmed);
    }
    return _validCodePattern.hasMatch(trimmed) ? trimmed : null;
  }

  /// Normalizes a user-entered or scanned code right before sending to the Backend.
  ///
  /// Preserves exact casing for base64url invite tokens (which are case-sensitive).
  static String? normalizeForSubmit(String raw) {
    final extracted = extractCode(raw);
    if (extracted == null) {
      return null;
    }
    if (_shortAlphanumericPattern.hasMatch(extracted)) {
      return extracted.toUpperCase();
    }
    return extracted;
  }
}
