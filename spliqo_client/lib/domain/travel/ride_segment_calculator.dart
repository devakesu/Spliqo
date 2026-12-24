/// Pure Dart integer-paise Shared Segment calculator for Travel Rides.
///
/// Mirrors `app/domain/travel_ride.py` identically. Zero Flutter imports,
/// zero floats in money or distance-weight math, and zero side effects.
library;

import 'package:spliqo/domain/allocation/allocation.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/travel_ride_models.dart';

const int minRideStops = 2;
const int maxRideStops = 15;
const int maxLegNameLength = 80;
const int maxLegDistanceMeters = 50000000;
const String _arrow = ' → ';

/// Integer-only parser and formatter for kilometer/meter leg distances.
abstract final class DistanceParser {
  static final RegExp _kmPattern = RegExp(r'^(\d+)(?:\.(\d{1,3}))?$');

  /// Parses user km text (e.g. `"4"`, `"4.2"`, `"12.35"`) into integer meters.
  ///
  /// Returns `null` when empty, non-positive, invalid, or exceeding 50,000 km.
  static int? parseKmToMeters(String raw) {
    final cleaned = raw.trim().replaceAll(',', '');
    if (cleaned.isEmpty) {
      return null;
    }
    final match = _kmPattern.firstMatch(cleaned);
    if (match == null) {
      return null;
    }
    final wholeKm = int.tryParse(match.group(1)!);
    if (wholeKm == null) {
      return null;
    }
    final fracStr = (match.group(2) ?? '').padRight(3, '0');
    final fracMeters = int.tryParse(fracStr) ?? 0;
    final totalMeters = wholeKm * 1000 + fracMeters;
    if (totalMeters < 1 || totalMeters > maxLegDistanceMeters) {
      return null;
    }
    return totalMeters;
  }

  /// Formats integer meters as `"850 m"`, `"4 km"`, or `"4.2 km"` without floats.
  static String formatMeters(int meters) {
    if (meters < 1000) {
      return '$meters m';
    }
    final whole = meters ~/ 1000;
    final rem = meters % 1000;
    if (rem == 0) {
      return '$whole km';
    }
    final tenths = (rem + 50) ~/ 100;
    if (tenths >= 10) {
      return '${whole + 1} km';
    }
    if (tenths == 0) {
      return '$whole km';
    }
    return '$whole.$tenths km';
  }

  /// Formats integer meters as an editable km text field value (e.g. `"4.2"`).
  static String formatMetersForInput(int meters) {
    final whole = meters ~/ 1000;
    final rem = meters % 1000;
    if (rem == 0) {
      return '$whole';
    }
    var frac = rem.toString().padLeft(3, '0');
    while (frac.endsWith('0')) {
      frac = frac.substring(0, frac.length - 1);
    }
    return '$whole.$frac';
  }
}

/// Computed consecutive leg corresponding 1:1 to a `bill_items` row (`item_kind = 'leg'`).
class ComputedRideLeg {
  const new({
    required this.position,
    required this.name,
    required this.pricePaise,
    required this.weight,
    this.distanceMeters,
  });

  final int position;
  final String name;
  final int pricePaise;
  final int weight;
  final int? distanceMeters;
}

/// Complete reconciled payload calculation for a `travel_ride` session.
class RideDraftCalculation {
  const new({
    required this.legs,
    required this.subtotalPaise,
    required this.serviceChargePaise,
    required this.taxPaise,
    required this.discountPaise,
    required this.roundOffPaise,
    required this.totalPaise,
    required this.billItems,
    required this.rideDetailsJson,
  });

  final List<ComputedRideLeg> legs;
  final int subtotalPaise;
  final int serviceChargePaise;
  final int taxPaise;
  final int discountPaise;
  final int roundOffPaise;
  final int totalPaise;
  final List<Map<String, Object>> billItems;
  final Map<String, Object> rideDetailsJson;

  bool get isReconciled =>
      subtotalPaise >= legs.length &&
      totalPaise >= 1 &&
      totalPaise <= maxReceiptTotalPaise &&
      (subtotalPaise +
              taxPaise +
              serviceChargePaise -
              discountPaise +
              roundOffPaise) ==
          totalPaise;
}

/// Pure Shared Segment calculator mirroring `app/domain/travel_ride.py`.
abstract final class RideSegmentCalculator {
  /// Formats `'<start> → <end>'` with balanced truncation to `<= 80` chars.
  static String formatLegName(String startLabel, String endLabel) {
    final start = startLabel.trim().isEmpty ? 'Start' : startLabel.trim();
    final end = endLabel.trim().isEmpty ? 'End' : endLabel.trim();
    final combined = '$start$_arrow$end';
    if (combined.length <= maxLegNameLength) {
      return combined;
    }

    final budget = maxLegNameLength - _arrow.length;
    final half = budget ~/ 2;
    final String left;
    final String right;
    if (start.length <= half) {
      left = start;
      final rightMax = budget - left.length;
      final cut = rightMax - 1 < 1 ? 1 : rightMax - 1;
      right = '${end.substring(0, cut).trimRight()}…';
    } else if (end.length <= half) {
      right = end;
      final leftMax = budget - right.length;
      final cut = leftMax - 1 < 1 ? 1 : leftMax - 1;
      left = '${start.substring(0, cut).trimRight()}…';
    } else {
      final leftCut = half - 1 < 1 ? 1 : half - 1;
      left = '${start.substring(0, leftCut).trimRight()}…';
      final rightMax = budget - left.length;
      final rightCut = rightMax - 1 < 1 ? 1 : rightMax - 1;
      right = '${end.substring(0, rightCut).trimRight()}…';
    }
    final joined = '$left$_arrow$right';
    return joined.length > maxLegNameLength
        ? joined.substring(0, maxLegNameLength)
        : joined;
  }

