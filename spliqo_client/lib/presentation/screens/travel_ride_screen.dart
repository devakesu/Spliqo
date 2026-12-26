import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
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
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/core/utils/paise_parser.dart';
import 'package:spliqo/core/utils/spliqo_invite_link.dart';
import 'package:spliqo/data/datasources/supabase_client_provider.dart';
import 'package:spliqo/data/repositories/session_repository.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/travel_ride_models.dart';
import 'package:spliqo/domain/travel/ride_segment_calculator.dart';
import 'package:spliqo/presentation/screens/host_review_screen.dart';
import 'package:spliqo/presentation/widgets/amount_calculator_field.dart';
import 'package:spliqo/presentation/widgets/animated_paise_counter.dart';
import 'package:spliqo/presentation/widgets/contact_picker_sheet.dart';
import 'package:spliqo/presentation/widgets/invite_share_sheet.dart';
import 'package:spliqo/presentation/widgets/spliqo_dialog.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/presentation/widgets/spliqo_tab_header.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';
import 'package:spliqo/presentation/widgets/travel/ride_rider_row.dart';
import 'package:spliqo/presentation/widgets/travel/ride_stop_route_card.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/session_providers.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

enum _RideDraftStatus { unsaved, saving, saved, error }

/// Phase 2 Travel Ride host screen for **Auto / Taxi / Self-Drive Fuel** splits
/// using the exact integer-paise **Shared Segment Method**.
class TravelRideScreen extends ConsumerStatefulWidget {
  const new({
    required this.args,
    this.contactService = const DeviceContactPickerService(),
    super.key,
  });

  final TravelRideRouteArgs args;
  final ContactPickerService contactService;

  @override
  ConsumerState<TravelRideScreen> createState() => _TravelRideScreenState();
}

