/// Single payout method type chosen by the host for a finalized session.
enum PayoutMethodType {
  upiId,
  upiPhone;

  static PayoutMethodType? fromString(String? value) {
    switch (value?.toLowerCase()) {
      case 'upi_id':
        return PayoutMethodType.upiId;
      case 'upi_phone':
        return PayoutMethodType.upiPhone;
      default:
        return null;
    }
  }

  String toApiString() {
    switch (this) {
      case PayoutMethodType.upiId:
        return 'upi_id';
      case PayoutMethodType.upiPhone:
        return 'upi_phone';
    }
  }
}

/// Server-supplied single payout method hand-off payload (STANDARDS.md §11.2).
///
/// NPCI blocks unverified P2P `upi://pay` deep links, so the client copies the
/// single chosen identifier ([payoutMethodValue]) and opens a UPI app's home screen.
class PaymentIntentModel {
  const new({
    required this.amountPaise,
    required this.formattedAmount,
    required this.payeeName,
    required this.referenceCode,
    this.payoutMethodType,
    this.payoutMethodValue,
  });

  factory fromJson(Map<String, dynamic> json) {
    final rawAmount = json['amount_paise'];
    if (rawAmount is! int) {
      throw const FormatException('amount_paise must be an integer.');
    }
    return PaymentIntentModel(
      payoutMethodType: PayoutMethodType.fromString(
        json['payout_method_type'] as String?,
      ),
      payoutMethodValue: json['payout_method_value'] as String?,
      amountPaise: rawAmount,
      formattedAmount: (json['formatted_amount'] ?? '') as String,
      payeeName: (json['payee_name'] ?? '') as String,
      referenceCode: (json['reference_code'] ?? '') as String,
    );
  }

  final PayoutMethodType? payoutMethodType;
  final String? payoutMethodValue;
  final int amountPaise;
  final String formattedAmount;
  final String payeeName;
  final String referenceCode;

  bool get hasHostPayoutDetails =>
      payoutMethodType != null &&
      (payoutMethodValue?.trim().isNotEmpty ?? false);
}