  /// Calculates exact integer-paise legs and reconciled session totals.
  ///
  /// Throws [ArgumentError] on invalid stop counts, missing distances,
  /// zero/negative charges, or out-of-range totals.
  static RideDraftCalculation calculate({
    required RideVehicleType vehicleType,
    required List<DraftRideStop> stops,
    required RideDistanceMode distanceMode,
    required int baseFarePaise,
    required int fuelPaise,
    required int tollsPaise,
    required int otherChargesPaise,
    int taxPaise = 0,
    int discountPaise = 0,
    int roundOffPaise = 0,
  }) {
    if (stops.length < minRideStops || stops.length > maxRideStops) {
      throw ArgumentError(
        'Ride must have between $minRideStops and $maxRideStops stops.',
      );
    }
    for (var i = 0; i < stops.length; i++) {
      if (stops[i].label.trim().isEmpty) {
        throw ArgumentError('Stop labels must not be empty.');
      }
      if (i > 0 && distanceMode != RideDistanceMode.equalLegs) {
        final dist = stops[i].distanceFromPrevMeters;
        if (dist == null || dist < 1 || dist > maxLegDistanceMeters) {
          throw ArgumentError(
            'Each leg requires a positive integer distance in meters.',
          );
        }
      }
    }
    if (baseFarePaise < 0 ||
        fuelPaise < 0 ||
        tollsPaise < 0 ||
        otherChargesPaise < 0 ||
        taxPaise < 0 ||
        discountPaise < 0) {
      throw ArgumentError('Ride amounts cannot be negative.');
    }

    final primaryPool = baseFarePaise + fuelPaise;
    final extraPool = tollsPaise + otherChargesPaise;
    final int subtotalPaise;
    final int serviceChargePaise;
    if (primaryPool > 0) {
      subtotalPaise = primaryPool;
      serviceChargePaise = extraPool;
    } else if (extraPool > 0) {
      subtotalPaise = extraPool;
      serviceChargePaise = 0;
    } else {
      throw ArgumentError('Ride must have at least one positive charge.');
    }

    final legCount = stops.length - 1;
    if (subtotalPaise < legCount) {
      throw ArgumentError('Ride subtotal must be at least 1 paisa per leg.');
    }

    final totalPaise =
        subtotalPaise +
        taxPaise +
        serviceChargePaise -
        discountPaise +
        roundOffPaise;
    if (totalPaise < 1 || totalPaise > maxReceiptTotalPaise) {
      throw ArgumentError('Ride total_paise is out of allowed bounds.');
    }

    final keys = <String>[];
    final weights = <String, int>{};
    for (var i = 0; i < legCount; i++) {
      final key = i.toString().padLeft(2, '0');
      keys.add(key);
      weights[key] = distanceMode == RideDistanceMode.equalLegs
          ? 1
          : stops[i + 1].distanceFromPrevMeters!;
    }

    final allocated = Map<String, int>.from(splitExact(subtotalPaise, weights));
    _applyZeroPaisaGuard(allocated, keys);

    final legs = <ComputedRideLeg>[];
    final billItems = <Map<String, Object>>[];
    for (var i = 0; i < legCount; i++) {
      final name = formatLegName(stops[i].label, stops[i + 1].label);
      final price = allocated[keys[i]]!;
      legs.add(
        ComputedRideLeg(
          position: i,
          name: name,
          pricePaise: price,
          weight: weights[keys[i]]!,
          distanceMeters: distanceMode == RideDistanceMode.equalLegs
              ? null
              : stops[i + 1].distanceFromPrevMeters,
        ),
      );
      billItems.add({
        'name': name,
        'price_paise': price,
        'position': i,
        'item_kind': 'leg',
      });
    }

    final serializedStops = <Map<String, Object>>[
      for (var i = 0; i < stops.length; i++)
        <String, Object>{
          'stop_order': i,
          'label': stops[i].label.trim(),
          if (stops[i].latitudeE6 != null) 'latitude_e6': stops[i].latitudeE6!,
          if (stops[i].longitudeE6 != null)
            'longitude_e6': stops[i].longitudeE6!,
          if (i > 0)
            'distance_from_prev_meters':
                distanceMode == RideDistanceMode.equalLegs
                ? 1
                : stops[i].distanceFromPrevMeters!,
          if (i > 0)
            'distance_source': distanceMode == RideDistanceMode.equalLegs
                ? 'equal'
                : (stops[i].distanceSource == RideDistanceSource.osrm ||
                          stops[i].distanceSource == RideDistanceSource.manual
                      ? stops[i].distanceSource!.toApiString()
                      : (distanceMode == RideDistanceMode.autoRoute
                            ? 'osrm'
                            : 'manual')),
        },
    ];

    return RideDraftCalculation(
      legs: legs,
      subtotalPaise: subtotalPaise,
      serviceChargePaise: serviceChargePaise,
      taxPaise: taxPaise,
      discountPaise: discountPaise,
      roundOffPaise: roundOffPaise,
      totalPaise: totalPaise,
      billItems: billItems,
      rideDetailsJson: <String, Object>{
        'vehicle_type': vehicleType.toApiString(),
        'distance_mode': distanceMode.toApiString(),
        'base_fare_paise': baseFarePaise,
        'fuel_paise': fuelPaise,
        'tolls_paise': tollsPaise,
        'other_charges_paise': otherChargesPaise,
        'stops': serializedStops,
      },
    );
  }

