import 'dart:async';

import 'package:flutter/material.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/contact_picker_service.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/presentation/widgets/participant_avatar.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';

/// Bottom sheet allowing the host to add participants with Name + Phone
/// (from device contacts or manual entry) to match existing Spliqo users
/// or save a blind-indexed placeholder for auto-linking when they join.
class ContactPickerSheet extends StatefulWidget {
  const new({
    required this.existingNamesLower,
    required this.maxAddCount,
    this.contactService = const DeviceContactPickerService(),
    this.autoLoadContacts = true,
    super.key,
  });

  final Set<String> existingNamesLower;
  final int maxAddCount;
  final ContactPickerService contactService;
  final bool autoLoadContacts;

  static Future<List<ContactPerson>?> show(
    BuildContext context, {
    required Set<String> existingNamesLower,
    required int maxAddCount,
    ContactPickerService contactService = const DeviceContactPickerService(),
    bool autoLoadContacts = true,
  }) {
    final colors = AppSemanticColors.of(context);
    return showModalBottomSheet<List<ContactPerson>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
      ),
      builder: (_) => ContactPickerSheet(
        existingNamesLower: existingNamesLower,
        maxAddCount: maxAddCount,
        contactService: contactService,
        autoLoadContacts: autoLoadContacts,
      ),
    );
  }

  @override
  State<ContactPickerSheet> createState() => _ContactPickerSheetState();
}

class _ContactPickerSheetState extends State<ContactPickerSheet> {
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _manualNameController = TextEditingController();
  final TextEditingController _manualPhoneController = TextEditingController();

