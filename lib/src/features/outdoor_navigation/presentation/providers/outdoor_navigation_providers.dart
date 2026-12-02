/// SAFENAV CAVITE - Outdoor Navigation Providers
///
/// Riverpod state management for outdoor GPS road navigation:
/// - GPS location detection on navigation activation
/// - Road route calculation via OSRM
/// - Live location updates + deviation rerouting
/// - Loading / error / arrival states
///
/// The existing indoor campus navigation (flutter_map + SVG graph) is
/// completely untouched by these providers.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/services/location_service.dart';
import '../../../map/presentation/providers/map_providers.dart';
import '../../data/models/osrm_models.dart';
import '../../data/services/osrm_routing_service.dart';

/// Outdoor navigation lifecycle state.
sealed class OutdoorNavigationState {
  const OutdoorNavigationState();
}

/// No outdoor navigation active.
class OutdoorIdle extends OutdoorNavigationState {
  const OutdoorIdle();
}

/// GPS is being acquired / permissions checked.
class OutdoorAcquiringLocation extends OutdoorNavigationState {
  const OutdoorAcquiringLocation();
}

/// Location acquired, route is being calculated.
class OutdoorCalculatingRoute extends OutdoorNavigationState {
  final LatLng currentLocation;
  const OutdoorCalculatingRoute({required this.currentLocation});
}

/// Route calculated and ready to display / start.
class OutdoorRouteReady extends OutdoorNavigationState {
  final LatLng currentLocation;
  final ParsedRoadRoute route;
  const OutdoorRouteReady({
    required this.currentLocation,
    required this.route,
  });
}

/// Active outdoor navigation with live GPS tracking.
class OutdoorActive extends OutdoorNavigationState {
  final LatLng currentLocation;
  final ParsedRoadRoute route;
  final int instructionIndex;
  final StreamSubscription<Position>? positionSubscription;
  const OutdoorActive({
    required this.currentLocation,
    required this.route,
    this.instructionIndex = 0,
    this.positionSubscription,
  });
}

/// Outdoor navigation has reached the destination.
class OutdoorArrived extends OutdoorNavigationState {
  final LatLng currentLocation;
  final ParsedRoadRoute route;
  const OutdoorArrived({
    required this.currentLocation,
    required this.route,
  });
}

/// An error occurred during outdoor navigation.
class OutdoorError extends OutdoorNavigationState {
  final String message;
  final String? code;
  final bool retryable;
  const OutdoorError({
    required this.message,
    this.code,
    this.retryable = true,
  });
}

/// Controller for outdoor navigation.
class OutdoorNavigationController extends StateNotifier<OutdoorNavigationState> {
  OutdoorNavigationController({
    required LocationService locationService,
    required OsrmRoutingService routingService,
  })  : _locationService = locationService,
        _routingService = routingService,
        super(const OutdoorIdle());

  final LocationService _locationService;
  final OsrmRoutingService _routingService;

  StreamSubscription<Position>? _positionSubscription;
  Timer? _rerouteDebounceTimer;
  bool _isRerouting = false;

  /// Destination: EARIST Cavite Campus Main Gate (Poblacion 5, Congressional
  /// Road, General Mariano Alvarez, Cavite — verified main gate coordinates:
  /// 14.2998367, 121.0099780).
  static const LatLng _destination = LatLng(
    AppConstants.earistCaviteCampusLat,
    AppConstants.earistCaviteCampusLng,
  );

