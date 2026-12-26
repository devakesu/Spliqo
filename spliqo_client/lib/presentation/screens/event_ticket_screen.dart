import 'dart:async';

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
import 'package:spliqo/data/datasources/supabase_client_provider.dart';
import 'package:spliqo/data/repositories/others_repository.dart';
import 'package:spliqo/domain/models/event_ticket_models.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/travel_ticket_models.dart';
import 'package:spliqo/presentation/screens/event_ticket_participant_screen.dart';
import 'package:spliqo/presentation/widgets/amount_calculator_field.dart';
import 'package:spliqo/presentation/widgets/contact_picker_sheet.dart';
import 'package:spliqo/presentation/widgets/event_ticket_entry_dialog.dart';
import 'package:spliqo/presentation/widgets/invite_share_sheet.dart';
import 'package:spliqo/presentation/widgets/spliqo_dialog.dart';
import 'package:spliqo/presentation/widgets/spliqo_tab_header.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';
import 'package:spliqo/presentation/widgets/subscription_ui_kit.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/event_providers.dart';
import 'package:spliqo/state/event_realtime.dart';
import 'package:spliqo/state/session_providers.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

class _EventTicketDraftItem {
  new({
    required this.localId,
    required this.name,
    required this.unitPricePaise,
    required this.isAddon,
    this.quantity = 1,
    this.seatLabel,
  });

  final String localId;
  String name;
  int unitPricePaise;
  int quantity;
  final bool isAddon;
  String? seatLabel;

  int get lineTotalPaise => unitPricePaise * quantity;
}

enum _TicketDraftStatusState { unsaved, saving, saved, error }

class _TicketMember {
  new({
    required this.key,
    required this.displayName,
    this.phoneNumber,
    this.userId,
    this.participantId,
    this.isHost = false,
    this.joinedViaQr = false,
  });

  final String key;
  final String displayName;
  final String? phoneNumber;
  String? userId;
  String? participantId;
  final bool isHost;
  bool joinedViaQr;
}

/// Event & Movie Tickets screen (`category: other_ticket`).
///
/// Separates:
/// - **Seat Tier Tickets** (`event_ticket`) — e.g. Gold, Recliner, VIP
/// - **F&B & Add-ons** (`addon`) — popcorn/nachos tagged strictly to snackers
/// - **Convenience Fees** (`shared_fee` per ticket holder OR proportional `service_charge_paise`)
class EventTicketScreen extends ConsumerStatefulWidget {
  const new({
    this.args = const EventTicketRouteArgs(),
    this.captureService = const ReceiptCaptureService(),
    super.key,
  });

  final EventTicketRouteArgs args;
  final ReceiptCaptureService captureService;

  @override
  ConsumerState<EventTicketScreen> createState() => _EventTicketScreenState();
}

class _EventTicketScreenState extends ConsumerState<EventTicketScreen> {
  static const Uuid _uuid = Uuid();

  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _venueController = TextEditingController();
  final TextEditingController _platformController = TextEditingController();
  final TextEditingController _convFeeController = TextEditingController();
  final TextEditingController _taxController = TextEditingController();
  final TextEditingController _discountController = TextEditingController();

  String _eventKind = 'movie';
  EventTicketFeeMode _feeMode = EventTicketFeeMode.perTicketHolder;
  bool _isBusy = false;
  bool _isScanning = false;
  bool _isOpeningQr = false;
  bool _pendingDraftResave = false;
  bool _isHydrating = false;
  _TicketDraftStatusState _draftStatus = _TicketDraftStatusState.unsaved;
  Timer? _draftDebounceTimer;
  Future<String?>? _activeDraftSave;

  String? _sessionId;
  SessionStatus _sessionStatus = SessionStatus.draft;
  SessionInviteModel? _cachedInvite;
  RealtimeChannel? _participantsChannel;
  SupabaseClient? _supabaseForRealtime;
  Timer? _participantsDebounce;
  final Set<String> _removedParticipantIds = <String>{};

  final List<_EventTicketDraftItem> _items = [];
  final List<_TicketMember> _members = [];
  final List<TicketFingerprintModel> _fingerprints = [];
  final List<String> _duplicateWarnings = [];

  bool get _isEventLinked =>
      widget.args.eventId != null && widget.args.eventId!.isNotEmpty;

