import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/theme/app_theme.dart';
import 'package:spliqo/domain/models/event_models.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/presentation/screens/casual_purchase_screen.dart';
import 'package:spliqo/presentation/screens/event_detail_screen.dart';
import 'package:spliqo/presentation/screens/event_ticket_screen.dart';
import 'package:spliqo/presentation/screens/events_hub_screen.dart';
import 'package:spliqo/presentation/widgets/others_category_dialog.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/event_providers.dart';
import 'package:spliqo/state/event_realtime.dart';

class _FakeAuthNotifier extends AuthNotifier {
  @override
  AppAuthState build() => const AppAuthState(
    user: UserModel(id: 'u1', email: 'alice@spliqo.test', displayName: 'Alice'),
  );
}

void main() {
  testWidgets('OthersCategoryDialog renders all 3 sub-flows', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const Scaffold(body: Center(child: OthersCategoryDialog())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(AppStrings.othersDialogTitle), findsOneWidget);
    expect(find.text(AppStrings.othersSubEventsTitle), findsOneWidget);
    expect(find.text(AppStrings.othersSubTicketsTitle), findsOneWidget);
    expect(find.text(AppStrings.othersSubPurchasesTitle), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'CasualPurchaseScreen shows 4 split modes, exclude payer & split checkout',
    (tester) async {
      tester.view.physicalSize = const Size(430, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [authNotifierProvider.overrideWith(_FakeAuthNotifier.new)],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const CasualPurchaseScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Equal'), findsOneWidget);
      expect(find.text('Shares'), findsOneWidget);
      expect(find.text('Exact ₹'), findsOneWidget);
      expect(find.text('%'), findsOneWidget);
      expect(find.text('Exclude me from split'), findsOneWidget);
      expect(find.text('Split payment at checkout'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'EventTicketScreen separates Seat Tier Tickets, F&B Add-ons and Convenience Fees',
    (tester) async {
      tester.view.physicalSize = const Size(430, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [authNotifierProvider.overrideWith(_FakeAuthNotifier.new)],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const EventTicketScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Seat Tier Tickets'), findsOneWidget);
      expect(find.textContaining('F&B & Add-ons'), findsOneWidget);
      expect(find.text('Convenience Fees & Offers'), findsOneWidget);
      expect(find.text('Per Ticket Holder'), findsOneWidget);
      expect(find.text('Proportional'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('EventsHubScreen hides New Event FAB when 0 events exist', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventRealtimeEnabledProvider.overrideWithValue(false),
          eventsHubProvider.overrideWith((ref) async => const EventsHubModel()),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: const EventsHubScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No events yet'), findsOneWidget);
    expect(find.text('Create Event'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'EventDetailScreen renders Net Balance Trust UX above Simplified Transfers',
    (tester) async {
      const detail = EventDetailModel(
        id: 'ev1',
        title: 'Munnar Trip',
        iconKey: 'trip',
        createdBy: 'u1',
        status: EventStatus.settling,
        simplifyDebts: true,
        isOrganizer: true,
        totalSpendPaise: 90000,
        unresolvedSessionCount: 0,
        finalizedSessionCount: 2,
        totalSettlementCount: 1,
        paidSettlementCount: 0,
        pendingSettlementCount: 0,
        members: [
          EventMemberModel(
            id: 'm1',
            eventId: 'ev1',
            userId: 'u1',
            role: ParticipantRole.host,
            displayName: 'Alice',
            isActive: true,
            isPlaceholder: false,
            joinedAt: '',
          ),
          EventMemberModel(
            id: 'm2',
            eventId: 'ev1',
            userId: 'u2',
            role: ParticipantRole.participant,
            displayName: 'Bob',
            isActive: true,
            isPlaceholder: false,
            joinedAt: '',
          ),
        ],
        netBalances: [
          EventNetBalanceModel(
            memberId: 'm1',
            userId: 'u1',
            displayName: 'Alice',
            paidPaise: 90000,
            consumedPaise: 45000,
            netPaise: 45000,
          ),
          EventNetBalanceModel(
            memberId: 'm2',
            userId: 'u2',
            displayName: 'Bob',
            paidPaise: 0,
            consumedPaise: 45000,
            netPaise: -45000,
          ),
        ],
        settlements: [
          EventSettlementModel(
            id: 'es1',
            eventId: 'ev1',
            fromMemberId: 'm2',
            toMemberId: 'm1',
            fromUserId: 'u2',
            toUserId: 'u1',
            fromName: 'Bob',
            toName: 'Alice',
            amountPaise: 45000,
            payStatus: PayStatus.unpaid,
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            eventRealtimeEnabledProvider.overrideWithValue(false),
            authNotifierProvider.overrideWith(_FakeAuthNotifier.new),
            eventDetailProvider('ev1').overrideWith((ref) async => detail),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const EventDetailScreen(eventId: 'ev1'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Net Balances'), findsOneWidget);
      expect(find.text('Final'), findsOneWidget);
      expect(
        find.textContaining('Paid ₹900.00 − Share ₹450.00'),
        findsOneWidget,
      );
      expect(find.text('Simplified Transfers (1)'), findsOneWidget);
      expect(find.text('Bob → Alice'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
