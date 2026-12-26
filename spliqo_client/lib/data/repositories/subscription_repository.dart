import 'package:spliqo/core/utils/receipt_image_service.dart';
import 'package:spliqo/data/datasources/api_client.dart';
import 'package:spliqo/domain/models/payment_intent.dart';
import 'package:spliqo/domain/models/subscription_models.dart';

/// Backend repository for Phase 3 Subscriptions (templates, cycles, overdue bundles).
class SubscriptionRepository {
  new({required this._apiClient});

  final ApiClient _apiClient;

  Future<SubscriptionsHubModel> fetchHub() async {
    final response = await _apiClient.get('/subscriptions/hub');
    return SubscriptionsHubModel.fromJson(response);
  }

  Future<TemplateDetailModel> fetchTemplateDetail(String templateId) async {
    final response = await _apiClient.get(
      '/subscriptions/templates/$templateId',
    );
    return TemplateDetailModel.fromJson(response);
  }

  Future<TemplateDetailModel> createTemplate({
    required String title,
    required String iconKey,
    required SubscriptionAmountMode mode,
    required SubscriptionSplitRule splitRule,
    required SubscriptionCadence cadence,
    required int billingDay,
    required List<DraftRecurringMember> members,
    int? defaultAmountPaise,
    bool spawnFirstCycleNow = false,
    bool isDraft = false,
    PayoutMethodType? payoutMethodType,
    String? payoutMethodValue,
    String? idempotencyKey,
  }) async {
    final body = <String, dynamic>{
      'title': title,
      'icon_key': iconKey,
      'mode': mode.toApiString(),
      'split_rule': splitRule.toApiString(),
      if (mode == SubscriptionAmountMode.fixed && defaultAmountPaise != null)
        'default_amount_paise': defaultAmountPaise,
      'cadence': cadence.toApiString(),
      'billing_day': billingDay,
      'spawn_first_cycle_now': spawnFirstCycleNow,
      'is_draft': isDraft,
      'members': [for (final m in members) m.toApiJson(splitRule)],
      if (payoutMethodType != null &&
          payoutMethodValue != null &&
          payoutMethodValue.trim().isNotEmpty)
        'payout_method': {
          'method_type': payoutMethodType.toApiString(),
          'value': payoutMethodValue.trim(),
        },
    };
    final response = await _apiClient.post(
      '/subscriptions/templates',
      body: body,
      idempotencyKey: idempotencyKey,
    );
    return TemplateDetailModel.fromJson(response);
  }

  Future<TemplateDetailModel> updateTemplate({
    required String templateId,
    String? title,
    String? iconKey,
    SubscriptionSplitRule? splitRule,
    int? defaultAmountPaise,
    SubscriptionCadence? cadence,
    int? billingDay,
    bool? isActive,
    bool? isDraft,
    bool spawnFirstCycleNow = false,
    List<DraftRecurringMember>? members,
    List<String>? removedMemberIds,
    PayoutMethodType? payoutMethodType,
    String? payoutMethodValue,
  }) async {
    final body = <String, dynamic>{
      'title': ?title,
      'icon_key': ?iconKey,
      if (splitRule != null) 'split_rule': splitRule.toApiString(),
      'default_amount_paise': ?defaultAmountPaise,
      if (cadence != null) 'cadence': cadence.toApiString(),
      'billing_day': ?billingDay,
      'is_active': ?isActive,
      'is_draft': ?isDraft,
      if (spawnFirstCycleNow) 'spawn_first_cycle_now': true,
      if (members != null && splitRule != null)
        'members': [for (final m in members) m.toApiJson(splitRule)],
      'removed_member_ids': ?removedMemberIds,
      if (payoutMethodType != null &&
          payoutMethodValue != null &&
          payoutMethodValue.trim().isNotEmpty)
        'payout_method': {
          'method_type': payoutMethodType.toApiString(),
          'value': payoutMethodValue.trim(),
        },
    };
    final response = await _apiClient.patch(
      '/subscriptions/templates/$templateId',
      body: body,
    );
    return TemplateDetailModel.fromJson(response);
  }

  Future<Map<String, dynamic>> runCycleNow({
    required String templateId,
    String? idempotencyKey,
  }) async {
    return await _apiClient.post(
      '/subscriptions/templates/$templateId/run-now',
      idempotencyKey: idempotencyKey,
    );
  }

  Future<Map<String, dynamic>> endTemplate({required String templateId}) async {
    return await _apiClient.post('/subscriptions/templates/$templateId/end');
  }

  Future<void> deleteDraftTemplate({required String templateId}) async {
    await _apiClient.delete('/subscriptions/templates/$templateId');
  }

