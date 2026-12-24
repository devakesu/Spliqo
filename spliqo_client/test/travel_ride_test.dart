import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/theme/app_theme.dart';
import 'package:spliqo/data/datasources/supabase_client_provider.dart';
import 'package:spliqo/domain/allocation/allocation.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/travel_ride_models.dart';
import 'package:spliqo/domain/travel/ride_segment_calculator.dart';
import 'package:spliqo/presentation/screens/travel_ride_participant_screen.dart';
import 'package:spliqo/presentation/screens/travel_ride_screen.dart';
import 'package:spliqo/presentation/widgets/travel_category_dialog.dart';
import 'package:spliqo/state/session_providers.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'flow_test.dart';

class _StubGoTrueClient implements GoTrueClient {
  @override
  User? get currentUser => null;

  @override
  Session? get currentSession => null;

  @override
  Stream<AuthState> get onAuthStateChange => const Stream<AuthState>.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubSupabaseClient implements SupabaseClient {
  final _StubGoTrueClient _auth = _StubGoTrueClient();

  @override
  GoTrueClient get auth => _auth;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubRideRepository extends FakeSessionRepository {
  new({required super.session, required super.participants});

  @override
  Future<List<PlaceSuggestionModel>> searchPlaces({
    required String query,
    double? lat,
    double? lon,
  }) async => const <PlaceSuggestionModel>[];

  @override
  Future<RouteDistanceResult> fetchRouteDistances(
    List<({double lat, double lon})> stops,
  ) async => const RouteDistanceResult(degraded: true);
}

class _PresetRoomNotifier extends SessionRoomNotifier {
  new(super.sessionId, this._initial);

  final SessionRoomState _initial;
  final List<Set<String>> appliedSelections = <Set<String>>[];

  @override
  SessionRoomState build() => _initial;

  @override
  Future<void> applyRideLegSelection(Set<String> targetLegItemIds) async {
    appliedSelections.add(targetLegItemIds);
    final pid = state.currentParticipantId;
    final sid = state.session?.id ?? sessionId;
    if (pid == null) {
      return;
    }
    final nextClaims = <ClaimModel>[
      for (final c in state.claims)
        if (c.participantId != pid || c.source == ClaimSource.hostAssigned) c,
      for (final itemId in targetLegItemIds)
        ClaimModel(
          id: 'c_$itemId',
          sessionId: sid,
          itemId: itemId,
          participantId: pid,
          source: ClaimSource.self,
        ),
    ];
    state = state.copyWith(claims: nextClaims);
  }
}

void main() {
  group('DistanceParser', () {
    test('parses km strings into exact integer meters', () {
      expect(DistanceParser.parseKmToMeters('4'), 4000);
      expect(DistanceParser.parseKmToMeters('4.2'), 4200);
      expect(DistanceParser.parseKmToMeters('12.345'), 12345);
      expect(DistanceParser.parseKmToMeters('0.85'), 850);
      expect(DistanceParser.parseKmToMeters('0'), isNull);
      expect(DistanceParser.parseKmToMeters('-2'), isNull);
      expect(DistanceParser.parseKmToMeters('abc'), isNull);
      expect(DistanceParser.parseKmToMeters('1.2345'), isNull);
    });

    test('formats integer meters cleanly for display and input', () {
      expect(DistanceParser.formatMeters(850), '850 m');
      expect(DistanceParser.formatMeters(4000), '4 km');
      expect(DistanceParser.formatMeters(4200), '4.2 km');
      expect(DistanceParser.formatMeters(4960), '5 km');
      expect(DistanceParser.formatMetersForInput(4000), '4');
      expect(DistanceParser.formatMetersForInput(4250), '4.25');
    });
  });

  group('RideSegmentCalculator', () {
    test('matches ₹200 auto shared segment example exactly', () {
      const stops = <DraftRideStop>[
        DraftRideStop(localId: 's0', label: 'Stop 1'),
        DraftRideStop(
          localId: 's1',
          label: 'Stop 2',
          distanceFromPrevMeters: 4000,
          distanceSource: RideDistanceSource.manual,
        ),
        DraftRideStop(
          localId: 's2',
          label: 'Stop 3',
          distanceFromPrevMeters: 6000,
          distanceSource: RideDistanceSource.manual,
        ),
      ];

      final calc = RideSegmentCalculator.calculate(
        vehicleType: RideVehicleType.auto,
        stops: stops,
        distanceMode: RideDistanceMode.manual,
        baseFarePaise: 20000,
        fuelPaise: 0,
        tollsPaise: 0,
        otherChargesPaise: 0,
      );

      expect(calc.isReconciled, isTrue);
      expect(calc.legs.map((l) => l.pricePaise).toList(), [8000, 12000]);
      expect(calc.legs.map((l) => l.name).toList(), [
        'Stop 1 → Stop 2',
        'Stop 2 → Stop 3',
      ]);

      const pA = '00000000-0000-0000-0000-00000000000a';
      const pB = '00000000-0000-0000-0000-00000000000b';
      const pC = '00000000-0000-0000-0000-00000000000c';

      final shares = calculateSplit(
        items: {
          'leg0': calc.legs[0].pricePaise,
          'leg1': calc.legs[1].pricePaise,
        },
        claims: {
          'leg0': const [pA, pB, pC],
          'leg1': const [pA, pB],
        },
        participants: const [pA, pB, pC],
        subtotalPaise: calc.subtotalPaise,
        totalPaise: calc.totalPaise,
      );

      expect(shares, {pA: 8667, pB: 8667, pC: 2666});

      final estimates = RideSegmentCalculator.estimateRiderShares(
        calc: calc,
        segments: const {
          pA: DraftRiderSegment(
            participantId: pA,
            isFullRide: true,
            boardStopIndex: 0,
            dropStopIndex: 2,
            hasAnyClaim: true,
          ),
          pB: DraftRiderSegment(
            participantId: pB,
            isFullRide: true,
            boardStopIndex: 0,
            dropStopIndex: 2,
            hasAnyClaim: true,
          ),
          pC: DraftRiderSegment(
            participantId: pC,
            isFullRide: false,
            boardStopIndex: 0,
            dropStopIndex: 1,
            hasAnyClaim: true,
          ),
        },
        participantIds: const [pA, pB, pC],
      );

      expect(estimates, {pA: 8667, pB: 8667, pC: 2666});
    });

    test('handles self-drive fuel + tolls and tolls-only fallback', () {
      const stops = <DraftRideStop>[
        DraftRideStop(localId: 's0', label: 'Home'),
        DraftRideStop(
          localId: 's1',
          label: 'Airport',
          distanceFromPrevMeters: 35000,
          distanceSource: RideDistanceSource.osrm,
        ),
      ];

      final full = RideSegmentCalculator.calculate(
        vehicleType: RideVehicleType.selfDrive,
        stops: stops,
        distanceMode: RideDistanceMode.autoRoute,
        baseFarePaise: 0,
        fuelPaise: 50000,
        tollsPaise: 12000,
        otherChargesPaise: 5000,
      );
      expect(full.subtotalPaise, 50000);
      expect(full.serviceChargePaise, 17000);
      expect(full.totalPaise, 67000);

      final tollsOnly = RideSegmentCalculator.calculate(
        vehicleType: RideVehicleType.selfDrive,
        stops: stops,
        distanceMode: RideDistanceMode.autoRoute,
        baseFarePaise: 0,
        fuelPaise: 0,
        tollsPaise: 15000,
        otherChargesPaise: 0,
      );
      expect(tollsOnly.subtotalPaise, 15000);
      expect(tollsOnly.serviceChargePaise, 0);
      expect(tollsOnly.totalPaise, 15000);
    });

    test('enforces equal legs split and extreme-ratio 1-paisa guard', () {
      const stops = <DraftRideStop>[
        DraftRideStop(localId: 's0', label: 'A'),
        DraftRideStop(localId: 's1', label: 'B'),
        DraftRideStop(localId: 's2', label: 'C'),
      ];
      final eq = RideSegmentCalculator.calculate(
        vehicleType: RideVehicleType.taxi,
        stops: stops,
        distanceMode: RideDistanceMode.equalLegs,
        baseFarePaise: 10001,
        fuelPaise: 0,
        tollsPaise: 0,
        otherChargesPaise: 0,
      );
      expect(eq.legs.map((l) => l.pricePaise).toList(), [5001, 5000]);

      const extreme = <DraftRideStop>[
        DraftRideStop(localId: 's0', label: 'A'),
        DraftRideStop(
          localId: 's1',
          label: 'B',
          distanceFromPrevMeters: 1,
          distanceSource: RideDistanceSource.manual,
        ),
        DraftRideStop(
          localId: 's2',
          label: 'C',
          distanceFromPrevMeters: 1000000,
          distanceSource: RideDistanceSource.manual,
        ),
      ];
      final guarded = RideSegmentCalculator.calculate(
        vehicleType: RideVehicleType.auto,
        stops: extreme,
        distanceMode: RideDistanceMode.manual,
        baseFarePaise: 100,
        fuelPaise: 0,
        tollsPaise: 0,
        otherChargesPaise: 0,
      );
      expect(guarded.legs.every((l) => l.pricePaise >= 1), isTrue);
      expect(
        guarded.legs.fold<int>(0, (sum, l) => sum + l.pricePaise),
        equals(100),
      );
    });

    test('derives rider segments cleanly from claims', () {
      const leg0 = BillItemModel(
        id: 'l0',
        sessionId: 's1',
        position: 0,
        name: 'A → B',
        pricePaise: 8000,
        itemKind: BillItemKind.leg,
      );
      const leg1 = BillItemModel(
        id: 'l1',
        sessionId: 's1',
        position: 1,
        name: 'B → C',
        pricePaise: 12000,
        itemKind: BillItemKind.leg,
      );
      const host = ParticipantModel(
        id: 'p1',
        sessionId: 's1',
        userId: 'u1',
        role: ParticipantRole.host,
        displayName: 'Host',
      );
      const guest = ParticipantModel(
        id: 'p2',
        sessionId: 's1',
        userId: 'u2',
        role: ParticipantRole.participant,
        displayName: 'Guest',
      );
      final derived = RideSegmentCalculator.deriveRiderSegments(
        orderedLegItems: const [leg0, leg1],
        claims: const [
          ClaimModel(
            id: 'c1',
            sessionId: 's1',
            itemId: 'l0',
            participantId: 'p1',
            source: ClaimSource.hostAssigned,
          ),
          ClaimModel(
            id: 'c2',
            sessionId: 's1',
            itemId: 'l1',
            participantId: 'p1',
            source: ClaimSource.hostAssigned,
          ),
          ClaimModel(
            id: 'c3',
            sessionId: 's1',
            itemId: 'l0',
            participantId: 'p2',
            source: ClaimSource.self,
          ),
        ],
        participants: const [host, guest],
      );

      expect(derived['p1']?.isFullRide, isTrue);
      expect(derived['p1']?.hasHostAssignedClaim, isTrue);
      expect(derived['p2']?.isFullRide, isFalse);
      expect(derived['p2']?.boardStopIndex, 0);
      expect(derived['p2']?.dropStopIndex, 1);
      expect(derived['p2']?.hasHostAssignedClaim, isFalse);
    });
  });

  group('Travel Ride Widgets', () {
    testWidgets(
      'TravelCategoryDialog enables Auto / Taxi / Fuel without Coming soon',
      (tester) async {
        TravelSubCategory? picked;
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () async {
                    picked = await TravelCategoryDialog.show(context);
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        expect(find.text(AppStrings.travelSubAutoTitle), findsOneWidget);
        expect(find.text(AppStrings.comingSoonBadge), findsNothing);

        await tester.tap(find.text(AppStrings.travelSubAutoTitle));
        await tester.pumpAndSettle();

        expect(picked, TravelSubCategory.autoTaxi);
      },
    );

    testWidgets(
      'TravelRideScreen adds 3rd stop, reveals Distance Mode, and updates total',
      (tester) async {
        final stubRepo = _StubRideRepository(
          session: const SessionModel(
            id: 'ride-1',
            hostId: 'u-host',
            title: 'Test Ride',
            currency: 'INR',
            subtotalPaise: 20000,
            taxPaise: 0,
            serviceChargePaise: 0,
            discountPaise: 0,
            roundOffPaise: 0,
            totalPaise: 20000,
            status: SessionStatus.draft,
            revision: 0,
            category: SessionCategory.travelRide,
          ),
          participants: const [],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              supabaseClientProvider.overrideWithValue(_StubSupabaseClient()),
              sessionRepositoryProvider.overrideWithValue(stubRepo),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const TravelRideScreen(args: TravelRideRouteArgs()),
            ),
          ),
        );
        await tester.pump();

        expect(find.byKey(const ValueKey('ride_dist_auto_btn')), findsNothing);

        await tester.enterText(
          find.byKey(const ValueKey('ride_stop_input_0')),
          'Stop 1',
        );
        await tester.enterText(
          find.byKey(const ValueKey('ride_stop_input_1')),
          'Stop 3',
        );
        await tester.enterText(
          find.byKey(const ValueKey('ride_base_fare_input')),
          '200',
        );
        await tester.pump(const Duration(milliseconds: 100));

        await tester.ensureVisible(
          find.byKey(const ValueKey('ride_add_stop_btn')),
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('ride_add_stop_btn')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('ride_dist_auto_btn')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('ride_dist_manual_btn')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('ride_dist_equal_btn')),
          findsOneWidget,
        );

        await tester.enterText(
          find.byKey(const ValueKey('ride_stop_input_1')),
          'Stop 2',
        );
        await tester.pump(const Duration(milliseconds: 400));
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump(const Duration(milliseconds: 250));
        await tester.ensureVisible(
          find.byKey(const ValueKey('ride_dist_equal_btn')),
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('ride_dist_equal_btn')));
        await tester.pump(const Duration(milliseconds: 600));

        expect(find.text('₹200.00'), findsWidgets);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'TravelRideParticipantScreen toggles Full Ride / Select Stops and shows Split Deleted',
      (tester) async {
        const session = SessionModel(
          id: 'ride-p1',
          hostId: 'u-host',
          title: 'Indiranagar → Airport',
          currency: 'INR',
          subtotalPaise: 20000,
          taxPaise: 0,
          serviceChargePaise: 0,
          discountPaise: 0,
          roundOffPaise: 0,
          totalPaise: 20000,
          status: SessionStatus.active,
          revision: 1,
          category: SessionCategory.travelRide,
          items: [
            BillItemModel(
              id: 'leg-0',
              sessionId: 'ride-p1',
              position: 0,
              name: 'Stop 1 → Stop 2',
              pricePaise: 8000,
              itemKind: BillItemKind.leg,
            ),
            BillItemModel(
              id: 'leg-1',
              sessionId: 'ride-p1',
              position: 1,
              name: 'Stop 2 → Stop 3',
              pricePaise: 12000,
              itemKind: BillItemKind.leg,
            ),
          ],
          rideDetails: RideDetailsModel(
            vehicleType: RideVehicleType.auto,
            distanceMode: RideDistanceMode.manual,
            baseFarePaise: 20000,
            fuelPaise: 0,
            tollsPaise: 0,
            otherChargesPaise: 0,
            stops: [
              RideStopModel(stopOrder: 0, label: 'Stop 1'),
              RideStopModel(
                stopOrder: 1,
                label: 'Stop 2',
                distanceFromPrevMeters: 4000,
                distanceSource: RideDistanceSource.manual,
              ),
              RideStopModel(
                stopOrder: 2,
                label: 'Stop 3',
                distanceFromPrevMeters: 6000,
                distanceSource: RideDistanceSource.manual,
              ),
            ],
          ),
        );

        const initialState = SessionRoomState(
          session: session,
          currentParticipantId: 'p-guest',
          participants: [
            ParticipantModel(
              id: 'p-host',
              sessionId: 'ride-p1',
              userId: 'u-host',
              role: ParticipantRole.host,
              displayName: 'Host',
            ),
            ParticipantModel(
              id: 'p-guest',
              sessionId: 'ride-p1',
              userId: 'u-guest',
              role: ParticipantRole.participant,
              displayName: 'Guest',
            ),
          ],
          claims: [
            ClaimModel(
              id: 'c-h0',
              sessionId: 'ride-p1',
              itemId: 'leg-0',
              participantId: 'p-host',
              source: ClaimSource.hostAssigned,
            ),
            ClaimModel(
              id: 'c-h1',
              sessionId: 'ride-p1',
              itemId: 'leg-1',
              participantId: 'p-host',
              source: ClaimSource.hostAssigned,
            ),
            ClaimModel(
              id: 'c-g0',
              sessionId: 'ride-p1',
              itemId: 'leg-0',
              participantId: 'p-guest',
              source: ClaimSource.self,
            ),
          ],
        );

        final notifier = _PresetRoomNotifier('ride-p1', initialState);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRoomProvider('ride-p1').overrideWith(() => notifier),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const TravelRideParticipantScreen(sessionId: 'ride-p1'),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('Stop 1 → Stop 2'), findsOneWidget);
        expect(find.text('Stop 2 → Stop 3'), findsOneWidget);
        expect(find.text('Assigning'), findsOneWidget);
        expect(find.text(AppStrings.estimatedTag), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('ride_participant_full_btn')),
        );
        await tester.pump(const Duration(milliseconds: 300));

        expect(notifier.appliedSelections.last, {'leg-0', 'leg-1'});

        await tester.tap(
          find.byKey(const ValueKey('ride_participant_stops_btn')),
        );
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Stop 1'), findsOneWidget);
        expect(find.text('Stop 3'), findsOneWidget);

        // Deleted by host shows calm terminal dialog.
        notifier.state = notifier.state.copyWith(isDeletedByHost: true);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Split Deleted'), findsOneWidget);
        expect(find.text(AppStrings.backToHomeCTA), findsOneWidget);
      },
    );
  });
}
