import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'fog_edge_child.dart';
import 'src/fog_filter.dart';

export 'fog_edge_child.dart';

/// The edge at which the blur reaches its maximum strength.
enum EdgeAlign { top, bottom, right, left }

/// A live, variable-radius Gaussian blur along one edge of [child].
///
/// The blur radius, rather than the opacity of a blurred copy, varies across
/// the edge. Foreground content in [fogEdgeChild] stays sharp and interactive.
/// Requires Flutter 3.47.1 or newer and an Impeller renderer for nonzero blur.
class FogEdgeBlur extends StatefulWidget {
  const FogEdgeBlur({
    super.key,
    required this.child,
    required this.edgeAlign,
    required this.fogEdgeChild,
    this.sigma = 6,
    this.edgeIntensity = 0.6,
  }) : assert(sigma >= 0 && sigma <= 64),
       assert(edgeIntensity >= 0 && edgeIntensity <= 1);

  final Widget child;
  final EdgeAlign edgeAlign;
  final FogEdgeChild fogEdgeChild;

  /// Maximum Gaussian sigma in logical pixels, from 0 to 64.
  /// Zero bypasses the shader filters; tint and foreground content still work.
  final double sigma;

  /// Fraction of the edge band used to transition from clear to maximum blur.
  /// For example, 0.6 reserves the inner 60% for the transition and the outer
  /// 40% for maximum blur. Zero produces an abrupt boundary; one uses the band
  /// entirely for the transition. This does not alter the tint gradient.
  final double edgeIntensity;

  /// Whether the current renderer supports the GPU image-filter pipeline.
  static bool get isSupported => ui.ImageFilter.isShaderFilterSupported;

  /// Loads the shared shader program. Individual widgets own their shader
  /// instances; this does not create a ticker or capture any widget images.
  static Future<void> precacheShaders() async {
    await FogShaderProgram.load();
  }

  @override
  State<FogEdgeBlur> createState() => _FogEdgeBlurState();
}

class _FogEdgeBlurState extends State<FogEdgeBlur> {
  ui.FragmentShader? _first;
  ui.FragmentShader? _second;

  @override
  void initState() {
    super.initState();
    _ensureShaders();
  }

  @override
  void didUpdateWidget(FogEdgeBlur oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sigma == 0 && widget.sigma > 0) _ensureShaders();
  }

  void _ensureShaders() {
    if (widget.sigma == 0 || _first != null) return;
    if (!FogEdgeBlur.isSupported) {
      throw UnsupportedError(
        'FogEdgeBlur requires an Impeller renderer for nonzero sigma. '
        'Remove any EnableImpeller=false override. '
        'Check FogEdgeBlur.isSupported before using it on other renderers.',
      );
    }
    final cached = FogShaderProgram.cached;
    if (cached != null) {
      _createShaders(cached);
    } else {
      FogShaderProgram.load().then(
        (program) {
          if (mounted && _first == null) {
            setState(() => _createShaders(program));
          }
        },
        onError: (Object error, StackTrace stack) {
          FlutterError.reportError(
            FlutterErrorDetails(
              exception: error,
              stack: stack,
              library: 'fog_edge_blur shader loading',
            ),
          );
        },
      );
    }
  }

  void _createShaders(ui.FragmentProgram program) {
    _first = FogShaderProgram.createShader(program);
    _second = FogShaderProgram.createShader(program);
  }

  @override
  void dispose() {
    _first?.dispose();
    _second?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vertical =
        widget.edgeAlign == EdgeAlign.top ||
        widget.edgeAlign == EdgeAlign.bottom;
    final alignment = switch (widget.edgeAlign) {
      EdgeAlign.top => Alignment.topCenter,
      EdgeAlign.bottom => Alignment.bottomCenter,
      EdgeAlign.left => Alignment.centerLeft,
      EdgeAlign.right => Alignment.centerRight,
    };
    return Stack(
      clipBehavior: Clip.hardEdge,
      children: [
        if (widget.sigma > 0 && _first != null)
          FogFilter(
            first: _first!,
            second: _second!,
            sigma: widget.sigma,
            edge: widget.edgeAlign,
            extent: widget.fogEdgeChild.heightEdge,
            transition: widget.edgeIntensity,
            child: widget.child,
          )
        else
          widget.child,
        Positioned(
          top: widget.edgeAlign == EdgeAlign.bottom ? null : 0,
          bottom: widget.edgeAlign == EdgeAlign.top ? null : 0,
          left: widget.edgeAlign == EdgeAlign.right ? null : 0,
          right: widget.edgeAlign == EdgeAlign.left ? null : 0,
          height: vertical ? widget.fogEdgeChild.heightEdge : null,
          width: vertical ? null : widget.fogEdgeChild.heightEdge,
          child: Stack(
            fit: StackFit.expand,
            children: [
              IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: alignment,
                      end: -alignment,
                      colors: [
                        widget.fogEdgeChild.colorEdge,
                        widget.fogEdgeChild.colorEdge.withValues(alpha: 0),
                      ],
                    ),
                  ),
                ),
              ),
              if (widget.fogEdgeChild.child != null) widget.fogEdgeChild.child!,
            ],
          ),
        ),
      ],
    );
  }
}
