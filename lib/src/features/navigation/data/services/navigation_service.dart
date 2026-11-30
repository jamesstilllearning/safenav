/// SAFENAV CAVITE - Navigation Service
///
/// Provides routing and navigation capabilities using campus pathways as a graph.
/// Implements Dijkstra's algorithm for shortest path computation.
library;

import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';
import 'package:collection/collection.dart';

import '../models/navigation_models.dart';
import '../../../map/data/models/campus_pathway.dart';
import '../../../map/data/models/campus_building.dart';

/// A node in the navigation graph (intersection or point of interest)
class NavNode {
  final String id;
  final LatLng position;
  final List<NavEdge> edges;
  final String? name;
  final String? buildingId;

  NavNode({
    required this.id,
    required this.position,
    required this.edges,
    this.name,
    this.buildingId,
  });
}

/// An edge in the navigation graph (pathway segment)
class NavEdge {
  final String targetNodeId;
  final double distance;
  final String pathwayId;
  final PathwayCategory category;
  final List<LatLng> geometry; // Full geometry for route display

  NavEdge({
    required this.targetNodeId,
    required this.distance,
    required this.pathwayId,
    required this.category,
    required this.geometry,
  });
}

/// Result of a navigation query
class NavigationResult {
  final List<NavNode> path;
  final double totalDistance;
  final Duration estimatedDuration;
  final List<NavigationInstruction> instructions;
  final List<LatLng> routeGeometry;

  NavigationResult({
    required this.path,
    required this.totalDistance,
    required this.estimatedDuration,
    required this.instructions,
    required this.routeGeometry,
  });

  bool get hasRoute => path.isNotEmpty;
}

/// Turn-by-turn navigation instruction
class NavigationInstruction {
  final String instruction;
  final LatLng position;
  final double distanceToNext;
  final InstructionType type;
  final String? roadName;

  NavigationInstruction({
    required this.instruction,
    required this.position,
    required this.distanceToNext,
    required this.type,
    this.roadName,
  });
}

enum InstructionType {
  start,
  continueStraight,
  turnLeft,
  turnRight,
  turnSlightLeft,
  turnSlightRight,
  uturn,
  arrive,
  enterBuilding,
  exitBuilding,
  // Indoor navigation instruction types
  enterFloor,
  exitFloor,
  useElevator,
  useStairs,
}

/// Navigation service for computing routes on campus
class NavigationService {
  NavigationService._();

  static final NavigationService _instance = NavigationService._();
  static NavigationService get instance => _instance;

  final Map<String, NavNode> _nodes = {};
  bool _graphBuilt = false;

  /// Build the navigation graph from campus pathways
  void buildGraph(List<CampusPathway> pathways, List<CampusBuilding> buildings) {
    if (_graphBuilt) return;

    _nodes.clear();

    // Create nodes from pathway endpoints and intersections
    final Map<String, NavNode> nodeMap = {};
    final Map<String, List<LatLng>> pathwayGeometries = {};

    // First pass: collect all unique points from pathways
    final Map<String, LatLng> pointIdToLatLng = {};

    for (final pathway in pathways) {
      if (pathway.coordinates.length < 2) continue;

      pathwayGeometries[pathway.id] = pathway.coordinates;

      // Create nodes for each coordinate point
      for (int i = 0; i < pathway.coordinates.length; i++) {
        final point = pathway.coordinates[i];
        final pointId = '${pathway.id}_$i';

        // Check if this point is close to an existing node (intersection)
        String? existingNodeId;
        for (final entry in pointIdToLatLng.entries) {
          if (_distance(point, entry.value) < 5.0) { // 5 meter threshold
            existingNodeId = entry.key;
            break;
          }
        }

        if (existingNodeId != null) {
          // Reuse existing node
        } else {
          pointIdToLatLng[pointId] = point;
        }
      }
    }

    // Create NavNodes from collected points
    for (final entry in pointIdToLatLng.entries) {
      final node = NavNode(
        id: entry.key,
        position: entry.value,
        edges: [],
      );
      nodeMap[entry.key] = node;
      _nodes[entry.key] = node;
    }

    // Second pass: create edges between consecutive points in each pathway
    for (final pathway in pathways) {
      if (pathway.coordinates.length < 2) continue;

      for (int i = 0; i < pathway.coordinates.length - 1; i++) {
        final p1 = pathway.coordinates[i];
        final p2 = pathway.coordinates[i + 1];

        // Find node IDs for these points
        String? nodeId1, nodeId2;
        for (final entry in pointIdToLatLng.entries) {
          if (_distance(p1, entry.value) < 5.0) nodeId1 = entry.key;
          if (_distance(p2, entry.value) < 5.0) nodeId2 = entry.key;
        }

        if (nodeId1 != null && nodeId2 != null && nodeId1 != nodeId2) {
          final distance = _distance(p1, p2);

          // Add bidirectional edges
          _nodes[nodeId1]!.edges.add(NavEdge(
            targetNodeId: nodeId2,
            distance: distance,
            pathwayId: pathway.id,
            category: pathway.category,
            geometry: [p1, p2],
          ));

          _nodes[nodeId2]!.edges.add(NavEdge(
            targetNodeId: nodeId1,
            distance: distance,
            pathwayId: pathway.id,
            category: pathway.category,
            geometry: [p2, p1],
          ));
        }
      }
    }

    // Add building entrance nodes
    for (final building in buildings) {
      // Find nearest pathway node to building centroid
      String? nearestNodeId;
      double minDist = double.infinity;

      for (final node in _nodes.values) {
        final dist = _distance(building.centroid, node.position);
        if (dist < minDist) {
          minDist = dist;
          nearestNodeId = node.id;
        }
      }

      if (nearestNodeId != null && minDist < 50.0) { // Within 50 meters
        // Add building as a special node connected to nearest pathway node
        final buildingNodeId = 'building_${building.id}';
        _nodes[buildingNodeId] = NavNode(
          id: buildingNodeId,
          position: building.centroid,
          edges: [
            NavEdge(
              targetNodeId: nearestNodeId,
              distance: minDist,
              pathwayId: 'building_access_${building.id}',
              category: PathwayCategory.connector(),
              geometry: [building.centroid, _nodes[nearestNodeId]!.position],
            ),
          ],
          name: building.name,
          buildingId: building.id,
        );

        // Add reverse edge
        _nodes[nearestNodeId]!.edges.add(NavEdge(
          targetNodeId: buildingNodeId,
          distance: minDist,
          pathwayId: 'building_access_${building.id}',
          category: PathwayCategory.connector(),
          geometry: [_nodes[nearestNodeId]!.position, building.centroid],
        ));
      }
    }

    _graphBuilt = true;
  }

