/// SAFENAV CAVITE - Evacuation Providers
///
/// Riverpod providers for designated evacuation destinations and safe-route
/// computation over the SVG campus navigation graph.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:collection/collection.dart';

import '../../../navigation/data/services/navigation_service.dart' as nav_service;
import '../../../navigation/presentation/providers/navigation_providers.dart'
    show navigationSvgGraphProvider;
import '../../data/models/evacuation_destination.dart';
import '../../data/services/evacuation_route_service.dart';

/// The curated list of designated evacuation destinations.
final designatedEvacuationDestinationsProvider =
    Provider<List<DesignatedEvacuationDestination>>((ref) {
  return kDesignatedEvacuationDestinations;
});

/// Selected SVG start node id for evacuation route computation.
///
/// Defaults to [nav_service.NavigationService.defaultStartNodeId] ('N020',
/// Building AB ground floor) when no manual selection exists.
final evacuationStartNodeIdProvider = StateProvider<String>((ref) {
  return nav_service.NavigationService.defaultStartNodeId;
});

/// Computes the safe evacuation route to a designated destination [destinationId].
///
/// The result carries [EvacuationRouteResult.isReachable] and an
/// [EvacuationRouteResult.unreachableReason] when no path exists in the graph,
/// plus a [SvgRouteVerification] so unverified transitions can be surfaced to
/// the user.
final evacuationRouteProvider =
    FutureProvider.family<EvacuationRouteResult, String>(
        (ref, destinationId) async {
  final service = await ref.read(navigationSvgGraphProvider.future);
  final destinations = ref.read(designatedEvacuationDestinationsProvider);
  final startNodeId = ref.read(evacuationStartNodeIdProvider);

  final destination = destinations.firstWhereOrNull(
    (d) => d.id == destinationId,
  );
  if (destination == null) {
    throw ArgumentError.value(
      destinationId,
      'destinationId',
      'Unknown evacuation destination.',
    );
  }

  final routeService = EvacuationRouteService(service);
  return routeService.computeEvacuationRoute(
    startNodeId: startNodeId,
    destination: destination,
  );
});
