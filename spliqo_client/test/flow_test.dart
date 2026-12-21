import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:spliqo/core/storage/secure_storage_service.dart';
import 'package:spliqo/core/utils/payment_assist_service.dart';
import 'package:spliqo/core/utils/receipt_image_service.dart';
import 'package:spliqo/data/repositories/payment_repository.dart';
import 'package:spliqo/data/repositories/session_repository.dart';
import 'package:spliqo/domain/models/parse_receipt_result.dart';
import 'package:spliqo/domain/models/payment_intent.dart';
import 'package:spliqo/domain/models/payout_profile.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/presentation/screens/active_room_screen.dart';
import 'package:spliqo/presentation/screens/host_review_screen.dart';
import 'package:spliqo/presentation/screens/receipt_review_screen.dart';
import 'package:spliqo/presentation/screens/settlement_screen.dart';
import 'package:spliqo/state/session_providers.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

// -----------------------------------------------------------------------------
// Test Doubles (Fakes)
// -----------------------------------------------------------------------------

class FakeUrlLauncherPlatform extends UrlLauncherPlatform
    with MockPlatformInterfaceMixin {
  bool canLaunchResult = false;
  String? launchedUrl;

  @override
  Future<bool> canLaunch(String url) async => canLaunchResult;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    launchedUrl = url;
    return true;
  }

  @override
  LinkDelegate? get linkDelegate => null;
}

class FakeSessionRepository implements SessionRepository {
  new({
    this.session,
    List<ParticipantModel>? participants,
    List<ClaimModel>? claims,
    List<SettlementModel>? settlements,
  }) : participants = participants ?? [],
       claims = claims ?? [],
       settlements = settlements ?? [];

  SessionModel? session;
  List<ParticipantModel> participants;
  List<ClaimModel> claims;
  List<SettlementModel> settlements;

  bool activated = false;
  bool finalized = false;
  bool locked = false;
  bool reopened = false;
  String? resolvedAction;
  String? resolvedTargetParticipantId;
  List<String>? resolvedItemIds;
  Map<String, dynamic>? lastCreatedDraftPayload;
  Map<String, dynamic>? lastUpdatedDraftPayload;
  Map<String, dynamic>? lastPatchedDraftPayload;
  final List<Map<String, dynamic>> createdDraftPayloads = [];
  final List<Map<String, dynamic>> patchedDraftPayloads = [];
  Future<SessionModel> Function(Map<String, dynamic> draftData)? onCreateDraft;
  Future<SessionModel> Function(
    String sessionId,
    Map<String, dynamic> patchData,
  )?
  onPatchDraft;
  List<ReceiptDocumentFile>? lastParsedDocuments;
  ParseReceiptResult? parseResultOverride;
  Exception? parseError;

  @override
  Future<Map<String, dynamic>> parseReceipt({
    required List<int> imageBytes,
    required String filename,
    required String hostDisplayName,
  }) async {
    return {'session': session?.toJson() ?? {}, 'needs_review': true};
  }

  @override
  Future<ParseReceiptResult> parseReceiptDocuments({
    required List<ReceiptDocumentFile> documents,
    required String hostDisplayName,
    String? idempotencyKey,
  }) async {
    lastParsedDocuments = documents;
    if (parseError != null) {
      throw parseError!;
    }
    if (parseResultOverride != null) {
      return parseResultOverride!;
    }
    return ParseReceiptResult(session: session!);
  }

  @override
  Future<SessionModel> createDraftSession(
    Map<String, dynamic> draftData, {
    String? idempotencyKey,
  }) async {
    lastCreatedDraftPayload = draftData;
    createdDraftPayloads.add(Map<String, dynamic>.from(draftData));
    if (onCreateDraft != null) {
      return await onCreateDraft!(draftData);
    }
    return session!;
  }

  @override
  Future<SessionModel> updateDraftSession(
    String sessionId,
    Map<String, dynamic> draftData, {
    String? idempotencyKey,
  }) async {
    lastUpdatedDraftPayload = draftData;
    return session!;
  }

