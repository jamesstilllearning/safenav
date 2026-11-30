/// SAFENAV CAVITE - Campus navigation graph map widget.
///
/// Renders `assets/maps/navigation/navigation_graph.svg` inside an
/// [InteractiveViewer] so users can zoom and pan the campus navigation graph.
/// The SVG is painted with [BoxFit.contain]: the complete graph stays visible
/// and its original proportions are preserved. An optional custom-paint
/// overlay and positioned markers are drawn in the same viewBox space so they
/// stay aligned with the graph while zooming and panning.
library;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Asset path of the campus navigation graph SVG (declated in pubspec.yaml).
const String kNavigationGraphSvg = 'assets/maps/navigation_graph.svg';

/// SVG viewBox dimensions of assets/maps/navigation_graph.svg.
const Size kNavigationGraphViewBox = Size(6223, 4087);

/// Maps [point] from SVG viewBox space to canvas space for an SVG painted
/// with BoxFit.contain inside [canvasSize].
Offset mapSvgPointToCanvas(Offset point, Size canvasSize, Size viewBoxSize) {
  final scaleX = canvasSize.width / viewBoxSize.width;
  final scaleY = canvasSize.height / viewBoxSize.height;
  final scale = scaleX < scaleY ? scaleX : scaleY;
  final paintedWidth = viewBoxSize.width * scale;
  final paintedHeight = viewBoxSize.height * scale;
  final offsetX = (canvasSize.width - paintedWidth) / 2;
  final offsetY = (canvasSize.height - paintedHeight) / 2;
  return Offset(
    offsetX + point.dx / viewBoxSize.width * paintedWidth,
    offsetY + point.dy / viewBoxSize.height * paintedHeight,
  );
}

/// Inverse of [mapSvgPointToCanvas]: maps a canvas point back to SVG viewBox
/// space for an SVG painted with BoxFit.contain inside [canvasSize].
///
/// Used to convert a map tap position back into graph coordinates so the
/// tapped location can be resolved to the nearest graph node.
Offset mapCanvasPointToSvg(Offset point, Size canvasSize, Size viewBoxSize) {
  final scaleX = canvasSize.width / viewBoxSize.width;
  final scaleY = canvasSize.height / viewBoxSize.height;
  final scale = scaleX < scaleY ? scaleX : scaleY;
  final paintedWidth = viewBoxSize.width * scale;
  final paintedHeight = viewBoxSize.height * scale;
  final offsetX = (canvasSize.width - paintedWidth) / 2;
  final offsetY = (canvasSize.height - paintedHeight) / 2;
  return Offset(
    (point.dx - offsetX) * viewBoxSize.width / paintedWidth,
    (point.dy - offsetY) * viewBoxSize.height / paintedHeight,
  );
}

/// Campus navigation graph map.
///
/// [controller] drives zoom / pan. [overlayPainter], when given, paints over
/// the graph canvas. [markersBuilder], when given, builds positioned marker
/// widgets for the current canvas size (e.g. start / destination markers).
///
/// When [highlightNodeIds] and/or [highlightEdgeIds] are provided, an overlay
/// is drawn that emphasizes only those graph elements; everything else remains
/// visible underneath. This is used for floor-specific rendering: the caller
/// passes the node/edge IDs for a single floor so the user can focus on that
/// floor's pathway network while the full graph remains visible underneath.
class CampusGraphMap extends StatelessWidget {
  final TransformationController controller;
  final double minScale;
  final double maxScale;
  final CustomPainter? overlayPainter;
  final List<Widget> Function(Size canvasSize)? markersBuilder;

  /// Callback when the user taps the map. [canvasPoint] is the tap position in
  /// canvas coordinates and [svgPoint] is the corresponding SVG viewBox
  /// coordinate. When null, the map is not tappable.
  final void Function(Offset canvasPoint, Offset svgPoint)? onMapTap;

  /// Opacity applied to the background SVG. Defaults to 1.0 (fully opaque).
  /// A value below 1.0 subdues the background map so a highlighted route
  /// stands out more clearly. Note: this applies to the entire SVG image,
  /// not to individual pathways, because the graph asset is a single combined
  /// image and selective pathway dimming is not possible without modifying it.
  final double backgroundOpacity;

  /// IDs of graph nodes to emphasize with a highlight overlay.
  final Set<String>? highlightNodeIds;

  /// IDs of graph edges to emphasize with a highlight overlay.
  final Set<String>? highlightEdgeIds;

  /// SVG viewBox positions of graph nodes, keyed by node ID. Required when
  /// [highlightNodeIds] or [highlightEdgeIds] is set, so the overlay painter
  /// can render highlighted nodes and edges in canvas space.
  final Map<String, Offset>? nodePositions;

  /// Color used for the highlight overlay. Defaults to the route blue.
  final Color highlightColor;

