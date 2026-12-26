import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:spliqo/core/errors/failures.dart';
import 'package:spliqo/core/logging/pii_scrubber.dart';

/// Centralized privacy-safe logger & Sentry facade for the Spliqo Flutter client.
///
/// SECURITY (STANDARDS.md §§15.2.6, 18.5):
/// - All messages and attributes pass through [PiiScrubber] before emission.
/// - Console logging is strictly gated on [kDebugMode] (never in release builds).
/// - Expected 4xx domain [Failure]s are recorded as warnings/breadcrumbs rather
///   than crash issues.
abstract final class AppLogger {
  static const String _loggerName = 'spliqo';

  static Map<String, SentryAttribute> _toSentryAttributes(
    Map<String, Object?> scrubbed,
  ) {
    final result = <String, SentryAttribute>{};
    for (final entry in scrubbed.entries) {
      final val = entry.value;
      if (val is bool) {
        result[entry.key] = SentryAttribute.bool(val);
      } else if (val is int) {
        result[entry.key] = SentryAttribute.int(val);
      } else if (val is double) {
        result[entry.key] = SentryAttribute.double(val);
      } else if (val != null) {
        result[entry.key] = SentryAttribute.string(val.toString());
      }
    }
    return result;
  }

  static void _emitConsole(
    String level,
    String message, {
    Object? error,
    StackTrace? stackTrace,
  }) {
    if (!kDebugMode) {
      return;
    }
    developer.log(
      '[$level] $message',
      name: _loggerName,
      error: error != null ? PiiScrubber.scrubText(error.toString()) : null,
      stackTrace: stackTrace,
    );
  }

  static void debug(
    String message, {
    Map<String, Object?> attributes = const <String, Object?>{},
  }) {
    final cleanMsg = PiiScrubber.scrubText(message);
    _emitConsole('DEBUG', cleanMsg);
    if (Sentry.isEnabled && attributes.isNotEmpty) {
      Sentry.logger.debug(
        cleanMsg,
        attributes: _toSentryAttributes(PiiScrubber.scrubMap(attributes)),
      );
    }
  }

  static void info(
    String message, {
    Map<String, Object?> attributes = const <String, Object?>{},
  }) {
    final cleanMsg = PiiScrubber.scrubText(message);
    final scrubbed = PiiScrubber.scrubMap(attributes);
    _emitConsole('INFO', cleanMsg);
    if (Sentry.isEnabled) {
      Sentry.logger.info(cleanMsg, attributes: _toSentryAttributes(scrubbed));
    }
  }

  static void warning(
    String message, {
    Map<String, Object?> attributes = const <String, Object?>{},
  }) {
    final cleanMsg = PiiScrubber.scrubText(message);
    final scrubbed = PiiScrubber.scrubMap(attributes);
    _emitConsole('WARN', cleanMsg);
    if (Sentry.isEnabled) {
      Sentry.logger.warn(cleanMsg, attributes: _toSentryAttributes(scrubbed));
      unawaited(
        Sentry.addBreadcrumb(
          Breadcrumb(
            message: cleanMsg,
            level: SentryLevel.warning,
            data: scrubbed,
          ),
        ),
      );
    }
  }

  static void error(
    String message, {
    Map<String, Object?> attributes = const <String, Object?>{},
    Object? error,
    StackTrace? stackTrace,
  }) {
    final cleanMsg = PiiScrubber.scrubText(message);
    final scrubbed = PiiScrubber.scrubMap(attributes);
    _emitConsole('ERROR', cleanMsg, error: error, stackTrace: stackTrace);
    if (Sentry.isEnabled) {
      Sentry.logger.error(cleanMsg, attributes: _toSentryAttributes(scrubbed));
    }
  }

  static void fatal(
    String message, {
    Map<String, Object?> attributes = const <String, Object?>{},
    Object? error,
    StackTrace? stackTrace,
  }) {
    final cleanMsg = PiiScrubber.scrubText(message);
    final scrubbed = PiiScrubber.scrubMap(attributes);
    _emitConsole('FATAL', cleanMsg, error: error, stackTrace: stackTrace);
    if (Sentry.isEnabled) {
      Sentry.logger.fatal(cleanMsg, attributes: _toSentryAttributes(scrubbed));
    }
  }

  /// Adds a privacy-scrubbed navigation or lifecycle breadcrumb.
  static void addBreadcrumb(
    String message, {
    String category = 'app',
    SentryLevel level = SentryLevel.info,
    Map<String, Object?> data = const <String, Object?>{},
  }) {
    if (!Sentry.isEnabled) {
      return;
    }
    unawaited(
      Sentry.addBreadcrumb(
        Breadcrumb(
          message: PiiScrubber.scrubText(message),
          category: category,
          level: level,
          data: PiiScrubber.scrubMap(data),
        ),
      ),
    );
  }

  /// Sets only the opaque user UUID on Sentry scope; clears when null.
  static void setUser(String? userId) {
    if (!Sentry.isEnabled) {
      return;
    }
    unawaited(
      Future<void>.value(
        Sentry.configureScope((scope) async {
          if (userId == null || userId.isEmpty) {
            await scope.setUser(null);
            return;
          }
          await scope.setUser(SentryUser(id: userId));
        }),
      ),
    );
  }

  static bool _isExpectedClientFailure(Object error) {
    if (error is! Failure) {
      return false;
    }
    const nonCrashCodes = <String>{
      'validation_error',
      'unauthorized',
      'forbidden',
      'not_found',
      'conflict',
      'unresolved_items',
      'reconciliation_failed',
      'selection_locked',
      'rate_limit_exceeded',
      'illegal_status_transition',
      'cannot_reopen_settlement_in_progress',
    };
    return nonCrashCodes.contains(error.code);
  }

  /// Records an exception centrally with PII scrubbing and noise filtering.
  static void recordError(
    Object error,
    StackTrace? stackTrace, {
    String? context,
    Map<String, Object?> extras = const <String, Object?>{},
    SentryLevel level = SentryLevel.error,
  }) {
    final cleanContext = context != null
        ? PiiScrubber.scrubText(context)
        : null;
    final scrubbedExtras = PiiScrubber.scrubMap(extras);
    final shouldCaptureAsIssue = !_isExpectedClientFailure(error);

    _emitConsole(
      shouldCaptureAsIssue ? 'ERROR' : 'WARN',
      cleanContext ?? 'Captured exception',
      error: error,
      stackTrace: stackTrace,
    );

    if (!Sentry.isEnabled) {
      return;
    }

    if (!shouldCaptureAsIssue) {
      addBreadcrumb(
        cleanContext ?? 'Handled failure',
        category: 'domain',
        level: SentryLevel.warning,
        data: <String, Object?>{
          ...scrubbedExtras,
          if (error is Failure) 'code': error.code,
        },
      );
      return;
    }

    unawaited(
      Sentry.captureException(
        error,
        stackTrace: stackTrace,
        withScope: (scope) async {
          scope.level = level;
          if (cleanContext != null) {
            await scope.setTag('context', cleanContext);
          }
          if (scrubbedExtras.isNotEmpty) {
            await scope.setContexts('details', scrubbedExtras);
          }
        },
      ),
    );
  }
}
