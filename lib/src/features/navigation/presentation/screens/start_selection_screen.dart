/// SAFENAV CAVITE - Start Selection Screen.
///
/// Map-based manual starting-location selection for the SVG campus navigation
/// graph (`assets/maps/navigation/navigation_graph.json`).
///
/// The user picks a valid graph node as their starting location. The selected
/// node id is stored in [selectedSvgStartNodeIdProvider] and is later used by
/// [RouteScreen] instead of the default start node (N020). A manually selected
/// SVG starting point is a planned route origin, not the user's verified
/// physical location, so no GPS tracking is started as a result of this screen.
///
/// Room selection: after choosing a building and floor, the user can narrow the
/// starting point to a specific room. Selecting a room resolves to the nearest
/// graph node in that room's building/floor zone.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/services/navigation_service.dart';
import '../providers/navigation_providers.dart';
import '../../../../core/router/app_routes.dart';
import '../../../../shared/widgets/widgets.dart';
import '../../../map/data/models/campus_room.dart';
import '../../../map/presentation/providers/map_providers.dart';
import 'widgets/campus_graph_map.dart';

/// Canvas-pixel threshold within which a map tap resolves to a graph node.
const double _kNodeTapThreshold = 18.0;

/// Design tokens for the start selection screen.
class _StartSelectionTokens {
  const _StartSelectionTokens._();
  static const Color mapBackground = Color(0xFFCCFAFF);
  static const Color sheetHandle = Color(0xFF5D5D5D);
  static const Color selectedNode = Color(0xFF008000); // selected start node marker
}

/// Start selection screen - map-based manual starting-location selection.
class StartSelectionScreen extends ConsumerStatefulWidget {
  const StartSelectionScreen({super.key});

  @override
  ConsumerState<StartSelectionScreen> createState() => _StartSelectionScreenState();
}

class _StartSelectionScreenState extends ConsumerState<StartSelectionScreen> {
  final TransformationController _controller = TransformationController();

  Size? _canvasSize;
  String? _selectedNodeId;
  String? _filterBuildingId;
  String? _filterFloorId;
  String? _filterRoomId;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Rooms of the loaded campus map, optionally narrowed by the building/floor
  /// filters, ordered by name for stable display.
  List<CampusRoom> _filteredRooms(WidgetRef ref) {
    final roomsAsync = ref.watch(campusRoomsProvider);
    final rooms = roomsAsync.value ?? const <CampusRoom>[];
    return rooms.where((room) {
      if (_filterBuildingId != null && room.buildingId != _filterBuildingId) {
        return false;
      }
      if (_filterFloorId != null && room.floorId != _filterFloorId) {
        return false;
      }
      return true;
    }).toList()..sort((a, b) => a.displayName.compareTo(b.displayName));
  }

  /// Nodes of the loaded graph, optionally narrowed by the building/floor
  /// filters, ordered by node id for stable display.
  List<SvgCampusNode> _filteredNodes(NavigationService service) {
    return service.svgNodes.values.where((node) {
      if (_filterBuildingId != null && node.buildingId != _filterBuildingId) {
        return false;
      }
      if (_filterFloorId != null && node.floorId != _filterFloorId) {
        return false;
      }
      return true;
    }).toList()..sort((a, b) => a.id.compareTo(b.id));
  }

  /// Distinct building ids present in the (optionally filtered) graph nodes.
  List<String> _buildings(NavigationService service) {
    final ids = service.svgNodes.values.map((n) => n.buildingId).toSet().toList();
    ids.sort();
    return ids;
  }

  /// Distinct floor ids, limited to [buildingId] when a building filter is set.
  List<String> _floors(NavigationService service, {String? buildingId}) {
    final ids = service.svgNodes.values
        .where((n) => buildingId == null || n.buildingId == buildingId)
        .map((n) => n.floorId)
        .toSet()
        .toList();
    ids.sort();
    return ids;
  }

