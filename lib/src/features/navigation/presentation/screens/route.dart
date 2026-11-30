/// SAFENAV CAVITE - Route screen.
///
/// Calculates and displays the route from the default starting location to the
/// destination selected in Quick Access, using the actual campus navigation
/// graph (`assets/maps/navigation/navigation_graph.json`) and Dijkstra's
/// algorithm over its real edge distances.
library;

import 'dart:ui';

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/services/navigation_service.dart';
import '../providers/navigation_providers.dart';
import '../../../../shared/widgets/widgets.dart';
import 'widgets/campus_graph_map.dart';

/// Design tokens for the Route screen.
class _RouteTokens {
  const _RouteTokens._();
  static const Color mapBackground = Color(0xFFCCFAFF);
  static const Color sheetHandle = Color(0xFF5D5D5D);
  static const Color muted = Color(0xFF5D5D5D);
  static const Color route = Color(0xFF0010BE); // route line
  static const Color start = Color(0xFF008000); // start marker
  static const Color destination = Color(0xFF0720C0); // destination marker
  static const Color simulated = Color(0xFFFF9800); // simulated moving marker (amber)
}

/// Route screen - route calculation and display.
class RouteScreen extends ConsumerStatefulWidget {
  /// Destination zone id transferred from Quick Access (e.g. 'AB_3F').
  final String destinationId;

  const RouteScreen({super.key, required this.destinationId});

  @override
  ConsumerState<RouteScreen> createState() => _RouteScreenState();
}

