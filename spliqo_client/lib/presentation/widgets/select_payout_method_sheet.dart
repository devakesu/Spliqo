import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/core/validation/auth_validators.dart';
import 'package:spliqo/domain/models/payment_intent.dart';
import 'package:spliqo/domain/models/payout_profile.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/state/payout_profile_provider.dart';

class _SavedPayoutOption {
  const new({required this.type, required this.value, required this.label});

  final PayoutMethodType type;
  final String value;
  final String label;
}

/// Modal bottom sheet letting the host choose the SINGLE payout method
/// (1 UPI ID or 1 UPI mobile number) shown to participants for a session.
///
/// New custom values are automatically saved to the host's profile by the
/// backend during finalisation.
class SelectPayoutMethodSheet extends ConsumerStatefulWidget {
  const new({
    required this.onConfirm,
    this.title = 'Where do you want to receive Payments?',
    this.subtitle =
        'Participants will only see this one method for this split.',
    this.confirmLabel = 'Finalise Bill & Generate Shares',
    this.submittingLabel = 'Finalising…',
    this.confirmIcon = Icons.verified_rounded,
    this.autoSelectOnTap = false,
    super.key,
  });

  final Future<void> Function({
    required PayoutMethodType type,
    required String value,
  })
  onConfirm;
  final String title;
  final String subtitle;
  final String confirmLabel;
  final String submittingLabel;
  final IconData confirmIcon;
  final bool autoSelectOnTap;

  static Future<bool?> show(
    BuildContext context, {
    required Future<void> Function({
      required PayoutMethodType type,
      required String value,
    })
    onConfirm,
    String title = 'Where do you want to receive Payments?',
    String subtitle =
        'Participants will only see this one method for this split.',
    String confirmLabel = 'Finalise Bill & Generate Shares',
    String submittingLabel = 'Finalising…',
    IconData confirmIcon = Icons.verified_rounded,
    bool autoSelectOnTap = false,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => SelectPayoutMethodSheet(
        onConfirm: onConfirm,
        title: title,
        subtitle: subtitle,
        confirmLabel: confirmLabel,
        submittingLabel: submittingLabel,
        confirmIcon: confirmIcon,
        autoSelectOnTap: autoSelectOnTap,
      ),
    );
  }

  @override
  ConsumerState<SelectPayoutMethodSheet> createState() =>
      _SelectPayoutMethodSheetState();
}

