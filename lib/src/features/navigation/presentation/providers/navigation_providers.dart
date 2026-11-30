/// SAFENAV CAVITE - Navigation Providers
///
/// Riverpod providers for navigation state management.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:collection/collection.dart';

import '../../data/models/navigation_models.dart';
import '../../data/services/navigation_service.dart' as nav_service;
import '../../data/services/voice_guidance_service.dart';
import '../../../map/data/models/campus_room.dart';
import '../../../map/data/models/campus_building.dart';
import '../../../map/presentation/providers/map_providers.dart';

// Default start location provider - uses GPS location when available
final defaultStartLocationProvider = Provider<LatLng?>((ref) {
  return ref.watch(userLatLngProvider);
});

/// Selected indoor start point for manual indoor selection
final selectedIndoorStartPointProvider = StateProvider<IndoorStartPoint?>(
  (ref) => null,
);

/// Selected outdoor start point for manual outdoor selection (map tap)
final selectedOutdoorStartPointProvider = StateProvider<OutdoorStartPoint?>(
  (ref) => null,
);

/// Whether to use GPS as start point (default: true)
final useGpsStartProvider = StateProvider<bool>((ref) => true);

/// Combined navigation start point - computed from manual selection or GPS
final navigationStartProvider = Provider<NavigationStartPoint?>((ref) {
  // Check if indoor start point is selected
  final indoorStart = ref.watch(selectedIndoorStartPointProvider);
  if (indoorStart != null) {
    return NavigationStartPoint.indoor(indoorStart);
  }

  // Check if outdoor start point is selected
  final outdoorStart = ref.watch(selectedOutdoorStartPointProvider);
  if (outdoorStart != null) {
    return NavigationStartPoint.outdoor(outdoorStart);
  }

  // Check if GPS should be used
  final useGps = ref.watch(useGpsStartProvider);
  if (useGps) {
    final userLocation = ref.watch(userLatLngProvider);
    if (userLocation != null) {
      return NavigationStartPoint.currentLocation(userLocation);
    }
  }

  return null;
});

/// Start location mode enum for UI
enum StartLocationMode { gps, indoor, outdoor }

/// Current start location mode provider
final startLocationModeProvider = StateProvider<StartLocationMode>(
  (ref) => StartLocationMode.gps,
);

/// Selected SVG graph starting-node ID for manual starting-location selection.
///
/// Stores the actual graph node id (for example 'N020') chosen by the user
/// through the map-based starting-location selection. [null] means no manual
/// SVG start has been selected, so the normal GPS / default-start behaviour
/// applies.
///
/// The stored id is validated against the loaded SVG graph before it is used
/// (by the route screen and the start-selection screen). This provider
/// intentionally does not interfere with [selectedIndoorStartPointProvider],
/// [selectedOutdoorStartPointProvider] or [useGpsStartProvider], which drive
/// GPS-based navigation. A manually selected SVG starting point is a planned
/// route origin, not the user's verified physical location.
final selectedSvgStartNodeIdProvider =
    StateProvider<String?>((ref) => null);

/// Navigation service provider
final navigationServiceProvider = Provider<nav_service.NavigationService>((ref) {
  return nav_service.NavigationService.instance;
});

/// Loads the SVG-coordinate campus navigation graph
/// (`assets/maps/navigation/navigation_graph.json`) into [NavigationService]
/// for illustration-based routing.
final navigationSvgGraphProvider = FutureProvider<nav_service.NavigationService>((ref) async {
  final service = ref.read(navigationServiceProvider);
  await service.loadSvgGraph();
  return service;
});

/// Destination zones (building · floor) available on the campus navigation
/// graph, derived from the actual graph node data.
final navigationGraphDestinationsProvider =
    FutureProvider<List<nav_service.SvgCampusZone>>((ref) async {
  final service = ref.read(navigationSvgGraphProvider);
  return service.value?.svgZones ?? const <nav_service.SvgCampusZone>[];
});

/// Destination zone selected in Quick Access, transferred to the route screen.
final selectedNavigationDestinationZoneProvider =
    StateProvider<String?>((ref) => null);

/// Voice guidance service provider
final voiceGuidanceServiceProvider = Provider<VoiceGuidanceService>((ref) {
  return VoiceGuidanceService.instance;
});

