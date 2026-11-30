/// SAFENAV CAVITE - Stage 5 Emergency Evacuation tests.
///
/// Covers designated evacuation destinations, safe-route computation over the
/// SVG campus navigation graph, and unreachable handling. No graph nodes,
/// edges, or connections are fabricated; reachability is determined by actual
/// graph connectivity.
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:safenav_cavite/src/features/emergency/data/models/evacuation_destination.dart';
import 'package:safenav_cavite/src/features/emergency/data/services/evacuation_route_service.dart';
import 'package:safenav_cavite/src/features/navigation/data/services/navigation_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late NavigationService service;
  late EvacuationRouteService evacuationService;

  setUpAll(() async {
    service = NavigationService.instance;
    await service.loadSvgGraph();
    evacuationService = EvacuationRouteService(service);
  });

  setUp(() {
    // Graph stays loaded across tests in this file.
  });

  // ---------------------------------------------------------------------------
  // Designated destinations
  // ---------------------------------------------------------------------------

  test('kDesignatedEvacuationDestinations references real graph zones', () {
    expect(kDesignatedEvacuationDestinations, isNotEmpty);

    for (final dest in kDesignatedEvacuationDestinations) {
      final zone = service.svgZoneForDestination(dest.toNavigationDestination());
      expect(
        zone,
        isNotNull,
        reason: 'Destination "${dest.name}" zone "${dest.zoneId}" must exist in the graph.',
      );
      expect(
        zone!.id,
        dest.zoneId,
        reason: 'Resolved zone must match the designated zone id.',
      );
    }
  });

  test('destination zoneId parses building and floor suffix', () {
    final ab = kDesignatedEvacuationDestinations.firstWhere(
      (d) => d.id == 'ab_ground',
    );
    expect(ab.buildingId, 'AB');
    expect(ab.svgFloorSuffix, 'GF');

    final mb = kDesignatedEvacuationDestinations.firstWhere(
      (d) => d.id == 'mb_ground',
    );
    expect(mb.buildingId, 'MB');
    expect(mb.svgFloorSuffix, 'GF');
  });

  // ---------------------------------------------------------------------------
  // Safe-route calculation (reachable destination)
  // ---------------------------------------------------------------------------

  test('computeEvacuationRoute reaches a connected designated destination', () {
    final dest = kDesignatedEvacuationDestinations.firstWhere(
      (d) => d.id == 'ab_ground',
    );

    final result = evacuationService.computeEvacuationRoute(
      startNodeId: 'N020',
      destination: dest,
    );

    expect(result.isReachable, isTrue);
    expect(result.route, isNotNull);
    expect(result.unreachableReason, isNull);
    expect(result.route!.nodeIds.first, 'N020');
    expect(result.route!.totalDistance, greaterThanOrEqualTo(0));
    // Every hop must follow a real graph edge.
    for (var i = 0; i < result.route!.nodeIds.length - 1; i++) {
      final a = result.route!.nodeIds[i];
      final b = result.route!.nodeIds[i + 1];
      expect(
        service.svgEdges.any((e) =>
            (e.fromNodeId == a && e.toNodeId == b) ||
            (e.fromNodeId == b && e.toNodeId == a)),
        isTrue,
        reason: '$a and $b must be connected by a graph edge',
      );
    }
    // The route ends inside the designated zone.
    final endNode = service.svgNode(result.route!.nodeIds.last);
    expect(endNode, isNotNull);
    expect(endNode!.floorId, 'AB_GF');
  });

  test('distanceText formats metres and kilometres', () {
    final dest = kDesignatedEvacuationDestinations.firstWhere(
      (d) => d.id == 'ab_ground',
    );

    final result = evacuationService.computeEvacuationRoute(
      startNodeId: 'N020',
      destination: dest,
    );

    expect(result.distanceText, isNot(equals('—')));
    expect(result.distanceText, contains('m'));
  });

  // ---------------------------------------------------------------------------
  // Unreachable handling (disconnected graph component)
  // ---------------------------------------------------------------------------

  test('computeEvacuationRoute reports unreachable for a disconnected zone', () {
    // MB_GF is in a different connected component than N020 (verified in the
    // graph connectivity analysis, Stage 2).
    final dest = kDesignatedEvacuationDestinations.firstWhere(
      (d) => d.id == 'mb_ground',
    );

    final result = evacuationService.computeEvacuationRoute(
      startNodeId: 'N020',
      destination: dest,
    );

    expect(result.isReachable, isFalse);
    expect(result.route, isNull);
    expect(result.verification, isNull);
    expect(result.unreachableReason, isNotNull);
    expect(result.unreachableReason, contains('No connected pathway'));
    expect(result.distanceText, equals('—'));
  });

  test('computeEvacuationRoute reports unreachable for an unknown start node', () {
    final dest = kDesignatedEvacuationDestinations.firstWhere(
      (d) => d.id == 'ab_ground',
    );

    final result = evacuationService.computeEvacuationRoute(
      startNodeId: 'UNKNOWN',
      destination: dest,
    );

    expect(result.isReachable, isFalse);
    expect(result.route, isNull);
    expect(result.unreachableReason, isNotNull);
  });

  // ---------------------------------------------------------------------------
  // Route verification (unverified transitions surfaced, not hidden)
  // ---------------------------------------------------------------------------

  test('verification flags unverified node assignments on a reachable route', () {
    final dest = kDesignatedEvacuationDestinations.firstWhere(
      (d) => d.id == 'ab_ground',
    );

    final result = evacuationService.computeEvacuationRoute(
      startNodeId: 'N020',
      destination: dest,
    );

    expect(result.isReachable, isTrue);
    expect(result.verification, isNotNull);
    // All graph node building/floor assignments are provisional (unverified).
    expect(result.verification!.unverifiedNodeIds, isNotEmpty);
  });

  test('verification reports whether transitions are unverified', () {
    final dest = kDesignatedEvacuationDestinations.firstWhere(
      (d) => d.id == 'ab_ground',
    );

    final result = evacuationService.computeEvacuationRoute(
      startNodeId: 'N020',
      destination: dest,
    );

    expect(result.isReachable, true);
    final verification = result.verification!;
    // All graph node building/floor assignments are provisional (unverified),
    // so the route is never fully verified even when it has no cross-floor or
    // cross-building edges (e.g. when the start node is already in the target zone).
    expect(verification.isFullyVerified, isFalse);
    expect(verification.unverifiedNodeIds, isNotEmpty);
    // If the route does cross floors or buildings, those transitions are flagged
    // as unverified rather than hidden. A trivial single-node route has no edges.
    expect(
      verification.hasUnverifiedFloorTransitions ||
          verification.hasUnverifiedBuildingTransitions ||
          result.route!.nodeIds.length == 1,
      isTrue,
      reason: 'Either the route has no edges (trivial single-node route) or '
          'any floor/building transitions are flagged as unverified.',
    );
  });
}
