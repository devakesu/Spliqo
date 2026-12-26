import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/session_terminology.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/presentation/widgets/home_split_cards.dart';
import 'package:spliqo/presentation/widgets/participant_avatar.dart';
import 'package:spliqo/presentation/widgets/spliqo_tab_header.dart';
import 'package:spliqo/state/session_providers.dart';

/// Read-only detail view rendered when a user opens a `cancelled` session.
///
/// Shows the cancelled notice alongside the saved bill summary, line items
/// (with who had claimed each), participants, and metadata—never labelling
/// any value as Final or creating payment actions.
class CancelledSessionScaffold extends StatelessWidget {
  const new({required this.state, required this.onBackHome, super.key});

  final SessionRoomState state;
  final VoidCallback onBackHome;

  static const Set<String> _hiddenMetadataKeys = {
    'image_sha256',
    'image_dhash',
    'raw_fingerprint',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final session = state.session;

    if (session == null) {
      return Scaffold(
        backgroundColor: colors.canvas,
        appBar: const SpliqoTabHeader(
          title: AppStrings.terminalCancelledTitle,
          subtitle: 'Read-only',
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  AppStrings.terminalCancelledSubtitle,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                FilledButton.icon(
                  onPressed: onBackHome,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(180, 48),
                    backgroundColor: colors.actionPrimaryBg,
                    foregroundColor: AppColors.white,
                  ),
                  icon: const Icon(Icons.home_rounded, size: 18),
                  label: const Text(AppStrings.backToHomeCTA),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final terms = SessionTerminology(
      session.category,
      billMetadata: session.billMetadata,
    );
    final relUpdated = formatRelativeUpdated(
      session.updatedAt ?? session.createdAt,
    );
    final visibleMeta = session.billMetadata.entries
        .where(
          (e) =>
              e.key.trim().isNotEmpty &&
              !e.key.startsWith('_') &&
              !_hiddenMetadataKeys.contains(e.key.toLowerCase()) &&
              e.value.trim().isNotEmpty,
        )
        .toList();

    return Scaffold(
      backgroundColor: colors.canvas,
      appBar: SpliqoTabHeader(
        title: session.title,
        subtitle: 'Cancelled · Read-only',
        titleMaxLines: 2,
      ),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md + 4,
                AppSpacing.md,
                AppSpacing.md + 4,
                AppSpacing.xl,
              ),
              children: [
                _buildCancelledBanner(
                  theme: theme,
                  colors: colors,
                  session: session,
                  terms: terms,
                  relUpdated: relUpdated,
                ),
                const SizedBox(height: AppSpacing.md),
                _buildBillSummaryCard(theme, colors, session),
                if (session.items.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.md),
                  _buildItemsCard(theme, colors, session, terms),
                ],
                if (state.participants.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.md),
                  _buildParticipantsCard(theme, colors, terms),
                ],
                if (visibleMeta.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.md),
                  _buildMetadataCard(theme, colors, visibleMeta),
                ],
                const SizedBox(height: AppSpacing.lg),
                FilledButton.icon(
                  onPressed: onBackHome,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                    backgroundColor: colors.actionPrimaryBg,
                    foregroundColor: AppColors.white,
                  ),
                  icon: const Icon(Icons.home_rounded, size: 19),
                  label: const Text(AppStrings.backToHomeCTA),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCancelledBanner({
    required ThemeData theme,
    required AppSemanticColors colors,
    required SessionModel session,
    required SessionTerminology terms,
    required String? relUpdated,
  }) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.errorSoftBg,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: colors.errorBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: AppRadius.roundedMd,
              border: Border.all(color: colors.errorBorder),
            ),
            child: Icon(Icons.cancel_outlined, color: colors.errorFg, size: 24),
          ),
          const SizedBox(width: AppSpacing.sm + 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  AppStrings.terminalCancelledTitle,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: colors.textPrimary,
                  ),
                ),
                const SizedBox(height: AppSpacing.xxs + 2),
                Text(
                  AppStrings.terminalCancelledSubtitle,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.textSecondary,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                Wrap(
                  spacing: AppSpacing.xs + 2,
                  runSpacing: AppSpacing.xs,
                  children: [
                    _MetaChip(
                      icon: resolveHomeSessionIcon(session),
                      label: terms.splitNounTitle,
                    ),
                    _MetaChip(
                      icon: Icons.person_outline_rounded,
                      label: 'Host: ${state.hostDisplayName}',
                    ),
                    if (relUpdated != null)
                      _MetaChip(
                        icon: Icons.schedule_rounded,
                        label: relUpdated,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBillSummaryCard(
    ThemeData theme,
    AppSemanticColors colors,
    SessionModel session,
  ) {
    final rows = <(String, String)>[
      ('Subtotal', CurrencyFormatter.formatPaise(session.subtotalPaise)),
      if (session.taxPaise > 0)
        ('Tax / GST', CurrencyFormatter.formatPaise(session.taxPaise)),
      if (session.serviceChargePaise > 0)
        (
          'Service Charge',
          CurrencyFormatter.formatPaise(session.serviceChargePaise),
        ),
      if (session.discountPaise > 0)
        (
          'Discount',
          '−${CurrencyFormatter.formatPaise(session.discountPaise)}',
        ),
      if (session.roundOffPaise != 0)
        (
          'Round-off',
          session.roundOffPaise > 0
              ? '+${CurrencyFormatter.formatPaise(session.roundOffPaise)}'
              : '−${CurrencyFormatter.formatPaise(session.roundOffPaise.abs())}',
        ),
    ];

    return _SectionCard(
      icon: Icons.receipt_long_rounded,
      title: 'Bill Summary',
      trailing: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: 3,
        ),
        decoration: BoxDecoration(
          color: colors.neutralBadgeBg,
          borderRadius: AppRadius.roundedFull,
        ),
        child: Text(
          AppStrings.activityStatusCancelled,
          style: theme.textTheme.labelSmall?.copyWith(
            color: colors.neutralBadgeFg,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
      child: Column(
        children: [
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.xs + 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      row.$1,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  ),
                  Text(
                    row.$2,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          Divider(height: AppSpacing.md, color: colors.border),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Bill Total',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: colors.textPrimary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Text(
                CurrencyFormatter.formatPaise(session.totalPaise),
                style: theme.textTheme.titleMedium?.copyWith(
                  color: colors.textPrimary,
                  fontWeight: FontWeight.w900,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildItemsCard(
    ThemeData theme,
    AppSemanticColors colors,
    SessionModel session,
    SessionTerminology terms,
  ) {
    final title = switch (session.category) {
      SessionCategory.travelRide => 'Route & Stops',
      SessionCategory.travelTransit => 'Tickets',
      SessionCategory.otherTicket => 'Tickets & Add-ons',
      SessionCategory.subscription => 'Cycle Item',
      SessionCategory.food || SessionCategory.otherPurchase => 'Items',
    };

    return _SectionCard(
      icon: terms.itemIcon,
      title: '$title (${session.items.length})',
      child: Column(
        children: [
          for (var i = 0; i < session.items.length; i++) ...[
            if (i > 0) Divider(height: AppSpacing.md, color: colors.border),
            Builder(
              builder: (_) {
                final item = session.items[i];
                final claimants = state.getClaimantsForItem(item.id);
                final claimantLabel = item.isSharedFee
                    ? 'Shared fee'
                    : (claimants.isEmpty
                          ? 'Unclaimed'
                          : claimants.map((p) => p.displayName).join(', '));
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.name,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colors.textPrimary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            claimantLabel,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: claimants.isEmpty && !item.isSharedFee
                                  ? colors.textMuted
                                  : colors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Text(
                      CurrencyFormatter.formatPaise(item.pricePaise),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.textPrimary,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildParticipantsCard(
    ThemeData theme,
    AppSemanticColors colors,
    SessionTerminology terms,
  ) {
    return _SectionCard(
      icon: Icons.group_rounded,
      title: '${terms.peopleSectionTitle} (${state.participants.length})',
      child: Column(
        children: [
          for (var i = 0; i < state.participants.length; i++) ...[
            if (i > 0) const SizedBox(height: AppSpacing.sm),
            Builder(
              builder: (_) {
                final p = state.participants[i];
                final isHost = p.role == ParticipantRole.host;
                return Row(
                  children: [
                    ParticipantAvatar(
                      seed: p.avatarSeed,
                      displayName: p.displayName,
                      isHost: isHost,
                      radius: 17,
                    ),
                    const SizedBox(width: AppSpacing.sm + 2),
                    Expanded(
                      child: Text(
                        p.displayName,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: isHost
                            ? colors.warningBadgeBg
                            : colors.neutralBadgeBg,
                        borderRadius: AppRadius.roundedFull,
                      ),
                      child: Text(
                        isHost
                            ? AppStrings.activeSplitHostBadge
                            : (p.isSelectionCompleted ? 'Done' : 'Not done'),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: isHost
                              ? colors.warningFg
                              : colors.neutralBadgeFg,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMetadataCard(
    ThemeData theme,
    AppSemanticColors colors,
    List<MapEntry<String, String>> entries,
  ) {
    return _SectionCard(
      icon: Icons.info_outline_rounded,
      title: 'Details',
      child: Column(
        children: [
          for (var i = 0; i < entries.length; i++) ...[
            if (i > 0) const SizedBox(height: AppSpacing.xs + 2),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 2,
                  child: Text(
                    entries[i].key,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.textMuted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  flex: 3,
                  child: Text(
                    entries[i].value,
                    textAlign: TextAlign.right,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const new({
    required this.icon,
    required this.title,
    required this.child,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: colors.textSecondary),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: colors.textPrimary,
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: AppSpacing.sm + 4),
          child,
        ],
      ),
    );
  }
}

class _MetaChip extends StatelessWidget {
  const new({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: 4,
      ),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedFull,
        border: Border.all(color: colors.errorBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: colors.textSecondary),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
