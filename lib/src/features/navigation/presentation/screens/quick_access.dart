/// SAFENAV CAVITE - Quick Access screen.
///
/// Destination selection screen for the campus navigation system.
///
/// Renders the campus navigation graph (`assets/maps/navigation/navigation_graph.svg`)
/// and lets the user pick a destination zone (building · floor) derived from the
/// actual graph data. Tapping Route validates the selection and opens the route
/// screen, passing the destination's actual unique identifier.
///
/// Layout follows the Figma "Navigate" (Quick Access) frame, 393 x 852dp, with
/// every size measured from the exported 2x image (finalroute.png):
///
///   title        24sp bold, line box starts 29dp from the frame top
///   search bar   360 x 48 at (17, 79)           #EEE7E7, 10dp corners
///   map          362 x 387 at (16, 131)         4dp below the search bar
///   panel        362 x 229 at (16, 528)         #EEE7E7, 26dp corners, 10dp below the map
///     "From:" row    field 165 x 24 at (114, 560)   white pill, 8sp bold #5D5D5D
///     "To:" row      field 165 x 24 at (114, 597)   white pill, 8sp bold #5D5D5D
///     Route button   165 x 48 at (116, 644)         #0720C0, 24sp bold white
///     footer text    10sp bold #5D5D5D, centred, 186dp from the panel top
///
/// Selecting a destination (as the Figma copy says: "Tap a destination to select
/// it, then route."): tap the map near a destination, or type its name in the
/// search bar and submit. The selected zone's pathway nodes are highlighted on
/// the graph and its name is shown in the "To:" field.
///
/// The "From:" field is tappable and opens the starting-location selection
/// screen, where the user picks a graph node as their route origin. When both a
/// start node and a destination zone are selected, the pathway between them is
/// computed with Dijkstra's algorithm and drawn on the map.
///
/// The bottom navigation bar belongs to the app shell, not this screen.
library;

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/services/navigation_service.dart';
import '../providers/navigation_providers.dart';
import '../../../../core/router/app_routes.dart';
import '../../../../shared/widgets/widgets.dart';
import 'widgets/campus_graph_map.dart';

/// Design tokens sampled from the Figma export.
class _QuickAccessTokens {
  const _QuickAccessTokens._();

  static const Color background = Colors.white;
  static const Color surface = Color(0xFFEEE7E7); // search bar + panel
  static const Color grey = Color(0xFF5D5D5D); // icon, hint, panel text
  static const Color text = Colors.black;
  static const Color mapFrame = Color(0xFFD9D9D9); // behind the graph (roads)
  static const Color blue = Color(0xFF0720C0); // Route button, node highlight
  static const Color startGreen = Color(0xFF008000); // From marker
}

/// Figma copy for the From / To fields (kept verbatim, including "desire").
const String _kCurrentLocationText = 'Your current location';
const String _kDestinationPlaceholder = 'Your desire location';

/// Max distance (map-canvas dp) between a tap and a zone node for the tap to
/// select that zone.
const double _kTapSelectRadius = 80;

/// Quick Access screen - destination selection.
class QuickAccessScreen extends ConsumerStatefulWidget {
  const QuickAccessScreen({super.key});

  @override
  ConsumerState<QuickAccessScreen> createState() => _QuickAccessScreenState();
}

class _QuickAccessScreenState extends ConsumerState<QuickAccessScreen> {
  final TransformationController _controller = TransformationController();
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  String? _selectedZoneId;