  /// Begin outdoor navigation: acquire GPS, then calculate road route.
  Future<void> startOutdoorNavigation() async {
    state = const OutdoorAcquiringLocation();

    try {
      // 1. Check/request location permission
      final permissionResult = await _locationService.checkAndRequestPermission();
      if (permissionResult.isFailure) {
        state = OutdoorError(
          message: permissionResult.failure.message,
          code: permissionResult.failure.code,
          retryable: true,
        );
        return;
      }

      // 2. Get current GPS position
      final positionResult = await _locationService.getCurrentPosition(
        accuracy: LocationAccuracy.high,
      );
      if (positionResult.isFailure) {
        state = OutdoorError(
          message: positionResult.failure.message,
          code: positionResult.failure.code,
          retryable: true,
        );
        return;
      }

      final position = positionResult.value;
      final currentLocation = LatLng(position.latitude, position.longitude);

      // 3. Calculate road route from GPS to destination
      state = OutdoorCalculatingRoute(currentLocation: currentLocation);

      final routeResult = await _routingService.calculateRoute(
        start: [position.longitude, position.latitude], // OSRM: [lon, lat]
        end: [_destination.longitude, _destination.latitude],
      );

      if (!routeResult.isSuccess) {
        state = OutdoorError(
          message: routeResult.error ?? AppConstants.errorOutdoorRouteFailed,
          code: 'ROUTE_CALCULATION_FAILED',
          retryable: true,
        );
        return;
      }

      state = OutdoorRouteReady(
        currentLocation: currentLocation,
        route: routeResult.route,
      );
    } catch (e) {
      state = OutdoorError(
        message: 'Failed to start outdoor navigation: $e',
        code: 'START_FAILED',
        retryable: true,
      );
    }
  }

  /// Begin active tracking from a ready route.
  Future<void> beginActiveOutdoorNavigation(ParsedRoadRoute route,
      {required LatLng currentLocation}) async {
    await _startGPSTracking(route, currentLocation);

    state = OutdoorActive(
      currentLocation: currentLocation,
      route: route,
      instructionIndex: 0,
      positionSubscription: _positionSubscription,
    );
  }

