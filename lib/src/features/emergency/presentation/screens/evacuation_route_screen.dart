/// SAFENAV CAVITE - Evacuation Route Screen
///
/// Evacuation route screen per Figma "Emergency (2)" reference:
/// - White screen, bold "Evacuation route" title
/// - Grey search field
/// - "Help requested" status banner
/// - Campus illustration map (assets/maps/campus_illustration.svg) with the
///   "You're here" marker, yellow route line and exit label overlay
/// - Action buttons: Share Location, Show the nearest safe zone,
///   Call Security Campus
/// - "Nearest Exits" list: black pill rows with a yellow GO button
///
/// Uses the campus illustration SVG as the visual map background (not
/// OpenStreetMap). No graph data is modified or regenerated. The "You're here"
/// marker is only drawn when a real GPS location is available; otherwise a
/// location-unavailable state is shown.
///
/// Data gaps vs Figma:
/// - The navigation graph does not define explicit "exit" nodes, so the
///   "Nearest Exits" list is fed by the nearest assembly point from the
///   emergency repository.
/// - Projecting geographic LatLng onto the SVG viewBox is not implemented yet.
///   The route line and marker positions follow the Figma layout
///   ([_kIllustrativeRoute]) and are NOT derived from live coordinates. Set
///   [_kShowIllustrativeRoute] to false to hide the line and exit label until
///   projection exists.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart' hide NavigationDestination;
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../shared/widgets/widgets.dart';
import '../../data/models/emergency_report.dart';
import '../../data/models/evacuation_destination.dart';
import '../../data/services/evacuation_route_service.dart';
import '../providers/emergency_providers.dart';
import '../providers/evacuation_providers.dart';
import '../../../navigation/data/models/navigation_models.dart';
import '../../../navigation/presentation/providers/navigation_providers.dart';
import '../../../../core/router/app_routes.dart';

/// Design tokens sampled from the Figma "Emergency (2)" frame.
class _EvacTokens {
  const _EvacTokens._();

  static const Color background = Colors.white;
  static const Color surface = Color(0xFFEFEFEF); // search, banner, list panel
  static const Color text = Colors.black;
  static const Color hint = Color(0xFF5E5E5E);
  static const Color green = Color(0xFF3CBD2A); // borders, exit label, check
  static const Color greenFill = Color(0xFFC4F2B9); // light green buttons
  static const Color greenText = Color(0xFF0F6B0A);
  static const Color purple = Color(0xFF522E6B);
  static const Color yellow = Color(0xFFF0DC00); // route line + GO
  static const Color userDot = Color(0xFF0020EE);
  static const Color userHalo = Color(0xFF6AEBFA);

  /// Map frame in Figma: 347 x 232 (design px). Overlay coordinates below are
  /// expressed in this space and scaled to the rendered map size.
  static const double mapWidth = 347;
  static const double mapHeight = 232;
}

/// Set to false to hide the Figma-positioned route line and exit label until
/// LatLng -> SVG projection is implemented.
const bool _kShowIllustrativeRoute = true;

/// When true, the "Help requested" banner is only shown while the user has an
/// active emergency report, so it never claims help is coming when no alert
/// was sent.
const bool _kHelpBannerRequiresActiveReport = true;

/// Route polyline from the exit (bottom-left) to the user marker, in the
/// 347 x 232 design space of the Figma map.
const List<Offset> _kIllustrativeRoute = [
  Offset(91, 212),
  Offset(91, 112),
  Offset(157, 112),
  Offset(157, 131),
  Offset(249, 131),
  Offset(249, 120),
  Offset(292, 120),
  Offset(292, 98),
];

/// "You're here" marker centre in the design space.
const Offset _kUserMarker = Offset(290, 94);

/// Evacuation route screen - displayed when user taps "Enter evacuation route"
class EvacuationRouteScreen extends ConsumerStatefulWidget {
  const EvacuationRouteScreen({super.key});

  @override
  ConsumerState<EvacuationRouteScreen> createState() => _EvacuationRouteScreenState();
}