class _RouteScreenState extends ConsumerState<RouteScreen>
    with TickerProviderStateMixin {
  final TransformationController _controller = TransformationController();

  /// Drives the progressive route-drawing animation (0.0 = nothing drawn,
  /// 1.0 = complete route visible).
  late AnimationController _animationController;

  /// The route currently being displayed (or last animated).
  SvgCampusRoute? _currentRoute;

  /// Key identifying the route for which the animation last ran, used to
  /// detect route changes that should restart the animation.
  String? _animatedRouteKey;

  /// Drives the simulated marker movement along the route (0.0 = at start,
  /// 1.0 = at destination).
  late AnimationController _markerController;

  /// Current simulated-movement status text, or null when no simulation is
  /// active. Shown as a SIMULATED MOVEMENT label on the route screen.
  String? _simulatedStatus;

  /// Currently selected floor for floor-specific map display. When null, all
  /// floors are shown. When set to a floor ID (e.g. 'AB_3F'), the map highlights
  /// only route nodes and edges on that floor.
  String? _selectedFloor;

  /// All distinct floor IDs appearing in the current route, in route order.
  List<String> _routeFloors = [];

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2500),
    );
    _markerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 4000),
    );

    // When route drawing completes, start the simulated marker movement.
    _animationController.addStatusListener((status) {
      if (status == AnimationStatus.completed && _currentRoute != null) {
        _startMarkerSimulation(_currentRoute!);
      }
    });

    // Track simulated-movement status for the SIMULATED MOVEMENT label.
    _markerController.addStatusListener((status) {
      switch (status) {
        case AnimationStatus.forward:
          setState(() => _simulatedStatus = 'Moving to destination');
        case AnimationStatus.completed:
          setState(() => _simulatedStatus = 'Simulation complete');
        case AnimationStatus.dismissed:
        case AnimationStatus.reverse:
          break;
      }
    });
  }

  @override
  void dispose() {
    _animationController.dispose();
    _markerController.dispose();
    _controller.dispose();
    super.dispose();
  }

  /// Duration for the progressive drawing animation. Scales modestly with
  /// route length, clamped to a 2-3 second window so the speed stays
  /// predictable and never excessively long.
  Duration _animationDuration(SvgCampusRoute route) {
    const int baseMs = 2000;
    const int perNodeMs = 40;
    const int maxMs = 3000;
    final ms = (baseMs + route.nodeIds.length * perNodeMs).clamp(baseMs, maxMs);
    return Duration(milliseconds: ms);
  }

  /// Duration for the simulated marker movement. Scales modestly with route
  /// length, clamped to a 4-6 second window so movement is observable.
  Duration _markerDuration(SvgCampusRoute route) {
    const int baseMs = 4000;
    const int perNodeMs = 100;
    const int maxMs = 6000;
    final ms = (baseMs + route.nodeIds.length * perNodeMs).clamp(baseMs, maxMs);
    return Duration(milliseconds: ms);
  }

  /// (Re)start the progressive drawing animation for [route].
  void _startAnimation(SvgCampusRoute route) {
    _animationController.duration = _animationDuration(route);
    _animationController.forward(from: 0.0);
  }

  /// Start the simulated marker movement along [route] after route drawing
  /// completes. Uses the route length to scale the duration.
  void _startMarkerSimulation(SvgCampusRoute route) {
    _markerController.duration = _markerDuration(route);
    _markerController.forward(from: 0.0);
  }

  /// Computes the marker's canvas position along the ordered route points at
  /// [progress] (0.0 = start node, 1.0 = destination node).
  ///
  /// Uses cumulative segment lengths so the marker moves at a consistent
  /// speed along the actual path geometry, never jumping between nodes or
  /// cutting across route bends.
  Offset _pointAlongRoute(List<Offset> points, double progress) {
    if (points.isEmpty) return Offset.zero;
    if (progress <= 0.0) return points.first;
    if (progress >= 1.0) return points.last;
    if (points.length < 2) return points.first;

    double totalLength = 0.0;
    for (var i = 1; i < points.length; i++) {
      totalLength += (points[i] - points[i - 1]).distance;
    }
    if (totalLength <= 0.0) return points.first;

    final targetDistance = totalLength * progress.clamp(0.0, 1.0);
    double cumulative = 0.0;
    for (var i = 1; i < points.length; i++) {
      final segmentLength = (points[i] - points[i - 1]).distance;
      if (cumulative + segmentLength >= targetDistance) {
        final t = segmentLength > 0
            ? ((targetDistance - cumulative) / segmentLength).clamp(0.0, 1.0)
            : 0.0;
        return Offset.lerp(points[i - 1], points[i], t)!;
      }
      cumulative += segmentLength;
    }
    return points.last;
  }

  /// Replay the same calculated route from progress 0 without recalculating.
  void _replay() {
    if (_currentRoute != null) {
      setState(() => _simulatedStatus = null);
      _animationController.forward(from: 0.0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final graphAsync = ref.watch(navigationSvgGraphProvider);
    return switch (graphAsync) {
      AsyncData(value: final service) => _buildRouteView(context, service),
      AsyncError(value: final error) => _buildErrorView(
            context,
            'Failed to load the campus navigation graph: $error',
          ),
      _ => const Scaffold(
          body: Center(child: CircularProgressIndicator()),
        ),
    };
  }

  Widget _buildRouteView(BuildContext context, NavigationService service) {
    // Validate the destination against the actual graph data.
    final zone = service.svgZones.firstWhereOrNull((z) => z.id == widget.destinationId);
    if (zone == null) {
      return _buildErrorView(
        context,
        'Unknown destination "${widget.destinationId}".\n'
        'Please pick a destination from Quick Access first.',
      );
    }

    // Prefer a manually selected SVG starting node; fall back to the default
    // start node (N020) when none has been selected. A manually selected start
    // is a planned route origin, not a verified physical location.
    final selectedStartNodeId = ref.watch(selectedSvgStartNodeIdProvider);
    final effectiveStartNodeId = selectedStartNodeId ?? NavigationService.defaultStartNodeId;
    final startNode = service.svgNode(effectiveStartNodeId);
    if (startNode == null) {
      return _buildErrorView(
        context,
        'The starting location is not present in the campus graph.',
      );
    }

    // Find the shortest valid path to the destination zone.
    final route = service.computeSvgRouteToZone(
      startNodeId: effectiveStartNodeId,
      buildingId: zone.buildingId,
      floorId: zone.floorId,
    );

    // Unreachable destination: no route, no animation, no marker simulation.
    if (route == null || route.nodeIds.isEmpty) {
      _currentRoute = null;
      _animatedRouteKey = null;
      _simulatedStatus = null;
      _animationController.stop();
      _markerController.stop();
      _markerController.value = 0.0;
      return _buildErrorView(
        context,
        'No connected route from the starting location '
        '(${_nodeLabel(service, effectiveStartNodeId)}) to '
        '${zone.displayName}.\n'
        'The destination is not reachable through the pathway network.',
      );
    }

    // Resolve every route node ID to its actual SVG coordinates. If any route
    // node cannot be resolved, do not draw a misleading line that silently
    // skips the missing node (which could connect two non-adjacent nodes).
    // Report an invalid-route error instead.
    final resolvedPoints = <Offset>[];
    for (final id in route.nodeIds) {
      final node = service.svgNode(id);
      if (node == null) {
        _currentRoute = null;
        _animatedRouteKey = null;
        _simulatedStatus = null;
        _animationController.stop();
        _markerController.stop();
        _markerController.value = 0.0;
        return _buildErrorView(
          context,
          'Route contains an unresolved node ($id). '
          'Please select a different starting location or destination.',
        );
      }
      resolvedPoints.add(Offset(node.x, node.y));
    }

    // Compute the distinct floors appearing in this route (in route order),
    // used for floor-specific map display and floor-transition reporting.
    _routeFloors = route.nodeIds
        .map((id) => service.svgNode(id)!.floorId)
        .toSet()
        .toList()
      ..sort();

    // Reset floor selection when the route changes (a floor that no longer
    // appears in the new route should not stay selected).
    if (_selectedFloor != null && !_routeFloors.contains(_selectedFloor)) {
      _selectedFloor = null;
    }

    // Detect route change and (re)start the progressive drawing animation.
    final routeKey = route.nodeIds.join('->');
    if (_animatedRouteKey != routeKey) {
      // Stop any previous marker simulation and reset status.
      _markerController.stop();
      _markerController.value = 0.0;
      _simulatedStatus = null;
      _animatedRouteKey = routeKey;
      _currentRoute = route;
      _startAnimation(route);
    }

    final endNode = service.svgNode(route.nodeIds.last);

    return Scaffold(
      backgroundColor: _RouteTokens.mapBackground,
      body: Column(
        children: [
          // Header
          SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                children: [
                  AppIconButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: Icons.arrow_back,
                    tooltip: 'Back to destination selection',
                    semanticLabel: 'Back to destination selection',
                  ),
                  if (_currentRoute != null)
                    AnimatedBuilder(
                      animation: _animationController,
                      builder: (context, child) => AppIconButton(
                        onPressed: _animationController.value == 1.0
                            ? _replay
                            : null,
                        icon: Icons.replay,
                        tooltip: 'Replay route animation',
                        semanticLabel: 'Replay route animation',
                      ),
                    ),
                  if (_simulatedStatus != null) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                      decoration: BoxDecoration(
                        color: _RouteTokens.simulated.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: _RouteTokens.simulated.withValues(alpha: 0.5),
                          width: 1,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: _RouteTokens.simulated,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'SIMULATED MOVEMENT',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: _RouteTokens.simulated,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            _simulatedStatus!,
                            style: TextStyle(
                              fontSize: 11,
                              color: _RouteTokens.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Route',
                          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                        Text(
                          '${zone.displayName} (${route.nodeIds.last})',
                          style: TextStyle(
                            color: _RouteTokens.muted,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Map with the calculated route
          Expanded(
            child: AnimatedBuilder(
              animation: _animationController,
              builder: (context, child) {
                // Build node positions and floor-specific highlight set.
                final nodePositions = <String, Offset>{};
                for (final id in route.nodeIds) {
                  final node = service.svgNode(id);
                  if (node != null) {
                    nodePositions[id] = Offset(node.x, node.y);
                  }
                }
                final highlightNodeIds = _selectedFloor == null
                    ? null
                    : <String>{
                        for (final id in route.nodeIds)
                          if (service.svgNode(id)?.floorId == _selectedFloor) id,
                      };

                return CampusGraphMap(
                  controller: _controller,
                  backgroundOpacity: 0.75,
                  nodePositions: nodePositions,
                  highlightNodeIds: highlightNodeIds,
                  highlightEdgeIds: null,
                  overlayPainter: _currentRoute != null &&
                          _currentRoute!.nodeIds.length >= 2
                      ? _RoutePathPainter(
                          svgPoints: resolvedPoints,
                          progress: _animationController.value,
                        )
                      : null,
                  markersBuilder: (canvasSize) {
                    // Resolve all route node coordinates to canvas space using the
                    // same transformation as the route painter.
                    final canvasPoints = resolvedPoints
                        .map(
                          (p) => mapSvgPointToCanvas(
                            p,
                            canvasSize,
                            kNavigationGraphViewBox,
                          ),
                        )
                        .toList();

                    final startPoint = mapSvgPointToCanvas(
                      Offset(startNode.x, startNode.y),
                      canvasSize,
                      kNavigationGraphViewBox,
                    );
                    final endPoint = endNode == null
                        ? null
                        : mapSvgPointToCanvas(
                            Offset(endNode.x, endNode.y),
                            canvasSize,
                            kNavigationGraphViewBox,
                          );
                    final markers = <Widget>[
                      _MapPoint(
                        left: startPoint.dx - 10,
                        top: startPoint.dy - 10,
                        label: 'Start',
                        color: _RouteTokens.start,
                      ),
                      if (endPoint != null)
                        _MapPoint(
                          left: endPoint.dx - 10,
                          top: endPoint.dy - 10,
                          label: zone.displayName,
                          color: _RouteTokens.destination,
                        ),
                    ];

                    // Moving simulated marker: only shown after route drawing
                    // completes, follows the actual ordered route points.
                    final showMovingMarker = _currentRoute != null &&
                        _currentRoute!.nodeIds.length >= 2 &&
                        canvasPoints.length >= 2 &&
                        _animationController.value >= 1.0;

                    if (showMovingMarker) {
                      final markerPos = _pointAlongRoute(
                        canvasPoints,
                        _markerController.value.clamp(0.0, 1.0),
                      );
                      markers.add(
                        _SimulatedMapPoint(
                          left: markerPos.dx - 10,
                          top: markerPos.dy - 10,
                          label: 'SIM',
                          color: _RouteTokens.simulated,
                        ),
                      );
                    }

                    return markers;
                  },
                );
              },
            ),
          ),

          // Route information panel
          _RoutePanel(
            service: service,
            zone: zone,
            startNode: startNode,
            route: route,
          ),
        ],
      ),
    );
  }

  Widget _buildErrorView(BuildContext context, String message) => Scaffold(
        backgroundColor: _RouteTokens.mapBackground,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline, size: 48, color: Colors.red),
                const SizedBox(height: 16),
                Text(
                  'Route unavailable',
                  style: Theme.of(context).textTheme.headlineSmall,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  message,
                  style: Theme.of(context).textTheme.bodyMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                AppFilledButton(
                  onPressed: () => Navigator.of(context).maybePop(),
                  label: 'Back to destination selection',
                  semanticLabel: 'Back to destination selection',
                ),
              ],
            ),
          ),
        ),
      );

  String _nodeLabel(NavigationService service, String nodeId) {
    final node = service.svgNode(nodeId);
    return node == null ? nodeId : '${node.buildingId} ${node.floorId} ($nodeId)';
  }
}

/// Paints the calculated route over the graph canvas, progressively drawing
/// it from the starting node toward the destination based on [progress].
class _RoutePathPainter extends CustomPainter {
  final List<Offset> svgPoints;
  /// Animation progress from 0.0 (nothing drawn) to 1.0 (complete route visible).
  final double progress;

  const _RoutePathPainter({
    required this.svgPoints,
    required this.progress,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (svgPoints.length < 2 || progress <= 0.0) return;

    // Compute canvas points once (the viewBox->canvas mapping depends on size).
    final canvasPoints = svgPoints
        .map((p) => mapSvgPointToCanvas(p, size, kNavigationGraphViewBox))
        .toList();

    final fullPath = Path()
      ..moveTo(canvasPoints.first.dx, canvasPoints.first.dy);
    for (final point in canvasPoints.skip(1)) {
      fullPath.lineTo(point.dx, point.dy);
    }

    // Measure the path and draw only the portion corresponding to the current
    // animation progress. visiblePath = fullPath.extractPath(0, length * progress).
    final metrics = fullPath.computeMetrics();
    if (metrics.isEmpty) return;

    // Use the first (typically only) metric for the continuous path.
    PathMetric? metric;
    for (final m in metrics) {
      metric = m;
      break;
    }
    if (metric == null) return;

    final totalLength = metric.length;
    if (totalLength <= 0.0) return;
    final visibleLength = totalLength * progress.clamp(0.0, 1.0);
    final visiblePath = metric.extractPath(0.0, visibleLength);

    canvas.drawPath(
      visiblePath,
      Paint()
        ..color = _RouteTokens.route
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.5
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..isAntiAlias = true,
    );

    // Draw node dots that fall within the drawn portion of the path. Cumulative
    // distance along the path to each node determines visibility, so dots
    // appear as the line reaches them.
    double cumulativeDistance = 0.0;
    final dot = Paint()..color = _RouteTokens.route;
    for (var i = 0; i < canvasPoints.length; i++) {
      if (i > 0) {
        cumulativeDistance += (canvasPoints[i] - canvasPoints[i - 1]).distance;
      }
      if (cumulativeDistance <= visibleLength) {
        canvas.drawCircle(canvasPoints[i], 3.5, dot);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _RoutePathPainter old) =>
      old.svgPoints != svgPoints || old.progress != progress;
}

/// A labelled marker pinned to a point on the map canvas.
class _MapPoint extends StatelessWidget {
  final double left;
  final double top;
  final String label;
  final Color color;

  const _MapPoint({
    required this.left,
    required this.top,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: left,
      top: top,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              color: Colors.black,
              fontSize: 10,
              fontWeight: FontWeight.w700,
              background: Paint()
                ..style = PaintingStyle.stroke
                ..color = Colors.white
                ..strokeWidth = 3,
            ),
          ),
          const SizedBox(height: 4),
          Container(
            width: 14,
            height: 14,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 2.5),
            ),
          ),
        ],
      ),
    );
  }
}

