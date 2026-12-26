import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/errors/failures.dart';
import 'package:spliqo/core/logging/app_logger.dart';
import 'package:spliqo/core/router/route_paths.dart';
import 'package:spliqo/core/router/session_navigation.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/contact_picker_service.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/core/utils/paise_parser.dart';
import 'package:spliqo/core/utils/receipt_image_service.dart';
import 'package:spliqo/core/utils/sha256_util.dart';
import 'package:spliqo/core/utils/spliqo_invite_link.dart';
import 'package:spliqo/data/datasources/supabase_client_provider.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/travel_ticket_models.dart';
import 'package:spliqo/domain/travel/fuzzy_matcher.dart';
import 'package:spliqo/domain/travel/travel_fee_calculator.dart';
import 'package:spliqo/presentation/screens/host_review_screen.dart';
import 'package:spliqo/presentation/widgets/amount_calculator_field.dart';
import 'package:spliqo/presentation/widgets/animated_paise_counter.dart';
import 'package:spliqo/presentation/widgets/contact_picker_sheet.dart';
import 'package:spliqo/presentation/widgets/invite_share_sheet.dart';
import 'package:spliqo/presentation/widgets/participant_avatar.dart';
import 'package:spliqo/presentation/widgets/spliqo_dialog.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/presentation/widgets/spliqo_tab_header.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';
import 'package:spliqo/presentation/widgets/travel/travel_fare_bucket_card.dart';
import 'package:spliqo/presentation/widgets/travel/travel_fee_controls_card.dart';
import 'package:spliqo/presentation/widgets/travel/travel_named_ticket_card.dart';
import 'package:spliqo/presentation/widgets/travel_ticket_entry_dialog.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/session_providers.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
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

enum _TravelDraftStatusState { saving, error, saved, unsaved }

