/// Immutable domain models for the unified Activity tab overview and ledger.
library;

import 'package:flutter/foundation.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/subscription_models.dart';

enum ActivityFilterStatus {
  all('all', 'All'),
  unpaid('unpaid', 'Unpaid'),
  live('live', 'Live'),
  settled('settled', 'Settled'),
  drafts('drafts', 'Drafts'),
  cancelled('cancelled', 'Cancelled');

  new(this.apiValue, this.label);

  final String apiValue;
  final String label;
}

enum ActivityFilterCategory {
  all('all', 'All Types'),
  food('food', 'Food'),
  travel('travel', 'Travel'),
  subscription('subscription', 'Subscriptions'),
  otherPurchase('other_purchase', 'Purchases'),
  otherTicket('other_ticket', 'Tickets');

  new(this.apiValue, this.label);

  final String apiValue;
  final String label;
}

enum ActivityNudgeKind {
  cycleCreated('cycle_created', 'New cycle'),
  variableBillDue('variable_bill_due', 'Bill due'),
  day3('day_3', '3d overdue'),
  day7('day_7', '7d overdue'),
  manualHost('manual_host', 'Reminder');

  new(this.apiValue, this.label);

  final String apiValue;
  final String label;

  static ActivityNudgeKind? fromString(String? value) {
    if (value == null || value.isEmpty) {
      return null;
    }
    for (final kind in ActivityNudgeKind.values) {
      if (kind.apiValue == value) {
        return kind;
      }
    }
    return null;
  }
}

enum ActivityTransferDirection {
  outgoing,
  incoming;

  static ActivityTransferDirection fromString(String value) {
    return value.toLowerCase() == 'incoming'
        ? ActivityTransferDirection.incoming
        : ActivityTransferDirection.outgoing;
  }
}

@immutable
class ActivityBalanceSummary {
  const new({
    this.youOwePaise = 0,
    this.youOweCount = 0,
    this.payLaterPaise = 0,
    this.payLaterCount = 0,
    this.awaitingConfirmationOutgoingPaise = 0,
    this.awaitingConfirmationOutgoingCount = 0,
    this.owedToYouPaise = 0,
    this.owedToYouCount = 0,
    this.pendingConfirmationsIncomingCount = 0,
    this.pendingConfirmationsIncomingPaise = 0,
  });

  factory fromJson(Map<String, dynamic> json) {
    return ActivityBalanceSummary(
      youOwePaise: json['you_owe_paise'] as int? ?? 0,
      youOweCount: json['you_owe_count'] as int? ?? 0,
      payLaterPaise: json['pay_later_paise'] as int? ?? 0,
      payLaterCount: json['pay_later_count'] as int? ?? 0,
      awaitingConfirmationOutgoingPaise:
          json['awaiting_confirmation_outgoing_paise'] as int? ?? 0,
      awaitingConfirmationOutgoingCount:
          json['awaiting_confirmation_outgoing_count'] as int? ?? 0,
      owedToYouPaise: json['owed_to_you_paise'] as int? ?? 0,
      owedToYouCount: json['owed_to_you_count'] as int? ?? 0,
      pendingConfirmationsIncomingCount:
          json['pending_confirmations_incoming_count'] as int? ?? 0,
      pendingConfirmationsIncomingPaise:
          json['pending_confirmations_incoming_paise'] as int? ?? 0,
    );
  }

  final int youOwePaise;
  final int youOweCount;
  final int payLaterPaise;
  final int payLaterCount;
  final int awaitingConfirmationOutgoingPaise;
  final int awaitingConfirmationOutgoingCount;
  final int owedToYouPaise;
  final int owedToYouCount;
  final int pendingConfirmationsIncomingCount;
  final int pendingConfirmationsIncomingPaise;
}

@immutable
class ActivitySessionItem {
  const new({
    required this.sessionId,
    required this.title,
    required this.category,
    required this.status,
    required this.totalPaise,
    required this.myRole,
    required this.isHost,
    this.myAccepted = true,
    this.mySelectionCompleted = false,
    this.participantCount = 1,
    this.completedCount = 0,
    this.hostDisplayName = 'Host',
    this.templateId,
    this.cycleKey,
    this.billMetadata = const <String, String>{},
    this.hasTransfers = false,
    this.myFinalAmountPaise,
    this.myPayPreference = PayPreference.undecided,
    this.myPayStatus = PayStatus.unpaid,
    this.unpaidCount = 0,
    this.payLaterCount = 0,
    this.pendingConfirmationCount = 0,
    this.settledCount = 0,
    this.outstandingPaise = 0,
    this.isSettled = false,
    this.latestNudgeKind,
    this.latestNudgeAt,
    this.myAssignedItemNames = const <String>[],
    this.createdAt,
    this.updatedAt,
    this.finalizedAt,
  });

