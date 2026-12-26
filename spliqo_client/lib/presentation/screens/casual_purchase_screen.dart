import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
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
import 'package:spliqo/data/datasources/supabase_client_provider.dart';
import 'package:spliqo/data/repositories/others_repository.dart';
import 'package:spliqo/domain/models/event_ticket_models.dart';
import 'package:spliqo/domain/models/parse_receipt_result.dart';
import 'package:spliqo/domain/models/payment_intent.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/others/debt_simplifier.dart';
import 'package:spliqo/presentation/screens/food_bill_form_screen.dart';
import 'package:spliqo/presentation/screens/settlement_screen.dart';
import 'package:spliqo/presentation/widgets/amount_calculator_field.dart';
import 'package:spliqo/presentation/widgets/contact_picker_sheet.dart';
import 'package:spliqo/presentation/widgets/invite_share_sheet.dart';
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
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

class _CasualMember {
  new({
    required this.key,
    required this.displayName,
    this.phoneNumber,
    this.userId,
    this.participantId,
    this.isHost = false,
    this.joinedViaQr = false,
    this.shareValue = 1,
  });

  final String key;
  final String displayName;
  final String? phoneNumber;
  String? userId;
  String? participantId;
  final bool isHost;
  bool joinedViaQr;
  int shareValue;
}