class _SelectPayoutMethodSheetState
    extends ConsumerState<SelectPayoutMethodSheet> {
  final TextEditingController _customController = TextEditingController();
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  bool _initializedSelection = false;
  int? _selectedSavedIndex;
  bool _useCustom = false;
  PayoutMethodType _customType = PayoutMethodType.upiId;
  bool _isSubmitting = false;
  bool _hasAttemptedSubmit = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final existing = ref.read(payoutProfileProvider);
      if (existing.profile == null && !existing.isLoading) {
        unawaited(ref.read(payoutProfileProvider.notifier).loadProfile());
      } else if (existing.profile != null) {
        _syncInitialSelection(existing.profile!);
      }
    });
  }

  @override
  void dispose() {
    _customController.dispose();
    super.dispose();
  }

  List<_SavedPayoutOption> _buildSavedOptions(PayoutProfileModel? profile) {
    if (profile == null) {
      return const <_SavedPayoutOption>[];
    }
    final options = <_SavedPayoutOption>[];
    for (final vpa in profile.upiIds) {
      final clean = vpa.trim();
      if (clean.isNotEmpty) {
        options.add(
          _SavedPayoutOption(
            type: PayoutMethodType.upiId,
            value: clean,
            label: 'UPI ID',
          ),
        );
      }
    }
    final mobile = profile.tenDigitMobile;
    if (mobile.isNotEmpty) {
      options.add(
        _SavedPayoutOption(
          type: PayoutMethodType.upiPhone,
          value: mobile,
          label: 'UPI Mobile',
        ),
      );
    }
    return options;
  }

  void _syncInitialSelection(PayoutProfileModel profile) {
    if (_initializedSelection) {
      return;
    }
    _initializedSelection = true;
    final options = _buildSavedOptions(profile);
    if (options.isNotEmpty) {
      _selectedSavedIndex = 0;
      _useCustom = false;
    } else {
      _selectedSavedIndex = null;
      _useCustom = true;
    }
  }

  String? _validateCustomValue(String? raw) {
    if (_customType == PayoutMethodType.upiId) {
      return AuthValidators.validateUpiId(raw, required: true);
    }
    final digits = (raw ?? '').replaceAll(RegExp(r'[\s\-()]+'), '').trim();
    if (!RegExp(r'^[6-9]\d{9}$').hasMatch(digits)) {
      return 'Enter a valid 10-digit Indian mobile number.';
    }
    return null;
  }

  Future<void> _submit(List<_SavedPayoutOption> savedOptions) async {
    if (_isSubmitting) {
      return;
    }
    final PayoutMethodType type;
    final String value;

    if (_useCustom || savedOptions.isEmpty) {
      if (!_hasAttemptedSubmit) {
        setState(() => _hasAttemptedSubmit = true);
      }
      if (!(_formKey.currentState?.validate() ?? false)) {
        return;
      }
      type = _customType;
      final raw = _customController.text.trim();
      value = _customType == PayoutMethodType.upiId
          ? raw.toLowerCase()
          : AuthValidators.normalizePhoneE164(raw);
    } else {
      final idx = _selectedSavedIndex ?? 0;
      if (idx < 0 || idx >= savedOptions.length) {
        setState(() => _errorMessage = 'Please select a payout method.');
        return;
      }
      final picked = savedOptions[idx];
      type = picked.type;
      value = picked.type == PayoutMethodType.upiId
          ? picked.value.trim().toLowerCase()
          : AuthValidators.normalizePhoneE164(picked.value);
    }

    unawaited(HapticFeedbackService.impact());
    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      await widget.onConfirm(type: type, value: value);
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _errorMessage = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final payoutState = ref.watch(payoutProfileProvider);
    final savedOptions = _buildSavedOptions(payoutState.profile);

    if (!_initializedSelection && !payoutState.isLoading) {
      if (payoutState.profile != null) {
        _syncInitialSelection(payoutState.profile!);
      } else if (payoutState.errorMessage != null) {
        _initializedSelection = true;
        _useCustom = true;
      }
    }

    final showingCustom = _useCustom || savedOptions.isEmpty;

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

                  // Header
                  Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: colors.primarySoftBg,
                          borderRadius: AppRadius.roundedMd,
                          border: Border.all(color: colors.primaryBorder),
                        ),
                        child: Icon(
                          Icons.account_balance_wallet_rounded,
                          color: colors.primaryFg,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm + 4),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.title,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: colors.textPrimary,
                              ),
                            ),
                            Text(
                              widget.subtitle,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: _isSubmitting
                            ? null
                            : () => Navigator.of(context).pop(false),
                        tooltip: 'Close',
                        icon: Icon(
                          Icons.close_rounded,
                          color: colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),

                  if (_errorMessage != null) ...[
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.sm + 2),
                      decoration: BoxDecoration(
                        color: colors.errorSoftBg,
                        borderRadius: AppRadius.roundedMd,
                        border: Border.all(color: colors.errorBorder),
                      ),
                      child: Text(
                        _errorMessage!,
                        style: TextStyle(
                          color: colors.errorFg,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm + 2),
                  ],

                  Flexible(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (payoutState.isLoading &&
                              payoutState.profile == null)
                            const Padding(
                              padding: EdgeInsets.symmetric(
                                vertical: AppSpacing.xl,
                              ),
                              child: Center(
                                child: SpliqoProgressIndicator(size: 32),
                              ),
                            )
                          else ...[
                            if (savedOptions.isNotEmpty) ...[
                              Text(
                                'SAVED METHODS',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  color: colors.textSecondary,
                                  letterSpacing: 0.4,
                                ),
                              ),
                              const SizedBox(height: AppSpacing.xs + 4),
                              for (var i = 0; i < savedOptions.length; i++) ...[
                                if (i > 0)
                                  const SizedBox(height: AppSpacing.xs + 2),
                                _MethodOptionCard(
                                  icon:
                                      savedOptions[i].type ==
                                          PayoutMethodType.upiId
                                      ? Icons.alternate_email_rounded
                                      : Icons.phone_android_rounded,
                                  value: savedOptions[i].value,
                                  tag: savedOptions[i].label,
                                  isSelected:
                                      !_useCustom && _selectedSavedIndex == i,
                                  onTap: _isSubmitting
                                      ? null
                                      : () {
                                          unawaited(
                                            HapticFeedbackService.selection(),
                                          );
                                          setState(() {
                                            _useCustom = false;
                                            _selectedSavedIndex = i;
                                            _errorMessage = null;
                                          });
                                          if (widget.autoSelectOnTap) {
                                            unawaited(_submit(savedOptions));
                                          }
                                        },
                                ),
                              ],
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
                                      'OR ENTER NEW',
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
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
                              const SizedBox(height: AppSpacing.sm + 2),
                            ],

                            // Custom Method Section
                            Material(
                              color: showingCustom
                                  ? colors.primarySoftBg
                                  : colors.surfaceVariant,
                              shape: RoundedRectangleBorder(
                                borderRadius: AppRadius.roundedLg,
                                side: BorderSide(
                                  color: showingCustom
                                      ? colors.primaryBorder
                                      : colors.border,
                                  width: showingCustom ? 1.4 : 1,
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (savedOptions.isNotEmpty)
                                    InkWell(
                                      onTap: _isSubmitting
                                          ? null
                                          : () {
                                              unawaited(
                                                HapticFeedbackService.selection(),
                                              );
                                              setState(() {
                                                _useCustom = true;
                                                _errorMessage = null;
                                              });
                                            },
                                      borderRadius: showingCustom
                                          ? const BorderRadius.vertical(
                                              top: Radius.circular(
                                                AppRadius.lg,
                                              ),
                                            )
                                          : AppRadius.roundedLg,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: AppSpacing.md - 2,
                                          vertical: AppSpacing.sm + 4,
                                        ),
                                        child: Row(
                                          children: [
                                            Icon(
                                              Icons.add_circle_outline_rounded,
                                              size: 20,
                                              color: showingCustom
                                                  ? colors.primaryFg
                                                  : colors.textSecondary,
                                            ),
                                            const SizedBox(
                                              width: AppSpacing.sm + 2,
                                            ),
                                            Expanded(
                                              child: Text(
                                                'Enter a new UPI ID or Mobile',
                                                style: theme
                                                    .textTheme
                                                    .titleSmall
                                                    ?.copyWith(
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: colors.textPrimary,
                                                    ),
                                              ),
                                            ),
                                            _RadioCheck(
                                              isSelected: showingCustom,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),

                                  if (showingCustom)
                                    Padding(
                                      padding: EdgeInsets.fromLTRB(
                                        AppSpacing.md - 2,
                                        savedOptions.isNotEmpty
                                            ? 0
                                            : AppSpacing.md - 2,
                                        AppSpacing.md - 2,
                                        AppSpacing.md - 2,
                                      ),
                                      child: Form(
                                        key: _formKey,
                                        autovalidateMode: _hasAttemptedSubmit
                                            ? AutovalidateMode.onUserInteraction
                                            : AutovalidateMode.disabled,
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            Row(
                                              children: [
                                                Expanded(
                                                  child: _TypePill(
                                                    label: 'UPI ID',
                                                    icon: Icons
                                                        .alternate_email_rounded,
                                                    isSelected:
                                                        _customType ==
                                                        PayoutMethodType.upiId,
                                                    onTap: _isSubmitting
                                                        ? null
                                                        : () {
                                                            setState(() {
                                                              _customType =
                                                                  PayoutMethodType
                                                                      .upiId;
                                                              _customController
                                                                  .clear();
                                                            });
                                                          },
                                                  ),
                                                ),
                                                const SizedBox(
                                                  width: AppSpacing.sm,
                                                ),
                                                Expanded(
                                                  child: _TypePill(
                                                    label: 'UPI Mobile',
                                                    icon: Icons
                                                        .phone_android_rounded,
                                                    isSelected:
                                                        _customType ==
                                                        PayoutMethodType
                                                            .upiPhone,
                                                    onTap: _isSubmitting
                                                        ? null
                                                        : () {
                                                            setState(() {
                                                              _customType =
                                                                  PayoutMethodType
                                                                      .upiPhone;
                                                              _customController
                                                                  .clear();
                                                            });
                                                          },
                                                  ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(
                                              height: AppSpacing.sm + 2,
                                            ),
                                            TextFormField(
                                              key: const ValueKey(
                                                'custom_payout_field',
                                              ),
                                              controller: _customController,
                                              enabled: !_isSubmitting,
                                              keyboardType:
                                                  _customType ==
                                                      PayoutMethodType.upiPhone
                                                  ? TextInputType.phone
                                                  : TextInputType.emailAddress,
                                              inputFormatters:
                                                  _customType ==
                                                      PayoutMethodType.upiPhone
                                                  ? [
                                                      FilteringTextInputFormatter
                                                          .digitsOnly,
                                                      LengthLimitingTextInputFormatter(
                                                        10,
                                                      ),
                                                    ]
                                                  : [
                                                      FilteringTextInputFormatter.deny(
                                                        RegExp(r'\s'),
                                                      ),
                                                    ],
                                              validator: _validateCustomValue,
                                              decoration: InputDecoration(
                                                isDense: true,
                                                filled: true,
                                                fillColor: colors.surface,
                                                hintText:
                                                    _customType ==
                                                        PayoutMethodType.upiId
                                                    ? 'name@okaxis'
                                                    : '9876543210',
                                                prefixText:
                                                    _customType ==
                                                        PayoutMethodType
                                                            .upiPhone
                                                    ? '+91 '
                                                    : null,
                                                prefixIcon: Icon(
                                                  _customType ==
                                                          PayoutMethodType.upiId
                                                      ? Icons
                                                            .alternate_email_rounded
                                                      : Icons
                                                            .phone_android_rounded,
                                                  size: 18,
                                                ),
                                                border: OutlineInputBorder(
                                                  borderRadius:
                                                      AppRadius.roundedMd,
                                                  borderSide: BorderSide(
                                                    color: colors.border,
                                                  ),
                                                ),
                                                enabledBorder:
                                                    OutlineInputBorder(
                                                      borderRadius:
                                                          AppRadius.roundedMd,
                                                      borderSide: BorderSide(
                                                        color: colors.border,
                                                      ),
                                                    ),
                                              ),
                                            ),
                                            const SizedBox(height: 6),
                                            Row(
                                              children: [
                                                Icon(
                                                  Icons.bookmark_add_outlined,
                                                  size: 13,
                                                  color: colors.textMuted,
                                                ),
                                                const SizedBox(width: 4),
                                                Expanded(
                                                  child: Text(
                                                    'Also saved to your Profile for future splits.',
                                                    style: theme
                                                        .textTheme
                                                        .labelSmall
                                                        ?.copyWith(
                                                          color:
                                                              colors.textMuted,
                                                          fontSize: 11,
                                                        ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                          const SizedBox(height: AppSpacing.md),
                        ],
                      ),
                    ),
                  ),

                  if (!widget.autoSelectOnTap || showingCustom)
                    ElevatedButton.icon(
                      key: const ValueKey('confirm_finalize_with_payout_btn'),
                      onPressed:
                          (_isSubmitting ||
                              (payoutState.isLoading &&
                                  payoutState.profile == null))
                          ? null
                          : () => _submit(savedOptions),
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size.fromHeight(50),
                        backgroundColor: AppColors.brandPrimary,
                        foregroundColor: AppColors.white,
                        shape: const RoundedRectangleBorder(
                          borderRadius: AppRadius.roundedLg,
                        ),
                      ),
                      icon: _isSubmitting
                          ? const SpliqoProgressIndicator.compact(
                              size: 18,
                              color: AppColors.white,
                            )
                          : Icon(widget.confirmIcon, size: 19),
                      label: Text(
                        _isSubmitting
                            ? widget.submittingLabel
                            : widget.confirmLabel,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 14.5,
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

class _MethodOptionCard extends StatelessWidget {
  const new({
    required this.icon,
    required this.value,
    required this.tag,
    required this.isSelected,
    required this.onTap,
  });

  final IconData icon;
  final String value;
  final String tag;
  final bool isSelected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    return Semantics(
      button: true,
      selected: isSelected,
      child: Material(
        color: isSelected ? colors.primarySoftBg : colors.surfaceVariant,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.roundedLg,
          side: BorderSide(
            color: isSelected ? colors.primaryBorder : colors.border,
            width: isSelected ? 1.4 : 1,
          ),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: AppRadius.roundedLg,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 58),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md - 2,
                vertical: AppSpacing.sm + 2,
              ),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius: AppRadius.roundedSm,
                      border: Border.all(
                        color: isSelected
                            ? colors.primaryBorder
                            : colors.border,
                      ),
                    ),
                    child: Icon(
                      icon,
                      size: 18,
                      color: isSelected
                          ? colors.primaryFg
                          : colors.textSecondary,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm + 4),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          value,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: colors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          tag,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.textMuted,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  _RadioCheck(isSelected: isSelected),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TypePill extends StatelessWidget {
  const new({
    required this.label,
    required this.icon,
    required this.isSelected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool isSelected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = AppSemanticColors.of(context);
    return Material(
      color: isSelected ? colors.surface : colors.surfaceVariant,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.roundedMd,
        side: BorderSide(
          color: isSelected ? colors.primaryFg : colors.border,
          width: isSelected ? 1.4 : 1,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.roundedMd,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: AppSpacing.xs + 6,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 15,
                color: isSelected ? colors.primaryFg : colors.textSecondary,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: isSelected ? colors.primaryFg : colors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RadioCheck extends StatelessWidget {
  const new({required this.isSelected});

  final bool isSelected;

  @override
  Widget build(BuildContext context) {
    final colors = AppSemanticColors.of(context);
    return Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        color: isSelected ? colors.primaryFg : colors.surface,
        shape: BoxShape.circle,
        border: Border.all(
          color: isSelected ? colors.primaryFg : colors.borderStrong,
          width: 1.5,
        ),
      ),
      child: isSelected
          ? const Icon(Icons.check_rounded, size: 14, color: AppColors.white)
          : null,
    );
  }
}
