/// Domain models for Phase 4 Event & Movie Tickets and Casual Purchases.
library;

import 'package:material_ui/material_ui.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/travel_ticket_models.dart';

enum EventTicketEntryMode { scan, gallery, pdf, manual }

enum EventTicketFeeMode { perTicketHolder, proportional }

/// Icon helper for `other_ticket` kinds (movie, concert, fest, sports, comedy).
IconData eventKindIcon(String? kind) {
  switch (kind?.toLowerCase()) {
    case 'movie':
      return Icons.movie_rounded;
    case 'concert':
      return Icons.music_note_rounded;
    case 'fest':
      return Icons.festival_rounded;
    case 'sports':
      return Icons.sports_cricket_rounded;
    case 'comedy':
      return Icons.theater_comedy_rounded;
    default:
      return Icons.confirmation_number_rounded;
  }
}

/// Icon helper for `other_purchase` presets.
IconData casualPurchaseIcon(String? key) {
  switch (key?.toLowerCase()) {
    case 'groceries':
      return Icons.local_grocery_store_rounded;
    case 'gift':
      return Icons.card_giftcard_rounded;
    case 'blinkit':
      return Icons.bolt_rounded;
    case 'iou':
      return Icons.handshake_rounded;
    case 'fuel':
      return Icons.local_gas_station_rounded;
    case 'shopping':
    default:
      return Icons.shopping_bag_rounded;
  }
}

class ParsedEventTicketLine {
  const new({
    required this.tierName,
    required this.pricePaise,
    this.seatLabel,
    this.quantity = 1,
  });

  factory fromJson(Map<String, dynamic> json) {
    return ParsedEventTicketLine(
      tierName: json['tier_name'] as String? ?? 'Ticket',
      seatLabel: json['seat_label'] as String?,
      pricePaise: json['price_paise'] as int? ?? 0,
      quantity: json['quantity'] as int? ?? 1,
    );
  }

  final String tierName;
  final String? seatLabel;
  final int pricePaise;
  final int quantity;
}

class ParsedEventAddonLine {
  const new({required this.name, required this.pricePaise, this.quantity = 1});

  factory fromJson(Map<String, dynamic> json) {
    return ParsedEventAddonLine(
      name: json['name'] as String? ?? 'Add-on',
      pricePaise: json['price_paise'] as int? ?? 0,
      quantity: json['quantity'] as int? ?? 1,
    );
  }

  final String name;
  final int pricePaise;
  final int quantity;
}

class ParseEventTicketResult {
  const new({
    required this.eventTitle,
    required this.eventKind,
    this.venue,
    this.platform,
    this.eventDate,
    this.showTime,
    this.bookingRef,
    this.tickets = const <ParsedEventTicketLine>[],
    this.addons = const <ParsedEventAddonLine>[],
    this.convenienceFeesPaise = 0,
    this.taxPaise = 0,
    this.discountPaise = 0,
    this.totalPaise = 0,
    this.imageFingerprints = const <TicketFingerprintModel>[],
    this.duplicateWarnings = const <TravelDuplicateWarningModel>[],
    this.needsReview = true,
    this.modelId,
  });

  factory fromJson(Map<String, dynamic> json) {
    return ParseEventTicketResult(
      eventTitle: json['event_title'] as String? ?? 'Event Booking',
      venue: json['venue'] as String?,
      platform: json['platform'] as String?,
      eventKind: json['event_kind'] as String? ?? 'movie',
      eventDate: json['event_date'] as String?,
      showTime: json['show_time'] as String?,
      bookingRef: json['booking_ref'] as String?,
      tickets: (json['tickets'] as List<dynamic>? ?? const <dynamic>[])
          .map((e) => ParsedEventTicketLine.fromJson(e as Map<String, dynamic>))
          .toList(),
      addons: (json['addons'] as List<dynamic>? ?? const <dynamic>[])
          .map((e) => ParsedEventAddonLine.fromJson(e as Map<String, dynamic>))
          .toList(),
      convenienceFeesPaise: json['convenience_fees_paise'] as int? ?? 0,
      taxPaise: json['tax_paise'] as int? ?? 0,
      discountPaise: json['discount_paise'] as int? ?? 0,
      totalPaise: json['total_paise'] as int? ?? 0,
      imageFingerprints:
          (json['image_fingerprints'] as List<dynamic>? ?? const <dynamic>[])
              .map(
                (e) =>
                    TicketFingerprintModel.fromJson(e as Map<String, dynamic>),
              )
              .toList(),
      duplicateWarnings:
          (json['duplicate_warnings'] as List<dynamic>? ?? const <dynamic>[])
              .map(
                (e) => TravelDuplicateWarningModel.fromJson(
                  e as Map<String, dynamic>,
                ),
              )
              .toList(),
      needsReview: json['needs_review'] as bool? ?? true,
      modelId: json['model_id'] as String?,
    );
  }

