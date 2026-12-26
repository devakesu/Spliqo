/// Enums and domain models for Spliqo sessions, participants, claims, and settlements.
library;

import 'package:spliqo/domain/models/travel_ride_models.dart';

enum SessionCategory {
  food,
  travelTransit,
  travelRide,
  subscription,
  otherPurchase,
  otherTicket;

  static SessionCategory fromString(String value) {
    switch (value.toLowerCase()) {
      case 'travel_transit':
        return SessionCategory.travelTransit;
      case 'travel_ride':
        return SessionCategory.travelRide;
      case 'subscription':
        return SessionCategory.subscription;
      case 'other_purchase':
        return SessionCategory.otherPurchase;
      case 'other_ticket':
        return SessionCategory.otherTicket;
      default:
        return SessionCategory.food;
    }
  }

  String toApiString() {
    switch (this) {
      case SessionCategory.travelTransit:
        return 'travel_transit';
      case SessionCategory.travelRide:
        return 'travel_ride';
      case SessionCategory.subscription:
        return 'subscription';
      case SessionCategory.otherPurchase:
        return 'other_purchase';
      case SessionCategory.otherTicket:
        return 'other_ticket';
      case SessionCategory.food:
        return 'food';
    }
  }

  bool get isTransit => this == SessionCategory.travelTransit;
  bool get isRide => this == SessionCategory.travelRide;
  bool get isSubscription => this == SessionCategory.subscription;
  bool get isOtherPurchase => this == SessionCategory.otherPurchase;
  bool get isOtherTicket => this == SessionCategory.otherTicket;
  bool get isOther =>
      this == SessionCategory.otherPurchase ||
      this == SessionCategory.otherTicket;
  bool get isTravel =>
      this == SessionCategory.travelTransit ||
      this == SessionCategory.travelRide;
}

enum BillItemKind {
  standard,
  ticket,
  sharedFee,
  leg,
  subscriptionCycle,
  casualShare,
  eventTicket,
  addon;

  static BillItemKind fromString(String value) {
    switch (value.toLowerCase()) {
      case 'ticket':
        return BillItemKind.ticket;
      case 'shared_fee':
        return BillItemKind.sharedFee;
      case 'leg':
        return BillItemKind.leg;
      case 'subscription_cycle':
        return BillItemKind.subscriptionCycle;
      case 'casual_share':
        return BillItemKind.casualShare;
      case 'event_ticket':
        return BillItemKind.eventTicket;
      case 'addon':
        return BillItemKind.addon;
      default:
        return BillItemKind.standard;
    }
  }

  String toApiString() {
    switch (this) {
      case BillItemKind.ticket:
        return 'ticket';
      case BillItemKind.sharedFee:
        return 'shared_fee';
      case BillItemKind.leg:
        return 'leg';
      case BillItemKind.subscriptionCycle:
        return 'subscription_cycle';
      case BillItemKind.casualShare:
        return 'casual_share';
      case BillItemKind.eventTicket:
        return 'event_ticket';
      case BillItemKind.addon:
        return 'addon';
      case BillItemKind.standard:
        return 'standard';
    }
  }
}

enum SessionStatus {
  draft,
  active,
  reviewing,
  finalized,
  cancelled;

  static SessionStatus fromString(String value) {
    return SessionStatus.values.firstWhere(
      (e) => e.name == value.toLowerCase(),
      orElse: () => SessionStatus.draft,
    );
  }
}

enum ParticipantRole {
  host,
  participant;

  static ParticipantRole fromString(String value) {
    return ParticipantRole.values.firstWhere(
      (e) => e.name == value.toLowerCase(),
      orElse: () => ParticipantRole.participant,
    );
  }
}

enum ClaimSource {
  self,
  hostAssigned;

  static ClaimSource fromString(String value) {
    return value.toLowerCase() == 'host_assigned'
        ? ClaimSource.hostAssigned
        : ClaimSource.self;
  }
}

