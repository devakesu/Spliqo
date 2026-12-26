import 'dart:convert';

import 'package:spliqo/core/errors/failures.dart';
import 'package:spliqo/core/logging/app_logger.dart';
import 'package:spliqo/core/utils/receipt_image_service.dart';
import 'package:spliqo/data/datasources/api_client.dart';
import 'package:spliqo/domain/models/parse_receipt_result.dart';
import 'package:spliqo/domain/models/payment_intent.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/travel_ride_models.dart';
import 'package:spliqo/domain/models/travel_ticket_models.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Repository managing sessions, bill items, item claims, and participants.
/// Implements Two-Path Architecture: Direct Path (Supabase) + Backend Path (FastAPI).
class SessionRepository {
  new({required this._apiClient, required this._supabaseClient});

  final ApiClient _apiClient;
  final SupabaseClient _supabaseClient;

  static const String _sessionColumns =
      'id, host_id, title, category, template_id, cycle_key, event_id, currency, subtotal_paise, tax_paise, '
      'service_charge_paise, discount_paise, round_off_paise, '
      'total_paise, status, revision, bill_metadata, created_at, updated_at';

  static const String _itemColumns =
      'id, session_id, position, name, price_paise, item_kind';

  static const String _participantColumns =
      'id, session_id, user_id, role, display_name, selection_completed_at, accepted_at, joined_at';

  static const String _claimColumns =
      'id, session_id, item_id, participant_id, source, created_at';

  static const String _settlementColumns =
      'participant_id, session_id, final_amount_paise, pay_preference, pay_status, updated_at';

  // ---------------------------------------------------------------------------
  // Backend Path Operations (FastAPI)
  // ---------------------------------------------------------------------------

  /// Upload one or more scanned receipt images or a PDF bill, parse via Gemini
  /// Vision, and immediately persist a draft session for resume support.
  Future<ParseReceiptResult> parseReceiptDocuments({
    required List<ReceiptDocumentFile> documents,
    required String hostDisplayName,
    String? idempotencyKey,
  }) async {
    final response = await _apiClient.postMultipartFiles(
      '/sessions/parse',
      files: documents
          .map(
            (doc) => MultipartUploadFile(
              bytes: doc.bytes,
              filename: doc.filename,
              mimeType: doc.mimeType,
            ),
          )
          .toList(),
      fields: {'host_display_name': hostDisplayName},
      idempotencyKey: idempotencyKey,
    );
    return ParseReceiptResult.fromJson(response);
  }

  /// Parse one or more Bus / Metro / Train ticket images or a PDF with duplicate checks.
  Future<ParseTravelTicketsResult> parseTravelTickets({
    required List<ReceiptDocumentFile> documents,
    List<Map<String, dynamic>> existingFingerprints = const [],
    String? idempotencyKey,
  }) async {
    final fields = existingFingerprints.isEmpty
        ? const <String, String>{}
        : {'existing_fingerprints': _encodeFingerprints(existingFingerprints)};
    final response = await _apiClient.postMultipartFiles(
      '/sessions/parse-travel',
      files: documents
          .map(
            (doc) => MultipartUploadFile(
              bytes: doc.bytes,
              filename: doc.filename,
              mimeType: doc.mimeType,
            ),
          )
          .toList(),
      fields: fields,
      idempotencyKey: idempotencyKey,
    );
    return ParseTravelTicketsResult.fromJson(response);
  }

  /// Adds contacts by name + phone number: links existing Spliqo users immediately
  /// or saves a blind-indexed placeholder for auto-linking when they join.
  Future<List<ParticipantModel>> createPlaceholderParticipants({
    required String sessionId,
    required List<({String displayName, String phoneNumber})> participants,
  }) async {
    final response = await _apiClient.post(
      '/sessions/$sessionId/participants/placeholders',
      body: {
        'participants': [
          for (final p in participants)
            {'display_name': p.displayName, 'phone_number': p.phoneNumber},
        ],
      },
    );
    final rawList = response['participants'] as List<dynamic>? ?? const [];
    return rawList
        .map((p) => ParticipantModel.fromJson(p as Map<String, dynamic>))
        .toList();
  }

