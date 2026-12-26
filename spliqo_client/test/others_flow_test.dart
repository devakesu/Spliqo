import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/feature_flags.dart';
import 'package:spliqo/core/router/route_paths.dart';
import 'package:spliqo/core/router/session_destination.dart';
import 'package:spliqo/core/theme/app_theme.dart';
import 'package:spliqo/domain/models/event_models.dart';
import 'package:spliqo/domain/models/event_ticket_models.dart';
import 'package:spliqo/domain/models/parse_receipt_result.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/presentation/screens/casual_purchase_screen.dart';
import 'package:spliqo/presentation/screens/event_detail_screen.dart';
import 'package:spliqo/presentation/screens/event_ticket_screen.dart';
import 'package:spliqo/presentation/screens/events_hub_screen.dart';
import 'package:spliqo/presentation/screens/food_bill_form_screen.dart';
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
          overrides: [
            eventRealtimeEnabledProvider.overrideWithValue(false),
            authNotifierProvider.overrideWith(_FakeAuthNotifier.new),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const CasualPurchaseScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Quick Categories'), findsOneWidget);
      expect(find.text('Groceries'), findsOneWidget);
      expect(find.text('Blinkit'), findsOneWidget);
      expect(find.text('Gift'), findsOneWidget);
      expect(find.text('Shopping'), findsOneWidget);
      expect(find.text('Quick IOU'), findsOneWidget);
      expect(find.text('Scan'), findsOneWidget);
      expect(find.text('Itemize'), findsOneWidget);
      expect(find.text('QR'), findsOneWidget);
      expect(find.text('Contacts'), findsOneWidget);
      expect(find.text(AppStrings.foodBillUnsavedPill), findsOneWidget);
      expect(find.byIcon(Icons.person_off_rounded), findsOneWidget);
      expect(find.byIcon(Icons.call_split_rounded), findsOneWidget);
      expect(find.text('Equal'), findsOneWidget);
      expect(find.text('Shares'), findsOneWidget);
      expect(find.text('Exact ₹'), findsOneWidget);
      expect(find.text('%'), findsOneWidget);
      expect(find.text('Exclude me from split'), findsOneWidget);
      expect(find.text('Split payment at checkout'), findsOneWidget);
      expect(find.text('Payout UPI'), findsOneWidget);
      expect(find.text('Tap to select payout UPI'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'FoodBillFormScreen shows purchase copy and pre-fills initialParsedResult',
    (tester) async {
      const parsedSession = SessionModel(
        id: 'sess-p1',
        hostId: 'u1',
        title: 'Blinkit Order',
        category: SessionCategory.otherPurchase,
        currency: 'INR',
        subtotalPaise: 25000,
        taxPaise: 0,
        serviceChargePaise: 0,
        discountPaise: 0,
        roundOffPaise: 0,
        totalPaise: 25000,
        status: SessionStatus.draft,
        revision: 1,
        items: [
          BillItemModel(
            id: 'i1',
            sessionId: 'sess-p1',
            position: 0,
            name: 'Milk',
            pricePaise: 25000,
          ),
        ],
      );
      const parsed = ParseReceiptResult(
        session: parsedSession,
        parsedItems: [
          ParsedGroupItemModel(
            name: 'Milk',
            quantity: 1,
            unitPricePaise: 25000,
            lineTotalPaise: 25000,
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            eventRealtimeEnabledProvider.overrideWithValue(false),
            authNotifierProvider.overrideWith(_FakeAuthNotifier.new),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const FoodBillFormScreen(
              args: FoodBillRouteArgs(
                mode: FoodBillEntryMode.manual,
                category: 'other_purchase',
                initialParsedResult: parsed,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Purchase Bill Details'), findsOneWidget);
      expect(find.text('Verify scanned bill & GST'), findsOneWidget);
      expect(find.text('Store or Bill Name'), findsOneWidget);
      expect(find.text('Blinkit Order'), findsOneWidget);
      expect(find.text('Milk'), findsOneWidget);
      expect(find.text('Add Item'), findsOneWidget);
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
          overrides: [
            eventRealtimeEnabledProvider.overrideWithValue(false),
            authNotifierProvider.overrideWith(_FakeAuthNotifier.new),
          ],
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
      expect(find.text('Participants (1)'), findsOneWidget);
      expect(find.text('Guests (1)'), findsNothing);
      expect(find.text('QR'), findsOneWidget);
      expect(find.text('Contacts'), findsOneWidget);
      expect(find.text(AppStrings.foodBillUnsavedPill), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'EventTicketScreen groups expanded ticket and F&B quantities on resume and active otherTicket routes to room',
    (tester) async {
      tester.view.physicalSize = const Size(430, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // Active other_ticket must always route to the claiming room even for host.
      final target = sessionDestinationRoute(
        sessionId: 'tk-active-1',
        category: SessionCategory.otherTicket,
        status: SessionStatus.active,
        isHost: true,
      );
      expect(target.goRoutePath, AppRoutes.otherTicketsSession('tk-active-1'));

      const draft = SessionModel(
        id: 'tk-draft-1',
        hostId: 'u1',
        title: 'Dune IMAX',
        category: SessionCategory.otherTicket,
        currency: 'INR',
        subtotalPaise: 160000,
        taxPaise: 0,
        serviceChargePaise: 0,
        discountPaise: 0,
        roundOffPaise: 0,
        totalPaise: 160000,
        status: SessionStatus.draft,
        revision: 2,
        items: [
          BillItemModel(
            id: 't1',
            sessionId: 'tk-draft-1',
            position: 0,
            name: 'Gold',
            pricePaise: 35000,
            itemKind: BillItemKind.eventTicket,
          ),
          BillItemModel(
            id: 't2',
            sessionId: 'tk-draft-1',
            position: 1,
            name: 'Gold',
            pricePaise: 35000,
            itemKind: BillItemKind.eventTicket,
          ),
          BillItemModel(
            id: 'a1',
            sessionId: 'tk-draft-1',
            position: 2,
            name: 'Large Popcorn',
            pricePaise: 45000,
            itemKind: BillItemKind.addon,
          ),
          BillItemModel(
            id: 'a2',
            sessionId: 'tk-draft-1',
            position: 3,
            name: 'Large Popcorn',
            pricePaise: 45000,
            itemKind: BillItemKind.addon,
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            eventRealtimeEnabledProvider.overrideWithValue(false),
            authNotifierProvider.overrideWith(_FakeAuthNotifier.new),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const EventTicketScreen(
              args: EventTicketRouteArgs(initialSession: draft),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Seat Tier Tickets (2)'), findsOneWidget);
      expect(find.text('F&B & Add-ons (2)'), findsOneWidget);
      expect(find.text('2 × ₹350.00'), findsOneWidget);
      expect(find.text('₹700.00'), findsOneWidget);
      expect(find.text('2 × ₹450.00'), findsOneWidget);
      expect(find.text('₹900.00'), findsOneWidget);
      expect(find.text(AppStrings.foodBillDraftSavedPill), findsOneWidget);
    },
  );

  testWidgets(
    'OthersCategoryDialog marks Events & Group Trips as Coming Soon and blocks navigation',
    (tester) async {
      OthersSubCategory? poppedResult;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  poppedResult = await OthersCategoryDialog.show(context);
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text(AppStrings.comingSoonBadge), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('others_option_events')));
      await tester.pumpAndSettle();

      expect(poppedResult, isNull);
      expect(find.byType(OthersCategoryDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'EventsHubScreen shows Coming Soon gate by default when events feature is disabled',
    (tester) async {
      var hubFetched = false;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            eventRealtimeEnabledProvider.overrideWithValue(false),
            eventsHubProvider.overrideWith((ref) async {
              hubFetched = true;
              return const EventsHubModel();
            }),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const EventsHubScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(AppStrings.comingSoonBadge), findsNWidgets(2));
      expect(find.text(AppStrings.eventsComingSoonMessage), findsOneWidget);
      expect(hubFetched, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('EventsHubScreen hides New Event FAB when 0 events exist', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          // DEFERRED: Enable events explicitly to regression-test deferred UI.
          eventsFeatureEnabledProvider.overrideWithValue(true),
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
            // DEFERRED: Enable events explicitly to regression-test deferred UI.
            eventsFeatureEnabledProvider.overrideWithValue(true),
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
