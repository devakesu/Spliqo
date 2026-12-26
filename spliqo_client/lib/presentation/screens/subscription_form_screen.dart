import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/core/utils/paise_parser.dart';
import 'package:spliqo/domain/models/payment_intent.dart';
import 'package:spliqo/domain/models/subscription_models.dart';
import 'package:spliqo/domain/subscriptions/subscription_calculator.dart';
import 'package:spliqo/presentation/widgets/amount_calculator_field.dart';
import 'package:spliqo/presentation/widgets/contact_picker_sheet.dart';
import 'package:spliqo/presentation/widgets/participant_avatar.dart';
import 'package:spliqo/presentation/widgets/select_payout_method_sheet.dart';
import 'package:spliqo/presentation/widgets/spliqo_dialog.dart';
import 'package:spliqo/presentation/widgets/spliqo_tab_header.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';
import 'package:spliqo/presentation/widgets/subscription_invite_sheet.dart';
import 'package:spliqo/presentation/widgets/subscription_ui_kit.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/payout_profile_provider.dart';
import 'package:spliqo/state/subscription_providers.dart';
import 'package:spliqo/state/subscription_realtime.dart';
import 'package:uuid/uuid.dart';

const List<String> _kIconPickerKeys = [
  'streaming',
  'music',
  'wifi',
  'rent',
  'electricity',
  'water',
  'gas',
  'cloud',
  'gym',
  'subscription',
];

enum _SubDraftStatusState { unsaved, saving, saved, error }

IconData _cadenceIcon(SubscriptionCadence cadence) => switch (cadence) {
  SubscriptionCadence.monthly => Icons.calendar_view_month_rounded,
  SubscriptionCadence.bimonthly => Icons.event_repeat_rounded,
  SubscriptionCadence.quarterly => Icons.date_range_rounded,
  SubscriptionCadence.yearly => Icons.calendar_today_rounded,
};

String _cadenceShortLabel(SubscriptionCadence cadence) => switch (cadence) {
  SubscriptionCadence.monthly => 'Monthly',
  SubscriptionCadence.bimonthly => 'Bi-monthly',
  SubscriptionCadence.quarterly => 'Quarterly',
  SubscriptionCadence.yearly => 'Yearly',
};

/// Create or edit a Fixed/Variable recurring subscription template, matching
/// the Spliqo Food & Travel card-grouped aesthetic.
class SubscriptionFormScreen extends ConsumerStatefulWidget {
  const new({this.existingDetail, super.key});

  final TemplateDetailModel? existingDetail;

  @override
  ConsumerState<SubscriptionFormScreen> createState() =>
      _SubscriptionFormScreenState();
}

