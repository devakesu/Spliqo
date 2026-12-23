import 'dart:async';

import 'package:flutter/material.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/contact_picker_service.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/presentation/widgets/participant_avatar.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';

/// Bottom sheet allowing the host to add participants from device contacts
/// (display names ONLY) or quickly type names manually.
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

  static Future<List<String>?> show(
    BuildContext context, {
    required Set<String> existingNamesLower,
    required int maxAddCount,
    ContactPickerService contactService = const DeviceContactPickerService(),
    bool autoLoadContacts = true,
  }) {
    final colors = AppSemanticColors.of(context);
    return showModalBottomSheet<List<String>>(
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

  bool _loading = false;
  ContactPickStatus? _permissionStatus;
  List<String> _contactNames = const <String>[];
  final List<String> _selected = <String>[];
  final Set<String> _selectedLower = <String>{};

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
    super.dispose();
  }

  Future<void> _loadContacts() async {
    if (_loading) {
      return;
    }
    setState(() => _loading = true);
    final result = await widget.contactService.loadContactNames();
    if (!mounted) {
      return;
    }
    setState(() {
      _loading = false;
      _permissionStatus = result.status;
      _contactNames = result.displayNames;
    });
  }

  void _addManualName() {
    final raw = _manualNameController.text.trim();
    if (raw.isEmpty) {
      return;
    }
    final capped = raw.length > 40 ? raw.substring(0, 40).trim() : raw;
    final lower = capped.toLowerCase();
    if (widget.existingNamesLower.contains(lower) ||
        _selectedLower.contains(lower)) {
      _manualNameController.clear();
      return;
    }
    if (_selected.length >= widget.maxAddCount) {
      return;
    }
    unawaited(HapticFeedbackService.selection());
    setState(() {
      _selected.add(capped);
      _selectedLower.add(lower);
      _manualNameController.clear();
    });
  }

  void _toggleContact(String name) {
    final lower = name.toLowerCase();
    if (widget.existingNamesLower.contains(lower)) {
      return;
    }
    unawaited(HapticFeedbackService.selection());
    setState(() {
      if (_selectedLower.contains(lower)) {
        _selectedLower.remove(lower);
        _selected.removeWhere((n) => n.toLowerCase() == lower);
      } else if (_selected.length < widget.maxAddCount) {
        _selected.add(name);
        _selectedLower.add(lower);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.82;
    final query = _searchController.text.trim().toLowerCase();
    final filtered = query.isEmpty
        ? _contactNames
        : _contactNames.where((n) => n.toLowerCase().contains(query)).toList();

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
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Add People',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: colors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            AppStrings.travelPlaceholderNote,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: () => Navigator.of(context).pop(),
                      style: const ButtonStyle(
                        minimumSize: WidgetStatePropertyAll(Size(48, 48)),
                      ),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              // Always-available manual quick-add bar
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.sm,
                  AppSpacing.lg,
                  AppSpacing.sm,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _manualNameController,
                        textCapitalization: TextCapitalization.words,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _addManualName(),
                        decoration: InputDecoration(
                          hintText: 'Type a friend\'s name',
                          prefixIcon: const Icon(Icons.person_add_alt_rounded),
                          isDense: true,
                          border: OutlineInputBorder(
                            borderRadius: AppRadius.roundedMd,
                            borderSide: BorderSide(color: colors.border),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    FilledButton(
                      onPressed: _addManualName,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(64, 48),
                        backgroundColor: colors.infoFg,
                        foregroundColor: AppColors.white,
                      ),
                      child: const Text('Add'),
                    ),
                  ],
                ),
              ),
              if (_selected.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    0,
                    AppSpacing.lg,
                    AppSpacing.sm,
                  ),
                  child: Wrap(
                    spacing: AppSpacing.xs + 2,
                    runSpacing: AppSpacing.xs,
                    children: [
                      for (final name in _selected)
                        InputChip(
                          label: Text(name),
                          onDeleted: () => _toggleContact(name),
                          backgroundColor: colors.infoSoftBg,
                          side: BorderSide(color: colors.infoBorder),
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
                        ? 'Select People'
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
    List<String> filtered,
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
                    ? 'Contacts access is turned off. You can still type names above or enable Contacts in Settings.'
                    : 'Allow contacts access to pick friends quickly, or type names above.',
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
              hintText: 'Search contacts',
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
                    'No matching contacts found.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.textMuted,
                    ),
                  ),
                )
              : ListView.builder(
                  itemCount: filtered.length,
                  itemBuilder: (context, index) {
                    final name = filtered[index];
                    final lower = name.toLowerCase();
                    final alreadyAdded = widget.existingNamesLower.contains(
                      lower,
                    );
                    final isSelected = _selectedLower.contains(lower);
                    return ListTile(
                      minTileHeight: 52,
                      enabled: !alreadyAdded,
                      leading: ParticipantAvatar(
                        seed: name,
                        displayName: name,
                        radius: 18,
                      ),
                      title: Text(
                        name,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: alreadyAdded
                              ? colors.textMuted
                              : colors.textPrimary,
                        ),
                      ),
                      subtitle: alreadyAdded
                          ? const Text('Already added')
                          : null,
                      trailing: alreadyAdded
                          ? Icon(
                              Icons.check_circle_rounded,
                              color: colors.textMuted,
                            )
                          : Checkbox(
                              value: isSelected,
                              onChanged: (_) => _toggleContact(name),
                              activeColor: colors.infoFg,
                            ),
                      onTap: () => _toggleContact(name),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
