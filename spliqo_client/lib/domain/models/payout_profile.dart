import 'package:flutter/foundation.dart';

/// Immutable representation of the user's payout profile (phone + up to 5 UPI IDs).
@immutable
class PayoutProfileModel {
  const new({required this.upiIds, this.phoneNumber, this.maskedPhoneNumber});

  factory fromJson(Map<String, dynamic> json) {
    final rawUpis = json['upi_ids'];
    final parsedUpis = rawUpis is List
        ? rawUpis.whereType<String>().toList(growable: false)
        : const <String>[];
    return PayoutProfileModel(
      phoneNumber: json['phone_number'] as String?,
      maskedPhoneNumber: json['masked_phone_number'] as String?,
      upiIds: parsedUpis,
    );
  }

  final String? phoneNumber;
  final String? maskedPhoneNumber;
  final List<String> upiIds;

  /// Returns the bare 10-digit Indian mobile number when stored as +91XXXXXXXXXX.
  String get tenDigitMobile {
    final raw = (phoneNumber ?? '').trim();
    if (raw.startsWith('+91') && raw.length == 13) {
      return raw.substring(3);
    }
    return raw;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'phone_number': phoneNumber,
    'masked_phone_number': maskedPhoneNumber,
    'upi_ids': upiIds,
  };
}
