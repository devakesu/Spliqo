import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:spliqo/core/constants/feature_flags.dart';
import 'package:spliqo/core/router/route_paths.dart';
import 'package:spliqo/core/router/session_navigation.dart';
import 'package:spliqo/core/utils/spliqo_invite_link.dart';
import 'package:spliqo/domain/models/event_ticket_models.dart';
import 'package:spliqo/domain/models/parse_receipt_result.dart';
import 'package:spliqo/domain/models/subscription_models.dart';
import 'package:spliqo/domain/models/travel_ride_models.dart';
import 'package:spliqo/domain/models/travel_ticket_models.dart';
import 'package:spliqo/presentation/screens/active_room_screen.dart';
import 'package:spliqo/presentation/screens/activity_screen.dart';
import 'package:spliqo/presentation/screens/casual_purchase_screen.dart';
import 'package:spliqo/presentation/screens/event_detail_screen.dart';
import 'package:spliqo/presentation/screens/event_ticket_participant_screen.dart';
import 'package:spliqo/presentation/screens/event_ticket_screen.dart';
import 'package:spliqo/presentation/screens/events_hub_screen.dart';
import 'package:spliqo/presentation/screens/food_bill_form_screen.dart';
import 'package:spliqo/presentation/screens/home_screen.dart';
import 'package:spliqo/presentation/screens/home_splits_list_screen.dart';
import 'package:spliqo/presentation/screens/host_review_screen.dart';
import 'package:spliqo/presentation/screens/join_screen.dart';
import 'package:spliqo/presentation/screens/login_screen.dart';
import 'package:spliqo/presentation/screens/otp_verification_screen.dart';
import 'package:spliqo/presentation/screens/profile_screen.dart';
import 'package:spliqo/presentation/screens/settlement_screen.dart';
import 'package:spliqo/presentation/screens/signup_screen.dart';
import 'package:spliqo/presentation/screens/splash_screen.dart';
import 'package:spliqo/presentation/screens/subscription_detail_screen.dart';
import 'package:spliqo/presentation/screens/subscription_form_screen.dart';
import 'package:spliqo/presentation/screens/subscription_variable_cycle_screen.dart';
import 'package:spliqo/presentation/screens/subscriptions_hub_screen.dart';
import 'package:spliqo/presentation/screens/travel_participant_screen.dart';
import 'package:spliqo/presentation/screens/travel_ride_participant_screen.dart';
import 'package:spliqo/presentation/screens/travel_ride_screen.dart';
import 'package:spliqo/presentation/screens/travel_transit_screen.dart';
import 'package:spliqo/presentation/widgets/main_shell_scaffold.dart';
import 'package:spliqo/state/auth_provider.dart';

final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>(
  debugLabel: 'rootNav',
);

