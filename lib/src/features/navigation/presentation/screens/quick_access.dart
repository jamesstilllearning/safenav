/// SAFENAV CAVITE - Quick Access screen.
///
/// Destination selection screen for the campus navigation system.
///
/// Renders the campus navigation graph (`assets/maps/navigation/navigation_graph.svg`)
/// and lets the user pick a destination zone (building · floor) derived from the
/// actual graph data. Tapping Route validates the selection and opens the route
/// screen, passing the destination's actual unique identifier.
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

/// Design tokens for the Quick Access screen.
class _QuickAccessTokens {
  const _QuickAccessTokens._();
  static const Color mapBackground = Color(0xFFCCFAFF);
  static const Color sheetHandle = Color(0xFF5D5D5D);
  static const Color text = Colors.black;
  static const Color muted = Color(0xFF5D5D5D);
  static const Color blue = Color(0xFF0720C0);
}

/// Quick Access screen - destination selection.
class QuickAccessScreen extends ConsumerStatefulWidget {
  const QuickAccessScreen({super.key});

  @override
  ConsumerState<QuickAccessScreen> createState() => _QuickAccessScreenState();
}

class _QuickAccessScreenState extends ConsumerState<QuickAccessScreen> {
  final TransformationController _controller = TransformationController();
  String? _selectedZoneId;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _selectZone(String zoneId) => setState(() => _selectedZoneId = zoneId);

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: Colors.redAccent),
    );
  }

  /// Validates the selected destination against the actual graph data and,
  /// when valid, retains it and opens the route screen.
  void _onRoute(BuildContext context, NavigationService service, List<SvgCampusZone> zones) {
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
    final colorScheme = Theme.of(context).colorScheme;
    final graphAsync = ref.watch(navigationSvgGraphProvider);
    final zonesAsync = ref.watch(navigationGraphDestinationsProvider);

    return Scaffold(
      backgroundColor: _QuickAccessTokens.mapBackground,
      body: Column(
        children: [
          // Header: back to the campus map
          SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                children: [
                  AppIconButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: Icons.arrow_back,
                    tooltip: 'Back to campus map',
                    semanticLabel: 'Back to campus map',
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Quick Access',
                      style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Map + destination list
          Expanded(
            child: switch (graphAsync) {
              AsyncData(value: final service) => switch (zonesAsync) {
                  AsyncData(value: final zones) =>
                      _buildMapAndList(context, service, zones, colorScheme),
                  AsyncError(value: final error) =>
                      _buildErrorView(context, 'Failed to load destinations: $error'),
                  _ => const Center(child: CircularProgressIndicator()),
                },
              AsyncError(value: final error) =>
                  _buildErrorView(context, 'Failed to load campus map: $error'),
              _ => const Center(child: CircularProgressIndicator()),
            },
          ),
        ],
      ),
    );
  }

  Widget _buildMapAndList(
    BuildContext context,
    NavigationService service,
    List<SvgCampusZone> zones,
    ColorScheme colorScheme,
  ) {
    final selectedZone = zones.firstWhereOrNull((z) => z.id == _selectedZoneId);
    final highlightNodes = selectedZone == null
        ? <SvgCampusNode>[]
        : service.svgNodesInZone(selectedZone.buildingId, selectedZone.floorId);

    return Column(
      children: [
        Expanded(
          child: CampusGraphMap(
            controller: _controller,
            overlayPainter: _ZoneHighlightPainter(nodes: highlightNodes),
          ),
        ),
        // Destination panel
        _DestinationPanel(
          zones: zones,
          selectedZoneId: _selectedZoneId,
          onSelect: _selectZone,
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: AppFilledButton(
            onPressed: _selectedZoneId == null
                ? null
                : () => _onRoute(context, service, zones),
            label: selectedZone == null
                ? 'Route'
                : 'Route to ${selectedZone.displayName}',
            semanticLabel: 'Route to ${selectedZone?.displayName ?? 'no destination'}',
            isDisabled: _selectedZoneId == null,
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(16, 8, 16, 26 + MediaQuery.paddingOf(context).bottom),
          child: Text(
            'Tap a destination to select it, then Route. The destination identifier '
            'is passed to the route screen.',
            style: TextStyle(color: _QuickAccessTokens.muted, fontSize: 11),
            textAlign: TextAlign.center,
          ),
        ),
      ],
    );
  }

  Widget _buildErrorView(BuildContext context, String message) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 48, color: Colors.red),
            const SizedBox(height: 8),
            Text(message, style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: 16),
            AppTextButton(
              onPressed: () => Navigator.of(context).maybePop(),
              label: 'Back to campus map',
            ),
          ],
        ),
      );
}

/// Selection panel listing the destination zones available on the graph.
class _DestinationPanel extends StatelessWidget {
  final List<SvgCampusZone> zones;
  final String? selectedZoneId;
  final ValueChanged<String> onSelect;

  const _DestinationPanel({
    required this.zones,
    required this.selectedZoneId,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
        boxShadow: [BoxShadow(color: Colors.black12, blurRadius: 8, offset: Offset(0, -2))],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Center(
            child: _MapHandle(),
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Text(
                  'Destination',
                  style: TextStyle(
                    color: _QuickAccessTokens.text,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: 280),
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: zones.length,
              itemBuilder: (context, index) {
                final zone = zones[index];
                final selected = zone.id == selectedZoneId;
                return ListTile(
                  leading: const Icon(Icons.location_on, size: 20),
                  title: Text(
                    zone.displayName,
                    style: TextStyle(
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                  subtitle: Text(
                    '${zone.nodeCount} pathway node${zone.nodeCount == 1 ? '' : 's'} · ${zone.buildingId}',
                    style: TextStyle(color: _QuickAccessTokens.muted, fontSize: 12),
                  ),
                  selected: selected,
                  selectedTileColor: colorScheme.primaryContainer.withValues(alpha: 0.25),
                  tileColor: selected
                      ? colorScheme.primaryContainer.withValues(alpha: 0.1)
                      : null,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  onTap: () => onSelect(zone.id),
                );
              },
            ),
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'Selected zone nodes are highlighted on the graph.',
              style: TextStyle(color: _QuickAccessTokens.muted, fontSize: 11),
            ),
          ),
        ],
      ),
    );
  }
}

/// Grey drag handle at the top of the destination panel.
class _MapHandle extends StatelessWidget {
  const _MapHandle();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 22,
      height: 4,
      decoration: BoxDecoration(
        color: _QuickAccessTokens.sheetHandle,
        borderRadius: BorderRadius.circular(2),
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
