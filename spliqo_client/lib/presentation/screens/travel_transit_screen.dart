import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/errors/failures.dart';
import 'package:spliqo/core/router/route_paths.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/contact_picker_service.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/core/utils/paise_parser.dart';
import 'package:spliqo/core/utils/receipt_image_service.dart';
import 'package:spliqo/core/utils/sha256_util.dart';
import 'package:spliqo/core/utils/spliqo_invite_link.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/travel_ticket_models.dart';
import 'package:spliqo/domain/travel/fuzzy_matcher.dart';
import 'package:spliqo/domain/travel/travel_fee_calculator.dart';
import 'package:spliqo/presentation/screens/active_room_screen.dart';
import 'package:spliqo/presentation/screens/host_review_screen.dart';
import 'package:spliqo/presentation/widgets/animated_paise_counter.dart';
import 'package:spliqo/presentation/widgets/contact_picker_sheet.dart';
import 'package:spliqo/presentation/widgets/participant_avatar.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/presentation/widgets/spliqo_tab_header.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';
import 'package:spliqo/presentation/widgets/travel/travel_fare_bucket_card.dart';
import 'package:spliqo/presentation/widgets/travel/travel_fee_controls_card.dart';
import 'package:spliqo/presentation/widgets/travel/travel_named_ticket_card.dart';
import 'package:spliqo/presentation/widgets/travel_ticket_entry_dialog.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/session_providers.dart';
import 'package:uuid/uuid.dart';

/// Phase 2 Travel (Bus / Metro / Train) multi-ticket splitting screen.
///
/// Supports:
/// - Named tickets (IRCTC / RedBus / Intercity AC Bus) with fuzzy auto-match
/// - Unnamed mixed fares (KSRTC / Private Bus strips / Metro QR) in fare buckets
/// - Multiple ticket scans with exact SHA-256, dHash, and PNR/ref duplicate warnings
/// - Device contact display names (local-only) & manual placeholder participants
/// - Per-ticket slot invite links (`max_uses = 1`) & room invite link
/// - Smart / Equal / Proportional fee modes mapped cleanly onto `bill_items`
class TravelTransitScreen extends ConsumerStatefulWidget {
  const new({
    required this.args,
    this.captureService = const ReceiptCaptureService(),
    this.contactService = const DeviceContactPickerService(),
    super.key,
  });

  final TravelTransitRouteArgs args;
  final ReceiptCaptureService captureService;
  final ContactPickerService contactService;

  @override
  ConsumerState<TravelTransitScreen> createState() =>
      _TravelTransitScreenState();
}

class _TravelTransitScreenState extends ConsumerState<TravelTransitScreen> {
  static const Uuid _uuid = Uuid();

  final TextEditingController _titleController = TextEditingController(
    text: AppStrings.travelDefaultTitle,
  );
  final TextEditingController _flatFeesController = TextEditingController();
  final TextEditingController _pgChargesController = TextEditingController();
  final TextEditingController _gstController = TextEditingController();
  final TextEditingController _discountController = TextEditingController();

  TravelSplitMode _splitMode = TravelSplitMode.byTicket;
  TravelFeeMode _feeMode = TravelFeeMode.smart;
  bool _allowMultiPerPerson = false;
  bool _isBusy = false;
  String? _busyMessage;

  String? _sessionId;
  List<ParticipantModel> _participants = const <ParticipantModel>[];
  List<DraftTravelTicket> _tickets = <DraftTravelTicket>[];
  final List<TicketFingerprintModel> _fingerprints = <TicketFingerprintModel>[];
  final Map<String, String> _billMetadata = <String, String>{};
  int _roundOffPaise = 0;

  bool get _hasNamedTickets => _tickets.any((t) => t.isNamed);