  /// Start live GPS position tracking with deviation-based rerouting.
  Future<void> _startGPSTracking(ParsedRoadRoute route, LatLng initialPosition) async {
    await _positionSubscription?.cancel();

    final permissionResult = await _locationService.checkAndRequestPermission();
    if (permissionResult.isFailure) {
      return; // Continue without live GPS
    }

    final startResult = await _locationService.startPositionUpdates(
      accuracy: LocationAccuracy.high,
      distanceFilter: 5,
    );
    if (startResult.isFailure) {
      return;
    }

    _positionSubscription = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 5,
      ),
    ).listen(
      (position) => _onPositionUpdate(position, route),
      onError: (_) {
        _positionSubscription?.cancel();
        _positionSubscription = null;
      },
    );
  }

  /// Handle a live GPS position update during active outdoor navigation.
  void _onPositionUpdate(Position position, ParsedRoadRoute currentRoute) {
    final newPosition = LatLng(position.latitude, position.longitude);

    // Arrival check
    final distanceToDestination = Geolocator.distanceBetween(
      newPosition.latitude,
      newPosition.longitude,
      _destination.latitude,
      _destination.longitude,
    );

    if (distanceToDestination <= AppConstants.outdoorArrivalThresholdMeters) {
      _handleArrival(newPosition);
      return;
    }

    // Deviation check -> reroute
    _checkForDeviation(newPosition, currentRoute);

    // Update state position
    if (state is OutdoorActive) {
      final active = state as OutdoorActive;
      state = OutdoorActive(
        currentLocation: newPosition,
        route: active.route,
        instructionIndex: active.instructionIndex,
        positionSubscription: active.positionSubscription,
      );
    } else if (state is OutdoorRouteReady) {
      state = OutdoorRouteReady(
        currentLocation: newPosition,
        route: (state as OutdoorRouteReady).route,
      );
    }
  }

  /// Check whether the user has deviated from the route and trigger reroute.
  void _checkForDeviation(LatLng position, ParsedRoadRoute route) {
    if (_isRerouting) return;

    final minDistance = _distanceToRouteGeometry(position, route.latLngs);
    if (minDistance > AppConstants.outdoorRerouteThresholdMeters) {
      _rerouteDebounceTimer?.cancel();
      _rerouteDebounceTimer = Timer(
        AppConstants.outdoorRerouteDebounce,
        () => _triggerReroute(position, route),
      );
    } else {
      _rerouteDebounceTimer?.cancel();
    }
  }

  /// Trigger automatic rerouting from the current position to the destination.
  Future<void> _triggerReroute(LatLng currentPosition, ParsedRoadRoute route) async {
    if (_isRerouting) return;
    _isRerouting = true;

    if (state is OutdoorActive) {
      final active = state as OutdoorActive;
      state = OutdoorActive(
        currentLocation: currentPosition,
        route: active.route,
        instructionIndex: 0,
        positionSubscription: active.positionSubscription,
      );
    }

    try {
      final routeResult = await _routingService.calculateRoute(
        start: [currentPosition.longitude, currentPosition.latitude],
        end: [_destination.longitude, _destination.latitude],
      );

      if (routeResult.isSuccess) {
        final newRoute = routeResult.route;
        if (state is OutdoorActive) {
          state = OutdoorActive(
            currentLocation: currentPosition,
            route: newRoute,
            instructionIndex: 0,
            positionSubscription: _positionSubscription,
          );
        }
      } else {
        // Reroute failed — keep existing route, clear rerouting flag
        if (state is OutdoorActive) {
          final active = state as OutdoorActive;
          state = OutdoorActive(
            currentLocation: currentPosition,
            route: active.route,
            instructionIndex: active.instructionIndex,
            positionSubscription: active.positionSubscription,
          );
        }
      }
    } catch (_) {
      // Keep existing route on error
    } finally {
      _isRerouting = false;
    }
  }

  /// Handle arrival at destination.
  void _handleArrival(LatLng position) {
    _stopGPSTracking();
    final activeRoute = switch (state) {
      OutdoorActive(:final route) => route,
      OutdoorRouteReady(:final route) => route,
      _ => const ParsedRoadRoute(
        geometry: [],
        totalDistanceMeters: 0,
        totalDurationSeconds: 0,
        instructions: [],
      ),
    };
    state = OutdoorArrived(
      currentLocation: position,
      route: activeRoute,
    );
  }

  /// Stop live GPS tracking.
  Future<void> _stopGPSTracking() async {
    _rerouteDebounceTimer?.cancel();
    _rerouteDebounceTimer = null;
    await _positionSubscription?.cancel();
    _positionSubscription = null;
    await _locationService.stopPositionUpdates();
  }

  /// End outdoor navigation manually.
  Future<void> endOutdoorNavigation() async {
    await _stopGPSTracking();
    state = const OutdoorIdle();
  }

  /// Manually advance to the next instruction.
  void advanceInstruction() {
    if (state is OutdoorActive) {
      final active = state as OutdoorActive;
      final next = active.instructionIndex + 1;
      if (next < active.route.instructions.length) {
        state = OutdoorActive(
          currentLocation: active.currentLocation,
          route: active.route,
          instructionIndex: next,
          positionSubscription: active.positionSubscription,
        );
      }
    }
  }

  /// Calculate distance from a point to the route geometry (nearest segment).
  double _distanceToRouteGeometry(LatLng point, List<LatLng> geometry) {
    if (geometry.length < 2) return double.infinity;

    double minDist = double.infinity;
    for (int i = 0; i < geometry.length - 1; i++) {
      final dist = _distanceToLineSegment(point, geometry[i], geometry[i + 1]);
      if (dist < minDist) minDist = dist;
    }
    return minDist;
  }

  /// Distance from point to line segment (flat-earth approximation, fine for
  /// short urban segments).
  double _distanceToLineSegment(LatLng point, LatLng lineStart, LatLng lineEnd) {
    final double x = point.latitude;
    final double y = point.longitude;
    final double x1 = lineStart.latitude;
    final double y1 = lineStart.longitude;
    final double x2 = lineEnd.latitude;
    final double y2 = lineEnd.longitude;

    final double A = x - x1;
    final double B = y - y1;
    final double C = x2 - x1;
    final double D = y2 - y1;

    final double dot = A * C + B * D;
    final double lenSq = C * C + D * D;
    double param = -1;

    if (lenSq != 0) param = dot / lenSq;

    double xx, yy;

    if (param < 0) {
      xx = x1;
      yy = y1;
    } else if (param > 1) {
      xx = x2;
      yy = y2;
    } else {
      xx = x1 + param * C;
      yy = y1 + param * D;
    }

    return _haversineDistance(LatLng(x, y), LatLng(xx, yy));
  }

  /// Haversine distance between two points in meters.
  double _haversineDistance(LatLng p1, LatLng p2) {
    const double earthRadius = 6371000.0;
    final dLat = _toRadians(p2.latitude - p1.latitude);
    final dLon = _toRadians(p2.longitude - p1.longitude);
    final lat1 = _toRadians(p1.latitude);
    final lat2 = _toRadians(p2.latitude);

    final double sinDLat = math.sin(dLat / 2);
    final double sinDLon = math.sin(dLon / 2);
    final double a =
        sinDLat * sinDLat + sinDLon * sinDLon * math.cos(lat1) * math.cos(lat2);
    final double c = 2 * math.asin(math.sqrt(a.clamp(0.0, 1.0)));

    return earthRadius * c;
  }

  double _toRadians(double degrees) => degrees * 3.141592653589793 / 180.0;

  @override
  void dispose() {
    _stopGPSTracking();
    super.dispose();
  }
}

