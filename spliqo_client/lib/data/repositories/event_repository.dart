// DEFERRED: Events & Group Trips is marked Coming Soon and gated behind eventsFeatureEnabledProvider.
import 'package:spliqo/data/datasources/api_client.dart';
import 'package:spliqo/domain/models/event_models.dart';

/// Backend-only repository for Phase 4 Multi-Expense Events & Debt Simplification.
class EventRepository {
  new({required this._apiClient});

  final ApiClient _apiClient;

  Future<EventsHubModel> fetchHub() async {
    final res = await _apiClient.get('/events');
    return EventsHubModel.fromJson(res);
  }

  Future<EventDetailModel> createEvent({
    required String title,
    required String iconKey,
    required bool simplifyDebts,
    required String hostDisplayName,
    List<({String displayName, String phoneNumber})> members = const [],
    String? idempotencyKey,
  }) async {
    final res = await _apiClient.post(
      '/events',
      body: {
        'title': title,
        'icon_key': iconKey,
        'simplify_debts': simplifyDebts,
        'host_display_name': hostDisplayName,
        'members': [
          for (final m in members)
            {'display_name': m.displayName, 'phone_number': m.phoneNumber},
        ],
      },
      idempotencyKey: idempotencyKey,
    );
    return EventDetailModel.fromJson(res);
  }

  Future<EventDetailModel> fetchEventDetail(String eventId) async {
    final res = await _apiClient.get('/events/$eventId');
    return EventDetailModel.fromJson(res);
  }

  Future<EventDetailModel> updateEvent({
    required String eventId,
    String? title,
    String? iconKey,
    bool? simplifyDebts,
  }) async {
    final res = await _apiClient.patch(
      '/events/$eventId',
      body: {
        if (title != null) 'title': title,
        if (iconKey != null) 'icon_key': iconKey,
        if (simplifyDebts != null) 'simplify_debts': simplifyDebts,
      },
    );
    return EventDetailModel.fromJson(res);
  }

  Future<void> cancelEvent(String eventId) async {
    await _apiClient.delete('/events/$eventId');
  }

  Future<EventDetailModel> addMembers({
    required String eventId,
    required List<({String displayName, String phoneNumber})> members,
  }) async {
    final res = await _apiClient.post(
      '/events/$eventId/members',
      body: {
        'members': [
          for (final m in members)
            {'display_name': m.displayName, 'phone_number': m.phoneNumber},
        ],
      },
    );
    return EventDetailModel.fromJson(res);
  }

  Future<EventDetailModel> removeMember({
    required String eventId,
    required String memberId,
  }) async {
    final res = await _apiClient.delete('/events/$eventId/members/$memberId');
    return EventDetailModel.fromJson(res);
  }

  Future<EventInviteModel> createInvite(String eventId) async {
    final res = await _apiClient.post('/events/$eventId/invites', body: {});
    return EventInviteModel.fromJson(res);
  }

  Future<EventInvitePreviewModel> previewInvite(String token) async {
    final res = await _apiClient.get(
      '/events/invites/preview',
      queryParameters: {'token': token},
    );
    return EventInvitePreviewModel.fromJson(res);
  }

  Future<({String eventId, String memberId, bool alreadyMember})> joinEvent({
    required String token,
    String? displayName,
  }) async {
    final res = await _apiClient.post(
      '/events/join',
      body: {
        'token': token,
        if (displayName != null && displayName.trim().isNotEmpty)
          'display_name': displayName.trim(),
      },
    );
    return (
      eventId: res['event_id'] as String,
      memberId: res['member_id'] as String,
      alreadyMember: res['already_member'] as bool? ?? false,
    );
  }

  Future<EventDetailModel> attachSession({
    required String eventId,
    required String sessionId,
  }) async {
    final res = await _apiClient.post(
      '/events/$eventId/sessions',
      body: {'session_id': sessionId},
    );
    return EventDetailModel.fromJson(res);
  }

  Future<EventDetailModel> detachSession({
    required String eventId,
    required String sessionId,
  }) async {
    final res = await _apiClient.delete('/events/$eventId/sessions/$sessionId');
    return EventDetailModel.fromJson(res);
  }

  Future<void> settleEvent({
    required String eventId,
    String? idempotencyKey,
  }) async {
    await _apiClient.post(
      '/events/$eventId/settle',
      body: {},
      idempotencyKey: idempotencyKey,
    );
  }

  Future<EventDetailModel> reopenEvent(String eventId) async {
    final res = await _apiClient.post('/events/$eventId/reopen', body: {});
    return EventDetailModel.fromJson(res);
  }

  Future<EventPaymentIntentModel> getSettlementPaymentIntent({
    required String eventId,
    required String settlementId,
  }) async {
    final res = await _apiClient.get(
      '/events/$eventId/settlements/$settlementId/payment-intent',
    );
    return EventPaymentIntentModel.fromJson(res);
  }

  Future<EventSettlementModel> markSettlementPaid({
    required String eventId,
    required String settlementId,
  }) async {
    final res = await _apiClient.post(
      '/events/$eventId/settlements/$settlementId/mark-paid',
      body: {},
    );
    return EventSettlementModel.fromJson(res);
  }

  Future<EventSettlementModel> confirmSettlement({
    required String eventId,
    required String settlementId,
    required String action,
  }) async {
    final res = await _apiClient.post(
      '/events/$eventId/settlements/$settlementId/confirm',
      body: {'action': action},
    );
    return EventSettlementModel.fromJson(res);
  }
}
