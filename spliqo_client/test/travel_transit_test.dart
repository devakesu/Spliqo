import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/theme/app_theme.dart';
import 'package:spliqo/core/utils/sha256_util.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/travel_ticket_models.dart';
import 'package:spliqo/domain/travel/fuzzy_matcher.dart';
import 'package:spliqo/domain/travel/travel_fee_calculator.dart';
import 'package:spliqo/presentation/widgets/travel/travel_fare_bucket_card.dart';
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

    test('groupIntoFareBuckets groups identical fares cleanly', () {
      final buckets = TravelFeeCalculator.groupIntoFareBuckets(const [
        DraftTravelTicket(localId: 'b1', farePaise: 5000, isNamed: false),
        DraftTravelTicket(localId: 'b2', farePaise: 3000, isNamed: false),
        DraftTravelTicket(localId: 'b3', farePaise: 3000, isNamed: false),
        DraftTravelTicket(localId: 'b4', farePaise: 5000, isNamed: false),
        DraftTravelTicket(localId: 'b5', farePaise: 3000, isNamed: false),
      ]);

      expect(buckets.length, 2);
      expect(buckets[0].farePaise, 3000);
      expect(buckets[0].totalCount, 3);
      expect(buckets[1].farePaise, 5000);
      expect(buckets[1].totalCount, 2);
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
      'TravelCategoryDialog shows Bus/Metro/Train and Coming soon Auto/Taxi',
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

        expect(find.text(AppStrings.travelSubTransitTitle), findsOneWidget);
        expect(find.text(AppStrings.travelSubAutoTitle), findsOneWidget);
        expect(find.text(AppStrings.comingSoonBadge), findsOneWidget);

        await tester.tap(find.text(AppStrings.travelSubTransitTitle));
        await tester.pumpAndSettle();
        expect(picked, TravelSubCategory.busMetroTrain);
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
      'TravelFareBucketCard supports tap, long-press, and cross-bucket lock',
      (tester) async {
        String? tappedId;
        String? longPressedId;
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
          tickets: [
            DraftTravelTicket(localId: 't1', farePaise: 3000, isNamed: false),
            DraftTravelTicket(localId: 't2', farePaise: 3000, isNamed: false),
            DraftTravelTicket(localId: 't3', farePaise: 3000, isNamed: false),
          ],
        );

        await tester.pumpWidget(
          _wrap(
            TravelFareBucketCard(
              bucket: bucket,
              participants: participants,
              assignedInOtherBuckets: const {'p2'},
              allowMultiPerPerson: false,
              onTapParticipant: (id) => tappedId = id,
              onLongPressParticipant: (id) => longPressedId = id,
              onAddCount: () {},
              onRemoveCount: () {},
              onShareOpenSlot: () {},
            ),
          ),
        );

        expect(find.text('0 / 3 assigned'), findsOneWidget);
        expect(find.byIcon(Icons.lock_rounded), findsOneWidget);

        await tester.tap(find.text('Host'));
        await tester.pump();
        expect(tappedId, 'p1');

        await tester.longPress(find.text('Host'));
        await tester.pump();
        expect(longPressedId, 'p1');

        // Locked participant tap must not fire.
        tappedId = null;
        await tester.tap(find.text('Riya'));
        await tester.pump();
        expect(tappedId, isNull);
      },
    );

    testWidgets(
      'TravelNamedTicketCard renders passenger name, WL and Matched badges',
      (tester) async {
        const participants = [
          ParticipantModel(
            id: 'p1',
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
          seatOrClass: '3A / B2-14',
          bookingStatus: 'waitlisted',
          assignedParticipantId: 'p1',
          autoMatched: true,
        );

        await tester.pumpWidget(
          _wrap(
            TravelNamedTicketCard(
              ticket: ticket,
              participants: participants,
              onAssign: (_) {},
              onDelete: () {},
              onZeroFare: () {},
              onShareSlotInvite: () {},
            ),
          ),
        );

        expect(find.text('KARTHIK R'), findsOneWidget);
        expect(find.text(AppStrings.travelWaitlistedBadge), findsOneWidget);
        expect(find.text(AppStrings.travelAutoMatchedBadge), findsOneWidget);
        expect(find.text('Karthik Rao'), findsOneWidget);
      },
    );
  });
}