  @override
  void dispose() {
    _controller.dispose();
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _selectZone(SvgCampusZone zone) {
    _searchFocus.unfocus();
    setState(() {
      _selectedZoneId = zone.id;
      _searchController.text = zone.displayName;
    });
  }

  void _clearSelection() {
    _searchController.clear();
    _searchFocus.unfocus();
    setState(() => _selectedZoneId = null);
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: Colors.redAccent),
    );
  }

  /// Search bar submit: selects the first zone whose name or building id
  /// contains the query.
  void _onSearchSubmit(String query, List<SvgCampusZone>? zones) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return;
    if (zones == null) {
      _showError('Campus destinations are still loading.');
      return;
    }
    final match = zones.firstWhereOrNull(
      (z) => z.displayName.toLowerCase().contains(q) || z.buildingId.toLowerCase().contains(q),
    );
    if (match == null) {
      _showError('No matching destination for "$query"');
      return;
    }
    _selectZone(match);
  }

  /// Map tap: selects the zone whose pathway nodes are nearest to the tap
  /// (within [_kTapSelectRadius]). Accounts for the current zoom / pan.
  void _onMapTap(
    Offset localPosition,
    Size size,
    NavigationService service,
    List<SvgCampusZone> zones,
  ) {
    final scenePoint = _controller.toScene(localPosition);
    SvgCampusZone? best;
    var bestDistance = _kTapSelectRadius;
    for (final zone in zones) {
      for (final node in service.svgNodesInZone(zone.buildingId, zone.floorId)) {
        final point = mapSvgPointToCanvas(
          Offset(node.x, node.y),
          size,
          kNavigationGraphViewBox,
        );
        final distance = (point - scenePoint).distance;
        if (distance < bestDistance) {
          bestDistance = distance;
          best = zone;
        }
      }
    }
    if (best != null) _selectZone(best);
  }

  /// Opens the starting-location selection screen so the user can pick a graph
  /// node as their "From" point. When the user confirms a node there,
  /// [selectedSvgStartNodeIdProvider] is updated and this screen rebuilds to
  /// show it in the "From:" field and draw the pathway.
  Future<void> _selectStartingLocation(BuildContext context) async {
    await context.push(AppRoutes.startSelectionRoute);
  }

  /// Computes the shortest pathway from the selected start node to the closest
  /// node inside the destination zone. Returns null when no start node is
  /// selected, the graph isn't built, or no connected path exists.
  SvgCampusRoute? _computeRouteToDestination(
    NavigationService service,
    SvgCampusZone zone,
  ) {
    final startNodeId = ref.read(selectedSvgStartNodeIdProvider);
    if (startNodeId == null) return null;
    return service.computeSvgRouteToZone(
      startNodeId: startNodeId,
      buildingId: zone.buildingId,
      floorId: zone.floorId,
    );
  }

  /// Validates the selected destination against the actual graph data and,
  /// when valid, retains it and opens the route screen.
  void _onRoute(NavigationService? service, List<SvgCampusZone>? zones) {
    if (service == null || zones == null) {
      _showError('Campus map is still loading.');
      return;
    }

    final zoneId = _selectedZoneId;
    if (zoneId == null) {
      _showError('Please select a destination before tapping Route.');
      return;
    }

    final zone = zones.firstWhereOrNull((z) => z.id == zoneId);
    if (zone == null) {
      _showError('Invalid destination selected.');
      return;
    }

    final nodes = service.svgNodesInZone(zone.buildingId, zone.floorId);
    if (nodes.isEmpty) {
      _showError('Destination "$zoneId" has no nodes in the campus graph.');
      return;
    }

    // Retain the selected destination for the route screen.
    ref.read(selectedNavigationDestinationZoneProvider.notifier).state = zoneId;
    context.push(AppRoutes.navigationRouteRoute(zoneId));
  }

  @override
  Widget build(BuildContext context) {
    final graphAsync = ref.watch(navigationSvgGraphProvider);
    final zonesAsync = ref.watch(navigationGraphDestinationsProvider);
    final service = graphAsync.value;
    final zones = zonesAsync.value;
    final startNodeId = ref.watch(selectedSvgStartNodeIdProvider);

    // Figma: title line box starts 29dp from the frame top. The frame has no
    // status bar, so offset from the system inset (min 24dp = Android status bar).
    final safeTop = MediaQuery.paddingOf(context).top;
    final titleTop = (safeTop < 24 ? 24.0 : safeTop) + 5;

    final selectedZone = zones?.firstWhereOrNull((z) => z.id == _selectedZoneId);
    final startNode =
        startNodeId != null && service != null ? service.svgNode(startNodeId) : null;

    // Compute the pathway route when both a start node ("From") and a
    // destination zone ("To") are selected.
    SvgCampusRoute? route;
    List<Offset> routePoints = const <Offset>[];
    if (startNodeId != null && selectedZone != null && service != null) {
      route = _computeRouteToDestination(service, selectedZone);
      if (route != null && route.nodeIds.isNotEmpty) {
        routePoints = route.nodeIds
            .map((id) => service.svgNode(id)!)
            .map((node) => Offset(node.x, node.y))
            .toList();
      }
    }

    // Nodes of the selected destination zone for zone highlighting (shown when
    // no route path is drawn yet, i.e. when only "To" is selected).
    final zoneHighlightNodes = selectedZone == null || service == null
        ? <SvgCampusNode>[]
        : service.svgNodesInZone(selectedZone.buildingId, selectedZone.floorId);

    return Scaffold(
      backgroundColor: _QuickAccessTokens.background,
      resizeToAvoidBottomInset: false,
      body: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.only(bottom: 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Title: 24sp, line box 28.8dp
            Padding(
              padding: EdgeInsets.fromLTRB(16, titleTop, 16, 0),
              child: const Text(
                'Navigate',
                style: TextStyle(
                  color: _QuickAccessTokens.text,
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                ),
              ),
            ),
            const SizedBox(height: 21.2), // search bar top = title top + 50

            // Search bar: 360 x 48
            Padding(
              padding: const EdgeInsets.fromLTRB(17, 0, 16, 0),
              child: _SearchBar(
                controller: _searchController,
                focusNode: _searchFocus,
                onChanged: (_) => setState(() {}),
                onSubmitted: (query) => _onSearchSubmit(query, zones),
                onClear: _clearSelection,
              ),
            ),
            const SizedBox(height: 4),

            // Map: 362 x 387 at x = 16
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 15, 0),
              child: AspectRatio(
                aspectRatio: 362 / 387,
                child: _buildMap(
                  service: service,
                  zones: zones,
                  selectedZone: selectedZone,
                  startNode: startNode,
                  route: route,
                  routePoints: routePoints,
                  zoneHighlightNodes: zoneHighlightNodes,
                ),
              ),
            ),
            const SizedBox(height: 10),

            // From / To / Route panel: 362 x 229 at x = 16
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 15, 0),
              child: _RoutePanel(
                fromText: startNode != null
                    ? 'Building ${startNode.buildingId} · Floor ${SvgCampusZone.floorLabel(startNode.floorId)}'
                    : _kCurrentLocationText,
                fromOnTap: service == null ? null : () => _selectStartingLocation(context),
                toText: selectedZone?.displayName ?? _kDestinationPlaceholder,
                toOnTap: _clearSelection,
                onRoute: () => _onRoute(service, zones),
                routeLabel: selectedZone == null
                    ? 'Route'
                    : 'Route to ${selectedZone.displayName}',
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMap({
    required NavigationService? service,
    required List<SvgCampusZone>? zones,
    required SvgCampusZone? selectedZone,
    required SvgCampusNode? startNode,
    required SvgCampusRoute? route,
    required List<Offset> routePoints,
    required List<SvgCampusNode> zoneHighlightNodes,
  }) {
    final graphAsync = ref.watch(navigationSvgGraphProvider);
    final zonesAsync = ref.watch(navigationGraphDestinationsProvider);

    if (graphAsync.hasError) {
      return _MapMessage(
        message: 'Failed to load campus map: ${graphAsync.error}',
        onBack: () => Navigator.of(context).maybePop(),
      );
    }
    if (zonesAsync.hasError) {
      return _MapMessage(
        message: 'Failed to load destinations: ${zonesAsync.error}',
        onBack: () => Navigator.of(context).maybePop(),
      );
    }
    if (service == null || zones == null) {
      return const ColoredBox(
        color: _QuickAccessTokens.mapFrame,
        child: Center(child: CircularProgressIndicator()),
      );
    }

    // Decide what to highlight on the graph:
    // - When a route path exists, highlight the route's nodes.
    // - Otherwise, when only a destination zone is selected, highlight that
    //   zone's nodes (the existing behaviour).
    final highlightNodeIds = <String>{};
    final nodePositions = <String, Offset>{};
    if (route != null && routePoints.isNotEmpty) {
      for (final id in route.nodeIds) {
        final node = service.svgNode(id);
        if (node != null) {
          nodePositions[id] = Offset(node.x, node.y);
          highlightNodeIds.add(id);
        }
      }
    } else {
      for (final node in zoneHighlightNodes) {
        nodePositions[node.id] = Offset(node.x, node.y);
        highlightNodeIds.add(node.id);
      }
    }

    // Route path overlay painter (drawn when both From and To are selected).
    final routePathPainter = route != null && routePoints.length >= 2
        ? _RoutePathPainter(svgPoints: routePoints)
        : null;

    return ColoredBox(
      color: _QuickAccessTokens.mapFrame,
      child: ClipRect(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final size = constraints.biggest;
            return Stack(
              children: [
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (details) =>
                        _onMapTap(details.localPosition, size, service, zones),
                    child: CampusGraphMap(
                      controller: _controller,
                      overlayPainter: routePathPainter,
                      nodePositions: nodePositions.isEmpty ? null : nodePositions,
                      highlightNodeIds:
                          highlightNodeIds.isEmpty ? null : highlightNodeIds,
                      markersBuilder: (canvasSize) {
                        final markers = <Widget>[];

                        // "From" marker: green circle at the selected start node.
                        if (startNode != null) {
                          final startPoint = mapSvgPointToCanvas(
                            Offset(startNode.x, startNode.y),
                            canvasSize,
                            kNavigationGraphViewBox,
                          );
                          markers.add(
                            _MapPoint(
                              left: startPoint.dx - 10,
                              top: startPoint.dy - 10,
                              label: 'From',
                              color: _QuickAccessTokens.startGreen,
                            ),
                          );
                        }

                        // "To" marker: blue circle at the destination end of the
                        // route path (or at the zone's nearest node).
                        final toPoint = routePoints.isNotEmpty
                            ? routePoints.last
                            : (selectedZone != null
                                ? _zoneRepresentativePoint(service, selectedZone)
                                : null);
                        if (toPoint != null) {
                          final canvasPoint = mapSvgPointToCanvas(
                            toPoint,
                            canvasSize,
                            kNavigationGraphViewBox,
                          );
                          markers.add(
                            _MapPoint(
                              left: canvasPoint.dx - 10,
                              top: canvasPoint.dy - 10,
                              label: 'To',
                              color: _QuickAccessTokens.blue,
                            ),
                          );
                        }

                        return markers;
                      },
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// Returns a representative SVG point for a zone (the first node's position),
  /// used to place the "To" marker when no route path is computed yet.
  Offset? _zoneRepresentativePoint(
    NavigationService service,
    SvgCampusZone zone,
  ) {
    final nodes = service.svgNodesInZone(zone.buildingId, zone.floorId);
    if (nodes.isEmpty) return null;
    return Offset(nodes.first.x, nodes.first.y);
  }
}

// -----------------------------------------------------------------------
// Helper widgets
// -----------------------------------------------------------------------

/// Search bar: 360 x 48dp, #EEE7E7, 10dp corners. 16dp icon centred 18.75dp
/// from the left edge, 16sp hint starting 43.5dp from the left edge (#5D5D5D).
class _SearchBar extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClear;

  const _SearchBar({
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    required this.onSubmitted,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 48,
      decoration: BoxDecoration(
        color: _QuickAccessTokens.surface,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          const SizedBox(width: 10.75),
          const Icon(Icons.search, size: 16, color: _QuickAccessTokens.grey),
          const SizedBox(width: 16.5),
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              textInputAction: TextInputAction.search,
              cursorColor: _QuickAccessTokens.text,
              style: const TextStyle(color: _QuickAccessTokens.text, fontSize: 16),
              decoration: const InputDecoration.collapsed(
                hintText: 'Search room, building, or facility',
                hintStyle: TextStyle(color: _QuickAccessTokens.grey, fontSize: 16),
              ),
              onChanged: onChanged,
              onSubmitted: onSubmitted,
            ),
          ),
          if (controller.text.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.clear, size: 18, color: _QuickAccessTokens.grey),
              tooltip: 'Clear search',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
              onPressed: onClear,
            )
          else
            const SizedBox(width: 12),
        ],
      ),
    );
  }
}

/// From / To / Route panel: 362 x 229dp, #EEE7E7, 26dp corners.
///
/// Vertical rhythm (dp from the panel top): From field 32 -> 56, To field
/// 69 -> 93, Route button 116 -> 164, footer line box 186 -> 198.
///
/// [fromOnTap], when non-null, makes the "From:" row tappable so the user can
/// pick a starting location. [toOnTap], when non-null, makes the "To:" row
/// tappable (used to clear the current destination selection).
class _RoutePanel extends StatelessWidget {
  final String fromText;
  final VoidCallback? fromOnTap;
  final String toText;
  final VoidCallback? toOnTap;
  final VoidCallback onRoute;
  final String routeLabel;

  const _RoutePanel({
    required this.fromText,
    this.fromOnTap,
    required this.toText,
    this.toOnTap,
    required this.onRoute,
    required this.routeLabel,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      height: 229,
      decoration: BoxDecoration(
        color: _QuickAccessTokens.surface,
        borderRadius: BorderRadius.circular(26),
      ),
      child: Column(
        children: [
          const SizedBox(height: 32),
          _FieldRow(
            label: 'From:',
            value: fromText,
            textInset: 11,
            onTap: fromOnTap,
          ),
          const SizedBox(height: 13),
          _FieldRow(
            label: 'To:',
            value: toText,
            textInset: 13,
            onTap: toOnTap,
          ),
          const SizedBox(height: 23),
          // Figma: button spans x 116 -> 281 (panel x 100 -> 265).
          Padding(
            padding: const EdgeInsets.only(left: 100, right: 97),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 165),
                child: _RouteButton(onTap: onRoute, semanticLabel: routeLabel),
              ),
            ),
          ),
          const SizedBox(height: 22),
          const Text(
            'Tap a destination to select it, then route.',
            maxLines: 1,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: _QuickAccessTokens.grey,
              fontSize: 10,
              fontWeight: FontWeight.w700,
              height: 1.2,
            ),
          ),
        ],
      ),
    );
  }
}

