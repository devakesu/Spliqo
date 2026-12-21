import 'dart:async';

import 'package:flutter/material.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/presentation/widgets/participant_avatar.dart';

/// Modal bottom sheet for host resolution of unclaimed items (STANDARDS.md §3.5).
///
/// Features rounded selectable item cards with modern circular check indicators,
/// distinct colored allocation action cards with icons, and food-icon avatars
/// inside the participant picker.
class ResolveUnclaimedSheet extends StatefulWidget {
  const new({
    required this.unclaimedItems,
    required this.participants,
    required this.onResolve,
    this.currentParticipantId,
    super.key,
  });

  final List<BillItemModel> unclaimedItems;
  final List<ParticipantModel> participants;
  final String? currentParticipantId;
  final Future<void> Function({
    required String action,
    String? targetParticipantId,
    List<String>? itemIds,
  })
  onResolve;

  @override
  State<ResolveUnclaimedSheet> createState() => _ResolveUnclaimedSheetState();
}

class _ResolveUnclaimedSheetState extends State<ResolveUnclaimedSheet> {
  late Set<String> _selectedItemIds;
  String? _selectedParticipantId;
  String? _activeAction;
  String? _errorMessage;

  bool get _isSubmitting => _activeAction != null;

  @override
  void initState() {
    super.initState();
    _selectedItemIds = widget.unclaimedItems.map((i) => i.id).toSet();
    if (widget.participants.isNotEmpty) {
      _selectedParticipantId = widget.participants.first.id;
    }
  }

  int get _selectedTotalPaise => widget.unclaimedItems
      .where((i) => _selectedItemIds.contains(i.id))
      .fold(0, (sum, i) => sum + i.pricePaise);

  void _toggleSelectAll() {
    setState(() {
      if (_selectedItemIds.length == widget.unclaimedItems.length) {
        _selectedItemIds.clear();
      } else {
        _selectedItemIds = widget.unclaimedItems.map((i) => i.id).toSet();
      }
    });
  }

  void _toggleItem(String itemId) {
    if (_isSubmitting) {
      return;
    }
    unawaited(HapticFeedbackService.selection());
    setState(() {
      if (_selectedItemIds.contains(itemId)) {
        _selectedItemIds.remove(itemId);
      } else {
        _selectedItemIds.add(itemId);
      }
    });
  }

