import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:spliqo/core/errors/failures.dart';
import 'package:spliqo/core/logging/pii_scrubber.dart';
import 'package:spliqo/core/storage/secure_storage_service.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/payment_assist_service.dart';
import 'package:spliqo/data/datasources/api_client.dart';
import 'package:spliqo/data/repositories/payment_repository.dart';
import 'package:spliqo/data/repositories/session_repository.dart';
import 'package:spliqo/domain/models/payout_profile.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/payout_profile_provider.dart';
import 'package:spliqo/state/session_providers.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakeAuthNotifier extends AuthNotifier {
  new(this._initial);

  final AppAuthState _initial;

  @override
  AppAuthState build() => _initial;

  void setUser(UserModel? user) {
    state = AppAuthState(
      user: user,
      authToken: user == null ? null : 'tok-${user.id}',
    );
  }
}

class _FakePaymentRepository extends PaymentRepository {
  new(this._profile) : super(apiClient: ApiClient(baseUrl: 'http://unused'));

  final PayoutProfileModel _profile;

  @override
  Future<PayoutProfileModel> getPayoutProfile() async => _profile;
}

class _FakeSecureStorage extends SecureStorageService {
  final Map<String, String> _store = <String, String>{};

  @override
  Future<void> write({required String key, required String value}) async {
    _store[key] = value;
  }

  @override
  Future<String?> read({required String key}) async => _store[key];

  @override
  Future<void> delete({required String key}) async {
    _store.remove(key);
  }
}

class _MockHttpClient extends http.BaseClient {
  new(this._handler);

  final Future<http.Response> Function(http.BaseRequest request) _handler;
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _handler(request);
    return http.StreamedResponse(
      Stream<List<int>>.fromIterable([utf8.encode(response.body)]),
      response.statusCode,
      headers: response.headers,
      request: request,
    );
  }

  @override
  void close() {
    closed = true;
    super.close();
  }
}

class _FailingSupabaseClient extends Fake implements SupabaseClient {
  new(this._error);

  final Exception _error;

  @override
  PostgrestFilterBuilder<T> rpc<T>(
    String fn, {
    Map<String, dynamic>? params,
    dynamic get = false,
  }) {
    throw _error;
  }

