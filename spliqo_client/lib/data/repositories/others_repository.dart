import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spliqo/core/utils/receipt_image_service.dart';
import 'package:spliqo/data/datasources/api_client.dart';
import 'package:spliqo/domain/models/event_models.dart';
import 'package:spliqo/domain/models/event_ticket_models.dart';
import 'package:spliqo/domain/models/parse_receipt_result.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/state/session_providers.dart';

final Provider<OthersRepository> othersRepositoryProvider =
    Provider<OthersRepository>((ref) {
      return OthersRepository(apiClient: ref.watch(apiClientProvider));
    });

/// Repository for Phase 4 Casual Purchases, Event Ticket OCR, and multi-payer
/// checkout transfers (kept separate so existing `SessionRepository` fakes
/// stay 100% compatible).
class OthersRepository {
  new({required this._apiClient});

  final ApiClient _apiClient;

  Future<ParseReceiptResult> parsePurchaseReceipt({
    required List<ReceiptDocumentFile> documents,
    required String hostDisplayName,
    String category = 'other_purchase',
    String? eventId,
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
      fields: {
        'host_display_name': hostDisplayName,
        'category': category,
        if (eventId != null && eventId.isNotEmpty) 'event_id': eventId,
      },
      idempotencyKey: idempotencyKey,
    );
    return ParseReceiptResult.fromJson(response);
  }

  Future<ParseEventTicketResult> parseEventTickets({
    required List<ReceiptDocumentFile> documents,
    List<Map<String, dynamic>> existingFingerprints = const [],
    String? idempotencyKey,
  }) async {
    final fields = existingFingerprints.isEmpty
        ? const <String, String>{}
        : {'existing_fingerprints': jsonEncode(existingFingerprints)};
    final response = await _apiClient.postMultipartFiles(
      '/sessions/parse-event-ticket',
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
    return ParseEventTicketResult.fromJson(response);
  }

  Future<({SessionModel session, List<SessionTransferModel> transfers})>
  createQuickSplit(
    Map<String, dynamic> payload, {
    String? idempotencyKey,
  }) async {
    final response = await _apiClient.post(
      '/sessions/quick-split',
      body: payload,
      idempotencyKey: idempotencyKey,
    );
    final session = SessionModel.fromJson(
      response['session'] as Map<String, dynamic>,
    );
    final transfers =
        (response['transfers'] as List<dynamic>? ?? const <dynamic>[])
            .map(
              (t) => SessionTransferModel.fromJson(t as Map<String, dynamic>),
            )
            .toList();
    return (session: session, transfers: transfers);
  }

  Future<List<SessionPayerModel>> fetchSessionPayers(String sessionId) async {
    final list = await _apiClient.getList('/sessions/$sessionId/payers');
    return list
        .map((e) => SessionPayerModel.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<List<SessionPayerModel>> updateSessionPayers({
    required String sessionId,
    required List<({String participantId, int paidPaise})> payers,
  }) async {
    final list = await _apiClient.putList(
      '/sessions/$sessionId/payers',
      body: {
        'payers': [
          for (final p in payers)
            {'participant_id': p.participantId, 'paid_paise': p.paidPaise},
        ],
      },
    );
    return list
        .map((e) => SessionPayerModel.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<List<SessionTransferModel>> fetchSessionTransfers(
    String sessionId,
  ) async {
    final list = await _apiClient.getList('/sessions/$sessionId/transfers');
    return list
        .map((e) => SessionTransferModel.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<EventPaymentIntentModel> getSessionTransferPaymentIntent({
    required String sessionId,
    required String transferId,
  }) async {
    final res = await _apiClient.get(
      '/sessions/$sessionId/transfers/$transferId/payment-intent',
    );
    return EventPaymentIntentModel.fromJson(res);
  }

  Future<SessionTransferModel> markSessionTransferPaid({
    required String sessionId,
    required String transferId,
  }) async {
    final res = await _apiClient.post(
      '/sessions/$sessionId/transfers/$transferId/mark-paid',
      body: {},
    );
    return SessionTransferModel.fromJson(res);
  }

  Future<SessionTransferModel> confirmSessionTransfer({
    required String sessionId,
    required String transferId,
    required String action,
  }) async {
    final res = await _apiClient.post(
      '/sessions/$sessionId/transfers/$transferId/confirm',
      body: {'action': action},
    );
    return SessionTransferModel.fromJson(res);
  }
}