enum PayPreference {
  undecided,
  payToHost,
  payRestaurant,
  payLater;

  static PayPreference fromString(String value) {
    switch (value.toLowerCase()) {
      case 'pay_to_host':
        return PayPreference.payToHost;
      case 'pay_restaurant':
        return PayPreference.payRestaurant;
      case 'pay_later':
        return PayPreference.payLater;
      default:
        return PayPreference.undecided;
    }
  }

  String toApiString() {
    switch (this) {
      case PayPreference.payToHost:
        return 'pay_to_host';
      case PayPreference.payRestaurant:
        return 'pay_restaurant';
      case PayPreference.payLater:
        return 'pay_later';
      case PayPreference.undecided:
        return 'undecided';
    }
  }
}

enum PayStatus {
  unpaid,
  pending,
  paid;

  static PayStatus fromString(String value) {
    return PayStatus.values.firstWhere(
      (e) => e.name == value.toLowerCase(),
      orElse: () => PayStatus.unpaid,
    );
  }
}

/// Representation of an expense coordination session.
class SessionModel {
  const new({
    required this.id,
    required this.hostId,
    required this.title,
    required this.currency,
    required this.subtotalPaise,
    required this.taxPaise,
    required this.serviceChargePaise,
    required this.discountPaise,
    required this.roundOffPaise,
    required this.totalPaise,
    required this.status,
    required this.revision,
    this.category = SessionCategory.food,
    this.templateId,
    this.cycleKey,
    this.eventId,
    this.billMetadata = const <String, String>{},
    this.items = const <BillItemModel>[],
    this.rideDetails,
    this.createdAt,
    this.updatedAt,
  });

  factory fromJson(Map<String, dynamic> json) {
    final itemsList = (json['items'] as List<dynamic>? ?? const <dynamic>[])
        .map((item) => BillItemModel.fromJson(item as Map<String, dynamic>))
        .toList();

    final rawMeta = json['bill_metadata'];
    final parsedMeta = <String, String>{};
    if (rawMeta is Map<Object?, Object?>) {
      for (final entry in rawMeta.entries) {
        final k = entry.key;
        final v = entry.value;
        if (k is String && v is String) {
          parsedMeta[k] = v;
        }
      }
    }

    final rawRide = json['ride_details'];
    final parsedRide = rawRide is Map<String, dynamic>
        ? RideDetailsModel.fromJson(rawRide)
        : null;

    final rawCreatedAt = json['created_at'];
    final rawUpdatedAt = json['updated_at'];

    return SessionModel(
      id: json['id'] as String,
      hostId: json['host_id'] as String,
      title: json['title'] as String,
      currency: json['currency'] as String? ?? 'INR',
      subtotalPaise: json['subtotal_paise'] as int,
      taxPaise: json['tax_paise'] as int? ?? 0,
      serviceChargePaise: json['service_charge_paise'] as int? ?? 0,
      discountPaise: json['discount_paise'] as int? ?? 0,
      roundOffPaise: json['round_off_paise'] as int? ?? 0,
      totalPaise: json['total_paise'] as int,
      status: SessionStatus.fromString(json['status'] as String),
      revision: json['revision'] as int? ?? 0,
      category: SessionCategory.fromString(
        json['category'] as String? ?? 'food',
      ),
      templateId: json['template_id'] as String?,
      cycleKey: json['cycle_key'] as String?,
      eventId: json['event_id'] as String?,
      billMetadata: parsedMeta,
      items: itemsList,
      rideDetails: parsedRide,
      createdAt: rawCreatedAt is String
          ? DateTime.tryParse(rawCreatedAt)
          : null,
      updatedAt: rawUpdatedAt is String
          ? DateTime.tryParse(rawUpdatedAt)
          : null,
    );
  }