  Future<void> _openParticipantPicker() async {
    if (_isSubmitting || widget.participants.isEmpty) {
      return;
    }
    unawaited(HapticFeedbackService.selection());
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ParticipantPickerSheet(
        participants: widget.participants,
        selectedParticipantId: _selectedParticipantId,
        currentParticipantId: widget.currentParticipantId,
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        _selectedParticipantId = picked;
      });
    }
  }

  Future<void> _submit(String action) async {
    if (_selectedItemIds.isEmpty || _isSubmitting) {
      if (_selectedItemIds.isEmpty) {
        setState(() {
          _errorMessage = 'Please select at least one item to resolve.';
        });
      }
      return;
    }

    setState(() {
      _activeAction = action;
      _errorMessage = null;
    });

    unawaited(HapticFeedbackService.impact());

    try {
      await widget.onResolve(
        action: action,
        targetParticipantId: _selectedParticipantId,
        itemIds: _selectedItemIds.toList(),
      );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString();
          _activeAction = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final allSelected =
        _selectedItemIds.length == widget.unclaimedItems.length &&
        widget.unclaimedItems.isNotEmpty;
    final participantCount = widget.participants.isEmpty
        ? 1
        : widget.participants.length;
    final perPersonSplitPaise = _selectedTotalPaise ~/ participantCount;

    return PopScope(
      canPop: !_isSubmitting,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(AppRadius.xl),
          ),
          border: Border(top: BorderSide(color: colors.border)),
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.88,
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md + 4,
                AppSpacing.sm + 4,
                AppSpacing.md + 4,
                AppSpacing.md,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Grab handle
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: colors.dragHandle,
                        borderRadius: AppRadius.roundedFull,
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),

                  // Header
                  Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: colors.warningSoftBg,
                          borderRadius: AppRadius.roundedSm,
                          border: Border.all(color: colors.warningBorder),
                        ),
                        child: Icon(
                          Icons.warning_amber_rounded,
                          color: colors.warningFg,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm + 2),
                      Expanded(
                        child: Text(
                          'Unresolved Items (${widget.unclaimedItems.length})',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: colors.textPrimary,
                            letterSpacing: -0.2,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: _isSubmitting ? null : _toggleSelectAll,
                        style: TextButton.styleFrom(
                          foregroundColor: colors.primaryFg,
                          backgroundColor: colors.primarySoftBg,
                          minimumSize: const Size(48, 36),
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm + 4,
                          ),
                          shape: const RoundedRectangleBorder(
                            borderRadius: AppRadius.roundedFull,
                          ),
                        ),
                        child: Text(
                          allSelected ? 'Deselect All' : 'Select All',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.sm),

                  // Selected summary strip
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm + 4,
                      vertical: AppSpacing.xs + 4,
                    ),
                    decoration: BoxDecoration(
                      color: colors.surfaceVariant,
                      borderRadius: AppRadius.roundedMd,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.checklist_rounded,
                          size: 16,
                          color: colors.textSecondary,
                        ),
                        const SizedBox(width: AppSpacing.xs + 2),
                        Expanded(
                          child: Text(
                            'Selected: ${_selectedItemIds.length} items (${CurrencyFormatter.formatPaise(_selectedTotalPaise)})',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: colors.textPrimary,
                              fontWeight: FontWeight.w700,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  if (_errorMessage != null) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.sm),
                      decoration: BoxDecoration(
                        color: colors.errorSoftBg,
                        borderRadius: AppRadius.roundedSm,
                        border: Border.all(color: colors.errorBorder),
                      ),
                      child: Text(
                        _errorMessage!,
                        style: TextStyle(color: colors.errorFg, fontSize: 12),
                      ),
                    ),
                  ],
                  const SizedBox(height: AppSpacing.sm + 2),

                  // Unified scrollable area for items + allocation actions so
                  // neither section gets squeezed on compact viewports.
                  Flexible(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ListView.separated(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            itemCount: widget.unclaimedItems.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: AppSpacing.xs + 2),
                            itemBuilder: (context, index) {
                              final item = widget.unclaimedItems[index];
                              final isChecked = _selectedItemIds.contains(
                                item.id,
                              );

                              return Semantics(
                                checked: isChecked,
                                child: Material(
                                  color: isChecked
                                      ? colors.primarySoftBg
                                      : colors.surfaceVariant,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: AppRadius.roundedMd,
                                    side: BorderSide(
                                      color: isChecked
                                          ? colors.primaryBorder
                                          : colors.border,
                                      width: isChecked ? 1.3 : 1,
                                    ),
                                  ),
                                  child: InkWell(
                                    onTap: () => _toggleItem(item.id),
                                    borderRadius: AppRadius.roundedMd,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: AppSpacing.sm + 4,
                                        vertical: AppSpacing.sm + 2,
                                      ),
                                      child: Row(
                                        children: [
                                          AnimatedContainer(
                                            duration: disableAnimations
                                                ? Duration.zero
                                                : const Duration(
                                                    milliseconds: 160,
                                                  ),
                                            width: 24,
                                            height: 24,
                                            decoration: BoxDecoration(
                                              color: isChecked
                                                  ? colors.primaryFg
                                                  : colors.surface,
                                              shape: BoxShape.circle,
                                              border: Border.all(
                                                color: isChecked
                                                    ? colors.primaryFg
                                                    : colors.borderStrong,
                                                width: 1.5,
                                              ),
                                            ),
                                            child: isChecked
                                                ? const Icon(
                                                    Icons.check_rounded,
                                                    size: 15,
                                                    color: AppColors.white,
                                                  )
                                                : null,
                                          ),
                                          const SizedBox(
                                            width: AppSpacing.sm + 4,
                                          ),
                                          Expanded(
                                            child: Text(
                                              item.name,
                                              style: theme.textTheme.bodyMedium
                                                  ?.copyWith(
                                                    fontWeight: isChecked
                                                        ? FontWeight.w700
                                                        : FontWeight.w600,
                                                    color: colors.textPrimary,
                                                  ),
                                            ),
                                          ),
                                          const SizedBox(width: AppSpacing.sm),
                                          Text(
                                            CurrencyFormatter.formatPaise(
                                              item.pricePaise,
                                            ),
                                            style: theme.textTheme.titleSmall
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w800,
                                                  color: isChecked
                                                      ? colors.primaryFg
                                                      : colors.textPrimary,
                                                  fontFeatures: const [
                                                    FontFeature.tabularFigures(),
                                                  ],
                                                ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),

                          const SizedBox(height: AppSpacing.md),

                          // Actions header
                          Text(
                            'Choose Allocation Action',
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: colors.textSecondary,
                              letterSpacing: 0.3,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.sm),

                          // 1. Split equally (ocean blue tonal card)
                          _ActionOptionCard(
                            icon: Icons.call_split_rounded,
                            title: 'Split Among All Participants',
                            subtitle: _activeAction == 'split_all'
                                ? 'Updating split…'
                                : 'Divides ${CurrencyFormatter.formatPaise(_selectedTotalPaise)} equally (~${CurrencyFormatter.formatPaise(perPersonSplitPaise)} each for $participantCount people)',
                            bgColor: colors.infoSoftBg,
                            borderColor: colors.infoBorder,
                            accentColor: colors.infoFg,
                            isLoading: _activeAction == 'split_all',
                            isDimmed:
                                _isSubmitting && _activeAction != 'split_all',
                            showChevron: !_isSubmitting,
                            onTap: _isSubmitting || _selectedItemIds.isEmpty
                                ? null
                                : () => _submit('split_all'),
                          ),
                          const SizedBox(height: AppSpacing.sm),

                          // 2. Host absorbs (teal tonal card)
                          _ActionOptionCard(
                            icon: Icons.shield_outlined,
                            title: 'Host Absorbs Unclaimed',
                            subtitle: _activeAction == 'host_absorb'
                                ? 'Updating split…'
                                : 'Host covers ${CurrencyFormatter.formatPaise(_selectedTotalPaise)} directly.',
                            bgColor: colors.tealSoftBg,
                            borderColor: colors.tealBorder,
                            accentColor: colors.tealFg,
                            isLoading: _activeAction == 'host_absorb',
                            isDimmed:
                                _isSubmitting && _activeAction != 'host_absorb',
                            showChevron: !_isSubmitting,
                            onTap: _isSubmitting || _selectedItemIds.isEmpty
                                ? null
                                : () => _submit('host_absorb'),
                          ),

                          // 3. Assign to specific person (spaced divider + modern picker sheet)
                          if (widget.participants.isNotEmpty) ...[
                            const SizedBox(height: AppSpacing.md),
                            Row(
                              children: [
                                Expanded(
                                  child: Divider(
                                    height: 1,
                                    color: colors.border,
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: AppSpacing.sm + 2,
                                  ),
                                  child: Text(
                                    'OR ASSIGN TO ONE PERSON',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.5,
                                      color: colors.textMuted,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Divider(
                                    height: 1,
                                    color: colors.border,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: AppSpacing.sm + 4),
                            Builder(
                              builder: (context) {
                                final selectedParticipant = widget.participants
                                    .firstWhere(
                                      (p) => p.id == _selectedParticipantId,
                                      orElse: () => widget.participants.first,
                                    );
                                final isSelectedYou =
                                    selectedParticipant.id ==
                                    widget.currentParticipantId;
                                final isSelectedHost =
                                    selectedParticipant.role ==
                                    ParticipantRole.host;

                                return Opacity(
                                  opacity:
                                      _isSubmitting &&
                                          _activeAction !=
                                              'assign_to_participant'
                                      ? 0.55
                                      : 1,
                                  child: Container(
                                    padding: const EdgeInsets.all(
                                      AppSpacing.sm + 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: colors.secondarySoftBg,
                                      borderRadius: AppRadius.roundedLg,
                                      border: Border.all(
                                        color: colors.secondaryBorder,
                                      ),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        Row(
                                          children: [
                                            const Icon(
                                              Icons.person_outline_rounded,
                                              size: 16,
                                              color: AppColors.terracotta,
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              'Assign to specific participant',
                                              style: theme.textTheme.labelMedium
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.w800,
                                                    color: colors.textPrimary,
                                                  ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: AppSpacing.sm),
                                        Semantics(
                                          button: true,
                                          label:
                                              'Select participant to assign, currently ${selectedParticipant.displayName}',
                                          child: Material(
                                            color: colors.surface,
                                            shape: RoundedRectangleBorder(
                                              borderRadius: AppRadius.roundedMd,
                                              side: BorderSide(
                                                color: colors.secondaryBorder,
                                                width: 1.2,
                                              ),
                                            ),
                                            child: InkWell(
                                              onTap: _isSubmitting
                                                  ? null
                                                  : _openParticipantPicker,
                                              borderRadius: AppRadius.roundedMd,
                                              child: ConstrainedBox(
                                                constraints:
                                                    const BoxConstraints(
                                                      minHeight: 56,
                                                    ),
                                                child: Padding(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal:
                                                            AppSpacing.sm + 4,
                                                        vertical: AppSpacing.sm,
                                                      ),
                                                  child: Row(
                                                    children: [
                                                      ParticipantAvatar(
                                                        seed:
                                                            selectedParticipant
                                                                .userId
                                                                .isNotEmpty
                                                            ? selectedParticipant
                                                                  .userId
                                                            : selectedParticipant
                                                                  .id,
                                                        displayName:
                                                            selectedParticipant
                                                                .displayName,
                                                        isHost: isSelectedHost,
                                                        radius: 17,
                                                      ),
                                                      const SizedBox(
                                                        width:
                                                            AppSpacing.sm + 2,
                                                      ),
                                                      Expanded(
                                                        child: Wrap(
                                                          spacing:
                                                              AppSpacing.xs + 2,
                                                          runSpacing: 2,
                                                          crossAxisAlignment:
                                                              WrapCrossAlignment
                                                                  .center,
                                                          children: [
                                                            Text(
                                                              selectedParticipant
                                                                  .displayName,
                                                              style: theme
                                                                  .textTheme
                                                                  .bodyMedium
                                                                  ?.copyWith(
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .w700,
                                                                    color: colors
                                                                        .textPrimary,
                                                                  ),
                                                            ),
                                                            if (isSelectedYou)
                                                              Text(
                                                                '(You)',
                                                                style: theme
                                                                    .textTheme
                                                                    .labelSmall
                                                                    ?.copyWith(
                                                                      fontWeight:
                                                                          FontWeight
                                                                              .w800,
                                                                      color: colors
                                                                          .primaryFg,
                                                                    ),
                                                              ),
                                                            if (isSelectedHost)
                                                              Container(
                                                                padding:
                                                                    const EdgeInsets.symmetric(
                                                                      horizontal:
                                                                          6,
                                                                      vertical:
                                                                          1,
                                                                    ),
                                                                decoration: BoxDecoration(
                                                                  color: colors
                                                                      .warningBadgeBg,
                                                                  borderRadius:
                                                                      AppRadius
                                                                          .roundedSm,
                                                                ),
                                                                child: Text(
                                                                  'Host',
                                                                  style: TextStyle(
                                                                    fontSize:
                                                                        10,
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .w800,
                                                                    color: colors
                                                                        .warningFg,
                                                                  ),
                                                                ),
                                                              ),
                                                          ],
                                                        ),
                                                      ),
                                                      const SizedBox(
                                                        width: AppSpacing.xs,
                                                      ),
                                                      Icon(
                                                        Icons
                                                            .unfold_more_rounded,
                                                        size: 20,
                                                        color: colors
                                                            .textSecondary,
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                        if (_selectedParticipantId != null) ...[
                                          const SizedBox(
                                            height: AppSpacing.sm + 2,
                                          ),
                                          ElevatedButton.icon(
                                            onPressed:
                                                _isSubmitting ||
                                                    _selectedItemIds.isEmpty
                                                ? null
                                                : () => _submit(
                                                    'assign_to_participant',
                                                  ),
                                            style: ElevatedButton.styleFrom(
                                              minimumSize:
                                                  const Size.fromHeight(48),
                                              backgroundColor:
                                                  AppColors.terracotta,
                                              foregroundColor: AppColors.white,
                                              shape:
                                                  const RoundedRectangleBorder(
                                                    borderRadius:
                                                        AppRadius.roundedMd,
                                                  ),
                                            ),
                                            icon:
                                                _activeAction ==
                                                    'assign_to_participant'
                                                ? SizedBox(
                                                    width: 18,
                                                    height: 18,
                                                    child:
                                                        CircularProgressIndicator(
                                                          strokeWidth: 2,
                                                          value:
                                                              disableAnimations
                                                              ? 0.65
                                                              : null,
                                                          color:
                                                              AppColors.white,
                                                        ),
                                                  )
                                                : const Icon(
                                                    Icons
                                                        .person_add_alt_1_rounded,
                                                    size: 18,
                                                  ),
                                            label: Text(
                                              _activeAction ==
                                                      'assign_to_participant'
                                                  ? 'Assigning…'
                                                  : 'Confirm Assignment to Participant',
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ],
                        ],
                      ),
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
}

class _ParticipantPickerSheet extends StatefulWidget {
  const new({
    required this.participants,
    required this.selectedParticipantId,
    this.currentParticipantId,
  });

  final List<ParticipantModel> participants;
  final String? selectedParticipantId;
  final String? currentParticipantId;

  @override
  State<_ParticipantPickerSheet> createState() =>
      _ParticipantPickerSheetState();
}

class _ParticipantPickerSheetState extends State<_ParticipantPickerSheet> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final showSearch = widget.participants.length > 6;
    final trimmedQuery = _query.trim().toLowerCase();
    final filtered = trimmedQuery.isEmpty
        ? widget.participants
        : widget.participants
              .where((p) => p.displayName.toLowerCase().contains(trimmedQuery))
              .toList();

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AppRadius.xl),
        ),
        border: Border(top: BorderSide(color: colors.border)),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.72,
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              AppSpacing.md + 4,
              AppSpacing.sm + 4,
              AppSpacing.md + 4,
              AppSpacing.md + MediaQuery.viewInsetsOf(context).bottom,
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
                      color: colors.dragHandle,
                      borderRadius: AppRadius.roundedFull,
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: colors.secondarySoftBg,
                        borderRadius: AppRadius.roundedSm,
                        border: Border.all(color: colors.secondaryBorder),
                      ),
                      child: const Icon(
                        Icons.person_search_rounded,
                        color: AppColors.terracotta,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm + 2),
                    Expanded(
                      child: Text(
                        'Select Participant',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: colors.textPrimary,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm + 2,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: colors.surfaceVariant,
                        borderRadius: AppRadius.roundedFull,
                      ),
                      child: Text(
                        '${widget.participants.length}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: colors.textSecondary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
                if (showSearch) ...[
                  const SizedBox(height: AppSpacing.sm + 4),
                  TextField(
                    controller: _searchController,
                    onChanged: (value) => setState(() => _query = value),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: colors.surfaceVariant,
                      hintText: 'Search participant…',
                      prefixIcon: const Icon(Icons.search_rounded, size: 20),
                      border: OutlineInputBorder(
                        borderRadius: AppRadius.roundedMd,
                        borderSide: BorderSide(color: colors.border),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: AppRadius.roundedMd,
                        borderSide: BorderSide(color: colors.border),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.md),
                if (filtered.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: AppSpacing.lg,
                    ),
                    child: Center(
                      child: Text(
                        'No participants match "$_query".',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: filtered.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(height: AppSpacing.xs + 4),
                      itemBuilder: (context, index) {
                        final p = filtered[index];
                        final isSelected = p.id == widget.selectedParticipantId;
                        final isYou = p.id == widget.currentParticipantId;
                        final isHost = p.role == ParticipantRole.host;

                        return Semantics(
                          button: true,
                          selected: isSelected,
                          child: Material(
                            color: isSelected
                                ? colors.primarySoftBg
                                : colors.surfaceVariant,
                            shape: RoundedRectangleBorder(
                              borderRadius: AppRadius.roundedLg,
                              side: BorderSide(
                                color: isSelected
                                    ? colors.primaryBorder
                                    : colors.border,
                                width: isSelected ? 1.4 : 1,
                              ),
                            ),
                            child: InkWell(
                              onTap: () {
                                unawaited(HapticFeedbackService.selection());
                                Navigator.of(context).pop(p.id);
                              },
                              borderRadius: AppRadius.roundedLg,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minHeight: 58,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: AppSpacing.md - 2,
                                    vertical: AppSpacing.sm + 2,
                                  ),
                                  child: Row(
                                    children: [
                                      ParticipantAvatar(
                                        seed: p.userId.isNotEmpty
                                            ? p.userId
                                            : p.id,
                                        displayName: p.displayName,
                                        isHost: isHost,
                                        radius: 19,
                                      ),
                                      const SizedBox(width: AppSpacing.sm + 4),
                                      Expanded(
                                        child: Wrap(
                                          spacing: AppSpacing.xs + 2,
                                          runSpacing: 2,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [
                                            Text(
                                              p.displayName,
                                              style: theme.textTheme.titleSmall
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.w700,
                                                    color: colors.textPrimary,
                                                  ),
                                            ),
                                            if (isYou)
                                              Text(
                                                '(You)',
                                                style: theme
                                                    .textTheme
                                                    .labelSmall
                                                    ?.copyWith(
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      color: colors.primaryFg,
                                                    ),
                                              ),
                                            if (isHost)
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 6,
                                                      vertical: 1,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: colors.warningBadgeBg,
                                                  borderRadius:
                                                      AppRadius.roundedSm,
                                                ),
                                                child: Text(
                                                  'Host',
                                                  style: TextStyle(
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.w800,
                                                    color: colors.warningFg,
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: AppSpacing.sm),
                                      Container(
                                        width: 24,
                                        height: 24,
                                        decoration: BoxDecoration(
                                          color: isSelected
                                              ? colors.primaryFg
                                              : colors.surface,
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: isSelected
                                                ? colors.primaryFg
                                                : colors.borderStrong,
                                            width: 1.5,
                                          ),
                                        ),
                                        child: isSelected
                                            ? const Icon(
                                                Icons.check_rounded,
                                                size: 15,
                                                color: AppColors.white,
                                              )
                                            : null,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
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

class _ActionOptionCard extends StatelessWidget {
  const new({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.bgColor,
    required this.borderColor,
    required this.accentColor,
    required this.isLoading,
    required this.isDimmed,
    required this.showChevron,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color bgColor;
  final Color borderColor;
  final Color accentColor;
  final bool isLoading;
  final bool isDimmed;
  final bool showChevron;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    return Opacity(
      opacity: isDimmed ? 0.55 : 1,
      child: Material(
        color: bgColor,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.roundedLg,
          side: BorderSide(color: borderColor),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: AppRadius.roundedLg,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm + 6,
              vertical: AppSpacing.sm + 4,
            ),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: AppRadius.roundedSm,
                    border: Border.all(color: borderColor),
                  ),
                  child: Icon(icon, size: 19, color: accentColor),
                ),
                const SizedBox(width: AppSpacing.sm + 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: colors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.textSecondary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                if (isLoading)
                  SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      value: disableAnimations ? 0.65 : null,
                      color: accentColor,
                    ),
                  )
                else if (showChevron)
                  Icon(
                    Icons.chevron_right_rounded,
                    color: accentColor,
                    size: 22,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
