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
/// every size measured from the exported 2x image:
///
///   title        24sp ExtraBold, line box starts 29dp from the frame top
///   search bar   360 x 48 at (17, 79)           #EEE7E7, 12dp corners
///   map          362 x 387 at (16, 131)         4dp below the search bar
///   panel        393 x 204 at (0, 550)          #EEE7E7, 25dp corners, 32dp below the map
///     "Destination"  15sp SemiBold #5D5D5D, x = 20, 16dp from the panel top
///     hint           10sp Bold #5D5D5D, x = 78.5, 64dp from the panel top
///     Route button   165 x 48 #0720C0, 98dp from the panel top
///     footer text    10sp Bold #5D5D5D, centred, 170dp from the panel top
///
/// Selecting a destination (as the Figma copy says: "Tap a destination to select
/// it"): tap the map near a destination, or type its name in the search bar and
/// submit. The selected zone's pathway nodes are highlighted on the graph.
///
/// The bottom navigation bar belongs to the app shell, not this screen.
///
/// Data gap: the current-location marker follows the Figma position
/// ([_kLocationMarker], in map-canvas fractions) and is NOT derived from GPS. Set
/// [_kShowIllustrativeLocation] to false to hide it (e.g. if the map already
/// draws one).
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
  static const Color markerDot = Color(0xFF0020EE);
  static const Color markerHalo = Color(0xFF8AF2FE);
}

/// Set to false to hide the Figma-positioned current-location marker.
const bool _kShowIllustrativeLocation = true;

/// Marker centre as a fraction of the 362 x 387 map canvas:
/// (200 - 16, 265 - 131) / (362, 387) in the Figma frame.
const Offset _kLocationMarker = Offset(184 / 362, 134 / 387);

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

    // Figma: title line box starts 29dp from the frame top. The frame has no
    // status bar, so offset from the system inset (min 24dp = Android status bar).
    final safeTop = MediaQuery.paddingOf(context).top;
    final titleTop = (safeTop < 24 ? 24.0 : safeTop) + 5;

    final selectedZone = zones?.firstWhereOrNull((z) => z.id == _selectedZoneId);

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
                  fontWeight: FontWeight.w800,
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
                child: _buildMap(service, zones, selectedZone),
              ),
            ),
            const SizedBox(height: 32),

            // Destination panel: 393 x 204
            _DestinationPanel(
              onRoute: () => _onRoute(service, zones),
              routeLabel: selectedZone == null
                  ? 'Route'
                  : 'Route to ${selectedZone.displayName}',
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMap(
    NavigationService? service,
    List<SvgCampusZone>? zones,
    SvgCampusZone? selectedZone,
  ) {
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

    final highlightNodes = selectedZone == null
        ? <SvgCampusNode>[]
        : service.svgNodesInZone(selectedZone.buildingId, selectedZone.floorId);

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
                      overlayPainter: _ZoneHighlightPainter(nodes: highlightNodes),
                    ),
                  ),
                ),
                if (_kShowIllustrativeLocation)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: AnimatedBuilder(
                        animation: _controller,
                        builder: (context, _) {
                          // Follow the map's zoom / pan.
                          final scenePoint = Offset(
                            _kLocationMarker.dx * size.width,
                            _kLocationMarker.dy * size.height,
                          );
                          final p = MatrixUtils.transformPoint(
                            _controller.value,
                            scenePoint,
                          );
                          return Stack(
                            clipBehavior: Clip.none,
                            children: [
                              Positioned(
                                left: p.dx - 15,
                                top: p.dy - 15,
                                child: const _LocationMarker(),
                              ),
                            ],
                          );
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
}

// -----------------------------------------------------------------------
// Helper widgets
// -----------------------------------------------------------------------

/// Search bar: 360 x 48dp, #EEE7E7, 12dp corners. 18dp icon centred 19dp from
/// the left edge, 16sp hint starting 44dp from the left edge (#5D5D5D).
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
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          const SizedBox(width: 10),
          const Icon(Icons.search, size: 18, color: _QuickAccessTokens.grey),
          const SizedBox(width: 16),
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

/// Destination panel: 393 x 204dp, #EEE7E7, 25dp corners.
class _DestinationPanel extends StatelessWidget {
  final VoidCallback onRoute;
  final String routeLabel;

  const _DestinationPanel({required this.onRoute, required this.routeLabel});

  @override
  Widget build(BuildContext context) {
    const hintStyle = TextStyle(
      color: _QuickAccessTokens.grey,
      fontSize: 10,
      fontWeight: FontWeight.w700,
      height: 1.2,
    );

    return Container(
      width: double.infinity,
      height: 204,
      decoration: BoxDecoration(
        color: _QuickAccessTokens.surface,
        borderRadius: BorderRadius.circular(25),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 15.5),
          const Padding(
            padding: EdgeInsets.only(left: 20),
            child: Text(
              'Destination',
              style: TextStyle(
                color: _QuickAccessTokens.grey,
                fontSize: 15,
                fontWeight: FontWeight.w600,
                height: 1.2,
              ),
            ),
          ),
          const SizedBox(height: 30.5),
          // Figma copy, kept verbatim (including "will be highlights").
          const Padding(
            padding: EdgeInsets.only(left: 78.5, right: 8),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                'Select a destination, your pathway will be highlights.',
                maxLines: 1,
                style: hintStyle,
              ),
            ),
          ),
          const SizedBox(height: 22),
          Center(child: _RouteButton(onTap: onRoute, semanticLabel: routeLabel)),
          const SizedBox(height: 24),
          const Center(
            child: Text(
              'Tap a destination to select it, then route.',
              maxLines: 1,
              style: hintStyle,
            ),
          ),
        ],
      ),
    );
  }
}

/// Route button: 165 x 48dp, #0720C0, 24sp ExtraBold white label.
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
            width: 165,
            height: 48,
            child: Center(
              child: Text(
                'Route',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  height: 1.0,
                ),
              ),
            ),         
          ),
        ),
      ),
    );
  }
}

/// Current-location marker: 30dp cyan halo, 16dp white ring, 10dp blue dot.
class _LocationMarker extends StatelessWidget {
  const _LocationMarker();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 30,
      height: 30,
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        color: _QuickAccessTokens.markerHalo,
        shape: BoxShape.circle,
      ),
      child: Container(
        width: 16,
        height: 16,
        alignment: Alignment.center,
        decoration: const BoxDecoration(
          color: Colors.white,
          shape: BoxShape.circle,
        ),
        child: Container(
          width: 10,
          height: 10,
          decoration: const BoxDecoration(
            color: _QuickAccessTokens.markerDot,
            shape: BoxShape.circle,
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

/// Highlights the nodes of the selected destination zone on the graph canvas.
class _ZoneHighlightPainter extends CustomPainter {
  final List<SvgCampusNode> nodes;

  const _ZoneHighlightPainter({required this.nodes});

  @override
  void paint(Canvas canvas, Size size) {
    if (nodes.isEmpty) return;
    final fill = Paint()..color = _QuickAccessTokens.blue;
    final halo = Paint()
      ..color = _QuickAccessTokens.blue
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.0;
    for (final node in nodes) {
      final point = mapSvgPointToCanvas(
        Offset(node.x, node.y),
        size,
        kNavigationGraphViewBox,
      );
      canvas.drawCircle(point, 8, halo);
      canvas.drawCircle(point, 4.5, fill);
    }
  }

  @override
  bool shouldRepaint(covariant _ZoneHighlightPainter old) => old.nodes != nodes;
}