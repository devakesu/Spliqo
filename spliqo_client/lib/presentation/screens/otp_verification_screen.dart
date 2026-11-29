import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/router/route_paths.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_typography.dart';
import 'package:spliqo/core/validation/auth_validators.dart';
import 'package:spliqo/presentation/widgets/auth_widgets.dart';
import 'package:spliqo/state/auth_provider.dart';

/// Animated 6-digit Email OTP verification screen with an aesthetic on-screen
/// numeric keypad (no system keyboard popup), OS autofill support, one-tap
/// clipboard paste, and password reset handling.
class OtpVerificationScreen extends ConsumerStatefulWidget {
  const new({super.key, this.redirectTo});

  final String? redirectTo;

  @override
  ConsumerState<OtpVerificationScreen> createState() =>
      _OtpVerificationScreenState();
}

class _OtpVerificationScreenState extends ConsumerState<OtpVerificationScreen> {
  final _otpController = TextEditingController();
  final _otpFocusNode = FocusNode();
  final _newPasswordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  final _passwordFormKey = GlobalKey<FormState>();

  Timer? _cooldownTimer;
  int _secondsRemaining = AuthValidators.otpResendCooldownSeconds;
  bool _inPasswordResetStep = false;
  bool _obscurePassword = true;
  String _livePassword = '';