  factory fromJson(Map<String, dynamic> json) {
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

    final rawAssigned = json['my_assigned_item_names'] as List<dynamic>? ?? [];
    final assignedNames = rawAssigned.whereType<String>().toList(
      growable: false,
    );

    return ActivitySessionItem(
      sessionId: json['session_id'] as String,
      title: json['title'] as String,
      category: SessionCategory.fromString(
        json['category'] as String? ?? 'food',
      ),
      status: SessionStatus.fromString(json['status'] as String? ?? 'draft'),
      totalPaise: json['total_paise'] as int? ?? 0,
      myRole: ParticipantRole.fromString(
        json['my_role'] as String? ?? 'participant',
      ),
      isHost: json['is_host'] as bool? ?? false,
      myAccepted: json['my_accepted'] as bool? ?? true,
      mySelectionCompleted: json['my_selection_completed'] as bool? ?? false,
      participantCount: json['participant_count'] as int? ?? 1,
      completedCount: json['completed_count'] as int? ?? 0,
      hostDisplayName: json['host_display_name'] as String? ?? 'Host',
      templateId: json['template_id'] as String?,
      cycleKey: json['cycle_key'] as String?,
      billMetadata: parsedMeta,
      hasTransfers: json['has_transfers'] as bool? ?? false,
      myFinalAmountPaise: json['my_final_amount_paise'] as int?,
      myPayPreference: PayPreference.fromString(
        json['my_pay_preference'] as String? ?? 'undecided',
      ),
      myPayStatus: PayStatus.fromString(
        json['my_pay_status'] as String? ?? 'unpaid',
      ),
      unpaidCount: json['unpaid_count'] as int? ?? 0,
      payLaterCount: json['pay_later_count'] as int? ?? 0,
      pendingConfirmationCount: json['pending_confirmation_count'] as int? ?? 0,
      settledCount: json['settled_count'] as int? ?? 0,
      outstandingPaise: json['outstanding_paise'] as int? ?? 0,
      isSettled: json['is_settled'] as bool? ?? false,
      latestNudgeKind: ActivityNudgeKind.fromString(
        json['latest_nudge_kind'] as String?,
      ),
      latestNudgeAt: _parseOptionalDate(json['latest_nudge_at']),
      myAssignedItemNames: assignedNames,
      createdAt: _parseOptionalDate(json['created_at']),
      updatedAt: _parseOptionalDate(json['updated_at']),
      finalizedAt: _parseOptionalDate(json['finalized_at']),
    );
  }

  final String sessionId;
  final String title;
  final SessionCategory category;
  final SessionStatus status;
  final int totalPaise;
  final ParticipantRole myRole;
  final bool isHost;
  final bool myAccepted;
  final bool mySelectionCompleted;
  final int participantCount;
  final int completedCount;
  final String hostDisplayName;
  final String? templateId;
  final String? cycleKey;
  final Map<String, String> billMetadata;
  final bool hasTransfers;
  final int? myFinalAmountPaise;
  final PayPreference myPayPreference;
  final PayStatus myPayStatus;
  final int unpaidCount;
  final int payLaterCount;
  final int pendingConfirmationCount;
  final int settledCount;
  final int outstandingPaise;
  final bool isSettled;
  final ActivityNudgeKind? latestNudgeKind;
  final DateTime? latestNudgeAt;
  final List<String> myAssignedItemNames;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? finalizedAt;