class _EvacuationRouteScreenState extends ConsumerState<EvacuationRouteScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  AssemblyPoint? _nearestAssemblyPoint;
  bool _assemblyPointLoading = true;
  CampusEmergencyContact? _campusSecurityContact;
  EmergencyLocation? _currentLocation;
  bool _locationLoading = true;

  @override
  void initState() {
    super.initState();
    _loadAssemblyPoint();
    _loadCampusSecurityContact();
    _loadCurrentLocation();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  // -----------------------------------------------------------------------
  // Data + actions (unchanged behaviour)
  // -----------------------------------------------------------------------

  Future<void> _loadAssemblyPoint() async {
    final locationResult = await ref.read(currentEmergencyLocationProvider.future);
    if (locationResult == null) {
      if (mounted) setState(() => _assemblyPointLoading = false);
      return;
    }

    final repository = ref.read(emergencyRepositoryProvider);
    final result = await repository.getNearestAssemblyPoint(locationResult.latLng);
    result.fold(
      (failure) {
        // Stop the loading spinner so the empty state can be shown.
        if (mounted) setState(() => _assemblyPointLoading = false);
      },
      (point) {
        if (mounted) {
          setState(() {
            _nearestAssemblyPoint = point;
            _assemblyPointLoading = false;
          });
        }
      },
    );
  }

  Future<void> _loadCampusSecurityContact() async {
    final repository = ref.read(emergencyRepositoryProvider);
    final result = await repository.getCampusEmergencyContacts();
    result.fold(
      (failure) => {},
      (contacts) {
        if (contacts.isEmpty) {
          if (mounted) setState(() => _campusSecurityContact = null);
          return;
        }
        final security = contacts.firstWhere(
          (c) => c.isCampusSecurity || c.role.toLowerCase().contains('security'),
          orElse: () => contacts.first,
        );
        if (mounted) {
          setState(() => _campusSecurityContact = security);
        }
      },
    );
  }

  Future<void> _loadCurrentLocation() async {
    final locationResult = await ref.read(currentEmergencyLocationProvider.future);
    if (mounted) {
      setState(() {
        _currentLocation = locationResult;
        _locationLoading = false;
      });
    }
  }

  Future<void> _shareLocation() async {
    final locationResult = await ref.read(currentEmergencyLocationProvider.future);
    if (locationResult == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Unable to get your location.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }

    final shareText =
        'My location: ${locationResult.latitude.toStringAsFixed(6)}, ${locationResult.longitude.toStringAsFixed(6)}';
    await SharePlus.instance.share(ShareParams(
      text: shareText,
      subject: 'SAFENAV - My Location',
    ));
  }

  Future<void> _showNearestSafeZone() async {
    if (_nearestAssemblyPoint == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No safe zone data available.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }

    final destination = NavigationDestination(
      id: 'assembly_${_nearestAssemblyPoint!.id}',
      name: _nearestAssemblyPoint!.name,
      type: DestinationType.assemblyPoint(),
      coordinates: _nearestAssemblyPoint!.latLng,
      description: 'Nearest Safe Zone / Assembly Point',
      isAssemblyPoint: true,
    );

    ref.read(navigationDestinationProvider.notifier).state = destination;
    if (mounted) {
      Navigator.pushNamed(context, '/navigation');
    }
  }

  Future<void> _callSecurityCampus() async {
    final phone = _campusSecurityContact?.phone;
    if (phone == null || phone.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Campus security phone number not available.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }

    final uri = Uri.parse('tel:$phone');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not launch phone dialer for $phone'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  // -----------------------------------------------------------------------
  // Build
  // -----------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final hasActiveReport = ref.watch(activeEmergencyReportProvider).maybeWhen(
          data: (report) => report != null && report.isActive,
          orElse: () => false,
        );
    final showBanner = !_kHelpBannerRequiresActiveReport || hasActiveReport;

    return Scaffold(
      backgroundColor: _EvacTokens.background,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildHeader(),
              const SizedBox(height: 20),
              _buildSearchField(),
              if (showBanner) ...[
                const SizedBox(height: 35),
                _buildHelpBanner(),
                const SizedBox(height: 9),
              ] else
                const SizedBox(height: 24),
              _buildMap(),
              const SizedBox(height: 17),
              _buildActionsRow(),
              const SizedBox(height: 8),
              _buildExitsPanel(),
              const SizedBox(height: 17),
              _buildSafeRoutesPanel(ref),
            ],
          ),
        ),
      ),
    );
  }

  // -----------------------------------------------------------------------
  // Header + search
  // -----------------------------------------------------------------------

  Widget _buildHeader() {
    return const Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Text(
        'Evacuation route',
        style: TextStyle(
          color: _EvacTokens.text,
          fontSize: 24,
          fontWeight: FontWeight.w700,
          height: 1.2,
        ),
      ),
    );
  }

  Widget _buildSearchField() {
    const radius = BorderRadius.all(Radius.circular(12));
    const noBorder = OutlineInputBorder(borderRadius: radius, borderSide: BorderSide.none);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: SizedBox(
        height: 50,
        child: TextField(
          controller: _searchController,
          onChanged: (value) => setState(() => _query = value.trim().toLowerCase()),
          textInputAction: TextInputAction.search,
          cursorColor: _EvacTokens.text,
          style: const TextStyle(color: _EvacTokens.text, fontSize: 16),
          decoration: const InputDecoration(
            filled: true,
            fillColor: _EvacTokens.surface,
            hintText: 'Search room, building, or facility',
            hintStyle: TextStyle(color: _EvacTokens.hint, fontSize: 16),
            prefixIcon: Icon(Icons.search, color: Color(0xFF444444), size: 20),
            contentPadding: EdgeInsets.symmetric(vertical: 14),
            border: noBorder,
            enabledBorder: noBorder,
            focusedBorder: noBorder,
          ),
        ),
      ),
    );
  }

  // -----------------------------------------------------------------------
  // "Help requested" banner
  // -----------------------------------------------------------------------

  Widget _buildHelpBanner() {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(horizontal: 23),
      padding: const EdgeInsets.fromLTRB(21, 11, 21, 10),
      decoration: BoxDecoration(
        color: _EvacTokens.surface,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 16,
                height: 16,
                decoration: BoxDecoration(
                  color: _EvacTokens.green,
                  borderRadius: BorderRadius.circular(3),
                ),
                child: const Icon(Icons.check, color: Colors.white, size: 13),
              ),
              const SizedBox(width: 8),
              const Text(
                'Help requested',
                style: TextStyle(
                  color: _EvacTokens.text,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Campus security has your location and is sending someone to assist you.',
            style: TextStyle(
              color: _EvacTokens.text,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              height: 1.2,
            ),
          ),
        ],
      ),
    );
  }

  // -----------------------------------------------------------------------
  // Map: campus illustration + overlay
  // -----------------------------------------------------------------------

  Widget _buildMap() {
    final showMarkers = _currentLocation != null;
    final showRoute = showMarkers && _kShowIllustrativeRoute && _nearestAssemblyPoint != null;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 23),
      child: AspectRatio(
        aspectRatio: _EvacTokens.mapWidth / _EvacTokens.mapHeight,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Container(
            color: _EvacTokens.surface,
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Campus illustration (visual campus map)
                SvgPicture.asset(
                  'assets/maps/campus_illustration.svg',
                  fit: BoxFit.cover,
                ),

                // Route + markers overlay (scaled from the 347 x 232 design space)
                if (showMarkers)
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final w = constraints.maxWidth;
                      final h = constraints.maxHeight;
                      final sx = w / _EvacTokens.mapWidth;
                      final sy = h / _EvacTokens.mapHeight;

                      return Stack(
                        clipBehavior: Clip.none,
                        children: [
                          if (showRoute)
                            Positioned.fill(
                              child: CustomPaint(painter: _RoutePainter(sx: sx, sy: sy)),
                            ),

                          // Exit label (bottom-left, where the route starts)
                          if (showRoute)
                            Positioned(
                              left: 71 * sx,
                              bottom: 0,
                              child: _ExitLabel(label: _nearestAssemblyPoint!.name),
                            ),

                          // Halo + "You're here" dot
                          Positioned(
                            left: _kUserMarker.dx * sx - 15,
                            top: _kUserMarker.dy * sy - 15,
                            child: Container(
                              width: 30,
                              height: 30,
                              alignment: Alignment.center,
                              decoration: const BoxDecoration(
                                color: _EvacTokens.userHalo,
                                shape: BoxShape.circle,
                              ),
                              child: Container(
                                width: 16,
                                height: 16,
                                decoration: BoxDecoration(
                                  color: _EvacTokens.userDot,
                                  shape: BoxShape.circle,
                                  border: Border.all(color: Colors.white, width: 3),
                                ),
                              ),
                            ),
                          ),

                          // "You're here" label above the dot
                          Positioned(
                            left: _kUserMarker.dx * sx - 40,
                            top: _kUserMarker.dy * sy - 15 - 17,
                            width: 80,
                            child: const Text(
                              "You're here",
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: _EvacTokens.text,
                                fontSize: 8.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),

                // Location loading / unavailable states
                if (_locationLoading)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: InlineLoading(message: 'Getting your location...'),
                    ),
                  )
                else if (_currentLocation == null)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: _LocationUnavailableState(),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // -----------------------------------------------------------------------
  // Action buttons + "Nearest Exits" title
  // -----------------------------------------------------------------------

  Widget _buildActionsRow() {
    const buttonHeight = 41.0;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 23),
      child: SizedBox(
        height: buttonHeight * 2 + 5,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Left column: Share Location (top) + "Nearest Exits" title (bottom)
            Expanded(
              flex: 97,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: _PillButton(
                      label: 'Share Location',
                      fontSize: 11,
                      height: buttonHeight,
                      fill: _EvacTokens.greenFill,
                      textColor: _EvacTokens.greenText,
                      borderColor: _EvacTokens.green,
                      semanticLabel: 'Share my location',
                      onPressed: _shareLocation,
                    ),
                  ),
                  const FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: EdgeInsets.only(bottom: 4),
                      child: Text(
                        'Nearest Exits',
                        style: TextStyle(
                          color: _EvacTokens.text,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Spacer(flex: 85),
            // Right column: Show the nearest safe zone + Call Security Campus
            Expanded(
              flex: 165,
              child: Column(
                children: [
                  _PillButton(
                    label: 'Show the nearest safe zone',
                    fontSize: 12,
                    height: buttonHeight,
                    fill: _EvacTokens.greenFill,
                    textColor: _EvacTokens.greenText,
                    borderColor: _EvacTokens.green,
                    semanticLabel: 'Show nearest safe zone',
                    onPressed: _showNearestSafeZone,
                  ),
                  const SizedBox(height: 5),
                  _PillButton(
                    label: 'Call Security Campus',
                    fontSize: 13,
                    height: buttonHeight,
                    fill: _EvacTokens.purple,
                    textColor: Colors.white,
                    borderColor: _EvacTokens.purple,
                    semanticLabel: 'Call campus security',
                    onPressed: _callSecurityCampus,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // -----------------------------------------------------------------------
  // Nearest Exits panel
  // -----------------------------------------------------------------------

  Widget _buildExitsPanel() {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(horizontal: 23),
      padding: const EdgeInsets.fromLTRB(17, 22, 17, 22),
      decoration: BoxDecoration(
        color: _EvacTokens.surface,
        borderRadius: BorderRadius.circular(8),
      ),
      child: _buildExitsContent(),
    );
  }

  Widget _buildExitsContent() {
    if (_assemblyPointLoading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Center(child: InlineLoading(message: 'Loading safe zones...')),
      );
    }

    final point = _nearestAssemblyPoint;
    if (point == null) {
      return const _EmptyAssemblyPointsState();
    }

    final building = point.buildingId ?? 'Assembly Point';
    final matchesQuery = _query.isEmpty ||
        point.name.toLowerCase().contains(_query) ||
        building.toLowerCase().contains(_query);

    if (!matchesQuery) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: Text(
            'No matching exits',
            style: TextStyle(
              color: _EvacTokens.hint,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      );
    }

    final spots = point.availableCapacity > 0
        ? '${point.availableCapacity} spots available'
        : 'At capacity';

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _ExitListItem(
          name: point.name,
          detail: building,
          semanticLabel: 'Go to ${point.name}, $building, $spots',
          onGo: _showNearestSafeZone,
        ),
      ],
    );
  }
}

  // -----------------------------------------------------------------------
  // Safe evacuation routes panel (Stage 5)
  //
  // Lists each designated evacuation destination together with the safe route
  // computed over the SVG campus navigation graph. Destinations in a
  // disconnected graph component are reported as unreachable; no route is
  // fabricated for them.
  // -----------------------------------------------------------------------

  Widget _buildSafeRoutesPanel(WidgetRef ref) {
    final destinations = ref.watch(designatedEvacuationDestinationsProvider);

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(horizontal: 23),
      padding: const EdgeInsets.fromLTRB(17, 22, 17, 22),
      decoration: BoxDecoration(
        color: _EvacTokens.surface,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Safe Evacuation Routes',
            style: TextStyle(
              color: _EvacTokens.text,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          ...destinations.map((dest) => _SafeRouteTile(destination: dest)),
        ],
      ),
    );
  }

/// Tile showing the safe-route result for one designated evacuation destination.
class _SafeRouteTile extends ConsumerWidget {
  final DesignatedEvacuationDestination destination;

  const _SafeRouteTile({required this.destination});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final resultAsync = ref.watch(evacuationRouteProvider(destination.id));

    return resultAsync.when(
      data: (result) => _SafeRouteTileData(
        destination: destination,
        result: result,
        onGo: result.isReachable
            ? () => _navigateToEvacuationDestination(context, ref, destination)
            : null,
      ),
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Center(child: InlineLoading(message: 'Computing safe route...')),
      ),
      error: (error, _) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: Text(
            'Unable to compute route: $error',
            style: TextStyle(
              color: _EvacTokens.hint,
              fontSize: 11,
            ),
          ),
        ),
      ),
    );
  }

  void _navigateToEvacuationDestination(
    BuildContext context,
    WidgetRef ref,
    DesignatedEvacuationDestination destination,
  ) {
    ref.read(navigationDestinationProvider.notifier).state =
        destination.toNavigationDestination();
    Navigator.pushNamed(context, AppRoutes.navigation);
  }
}