/// Navigation graph builder - builds graph when pathway/building data is available
final navigationGraphProvider = FutureProvider<void>((ref) async {
  final pathways = await ref.watch(campusPathwaysProvider.future);
  final buildings = await ref.watch(campusBuildingsProvider.future);
  // Routing is enabled only for paths explicitly verified against an
  // authoritative campus source or field survey. `verified_osm` and
  // `estimated` describe provenance/estimation, not campus safety approval.
  const routingVerificationStatuses = {
    'field_verified',
    'verified_campus',
    'verified_official',
  };
  final routingPathways = pathways
      .where(
        (pathway) => routingVerificationStatuses.contains(
          pathway.verificationStatus.toLowerCase(),
        ),
      )
      .toList(growable: false);

  ref.read(navigationServiceProvider).buildGraph(routingPathways, buildings);
});

/// Current navigation destination (selected from map or search)
final navigationDestinationProvider = StateProvider<NavigationDestination?>(
  (ref) => null,
);

/// Computed route result
final navigationRouteProvider = FutureProvider<NavigationRoute?>((ref) async {
  final startPoint = ref.watch(navigationStartProvider);
  final defaultStart = ref.watch(defaultStartLocationProvider);
  final useGps = ref.watch(useGpsStartProvider);
  final destination = ref.watch(navigationDestinationProvider);
  final service = ref.watch(navigationServiceProvider);
  await ref.watch(navigationGraphProvider.future); // Ensure graph is built

  if (destination == null) return null;

  // Determine effective start position
  LatLng? effectiveStart;

  if (startPoint != null) {
    // Use manually selected start point
    effectiveStart = startPoint.coordinates;
  } else if (useGps) {
    // Use GPS location
    effectiveStart = defaultStart;
  }

  if (effectiveStart == null) return null;

  final result = service.computeRoute(
    start: effectiveStart,
    end: destination.coordinates,
    avoidEmergencyPaths: true,
    preferMainPaths: true,
  );

  if (result == null) return null;

  // Convert service's InstructionType enum to model's InstructionType freezed union
  InstructionType convertInstructionType(nav_service.InstructionType type) {
    switch (type) {
      case nav_service.InstructionType.start:
        return InstructionType.start();
      case nav_service.InstructionType.continueStraight:
        return InstructionType.continueStraight();
      case nav_service.InstructionType.turnLeft:
        return InstructionType.turnLeft();
      case nav_service.InstructionType.turnRight:
        return InstructionType.turnRight();
      case nav_service.InstructionType.turnSlightLeft:
        return InstructionType.turnSlightLeft();
      case nav_service.InstructionType.turnSlightRight:
        return InstructionType.turnSlightRight();
      case nav_service.InstructionType.uturn:
        return InstructionType.uturn();
      case nav_service.InstructionType.arrive:
        return InstructionType.arrive();
      case nav_service.InstructionType.enterBuilding:
        return InstructionType.enterBuilding();
      case nav_service.InstructionType.exitBuilding:
        return InstructionType.exitBuilding();
      // Indoor navigation instruction types
      case nav_service.InstructionType.enterFloor:
        return InstructionType.enterFloor();
      case nav_service.InstructionType.exitFloor:
        return InstructionType.exitFloor();
      case nav_service.InstructionType.useElevator:
        return InstructionType.useElevator();
      case nav_service.InstructionType.useStairs:
        return InstructionType.useStairs();
    }
  }

  // Determine start point for the route model
  NavigationStartPoint routeStartPoint;
  if (startPoint != null) {
    routeStartPoint = startPoint;
  } else {
    // effectiveStart is guaranteed non-null here (checked above)
    routeStartPoint = NavigationStartPoint.currentLocation(
      effectiveStart,
      accuracy: null,
    );
  }

  return NavigationRoute(
    id: 'route_${DateTime.now().millisecondsSinceEpoch}',
    start: routeStartPoint,
    end: destination,
    geometry: result.routeGeometry,
    totalDistance: result.totalDistance,
    estimatedDuration: result.estimatedDuration,
    instructions: result.instructions
        .map(
          (i) => NavigationInstruction(
            instruction: i.instruction,
            latitude: i.position.latitude,
            longitude: i.position.longitude,
            distanceToNext: i.distanceToNext,
            type: convertInstructionType(i.type),
            roadName: i.roadName,
          ),
        )
        .toList(),
    createdAt: DateTime.now(),
    status: RouteStatus.planned(),
  );
});

/// Active navigation session
final navigationSessionProvider = StateProvider<NavigationSession?>(
  (ref) => null,
);