  final String eventTitle;
  final String? venue;
  final String? platform;
  final String eventKind;
  final String? eventDate;
  final String? showTime;
  final String? bookingRef;
  final List<ParsedEventTicketLine> tickets;
  final List<ParsedEventAddonLine> addons;
  final int convenienceFeesPaise;
  final int taxPaise;
  final int discountPaise;
  final int totalPaise;
  final List<TicketFingerprintModel> imageFingerprints;
  final List<TravelDuplicateWarningModel> duplicateWarnings;
  final bool needsReview;
  final String? modelId;
}

class EventTicketRouteArgs {
  const new({
    this.mode = EventTicketEntryMode.manual,
    this.initialSession,
    this.initialParsedResult,
    this.eventId,
    this.eventTitle,
  });

  final EventTicketEntryMode mode;
  final SessionModel? initialSession;
  final ParseEventTicketResult? initialParsedResult;
  final String? eventId;
  final String? eventTitle;
}

class CasualPurchaseRouteArgs {
  const new({
    this.initialSession,
    this.initialPresetKey,
    this.eventId,
    this.eventTitle,
    this.startInItemized = false,
  });

  final SessionModel? initialSession;
  final String? initialPresetKey;
  final String? eventId;
  final String? eventTitle;
  final bool startInItemized;
}

class SessionPayerModel {
  const new({
    required this.id,
    required this.sessionId,
    required this.participantId,
    required this.paidPaise,
  });

  factory fromJson(Map<String, dynamic> json) {
    return SessionPayerModel(
      id: json['id'] as String,
      sessionId: json['session_id'] as String,
      participantId: json['participant_id'] as String,
      paidPaise: json['paid_paise'] as int? ?? 0,
    );
  }

  final String id;
  final String sessionId;
  final String participantId;
  final int paidPaise;
}

class SessionTransferModel {
  const new({
    required this.id,
    required this.sessionId,
    required this.fromParticipantId,
    required this.toParticipantId,
    required this.fromName,
    required this.toName,
    required this.amountPaise,
    required this.payStatus,
    this.fromUserId,
    this.toUserId,
    this.markedPendingAt,
    this.confirmedAt,
  });

  factory fromJson(Map<String, dynamic> json) {
    return SessionTransferModel(
      id: json['id'] as String,
      sessionId: json['session_id'] as String,
      fromParticipantId: json['from_participant_id'] as String,
      toParticipantId: json['to_participant_id'] as String,
      fromUserId: json['from_user_id'] as String?,
      toUserId: json['to_user_id'] as String?,
      fromName: json['from_name'] as String,
      toName: json['to_name'] as String,
      amountPaise: json['amount_paise'] as int,
      payStatus: PayStatus.fromString(
        json['pay_status'] as String? ?? 'unpaid',
      ),
      markedPendingAt: json['marked_pending_at'] is String
          ? DateTime.tryParse(json['marked_pending_at'] as String)
          : null,
      confirmedAt: json['confirmed_at'] is String
          ? DateTime.tryParse(json['confirmed_at'] as String)
          : null,
    );
  }

  final String id;
  final String sessionId;
  final String fromParticipantId;
  final String toParticipantId;
  final String? fromUserId;
  final String? toUserId;
  final String fromName;
  final String toName;
  final int amountPaise;
  final PayStatus payStatus;
  final DateTime? markedPendingAt;
  final DateTime? confirmedAt;
}
