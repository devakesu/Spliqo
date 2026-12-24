import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

/// Shared route observer attached to [GoRouter] so root tabs such as
/// `HomeScreen` can refresh live session lists whenever a pushed flow pops
/// back to them (regardless of `push`, `pushReplacement`, or system Back).
final RouteObserver<ModalRoute<void>> appRouteObserver =
    RouteObserver<ModalRoute<void>>();

/// Dismisses any open modal bottom sheets or dialogs stacked above the current
/// page route and replaces the current session page with [goRoutePath] (via
/// GoRouter) or [fallbackBuilder] (via Navigator in standalone widget tests).
///
/// Using replacement across `ActiveRoomScreen ↔ HostReviewScreen → SettlementScreen`
/// keeps the navigation stack strictly `[HomeScreen, <current session screen>]`
/// so:
/// 1. Intermediate room screens are disposed and cannot fire duplicate
///    auto-navigations when Realtime status updates arrive.
/// 2. Pressing Back from `SettlementScreen` or `HostReviewScreen` returns
///    directly to `HomeScreen` instead of a redundant previous phase screen.
void replaceSessionRoute(
  BuildContext context, {
  required String goRoutePath,
  required WidgetBuilder fallbackBuilder,
  Object? extra,
}) {
  final nav = Navigator.of(context)..popUntil((route) => route is! PopupRoute);

  final router = GoRouter.maybeOf(context);
  if (router != null) {
    unawaited(router.pushReplacement(goRoutePath, extra: extra));
  } else {
    unawaited(
      nav.pushReplacement(MaterialPageRoute<void>(builder: fallbackBuilder)),
    );
  }
}