  bool _loading = false;
  String? _manualError;
  ContactPickStatus? _permissionStatus;
  List<ContactPerson> _contacts = const <ContactPerson>[];
  final List<ContactPerson> _selected = <ContactPerson>[];
  final Set<String> _selectedPhones = <String>{};

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() => setState(() {}));
    if (widget.autoLoadContacts) {
      unawaited(_loadContacts());
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _manualNameController.dispose();
    _manualPhoneController.dispose();
    super.dispose();
  }

  Future<void> _loadContacts() async {
    if (_loading) {
      return;
    }
    setState(() => _loading = true);
    final result = await widget.contactService.loadContacts();
    if (!mounted) {
      return;
    }
    setState(() {
      _loading = false;
      _permissionStatus = result.status;
      _contacts = result.contacts;
    });
  }

  void _addManualPerson() {
    final rawName = _manualNameController.text.trim();
    final rawPhone = _manualPhoneController.text.trim();
    if (rawName.isEmpty) {
      setState(() => _manualError = 'Enter a name.');
      return;
    }
    final normalizedPhone = normalizeContactPhone(rawPhone);
    if (normalizedPhone == null) {
      setState(
        () => _manualError = 'Enter a valid 10-digit mobile or +91 number.',
      );
      return;
    }
    if (_selectedPhones.contains(normalizedPhone)) {
      setState(() => _manualError = 'That number is already selected.');
      return;
    }
    if (_selected.length >= widget.maxAddCount) {
      setState(() => _manualError = 'Participant limit reached.');
      return;
    }
    final capped = rawName.length > 40
        ? rawName.substring(0, 40).trim()
        : rawName;
    unawaited(HapticFeedbackService.selection());
    setState(() {
      _manualError = null;
      _selected.add(
        ContactPerson(displayName: capped, phoneNumber: normalizedPhone),
      );
      _selectedPhones.add(normalizedPhone);
      _manualNameController.clear();
      _manualPhoneController.clear();
    });
  }

  void _toggleContact(ContactPerson person) {
    unawaited(HapticFeedbackService.selection());
    setState(() {
      if (_selectedPhones.contains(person.phoneNumber)) {
        _selectedPhones.remove(person.phoneNumber);
        _selected.removeWhere((p) => p.phoneNumber == person.phoneNumber);
      } else if (_selected.length < widget.maxAddCount) {
        _selected.add(person);
        _selectedPhones.add(person.phoneNumber);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.85;
    final query = _searchController.text.trim().toLowerCase();
    final filtered = query.isEmpty
        ? _contacts
        : _contacts
              .where(
                (c) =>
                    c.displayName.toLowerCase().contains(query) ||
                    c.phoneNumber.contains(query),
              )
              .toList();

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(top: AppSpacing.sm + 2),
                  decoration: BoxDecoration(
                    color: colors.borderStrong,
                    borderRadius: AppRadius.roundedFull,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.md,
                  AppSpacing.sm,
                  AppSpacing.xs,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: colors.infoSoftBg,
                        borderRadius: AppRadius.roundedMd,
                        border: Border.all(color: colors.infoBorder),
                      ),
                      child: Icon(
                        Icons.group_add_rounded,
                        color: colors.infoFg,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm + 4),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Add Travellers',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: colors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            "We'll match Spliqo users automatically or let you share an invite link.",
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.textSecondary,
                              height: 1.3,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: () => Navigator.of(context).pop(),
                      style: IconButton.styleFrom(
                        minimumSize: const Size(48, 48),
                        foregroundColor: colors.textMuted,
                      ),
                      icon: const Icon(Icons.close_rounded, size: 22),
                    ),
                  ],
                ),
              ),
              // Redesigned stacked manual quick-add card (no truncation at any width)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.sm,
                  AppSpacing.lg,
                  AppSpacing.sm,
                ),
                child: Container(
                  padding: const EdgeInsets.all(AppSpacing.md - 2),
                  decoration: BoxDecoration(
                    color: colors.surfaceVariant.withAlpha(110),
                    borderRadius: AppRadius.roundedLg,
                    border: Border.all(color: colors.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        controller: _manualNameController,
                        textCapitalization: TextCapitalization.words,
                        textInputAction: TextInputAction.next,
                        onChanged: (_) {
                          if (_manualError != null) {
                            setState(() => _manualError = null);
                          }
                        },
                        decoration: InputDecoration(
                          labelText: "Friend's name",
                          hintText: 'e.g. Karthik Rao',
                          prefixIcon: const Icon(
                            Icons.person_outline_rounded,
                            size: 20,
                          ),
                          filled: true,
                          fillColor: colors.surface,
                          isDense: true,
                          border: OutlineInputBorder(
                            borderRadius: AppRadius.roundedMd,
                            borderSide: BorderSide(color: colors.border),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: AppRadius.roundedMd,
                            borderSide: BorderSide(color: colors.border),
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm + 2),
                      TextField(
                        controller: _manualPhoneController,
                        keyboardType: TextInputType.phone,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _addManualPerson(),
                        onChanged: (_) {
                          if (_manualError != null) {
                            setState(() => _manualError = null);
                          }
                        },
                        decoration: InputDecoration(
                          labelText: 'Phone number',
                          hintText: '10-digit mobile or +91 number',
                          prefixIcon: const Icon(
                            Icons.phone_outlined,
                            size: 20,
                          ),
                          filled: true,
                          fillColor: colors.surface,
                          isDense: true,
                          border: OutlineInputBorder(
                            borderRadius: AppRadius.roundedMd,
                            borderSide: BorderSide(color: colors.border),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: AppRadius.roundedMd,
                            borderSide: BorderSide(color: colors.border),
                          ),
                        ),
                      ),
                      if (_manualError != null)
                        Padding(
                          padding: const EdgeInsets.only(
                            top: AppSpacing.xs + 2,
                          ),
                          child: Text(
                            _manualError!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.errorFg,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      const SizedBox(height: AppSpacing.sm + 2),
                      FilledButton.icon(
                        onPressed: _addManualPerson,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(46),
                          backgroundColor: colors.infoFg,
                          foregroundColor: AppColors.white,
                          shape: const RoundedRectangleBorder(
                            borderRadius: AppRadius.roundedMd,
                          ),
                        ),
                        icon: const Icon(
                          Icons.person_add_alt_1_rounded,
                          size: 18,
                        ),
                        label: const Text(
                          'Add Traveller',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_selected.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.xs,
                    AppSpacing.lg,
                    AppSpacing.sm + 2,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Selected (${_selected.length})',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.textSecondary,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.4,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs + 2),
                      Wrap(
                        spacing: AppSpacing.sm,
                        runSpacing: AppSpacing.sm,
                        children: [
                          for (final person in _selected)
                            _SelectedPersonChip(
                              person: person,
                              onRemove: () => _toggleContact(person),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              Divider(height: 1, color: colors.border),
              Expanded(child: _buildContactList(theme, colors, filtered)),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.sm,
                  AppSpacing.lg,
                  AppSpacing.md,
                ),
                child: ElevatedButton(
                  onPressed: _selected.isEmpty
                      ? null
                      : () => Navigator.of(context).pop(List.of(_selected)),
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                    backgroundColor: colors.infoFg,
                    foregroundColor: AppColors.white,
                  ),
                  child: Text(
                    _selected.isEmpty
                        ? 'Select Travellers'
                        : 'Add ${_selected.length} ${_selected.length == 1 ? 'Person' : 'People'}',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildContactList(
    ThemeData theme,
    AppSemanticColors colors,
    List<ContactPerson> filtered,
  ) {
    if (_loading) {
      return const Center(child: SpliqoProgressIndicator(size: 32));
    }
    if (_permissionStatus == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: OutlinedButton.icon(
            onPressed: _loadContacts,
            style: OutlinedButton.styleFrom(minimumSize: const Size(180, 48)),
            icon: const Icon(Icons.contacts_rounded),
            label: const Text('Load Device Contacts'),
          ),
        ),
      );
    }
    if (_permissionStatus != ContactPickStatus.granted) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.contacts_outlined, color: colors.textMuted, size: 36),
              const SizedBox(height: AppSpacing.sm),
              Text(
                _permissionStatus == ContactPickStatus.permanentlyDenied
                    ? 'Contacts access is turned off. Enter a name and phone number above or enable Contacts in Settings.'
                    : 'Allow contacts access to pick friends quickly, or enter name and phone above.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.textSecondary,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              if (_permissionStatus == ContactPickStatus.permanentlyDenied)
                OutlinedButton(
                  onPressed: widget.contactService.openSettings,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(160, 48),
                  ),
                  child: const Text('Open Settings'),
                )
              else
                OutlinedButton(
                  onPressed: _loadContacts,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(160, 48),
                  ),
                  child: const Text('Allow Contacts'),
                ),
            ],
          ),
        ),
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.sm,
            AppSpacing.lg,
            AppSpacing.xs,
          ),
          child: TextField(
            controller: _searchController,
            decoration: InputDecoration(
              hintText: 'Search contacts by name or number',
              prefixIcon: const Icon(Icons.search_rounded),
              isDense: true,
              border: OutlineInputBorder(
                borderRadius: AppRadius.roundedMd,
                borderSide: BorderSide(color: colors.border),
              ),
            ),
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Text(
                    'No matching contacts with valid phone numbers.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.textMuted,
                    ),
                  ),
                )
              : ListView.builder(
                  itemCount: filtered.length,
                  itemBuilder: (context, index) {
                    final person = filtered[index];
                    final isSelected = _selectedPhones.contains(
                      person.phoneNumber,
                    );
                    return ListTile(
                      minTileHeight: 56,
                      leading: ParticipantAvatar(
                        seed: person.phoneNumber,
                        displayName: person.displayName,
                        radius: 18,
                      ),
                      title: Text(
                        person.displayName,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: colors.textPrimary,
                        ),
                      ),
                      subtitle: Text(
                        person.phoneNumber,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.textSecondary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      trailing: Checkbox(
                        value: isSelected,
                        onChanged: (_) => _toggleContact(person),
                        activeColor: colors.infoFg,
                      ),
                      onTap: () => _toggleContact(person),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _SelectedPersonChip extends StatelessWidget {
  const new({required this.person, required this.onRemove});

  final ContactPerson person;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);

    return Material(
      color: colors.surface,
      borderRadius: AppRadius.roundedFull,
      child: Container(
        constraints: const BoxConstraints(minHeight: 38),
        padding: const EdgeInsets.fromLTRB(4, 4, 6, 4),
        decoration: BoxDecoration(
          borderRadius: AppRadius.roundedFull,
          border: Border.all(color: colors.infoBorder, width: 1.1),
          boxShadow: AppShadows.softCard,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ParticipantAvatar(
              seed: person.phoneNumber,
              displayName: person.displayName,
              radius: 13,
            ),
            const SizedBox(width: AppSpacing.xs + 2),
            Text(
              person.displayName,
              style: theme.textTheme.labelMedium?.copyWith(
                color: colors.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: AppSpacing.xs + 2),
            Semantics(
              button: true,
              label: 'Remove ${person.displayName}',
              child: InkWell(
                onTap: onRemove,
                borderRadius: AppRadius.roundedFull,
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: colors.surfaceVariant,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.close_rounded,
                    size: 14,
                    color: colors.textSecondary,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
