/// SAFENAV CAVITE - OSRM Routing Service
///
/// Computes real road routes between two geographic points using the OSRM
/// (Open Source Routing Machine) HTTP API. No mock data, no straight-line
/// routes — every route is returned by a live routing engine over OpenStreetMap
/// road data.
///
/// Usage:
///   final service = OsrmRoutingService.instance;
///   final route = await service.calculateRoute(startLonLat, endLonLat);
library;

import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:http/http.dart' as http;

import '../../../../core/constants/app_constants.dart';
import '../models/osrm_models.dart';
import 'polyline_codec.dart';

/// Result of a road route calculation.
class RoadRouteResult {
  const RoadRouteResult._({
    required this.route,
    this.error,
  });

  factory RoadRouteResult.success(ParsedRoadRoute route) =>
      RoadRouteResult._(route: route);

  factory RoadRouteResult.failure(String error) =>
      RoadRouteResult._(route: ParsedRoadRoute(
        geometry: const [],
        totalDistanceMeters: 0,
        totalDurationSeconds: 0,
        instructions: const [],
      ), error: error);

  /// Whether the calculation succeeded.
  bool get isSuccess => error == null;

  final ParsedRoadRoute route;
  final String? error;
}

/// OSRM routing service singleton.
class OsrmRoutingService {
  OsrmRoutingService._();
  static final OsrmRoutingService _instance = OsrmRoutingService._();
  static OsrmRoutingService get instance => _instance;

  final http.Client _httpClient = http.Client();

  /// Base OSRM URL (configurable for tests / self-hosted instances).
  String baseUrl = AppConstants.osrmBaseUrl;

  /// Calculate a road route from start to end.
  ///
  /// [start] and [end] are [longitude, latitude] pairs, matching OSRM's
  /// coordinate ordering.
  Future<RoadRouteResult> calculateRoute({
    required List<double> start,
    required List<double> end,
  }) async {
    if (start.length < 2 || end.length < 2) {
      return RoadRouteResult.failure('Invalid start or end coordinates.');
    }

    final request = OsrmRouteRequest(
      profile: AppConstants.osrmProfile,
      start: start,
      end: end,
      overview: 'full',
      geometries: 'polyline',
      steps: true,
      annotations: false,
    );

    final uri = Uri.parse(request.toUrl(baseUrl));

    // --- Diagnostic logging (Phase 1: route generation investigation) ---
    developer.log(
      'OSRM request: $uri',
      name: 'OsrmRoutingService',
      level: 800,
    );

    try {
      final response = await _httpClient
          .get(uri)
          .timeout(const Duration(seconds: 20));

      developer.log(
        'OSRM response status: ${response.statusCode}',
        name: 'OsrmRoutingService',
        level: 800,
      );

      if (response.statusCode != 200) {
        return RoadRouteResult.failure(
          'Routing service returned status ${response.statusCode}.',
        );
      }

      final responseJson = _decodeJsonSafe(response.body);
      final osrmResponse = OsrmRouteResponse.fromJson(responseJson);

      developer.log(
        'OSRM response code: ${osrmResponse.code}, message: ${osrmResponse.message}, routes: ${osrmResponse.routes.length}',
        name: 'OsrmRoutingService',
        level: 800,
      );

      if (!osrmResponse.isOk || osrmResponse.bestRoute == null) {
        return RoadRouteResult.failure(
          osrmResponse.message.isNotEmpty
              ? osrmResponse.message
              : 'No route found between the given points.',
        );
      }

      final route = _parseRoute(osrmResponse.bestRoute!);

      developer.log(
        'OSRM route parsed: distance=${route.totalDistanceMeters}m, '
        'duration=${route.totalDurationSeconds}s, points=${route.latLngs.length}, '
        'first=${route.latLngs.first}, last=${route.latLngs.last}',
        name: 'OsrmRoutingService',
        level: 800,
      );

      return RoadRouteResult.success(route);
    } on http.ClientException {
      return RoadRouteResult.failure(
        AppConstants.errorOutdoorNetworkUnavailable,
      );
    } on TimeoutException {
      return RoadRouteResult.failure(
        'Routing request timed out. Please check your connection and try again.',
      );
    } catch (e) {
      return RoadRouteResult.failure(
        'Route calculation failed: $e',
      );
    }
  }

