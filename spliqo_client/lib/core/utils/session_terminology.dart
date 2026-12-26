import 'package:flutter/material.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/domain/models/session.dart';

/// Centralized UI terminology and iconography keyed by [SessionCategory].
///
/// Prevents Food copy (e.g. "Restaurant", "Service Charge", "Pick what you
/// had") from leaking into Travel (`travelTransit`) or Shared Ride
/// (`travelRide`) flows, while keeping one canonical wording per mode.
@immutable
class SessionTerminology {
  const new(this.category, {this.billMetadata = const <String, String>{}});

  /// Backwards-compatible helper for shared widgets that still accept
  /// `isTravel` / `isRide` flags alongside or instead of [SessionCategory].
  factory fromBooleans({
    bool isTravel = false,
    bool isRide = false,
    Map<String, String> billMetadata = const <String, String>{},
  }) {
    final resolved = isRide
        ? SessionCategory.travelRide
        : (isTravel ? SessionCategory.travelTransit : SessionCategory.food);
    return SessionTerminology(resolved, billMetadata: billMetadata);
  }

  final SessionCategory category;
  final Map<String, String> billMetadata;

  bool get isFood => category == SessionCategory.food;
  bool get isTransit => category == SessionCategory.travelTransit;
  bool get isRide => category == SessionCategory.travelRide;
  bool get isTravel => isTransit || isRide;

  // ---------------------------------------------------------------------------
  // Icons
  // ---------------------------------------------------------------------------

  IconData get categoryIcon {
    switch (category) {
      case SessionCategory.travelRide:
        return Icons.local_taxi_rounded;
      case SessionCategory.travelTransit:
        return Icons.directions_transit_rounded;
      case SessionCategory.subscription:
        return Icons.autorenew_rounded;
      case SessionCategory.food:
        return Icons.receipt_long_rounded;
    }
  }

  IconData get itemIcon {
    switch (category) {
      case SessionCategory.travelRide:
        return Icons.route_rounded;
      case SessionCategory.travelTransit:
        return Icons.confirmation_number_rounded;
      case SessionCategory.subscription:
        return Icons.event_repeat_rounded;
      case SessionCategory.food:
        return Icons.restaurant_menu_rounded;
    }
  }

  IconData get emptyItemIcon {
    switch (category) {
      case SessionCategory.travelRide:
        return Icons.route_rounded;
      case SessionCategory.travelTransit:
        return Icons.confirmation_number_outlined;
      case SessionCategory.subscription:
        return Icons.event_repeat_rounded;
      case SessionCategory.food:
        return Icons.restaurant_menu_rounded;
    }
  }

  IconData get directPayeeIcon {
    switch (category) {
      case SessionCategory.travelRide:
        return Icons.local_taxi_rounded;
      case SessionCategory.travelTransit:
        return Icons.directions_transit_rounded;
      case SessionCategory.subscription:
        return Icons.autorenew_rounded;
      case SessionCategory.food:
        return Icons.restaurant_rounded;
    }
  }

  // ---------------------------------------------------------------------------
  // Nouns & Plural Helpers
  // ---------------------------------------------------------------------------

  String get splitNoun {
    switch (category) {
      case SessionCategory.travelRide:
        return 'ride';
      case SessionCategory.travelTransit:
        return 'trip';
      case SessionCategory.subscription:
        return 'subscription';
      case SessionCategory.food:
        return 'bill';
    }
  }

  String get splitNounTitle {
    switch (category) {
      case SessionCategory.travelRide:
        return 'Ride';
      case SessionCategory.travelTransit:
        return 'Trip';
      case SessionCategory.subscription:
        return 'Subscription';
      case SessionCategory.food:
        return 'Bill';
    }
  }

  String get itemSingular {
    switch (category) {
      case SessionCategory.travelRide:
        return 'route';
      case SessionCategory.travelTransit:
        return 'ticket';
      case SessionCategory.subscription:
        return 'cycle';
      case SessionCategory.food:
        return 'item';
    }
  }

  String get itemPlural {
    switch (category) {
      case SessionCategory.travelRide:
        return 'routes';
      case SessionCategory.travelTransit:
        return 'tickets';
      case SessionCategory.subscription:
        return 'cycles';
      case SessionCategory.food:
        return 'items';
    }
  }

  String itemCountLabel(int n) => '$n ${n == 1 ? itemSingular : itemPlural}';