  Future<ParsedUtilityBillModel> parseUtilityBill({
    required String sessionId,
    required List<ReceiptDocumentFile> documents,
  }) async {
    final response = await _apiClient.postMultipartFiles(
      '/subscriptions/cycles/$sessionId/parse-bill',
      files: documents
          .map(
            (doc) => MultipartUploadFile(
              bytes: doc.bytes,
              filename: doc.filename,
              mimeType: doc.mimeType,
            ),
          )
          .toList(),
    );
    return ParsedUtilityBillModel.fromJson(response);
  }

  Future<Map<String, dynamic>> finalizeVariableCycle({
    required String sessionId,
    required int totalPaise,
    Map<String, String> billMetadata = const <String, String>{},
    Map<String, int> weightOverrides = const <String, int>{},
    PayoutMethodType? payoutMethodType,
    String? payoutMethodValue,
    String? idempotencyKey,
  }) async {
    final body = <String, dynamic>{
      'total_paise': totalPaise,
      'bill_metadata': billMetadata,
      'weight_overrides': [
        for (final entry in weightOverrides.entries)
          {'participant_id': entry.key, 'weight': entry.value},
      ],
      if (payoutMethodType != null &&
          payoutMethodValue != null &&
          payoutMethodValue.trim().isNotEmpty)
        'payout_method': {
          'method_type': payoutMethodType.toApiString(),
          'value': payoutMethodValue.trim(),
        },
    };
    return await _apiClient.post(
      '/subscriptions/cycles/$sessionId/finalize-variable',
      body: body,
      idempotencyKey: idempotencyKey,
    );
  }

  Future<Map<String, dynamic>> overrideCyclePayer({
    required String sessionId,
    required String newPayerParticipantId,
    PayoutMethodType? payoutMethodType,
    String? payoutMethodValue,
  }) async {
    return await _apiClient.post(
      '/subscriptions/cycles/$sessionId/override-payer',
      body: {
        'new_payer_participant_id': newPayerParticipantId,
        if (payoutMethodType != null &&
            payoutMethodValue != null &&
            payoutMethodValue.trim().isNotEmpty)
          'payout_method': {
            'method_type': payoutMethodType.toApiString(),
            'value': payoutMethodValue.trim(),
          },
      },
    );
  }

  Future<CombinedPaymentIntentModel> fetchCombinedPaymentIntent({
    required List<String> sessionIds,
  }) async {
    final response = await _apiClient.post(
      '/subscriptions/overdue/payment-intent',
      body: {'session_ids': sessionIds},
    );
    return CombinedPaymentIntentModel.fromJson(response);
  }

  Future<void> markCombinedPaymentsPending({
    required List<String> sessionIds,
    String? idempotencyKey,
  }) async {
    await _apiClient.post(
      '/subscriptions/overdue/mark-pending',
      body: {'session_ids': sessionIds},
      idempotencyKey: idempotencyKey,
    );
  }

  Future<void> confirmCombinedPayments({
    required String action,
    required List<HostPendingCycleRef> items,
    String? idempotencyKey,
  }) async {
    await _apiClient.post(
      '/subscriptions/overdue/confirm',
      body: {
        'action': action,
        'items': [
          for (final item in items)
            {
              'session_id': item.sessionId,
              'participant_id': item.participantId,
            },
        ],
      },
      idempotencyKey: idempotencyKey,
    );
  }

  Future<({String templateId, String inviteToken, DateTime? expiresAt})>
  createTemplateInvite({
    required String templateId,
    bool revokePrevious = false,
  }) async {
    final response = await _apiClient.post(
      '/subscriptions/templates/$templateId/invites',
      body: {'revoke_previous': revokePrevious},
    );
    final rawExp = response['expires_at'];
    return (
      templateId: response['template_id'] as String,
      inviteToken: response['invite_token'] as String,
      expiresAt: rawExp is String ? DateTime.tryParse(rawExp) : null,
    );
  }

  Future<int> revokeTemplateInvites({required String templateId}) async {
    final response = await _apiClient.post(
      '/subscriptions/templates/$templateId/invites/revoke',
    );
    return response['revoked_count'] as int? ?? 0;
  }

  Future<SubscriptionInvitePreviewModel> previewTemplateInvite({
    required String inviteToken,
  }) async {
    final response = await _apiClient.post(
      '/subscriptions/invites/preview',
      body: {'invite_token': inviteToken},
    );
    return SubscriptionInvitePreviewModel.fromJson(response);
  }

  Future<
    ({String templateId, String memberId, String title, bool alreadyMember})
  >
  joinTemplate({required String inviteToken, String? displayName}) async {
    final response = await _apiClient.post(
      '/subscriptions/join',
      body: {
        'invite_token': inviteToken,
        if (displayName != null && displayName.trim().isNotEmpty)
          'display_name': displayName.trim(),
      },
    );
    return (
      templateId: response['template_id'] as String,
      memberId: response['member_id'] as String,
      title: response['title'] as String? ?? 'Subscription',
      alreadyMember: response['already_member'] as bool? ?? false,
    );
  }
}
