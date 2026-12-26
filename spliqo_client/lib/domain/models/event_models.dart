/// Domain models for Phase 4 Multi-Expense Events & Debt Simplification.
library;

import 'package:material_ui/material_ui.dart';
import 'package:spliqo/domain/models/session.dart';

enum EventStatus {
  open,
  settling,
  settled,
  cancelled;

  static EventStatus fromString(String value) {
    return EventStatus.values.firstWhere(
      (e) => e.name == value.toLowerCase(),
      orElse: () => EventStatus.open,
    );
  }
}

/// Resolves semantic icon for an event container `icon_key`.
IconData eventIconForKey(String iconKey) {
  switch (iconKey) {
    case 'trip':
      return Icons.landscape_rounded;
    case 'birthday':
      return Icons.cake_rounded;
    case 'fest':
      return Icons.festival_rounded;
    case 'outing':
      return Icons.explore_rounded;
    case 'party':
      return Icons.celebration_rounded;
    case 'office':
      return Icons.groups_rounded;
    case 'event':
    default:
      return Icons.event_available_rounded;
  }
}

const List<({String key, String label})> kEventIconOptions = [
  (key: 'trip', label: 'Trip'),
  (key: 'birthday', label: 'Birthday'),
  (key: 'fest', label: 'Fest'),
  (key: 'outing', label: 'Outing'),
  (key: 'party', label: 'Party'),
  (key: 'office', label: 'Team'),
  (key: 'event', label: 'Other'),
];

class EventMemberModel {
  const new({
    required this.id,
    required this.eventId,
    required this.role,
    required this.displayName,
    required this.isActive,
    required this.isPlaceholder,
    required this.joinedAt,
    this.userId,
  });

  factory fromJson(Map<String, dynamic> json) {
    return EventMemberModel(
      id: json['id'] as String,
      eventId: json['event_id'] as String,
      userId: json['user_id'] as String?,
      role: ParticipantRole.fromString(
        json['role'] as String? ?? 'participant',
      ),
      displayName: json['display_name'] as String? ?? 'Member',
      isActive: json['is_active'] as bool? ?? true,
      isPlaceholder:
          json['is_placeholder'] as bool? ?? (json['user_id'] == null),
      joinedAt: json['joined_at'] as String? ?? '',
    );
  }

  final String id;
  final String eventId;
  final String? userId;
  final ParticipantRole role;
  final String displayName;
  final bool isActive;
  final bool isPlaceholder;
  final String joinedAt;

  bool get isHost => role == ParticipantRole.host;
}

class EventNetBalanceModel {
  const new({
    required this.memberId,
    required this.displayName,
    required this.paidPaise,
    required this.consumedPaise,
    required this.netPaise,
    this.userId,
  });

  factory fromJson(Map<String, dynamic> json) {
    return EventNetBalanceModel(
      memberId: json['member_id'] as String,
      userId: json['user_id'] as String?,
      displayName: json['display_name'] as String? ?? 'Member',
      paidPaise: json['paid_paise'] as int? ?? 0,
      consumedPaise: json['consumed_paise'] as int? ?? 0,
      netPaise: json['net_paise'] as int? ?? 0,
    );
  }

  final String memberId;
  final String? userId;
  final String displayName;
  final int paidPaise;
  final int consumedPaise;
  final int netPaise;
}

class EventPreviewTransferModel {
  const new({
    required this.fromMemberId,
    required this.toMemberId,
    required this.fromName,
    required this.toName,
    required this.amountPaise,
  });

  factory fromJson(Map<String, dynamic> json) {
    return EventPreviewTransferModel(
      fromMemberId: json['from_member_id'] as String,
      toMemberId: json['to_member_id'] as String,
      fromName: json['from_name'] as String,
      toName: json['to_name'] as String,
      amountPaise: json['amount_paise'] as int,
    );
  }

  final String fromMemberId;
  final String toMemberId;
  final String fromName;
  final String toName;
  final int amountPaise;
}

