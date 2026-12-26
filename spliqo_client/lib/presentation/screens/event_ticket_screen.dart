import 'dart:async';

import 'package:flutter/material.dart';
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
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/travel_ticket_models.dart';
import 'package:spliqo/presentation/screens/host_review_screen.dart';
import 'package:spliqo/presentation/widgets/amount_calculator_field.dart';
import 'package:spliqo/presentation/widgets/contact_picker_sheet.dart';
import 'package:spliqo/presentation/widgets/event_ticket_entry_dialog.dart';
import 'package:spliqo/presentation/widgets/spliqo_dialog.dart';
import 'package:spliqo/presentation/widgets/spliqo_tab_header.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';
import 'package:spliqo/presentation/widgets/subscription_ui_kit.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/event_providers.dart';
import 'package:spliqo/state/session_providers.dart';
import 'package:uuid/uuid.dart';

class _EventTicketDraftItem {
  new({
    required this.localId,
    required this.name,
    required this.pricePaise,
    required this.isAddon,
    this.seatLabel,
  });

  final String localId;
  String name;
  int pricePaise;
  final bool isAddon;
  String? seatLabel;
}

class _TicketMember {
  const new({
    required this.key,
    required this.displayName,
    this.phoneNumber,
    this.isHost = false,
  });

  final String key;
  final String displayName;
  final String? phoneNumber;
  final bool isHost;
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
  String? _sessionId;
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
      _TicketMember(key: 'host', displayName: hostName, isHost: true),
    );

    final initialSession = widget.args.initialSession;
    final parsed = widget.args.initialParsedResult;
    if (initialSession != null) {
      _hydrateSession(initialSession);
    } else if (parsed != null) {
      _applyParsed(parsed, replace: true);
    } else if (widget.args.mode != EventTicketEntryMode.manual) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(_scanOrImport(widget.args.mode));
        }
      });
    }
    _convFeeController.addListener(_refresh);
    _taxController.addListener(_refresh);
    _discountController.addListener(_refresh);
  }

  void _refresh() {
    if (mounted) {
      setState(() {});
    }
  }

  void _hydrateSession(SessionModel s) {
    _sessionId = s.id;
    _titleController.text = s.title;
    _venueController.text = s.billMetadata['venue'] ?? '';
    _platformController.text = s.billMetadata['platform'] ?? '';
    _eventKind = s.billMetadata['event_kind'] ?? 'movie';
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
    for (final it in s.items) {
      if (it.itemKind == BillItemKind.sharedFee) {
        sharedFee += it.pricePaise;
        continue;
      }
      _items.add(
        _EventTicketDraftItem(
          localId: it.id,
          name: it.name,
          pricePaise: it.pricePaise,
          isAddon: it.itemKind == BillItemKind.addon,
        ),
      );
    }
    if (sharedFee > 0) {
      _convFeeController.text = _plain(sharedFee);
      _feeMode = EventTicketFeeMode.perTicketHolder;
    }
  }

  void _applyParsed(ParseEventTicketResult res, {required bool replace}) {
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
    for (final t in res.tickets) {
      _items.add(
        _EventTicketDraftItem(
          localId: _uuid.v4(),
          name: t.seatLabel != null
              ? '${t.tierName} · ${t.seatLabel}'
              : t.tierName,
          pricePaise: t.pricePaise,
          isAddon: false,
          seatLabel: t.seatLabel,
        ),
      );
    }
    for (final a in res.addons) {
      _items.add(
        _EventTicketDraftItem(
          localId: _uuid.v4(),
          name: a.name,
          pricePaise: a.pricePaise,
          isAddon: true,
        ),
      );
    }
    _fingerprints.addAll(res.imageFingerprints);
    for (final w in res.duplicateWarnings) {
      _duplicateWarnings.add(w.message);
    }
  }

  String _plain(int p) => '${p ~/ 100}.${(p % 100).toString().padLeft(2, '0')}';

  int _parseField(TextEditingController c) => c.text.trim().isEmpty
      ? 0
      : (PaiseParser.parseRupeesToPaise(c.text.trim()) ?? 0);

  int get _convFeePaise => _parseField(_convFeeController);
  int get _taxPaise => _parseField(_taxController);
  int get _discountPaise => _parseField(_discountController);
  int get _itemsSumPaise => _items.fold<int>(0, (acc, i) => acc + i.pricePaise);
  int get _subtotalPaise =>
      _itemsSumPaise +
      (_feeMode == EventTicketFeeMode.perTicketHolder ? _convFeePaise : 0);
  int get _serviceChargePaise =>
      _feeMode == EventTicketFeeMode.proportional ? _convFeePaise : 0;
  int get _totalPaise =>
      _subtotalPaise + _taxPaise + _serviceChargePaise - _discountPaise;

  @override
  void dispose() {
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
  }

  Future<void> _showAddItemDialog({required bool isAddon}) async {
    final nameCtrl = TextEditingController();
    final priceCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isAddon ? 'Add F&B / Snack' : 'Add Seat Tier Ticket'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              decoration: InputDecoration(
                labelText: isAddon ? 'Item name' : 'Tier / Seat label',
                hintText: isAddon ? 'Large Popcorn Tub' : 'Gold · G12',
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            AmountCalculatorField(
              controller: priceCtrl,
              calculatorTitle: isAddon ? 'Add-on Price' : 'Ticket Price',
              decoration: InputDecoration(
                labelText: 'Price (₹)',
                hintText: isAddon ? '450.00' : '350.00',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      final p = PaiseParser.parseRupeesToPaise(priceCtrl.text.trim()) ?? 0;
      final name = nameCtrl.text.trim();
      if (name.isNotEmpty && p > 0) {
        setState(() {
          _items.add(
            _EventTicketDraftItem(
              localId: _uuid.v4(),
              name: name,
              pricePaise: p,
              isAddon: isAddon,
            ),
          );
        });
      }
    }
    nameCtrl.dispose();
    priceCtrl.dispose();
  }

  Future<void> _addFromContacts() async {
    final picked = await ContactPickerSheet.show(
      context,
      existingNamesLower: {
        for (final m in _members) m.displayName.trim().toLowerCase(),
      },
      maxAddCount: (30 - _members.length).clamp(0, 30),
      title: 'Add Guests',
      emptyActionLabel: 'Select Guests',
      manualSubmitLabel: 'Add Guest',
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

    setState(() => _isBusy = true);
    try {
      final repo = ref.read(sessionRepositoryProvider);
      final hostName = _members.first.displayName;
      final draftItems = <Map<String, dynamic>>[
        for (var i = 0; i < _items.length; i++)
          {
            'name': _items[i].name,
            'price_paise': _items[i].pricePaise,
            'position': i,
            'item_kind': _items[i].isAddon ? 'addon' : 'event_ticket',
          },
        if (_feeMode == EventTicketFeeMode.perTicketHolder && _convFeePaise > 0)
          {
            'name': 'Convenience Fee',
            'price_paise': _convFeePaise,
            'position': _items.length,
            'item_kind': 'shared_fee',
          },
      ];

      final body = <String, dynamic>{
        'title': _titleController.text.trim(),
        'category': 'other_ticket',
        if (_isEventLinked) 'event_id': widget.args.eventId,
        'subtotal_paise': _subtotalPaise,
        'tax_paise': _taxPaise,
        'service_charge_paise': _serviceChargePaise,
        'discount_paise': _discountPaise,
        'round_off_paise': 0,
        'total_paise': _totalPaise,
        'host_display_name': hostName,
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

      final session = _sessionId == null
          ? await repo.createDraftSession(body, idempotencyKey: _uuid.v4())
          : await repo.updateDraftSession(_sessionId!, body);
      _sessionId = session.id;

      // Sync placeholder contacts (if any) and activate
      final nonHost = _members
          .where((m) => !m.isHost && (m.phoneNumber?.isNotEmpty ?? false))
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
        await repo.activateSession(session.id);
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
      final router = GoRouter.maybeOf(context);
      if (router != null) {
        unawaited(router.pushReplacement(AppRoutes.review(session.id)));
      } else {
        await Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(
            builder: (_) => HostReviewScreen(sessionId: session.id),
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
        statusText: '${tickets.length} ticket(s) · ${addons.length} add-on(s)',
        amountPaise: _totalPaise > 0 ? _totalPaise : 0,
        buttonLabel: 'Open Room & Assign Seats',
        buttonIcon: Icons.arrow_forward_rounded,
        buttonColor: colors.actionBerryBg,
        isBusy: _isBusy || _isScanning,
        onPressed: _continueToReview,
        onDelete: _sessionId != null ? _confirmDeleteDraft : null,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.md,
          AppSpacing.md,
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
                  Icon(Icons.warning_amber_rounded, color: colors.warningFg),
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
            title: 'Seat Tier Tickets (${tickets.length})',
            trailing: TextButton.icon(
              onPressed: () => _showAddItemDialog(isAddon: false),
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
                      for (final t in tickets)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            t.name,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                CurrencyFormatter.formatPaise(t.pricePaise),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              IconButton(
                                tooltip: 'Remove ticket',
                                onPressed: () =>
                                    setState(() => _items.remove(t)),
                                icon: const Icon(Icons.close_rounded, size: 18),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
          ),
          const SizedBox(height: AppSpacing.md),
          SubscriptionSectionCard(
            icon: Icons.fastfood_rounded,
            iconColor: colors.secondaryFg,
            title: 'F&B & Add-ons (${addons.length})',
            trailing: TextButton.icon(
              onPressed: () => _showAddItemDialog(isAddon: true),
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
                      for (final a in addons)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            a.name,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                CurrencyFormatter.formatPaise(a.pricePaise),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              IconButton(
                                tooltip: 'Remove add-on',
                                onPressed: () =>
                                    setState(() => _items.remove(a)),
                                icon: const Icon(Icons.close_rounded, size: 18),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
          ),
          const SizedBox(height: AppSpacing.md),
          SubscriptionSectionCard(
            icon: Icons.receipt_rounded,
            iconColor: colors.warningFg,
            title: 'Convenience Fees & Offers',
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: ChoiceChip(
                        selected:
                            _feeMode == EventTicketFeeMode.perTicketHolder,
                        label: const Text('Per Ticket Holder'),
                        onSelected: (_) => setState(
                          () => _feeMode = EventTicketFeeMode.perTicketHolder,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: ChoiceChip(
                        selected: _feeMode == EventTicketFeeMode.proportional,
                        label: const Text('Proportional'),
                        onSelected: (_) => setState(
                          () => _feeMode = EventTicketFeeMode.proportional,
                        ),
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
            title: 'Guests (${_members.length})',
            trailing: TextButton.icon(
              onPressed: _addFromContacts,
              icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
              label: const Text('Contacts'),
            ),
            child: Wrap(
              spacing: AppSpacing.xs + 2,
              runSpacing: AppSpacing.xs + 2,
              children: [
                for (final m in _members)
                  Chip(
                    label: Text(
                      m.isHost ? '${m.displayName} (Host)' : m.displayName,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    onDeleted: m.isHost
                        ? null
                        : () => setState(() => _members.remove(m)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
