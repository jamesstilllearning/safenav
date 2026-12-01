/// SAFENAV CAVITE - Navigation Screen
///
/// Navigation and routing screen with search, route preview, and active navigation.
///
/// Visual design follows the Figma "Navigate (1)" (destination selection) and
/// "Navigate (2)" (route preview) references:
/// - Navigate (1): full-bleed campus map, "Navigate" title, floating white
///   search bar, white bottom sheet with a "Quick access" 2x2 grid of pill
///   buttons (Library / OSA / Canteen / Clinic).
/// - Navigate (2): same map and title, the search bar becomes a back-arrow +
///   destination name bar, floor chips 3 / 2 / 1 / G on the right, blue route
///   line with destination marker, bottom sheet with "6 mins · 20 m", the
///   accessible-route checkbox and a blue "Start" button.
///
/// Navigate (1) idle state follows the latest Figma reference (393 x 852 frame,
/// all sizes measured from the exported 2x image): white page, 24sp bold title,
/// 360 x 48 search bar, 174 x 39 "EARIST CAVITE CAMPUS" chip, 342 x 218 map card
/// (the interactive campus map) and a 139 x 45 "Quick access" pill. The pill is
/// a button: it opens the Quick Access screen ([AppRoutes.quickAccessRoute]).
///
/// Quick-access buttons resolve to real destinations from the parsed campus map
/// data (buildings + rooms with real-world coordinates). No mock data is used.
/// The accessible-route preference is stored in [navigationPreferencesProvider].
///
/// Data gap: projecting [NavigationRoute.geometry] (LatLng) onto the campus
/// illustration is not implemented yet. The route line and endpoint markers in
/// the preview follow the Figma layout ([_kIllustrativeRoute]) and are NOT
/// derived from the computed route. Set [_kShowIllustrativeRoute] to false to
/// hide them until projection exists. Per-floor map switching is also not
/// implemented (the floor chips are local UI state only).
library;

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/router/app_routes.dart';
import '../providers/navigation_providers.dart';
import '../providers/navigation_controller.dart'
    show
        NavigationControllerState,
        NavigationIdle,
        NavigationInitializing,
        NavigationReady,
        NavigationActive,
        NavigationError,
        navigationControllerProvider,
        navigationStateProvider;
import '../../data/models/navigation_models.dart';
import 'widgets/active_navigation_view.dart';
import '../../../../shared/widgets/widgets.dart';

/// Design tokens sampled from the Figma "Navigate (1)" / "Navigate (2)" frames.
class _NavTokens {
  const _NavTokens._();

  static const Color mapBackground = Color(0xFFCCFAFF);
  static const Color sheet = Colors.white;
  static const Color sheetHandle = Color(0xFF5D5D5D);
  static const Color text = Colors.black;
  static const Color muted = Color(0xFF5D5D5D);
  static const Color hint = Color(0xFF5E5E5E);
  static const Color quickAccessLabel = Color(0xFF4A4A4A);
  static const Color pill = Color(0xFFC4D6D8);
  static const Color blue = Color(0xFF0720C0); // Start button
  static const Color route = Color(0xFF0010BE); // route line, start dot, checkbox
  static const Color marker = Color(0xFF0020EE); // destination marker, selected chip
  static const Color floorGround = Color(0xFFFFF4F4);

  // Navigate (1) idle-state tokens (sampled from the Figma export)
  static const Color background = Colors.white;
  static const Color surface = Color(0xFFEEE7E7); // search bar + Quick access pill
  static const Color campusChip = Color(0xFFD9D9D9);
  static const Color mapCardFill = Color(0xFFFFFFF5);
  static const Color mapBorder = Color(0xFFCCFAFF); // 1dp border of card + pill
  static const Color idleGrey = Color(0xFF5D5D5D); // hint, search icon, "Quick access"

  /// Figma frame size; overlay coordinates are expressed in this space and
  /// scaled to the rendered map area.
  static const double frameWidth = 393;
  static const double frameHeight = 852;
}

