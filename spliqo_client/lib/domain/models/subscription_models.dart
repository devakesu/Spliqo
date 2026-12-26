/// Immutable domain models for Phase 3 Subscriptions (Fixed & Variable Recurring).
library;

import 'package:material_ui/material_ui.dart';
import 'package:spliqo/domain/models/payment_intent.dart';

enum SubscriptionAmountMode {
  fixed,
  variable;

  static SubscriptionAmountMode fromString(String value) {
    return value.toLowerCase() == 'variable'
        ? SubscriptionAmountMode.variable
        : SubscriptionAmountMode.fixed;
  }

  String toApiString() => name;

  String get label =>
      this == SubscriptionAmountMode.fixed ? 'Fixed' : 'Variable';
}

enum SubscriptionCadence {
  monthly(1, 'Monthly'),
  bimonthly(2, 'Every 2 months'),
  quarterly(3, 'Quarterly'),
  yearly(12, 'Yearly');

  new(this.months, this.label);

  final int months;
  final String label;

  static SubscriptionCadence fromString(String value) {
    switch (value.toLowerCase()) {
      case 'bimonthly':
        return SubscriptionCadence.bimonthly;
      case 'quarterly':
        return SubscriptionCadence.quarterly;
      case 'yearly':
        return SubscriptionCadence.yearly;
      default:
        return SubscriptionCadence.monthly;
    }
  }

  String toApiString() => name;
}

enum SubscriptionSplitRule {
  equal('Equal'),
  weight('Weights / Days'),
  fixedPaise('Exact ₹');

  new(this.label);

  final String label;

  static SubscriptionSplitRule fromString(String value) {
    switch (value.toLowerCase()) {
      case 'weight':
        return SubscriptionSplitRule.weight;
      case 'fixed_paise':
        return SubscriptionSplitRule.fixedPaise;
      default:
        return SubscriptionSplitRule.equal;
    }
  }

  String toApiString() {
    switch (this) {
      case SubscriptionSplitRule.weight:
        return 'weight';
      case SubscriptionSplitRule.fixedPaise:
        return 'fixed_paise';
      case SubscriptionSplitRule.equal:
        return 'equal';
    }
  }
}

/// Icon mapping helper for subscription blueprints.
IconData subscriptionIconForKey(String iconKey) {
  switch (iconKey) {
    case 'streaming':
      return Icons.live_tv_rounded;
    case 'music':
      return Icons.music_note_rounded;
    case 'wifi':
      return Icons.wifi_rounded;
    case 'rent':
      return Icons.home_rounded;
    case 'electricity':
      return Icons.bolt_rounded;
    case 'water':
      return Icons.water_drop_rounded;
    case 'gas':
      return Icons.local_fire_department_rounded;
    case 'cloud':
      return Icons.cloud_rounded;
    case 'gym':
      return Icons.fitness_center_rounded;
    default:
      return Icons.autorenew_rounded;
  }
}

@immutable
class SubscriptionPreset {
  const new({
    required this.title,
    required this.iconKey,
    required this.mode,
    required this.defaultCadence,
    this.defaultRule = SubscriptionSplitRule.equal,
  });

  final String title;
  final String iconKey;
  final SubscriptionAmountMode mode;
  final SubscriptionCadence defaultCadence;
  final SubscriptionSplitRule defaultRule;
}

const List<SubscriptionPreset> kSubscriptionPresets = [
  SubscriptionPreset(
    title: 'Netflix 4K',
    iconKey: 'streaming',
    mode: SubscriptionAmountMode.fixed,
    defaultCadence: SubscriptionCadence.monthly,
  ),
  SubscriptionPreset(
    title: 'Spotify Family',
    iconKey: 'music',
    mode: SubscriptionAmountMode.fixed,
    defaultCadence: SubscriptionCadence.monthly,
  ),
  SubscriptionPreset(
    title: 'WiFi / Broadband',
    iconKey: 'wifi',
    mode: SubscriptionAmountMode.fixed,
    defaultCadence: SubscriptionCadence.monthly,
  ),
  SubscriptionPreset(
    title: 'Flat Rent',
    iconKey: 'rent',
    mode: SubscriptionAmountMode.fixed,
    defaultCadence: SubscriptionCadence.monthly,
    defaultRule: SubscriptionSplitRule.weight,
  ),
  SubscriptionPreset(
    title: 'Electricity',
    iconKey: 'electricity',
    mode: SubscriptionAmountMode.variable,
    defaultCadence: SubscriptionCadence.monthly,
  ),
  SubscriptionPreset(
    title: 'Piped Gas',
    iconKey: 'gas',
    mode: SubscriptionAmountMode.variable,
    defaultCadence: SubscriptionCadence.bimonthly,
  ),
  SubscriptionPreset(
    title: 'Water Bill',
    iconKey: 'water',
    mode: SubscriptionAmountMode.variable,
    defaultCadence: SubscriptionCadence.monthly,
  ),
];