  @override
  Future<SessionModel> patchDraftSession(
    String sessionId,
    Map<String, dynamic> patchData, {
    String? idempotencyKey,
  }) async {
    lastPatchedDraftPayload = patchData;
    patchedDraftPayloads.add(Map<String, dynamic>.from(patchData));
    if (onPatchDraft != null) {
      return await onPatchDraft!(sessionId, patchData);
    }
    final current = session!;
    final nextRev = current.revision + 1;
    session = current.copyWith(revision: nextRev);
    return session!;
  }

  @override
  Future<SessionModel> activateSession(String sessionId) async {
    activated = true;
    session = session?.copyWith(status: SessionStatus.active);
    return session!;
  }

  @override
  Future<SessionModel> lockRoom(String sessionId) async {
    locked = true;
    session = session?.copyWith(status: SessionStatus.reviewing);
    return session!;
  }

  @override
  Future<SessionModel> reopenRoom(String sessionId) async {
    reopened = true;
    session = session?.copyWith(status: SessionStatus.active);
    return session!;
  }

  @override
  Future<Map<String, dynamic>> resolveUnclaimed({
    required String sessionId,
    required String action,
    String? targetParticipantId,
    List<String>? itemIds,
  }) async {
    resolvedAction = action;
    resolvedTargetParticipantId = targetParticipantId;
    resolvedItemIds = itemIds;
    return {'status': 'ok', 'resolved_count': itemIds?.length ?? 1};
  }

  @override
  Future<Map<String, dynamic>> finalizeSession(
    String sessionId, {
    required PayoutMethodType payoutMethodType,
    required String payoutMethodValue,
  }) async {
    finalized = true;
    session = session?.copyWith(status: SessionStatus.finalized);
    return {'status': 'finalized'};
  }

  List<SessionModel> draftSessions = [];
  List<ActiveSessionSummary> activeSessionSummaries = [];
  Map<String, SessionModel> sessionsById = {};
  String? lastFetchedSessionId;
  final List<String> deletedSessionIds = [];
  int createInviteCalls = 0;
  bool lastRevokePrevious = false;
  int revokeInvitesCalls = 0;
  String? lastJoinInviteToken;
  String? lastJoinDisplayName;
  bool leftSession = false;
  String? lastRemovedParticipantId;
  bool cancelledSession = false;
  SessionInviteModel? inviteOverride;
  Future<SessionModel> Function(String sessionId)? onFetchSession;
  Future<void> Function(String sessionId)? onDeleteSession;

  @override
  Future<SessionInviteModel> createInvite(
    String sessionId, {
    bool revokePrevious = false,
    String? idempotencyKey,
  }) async {
    createInviteCalls++;
    lastRevokePrevious = revokePrevious;
    if (inviteOverride != null) {
      return inviteOverride!;
    }
    return SessionInviteModel(
      inviteToken: 'AbCdEfGhIjKlMnOpQrStUvWxYz0123456789_-01234',
      sessionId: sessionId,
      expiresAt: DateTime.now().toUtc().add(const Duration(days: 7)),
    );
  }

  @override
  Future<int> revokeInvites(String sessionId) async {
    revokeInvitesCalls++;
    return 1;
  }

  @override
  Future<ParticipantModel> joinSession({
    required String inviteToken,
    required String displayName,
  }) async {
    lastJoinInviteToken = inviteToken;
    lastJoinDisplayName = displayName;
    return ParticipantModel(
      id: 'part-joined',
      sessionId: session?.id ?? 'sess-joined-456',
      userId: 'user-joined',
      role: ParticipantRole.participant,
      displayName: displayName,
    );
  }

  @override
  Future<void> leaveSession(String sessionId) async {
    leftSession = true;
  }

  @override
  Future<void> removeParticipant({
    required String sessionId,
    required String participantId,
  }) async {
    lastRemovedParticipantId = participantId;
    participants = participants.where((p) => p.id != participantId).toList();
    claims = claims.where((c) => c.participantId != participantId).toList();
  }

  @override
  Future<SessionModel> cancelSession(String sessionId) async {
    cancelledSession = true;
    session = session?.copyWith(status: SessionStatus.cancelled);
    return session!;
  }