  /// Host updates travel ticket assignments and syncs `shared_fee` item claims.
  Future<Map<String, dynamic>> updateTicketAssignments({
    required String sessionId,
    required List<Map<String, dynamic>> assignments,
    bool syncSharedFees = true,
    List<String> lockedParticipantIds = const <String>[],
  }) async {
    return await _apiClient.put(
      '/sessions/$sessionId/assignments',
      body: {
        'assignments': assignments,
        'sync_shared_fees': syncSharedFees,
        if (lockedParticipantIds.isNotEmpty)
          'locked_participant_ids': lockedParticipantIds,
      },
    );
  }

  /// Autocomplete stop names via backend-proxied Photon (degrades safely offline).
  Future<List<PlaceSuggestionModel>> searchPlaces({
    required String query,
    double? lat,
    double? lon,
  }) async {
    final trimmed = query.trim();
    if (trimmed.length < 2) {
      return const <PlaceSuggestionModel>[];
    }
    try {
      final qp = <String, String>{
        'q': trimmed,
        if (lat != null) 'lat': lat.toStringAsFixed(6),
        if (lon != null) 'lon': lon.toStringAsFixed(6),
      };
      final response = await _apiClient.get(
        '/travel/routing/places',
        queryParameters: qp,
      );
      final rawList = response['suggestions'] as List<dynamic>? ?? const [];
      return rawList
          .map((e) => PlaceSuggestionModel.fromJson(e as Map<String, dynamic>))
          .toList();
    } on Object {
      return const <PlaceSuggestionModel>[];
    }
  }

  /// Fetch consecutive road distances in meters via backend-proxied OSRM.
  Future<RouteDistanceResult> fetchRouteDistances(
    List<({double lat, double lon})> stops,
  ) async {
    try {
      final response = await _apiClient.post(
        '/travel/routing/distances',
        body: {
          'stops': [
            for (final s in stops) {'lat': s.lat, 'lon': s.lon},
          ],
        },
      );
      return RouteDistanceResult.fromJson(response);
    } on Object {
      return const RouteDistanceResult(degraded: true);
    }
  }

  /// Create a draft session manually (Screen 1 / Food Bill form).
  Future<SessionModel> createDraftSession(
    Map<String, dynamic> draftData, {
    String? idempotencyKey,
  }) async {
    final response = await _apiClient.post(
      '/sessions/draft',
      body: draftData,
      idempotencyKey: idempotencyKey,
    );
    return SessionModel.fromJson(response);
  }

  static String _encodeFingerprints(List<Map<String, dynamic>> fps) =>
      jsonEncode(fps);

  /// Host updates draft session items and adjustments (Screen 1 / Food Bill form).
  Future<SessionModel> updateDraftSession(
    String sessionId,
    Map<String, dynamic> draftData, {
    String? idempotencyKey,
  }) async {
    final response = await _apiClient.put(
      '/sessions/$sessionId/draft',
      body: draftData,
      idempotencyKey: idempotencyKey,
    );
    return SessionModel.fromJson(response);
  }

  /// Host partially updates changed fields of a draft session with optimistic concurrency.
  Future<SessionModel> patchDraftSession(
    String sessionId,
    Map<String, dynamic> patchData, {
    String? idempotencyKey,
  }) async {
    final response = await _apiClient.patch(
      '/sessions/$sessionId/draft',
      body: patchData,
      idempotencyKey: idempotencyKey,
    );
    return SessionModel.fromJson(response);
  }

  /// Host activates draft session -> active.
  Future<SessionModel> activateSession(String sessionId) async {
    final response = await _apiClient.post('/sessions/$sessionId/activate');
    return SessionModel.fromJson(response);
  }

  /// Host mints a 256-bit cryptographic invite token for room or ticket-slot sharing.
  Future<SessionInviteModel> createInvite(
    String sessionId, {
    bool revokePrevious = false,
    String? targetItemId,
    String? targetParticipantId,
    int? maxUses,
    String? idempotencyKey,
  }) async {
    final payload = <String, dynamic>{
      if (revokePrevious) 'revoke_previous': true,
      'target_item_id': ?targetItemId,
      'target_participant_id': ?targetParticipantId,
      'max_uses': ?maxUses,
    };
    final response = await _apiClient.post(
      '/sessions/$sessionId/invites',
      body: payload.isEmpty ? null : payload,
      idempotencyKey: idempotencyKey,
    );
    return SessionInviteModel.fromJson(response);
  }

