import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/constants/feature_flags.dart';
import 'package:spliqo/core/errors/failures.dart';
import 'package:spliqo/core/router/session_destination.dart';
import 'package:spliqo/core/storage/secure_storage_service.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_gradients.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/session_terminology.dart';
import 'package:spliqo/core/utils/spliqo_invite_link.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/subscription_models.dart';
import 'package:spliqo/presentation/screens/event_detail_screen.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/presentation/widgets/subscription_ui_kit.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/event_providers.dart';
import 'package:spliqo/state/session_providers.dart';
import 'package:spliqo/state/subscription_providers.dart';

/// Builder override used in tests to simulate QR scans without a camera plugin.
typedef JoinQrScannerBuilder = Widget Function(
  BuildContext context,
  void Function(String rawValue) onRawValue,
);

/// Result returned when a user joins a split via [JoinRoomSheet].
typedef JoinRoomResult = ({String sessionId, SessionCategory category});

/// Modal bottom sheet for joining an active split session via live Spliqo QR scan
/// or invite code entry.
class JoinRoomSheet extends ConsumerStatefulWidget {
  const new({
    this.initialToken,
    @visibleForTesting this.scannerBuilder,
    @visibleForTesting
    this.previewDebounceDuration = const Duration(milliseconds: 550),
    super.key,
  });

  final String? initialToken;
  final JoinQrScannerBuilder? scannerBuilder;
  final Duration previewDebounceDuration;

  /// Presents the sheet above the shell bottom navigation bar using the root navigator.
  /// Returns the joined `sessionId` and `category` when the user joins successfully.
  static Future<JoinRoomResult?> show(
    BuildContext context, {
    String? initialToken,
  }) {
    return showModalBottomSheet<JoinRoomResult>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => JoinRoomSheet(initialToken: initialToken),
    );
  }

  @override
  ConsumerState<JoinRoomSheet> createState() => _JoinRoomSheetState();
}