@immutable
class RecurringMemberModel {
  const new({
    required this.id,
    required this.templateId,
    required this.role,
    required this.displayName,
    required this.rule,
    required this.shareValue,
    required this.isActive,
    this.userId,
  });

  factory fromJson(Map<String, dynamic> json) {
    return RecurringMemberModel(
      id: json['id'] as String,
      templateId: json['template_id'] as String,
      userId: json['user_id'] as String?,
      role: json['role'] as String? ?? 'participant',
      displayName: json['display_name'] as String,
      rule: SubscriptionSplitRule.fromString(
        json['rule'] as String? ?? 'equal',
      ),
      shareValue: json['share_value'] as int? ?? 1,
      isActive: json['is_active'] as bool? ?? true,
    );
  }

  final String id;
  final String templateId;
  final String? userId;
  final String role;
  final String displayName;
  final SubscriptionSplitRule rule;
  final int shareValue;
  final bool isActive;

  bool get isHost => role == 'host';
}

@immutable
class SubscriptionCycleSummary {
  const new({
    required this.sessionId,
    required this.title,
    required this.status,
    required this.totalPaise,
    required this.hostId,
    required this.hostDisplayName,
    this.templateId,
    this.cycleKey,
    this.isPayerOverridden = false,
    this.participantCount = 0,
    this.settledCount = 0,
    this.myAmountPaise,
    this.myPayStatus,
    this.createdAt,
  });

  factory fromJson(Map<String, dynamic> json) {
    final rawCreated = json['created_at'];
    return SubscriptionCycleSummary(
      sessionId: json['session_id'] as String,
      templateId: json['template_id'] as String?,
      cycleKey: json['cycle_key'] as String?,
      title: json['title'] as String,
      status: json['status'] as String,
      totalPaise: json['total_paise'] as int? ?? 0,
      hostId: json['host_id'] as String,
      hostDisplayName: json['host_display_name'] as String? ?? 'Host',
      isPayerOverridden: json['is_payer_overridden'] as bool? ?? false,
      participantCount: json['participant_count'] as int? ?? 0,
      settledCount: json['settled_count'] as int? ?? 0,
      myAmountPaise: json['my_amount_paise'] as int?,
      myPayStatus: json['my_pay_status'] as String?,
      createdAt: rawCreated is String ? DateTime.tryParse(rawCreated) : null,
    );
  }

  final String sessionId;
  final String? templateId;
  final String? cycleKey;
  final String title;
  final String status;
  final int totalPaise;
  final String hostId;
  final String hostDisplayName;
  final bool isPayerOverridden;
  final int participantCount;
  final int settledCount;
  final int? myAmountPaise;
  final String? myPayStatus;
  final DateTime? createdAt;
}

@immutable
class RecurringTemplateModel {
  const new({
    required this.id,
    required this.hostId,
    required this.title,
    required this.iconKey,
    required this.mode,
    required this.splitRule,
    required this.cadence,
    required this.billingDay,
    required this.nextRunDate,
    required this.isActive,
    this.isDraft = false,
    this.endedAt,
    this.defaultAmountPaise,
    this.isHost = false,
    this.activeMemberCount = 0,
    this.unpaidCyclesCount = 0,
    this.hasPayoutMethod = false,
    this.latestCycleKey,
    this.latestCycleStatus,
  });

  factory fromJson(Map<String, dynamic> json) {
    final parsedDate = DateTime.parse(json['next_run_date'] as String);
    final rawEndedAt = json['ended_at'];
    return RecurringTemplateModel(
      id: json['id'] as String,
      hostId: json['host_id'] as String,
      title: json['title'] as String,
      iconKey: json['icon_key'] as String? ?? 'subscription',
      mode: SubscriptionAmountMode.fromString(
        json['mode'] as String? ?? 'fixed',
      ),
      splitRule: SubscriptionSplitRule.fromString(
        json['split_rule'] as String? ?? 'equal',
      ),
      defaultAmountPaise: json['default_amount_paise'] as int?,
      cadence: SubscriptionCadence.fromString(
        json['cadence'] as String? ?? 'monthly',
      ),
      billingDay: json['billing_day'] as int? ?? 1,
      nextRunDate: parsedDate,
      isActive: json['is_active'] as bool? ?? true,
      isDraft: json['is_draft'] as bool? ?? false,
      endedAt: rawEndedAt is String ? DateTime.tryParse(rawEndedAt) : null,
      isHost: json['is_host'] as bool? ?? false,
      activeMemberCount: json['active_member_count'] as int? ?? 0,
      unpaidCyclesCount: json['unpaid_cycles_count'] as int? ?? 0,
      hasPayoutMethod: json['has_payout_method'] as bool? ?? false,
      latestCycleKey: json['latest_cycle_key'] as String?,
      latestCycleStatus: json['latest_cycle_status'] as String?,
    );
  }