  @override
  Future<List<ActiveSessionSummary>> fetchActiveSessions({
    int limit = 25,
  }) async {
    return activeSessionSummaries.take(limit).toList();
  }

  @override
  Future<void> deleteSession(String sessionId) async {
    deletedSessionIds.add(sessionId);
    if (onDeleteSession != null) {
      await onDeleteSession!(sessionId);
      return;
    }
    draftSessions.removeWhere((s) => s.id == sessionId);
    sessionsById.remove(sessionId);
  }

  @override
  Future<List<SessionModel>> fetchHostDraftSessions({int limit = 25}) async {
    return draftSessions.take(limit).toList();
  }

  @override
  Future<SessionModel> fetchSession(String sessionId) async {
    lastFetchedSessionId = sessionId;
    if (onFetchSession != null) {
      return await onFetchSession!(sessionId);
    }
    return sessionsById[sessionId] ?? session!;
  }

  @override
  Future<List<ParticipantModel>> fetchParticipants(String sessionId) async {
    return participants;
  }

  @override
  Future<List<ClaimModel>> fetchClaims(String sessionId) async {
    return claims;
  }

  @override
  Future<List<SettlementModel>> fetchSettlements(String sessionId) async {
    return settlements;
  }

  @override
  Future<void> claimItem({
    required String sessionId,
    required String itemId,
    required String participantId,
  }) async {
    claims.add(
      ClaimModel(
        id: 'claim_${claims.length + 1}',
        sessionId: sessionId,
        itemId: itemId,
        participantId: participantId,
        source: ClaimSource.self,
      ),
    );
  }

  @override
  Future<void> unclaimItem({
    required String sessionId,
    required String itemId,
    required String participantId,
  }) async {
    claims.removeWhere(
      (c) =>
          c.sessionId == sessionId &&
          c.itemId == itemId &&
          c.participantId == participantId,
    );
  }

  @override
  Future<void> completeMySelection(String sessionId) async {
    participants = participants.map((p) {
      if (p.role == ParticipantRole.participant) {
        return p.copyWith(selectionCompletedAt: DateTime.now());
      }
      return p;
    }).toList();
  }
}

class _FakeFlowPaymentAssistService extends PaymentAssistService {
  new() : super(secureStorage: SecureStorageService());

  @override
  Future<List<InstalledUpiApp>> getInstalledUpiApps() async => const [
    InstalledUpiApp(id: 'com.google.android.apps.nbu.paisa.user', name: 'GPay'),
  ];

  @override
  Future<void> cancelForSession(String sessionId) async {}
}

class FakePaymentRepository implements PaymentRepository {
  PayPreference? lastUpdatedPreference;
  bool pendingMarked = false;
  String? confirmedParticipantId;
  String? confirmedAction;

  @override
  Future<PaymentIntentModel> getPaymentIntent(String sessionId) async {
    return const PaymentIntentModel(
      payoutMethodType: PayoutMethodType.upiId,
      payoutMethodValue: 'host@okhdfcbank',
      amountPaise: 35000,
      formattedAmount: '350.00',
      payeeName: 'Host Alice',
      referenceCode: 'SPL-SESS1',
    );
  }

  @override
  Future<SettlementModel> updatePaymentPreference({
    required String sessionId,
    required PayPreference preference,
  }) async {
    lastUpdatedPreference = preference;
    return SettlementModel(
      participantId: 'part-guest',
      sessionId: sessionId,
      finalAmountPaise: 35000,
      payPreference: preference,
      payStatus: PayStatus.unpaid,
    );
  }

  @override
  Future<SettlementModel> markPaymentPending(String sessionId) async {
    pendingMarked = true;
    return const SettlementModel(
      participantId: 'part-guest',
      sessionId: 'sess-1',
      finalAmountPaise: 35000,
      payPreference: PayPreference.payToHost,
      payStatus: PayStatus.pending,
    );
  }

  @override
  Future<SettlementModel> confirmPayment({
    required String sessionId,
    required String targetParticipantId,
    required String action,
  }) async {
    confirmedParticipantId = targetParticipantId;
    confirmedAction = action;
    return SettlementModel(
      participantId: targetParticipantId,
      sessionId: sessionId,
      finalAmountPaise: 35000,
      payPreference: PayPreference.payToHost,
      payStatus: action == 'confirm_paid' ? PayStatus.paid : PayStatus.unpaid,
    );
  }

