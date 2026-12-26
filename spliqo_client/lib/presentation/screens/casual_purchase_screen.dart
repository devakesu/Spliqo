import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/errors/failures.dart';
import 'package:spliqo/core/router/route_paths.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/core/utils/paise_parser.dart';
import 'package:spliqo/core/utils/receipt_image_service.dart';
import 'package:spliqo/data/repositories/others_repository.dart';
import 'package:spliqo/domain/models/event_ticket_models.dart';
import 'package:spliqo/domain/models/parse_receipt_result.dart';
import 'package:spliqo/domain/models/payment_intent.dart';
import 'package:spliqo/domain/others/debt_simplifier.dart';
import 'package:spliqo/presentation/screens/food_bill_form_screen.dart';
import 'package:spliqo/presentation/screens/settlement_screen.dart';
import 'package:spliqo/presentation/widgets/amount_calculator_field.dart';
import 'package:spliqo/presentation/widgets/contact_picker_sheet.dart';
import 'package:spliqo/presentation/widgets/participant_avatar.dart';
import 'package:spliqo/presentation/widgets/select_payout_method_sheet.dart';
import 'package:spliqo/presentation/widgets/spliqo_dialog.dart';
import 'package:spliqo/presentation/widgets/spliqo_tab_header.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';
import 'package:spliqo/presentation/widgets/subscription_ui_kit.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/event_providers.dart';
import 'package:spliqo/state/payout_profile_provider.dart';
import 'package:spliqo/state/session_providers.dart';
import 'package:uuid/uuid.dart';

class _CasualMember {
  new({
    required this.key,
    required this.displayName,
    this.phoneNumber,
    this.userId,
    this.isHost = false,
    this.shareValue = 1,
  });

  final String key;
  final String displayName;
  final String? phoneNumber;
  final String? userId;
  final bool isHost;
  int shareValue;
}

const List<({String key, String label, String defaultTitle})> _kCasualPresets =
    [
      (key: 'groceries', label: 'Groceries', defaultTitle: 'Groceries'),
      (key: 'blinkit', label: 'Blinkit', defaultTitle: 'Blinkit Order'),
      (key: 'gift', label: 'Gift', defaultTitle: 'Group Gift'),
      (key: 'shopping', label: 'Shopping', defaultTitle: 'Shared Shopping'),
      (key: 'iou', label: 'Quick IOU', defaultTitle: 'Quick Split'),
    ];

/// Casual Purchases screen: Quick Split (4 integer modes + Exclude Payer + Split Checkout)
/// and Itemized Cart hand-off to Food OCR/Form under `category: other_purchase`.
class CasualPurchaseScreen extends ConsumerStatefulWidget {
  const new({
    this.args = const CasualPurchaseRouteArgs(),
    this.captureService = const ReceiptCaptureService(),
    super.key,
  });

  final CasualPurchaseRouteArgs args;
  final ReceiptCaptureService captureService;

  @override
  ConsumerState<CasualPurchaseScreen> createState() =>
      _CasualPurchaseScreenState();
}

class _CasualPurchaseScreenState extends ConsumerState<CasualPurchaseScreen> {
  static const Uuid _uuid = Uuid();

  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _totalController = TextEditingController();
  final Map<String, TextEditingController> _shareControllers = {};
  final Map<String, TextEditingController> _paidControllers = {};

  String _presetKey = 'shopping';
  CasualSplitMode _splitMode = CasualSplitMode.equal;
  bool _excludePayer = false;
  bool _splitPaymentAtCheckout = false;
  bool _isSubmitting = false;
  bool _isItemizedLoading = false;

  late List<_CasualMember> _members;
  PayoutMethodType? _selectedPayoutType;
  String? _selectedPayoutValue;

  bool get _isEventLinked =>
      widget.args.eventId != null && widget.args.eventId!.isNotEmpty;

