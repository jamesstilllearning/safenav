/// SAFENAV CAVITE - Evacuation Route Service
///
/// Computes safe evacuation routes over the SVG-coordinate campus navigation
/// graph using [NavigationService]. Reachability is determined by actual graph
/// connectivity: destinations in a disconnected graph component are reported as
/// unreachable rather than having a route fabricated for them. Every reported
/// route carries a [SvgRouteVerification] so callers can surface unverified
/// floor/building transitions to the user instead of presenting an unverified
/// path as confirmed safe.
library;

import '../../../navigation/data/services/navigation_service.dart';
import '../models/evacuation_destination.dart';

/// Result of computing a safe evacuation route to a designated destination.
class EvacuationRouteResult {
  const EvacuationRouteResult({
    required this.destination,
    required this.route,
    required this.verification,
    required this.isReachable,
    required this.unreachableReason,
  });

  final DesignatedEvacuationDestination destination;
  final SvgCampusRoute? route;
  final SvgRouteVerification? verification;
  final bool isReachable;
  final String? unreachableReason;

  /// Whether the route has any unverified floor or building transitions.
  bool get hasUnverifiedTransitions =>
      verification != null &&
      (verification!.hasUnverifiedFloorTransitions ||
          verification!.hasUnverifiedBuildingTransitions);

  /// Human-readable distance, or an em dash when no route exists.
  String get distanceText {
    final route = this.route;
    if (route == null) return '—';
    final d = route.totalDistance;
    if (d < 1000) return '${d.round()} m';
    return '${(d / 1000).toStringAsFixed(1)} km';
  }
}

/// Computes safe evacuation routes to designated destinations using the SVG
/// campus navigation graph.
class EvacuationRouteService {
  EvacuationRouteService(this._navigationService);

  final NavigationService _navigationService;

  /// Computes the safe evacuation route from [startNodeId] to [destination].
  ///
  /// Returns [EvacuationRouteResult] with [isReachable] false when no path
  /// exists in the graph (for example, the destination zone is in a different
  /// connected component than the start node). In that case [route] and
  /// [verification] are null and [unreachableReason] explains why without
  /// fabricating a connection.
  EvacuationRouteResult computeEvacuationRoute({
    required String startNodeId,
    required DesignatedEvacuationDestination destination,
  }) {
    if (!_navigationService.isSvgGraphBuilt) {
      return EvacuationRouteResult(
        destination: destination,
        route: null,
        verification: null,
        isReachable: false,
        unreachableReason: 'Navigation graph is not loaded.',
      );
    }

    final dest = destination.toNavigationDestination();
    final route = _navigationService.computeSvgRouteToDestination(
      startNodeId: startNodeId,
      destination: dest,
    );

    if (route == null) {
      final zone = _navigationService.svgZoneForDestination(dest);
      return EvacuationRouteResult(
        destination: destination,
        route: null,
        verification: null,
        isReachable: false,
        unreachableReason: zone == null
            ? 'No graph zone configured for "${destination.name}".'
            : 'No connected pathway to "${destination.name}" from the current location.',
      );
    }

    final verification = _navigationService.verifySvgRoute(route);
    return EvacuationRouteResult(
      destination: destination,
      route: route,
      verification: verification,
      isReachable: true,
      unreachableReason: null,
    );
  }
}