enum _CasualDraftStatusState { unsaved, saving, saved, error }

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
  bool _isOpeningQr = false;
  bool _payoutError = false;
  bool _pendingDraftResave = false;
  bool _isHydrating = false;
  _CasualDraftStatusState _draftStatus = _CasualDraftStatusState.unsaved;
  Timer? _draftDebounceTimer;
  Future<String?>? _activeDraftSave;

  String? _sessionId;
  SessionStatus _sessionStatus = SessionStatus.draft;
  SessionInviteModel? _cachedInvite;
  RealtimeChannel? _participantsChannel;
  SupabaseClient? _supabaseForRealtime;
  Timer? _participantsDebounce;
  final Set<String> _removedParticipantIds = <String>{};

  late List<_CasualMember> _members;
  PayoutMethodType? _selectedPayoutType;
  String? _selectedPayoutValue;

  bool get _isEventLinked =>
      widget.args.eventId != null && widget.args.eventId!.isNotEmpty;

  bool get _needsPayoutMethod =>
      !_isEventLinked && (!_splitPaymentAtCheckout || _sessionId != null);

  bool get _hasPayoutMethod =>
      _selectedPayoutValue != null && _selectedPayoutValue!.trim().isNotEmpty;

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
      _hydrateSession(initialSession);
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

    if (_sessionId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _subscribeParticipants(_sessionId!);
          unawaited(_syncServerParticipantsAndPayers());
        }
      });
    }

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

  void _hydrateSession(SessionModel s) {
    _isHydrating = true;
    try {
      _sessionId = s.id;
      _sessionStatus = s.status;
      _draftStatus = _CasualDraftStatusState.saved;
      _titleController.text = s.title;
      _totalController.text = _paiseToPlain(s.totalPaise);
      final metaIcon = s.billMetadata['icon_key'];
      if (metaIcon != null && metaIcon.isNotEmpty) {
        _presetKey = metaIcon;
      }
      final metaMode = s.billMetadata['split_mode'];
      if (metaMode != null && metaMode.isNotEmpty) {
        _splitMode = CasualSplitMode.fromString(metaMode);
      }
      _excludePayer = s.billMetadata['exclude_payer'] == 'true';
      _splitPaymentAtCheckout =
          s.billMetadata['split_payment_at_checkout'] == 'true';
    } finally {
      _isHydrating = false;
    }
  }

  Future<void> _syncServerParticipantsAndPayers() async {
    await _syncServerParticipants(notifyOnJoin: false);
    final sessionId = _sessionId;
    if (sessionId == null || !mounted || !_splitPaymentAtCheckout) {
      return;
    }
    try {
      final payers = await ref
          .read(othersRepositoryProvider)
          .fetchSessionPayers(sessionId);
      if (!mounted || payers.isEmpty) {
        return;
      }
      setState(() {
        _isHydrating = true;
        try {
          for (final p in payers) {
            final match = _members.cast<_CasualMember?>().firstWhere(
              (m) => m != null && m.participantId == p.participantId,
              orElse: () => null,
            );
            if (match != null) {
              _ensureMemberControllers(match);
              _paidControllers[match.key]?.text = _paiseToPlain(p.paidPaise);
            }
          }
        } finally {
          _isHydrating = false;
        }
      });
    } on Object {
      // Optional hydration; keep local values on transient error.
    }
  }

  Future<void> _syncPendingPlaceholders(String sessionId) async {
    final pending = _members
        .where(
          (m) =>
              !m.isHost &&
              m.participantId == null &&
              (m.phoneNumber?.isNotEmpty ?? false),
        )
        .toList();
    if (pending.isEmpty) {
      return;
    }
    try {
      final created = await ref
          .read(sessionRepositoryProvider)
          .createPlaceholderParticipants(
            sessionId: sessionId,
            participants: [
              for (final m in pending)
                (displayName: m.displayName, phoneNumber: m.phoneNumber!),
            ],
          );
      if (!mounted) {
        return;
      }
      setState(() {
        for (final p in created) {
          final match = pending.cast<_CasualMember?>().firstWhere(
            (m) =>
                m != null &&
                m.participantId == null &&
                m.displayName.trim().toLowerCase() ==
                    p.displayName.trim().toLowerCase(),
            orElse: () => null,
          );
          if (match != null) {
            match
              ..participantId = p.id
              ..userId = p.userId ?? match.userId;
          }
        }
      });
    } on Object {
      // Will retry on next save / finalize.
    }
  }

  void _onChanged() {
    if (mounted && !_isHydrating) {
      setState(() {});
      _scheduleDraftSave();
    }
  }

  String _effectiveDraftTitle() {
    final raw = _titleController.text.trim();
    if (raw.isNotEmpty) {
      return raw;
    }
    return _kCasualPresets
        .firstWhere(
          (p) => p.key == _presetKey,
          orElse: () => _kCasualPresets.first,
        )
        .defaultTitle;
  }

  void _scheduleDraftSave({bool immediate = false}) {
    if (_isSubmitting) {
      return;
    }
    _draftDebounceTimer?.cancel();
    if (_titleController.text.trim().isEmpty || _totalPaise <= 0) {
      return;
    }
    if (immediate) {
      unawaited(_persistDraft());
      return;
    }
    if (_draftStatus != _CasualDraftStatusState.saving) {
      setState(() => _draftStatus = _CasualDraftStatusState.unsaved);
    }
    _draftDebounceTimer = Timer(const Duration(milliseconds: 650), () {
      if (mounted) {
        unawaited(_persistDraft());
      }
    });
  }

  Future<String?> _persistDraft() async {
    if (_activeDraftSave != null) {
      _pendingDraftResave = true;
      return _activeDraftSave;
    }
    final title = _effectiveDraftTitle();
    final total = _totalPaise;
    if (title.isEmpty || total <= 0) {
      return null;
    }
    final completer = Completer<String?>();
    _activeDraftSave = completer.future;
    if (mounted) {
      setState(() => _draftStatus = _CasualDraftStatusState.saving);
    }
    String? savedId = _sessionId;
    try {
      final repo = ref.read(sessionRepositoryProvider);
      final meta = {
        'split_mode': _splitMode.toApiString(),
        'exclude_payer': _excludePayer ? 'true' : 'false',
        'split_payment_at_checkout': _splitPaymentAtCheckout ? 'true' : 'false',
        'icon_key': _presetKey,
        'quick_split': 'true',
      };
      final items = [
        {
          'name': title,
          'price_paise': total,
          'position': 0,
          'item_kind': 'standard',
        },
      ];
      if (savedId == null) {
        final hostName = _members.firstWhere((m) => m.isHost).displayName;
        final draft = await repo.createDraftSession({
          'title': title,
          'category': 'other_purchase',
          'subtotal_paise': total,
          'tax_paise': 0,
          'service_charge_paise': 0,
          'discount_paise': 0,
          'round_off_paise': 0,
          'total_paise': total,
          'host_display_name': hostName,
          'bill_metadata': meta,
          if (_isEventLinked) 'event_id': widget.args.eventId,
          'items': items,
        }, idempotencyKey: _uuid.v4());
        savedId = draft.id;
        _sessionId = draft.id;
        _sessionStatus = draft.status;
        await _syncPendingPlaceholders(draft.id);
        ref.invalidate(hostDraftSessionsProvider);
        if (mounted) {
          _subscribeParticipants(draft.id);
        }
      } else if (_sessionStatus == SessionStatus.draft ||
          _sessionStatus == SessionStatus.active) {
        await repo.updateDraftSession(savedId, {
          'title': title,
          'subtotal_paise': total,
          'tax_paise': 0,
          'service_charge_paise': 0,
          'discount_paise': 0,
          'round_off_paise': 0,
          'total_paise': total,
          'bill_metadata': meta,
          if (_isEventLinked) 'event_id': widget.args.eventId,
          'items': items,
        });
        await _syncPendingPlaceholders(savedId);
        ref.invalidate(hostDraftSessionsProvider);
      }
      if (_splitPaymentAtCheckout) {
        final payerRows = <({String participantId, int paidPaise})>[
          for (final m in _members)
            if (m.participantId != null)
              (
                participantId: m.participantId!,
                paidPaise:
                    (_paidControllers[m.key]?.text.trim().isEmpty ?? true)
                    ? 0
                    : (PaiseParser.parseRupeesToPaise(
                            _paidControllers[m.key]!.text.trim(),
                          ) ??
                          0),
              ),
        ].where((p) => p.paidPaise > 0).toList();
        if (payerRows.isNotEmpty) {
          try {
            await ref
                .read(othersRepositoryProvider)
                .updateSessionPayers(sessionId: savedId, payers: payerRows);
          } on Object {
            // Non-fatal during draft autosave; validated again on finalize.
          }
        }
      }
      if (mounted) {
        setState(() => _draftStatus = _CasualDraftStatusState.saved);
      }
      completer.complete(savedId);
    } on Object {
      if (mounted) {
        setState(() => _draftStatus = _CasualDraftStatusState.error);
      }
      completer.complete(null);
    } finally {
      _activeDraftSave = null;
      if (_pendingDraftResave && mounted && !_isSubmitting) {
        _pendingDraftResave = false;
        _scheduleDraftSave();
      }
    }
    return savedId;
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
    if (!_paidControllers.containsKey(m.key)) {
      final ctrl = TextEditingController(text: '');
      ctrl.addListener(_onChanged);
      _paidControllers[m.key] = ctrl;
    }
  }

  @override
  void dispose() {
    _draftDebounceTimer?.cancel();
    _participantsDebounce?.cancel();
    final channel = _participantsChannel;
    if (channel != null) {
      unawaited(_supabaseForRealtime?.removeChannel(channel));
    }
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
    _scheduleDraftSave(immediate: true);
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
      return 'Add or invite at least 1 other member.';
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
    if (_sessionId != null) {
      unawaited(_syncPendingPlaceholders(_sessionId!));
    }
  }

  Future<void> _pickPayoutMethod() async {
    await SelectPayoutMethodSheet.show(
      context,
      title: 'Payout UPI',
      subtitle: 'Members see this method when paying their share.',
      confirmLabel: 'Save UPI',
      autoSelectOnTap: true,
      onConfirm: ({required type, required value}) async {
        if (mounted) {
          setState(() {
            _selectedPayoutType = type;
            _selectedPayoutValue = value;
            _payoutError = false;
          });
        }
      },
    );
  }

  void _subscribeParticipants(String sessionId) {
    if (_participantsChannel != null) {
      return;
    }
    final client = ref.read(supabaseClientProvider);
    _supabaseForRealtime = client;
    final filter = PostgresChangeFilter(
      type: PostgresChangeFilterType.eq,
      column: 'session_id',
      value: sessionId,
    );
    _participantsChannel =
        client
            .channel('casual_purchase_participants_$sessionId')
            .onPostgresChanges(
              event: PostgresChangeEvent.insert,
              schema: 'public',
              table: 'session_participants',
              filter: filter,
              callback: (_) => _scheduleParticipantsSync(),
            )
            .onPostgresChanges(
              event: PostgresChangeEvent.update,
              schema: 'public',
              table: 'session_participants',
              filter: filter,
              callback: (_) => _scheduleParticipantsSync(),
            )
            .onPostgresChanges(
              event: PostgresChangeEvent.delete,
              schema: 'public',
              table: 'session_participants',
              callback: (_) => _scheduleParticipantsSync(),
            )
          ..subscribe();
  }

  void _scheduleParticipantsSync() {
    _participantsDebounce?.cancel();
    _participantsDebounce = Timer(const Duration(milliseconds: 180), () {
      if (mounted) {
        unawaited(_syncServerParticipants(notifyOnJoin: true));
      }
    });
  }

  Future<void> _syncServerParticipants({required bool notifyOnJoin}) async {
    final sessionId = _sessionId;
    if (sessionId == null) {
      return;
    }
    try {
      final serverList = await ref
          .read(sessionRepositoryProvider)
          .fetchParticipants(sessionId);
      if (!mounted) {
        return;
      }
      final newlyJoinedNames = <String>[];
      setState(() {
        for (final sp in serverList) {
          if (sp.role == ParticipantRole.host) {
            final host = _members.firstWhere((m) => m.isHost);
            host
              ..participantId = sp.id
              ..userId = sp.userId ?? host.userId;
            continue;
          }
          if (_removedParticipantIds.contains(sp.id)) {
            continue;
          }
          final match = _members.cast<_CasualMember?>().firstWhere(
            (m) =>
                m != null &&
                !m.isHost &&
                (m.participantId == sp.id ||
                    (sp.userId != null && m.userId == sp.userId)),
            orElse: () => null,
          );
          if (match != null) {
            match
              ..participantId = sp.id
              ..userId = sp.userId ?? match.userId
              ..joinedViaQr = sp.userId != null || match.joinedViaQr;
            continue;
          }
          final added = _CasualMember(
            key: 'sp_${sp.id}',
            displayName: sp.displayName,
            userId: sp.userId,
            participantId: sp.id,
            joinedViaQr: sp.userId != null,
          );
          _ensureMemberControllers(added);
          _members.add(added);
          newlyJoinedNames.add(sp.displayName);
        }
      });
      if (notifyOnJoin && newlyJoinedNames.isNotEmpty && mounted) {
        SpliqoToast.success(
          context,
          newlyJoinedNames.length == 1
              ? '${newlyJoinedNames.first} joined via QR.'
              : '${newlyJoinedNames.length} members joined via QR.',
        );
      }
    } on Object {
      // Transient Realtime sync failure; next signal or sheet close retries.
    }
  }

  Future<void> _openQrInvite() async {
    if (_isOpeningQr) {
      return;
    }
    final title = _effectiveDraftTitle();
    if (_totalPaise <= 0) {
      SpliqoToast.info(
        context,
        'Enter a total amount first to generate an invite QR.',
      );
      return;
    }

    _draftDebounceTimer?.cancel();
    setState(() => _isOpeningQr = true);
    try {
      final repo = ref.read(sessionRepositoryProvider);
      final sessionId = _sessionId ?? await _persistDraft();
      if (sessionId == null || !mounted) {
        if (mounted) {
          SpliqoToast.error(context, 'Could not save draft for QR invite.');
        }
        return;
      }
      if (_sessionStatus == SessionStatus.draft) {
        final active = await repo.activateSession(sessionId);
        _sessionStatus = active.status;
        ref
          ..invalidate(hostDraftSessionsProvider)
          ..invalidate(activeSessionsProvider);
      }
      _subscribeParticipants(sessionId);

      if (!mounted) {
        return;
      }
      await InviteShareSheet.show(
        context,
        sessionId: sessionId,
        sessionTitle: title,
        initialInvite: _cachedInvite,
        onInviteCreated: (invite) => _cachedInvite = invite,
      );
      if (mounted) {
        unawaited(_syncServerParticipants(notifyOnJoin: false));
      }
    } on Failure catch (f) {
      if (mounted) {
        SpliqoToast.error(context, f.message);
      }
    } on Object {
      if (mounted) {
        SpliqoToast.error(context, 'Could not open QR invite right now.');
      }
    } finally {
      if (mounted) {
        setState(() => _isOpeningQr = false);
      }
    }
  }

  Future<void> _removeMember(_CasualMember m) async {
    if (m.isHost) {
      return;
    }
    final sessionId = _sessionId;
    final participantId = m.participantId;
    if (sessionId != null && participantId != null) {
      try {
        await ref
            .read(sessionRepositoryProvider)
            .removeParticipant(
              sessionId: sessionId,
              participantId: participantId,
            );
        _removedParticipantIds.add(participantId);
      } on Failure catch (f) {
        if (mounted) {
          SpliqoToast.error(context, f.message);
        }
        return;
      } on Object {
        if (mounted) {
          SpliqoToast.error(context, 'Could not remove ${m.displayName}.');
        }
        return;
      }
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _members.remove(m);
      _shareControllers.remove(m.key)?.dispose();
      _paidControllers.remove(m.key)?.dispose();
    });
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

  Future<String> _finalizeExistingSession(Map<String, int> shares) async {
    final sessionId = _sessionId!;
    final repo = ref.read(sessionRepositoryProvider);

    await _syncServerParticipants(notifyOnJoin: false);

    final pendingPlaceholders = _members
        .where((m) => !m.isHost && m.participantId == null)
        .toList();
    if (pendingPlaceholders.isNotEmpty) {
      final created = await repo.createPlaceholderParticipants(
        sessionId: sessionId,
        participants: [
          for (final m in pendingPlaceholders)
            (displayName: m.displayName, phoneNumber: m.phoneNumber ?? ''),
        ],
      );
      for (final p in created) {
        final match = pendingPlaceholders.cast<_CasualMember?>().firstWhere(
          (m) =>
              m != null &&
              m.participantId == null &&
              m.displayName.trim().toLowerCase() ==
                  p.displayName.trim().toLowerCase(),
          orElse: () => null,
        );
        if (match != null) {
          match
            ..participantId = p.id
            ..userId = p.userId ?? match.userId;
        }
      }
    }

    final shareEntries = <({_CasualMember member, int paise})>[];
    for (final m in _members) {
      if (_excludePayer && m.isHost) {
        continue;
      }
      final p = shares[m.key] ?? 0;
      if (p > 0 && m.participantId != null) {
        shareEntries.add((member: m, paise: p));
      }
    }

    final title = _titleController.text.trim();
    final updatedSession = await repo.updateDraftSession(sessionId, {
      'title': title,
      'subtotal_paise': _totalPaise,
      'tax_paise': 0,
      'service_charge_paise': 0,
      'discount_paise': 0,
      'round_off_paise': 0,
      'total_paise': _totalPaise,
      'bill_metadata': {
        'split_mode': _splitMode.toApiString(),
        'exclude_payer': _excludePayer ? 'true' : 'false',
        'icon_key': _presetKey,
        'quick_split': 'true',
      },
      if (_isEventLinked) 'event_id': widget.args.eventId,
      'items': [
        for (var i = 0; i < shareEntries.length; i++)
          {
            'name': "${shareEntries[i].member.displayName}'s share".substring(
              0,
              "${shareEntries[i].member.displayName}'s share".length > 80
                  ? 80
                  : "${shareEntries[i].member.displayName}'s share".length,
            ),
            'price_paise': shareEntries[i].paise,
            'position': i,
            'item_kind': 'casual_share',
          },
      ],
    });

    final sortedItems = [...updatedSession.items]
      ..sort((a, b) => a.position.compareTo(b.position));
    final allPids = _members
        .map((m) => m.participantId)
        .whereType<String>()
        .toList();
    await repo.updateTicketAssignments(
      sessionId: sessionId,
      syncSharedFees: false,
      lockedParticipantIds: allPids,
      assignments: [
        for (var i = 0; i < sortedItems.length && i < shareEntries.length; i++)
          {
            'item_id': sortedItems[i].id,
            'participant_ids': [shareEntries[i].member.participantId!],
          },
      ],
    );

    if (_splitPaymentAtCheckout) {
      await ref
          .read(othersRepositoryProvider)
          .updateSessionPayers(
            sessionId: sessionId,
            payers: [
              for (final m in _members)
                if (m.participantId != null)
                  (
                    participantId: m.participantId!,
                    paidPaise:
                        (_paidControllers[m.key]?.text.trim().isEmpty ?? true)
                        ? 0
                        : (PaiseParser.parseRupeesToPaise(
                                _paidControllers[m.key]!.text.trim(),
                              ) ??
                              0),
                  ),
            ].where((p) => p.paidPaise > 0).toList(),
          );
    }

    if (_sessionStatus == SessionStatus.draft) {
      final active = await repo.activateSession(sessionId);
      _sessionStatus = active.status;
    }
    if (_sessionStatus == SessionStatus.active) {
      final locked = await repo.lockRoom(sessionId);
      _sessionStatus = locked.status;
    }

    if (_isEventLinked) {
      await ref
          .read(apiClientProvider)
          .post(
            '/sessions/$sessionId/finalize',
            body: const <String, dynamic>{},
            idempotencyKey: _uuid.v4(),
          );
    } else {
      await repo.finalizeSession(
        sessionId,
        payoutMethodType: _selectedPayoutType!,
        payoutMethodValue: _selectedPayoutValue!,
        idempotencyKey: _uuid.v4(),
      );
    }
    return sessionId;
  }

  Future<void> _submitQuickSplit() async {
    final preview = _computePreviewShares();
    final err = _validationError(preview);
    if (err != null) {
      SpliqoToast.warning(context, err);
      return;
    }
    if (_needsPayoutMethod && !_hasPayoutMethod) {
      setState(() => _payoutError = true);
      await _pickPayoutMethod();
      if (!_hasPayoutMethod) {
        return;
      }
    }

    _draftDebounceTimer?.cancel();
    if (_activeDraftSave != null) {
      await _activeDraftSave;
    }
    setState(() => _isSubmitting = true);
    try {
      final String finalSessionId;
      if (_sessionId != null) {
        finalSessionId = await _finalizeExistingSession(preview!);
      } else {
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
        finalSessionId = res.session.id;
      }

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
          unawaited(router.pushReplacement(AppRoutes.settle(finalSessionId)));
        } else {
          await Navigator.of(context).pushReplacement(
            MaterialPageRoute<void>(
              builder: (_) => SettlementScreen(sessionId: finalSessionId),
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
    final sessionId = _sessionId ?? widget.args.initialSession?.id;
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
        trailing: _CasualDraftStatusPill(
          state: _draftStatus,
          onRetry: _draftStatus == _CasualDraftStatusState.error
              ? () => _scheduleDraftSave(immediate: true)
              : null,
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
        onDelete: _sessionId != null ? _confirmAndDeleteDraft : null,
      ),
      body: Align(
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

              // Quick Categories (compact Wrap, all visible without horizontal scroll)
              SubscriptionSectionCard(
                icon: Icons.auto_awesome_rounded,
                iconColor: colors.warningFg,
                title: 'Quick Categories',
                padding: const EdgeInsets.all(AppSpacing.sm + 4),
                child: Wrap(
                  spacing: AppSpacing.xs + 2,
                  runSpacing: AppSpacing.xs + 2,
                  children: [
                    for (final p in _kCasualPresets)
                      ChoiceChip(
                        selected: _presetKey == p.key,
                        showCheckmark: false,
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        labelPadding: const EdgeInsets.only(left: 2, right: 6),
                        label: Text(p.label),
                        avatar: Icon(
                          casualPurchaseIcon(p.key),
                          size: 14,
                          color: _presetKey == p.key
                              ? AppColors.white
                              : colors.berryFg,
                        ),
                        backgroundColor: colors.surfaceVariant,
                        selectedColor: colors.actionBerryBg,
                        side: BorderSide(
                          color: _presetKey == p.key
                              ? colors.actionBerryBg
                              : colors.border,
                        ),
                        labelStyle: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: _presetKey == p.key
                              ? AppColors.white
                              : colors.textPrimary,
                        ),
                        onSelected: (_) {
                          setState(() {
                            _presetKey = p.key;
                            if (_titleController.text.trim().isEmpty ||
                                _kCasualPresets.any(
                                  (x) =>
                                      x.defaultTitle ==
                                      _titleController.text.trim(),
                                )) {
                              _titleController.text = p.defaultTitle;
                            }
                          });
                          _scheduleDraftSave(immediate: true);
                        },
                      ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.sm + 4),

              // Compact Itemized Cart shortcut
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm + 4,
                  vertical: AppSpacing.xs + 2,
                ),
                decoration: BoxDecoration(
                  color: colors.infoSoftBg,
                  borderRadius: AppRadius.roundedMd,
                  border: Border.all(color: colors.infoBorder),
                ),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: AppSpacing.xs,
                  runSpacing: 2,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.receipt_long_rounded,
                          color: colors.infoFg,
                          size: 18,
                        ),
                        const SizedBox(width: AppSpacing.xs + 2),
                        Text(
                          'Blinkit / DMart bill?',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colors.textPrimary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton.icon(
                          onPressed: _isItemizedLoading
                              ? null
                              : () => unawaited(
                                  _openItemizedFlow(scanReceipt: true),
                                ),
                          style: TextButton.styleFrom(
                            foregroundColor: colors.infoFg,
                            visualDensity: VisualDensity.compact,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            minimumSize: const Size(0, 36),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          icon: const Icon(
                            Icons.document_scanner_rounded,
                            size: 16,
                          ),
                          label: const Text(
                            'Scan',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () =>
                              unawaited(_openItemizedFlow(scanReceipt: false)),
                          style: TextButton.styleFrom(
                            foregroundColor: colors.infoFg,
                            visualDensity: VisualDensity.compact,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            minimumSize: const Size(0, 36),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          icon: const Icon(
                            Icons.playlist_add_rounded,
                            size: 17,
                          ),
                          label: const Text(
                            'Itemize',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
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
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton.icon(
                      onPressed: _isOpeningQr
                          ? null
                          : () => unawaited(_openQrInvite()),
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
                      onPressed: _addFromContacts,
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
                  children: [
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _excludePayer,
                      onChanged: (v) {
                        setState(() => _excludePayer = v);
                        _scheduleDraftSave(immediate: true);
                      },
                      secondary: Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: _excludePayer
                              ? colors.warningSoftBg
                              : colors.surfaceVariant,
                          borderRadius: AppRadius.roundedSm,
                          border: Border.all(
                            color: _excludePayer
                                ? colors.warningBorder
                                : colors.border,
                          ),
                        ),
                        child: Icon(
                          Icons.person_off_rounded,
                          size: 18,
                          color: _excludePayer
                              ? colors.warningFg
                              : colors.textSecondary,
                        ),
                      ),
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
                      onChanged: (v) {
                        setState(() {
                          _splitPaymentAtCheckout = v;
                          if (v && _totalPaise > 0 && _paidTotalPaise == 0) {
                            final host = _members.firstWhere((m) => m.isHost);
                            _paidControllers[host.key]?.text = _paiseToPlain(
                              _totalPaise,
                            );
                          }
                        });
                        _scheduleDraftSave(immediate: true);
                      },
                      secondary: Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: _splitPaymentAtCheckout
                              ? colors.infoSoftBg
                              : colors.surfaceVariant,
                          borderRadius: AppRadius.roundedSm,
                          border: Border.all(
                            color: _splitPaymentAtCheckout
                                ? colors.infoBorder
                                : colors.border,
                          ),
                        ),
                        child: Icon(
                          Icons.call_split_rounded,
                          size: 18,
                          color: _splitPaymentAtCheckout
                              ? colors.infoFg
                              : colors.textSecondary,
                        ),
                      ),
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
                          color:
                              _paidTotalPaise == _totalPaise && _totalPaise > 0
                              ? colors.successSoftBg
                              : colors.warningSoftBg,
                          borderRadius: AppRadius.roundedMd,
                        ),
                        child: Text(
                          'Paid ${CurrencyFormatter.formatPaise(_paidTotalPaise)} of ${CurrencyFormatter.formatPaise(_totalPaise)}',
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                            color:
                                _paidTotalPaise == _totalPaise &&
                                    _totalPaise > 0
                                ? colors.successFg
                                : colors.warningFg,
                          ),
                        ),
                      ),
                    ],
                    const Divider(height: AppSpacing.md),
                    for (final m in _members) ...[
                      _buildMemberRow(m, colors, theme, preview),
                      if (m != _members.last)
                        const SizedBox(height: AppSpacing.sm),
                    ],
                  ],
                ),
              ),

              if (_needsPayoutMethod) ...[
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
                  child: Material(
                    color: !_hasPayoutMethod
                        ? (_payoutError
                              ? colors.errorSoftBg
                              : colors.surfaceVariant)
                        : colors.tealSoftBg,
                    borderRadius: AppRadius.roundedMd,
                    child: InkWell(
                      onTap: () => unawaited(_pickPayoutMethod()),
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
                                : (!_hasPayoutMethod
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
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _hasPayoutMethod
                                        ? _selectedPayoutValue!
                                        : 'Tap to select payout UPI',
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      color: colors.textPrimary,
                                    ),
                                  ),
                                  Text(
                                    _hasPayoutMethod
                                        ? 'Tap to change payout UPI'
                                        : 'Required for members to pay their share',
                                    style: theme.textTheme.labelSmall?.copyWith(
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
                ),
              ],
            ],
          ),
        ),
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
                    Wrap(
                      spacing: AppSpacing.xs,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          m.isHost ? '${m.displayName} (You)' : m.displayName,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: colors.textPrimary,
                          ),
                        ),
                        if (m.joinedViaQr)
                          SubscriptionStatusPill(
                            label: 'Joined',
                            bg: colors.successBadgeBg,
                            fg: colors.successFg,
                          ),
                      ],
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
                    onChanged: (_) {
                      setState(() {});
                      _scheduleDraftSave();
                    },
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
                  onPressed: () => unawaited(_removeMember(m)),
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

class _CasualDraftStatusPill extends StatelessWidget {
  const new({required this.state, this.onRetry});

  final _CasualDraftStatusState state;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = AppSemanticColors.of(context);
    final (bg, fg, icon, label) = switch (state) {
      _CasualDraftStatusState.saving => (
        colors.primarySoftBg,
        colors.primaryFg,
        Icons.sync_rounded,
        AppStrings.foodBillSavingPill,
      ),
      _CasualDraftStatusState.error => (
        colors.errorSoftBg,
        colors.errorFg,
        Icons.error_outline_rounded,
        AppStrings.foodBillSaveFailedPill,
      ),
      _CasualDraftStatusState.saved => (
        colors.successBadgeBg,
        colors.successFg,
        Icons.cloud_done_rounded,
        AppStrings.foodBillDraftSavedPill,
      ),
      _CasualDraftStatusState.unsaved => (
        colors.neutralBadgeBg,
        colors.neutralBadgeFg,
        Icons.edit_rounded,
        AppStrings.foodBillUnsavedPill,
      ),
    };

    final pill = SubscriptionStatusPill(
      key: ValueKey('casual_purchase_status_pill_${state.name}'),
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
