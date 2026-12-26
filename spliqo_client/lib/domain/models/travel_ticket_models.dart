/// Domain models for Phase 2 Travel (Bus / Metro / Train) splitting.
library;

import 'package:flutter/foundation.dart';
import 'package:spliqo/domain/models/session.dart';

/// How the host entered the Travel ticket screen.
enum TravelEntryMode { cameraScan, galleryImages, pdfImport, manual }

/// Whether the trip is Bus/Metro (unnamed fare buckets) or Train (passenger-wise).
enum TravelTransitType { busMetro, train }

/// Fee allocation strategy for convenience fees, PG charges, and GST.
enum TravelFeeMode {
  /// Flat per-PNR fees split equally (`shared_fee` item); PG/GST proportional.
  smart,

  /// All fees & GST split equally across ticket holders (`shared_fee` item).
  equal,

  /// All fees & GST split proportionally by ticket fare (`service_charge_paise` / `tax_paise`).
  proportional,
}

/// Ticket naming mode detected by OCR or chosen by the host.
enum TravelTicketType { named, unnamed }

/// Route extra arguments for navigating to `/travel/transit`.
@immutable
class TravelTransitRouteArgs {
  const new({
    required this.mode,
    this.transitType = TravelTransitType.busMetro,
    this.initialSession,
    this.initialParsedResult,
    this.eventId,
    this.eventTitle,
  });

  final TravelEntryMode mode;
  final TravelTransitType transitType;
  final SessionModel? initialSession;
  final ParseTravelTicketsResult? initialParsedResult;
  final String? eventId;
  final String? eventTitle;
}

/// Extracted passenger or individual unnamed bus/metro ticket row.
@immutable
class ParsedTravelPassengerModel {
  const new({
    required this.farePaise,
    this.name,
    this.boarding,
    this.destination,
    this.seatOrClass,
    this.bookingStatus = 'confirmed',
    this.ticketRef,
  });

  factory fromJson(Map<String, dynamic> json) {
    return ParsedTravelPassengerModel(
      name: json['name'] as String?,
      farePaise: (json['fare_paise'] as int?) ?? 0,
      boarding: json['boarding'] as String?,
      destination: json['destination'] as String?,
      seatOrClass: json['seat_or_class'] as String?,
      bookingStatus: (json['booking_status'] as String?) ?? 'confirmed',
      ticketRef: json['ticket_ref'] as String?,
    );
  }

  final String? name;
  final int farePaise;
  final String? boarding;
  final String? destination;
  final String? seatOrClass;
  final String bookingStatus;
  final String? ticketRef;
}

/// Extracted ticket group returned by `POST /v1/sessions/parse-travel`.
@immutable
class ParsedTravelTicketModel {
  const new({
    required this.operatorName,
    required this.transitMode,
    required this.ticketType,
    required this.passengers,
    required this.totalPaise,
    this.boarding,
    this.destination,
    this.routeSummary,
    this.pnrOrRef,
    this.journeyDate,
    this.flatFeesPaise = 0,
    this.pgChargesPaise = 0,
    this.gstPaise = 0,
    this.discountPaise = 0,
    this.roundOffPaise = 0,
    this.billMetadata = const <String, String>{},
  });

  factory fromJson(Map<String, dynamic> json) {
    final paxList = (json['passengers'] as List<dynamic>? ?? const <dynamic>[])
        .map(
          (p) => ParsedTravelPassengerModel.fromJson(p as Map<String, dynamic>),
        )
        .toList();
    final rawMeta = json['bill_metadata'];
    final meta = <String, String>{};
    if (rawMeta is Map<Object?, Object?>) {
      for (final entry in rawMeta.entries) {
        final k = entry.key;
        final v = entry.value;
        if (k is String && v is String) {
          meta[k] = v;
        }
      }
    }
    return ParsedTravelTicketModel(
      operatorName: (json['operator_name'] as String?) ?? 'Transit Ticket',
      transitMode: (json['transit_mode'] as String?) ?? 'train',
      boarding: json['boarding'] as String?,
      destination: json['destination'] as String?,
      routeSummary: json['route_summary'] as String?,
      ticketType: (json['ticket_type'] as String?) == 'named'
          ? TravelTicketType.named
          : TravelTicketType.unnamed,
      pnrOrRef: json['pnr_or_ref'] as String?,
      journeyDate: json['journey_date'] as String?,
      passengers: paxList,
      flatFeesPaise: (json['flat_fees_paise'] as int?) ?? 0,
      pgChargesPaise: (json['pg_charges_paise'] as int?) ?? 0,
      gstPaise: (json['gst_paise'] as int?) ?? 0,
      discountPaise: (json['discount_paise'] as int?) ?? 0,
      roundOffPaise: (json['round_off_paise'] as int?) ?? 0,
      totalPaise: (json['total_paise'] as int?) ?? 0,
      billMetadata: meta,
    );
  }

