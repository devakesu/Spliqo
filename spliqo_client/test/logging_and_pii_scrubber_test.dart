import 'package:flutter_test/flutter_test.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:spliqo/core/errors/failures.dart';
import 'package:spliqo/core/logging/app_logger.dart';
import 'package:spliqo/core/logging/pii_scrubber.dart';
import 'package:spliqo/core/logging/sentry_bootstrap.dart';

void main() {
  group('PiiScrubber', () {
    test(
      'redacts JWTs, bearer tokens, UPI handles, emails, phones, and URLs',
      () {
        const jwt = 'eyJhbGciOiJFUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3OCJ9.sigpart1234';
        const raw =
            'Bearer $jwt postgres://api:superpass@db.internal:5432/db '
            'upi://pay?pa=alice@okaxis&am=100.00 '
            'vpa=bob@ybl email=carol@example.com '
            'phone=+919876543210 alt=9123456789 '
            'https://storage.local/obj?token=tok123&sig=sig456';

        final scrubbed = PiiScrubber.scrubText(raw);

        expect(scrubbed, isNot(contains(jwt)));
        expect(scrubbed, isNot(contains('superpass')));
        expect(scrubbed, isNot(contains('alice@okaxis')));
        expect(scrubbed, isNot(contains('bob@ybl')));
        expect(scrubbed, isNot(contains('carol@example.com')));
        expect(scrubbed, isNot(contains('9876543210')));
        expect(scrubbed, isNot(contains('9123456789')));
        expect(scrubbed, isNot(contains('tok123')));
        expect(scrubbed, isNot(contains('sig456')));
        expect(scrubbed, contains(PiiScrubber.redacted));
      },
    );

    test('redacts sensitive map keys recursively', () {
      final scrubbed = PiiScrubber.scrubMap(<String, Object?>{
        'session_id': '11111111-1111-1111-1111-111111111111',
        'authorization': 'Bearer abcdef123456',
        'upi_id': 'host@okicici',
        'phone_number': '9876543210',
        'payout_method': 'upi_id',
        'nested': <String, Object?>{
          'email': 'u@example.com',
          'note': 'call 9876543210',
          'count': 2,
        },
      });

      expect(scrubbed['session_id'], '11111111-1111-1111-1111-111111111111');
      expect(scrubbed['authorization'], PiiScrubber.redacted);
      expect(scrubbed['upi_id'], PiiScrubber.redacted);
      expect(scrubbed['phone_number'], PiiScrubber.redacted);
      expect(scrubbed['payout_method'], PiiScrubber.redacted);
      final nested = scrubbed['nested']! as Map<String, Object?>;
      expect(nested['email'], PiiScrubber.redacted);
      expect(nested['note'], isNot(contains('9876543210')));
      expect(nested['count'], 2);
    });
  });

  group('Sentry scrubbers', () {
    test(
      'scrubSentryEvent strips PII, headers, cookies, and query strings',
      () {
        final event = SentryEvent(
          message: SentryMessage('Error for bob@okaxis 9876543210'),
          user: SentryUser(
            id: 'opaque-user-id',
            email: 'bob@example.com',
            username: 'bob',
            ipAddress: '1.2.3.4',
          ),
          request: SentryRequest(
            method: 'POST',
            url: 'https://api.spliqo.app/v1/sessions?token=secret123',
            headers: const <String, String>{'Authorization': 'Bearer secret'},
          ),
          extra: const <String, Object?>{
            'receipt_image': 'rawdata',
            'ok': true,
          },
        );

        final cleaned = scrubSentryEvent(event, Hint())!;

        expect(cleaned.user?.id, 'opaque-user-id');
        expect(cleaned.user?.email, isNull);
        expect(cleaned.user?.username, isNull);
        expect(cleaned.user?.ipAddress, isNull);
        expect(cleaned.request?.url, isNot(contains('secret123')));
        expect(cleaned.request?.headers, isEmpty);
        expect(cleaned.extra?['receipt_image'], PiiScrubber.redacted);
        expect(cleaned.extra?['ok'], isTrue);
        expect(cleaned.message?.formatted, isNot(contains('bob@okaxis')));
        expect(cleaned.message?.formatted, isNot(contains('9876543210')));
      },
    );

    test(
      'scrubSentryBreadcrumb and scrubSentryLog redact sensitive fields',
      () {
        final crumb = scrubSentryBreadcrumb(
          Breadcrumb(
            message: 'sent to alice@ybl',
            data: const <String, Object?>{'upi': 'a@okaxis', 'step': 1},
          ),
          Hint(),
        )!;
        expect(crumb.message, isNot(contains('alice@ybl')));
        expect(crumb.data?['upi'], PiiScrubber.redacted);
        expect(crumb.data?['step'], 1);

        final log = scrubSentryLog(
          SentryLog(
            timestamp: DateTime.utc(2026),
            traceId: const SentryId.empty(),
            level: SentryLogLevel.warn,
            body: 'rejected for 9876543210',
            attributes: <String, SentryAttribute>{
              'phone_number': SentryAttribute.string('9876543210'),
              'route': SentryAttribute.string('/v1/sessions'),
            },
          ),
          Hint(),
        )!;
        expect(log.body, isNot(contains('9876543210')));
        expect(log.attributes['phone_number']?.value, PiiScrubber.redacted);
        expect(log.attributes['route']?.value, '/v1/sessions');
      },
    );
  });

  group('AppLogger', () {
    test('handles calls safely when Sentry is not initialized', () {
      expect(() {
        AppLogger.debug('debug alice@okaxis');
        AppLogger.info('info', attributes: <String, Object?>{'k': 'v'});
        AppLogger.warning('warn 9876543210');
        AppLogger.error('err');
        AppLogger.fatal('fatal');
        AppLogger.setUser('user-uuid');
        AppLogger.setUser(null);
        AppLogger.recordError(
          const Failure(code: 'validation_error', message: 'bad input'),
          StackTrace.current,
          context: 'test',
        );
      }, returnsNormally);
    });
  });
}
