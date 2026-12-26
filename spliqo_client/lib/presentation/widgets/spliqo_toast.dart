import 'dart:async';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_gradients.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';

/// Semantic severity variants for [SpliqoToast].
enum SpliqoToastType { success, error, warning, info }

/// Centralized, top-aligned floating toast notification rendered on the root
/// overlay so it always appears crisply above bottom sheets, sticky footers,
/// and the floating navigation dock.
///
/// Only one toast is shown at a time; calling [show] replaces any active toast.
/// All timers and animation controllers live inside the mounted card state so
/// widget teardown never leaks resources or pending timers.
abstract final class SpliqoToast {
  static OverlayEntry? _activeEntry;
  static _SpliqoToastCardState? _activeState;
  static int _activeToken = 0;

  static void show(
    BuildContext context, {
    required String message,
    SpliqoToastType type = SpliqoToastType.info,
    String? actionLabel,
    VoidCallback? onAction,
    Duration? duration,
    IconData? icon,
  }) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) {
      return;
    }

    _removeImmediately();
    final token = ++_activeToken;
    late final OverlayEntry entry;

    entry = OverlayEntry(
      builder: (_) => Positioned(
        top: 0,
        left: 0,
        right: 0,
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.sm + 2,
              AppSpacing.md,
              0,
            ),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Material(
                  color: Colors.transparent,
                  child: _SpliqoToastCard(
                    token: token,
                    message: message,
                    type: type,
                    duration: duration ?? const Duration(seconds: 3),
                    actionLabel: actionLabel,
                    onAction: onAction,
                    iconOverride: icon,
                    onStateAttached: (state) {
                      if (_activeToken == token) {
                        _activeState = state;
                      }
                    },
                    onStateDisposed: () {
                      if (_activeToken == token) {
                        _activeState = null;
                        _activeEntry = null;
                      }
                    },
                    onRemoveRequested: () {
                      if (_activeToken == token) {
                        _removeImmediately();
                      }
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    _activeEntry = entry;
    overlay.insert(entry);
  }

  static void success(
    BuildContext context,
    String message, {
    String? actionLabel,
    VoidCallback? onAction,
    Duration? duration,
    IconData? icon,
  }) {
    show(
      context,
      message: message,
      type: SpliqoToastType.success,
      actionLabel: actionLabel,
      onAction: onAction,
      duration: duration,
      icon: icon,
    );
  }

  static void error(
    BuildContext context,
    String message, {
    String? actionLabel,
    VoidCallback? onAction,
    Duration? duration,
    IconData? icon,
  }) {
    show(
      context,
      message: message,
      type: SpliqoToastType.error,
      actionLabel: actionLabel,
      onAction: onAction,
      duration: duration,
      icon: icon,
    );
  }

  static void warning(
    BuildContext context,
    String message, {
    String? actionLabel,
    VoidCallback? onAction,
    Duration? duration,
    IconData? icon,
  }) {
    show(
      context,
      message: message,
      type: SpliqoToastType.warning,
      actionLabel: actionLabel,
      onAction: onAction,
      duration: duration,
      icon: icon,
    );
  }

  static void info(
    BuildContext context,
    String message, {
    String? actionLabel,
    VoidCallback? onAction,
    Duration? duration,
    IconData? icon,
  }) {
    show(
      context,
      message: message,
      actionLabel: actionLabel,
      onAction: onAction,
      duration: duration,
      icon: icon,
    );
  }

  /// Dismisses the currently visible toast smoothly if mounted.
  static void dismiss() {
    final state = _activeState;
    if (state != null && state.mounted) {
      unawaited(state._dismiss());
      return;
    }
    _removeImmediately();
  }

  static void _removeImmediately() {
    final entry = _activeEntry;
    _activeEntry = null;
    _activeState = null;
    if (entry != null && entry.mounted) {
      entry.remove();
    }
  }
}

class _SpliqoToastCard extends StatefulWidget {
  const new({
    required this.token,
    required this.message,
    required this.type,
    required this.duration,
    required this.onStateAttached,
    required this.onStateDisposed,
    required this.onRemoveRequested,
    this.actionLabel,
    this.onAction,
    this.iconOverride,
  });

  final int token;
  final String message;
  final SpliqoToastType type;
  final Duration duration;
  final String? actionLabel;
  final VoidCallback? onAction;
  final IconData? iconOverride;
  final ValueChanged<_SpliqoToastCardState> onStateAttached;
  final VoidCallback onStateDisposed;
  final VoidCallback onRemoveRequested;

  @override
  State<_SpliqoToastCard> createState() => _SpliqoToastCardState();
}

class _SpliqoToastCardState extends State<_SpliqoToastCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animController;
  late final Animation<double> _fadeAnimation;
  late final Animation<double> _scaleAnimation;
  late final Animation<Offset> _slideAnimation;

  Timer? _autoDismissTimer;
  bool _isDismissing = false;
  bool _initialized = false;
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
      reverseDuration: const Duration(milliseconds: 160),
    );

    final curved = CurvedAnimation(
      parent: _animController,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _fadeAnimation = curved;
    _scaleAnimation = Tween<double>(begin: 0.95, end: 1).animate(curved);
    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, -0.35),
      end: Offset.zero,
    ).animate(curved);

    widget.onStateAttached(this);
    _autoDismissTimer = Timer(widget.duration, () {
      unawaited(_dismiss());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_initialized) {
      return;
    }
    _initialized = true;
    if (_reduceMotion) {
      _animController.value = 1;
    } else {
      _animController.forward();
    }
  }

  Future<void> _dismiss() async {
    if (_isDismissing || !mounted) {
      return;
    }
    _isDismissing = true;
    _autoDismissTimer?.cancel();
    _autoDismissTimer = null;
    if (!_reduceMotion) {
      await _animController.reverse();
    }
    if (mounted) {
      widget.onRemoveRequested();
    }
  }

  @override
  void dispose() {
    _autoDismissTimer?.cancel();
    _autoDismissTimer = null;
    _animController.dispose();
    widget.onStateDisposed();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final (
      Gradient iconGradient,
      IconData defaultIcon,
      Color accentBorder,
      Color accentColor,
      Color accentSoftBg,
    ) = switch (widget.type) {
      SpliqoToastType.success => (
        AppGradients.successConfirm,
        Icons.check_circle_rounded,
        colors.successBorder,
        colors.successFg,
        colors.successSoftBg,
      ),
      SpliqoToastType.error => (
        AppGradients.errorBanner,
        Icons.error_rounded,
        colors.errorBorder,
        colors.errorFg,
        colors.errorSoftBg,
      ),
      SpliqoToastType.warning => (
        const LinearGradient(
          colors: [AppColors.amberDeep, AppColors.amberBright],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        Icons.warning_amber_rounded,
        colors.warningBorder,
        colors.warningFg,
        colors.warningSoftBg,
      ),
      SpliqoToastType.info => (
        AppGradients.secondaryOcean,
        Icons.info_rounded,
        colors.infoBorder,
        colors.infoFg,
        colors.infoSoftBg,
      ),
    };

    final hasAction = widget.actionLabel != null && widget.onAction != null;

    final card = ClipRRect(
      borderRadius: AppRadius.roundedLg,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surface.withValues(alpha: isDark ? 0.94 : 0.96),
            borderRadius: AppRadius.roundedLg,
            border: Border.all(color: accentBorder, width: 1.2),
            boxShadow: isDark ? null : AppShadows.floatingSurface,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.sm + 4,
                  AppSpacing.sm + 2,
                  AppSpacing.xs,
                  AppSpacing.sm + 2,
                ),
                child: Row(
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: iconGradient,
                        borderRadius: AppRadius.roundedSm,
                      ),
                      child: SizedBox(
                        width: 34,
                        height: 34,
                        child: Icon(
                          widget.iconOverride ?? defaultIcon,
                          color: AppColors.white,
                          size: 19,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm + 4),
                    Expanded(
                      child: Text(
                        widget.message,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.textPrimary,
                          fontWeight: FontWeight.w700,
                          height: 1.3,
                        ),
                      ),
                    ),
                    if (hasAction) ...[
                      const SizedBox(width: AppSpacing.xs),
                      TextButton(
                        onPressed: () {
                          final action = widget.onAction;
                          widget.onRemoveRequested();
                          action?.call();
                        },
                        style: TextButton.styleFrom(
                          backgroundColor: accentSoftBg,
                          foregroundColor: accentColor,
                          minimumSize: const Size(48, 36),
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm + 4,
                            vertical: AppSpacing.xs,
                          ),
                          shape: const RoundedRectangleBorder(
                            borderRadius: AppRadius.roundedFull,
                          ),
                          textStyle: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        child: Text(widget.actionLabel!),
                      ),
                    ],
                    IconButton(
                      onPressed: () => unawaited(_dismiss()),
                      tooltip: 'Dismiss',
                      icon: Icon(
                        Icons.close_rounded,
                        color: colors.textMuted,
                        size: 18,
                      ),
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      padding: EdgeInsets.zero,
                    ),
                  ],
                ),
              ),
              SizedBox(
                height: 2.5,
                child: DecoratedBox(
                  decoration: BoxDecoration(gradient: iconGradient),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final dismissible = Semantics(
      liveRegion: true,
      label: widget.message,
      child: Dismissible(
        key: ValueKey('spliqo_toast_${widget.token}'),
        direction: DismissDirection.up,
        onDismissed: (_) => widget.onRemoveRequested(),
        child: card,
      ),
    );

    if (_reduceMotion) {
      return dismissible;
    }

    return FadeTransition(
      opacity: _fadeAnimation,
      child: SlideTransition(
        position: _slideAnimation,
        child: ScaleTransition(scale: _scaleAnimation, child: dismissible),
      ),
    );
  }
}