/// Read-only content of a computed safe-route result.
class _SafeRouteTileData extends StatelessWidget {
  final DesignatedEvacuationDestination destination;
  final EvacuationRouteResult result;
  final VoidCallback? onGo;

  const _SafeRouteTileData({
    required this.destination,
    required this.result,
    required this.onGo,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Semantics(
      button: true,
      enabled: onGo != null,
      label: destination.name,
      excludeSemantics: true,
      onTap: onGo,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: onGo != null ? Colors.white : Colors.grey.withValues(alpha: 0.25),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: onGo != null ? _EvacTokens.green : Colors.transparent,
            width: 1,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          destination.name,
                          style: const TextStyle(
                            color: _EvacTokens.text,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          result.isReachable
                              ? 'Safe route available · ${result.distanceText}'
                              : 'No safe route available',
                          style: TextStyle(
                            color: result.isReachable
                                ? _EvacTokens.greenText
                                : colorScheme.error,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  if (onGo != null)
                    Container(
                      width: 48,
                      height: 25,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: _EvacTokens.yellow,
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: const Text(
                        'GO',
                        style: TextStyle(
                          color: Colors.black,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                ],
              ),
              if (result.hasUnverifiedTransitions) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(
                      Icons.info_outline,
                      size: 14,
                      color: Colors.orange,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Route crosses unverified floor/building transitions — '
                        'follow at your own risk.',
                        style: TextStyle(
                          color: Colors.orange.shade700,
                          fontSize: 9.5,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
              if (!result.isReachable && result.unreachableReason != null) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(
                      Icons.block,
                      size: 14,
                      color: colorScheme.error,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        result.unreachableReason!,
                        style: TextStyle(
                          color: colorScheme.error,
                          fontSize: 9.5,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Draws the yellow route line + white start dot over the map.
class _RoutePainter extends CustomPainter {
  final double sx;
  final double sy;

  const _RoutePainter({required this.sx, required this.sy});

  @override
  void paint(Canvas canvas, Size size) {
    if (_kIllustrativeRoute.length < 2) return;

    final path = Path()
      ..moveTo(_kIllustrativeRoute.first.dx * sx, _kIllustrativeRoute.first.dy * sy);
    for (final p in _kIllustrativeRoute.skip(1)) {
      path.lineTo(p.dx * sx, p.dy * sy);
    }

    final line = Paint()
      ..color = _EvacTokens.yellow
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeJoin = StrokeJoin.miter
      ..strokeCap = StrokeCap.butt
      ..isAntiAlias = true;
    canvas.drawPath(path, line);

    // White start dot at the exit end of the route
    canvas.drawCircle(
      Offset(_kIllustrativeRoute.first.dx * sx, _kIllustrativeRoute.first.dy * sy),
      4.5,
      Paint()..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(_RoutePainter old) => old.sx != sx || old.sy != sy;
}

/// Green exit tag at the start of the route (Figma: "EXIT C").
class _ExitLabel extends StatelessWidget {
  final String label;

  const _ExitLabel({required this.label});

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 34, maxWidth: 110, minHeight: 18),
      child: Container(
        color: _EvacTokens.green,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        alignment: Alignment.center,
        child: Text(
          label.toUpperCase(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 8,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

/// Pill-shaped action button (Figma: green outlined / purple filled).
class _PillButton extends StatelessWidget {
  final String label;
  final double fontSize;
  final double height;
  final Color fill;
  final Color textColor;
  final Color borderColor;
  final String semanticLabel;
  final VoidCallback onPressed;

  const _PillButton({
    required this.label,
    required this.fontSize,
    required this.height,
    required this.fill,
    required this.textColor,
    required this.borderColor,
    required this.semanticLabel,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      excludeSemantics: true,
      onTap: onPressed,
      child: Material(
        color: fill,
        clipBehavior: Clip.antiAlias,
        shape: StadiumBorder(side: BorderSide(color: borderColor, width: 1)),
        child: InkWell(
          onTap: onPressed,
          child: SizedBox(
            width: double.infinity,
            height: height,
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      color: textColor,
                      fontSize: fontSize,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Black pill row with a yellow GO button (Figma "Nearest Exits" item).
class _ExitListItem extends StatelessWidget {
  final String name;
  final String detail;
  final String semanticLabel;
  final VoidCallback onGo;

  const _ExitListItem({
    required this.name,
    required this.detail,
    required this.semanticLabel,
    required this.onGo,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      excludeSemantics: true,
      onTap: onGo,
      child: Material(
        color: Colors.black,
        clipBehavior: Clip.antiAlias,
        shape: const StadiumBorder(side: BorderSide(color: _EvacTokens.green, width: 1)),
        child: InkWell(
          onTap: onGo,
          child: SizedBox(
            height: 40,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 0, 13, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '$name  ·  $detail',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    width: 48,
                    height: 25,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: _EvacTokens.yellow,
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: const Text(
                      'GO',
                      style: TextStyle(
                        color: Colors.black,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Empty state for assembly points when no data is available
class _EmptyAssemblyPointsState extends StatelessWidget {
  const _EmptyAssemblyPointsState();

  @override
  Widget build(BuildContext context) {
    return const Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.safety_check, size: 40, color: _EvacTokens.hint),
        SizedBox(height: 8),
        Text(
          'No assembly point data available',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: _EvacTokens.text,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
        SizedBox(height: 4),
        Text(
          'Assembly point data is not yet configured in the emergency system.',
          textAlign: TextAlign.center,
          style: TextStyle(color: _EvacTokens.hint, fontSize: 11),
        ),
      ],
    );
  }
}

/// Location unavailable state shown on the map when GPS location cannot be determined
class _LocationUnavailableState extends StatelessWidget {
  const _LocationUnavailableState();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(8),
      ),
      child: const Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.location_off, size: 32, color: _EvacTokens.hint),
          SizedBox(height: 8),
          Text(
            'Location unavailable',
            style: TextStyle(
              color: _EvacTokens.text,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
          SizedBox(height: 4),
          Text(
            'Unable to determine your current location. Please enable GPS and try again.',
            textAlign: TextAlign.center,
            style: TextStyle(color: _EvacTokens.hint, fontSize: 11),
          ),
        ],
      ),
    );
  }
}