  /// Converts this summary into a lightweight [SessionModel] for icon and
  /// destination reuse without duplicating mapping logic.
  SessionModel toSessionModel() {
    return SessionModel(
      id: sessionId,
      hostId: isHost ? 'self' : 'other',
      title: title,
      currency: 'INR',
      subtotalPaise: totalPaise,
      taxPaise: 0,
      serviceChargePaise: 0,
      discountPaise: 0,
      roundOffPaise: 0,
      totalPaise: totalPaise,
      status: status,
      revision: 0,
      category: category,
      templateId: templateId,
      cycleKey: cycleKey,
      billMetadata: billMetadata,
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
  }

  /// Converts this summary into [ActiveSessionSummary] for reusing invite
  /// acceptance sheets such as `TravelInviteAcceptSheet`.
  ActiveSessionSummary toActiveSessionSummary() {
    return ActiveSessionSummary(
      session: toSessionModel(),
      myRole: myRole,
      participantCount: participantCount,
      completedCount: completedCount,
      mySelectionCompleted: mySelectionCompleted,
      myPayPreference: myPayPreference,
      myPayStatus: myPayStatus,
      unsettledCount: unpaidCount + pendingConfirmationCount,
      pendingConfirmationCount: pendingConfirmationCount,
      myAccepted: myAccepted,
      hostDisplayName: hostDisplayName,
      myAssignedItemNames: myAssignedItemNames,
      myFinalAmountPaise: myFinalAmountPaise,
    );
  }
}

@immutable
class ActivityTransferItem {
  const new({
    required this.transferId,
    required this.sessionId,
    required this.sessionTitle,
    required this.sessionCategory,
    required this.fromName,
    required this.toName,
    required this.direction,
    required this.amountPaise,
    required this.payStatus,
    this.billMetadata = const <String, String>{},
    this.markedPendingAt,
    this.updatedAt,
  });

  factory fromJson(Map<String, dynamic> json) {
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
    return ActivityTransferItem(
      transferId: json['transfer_id'] as String,
      sessionId: json['session_id'] as String,
      sessionTitle: json['session_title'] as String? ?? 'Shared Split',
      sessionCategory: SessionCategory.fromString(
        json['session_category'] as String? ?? 'other_purchase',
      ),
      billMetadata: parsedMeta,
      fromName: json['from_name'] as String? ?? 'Member',
      toName: json['to_name'] as String? ?? 'Member',
      direction: ActivityTransferDirection.fromString(
        json['direction'] as String? ?? 'outgoing',
      ),
      amountPaise: json['amount_paise'] as int? ?? 0,
      payStatus: PayStatus.fromString(
        json['pay_status'] as String? ?? 'unpaid',
      ),
      markedPendingAt: _parseOptionalDate(json['marked_pending_at']),
      updatedAt: _parseOptionalDate(json['updated_at']),
    );
  }

  final String transferId;
  final String sessionId;
  final String sessionTitle;
  final SessionCategory sessionCategory;
  final Map<String, String> billMetadata;
  final String fromName;
  final String toName;
  final ActivityTransferDirection direction;
  final int amountPaise;
  final PayStatus payStatus;
  final DateTime? markedPendingAt;
  final DateTime? updatedAt;
}

@immutable
class ActivityUpcomingSubscriptionItem {
  const new({
    required this.templateId,
    required this.title,
    required this.iconKey,
    required this.mode,
    required this.cadence,
    required this.nextRunDate,
    this.defaultAmountPaise,
    this.isHost = false,
    this.activeMemberCount = 0,
  });

  factory fromJson(Map<String, dynamic> json) {
    return ActivityUpcomingSubscriptionItem(
      templateId: json['template_id'] as String,
      title: json['title'] as String,
      iconKey: json['icon_key'] as String? ?? 'subscription',
      mode: SubscriptionAmountMode.fromString(
        json['mode'] as String? ?? 'fixed',
      ),
      cadence: SubscriptionCadence.fromString(
        json['cadence'] as String? ?? 'monthly',
      ),
      defaultAmountPaise: json['default_amount_paise'] as int?,
      nextRunDate:
          DateTime.tryParse(json['next_run_date'] as String? ?? '') ??
          DateTime.now(),
      isHost: json['is_host'] as bool? ?? false,
      activeMemberCount: json['active_member_count'] as int? ?? 0,
    );
  }

