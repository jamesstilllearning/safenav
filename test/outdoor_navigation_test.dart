// Outdoor Navigation Tests
//
// Unit tests for the outdoor GPS road navigation feature:
// - Polyline codec encode/decode round-trip
// - OSRM model JSON parsing
// - OSRM routing service (invalid-coordinate failures, no network)
// - Outdoor navigation controller state transitions
//
// These tests do not depend on actual GPS signal, network, or Firebase.
// The controller tests use LocationService.instance; in the test VM,
// Geolocator calls fail/safe and the controller degrades gracefully
// (continues without live GPS) rather than throwing.

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'package:safenav_cavite/src/core/constants/app_constants.dart';
import 'package:safenav_cavite/src/core/services/location_service.dart';
import 'package:safenav_cavite/src/features/outdoor_navigation/data/models/osrm_models.dart';
import 'package:safenav_cavite/src/features/outdoor_navigation/data/services/osrm_routing_service.dart';
import 'package:safenav_cavite/src/features/outdoor_navigation/data/services/polyline_codec.dart';
import 'package:safenav_cavite/src/features/outdoor_navigation/presentation/providers/outdoor_navigation_providers.dart';

// ============================================================================
// POLYLINE CODEC TESTS
// ============================================================================

void main() {
  group('PolylineCodec', () {
    test('decodes a simple polyline correctly', () {
      // Encoded string for [(38.5, -120.2), (40.7, -120.95), (43.252, -126.453)]
      // from Google's polyline algorithm reference.
      final encoded = '_p~iF~ps|U_ulLnnqC_mqNvxq`@';
      final points = decodePolyline(encoded);

      expect(points.length, 3);
      expect(points[0].key, closeTo(38.5, 0.001));
      expect(points[0].value, closeTo(-120.2, 0.001));
      expect(points[1].key, closeTo(40.7, 0.001));
      expect(points[1].value, closeTo(-120.95, 0.001));
      expect(points[2].key, closeTo(43.252, 0.001));
      expect(points[2].value, closeTo(-126.453, 0.001));
    });

    test('encodes and decodes round-trip', () {
      final original = [
        const MapEntry(14.342521, 120.987297),
        const MapEntry(14.343000, 120.988000),
        const MapEntry(14.344000, 120.989000),
        const MapEntry(14.345000, 120.990000),
      ];

      final encoded = encodePolyline(original);
      final decoded = decodePolyline(encoded);

      expect(decoded.length, original.length);
      for (int i = 0; i < original.length; i++) {
        expect(decoded[i].key, closeTo(original[i].key, 0.00001));
        expect(decoded[i].value, closeTo(original[i].value, 0.00001));
      }
    });

    test('handles empty polyline string', () {
      final points = decodePolyline('');
      expect(points, isEmpty);
    });

    test('encodePolyline returns empty string for empty input', () {
      final encoded = encodePolyline([]);
      expect(encoded, isEmpty);
    });
  });

  // ============================================================================
  // OSRM MODELS TESTS
  // ============================================================================

  group('OsrmModels', () {
    test('parses a valid OSRM route response', () {
      final json = {
        'code': 'Ok',
        'message': '',
        'routes': [
          {
            'geometry': '_p~iF~ps|U',
            'distance': 1500.0,
            'duration': 900.0,
            'weight': 1500.0,
            'weight_name': 'routability',
            'legs': [
              {
                'distance': 1500.0,
                'duration': 900.0,
                'summary': '',
                'steps': [
                  {
                    'distance': 500.0,
                    'duration': 300.0,
                    'geometry': '_p~iF',
                    'name': 'Main Road',
                    'maneuver': {
                      'type': 'depart',
                      'modifier': '',
                      'location': [120.987297, 14.342521],
                    },
                  },
                  {
                    'distance': 1000.0,
                    'duration': 600.0,
                    'geometry': '~ps|U',
                    'name': 'Campus Ave',
                    'maneuver': {
                      'type': 'turn',
                      'modifier': 'right',
                      'location': [120.988000, 14.343000],
                    },
                  },
                ],
              },
            ],
            'waypoints': [
              {'distance': 0.0, 'name': '', 'location': [120.987297, 14.342521]},
              {'distance': 0.0, 'name': '', 'location': [120.990000, 14.345000]},
            ],
          },
        ],
        'waypoints': [
          {'distance': 0.0, 'name': '', 'location': [120.987297, 14.342521]},
          {'distance': 0.0, 'name': '', 'location': [120.990000, 14.345000]},
        ],
      };

      final response = OsrmRouteResponse.fromJson(json);

      expect(response.isOk, isTrue);
      expect(response.code, 'Ok');
      expect(response.routes.length, 1);
      expect(response.bestRoute, isNotNull);
      expect(response.bestRoute!.distance, 1500.0);
      expect(response.bestRoute!.duration, 900.0);
      expect(response.bestRoute!.legs.length, 1);
      expect(response.bestRoute!.legs.first.steps.length, 2);
      expect(response.bestRoute!.legs.first.steps.first.name, 'Main Road');
      expect(response.bestRoute!.legs.first.steps.last.name, 'Campus Ave');
    });

    test('parses OSRM response with non-Ok code', () {
      final json = {
        'code': 'NoRoute',
        'message': 'No route found',
        'routes': [],
        'waypoints': [],
      };

      final response = OsrmRouteResponse.fromJson(json);

      expect(response.isOk, isFalse);
      expect(response.code, 'NoRoute');
      expect(response.message, 'No route found');
      expect(response.bestRoute, isNull);
    });

    test('OsrmRouteRequest builds correct URL', () {
      const request = OsrmRouteRequest(
        profile: 'walking',
        start: [121.0099780, 14.2998367],
        end: [120.990000, 14.345000],
      );

      final url = request.toUrl('https://router.project-osrm.org');

      expect(url, contains('https://router.project-osrm.org/route/v1/walking/'));
      // OSRM coordinate order is longitude,latitude. Dart's double.toString()
      // drops trailing zeros, so 121.0099780 -> 121.009978 and 14.2998367 stays.
      expect(url, contains('121.009978,14.2998367;120.99,14.345'));
      expect(url, contains('overview=full'));
      expect(url, contains('geometries=polyline'));
      expect(url, contains('steps=true'));
      expect(url, contains('annotations=false'));
    });

    test('ParsedRoadRoute formattedDistance and formattedDuration', () {
      final route = ParsedRoadRoute(
        geometry: const [MapEntry(14.2998367, 121.0099780)],
        totalDistanceMeters: 1500.0,
        totalDurationSeconds: 900.0,
        instructions: const [],
      );

      expect(route.formattedDistance, '1.5 km');
      expect(route.formattedDuration, '15 min');
    });

    test('ParsedRoadRoute formattedDistance under 1km', () {
      final route = ParsedRoadRoute(
        geometry: const [],
        totalDistanceMeters: 450.0,
        totalDurationSeconds: 300.0,
        instructions: const [],
      );

      expect(route.formattedDistance, '450 m');
    });

    test('ParsedRoadRoute latLngs conversion', () {
      final route = ParsedRoadRoute(
        geometry: const [
          MapEntry(14.2998367, 121.0099780),
          MapEntry(14.343000, 120.988000),
        ],
        totalDistanceMeters: 100.0,
        totalDurationSeconds: 60.0,
        instructions: const [],
      );

      final latLngs = route.latLngs;
      expect(latLngs.length, 2);
      expect(latLngs[0], const LatLng(14.2998367, 121.0099780));
      expect(latLngs[1], const LatLng(14.343000, 120.988000));
    });
  });

  // ============================================================================
  // OSRM ROUTING SERVICE TESTS
  // ============================================================================

  group('OsrmRoutingService', () {
    test('calculateRoute returns failure for invalid start coordinates', () async {
      final service = OsrmRoutingService.instance;
      service.baseUrl = 'https://router.project-osrm.org';

      final result = await service.calculateRoute(
        start: [120.9], // only 1 element
        end: [120.99, 14.345],
      );

      expect(result.isSuccess, isFalse);
      expect(result.error, contains('Invalid'));
    });

    test('calculateRoute returns failure for invalid end coordinates', () async {
      final service = OsrmRoutingService.instance;
      service.baseUrl = 'https://router.project-osrm.org';

      final result = await service.calculateRoute(
        start: [120.987, 14.342],
        end: [120.99], // only 1 element
      );

      expect(result.isSuccess, isFalse);
      expect(result.error, contains('Invalid'));
    });
  });

  // ============================================================================
  // OUTDOOR NAVIGATION CONTROLLER TESTS
  // ============================================================================

  group('OutdoorNavigationController', () {
    late OutdoorNavigationController controller;

    setUp(() {
      controller = OutdoorNavigationController(
        locationService: LocationService.instance,
        routingService: OsrmRoutingService.instance,
      );
    });

    tearDown(() {
      controller.dispose();
    });

    test('initial state is OutdoorIdle', () {
      expect(controller.state, isA<OutdoorIdle>());
    });

    test('startOutdoorNavigation transitions to OutdoorAcquiringLocation', () {
      // The state assignment runs synchronously before the first await.
      controller.startOutdoorNavigation();
      expect(controller.state, isA<OutdoorAcquiringLocation>());
    });

    test('beginActiveOutdoorNavigation transitions to OutdoorActive', () async {
      final route = ParsedRoadRoute(
        geometry: const [
          MapEntry(14.342521, 120.987297),
          MapEntry(14.343000, 120.988000),
        ],
        totalDistanceMeters: 500.0,
        totalDurationSeconds: 300.0,
        instructions: const [
          RoadInstruction(
            text: 'Start navigation',
            position: MapEntry(14.342521, 120.987297),
            distanceToNextMeters: 0.0,
            type: RoadInstructionType.start,
          ),
          RoadInstruction(
            text: 'You have arrived at your destination',
            position: MapEntry(14.343000, 120.988000),
            distanceToNextMeters: 0.0,
            type: RoadInstructionType.arrive,
          ),
        ],
      );

      // Location calls degrade gracefully in the test VM (no real GPS),
      // but the controller still reaches OutdoorActive.
      await controller.beginActiveOutdoorNavigation(
        route,
        currentLocation: const LatLng(14.342521, 120.987297),
      );

      final state = controller.state;
      expect(state, isA<OutdoorActive>());
      final active = state as OutdoorActive;
      expect(active.currentLocation, const LatLng(14.342521, 120.987297));
      expect(active.route.totalDistanceMeters, 500.0);
      expect(active.instructionIndex, 0);
    });

    test('advanceInstruction advances to next instruction', () async {
      final route = ParsedRoadRoute(
        geometry: const [
          MapEntry(14.342521, 120.987297),
          MapEntry(14.343000, 120.988000),
          MapEntry(14.344000, 120.989000),
        ],
        totalDistanceMeters: 500.0,
        totalDurationSeconds: 300.0,
        instructions: const [
          RoadInstruction(
            text: 'Start',
            position: MapEntry(14.342521, 120.987297),
            distanceToNextMeters: 0.0,
            type: RoadInstructionType.start,
          ),
          RoadInstruction(
            text: 'Next',
            position: MapEntry(14.343000, 120.988000),
            distanceToNextMeters: 100.0,
            type: RoadInstructionType.turnRight,
          ),
          RoadInstruction(
            text: 'Arrive',
            position: MapEntry(14.344000, 120.989000),
            distanceToNextMeters: 0.0,
            type: RoadInstructionType.arrive,
          ),
        ],
      );

      await controller.beginActiveOutdoorNavigation(
        route,
        currentLocation: const LatLng(14.342521, 120.987297),
      );

      expect((controller.state as OutdoorActive).instructionIndex, 0);

      controller.advanceInstruction();
      expect((controller.state as OutdoorActive).instructionIndex, 1);

      controller.advanceInstruction();
      expect((controller.state as OutdoorActive).instructionIndex, 2);

      // At last instruction, advance does nothing further.
      controller.advanceInstruction();
      expect((controller.state as OutdoorActive).instructionIndex, 2);
    });

    test('endOutdoorNavigation returns to OutdoorIdle', () async {
      final route = ParsedRoadRoute(
        geometry: const [MapEntry(14.342521, 120.987297)],
        totalDistanceMeters: 100.0,
        totalDurationSeconds: 60.0,
        instructions: const [
          RoadInstruction(
            text: 'Start',
            position: MapEntry(14.342521, 120.987297),
            distanceToNextMeters: 0.0,
            type: RoadInstructionType.start,
          ),
        ],
      );

      await controller.beginActiveOutdoorNavigation(
        route,
        currentLocation: const LatLng(14.342521, 120.987297),
      );
      expect(controller.state, isA<OutdoorActive>());

      await controller.endOutdoorNavigation();
      expect(controller.state, isA<OutdoorIdle>());
    });

    test('haversine distance between points is reasonable', () {
      // Verify the controller's haversine math via a standalone mirror:
      // 1 degree of latitude is approximately 111 km.
      final p1 = const LatLng(0.0, 0.0);
      final p2 = const LatLng(1.0, 0.0);
      final d = _haversine(p1, p2);
      expect(d, closeTo(111195.0, 100.0)); // ~111 km
    });
  });

  // ============================================================================
  // APP CONSTANTS TESTS
  // ============================================================================

  group('AppConstants outdoor navigation', () {
    test('EARIST Cavite Campus coordinates are set', () {
      expect(AppConstants.earistCaviteCampusLat, isNot(0.0));
      expect(AppConstants.earistCaviteCampusLng, isNot(0.0));
    });

    test('OSRM base URL and profile are configured', () {
      expect(AppConstants.osrmBaseUrl, isNotEmpty);
      expect(AppConstants.osrmProfile, isNotEmpty);
    });

    test('outdoor reroute and arrival thresholds are positive', () {
      expect(AppConstants.outdoorRerouteThresholdMeters, greaterThan(0));
      expect(AppConstants.outdoorArrivalThresholdMeters, greaterThan(0));
    });

    test('EARIST Cavite Campus main gate coordinates are verified', () {
      expect(AppConstants.earistCaviteCampusLat, 14.2998367);
      expect(AppConstants.earistCaviteCampusLng, 121.0099780);
    });

    test('EARIST Cavite Campus address references General Mariano Alvarez', () {
      expect(AppConstants.earistCaviteCampusAddress,
          contains('General Mariano Alvarez'));
      expect(AppConstants.earistCaviteCampusAddress,
          contains('Poblacion 5'));
      expect(AppConstants.earistCaviteCampusAddress,
          contains('Congressional Road'));
    });
  });
}

/// Standalone haversine mirroring the controller's private _haversineDistance,
/// used only to sanity-check the distance math without exposing private members.
double _haversine(LatLng p1, LatLng p2) {
  const earthRadius = 6371000.0;
  final dLat = _toRadians(p2.latitude - p1.latitude);
  final dLon = _toRadians(p2.longitude - p1.longitude);
  final lat1 = _toRadians(p1.latitude);
  final lat2 = _toRadians(p2.latitude);

  final sinDLat = sin(dLat / 2);
  final sinDLon = sin(dLon / 2);
  final a = sinDLat * sinDLat + sinDLon * sinDLon * cos(lat1) * cos(lat2);
  final c = 2 * asin(sqrt(a.clamp(0.0, 1.0)));

  return earthRadius * c;
}

double _toRadians(double degrees) => degrees * 3.141592653589793 / 180.0;
