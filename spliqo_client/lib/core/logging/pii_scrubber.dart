/// Pure-Dart PII & secret scrubber mirroring backend `app/core/infra/logging.dart`.
///
/// SECURITY (STANDARDS.md §§15.2.6, 18.5):
/// Never allow auth tokens, UPI IDs, phone numbers, emails, receipt contents,
/// or signed URL credentials to reach console logs or Sentry payloads.
abstract final class PiiScrubber {
  static const String redacted = '[REDACTED]';
  static const int _maxDepth = 6;
  static const int _maxStringLen = 1024;

  static final RegExp _jwtRe = RegExp(
    r'\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b',
  );
  static final RegExp _bearerRe = RegExp(
    r'\bBearer\s+[A-Za-z0-9._~+/=-]{8,}',
    caseSensitive: false,
  );
  static final RegExp _uriCredsRe = RegExp(
    r'\b(postgres(?:ql)?|rediss?|https?)://[^/\s:@]+:[^/\s@]+@',
    caseSensitive: false,
  );
  static final RegExp _upiUriRe = RegExp(
    r'''\bupi://[^\s"']+''',
    caseSensitive: false,
  );
  static final RegExp _querySecretRe = RegExp(
    r'''([?&](?:token|access_token|refresh_token|apikey|api_key|sig|signature|key|dsn)=)[^&\s"']+''',
    caseSensitive: false,
  );
  static final RegExp _upiOrEmailRe = RegExp(
    r'\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\b',
  );
  static final RegExp _indianPhoneRe = RegExp(
    r'(?<!\d)(?:\+91[\s-]?)?[6-9]\d{9}(?!\d)',
  );

  static const List<String> _sensitiveKeyTokens = <String>[
    'authorization',
    'cookie',
    'token',
    'secret',
    'password',
    'passwd',
    'api_key',
    'apikey',
    'upi',
    'vpa',
    'phone',
    'mobile',
    'email',
    'receipt',
    'image',
    'body',
    'payload',
    'dsn',
    'credential',
    'private_key',
    'payout',
    'bidx',
  ];

  static bool isSensitiveKey(String key) {
    final lowered = key.toLowerCase();
    for (final token in _sensitiveKeyTokens) {
      if (lowered.contains(token)) {
        return true;
      }
    }
    return false;
  }

  /// Redacts secrets, tokens, UPI handles, emails, phone numbers, and URIs.
  static String scrubText(String input) {
    if (input.isEmpty) {
      return input;
    }
    var text = input.length > _maxStringLen
        ? input.substring(0, _maxStringLen)
        : input;
    text = text.replaceAllMapped(
      _uriCredsRe,
      (m) => '${m.group(1)}://$redacted@',
    );
    text = text.replaceAll(_jwtRe, redacted);
    text = text.replaceAll(_bearerRe, 'Bearer $redacted');
    text = text.replaceAll(_upiUriRe, 'upi://$redacted');
    text = text.replaceAllMapped(
      _querySecretRe,
      (m) => '${m.group(1)}$redacted',
    );
    text = text.replaceAll(_upiOrEmailRe, redacted);
    text = text.replaceAll(_indianPhoneRe, redacted);
    return text;
  }

  /// Recursively scrubs a map of arbitrary diagnostic attributes.
  static Map<String, Object?> scrubMap(
    Map<String, Object?> input, {
    int depth = 0,
  }) {
    if (depth >= _maxDepth) {
      return const <String, Object?>{'_truncated': redacted};
    }
    final cleaned = <String, Object?>{};
    for (final entry in input.entries) {
      if (isSensitiveKey(entry.key)) {
        cleaned[entry.key] = redacted;
      } else {
        cleaned[entry.key] = scrubValue(entry.value, depth: depth);
      }
    }
    return cleaned;
  }

  /// Recursively scrubs strings, lists, and maps up to a bounded depth.
  static Object? scrubValue(Object? value, {int depth = 0}) {
    if (depth >= _maxDepth) {
      return redacted;
    }
    if (value == null || value is num || value is bool) {
      return value;
    }
    if (value is String) {
      return scrubText(value);
    }
    if (value is Map<Object?, Object?>) {
      final normalized = <String, Object?>{
        for (final entry in value.entries) entry.key.toString(): entry.value,
      };
      return scrubMap(normalized, depth: depth + 1);
    }
    if (value is Iterable<Object?>) {
      return value
          .map((item) => scrubValue(item, depth: depth + 1))
          .toList(growable: false);
    }
    return scrubText(value.toString());
  }
}