/// Current instruction index for active navigation
final currentInstructionIndexProvider = StateProvider<int>((ref) => 0);

/// Voice guidance enabled
final voiceGuidanceProvider = StateProvider<bool>((ref) => true);

/// Rerouting state
final isReroutingProvider = StateProvider<bool>((ref) => false);

/// Saved routes history
final savedRoutesProvider = StateProvider<List<SavedRoute>>((ref) => []);

/// Navigation preferences (accessible route, avoid stairs, etc.)
///
/// Backed by the real [NavigationPreferences] model. Note: the route
/// computation service (`NavigationService.computeRoute`) does not yet
/// consume `accessibleRoute`/`avoidStairs`, so toggling this stores the
/// preference without changing the computed route. See Phase 2 report.
final navigationPreferencesProvider = StateProvider<NavigationPreferences>((ref) => NavigationPreferences());

// Destination search provider
final searchQueryProvider = StateProvider<String>((ref) => '');

/// Search results for destinations - searches across buildings, rooms, offices, facilities, emergency exits, assembly points
final destinationSearchProvider = FutureProvider<List<NavigationDestination>>((
  ref,
) async {
  final query = ref.watch(searchQueryProvider);
  if (query.isEmpty) return [];

  final results = <NavigationDestination>[];
  final queryLower = query.toLowerCase();

  // Search in buildings
  final buildings = await ref.watch(campusBuildingsProvider.future);
  for (final building in buildings) {
    if (building.name.toLowerCase().contains(queryLower)) {
      results.add(
        NavigationDestination(
          id: 'building_${building.id}',
          name: building.name,
          type: DestinationType.building(),
          coordinates: building.centroid,
          buildingId: building.id,
          description: building.description,
        ),
      );
    }
  }

  // Search in campus rooms/facilities (from parsed map data)
  final parser = ref.watch(campusMapParserProvider);
  if (!parser.isInitialized) {
    await parser.initialize();
  }
  final rooms = parser.rooms;

  for (final room in rooms) {
    // Check if room matches query (name, original label, or building)
    final nameMatch = room.name.toLowerCase().contains(queryLower);
    final labelMatch = room.originalLabel.toLowerCase().contains(queryLower);
    final buildingMatch = room.buildingId.toLowerCase().contains(queryLower);

    if (nameMatch || labelMatch || buildingMatch) {
      // Convert CampusRoom to NavigationDestination
      // Use when for freezed union pattern matching
      final destType = room.category.when(
        room: () => DestinationType.room(),
        restroom: () => DestinationType.facility(),
        office: () => DestinationType.room(), // Treat offices as rooms
        facility: () => DestinationType.facility(),
        canteen: () => DestinationType.facility(),
        hallway: () => DestinationType.facility(),
        laboratory: () => DestinationType.room(),
        library: () => DestinationType.facility(),
        parking: () => DestinationType.facility(),
        sportsFacility: () => DestinationType.facility(),
        stage: () => DestinationType.facility(),
        staircase: () => DestinationType.facility(),
        storage: () => DestinationType.location(),
        unresolvedMapAnnotation: () => DestinationType.location(),
        unresolvedSpace: () => DestinationType.location(),
        other: () => DestinationType.location(),
        // Safety & Emergency categories
        emergencyExit: () => DestinationType.emergencyExit(),
        assemblyPoint: () => DestinationType.assemblyPoint(),
        medicalFacility: () => DestinationType.facility(),
        securityOffice: () => DestinationType.facility(),
      );

      // Get coordinates - use real-world if available, otherwise fallback to building centroid
      LatLng coordinates;
      if (room.geometry.hasRealWorldCoords && room.geometry.centroid != null) {
        coordinates = room.geometry.centroid!;
      } else {
        // Try to find building centroid
        final building = buildings.firstWhere(
          (b) => b.id == room.buildingId,
          orElse: () =>
              throw StateError('Building not found: ${room.buildingId}'),
        );
        coordinates = building.centroid;
      }

      results.add(
        NavigationDestination(
          id: 'room_${room.id}',
          name: room.displayName,
          type: destType,
          coordinates: coordinates,
          buildingId: room.buildingId,
          floorId: room.floorId,
          roomId: room.id,
          roomName: room.name,
          description: room.category.label,
          isEmergencyExit: room.category.maybeWhen(
            emergencyExit: () => true,
            orElse: () => false,
          ),
          isAssemblyPoint: room.category.maybeWhen(
            assemblyPoint: () => true,
            orElse: () => false,
          ),
          isAccessible: room.isNavigableSpace,
        ),
      );
    }
  }

  return results;
});

