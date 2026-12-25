import 'package:spliqo/data/datasources/api_client.dart';
import 'package:spliqo/domain/models/payment_intent.dart';
import 'package:spliqo/domain/models/payout_profile.dart';
import 'package:spliqo/domain/models/session.dart';

/// Repository managing payment intents, preference updates, and host confirmations.
class PaymentRepository {
  new({required this._apiClient});

  final ApiClient _apiClient;

  /// Fetch server-supplied host payout hand-off details (STANDARDS.md §11.2).
  Future<PaymentIntentModel> getPaymentIntent(String sessionId) async {
    final response = await _apiClient.get(
      '/sessions/$sessionId/payment-intent',
    );
    return PaymentIntentModel.fromJson(response);
  }

  /// Update payment preference (pay_to_host, pay_restaurant, or pay_later).
  Future<SettlementModel> updatePaymentPreference({
    required String sessionId,
    required PayPreference preference,
  }) async {
    final response = await _apiClient.patch(
      '/sessions/$sessionId/payment-preference',
      body: {'preference': preference.toApiString()},
    );
    return SettlementModel.fromJson(response);
  }

  /// Participant marks 'I have paid' for host confirmation.
  Future<SettlementModel> markPaymentPending(
    String sessionId, {
    String? idempotencyKey,
  }) async {
    final response = await _apiClient.post(
      '/sessions/$sessionId/payment-pending',
      idempotencyKey: idempotencyKey,
    );
    return SettlementModel.fromJson(response);
  }

  /// Host confirms receipt (confirm_paid) or rejects back to unpaid (reject_unpaid).
  Future<SettlementModel> confirmPayment({
    required String sessionId,
    required String targetParticipantId,
    required String action,
    String? idempotencyKey,
  }) async {
    final response = await _apiClient.post(
      '/sessions/$sessionId/payment-confirm',
      body: {'target_participant_id': targetParticipantId, 'action': action},
      idempotencyKey: idempotencyKey,
    );
    return SettlementModel.fromJson(response);
  }

  /// Fetch the authenticated user's payout phone number and up to 5 UPI IDs.
  Future<PayoutProfileModel> getPayoutProfile() async {
    final response = await _apiClient.get('/payout-profile');
    return PayoutProfileModel.fromJson(response);
  }

  /// Atomically save the authenticated user's UPI mobile number and 1..5 UPI IDs.
  Future<PayoutProfileModel> savePayoutProfile({
    required String phoneNumber,
    required List<String> upiIds,
    String? idempotencyKey,
  }) async {
    final response = await _apiClient.put(
      '/payout-profile',
      body: <String, dynamic>{'phone_number': phoneNumber, 'upi_ids': upiIds},
      idempotencyKey: idempotencyKey,
    );
    return PayoutProfileModel.fromJson(response);
  }
}
