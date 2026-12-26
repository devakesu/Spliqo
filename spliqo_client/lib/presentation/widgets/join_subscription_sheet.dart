import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_gradients.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/spliqo_invite_link.dart';
import 'package:spliqo/domain/models/subscription_models.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';
import 'package:spliqo/presentation/widgets/subscription_ui_kit.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/subscription_providers.dart';

/// Modal bottom sheet to join a recurring subscription via live QR scan or
/// invite link, styled for full visual parity with Home's `JoinRoomSheet`.
class JoinSubscriptionSheet extends ConsumerStatefulWidget {
  const new({this.initialToken, this.scannerBuilder, super.key});

  final String? initialToken;
  final Widget Function(BuildContext, void Function(String))? scannerBuilder;

  static Future<String?> show(BuildContext context, {String? initialToken}) {
    return showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => JoinSubscriptionSheet(initialToken: initialToken),
    );
  }

  @override
  ConsumerState<JoinSubscriptionSheet> createState() =>
      _JoinSubscriptionSheetState();
}

class _JoinSubscriptionSheetState extends ConsumerState<JoinSubscriptionSheet>
    with WidgetsBindingObserver {
  final _tokenController = TextEditingController();
  final _tokenFocusNode = FocusNode();
  MobileScannerController? _scannerController;
  SubscriptionInvitePreviewModel? _preview;
  Timer? _previewDebounceTimer;
  Timer? _invalidHintTimer;
  int _previewRequestSeq = 0;
  String? _lastValidatedToken;
  String _lastInputText = '';
  bool _hasScannedCode = false;
  bool _showInvalidQrHint = false;
  bool _isPreviewing = false;
  bool _isJoining = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tokenController.addListener(_onTokenChanged);
    final initial = widget.initialToken?.trim();
    if (initial != null && initial.isNotEmpty) {
      final token =
          SpliqoInviteLink.extractSubscriptionTokenFromText(initial) ??
          SpliqoInviteLink.extractSubscriptionToken(initial) ??
          initial;
      _lastInputText = token;
      _tokenController.text = token;
      _hasScannedCode = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(_fetchPreview(token));
        }
      });
    }
    if (widget.scannerBuilder == null) {
      _scannerController = MobileScannerController(
        formats: const [BarcodeFormat.qrCode],
        detectionTimeoutMs: 400,
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _previewDebounceTimer?.cancel();
    _invalidHintTimer?.cancel();
    _tokenController
      ..removeListener(_onTokenChanged)
      ..dispose();
    _tokenFocusNode.dispose();
    unawaited(_scannerController?.dispose());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _scannerController;
    if (controller == null || _hasScannedCode) {
      return;
    }
    if (state == AppLifecycleState.resumed) {
      unawaited(_safeStartScanner());
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      unawaited(_safeStopScanner());
    }
  }

  Future<void> _safeStartScanner() async {
    try {
      await _scannerController?.start();
    } on Object {
      // Camera unavailable or permission denied; paste fallback remains active.
    }
  }

  Future<void> _safeStopScanner() async {
    try {
      await _scannerController?.stop();
    } on Object {
      // Ignore stop errors during teardown/backgrounding.
    }
  }

  void _onTokenChanged() {
    final text = _tokenController.text;
    if (text.contains('://')) {
      final extracted = SpliqoInviteLink.extractSubscriptionTokenFromText(text);
      if (extracted != null && extracted != text) {
        _lastInputText = extracted;
        _tokenController.value = TextEditingValue(
          text: extracted,
          selection: TextSelection.collapsed(offset: extracted.length),
        );
        _schedulePreview(extracted);
        return;
      }
    }
    if (text == _lastInputText) {
      return;
    }
    _lastInputText = text;
    if (!mounted) {
      return;
    }
    setState(() {
      _error = null;
      _preview = null;
      _lastValidatedToken = null;
      _isPreviewing = false;
    });
    _schedulePreview(text);
  }

  void _schedulePreview(String rawInput) {
    _previewDebounceTimer?.cancel();
    final token = SpliqoInviteLink.extractSubscriptionToken(rawInput);
    if (token == null || token.length < SpliqoInviteLink.minTokenLength) {
      return;
    }
    _previewDebounceTimer = Timer(const Duration(milliseconds: 450), () {
      if (mounted) {
        unawaited(_fetchPreview(rawInput, silentInvalid: true));
      }
    });
  }

  void _triggerInvalidQrHint() {
    if (!mounted) {
      return;
    }
    if (!_showInvalidQrHint) {
      unawaited(HapticFeedback.lightImpact());
      setState(() => _showInvalidQrHint = true);
    }
    _invalidHintTimer?.cancel();
    _invalidHintTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() => _showInvalidQrHint = false);
      }
    });
  }

  void _onRawQr(String raw) {
    if (_hasScannedCode) {
      return;
    }
    final token =
        SpliqoInviteLink.extractSubscriptionTokenFromText(raw) ??
        SpliqoInviteLink.extractSubscriptionToken(raw);
    if (token == null) {
      _triggerInvalidQrHint();
      return;
    }
    _invalidHintTimer?.cancel();
    _previewDebounceTimer?.cancel();
    _lastInputText = token;
    unawaited(HapticFeedback.mediumImpact());
    setState(() {
      _hasScannedCode = true;
      _showInvalidQrHint = false;
      _error = null;
      _tokenController.value = TextEditingValue(
        text: token,
        selection: TextSelection.collapsed(offset: token.length),
      );
    });
    unawaited(_safeStopScanner());
    unawaited(_fetchPreview(token));
  }

  Future<void> _resumeScanning() async {
    _tokenFocusNode.unfocus();
    setState(() {
      _hasScannedCode = false;
      _showInvalidQrHint = false;
      _error = null;
      _preview = null;
      _lastValidatedToken = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_safeStartScanner());
      }
    });
  }

  Future<void> _fetchPreview(
    String rawInput, {
    bool silentInvalid = false,
  }) async {
    _previewDebounceTimer?.cancel();
    final token =
        SpliqoInviteLink.extractSubscriptionTokenFromText(rawInput) ??
        SpliqoInviteLink.extractSubscriptionToken(rawInput);
    if (token == null) {
      if (!silentInvalid) {
        setState(() => _error = 'Enter a valid invite link or token.');
      }
      return;
    }
    if (token == _lastValidatedToken && _preview != null) {
      return;
    }
    final seq = ++_previewRequestSeq;
    setState(() {
      _isPreviewing = true;
      _error = null;
      _preview = null;
    });
    try {
      final preview = await ref
          .read(subscriptionRepositoryProvider)
          .previewTemplateInvite(inviteToken: token);
      if (!mounted || seq != _previewRequestSeq) {
        return;
      }
      setState(() {
        _preview = preview;
        _lastValidatedToken = token;
        _isPreviewing = false;
      });
    } on Object {
      if (!mounted || seq != _previewRequestSeq) {
        return;
      }
      setState(() {
        _isPreviewing = false;
        _lastValidatedToken = null;
        if (!silentInvalid) {
          _error = 'This invite link is invalid or has expired.';
        }
      });
    }
  }

  Future<void> _join() async {
    _previewDebounceTimer?.cancel();
    _previewRequestSeq++;
    final token =
        SpliqoInviteLink.extractSubscriptionTokenFromText(
          _tokenController.text,
        ) ??
        SpliqoInviteLink.extractSubscriptionToken(_tokenController.text);
    if (token == null) {
      setState(
        () => _error =
            'Scan a Spliqo subscription QR or paste a valid invite link.',
      );
      return;
    }
    if (_isJoining) {
      return;
    }
    setState(() {
      _isJoining = true;
      _error = null;
    });
    try {
      final name = ref.read(authNotifierProvider).user?.displayName.trim();
      final result = await ref
          .read(subscriptionRepositoryProvider)
          .joinTemplate(
            inviteToken: token,
            displayName: (name != null && name.isNotEmpty) ? name : null,
          );
      if (!mounted) {
        return;
      }
      ref.invalidate(subscriptionsHubProvider);
      SpliqoToast.success(
        context,
        result.alreadyMember
            ? 'You are already in ${result.title}.'
            : 'Joined ${result.title}!',
      );
      Navigator.of(context).pop(result.templateId);
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() {
        _isJoining = false;
        _error = 'Could not join this subscription. Please retry.';
      });
    }
  }

  Widget _buildScannerArea(
    BuildContext context,
    AppSemanticColors colors, {
    required bool isKeyboardOpen,
  }) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final screenHeight = MediaQuery.sizeOf(context).height;
    final targetHeight = isKeyboardOpen
        ? 0.0
        : (screenHeight * 0.28).clamp(180.0, 240.0);

    final scannerBox = SizedBox(
      height: targetHeight,
      child: ClipRRect(
        borderRadius: AppRadius.roundedLg,
        child: DecoratedBox(
          decoration: const BoxDecoration(color: AppColors.previewBackdropDark),
          child: _hasScannedCode
              ? _buildScannedSuccessPanel()
              : Stack(
                  fit: StackFit.expand,
                  children: [
                    _buildLiveCameraView(context),
                    if (_showInvalidQrHint)
                      Positioned(
                        left: AppSpacing.md,
                        right: AppSpacing.md,
                        bottom: AppSpacing.sm + 2,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm + 2,
                            vertical: AppSpacing.xs + 2,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.previewBackdropDark.withValues(
                              alpha: 0.85,
                            ),
                            borderRadius: AppRadius.roundedFull,
                          ),
                          child: const Text(
                            'Scan a valid Spliqo subscription QR code',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: AppColors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ),
    );

    if (disableAnimations) {
      return scannerBox;
    }
    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      child: scannerBox,
    );
  }

  Widget _buildLiveCameraView(BuildContext context) {
    final testBuilder = widget.scannerBuilder;
    if (testBuilder != null) {
      return testBuilder(context, _onRawQr);
    }
    final controller = _scannerController!;
    return MobileScanner(
      controller: controller,
      onDetect: (capture) {
        for (final barcode in capture.barcodes) {
          final raw = barcode.rawValue;
          if (raw != null && raw.trim().isNotEmpty) {
            _onRawQr(raw);
            return;
          }
        }
      },
      errorBuilder: (context, error) {
        final isPermissionDenied =
            error.errorCode == MobileScannerErrorCode.permissionDenied;
        return ColoredBox(
          color: AppColors.previewBackdropDark,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isPermissionDenied
                        ? Icons.no_photography_outlined
                        : Icons.videocam_off_outlined,
                    color: AppColors.previewHintFg,
                    size: 32,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    isPermissionDenied
                        ? 'Camera access is needed to scan QR codes.'
                        : 'Camera unavailable right now.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: AppColors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  const Text(
                    'Paste the invite link below.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: AppColors.previewHintFg,
                      fontSize: 12,
                    ),
                  ),
                  if (isPermissionDenied) ...[
                    const SizedBox(height: AppSpacing.sm),
                    TextButton(
                      onPressed: () => unawaited(_safeStartScanner()),
                      child: const Text(
                        'Try again',
                        style: TextStyle(
                          color: AppColors.brandPrimaryLight,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildScannedSuccessPanel() {
    return ColoredBox(
      color: AppColors.previewBackdropDark,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: AppColors.brandPrimary.withValues(alpha: 0.25),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: AppColors.brandPrimaryLight,
                    width: 1.5,
                  ),
                ),
                child: const Icon(
                  Icons.check_rounded,
                  color: AppColors.brandPrimaryLight,
                  size: 28,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              const Text(
                AppStrings.joinQrFilledTitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: AppColors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              TextButton.icon(
                onPressed: () => unawaited(_resumeScanning()),
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.brandPrimaryLight,
                  minimumSize: const Size(48, 48),
                ),
                icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                label: const Text(AppStrings.joinScanAgainCTA),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPreviewSlot(BuildContext context, AppSemanticColors colors) {
    final theme = Theme.of(context);
    final preview = _preview;
    if (_isPreviewing) {
      return Padding(
        padding: const EdgeInsets.only(top: AppSpacing.md),
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm + 4,
          ),
          decoration: BoxDecoration(
            color: colors.surfaceVariant,
            borderRadius: AppRadius.roundedMd,
            border: Border.all(color: colors.border),
          ),
          child: Row(
            children: [
              SpliqoProgressIndicator.compact(
                size: 18,
                color: colors.primaryFg,
              ),
              const SizedBox(width: AppSpacing.sm + 2),
              Text(
                'Checking invite link…',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (preview == null) {
      return const SizedBox.shrink();
    }
    final pal = subscriptionPaletteForKey(colors, preview.iconKey);
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: pal.softBg,
          borderRadius: AppRadius.roundedLg,
          border: Border.all(color: pal.border),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: pal.solidBg,
                borderRadius: AppRadius.roundedMd,
              ),
              child: Icon(
                subscriptionIconForKey(preview.iconKey),
                color: AppColors.white,
                size: 22,
              ),
            ),
            const SizedBox(width: AppSpacing.sm + 4),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    preview.title,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: colors.textPrimary,
                    ),
                  ),
                  Text(
                    'Hosted by ${preview.hostDisplayName} · ${preview.cadence.label} · ${preview.memberCount} members',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            if (preview.defaultAmountPaise != null)
              Text(
                CurrencyFormatter.formatPaise(preview.defaultAmountPaise!),
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w900,
                  color: colors.textPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final displayName =
        ref.watch(authNotifierProvider).user?.displayName.trim() ?? '';
    final mediaQuery = MediaQuery.of(context);
    final isKeyboardOpen = mediaQuery.viewInsets.bottom > 0;
    final bottomPadding =
        mediaQuery.viewInsets.bottom +
        mediaQuery.padding.bottom +
        AppSpacing.md;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AppRadius.xl),
        ),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: mediaQuery.size.height * 0.9),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.sm + 4,
            AppSpacing.lg,
            bottomPadding,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.dragHandle,
                    borderRadius: AppRadius.roundedFull,
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: const BoxDecoration(
                      gradient: AppGradients.secondaryOcean,
                      borderRadius: AppRadius.roundedMd,
                    ),
                    child: const Center(
                      child: Icon(
                        Icons.autorenew_rounded,
                        color: AppColors.white,
                        size: 22,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm + 4),
                  Expanded(
                    child: Text(
                      'Join a Subscription',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                        color: colors.textPrimary,
                      ),
                    ),
                  ),
                  if (displayName.isNotEmpty) ...[
                    const SizedBox(width: AppSpacing.sm),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm,
                        vertical: AppSpacing.xs,
                      ),
                      decoration: BoxDecoration(
                        color: colors.surfaceVariant,
                        borderRadius: AppRadius.roundedFull,
                        border: Border.all(color: colors.border),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.person_rounded,
                            size: 14,
                            color: colors.textSecondary,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            displayName,
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: colors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: AppSpacing.sm + 4),
              Text(
                'Scan a subscription QR code or paste an invite link to join recurring cycles.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.textSecondary,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Divider(height: 1, color: colors.border),
              const SizedBox(height: AppSpacing.md),
              _buildScannerArea(
                context,
                colors,
                isKeyboardOpen: isKeyboardOpen,
              ),
              if (!isKeyboardOpen) ...[
                const SizedBox(height: AppSpacing.md),
                Row(
                  children: [
                    Expanded(child: Divider(height: 1, color: colors.border)),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm + 2,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.keyboard_alt_outlined,
                            size: 14,
                            color: colors.textMuted,
                          ),
                          const SizedBox(width: AppSpacing.xs),
                          Text(
                            'or paste link',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colors.textMuted,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(child: Divider(height: 1, color: colors.border)),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm + 4),
              ],
              Row(
                children: [
                  Icon(Icons.key_rounded, size: 16, color: colors.primaryFg),
                  const SizedBox(width: AppSpacing.xs + 2),
                  Text(
                    AppStrings.joinCodeLabel,
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: colors.textPrimary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs + 2),
              TextField(
                controller: _tokenController,
                focusNode: _tokenFocusNode,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.go,
                onSubmitted: (_) => unawaited(_join()),
                decoration: InputDecoration(
                  hintText: 'devakesu-spliqo://sub-join/…',
                  prefixIcon: const Icon(Icons.tag_rounded),
                  suffixIcon: _tokenController.text.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.close_rounded),
                          tooltip: 'Clear link',
                          onPressed: () {
                            _tokenController.clear();
                            if (_hasScannedCode) {
                              unawaited(_resumeScanning());
                            }
                          },
                        ),
                ),
              ),
              _buildPreviewSlot(context, colors),
              if (_error != null) ...[
                const SizedBox(height: AppSpacing.md),
                Container(
                  padding: const EdgeInsets.all(AppSpacing.sm + 2),
                  decoration: BoxDecoration(
                    color: colors.errorSoftBg,
                    borderRadius: AppRadius.roundedSm,
                    border: Border.all(color: colors.errorBorder),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.error_outline_rounded,
                        size: 18,
                        color: colors.errorFg,
                      ),
                      const SizedBox(width: AppSpacing.xs + 2),
                      Expanded(
                        child: Text(
                          _error!,
                          style: TextStyle(
                            color: colors.errorFg,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.lg),
              ElevatedButton(
                onPressed: _isJoining ? null : () => unawaited(_join()),
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
                child: _isJoining
                    ? const SpliqoProgressIndicator.compact(
                        size: 20,
                        color: AppColors.white,
                      )
                    : Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.login_rounded, size: 20),
                          const SizedBox(width: AppSpacing.sm),
                          Text(
                            _preview?.alreadyMember == true
                                ? 'Open Subscription'
                                : 'Join Subscription',
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
