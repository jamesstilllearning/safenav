/// SAFENAV CAVITE - Stage 3 Destination Management tests.
///
/// Covers destination-to-SVG-node mapping: zone resolution, node lookup,
/// route computation to a destination, and route verification.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:collection/collection.dart';

import 'package:safenav_cavite/src/features/navigation/data/models/navigation_models.dart';
import 'package:safenav_cavite/src/features/navigation/data/services/navigation_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late NavigationService service;

  setUpAll(() async {
    service = NavigationService.instance;
    await service.loadSvgGraph();
  });

  setUp(() {
    // Graph stays loaded across tests in this file.
  });

  // ---------------------------------------------------------------------------
  // Stage 3: floor id conversion
  // ---------------------------------------------------------------------------

  test('svgFloorSuffix converts CampusRoom floor ids to SVG suffixes', () {
    expect(SvgCampusZone.svgFloorSuffix('ground_floor'), 'GF');
    expect(SvgCampusZone.svgFloorSuffix('first_floor'), '1F');
    expect(SvgCampusZone.svgFloorSuffix('second_floor'), '2F');
    expect(SvgCampusZone.svgFloorSuffix('third_floor'), '3F');
    // Unknown values pass through unchanged.
    expect(SvgCampusZone.svgFloorSuffix('unknown'), 'unknown');
  });

  test('zoneId builds building_floor zone identifiers', () {
    expect(SvgCampusZone.zoneId('AB', 'ground_floor'), 'AB_GF');
    expect(SvgCampusZone.zoneId('MB', 'third_floor'), 'MB_3F');
    expect(SvgCampusZone.zoneId('AB', 'first_floor'), 'AB_1F');
  });

  // ---------------------------------------------------------------------------
  // Stage 3: zone resolution for destinations
  // ---------------------------------------------------------------------------

  test('svgZoneForDestination resolves a building destination to its zone', () {
    final dest = NavigationDestination(
      id: 'building_AB',
      name: 'Building AB',
      type: DestinationType.building(),
      coordinates: const LatLng(14.3, 121.0),
      buildingId: 'AB',
      floorId: 'ground_floor',
    );

    final zone = service.svgZoneForDestination(dest);
    expect(zone, isNotNull);
    expect(zone!.id, 'AB_GF');
    expect(zone.buildingId, 'AB');
    expect(zone.floorId, 'AB_GF');
  });

  test('svgZoneForDestination resolves a room destination to its zone', () {
    final dest = NavigationDestination(
      id: 'room_101',
      name: 'Room 101',
      type: DestinationType.room(),
      coordinates: const LatLng(14.3, 121.0),
      buildingId: 'MB',
      floorId: 'second_floor',
      roomId: '101',
      roomName: 'Room 101',
    );

    final zone = service.svgZoneForDestination(dest);
    expect(zone, isNotNull);
    expect(zone!.id, 'MB_2F');
    expect(zone.buildingId, 'MB');
    expect(zone.floorId, 'MB_2F');
  });

  test('svgZoneForDestination returns null for unknown building', () {
    final dest = NavigationDestination(
      id: 'building_XX',
      name: 'Unknown Building',
      type: DestinationType.building(),
      coordinates: const LatLng(14.3, 121.0),
      buildingId: 'XX',
      floorId: 'ground_floor',
    );

    expect(service.svgZoneForDestination(dest), isNull);
  });

  test('svgZoneForDestination returns null for missing buildingId', () {
    final dest = NavigationDestination(
      id: 'dest_no_building',
      name: 'No Building',
      type: DestinationType.location(),
      coordinates: const LatLng(14.3, 121.0),
    );

    expect(service.svgZoneForDestination(dest), isNull);
  });

  test('svgNodesForDestination returns nodes in the destination zone', () {
    final dest = NavigationDestination(
      id: 'building_AB',
      name: 'Building AB',
      type: DestinationType.building(),
      coordinates: const LatLng(14.3, 121.0),
      buildingId: 'AB',
      floorId: 'ground_floor',
    );

    final nodes = service.svgNodesForDestination(dest);
    expect(nodes, isNotEmpty);
    expect(nodes.every((n) => n.buildingId == 'AB' && n.floorId == 'AB_GF'), isTrue);
  });

  test('svgNodesForDestination returns empty for non-routable destination', () {
    final dest = NavigationDestination(
      id: 'dest_no_zone',
      name: 'No Zone',
      type: DestinationType.location(),
      coordinates: const LatLng(14.3, 121.0),
    );

    expect(service.svgNodesForDestination(dest), isEmpty);
  });

  // ---------------------------------------------------------------------------
  // Stage 3: route computation to a destination
  // ---------------------------------------------------------------------------

  test('computeSvgRouteToDestination computes a route to a building zone', () {
    final dest = NavigationDestination(
      id: 'building_MB',
      name: 'Building MB',
      type: DestinationType.building(),
      coordinates: const LatLng(14.3, 121.0),
      buildingId: 'MB',
      floorId: 'third_floor',
    );

    final route = service.computeSvgRouteToDestination(
      startNodeId: 'N020',
      destination: dest,
    );

    expect(route, isNotNull);
    expect(route!.nodeIds.first, 'N020');
    expect(route.totalDistance, greaterThan(0));
    // Every hop must follow a real graph edge.
    for (var i = 0; i < route.nodeIds.length - 1; i++) {
      final a = route.nodeIds[i];
      final b = route.nodeIds[i + 1];
      expect(
        service.svgEdges.any((e) =>
            (e.fromNodeId == a && e.toNodeId == b) ||
            (e.fromNodeId == b && e.toNodeId == a)),
        isTrue,
        reason: '$a and $b must be connected by a graph edge',
      );
    }
  });

  test('computeSvgRouteToDestination returns null for unreachable destination', () {
    // MB_GF is in a different connected component than N020.
    final dest = NavigationDestination(
      id: 'building_MB_gf',
      name: 'Building MB Ground',
      type: DestinationType.building(),
      coordinates: const LatLng(14.3, 121.0),
      buildingId: 'MB',
      floorId: 'ground_floor',
    );

    final route = service.computeSvgRouteToDestination(
      startNodeId: 'N020',
      destination: dest,
    );

    expect(route, isNull);
  });

  test('computeSvgRouteToDestination returns null for non-routable destination', () {
    final dest = NavigationDestination(
      id: 'dest_no_zone',
      name: 'No Zone',
      type: DestinationType.location(),
      coordinates: const LatLng(14.3, 121.0),
    );

    expect(
      service.computeSvgRouteToDestination(
        startNodeId: 'N020',
        destination: dest,
      ),
      isNull,
    );
  });

  // ---------------------------------------------------------------------------
  // Stage 3: route verification for destinations
  // ---------------------------------------------------------------------------

  test('verifyRouteToDestination returns verification for routable destination', () {
    final dest = NavigationDestination(
      id: 'building_MB',
      name: 'Building MB',
      type: DestinationType.building(),
      coordinates: const LatLng(14.3, 121.0),
      buildingId: 'MB',
      floorId: 'third_floor',
    );

    final verification = service.verifyRouteToDestination(
      startNodeId: 'N020',
      destination: dest,
    );

    expect(verification, isNotNull);
    expect(verification!.route, isNotNull);
    // Cross-building routes have unverified building transitions.
    expect(verification.hasUnverifiedBuildingTransitions, isTrue);
    expect(verification.isFullyVerified, isFalse);
  });

  test('verifyRouteToDestination returns null for unreachable destination', () {
    final dest = NavigationDestination(
      id: 'building_MB_gf',
      name: 'Building MB Ground',
      type: DestinationType.building(),
      coordinates: const LatLng(14.3, 121.0),
      buildingId: 'MB',
      floorId: 'ground_floor',
    );

    expect(
      service.verifyRouteToDestination(
        startNodeId: 'N020',
        destination: dest,
      ),
      isNull,
    );
  });

  // ---------------------------------------------------------------------------
  // Stage 4: Floor-aware navigation
  // ---------------------------------------------------------------------------

  test('svgFloorsForBuilding lists floors for a building', () {
    final abFloors = service.svgFloorsForBuilding('AB');
    expect(abFloors, contains('AB_GF'));
    expect(abFloors, contains('AB_2F'));
    expect(abFloors, contains('AB_3F'));

    final mbFloors = service.svgFloorsForBuilding('MB');
    expect(mbFloors, contains('MB_GF'));
    expect(mbFloors, contains('MB_2F'));
    expect(mbFloors, contains('MB_3F'));

    // Unknown building returns empty.
    expect(service.svgFloorsForBuilding('XX'), isEmpty);
  });

  test('svgEdgesOnFloor returns only edges within a floor', () {
    final abGfEdges = service.svgEdgesOnFloor('AB', 'AB_GF');
    expect(abGfEdges, isNotEmpty);
    for (final edge in abGfEdges) {
      final from = service.svgNode(edge.fromNodeId)!;
      final to = service.svgNode(edge.toNodeId)!;
      expect(from.buildingId, 'AB');
      expect(from.floorId, 'AB_GF');
      expect(to.buildingId, 'AB');
      expect(to.floorId, 'AB_GF');
    }

    // Non-existent floor returns empty.
    expect(service.svgEdgesOnFloor('AB', 'XX_F'), isEmpty);
  });

  test('svgEdgeCrossesFloor detects floor transitions', () {
    for (final edge in service.svgEdges) {
      if (service.svgEdgeCrossesFloor(edge)) {
        final from = service.svgNode(edge.fromNodeId)!;
        final to = service.svgNode(edge.toNodeId)!;
        expect(from.floorId, isNot(to.floorId));
      }
    }
  });

  test('svgEdgeCrossesBuilding detects building transitions', () {
    for (final edge in service.svgEdges) {
      if (service.svgEdgeCrossesBuilding(edge)) {
        final from = service.svgNode(edge.fromNodeId)!;
        final to = service.svgNode(edge.toNodeId)!;
        expect(from.buildingId, isNot(to.buildingId));
      }
    }
  });

  test('computeSvgRouteOnFloor restricts routing to a single floor', () {
    // Route within AB_GF should succeed.
    final route = service.computeSvgRouteOnFloor(
      startNodeId: 'N020',
      endNodeId: 'N021',
      buildingId: 'AB',
      floorId: 'AB_GF',
    );
    if (route != null) {
      for (final nodeId in route.nodeIds) {
        final node = service.svgNode(nodeId)!;
        expect(node.buildingId, 'AB');
        expect(node.floorId, 'AB_GF');
      }
      for (final edge in route.edges) {
        expect(service.svgEdgeCrossesFloor(edge), isFalse);
        expect(service.svgEdgeCrossesBuilding(edge), isFalse);
      }
    }

    // Cross-floor: start on AB_GF, end on AB_3F -> null.
    final endNode3f = service.svgNodes.values.firstWhereOrNull(
      (n) => n.buildingId == 'AB' && n.floorId == 'AB_3F',
    );
    if (endNode3f != null) {
      expect(
        service.computeSvgRouteOnFloor(
          startNodeId: 'N020',
          endNodeId: endNode3f.id,
          buildingId: 'AB',
          floorId: 'AB_GF',
        ),
        isNull,
      );
    }
  });

  test('svgFloorTransitions returns floor transitions along a route', () {
    final dest = NavigationDestination(
      id: 'building_MB',
      name: 'Building MB',
      type: DestinationType.building(),
      coordinates: const LatLng(14.3, 121.0),
      buildingId: 'MB',
      floorId: 'third_floor',
    );

    final route = service.computeSvgRouteToDestination(
      startNodeId: 'N020',
      destination: dest,
    );

    if (route != null) {
      final transitions = service.svgFloorTransitions(route);
      for (final t in transitions) {
        expect(t.verified, isFalse);
        expect(t.fromFloor, isNot(t.toFloor));
      }
    }
  });

  test('svgBuildingTransitions returns building transitions along a route', () {
    final dest = NavigationDestination(
      id: 'building_MB',
      name: 'Building MB',
      type: DestinationType.building(),
      coordinates: const LatLng(14.3, 121.0),
      buildingId: 'MB',
      floorId: 'third_floor',
    );

    final route = service.computeSvgRouteToDestination(
      startNodeId: 'N020',
      destination: dest,
    );

    if (route != null) {
      final transitions = service.svgBuildingTransitions(route);
      for (final t in transitions) {
        expect(t.verified, isFalse);
        expect(t.fromBuilding, isNot(t.toBuilding));
      }
    }
  });
}