/// Provider for the OSRM routing service.
final osrmRoutingServiceProvider = Provider<OsrmRoutingService>((ref) {
  return OsrmRoutingService.instance;
});

/// Provider for the outdoor navigation controller.
final outdoorNavigationControllerProvider =
    StateNotifierProvider<OutdoorNavigationController, OutdoorNavigationState>(
  (ref) => OutdoorNavigationController(
    locationService: ref.read(locationServiceProvider),
    routingService: ref.read(osrmRoutingServiceProvider),
  ),
);

/// Current outdoor navigation state (watched by the UI).
final outdoorNavigationStateProvider =
    Provider<OutdoorNavigationState>((ref) {
  return ref.watch(outdoorNavigationControllerProvider);
});

/// Whether outdoor navigation is currently active.
final isOutdoorNavigatingProvider = Provider<bool>((ref) {
  final state = ref.watch(outdoorNavigationStateProvider);
  return state is OutdoorActive || state is OutdoorArrived;
});

/// Current location for outdoor navigation (derived from state).
final outdoorCurrentLocationProvider = Provider<LatLng?>((ref) {
  final state = ref.watch(outdoorNavigationStateProvider);
  return switch (state) {
    OutdoorAcquiringLocation() => null,
    OutdoorCalculatingRoute(:final currentLocation) => currentLocation,
    OutdoorRouteReady(:final currentLocation) => currentLocation,
    OutdoorActive(:final currentLocation) => currentLocation,
    OutdoorArrived(:final currentLocation) => currentLocation,
    OutdoorError() => null,
    OutdoorIdle() => null,
  };
});

/// Current route for outdoor navigation (derived from state).
final outdoorCurrentRouteProvider = Provider<ParsedRoadRoute?>((ref) {
  final state = ref.watch(outdoorNavigationStateProvider);
  return switch (state) {
    OutdoorRouteReady(:final route) => route,
    OutdoorActive(:final route) => route,
    OutdoorArrived(:final route) => route,
    _ => null,
  };
});

/// Current instruction index for outdoor navigation.
final outdoorInstructionIndexProvider = Provider<int>((ref) {
  final state = ref.watch(outdoorNavigationStateProvider);
  return switch (state) {
    OutdoorActive(:final instructionIndex) => instructionIndex,
    _ => 0,
  };
});

/// Destination (EARIST Cavite Campus) as a LatLng.
final outdoorDestinationProvider = Provider<LatLng>((ref) {
  return const LatLng(
    AppConstants.earistCaviteCampusLat,
    AppConstants.earistCaviteCampusLng,
  );
});
