import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/storage/secure_storage_service.dart';
import 'package:spliqo/core/theme/app_theme.dart';
import 'package:spliqo/core/utils/contact_picker_service.dart';
import 'package:spliqo/core/utils/payment_assist_service.dart';
import 'package:spliqo/core/utils/sha256_util.dart';
import 'package:spliqo/data/datasources/supabase_client_provider.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/travel_ticket_models.dart';
import 'package:spliqo/domain/travel/fuzzy_matcher.dart';
import 'package:spliqo/domain/travel/travel_fee_calculator.dart';
import 'package:spliqo/presentation/screens/host_review_screen.dart';
import 'package:spliqo/presentation/screens/settlement_screen.dart';
import 'package:spliqo/presentation/screens/travel_participant_screen.dart';
import 'package:spliqo/presentation/screens/travel_transit_screen.dart';
import 'package:spliqo/presentation/widgets/contact_picker_sheet.dart';
import 'package:spliqo/presentation/widgets/participant_items_sheet.dart';
import 'package:spliqo/presentation/widgets/travel/travel_fare_bucket_card.dart';
import 'package:spliqo/presentation/widgets/travel/travel_fee_controls_card.dart';
import 'package:spliqo/presentation/widgets/travel/travel_invite_accept_sheet.dart';
import 'package:spliqo/presentation/widgets/travel/travel_named_ticket_card.dart';
import 'package:spliqo/presentation/widgets/travel_category_dialog.dart';
import 'package:spliqo/presentation/widgets/travel_ticket_entry_dialog.dart';
import 'package:spliqo/presentation/widgets/upi_payment_sheet.dart';
import 'package:spliqo/state/session_providers.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'flow_test.dart';
import 'helpers/calculator_test_helper.dart';