  /// Host revokes all active invite tokens for a session.
  Future<int> revokeInvites(String sessionId) async {
    final response = await _apiClient.post(
      '/sessions/$sessionId/invites/revoke',
    );
    return (response['revoked_count'] as int?) ?? 0;
  }

  /// Validates an invite token without joining and returns the session preview.
  Future<InvitePreviewModel> previewInvite({
    required String inviteToken,
  }) async {
    final response = await _apiClient.post(
      '/sessions/invites/preview',
      body: {'invite_token': inviteToken},
    );
    return InvitePreviewModel.fromJson(response);
  }

  /// Participant joins an active session (or resumes existing membership) via 256-bit token.
  Future<ParticipantModel> joinSession({
    required String inviteToken,
    required String displayName,
  }) async {
    final response = await _apiClient.post(
      '/sessions/join',
      body: {'invite_token': inviteToken, 'display_name': displayName},
    );
    return ParticipantModel.fromJson(response);
  }

  /// Participant confirms and accepts a host-added split invitation.
  Future<ParticipantModel> acceptSessionInvitation(String sessionId) async {
    final response = await _apiClient.post('/sessions/$sessionId/accept');
    return ParticipantModel.fromJson(response);
  }

  /// Non-host participant leaves an active session and releases their claims.
  Future<void> leaveSession(String sessionId) async {
    await _apiClient.post('/sessions/$sessionId/leave');
  }

  /// Host removes a non-host participant from an active session.
  Future<void> removeParticipant({
    required String sessionId,
    required String participantId,
  }) async {
    await _apiClient.delete('/sessions/$sessionId/participants/$participantId');
  }

  /// Host cancels a draft, active, or reviewing session and revokes active invites.
  Future<SessionModel> cancelSession(String sessionId) async {
    final response = await _apiClient.post('/sessions/$sessionId/cancel');
    return SessionModel.fromJson(response);
  }

  /// Host force locks active room -> reviewing (STANDARDS.md Section 3.3).
  Future<SessionModel> lockRoom(String sessionId) async {
    final response = await _apiClient.post('/sessions/$sessionId/lock');
    return SessionModel.fromJson(response);
  }

  /// Host reopens room before finalization or when settlements have not started (STANDARDS.md Section 3.3).
  Future<SessionModel> reopenRoom(String sessionId) async {
    final response = await _apiClient.post('/sessions/$sessionId/reopen');
    return SessionModel.fromJson(response);
  }

  /// Host bulk resolves unclaimed items during reviewing phase (Screen 3).
  Future<Map<String, dynamic>> resolveUnclaimed({
    required String sessionId,
    required String action,
    String? targetParticipantId,
    List<String>? itemIds,
  }) async {
    final body = <String, dynamic>{
      'action': action,
      'target_participant_id': ?targetParticipantId,
      'item_ids': ?itemIds,
    };
    return await _apiClient.post(
      '/sessions/$sessionId/resolve-unclaimed',
      body: body,
    );
  }

  /// Host authoritatively finalizes session with one chosen payout method (Screen 3 CTA).
  Future<Map<String, dynamic>> finalizeSession(
    String sessionId, {
    required PayoutMethodType payoutMethodType,
    required String payoutMethodValue,
    String? idempotencyKey,
  }) async {
    return await _apiClient.post(
      '/sessions/$sessionId/finalize',
      body: {
        'payout_method_type': payoutMethodType.toApiString(),
        'payout_method_value': payoutMethodValue,
      },
      idempotencyKey: idempotencyKey,
    );
  }

  /// Host permanently deletes a draft or active session.
  Future<void> deleteSession(String sessionId) async {
    await _apiClient.delete('/sessions/$sessionId');
  }

  // ---------------------------------------------------------------------------
  // Direct Path Operations (Supabase PostgREST & RPC)
  // ---------------------------------------------------------------------------

  /// Fetch draft sessions created by the signed-in host, newest edit first.
  Future<List<SessionModel>> fetchHostDraftSessions({int limit = 25}) async {
    final userId = _supabaseClient.auth.currentUser?.id;
    if (userId == null || userId.isEmpty) {
      return const [];
    }
    try {
      final rows = await _supabaseClient
          .from('sessions')
          .select(_sessionColumns)
          .eq('host_id', userId)
          .eq('status', 'draft')
          .order('updated_at', ascending: false)
          .limit(limit);

      return (rows as List<dynamic>)
          .map((r) => SessionModel.fromJson(r as Map<String, dynamic>))
          .toList();
    } catch (e) {
      throw Failure(
        code: 'draft_sessions_fetch_failed',
        message: 'Could not load draft splits: $e',
      );
    }
  }