  final String id;
  final String hostId;
  final String title;
  final String iconKey;
  final SubscriptionAmountMode mode;
  final SubscriptionSplitRule splitRule;
  final int? defaultAmountPaise;
  final SubscriptionCadence cadence;
  final int billingDay;
  final DateTime nextRunDate;
  final bool isActive;
  final bool isDraft;
  final DateTime? endedAt;
  final bool isHost;

  bool get isEnded => endedAt != null;
  final int activeMemberCount;
  final int unpaidCyclesCount;
  final bool hasPayoutMethod;
  final String? latestCycleKey;
  final String? latestCycleStatus;
}

@immutable
class TemplateDetailModel {
  const new({
    required this.template,
    this.members = const <RecurringMemberModel>[],
    this.cycles = const <SubscriptionCycleSummary>[],
  });

  factory fromJson(Map<String, dynamic> json) {
    final membersRaw = json['members'] as List<dynamic>? ?? const <dynamic>[];
    final cyclesRaw = json['cycles'] as List<dynamic>? ?? const <dynamic>[];
    return TemplateDetailModel(
      template: RecurringTemplateModel.fromJson(
        json['template'] as Map<String, dynamic>,
      ),
      members: membersRaw
          .map((m) => RecurringMemberModel.fromJson(m as Map<String, dynamic>))
          .toList(),
      cycles: cyclesRaw
          .map(
            (c) => SubscriptionCycleSummary.fromJson(c as Map<String, dynamic>),
          )
          .toList(),
    );
  }

  final RecurringTemplateModel template;
  final List<RecurringMemberModel> members;
  final List<SubscriptionCycleSummary> cycles;

  List<RecurringMemberModel> get activeMembers =>
      members.where((m) => m.isActive).toList();

  List<RecurringMemberModel> get inactiveMembers =>
      members.where((m) => !m.isActive).toList();
}

@immutable
class OverdueCycleItem {
  const new({
    required this.sessionId,
    required this.templateTitle,
    required this.amountPaise,
    required this.payStatus,
    this.templateId,
    this.iconKey = 'subscription',
    this.cycleKey,
  });

  factory fromJson(Map<String, dynamic> json) {
    return OverdueCycleItem(
      sessionId: json['session_id'] as String,
      templateId: json['template_id'] as String?,
      templateTitle: json['template_title'] as String,
      iconKey: json['icon_key'] as String? ?? 'subscription',
      cycleKey: json['cycle_key'] as String?,
      amountPaise: json['amount_paise'] as int? ?? 0,
      payStatus: json['pay_status'] as String? ?? 'unpaid',
    );
  }

  final String sessionId;
  final String? templateId;
  final String templateTitle;
  final String iconKey;
  final String? cycleKey;
  final int amountPaise;
  final String payStatus;
}

@immutable
class OverdueHostBundle {
  const new({
    required this.hostId,
    required this.hostDisplayName,
    required this.totalAmountPaise,
    this.cycles = const <OverdueCycleItem>[],
  });

  factory fromJson(Map<String, dynamic> json) {
    final cyclesRaw = json['cycles'] as List<dynamic>? ?? const <dynamic>[];
    return OverdueHostBundle(
      hostId: json['host_id'] as String,
      hostDisplayName: json['host_display_name'] as String? ?? 'Host',
      totalAmountPaise: json['total_amount_paise'] as int? ?? 0,
      cycles: cyclesRaw
          .map((c) => OverdueCycleItem.fromJson(c as Map<String, dynamic>))
          .toList(),
    );
  }

  final String hostId;
  final String hostDisplayName;
  final int totalAmountPaise;
  final List<OverdueCycleItem> cycles;

  List<OverdueCycleItem> get unpaidCycles =>
      cycles.where((c) => c.payStatus == 'unpaid').toList();

  int get unpaidTotalPaise =>
      unpaidCycles.fold<int>(0, (sum, c) => sum + c.amountPaise);
}