class _TravelRideScreenState extends ConsumerState<TravelRideScreen>
    with WidgetsBindingObserver {
  static const Uuid _uuid = Uuid();
  static const String _localHostTempId = '__local_ride_host__';

  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _baseFareController = TextEditingController();
  final TextEditingController _fuelController = TextEditingController();
  final TextEditingController _tollsController = TextEditingController();
  final TextEditingController _otherController = TextEditingController();
  final TextEditingController _taxController = TextEditingController();
  final TextEditingController _discountController = TextEditingController();

  late RideVehicleType _vehicleType;
  RideDistanceMode _distanceMode = RideDistanceMode.autoRoute;
  int _roundOffPaise = 0;
  bool _showExtraTaxes = false;
  bool _isBusy = false;
  bool _isDeleting = false;
  bool _wasDeleted = false;
  bool _isFetchingRoute = false;
  bool _routeDegraded = false;
  String? _busyMessage;

  String? _sessionId;
  SessionStatus _sessionStatus = SessionStatus.draft;
  SessionInviteModel? _cachedInvite;
  bool _isPrewarmingInvite = false;
  List<BillItemModel> _serverLegItems = const <BillItemModel>[];

  List<DraftRideStop> _stops = <DraftRideStop>[];
  List<ParticipantModel> _participants = const <ParticipantModel>[];
  Map<String, DraftRiderSegment> _segments = <String, DraftRiderSegment>{};
  final Set<String> _dirtyRiderIds = <String>{};
  final Set<String> _explicitlyLockedRiderIds = <String>{};
  bool _userEditedTitle = false;

  Timer? _liveSyncDebounce;
  Timer? _realtimeDebounce;
  bool _liveSyncInFlight = false;
  bool _liveSyncPending = false;
  String? _syncError;
  String? _lastSyncedDraftFingerprint;
  Future<void>? _activeSyncFuture;

  int _claimsFetchSeq = 0;
  int _latestAppliedClaimsSeq = 0;
  bool _claimsFetchInFlight = false;
  bool _claimsResyncNeeded = false;
  int _routeFetchSeq = 0;
  String? _titleError;

  SupabaseClient? _supabaseClient;
  RealtimeChannel? _realtimeChannel;
  String? _subscribedSessionId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _vehicleType =
        widget.args.initialSession?.rideDetails?.vehicleType ??
        widget.args.initialVehicleType ??
        RideVehicleType.auto;

    if (widget.args.initialSession != null) {
      _hydrateFromSession(widget.args.initialSession!);
    } else {
      _stops = <DraftRideStop>[
        DraftRideStop(localId: _uuid.v4(), label: ''),
        DraftRideStop(localId: _uuid.v4(), label: ''),
      ];
      _ensureLocalHostParticipant();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _supabaseClient ??= ref.read(supabaseClientProvider);
    if (_sessionId != null && _subscribedSessionId != _sessionId) {
      _subscribeRealtime(_sessionId!);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _liveSyncDebounce?.cancel();
    _realtimeDebounce?.cancel();
    if (_realtimeChannel != null && _supabaseClient != null) {
      unawaited(_supabaseClient!.removeChannel(_realtimeChannel!));
    }
    _titleController.dispose();
    _baseFareController.dispose();
    _fuelController.dispose();
    _tollsController.dispose();
    _otherController.dispose();
    _taxController.dispose();
    _discountController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _sessionId != null) {
      unawaited(_refreshParticipantsAndClaims());
    }
  }

  void _ensureLocalHostParticipant() {
    if (_participants.isNotEmpty) {
      return;
    }
    final user = ref.read(authNotifierProvider).user;
    final hostName = (user?.displayName.trim().isNotEmpty ?? false)
        ? user!.displayName.trim()
        : 'You';
    final localHost = ParticipantModel(
      id: _localHostTempId,
      sessionId: _sessionId ?? '',
      userId: user?.id,
      role: ParticipantRole.host,
      displayName: hostName,
      sessionCategory: SessionCategory.travelRide,
    );
    _participants = <ParticipantModel>[localHost];
    _segments = <String, DraftRiderSegment>{
      _localHostTempId: DraftRiderSegment(
        participantId: _localHostTempId,
        isFullRide: true,
        boardStopIndex: 0,
        dropStopIndex: (_stops.length - 1).clamp(1, maxRideStops),
      ),
    };
  }

  void _hydrateFromSession(SessionModel session) {
    _sessionId = session.id;
    _sessionStatus = session.status;
    _roundOffPaise = session.roundOffPaise;
    _titleController.text = session.title;
    _userEditedTitle = true;
    _serverLegItems =
        session.items.where((i) => i.itemKind == BillItemKind.leg).toList()
          ..sort((a, b) => a.position.compareTo(b.position));

    final rd = session.rideDetails;
    if (rd != null) {
      _vehicleType = rd.vehicleType;
      _distanceMode = rd.distanceMode;
      _baseFareController.text = rd.baseFarePaise > 0
          ? PaiseParser.formatEditablePaise(rd.baseFarePaise)
          : '';
      _fuelController.text = rd.fuelPaise > 0
          ? PaiseParser.formatEditablePaise(rd.fuelPaise)
          : '';
      _tollsController.text = rd.tollsPaise > 0
          ? PaiseParser.formatEditablePaise(rd.tollsPaise)
          : '';
      _otherController.text = rd.otherChargesPaise > 0
          ? PaiseParser.formatEditablePaise(rd.otherChargesPaise)
          : '';
      _stops = rd.stops
          .map(
            (s) => DraftRideStop(
              localId: s.id ?? _uuid.v4(),
              label: s.label,
              latitudeE6: s.latitudeE6,
              longitudeE6: s.longitudeE6,
              distanceFromPrevMeters: s.distanceFromPrevMeters,
              distanceSource: s.distanceSource,
            ),
          )
          .toList();
    }
    if (_stops.length < 2) {
      _stops = <DraftRideStop>[
        DraftRideStop(localId: _uuid.v4(), label: ''),
        DraftRideStop(localId: _uuid.v4(), label: ''),
      ];
    }
    if (session.taxPaise > 0) {
      _taxController.text = PaiseParser.formatEditablePaise(session.taxPaise);
      _showExtraTaxes = true;
    }
    if (session.discountPaise > 0) {
      _discountController.text = PaiseParser.formatEditablePaise(
        session.discountPaise,
      );
      _showExtraTaxes = true;
    }

    _lastSyncedDraftFingerprint = _currentDraftFingerprint();
    unawaited(_refreshParticipantsAndClaims());
    unawaited(_prewarmInvite());
  }

  int _parsePaise(TextEditingController ctrl) {
    return PaiseParser.parseRupeesToPaise(ctrl.text, allowZero: true) ?? 0;
  }

  int get _baseFarePaise => _parsePaise(_baseFareController);
  int get _fuelPaise => _parsePaise(_fuelController);
  int get _tollsPaise => _parsePaise(_tollsController);
  int get _otherPaise => _parsePaise(_otherController);
  int get _taxPaise => _parsePaise(_taxController);
  int get _discountPaise => _parsePaise(_discountController);

  String get _effectiveTitle {
    final typed = _titleController.text.trim();
    return typed.length > 80 ? typed.substring(0, 80) : typed;
  }

  bool get _hasValidTitle => _effectiveTitle.isNotEmpty;

  bool _validateTripName({bool showToast = false}) {
    if (_hasValidTitle) {
      if (_titleError != null) {
        setState(() => _titleError = null);
      }
      return true;
    }
    setState(() => _titleError = 'Enter a ride name.');
    if (showToast) {
      SpliqoToast.info(context, 'Enter a ride name first.');
    }
    return false;
  }

  void _maybeAutoFillTripName() {
    if (_userEditedTitle) {
      return;
    }
    final first = _stops.isNotEmpty ? _stops.first.label.trim() : '';
    final last = _stops.length >= 2 ? _stops.last.label.trim() : '';
    if (first.isEmpty || last.isEmpty) {
      return;
    }
    var autoTitle = '$first → $last';
    if (autoTitle.length > 80) {
      autoTitle = autoTitle.substring(0, 80);
    }
    if (_titleController.text != autoTitle) {
      _titleController.value = TextEditingValue(
        text: autoTitle,
        selection: TextSelection.collapsed(offset: autoTitle.length),
      );
      _titleError = null;
    }
  }

  bool get _hasValidStopLabels =>
      _stops.length >= 2 && _stops.every((s) => s.label.trim().isNotEmpty);

  RideDraftCalculation? _tryCalculate({bool requireTitle = false}) {
    if (requireTitle && !_hasValidTitle) {
      return null;
    }
    if (!_hasValidStopLabels) {
      return null;
    }
    // C9: Preserve real 2-stop OSRM/manual distance; only fall back to
    // equalLegs when the 2-stop leg has no positive distance yet.
    final effectiveMode =
        _stops.length == 2 &&
            (_stops[1].distanceFromPrevMeters == null ||
                _stops[1].distanceFromPrevMeters! <= 0)
        ? RideDistanceMode.equalLegs
        : _distanceMode;
    try {
      return RideSegmentCalculator.calculate(
        vehicleType: _vehicleType,
        stops: _stops,
        distanceMode: effectiveMode,
        baseFarePaise: _baseFarePaise,
        fuelPaise: _fuelPaise,
        tollsPaise: _tollsPaise,
        otherChargesPaise: _otherPaise,
        taxPaise: _taxPaise,
        discountPaise: _discountPaise,
        roundOffPaise: _roundOffPaise,
      );
      // RideSegmentCalculator throws ArgumentError for incomplete draft states while typing.
      // ignore: avoid_catching_errors
    } on ArgumentError {
      return null;
    }
  }

  String _currentDraftFingerprint() {
    final stopSig = _stops
        .map(
          (s) =>
              '${s.label.trim()}|${s.latitudeE6}|${s.longitudeE6}|'
              '${s.distanceFromPrevMeters}|${s.distanceSource?.name}',
        )
        .join(';');
    return '$_effectiveTitle|${_vehicleType.name}|${_distanceMode.name}|'
        '$_baseFarePaise|$_fuelPaise|$_tollsPaise|$_otherPaise|'
        '$_taxPaise|$_discountPaise|$_roundOffPaise|$stopSig';
  }

  _RideDraftStatus get _draftStatus {
    if (_liveSyncInFlight || _liveSyncPending) {
      return _RideDraftStatus.saving;
    }
    if (_syncError != null) {
      return _RideDraftStatus.error;
    }
    if (_sessionId != null &&
        _dirtyRiderIds.isEmpty &&
        _lastSyncedDraftFingerprint == _currentDraftFingerprint()) {
      return _RideDraftStatus.saved;
    }
    return _RideDraftStatus.unsaved;
  }

  void _scheduleLiveSync() {
    if (_wasDeleted || _isDeleting) {
      return;
    }
    final calc = _tryCalculate(requireTitle: true);
    if (calc == null) {
      return;
    }
    _liveSyncDebounce?.cancel();
    _liveSyncDebounce = Timer(const Duration(milliseconds: 550), () {
      if (!mounted || _wasDeleted || _isDeleting) {
        return;
      }
      _enqueueLiveSync();
    });
  }

  void _enqueueLiveSync() {
    if (_liveSyncInFlight) {
      _liveSyncPending = true;
      return;
    }
    final future = _drainLiveSyncQueue();
    _activeSyncFuture = future;
    unawaited(future);
  }

  Future<void> _waitForLiveSync() async {
    _liveSyncDebounce?.cancel();
    while (_liveSyncInFlight || _liveSyncPending) {
      final active = _activeSyncFuture;
      if (active != null) {
        await active;
      } else {
        break;
      }
    }
  }

  Future<void> _drainLiveSyncQueue() async {
    if (_liveSyncInFlight || _wasDeleted || _isDeleting) {
      return;
    }
    _liveSyncInFlight = true;
    if (mounted) {
      setState(() => _syncError = null);
    }

    try {
      do {
        _liveSyncPending = false;
        await _syncOnce();
      } while (_liveSyncPending && mounted && !_wasDeleted && !_isDeleting);
    } on Object catch (e) {
      if (mounted) {
        setState(() => _syncError = e.toString());
      }
    } finally {
      _liveSyncInFlight = false;
      if (mounted) {
        setState(() {});
      }
    }
  }

  Future<void> _syncOnce() async {
    final calc = _tryCalculate(requireTitle: true);
    if (calc == null) {
      return;
    }
    final repo = ref.read(sessionRepositoryProvider);
    final fp = _currentDraftFingerprint();

    if (_sessionId == null) {
      final user = ref.read(authNotifierProvider).user;
      final hostName = (user?.displayName.trim().isNotEmpty ?? false)
          ? user!.displayName.trim()
          : 'Host';
      final created = await repo.createDraftSession({
        'title': _effectiveTitle,
        'category': SessionCategory.travelRide.toApiString(),
        if (widget.args.eventId != null && widget.args.eventId!.isNotEmpty)
          'event_id': widget.args.eventId,
        'subtotal_paise': calc.subtotalPaise,
        'tax_paise': calc.taxPaise,
        'service_charge_paise': calc.serviceChargePaise,
        'discount_paise': calc.discountPaise,
        'round_off_paise': calc.roundOffPaise,
        'total_paise': calc.totalPaise,
        'host_display_name': hostName,
        'bill_metadata': <String, String>{
          'vehicle_type': _vehicleType.toApiString(),
        },
        'items': calc.billItems,
        'ride_details': calc.rideDetailsJson,
      }, idempotencyKey: _uuid.v4());
      if (_wasDeleted || _isDeleting || !mounted) {
        return;
      }
      _sessionId = created.id;
      _sessionStatus = created.status;
      _serverLegItems =
          created.items.where((i) => i.itemKind == BillItemKind.leg).toList()
            ..sort((a, b) => a.position.compareTo(b.position));
      _lastSyncedDraftFingerprint = fp;
      ref.invalidate(hostDraftSessionsProvider);
      if (mounted) {
        _subscribeRealtime(created.id);
      }
      final loadedParticipants = await repo.fetchParticipants(created.id);
      final oldLocalSeg = _segments[_localHostTempId];
      _participants = loadedParticipants;
      final serverHost = loadedParticipants
          .cast<ParticipantModel?>()
          .firstWhere(
            (p) => p?.role == ParticipantRole.host,
            orElse: () => null,
          );
      if (serverHost != null) {
        _segments.remove(_localHostTempId);
        _segments[serverHost.id] = oldLocalSeg != null
            ? DraftRiderSegment(
                participantId: serverHost.id,
                isFullRide: oldLocalSeg.isFullRide,
                boardStopIndex: oldLocalSeg.boardStopIndex,
                dropStopIndex: oldLocalSeg.dropStopIndex,
                hasAnyClaim: oldLocalSeg.hasAnyClaim,
                hasHostAssignedClaim: oldLocalSeg.hasHostAssignedClaim,
              )
            : DraftRiderSegment(
                participantId: serverHost.id,
                isFullRide: true,
                boardStopIndex: 0,
                dropStopIndex: _serverLegItems.length,
              );
        _dirtyRiderIds.add(serverHost.id);
      }
      await _pushDirtyRiderAssignments(repo);
      unawaited(_prewarmInvite());
      return;
    }

    if (_lastSyncedDraftFingerprint != fp) {
      final updated = await repo.updateDraftSession(_sessionId!, {
        'title': _effectiveTitle,
        'subtotal_paise': calc.subtotalPaise,
        'tax_paise': calc.taxPaise,
        'service_charge_paise': calc.serviceChargePaise,
        'discount_paise': calc.discountPaise,
        'round_off_paise': calc.roundOffPaise,
        'total_paise': calc.totalPaise,
        'bill_metadata': <String, String>{
          'vehicle_type': _vehicleType.toApiString(),
        },
        'items': calc.billItems,
        'ride_details': calc.rideDetailsJson,
      }, idempotencyKey: _uuid.v4());
      _serverLegItems =
          updated.items.where((i) => i.itemKind == BillItemKind.leg).toList()
            ..sort((a, b) => a.position.compareTo(b.position));
      _lastSyncedDraftFingerprint = fp;
      // Re-push segments for any rider whose cover range may need new leg IDs.
      for (final p in _participants) {
        if (_segments[p.id]?.isFullRide ?? false) {
          _dirtyRiderIds.add(p.id);
        }
      }
    }

    await _pushDirtyRiderAssignments(repo);
  }

  Future<void> _pushDirtyRiderAssignments(SessionRepository repo) async {
    if (_sessionId == null ||
        _serverLegItems.isEmpty ||
        _dirtyRiderIds.isEmpty) {
      return;
    }
    final legCount = _serverLegItems.length;
    final dirtyCopy = Set<String>.from(_dirtyRiderIds);
    final currentClaims = await repo.fetchClaims(_sessionId!);
    final assignments = <Map<String, dynamic>>[];

    for (var i = 0; i < legCount; i++) {
      final item = _serverLegItems[i];
      final currentSet = currentClaims
          .where((c) => c.itemId == item.id)
          .map((c) => c.participantId)
          .toSet();
      for (final pid in dirtyCopy) {
        if (pid == _localHostTempId) {
          continue;
        }
        final seg = _segments[pid];
        final shouldCover =
            seg != null &&
            (seg.isFullRide || seg.hasAnyClaim) &&
            seg.coveredLegIndices(legCount).contains(i);
        if (shouldCover) {
          currentSet.add(pid);
        } else {
          currentSet.remove(pid);
        }
      }
      assignments.add({
        'item_id': item.id,
        'participant_ids': currentSet.toList(),
      });
    }

    final lockedCopy = dirtyCopy
        .where(_explicitlyLockedRiderIds.contains)
        .toList();
    await repo.updateTicketAssignments(
      sessionId: _sessionId!,
      assignments: assignments,
      syncSharedFees: false,
      lockedParticipantIds: lockedCopy,
    );
    _dirtyRiderIds.removeAll(dirtyCopy);
    _explicitlyLockedRiderIds.removeAll(lockedCopy);
  }

  void _subscribeRealtime(String sessionId) {
    final client = _supabaseClient;
    if (client == null) {
      return;
    }
    if (_realtimeChannel != null) {
      unawaited(client.removeChannel(_realtimeChannel!));
      _realtimeChannel = null;
    }
    _subscribedSessionId = sessionId;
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

    try {
      _realtimeChannel = client
          .channel('ride_host_$sessionId')
          .onPostgresChanges(
            event: PostgresChangeEvent.update,
            schema: 'public',
            table: 'sessions',
            filter: sessionIdFilter,
            callback: (_) => _onRealtimeHint(),
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.insert,
            schema: 'public',
            table: 'session_participants',
            filter: sessionFilter,
            callback: (_) => _onRealtimeHint(),
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.update,
            schema: 'public',
            table: 'session_participants',
            filter: sessionFilter,
            callback: (_) => _onRealtimeHint(),
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.delete,
            schema: 'public',
            table: 'session_participants',
            callback: (_) => _onRealtimeHint(),
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.insert,
            schema: 'public',
            table: 'item_claims',
            filter: sessionFilter,
            callback: (_) => _onRealtimeHint(),
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.update,
            schema: 'public',
            table: 'item_claims',
            filter: sessionFilter,
            callback: (_) => _onRealtimeHint(),
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.delete,
            schema: 'public',
            table: 'item_claims',
            callback: (_) => _onRealtimeHint(),
          )
          .subscribe();
    } on Object {
      // Realtime unavailable or mocked in tests.
    }
  }

  void _onRealtimeHint() {
    _realtimeDebounce?.cancel();
    _realtimeDebounce = Timer(const Duration(milliseconds: 180), () {
      if (mounted && _sessionId != null) {
        unawaited(_refreshParticipantsAndClaims());
      }
    });
  }

  Future<void> _refreshParticipantsAndClaims() async {
    final sid = _sessionId;
    if (sid == null) {
      return;
    }
    if (_claimsFetchInFlight) {
      _claimsResyncNeeded = true;
      return;
    }
    _claimsFetchInFlight = true;
    final seq = ++_claimsFetchSeq;

    try {
      final repo = ref.read(sessionRepositoryProvider);
      final results = await Future.wait<Object>([
        repo.fetchSession(sid),
        repo.fetchParticipants(sid),
        repo.fetchClaims(sid),
      ]);
      if (!mounted || seq < _latestAppliedClaimsSeq) {
        return;
      }
      _latestAppliedClaimsSeq = seq;
      final refreshedSession = results[0] as SessionModel;
      final participants = results[1] as List<ParticipantModel>;
      final claims = results[2] as List<ClaimModel>;
      final derived = RideSegmentCalculator.deriveRiderSegments(
        orderedLegItems: _serverLegItems,
        claims: claims,
        participants: participants,
      );

      setState(() {
        _sessionStatus = refreshedSession.status;
        _participants = participants;
        final nextSegs = <String, DraftRiderSegment>{};
        for (final p in participants) {
          if (_dirtyRiderIds.contains(p.id) && _segments.containsKey(p.id)) {
            nextSegs[p.id] = _segments[p.id]!;
          } else {
            nextSegs[p.id] = derived[p.id]!;
          }
        }
        _segments = nextSegs;
      });
    } on Object {
      // Non-fatal: keep existing UI state until next sync.
    } finally {
      _claimsFetchInFlight = false;
      if (_claimsResyncNeeded && mounted) {
        _claimsResyncNeeded = false;
        unawaited(_refreshParticipantsAndClaims());
      }
    }
  }

  Future<void> _prewarmInvite() async {
    if (_sessionId == null ||
        _sessionStatus != SessionStatus.active ||
        _cachedInvite != null ||
        _isPrewarmingInvite) {
      return;
    }
    _isPrewarmingInvite = true;
    try {
      final invite = await ref
          .read(sessionRepositoryProvider)
          .createInvite(_sessionId!, idempotencyKey: _uuid.v4());
      if (mounted) {
        _cachedInvite = invite;
      }
    } on Object {
      // Retry when user opens QR sheet.
    } finally {
      _isPrewarmingInvite = false;
    }
  }

  Future<void> _fetchOsrmDistances() async {
    if (_stops.length < 2 || !_stops.every((s) => s.hasCoordinates)) {
      return;
    }
    final seq = ++_routeFetchSeq;
    setState(() {
      _isFetchingRoute = true;
      _routeDegraded = false;
    });
    final coords = _stops
        .map(
          (s) => (lat: s.latitudeE6! / 1000000, lon: s.longitudeE6! / 1000000),
        )
        .toList();
    final res = await ref
        .read(sessionRepositoryProvider)
        .fetchRouteDistances(coords);
    if (!mounted || seq != _routeFetchSeq) {
      return;
    }
    if (res.degraded ||
        res.legDistancesMeters == null ||
        res.legDistancesMeters!.length != _stops.length - 1) {
      setState(() {
        _isFetchingRoute = false;
        _routeDegraded = true;
      });
      return;
    }

    setState(() {
      _isFetchingRoute = false;
      _routeDegraded = false;
      final updated = <DraftRideStop>[
        _stops.first.copyWith(
          distanceFromPrevMeters: null,
          distanceSource: null,
        ),
      ];
      for (var i = 1; i < _stops.length; i++) {
        updated.add(
          _stops[i].copyWith(
            distanceFromPrevMeters: res.legDistancesMeters![i - 1],
            distanceSource: RideDistanceSource.osrm,
          ),
        );
      }
      _stops = updated;
    });
    _scheduleLiveSync();
  }

  void _clearAutoRouteDistancesOnIndices(
    List<DraftRideStop> list,
    Iterable<int> indices,
  ) {
    if (_distanceMode != RideDistanceMode.autoRoute) {
      return;
    }
    for (final idx in indices) {
      if (idx >= 0 && idx < list.length) {
        list[idx] = list[idx].copyWith(
          distanceFromPrevMeters: null,
          distanceSource: null,
        );
      }
    }
  }

  void _triggerAutoRouteOrSync() {
    if (_distanceMode == RideDistanceMode.autoRoute &&
        _stops.length >= 2 &&
        _stops.every((s) => s.hasCoordinates)) {
      unawaited(_fetchOsrmDistances());
    } else {
      // Invalidate any in-flight route response targeting an outdated stop list.
      _routeFetchSeq++;
      setState(() {
        _isFetchingRoute = false;
        _routeDegraded = false;
      });
      _scheduleLiveSync();
    }
  }

  void _handleStopLabelChanged(int index, String label) {
    setState(() {
      final copy = List<DraftRideStop>.from(_stops);
      copy[index] = copy[index].copyWith(
        label: label,
        latitudeE6: null,
        longitudeE6: null,
      );
      _clearAutoRouteDistancesOnIndices(copy, [index, index + 1]);
      _stops = copy;
      _maybeAutoFillTripName();
    });
    _routeFetchSeq++;
    _scheduleLiveSync();
  }

  void _handleStopSuggestionSelected(
    int index,
    PlaceSuggestionModel suggestion,
  ) {
    setState(() {
      final copy = List<DraftRideStop>.from(_stops);
      copy[index] = copy[index].copyWith(
        label: suggestion.label,
        latitudeE6: suggestion.latitudeE6,
        longitudeE6: suggestion.longitudeE6,
      );
      _clearAutoRouteDistancesOnIndices(copy, [index, index + 1]);
      _stops = copy;
      _maybeAutoFillTripName();
    });
    _triggerAutoRouteOrSync();
  }

  void _handleAddStop() {
    if (_stops.length >= maxRideStops) {
      return;
    }
    unawaited(HapticFeedbackService.selection());
    setState(() {
      final insertAt = _stops.length - 1;
      final copy = <DraftRideStop>[
        ..._stops.sublist(0, insertAt),
        DraftRideStop(localId: _uuid.v4(), label: ''),
        _stops.last,
      ];
      _clearAutoRouteDistancesOnIndices(copy, [insertAt, insertAt + 1]);
      _stops = copy;
      final maxIdx = _stops.length - 1;
      _segments = {
        for (final e in _segments.entries)
          e.key: e.value.isFullRide
              ? e.value.copyWith(boardStopIndex: 0, dropStopIndex: maxIdx)
              : e.value,
      };
      _dirtyRiderIds.addAll(
        _segments.entries.where((e) => e.value.isFullRide).map((e) => e.key),
      );
      _isFetchingRoute = false;
      _routeDegraded = false;
    });
    _routeFetchSeq++;
    _scheduleLiveSync();
  }

  void _handleRemoveStop(int index) {
    if (_stops.length <= 2) {
      return;
    }
    setState(() {
      final copy = List<DraftRideStop>.from(_stops)..removeAt(index);
      copy[0] = copy[0].copyWith(
        distanceFromPrevMeters: null,
        distanceSource: null,
      );
      if (index > 0 && index < copy.length) {
        copy[index] = copy[index].copyWith(
          distanceFromPrevMeters: null,
          distanceSource: null,
        );
      }
      _stops = copy;
      final maxIdx = _stops.length - 1;
      _segments = {
        for (final e in _segments.entries)
          e.key: e.value.isFullRide
              ? e.value.copyWith(boardStopIndex: 0, dropStopIndex: maxIdx)
              : e.value.copyWith(
                  boardStopIndex: e.value.boardStopIndex.clamp(0, maxIdx - 1),
                  dropStopIndex: e.value.dropStopIndex.clamp(1, maxIdx),
                ),
      };
      _dirtyRiderIds.addAll(_segments.keys);
    });
    _triggerAutoRouteOrSync();
  }

  void _handleMoveStop(int from, int to) {
    if (to < 0 || to >= _stops.length) {
      return;
    }
    setState(() {
      final copy = List<DraftRideStop>.from(_stops);
      final moved = copy.removeAt(from);
      copy.insert(to, moved);
      copy[0] = copy[0].copyWith(
        distanceFromPrevMeters: null,
        distanceSource: null,
      );
      _clearAutoRouteDistancesOnIndices(copy, [
        for (var i = 1; i < copy.length; i++) i,
      ]);
      _stops = copy;
      _maybeAutoFillTripName();
      final maxIdx = _stops.length - 1;
      _segments = {
        for (final e in _segments.entries)
          e.key: e.value.isFullRide
              ? e.value.copyWith(boardStopIndex: 0, dropStopIndex: maxIdx)
              : e.value,
      };
      _dirtyRiderIds.addAll(_segments.keys);
    });
    _triggerAutoRouteOrSync();
  }

  void _handleDistanceModeChanged(RideDistanceMode mode) {
    unawaited(HapticFeedbackService.selection());
    setState(() {
      _distanceMode = mode;
      _routeDegraded = false;
      if (mode == RideDistanceMode.autoRoute &&
          !_stops.every((s) => s.hasCoordinates)) {
        _stops = [
          for (final s in _stops)
            s.copyWith(distanceFromPrevMeters: null, distanceSource: null),
        ];
      }
    });
    _triggerAutoRouteOrSync();
  }

  void _handleLegDistanceChanged(int legIndex, int meters) {
    setState(() {
      final stopIdx = legIndex + 1;
      _distanceMode = RideDistanceMode.manual;
      _stops = [
        for (var i = 0; i < _stops.length; i++)
          if (i == stopIdx)
            _stops[i].copyWith(
              distanceFromPrevMeters: meters,
              distanceSource: RideDistanceSource.manual,
            )
          else
            _stops[i],
      ];
    });
    _scheduleLiveSync();
  }

  Future<void> _ensureServerSessionReady({
    bool activate = false,
    String? busyLabel,
  }) async {
    if (_isBusy || _isDeleting || !_validateTripName(showToast: true)) {
      return;
    }
    if (_sessionId == null) {
      final calc = _tryCalculate(requireTitle: true);
      if (calc == null) {
        SpliqoToast.info(
          context,
          'Enter pickup, destination, leg distances (if 3+ stops), and a fare first.',
        );
        return;
      }
    }

    final needsSync =
        _sessionId == null ||
        _liveSyncInFlight ||
        _liveSyncPending ||
        _lastSyncedDraftFingerprint != _currentDraftFingerprint() ||
        _dirtyRiderIds.isNotEmpty;
    final needsActivate =
        activate &&
        (_sessionId == null || _sessionStatus == SessionStatus.draft);
    if (!needsSync && !needsActivate) {
      return;
    }

    setState(() {
      _isBusy = true;
      _busyMessage =
          busyLabel ?? (_sessionId == null ? 'Saving ride…' : 'Syncing ride…');
    });
    try {
      if (_sessionId == null) {
        await _syncOnce();
      } else {
        await _waitForLiveSync();
        if (_lastSyncedDraftFingerprint != _currentDraftFingerprint() ||
            _dirtyRiderIds.isNotEmpty) {
          await _syncOnce();
        }
      }

      if (activate &&
          _sessionId != null &&
          _sessionStatus == SessionStatus.draft) {
        if (mounted && busyLabel == null) {
          setState(() => _busyMessage = 'Starting ride split…');
        }
        final activated = await ref
            .read(sessionRepositoryProvider)
            .activateSession(_sessionId!);
        _sessionStatus = activated.status;
        ref
          ..invalidate(hostDraftSessionsProvider)
          ..invalidate(activeSessionsProvider);
        unawaited(_prewarmInvite());
      }
    } on Failure catch (f) {
      if (mounted) {
        SpliqoToast.error(context, f.message);
      }
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'travel_ride_sync');
      if (mounted) {
        SpliqoToast.error(context, 'Could not sync ride. Please try again.');
      }
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _busyMessage = null;
        });
      }
    }
  }

  Future<void> _handleOpenQrInvite() async {
    if (_isBusy || _isDeleting) {
      return;
    }
    unawaited(HapticFeedbackService.selection());
    await _ensureServerSessionReady(
      activate: true,
      busyLabel: 'Preparing QR invite…',
    );
    if (!mounted ||
        _sessionId == null ||
        _sessionStatus != SessionStatus.active) {
      return;
    }
    await InviteShareSheet.show(
      context,
      sessionId: _sessionId!,
      sessionTitle: _effectiveTitle,
      isTravel: true,
      isRide: true,
      initialInvite: _cachedInvite,
      onInviteCreated: (invite) => _cachedInvite = invite,
    );
    if (mounted) {
      unawaited(_refreshParticipantsAndClaims());
    }
  }

  Future<void> _handleAddContacts() async {
    await _ensureServerSessionReady(activate: true);
    if (!mounted || _sessionId == null) {
      return;
    }
    final remaining = 30 - _participants.length;
    if (remaining <= 0) {
      SpliqoToast.info(context, 'Maximum of 30 riders reached.');
      return;
    }
    final picked = await ContactPickerSheet.show(
      context,
      existingNamesLower: _participants
          .map((p) => p.displayName.toLowerCase())
          .toSet(),
      maxAddCount: remaining,
      contactService: widget.contactService,
    );
    if (picked == null || picked.isEmpty || !mounted) {
      return;
    }

    setState(() {
      _isBusy = true;
      _busyMessage = 'Adding riders…';
    });
    try {
      final repo = ref.read(sessionRepositoryProvider);
      final added = await repo.createPlaceholderParticipants(
        sessionId: _sessionId!,
        participants: [
          for (final p in picked)
            (displayName: p.displayName, phoneNumber: p.phoneNumber),
        ],
      );
      final existingIds = _participants.map((p) => p.id).toSet();
      var skipped = 0;
      setState(() {
        final merged = List<ParticipantModel>.from(_participants);
        for (final p in added) {
          if (existingIds.add(p.id)) {
            merged.add(p);
            _segments[p.id] = DraftRiderSegment(
              participantId: p.id,
              isFullRide: true,
              boardStopIndex: 0,
              dropStopIndex: (_stops.length - 1).clamp(1, maxRideStops),
            );
            // Linked Spliqo users receive default editable Full Ride ('self')
            // claims on the backend; only push placeholders as host-assigned.
            if (p.isPlaceholder) {
              _dirtyRiderIds.add(p.id);
            }
          } else {
            skipped++;
          }
        }
        _participants = merged;
      });
      if (skipped > 0 && mounted) {
        SpliqoToast.info(context, '$skipped already in this ride.');
      }
      _scheduleLiveSync();
    } on Failure catch (f) {
      if (mounted) {
        SpliqoToast.error(context, f.message);
      }
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'travel_ride_add_riders');
      if (mounted) {
        SpliqoToast.error(context, 'Could not add riders. Please try again.');
      }
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _busyMessage = null;
        });
      }
    }
  }

  Future<void> _handleShareParticipantInvite(ParticipantModel p) async {
    if (_sessionId == null) {
      return;
    }
    try {
      final repo = ref.read(sessionRepositoryProvider);
      if (_sessionStatus == SessionStatus.draft) {
        final activated = await repo.activateSession(_sessionId!);
        _sessionStatus = activated.status;
        ref
          ..invalidate(hostDraftSessionsProvider)
          ..invalidate(activeSessionsProvider);
        unawaited(_prewarmInvite());
      }
      final invite = await repo.createInvite(
        _sessionId!,
        targetParticipantId: p.id,
        maxUses: 1,
        idempotencyKey: _uuid.v4(),
      );
      final link = SpliqoInviteLink.buildDeepLink(invite.inviteToken);
      await SharePlus.instance.share(
        ShareParams(
          text:
              'Join my Spliqo ride "$_effectiveTitle" and select your stops: $link',
        ),
      );
    } on Failure catch (f) {
      if (mounted) {
        SpliqoToast.error(context, f.message);
      }
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'travel_ride_share_invite');
      if (mounted) {
        SpliqoToast.error(
          context,
          'Could not share invite link. Please try again.',
        );
      }
    }
  }

  Future<void> _handleRemoveParticipant(ParticipantModel p) async {
    if (_sessionId == null || p.role == ParticipantRole.host) {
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
          'Remove ${p.displayName} from this ride? Their assigned route segments will be cleared.',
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
          .removeParticipant(sessionId: _sessionId!, participantId: p.id);
      if (!mounted) {
        return;
      }
      setState(() {
        _participants = _participants.where((r) => r.id != p.id).toList();
        _segments.remove(p.id);
        _dirtyRiderIds.remove(p.id);
        _explicitlyLockedRiderIds.remove(p.id);
      });
      SpliqoToast.info(context, AppStrings.participantRemovedSnackbar);
    } on Failure catch (f) {
      if (mounted) {
        SpliqoToast.error(context, f.message);
      }
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'travel_ride_remove_rider');
      if (mounted) {
        SpliqoToast.error(context, 'Could not remove rider. Please try again.');
      }
    }
  }

  Future<void> _handleDeleteDraft() async {
    final sid = _sessionId;
    if (sid == null) {
      return;
    }
    final colors = AppSemanticColors.of(context);
    final confirmed = await showSpliqoDialog<bool>(
      context: context,
      builder: (dialogCtx) => SpliqoDialog(
        title: AppStrings.foodBillDeleteTitle,
        icon: Icons.delete_outline_rounded,
        iconColor: colors.errorFg,
        iconBgColor: colors.errorSoftBg,
        iconBorderColor: colors.errorBorder,
        content: Text(
          'This will permanently delete this ride split for everyone.',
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
            child: const Text(AppStrings.foodBillDeleteConfirmCTA),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }

    setState(() => _isDeleting = true);
    try {
      await _waitForLiveSync();
      await ref.read(sessionRepositoryProvider).deleteSession(sid);
      _wasDeleted = true;
      ref
        ..invalidate(hostDraftSessionsProvider)
        ..invalidate(activeSessionsProvider);
      if (mounted) {
        SpliqoToast.info(context, 'Ride split deleted.');
        Navigator.of(context).pop();
      }
    } on Failure catch (f) {
      if (mounted) {
        setState(() => _isDeleting = false);
        SpliqoToast.error(context, f.message);
      }
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'travel_ride_delete');
      if (mounted) {
        setState(() => _isDeleting = false);
        SpliqoToast.error(context, 'Could not delete ride. Please try again.');
      }
    }
  }

  Future<void> _handleReviewAndFinalize() async {
    if (!_validateTripName(showToast: true)) {
      return;
    }
    final calc = _tryCalculate(requireTitle: true);
    if (calc == null || _participants.length < 2) {
      SpliqoToast.info(
        context,
        _participants.length < 2
            ? 'Add at least one more rider before reviewing.'
            : 'Complete route stops, distances, and charges first.',
      );
      return;
    }

    setState(() {
      _isBusy = true;
      _busyMessage = 'Preparing review…';
    });
    try {
      await _waitForLiveSync();
      // Preserve live participant stop choices on other devices; only push
      // dirty host edits (and let _syncOnce handle leg-topology changes).
      await _syncOnce();
      if (_sessionId == null || !mounted) {
        return;
      }
      final repo = ref.read(sessionRepositoryProvider);
      if (_sessionStatus == SessionStatus.draft) {
        final activated = await repo.activateSession(_sessionId!);
        _sessionStatus = activated.status;
      }
      if (_sessionStatus == SessionStatus.active) {
        final locked = await repo.lockRoom(_sessionId!);
        _sessionStatus = locked.status;
      }
      if (!mounted) {
        return;
      }
      ref
        ..invalidate(hostDraftSessionsProvider)
        ..invalidate(activeSessionsProvider);
      replaceSessionRoute(
        context,
        goRoutePath: AppRoutes.review(_sessionId!),
        fallbackBuilder: (_) => HostReviewScreen(sessionId: _sessionId!),
      );
    } on Failure catch (f) {
      if (mounted) {
        SpliqoToast.error(context, f.message);
      }
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'travel_ride_proceed_review');
      if (mounted) {
        SpliqoToast.error(
          context,
          'Could not proceed to review. Please try again.',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _busyMessage = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final calc = _tryCalculate();
    final legCount = _stops.length - 1;
    final legPrices = <int?>[
      for (var i = 0; i < legCount; i++)
        if (calc != null && i < calc.legs.length)
          calc.legs[i].pricePaise
        else
          null,
    ];

    final estimates = calc != null
        ? RideSegmentCalculator.estimateRiderShares(
            calc: calc,
            segments: _segments,
            participantIds: _participants.map((p) => p.id).toList(),
          )
        : const <String, int>{};

    var coveredLegs = 0;
    for (var i = 0; i < legCount; i++) {
      final hasRider = _participants.any(
        (p) =>
            _segments[p.id]?.coveredLegIndices(legCount).contains(i) ?? false,
      );
      if (hasRider) {
        coveredLegs++;
      }
    }

    final canReview =
        _hasValidTitle &&
        calc != null &&
        _participants.length >= 2 &&
        coveredLegs == legCount &&
        !_isBusy &&
        !_isDeleting;
    final canDelete =
        _sessionId != null &&
        (_sessionStatus == SessionStatus.draft ||
            _sessionStatus == SessionStatus.active);

    return PopScope(
      canPop: !_isBusy && !_isDeleting,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () => FocusScope.of(context).unfocus(),
        child: Scaffold(
          backgroundColor: colors.canvas,
          appBar: SpliqoTabHeader(
            title: AppStrings.rideSplitTitle,
            subtitle: AppStrings.rideSplitSubtitle,
            trailing: _RideStatusPill(
              status: _draftStatus,
              onRetry: _enqueueLiveSync,
            ),
          ),
          body: Stack(
            children: [
              Column(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.fromLTRB(
                        AppLayout.pageHorizontalPadding,
                        AppSpacing.md,
                        AppLayout.pageHorizontalPadding,
                        AppSpacing.xl,
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            maxWidth: AppLayout.maxContentWidth,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _buildVehicleSelector(colors),
                              const SizedBox(height: AppSpacing.md),
                              TextField(
                                key: const ValueKey('ride_title_input'),
                                controller: _titleController,
                                maxLength: 80,
                                textInputAction: TextInputAction.next,
                                onChanged: (v) {
                                  _userEditedTitle = true;
                                  if (_titleError != null &&
                                      v.trim().isNotEmpty) {
                                    setState(() => _titleError = null);
                                  }
                                  _scheduleLiveSync();
                                },
                                buildCounter: (
                                  _, {
                                  required currentLength,
                                  required isFocused,
                                  required maxLength,
                                }) => null,
                                decoration: InputDecoration(
                                  labelText: 'Ride Name',
                                  hintText: 'e.g. Airport Cab or Goa Road Trip',
                                  errorText: _titleError,
                                  prefixIcon: const Icon(
                                    Icons.edit_note_rounded,
                                  ),
                                  border: const OutlineInputBorder(
                                    borderRadius: AppRadius.roundedMd,
                                  ),
                                ),
                              ),
                              const SizedBox(height: AppSpacing.md),
                              RideStopRouteCard(
                                stops: _stops,
                                distanceMode: _distanceMode,
                                legPricesPaise: legPrices,
                                isFetchingRoute: _isFetchingRoute,
                                routeDegraded: _routeDegraded,
                                onStopLabelChanged: _handleStopLabelChanged,
                                onStopSuggestionSelected:
                                    _handleStopSuggestionSelected,
                                onAddStop: _handleAddStop,
                                onRemoveStop: _handleRemoveStop,
                                onMoveStopUp: (i) => _handleMoveStop(i, i - 1),
                                onMoveStopDown: (i) =>
                                    _handleMoveStop(i, i + 1),
                                onDistanceModeChanged:
                                    _handleDistanceModeChanged,
                                onLegDistanceChanged: _handleLegDistanceChanged,
                                onRefreshRoute: _fetchOsrmDistances,
                                searchPlaces: (q) => ref
                                    .read(sessionRepositoryProvider)
                                    .searchPlaces(query: q),
                              ),
                              const SizedBox(height: AppSpacing.md),
                              _buildChargesCard(theme, colors),
                              const SizedBox(height: AppSpacing.md),
                              _buildRidersCard(theme, colors, estimates),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  _buildBottomDock(
                    theme: theme,
                    colors: colors,
                    coveredLegs: coveredLegs,
                    totalLegs: legCount,
                    totalPaise: calc?.totalPaise ?? 0,
                    canReview: canReview,
                    canDelete: canDelete,
                  ),
                ],
              ),
              if (_isBusy || _isDeleting)
                ColoredBox(
                  color: AppColors.scrimDark,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.all(AppSpacing.lg),
                      decoration: BoxDecoration(
                        color: colors.surface,
                        borderRadius: AppRadius.roundedLg,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SpliqoProgressIndicator(),
                          const SizedBox(height: AppSpacing.md),
                          Text(
                            _isDeleting
                                ? 'Deleting ride…'
                                : (_busyMessage ?? 'Working…'),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: colors.textPrimary,
                            ),
                          ),
                        ],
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

  Widget _buildVehicleSelector(AppSemanticColors colors) {
    return Row(
      children: [
        for (final type in RideVehicleType.values) ...[
          if (type != RideVehicleType.auto)
            const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: _VehicleTypeChip(
              type: type,
              selected: _vehicleType == type,
              colors: colors,
              onTap: () {
                unawaited(HapticFeedbackService.selection());
                setState(() => _vehicleType = type);
                _scheduleLiveSync();
              },
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildChargesCard(ThemeData theme, AppSemanticColors colors) {
    final isSelfDrive = _vehicleType == RideVehicleType.selfDrive;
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
              Icon(
                isSelfDrive
                    ? Icons.local_gas_station_rounded
                    : Icons.payments_outlined,
                color: colors.tealFg,
                size: 18,
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                AppStrings.rideChargesTitle,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: colors.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                child: _MoneyField(
                  key: const ValueKey('ride_base_fare_input'),
                  controller: _baseFareController,
                  label: isSelfDrive
                      ? AppStrings.rideRentalLabel
                      : AppStrings.rideBaseFareLabel,
                  icon: isSelfDrive
                      ? Icons.directions_car_outlined
                      : Icons.payments_outlined,
                  iconColor: colors.infoFg,
                  onChanged: () {
                    setState(() {});
                    _scheduleLiveSync();
                  },
                ),
              ),
              const SizedBox(width: AppSpacing.sm + 2),
              Expanded(
                child: _MoneyField(
                  key: const ValueKey('ride_fuel_input'),
                  controller: _fuelController,
                  label: AppStrings.rideFuelLabel,
                  icon: Icons.local_gas_station_rounded,
                  iconColor: colors.secondaryFg,
                  onChanged: () {
                    setState(() {});
                    _scheduleLiveSync();
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm + 2),
          Row(
            children: [
              Expanded(
                child: _MoneyField(
                  key: const ValueKey('ride_tolls_input'),
                  controller: _tollsController,
                  label: AppStrings.rideTollsLabel,
                  icon: Icons.toll_rounded,
                  iconColor: colors.tealFg,
                  onChanged: () {
                    setState(() {});
                    _scheduleLiveSync();
                  },
                ),
              ),
              const SizedBox(width: AppSpacing.sm + 2),
              Expanded(
                child: _MoneyField(
                  key: const ValueKey('ride_other_input'),
                  controller: _otherController,
                  label: AppStrings.rideOtherChargesLabel,
                  icon: Icons.local_parking_rounded,
                  iconColor: colors.primaryFg,
                  onChanged: () {
                    setState(() {});
                    _scheduleLiveSync();
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () =>
                  setState(() => _showExtraTaxes = !_showExtraTaxes),
              style: TextButton.styleFrom(
                foregroundColor: colors.textSecondary,
                visualDensity: VisualDensity.compact,
              ),
              icon: Icon(
                _showExtraTaxes
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded,
                size: 18,
              ),
              label: const Text(
                'GST & Discount',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
              ),
            ),
          ),
          if (_showExtraTaxes) ...[
            const SizedBox(height: AppSpacing.xs),
            Row(
              children: [
                Expanded(
                  child: _MoneyField(
                    controller: _taxController,
                    label: AppStrings.rideTaxLabel,
                    icon: Icons.percent_rounded,
                    iconColor: colors.warningFg,
                    onChanged: () {
                      setState(() {});
                      _scheduleLiveSync();
                    },
                  ),
                ),
                const SizedBox(width: AppSpacing.sm + 2),
                Expanded(
                  child: _MoneyField(
                    controller: _discountController,
                    label: AppStrings.rideDiscountLabel,
                    icon: Icons.discount_outlined,
                    iconColor: colors.successFg,
                    onChanged: () {
                      setState(() {});
                      _scheduleLiveSync();
                    },
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRidersCard(
    ThemeData theme,
    AppSemanticColors colors,
    Map<String, int> estimates,
  ) {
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
              Icon(Icons.group_rounded, color: colors.primaryFg, size: 18),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  '${AppStrings.rideRidersTitle} (${_participants.length})',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: colors.textPrimary,
                  ),
                ),
              ),
              TextButton.icon(
                key: const ValueKey('ride_qr_invite_btn'),
                onPressed: _handleOpenQrInvite,
                style: TextButton.styleFrom(
                  foregroundColor: colors.infoFg,
                  minimumSize: const Size(48, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                label: const Text(
                  AppStrings.travelQrInviteCTA,
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              TextButton.icon(
                key: const ValueKey('ride_contacts_btn'),
                onPressed: _handleAddContacts,
                style: TextButton.styleFrom(
                  foregroundColor: colors.primaryFg,
                  minimumSize: const Size(48, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
                label: const Text(
                  AppStrings.travelAddContactsCTA,
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          for (var i = 0; i < _participants.length; i++) ...[
            if (i > 0) const SizedBox(height: AppSpacing.xs + 2),
            RideRiderRow(
              participant: _participants[i],
              stops: _stops,
              segment:
                  _segments[_participants[i].id] ??
                  DraftRiderSegment(
                    participantId: _participants[i].id,
                    isFullRide: true,
                    boardStopIndex: 0,
                    dropStopIndex: (_stops.length - 1).clamp(1, maxRideStops),
                  ),
              estimatedSharePaise: estimates[_participants[i].id] ?? 0,
              onBoardDropChanged: (boardIdx, dropIdx) {
                final pid = _participants[i].id;
                final maxIdx = _stops.length - 1;
                final isFull = boardIdx == 0 && dropIdx == maxIdx;
                setState(() {
                  _segments[pid] = DraftRiderSegment(
                    participantId: pid,
                    isFullRide: isFull,
                    boardStopIndex: boardIdx,
                    dropStopIndex: dropIdx,
                    hasAnyClaim: true,
                  );
                  _dirtyRiderIds.add(pid);
                  if (_participants[i].role != ParticipantRole.host) {
                    _explicitlyLockedRiderIds.add(pid);
                  }
                });
                _scheduleLiveSync();
              },
              onShareInvite: _participants[i].isPlaceholder
                  ? () => _handleShareParticipantInvite(_participants[i])
                  : null,
              onRemove: _participants[i].role != ParticipantRole.host
                  ? () => _handleRemoveParticipant(_participants[i])
                  : null,
            ),
          ],
          if (_participants.length == 1) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Share the QR code or add friends from Contacts so everyone can pick where they boarded and dropped off.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.textSecondary,
                height: 1.35,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBottomDock({
    required ThemeData theme,
    required AppSemanticColors colors,
    required int coveredLegs,
    required int totalLegs,
    required int totalPaise,
    required bool canReview,
    required bool canDelete,
  }) {
    final allCovered = totalLegs > 0 && coveredLegs == totalLegs;
    final isDark = theme.brightness == Brightness.dark;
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
            AppSpacing.md,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.route_rounded,
                    size: 16,
                    color: allCovered ? colors.successFg : colors.warningFg,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '$coveredLegs / $totalLegs ${totalLegs == 1 ? 'leg' : 'legs'} covered',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: allCovered ? colors.successFg : colors.warningFg,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  AnimatedPaiseCounter(
                    amountPaise: totalPaise,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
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
                    child: FilledButton.icon(
                      key: const ValueKey('ride_review_btn'),
                      onPressed: canReview ? _handleReviewAndFinalize : null,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(50),
                        backgroundColor: colors.actionPrimaryBg,
                        foregroundColor: AppColors.white,
                        disabledBackgroundColor: colors.actionDisabledBg,
                        disabledForegroundColor: colors.actionDisabledFg,
                        shape: const RoundedRectangleBorder(
                          borderRadius: AppRadius.roundedFull,
                        ),
                      ),
                      icon: Icon(
                        canReview
                            ? Icons.check_circle_outline_rounded
                            : Icons.lock_outline_rounded,
                        size: 18,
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
                      label: 'Delete ride draft',
                      child: Material(
                        color: colors.actionErrorBg,
                        shape: const CircleBorder(),
                        child: InkWell(
                          key: const ValueKey('ride_delete_draft_btn'),
                          customBorder: const CircleBorder(),
                          onTap: _isDeleting ? null : _handleDeleteDraft,
                          child: const SizedBox(
                            width: 50,
                            height: 50,
                            child: Icon(
                              Icons.delete_outline_rounded,
                              color: AppColors.white,
                              size: 22,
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

class _VehicleTypeChip extends StatelessWidget {
  const new({
    required this.type,
    required this.selected,
    required this.colors,
    required this.onTap,
  });

  final RideVehicleType type;
  final bool selected;
  final AppSemanticColors colors;
  final VoidCallback onTap;

  IconData get _icon => switch (type) {
    RideVehicleType.auto => Icons.electric_rickshaw_rounded,
    RideVehicleType.taxi => Icons.local_taxi_rounded,
    RideVehicleType.selfDrive => Icons.directions_car_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final colors = AppSemanticColors.of(context);
    final bg = selected ? colors.actionTealBg : colors.tealSoftBg;
    final fg = selected ? AppColors.white : colors.tealFg;
    return Semantics(
      button: true,
      selected: selected,
      label: type.displayLabel,
      child: Material(
        color: bg,
        borderRadius: AppRadius.roundedMd,
        child: InkWell(
          onTap: onTap,
          borderRadius: AppRadius.roundedMd,
          child: Container(
            constraints: const BoxConstraints(minHeight: 50),
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.xs,
              vertical: AppSpacing.xs + 2,
            ),
            decoration: BoxDecoration(
              borderRadius: AppRadius.roundedMd,
              border: Border.all(
                color: selected ? colors.actionTealBg : colors.tealBorder,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(_icon, size: 18, color: fg),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    type.displayLabel,
                    maxLines: 1,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: fg,
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w700,
                      fontSize: 11,
                    ),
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

class _MoneyField extends StatelessWidget {
  const new({
    required this.controller,
    required this.label,
    required this.icon,
    required this.iconColor,
    required this.onChanged,
    super.key,
  });

  final TextEditingController controller;
  final String label;
  final IconData icon;
  final Color iconColor;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = AppSemanticColors.of(context);
    return AmountCalculatorField(
      controller: controller,
      calculatorTitle: label,
      calculatorIcon: icon,
      calculatorIconColor: iconColor,
      onChanged: (_) => onChanged(),
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon, size: 18, color: iconColor),
        prefixIconConstraints: const BoxConstraints(
          minWidth: 38,
          minHeight: 38,
        ),
        prefixText: '₹ ',
        isDense: true,
        border: OutlineInputBorder(
          borderRadius: AppRadius.roundedMd,
          borderSide: BorderSide(color: colors.border),
        ),
      ),
    );
  }
}

class _RideStatusPill extends StatelessWidget {
  const new({required this.status, required this.onRetry});

  final _RideDraftStatus status;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = AppSemanticColors.of(context);
    final (label, bg, fg, icon) = switch (status) {
      _RideDraftStatus.saving => (
        AppStrings.foodBillSavingPill,
        colors.infoSoftBg,
        colors.infoFg,
        Icons.sync_rounded,
      ),
      _RideDraftStatus.saved => (
        AppStrings.foodBillDraftBadge,
        colors.successBadgeBg,
        colors.successFg,
        Icons.check_circle_outline_rounded,
      ),
      _RideDraftStatus.error => (
        AppStrings.foodBillSaveFailedPill,
        colors.errorSoftBg,
        colors.errorFg,
        Icons.error_outline_rounded,
      ),
      _RideDraftStatus.unsaved => (
        AppStrings.foodBillUnsavedPill,
        colors.warningBadgeBg,
        colors.warningFg,
        Icons.edit_outlined,
      ),
    };
    return Material(
      color: bg,
      borderRadius: AppRadius.roundedFull,
      child: InkWell(
        onTap: status == _RideDraftStatus.error ? onRetry : null,
        borderRadius: AppRadius.roundedFull,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13, color: fg),
              const SizedBox(width: 4),
              Text(
                label,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: fg,
                  fontWeight: FontWeight.w800,
                  fontSize: 11,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
