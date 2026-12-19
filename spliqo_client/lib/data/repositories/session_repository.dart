import 'package:spliqo/core/errors/failures.dart';
import 'package:spliqo/core/utils/receipt_image_service.dart';
import 'package:spliqo/data/datasources/api_client.dart';
import 'package:spliqo/domain/models/parse_receipt_result.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Repository managing sessions, bill items, item claims, and participants.
/// Implements Two-Path Architecture: Direct Path (Supabase) + Backend Path (FastAPI).
class SessionRepository {
  new({required this._apiClient, required this._supabaseClient});

  final ApiClient _apiClient;
  final SupabaseClient _supabaseClient;

  // ---------------------------------------------------------------------------
  // Backend Path Operations (FastAPI)
  // ---------------------------------------------------------------------------

  /// Upload receipt image and parse via Gemini Vision (Screen 1).
  Future<Map<String, dynamic>> parseReceipt({
    required List<int> imageBytes,
    required String filename,
    required String hostDisplayName,
  }) async {
    return await _apiClient.postMultipart(
      '/sessions/parse',
      fileBytes: imageBytes,
      filename: filename,
      fieldName: 'file',
      fields: {'host_display_name': hostDisplayName},
    );
  }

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

  /// Host activates draft session -> active (Screen 1 CTA).
  Future<SessionModel> activateSession(String sessionId) async {
    final response = await _apiClient.post('/sessions/$sessionId/activate');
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

  /// Host authoritatively finalizes session and settles shares (Screen 3 CTA).
  Future<Map<String, dynamic>> finalizeSession(String sessionId) async {
    return await _apiClient.post('/sessions/$sessionId/finalize');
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
          .select(
            'id, host_id, title, currency, subtotal_paise, tax_paise, '
            'service_charge_paise, discount_paise, round_off_paise, '
            'total_paise, status, revision, bill_metadata, created_at, updated_at',
          )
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

  /// Fetch full session details directly through RLS.
  Future<SessionModel> fetchSession(String sessionId) async {
    try {
      final sessionRow = await _supabaseClient
          .from('sessions')
          .select()
          .eq('id', sessionId)
          .single();

      final itemsRows = await _supabaseClient
          .from('bill_items')
          .select()
          .eq('session_id', sessionId)
          .order('position');

      final fullData = Map<String, dynamic>.from(sessionRow);
      fullData['items'] = itemsRows;
      return SessionModel.fromJson(fullData);
    } catch (e) {
      throw Failure(
        code: 'session_fetch_failed',
        message: 'Could not fetch session: $e',
      );
    }
  }

  /// Fetch participants in a session.
  Future<List<ParticipantModel>> fetchParticipants(String sessionId) async {
    try {
      final rows = await _supabaseClient
          .from('session_participants')
          .select()
          .eq('session_id', sessionId)
          .order('joined_at');

      return (rows as List<dynamic>)
          .map((r) => ParticipantModel.fromJson(r as Map<String, dynamic>))
          .toList();
    } catch (e) {
      throw Failure(
        code: 'participants_fetch_failed',
        message: 'Could not fetch participants: $e',
      );
    }
  }

  /// Fetch all active item claims for a session.
  Future<List<ClaimModel>> fetchClaims(String sessionId) async {
    try {
      final rows = await _supabaseClient
          .from('item_claims')
          .select()
          .eq('session_id', sessionId);

      return (rows as List<dynamic>)
          .map((r) => ClaimModel.fromJson(r as Map<String, dynamic>))
          .toList();
    } catch (e) {
      throw Failure(
        code: 'claims_fetch_failed',
        message: 'Could not fetch claims: $e',
      );
    }
  }

  /// Fetch settlement rows for a session.
  Future<List<SettlementModel>> fetchSettlements(String sessionId) async {
    try {
      final rows = await _supabaseClient
          .from('participant_settlements')
          .select()
          .eq('session_id', sessionId);

      return (rows as List<dynamic>)
          .map((r) => SettlementModel.fromJson(r as Map<String, dynamic>))
          .toList();
    } catch (e) {
      throw Failure(
        code: 'settlements_fetch_failed',
        message: 'Could not fetch settlements: $e',
      );
    }
  }

  /// Direct-path claim insertion guarded by database RLS and triggers.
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
    } catch (e) {
      throw Failure(
        code: 'claim_rejected',
        message: 'Claim could not be saved: $e',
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
    } catch (e) {
      throw Failure(
        code: 'unclaim_rejected',
        message: 'Claim removal could not be saved: $e',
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
    } catch (e) {
      throw Failure(
        code: 'complete_selection_failed',
        message: 'Could not complete selection: $e',
      );
    }
  }
}