  @override
  void initState() {
    super.initState();
    final initialSession = widget.args.initialSession;
    final initialParsed = widget.args.initialParsedResult;

    if (initialSession != null) {
      _hydrateFromSession(initialSession);
    } else if (initialParsed != null) {
      _applyParsedResult(initialParsed, replaceExisting: true);
    } else if (widget.args.mode != TravelEntryMode.manual) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(_triggerEntryCapture(widget.args.mode));
        }
      });
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _flatFeesController.dispose();
    _pgChargesController.dispose();
    _gstController.dispose();
    _discountController.dispose();
    super.dispose();
  }

  void _hydrateFromSession(SessionModel session) {
    _sessionId = session.id;
    _titleController.text = session.title;
    _roundOffPaise = session.roundOffPaise;
    _billMetadata
      ..clear()
      ..addAll(session.billMetadata);

    var flatFee = 0;
    final loadedTickets = <DraftTravelTicket>[];
    for (final item in session.items) {
      if (item.isSharedFee) {
        flatFee += item.pricePaise;
        continue;
      }
      loadedTickets.add(
        DraftTravelTicket(
          localId: _uuid.v4(),
          serverItemId: item.id,
          passengerName: item.name,
          farePaise: item.pricePaise,
          isNamed: true,
        ),
      );
    }
    _tickets = loadedTickets;
    if (flatFee > 0) {
      _flatFeesController.text = _paiseToEditableString(flatFee);
    }
    if (session.serviceChargePaise > 0) {
      _pgChargesController.text = _paiseToEditableString(
        session.serviceChargePaise,
      );
    }
    if (session.taxPaise > 0) {
      _gstController.text = _paiseToEditableString(session.taxPaise);
    }
    if (session.discountPaise > 0) {
      _discountController.text = _paiseToEditableString(session.discountPaise);
    }
    unawaited(_refreshParticipants(session.id));
  }

  Future<void> _refreshParticipants(String sessionId) async {
    try {
      final list = await ref
          .read(sessionRepositoryProvider)
          .fetchParticipants(sessionId);
      if (!mounted) {
        return;
      }
      setState(() {
        _participants = list;
        _runAutoMatch();
      });
    } on Object {
      // Keep current roster if refresh fails transiently.
    }
  }

  String _paiseToEditableString(int paise) {
    if (paise == 0) {
      return '';
    }
    final rupees = paise ~/ 100;
    final rem = paise % 100;
    return rem == 0 ? '$rupees' : '$rupees.${rem.toString().padLeft(2, '0')}';
  }

  int _parsePaiseOrZero(TextEditingController controller) {
    final text = controller.text.trim();
    if (text.isEmpty) {
      return 0;
    }
    return PaiseParser.parseRupeesToPaise(text, allowZero: true) ?? 0;
  }

  TravelDraftCalculation get _calculation => TravelFeeCalculator.calculate(
    tickets: _tickets,
    flatFeesPaise: _parsePaiseOrZero(_flatFeesController),
    pgChargesPaise: _parsePaiseOrZero(_pgChargesController),
    gstPaise: _parsePaiseOrZero(_gstController),
    discountPaise: _parsePaiseOrZero(_discountController),
    roundOffPaise: _roundOffPaise,
    feeMode: _feeMode,
  );

  int get _activeTicketCount => _tickets.where((t) => t.farePaise > 0).length;

  int get _assignedTicketCount => _tickets
      .where((t) => t.farePaise > 0 && t.assignedParticipantId != null)
      .length;

  bool get _allTicketsAssigned =>
      _activeTicketCount > 0 && _assignedTicketCount == _activeTicketCount;

  Future<void> _triggerEntryCapture(TravelEntryMode mode) async {
    ReceiptUploadBundle? bundle;
    try {
      switch (mode) {
        case TravelEntryMode.cameraScan:
          bundle = await widget.captureService.scanReceiptPages();
        case TravelEntryMode.galleryImages:
          bundle = await widget.captureService.pickMultipleGalleryImages();
        case TravelEntryMode.pdfImport:
          bundle = await widget.captureService.pickPdfReceipt();
        case TravelEntryMode.manual:
          _openAddManualTicketSheet();
          return;
      }
    } on Failure catch (e) {
      if (mounted) {
        SpliqoToast.error(context, e.message);
      }
      return;
    }
    if (bundle == null || bundle.documents.isEmpty || !mounted) {
      return;
    }
    await _parseAndMergeDocuments(bundle.documents);
  }

  Future<void> _parseAndMergeDocuments(
    List<ReceiptDocumentFile> documents,
  ) async {
    // Instant client-side SHA-256 duplicate check before uploading images.
    final knownHashes = <String>{
      for (final fp in _fingerprints)
        if (fp.imageSha256 != null && fp.imageSha256!.isNotEmpty)
          fp.imageSha256!,
    };
    final localWarnings = <TravelDuplicateWarningModel>[];
    final dupIndices = <int>{};
    for (var i = 0; i < documents.length; i++) {
      final hash = computeSha256Hex(documents[i].bytes);
      if (knownHashes.contains(hash)) {
        dupIndices.add(i);
        localWarnings.add(
          TravelDuplicateWarningModel(
            code: 'exact_image_duplicate',
            message:
                'Ticket image #${i + 1} (${documents[i].filename}) is already added.',
            ticketIndex: i,
            matchedRef: hash.substring(0, 10),
          ),
        );
      } else {
        knownHashes.add(hash);
      }
    }

    var uploadDocs = documents;
    if (localWarnings.isNotEmpty) {
      final shouldSkip = await _confirmDuplicateWarnings(localWarnings);
      if (shouldSkip == null || !mounted) {
        return;
      }
      if (shouldSkip) {
        uploadDocs = [
          for (var i = 0; i < documents.length; i++)
            if (!dupIndices.contains(i)) documents[i],
        ];
        if (uploadDocs.isEmpty) {
          return;
        }
      }
    }

    setState(() {
      _isBusy = true;
      _busyMessage = 'Reading ticket details...';
    });
    try {
      final existingFps = <Map<String, dynamic>>[
        for (final fp in _fingerprints) fp.toJson(),
        for (final t in _tickets)
          if (t.ticketRef != null && t.ticketRef!.isNotEmpty)
            {
              'ticket_ref': t.ticketRef,
              if (t.passengerName != null) 'passenger_name': t.passengerName,
            },
      ];
      final result = await ref
          .read(sessionRepositoryProvider)
          .parseTravelTickets(
            documents: uploadDocs,
            existingFingerprints: existingFps,
          );
      if (!mounted) {
        return;
      }
      setState(() {
        _isBusy = false;
        _busyMessage = null;
      });

      final skippedIndices = <int>{};
      if (result.duplicateWarnings.isNotEmpty) {
        final shouldSkip = await _confirmDuplicateWarnings(
          result.duplicateWarnings,
        );
        if (shouldSkip == null) {
          return;
        }
        if (shouldSkip) {
          for (final w in result.duplicateWarnings) {
            skippedIndices.add(w.ticketIndex);
          }
        }
      }

      if (!mounted) {
        return;
      }
      _applyParsedResult(
        result,
        replaceExisting: _tickets.isEmpty,
        skippedTicketIndices: skippedIndices,
      );
      if (result.flags.contains('has_waitlisted_or_cancelled')) {
        SpliqoToast.info(
          context,
          'Waitlisted or cancelled row detected — swipe to remove or mark ₹0.',
        );
      }
    } on Object catch (e) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isBusy = false;
        _busyMessage = null;
      });
      SpliqoToast.error(
        context,
        'Could not parse ticket: $e. You can enter fares manually.',
      );
    }
  }

  Future<bool?> _confirmDuplicateWarnings(
    List<TravelDuplicateWarningModel> warnings,
  ) {
    final colors = AppSemanticColors.of(context);
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.roundedXl,
          side: BorderSide(color: colors.warningBorder),
        ),
        title: const Text(AppStrings.travelDuplicateTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final w in warnings.take(3))
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.xs + 2),
                child: Text('• ${w.message}'),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text(AppStrings.travelDuplicateKeep),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: colors.warningFg,
              foregroundColor: AppColors.white,
            ),
            child: const Text(AppStrings.travelDuplicateSkip),
          ),
        ],
      ),
    );
  }

  void _applyParsedResult(
    ParseTravelTicketsResult result, {
    required bool replaceExisting,
    Set<int> skippedTicketIndices = const <int>{},
  }) {
    final newTickets = <DraftTravelTicket>[];
    var addFlat = 0;
    var addPg = 0;
    var addGst = 0;
    var addDiscount = 0;
    var addRound = 0;
    String? detectedTitle;

    for (var i = 0; i < result.tickets.length; i++) {
      if (skippedTicketIndices.contains(i)) {
        continue;
      }
      final t = result.tickets[i];
      detectedTitle ??=
          t.routeSummary != null && t.routeSummary!.trim().isNotEmpty
          ? '${t.operatorName} (${t.routeSummary!.trim()})'
          : t.operatorName;
      addFlat += t.flatFeesPaise;
      addPg += t.pgChargesPaise;
      addGst += t.gstPaise;
      addDiscount += t.discountPaise;
      addRound += t.roundOffPaise;
      _billMetadata.addAll(t.billMetadata);

      for (final p in t.passengers) {
        final hasName = p.name != null && p.name!.trim().isNotEmpty;
        newTickets.add(
          DraftTravelTicket(
            localId: _uuid.v4(),
            passengerName: hasName ? p.name!.trim() : null,
            farePaise: p.farePaise,
            isNamed: t.ticketType == TravelTicketType.named || hasName,
            seatOrClass: p.seatOrClass,
            bookingStatus: p.bookingStatus,
            ticketRef: p.ticketRef ?? t.pnrOrRef,
          ),
        );
      }
    }

    if (newTickets.isEmpty) {
      return;
    }

    setState(() {
      _fingerprints.addAll(result.imageFingerprints);
      if (replaceExisting) {
        _tickets = newTickets;
        if (detectedTitle != null) {
          _titleController.text = detectedTitle.length > 80
              ? detectedTitle.substring(0, 80)
              : detectedTitle;
        }
        _flatFeesController.text = _paiseToEditableString(addFlat);
        _pgChargesController.text = _paiseToEditableString(addPg);
        _gstController.text = _paiseToEditableString(addGst);
        _discountController.text = _paiseToEditableString(addDiscount);
        _roundOffPaise = addRound;
      } else {
        _tickets = [..._tickets, ...newTickets];
        _flatFeesController.text = _paiseToEditableString(
          _parsePaiseOrZero(_flatFeesController) + addFlat,
        );
        _pgChargesController.text = _paiseToEditableString(
          _parsePaiseOrZero(_pgChargesController) + addPg,
        );
        _gstController.text = _paiseToEditableString(
          _parsePaiseOrZero(_gstController) + addGst,
        );
        _discountController.text = _paiseToEditableString(
          _parsePaiseOrZero(_discountController) + addDiscount,
        );
        _roundOffPaise += addRound;
      }

      // Auto-switch to By Ticket when OCR detects passenger names or mixed fares.
      final hasNames = _tickets.any((t) => t.isNamed);
      final distinctFares = _tickets.map((t) => t.farePaise).toSet().length;
      if (hasNames || distinctFares > 1) {
        _splitMode = TravelSplitMode.byTicket;
      }
      _runAutoMatch();
    });
  }

  void _runAutoMatch() {
    if (_participants.isEmpty) {
      return;
    }
    final namedIndices = <int>[];
    final names = <String>[];
    for (var i = 0; i < _tickets.length; i++) {
      final t = _tickets[i];
      if (t.isNamed &&
          t.assignedParticipantId == null &&
          t.passengerName != null &&
          t.passengerName!.trim().isNotEmpty) {
        namedIndices.add(i);
        names.add(t.passengerName!.trim());
      }
    }
    if (names.isEmpty) {
      return;
    }
    final matches = FuzzyNameMatcher.matchPassengers(
      passengerNames: names,
      candidates: [
        for (final p in _participants) (id: p.id, displayName: p.displayName),
      ],
    );
    if (matches.isEmpty) {
      return;
    }
    final updated = List<DraftTravelTicket>.of(_tickets);
    for (final entry in matches.entries) {
      final tIdx = namedIndices[entry.key];
      updated[tIdx] = updated[tIdx].copyWith(
        assignedParticipantId: entry.value.participantId,
        autoMatched: true,
      );
    }
    _tickets = updated;
  }

  String _hostDisplayName() {
    final user = ref.read(authNotifierProvider).user;
    final name = user?.displayName.trim();
    return (name != null && name.isNotEmpty) ? name : 'Host';
  }

  /// Ensures a server draft session exists and matches the current tickets/fees.
  Future<SessionModel?> _ensureAndSyncDraft() async {
    final calc = _calculation;
    if (calc.billItems.isEmpty || calc.totalPaise < 1) {
      SpliqoToast.error(context, 'Add at least one ticket with a fare > ₹0.');
      return null;
    }
    if (!calc.isReconciled) {
      SpliqoToast.error(
        context,
        'Ticket total must be between ₹0.01 and ₹1,00,000.00.',
      );
      return null;
    }

    final title = _titleController.text.trim().isEmpty
        ? AppStrings.travelDefaultTitle
        : _titleController.text.trim();
    final repo = ref.read(sessionRepositoryProvider);

    SessionModel session;
    if (_sessionId == null) {
      session = await repo.createDraftSession({
        'title': title,
        'category': SessionCategory.travelTransit.toApiString(),
        'subtotal_paise': calc.subtotalPaise,
        'tax_paise': calc.taxPaise,
        'service_charge_paise': calc.serviceChargePaise,
        'discount_paise': calc.discountPaise,
        'round_off_paise': calc.roundOffPaise,
        'total_paise': calc.totalPaise,
        'host_display_name': _hostDisplayName(),
        'bill_metadata': _billMetadata,
        'items': calc.billItems,
      });
      _sessionId = session.id;
    } else {
      session = await repo.updateDraftSession(_sessionId!, {
        'title': title,
        'subtotal_paise': calc.subtotalPaise,
        'tax_paise': calc.taxPaise,
        'service_charge_paise': calc.serviceChargePaise,
        'discount_paise': calc.discountPaise,
        'round_off_paise': calc.roundOffPaise,
        'total_paise': calc.totalPaise,
        'bill_metadata': _billMetadata,
        'items': calc.billItems,
      });
    }

    // Bind returned server item IDs back to local DraftTravelTicket entries.
    final serverTicketItems =
        session.items.where((i) => !i.isSharedFee).toList()
          ..sort((a, b) => a.position.compareTo(b.position));
    final localById = {for (final t in _tickets) t.localId: t};
    for (
      var i = 0;
      i < calc.ticketLocalIdsInOrder.length && i < serverTicketItems.length;
      i++
    ) {
      final lid = calc.ticketLocalIdsInOrder[i];
      final current = localById[lid];
      if (current != null) {
        localById[lid] = current.copyWith(
          serverItemId: serverTicketItems[i].id,
        );
      }
    }
    _tickets = [for (final t in _tickets) localById[t.localId] ?? t];
    if (_participants.isEmpty) {
      _participants = await repo.fetchParticipants(session.id);
    }
    return session;
  }

  Future<void> _syncAssignmentsToServer(SessionModel session) async {
    final assignments = <Map<String, dynamic>>[];
    if (_splitMode == TravelSplitMode.equal) {
      final allPids = [for (final p in _participants) p.id];
      for (final item in session.items) {
        if (!item.isSharedFee) {
          assignments.add({'item_id': item.id, 'participant_ids': allPids});
        }
      }
    } else {
      for (final t in _tickets) {
        final sid = t.serverItemId;
        if (sid == null) {
          continue;
        }
        assignments.add({
          'item_id': sid,
          'participant_ids': t.assignedParticipantId == null
              ? const <String>[]
              : <String>[t.assignedParticipantId!],
        });
      }
    }
    await ref
        .read(sessionRepositoryProvider)
        .updateTicketAssignments(
          sessionId: session.id,
          assignments: assignments,
          syncSharedFees: true,
        );
  }

  Future<void> _handleAddPeople() async {
    final existingNames = {
      for (final p in _participants) p.displayName.toLowerCase(),
    };
    final remaining = 30 - _participants.length;
    if (remaining <= 0) {
      SpliqoToast.info(context, 'Maximum of 30 participants reached.');
      return;
    }
    final names = await ContactPickerSheet.show(
      context,
      existingNamesLower: existingNames,
      maxAddCount: remaining,
      contactService: widget.contactService,
    );
    if (names == null || names.isEmpty || !mounted) {
      return;
    }

    setState(() {
      _isBusy = true;
      _busyMessage = 'Adding people...';
    });
    try {
      final session = await _ensureAndSyncDraft();
      if (session == null) {
        setState(() {
          _isBusy = false;
          _busyMessage = null;
        });
        return;
      }
      final created = await ref
          .read(sessionRepositoryProvider)
          .createPlaceholderParticipants(
            sessionId: session.id,
            displayNames: names,
          );
      if (!mounted) {
        return;
      }
      setState(() {
        _participants = [..._participants, ...created];
        _runAutoMatch();
        _isBusy = false;
        _busyMessage = null;
      });
    } on Object catch (e) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isBusy = false;
        _busyMessage = null;
      });
      SpliqoToast.error(context, 'Could not add people: $e');
    }
  }

  Future<void> _handleRemoveParticipant(ParticipantModel participant) async {
    if (_sessionId == null || participant.role == ParticipantRole.host) {
      return;
    }
    try {
      await ref
          .read(sessionRepositoryProvider)
          .removeParticipant(
            sessionId: _sessionId!,
            participantId: participant.id,
          );
      if (!mounted) {
        return;
      }
      setState(() {
        _participants = _participants
            .where((p) => p.id != participant.id)
            .toList();
        _tickets = [
          for (final t in _tickets)
            t.assignedParticipantId == participant.id
                ? t.copyWith(assignedParticipantId: null, autoMatched: false)
                : t,
        ];
      });
    } on Object catch (e) {
      if (mounted) {
        SpliqoToast.error(context, 'Could not remove participant: $e');
      }
    }
  }

  Future<void> _handleShareSlotInvite(DraftTravelTicket ticket) async {
    setState(() {
      _isBusy = true;
      _busyMessage = 'Creating ticket link...';
    });
    try {
      final session = await _ensureAndSyncDraft();
      if (session == null) {
        setState(() {
          _isBusy = false;
          _busyMessage = null;
        });
        return;
      }
      await _syncAssignmentsToServer(session);
      if (session.status == SessionStatus.draft) {
        await ref.read(sessionRepositoryProvider).activateSession(session.id);
      }
      final updatedTicket = _tickets.firstWhere(
        (t) => t.localId == ticket.localId,
        orElse: () => ticket,
      );
      final invite = await ref
          .read(sessionRepositoryProvider)
          .createInvite(
            session.id,
            targetItemId: updatedTicket.serverItemId,
            targetParticipantId: updatedTicket.assignedParticipantId,
            maxUses: 1,
          );
      final link = SpliqoInviteLink.buildDeepLink(invite.inviteToken);
      if (!mounted) {
        return;
      }
      setState(() {
        _isBusy = false;
        _busyMessage = null;
      });
      final amountText = CurrencyFormatter.formatPaise(updatedTicket.farePaise);
      final msg =
          '${_hostDisplayName()} saved your ticket (${updatedTicket.displayLabel} · $amountText) on Spliqo!\n\nClaim it here: $link';
      await SharePlus.instance.share(ShareParams(text: msg));
    } on Object catch (e) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isBusy = false;
        _busyMessage = null;
      });
      SpliqoToast.error(context, 'Could not share ticket link: $e');
    }
  }

  Future<void> _handleOpenRoom() async {
    setState(() {
      _isBusy = true;
      _busyMessage = 'Opening room...';
    });
    try {
      final session = await _ensureAndSyncDraft();
      if (session == null) {
        setState(() {
          _isBusy = false;
          _busyMessage = null;
        });
        return;
      }
      await _syncAssignmentsToServer(session);
      if (session.status == SessionStatus.draft) {
        await ref.read(sessionRepositoryProvider).activateSession(session.id);
      }
      if (!mounted) {
        return;
      }
      ref
        ..invalidate(hostDraftSessionsProvider)
        ..invalidate(activeSessionsProvider);
      setState(() {
        _isBusy = false;
        _busyMessage = null;
      });
      final args = const ActiveRoomRouteArgs(showInviteOnStart: true);
      if (GoRouter.maybeOf(context) != null) {
        await context.push(AppRoutes.room(session.id), extra: args);
      } else {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => ActiveRoomScreen(
              sessionId: session.id,
              showInviteOnStart: true,
            ),
          ),
        );
      }
    } on Object catch (e) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isBusy = false;
        _busyMessage = null;
      });
      SpliqoToast.error(context, 'Could not open room: $e');
    }
  }

  Future<void> _handleReviewAndFinalize() async {
    if (_participants.length < 2) {
      SpliqoToast.info(
        context,
        'Add at least one friend before reviewing & finalizing.',
      );
      return;
    }
    setState(() {
      _isBusy = true;
      _busyMessage = 'Preparing review...';
    });
    try {
      final session = await _ensureAndSyncDraft();
      if (session == null) {
        setState(() {
          _isBusy = false;
          _busyMessage = null;
        });
        return;
      }
      await _syncAssignmentsToServer(session);
      final repo = ref.read(sessionRepositoryProvider);
      var currentStatus = session.status;
      if (currentStatus == SessionStatus.draft) {
        final activated = await repo.activateSession(session.id);
        currentStatus = activated.status;
      }
      if (currentStatus == SessionStatus.active) {
        await repo.lockRoom(session.id);
      }
      if (!mounted) {
        return;
      }
      ref
        ..invalidate(hostDraftSessionsProvider)
        ..invalidate(activeSessionsProvider);
      setState(() {
        _isBusy = false;
        _busyMessage = null;
      });
      if (GoRouter.maybeOf(context) != null) {
        await context.push(AppRoutes.review(session.id));
      } else {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => HostReviewScreen(sessionId: session.id),
          ),
        );
      }
    } on Object catch (e) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isBusy = false;
        _busyMessage = null;
      });
      SpliqoToast.error(context, 'Could not proceed to review: $e');
    }
  }

  Future<void> _openAddTicketMenu() async {
    final mode = await TravelTicketEntryDialog.show(context);
    if (mode == null || !mounted) {
      return;
    }
    await _triggerEntryCapture(mode);
  }

  void _openAddManualTicketSheet() {
    final nameCtrl = TextEditingController();
    final fareCtrl = TextEditingController();
    final countCtrl = TextEditingController(text: '1');
    final colors = AppSemanticColors.of(context);

    unawaited(
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: colors.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadius.xl),
          ),
        ),
        builder: (ctx) {
          final bottomInset = MediaQuery.viewInsetsOf(ctx).bottom;
          return Padding(
            padding: EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.lg,
              AppSpacing.lg,
              AppSpacing.lg + bottomInset,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Add Ticket Fare',
                  style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: colors.textPrimary,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                TextField(
                  controller: nameCtrl,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(
                    labelText: 'Passenger name (optional)',
                    hintText: 'Leave blank for unnamed bus/metro ticket',
                    border: OutlineInputBorder(
                      borderRadius: AppRadius.roundedMd,
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.sm + 4),
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: fareCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText: 'Fare per ticket',
                          prefixText: '₹',
                          border: OutlineInputBorder(
                            borderRadius: AppRadius.roundedMd,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm + 2),
                    Expanded(
                      child: TextField(
                        controller: countCtrl,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        decoration: InputDecoration(
                          labelText: 'Qty',
                          border: OutlineInputBorder(
                            borderRadius: AppRadius.roundedMd,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.lg),
                ElevatedButton(
                  onPressed: () {
                    final farePaise = PaiseParser.parseRupeesToPaise(
                      fareCtrl.text,
                    );
                    final qty = (int.tryParse(countCtrl.text) ?? 1).clamp(
                      1,
                      30,
                    );
                    if (farePaise == null || farePaise <= 0) {
                      SpliqoToast.error(ctx, 'Enter a valid ticket fare.');
                      return;
                    }
                    final cleanName = nameCtrl.text.trim();
                    final isNamed = cleanName.isNotEmpty;
                    setState(() {
                      _tickets = [
                        ..._tickets,
                        for (var i = 0; i < qty; i++)
                          DraftTravelTicket(
                            localId: _uuid.v4(),
                            passengerName: isNamed
                                ? (qty > 1 ? '$cleanName ${i + 1}' : cleanName)
                                : null,
                            farePaise: farePaise,
                            isNamed: isNamed,
                          ),
                      ];
                      _runAutoMatch();
                    });
                    Navigator.of(ctx).pop();
                  },
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                    backgroundColor: colors.infoFg,
                    foregroundColor: AppColors.white,
                  ),
                  child: const Text(
                    'Add Ticket',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _assignNamedTicket(String localId, String? participantId) {
    setState(() {
      _tickets = [
        for (final t in _tickets)
          t.localId == localId
              ? t.copyWith(
                  assignedParticipantId: participantId,
                  autoMatched: false,
                )
              : t,
      ];
    });
  }

  void _toggleBucketParticipant(int farePaise, String participantId) {
    setState(() {
      final bucketIndices = <int>[
        for (var i = 0; i < _tickets.length; i++)
          if (!_tickets[i].isNamed && _tickets[i].farePaise == farePaise) i,
      ];
      final ownedIdx = bucketIndices
          .where((i) => _tickets[i].assignedParticipantId == participantId)
          .toList();
      final updated = List<DraftTravelTicket>.of(_tickets);
      if (ownedIdx.isNotEmpty) {
        // Toggle off all slots assigned to this participant in the bucket.
        for (final idx in ownedIdx) {
          updated[idx] = updated[idx].copyWith(
            assignedParticipantId: null,
            autoMatched: false,
          );
        }
      } else {
        final openIdx = bucketIndices.cast<int?>().firstWhere(
          (i) => i != null && updated[i].assignedParticipantId == null,
          orElse: () => null,
        );
        if (openIdx != null) {
          updated[openIdx] = updated[openIdx].copyWith(
            assignedParticipantId: participantId,
            autoMatched: false,
          );
        }
      }
      _tickets = updated;
    });
  }

  void _incrementBucketParticipant(int farePaise, String participantId) {
    setState(() {
      final openIdx = _tickets.indexWhere(
        (t) =>
            !t.isNamed &&
            t.farePaise == farePaise &&
            t.assignedParticipantId == null,
      );
      if (openIdx < 0) {
        SpliqoToast.info(
          context,
          'All tickets in this bucket are already assigned.',
        );
        return;
      }
      final updated = List<DraftTravelTicket>.of(_tickets);
      updated[openIdx] = updated[openIdx].copyWith(
        assignedParticipantId: participantId,
        autoMatched: false,
      );
      _tickets = updated;
    });
  }

  void _addTicketToBucket(int farePaise) {
    setState(() {
      _tickets = [
        ..._tickets,
        DraftTravelTicket(
          localId: _uuid.v4(),
          farePaise: farePaise,
          isNamed: false,
        ),
      ];
    });
  }

  void _removeTicketFromBucket(int farePaise) {
    setState(() {
      final idx = _tickets.lastIndexWhere(
        (t) => !t.isNamed && t.farePaise == farePaise,
      );
      if (idx >= 0) {
        final updated = List<DraftTravelTicket>.of(_tickets)..removeAt(idx);
        _tickets = updated;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final calc = _calculation;
    final namedTickets = _tickets.where((t) => t.isNamed).toList();
    final unnamedBuckets = TravelFeeCalculator.groupIntoFareBuckets(
      _tickets.where((t) => !t.isNamed).toList(),
    );

    final assignedByBucket = <int, Set<String>>{
      for (final b in unnamedBuckets)
        b.farePaise: {
          for (final t in b.tickets)
            if (t.assignedParticipantId != null) t.assignedParticipantId!,
        },
    };

    return Scaffold(
      backgroundColor: colors.canvas,
      appBar: SpliqoTabHeader(
        title: 'Bus / Metro / Train',
        subtitle: 'Scan & assign tickets',
        trailing: TextButton.icon(
          onPressed: _openAddTicketMenu,
          style: TextButton.styleFrom(
            minimumSize: const Size(48, 48),
            foregroundColor: colors.infoFg,
          ),
          icon: const Icon(Icons.add_a_photo_rounded, size: 18),
          label: const Text(AppStrings.travelAddTicketCTA),
        ),
      ),
      body: Stack(
        children: [
          ListView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.sm,
              AppSpacing.md,
              160,
            ),
            children: [
              // Trip title field
              TextField(
                controller: _titleController,
                maxLength: 80,
                decoration: InputDecoration(
                  labelText: 'Trip Name',
                  counterText: '',
                  prefixIcon: const Icon(Icons.route_rounded),
                  filled: true,
                  fillColor: colors.surface,
                  border: OutlineInputBorder(
                    borderRadius: AppRadius.roundedMd,
                    borderSide: BorderSide(color: colors.border),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),

              // Single top segmented toggle: By Ticket | Equal
              SegmentedButton<TravelSplitMode>(
                segments: const [
                  ButtonSegment<TravelSplitMode>(
                    value: TravelSplitMode.byTicket,
                    icon: Icon(Icons.confirmation_number_rounded),
                    label: Text(AppStrings.travelModeByTicket),
                  ),
                  ButtonSegment<TravelSplitMode>(
                    value: TravelSplitMode.equal,
                    icon: Icon(Icons.pie_chart_outline_rounded),
                    label: Text(AppStrings.travelModeEqual),
                  ),
                ],
                selected: {_splitMode},
                showSelectedIcon: false,
                onSelectionChanged: (sel) {
                  unawaited(HapticFeedbackService.selection());
                  setState(() => _splitMode = sel.first);
                },
              ),
              const SizedBox(height: AppSpacing.md),

              // People roster card
              _buildPeopleRosterCard(theme, colors),
              const SizedBox(height: AppSpacing.md),

              if (_tickets.isEmpty)
                _buildEmptyTicketsCard(theme, colors)
              else if (_splitMode == TravelSplitMode.equal)
                _buildEqualSummaryCard(theme, colors, calc)
              else ...[
                if (namedTickets.isNotEmpty) ...[
                  _sectionLabel(
                    theme,
                    colors,
                    'Named Passengers (${namedTickets.length})',
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  for (final t in namedTickets) ...[
                    TravelNamedTicketCard(
                      ticket: t,
                      participants: _participants,
                      onAssign: (pid) => _assignNamedTicket(t.localId, pid),
                      onDelete: () => setState(
                        () => _tickets = _tickets
                            .where((x) => x.localId != t.localId)
                            .toList(),
                      ),
                      onZeroFare: () => setState(
                        () => _tickets = [
                          for (final x in _tickets)
                            x.localId == t.localId
                                ? x.copyWith(farePaise: 0)
                                : x,
                        ],
                      ),
                      onShareSlotInvite: () =>
                          unawaited(_handleShareSlotInvite(t)),
                    ),
                    const SizedBox(height: AppSpacing.sm + 2),
                  ],
                ],
                if (unnamedBuckets.isNotEmpty) ...[
                  Row(
                    children: [
                      Expanded(
                        child: _sectionLabel(
                          theme,
                          colors,
                          'Fare Buckets (${unnamedBuckets.length})',
                        ),
                      ),
                      if (unnamedBuckets.length > 1)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              AppStrings.travelMultiTicketToggle,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.textSecondary,
                              ),
                            ),
                            Switch.adaptive(
                              value: _allowMultiPerPerson,
                              activeTrackColor: colors.infoFg,
                              onChanged: (v) =>
                                  setState(() => _allowMultiPerPerson = v),
                            ),
                          ],
                        ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  for (final b in unnamedBuckets) ...[
                    TravelFareBucketCard(
                      bucket: b,
                      participants: _participants,
                      assignedInOtherBuckets: {
                        for (final entry in assignedByBucket.entries)
                          if (entry.key != b.farePaise) ...entry.value,
                      },
                      allowMultiPerPerson: _allowMultiPerPerson,
                      onTapParticipant: (pid) =>
                          _toggleBucketParticipant(b.farePaise, pid),
                      onLongPressParticipant: (pid) =>
                          _incrementBucketParticipant(b.farePaise, pid),
                      onAddCount: () => _addTicketToBucket(b.farePaise),
                      onRemoveCount: () => _removeTicketFromBucket(b.farePaise),
                      onShareOpenSlot: () {
                        final open = b.firstOpenSlot;
                        if (open != null) {
                          unawaited(_handleShareSlotInvite(open));
                        }
                      },
                    ),
                    const SizedBox(height: AppSpacing.sm + 2),
                  ],
                ],
              ],

              const SizedBox(height: AppSpacing.md),
              TravelFeeControlsCard(
                feeMode: _feeMode,
                onFeeModeChanged: (m) => setState(() => _feeMode = m),
                flatFeesController: _flatFeesController,
                pgChargesController: _pgChargesController,
                gstController: _gstController,
                discountController: _discountController,
                onAmountChanged: () => setState(() {}),
              ),
            ],
          ),

          // Sticky bottom dock
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: _buildBottomDock(theme, colors, calc),
          ),

          if (_isBusy)
            Positioned.fill(
              child: ColoredBox(
                color: AppColors.scrimDark,
                child: Center(
                  child: Card(
                    color: colors.surface,
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.lg),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SpliqoProgressIndicator(size: 36),
                          if (_busyMessage != null) ...[
                            const SizedBox(height: AppSpacing.md),
                            Text(_busyMessage!),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _sectionLabel(ThemeData theme, AppSemanticColors colors, String text) {
    return Text(
      text,
      style: theme.textTheme.titleSmall?.copyWith(
        fontWeight: FontWeight.w800,
        color: colors.textPrimary,
      ),
    );
  }

  Widget _buildPeopleRosterCard(ThemeData theme, AppSemanticColors colors) {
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
              Icon(Icons.group_rounded, color: colors.infoFg, size: 18),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  'Travellers (${_participants.isEmpty ? 1 : _participants.length})',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: colors.textPrimary,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: _handleAddPeople,
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 40),
                  foregroundColor: colors.infoFg,
                ),
                icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
                label: const Text(AppStrings.travelAddContactsCTA),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs + 2),
          if (_participants.isEmpty)
            Text(
              'Add friends from contacts or by name so you can assign tickets right away.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.textSecondary,
              ),
            )
          else
            Wrap(
              spacing: AppSpacing.xs + 2,
              runSpacing: AppSpacing.xs + 2,
              children: [
                for (final p in _participants)
                  InputChip(
                    avatar: ParticipantAvatar(
                      seed: p.avatarSeed,
                      displayName: p.displayName,
                      isHost: p.role == ParticipantRole.host,
                      radius: 12,
                    ),
                    label: Text(
                      p.isPlaceholder
                          ? '${p.displayName} · ${AppStrings.travelContactBadge}'
                          : p.displayName,
                    ),
                    onDeleted: p.role == ParticipantRole.host
                        ? null
                        : () => unawaited(_handleRemoveParticipant(p)),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildEmptyTicketsCard(ThemeData theme, AppSemanticColors colors) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.xl),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: colors.border),
      ),
      child: Column(
        children: [
          Icon(
            Icons.confirmation_number_outlined,
            size: 40,
            color: colors.infoFg,
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            'No tickets added yet',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w800,
              color: colors.textPrimary,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Scan one or multiple Bus, Metro, or Train tickets — or enter fares manually.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.textSecondary,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          ElevatedButton.icon(
            onPressed: _openAddTicketMenu,
            style: ElevatedButton.styleFrom(
              minimumSize: const Size(180, 48),
              backgroundColor: colors.infoFg,
              foregroundColor: AppColors.white,
            ),
            icon: const Icon(Icons.document_scanner_rounded, size: 18),
            label: const Text(AppStrings.travelAddTicketCTA),
          ),
        ],
      ),
    );
  }

  Widget _buildEqualSummaryCard(
    ThemeData theme,
    AppSemanticColors colors,
    TravelDraftCalculation calc,
  ) {
    final count = _participants.isEmpty ? 1 : _participants.length;
    final perPersonEst = calc.totalPaise > 0 ? calc.totalPaise ~/ count : 0;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: colors.infoBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Equal Split Across $count ${_participants.length <= 1 ? 'Person' : 'People'}',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w800,
              color: colors.textPrimary,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Estimated ${CurrencyFormatter.formatPaise(perPersonEst)} each — exact paise finalised on server.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomDock(
    ThemeData theme,
    AppSemanticColors colors,
    TravelDraftCalculation calc,
  ) {
    final readyToFinalize =
        calc.isReconciled &&
        _activeTicketCount > 0 &&
        (_splitMode == TravelSplitMode.equal || _allTicketsAssigned);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.border)),
        boxShadow: AppShadows.floatingSurface,
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.sm + 2,
            AppSpacing.md,
            AppSpacing.sm + 4,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _splitMode == TravelSplitMode.equal
                              ? '$_activeTicketCount tickets · Equal'
                              : '$_assignedTicketCount / $_activeTicketCount assigned',
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: readyToFinalize
                                ? colors.primaryFg
                                : colors.warningFg,
                          ),
                        ),
                        AnimatedPaiseCounter(
                          amountPaise: calc.totalPaise > 0
                              ? calc.totalPaise
                              : 0,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w900,
                            color: colors.textPrimary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_hasNamedTickets)
                    Icon(
                      Icons.badge_outlined,
                      size: 18,
                      color: colors.textMuted,
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _activeTicketCount > 0
                          ? _handleOpenRoom
                          : null,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                      ),
                      child: const Text(AppStrings.travelOpenRoomCTA),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm + 2),
                  Expanded(
                    flex: 2,
                    child: ElevatedButton(
                      onPressed: readyToFinalize
                          ? _handleReviewAndFinalize
                          : null,
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                        backgroundColor: readyToFinalize
                            ? colors.primaryFg
                            : colors.infoFg,
                        foregroundColor: AppColors.white,
                      ),
                      child: const Text(
                        AppStrings.travelReviewFinalizeCTA,
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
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