  @override
  void initState() {
    super.initState();
    final user = ref.read(authNotifierProvider).user;
    final hostName = user?.displayName.trim().isNotEmpty == true
        ? user!.displayName.trim()
        : 'Host';
    _members.add(
      _TicketMember(
        key: 'host',
        displayName: hostName,
        userId: user?.id,
        isHost: true,
      ),
    );

    final initialSession = widget.args.initialSession;
    final parsed = widget.args.initialParsedResult;
    if (initialSession != null) {
      _hydrateSession(initialSession);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _sessionId != null) {
          _subscribeParticipants(_sessionId!);
          unawaited(_refreshFullSessionIfNeeded());
          unawaited(_syncServerParticipants(notifyOnJoin: false));
        }
      });
    } else if (parsed != null) {
      _applyParsed(parsed, replace: true);
    } else if (widget.args.mode != EventTicketEntryMode.manual) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(_scanOrImport(widget.args.mode));
        }
      });
    }
    _titleController.addListener(_refresh);
    _venueController.addListener(_refresh);
    _platformController.addListener(_refresh);
    _convFeeController.addListener(_refresh);
    _taxController.addListener(_refresh);
    _discountController.addListener(_refresh);
  }

  void _refresh() {
    if (mounted && !_isHydrating) {
      setState(() {});
      _scheduleDraftSave();
    }
  }

  bool get _canPersistDraft =>
      _titleController.text.trim().isNotEmpty &&
      _items.isNotEmpty &&
      _totalPaise > 0;

  Map<String, dynamic> _buildDraftPayload({required bool forUpdate}) {
    final hostName = _members.first.displayName;
    final draftItems = <Map<String, dynamic>>[];
    var pos = 0;
    for (final item in _items) {
      final kind = item.isAddon ? 'addon' : 'event_ticket';
      for (var q = 0; q < item.quantity; q++) {
        draftItems.add({
          'name': item.name,
          'price_paise': item.unitPricePaise,
          'position': pos++,
          'item_kind': kind,
        });
      }
    }
    if (_feeMode == EventTicketFeeMode.perTicketHolder && _convFeePaise > 0) {
      draftItems.add({
        'name': 'Convenience Fee',
        'price_paise': _convFeePaise,
        'position': pos,
        'item_kind': 'shared_fee',
      });
    }
    return <String, dynamic>{
      'title': _titleController.text.trim(),
      if (!forUpdate) 'category': 'other_ticket',
      if (_isEventLinked) 'event_id': widget.args.eventId,
      'subtotal_paise': _subtotalPaise,
      'tax_paise': _taxPaise,
      'service_charge_paise': _serviceChargePaise,
      'discount_paise': _discountPaise,
      'round_off_paise': 0,
      'total_paise': _totalPaise,
      if (!forUpdate) 'host_display_name': hostName,
      'bill_metadata': {
        'event_kind': _eventKind,
        if (_venueController.text.trim().isNotEmpty)
          'venue': _venueController.text.trim(),
        if (_platformController.text.trim().isNotEmpty)
          'platform': _platformController.text.trim(),
        'fee_mode': _feeMode.name,
      },
      'items': draftItems,
    };
  }

  void _scheduleDraftSave({bool immediate = false}) {
    if (_isBusy || _isScanning || !_canPersistDraft) {
      return;
    }
    _draftDebounceTimer?.cancel();
    if (immediate) {
      unawaited(_persistDraft());
      return;
    }
    if (_draftStatus != _TicketDraftStatusState.saving) {
      setState(() => _draftStatus = _TicketDraftStatusState.unsaved);
    }
    _draftDebounceTimer = Timer(const Duration(milliseconds: 650), () {
      if (mounted) {
        unawaited(_persistDraft());
      }
    });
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
          final match = pending.cast<_TicketMember?>().firstWhere(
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
      // Will retry on next save / Open Room.
    }
  }

  Future<String?> _persistDraft() async {
    if (_activeDraftSave != null) {
      _pendingDraftResave = true;
      return await _activeDraftSave;
    }
    if (!_canPersistDraft) {
      return null;
    }
    final completer = Completer<String?>();
    _activeDraftSave = completer.future;
    if (mounted) {
      setState(() => _draftStatus = _TicketDraftStatusState.saving);
    }
    var savedId = _sessionId;
    try {
      final repo = ref.read(sessionRepositoryProvider);
      final session = savedId == null
          ? await repo.createDraftSession(
              _buildDraftPayload(forUpdate: false),
              idempotencyKey: _uuid.v4(),
            )
          : await repo.updateDraftSession(
              savedId,
              _buildDraftPayload(forUpdate: true),
            );
      savedId = session.id;
      _sessionId = session.id;
      _sessionStatus = session.status;
      await _syncPendingPlaceholders(session.id);
      ref.invalidate(hostDraftSessionsProvider);
      if (_isEventLinked) {
        ref.invalidate(eventDetailProvider(widget.args.eventId!));
      }
      if (mounted) {
        _subscribeParticipants(session.id);
        setState(() => _draftStatus = _TicketDraftStatusState.saved);
      }
      completer.complete(savedId);
    } on Object {
      if (mounted) {
        setState(() => _draftStatus = _TicketDraftStatusState.error);
      }
      completer.complete(null);
    } finally {
      _activeDraftSave = null;
      if (_pendingDraftResave && mounted && !_isBusy) {
        _pendingDraftResave = false;
        _scheduleDraftSave();
      }
    }
    return savedId;
  }

  Future<void> _refreshFullSessionIfNeeded() async {
    final sessionId = _sessionId;
    if (sessionId == null) {
      return;
    }
    try {
      final full = await ref
          .read(sessionRepositoryProvider)
          .fetchSession(sessionId);
      if (!mounted) {
        return;
      }
      if (_items.isEmpty && full.items.isNotEmpty) {
        setState(() {
          _items.clear();
          _hydrateSession(full);
        });
      } else {
        setState(() {
          _sessionStatus = full.status;
          _draftStatus = _TicketDraftStatusState.saved;
        });
      }
    } on Object {
      // Keep locally hydrated draft state if offline/transient error.
    }
  }

  void _hydrateSession(SessionModel s) {
    _isHydrating = true;
    try {
      _sessionId = s.id;
      _sessionStatus = s.status;
      _draftStatus = _TicketDraftStatusState.saved;
      _titleController.text = s.title;
      _venueController.text = s.billMetadata['venue'] ?? '';
      _platformController.text = s.billMetadata['platform'] ?? '';
      _eventKind = s.billMetadata['event_kind'] ?? 'movie';
      final savedFeeMode = s.billMetadata['fee_mode'];
      if (savedFeeMode == EventTicketFeeMode.proportional.name) {
        _feeMode = EventTicketFeeMode.proportional;
      } else if (savedFeeMode == EventTicketFeeMode.perTicketHolder.name) {
        _feeMode = EventTicketFeeMode.perTicketHolder;
      }
      if (s.serviceChargePaise > 0) {
        _convFeeController.text = _plain(s.serviceChargePaise);
        _feeMode = EventTicketFeeMode.proportional;
      }
      if (s.taxPaise > 0) {
        _taxController.text = _plain(s.taxPaise);
      }
      if (s.discountPaise > 0) {
        _discountController.text = _plain(s.discountPaise);
      }
      var sharedFee = 0;
      final groupedIndex = <String, int>{};
      for (final it in s.items) {
        if (it.itemKind == BillItemKind.sharedFee) {
          sharedFee += it.pricePaise;
          continue;
        }
        final isAddon = it.itemKind == BillItemKind.addon;
        final groupKey =
            '${isAddon ? 'a' : 't'}|${it.name.trim().toLowerCase()}|${it.pricePaise}';
        final existingIdx = groupedIndex[groupKey];
        if (existingIdx != null) {
          _items[existingIdx].quantity += 1;
        } else {
          groupedIndex[groupKey] = _items.length;
          _items.add(
            _EventTicketDraftItem(
              localId: it.id,
              name: it.name,
              unitPricePaise: it.pricePaise,
              isAddon: isAddon,
            ),
          );
        }
      }
      if (sharedFee > 0) {
        _convFeeController.text = _plain(sharedFee);
        _feeMode = EventTicketFeeMode.perTicketHolder;
      }
    } finally {
      _isHydrating = false;
    }
  }

  void _applyParsed(ParseEventTicketResult res, {required bool replace}) {
    _isHydrating = true;
    try {
      if (replace) {
        _items.clear();
        _titleController.text = res.eventTitle;
        _venueController.text = res.venue ?? '';
        _platformController.text = res.platform ?? '';
        _eventKind = res.eventKind;
        _convFeeController.text = res.convenienceFeesPaise > 0
            ? _plain(res.convenienceFeesPaise)
            : '';
        _taxController.text = res.taxPaise > 0 ? _plain(res.taxPaise) : '';
        _discountController.text = res.discountPaise > 0
            ? _plain(res.discountPaise)
            : '';
      }
      final groupedIndex = <String, int>{};
      for (var i = 0; i < _items.length; i++) {
        final it = _items[i];
        groupedIndex['${it.isAddon ? 'a' : 't'}|${it.name.trim().toLowerCase()}|${it.unitPricePaise}'] =
            i;
      }
      for (final t in res.tickets) {
        final name = t.seatLabel != null
            ? '${t.tierName} · ${t.seatLabel}'
            : t.tierName;
        final qty = t.quantity > 0 ? t.quantity : 1;
        final groupKey = 't|${name.trim().toLowerCase()}|${t.pricePaise}';
        final existingIdx = groupedIndex[groupKey];
        if (existingIdx != null) {
          _items[existingIdx].quantity += qty;
        } else {
          groupedIndex[groupKey] = _items.length;
          _items.add(
            _EventTicketDraftItem(
              localId: _uuid.v4(),
              name: name,
              unitPricePaise: t.pricePaise,
              quantity: qty,
              isAddon: false,
              seatLabel: t.seatLabel,
            ),
          );
        }
      }
      for (final a in res.addons) {
        final qty = a.quantity > 0 ? a.quantity : 1;
        final groupKey = 'a|${a.name.trim().toLowerCase()}|${a.pricePaise}';
        final existingIdx = groupedIndex[groupKey];
        if (existingIdx != null) {
          _items[existingIdx].quantity += qty;
        } else {
          groupedIndex[groupKey] = _items.length;
          _items.add(
            _EventTicketDraftItem(
              localId: _uuid.v4(),
              name: a.name,
              unitPricePaise: a.pricePaise,
              quantity: qty,
              isAddon: true,
            ),
          );
        }
      }
      _fingerprints.addAll(res.imageFingerprints);
      for (final w in res.duplicateWarnings) {
        _duplicateWarnings.add(w.message);
      }
    } finally {
      _isHydrating = false;
    }
  }

  String _plain(int p) => '${p ~/ 100}.${(p % 100).toString().padLeft(2, '0')}';

  int _parseField(TextEditingController c) => c.text.trim().isEmpty
      ? 0
      : (PaiseParser.parseRupeesToPaise(c.text.trim()) ?? 0);

  int get _convFeePaise => _parseField(_convFeeController);
  int get _taxPaise => _parseField(_taxController);
  int get _discountPaise => _parseField(_discountController);
  int get _itemsSumPaise =>
      _items.fold<int>(0, (acc, i) => acc + i.lineTotalPaise);
  int get _totalUnitCount => _items.fold<int>(0, (acc, i) => acc + i.quantity);
  int get _ticketUnitCount => _items
      .where((i) => !i.isAddon)
      .fold<int>(0, (acc, i) => acc + i.quantity);
  int get _addonUnitCount =>
      _items.where((i) => i.isAddon).fold<int>(0, (acc, i) => acc + i.quantity);
  int get _subtotalPaise =>
      _itemsSumPaise +
      (_feeMode == EventTicketFeeMode.perTicketHolder ? _convFeePaise : 0);
  int get _serviceChargePaise =>
      _feeMode == EventTicketFeeMode.proportional ? _convFeePaise : 0;
  int get _totalPaise =>
      _subtotalPaise + _taxPaise + _serviceChargePaise - _discountPaise;

  @override
  void dispose() {
    _draftDebounceTimer?.cancel();
    _participantsDebounce?.cancel();
    final channel = _participantsChannel;
    if (channel != null) {
      unawaited(_supabaseForRealtime?.removeChannel(channel));
    }
    _titleController.dispose();
    _venueController.dispose();
    _platformController.dispose();
    _convFeeController.dispose();
    _taxController.dispose();
    _discountController.dispose();
    super.dispose();
  }

  Future<void> _scanOrImport(EventTicketEntryMode mode) async {
    setState(() => _isScanning = true);
    var parsedApplied = false;
    try {
      ReceiptUploadBundle? bundle;
      if (mode == EventTicketEntryMode.scan) {
        bundle = await widget.captureService.scanReceiptPages();
      } else if (mode == EventTicketEntryMode.pdf) {
        bundle = await widget.captureService.pickPdfReceipt();
      } else {
        bundle = await widget.captureService.pickGalleryImage();
      }
      if (bundle == null || bundle.documents.isEmpty || !mounted) {
        return;
      }
      final res = await ref
          .read(othersRepositoryProvider)
          .parseEventTickets(
            documents: bundle.documents,
            existingFingerprints: [
              for (final fp in _fingerprints)
                {'image_sha256': fp.imageSha256, 'image_dhash': fp.imageDhash},
            ],
          );
      if (!mounted) {
        return;
      }
      setState(() => _applyParsed(res, replace: _items.isEmpty));
      parsedApplied = true;
      if (res.duplicateWarnings.isNotEmpty) {
        SpliqoToast.warning(context, res.duplicateWarnings.first.message);
      } else {
        SpliqoToast.success(context, 'Booking extracted. Please review.');
      }
    } on Failure catch (f) {
      if (mounted) {
        SpliqoToast.error(context, f.message);
      }
    } on Object {
      if (mounted) {
        SpliqoToast.error(
          context,
          'Could not read booking. Add items manually.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isScanning = false);
      }
    }
    if (parsedApplied && mounted) {
      _scheduleDraftSave(immediate: true);
    }
  }

  Future<void> _showItemDialog({
    required bool isAddon,
    _EventTicketDraftItem? existing,
  }) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final priceCtrl = TextEditingController(
      text: existing != null ? _plain(existing.unitPricePaise) : '',
    );
    var qty = existing?.quantity ?? 1;
    final availableExtra =
        maxItemsPerSession - (_totalUnitCount - (existing?.quantity ?? 0));
    final maxAllowedQty = availableExtra.clamp(1, 50);

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dlgCtx, setDlgState) {
          final unitPaise =
              PaiseParser.parseRupeesToPaise(priceCtrl.text.trim()) ?? 0;
          final colors = AppSemanticColors.of(dlgCtx);
          return AlertDialog(
            title: Text(
              existing != null
                  ? (isAddon ? 'Edit F&B / Snack' : 'Edit Seat Tier Ticket')
                  : (isAddon ? 'Add F&B / Snack' : 'Add Seat Tier Ticket'),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: nameCtrl,
                    maxLength: 80,
                    decoration: InputDecoration(
                      labelText: isAddon ? 'Item name' : 'Tier / Seat label',
                      hintText: isAddon ? 'Large Popcorn Tub' : 'Gold · Row G',
                      counterText: '',
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  AmountCalculatorField(
                    controller: priceCtrl,
                    calculatorTitle: isAddon ? 'Unit Price' : 'Ticket Price',
                    decoration: InputDecoration(
                      labelText: isAddon
                          ? 'Unit price (₹)'
                          : 'Price per ticket (₹)',
                      hintText: isAddon ? '450.00' : '350.00',
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Row(
                    children: [
                      Text(
                        'Quantity',
                        style: Theme.of(dlgCtx).textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: colors.textPrimary,
                        ),
                      ),
                      const Spacer(),
                      IconButton.outlined(
                        tooltip: 'Decrease quantity',
                        onPressed: qty > 1
                            ? () => setDlgState(() => qty--)
                            : null,
                        icon: const Icon(Icons.remove_rounded, size: 18),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.sm + 4,
                        ),
                        child: Text(
                          '$qty',
                          style: Theme.of(dlgCtx).textTheme.titleMedium
                              ?.copyWith(
                                fontWeight: FontWeight.w800,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                        ),
                      ),
                      IconButton.outlined(
                        tooltip: 'Increase quantity',
                        onPressed: qty < maxAllowedQty
                            ? () => setDlgState(() => qty++)
                            : null,
                        icon: const Icon(Icons.add_rounded, size: 18),
                      ),
                    ],
                  ),
                  if (unitPaise > 0) ...[
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      '$qty × ${CurrencyFormatter.formatPaise(unitPaise)} = '
                      '${CurrencyFormatter.formatPaise(unitPaise * qty)}',
                      textAlign: TextAlign.end,
                      style: Theme.of(dlgCtx).textTheme.labelMedium?.copyWith(
                        color: colors.primaryFg,
                        fontWeight: FontWeight.w800,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(existing != null ? 'Save' : 'Add'),
              ),
            ],
          );
        },
      ),
    );
    if (ok == true && mounted) {
      final p = PaiseParser.parseRupeesToPaise(priceCtrl.text.trim()) ?? 0;
      final name = nameCtrl.text.trim();
      if (name.isNotEmpty && p > 0) {
        setState(() {
          if (existing != null) {
            existing
              ..name = name
              ..unitPricePaise = p
              ..quantity = qty;
          } else {
            _items.add(
              _EventTicketDraftItem(
                localId: _uuid.v4(),
                name: name,
                unitPricePaise: p,
                quantity: qty,
                isAddon: isAddon,
              ),
            );
          }
        });
        _scheduleDraftSave(immediate: true);
      }
    }
    nameCtrl.dispose();
    priceCtrl.dispose();
  }

  void _stepItemQuantity(_EventTicketDraftItem item, int delta) {
    final nextQty = item.quantity + delta;
    if (nextQty < 1) {
      return;
    }
    if (delta > 0 && _totalUnitCount >= maxItemsPerSession) {
      SpliqoToast.warning(
        context,
        'Maximum $maxItemsPerSession total units per booking.',
      );
      return;
    }
    setState(() => item.quantity = nextQty);
    _scheduleDraftSave(immediate: true);
  }

  void _subscribeParticipants(String sessionId) {
    if (_participantsChannel != null ||
        !ref.read(eventRealtimeEnabledProvider)) {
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
            .channel('event_ticket_participants_$sessionId')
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
          final match = _members.cast<_TicketMember?>().firstWhere(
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
          _members.add(
            _TicketMember(
              key: 'sp_${sp.id}',
              displayName: sp.displayName,
              userId: sp.userId,
              participantId: sp.id,
              joinedViaQr: sp.userId != null,
            ),
          );
          newlyJoinedNames.add(sp.displayName);
        }
      });
      if (notifyOnJoin && newlyJoinedNames.isNotEmpty && mounted) {
        SpliqoToast.success(
          context,
          newlyJoinedNames.length == 1
              ? '${newlyJoinedNames.first} joined via QR.'
              : '${newlyJoinedNames.length} participants joined via QR.',
        );
      }
    } on Object {
      // Transient sync failure; next signal or sheet close retries.
    }
  }

  Future<void> _openQrInvite() async {
    if (_isOpeningQr) {
      return;
    }
    if (_titleController.text.trim().isEmpty || _items.isEmpty) {
      SpliqoToast.info(
        context,
        'Enter a title and add at least 1 ticket first to generate an invite QR.',
      );
      return;
    }
    if (_totalPaise <= 0) {
      SpliqoToast.warning(context, 'Total booking amount must be positive.');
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
        sessionTitle: _titleController.text.trim(),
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

  Future<void> _removeMember(_TicketMember m) async {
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
    if (mounted) {
      setState(() => _members.remove(m));
    }
  }

  Future<void> _addFromContacts() async {
    final picked = await ContactPickerSheet.show(
      context,
      existingNamesLower: {
        for (final m in _members) m.displayName.trim().toLowerCase(),
      },
      maxAddCount: (30 - _members.length).clamp(0, 30),
      title: 'Add Participants',
      emptyActionLabel: 'Select Participants',
      manualSubmitLabel: 'Add Participant',
    );
    if (picked == null || picked.isEmpty || !mounted) {
      return;
    }
    setState(() {
      for (final c in picked) {
        if (_members.length >= 30) {
          break;
        }
        final dup = _members.any(
          (m) => c.phoneNumber.isNotEmpty && m.phoneNumber == c.phoneNumber,
        );
        if (dup) {
          continue;
        }
        _members.add(
          _TicketMember(
            key: _uuid.v4(),
            displayName: c.displayName,
            phoneNumber: c.phoneNumber,
          ),
        );
      }
    });
    if (_sessionId != null) {
      unawaited(_syncPendingPlaceholders(_sessionId!));
    }
  }

  Future<void> _continueToReview() async {
    if (_titleController.text.trim().isEmpty) {
      SpliqoToast.warning(context, 'Enter an event or movie title.');
      return;
    }
    if (_items.isEmpty) {
      SpliqoToast.warning(context, 'Add at least 1 ticket before continuing.');
      return;
    }
    if (_totalPaise <= 0) {
      SpliqoToast.warning(context, 'Total booking amount must be positive.');
      return;
    }

    _draftDebounceTimer?.cancel();
    if (_activeDraftSave != null) {
      await _activeDraftSave;
    }
    setState(() => _isBusy = true);
    try {
      final repo = ref.read(sessionRepositoryProvider);
      final session = _sessionId == null
          ? await repo.createDraftSession(
              _buildDraftPayload(forUpdate: false),
              idempotencyKey: _uuid.v4(),
            )
          : await repo.updateDraftSession(
              _sessionId!,
              _buildDraftPayload(forUpdate: true),
            );
      _sessionId = session.id;
      _sessionStatus = session.status;

      // Sync placeholder contacts (if any) not already added on server
      final nonHost = _members
          .where(
            (m) =>
                !m.isHost &&
                m.participantId == null &&
                (m.phoneNumber?.isNotEmpty ?? false),
          )
          .toList();
      if (nonHost.isNotEmpty) {
        await repo.createPlaceholderParticipants(
          sessionId: session.id,
          participants: [
            for (final m in nonHost)
              (displayName: m.displayName, phoneNumber: m.phoneNumber!),
          ],
        );
      }

      if (session.status == SessionStatus.draft) {
        final active = await repo.activateSession(session.id);
        _sessionStatus = active.status;
      }
      ref
        ..invalidate(hostDraftSessionsProvider)
        ..invalidate(activeSessionsProvider);
      if (_isEventLinked) {
        ref.invalidate(eventDetailProvider(widget.args.eventId!));
      }

      if (!mounted) {
        return;
      }
      unawaited(HapticFeedbackService.impact());
      // Open the active claiming room (NOT HostReviewScreen) so participants
      // can claim tickets/add-ons and locking/reopening follows active <-> reviewing.
      final router = GoRouter.maybeOf(context);
      if (router != null) {
        unawaited(
          router.pushReplacement(AppRoutes.otherTicketsSession(session.id)),
        );
      } else {
        await Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(
            builder: (_) => EventTicketParticipantScreen(sessionId: session.id),
          ),
        );
      }
    } on Failure catch (f) {
      if (mounted) {
        SpliqoToast.error(context, f.message);
      }
    } on Object {
      if (mounted) {
        SpliqoToast.error(context, 'Could not start ticket split.');
      }
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  Future<void> _confirmDeleteDraft() async {
    final sid = _sessionId;
    if (sid == null) {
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
          'This permanently deletes the ticket booking draft.',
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
    await ref.read(sessionRepositoryProvider).deleteSession(sid);
    ref.invalidate(hostDraftSessionsProvider);
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final tickets = _items.where((i) => !i.isAddon).toList();
    final addons = _items.where((i) => i.isAddon).toList();

    return Scaffold(
      appBar: SpliqoTabHeader(
        title: 'Event & Movie Tickets',
        subtitle: _isEventLinked
            ? 'Event: ${widget.args.eventTitle ?? 'Group Event'}'
            : 'Seat tiers, F&B & booking fees',
        trailing: IconButton(
          tooltip: 'Scan or import booking',
          onPressed: _isScanning
              ? null
              : () async {
                  final mode = await EventTicketEntryDialog.show(context);
                  if (mode != null &&
                      mode != EventTicketEntryMode.manual &&
                      mounted) {
                    unawaited(_scanOrImport(mode));
                  }
                },
          icon: const Icon(Icons.document_scanner_rounded),
        ),
      ),
      bottomNavigationBar: SubscriptionStickyBottomBar(
        statusIcon: _items.isNotEmpty
            ? Icons.confirmation_number_rounded
            : Icons.info_outline_rounded,
        statusColor: _items.isNotEmpty ? colors.berryFg : colors.warningFg,
        statusText: '$_ticketUnitCount ticket(s) · $_addonUnitCount add-on(s)',
        amountPaise: _totalPaise > 0 ? _totalPaise : 0,
        buttonLabel: 'Open Room & Assign Seats',
        buttonIcon: Icons.arrow_forward_rounded,
        buttonColor: colors.actionBerryBg,
        isBusy: _isBusy || _isScanning,
        onPressed: _continueToReview,
        onDelete: _sessionId != null ? _confirmDeleteDraft : null,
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
              if (_duplicateWarnings.isNotEmpty) ...[
                Container(
                  padding: const EdgeInsets.all(AppSpacing.sm + 4),
                  decoration: BoxDecoration(
                    color: colors.warningSoftBg,
                    borderRadius: AppRadius.roundedMd,
                    border: Border.all(color: colors.warningBorder),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        color: colors.warningFg,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          _duplicateWarnings.first,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.warningFg,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
              ],
              SubscriptionSectionCard(
                icon: eventKindIcon(_eventKind),
                iconColor: colors.berryFg,
                title: 'Booking Details',
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md,
                  vertical: AppSpacing.sm + 4,
                ),
                headerSpacing: AppSpacing.sm,
                trailing: _TicketDraftStatusPill(
                  state: _draftStatus,
                  onRetry: _draftStatus == _TicketDraftStatusState.error
                      ? () => _scheduleDraftSave(immediate: true)
                      : null,
                ),
                child: Column(
                  children: [
                    TextField(
                      controller: _titleController,
                      decoration: const InputDecoration(
                        labelText: 'Movie / Concert / Event Title',
                        hintText: 'e.g. Coldplay Mumbai · IMAX Show',
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _venueController,
                            decoration: const InputDecoration(
                              labelText: 'Venue (optional)',
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: TextField(
                            controller: _platformController,
                            decoration: const InputDecoration(
                              labelText: 'Platform (optional)',
                              hintText: 'BookMyShow',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              SubscriptionSectionCard(
                icon: Icons.confirmation_number_rounded,
                iconColor: colors.infoFg,
                title: 'Seat Tier Tickets ($_ticketUnitCount)',
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md,
                  vertical: AppSpacing.sm + 4,
                ),
                headerSpacing: AppSpacing.xs + 2,
                trailing: TextButton.icon(
                  onPressed: () => _showItemDialog(isAddon: false),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    minimumSize: const Size(0, 34),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Add'),
                ),
                child: tickets.isEmpty
                    ? Text(
                        'No tickets added yet. Scan a booking or tap Add.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.textSecondary,
                        ),
                      )
                    : Column(
                        children: [
                          for (var i = 0; i < tickets.length; i++) ...[
                            _buildDraftItemRow(tickets[i], colors, theme),
                            if (i < tickets.length - 1)
                              const Divider(height: AppSpacing.sm + 2),
                          ],
                        ],
                      ),
              ),
              const SizedBox(height: AppSpacing.md),
              SubscriptionSectionCard(
                icon: Icons.fastfood_rounded,
                iconColor: colors.secondaryFg,
                title: 'F&B & Add-ons ($_addonUnitCount)',
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md,
                  vertical: AppSpacing.sm + 4,
                ),
                headerSpacing: AppSpacing.xs + 2,
                trailing: TextButton.icon(
                  onPressed: () => _showItemDialog(isAddon: true),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    minimumSize: const Size(0, 34),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Add'),
                ),
                child: addons.isEmpty
                    ? Text(
                        'Popcorn, drinks or merch — kept separate so non-snackers never pay.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.textSecondary,
                        ),
                      )
                    : Column(
                        children: [
                          for (var i = 0; i < addons.length; i++) ...[
                            _buildDraftItemRow(addons[i], colors, theme),
                            if (i < addons.length - 1)
                              const Divider(height: AppSpacing.sm + 2),
                          ],
                        ],
                      ),
              ),
              const SizedBox(height: AppSpacing.md),
              SubscriptionSectionCard(
                icon: Icons.receipt_rounded,
                iconColor: colors.warningFg,
                title: 'Convenience Fees & Offers',
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md,
                  vertical: AppSpacing.sm + 4,
                ),
                headerSpacing: AppSpacing.sm,
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: ChoiceChip(
                            selected:
                                _feeMode == EventTicketFeeMode.perTicketHolder,
                            label: const Text('Per Ticket Holder'),
                            onSelected: (_) {
                              setState(
                                () => _feeMode =
                                    EventTicketFeeMode.perTicketHolder,
                              );
                              _scheduleDraftSave(immediate: true);
                            },
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: ChoiceChip(
                            selected:
                                _feeMode == EventTicketFeeMode.proportional,
                            label: const Text('Proportional'),
                            onSelected: (_) {
                              setState(
                                () =>
                                    _feeMode = EventTicketFeeMode.proportional,
                              );
                              _scheduleDraftSave(immediate: true);
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    AmountCalculatorField(
                      controller: _convFeeController,
                      calculatorTitle: 'Convenience Fee',
                      decoration: const InputDecoration(
                        labelText: 'Convenience Fee + GST on Fee (₹)',
                        hintText: '85.00',
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Row(
                      children: [
                        Expanded(
                          child: AmountCalculatorField(
                            controller: _taxController,
                            calculatorTitle: 'Ticket GST',
                            decoration: const InputDecoration(
                              labelText: 'Ticket GST (₹)',
                              hintText: '0.00',
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: AmountCalculatorField(
                            controller: _discountController,
                            calculatorTitle: 'Discount',
                            decoration: const InputDecoration(
                              labelText: 'Discount (₹)',
                              hintText: '0.00',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              SubscriptionSectionCard(
                icon: Icons.group_rounded,
                iconColor: colors.primaryFg,
                title: 'Participants (${_members.length})',
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md,
                  vertical: AppSpacing.sm + 4,
                ),
                headerSpacing: AppSpacing.xs + 2,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton.icon(
                      onPressed: _isOpeningQr
                          ? null
                          : () => unawaited(_openQrInvite()),
                      style: TextButton.styleFrom(
                        foregroundColor: colors.primaryFg,
                        visualDensity: VisualDensity.compact,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        minimumSize: const Size(0, 34),
                        padding: const EdgeInsets.symmetric(horizontal: 6),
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
                        visualDensity: VisualDensity.compact,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        minimumSize: const Size(0, 34),
                        padding: const EdgeInsets.symmetric(horizontal: 6),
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
                child: Wrap(
                  spacing: AppSpacing.xs + 2,
                  runSpacing: AppSpacing.xs + 2,
                  children: [
                    for (final m in _members)
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              m.isHost
                                  ? '${m.displayName} (Host)'
                                  : m.displayName,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (m.joinedViaQr) ...[
                              const SizedBox(width: 4),
                              Icon(
                                Icons.verified_rounded,
                                size: 14,
                                color: colors.successFg,
                              ),
                            ],
                          ],
                        ),
                        onDeleted: m.isHost
                            ? null
                            : () => unawaited(_removeMember(m)),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDraftItemRow(
    _EventTicketDraftItem item,
    AppSemanticColors colors,
    ThemeData theme,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: InkWell(
                  borderRadius: AppRadius.roundedSm,
                  onTap: () => unawaited(
                    _showItemDialog(isAddon: item.isAddon, existing: item),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.name,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: colors.textPrimary,
                          ),
                        ),
                        Text(
                          '${item.quantity} × ${CurrencyFormatter.formatPaise(item.unitPricePaise)}',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.textSecondary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Text(
                CurrencyFormatter.formatPaise(item.lineTotalPaise),
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: colors.textPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              IconButton(
                tooltip: item.isAddon ? 'Remove add-on' : 'Remove ticket',
                visualDensity: VisualDensity.compact,
                onPressed: () {
                  setState(() => _items.remove(item));
                  _scheduleDraftSave(immediate: true);
                },
                icon: Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: colors.textMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surfaceVariant,
                  borderRadius: AppRadius.roundedFull,
                  border: Border.all(color: colors.border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Decrease quantity',
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: item.quantity > 1
                          ? () => _stepItemQuantity(item, -1)
                          : null,
                      icon: const Icon(Icons.remove_rounded, size: 16),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Text(
                        '${item.quantity}',
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: colors.textPrimary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Increase quantity',
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: () => _stepItemQuantity(item, 1),
                      icon: const Icon(Icons.add_rounded, size: 16),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.xs + 2),
              Text(
                item.isAddon
                    ? 'units'
                    : (item.quantity == 1 ? 'seat' : 'seats'),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.textMuted,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TicketDraftStatusPill extends StatelessWidget {
  const new({required this.state, this.onRetry});

  final _TicketDraftStatusState state;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = AppSemanticColors.of(context);
    final (bg, fg, icon, label) = switch (state) {
      _TicketDraftStatusState.saving => (
        colors.primarySoftBg,
        colors.primaryFg,
        Icons.sync_rounded,
        AppStrings.foodBillSavingPill,
      ),
      _TicketDraftStatusState.error => (
        colors.errorSoftBg,
        colors.errorFg,
        Icons.error_outline_rounded,
        AppStrings.foodBillSaveFailedPill,
      ),
      _TicketDraftStatusState.saved => (
        colors.successBadgeBg,
        colors.successFg,
        Icons.cloud_done_rounded,
        AppStrings.foodBillDraftSavedPill,
      ),
      _TicketDraftStatusState.unsaved => (
        colors.neutralBadgeBg,
        colors.neutralBadgeFg,
        Icons.edit_rounded,
        AppStrings.foodBillUnsavedPill,
      ),
    };

    final pill = SubscriptionStatusPill(
      key: ValueKey('event_ticket_status_pill_${state.name}'),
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
