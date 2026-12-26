import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:spliqo/core/router/route_paths.dart';
import 'package:spliqo/core/router/session_navigation.dart';
import 'package:spliqo/domain/models/event_ticket_models.dart';
import 'package:spliqo/domain/models/parse_receipt_result.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/travel_ride_models.dart';
import 'package:spliqo/domain/models/travel_ticket_models.dart';
import 'package:spliqo/presentation/screens/active_room_screen.dart';
import 'package:spliqo/presentation/screens/casual_purchase_screen.dart';
import 'package:spliqo/presentation/screens/event_ticket_participant_screen.dart';
import 'package:spliqo/presentation/screens/event_ticket_screen.dart';
import 'package:spliqo/presentation/screens/food_bill_form_screen.dart';
import 'package:spliqo/presentation/screens/host_review_screen.dart';
import 'package:spliqo/presentation/screens/settlement_screen.dart';
import 'package:spliqo/presentation/screens/subscription_variable_cycle_screen.dart';
import 'package:spliqo/presentation/screens/travel_participant_screen.dart';
import 'package:spliqo/presentation/screens/travel_ride_participant_screen.dart';
import 'package:spliqo/presentation/screens/travel_ride_screen.dart';
import 'package:spliqo/presentation/screens/travel_transit_screen.dart';

/// Resolved destination for any session regardless of entry point.
@immutable
class SessionRouteTarget {
  const new({
    required this.goRoutePath,
    required this.fallbackBuilder,
    this.extra,
  });

  final String goRoutePath;
  final Object? extra;
  final WidgetBuilder fallbackBuilder;
}

/// Single source of truth mapping `(category, status, isHost)` to the exact
/// destination screen for GoRouter and standalone Navigator tests.
SessionRouteTarget sessionDestinationRoute({
  required String sessionId,
  required SessionCategory category,
  required SessionStatus status,
  required bool isHost,
  SessionModel? initialSession,
}) {
  if (status == SessionStatus.finalized) {
    return SessionRouteTarget(
      goRoutePath: AppRoutes.settle(sessionId),
      fallbackBuilder: (_) => SettlementScreen(sessionId: sessionId),
    );
  }

  if (status == SessionStatus.reviewing && isHost) {
    return SessionRouteTarget(
      goRoutePath: AppRoutes.review(sessionId),
      fallbackBuilder: (_) => HostReviewScreen(sessionId: sessionId),
    );
  }

  if (status == SessionStatus.draft) {
    switch (category) {
      case SessionCategory.travelRide:
        final args = TravelRideRouteArgs(initialSession: initialSession);
        return SessionRouteTarget(
          goRoutePath: AppRoutes.travelRide,
          extra: args,
          fallbackBuilder: (_) => TravelRideScreen(args: args),
        );
      case SessionCategory.travelTransit:
        final args = TravelTransitRouteArgs(
          mode: TravelEntryMode.manual,
          initialSession: initialSession,
        );
        return SessionRouteTarget(
          goRoutePath: AppRoutes.travelTransit,
          extra: args,
          fallbackBuilder: (_) => TravelTransitScreen(args: args),
        );
      case SessionCategory.subscription:
        return SessionRouteTarget(
          goRoutePath: AppRoutes.subscriptionVariableCyclePath(sessionId),
          fallbackBuilder: (_) =>
              SubscriptionVariableCycleScreen(sessionId: sessionId),
        );
      case SessionCategory.otherPurchase:
        final args = CasualPurchaseRouteArgs(initialSession: initialSession);
        return SessionRouteTarget(
          goRoutePath: AppRoutes.otherPurchase,
          extra: args,
          fallbackBuilder: (_) => CasualPurchaseScreen(args: args),
        );
      case SessionCategory.otherTicket:
        final args = EventTicketRouteArgs(initialSession: initialSession);
        return SessionRouteTarget(
          goRoutePath: AppRoutes.otherTickets,
          extra: args,
          fallbackBuilder: (_) => EventTicketScreen(args: args),
        );
      case SessionCategory.food:
        final args = FoodBillRouteArgs(
          mode: FoodBillEntryMode.manual,
          initialSession: initialSession,
        );
        return SessionRouteTarget(
          goRoutePath: AppRoutes.foodBill,
          extra: args,
          fallbackBuilder: (_) => FoodBillFormScreen(args: args),
        );
    }
  }

  // active, non-host reviewing, or cancelled
  switch (category) {
    case SessionCategory.travelRide:
      if (isHost && status == SessionStatus.active) {
        final args = TravelRideRouteArgs(initialSession: initialSession);
        return SessionRouteTarget(
          goRoutePath: AppRoutes.travelRide,
          extra: args,
          fallbackBuilder: (_) => TravelRideScreen(args: args),
        );
      }
      return SessionRouteTarget(
        goRoutePath: AppRoutes.travelRideSession(sessionId),
        fallbackBuilder: (_) =>
            TravelRideParticipantScreen(sessionId: sessionId),
      );
    case SessionCategory.travelTransit:
      if (isHost && status == SessionStatus.active) {
        final args = TravelTransitRouteArgs(
          mode: TravelEntryMode.manual,
          initialSession: initialSession,
        );
        return SessionRouteTarget(
          goRoutePath: AppRoutes.travelTransit,
          extra: args,
          fallbackBuilder: (_) => TravelTransitScreen(args: args),
        );
      }
      return SessionRouteTarget(
        goRoutePath: AppRoutes.travelSession(sessionId),
        fallbackBuilder: (_) => TravelParticipantScreen(sessionId: sessionId),
      );
    case SessionCategory.subscription:
      return SessionRouteTarget(
        goRoutePath: AppRoutes.settle(sessionId),
        fallbackBuilder: (_) => SettlementScreen(sessionId: sessionId),
      );
    case SessionCategory.otherTicket:
      if (isHost && status == SessionStatus.active) {
        final args = EventTicketRouteArgs(initialSession: initialSession);
        return SessionRouteTarget(
          goRoutePath: AppRoutes.otherTickets,
          extra: args,
          fallbackBuilder: (_) => EventTicketScreen(args: args),
        );
      }
      return SessionRouteTarget(
        goRoutePath: AppRoutes.otherTicketsSession(sessionId),
        fallbackBuilder: (_) =>
            EventTicketParticipantScreen(sessionId: sessionId),
      );
    case SessionCategory.otherPurchase:
    case SessionCategory.food:
      return SessionRouteTarget(
        goRoutePath: AppRoutes.room(sessionId),
        fallbackBuilder: (_) => ActiveRoomScreen(sessionId: sessionId),
      );
  }
}

/// Pushes [target] via GoRouter when available, falling back to `Navigator.push`
/// for standalone widget tests.
Future<void> pushSessionDestination(
  BuildContext context,
  SessionRouteTarget target,
) async {
  final router = GoRouter.maybeOf(context);
  if (router != null) {
    await router.push(target.goRoutePath, extra: target.extra);
  } else {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: target.fallbackBuilder));
  }
}

/// Replaces the current session route with [target] using [replaceSessionRoute].
void replaceWithSessionDestination(
  BuildContext context,
  SessionRouteTarget target,
) {
  replaceSessionRoute(
    context,
    goRoutePath: target.goRoutePath,
    extra: target.extra,
    fallbackBuilder: target.fallbackBuilder,
  );
}
