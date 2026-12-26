import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/errors/failures.dart';
import 'package:spliqo/core/router/route_paths.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/core/utils/paise_parser.dart';
import 'package:spliqo/core/utils/receipt_image_service.dart';
import 'package:spliqo/domain/models/payment_intent.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/subscription_models.dart';
import 'package:spliqo/domain/subscriptions/subscription_calculator.dart';
import 'package:spliqo/presentation/screens/settlement_screen.dart';
import 'package:spliqo/presentation/widgets/amount_calculator_field.dart';
import 'package:spliqo/presentation/widgets/participant_avatar.dart';
import 'package:spliqo/presentation/widgets/select_payout_method_sheet.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/presentation/widgets/spliqo_tab_header.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';
import 'package:spliqo/presentation/widgets/subscription_ui_kit.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/payout_profile_provider.dart';
import 'package:spliqo/state/session_providers.dart';
import 'package:spliqo/state/subscription_providers.dart';
import 'package:uuid/uuid.dart';

enum _BillImportSource { scan, photo, pdf }

/// Host screen for entering or scanning a spawned Variable Recurring bill
/// (Electricity, Gas, Water) with optional pro-rata day/weight overrides.
class SubscriptionVariableCycleScreen extends ConsumerStatefulWidget {
  const new({
    required this.sessionId,
    this.captureService = const ReceiptCaptureService(),
    super.key,
  });

  final String sessionId;
  final ReceiptCaptureService captureService;

  @override
  ConsumerState<SubscriptionVariableCycleScreen> createState() =>
      _SubscriptionVariableCycleScreenState();
}

