import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/theme/app_theme.dart';
import 'package:spliqo/core/utils/contact_picker_service.dart';
import 'package:spliqo/core/utils/sha256_util.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/travel_ticket_models.dart';
import 'package:spliqo/domain/travel/fuzzy_matcher.dart';
import 'package:spliqo/domain/travel/travel_fee_calculator.dart';
import 'package:spliqo/presentation/screens/travel_transit_screen.dart';
import 'package:spliqo/presentation/widgets/contact_picker_sheet.dart';
import 'package:spliqo/presentation/widgets/travel/travel_fare_bucket_card.dart';
import 'package:spliqo/presentation/widgets/travel/travel_fee_controls_card.dart';
import 'package:spliqo/presentation/widgets/travel/travel_named_ticket_card.dart';
import 'package:spliqo/presentation/widgets/travel_category_dialog.dart';
import 'package:spliqo/presentation/widgets/travel_ticket_entry_dialog.dart';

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
        expect(find.text(AppStrings.comingSoonBadge), findsOneWidget);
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
        expect(find.text('Qty'), findsOneWidget);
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
      'ContactPickerSheet renders stacked Add Traveller form cleanly at 360px',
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
        expect(find.text("Friend's name"), findsOneWidget);
        expect(find.text('Phone number'), findsOneWidget);
        expect(find.text('Add Traveller'), findsOneWidget);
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

        // Host is visible in Travellers from frame 1; Open Room is removed.
        expect(find.text('Travellers (1)'), findsOneWidget);
        expect(find.text('Host (Host)'), findsOneWidget);
        expect(find.text(AppStrings.travelOpenRoomCTA), findsNothing);

        // Open manual ticket sheet via Add Ticket -> Enter Manually.
        await tester.ensureVisible(find.text(AppStrings.travelAddTicketCTA));
        await tester.tap(find.text(AppStrings.travelAddTicketCTA));
        await tester.pumpAndSettle();
        await tester.tap(find.text(AppStrings.travelOptionManualTitle));
        await tester.pumpAndSettle();

        // Submit the manual ticket sheet for Bus/Metro: no passenger name field, Qty visible.
        expect(find.text('Passenger name'), findsNothing);
        expect(find.text('Qty'), findsOneWidget);
        expect(find.text('1'), findsOneWidget);
        await tester.enterText(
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
        await tester.tap(find.text(AppStrings.travelOptionManualTitle));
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

        await tester.enterText(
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

        // Add a named ticket.
        await tester.ensureVisible(find.text(AppStrings.travelAddTicketCTA));
        await tester.tap(find.text(AppStrings.travelAddTicketCTA));
        await tester.pumpAndSettle();
        await tester.tap(find.text(AppStrings.travelOptionManualTitle));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextField, 'Passenger name (optional)'),
          'Karthik',
        );
        await tester.enterText(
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
        await tester.enterText(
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
        expect(find.byIcon(Icons.percent_rounded), findsOneWidget);

        await tester.tap(find.text(AppStrings.travelFeeEqual));
        await tester.pump();
        expect(selected, TravelFeeMode.equal);

        await tester.tap(find.text(AppStrings.travelFeeProportional));
        await tester.pump();
        expect(selected, TravelFeeMode.proportional);
      },
    );
  });
}
