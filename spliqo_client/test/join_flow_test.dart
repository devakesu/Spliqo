import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/storage/secure_storage_service.dart';
import 'package:spliqo/data/datasources/api_client.dart';
import 'package:spliqo/presentation/screens/join_screen.dart';
import 'package:spliqo/presentation/widgets/join_room_sheet.dart';
import 'package:spliqo/presentation/widgets/name_prompt_sheet.dart';
import 'package:spliqo/state/session_providers.dart';

import 'flow_test.dart';
import 'secure_storage_test.dart';

class FakeApiClient implements ApiClient {
  String? lastPath;
  Map<String, dynamic>? lastBody;
  Map<String, dynamic> response = {
    'id': 'part-123',
    'session_id': 'sess-joined-456',
    'user_id': 'user-123',
    'role': 'participant',
    'display_name': 'Guest User',
  };

  @override
  Future<Map<String, dynamic>> post(
    String path, {
    Map<String, dynamic>? body,
    String? idempotencyKey,
  }) async {
    lastPath = path;
    lastBody = body;
    return response;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeSessionRoomNotifier extends SessionRoomNotifier {
  new(super.sessionId);

  @override
  SessionRoomState build() => const SessionRoomState();
}

void main() {
  group('Join Flow & Deep Linking Widget Tests', () {
    late FakeFlutterSecureStorage fakeStorage;
    late SecureStorageService secureStorageService;
    late FakeApiClient fakeApiClient;
    late FakeSessionRepository fakeSessionRepo;

    setUp(() {
      fakeStorage = FakeFlutterSecureStorage();
      secureStorageService = SecureStorageService(storage: fakeStorage);
      fakeApiClient = FakeApiClient();
      fakeSessionRepo = FakeSessionRepository();
    });

    testWidgets(
      'JoinScreen renders deep link invitation view when token provided',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureStorageServiceProvider.overrideWithValue(
                secureStorageService,
              ),
              apiClientProvider.overrideWithValue(fakeApiClient),
              sessionRepositoryProvider.overrideWithValue(fakeSessionRepo),
              sessionRoomProvider(
                'sess-joined-456',
              ).overrideWith(() => FakeSessionRoomNotifier('sess-joined-456')),
            ],
            child: const MaterialApp(home: JoinScreen(initialToken: 'SPL7X2')),
          ),
        );

        expect(find.text("You're Invited to a Split!"), findsOneWidget);
        expect(find.text('Invite Code: SPL7X2'), findsOneWidget);
        expect(find.text('Accept & Join Split'), findsOneWidget);

        await tester.enterText(
          find.widgetWithText(TextField, 'e.g. Alex'),
          'Priya Guest',
        );

        await tester.tap(find.text('Accept & Join Split'));
        await tester.pump();

        expect(fakeSessionRepo.lastJoinInviteToken, equals('SPL7X2'));
        expect(fakeSessionRepo.lastJoinDisplayName, equals('Priya Guest'));

        final savedName = await secureStorageService.getUserDisplayName();
        expect(savedName, equals('Priya Guest'));
      },
    );

