/// Centralized route paths for Spliqo navigation.
abstract final class AppRoutes {
  // Launch & Auth
  static const String splash = '/splash';
  static const String login = '/login';
  static const String signup = '/signup';
  static const String verifyOtp = '/verify-otp';

  // Root Tabs
  static const String home = '/';
  static const String activity = '/activity';
  static const String foodBill = '/food/bill';
  static const String travelTransit = '/travel/transit';
  static const String travelRoom = '/travel/room/:id';
  static String travelSession(String id) => '/travel/room/$id';
  static const String travelRide = '/travel/ride';
  static const String travelRideRoom = '/travel/ride/room/:id';
  static String travelRideSession(String id) => '/travel/ride/room/$id';
  static const String subscriptions = '/subscriptions';
  static const String subscriptionNew = '/subscriptions/new';
  static const String subscriptionDetail = '/subscriptions/:id';
  static String subscriptionDetailPath(String id) => '/subscriptions/$id';
  static const String subscriptionEdit = '/subscriptions/:id/edit';
  static String subscriptionEditPath(String id) => '/subscriptions/$id/edit';
  static const String subscriptionVariableCycle =
      '/subscriptions/cycles/:id/enter';
  static String subscriptionVariableCyclePath(String id) =>
      '/subscriptions/cycles/$id/enter';

  // Home full-list routes
  static const String activeSplitsAll = '/splits/active';
  static const String draftSplitsAll = '/splits/drafts';

  // Phase 4: Others (Events, Event/Movie Tickets, Casual Purchases)
  // DEFERRED: Gated behind FeatureFlags.eventsEnabled (Coming Soon).
  static const String events = '/events';
  // DEFERRED: Gated behind FeatureFlags.eventsEnabled (Coming Soon).
  static const String eventDetail = '/events/:id';
  static String eventDetailPath(String id) => '/events/$id';
  static const String otherPurchase = '/others/purchase';
  static const String otherTickets = '/others/tickets';
  static const String otherTicketsRoom = '/others/tickets/room/:id';
  static String otherTicketsSession(String id) => '/others/tickets/room/$id';

  static const String join = '/join';
  static const String profile = '/profile';

  // Deep Link Join
  static const String joinWithToken = '/join/:token';
  static String joinToken(String token) => '/join/$token';

  // Active Session & Flow
  static const String activeRoom = '/room/:id';
  static String room(String id) => '/room/$id';

  static const String hostReview = '/room/:id/review';
  static String review(String id) => '/room/$id/review';

  static const String settlement = '/room/:id/settle';
  static String settle(String id) => '/room/$id/settle';
}