// Quick destination providers for common destinations
final commonDestinationsProvider = FutureProvider<List<NavigationDestination>>((
  ref,
) async {
  final buildings = await ref.watch(campusBuildingsProvider.future);

  return buildings
      .map(
        (b) => NavigationDestination(
          id: 'building_${b.id}',
          name: b.name,
          type: DestinationType.building(),
          coordinates: b.centroid,
          buildingId: b.id,
          description: b.description,
        ),
      )
      .toList();
});

// ---------------------------------------------------------------------------
// Stage 3: Destination Directory
// ---------------------------------------------------------------------------

/// All destination categories available in the directory.
enum DestinationCategory { building, room, facility, emergency, assembly }

/// A destination directory entry with its resolved SVG zone info.
class DirectoryDestination {
  const DirectoryDestination({
    required this.destination,
    required this.category,
    this.svgZone,
    required this.svgNodes,
  });

  final NavigationDestination destination;
  final DestinationCategory category;
  final nav_service.SvgCampusZone? svgZone;
  final List<nav_service.SvgCampusNode> svgNodes;

  /// Whether this destination can be routed to in the SVG graph.
  bool get isRoutable => svgZone != null && svgNodes.isNotEmpty;
}

/// All destinations organized by category, with SVG zone resolution.
final destinationDirectoryProvider = FutureProvider<List<DirectoryDestination>>(
  (ref) async {
    final service = ref.read(navigationSvgGraphProvider);
    final svgService = service.value;
    if (svgService == null) return const <DirectoryDestination>[];

    final entries = <DirectoryDestination>[];

    // Buildings
    final buildings = await ref.watch(campusBuildingsProvider.future);
    for (final building in buildings) {
      final dest = NavigationDestination(
        id: 'building_${building.id}',
        name: building.name,
        type: DestinationType.building(),
        coordinates: building.centroid,
        buildingId: building.id,
        description: building.description,
      );
      final zone = svgService.svgZoneForDestination(dest);
      entries.add(DirectoryDestination(
        destination: dest,
        category: DestinationCategory.building,
        svgZone: zone,
        svgNodes: zone != null
            ? svgService.svgNodesInZone(zone.buildingId, zone.floorId)
            : const <nav_service.SvgCampusNode>[],
      ));
    }

    // Rooms and facilities from the campus map parser
    final parser = ref.watch(campusMapParserProvider);
    if (!parser.isInitialized) {
      await parser.initialize();
    }
    final rooms = parser.rooms;

    for (final room in rooms) {
      final destType = room.category.when(
        room: () => DestinationType.room(),
        restroom: () => DestinationType.facility(),
        office: () => DestinationType.room(),
        facility: () => DestinationType.facility(),
        canteen: () => DestinationType.facility(),
        hallway: () => DestinationType.facility(),
        laboratory: () => DestinationType.room(),
        library: () => DestinationType.facility(),
        parking: () => DestinationType.facility(),
        sportsFacility: () => DestinationType.facility(),
        stage: () => DestinationType.facility(),
        staircase: () => DestinationType.facility(),
        storage: () => DestinationType.location(),
        unresolvedMapAnnotation: () => DestinationType.location(),
        unresolvedSpace: () => DestinationType.location(),
        other: () => DestinationType.location(),
        emergencyExit: () => DestinationType.emergencyExit(),
        assemblyPoint: () => DestinationType.assemblyPoint(),
        medicalFacility: () => DestinationType.facility(),
        securityOffice: () => DestinationType.facility(),
      );

      final dest = NavigationDestination(
        id: 'room_${room.id}',
        name: room.displayName,
        type: destType,
        coordinates: room.geometry.hasRealWorldCoords && room.geometry.centroid != null
            ? room.geometry.centroid!
            : buildingCentroidFor(buildings, room.buildingId),
        buildingId: room.buildingId,
        floorId: room.floorId,
        roomId: room.id,
        roomName: room.name,
        description: room.category.label,
        isEmergencyExit: room.category.maybeWhen(
          emergencyExit: () => true,
          orElse: () => false,
        ),
        isAssemblyPoint: room.category.maybeWhen(
          assemblyPoint: () => true,
          orElse: () => false,
        ),
        isAccessible: room.isNavigableSpace,
      );

      final category = _categoryForRoom(room.category);
      final zone = svgService.svgZoneForDestination(dest);
      entries.add(DirectoryDestination(
        destination: dest,
        category: category,
        svgZone: zone,
        svgNodes: zone != null
            ? svgService.svgNodesInZone(zone.buildingId, zone.floorId)
            : const <nav_service.SvgCampusNode>[],
      ));
    }

    return entries..sort((a, b) => a.destination.name.compareTo(b.destination.name));
  },
);