  /// Resolves a map tap to the nearest selectable graph node, or null when no
  /// node is close enough to the tapped point.
  SvgCampusNode? _nearestNode(NavigationService service, Offset canvasPoint) {
    if (_canvasSize == null) return null;
    SvgCampusNode? nearest;
    double best = _kNodeTapThreshold;
    for (final node in _filteredNodes(service)) {
      final point = mapSvgPointToCanvas(
        Offset(node.x, node.y),
        _canvasSize!,
        kNavigationGraphViewBox,
      );
      final distance = (point - canvasPoint).distance;
      if (distance < best) {
        best = distance;
        nearest = node;
      }
    }
    return nearest;
  }

  /// Resolves the selected room to the nearest graph node in its building/floor
  /// zone, and sets it as the start node. Returns null when no room is
  /// selected or no graph node exists in that zone.
  SvgCampusNode? _resolveRoomToNode(WidgetRef ref, NavigationService service) {
    if (_filterRoomId == null) return null;
    final rooms = _filteredRooms(ref);
    CampusRoom? room;
    for (final r in rooms) {
      if (r.id == _filterRoomId) {
        room = r;
        break;
      }
    }
    if (room == null) return null;

    // Convert CampusRoom floor id (e.g. 'ground_floor') to SVG zone suffix
    // (e.g. 'GF') and look up nodes in that zone.
    final svgFloorSuffix = SvgCampusZone.svgFloorSuffix(room.floorId);
    final zoneFloorId = '${room.buildingId}_$svgFloorSuffix';
    final zoneNodes = service.svgNodesInZone(room.buildingId, zoneFloorId);
    if (zoneNodes.isEmpty) return null;

    // Pick the first node in the zone as the room's representative start node.
    return zoneNodes.first;
  }

  void _clearSelection() {
    setState(() {
      _selectedNodeId = null;
      _filterRoomId = null;
    });
    ref.read(selectedSvgStartNodeIdProvider.notifier).state = null;
  }

  void _onBuildingChanged(String? value, NavigationService service) {
    setState(() {
      _filterBuildingId = value;
      // When a building filter is set, restrict floors to that building and
      // drop the floor/room filters if they no longer apply.
      if (value != null) {
        final buildingFloors = _floors(service, buildingId: value);
        if (_filterFloorId != null && !buildingFloors.contains(_filterFloorId)) {
          _filterFloorId = null;
        }
        _filterRoomId = null;
      } else {
        _filterFloorId = null;
        _filterRoomId = null;
      }
      // Drop the selection if it no longer matches the new filter so the user
      // is never left with an invalid starting node.
      if (_selectedNodeId != null) {
        final node = service.svgNode(_selectedNodeId!);
        if (node == null ||
            node.buildingId != value ||
            (_filterFloorId != null && node.floorId != _filterFloorId)) {
          _selectedNodeId = null;
          ref.read(selectedSvgStartNodeIdProvider.notifier).state = null;
        }
      }
    });
  }

  void _onFloorChanged(String? value, NavigationService service) {
    setState(() {
      _filterFloorId = value;
      _filterRoomId = null;
      if (_selectedNodeId != null) {
        final node = service.svgNode(_selectedNodeId!);
        if (node == null ||
            (_filterBuildingId != null && node.buildingId != _filterBuildingId) ||
            (value != null && node.floorId != value)) {
          _selectedNodeId = null;
          ref.read(selectedSvgStartNodeIdProvider.notifier).state = null;
        }
      }
    });
  }

  void _onRoomChanged(String? value, NavigationService service) {
    setState(() => _filterRoomId = value);
    // Resolve the room to a graph node and set it as the start node.
    if (value != null) {
      final node = _resolveRoomToNode(ref, service);
      if (node != null) {
        setState(() => _selectedNodeId = node.id);
        ref.read(selectedSvgStartNodeIdProvider.notifier).state = node.id;
      }
    } else {
      setState(() => _selectedNodeId = null);
      ref.read(selectedSvgStartNodeIdProvider.notifier).state = null;
    }
  }