  String get personSingular {
    switch (category) {
      case SessionCategory.travelRide:
        return 'rider';
      case SessionCategory.travelTransit:
        return 'traveller';
      case SessionCategory.subscription:
        return 'member';
      case SessionCategory.food:
        return 'participant';
    }
  }

  String get personSingularTitle {
    switch (category) {
      case SessionCategory.travelRide:
        return 'Rider';
      case SessionCategory.travelTransit:
        return 'Traveller';
      case SessionCategory.subscription:
        return 'Member';
      case SessionCategory.food:
        return 'Participant';
    }
  }

  String get peoplePlural {
    switch (category) {
      case SessionCategory.travelRide:
        return 'riders';
      case SessionCategory.travelTransit:
        return 'travellers';
      case SessionCategory.subscription:
        return 'members';
      case SessionCategory.food:
        return 'people';
    }
  }

  String get peopleSectionTitle {
    switch (category) {
      case SessionCategory.travelRide:
        return 'Ride Riders';
      case SessionCategory.travelTransit:
        return 'Trip Travellers';
      case SessionCategory.subscription:
        return 'Cycle Members';
      case SessionCategory.food:
        return 'Table Participants';
    }
  }

  String get allocationPreviewTitle {
    switch (category) {
      case SessionCategory.travelRide:
        return 'Rider Allocation Preview';
      case SessionCategory.travelTransit:
        return 'Traveller Allocation Preview';
      case SessionCategory.subscription:
        return 'Member Allocation Preview';
      case SessionCategory.food:
        return 'Participant Allocation Preview';
    }
  }

  String get summarySectionTitle {
    switch (category) {
      case SessionCategory.travelRide:
        return 'Ride Summary';
      case SessionCategory.travelTransit:
        return 'Trip Summary';
      case SessionCategory.subscription:
        return 'Cycle Summary';
      case SessionCategory.food:
        return 'Bill Reconciliation';
    }
  }

  String get serviceChargeRowLabel {
    switch (category) {
      case SessionCategory.travelRide:
        return 'Tolls & Other Charges';
      case SessionCategory.travelTransit:
        return 'PG / Convenience Fee';
      case SessionCategory.subscription:
        return 'Extra Charges';
      case SessionCategory.food:
        return 'Service Charge';
    }
  }

  String get subtotalSummaryLabel {
    switch (category) {
      case SessionCategory.travelRide:
        return 'Routes Subtotal';
      case SessionCategory.travelTransit:
        return 'Tickets & Fees Subtotal';
      case SessionCategory.subscription:
        return 'Cycle Subtotal';
      case SessionCategory.food:
        return 'Items Subtotal';
    }
  }

  String get totalPrefixLabel {
    switch (category) {
      case SessionCategory.travelRide:
        return 'Total Ride';
      case SessionCategory.travelTransit:
        return 'Total Trip';
      case SessionCategory.subscription:
        return 'Total Cycle';
      case SessionCategory.food:
        return 'Total Bill';
    }
  }

  String get finalizedBannerTitle {
    if (isTravel) {
      return 'Split Finalised';
    }
    if (category.isSubscription) {
      return 'Cycle Finalised';
    }
    return 'Bill Finalised';
  }

  String get finalizeCtaLabel {
    switch (category) {
      case SessionCategory.travelRide:
        return 'Finalise Ride & Generate Shares';
      case SessionCategory.travelTransit:
        return 'Finalise Trip & Generate Shares';
      case SessionCategory.subscription:
        return 'Finalise Cycle & Generate Shares';
      case SessionCategory.food:
        return 'Finalise Bill & Generate Shares';
    }
  }

  String get loadingReviewLabel {
    switch (category) {
      case SessionCategory.travelRide:
        return 'Loading ride review…';
      case SessionCategory.travelTransit:
        return 'Loading trip review…';
      case SessionCategory.subscription:
        return 'Loading cycle review…';
      case SessionCategory.food:
        return 'Loading bill review…';
    }
  }

  String get claimVerbPast {
    switch (category) {
      case SessionCategory.travelRide:
      case SessionCategory.travelTransit:
        return 'assigned';
      case SessionCategory.subscription:
        return 'allocated';
      case SessionCategory.food:
        return 'claimed';
    }
  }

  String get progressVerbPast {
    switch (category) {
      case SessionCategory.travelRide:
        return 'covered';
      case SessionCategory.travelTransit:
        return 'assigned';
      case SessionCategory.subscription:
        return 'allocated';
      case SessionCategory.food:
        return 'allocated';
    }
  }