  /// Find the nearest node to a given position
  String? findNearestNode(LatLng position, {double maxDistance = 100.0}) {
    String? nearestId;
    double minDist = maxDistance;

    for (final node in _nodes.values) {
      final dist = _distance(position, node.position);
      if (dist < minDist) {
        minDist = dist;
        nearestId = node.id;
      }
    }

    return nearestId;
  }

  /// Find nearest node that is not a building node
  String? findNearestPathwayNode(LatLng position, {double maxDistance = 100.0}) {
    String? nearestId;
    double minDist = maxDistance;

    for (final node in _nodes.values) {
      if (node.buildingId != null) continue; // Skip building nodes
      final dist = _distance(position, node.position);
      if (dist < minDist) {
        minDist = dist;
        nearestId = node.id;
      }
    }

    return nearestId;
  }

  /// Compute shortest path using Dijkstra's algorithm
  NavigationResult? computeRoute({
    required LatLng start,
    required LatLng end,
    bool avoidEmergencyPaths = false,
    bool preferMainPaths = true,
  }) {
    if (!_graphBuilt) return null;

    final startNodeId = findNearestPathwayNode(start);
    final endNodeId = findNearestNode(end);

    if (startNodeId == null || endNodeId == null) return null;

    // Dijkstra's algorithm
    final distances = <String, double>{};
    final previous = <String, String?>{};
    final visited = <String>{};
    final queue = <String>[];

    // Initialize
    for (final nodeId in _nodes.keys) {
      distances[nodeId] = double.infinity;
      previous[nodeId] = null;
    }
    distances[startNodeId] = 0;
    queue.add(startNodeId);

    while (queue.isNotEmpty) {
      // Find unvisited node with minimum distance
      queue.sort((a, b) => distances[a]!.compareTo(distances[b]!));
      final currentId = queue.removeAt(0);

      if (visited.contains(currentId)) continue;
      visited.add(currentId);

      if (currentId == endNodeId) break;

      final currentNode = _nodes[currentId]!;
      for (final edge in currentNode.edges) {
        if (avoidEmergencyPaths && edge.category == PathwayCategory.emergency()) continue;

        double weight = edge.distance;
        if (preferMainPaths && edge.category == PathwayCategory.mainPath()) {
          weight *= 0.8; // Slight preference for main paths
        }

        final newDist = distances[currentId]! + weight;
        if (newDist < distances[edge.targetNodeId]!) {
          distances[edge.targetNodeId] = newDist;
          previous[edge.targetNodeId] = currentId;
          if (!visited.contains(edge.targetNodeId) && !queue.contains(edge.targetNodeId)) {
            queue.add(edge.targetNodeId);
          }
        }
      }
    }

    // Reconstruct path
    if (distances[endNodeId] == double.infinity) return null;

    final pathNodeIds = <String>[];
    String? current = endNodeId;
    while (current != null) {
      pathNodeIds.insert(0, current);
      current = previous[current];
    }

    // Convert to NavNodes
    final pathNodes = pathNodeIds.map((id) => _nodes[id]!).toList();

    // Build route geometry
    final routeGeometry = <LatLng>[];
    for (int i = 0; i < pathNodes.length - 1; i++) {
      final currentNode = pathNodes[i];
      final nextNode = pathNodes[i + 1];

      // Find the edge between these nodes
      final edge = currentNode.edges.firstWhere(
        (e) => e.targetNodeId == nextNode.id,
        orElse: () => NavEdge(
          targetNodeId: nextNode.id,
          distance: _distance(currentNode.position, nextNode.position),
          pathwayId: 'direct',
          category: PathwayCategory.connector(),
          geometry: [currentNode.position, nextNode.position],
        ),
      );
      if (i == 0) {
        routeGeometry.addAll(edge.geometry);
      } else {
        // Skip first point to avoid duplicates
        routeGeometry.addAll(edge.geometry.skip(1));
      }
    }

    // Add start and end positions if not already included
    if (routeGeometry.isEmpty || _distance(routeGeometry.first, start) > 1.0) {
      routeGeometry.insert(0, start);
    }
    if (_distance(routeGeometry.last, end) > 1.0) {
      routeGeometry.add(end);
    }

    // Generate turn-by-turn instructions
    final instructions = _generateInstructions(pathNodes, routeGeometry, start, end);

    // Estimate duration (walking speed ~1.4 m/s = 5 km/h)
    const walkingSpeed = 1.4; // m/s
    final duration = Duration(seconds: (distances[endNodeId]! / walkingSpeed).round());

    return NavigationResult(
      path: pathNodes,
      totalDistance: distances[endNodeId]!,
      estimatedDuration: duration,
      instructions: instructions,
      routeGeometry: routeGeometry,
    );
  }

