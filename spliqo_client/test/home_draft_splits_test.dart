import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/storage/secure_storage_service.dart';
import 'package:spliqo/core/theme/app_theme.dart';
import 'package:spliqo/data/repositories/session_repository.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/presentation/screens/food_bill_form_screen.dart';
import 'package:spliqo/presentation/screens/home_screen.dart';
import 'package:spliqo/presentation/screens/home_splits_list_screen.dart';
import 'package:spliqo/presentation/screens/settlement_screen.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/state/session_providers.dart';

import 'flow_test.dart';
import 'secure_storage_test.dart';

SessionModel _makeSession({
  required String id,
  required String title,
  required int totalPaise,
  SessionStatus status = SessionStatus.draft,
  int subtotalPaise = 50000,
  int taxPaise = 2500,
  Map<String, String> billMetadata = const {},
  List<BillItemModel> items = const [],
  DateTime? updatedAt,
}) {
  return SessionModel(
    id: id,
    hostId: 'host-1',
    title: title,
    currency: 'INR',
    subtotalPaise: subtotalPaise,
    taxPaise: taxPaise,
    serviceChargePaise: 0,
    discountPaise: 0,
    roundOffPaise: 0,
    totalPaise: totalPaise,
    status: status,
    revision: 1,
    billMetadata: billMetadata,
    items: items,
    updatedAt: updatedAt,
  );
}

