// DEFERRED: Events & Group Trips is marked Coming Soon and gated behind eventsFeatureEnabledProvider.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/constants/feature_flags.dart';
import 'package:spliqo/core/errors/failures.dart';
import 'package:spliqo/core/router/route_paths.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/domain/models/event_models.dart';
import 'package:spliqo/presentation/screens/event_detail_screen.dart';
import 'package:spliqo/presentation/widgets/contact_picker_sheet.dart';
import 'package:spliqo/presentation/widgets/join_room_sheet.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/presentation/widgets/spliqo_tab_header.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';
import 'package:spliqo/presentation/widgets/subscription_ui_kit.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/event_providers.dart';
import 'package:spliqo/state/event_realtime.dart';
import 'package:uuid/uuid.dart';

/// Hub screen for Multi-Expense Events (Trips, Birthdays, Fests, Outings).
///
/// Uses stale-while-revalidate + [EventRealtimeWatcher] so events stay live
/// across all members' devices. Hides the floating New Event button when 0
/// events exist (matching the Subscriptions empty-state rule).
class EventsHubScreen extends ConsumerStatefulWidget {
  const new({this.initialJoinToken, super.key});

  final String? initialJoinToken;

  @override
  ConsumerState<EventsHubScreen> createState() => _EventsHubScreenState();
}

class _EventsHubScreenState extends ConsumerState<EventsHubScreen> {
  EventRealtimeWatcher? _realtime;
  String? _lastHandledJoin;

