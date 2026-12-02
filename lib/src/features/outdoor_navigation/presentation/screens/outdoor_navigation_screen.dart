/// SAFENAV CAVITE - Outdoor Navigation Screen
///
/// Full-screen outdoor GPS road navigation view.
///
/// Features:
/// - Automatic GPS location detection on navigation activation
/// - Real road route calculation via OSRM (OpenStreetMap routing)
/// - Route polyline drawn on OpenStreetMap tiles (flutter_map)
/// - Live location updates with deviation-based rerouting
/// - Distance/duration, current-location recenter, and arrival handling
/// - Loading / GPS-unavailable / network-error / permission states
///
/// The existing indoor campus navigation (MapScreen + SVG graph) is not
/// modified by this screen; it is a separate feature reachable via its own
/// route.
library;

import 'dart:developer' as developer;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../../../../core/constants/app_constants.dart';
import '../../data/models/osrm_models.dart';
import '../providers/outdoor_navigation_providers.dart';
import '../../../../shared/widgets/widgets.dart';

/// Height reserved at the bottom for the parent shell's bottom NavigationBar.
const double _kBottomNavigationBarHeight = 80.0;

/// Outdoor navigation screen.
class OutdoorNavigationScreen extends ConsumerStatefulWidget {
  const OutdoorNavigationScreen({super.key});

  @override
  ConsumerState<OutdoorNavigationScreen> createState() => _OutdoorNavigationScreenState();
}

class _OutdoorNavigationScreenState extends ConsumerState<OutdoorNavigationScreen> {
  final MapController _mapController = MapController();
  bool _isFollowing = true; // Auto-follow user location while navigating