/// Set to false to hide the Figma-positioned route line and markers until
/// LatLng -> illustration projection is implemented.
const bool _kShowIllustrativeRoute = true;

/// Route polyline in the 393 x 852 Figma frame: destination (top right) down,
/// left along the road, down to the start point.
const List<Offset> _kIllustrativeRoute = [
  Offset(267, 198),
  Offset(267, 268),
  Offset(124, 268),
  Offset(124, 545),
  Offset(200, 545),
];

/// Navigation screen - Navigate tab in bottom navigation
class NavigationScreen extends ConsumerStatefulWidget {
  const NavigationScreen({super.key});

  @override
  ConsumerState<NavigationScreen> createState() => _NavigationScreenState();
}

class _NavigationScreenState extends ConsumerState<NavigationScreen> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();

  // Map transformation controller for zoom / pan / recenter on the campus map.
  final TransformationController _mapController = TransformationController();

  // Floor selection state for route preview (Figma Navigate 2: chips 3 / 2 / 1 / G).
  // Local UI state only — the campus map is a single static image so
  // per-floor map switching is not yet implemented.
  String _selectedFloor = '1';

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocus.dispose();
    _mapController.dispose();
    super.dispose();
  }

  /// Return the map to its default position and scale.
  void _recenterMap() {
    _mapController.value = Matrix4.identity();
  }

  Widget _buildRecenterButton() {
    return AppIconButton(
      onPressed: _recenterMap,
      icon: Icons.center_focus_strong,
      tooltip: 'Recenter map',
      semanticLabel: 'Recenter campus map',
    );
  }

  @override
  Widget build(BuildContext context) {
    // Activate voice guidance integration listener
    ref.watch(voiceGuidanceIntegrationProvider);

    // Keep route / destination providers alive and rebuild on change.
    ref.watch(navigationRouteProvider);
    ref.watch(navigationDestinationProvider);
    final navState = ref.watch(navigationStateProvider);

    return switch (navState) {
      NavigationIdle() => _buildDestinationSelection(context),
      NavigationInitializing() => _buildInitializingState(context, navState),
      NavigationReady() => _buildRoutePreview(context, navState),
      NavigationActive() => _buildActiveNavigation(context, navState),
      NavigationError() => _buildErrorState(context, navState),
      _ => _buildDestinationSelection(context),
    };
  }

  // -----------------------------------------------------------------------
  // Shared header: "Navigate" title (Figma shows it on both screens)
  // -----------------------------------------------------------------------

  Widget _buildTitle({double top = 16}) {
    return Padding(
      padding: EdgeInsets.fromLTRB(16, top, 16, 0),
      child: const Text(
        'Navigate',
        style: TextStyle(
          color: _NavTokens.text,
          fontSize: 24,
          fontWeight: FontWeight.w700,
          height: 1.2,
        ),
      ),
    );
  }

  // -----------------------------------------------------------------------
  // Navigate (1) - Destination selection (idle)
  // -----------------------------------------------------------------------

  Widget _buildDestinationSelection(BuildContext context) {
    // Figma title line box starts 29dp from the frame top. The frame has no
    // status bar, so offset from the system inset (min 24dp = Android status bar).
    final safeTop = MediaQuery.paddingOf(context).top;
    final titleTop = (safeTop < 24 ? 24.0 : safeTop) + 5;

    return Scaffold(
      backgroundColor: _NavTokens.background,
      resizeToAvoidBottomInset: false,
      body: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.only(bottom: 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildTitle(top: titleTop), // text 24sp, line box 28.8dp
            const SizedBox(height: 21.2), // search bar top = title top + 50
            Padding(
              padding: const EdgeInsets.fromLTRB(17, 0, 16, 0), // 360dp wide
              child: _buildSearchField(),
            ),
            const SizedBox(height: 80),
            Padding(
              padding: const EdgeInsets.fromLTRB(25, 0, 26, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const _CampusLabelChip(label: 'EARIST CAVITE CAMPUS'),
                  const SizedBox(height: 7),
                  _buildCampusMapCard(),
                  const SizedBox(height: 7),
                  _QuickAccessPill(
                    onTap: () => context.push(AppRoutes.quickAccessRoute),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Map card: 342 x 218dp, 1dp #CCFAFF border, 12dp corners, holding the
  /// interactive campus map. The recenter button sits in its top-right corner.
  Widget _buildCampusMapCard() {
    const radius = 12.0;
    return AspectRatio(
      aspectRatio: 342 / 218,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: _NavTokens.mapCardFill,
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: _NavTokens.mapBorder),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius - 1),
          child: Stack(
            children: [
              Positioned.fill(
                child: _CampusMap(
                  controller: _mapController,
                  backgroundColor: _NavTokens.mapCardFill,
                ),
              ),
              Positioned(top: 4, right: 4, child: _buildRecenterButton()),
            ],
          ),
        ),
      ),
    );
  }

  /// Search bar: 360 x 48dp, #EEE7E7, 12dp corners. 18dp icon centred 19dp from
  /// the left edge, 16sp hint starting 44dp from the left edge (#5D5D5D).
  Widget _buildSearchField() {
    final hasText = _searchController.text.isNotEmpty;

    return Container(
      height: 48,
      decoration: BoxDecoration(
        color: _NavTokens.surface,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          const SizedBox(width: 10),
          const Icon(Icons.search, size: 18, color: _NavTokens.idleGrey),
          const SizedBox(width: 16),
          Expanded(
            child: TextField(
              controller: _searchController,
              focusNode: _searchFocus,
              textInputAction: TextInputAction.search,
              cursorColor: _NavTokens.text,
              style: const TextStyle(color: _NavTokens.text, fontSize: 16),
              decoration: const InputDecoration.collapsed(
                hintText: 'Search room, building, or facility',
                hintStyle: TextStyle(color: _NavTokens.idleGrey, fontSize: 16),
              ),
              onChanged: (value) {
                ref.read(searchQueryProvider.notifier).state = value;
                setState(() {}); // refresh the clear button
              },
              onSubmitted: (query) => _handleSearchSubmit(query),
            ),
          ),
          if (hasText)
            IconButton(
              icon: const Icon(Icons.clear, size: 18, color: _NavTokens.idleGrey),
              tooltip: 'Clear search',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
              onPressed: () {
                _searchController.clear();
                ref.read(searchQueryProvider.notifier).state = '';
                _searchFocus.unfocus();
                setState(() {});
              },
            )
          else
            const SizedBox(width: 12),
        ],
      ),
    );
  }

  // -----------------------------------------------------------------------
  // Navigate (2) - Route preview (ready)
  // -----------------------------------------------------------------------

  Widget _buildRoutePreview(BuildContext context, NavigationControllerState state) {
    final ready = state as NavigationReady;
    final route = ready.route;
    final dest = route.end;
    final preferences = ref.watch(navigationPreferencesProvider);
    const floors = ['3', '2', '1', 'G'];

    return Scaffold(
      backgroundColor: _NavTokens.mapBackground,
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: [
          Positioned.fill(child: _CampusMap(controller: _mapController)),

          // Route line + destination marker (Figma-positioned, see library docs)
          if (_kShowIllustrativeRoute) const Positioned.fill(child: _RouteOverlay()),

          // Title + destination bar + floor chips
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildTitle(),
                  const SizedBox(height: 20),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: _DestinationBar(name: dest.name, onBack: _clearRoute),
                  ),
                  const SizedBox(height: 21),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 15),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _buildRecenterButton(),
                          const SizedBox(height: 10),
                          for (var i = 0; i < floors.length; i++) ...[
                            if (i > 0) const SizedBox(height: 3),
                            _FloorChip(
                              floor: floors[i],
                              selected: _selectedFloor == floors[i],
                              onSelected: (v) => setState(() => _selectedFloor = v),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Route preview bottom sheet: time/distance, accessible route, Start
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: _buildRoutePreviewSheet(context, route, preferences),
          ),
        ],
      ),
    );
  }

  Widget _buildRoutePreviewSheet(
    BuildContext context,
    NavigationRoute route,
    NavigationPreferences preferences,
  ) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    void toggleAccessible() {
      ref.read(navigationPreferencesProvider.notifier).state =
          preferences.copyWith(accessibleRoute: !preferences.accessibleRoute);
    }

    return _BottomSheetFrame(
      padding: EdgeInsets.fromLTRB(28, 10, 28, 38 + bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Center(child: _SheetHandle()),
          const SizedBox(height: 22),

          // "6 mins · 20 m"
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: Text(
                  route.formattedDuration,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _NavTokens.text,
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              const Text('·', style: TextStyle(color: _NavTokens.muted, fontSize: 14)),
              const SizedBox(width: 8),
              Text(
                route.formattedDistance,
                style: const TextStyle(color: _NavTokens.muted, fontSize: 14),
              ),
            ],
          ),

          const SizedBox(height: 18),

          // Accessible route checkbox (Figma Navigate 2; checked by default)
          Semantics(
            container: true,
            checked: preferences.accessibleRoute,
            label: 'Accessible route, no stairs',
            excludeSemantics: true,
            onTap: toggleAccessible,
            child: InkWell(
              onTap: toggleAccessible,
              borderRadius: BorderRadius.circular(4),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    SizedBox(
                      width: 18,
                      height: 18,
                      child: IgnorePointer(
                        child: Checkbox(
                          value: preferences.accessibleRoute,
                          onChanged: (_) {},
                          activeColor: _NavTokens.route,
                          checkColor: Colors.white,
                          side: const BorderSide(color: _NavTokens.route, width: 2),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
                          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'Accessible route (no stair)',
                        style: TextStyle(color: _NavTokens.text, fontSize: 14),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          const SizedBox(height: 32),

          // Start button
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 269),
              child: Semantics(
                button: true,
                label: 'Start navigation to ${route.end.name}',
                excludeSemantics: true,
                onTap: () => _beginActiveNavigation(route),
                child: Material(
                  color: _NavTokens.blue,
                  clipBehavior: Clip.antiAlias,
                  shape: const StadiumBorder(),
                  child: InkWell(
                    onTap: () => _beginActiveNavigation(route),
                    child: const SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: Center(
                        child: Text(
                          'Start',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // -----------------------------------------------------------------------
  // Other states (not covered by the Figma references; behaviour unchanged)
  // -----------------------------------------------------------------------

  Widget _buildInitializingState(BuildContext context, NavigationControllerState state) {
    final initializing = state as NavigationInitializing;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Navigate',
          style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
        ),
        centerTitle: false,
        automaticallyImplyLeading: false,
      ),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const InlineLoading(message: 'Computing route...'),
            const SizedBox(height: 16),
            Text('Computing route to ${initializing.destination.name}...'),
          ],
        ),
      ),
    );
  }

  Widget _buildActiveNavigation(BuildContext context, NavigationControllerState state) {
    final active = state as NavigationActive;
    return ActiveNavigationView(
      session: active.session,
      onEndNavigation: () => ref.read(navigationControllerProvider.notifier).endNavigation(),
    );
  }

  Widget _buildErrorState(BuildContext context, NavigationControllerState state) {
    final error = state as NavigationError;
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Navigate',
          style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
        ),
        centerTitle: false,
        automaticallyImplyLeading: false,
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 80,
                height: 80,
                decoration: BoxDecoration(
                  color: colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(40),
                ),
                child: Icon(
                  Icons.error_outline,
                  size: 40,
                  color: colorScheme.error,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Navigation Error',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              Text(
                error.message,
                style: Theme.of(context).textTheme.bodyMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              AppFilledButton(
                onPressed: () => ref.read(navigationControllerProvider.notifier).endNavigation(),
                label: 'OK',
                size: ButtonSize.large,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // -----------------------------------------------------------------------
  // Actions (unchanged behaviour)
  // -----------------------------------------------------------------------

  void _handleSearchSubmit(String query) {
    if (query.trim().isNotEmpty) {
      _searchFocus.unfocus();
      _selectQuickAccessDestination(query);
    }
  }

  Future<void> _selectQuickAccessDestination(String query) async {
    ref.read(searchQueryProvider.notifier).state = query;
    try {
      final results = await ref.read(destinationSearchProvider.future);
      if (results.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('No matching destination for "$query"')),
          );
        }
        return;
      }
      final destination = results.first;
      if (mounted) {
        ref.read(navigationControllerProvider.notifier).startNavigation(
              destination: destination,
            );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not resolve destination')),
        );
      }
    }
  }

  void _beginActiveNavigation(NavigationRoute route) {
    ref.read(navigationControllerProvider.notifier).beginActiveNavigation(route);
  }

  void _clearRoute() {
    ref.read(navigationDestinationProvider.notifier).state = null;
    ref.read(selectedIndoorStartPointProvider.notifier).state = null;
    ref.read(selectedOutdoorStartPointProvider.notifier).state = null;
    ref.read(useGpsStartProvider.notifier).state = true;
    ref.read(navigationControllerProvider.notifier).endNavigation();
  }
}

// -----------------------------------------------------------------------
// Helper widgets
// -----------------------------------------------------------------------

/// Full-bleed campus map used behind both Navigate screens.
///
/// The map is rendered as a PNG image (never a WebView) inside an
/// [InteractiveViewer] so users can zoom, pan, and recentre it. [BoxFit.contain]
/// keeps the complete map visible at its original proportions.
class _CampusMap extends StatelessWidget {
  final TransformationController controller;
  final Color backgroundColor;

  const _CampusMap({
    required this.controller,
    this.backgroundColor = _NavTokens.mapBackground,
  });

  @override
  Widget build(BuildContext context) {
    return InteractiveViewer(
      transformationController: controller,
      minScale: 1.0,
      maxScale: 4.0,
      clipBehavior: Clip.none,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          return ColoredBox(
            color: backgroundColor,
            child: SizedBox.fromSize(
              size: size,
              child: Image.asset(
                'assets/maps/campus.png',
                width: size.width,
                height: size.height,
                fit: BoxFit.contain,
                alignment: Alignment.center,
                errorBuilder: _buildImageError,
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildImageError(BuildContext context, Object error, StackTrace? stackTrace) {
    return ColoredBox(
      color: _NavTokens.mapBackground,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 48, color: Colors.red),
            const SizedBox(height: 8),
            Text(
              'Campus map unavailable',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              'The campus map could not be rendered.',
              style: Theme.of(context).textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

/// White bottom sheet with 32dp rounded top corners.
class _BottomSheetFrame extends StatelessWidget {
  final EdgeInsetsGeometry padding;
  final Widget child;

  const _BottomSheetFrame({required this.padding, required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: const BoxDecoration(
        color: _NavTokens.sheet,
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
      child: child,
    );
  }
}

/// Grey drag handle at the top of the bottom sheets.
class _SheetHandle extends StatelessWidget {
  const _SheetHandle();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 22,
      height: 4,
      decoration: BoxDecoration(
        color: _NavTokens.sheetHandle,
        borderRadius: BorderRadius.circular(2),
      ),
    );
  }
}

/// Campus label chip: 174 x 39dp, #D9D9D9, 12dp corners, 10sp medium black
/// label starting 18.5dp from the left edge.
class _CampusLabelChip extends StatelessWidget {
  final String label;

  const _CampusLabelChip({required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 174,
      height: 39,
      padding: const EdgeInsets.only(left: 18.5),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        color: _NavTokens.campusChip,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        label,
        maxLines: 1,
        style: const TextStyle(
          color: _NavTokens.text,
          fontSize: 10,
          fontWeight: FontWeight.w500,
          height: 1.2,
        ),
      ),
    );
  }
}

/// "Quick access" pill: 139 x 45dp, #EEE7E7, 1dp #CCFAFF border, 19dp corners,
/// 16sp semibold #5D5D5D label starting 20dp from the left edge. Opens the
/// Quick Access screen.
class _QuickAccessPill extends StatelessWidget {
  final VoidCallback onTap;

  const _QuickAccessPill({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Quick access',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: _NavTokens.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(19),
          side: const BorderSide(color: _NavTokens.mapBorder),
        ),
        child: InkWell(
          onTap: onTap,
          child: Container(
            width: 139,
            height: 45,
            padding: const EdgeInsets.only(left: 20),
            alignment: Alignment.centerLeft,
            child: const Text(
              'Quick access',
              maxLines: 1,
              style: TextStyle(
                color: _NavTokens.idleGrey,
                fontSize: 16,
                fontWeight: FontWeight.w600,
                height: 1.2,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Route-preview search-bar replacement: back arrow + destination name.
class _DestinationBar extends StatelessWidget {
  final String name;
  final VoidCallback onBack;

  const _DestinationBar({required this.name, required this.onBack});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Back to destination selection. Destination: $name',
      excludeSemantics: true,
      onTap: onBack,
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onBack,
          child: SizedBox(
            height: 50,
            child: Row(
              children: [
                const SizedBox(
                  width: 56,
                  child: Center(
                    child: Icon(Icons.arrow_back_ios_new, size: 12, color: _NavTokens.text),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(right: 16),
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: _NavTokens.text,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Floor selector chip (Figma Navigate 2: 3 / 2 / 1 / G), 24dp square.
class _FloorChip extends StatelessWidget {
  final String floor;
  final bool selected;
  final ValueChanged<String> onSelected;

  const _FloorChip({
    required this.floor,
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final Color fill = selected
        ? _NavTokens.marker
        : (floor == 'G' ? _NavTokens.floorGround : Colors.white);

    return Semantics(
      button: true,
      selected: selected,
      label: floor == 'G' ? 'Ground floor' : 'Floor $floor',
      excludeSemantics: true,
      onTap: () => onSelected(floor),
      child: Material(
        color: fill,
        borderRadius: BorderRadius.circular(5),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => onSelected(floor),
          child: SizedBox(
            width: 24,
            height: 24,
            child: Center(
              child: Text(
                floor,
                style: TextStyle(
                  color: selected ? Colors.white : _NavTokens.text,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  height: 1.0,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Blue route line, start dot and destination marker (Figma Navigate 2).
class _RouteOverlay extends StatelessWidget {
  const _RouteOverlay();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final sx = constraints.maxWidth / _NavTokens.frameWidth;
        final sy = constraints.maxHeight / _NavTokens.frameHeight;
        final dest = _kIllustrativeRoute.first;

        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(child: CustomPaint(painter: _RoutePainter(sx: sx, sy: sy))),
            // Destination marker: blue disc with white ring
            Positioned(
              left: dest.dx * sx - 15,
              top: dest.dy * sy - 15,
              child: Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  color: _NavTokens.marker,
                  shape: BoxShape.circle,
                ),
                child: Container(
                  width: 17,
                  height: 17,
                  decoration: BoxDecoration(
                    color: _NavTokens.marker,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 3.5),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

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

    canvas.drawPath(
      path,
      Paint()
        ..color = _NavTokens.route
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeJoin = StrokeJoin.miter
        ..strokeCap = StrokeCap.butt
        ..isAntiAlias = true,
    );

    // Start dot at the end of the line
    final start = _kIllustrativeRoute.last;
    canvas.drawCircle(
      Offset(start.dx * sx, start.dy * sy),
      5,
      Paint()..color = _NavTokens.route,
    );
  }

  @override
  bool shouldRepaint(_RoutePainter old) => old.sx != sx || old.sy != sy;
}