/// "From:" / "To:" row: 11sp bold black label at x = 51 (panel), then a 165 x
/// 24dp white pill (x 98 -> 263) holding 8sp bold #5D5D5D text.
///
/// When [onTap] is non-null the pill responds to taps (e.g. to pick a starting
/// location or clear the destination).
class _FieldRow extends StatelessWidget {
  final String label;
  final String value;
  final double textInset;
  final VoidCallback? onTap;

  const _FieldRow({
    required this.label,
    required this.value,
    required this.textInset,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const SizedBox(width: 51),
        SizedBox(
          width: 47,
          child: Text(
            label,
            maxLines: 1,
            style: const TextStyle(
              color: _QuickAccessTokens.text,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              height: 1.2,
            ),
          ),
        ),
        Expanded(
          child: Semantics(
            label: '$label $value',
            excludeSemantics: true,
            child: Container(
              height: 24,
              padding: EdgeInsets.only(left: textInset, right: 8),
              alignment: Alignment.centerLeft,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.all(Radius.circular(12)),
                border: onTap != null
                    ? Border.all(color: _QuickAccessTokens.blue, width: 1)
                    : null,
              ),
              child: InkWell(
                onTap: onTap,
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _QuickAccessTokens.grey,
                    fontSize: 8,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 99),
      ],
    );
  }
}

/// Route button: 165 x 48dp, #0720C0, 24sp bold white label (Figma sets the
/// label ~2.5dp right of the button's centre).
class _RouteButton extends StatelessWidget {
  final VoidCallback onTap;
  final String semanticLabel;