  /// Determines whether a session belongs in Home's Active Splits section.
  ///
  /// - `active` and `reviewing` sessions always stay in Active Splits.
  /// - `finalized` sessions stay in Active Splits until:
  ///   - Non-host participant: their payment is confirmed `paid` by host OR
  ///     they selected `pay_later`.
  ///   - Host: every non-host participant is either confirmed `paid` OR
  ///     selected `pay_later`.
  static bool shouldShowInActiveSplits({
    required SessionStatus status,
    required bool isHost,
    required PayPreference myPayPreference,
    required PayStatus myPayStatus,
    required int unsettledCount,
  }) {
    if (status == SessionStatus.active || status == SessionStatus.reviewing) {
      return true;
    }
    if (status != SessionStatus.finalized) {
      return false;
    }
    if (isHost) {
      return unsettledCount > 0;
    }
    return myPayStatus != PayStatus.paid &&
        myPayPreference != PayPreference.payLater;
  }

  /// Fetch active, reviewing, and unsettled finalized sessions the signed-in
  /// user belongs to.
  ///
  /// Queries `active`/`reviewing` separately from `finalized` (in parallel) so
  /// long historical finalized lists can never push live or recently unsettled
  /// sessions past the row limit.
  Future<List<ActiveSessionSummary>> fetchActiveSessions({
    int limit = 25,
  }) async {
    const finalizedLimit = 50;
    final userId = _supabaseClient.auth.currentUser?.id;
    if (userId == null || userId.isEmpty) {
      return const [];
    }
    try {
      final results = await Future.wait<dynamic>([
        _supabaseClient
            .from('sessions')
            .select(_sessionColumns)
            .inFilter('status', const ['active', 'reviewing'])
            .order('updated_at', ascending: false)
            .limit(limit),
        _supabaseClient
            .from('sessions')
            .select(_sessionColumns)
            .eq('status', 'finalized')
            .order('updated_at', ascending: false)
            .limit(finalizedLimit),
      ]);

      final byId = <String, SessionModel>{};
      for (final batch in results) {
        for (final raw in batch as List<dynamic>) {
          final model = SessionModel.fromJson(raw as Map<String, dynamic>);
          byId[model.id] = model;
        }
      }
      final sessions = byId.values.toList()
        ..sort((a, b) {
          final bTime = b.updatedAt ?? b.createdAt ?? DateTime(1970);
          final aTime = a.updatedAt ?? a.createdAt ?? DateTime(1970);
          return bTime.compareTo(aTime);
        });
      if (sessions.isEmpty) {
        return const [];
      }

      final sessionIds = sessions.map((s) => s.id).toList();
      final participantRows = await _supabaseClient
          .from('session_participants')
          .select(
            'id, session_id, user_id, role, display_name, selection_completed_at, accepted_at',
          )
          .inFilter('session_id', sessionIds);

      final totalBySession = <String, int>{};
      final completedBySession = <String, int>{};
      final myRoleBySession = <String, ParticipantRole>{};
      final myDoneBySession = <String, bool>{};
      final myAcceptedBySession = <String, bool>{};
      final hostNameBySession = <String, String>{};
      final myParticipantIdBySession = <String, String>{};
      final nonHostParticipantIdsBySession = <String, List<String>>{};

      for (final raw in participantRows as List<dynamic>) {
        final row = raw as Map<String, dynamic>;
        final sid = row['session_id'] as String;
        final pid = row['id'] as String;
        final role = ParticipantRole.fromString(
          row['role'] as String? ?? 'participant',
        );
        totalBySession[sid] = (totalBySession[sid] ?? 0) + 1;
        final done = row['selection_completed_at'] != null;
        if (done) {
          completedBySession[sid] = (completedBySession[sid] ?? 0) + 1;
        }
        if (role == ParticipantRole.host) {
          final rawName = row['display_name'] as String?;
          if (rawName != null && rawName.trim().isNotEmpty) {
            hostNameBySession[sid] = rawName.trim();
          }
        } else {
          (nonHostParticipantIdsBySession[sid] ??= <String>[]).add(pid);
        }
        if (row['user_id'] == userId) {
          myRoleBySession[sid] = role;
          myDoneBySession[sid] = done;
          myAcceptedBySession[sid] =
              role == ParticipantRole.host || row['accepted_at'] != null;
          myParticipantIdBySession[sid] = pid;
        }
      }

      // Query settlements only when finalized sessions exist (RLS returns own
      // row for guests and all rows for the host).
      final finalizedIds = sessions
          .where((s) => s.status == SessionStatus.finalized)
          .map((s) => s.id)
          .toList();
      final settlementByParticipantId =
          <String, ({PayPreference pref, PayStatus status, int? amount})>{};
      if (finalizedIds.isNotEmpty) {
        final settlementRows = await _supabaseClient
            .from('participant_settlements')
            .select(
              'participant_id, session_id, final_amount_paise, pay_preference, pay_status',
            )
            .inFilter('session_id', finalizedIds);

        for (final raw in settlementRows as List<dynamic>) {
          final row = raw as Map<String, dynamic>;
          final pid = row['participant_id'] as String;
          settlementByParticipantId[pid] = (
            pref: PayPreference.fromString(
              row['pay_preference'] as String? ?? 'undecided',
            ),
            status: PayStatus.fromString(
              row['pay_status'] as String? ?? 'unpaid',
            ),
            amount: row['final_amount_paise'] as int?,
          );
        }
      }

      // Fetch assigned ticket/leg names for unaccepted Travel invitations so the
      // Home card and confirmation sheet show the assigned items immediately.
      final pendingTravelIds = <String>[
        for (final s in sessions)
          if (s.category.isTravel &&
              (myRoleBySession[s.id] ?? ParticipantRole.participant) !=
                  ParticipantRole.host &&
              !(myAcceptedBySession[s.id] ?? true))
            s.id,
      ];
      final assignedTicketNamesBySession = <String, List<String>>{};
      if (pendingTravelIds.isNotEmpty) {
        final myPendingPids = <String>[
          for (final sid in pendingTravelIds)
            if (myParticipantIdBySession[sid] != null)
              myParticipantIdBySession[sid]!,
        ];
        if (myPendingPids.isNotEmpty) {
          final previewResults = await Future.wait<dynamic>([
            _supabaseClient
                .from('item_claims')
                .select('session_id, item_id, participant_id')
                .inFilter('session_id', pendingTravelIds)
                .inFilter('participant_id', myPendingPids),
            _supabaseClient
                .from('bill_items')
                .select('id, session_id, name, item_kind')
                .inFilter('session_id', pendingTravelIds)
                .inFilter('item_kind', const ['ticket', 'leg']),
          ]);
          final itemNameById = <String, String>{};
          for (final raw in previewResults[1] as List<dynamic>) {
            final row = raw as Map<String, dynamic>;
            itemNameById[row['id'] as String] = row['name'] as String;
          }
          for (final raw in previewResults[0] as List<dynamic>) {
            final row = raw as Map<String, dynamic>;
            final sid = row['session_id'] as String;
            final name = itemNameById[row['item_id'] as String];
            if (name != null) {
              (assignedTicketNamesBySession[sid] ??= <String>[]).add(name);
            }
          }
        }
      }

      final summaries = <ActiveSessionSummary>[];
      for (final s in sessions) {
        final myRole =
            myRoleBySession[s.id] ??
            (s.hostId == userId
                ? ParticipantRole.host
                : ParticipantRole.participant);
        final isHost = myRole == ParticipantRole.host;
        final myPid = myParticipantIdBySession[s.id];
        final mySettlement = myPid != null
            ? settlementByParticipantId[myPid]
            : null;
        final myPref = mySettlement?.pref ?? PayPreference.undecided;
        final myStatus = mySettlement?.status ?? PayStatus.unpaid;

        var unsettledCount = 0;
        var pendingConfirmationCount = 0;
        if (s.status == SessionStatus.finalized && isHost) {
          final guestPids =
              nonHostParticipantIdsBySession[s.id] ?? const <String>[];
          for (final pid in guestPids) {
            final st = settlementByParticipantId[pid];
            final pref = st?.pref ?? PayPreference.undecided;
            final status = st?.status ?? PayStatus.unpaid;
            if (status == PayStatus.pending) {
              pendingConfirmationCount++;
            }
            if (status != PayStatus.paid && pref != PayPreference.payLater) {
              unsettledCount++;
            }
          }
        }

        if (!shouldShowInActiveSplits(
          status: s.status,
          isHost: isHost,
          myPayPreference: myPref,
          myPayStatus: myStatus,
          unsettledCount: unsettledCount,
        )) {
          continue;
        }

        summaries.add(
          ActiveSessionSummary(
            session: s,
            myRole: myRole,
            participantCount: totalBySession[s.id] ?? 1,
            completedCount: completedBySession[s.id] ?? 0,
            mySelectionCompleted: myDoneBySession[s.id] ?? false,
            myPayPreference: myPref,
            myPayStatus: myStatus,
            unsettledCount: unsettledCount,
            pendingConfirmationCount: pendingConfirmationCount,
            myAccepted: isHost || (myAcceptedBySession[s.id] ?? true),
            hostDisplayName: hostNameBySession[s.id],
            myAssignedItemNames:
                assignedTicketNamesBySession[s.id] ?? const <String>[],
            myFinalAmountPaise: mySettlement?.amount,
          ),
        );
      }

      return summaries;
    } catch (e) {
      throw Failure(
        code: 'active_sessions_fetch_failed',
        message: 'Could not load active splits: $e',
      );
    }
  }