void main() {
  group('HomeScreen Draft Splits', () {
    testWidgets(
      'hides Draft Splits when none exist and shows Active Splits icon & general copy',
      (tester) async {
        final fakeRepo = FakeSessionRepository();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [sessionRepositoryProvider.overrideWithValue(fakeRepo)],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const HomeScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text(AppStrings.draftSplitsTitle), findsNothing);
        expect(find.text(AppStrings.activeSessionsTitle), findsOneWidget);
        expect(
          find.descendant(
            of: find
                .ancestor(
                  of: find.text(AppStrings.activeSessionsTitle),
                  matching: find.byType(Row),
                )
                .first,
            matching: find.byIcon(Icons.bolt_rounded),
          ),
          findsOneWidget,
        );
        expect(find.text(AppStrings.noActiveSessionsSubtitle), findsOneWidget);
        expect(find.textContaining('restaurant'), findsNothing);
      },
    );

    testWidgets(
      'shows up to 3 recent drafts before Active Splits without View more when <= 3',
      (tester) async {
        tester.view.physicalSize = const Size(430, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeRepo = FakeSessionRepository()
          ..draftSessions = [
            _makeSession(
              id: 'd1',
              title: 'Goa Road Trip #12',
              totalPaise: 245000,
              updatedAt: DateTime.now().subtract(const Duration(minutes: 10)),
            ),
            _makeSession(
              id: 'd2',
              title: 'MTR Lunch',
              totalPaise: 85000,
              updatedAt: DateTime.now().subtract(const Duration(hours: 2)),
            ),
            _makeSession(
              id: 'd3',
              title: 'Cafe Coffee',
              totalPaise: 32000,
              updatedAt: DateTime.now().subtract(const Duration(hours: 3)),
            ),
          ];

        await tester.pumpWidget(
          ProviderScope(
            overrides: [sessionRepositoryProvider.overrideWithValue(fakeRepo)],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const HomeScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text(AppStrings.draftSplitsTitle), findsOneWidget);
        expect(
          find.descendant(
            of: find
                .ancestor(
                  of: find.text(AppStrings.draftSplitsTitle),
                  matching: find.byType(Row),
                )
                .first,
            matching: find.byIcon(Icons.edit_note_rounded),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find
                .ancestor(
                  of: find.text(AppStrings.activeSessionsTitle),
                  matching: find.byType(Row),
                )
                .first,
            matching: find.byIcon(Icons.bolt_rounded),
          ),
          findsOneWidget,
        );
        expect(find.text('Goa Road Trip #12'), findsOneWidget);
        expect(find.text('MTR Lunch'), findsOneWidget);
        expect(find.text('Cafe Coffee'), findsOneWidget);
        expect(find.text('3 saved'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('draft_splits_view_more_btn')),
          findsNothing,
        );

        // Draft Splits appears strictly before Active Splits vertically
        final draftTitleY = tester
            .getTopLeft(find.text(AppStrings.draftSplitsTitle))
            .dy;
        final activeTitleY = tester
            .getTopLeft(find.text(AppStrings.activeSessionsTitle))
            .dy;
        expect(draftTitleY, lessThan(activeTitleY));
      },
    );

    testWidgets(
      'shows only 3 drafts inline + View more button that opens full list page with all drafts',
      (tester) async {
        tester.view.physicalSize = const Size(430, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeRepo = FakeSessionRepository()
          ..draftSessions = [
            _makeSession(id: 'd1', title: 'Draft One', totalPaise: 10000),
            _makeSession(id: 'd2', title: 'Draft Two', totalPaise: 20000),
            _makeSession(id: 'd3', title: 'Draft Three', totalPaise: 30000),
            _makeSession(id: 'd4', title: 'Draft Four', totalPaise: 40000),
            _makeSession(id: 'd5', title: 'Draft Five', totalPaise: 50000),
          ];

        await tester.pumpWidget(
          ProviderScope(
            overrides: [sessionRepositoryProvider.overrideWithValue(fakeRepo)],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const HomeScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Draft One'), findsOneWidget);
        expect(find.text('Draft Two'), findsOneWidget);
        expect(find.text('Draft Three'), findsOneWidget);
        expect(find.text('Draft Four'), findsNothing);
        expect(find.text('Draft Five'), findsNothing);
        expect(find.text('5 saved'), findsOneWidget);

        final viewMoreBtn = find.byKey(
          const ValueKey('draft_splits_view_more_btn'),
        );
        expect(viewMoreBtn, findsOneWidget);
        expect(
          find.text('${AppStrings.draftSplitsViewMore} (2)'),
          findsOneWidget,
        );

        await tester.tap(viewMoreBtn);
        await tester.pumpAndSettle();

        expect(find.byType(HomeSplitsListScreen), findsOneWidget);
        expect(find.text(AppStrings.draftSplitsAllTitle), findsOneWidget);
        expect(find.text('Draft Four'), findsOneWidget);
        expect(find.text('Draft Five'), findsOneWidget);
      },
    );

    testWidgets(
      'tapping a draft in full Draft Splits page shows spinner until loaded',
      (tester) async {
        tester.view.physicalSize = const Size(430, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final completer = Completer<SessionModel>();
        final fakeRepo = FakeSessionRepository()
          ..draftSessions = [
            _makeSession(id: 'd1', title: 'Draft One', totalPaise: 10000),
            _makeSession(id: 'd2', title: 'Draft Two', totalPaise: 20000),
            _makeSession(id: 'd3', title: 'Draft Three', totalPaise: 30000),
            _makeSession(
              id: 'd4',
              title: 'Draft Four',
              subtotalPaise: 30000,
              taxPaise: 1500,
              totalPaise: 31500,
            ),
          ]
          ..onFetchSession = (_) => completer.future;

        final fakeStorage = FakeFlutterSecureStorage();
        final secureStorageService = SecureStorageService(storage: fakeStorage);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRepositoryProvider.overrideWithValue(fakeRepo),
              secureStorageServiceProvider.overrideWithValue(
                secureStorageService,
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const HomeScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('draft_splits_view_more_btn')),
        );
        await tester.pumpAndSettle();

        final card = find.byKey(const ValueKey('all_draft_split_card_d4'));
        await tester.tap(card);
        await tester.pump();

        // Full list page remains open and shows inline spinner inside the tapped card
        expect(find.text(AppStrings.draftSplitsAllTitle), findsOneWidget);
        expect(
          find.descendant(
            of: card,
            matching: find.byType(SpliqoProgressIndicator),
          ),
          findsOneWidget,
        );

        completer.complete(
          _makeSession(
            id: 'd4',
            title: 'Draft Four',
            subtotalPaise: 30000,
            taxPaise: 1500,
            totalPaise: 31500,
            items: const [
              BillItemModel(
                id: 'i4',
                sessionId: 'd4',
                position: 0,
                name: 'Paneer Tikka',
                pricePaise: 30000,
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(FoodBillFormScreen), findsOneWidget);
        expect(find.text('Draft Four'), findsOneWidget);
        expect(find.text('Paneer Tikka'), findsOneWidget);
      },
    );

    testWidgets(
      'shows up to 3 active splits inline and opens scrollable All Active Splits page when > 3',
      (tester) async {
        tester.view.physicalSize = const Size(430, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        ActiveSessionSummary makeActive(String id, String title) =>
            ActiveSessionSummary(
              session: _makeSession(
                id: id,
                title: title,
                totalPaise: 15000,
                status: SessionStatus.active,
              ),
              myRole: ParticipantRole.host,
              participantCount: 2,
              completedCount: 0,
              mySelectionCompleted: false,
            );

        final fakeRepo = FakeSessionRepository()
          ..activeSessionSummaries = [
            makeActive('a1', 'Active One'),
            makeActive('a2', 'Active Two'),
            makeActive('a3', 'Active Three'),
          ];

        await tester.pumpWidget(
          ProviderScope(
            overrides: [sessionRepositoryProvider.overrideWithValue(fakeRepo)],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const HomeScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Active One'), findsOneWidget);
        expect(find.text('Active Two'), findsOneWidget);
        expect(find.text('Active Three'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('active_splits_view_more_btn')),
          findsNothing,
        );

        // Now test with 12 active splits to verify scrolling to the very end
        final manyRepo = FakeSessionRepository()
          ..activeSessionSummaries = [
            for (var i = 1; i <= 12; i++) makeActive('a$i', 'Active Item $i'),
          ];

        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey('many_active_scope'),
            overrides: [sessionRepositoryProvider.overrideWithValue(manyRepo)],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const HomeScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Active Item 1'), findsOneWidget);
        expect(find.text('Active Item 3'), findsOneWidget);
        expect(find.text('Active Item 4'), findsNothing);
        expect(find.text('12 live'), findsOneWidget);

        final activeViewMore = find.byKey(
          const ValueKey('active_splits_view_more_btn'),
        );
        await tester.ensureVisible(activeViewMore);
        await tester.pumpAndSettle();
        expect(
          find.text('${AppStrings.activeSplitsViewMore} (9)'),
          findsOneWidget,
        );

        await tester.tap(activeViewMore);
        await tester.pumpAndSettle();

        expect(find.byType(HomeSplitsListScreen), findsOneWidget);
        expect(find.text(AppStrings.activeSplitsAllTitle), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('Active Item 12'),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Active Item 12'), findsOneWidget);
      },
    );

    testWidgets(
      'tapping a draft fetches full session and resumes it in FoodBillFormScreen',
      (tester) async {
        tester.view.physicalSize = const Size(430, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final summaryDraft = _makeSession(
          id: 'draft-resume-1',
          title: 'Paragon Dinner #INV-77',
          subtotalPaise: 40000,
          taxPaise: 2000,
          totalPaise: 42000,
        );
        final fullDraft = _makeSession(
          id: 'draft-resume-1',
          title: 'Paragon Dinner #INV-77',
          subtotalPaise: 40000,
          taxPaise: 2000,
          totalPaise: 42000,
          billMetadata: const {'Invoice No': 'INV-77'},
          items: const [
            BillItemModel(
              id: 'i1',
              sessionId: 'draft-resume-1',
              position: 0,
              name: 'Fish Curry',
              pricePaise: 40000,
            ),
          ],
        );

        final fakeRepo = FakeSessionRepository()
          ..draftSessions = [summaryDraft]
          ..sessionsById = {'draft-resume-1': fullDraft};

        final fakeStorage = FakeFlutterSecureStorage();
        final secureStorageService = SecureStorageService(storage: fakeStorage);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRepositoryProvider.overrideWithValue(fakeRepo),
              secureStorageServiceProvider.overrideWithValue(
                secureStorageService,
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const HomeScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('draft_split_card_draft-resume-1')),
        );
        await tester.pumpAndSettle();

        expect(fakeRepo.lastFetchedSessionId, equals('draft-resume-1'));
        expect(find.byType(FoodBillFormScreen), findsOneWidget);
        expect(find.text('Resume editing your saved draft'), findsOneWidget);
        expect(find.text('Paragon Dinner #INV-77'), findsOneWidget);
        expect(find.text('Fish Curry'), findsOneWidget);
        expect(find.text('₹420.00'), findsWidgets);
        // 2000 is exact 5% of 40000 -> inferred slab 5%
        expect(find.text('CGST 2.5%'), findsOneWidget);
      },
    );

    test('hostDraftSessionsProvider excludes non-draft sessions', () async {
      final fakeRepo = FakeSessionRepository()
        ..draftSessions = [
          _makeSession(id: 'd1', title: 'Keep Draft', totalPaise: 10000),
          _makeSession(
            id: 'a1',
            title: 'Drop Active',
            totalPaise: 10000,
            status: SessionStatus.active,
          ),
          _makeSession(
            id: 'f1',
            title: 'Drop Finalized',
            totalPaise: 10000,
            status: SessionStatus.finalized,
          ),
        ];

      final container = ProviderContainer(
        overrides: [sessionRepositoryProvider.overrideWithValue(fakeRepo)],
      );
      addTearDown(container.dispose);

      final result = await container.read(hostDraftSessionsProvider.future);
      expect(result.map((s) => s.id).toList(), equals(['d1']));
    });

    testWidgets(
      'deleting a resumed draft removes it from Home Draft Splits and hides section',
      (tester) async {
        tester.view.physicalSize = const Size(430, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final draft = _makeSession(
          id: 'draft-del-1',
          title: 'Temp Lunch Draft',
          subtotalPaise: 30000,
          taxPaise: 1500,
          totalPaise: 31500,
          items: const [
            BillItemModel(
              id: 'i1',
              sessionId: 'draft-del-1',
              position: 0,
              name: 'Veg Thali',
              pricePaise: 30000,
            ),
          ],
        );

        final fakeRepo = FakeSessionRepository()
          ..draftSessions = [draft]
          ..sessionsById = {'draft-del-1': draft};

        final fakeStorage = FakeFlutterSecureStorage();
        final secureStorageService = SecureStorageService(storage: fakeStorage);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRepositoryProvider.overrideWithValue(fakeRepo),
              secureStorageServiceProvider.overrideWithValue(
                secureStorageService,
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const HomeScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text(AppStrings.draftSplitsTitle), findsOneWidget);
        expect(find.text('Temp Lunch Draft'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('draft_split_card_draft-del-1')),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('food_bill_delete_btn')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('food_bill_confirm_delete_btn')),
        );
        await tester.pumpAndSettle();

        expect(fakeRepo.deletedSessionIds, equals(['draft-del-1']));
        expect(find.byType(HomeScreen), findsOneWidget);
        expect(find.text(AppStrings.draftSplitsTitle), findsNothing);
        expect(find.text('Temp Lunch Draft'), findsNothing);
      },
    );
  });

  group('Active Splits finalized settlement retention', () {
    test('shouldShowInActiveSplits matches host & participant rules', () {
      // active & reviewing always stay
      expect(
        SessionRepository.shouldShowInActiveSplits(
          status: SessionStatus.active,
          isHost: false,
          myPayPreference: PayPreference.payLater,
          myPayStatus: PayStatus.paid,
          unsettledCount: 0,
        ),
        isTrue,
      );
      expect(
        SessionRepository.shouldShowInActiveSplits(
          status: SessionStatus.reviewing,
          isHost: true,
          myPayPreference: PayPreference.undecided,
          myPayStatus: PayStatus.paid,
          unsettledCount: 0,
        ),
        isTrue,
      );

      // guest finalized: stays while unpaid or pending
      expect(
        SessionRepository.shouldShowInActiveSplits(
          status: SessionStatus.finalized,
          isHost: false,
          myPayPreference: PayPreference.undecided,
          myPayStatus: PayStatus.unpaid,
          unsettledCount: 0,
        ),
        isTrue,
      );
      expect(
        SessionRepository.shouldShowInActiveSplits(
          status: SessionStatus.finalized,
          isHost: false,
          myPayPreference: PayPreference.payToHost,
          myPayStatus: PayStatus.pending,
          unsettledCount: 0,
        ),
        isTrue,
      );
      expect(
        SessionRepository.shouldShowInActiveSplits(
          status: SessionStatus.finalized,
          isHost: false,
          myPayPreference: PayPreference.payRestaurant,
          myPayStatus: PayStatus.pending,
          unsettledCount: 0,
        ),
        isTrue,
      );

      // guest finalized: leaves Active once confirmed paid OR pay_later
      expect(
        SessionRepository.shouldShowInActiveSplits(
          status: SessionStatus.finalized,
          isHost: false,
          myPayPreference: PayPreference.payToHost,
          myPayStatus: PayStatus.paid,
          unsettledCount: 0,
        ),
        isFalse,
      );
      expect(
        SessionRepository.shouldShowInActiveSplits(
          status: SessionStatus.finalized,
          isHost: false,
          myPayPreference: PayPreference.payLater,
          myPayStatus: PayStatus.unpaid,
          unsettledCount: 0,
        ),
        isFalse,
      );

      // host finalized: stays while any non-host is unsettled; leaves when 0
      expect(
        SessionRepository.shouldShowInActiveSplits(
          status: SessionStatus.finalized,
          isHost: true,
          myPayPreference: PayPreference.undecided,
          myPayStatus: PayStatus.paid,
          unsettledCount: 1,
        ),
        isTrue,
      );
      expect(
        SessionRepository.shouldShowInActiveSplits(
          status: SessionStatus.finalized,
          isHost: true,
          myPayPreference: PayPreference.undecided,
          myPayStatus: PayStatus.paid,
          unsettledCount: 0,
        ),
        isFalse,
      );

      // cancelled never shown in Active Splits
      expect(
        SessionRepository.shouldShowInActiveSplits(
          status: SessionStatus.cancelled,
          isHost: true,
          myPayPreference: PayPreference.undecided,
          myPayStatus: PayStatus.unpaid,
          unsettledCount: 2,
        ),
        isFalse,
      );
    });

    testWidgets(
      'shows finalized pending confirmation split and routes tap to SettlementScreen',
      (tester) async {
        final finalizedGuestSession = _makeSession(
          id: 'fin-guest-1',
          title: 'Paragon Dinner',
          totalPaise: 90000,
          status: SessionStatus.finalized,
        );
        final finalizedHostSession = _makeSession(
          id: 'fin-host-1',
          title: 'Friday Brunch',
          totalPaise: 120000,
          status: SessionStatus.finalized,
        );
        final fakeRepo = FakeSessionRepository()
          ..activeSessionSummaries = [
            ActiveSessionSummary(
              session: finalizedGuestSession,
              myRole: ParticipantRole.participant,
              participantCount: 3,
              completedCount: 3,
              mySelectionCompleted: true,
              myPayPreference: PayPreference.payToHost,
              myPayStatus: PayStatus.pending,
            ),
            ActiveSessionSummary(
              session: finalizedHostSession,
              myRole: ParticipantRole.host,
              participantCount: 2,
              completedCount: 2,
              mySelectionCompleted: true,
              myPayStatus: PayStatus.paid,
              unsettledCount: 1,
              pendingConfirmationCount: 1,
            ),
          ];

        final guestRoomState = SessionRoomState(
          session: finalizedGuestSession,
          participants: const [
            ParticipantModel(
              id: 'p-host',
              sessionId: 'fin-guest-1',
              userId: 'host-1',
              role: ParticipantRole.host,
              displayName: 'Host',
            ),
            ParticipantModel(
              id: 'p-guest',
              sessionId: 'fin-guest-1',
              userId: 'guest-1',
              role: ParticipantRole.participant,
              displayName: 'Guest',
            ),
          ],
          settlements: const [
            SettlementModel(
              participantId: 'p-guest',
              sessionId: 'fin-guest-1',
              finalAmountPaise: 30000,
              payPreference: PayPreference.payToHost,
              payStatus: PayStatus.pending,
            ),
          ],
          currentParticipantId: 'p-guest',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRepositoryProvider.overrideWithValue(fakeRepo),
              sessionRoomProvider('fin-guest-1').overrideWith(
                () => TestSessionRoomNotifier('fin-guest-1', guestRoomState),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: const HomeScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Paragon Dinner'), findsOneWidget);
        expect(find.text(AppStrings.activeSplitPendingPill), findsOneWidget);
        expect(find.text('Waiting for host to confirm'), findsOneWidget);

        expect(find.text('Friday Brunch'), findsOneWidget);
        expect(find.text(AppStrings.activeSplitConfirmPill), findsOneWidget);
        expect(find.text('1 awaiting confirmation'), findsOneWidget);

        await tester.tap(find.text('Paragon Dinner'));
        await tester.pumpAndSettle();

        expect(find.byType(SettlementScreen), findsOneWidget);
      },
    );
  });
}
