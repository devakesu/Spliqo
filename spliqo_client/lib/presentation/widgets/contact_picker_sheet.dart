import 'dart:async';

import 'package:material_ui/material_ui.dart';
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
    this.title = 'Add Travellers',
    this.subtitle = 'Matches Spliqo users or creates an invite link.',
    this.emptyActionLabel = 'Select Travellers',
    this.manualSubmitLabel = 'Add Traveller',
    super.key,
  });

  final Set<String> existingNamesLower;
  final int maxAddCount;
  final ContactPickerService contactService;
  final bool autoLoadContacts;
  final String title;
  final String subtitle;
  final String emptyActionLabel;
  final String manualSubmitLabel;

  static Future<List<ContactPerson>?> show(
    BuildContext context, {
    required Set<String> existingNamesLower,
    required int maxAddCount,
    ContactPickerService contactService = const DeviceContactPickerService(),
    bool autoLoadContacts = true,
    String title = 'Add Travellers',
    String subtitle = 'Matches Spliqo users or creates an invite link.',
    String emptyActionLabel = 'Select Travellers',
    String manualSubmitLabel = 'Add Traveller',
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
        title: title,
        subtitle: subtitle,
        emptyActionLabel: emptyActionLabel,
        manualSubmitLabel: manualSubmitLabel,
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

  bool _showManualTab = false;
  bool _loading = false;
  String? _manualError;
  String? _manualSuccessMessage;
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

  void _openManualTabWithQuery(String rawQuery) {
    final trimmed = rawQuery.trim();
    final maybePhone = normalizeContactPhone(trimmed);
    setState(() {
      _showManualTab = true;
      _manualError = null;
      _manualSuccessMessage = null;
      if (maybePhone != null) {
        _manualPhoneController.text = maybePhone;
      } else if (trimmed.isNotEmpty) {
        _manualNameController.text = trimmed;
      }
    });
  }

  void _addManualPerson() {
    final rawName = _manualNameController.text.trim();
    final rawPhone = _manualPhoneController.text.trim();
    if (rawName.isEmpty) {
      setState(() {
        _manualError = 'Enter a name.';
        _manualSuccessMessage = null;
      });
      return;
    }
    final normalizedPhone = normalizeContactPhone(rawPhone);
    if (normalizedPhone == null) {
      setState(() {
        _manualError = 'Enter a valid 10-digit mobile or +91 number.';
        _manualSuccessMessage = null;
      });
      return;
    }
    if (_selectedPhones.contains(normalizedPhone)) {
      setState(() {
        _manualError = 'That number is already selected.';
        _manualSuccessMessage = null;
      });
      return;
    }
    if (_selected.length >= widget.maxAddCount) {
      setState(() {
        _manualError = 'Participant limit reached.';
        _manualSuccessMessage = null;
      });
      return;
    }
    final capped = rawName.length > 40
        ? rawName.substring(0, 40).trim()
        : rawName;
    unawaited(HapticFeedbackService.selection());
    setState(() {
      _manualError = null;
      _manualSuccessMessage = 'Added $capped. Add another or tap below.';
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
    final maxHeight = MediaQuery.sizeOf(context).height * 0.88;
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

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
      child: Padding(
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
                    AppSpacing.sm + 4,
                    AppSpacing.sm,
                    AppSpacing.sm,
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: colors.infoSoftBg,
                          borderRadius: AppRadius.roundedMd,
                          border: Border.all(color: colors.infoBorder),
                        ),
                        child: Icon(
                          Icons.group_add_rounded,
                          color: colors.infoFg,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm + 4),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.title,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: colors.textPrimary,
                              ),
                            ),
                            Text(
                              widget.subtitle,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.textSecondary,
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
                // Compact segmented switch keeping the contacts list spacious.
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.lg,
                  ),
                  child: _SourceSegmentedBar(
                    showManualTab: _showManualTab,
                    onChanged: (manual) {
                      unawaited(HapticFeedbackService.selection());
                      setState(() {
                        _showManualTab = manual;
                        _manualError = null;
                      });
                    },
                  ),
                ),
                if (_selected.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.sm),
                  SizedBox(
                    height: 40,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.lg,
                      ),
                      itemCount: _selected.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(width: AppSpacing.xs + 2),
                      itemBuilder: (_, index) {
                        final person = _selected[index];
                        return _SelectedPersonChip(
                          person: person,
                          onRemove: () => _toggleContact(person),
                        );
                      },
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.sm),
                Divider(height: 1, color: colors.border),
                if (_showManualTab)
                  Flexible(child: _buildManualForm(theme, colors))
                else
                  Expanded(child: _buildContactList(theme, colors, filtered)),
                Divider(height: 1, color: colors.border),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.sm + 2,
                    AppSpacing.lg,
                    AppSpacing.md,
                  ),
                  child: ElevatedButton(
                    onPressed: _selected.isEmpty
                        ? null
                        : () => Navigator.of(context).pop(List.of(_selected)),
                    style: ElevatedButton.styleFrom(
                      minimumSize: const Size.fromHeight(50),
                      backgroundColor: AppColors.oceanBlue,
                      foregroundColor: AppColors.white,
                    ),
                    child: Text(
                      _selected.isEmpty
                          ? widget.emptyActionLabel
                          : 'Add ${_selected.length} ${_selected.length == 1 ? 'Person' : 'People'}',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildManualForm(ThemeData theme, AppSemanticColors colors) {
    return SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.lg,
        AppSpacing.md,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _manualNameController,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
            onChanged: (_) {
              if (_manualError != null || _manualSuccessMessage != null) {
                setState(() {
                  _manualError = null;
                  _manualSuccessMessage = null;
                });
              }
            },
            decoration: InputDecoration(
              labelText: "Friend's name",
              hintText: 'e.g. Karthik Rao',
              prefixIcon: const Icon(Icons.person_outline_rounded, size: 20),
              filled: true,
              fillColor: colors.inputFill,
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
          const SizedBox(height: AppSpacing.sm + 4),
          TextField(
            controller: _manualPhoneController,
            keyboardType: TextInputType.phone,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _addManualPerson(),
            onChanged: (_) {
              if (_manualError != null || _manualSuccessMessage != null) {
                setState(() {
                  _manualError = null;
                  _manualSuccessMessage = null;
                });
              }
            },
            decoration: InputDecoration(
              labelText: 'Phone number',
              hintText: '10-digit mobile or +91 number',
              prefixIcon: const Icon(Icons.phone_outlined, size: 20),
              filled: true,
              fillColor: colors.inputFill,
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
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Text(
                _manualError!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.errorFg,
                  fontWeight: FontWeight.w600,
                ),
              ),
            )
          else if (_manualSuccessMessage != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Row(
                children: [
                  Icon(
                    Icons.check_circle_rounded,
                    size: 16,
                    color: colors.successFg,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _manualSuccessMessage!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.successFg,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: AppSpacing.md),
          FilledButton.icon(
            onPressed: _addManualPerson,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              backgroundColor: AppColors.oceanBlue,
              foregroundColor: AppColors.white,
              shape: const RoundedRectangleBorder(
                borderRadius: AppRadius.roundedMd,
              ),
            ),
            icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
            label: Text(
              widget.manualSubmitLabel,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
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
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              OutlinedButton.icon(
                onPressed: _loadContacts,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(200, 48),
                ),
                icon: const Icon(Icons.contacts_rounded),
                label: const Text('Load Device Contacts'),
              ),
              const SizedBox(height: AppSpacing.sm),
              TextButton(
                onPressed: () => setState(() => _showManualTab = true),
                child: const Text('Enter name & phone manually'),
              ),
            ],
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
                    ? 'Contacts access is turned off. Switch to Manual or enable Contacts in Settings.'
                    : 'Allow contacts access to pick friends quickly, or switch to Manual.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.textSecondary,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                alignment: WrapAlignment.center,
                children: [
                  if (_permissionStatus == ContactPickStatus.permanentlyDenied)
                    OutlinedButton(
                      onPressed: widget.contactService.openSettings,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(140, 46),
                      ),
                      child: const Text('Open Settings'),
                    )
                  else
                    OutlinedButton(
                      onPressed: _loadContacts,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(140, 46),
                      ),
                      child: const Text('Allow Contacts'),
                    ),
                  FilledButton(
                    onPressed: () => setState(() => _showManualTab = true),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(140, 46),
                      backgroundColor: AppColors.oceanBlue,
                      foregroundColor: AppColors.white,
                    ),
                    child: const Text('Add Manually'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    final trimmedQuery = _searchController.text.trim();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.sm + 2,
            AppSpacing.lg,
            AppSpacing.xs + 2,
          ),
          child: TextField(
            controller: _searchController,
            decoration: InputDecoration(
              hintText: 'Search contacts by name or number',
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              suffixIcon: trimmedQuery.isNotEmpty
                  ? IconButton(
                      tooltip: 'Clear search',
                      onPressed: _searchController.clear,
                      icon: const Icon(Icons.close_rounded, size: 18),
                    )
                  : null,
              filled: true,
              fillColor: colors.inputFill,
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
        ),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'No matching contacts with valid phone numbers.',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.textMuted,
                          ),
                        ),
                        if (trimmedQuery.isNotEmpty) ...[
                          const SizedBox(height: AppSpacing.sm),
                          OutlinedButton.icon(
                            onPressed: () =>
                                _openManualTabWithQuery(trimmedQuery),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 42),
                              foregroundColor: colors.infoFg,
                              side: BorderSide(color: colors.infoBorder),
                            ),
                            icon: const Icon(
                              Icons.person_add_alt_1_rounded,
                              size: 17,
                            ),
                            label: Text('Add "$trimmedQuery" manually'),
                          ),
                        ],
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                  itemCount: filtered.length,
                  itemBuilder: (context, index) {
                    final person = filtered[index];
                    final isSelected = _selectedPhones.contains(
                      person.phoneNumber,
                    );
                    return ListTile(
                      minTileHeight: 56,
                      selected: isSelected,
                      selectedTileColor: colors.infoSoftBg.withValues(
                        alpha: 0.45,
                      ),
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
                        activeColor: AppColors.oceanBlue,
                        checkColor: AppColors.white,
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

class _SourceSegmentedBar extends StatelessWidget {
  const new({required this.showManualTab, required this.onChanged});

  final bool showManualTab;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = AppSemanticColors.of(context);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: colors.surfaceVariant,
        borderRadius: AppRadius.roundedMd,
        border: Border.all(color: colors.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: _SegmentButton(
              icon: Icons.contacts_rounded,
              label: 'Contacts',
              selected: !showManualTab,
              onTap: () => onChanged(false),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _SegmentButton(
              icon: Icons.person_add_alt_1_rounded,
              label: 'Manual',
              selected: showManualTab,
              onTap: () => onChanged(true),
            ),
          ),
        ],
      ),
    );
  }
}

class _SegmentButton extends StatelessWidget {
  const new({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    return Material(
      color: selected ? colors.surface : Colors.transparent,
      borderRadius: AppRadius.roundedSm,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.roundedSm,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.xs + 2,
            vertical: 6,
          ),
          alignment: Alignment.center,
          decoration: selected
              ? BoxDecoration(
                  borderRadius: AppRadius.roundedSm,
                  border: Border.all(color: colors.border),
                )
              : null,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 16,
                color: selected ? colors.infoFg : colors.textSecondary,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: selected ? colors.textPrimary : colors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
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
        constraints: const BoxConstraints(minHeight: 48),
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