  @override
  void initState() {
    super.initState();
    final user = ref.read(authNotifierProvider).user;
    final hostName = user?.displayName.trim().isNotEmpty == true
        ? user!.displayName.trim()
        : 'Host';
    _presetKey = widget.args.initialPresetKey ?? 'shopping';
    final initialSession = widget.args.initialSession;
    if (initialSession != null) {
      _titleController.text = initialSession.title;
      _totalController.text = _paiseToPlain(initialSession.totalPaise);
    } else if (widget.args.initialPresetKey != null) {
      final preset = _kCasualPresets.firstWhere(
        (p) => p.key == widget.args.initialPresetKey,
        orElse: () => _kCasualPresets.first,
      );
      _titleController.text = preset.defaultTitle;
    }

    _members = [
      _CasualMember(
        key: 'host',
        displayName: hostName,
        userId: user?.id,
        isHost: true,
        shareValue: 1,
      ),
    ];
    _ensureMemberControllers(_members.first);
    _titleController.addListener(_onChanged);
    _totalController.addListener(_onChanged);

    if (!_isEventLinked) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(_loadDefaultPayout());
        }
      });
    }
  }

  Future<void> _loadDefaultPayout() async {
    try {
      await ref.read(payoutProfileProvider.notifier).loadProfile();
      if (!mounted || _selectedPayoutValue != null) {
        return;
      }
      final profile = ref.read(payoutProfileProvider).profile;
      if (profile != null && profile.upiIds.isNotEmpty) {
        setState(() {
          _selectedPayoutType = PayoutMethodType.upiId;
          _selectedPayoutValue = profile.upiIds.first;
        });
      } else if (profile?.phoneNumber != null &&
          profile!.phoneNumber!.isNotEmpty) {
        setState(() {
          _selectedPayoutType = PayoutMethodType.upiPhone;
          _selectedPayoutValue = profile.phoneNumber;
        });
      }
    } on Object {
      // Optional preload; user can still pick in the payout sheet.
    }
  }

  void _onChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  String _paiseToPlain(int paise) =>
      '${paise ~/ 100}.${(paise % 100).toString().padLeft(2, '0')}';

  int get _totalPaise {
    final parsed = PaiseParser.parseRupeesToPaise(_totalController.text.trim());
    return (parsed != null && parsed > 0) ? parsed : 0;
  }

  void _ensureMemberControllers(_CasualMember m) {
    _shareControllers.putIfAbsent(
      m.key,
      () => TextEditingController(text: '1'),
    );
    _paidControllers.putIfAbsent(m.key, () => TextEditingController(text: ''));
  }

  @override
  void dispose() {
    _titleController.dispose();
    _totalController.dispose();
    for (final c in _shareControllers.values) {
      c.dispose();
    }
    for (final c in _paidControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _setSplitMode(CasualSplitMode mode) {
    if (_splitMode == mode) {
      return;
    }
    final activeMembers = _members
        .where((m) => !(_excludePayer && m.isHost))
        .toList();
    setState(() {
      _splitMode = mode;
      if (mode == CasualSplitMode.ratio) {
        for (final m in activeMembers) {
          m.shareValue = 1;
          _shareControllers[m.key]?.text = '1';
        }
      } else if (mode == CasualSplitMode.percentage &&
          activeMembers.isNotEmpty) {
        final bps = 10000 ~/ activeMembers.length;
        var rem = 10000 - bps * activeMembers.length;
        for (final m in activeMembers) {
          final val = bps + (rem > 0 ? 1 : 0);
          if (rem > 0) {
            rem -= 1;
          }
          m.shareValue = val;
          _shareControllers[m.key]?.text =
              '${val ~/ 100}.${(val % 100).toString().padLeft(2, '0')}';
        }
      } else if (mode == CasualSplitMode.exactPaise &&
          activeMembers.isNotEmpty &&
          _totalPaise > 0) {
        final eq = computeCasualShares(
          totalPaise: _totalPaise,
          mode: CasualSplitMode.equal,
          values: {for (final m in activeMembers) m.key: 1},
        );
        for (final m in activeMembers) {
          final p = eq[m.key] ?? 0;
          m.shareValue = p;
          _shareControllers[m.key]?.text = _paiseToPlain(p);
        }
      }
    });
  }

  int _parseBps(String raw) {
    final cleaned = raw.trim();
    if (cleaned.isEmpty) {
      return 0;
    }
    final match = RegExp(r'^(\d{1,3})(?:\.(\d{1,2}))?$').firstMatch(cleaned);
    if (match == null) {
      return -1;
    }
    final whole = int.parse(match.group(1)!);
    final fracStr = (match.group(2) ?? '').padRight(2, '0');
    final bps = whole * 100 + int.parse(fracStr);
    return bps <= 10000 ? bps : -1;
  }

  Map<String, int>? _computePreviewShares() {
    final total = _totalPaise;
    if (total <= 0) {
      return null;
    }
    final activeMembers = _members
        .where((m) => !(_excludePayer && m.isHost))
        .toList();
    if (activeMembers.isEmpty) {
      return null;
    }
    final values = <String, int>{};
    for (final m in activeMembers) {
      final raw = _shareControllers[m.key]?.text.trim() ?? '';
      switch (_splitMode) {
        case CasualSplitMode.equal:
          values[m.key] = 1;
        case CasualSplitMode.ratio:
          final w = int.tryParse(raw) ?? 0;
          if (w < 0) {
            return null;
          }
          values[m.key] = w;
        case CasualSplitMode.percentage:
          final bps = _parseBps(raw);
          if (bps < 0) {
            return null;
          }
          values[m.key] = bps;
        case CasualSplitMode.exactPaise:
          final p = raw.isEmpty
              ? 0
              : (PaiseParser.parseRupeesToPaise(raw) ?? -1);
          if (p < 0) {
            return null;
          }
          values[m.key] = p;
      }
    }
    try {
      return computeCasualShares(
        totalPaise: total,
        mode: _splitMode,
        values: values,
      );
    } on Object {
      return null;
    }
  }

  int get _paidTotalPaise {
    var sum = 0;
    for (final m in _members) {
      final raw = _paidControllers[m.key]?.text.trim() ?? '';
      sum += raw.isEmpty ? 0 : (PaiseParser.parseRupeesToPaise(raw) ?? 0);
    }
    return sum;
  }

  String? _validationError(Map<String, int>? preview) {
    if (_titleController.text.trim().isEmpty) {
      return 'Enter a title for this purchase.';
    }
    if (_totalPaise <= 0) {
      return 'Enter a valid total amount.';
    }
    if (_members.length < 2) {
      return 'Add at least 1 other member from contacts.';
    }
    if (preview == null) {
      return switch (_splitMode) {
        CasualSplitMode.ratio => 'Enter valid whole-number shares (sum > 0).',
        CasualSplitMode.percentage => 'Percentages must add up to 100.00%.',
        CasualSplitMode.exactPaise =>
          'Exact amounts must add up to ${CurrencyFormatter.formatPaise(_totalPaise)}.',
        CasualSplitMode.equal => 'Add at least 1 member to split with.',
      };
    }
    if (_splitPaymentAtCheckout && _paidTotalPaise != _totalPaise) {
      return 'Checkout payers (${CurrencyFormatter.formatPaise(_paidTotalPaise)}) '
          'must equal ${CurrencyFormatter.formatPaise(_totalPaise)}.';
    }
    return null;
  }

  Future<void> _addFromContacts() async {
    final selected = await ContactPickerSheet.show(
      context,
      existingNamesLower: {
        for (final m in _members) m.displayName.trim().toLowerCase(),
      },
      maxAddCount: (30 - _members.length).clamp(0, 30),
      title: 'Add Members',
      emptyActionLabel: 'Select Members',
      manualSubmitLabel: 'Add Member',
    );
    if (selected == null || selected.isEmpty || !mounted) {
      return;
    }
    setState(() {
      for (final c in selected) {
        if (_members.length >= 30) {
          break;
        }
        final already = _members.any(
          (m) => c.phoneNumber.isNotEmpty && m.phoneNumber == c.phoneNumber,
        );
        if (already) {
          continue;
        }
        final m = _CasualMember(
          key: _uuid.v4(),
          displayName: c.displayName,
          phoneNumber: c.phoneNumber,
        );
        _ensureMemberControllers(m);
        _members.add(m);
      }
    });
  }

  Future<void> _pickPayoutMethod() async {
    await SelectPayoutMethodSheet.show(
      context,
      title: 'Payout UPI',
      subtitle: 'Members see this method when paying their share.',
      confirmLabel: 'Use This Payout Method',
      autoSelectOnTap: true,
      onConfirm: ({required type, required value}) async {
        if (mounted) {
          setState(() {
            _selectedPayoutType = type;
            _selectedPayoutValue = value;
          });
        }
      },
    );
  }

  Future<void> _openItemizedFlow({required bool scanReceipt}) async {
    if (_isItemizedLoading) {
      return;
    }
    if (!scanReceipt) {
      final args = FoodBillRouteArgs(
        mode: FoodBillEntryMode.manual,
        category: 'other_purchase',
        eventId: widget.args.eventId,
        eventTitle: widget.args.eventTitle,
      );
      if (GoRouter.maybeOf(context) != null) {
        await context.push(AppRoutes.foodBill, extra: args);
      } else {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => FoodBillFormScreen(args: args),
          ),
        );
      }
      return;
    }

    setState(() => _isItemizedLoading = true);
    try {
      final bundle = await widget.captureService.scanReceiptPages();
      if (bundle == null || bundle.documents.isEmpty || !mounted) {
        return;
      }
      final hostName =
          ref.read(authNotifierProvider).user?.displayName ?? 'Host';
      final result = await ref
          .read(othersRepositoryProvider)
          .parsePurchaseReceipt(
            documents: bundle.documents,
            hostDisplayName: hostName,
            eventId: widget.args.eventId,
          );
      if (!mounted) {
        return;
      }
      final args = FoodBillRouteArgs(
        mode: FoodBillEntryMode.manual,
        initialParsedResult: result,
        category: 'other_purchase',
        eventId: widget.args.eventId,
        eventTitle: widget.args.eventTitle,
      );
      if (GoRouter.maybeOf(context) != null) {
        await context.push(AppRoutes.foodBill, extra: args);
      } else {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => FoodBillFormScreen(args: args),
          ),
        );
      }
    } on Failure catch (f) {
      if (mounted) {
        SpliqoToast.error(context, f.message);
      }
    } on Object {
      if (mounted) {
        SpliqoToast.error(
          context,
          'Could not scan bill. Enter items manually.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isItemizedLoading = false);
      }
    }
  }

  Future<void> _submitQuickSplit() async {
    final preview = _computePreviewShares();
    final err = _validationError(preview);
    if (err != null) {
      SpliqoToast.warning(context, err);
      return;
    }
    if (!_isEventLinked &&
        !_splitPaymentAtCheckout &&
        (_selectedPayoutType == null || _selectedPayoutValue == null)) {
      await _pickPayoutMethod();
      if (_selectedPayoutType == null || _selectedPayoutValue == null) {
        return;
      }
    }

    setState(() => _isSubmitting = true);
    try {
      final shareValues = <String, int>{};
      for (final m in _members) {
        if (_excludePayer && m.isHost) {
          shareValues[m.key] = 0;
          continue;
        }
        final raw = _shareControllers[m.key]?.text.trim() ?? '';
        shareValues[m.key] = switch (_splitMode) {
          CasualSplitMode.equal => 0,
          CasualSplitMode.ratio => int.tryParse(raw) ?? 0,
          CasualSplitMode.percentage => _parseBps(raw),
          CasualSplitMode.exactPaise =>
            raw.isEmpty ? 0 : (PaiseParser.parseRupeesToPaise(raw) ?? 0),
        };
      }

      final payload = <String, dynamic>{
        'title': _titleController.text.trim(),
        'total_paise': _totalPaise,
        'split_mode': _splitMode.toApiString(),
        'exclude_payer': _excludePayer,
        'split_payment_at_checkout': _splitPaymentAtCheckout,
        'host_display_name': _members.firstWhere((m) => m.isHost).displayName,
        'icon_key': _presetKey,
        if (_isEventLinked) 'event_id': widget.args.eventId,
        if (!_isEventLinked &&
            _selectedPayoutType != null &&
            _selectedPayoutValue != null) ...{
          'payout_method_type': _selectedPayoutType!.toApiString(),
          'payout_method_value': _selectedPayoutValue,
        },
        'members': [
          for (final m in _members)
            {
              'key': m.key,
              'display_name': m.displayName,
              if (m.phoneNumber != null && m.phoneNumber!.isNotEmpty)
                'phone_number': m.phoneNumber,
              if (m.userId != null) 'user_id': m.userId,
              'is_host': m.isHost,
              'share_value': shareValues[m.key] ?? 0,
              'paid_paise': _splitPaymentAtCheckout
                  ? ((_paidControllers[m.key]?.text.trim().isEmpty ?? true)
                        ? 0
                        : (PaiseParser.parseRupeesToPaise(
                                _paidControllers[m.key]!.text.trim(),
                              ) ??
                              0))
                  : (m.isHost ? _totalPaise : 0),
            },
        ],
      };

      final res = await ref
          .read(othersRepositoryProvider)
          .createQuickSplit(payload, idempotencyKey: _uuid.v4());
      ref
        ..invalidate(activeSessionsProvider)
        ..invalidate(hostDraftSessionsProvider);
      if (_isEventLinked) {
        ref.invalidate(eventDetailProvider(widget.args.eventId!));
        ref.invalidate(eventsHubProvider);
      }
      if (!mounted) {
        return;
      }
      unawaited(HapticFeedbackService.impact());
      if (_isEventLinked) {
        SpliqoToast.success(
          context,
          'Added to ${widget.args.eventTitle ?? 'event'} ledger.',
        );
        Navigator.of(context).pop(true);
      } else {
        final router = GoRouter.maybeOf(context);
        if (router != null) {
          unawaited(router.pushReplacement(AppRoutes.settle(res.session.id)));
        } else {
          await Navigator.of(context).pushReplacement(
            MaterialPageRoute<void>(
              builder: (_) => SettlementScreen(sessionId: res.session.id),
            ),
          );
        }
      }
    } on Failure catch (f) {
      if (mounted) {
        SpliqoToast.error(context, f.message);
      }
    } on Object {
      if (mounted) {
        SpliqoToast.error(context, 'Could not finalize this purchase.');
      }
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  Future<void> _confirmAndDeleteDraft() async {
    final sessionId = widget.args.initialSession?.id;
    if (sessionId == null) {
      return;
    }
    final ok = await showSpliqoDialog<bool>(
      context: context,
      builder: (ctx) => SpliqoDialog(
        title: 'Delete Draft?',
        icon: Icons.delete_outline_rounded,
        iconColor: AppSemanticColors.of(ctx).errorFg,
        iconBgColor: AppSemanticColors.of(ctx).errorSoftBg,
        iconBorderColor: AppSemanticColors.of(ctx).errorBorder,
        content: const Text(
          'This removes the saved purchase draft permanently.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppSemanticColors.of(ctx).actionErrorBg,
              foregroundColor: AppColors.white,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) {
      return;
    }
    try {
      await ref.read(sessionRepositoryProvider).deleteSession(sessionId);
      ref.invalidate(hostDraftSessionsProvider);
      if (mounted) {
        SpliqoToast.info(context, 'Draft deleted.');
        Navigator.of(context).pop();
      }
    } on Object {
      if (mounted) {
        SpliqoToast.error(context, 'Could not delete draft.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final preview = _computePreviewShares();
    final validationErr = _validationError(preview);

    return Scaffold(
      appBar: SpliqoTabHeader(
        title: 'Casual Purchase',
        subtitle: _isEventLinked
            ? 'Event: ${widget.args.eventTitle ?? 'Group Event'}'
            : 'Quick Split or Itemized Cart',
        trailing: SubscriptionStatusPill(
          label: 'QUICK',
          bg: colors.berrySoftBg,
          fg: colors.berryFg,
          borderColor: colors.berryBorder,
          icon: Icons.bolt_rounded,
        ),
      ),
      bottomNavigationBar: SubscriptionStickyBottomBar(
        statusIcon: validationErr == null
            ? Icons.check_circle_rounded
            : Icons.info_outline_rounded,
        statusColor: validationErr == null
            ? colors.primaryFg
            : colors.warningFg,
        statusText: validationErr ?? 'Ready · Estimated shares',
        amountPaise: _totalPaise,
        buttonLabel: _isEventLinked
            ? 'Add to Event Ledger'
            : 'Finalise & Generate Shares',
        buttonIcon: Icons.check_rounded,
        buttonColor: colors.actionBerryBg,
        isBusy: _isSubmitting,
        onPressed: _isSubmitting ? null : _submitQuickSplit,
        onDelete: widget.args.initialSession != null
            ? _confirmAndDeleteDraft
            : null,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.md,
          AppSpacing.md,
          AppSpacing.xl,
        ),
        children: [
          if (_isEventLinked) ...[
            Container(
              padding: const EdgeInsets.all(AppSpacing.sm + 4),
              decoration: BoxDecoration(
                color: colors.berrySoftBg,
                borderRadius: AppRadius.roundedMd,
                border: Border.all(color: colors.berryBorder),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.celebration_rounded,
                    color: colors.berryFg,
                    size: 18,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      'Linked to "${widget.args.eventTitle ?? 'Event'}" — no immediate UPI request is sent until the event settles.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.berryFg,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),
          ],

          // Quick Presets
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final p in _kCasualPresets) ...[
                  ChoiceChip(
                    selected: _presetKey == p.key,
                    label: Text(p.label),
                    avatar: Icon(
                      casualPurchaseIcon(p.key),
                      size: 16,
                      color: _presetKey == p.key
                          ? AppColors.white
                          : colors.berryFg,
                    ),
                    selectedColor: colors.actionBerryBg,
                    labelStyle: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: _presetKey == p.key
                          ? AppColors.white
                          : colors.textPrimary,
                    ),
                    onSelected: (_) => setState(() {
                      _presetKey = p.key;
                      if (_titleController.text.trim().isEmpty ||
                          _kCasualPresets.any(
                            (x) =>
                                x.defaultTitle == _titleController.text.trim(),
                          )) {
                        _titleController.text = p.defaultTitle;
                      }
                    }),
                  ),
                  const SizedBox(width: AppSpacing.xs + 2),
                ],
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),

          // Itemized Cart shortcut (reuses Food OCR for Blinkit/DMart/Instamart)
          Container(
            padding: const EdgeInsets.all(AppSpacing.sm + 4),
            decoration: BoxDecoration(
              color: colors.infoSoftBg,
              borderRadius: AppRadius.roundedLg,
              border: Border.all(color: colors.infoBorder),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.receipt_long_rounded,
                  color: colors.infoFg,
                  size: 22,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    'Have a Blinkit, DMart or Instamart bill?',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: _isItemizedLoading
                      ? null
                      : () => unawaited(_openItemizedFlow(scanReceipt: true)),
                  child: const Text('Scan'),
                ),
                TextButton(
                  onPressed: () =>
                      unawaited(_openItemizedFlow(scanReceipt: false)),
                  child: const Text('Itemize'),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),

          // Details Card
          SubscriptionSectionCard(
            icon: casualPurchaseIcon(_presetKey),
            iconColor: colors.berryFg,
            title: 'Purchase Details',
            child: Column(
              children: [
                TextField(
                  controller: _titleController,
                  maxLength: 80,
                  decoration: const InputDecoration(
                    labelText: 'What was this for?',
                    hintText: 'e.g. Blinkit snacks or Birthday gift',
                    counterText: '',
                  ),
                ),
                const SizedBox(height: AppSpacing.sm + 4),
                AmountCalculatorField(
                  controller: _totalController,
                  calculatorTitle: 'Total Amount',
                  decoration: const InputDecoration(
                    labelText: 'Total Amount (₹)',
                    hintText: '1500.00',
                  ),
                  calculatorIconColor: colors.actionBerryBg,
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),

          // 4 Split Mode Tiles
          SubscriptionSectionCard(
            icon: Icons.pie_chart_outline_rounded,
            iconColor: colors.primaryFg,
            title: 'Split Mode',
            child: Row(
              children: [
                Expanded(
                  child: SubscriptionModeTile(
                    label: 'Equal',
                    icon: Icons.balance_rounded,
                    selected: _splitMode == CasualSplitMode.equal,
                    activeBg: colors.actionPrimaryBg,
                    inactiveBg: colors.primarySoftBg,
                    inactiveBorder: colors.primaryBorder,
                    inactiveFg: colors.primaryFg,
                    onTap: () => _setSplitMode(CasualSplitMode.equal),
                  ),
                ),
                const SizedBox(width: AppSpacing.xs + 2),
                Expanded(
                  child: SubscriptionModeTile(
                    label: 'Shares',
                    icon: Icons.donut_large_rounded,
                    selected: _splitMode == CasualSplitMode.ratio,
                    activeBg: colors.actionInfoBg,
                    inactiveBg: colors.infoSoftBg,
                    inactiveBorder: colors.infoBorder,
                    inactiveFg: colors.infoFg,
                    onTap: () => _setSplitMode(CasualSplitMode.ratio),
                  ),
                ),
                const SizedBox(width: AppSpacing.xs + 2),
                Expanded(
                  child: SubscriptionModeTile(
                    label: 'Exact ₹',
                    icon: Icons.currency_rupee_rounded,
                    selected: _splitMode == CasualSplitMode.exactPaise,
                    activeBg: colors.actionWarningBg,
                    inactiveBg: colors.warningSoftBg,
                    inactiveBorder: colors.warningBorder,
                    inactiveFg: colors.warningFg,
                    onTap: () => _setSplitMode(CasualSplitMode.exactPaise),
                  ),
                ),
                const SizedBox(width: AppSpacing.xs + 2),
                Expanded(
                  child: SubscriptionModeTile(
                    label: '%',
                    icon: Icons.percent_rounded,
                    selected: _splitMode == CasualSplitMode.percentage,
                    activeBg: colors.actionBerryBg,
                    inactiveBg: colors.berrySoftBg,
                    inactiveBorder: colors.berryBorder,
                    inactiveFg: colors.berryFg,
                    onTap: () => _setSplitMode(CasualSplitMode.percentage),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),

          // Members + Exclude Payer + Split Payment at Checkout
          SubscriptionSectionCard(
            icon: Icons.group_rounded,
            iconColor: colors.infoFg,
            title: 'Members (${_members.length})',
            trailing: TextButton.icon(
              onPressed: _addFromContacts,
              icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
              label: const Text('Contacts'),
            ),
            child: Column(
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _excludePayer,
                  onChanged: (v) => setState(() => _excludePayer = v),
                  title: Text(
                    'Exclude me from split',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: colors.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    'Great when buying a gift or ordering purely for friends.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _splitPaymentAtCheckout,
                  onChanged: (v) => setState(() {
                    _splitPaymentAtCheckout = v;
                    if (v && _totalPaise > 0 && _paidTotalPaise == 0) {
                      final host = _members.firstWhere((m) => m.isHost);
                      _paidControllers[host.key]?.text = _paiseToPlain(
                        _totalPaise,
                      );
                    }
                  }),
                  title: Text(
                    'Split payment at checkout',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: colors.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    'Track when 2+ people paid the merchant together.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                ),
                if (_splitPaymentAtCheckout) ...[
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: AppSpacing.sm),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm + 4,
                      vertical: AppSpacing.xs + 2,
                    ),
                    decoration: BoxDecoration(
                      color: _paidTotalPaise == _totalPaise && _totalPaise > 0
                          ? colors.successSoftBg
                          : colors.warningSoftBg,
                      borderRadius: AppRadius.roundedMd,
                    ),
                    child: Text(
                      'Paid ${CurrencyFormatter.formatPaise(_paidTotalPaise)} of ${CurrencyFormatter.formatPaise(_totalPaise)}',
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: _paidTotalPaise == _totalPaise && _totalPaise > 0
                            ? colors.successFg
                            : colors.warningFg,
                      ),
                    ),
                  ),
                ],
                const Divider(height: AppSpacing.md),
                for (final m in _members) ...[
                  _buildMemberRow(m, colors, theme, preview),
                  if (m != _members.last) const SizedBox(height: AppSpacing.sm),
                ],
              ],
            ),
          ),

          if (!_isEventLinked && !_splitPaymentAtCheckout) ...[
            const SizedBox(height: AppSpacing.md),
            SubscriptionSectionCard(
              icon: Icons.account_balance_wallet_rounded,
              iconColor: colors.primaryFg,
              title: 'Payout UPI',
              trailing: TextButton(
                onPressed: _pickPayoutMethod,
                child: Text(_selectedPayoutValue == null ? 'Select' : 'Change'),
              ),
              child: Text(
                _selectedPayoutValue ??
                    'Select the UPI ID or phone number where friends pay you.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: _selectedPayoutValue == null
                      ? colors.textSecondary
                      : colors.textPrimary,
                  fontWeight: _selectedPayoutValue == null
                      ? FontWeight.w400
                      : FontWeight.w700,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMemberRow(
    _CasualMember m,
    AppSemanticColors colors,
    ThemeData theme,
    Map<String, int>? preview,
  ) {
    final excluded = _excludePayer && m.isHost;
    final estShare = excluded ? 0 : (preview?[m.key] ?? 0);

    return Container(
      padding: const EdgeInsets.all(AppSpacing.sm + 2),
      decoration: BoxDecoration(
        color: colors.surfaceVariant,
        borderRadius: AppRadius.roundedMd,
      ),
      child: Column(
        children: [
          Row(
            children: [
              ParticipantAvatar(
                seed: m.key,
                displayName: m.displayName,
                isHost: m.isHost,
                radius: 18,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      m.isHost ? '${m.displayName} (You)' : m.displayName,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colors.textPrimary,
                      ),
                    ),
                    Text(
                      excluded
                          ? 'Excluded from split'
                          : 'Estimated: ${CurrencyFormatter.formatPaise(estShare)}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: excluded ? colors.textMuted : colors.primaryFg,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              if (!excluded && _splitMode != CasualSplitMode.equal)
                SizedBox(
                  width: 96,
                  child: TextField(
                    controller: _shareControllers[m.key],
                    keyboardType: _splitMode == CasualSplitMode.ratio
                        ? TextInputType.number
                        : const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: _splitMode == CasualSplitMode.ratio
                        ? [FilteringTextInputFormatter.digitsOnly]
                        : null,
                    textAlign: TextAlign.end,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: switch (_splitMode) {
                        CasualSplitMode.ratio => 'Shares',
                        CasualSplitMode.percentage => '%',
                        CasualSplitMode.exactPaise => '₹',
                        CasualSplitMode.equal => '',
                      },
                    ),
                  ),
                ),
              if (!m.isHost)
                IconButton(
                  tooltip: 'Remove ${m.displayName}',
                  onPressed: () => setState(() {
                    _members.remove(m);
                    _shareControllers.remove(m.key)?.dispose();
                    _paidControllers.remove(m.key)?.dispose();
                  }),
                  icon: Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: colors.textMuted,
                  ),
                ),
            ],
          ),
          if (_splitPaymentAtCheckout) ...[
            const SizedBox(height: AppSpacing.xs + 2),
            AmountCalculatorField(
              controller: _paidControllers[m.key]!,
              calculatorTitle: '${m.displayName} Paid',
              decoration: const InputDecoration(
                labelText: 'Paid at checkout (₹)',
                hintText: '0.00',
              ),
              calculatorIconColor: colors.actionInfoBg,
            ),
          ],
        ],
      ),
    );
  }
}