  String get unclaimedAdjTitle => isFood ? 'Unclaimed' : 'Unassigned';

  String get unresolvedHeaderPrefix {
    switch (category) {
      case SessionCategory.travelRide:
        return 'Unassigned Routes';
      case SessionCategory.travelTransit:
        return 'Unassigned Tickets';
      case SessionCategory.subscription:
        return 'Unresolved Cycles';
      case SessionCategory.food:
        return 'Unresolved Items';
    }
  }

  String get resolveUnclaimedCta {
    switch (category) {
      case SessionCategory.travelRide:
        return 'Resolve Unassigned Routes';
      case SessionCategory.travelTransit:
        return 'Resolve Unassigned Tickets';
      case SessionCategory.subscription:
        return 'Resolve Unresolved Cycles';
      case SessionCategory.food:
        return 'Resolve Unclaimed Items';
    }
  }

  String get splitAmongAllTitle {
    switch (category) {
      case SessionCategory.travelRide:
        return 'Split Among All Riders';
      case SessionCategory.travelTransit:
        return 'Split Among All Travellers';
      case SessionCategory.subscription:
        return 'Split Among All Members';
      case SessionCategory.food:
        return 'Split Among All Participants';
    }
  }

  String get hostAbsorbsTitle =>
      isFood ? 'Host Absorbs Unclaimed' : 'Host Absorbs Unassigned';

  // ---------------------------------------------------------------------------
  // Direct Payee / Settlement Copy
  // ---------------------------------------------------------------------------

  String get directPayeeLabel => isFood ? 'Restaurant' : 'Provider';

  String get directPayeeDetailedLower {
    switch (category) {
      case SessionCategory.travelRide:
        return 'ride provider';
      case SessionCategory.travelTransit:
        return 'transit provider';
      case SessionCategory.subscription:
        return 'provider';
      case SessionCategory.food:
        return 'restaurant';
    }
  }

  String get paidDirectBadge => isFood ? 'Paid Restaurant' : 'Paid Provider';

  String get payDirectButtonLabel =>
      isFood ? 'Pay Directly to Restaurant' : 'Pay Directly to Provider';

  String get payDirectSheetTitle =>
      isFood ? 'Pay Restaurant Directly' : 'Pay Provider Directly';

  String get paidDirectNotifyCta => isFood
      ? "I've Paid the Restaurant · Notify Host"
      : "I've Paid the Provider · Notify Host";

  // ---------------------------------------------------------------------------
  // Invites & Sub-mode Labels
  // ---------------------------------------------------------------------------

  String get inviteSubLabel {
    if (isRide) {
      return switch (billMetadata['vehicle_type']) {
        'taxi' => 'Taxi / Cab',
        'self_drive' => 'Self-Drive',
        _ => 'Auto / Taxi',
      };
    }
    if (isTransit) {
      return switch (billMetadata['transit_type']) {
        'train' => 'Train',
        'bus_metro' => 'Bus / Metro',
        _ => AppStrings.travelCategoryBadge,
      };
    }
    if (category.isSubscription) {
      return 'Subscription';
    }
    return 'Food';
  }

  String get inviteShareHint {
    switch (category) {
      case SessionCategory.travelRide:
        return 'Join the ride to select your stops and see your share live — no math needed.';
      case SessionCategory.travelTransit:
        return 'Join the trip to pick your ticket and see your share live — no math needed.';
      case SessionCategory.subscription:
        return 'Track your recurring subscription cycle share on Spliqo.';
      case SessionCategory.food:
        return 'Pick what you had and see your share live — no math needed.';
    }
  }

  String get inviteSheetSubtitle {
    switch (category) {
      case SessionCategory.travelRide:
        return 'Friends can scan this QR code with Spliqo to join the ride and pick where they boarded and dropped off.';
      case SessionCategory.travelTransit:
        return 'Friends can scan this QR code with Spliqo to join the trip, pick their ticket, or wait while you assign.';
      case SessionCategory.subscription:
        return 'Members can view their exact share for this cycle and mark payment sent.';
      case SessionCategory.food:
        return AppStrings.inviteSheetSubtitle;
    }
  }

  String get backToSplitLabel {
    switch (category) {
      case SessionCategory.travelRide:
        return 'Back to Ride';
      case SessionCategory.travelTransit:
        return 'Back to Trip';
      case SessionCategory.subscription:
        return 'Back to Subscription';
      case SessionCategory.food:
        return AppStrings.inviteBackToSplitCTA;
    }
  }
}