    testWidgets('JoinScreen standard mode validates empty code and name', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureStorageServiceProvider.overrideWithValue(
              secureStorageService,
            ),
            apiClientProvider.overrideWithValue(fakeApiClient),
            sessionRoomProvider('sess-joined-456')
                .overrideWith(() => FakeSessionRoomNotifier('sess-joined-456')),
          ],
          child: const MaterialApp(home: JoinScreen()),
        ),
      );

      expect(find.text(AppStrings.joinTitle), findsNWidgets(2));

      await tester.tap(find.text(AppStrings.joinRoomCTA));
      await tester.pump();

      expect(find.text('Please enter a valid invite link.'), findsOneWidget);
    });

    testWidgets(
      'JoinRoomSheet displays username badge without field and fills code on valid QR scan',
      (tester) async {
        await secureStorageService.saveUserDisplayName('deva.kesu');
        void Function(String)? emitQr;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureStorageServiceProvider.overrideWithValue(
                secureStorageService,
              ),
              apiClientProvider.overrideWithValue(fakeApiClient),
              sessionRepositoryProvider.overrideWithValue(fakeSessionRepo),
              sessionRoomProvider(
                'sess-joined-456',
              ).overrideWith(() => FakeSessionRoomNotifier('sess-joined-456')),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: JoinRoomSheet(
                  scannerBuilder: (context, onRawValue) {
                    emitQr = onRawValue;
                    return const SizedBox.expand();
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // General split title, username shown as read-only badge (only 1 TextField for code).
        expect(find.text(AppStrings.joinTitle), findsOneWidget);
        expect(find.text('deva.kesu'), findsOneWidget);
        expect(find.byType(TextField), findsOneWidget);
        expect(find.textContaining('Dinner'), findsNothing);

        // Scanning a non-Spliqo QR shows inline hint and does not fill the field.
        emitQr!('https://evil.example/join/FAKE99');
        await tester.pump();
        expect(find.text(AppStrings.joinInvalidQrHint), findsOneWidget);
        expect(find.text('FAKE99'), findsNothing);

        // Scanning a valid Spliqo deep link fills the field with exact token casing.
        const token = 'AbCdEfGhIjKlMnOpQrStUvWx123456_-';
        emitQr!('devakesu-spliqo://join/$token');
        await tester.pump();

        expect(find.text(token), findsOneWidget);
        expect(find.text(AppStrings.joinQrFilledTitle), findsOneWidget);
        expect(find.text(AppStrings.joinScanAgainCTA), findsOneWidget);

        await tester.tap(find.text(AppStrings.joinRoomCTA));
        await tester.pump();

        expect(fakeSessionRepo.lastJoinInviteToken, equals(token));
        expect(fakeSessionRepo.lastJoinDisplayName, equals('deva.kesu'));
      },
    );

    testWidgets('JoinRoomSheet rejects short <16-char code client-side', (
      tester,
    ) async {
      await secureStorageService.saveUserDisplayName('deva.kesu');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureStorageServiceProvider.overrideWithValue(
              secureStorageService,
            ),
            apiClientProvider.overrideWithValue(fakeApiClient),
            sessionRepositoryProvider.overrideWithValue(fakeSessionRepo),
          ],
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: const Scaffold(body: JoinRoomSheet(initialToken: 'SPL7X2')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text(AppStrings.joinRoomCTA));
      await tester.pump();

      expect(
        find.text(
          'Invalid invite link. Scan the Spliqo QR code or paste the full invite link.',
        ),
        findsOneWidget,
      );
      expect(fakeSessionRepo.lastJoinInviteToken, isNull);
    });

    testWidgets('JoinRoomSheet shows error when username is missing', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureStorageServiceProvider.overrideWithValue(
              secureStorageService,
            ),
            apiClientProvider.overrideWithValue(fakeApiClient),
          ],
          child: const MaterialApp(
            home: Scaffold(body: JoinRoomSheet(initialToken: 'ROOM99')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text(AppStrings.joinRoomCTA));
      await tester.pump();

      expect(
        find.text('Set your username in Profile before joining a split.'),
        findsOneWidget,
      );
    });

    testWidgets('NamePromptSheet saves user display name', (tester) async {
      String? returnedName;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureStorageServiceProvider.overrideWithValue(
              secureStorageService,
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  return ElevatedButton(
                    onPressed: () async {
                      returnedName = await NamePromptSheet.show(context);
                    },
                    child: const Text('Open Prompt'),
                  );
                },
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Prompt'));
      await tester.pumpAndSettle();

      expect(find.text('What should we call you?'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'Kavya');

      await tester.tap(find.text('Continue to Table'));
      await tester.pumpAndSettle();

      expect(returnedName, equals('Kavya'));
      expect(await secureStorageService.getUserDisplayName(), equals('Kavya'));
    });
  });
}