  final String id;
  final String hostId;
  final String title;
  final String currency;
  final int subtotalPaise;
  final int taxPaise;
  final int serviceChargePaise;
  final int discountPaise;
  final int roundOffPaise;
  final int totalPaise;
  final SessionStatus status;
  final int revision;
  final SessionCategory category;
  final String? templateId;
  final String? cycleKey;
  final String? eventId;
  final Map<String, String> billMetadata;
  final List<BillItemModel> items;
  final RideDetailsModel? rideDetails;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  SessionModel copyWith({
    String? id,
    String? hostId,
    String? title,
    String? currency,
    int? subtotalPaise,
    int? taxPaise,
    int? serviceChargePaise,
    int? discountPaise,
    int? roundOffPaise,
    int? totalPaise,
    SessionStatus? status,
    int? revision,
    SessionCategory? category,
    String? templateId,
    String? cycleKey,
    String? eventId,
    Map<String, String>? billMetadata,
    List<BillItemModel>? items,
    RideDetailsModel? rideDetails,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return SessionModel(
      id: id ?? this.id,
      hostId: hostId ?? this.hostId,
      title: title ?? this.title,
      currency: currency ?? this.currency,
      subtotalPaise: subtotalPaise ?? this.subtotalPaise,
      taxPaise: taxPaise ?? this.taxPaise,
      serviceChargePaise: serviceChargePaise ?? this.serviceChargePaise,
      discountPaise: discountPaise ?? this.discountPaise,
      roundOffPaise: roundOffPaise ?? this.roundOffPaise,
      totalPaise: totalPaise ?? this.totalPaise,
      status: status ?? this.status,
      revision: revision ?? this.revision,
      category: category ?? this.category,
      templateId: templateId ?? this.templateId,
      cycleKey: cycleKey ?? this.cycleKey,
      eventId: eventId ?? this.eventId,
      billMetadata: billMetadata ?? this.billMetadata,
      items: items ?? this.items,
      rideDetails: rideDetails ?? this.rideDetails,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'host_id': hostId,
      'title': title,
      'currency': currency,
      'subtotal_paise': subtotalPaise,
      'tax_paise': taxPaise,
      'service_charge_paise': serviceChargePaise,
      'discount_paise': discountPaise,
      'round_off_paise': roundOffPaise,
      'total_paise': totalPaise,
      'status': status.name,
      'revision': revision,
      'category': category.toApiString(),
      if (eventId != null) 'event_id': eventId,
      'bill_metadata': billMetadata,
      'items': items.map((i) => i.toJson()).toList(),
      if (rideDetails != null) 'ride_details': rideDetails!.toJson(),
      if (createdAt != null) 'created_at': createdAt!.toIso8601String(),
      if (updatedAt != null) 'updated_at': updatedAt!.toIso8601String(),
    };
  }
}

/// A line item in the session receipt.
class BillItemModel {
  const new({
    required this.id,
    required this.sessionId,
    required this.position,
    required this.name,
    required this.pricePaise,
    this.itemKind = BillItemKind.standard,
  });

  factory fromJson(Map<String, dynamic> json) {
    return BillItemModel(
      id: json['id'] as String,
      sessionId: json['session_id'] as String,
      position: json['position'] as int? ?? 0,
      name: json['name'] as String,
      pricePaise: json['price_paise'] as int,
      itemKind: BillItemKind.fromString(
        json['item_kind'] as String? ?? 'standard',
      ),
    );
  }

  final String id;
  final String sessionId;
  final int position;
  final String name;
  final int pricePaise;
  final BillItemKind itemKind;

  bool get isSharedFee => itemKind == BillItemKind.sharedFee;

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'session_id': sessionId,
      'position': position,
      'name': name,
      'price_paise': pricePaise,
      'item_kind': itemKind.toApiString(),
    };
  }
}

/// A participant participating in a session.
class ParticipantModel {
  const new({
    required this.id,
    required this.sessionId,
    required this.role,
    required this.displayName,
    this.userId,
    this.selectionCompletedAt,
    this.acceptedAt,
    this.isPlaceholderFlag,
    this.sessionCategory = SessionCategory.food,
  });