  void _onConfirm(WidgetRef ref, NavigationService service) {
    final nodeId = _selectedNodeId ?? _resolveRoomToNode(ref, service)?.id;
    if (nodeId == null) return;
    final node = service.svgNode(nodeId);
    if (node == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Selected starting location is no longer a valid graph node.'),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }
    ref.read(selectedSvgStartNodeIdProvider.notifier).state = nodeId;
    if (!mounted) return;
    context.push(AppRoutes.quickAccessRoute);
  }

  @override
  Widget build(BuildContext context) {
    final graphAsync = ref.watch(navigationSvgGraphProvider);

    return switch (graphAsync) {
      AsyncData(value: final service) => _buildMapAndList(context, service),
      AsyncError(value: final error) => _buildErrorView(
            context,
            'Failed to load the campus navigation graph: $error',
          ),
      _ => const Scaffold(
          body: Center(child: CircularProgressIndicator()),
        ),
    };
  }

  Widget _buildMapAndList(BuildContext context, NavigationService service) {
    final buildings = _buildings(service);
    final floors = _floors(service, buildingId: _filterBuildingId);
    final rooms = _filteredRooms(ref);

    return Scaffold(
      backgroundColor: _StartSelectionTokens.mapBackground,
      body: Column(
        children: [
          // Header: back + title
          SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                children: [
                  AppIconButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: Icons.arrow_back,
                    tooltip: 'Back to navigation',
                    semanticLabel: 'Back to navigation screen',
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Set Starting Location',
                      style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Building, floor and room filters
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _FilterDropdown<String>(
                        label: 'Building',
                        value: _filterBuildingId,
                        items: buildings,
                        itemLabel: (id) => 'Building $id',
                        onChanged: (value) => _onBuildingChanged(value, service),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _FilterDropdown<String>(
                        label: 'Floor',
                        value: _filterFloorId,
                        items: floors,
                        itemLabel: (id) => SvgCampusZone.floorLabel(id),
                        onChanged: (value) => _onFloorChanged(value, service),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: _FilterDropdown<String>(
                        label: 'Room',
                        value: _filterRoomId,
                        items: rooms.map((r) => r.id).toList(growable: false),
                        itemLabel: (id) {
                          final room = rooms.firstWhere((r) => r.id == id);
                          return '${room.displayName} (${room.categoryDisplayName})';
                        },
                        onChanged: (value) => _onRoomChanged(value, service),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Campus graph map with node selection
          Expanded(
            child: CampusGraphMap(
              controller: _controller,
              minScale: 0.5,
              maxScale: 5.0,
              markersBuilder: (canvasSize) {
                if (_selectedNodeId == null) return <Widget>[];
                final node = service.svgNode(_selectedNodeId!);
                if (node == null) return <Widget>[];
                final point = mapSvgPointToCanvas(
                  Offset(node.x, node.y),
                  canvasSize,
                  kNavigationGraphViewBox,
                );
                return [
                  _StartNodeMarker(
                    left: point.dx - 12,
                    top: point.dy - 12,
                    node: node,
                  ),
                ];
              },
              onMapTap: (canvasPoint, _) {
                final nearest = _nearestNode(service, canvasPoint);
                if (nearest != null) {
                  setState(() {
                    _selectedNodeId = nearest.id;
                    _filterBuildingId = nearest.buildingId;
                    _filterFloorId = nearest.floorId;
                    _filterRoomId = null; // map tap clears room filter
                  });
                  ref.read(selectedSvgStartNodeIdProvider.notifier).state = nearest.id;
                }
              },
            ),
          ),

          // Selected starting location + confirm / cancel
          _SelectionBar(
            selectedNodeId: _selectedNodeId,
            service: service,
            onClear: _clearSelection,
            onCancel: () => Navigator.of(context).maybePop(),
            onConfirm: () => _onConfirm(ref, service),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorView(BuildContext context, String message) => Scaffold(
        backgroundColor: _StartSelectionTokens.mapBackground,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline, size: 48, color: Colors.red),
                const SizedBox(height: 16),
                Text(message, style: Theme.of(context).textTheme.bodyMedium),
                const SizedBox(height: 16),
                AppTextButton(
                  onPressed: () => Navigator.of(context).maybePop(),
                  label: 'Back to navigation screen',
                ),
              ],
            ),
          ),
        ),
      );
}

/// Marker pinned to the selected starting graph node.
class _StartNodeMarker extends StatelessWidget {
  final double left;
  final double top;
  final SvgCampusNode node;

  const _StartNodeMarker({
    required this.left,
    required this.top,
    required this.node,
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
            node.id,
            style: TextStyle(
              color: Colors.white,
              fontSize: 9,
              fontWeight: FontWeight.w700,
              shadows: [
                Shadow(color: Colors.black, blurRadius: 2, offset: Offset(1, 1)),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Container(
            width: 14,
            height: 14,
            decoration: BoxDecoration(
              color: _StartSelectionTokens.selectedNode,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 2.5),
            ),
          ),
        ],
      ),
    );
  }
}

/// Confirm / cancel bar shown below the map.
class _SelectionBar extends StatelessWidget {
  final String? selectedNodeId;
  final NavigationService service;
  final VoidCallback onClear;
  final VoidCallback onCancel;
  final VoidCallback onConfirm;

  const _SelectionBar({
    required this.selectedNodeId,
    required this.service,
    required this.onClear,
    required this.onCancel,
    required this.onConfirm,
  });

  @override
  Widget build(BuildContext context) {
    final node = selectedNodeId == null ? null : service.svgNode(selectedNodeId!);
    final hasSelection = selectedNodeId != null && node != null;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 30),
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
            child: _SelectionHandle(),
          ),
          const SizedBox(height: 10),
          // Selected starting location
          Text(
            'Starting location',
            style: TextStyle(
              color: Colors.black54,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  node == null
                      ? 'No node selected'
                      : '${node.id} · Building ${node.buildingId} · ${SvgCampusZone.floorLabel(node.floorId)}',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: hasSelection ? Colors.black : Colors.black54,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (hasSelection)
                AppTextButton(
                  onPressed: onClear,
                  label: 'Clear',
                  foregroundColor: Colors.redAccent,
                ),
            ],
          ),
          const SizedBox(height: 24),
          Row(
            children: [
              Expanded(
                child: AppOutlinedButton(
                  onPressed: onCancel,
                  label: 'Cancel',
                  size: ButtonSize.large,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: AppFilledButton(
                  onPressed: hasSelection ? onConfirm : null,
                  label: 'Confirm starting location',
                  size: ButtonSize.large,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Drag handle at the top of the selection bar.
class _SelectionHandle extends StatelessWidget {
  const _SelectionHandle();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 22,
      height: 4,
      decoration: BoxDecoration(
        color: _StartSelectionTokens.sheetHandle,
        borderRadius: BorderRadius.circular(2),
      ),
    );
  }
}

/// Filter dropdown for building / floor / room selection.
class _FilterDropdown<T> extends StatelessWidget {
  final String label;
  final T? value;
  final List<T> items;
  final String Function(T) itemLabel;
  final ValueChanged<T?> onChanged;

  const _FilterDropdown({
    required this.label,
    required this.value,
    required this.items,
    required this.itemLabel,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return DropdownButton<T>(
      value: value,
      isExpanded: true,
      hint: Text(label),
      items: items
          .map(
            (item) => DropdownMenuItem<T>(
              value: item,
              child: Text(
                itemLabel(item),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13),
              ),
            ),
          )
          .toList(),
      onChanged: items.isEmpty ? null : onChanged,
    );
  }
}