  /// Parse an OSRM [OsrmRoute] into a [ParsedRoadRoute], decoding the polyline
  /// geometry and extracting turn-by-turn instructions.
  ParsedRoadRoute _parseRoute(OsrmRoute route) {
    final geometry = decodePolyline(route.geometry);

    final instructions = <RoadInstruction>[];

    // Add a start instruction at the route origin.
    if (geometry.isNotEmpty) {
      instructions.add(
        RoadInstruction(
          text: 'Start navigation',
          position: geometry.first,
          distanceToNextMeters: 0.0,
          type: RoadInstructionType.start,
        ),
      );
    }

    // Walk each leg and its steps to build instructions.
    for (final leg in route.legs) {
      for (final step in leg.steps) {
        final stepGeometry = decodePolyline(step.geometry);
        final stepPosition = stepGeometry.isNotEmpty
            ? stepGeometry.first
            : (geometry.isNotEmpty
                ? geometry.first
                : const MapEntry(0.0, 0.0));

        final instructionText = _formatInstruction(step);
        final type = _mapManeuverToInstructionType(step.maneuver);

        instructions.add(
          RoadInstruction(
            text: instructionText,
            position: stepPosition,
            distanceToNextMeters: step.distance,
            type: type,
            roadName: step.name.isNotEmpty ? step.name : null,
          ),
        );
      }
    }

    // Add an arrival instruction at the destination.
    if (geometry.isNotEmpty) {
      instructions.add(
        RoadInstruction(
          text: 'You have arrived at your destination',
          position: geometry.last,
          distanceToNextMeters: 0.0,
          type: RoadInstructionType.arrive,
        ),
      );
    }

    return ParsedRoadRoute(
      geometry: geometry,
      totalDistanceMeters: route.distance,
      totalDurationSeconds: route.duration,
      instructions: instructions,
    );
  }

  /// Build a human-readable instruction from an OSRM step.
  String _formatInstruction(OsrmStep step) {
    final maneuver = step.maneuver;
    final type = maneuver.type;
    final modifier = maneuver.modifier;
    final roadName = step.name.isNotEmpty ? step.name : '';

    final base = switch (type) {
      'turn' => _turnText(modifier, roadName),
      'new name' =>
          roadName.isNotEmpty ? 'Continue on $roadName' : 'Continue straight',
      'depart' => roadName.isNotEmpty ? 'Head on $roadName' : 'Start navigation',
      'arrive' => 'You have arrived at your destination',
      'merge' => roadName.isNotEmpty ? 'Merge onto $roadName' : 'Merge',
      'roundabout' =>
          roadName.isNotEmpty ? 'Enter roundabout onto $roadName' : 'Enter roundabout',
      'rotary' =>
          roadName.isNotEmpty ? 'Enter rotary onto $roadName' : 'Enter rotary',
      'roundabout turn' =>
          roadName.isNotEmpty ? 'At roundabout, $modifier $roadName' : 'At roundabout',
      'notification' => roadName.isNotEmpty ? roadName : 'Continue',
      _ => roadName.isNotEmpty ? 'Continue on $roadName' : 'Continue straight',
    };

    return base;
  }

  String _turnText(String? modifier, String roadName) {
    final direction = switch (modifier) {
      'left' => 'Turn left',
      'right' => 'Turn right',
      'slight left' => 'Turn slight left',
      'slight right' => 'Turn slight right',
      'uturn' => 'Make a U-turn',
      'straight' => 'Continue straight',
      _ => 'Continue',
    };
    return roadName.isNotEmpty ? '$direction onto $roadName' : direction;
  }

  /// Map an OSRM maneuver type/modifier to a [RoadInstructionType].
  RoadInstructionType _mapManeuverToInstructionType(OsrmManeuver maneuver) {
    final type = maneuver.type;
    final modifier = maneuver.modifier;

    switch (type) {
      case 'depart':
        return RoadInstructionType.start;
      case 'arrive':
        return RoadInstructionType.arrive;
      case 'turn':
        return switch (modifier) {
          'left' => RoadInstructionType.turnLeft,
          'right' => RoadInstructionType.turnRight,
          'slight left' => RoadInstructionType.turnSlightLeft,
          'slight right' => RoadInstructionType.turnSlightRight,
          'uturn' => RoadInstructionType.uturn,
          _ => RoadInstructionType.continueStraight,
        };
      case 'merge':
      case 'roundabout':
      case 'roundabout turn':
      case 'rotary':
        return RoadInstructionType.roundabout;
      case 'new name':
      case 'notification':
      default:
        return RoadInstructionType.continueStraight;
    }
  }

  /// Decode the response body as JSON, tolerating non-JSON (e.g. HTML error
  /// pages) returned by the OSRM demo server under load.
  Map<String, dynamic> _decodeJsonSafe(String body) {
    final trimmed = body.trim();
    if (trimmed.isEmpty || !trimmed.startsWith('{')) {
      final preview = trimmed.length > 100 ? trimmed.substring(0, 100) : trimmed;
      throw FormatException(
        'OSRM returned non-JSON response: $preview',
      );
    }
    return jsonDecode(trimmed) as Map<String, dynamic>;
  }

  void dispose() {
    _httpClient.close();
  }
}