  factory fromJson(Map<String, dynamic> json) {
    final completedAtStr = json['selection_completed_at'] as String?;
    final acceptedAtStr = json['accepted_at'] as String?;
    final rawUserId = json['user_id'] as String?;
    return ParticipantModel(
      id: json['id'] as String,
      sessionId: json['session_id'] as String,
      userId: (rawUserId != null && rawUserId.isNotEmpty) ? rawUserId : null,
      role: ParticipantRole.fromString(
        json['role'] as String? ?? 'participant',
      ),
      displayName: json['display_name'] as String,
      selectionCompletedAt: completedAtStr != null
          ? DateTime.parse(completedAtStr)
          : null,
      acceptedAt: acceptedAtStr != null ? DateTime.parse(acceptedAtStr) : null,
      isPlaceholderFlag: json['is_placeholder'] as bool?,
      sessionCategory: SessionCategory.fromString(
        json['session_category'] as String? ?? 'food',
      ),
    );
  }

  final String id;
  final String sessionId;
  final String? userId;
  final ParticipantRole role;
  final String displayName;
  final DateTime? selectionCompletedAt;
  final DateTime? acceptedAt;
  final bool? isPlaceholderFlag;
  final SessionCategory sessionCategory;

  bool get isSelectionCompleted => selectionCompletedAt != null;

  /// True for hosts and participants who accepted the invitation or joined via QR/link.
  bool get isAccepted => role == ParticipantRole.host || acceptedAt != null;

  /// True for host-added contact/manual placeholders not yet linked to a Spliqo account.
  bool get isPlaceholder =>
      isPlaceholderFlag ?? (userId == null || userId!.isEmpty);

  /// Stable deterministic seed for `ParticipantAvatar`.
  String get avatarSeed =>
      (userId != null && userId!.isNotEmpty) ? userId! : id;

  ParticipantModel copyWith({
    String? id,
    String? sessionId,
    String? userId,
    ParticipantRole? role,
    String? displayName,
    DateTime? selectionCompletedAt,
    DateTime? acceptedAt,
    bool? isPlaceholderFlag,
    SessionCategory? sessionCategory,
  }) {
    return ParticipantModel(
      id: id ?? this.id,
      sessionId: sessionId ?? this.sessionId,
      userId: userId ?? this.userId,
      role: role ?? this.role,
      displayName: displayName ?? this.displayName,
      selectionCompletedAt: selectionCompletedAt ?? this.selectionCompletedAt,
      acceptedAt: acceptedAt ?? this.acceptedAt,
      isPlaceholderFlag: isPlaceholderFlag ?? this.isPlaceholderFlag,
      sessionCategory: sessionCategory ?? this.sessionCategory,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'session_id': sessionId,
      'user_id': userId,
      'role': role.name,
      'display_name': displayName,
      'selection_completed_at': selectionCompletedAt?.toIso8601String(),
      'accepted_at': acceptedAt?.toIso8601String(),
      'is_placeholder': isPlaceholder,
      'session_category': sessionCategory.toApiString(),
    };
  }
}

/// A claim on a bill item by a participant.
class ClaimModel {
  const new({
    required this.id,
    required this.sessionId,
    required this.itemId,
    required this.participantId,
    required this.source,
  });

  factory fromJson(Map<String, dynamic> json) {
    return ClaimModel(
      id: json['id'] as String,
      sessionId: json['session_id'] as String,
      itemId: json['item_id'] as String,
      participantId: json['participant_id'] as String,
      source: ClaimSource.fromString(json['source'] as String? ?? 'self'),
    );
  }

  final String id;
  final String sessionId;
  final String itemId;
  final String participantId;
  final ClaimSource source;
}

/// Settlement details for a participant after session finalization.
class SettlementModel {
  const new({
    required this.participantId,
    required this.sessionId,
    required this.payPreference,
    required this.payStatus,
    this.finalAmountPaise,
  });

