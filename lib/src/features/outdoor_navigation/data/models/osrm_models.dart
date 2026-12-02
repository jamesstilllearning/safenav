/// SAFENAV CAVITE - Outdoor Navigation OSRM Models
///
/// Data models for requests to and responses from the OSRM (Open Source
/// Routing Machine) road-routing API. Used to compute real road routes
/// between the user's GPS position and EARIST Cavite Campus.
library;

import 'package:latlong2/latlong.dart';

/// Response from an OSRM route request.
class OsrmRouteResponse {
  const OsrmRouteResponse({
    required this.code,
    required this.message,
    required this.routes,
    required this.waypoints,
  });

  factory OsrmRouteResponse.fromJson(Map<String, dynamic> json) {
    return OsrmRouteResponse(
      code: json['code'] as String? ?? '',
      message: json['message'] as String? ?? '',
      routes: (json['routes'] as List<dynamic>?)
              ?.map((e) => OsrmRoute.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
      waypoints: (json['waypoints'] as List<dynamic>?)
              ?.map((e) => OsrmWaypoint.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'code': code,
      'message': message,
      'routes': routes.map((e) => e.toJson()).toList(),
      'waypoints': waypoints.map((e) => e.toJson()).toList(),
    };
  }

  final String code;
  final String message;
  final List<OsrmRoute> routes;
  final List<OsrmWaypoint> waypoints;

  /// Whether the response indicates a successful route calculation.
  bool get isOk => code == 'Ok';

  /// The best (first) route, if any.
  OsrmRoute? get bestRoute => routes.isNotEmpty ? routes.first : null;
}

/// A single route returned by OSRM.
class OsrmRoute {
  const OsrmRoute({
    required this.geometry,
    required this.distance,
    required this.duration,
    required this.weight,
    required this.weightName,
    required this.legs,
  });

  factory OsrmRoute.fromJson(Map<String, dynamic> json) {
    return OsrmRoute(
      geometry: json['geometry'] as String? ?? '',
      distance: (json['distance'] as num?)?.toDouble() ?? 0.0,
      duration: (json['duration'] as num?)?.toDouble() ?? 0.0,
      weight: (json['weight'] as num?)?.toDouble() ?? 0.0,
      weightName: json['weight_name'] as String? ?? '',
      legs: (json['legs'] as List<dynamic>?)
              ?.map((e) => OsrmLeg.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'geometry': geometry,
      'distance': distance,
      'duration': duration,
      'weight': weight,
      'weight_name': weightName,
      'legs': legs.map((e) => e.toJson()).toList(),
    };
  }

  /// Encoded polyline geometry (Google polyline format) when
  /// `geometries=polyline` is requested.
  final String geometry;

  /// Total route distance in meters.
  final double distance;

  /// Estimated travel duration in seconds.
  final double duration;

  final double weight;
  final String weightName;
  final List<OsrmLeg> legs;
}

/// A leg of an OSRM route (between two waypoints).
class OsrmLeg {
  const OsrmLeg({
    required this.distance,
    required this.duration,
    required this.summary,
    required this.steps,
  });

  factory OsrmLeg.fromJson(Map<String, dynamic> json) {
    return OsrmLeg(
      distance: (json['distance'] as num?)?.toDouble() ?? 0.0,
      duration: (json['duration'] as num?)?.toDouble() ?? 0.0,
      summary: json['summary'] as String? ?? '',
      steps: (json['steps'] as List<dynamic>?)
              ?.map((e) => OsrmStep.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'distance': distance,
      'duration': duration,
      'summary': summary,
      'steps': steps.map((e) => e.toJson()).toList(),
    };
  }

  final double distance;
  final double duration;
  final String summary;
  final List<OsrmStep> steps;
}

/// A step (maneuver) within an OSRM leg.
class OsrmStep {
  const OsrmStep({
    required this.distance,
    required this.duration,
    required this.geometry,
    required this.name,
    required this.maneuver,
  });

  factory OsrmStep.fromJson(Map<String, dynamic> json) {
    return OsrmStep(
      distance: (json['distance'] as num?)?.toDouble() ?? 0.0,
      duration: (json['duration'] as num?)?.toDouble() ?? 0.0,
      geometry: json['geometry'] as String? ?? '',
      name: json['name'] as String? ?? '',
      maneuver: json['maneuver'] != null
          ? OsrmManeuver.fromJson(json['maneuver'] as Map<String, dynamic>)
          : const OsrmManeuver(type: '', modifier: '', location: []),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'distance': distance,
      'duration': duration,
      'geometry': geometry,
      'name': name,
      'maneuver': maneuver.toJson(),
    };
  }

  final double distance;
  final double duration;
  final String geometry;
  final String name;
  final OsrmManeuver maneuver;
}

/// A maneuver (turn instruction) within an OSRM step.
class OsrmManeuver {
  const OsrmManeuver({
    required this.type,
    required this.modifier,
    required this.location,
  });

  factory OsrmManeuver.fromJson(Map<String, dynamic> json) {
    return OsrmManeuver(
      type: json['type'] as String? ?? '',
      modifier: json['modifier'] as String? ?? '',
      location: (json['location'] as List<dynamic>?)
              ?.map((e) => (e as num).toDouble())
              .toList() ??
          [],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'type': type,
      'modifier': modifier,
      'location': location,
    };
  }

  final String type;
  final String modifier;
  final List<double> location; // [lon, lat]
}

/// A snapped waypoint returned by OSRM.
class OsrmWaypoint {
  const OsrmWaypoint({
    required this.distance,
    required this.name,
    required this.location,
  });

  factory OsrmWaypoint.fromJson(Map<String, dynamic> json) {
    return OsrmWaypoint(
      distance: (json['distance'] as num?)?.toDouble() ?? 0.0,
      name: json['name'] as String? ?? '',
      location: (json['location'] as List<dynamic>?)
              ?.map((e) => (e as num).toDouble())
              .toList() ??
          [],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'distance': distance,
      'name': name,
      'location': location,
    };
  }

  final double distance;
  final String name;
  final List<double> location; // [lon, lat]
}

/// Parsed, Dart-native representation of an OSRM route, ready to render on a
/// map and to drive turn-by-turn instructions.
class ParsedRoadRoute {
  const ParsedRoadRoute({
    required this.geometry,
    required this.totalDistanceMeters,
    required this.totalDurationSeconds,
    required this.instructions,
  });

  /// Decoded route geometry as [latitude, longitude] pairs.
  final List<MapEntry<double, double>> geometry;

  /// Total route distance in meters.
  final double totalDistanceMeters;

  /// Estimated travel duration in seconds.
  final double totalDurationSeconds;

  /// Turn-by-turn instructions derived from OSRM steps.
  final List<RoadInstruction> instructions;

  /// Geometry as [LatLng] (latlong2) for map rendering.
  List<LatLng> get latLngs =>
      geometry.map((e) => LatLng(e.key, e.value)).toList();

  /// Distance formatted for display (e.g. "1.2 km" or "450 m").
  String get formattedDistance {
    if (totalDistanceMeters < 1000) {
      return '${totalDistanceMeters.round()} m';
    }
    return '${(totalDistanceMeters / 1000).toStringAsFixed(1)} km';
  }

  /// Duration formatted for display (e.g. "12 mins").
  String get formattedDuration {
    final minutes = (totalDurationSeconds / 60).ceil();
    if (minutes < 60) {
      return '$minutes min';
    }
    final hours = (minutes / 60).floor();
    final remaining = minutes % 60;
    return '$hours h $remaining min';
  }
}

/// A single turn-by-turn instruction on a road route.
class RoadInstruction {
  const RoadInstruction({
    required this.text,
    required this.position,
    required this.distanceToNextMeters,
    required this.type,
    this.roadName,
  });

  /// Human-readable instruction (e.g. "Turn left onto Salawang Road").
  final String text;

  /// Instruction position as [latitude, longitude].
  final MapEntry<double, double> position;

  /// Distance to the next instruction in meters.
  final double distanceToNextMeters;

  /// Instruction type for icon selection.
  final RoadInstructionType type;

  /// Road name, if available.
  final String? roadName;

  LatLng get latLng => LatLng(position.key, position.value);
}

/// Type of road navigation instruction.
enum RoadInstructionType {
  start,
  continueStraight,
  turnLeft,
  turnRight,
  turnSlightLeft,
  turnSlightRight,
  uturn,
  arrive,
  roundabout,
  unknown,
}

/// Request parameters for an OSRM route calculation.
class OsrmRouteRequest {
  const OsrmRouteRequest({
    required this.profile,
    required this.start, // [lon, lat]
    required this.end, // [lon, lat]
    this.overview = 'full',
    this.geometries = 'polyline',
    this.steps = true,
    this.annotations = false,
  });

  final String profile;
  final List<double> start;
  final List<double> end;
  final String overview;
  final String geometries;
  final bool steps;
  final bool annotations;

  /// Build the OSRM API URL path, e.g.
  /// /route/v1/walking/120.9,14.3;121.0,14.35?overview=full&geometries=polyline&steps=true
  String toUrl(String baseUrl) {
    final coords = '${start[0]},${start[1]};${end[0]},${end[1]}';
    final params = <String, String>{
      'overview': overview,
      'geometries': geometries,
      'steps': steps.toString(),
      'annotations': annotations.toString(),
    };
    final query = params.entries
        .map((e) => '${e.key}=${e.value}')
        .join('&');
    return '$baseUrl/route/v1/$profile/$coords?$query';
  }
}
