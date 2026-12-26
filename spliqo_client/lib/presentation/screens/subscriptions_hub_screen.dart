import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/router/route_paths.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_gradients.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/domain/models/subscription_models.dart';
import 'package:spliqo/presentation/screens/subscription_detail_screen.dart';
import 'package:spliqo/presentation/screens/subscription_form_screen.dart';
import 'package:spliqo/presentation/screens/subscription_variable_cycle_screen.dart';
import 'package:spliqo/presentation/widgets/animated_paise_counter.dart';
import 'package:spliqo/presentation/widgets/combined_overdue_sheet.dart';
import 'package:spliqo/presentation/widgets/join_subscription_sheet.dart';
import 'package:spliqo/presentation/widgets/participant_avatar.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/presentation/widgets/spliqo_tab_header.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';
import 'package:spliqo/presentation/widgets/subscription_ui_kit.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/subscription_providers.dart';
import 'package:spliqo/state/subscription_realtime.dart';
import 'package:uuid/uuid.dart';

/// Hub screen for Phase 3 Subscriptions (Fixed & Variable Recurring).
class SubscriptionsHubScreen extends ConsumerStatefulWidget {
  const new({this.initialJoinToken, super.key});

  final String? initialJoinToken;

  @override
  ConsumerState<SubscriptionsHubScreen> createState() =>
      _SubscriptionsHubScreenState();
}

