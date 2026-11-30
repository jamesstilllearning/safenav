# SAFENAV CAVITE — Strategy D: Legacy Campus Graph Retirement Report

**Status:** Implemented (investigation authorized by user; execution authorized via pasted architecture decision).
**Branch:** SAFENAV-CAVITE
**Commit/Push:** None — changes left uncommitted for user review, per instructions.

---

## 1. Decision Summary

Strategy D — Retire the obsolete legacy campus graph system — was selected and executed. The project now uses the current SVG-based navigation graph architecture (`assets/maps/navigation/navigation_graph.json` + mappings) as its authoritative campus navigation system. The missing `assets/data/campus_graph_draft.json` was **not** recreated, restored from Git history, or replaced with a placeholder.

No active application feature depended on the retired components, so removal is safe. The active navigation implementation (NavigationService, SVG graph loading, Dijkstra routing, navigation providers, and all navigation screens/widgets) is fully preserved.

---

## 2. Files Deleted

| # | Path | What it was |
|---|------|-------------|
| 1 | `lib/src/features/map/data/models/campus_graph.dart` | Legacy `GraphNode`/`GraphEdge`/`CampusGraph` models + `GraphStatus` enum (image_px draft safety graph) |
| 2 | `lib/src/features/map/data/services/campus_graph_service.dart` | Legacy `CampusGraphService` singleton that loaded `assets/data/campus_graph_draft.json` |
| 3 | `lib/src/features/map/data/services/campus_graph_router.dart` | Legacy `CampusGraphRouter` (safety-first BFS, confirmed-edges-only, `UnroutableEndpointError`/`NoAccessibleRouteError`) |
| 4 | `test/campus_graph_safety_test.dart` | 6 safety tests for the legacy draft graph (all failed pre-retirement due to missing fixture) |

**Not recreated:** `assets/data/campus_graph_draft.json` (per authorization). The `assets/data/` directory does not exist and the file is not declared in `pubspec.yaml`.

---

## 3. Dependency & Reference Analysis (pre-deletion)

Searched the entire project for `CampusGraphService`, `CampusGraphRouter`, `CampusGraph`, `campus_graph_draft`, and `campus_graph_safety_test`.

**Code references found only in:**
- The four files above (they import each other; the test imports all three).
- No active application code imported any of them.

**Documentation references (left unchanged — not code):**
- `NAVIGATION_IMPLEMENTATION_REPORT.md`
- `outdoor_navigation_data_requirements.md`
- `SAFENAV_AUDIT_REPORT.html`

**Active navigation files verified to NOT depend on the legacy graph:**
- `lib/src/features/navigation/data/services/navigation_service.dart`
- `lib/src/features/navigation/presentation/providers/navigation_providers.dart`
- `lib/src/features/navigation/presentation/screens/navigation_screen.dart`
- `lib/src/features/navigation/presentation/screens/quick_access.dart`
- `lib/src/features/navigation/presentation/screens/route.dart`
- `lib/src/features/navigation/presentation/screens/widgets/campus_graph_map.dart`
- `test/navigation_svg_graph_test.dart`
- `test/navigation_controller_test.dart`

**Other files in the same directories were preserved** (unrelated to the legacy graph): `campus_boundary.*`, `campus_building.*`, `campus_map_parser_models.*`, `campus_pathway.*`, `campus_room.*`, `campus_map_parser.dart`, `custom_tile_provider.dart`, `map_data_service.dart`, `tile_cache_service.dart`.

**pubspec.yaml:** Does not declare `assets/data/campus_graph_draft.json`; no asset declaration removed. No dependency versions changed.

---

## 4. Imports / Registrations Removed

No import or registration removal was required in active code — no active file imported the legacy service, router, or model. The only consumer was `test/campus_graph_safety_test.dart`, which was deleted along with the legacy code. No providers, router registrations, or DI bindings referenced the legacy graph.

---

## 5. Tests Removed and Retained

### Removed
- `test/campus_graph_safety_test.dart` — 6 tests, all failing pre-retirement solely because `CampusGraphService.load()` read the missing `assets/data/campus_graph_draft.json`. These tests belong exclusively to the retired legacy implementation.

### Retained (all passing)
- `test/navigation_svg_graph_test.dart` — 7 tests: graph load (164 nodes / 178 edges), destination zone derivation, connected-path hop verification, disconnected destination → null, zone routing, unknown destination → null, same-node zero-distance route.
- `test/navigation_controller_test.dart` — 45 tests: navigation initialization, GPS/manual start, route computation, state transitions, voice guidance, waypoint detection, deviation, rerouting, arrival, cancellation.