class EventSessionSummaryModel {
  const new({
    required this.sessionId,
    required this.title,
    required this.category,
    required this.status,
    required this.hostId,
    required this.hostDisplayName,
    required this.totalPaise,
    required this.participantCount,
    this.billMetadata = const <String, String>{},
    this.createdAt,
    this.updatedAt,
  });

  factory fromJson(Map<String, dynamic> json) {
    final rawMeta = json['bill_metadata'];
    final meta = <String, String>{};
    if (rawMeta is Map<Object?, Object?>) {
      for (final e in rawMeta.entries) {
        if (e.key is String && e.value is String) {
          meta[e.key! as String] = e.value! as String;
        }
      }
    }
    return EventSessionSummaryModel(
      sessionId: json['session_id'] as String,
      title: json['title'] as String,
      category: SessionCategory.fromString(
        json['category'] as String? ?? 'food',
      ),
      status: SessionStatus.fromString(json['status'] as String? ?? 'draft'),
      hostId: json['host_id'] as String,
      hostDisplayName: json['host_display_name'] as String? ?? 'Host',
      totalPaise: json['total_paise'] as int? ?? 0,
      participantCount: json['participant_count'] as int? ?? 0,
      billMetadata: meta,
      createdAt: json['created_at'] is String
          ? DateTime.tryParse(json['created_at'] as String)
          : null,
      updatedAt: json['updated_at'] is String
          ? DateTime.tryParse(json['updated_at'] as String)
          : null,
    );
  }

  final String sessionId;
  final String title;
  final SessionCategory category;
  final SessionStatus status;
  final String hostId;
  final String hostDisplayName;
  final int totalPaise;
  final int participantCount;
  final Map<String, String> billMetadata;
  final DateTime? createdAt;
  final DateTime? updatedAt;
}