class _SubscriptionVariableCycleScreenState
    extends ConsumerState<SubscriptionVariableCycleScreen> {
  final _amountController = TextEditingController();
  final Map<String, TextEditingController> _weightControllers = {};
  final Map<String, int> _weights = {};
  Map<String, int> _savedTemplateWeights = const <String, int>{};
  SubscriptionSplitRule _templateSplitRule = SubscriptionSplitRule.equal;
  Map<String, String> _billMetadata = const <String, String>{};
  SessionModel? _session;
  List<ParticipantModel> _participants = const <ParticipantModel>[];
  bool _loading = true;
  bool _isScanning = false;
  bool _isFinalizing = false;
  bool _useWeightOverrides = false;
  String? _loadError;
  PayoutMethodType? _payoutType;
  String? _payoutValue;

  @override
  void initState() {
    super.initState();
    unawaited(_loadCycle());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_autoSelectSavedPayout());
      }
    });
  }

  Future<void> _autoSelectSavedPayout() async {
    if (_payoutValue != null) {
      return;
    }
    final current = ref.read(payoutProfileProvider);
    var profile = current.profile;
    if (profile == null && !current.isLoading) {
      profile = await ref.read(payoutProfileProvider.notifier).loadProfile();
    }
    if (!mounted || profile == null || _payoutValue != null) {
      return;
    }
    final firstUpi = profile.upiIds
        .map((u) => u.trim())
        .firstWhere((u) => u.isNotEmpty, orElse: () => '');
    if (firstUpi.isNotEmpty) {
      setState(() {
        _payoutType = PayoutMethodType.upiId;
        _payoutValue = firstUpi.toLowerCase();
      });
      return;
    }
    final mobile = profile.tenDigitMobile.trim();
    if (mobile.isNotEmpty) {
      setState(() {
        _payoutType = PayoutMethodType.upiPhone;
        _payoutValue = mobile;
      });
    }
  }

  @override
  void dispose() {
    _amountController.dispose();
    for (final c in _weightControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadCycle() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final repo = ref.read(sessionRepositoryProvider);
      final session = await repo.fetchSession(widget.sessionId);
      final currentUserId = ref.read(authNotifierProvider).user?.id;
      if (currentUserId == null || session.hostId != currentUserId) {
        if (mounted) {
          setState(() {
            _loading = false;
            _loadError = 'Only the host can enter or edit this bill.';
          });
        }
        return;
      }
      final participants = await repo.fetchParticipants(widget.sessionId);
      TemplateDetailModel? templateDetail;
      final templateId = session.templateId;
      if (templateId != null && templateId.isNotEmpty) {
        try {
          templateDetail = await ref
              .read(subscriptionRepositoryProvider)
              .fetchTemplateDetail(templateId);
        } on Object {
          // Best-effort: fall back to equal preview if template lookup fails.
        }
      }
      if (!mounted) {
        return;
      }
      final splitRule =
          templateDetail?.template.splitRule ?? SubscriptionSplitRule.equal;
      final activeMembers =
          templateDetail?.activeMembers ?? const <RecurringMemberModel>[];
      final savedWeights = <String, int>{};
      for (final controller in _weightControllers.values) {
        controller.dispose();
      }
      _weightControllers.clear();
      _weights.clear();
      for (final p in participants) {
        final matched = _matchTemplateMember(p, activeMembers);
        final resolvedWeight =
            splitRule == SubscriptionSplitRule.weight &&
                matched != null &&
                matched.shareValue > 0
            ? matched.shareValue
            : 1;
        savedWeights[p.id] = resolvedWeight;
        _weights[p.id] = resolvedWeight;
        _weightControllers[p.id] = TextEditingController(
          text: resolvedWeight.toString(),
        );
      }
      setState(() {
        _session = session;
        _participants = participants;
        _templateSplitRule = splitRule;
        _savedTemplateWeights = savedWeights;
        _loading = false;
      });
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() {
        _loading = false;
        _loadError = 'Could not load this variable cycle.';
      });
    }
  }

  Future<_BillImportSource?> _showBillSourceDialog() {
    final disableAnimations =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return showGeneralDialog<_BillImportSource>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close',
      barrierColor: AppColors.scrimDark,
      transitionDuration: disableAnimations
          ? Duration.zero
          : const Duration(milliseconds: 220),
      pageBuilder: (dialogContext, _, _) => const SafeArea(
        child: Center(
          child: Padding(
            padding: EdgeInsets.all(AppSpacing.md),
            child: _BillImportSourceDialog(),
          ),
        ),
      ),
      transitionBuilder: (_, animation, _, child) {
        if (disableAnimations) {
          return child;
        }
        final fade = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        final scale = Tween<double>(begin: 0.94, end: 1).animate(
          CurvedAnimation(parent: animation, curve: Curves.easeOutBack),
        );
        return FadeTransition(
          opacity: fade,
          child: ScaleTransition(scale: scale, child: child),
        );
      },
    );
  }

  Future<void> _scanBill() async {
    if (_isScanning || _isFinalizing) {
      return;
    }
    final source = await _showBillSourceDialog();
    if (source == null || !mounted) {
      return;
    }
    ReceiptUploadBundle? bundle;
    try {
      bundle = switch (source) {
        _BillImportSource.scan =>
          await widget.captureService.scanReceiptPages(),
        _BillImportSource.photo =>
          await widget.captureService.pickGalleryImage(),
        _BillImportSource.pdf => await widget.captureService.pickPdfReceipt(),
      };
    } on Failure catch (f) {
      if (mounted) {
        SpliqoToast.error(context, f.message);
      }
      return;
    } on Object {
      if (mounted) {
        SpliqoToast.error(
          context,
          'Could not open file picker. Enter the total manually.',
        );
      }
      return;
    }
    if (bundle == null || bundle.documents.isEmpty || !mounted) {
      return;
    }
    setState(() => _isScanning = true);
    try {
      final parsed = await ref
          .read(subscriptionRepositoryProvider)
          .parseUtilityBill(
            sessionId: widget.sessionId,
            documents: bundle.documents,
          );
      if (!mounted) {
        return;
      }
      setState(() {
        _amountController.text = PaiseParser.formatEditablePaise(
          parsed.totalPaise,
        );
        _billMetadata = parsed.billMetadata;
      });
      SpliqoToast.success(
        context,
        'Bill scanned! Please verify ${CurrencyFormatter.formatPaise(parsed.totalPaise)} before finalising.',
      );
    } on Failure catch (f) {
      if (mounted) {
        SpliqoToast.error(context, f.message);
      }
    } on Object {
      if (mounted) {
        SpliqoToast.error(
          context,
          'Could not read bill automatically. Enter the total manually.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isScanning = false);
      }
    }
  }

  Future<void> _pickPayout() async {
    await SelectPayoutMethodSheet.show(
      context,
      title: 'Payout UPI',
      subtitle: 'Choose the UPI ID or mobile number members will pay.',
      confirmLabel: 'Save UPI',
      submittingLabel: 'Saving…',
      confirmIcon: Icons.check_circle_rounded,
      autoSelectOnTap: true,
      onConfirm: ({required type, required value}) async {
        if (mounted) {
          setState(() {
            _payoutType = type;
            _payoutValue = value;
          });
        }
      },
    );
  }

  Future<void> _overridePayer() async {
    final eligible = _participants
        .where((p) => p.role != ParticipantRole.host && p.userId != null)
        .toList();
    if (eligible.isEmpty) {
      SpliqoToast.info(
        context,
        'No other Spliqo members are available to take over as payer.',
      );
      return;
    }
    final picked = await showModalBottomSheet<ParticipantModel>(
      context: context,
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.all(AppSpacing.md),
              child: Text(
                'Who paid this cycle?',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
            ),
            for (final p in eligible)
              ListTile(
                leading: ParticipantAvatar(
                  seed: p.id,
                  displayName: p.displayName,
                  radius: 16,
                ),
                title: Text(p.displayName),
                onTap: () => Navigator.of(sheetCtx).pop(p),
              ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) {
      return;
    }
    try {
      await ref
          .read(subscriptionRepositoryProvider)
          .overrideCyclePayer(
            sessionId: widget.sessionId,
            newPayerParticipantId: picked.id,
          );
      if (!mounted) {
        return;
      }
      ref.invalidate(subscriptionsHubProvider);
      SpliqoToast.success(
        context,
        '${picked.displayName} is now the payer for this cycle.',
      );
      final router = GoRouter.maybeOf(context);
      if (router != null) {
        router.pop();
      } else {
        Navigator.of(context).pop();
      }
    } on Object {
      if (mounted) {
        SpliqoToast.error(context, 'Could not change payer right now.');
      }
    }
  }

  RecurringMemberModel? _matchTemplateMember(
    ParticipantModel participant,
    List<RecurringMemberModel> members,
  ) {
    if (members.isEmpty) {
      return null;
    }
    if (participant.userId != null) {
      for (final m in members) {
        if (m.userId == participant.userId) {
          return m;
        }
      }
    }
    if (participant.role == ParticipantRole.host) {
      for (final m in members) {
        if (m.isHost) {
          return m;
        }
      }
    }
    final targetName = participant.displayName.trim().toLowerCase();
    for (final m in members) {
      if (m.displayName.trim().toLowerCase() == targetName) {
        return m;
      }
    }
    return null;
  }

  Map<String, int> _computePreviewShares() {
    final total = PaiseParser.parseRupeesToPaise(_amountController.text);
    if (total == null || total < 1 || _participants.isEmpty) {
      return const <String, int>{};
    }
    if (_useWeightOverrides) {
      final totalW = _participants.fold<int>(
        0,
        (sum, p) => sum + (_weights[p.id] ?? 1),
      );
      if (totalW <= 0) {
        return const <String, int>{};
      }
      return calculateSubscriptionSplit(
        totalPaise: total,
        splitRule: SubscriptionSplitRule.weight,
        memberValues: {
          for (final p in _participants) p.id: _weights[p.id] ?? 1,
        },
      );
    }
    if (_templateSplitRule == SubscriptionSplitRule.weight) {
      final totalW = _participants.fold<int>(
        0,
        (sum, p) => sum + (_savedTemplateWeights[p.id] ?? 1),
      );
      if (totalW <= 0) {
        return const <String, int>{};
      }
      return calculateSubscriptionSplit(
        totalPaise: total,
        splitRule: SubscriptionSplitRule.weight,
        memberValues: {
          for (final p in _participants) p.id: _savedTemplateWeights[p.id] ?? 1,
        },
      );
    }
    return calculateSubscriptionSplit(
      totalPaise: total,
      splitRule: SubscriptionSplitRule.equal,
      memberValues: {for (final p in _participants) p.id: 1},
    );
  }

  Future<void> _finalize() async {
    final hasOtherMembers = _participants.any(
      (p) => p.role != ParticipantRole.host,
    );
    if (!hasOtherMembers) {
      SpliqoToast.info(
        context,
        'Add at least one other member before finalising this bill.',
      );
      return;
    }
    final total = PaiseParser.parseRupeesToPaise(_amountController.text);
    if (total == null || total < 1) {
      SpliqoToast.error(context, 'Enter a valid bill total first.');
      return;
    }
    if (_isFinalizing) {
      return;
    }
    setState(() => _isFinalizing = true);
    try {
      await ref
          .read(subscriptionRepositoryProvider)
          .finalizeVariableCycle(
            sessionId: widget.sessionId,
            totalPaise: total,
            billMetadata: _billMetadata,
            weightOverrides: _useWeightOverrides
                ? _weights
                : const <String, int>{},
            payoutMethodType: _payoutType,
            payoutMethodValue: _payoutValue,
            idempotencyKey: const Uuid().v4(),
          );
      if (!mounted) {
        return;
      }
      ref.invalidate(subscriptionsHubProvider);
      SpliqoToast.success(context, 'Bill finalised & shares generated.');
      final router = GoRouter.maybeOf(context);
      if (router != null) {
        unawaited(router.pushReplacement(AppRoutes.settle(widget.sessionId)));
      } else {
        await Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(
            builder: (_) => SettlementScreen(sessionId: widget.sessionId),
          ),
        );
      }
    } on Object {
      if (mounted) {
        SpliqoToast.error(context, 'Could not finalise bill. Please retry.');
      }
    } finally {
      if (mounted) {
        setState(() => _isFinalizing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final previews = _computePreviewShares();
    final parsedTotal = PaiseParser.parseRupeesToPaise(_amountController.text);
    final hasOtherMembers = _participants.any(
      (p) => p.role != ParticipantRole.host,
    );
    final canFinalize =
        parsedTotal != null && parsedTotal >= 1 && hasOtherMembers;

    return Scaffold(
      backgroundColor: colors.canvas,
      appBar: SpliqoTabHeader(
        title: AppStrings.subscriptionsEnterBillTitle,
        subtitle: _session?.title ?? 'Variable cycle',
        trailing: SubscriptionStatusPill(
          label: 'Needs Bill',
          bg: colors.infoSoftBg,
          fg: colors.infoFg,
          borderColor: colors.infoBorder,
          icon: Icons.document_scanner_rounded,
        ),
      ),
      bottomNavigationBar: _loading || _loadError != null
          ? null
          : SubscriptionStickyBottomBar(
              statusIcon: canFinalize
                  ? Icons.check_circle_rounded
                  : Icons.pending_outlined,
              statusColor: canFinalize ? colors.primaryFg : colors.warningFg,
              statusText: !hasOtherMembers
                  ? 'Add at least 1 other member'
                  : (canFinalize
                        ? '${_participants.length} members ready'
                        : 'Enter bill total to finalise'),
              amountPaise: parsedTotal ?? 0,
              buttonLabel: AppStrings.subscriptionsFinalizeCycleCTA,
              buttonIcon: Icons.fact_check_rounded,
              isBusy: _isFinalizing,
              onPressed: canFinalize ? () => unawaited(_finalize()) : null,
            ),
      body: _loading
          ? const Center(child: SpliqoProgressIndicator(size: 32))
          : _loadError != null
          ? Center(
              child: OutlinedButton.icon(
                onPressed: () => unawaited(_loadCycle()),
                icon: const Icon(Icons.refresh_rounded),
                label: Text(_loadError!),
              ),
            )
          : Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: AppLayout.maxContentWidth,
                ),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.md,
                    AppSpacing.md,
                    AppSpacing.md,
                    AppSpacing.xl,
                  ),
                  children: [
                    SubscriptionSectionCard(
                      icon: Icons.document_scanner_rounded,
                      iconColor: colors.infoFg,
                      title: 'Smart Bill Scan',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Scan a paper bill, select a photo, or import a PDF to auto-extract the payable total.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.textSecondary,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.sm + 2),
                          ElevatedButton.icon(
                            onPressed: _isScanning
                                ? null
                                : () => unawaited(_scanBill()),
                            style: ElevatedButton.styleFrom(
                              minimumSize: const Size.fromHeight(48),
                              backgroundColor: colors.actionInfoBg,
                              foregroundColor: AppColors.white,
                              shape: const RoundedRectangleBorder(
                                borderRadius: AppRadius.roundedMd,
                              ),
                            ),
                            icon: _isScanning
                                ? const SpliqoProgressIndicator.compact(
                                    size: 17,
                                    color: AppColors.white,
                                  )
                                : const Icon(Icons.document_scanner_rounded),
                            label: Text(
                              _isScanning
                                  ? 'Reading bill…'
                                  : AppStrings.subscriptionsScanBillCTA,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    SubscriptionSectionCard(
                      icon: Icons.currency_rupee_rounded,
                      iconColor: colors.primaryFg,
                      title: 'Bill Total',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          AmountCalculatorField(
                            controller: _amountController,
                            calculatorTitle: 'Bill Total',
                            calculatorIcon: Icons.currency_rupee_rounded,
                            calculatorIconColor: colors.primaryFg,
                            allowZero: false,
                            allowEmpty: false,
                            decoration: InputDecoration(
                              labelText: 'Total bill amount (₹)',
                              hintText: '1842.00',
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
                            onChanged: (_) => setState(() {}),
                          ),
                          if (_billMetadata.isNotEmpty) ...[
                            const SizedBox(height: AppSpacing.sm + 2),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                for (final entry in _billMetadata.entries)
                                  SubscriptionStatusPill(
                                    label: '${entry.key}: ${entry.value}',
                                    bg: colors.surfaceVariant,
                                    fg: colors.textSecondary,
                                    borderColor: colors.border,
                                  ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    SubscriptionSectionCard(
                      icon: Icons.groups_rounded,
                      iconColor: colors.primaryFg,
                      title: 'Members & Split (${_participants.length})',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Material(
                            color: _useWeightOverrides
                                ? colors.infoSoftBg
                                : colors.surfaceVariant,
                            shape: RoundedRectangleBorder(
                              borderRadius: AppRadius.roundedMd,
                              side: BorderSide(
                                color: _useWeightOverrides
                                    ? colors.infoBorder
                                    : colors.border,
                              ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: SwitchListTile(
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.sm + 4,
                              ),
                              title: const Text(
                                'Override split weights',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14,
                                ),
                              ),
                              subtitle: const Text(
                                'Proportional ratio or days stayed (e.g. 2:1 or 15 vs 30 days) — does not need to total 100.',
                                style: TextStyle(fontSize: 12),
                              ),
                              value: _useWeightOverrides,
                              onChanged: (v) =>
                                  setState(() => _useWeightOverrides = v),
                            ),
                          ),
                          const SizedBox(height: AppSpacing.sm + 2),
                          for (var i = 0; i < _participants.length; i++) ...[
                            _buildParticipantRow(
                              _participants[i],
                              previews[_participants[i].id],
                            ),
                            if (i < _participants.length - 1)
                              const SizedBox(height: AppSpacing.xs + 2),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    SubscriptionSectionCard(
                      icon: Icons.account_balance_wallet_rounded,
                      iconColor: colors.tealFg,
                      title: 'Payout & Payer',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Material(
                            color: _payoutValue != null
                                ? colors.tealSoftBg
                                : colors.surfaceVariant,
                            borderRadius: AppRadius.roundedMd,
                            child: InkWell(
                              onTap: () => unawaited(_pickPayout()),
                              borderRadius: AppRadius.roundedMd,
                              child: Container(
                                constraints: const BoxConstraints(
                                  minHeight: 56,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: AppSpacing.sm + 4,
                                  vertical: AppSpacing.sm,
                                ),
                                decoration: BoxDecoration(
                                  borderRadius: AppRadius.roundedMd,
                                  border: Border.all(
                                    color: _payoutValue != null
                                        ? colors.tealBorder
                                        : colors.border,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 38,
                                      height: 38,
                                      decoration: BoxDecoration(
                                        color: colors.tealSoftBg,
                                        borderRadius: AppRadius.roundedSm,
                                      ),
                                      child: Icon(
                                        Icons.account_balance_wallet_outlined,
                                        color: colors.tealFg,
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
                                            _payoutValue ?? 'Select payout UPI',
                                            style: theme.textTheme.bodyMedium
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w700,
                                                  color: colors.textPrimary,
                                                ),
                                          ),
                                          Text(
                                            _payoutValue != null
                                                ? 'Tap to change payout UPI'
                                                : 'Uses your saved UPI when selected',
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(
                                                  color: colors.textSecondary,
                                                ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Icon(
                                      Icons.chevron_right_rounded,
                                      color: colors.tealFg,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          if (_participants.any(
                            (p) =>
                                p.role != ParticipantRole.host &&
                                p.userId != null,
                          )) ...[
                            const SizedBox(height: AppSpacing.xs + 2),
                            TextButton.icon(
                              onPressed: _isFinalizing
                                  ? null
                                  : () => unawaited(_overridePayer()),
                              style: TextButton.styleFrom(
                                minimumSize: const Size.fromHeight(48),
                              ),
                              icon: const Icon(
                                Icons.swap_horiz_rounded,
                                size: 18,
                              ),
                              label: const Text(
                                'Someone else paid this cycle?',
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
    );
  }

  Widget _buildParticipantRow(ParticipantModel p, int? previewPaise) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);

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
            seed: p.id,
            displayName: p.displayName,
            isHost: p.role == ParticipantRole.host,
            radius: 17,
          ),
          const SizedBox(width: AppSpacing.sm + 2),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  p.displayName,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: colors.textPrimary,
                  ),
                ),
                if (previewPaise != null)
                  Text(
                    'Estimated: ${CurrencyFormatter.formatPaise(previewPaise)}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.warningFg,
                      fontWeight: FontWeight.w800,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
              ],
            ),
          ),
          if (_useWeightOverrides)
            SizedBox(
              width: 92,
              child: TextField(
                controller: _weightControllers[p.id],
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Weight',
                  border: OutlineInputBorder(),
                ),
                onChanged: (val) {
                  final w = int.tryParse(val) ?? 0;
                  setState(() {
                    _weights[p.id] = w.clamp(0, 100000);
                  });
                },
              ),
            )
          else if (_templateSplitRule == SubscriptionSplitRule.weight)
            SubscriptionStatusPill(
              label: 'Weight ${_savedTemplateWeights[p.id] ?? 1}',
              bg: colors.infoSoftBg,
              fg: colors.infoFg,
              borderColor: colors.infoBorder,
            )
          else
            SubscriptionStatusPill(
              label: 'Equal',
              bg: colors.primarySoftBg,
              fg: colors.primaryFg,
              borderColor: colors.primaryBorder,
            ),
        ],
      ),
    );
  }
}

class _BillImportSourceDialog extends StatelessWidget {
  const new();

  void _pick(BuildContext context, _BillImportSource source) {
    unawaited(HapticFeedbackService.selection());
    Navigator.of(context).pop(source);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: Material(
        color: colors.surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.roundedXl,
          side: BorderSide(color: colors.border),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: AppRadius.roundedXl,
            boxShadow: isDark ? null : AppShadows.floatingSurface,
          ),
          child: ClipRRect(
            borderRadius: AppRadius.roundedXl,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: colors.infoSoftBg,
                          borderRadius: AppRadius.roundedMd,
                          border: Border.all(color: colors.infoBorder),
                        ),
                        child: Icon(
                          Icons.document_scanner_rounded,
                          color: colors.infoFg,
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.md - 2),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Scan or Import Bill',
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                                color: colors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.xs),
                            Text(
                              'Choose how you want to add this utility bill.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.textSecondary,
                                height: 1.35,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(context).pop(),
                        style: IconButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          foregroundColor: colors.textMuted,
                        ),
                        icon: const Icon(Icons.close_rounded, size: 22),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  _BillSourceOptionTile(
                    icon: Icons.document_scanner_rounded,
                    iconBg: colors.infoSoftBg,
                    iconFg: colors.infoFg,
                    borderColor: colors.infoBorder,
                    title: 'Scan Document',
                    subtitle: 'Camera scanner with auto-crop (up to 5 pages)',
                    badgeLabel: 'Recommended',
                    onTap: () => _pick(context, _BillImportSource.scan),
                  ),
                  const SizedBox(height: AppSpacing.sm + 4),
                  _BillSourceOptionTile(
                    icon: Icons.photo_library_rounded,
                    iconBg: colors.primarySoftBg,
                    iconFg: colors.primaryFg,
                    borderColor: colors.primaryBorder,
                    title: 'Select from Photo',
                    subtitle: 'Pick a photo or screenshot from your gallery',
                    onTap: () => _pick(context, _BillImportSource.photo),
                  ),
                  const SizedBox(height: AppSpacing.sm + 4),
                  _BillSourceOptionTile(
                    icon: Icons.picture_as_pdf_rounded,
                    iconBg: colors.warningSoftBg,
                    iconFg: colors.warningFg,
                    borderColor: colors.warningBorder,
                    title: 'Select PDF',
                    subtitle:
                        'Import a PDF bill from device files (up to 8 MB)',
                    onTap: () => _pick(context, _BillImportSource.pdf),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BillSourceOptionTile extends StatelessWidget {
  const new({
    required this.icon,
    required this.iconBg,
    required this.iconFg,
    required this.borderColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.badgeLabel,
  });

  final IconData icon;
  final Color iconBg;
  final Color iconFg;
  final Color borderColor;
  final String title;
  final String subtitle;
  final String? badgeLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);

    return Semantics(
      button: true,
      label: title,
      child: Material(
        color: colors.surfaceVariant,
        borderRadius: AppRadius.roundedLg,
        child: InkWell(
          onTap: onTap,
          borderRadius: AppRadius.roundedLg,
          child: Container(
            constraints: const BoxConstraints(minHeight: 68),
            padding: const EdgeInsets.all(AppSpacing.md - 2),
            decoration: BoxDecoration(
              borderRadius: AppRadius.roundedLg,
              border: Border.all(color: borderColor),
            ),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: iconBg,
                    borderRadius: AppRadius.roundedMd,
                  ),
                  child: Icon(icon, color: iconFg, size: 22),
                ),
                const SizedBox(width: AppSpacing.sm + 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: AppSpacing.xs + 2,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            title,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: colors.textPrimary,
                            ),
                          ),
                          if (badgeLabel != null)
                            SubscriptionStatusPill(
                              label: badgeLabel!,
                              bg: iconBg,
                              fg: iconFg,
                              borderColor: borderColor,
                            ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.textSecondary,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: iconFg, size: 22),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