  /// Generate turn-by-turn instructions from path
  List<NavigationInstruction> _generateInstructions(
    List<NavNode> path,
    List<LatLng> routeGeometry,
    LatLng start,
    LatLng end,
  ) {
    final instructions = <NavigationInstruction>[];

    if (path.length < 2) {
      instructions.add(NavigationInstruction(
        instruction: 'You have arrived at your destination',
        position: end,
        distanceToNext: 0,
        type: InstructionType.arrive,
      ));
      return instructions;
    }

    // Start instruction
    instructions.add(NavigationInstruction(
      instruction: 'Start walking',
      position: start,
      distanceToNext: _distance(start, path[1].position),
      type: InstructionType.start,
    ));

    // Intermediate turns
    for (int i = 1; i < path.length - 1; i++) {
      final prev = path[i - 1].position;
      final current = path[i].position;
      final next = path[i + 1].position;

      final bearing1 = _bearing(prev, current);
      final bearing2 = _bearing(current, next);
      final turnAngle = _normalizeAngle(bearing2 - bearing1);

      InstructionType type;
      String instruction;

      if (turnAngle.abs() < 20) {
        type = InstructionType.continueStraight;
        instruction = 'Continue straight';
      } else if (turnAngle > 0 && turnAngle < 60) {
        type = InstructionType.turnSlightRight;
        instruction = 'Turn slight right';
      } else if (turnAngle >= 60 && turnAngle < 120) {
        type = InstructionType.turnRight;
        instruction = 'Turn right';
      } else if (turnAngle >= 120 && turnAngle < 180) {
        type = InstructionType.uturn;
        instruction = 'Make a U-turn';
      } else if (turnAngle < 0 && turnAngle > -60) {
        type = InstructionType.turnSlightLeft;
        instruction = 'Turn slight left';
      } else if (turnAngle <= -60 && turnAngle > -120) {
        type = InstructionType.turnLeft;
        instruction = 'Turn left';
      } else {
        type = InstructionType.uturn;
        instruction = 'Make a U-turn';
      }

      final distToNext = _distance(current, next);
      instructions.add(NavigationInstruction(
        instruction: instruction,
        position: current,
        distanceToNext: distToNext,
        type: type,
      ));
    }

    // Arrival instruction
    instructions.add(NavigationInstruction(
      instruction: 'You have arrived at your destination',
      position: end,
      distanceToNext: 0,
      type: InstructionType.arrive,
    ));

    return instructions;
  }

  /// Haversine distance between two points in meters
  double _distance(LatLng p1, LatLng p2) {
    const double earthRadius = 6371000.0;
    final dLat = _toRadians(p2.latitude - p1.latitude);
    final dLon = _toRadians(p2.longitude - p1.longitude);
    final lat1 = _toRadians(p1.latitude);
    final lat2 = _toRadians(p2.latitude);

    final sinDLat = dLat / 2;
    final sinDLon = dLon / 2;
    final a = sinDLat * sinDLat + sinDLon * sinDLon * cos(lat1) * cos(lat2);
    final c = 2 * asin(sqrt(a));
    return earthRadius * c;
  }