@immutable
class HostPendingCycleRef {
  const new({
    required this.sessionId,
    required this.participantId,
    required this.templateTitle,
    required this.amountPaise,
    this.cycleKey,
  });

  factory fromJson(Map<String, dynamic> json) {
    return HostPendingCycleRef(
      sessionId: json['session_id'] as String,
      participantId: json['participant_id'] as String,
      templateTitle: json['template_title'] as String,
      cycleKey: json['cycle_key'] as String?,
      amountPaise: json['amount_paise'] as int? ?? 0,
    );
  }

  final String sessionId;
  final String participantId;
  final String templateTitle;
  final String? cycleKey;
  final int amountPaise;
}

@immutable
class HostPendingMemberBundle {
  const new({
    required this.memberDisplayName,
    required this.totalAmountPaise,
    this.memberUserId,
    this.cycles = const <HostPendingCycleRef>[],
  });

  factory fromJson(Map<String, dynamic> json) {
    final cyclesRaw = json['cycles'] as List<dynamic>? ?? const <dynamic>[];
    return HostPendingMemberBundle(
      memberUserId: json['member_user_id'] as String?,
      memberDisplayName: json['member_display_name'] as String? ?? 'Member',
      totalAmountPaise: json['total_amount_paise'] as int? ?? 0,
      cycles: cyclesRaw
          .map((c) => HostPendingCycleRef.fromJson(c as Map<String, dynamic>))
          .toList(),
    );
  }

  final String? memberUserId;
  final String memberDisplayName;
  final int totalAmountPaise;
  final List<HostPendingCycleRef> cycles;
}

@immutable
class SubscriptionsHubModel {
  const new({
    this.templates = const <RecurringTemplateModel>[],
    this.overdueByHost = const <OverdueHostBundle>[],
    this.hostPendingByMember = const <HostPendingMemberBundle>[],
    this.pendingVariableDrafts = const <SubscriptionCycleSummary>[],
  });

  factory fromJson(Map<String, dynamic> json) {
    return SubscriptionsHubModel(
      templates: (json['templates'] as List<dynamic>? ?? const <dynamic>[])
          .map(
            (t) => RecurringTemplateModel.fromJson(t as Map<String, dynamic>),
          )
          .toList(),
      overdueByHost:
          (json['overdue_by_host'] as List<dynamic>? ?? const <dynamic>[])
              .map((b) => OverdueHostBundle.fromJson(b as Map<String, dynamic>))
              .toList(),
      hostPendingByMember:
          (json['host_pending_by_member'] as List<dynamic>? ??
                  const <dynamic>[])
              .map(
                (p) =>
                    HostPendingMemberBundle.fromJson(p as Map<String, dynamic>),
              )
              .toList(),
      pendingVariableDrafts:
          (json['pending_variable_drafts'] as List<dynamic>? ??
                  const <dynamic>[])
              .map(
                (d) => SubscriptionCycleSummary.fromJson(
                  d as Map<String, dynamic>,
                ),
              )
              .toList(),
    );
  }

  final List<RecurringTemplateModel> templates;
  final List<OverdueHostBundle> overdueByHost;
  final List<HostPendingMemberBundle> hostPendingByMember;
  final List<SubscriptionCycleSummary> pendingVariableDrafts;
}

@immutable
class ParsedUtilityBillModel {
  const new({
    required this.providerName,
    required this.totalPaise,
    required this.modelId,
    this.billingPeriod,
    this.dueDate,
    this.billMetadata = const <String, String>{},
  });

  factory fromJson(Map<String, dynamic> json) {
    final rawMeta = json['bill_metadata'];
    final parsedMeta = <String, String>{};
    if (rawMeta is Map<Object?, Object?>) {
      for (final entry in rawMeta.entries) {
        if (entry.key is String && entry.value is String) {
          parsedMeta[entry.key! as String] = entry.value! as String;
        }
      }
    }
    return ParsedUtilityBillModel(
      providerName: json['provider_name'] as String,
      totalPaise: json['total_paise'] as int,
      billingPeriod: json['billing_period'] as String?,
      dueDate: json['due_date'] as String?,
      billMetadata: parsedMeta,
      modelId: json['model_id'] as String? ?? 'unknown',
    );
  }

  final String providerName;
  final int totalPaise;
  final String? billingPeriod;
  final String? dueDate;
  final Map<String, String> billMetadata;
  final String modelId;
}

@immutable
class CombinedPaymentIntentModel {
  const new({
    required this.hostId,
    required this.payeeName,
    required this.totalAmountPaise,
    required this.formattedAmount,
    required this.referenceCode,
    this.payoutMethodType,
    this.payoutMethodValue,
    this.sessionIds = const <String>[],
    this.cycleLabels = const <String>[],
  });