  factory fromJson(Map<String, dynamic> json) {
    return SettlementModel(
      participantId: json['participant_id'] as String,
      sessionId: json['session_id'] as String,
      finalAmountPaise: json['final_amount_paise'] as int?,
      payPreference: PayPreference.fromString(
        json['pay_preference'] as String? ?? 'undecided',
      ),
      payStatus: PayStatus.fromString(
        json['pay_status'] as String? ?? 'unpaid',
      ),
    );
  }

  final String participantId;
  final String sessionId;
  final int? finalAmountPaise;
  final PayPreference payPreference;
  final PayStatus payStatus;
}

/// Minimal preview returned after validating an invite token before joining.
class InvitePreviewModel {
  const new({
    required this.sessionTitle,
    required this.sessionStatus,
    required this.alreadyJoined,
    this.sessionCategory = SessionCategory.food,
    this.slotItemName,
    this.slotItemPricePaise,
    this.slotParticipantName,
  });

  factory fromJson(Map<String, dynamic> json) {
    return InvitePreviewModel(
      sessionTitle: json['session_title'] as String,
      sessionStatus: SessionStatus.fromString(
        json['session_status'] as String? ?? 'active',
      ),
      alreadyJoined: json['already_joined'] as bool? ?? false,
      sessionCategory: SessionCategory.fromString(
        json['session_category'] as String? ?? 'food',
      ),
      slotItemName: json['slot_item_name'] as String?,
      slotItemPricePaise: json['slot_item_price_paise'] as int?,
      slotParticipantName: json['slot_participant_name'] as String?,
    );
  }

  final String sessionTitle;
  final SessionStatus sessionStatus;
  final bool alreadyJoined;
  final SessionCategory sessionCategory;
  final String? slotItemName;
  final int? slotItemPricePaise;
  final String? slotParticipantName;
}

/// Cryptographic 256-bit invite returned by the Backend for QR & deep-link sharing.
class SessionInviteModel {
  const new({
    required this.inviteToken,
    required this.sessionId,
    required this.expiresAt,
    this.targetItemId,
    this.targetParticipantId,
  });

  factory fromJson(Map<String, dynamic> json) {
    final rawExpiry = json['expires_at'];
    final parsedExpiry = rawExpiry is String
        ? DateTime.tryParse(rawExpiry) ?? DateTime.now().toUtc()
        : DateTime.now().toUtc();
    return SessionInviteModel(
      inviteToken: json['invite_token'] as String,
      sessionId: json['session_id'] as String,
      expiresAt: parsedExpiry,
      targetItemId: json['target_item_id'] as String?,
      targetParticipantId: json['target_participant_id'] as String?,
    );
  }

  final String inviteToken;
  final String sessionId;
  final DateTime expiresAt;
  final String? targetItemId;
  final String? targetParticipantId;
}

/// Summary card projection for Home's Active Splits section.
class ActiveSessionSummary {
  const new({
    required this.session,
    required this.myRole,
    required this.participantCount,
    required this.completedCount,
    required this.mySelectionCompleted,
    this.myPayPreference = PayPreference.undecided,
    this.myPayStatus = PayStatus.unpaid,
    this.unsettledCount = 0,
    this.pendingConfirmationCount = 0,
    this.myAccepted = true,
    this.hostDisplayName,
    this.myAssignedItemNames = const <String>[],
    this.myFinalAmountPaise,
  });

  final SessionModel session;
  final ParticipantRole myRole;
  final int participantCount;
  final int completedCount;
  final bool mySelectionCompleted;
  final PayPreference myPayPreference;
  final PayStatus myPayStatus;
  final int unsettledCount;
  final int pendingConfirmationCount;
  final bool myAccepted;
  final String? hostDisplayName;
  final List<String> myAssignedItemNames;
  final int? myFinalAmountPaise;

  bool get isHost => myRole == ParticipantRole.host;
  bool get isFinalized => session.status == SessionStatus.finalized;
}