  const _RouteButton({required this.onTap, required this.semanticLabel});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: _QuickAccessTokens.blue,
        clipBehavior: Clip.antiAlias,
        shape: const StadiumBorder(),
        child: InkWell(
          onTap: onTap,
          child: const SizedBox(
            width: double.infinity,
            height: 48,
            child: Center(
              child: Padding(
                padding: EdgeInsets.only(left: 5),
                child: Text(
                  'Route',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    height: 1.0,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Error message shown inside the map area when the graph cannot be loaded.
class _MapMessage extends StatelessWidget {
  final String message;
  final VoidCallback onBack;

  const _MapMessage({required this.message, required this.onBack});

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: _QuickAccessTokens.mapFrame,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 48, color: Colors.red),
              const SizedBox(height: 8),
              Text(
                message,
                style: Theme.of(context).textTheme.bodyMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              AppTextButton(onPressed: onBack, label: 'Back to campus map'),
            ],
          ),
        ),
      ),
    );
  }
}

/// A labelled marker pinned to a point on the map canvas (used for From / To).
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

/// Paints the calculated pathway route over the graph canvas, from the
/// selected start node toward the destination zone. Also draws a dot at each
/// route node.
class _RoutePathPainter extends CustomPainter {
  final List<Offset> svgPoints;

  const _RoutePathPainter({required this.svgPoints});

  @override
  void paint(Canvas canvas, Size size) {
    if (svgPoints.length < 2) return;

    final canvasPoints = svgPoints
        .map((p) => mapSvgPointToCanvas(p, size, kNavigationGraphViewBox))
        .toList();

    // Draw the pathway line.
    final fullPath = Path()
      ..moveTo(canvasPoints.first.dx, canvasPoints.first.dy);
    for (final point in canvasPoints.skip(1)) {
      fullPath.lineTo(point.dx, point.dy);
    }
    canvas.drawPath(
      fullPath,
      Paint()
        ..color = _QuickAccessTokens.blue
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.5
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..isAntiAlias = true,
    );

    // Draw a dot at each route node so the pathway is easy to follow.
    final dot = Paint()..color = _QuickAccessTokens.blue;
    for (final p in canvasPoints) {
      canvas.drawCircle(p, 3.5, dot);
    }
  }

  @override
  bool shouldRepaint(covariant _RoutePathPainter old) =>
      old.svgPoints != svgPoints;
}