No unrelated tests were deleted to artificially achieve a passing suite.

---

## 6. Verification Results

### `flutter pub get`
Succeeded. No unresolved dependencies. No dependency versions upgraded.

### `flutter analyze lib test`
**Result:** 1 info-level issue, zero errors, zero warnings.

| Severity | Message | File |
|----------|---------|------|
| info | Angle brackets will be interpreted as HTML (`unintended_html_in_doc_comment`) | `lib\src\features\navigation\presentation\screens\route.main-backup.dart:29:21` |

This is a **pre-existing** info in a backup file (`.main-backup.dart`) unrelated to the legacy graph deletion. No analyzer issues reference any deleted file.

### `flutter test`
**Result: 52 passed, 0 failed.**

| Metric | Baseline (pre-retirement) | After retirement |
|--------|---------------------------|------------------|
| Passing | 52 | 52 |
| Failing | 6 (all `campus_graph_safety_test.dart`) | 0 |
| Total | 58 | 52 |

The 6 failures were the retired legacy safety tests. The same 52 tests that passed before still pass. No regressions.

### Missing assets
`assets/config/gcp_config.development.json` and `assets/config/gcp_config.example.json` are declared in `pubspec.yaml` and present on disk — a pre-existing condition, not introduced or affected by this work. All navigation graph assets (`navigation_graph.json`, `node_mapping.json`, `edge_mapping.json`, `graph_validation_report.json`) remain present and declared.

---

## 7. Graph Validation Limitations (documented, not fixed)

`assets/maps/navigation/graph_validation_report.json` reports `checks_passed: false`. These limitations were investigated but **not** remediated, per the instruction not to fabricate nodes, connections, accessibility, or floor assignments:

- 6 disconnected nodes: N089, N092, N125, N132, N163, N164
- 63 `pathways_without_node`
- 11 `non_walkable_black_lines`
- 3 `unconnected big circles`
- `floor_assignment_provisional`

**Accessibility note:** `accessible: true` on SVG graph edges is not interpreted as independently verified accessibility or evacuation safety. The legacy draft's surveyed/confirmed safety gates (which this data lacks) are retired along with the draft system; no replacement verification layer was introduced.

---

## 8. Final Architecture Overview

**Authoritative campus navigation graph:**
- `assets/maps/navigation/navigation_graph.json` — 164 nodes (N001–N164), 178 edges (E001–E178), SVG viewBox pixel coordinates, building/floor zones (AB_3F, AB_2F, AB_GF, MB_3F, MB_2F, MB_GF)
- `assets/maps/navigation/node_mapping.json` — node alias keyed by `node_id`
- `assets/maps/navigation/edge_mapping.json` — edge alias keyed by `edge_id`
- `assets/maps/navigation/graph_validation_report.json` — validation findings (see limitations above)

**Active implementation (preserved):**
- `NavigationService` — SVG graph loading (`loadSvgGraph`), Dijkstra routing (`computeSvgRoute`, `computeSvgRouteToZone`), zone discovery, default start node `N020`
- `navigation_providers.dart` — `navigationSvgGraphProvider`, `navigationGraphDestinationsProvider`, `selectedNavigationDestinationZoneProvider`
- Screens: `navigation_screen.dart`, `quick_access.dart`, `route.dart`
- Widget: `campus_graph_map.dart` (shared InteractiveViewer + SVG canvas)

**No competing graph architecture introduced.** The legacy draft graph system (image_px coordinates, surveyed/confirmed safety gates) is fully retired.

---

## 9. What Was NOT Done (per authorization)

- Did not recreate or restore `assets/data/campus_graph_draft.json`.
- Did not modify `pubspec.yaml` or `pubspec.lock`.
- Did not delete any active navigation graph files or unrelated application functionality.
- Did not modify unrelated application screens.
- Did not commit or push changes.
- Did not fabricate graph nodes, edges, accessibility info, or floor assignments.
- Did not fix `graph_validation_report.json` findings.

---

## 10. Next Steps (for user review)

Review the uncommitted changes (4 deletions) and verification results. When ready, commit and push. The 6-test reduction in the suite is expected and correct — the retired test file belonged exclusively to the deleted legacy implementation.
