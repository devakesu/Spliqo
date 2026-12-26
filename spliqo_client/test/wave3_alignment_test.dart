import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/router/route_paths.dart';
import 'package:spliqo/core/router/session_destination.dart';
import 'package:spliqo/core/theme/app_theme.dart';
import 'package:spliqo/core/utils/session_terminology.dart';
import 'package:spliqo/core/utils/spliqo_invite_link.dart';
import 'package:spliqo/domain/models/parse_receipt_result.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/travel_ride_models.dart';
import 'package:spliqo/domain/models/travel_ticket_models.dart';
import 'package:spliqo/presentation/screens/active_room_screen.dart';
import 'package:spliqo/presentation/screens/food_bill_form_screen.dart';
import 'package:spliqo/presentation/screens/host_review_screen.dart';
import 'package:spliqo/presentation/screens/travel_participant_screen.dart';
import 'package:spliqo/presentation/screens/travel_ride_participant_screen.dart';
import 'package:spliqo/presentation/widgets/resolve_unclaimed_sheet.dart';
import 'package:spliqo/state/session_providers.dart';

import 'flow_test.dart';

class _PresetRoomNotifier extends SessionRoomNotifier {
  new(super.sessionId, this._initial);

  final SessionRoomState _initial;

  @override
  SessionRoomState build() => _initial;
}

