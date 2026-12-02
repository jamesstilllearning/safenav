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

/// Design tokens sampled from the Figma "Start sharing location" frame
/// (393 x 852 dp, measured from the exported 2x image).
class _StartSelectionTokens {
  const _StartSelectionTokens._();
  static const Color mapBackground = Color(0xFFCCFAFF);
  static const Color surface = Color(0xFFF6F7FB); // filter pills
  static const Color pillBorder = Color(0xFFCCFAFF);
  static const Color green = Color(0xFF306632); // filter pill text
  static const Color grey = Color(0xFF5D5D5D); // subtitle, label, Cancel, chevron
  static const Color noNode = Color(0xFF9E0003); // "No node selected"
  static const Color blue = Color(0xFF0720C0); // Confirm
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
    if (nodeId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select a starting location on the map first.')),
      );
      return;
    }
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

    // Figma title line box starts 27.5dp from the frame top. The frame has no
    // status bar, so offset from the system inset (min 24dp = Android status bar).
    final safeTop = MediaQuery.paddingOf(context).top;
    final headerTop = (safeTop < 24 ? 24.0 : safeTop) + 3.5;

    return Scaffold(
      backgroundColor: Colors.white,
      body: Column(
        children: [
          // Header: "<" + title + subtitle
          Padding(
            padding: EdgeInsets.fromLTRB(0, headerTop, 16, 0),
            child: _StartHeader(onBack: () => Navigator.of(context).maybePop()),
          ),
          const SizedBox(height: 35),

          // Building, floor and room filter pills (103 x 28dp, 3dp apart; the
          // Room pill sits 2dp lower in the Figma frame)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Flexible(
                  child: _FilterPill<String>(
                    label: 'Building',
                    value: _filterBuildingId,
                    items: buildings,
                    itemLabel: (id) => 'Building $id',
                    onChanged: (value) => _onBuildingChanged(value, service),
                  ),
                ),
                const SizedBox(width: 3),
                Flexible(
                  child: _FilterPill<String>(
                    label: 'Floor',
                    value: _filterFloorId,
                    items: floors,
                    itemLabel: (id) => SvgCampusZone.floorLabel(id),
                    onChanged: (value) => _onFloorChanged(value, service),
                  ),
                ),
                const SizedBox(width: 3),
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: _FilterPill<String>(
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
                ),
              ],
            ),
          ),
          const SizedBox(height: 7),

          // Navigation map card (372dp wide, 10dp corners) with the selection
          // sheet overlapping its bottom edge.
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 11, 0),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: ClipRRect(
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(10)),
                      child: ColoredBox(
                        color: _StartSelectionTokens.mapBackground,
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
                              ref.read(selectedSvgStartNodeIdProvider.notifier).state =
                                  nearest.id;
                            }
                          },
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: _SelectionBar(
                      selectedNodeId: _selectedNodeId,
                      service: service,
                      onClear: _clearSelection,
                      onCancel: () => Navigator.of(context).maybePop(),
                      onConfirm: () => _onConfirm(ref, service),
                    ),
                  ),
                ],
              ),
            ),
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

/// Header: small "<" back glyph, 15sp bold title and 11sp semibold subtitle.
/// The title starts 27.5dp from the left edge, its line box 27.5dp from the top.
class _StartHeader extends StatelessWidget {
  final VoidCallback onBack;

  const _StartHeader({required this.onBack});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          button: true,
          label: 'Back to navigation screen',
          excludeSemantics: true,
          onTap: onBack,
          child: InkResponse(
            onTap: onBack,
            radius: 22,
            child: const SizedBox(
              width: 27,
              height: 44,
              child: Align(
                alignment: Alignment(0, -0.59), // glyph centred on the title line
                child: Text(
                  '<',
                  style: TextStyle(
                    color: Colors.black,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    height: 1.0,
                  ),
                ),
              ),
            ),
          ),
        ),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Start sharing location',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.black,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                ),
              ),
              Text(
                'confirm your route',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: _StartSelectionTokens.grey,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// White sheet over the bottom of the map: 12dp top corners, "Starting
/// Location" label, selected node (or red "No node selected") and the
/// Cancel / Confirm pill buttons (126.5 x 55.5dp, 43.5dp apart).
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
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(13.5, 15, 13.5, 37.5 + bottomInset),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Starting Location',
            style: TextStyle(
              color: _StartSelectionTokens.grey,
              fontSize: 13,
              fontWeight: FontWeight.w600,
              height: 1.2,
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
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                    color: hasSelection ? Colors.black : _StartSelectionTokens.noNode,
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
          const SizedBox(height: 25),
          Padding(
            padding: const EdgeInsets.only(left: 26.5, right: 22),
            child: Row(
              children: [
                Expanded(
                  child: _SheetPillButton(label: 'Cancel', filled: false, onTap: onCancel),
                ),
                const SizedBox(width: 43.5),
                Expanded(
                  child: _SheetPillButton(label: 'Confirm', filled: true, onTap: onConfirm),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Cancel (white, 1dp #5D5D5D border) / Confirm (#0720C0) stadium button,
/// 55.5dp tall, 15sp bold label.
class _SheetPillButton extends StatelessWidget {
  final String label;
  final bool filled;
  final VoidCallback onTap;

  const _SheetPillButton({
    required this.label,
    required this.filled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: filled ? _StartSelectionTokens.blue : Colors.white,
        clipBehavior: Clip.antiAlias,
        shape: StadiumBorder(
          side: filled
              ? BorderSide.none
              : const BorderSide(color: _StartSelectionTokens.grey),
        ),
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 55.5,
            child: Center(
              child: Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  color: filled ? Colors.white : _StartSelectionTokens.grey,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Building / floor / room filter: 103 x 28dp stadium pill (#F6F7FB, 1dp
/// #CCFAFF border) with a 12sp semibold green label and a small "v" chevron
/// centred 12.5dp from the right edge.
class _FilterPill<T> extends StatelessWidget {
  final String label;
  final T? value;
  final List<T> items;
  final String Function(T) itemLabel;
  final ValueChanged<T?> onChanged;

  const _FilterPill({
    required this.label,
    required this.value,
    required this.items,
    required this.itemLabel,
    required this.onChanged,
  });

  static const TextStyle _pillText = TextStyle(
    color: _StartSelectionTokens.green,
    fontSize: 12,
    fontWeight: FontWeight.w600,
    height: 1.2,
  );

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 103),
      child: Container(
        width: double.infinity,
        height: 28,
        padding: const EdgeInsets.only(left: 11),
        decoration: BoxDecoration(
          color: _StartSelectionTokens.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: _StartSelectionTokens.pillBorder),
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<T>(
            value: value,
            isExpanded: true,
            isDense: true,
            dropdownColor: Colors.white,
            borderRadius: BorderRadius.circular(12),
            icon: const Padding(
              padding: EdgeInsets.only(left: 6, right: 10),
              child: Text(
                'v',
                style: TextStyle(
                  color: _StartSelectionTokens.grey,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  height: 1.0,
                ),
              ),
            ),
            hint: Text(label, maxLines: 1, style: _pillText),
            disabledHint: Text(label, maxLines: 1, style: _pillText),
            selectedItemBuilder: (context) => items
                .map(
                  (item) => Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      itemLabel(item),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _pillText,
                    ),
                  ),
                )
                .toList(),
            items: items
                .map(
                  (item) => DropdownMenuItem<T>(
                    value: item,
                    child: Text(
                      itemLabel(item),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, color: Colors.black),
                    ),
                  ),
                )
                .toList(),
            onChanged: items.isEmpty ? null : onChanged,
          ),
        ),
      ),
    );
  }
}