  /// Fetch full session details directly through RLS.
  Future<SessionModel> fetchSession(String sessionId) async {
    try {
      final sessionRow = await _supabaseClient
          .from('sessions')
          .select(_sessionColumns)
          .eq('id', sessionId)
          .maybeSingle();

      if (sessionRow == null) {
        throw const Failure(
          code: 'session_not_found',
          message: 'This split was deleted by the host.',
        );
      }

      final isRide =
          (sessionRow['category'] as String? ?? 'food').toLowerCase() ==
          'travel_ride';
      final fullData = Map<String, dynamic>.from(sessionRow);

      if (isRide) {
        final extras = await Future.wait<dynamic>([
          _supabaseClient
              .from('bill_items')
              .select(_itemColumns)
              .eq('session_id', sessionId)
              .order('position'),
          _supabaseClient
              .from('ride_details')
              .select(
                'session_id, vehicle_type, distance_mode, base_fare_paise, '
                'fuel_paise, tolls_paise, other_charges_paise',
              )
              .eq('session_id', sessionId)
              .maybeSingle(),
          _supabaseClient
              .from('ride_stops')
              .select(
                'id, session_id, stop_order, label, latitude_e6, longitude_e6, '
                'distance_from_prev_meters, distance_source',
              )
              .eq('session_id', sessionId)
              .order('stop_order'),
        ]);
        fullData['items'] = extras[0];
        final rawRide = extras[1] as Map<String, dynamic>?;
        if (rawRide != null) {
          final rideCopy = Map<String, dynamic>.from(rawRide);
          rideCopy['stops'] = extras[2];
          fullData['ride_details'] = rideCopy;
        }
      } else {
        final itemsRows = await _supabaseClient
            .from('bill_items')
            .select(_itemColumns)
            .eq('session_id', sessionId)
            .order('position');
        fullData['items'] = itemsRows;
      }

      return SessionModel.fromJson(fullData);
    } on Failure {
      rethrow;
    } on Object catch (e, st) {
      _throwMappedSupabaseFailure(
        e,
        st,
        code: 'session_fetch_failed',
        fallbackMessage: 'Could not load session. Please try again.',
        context: 'session_fetch_failed',
      );
    }
  }