  @override
  Future<PayoutProfileModel> getPayoutProfile() async =>
      const PayoutProfileModel(
        phoneNumber: '+919876543210',
        upiIds: ['host@okhdfcbank'],
      );

  @override
  Future<PayoutProfileModel> savePayoutProfile({
    required String phoneNumber,
    required List<String> upiIds,
    String? idempotencyKey,
  }) async => PayoutProfileModel(phoneNumber: phoneNumber, upiIds: upiIds);
}

class TestSessionRoomNotifier extends SessionRoomNotifier {
  new(super.sessionId, this.initialTestState);

  final SessionRoomState initialTestState;

  @override
  SessionRoomState build() {
    return initialTestState;
  }

  @override
  Future<void> toggleClaim(String itemId) async {
    final participantId = state.currentParticipantId;
    if (participantId == null) {
      return;
    }
    if (state.isSelectionCompleted) {
      return;
    }

    final isClaimed = state.isItemClaimedByMe(itemId);
    if (isClaimed) {
      state = state.copyWith(
        claims: state.claims
            .where(
              (c) => !(c.itemId == itemId && c.participantId == participantId),
            )
            .toList(),
      );
    } else {
      final newClaim = ClaimModel(
        id: 'claim_opt_${state.claims.length + 1}',
        sessionId: sessionId,
        itemId: itemId,
        participantId: participantId,
        source: ClaimSource.self,
      );
      state = state.copyWith(claims: [...state.claims, newClaim]);
    }
  }

  @override
  Future<void> completeSelection() async {
    final updatedParticipants = state.participants.map((p) {
      if (p.id == state.currentParticipantId) {
        return p.copyWith(selectionCompletedAt: DateTime.now());
      }
      return p;
    }).toList();

    state = state.copyWith(participants: updatedParticipants);
  }

  @override
  Future<void> refresh() async {}
}

// -----------------------------------------------------------------------------
// Tests
// -----------------------------------------------------------------------------