class EventSettlementModel {
  const new({
    required this.id,
    required this.eventId,
    required this.fromMemberId,
    required this.toMemberId,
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
    return EventSettlementModel(
      id: json['id'] as String,
      eventId: json['event_id'] as String,
      fromMemberId: json['from_member_id'] as String,
      toMemberId: json['to_member_id'] as String,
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
  final String eventId;
  final String fromMemberId;
  final String toMemberId;
  final String? fromUserId;
  final String? toUserId;
  final String fromName;
  final String toName;
  final int amountPaise;
  final PayStatus payStatus;
  final DateTime? markedPendingAt;
  final DateTime? confirmedAt;
}

class EventSummaryModel {
  const new({
    required this.id,
    required this.title,
    required this.iconKey,
    required this.createdBy,
    required this.status,
    required this.simplifyDebts,
    required this.isOrganizer,
    required this.memberCount,
    required this.sessionCount,
    required this.unresolvedSessionCount,
    required this.totalSpendPaise,
    required this.myNetPaise,
    required this.pendingTransferCount,
    this.settledAt,
    this.createdAt,
    this.updatedAt,
  });

  factory fromJson(Map<String, dynamic> json) {
    return EventSummaryModel(
      id: json['id'] as String,
      title: json['title'] as String,
      iconKey: json['icon_key'] as String? ?? 'event',
      createdBy: json['created_by'] as String,
      status: EventStatus.fromString(json['status'] as String? ?? 'open'),
      simplifyDebts: json['simplify_debts'] as bool? ?? true,
      isOrganizer: json['is_organizer'] as bool? ?? false,
      memberCount: json['member_count'] as int? ?? 1,
      sessionCount: json['session_count'] as int? ?? 0,
      unresolvedSessionCount: json['unresolved_session_count'] as int? ?? 0,
      totalSpendPaise: json['total_spend_paise'] as int? ?? 0,
      myNetPaise: json['my_net_paise'] as int? ?? 0,
      pendingTransferCount: json['pending_transfer_count'] as int? ?? 0,
      settledAt: json['settled_at'] is String
          ? DateTime.tryParse(json['settled_at'] as String)
          : null,
      createdAt: json['created_at'] is String
          ? DateTime.tryParse(json['created_at'] as String)
          : null,
      updatedAt: json['updated_at'] is String
          ? DateTime.tryParse(json['updated_at'] as String)
          : null,
    );
  }

  final String id;
  final String title;
  final String iconKey;
  final String createdBy;
  final EventStatus status;
  final bool simplifyDebts;
  final bool isOrganizer;
  final int memberCount;
  final int sessionCount;
  final int unresolvedSessionCount;
  final int totalSpendPaise;
  final int myNetPaise;
  final int pendingTransferCount;
  final DateTime? settledAt;
  final DateTime? createdAt;
  final DateTime? updatedAt;
}

class EventsHubModel {
  const new({
    this.openEvents = const <EventSummaryModel>[],
    this.settlingEvents = const <EventSummaryModel>[],
    this.settledEvents = const <EventSummaryModel>[],
  });

  factory fromJson(Map<String, dynamic> json) {
    List<EventSummaryModel> parseList(String key) {
      final raw = json[key] as List<dynamic>? ?? const <dynamic>[];
      return raw
          .map((e) => EventSummaryModel.fromJson(e as Map<String, dynamic>))
          .toList();
    }

    return EventsHubModel(
      openEvents: parseList('open_events'),
      settlingEvents: parseList('settling_events'),
      settledEvents: parseList('settled_events'),
    );
  }

  final List<EventSummaryModel> openEvents;
  final List<EventSummaryModel> settlingEvents;
  final List<EventSummaryModel> settledEvents;

  bool get isEmpty =>
      openEvents.isEmpty && settlingEvents.isEmpty && settledEvents.isEmpty;
}

class EventDetailModel {
  const new({
    required this.id,
    required this.title,
    required this.iconKey,
    required this.createdBy,
    required this.status,
    required this.simplifyDebts,
    required this.isOrganizer,
    required this.totalSpendPaise,
    required this.unresolvedSessionCount,
    required this.finalizedSessionCount,
    required this.totalSettlementCount,
    required this.paidSettlementCount,
    required this.pendingSettlementCount,
    this.members = const <EventMemberModel>[],
    this.sessions = const <EventSessionSummaryModel>[],
    this.netBalances = const <EventNetBalanceModel>[],
    this.previewTransfers = const <EventPreviewTransferModel>[],
    this.settlements = const <EventSettlementModel>[],
    this.settledAt,
    this.createdAt,
    this.updatedAt,
  });

  factory fromJson(Map<String, dynamic> json) {
    return EventDetailModel(
      id: json['id'] as String,
      title: json['title'] as String,
      iconKey: json['icon_key'] as String? ?? 'event',
      createdBy: json['created_by'] as String,
      status: EventStatus.fromString(json['status'] as String? ?? 'open'),
      simplifyDebts: json['simplify_debts'] as bool? ?? true,
      isOrganizer: json['is_organizer'] as bool? ?? false,
      totalSpendPaise: json['total_spend_paise'] as int? ?? 0,
      unresolvedSessionCount: json['unresolved_session_count'] as int? ?? 0,
      finalizedSessionCount: json['finalized_session_count'] as int? ?? 0,
      totalSettlementCount: json['total_settlement_count'] as int? ?? 0,
      paidSettlementCount: json['paid_settlement_count'] as int? ?? 0,
      pendingSettlementCount: json['pending_settlement_count'] as int? ?? 0,
      members: (json['members'] as List<dynamic>? ?? const <dynamic>[])
          .map((e) => EventMemberModel.fromJson(e as Map<String, dynamic>))
          .toList(),
      sessions: (json['sessions'] as List<dynamic>? ?? const <dynamic>[])
          .map(
            (e) => EventSessionSummaryModel.fromJson(e as Map<String, dynamic>),
          )
          .toList(),
      netBalances: (json['net_balances'] as List<dynamic>? ?? const <dynamic>[])
          .map((e) => EventNetBalanceModel.fromJson(e as Map<String, dynamic>))
          .toList(),
      previewTransfers:
          (json['preview_transfers'] as List<dynamic>? ?? const <dynamic>[])
              .map(
                (e) => EventPreviewTransferModel.fromJson(
                  e as Map<String, dynamic>,
                ),
              )
              .toList(),
      settlements: (json['settlements'] as List<dynamic>? ?? const <dynamic>[])
          .map((e) => EventSettlementModel.fromJson(e as Map<String, dynamic>))
          .toList(),
      settledAt: json['settled_at'] is String
          ? DateTime.tryParse(json['settled_at'] as String)
          : null,
      createdAt: json['created_at'] is String
          ? DateTime.tryParse(json['created_at'] as String)
          : null,
      updatedAt: json['updated_at'] is String
          ? DateTime.tryParse(json['updated_at'] as String)
          : null,
    );
  }

  final String id;
  final String title;
  final String iconKey;
  final String createdBy;
  final EventStatus status;
  final bool simplifyDebts;
  final bool isOrganizer;
  final int totalSpendPaise;
  final int unresolvedSessionCount;
  final int finalizedSessionCount;
  final int totalSettlementCount;
  final int paidSettlementCount;
  final int pendingSettlementCount;
  final List<EventMemberModel> members;
  final List<EventSessionSummaryModel> sessions;
  final List<EventNetBalanceModel> netBalances;
  final List<EventPreviewTransferModel> previewTransfers;
  final List<EventSettlementModel> settlements;
  final DateTime? settledAt;
  final DateTime? createdAt;
  final DateTime? updatedAt;
}

class EventInviteModel {
  const new({
    required this.eventId,
    required this.token,
    required this.expiresAt,
  });

  factory fromJson(Map<String, dynamic> json) {
    return EventInviteModel(
      eventId: json['event_id'] as String,
      token: json['token'] as String,
      expiresAt: json['expires_at'] as String,
    );
  }

  final String eventId;
  final String token;
  final String expiresAt;
}

class EventInvitePreviewModel {
  const new({
    required this.eventId,
    required this.title,
    required this.iconKey,
    required this.organizerName,
    required this.memberCount,
    required this.status,
    required this.alreadyMember,
  });

  factory fromJson(Map<String, dynamic> json) {
    return EventInvitePreviewModel(
      eventId: json['event_id'] as String,
      title: json['title'] as String,
      iconKey: json['icon_key'] as String? ?? 'event',
      organizerName: json['organizer_name'] as String? ?? 'Organizer',
      memberCount: json['member_count'] as int? ?? 1,
      status: EventStatus.fromString(json['status'] as String? ?? 'open'),
      alreadyMember: json['already_member'] as bool? ?? false,
    );
  }

  final String eventId;
  final String title;
  final String iconKey;
  final String organizerName;
  final int memberCount;
  final EventStatus status;
  final bool alreadyMember;
}

class EventPaymentIntentModel {
  const new({
    required this.settlementId,
    required this.eventId,
    required this.payeeName,
    required this.payoutMethodType,
    required this.payoutMethodValue,
    required this.amountPaise,
    required this.formattedAmount,
    required this.referenceCode,
  });

  factory fromJson(Map<String, dynamic> json) {
    return EventPaymentIntentModel(
      settlementId: (json['settlement_id'] ?? json['transfer_id']) as String,
      eventId: (json['event_id'] ?? json['session_id']) as String,
      payeeName: json['payee_name'] as String,
      payoutMethodType: json['payout_method_type'] as String,
      payoutMethodValue: json['payout_method_value'] as String,
      amountPaise: json['amount_paise'] as int,
      formattedAmount: json['formatted_amount'] as String,
      referenceCode: json['reference_code'] as String,
    );
  }

  final String settlementId;
  final String eventId;
  final String payeeName;
  final String payoutMethodType;
  final String payoutMethodValue;
  final int amountPaise;
  final String formattedAmount;
  final String referenceCode;
}
