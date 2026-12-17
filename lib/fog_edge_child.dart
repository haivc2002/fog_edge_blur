import 'package:flutter/material.dart';

/// {@template fog_edge_child}
/// A configuration model that defines the content and visual edge
/// properties of a fog edge overlay.
///
/// `FogEdgeChild` allows you to specify:
///
/// * **[heightEdge]** – The extent (in logical pixels) of the fog/blur edge.
///   This defines how tall the blurred edge area will appear.
///
/// * **[child]** – The widget content displayed above the fog edge.
///   You can pass any widget, such as a text, image, or layout structure.
///
/// * **[colorEdge]** – The color tint applied to the fog edge area.
///   Set this to transparent for a natural blur effect, or use a
///   subtle color overlay to match your design theme.
///
/// Example usage:
/// ```dart
/// FogEdgeChild(
///   heightEdge: 160,
///   colorEdge: Colors.white,
///   child: Center(
///     child: Text(
///       'Hello FogEdge!',
///       style: TextStyle(color: Colors.white, fontSize: 20),
///     ),
///   ),
/// )
/// ```
///
/// For top/bottom edges this is a height; for left/right edges it is a width.
/// {@endtemplate}
class FogEdgeChild {
  /// The extent (in logical pixels) of the fog/blur edge.
  final double heightEdge;

  /// The widget content displayed above the fog/blur edge.
  final Widget? child;

  /// The color tint applied to the fog/blur edge area.
  /// Use [Colors.transparent] for no tint.
  final Color colorEdge;

  /// Creates a configuration for a fog edge content area.
  ///
  /// [heightEdge] defines the height of the blurred area,
  /// [child] is displayed above it, and [colorEdge] adds an optional color overlay.
  const FogEdgeChild({
    required this.heightEdge,
    this.child,
    this.colorEdge = Colors.transparent,
  }) : assert(heightEdge >= 0 && heightEdge < double.infinity);
}