  /// Fetch participants in a session.
  Future<List<ParticipantModel>> fetchParticipants(String sessionId) async {
    try {
      final rows = await _supabaseClient
          .from('session_participants')
          .select(_participantColumns)
          .eq('session_id', sessionId)
          .order('joined_at');

      return (rows as List<dynamic>)
          .map((r) => ParticipantModel.fromJson(r as Map<String, dynamic>))
          .toList();
    } on Object catch (e, st) {
      _throwMappedSupabaseFailure(
        e,
        st,
        code: 'participants_fetch_failed',
        fallbackMessage: 'Could not load participants. Please try again.',
        context: 'participants_fetch_failed',
      );
    }
  }

  /// Fetch all active item claims for a session.
  Future<List<ClaimModel>> fetchClaims(String sessionId) async {
    try {
      final rows = await _supabaseClient
          .from('item_claims')
          .select(_claimColumns)
          .eq('session_id', sessionId);

      return (rows as List<dynamic>)
          .map((r) => ClaimModel.fromJson(r as Map<String, dynamic>))
          .toList();
    } on Object catch (e, st) {
      _throwMappedSupabaseFailure(
        e,
        st,
        code: 'claims_fetch_failed',
        fallbackMessage: 'Could not load item selections. Please try again.',
        context: 'claims_fetch_failed',
      );
    }
  }

