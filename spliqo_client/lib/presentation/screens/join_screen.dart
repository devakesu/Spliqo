import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/errors/failures.dart';
import 'package:spliqo/core/router/route_paths.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_gradients.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/spliqo_invite_link.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/presentation/screens/active_room_screen.dart';
import 'package:spliqo/presentation/screens/travel_participant_screen.dart';
import 'package:spliqo/presentation/screens/travel_ride_participant_screen.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/session_providers.dart';

/// Screen allowing guests to enter a 6-character room code or join via token.
class JoinScreen extends ConsumerStatefulWidget {
  const new({this.initialToken, super.key});

  final String? initialToken;

  @override
  ConsumerState<JoinScreen> createState() => _JoinScreenState();
}

class _JoinScreenState extends ConsumerState<JoinScreen> {
  final _codeController = TextEditingController();
  final _nameController = TextEditingController();
  bool _isLoading = false;
  String? _errorMessage;

  bool get _isDeepLink => widget.initialToken != null;

  @override
  void initState() {
    super.initState();
    if (widget.initialToken != null) {
      _codeController.text = widget.initialToken!;
    }
    final savedName = ref.read(authNotifierProvider).user?.displayName;
    if (savedName != null && savedName.isNotEmpty) {
      _nameController.text = savedName;
    }
  }

  @override
  void dispose() {
    _codeController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _handleJoin() async {
    if (_isLoading) {
      return;
    }
    final raw = _codeController.text;
    final extracted = raw.contains('://')
        ? SpliqoInviteLink.extractCodeFromText(raw)
        : raw;
    final code = extracted != null
        ? SpliqoInviteLink.normalizeForSubmit(extracted)
        : null;
    final name = _nameController.text.trim();

    if (code == null) {
      setState(() => _errorMessage = 'Please enter a valid invite link.');
      return;
    }
    if (name.isEmpty) {
      setState(() => _errorMessage = 'Please enter your display name.');
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      // 1. Persist user's table display name strictly to KeyStore
      await ref.read(authNotifierProvider.notifier).updateDisplayName(name);

      // 2. Call backend participant join API
      final participant = await ref
          .read(sessionRepositoryProvider)
          .joinSession(inviteToken: code, displayName: name);

      final sessionId = participant.sessionId;
      final isRide = participant.sessionCategory == SessionCategory.travelRide;
      final isTravel =
          participant.sessionCategory == SessionCategory.travelTransit;
      ref.invalidate(activeSessionsProvider);
      if (mounted) {
        if (GoRouter.maybeOf(context) != null) {
          unawaited(
            context.push(
              isRide
                  ? AppRoutes.travelRideSession(sessionId)
                  : (isTravel
                        ? AppRoutes.travelSession(sessionId)
                        : AppRoutes.room(sessionId)),
            ),
          );
        } else {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => isRide
                  ? TravelRideParticipantScreen(sessionId: sessionId)
                  : (isTravel
                        ? TravelParticipantScreen(sessionId: sessionId)
                        : ActiveRoomScreen(sessionId: sessionId)),
            ),
          );
        }
      }
    } on Failure catch (e) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isLoading = false;
        _errorMessage = e.message;
      });
    } on Exception {
      if (!mounted) {
        return;
      }
      setState(() {
        _isLoading = false;
        _errorMessage = 'Could not join this split. Please check the invite link and try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: Text(_isDeepLink ? 'Split Invitation' : AppStrings.joinTitle),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Deep Link Invitation Card or Standard Join Icon
                Center(
                  child: Container(
                    width: 76,
                    height: 76,
                    decoration: BoxDecoration(
                      gradient: AppGradients.secondaryOcean,
                      borderRadius: AppRadius.roundedXl,
                      boxShadow: isDark ? null : AppShadows.softCard,
                    ),
                    child: Center(
                      child: Icon(
                        _isDeepLink
                            ? Icons.group_add_rounded
                            : Icons.connect_without_contact_rounded,
                        color: AppColors.white,
                        size: 38,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  _isDeepLink ? "You're Invited to a Split!" : 'Join a Split',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  _isDeepLink
                      ? 'Accept the invitation to claim your share in real-time.'
                      : 'Enter the invite code from your host or scan the Spliqo QR code.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
                const SizedBox(height: AppSpacing.xl),

                // Token / Room Code Card
                if (_isDeepLink) ...[
                  Container(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    decoration: BoxDecoration(
                      color: colors.primarySoftBg,
                      borderRadius: AppRadius.roundedLg,
                      border: Border.all(color: colors.primaryBorder),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.key_rounded,
                          color: colors.primaryFg,
                          size: 20,
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Flexible(
                          child: Text(
                            'Invite Code: ${_codeController.text}',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: colors.primaryFg,
                              letterSpacing: 1.2,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                ] else ...[
                  Text(
                    AppStrings.joinCodeLabel,
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  TextField(
                    controller: _codeController,
                    autocorrect: false,
                    enableSuggestions: false,
                    inputFormatters: [
                      LengthLimitingTextInputFormatter(
                        SpliqoInviteLink.maxCodeLength,
                      ),
                    ],
                    decoration: const InputDecoration(
                      hintText: AppStrings.joinCodeHint,
                      prefixIcon: Icon(Icons.tag_rounded),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                ],

                // Display Name Input
                Text(
                  'Your Display Name',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                TextField(
                  controller: _nameController,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    hintText: 'e.g. Alex',
                    prefixIcon: Icon(Icons.person_outline_rounded),
                  ),
                ),

                AnimatedSize(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: _errorMessage != null
                      ? Container(
                          margin: const EdgeInsets.only(top: AppSpacing.md),
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.md,
                            vertical: AppSpacing.sm + 4,
                          ),
                          decoration: BoxDecoration(
                            color: colors.errorSoftBg,
                            borderRadius: AppRadius.roundedMd,
                            border: Border.all(color: colors.errorBorder),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.error_outline_rounded,
                                color: colors.errorFg,
                                size: 18,
                              ),
                              const SizedBox(width: AppSpacing.sm),
                              Expanded(
                                child: Text(
                                  _errorMessage!,
                                  style: TextStyle(
                                    color: colors.errorFg,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        )
                      : const SizedBox.shrink(),
                ),

                const SizedBox(height: AppSpacing.xl),

                // Submit Button
                ElevatedButton.icon(
                  onPressed: _isLoading ? null : _handleJoin,
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                    shape: const RoundedRectangleBorder(
                      borderRadius: AppRadius.roundedLg,
                    ),
                  ),
                  icon: _isLoading
                      ? const SpliqoProgressIndicator.compact(
                          size: 20,
                          color: AppColors.white,
                        )
                      : Icon(
                          _isDeepLink
                              ? Icons.check_circle_rounded
                              : Icons.login_rounded,
                          size: 20,
                        ),
                  label: Text(
                    _isDeepLink
                        ? 'Accept & Join Split'
                        : AppStrings.joinRoomCTA,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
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