/// A moving simulated marker on the map canvas. Visually distinct from the
/// static start/destination markers and clearly labelled as a simulation.
class _SimulatedMapPoint extends StatelessWidget {
  final double left;
  final double top;
  final String label;
  final Color color;

  const _SimulatedMapPoint({
    required this.left,
    required this.top,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: left,
      top: top,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              color: Colors.black,
              fontSize: 9,
              fontWeight: FontWeight.w700,
              background: Paint()
                ..style = PaintingStyle.stroke
                ..color = Colors.white
                ..strokeWidth = 3,
            ),
          ),
          const SizedBox(height: 4),
          Container(
            width: 16,
            height: 16,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 2.5),
            ),
          ),
        ],
      ),
    );
  }
}

/// Route information panel: start, destination, distance, ordered steps.
class _RoutePanel extends StatelessWidget {
  final NavigationService service;
  final SvgCampusZone zone;
  final SvgCampusNode startNode;
  final SvgCampusRoute route;

  const _RoutePanel({
    required this.service,
    required this.zone,
    required this.startNode,
    required this.route,
  });

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(20, 12, 20, 26 + bottomInset),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
        boxShadow: [BoxShadow(color: Colors.black12, blurRadius: 8, offset: Offset(0, -2))],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Center(child: _RouteHandle()),
          const SizedBox(height: 10),
          _infoRow(context, 'Starting location',
              '${_nodeDisplay(startNode)} (${startNode.id})'),
          _infoRow(context, 'Destination', '${zone.displayName} (${route.nodeIds.last})'),
          _infoRow(
            context,
            'Total route distance',
            '${route.totalDistance.roundToDistanceString()} map units',
            note: 'Distances are taken from navigation_graph.json (SVG '
                'coordinate space), not real-world meters.',
          ),
          _infoRow(
            context,
            'Graph path',
            '${route.nodeIds.length} connected nodes, ${route.edges.length} pathway segments',
          ),
          const SizedBox(height: 14),
          const Text(
            'Ordered navigation steps',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          ..._buildSteps(context),
        ],
      ),
    );
  }

  Widget _infoRow(BuildContext context, String label, String value, {String? note}) {
    final children = <Widget>[
      Text(label, style: TextStyle(color: Colors.black54, fontSize: 12)),
      const SizedBox(height: 2),
      Row(
        children: [
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      if (note != null) ...[
        const SizedBox(height: 4),
        Text(note, style: TextStyle(fontSize: 11, color: Colors.black54)),
      ],
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }

  List<Widget> _buildSteps(BuildContext context) {
    final widgets = <Widget>[];
    for (var i = 0; i < route.nodeIds.length - 1; i++) {
      final from = service.svgNode(route.nodeIds[i])!;
      final to = service.svgNode(route.nodeIds[i + 1])!;
      final edge = route.edges[i];
      final floorChange = from.floorId != to.floorId;
      widgets.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 22,
                height: 22,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: _RouteTokens.route.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                  border: Border.all(color: _RouteTokens.route, width: 1.5),
                ),
                child: Text(
                  '${i + 1}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: _RouteTokens.route,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${from.id} → ${to.id}',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      '${edge.distance.roundToDistanceString()} map units${edge.accessible ? ' · accessible' : ''}',
                      style: TextStyle(fontSize: 11, color: Colors.black54),
                    ),
                    if (floorChange)
                      Text(
                        'Floor change: ${from.floorId} → ${to.floorId}',
                        style: TextStyle(
                          fontSize: 11,
                          color: _RouteTokens.destination,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }
    return widgets;
  }

  static String _nodeDisplay(SvgCampusNode node) =>
      'Building ${node.buildingId} · Floor ${SvgCampusZone.floorLabel(node.floorId)}';
}

/// Grey drag handle at the top of the route panel.
class _RouteHandle extends StatelessWidget {
  const _RouteHandle();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 22,
      height: 4,
      decoration: BoxDecoration(
        color: _RouteTokens.sheetHandle,
        borderRadius: BorderRadius.circular(2),
      ),
    );
  }
}

/// Format a graph distance for display.
extension on double {
  String roundToDistanceString() => '${round()}';
}
