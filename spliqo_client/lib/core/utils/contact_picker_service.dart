import 'package:flutter/foundation.dart';
import 'package:flutter_contacts/flutter_contacts.dart';

/// Outcome of requesting and reading device contacts locally.
enum ContactPickStatus { granted, denied, permanentlyDenied, error }

/// Minimal local contact record (display name + normalized E.164 phone number).
@immutable
class ContactPerson {
  const new({required this.displayName, required this.phoneNumber});

  final String displayName;
  final String phoneNumber;
}

/// Result returned when loading device contacts.
@immutable
class ContactPickResult {
  const new({required this.status, this.contacts = const <ContactPerson>[]});

  final ContactPickStatus status;
  final List<ContactPerson> contacts;

  bool get isGranted => status == ContactPickStatus.granted;
}

final RegExp _stripPhoneCharsRe = RegExp(r'[\s\-().]+');
final RegExp _indianTenDigitRe = RegExp(r'^[6-9]\d{9}$');
final RegExp _indianZeroPrefixRe = RegExp(r'^0([6-9]\d{9})$');
final RegExp _indian91PrefixRe = RegExp(r'^91([6-9]\d{9})$');
final RegExp _e164Re = RegExp(r'^\+[1-9]\d{6,14}$');
final RegExp _indianE164Re = RegExp(r'^\+91[6-9]\d{9}$');

/// Normalizes a raw contact or typed phone number to E.164, or `null` if invalid.
String? normalizeContactPhone(String raw) {
  var compact = raw.trim().replaceAll(_stripPhoneCharsRe, '');
  if (compact.isEmpty) {
    return null;
  }
  final zeroMatch = _indianZeroPrefixRe.firstMatch(compact);
  if (zeroMatch != null) {
    compact = '+91${zeroMatch.group(1)}';
  } else if (_indianTenDigitRe.hasMatch(compact)) {
    compact = '+91$compact';
  } else {
    final prefixMatch = _indian91PrefixRe.firstMatch(compact);
    if (prefixMatch != null) {
      compact = '+91${prefixMatch.group(1)}';
    }
  }
  if (compact.startsWith('+91') && !_indianE164Re.hasMatch(compact)) {
    return null;
  }
  return _e164Re.hasMatch(compact) ? compact : null;
}

/// Abstract service so widget tests can inject deterministic contacts.
abstract class ContactPickerService {
  const new();

  Future<ContactPickResult> loadContacts();

  Future<void> openSettings();
}

/// Device implementation backed by `flutter_contacts` v2 (read-only).
///
/// SECURITY: Reads only `name` and `phone`. Phone numbers are sent over TLS
/// only when the user explicitly selects a contact to match via server-side
/// HMAC blind index — plaintext numbers are never stored on the server.
class DeviceContactPickerService extends ContactPickerService {
  const new();

  @override
  Future<ContactPickResult> loadContacts() async {
    try {
      final status = await FlutterContacts.permissions.request(
        PermissionType.read,
      );
      if (status == PermissionStatus.permanentlyDenied ||
          status == PermissionStatus.restricted) {
        return const ContactPickResult(
          status: ContactPickStatus.permanentlyDenied,
        );
      }
      if (status != PermissionStatus.granted &&
          status != PermissionStatus.limited) {
        return const ContactPickResult(status: ContactPickStatus.denied);
      }

      final rawContacts = await FlutterContacts.getAll(
        properties: const {ContactProperty.name, ContactProperty.phone},
      );
      final seenPhones = <String>{};
      final people = <ContactPerson>[];

      for (final c in rawContacts) {
        final rawName = (c.displayName ?? '').trim();
        if (rawName.isEmpty || c.phones.isEmpty) {
          continue;
        }
        String? normalizedPhone;
        for (final phone in c.phones) {
          normalizedPhone = normalizeContactPhone(phone.number);
          if (normalizedPhone != null) {
            break;
          }
        }
        if (normalizedPhone == null || !seenPhones.add(normalizedPhone)) {
          continue;
        }
        final cappedName = rawName.length > 40
            ? rawName.substring(0, 40).trim()
            : rawName;
        if (cappedName.isEmpty) {
          continue;
        }
        people.add(
          ContactPerson(displayName: cappedName, phoneNumber: normalizedPhone),
        );
      }

      people.sort(
        (a, b) =>
            a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()),
      );
      return ContactPickResult(
        status: ContactPickStatus.granted,
        contacts: people,
      );
    } on Object {
      return const ContactPickResult(status: ContactPickStatus.error);
    }
  }

  @override
  Future<void> openSettings() => FlutterContacts.permissions.openSettings();
}