class _JoinRoomSheetState extends ConsumerState<JoinRoomSheet>
    with WidgetsBindingObserver {
  final TextEditingController _codeController = TextEditingController();
  final FocusNode _codeFocusNode = FocusNode();

  MobileScannerController? _scannerController;
  Timer? _invalidHintTimer;
  Timer? _previewDebounceTimer;

  bool _isLoading = false;
  bool _hasScannedCode = false;
  bool _showInvalidQrHint = false;
  bool _isValidatingPreview = false;
  int _previewRequestSeq = 0;
  String _lastInputText = '';
  String? _lastValidatedToken;
  InvitePreviewModel? _preview;
  SubscriptionInvitePreviewModel? _subPreview;
  String? _subToken;
  String? _errorMessage;
  String? _storedDisplayName;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    final initial = widget.initialToken;
    if (initial != null && initial.trim().isNotEmpty) {
      final subToken = SpliqoInviteLink.extractSubscriptionTokenFromText(
        initial,
      );
      final parsed = subToken != null
          ? SpliqoInviteLink.buildSubscriptionDeepLink(subToken)
          : (SpliqoInviteLink.extractCode(initial) ?? initial.trim());
      _codeController.text = parsed;
      _lastInputText = parsed;
      _hasScannedCode = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(_validateInviteCode(parsed));
        }
      });
    }

    if (widget.scannerBuilder == null) {
      _scannerController = MobileScannerController(
        autoStart: !_hasScannedCode,
        formats: const [BarcodeFormat.qrCode],
        detectionTimeoutMs: 400,
      );
    }

    _codeController.addListener(_onCodeChanged);
    _codeFocusNode.addListener(_onFocusChanged);
    unawaited(_loadStoredDisplayName());
  }

  Future<void> _safeStartScanner() async {
    final controller = _scannerController;
    if (controller == null ||
        !mounted ||
        _hasScannedCode ||
        _codeFocusNode.hasFocus) {
      return;
    }
    final value = controller.value;
    if (value.isStarting || value.isRunning) {
      return;
    }
    try {
      await controller.start();
    } on MobileScannerException {
      // Transient races during permission prompts, focus transitions, or dispose
      // should not escape as unhandled async exceptions; persistent errors are
      // reflected via MobileScanner.errorBuilder.
    }
  }

  Future<void> _safeStopScanner() async {
    final controller = _scannerController;
    if (controller == null) {
      return;
    }
    final value = controller.value;
    if (!value.isRunning && !value.isStarting) {
      return;
    }
    try {
      await controller.stop();
    } on MobileScannerException {
      // Ignore stop failures during teardown or cancelled starts.
    }
  }

  void _onFocusChanged() {
    if (_codeFocusNode.hasFocus) {
      unawaited(_safeStopScanner());
    } else if (!_hasScannedCode) {
      unawaited(_safeStartScanner());
    }
  }

  Future<void> _loadStoredDisplayName() async {
    final name = await ref
        .read(secureStorageServiceProvider)
        .getUserDisplayName();
    if (!mounted) {
      return;
    }
    if (name != null && name.trim().isNotEmpty) {
      setState(() => _storedDisplayName = name.trim());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _scannerController;
    if (controller == null) {
      return;
    }
    // Permission dialogs trigger lifecycle transitions before initialization finishes.
    if (!controller.value.hasCameraPermission) {
      return;
    }

    switch (state) {
      case AppLifecycleState.detached:
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        return;
      case AppLifecycleState.resumed:
        if (!_hasScannedCode && !_codeFocusNode.hasFocus) {
          unawaited(_safeStartScanner());
        }
      case AppLifecycleState.inactive:
        unawaited(_safeStopScanner());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _invalidHintTimer?.cancel();
    _previewDebounceTimer?.cancel();
    _codeController
      ..removeListener(_onCodeChanged)
      ..dispose();
    _codeFocusNode
      ..removeListener(_onFocusChanged)
      ..dispose();
    final controller = _scannerController;
    if (controller != null) {
      unawaited(controller.dispose());
    }
    super.dispose();
  }

  String? _normalizeCandidateToken(String rawInput) {
    final extracted = rawInput.contains('://')
        ? SpliqoInviteLink.extractCodeFromText(rawInput)
        : rawInput;
    if (extracted == null) {
      return null;
    }
    final normalized = SpliqoInviteLink.normalizeForSubmit(extracted);
    if (normalized == null ||
        normalized.length < SpliqoInviteLink.minTokenLength) {
      return null;
    }
    return normalized;
  }

  void _resetPreviewState() {
    _previewDebounceTimer?.cancel();
    _previewRequestSeq++;
    _isValidatingPreview = false;
    _lastValidatedToken = null;
    _preview = null;
    _subPreview = null;
    _subToken = null;
  }

  void _schedulePreviewValidation(String rawInput) {
    _previewDebounceTimer?.cancel();
    final subToken = SpliqoInviteLink.extractSubscriptionTokenFromText(
      rawInput,
    );
    final candidate = subToken ?? _normalizeCandidateToken(rawInput);
    if (candidate == null) {
      _previewRequestSeq++;
      _isValidatingPreview = false;
      _lastValidatedToken = null;
      _preview = null;
      _subPreview = null;
      _subToken = null;
      return;
    }
    if (candidate == _lastValidatedToken &&
        (_preview != null || _subPreview != null)) {
      return;
    }

    _previewRequestSeq++;
    _isValidatingPreview = false;
    _lastValidatedToken = null;
    _preview = null;
    _subPreview = null;
    _subToken = null;
    _previewDebounceTimer = Timer(widget.previewDebounceDuration, () {
      if (mounted) {
        unawaited(_validateInviteCode(rawInput));
      }
    });
  }

  Future<void> _validateInviteCode(String rawInput) async {
    _previewDebounceTimer?.cancel();
    final explicitSubToken = SpliqoInviteLink.extractSubscriptionTokenFromText(
      rawInput,
    );
    final normalized = explicitSubToken ?? _normalizeCandidateToken(rawInput);
    if (normalized == null) {
      if (mounted) {
        setState(_resetPreviewState);
      }
      return;
    }
    if (normalized == _lastValidatedToken &&
        (_preview != null || _subPreview != null)) {
      return;
    }

    final seq = ++_previewRequestSeq;
    setState(() {
      _isValidatingPreview = true;
      _preview = null;
      _subPreview = null;
      _subToken = null;
    });

    if (explicitSubToken != null) {
      await _tryPreviewSubscription(explicitSubToken, seq);
      return;
    }

    try {
      final preview = await ref
          .read(sessionRepositoryProvider)
          .previewInvite(inviteToken: normalized);
      if (!mounted || seq != _previewRequestSeq) {
        return;
      }
      setState(() {
        _isValidatingPreview = false;
        _lastValidatedToken = normalized;
        _preview = preview;
      });
    } on Object {
      // Fallback: a bare pasted token (no URL scheme) may belong to a
      // recurring subscription template rather than a Food/Travel room.
      if (!mounted || seq != _previewRequestSeq) {
        return;
      }
      if (!rawInput.contains('://') && normalized.length >= 24) {
        await _tryPreviewSubscription(normalized, seq);
        return;
      }
      setState(() {
        _isValidatingPreview = false;
        _lastValidatedToken = null;
        _preview = null;
        _subPreview = null;
        _subToken = null;
      });
    }
  }

  Future<void> _tryPreviewSubscription(String token, int seq) async {
    try {
      final subPreview = await ref
          .read(subscriptionRepositoryProvider)
          .previewTemplateInvite(inviteToken: token);
      if (!mounted || seq != _previewRequestSeq) {
        return;
      }
      setState(() {
        _isValidatingPreview = false;
        _lastValidatedToken = token;
        _subPreview = subPreview;
        _subToken = token;
      });
    } on Object {
      if (!mounted || seq != _previewRequestSeq) {
        return;
      }
      setState(() {
        _isValidatingPreview = false;
        _lastValidatedToken = null;
        _preview = null;
        _subPreview = null;
        _subToken = null;
      });
    }
  }

  void _onCodeChanged() {
    final text = _codeController.text;
    // Allow pasting a full share message or devakesu-spliqo://sub-join/<token>
    // or devakesu-spliqo://join/<token> link.
    if (text.contains('://')) {
      final eventToken = SpliqoInviteLink.extractEventTokenFromText(text);
      if (eventToken != null && !ref.read(eventsFeatureEnabledProvider)) {
        // DEFERRED: Events & Group Trips is marked Coming Soon.
        if (mounted) {
          setState(() => _errorMessage = AppStrings.eventsComingSoonMessage);
        }
        return;
      }
      if (eventToken != null) {
        final canonical = SpliqoInviteLink.buildEventDeepLink(eventToken);
        if (canonical != text) {
          _codeController.value = TextEditingValue(
            text: canonical,
            selection: TextSelection.collapsed(offset: canonical.length),
          );
          return;
        }
      }
      final subToken = SpliqoInviteLink.extractSubscriptionTokenFromText(text);
      if (subToken != null) {
        final canonical = SpliqoInviteLink.buildSubscriptionDeepLink(subToken);
        if (canonical != text) {
          _codeController.value = TextEditingValue(
            text: canonical,
            selection: TextSelection.collapsed(offset: canonical.length),
          );
          return;
        }
      } else {
        final extracted = SpliqoInviteLink.extractCodeFromText(text);
        if (extracted != null && extracted != text) {
          _codeController.value = TextEditingValue(
            text: extracted,
            selection: TextSelection.collapsed(offset: extracted.length),
          );
          return;
        }
      }
    }
    if (text == _lastInputText) {
      return;
    }
    _lastInputText = text;
    if (mounted) {
      setState(() {
        _errorMessage = null;
        _schedulePreviewValidation(text);
      });
    }
  }

  void _handleRawQrValue(String rawValue) {
    if (_hasScannedCode) {
      return;
    }

    final eventTokenQr = SpliqoInviteLink.extractEventTokenFromText(rawValue);
    if (eventTokenQr != null && !ref.read(eventsFeatureEnabledProvider)) {
      // DEFERRED: Events & Group Trips is marked Coming Soon.
      if (mounted) {
        setState(() {
          _hasScannedCode = true;
          _errorMessage = AppStrings.eventsComingSoonMessage;
        });
      }
      return;
    }
    final subToken = eventTokenQr == null
        ? SpliqoInviteLink.extractSubscriptionTokenFromText(rawValue)
        : null;
    final code = eventTokenQr != null
        ? SpliqoInviteLink.buildEventDeepLink(eventTokenQr)
        : (subToken != null
              ? SpliqoInviteLink.buildSubscriptionDeepLink(subToken)
              : SpliqoInviteLink.extractCodeFromQr(rawValue));
    if (code == null) {
      _triggerInvalidQrHint();
      return;
    }

    _invalidHintTimer?.cancel();
    _lastInputText = code;
    unawaited(HapticFeedback.mediumImpact());
    setState(() {
      _hasScannedCode = true;
      _showInvalidQrHint = false;
      _errorMessage = null;
      _resetPreviewState();
      _codeController.value = TextEditingValue(
        text: code,
        selection: TextSelection.collapsed(offset: code.length),
      );
    });

    unawaited(_safeStopScanner());
    unawaited(_validateInviteCode(code));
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

  Future<void> _resumeScanning() async {
    _codeFocusNode.unfocus();
    setState(() {
      _hasScannedCode = false;
      _showInvalidQrHint = false;
      _errorMessage = null;
      _resetPreviewState();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_safeStartScanner());
      }
    });
  }

  String _resolveDisplayName() {
    final authName = ref.read(authNotifierProvider).user?.displayName.trim();
    if (authName != null && authName.isNotEmpty) {
      return authName;
    }
    return _storedDisplayName?.trim() ?? '';
  }

  Future<void> _join() async {
    if (_isLoading) {
      return;
    }
    _previewDebounceTimer?.cancel();
    _previewRequestSeq++;
    if (_isValidatingPreview) {
      setState(() => _isValidatingPreview = false);
    }

    final rawInput = _codeController.text;
    final eventToken = SpliqoInviteLink.extractEventTokenFromText(rawInput);
    final subToken = eventToken == null
        ? (_subToken ??
              SpliqoInviteLink.extractSubscriptionTokenFromText(rawInput))
        : null;
    final extracted = (subToken == null && eventToken == null)
        ? (rawInput.contains('://')
              ? SpliqoInviteLink.extractCodeFromText(rawInput)
              : rawInput)
        : null;
    final normalizedCode = extracted != null
        ? SpliqoInviteLink.normalizeForSubmit(extracted)
        : null;
    if (eventToken == null && subToken == null && normalizedCode == null) {
      setState(
        () => _errorMessage =
            'Scan a Spliqo QR code or paste a valid invite link.',
      );
      return;
    }

    final displayName = _resolveDisplayName();
    if (displayName.isEmpty) {
      setState(
        () => _errorMessage =
            'Set your username in Profile before joining a split.',
      );
      return;
    }

    if (eventToken == null &&
        subToken == null &&
        normalizedCode!.length < SpliqoInviteLink.minTokenLength) {
      setState(
        () => _errorMessage = 'Invalid invite link. Scan the Spliqo QR code or paste the full invite link.',
      );
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      if (eventToken != null) {
        // DEFERRED: Events & Group Trips is marked Coming Soon.
        if (!ref.read(eventsFeatureEnabledProvider)) {
          setState(() {
            _isLoading = false;
            _errorMessage = AppStrings.eventsComingSoonMessage;
          });
          return;
        }
        final joined = await ref
            .read(eventRepositoryProvider)
            .joinEvent(token: eventToken, displayName: displayName);
        ref.invalidate(eventsHubProvider);
        if (!mounted) {
          return;
        }
        final nav = Navigator.of(context);
        if (nav.canPop()) {
          nav.pop<JoinRoomResult>();
        }
        await nav.push(
          MaterialPageRoute<void>(
            builder: (_) => EventDetailScreen(eventId: joined.eventId),
          ),
        );
        return;
      }
      if (subToken != null) {
        final joined = await ref
            .read(subscriptionRepositoryProvider)
            .joinTemplate(inviteToken: subToken, displayName: displayName);
        ref.invalidate(subscriptionsHubProvider);
        if (!mounted) {
          return;
        }
        final nav = Navigator.of(context);
        if (nav.canPop()) {
          nav.pop<JoinRoomResult>((
            sessionId: joined.templateId,
            category: SessionCategory.subscription,
          ));
        }
        return;
      }

      final participant = await ref
          .read(sessionRepositoryProvider)
          .joinSession(inviteToken: normalizedCode!, displayName: displayName);

      final sessionId = participant.sessionId;
      final category = participant.sessionCategory;
      ref.invalidate(activeSessionsProvider);
      if (!mounted) {
        return;
      }

      // Return the joined sessionId + category to modal callers (e.g. HomeScreen)
      // so navigation runs on the caller's live BuildContext after closing.
      final nav = Navigator.of(context);
      if (nav.canPop()) {
        nav.pop<JoinRoomResult>((sessionId: sessionId, category: category));
        return;
      }
      final target = sessionDestinationRoute(
        sessionId: sessionId,
        category: category,
        status: SessionStatus.active,
        isHost: false,
      );
      unawaited(pushSessionDestination(context, target));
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
      width: double.infinity,
      child: targetHeight == 0
          ? const SizedBox.shrink()
          : ClipRRect(
              borderRadius: AppRadius.roundedLg,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: AppColors.previewBackdropDark,
                  borderRadius: AppRadius.roundedLg,
                  border: Border.all(
                    color: _hasScannedCode
                        ? AppColors.brandPrimaryLight
                        : colors.borderStrong,
                    width: _hasScannedCode ? 2 : 1,
                  ),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (!_hasScannedCode)
                      _buildLiveCameraView(context)
                    else
                      _buildScannedSuccessPanel(),

                    if (!_hasScannedCode)
                      IgnorePointer(
                        child: CustomPaint(
                          painter: _ScannerReticlePainter(
                            color: _showInvalidQrHint
                                ? AppColors.amberLight
                                : AppColors.brandPrimaryLight,
                          ),
                        ),
                      ),

                    if (!_hasScannedCode && _scannerController != null)
                      Positioned(
                        top: AppSpacing.xs,
                        right: AppSpacing.xs,
                        child: _TorchToggleButton(
                          controller: _scannerController!,
                        ),
                      ),

                    if (!_hasScannedCode)
                      Positioned(
                        left: AppSpacing.sm,
                        right: AppSpacing.sm,
                        bottom: AppSpacing.sm,
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.sm + 4,
                              vertical: AppSpacing.xs + 2,
                            ),
                            decoration: BoxDecoration(
                              color: _showInvalidQrHint
                                  ? AppColors.amberDeep.withValues(alpha: 0.92)
                                  : AppColors.scrimDark,
                              borderRadius: AppRadius.roundedFull,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  _showInvalidQrHint
                                      ? Icons.info_outline_rounded
                                      : Icons.qr_code_scanner_rounded,
                                  size: 14,
                                  color: AppColors.white,
                                ),
                                const SizedBox(width: AppSpacing.xs + 2),
                                Flexible(
                                  child: Text(
                                    _showInvalidQrHint
                                        ? AppStrings.joinInvalidQrHint
                                        : AppStrings.joinScannerHint,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: AppColors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
    );

    // Avoid AnimatedSize(duration: Duration.zero) assertion when reduce-motion is on.
    if (disableAnimations) {
      return scannerBox;
    }

    return AnimatedSize(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      child: scannerBox,
    );
  }

  Widget _buildPreviewSlot(BuildContext context, AppSemanticColors colors) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final preview = _preview;
    final Widget content;

    if (_isValidatingPreview) {
      content = Padding(
        key: const ValueKey('join_preview_checking'),
        padding: const EdgeInsets.only(top: AppSpacing.md),
        child: _SessionPreviewCheckingCard(colors: colors),
      );
    } else if (preview != null) {
      content = Padding(
        key: ValueKey('join_preview_card_${preview.sessionTitle}'),
        padding: const EdgeInsets.only(top: AppSpacing.md),
        child: _SessionPreviewCard(preview: preview, colors: colors),
      );
    } else if (_subPreview != null) {
      final sub = _subPreview!;
      final pal = subscriptionPaletteForKey(colors, sub.iconKey);
      content = Padding(
        key: ValueKey('join_sub_preview_${sub.templateId}'),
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
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: pal.solidBg,
                  borderRadius: AppRadius.roundedMd,
                ),
                child: Icon(
                  subscriptionIconForKey(sub.iconKey),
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
                      sub.title,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: colors.textPrimary,
                      ),
                    ),
                    Text(
                      'Subscription · ${sub.hostDisplayName} · ${sub.cadence.label} · ${sub.memberCount} members',
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: colors.textSecondary),
                    ),
                  ],
                ),
              ),
              if (sub.defaultAmountPaise != null)
                Text(
                  CurrencyFormatter.formatPaise(sub.defaultAmountPaise!),
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w900,
                    color: colors.textPrimary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ),
        ),
      );
    } else {
      content = const SizedBox.shrink(key: ValueKey('join_preview_empty'));
    }

    if (disableAnimations) {
      return content;
    }

    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 200),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        child: content,
      ),
    );
  }

  Widget _buildLiveCameraView(BuildContext context) {
    final testBuilder = widget.scannerBuilder;
    if (testBuilder != null) {
      return testBuilder(context, _handleRawQrValue);
    }

    final controller = _scannerController!;
    return MobileScanner(
      controller: controller,
      onDetect: (capture) {
        for (final barcode in capture.barcodes) {
          final raw = barcode.rawValue;
          if (raw != null && raw.trim().isNotEmpty) {
            _handleRawQrValue(raw);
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final authName = ref.watch(authNotifierProvider).user?.displayName.trim();
    final displayName = (authName != null && authName.isNotEmpty)
        ? authName
        : (_storedDisplayName ?? '');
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
              // Drag handle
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

              // Header row: icon badge + title on the left, read-only username badge at top right.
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
                        Icons.group_add_rounded,
                        color: AppColors.white,
                        size: 22,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm + 4),
                  Expanded(
                    child: Text(
                      AppStrings.joinTitle,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                        color: colors.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  _UsernameBadge(displayName: displayName, colors: colors),
                ],
              ),
              const SizedBox(height: AppSpacing.sm + 4),
              Text(
                AppStrings.joinSheetSubtitle,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.textSecondary,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Divider(height: 1, color: colors.border),
              const SizedBox(height: AppSpacing.md),

              // Live QR scanner directly inside the sheet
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

              // Invite code field below scanner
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
                controller: _codeController,
                focusNode: _codeFocusNode,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.go,
                onSubmitted: (_) => unawaited(_join()),
                decoration: InputDecoration(
                  hintText: AppStrings.joinCodeHint,
                  prefixIcon: const Icon(Icons.tag_rounded),
                  suffixIcon: _codeController.text.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.close_rounded),
                          tooltip: 'Clear code',
                          onPressed: () {
                            _codeController.clear();
                            if (_hasScannedCode) {
                              unawaited(_resumeScanning());
                            }
                          },
                        ),
                ),
              ),

              _buildPreviewSlot(context, colors),

              if (_errorMessage != null) ...[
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
                          _errorMessage!,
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

              // Primary CTA button (always above navbar and safe-area inset)
              ElevatedButton(
                onPressed: _isLoading ? null : () => unawaited(_join()),
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
                child: _isLoading
                    ? const SpliqoProgressIndicator.compact(
                        size: 20,
                        color: AppColors.white,
                      )
                    : const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.login_rounded, size: 20),
                          SizedBox(width: AppSpacing.sm),
                          Text(AppStrings.joinRoomCTA),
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

class _SessionPreviewCheckingCard extends StatelessWidget {
  const new({required this.colors});

  final AppSemanticColors colors;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      label: AppStrings.joinPreviewCheckingLabel,
      liveRegion: true,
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
            SpliqoProgressIndicator.compact(size: 16, color: colors.primaryFg),
            const SizedBox(width: AppSpacing.sm + 2),
            Expanded(
              child: Text(
                AppStrings.joinPreviewCheckingLabel,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SessionPreviewCard extends StatelessWidget {
  const new({required this.preview, required this.colors});

  final InvitePreviewModel preview;
  final AppSemanticColors colors;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isJoined = preview.alreadyJoined;

    final cardBg = isJoined ? colors.infoSoftBg : colors.primarySoftBg;
    final cardBorder = isJoined ? colors.infoBorder : colors.primaryBorder;
    final accentFg = isJoined ? colors.infoFg : colors.primaryFg;
    final badgeBg = isJoined ? colors.surface : colors.successBadgeBg;
    final badgeFg = isJoined ? colors.infoFg : colors.successFg;
    final badgeIcon = isJoined
        ? Icons.history_rounded
        : Icons.check_circle_rounded;
    final badgeLabel = isJoined
        ? AppStrings.joinPreviewAlreadyJoinedBadge
        : AppStrings.joinPreviewReadyBadge;
    final iconGradient = isJoined
        ? AppGradients.secondaryOcean
        : AppGradients.primaryAction;
    final terms = SessionTerminology(preview.sessionCategory);
    final leadingIcon = isJoined ? Icons.group_rounded : terms.categoryIcon;

    return Semantics(
      label:
          '${AppStrings.joinPreviewSessionLabel}: ${preview.sessionTitle}. $badgeLabel.',
      liveRegion: true,
      child: Container(
        key: const ValueKey('join_session_preview_card'),
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: AppRadius.roundedLg,
          border: Border.all(color: cardBorder, width: 1.2),
          boxShadow: isDark ? null : AppShadows.softCard,
        ),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                gradient: iconGradient,
                borderRadius: AppRadius.roundedMd,
              ),
              child: Center(
                child: Icon(leadingIcon, color: AppColors.white, size: 22),
              ),
            ),
            const SizedBox(width: AppSpacing.sm + 4),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Wrap(
                    spacing: AppSpacing.xs + 2,
                    runSpacing: AppSpacing.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        AppStrings.joinPreviewSessionLabel,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: accentFg,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.9,
                          fontSize: 10,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.sm,
                          vertical: AppSpacing.xxs,
                        ),
                        decoration: BoxDecoration(
                          color: badgeBg,
                          borderRadius: AppRadius.roundedFull,
                          border: Border.all(color: cardBorder, width: 0.8),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(badgeIcon, size: 12, color: badgeFg),
                            const SizedBox(width: AppSpacing.xs),
                            Text(
                              badgeLabel,
                              style: TextStyle(
                                color: badgeFg,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    preview.sessionTitle,
                    softWrap: true,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.2,
                      height: 1.25,
                    ),
                  ),
                  if (preview.slotItemName != null &&
                      preview.slotItemName!.trim().isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.xs + 2),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm,
                        vertical: AppSpacing.xs,
                      ),
                      decoration: BoxDecoration(
                        color: colors.infoSoftBg,
                        borderRadius: AppRadius.roundedFull,
                        border: Border.all(color: colors.infoBorder),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(terms.itemIcon, size: 13, color: colors.infoFg),
                          const SizedBox(width: AppSpacing.xs),
                          Flexible(
                            child: Text(
                              terms.isRide
                                  ? (preview.slotItemPricePaise != null
                                        ? 'Route: ${preview.slotItemName!} · ${CurrencyFormatter.formatPaise(preview.slotItemPricePaise!)}'
                                        : 'Route: ${preview.slotItemName!}')
                                  : (preview.slotItemPricePaise != null
                                        ? 'Ticket slot: ${preview.slotItemName!} · ${CurrencyFormatter.formatPaise(preview.slotItemPricePaise!)}'
                                        : 'Ticket slot: ${preview.slotItemName!}'),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.infoFg,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _UsernameBadge extends StatelessWidget {
  const new({required this.displayName, required this.colors});

  final String displayName;
  final AppSemanticColors colors;

  @override
  Widget build(BuildContext context) {
    final hasName = displayName.isNotEmpty;
    final label = hasName ? displayName : 'No username';

    return Semantics(
      label: hasName ? 'Joining as $displayName' : 'No username set',
      readOnly: true,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.44,
        ),
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm + 2,
            vertical: AppSpacing.xs + 2,
          ),
          decoration: BoxDecoration(
            color: hasName ? colors.primarySoftBg : colors.surfaceVariant,
            borderRadius: AppRadius.roundedFull,
            border: Border.all(
              color: hasName ? colors.primaryBorder : colors.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.person_rounded,
                size: 14,
                color: hasName ? colors.primaryFg : colors.textMuted,
              ),
              const SizedBox(width: AppSpacing.xs),
              Flexible(
                child: Text(
                  label,
                  softWrap: true,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: hasName ? colors.textPrimary : colors.textMuted,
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

class _TorchToggleButton extends StatelessWidget {
  const new({required this.controller});

  final MobileScannerController controller;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<MobileScannerState>(
      valueListenable: controller,
      builder: (context, state, _) {
        if (state.torchState == TorchState.unavailable) {
          return const SizedBox.shrink();
        }
        final isOn = state.torchState == TorchState.on;
        return IconButton(
          onPressed: () => unawaited(controller.toggleTorch()),
          tooltip: isOn ? 'Turn off flash' : 'Turn on flash',
          style: IconButton.styleFrom(
            backgroundColor: AppColors.scrimDark,
            foregroundColor: isOn ? AppColors.amberLight : AppColors.white,
            minimumSize: const Size(48, 48),
          ),
          icon: Icon(
            isOn ? Icons.flash_on_rounded : Icons.flash_off_rounded,
            size: 20,
          ),
        );
      },
    );
  }
}

class _ScannerReticlePainter extends CustomPainter {
  const new({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const cornerLength = 22.0;
    const strokeWidth = 3.5;
    // Shift upward so bottom corners clear the floating scanner hint pill.
    const bottomReserved = 36.0;
    final usableHeight = (size.height - bottomReserved).clamp(
      80.0,
      size.height,
    );
    final boxSide = (usableHeight * 0.68).clamp(96.0, 144.0);
    final rect = Rect.fromCenter(
      center: Offset(size.width / 2, usableHeight / 2),
      width: boxSide,
      height: boxSide,
    );

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    final paths = [
      // Top-left
      Path()
        ..moveTo(rect.left, rect.top + cornerLength)
        ..lineTo(rect.left, rect.top)
        ..lineTo(rect.left + cornerLength, rect.top),
      // Top-right
      Path()
        ..moveTo(rect.right - cornerLength, rect.top)
        ..lineTo(rect.right, rect.top)
        ..lineTo(rect.right, rect.top + cornerLength),
      // Bottom-left
      Path()
        ..moveTo(rect.left, rect.bottom - cornerLength)
        ..lineTo(rect.left, rect.bottom)
        ..lineTo(rect.left + cornerLength, rect.bottom),
      // Bottom-right
      Path()
        ..moveTo(rect.right - cornerLength, rect.bottom)
        ..lineTo(rect.right, rect.bottom)
        ..lineTo(rect.right, rect.bottom - cornerLength),
    ];

    for (final path in paths) {
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _ScannerReticlePainter oldDelegate) =>
      oldDelegate.color != color;
}