  /// Bearing from p1 to p2 in degrees
  double _bearing(LatLng p1, LatLng p2) {
    final dLon = _toRadians(p2.longitude - p1.longitude);
    final lat1 = _toRadians(p1.latitude);
    final lat2 = _toRadians(p2.latitude);

    final y = sin(dLon) * cos(lat2);
    final x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon);
    final bearing = atan2(x, y) * 180 / pi;
    return (bearing + 360) % 360;
  }

  double _toRadians(double degrees) => degrees * pi / 180.0;

  double _normalizeAngle(double angle) {
    while (angle > 180) {
      angle -= 360;
    }
    while (angle < -180) {
      angle += 360;
    }
    return angle;
  }

  /// Get all nodes (for debugging)
  Map<String, NavNode> get nodes => Map.unmodifiable(_nodes);

  /// Check if graph is built
  bool get isGraphBuilt => _graphBuilt;

  /// Clear and rebuild graph
  void clearGraph() {
    _nodes.clear();
    _graphBuilt = false;
  }

  // -----------------------------------------------------------------------
  // SVG-coordinate campus navigation graph
  // Illustration-based routing over assets/maps/navigation/navigation_graph.json.
  // -----------------------------------------------------------------------

  /// Asset path of the bundled campus navigation graph.
  static const String _kSvgGraphAsset = 'assets/maps/navigation/navigation_graph.json';

  /// SVG viewBox width of assets/maps/navigation/navigation_graph.json.
  static const double svgViewBoxWidth = 6223;

  /// SVG viewBox height of assets/maps/navigation/navigation_graph.json.
  static const double svgViewBoxHeight = 4087;

  /// Default start node for illustration-based routing
  /// (Building AB, ground-floor junction N020).
  static const String defaultStartNodeId = 'N020';

  final Map<String, SvgCampusNode> _svgNodes = {};
  final List<SvgCampusEdge> _svgEdges = [];
  final Map<String, List<SvgCampusEdge>> _svgAdjacency = {};
  bool _svgGraphBuilt = false;

  /// Loads the SVG-coordinate campus navigation graph from the asset bundle.
  Future<void> loadSvgGraph({String assetPath = _kSvgGraphAsset}) async {
    if (_svgGraphBuilt) return;
    _svgNodes.clear();
    _svgEdges.clear();
    _svgAdjacency.clear();

    final jsonString = await rootBundle.loadString(assetPath);
    final Map<String, dynamic> json =
        jsonDecode(jsonString) as Map<String, dynamic>;

    final nodesList = (json['nodes'] as List<dynamic>? ?? const <dynamic>[])
        .whereType<Map<String, dynamic>>()
        .map((e) => SvgCampusNode.fromJson(e))
        .toList();
    for (final node in nodesList) {
      _svgNodes[node.id] = node;
    }

    final edgesList = (json['edges'] as List<dynamic>? ?? const <dynamic>[])
        .whereType<Map<String, dynamic>>()
        .map((e) => SvgCampusEdge.fromJson(e))
        .toList();
    _svgEdges.addAll(edgesList);
    // Pathways are bidirectional: register each edge at both endpoints.
    for (final edge in edgesList) {
      _svgAdjacency.putIfAbsent(edge.fromNodeId, () => <SvgCampusEdge>[]).add(edge);
      _svgAdjacency.putIfAbsent(edge.toNodeId, () => <SvgCampusEdge>[]).add(edge);
    }

    _svgGraphBuilt = true;
  }

  /// Whether the SVG-coordinate graph has been loaded.
  bool get isSvgGraphBuilt => _svgGraphBuilt;

  /// All graph nodes, keyed by id.
  Map<String, SvgCampusNode> get svgNodes => Map.unmodifiable(_svgNodes);

  /// All graph edges.
  List<SvgCampusEdge> get svgEdges => List.unmodifiable(_svgEdges);

  /// Look up a node by id.
  SvgCampusNode? svgNode(String id) => _svgNodes[id];

  /// Destination zones (building · floor) derived from the graph's node data.
  List<SvgCampusZone> get svgZones {
    final nodeCounts = <String, int>{};
    for (final node in _svgNodes.values) {
      nodeCounts[node.floorId] = (nodeCounts[node.floorId] ?? 0) + 1;
    }
    return nodeCounts.entries
        .map(
          (entry) => SvgCampusZone(
            id: entry.key,
            buildingId: entry.key.substring(0, entry.key.indexOf('_')),
            floorId: entry.key,
            nodeCount: entry.value,
          ),
        )
        .toList()
      ..sort((a, b) => a.id.compareTo(b.id));
  }

  /// Nodes assigned to [buildingId] / [floorId].
  List<SvgCampusNode> svgNodesInZone(String buildingId, String floorId) =>
      _svgNodes.values
          .where(
            (node) => node.buildingId == buildingId && node.floorId == floorId,
          )
          .toList()
        ..sort((a, b) => a.id.compareTo(b.id));

  /// All distinct floor IDs (e.g. 'AB_GF', 'AB_3F') used by nodes in [buildingId].
  ///
  /// Returns an empty list when the building has no nodes in the loaded graph.
  List<String> svgFloorsForBuilding(String buildingId) {
    final floors = <String>{};
    for (final node in _svgNodes.values) {
      if (node.buildingId == buildingId) {
        floors.add(node.floorId);
      }
    }
    final result = floors.toList();
    result.sort();
    return result;
  }

  /// Edges whose both endpoints are on [buildingId] / [floorId].
  ///
  /// Edges that cross floors or cross buildings are excluded. Use this for
  /// floor-specific rendering: only edges fully contained within a single
  /// floor's pathway network are shown.
  List<SvgCampusEdge> svgEdgesOnFloor(String buildingId, String floorId) {
    final zoneNodes = <String>{
      for (final node in svgNodesInZone(buildingId, floorId)) node.id,
    };
    return _svgEdges
        .where((e) => zoneNodes.contains(e.fromNodeId) && zoneNodes.contains(e.toNodeId))
        .toList()
      ..sort((a, b) => a.id.compareTo(b.id));
  }

  /// Whether [edge] connects nodes on different floor IDs (a floor transition).
  ///
  /// All current building/floor assignments are provisional, so a floor-crossing
  /// edge is treated as an unverified transition until stair/elevator/ramp
  /// metadata is confirmed against campus plan evidence.
  bool svgEdgeCrossesFloor(SvgCampusEdge edge) {
    final from = _svgNodes[edge.fromNodeId];
    final to = _svgNodes[edge.toNodeId];
    if (from == null || to == null) return false;
    return from.floorId != to.floorId;
  }

  /// Whether [edge] connects nodes in different buildings (a building transition).
  bool svgEdgeCrossesBuilding(SvgCampusEdge edge) {
    final from = _svgNodes[edge.fromNodeId];
    final to = _svgNodes[edge.toNodeId];
    if (from == null || to == null) return false;
    return from.buildingId != to.buildingId;
  }

  /// Compute the shortest path from [startNodeId] to [endNodeId] restricted to
  /// nodes and edges on a single floor ([buildingId], [floorId]).
  ///
  /// Returns null when the graph is not built, either node is missing, either
  /// node is not on the requested floor, or no connected path exists within
  /// that floor. Cross-floor transitions are never used by this method.
  SvgCampusRoute? computeSvgRouteOnFloor({
    required String startNodeId,
    required String endNodeId,
    required String buildingId,
    required String floorId,
    bool accessibleOnly = false,
  }) {
    if (!_svgGraphBuilt) return null;
    final startNode = _svgNodes[startNodeId];
    final endNode = _svgNodes[endNodeId];
    if (startNode == null || endNode == null) return null;
    if (startNode.buildingId != buildingId ||
        startNode.floorId != floorId ||
        endNode.buildingId != buildingId ||
        endNode.floorId != floorId) {
      return null;
    }

    // Build an adjacency view restricted to this floor's nodes/edges.
    final zoneNodes = <String>{
      for (final node in svgNodesInZone(buildingId, floorId)) node.id,
    };
    if (!zoneNodes.contains(startNodeId) || !zoneNodes.contains(endNodeId)) {
      return null;
    }

    final floorAdjacency = <String, List<SvgCampusEdge>>{};
    for (final nodeId in zoneNodes) {
      final edges = _svgAdjacency[nodeId];
      if (edges == null) continue;
      floorAdjacency[nodeId] = edges
          .where((e) =>
              zoneNodes.contains(e.fromNodeId) && zoneNodes.contains(e.toNodeId))
          .toList(growable: false);
    }

    final distances = <String, double>{};
    for (final id in zoneNodes) {
      distances[id] = double.infinity;
    }
    distances[startNodeId] = 0.0;
    final previous = <String, String?>{};
    final visited = <String>{};
    final queue = <String>[startNodeId];

    while (queue.isNotEmpty) {
      queue.sort((a, b) => distances[a]!.compareTo(distances[b]!));
      final current = queue.removeAt(0);
      if (visited.contains(current)) continue;
      visited.add(current);
      if (current == endNodeId) break;

      for (final edge in floorAdjacency[current] ?? const <SvgCampusEdge>[]) {
        if (accessibleOnly && !edge.accessible) continue;
        final target =
            edge.fromNodeId == current ? edge.toNodeId : edge.fromNodeId;
        final newDist = distances[current]! + edge.distance;
        if (newDist < distances[target]!) {
          distances[target] = newDist;
          previous[target] = current;
          if (!visited.contains(target) && !queue.contains(target)) {
            queue.add(target);
          }
        }
      }
    }

    if (distances[endNodeId] == double.infinity) return null;

    List<String> nodeIds = <String>[];
    String? cursor = endNodeId;
    while (cursor != null) {
      nodeIds.add(cursor);
      cursor = previous[cursor];
    }
    nodeIds = nodeIds.reversed.toList();

    final routeEdges = <SvgCampusEdge>[];
    for (var i = 0; i < nodeIds.length - 1; i++) {
      final a = nodeIds[i];
      final b = nodeIds[i + 1];
      final edge = floorAdjacency[a]!
          .where((e) =>
              (e.fromNodeId == a && e.toNodeId == b) ||
              (e.fromNodeId == b && e.toNodeId == a))
          .reduce((current, next) => current.distance < next.distance ? current : next);
      routeEdges.add(edge);
    }

    return SvgCampusRoute(
      nodeIds: nodeIds,
      edges: routeEdges,
      totalDistance: distances[endNodeId]!,
    );
  }

  /// Clear the SVG-coordinate graph cache.
  void clearSvgGraph() {
    _svgNodes.clear();
    _svgEdges.clear();
    _svgAdjacency.clear();
    _svgGraphBuilt = false;
  }

  /// Compute the shortest path from [startNodeId] to [endNodeId] using
  /// Dijkstra's algorithm with the graph's actual edge distances.
  ///
  /// Returns null when the graph is not built, either node is missing, or no
  /// connected path exists (e.g. a disconnected destination node).
  SvgCampusRoute? computeSvgRoute({
    required String startNodeId,
    required String endNodeId,
    bool accessibleOnly = false,
  }) {
    if (!_svgGraphBuilt) return null;
    if (!_svgNodes.containsKey(startNodeId) || !_svgNodes.containsKey(endNodeId)) {
      return null;
    }

    if (startNodeId == endNodeId) {
      return SvgCampusRoute(
        nodeIds: [startNodeId],
        edges: const <SvgCampusEdge>[],
        totalDistance: 0.0,
      );
    }

    final distances = <String, double>{};
    for (final id in _svgNodes.keys) {
      distances[id] = double.infinity;
    }
    distances[startNodeId] = 0.0;
    final previous = <String, String?>{};
    final visited = <String>{};
    final queue = <String>[startNodeId];

    while (queue.isNotEmpty) {
      queue.sort((a, b) => distances[a]!.compareTo(distances[b]!));
      final current = queue.removeAt(0);
      if (visited.contains(current)) continue;
      visited.add(current);
      if (current == endNodeId) break;

      for (final edge in _svgAdjacency[current] ?? const <SvgCampusEdge>[]) {
        if (accessibleOnly && !edge.accessible) continue;
        final target =
            edge.fromNodeId == current ? edge.toNodeId : edge.fromNodeId;
        final newDist = distances[current]! + edge.distance;
        if (newDist < distances[target]!) {
          distances[target] = newDist;
          previous[target] = current;
          if (!visited.contains(target) && !queue.contains(target)) {
            queue.add(target);
          }
        }
      }
    }

    if (distances[endNodeId] == double.infinity) return null;

    List<String> nodeIds = <String>[];
    String? cursor = endNodeId;
    while (cursor != null) {
      nodeIds.add(cursor);
      cursor = previous[cursor];
    }
    // nodeIds holds [end, ..., start]; reverse into start-first order.
    nodeIds = nodeIds.reversed.toList();

    final routeEdges = <SvgCampusEdge>[];
    for (var i = 0; i < nodeIds.length - 1; i++) {
      final a = nodeIds[i];
      final b = nodeIds[i + 1];
      final edge = _svgAdjacency[a]!
          .where((e) =>
              (e.fromNodeId == a && e.toNodeId == b) ||
              (e.fromNodeId == b && e.toNodeId == a))
          .reduce((current, next) => current.distance < next.distance ? current : next);
      routeEdges.add(edge);
    }

    return SvgCampusRoute(
      nodeIds: nodeIds,
      edges: routeEdges,
      totalDistance: distances[endNodeId]!,
    );
  }

  /// Shortest route from [startNodeId] to the closest graph node inside the
  /// destination zone ([buildingId], [floorId]).
  SvgCampusRoute? computeSvgRouteToZone({
    required String startNodeId,
    required String buildingId,
    required String floorId,
    bool accessibleOnly = false,
  }) {
    if (!_svgGraphBuilt) return null;
    SvgCampusRoute? best;
    for (final node in svgNodesInZone(buildingId, floorId)) {
      final route = computeSvgRoute(
        startNodeId: startNodeId,
        endNodeId: node.id,
        accessibleOnly: accessibleOnly,
      );
      if (route != null && (best == null || route.totalDistance < best.totalDistance)) {
        best = route;
      }
    }
    return best;
  }

  // -----------------------------------------------------------------------
  // Destination-to-node mapping (Stage 3)
  // -----------------------------------------------------------------------

  /// Finds the SVG zone (building · floor) that best matches a
  /// [NavigationDestination]'s [buildingId] and [floorId].
  ///
  /// Returns null when no zone exists in the loaded graph for the destination's
  /// building/floor combination. The destination's floor id is expected in
  /// CampusRoom format (e.g. 'ground_floor', 'first_floor'); it is converted to
  /// the SVG zone suffix format (e.g. 'GF', '1F') via [SvgCampusZone.svgFloorSuffix].
  SvgCampusZone? svgZoneForDestination(NavigationDestination destination) {
    if (!_svgGraphBuilt) return null;
    final zoneId = SvgCampusZone.zoneId(destination.buildingId ?? '', destination.floorId ?? '');
    return svgZones.firstWhereOrNull((z) => z.id == zoneId);
  }

  /// All SVG graph nodes assigned to a [NavigationDestination]'s building/floor.
  ///
  /// Returns an empty list when the destination has no building/floor assignment
  /// or when no graph nodes exist in that zone.
  List<SvgCampusNode> svgNodesForDestination(NavigationDestination destination) {
    final zone = svgZoneForDestination(destination);
    if (zone == null) return const <SvgCampusNode>[];
    return svgNodesInZone(zone.buildingId, zone.floorId);
  }

  /// Computes the shortest SVG route from [startNodeId] to the closest graph
  /// node inside the destination zone of [destination].
  ///
  /// Returns null when the graph is not built, the start node is missing, the
  /// destination has no mappable zone, or no connected path exists.
  SvgCampusRoute? computeSvgRouteToDestination({
    required String startNodeId,
    required NavigationDestination destination,
    bool accessibleOnly = false,
  }) {
    if (!_svgGraphBuilt) return null;
    final zone = svgZoneForDestination(destination);
    if (zone == null) return null;
    return computeSvgRouteToZone(
      startNodeId: startNodeId,
      buildingId: zone.buildingId,
      floorId: zone.floorId,
      accessibleOnly: accessibleOnly,
    );
  }

  /// Verifies that a [NavigationDestination] can be routed to from [startNodeId]
  /// in the SVG graph. Returns a [SvgRouteVerification] when a route exists,
  /// or null when no route can be computed (e.g. unreachable zone).
  SvgRouteVerification? verifyRouteToDestination({
    required String startNodeId,
    required NavigationDestination destination,
  }) {
    final route = computeSvgRouteToDestination(
      startNodeId: startNodeId,
      destination: destination,
    );
    if (route == null) return null;
    return verifySvgRoute(route);
  }

  // -----------------------------------------------------------------------
  // Graph connectivity analysis
  // -----------------------------------------------------------------------

  /// Connectivity analysis of the loaded SVG campus graph.
  ///
  /// Identifies disconnected nodes (no edges) and the connected components of
  /// the pathway network. This is a structural check only: a connected pair of
  /// nodes is not proof of a physically walkable route unless the underlying
  /// edges are verified against campus plan evidence.
  SvgGraphConnectivity svgGraphConnectivity() {
    final disconnected = <String>[];
    final nodeToComponent = <String, int>{};
    final components = <List<String>>[];

    final visited = <String>{};
    for (final nodeId in _svgNodes.keys) {
      if (visited.contains(nodeId)) continue;

      final edges = _svgAdjacency[nodeId];
      final isDisconnected = (edges == null || edges.isEmpty);
      if (isDisconnected) {
        disconnected.add(nodeId);
        visited.add(nodeId);
        continue;
      }

      final component = <String>[];
      final stack = [nodeId];
      while (stack.isNotEmpty) {
        final current = stack.removeLast();
        if (visited.contains(current)) continue;
        visited.add(current);
        component.add(current);
        nodeToComponent[current] = components.length;
        for (final edge in _svgAdjacency[current] ?? const <SvgCampusEdge>[]) {
          final target =
              edge.fromNodeId == current ? edge.toNodeId : edge.fromNodeId;
          if (!visited.contains(target)) {
            stack.add(target);
          }
        }
      }
      components.add(component);
    }

    return SvgGraphConnectivity(
      disconnectedNodeIds: disconnected..sort(),
      connectedComponents: components
          .map((c) => c..sort())
          .toList()
        ..sort((a, b) => a.first.compareTo(b.first)),
      nodeComponentId: Map.unmodifiable(nodeToComponent),
      totalNodes: _svgNodes.length,
      totalEdges: _svgEdges.length,
    );
  }

  /// Whether [nodeId] is disconnected (has no edges in the pathway network).
  bool svgNodeIsDisconnected(String nodeId) {
    final edges = _svgAdjacency[nodeId];
    return edges == null || edges.isEmpty;
  }

  // -----------------------------------------------------------------------
  // Route verification analysis
  // -----------------------------------------------------------------------

  /// Verification analysis of a computed [route].
  ///
  /// Flags every edge whose endpoints differ in [buildingId] or [floorId] as an
  /// unverified transition (cross-building or cross-floor), since all current
  /// building/floor assignments are provisional. Also flags every route node
  /// whose assignment is unverified, and whether the route touches a
  /// disconnected node. A route that is structurally connected is not
  /// automatically physically accessible — this method reports exactly that
  /// uncertainty so callers can surface it to the user rather than silently
  /// presenting an unverified path as fact.
  SvgRouteVerification verifySvgRoute(SvgCampusRoute route) {
    final unverifiedFloorEdgeIds = <String>[];
    final unverifiedBuildingEdgeIds = <String>[];
    final unverifiedNodeIds = <String>[];

    for (final nodeId in route.nodeIds) {
      final node = _svgNodes[nodeId];
      if (node != null && !node.verified) {
        unverifiedNodeIds.add(nodeId);
      }
    }

    for (final edge in route.edges) {
      final from = _svgNodes[edge.fromNodeId];
      final to = _svgNodes[edge.toNodeId];
      if (from == null || to == null) continue;
      if (from.buildingId != to.buildingId) {
        unverifiedBuildingEdgeIds.add(edge.id);
      }
      if (from.floorId != to.floorId) {
        unverifiedFloorEdgeIds.add(edge.id);
      }
    }

    return SvgRouteVerification(
      route: route,
      hasUnverifiedFloorTransitions: unverifiedFloorEdgeIds.isNotEmpty,
      hasUnverifiedBuildingTransitions: unverifiedBuildingEdgeIds.isNotEmpty,
      unverifiedFloorTransitionEdgeIds:
          unverifiedFloorEdgeIds..sort(),
      unverifiedBuildingTransitionEdgeIds:
          unverifiedBuildingEdgeIds..sort(),
      unverifiedNodeIds: unverifiedNodeIds..sort(),
      touchesDisconnectedNode: route.nodeIds.any(svgNodeIsDisconnected),
    );
  }

  /// Floor transitions along [route], in route order.
  ///
  /// Each entry describes an edge whose endpoints are on different floor IDs.
  /// Because all building/floor assignments are provisional and the graph
  /// contains no stair/elevator/ramp metadata, every floor transition is
  /// treated as unverified. Callers should surface this to the user rather
  /// than presenting cross-floor movement as confirmed.
  List<({String edgeId, String fromFloor, String toFloor, bool verified})>
      svgFloorTransitions(SvgCampusRoute route) {
    final transitions =
        <({String edgeId, String fromFloor, String toFloor, bool verified})>[];
    for (final edge in route.edges) {
      final from = _svgNodes[edge.fromNodeId];
      final to = _svgNodes[edge.toNodeId];
      if (from == null || to == null) continue;
      if (from.floorId != to.floorId) {
        transitions.add((
          edgeId: edge.id,
          fromFloor: from.floorId,
          toFloor: to.floorId,
          verified: false,
        ));
      }
    }
    return transitions;
  }

  /// Building transitions along [route], in route order.
  ///
  /// Each entry describes an edge whose endpoints are in different buildings.
  /// Because all building/floor assignments are provisional, every building
  /// transition is treated as unverified.
  List<({String edgeId, String fromBuilding, String toBuilding, bool verified})>
      svgBuildingTransitions(SvgCampusRoute route) {
    final transitions =
        <({String edgeId, String fromBuilding, String toBuilding, bool verified})>[];
    for (final edge in route.edges) {
      final from = _svgNodes[edge.fromNodeId];
      final to = _svgNodes[edge.toNodeId];
      if (from == null || to == null) continue;
      if (from.buildingId != to.buildingId) {
        transitions.add((
          edgeId: edge.id,
          fromBuilding: from.buildingId,
          toBuilding: to.buildingId,
          verified: false,
        ));
      }
    }
    return transitions;
  }

  /// Returns a human-readable summary of [verification] for display to the user.
  ///
  /// The summary deliberately avoids claiming the route is safe or verified; it
  /// only reports what is and is not established by the graph data.
  String svgRouteVerificationSummary(SvgRouteVerification verification) {
    final parts = <String>[];
    if (verification.touchesDisconnectedNode) {
      parts.add('Route touches a node with no pathway connections.');
    }
    if (verification.hasUnverifiedBuildingTransitions) {
      parts.add(
        'Crosses between buildings via unverified transitions '
        '(${verification.unverifiedBuildingTransitionEdgeIds.length} edge(s)).',
      );
    }
    if (verification.hasUnverifiedFloorTransitions) {
      parts.add(
        'Changes floors via unverified transitions '
        '(${verification.unverifiedFloorTransitionEdgeIds.length} edge(s)).',
      );
    }
    if (verification.unverifiedNodeIds.isNotEmpty) {
      parts.add(
        '${verification.unverifiedNodeIds.length} node(s) with unverified '
        'building/floor assignment.',
      );
    }
    if (parts.isEmpty) {
      return 'Route follows verified graph edges within a single building/floor.';
    }
    return parts.join(' ');
  }
}