  final String operatorName;
  final String transitMode;
  final String? boarding;
  final String? destination;
  final String? routeSummary;
  final TravelTicketType ticketType;
  final String? pnrOrRef;
  final String? journeyDate;
  final List<ParsedTravelPassengerModel> passengers;
  final int flatFeesPaise;
  final int pgChargesPaise;
  final int gstPaise;
  final int discountPaise;
  final int roundOffPaise;
  final int totalPaise;
  final Map<String, String> billMetadata;
}

/// Non-blocking duplicate warning returned by the backend travel OCR endpoint.
@immutable
class TravelDuplicateWarningModel {
  const new({
    required this.code,
    required this.message,
    required this.ticketIndex,
    this.matchedRef,
  });

  factory fromJson(Map<String, dynamic> json) {
    return TravelDuplicateWarningModel(
      code: (json['code'] as String?) ?? 'duplicate_ticket_ref',
      message:
          (json['message'] as String?) ?? 'This ticket looks like a duplicate.',
      ticketIndex: (json['ticket_index'] as int?) ?? 0,
      matchedRef: json['matched_ref'] as String?,
    );
  }

  final String code;
  final String message;
  final int ticketIndex;
  final String? matchedRef;
}

/// Image SHA-256 / dHash fingerprint returned per uploaded document.
@immutable
class TicketFingerprintModel {
  const new({this.imageSha256, this.imageDhash});

  factory fromJson(Map<String, dynamic> json) {
    return TicketFingerprintModel(
      imageSha256: json['image_sha256'] as String?,
      imageDhash: json['image_dhash'] as String?,
    );
  }

  final String? imageSha256;
  final String? imageDhash;

  Map<String, dynamic> toJson({String? ticketRef, String? passengerName}) => {
    if (imageSha256 != null) 'image_sha256': imageSha256,
    if (imageDhash != null) 'image_dhash': imageDhash,
    if (ticketRef != null && ticketRef.isNotEmpty) 'ticket_ref': ticketRef,
    if (passengerName != null && passengerName.isNotEmpty)
      'passenger_name': passengerName,
  };
}

/// Full response returned by `POST /v1/sessions/parse-travel`.
@immutable
class ParseTravelTicketsResult {
  const new({
    required this.tickets,
    this.imageFingerprints = const <TicketFingerprintModel>[],
    this.duplicateWarnings = const <TravelDuplicateWarningModel>[],
    this.flags = const <String>[],
    this.needsReview = true,
    this.modelId,
  });

  factory fromJson(Map<String, dynamic> json) {
    return ParseTravelTicketsResult(
      tickets: (json['tickets'] as List<dynamic>? ?? const <dynamic>[])
          .map(
            (t) => ParsedTravelTicketModel.fromJson(t as Map<String, dynamic>),
          )
          .toList(),
      imageFingerprints:
          (json['image_fingerprints'] as List<dynamic>? ?? const <dynamic>[])
              .map(
                (f) =>
                    TicketFingerprintModel.fromJson(f as Map<String, dynamic>),
              )
              .toList(),
      duplicateWarnings:
          (json['duplicate_warnings'] as List<dynamic>? ?? const <dynamic>[])
              .map(
                (w) => TravelDuplicateWarningModel.fromJson(
                  w as Map<String, dynamic>,
                ),
              )
              .toList(),
      flags: (json['flags'] as List<dynamic>? ?? const <dynamic>[])
          .whereType<String>()
          .toList(),
      needsReview: (json['needs_review'] as bool?) ?? true,
      modelId: json['model_id'] as String?,
    );
  }

  final List<ParsedTravelTicketModel> tickets;
  final List<TicketFingerprintModel> imageFingerprints;
  final List<TravelDuplicateWarningModel> duplicateWarnings;
  final List<String> flags;
  final bool needsReview;
  final String? modelId;
}

final RegExp _genericPlaceholderNamePattern = RegExp(
  r'^(person|passenger|pax|adult|child|traveller|traveler|ticket|unnamed|unknown)(\s*#?\s*\d*)?$',
  caseSensitive: false,
);

/// Returns true when [raw] is null, blank, or a synthetic placeholder like `"Person 1"`.
bool isGenericTicketPlaceholderName(String? raw) {
  if (raw == null) {
    return true;
  }
  final cleaned = raw.trim();
  if (cleaned.isEmpty) {
    return true;
  }
  return _genericPlaceholderNamePattern.hasMatch(cleaned);
}

