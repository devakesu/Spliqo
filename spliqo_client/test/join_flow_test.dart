import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/errors/failures.dart';
import 'package:spliqo/core/storage/secure_storage_service.dart';
import 'package:spliqo/data/datasources/api_client.dart';
import 'package:spliqo/domain/models/session.dart';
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

    testWidgets(
      'JoinRoomSheet validates QR scan immediately and shows session card',
      (tester) async {
        await secureStorageService.saveUserDisplayName('deva.kesu');
        fakeSessionRepo.previewOverride = const InvitePreviewModel(
          sessionTitle: 'Paragon Dinner',
          sessionStatus: SessionStatus.active,
          alreadyJoined: false,
        );
        void Function(String)? emitQr;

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

        const token = 'AbCdEfGhIjKlMnOpQrStUvWx123456_-';
        emitQr!('devakesu-spliqo://join/$token');
        await tester.pumpAndSettle();

        expect(fakeSessionRepo.previewInviteCalls, equals(1));
        expect(fakeSessionRepo.lastPreviewInviteToken, equals(token));
        expect(
          find.byKey(const ValueKey('join_session_preview_card')),
          findsOneWidget,
        );
        expect(find.text('Paragon Dinner'), findsOneWidget);
        expect(find.text(AppStrings.joinPreviewReadyBadge), findsOneWidget);

        // Scan again clears the preview card.
        await tester.tap(find.text(AppStrings.joinScanAgainCTA));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('join_session_preview_card')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'JoinRoomSheet debounces manual entry and shows already-joined card',
      (tester) async {
        await secureStorageService.saveUserDisplayName('deva.kesu');
        fakeSessionRepo.previewOverride = const InvitePreviewModel(
          sessionTitle: 'Beach Trip',
          sessionStatus: SessionStatus.reviewing,
          alreadyJoined: true,
        );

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
              home: Scaffold(
                body: JoinRoomSheet(
                  scannerBuilder: (context, _) => const SizedBox.expand(),
                  previewDebounceDuration: const Duration(milliseconds: 300),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Short code skips preview validation completely.
        await tester.enterText(find.byType(TextField), 'SHORT');
        await tester.pump(const Duration(milliseconds: 400));
        expect(fakeSessionRepo.previewInviteCalls, equals(0));

        // Valid-length token waits for debounce pause before calling backend.
        const token = 'ManualToken1234567890AbCdEf';
        await tester.enterText(find.byType(TextField), token);
        await tester.pump(const Duration(milliseconds: 150));
        expect(fakeSessionRepo.previewInviteCalls, equals(0));

        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();

        expect(fakeSessionRepo.previewInviteCalls, equals(1));
        expect(fakeSessionRepo.lastPreviewInviteToken, equals(token));
        expect(find.text('Beach Trip'), findsOneWidget);
        expect(
          find.text(AppStrings.joinPreviewAlreadyJoinedBadge),
          findsOneWidget,
        );

        // Clearing the field hides the session card.
        await tester.tap(find.byTooltip('Clear code'));
        await tester.pumpAndSettle();
        expect(find.text('Beach Trip'), findsNothing);
      },
    );

    testWidgets(
      'JoinRoomSheet hides auto-validation errors until Join Split is tapped',
      (tester) async {
        await secureStorageService.saveUserDisplayName('deva.kesu');
        fakeSessionRepo
          ..previewError = const Failure(
            code: 'not_found',
            message: 'Invite link is invalid, expired, or revoked.',
          )
          ..joinError = const Failure(
            code: 'not_found',
            message: 'Invite link is invalid, expired, or revoked.',
          );
        void Function(String)? emitQr;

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
              home: Scaffold(
                body: JoinRoomSheet(
                  scannerBuilder: (context, onRawValue) {
                    emitQr = onRawValue;
                    return const SizedBox.expand();
                  },
                  previewDebounceDuration: const Duration(milliseconds: 200),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // QR scan with invalid token shows neither preview card nor error.
        const badToken = 'ExpiredToken1234567890AbCdEf';
        emitQr!('devakesu-spliqo://join/$badToken');
        await tester.pumpAndSettle();

        expect(fakeSessionRepo.previewInviteCalls, equals(1));
        expect(
          find.byKey(const ValueKey('join_session_preview_card')),
          findsNothing,
        );
        expect(
          find.text('Invite link is invalid, expired, or revoked.'),
          findsNothing,
        );

        // Manual entry pause with invalid token also stays silent.
        await tester.tap(find.text(AppStrings.joinScanAgainCTA));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byType(TextField),
          'AnotherBadToken1234567890Ab',
        );
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        expect(fakeSessionRepo.previewInviteCalls, equals(2));
        expect(
          find.byKey(const ValueKey('join_session_preview_card')),
          findsNothing,
        );
        expect(
          find.text('Invite link is invalid, expired, or revoked.'),
          findsNothing,
        );

        // Error appears only when the user taps Join Split.
        await tester.tap(find.text(AppStrings.joinRoomCTA));
        await tester.pumpAndSettle();
        expect(
          find.text('Invite link is invalid, expired, or revoked.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'JoinRoomSheet ignores stale preview response after code changes',
      (tester) async {
        await secureStorageService.saveUserDisplayName('deva.kesu');
        final firstCompleter = Completer<InvitePreviewModel>();
        final secondCompleter = Completer<InvitePreviewModel>();
        var callIndex = 0;

        fakeSessionRepo.onPreviewInvite = (_) {
          callIndex++;
          return callIndex == 1
              ? firstCompleter.future
              : secondCompleter.future;
        };

        void Function(String)? emitQr;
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

        emitQr!('devakesu-spliqo://join/FirstToken1234567890AbCdEf');
        await tester.pump();
        await tester.tap(find.text(AppStrings.joinScanAgainCTA));
        await tester.pump();
        emitQr!('devakesu-spliqo://join/SecondToken1234567890AbCdEf');
        await tester.pump();

        // Complete the stale first response first — must be ignored.
        firstCompleter.complete(
          const InvitePreviewModel(
            sessionTitle: 'Old Session',
            sessionStatus: SessionStatus.active,
            alreadyJoined: false,
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.text('Old Session'), findsNothing);

        // Complete the latest response — must be displayed.
        secondCompleter.complete(
          const InvitePreviewModel(
            sessionTitle: 'Fresh Session',
            sessionStatus: SessionStatus.active,
            alreadyJoined: false,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Fresh Session'), findsOneWidget);
      },
    );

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