/// Connectivity analysis of the SVG campus graph.
class SvgGraphConnectivity {
  const SvgGraphConnectivity({
    required this.disconnectedNodeIds,
    required this.connectedComponents,
    required this.nodeComponentId,
    required this.totalNodes,
    required this.totalEdges,
  });

  /// Node ids with no edges (isolated from the pathway network).
  final List<String> disconnectedNodeIds;

  /// Connected components, each a list of node ids sorted ascending.
  final List<List<String>> connectedComponents;

  /// Maps each connected node id to its component index.
  final Map<String, int> nodeComponentId;

  final int totalNodes;
  final int totalEdges;

  /// Whether every node belongs to a single connected component.
  bool get isFullyConnected => connectedComponents.length <= 1;

  /// Number of disconnected (isolated) nodes.
  int get disconnectedNodeCount => disconnectedNodeIds.length;
}

/// Verification analysis of a computed SVG route.
class SvgRouteVerification {
  const SvgRouteVerification({
    required this.route,
    required this.hasUnverifiedFloorTransitions,
    required this.hasUnverifiedBuildingTransitions,
    required this.unverifiedFloorTransitionEdgeIds,
    required this.unverifiedBuildingTransitionEdgeIds,
    required this.unverifiedNodeIds,
    required this.touchesDisconnectedNode,
  });

