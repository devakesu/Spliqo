import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_gradients.dart';
import 'package:spliqo/core/utils/payment_assist_service.dart';
import 'package:spliqo/presentation/widgets/crystal_navbar.dart';
import 'package:spliqo/state/activity_providers.dart';
import 'package:spliqo/state/payout_profile_provider.dart';
import 'package:spliqo/state/session_providers.dart';

/// Enterprise shell layout holding the persistent floating chromatic-glass navbar across root tabs.
class MainShellScaffold extends ConsumerStatefulWidget {
  const new({required this.navigationShell, super.key});

  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<MainShellScaffold> createState() => _MainShellScaffoldState();
}

class _MainShellScaffoldState extends ConsumerState<MainShellScaffold>
    with WidgetsBindingObserver {
  static const int _activityTabIndex = 1;
  static const int _profileTabIndex = 2;
  bool _handlingGuard = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _reconcilePaymentNotifications();
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _reconcilePaymentNotifications();
    }
  }

  void _reconcilePaymentNotifications() {
    unawaited(
      ref
          .read(paymentAssistServiceProvider)
          .reconcileActiveNotifications(ref.read(sessionRepositoryProvider)),
    );
  }

  Future<void> _handleTabTap(int index) async {
    final currentIndex = widget.navigationShell.currentIndex;
    if (index == currentIndex) {
      widget.navigationShell.goBranch(index, initialLocation: true);
      return;
    }

    final guard = ref.read(profileUnsavedGuardProvider);
    if (currentIndex == _profileTabIndex && guard.hasUnsavedChanges) {
      if (_handlingGuard) {
        return;
      }
      _handlingGuard = true;
      try {
        final canLeave = await guard.confirmLeave();
        if (!mounted || !canLeave) {
          return;
        }
      } finally {
        _handlingGuard = false;
      }
    }

    widget.navigationShell.goBranch(index);
    if (index == _activityTabIndex) {
      ref.invalidate(activityOverviewProvider);
      if (ref.read(activityHistoryProvider).hasLoaded) {
        unawaited(ref.read(activityHistoryProvider.notifier).refresh());
      }
    }
  }

  Future<void> _handleBackNavigation() async {
    if (_handlingGuard) {
      return;
    }
    _handlingGuard = true;
    try {
      final guard = ref.read(profileUnsavedGuardProvider);
      final canLeave = await guard.confirmLeave();
      if (!mounted || !canLeave) {
        return;
      }
      final nav = Navigator.of(context);
      if (nav.canPop()) {
        nav.pop();
      } else {
        await SystemNavigator.pop();
      }
    } finally {
      _handlingGuard = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final guard = ref.watch(profileUnsavedGuardProvider);

    return ListenableBuilder(
      listenable: guard,
      builder: (context, _) {
        final shouldBlockBack =
            widget.navigationShell.currentIndex == _profileTabIndex &&
            guard.hasUnsavedChanges;

        return PopScope(
          canPop: !shouldBlockBack,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && shouldBlockBack) {
              unawaited(_handleBackNavigation());
            }
          },
          child: Scaffold(
            extendBody: true,
            body: widget.navigationShell,
            bottomNavigationBar: CrystalNavBar(
              currentIndex: widget.navigationShell.currentIndex,
              onTap: (index) {
                unawaited(_handleTabTap(index));
              },
              items: const [
                CrystalNavItem(
                  icon: Icons.home_outlined,
                  activeIcon: Icons.home_rounded,
                  label: AppStrings.navHome,
                  activeColor: AppColors.brandPrimary,
                  activeGradient: AppGradients.navHomeActive,
                  inactiveIconColorLight: AppColors.navHomeDeep,
                  inactiveIconColorDark: AppColors.navHomeInkDark,
                ),
                CrystalNavItem(
                  icon: Icons.bolt_outlined,
                  activeIcon: Icons.bolt_rounded,
                  label: AppStrings.navActivity,
                  activeColor: AppColors.oceanBlue,
                  activeGradient: AppGradients.navActivityActive,
                  inactiveIconColorLight: AppColors.navActivityDeep,
                  inactiveIconColorDark: AppColors.navActivityInkDark,
                ),
                CrystalNavItem(
                  icon: Icons.person_outline_rounded,
                  activeIcon: Icons.person_rounded,
                  label: AppStrings.navProfile,
                  activeColor: AppColors.terracotta,
                  activeGradient: AppGradients.navProfileActive,
                  inactiveIconColorLight: AppColors.navProfileDeep,
                  inactiveIconColorDark: AppColors.navProfileInkDark,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