  @override
  void initState() {
    super.initState();
    _startCooldown();
    _newPasswordController.addListener(() {
      if (_livePassword != _newPasswordController.text) {
        setState(() => _livePassword = _newPasswordController.text);
      }
    });
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _otpController.dispose();
    _otpFocusNode.dispose();
    _newPasswordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  void _startCooldown() {
    _cooldownTimer?.cancel();
    setState(() {
      _secondsRemaining = AuthValidators.otpResendCooldownSeconds;
    });
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_secondsRemaining <= 1) {
        timer.cancel();
        setState(() => _secondsRemaining = 0);
      } else {
        setState(() => _secondsRemaining -= 1);
      }
    });
  }

  void _setOtpDigits(String digits) {
    final cleaned = digits.replaceAll(RegExp('[^0-9]'), '');
    final clamped = cleaned.length > AuthValidators.otpLength
        ? cleaned.substring(0, AuthValidators.otpLength)
        : cleaned;
    _otpController.value = TextEditingValue(
      text: clamped,
      selection: TextSelection.collapsed(offset: clamped.length),
    );
    if (clamped.isNotEmpty) {
      ref.read(authNotifierProvider.notifier).clearError();
    }
    setState(() {});
    if (clamped.length == AuthValidators.otpLength) {
      unawaited(_verifyOtp());
    }
  }

  void _onKeypadDigit(String digit) {
    final current = _otpController.text;
    if (current.length >= AuthValidators.otpLength) {
      return;
    }
    unawaited(HapticFeedback.lightImpact());
    _setOtpDigits('$current$digit');
  }

  void _onKeypadBackspace() {
    final current = _otpController.text;
    if (current.isEmpty) {
      return;
    }
    unawaited(HapticFeedback.selectionClick());
    _setOtpDigits(current.substring(0, current.length - 1));
  }

  void _onKeypadClear() {
    if (_otpController.text.isEmpty) {
      return;
    }
    unawaited(HapticFeedback.selectionClick());
    _setOtpDigits('');
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = data?.text ?? '';
    final match = RegExp(r'\b\d{6}\b').firstMatch(raw);
    final digits = match?.group(0) ?? raw.replaceAll(RegExp('[^0-9]'), '');

    if (digits.length < AuthValidators.otpLength) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text(AppStrings.noOtpInClipboard)),
        );
      }
      return;
    }

    unawaited(HapticFeedback.mediumImpact());
    _setOtpDigits(digits.substring(0, AuthValidators.otpLength));
  }

  Future<void> _verifyOtp() async {
    final code = _otpController.text.trim();
    if (AuthValidators.validateOtp(code) != null) {
      return;
    }

    final result = await ref
        .read(authNotifierProvider.notifier)
        .verifyPendingOtp(token: code);

    if (!mounted) {
      return;
    }

    if (result == 'done') {
      _navigateAfterAuth();
    } else if (result == 'reset_password') {
      setState(() => _inPasswordResetStep = true);
    }
  }

  Future<void> _resendCode() async {
    if (_secondsRemaining > 0) {
      return;
    }
    final ok = await ref.read(authNotifierProvider.notifier).resendPendingOtp();
    if (ok && mounted) {
      _startCooldown();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('A fresh 6-digit code was sent.')),
      );
    }
  }

  Future<void> _submitNewPassword() async {
    if (!(_passwordFormKey.currentState?.validate() ?? false)) {
      return;
    }
    final ok = await ref
        .read(authNotifierProvider.notifier)
        .completePasswordReset(newPassword: _newPasswordController.text);
    if (ok && mounted) {
      _navigateAfterAuth();
    }
  }

  void _navigateAfterAuth() {
    final target = widget.redirectTo;
    if (target != null && target.startsWith('/') && !target.startsWith('//')) {
      context.go(target);
    } else {
      context.go(AppRoutes.home);
    }
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authNotifierProvider);
    final pending = authState.pendingOtp;
    final showResetCard = _inPasswordResetStep || authState.needsPasswordReset;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    if (pending == null && !showResetCard) {
      return AuthScaffold(
        appBar: AppBar(backgroundColor: Colors.transparent),
        child: Column(
          children: [
            const Icon(
              Icons.verified_outlined,
              size: 48,
              color: AppColors.radiantViolet,
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              'No verification pending',
              style: theme.textTheme.headlineMedium,
            ),
            const SizedBox(height: AppSpacing.md),
            AuthPrimaryButton(
              label: 'Back to Sign In',
              onPressed: () {
                ref.read(authNotifierProvider.notifier).clearError();
                context.go(AppRoutes.login);
              },
            ),
          ],
        ),
      );
    }

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          final notifier = ref.read(authNotifierProvider.notifier);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            notifier.clearError();
          });
        }
      },
      child: AuthScaffold(
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          leading: BackButton(
            onPressed: () {
              ref.read(authNotifierProvider.notifier).clearError();
              if (Navigator.of(context).canPop()) {
                Navigator.of(context).pop();
              } else {
                context.go(AppRoutes.login);
              }
            },
          ),
        ),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 240),
          child: showResetCard
              ? _buildPasswordResetCard(authState, theme, isDark)
              : _buildOtpCard(
                  authState: authState,
                  theme: theme,
                  isDark: isDark,
                  email: pending?.email ?? '',
                ),
        ),
      ),
    );
  }

  Widget _buildOtpCard({
    required AppAuthState authState,
    required ThemeData theme,
    required bool isDark,
    required String email,
  }) {
    final otpDigits = _otpController.text;
    final secondaryColor = isDark
        ? AppColors.textSecondaryDark
        : AppColors.textSecondaryLight;

    return Column(
      key: ValueKey('otp_step_${authState.pendingOtp?.kind}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Container(
            width: 68,
            height: 68,
            decoration: BoxDecoration(
              color: isDark
                  ? AppColors.radiantViolet.withValues(alpha: 0.22)
                  : AppColors.radiantVioletSoft,
              borderRadius: AppRadius.roundedLg,
              border: Border.all(
                color: isDark
                    ? AppColors.radiantVioletLight.withValues(alpha: 0.4)
                    : const Color(0xFFDDD6FE),
              ),
            ),
            child: Icon(
              Icons.mark_email_read_outlined,
              size: 32,
              color: isDark ? const Color(0xFFC4B5FD) : AppColors.radiantViolet,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        Semantics(
          header: true,
          child: Text(
            AppStrings.verifyOtpTitle,
            textAlign: TextAlign.center,
            style: AppTypography.displayMedium.copyWith(
              fontWeight: FontWeight.w800,
              color: isDark
                  ? AppColors.textPrimaryDark
                  : AppColors.textPrimaryLight,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          '${AppStrings.verifyEmailOtpSubtitle}\n$email',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(color: secondaryColor),
        ),
        const SizedBox(height: AppSpacing.md + 4),
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: isDark
                ? AppColors.authSurfaceDark.withValues(alpha: 0.92)
                : Colors.white.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(28),
            border: Border.all(
              color: isDark
                  ? AppColors.authBorderDark
                  : const Color(0xFFE9D5FF),
              width: 1.2,
            ),
            boxShadow: isDark ? null : AppShadows.softCard,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AuthErrorBanner(message: authState.errorMessage),
              // Hidden TextField with keyboardType: TextInputType.none so OS
              // one-time-code autofill works without opening the soft keyboard.
              GestureDetector(
                onTap: _otpFocusNode.requestFocus,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: List.generate(AuthValidators.otpLength, (i) {
                        final hasDigit = i < otpDigits.length;
                        final isCurrent = i == otpDigits.length;
                        final char = hasDigit ? otpDigits[i] : '';

                        return AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          width: 44,
                          height: 54,
                          decoration: BoxDecoration(
                            color: isDark
                                ? AppColors.authInputDark
                                : AppColors.canvasLight,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isCurrent
                                  ? (isDark
                                        ? const Color(0xFFA78BFA)
                                        : AppColors.radiantViolet)
                                  : hasDigit
                                  ? AppColors.radiantVioletLight
                                  : (isDark
                                        ? AppColors.authBorderDark
                                        : const Color(0xFFD8B4FE)),
                              width: isCurrent ? 2 : 1.4,
                            ),
                          ),
                          child: Center(
                            child: Text(
                              char,
                              style: AppTypography.headlineLarge.copyWith(
                                fontWeight: FontWeight.w800,
                                color: isDark
                                    ? AppColors.textPrimaryDark
                                    : AppColors.textPrimaryLight,
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                    Opacity(
                      opacity: 0,
                      child: ExcludeSemantics(
                        child: TextField(
                          controller: _otpController,
                          focusNode: _otpFocusNode,
                          showCursor: false,
                          enableInteractiveSelection: false,
                          maxLength: AuthValidators.otpLength,
                          keyboardType: TextInputType.none,
                          autofillHints: const [AutofillHints.oneTimeCode],
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(
                              AuthValidators.otpLength,
                            ),
                          ],
                          onChanged: _setOtpDigits,
                          decoration: const InputDecoration(
                            counterText: '',
                            border: InputBorder.none,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Center(
                child: _PasteOtpPillButton(
                  isDark: isDark,
                  enabled: !authState.isLoading,
                  onPressed: _pasteFromClipboard,
                ),
              ),
              const SizedBox(height: 14),
              _AestheticOtpKeypad(
                isDark: isDark,
                enabled: !authState.isLoading,
                onDigit: _onKeypadDigit,
                onClear: _onKeypadClear,
                onBackspace: _onKeypadBackspace,
              ),
              const SizedBox(height: AppSpacing.md),
              AuthPrimaryButton(
                label: AppStrings.verifyCodeCTA,
                trailingIcon: Icons.arrow_forward_rounded,
                isLoading: authState.isLoading,
                onPressed:
                    authState.isLoading ||
                        otpDigits.length < AuthValidators.otpLength
                    ? null
                    : _verifyOtp,
              ),
              const SizedBox(height: AppSpacing.sm + 4),
              Center(
                child: _secondsRemaining > 0
                    ? Text(
                        'Resend code in 00:${_secondsRemaining.toString().padLeft(2, '0')}',
                        style: AppTypography.bodySmall.copyWith(
                          color: isDark
                              ? AppColors.textMutedDark
                              : AppColors.textMutedLight,
                          fontWeight: FontWeight.w600,
                        ),
                      )
                    : TextButton(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: authState.isLoading ? null : _resendCode,
                        child: const Text(
                          AppStrings.resendCodeCTA,
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPasswordResetCard(
    AppAuthState authState,
    ThemeData theme,
    bool isDark,
  ) {
    final secondaryColor = isDark
        ? AppColors.textSecondaryDark
        : AppColors.textSecondaryLight;
    final inputFill = isDark ? AppColors.authInputDark : AppColors.surfaceLight;
    final inputBorder = isDark
        ? AppColors.authBorderDark
        : const Color(0xFFE2D9F3);

    return Column(
      key: const ValueKey('password_reset_step'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(
            'Set a new password',
            textAlign: TextAlign.center,
            style: AppTypography.displayMedium.copyWith(
              fontWeight: FontWeight.w800,
              color: isDark
                  ? AppColors.textPrimaryDark
                  : AppColors.textPrimaryLight,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          'Choose a strong password for your Spliqo account.',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(color: secondaryColor),
        ),
        const SizedBox(height: AppSpacing.lg),
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: isDark
                ? AppColors.authSurfaceDark.withValues(alpha: 0.92)
                : Colors.white.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(28),
            border: Border.all(
              color: isDark
                  ? AppColors.authBorderDark
                  : const Color(0xFFE9D5FF),
              width: 1.2,
            ),
            boxShadow: isDark ? null : AppShadows.softCard,
          ),
          child: Form(
            key: _passwordFormKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AuthErrorBanner(message: authState.errorMessage),
                TextFormField(
                  controller: _newPasswordController,
                  obscureText: _obscurePassword,
                  autofillHints: const [AutofillHints.newPassword],
                  decoration: InputDecoration(
                    labelText: 'New password',
                    filled: true,
                    fillColor: inputFill,
                    prefixIcon: const Icon(Icons.lock_outline_rounded),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: inputBorder),
                    ),
                    suffixIcon: IconButton(
                      tooltip: _obscurePassword
                          ? AppStrings.showPasswordTooltip
                          : AppStrings.hidePasswordTooltip,
                      onPressed: () =>
                          setState(() => _obscurePassword = !_obscurePassword),
                      icon: Icon(
                        _obscurePassword
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                    ),
                  ),
                  validator: AuthValidators.validatePassword,
                ),
                PasswordStrengthMeter(password: _livePassword),
                const SizedBox(height: AppSpacing.md),
                TextFormField(
                  controller: _confirmPasswordController,
                  obscureText: _obscurePassword,
                  decoration: InputDecoration(
                    labelText: 'Confirm new password',
                    filled: true,
                    fillColor: inputFill,
                    prefixIcon: const Icon(Icons.verified_user_outlined),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: inputBorder),
                    ),
                  ),
                  validator: (val) => AuthValidators.validateConfirmPassword(
                    val,
                    _newPasswordController.text,
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                AuthPrimaryButton(
                  label: 'Update password',
                  trailingIcon: Icons.arrow_forward_rounded,
                  isLoading: authState.isLoading,
                  onPressed: authState.isLoading ? null : _submitNewPassword,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _PasteOtpPillButton extends StatelessWidget {
  const new({
    required this.isDark,
    required this.enabled,
    required this.onPressed,
  });

  final bool isDark;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final fgColor = isDark ? const Color(0xFFC4B5FD) : const Color(0xFF6D28D9);
    final bgColor = isDark
        ? AppColors.radiantViolet.withValues(alpha: 0.20)
        : const Color(0xFFF3E8FF);

    return TextButton.icon(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 44),
        backgroundColor: bgColor,
        foregroundColor: fgColor,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        shape: const RoundedRectangleBorder(
          borderRadius: AppRadius.roundedFull,
        ),
      ),
      onPressed: enabled ? onPressed : null,
      icon: const Icon(Icons.content_paste_rounded, size: 16),
      label: Text(
        AppStrings.pasteCodeCTA,
        style: TextStyle(
          color: fgColor,
          fontSize: 13,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _AestheticOtpKeypad extends StatelessWidget {
  const new({
    required this.isDark,
    required this.enabled,
    required this.onDigit,
    required this.onClear,
    required this.onBackspace,
  });

  final bool isDark;
  final bool enabled;
  final ValueChanged<String> onDigit;
  final VoidCallback onClear;
  final VoidCallback onBackspace;

  @override
  Widget build(BuildContext context) {
    const rows = [
      ['1', '2', '3'],
      ['4', '5', '6'],
      ['7', '8', '9'],
    ];

    return Column(
      children: [
        for (final row in rows) ...[
          Row(
            children: [
              for (var i = 0; i < row.length; i++) ...[
                Expanded(
                  child: _KeypadKey(
                    label: row[i],
                    isDark: isDark,
                    enabled: enabled,
                    onTap: () => onDigit(row[i]),
                  ),
                ),
                if (i < row.length - 1) const SizedBox(width: 10),
              ],
            ],
          ),
          const SizedBox(height: 10),
        ],
        Row(
          children: [
            Expanded(
              child: _KeypadActionKey(
                icon: Icons.clear_all_rounded,
                tooltip: AppStrings.clearKeypadTooltip,
                isDark: isDark,
                enabled: enabled,
                onTap: onClear,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _KeypadKey(
                label: '0',
                isDark: isDark,
                enabled: enabled,
                onTap: () => onDigit('0'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _KeypadActionKey(
                icon: Icons.backspace_outlined,
                tooltip: AppStrings.backspaceKeypadTooltip,
                isDark: isDark,
                enabled: enabled,
                onTap: onBackspace,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _KeypadKey extends StatefulWidget {
  const new({
    required this.label,
    required this.isDark,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final bool isDark;
  final bool enabled;
  final VoidCallback onTap;

  @override
  State<_KeypadKey> createState() => _KeypadKeyState();
}

class _KeypadKeyState extends State<_KeypadKey> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final bgColor = widget.isDark
        ? AppColors.authInputDark
        : const Color(0xFFFAF7FD);
    final borderColor = widget.isDark
        ? AppColors.authBorderDark
        : const Color(0xFFE9D5FF);
    final textColor = widget.isDark
        ? AppColors.textPrimaryDark
        : AppColors.textPrimaryLight;

    return Semantics(
      button: true,
      enabled: widget.enabled,
      label: widget.label,
      child: GestureDetector(
        onTapDown: widget.enabled
            ? (_) => setState(() => _pressed = true)
            : null,
        onTapUp: widget.enabled
            ? (_) => setState(() => _pressed = false)
            : null,
        onTapCancel: widget.enabled
            ? () => setState(() => _pressed = false)
            : null,
        child: AnimatedScale(
          scale: (_pressed && !reduceMotion) ? 0.95 : 1,
          duration: const Duration(milliseconds: 90),
          child: Container(
            height: 52,
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: borderColor, width: 1.2),
            ),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: widget.enabled ? widget.onTap : null,
                child: Center(
                  child: Text(
                    widget.label,
                    style: AppTypography.titleLarge.copyWith(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: textColor,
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

class _KeypadActionKey extends StatelessWidget {
  const new({
    required this.icon,
    required this.tooltip,
    required this.isDark,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool isDark;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bgColor = isDark
        ? AppColors.radiantViolet.withValues(alpha: 0.14)
        : const Color(0xFFF3E8FF).withValues(alpha: 0.7);
    final fgColor = isDark ? const Color(0xFFC4B5FD) : const Color(0xFF6D28D9);

    return Semantics(
      button: true,
      enabled: enabled,
      label: tooltip,
      child: Tooltip(
        message: tooltip,
        child: Container(
          height: 52,
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: enabled ? onTap : null,
              child: Center(child: Icon(icon, size: 22, color: fgColor)),
            ),
          ),
        ),
      ),
    );
  }
}