  final SvgCampusRoute route;
  final bool hasUnverifiedFloorTransitions;
  final bool hasUnverifiedBuildingTransitions;
  final List<String> unverifiedFloorTransitionEdgeIds;
  final List<String> unverifiedBuildingTransitionEdgeIds;
  final List<String> unverifiedNodeIds;
  final bool touchesDisconnectedNode;

  /// Whether every aspect of the route is verified against campus plan evidence.
  ///
  /// Currently always `false` for any route that crosses a floor or building
  /// boundary, since no building/floor assignment or vertical-connector metadata
  /// is verified yet.
  bool get isFullyVerified =>
      !hasUnverifiedFloorTransitions &&
      !hasUnverifiedBuildingTransitions &&
      unverifiedNodeIds.isEmpty &&
      !touchesDisconnectedNode;
}

/// A node in the SVG-coordinate campus navigation graph
/// (`assets/maps/navigation/navigation_graph.json`).
///
/// Coordinates are SVG viewBox pixels, not GPS coordinates.
///
/// [verified] records whether the node's [buildingId]/[floorId] assignment has
/// been confirmed against authoritative campus plan data. All current assignments
/// are provisional (derived from a spatial heuristic over the SVG, since the SVG
/// has no `<text>` elements), so [verified] is `false` until survey evidence
/// confirms them. This is a data-provenance flag, not a statement about whether
/// the node physically exists.
class SvgCampusNode {
  const SvgCampusNode({
    required this.id,
    required this.x,
    required this.y,
    required this.buildingId,
    required this.floorId,
    required this.nodeType,
    this.verified = false,
  });