/// Editable local ticket row representing one individual ticket / passenger slot.
///
/// Every non-zero row maps 1:1 to a `bill_items` row (`item_kind = 'ticket'`).
@immutable
class DraftTravelTicket {
  const new({
    required this.localId,
    required this.farePaise,
    required this.isNamed,
    this.serverItemId,
    this.passengerName,
    this.boarding,
    this.destination,
    this.seatOrClass,
    this.bookingStatus = 'confirmed',
    this.ticketRef,
    this.assignedParticipantId,
    this.autoMatched = false,
  });

  final String localId;
  final String? serverItemId;
  final String? passengerName;
  final int farePaise;
  final bool isNamed;
  final String? boarding;
  final String? destination;
  final String? seatOrClass;
  final String bookingStatus;
  final String? ticketRef;
  final String? assignedParticipantId;
  final bool autoMatched;

  bool get isWaitlistedOrCancelled =>
      bookingStatus == 'waitlisted' || bookingStatus == 'cancelled';

  String? get routeLabel {
    final from = boarding?.trim() ?? '';
    final to = destination?.trim() ?? '';
    if (from.isNotEmpty && to.isNotEmpty) {
      return '$from → $to';
    }
    if (from.isNotEmpty) {
      return from;
    }
    if (to.isNotEmpty) {
      return to;
    }
    return null;
  }

  String get displayLabel => displayLabelAt(null);

  /// User-facing label preferring a real passenger name, then ticket ref,
  /// then `"Ticket N"` (never `"Person N"` or `"Passenger N"`).
  String displayLabelAt(int? oneBasedIndex) {
    final trimmed = passengerName?.trim();
    if (isNamed && !isGenericTicketPlaceholderName(trimmed)) {
      return trimmed!;
    }
    if (ticketRef != null && ticketRef!.trim().isNotEmpty) {
      return 'Ticket #${ticketRef!.trim()}';
    }
    return oneBasedIndex != null ? 'Ticket $oneBasedIndex' : 'Ticket';
  }

  DraftTravelTicket copyWith({
    String? serverItemId,
    String? passengerName,
    int? farePaise,
    bool? isNamed,
    Object? boarding = _unset,
    Object? destination = _unset,
    String? seatOrClass,
    String? bookingStatus,
    String? ticketRef,
    Object? assignedParticipantId = _unset,
    bool? autoMatched,
  }) {
    return DraftTravelTicket(
      localId: localId,
      serverItemId: serverItemId ?? this.serverItemId,
      passengerName: passengerName ?? this.passengerName,
      farePaise: farePaise ?? this.farePaise,
      isNamed: isNamed ?? this.isNamed,
      boarding: identical(boarding, _unset)
          ? this.boarding
          : boarding as String?,
      destination: identical(destination, _unset)
          ? this.destination
          : destination as String?,
      seatOrClass: seatOrClass ?? this.seatOrClass,
      bookingStatus: bookingStatus ?? this.bookingStatus,
      ticketRef: ticketRef ?? this.ticketRef,
      assignedParticipantId: identical(assignedParticipantId, _unset)
          ? this.assignedParticipantId
          : assignedParticipantId as String?,
      autoMatched: autoMatched ?? this.autoMatched,
    );
  }
}

const Object _unset = Object();

/// Visual grouping of unnamed tickets sharing an identical unit fare and route.
@immutable
class FareBucketGroup {
  const new({
    required this.farePaise,
    required this.tickets,
    this.boarding,
    this.destination,
  });

  final int farePaise;
  final List<DraftTravelTicket> tickets;
  final String? boarding;
  final String? destination;

  String? get routeLabel {
    final from = boarding?.trim() ?? '';
    final to = destination?.trim() ?? '';
    if (from.isNotEmpty && to.isNotEmpty) {
      return '$from → $to';
    }
    if (from.isNotEmpty) {
      return from;
    }
    if (to.isNotEmpty) {
      return to;
    }
    return null;
  }

  /// Stable grouping key combining fare and normalized boarding/destination stops.
  String get bucketKey =>
      '$farePaise|${(boarding ?? '').trim().toLowerCase()}|${(destination ?? '').trim().toLowerCase()}';

  int get totalCount => tickets.length;

  int get assignedCount =>
      tickets.where((t) => t.assignedParticipantId != null).length;

  bool get isComplete => totalCount > 0 && assignedCount == totalCount;

  /// Maps each assigned participantId to how many tickets they cover in this bucket.
  Map<String, int> get countsByParticipant {
    final counts = <String, int>{};
    for (final t in tickets) {
      final pid = t.assignedParticipantId;
      if (pid != null) {
        counts[pid] = (counts[pid] ?? 0) + 1;
      }
    }
    return counts;
  }

  /// First unassigned ticket slot in this bucket (used for slot invite links).
  DraftTravelTicket? get firstOpenSlot {
    for (final t in tickets) {
      if (t.assignedParticipantId == null) {
        return t;
      }
    }
    return null;
  }
}
