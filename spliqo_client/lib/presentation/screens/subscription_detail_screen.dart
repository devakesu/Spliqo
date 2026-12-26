import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/router/route_paths.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/domain/models/subscription_models.dart';
import 'package:spliqo/domain/subscriptions/subscription_calculator.dart';
import 'package:spliqo/presentation/screens/settlement_screen.dart';
import 'package:spliqo/presentation/screens/subscription_form_screen.dart';
import 'package:spliqo/presentation/screens/subscription_variable_cycle_screen.dart';
import 'package:spliqo/presentation/widgets/animated_paise_counter.dart';
import 'package:spliqo/presentation/widgets/participant_avatar.dart';
import 'package:spliqo/presentation/widgets/spliqo_dialog.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/presentation/widgets/spliqo_tab_header.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';
import 'package:spliqo/presentation/widgets/subscription_invite_sheet.dart';
import 'package:spliqo/presentation/widgets/subscription_ui_kit.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/subscription_providers.dart';
import 'package:spliqo/state/subscription_realtime.dart';
import 'package:uuid/uuid.dart';

/// Detail view for one recurring subscription blueprint and its cycle history ledger.
class SubscriptionDetailScreen extends ConsumerStatefulWidget {
  const new({required this.templateId, super.key});

  final String templateId;

  @override
  ConsumerState<SubscriptionDetailScreen> createState() =>
      _SubscriptionDetailScreenState();
}