class _TravelTransitScreenState extends ConsumerState<TravelTransitScreen>
    with WidgetsBindingObserver {
  static const Uuid _uuid = Uuid();
  static const String _localHostTempId = '__local_host__';

  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _flatFeesController = TextEditingController();
  final TextEditingController _pgChargesController = TextEditingController();
  final TextEditingController _gstController = TextEditingController();
  final TextEditingController _discountController = TextEditingController();

  late TravelTransitType _transitType;
  TravelFeeMode _feeMode = TravelFeeMode.smart;
  bool _allowMultiPerPerson = true;
  bool _isBusy = false;
  bool _isDeleting = false;
  bool _wasDeleted = false;
  String? _busyMessage;

  String? _sessionId;
  SessionStatus _sessionStatus = SessionStatus.draft;
  SessionInviteModel? _cachedInvite;
  String? _lastSyncedFingerprint;
  String? _lastSyncedDraftFingerprint;
  bool _isPrewarmingInvite = false;
  Timer? _liveSyncDebounceTimer;
  bool _liveSyncInFlight = false;
  bool _liveSyncPending = false;
  String? _syncError;
  Future<void>? _activeLiveSyncFuture;
  final Set<String> _dirtyAssignmentLocalIds = <String>{};
  int _claimsFetchSeq = 0;
  int _latestAppliedClaimsSeq = 0;
  bool _claimsFetchInFlight = false;
  bool _claimsResyncNeeded = false;
  List<ParticipantModel> _participants = const <ParticipantModel>[];
  List<DraftTravelTicket> _tickets = <DraftTravelTicket>[];
  final List<TicketFingerprintModel> _fingerprints = <TicketFingerprintModel>[];
  final Map<String, String> _billMetadata = <String, String>{};
  int _roundOffPaise = 0;
  RealtimeChannel? _hostRealtimeChannel;
  SupabaseClient? _supabaseClient;
  Timer? _realtimeDebounceTimer;
  String? _subscribedSessionId;

  bool get _isTrain => _transitType == TravelTransitType.train;
  bool get _hasNamedTickets => _tickets.any((t) => t.isNamed);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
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
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _sessionId != null &&
        !_wasDeleted) {
      unawaited(_refreshParticipantsAndClaims(_sessionId!));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _realtimeDebounceTimer?.cancel();
    _liveSyncDebounceTimer?.cancel();
    final channel = _hostRealtimeChannel;
    final client = _supabaseClient;
    if (channel != null && client != null) {
      unawaited(client.removeChannel(channel));
      _hostRealtimeChannel = null;
    }
    _titleController.dispose();
    _flatFeesController.dispose();
    _pgChargesController.dispose();
    _gstController.dispose();
    _discountController.dispose();
    super.dispose();
  }

  void _hydrateFromSession(SessionModel session) {
    _sessionId = session.id;
    _sessionStatus = session.status;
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
    final savedFeeMode = _billMetadata['travel_fee_mode'];
    if (savedFeeMode != null) {
      for (final mode in TravelFeeMode.values) {
        if (mode.name == savedFeeMode) {
          _feeMode = mode;
          break;
        }
      }
    }

    var flatFee = 0;
    final loadedTickets = <DraftTravelTicket>[];
    final placeholderWithRouteRe = RegExp(
      r'^(person|passenger|pax|adult|child|traveller|traveler|ticket|unnamed|unknown)(\s*#?\s*\d*)?\s*\(([^→]+?)\s*→\s*([^)]+?)\)$',
      caseSensitive: false,
    );
    final directRouteRe = RegExp(r'^([^→()]+?)\s*→\s*([^→()]+?)$');
    final namedWithRouteRe = RegExp(r'^(.+?)\s*\(([^→]+?)\s*→\s*([^)]+?)\)$');
    for (final item in session.items) {
      if (item.isSharedFee) {
        flatFee += item.pricePaise;
        continue;
      }
      final trimmedName = item.name.trim();
      final routeMatch = placeholderWithRouteRe.firstMatch(trimmedName);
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
      final directRouteMatch = directRouteRe.firstMatch(trimmedName);
      if (directRouteMatch != null) {
        loadedTickets.add(
          DraftTravelTicket(
            localId: _uuid.v4(),
            serverItemId: item.id,
            farePaise: item.pricePaise,
            boarding: directRouteMatch.group(1)?.trim(),
            destination: directRouteMatch.group(2)?.trim(),
            isNamed: false,
          ),
        );
        continue;
      }
      final namedRouteMatch = namedWithRouteRe.firstMatch(trimmedName);
      if (namedRouteMatch != null) {
        final rawName = namedRouteMatch.group(1)?.trim();
        final isRealNamed =
            _isTrain && !isGenericTicketPlaceholderName(rawName);
        loadedTickets.add(
          DraftTravelTicket(
            localId: _uuid.v4(),
            serverItemId: item.id,
            passengerName: isRealNamed ? rawName : null,
            farePaise: item.pricePaise,
            boarding: namedRouteMatch.group(2)?.trim(),
            destination: namedRouteMatch.group(3)?.trim(),
            isNamed: isRealNamed,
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
    final savedFlatPaise = int.tryParse(
      _billMetadata['travel_flat_fees_paise'] ?? '',
    );
    final savedPgPaise = int.tryParse(
      _billMetadata['travel_pg_charges_paise'] ?? '',
    );
    final savedGstPaise = int.tryParse(_billMetadata['travel_gst_paise'] ?? '');
    final restoredFlat = savedFlatPaise ?? flatFee;
    final restoredPg = savedPgPaise ?? session.serviceChargePaise;
    final restoredGst = savedGstPaise ?? session.taxPaise;
    if (restoredFlat > 0) {
      _flatFeesController.text = _paiseToEditableString(restoredFlat);
    }
    if (restoredPg > 0) {
      _pgChargesController.text = _paiseToEditableString(restoredPg);
    }
    if (restoredGst > 0) {
      _gstController.text = _paiseToEditableString(restoredGst);
    }
    if (session.discountPaise > 0) {
      _discountController.text = _paiseToEditableString(session.discountPaise);
    }
    unawaited(_refreshParticipantsAndClaims(session.id));
    _ensureRealtimeSubscription(session.id);
    if (session.status == SessionStatus.active ||
        session.status == SessionStatus.reviewing ||
        session.status == SessionStatus.draft) {
      _lastSyncedDraftFingerprint = _computeDraftFingerprint();
      _lastSyncedFingerprint = _computeSyncFingerprint();
    }
    if (session.status == SessionStatus.active) {
      unawaited(_prewarmInvite(session.id));
    }
  }

  bool get _hasValidCachedInvite {
    final invite = _cachedInvite;
    if (invite == null || invite.sessionId != _sessionId) {
      return false;
    }
    return invite.expiresAt.isAfter(
      DateTime.now().toUtc().add(const Duration(minutes: 5)),
    );
  }

  String _computeDraftFingerprint() {
    final title = _titleController.text.trim();
    final flat = _flatFeesController.text.trim();
    final pg = _pgChargesController.text.trim();
    final gst = _gstController.text.trim();
    final disc = _discountController.text.trim();
    final itemsKey = _tickets
        .map(
          (t) =>
              '${t.localId}:${t.farePaise}:${t.isNamed}:${t.passengerName ?? ''}:${t.boarding ?? ''}:${t.destination ?? ''}',
        )
        .join('|');
    return '$title|${_feeMode.name}|$flat|$pg|$gst|$disc|$_roundOffPaise|$itemsKey';
  }

  String _computeSyncFingerprint() {
    final assignmentsKey = _tickets
        .map((t) => '${t.localId}=${t.assignedParticipantId ?? ''}')
        .join('|');
    return '${_computeDraftFingerprint()}##$assignmentsKey';
  }

  bool get _canLiveSync =>
      !_wasDeleted &&
      !_isDeleting &&
      _sessionStatus != SessionStatus.finalized &&
      _sessionStatus != SessionStatus.cancelled &&
      (_sessionId != null ||
          (_activeTicketCount > 0 && _calculation.isReconciled));

  bool get _hasPendingLocalHostEdits =>
      _liveSyncInFlight ||
      _liveSyncPending ||
      _dirtyAssignmentLocalIds.isNotEmpty ||
      (_liveSyncDebounceTimer?.isActive ?? false);

  /// Persists host ticket/assignment changes immediately (or debounced for typing)
  /// so drafts auto-save on first ticket and other participants update live.
  void _scheduleLiveSync({bool immediate = false}) {
    if (!mounted || !_canLiveSync) {
      return;
    }
    if (immediate) {
      _liveSyncDebounceTimer?.cancel();
      _liveSyncPending = true;
      if (!_liveSyncInFlight) {
        _activeLiveSyncFuture = _drainLiveSyncQueue();
      }
      return;
    }
    _liveSyncDebounceTimer?.cancel();
    _liveSyncDebounceTimer = Timer(const Duration(milliseconds: 350), () {
      if (!mounted || !_canLiveSync) {
        return;
      }
      _liveSyncPending = true;
      if (!_liveSyncInFlight) {
        _activeLiveSyncFuture = _drainLiveSyncQueue();
      }
    });
  }

  Future<void> _waitForLiveSync() async {
    _liveSyncDebounceTimer?.cancel();
    final active = _activeLiveSyncFuture;
    if (active != null) {
      await active;
    }
  }

  Future<void> _drainLiveSyncQueue() async {
    if (_liveSyncInFlight) {
      return;
    }
    _liveSyncInFlight = true;
    if (mounted) {
      setState(() => _syncError = null);
    }
    try {
      while (mounted && _liveSyncPending && _canLiveSync) {
        _liveSyncPending = false;
        final sessionId = _sessionId;
        final draftFp = _computeDraftFingerprint();
        final fullFp = _computeSyncFingerprint();
        final allActiveBound = _tickets
            .where((t) => t.farePaise > 0)
            .every((t) => t.serverItemId != null);
        final hasTempHost = _participants.any((p) => p.id == _localHostTempId);

        if (sessionId != null &&
            draftFp == _lastSyncedDraftFingerprint &&
            allActiveBound &&
            !hasTempHost) {
          // Fast path: send ONLY locally modified tickets so concurrent
          // participant self-claims on other tickets are never wiped out.
          if (_dirtyAssignmentLocalIds.isNotEmpty) {
            final dirtySnapshot = Set<String>.from(_dirtyAssignmentLocalIds);
            await _syncAssignmentsToServerById(
              sessionId,
              onlyLocalIds: dirtySnapshot,
            );
            _dirtyAssignmentLocalIds.removeAll(dirtySnapshot);
            _lastSyncedFingerprint = _computeSyncFingerprint();
          } else if (fullFp != _lastSyncedFingerprint) {
            _lastSyncedFingerprint = fullFp;
          }
        } else if (_calculation.isReconciled && _activeTicketCount > 0) {
          // Auto-create draft on first valid ticket or sync draft edits,
          // then push only locally dirty/assigned tickets.
          final wasNew = sessionId == null;
          final session = await _ensureAndSyncDraft(silent: true);
          if (session != null) {
            if (wasNew && mounted) {
              _ensureRealtimeSubscription(session.id);
              ref.invalidate(hostDraftSessionsProvider);
            }
            final syncLocalIds = Set<String>.from(_dirtyAssignmentLocalIds);
            // On charge/draft updates to an existing session, ticket IDs and
            // claims are preserved server-side — only send newly dirty tickets
            // so participant self-claims are never overwritten or wiped.
            if (wasNew) {
              for (final t in _tickets) {
                if (t.assignedParticipantId != null && t.serverItemId != null) {
                  syncLocalIds.add(t.localId);
                }
              }
            }
            if (syncLocalIds.isNotEmpty) {
              await _syncAssignmentsToServerById(
                session.id,
                onlyLocalIds: syncLocalIds,
              );
              _dirtyAssignmentLocalIds.removeAll(syncLocalIds);
            }
            _lastSyncedDraftFingerprint = _computeDraftFingerprint();
            _lastSyncedFingerprint = _computeSyncFingerprint();
          }
        }
      }
    } on Object {
      if (mounted) {
        _syncError = 'Save failed';
      }
    } finally {
      _liveSyncInFlight = false;
      _activeLiveSyncFuture = null;
      if (mounted) {
        setState(() {});
      }
    }
  }

  Future<void> _prewarmInvite(String sessionId) async {
    if (_hasValidCachedInvite || _isPrewarmingInvite) {
      return;
    }
    _isPrewarmingInvite = true;
    try {
      final invite = await ref
          .read(sessionRepositoryProvider)
          .createInvite(sessionId);
      if (mounted && _sessionId == sessionId) {
        _cachedInvite = invite;
      }
    } on Object {
      // Non-fatal: InviteShareSheet will retry when opened.
    } finally {
      _isPrewarmingInvite = false;
    }
  }

  void _ensureRealtimeSubscription(String sessionId) {
    if (_subscribedSessionId == sessionId) {
      return;
    }
    final client = ref.read(supabaseClientProvider);
    _supabaseClient = client;
    final oldChannel = _hostRealtimeChannel;
    if (oldChannel != null) {
      unawaited(client.removeChannel(oldChannel));
    }
    _subscribedSessionId = sessionId;
    try {
      final sessionFilter = PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'session_id',
        value: sessionId,
      );
      final sessionIdFilter = PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'id',
        value: sessionId,
      );
      // Filtered INSERT/UPDATE + unfiltered DELETE so Postgres default
      // replica identity never drops participant deselections or leaves.
      _hostRealtimeChannel = client
          .channel('travel_host_$sessionId')
          .onPostgresChanges(
            event: PostgresChangeEvent.insert,
            schema: 'public',
            table: 'session_participants',
            filter: sessionFilter,
            callback: (_) => _scheduleRealtimeSync(sessionId),
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.update,
            schema: 'public',
            table: 'session_participants',
            filter: sessionFilter,
            callback: (_) => _scheduleRealtimeSync(sessionId),
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.delete,
            schema: 'public',
            table: 'session_participants',
            callback: (_) => _scheduleRealtimeSync(sessionId),
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.insert,
            schema: 'public',
            table: 'item_claims',
            filter: sessionFilter,
            callback: (_) => _scheduleRealtimeSync(sessionId),
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.update,
            schema: 'public',
            table: 'item_claims',
            filter: sessionFilter,
            callback: (_) => _scheduleRealtimeSync(sessionId),
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.delete,
            schema: 'public',
            table: 'item_claims',
            callback: (_) => _scheduleRealtimeSync(sessionId),
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.update,
            schema: 'public',
            table: 'sessions',
            filter: sessionIdFilter,
            callback: (_) => _scheduleRealtimeSync(sessionId),
          )
          .subscribe();
    } on Object {
      // Realtime unavailable in offline/widget tests.
    }
  }

  void _scheduleRealtimeSync(String sessionId) {
    _realtimeDebounceTimer?.cancel();
    _realtimeDebounceTimer = Timer(const Duration(milliseconds: 150), () {
      if (mounted && _sessionId == sessionId && !_wasDeleted) {
        unawaited(_refreshParticipantsAndClaims(sessionId));
      }
    });
  }

  Future<void> _refreshParticipantsAndClaims(String sessionId) async {
    if (_claimsFetchInFlight) {
      _claimsResyncNeeded = true;
      return;
    }
    do {
      _claimsFetchInFlight = true;
      _claimsResyncNeeded = false;
      final fetchSeq = ++_claimsFetchSeq;
      try {
        final repo = ref.read(sessionRepositoryProvider);
        final results = await Future.wait<Object>([
          repo.fetchSession(sessionId),
          repo.fetchParticipants(sessionId),
          repo.fetchClaims(sessionId),
        ]);
        if (!mounted ||
            _wasDeleted ||
            _sessionId != sessionId ||
            fetchSeq < _latestAppliedClaimsSeq) {
          return;
        }
        _latestAppliedClaimsSeq = fetchSeq;
        final refreshedSession = results[0] as SessionModel;
        final list = results[1] as List<ParticipantModel>;
        final claims = results[2] as List<ClaimModel>;
        final claimantByItem = <String, String>{};
        for (final c in claims) {
          // Prefer the first claimant for 1-to-1 ticket slot binding.
          claimantByItem.putIfAbsent(c.itemId, () => c.participantId);
        }
        final previousParticipantIds = {for (final p in _participants) p.id};
        final hasNewParticipant = list.any(
          (p) => !previousParticipantIds.contains(p.id),
        );
        setState(() {
          _sessionStatus = refreshedSession.status;
          _participants = list;
          // Apply authoritative server state (including deselections -> null)
          // per ticket, while keeping only locally dirty tickets untouched.
          _tickets = [
            for (final t in _tickets)
              if (t.serverItemId != null &&
                  !_dirtyAssignmentLocalIds.contains(t.localId))
                t.copyWith(
                  assignedParticipantId: claimantByItem[t.serverItemId],
                  autoMatched:
                      claimantByItem[t.serverItemId] ==
                          t.assignedParticipantId &&
                      t.autoMatched,
                )
              else
                t,
          ];
          if (hasNewParticipant) {
            _runAutoMatch();
          }
          if (!_hasPendingLocalHostEdits) {
            _lastSyncedFingerprint = _computeSyncFingerprint();
          }
        });
      } on Object {
        // Keep current roster/assignments if refresh fails transiently.
      } finally {
        _claimsFetchInFlight = false;
      }
    } while (_claimsResyncNeeded && mounted && !_wasDeleted);
  }

  Future<void> _handleOpenQrInvite() async {
    if (_activeTicketCount == 0 || _calculation.totalPaise < 1) {
      SpliqoToast.info(
        context,
        'Add at least one ticket first so others can join via QR.',
      );
      return;
    }
    final currentFingerprint = _computeSyncFingerprint();
    final needsSync =
        _sessionId == null ||
        _sessionStatus != SessionStatus.active ||
        _lastSyncedFingerprint != currentFingerprint;

    if (!needsSync && _sessionId != null) {
      // Instant path: open immediately using cached invite (0 blocking round-trips).
      final sid = _sessionId!;
      await InviteShareSheet.show(
        context,
        sessionId: sid,
        sessionTitle: _titleController.text.trim().isEmpty
            ? (_isTrain ? 'Train Trip' : 'Bus / Metro Trip')
            : _titleController.text.trim(),
        isTravel: true,
        initialInvite: _hasValidCachedInvite ? _cachedInvite : null,
        onInviteCreated: (invite) => _cachedInvite = invite,
      );
      if (mounted) {
        unawaited(_refreshParticipantsAndClaims(sid));
      }
      return;
    }

    setState(() {
      _isBusy = true;
      _busyMessage = 'Preparing QR invite…';
    });
    try {
      await _waitForLiveSync();
      final session = await _ensureAndSyncDraft();
      if (!mounted) {
        return;
      }
      if (session == null) {
        setState(() {
          _isBusy = false;
          _busyMessage = null;
        });
        return;
      }
      await _syncAssignmentsToServer(session);
      if (session.status == SessionStatus.draft) {
        final activated = await ref
            .read(sessionRepositoryProvider)
            .activateSession(session.id);
        _sessionStatus = activated.status;
      }
      _lastSyncedDraftFingerprint = _computeDraftFingerprint();
      _lastSyncedFingerprint = _computeSyncFingerprint();
      _ensureRealtimeSubscription(session.id);
      if (!_hasValidCachedInvite) {
        await _prewarmInvite(session.id);
      }
      if (!mounted) {
        return;
      }
      setState(() {
        _isBusy = false;
        _busyMessage = null;
      });
      await InviteShareSheet.show(
        context,
        sessionId: session.id,
        sessionTitle: _titleController.text.trim().isEmpty
            ? session.title
            : _titleController.text.trim(),
        isTravel: true,
        initialInvite: _hasValidCachedInvite ? _cachedInvite : null,
        onInviteCreated: (invite) => _cachedInvite = invite,
      );
      if (mounted) {
        unawaited(_refreshParticipantsAndClaims(session.id));
      }
    } on Failure catch (f) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isBusy = false;
        _busyMessage = null;
      });
      SpliqoToast.error(context, f.message);
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'travel_transit_open_qr');
      if (!mounted) {
        return;
      }
      setState(() {
        _isBusy = false;
        _busyMessage = null;
      });
      SpliqoToast.error(context, 'Could not open QR invite. Please try again.');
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
    } on Failure catch (f) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isBusy = false;
        _busyMessage = null;
      });
      SpliqoToast.error(context, f.message);
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'travel_transit_parse_ticket');
      if (!mounted) {
        return;
      }
      setState(() {
        _isBusy = false;
        _busyMessage = null;
      });
      SpliqoToast.error(
        context,
        'Could not parse ticket. You can enter fares manually.',
      );
    }
  }

  Future<bool?> _confirmDuplicateWarnings(
    List<TravelDuplicateWarningModel> warnings,
  ) {
    final colors = AppSemanticColors.of(context);
    return showSpliqoDialog<bool>(
      context: context,
      builder: (ctx) => SpliqoDialog(
        title: AppStrings.travelDuplicateTitle,
        icon: Icons.warning_amber_rounded,
        iconColor: colors.warningFg,
        iconBgColor: colors.warningSoftBg,
        iconBorderColor: colors.warningBorder,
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
              backgroundColor: colors.actionWarningBg,
              foregroundColor: AppColors.white,
            ),
            child: const Text(
              AppStrings.travelDuplicateSkip,
              textAlign: TextAlign.center,
            ),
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
    _scheduleLiveSync(immediate: true);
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
      _dirtyAssignmentLocalIds.add(updated[tIdx].localId);
    }
    _tickets = updated;
  }

  String _hostDisplayName() {
    final user = ref.read(authNotifierProvider).user;
    final name = user?.displayName.trim();
    return (name != null && name.isNotEmpty) ? name : 'Host';
  }

  /// Ensures a server draft session exists and matches the current tickets/fees.
  Future<SessionModel?> _ensureAndSyncDraft({bool silent = false}) async {
    final calc = _calculation;
    if (calc.billItems.isEmpty || calc.totalPaise < 1) {
      if (!silent) {
        SpliqoToast.error(context, 'Add at least one ticket with a fare > ₹0.');
      }
      return null;
    }
    if (!calc.isReconciled) {
      if (!silent) {
        SpliqoToast.error(
          context,
          'Ticket total must be between ₹0.01 and ₹1,00,000.00.',
        );
      }
      return null;
    }

    _billMetadata['transit_type'] = _isTrain ? 'train' : 'bus_metro';
    _billMetadata['travel_fee_mode'] = _feeMode.name;
    _billMetadata['travel_flat_fees_paise'] = _parsePaiseOrZero(
      _flatFeesController,
    ).toString();
    _billMetadata['travel_pg_charges_paise'] = _parsePaiseOrZero(
      _pgChargesController,
    ).toString();
    _billMetadata['travel_gst_paise'] = _parsePaiseOrZero(_gstController)
        .toString();
    final title = _titleController.text.trim().isEmpty
        ? (_isTrain ? 'Train Trip' : 'Bus / Metro Trip')
        : _titleController.text.trim();
    final repo = ref.read(sessionRepositoryProvider);

    SessionModel session;
    if (_sessionId == null) {
      session = await repo.createDraftSession({
        'title': title,
        'category': SessionCategory.travelTransit.toApiString(),
        if (widget.args.eventId != null && widget.args.eventId!.isNotEmpty)
          'event_id': widget.args.eventId,
        'subtotal_paise': calc.subtotalPaise,
        'tax_paise': calc.taxPaise,
        'service_charge_paise': calc.serviceChargePaise,
        'discount_paise': calc.discountPaise,
        'round_off_paise': calc.roundOffPaise,
        'total_paise': calc.totalPaise,
        'host_display_name': _hostDisplayName(),
        'bill_metadata': _billMetadata,
        'items': calc.billItems,
      }, idempotencyKey: _uuid.v4());
      _sessionId = session.id;
      _sessionStatus = session.status;
    } else {
      if (_sessionStatus == SessionStatus.reviewing) {
        final reopened = await repo.reopenRoom(_sessionId!);
        _sessionStatus = reopened.status;
      }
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
      _sessionStatus = session.status;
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
    _lastSyncedDraftFingerprint = _computeDraftFingerprint();
    return session;
  }

  Future<void> _syncAssignmentsToServer(SessionModel session) =>
      _syncAssignmentsToServerById(session.id);

  Future<void> _syncAssignmentsToServerById(
    String sessionId, {
    Set<String>? onlyLocalIds,
  }) async {
    final assignments = <Map<String, dynamic>>[];
    for (final t in _tickets) {
      if (onlyLocalIds != null && !onlyLocalIds.contains(t.localId)) {
        continue;
      }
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
    if (assignments.isEmpty) {
      return;
    }
    await ref
        .read(sessionRepositoryProvider)
        .updateTicketAssignments(
          sessionId: sessionId,
          assignments: assignments,
        );
  }

  Future<void> _handleAddPeople() async {
    if (_isBusy || _isDeleting) {
      return;
    }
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
      await _waitForLiveSync();
      final session = await _ensureAndSyncDraft();
      if (!mounted) {
        return;
      }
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
      final seenResponseIds = <String>{};
      final newlyAdded = <ParticipantModel>[];
      for (final p in created) {
        if (!existingIds.contains(p.id) && seenResponseIds.add(p.id)) {
          newlyAdded.add(p);
        }
      }
      final skippedCount = people.length - newlyAdded.length;
      final invitedCount = newlyAdded.where((p) => p.isPlaceholder).length;
      final matchedCount = newlyAdded.where((p) => !p.isPlaceholder).length;
      setState(() {
        _participants = [..._participants, ...newlyAdded];
        _runAutoMatch();
        _isBusy = false;
        _busyMessage = null;
      });
      _scheduleLiveSync(immediate: true);
      if (newlyAdded.isEmpty && skippedCount > 0) {
        SpliqoToast.info(
          context,
          skippedCount == 1
              ? 'That traveller is already in this trip.'
              : 'All $skippedCount travellers are already in this trip.',
        );
      } else if (invitedCount > 0) {
        final firstNotOn = newlyAdded
            .firstWhere((p) => p.isPlaceholder)
            .displayName;
        final label = invitedCount == 1
            ? '$firstNotOn is not on Spliqo yet'
            : '$invitedCount contacts are not on Spliqo yet';
        final skippedNote = skippedCount > 0
            ? ' ($skippedCount already in trip.)'
            : '';
        SpliqoToast.info(
          context,
          '$label. Tap the link icon on their ticket to invite them!$skippedNote',
        );
      } else if (matchedCount > 0) {
        final base = matchedCount == 1
            ? 'Added ${newlyAdded.first.displayName}!'
            : 'Added $matchedCount travellers!';
        final skippedNote = skippedCount > 0
            ? ' ($skippedCount already in trip.)'
            : '';
        SpliqoToast.success(context, '$base$skippedNote');
      }
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'travel_transit_add_people');
      if (!mounted) {
        return;
      }
      setState(() {
        _isBusy = false;
        _busyMessage = null;
      });
      SpliqoToast.error(context, 'Could not add people. Please try again.');
    }
  }

  Future<void> _handleRemoveParticipant(ParticipantModel participant) async {
    if (_isBusy ||
        _isDeleting ||
        _sessionId == null ||
        participant.role == ParticipantRole.host) {
      return;
    }
    final colors = AppSemanticColors.of(context);
    final confirmed = await showSpliqoDialog<bool>(
      context: context,
      builder: (dialogCtx) => SpliqoDialog(
        title: AppStrings.removeParticipantTitle,
        icon: Icons.person_remove_outlined,
        iconColor: colors.errorFg,
        iconBgColor: colors.errorSoftBg,
        iconBorderColor: colors.errorBorder,
        content: Text(
          'Remove ${participant.displayName} from this trip? Their assigned tickets will be unassigned.',
          style: TextStyle(color: colors.textSecondary, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text(AppStrings.foodBillCancelCTA),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.errorRed,
              foregroundColor: AppColors.white,
            ),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text(AppStrings.removeParticipantConfirmCTA),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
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
    } on Failure catch (f) {
      if (mounted) {
        SpliqoToast.error(context, f.message);
      }
    } on Object catch (e, st) {
      AppLogger.recordError(
        e,
        st,
        context: 'travel_transit_remove_participant',
      );
      if (mounted) {
        SpliqoToast.error(
          context,
          'Could not remove participant. Please try again.',
        );
      }
    }
  }

  Future<void> _handleShareSlotInvite(
    DraftTravelTicket ticket, {
    String? labelOverride,
  }) async {
    if (_isBusy || _isDeleting) {
      return;
    }
    setState(() {
      _isBusy = true;
      _busyMessage = 'Creating ticket link...';
    });
    try {
      await _waitForLiveSync();
      final session = await _ensureAndSyncDraft();
      if (!mounted) {
        return;
      }
      if (session == null) {
        setState(() {
          _isBusy = false;
          _busyMessage = null;
        });
        return;
      }
      await _syncAssignmentsToServer(session);
      if (session.status == SessionStatus.draft) {
        final activated = await ref
            .read(sessionRepositoryProvider)
            .activateSession(session.id);
        _sessionStatus = activated.status;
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
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'travel_transit_share_ticket');
      if (!mounted) {
        return;
      }
      setState(() {
        _isBusy = false;
        _busyMessage = null;
      });
      SpliqoToast.error(
        context,
        'Could not share ticket link. Please try again.',
      );
    }
  }

  Future<void> _handleReviewAndFinalize() async {
    if (_isBusy || _isDeleting) {
      return;
    }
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
        'Add at least one more person before reviewing & finalizing.',
      );
      return;
    }
    setState(() {
      _isBusy = true;
      _busyMessage = 'Preparing review...';
    });
    try {
      await _waitForLiveSync();
      final session = await _ensureAndSyncDraft();
      if (!mounted) {
        return;
      }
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
        _sessionStatus = currentStatus;
      }
      if (currentStatus == SessionStatus.active) {
        final locked = await repo.lockRoom(session.id);
        _sessionStatus = locked.status;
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
      replaceSessionRoute(
        context,
        goRoutePath: AppRoutes.review(session.id),
        fallbackBuilder: (_) => HostReviewScreen(sessionId: session.id),
      );
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'travel_transit_proceed_review');
      if (!mounted) {
        return;
      }
      setState(() {
        _isBusy = false;
        _busyMessage = null;
      });
      SpliqoToast.error(
        context,
        'Could not proceed to review. Please try again.',
      );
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
        _scheduleLiveSync(immediate: true);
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
        _scheduleLiveSync(immediate: true);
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
        _scheduleLiveSync(immediate: true);
      }),
    );
  }

  void _removeBucket(String bucketKey) {
    setState(() {
      final removedIds = <String>{
        for (final t in _tickets)
          if (!t.isNamed && _ticketBucketKey(t) == bucketKey) t.localId,
      };
      _dirtyAssignmentLocalIds.removeAll(removedIds);
      _tickets = _tickets
          .where((t) => t.isNamed || _ticketBucketKey(t) != bucketKey)
          .toList();
    });
    _scheduleLiveSync(immediate: true);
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
      _dirtyAssignmentLocalIds.add(localId);
    });
    _scheduleLiveSync(immediate: true);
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
          _dirtyAssignmentLocalIds.add(updated[openIdx].localId);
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
          _dirtyAssignmentLocalIds.add(updated[ownedIdx].localId);
        }
      }
      _tickets = updated;
    });
    _scheduleLiveSync(immediate: true);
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
    _scheduleLiveSync(immediate: true);
  }

  void _removeTicketFromBucket(String bucketKey) {
    setState(() {
      var idx = _tickets.lastIndexWhere(
        (t) =>
            !t.isNamed &&
            _ticketBucketKey(t) == bucketKey &&
            t.assignedParticipantId == null,
      );
      if (idx < 0) {
        idx = _tickets.lastIndexWhere(
          (t) => !t.isNamed && _ticketBucketKey(t) == bucketKey,
        );
      }
      if (idx >= 0) {
        final removed = _tickets[idx];
        _dirtyAssignmentLocalIds.remove(removed.localId);
        final updated = List<DraftTravelTicket>.of(_tickets)..removeAt(idx);
        _tickets = updated;
      }
    });
    _scheduleLiveSync(immediate: true);
  }

  bool get _isCleanlySaved =>
      _sessionId != null &&
      _dirtyAssignmentLocalIds.isEmpty &&
      _lastSyncedDraftFingerprint == _computeDraftFingerprint() &&
      !_liveSyncInFlight &&
      !_liveSyncPending &&
      !(_liveSyncDebounceTimer?.isActive ?? false);

  _TravelDraftStatusState get _draftStatusState {
    if (_liveSyncInFlight || _isBusy) {
      return _TravelDraftStatusState.saving;
    }
    if (_syncError != null) {
      return _TravelDraftStatusState.error;
    }
    if (_isCleanlySaved) {
      return _TravelDraftStatusState.saved;
    }
    return _TravelDraftStatusState.unsaved;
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

    final draftStatus = _draftStatusState;
    return PopScope(
      canPop: !_isBusy && !_isDeleting,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
        child: Scaffold(
          backgroundColor: colors.canvas,
          appBar: SpliqoTabHeader(
            title: _isTrain ? 'Train' : 'Bus / Metro',
            subtitle: _isTrain
                ? 'E-tickets & platform tickets'
                : 'Scan & assign fare buckets',
            trailing: _TravelStatusPill(
              state: draftStatus,
              colors: colors,
              onRetry: draftStatus == _TravelDraftStatusState.error
                  ? () => _scheduleLiveSync(immediate: true)
                  : null,
            ),
          ),
          body: Stack(
            children: [
              Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: AppLayout.maxContentWidth,
                  ),
                  child: ListView(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.fromLTRB(
                      AppLayout.pageHorizontalPadding,
                      AppSpacing.md,
                      AppLayout.pageHorizontalPadding,
                      160,
                    ),
                    children: [
                      // Trip title field
                      TextField(
                        controller: _titleController,
                        maxLength: 80,
                        onChanged: (_) => _scheduleLiveSync(),
                        decoration: InputDecoration(
                          labelText: 'Trip Name',
                          hintText: _isTrain
                              ? 'e.g. Vande Bharat to Kochi'
                              : 'e.g. Evening Metro / KSRTC',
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
                      _buildPeopleRosterCard(
                        theme,
                        colors,
                        effectiveParticipants,
                      ),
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
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            color: colors.textSecondary,
                                          ),
                                    ),
                                    Switch.adaptive(
                                      value: _allowMultiPerPerson,
                                      activeTrackColor: colors.infoFg,
                                      onChanged: (v) => setState(
                                        () => _allowMultiPerPerson = v,
                                      ),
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
                        onFeeModeChanged: (m) {
                          setState(() => _feeMode = m);
                          _scheduleLiveSync(immediate: true);
                        },
                        flatFeesController: _flatFeesController,
                        pgChargesController: _pgChargesController,
                        gstController: _gstController,
                        discountController: _discountController,
                        onAmountChanged: () {
                          setState(() {});
                          _scheduleLiveSync();
                        },
                      ),
                    ],
                  ),
                ),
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
        ),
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
                onPressed: () => unawaited(_handleOpenQrInvite()),
                style: TextButton.styleFrom(
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                  minimumSize: const Size(44, 40),
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                    vertical: AppSpacing.xs,
                  ),
                  foregroundColor: colors.primaryFg,
                ),
                icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                label: const Text(AppStrings.travelQrInviteCTA),
              ),
              const SizedBox(width: 2),
              TextButton.icon(
                onPressed: _handleAddPeople,
                style: TextButton.styleFrom(
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                  minimumSize: const Size(44, 40),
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
                              : p.displayName),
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
            onPressed: _openAddManualTicketSheet,
            style: ElevatedButton.styleFrom(
              minimumSize: const Size(180, 48),
              backgroundColor: colors.actionInfoBg,
              foregroundColor: AppColors.white,
            ),
            icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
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
      onDelete: () {
        setState(() {
          _dirtyAssignmentLocalIds.remove(ticket.localId);
          _tickets = _tickets
              .where((x) => x.localId != ticket.localId)
              .toList();
        });
        _scheduleLiveSync(immediate: true);
      },
      onZeroFare: () {
        setState(() {
          _dirtyAssignmentLocalIds.remove(ticket.localId);
          _tickets = [
            for (final x in _tickets)
              x.localId == ticket.localId ? x.copyWith(farePaise: 0) : x,
          ];
        });
        _scheduleLiveSync(immediate: true);
      },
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

  Future<void> _confirmAndDeleteDraft() async {
    final colors = AppSemanticColors.of(context);
    final confirmed = await showSpliqoDialog<bool>(
      context: context,
      builder: (dialogContext) => SpliqoDialog(
        title: AppStrings.foodBillDeleteTitle,
        icon: Icons.delete_outline_rounded,
        iconColor: colors.errorFg,
        iconBgColor: colors.errorSoftBg,
        iconBorderColor: colors.errorBorder,
        content: Text(
          AppStrings.foodBillDeleteMessage,
          style: TextStyle(color: colors.textSecondary, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text(AppStrings.keepSplitCTA),
          ),
          FilledButton(
            key: const ValueKey('travel_confirm_delete_btn'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: colors.actionErrorBg,
              foregroundColor: AppColors.white,
            ),
            child: const Text(
              AppStrings.foodBillDeleteConfirmCTA,
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    _liveSyncDebounceTimer?.cancel();
    _realtimeDebounceTimer?.cancel();
    final sessionId = _sessionId;
    if (sessionId == null) {
      setState(() => _wasDeleted = true);
      Navigator.of(context).pop();
      return;
    }

    setState(() => _isDeleting = true);
    await _waitForLiveSync();
    if (!mounted) {
      return;
    }
    try {
      await ref.read(sessionRepositoryProvider).deleteSession(sessionId);
      if (!mounted) {
        return;
      }
      ref
        ..invalidate(hostDraftSessionsProvider)
        ..invalidate(activeSessionsProvider);
      setState(() {
        _wasDeleted = true;
        _isDeleting = false;
      });
      unawaited(HapticFeedbackService.impact());
      SpliqoToast.info(context, AppStrings.foodBillDeletedSnackbar);
      Navigator.of(context).pop();
    } on Failure catch (f) {
      if (!mounted) {
        return;
      }
      setState(() => _isDeleting = false);
      SpliqoToast.error(context, f.message);
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'travel_transit_delete_draft');
      if (!mounted) {
        return;
      }
      setState(() => _isDeleting = false);
      SpliqoToast.error(context, 'Could not delete draft. Please try again.');
    }
  }

  Widget _buildBottomDock(
    ThemeData theme,
    AppSemanticColors colors,
    TravelDraftCalculation calc,
  ) {
    final isDark = theme.brightness == Brightness.dark;
    final readyToFinalize =
        calc.isReconciled && _activeTicketCount > 0 && _allTicketsAssigned;
    final canDelete =
        _sessionId != null &&
        (_sessionStatus == SessionStatus.draft ||
            _sessionStatus == SessionStatus.active);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.border)),
        boxShadow: isDark ? null : AppShadows.floatingSurface,
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.md,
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
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _hasNamedTickets
                              ? Icons.badge_outlined
                              : Icons.confirmation_number_outlined,
                          size: 15,
                          color: readyToFinalize
                              ? colors.primaryFg
                              : colors.warningFg,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            '$_assignedTicketCount / $_activeTicketCount tickets assigned',
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: readyToFinalize
                                  ? colors.primaryFg
                                  : colors.warningFg,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  AnimatedPaiseCounter(
                    amountPaise: calc.totalPaise > 0 ? calc.totalPaise : 0,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w900,
                      color: colors.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm + 4),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: (readyToFinalize && !_isDeleting)
                          ? _handleReviewAndFinalize
                          : null,
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size.fromHeight(50),
                        backgroundColor: readyToFinalize
                            ? colors.actionPrimaryBg
                            : colors.actionInfoBg,
                        foregroundColor: AppColors.white,
                        disabledBackgroundColor: colors.actionDisabledBg,
                        disabledForegroundColor: colors.actionDisabledFg,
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
                  ),
                  if (canDelete) ...[
                    const SizedBox(width: AppSpacing.sm + 2),
                    Semantics(
                      button: true,
                      label: AppStrings.foodBillDeleteTooltip,
                      child: Tooltip(
                        message: AppStrings.foodBillDeleteTooltip,
                        child: Material(
                          color: colors.actionErrorBg,
                          shape: const CircleBorder(),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            key: const ValueKey('travel_delete_draft_btn'),
                            onTap: _isDeleting
                                ? null
                                : () => unawaited(_confirmAndDeleteDraft()),
                            child: SizedBox(
                              width: 50,
                              height: 50,
                              child: Center(
                                child: _isDeleting
                                    ? const SpliqoProgressIndicator.compact(
                                        size: 18,
                                        color: AppColors.white,
                                      )
                                    : const Icon(
                                        Icons.delete_outline_rounded,
                                        color: AppColors.white,
                                        size: 22,
                                      ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TravelStatusPill extends StatelessWidget {
  const new({required this.state, required this.colors, this.onRetry});

  final _TravelDraftStatusState state;
  final AppSemanticColors colors;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (bg, fg, icon, label) = switch (state) {
      _TravelDraftStatusState.saving => (
        colors.primarySoftBg,
        colors.primaryFg,
        Icons.sync_rounded,
        AppStrings.foodBillSavingPill,
      ),
      _TravelDraftStatusState.error => (
        colors.errorSoftBg,
        colors.errorFg,
        Icons.error_outline_rounded,
        AppStrings.foodBillSaveFailedPill,
      ),
      _TravelDraftStatusState.saved => (
        colors.successBadgeBg,
        colors.successFg,
        Icons.cloud_done_rounded,
        AppStrings.foodBillDraftSavedPill,
      ),
      _TravelDraftStatusState.unsaved => (
        colors.neutralBadgeBg,
        colors.neutralBadgeFg,
        Icons.edit_rounded,
        AppStrings.foodBillUnsavedPill,
      ),
    };

    final pill = Container(
      key: ValueKey('travel_status_pill_${state.name}'),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xxs,
      ),
      decoration: BoxDecoration(color: bg, borderRadius: AppRadius.roundedFull),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fg),
          const SizedBox(width: AppSpacing.xs),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: fg,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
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
        // Retain already-assigned tickets first when lowering bucket quantity.
        final prioritized = <DraftTravelTicket>[
          ...existingBucket.tickets.where(
            (t) => t.assignedParticipantId != null,
          ),
          ...existingBucket.tickets.where(
            (t) => t.assignedParticipantId == null,
          ),
        ];
        final updated = <DraftTravelTicket>[];
        for (var i = 0; i < _qty; i++) {
          if (i < prioritized.length) {
            final prev = prioritized[i];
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

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.md + 4,
          AppSpacing.lg,
          AppSpacing.lg + bottomInset,
        ),
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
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
                      icon: const Icon(
                        Icons.document_scanner_rounded,
                        size: 17,
                      ),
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
                  decoration: InputDecoration(
                    labelText: 'Passenger name (optional)',
                    hintText: 'Leave blank for platform / counter ticket',
                    prefixIcon: Icon(
                      Icons.person_outline_rounded,
                      size: 18,
                      color: colors.infoFg,
                    ),
                    prefixIconConstraints: const BoxConstraints(
                      minWidth: 38,
                      minHeight: 38,
                    ),
                    isDense: true,
                    border: const OutlineInputBorder(
                      borderRadius: AppRadius.roundedMd,
                    ),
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
                      decoration: InputDecoration(
                        labelText: 'Boarding',
                        hintText: 'From',
                        prefixIcon: Icon(
                          Icons.trip_origin_rounded,
                          size: 18,
                          color: colors.primaryFg,
                        ),
                        prefixIconConstraints: const BoxConstraints(
                          minWidth: 38,
                          minHeight: 38,
                        ),
                        isDense: true,
                        border: const OutlineInputBorder(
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
                      decoration: InputDecoration(
                        labelText: 'Destination',
                        hintText: 'To',
                        prefixIcon: Icon(
                          Icons.location_on_outlined,
                          size: 18,
                          color: colors.secondaryFg,
                        ),
                        prefixIconConstraints: const BoxConstraints(
                          minWidth: 38,
                          minHeight: 38,
                        ),
                        isDense: true,
                        border: const OutlineInputBorder(
                          borderRadius: AppRadius.roundedMd,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm + 4),
              AmountCalculatorField(
                controller: _fareCtrl,
                calculatorTitle: 'Fare per ticket',
                calculatorIcon: Icons.currency_rupee_rounded,
                calculatorIconColor: colors.primaryFg,
                allowZero: false,
                allowEmpty: false,
                decoration: InputDecoration(
                  labelText: 'Fare per ticket',
                  prefixIcon: Icon(
                    Icons.currency_rupee_rounded,
                    size: 18,
                    color: colors.primaryFg,
                  ),
                  prefixIconConstraints: const BoxConstraints(
                    minWidth: 38,
                    minHeight: 38,
                  ),
                  prefixText: '₹ ',
                  isDense: true,
                  border: const OutlineInputBorder(
                    borderRadius: AppRadius.roundedMd,
                  ),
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
                    color: colors.surfaceVariant,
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
                  backgroundColor: AppColors.oceanBlue,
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
      ),
    );
  }
}
