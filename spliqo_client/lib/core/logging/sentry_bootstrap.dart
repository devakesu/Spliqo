import 'dart:async';

import 'package:flutter/foundation.dart' show FlutterError, PlatformDispatcher;
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:spliqo/core/config/app_config.dart';
import 'package:spliqo/core/logging/app_logger.dart';
import 'package:spliqo/core/logging/pii_scrubber.dart';

/// Scrubs PII, headers, request data, and sensitive strings from a [SentryEvent].
SentryEvent? scrubSentryEvent(SentryEvent event, Hint hint) {
  if (event.message?.formatted != null) {
    event.message = SentryMessage(
      PiiScrubber.scrubText(event.message!.formatted),
    );
  }

  final exceptions = event.exceptions;
  if (exceptions != null) {
    for (final ex in exceptions) {
      if (ex.value != null) {
        ex.value = PiiScrubber.scrubText(ex.value!);
      }
    }
  }

  // SECURITY: Retain only opaque user UUID; strip email, username, IP, etc.
  final userId = event.user?.id;
  event.user = (userId != null && userId.isNotEmpty)
      ? SentryUser(id: userId)
      : null;

  final req = event.request;
  if (req != null) {
    event.request = SentryRequest(
      method: req.method,
      url: req.url != null
          ? PiiScrubber.scrubText(req.url!.split('?').first)
          : null,
    );
  }

  final breadcrumbs = event.breadcrumbs;
  if (breadcrumbs != null) {
    event.breadcrumbs = breadcrumbs
        .map((b) => scrubSentryBreadcrumb(b, hint))
        .whereType<Breadcrumb>()
        .toList(growable: false);
  }

  final extra = event.extra;
  if (extra != null) {
    event.extra = PiiScrubber.scrubMap(extra);
  }

  return event;
}

/// Scrubs PII from Sentry [Breadcrumb] payloads.
Breadcrumb? scrubSentryBreadcrumb(Breadcrumb? breadcrumb, Hint hint) {
  final _ = hint;
  if (breadcrumb == null) {
    return null;
  }
  if (breadcrumb.message != null) {
    breadcrumb.message = PiiScrubber.scrubText(breadcrumb.message!);
  }
  final data = breadcrumb.data;
  if (data != null) {
    breadcrumb.data = PiiScrubber.scrubMap(Map<String, Object?>.of(data));
  }
  return breadcrumb;
}

/// Scrubs PII from structured [SentryLog] entries before egress.
SentryLog? scrubSentryLog(SentryLog log, Hint hint) {
  final _ = hint;
  final scrubbedAttrs = <String, SentryAttribute>{};
  for (final entry in log.attributes.entries) {
    if (PiiScrubber.isSensitiveKey(entry.key)) {
      scrubbedAttrs[entry.key] = SentryAttribute.string(PiiScrubber.redacted);
    } else if (entry.value.value is String) {
      scrubbedAttrs[entry.key] = SentryAttribute.string(
        PiiScrubber.scrubText(entry.value.value as String),
      );
    } else {
      scrubbedAttrs[entry.key] = entry.value;
    }
  }
  return SentryLog(
    timestamp: log.timestamp,
    traceId: log.traceId,
    spanId: log.spanId,
    level: log.level,
    body: PiiScrubber.scrubText(log.body),
    attributes: scrubbedAttrs,
    severityNumber: log.severityNumber,
  );
}

/// Bootstraps Sentry error, trace, and log capture with strict zero-PII settings.
///
/// Falls back cleanly to running [appRunner] directly when `SENTRY_DSN` is unset
/// (for example in widget tests or DSN-less local runs).
Future<void> runWithSentry(
  FutureOr<void> Function() appRunner, {
  AppConfig config = AppConfig.current,
}) async {
  FlutterError.onError = (details) {
    AppLogger.recordError(
      details.exception,
      details.stack,
      context: 'flutter_error',
      extras: <String, Object?>{
        if (details.library != null) 'library': details.library,
      },
    );
  };

  PlatformDispatcher.instance.onError = (error, stack) {
    AppLogger.recordError(
      error,
      stack,
      context: 'platform_dispatcher',
      level: SentryLevel.fatal,
    );
    return true;
  };

  if (config.sentryDsn.isEmpty) {
    await appRunner();
    return;
  }

  await SentryFlutter.init(
    (options) {
      options
        ..dsn = config.sentryDsn
        ..environment = config.environment
        ..release = 'spliqo-client@${config.appVersion}'
        // SECURITY (STANDARDS.md §§12.1, 15.2.6, 18.5):
        // Never capture screenshots, view hierarchies, or default PII (UPI IDs, receipts).
        ..sendDefaultPii = false
        ..attachScreenshot = false
        ..attachViewHierarchy = false
        ..tracesSampleRate = config.isProduction ? 0.1 : 1.0
        ..beforeSend = scrubSentryEvent
        ..beforeBreadcrumb = scrubSentryBreadcrumb
        ..beforeSendLog = scrubSentryLog;
    },
    appRunner: () async {
      await appRunner();
    },
  );
}