  final String id;
  final double x;
  final double y;
  final String buildingId;
  final String floorId;
  final String nodeType;

  /// Whether the building/floor assignment is verified against campus plan data.
  final bool verified;

  factory SvgCampusNode.fromJson(Map<String, dynamic> json) {
    return SvgCampusNode(
      id: json['id'] as String,
      x: (json['x'] as num).toDouble(),
      y: (json['y'] as num).toDouble(),
      buildingId: json['building_id'] as String? ?? '',
      floorId: json['floor_id'] as String? ?? '',
      nodeType: json['node_type'] as String? ?? '',
      verified: json['verified'] as bool? ?? false,
    );
  }
}

/// An edge in the SVG-coordinate campus navigation graph.
class SvgCampusEdge {
  const SvgCampusEdge({
    required this.id,
    required this.fromNodeId,
    required this.toNodeId,
    required this.distance,
    required this.accessible,
    required this.type,
  });

  final String id;
  final String fromNodeId;
  final String toNodeId;
  final double distance;
  final bool accessible;
  final String type;

  factory SvgCampusEdge.fromJson(Map<String, dynamic> json) {
    return SvgCampusEdge(
      id: json['id'] as String,
      fromNodeId: json['from'] as String,
      toNodeId: json['to'] as String,
      distance: (json['distance'] as num).toDouble(),
      accessible: json['accessible'] as bool? ?? true,
      type: json['type'] as String? ?? '',
    );
  }
}