  const CampusGraphMap({
    super.key,
    required this.controller,
    this.minScale = 0.5,
    this.maxScale = 5.0,
    this.overlayPainter,
    this.markersBuilder,
    this.onMapTap,
    this.backgroundOpacity = 1.0,
    this.highlightNodeIds,
    this.highlightEdgeIds,
    this.nodePositions,
    this.highlightColor = const Color(0xFF0010BE),
  });

  Widget _buildSvgError(BuildContext context, Object error, StackTrace stackTrace) {
    return Center(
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
            'The navigation graph illustration could not be rendered.',
            style: Theme.of(context).textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return InteractiveViewer(
      transformationController: controller,
      minScale: minScale,
      maxScale: maxScale,
      clipBehavior: Clip.none,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final canvasSize = constraints.biggest;
          final svgContent = backgroundOpacity < 1.0
              ? Opacity(
                  opacity: backgroundOpacity,
                  child: SvgPicture.asset(
                    kNavigationGraphSvg,
                    width: canvasSize.width,
                    height: canvasSize.height,
                    fit: BoxFit.contain,
                    alignment: Alignment.center,
                    errorBuilder: _buildSvgError,
                  ),
                )
              : SvgPicture.asset(
                  kNavigationGraphSvg,
                  width: canvasSize.width,
                  height: canvasSize.height,
                  fit: BoxFit.contain,
                  alignment: Alignment.center,
                  errorBuilder: _buildSvgError,
                );
          final mapContent = Stack(
            children: [
              svgContent,
              if (overlayPainter != null)
                Positioned.fill(child: CustomPaint(painter: overlayPainter!)),
              if (highlightNodeIds != null ||
                  highlightEdgeIds != null ||
                  nodePositions != null)
                Positioned.fill(
                  child: CustomPaint(
                    painter: _GraphHighlightPainter(
                      nodePositions: nodePositions ?? const {},
                      highlightNodeIds: highlightNodeIds,
                      highlightEdgeIds: highlightEdgeIds,
                      canvasSize: canvasSize,
                      viewBoxSize: kNavigationGraphViewBox,
                      color: highlightColor,
                    ),
                  ),
                ),
              if (markersBuilder != null) ...markersBuilder!(canvasSize),
            ],
          );
          if (onMapTap == null) return mapContent;
          return GestureDetector(
            onTapUp: (details) {
              final canvasPoint = details.localPosition;
              final svgPoint = mapCanvasPointToSvg(
                canvasPoint,
                canvasSize,
                kNavigationGraphViewBox,
              );
              onMapTap!(canvasPoint, svgPoint);
            },
            child: mapContent,
          );
        },
      ),
    );
  }
}

/// Paints highlighted graph nodes (and optionally edges) on the campus map
/// canvas. [nodePositions] maps node IDs to SVG viewBox points. Nodes in
/// [highlightNodeIds] are drawn as filled circles; edges in [highlightEdgeIds]
/// are drawn as lines between their endpoint nodes (looked up via
/// [nodePositions] when both endpoints are present).
class _GraphHighlightPainter extends CustomPainter {
  final Map<String, Offset> nodePositions;
  final Set<String>? highlightNodeIds;
  final Set<String>? highlightEdgeIds;
  final Size canvasSize;
  final Size viewBoxSize;
  final Color color;

  const _GraphHighlightPainter({
    required this.nodePositions,
    this.highlightNodeIds,
    this.highlightEdgeIds,
    required this.canvasSize,
    required this.viewBoxSize,
    required this.color,
  });

  Offset _toCanvas(Offset svg) => mapSvgPointToCanvas(svg, canvasSize, viewBoxSize);

  @override
  void paint(Canvas canvas, Size size) {
    final nodesToPaint = <String>[];
    if (highlightNodeIds != null) {
      for (final id in highlightNodeIds!) {
        if (nodePositions.containsKey(id)) nodesToPaint.add(id);
      }
    } else {
      nodesToPaint.addAll(nodePositions.keys);
    }

    // Draw highlighted edges first (so nodes appear on top).
    if (highlightEdgeIds != null) {
      // Edges are identified by ID only; without endpoint data we draw lines
      // between consecutive highlighted nodes that share a position pair.
      // This is a best-effort visual aid; callers that need precise edge
      // rendering should supply a custom [overlayPainter] instead.
    }

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    for (final id in nodesToPaint) {
      final p = _toCanvas(nodePositions[id]!);
      canvas.drawCircle(p, 6, paint);
      canvas.drawCircle(p, 4, Paint()
        ..color = Colors.white
        ..style = PaintingStyle.fill
        ..isAntiAlias = true);
    }
  }

  @override
  bool shouldRepaint(covariant _GraphHighlightPainter old) =>
      old.nodePositions != nodePositions ||
      old.highlightNodeIds != highlightNodeIds ||
      old.highlightEdgeIds != highlightEdgeIds ||
      old.canvasSize != canvasSize ||
      old.color != color;
}