Widget _wrap(Widget child) => MaterialApp(
  theme: AppTheme.lightTheme,
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  group('FuzzyNameMatcher', () {
    test('matches exact names, Indian initials, and leaves unmatched null', () {
      final matches = FuzzyNameMatcher.matchPassengers(
        passengerNames: const ['KARTHIK R', 'ABHIRAMI L', 'MYSTERY GUEST'],
        candidates: const [
          (id: 'p1', displayName: 'Karthik Rao'),
          (id: 'p2', displayName: 'Abhirami'),
          (id: 'p3', displayName: 'Suresh Nair'),
        ],
      );

      expect(matches[0]?.participantId, 'p1');
      expect(matches[0]?.isHighConfidence, isTrue);
      expect(matches[1]?.participantId, 'p2');
      expect(matches[2], isNull);
    });

    test('does not auto-assign ambiguous candidates', () {
      final matches = FuzzyNameMatcher.matchPassengers(
        passengerNames: const ['ARJUN K'],
        candidates: const [
          (id: 'p1', displayName: 'Arjun Kumar'),
          (id: 'p2', displayName: 'Arjun Krishnan'),
        ],
      );

      expect(matches, isEmpty);
    });
  });

  group('TravelFeeCalculator', () {
    final sampleTickets = <DraftTravelTicket>[
      const DraftTravelTicket(
        localId: 't1',
        passengerName: 'KARTHIK R',
        farePaise: 45000,
        isNamed: true,
      ),
      const DraftTravelTicket(
        localId: 't2',
        passengerName: 'ABHIRAMI L',
        farePaise: 22500,
        isNamed: true,
      ),
      const DraftTravelTicket(
        localId: 't3',
        passengerName: 'CANCELLED PAX',
        farePaise: 0,
        isNamed: true,
        bookingStatus: 'cancelled',
      ),
    ];

    test('smart mode splits flat fee equally and PG/GST proportionally', () {
      final calc = TravelFeeCalculator.calculate(
        tickets: sampleTickets,
        flatFeesPaise: 1770,
        pgChargesPaise: 850,
        gstPaise: 500,
        discountPaise: 100,
        roundOffPaise: -20,
        feeMode: TravelFeeMode.smart,
      );

      expect(calc.isReconciled, isTrue);
      expect(calc.sharedFeeItemPaise, 1770);
      expect(calc.serviceChargePaise, 850);
      expect(calc.taxPaise, 500);
      // Zero-fare cancelled ticket omitted; 2 tickets + 1 shared_fee item.
      expect(calc.billItems.length, 3);
      expect(calc.ticketLocalIdsInOrder, const ['t1', 't2']);
      expect(calc.totalPaise, 45000 + 22500 + 1770 + 850 + 500 - 100 - 20);
    });

    test('equal mode moves all fees and GST into shared_fee item', () {
      final calc = TravelFeeCalculator.calculate(
        tickets: sampleTickets,
        flatFeesPaise: 1770,
        pgChargesPaise: 850,
        gstPaise: 500,
        discountPaise: 0,
        roundOffPaise: 0,
        feeMode: TravelFeeMode.equal,
      );

      expect(calc.isReconciled, isTrue);
      expect(calc.sharedFeeItemPaise, 3120);
      expect(calc.serviceChargePaise, 0);
      expect(calc.taxPaise, 0);
    });

    test('proportional mode emits no shared_fee item', () {
      final calc = TravelFeeCalculator.calculate(
        tickets: sampleTickets,
        flatFeesPaise: 1770,
        pgChargesPaise: 850,
        gstPaise: 500,
        discountPaise: 0,
        roundOffPaise: 0,
        feeMode: TravelFeeMode.proportional,
      );

      expect(calc.isReconciled, isTrue);
      expect(calc.sharedFeeItemPaise, 0);
      expect(calc.serviceChargePaise, 2620);
      expect(calc.taxPaise, 500);
      expect(calc.billItems.length, 2);
    });

    test('unnamed tickets use route directly without Ticket N prefix', () {
      final calc = TravelFeeCalculator.calculate(
        tickets: const [
          DraftTravelTicket(
            localId: 'u1',
            farePaise: 3000,
            isNamed: false,
            boarding: 'ALLP',
            destination: 'EKM',
          ),
          DraftTravelTicket(localId: 'u2', farePaise: 5000, isNamed: false),
        ],
        flatFeesPaise: 0,
        pgChargesPaise: 0,
        gstPaise: 0,
        discountPaise: 0,
        roundOffPaise: 0,
        feeMode: TravelFeeMode.smart,
      );

      expect(calc.billItems[0]['name'], 'ALLP → EKM');
      expect(calc.billItems[1]['name'], 'Ticket');
    });

    test('groupIntoFareBuckets groups by fare, boarding, and destination', () {
      final buckets = TravelFeeCalculator.groupIntoFareBuckets(const [
        DraftTravelTicket(
          localId: 'b1',
          farePaise: 5000,
          isNamed: false,
          boarding: 'Majestic',
          destination: 'Whitefield',
        ),
        DraftTravelTicket(
          localId: 'b2',
          farePaise: 3000,
          isNamed: false,
          boarding: 'Majestic',
          destination: 'Indiranagar',
        ),
        DraftTravelTicket(
          localId: 'b3',
          farePaise: 3000,
          isNamed: false,
          boarding: 'Majestic',
          destination: 'Indiranagar',
        ),
        DraftTravelTicket(
          localId: 'b4',
          farePaise: 5000,
          isNamed: false,
          boarding: 'Majestic',
          destination: 'Whitefield',
        ),
        DraftTravelTicket(
          localId: 'b5',
          farePaise: 3000,
          isNamed: false,
          boarding: 'Majestic',
          destination: 'Koramangala',
        ),
      ]);

      expect(buckets.length, 3);
      expect(buckets[0].farePaise, 3000);
      expect(buckets[0].totalCount, 2);
      expect(buckets[0].routeLabel, 'Majestic → Indiranagar');
      expect(buckets[1].farePaise, 3000);
      expect(buckets[1].totalCount, 1);
      expect(buckets[1].routeLabel, 'Majestic → Koramangala');
      expect(buckets[2].farePaise, 5000);
      expect(buckets[2].totalCount, 2);
      expect(buckets[2].routeLabel, 'Majestic → Whitefield');
    });
  });

  group('computeSha256Hex', () {
    test('matches standard FIPS 180-4 test vectors', () {
      expect(
        computeSha256Hex(Uint8List(0)),
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      );
      expect(
        computeSha256Hex(Uint8List.fromList(utf8.encode('abc'))),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
    });
  });

  group('Travel dialogs & widgets', () {
    testWidgets(
      'TravelCategoryDialog orders Auto/Taxi, Bus/Metro, Train and returns choice',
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
        expect(find.text(AppStrings.travelSubBusMetroTitle), findsOneWidget);
        expect(find.text(AppStrings.travelSubTrainTitle), findsOneWidget);

        // Verify vertical order: Auto/Taxi < Bus/Metro < Train.
        final autoY = tester
            .getTopLeft(find.text(AppStrings.travelSubAutoTitle))
            .dy;
        final busY = tester
            .getTopLeft(find.text(AppStrings.travelSubBusMetroTitle))
            .dy;
        final trainY = tester
            .getTopLeft(find.text(AppStrings.travelSubTrainTitle))
            .dy;
        expect(autoY < busY, isTrue);
        expect(busY < trainY, isTrue);

        await tester.tap(find.text(AppStrings.travelSubBusMetroTitle));
        await tester.pumpAndSettle();
        expect(picked, TravelSubCategory.busMetro);

        // Also verify Train returns TravelSubCategory.train.
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(AppStrings.travelSubTrainTitle));
        await tester.pumpAndSettle();
        expect(picked, TravelSubCategory.train);
      },
    );

    testWidgets(
      'TravelTicketEntryDialog expands Import Tickets inline and returns mode',
      (tester) async {
        TravelEntryMode? picked;
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () async {
                    picked = await TravelTicketEntryDialog.show(context);
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        await tester.tap(find.text(AppStrings.travelOptionImportTitle));
        await tester.pumpAndSettle();
        expect(find.text(AppStrings.travelOptionImportGallery), findsOneWidget);
        expect(find.text(AppStrings.travelOptionImportPdf), findsOneWidget);

        await tester.tap(find.text(AppStrings.travelOptionImportGallery));
        await tester.pumpAndSettle();
        expect(picked, TravelEntryMode.galleryImages);
      },
    );

    testWidgets(
      'TravelFareBucketCard uses route as title and assigns via bottom sheet',
      (tester) async {
        final updates = <(String, int)>[];
        const participants = [
          ParticipantModel(
            id: 'p1',
            sessionId: 's1',
            role: ParticipantRole.host,
            displayName: 'Host',
            userId: 'u1',
          ),
          ParticipantModel(
            id: 'p2',
            sessionId: 's1',
            role: ParticipantRole.participant,
            displayName: 'Riya',
          ),
        ];
        const bucket = FareBucketGroup(
          farePaise: 3000,
          boarding: 'ALLP',
          destination: 'EKLM',
          tickets: [
            DraftTravelTicket(
              localId: 't1',
              farePaise: 3000,
              boarding: 'ALLP',
              destination: 'EKLM',
              isNamed: false,
            ),
            DraftTravelTicket(
              localId: 't2',
              farePaise: 3000,
              boarding: 'ALLP',
              destination: 'EKLM',
              isNamed: false,
            ),
            DraftTravelTicket(
              localId: 't3',
              farePaise: 3000,
              boarding: 'ALLP',
              destination: 'EKLM',
              isNamed: false,
            ),
          ],
        );

        await tester.pumpWidget(
          _wrap(
            TravelFareBucketCard(
              bucket: bucket,
              participants: participants,
              assignedInOtherBuckets: const {'p2'},
              allowMultiPerPerson: false,
              onUpdateParticipantCount: (id, delta) => updates.add((id, delta)),
              onAddCount: () {},
              onRemoveCount: () {},
              onShareOpenSlot: () {},
              onAddPeople: () {},
            ),
          ),
        );

        // Route icon + route text is the title (no "Ticket 1").
        expect(find.text('ALLP → EKLM'), findsOneWidget);
        expect(find.byIcon(Icons.route_rounded), findsOneWidget);
        expect(find.text('Ticket 1'), findsNothing);
        expect(find.text('Qty'), findsNothing);
        // Participant list is kept off the card until opening the sheet.
        expect(find.text('Host'), findsNothing);
        expect(find.text('Riya'), findsNothing);

        await tester.tap(find.text('Assign (0 / 3)'));
        await tester.pumpAndSettle();

        expect(find.text('Assign Tickets'), findsOneWidget);
        expect(find.text('0 / 3 assigned'), findsOneWidget);
        expect(find.text('Share Invite'), findsOneWidget);
        expect(find.text('Add Contacts'), findsOneWidget);
        // Inline side-by-side on the same row.
        expect(
          tester.getCenter(find.text('Share Invite')).dy,
          tester.getCenter(find.text('Add Contacts')).dy,
        );
        // Participant assigned in another bucket is hidden when multi is off.
        expect(find.text('Riya'), findsNothing);

        await tester.tap(find.text('Host'));
        await tester.pump();
        expect(updates, [('p1', 1)]);
        expect(find.text('1 / 3 assigned'), findsOneWidget);

        await tester.tap(find.byTooltip('Assign another ticket to Host'));
        await tester.pump();
        expect(updates.last, ('p1', 1));
        expect(find.text('2 / 3 assigned'), findsOneWidget);
      },
    );

    testWidgets(
      'TravelFareBucketCard sheet hides Share Invite and Add Contacts when assigned == qty, and restores them on decrement',
      (tester) async {
        var shareTapped = false;
        const participants = [
          ParticipantModel(
            id: 'p1',
            sessionId: 's1',
            role: ParticipantRole.host,
            displayName: 'Host',
            userId: 'u1',
          ),
          ParticipantModel(
            id: 'p2',
            sessionId: 's1',
            role: ParticipantRole.participant,
            displayName: 'Riya',
          ),
        ];
        const completeBucket = FareBucketGroup(
          farePaise: 4500,
          tickets: [
            DraftTravelTicket(
              localId: 't1',
              farePaise: 4500,
              isNamed: false,
              assignedParticipantId: 'p1',
            ),
            DraftTravelTicket(
              localId: 't2',
              farePaise: 4500,
              isNamed: false,
              assignedParticipantId: 'p2',
            ),
          ],
        );

        await tester.pumpWidget(
          _wrap(
            TravelFareBucketCard(
              bucket: completeBucket,
              participants: participants,
              assignedInOtherBuckets: const {},
              allowMultiPerPerson: false,
              onUpdateParticipantCount: (_, _) {},
              onAddCount: () {},
              onRemoveCount: () {},
              onShareOpenSlot: () => shareTapped = true,
              onAddPeople: () {},
            ),
          ),
        );

        // Fallback title when route is absent is fare (not "Ticket 1").
        expect(find.text('₹45.00 Fare'), findsOneWidget);
        expect(find.text('Ticket 1'), findsNothing);

        await tester.tap(find.text('Host, Riya (2 / 2)'));
        await tester.pumpAndSettle();

        expect(find.text('2 / 2 assigned'), findsOneWidget);
        expect(find.text('Share Invite'), findsNothing);
        expect(find.text('Add Contacts'), findsNothing);
        expect(find.text('Done'), findsOneWidget);

        // Decrementing inside the sheet must immediately restore BOTH buttons.
        await tester.tap(find.byTooltip('Remove one ticket from Host'));
        await tester.pump();
        expect(find.text('1 / 2 assigned'), findsOneWidget);
        expect(find.text('Share Invite'), findsOneWidget);
        expect(find.text('Add Contacts'), findsOneWidget);

        await tester.tap(find.text('Share Invite'));
        await tester.pumpAndSettle();
        expect(shareTapped, isTrue);
      },
    );

    testWidgets(
      'TravelNamedTicketCard renders badges, Edit/Remove buttons, and opens Assign bottom sheet',
      (tester) async {
        String? assignedId;
        var editTapped = false;
        var deleteTapped = false;
        const participants = [
          ParticipantModel(
            id: 'p1',
            sessionId: 's1',
            userId: 'u1',
            role: ParticipantRole.host,
            displayName: 'Host',
          ),
          ParticipantModel(
            id: 'p2',
            sessionId: 's1',
            role: ParticipantRole.participant,
            displayName: 'Karthik Rao',
          ),
        ];
        const ticket = DraftTravelTicket(
          localId: 'n1',
          passengerName: 'KARTHIK R',
          farePaise: 45000,
          isNamed: true,
          boarding: 'SBC',
          destination: 'MAS',
          seatOrClass: '3A / B2-14',
          bookingStatus: 'waitlisted',
          assignedParticipantId: 'p2',
          autoMatched: true,
        );

        await tester.pumpWidget(
          _wrap(
            TravelNamedTicketCard(
              ticket: ticket,
              participants: participants,
              onAssign: (id) => assignedId = id,
              onEdit: () => editTapped = true,
              onDelete: () => deleteTapped = true,
              onZeroFare: () {},
              onShareSlotInvite: () {},
              onAddPeople: () {},
            ),
          ),
        );

        expect(find.text('KARTHIK R'), findsOneWidget);
        expect(find.text('SBC → MAS'), findsOneWidget);
        expect(find.text(AppStrings.travelWaitlistedBadge), findsOneWidget);
        expect(find.text(AppStrings.travelAutoMatchedBadge), findsOneWidget);
        expect(find.text('Karthik Rao'), findsOneWidget);

        await tester.tap(find.byTooltip('Edit ticket'));
        await tester.pump();
        expect(editTapped, isTrue);

        await tester.tap(find.byTooltip('Remove ticket'));
        await tester.pump();
        expect(deleteTapped, isTrue);

        // Standalone link icon is removed from card surface.
        expect(find.byIcon(Icons.link_rounded), findsNothing);

        // Tap pill to open aesthetic Assign Ticket bottom sheet.
        await tester.tap(find.text('Karthik Rao'));
        await tester.pumpAndSettle();
        expect(find.text('Assign Ticket'), findsOneWidget);
        expect(find.byIcon(Icons.assignment_ind_rounded), findsOneWidget);
        expect(find.text('Host · You'), findsOneWidget);
        expect(find.text('Invite to Spliqo'), findsOneWidget);
        // Already assigned (1/1) -> Share Invite and Add Contacts are hidden.
        expect(find.text('Share Invite'), findsNothing);
        expect(find.text('Add Contacts'), findsNothing);
        await tester.tap(find.text('Host'));
        await tester.pumpAndSettle();
        expect(assignedId, 'p1');
      },
    );

    testWidgets(
      'TravelNamedTicketCard shows Share Invite Link in sheet when unassigned',
      (tester) async {
        var inviteTapped = false;
        const ticket = DraftTravelTicket(
          localId: 'n2',
          passengerName: 'PRIYA S',
          farePaise: 32000,
          isNamed: true,
          boarding: 'ALLP',
          destination: 'EKLM',
        );

        await tester.pumpWidget(
          _wrap(
            TravelNamedTicketCard(
              ticket: ticket,
              participants: const [],
              onAssign: (_) {},
              onDelete: () {},
              onZeroFare: () {},
              onShareSlotInvite: () => inviteTapped = true,
              onAddPeople: () {},
            ),
          ),
        );

        await tester.tap(find.text(AppStrings.travelAssignToPrompt));
        await tester.pumpAndSettle();
        expect(find.text('Assign Ticket'), findsOneWidget);
        expect(find.text('Share Invite'), findsOneWidget);
        expect(find.text('Add Contacts'), findsOneWidget);
        // Inline side-by-side on the same row.
        expect(
          tester.getCenter(find.text('Share Invite')).dy,
          tester.getCenter(find.text('Add Contacts')).dy,
        );

        await tester.tap(find.text('Share Invite'));
        await tester.pumpAndSettle();
        expect(inviteTapped, isTrue);
      },
    );

    testWidgets(
      'ContactPickerSheet uses compact Contacts/Manual tabs cleanly at 360px',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: const Scaffold(
              body: ContactPickerSheet(
                existingNamesLower: {},
                maxAddCount: 5,
                autoLoadContacts: false,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Add Travellers'), findsOneWidget);
        expect(find.text('Contacts'), findsOneWidget);
        expect(find.text('Manual'), findsOneWidget);
        expect(find.text('Load Device Contacts'), findsOneWidget);

        // Switch to Manual tab and add a traveller cleanly.
        await tester.tap(find.text('Manual'));
        await tester.pumpAndSettle();

        expect(find.text("Friend's name"), findsOneWidget);
        expect(find.text('Phone number'), findsOneWidget);
        expect(find.text('Add Traveller'), findsOneWidget);

        await tester.enterText(
          find.widgetWithText(TextField, "Friend's name"),
          'Karthik Rao',
        );
        await tester.enterText(
          find.widgetWithText(TextField, 'Phone number'),
          '9876543210',
        );
        await tester.tap(find.text('Add Traveller'));
        await tester.pumpAndSettle();

        expect(find.text('Karthik Rao'), findsOneWidget);
        expect(find.text('Add 1 Person'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'TravelTransitScreen shows Host by default, removes Open Room, and submits manual ticket cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const TravelTransitScreen(
                args: TravelTransitRouteArgs(mode: TravelEntryMode.manual),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Host is visible in Travellers from frame 1; QR button sits beside Contacts; Open Room removed.
        expect(find.text('Travellers (1)'), findsOneWidget);
        expect(find.text('Host (Host)'), findsOneWidget);
        expect(find.text(AppStrings.travelQrInviteCTA), findsOneWidget);
        expect(find.text(AppStrings.travelAddContactsCTA), findsOneWidget);
        expect(
          tester.getCenter(find.text(AppStrings.travelQrInviteCTA)).dy,
          tester.getCenter(find.text(AppStrings.travelAddContactsCTA)).dy,
        );
        expect(find.text(AppStrings.travelOpenRoomCTA), findsNothing);

        // Empty-state Add Ticket button opens manual ticket sheet directly.
        await tester.ensureVisible(find.text(AppStrings.travelAddTicketCTA));
        await tester.tap(find.text(AppStrings.travelAddTicketCTA));
        await tester.pumpAndSettle();

        // Submit the manual ticket sheet for Bus/Metro: no passenger name field, Qty visible.
        expect(find.text('Passenger name'), findsNothing);
        expect(find.text('Qty'), findsOneWidget);
        expect(find.text('1'), findsOneWidget);
        await enterAmountViaCalculator(
          tester,
          find.widgetWithText(TextField, 'Fare per ticket'),
          '120',
        );
        await tester.tap(find.byTooltip('Increase quantity'));
        await tester.pump();
        expect(find.text('2'), findsOneWidget);
        expect(find.text('Add 2 Tickets'), findsOneWidget);

        await tester.tap(find.text('Add 2 Tickets'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'TravelTransitScreen Train mode allows optional name, Qty, and guards Review & Finalize until all tickets assigned',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const TravelTransitScreen(
                args: TravelTransitRouteArgs(
                  mode: TravelEntryMode.manual,
                  transitType: TravelTransitType.train,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Train'), findsOneWidget);
        await tester.ensureVisible(find.text(AppStrings.travelAddTicketCTA));
        await tester.tap(find.text(AppStrings.travelAddTicketCTA));
        await tester.pumpAndSettle();

        // Passenger name is optional and Qty is shown for platform/counter train tickets.
        expect(find.text('Passenger name (optional)'), findsOneWidget);
        expect(find.text('Qty'), findsOneWidget);
        expect(find.text('Scan'), findsOneWidget);

        // Entering a real passenger name hides Qty (defaults to 1); clearing restores Qty.
        await tester.enterText(
          find.widgetWithText(TextField, 'Passenger name (optional)'),
          'Karthik',
        );
        await tester.pump();
        expect(find.text('Qty'), findsNothing);
        expect(find.widgetWithText(ElevatedButton, 'Add Ticket'), findsWidgets);

        await tester.enterText(
          find.widgetWithText(TextField, 'Passenger name (optional)'),
          '',
        );
        await tester.pump();
        expect(find.text('Qty'), findsOneWidget);

        await enterAmountViaCalculator(
          tester,
          find.widgetWithText(TextField, 'Fare per ticket'),
          '45',
        );
        await tester.tap(find.byTooltip('Increase quantity'));
        await tester.pump();
        expect(find.text('Add 2 Tickets'), findsOneWidget);
        await tester.tap(find.text('Add 2 Tickets'));
        await tester.pumpAndSettle();

        // Blank passenger name -> shown by fare (never Ticket 1 or Person 1) with Assign (0 / 2).
        expect(find.text('₹45.00 Fare'), findsOneWidget);
        expect(find.text('Ticket 1'), findsNothing);
        expect(find.text('Person 1'), findsNothing);
        expect(find.text('Assign (0 / 2)'), findsOneWidget);
        expect(find.text('0 / 2 tickets assigned'), findsOneWidget);
        expect(find.byIcon(Icons.lock_outline_rounded), findsOneWidget);

        // Open assignment sheet and assign 2 tickets to Host.
        await tester.ensureVisible(find.text('Assign (0 / 2)'));
        await tester.tap(find.text('Assign (0 / 2)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Host'));
        await tester.pump();
        expect(find.text('1 / 2 assigned'), findsOneWidget);

        await tester.tap(find.byTooltip('Assign another ticket to Host'));
        await tester.pump();
        expect(find.text('2 / 2 assigned'), findsOneWidget);
        expect(find.text('Done'), findsOneWidget);
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();

        expect(find.text('2 / 2 tickets assigned'), findsOneWidget);
        expect(find.byIcon(Icons.fact_check_rounded), findsOneWidget);

        // "Add More Tickets" opens the manual entry sheet directly with Scan in top right.
        await tester.ensureVisible(find.text('Add More Tickets'));
        await tester.tap(find.text('Add More Tickets'));
        await tester.pumpAndSettle();
        expect(find.text('Passenger name (optional)'), findsOneWidget);
        expect(find.text('Scan'), findsOneWidget);

        // Tapping Scan opens TravelTicketEntryDialog without the manual option.
        await tester.tap(find.text('Scan'));
        await tester.pumpAndSettle();
        expect(find.text(AppStrings.travelOptionScanTitle), findsOneWidget);
        expect(find.text(AppStrings.travelOptionManualTitle), findsNothing);
      },
    );

    testWidgets(
      'TravelTransitScreen edits and removes named tickets cleanly with no split-mode tab bar',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const TravelTransitScreen(
                args: TravelTransitRouteArgs(
                  mode: TravelEntryMode.manual,
                  transitType: TravelTransitType.train,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Top By Ticket / Equal tab bar is removed.
        expect(find.byType(SegmentedButton<Object>), findsNothing);
        expect(find.text('By Ticket'), findsNothing);

        // Add a named ticket directly from empty-state Add Ticket button.
        await tester.ensureVisible(find.text(AppStrings.travelAddTicketCTA));
        await tester.tap(find.text(AppStrings.travelAddTicketCTA));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextField, 'Passenger name (optional)'),
          'Karthik',
        );
        await enterAmountViaCalculator(
          tester,
          find.widgetWithText(TextField, 'Fare per ticket'),
          '120',
        );
        await tester.tap(
          find.widgetWithText(ElevatedButton, 'Add Ticket').last,
        );
        await tester.pumpAndSettle();

        // Edit the named ticket from the card button.
        await tester.ensureVisible(find.byTooltip('Edit ticket'));
        await tester.tap(find.byTooltip('Edit ticket'));
        await tester.pumpAndSettle();
        expect(find.text('Edit Ticket'), findsOneWidget);
        expect(find.text('Scan'), findsNothing);
        await tester.enterText(
          find.widgetWithText(TextField, 'Passenger name (optional)'),
          'Karthik R',
        );
        await enterAmountViaCalculator(
          tester,
          find.widgetWithText(TextField, 'Fare per ticket'),
          '150',
        );
        await tester.tap(find.text('Save Changes'));
        await tester.pumpAndSettle();
        expect(find.text('Karthik R'), findsOneWidget);
        expect(find.text('₹150.00'), findsWidgets);

        // Remove the ticket cleanly.
        await tester.ensureVisible(find.byTooltip('Remove ticket'));
        await tester.tap(find.byTooltip('Remove ticket'));
        await tester.pumpAndSettle();
        expect(find.text('No tickets added yet'), findsOneWidget);
      },
    );

    test('isGenericTicketPlaceholderName detects synthetic names and keeps real names', () {
      expect(isGenericTicketPlaceholderName(null), isTrue);
      expect(isGenericTicketPlaceholderName(''), isTrue);
      expect(isGenericTicketPlaceholderName('Person 1'), isTrue);
      expect(isGenericTicketPlaceholderName('passenger 2'), isTrue);
      expect(isGenericTicketPlaceholderName('Adult'), isTrue);
      expect(isGenericTicketPlaceholderName('Ticket #3'), isTrue);
      expect(isGenericTicketPlaceholderName('KARTHIK R'), isFalse);
    });

    test(
      'normalizeContactPhone handles Indian formats and rejects invalid',
      () {
        expect(normalizeContactPhone('9876543210'), '+919876543210');
        expect(normalizeContactPhone('09876543210'), '+919876543210');
        expect(normalizeContactPhone('+91 98765 43210'), '+919876543210');
        expect(normalizeContactPhone('919876543210'), '+919876543210');
        expect(normalizeContactPhone('12345'), isNull);
      },
    );

    testWidgets(
      'TravelFeeControlsCard renders 3 colorful fee buttons with icons',
      (tester) async {
        TravelFeeMode? selected;
        final flat = TextEditingController();
        final pg = TextEditingController();
        final gst = TextEditingController();
        final discount = TextEditingController();
        addTearDown(() {
          flat.dispose();
          pg.dispose();
          gst.dispose();
          discount.dispose();
        });

        await tester.pumpWidget(
          _wrap(
            TravelFeeControlsCard(
              feeMode: TravelFeeMode.smart,
              onFeeModeChanged: (m) => selected = m,
              flatFeesController: flat,
              pgChargesController: pg,
              gstController: gst,
              discountController: discount,
              onAmountChanged: () {},
            ),
          ),
        );

        expect(find.byIcon(Icons.auto_awesome_rounded), findsOneWidget);
        expect(find.byIcon(Icons.balance_rounded), findsOneWidget);
        // Appears on both Proportional mode button and GST / Tax fee input.
        expect(find.byIcon(Icons.percent_rounded), findsNWidgets(2));
        expect(find.byIcon(Icons.confirmation_number_outlined), findsOneWidget);
        expect(find.byIcon(Icons.credit_card_outlined), findsOneWidget);
        expect(find.byIcon(Icons.discount_outlined), findsOneWidget);

        await tester.tap(find.text(AppStrings.travelFeeEqual));
        await tester.pump();
        expect(selected, TravelFeeMode.equal);

        await tester.tap(find.text(AppStrings.travelFeeProportional));
        await tester.pump();
        expect(selected, TravelFeeMode.proportional);
      },
    );

    testWidgets(
      'TravelInviteAcceptSheet shows assignment details, Final share, and invokes onAccept',
      (tester) async {
        var accepted = false;
        const session = SessionModel(
          id: 'tr-1',
          hostId: 'u-host',
          title: 'Vande Bharat',
          category: SessionCategory.travelTransit,
          currency: 'INR',
          subtotalPaise: 90000,
          taxPaise: 0,
          serviceChargePaise: 0,
          discountPaise: 0,
          roundOffPaise: 0,
          totalPaise: 90000,
          status: SessionStatus.finalized,
          revision: 2,
          billMetadata: {'transit_type': 'train'},
        );
        const summary = ActiveSessionSummary(
          session: session,
          myRole: ParticipantRole.participant,
          participantCount: 2,
          completedCount: 2,
          mySelectionCompleted: true,
          myAccepted: false,
          hostDisplayName: 'Deva',
          myAssignedItemNames: ['ALLP → EKLM'],
          myFinalAmountPaise: 45000,
        );

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: Scaffold(
                body: TravelInviteAcceptSheet(
                  summary: summary,
                  loadDetails: false,
                  onAccept: () async => accepted = true,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text(AppStrings.travelInviteSheetTitle), findsOneWidget);
        expect(
          find.text(AppStrings.activeSplitNotAcceptedPill),
          findsOneWidget,
        );
        expect(find.text('Hosted by Deva'), findsOneWidget);
        expect(find.text('ALLP → EKLM'), findsOneWidget);
        expect(find.text('₹450.00'), findsOneWidget);
        expect(find.text(AppStrings.finalTag), findsOneWidget);

        await tester.tap(find.text('Accept & View Payment'));
        await tester.pumpAndSettle();
        expect(accepted, isTrue);
      },
    );

    testWidgets(
      'TravelParticipantScreen shows available tickets, waiting state, and host-assigned lock badge',
      (tester) async {
        const travelSession = SessionModel(
          id: 'tr-room',
          hostId: 'u-host',
          title: 'KSRTC Trip',
          category: SessionCategory.travelTransit,
          currency: 'INR',
          subtotalPaise: 6000,
          taxPaise: 0,
          serviceChargePaise: 0,
          discountPaise: 0,
          roundOffPaise: 0,
          totalPaise: 6000,
          status: SessionStatus.active,
          revision: 1,
          billMetadata: {'transit_type': 'bus_metro'},
          items: [
            BillItemModel(
              id: 'i1',
              sessionId: 'tr-room',
              position: 0,
              name: 'ALLP → EKM',
              pricePaise: 3000,
              itemKind: BillItemKind.ticket,
            ),
            BillItemModel(
              id: 'i2',
              sessionId: 'tr-room',
              position: 1,
              name: 'ALLP → EKM',
              pricePaise: 3000,
              itemKind: BillItemKind.ticket,
            ),
          ],
        );

        final testState = SessionRoomState(
          session: travelSession,
          participants: const [
            ParticipantModel(
              id: 'p-guest',
              sessionId: 'tr-room',
              userId: 'u-guest',
              role: ParticipantRole.participant,
              displayName: 'Riya',
            ),
            ParticipantModel(
              id: 'p-host',
              sessionId: 'tr-room',
              userId: 'u-host',
              role: ParticipantRole.host,
              displayName: 'Deva',
            ),
          ],
          claims: const [
            ClaimModel(
              id: 'c1',
              sessionId: 'tr-room',
              itemId: 'i1',
              participantId: 'p-guest',
              source: ClaimSource.hostAssigned,
            ),
          ],
          currentParticipantId: 'p-guest',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRoomProvider('tr-room').overrideWith(
                () => TestSessionRoomNotifier('tr-room', testState),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const TravelParticipantScreen(sessionId: 'tr-room'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('KSRTC Trip'), findsOneWidget);
        expect(find.text('Your Tickets (1)'), findsOneWidget);
        expect(find.text('Assigned by Host'), findsOneWidget);
        expect(find.text('Available Tickets (1)'), findsOneWidget);
        expect(find.text('Select Ticket'), findsOneWidget);
        expect(find.text(AppStrings.estimatedTag), findsOneWidget);
      },
    );

    testWidgets(
      'TravelParticipantScreen shows calm waiting state when no tickets are available yet',
      (tester) async {
        const travelSession = SessionModel(
          id: 'tr-wait',
          hostId: 'u-host',
          title: 'Evening Metro',
          category: SessionCategory.travelTransit,
          currency: 'INR',
          subtotalPaise: 3000,
          taxPaise: 0,
          serviceChargePaise: 0,
          discountPaise: 0,
          roundOffPaise: 0,
          totalPaise: 3000,
          status: SessionStatus.active,
          revision: 1,
          billMetadata: {'transit_type': 'bus_metro'},
          items: [
            BillItemModel(
              id: 'i1',
              sessionId: 'tr-wait',
              position: 0,
              name: 'ALLP → EKM',
              pricePaise: 3000,
              itemKind: BillItemKind.ticket,
            ),
          ],
        );

        const waitState = SessionRoomState(
          session: travelSession,
          participants: [
            ParticipantModel(
              id: 'p-guest',
              sessionId: 'tr-wait',
              userId: 'u-guest',
              role: ParticipantRole.participant,
              displayName: 'Riya',
            ),
            ParticipantModel(
              id: 'p-host',
              sessionId: 'tr-wait',
              userId: 'u-host',
              role: ParticipantRole.host,
              displayName: 'Deva',
            ),
          ],
          claims: [
            ClaimModel(
              id: 'c1',
              sessionId: 'tr-wait',
              itemId: 'i1',
              participantId: 'p-host',
              source: ClaimSource.hostAssigned,
            ),
          ],
          currentParticipantId: 'p-guest',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRoomProvider('tr-wait').overrideWith(
                () => TestSessionRoomNotifier('tr-wait', waitState),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const TravelParticipantScreen(sessionId: 'tr-wait'),
            ),
          ),
        );
        // Disable infinite pulse timer by pumping once with MediaQuery.disableAnimations.
        await tester.pump();

        expect(
          find.text(AppStrings.travelParticipantWaitingTitle),
          findsOneWidget,
        );
        expect(find.textContaining('Waiting for Deva'), findsOneWidget);
        expect(find.text('Other Tickets (1)'), findsOneWidget);
      },
    );

    testWidgets(
      'Travel SettlementScreen shows all 3 payment methods with Provider copy and zero Restaurant copy',
      (tester) async {
        tester.view.physicalSize = const Size(430, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const finalizedTravel = SessionModel(
          id: 'tr-settle',
          hostId: 'u-host',
          title: 'Chennai Express',
          category: SessionCategory.travelTransit,
          currency: 'INR',
          subtotalPaise: 45000,
          taxPaise: 0,
          serviceChargePaise: 0,
          discountPaise: 0,
          roundOffPaise: 0,
          totalPaise: 45000,
          status: SessionStatus.finalized,
          revision: 3,
        );

        const settleState = SessionRoomState(
          session: finalizedTravel,
          participants: [
            ParticipantModel(
              id: 'p-guest',
              sessionId: 'tr-settle',
              userId: 'u-guest',
              role: ParticipantRole.participant,
              displayName: 'Riya',
            ),
            ParticipantModel(
              id: 'p-host',
              sessionId: 'tr-settle',
              userId: 'u-host',
              role: ParticipantRole.host,
              displayName: 'Deva',
            ),
          ],
          settlements: [
            SettlementModel(
              participantId: 'p-guest',
              sessionId: 'tr-settle',
              finalAmountPaise: 45000,
              payPreference: PayPreference.undecided,
              payStatus: PayStatus.unpaid,
            ),
            SettlementModel(
              participantId: 'p-host',
              sessionId: 'tr-settle',
              finalAmountPaise: 0,
              payPreference: PayPreference.undecided,
              payStatus: PayStatus.paid,
            ),
          ],
          currentParticipantId: 'p-guest',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRoomProvider('tr-settle').overrideWith(
                () => TestSessionRoomNotifier('tr-settle', settleState),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const SettlementScreen(sessionId: 'tr-settle'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Split Finalised'), findsOneWidget);
        expect(find.text('Pay to Host'), findsOneWidget);
        expect(find.text('Pay Directly to Provider'), findsOneWidget);
        expect(find.text('Pay to Host Later'), findsOneWidget);
        expect(find.text('Trip Travellers'), findsOneWidget);
        expect(find.text('Paid Provider'), findsOneWidget);
        expect(find.textContaining('Restaurant'), findsNothing);
      },
    );

    testWidgets(
      'TravelParticipantScreen shows Assigning/Reviewing pill instead of Live Sync and breaks down other charges',
      (tester) async {
        const travelSession = SessionModel(
          id: 'tr-charges',
          hostId: 'u-host',
          title: 'Vande Bharat',
          category: SessionCategory.travelTransit,
          currency: 'INR',
          subtotalPaise: 91770,
          taxPaise: 500,
          serviceChargePaise: 850,
          discountPaise: 100,
          roundOffPaise: 0,
          totalPaise: 93020,
          status: SessionStatus.active,
          revision: 1,
          billMetadata: {'transit_type': 'train'},
          items: [
            BillItemModel(
              id: 'i1',
              sessionId: 'tr-charges',
              position: 0,
              name: 'Riya',
              pricePaise: 45000,
              itemKind: BillItemKind.ticket,
            ),
            BillItemModel(
              id: 'i2',
              sessionId: 'tr-charges',
              position: 1,
              name: 'Deva',
              pricePaise: 45000,
              itemKind: BillItemKind.ticket,
            ),
            BillItemModel(
              id: 'f1',
              sessionId: 'tr-charges',
              position: 2,
              name: 'Convenience fee',
              pricePaise: 1770,
              itemKind: BillItemKind.sharedFee,
            ),
          ],
        );

        const activeState = SessionRoomState(
          session: travelSession,
          participants: [
            ParticipantModel(
              id: 'p-guest',
              sessionId: 'tr-charges',
              userId: 'u-guest',
              role: ParticipantRole.participant,
              displayName: 'Riya',
            ),
            ParticipantModel(
              id: 'p-host',
              sessionId: 'tr-charges',
              userId: 'u-host',
              role: ParticipantRole.host,
              displayName: 'Deva',
            ),
          ],
          claims: [
            ClaimModel(
              id: 'c1',
              sessionId: 'tr-charges',
              itemId: 'i1',
              participantId: 'p-guest',
              source: ClaimSource.hostAssigned,
            ),
            ClaimModel(
              id: 'c2',
              sessionId: 'tr-charges',
              itemId: 'i2',
              participantId: 'p-host',
              source: ClaimSource.hostAssigned,
            ),
            ClaimModel(
              id: 'cf1',
              sessionId: 'tr-charges',
              itemId: 'f1',
              participantId: 'p-guest',
              source: ClaimSource.hostAssigned,
            ),
            ClaimModel(
              id: 'cf2',
              sessionId: 'tr-charges',
              itemId: 'f1',
              participantId: 'p-host',
              source: ClaimSource.hostAssigned,
            ),
          ],
          currentParticipantId: 'p-guest',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRoomProvider('tr-charges').overrideWith(
                () => TestSessionRoomNotifier('tr-charges', activeState),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const TravelParticipantScreen(sessionId: 'tr-charges'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Assigning'), findsOneWidget);
        expect(find.text('Live Sync'), findsNothing);
        expect(find.text('Convenience fee'), findsOneWidget);
        expect(find.text('₹17.70'), findsOneWidget);
        expect(find.text('Trip total (split equally by 2)'), findsOneWidget);
        expect(find.text('PG / Convenience Fee'), findsOneWidget);
        expect(find.text('GST / Tax'), findsOneWidget);
        expect(find.text('Discount'), findsOneWidget);
        expect(find.text('Your share of taxes & PG'), findsNothing);
        expect(
          find.text('Your other charges (${AppStrings.estimatedTag})'),
          findsOneWidget,
        );
        expect(find.textContaining('Fares ₹450.00 + charges'), findsOneWidget);

        // Verify Reviewing pill in reviewing status.
        final reviewingState = SessionRoomState(
          session: travelSession.copyWith(status: SessionStatus.reviewing),
          participants: activeState.participants,
          claims: activeState.claims,
          currentParticipantId: 'p-guest',
        );
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey('reviewing_scope'),
            overrides: [
              sessionRoomProvider('tr-charges').overrideWith(
                () => TestSessionRoomNotifier('tr-charges', reviewingState),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const TravelParticipantScreen(sessionId: 'tr-charges'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Reviewing'), findsOneWidget);
        expect(find.text('Live Sync'), findsNothing);
      },
    );

    testWidgets(
      'UpiPaymentSheet shows Provider copy (never Restaurant) for travel direct payment',
      (tester) async {
        final fakeAssist = _StubPaymentAssistService();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              paymentAssistServiceProvider.overrideWithValue(fakeAssist),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: Scaffold(
                body: UpiPaymentSheet(
                  sessionId: 'tr-upi',
                  mode: UpiPaymentSheetMode.payRestaurant,
                  amountPaise: 45000,
                  referenceCode: 'SPL-TR01',
                  payeeName: 'Deva',
                  isTravel: true,
                  onMarkPaid: () async {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.text("I've Paid the Provider · Notify Host"),
          findsOneWidget,
        );
        expect(find.textContaining('Restaurant'), findsNothing);
      },
    );

    testWidgets(
      'TravelTransitScreen persists host assignment immediately before closing bucket sheet',
      (tester) async {
        final fakeRepo = _TrackingTravelSessionRepository(
          session: const SessionModel(
            id: 'tr-live',
            hostId: 'u-host',
            title: 'KSRTC Live',
            category: SessionCategory.travelTransit,
            currency: 'INR',
            subtotalPaise: 6000,
            taxPaise: 0,
            serviceChargePaise: 0,
            discountPaise: 0,
            roundOffPaise: 0,
            totalPaise: 6000,
            status: SessionStatus.active,
            revision: 1,
            billMetadata: {'transit_type': 'bus_metro'},
            items: [
              BillItemModel(
                id: 'item-1',
                sessionId: 'tr-live',
                position: 0,
                name: 'Ticket (ALLP → EKM)',
                pricePaise: 3000,
                itemKind: BillItemKind.ticket,
              ),
              BillItemModel(
                id: 'item-2',
                sessionId: 'tr-live',
                position: 1,
                name: 'Ticket (ALLP → EKM)',
                pricePaise: 3000,
                itemKind: BillItemKind.ticket,
              ),
            ],
          ),
          participants: const [
            ParticipantModel(
              id: 'p-host',
              sessionId: 'tr-live',
              userId: 'u-host',
              role: ParticipantRole.host,
              displayName: 'Deva',
            ),
            ParticipantModel(
              id: 'p-guest',
              sessionId: 'tr-live',
              userId: 'u-guest',
              role: ParticipantRole.participant,
              displayName: 'Riya',
            ),
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRepositoryProvider.overrideWithValue(fakeRepo),
              supabaseClientProvider.overrideWithValue(_StubSupabaseClient()),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: TravelTransitScreen(
                args: TravelTransitRouteArgs(
                  mode: TravelEntryMode.manual,
                  transitType: TravelTransitType.busMetro,
                  initialSession: fakeRepo.session,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open the bucket assignment sheet.
        await tester.tap(find.text('Assign (0 / 2)'));
        await tester.pumpAndSettle();

        // Verify "On Spliqo" text is completely gone.
        expect(find.textContaining('On Spliqo'), findsNothing);

        // Assign Riya once inside the open sheet (NOT the Travellers chip behind it).
        await tester.tap(find.text('Riya').last);
        await tester.pumpAndSettle();

        // Assert ONLY the modified ticket (item-1) was sent so concurrent
        // participant claims on item-2 are never overwritten.
        expect(fakeRepo.assignmentCalls, hasLength(1));
        expect(fakeRepo.assignmentCalls.first['sessionId'], 'tr-live');
        final sentAssignments =
            fakeRepo.assignmentCalls.first['assignments']
                as List<Map<String, dynamic>>;
        expect(sentAssignments, hasLength(1));
        expect(sentAssignments.first['item_id'], 'item-1');
        expect(sentAssignments.first['participant_ids'], ['p-guest']);
      },
    );

    testWidgets(
      'TravelTransitScreen auto-creates draft on first ticket and deletes draft via rounded button',
      (tester) async {
        final fakeRepo = _TrackingTravelSessionRepository(
          session: null,
          participants: const [
            ParticipantModel(
              id: 'p-host',
              sessionId: 'tr-auto',
              userId: 'u-host',
              role: ParticipantRole.host,
              displayName: 'Deva',
            ),
          ],
        );
        var popped = false;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRepositoryProvider.overrideWithValue(fakeRepo),
              supabaseClientProvider.overrideWithValue(_StubSupabaseClient()),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () {
                        Navigator.of(ctx)
                            .push(
                              MaterialPageRoute<void>(
                                builder: (_) => const TravelTransitScreen(
                                  args: TravelTransitRouteArgs(
                                    mode: TravelEntryMode.manual,
                                    transitType: TravelTransitType.busMetro,
                                  ),
                                ),
                              ),
                            )
                            .then((_) => popped = true);
                      },
                      child: const Text('Open Travel'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Travel'));
        await tester.pumpAndSettle();

        // Delete button stays hidden until the first ticket creates a server draft.
        expect(
          find.byKey(const ValueKey('travel_delete_draft_btn')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('travel_status_pill_unsaved')),
          findsOneWidget,
        );

        // Adding the first ticket automatically creates a server draft.
        await tester.tap(find.text(AppStrings.travelAddTicketCTA));
        await tester.pumpAndSettle();

        await enterAmountViaCalculator(
          tester,
          find.widgetWithText(TextField, 'Fare per ticket'),
          '40',
        );
        await tester.tap(find.text('Add Ticket').last);
        await tester.pumpAndSettle();

        expect(fakeRepo.createdDraftPayloads, hasLength(1));
        expect(
          fakeRepo.createdDraftPayloads.first['category'],
          'travel_transit',
        );
        expect(fakeRepo.createdDraftPayloads.first['total_paise'], 4000);
        // Delete button now appears beside Review & Finalize and saved pill shows.
        expect(
          find.byKey(const ValueKey('travel_delete_draft_btn')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('travel_status_pill_saved')),
          findsOneWidget,
        );
        // Default ticket card view hides inline Qty stepper (edit via Edit sheet).
        expect(find.text('Qty'), findsNothing);

        // Tap rounded delete button and confirm.
        await tester.tap(find.byKey(const ValueKey('travel_delete_draft_btn')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('travel_confirm_delete_btn')),
        );
        await tester.pumpAndSettle();

        expect(fakeRepo.deletedIds, ['tr-auto']);
        expect(popped, isTrue);
      },
    );

    testWidgets(
      'ParticipantItemsSheet shows travel ticket empty state (no food icon/copy)',
      (tester) async {
        const travelSession = SessionModel(
          id: 'tr-empty-sheet',
          hostId: 'u-host',
          title: 'Metro Ride',
          category: SessionCategory.travelTransit,
          currency: 'INR',
          subtotalPaise: 3000,
          taxPaise: 0,
          serviceChargePaise: 0,
          discountPaise: 0,
          roundOffPaise: 0,
          totalPaise: 3000,
          status: SessionStatus.finalized,
          revision: 2,
        );
        const participant = ParticipantModel(
          id: 'p-guest',
          sessionId: 'tr-empty-sheet',
          userId: 'u-guest',
          role: ParticipantRole.participant,
          displayName: 'Riya',
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Builder(
              builder: (ctx) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () {
                      ParticipantItemsSheet.show(
                        ctx,
                        participant: participant,
                        isYou: false,
                        session: travelSession,
                        claims: const [],
                        isFinalized: true,
                      );
                    },
                    child: const Text('Open Breakdown'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Breakdown'));
        await tester.pumpAndSettle();

        expect(find.text('No tickets assigned yet'), findsOneWidget);
        expect(find.byIcon(Icons.confirmation_number_outlined), findsOneWidget);
        expect(find.text('0 tickets assigned'), findsOneWidget);
        expect(find.text('No items claimed yet'), findsNothing);
        expect(find.byIcon(Icons.restaurant_menu_rounded), findsNothing);
      },
    );

    testWidgets(
      'TravelParticipantScreen strips legacy Ticket N prefix and shows route icon',
      (tester) async {
        const travelSession = SessionModel(
          id: 'tr-legacy-route',
          hostId: 'u-host',
          title: 'KSRTC',
          category: SessionCategory.travelTransit,
          currency: 'INR',
          subtotalPaise: 3000,
          taxPaise: 0,
          serviceChargePaise: 0,
          discountPaise: 0,
          roundOffPaise: 0,
          totalPaise: 3000,
          status: SessionStatus.active,
          revision: 1,
          billMetadata: {'transit_type': 'bus_metro'},
          items: [
            BillItemModel(
              id: 'i1',
              sessionId: 'tr-legacy-route',
              position: 0,
              name: 'Ticket 1 (ALLP → EKM)',
              pricePaise: 3000,
              itemKind: BillItemKind.ticket,
            ),
          ],
        );

        const roomState = SessionRoomState(
          session: travelSession,
          participants: [
            ParticipantModel(
              id: 'p-guest',
              sessionId: 'tr-legacy-route',
              userId: 'u-guest',
              role: ParticipantRole.participant,
              displayName: 'Riya',
            ),
            ParticipantModel(
              id: 'p-host',
              sessionId: 'tr-legacy-route',
              userId: 'u-host',
              role: ParticipantRole.host,
              displayName: 'Deva',
            ),
          ],
          claims: [
            ClaimModel(
              id: 'c1',
              sessionId: 'tr-legacy-route',
              itemId: 'i1',
              participantId: 'p-guest',
              source: ClaimSource.hostAssigned,
            ),
          ],
          currentParticipantId: 'p-guest',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRoomProvider('tr-legacy-route').overrideWith(
                () => TestSessionRoomNotifier('tr-legacy-route', roomState),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const TravelParticipantScreen(sessionId: 'tr-legacy-route'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('ALLP → EKM'), findsOneWidget);
        expect(find.text('Ticket 1 (ALLP → EKM)'), findsNothing);
        expect(find.byIcon(Icons.route_rounded), findsOneWidget);
      },
    );

    testWidgets(
      'TravelParticipantScreen shows Split Deleted dialog when host deletes split',
      (tester) async {
        const travelSession = SessionModel(
          id: 'tr-deleted',
          hostId: 'u-host',
          title: 'Evening Metro',
          category: SessionCategory.travelTransit,
          currency: 'INR',
          subtotalPaise: 3000,
          taxPaise: 0,
          serviceChargePaise: 0,
          discountPaise: 0,
          roundOffPaise: 0,
          totalPaise: 3000,
          status: SessionStatus.active,
          revision: 1,
          billMetadata: {'transit_type': 'bus_metro'},
        );

        const deletedState = SessionRoomState(
          session: travelSession,
          participants: [
            ParticipantModel(
              id: 'p-guest',
              sessionId: 'tr-deleted',
              userId: 'u-guest',
              role: ParticipantRole.participant,
              displayName: 'Riya',
            ),
          ],
          currentParticipantId: 'p-guest',
          isDeletedByHost: true,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRoomProvider('tr-deleted').overrideWith(
                () => TestSessionRoomNotifier('tr-deleted', deletedState),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () {
                        Navigator.of(ctx).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const TravelParticipantScreen(
                              sessionId: 'tr-deleted',
                            ),
                          ),
                        );
                      },
                      child: const Text('Open Deleted Trip'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Deleted Trip'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.text('Split Deleted'), findsOneWidget);
        expect(
          find.text(
            'The host deleted this trip split. You will be returned to Home.',
          ),
          findsOneWidget,
        );
        expect(find.text(AppStrings.backToHomeCTA), findsOneWidget);

        await tester.tap(find.text(AppStrings.backToHomeCTA));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.text('Open Deleted Trip'), findsOneWidget);
      },
    );

    testWidgets(
      'Bus/Metro TravelTransitScreen has empty Trip Name, status pill, dock icon, and delete button',
      (tester) async {
        final fakeRepo = _TrackingTravelSessionRepository(
          session: null,
          participants: const [
            ParticipantModel(
              id: 'p-host',
              sessionId: 'tr-bus',
              userId: 'u-host',
              role: ParticipantRole.host,
              displayName: 'Deva',
            ),
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRepositoryProvider.overrideWithValue(fakeRepo),
              supabaseClientProvider.overrideWithValue(_StubSupabaseClient()),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const TravelTransitScreen(
                args: TravelTransitRouteArgs(
                  mode: TravelEntryMode.manual,
                  transitType: TravelTransitType.busMetro,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // No default "Transit Trip" placeholder text pre-filled.
        expect(find.text('Transit Trip'), findsNothing);
        expect(
          find.byKey(const ValueKey('travel_status_pill_unsaved')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('travel_delete_draft_btn')),
          findsNothing,
        );
        expect(find.byIcon(Icons.confirmation_number_outlined), findsWidgets);

        // Adding a ticket saves draft, reveals delete button, and switches status pill.
        await tester.tap(find.text(AppStrings.travelAddTicketCTA));
        await tester.pumpAndSettle();
        await enterAmountViaCalculator(
          tester,
          find.widgetWithText(TextField, 'Fare per ticket'),
          '35',
        );
        await tester.tap(find.text('Add Ticket').last);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('travel_delete_draft_btn')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('travel_status_pill_saved')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'HostReviewScreen uses Tickets/Trip copy (never Items/Bill) for travel sessions',
      (tester) async {
        tester.view.physicalSize = const Size(430, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const travelReview = SessionModel(
          id: 'tr-review',
          hostId: 'u-host',
          title: 'Vande Bharat',
          category: SessionCategory.travelTransit,
          currency: 'INR',
          subtotalPaise: 46770,
          taxPaise: 0,
          serviceChargePaise: 0,
          discountPaise: 0,
          roundOffPaise: 0,
          totalPaise: 46770,
          status: SessionStatus.reviewing,
          revision: 2,
          billMetadata: {'transit_type': 'train'},
          items: [
            BillItemModel(
              id: 't1',
              sessionId: 'tr-review',
              position: 0,
              name: 'ALLP → EKM',
              pricePaise: 45000,
              itemKind: BillItemKind.ticket,
            ),
            BillItemModel(
              id: 'f1',
              sessionId: 'tr-review',
              position: 1,
              name: 'Convenience Fee',
              pricePaise: 1770,
              itemKind: BillItemKind.sharedFee,
            ),
          ],
        );

        const reviewState = SessionRoomState(
          session: travelReview,
          participants: [
            ParticipantModel(
              id: 'p-host',
              sessionId: 'tr-review',
              userId: 'u-host',
              role: ParticipantRole.host,
              displayName: 'Deva',
            ),
            ParticipantModel(
              id: 'p-guest',
              sessionId: 'tr-review',
              userId: 'u-guest',
              role: ParticipantRole.participant,
              displayName: 'Riya',
            ),
          ],
          claims: [
            ClaimModel(
              id: 'c1',
              sessionId: 'tr-review',
              itemId: 't1',
              participantId: 'p-guest',
              source: ClaimSource.hostAssigned,
            ),
            ClaimModel(
              id: 'cf1',
              sessionId: 'tr-review',
              itemId: 'f1',
              participantId: 'p-guest',
              source: ClaimSource.hostAssigned,
            ),
          ],
          currentParticipantId: 'p-host',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRoomProvider('tr-review').overrideWith(
                () => TestSessionRoomNotifier('tr-review', reviewState),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const HostReviewScreen(sessionId: 'tr-review'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Traveller Allocation Preview'), findsOneWidget);
        expect(find.text('1/1 ticket assigned'), findsOneWidget);
        expect(find.textContaining('1 ticket assigned · Est.'), findsOneWidget);
        expect(find.text('Trip Summary'), findsOneWidget);
        expect(find.text('Finalise Trip & Generate Shares'), findsOneWidget);
        expect(find.textContaining('items claimed'), findsNothing);
        expect(find.textContaining('items allocated'), findsNothing);
        expect(find.text('Bill Reconciliation'), findsNothing);
        expect(find.textContaining('Finalise Bill'), findsNothing);
      },
    );
  });
}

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

class _StubPaymentAssistService extends PaymentAssistService {
  new() : super(secureStorage: SecureStorageService());

  @override
  Future<List<InstalledUpiApp>> getInstalledUpiApps() async => const [
    InstalledUpiApp(id: 'com.google.android.apps.nbu.paisa.user', name: 'GPay'),
  ];
}

class _TrackingTravelSessionRepository extends FakeSessionRepository {
  new({required super.session, required super.participants});

  final List<Map<String, dynamic>> assignmentCalls = [];
  final List<String> deletedIds = [];

  @override
  Future<SessionModel> createDraftSession(
    Map<String, dynamic> draftData, {
    String? idempotencyKey,
  }) async {
    createdDraftPayloads.add(draftData);
    final rawItems = (draftData['items'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>();
    final created = SessionModel(
      id: 'tr-auto',
      hostId: 'u-host',
      title: draftData['title'] as String? ?? 'Bus / Metro Trip',
      category: SessionCategory.travelTransit,
      currency: 'INR',
      subtotalPaise: draftData['subtotal_paise'] as int,
      taxPaise: draftData['tax_paise'] as int? ?? 0,
      serviceChargePaise: draftData['service_charge_paise'] as int? ?? 0,
      discountPaise: draftData['discount_paise'] as int? ?? 0,
      roundOffPaise: draftData['round_off_paise'] as int? ?? 0,
      totalPaise: draftData['total_paise'] as int,
      status: SessionStatus.draft,
      revision: 1,
      items: [
        for (var i = 0; i < rawItems.length; i++)
          BillItemModel(
            id: 'srv-item-$i',
            sessionId: 'tr-auto',
            position: i,
            name: rawItems[i]['name'] as String,
            pricePaise: rawItems[i]['price_paise'] as int,
            itemKind: BillItemKind.fromString(
              rawItems[i]['item_kind'] as String? ?? 'ticket',
            ),
          ),
      ],
    );
    session = created;
    return created;
  }

  @override
  Future<void> deleteSession(String sessionId) async {
    deletedIds.add(sessionId);
  }

  @override
  Future<Map<String, dynamic>> updateTicketAssignments({
    required String sessionId,
    required List<Map<String, dynamic>> assignments,
    bool syncSharedFees = true,
    List<String> lockedParticipantIds = const <String>[],
  }) async {
    assignmentCalls.add({
      'sessionId': sessionId,
      'assignments': assignments,
      'syncSharedFees': syncSharedFees,
    });
    return {
      'session_id': sessionId,
      'assigned_item_count': assignments
          .where((a) => (a['participant_ids'] as List<dynamic>).isNotEmpty)
          .length,
      'total_claim_count': assignments.length,
    };
  }
}
