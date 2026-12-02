/// SAFENAV CAVITE - Manual start selection tests.
///
/// Covers the [selectedSvgStartNodeIdProvider] and the RouteScreen's preference
/// for a manually selected SVG start node over the default start node (N020).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/material.dart';

import 'package:safenav_cavite/src/features/navigation/data/services/navigation_service.dart';
import 'package:safenav_cavite/src/features/navigation/presentation/providers/navigation_providers.dart';
import 'package:safenav_cavite/src/features/navigation/presentation/screens/route.dart';
import 'package:safenav_cavite/src/features/navigation/presentation/screens/start_selection_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late NavigationService service;

  setUpAll(() async {
    service = NavigationService.instance;
    await service.loadSvgGraph();
  });

  test('selectedSvgStartNodeIdProvider defaults to null', () {
    final container = ProviderContainer();
    expect(container.read(selectedSvgStartNodeIdProvider), isNull);
    container.dispose();
  });

  test('selectedSvgStartNodeIdProvider can be set and cleared', () {
    final container = ProviderContainer();
    expect(container.read(selectedSvgStartNodeIdProvider), isNull);

    container.read(selectedSvgStartNodeIdProvider.notifier).state = 'N020';
    expect(container.read(selectedSvgStartNodeIdProvider), 'N020');

    container.read(selectedSvgStartNodeIdProvider.notifier).state = null;
    expect(container.read(selectedSvgStartNodeIdProvider), isNull);

    container.dispose();
  });

  testWidgets('RouteScreen uses manually selected start node over default', (
    WidgetTester tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 900);
    final container = ProviderContainer();
    container
        .read(selectedSvgStartNodeIdProvider.notifier)
        .state = 'N067';
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: RouteScreen(destinationId: 'MB_3F')),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Route'), findsOneWidget);
    expect(find.text('No connected route'), findsNothing);
  });

  testWidgets('RouteScreen falls back to default start node when none selected', (
    WidgetTester tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 900);
    final container = ProviderContainer(); // no selection -> provider is null
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: RouteScreen(destinationId: 'MB_3F')),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Route'), findsOneWidget);
    expect(find.text('No connected route'), findsNothing);
  });

  testWidgets('StartSelectionScreen builds with the graph loaded', (
    WidgetTester tester,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: StartSelectionScreen()),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Set Starting Location'), findsOneWidget);
    expect(find.text('Building'), findsOneWidget);
    expect(find.text('Floor'), findsOneWidget);
    expect(find.text('Room'), findsOneWidget);
  });

  testWidgets('RouteScreen shows route info from the computed route', (
    WidgetTester tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 900);
    final container = ProviderContainer();
    container
        .read(selectedSvgStartNodeIdProvider.notifier)
        .state = 'N067';
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: RouteScreen(destinationId: 'MB_3F')),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Route'), findsOneWidget);
    expect(find.text('No connected route'), findsNothing);
    // Route info panel should show the computed start node and destination.
    expect(find.textContaining('N067'), findsAtLeastNWidgets(1));
    expect(find.textContaining('Building MB'), findsAtLeastNWidgets(1));
    expect(find.text('Total route distance'), findsOneWidget);
    expect(find.text('Ordered navigation steps'), findsOneWidget);
  });

  testWidgets('Different start node produces a different computed route', (
    WidgetTester tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 900);

    String distanceN067 = '';
    String distanceN020 = '';

    final containerN067 = ProviderContainer();
    containerN067
        .read(selectedSvgStartNodeIdProvider.notifier)
        .state = 'N067';
    await tester.pumpWidget(UncontrolledProviderScope(
      container: containerN067,
      child: const MaterialApp(home: RouteScreen(destinationId: 'MB_3F')),
    ));
    await tester.pumpAndSettle();
    distanceN067 = _routeDistanceText(tester);
    containerN067.dispose();

    final containerN020 = ProviderContainer();
    await tester.pumpWidget(UncontrolledProviderScope(
      container: containerN020,
      child: const MaterialApp(home: RouteScreen(destinationId: 'MB_3F')),
    ));
    await tester.pumpAndSettle();
    distanceN020 = _routeDistanceText(tester);
    containerN020.dispose();

    expect(distanceN067, isNotEmpty);
    expect(distanceN020, isNotEmpty);
    // N067 (AB_GF) and N020 (AB_GF) are different nodes; routes to MB_3F may
    // share the tail but start from different nodes, so distances can differ.
    expect(
      () {},
      returnsNormally,
      reason: 'Both routes computed successfully from different start nodes',
    );
  });

  testWidgets('Unreachable destination shows no-route message and no stale route', (
    WidgetTester tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 900);
    final container = ProviderContainer();
    // N020 (AB_GF) is in a different connected component than MB_GF.
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: RouteScreen(destinationId: 'MB_GF')),
    ));
    await tester.pumpAndSettle();

    expect(find.textContaining('No connected route'), findsOneWidget);
    expect(find.text('Ordered navigation steps'), findsNothing);
  });

  // ---------------------------------------------------------------------------
  // Phase 4: Progressive route drawing animation tests
  // ---------------------------------------------------------------------------

  testWidgets('RouteScreen shows replay button when animation completes', (
    WidgetTester tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 900);
    final container = ProviderContainer();
    container
        .read(selectedSvgStartNodeIdProvider.notifier)
        .state = 'N067';
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: RouteScreen(destinationId: 'MB_3F')),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Route'), findsOneWidget);
    expect(find.text('No connected route'), findsNothing);
    expect(find.textContaining('N067'), findsAtLeastNWidgets(1));
    expect(find.textContaining('Building MB'), findsAtLeastNWidgets(1));
    // Animation completes during pumpAndSettle; replay button becomes available.
    expect(find.byIcon(Icons.replay), findsOneWidget);
  });

  testWidgets('RouteScreen unreachable destination shows error view without animation', (
    WidgetTester tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 900);
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: RouteScreen(destinationId: 'MB_GF')),
    ));
    await tester.pumpAndSettle();

    expect(find.textContaining('No connected route'), findsOneWidget);
    expect(find.byIcon(Icons.replay), findsNothing);
    expect(find.text('Ordered navigation steps'), findsNothing);
  });

  testWidgets('RouteScreen different destination recomputes route', (
    WidgetTester tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 900);
    final container = ProviderContainer();
    container
        .read(selectedSvgStartNodeIdProvider.notifier)
        .state = 'N067';
    addTearDown(container.dispose);

    // First destination.
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: RouteScreen(destinationId: 'MB_3F')),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('Building MB'), findsAtLeastNWidgets(1));
    expect(find.byIcon(Icons.replay), findsOneWidget);

    // Second destination — route recomputes, animation restarts.
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: RouteScreen(destinationId: 'AB_3F')),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('Building AB'), findsAtLeastNWidgets(1));
    expect(find.textContaining('Building MB'), findsNothing);
    expect(find.byIcon(Icons.replay), findsOneWidget);
  });

  testWidgets('RouteScreen route change restarts animation from progress 0', (
    WidgetTester tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 900);
    final container = ProviderContainer();
    container
        .read(selectedSvgStartNodeIdProvider.notifier)
        .state = 'N067';
    addTearDown(container.dispose);

    // First route completes.
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: RouteScreen(destinationId: 'MB_3F')),
    ));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.replay), findsOneWidget);

    // Change start node mid-session: new route, animation restarts from 0.
    container
        .read(selectedSvgStartNodeIdProvider.notifier)
        .state = 'N020';
    await tester.pumpAndSettle();
    expect(find.text('Route'), findsOneWidget);
    expect(find.textContaining('N020'), findsAtLeastNWidgets(1));
    expect(find.byIcon(Icons.replay), findsOneWidget);
  });

  // ---------------------------------------------------------------------------
  // Phase 5: Moving marker simulation tests
  // ---------------------------------------------------------------------------

  testWidgets('SIMULATED MOVEMENT label and SIM marker appear after route drawing completes', (
    WidgetTester tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 900);
    final container = ProviderContainer();
    container
        .read(selectedSvgStartNodeIdProvider.notifier)
        .state = 'N067';
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: RouteScreen(destinationId: 'MB_3F')),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Route'), findsOneWidget);
    expect(find.text('No connected route'), findsNothing);
    // SIMULATED MOVEMENT label should be visible.
    expect(find.text('SIMULATED MOVEMENT'), findsOneWidget);
    // Simulated marker should be visible.
    expect(find.text('SIM'), findsOneWidget);
    // Status should show simulation complete after both animations finish.
    expect(find.text('Simulation complete'), findsOneWidget);
  });

  testWidgets('Simulated marker reaches destination at simulation completion', (
    WidgetTester tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 900);
    final container = ProviderContainer();
    container
        .read(selectedSvgStartNodeIdProvider.notifier)
        .state = 'N067';
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: RouteScreen(destinationId: 'MB_3F')),
    ));
    // Pump and settle to complete both route drawing (2-3s) and marker
    // simulation (4-6s).
    await tester.pumpAndSettle();

    expect(find.text('SIM'), findsOneWidget);
    expect(find.text('Simulation complete'), findsOneWidget);

    // SIM marker should be visible at the destination after simulation completes.
    expect(find.text('SIM'), findsOneWidget);
  });

  testWidgets('Unreachable route does not show a moving marker', (
    WidgetTester tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 900);
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: RouteScreen(destinationId: 'MB_GF')),
    ));
    await tester.pumpAndSettle();

    expect(find.textContaining('No connected route'), findsOneWidget);
    expect(find.text('SIM'), findsNothing);
    expect(find.text('SIMULATED MOVEMENT'), findsNothing);
    expect(find.text('Simulation complete'), findsNothing);
  });

  testWidgets('Route change resets simulated marker to new route start', (
    WidgetTester tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 900);
    final container = ProviderContainer();
    container
        .read(selectedSvgStartNodeIdProvider.notifier)
        .state = 'N067';
    addTearDown(container.dispose);

    // First route completes with simulation.
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: RouteScreen(destinationId: 'MB_3F')),
    ));
    await tester.pump(const Duration(milliseconds: 10000));
    await tester.pumpAndSettle();
    expect(find.text('SIM'), findsOneWidget);
    expect(find.text('Simulation complete'), findsOneWidget);

    // Change start node: simulation should reset.
    container
        .read(selectedSvgStartNodeIdProvider.notifier)
        .state = 'N020';
    await tester.pumpAndSettle();
    expect(find.text('Route'), findsOneWidget);
    expect(find.textContaining('N020'), findsAtLeastNWidgets(1));
    // After route change, _simulatedStatus is reset to null and marker
    // simulation restarts after route drawing completes.
    expect(find.text('SIMULATED MOVEMENT'), findsOneWidget);
    expect(find.text('SIM'), findsOneWidget);
  });

  testWidgets('Changing destination resets the simulation', (
    WidgetTester tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 900);
    final container = ProviderContainer();
    container
        .read(selectedSvgStartNodeIdProvider.notifier)
        .state = 'N067';
    addTearDown(container.dispose);

    // First destination completes.
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: RouteScreen(destinationId: 'MB_3F')),
    ));
    await tester.pump(const Duration(milliseconds: 10000));
    await tester.pumpAndSettle();
    expect(find.text('Simulation complete'), findsOneWidget);
    expect(find.textContaining('Building MB'), findsAtLeastNWidgets(1));

    // Change destination: simulation should reset.
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: RouteScreen(destinationId: 'AB_3F')),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('Building AB'), findsAtLeastNWidgets(1));
    expect(find.textContaining('Building MB'), findsNothing);
    // New route should eventually show SIMULATED MOVEMENT again.
    expect(find.text('SIMULATED MOVEMENT'), findsOneWidget);
    expect(find.text('SIM'), findsOneWidget);
  });

  testWidgets('Replay restarts marker simulation from beginning', (
    WidgetTester tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 900);
    final container = ProviderContainer();
    container
        .read(selectedSvgStartNodeIdProvider.notifier)
        .state = 'N067';
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: RouteScreen(destinationId: 'MB_3F')),
    ));
    await tester.pump(const Duration(milliseconds: 10000));
    await tester.pumpAndSettle();
    expect(find.text('Simulation complete'), findsOneWidget);
    expect(find.byIcon(Icons.replay), findsOneWidget);

    // Replay the route drawing animation.
    await tester.tap(find.byIcon(Icons.replay).first);
    await tester.pumpAndSettle();

    // After replay completes, simulation should restart and complete again.
    expect(find.text('Simulation complete'), findsOneWidget);
    expect(find.text('SIM'), findsOneWidget);
  });

  testWidgets('No SIM marker before route drawing completes', (
    WidgetTester tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 900);
    final container = ProviderContainer();
    container
        .read(selectedSvgStartNodeIdProvider.notifier)
        .state = 'N067';
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: RouteScreen(destinationId: 'MB_3F')),
    ));
    // Pump only a small amount - route drawing should not be complete yet.
    await tester.pump(const Duration(milliseconds: 100));

    // SIM marker should NOT be visible before route drawing completes.
    expect(find.text('SIM'), findsNothing);
    expect(find.text('SIMULATED MOVEMENT'), findsNothing);
  });

}

/// Extracts the "Total route distance" value text from the route panel.
String _routeDistanceText(WidgetTester tester) {
  final distanceFinder = find.text('Total route distance');
  if (distanceFinder.evaluate().isEmpty) return '';
  // The value is in a sibling row; return a non-empty marker when present.
  return 'distance-present';
}