class _SubscriptionFormScreenState
    extends ConsumerState<SubscriptionFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _amountController = TextEditingController();
  final Map<String, TextEditingController> _memberValueControllers = {};

  SubscriptionAmountMode _mode = SubscriptionAmountMode.fixed;
  SubscriptionCadence _cadence = SubscriptionCadence.monthly;
  SubscriptionSplitRule _splitRule = SubscriptionSplitRule.equal;
  String _iconKey = 'streaming';
  String? _selectedPresetTitle;
  int _billingDay = 1;
  bool _spawnFirstCycleNow = false;
  bool _isSaving = false;
  bool _isAutoSavingDraft = false;
  bool _hasExistingPayout = false;
  bool _payoutError = false;
  String? _draftTemplateId;
  _SubDraftStatusState _draftStatus = _SubDraftStatusState.unsaved;
  Timer? _draftDebounceTimer;
  PayoutMethodType? _payoutType;
  String? _payoutValue;
  final List<DraftRecurringMember> _members = [];
  final Set<String> _removedMemberIds = <String>{};
  final Set<String> _removedMemberNamesLower = <String>{};
  SubscriptionRealtimeWatcher? _realtime;
  String? _realtimeTemplateId;
  bool _pendingRealtimeMerge = false;
  bool _pendingDraftResave = false;

  bool get _isEditing =>
      widget.existingDetail != null && !widget.existingDetail!.template.isDraft;

  bool get _hasPayoutMethod =>
      _hasExistingPayout ||
      (_payoutValue != null && _payoutValue!.trim().isNotEmpty);

  String? get _effectiveTemplateId =>
      widget.existingDetail?.template.id ?? _draftTemplateId;

  @override
  void initState() {
    super.initState();
    final existing = widget.existingDetail;
    if (existing != null) {
      final t = existing.template;
      _draftTemplateId = t.id;
      _hasExistingPayout = t.hasPayoutMethod;
      _draftStatus = _SubDraftStatusState.saved;
      _titleController.text = t.title;
      _iconKey = t.iconKey;
      _mode = t.mode;
      _cadence = t.cadence;
      _splitRule = t.splitRule;
      _billingDay = t.billingDay;
      if (t.defaultAmountPaise != null) {
        _amountController.text = PaiseParser.formatEditablePaise(
          t.defaultAmountPaise!,
        );
      }
      for (final m in existing.activeMembers) {
        _members.add(
          DraftRecurringMember(
            localKey: m.id,
            id: m.id,
            userId: m.userId,
            displayName: m.displayName,
            shareValue: m.shareValue,
            isHost: m.isHost,
          ),
        );
        _ensureMemberController(
          m.id,
          t.splitRule == SubscriptionSplitRule.fixedPaise
              ? PaiseParser.formatEditablePaise(m.shareValue)
              : m.shareValue.toString(),
        );
      }
    } else {
      final user = ref.read(authNotifierProvider).user;
      final hostName = user?.displayName.trim().isNotEmpty == true
          ? user!.displayName.trim()
          : 'You (Host)';
      final localKey = 'host-${const Uuid().v4()}';
      _members.add(
        DraftRecurringMember(
          localKey: localKey,
          userId: user?.id,
          displayName: hostName,
          isHost: true,
        ),
      );
      _ensureMemberController(localKey, '1');
    }
    if (_effectiveTemplateId != null) {
      _attachRealtime(_effectiveTemplateId!);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_autoSelectSavedPayout());
      }
    });
  }

  Future<void> _autoSelectSavedPayout() async {
    if (_hasPayoutMethod) {
      return;
    }
    final current = ref.read(payoutProfileProvider);
    var profile = current.profile;
    if (profile == null && !current.isLoading) {
      profile = await ref.read(payoutProfileProvider.notifier).loadProfile();
    }
    if (!mounted || profile == null || _hasPayoutMethod) {
      return;
    }
    final firstUpi = profile.upiIds
        .map((u) => u.trim())
        .firstWhere((u) => u.isNotEmpty, orElse: () => '');
    if (firstUpi.isNotEmpty) {
      setState(() {
        _payoutType = PayoutMethodType.upiId;
        _payoutValue = firstUpi.toLowerCase();
        _payoutError = false;
      });
      return;
    }
    final mobile = profile.tenDigitMobile.trim();
    if (mobile.isNotEmpty) {
      setState(() {
        _payoutType = PayoutMethodType.upiPhone;
        _payoutValue = mobile;
        _payoutError = false;
      });
    }
  }

  @override
  void dispose() {
    _realtime?.dispose();
    _draftDebounceTimer?.cancel();
    _titleController.dispose();
    _amountController.dispose();
    for (final c in _memberValueControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _ensureMemberController(String key, String initial) {
    return _memberValueControllers.putIfAbsent(
      key,
      () => TextEditingController(text: initial),
    );
  }

  int? get _parsedAmountPaise {
    if (_mode == SubscriptionAmountMode.variable) {
      return null;
    }
    return PaiseParser.parseRupeesToPaise(_amountController.text);
  }

  Map<String, int> _computePreviewShares() {
    final total = _parsedAmountPaise;
    if (total == null || total < 1 || _members.isEmpty) {
      return const <String, int>{};
    }
    final values = <String, int>{};
    for (final m in _members) {
      if (_splitRule == SubscriptionSplitRule.equal) {
        values[m.localKey] = 1;
      } else if (_splitRule == SubscriptionSplitRule.weight) {
        values[m.localKey] = m.shareValue > 0 ? m.shareValue : 1;
      } else {
        values[m.localKey] = m.shareValue;
      }
    }
    if (_splitRule == SubscriptionSplitRule.fixedPaise) {
      final sum = values.values.fold<int>(0, (s, v) => s + v);
      if (sum != total || values.values.any((v) => v < 0)) {
        return const <String, int>{};
      }
    }
    return calculateSubscriptionSplit(
      totalPaise: total,
      splitRule: _splitRule,
      memberValues: values,
    );
  }

  void _scheduleDraftSave({bool immediate = false}) {
    if (_isEditing) {
      return;
    }
    _draftDebounceTimer?.cancel();
    if (_titleController.text.trim().isEmpty) {
      if (_draftStatus != _SubDraftStatusState.unsaved) {
        setState(() => _draftStatus = _SubDraftStatusState.unsaved);
      }
      return;
    }
    if (_draftStatus != _SubDraftStatusState.saving) {
      setState(() => _draftStatus = _SubDraftStatusState.unsaved);
    }
    if (immediate) {
      if (_isAutoSavingDraft) {
        _pendingDraftResave = true;
        return;
      }
      unawaited(_persistDraft());
    } else {
      _draftDebounceTimer = Timer(const Duration(milliseconds: 700), () {
        if (_isAutoSavingDraft) {
          _pendingDraftResave = true;
          return;
        }
        unawaited(_persistDraft());
      });
    }
  }

  Future<String?> _persistDraft() async {
    final title = _titleController.text.trim();
    if (title.isEmpty || _isAutoSavingDraft || _isSaving) {
      return _effectiveTemplateId;
    }
    setState(() {
      _isAutoSavingDraft = true;
      _draftStatus = _SubDraftStatusState.saving;
    });
    try {
      final repo = ref.read(subscriptionRepositoryProvider);
      final total = _parsedAmountPaise;
      final existingId = _effectiveTemplateId;
      final TemplateDetailModel saved;
      final removedIdsSnapshot = _removedMemberIds.toList();
      if (existingId == null) {
        saved = await repo.createTemplate(
          title: title,
          iconKey: _iconKey,
          mode: _mode,
          splitRule: _splitRule,
          defaultAmountPaise: total,
          cadence: _cadence,
          billingDay: _billingDay,
          isDraft: true,
          members: _members,
          payoutMethodType: _payoutType,
          payoutMethodValue: _payoutValue,
          idempotencyKey: const Uuid().v4(),
        );
      } else {
        saved = await repo.updateTemplate(
          templateId: existingId,
          title: title,
          iconKey: _iconKey,
          splitRule: _splitRule,
          defaultAmountPaise: total,
          cadence: _cadence,
          billingDay: _billingDay,
          isDraft: true,
          members: _members,
          removedMemberIds: removedIdsSnapshot,
          payoutMethodType: _payoutType,
          payoutMethodValue: _payoutValue,
        );
      }
      if (!mounted) {
        return saved.template.id;
      }
      final joinedNames = <String>[];
      setState(() {
        _draftTemplateId = saved.template.id;
        _hasExistingPayout = saved.template.hasPayoutMethod || _hasPayoutMethod;
        _removedMemberIds.removeAll(removedIdsSnapshot);
        joinedNames.addAll(_syncMemberIdsFromServer(saved.activeMembers));
        _draftStatus = _SubDraftStatusState.saved;
        _isAutoSavingDraft = false;
      });
      _attachRealtime(saved.template.id);
      if (joinedNames.isNotEmpty) {
        SpliqoToast.info(
          context,
          '${joinedNames.join(', ')} joined this subscription!',
        );
      }
      if (_pendingDraftResave) {
        _pendingDraftResave = false;
        _scheduleDraftSave(immediate: true);
      } else if (_pendingRealtimeMerge) {
        _pendingRealtimeMerge = false;
        _realtime?.scheduleRefresh(immediate: true);
      }
      ref.invalidate(subscriptionsHubProvider);
      return saved.template.id;
    } on Object {
      if (!mounted) {
        return null;
      }
      setState(() {
        _draftStatus = _SubDraftStatusState.error;
        _isAutoSavingDraft = false;
      });
      return null;
    }
  }

  void _attachRealtime(String templateId) {
    if (_realtimeTemplateId == templateId && _realtime != null) {
      return;
    }
    _realtime?.dispose();
    _realtimeTemplateId = templateId;
    _realtime = SubscriptionRealtimeWatcher(
      client: tryReadSupabaseClient(ref),
      channelName: 'sub_form_$templateId',
      templateId: templateId,
      onRefresh: () async {
        if (!mounted) {
          return;
        }
        if (_isSaving || _isAutoSavingDraft) {
          _pendingRealtimeMerge = true;
          return;
        }
        final latest = await ref
            .read(subscriptionRepositoryProvider)
            .fetchTemplateDetail(templateId);
        if (!mounted || _isSaving || _isAutoSavingDraft) {
          _pendingRealtimeMerge = true;
          return;
        }
        final joined = <String>[];
        setState(() {
          joined.addAll(_syncMemberIdsFromServer(latest.activeMembers));
          _hasExistingPayout =
              _hasExistingPayout || latest.template.hasPayoutMethod;
        });
        if (joined.isNotEmpty) {
          SpliqoToast.info(
            context,
            '${joined.join(', ')} joined this subscription!',
          );
        }
      },
    )..start();
  }

  List<String> _syncMemberIdsFromServer(
    List<RecurringMemberModel> serverMembers,
  ) {
    final usedServerIds = <String>{};
    final newlyJoinedNames = <String>[];
    for (var i = 0; i < _members.length; i++) {
      final local = _members[i];
      if (local.id != null && serverMembers.any((sm) => sm.id == local.id)) {
        usedServerIds.add(local.id!);
        continue;
      }
      RecurringMemberModel? match;
      if (local.isHost) {
        match = serverMembers.cast<RecurringMemberModel?>().firstWhere(
          (sm) => sm != null && sm.isHost && !usedServerIds.contains(sm.id),
          orElse: () => null,
        );
      }
      match ??= local.userId != null
          ? serverMembers.cast<RecurringMemberModel?>().firstWhere(
              (sm) =>
                  sm != null &&
                  sm.userId == local.userId &&
                  !usedServerIds.contains(sm.id),
              orElse: () => null,
            )
          : null;
      match ??= serverMembers.cast<RecurringMemberModel?>().firstWhere(
        (sm) =>
            sm != null &&
            !usedServerIds.contains(sm.id) &&
            sm.displayName.trim().toLowerCase() ==
                local.displayName.trim().toLowerCase(),
        orElse: () => null,
      );
      if (match != null) {
        usedServerIds.add(match.id);
        _members[i] = local.copyWith(id: match.id, userId: match.userId);
      }
    }

    // Preserve members who joined concurrently (e.g. via QR/invite link) while
    // the host had the form open, without resurrecting members just removed.
    for (final sm in serverMembers) {
      final nameLower = sm.displayName.trim().toLowerCase();
      if (usedServerIds.contains(sm.id) ||
          _removedMemberIds.contains(sm.id) ||
          _removedMemberNamesLower.contains(nameLower)) {
        continue;
      }
      if (sm.isHost && _members.any((m) => m.isHost)) {
        continue;
      }
      if (sm.userId != null && _members.any((m) => m.userId == sm.userId)) {
        continue;
      }
      _members.add(
        DraftRecurringMember(
          localKey: sm.id,
          id: sm.id,
          userId: sm.userId,
          displayName: sm.displayName,
          shareValue: sm.shareValue,
          isHost: sm.isHost,
        ),
      );
      _ensureMemberController(
        sm.id,
        _splitRule == SubscriptionSplitRule.fixedPaise
            ? PaiseParser.formatEditablePaise(sm.shareValue)
            : sm.shareValue.toString(),
      );
      newlyJoinedNames.add(sm.displayName);
    }
    return newlyJoinedNames;
  }

  Future<void> _openQrInvite() async {
    var templateId = _effectiveTemplateId;
    if (templateId == null) {
      if (_titleController.text.trim().isEmpty) {
        SpliqoToast.info(
          context,
          'Enter a subscription name first to generate an invite QR.',
        );
        return;
      }
      templateId = await _persistDraft();
      if (templateId == null || !mounted) {
        return;
      }
    }
    final user = ref.read(authNotifierProvider).user;
    final hostName = user?.displayName.trim().isNotEmpty == true
        ? user!.displayName.trim()
        : 'Host';
    await SubscriptionInviteSheet.show(
      context,
      templateId: templateId,
      title: _titleController.text.trim().isEmpty
          ? 'Subscription'
          : _titleController.text.trim(),
      hostName: hostName,
      memberCount: _members.length,
    );
  }

  void _applyPreset(SubscriptionPreset preset) {
    unawaited(HapticFeedbackService.selection());
    setState(() {
      _selectedPresetTitle = preset.title;
      _titleController.text = preset.title;
      _iconKey = preset.iconKey;
      _mode = preset.mode;
      _cadence = preset.defaultCadence;
      _splitRule = SubscriptionSplitRule.equal;
    });
    _scheduleDraftSave();
  }

  Future<void> _pickBillingDay() async {
    unawaited(HapticFeedbackService.selection());
    final colors = AppSemanticColors.of(context);
    final theme = Theme.of(context);
    final picked = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
      ),
      builder: (sheetCtx) {
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.sm,
              AppSpacing.md,
              AppSpacing.lg,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: colors.borderStrong,
                      borderRadius: AppRadius.roundedFull,
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Row(
                  children: [
                    Icon(
                      Icons.calendar_month_rounded,
                      color: colors.infoFg,
                      size: 20,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        'Pick Billing Day',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: colors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  AppStrings.subscriptionsMonthEndNote,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 7,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                  ),
                  itemCount: 31,
                  itemBuilder: (_, idx) {
                    final day = idx + 1;
                    final selected = day == _billingDay;
                    return Material(
                      color: selected
                          ? colors.actionInfoBg
                          : colors.surfaceVariant,
                      borderRadius: AppRadius.roundedSm,
                      child: InkWell(
                        onTap: () => Navigator.of(sheetCtx).pop(day),
                        borderRadius: AppRadius.roundedSm,
                        child: Center(
                          child: Text(
                            '$day',
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: selected
                                  ? AppColors.white
                                  : colors.textPrimary,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
    if (picked != null && mounted) {
      setState(() => _billingDay = picked);
      _scheduleDraftSave();
    }
  }

  Future<void> _pickContacts() async {
    final picked = await ContactPickerSheet.show(
      context,
      existingNamesLower: {
        for (final m in _members) m.displayName.toLowerCase(),
      },
      maxAddCount: (30 - _members.length).clamp(0, 30),
      title: 'Add Members',
      subtitle: 'Matches Spliqo users or saves them for this subscription.',
      emptyActionLabel: 'Select Members',
      manualSubmitLabel: 'Add Member',
    );
    if (picked == null || picked.isEmpty || !mounted) {
      return;
    }
    setState(() {
      for (final c in picked) {
        _removedMemberNamesLower.remove(c.displayName.trim().toLowerCase());
        final key = 'm-${const Uuid().v4()}';
        _members.add(
          DraftRecurringMember(
            localKey: key,
            displayName: c.displayName,
            phoneNumber: c.phoneNumber,
          ),
        );
        _ensureMemberController(
          key,
          _splitRule == SubscriptionSplitRule.fixedPaise ? '0.00' : '1',
        );
      }
    });
    _scheduleDraftSave();
  }

  Future<void> _choosePayoutMethod() async {
    await SelectPayoutMethodSheet.show(
      context,
      title: 'Payout UPI',
      subtitle: 'Choose the UPI ID or mobile number shown on every cycle.',
      confirmLabel: 'Save UPI',
      submittingLabel: 'Saving…',
      confirmIcon: Icons.check_circle_rounded,
      autoSelectOnTap: true,
      onConfirm: ({required type, required value}) async {
        if (mounted) {
          setState(() {
            _payoutType = type;
            _payoutValue = value;
            _payoutError = false;
          });
          _scheduleDraftSave();
        }
      },
    );
  }

  Future<void> _confirmAndDeleteDraft() async {
    _draftDebounceTimer?.cancel();
    if (_isSaving) {
      return;
    }
    final colors = AppSemanticColors.of(context);
    final confirmed = await showSpliqoDialog<bool>(
      context: context,
      builder: (dialogCtx) => SpliqoDialog(
        title: 'Delete draft?',
        icon: Icons.delete_outline_rounded,
        iconColor: colors.errorFg,
        iconBgColor: colors.errorSoftBg,
        iconBorderColor: colors.errorBorder,
        content: const Text(
          'Discard this subscription draft? This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: colors.actionErrorBg,
              foregroundColor: AppColors.white,
            ),
            child: const Text('Delete Draft'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    final existingId = _effectiveTemplateId;
    if (existingId != null) {
      setState(() => _isSaving = true);
      try {
        await ref
            .read(subscriptionRepositoryProvider)
            .deleteDraftTemplate(templateId: existingId);
        if (!mounted) {
          return;
        }
        ref.invalidate(subscriptionsHubProvider);
        SpliqoToast.success(context, 'Draft deleted.');
      } on Object {
        if (mounted) {
          setState(() => _isSaving = false);
          SpliqoToast.error(context, 'Could not delete draft. Try again.');
        }
        return;
      }
    }
    if (!mounted) {
      return;
    }
    final router = GoRouter.maybeOf(context);
    if (router != null && router.canPop()) {
      router.pop(true);
    } else if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop(true);
    }
  }

  Future<void> _save() async {
    _draftDebounceTimer?.cancel();
    if (_isSaving || !(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    final total = _parsedAmountPaise;
    if (_mode == SubscriptionAmountMode.fixed && (total == null || total < 1)) {
      SpliqoToast.error(context, 'Enter a valid recurring amount.');
      return;
    }
    if (!_hasPayoutMethod) {
      setState(() => _payoutError = true);
      SpliqoToast.error(
        context,
        'Select a payout UPI method before activating.',
      );
      return;
    }
    if (_splitRule == SubscriptionSplitRule.fixedPaise && total != null) {
      final sum = _members.fold<int>(0, (s, m) => s + m.shareValue);
      if (sum != total) {
        SpliqoToast.error(
          context,
          'Exact member shares must add up to ${CurrencyFormatter.formatPaise(total)}.',
        );
        return;
      }
    }

    setState(() {
      _isSaving = true;
      _draftStatus = _SubDraftStatusState.saving;
    });
    try {
      final repo = ref.read(subscriptionRepositoryProvider);
      final existingId = _effectiveTemplateId;
      if (existingId != null) {
        final removedIdsSnapshot = _removedMemberIds.toList();
        await repo.updateTemplate(
          templateId: existingId,
          title: _titleController.text.trim(),
          iconKey: _iconKey,
          splitRule: _splitRule,
          defaultAmountPaise: total,
          cadence: _cadence,
          billingDay: _billingDay,
          isDraft: false,
          isActive: true,
          spawnFirstCycleNow: _spawnFirstCycleNow,
          members: _members,
          removedMemberIds: removedIdsSnapshot,
          payoutMethodType: _payoutType,
          payoutMethodValue: _payoutValue,
        );
        _removedMemberIds.removeAll(removedIdsSnapshot);
      } else {
        await repo.createTemplate(
          title: _titleController.text.trim(),
          iconKey: _iconKey,
          mode: _mode,
          splitRule: _splitRule,
          defaultAmountPaise: total,
          cadence: _cadence,
          billingDay: _billingDay,
          spawnFirstCycleNow: _spawnFirstCycleNow,
          members: _members,
          payoutMethodType: _payoutType,
          payoutMethodValue: _payoutValue,
          idempotencyKey: const Uuid().v4(),
        );
      }
      if (!mounted) {
        return;
      }
      ref.invalidate(subscriptionsHubProvider);
      if (existingId != null) {
        ref.invalidate(subscriptionTemplateDetailProvider(existingId));
      }
      SpliqoToast.success(
        context,
        _isEditing ? 'Subscription updated.' : 'Subscription created.',
      );
      if (GoRouter.maybeOf(context) != null) {
        context.pop(true);
      } else {
        Navigator.of(context).pop(true);
      }
    } on Object {
      if (mounted) {
        setState(() => _draftStatus = _SubDraftStatusState.error);
        SpliqoToast.error(
          context,
          'Could not save subscription. Check inputs.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final previews = _computePreviewShares();
    final activePalette = subscriptionPaletteForKey(colors, _iconKey);
    final isFixed = _mode == SubscriptionAmountMode.fixed;

    return Scaffold(
      backgroundColor: colors.canvas,
      appBar: SpliqoTabHeader(
        title: _isEditing
            ? 'Edit Subscription'
            : AppStrings.subscriptionsNewCTA,
        subtitle: isFixed
            ? 'Auto-split every cycle'
            : 'Scan or enter each bill',
        trailing: _SubscriptionDraftStatusPill(
          state: _draftStatus,
          onRetry: _draftStatus == _SubDraftStatusState.error
              ? () => _scheduleDraftSave(immediate: true)
              : null,
        ),
      ),
      bottomNavigationBar: SubscriptionStickyBottomBar(
        statusIcon: Icons.groups_rounded,
        statusColor: colors.primaryFg,
        statusText:
            '${_members.length} ${_members.length == 1 ? 'member' : 'members'} · ${_splitRule.label}',
        amountPaise: isFixed ? (_parsedAmountPaise ?? 0) : null,
        trailingBadgeText: isFixed ? null : 'Bill-based',
        buttonLabel: _isEditing ? 'Save Changes' : 'Create Subscription',
        buttonIcon: _isEditing
            ? Icons.check_circle_outline_rounded
            : Icons.autorenew_rounded,
        isBusy: _isSaving,
        onPressed: () => unawaited(_save()),
        onDelete: _isEditing ? null : () => unawaited(_confirmAndDeleteDraft()),
      ),
      body: Form(
        key: _formKey,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: AppLayout.maxContentWidth,
            ),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(
                AppLayout.pageHorizontalPadding,
                AppSpacing.md,
                AppLayout.pageHorizontalPadding,
                AppSpacing.xl,
              ),
              children: [
                if (!_isEditing) ...[
                  SubscriptionSectionCard(
                    icon: Icons.auto_awesome_rounded,
                    iconColor: colors.warningFg,
                    title: 'Quick Presets',
                    child: Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.sm,
                      children: [
                        for (final preset in kSubscriptionPresets)
                          _PresetChipTile(
                            preset: preset,
                            selected: _selectedPresetTitle == preset.title,
                            onTap: () => _applyPreset(preset),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                ],
                SubscriptionSectionCard(
                  icon: Icons.autorenew_rounded,
                  iconColor: activePalette.fg,
                  title: 'Plan Details',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!_isEditing) ...[
                        Row(
                          children: [
                            Expanded(
                              child: SubscriptionModeTile(
                                label: AppStrings.subscriptionsModeFixed,
                                subtitle: 'Auto-finalises',
                                icon: Icons.lock_clock_rounded,
                                selected: isFixed,
                                activeBg: colors.actionPrimaryBg,
                                inactiveBg: colors.primarySoftBg,
                                inactiveBorder: colors.primaryBorder,
                                inactiveFg: colors.primaryFg,
                                onTap: () {
                                  setState(() {
                                    _mode = SubscriptionAmountMode.fixed;
                                  });
                                  _scheduleDraftSave();
                                },
                              ),
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(
                              child: SubscriptionModeTile(
                                label: AppStrings.subscriptionsModeVariable,
                                subtitle: 'Scan / enter bill',
                                icon: Icons.document_scanner_rounded,
                                selected: !isFixed,
                                activeBg: colors.actionInfoBg,
                                inactiveBg: colors.infoSoftBg,
                                inactiveBorder: colors.infoBorder,
                                inactiveFg: colors.infoFg,
                                onTap: () {
                                  setState(() {
                                    _mode = SubscriptionAmountMode.variable;
                                    if (_splitRule ==
                                        SubscriptionSplitRule.fixedPaise) {
                                      _splitRule = SubscriptionSplitRule.equal;
                                    }
                                  });
                                  _scheduleDraftSave();
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.xs + 2),
                        Text(
                          isFixed
                              ? AppStrings.subscriptionsModeFixedHint
                              : AppStrings.subscriptionsModeVariableHint,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.md),
                      ],
                      TextFormField(
                        controller: _titleController,
                        maxLength: 80,
                        onChanged: (_) {
                          if (_selectedPresetTitle != null) {
                            setState(() => _selectedPresetTitle = null);
                          }
                          _scheduleDraftSave();
                        },
                        decoration: InputDecoration(
                          labelText: 'Subscription name',
                          hintText: 'e.g. Netflix 4K or Flat Rent',
                          counterText: '',
                          filled: true,
                          fillColor: colors.inputFill,
                          prefixIcon: Icon(
                            subscriptionIconForKey(_iconKey),
                            color: activePalette.fg,
                            size: 20,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: AppRadius.roundedMd,
                            borderSide: BorderSide(color: colors.border),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: AppRadius.roundedMd,
                            borderSide: BorderSide(color: colors.border),
                          ),
                        ),
                        validator: (v) => (v == null || v.trim().isEmpty)
                            ? 'Enter a subscription name.'
                            : null,
                      ),
                      const SizedBox(height: AppSpacing.sm + 2),
                      SizedBox(
                        height: 44,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: _kIconPickerKeys.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 8),
                          itemBuilder: (_, idx) {
                            final key = _kIconPickerKeys[idx];
                            final pal = subscriptionPaletteForKey(colors, key);
                            final selected = key == _iconKey;
                            return Semantics(
                              button: true,
                              selected: selected,
                              label: key,
                              child: Material(
                                color: selected ? pal.solidBg : pal.softBg,
                                borderRadius: AppRadius.roundedMd,
                                child: InkWell(
                                  onTap: () {
                                    unawaited(
                                      HapticFeedbackService.selection(),
                                    );
                                    setState(() => _iconKey = key);
                                    _scheduleDraftSave();
                                  },
                                  borderRadius: AppRadius.roundedMd,
                                  child: Container(
                                    width: 44,
                                    height: 44,
                                    decoration: BoxDecoration(
                                      borderRadius: AppRadius.roundedMd,
                                      border: Border.all(
                                        color: selected
                                            ? pal.solidBg
                                            : pal.border,
                                        width: selected ? 1.5 : 1,
                                      ),
                                    ),
                                    child: Icon(
                                      subscriptionIconForKey(key),
                                      size: 20,
                                      color: selected
                                          ? AppColors.white
                                          : pal.fg,
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      if (isFixed) ...[
                        const SizedBox(height: AppSpacing.md),
                        AmountCalculatorField(
                          controller: _amountController,
                          calculatorTitle: 'Recurring Amount',
                          calculatorIcon: Icons.currency_rupee_rounded,
                          calculatorIconColor: colors.primaryFg,
                          allowZero: false,
                          allowEmpty: false,
                          decoration: InputDecoration(
                            labelText: 'Amount per cycle (₹)',
                            hintText: '649.00',
                            filled: true,
                            fillColor: colors.inputFill,
                            prefixIcon: Icon(
                              Icons.currency_rupee_rounded,
                              color: colors.primaryFg,
                              size: 19,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: AppRadius.roundedMd,
                              borderSide: BorderSide(color: colors.border),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: AppRadius.roundedMd,
                              borderSide: BorderSide(color: colors.border),
                            ),
                          ),
                          onChanged: (_) {
                            setState(() {});
                            _scheduleDraftSave();
                          },
                          validator: (v) {
                            final p = PaiseParser.parseRupeesToPaise(v ?? '');
                            if (p == null || p < 1) {
                              return 'Enter a valid amount.';
                            }
                            return null;
                          },
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                SubscriptionSectionCard(
                  icon: Icons.calendar_month_rounded,
                  iconColor: colors.infoFg,
                  title: 'Billing Schedule',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          for (var i = 0; i < 2; i++) ...[
                            Expanded(
                              child: SubscriptionModeTile(
                                label: _cadenceShortLabel(
                                  SubscriptionCadence.values[i],
                                ),
                                icon: _cadenceIcon(
                                  SubscriptionCadence.values[i],
                                ),
                                selected:
                                    _cadence == SubscriptionCadence.values[i],
                                activeBg: colors.actionInfoBg,
                                inactiveBg: colors.infoSoftBg,
                                inactiveBorder: colors.infoBorder,
                                inactiveFg: colors.infoFg,
                                minHeight: 52,
                                onTap: () {
                                  setState(
                                    () => _cadence =
                                        SubscriptionCadence.values[i],
                                  );
                                  _scheduleDraftSave();
                                },
                              ),
                            ),
                            if (i == 0) const SizedBox(width: AppSpacing.sm),
                          ],
                        ],
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      Row(
                        children: [
                          for (var i = 2; i < 4; i++) ...[
                            Expanded(
                              child: SubscriptionModeTile(
                                label: _cadenceShortLabel(
                                  SubscriptionCadence.values[i],
                                ),
                                icon: _cadenceIcon(
                                  SubscriptionCadence.values[i],
                                ),
                                selected:
                                    _cadence == SubscriptionCadence.values[i],
                                activeBg: colors.actionInfoBg,
                                inactiveBg: colors.infoSoftBg,
                                inactiveBorder: colors.infoBorder,
                                inactiveFg: colors.infoFg,
                                minHeight: 52,
                                onTap: () {
                                  setState(
                                    () => _cadence =
                                        SubscriptionCadence.values[i],
                                  );
                                  _scheduleDraftSave();
                                },
                              ),
                            ),
                            if (i == 2) const SizedBox(width: AppSpacing.sm),
                          ],
                        ],
                      ),
                      const SizedBox(height: AppSpacing.md),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.sm + 4,
                          vertical: AppSpacing.sm,
                        ),
                        decoration: BoxDecoration(
                          color: colors.surfaceVariant,
                          borderRadius: AppRadius.roundedMd,
                          border: Border.all(color: colors.border),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: colors.infoSoftBg,
                                borderRadius: AppRadius.roundedSm,
                              ),
                              child: Icon(
                                Icons.today_rounded,
                                color: colors.infoFg,
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: AppSpacing.sm + 2),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Billing day of month',
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      color: colors.textPrimary,
                                    ),
                                  ),
                                  Text(
                                    AppStrings.subscriptionsMonthEndNote,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: colors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            FilledButton.tonalIcon(
                              onPressed: () => unawaited(_pickBillingDay()),
                              style: FilledButton.styleFrom(
                                backgroundColor: colors.infoSoftBg,
                                foregroundColor: colors.infoFg,
                                minimumSize: const Size(0, 40),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: AppRadius.roundedSm,
                                  side: BorderSide(color: colors.infoBorder),
                                ),
                              ),
                              icon: const Icon(
                                Icons.keyboard_arrow_down_rounded,
                                size: 18,
                              ),
                              label: Text(
                                'Day $_billingDay',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (!_isEditing) ...[
                        const SizedBox(height: AppSpacing.sm),
                        Material(
                          color: _spawnFirstCycleNow
                              ? colors.primarySoftBg
                              : colors.surfaceVariant,
                          shape: RoundedRectangleBorder(
                            borderRadius: AppRadius.roundedMd,
                            side: BorderSide(
                              color: _spawnFirstCycleNow
                                  ? colors.primaryBorder
                                  : colors.border,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: SwitchListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.sm + 4,
                            ),
                            secondary: Icon(
                              Icons.bolt_rounded,
                              color: _spawnFirstCycleNow
                                  ? colors.primaryFg
                                  : colors.textMuted,
                            ),
                            title: const Text(
                              'Start first cycle right now',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                              ),
                            ),
                            subtitle: const Text(
                              'Creates the current cycle immediately instead of waiting.',
                              style: TextStyle(fontSize: 12),
                            ),
                            value: _spawnFirstCycleNow,
                            onChanged: (v) =>
                                setState(() => _spawnFirstCycleNow = v),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                SubscriptionSectionCard(
                  icon: Icons.groups_rounded,
                  iconColor: colors.primaryFg,
                  title: 'Members (${_members.length})',
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton.icon(
                        onPressed: () => unawaited(_openQrInvite()),
                        style: TextButton.styleFrom(
                          foregroundColor: colors.primaryFg,
                          minimumSize: const Size(0, 40),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                        label: const Text(
                          'QR',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () => unawaited(_pickContacts()),
                        style: TextButton.styleFrom(
                          foregroundColor: colors.infoFg,
                          minimumSize: const Size(0, 40),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        icon: const Icon(
                          Icons.person_add_alt_1_rounded,
                          size: 18,
                        ),
                        label: const Text(
                          'Contacts',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: SubscriptionModeTile(
                              label: 'Equal',
                              icon: Icons.balance_rounded,
                              selected:
                                  _splitRule == SubscriptionSplitRule.equal,
                              activeBg: colors.actionPrimaryBg,
                              inactiveBg: colors.primarySoftBg,
                              inactiveBorder: colors.primaryBorder,
                              inactiveFg: colors.primaryFg,
                              onTap: () {
                                setState(
                                  () =>
                                      _splitRule = SubscriptionSplitRule.equal,
                                );
                                _scheduleDraftSave();
                              },
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          Expanded(
                            child: SubscriptionModeTile(
                              label: 'Weights',
                              icon: Icons.pie_chart_outline_rounded,
                              selected:
                                  _splitRule == SubscriptionSplitRule.weight,
                              activeBg: colors.actionInfoBg,
                              inactiveBg: colors.infoSoftBg,
                              inactiveBorder: colors.infoBorder,
                              inactiveFg: colors.infoFg,
                              onTap: () {
                                setState(
                                  () =>
                                      _splitRule = SubscriptionSplitRule.weight,
                                );
                                _scheduleDraftSave();
                              },
                            ),
                          ),
                          if (isFixed) ...[
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(
                              child: SubscriptionModeTile(
                                label: 'Exact ₹',
                                icon: Icons.currency_rupee_rounded,
                                selected:
                                    _splitRule ==
                                    SubscriptionSplitRule.fixedPaise,
                                activeBg: colors.actionSecondaryBg,
                                inactiveBg: colors.secondarySoftBg,
                                inactiveBorder: colors.secondaryBorder,
                                inactiveFg: colors.secondaryFg,
                                onTap: () {
                                  setState(
                                    () => _splitRule =
                                        SubscriptionSplitRule.fixedPaise,
                                  );
                                  _scheduleDraftSave();
                                },
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (_isEditing) ...[
                        const SizedBox(height: AppSpacing.xs + 2),
                        Text(
                          AppStrings.subscriptionsSoftChurnNote,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.textMuted,
                          ),
                        ),
                      ],
                      const SizedBox(height: AppSpacing.sm + 2),
                      for (var i = 0; i < _members.length; i++) ...[
                        _buildMemberRow(
                          i,
                          _members[i],
                          previews[_members[i].localKey],
                        ),
                        if (i < _members.length - 1)
                          const SizedBox(height: AppSpacing.xs + 2),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                SubscriptionSectionCard(
                  icon: Icons.account_balance_wallet_rounded,
                  iconColor: _payoutError ? colors.errorFg : colors.tealFg,
                  title: 'Payout UPI',
                  trailing: SubscriptionStatusPill(
                    label: _hasPayoutMethod ? 'Selected' : 'Required',
                    bg: _hasPayoutMethod
                        ? colors.successBadgeBg
                        : (_payoutError
                              ? colors.errorSoftBg
                              : colors.warningBadgeBg),
                    fg: _hasPayoutMethod
                        ? colors.successFg
                        : (_payoutError ? colors.errorFg : colors.warningFg),
                    icon: _hasPayoutMethod
                        ? Icons.check_circle_rounded
                        : Icons.priority_high_rounded,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Material(
                        color: _payoutValue == null
                            ? (_payoutError
                                  ? colors.errorSoftBg
                                  : colors.surfaceVariant)
                            : colors.tealSoftBg,
                        borderRadius: AppRadius.roundedMd,
                        child: InkWell(
                          onTap: () => unawaited(_choosePayoutMethod()),
                          borderRadius: AppRadius.roundedMd,
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 56),
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.sm + 4,
                              vertical: AppSpacing.sm,
                            ),
                            decoration: BoxDecoration(
                              borderRadius: AppRadius.roundedMd,
                              border: Border.all(
                                color: _payoutError
                                    ? colors.errorBorder
                                    : (_payoutValue == null
                                          ? colors.border
                                          : colors.tealBorder),
                                width: _payoutError ? 1.5 : 1,
                              ),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 38,
                                  height: 38,
                                  decoration: BoxDecoration(
                                    color: _payoutError
                                        ? colors.errorSoftBg
                                        : colors.tealSoftBg,
                                    borderRadius: AppRadius.roundedSm,
                                  ),
                                  child: Icon(
                                    Icons.currency_rupee_rounded,
                                    color: _payoutError
                                        ? colors.errorFg
                                        : colors.tealFg,
                                    size: 20,
                                  ),
                                ),
                                const SizedBox(width: AppSpacing.sm + 2),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        _payoutValue != null
                                            ? _payoutValue!
                                            : (_hasExistingPayout
                                                  ? 'Payout UPI saved'
                                                  : 'Tap to select payout UPI'),
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                              fontWeight: FontWeight.w700,
                                              color: colors.textPrimary,
                                            ),
                                      ),
                                      Text(
                                        _hasPayoutMethod
                                            ? 'Tap to change payout UPI'
                                            : 'Required for members to pay each cycle',
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              color: _payoutError
                                                  ? colors.errorFg
                                                  : colors.textSecondary,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                                Icon(
                                  Icons.chevron_right_rounded,
                                  color: _payoutError
                                      ? colors.errorFg
                                      : colors.tealFg,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (_payoutError) ...[
                        const SizedBox(height: AppSpacing.xs + 2),
                        Text(
                          'Please choose a UPI ID or mobile number.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.errorFg,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMemberRow(
    int index,
    DraftRecurringMember member,
    int? previewPaise,
  ) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final controller = _ensureMemberController(
      member.localKey,
      _splitRule == SubscriptionSplitRule.fixedPaise
          ? PaiseParser.formatEditablePaise(member.shareValue)
          : member.shareValue.toString(),
    );

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm + 4,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: colors.surfaceVariant,
        borderRadius: AppRadius.roundedMd,
        border: Border.all(color: colors.border),
      ),
      child: Row(
        children: [
          ParticipantAvatar(
            seed: member.localKey,
            displayName: member.displayName,
            isHost: member.isHost,
            radius: 17,
          ),
          const SizedBox(width: AppSpacing.sm + 2),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      member.displayName,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colors.textPrimary,
                      ),
                    ),
                    if (member.isHost)
                      SubscriptionStatusPill(
                        label: 'Host',
                        bg: colors.warningSoftBg,
                        fg: colors.warningFg,
                      ),
                  ],
                ),
                if (previewPaise != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    'Share: ${CurrencyFormatter.formatPaise(previewPaise)}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.primaryFg,
                      fontWeight: FontWeight.w800,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (_splitRule == SubscriptionSplitRule.weight)
            SizedBox(
              width: 72,
              child: TextField(
                controller: controller,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Wt',
                  border: OutlineInputBorder(),
                ),
                onChanged: (v) {
                  final parsed = int.tryParse(v) ?? 1;
                  setState(() {
                    final idx = _members.indexWhere(
                      (m) => m.localKey == member.localKey,
                    );
                    if (idx != -1) {
                      _members[idx] = _members[idx].copyWith(
                        shareValue: parsed.clamp(1, 100000),
                      );
                    }
                  });
                  _scheduleDraftSave();
                },
              ),
            )
          else if (_splitRule == SubscriptionSplitRule.fixedPaise)
            SizedBox(
              width: 112,
              child: AmountCalculatorField(
                controller: controller,
                calculatorTitle: '${member.displayName} Share',
                decoration: const InputDecoration(
                  isDense: true,
                  prefixText: '₹',
                  border: OutlineInputBorder(),
                ),
                onChanged: (v) {
                  final p =
                      PaiseParser.parseRupeesToPaise(v, allowZero: true) ?? 0;
                  setState(() {
                    final idx = _members.indexWhere(
                      (m) => m.localKey == member.localKey,
                    );
                    if (idx != -1) {
                      _members[idx] = _members[idx].copyWith(shareValue: p);
                    }
                  });
                  _scheduleDraftSave();
                },
              ),
            ),
          if (!member.isHost)
            IconButton(
              tooltip: 'Remove member',
              onPressed: () {
                final removedCtrl = _memberValueControllers.remove(
                  member.localKey,
                );
                setState(() {
                  if (member.id != null) {
                    _removedMemberIds.add(member.id!);
                  }
                  _removedMemberNamesLower.add(
                    member.displayName.trim().toLowerCase(),
                  );
                  _members.removeWhere((m) => m.localKey == member.localKey);
                });
                if (removedCtrl != null) {
                  WidgetsBinding.instance.addPostFrameCallback(
                    (_) => removedCtrl.dispose(),
                  );
                }
                _scheduleDraftSave();
              },
              style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
              icon: Icon(Icons.close_rounded, color: colors.textMuted),
            ),
        ],
      ),
    );
  }
}

class _SubscriptionDraftStatusPill extends StatelessWidget {
  const new({required this.state, this.onRetry});

  final _SubDraftStatusState state;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = AppSemanticColors.of(context);
    final (bg, fg, icon, label) = switch (state) {
      _SubDraftStatusState.saving => (
        colors.primarySoftBg,
        colors.primaryFg,
        Icons.sync_rounded,
        AppStrings.foodBillSavingPill,
      ),
      _SubDraftStatusState.error => (
        colors.errorSoftBg,
        colors.errorFg,
        Icons.error_outline_rounded,
        AppStrings.foodBillSaveFailedPill,
      ),
      _SubDraftStatusState.saved => (
        colors.successBadgeBg,
        colors.successFg,
        Icons.cloud_done_rounded,
        AppStrings.foodBillDraftSavedPill,
      ),
      _SubDraftStatusState.unsaved => (
        colors.neutralBadgeBg,
        colors.neutralBadgeFg,
        Icons.edit_rounded,
        AppStrings.foodBillUnsavedPill,
      ),
    };

    final pill = SubscriptionStatusPill(
      key: ValueKey('subscription_status_pill_${state.name}'),
      label: label,
      bg: bg,
      fg: fg,
      icon: icon,
    );

    if (onRetry == null) {
      return pill;
    }
    return InkWell(
      onTap: onRetry,
      borderRadius: AppRadius.roundedFull,
      child: pill,
    );
  }
}

class _PresetChipTile extends StatelessWidget {
  const new({
    required this.preset,
    required this.selected,
    required this.onTap,
  });

  final SubscriptionPreset preset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = AppSemanticColors.of(context);
    final pal = subscriptionPaletteForKey(colors, preset.iconKey);
    final fg = selected ? AppColors.white : colors.textPrimary;

    return Semantics(
      button: true,
      selected: selected,
      label: '${preset.title}, ${preset.mode.label}',
      child: Material(
        color: selected ? pal.solidBg : pal.softBg,
        borderRadius: AppRadius.roundedMd,
        child: InkWell(
          onTap: onTap,
          borderRadius: AppRadius.roundedMd,
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              borderRadius: AppRadius.roundedMd,
              border: Border.all(
                color: selected ? pal.solidBg : pal.border,
                width: selected ? 1.5 : 1,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  subscriptionIconForKey(preset.iconKey),
                  size: 16,
                  color: selected ? AppColors.white : pal.fg,
                ),
                const SizedBox(width: 6),
                Text(
                  preset.title,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