/// A route computed over the SVG campus graph.
class SvgCampusRoute {
  const SvgCampusRoute({
    required this.nodeIds,
    required this.edges,
    required this.totalDistance,
  });

  final List<String> nodeIds;
  final List<SvgCampusEdge> edges;
  final double totalDistance;

  bool get isEmpty => nodeIds.isEmpty;
}

/// A destination zone (building · floor) derived from graph node data.
class SvgCampusZone {
  const SvgCampusZone({
    required this.id,
    required this.buildingId,
    required this.floorId,
    required this.nodeCount,
  });

  /// Zone id, equal to the graph floor id (e.g. 'AB_3F', 'MB_GF').
  final String id;
  final String buildingId;
  final String floorId;
  final int nodeCount;

  String get displayName => 'Building $buildingId · Floor ${floorLabel(floorId)}';

  static String floorLabel(String floorId) {
    final part = floorId.split('_').last;
    return switch (part) {
      'GF' => 'Ground',
      '3F' => '3',
      '2F' => '2',
      '1F' => '1',
      _ => part,
    };
  }

  /// Converts a CampusRoom-style floor id (e.g. 'ground_floor', 'first_floor')
  /// to the SVG zone floor suffix (e.g. 'GF', '1F').
  static String svgFloorSuffix(String floorId) {
    return switch (floorId) {
      'ground_floor' => 'GF',
      'first_floor' => '1F',
      'second_floor' => '2F',
      'third_floor' => '3F',
      _ => floorId,
    };
  }

  /// Builds a zone id from a building id and a CampusRoom-style floor id.
  /// Example: buildingId='AB', floorId='ground_floor' → 'AB_GF'.
  static String zoneId(String buildingId, String floorId) =>
      '${buildingId}_${svgFloorSuffix(floorId)}';
}