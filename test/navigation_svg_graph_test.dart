/// SAFENAV CAVITE - SVG campus graph tests.
///
/// Covers loading the bundled campus navigation graph
/// (`assets/maps/navigation/navigation_graph.json`) and Dijkstra routing over
/// its actual edge distances.
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:safenav_cavite/src/features/navigation/data/services/navigation_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late NavigationService service;

  setUp(() {
    service = NavigationService.instance;
    service.clearGraph();
    service.clearSvgGraph();
  });

  test('loads the campus navigation graph from the bundled JSON', () async {
    await service.loadSvgGraph();

    expect(service.isSvgGraphBuilt, isTrue);
    expect(service.svgNodes.length, 164);
    expect(service.svgEdges.length, 178);
    expect(service.svgNode('N001'), isNotNull);
    expect(service.svgNode('N164'), isNotNull);
  });

  test('derives destination zones from actual graph node data', () async {
    await service.loadSvgGraph();

    final zones = service.svgZones;
    expect(
      zones.map((z) => z.id).toSet(),
      equals({'AB_3F', 'AB_2F', 'AB_GF', 'MB_3F', 'MB_2F', 'MB_GF'}),
    );
    expect(zones.every((z) => z.nodeCount > 0), isTrue);
    expect(
      zones.firstWhere((z) => z.id == 'AB_3F').displayName,
      'Building AB · Floor 3',
    );
    expect(
      zones.firstWhere((z) => z.id == 'MB_GF').displayName,
      'Building MB · Floor Ground',
    );
  });

  test('computes a connected path between two graph nodes', () async {
    await service.loadSvgGraph();

    final route = service.computeSvgRoute(startNodeId: 'N001', endNodeId: 'N006');

    expect(route, isNotNull);
    expect(route!.nodeIds.first, 'N001');
    expect(route.nodeIds.last, 'N006');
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
    expect(route.totalDistance, greaterThan(0));
  });

  test('returns no route for a disconnected destination node', () async {
    await service.loadSvgGraph();

    // N089 is listed as disconnected in graph_validation_report.json.
    final route = service.computeSvgRoute(startNodeId: 'N001', endNodeId: 'N089');

    expect(route, isNull);
  });

  test('computes a route to the nearest node of a destination zone', () async {
    await service.loadSvgGraph();

    // N020 (Building AB, ground floor) connects through the pathway network
    // to Building MB, 3rd floor (cross-building edge N067 -> N085).
    final route = service.computeSvgRouteToZone(
      startNodeId: 'N020',
      buildingId: 'MB',
      floorId: 'MB_3F',
    );

    expect(route, isNotNull);
    final endNode = service.svgNode(route!.nodeIds.last);
    expect(endNode, isNotNull);
    expect(endNode!.buildingId, 'MB');
    expect(endNode.floorId, 'MB_3F');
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

  test('returns no route to a zone in a disconnected graph component', () async {
    await service.loadSvgGraph();

    // MB_GF is in a different connected component than N020.
    final route = service.computeSvgRouteToZone(
      startNodeId: 'N020',
      buildingId: 'MB',
      floorId: 'MB_GF',
    );

    expect(route, isNull);
  });

  test('rejects unknown nodes without inventing a route', () async {
    await service.loadSvgGraph();

    expect(
      service.computeSvgRoute(startNodeId: 'UNKNOWN', endNodeId: 'N001'),
      isNull,
    );
    expect(
      service.computeSvgRoute(startNodeId: 'N001', endNodeId: 'UNKNOWN'),
      isNull,
    );
  });

  test('route from a node to itself is a zero-distance route', () async {
    await service.loadSvgGraph();

    final route = service.computeSvgRoute(startNodeId: 'N054', endNodeId: 'N054');

    expect(route, isNotNull);
    expect(route!.nodeIds, equals(['N054']));
    expect(route.totalDistance, 0.0);
  });

  // ---------------------------------------------------------------------------
  // Stage 2: graph metadata (edge types, node verification status)
  // ---------------------------------------------------------------------------

  test('edges carry a type loaded from the graph data', () async {
    await service.loadSvgGraph();

    final types = service.svgEdges.map((e) => e.type).toSet();
    expect(types, isNotEmpty);
    expect(types, containsAll({'corridor_segment', 'straight', 'curved'}));
  });

  test('edge type is available on a specific known edge', () async {
    await service.loadSvgGraph();

    final e001 = service.svgEdges.firstWhere((e) => e.id == 'E001');
    expect(e001.type, 'corridor_segment');

    final e105 = service.svgEdges.firstWhere((e) => e.id == 'E105');
    expect(e105.type, 'curved');
  });

  test('all node building/floor assignments are marked unverified', () async {
    await service.loadSvgGraph();

    // No building/floor assignment is confirmed against campus plan evidence yet.
    expect(
      service.svgNodes.values.every((n) => n.verified == false),
      isTrue,
      reason: 'All assignments are provisional (spatial heuristic, no SVG text).',
    );
  });

  // ---------------------------------------------------------------------------
  // Stage 2: connectivity analysis
  // ---------------------------------------------------------------------------

  test('connectivity analysis reports the six disconnected nodes', () async {
    await service.loadSvgGraph();

    final connectivity = service.svgGraphConnectivity();

    expect(connectivity.totalNodes, 164);
    expect(connectivity.totalEdges, 178);
    expect(
      connectivity.disconnectedNodeIds,
      equals(['N089', 'N092', 'N125', 'N132', 'N163', 'N164']),
    );
    expect(connectivity.disconnectedNodeCount, 6);
    expect(connectivity.isFullyConnected, isFalse);
  });

  test('disconnected node check returns true for isolated nodes', () async {
    await service.loadSvgGraph();

    expect(service.svgNodeIsDisconnected('N089'), isTrue);
    expect(service.svgNodeIsDisconnected('N164'), isTrue);
    expect(service.svgNodeIsDisconnected('N001'), isFalse);
    expect(service.svgNodeIsDisconnected('N020'), isFalse);
  });

  test('connected components partition all connected nodes', () async {
    await service.loadSvgGraph();

    final connectivity = service.svgGraphConnectivity();

    // Every non-disconnected node belongs to exactly one component.
    final connectedNodeIds = service.svgNodes.keys
        .where((id) => !connectivity.disconnectedNodeIds.contains(id))
        .toList();
    final assigned = connectivity.nodeComponentId.keys.toList();
    expect(assigned.toSet(), equals(connectedNodeIds.toSet()));

    // Component sizes sum to the connected node count.
    final totalInComponents =
        connectivity.connectedComponents.fold<int>(0, (sum, c) => sum + c.length);
    expect(totalInComponents, connectedNodeIds.length);
  });

  // ---------------------------------------------------------------------------
  // Stage 2: route verification
  // ---------------------------------------------------------------------------

  test('route verification flags cross-floor transitions as unverified', () async {
    await service.loadSvgGraph();

    // N001 (AB_3F) to N020 (AB_GF): route crosses floors via edges E007/E012 etc.
    final route = service.computeSvgRoute(startNodeId: 'N001', endNodeId: 'N020');
    expect(route, isNotNull);

    final verification = service.verifySvgRoute(route!);
    expect(verification.hasUnverifiedFloorTransitions, isTrue);
    expect(verification.isFullyVerified, isFalse);
    // Every node on the route has an unverified building/floor assignment.
    expect(verification.unverifiedNodeIds, isNotEmpty);
  });

  test('route verification flags cross-building transitions as unverified', () async {
    await service.loadSvgGraph();

    // N020 (AB_GF) to N085 (MB_3F): route crosses buildings via cross-building edge.
    final route = service.computeSvgRoute(startNodeId: 'N020', endNodeId: 'N085');
    expect(route, isNotNull);

    final verification = service.verifySvgRoute(route!);
    expect(verification.hasUnverifiedBuildingTransitions, isTrue);
    expect(verification.isFullyVerified, isFalse);
  });

  test('route verification summary is non-empty for unverified routes', () async {
    await service.loadSvgGraph();

    final route = service.computeSvgRoute(startNodeId: 'N020', endNodeId: 'N085');
    expect(route, isNotNull);

    final verification = service.verifySvgRoute(route!);
    final summary = service.svgRouteVerificationSummary(verification);
    expect(summary, isNotEmpty);
    expect(summary, contains('unverified'));
  });

  test('same-floor same-building route still has unverified node assignments', () async {
    await service.loadSvgGraph();

    // N001 to N006 are both AB_3F; no floor/building crossing, but every node
    // assignment is still unverified, so the route is not fully verified.
    final route = service.computeSvgRoute(startNodeId: 'N001', endNodeId: 'N006');
    expect(route, isNotNull);

    final verification = service.verifySvgRoute(route!);
    expect(verification.hasUnverifiedFloorTransitions, isFalse);
    expect(verification.hasUnverifiedBuildingTransitions, isFalse);
    expect(verification.isFullyVerified, isFalse);
    expect(verification.unverifiedNodeIds, isNotEmpty);
  });

  test('route to a disconnected node yields null and verification is not applied', () async {
    await service.loadSvgGraph();

    final route = service.computeSvgRoute(startNodeId: 'N001', endNodeId: 'N089');
    expect(route, isNull);
  });
}
