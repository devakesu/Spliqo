import 'package:flutter/foundation.dart';
import 'package:flutter_contacts/flutter_contacts.dart';

/// Outcome of requesting and reading device contact display names locally.
enum ContactPickStatus { granted, denied, permanentlyDenied, error }

/// Minimal local contact result — display names ONLY (never phone numbers or emails).
@immutable
class ContactPickResult {
  const new({required this.status, this.displayNames = const <String>[]});

  final ContactPickStatus status;
  final List<String> displayNames;

  bool get isGranted => status == ContactPickStatus.granted;
}

/// Abstract service so widget tests can inject deterministic contacts.
abstract class ContactPickerService {
  const new();

  Future<ContactPickResult> loadContactNames();

  Future<void> openSettings();
}

/// Device implementation backed by `flutter_contacts` v2 (read-only names only).
///
/// SECURITY: Reads only `ContactProperty.name`. Phone numbers, emails, and
/// address books are never read, cached, or transmitted to any server.
class DeviceContactPickerService extends ContactPickerService {
  const new();

  @override
  Future<ContactPickResult> loadContactNames() async {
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

      final contacts = await FlutterContacts.getAll(
        properties: const {ContactProperty.name},
      );
      final seenLower = <String>{};
      final names = <String>[];
      for (final c in contacts) {
        final raw = (c.displayName ?? '').trim();
        if (raw.isEmpty) {
          continue;
        }
        final capped = raw.length > 40 ? raw.substring(0, 40).trim() : raw;
        final lower = capped.toLowerCase();
        if (capped.isNotEmpty && seenLower.add(lower)) {
          names.add(capped);
        }
      }
      names.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      return ContactPickResult(
        status: ContactPickStatus.granted,
        displayNames: names,
      );
    } on Object {
      return const ContactPickResult(status: ContactPickStatus.error);
    }
  }

  @override
  Future<void> openSettings() => FlutterContacts.permissions.openSettings();
}
