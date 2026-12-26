import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/router/route_paths.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/theme/app_typography.dart';
import 'package:spliqo/core/validation/auth_validators.dart';
import 'package:spliqo/presentation/widgets/auth_widgets.dart';
import 'package:spliqo/state/auth_provider.dart';

/// Aesthetic animated Sign Up screen supporting native Google Sign-In
/// and Email + Password registration (display name, email, password).
class SignupScreen extends ConsumerStatefulWidget {
  const new({super.key, this.redirectTo});

  final String? redirectTo;

  @override
  ConsumerState<SignupScreen> createState() => _SignupScreenState();
}

class _SignupScreenState extends ConsumerState<SignupScreen>
    with SingleTickerProviderStateMixin {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();

  bool _obscurePassword = true;
  bool _obscureConfirm = true;
  bool _googleLoading = false;
  bool _prefilledGoogleName = false;
  String _livePassword = '';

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
    _passwordController.addListener(_onPasswordChanged);
  }

  void _onPasswordChanged() {
    if (_livePassword != _passwordController.text) {
      setState(() => _livePassword = _passwordController.text);
    }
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
    _passwordController.removeListener(_onPasswordChanged);
    _entranceController.dispose();
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    final ok = await ref
        .read(authNotifierProvider.notifier)
        .signUpWithEmail(
          displayName: _nameController.text,
          email: _emailController.text,
          password: _passwordController.text,
        );

    if (!ok || !mounted) {
      return;
    }

    final authState = ref.read(authNotifierProvider);
    if (authState.pendingOtp != null) {
      final nextParam = widget.redirectTo != null
          ? '?next=${Uri.encodeComponent(widget.redirectTo!)}'
          : '';
      unawaited(context.push('${AppRoutes.verifyOtp}$nextParam'));
      return;
    }

    if (authState.isAuthenticated) {
      _navigateAfterAuth();
    }
  }

  Future<void> _handleGoogleSignUp() async {
    setState(() => _googleLoading = true);
    final ok = await ref.read(authNotifierProvider.notifier).signInWithGoogle();
    if (!mounted) {
      return;
    }
    setState(() => _googleLoading = false);
    if (ok && !ref.read(authNotifierProvider).needsProfileCompletion) {
      _navigateAfterAuth();
    }
  }

  Future<void> _completeGoogleOnboarding() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    final ok = await ref
        .read(authNotifierProvider.notifier)
        .completeGoogleOnboarding(_nameController.text);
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
    final isGoogleOnboarding = authState.needsProfileCompletion;
    if (isGoogleOnboarding && !_prefilledGoogleName) {
      _prefilledGoogleName = true;
      final initialName = authState.user?.displayName ?? '';
      if (initialName.isNotEmpty && initialName != 'Spliqo User') {
        _nameController.text = initialName;
      }
    }
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final busy = authState.isLoading || _googleLoading;
    final secondaryTextColor = colors.textSecondary;
    final linkColor = colors.primaryFg;
    final inputFill = colors.inputFill;
    final inputBorder = colors.border;
    final focusBorder = isDark
        ? AppColors.brandPrimaryLight
        : AppColors.brandPrimary;
    final prefixColor = colors.primaryFg;

    InputDecoration fieldDecoration({
      required String hintText,
      required IconData prefixIcon,
      Widget? suffixIcon,
    }) {
      return InputDecoration(
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 14,
        ),
        hintText: hintText,
        counterText: '',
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

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          ref.read(authNotifierProvider.notifier).clearError();
        }
      },
      child: AuthScaffold(
        child: FadeTransition(
          opacity: _fadeAnimation,
          child: SlideTransition(
            position: _slideAnimation,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Semantics(
                    label: AppStrings.appName,
                    image: true,
                    excludeSemantics: true,
                    child: Hero(
                      tag: 'spliqo-brand-logo',
                      child: Container(
                        width: 100,
                        height: 100,
                        decoration: BoxDecoration(
                          borderRadius: AppRadius.roundedLg,
                          border: Border.all(color: colors.border, width: 1.5),
                          boxShadow: isDark ? null : AppShadows.floatingSurface,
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
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Semantics(
                  header: true,
                  child: Text(
                    isGoogleOnboarding
                        ? AppStrings.completeProfileTitle
                        : AppStrings.signupTitle,
                    textAlign: TextAlign.center,
                    style: AppTypography.displayLarge.copyWith(
                      fontWeight: FontWeight.w800,
                      color: colors.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 310),
                    child: Text(
                      isGoogleOnboarding
                          ? AppStrings.completeProfileSubtitle
                          : AppStrings.signupSubtitle,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: secondaryTextColor,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                if (!isGoogleOnboarding) ...[
                  GoogleSignInButton(
                    label: AppStrings.signUpWithGoogle,
                    isLoading: _googleLoading,
                    onPressed: busy ? null : _handleGoogleSignUp,
                  ),
                  const SizedBox(height: AppSpacing.md),
                  const AuthDivider(text: AppStrings.orSignUpWithEmail),
                  const SizedBox(height: AppSpacing.md),
                ],
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(color: colors.border, width: 1.2),
                    boxShadow: isDark ? null : AppShadows.softCard,
                  ),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        AuthErrorBanner(message: authState.errorMessage),
                        _SignupFieldLabel(
                          text: AppStrings.displayNameLabel,
                          color: secondaryTextColor,
                        ),
                        const SizedBox(height: 5),
                        TextFormField(
                          controller: _nameController,
                          textCapitalization: TextCapitalization.words,
                          textInputAction: isGoogleOnboarding
                              ? TextInputAction.done
                              : TextInputAction.next,
                          maxLength: AuthValidators.maxDisplayNameLength,
                          autofillHints: const [AutofillHints.name],
                          onFieldSubmitted: isGoogleOnboarding
                              ? (_) => _completeGoogleOnboarding()
                              : null,
                          decoration: fieldDecoration(
                            hintText: AppStrings.displayNameHint,
                            prefixIcon: Icons.person_outline_rounded,
                          ),
                          validator: AuthValidators.validateDisplayName,
                        ),
                        if (!isGoogleOnboarding) ...[
                          const SizedBox(height: 12),
                          _SignupFieldLabel(
                            text: AppStrings.emailLabel,
                            color: secondaryTextColor,
                          ),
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
                          const SizedBox(height: 12),
                          _SignupFieldLabel(
                            text: AppStrings.passwordLabel,
                            color: secondaryTextColor,
                          ),
                          const SizedBox(height: 5),
                          TextFormField(
                            controller: _passwordController,
                            obscureText: _obscurePassword,
                            textInputAction: TextInputAction.next,
                            autofillHints: const [AutofillHints.newPassword],
                            decoration: fieldDecoration(
                              hintText: AppStrings.passwordHint,
                              prefixIcon: Icons.lock_outline_rounded,
                              suffixIcon: IconButton(
                                tooltip: _obscurePassword
                                    ? AppStrings.showPasswordTooltip
                                    : AppStrings.hidePasswordTooltip,
                                onPressed: () {
                                  setState(
                                    () => _obscurePassword = !_obscurePassword,
                                  );
                                },
                                icon: Icon(
                                  _obscurePassword
                                      ? Icons.visibility_outlined
                                      : Icons.visibility_off_outlined,
                                  size: 20,
                                  color: secondaryTextColor,
                                ),
                              ),
                            ),
                            validator: AuthValidators.validatePassword,
                          ),
                          PasswordStrengthMeter(password: _livePassword),
                          const SizedBox(height: 12),
                          _SignupFieldLabel(
                            text: AppStrings.confirmPasswordLabel,
                            color: secondaryTextColor,
                          ),
                          const SizedBox(height: 5),
                          TextFormField(
                            controller: _confirmPasswordController,
                            obscureText: _obscureConfirm,
                            textInputAction: TextInputAction.done,
                            autofillHints: const [AutofillHints.newPassword],
                            onFieldSubmitted: (_) => _submit(),
                            decoration: fieldDecoration(
                              hintText: AppStrings.passwordHint,
                              prefixIcon: Icons.verified_user_outlined,
                              suffixIcon: IconButton(
                                tooltip: _obscureConfirm
                                    ? AppStrings.showPasswordTooltip
                                    : AppStrings.hidePasswordTooltip,
                                onPressed: () {
                                  setState(
                                    () => _obscureConfirm = !_obscureConfirm,
                                  );
                                },
                                icon: Icon(
                                  _obscureConfirm
                                      ? Icons.visibility_outlined
                                      : Icons.visibility_off_outlined,
                                  size: 20,
                                  color: secondaryTextColor,
                                ),
                              ),
                            ),
                            validator: (val) =>
                                AuthValidators.validateConfirmPassword(
                                  val,
                                  _passwordController.text,
                                ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        Text(
                          AppStrings.privacyClaimsNotice,
                          style: AppTypography.bodySmall.copyWith(
                            color: colors.textMuted,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.md),
                        AuthPrimaryButton(
                          label: isGoogleOnboarding
                              ? AppStrings.continueCTA
                              : AppStrings.createAccountButton,
                          trailingIcon: Icons.arrow_forward_rounded,
                          isLoading: authState.isLoading && !_googleLoading,
                          onPressed: busy
                              ? null
                              : (isGoogleOnboarding
                                    ? _completeGoogleOnboarding
                                    : _submit),
                        ),
                      ],
                    ),
                  ),
                ),
                if (!isGoogleOnboarding) ...[
                  const SizedBox(height: AppSpacing.lg),
                  Center(
                    child: _SignInFooterPill(
                      isDark: isDark,
                      linkColor: linkColor,
                      secondaryTextColor: secondaryTextColor,
                      onTap: busy
                          ? null
                          : () {
                              ref
                                  .read(authNotifierProvider.notifier)
                                  .clearError();
                              final nextParam = widget.redirectTo != null
                                  ? '?next=${Uri.encodeComponent(widget.redirectTo!)}'
                                  : '';
                              context.go('${AppRoutes.login}$nextParam');
                            },
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SignupFieldLabel extends StatelessWidget {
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

class _SignInFooterPill extends StatelessWidget {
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
    final colors = AppSemanticColors.of(context);

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 4, 6, 4),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedFull,
        border: Border.all(color: colors.border),
        boxShadow: isDark ? null : AppShadows.softCard,
      ),
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          Text(
            AppStrings.alreadyHaveAccount,
            style: theme.textTheme.bodySmall?.copyWith(
              color: secondaryTextColor,
              fontWeight: FontWeight.w600,
              fontSize: 13,
            ),
          ),
          TextButton(
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 40),
              backgroundColor: colors.primarySoftBg,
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
                  AppStrings.signInCTA,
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