  @override
  SupabaseQueryBuilder from(String table) {
    throw _error;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CurrencyFormatter pure integer formatting', () {
    test('formats zero, small paise, Indian grouping, and negatives', () {
      expect(CurrencyFormatter.formatPaise(0), '₹0.00');
      expect(CurrencyFormatter.formatPaise(5), '₹0.05');
      expect(CurrencyFormatter.formatPaise(50), '₹0.50');
      expect(CurrencyFormatter.formatPaise(100), '₹1.00');
      expect(CurrencyFormatter.formatPaise(42650), '₹426.50');
      expect(CurrencyFormatter.formatPaise(100000), '₹1,000.00');
      expect(CurrencyFormatter.formatPaise(123456), '₹1,234.56');
      expect(CurrencyFormatter.formatPaise(10000000), '₹1,00,000.00');
      expect(CurrencyFormatter.formatPaise(1234567890), '₹1,23,45,678.90');
      expect(CurrencyFormatter.formatPaise(-5), '-₹0.05');
      expect(CurrencyFormatter.formatPaise(-123456), '-₹1,234.56');
    });

    test('preserves Estimated vs Final stage labels', () {
      expect(
        CurrencyFormatter.formatWithStage(42650, isFinal: false),
        '₹426.50 (Estimated)',
      );
      expect(
        CurrencyFormatter.formatWithStage(42650, isFinal: true),
        '₹426.50 (Final)',
      );
    });
  });

  group('PayoutProfileNotifier cross-account cache isolation', () {
    test(
      'clears cached profile immediately when user switches or signs out',
      () async {
        final authNotifier = _FakeAuthNotifier(
          const AppAuthState(
            user: UserModel(id: 'user-a', displayName: 'Alice'),
            authToken: 'tok-user-a',
          ),
        );
        final fakeRepo = _FakePaymentRepository(
          const PayoutProfileModel(
            phoneNumber: '+919876543210',
            maskedPhoneNumber: '+91••••••3210',
            upiIds: <String>['alice@okicici'],
          ),
        );

        final container = ProviderContainer(
          overrides: [
            authNotifierProvider.overrideWith(() => authNotifier),
            paymentRepositoryProvider.overrideWithValue(fakeRepo),
          ],
        );
        addTearDown(container.dispose);

        final sub = container.listen(payoutProfileProvider, (_, _) {});
        addTearDown(sub.close);

        final loaded = await container
            .read(payoutProfileProvider.notifier)
            .loadProfile();
        expect(loaded?.upiIds, <String>['alice@okicici']);
        expect(
          container.read(payoutProfileProvider).profile?.phoneNumber,
          '+919876543210',
        );

        // Switching user wipes cached confidential profile immediately.
        authNotifier.setUser(const UserModel(id: 'user-b', displayName: 'Bob'));
        expect(container.read(payoutProfileProvider).profile, isNull);

        await container.read(payoutProfileProvider.notifier).loadProfile();
        expect(container.read(payoutProfileProvider).profile, isNotNull);

        // Signing out also clears cached profile immediately.
        authNotifier.setUser(null);
        expect(container.read(payoutProfileProvider).profile, isNull);
      },
    );
  });

  group('PaymentAssistService defensive PII scrubbing', () {
    test(
      'scrubs email, phone, and UPI VPA before invoking native channel',
      () async {
        Map<Object?, Object?>? capturedArgs;
        const channel = MethodChannel('com.devakesu.apps.spliqo/test_payment');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              if (call.method == 'showPaymentNotification') {
                capturedArgs = call.arguments as Map<Object?, Object?>?;
                return true;
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
        });

        final service = PaymentAssistService(
          secureStorage: _FakeSecureStorage(),
          channel: channel,
        );

        final posted = await service.showPaymentNotification(
          sessionId: 'sess-123',
          headerLabel: 'PAY TO alice@okhdfcbank • 9876543210',
          formattedAmount: '₹426.50',
          subtitle: 'Contact bob@example.com or +91 9123456789',
        );

        expect(posted, isTrue);
        expect(capturedArgs, isNotNull);
        final header = capturedArgs!['headerLabel']! as String;
        final subtitle = capturedArgs!['subtitle']! as String;
        expect(header, isNot(contains('alice@okhdfcbank')));
        expect(header, isNot(contains('9876543210')));
        expect(header, contains(PiiScrubber.redacted));
        expect(subtitle, isNot(contains('bob@example.com')));
        expect(subtitle, isNot(contains('9123456789')));
        expect(subtitle, contains(PiiScrubber.redacted));
      },
    );
  });

  group('ApiClient lifecycle and single-flight 401 refresh', () {
    test('close() closes injected http client', () {
      final mockClient = _MockHttpClient((_) async => http.Response('{}', 200));
      final api = ApiClient(
        httpClient: mockClient,
        baseUrl: 'https://api.example.com',
      );

      expect(mockClient.closed, isFalse);
      api.close();
      expect(mockClient.closed, isTrue);
    });

    test('concurrent 401 responses share one refresh and retry once', () async {
      var refreshCalls = 0;
      var currentToken = 'expired-token';
      final authHeadersSeen = <String?>[];
      final refreshCompleter = Completer<String?>();

      final mockClient = _MockHttpClient((request) async {
        final auth = request.headers['Authorization'];
        authHeadersSeen.add(auth);
        if (auth == 'Bearer expired-token') {
          return http.Response(
            jsonEncode({'code': 'unauthorized', 'message': 'Expired'}),
            401,
          );
        }
        return http.Response(jsonEncode({'ok': true}), 200);
      });

      final api = ApiClient(
        httpClient: mockClient,
        baseUrl: 'https://api.example.com',
        tokenProvider: () async => currentToken,
        onTokenExpired: () async {
          refreshCalls++;
          final token = await refreshCompleter.future;
          if (token != null) {
            currentToken = token;
          }
          return token;
        },
      );
      addTearDown(api.close);

      final f1 = api.get('/first');
      final f2 = api.get('/second');

      // Allow both initial 401s to arrive before releasing refresh.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(refreshCalls, 1);
      refreshCompleter.complete('fresh-token');

      final results = await Future.wait([f1, f2]);
      expect(results[0]['ok'], isTrue);
      expect(results[1]['ok'], isTrue);
      expect(refreshCalls, 1);
      expect(authHeadersSeen.where((h) => h == 'Bearer fresh-token').length, 2);
    });

    test(
      'postMultipartFiles uses injected client and retries once on 401',
      () async {
        var calls = 0;
        final mockClient = _MockHttpClient((request) async {
          calls++;
          expect(request, isA<http.MultipartRequest>());
          if (calls == 1) {
            expect(request.headers['Authorization'], 'Bearer old-token');
            return http.Response(
              jsonEncode({'code': 'unauthorized', 'message': 'Expired'}),
              401,
            );
          }
          expect(request.headers['Authorization'], 'Bearer new-token');
          return http.Response(jsonEncode({'session_id': 's1'}), 200);
        });

        final api = ApiClient(
          httpClient: mockClient,
          baseUrl: 'https://api.example.com',
          tokenProvider: () async => 'old-token',
          onTokenExpired: () async => 'new-token',
        );
        addTearDown(api.close);

        final res = await api.postMultipartFiles(
          '/sessions/parse',
          files: const [
            MultipartUploadFile(
              bytes: <int>[1, 2, 3],
              filename: 'receipt.jpg',
              mimeType: 'image/jpeg',
            ),
          ],
        );
        expect(res['session_id'], 's1');
        expect(calls, 2);
      },
    );

    test('401 after refresh throws Failure without looping', () async {
      var calls = 0;
      var refreshCalls = 0;
      final mockClient = _MockHttpClient((_) async {
        calls++;
        return http.Response(
          jsonEncode({'code': 'unauthorized', 'message': 'Still invalid'}),
          401,
        );
      });

      final api = ApiClient(
        httpClient: mockClient,
        baseUrl: 'https://api.example.com',
        tokenProvider: () async => 'old-token',
        onTokenExpired: () async {
          refreshCalls++;
          return 'still-bad-token';
        },
      );
      addTearDown(api.close);

      await expectLater(api.get('/secure'), throwsA(isA<Failure>()));
      expect(refreshCalls, 1);
      expect(calls, 2);
    });
  });

  group('SessionRepository safe error mapping', () {
    SessionRepository makeRepo(Exception error) {
      return SessionRepository(
        apiClient: ApiClient(baseUrl: 'http://unused'),
        supabaseClient: _FailingSupabaseClient(error),
      );
    }

    test('maps known PostgrestException codes to safe messages', () async {
      final cases = <String, String>{
        'P0001': 'Your selection is locked.',
        'P0008': 'You have already finished selecting.',
        'P0009': 'Shared fees are split automatically.',
        '42501': 'You do not have permission for this action.',
      };

      for (final entry in cases.entries) {
        final repo = makeRepo(
          PostgrestException(
            message: 'internal SQL detail ${entry.key}',
            code: entry.key,
          ),
        );
        await expectLater(
          repo.completeMySelection('sess-1'),
          throwsA(
            isA<Failure>()
                .having((f) => f.message, 'message', entry.value)
                .having(
                  (f) => f.message,
                  'no sql leak',
                  isNot(contains('internal SQL')),
                ),
          ),
        );
      }
    });

    test('never leaks raw database messages for unknown codes', () async {
      final repo = makeRepo(
        const PostgrestException(
          message: 'column secret_bidx does not exist on relation foo',
          code: '42703',
        ),
      );
      await expectLater(
        repo.completeMySelection('sess-1'),
        throwsA(
          isA<Failure>()
              .having(
                (f) => f.message,
                'message',
                'Could not complete selection. Please try again.',
              )
              .having(
                (f) => f.message,
                'no raw leak',
                isNot(contains('secret_bidx')),
              ),
        ),
      );
    });
  });
}
