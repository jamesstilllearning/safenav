/// SAFENAV CAVITE - Designated Evacuation Destination
///
/// Designated evacuation destinations are backed by real SVG graph zones only.
/// No new graph nodes, edges, or zones are fabricated; reachability from a
/// given start node is determined by the graph's actual connectivity at
/// routing time. Because the navigation graph carries no emergency/assembly
/// exit node types, these destinations designate existing zones as evacuation
/// targets rather than inventing physical assembly points.
library;

import 'package:latlong2/latlong.dart';

import '../../../navigation/data/models/navigation_models.dart';

/// A designated evacuation destination backed by a real SVG graph zone.
///
/// [zoneId] is the SVG graph floor id (e.g. 'AB_GF', 'MB_GF') derived from the
/// loaded navigation graph's node data. It references an existing zone — no
/// zone is invented here.
class DesignatedEvacuationDestination {
  const DesignatedEvacuationDestination({
    required this.id,
    required this.name,
    required this.description,
    required this.zoneId,
    required this.isAssemblyPoint,
    required this.accessible,
  });

  final String id;
  final String name;
  final String description;
  final String zoneId;
  final bool isAssemblyPoint;
  final bool accessible;

  /// Building id parsed from [zoneId] (e.g. 'AB' from 'AB_GF').
  String get buildingId => zoneId.split('_').first;

  /// SVG floor suffix parsed from [zoneId] (e.g. 'GF' from 'AB_GF').
  String get svgFloorSuffix {
    final parts = zoneId.split('_');
    return parts.length > 1 ? parts.sublist(1).join('_') : zoneId;
  }

  /// Converts this designated destination to a [NavigationDestination] suitable
  /// for SVG-graph route computation. The floor id is expressed in CampusRoom
  /// format so [NavigationService.svgZoneForDestination] can resolve it to a
  /// real graph zone.
  NavigationDestination toNavigationDestination() {
    return NavigationDestination(
      id: 'evac_$id',
      name: name,
      type: DestinationType.assemblyPoint(),
      coordinates: const LatLng(0, 0),
      buildingId: buildingId,
      floorId: _svgSuffixToCampusRoom(svgFloorSuffix),
      isAssemblyPoint: isAssemblyPoint,
      isAccessible: accessible,
      description: description,
    );
  }

  static String _svgSuffixToCampusRoom(String suffix) {
    return switch (suffix) {
      'GF' => 'ground_floor',
      '1F' => 'first_floor',
      '2F' => 'second_floor',
      '3F' => 'third_floor',
      _ => suffix,
    };
  }
}

/// The curated set of designated evacuation destinations.
///
/// Each destination references a real zone that exists in the bundled
/// navigation graph. Reachability is not assumed — it is computed from the
/// graph's actual connectivity at routing time, so a destination in a
/// disconnected graph component is correctly reported as unreachable.
const List<DesignatedEvacuationDestination> kDesignatedEvacuationDestinations = [
  DesignatedEvacuationDestination(
    id: 'ab_ground',
    name: 'Building AB — Ground Floor',
    description: 'Designated evacuation destination at Building AB ground floor.',
    zoneId: 'AB_GF',
    isAssemblyPoint: true,
    accessible: true,
  ),
  DesignatedEvacuationDestination(
    id: 'mb_ground',
    name: 'Building MB — Ground Floor',
    description: 'Designated evacuation destination at Building MB ground floor.',
    zoneId: 'MB_GF',
    isAssemblyPoint: true,
    accessible: true,
  ),
];
