import 'dart:async';

import 'package:flutter/material.dart';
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

enum _LoginMode { password, emailOtp }

/// Aesthetic animated Login screen supporting Email+Password, Email OTP,
/// Password Recovery, and native Google Sign-In.
class LoginScreen extends ConsumerStatefulWidget {
  const new({super.key, this.redirectTo});

  final String? redirectTo;

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen>
    with SingleTickerProviderStateMixin {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();

  _LoginMode _mode = _LoginMode.password;
  bool _obscurePassword = true;
  bool _googleLoading = false;

  late final AnimationController _entranceController;
  late final Animation<double> _fadeAnimation;
  late final Animation<Offset> _slideAnimation;
  bool _didInitMotion = false;

  @override
  void initState() {
    super.initState();
    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    );
    _fadeAnimation = CurvedAnimation(
      parent: _entranceController,
      curve: Curves.easeOut,
    );
    _slideAnimation =
        Tween<Offset>(begin: const Offset(0, 0.04), end: Offset.zero).animate(
          CurvedAnimation(
            parent: _entranceController,
            curve: Curves.easeOutExpo,
          ),
        );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_didInitMotion) {
      return;
    }
    _didInitMotion = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _entranceController.value = 1;
    } else {
      _entranceController.forward();
    }
  }

  @override
  void dispose() {
    _entranceController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _switchMode(_LoginMode next) {
    if (_mode == next) {
      return;
    }
    ref.read(authNotifierProvider.notifier).clearError();
    setState(() => _mode = next);
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    final notifier = ref.read(authNotifierProvider.notifier);

    switch (_mode) {
      case _LoginMode.password:
        final ok = await notifier.signInWithPassword(
          email: _emailController.text,
          password: _passwordController.text,
        );
        if (!mounted) {
          return;
        }
        if (ok) {
          _navigateAfterAuth();
        } else if (ref.read(authNotifierProvider).pendingOtp != null) {
          _openVerifyOtp();
        }

      case _LoginMode.emailOtp:
        final sent = await notifier.sendEmailLoginOtp(
          email: _emailController.text,
        );
        if (sent && mounted) {
          _openVerifyOtp();
        }
    }
  }

  Future<void> _handleGoogleSignIn() async {
    setState(() => _googleLoading = true);
    final ok = await ref.read(authNotifierProvider.notifier).signInWithGoogle();
    if (!mounted) {
      return;
    }
    setState(() => _googleLoading = false);
    if (ok) {
      if (ref.read(authNotifierProvider).needsProfileCompletion) {
        final nextParam = widget.redirectTo != null
            ? '?next=${Uri.encodeComponent(widget.redirectTo!)}'
            : '';
        context.go('${AppRoutes.signup}$nextParam');
      } else {
        _navigateAfterAuth();
      }
    }
  }

  Future<void> _showForgotPasswordSheet() async {
    final email = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) =>
          _ForgotPasswordSheet(initialEmail: _emailController.text.trim()),
    );

    if (email != null && email.isNotEmpty && mounted) {
      final sent = await ref
          .read(authNotifierProvider.notifier)
          .sendPasswordResetOtp(email: email);
      if (sent && mounted) {
        _openVerifyOtp();
      }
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

  void _openVerifyOtp() {
    final nextParam = widget.redirectTo != null
        ? '?next=${Uri.encodeComponent(widget.redirectTo!)}'
        : '';
    unawaited(context.push('${AppRoutes.verifyOtp}$nextParam'));
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authNotifierProvider);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final busy = authState.isLoading || _googleLoading;
    final secondaryTextColor = isDark
        ? AppColors.textSecondaryDark
        : AppColors.textSecondaryLight;
    final linkColor = isDark
        ? const Color(0xFFC4B5FD)
        : const Color(0xFF6D28D9);

    return AuthScaffold(
      backgroundDecorations: const [
        _SplitBackdropItem(
          top: 44,
          left: 20,
          angle: -0.22,
          icon: Icons.local_pizza_rounded,
          color: AppColors.sunbeamAmber,
        ),
        _SplitBackdropItem(
          top: 76,
          right: 26,
          angle: 0.18,
          icon: Icons.local_taxi_rounded,
          color: AppColors.bubblegumPink,
        ),
        _SplitBackdropItem(
          top: 195,
          left: 14,
          angle: 0.14,
          icon: Icons.print_rounded,
          color: AppColors.electricSky,
        ),
        _SplitBackdropItem(
          top: 230,
          right: 16,
          angle: -0.20,
          icon: Icons.confirmation_number_rounded,
          color: AppColors.radiantViolet,
        ),
        _SplitBackdropItem(
          top: 375,
          left: 10,
          angle: -0.15,
          icon: Icons.edit_rounded,
          color: AppColors.mintFresh,
        ),
        _SplitBackdropItem(
          top: 410,
          right: 12,
          angle: 0.24,
          icon: Icons.local_cafe_rounded,
          color: AppColors.sunbeamAmber,
        ),
        _SplitBackdropItem(
          bottom: 130,
          left: 18,
          angle: 0.20,
          icon: Icons.shopping_bag_rounded,
          color: AppColors.bubblegumPink,
        ),
        _SplitBackdropItem(
          bottom: 110,
          right: 22,
          angle: -0.18,
          icon: Icons.restaurant_rounded,
          color: AppColors.mintFresh,
        ),
        _SplitBackdropItem(
          bottom: 36,
          left: 44,
          angle: -0.12,
          icon: Icons.flight_takeoff_rounded,
          color: AppColors.electricSky,
        ),
        _SplitBackdropItem(
          bottom: 42,
          right: 48,
          angle: 0.16,
          icon: Icons.menu_book_rounded,
          color: AppColors.radiantViolet,
        ),
      ],
      child: FadeTransition(
        opacity: _fadeAnimation,
        child: SlideTransition(
          position: _slideAnimation,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Center(child: _SpliqoBrandLogo()),
              const SizedBox(height: AppSpacing.md + 4),
              Semantics(
                header: true,
                child: Text(
                  AppStrings.loginTitle,
                  textAlign: TextAlign.center,
                  style: AppTypography.displayLarge.copyWith(
                    fontWeight: FontWeight.w800,
                    color: isDark
                        ? AppColors.textPrimaryDark
                        : AppColors.textPrimaryLight,
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 300),
                  child: Text(
                    AppStrings.loginSubtitle,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: secondaryTextColor,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              GoogleSignInButton(
                label: AppStrings.continueWithGoogle,
                isLoading: _googleLoading,
                onPressed: busy ? null : _handleGoogleSignIn,
              ),
              const SizedBox(height: AppSpacing.md),
              const AuthDivider(text: AppStrings.orSignInWithEmail),
              const SizedBox(height: AppSpacing.md),
              _LoginModeSelector(mode: _mode, onChanged: _switchMode),
              const SizedBox(height: AppSpacing.sm + 4),
              _LoginFormCard(
                isDark: isDark,
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AuthErrorBanner(message: authState.errorMessage),
                      AnimatedSize(
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 200),
                          child: _buildModeFields(theme: theme, isDark: isDark),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      AuthPrimaryButton(
                        label: switch (_mode) {
                          _LoginMode.password => AppStrings.signInCTA,
                          _LoginMode.emailOtp => AppStrings.sendEmailCodeCTA,
                        },
                        trailingIcon: Icons.arrow_forward_rounded,
                        isLoading: authState.isLoading && !_googleLoading,
                        onPressed: busy ? null : _submit,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              Center(
                child: _SignUpFooterPill(
                  isDark: isDark,
                  linkColor: linkColor,
                  secondaryTextColor: secondaryTextColor,
                  onTap: busy
                      ? null
                      : () {
                          ref.read(authNotifierProvider.notifier).clearError();
                          final nextParam = widget.redirectTo != null
                              ? '?next=${Uri.encodeComponent(widget.redirectTo!)}'
                              : '';
                          context.go('${AppRoutes.signup}$nextParam');
                        },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildModeFields({required ThemeData theme, required bool isDark}) {
    final inputFill = isDark ? AppColors.authInputDark : AppColors.surfaceLight;
    final inputBorder = isDark
        ? AppColors.authBorderDark
        : const Color(0xFFE2D9F3);
    final focusBorder = isDark
        ? const Color(0xFFA78BFA)
        : AppColors.radiantViolet;
    final prefixColor = isDark
        ? const Color(0xFFC4B5FD)
        : AppColors.radiantViolet;
    final labelColor = isDark
        ? AppColors.textSecondaryDark
        : AppColors.textSecondaryLight;
    final forgotColor = isDark
        ? const Color(0xFFC4B5FD)
        : const Color(0xFF6D28D9);

    InputDecoration fieldDecoration({
      required String hintText,
      required IconData prefixIcon,
      String? helperText,
      Widget? suffixIcon,
    }) {
      return InputDecoration(
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 14,
        ),
        hintText: hintText,
        helperText: helperText,
        helperMaxLines: 2,
        filled: true,
        fillColor: inputFill,
        prefixIcon: Icon(prefixIcon, color: prefixColor, size: 20),
        prefixIconConstraints: const BoxConstraints(
          minWidth: 44,
          minHeight: 44,
        ),
        suffixIcon: suffixIcon,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: inputBorder, width: 1.3),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: inputBorder, width: 1.3),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: focusBorder, width: 1.8),
        ),
      );
    }

    switch (_mode) {
      case _LoginMode.password:
        return Column(
          key: const ValueKey('password_mode'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _FieldLabel(text: AppStrings.emailLabel, color: labelColor),
            const SizedBox(height: 5),
            TextFormField(
              controller: _emailController,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.email],
              decoration: fieldDecoration(
                hintText: AppStrings.emailHint,
                prefixIcon: Icons.mail_outline_rounded,
              ),
              validator: AuthValidators.validateEmail,
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _FieldLabel(text: AppStrings.passwordLabel, color: labelColor),
                TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.xs,
                    ),
                  ),
                  onPressed: _showForgotPasswordSheet,
                  child: Text(
                    AppStrings.forgotPassword,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: forgotColor,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            TextFormField(
              controller: _passwordController,
              obscureText: _obscurePassword,
              textInputAction: TextInputAction.done,
              autofillHints: const [AutofillHints.password],
              onFieldSubmitted: (_) => _submit(),
              decoration: fieldDecoration(
                hintText: AppStrings.passwordHint,
                prefixIcon: Icons.lock_outline_rounded,
                suffixIcon: IconButton(
                  tooltip: _obscurePassword
                      ? AppStrings.showPasswordTooltip
                      : AppStrings.hidePasswordTooltip,
                  onPressed: () {
                    setState(() => _obscurePassword = !_obscurePassword);
                  },
                  icon: Icon(
                    _obscurePassword
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 20,
                    color: isDark
                        ? AppColors.textSecondaryDark
                        : AppColors.textSecondaryLight,
                  ),
                ),
              ),
              validator: (val) => (val == null || val.isEmpty)
                  ? AppStrings.passwordRequired
                  : null,
            ),
          ],
        );

      case _LoginMode.emailOtp:
        return Column(
          key: const ValueKey('email_otp_mode'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _FieldLabel(text: AppStrings.emailLabel, color: labelColor),
            const SizedBox(height: 5),
            TextFormField(
              controller: _emailController,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.done,
              autofillHints: const [AutofillHints.email],
              onFieldSubmitted: (_) => _submit(),
              decoration: fieldDecoration(
                hintText: AppStrings.emailHint,
                helperText: AppStrings.emailOtpHelper,
                prefixIcon: Icons.mark_email_read_outlined,
              ),
              validator: AuthValidators.validateEmail,
            ),
          ],
        );
    }
  }
}

class _ForgotPasswordSheet extends StatefulWidget {
  const new({required this.initialEmail});

  final String initialEmail;

  @override
  State<_ForgotPasswordSheet> createState() => _ForgotPasswordSheetState();
}

class _ForgotPasswordSheetState extends State<_ForgotPasswordSheet> {
  final _sheetKey = GlobalKey<FormState>();
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialEmail);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sheetTheme = Theme.of(context);
    final sheetDark = sheetTheme.brightness == Brightness.dark;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.lg,
        MediaQuery.viewInsetsOf(context).bottom + AppSpacing.lg,
      ),
      child: Form(
        key: _sheetKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              AppStrings.resetPasswordTitle,
              style: sheetTheme.textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              AppStrings.resetPasswordSubtitle,
              style: sheetTheme.textTheme.bodyMedium?.copyWith(
                color: sheetDark
                    ? AppColors.textSecondaryDark
                    : AppColors.textSecondaryLight,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            TextFormField(
              controller: _controller,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              decoration: const InputDecoration(
                labelText: AppStrings.emailLabel,
                hintText: AppStrings.emailHint,
                prefixIcon: Icon(Icons.mail_outline_rounded),
              ),
              validator: AuthValidators.validateEmail,
            ),
            const SizedBox(height: AppSpacing.lg),
            AuthPrimaryButton(
              label: AppStrings.sendRecoveryCode,
              onPressed: () {
                if (_sheetKey.currentState?.validate() ?? false) {
                  Navigator.of(context).pop(_controller.text.trim());
                }
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _SplitBackdropItem extends StatelessWidget {
  const new({
    required this.icon,
    required this.color,
    required this.angle,
    this.top,
    this.bottom,
    this.left,
    this.right,
  });

  final IconData icon;
  final Color color;
  final double angle;
  final double? top;
  final double? bottom;
  final double? left;
  final double? right;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Positioned(
      top: top,
      bottom: bottom,
      left: left,
      right: right,
      child: ExcludeSemantics(
        child: IgnorePointer(
          child: Transform.rotate(
            angle: angle,
            child: Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: color.withValues(alpha: isDark ? 0.14 : 0.11),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: color.withValues(alpha: isDark ? 0.22 : 0.18),
                ),
              ),
              child: Icon(
                icon,
                size: 19,
                color: color.withValues(alpha: isDark ? 0.58 : 0.55),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SpliqoBrandLogo extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Semantics(
      label: AppStrings.appName,
      image: true,
      excludeSemantics: true,
      child: Hero(
        tag: 'spliqo-brand-logo',
        child: Container(
          width: 104,
          height: 104,
          decoration: BoxDecoration(
            borderRadius: AppRadius.roundedLg,
            border: Border.all(
              color: isDark
                  ? AppColors.radiantVioletLight.withValues(alpha: 0.45)
                  : Colors.white,
              width: 2,
            ),
            boxShadow: AppShadows.crystalFloating,
          ),
          child: ClipRRect(
            borderRadius: AppRadius.roundedLg,
            child: Image.asset(
              'assets/images/spliqo_logo.png',
              fit: BoxFit.cover,
            ),
          ),
        ),
      ),
    );
  }
}

class _SignUpFooterPill extends StatelessWidget {
  const new({
    required this.isDark,
    required this.linkColor,
    required this.secondaryTextColor,
    required this.onTap,
  });

  final bool isDark;
  final Color linkColor;
  final Color secondaryTextColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surfaceColor = isDark
        ? AppColors.authSurfaceDark.withValues(alpha: 0.78)
        : Colors.white.withValues(alpha: 0.80);
    final borderColor = isDark
        ? AppColors.authBorderDark
        : const Color(0xFFE9D5FF);
    final chipBg = isDark
        ? AppColors.radiantViolet.withValues(alpha: 0.26)
        : const Color(0xFFF3E8FF);

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 4, 6, 4),
      decoration: BoxDecoration(
        color: surfaceColor,
        borderRadius: AppRadius.roundedFull,
        border: Border.all(color: borderColor),
        boxShadow: isDark ? null : AppShadows.softCard,
      ),
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          Text(
            AppStrings.newToSpliqo,
            style: theme.textTheme.bodySmall?.copyWith(
              color: secondaryTextColor,
              fontWeight: FontWeight.w600,
              fontSize: 13,
            ),
          ),
          TextButton(
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 40),
              backgroundColor: chipBg,
              foregroundColor: linkColor,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              shape: const RoundedRectangleBorder(
                borderRadius: AppRadius.roundedFull,
              ),
            ),
            onPressed: onTap,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  AppStrings.createAccountCTA,
                  style: TextStyle(
                    color: linkColor,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 4),
                Icon(Icons.arrow_forward_rounded, size: 15, color: linkColor),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LoginFormCard extends StatelessWidget {
  const new({required this.isDark, required this.child});

  final bool isDark;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: isDark
            ? AppColors.authSurfaceDark.withValues(alpha: 0.92)
            : Colors.white.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: isDark ? AppColors.authBorderDark : const Color(0xFFE9D5FF),
          width: 1.2,
        ),
        boxShadow: isDark ? null : AppShadows.softCard,
      ),
      child: child,
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const new({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: AppSpacing.xs),
      child: Text(
        text,
        style: AppTypography.labelMedium.copyWith(
          color: color,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.3,
        ),
      ),
    );
  }
}

class _LoginModeSelector extends StatelessWidget {
  const new({required this.mode, required this.onChanged});

  final _LoginMode mode;
  final ValueChanged<_LoginMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final trackColor = isDark
        ? const Color(0xFF161226)
        : const Color(0xFFEDE9FE);
    final trackBorder = isDark
        ? AppColors.authBorderDark
        : const Color(0xFFDDD6FE);

    final alignment = switch (mode) {
      _LoginMode.password => Alignment.centerLeft,
      _LoginMode.emailOtp => Alignment.centerRight,
    };

    return Container(
      height: 50,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: trackColor,
        borderRadius: AppRadius.roundedFull,
        border: Border.all(color: trackBorder),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            alignment: alignment,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            child: FractionallySizedBox(
              widthFactor: 0.5,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: isDark
                      ? const LinearGradient(
                          colors: [AppColors.radiantViolet, Color(0xFF4F46E5)],
                        )
                      : null,
                  color: isDark ? null : AppColors.surfaceLight,
                  borderRadius: AppRadius.roundedFull,
                  boxShadow: isDark ? null : AppShadows.softCard,
                ),
              ),
            ),
          ),
          Row(
            children: [
              _ModeTab(
                icon: Icons.key_rounded,
                label: AppStrings.passwordTab,
                selected: mode == _LoginMode.password,
                onTap: () => onChanged(_LoginMode.password),
              ),
              _ModeTab(
                icon: Icons.mark_email_read_outlined,
                label: AppStrings.emailOtpTab,
                selected: mode == _LoginMode.emailOtp,
                onTap: () => onChanged(_LoginMode.emailOtp),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ModeTab extends StatelessWidget {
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final color = selected
        ? (isDark ? Colors.white : const Color(0xFF4C1D95))
        : (isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight);

    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        child: InkWell(
          borderRadius: AppRadius.roundedFull,
          onTap: onTap,
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 16, color: color),
                const SizedBox(width: 6),
                Flexible(
                  child: AnimatedDefaultTextStyle(
                    duration: const Duration(milliseconds: 180),
                    style: AppTypography.labelMedium.copyWith(
                      color: color,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                      letterSpacing: 0.1,
                    ),
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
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
}
