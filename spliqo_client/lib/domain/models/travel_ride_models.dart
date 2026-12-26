/// Domain models for Phase 2 Travel Ride (Auto / Taxi / Self-Drive Fuel) splitting.
library;

import 'package:flutter/foundation.dart';
import 'package:spliqo/domain/models/session.dart';

/// Shared-vehicle type driving field labels and visual accents.
enum RideVehicleType {
  auto,
  taxi,
  selfDrive;

  static RideVehicleType fromString(String value) {
    switch (value.toLowerCase()) {
      case 'taxi':
        return RideVehicleType.taxi;
      case 'self_drive':
        return RideVehicleType.selfDrive;
      default:
        return RideVehicleType.auto;
    }
  }

  String toApiString() {
    switch (this) {
      case RideVehicleType.auto:
        return 'auto';
      case RideVehicleType.taxi:
        return 'taxi';
      case RideVehicleType.selfDrive:
        return 'self_drive';
    }
  }

  String get displayLabel {
    switch (this) {
      case RideVehicleType.auto:
        return 'Auto';
      case RideVehicleType.taxi:
        return 'Taxi / Cab';
      case RideVehicleType.selfDrive:
        return 'Self-Drive';
    }
  }
}

/// Strategy used to weight consecutive route legs.
enum RideDistanceMode {
  autoRoute,
  manual,
  equalLegs;

  static RideDistanceMode fromString(String value) {
    switch (value.toLowerCase()) {
      case 'manual':
        return RideDistanceMode.manual;
      case 'equal_legs':
        return RideDistanceMode.equalLegs;
      default:
        return RideDistanceMode.autoRoute;
    }
  }

  String toApiString() {
    switch (this) {
      case RideDistanceMode.autoRoute:
        return 'auto_route';
      case RideDistanceMode.manual:
        return 'manual';
      case RideDistanceMode.equalLegs:
        return 'equal_legs';
    }
  }
}

/// Recorded source of a leg's distance weight.
enum RideDistanceSource {
  osrm,
  manual,
  equal;

  static RideDistanceSource? fromString(String? value) {
    if (value == null) {
      return null;
    }
    switch (value.toLowerCase()) {
      case 'osrm':
        return RideDistanceSource.osrm;
      case 'manual':
        return RideDistanceSource.manual;
      case 'equal':
        return RideDistanceSource.equal;
      default:
        return null;
    }
  }

  String toApiString() => name;
}

/// Persisted ordered stop belonging to a `travel_ride` session.
@immutable
class RideStopModel {
  const new({
    required this.stopOrder,
    required this.label,
    this.id,
    this.latitudeE6,
    this.longitudeE6,
    this.distanceFromPrevMeters,
    this.distanceSource,
  });

  factory fromJson(Map<String, dynamic> json) {
    return RideStopModel(
      id: json['id'] as String?,
      stopOrder: (json['stop_order'] as int?) ?? 0,
      label: (json['label'] as String?) ?? '',
      latitudeE6: json['latitude_e6'] as int?,
      longitudeE6: json['longitude_e6'] as int?,
      distanceFromPrevMeters: json['distance_from_prev_meters'] as int?,
      distanceSource: RideDistanceSource.fromString(
        json['distance_source'] as String?,
      ),
    );
  }

  final String? id;
  final int stopOrder;
  final String label;
  final int? latitudeE6;
  final int? longitudeE6;
  final int? distanceFromPrevMeters;
  final RideDistanceSource? distanceSource;

  bool get hasCoordinates => latitudeE6 != null && longitudeE6 != null;

  Map<String, dynamic> toJson() {
    return {
      if (id != null) 'id': id,
      'stop_order': stopOrder,
      'label': label,
      if (latitudeE6 != null) 'latitude_e6': latitudeE6,
      if (longitudeE6 != null) 'longitude_e6': longitudeE6,
      if (distanceFromPrevMeters != null)
        'distance_from_prev_meters': distanceFromPrevMeters,
      if (distanceSource != null)
        'distance_source': distanceSource!.toApiString(),
    };
  }
}

/// Structured ride metadata persisted alongside a `travel_ride` session.
@immutable
class RideDetailsModel {
  const new({
    required this.vehicleType,
    required this.distanceMode,
    required this.baseFarePaise,
    required this.fuelPaise,
    required this.tollsPaise,
    required this.otherChargesPaise,
    required this.stops,
  });

  factory fromJson(Map<String, dynamic> json) {
    final rawStops =
        (json['stops'] as List<dynamic>? ?? const <dynamic>[])
            .map((s) => RideStopModel.fromJson(s as Map<String, dynamic>))
            .toList()
          ..sort((a, b) => a.stopOrder.compareTo(b.stopOrder));
    return RideDetailsModel(
      vehicleType: RideVehicleType.fromString(
        (json['vehicle_type'] as String?) ?? 'auto',
      ),
      distanceMode: RideDistanceMode.fromString(
        (json['distance_mode'] as String?) ?? 'auto_route',
      ),
      baseFarePaise: (json['base_fare_paise'] as int?) ?? 0,
      fuelPaise: (json['fuel_paise'] as int?) ?? 0,
      tollsPaise: (json['tolls_paise'] as int?) ?? 0,
      otherChargesPaise: (json['other_charges_paise'] as int?) ?? 0,
      stops: rawStops,
    );
  }

  final RideVehicleType vehicleType;
  final RideDistanceMode distanceMode;
  final int baseFarePaise;
  final int fuelPaise;
  final int tollsPaise;
  final int otherChargesPaise;
  final List<RideStopModel> stops;