  final String templateId;
  final String title;
  final String iconKey;
  final SubscriptionAmountMode mode;
  final SubscriptionCadence cadence;
  final int? defaultAmountPaise;
  final DateTime nextRunDate;
  final bool isHost;
  final int activeMemberCount;
}

@immutable
class ActivityOverviewModel {
  const new({
    this.balances = const ActivityBalanceSummary(),
    this.pendingConfirmationsSessions = const <ActivitySessionItem>[],
    this.pendingConfirmationsTransfers = const <ActivityTransferItem>[],
    this.hostPendingSubscriptions = const <HostPendingMemberBundle>[],
    this.unacceptedInvites = const <ActivitySessionItem>[],
    this.pendingVariableBills = const <SubscriptionCycleSummary>[],
    this.hostReviewingSessions = const <ActivitySessionItem>[],
    this.overdueSubscriptions = const <OverdueHostBundle>[],
    this.overdueSubscriptionNudges = const <String, ActivityNudgeKind>{},
    this.payLaterSessions = const <ActivitySessionItem>[],
    this.unpaidSessions = const <ActivitySessionItem>[],
    this.outgoingTransfers = const <ActivityTransferItem>[],
    this.awaitingConfirmationSessions = const <ActivitySessionItem>[],
    this.waitingToCollectSessions = const <ActivitySessionItem>[],
    this.incomingUnpaidTransfers = const <ActivityTransferItem>[],
    this.liveSessions = const <ActivitySessionItem>[],
    this.draftSessions = const <ActivitySessionItem>[],
    this.upcomingSubscriptions = const <ActivityUpcomingSubscriptionItem>[],
    this.totalHistoryCount = 0,
  });

  factory fromJson(Map<String, dynamic> json) {
    final rawNudges = json['overdue_subscription_nudges'];
    final nudgesMap = <String, ActivityNudgeKind>{};
    if (rawNudges is Map<Object?, Object?>) {
      for (final entry in rawNudges.entries) {
        final k = entry.key;
        final v = entry.value;
        if (k is String && v is String) {
          final parsed = ActivityNudgeKind.fromString(v);
          if (parsed != null) {
            nudgesMap[k] = parsed;
          }
        }
      }
    }

    return ActivityOverviewModel(
      balances: json['balances'] is Map<String, dynamic>
          ? ActivityBalanceSummary.fromJson(
              json['balances'] as Map<String, dynamic>,
            )
          : const ActivityBalanceSummary(),
      pendingConfirmationsSessions: _parseSessionList(
        json['pending_confirmations_sessions'],
      ),
      pendingConfirmationsTransfers: _parseTransferList(
        json['pending_confirmations_transfers'],
      ),
      hostPendingSubscriptions:
          (json['host_pending_subscriptions'] as List<dynamic>? ??
                  const <dynamic>[])
              .map(
                (e) =>
                    HostPendingMemberBundle.fromJson(e as Map<String, dynamic>),
              )
              .toList(growable: false),
      unacceptedInvites: _parseSessionList(json['unaccepted_invites']),
      pendingVariableBills:
          (json['pending_variable_bills'] as List<dynamic>? ??
                  const <dynamic>[])
              .map(
                (e) => SubscriptionCycleSummary.fromJson(
                  e as Map<String, dynamic>,
                ),
              )
              .toList(growable: false),
      hostReviewingSessions: _parseSessionList(json['host_reviewing_sessions']),
      overdueSubscriptions:
          (json['overdue_subscriptions'] as List<dynamic>? ?? const <dynamic>[])
              .map((e) => OverdueHostBundle.fromJson(e as Map<String, dynamic>))
              .toList(growable: false),
      overdueSubscriptionNudges: nudgesMap,
      payLaterSessions: _parseSessionList(json['pay_later_sessions']),
      unpaidSessions: _parseSessionList(json['unpaid_sessions']),
      outgoingTransfers: _parseTransferList(json['outgoing_transfers']),
      awaitingConfirmationSessions: _parseSessionList(
        json['awaiting_confirmation_sessions'],
      ),
      waitingToCollectSessions: _parseSessionList(
        json['waiting_to_collect_sessions'],
      ),
      incomingUnpaidTransfers: _parseTransferList(
        json['incoming_unpaid_transfers'],
      ),
      liveSessions: _parseSessionList(json['live_sessions']),
      draftSessions: _parseSessionList(json['draft_sessions']),
      upcomingSubscriptions:
          (json['upcoming_subscriptions'] as List<dynamic>? ??
                  const <dynamic>[])
              .map(
                (e) => ActivityUpcomingSubscriptionItem.fromJson(
                  e as Map<String, dynamic>,
                ),
              )
              .toList(growable: false),
      totalHistoryCount: json['total_history_count'] as int? ?? 0,
    );
  }

