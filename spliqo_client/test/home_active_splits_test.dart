import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/theme/app_theme.dart';
import 'package:spliqo/data/repositories/session_repository.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/presentation/screens/home_screen.dart';
import 'package:spliqo/state/session_providers.dart';

import 'flow_test.dart';

void main() {
  testWidgets(
    'Home displays live Active Splits with role badges, progress, and Draft Splits above them',
    (tester) async {
      tester.view.physicalSize = const Size(430, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const draft = SessionModel(
        id: 'draft-1',
        hostId: 'u-host',
        title: 'Cafe Draft',
        currency: 'INR',
        subtotalPaise: 20000,
        taxPaise: 0,
        serviceChargePaise: 0,
        discountPaise: 0,
        roundOffPaise: 0,
        totalPaise: 20000,
        status: SessionStatus.draft,
        revision: 1,
      );
      const liveHost = SessionModel(
        id: 'live-1',
        hostId: 'u-host',
        title: 'Paragon Dinner',
        currency: 'INR',
        subtotalPaise: 100000,
        taxPaise: 5000,
        serviceChargePaise: 0,
        discountPaise: 0,
        roundOffPaise: 0,
        totalPaise: 105000,
        status: SessionStatus.active,
        revision: 2,
      );
      const liveGuest = SessionModel(
        id: 'live-2',
        hostId: 'u-other',
        title: 'Goa Road Trip',
        currency: 'INR',
        subtotalPaise: 250000,
        taxPaise: 0,
        serviceChargePaise: 0,
        discountPaise: 0,
        roundOffPaise: 0,
        totalPaise: 250000,
        status: SessionStatus.reviewing,
        revision: 3,
      );

      final fakeRepo = FakeSessionRepository()
        ..draftSessions = [draft]
        ..activeSessionSummaries = const [
          ActiveSessionSummary(
            session: liveHost,
            myRole: ParticipantRole.host,
            participantCount: 4,
            completedCount: 1,
            mySelectionCompleted: false,
          ),
          ActiveSessionSummary(
            session: liveGuest,
            myRole: ParticipantRole.participant,
            participantCount: 3,
            completedCount: 3,
            mySelectionCompleted: true,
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

      expect(find.text('2 live'), findsOneWidget);
      expect(find.text('Paragon Dinner'), findsOneWidget);
      expect(find.text('Goa Road Trip'), findsOneWidget);
      expect(find.text(AppStrings.activeSplitLivePill), findsOneWidget);
      expect(find.text(AppStrings.activeSplitReviewingPill), findsOneWidget);
      expect(find.text(AppStrings.activeSplitHostBadge), findsOneWidget);
      expect(find.text(AppStrings.activeSplitJoinedBadge), findsOneWidget);
      expect(find.text('4 joined · 1/4 done'), findsOneWidget);
      expect(find.text('3 joined · 3/3 done'), findsOneWidget);
      expect(find.text(AppStrings.noActiveSessions), findsNothing);

      final draftY = tester
          .getTopLeft(find.text(AppStrings.draftSplitsTitle))
          .dy;
      final activeY = tester
          .getTopLeft(find.text(AppStrings.activeSessionsTitle))
          .dy;
      expect(draftY, lessThan(activeY));
    },
  );

  testWidgets(
    'Host sees unsettled finalized splits in Active Splits with Confirm/Settling pills',
    (tester) async {
      tester.view.physicalSize = const Size(430, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const finalizedUnsettled = SessionModel(
        id: 'fin-1',
        hostId: 'u-host',
        title: 'Blueleaf Bistro',
        currency: 'INR',
        subtotalPaise: 100000,
        taxPaise: 5000,
        serviceChargePaise: 0,
        discountPaise: 0,
        roundOffPaise: 0,
        totalPaise: 105000,
        status: SessionStatus.finalized,
        revision: 4,
      );

      final fakeRepo = FakeSessionRepository()
        ..activeSessionSummaries = const [
          ActiveSessionSummary(
            session: finalizedUnsettled,
            myRole: ParticipantRole.host,
            participantCount: 3,
            completedCount: 3,
            mySelectionCompleted: true,
            myPayStatus: PayStatus.paid,
            unsettledCount: 2,
            pendingConfirmationCount: 1,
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

      expect(find.text('Blueleaf Bistro'), findsOneWidget);
      expect(find.text(AppStrings.activeSplitConfirmPill), findsOneWidget);
      expect(find.text('1 awaiting confirmation'), findsOneWidget);

      // Verify visibility rules: host sees finalized split while unsettledCount > 0,
      // and hides it once every guest is confirmed paid or marked pay_later (unsettledCount == 0).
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
    },
  );

  testWidgets(
    'Unaccepted Travel invite shows Travel + Not accepted yet badges and opens confirmation sheet',
    (tester) async {
      tester.view.physicalSize = const Size(430, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const travelSession = SessionModel(
        id: 'travel-1',
        hostId: 'u-host',
        title: 'Kochi Express',
        category: SessionCategory.travelTransit,
        currency: 'INR',
        subtotalPaise: 90000,
        taxPaise: 0,
        serviceChargePaise: 0,
        discountPaise: 0,
        roundOffPaise: 0,
        totalPaise: 90000,
        status: SessionStatus.active,
        revision: 1,
        billMetadata: {'transit_type': 'train'},
      );

      final fakeRepo = FakeSessionRepository()
        ..sessionsById = {'travel-1': travelSession}
        ..activeSessionSummaries = const [
          ActiveSessionSummary(
            session: travelSession,
            myRole: ParticipantRole.participant,
            participantCount: 2,
            completedCount: 1,
            mySelectionCompleted: false,
            myAccepted: false,
            hostDisplayName: 'Deva',
            myAssignedItemNames: ['ALLP → EKLM'],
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

      expect(find.text('Kochi Express'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('active_split_card_travel-1')),
          matching: find.text(AppStrings.travelCategoryBadge),
        ),
        findsNothing,
      );
      expect(find.text(AppStrings.activeSplitNotAcceptedPill), findsOneWidget);
      expect(find.text('ALLP → EKLM'), findsOneWidget);

      await tester.tap(find.text('Kochi Express'));
      await tester.pumpAndSettle();

      expect(find.text(AppStrings.travelInviteSheetTitle), findsOneWidget);
      expect(find.text('Hosted by Deva'), findsOneWidget);
      expect(find.text('Accept & Continue'), findsOneWidget);
    },
  );

  testWidgets(
    'Shows Active Splits above Draft Splits when an active split is newer',
    (tester) async {
      tester.view.physicalSize = const Size(430, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final now = DateTime(2026, 12, 25, 20, 0);
      final olderDraft = SessionModel(
        id: 'draft-old',
        hostId: 'u-host',
        title: 'Older Draft',
        currency: 'INR',
        subtotalPaise: 20000,
        taxPaise: 0,
        serviceChargePaise: 0,
        discountPaise: 0,
        roundOffPaise: 0,
        totalPaise: 20000,
        status: SessionStatus.draft,
        revision: 1,
        updatedAt: now.subtract(const Duration(hours: 2)),
      );
      final newerActive = SessionModel(
        id: 'live-new',
        hostId: 'u-host',
        title: 'Newer Active',
        currency: 'INR',
        subtotalPaise: 50000,
        taxPaise: 0,
        serviceChargePaise: 0,
        discountPaise: 0,
        roundOffPaise: 0,
        totalPaise: 50000,
        status: SessionStatus.active,
        revision: 1,
        updatedAt: now,
      );

      final fakeRepo = FakeSessionRepository()
        ..draftSessions = [olderDraft]
        ..activeSessionSummaries = [
          ActiveSessionSummary(
            session: newerActive,
            myRole: ParticipantRole.host,
            participantCount: 2,
            completedCount: 0,
            mySelectionCompleted: false,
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

      final draftY = tester
          .getTopLeft(find.text(AppStrings.draftSplitsTitle))
          .dy;
      final activeY = tester
          .getTopLeft(find.text(AppStrings.activeSessionsTitle))
          .dy;
      expect(activeY, lessThan(draftY));
    },
  );

  testWidgets('Shows Draft Splits above Active Splits when a draft is newer', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime(2026, 12, 25, 20, 0);
    final newerDraft = SessionModel(
      id: 'draft-new',
      hostId: 'u-host',
      title: 'Newer Draft',
      currency: 'INR',
      subtotalPaise: 20000,
      taxPaise: 0,
      serviceChargePaise: 0,
      discountPaise: 0,
      roundOffPaise: 0,
      totalPaise: 20000,
      status: SessionStatus.draft,
      revision: 1,
      updatedAt: now,
    );
    final olderActive = SessionModel(
      id: 'live-old',
      hostId: 'u-host',
      title: 'Older Active',
      currency: 'INR',
      subtotalPaise: 50000,
      taxPaise: 0,
      serviceChargePaise: 0,
      discountPaise: 0,
      roundOffPaise: 0,
      totalPaise: 50000,
      status: SessionStatus.active,
      revision: 1,
      createdAt: now.subtract(const Duration(hours: 3)),
    );

    final fakeRepo = FakeSessionRepository()
      ..draftSessions = [newerDraft]
      ..activeSessionSummaries = [
        ActiveSessionSummary(
          session: olderActive,
          myRole: ParticipantRole.host,
          participantCount: 2,
          completedCount: 0,
          mySelectionCompleted: false,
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

    final draftY = tester.getTopLeft(find.text(AppStrings.draftSplitsTitle)).dy;
    final activeY = tester
        .getTopLeft(find.text(AppStrings.activeSessionsTitle))
        .dy;
    expect(draftY, lessThan(activeY));
  });

  testWidgets(
    'Home draft cards show BILL NEEDED badge only for variable subscription drafts',
    (tester) async {
      tester.view.physicalSize = const Size(430, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final now = DateTime(2026, 12, 26, 13, 55);
      final varDraft = SessionModel(
        id: 'sub-draft-1',
        hostId: 'u-host',
        title: 'Electricity (2027-03)',
        category: SessionCategory.subscription,
        templateId: 'tpl-elec',
        currency: 'INR',
        subtotalPaise: 0,
        taxPaise: 0,
        serviceChargePaise: 0,
        discountPaise: 0,
        roundOffPaise: 0,
        totalPaise: 0,
        status: SessionStatus.draft,
        revision: 1,
        updatedAt: now,
      );
      final foodDraft = SessionModel(
        id: 'food-draft-1',
        hostId: 'u-host',
        title: 'Lunch Draft',
        category: SessionCategory.food,
        currency: 'INR',
        subtotalPaise: 0,
        taxPaise: 0,
        serviceChargePaise: 0,
        discountPaise: 0,
        roundOffPaise: 0,
        totalPaise: 0,
        status: SessionStatus.draft,
        revision: 1,
        updatedAt: now.subtract(const Duration(minutes: 5)),
      );

      final fakeRepo = FakeSessionRepository()
        ..draftSessions = [varDraft, foodDraft];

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

      expect(find.text('Electricity (2027-03)'), findsOneWidget);
      expect(find.text('Lunch Draft'), findsOneWidget);
      expect(find.text('BILL NEEDED'), findsOneWidget);
    },
  );
}