void main() {
  const sessionId = 'session-test-123';

  const sampleItems = [
    BillItemModel(
      id: 'item-1',
      sessionId: sessionId,
      position: 0,
      name: 'Paneer Butter Masala',
      pricePaise: 40000, // ₹400.00
    ),
    BillItemModel(
      id: 'item-2',
      sessionId: sessionId,
      position: 1,
      name: 'Garlic Naan',
      pricePaise: 10000, // ₹100.00
    ),
    BillItemModel(
      id: 'item-3',
      sessionId: sessionId,
      position: 2,
      name: 'Mango Lassi',
      pricePaise: 15000, // ₹150.00
    ),
  ];

  const sampleDraftSession = SessionModel(
    id: sessionId,
    hostId: 'user-host',
    title: 'Dinner at Paragon',
    currency: 'INR',
    status: SessionStatus.draft,
    subtotalPaise: 65000,
    taxPaise: 3250, // 5% GST
    serviceChargePaise: 0,
    discountPaise: 0,
    roundOffPaise: 0,
    totalPaise: 68250,
    revision: 1,
    items: sampleItems,
  );

  final sampleActiveSession = sampleDraftSession.copyWith(
    status: SessionStatus.active,
  );

  final sampleReviewingSession = sampleDraftSession.copyWith(
    status: SessionStatus.reviewing,
  );

  final sampleFinalizedSession = sampleDraftSession.copyWith(
    status: SessionStatus.finalized,
  );

  const hostParticipant = ParticipantModel(
    id: 'part-host',
    sessionId: sessionId,
    userId: 'user-host',
    role: ParticipantRole.host,
    displayName: 'Host Alice',
  );

  const guestParticipant = ParticipantModel(
    id: 'part-guest',
    sessionId: sessionId,
    userId: 'user-guest',
    role: ParticipantRole.participant,
    displayName: 'Guest Bob',
  );

  late FakeUrlLauncherPlatform fakeUrlLauncher;

  setUp(() {
    fakeUrlLauncher = FakeUrlLauncherPlatform();
    UrlLauncherPlatform.instance = fakeUrlLauncher;
  });

  group('Screen 1: ReceiptReviewScreen Flow Tests', () {
    testWidgets('renders draft receipt details and line items accurately', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fakeRepo = FakeSessionRepository(session: sampleDraftSession);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sessionRepositoryProvider.overrideWithValue(fakeRepo)],
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: const ReceiptReviewScreen(initialSession: sampleDraftSession),
          ),
        ),
      );

      expect(find.text('Receipt Draft Review'), findsOneWidget);
      expect(find.text('Dinner at Paragon'), findsOneWidget);
      expect(find.text('DRAFT'), findsOneWidget);
      expect(find.text('Paneer Butter Masala'), findsOneWidget);
      expect(find.text('₹400.00'), findsOneWidget);
      expect(find.text('Garlic Naan'), findsOneWidget);
      expect(find.text('₹100.00'), findsOneWidget);
      expect(find.text('Mango Lassi'), findsOneWidget);
      expect(find.text('₹150.00'), findsOneWidget);
      expect(find.text('₹650.00'), findsOneWidget); // Subtotal
      expect(find.text('₹32.50'), findsOneWidget); // Tax
      expect(find.text('₹682.50'), findsOneWidget); // Total
      expect(
        find.text('Activate Session & Invite Participants'),
        findsOneWidget,
      );
    });

    testWidgets('tapping activate triggers activateSession on repository', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fakeRepo = FakeSessionRepository(session: sampleDraftSession);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sessionRepositoryProvider.overrideWithValue(fakeRepo),
            sessionRoomProvider(sessionId).overrideWith(
              () => TestSessionRoomNotifier(
                sessionId,
                SessionRoomState(
                  session: sampleActiveSession,
                  participants: const [hostParticipant],
                  currentParticipantId: hostParticipant.id,
                ),
              ),
            ),
          ],
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: const ReceiptReviewScreen(initialSession: sampleDraftSession),
          ),
        ),
      );

      final activateBtn = find.text('Activate Session & Invite Participants');
      await tester.tap(activateBtn);
      await tester.pumpAndSettle();

      expect(fakeRepo.activated, isTrue);
      // Navigated to ActiveRoomScreen
      expect(find.byType(ActiveRoomScreen), findsOneWidget);
    });
  });

  group('Screen 2: ActiveRoomScreen & Live Item Selection Tests', () {
    testWidgets(
      'renders active room, items, sticky estimated footer, and handles live claiming',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final initialState = SessionRoomState(
          session: sampleActiveSession,
          participants: const [hostParticipant, guestParticipant],
          currentParticipantId: guestParticipant.id,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRoomProvider(sessionId).overrideWith(
                () => TestSessionRoomNotifier(sessionId, initialState),
              ),
            ],
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: const ActiveRoomScreen(sessionId: sessionId),
            ),
          ),
        );

        expect(find.text('Dinner at Paragon'), findsOneWidget);
        expect(find.text('Live session'), findsNothing);
        expect(find.byIcon(Icons.sensors_rounded), findsOneWidget);
        expect(find.text('₹682.50'), findsOneWidget); // Total restaurant bill
        expect(find.text('2 Participants'), findsOneWidget);

        // Initially zero share
        expect(find.text('YOUR CURRENT ESTIMATED SHARE'), findsOneWidget);
        expect(find.text('₹0.00'), findsOneWidget);
        expect(find.text('Done Selecting'), findsOneWidget);

        // Tap first item (Paneer Butter Masala: ₹400.00)
        // Estimated share = 40000 * 68250 / 65000 = 42000 paise = ₹420.00
        await tester.tap(find.text('Paneer Butter Masala'));
        await tester.pumpAndSettle();

        // Estimated share should now be ₹420.00
        expect(find.text('₹420.00'), findsOneWidget);

        // Tap "Done Selecting" -> confirm dialog
        await tester.tap(find.text('Done Selecting'));
        await tester.pumpAndSettle();
        expect(find.text('Lock your selection?'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('confirm_done_selecting_btn')),
        );
        await tester.pumpAndSettle();

        // Should now freeze selection
        expect(find.text('Selection Completed'), findsOneWidget);
        expect(
          find.text(
            'Your selections are locked. Share updates live as others finish.',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'displays reviewing banner for host when session is reviewing',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final reviewingState = SessionRoomState(
          session: sampleReviewingSession,
          participants: [
            hostParticipant.copyWith(selectionCompletedAt: DateTime.now()),
            guestParticipant.copyWith(selectionCompletedAt: DateTime.now()),
          ],
          claims: const [
            ClaimModel(
              id: 'c-1',
              sessionId: sessionId,
              itemId: 'item-1',
              participantId: 'part-host',
              source: ClaimSource.self,
            ),
          ],
          currentParticipantId: hostParticipant.id,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRoomProvider(sessionId).overrideWith(
                () => TestSessionRoomNotifier(sessionId, reviewingState),
              ),
            ],
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: const ActiveRoomScreen(sessionId: sessionId),
            ),
          ),
        );

        expect(find.text('Reviewing Phase'), findsNothing);
        // Header review button removed; bottom banner CTA remains.
        expect(find.byTooltip('Review & Finalise'), findsNothing);
        expect(
          find.text(
            'All participants finished! Proceed to resolve unallocated costs.',
          ),
          findsOneWidget,
        );
        expect(find.text('Review Bill'), findsOneWidget);
      },
    );
  });

  group('Screen 3: HostReviewScreen & Unclaimed Resolution Tests', () {
    testWidgets('displays unresolved items warning and disables finalise', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fakeRepo = FakeSessionRepository(
        session: sampleReviewingSession,
        participants: const [hostParticipant, guestParticipant],
        claims: const [
          ClaimModel(
            id: 'c-1',
            sessionId: sessionId,
            itemId: 'item-1',
            participantId: 'part-host',
            source: ClaimSource.self,
          ),
          // item-2 and item-3 remain unclaimed
        ],
      );

      final stateWithUnclaimed = SessionRoomState(
        session: sampleReviewingSession,
        participants: const [hostParticipant, guestParticipant],
        claims: fakeRepo.claims,
        currentParticipantId: hostParticipant.id,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sessionRepositoryProvider.overrideWithValue(fakeRepo),
            sessionRoomProvider(sessionId).overrideWith(
              () => TestSessionRoomNotifier(sessionId, stateWithUnclaimed),
            ),
          ],
          child: const MaterialApp(
            home: HostReviewScreen(sessionId: sessionId),
          ),
        ),
      );

      expect(find.text('Host Final Review'), findsOneWidget);
      expect(find.text('Unresolved Items (2)'), findsOneWidget);
      expect(find.text('Resolve Unclaimed Items'), findsOneWidget);

      // Finalise button should be disabled
      final finalizeButton = tester.widget<ElevatedButton>(
        find.widgetWithText(ElevatedButton, 'Finalise Bill & Generate Shares'),
      );
      expect(finalizeButton.onPressed, isNull);
    });

    testWidgets('resolves unclaimed items and finalises session', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fakeRepo = FakeSessionRepository(
        session: sampleReviewingSession,
        participants: const [hostParticipant, guestParticipant],
        claims: const [
          // All items claimed
          ClaimModel(
            id: 'c-1',
            sessionId: sessionId,
            itemId: 'item-1',
            participantId: 'part-host',
            source: ClaimSource.self,
          ),
          ClaimModel(
            id: 'c-2',
            sessionId: sessionId,
            itemId: 'item-2',
            participantId: 'part-guest',
            source: ClaimSource.self,
          ),
          ClaimModel(
            id: 'c-3',
            sessionId: sessionId,
            itemId: 'item-3',
            participantId: 'part-guest',
            source: ClaimSource.self,
          ),
        ],
      );

      final fullyClaimedState = SessionRoomState(
        session: sampleReviewingSession,
        participants: const [hostParticipant, guestParticipant],
        claims: fakeRepo.claims,
        settlements: const [
          SettlementModel(
            participantId: 'part-host',
            sessionId: sessionId,
            finalAmountPaise: 42000,
            payPreference: PayPreference.payToHost,
            payStatus: PayStatus.paid,
          ),
          SettlementModel(
            participantId: 'part-guest',
            sessionId: sessionId,
            finalAmountPaise: 26250,
            payPreference: PayPreference.payToHost,
            payStatus: PayStatus.unpaid,
          ),
        ],
        currentParticipantId: hostParticipant.id,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sessionRepositoryProvider.overrideWithValue(fakeRepo),
            paymentRepositoryProvider.overrideWithValue(
              FakePaymentRepository(),
            ),
            sessionRoomProvider(sessionId).overrideWith(
              () => TestSessionRoomNotifier(sessionId, fullyClaimedState),
            ),
          ],
          child: const MaterialApp(
            home: HostReviewScreen(sessionId: sessionId),
          ),
        ),
      );

      expect(find.text('Unresolved Items'), findsNothing);

      final finalizeBtn = find.widgetWithText(
        ElevatedButton,
        'Finalise Bill & Generate Shares',
      );
      expect(tester.widget<ElevatedButton>(finalizeBtn).onPressed, isNotNull);

      await tester.tap(finalizeBtn);
      await tester.pumpAndSettle();

      // Intermediate single payout method picker sheet opens before finalising.
      expect(
        find.text('Where do you want to receive Payments?'),
        findsOneWidget,
      );
      await tester.tap(find.text('host@okhdfcbank'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('confirm_finalize_with_payout_btn')),
      );
      await tester.pumpAndSettle();

      expect(fakeRepo.finalized, isTrue);
      expect(find.byType(SettlementScreen), findsOneWidget);
    });

    testWidgets(
      'opens participant items breakdown sheet and lays out cleanly at 360px',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const claims = [
          ClaimModel(
            id: 'c-1',
            sessionId: sessionId,
            itemId: 'item-1', // ₹400 shared by host & guest -> ₹200 each
            participantId: 'part-host',
            source: ClaimSource.self,
          ),
          ClaimModel(
            id: 'c-2',
            sessionId: sessionId,
            itemId: 'item-1',
            participantId: 'part-guest',
            source: ClaimSource.hostAssigned,
          ),
          ClaimModel(
            id: 'c-3',
            sessionId: sessionId,
            itemId: 'item-2', // ₹100 solo for guest
            participantId: 'part-guest',
            source: ClaimSource.self,
          ),
        ];

        final fakeRepo = FakeSessionRepository(
          session: sampleReviewingSession,
          participants: const [hostParticipant, guestParticipant],
          claims: claims,
        );

        final state = SessionRoomState(
          session: sampleReviewingSession,
          participants: const [hostParticipant, guestParticipant],
          claims: claims,
          currentParticipantId: hostParticipant.id,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRepositoryProvider.overrideWithValue(fakeRepo),
              sessionRoomProvider(
                sessionId,
              ).overrideWith(() => TestSessionRoomNotifier(sessionId, state)),
            ],
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: const HostReviewScreen(sessionId: sessionId),
            ),
          ),
        );

        // Total bill moved to right side with REVIEWING badge without overflow
        expect(find.text('REVIEWING'), findsOneWidget);
        expect(find.text('Total Bill ₹682.50'), findsOneWidget);
        expect(find.text('(You)'), findsOneWidget);

        // Scroll down to Guest Bob card and tap to inspect claimed items
        await tester.scrollUntilVisible(
          find.text('Guest Bob'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Guest Bob'));
        await tester.pumpAndSettle();

        expect(find.text('2 items claimed'), findsOneWidget);
        expect(find.text('Paneer Butter Masala'), findsOneWidget);
        expect(find.text('Shared by 2'), findsOneWidget);
        expect(find.text('Host assigned'), findsOneWidget);
        expect(find.text('₹200.00'), findsOneWidget);
        expect(find.text('of ₹400.00'), findsOneWidget);
        expect(find.text('Garlic Naan'), findsOneWidget);
        expect(find.text('Solo'), findsOneWidget);
        expect(find.text('₹100.00'), findsOneWidget);
        expect(find.text('Estimated Share'), findsOneWidget);
        expect(find.text('ESTIMATED'), findsNothing);
        // Items subtotal ₹300.00 -> Est. share = 30000 * 68250 / 65000 = 31500 = ₹315.00
        expect(find.text('₹300.00'), findsOneWidget);
        expect(find.text('₹315.00'), findsOneWidget);
      },
    );
  });

  group('Screen 4: SettlementScreen & Payment Hand-off Tests', () {
    testWidgets(
      'renders immutable final shares and opens Pay to Host sheet to notify host',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakePaymentRepo = FakePaymentRepository();

        final settledState = SessionRoomState(
          session: sampleFinalizedSession,
          participants: const [hostParticipant, guestParticipant],
          settlements: const [
            SettlementModel(
              participantId: 'part-guest',
              sessionId: sessionId,
              finalAmountPaise: 26250,
              payPreference: PayPreference.payToHost,
              payStatus: PayStatus.unpaid,
            ),
          ],
          currentParticipantId: guestParticipant.id,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              paymentRepositoryProvider.overrideWithValue(fakePaymentRepo),
              paymentAssistServiceProvider.overrideWithValue(
                _FakeFlowPaymentAssistService(),
              ),
              sessionRoomProvider(sessionId).overrideWith(
                () => TestSessionRoomNotifier(sessionId, settledState),
              ),
            ],
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: const SettlementScreen(sessionId: sessionId),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Final Settlement'), findsOneWidget);
        expect(find.text('Bill Finalised'), findsOneWidget);
        expect(find.text('YOUR FINAL SHARE'), findsOneWidget);
        expect(find.text('Final'), findsOneWidget);
        expect(find.text('₹262.50'), findsOneWidget);

        // 3 payment choices
        expect(find.text('Pay to Host'), findsOneWidget);
        expect(find.text('Pay Directly to Restaurant'), findsOneWidget);
        expect(find.text('Pay to Host Later'), findsOneWidget);

        // Host explicitly badged Paid Restaurant even without host settlement row
        expect(find.text('Paid Restaurant'), findsOneWidget);

        // Open Pay to Host sheet and notify host
        await tester.tap(find.text('Pay to Host'));
        await tester.pumpAndSettle();

        expect(find.text('host@okhdfcbank'), findsOneWidget);
        await tester.tap(find.text("I've Paid Host · Notify Host"));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Notify Host'));
        await tester.pumpAndSettle();
        expect(fakePaymentRepo.pendingMarked, isTrue);
      },
    );

    testWidgets('host views participant payments and confirms paid', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fakePaymentRepo = FakePaymentRepository();

      final hostSettledState = SessionRoomState(
        session: sampleFinalizedSession,
        participants: const [hostParticipant, guestParticipant],
        settlements: const [
          SettlementModel(
            participantId: 'part-host',
            sessionId: sessionId,
            finalAmountPaise: 42000,
            payPreference: PayPreference.payToHost,
            payStatus: PayStatus.paid,
          ),
          SettlementModel(
            participantId: 'part-guest',
            sessionId: sessionId,
            finalAmountPaise: 26250,
            payPreference: PayPreference.payToHost,
            payStatus: PayStatus.pending,
          ),
        ],
        currentParticipantId: hostParticipant.id,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            paymentRepositoryProvider.overrideWithValue(fakePaymentRepo),
            sessionRoomProvider(sessionId).overrideWith(
              () => TestSessionRoomNotifier(sessionId, hostSettledState),
            ),
          ],
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: const SettlementScreen(sessionId: sessionId),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Participant Settlements & Actions'), findsOneWidget);
      expect(find.text('Pending Confirmation'), findsOneWidget);
      // Share button removed from header
      expect(find.byTooltip('Share Breakdown'), findsNothing);

      final confirmBtn = find.text('Confirm Paid');
      expect(confirmBtn, findsOneWidget);

      await tester.tap(confirmBtn);
      await tester.pumpAndSettle();

      // Confirmation dialog shown before confirming payment
      expect(find.text('Confirm Payment?'), findsOneWidget);
      await tester.tap(find.text('Confirm Payment'));
      await tester.pumpAndSettle();

      expect(fakePaymentRepo.confirmedParticipantId, equals('part-guest'));
      expect(fakePaymentRepo.confirmedAction, equals('confirm_paid'));
    });
  });
}