  factory fromJson(Map<String, dynamic> json) {
    return CombinedPaymentIntentModel(
      hostId: json['host_id'] as String,
      payeeName: json['payee_name'] as String? ?? 'Host',
      payoutMethodType: PayoutMethodType.fromString(
        json['payout_method_type'] as String?,
      ),
      payoutMethodValue: json['payout_method_value'] as String?,
      totalAmountPaise: json['total_amount_paise'] as int? ?? 0,
      formattedAmount: json['formatted_amount'] as String? ?? '0.00',
      referenceCode: json['reference_code'] as String? ?? '',
      sessionIds: (json['session_ids'] as List<dynamic>? ?? const <dynamic>[])
          .map((e) => e as String)
          .toList(),
      cycleLabels: (json['cycle_labels'] as List<dynamic>? ?? const <dynamic>[])
          .map((e) => e as String)
          .toList(),
    );
  }

  final String hostId;
  final String payeeName;
  final PayoutMethodType? payoutMethodType;
  final String? payoutMethodValue;
  final int totalAmountPaise;
  final String formattedAmount;
  final String referenceCode;
  final List<String> sessionIds;
  final List<String> cycleLabels;

  PaymentIntentModel toPaymentIntent() {
    return PaymentIntentModel(
      payoutMethodType: payoutMethodType,
      payoutMethodValue: payoutMethodValue,
      amountPaise: totalAmountPaise,
      formattedAmount: formattedAmount,
      payeeName: payeeName,
      referenceCode: referenceCode,
    );
  }
}

/// Editable member row used in the Subscription Create/Edit form.
@immutable
class DraftRecurringMember {
  const new({
    required this.localKey,
    required this.displayName,
    this.id,
    this.userId,
    this.phoneNumber,
    this.shareValue = 1,
    this.isHost = false,
  });

  final String localKey;
  final String? id;
  final String? userId;
  final String displayName;
  final String? phoneNumber;
  final int shareValue;
  final bool isHost;

  DraftRecurringMember copyWith({
    String? id,
    String? userId,
    String? displayName,
    String? phoneNumber,
    int? shareValue,
  }) {
    return DraftRecurringMember(
      localKey: localKey,
      id: id ?? this.id,
      userId: userId ?? this.userId,
      displayName: displayName ?? this.displayName,
      phoneNumber: phoneNumber ?? this.phoneNumber,
      shareValue: shareValue ?? this.shareValue,
      isHost: isHost,
    );
  }

  Map<String, dynamic> toApiJson(SubscriptionSplitRule rule) {
    return <String, dynamic>{
      if (id != null) 'id': id,
      if (userId != null) 'user_id': userId,
      'display_name': displayName,
      if (phoneNumber != null && phoneNumber!.trim().isNotEmpty)
        'phone_number': phoneNumber!.trim(),
      'rule': rule.toApiString(),
      'share_value': rule == SubscriptionSplitRule.equal ? 1 : shareValue,
      'is_host': isHost,
    };
  }
}

/// Preview metadata returned before joining a recurring subscription via invite.
@immutable
class SubscriptionInvitePreviewModel {
  const new({
    required this.templateId,
    required this.title,
    required this.iconKey,
    required this.mode,
    required this.cadence,
    required this.hostDisplayName,
    required this.memberCount,
    this.defaultAmountPaise,
    this.alreadyMember = false,
  });

  factory fromJson(Map<String, dynamic> json) {
    return SubscriptionInvitePreviewModel(
      templateId: json['template_id'] as String,
      title: json['title'] as String? ?? 'Subscription',
      iconKey: json['icon_key'] as String? ?? 'subscription',
      mode: SubscriptionAmountMode.fromString(
        json['mode'] as String? ?? 'fixed',
      ),
      cadence: SubscriptionCadence.fromString(
        json['cadence'] as String? ?? 'monthly',
      ),
      defaultAmountPaise: json['default_amount_paise'] as int?,
      hostDisplayName: json['host_display_name'] as String? ?? 'Host',
      memberCount: json['member_count'] as int? ?? 1,
      alreadyMember: json['already_member'] as bool? ?? false,
    );
  }

  final String templateId;
  final String title;
  final String iconKey;
  final SubscriptionAmountMode mode;
  final SubscriptionCadence cadence;
  final int? defaultAmountPaise;
  final String hostDisplayName;
  final int memberCount;
  final bool alreadyMember;
}
