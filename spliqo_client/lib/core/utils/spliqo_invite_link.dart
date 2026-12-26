import 'package:spliqo/core/utils/session_terminology.dart';
import 'package:spliqo/domain/models/session.dart';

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
  static const int minTokenLength = 16;
  static const int maxCodeLength = 128;

  static final RegExp _validCodePattern = RegExp(r'^[A-Za-z0-9_-]{4,128}$');
  static final RegExp _embeddedLinkPattern = RegExp(
    r'(?:devakesu-spliqo://join/[A-Za-z0-9_-]{4,128}|https://spliqo\.app/join/[A-Za-z0-9_-]{4,128})',
    caseSensitive: false,
  );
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

  /// Builds the human-readable share message for a Spliqo split invite.
  static String buildShareMessage({
    required String hostName,
    required String sessionTitle,
    required String inviteUrl,
    SessionCategory category = SessionCategory.food,
  }) {
    final cleanHost = hostName.trim().isEmpty ? 'Host' : hostName.trim();
    final cleanTitle = sessionTitle.trim().isEmpty
        ? 'Split'
        : sessionTitle.trim();
    final hint = SessionTerminology(category).inviteShareHint;
    return '$cleanHost invites you to join the split "$cleanTitle" on Spliqo!\n'
        '$hint\n\n'
        'Join here: $inviteUrl';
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

  /// Extracts a validated invite code/token from a pasted share message or raw link.
  ///
  /// Useful when a user pastes the full message from WhatsApp/Messages
  /// (`Join our split ... Link: devakesu-spliqo://join/<token>`).
  static String? extractCodeFromText(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    final direct = extractCodeFromQr(trimmed);
    if (direct != null) {
      return direct;
    }
    final match = _embeddedLinkPattern.firstMatch(trimmed);
    if (match != null) {
      return extractCodeFromQr(match.group(0)!);
    }
    return null;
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

  static const String subscriptionJoinHost = 'sub-join';
  static final RegExp _embeddedSubLinkPattern = RegExp(
    'devakesu-spliqo://sub-join/[A-Za-z0-9_-]{4,128}',
    caseSensitive: false,
  );

  /// Extracts a validated subscription token from a full share message or URL.
  static String? extractSubscriptionTokenFromText(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    final direct = extractSubscriptionToken(trimmed);
    if (direct != null && trimmed.contains('://')) {
      return direct;
    }
    final match = _embeddedSubLinkPattern.firstMatch(trimmed);
    if (match != null) {
      return extractSubscriptionToken(match.group(0)!);
    }
    return null;
  }

  /// Builds the canonical `devakesu-spliqo://sub-join/<code>` deep link.
  static String buildSubscriptionDeepLink(String token) {
    final normalized = token.trim();
    if (!_validCodePattern.hasMatch(normalized)) {
      throw ArgumentError.value(token, 'token', 'Invalid subscription token.');
    }
    return Uri(
      scheme: scheme,
      host: subscriptionJoinHost,
      pathSegments: [normalized],
    ).toString();
  }

  /// Builds the shareable WhatsApp/Messages invite text for a recurring subscription.
  static String buildSubscriptionShareMessage({
    required String hostName,
    required String title,
    required String inviteUrl,
  }) {
    final cleanHost = hostName.trim().isEmpty ? 'Host' : hostName.trim();
    final cleanTitle = title.trim().isEmpty ? 'Subscription' : title.trim();
    return '$cleanHost invited you to join "$cleanTitle" on Spliqo!\n'
        'Track recurring cycles and pay exact shares with zero math.\n\n'
        'Join here: $inviteUrl';
  }

  /// Returns true when [uri] targets Spliqo's recurring subscription join route.
  static bool isSubscriptionJoinDeepLink(Uri uri) {
    return uri.scheme.toLowerCase() == scheme &&
        uri.host.toLowerCase() == subscriptionJoinHost &&
        uri.pathSegments.length <= 1;
  }

  /// Extracts a validated subscription invite token from a deep link URI.
  static String? extractSubscriptionTokenFromUri(Uri uri) {
    if (!isSubscriptionJoinDeepLink(uri)) {
      return null;
    }
    final candidate = uri.pathSegments.length == 1
        ? uri.pathSegments.first
        : (uri.queryParameters['token'] ?? uri.queryParameters['code']);
    if (candidate == null) {
      return null;
    }
    final trimmed = candidate.trim();
    return _validCodePattern.hasMatch(trimmed) ? trimmed : null;
  }

  /// Extracts a validated subscription invite token from QR data, link, or raw input.
  static String? extractSubscriptionToken(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    final uri = Uri.tryParse(trimmed);
    if (uri != null && uri.hasScheme) {
      return extractSubscriptionTokenFromUri(uri);
    }
    return _validCodePattern.hasMatch(trimmed) ? trimmed : null;
  }

  static const String eventJoinHost = 'event-join';
  static final RegExp _embeddedEventLinkPattern = RegExp(
    'devakesu-spliqo://event-join/[A-Za-z0-9_-]{4,128}',
    caseSensitive: false,
  );

  /// Builds the canonical `devakesu-spliqo://event-join/<token>` deep link.
  static String buildEventDeepLink(String token) {
    final normalized = token.trim();
    if (!_validCodePattern.hasMatch(normalized)) {
      throw ArgumentError.value(token, 'token', 'Invalid event token.');
    }
    return Uri(
      scheme: scheme,
      host: eventJoinHost,
      pathSegments: [normalized],
    ).toString();
  }

  /// Builds the shareable WhatsApp/Messages invite text for a Multi-Expense Event.
  static String buildEventShareMessage({
    required String hostName,
    required String title,
    required String inviteUrl,
  }) {
    final cleanHost = hostName.trim().isEmpty ? 'Host' : hostName.trim();
    final cleanTitle = title.trim().isEmpty ? 'Event' : title.trim();
    return '$cleanHost invited you to join "$cleanTitle" on Spliqo!\n'
        'Add shared expenses and settle up with minimum UPI transfers.\n\n'
        'Join here: $inviteUrl';
  }

  /// Returns true when [uri] targets Spliqo's event join route.
  static bool isEventJoinDeepLink(Uri uri) {
    return uri.scheme.toLowerCase() == scheme &&
        uri.host.toLowerCase() == eventJoinHost &&
        uri.pathSegments.length <= 1;
  }

  /// Extracts a validated event invite token from a deep link URI.
  static String? extractEventTokenFromUri(Uri uri) {
    if (!isEventJoinDeepLink(uri)) {
      return null;
    }
    final candidate = uri.pathSegments.length == 1
        ? uri.pathSegments.first
        : (uri.queryParameters['token'] ?? uri.queryParameters['code']);
    if (candidate == null) {
      return null;
    }
    final trimmed = candidate.trim();
    return _validCodePattern.hasMatch(trimmed) ? trimmed : null;
  }

  /// Extracts a validated event invite token from QR data, link, or raw input.
  static String? extractEventToken(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    final uri = Uri.tryParse(trimmed);
    if (uri != null && uri.hasScheme) {
      return extractEventTokenFromUri(uri);
    }
    return _validCodePattern.hasMatch(trimmed) ? trimmed : null;
  }

  /// Extracts a validated event invite token from a pasted share message or URL.
  static String? extractEventTokenFromText(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    final direct = extractEventToken(trimmed);
    if (direct != null && trimmed.contains('://')) {
      return direct;
    }
    final match = _embeddedEventLinkPattern.firstMatch(trimmed);
    if (match != null) {
      return extractEventToken(match.group(0)!);
    }
    return null;
  }
}
