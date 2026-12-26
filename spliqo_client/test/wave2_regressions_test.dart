import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/storage/secure_storage_service.dart';
import 'package:spliqo/core/theme/app_theme.dart';
import 'package:spliqo/data/datasources/supabase_client_provider.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/travel_ride_models.dart';
import 'package:spliqo/domain/models/travel_ticket_models.dart';
import 'package:spliqo/presentation/screens/join_screen.dart';
import 'package:spliqo/presentation/screens/travel_ride_screen.dart';
import 'package:spliqo/presentation/screens/travel_transit_screen.dart';
import 'package:spliqo/presentation/widgets/travel/ride_stop_route_card.dart';
import 'package:spliqo/presentation/widgets/travel/travel_invite_accept_sheet.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/session_providers.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'flow_test.dart';
import 'join_flow_test.dart';
import 'secure_storage_test.dart';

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

class _StubAuthNotifier extends AuthNotifier {
  new(this._state);

  final AppAuthState _state;

  @override
  AppAuthState build() => _state;
}

void main() {
  group('Wave 2 Regressions', () {
    testWidgets(
      'C6: TravelInviteAcceptSheet divides shared leg fare across claimants',
      (tester) async {
        const session = SessionModel(
          id: 'sess-w2-c6',
          hostId: 'user-host',
          title: 'Airport Cab',
          category: SessionCategory.travelRide,
          currency: 'INR',
          subtotalPaise: 20000,
          taxPaise: 0,
          serviceChargePaise: 0,
          discountPaise: 0,
          roundOffPaise: 0,
          totalPaise: 20000,
          status: SessionStatus.active,
          revision: 1,
          items: [
            BillItemModel(
              id: 'leg-1',
              sessionId: 'sess-w2-c6',
              name: 'Indiranagar → Airport',
              pricePaise: 20000,
              position: 0,
              itemKind: BillItemKind.leg,
            ),
          ],
        );
        const summary = ActiveSessionSummary(
          session: session,
          myRole: ParticipantRole.participant,
          participantCount: 2,
          completedCount: 0,
          mySelectionCompleted: false,
          myAccepted: false,
          hostDisplayName: 'Alice',
        );
        final repo = FakeSessionRepository(
          session: session,
          participants: const [
            ParticipantModel(
              id: 'p-host',
              sessionId: 'sess-w2-c6',
              userId: 'user-host',
              role: ParticipantRole.host,
              displayName: 'Alice',
            ),
            ParticipantModel(
              id: 'p-guest',
              sessionId: 'sess-w2-c6',
              userId: 'user-guest',
              role: ParticipantRole.participant,
              displayName: 'Bob',
            ),
          ],
          claims: const [
            ClaimModel(
              id: 'c-1',
              sessionId: 'sess-w2-c6',
              itemId: 'leg-1',
              participantId: 'p-host',
              source: ClaimSource.self,
            ),
            ClaimModel(
              id: 'c-2',
              sessionId: 'sess-w2-c6',
              itemId: 'leg-1',
              participantId: 'p-guest',
              source: ClaimSource.hostAssigned,
            ),
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRepositoryProvider.overrideWithValue(repo),
              authNotifierProvider.overrideWith(
                () => _StubAuthNotifier(
                  const AppAuthState(
                    user: UserModel(id: 'user-guest', displayName: 'Bob'),
                  ),
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: Scaffold(
                body: TravelInviteAcceptSheet(
                  summary: summary,
                  onAccept: () async {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Estimated route share'), findsOneWidget);
        expect(find.text('₹100.00'), findsNWidgets(2));
        expect(find.text('₹200.00'), findsOneWidget); // total header only
      },
    );

    testWidgets(
      'C8: TravelTransitScreen rehydrates fee mode and original fee amounts from bill_metadata',
      (tester) async {
        const session = SessionModel(
          id: 'sess-w2-c8',
          hostId: 'user-host',
          title: 'Kochi Train',
          category: SessionCategory.travelTransit,
          currency: 'INR',
          subtotalPaise: 51770,
          taxPaise: 0,
          serviceChargePaise: 0,
          discountPaise: 0,
          roundOffPaise: 0,
          totalPaise: 51770,
          status: SessionStatus.draft,
          revision: 1,
          billMetadata: <String, String>{
            'transit_type': 'train',
            'travel_fee_mode': 'equal',
            'travel_flat_fees_paise': '1000',
            'travel_pg_charges_paise': '500',
            'travel_gst_paise': '270',
          },
          items: [
            BillItemModel(
              id: 't-1',
              sessionId: 'sess-w2-c8',
              name: 'Alice (ERN → TVC)',
              pricePaise: 50000,
              position: 0,
              itemKind: BillItemKind.ticket,
            ),
            BillItemModel(
              id: 'f-1',
              sessionId: 'sess-w2-c8',
              name: 'Shared Fees & Charges',
              pricePaise: 1770,
              position: 1,
              itemKind: BillItemKind.sharedFee,
            ),
          ],
        );
        final repo = FakeSessionRepository(
          session: session,
          participants: const [
            ParticipantModel(
              id: 'p-host',
              sessionId: 'sess-w2-c8',
              userId: 'user-host',
              role: ParticipantRole.host,
              displayName: 'Alice',
            ),
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              supabaseClientProvider.overrideWithValue(_StubSupabaseClient()),
              sessionRepositoryProvider.overrideWithValue(repo),
              authNotifierProvider.overrideWith(
                () => _StubAuthNotifier(
                  const AppAuthState(
                    user: UserModel(id: 'user-host', displayName: 'Alice'),
                  ),
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const TravelTransitScreen(
                args: TravelTransitRouteArgs(
                  mode: TravelEntryMode.manual,
                  initialSession: session,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.widgetWithText(TextField, '10'), findsOneWidget);
        expect(find.widgetWithText(TextField, '5'), findsOneWidget);
        expect(find.widgetWithText(TextField, '2.70'), findsOneWidget);
      },
    );

    testWidgets(
      'C9: TravelRideScreen preserves real 2-stop OSRM distance on hydrate',
      (tester) async {
        const session = SessionModel(
          id: 'sess-w2-c9',
          hostId: 'user-host',
          title: 'Station Auto',
          category: SessionCategory.travelRide,
          currency: 'INR',
          subtotalPaise: 20000,
          taxPaise: 0,
          serviceChargePaise: 0,
          discountPaise: 0,
          roundOffPaise: 0,
          totalPaise: 20000,
          status: SessionStatus.draft,
          revision: 1,
          items: [
            BillItemModel(
              id: 'leg-1',
              sessionId: 'sess-w2-c9',
              name: 'Alappuzha → Ernakulam',
              pricePaise: 20000,
              position: 0,
              itemKind: BillItemKind.leg,
            ),
          ],
          rideDetails: RideDetailsModel(
            vehicleType: RideVehicleType.auto,
            distanceMode: RideDistanceMode.autoRoute,
            baseFarePaise: 20000,
            fuelPaise: 0,
            tollsPaise: 0,
            otherChargesPaise: 0,
            stops: [
              RideStopModel(
                id: 's-1',
                stopOrder: 0,
                label: 'Alappuzha',
                latitudeE6: 9498067,
                longitudeE6: 76338848,
              ),
              RideStopModel(
                id: 's-2',
                stopOrder: 1,
                label: 'Ernakulam',
                latitudeE6: 9931233,
                longitudeE6: 76267304,
                distanceFromPrevMeters: 4100,
                distanceSource: RideDistanceSource.osrm,
              ),
            ],
          ),
        );
        final repo = FakeSessionRepository(
          session: session,
          participants: const [
            ParticipantModel(
              id: 'p-host',
              sessionId: 'sess-w2-c9',
              userId: 'user-host',
              role: ParticipantRole.host,
              displayName: 'Alice',
            ),
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              supabaseClientProvider.overrideWithValue(_StubSupabaseClient()),
              sessionRepositoryProvider.overrideWithValue(repo),
              authNotifierProvider.overrideWith(
                () => _StubAuthNotifier(
                  const AppAuthState(
                    user: UserModel(id: 'user-host', displayName: 'Alice'),
                  ),
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const TravelRideScreen(
                args: TravelRideRouteArgs(initialSession: session),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('4.1 km'), findsOneWidget);
        expect(find.textContaining('Equal leg'), findsNothing);
      },
    );

    testWidgets(
      'RideStopRouteCard shows Add km pill for 3+ stops without coordinates in autoRoute mode',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: SingleChildScrollView(
                child: RideStopRouteCard(
                  stops: const [
                    DraftRideStop(localId: '1', label: 'A'),
                    DraftRideStop(localId: '2', label: 'B'),
                    DraftRideStop(localId: '3', label: 'C'),
                  ],
                  distanceMode: RideDistanceMode.autoRoute,
                  legPricesPaise: const [null, null],
                  isFetchingRoute: false,
                  routeDegraded: false,
                  onStopLabelChanged: (_, _) {},
                  onStopSuggestionSelected: (_, _) {},
                  onAddStop: () {},
                  onRemoveStop: (_) {},
                  onMoveStopUp: (_) {},
                  onMoveStopDown: (_) {},
                  onDistanceModeChanged: (_) {},
                  onLegDistanceChanged: (_, _) {},
                  onRefreshRoute: () {},
                  searchPlaces: (_) async => const [],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Add km'), findsNWidgets(2));
      },
    );

    testWidgets(
      'JoinScreen accepts long pasted WhatsApp invite text without truncation',
      (tester) async {
        final fakeStorage = FakeFlutterSecureStorage();
        final secureStorageService = SecureStorageService(storage: fakeStorage);
        final fakeApiClient = FakeApiClient();
        final fakeSessionRepo = FakeSessionRepository();
        const whatsappText =
            'Hey! Join our dinner bill split on Spliqo right now before we settle up: '
            'https://spliqo.app/join/aBcDeFgHiJkLmNoPqRsTuVwXyZ0123456789abcdefghijk';

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureStorageServiceProvider.overrideWithValue(
                secureStorageService,
              ),
              apiClientProvider.overrideWithValue(fakeApiClient),
              sessionRepositoryProvider.overrideWithValue(fakeSessionRepo),
            ],
            child: const MaterialApp(home: JoinScreen()),
          ),
        );

        final fieldFinder = find.byType(TextField).first;
        await tester.enterText(fieldFinder, whatsappText);
        await tester.pump();

        final textField = tester.widget<TextField>(fieldFinder);
        expect(textField.controller?.text, whatsappText);
      },
    );
  });
}