  Map<String, dynamic> toJson() {
    return {
      'vehicle_type': vehicleType.toApiString(),
      'distance_mode': distanceMode.toApiString(),
      'base_fare_paise': baseFarePaise,
      'fuel_paise': fuelPaise,
      'tolls_paise': tollsPaise,
      'other_charges_paise': otherChargesPaise,
      'stops': stops.map((s) => s.toJson()).toList(),
    };
  }
}

/// Photon autocomplete suggestion proxied by FastAPI.
@immutable
class PlaceSuggestionModel {
  const new({
    required this.label,
    required this.lat,
    required this.lon,
    this.subtitle,
  });

  factory fromJson(Map<String, dynamic> json) {
    return PlaceSuggestionModel(
      label: (json['label'] as String?) ?? '',
      subtitle: json['subtitle'] as String?,
      lat: (json['lat'] as num).toDouble(),
      lon: (json['lon'] as num).toDouble(),
    );
  }

  final String label;
  final String? subtitle;
  final double lat;
  final double lon;

  int get latitudeE6 => (lat * 1000000).round();
  int get longitudeE6 => (lon * 1000000).round();
}

/// OSRM consecutive leg driving distances proxied by FastAPI.
@immutable
class RouteDistanceResult {
  const new({
    this.legDistancesMeters,
    this.totalDistanceMeters,
    this.degraded = false,
  });

  factory fromJson(Map<String, dynamic> json) {
    final rawLegs = json['leg_distances_meters'] as List<dynamic>?;
    return RouteDistanceResult(
      legDistancesMeters: rawLegs?.map((e) => e as int).toList(),
      totalDistanceMeters: json['total_distance_meters'] as int?,
      degraded: (json['degraded'] as bool?) ?? false,
    );
  }

  final List<int>? legDistancesMeters;
  final int? totalDistanceMeters;
  final bool degraded;
}

/// Mutable-free local draft stop used by the host screen before/during syncing.
@immutable
class DraftRideStop {
  const new({
    required this.localId,
    required this.label,
    this.latitudeE6,
    this.longitudeE6,
    this.distanceFromPrevMeters,
    this.distanceSource,
  });

  final String localId;
  final String label;
  final int? latitudeE6;
  final int? longitudeE6;
  final int? distanceFromPrevMeters;
  final RideDistanceSource? distanceSource;

  bool get hasCoordinates => latitudeE6 != null && longitudeE6 != null;

  DraftRideStop copyWith({
    String? label,
    Object? latitudeE6 = _unset,
    Object? longitudeE6 = _unset,
    Object? distanceFromPrevMeters = _unset,
    Object? distanceSource = _unset,
  }) {
    return DraftRideStop(
      localId: localId,
      label: label ?? this.label,
      latitudeE6: identical(latitudeE6, _unset)
          ? this.latitudeE6
          : latitudeE6 as int?,
      longitudeE6: identical(longitudeE6, _unset)
          ? this.longitudeE6
          : longitudeE6 as int?,
      distanceFromPrevMeters: identical(distanceFromPrevMeters, _unset)
          ? this.distanceFromPrevMeters
          : distanceFromPrevMeters as int?,
      distanceSource: identical(distanceSource, _unset)
          ? this.distanceSource
          : distanceSource as RideDistanceSource?,
    );
  }
}

const Object _unset = Object();

/// Derived or edited stop range for one rider across ordered stops `0..N-1`.
@immutable
class DraftRiderSegment {
  const new({
    required this.participantId,
    required this.isFullRide,
    required this.boardStopIndex,
    required this.dropStopIndex,
    this.hasAnyClaim = false,
    this.hasHostAssignedClaim = false,
  });

  final String participantId;
  final bool isFullRide;
  final int boardStopIndex;
  final int dropStopIndex;
  final bool hasAnyClaim;
  final bool hasHostAssignedClaim;

  /// Returns leg positions `[boardStopIndex .. dropStopIndex - 1]` covered.
  Set<int> coveredLegIndices(int totalLegs) {
    if (totalLegs <= 0) {
      return const <int>{};
    }
    if (isFullRide) {
      return <int>{for (var i = 0; i < totalLegs; i++) i};
    }
    final start = boardStopIndex.clamp(0, totalLegs - 1);
    final end = dropStopIndex.clamp(start + 1, totalLegs);
    return <int>{for (var i = start; i < end; i++) i};
  }

  DraftRiderSegment copyWith({
    bool? isFullRide,
    int? boardStopIndex,
    int? dropStopIndex,
    bool? hasAnyClaim,
    bool? hasHostAssignedClaim,
  }) {
    return DraftRiderSegment(
      participantId: participantId,
      isFullRide: isFullRide ?? this.isFullRide,
      boardStopIndex: boardStopIndex ?? this.boardStopIndex,
      dropStopIndex: dropStopIndex ?? this.dropStopIndex,
      hasAnyClaim: hasAnyClaim ?? this.hasAnyClaim,
      hasHostAssignedClaim: hasHostAssignedClaim ?? this.hasHostAssignedClaim,
    );
  }
}

/// Route extra arguments for navigating to `/travel/ride`.
@immutable
class TravelRideRouteArgs {
  const new({
    this.initialSession,
    this.initialVehicleType,
    this.eventId,
    this.eventTitle,
  });

  final SessionModel? initialSession;
  final RideVehicleType? initialVehicleType;
  final String? eventId;
  final String? eventTitle;
}