/// Destinations filtered by a [DestinationCategory].
final destinationsByCategoryProvider =
    FutureProvider.family<List<DirectoryDestination>, DestinationCategory>((ref, category) async {
  final directory = await ref.watch(destinationDirectoryProvider.future);
  return directory.where((e) => e.category == category).toList();
});

/// Destination categories that have at least one entry, with counts.
final destinationCategoriesProvider = FutureProvider<List<({DestinationCategory category, int count})>>(
  (ref) async {
    final directory = await ref.watch(destinationDirectoryProvider.future);
    final counts = <DestinationCategory, int>{};
    for (final entry in directory) {
      counts[entry.category] = (counts[entry.category] ?? 0) + 1;
    }
    return counts.entries
        .map((e) => (category: e.key, count: e.value))
        .toList()
      ..sort((a, b) => a.category.index.compareTo(b.category.index));
  },
);

/// Whether a destination is routable in the SVG graph (has a resolvable zone
/// with at least one graph node).
final destinationRoutableProvider =
    FutureProvider.family<bool, String>((ref, destinationId) async {
  final directory = await ref.watch(destinationDirectoryProvider.future);
  final entry = directory.firstWhereOrNull((e) => e.destination.id == destinationId);
  return entry?.isRoutable ?? false;
});

LatLng buildingCentroidFor(List<CampusBuilding> buildings, String buildingId) {
  final building = buildings.firstWhereOrNull((b) => b.id == buildingId);
  return building?.centroid ?? const LatLng(0, 0);
}

DestinationCategory _categoryForRoom(RoomCategory category) {
  return category.when(
    room: () => DestinationCategory.room,
    restroom: () => DestinationCategory.facility,
    office: () => DestinationCategory.room,
    facility: () => DestinationCategory.facility,
    canteen: () => DestinationCategory.facility,
    hallway: () => DestinationCategory.facility,
    laboratory: () => DestinationCategory.room,
    library: () => DestinationCategory.facility,
    parking: () => DestinationCategory.facility,
    sportsFacility: () => DestinationCategory.facility,
    stage: () => DestinationCategory.facility,
    staircase: () => DestinationCategory.facility,
    storage: () => DestinationCategory.facility,
    unresolvedMapAnnotation: () => DestinationCategory.facility,
    unresolvedSpace: () => DestinationCategory.facility,
    other: () => DestinationCategory.facility,
    emergencyExit: () => DestinationCategory.emergency,
    assemblyPoint: () => DestinationCategory.assembly,
    medicalFacility: () => DestinationCategory.facility,
    securityOffice: () => DestinationCategory.facility,
  );
}

/// Voice guidance integration - watches navigation session and speaks instructions
final voiceGuidanceIntegrationProvider = Provider<void>((ref) {
  final voiceGuidanceService = ref.watch(voiceGuidanceServiceProvider);

  // Use a listener to react to session changes
  ref.listen<NavigationSession?>(navigationSessionProvider, (
    previous,
    next,
  ) async {
    final voiceGuidanceEnabled = ref.read(voiceGuidanceProvider);
    if (next != null && voiceGuidanceEnabled) {
      // Initialize voice guidance if needed
      await voiceGuidanceService.initialize();

      // Speak route summary on new session
      if (previous == null) {
        await voiceGuidanceService.speakRouteSummary(next.route);
        // Speak first instruction
        if (next.route.instructions.isNotEmpty) {
          await voiceGuidanceService.speakInstruction(
            next.route.instructions[0],
          );
        }
      } else if (previous.currentInstructionIndex !=
          next.currentInstructionIndex) {
        // Instruction changed, speak new instruction
        if (next.currentInstructionIndex < next.route.instructions.length) {
          await voiceGuidanceService.speakInstruction(
            next.route.instructions[next.currentInstructionIndex],
          );
        }
      }
    }
  });
});