class _SubscriptionDetailScreenState
    extends ConsumerState<SubscriptionDetailScreen> {
  bool _isMutating = false;
  SubscriptionRealtimeWatcher? _realtime;

  @override
  void initState() {
    super.initState();
    _realtime = SubscriptionRealtimeWatcher(
      client: tryReadSupabaseClient(ref),
      channelName: 'sub_detail_${widget.templateId}',
      templateId: widget.templateId,
      onRefresh: () async {
        if (!mounted) {
          return;
        }
        ref
          ..invalidate(subscriptionTemplateDetailProvider(widget.templateId))
          ..invalidate(subscriptionsHubProvider);
        await ref.read(
          subscriptionTemplateDetailProvider(widget.templateId).future,
        );
      },
    )..start();
    // Stale-while-revalidate: silently refresh cached detail when reopening.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          ref
              .read(subscriptionTemplateDetailProvider(widget.templateId))
              .hasValue) {
        _realtime?.scheduleRefresh(immediate: true);
      }
    });
  }

  @override
  void dispose() {
    _realtime?.dispose();
    super.dispose();
  }

  List<RecurringMemberModel> _visiblePausedMembers(TemplateDetailModel detail) {
    final activeUserIds = <String>{
      detail.template.hostId,
      for (final m in detail.activeMembers)
        if (m.userId != null && m.userId!.isNotEmpty) m.userId!,
    };
    return detail.inactiveMembers
        .where(
          (m) =>
              m.role != 'host' &&
              (m.userId == null || !activeUserIds.contains(m.userId)),
        )
        .toList();
  }

  Future<void> _toggleActive(RecurringTemplateModel tpl) async {
    if (_isMutating) {
      return;
    }
    final colors = AppSemanticColors.of(context);
    final pausing = tpl.isActive;
    final confirmed = await showSpliqoDialog<bool>(
      context: context,
      builder: (dialogCtx) => SpliqoDialog(
        title: pausing ? 'Pause subscription?' : 'Resume subscription?',
        icon: pausing
            ? Icons.pause_circle_outline_rounded
            : Icons.play_circle_outline_rounded,
        iconColor: pausing ? colors.warningFg : colors.successFg,
        iconBgColor: pausing ? colors.warningSoftBg : colors.successSoftBg,
        iconBorderColor: pausing ? colors.warningBorder : colors.successBorder,
        content: Text(
          pausing
              ? 'Scheduled cycles will pause until you resume this subscription. Past cycles remain unchanged.'
              : 'Scheduled cycles will resume on the next billing date.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: pausing
                  ? colors.actionWarningBg
                  : colors.actionPrimaryBg,
              foregroundColor: AppColors.white,
            ),
            child: Text(pausing ? 'Pause' : 'Resume'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    setState(() => _isMutating = true);
    try {
      await ref
          .read(subscriptionRepositoryProvider)
          .updateTemplate(templateId: tpl.id, isActive: !tpl.isActive);
      if (!mounted) {
        return;
      }
      ref
        ..invalidate(subscriptionTemplateDetailProvider(widget.templateId))
        ..invalidate(subscriptionsHubProvider);
      SpliqoToast.success(
        context,
        tpl.isActive ? 'Subscription paused.' : 'Subscription resumed.',
      );
    } on Object {
      if (mounted) {
        SpliqoToast.error(context, 'Could not update subscription status.');
      }
    } finally {
      if (mounted) {
        setState(() => _isMutating = false);
      }
    }
  }

  Future<void> _runCycleNow(
    RecurringTemplateModel tpl, {
    required bool hasOtherMembers,
  }) async {
    if (_isMutating) {
      return;
    }
    if (!hasOtherMembers) {
      SpliqoToast.info(
        context,
        'Add at least one other member before running a cycle.',
      );
      return;
    }
    final colors = AppSemanticColors.of(context);
    final confirmed = await showSpliqoDialog<bool>(
      context: context,
      builder: (dialogCtx) => SpliqoDialog(
        title: 'Run cycle now?',
        icon: Icons.play_arrow_rounded,
        iconColor: colors.primaryFg,
        iconBgColor: colors.primarySoftBg,
        iconBorderColor: colors.primaryBorder,
        content: Text(
          tpl.mode == SubscriptionAmountMode.variable
              ? 'Create a draft cycle right now so you can enter or scan this bill?'
              : 'Create the next cycle right now and calculate shares for all active members?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: colors.actionPrimaryBg,
              foregroundColor: AppColors.white,
            ),
            child: const Text('Run Now'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    setState(() => _isMutating = true);
    try {
      final result = await ref
          .read(subscriptionRepositoryProvider)
          .runCycleNow(templateId: tpl.id, idempotencyKey: const Uuid().v4());
      if (!mounted) {
        return;
      }
      ref
        ..invalidate(subscriptionTemplateDetailProvider(widget.templateId))
        ..invalidate(subscriptionsHubProvider);
      final outcome = result['outcome'] as String? ?? 'created';
      SpliqoToast.success(
        context,
        outcome == 'duplicate'
            ? 'Cycle already exists for this billing period.'
            : (outcome == 'variable'
                  ? 'Draft cycle created! Enter this month’s bill.'
                  : 'Cycle created & shares calculated.'),
      );
    } on Object {
      if (mounted) {
        SpliqoToast.error(context, 'Could not run cycle now.');
      }
    } finally {
      if (mounted) {
        setState(() => _isMutating = false);
      }
    }
  }

  Future<void> _confirmAndEnd(RecurringTemplateModel tpl) async {
    if (_isMutating) {
      return;
    }
    final colors = AppSemanticColors.of(context);
    final confirmed = await showSpliqoDialog<bool>(
      context: context,
      builder: (dialogCtx) => SpliqoDialog(
        title: 'End subscription?',
        icon: Icons.stop_circle_outlined,
        iconColor: colors.errorFg,
        iconBgColor: colors.errorSoftBg,
        iconBorderColor: colors.errorBorder,
        content: const Text(
          'No future cycles will be generated and invite links will stop working. Past cycles and any unpaid balances stay intact.',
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
            child: const Text('End Subscription'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    setState(() => _isMutating = true);
    try {
      await ref
          .read(subscriptionRepositoryProvider)
          .endTemplate(templateId: tpl.id);
      if (!mounted) {
        return;
      }
      ref
        ..invalidate(subscriptionTemplateDetailProvider(widget.templateId))
        ..invalidate(subscriptionsHubProvider);
      SpliqoToast.success(context, 'Subscription ended.');
      final router = GoRouter.maybeOf(context);
      if (router != null && router.canPop()) {
        router.pop();
      } else if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    } on Object {
      if (mounted) {
        SpliqoToast.error(context, 'Could not end subscription. Try again.');
      }
    } finally {
      if (mounted) {
        setState(() => _isMutating = false);
      }
    }
  }

  Future<void> _openEdit(TemplateDetailModel detail) async {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      await router.push(
        AppRoutes.subscriptionEditPath(detail.template.id),
        extra: detail,
      );
    } else {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SubscriptionFormScreen(existingDetail: detail),
        ),
      );
    }
    if (mounted) {
      ref.invalidate(subscriptionTemplateDetailProvider(widget.templateId));
    }
  }

  Future<void> _openCycle(SubscriptionCycleSummary cycle) async {
    final router = GoRouter.maybeOf(context);
    if (cycle.status == 'draft') {
      final currentUserId = ref.read(authNotifierProvider).user?.id;
      if (currentUserId == null || cycle.hostId != currentUserId) {
        SpliqoToast.info(
          context,
          'Waiting for ${cycle.hostDisplayName} to enter this bill.',
        );
        return;
      }
      if (router != null) {
        await router.push(
          AppRoutes.subscriptionVariableCyclePath(cycle.sessionId),
        );
      } else {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                SubscriptionVariableCycleScreen(sessionId: cycle.sessionId),
          ),
        );
      }
    } else {
      if (router != null) {
        await router.push(AppRoutes.settle(cycle.sessionId));
      } else {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => SettlementScreen(sessionId: cycle.sessionId),
          ),
        );
      }
    }
    if (mounted) {
      ref
        ..invalidate(subscriptionTemplateDetailProvider(widget.templateId))
        ..invalidate(subscriptionsHubProvider);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppSemanticColors.of(context);
    final detailAsync = ref.watch(
      subscriptionTemplateDetailProvider(widget.templateId),
    );
    final tpl = detailAsync.value?.template;

    return Scaffold(
      backgroundColor: colors.canvas,
      appBar: SpliqoTabHeader(
        title: tpl?.title ?? 'Subscription Details',
        subtitle: tpl == null
            ? 'Loading plan…'
            : '${tpl.mode.label} · ${tpl.cadence.label}',
        trailing: tpl == null
            ? null
            : SubscriptionStatusPill(
                label: tpl.isEnded
                    ? 'Ended'
                    : (tpl.isDraft
                          ? 'Draft'
                          : (tpl.isActive
                                ? AppStrings.subscriptionsActiveBadge
                                : AppStrings.subscriptionsPausedBadge)),
                bg: tpl.isEnded
                    ? colors.errorSoftBg
                    : (tpl.isDraft
                          ? colors.warningBadgeBg
                          : (tpl.isActive
                                ? colors.successBadgeBg
                                : colors.neutralBadgeBg)),
                fg: tpl.isEnded
                    ? colors.errorFg
                    : (tpl.isDraft
                          ? colors.warningFg
                          : (tpl.isActive
                                ? colors.successFg
                                : colors.neutralBadgeFg)),
                icon: tpl.isEnded
                    ? Icons.stop_circle_outlined
                    : (tpl.isDraft
                          ? Icons.edit_rounded
                          : (tpl.isActive
                                ? Icons.check_circle_rounded
                                : Icons.pause_rounded)),
              ),
      ),
      body: Column(
        children: [
          if (detailAsync.isLoading && detailAsync.hasValue)
            LinearProgressIndicator(
              minHeight: 2,
              backgroundColor: colors.primarySoftBg,
              color: colors.primaryFg,
            ),
          Expanded(
            child: detailAsync.when(
              skipLoadingOnRefresh: true,
              skipLoadingOnReload: true,
              loading: () =>
                  const Center(child: SpliqoProgressIndicator(size: 32)),
              error: (_, _) => Center(
                child: OutlinedButton.icon(
                  onPressed: () => ref.invalidate(
                    subscriptionTemplateDetailProvider(widget.templateId),
                  ),
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Retry'),
                ),
              ),
              data: (detail) => _buildDetailBody(context, detail),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailBody(BuildContext context, TemplateDetailModel detail) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final tpl = detail.template;
    final palette = subscriptionPaletteForKey(colors, tpl.iconKey);
    final nextRun = DateFormat('d MMM yyyy').format(tpl.nextRunDate);
    final hasOtherMembers = detail.activeMembers.any((m) => !m.isHost);
    final Map<String, int> fixedShares;
    if (tpl.mode == SubscriptionAmountMode.fixed &&
        tpl.defaultAmountPaise != null &&
        tpl.defaultAmountPaise! > 0 &&
        detail.activeMembers.isNotEmpty) {
      final memberValues = <String, int>{
        for (final m in detail.activeMembers)
          m.id: tpl.splitRule == SubscriptionSplitRule.equal ? 1 : m.shareValue,
      };
      final sumValues = memberValues.values.fold<int>(0, (s, v) => s + v);
      final validFixed =
          tpl.splitRule != SubscriptionSplitRule.fixedPaise ||
          sumValues == tpl.defaultAmountPaise;
      final validWeight =
          tpl.splitRule != SubscriptionSplitRule.weight || sumValues > 0;
      fixedShares = validFixed && validWeight
          ? calculateSubscriptionSplit(
              totalPaise: tpl.defaultAmountPaise!,
              splitRule: tpl.splitRule,
              memberValues: memberValues,
            )
          : const <String, int>{};
    } else {
      fixedShares = const <String, int>{};
    }

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: AppLayout.maxContentWidth),
        child: ListView(
          padding: const EdgeInsets.all(AppLayout.pageHorizontalPadding),
          children: [
            Container(
              padding: const EdgeInsets.all(AppSpacing.lg),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: AppRadius.roundedXl,
                border: Border.all(color: palette.border),
                boxShadow: isDark ? null : AppShadows.softCard,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(
                          color: palette.solidBg,
                          borderRadius: AppRadius.roundedMd,
                        ),
                        child: Icon(
                          subscriptionIconForKey(tpl.iconKey),
                          color: AppColors.white,
                          size: 27,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tpl.title,
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: colors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${tpl.mode.label} · ${tpl.cadence.label} · ${tpl.splitRule.label}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (tpl.isHost && !tpl.isEnded) ...[
                        const SizedBox(width: AppSpacing.xs),
                        Semantics(
                          button: true,
                          label: 'Invite QR',
                          child: IconButton.outlined(
                            tooltip: 'Invite QR',
                            onPressed: () {
                              final user = ref.read(authNotifierProvider).user;
                              final hostName =
                                  user?.displayName.trim().isNotEmpty == true
                                  ? user!.displayName.trim()
                                  : 'Host';
                              unawaited(
                                SubscriptionInviteSheet.show(
                                  context,
                                  templateId: tpl.id,
                                  title: tpl.title,
                                  hostName: hostName,
                                  memberCount: detail.activeMembers.length,
                                ),
                              );
                            },
                            style: IconButton.styleFrom(
                              minimumSize: const Size(44, 44),
                              backgroundColor: colors.primarySoftBg,
                              foregroundColor: colors.primaryFg,
                              side: BorderSide(color: colors.primaryBorder),
                              shape: const RoundedRectangleBorder(
                                borderRadius: AppRadius.roundedMd,
                              ),
                            ),
                            icon: const Icon(Icons.qr_code_2_rounded, size: 20),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    alignment: WrapAlignment.spaceBetween,
                    children: [
                      if (tpl.defaultAmountPaise != null)
                        AnimatedPaiseCounter(
                          amountPaise: tpl.defaultAmountPaise!,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w900,
                            color: colors.primaryFg,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        )
                      else
                        SubscriptionStatusPill(
                          label: 'Variable amount',
                          bg: colors.infoSoftBg,
                          fg: colors.infoFg,
                          borderColor: colors.infoBorder,
                          icon: Icons.document_scanner_rounded,
                        ),
                      SubscriptionStatusPill(
                        label: 'Next: $nextRun',
                        bg: colors.surfaceVariant,
                        fg: colors.textSecondary,
                        borderColor: colors.border,
                        icon: Icons.calendar_today_rounded,
                      ),
                    ],
                  ),
                  if (tpl.isHost && !tpl.isEnded) ...[
                    const SizedBox(height: AppSpacing.md),
                    Row(
                      children: [
                        if (!tpl.isDraft) ...[
                          Expanded(
                            child: ElevatedButton.icon(
                              onPressed: (_isMutating || !hasOtherMembers)
                                  ? null
                                  : () => unawaited(
                                      _runCycleNow(
                                        tpl,
                                        hasOtherMembers: hasOtherMembers,
                                      ),
                                    ),
                              style: ElevatedButton.styleFrom(
                                minimumSize: const Size(0, 48),
                                backgroundColor: colors.actionPrimaryBg,
                                foregroundColor: AppColors.white,
                                disabledBackgroundColor:
                                    colors.actionDisabledBg,
                                disabledForegroundColor:
                                    colors.actionDisabledFg,
                                shape: const RoundedRectangleBorder(
                                  borderRadius: AppRadius.roundedMd,
                                ),
                              ),
                              icon: const Icon(
                                Icons.play_arrow_rounded,
                                size: 19,
                              ),
                              label: const Text(
                                AppStrings.subscriptionsRunNowCTA,
                                style: TextStyle(fontWeight: FontWeight.w800),
                              ),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                        ] else ...[
                          Expanded(
                            child: FilledButton.tonalIcon(
                              onPressed: () => unawaited(_openEdit(detail)),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 48),
                                backgroundColor: colors.infoSoftBg,
                                foregroundColor: colors.infoFg,
                                shape: RoundedRectangleBorder(
                                  borderRadius: AppRadius.roundedMd,
                                  side: BorderSide(color: colors.infoBorder),
                                ),
                              ),
                              icon: const Icon(Icons.edit_outlined, size: 18),
                              label: const Text(
                                'Resume Draft',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                        ],
                        if (!tpl.isDraft) ...[
                          Semantics(
                            button: true,
                            label: 'Edit',
                            child: IconButton.outlined(
                              tooltip: 'Edit',
                              onPressed: _isMutating
                                  ? null
                                  : () => unawaited(_openEdit(detail)),
                              style: IconButton.styleFrom(
                                minimumSize: const Size(48, 48),
                                backgroundColor: colors.infoSoftBg,
                                foregroundColor: colors.infoFg,
                                side: BorderSide(color: colors.infoBorder),
                                shape: const RoundedRectangleBorder(
                                  borderRadius: AppRadius.roundedMd,
                                ),
                              ),
                              icon: const Icon(Icons.edit_outlined, size: 20),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.xs + 2),
                          Semantics(
                            button: true,
                            label: tpl.isActive ? 'Pause' : 'Resume',
                            child: IconButton.outlined(
                              tooltip: tpl.isActive ? 'Pause' : 'Resume',
                              onPressed: _isMutating
                                  ? null
                                  : () => unawaited(_toggleActive(tpl)),
                              style: IconButton.styleFrom(
                                minimumSize: const Size(48, 48),
                                backgroundColor: tpl.isActive
                                    ? colors.surfaceVariant
                                    : colors.successSoftBg,
                                foregroundColor: tpl.isActive
                                    ? colors.textPrimary
                                    : colors.successFg,
                                side: BorderSide(
                                  color: tpl.isActive
                                      ? colors.borderStrong
                                      : colors.successBorder,
                                ),
                                shape: const RoundedRectangleBorder(
                                  borderRadius: AppRadius.roundedMd,
                                ),
                              ),
                              icon: Icon(
                                tpl.isActive
                                    ? Icons.pause_rounded
                                    : Icons.play_circle_outline_rounded,
                                size: 21,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (!tpl.isDraft && !hasOtherMembers) ...[
                      const SizedBox(height: AppSpacing.xs + 2),
                      Text(
                        'Add at least one other member via QR or Edit before running a cycle.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.warningFg,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    const SizedBox(height: AppSpacing.sm),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _isMutating
                            ? null
                            : () => unawaited(_confirmAndEnd(tpl)),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 44),
                          foregroundColor: colors.errorFg,
                          side: BorderSide(color: colors.errorBorder),
                          shape: const RoundedRectangleBorder(
                            borderRadius: AppRadius.roundedMd,
                          ),
                        ),
                        icon: const Icon(Icons.stop_circle_outlined, size: 18),
                        label: const Text(
                          'End Subscription',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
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
              title: 'Active Members (${detail.activeMembers.length})',
              child: Column(
                children: [
                  for (var i = 0; i < detail.activeMembers.length; i++) ...[
                    _MemberDetailTile(
                      member: detail.activeMembers[i],
                      amountPaise: fixedShares[detail.activeMembers[i].id],
                    ),
                    if (i < detail.activeMembers.length - 1)
                      const SizedBox(height: AppSpacing.xs + 2),
                  ],
                  if (_visiblePausedMembers(detail).isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.xs),
                    Material(
                      color: Colors.transparent,
                      child: Theme(
                        data: theme.copyWith(dividerColor: Colors.transparent),
                        child: ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          title: Text(
                            'Past / Paused Members (${_visiblePausedMembers(detail).length})',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colors.textSecondary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          children: [
                            for (final m in _visiblePausedMembers(detail))
                              ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: ParticipantAvatar(
                                  seed: m.id,
                                  displayName: m.displayName,
                                  radius: 15,
                                ),
                                title: Text(m.displayName),
                                trailing: SubscriptionStatusPill(
                                  label: 'Paused',
                                  bg: colors.neutralBadgeBg,
                                  fg: colors.neutralBadgeFg,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            SubscriptionSectionCard(
              icon: Icons.history_rounded,
              iconColor: colors.infoFg,
              title: 'Cycle History (${detail.cycles.length})',
              child: detail.cycles.isEmpty
                  ? Text(
                      'No cycles generated yet.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.textSecondary,
                      ),
                    )
                  : Column(
                      children: [
                        for (var i = 0; i < detail.cycles.length; i++) ...[
                          _CycleHistoryTile(
                            cycle: detail.cycles[i],
                            onTap: () =>
                                unawaited(_openCycle(detail.cycles[i])),
                          ),
                          if (i < detail.cycles.length - 1)
                            const SizedBox(height: AppSpacing.sm),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MemberDetailTile extends StatelessWidget {
  const new({required this.member, this.amountPaise});

  final RecurringMemberModel member;
  final int? amountPaise;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final ruleLabel = member.rule == SubscriptionSplitRule.fixedPaise
        ? 'Fixed'
        : (member.rule == SubscriptionSplitRule.weight
              ? 'Weight ${member.shareValue}'
              : 'Equal');

    final rulePill = SubscriptionStatusPill(
      label: ruleLabel,
      bg: member.rule == SubscriptionSplitRule.weight
          ? colors.infoSoftBg
          : (member.rule == SubscriptionSplitRule.fixedPaise
                ? colors.secondarySoftBg
                : colors.primarySoftBg),
      fg: member.rule == SubscriptionSplitRule.weight
          ? colors.infoFg
          : (member.rule == SubscriptionSplitRule.fixedPaise
                ? colors.secondaryFg
                : colors.primaryFg),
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
            seed: member.id,
            displayName: member.displayName,
            isHost: member.isHost,
            radius: 17,
          ),
          const SizedBox(width: AppSpacing.sm + 2),
          Expanded(
            child: amountPaise != null
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        member.isHost
                            ? '${member.displayName} (Host)'
                            : member.displayName,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: colors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      rulePill,
                    ],
                  )
                : Text(
                    member.isHost
                        ? '${member.displayName} (Host)'
                        : member.displayName,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: colors.textPrimary,
                    ),
                  ),
          ),
          if (amountPaise != null)
            Text(
              CurrencyFormatter.formatPaise(amountPaise!),
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w900,
                color: colors.textPrimary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            )
          else ...[
            const SizedBox(width: AppSpacing.sm),
            rulePill,
          ],
        ],
      ),
    );
  }
}

class _CycleHistoryTile extends StatelessWidget {
  const new({required this.cycle, required this.onTap});

  final SubscriptionCycleSummary cycle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isDraft = cycle.status == 'draft';

    return Material(
      color: isDraft ? colors.infoSoftBg : colors.surfaceVariant,
      borderRadius: AppRadius.roundedMd,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.roundedMd,
        child: Container(
          padding: const EdgeInsets.all(AppSpacing.sm + 4),
          decoration: BoxDecoration(
            borderRadius: AppRadius.roundedMd,
            border: Border.all(
              color: isDraft ? colors.infoBorder : colors.border,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: isDraft ? colors.actionInfoBg : colors.primarySoftBg,
                  borderRadius: AppRadius.roundedSm,
                ),
                child: Icon(
                  isDraft
                      ? Icons.document_scanner_rounded
                      : Icons.receipt_long_rounded,
                  size: 19,
                  color: isDraft ? AppColors.white : colors.primaryFg,
                ),
              ),
              const SizedBox(width: AppSpacing.sm + 2),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      cycle.cycleKey ?? cycle.title,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: colors.textPrimary,
                      ),
                    ),
                    Text(
                      isDraft
                          ? 'Waiting for bill amount'
                          : '${cycle.settledCount}/${cycle.participantCount} settled${cycle.isPayerOverridden ? ' · Payer: ${cycle.hostDisplayName}' : ''}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                isDraft
                    ? 'Enter Bill'
                    : CurrencyFormatter.formatPaise(cycle.totalPaise),
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w900,
                  color: isDraft ? colors.infoFg : colors.textPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