/// Centralized GoRouter provider enforcing authenticated access across app routes.
final Provider<GoRouter> routerProvider = Provider<GoRouter>((ref) {
  final refreshNotifier = ref.watch(authRouterRefreshProvider);

  return GoRouter(
    navigatorKey: rootNavigatorKey,
    observers: [appRouteObserver, SentryNavigatorObserver()],
    initialLocation: AppRoutes.splash,
    refreshListenable: refreshNotifier,
    redirect: (context, state) {
      final authState = ref.read(authNotifierProvider);
      final location = state.uri.path;

      // Handle Supabase OAuth / OTP / Password Reset deep link callback URIs.
      final isLoginCallback =
          location == '/login-callback' || state.uri.host == 'login-callback';
      if (isLoginCallback) {
        final deepLinkUri = state.uri;
        unawaited(
          Future.microtask(
            () => ref
                .read(authNotifierProvider.notifier)
                .handleAuthDeepLink(deepLinkUri),
          ),
        );
        if (!authState.isAuthenticated) {
          return authState.pendingOtp != null
              ? AppRoutes.verifyOtp
              : AppRoutes.login;
        }
        if (authState.needsPasswordReset) {
          return AppRoutes.verifyOtp;
        }
        if (authState.needsProfileCompletion) {
          return AppRoutes.signup;
        }
        return AppRoutes.home;
      }

      // Handle Spliqo recurring subscription invite deep links (devakesu-spliqo://sub-join/<code>)
      // SECURITY: Deep links only prefill the join sheet; joining requires auth + server check.
      if (SpliqoInviteLink.isSubscriptionJoinDeepLink(state.uri)) {
        final token = SpliqoInviteLink.extractSubscriptionTokenFromUri(
          state.uri,
        );
        final target = token != null
            ? '${AppRoutes.subscriptions}?subJoin=${Uri.encodeQueryComponent(token)}'
            : '${AppRoutes.subscriptions}?subJoin=';
        if (!authState.isAuthenticated) {
          return '${AppRoutes.login}?next=${Uri.encodeComponent(target)}';
        }
        if (authState.needsPasswordReset) {
          return AppRoutes.verifyOtp;
        }
        if (authState.needsProfileCompletion) {
          return '${AppRoutes.signup}?next=${Uri.encodeComponent(target)}';
        }
        return target;
      }

      // Handle Spliqo multi-expense event invite deep links (devakesu-spliqo://event-join/<token>)
      // DEFERRED: Events & Group Trips is gated behind eventsFeatureEnabledProvider (Coming Soon).
      if (SpliqoInviteLink.isEventJoinDeepLink(state.uri)) {
        if (!ref.read(eventsFeatureEnabledProvider)) {
          return authState.isAuthenticated ? AppRoutes.home : AppRoutes.login;
        }
        final token = SpliqoInviteLink.extractEventTokenFromUri(state.uri);
        final target = token != null
            ? '${AppRoutes.events}?eventJoin=${Uri.encodeQueryComponent(token)}'
            : '${AppRoutes.events}?eventJoin=';
        if (!authState.isAuthenticated) {
          return '${AppRoutes.login}?next=${Uri.encodeComponent(target)}';
        }
        if (authState.needsPasswordReset) {
          return AppRoutes.verifyOtp;
        }
        if (authState.needsProfileCompletion) {
          return '${AppRoutes.signup}?next=${Uri.encodeComponent(target)}';
        }
        return target;
      }

      // Handle Spliqo invite deep links (devakesu-spliqo://join/<code>)
      // SECURITY: Deep links only prefill the join sheet; joining requires auth + server check.
      if (SpliqoInviteLink.isJoinDeepLink(state.uri)) {
        final code = SpliqoInviteLink.extractCodeFromUri(state.uri);
        final target = code != null
            ? '${AppRoutes.home}?join=${Uri.encodeQueryComponent(code)}'
            : '${AppRoutes.home}?join=';
        if (!authState.isAuthenticated) {
          return '${AppRoutes.login}?next=${Uri.encodeComponent(target)}';
        }
        if (authState.needsPasswordReset) {
          return AppRoutes.verifyOtp;
        }
        if (authState.needsProfileCompletion) {
          return '${AppRoutes.signup}?next=${Uri.encodeComponent(target)}';
        }
        return target;
      }

      // Keep splash visible until its minimum animation finishes.
      if (location == AppRoutes.splash) {
        return null;
      }

      if (authState.isInitializing) {
        return null;
      }

      final isAuthRoute =
          location == AppRoutes.login ||
          location == AppRoutes.signup ||
          location == AppRoutes.verifyOtp;

      if (!authState.isAuthenticated) {
        if (isAuthRoute) {
          return null;
        }
        final fullPath = state.uri.toString();
        if (fullPath == AppRoutes.home || fullPath.isEmpty) {
          return AppRoutes.login;
        }
        return '${AppRoutes.login}?next=${Uri.encodeComponent(fullPath)}';
      }

      // Authenticated user: keep on verify-otp during password recovery.
      if (authState.needsPasswordReset) {
        if (location == AppRoutes.verifyOtp) {
          return null;
        }
        return AppRoutes.verifyOtp;
      }

      // Authenticated user: allow verify-otp only when linking phone or resetting password.
      if (location == AppRoutes.verifyOtp && authState.pendingOtp != null) {
        return null;
      }

      // New Google user: keep them on /signup to confirm or edit their display name.
      if (authState.needsProfileCompletion) {
        if (location == AppRoutes.signup) {
          return null;
        }
        final next = state.uri.queryParameters['next'];
        final nextParam = next != null
            ? '?next=${Uri.encodeComponent(next)}'
            : '';
        return '${AppRoutes.signup}$nextParam';
      }

      if (isAuthRoute) {
        final next = state.uri.queryParameters['next'];
        if (next != null && next.startsWith('/') && !next.startsWith('//')) {
          return next;
        }
        return AppRoutes.home;
      }

      return null;
    },
    routes: [
      // Launch Splash Screen
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.splash,
        pageBuilder: (context, state) => CustomTransitionPage<void>(
          key: state.pageKey,
          child: const SplashScreen(),
          transitionDuration: const Duration(milliseconds: 350),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            return FadeTransition(opacity: animation, child: child);
          },
        ),
      ),

      // Authentication Routes
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.login,
        pageBuilder: (context, state) => CustomTransitionPage<void>(
          key: state.pageKey,
          child: LoginScreen(redirectTo: state.uri.queryParameters['next']),
          transitionDuration: const Duration(milliseconds: 280),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            return FadeTransition(opacity: animation, child: child);
          },
        ),
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.signup,
        pageBuilder: (context, state) => CustomTransitionPage<void>(
          key: state.pageKey,
          child: SignupScreen(redirectTo: state.uri.queryParameters['next']),
          transitionDuration: const Duration(milliseconds: 280),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            return FadeTransition(opacity: animation, child: child);
          },
        ),
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.verifyOtp,
        builder: (context, state) => OtpVerificationScreen(
          redirectTo: state.uri.queryParameters['next'],
        ),
      ),

      // 3-Tab Stateful Shell with persistent floating liquid-glass navbar
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return MainShellScaffold(navigationShell: navigationShell);
        },
        branches: [
          // Tab 0: Home (current activity)
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.home,
                builder: (context, state) {
                  final hasJoin = state.uri.queryParameters.containsKey('join');
                  return HomeScreen(
                    initialJoinCode: hasJoin
                        ? (state.uri.queryParameters['join'] ?? '')
                        : null,
                  );
                },
              ),
            ],
          ),
          // Tab 1: Activity (new blank page)
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.activity,
                builder: (context, state) => const ActivityScreen(),
              ),
            ],
          ),
          // Tab 2: Profile
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.profile,
                builder: (context, state) => const ProfileScreen(),
              ),
            ],
          ),
        ],
      ),

      // Food Bill Split Flow (/food/bill)
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.foodBill,
        pageBuilder: (context, state) {
          final args = state.extra is FoodBillRouteArgs
              ? state.extra! as FoodBillRouteArgs
              : const FoodBillRouteArgs(mode: FoodBillEntryMode.manual);
          final disableAnimations =
              MediaQuery.maybeOf(context)?.disableAnimations ?? false;
          return CustomTransitionPage<void>(
            key: state.pageKey,
            child: FoodBillFormScreen(args: args),
            transitionDuration: disableAnimations
                ? Duration.zero
                : const Duration(milliseconds: 260),
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) {
                  if (disableAnimations) {
                    return child;
                  }
                  final curved = CurvedAnimation(
                    parent: animation,
                    curve: Curves.easeOutCubic,
                  );
                  return FadeTransition(
                    opacity: curved,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, 0.04),
                        end: Offset.zero,
                      ).animate(curved),
                      child: child,
                    ),
                  );
                },
          );
        },
      ),

      // Travel Transit Split Flow (/travel/transit)
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.travelTransit,
        pageBuilder: (context, state) {
          final args = state.extra is TravelTransitRouteArgs
              ? state.extra! as TravelTransitRouteArgs
              : const TravelTransitRouteArgs(mode: TravelEntryMode.manual);
          final disableAnimations =
              MediaQuery.maybeOf(context)?.disableAnimations ?? false;
          return CustomTransitionPage<void>(
            key: state.pageKey,
            child: TravelTransitScreen(args: args),
            transitionDuration: disableAnimations
                ? Duration.zero
                : const Duration(milliseconds: 260),
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) {
                  if (disableAnimations) {
                    return child;
                  }
                  final curved = CurvedAnimation(
                    parent: animation,
                    curve: Curves.easeOutCubic,
                  );
                  return FadeTransition(
                    opacity: curved,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, 0.04),
                        end: Offset.zero,
                      ).animate(curved),
                      child: child,
                    ),
                  );
                },
          );
        },
      ),

      // Travel Participant Room (/travel/room/:id)
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.travelRoom,
        builder: (context, state) {
          final id = state.pathParameters['id'] ?? '';
          return TravelParticipantScreen(sessionId: id);
        },
      ),

      // Travel Ride Split Flow (/travel/ride)
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.travelRide,
        pageBuilder: (context, state) {
          final args = state.extra is TravelRideRouteArgs
              ? state.extra! as TravelRideRouteArgs
              : const TravelRideRouteArgs();
          final disableAnimations =
              MediaQuery.maybeOf(context)?.disableAnimations ?? false;
          return CustomTransitionPage<void>(
            key: state.pageKey,
            child: TravelRideScreen(args: args),
            transitionDuration: disableAnimations
                ? Duration.zero
                : const Duration(milliseconds: 260),
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) {
                  if (disableAnimations) {
                    return child;
                  }
                  final curved = CurvedAnimation(
                    parent: animation,
                    curve: Curves.easeOutCubic,
                  );
                  return FadeTransition(
                    opacity: curved,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, 0.04),
                        end: Offset.zero,
                      ).animate(curved),
                      child: child,
                    ),
                  );
                },
          );
        },
      ),

      // Travel Ride Participant Room (/travel/ride/room/:id)
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.travelRideRoom,
        builder: (context, state) {
          final id = state.pathParameters['id'] ?? '';
          return TravelRideParticipantScreen(sessionId: id);
        },
      ),

      // Join Room (/join)
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.join,
        builder: (context, state) => const JoinScreen(),
      ),

      // Direct Deep Link Join (/join/:token)
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.joinWithToken,
        builder: (context, state) {
          final token = state.pathParameters['token'];
          return JoinScreen(initialToken: token);
        },
      ),

      // Screen 2: Active Room & Item Selection (/room/:id)
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.activeRoom,
        builder: (context, state) {
          final id = state.pathParameters['id'] ?? '';
          final extra = state.extra;
          final roomArgs = extra is ActiveRoomRouteArgs ? extra : null;
          return ActiveRoomScreen(
            sessionId: id,
            initialInvite: roomArgs?.initialInvite,
            showInviteOnStart: roomArgs?.showInviteOnStart ?? false,
          );
        },
      ),

      // Screen 3: Host Review & Resolution (/room/:id/review)
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.hostReview,
        builder: (context, state) {
          final id = state.pathParameters['id'] ?? '';
          return HostReviewScreen(sessionId: id);
        },
      ),

      // Screen 4: Final Settlement & Shares (/room/:id/settle)
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.settlement,
        builder: (context, state) {
          final id = state.pathParameters['id'] ?? '';
          return SettlementScreen(sessionId: id);
        },
      ),

      // Phase 3: Subscriptions Hub, Form, Detail & Variable Cycle Entry
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.subscriptions,
        builder: (context, state) {
          final hasSubJoin = state.uri.queryParameters.containsKey('subJoin');
          return SubscriptionsHubScreen(
            initialJoinToken: hasSubJoin
                ? (state.uri.queryParameters['subJoin'] ?? '')
                : null,
          );
        },
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.subscriptionNew,
        builder: (context, state) => const SubscriptionFormScreen(),
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.subscriptionVariableCycle,
        builder: (context, state) {
          final id = state.pathParameters['id'] ?? '';
          return SubscriptionVariableCycleScreen(sessionId: id);
        },
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.subscriptionEdit,
        builder: (context, state) {
          final detail = state.extra is TemplateDetailModel
              ? state.extra! as TemplateDetailModel
              : null;
          return SubscriptionFormScreen(existingDetail: detail);
        },
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.subscriptionDetail,
        builder: (context, state) {
          final id = state.pathParameters['id'] ?? '';
          return SubscriptionDetailScreen(templateId: id);
        },
      ),

      // Home full-list routes (Active Splits & Draft Splits)
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.activeSplitsAll,
        builder: (context, state) =>
            const HomeSplitsListScreen(kind: HomeSplitsListKind.active),
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.draftSplitsAll,
        builder: (context, state) =>
            const HomeSplitsListScreen(kind: HomeSplitsListKind.drafts),
      ),

      // Phase 4: Others (Events, Event/Movie Tickets, Casual Purchases)
      // DEFERRED: Events & Group Trips is gated behind eventsFeatureEnabledProvider (Coming Soon).
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.events,
        redirect: (_, _) =>
            ref.read(eventsFeatureEnabledProvider) ? null : AppRoutes.home,
        builder: (context, state) {
          final hasJoin = state.uri.queryParameters.containsKey('eventJoin');
          return EventsHubScreen(
            initialJoinToken: hasJoin
                ? (state.uri.queryParameters['eventJoin'] ?? '')
                : null,
          );
        },
      ),
      // DEFERRED: Events & Group Trips is gated behind eventsFeatureEnabledProvider (Coming Soon).
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.eventDetail,
        redirect: (_, _) =>
            ref.read(eventsFeatureEnabledProvider) ? null : AppRoutes.home,
        builder: (context, state) {
          final id = state.pathParameters['id'] ?? '';
          return EventDetailScreen(eventId: id);
        },
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.otherPurchase,
        builder: (context, state) {
          final args = state.extra is CasualPurchaseRouteArgs
              ? state.extra! as CasualPurchaseRouteArgs
              : const CasualPurchaseRouteArgs();
          return CasualPurchaseScreen(args: args);
        },
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.otherTickets,
        builder: (context, state) {
          final args = state.extra is EventTicketRouteArgs
              ? state.extra! as EventTicketRouteArgs
              : const EventTicketRouteArgs();
          return EventTicketScreen(args: args);
        },
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: AppRoutes.otherTicketsRoom,
        builder: (context, state) {
          final id = state.pathParameters['id'] ?? '';
          return EventTicketParticipantScreen(sessionId: id);
        },
      ),
    ],
    errorBuilder: (context, state) => Scaffold(
      appBar: AppBar(title: const Text('Page Not Found')),
      body: Center(child: Text('Route ${state.uri} does not exist.')),
    ),
  );
});