  /// Fetch settlement rows for a session.
  Future<List<SettlementModel>> fetchSettlements(String sessionId) async {
    try {
      final rows = await _supabaseClient
          .from('participant_settlements')
          .select(_settlementColumns)
          .eq('session_id', sessionId);

      return (rows as List<dynamic>)
          .map((r) => SettlementModel.fromJson(r as Map<String, dynamic>))
          .toList();
    } on Object catch (e, st) {
      _throwMappedSupabaseFailure(
        e,
        st,
        code: 'settlements_fetch_failed',
        fallbackMessage: 'Could not load settlements. Please try again.',
        context: 'settlements_fetch_failed',
      );
    }
  }

  /// Direct-path claim insertion guarded by database RLS and triggers.
  /// Treats PostgreSQL unique violation (`23505` on `(item_id, participant_id)`)
  /// as an idempotent success so rapid retries never surface spurious errors.
  Future<void> claimItem({
    required String sessionId,
    required String itemId,
    required String participantId,
  }) async {
    try {
      await _supabaseClient.from('item_claims').insert({
        'session_id': sessionId,
        'item_id': itemId,
        'participant_id': participantId,
      });
    } on PostgrestException catch (e, st) {
      if (e.code == '23505') {
        return;
      }
      _throwMappedSupabaseFailure(
        e,
        st,
        code: 'claim_rejected',
        fallbackMessage: 'Claim could not be saved. Please try again.',
        context: 'claim_rejected',
      );
    } on Object catch (e, st) {
      _throwMappedSupabaseFailure(
        e,
        st,
        code: 'claim_rejected',
        fallbackMessage: 'Claim could not be saved. Please try again.',
        context: 'claim_rejected',
      );
    }
  }

  /// Direct-path claim removal guarded by database RLS.
  Future<void> unclaimItem({
    required String sessionId,
    required String itemId,
    required String participantId,
  }) async {
    try {
      await _supabaseClient.from('item_claims').delete().match({
        'session_id': sessionId,
        'item_id': itemId,
        'participant_id': participantId,
      });
    } on Object catch (e, st) {
      _throwMappedSupabaseFailure(
        e,
        st,
        code: 'unclaim_rejected',
        fallbackMessage: 'Claim removal could not be saved. Please try again.',
        context: 'unclaim_rejected',
      );
    }
  }

  /// Atomic RPC: freezes current user's selections and auto-advances to reviewing if last.
  Future<void> completeMySelection(String sessionId) async {
    try {
      await _supabaseClient.rpc<void>(
        'complete_my_selection',
        params: {'p_session_id': sessionId},
      );
    } on Object catch (e, st) {
      _throwMappedSupabaseFailure(
        e,
        st,
        code: 'complete_selection_failed',
        fallbackMessage: 'Could not complete selection. Please try again.',
        context: 'complete_selection_failed',
      );
    }
  }

  // SECURITY (STANDARDS.md §15.4): Log scrubbed diagnostics internally and
  // map known Postgres codes to safe user-facing messages — never leak raw DB errors.
  Never _throwMappedSupabaseFailure(
    Object error,
    StackTrace stackTrace, {
    required String code,
    required String fallbackMessage,
    required String context,
  }) {
    final pgCode = error is PostgrestException ? error.code : null;
    AppLogger.recordError(
      error,
      stackTrace,
      context: context,
      extras: pgCode != null
          ? <String, Object?>{'pg_code': pgCode}
          : const <String, Object?>{},
    );
    final message = switch (pgCode) {
      'P0001' => 'Your selection is locked.',
      'P0008' => 'You have already finished selecting.',
      'P0009' => 'Shared fees are split automatically.',
      '42501' => 'You do not have permission for this action.',
      _ => fallbackMessage,
    };
    throw Failure(code: code, message: message);
  }
}