  static void _applyZeroPaisaGuard(
    Map<String, int> allocated,
    List<String> keys,
  ) {
    for (final zKey in keys) {
      if (allocated[zKey] != 0) {
        continue;
      }
      String? donorKey;
      var donorVal = 1;
      for (final candidate in keys) {
        final v = allocated[candidate]!;
        if (v > donorVal) {
          donorVal = v;
          donorKey = candidate;
        }
      }
      if (donorKey == null) {
        throw ArgumentError(
          'Insufficient subtotal to allocate at least 1 paisa per leg.',
        );
      }
      allocated[donorKey] = allocated[donorKey]! - 1;
      allocated[zKey] = 1;
    }
  }

  /// Derives per-participant boarding/dropoff segments from stored `item_claims`.
  static Map<String, DraftRiderSegment> deriveRiderSegments({
    required List<BillItemModel> orderedLegItems,
    required List<ClaimModel> claims,
    required List<ParticipantModel> participants,
  }) {
    final totalLegs = orderedLegItems.length;
    final legPosByItemId = <String, int>{
      for (var i = 0; i < orderedLegItems.length; i++) orderedLegItems[i].id: i,
    };

    final result = <String, DraftRiderSegment>{};
    for (final p in participants) {
      final pClaims = claims
          .where(
            (c) =>
                c.participantId == p.id && legPosByItemId.containsKey(c.itemId),
          )
          .toList();
      if (pClaims.isEmpty || totalLegs == 0) {
        result[p.id] = DraftRiderSegment(
          participantId: p.id,
          isFullRide: false,
          boardStopIndex: 0,
          dropStopIndex: totalLegs > 0 ? totalLegs : 1,
          hasAnyClaim: false,
          hasHostAssignedClaim: false,
        );
        continue;
      }
      final positions = pClaims.map((c) => legPosByItemId[c.itemId]!).toSet();
      final minPos = positions.reduce((a, b) => a < b ? a : b);
      final maxPos = positions.reduce((a, b) => a > b ? a : b);
      final isFull = positions.length == totalLegs;
      final hasHostAssigned = pClaims.any(
        (c) => c.source == ClaimSource.hostAssigned,
      );
      result[p.id] = DraftRiderSegment(
        participantId: p.id,
        isFullRide: isFull,
        boardStopIndex: isFull ? 0 : minPos,
        dropStopIndex: isFull ? totalLegs : maxPos + 1,
        hasAnyClaim: true,
        hasHostAssignedClaim: hasHostAssigned,
      );
    }
    return result;
  }

  /// Estimates each participant's live share (`legs + proportional adjustments`).
  static Map<String, int> estimateRiderShares({
    required RideDraftCalculation calc,
    required Map<String, DraftRiderSegment> segments,
    required List<String> participantIds,
  }) {
    final legItemsPaise = <String, int>{for (final p in participantIds) p: 0};
    final legCount = calc.legs.length;

    for (var i = 0; i < legCount; i++) {
      final claimants = <String>[
        for (final pid in participantIds)
          if (segments[pid]?.coveredLegIndices(legCount).contains(i) ?? false)
            pid,
      ];
      if (claimants.isEmpty) {
        continue;
      }
      final weights = <String, int>{for (final pid in claimants) pid: 1};
      final shares = splitExact(calc.legs[i].pricePaise, weights);
      for (final entry in shares.entries) {
        legItemsPaise[entry.key] =
            (legItemsPaise[entry.key] ?? 0) + entry.value;
      }
    }

    final estimates = <String, int>{};
    for (final pid in participantIds) {
      final itemsPaise = legItemsPaise[pid] ?? 0;
      estimates[pid] = itemsPaise == 0
          ? 0
          : estimateSharePaise(
              itemsPaise: itemsPaise,
              subtotalPaise: calc.subtotalPaise,
              totalPaise: calc.totalPaise,
            );
    }
    return estimates;
  }
}