class _SubscriptionsHubScreenState
    extends ConsumerState<SubscriptionsHubScreen> {
  String? _confirmingMemberKey;
  String? _lastHandledJoinToken;
  SubscriptionRealtimeWatcher? _realtime;

  @override
  void initState() {
    super.initState();
    _maybeOpenJoinSheet(widget.initialJoinToken);
    _realtime = SubscriptionRealtimeWatcher(
      client: tryReadSupabaseClient(ref),
      channelName: 'sub_hub_live',
      onRefresh: () async {
        if (!mounted) {
          return;
        }
        ref.invalidate(subscriptionsHubProvider);
        await ref.read(subscriptionsHubProvider.future);
      },
    )..start();
    // Stale-while-revalidate: silently refresh cached data when reopening.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ref.read(subscriptionsHubProvider).hasValue) {
        _realtime?.scheduleRefresh(immediate: true);
      }
    });
  }

  @override
  void dispose() {
    _realtime?.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant SubscriptionsHubScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialJoinToken != oldWidget.initialJoinToken) {
      _maybeOpenJoinSheet(widget.initialJoinToken);
    }
  }

  void _maybeOpenJoinSheet(String? rawToken) {
    if (rawToken == null || rawToken == _lastHandledJoinToken) {
      return;
    }
    _lastHandledJoinToken = rawToken;
    final clean = rawToken.trim().isEmpty ? null : rawToken.trim();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_openJoinSubscription(initialToken: clean));
      }
    });
  }

  Future<void> _openJoinSubscription({String? initialToken}) async {
    final templateId = await JoinSubscriptionSheet.show(
      context,
      initialToken: initialToken,
    );
    if (templateId != null && mounted) {
      ref.invalidate(subscriptionsHubProvider);
      await _openTemplateDetail(templateId);
    }
  }

  Future<void> _openCreateForm() async {
    unawaited(HapticFeedbackService.selection());
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      await router.push(AppRoutes.subscriptionNew);
    } else {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const SubscriptionFormScreen()),
      );
    }
    if (mounted) {
      ref.invalidate(subscriptionsHubProvider);
    }
  }

  Future<void> _openTemplateCard(RecurringTemplateModel tpl) async {
    if (tpl.isDraft) {
      if (!tpl.isHost) {
        SpliqoToast.info(
          context,
          'Waiting for the host to finish setting up this subscription.',
        );
        return;
      }
      unawaited(HapticFeedbackService.selection());
      try {
        final detail = await ref
            .read(subscriptionRepositoryProvider)
            .fetchTemplateDetail(tpl.id);
        if (!mounted) {
          return;
        }
        final router = GoRouter.maybeOf(context);
        if (router != null) {
          await router.push(
            AppRoutes.subscriptionEditPath(tpl.id),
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
          ref.invalidate(subscriptionsHubProvider);
        }
      } on Object {
        if (mounted) {
          SpliqoToast.error(context, 'Could not open draft. Please try again.');
        }
      }
      return;
    }
    await _openTemplateDetail(tpl.id);
  }

  Future<void> _openTemplateDetail(String templateId) async {
    unawaited(HapticFeedbackService.selection());
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      await router.push(AppRoutes.subscriptionDetailPath(templateId));
    } else {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SubscriptionDetailScreen(templateId: templateId),
        ),
      );
    }
    if (mounted) {
      ref.invalidate(subscriptionsHubProvider);
    }
  }

  Future<void> _openVariableCycle(
    String sessionId, {
    String? hostId,
    String? hostDisplayName,
  }) async {
    final currentUserId = ref.read(authNotifierProvider).user?.id;
    if (hostId != null && currentUserId != hostId) {
      SpliqoToast.info(
        context,
        'Waiting for ${hostDisplayName ?? 'the host'} to enter this bill.',
      );
      return;
    }
    unawaited(HapticFeedbackService.selection());
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      await router.push(AppRoutes.subscriptionVariableCyclePath(sessionId));
    } else {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SubscriptionVariableCycleScreen(sessionId: sessionId),
        ),
      );
    }
    if (mounted) {
      ref.invalidate(subscriptionsHubProvider);
    }
  }

  Future<void> _confirmMemberBatch(HostPendingMemberBundle bundle) async {
    final key = bundle.memberUserId ?? bundle.memberDisplayName;
    if (_confirmingMemberKey != null) {
      return;
    }
    setState(() => _confirmingMemberKey = key);
    try {
      await ref
          .read(subscriptionRepositoryProvider)
          .confirmCombinedPayments(
            action: 'confirm_paid',
            items: bundle.cycles,
            idempotencyKey: const Uuid().v4(),
          );
      if (!mounted) {
        return;
      }
      ref.invalidate(subscriptionsHubProvider);
      SpliqoToast.success(
        context,
        'Confirmed ${bundle.cycles.length} payment${bundle.cycles.length == 1 ? '' : 's'} from ${bundle.memberDisplayName}.',
      );
    } on Object {
      if (mounted) {
        SpliqoToast.error(context, 'Could not confirm payments. Try again.');
      }
    } finally {
      if (mounted) {
        setState(() => _confirmingMemberKey = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final hubAsync = ref.watch(subscriptionsHubProvider);

    final hubData = hubAsync.asData?.value;
    final hasAnySection =
        hubData != null &&
        (hubData.overdueByHost.isNotEmpty ||
            hubData.pendingVariableDrafts.isNotEmpty ||
            hubData.hostPendingByMember.isNotEmpty ||
            hubData.templates.isNotEmpty);

    return Scaffold(
      backgroundColor: colors.canvas,
      appBar: SpliqoTabHeader(
        title: AppStrings.subscriptionsTitle,
        subtitle: AppStrings.subscriptionsSubtitle,
        trailing: IconButton(
          tooltip: 'Join via QR or link',
          onPressed: () => unawaited(_openJoinSubscription()),
          style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
          icon: Icon(Icons.qr_code_scanner_rounded, color: colors.infoFg),
        ),
      ),
      floatingActionButton: hasAnySection
          ? FloatingActionButton.extended(
              onPressed: () => unawaited(_openCreateForm()),
              backgroundColor: colors.actionPrimaryBg,
              foregroundColor: AppColors.white,
              icon: const Icon(Icons.add_rounded),
              label: const Text(
                AppStrings.subscriptionsNewCTA,
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            )
          : null,
      body: Column(
        children: [
          if (hubAsync.isLoading && hubAsync.hasValue)
            LinearProgressIndicator(
              minHeight: 2,
              backgroundColor: colors.primarySoftBg,
              color: colors.primaryFg,
            ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () async {
                ref.invalidate(subscriptionsHubProvider);
                await ref.read(subscriptionsHubProvider.future);
              },
              child: hubAsync.when(
                skipLoadingOnRefresh: true,
                skipLoadingOnReload: true,
                loading: () =>
                    const Center(child: SpliqoProgressIndicator(size: 32)),
                error: (_, _) => Center(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.xl),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 56,
                          height: 56,
                          decoration: BoxDecoration(
                            color: colors.errorSoftBg,
                            borderRadius: AppRadius.roundedLg,
                          ),
                          child: Icon(
                            Icons.cloud_off_rounded,
                            size: 28,
                            color: colors.errorFg,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.md),
                        Text(
                          'Could not load subscriptions.',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: colors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        OutlinedButton.icon(
                          onPressed: () =>
                              ref.invalidate(subscriptionsHubProvider),
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                ),
                data: (hub) => _buildContent(context, hub),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContent(BuildContext context, SubscriptionsHubModel hub) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final hasAnySection =
        hub.overdueByHost.isNotEmpty ||
        hub.pendingVariableDrafts.isNotEmpty ||
        hub.hostPendingByMember.isNotEmpty ||
        hub.templates.isNotEmpty;

    if (!hasAnySection) {
      return Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: AppLayout.maxContentWidth,
          ),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              AppLayout.pageHorizontalPadding,
              AppSpacing.lg,
              AppLayout.pageHorizontalPadding,
              104,
            ),
            children: [
              Container(
                padding: const EdgeInsets.all(AppSpacing.xl),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: AppRadius.roundedXl,
                  border: Border.all(color: colors.border),
                  boxShadow: isDark ? null : AppShadows.softCard,
                ),
                child: Column(
                  children: [
                    Container(
                      width: 68,
                      height: 68,
                      decoration: const BoxDecoration(
                        gradient: AppGradients.categorySubscriptions,
                        borderRadius: AppRadius.roundedLg,
                      ),
                      child: const Icon(
                        Icons.autorenew_rounded,
                        color: AppColors.white,
                        size: 34,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md + 4),
                    Text(
                      AppStrings.subscriptionsEmptyTitle,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: colors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs + 2),
                    Text(
                      AppStrings.subscriptionsEmptySubtitle,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.textSecondary,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: [
                        SubscriptionStatusPill(
                          label: 'Fixed Auto-Split',
                          bg: colors.primarySoftBg,
                          fg: colors.primaryFg,
                          borderColor: colors.primaryBorder,
                          icon: Icons.lock_clock_rounded,
                        ),
                        SubscriptionStatusPill(
                          label: 'Variable Bill Scan',
                          bg: colors.infoSoftBg,
                          fg: colors.infoFg,
                          borderColor: colors.infoBorder,
                          icon: Icons.document_scanner_rounded,
                        ),
                        SubscriptionStatusPill(
                          label: 'Combined Pay',
                          bg: colors.warningSoftBg,
                          fg: colors.warningFg,
                          borderColor: colors.warningBorder,
                          icon: Icons.layers_rounded,
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    ElevatedButton.icon(
                      onPressed: () => unawaited(_openCreateForm()),
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size.fromHeight(50),
                        backgroundColor: colors.actionPrimaryBg,
                        foregroundColor: AppColors.white,
                        shape: const RoundedRectangleBorder(
                          borderRadius: AppRadius.roundedLg,
                        ),
                      ),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text(
                        AppStrings.subscriptionsNewCTA,
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: AppLayout.maxContentWidth),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            AppLayout.pageHorizontalPadding,
            AppSpacing.md,
            AppLayout.pageHorizontalPadding,
            108,
          ),
          children: [
            if (hub.overdueByHost.isNotEmpty) ...[
              SubscriptionSectionCard(
                icon: Icons.payments_rounded,
                iconColor: colors.warningFg,
                title: AppStrings.subscriptionsPayAllOverdueTitle,
                child: Column(
                  children: [
                    for (var i = 0; i < hub.overdueByHost.length; i++) ...[
                      _OverdueBundleCard(
                        bundle: hub.overdueByHost[i],
                        onPayAll: () async {
                          final done = await CombinedOverdueSheet.show(
                            context,
                            bundle: hub.overdueByHost[i],
                          );
                          if (done == true && mounted) {
                            ref.invalidate(subscriptionsHubProvider);
                          }
                        },
                      ),
                      if (i < hub.overdueByHost.length - 1)
                        const SizedBox(height: AppSpacing.sm),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.md),
            ],
            if (hub.pendingVariableDrafts.isNotEmpty) ...[
              SubscriptionSectionCard(
                icon: Icons.document_scanner_rounded,
                iconColor: colors.infoFg,
                title: AppStrings.subscriptionsActionNeededTitle,
                child: Column(
                  children: [
                    for (
                      var i = 0;
                      i < hub.pendingVariableDrafts.length;
                      i++
                    ) ...[
                      _VariableDraftActionCard(
                        draft: hub.pendingVariableDrafts[i],
                        onTap: () => unawaited(
                          _openVariableCycle(
                            hub.pendingVariableDrafts[i].sessionId,
                            hostId: hub.pendingVariableDrafts[i].hostId,
                            hostDisplayName:
                                hub.pendingVariableDrafts[i].hostDisplayName,
                          ),
                        ),
                      ),
                      if (i < hub.pendingVariableDrafts.length - 1)
                        const SizedBox(height: AppSpacing.sm),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.md),
            ],
            if (hub.hostPendingByMember.isNotEmpty) ...[
              SubscriptionSectionCard(
                icon: Icons.fact_check_rounded,
                iconColor: colors.tealFg,
                title: AppStrings.subscriptionsHostPendingTitle,
                child: Column(
                  children: [
                    for (
                      var i = 0;
                      i < hub.hostPendingByMember.length;
                      i++
                    ) ...[
                      _HostPendingCard(
                        bundle: hub.hostPendingByMember[i],
                        isBusy:
                            _confirmingMemberKey ==
                            (hub.hostPendingByMember[i].memberUserId ??
                                hub.hostPendingByMember[i].memberDisplayName),
                        onConfirmAll: () => unawaited(
                          _confirmMemberBatch(hub.hostPendingByMember[i]),
                        ),
                      ),
                      if (i < hub.hostPendingByMember.length - 1)
                        const SizedBox(height: AppSpacing.sm),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.md),
            ],
            SubscriptionSectionCard(
              icon: Icons.autorenew_rounded,
              iconColor: colors.primaryFg,
              title: AppStrings.subscriptionsYourPlansTitle,
              trailing: hub.templates.isEmpty
                  ? null
                  : SubscriptionStatusPill(
                      label: '${hub.templates.length}',
                      bg: colors.primarySoftBg,
                      fg: colors.primaryFg,
                    ),
              child: hub.templates.isEmpty
                  ? Text(
                      'No templates yet. Tap + New Subscription to add Netflix, WiFi, Rent, or Utilities.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.textSecondary,
                      ),
                    )
                  : Column(
                      children: [
                        for (var i = 0; i < hub.templates.length; i++) ...[
                          _TemplateCard(
                            template: hub.templates[i],
                            onTap: () =>
                                unawaited(_openTemplateCard(hub.templates[i])),
                          ),
                          if (i < hub.templates.length - 1)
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

class _OverdueBundleCard extends StatelessWidget {
  const new({required this.bundle, required this.onPayAll});

  final OverdueHostBundle bundle;
  final VoidCallback onPayAll;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final hasUnpaid = bundle.unpaidCycles.isNotEmpty;
    final distinctTitles = bundle.cycles
        .map((c) => c.templateTitle.trim())
        .where((t) => t.isNotEmpty)
        .toSet();
    final subtitleText = distinctTitles.length > 1
        ? '${bundle.cycles.length} overdue across ${distinctTitles.length} subscriptions'
        : '${bundle.cycles.length} ${bundle.cycles.length == 1 ? 'cycle' : 'cycles'}${distinctTitles.isNotEmpty ? ' · ${distinctTitles.first}' : ''}';

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.warningSoftBg,
        borderRadius: AppRadius.roundedMd,
        border: Border.all(color: colors.warningBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ParticipantAvatar(
                seed: bundle.hostId,
                displayName: bundle.hostDisplayName,
                isHost: true,
                radius: 19,
              ),
              const SizedBox(width: AppSpacing.sm + 2),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Owed to ${bundle.hostDisplayName}',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: colors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitleText,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              AnimatedPaiseCounter(
                amountPaise: bundle.totalAmountPaise,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w900,
                  color: colors.warningFg,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          if (bundle.cycles.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm + 2,
                vertical: AppSpacing.xs + 4,
              ),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: AppRadius.roundedSm,
                border: Border.all(color: colors.warningBorder),
              ),
              child: Column(
                children: [
                  for (var idx = 0; idx < bundle.cycles.length; idx++) ...[
                    if (idx > 0)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Divider(height: 1, color: colors.border),
                      ),
                    Builder(
                      builder: (_) {
                        final item = bundle.cycles[idx];
                        final pal = subscriptionPaletteForKey(
                          colors,
                          item.iconKey,
                        );
                        return Row(
                          children: [
                            Icon(
                              subscriptionIconForKey(item.iconKey),
                              size: 16,
                              color: pal.fg,
                            ),
                            const SizedBox(width: AppSpacing.xs + 4),
                            Expanded(
                              child: Text(
                                item.cycleKey != null
                                    ? '${item.templateTitle} (${item.cycleKey})'
                                    : item.templateTitle,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.textPrimary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(width: AppSpacing.xs),
                            Text(
                              CurrencyFormatter.formatPaise(item.amountPaise),
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: colors.textPrimary,
                                fontWeight: FontWeight.w800,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.sm + 2),
          ElevatedButton.icon(
            onPressed: hasUnpaid ? onPayAll : null,
            style: ElevatedButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              backgroundColor: colors.actionPrimaryBg,
              foregroundColor: AppColors.white,
              disabledBackgroundColor: colors.actionDisabledBg,
              disabledForegroundColor: colors.actionDisabledFg,
              shape: const RoundedRectangleBorder(
                borderRadius: AppRadius.roundedMd,
              ),
            ),
            icon: Icon(
              hasUnpaid ? Icons.payments_rounded : Icons.schedule_rounded,
              size: 18,
            ),
            label: Text(
              hasUnpaid
                  ? 'Pay All Overdue (${CurrencyFormatter.formatPaise(bundle.unpaidTotalPaise)})'
                  : 'Waiting for host to confirm',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }
}

class _VariableDraftActionCard extends StatelessWidget {
  const new({required this.draft, required this.onTap});

  final SubscriptionCycleSummary draft;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);

    return Material(
      color: colors.infoSoftBg,
      borderRadius: AppRadius.roundedMd,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.roundedMd,
        child: Container(
          constraints: const BoxConstraints(minHeight: 64),
          padding: const EdgeInsets.all(AppSpacing.sm + 4),
          decoration: BoxDecoration(
            borderRadius: AppRadius.roundedMd,
            border: Border.all(color: colors.infoBorder),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: colors.actionInfoBg,
                  borderRadius: AppRadius.roundedMd,
                ),
                child: const Icon(
                  Icons.document_scanner_rounded,
                  color: AppColors.white,
                  size: 20,
                ),
              ),
              const SizedBox(width: AppSpacing.sm + 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      draft.title,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: colors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Scan or enter this cycle’s bill amount',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: colors.infoFg),
            ],
          ),
        ),
      ),
    );
  }
}

class _HostPendingCard extends StatelessWidget {
  const new({
    required this.bundle,
    required this.isBusy,
    required this.onConfirmAll,
  });

  final HostPendingMemberBundle bundle;
  final bool isBusy;
  final VoidCallback onConfirmAll;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);

    return Container(
      padding: const EdgeInsets.all(AppSpacing.sm + 4),
      decoration: BoxDecoration(
        color: colors.tealSoftBg,
        borderRadius: AppRadius.roundedMd,
        border: Border.all(color: colors.tealBorder),
      ),
      child: Row(
        children: [
          ParticipantAvatar(
            seed: bundle.memberUserId ?? bundle.memberDisplayName,
            displayName: bundle.memberDisplayName,
            radius: 18,
          ),
          const SizedBox(width: AppSpacing.sm + 2),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  bundle.memberDisplayName,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: colors.textPrimary,
                  ),
                ),
                Text(
                  '${bundle.cycles.length} pending · ${CurrencyFormatter.formatPaise(bundle.totalAmountPaise)}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.textSecondary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          ElevatedButton(
            onPressed: isBusy ? null : onConfirmAll,
            style: ElevatedButton.styleFrom(
              minimumSize: const Size(0, 44),
              backgroundColor: colors.actionPrimaryBg,
              foregroundColor: AppColors.white,
              shape: const RoundedRectangleBorder(
                borderRadius: AppRadius.roundedMd,
              ),
            ),
            child: isBusy
                ? const SpliqoProgressIndicator.compact(
                    size: 16,
                    color: AppColors.white,
                  )
                : const Text(
                    'Confirm Paid',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
          ),
        ],
      ),
    );
  }
}

class _TemplateCard extends StatelessWidget {
  const new({required this.template, required this.onTap});

  final RecurringTemplateModel template;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final palette = subscriptionPaletteForKey(colors, template.iconKey);
    final nextDateLabel = DateFormat('d MMM').format(template.nextRunDate);
    final isFixed = template.mode == SubscriptionAmountMode.fixed;

    return Material(
      color: colors.surfaceVariant,
      borderRadius: AppRadius.roundedMd,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.roundedMd,
        child: Container(
          padding: const EdgeInsets.all(AppSpacing.sm + 4),
          decoration: BoxDecoration(
            borderRadius: AppRadius.roundedMd,
            border: Border.all(
              color: template.isActive ? palette.border : colors.border,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: template.isActive
                      ? palette.solidBg
                      : colors.neutralBadgeBg,
                  borderRadius: AppRadius.roundedMd,
                ),
                child: Icon(
                  subscriptionIconForKey(template.iconKey),
                  color: template.isActive ? AppColors.white : colors.textMuted,
                  size: 22,
                ),
              ),
              const SizedBox(width: AppSpacing.sm + 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          template.title,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: colors.textPrimary,
                          ),
                        ),
                        SubscriptionStatusPill(
                          label: template.isDraft
                              ? 'Draft'
                              : (isFixed ? 'Fixed' : 'Variable'),
                          bg: template.isDraft
                              ? colors.warningBadgeBg
                              : (isFixed
                                    ? colors.primarySoftBg
                                    : colors.infoSoftBg),
                          fg: template.isDraft
                              ? colors.warningFg
                              : (isFixed ? colors.primaryFg : colors.infoFg),
                          icon: template.isDraft
                              ? Icons.edit_rounded
                              : (isFixed
                                    ? Icons.lock_clock_rounded
                                    : Icons.document_scanner_rounded),
                        ),
                        if (!template.isActive && !template.isDraft)
                          SubscriptionStatusPill(
                            label: AppStrings.subscriptionsPausedBadge,
                            bg: colors.neutralBadgeBg,
                            fg: colors.neutralBadgeFg,
                            icon: Icons.pause_rounded,
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${template.cadence.label} · Next $nextDateLabel',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    isFixed && template.defaultAmountPaise != null
                        ? CurrencyFormatter.formatPaise(
                            template.defaultAmountPaise!,
                          )
                        : 'Bill-based',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w900,
                      color: colors.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (template.unpaidCyclesCount > 0) ...[
                    const SizedBox(height: 2),
                    SubscriptionStatusPill(
                      label: '${template.unpaidCyclesCount} unpaid',
                      bg: colors.warningBadgeBg,
                      fg: colors.warningFg,
                    ),
                  ],
                  const SizedBox(height: 4),
                  Semantics(
                    label:
                        '${template.activeMemberCount} ${template.activeMemberCount == 1 ? 'member' : 'members'}',
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.groups_rounded,
                          size: 15,
                          color: colors.textSecondary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '${template.activeMemberCount}',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colors.textSecondary,
                            fontWeight: FontWeight.w800,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
