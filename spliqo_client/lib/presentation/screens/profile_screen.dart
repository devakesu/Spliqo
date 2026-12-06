import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spliqo/core/config/app_config.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_gradients.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/theme/app_typography.dart';
import 'package:spliqo/core/validation/auth_validators.dart';
import 'package:spliqo/presentation/widgets/main_shell_scaffold.dart';
import 'package:spliqo/presentation/widgets/spliqo_tab_header.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/payout_profile_provider.dart';

/// Holds the controller and focus node for a single UPI ID field row.
final class _UpiEntry {
  new({String initialText = ''})
    : controller = TextEditingController(text: initialText),
      focusNode = FocusNode();

  final TextEditingController controller;
  final FocusNode focusNode;

  void dispose() {
    controller.dispose();
    focusNode.dispose();
  }
}

enum _ChangeKind { added, updated, removed }

final class _ProfileChange {
  const new({required this.kind, required this.label, required this.detail});

  final _ChangeKind kind;
  final String label;
  final String detail;
}

enum _UnsavedExitAction { discard, save }

enum _TopToastType { success, error, info }

/// Screen allowing the user to manage their profile photo and encrypted UPI payout details.
class ProfileScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen>
    with TickerProviderStateMixin {
  static const int _maxUpiIds = 5;
  static const int _mobileDigitCount = 10;

  static const List<Color> _upiAccentColors = [
    AppColors.brandPrimary,
    AppColors.terracotta,
    AppColors.oceanBlue,
    AppColors.tealAccent,
    AppColors.amberWarm,
  ];

  GlobalKey<FormState> _usernameFormKey = GlobalKey<FormState>();
  final _usernameController = TextEditingController();
  final _usernameFocusNode = FocusNode();
  late final AnimationController _usernameShakeController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );

  GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final _mobileController = TextEditingController();
  final _mobileFocusNode = FocusNode();
  final List<_UpiEntry> _upiEntries = [];
  late final AnimationController _errorShakeController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );

  OverlayEntry? _toastEntry;
  Timer? _toastTimer;
  ProfileUnsavedGuard? _unsavedGuard;
  String _savedUsername = '';
  bool _usernameSubmitted = false;
  bool _isSavingUsername = false;

  String _savedPhoneDigits = '';
  List<String> _savedUpiIds = const [];
  bool _hasUserEdited = false;
  bool _isHydrating = false;
  bool _submitted = false;

  @override
  void initState() {
    super.initState();
    final initialName = ref.read(authNotifierProvider).user?.displayName ?? '';
    _savedUsername = AuthValidators.normalizeDisplayName(initialName);
    _usernameController
      ..text = _savedUsername
      ..addListener(_onUsernameChanged);
    _mobileController.addListener(_onFieldChanged);
    _addUpiEntry(requestFocus: false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_loadSavedProfile());
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final guard = ref.read(profileUnsavedGuardProvider);
    if (_unsavedGuard != guard) {
      _unsavedGuard?.detachGuard(_handleUnsavedExitAttempt);
      _unsavedGuard = guard..confirmLeaveCallback = _handleUnsavedExitAttempt;
    }
  }

  @override
  void dispose() {
    _dismissTopToast();
    _usernameShakeController.dispose();
    _usernameFocusNode.dispose();
    _usernameController
      ..removeListener(_onUsernameChanged)
      ..dispose();
    _errorShakeController.dispose();
    _mobileFocusNode.dispose();
    _unsavedGuard?.detachGuard(_handleUnsavedExitAttempt);
    _mobileController
      ..removeListener(_onFieldChanged)
      ..dispose();
    for (final entry in _upiEntries) {
      entry.controller.removeListener(_onFieldChanged);
      entry.dispose();
    }
    super.dispose();
  }

  void _dismissTopToast() {
    _toastTimer?.cancel();
    _toastTimer = null;
    _toastEntry?.remove();
    _toastEntry = null;
  }

  void _showTopToast({required String message, required _TopToastType type}) {
    if (!mounted) {
      return;
    }
    _dismissTopToast();

    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) {
      return;
    }

    final topOffset = MediaQuery.paddingOf(context).top + kToolbarHeight + 6;
    final entry = OverlayEntry(
      builder: (_) => Positioned(
        top: topOffset,
        left: AppSpacing.md,
        right: AppSpacing.md,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Material(
              color: Colors.transparent,
              child: _ColorfulTopToast(
                message: message,
                type: type,
                onDismiss: _dismissTopToast,
              ),
            ),
          ),
        ),
      ),
    );

    _toastEntry = entry;
    overlay.insert(entry);
    _toastTimer = Timer(const Duration(seconds: 3), _dismissTopToast);
  }

  Future<void> _loadSavedProfile() async {
    final profile = await ref
        .read(payoutProfileProvider.notifier)
        .loadProfile();
    if (!mounted || profile == null || _hasUserEdited) {
      return;
    }

    _applySavedSnapshot(
      phoneDigits: profile.tenDigitMobile,
      upiIds: profile.upiIds,
    );
  }

  void _applySavedSnapshot({
    required String phoneDigits,
    required List<String> upiIds,
  }) {
    _isHydrating = true;
    try {
      _savedPhoneDigits = phoneDigits.trim();
      _savedUpiIds = List<String>.unmodifiable(
        upiIds.map((e) => e.trim().toLowerCase()),
      );

      _mobileController.text = _savedPhoneDigits;
      _replaceUpiEntries(_savedUpiIds);
      _hasUserEdited = false;
      _submitted = false;
      _formKey = GlobalKey<FormState>();
    } finally {
      _isHydrating = false;
    }

    _syncDirtyGuard();
    if (mounted) {
      setState(() {});
    }
  }

  void _replaceUpiEntries(List<String> upiIds) {
    for (final entry in _upiEntries) {
      entry.controller.removeListener(_onFieldChanged);
      entry.dispose();
    }
    _upiEntries.clear();

    final initialValues = upiIds.isEmpty ? const [''] : upiIds;
    for (final value in initialValues.take(_maxUpiIds)) {
      final entry = _UpiEntry(initialText: value);
      entry.controller.addListener(_onFieldChanged);
      _upiEntries.add(entry);
    }
  }

  void _onUsernameChanged() {
    if (_isHydrating || !mounted) {
      return;
    }
    _syncDirtyGuard();
    setState(() {});
  }

  void _applySavedUsername(String username) {
    _isHydrating = true;
    try {
      _savedUsername = AuthValidators.normalizeDisplayName(username);
      _usernameController.text = _savedUsername;
      _usernameSubmitted = false;
      _usernameFormKey = GlobalKey<FormState>();
    } finally {
      _isHydrating = false;
    }
    _syncDirtyGuard();
    if (mounted) {
      setState(() {});
    }
  }

  String get _currentUsername =>
      AuthValidators.normalizeDisplayName(_usernameController.text);

  bool get _hasUsernameChanges => _currentUsername != _savedUsername;

  void _onFieldChanged() {
    if (_isHydrating || !mounted) {
      return;
    }
    _hasUserEdited = true;
    _syncDirtyGuard();
    setState(() {});
  }

  String get _currentPhoneDigits => _mobileController.text.trim();

  List<String> get _currentUpiIds => _upiEntries
      .map((e) => e.controller.text.trim().toLowerCase())
      .toList(growable: false);

  bool get _hasPayoutChanges {
    if (_savedPhoneDigits.isEmpty && _savedUpiIds.isEmpty) {
      return _currentPhoneDigits.isNotEmpty ||
          _upiEntries.any((e) => e.controller.text.trim().isNotEmpty);
    }
    return _currentPhoneDigits != _savedPhoneDigits ||
        !listEquals(_currentUpiIds, _savedUpiIds);
  }

  bool get _hasUnsavedChanges => _hasUsernameChanges || _hasPayoutChanges;

  void _syncDirtyGuard() {
    _unsavedGuard?.updateDirty(isDirty: _hasUnsavedChanges);
  }

  void _addUpiEntry({bool requestFocus = true}) {
    if (_upiEntries.length >= _maxUpiIds) {
      return;
    }
    final entry = _UpiEntry();
    entry.controller.addListener(_onFieldChanged);
    setState(() {
      _upiEntries.add(entry);
    });
    if (requestFocus) {
      _hasUserEdited = true;
      _syncDirtyGuard();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          entry.focusNode.requestFocus();
        }
      });
    }
  }

  void _removeUpiEntry(int index) {
    if (_upiEntries.length <= 1 || index < 0 || index >= _upiEntries.length) {
      return;
    }
    final removed = _upiEntries.removeAt(index);
    removed.controller.removeListener(_onFieldChanged);
    removed.dispose();
    _hasUserEdited = true;
    _syncDirtyGuard();
    setState(() {});
  }

  bool get _isMobileValid {
    final digits = _mobileController.text.trim();
    return digits.length == _mobileDigitCount &&
        AuthValidators.validatePhone(digits) == null;
  }

  String? _validateMobileField(String? value) {
    final digits = (value ?? '').trim();
    if (digits.isEmpty) {
      return 'Enter your 10-digit UPI mobile number.';
    }
    if (digits.length != _mobileDigitCount) {
      return 'UPI Phone Number must be exactly 10 digits.';
    }
    return AuthValidators.validatePhone(digits);
  }

  String? _validateUpiField(int index, String? value) {
    final formatError = AuthValidators.validateUpiId(value, required: true);
    if (formatError != null) {
      return formatError;
    }
    final normalized = (value ?? '').trim().toLowerCase();
    for (var i = 0; i < _upiEntries.length; i++) {
      if (i == index) {
        continue;
      }
      if (_upiEntries[i].controller.text.trim().toLowerCase() == normalized) {
        return 'Duplicate UPI ID — enter a unique ID.';
      }
    }
    return null;
  }

  List<_ProfileChange> _computeChanges() {
    final changes = <_ProfileChange>[];
    final currentPhone = _currentPhoneDigits;
    if (currentPhone != _savedPhoneDigits) {
      if (_savedPhoneDigits.isEmpty) {
        changes.add(
          _ProfileChange(
            kind: _ChangeKind.added,
            label: AppStrings.upiMobileLabel,
            detail: '+91 $currentPhone',
          ),
        );
      } else {
        changes.add(
          _ProfileChange(
            kind: _ChangeKind.updated,
            label: AppStrings.upiMobileLabel,
            detail: '+91 $_savedPhoneDigits → +91 $currentPhone',
          ),
        );
      }
    }

    final currentUpis = _currentUpiIds;
    final maxLen = currentUpis.length > _savedUpiIds.length
        ? currentUpis.length
        : _savedUpiIds.length;

    for (var i = 0; i < maxLen; i++) {
      final slotLabel = i == 0 ? 'Primary UPI ID' : 'UPI ID #${i + 1}';
      final hasOld = i < _savedUpiIds.length;
      final hasNew = i < currentUpis.length;
      if (hasOld && hasNew) {
        if (_savedUpiIds[i] != currentUpis[i]) {
          changes.add(
            _ProfileChange(
              kind: _ChangeKind.updated,
              label: slotLabel,
              detail: '${_savedUpiIds[i]} → ${currentUpis[i]}',
            ),
          );
        }
      } else if (hasNew) {
        changes.add(
          _ProfileChange(
            kind: _ChangeKind.added,
            label: slotLabel,
            detail: currentUpis[i],
          ),
        );
      } else if (hasOld) {
        changes.add(
          _ProfileChange(
            kind: _ChangeKind.removed,
            label: slotLabel,
            detail: _savedUpiIds[i],
          ),
        );
      }
    }

    return changes;
  }

  void _focusFirstInvalidField() {
    if (_validateMobileField(_mobileController.text) != null) {
      _mobileFocusNode.requestFocus();
      return;
    }
    for (var i = 0; i < _upiEntries.length; i++) {
      if (_validateUpiField(i, _upiEntries[i].controller.text) != null) {
        _upiEntries[i].focusNode.requestFocus();
        return;
      }
    }
  }

  Future<bool> _submitPayoutForm() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _submitted = true;
    });

    final isValid = _formKey.currentState?.validate() ?? false;
    if (!isValid) {
      if (!MediaQuery.disableAnimationsOf(context)) {
        _errorShakeController.forward(from: 0);
      }
      _focusFirstInvalidField();
      _showTopToast(
        message: 'Please fix the highlighted fields.',
        type: _TopToastType.error,
      );
      return false;
    }

    final changes = _computeChanges();
    if (changes.isEmpty) {
      _showTopToast(message: 'No changes to save.', type: _TopToastType.info);
      return true;
    }

    return await _confirmAndSaveChanges(changes);
  }

  Future<bool> _confirmAndSaveChanges(List<_ProfileChange> changes) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => _ConfirmChangesDialog(changes: changes),
    );

    if (confirmed != true || !mounted) {
      return false;
    }

    final saved = await ref
        .read(payoutProfileProvider.notifier)
        .saveProfile(phoneNumber: _currentPhoneDigits, upiIds: _currentUpiIds);

    if (!mounted) {
      return false;
    }

    if (saved == null) {
      final err = ref.read(payoutProfileProvider).errorMessage;
      _showTopToast(
        message: err ?? 'Could not save payout details.',
        type: _TopToastType.error,
      );
      return false;
    }

    _applySavedSnapshot(
      phoneDigits: saved.tenDigitMobile,
      upiIds: saved.upiIds,
    );
    _showTopToast(
      message: 'Payout details saved securely.',
      type: _TopToastType.success,
    );
    return true;
  }

  Future<bool> _submitUsernameForm() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _usernameSubmitted = true;
    });

    final isValid = _usernameFormKey.currentState?.validate() ?? false;
    if (!isValid) {
      if (!MediaQuery.disableAnimationsOf(context)) {
        _usernameShakeController.forward(from: 0);
      }
      _usernameFocusNode.requestFocus();
      _showTopToast(
        message: 'Please enter a valid username.',
        type: _TopToastType.error,
      );
      return false;
    }

    final cleanName = _currentUsername;
    if (cleanName == _savedUsername) {
      _showTopToast(
        message: 'No username changes to save.',
        type: _TopToastType.info,
      );
      return true;
    }

    setState(() {
      _isSavingUsername = true;
    });

    final saved = await ref
        .read(authNotifierProvider.notifier)
        .saveDisplayName(cleanName);

    if (!mounted) {
      return false;
    }

    setState(() {
      _isSavingUsername = false;
    });

    if (!saved) {
      final err = ref.read(authNotifierProvider).errorMessage;
      _showTopToast(
        message: err ?? 'Could not update username.',
        type: _TopToastType.error,
      );
      return false;
    }

    _applySavedUsername(cleanName);
    _showTopToast(message: 'Username updated.', type: _TopToastType.success);
    return true;
  }

  Future<bool> _handleUnsavedExitAttempt() async {
    if (!_hasUnsavedChanges) {
      return true;
    }

    final action = await showDialog<_UnsavedExitAction>(
      context: context,
      builder: (dialogCtx) => _UnsavedChangesDialog(
        hasUsernameChanges: _hasUsernameChanges,
        hasPayoutChanges: _hasPayoutChanges,
      ),
    );

    if (!mounted || action == null) {
      return false;
    }

    if (action == _UnsavedExitAction.discard) {
      _dismissTopToast();
      _applySavedUsername(_savedUsername);
      _applySavedSnapshot(phoneDigits: _savedPhoneDigits, upiIds: _savedUpiIds);
      return true;
    }

    // Pressed "Yes, save": save username if dirty, and redirect payout edits to confirmation dialog.
    if (_hasUsernameChanges) {
      final usernameOk = await _submitUsernameForm();
      if (!usernameOk || !mounted) {
        return false;
      }
    }
    if (_hasPayoutChanges) {
      return await _submitPayoutForm();
    }
    return true;
  }

  Future<void> _handleStandaloneBackPop() async {
    final canLeave = await _handleUnsavedExitAttempt();
    if (canLeave && mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _confirmSignOut() async {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final confirmed = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: AppColors.scrimDark,
      transitionDuration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 220),
      pageBuilder: (dialogContext, _, _) => const _ConfirmSignOutDialog(),
      transitionBuilder: (dialogContext, animation, _, child) {
        if (reduceMotion) {
          return child;
        }
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutBack,
          reverseCurve: Curves.easeIn,
        );
        return FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.92, end: 1).animate(curved),
            child: child,
          ),
        );
      },
    );

    if (confirmed == true && mounted) {
      await ref.read(authNotifierProvider.notifier).signOut();
    }
  }

  void _showProfilePictureOptions() {
    final colors = AppSemanticColors.of(context);
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        backgroundColor: colors.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadius.lg),
          ),
        ),
        builder: (sheetCtx) => _ProfilePictureSheet(
          onReplace: () {
            Navigator.of(sheetCtx).pop();
            _showTopToast(
              message: 'Profile picture replacement coming soon.',
              type: _TopToastType.info,
            );
          },
          onRemove: () {
            Navigator.of(sheetCtx).pop();
            _showTopToast(
              message: 'Profile picture removal coming soon.',
              type: _TopToastType.info,
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AppAuthState>(authNotifierProvider, (previous, next) {
      final nextName = AuthValidators.normalizeDisplayName(
        next.user?.displayName ?? '',
      );
      if (nextName.isNotEmpty &&
          nextName != _savedUsername &&
          !_hasUsernameChanges) {
        _applySavedUsername(nextName);
      }
    });

    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final authState = ref.watch(authNotifierProvider);
    final payoutState = ref.watch(payoutProfileProvider);
    final user = authState.user;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final hasShellParent =
        context.findAncestorWidgetOfExactType<MainShellScaffold>() != null;

    final scaffold = Scaffold(
      appBar: SpliqoTabHeader(
        title: AppStrings.profileTitle,
        subtitle: 'Account & UPI payouts',
        trailing: _SquareSignOutButton(
          isDark: isDark,
          isBusy: authState.isLoading,
          onPressed: () {
            unawaited(_confirmSignOut());
          },
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.sm,
          AppSpacing.lg,
          AppSpacing.lg,
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Profile Avatar + Edit Trigger
                _ProfileIdentityHeader(
                  displayName: (user?.displayName.isNotEmpty ?? false)
                      ? user!.displayName
                      : 'Spliqo Member',
                  email: user?.email,
                  isDark: isDark,
                  onEditAvatar: _showProfilePictureOptions,
                ),
                const SizedBox(height: AppSpacing.lg),

                // Username Card
                _buildUsernameCard(theme: theme, isDark: isDark),
                const SizedBox(height: AppSpacing.lg),

                // Payout Form Card
                _buildPayoutFormCard(
                  theme: theme,
                  isDark: isDark,
                  reduceMotion: reduceMotion,
                  payoutState: payoutState,
                ),

                const SizedBox(height: AppSpacing.lg),

                // App Version Info
                Center(
                  child: Text(
                    'Spliqo v${AppConfig.current.appVersion} (${AppConfig.current.environment})',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.textMuted,
                    ),
                  ),
                ),
                const SizedBox(height: 108),
              ],
            ),
          ),
        ),
      ),
    );

    if (hasShellParent) {
      return scaffold;
    }

    return PopScope(
      canPop: !_hasUnsavedChanges,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _hasUnsavedChanges) {
          unawaited(_handleStandaloneBackPop());
        }
      },
      child: scaffold,
    );
  }

  Widget _buildUsernameCard({required ThemeData theme, required bool isDark}) {
    final colors = AppSemanticColors.of(context);
    final borderColor = colors.infoBorder;
    final headerTint = colors.infoSoftBg;
    final primaryFg = colors.primaryFg;
    final primaryBg = colors.primarySoftBg;
    final isNameValid =
        AuthValidators.validateDisplayName(_usernameController.text) == null;

    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedLg,
        boxShadow: isDark ? null : AppShadows.softCard,
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: borderColor, width: 1.25),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: headerTint,
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md + 4,
              AppSpacing.md,
              AppSpacing.md + 4,
              AppSpacing.md,
            ),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: const BoxDecoration(
                    gradient: AppGradients.primaryAction,
                    borderRadius: AppRadius.roundedMd,
                  ),
                  child: const Icon(
                    Icons.badge_rounded,
                    color: AppColors.white,
                    size: 22,
                  ),
                ),
                const SizedBox(width: AppSpacing.md - 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        AppStrings.usernameCardTitle,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        AppStrings.usernameCardSubtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.textSecondary,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Divider(
            height: 1,
            color: borderColor.withValues(alpha: isDark ? 0.5 : 0.7),
          ),
          Padding(
            padding: const EdgeInsets.all(AppSpacing.md + 4),
            child: AnimatedBuilder(
              animation: _usernameShakeController,
              builder: (context, child) {
                final t = _usernameShakeController.value;
                final dx = (t == 0 || t == 1)
                    ? 0.0
                    : math.sin(t * math.pi * 4) * (1 - t) * 7;
                return Transform.translate(offset: Offset(dx, 0), child: child);
              },
              child: Form(
                key: _usernameFormKey,
                autovalidateMode: _usernameSubmitted
                    ? AutovalidateMode.onUserInteraction
                    : AutovalidateMode.disabled,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextFormField(
                      controller: _usernameController,
                      focusNode: _usernameFocusNode,
                      maxLength: AuthValidators.maxDisplayNameLength,
                      textInputAction: TextInputAction.done,
                      autofillHints: const [AutofillHints.name],
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                      decoration: _buildColoredInputDecoration(
                        isDark: isDark,
                        accentColor: AppColors.brandPrimary,
                        hintText: AppStrings.usernameHint,
                        prefixIcon: Container(
                          margin: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: primaryBg,
                            borderRadius: AppRadius.roundedSm,
                          ),
                          child: Icon(
                            Icons.face_rounded,
                            color: primaryFg,
                            size: 19,
                          ),
                        ),
                        suffixIcon: isNameValid
                            ? Icon(
                                Icons.verified_rounded,
                                color: colors.successFg,
                                size: 20,
                              )
                            : null,
                      ).copyWith(counterText: ''),
                      validator: AuthValidators.validateDisplayName,
                    ),
                    const SizedBox(height: AppSpacing.md),
                    _GradientSaveButton(
                      label: AppStrings.saveUsernameCTA,
                      gradient: AppGradients.secondaryOcean,
                      isSaving: _isSavingUsername,
                      onPressed: _isSavingUsername
                          ? null
                          : () {
                              unawaited(_submitUsernameForm());
                            },
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPayoutFormCard({
    required ThemeData theme,
    required bool isDark,
    required bool reduceMotion,
    required PayoutProfileState payoutState,
  }) {
    final colors = AppSemanticColors.of(context);
    final borderColor = colors.primaryBorder;
    final headerTint = colors.primarySoftBg;

    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedLg,
        boxShadow: isDark ? null : AppShadows.softCard,
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: borderColor, width: 1.25),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Form Header Band
          Container(
            color: headerTint,
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md + 4,
              AppSpacing.md,
              AppSpacing.md + 4,
              AppSpacing.md,
            ),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: const BoxDecoration(
                    gradient: AppGradients.secondaryOcean,
                    borderRadius: AppRadius.roundedMd,
                  ),
                  child: const Icon(
                    Icons.account_balance_wallet_rounded,
                    color: AppColors.white,
                    size: 22,
                  ),
                ),
                const SizedBox(width: AppSpacing.md - 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        AppStrings.payoutSettingsTitle,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        AppStrings.payoutSettingsSubtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.textSecondary,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          if (payoutState.isLoading)
            const LinearProgressIndicator(minHeight: 2)
          else
            Divider(
              height: 1,
              color: borderColor.withValues(alpha: isDark ? 0.5 : 0.7),
            ),

          // Form Inputs
          Padding(
            padding: const EdgeInsets.all(AppSpacing.md + 4),
            child: AnimatedBuilder(
              animation: _errorShakeController,
              builder: (context, child) {
                final t = _errorShakeController.value;
                final dx = (t == 0 || t == 1)
                    ? 0.0
                    : math.sin(t * math.pi * 4) * (1 - t) * 7;
                return Transform.translate(offset: Offset(dx, 0), child: child);
              },
              child: Form(
                key: _formKey,
                autovalidateMode: _submitted
                    ? AutovalidateMode.onUserInteraction
                    : AutovalidateMode.disabled,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildMobileSection(theme: theme, isDark: isDark),
                    const SizedBox(height: AppSpacing.lg),
                    _buildUpiIdsSection(
                      theme: theme,
                      isDark: isDark,
                      reduceMotion: reduceMotion,
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    _GradientSaveButton(
                      label: AppStrings.saveUpiCTA,
                      isSaving: payoutState.isSaving,
                      onPressed: payoutState.isSaving
                          ? null
                          : () {
                              unawaited(_submitPayoutForm());
                            },
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMobileSection({required ThemeData theme, required bool isDark}) {
    final colors = AppSemanticColors.of(context);
    final mobileReady = _isMobileValid;
    final skyFg = colors.infoFg;
    final skyBg = colors.infoSoftBg;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _FormSectionHeader(
          icon: Icons.phone_iphone_rounded,
          iconColor: skyFg,
          iconBackground: skyBg,
          title: AppStrings.upiMobileLabel,
        ),
        const SizedBox(height: AppSpacing.xs),
        Padding(
          padding: const EdgeInsets.only(left: 36),
          child: Text(
            AppStrings.upiMobileClarification,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.textSecondary,
              height: 1.35,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        TextFormField(
          controller: _mobileController,
          focusNode: _mobileFocusNode,
          keyboardType: TextInputType.phone,
          textInputAction: TextInputAction.next,
          autofillHints: const [AutofillHints.telephoneNumberNational],
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(_mobileDigitCount),
          ],
          style: theme.textTheme.bodyLarge?.copyWith(
            fontWeight: FontWeight.w600,
            letterSpacing: 0.6,
          ),
          decoration: _buildColoredInputDecoration(
            isDark: isDark,
            accentColor: AppColors.oceanBlue,
            hintText: AppStrings.upiMobileHint,
            prefixIcon: Container(
              margin: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: skyBg,
                borderRadius: AppRadius.roundedSm,
              ),
              child: Text(
                '+91',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: skyFg,
                ),
              ),
            ),
            suffixIcon: mobileReady
                ? Icon(
                    Icons.verified_rounded,
                    color: colors.successFg,
                    size: 20,
                  )
                : null,
          ),
          validator: _validateMobileField,
        ),
      ],
    );
  }

  Widget _buildUpiIdsSection({
    required ThemeData theme,
    required bool isDark,
    required bool reduceMotion,
  }) {
    final colors = AppSemanticColors.of(context);
    final secondaryFg = colors.secondaryFg;
    final secondaryBg = colors.secondarySoftBg;
    final remaining = _maxUpiIds - _upiEntries.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _FormSectionHeader(
          icon: Icons.alternate_email_rounded,
          iconColor: secondaryFg,
          iconBackground: secondaryBg,
          title: AppStrings.upiIdsLabel,
          trailing: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              vertical: AppSpacing.xs,
            ),
            decoration: BoxDecoration(
              color: secondaryBg,
              borderRadius: AppRadius.roundedFull,
            ),
            child: Text(
              'Up to $_maxUpiIds IDs',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: secondaryFg,
              ),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.sm + 2),
        AnimatedSize(
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < _upiEntries.length; i++) ...[
                _buildUpiRow(
                  index: i,
                  entry: _upiEntries[i],
                  theme: theme,
                  isDark: isDark,
                ),
                if (i < _upiEntries.length - 1)
                  const SizedBox(height: AppSpacing.sm + 4),
              ],
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        if (_upiEntries.length < _maxUpiIds)
          _AddUpiIdButton(
            isDark: isDark,
            remainingCount: remaining,
            onPressed: _addUpiEntry,
          )
        else
          _MaxUpiBanner(isDark: isDark),
      ],
    );
  }

  Widget _buildUpiRow({
    required int index,
    required _UpiEntry entry,
    required ThemeData theme,
    required bool isDark,
  }) {
    final colors = AppSemanticColors.of(context);
    final accentColor = _upiAccentColors[index % _upiAccentColors.length];
    final rowValid = _validateUpiField(index, entry.controller.text) == null;
    final canRemove = _upiEntries.length > 1;
    final badgeBg = accentColor.withValues(alpha: isDark ? 0.20 : 0.12);
    final badgeFg = colors.readableAccent(accentColor);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: TextFormField(
            controller: entry.controller,
            focusNode: entry.focusNode,
            keyboardType: TextInputType.emailAddress,
            textInputAction: index == _upiEntries.length - 1
                ? TextInputAction.done
                : TextInputAction.next,
            autocorrect: false,
            enableSuggestions: false,
            inputFormatters: [FilteringTextInputFormatter.deny(RegExp(r'\s'))],
            style: theme.textTheme.bodyLarge?.copyWith(
              fontWeight: FontWeight.w600,
            ),
            decoration: _buildColoredInputDecoration(
              isDark: isDark,
              accentColor: accentColor,
              labelText: index == 0 ? 'Add UPI ID' : 'UPI ID #${index + 1}',
              hintText: index == 0
                  ? 'yourname@okaxis'
                  : 'backup${index + 1}@oksbi',
              prefixIcon: Container(
                margin: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: badgeBg,
                  borderRadius: AppRadius.roundedSm,
                ),
                child: Center(
                  child: index == 0
                      ? Icon(Icons.qr_code_2_rounded, color: badgeFg, size: 19)
                      : Text(
                          '#${index + 1}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: badgeFg,
                          ),
                        ),
                ),
              ),
              suffixIcon: rowValid
                  ? Icon(
                      Icons.check_circle_rounded,
                      color: colors.successFg,
                      size: 20,
                    )
                  : null,
            ),
            validator: (value) => _validateUpiField(index, value),
          ),
        ),
        if (canRemove) ...[
          const SizedBox(width: AppSpacing.sm),
          Semantics(
            button: true,
            label: 'Remove UPI ID ${index + 1}',
            child: Tooltip(
              message: 'Remove UPI ID',
              child: Material(
                color: colors.errorSoftBg,
                shape: RoundedRectangleBorder(
                  borderRadius: AppRadius.roundedMd,
                  side: BorderSide(color: colors.errorBorder),
                ),
                child: InkWell(
                  borderRadius: AppRadius.roundedMd,
                  onTap: () => _removeUpiEntry(index),
                  child: SizedBox(
                    width: 48,
                    height: 54,
                    child: Icon(
                      Icons.delete_outline_rounded,
                      color: colors.errorFg,
                      size: 21,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  InputDecoration _buildColoredInputDecoration({
    required bool isDark,
    required Color accentColor,
    required String hintText,
    required Widget prefixIcon,
    String? labelText,
    Widget? suffixIcon,
  }) {
    final colors = AppSemanticColors.of(context);
    final fillColor = isDark
        ? colors.surfaceVariant.withValues(alpha: 0.65)
        : colors.canvas;

    return InputDecoration(
      labelText: labelText,
      labelStyle: TextStyle(
        color: colors.textSecondary,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
      floatingLabelStyle: TextStyle(
        color: colors.readableAccent(accentColor),
        fontSize: 13,
        fontWeight: FontWeight.w700,
      ),
      hintText: hintText,
      filled: true,
      fillColor: fillColor,
      prefixIcon: prefixIcon,
      prefixIconConstraints: const BoxConstraints(minWidth: 48, minHeight: 40),
      suffixIcon: suffixIcon,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.md,
      ),
      border: OutlineInputBorder(
        borderRadius: AppRadius.roundedMd,
        borderSide: BorderSide(color: colors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: AppRadius.roundedMd,
        borderSide: BorderSide(color: colors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: AppRadius.roundedMd,
        borderSide: BorderSide(color: accentColor, width: 1.8),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: AppRadius.roundedMd,
        borderSide: BorderSide(color: colors.errorFg, width: 1.4),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: AppRadius.roundedMd,
        borderSide: BorderSide(color: colors.errorFg, width: 1.8),
      ),
    );
  }
}

class _ProfilePictureSheet extends StatelessWidget {
  const new({required this.onReplace, required this.onRemove});

  final VoidCallback onReplace;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);

    return SafeArea(
      child: SingleChildScrollView(
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.xs,
                AppSpacing.lg,
                AppSpacing.lg,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: const BoxDecoration(
                          gradient: AppGradients.primaryAction,
                          borderRadius: AppRadius.roundedMd,
                        ),
                        child: const Icon(
                          Icons.photo_camera_rounded,
                          color: AppColors.white,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.md - 4),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Profile picture',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Choose how friends recognise you at the table.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md + 4),
                  _SheetActionTile(
                    icon: Icons.add_photo_alternate_rounded,
                    title: 'Replace profile picture',
                    subtitle: 'Upload a new photo from your gallery',
                    iconColor: colors.infoFg,
                    iconBackground: colors.surface,
                    tileBackground: colors.infoSoftBg,
                    borderColor: colors.infoBorder,
                    titleColor: colors.textPrimary,
                    subtitleColor: colors.textSecondary,
                    trailingColor: colors.infoFg,
                    onTap: onReplace,
                  ),
                  const SizedBox(height: AppSpacing.sm + 4),
                  _SheetActionTile(
                    icon: Icons.delete_outline_rounded,
                    title: 'Remove profile picture',
                    subtitle: 'Revert to your default Spliqo avatar',
                    iconColor: colors.errorFg,
                    iconBackground: colors.surface,
                    tileBackground: colors.errorSoftBg,
                    borderColor: colors.errorBorder,
                    titleColor: colors.errorFg,
                    subtitleColor: colors.textSecondary,
                    trailingColor: colors.errorFg,
                    onTap: onRemove,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SheetActionTile extends StatelessWidget {
  const new({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.iconColor,
    required this.iconBackground,
    required this.tileBackground,
    required this.borderColor,
    required this.titleColor,
    required this.subtitleColor,
    required this.trailingColor,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color iconColor;
  final Color iconBackground;
  final Color tileBackground;
  final Color borderColor;
  final Color titleColor;
  final Color subtitleColor;
  final Color trailingColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Semantics(
      button: true,
      label: title,
      child: Material(
        color: tileBackground,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.roundedMd,
          side: BorderSide(color: borderColor, width: 1.25),
        ),
        child: InkWell(
          borderRadius: AppRadius.roundedMd,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 60),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.sm + 4,
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: iconBackground,
                      borderRadius: AppRadius.roundedSm,
                    ),
                    child: Icon(icon, color: iconColor, size: 21),
                  ),
                  const SizedBox(width: AppSpacing.md - 4),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: titleColor,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: subtitleColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: trailingColor,
                    size: 22,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _UnsavedChangesDialog extends StatelessWidget {
  const new({required this.hasUsernameChanges, required this.hasPayoutChanges});

  final bool hasUsernameChanges;
  final bool hasPayoutChanges;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);

    return AlertDialog(
      shape: const RoundedRectangleBorder(borderRadius: AppRadius.roundedLg),
      title: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: const BoxDecoration(
              gradient: AppGradients.navProfileActive,
              borderRadius: AppRadius.roundedSm,
            ),
            child: const Icon(
              Icons.save_as_rounded,
              color: AppColors.white,
              size: 20,
            ),
          ),
          const SizedBox(width: AppSpacing.sm + 4),
          const Expanded(child: Text(AppStrings.unsavedChangesTitle)),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                AppStrings.unsavedChangesMessage,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.textSecondary,
                  height: 1.4,
                ),
              ),
              if (hasUsernameChanges || hasPayoutChanges) ...[
                const SizedBox(height: AppSpacing.md),
                Container(
                  padding: const EdgeInsets.all(AppSpacing.sm + 4),
                  decoration: BoxDecoration(
                    color: colors.warningSoftBg,
                    borderRadius: AppRadius.roundedMd,
                    border: Border.all(color: colors.warningBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (hasUsernameChanges)
                        _UnsavedItemRow(
                          icon: Icons.badge_rounded,
                          label: AppStrings.usernameCardTitle,
                          color: colors.warningFg,
                        ),
                      if (hasUsernameChanges && hasPayoutChanges)
                        const SizedBox(height: AppSpacing.xs + 2),
                      if (hasPayoutChanges)
                        _UnsavedItemRow(
                          icon: Icons.account_balance_wallet_rounded,
                          label: AppStrings.payoutSettingsTitle,
                          color: colors.warningFg,
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: () =>
              Navigator.of(context).pop(_UnsavedExitAction.discard),
          style: TextButton.styleFrom(
            foregroundColor: colors.errorFg,
            minimumSize: const Size(48, 48),
          ),
          icon: const Icon(Icons.delete_sweep_rounded, size: 18),
          label: const Text(AppStrings.discardChangesCTA),
        ),
        ElevatedButton.icon(
          onPressed: () => Navigator.of(context).pop(_UnsavedExitAction.save),
          style: ElevatedButton.styleFrom(minimumSize: const Size(48, 48)),
          icon: const Icon(Icons.check_rounded, size: 18),
          label: const Text(AppStrings.saveBeforeLeavingCTA),
        ),
      ],
    );
  }
}

class _UnsavedItemRow extends StatelessWidget {
  const new({required this.icon, required this.label, required this.color});

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Row(
      children: [
        Icon(icon, size: 17, color: color),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ),
      ],
    );
  }
}

class _ConfirmChangesDialog extends StatelessWidget {
  const new({required this.changes});

  final List<_ProfileChange> changes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);

    return AlertDialog(
      shape: const RoundedRectangleBorder(borderRadius: AppRadius.roundedLg),
      title: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: const BoxDecoration(
              gradient: AppGradients.secondaryOcean,
              borderRadius: AppRadius.roundedSm,
            ),
            child: const Icon(
              Icons.fact_check_rounded,
              color: AppColors.white,
              size: 20,
            ),
          ),
          const SizedBox(width: AppSpacing.sm + 4),
          const Expanded(child: Text(AppStrings.confirmSaveTitle)),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Review the updates below before saving:',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.textSecondary,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              for (var i = 0; i < changes.length; i++) ...[
                _ChangeSummaryRow(change: changes[i]),
                if (i < changes.length - 1)
                  const SizedBox(height: AppSpacing.sm),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: () => Navigator.of(context).pop(false),
          style: TextButton.styleFrom(
            foregroundColor: colors.textSecondary,
            minimumSize: const Size(48, 48),
          ),
          icon: const Icon(Icons.close_rounded, size: 18),
          label: const Text('Cancel'),
        ),
        ElevatedButton.icon(
          onPressed: () => Navigator.of(context).pop(true),
          style: ElevatedButton.styleFrom(minimumSize: const Size(48, 48)),
          icon: const Icon(Icons.check_rounded, size: 18),
          label: const Text(AppStrings.confirmSaveCTA),
        ),
      ],
    );
  }
}

class _ChangeSummaryRow extends StatelessWidget {
  const new({required this.change});

  final _ProfileChange change;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final (
      IconData icon,
      Color fg,
      Color bg,
      Color border,
    ) = switch (change.kind) {
      _ChangeKind.added => (
        Icons.add_circle_rounded,
        colors.successFg,
        colors.successSoftBg,
        colors.successBorder,
      ),
      _ChangeKind.updated => (
        Icons.edit_rounded,
        colors.infoFg,
        colors.infoSoftBg,
        colors.infoBorder,
      ),
      _ChangeKind.removed => (
        Icons.remove_circle_rounded,
        colors.errorFg,
        colors.errorSoftBg,
        colors.errorBorder,
      ),
    };

    return Container(
      padding: const EdgeInsets.all(AppSpacing.sm + 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: AppRadius.roundedMd,
        border: Border.all(color: border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: AppRadius.roundedSm,
            ),
            child: Icon(icon, size: 18, color: fg),
          ),
          const SizedBox(width: AppSpacing.sm + 2),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  change.label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  change.detail,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: colors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SquareSignOutButton extends StatelessWidget {
  const new({
    required this.isDark,
    required this.isBusy,
    required this.onPressed,
  });

  final bool isDark;
  final bool isBusy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = AppSemanticColors.of(context);
    final fgColor = colors.errorFg;
    final bgColor = colors.errorSoftBg;
    final borderColor = colors.errorBorder;

    return Semantics(
      button: true,
      enabled: !isBusy,
      label: AppStrings.signOutLabel,
      child: Tooltip(
        message: AppStrings.signOutLabel,
        child: SizedBox(
          width: 48,
          height: 48,
          child: Center(
            child: Material(
              color: bgColor,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(13),
                side: BorderSide(color: borderColor, width: 1.25),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(13),
                onTap: isBusy ? null : onPressed,
                child: SizedBox(
                  width: 42,
                  height: 42,
                  child: Center(
                    child: isBusy
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: fgColor,
                            ),
                          )
                        : Icon(Icons.logout_rounded, color: fgColor, size: 20),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ProfileIdentityHeader extends StatelessWidget {
  const new({
    required this.displayName,
    required this.email,
    required this.isDark,
    required this.onEditAvatar,
  });

  final String displayName;
  final String? email;
  final bool isDark;
  final VoidCallback onEditAvatar;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final secondaryColor = colors.textSecondary;

    return Column(
      children: [
        Center(
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.bottomRight,
            children: [
              Container(
                width: 88,
                height: 88,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: theme.scaffoldBackgroundColor,
                  boxShadow: isDark ? null : AppShadows.softCard,
                ),
                child: const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: AppGradients.primaryAction,
                    shape: BoxShape.circle,
                  ),
                  child: Center(
                    child: Icon(
                      Icons.person_rounded,
                      color: AppColors.white,
                      size: 42,
                    ),
                  ),
                ),
              ),
              Positioned(
                right: -6,
                bottom: -6,
                child: Semantics(
                  button: true,
                  label: 'Edit profile picture',
                  child: Tooltip(
                    message: 'Edit profile picture',
                    child: Material(
                      color: Colors.transparent,
                      child: InkResponse(
                        radius: 24,
                        onTap: onEditAvatar,
                        child: SizedBox(
                          width: 48,
                          height: 48,
                          child: Center(
                            child: Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: AppColors.brandPrimary,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: theme.scaffoldBackgroundColor,
                                  width: 2.5,
                                ),
                              ),
                              child: const Icon(
                                Icons.edit_rounded,
                                color: AppColors.white,
                                size: 15,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md - 2),
        Text(
          displayName,
          textAlign: TextAlign.center,
          style: theme.textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        if (email != null && email!.isNotEmpty) ...[
          const SizedBox(height: 3),
          Text(
            email!,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: secondaryColor,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ],
    );
  }
}

class _FormSectionHeader extends StatelessWidget {
  const new({
    required this.icon,
    required this.iconColor,
    required this.iconBackground,
    required this.title,
    this.trailing,
  });

  final IconData icon;
  final Color iconColor;
  final Color iconBackground;
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: iconBackground,
            borderRadius: AppRadius.roundedSm,
          ),
          child: Icon(icon, color: iconColor, size: 16),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Text(
            title,
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        ?trailing,
      ],
    );
  }
}

class _AddUpiIdButton extends StatelessWidget {
  const new({
    required this.isDark,
    required this.remainingCount,
    required this.onPressed,
  });

  final bool isDark;
  final int remainingCount;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = AppSemanticColors.of(context);
    final fgColor = colors.primaryFg;
    final bgColor = colors.primarySoftBg;
    final borderColor = colors.primaryBorder;
    final badgeBg = colors.surface;

    return Semantics(
      button: true,
      label: AppStrings.addMoreUpiCTA,
      child: Material(
        color: bgColor,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.roundedMd,
          side: BorderSide(color: borderColor, width: 1.25),
        ),
        child: InkWell(
          borderRadius: AppRadius.roundedMd,
          onTap: onPressed,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.sm + 4,
              ),
              child: Row(
                children: [
                  Icon(Icons.add_circle_rounded, color: fgColor, size: 20),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      AppStrings.addMoreUpiCTA,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: fgColor,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                      vertical: AppSpacing.xs,
                    ),
                    decoration: BoxDecoration(
                      color: badgeBg,
                      borderRadius: AppRadius.roundedFull,
                    ),
                    child: Text(
                      '$remainingCount left',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: fgColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MaxUpiBanner extends StatelessWidget {
  const new({required this.isDark});

  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final colors = AppSemanticColors.of(context);
    final bg = colors.successSoftBg;
    final fg = colors.successFg;

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm + 2,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: AppRadius.roundedMd,
        border: Border.all(color: colors.successBorder),
      ),
      child: Row(
        children: [
          Icon(Icons.check_circle_outline_rounded, color: fg, size: 18),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              AppStrings.maxUpiIdsReached,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ColorfulTopToast extends StatelessWidget {
  const new({
    required this.message,
    required this.type,
    required this.onDismiss,
  });

  final String message;
  final _TopToastType type;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final (Gradient gradient, IconData icon) = switch (type) {
      _TopToastType.success => (
        AppGradients.successConfirm,
        Icons.check_circle_rounded,
      ),
      _TopToastType.error => (AppGradients.errorBanner, Icons.error_rounded),
      _TopToastType.info => (AppGradients.primaryAction, Icons.info_rounded),
    };

    final toastCard = DecoratedBox(
      decoration: BoxDecoration(
        gradient: gradient,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(
          color: AppColors.white.withValues(alpha: 0.24),
          width: 1.2,
        ),
        boxShadow: AppShadows.floatingSurface,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.sm + 4,
          AppSpacing.sm + 2,
          AppSpacing.xs + 2,
          AppSpacing.sm + 2,
        ),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.22),
                borderRadius: AppRadius.roundedSm,
              ),
              child: Icon(icon, color: Colors.white, size: 19),
            ),
            const SizedBox(width: AppSpacing.sm + 2),
            Expanded(
              child: Text(
                message,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  height: 1.3,
                ),
              ),
            ),
            IconButton(
              onPressed: onDismiss,
              tooltip: 'Dismiss',
              icon: const Icon(
                Icons.close_rounded,
                color: Colors.white,
                size: 18,
              ),
              constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
              padding: EdgeInsets.zero,
            ),
          ],
        ),
      ),
    );

    if (reduceMotion) {
      return toastCard;
    }

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      builder: (context, value, child) {
        return Opacity(
          opacity: value,
          child: Transform.translate(
            offset: Offset(0, -14 * (1 - value)),
            child: child,
          ),
        );
      },
      child: toastCard,
    );
  }
}

class _GradientSaveButton extends StatefulWidget {
  const new({
    required this.label,
    required this.onPressed,
    this.isSaving = false,
    this.gradient = AppGradients.primaryAction,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool isSaving;
  final Gradient gradient;

  @override
  State<_GradientSaveButton> createState() => _GradientSaveButtonState();
}

class _GradientSaveButtonState extends State<_GradientSaveButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final enabled = widget.onPressed != null && !widget.isSaving;

    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      child: GestureDetector(
        onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
        onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
        onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
        child: AnimatedScale(
          scale: (_pressed && !reduceMotion) ? 0.98 : 1,
          duration: const Duration(milliseconds: 110),
          curve: Curves.easeOut,
          child: Container(
            constraints: const BoxConstraints(minHeight: 54),
            decoration: BoxDecoration(
              gradient: widget.gradient,
              borderRadius: AppRadius.roundedFull,
              boxShadow: enabled ? AppShadows.softCard : null,
            ),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: AppRadius.roundedFull,
                onTap: enabled ? widget.onPressed : null,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.lg,
                    vertical: AppSpacing.md,
                  ),
                  child: Center(
                    child: widget.isSaving
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: Colors.white,
                            ),
                          )
                        : Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(
                                Icons.check_rounded,
                                color: Colors.white,
                                size: 20,
                              ),
                              const SizedBox(width: AppSpacing.sm),
                              Flexible(
                                child: Text(
                                  widget.label,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.2,
                                  ),
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ConfirmSignOutDialog extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: Material(
            color: colors.surface,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(28),
              side: BorderSide(color: colors.border, width: 1.5),
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      color: colors.errorSoftBg,
                      shape: BoxShape.circle,
                      border: Border.all(color: colors.errorBorder, width: 1.5),
                    ),
                    child: Icon(
                      Icons.logout_rounded,
                      size: 30,
                      color: colors.errorFg,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    'Sign out of Spliqo?',
                    textAlign: TextAlign.center,
                    style: AppTypography.headlineMedium.copyWith(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    'You will need to sign in again to access your active splits and UPI payout settings.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.textSecondary,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 48),
                            foregroundColor: colors.textPrimary,
                            side: BorderSide(
                              color: colors.borderStrong,
                              width: 1.4,
                            ),
                          ),
                          onPressed: () => Navigator.of(context).pop(false),
                          child: const Text('Cancel'),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm + 2),
                      Expanded(
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            minimumSize: const Size(0, 48),
                            backgroundColor: AppColors.errorRedDeep,
                            foregroundColor: AppColors.white,
                          ),
                          onPressed: () => Navigator.of(context).pop(true),
                          child: const Text(AppStrings.signOutLabel),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