  @override
  void dispose() {
    _mapController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          // Map fills remaining space
          Expanded(
            child: Stack(
              children: [
                _buildMap(),
                // Top status bar
                Positioned(
                  top: MediaQuery.of(context).padding.top,
                  left: 16,
                  right: 16,
                  child: _TopStatusBar(
                    onEndNavigation: _endNavigation,
                    onToggleFollow: () => setState(() => _isFollowing = !_isFollowing),
                    isFollowing: _isFollowing,
                  ),
                ),
                // Bottom action / info cards (above bottom nav bar)
                Positioned(
                  bottom: _kBottomNavigationBarHeight,
                  left: 0,
                  right: 0,
                  child: _buildBottomPanel(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _endNavigation() {
    ref.read(outdoorNavigationControllerProvider.notifier).endOutdoorNavigation();
  }

  // -----------------------------------------------------------------------
  // Map
  // -----------------------------------------------------------------------

  Widget _buildMap() {
    final colorScheme = Theme.of(context).colorScheme;
    final state = ref.watch(outdoorNavigationStateProvider);

    // --- Diagnostic: log navigation state on every build ---
    developer.log(
      'Navigation state: ${state.runtimeType}',
      name: 'OutdoorNavigationScreen',
      level: 800,
    );

    final route = switch (state) {
      OutdoorRouteReady(:final route) => route,
      OutdoorActive(:final route) => route,
      OutdoorArrived(:final route) => route,
      _ => null,
    };
    final currentLocation = switch (state) {
      OutdoorAcquiringLocation() => null,
      OutdoorCalculatingRoute(:final currentLocation) => currentLocation,
      OutdoorRouteReady(:final currentLocation) => currentLocation,
      OutdoorActive(:final currentLocation) => currentLocation,
      OutdoorArrived(:final currentLocation) => currentLocation,
      OutdoorError() => null,
      OutdoorIdle() => null,
    };

    // --- Diagnostic: log GPS and destination coordinates ---
    developer.log(
      'GPS currentLocation: $currentLocation; '
      'Destination: ${AppConstants.earistCaviteCampusLat}, ${AppConstants.earistCaviteCampusLng}',
      name: 'OutdoorNavigationScreen',
      level: 800,
    );

    // OSM tile layer (proven, no native dependency)
    final tileLayer = TileLayer(
      urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
      maxZoom: 19,
      subdomains: const ['a', 'b', 'c'],
      userAgentPackageName: 'com.earist.safenav',
    );

    final markers = <Marker>[];
    final polylines = <Polyline>[];

    if (route != null && route.latLngs.isNotEmpty) {
      // --- Diagnostic logging (Phase 2: map rendering investigation) ---
      developer.log(
        'Route rendering: points=${route.latLngs.length}, '
        'first=${route.latLngs.first}, last=${route.latLngs.last}, '
        'distance=${route.totalDistanceMeters}m',
        name: 'OutdoorNavigationScreen',
        level: 800,
      );

      // Route polyline — prominent blue line above base map tiles
      polylines.add(
        Polyline(
          points: route.latLngs,
          color: Colors.blue,
          strokeWidth: 7.0,
        ),
      );
      // Destination marker
      markers.add(
        Marker(
          point: route.latLngs.last,
          width: 40,
          height: 40,
          child: Container(
            decoration: BoxDecoration(
              color: Colors.red,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 3),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.3),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: const Icon(Icons.flag, color: Colors.white, size: 20),
          ),
        ),
      );
    }

    // Current location marker
    if (currentLocation != null) {
      markers.add(
        Marker(
          point: currentLocation,
          width: 48,
          height: 48,
          child: Container(
            decoration: BoxDecoration(
              color: colorScheme.primary,
              shape: BoxShape.circle,
              border: Border.all(color: colorScheme.onPrimary, width: 3),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.3),
                  blurRadius: 8,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: const Icon(Icons.navigation, color: Colors.white, size: 24),
          ),
        ),
      );

      // Fit camera to route on first render, then center on user location
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (route != null && route.latLngs.isNotEmpty) {
          developer.log(
            'Fitting camera to route: ${route.latLngs.length} points',
            name: 'OutdoorNavigationScreen',
            level: 800,
          );
          try {
            _fitRouteToCamera(route.latLngs);
            developer.log(
              'Camera fit executed successfully for ${route.latLngs.length} route points',
              name: 'OutdoorNavigationScreen',
              level: 800,
            );
          } catch (e) {
            developer.log(
              'Camera fit FAILED: $e',
              name: 'OutdoorNavigationScreen',
              level: 1000,
            );
          }
        } else {
          _mapController.move(currentLocation, AppConstants.outdoorDefaultZoom);
        }
      });
    }

    // --- Diagnostic: log polyline layer point count ---
    developer.log(
      'Polyline layer: ${polylines.length} polyline(s), total points: ${polylines.fold<int>(0, (sum, p) => sum + p.points.length)}',
      name: 'OutdoorNavigationScreen',
      level: 800,
    );

    return FlutterMap(
      mapController: _mapController,
      options: MapOptions(
        initialCenter: currentLocation ??
            const LatLng(AppConstants.earistCaviteCampusLat, AppConstants.earistCaviteCampusLng),
        initialZoom: AppConstants.outdoorDefaultZoom,
        minZoom: 13,
        maxZoom: 19,
        interactionOptions: const InteractionOptions(
          flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
        ),
      ),
      children: [
        tileLayer,
        if (polylines.isNotEmpty) PolylineLayer(polylines: polylines),
        if (markers.isNotEmpty) MarkerLayer(markers: markers),
      ],
    );
  }

  void _fitRouteToCamera(List<LatLng> points) {
    if (points.isEmpty) return;
    final bounds = LatLngBounds.fromPoints(points);
    _mapController.fitCamera(
      CameraFit.bounds(bounds: bounds, padding: const EdgeInsets.all(64)),
    );
  }

  // -----------------------------------------------------------------------
  // Bottom panel
  // -----------------------------------------------------------------------

  Widget _buildBottomPanel() {
    final state = ref.watch(outdoorNavigationStateProvider);

    return switch (state) {
      OutdoorIdle() => _BuildStartCard(),
      OutdoorAcquiringLocation() => const _LoadingCard(message: 'Acquiring GPS location...'),
      OutdoorCalculatingRoute() => const _LoadingCard(
            message: 'Calculating road route to EARIST Cavite Campus...',
          ),
      OutdoorRouteReady(:final route, :final currentLocation) => _RouteInfoCard(
            route: route,
            currentLocation: currentLocation,
            onStart: () {
              ref.read(outdoorNavigationControllerProvider.notifier)
                  .beginActiveOutdoorNavigation(route, currentLocation: currentLocation);
            },
          ),
      OutdoorActive(:final route, :final currentLocation, :final instructionIndex) =>
        _ActiveNavigationCard(
          route: route,
          currentLocation: currentLocation,
          instructionIndex: instructionIndex,
          onEndNavigation: _endNavigation,
          onAdvance: () {
            ref.read(outdoorNavigationControllerProvider.notifier).advanceInstruction();
          },
        ),
      OutdoorArrived(:final route, :final currentLocation) => _ArrivalCard(
            route: route,
            currentLocation: currentLocation,
            onEndNavigation: _endNavigation,
          ),
      OutdoorError(:final message, :final retryable) => _ErrorCard(
            message: message,
            onRetry: retryable ? () {
              ref.read(outdoorNavigationControllerProvider.notifier).startOutdoorNavigation();
            } : null,
          ),
    };
  }
}

// -----------------------------------------------------------------------
// Sub-widgets
// -----------------------------------------------------------------------

/// Top status bar: title, GPS/follow toggle, end button.
class _TopStatusBar extends StatelessWidget {
  final VoidCallback onEndNavigation;
  final VoidCallback onToggleFollow;
  final bool isFollowing;

  const _TopStatusBar({
    required this.onEndNavigation,
    required this.onToggleFollow,
    required this.isFollowing,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Consumer(
      builder: (context, ref, child) {
        final navState = ref.watch(outdoorNavigationStateProvider);
        return AppElevatedCard(
          margin: EdgeInsets.zero,
          padding: const EdgeInsets.all(12),
          elevation: 4,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Outdoor Navigation',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      switch (navState) {
                        OutdoorIdle() => 'Ready to navigate to EARIST Cavite Campus',
                        OutdoorAcquiringLocation() => 'Acquiring GPS location...',
                        OutdoorCalculatingRoute() => 'Calculating road route...',
                        OutdoorRouteReady() => 'Route ready. Tap Start to begin.',
                        OutdoorActive() => 'Navigating to EARIST Cavite Campus',
                        OutdoorArrived() => 'You have arrived!',
                        OutdoorError() => 'Navigation error',
                      },
                      style: TextStyle(
                        color: colorScheme.onSurfaceVariant,
                        fontSize: 12,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppIconButton(
                    icon: isFollowing ? Icons.gps_fixed : Icons.gps_not_fixed,
                    onPressed: onToggleFollow,
                    tooltip: isFollowing ? 'Disable auto-follow' : 'Enable auto-follow',
                    backgroundColor: isFollowing ? colorScheme.primary : colorScheme.surfaceContainerHighest,
                    foregroundColor: isFollowing ? Colors.white : colorScheme.onSurface,
                  ),
                  if (navState is OutdoorActive || navState is OutdoorArrived) ...[
                    const SizedBox(height: 8),
                    AppIconButton(
                      icon: Icons.close,
                      onPressed: onEndNavigation,
                      tooltip: 'End navigation',
                      backgroundColor: Colors.red.withValues(alpha: 0.1),
                      foregroundColor: Colors.red,
                    ),
                  ],
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Start card shown when idle.
class _BuildStartCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Consumer(
      builder: (context, ref, child) {
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerHighest,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.directions, size: 48, color: Colors.blue),
              const SizedBox(height: 12),
              const Text(
                'Outdoor Road Navigation',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              const Text(
                'Navigate from your current GPS location to EARIST Cavite Campus '
                '(Poblacion 5, Congressional Road, General Mariano Alvarez, Cavite) '
                'using real OpenStreetMap roads.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: Colors.grey),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: AppFilledButton(
                  onPressed: () {
                    ref.read(outdoorNavigationControllerProvider.notifier).startOutdoorNavigation();
                  },
                  label: 'Start Navigation',
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Loading card.
class _LoadingCard extends StatelessWidget {
  final String message;

  const _LoadingCard({required this.message});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(height: 12),
          Text(message, textAlign: TextAlign.center, style: const TextStyle(fontSize: 14)),
        ],
      ),
    );
  }
}

/// Route info card shown when a route is ready (idle preview).
class _RouteInfoCard extends StatelessWidget {
  final ParsedRoadRoute route;
  final LatLng currentLocation;
  final VoidCallback onStart;

  const _RouteInfoCard({
    required this.route,
    required this.currentLocation,
    required this.onStart,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 12,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _SheetHandle(),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Distance', style: TextStyle(fontSize: 12, color: Colors.grey)),
                      const SizedBox(height: 4),
                      Text(
                        route.formattedDistance,
                        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      const Text('Est. time', style: TextStyle(fontSize: 12, color: Colors.grey)),
                      const SizedBox(height: 4),
                      Text(
                        route.formattedDuration,
                        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            const Divider(),
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(Icons.my_location, size: 16, color: Colors.grey),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'From: ${currentLocation.latitude.toStringAsFixed(5)}, ${currentLocation.longitude.toStringAsFixed(5)}',
                    style: const TextStyle(fontSize: 12),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                const Icon(Icons.flag, size: 16, color: Colors.red),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'To: EARIST Cavite Campus (General Mariano Alvarez, Cavite)',
                    style: const TextStyle(fontSize: 12),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: AppFilledButton(
                onPressed: onStart,
                label: 'Start Navigation',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Active navigation card shown during live tracking.
class _ActiveNavigationCard extends StatelessWidget {
  final ParsedRoadRoute route;
  final LatLng currentLocation;
  final int instructionIndex;
  final VoidCallback onEndNavigation;
  final VoidCallback onAdvance;

  const _ActiveNavigationCard({
    required this.route,
    required this.currentLocation,
    required this.instructionIndex,
    required this.onEndNavigation,
    required this.onAdvance,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final instruction = instructionIndex < route.instructions.length
        ? route.instructions[instructionIndex]
        : null;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 12,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _SheetHandle(),
            const SizedBox(height: 12),
            // Progress
            Row(
              children: [
                Expanded(
                  child: LinearProgressIndicator(
                    value: (instructionIndex + 1) / route.instructions.length.clamp(1, double.infinity),
                    backgroundColor: colorScheme.surfaceContainerHighest,
                    color: colorScheme.primary,
                    minHeight: 4,
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  'Step ${instructionIndex + 1} of ${route.instructions.length}',
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (instruction != null) ...[
              Row(
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: colorScheme.primary.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(_iconFor(instruction.type), size: 28, color: colorScheme.primary),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          instruction.text,
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (instruction.distanceToNextMeters > 0) ...[
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              const Icon(Icons.straighten_outlined, size: 14, color: Colors.grey),
                              const SizedBox(width: 4),
                              Text(
                                '${instruction.distanceToNextMeters.round()} m',
                                style: const TextStyle(fontSize: 13, color: Colors.grey),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
            ],
            Row(
              children: [
                Expanded(
                  child: AppOutlinedButton(
                    onPressed: instructionIndex > 0 ? onAdvance : null,
                    label: 'Previous',
                    icon: Icons.chevron_left,
                    iconPosition: IconPosition.leading,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: AppFilledButton(
                    onPressed: onAdvance,
                    label: instruction == null || instruction.type == RoadInstructionType.arrive
                        ? 'Arrived'
                        : 'Next',
                    icon: Icons.chevron_right,
                    iconPosition: IconPosition.trailing,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  IconData _iconFor(RoadInstructionType type) {
    return switch (type) {
      RoadInstructionType.start => Icons.navigation,
      RoadInstructionType.continueStraight => Icons.arrow_upward,
      RoadInstructionType.turnLeft => Icons.turn_left,
      RoadInstructionType.turnRight => Icons.turn_right,
      RoadInstructionType.turnSlightLeft => Icons.turn_slight_left,
      RoadInstructionType.turnSlightRight => Icons.turn_slight_right,
      RoadInstructionType.uturn => Icons.u_turn_left,
      RoadInstructionType.arrive => Icons.location_on,
      RoadInstructionType.roundabout => Icons.loop,
      RoadInstructionType.unknown => Icons.help,
    };
  }
}

/// Arrival card shown when destination reached.
class _ArrivalCard extends StatelessWidget {
  final ParsedRoadRoute route;
  final LatLng currentLocation;
  final VoidCallback onEndNavigation;

  const _ArrivalCard({
    required this.route,
    required this.currentLocation,
    required this.onEndNavigation,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.green.shade50,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.check_circle, size: 64, color: Colors.green),
          const SizedBox(height: 12),
          const Text(
            'You have arrived!',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Text(
            'EARIST Cavite Campus\n${route.formattedDistance} total',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: Colors.green.shade700),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: AppFilledButton(
              onPressed: onEndNavigation,
              label: 'End Navigation',
              backgroundColor: Colors.green,
            ),
          ),
        ],
      ),
    );
  }
}

/// Error card shown on GPS/network/routing failure.
class _ErrorCard extends StatelessWidget {
  final String message;
  final VoidCallback? onRetry;

  const _ErrorCard({required this.message, this.onRetry});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colorScheme.errorContainer,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.error_outline, size: 48, color: colorScheme.error),
          const SizedBox(height: 12),
          Text(
            'Navigation Error',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: colorScheme.error),
          ),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: colorScheme.onErrorContainer.withValues(alpha: 0.9)),
          ),
          if (onRetry != null) ...[
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 44,
              child: AppFilledButton(
                onPressed: onRetry,
                label: 'Retry',
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Drag handle for bottom cards.
class _SheetHandle extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 22,
      height: 4,
      decoration: BoxDecoration(
        color: Colors.grey.shade400,
        borderRadius: BorderRadius.circular(2),
      ),
    );
  }
}