  @override
  void initState() {
    super.initState();
    // DEFERRED: Skip live sockets and deep-link join prompts while gated off.
    if (!ref.read(eventsFeatureEnabledProvider)) {
      return;
    }
    _realtime = EventRealtimeWatcher(
      client: tryReadEventSupabaseClient(ref),
      channelName: 'events_hub_live',
      onRefresh: () async {
        if (!mounted) {
          return;
        }
        ref.invalidate(eventsHubProvider);
        await ref.read(eventsHubProvider.future);
      },
    )..start();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ref.read(eventsHubProvider).hasValue) {
        _realtime?.scheduleRefresh(immediate: true);
      }
      _maybeOpenJoin(widget.initialJoinToken);
    });
  }

  @override
  void didUpdateWidget(covariant EventsHubScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialJoinToken != oldWidget.initialJoinToken) {
      _maybeOpenJoin(widget.initialJoinToken);
    }
  }

  @override
  void dispose() {
    _realtime?.dispose();
    super.dispose();
  }

  void _maybeOpenJoin(String? rawToken) {
    if (rawToken == null || rawToken == _lastHandledJoin) {
      return;
    }
    _lastHandledJoin = rawToken;
    unawaited(
      _openJoinSheet(
        initialToken: rawToken.trim().isEmpty ? null : rawToken.trim(),
      ),
    );
  }

  Future<void> _openJoinSheet({String? initialToken}) async {
    final result = await JoinRoomSheet.show(
      context,
      initialToken: initialToken,
    );
    if (result != null && mounted) {
      ref.invalidate(eventsHubProvider);
    }
  }

  Future<void> _openEventDetail(String eventId) async {
    unawaited(HapticFeedbackService.selection());
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      await router.push(AppRoutes.eventDetailPath(eventId));
    } else {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => EventDetailScreen(eventId: eventId),
        ),
      );
    }
    if (mounted) {
      ref.invalidate(eventsHubProvider);
    }
  }

  Future<void> _openCreateEventSheet() async {
    final created = await showModalBottomSheet<EventDetailModel>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _CreateEventSheet(),
    );
    if (created != null && mounted) {
      ref.invalidate(eventsHubProvider);
      await _openEventDetail(created.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    // DEFERRED: Events & Group Trips is marked Coming Soon; do not invoke eventsHubProvider.
    if (!ref.watch(eventsFeatureEnabledProvider)) {
      return Scaffold(
        appBar: const SpliqoTabHeader(
          title: AppStrings.othersSubEventsTitle,
          subtitle: AppStrings.comingSoonBadge,
        ),
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Container(
                padding: const EdgeInsets.all(AppSpacing.xl),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: AppRadius.roundedXl,
                  border: Border.all(color: colors.border),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        color: colors.berrySoftBg,
                        borderRadius: AppRadius.roundedLg,
                      ),
                      child: Icon(
                        Icons.celebration_rounded,
                        color: colors.berryFg,
                        size: 32,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm + 2,
                        vertical: AppSpacing.xxs + 2,
                      ),
                      decoration: BoxDecoration(
                        color: colors.warningSoftBg,
                        borderRadius: AppRadius.roundedFull,
                        border: Border.all(color: colors.warningBorder),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.schedule_rounded,
                            size: 14,
                            color: colors.warningFg,
                          ),
                          const SizedBox(width: AppSpacing.xxs + 2),
                          Text(
                            AppStrings.comingSoonBadge,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colors.warningFg,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm + 4),
                    Text(
                      AppStrings.othersSubEventsTitle,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: colors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs + 2),
                    Text(
                      AppStrings.eventsComingSoonMessage,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.textSecondary,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    FilledButton(
                      onPressed: () {
                        final nav = Navigator.maybeOf(context);
                        if (nav != null && nav.canPop()) {
                          nav.pop();
                        } else {
                          GoRouter.maybeOf(context)?.go(AppRoutes.home);
                        }
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: colors.actionBerryBg,
                        foregroundColor: AppColors.white,
                        minimumSize: const Size(120, 48),
                      ),
                      child: const Text(
                        'Back',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    final hubAsync = ref.watch(eventsHubProvider);
    final hasAnyEvents =
        hubAsync.asData?.value != null && !hubAsync.asData!.value.isEmpty;

    return Scaffold(
      appBar: SpliqoTabHeader(
        title: 'Events & Group Trips',
        subtitle: 'Group multiple bills & settle cleanly',
        trailing: IconButton(
          tooltip: 'Join Event',
          onPressed: _openJoinSheet,
          style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
          icon: const Icon(Icons.qr_code_scanner_rounded),
        ),
      ),
      floatingActionButton: hasAnyEvents
          ? FloatingActionButton.extended(
              onPressed: _openCreateEventSheet,
              backgroundColor: colors.actionBerryBg,
              foregroundColor: AppColors.white,
              icon: const Icon(Icons.add_rounded),
              label: const Text(
                'New Event',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            )
          : null,
      body: hubAsync.when(
        skipLoadingOnReload: true,
        loading: () =>
            Center(child: SpliqoProgressIndicator(color: colors.berryFg)),
        error: (_, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.cloud_off_rounded, color: colors.errorFg, size: 32),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  'Could not load events.',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: colors.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                TextButton(
                  onPressed: () => ref.invalidate(eventsHubProvider),
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
        data: (hub) {
          if (hub.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 400),
                  padding: const EdgeInsets.all(AppSpacing.xl),
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: AppRadius.roundedXl,
                    border: Border.all(color: colors.border),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 60,
                        height: 60,
                        decoration: BoxDecoration(
                          color: colors.berrySoftBg,
                          borderRadius: AppRadius.roundedLg,
                        ),
                        child: Icon(
                          Icons.celebration_rounded,
                          color: colors.berryFg,
                          size: 30,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      Text(
                        'No events yet',
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: colors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        'Group Food, Travel, Tickets and Casual Purchases into one event and settle in minimum UPI transfers.',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.textSecondary,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      ElevatedButton.icon(
                        onPressed: _openCreateEventSheet,
                        style: ElevatedButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                          backgroundColor: colors.actionBerryBg,
                          foregroundColor: AppColors.white,
                          shape: const RoundedRectangleBorder(
                            borderRadius: AppRadius.roundedLg,
                          ),
                        ),
                        icon: const Icon(Icons.add_rounded),
                        label: const Text(
                          'Create Event',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }

          return RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(eventsHubProvider);
              await ref.read(eventsHubProvider.future);
            },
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
                    100,
                  ),
                  children: [
                    if (hub.settlingEvents.isNotEmpty) ...[
                      _sectionHeader(
                        'Settling Now',
                        hub.settlingEvents.length,
                        colors.warningFg,
                        theme,
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      for (final ev in hub.settlingEvents) ...[
                        _EventCard(
                          event: ev,
                          colors: colors,
                          onTap: () => unawaited(_openEventDetail(ev.id)),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                      ],
                      const SizedBox(height: AppSpacing.md),
                    ],
                    if (hub.openEvents.isNotEmpty) ...[
                      _sectionHeader(
                        'Open Events',
                        hub.openEvents.length,
                        colors.berryFg,
                        theme,
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      for (final ev in hub.openEvents) ...[
                        _EventCard(
                          event: ev,
                          colors: colors,
                          onTap: () => unawaited(_openEventDetail(ev.id)),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                      ],
                      const SizedBox(height: AppSpacing.md),
                    ],
                    if (hub.settledEvents.isNotEmpty) ...[
                      _sectionHeader(
                        'Settled',
                        hub.settledEvents.length,
                        colors.successFg,
                        theme,
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      for (final ev in hub.settledEvents) ...[
                        _EventCard(
                          event: ev,
                          colors: colors,
                          onTap: () => unawaited(_openEventDetail(ev.id)),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                      ],
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _sectionHeader(String title, int count, Color color, ThemeData theme) {
    return Row(
      children: [
        Text(
          title,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w800,
            color: color,
          ),
        ),
        const SizedBox(width: AppSpacing.xs),
        Text(
          '($count)',
          style: theme.textTheme.labelMedium?.copyWith(color: color),
        ),
      ],
    );
  }
}

class _EventCard extends StatelessWidget {
  const new({required this.event, required this.colors, required this.onTap});

  final EventSummaryModel event;
  final AppSemanticColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final statusBadge = switch (event.status) {
      EventStatus.open => (
        label: 'Open',
        bg: colors.berrySoftBg,
        fg: colors.berryFg,
      ),
      EventStatus.settling => (
        label: 'Settling',
        bg: colors.warningSoftBg,
        fg: colors.warningFg,
      ),
      EventStatus.settled => (
        label: 'Settled',
        bg: colors.successSoftBg,
        fg: colors.successFg,
      ),
      EventStatus.cancelled => (
        label: 'Cancelled',
        bg: colors.errorSoftBg,
        fg: colors.errorFg,
      ),
    };

    final netLabel = event.myNetPaise == 0
        ? 'All square'
        : (event.myNetPaise > 0
              ? 'Get ${CurrencyFormatter.formatPaise(event.myNetPaise)}'
              : 'Owe ${CurrencyFormatter.formatPaise(-event.myNetPaise)}');

    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.roundedLg,
        side: BorderSide(color: colors.border),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.roundedLg,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: statusBadge.bg,
                  borderRadius: AppRadius.roundedMd,
                ),
                child: Icon(
                  eventIconForKey(event.iconKey),
                  color: statusBadge.fg,
                  size: 22,
                ),
              ),
              const SizedBox(width: AppSpacing.sm + 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            event.title,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: colors.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.xs + 2),
                        SubscriptionStatusPill(
                          label: statusBadge.label,
                          bg: statusBadge.bg,
                          fg: statusBadge.fg,
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${event.sessionCount} expense(s) · ${event.memberCount} members · $netLabel',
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
                    CurrencyFormatter.formatPaise(event.totalSpendPaise),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: colors.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (event.pendingTransferCount > 0)
                    Text(
                      '${event.pendingTransferCount} pending',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.warningFg,
                        fontWeight: FontWeight.w700,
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

class _CreateEventSheet extends ConsumerStatefulWidget {
  const new();

  @override
  ConsumerState<_CreateEventSheet> createState() => _CreateEventSheetState();
}

class _CreateEventSheetState extends ConsumerState<_CreateEventSheet> {
  static const Uuid _uuid = Uuid();
  final TextEditingController _titleController = TextEditingController();
  String _iconKey = 'trip';
  bool _simplifyDebts = true;
  bool _isSaving = false;
  final List<({String displayName, String phoneNumber})> _members = [];

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  Future<void> _addContacts() async {
    final picked = await ContactPickerSheet.show(
      context,
      existingNamesLower: {
        for (final m in _members) m.displayName.trim().toLowerCase(),
      },
      maxAddCount: (29 - _members.length).clamp(0, 29),
      title: 'Add Event Members',
      emptyActionLabel: 'Select Members',
      manualSubmitLabel: 'Add Member',
    );
    if (picked == null || picked.isEmpty || !mounted) {
      return;
    }
    setState(() {
      for (final c in picked) {
        if (c.phoneNumber.isEmpty) {
          continue;
        }
        if (_members.any((m) => m.phoneNumber == c.phoneNumber)) {
          continue;
        }
        _members.add((displayName: c.displayName, phoneNumber: c.phoneNumber));
      }
    });
  }

  Future<void> _submit() async {
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      SpliqoToast.warning(context, 'Enter an event name.');
      return;
    }
    setState(() => _isSaving = true);
    try {
      final hostName =
          ref.read(authNotifierProvider).user?.displayName.trim() ?? 'Host';
      final detail = await ref
          .read(eventRepositoryProvider)
          .createEvent(
            title: title,
            iconKey: _iconKey,
            simplifyDebts: _simplifyDebts,
            hostDisplayName: hostName.isEmpty ? 'Host' : hostName,
            members: _members,
            idempotencyKey: _uuid.v4(),
          );
      if (mounted) {
        Navigator.of(context).pop(detail);
      }
    } on Failure catch (f) {
      if (mounted) {
        SpliqoToast.error(context, f.message);
      }
    } on Object {
      if (mounted) {
        SpliqoToast.error(context, 'Could not create event.');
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
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        margin: const EdgeInsets.all(AppSpacing.md),
        padding: const EdgeInsets.all(AppSpacing.lg),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: AppRadius.roundedXl,
          border: Border.all(color: colors.border),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Create New Event',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: colors.textPrimary,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                TextField(
                  controller: _titleController,
                  maxLength: 80,
                  decoration: const InputDecoration(
                    labelText: 'Event Name',
                    hintText: "e.g. Munnar Trip, Goori's Birthday",
                    counterText: '',
                  ),
                ),
                const SizedBox(height: AppSpacing.sm + 4),
                Wrap(
                  spacing: AppSpacing.xs + 2,
                  runSpacing: AppSpacing.xs + 2,
                  children: [
                    for (final opt in kEventIconOptions)
                      ChoiceChip(
                        selected: _iconKey == opt.key,
                        avatar: Icon(
                          eventIconForKey(opt.key),
                          size: 16,
                          color: _iconKey == opt.key
                              ? AppColors.white
                              : colors.berryFg,
                        ),
                        selectedColor: colors.actionBerryBg,
                        label: Text(
                          opt.label,
                          style: TextStyle(
                            color: _iconKey == opt.key
                                ? AppColors.white
                                : colors.textPrimary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        onSelected: (_) => setState(() => _iconKey = opt.key),
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _simplifyDebts,
                  onChanged: (v) => setState(() => _simplifyDebts = v),
                  title: const Text(
                    'Simplify Debts',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text(
                    'Minimize total UPI transfers across the group at settlement.',
                  ),
                ),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Members (${_members.length} added)',
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _addContacts,
                      icon: const Icon(
                        Icons.person_add_alt_1_rounded,
                        size: 18,
                      ),
                      label: const Text('Add Contacts'),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.md),
                ElevatedButton(
                  onPressed: _isSaving ? null : _submit,
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                    backgroundColor: colors.actionBerryBg,
                    foregroundColor: AppColors.white,
                    shape: const RoundedRectangleBorder(
                      borderRadius: AppRadius.roundedLg,
                    ),
                  ),
                  child: Text(
                    _isSaving ? 'Creating…' : 'Create Event',
                    style: const TextStyle(fontWeight: FontWeight.w800),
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
