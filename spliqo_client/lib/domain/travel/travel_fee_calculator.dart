/// Pure Dart integer-paise calculator for Travel fee modes and fare buckets.
///
/// Maps all three fee modes (Smart / Equal / Proportional) cleanly onto
/// `bill_items` (`item_kind = 'ticket' | 'shared_fee'`) and session adjustment
/// fields without modifying the core Largest Remainder allocation engine.
library;

import 'package:spliqo/domain/models/travel_ticket_models.dart';

/// Reconciled draft payload fields ready for `POST/PUT /v1/sessions/draft`.
class TravelDraftCalculation {
  const new({
    required this.ticketSumPaise,
    required this.sharedFeeItemPaise,
    required this.subtotalPaise,
    required this.taxPaise,
    required this.serviceChargePaise,
    required this.discountPaise,
    required this.roundOffPaise,
    required this.totalPaise,
    required this.billItems,
    required this.ticketLocalIdsInOrder,
  });

  final int ticketSumPaise;
  final int sharedFeeItemPaise;
  final int subtotalPaise;
  final int taxPaise;
  final int serviceChargePaise;
  final int discountPaise;
  final int roundOffPaise;
  final int totalPaise;
  final List<Map<String, Object>> billItems;

  /// Parallel list mapping each `bill_kind == 'ticket'` position to its local ticket ID.
  final List<String> ticketLocalIdsInOrder;

  bool get isReconciled =>
      subtotalPaise >= 1 &&
      totalPaise >= 1 &&
      totalPaise <= 10_000_000 &&
      (subtotalPaise +
              taxPaise +
              serviceChargePaise -
              discountPaise +
              roundOffPaise) ==
          totalPaise;
}

/// Pure calculator for Travel drafts and fare buckets.
abstract final class TravelFeeCalculator {
  /// Groups unnamed tickets with identical fare and route into sorted [FareBucketGroup]s.
  static List<FareBucketGroup> groupIntoFareBuckets(
    List<DraftTravelTicket> tickets,
  ) {
    final map = <String, List<DraftTravelTicket>>{};
    for (final t in tickets) {
      final b = (t.boarding ?? '').trim().toLowerCase();
      final d = (t.destination ?? '').trim().toLowerCase();
      final key = '${t.farePaise}|$b|$d';
      map.putIfAbsent(key, () => <DraftTravelTicket>[]).add(t);
    }
    final groups =
        <FareBucketGroup>[
          for (final list in map.values)
            FareBucketGroup(
              farePaise: list.first.farePaise,
              boarding: list.first.boarding,
              destination: list.first.destination,
              tickets: list,
            ),
        ]..sort((a, b) {
          final fareCmp = a.farePaise.compareTo(b.farePaise);
          if (fareCmp != 0) {
            return fareCmp;
          }
          return (a.routeLabel ?? '').compareTo(b.routeLabel ?? '');
        });
    return groups;
  }

  /// Computes exact integer-paise session fields and `bill_items` for [feeMode].
  ///
  /// Zero-fare tickets (e.g. cancelled/WL zeroed by host) are omitted from
  /// `bill_items` because the DB enforces `price_paise >= 1`.
  static TravelDraftCalculation calculate({
    required List<DraftTravelTicket> tickets,
    required int flatFeesPaise,
    required int pgChargesPaise,
    required int gstPaise,
    required int discountPaise,
    required int roundOffPaise,
    required TravelFeeMode feeMode,
  }) {
    final activeTickets = tickets.where((t) => t.farePaise > 0).toList();
    final ticketSum = activeTickets.fold<int>(0, (sum, t) => sum + t.farePaise);

    final billItems = <Map<String, Object>>[];
    final localIds = <String>[];
    var pos = 0;

    for (final t in activeTickets) {
      final route = t.routeLabel;
      final String rawName;
      if (t.isNamed) {
        final namedLabel = t.displayLabelAt(pos + 1).trim();
        rawName = route != null ? '$namedLabel ($route)' : namedLabel;
      } else {
        // Unnamed tickets use their boarding → destination route directly
        // (matching the host bucket card) without "Ticket 1 / Ticket 2" prefixes.
        rawName = route ?? 'Ticket';
      }
      final name = rawName.length > 80 ? rawName.substring(0, 80) : rawName;
      billItems.add({
        if (t.serverItemId != null) 'id': t.serverItemId!,
        'name': name,
        'price_paise': t.farePaise,
        'position': pos,
        'item_kind': 'ticket',
      });
      localIds.add(t.localId);
      pos++;
    }

    var sharedFeeItemPaise = 0;
    var taxPaise = 0;
    var serviceChargePaise = 0;

    switch (feeMode) {
      case TravelFeeMode.smart:
        sharedFeeItemPaise = flatFeesPaise;
        serviceChargePaise = pgChargesPaise;
        taxPaise = gstPaise;
      case TravelFeeMode.equal:
        sharedFeeItemPaise = flatFeesPaise + pgChargesPaise + gstPaise;
        serviceChargePaise = 0;
        taxPaise = 0;
      case TravelFeeMode.proportional:
        sharedFeeItemPaise = 0;
        serviceChargePaise = flatFeesPaise + pgChargesPaise;
        taxPaise = gstPaise;
    }

    if (sharedFeeItemPaise > 0) {
      billItems.add({
        'name': feeMode == TravelFeeMode.equal
            ? 'Shared Fees & Charges'
            : 'Convenience Fee',
        'price_paise': sharedFeeItemPaise,
        'position': pos,
        'item_kind': 'shared_fee',
      });
    }

    final subtotal = ticketSum + sharedFeeItemPaise;
    final total =
        subtotal +
        taxPaise +
        serviceChargePaise -
        discountPaise +
        roundOffPaise;

    return TravelDraftCalculation(
      ticketSumPaise: ticketSum,
      sharedFeeItemPaise: sharedFeeItemPaise,
      subtotalPaise: subtotal,
      taxPaise: taxPaise,
      serviceChargePaise: serviceChargePaise,
      discountPaise: discountPaise,
      roundOffPaise: roundOffPaise,
      totalPaise: total,
      billItems: billItems,
      ticketLocalIdsInOrder: localIds,
    );
  }
}