void main() {
  group('SessionTerminology', () {
    test('provides accurate terminology and icons across all categories', () {
      const food = SessionTerminology(SessionCategory.food);
      const bus = SessionTerminology(
        SessionCategory.travelTransit,
        billMetadata: <String, String>{'transit_type': 'bus_metro'},
      );
      const train = SessionTerminology(
        SessionCategory.travelTransit,
        billMetadata: <String, String>{'transit_type': 'train'},
      );
      const auto = SessionTerminology(
        SessionCategory.travelRide,
        billMetadata: <String, String>{'vehicle_type': 'auto'},
      );
      const taxi = SessionTerminology(
        SessionCategory.travelRide,
        billMetadata: <String, String>{'vehicle_type': 'taxi'},
      );
      const selfDrive = SessionTerminology(
        SessionCategory.travelRide,
        billMetadata: <String, String>{'vehicle_type': 'self_drive'},
      );

      expect(food.categoryIcon, Icons.receipt_long_rounded);
      expect(food.serviceChargeRowLabel, 'Service Charge');
      expect(food.peopleSectionTitle, 'Table Participants');
      expect(food.paidDirectBadge, 'Paid Restaurant');
      expect(food.payDirectButtonLabel, 'Pay Directly to Restaurant');
      expect(food.inviteShareHint, contains('Pick what you had'));
      expect(food.inviteSubLabel, 'Food');

      expect(bus.categoryIcon, Icons.directions_transit_rounded);
      expect(bus.serviceChargeRowLabel, 'PG / Convenience Fee');
      expect(bus.peopleSectionTitle, 'Trip Travellers');
      expect(bus.paidDirectBadge, 'Paid Provider');
      expect(bus.payDirectButtonLabel, 'Pay Directly to Provider');
      expect(bus.inviteShareHint, isNot(contains('Pick what you had')));
      expect(bus.inviteSubLabel, 'Bus / Metro');
      expect(train.inviteSubLabel, 'Train');

      expect(auto.categoryIcon, Icons.local_taxi_rounded);
      expect(auto.serviceChargeRowLabel, 'Tolls & Other Charges');
      expect(auto.peopleSectionTitle, 'Ride Riders');
      expect(auto.paidDirectBadge, 'Paid Provider');
      expect(auto.payDirectButtonLabel, 'Pay Directly to Provider');
      expect(auto.inviteShareHint, isNot(contains('Pick what you had')));
      expect(auto.inviteSubLabel, 'Auto / Taxi');
      expect(taxi.inviteSubLabel, 'Taxi / Cab');
      expect(selfDrive.inviteSubLabel, 'Self-Drive');

      // Invite link share message delegates to SessionTerminology.
      final foodMsg = SpliqoInviteLink.buildShareMessage(
        hostName: 'Alice',
        sessionTitle: 'Dinner',
        inviteUrl: 'devakesu-spliqo://join/ABCDEFGH12345678',
      );
      final rideMsg = SpliqoInviteLink.buildShareMessage(
        hostName: 'Alice',
        sessionTitle: 'Airport Cab',
        inviteUrl: 'devakesu-spliqo://join/ABCDEFGH12345678',
        category: SessionCategory.travelRide,
      );
      expect(foodMsg, contains('Pick what you had'));
      expect(rideMsg, isNot(contains('Pick what you had')));
      expect(rideMsg, contains('select your stops'));
    });
  });

  group('sessionDestinationRoute matrix', () {
    test('routes every category × status × role without cross-flow mixups', () {
      const sid = 'sess-matrix-1';
      for (final category in SessionCategory.values) {
        for (final status in SessionStatus.values) {
          for (final isHost in const [true, false]) {
            final target = sessionDestinationRoute(
              sessionId: sid,
              category: category,
              status: status,
              isHost: isHost,
            );
            if (status == SessionStatus.finalized) {
              expect(target.goRoutePath, AppRoutes.settle(sid));
            } else if (status == SessionStatus.reviewing && isHost) {
              expect(target.goRoutePath, AppRoutes.review(sid));
            } else if (status == SessionStatus.draft) {
              if (category == SessionCategory.travelRide) {
                expect(target.goRoutePath, AppRoutes.travelRide);
                expect(target.extra, isA<TravelRideRouteArgs>());
              } else if (category == SessionCategory.travelTransit) {
                expect(target.goRoutePath, AppRoutes.travelTransit);
                expect(target.extra, isA<TravelTransitRouteArgs>());
              } else if (category == SessionCategory.subscription) {
                expect(
                  target.goRoutePath,
                  AppRoutes.subscriptionVariableCyclePath(sid),
                );
              } else if (category == SessionCategory.otherPurchase) {
                expect(target.goRoutePath, AppRoutes.otherPurchase);
              } else if (category == SessionCategory.otherTicket) {
                expect(target.goRoutePath, AppRoutes.otherTickets);
              } else {
                expect(target.goRoutePath, AppRoutes.foodBill);
                expect(target.extra, isA<FoodBillRouteArgs>());
              }
            } else if (category == SessionCategory.travelRide) {
              if (isHost && status == SessionStatus.active) {
                expect(target.goRoutePath, AppRoutes.travelRide);
                expect(target.extra, isA<TravelRideRouteArgs>());
              } else {
                expect(target.goRoutePath, AppRoutes.travelRideSession(sid));
              }
            } else if (category == SessionCategory.travelTransit) {
              if (isHost && status == SessionStatus.active) {
                expect(target.goRoutePath, AppRoutes.travelTransit);
                expect(target.extra, isA<TravelTransitRouteArgs>());
              } else {
                expect(target.goRoutePath, AppRoutes.travelSession(sid));
              }
            } else if (category == SessionCategory.subscription) {
              expect(target.goRoutePath, AppRoutes.settle(sid));
            } else if (category == SessionCategory.otherTicket) {
              expect(target.goRoutePath, AppRoutes.otherTicketsSession(sid));
            } else {
              expect(target.goRoutePath, AppRoutes.room(sid));
            }
          }
        }
      }
    });
  });

  group('Defensive cross-category guards', () {
    testWidgets(
      'TravelParticipantScreen redirects away when loaded with a food session',
      (tester) async {
        const foodSession = SessionModel(
          id: 'w3-food-1',
          hostId: 'u-host',
          title: 'Dinner',
          currency: 'INR',
          subtotalPaise: 10000,
          taxPaise: 0,
          serviceChargePaise: 0,
          discountPaise: 0,
          roundOffPaise: 0,
          totalPaise: 10000,
          status: SessionStatus.active,
          revision: 1,
        );
        const state = SessionRoomState(
          session: foodSession,
          participants: [
            ParticipantModel(
              id: 'p-guest',
              sessionId: 'w3-food-1',
              userId: 'u-guest',
              role: ParticipantRole.participant,
              displayName: 'Bob',
            ),
          ],
          currentParticipantId: 'p-guest',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRoomProvider('w3-food-1')
                  .overrideWith(() => _PresetRoomNotifier('w3-food-1', state)),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const MediaQuery(
                data: MediaQueryData(disableAnimations: true),
                child: TravelParticipantScreen(sessionId: 'w3-food-1'),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        expect(find.byType(ActiveRoomScreen), findsOneWidget);
        expect(find.byType(TravelParticipantScreen), findsNothing);
      },
    );

    testWidgets(
      'TravelRideParticipantScreen redirects away when loaded with a transit session',
      (tester) async {
        const transitSession = SessionModel(
          id: 'w3-transit-1',
          hostId: 'u-host',
          title: 'Metro',
          category: SessionCategory.travelTransit,
          currency: 'INR',
          subtotalPaise: 5000,
          taxPaise: 0,
          serviceChargePaise: 0,
          discountPaise: 0,
          roundOffPaise: 0,
          totalPaise: 5000,
          status: SessionStatus.active,
          revision: 1,
        );
        const state = SessionRoomState(
          session: transitSession,
          participants: [
            ParticipantModel(
              id: 'p-guest',
              sessionId: 'w3-transit-1',
              userId: 'u-guest',
              role: ParticipantRole.participant,
              displayName: 'Bob',
            ),
          ],
          currentParticipantId: 'p-guest',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRoomProvider(
                'w3-transit-1',
              ).overrideWith(() => _PresetRoomNotifier('w3-transit-1', state)),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const MediaQuery(
                data: MediaQueryData(disableAnimations: true),
                child: TravelRideParticipantScreen(sessionId: 'w3-transit-1'),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        expect(find.byType(TravelParticipantScreen), findsOneWidget);
        expect(find.byType(TravelRideParticipantScreen), findsNothing);
      },
    );
  });

  group('Copy and icon parity', () {
    testWidgets(
      'HostReviewScreen shows category-specific charge row labels and singular ticket grammar',
      (tester) async {
        const transitSession = SessionModel(
          id: 'w3-rev-transit',
          hostId: 'u-host',
          title: 'Train Home',
          category: SessionCategory.travelTransit,
          currency: 'INR',
          subtotalPaise: 50000,
          taxPaise: 0,
          serviceChargePaise: 1770,
          discountPaise: 0,
          roundOffPaise: 0,
          totalPaise: 51770,
          status: SessionStatus.reviewing,
          revision: 1,
          items: [
            BillItemModel(
              id: 't-1',
              sessionId: 'w3-rev-transit',
              name: 'Alice (ERN → TVC)',
              pricePaise: 50000,
              position: 0,
              itemKind: BillItemKind.ticket,
            ),
          ],
        );
        const transitState = SessionRoomState(
          session: transitSession,
          participants: [
            ParticipantModel(
              id: 'p-host',
              sessionId: 'w3-rev-transit',
              userId: 'u-host',
              role: ParticipantRole.host,
              displayName: 'Alice',
            ),
          ],
          claims: [
            ClaimModel(
              id: 'c-1',
              sessionId: 'w3-rev-transit',
              itemId: 't-1',
              participantId: 'p-host',
              source: ClaimSource.hostAssigned,
            ),
          ],
          currentParticipantId: 'p-host',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRoomProvider('w3-rev-transit').overrideWith(
                () => _PresetRoomNotifier('w3-rev-transit', transitState),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const HostReviewScreen(sessionId: 'w3-rev-transit'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('1/1 ticket assigned'), findsOneWidget);
        expect(find.text('PG / Convenience Fee'), findsOneWidget);
        expect(find.text('Service Charge'), findsNothing);
      },
    );

    testWidgets(
      'HostReviewScreen shows Tolls & Other Charges for travelRide sessions',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        const rideSession = SessionModel(
          id: 'w3-rev-ride',
          hostId: 'u-host',
          title: 'Airport Cab',
          category: SessionCategory.travelRide,
          currency: 'INR',
          subtotalPaise: 40000,
          taxPaise: 0,
          serviceChargePaise: 6000,
          discountPaise: 0,
          roundOffPaise: 0,
          totalPaise: 46000,
          status: SessionStatus.reviewing,
          revision: 1,
          items: [
            BillItemModel(
              id: 'l-1',
              sessionId: 'w3-rev-ride',
              name: 'Home → Airport',
              pricePaise: 40000,
              position: 0,
              itemKind: BillItemKind.leg,
            ),
          ],
        );
        const rideState = SessionRoomState(
          session: rideSession,
          participants: [
            ParticipantModel(
              id: 'p-host',
              sessionId: 'w3-rev-ride',
              userId: 'u-host',
              role: ParticipantRole.host,
              displayName: 'Alice',
            ),
          ],
          currentParticipantId: 'p-host',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRoomProvider('w3-rev-ride').overrideWith(
                () => _PresetRoomNotifier('w3-rev-ride', rideState),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const HostReviewScreen(sessionId: 'w3-rev-ride'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Tolls & Other Charges'), findsOneWidget);
        expect(find.text('Service Charge'), findsNothing);
      },
    );

    testWidgets(
      'ResolveUnclaimedSheet uses rider and traveller copy instead of participant',
      (tester) async {
        const items = [
          BillItemModel(
            id: 'r-1',
            sessionId: 's-1',
            name: 'A → B',
            pricePaise: 15000,
            position: 0,
            itemKind: BillItemKind.leg,
          ),
        ];
        const people = [
          ParticipantModel(
            id: 'p-1',
            sessionId: 's-1',
            userId: 'u-1',
            role: ParticipantRole.host,
            displayName: 'Alice',
          ),
        ];

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: ResolveUnclaimedSheet(
                unclaimedItems: items,
                participants: people,
                isTravel: true,
                isRide: true,
                onResolve: ({
                  required action,
                  targetParticipantId,
                  itemIds,
                }) async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Assign to specific rider'), findsOneWidget);
        expect(find.text('Confirm Assignment to Rider'), findsOneWidget);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: ResolveUnclaimedSheet(
                unclaimedItems: items,
                participants: people,
                isTravel: true,
                onResolve: ({
                  required action,
                  targetParticipantId,
                  itemIds,
                }) async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Assign to specific traveller'), findsOneWidget);
        expect(find.text('Confirm Assignment to Traveller'), findsOneWidget);
      },
    );

    testWidgets(
      'FoodBillFormScreen renders semantic prefix icons on adjustment fields',
      (tester) async {
        tester.view.physicalSize = const Size(800, 2600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final fakeRepo = FakeSessionRepository();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [sessionRepositoryProvider.overrideWithValue(fakeRepo)],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const FoodBillFormScreen(
                args: FoodBillRouteArgs(mode: FoodBillEntryMode.manual),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        for (final key in const [
          'toggle_service_charge',
          'toggle_discount',
          'toggle_round_off',
        ]) {
          final finder = find.byKey(ValueKey(key));
          await tester.ensureVisible(finder);
          await tester.tap(finder);
          await tester.pumpAndSettle();
        }

        final serviceField = tester.widget<TextField>(
          find.descendant(
            of: find.byKey(const ValueKey('service_charge_field')),
            matching: find.byType(TextField),
          ),
        );
        final discountField = tester.widget<TextField>(
          find.descendant(
            of: find.byKey(const ValueKey('discount_field')),
            matching: find.byType(TextField),
          ),
        );
        final roundOffField = tester.widget<TextField>(
          find.descendant(
            of: find.byKey(const ValueKey('round_off_field')),
            matching: find.byType(TextField),
          ),
        );

        expect(serviceField.decoration?.prefixIcon, isA<Icon>());
        expect(
          (serviceField.decoration?.prefixIcon as Icon?)?.icon,
          Icons.room_service_rounded,
        );
        expect(
          (discountField.decoration?.prefixIcon as Icon?)?.icon,
          Icons.local_offer_rounded,
        );
        expect(
          (roundOffField.decoration?.prefixIcon as Icon?)?.icon,
          Icons.exposure_rounded,
        );
      },
    );
  });
}