  final ActivityBalanceSummary balances;
  final List<ActivitySessionItem> pendingConfirmationsSessions;
  final List<ActivityTransferItem> pendingConfirmationsTransfers;
  final List<HostPendingMemberBundle> hostPendingSubscriptions;
  final List<ActivitySessionItem> unacceptedInvites;
  final List<SubscriptionCycleSummary> pendingVariableBills;
  final List<ActivitySessionItem> hostReviewingSessions;
  final List<OverdueHostBundle> overdueSubscriptions;
  final Map<String, ActivityNudgeKind> overdueSubscriptionNudges;
  final List<ActivitySessionItem> payLaterSessions;
  final List<ActivitySessionItem> unpaidSessions;
  final List<ActivityTransferItem> outgoingTransfers;
  final List<ActivitySessionItem> awaitingConfirmationSessions;
  final List<ActivitySessionItem> waitingToCollectSessions;
  final List<ActivityTransferItem> incomingUnpaidTransfers;
  final List<ActivitySessionItem> liveSessions;
  final List<ActivitySessionItem> draftSessions;
  final List<ActivityUpcomingSubscriptionItem> upcomingSubscriptions;
  final int totalHistoryCount;

  bool get hasConfirmSection =>
      hostPendingSubscriptions.isNotEmpty ||
      pendingConfirmationsSessions.isNotEmpty ||
      pendingConfirmationsTransfers.isNotEmpty;

  bool get hasInvitesAndBillsSection =>
      unacceptedInvites.isNotEmpty ||
      pendingVariableBills.isNotEmpty ||
      hostReviewingSessions.isNotEmpty;

  bool get hasYouOweSection =>
      overdueSubscriptions.isNotEmpty ||
      payLaterSessions.isNotEmpty ||
      unpaidSessions.isNotEmpty ||
      outgoingTransfers.isNotEmpty ||
      awaitingConfirmationSessions.isNotEmpty;

  bool get hasWaitingToCollectSection =>
      waitingToCollectSessions.isNotEmpty || incomingUnpaidTransfers.isNotEmpty;

  bool get hasInProgressOrUpcoming =>
      liveSessions.isNotEmpty ||
      draftSessions.isNotEmpty ||
      upcomingSubscriptions.isNotEmpty;

  int get actionCount =>
      hostPendingSubscriptions.length +
      pendingConfirmationsSessions.length +
      pendingConfirmationsTransfers.length +
      unacceptedInvites.length +
      pendingVariableBills.length +
      hostReviewingSessions.length +
      overdueSubscriptions.length +
      payLaterSessions.length +
      unpaidSessions.length +
      outgoingTransfers.where((t) => t.payStatus == PayStatus.unpaid).length;

  bool get hasActionableItems =>
      hasConfirmSection ||
      hasInvitesAndBillsSection ||
      hasYouOweSection ||
      hasWaitingToCollectSection;

  bool get isBrandNewEmpty =>
      totalHistoryCount == 0 && !hasActionableItems && !hasInProgressOrUpcoming;
}

@immutable
class ActivityHistoryPageModel {
  const new({
    this.items = const <ActivitySessionItem>[],
    this.nextCursor,
    this.hasMore = false,
  });

  factory fromJson(Map<String, dynamic> json) {
    return ActivityHistoryPageModel(
      items: _parseSessionList(json['items']),
      nextCursor: json['next_cursor'] as String?,
      hasMore: json['has_more'] as bool? ?? false,
    );
  }

  final List<ActivitySessionItem> items;
  final String? nextCursor;
  final bool hasMore;
}

DateTime? _parseOptionalDate(Object? raw) {
  return raw is String ? DateTime.tryParse(raw) : null;
}

List<ActivitySessionItem> _parseSessionList(Object? raw) {
  final list = raw as List<dynamic>? ?? const <dynamic>[];
  return list
      .map((e) => ActivitySessionItem.fromJson(e as Map<String, dynamic>))
      .toList(growable: false);
}

List<ActivityTransferItem> _parseTransferList(Object? raw) {
  final list = raw as List<dynamic>? ?? const <dynamic>[];
  return list
      .map((e) => ActivityTransferItem.fromJson(e as Map<String, dynamic>))
      .toList(growable: false);
}
