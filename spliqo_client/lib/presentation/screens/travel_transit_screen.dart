import 'dart:async';

import 'package:flutter/material.dart';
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
  static const String _localHostTempId = '__local_host__';

  final TextEditingController _titleController = TextEditingController(
    text: AppStrings.travelDefaultTitle,
  );
  final TextEditingController _flatFeesController = TextEditingController();
  final TextEditingController _pgChargesController = TextEditingController();
  final TextEditingController _gstController = TextEditingController();
  final TextEditingController _discountController = TextEditingController();

  late TravelTransitType _transitType;
  TravelFeeMode _feeMode = TravelFeeMode.smart;
  bool _allowMultiPerPerson = true;
  bool _isBusy = false;
  String? _busyMessage;

  String? _sessionId;
  List<ParticipantModel> _participants = const <ParticipantModel>[];
  List<DraftTravelTicket> _tickets = <DraftTravelTicket>[];
  final List<TicketFingerprintModel> _fingerprints = <TicketFingerprintModel>[];
  final Map<String, String> _billMetadata = <String, String>{};
  int _roundOffPaise = 0;

  bool get _isTrain => _transitType == TravelTransitType.train;
  bool get _hasNamedTickets => _tickets.any((t) => t.isNamed);

  @override
  void initState() {
    super.initState();
    _transitType = widget.args.transitType;
    final initialSession = widget.args.initialSession;
    final initialParsed = widget.args.initialParsedResult;
    // Always show Host in Travellers from frame 1 (even before server fetch finishes).
    _seedLocalHostIfEmpty();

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

  void _seedLocalHostIfEmpty() {
    if (_participants.isNotEmpty) {
      return;
    }
    final user = ref.read(authNotifierProvider).user;
    _participants = [
      ParticipantModel(
        id: _localHostTempId,
        sessionId: '',
        userId: user?.id,
        role: ParticipantRole.host,
        displayName: _hostDisplayName(),
      ),
    ];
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
    final savedType = _billMetadata['transit_type'];
    if (savedType == 'train') {
      _transitType = TravelTransitType.train;
    } else if (savedType == 'bus_metro') {
      _transitType = TravelTransitType.busMetro;
    }

    var flatFee = 0;
    final loadedTickets = <DraftTravelTicket>[];
    final placeholderWithRouteRe = RegExp(
      r'^(person|passenger|pax|adult|child|traveller|traveler|ticket|unnamed|unknown)(\s*#?\s*\d*)?\s*\(([^→]+?)\s*→\s*([^)]+?)\)$',
      caseSensitive: false,
    );
    for (final item in session.items) {
      if (item.isSharedFee) {
        flatFee += item.pricePaise;
        continue;
      }
      final routeMatch = placeholderWithRouteRe.firstMatch(item.name.trim());
      if (routeMatch != null) {
        loadedTickets.add(
          DraftTravelTicket(
            localId: _uuid.v4(),
            serverItemId: item.id,
            farePaise: item.pricePaise,
            boarding: routeMatch.group(3)?.trim(),
            destination: routeMatch.group(4)?.trim(),
            isNamed: false,
          ),
        );
        continue;
      }
      final isRealName = _isTrain && !isGenericTicketPlaceholderName(item.name);
      loadedTickets.add(
        DraftTravelTicket(
          localId: _uuid.v4(),
          serverItemId: item.id,
          passengerName: isRealName ? item.name : null,
          farePaise: item.pricePaise,
          isNamed: isRealName,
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
        final hasRealName = !isGenericTicketPlaceholderName(p.name);
        final isNamedRow = _isTrain && hasRealName;
        final rawBoarding = (p.boarding ?? t.boarding)?.trim();
        final rawDestination = (p.destination ?? t.destination)?.trim();
        newTickets.add(
          DraftTravelTicket(
            localId: _uuid.v4(),
            passengerName: isNamedRow ? p.name!.trim() : null,
            farePaise: p.farePaise,
            isNamed: isNamedRow,
            boarding: (rawBoarding != null && rawBoarding.isNotEmpty)
                ? rawBoarding
                : null,
            destination: (rawDestination != null && rawDestination.isNotEmpty)
                ? rawDestination
                : null,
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

    _billMetadata['transit_type'] = _isTrain ? 'train' : 'bus_metro';
    final title = _titleController.text.trim().isEmpty
        ? (_isTrain ? 'Train Trip' : 'Bus / Metro Trip')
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

    // Hydrate real server participants and remap any local temp host assignment.
    final needsParticipantSync =
        _participants.isEmpty ||
        _participants.any((p) => p.id == _localHostTempId);
    if (needsParticipantSync) {
      final serverParticipants = await repo.fetchParticipants(session.id);
      final realHost = serverParticipants.cast<ParticipantModel?>().firstWhere(
        (p) => p?.role == ParticipantRole.host,
        orElse: () => null,
      );
      if (realHost != null) {
        _tickets = [
          for (final t in _tickets)
            t.assignedParticipantId == _localHostTempId
                ? t.copyWith(assignedParticipantId: realHost.id)
                : t,
        ];
      }
      _participants = serverParticipants;
    }
    return session;
  }

  Future<void> _syncAssignmentsToServer(SessionModel session) async {
    final assignments = <Map<String, dynamic>>[];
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
    final people = await ContactPickerSheet.show(
      context,
      existingNamesLower: existingNames,
      maxAddCount: remaining,
      contactService: widget.contactService,
    );
    if (people == null || people.isEmpty || !mounted) {
      return;
    }

    setState(() {
      _isBusy = true;
      _busyMessage = 'Checking Spliqo accounts...';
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
            participants: [
              for (final p in people)
                (displayName: p.displayName, phoneNumber: p.phoneNumber),
            ],
          );
      if (!mounted) {
        return;
      }
      final existingIds = {for (final p in _participants) p.id};
      final newlyAdded = [
        for (final p in created)
          if (!existingIds.contains(p.id)) p,
      ];
      final invitedCount = newlyAdded.where((p) => p.isPlaceholder).length;
      final matchedCount = newlyAdded.where((p) => !p.isPlaceholder).length;
      setState(() {
        _participants = [..._participants, ...newlyAdded];
        _runAutoMatch();
        _isBusy = false;
        _busyMessage = null;
      });
      if (invitedCount > 0) {
        final firstNotOn = newlyAdded
            .firstWhere((p) => p.isPlaceholder)
            .displayName;
        final label = invitedCount == 1
            ? '$firstNotOn is not on Spliqo yet'
            : '$invitedCount contacts are not on Spliqo yet';
        SpliqoToast.info(
          context,
          '$label. Tap the link icon on their ticket to invite them!',
        );
      } else if (matchedCount > 0) {
        SpliqoToast.success(
          context,
          matchedCount == 1
              ? 'Linked ${newlyAdded.first.displayName} from Spliqo!'
              : 'Linked $matchedCount friends from Spliqo!',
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

  Future<void> _handleShareSlotInvite(
    DraftTravelTicket ticket, {
    String? labelOverride,
  }) async {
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
      final ticketText = labelOverride ?? updatedTicket.displayLabelAt(1);
      final msg =
          '${_hostDisplayName()} saved your ticket ($ticketText · $amountText) on Spliqo!\n\nClaim it here: $link';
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

  Future<void> _handleReviewAndFinalize() async {
    if (_activeTicketCount == 0) {
      SpliqoToast.info(
        context,
        'Add at least one ticket before reviewing & finalizing.',
      );
      return;
    }
    if (!_allTicketsAssigned) {
      final remaining = _activeTicketCount - _assignedTicketCount;
      SpliqoToast.info(
        context,
        remaining == 1
            ? 'Assign the remaining 1 ticket before reviewing & finalizing.'
            : 'Assign all $remaining remaining tickets before reviewing & finalizing.',
      );
      return;
    }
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

  Future<void> _openAddTicketMenu({bool showManualOption = true}) async {
    final mode = await TravelTicketEntryDialog.show(
      context,
      showManualOption: showManualOption,
    );
    if (mode == null || !mounted) {
      return;
    }
    await _triggerEntryCapture(mode);
  }

  void _openAddManualTicketSheet() {
    final colors = AppSemanticColors.of(context);
    var scanRequested = false;
    unawaited(
      showModalBottomSheet<List<DraftTravelTicket>>(
        context: context,
        isScrollControlled: true,
        backgroundColor: colors.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadius.xl),
          ),
        ),
        builder: (_) => _AddManualTicketSheet(
          transitType: _transitType,
          onScanRequested: () => scanRequested = true,
        ),
      ).then((createdTickets) {
        if (!mounted) {
          return;
        }
        if (scanRequested) {
          unawaited(_openAddTicketMenu(showManualOption: false));
          return;
        }
        if (createdTickets == null || createdTickets.isEmpty) {
          return;
        }
        setState(() {
          _tickets = [..._tickets, ...createdTickets];
          _runAutoMatch();
        });
      }),
    );
  }

  void _openEditNamedTicketSheet(DraftTravelTicket ticket) {
    final colors = AppSemanticColors.of(context);
    unawaited(
      showModalBottomSheet<List<DraftTravelTicket>>(
        context: context,
        isScrollControlled: true,
        backgroundColor: colors.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadius.xl),
          ),
        ),
        builder: (_) => _AddManualTicketSheet(
          transitType: _transitType,
          initialTicket: ticket,
        ),
      ).then((updatedTickets) {
        if (!mounted || updatedTickets == null || updatedTickets.isEmpty) {
          return;
        }
        setState(() {
          final idx = _tickets.indexWhere((t) => t.localId == ticket.localId);
          if (idx < 0) {
            return;
          }
          final next = List<DraftTravelTicket>.of(_tickets)
            ..replaceRange(idx, idx + 1, updatedTickets);
          _tickets = next;
          _runAutoMatch();
        });
      }),
    );
  }

  void _openEditBucketSheet(FareBucketGroup bucket) {
    final colors = AppSemanticColors.of(context);
    unawaited(
      showModalBottomSheet<List<DraftTravelTicket>>(
        context: context,
        isScrollControlled: true,
        backgroundColor: colors.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadius.xl),
          ),
        ),
        builder: (_) => _AddManualTicketSheet(
          transitType: _transitType,
          initialBucket: bucket,
        ),
      ).then((updatedTickets) {
        if (!mounted || updatedTickets == null || updatedTickets.isEmpty) {
          return;
        }
        setState(() {
          final oldKey = bucket.bucketKey;
          final firstIdx = _tickets.indexWhere(
            (t) => !t.isNamed && _ticketBucketKey(t) == oldKey,
          );
          final remaining = [
            for (final t in _tickets)
              if (t.isNamed || _ticketBucketKey(t) != oldKey) t,
          ];
          final insertAt = firstIdx >= 0 && firstIdx <= remaining.length
              ? firstIdx
              : remaining.length;
          remaining.insertAll(insertAt, updatedTickets);
          _tickets = remaining;
          _runAutoMatch();
        });
      }),
    );
  }

  void _removeBucket(String bucketKey) {
    setState(() {
      _tickets = _tickets
          .where((t) => t.isNamed || _ticketBucketKey(t) != bucketKey)
          .toList();
    });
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

  String _ticketBucketKey(DraftTravelTicket t) =>
      '${t.farePaise}|${(t.boarding ?? '').trim().toLowerCase()}|${(t.destination ?? '').trim().toLowerCase()}';

  void _updateBucketParticipantCount(
    String bucketKey,
    String participantId,
    int delta,
  ) {
    setState(() {
      final updated = List<DraftTravelTicket>.of(_tickets);
      if (delta > 0) {
        for (var k = 0; k < delta; k++) {
          final openIdx = updated.indexWhere(
            (t) =>
                !t.isNamed &&
                _ticketBucketKey(t) == bucketKey &&
                t.assignedParticipantId == null,
          );
          if (openIdx < 0) {
            break;
          }
          updated[openIdx] = updated[openIdx].copyWith(
            assignedParticipantId: participantId,
            autoMatched: false,
          );
        }
      } else if (delta < 0) {
        for (var k = 0; k < -delta; k++) {
          final ownedIdx = updated.lastIndexWhere(
            (t) =>
                !t.isNamed &&
                _ticketBucketKey(t) == bucketKey &&
                t.assignedParticipantId == participantId,
          );
          if (ownedIdx < 0) {
            break;
          }
          updated[ownedIdx] = updated[ownedIdx].copyWith(
            assignedParticipantId: null,
            autoMatched: false,
          );
        }
      }
      _tickets = updated;
    });
  }

  void _addTicketToBucket(FareBucketGroup bucket) {
    setState(() {
      _tickets = [
        ..._tickets,
        DraftTravelTicket(
          localId: _uuid.v4(),
          farePaise: bucket.farePaise,
          boarding: bucket.boarding,
          destination: bucket.destination,
          isNamed: false,
        ),
      ];
    });
  }

  void _removeTicketFromBucket(String bucketKey) {
    setState(() {
      final idx = _tickets.lastIndexWhere(
        (t) => !t.isNamed && _ticketBucketKey(t) == bucketKey,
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
    final authUser = ref.watch(authNotifierProvider).user;
    final resolvedHostName = (authUser?.displayName.trim().isNotEmpty ?? false)
        ? authUser!.displayName.trim()
        : 'Host';
    final effectiveParticipants = [
      for (final p in _participants)
        if (p.id == _localHostTempId && p.displayName != resolvedHostName)
          p.copyWith(displayName: resolvedHostName, userId: authUser?.id)
        else
          p,
    ];
    final calc = _calculation;
    final namedTickets = _tickets.where((t) => t.isNamed).toList();
    final unnamedBuckets = TravelFeeCalculator.groupIntoFareBuckets(
      _tickets.where((t) => !t.isNamed).toList(),
    );

    final assignedByBucket = <String, Set<String>>{
      for (final b in unnamedBuckets)
        b.bucketKey: {
          for (final t in b.tickets)
            if (t.assignedParticipantId != null) t.assignedParticipantId!,
        },
    };

    return Scaffold(
      backgroundColor: colors.canvas,
      appBar: SpliqoTabHeader(
        title: _isTrain ? 'Train' : 'Bus / Metro',
        subtitle: _isTrain
            ? 'E-tickets & platform tickets'
            : 'Scan & assign fare buckets',
      ),
      body: Stack(
        children: [
          ListView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.md + 4,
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

              // People roster card
              _buildPeopleRosterCard(theme, colors, effectiveParticipants),
              const SizedBox(height: AppSpacing.md),

              if (_tickets.isEmpty)
                _buildEmptyTicketsCard(theme, colors)
              else ...[
                if (namedTickets.isNotEmpty) ...[
                  _sectionLabel(
                    theme,
                    colors,
                    'Named Tickets (${namedTickets.length})',
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  for (var i = 0; i < namedTickets.length; i++) ...[
                    _buildNamedTicketCard(
                      ticket: namedTickets[i],
                      ticketNumber: i + 1,
                      participants: effectiveParticipants,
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
                          'Tickets (${unnamedBuckets.length})',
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
                  for (var i = 0; i < unnamedBuckets.length; i++) ...[
                    _buildFareBucketCard(
                      bucket: unnamedBuckets[i],
                      participants: effectiveParticipants,
                      assignedByBucket: assignedByBucket,
                      hasMultipleBuckets: unnamedBuckets.length > 1,
                    ),
                    const SizedBox(height: AppSpacing.sm + 2),
                  ],
                ],
                _buildAddMoreTicketsButton(colors),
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

  Widget _buildAddMoreTicketsButton(AppSemanticColors colors) {
    return OutlinedButton.icon(
      onPressed: _openAddManualTicketSheet,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(48),
        foregroundColor: colors.infoFg,
        side: BorderSide(color: colors.infoBorder),
        backgroundColor: colors.infoSoftBg,
        shape: const RoundedRectangleBorder(borderRadius: AppRadius.roundedMd),
      ),
      icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
      label: const Text(
        'Add More Tickets',
        style: TextStyle(fontWeight: FontWeight.w800),
      ),
    );
  }

  Widget _buildPeopleRosterCard(
    ThemeData theme,
    AppSemanticColors colors,
    List<ParticipantModel> participants,
  ) {
    return Container(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm + 2,
        AppSpacing.md,
        AppSpacing.md,
      ),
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
                  'Travellers (${participants.length})',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: colors.textPrimary,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: _handleAddPeople,
                style: TextButton.styleFrom(
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                    vertical: AppSpacing.xs,
                  ),
                  foregroundColor: colors.infoFg,
                ),
                icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
                label: const Text(AppStrings.travelAddContactsCTA),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs + 2),
          Wrap(
            spacing: AppSpacing.xs + 2,
            runSpacing: AppSpacing.xs + 2,
            children: [
              for (final p in participants)
                InputChip(
                  avatar: ParticipantAvatar(
                    seed: p.avatarSeed,
                    displayName: p.displayName,
                    isHost: p.role == ParticipantRole.host,
                    radius: 12,
                  ),
                  label: Text(
                    p.role == ParticipantRole.host
                        ? '${p.displayName} (Host)'
                        : (p.isPlaceholder
                              ? '${p.displayName} · Invite'
                              : '${p.displayName} · On Spliqo'),
                  ),
                  backgroundColor: p.role == ParticipantRole.host
                      ? colors.warningSoftBg
                      : (p.isPlaceholder
                            ? colors.surfaceVariant
                            : colors.primarySoftBg),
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

  Widget _buildNamedTicketCard({
    required DraftTravelTicket ticket,
    required int ticketNumber,
    required List<ParticipantModel> participants,
  }) {
    return TravelNamedTicketCard(
      ticket: ticket,
      ticketNumber: ticketNumber,
      participants: participants,
      onAssign: (pid) => _assignNamedTicket(ticket.localId, pid),
      onEdit: () => _openEditNamedTicketSheet(ticket),
      onAddPeople: _handleAddPeople,
      onDelete: () => setState(
        () => _tickets = _tickets
            .where((x) => x.localId != ticket.localId)
            .toList(),
      ),
      onZeroFare: () => setState(
        () => _tickets = [
          for (final x in _tickets)
            x.localId == ticket.localId ? x.copyWith(farePaise: 0) : x,
        ],
      ),
      onShareSlotInvite: () => unawaited(
        _handleShareSlotInvite(
          ticket,
          labelOverride: ticket.displayLabelAt(ticketNumber),
        ),
      ),
    );
  }

  Widget _buildFareBucketCard({
    required FareBucketGroup bucket,
    required List<ParticipantModel> participants,
    required Map<String, Set<String>> assignedByBucket,
    required bool hasMultipleBuckets,
  }) {
    final inviteLabel =
        bucket.routeLabel ?? CurrencyFormatter.formatPaise(bucket.farePaise);
    return TravelFareBucketCard(
      bucket: bucket,
      participants: participants,
      assignedInOtherBuckets: {
        for (final entry in assignedByBucket.entries)
          if (entry.key != bucket.bucketKey) ...entry.value,
      },
      allowMultiPerPerson: _allowMultiPerPerson,
      hasMultipleBuckets: hasMultipleBuckets,
      onAllowMultiChanged: (v) => setState(() => _allowMultiPerPerson = v),
      onUpdateParticipantCount: (pid, delta) =>
          _updateBucketParticipantCount(bucket.bucketKey, pid, delta),
      onAddCount: () => _addTicketToBucket(bucket),
      onRemoveCount: () => _removeTicketFromBucket(bucket.bucketKey),
      onEdit: () => _openEditBucketSheet(bucket),
      onDelete: () => _removeBucket(bucket.bucketKey),
      onAddPeople: _handleAddPeople,
      onShareOpenSlot: () {
        // Always look up the open slot from live _tickets (sheet may have opened while full).
        final open = _tickets.cast<DraftTravelTicket?>().firstWhere(
          (t) =>
              t != null &&
              !t.isNamed &&
              _ticketBucketKey(t) == bucket.bucketKey &&
              t.assignedParticipantId == null,
          orElse: () => null,
        );
        if (open != null) {
          unawaited(_handleShareSlotInvite(open, labelOverride: inviteLabel));
        }
      },
    );
  }

  Widget _buildBottomDock(
    ThemeData theme,
    AppSemanticColors colors,
    TravelDraftCalculation calc,
  ) {
    final readyToFinalize =
        calc.isReconciled && _activeTicketCount > 0 && _allTicketsAssigned;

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
                          '$_assignedTicketCount / $_activeTicketCount tickets assigned',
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
              ElevatedButton.icon(
                onPressed: readyToFinalize ? _handleReviewAndFinalize : null,
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  backgroundColor: readyToFinalize
                      ? colors.primaryFg
                      : colors.infoFg,
                  foregroundColor: AppColors.white,
                ),
                icon: Icon(
                  readyToFinalize
                      ? Icons.fact_check_rounded
                      : Icons.lock_outline_rounded,
                  size: 19,
                ),
                label: const Text(
                  AppStrings.travelReviewFinalizeCTA,
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Dedicated StatefulWidget for adding/editing a manual ticket fare so TextEditingControllers
/// are disposed strictly in [State.dispose] (after the modal exit animation finishes).
class _AddManualTicketSheet extends StatefulWidget {
  const new({
    required this.transitType,
    this.onScanRequested,
    this.initialTicket,
    this.initialBucket,
  });

  final TravelTransitType transitType;
  final VoidCallback? onScanRequested;
  final DraftTravelTicket? initialTicket;
  final FareBucketGroup? initialBucket;

  @override
  State<_AddManualTicketSheet> createState() => _AddManualTicketSheetState();
}

class _AddManualTicketSheetState extends State<_AddManualTicketSheet> {
  static const Uuid _uuid = Uuid();

  late final TextEditingController _nameCtrl;
  late final TextEditingController _boardingCtrl;
  late final TextEditingController _destinationCtrl;
  late final TextEditingController _fareCtrl;
  late int _qty;

  bool get _isEditing =>
      widget.initialTicket != null || widget.initialBucket != null;
  bool get _isTrain => widget.transitType == TravelTransitType.train;
  bool get _hasPassengerName =>
      _isTrain && !isGenericTicketPlaceholderName(_nameCtrl.text);

  @override
  void initState() {
    super.initState();
    final ticket = widget.initialTicket;
    final bucket = widget.initialBucket;
    _nameCtrl = TextEditingController(
      text: ticket != null && ticket.isNamed
          ? (ticket.passengerName ?? '')
          : '',
    );
    _boardingCtrl = TextEditingController(
      text: ticket?.boarding ?? bucket?.boarding ?? '',
    );
    _destinationCtrl = TextEditingController(
      text: ticket?.destination ?? bucket?.destination ?? '',
    );
    final initialFare = ticket?.farePaise ?? bucket?.farePaise;
    _fareCtrl = TextEditingController(
      text: initialFare != null && initialFare > 0
          ? _formatEditablePaise(initialFare)
          : '',
    );
    _qty = bucket != null ? bucket.totalCount.clamp(1, 30) : 1;
  }

  static String _formatEditablePaise(int paise) {
    final rupees = paise ~/ 100;
    final rem = paise % 100;
    return rem == 0 ? '$rupees' : '$rupees.${rem.toString().padLeft(2, '0')}';
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _boardingCtrl.dispose();
    _destinationCtrl.dispose();
    _fareCtrl.dispose();
    super.dispose();
  }

  void _onNameChanged(String _) {
    setState(() {
      if (_hasPassengerName) {
        _qty = 1;
      }
    });
  }

  void _submit() {
    final farePaise = PaiseParser.parseRupeesToPaise(_fareCtrl.text);
    if (farePaise == null || farePaise <= 0) {
      SpliqoToast.error(context, 'Enter a valid ticket fare.');
      return;
    }
    final cleanBoarding = _boardingCtrl.text.trim();
    final cleanDestination = _destinationCtrl.text.trim();
    final boarding = cleanBoarding.isNotEmpty ? cleanBoarding : null;
    final destination = cleanDestination.isNotEmpty ? cleanDestination : null;

    final existingTicket = widget.initialTicket;
    if (existingTicket != null) {
      if (_hasPassengerName) {
        Navigator.of(context).pop(<DraftTravelTicket>[
          DraftTravelTicket(
            localId: existingTicket.localId,
            serverItemId: existingTicket.serverItemId,
            passengerName: _nameCtrl.text.trim(),
            farePaise: farePaise,
            isNamed: true,
            boarding: boarding,
            destination: destination,
            seatOrClass: existingTicket.seatOrClass,
            bookingStatus: existingTicket.bookingStatus,
            ticketRef: existingTicket.ticketRef,
            assignedParticipantId: existingTicket.assignedParticipantId,
            autoMatched: existingTicket.autoMatched,
          ),
        ]);
      } else {
        Navigator.of(context).pop(<DraftTravelTicket>[
          DraftTravelTicket(
            localId: existingTicket.localId,
            serverItemId: existingTicket.serverItemId,
            farePaise: farePaise,
            isNamed: false,
            boarding: boarding,
            destination: destination,
            seatOrClass: existingTicket.seatOrClass,
            bookingStatus: existingTicket.bookingStatus,
            ticketRef: existingTicket.ticketRef,
            assignedParticipantId: existingTicket.assignedParticipantId,
          ),
          for (var i = 1; i < _qty; i++)
            DraftTravelTicket(
              localId: _uuid.v4(),
              farePaise: farePaise,
              isNamed: false,
              boarding: boarding,
              destination: destination,
            ),
        ]);
      }
      return;
    }

    final existingBucket = widget.initialBucket;
    if (existingBucket != null) {
      if (_hasPassengerName) {
        final first = existingBucket.tickets.first;
        Navigator.of(context).pop(<DraftTravelTicket>[
          DraftTravelTicket(
            localId: first.localId,
            serverItemId: first.serverItemId,
            passengerName: _nameCtrl.text.trim(),
            farePaise: farePaise,
            isNamed: true,
            boarding: boarding,
            destination: destination,
            seatOrClass: first.seatOrClass,
            bookingStatus: first.bookingStatus,
            ticketRef: first.ticketRef,
            assignedParticipantId: first.assignedParticipantId,
          ),
        ]);
      } else {
        final updated = <DraftTravelTicket>[];
        for (var i = 0; i < _qty; i++) {
          if (i < existingBucket.tickets.length) {
            final prev = existingBucket.tickets[i];
            updated.add(
              DraftTravelTicket(
                localId: prev.localId,
                serverItemId: prev.serverItemId,
                farePaise: farePaise,
                isNamed: false,
                boarding: boarding,
                destination: destination,
                seatOrClass: prev.seatOrClass,
                bookingStatus: prev.bookingStatus,
                ticketRef: prev.ticketRef,
                assignedParticipantId: prev.assignedParticipantId,
              ),
            );
          } else {
            updated.add(
              DraftTravelTicket(
                localId: _uuid.v4(),
                farePaise: farePaise,
                isNamed: false,
                boarding: boarding,
                destination: destination,
              ),
            );
          }
        }
        Navigator.of(context).pop(updated);
      }
      return;
    }

    if (_hasPassengerName) {
      final cleanName = _nameCtrl.text.trim();
      final created = <DraftTravelTicket>[
        DraftTravelTicket(
          localId: _uuid.v4(),
          passengerName: cleanName,
          farePaise: farePaise,
          isNamed: true,
          boarding: boarding,
          destination: destination,
        ),
      ];
      Navigator.of(context).pop(created);
      return;
    }

    final created = <DraftTravelTicket>[
      for (var i = 0; i < _qty; i++)
        DraftTravelTicket(
          localId: _uuid.v4(),
          farePaise: farePaise,
          isNamed: false,
          boarding: boarding,
          destination: destination,
        ),
    ];
    Navigator.of(context).pop(created);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final showQty = !_hasPassengerName;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md + 4,
        AppSpacing.lg,
        AppSpacing.lg + bottomInset,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _isEditing ? 'Edit Ticket' : 'Add Ticket',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: colors.textPrimary,
                    ),
                  ),
                ),
                if (!_isEditing && widget.onScanRequested != null)
                  OutlinedButton.icon(
                    onPressed: () {
                      unawaited(HapticFeedbackService.selection());
                      widget.onScanRequested!();
                      Navigator.of(context).pop();
                    },
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(48, 42),
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm + 4,
                      ),
                      foregroundColor: colors.infoFg,
                      backgroundColor: colors.infoSoftBg,
                      side: BorderSide(color: colors.infoBorder),
                      shape: const RoundedRectangleBorder(
                        borderRadius: AppRadius.roundedFull,
                      ),
                    ),
                    icon: const Icon(Icons.document_scanner_rounded, size: 17),
                    label: const Text(
                      'Scan',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            if (_isTrain) ...[
              TextField(
                controller: _nameCtrl,
                onChanged: _onNameChanged,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Passenger name (optional)',
                  hintText: 'Leave blank for platform / counter ticket',
                  border: OutlineInputBorder(borderRadius: AppRadius.roundedMd),
                ),
              ),
              const SizedBox(height: AppSpacing.sm + 4),
            ],
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _boardingCtrl,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'Boarding',
                      hintText: 'From',
                      prefixIcon: Icon(Icons.trip_origin_rounded, size: 18),
                      border: OutlineInputBorder(
                        borderRadius: AppRadius.roundedMd,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm + 2),
                Expanded(
                  child: TextField(
                    controller: _destinationCtrl,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'Destination',
                      hintText: 'To',
                      prefixIcon: Icon(Icons.location_on_outlined, size: 18),
                      border: OutlineInputBorder(
                        borderRadius: AppRadius.roundedMd,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm + 4),
            TextField(
              controller: _fareCtrl,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Fare per ticket',
                prefixText: '₹',
                border: OutlineInputBorder(borderRadius: AppRadius.roundedMd),
              ),
            ),
            if (showQty) ...[
              const SizedBox(height: AppSpacing.sm + 4),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md,
                  vertical: AppSpacing.xs,
                ),
                decoration: BoxDecoration(
                  color: colors.surfaceVariant.withAlpha(110),
                  borderRadius: AppRadius.roundedMd,
                  border: Border.all(color: colors.border),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Qty',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: colors.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Decrease quantity',
                      onPressed: _qty > 1
                          ? () {
                              unawaited(HapticFeedbackService.selection());
                              setState(() => _qty--);
                            }
                          : null,
                      style: IconButton.styleFrom(
                        minimumSize: const Size(48, 48),
                        foregroundColor: colors.textPrimary,
                      ),
                      icon: const Icon(Icons.remove_circle_outline_rounded),
                    ),
                    SizedBox(
                      width: 28,
                      child: Text(
                        '$_qty',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w900,
                          color: colors.textPrimary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Increase quantity',
                      onPressed: _qty < 30
                          ? () {
                              unawaited(HapticFeedbackService.selection());
                              setState(() => _qty++);
                            }
                          : null,
                      style: IconButton.styleFrom(
                        minimumSize: const Size(48, 48),
                        foregroundColor: colors.infoFg,
                      ),
                      icon: const Icon(Icons.add_circle_outline_rounded),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            ElevatedButton(
              onPressed: _submit,
              style: ElevatedButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
                backgroundColor: colors.infoFg,
                foregroundColor: AppColors.white,
              ),
              child: Text(
                _isEditing
                    ? 'Save Changes'
                    : (showQty && _qty > 1
                          ? 'Add $_qty Tickets'
                          : 'Add Ticket'),
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
