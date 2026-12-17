import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show SynchronousFuture, listEquals;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../fog_edge_blur.dart';

/// One program shared by all instances; mutable shader uniforms are not shared.
abstract final class FogShaderProgram {
  static ui.FragmentProgram? cached;
  static Future<ui.FragmentProgram>? _loading;
  static ui.Image? _samplerPixel;

  static Future<ui.FragmentProgram> load() {
    if (cached != null) return SynchronousFuture(cached!);
    return _loading ??= _load().then((program) => cached = program).onError((
      Object error,
      StackTrace stack,
    ) {
      _loading = null;
      Error.throwWithStackTrace(error, stack);
    });
  }

  static Future<ui.FragmentProgram> _load() async {
    if (_samplerPixel == null) {
      final ready = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        Uint8List(4),
        1,
        1,
        ui.PixelFormat.rgba8888,
        ready.complete,
      );
      _samplerPixel = await ready.future;
    }
    try {
      return await ui.FragmentProgram.fromAsset(
        'packages/fog_edge_blur/shaders/fog_edge_blur.frag',
      );
    } on Exception {
      // Root asset bundle when running this package's own tests.
      return ui.FragmentProgram.fromAsset('shaders/fog_edge_blur.frag');
    }
  }

  // ImageFilter.shader replaces sampler zero's texture with its live input,
  // retaining the sampling descriptor. The shared texel only selects hardware
  // bilinear filtering; it is not a capture of the child or background.
  static ui.FragmentShader createShader(ui.FragmentProgram program) =>
      program.fragmentShader()..setImageSampler(
        0,
        _samplerPixel!,
        filterQuality: ui.FilterQuality.low,
      );
}

class FogFilter extends SingleChildRenderObjectWidget {
  const FogFilter({
    required this.first,
    required this.second,
    required this.sigma,
    required this.edge,
    required this.extent,
    required this.transition,
    required super.child,
    super.key,
  });

  final ui.FragmentShader first, second;
  final double sigma, extent, transition;
  final EdgeAlign edge;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderFogFilter(this);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderFogFilter).update(this);
  }
}

/// A child-local image filter, not a screen-space backdrop or CPU snapshot.
/// The composited layer follows ancestor translation, rotation and perspective.
class _RenderFogFilter extends RenderProxyBox {
  _RenderFogFilter(this._settings);

  FogFilter _settings;
  ui.ImageFilter? _filter;
  Size? _filterSize;
  List<double>? _transformValues;

  void update(FogFilter settings) {
    if (_settings.first == settings.first &&
        _settings.second == settings.second &&
        _settings.sigma == settings.sigma &&
        _settings.extent == settings.extent &&
        _settings.transition == settings.transition &&
        _settings.edge == settings.edge) {
      return;
    }
    _settings = settings;
    _filter = null;
    markNeedsCompositedLayerUpdate();
  }

  @override
  bool get alwaysNeedsCompositing => child != null;

  @override
  bool get isRepaintBoundary => alwaysNeedsCompositing;

  @override
  void performLayout() {
    super.performLayout();
    if (size != _filterSize) markNeedsCompositedLayerUpdate();
  }

  @override
  OffsetLayer updateCompositedLayer({
    covariant _FogImageFilterLayer? oldLayer,
  }) {
    return oldLayer ?? _FogImageFilterLayer(_buildFilter);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    // Preserve the widget's full input bounds, including authored transparent
    // areas. This clear is inside our own image-filter layer, before its child.
    context.canvas.drawRect(
      offset & size,
      Paint()
        ..blendMode = BlendMode.src
        ..color = const Color(0x00000000),
    );
    super.paint(context, offset);
  }

  ui.ImageFilter _buildFilter() {
    final transform = getTransformTo(null);
    final bounds = MatrixUtils.transformRect(transform, Offset.zero & size);
    if (size.isEmpty || bounds.isEmpty || !bounds.isFinite) {
      return ui.ImageFilter.blur(sigmaX: 0, sigmaY: 0);
    }
    final normalized =
        Matrix4.diagonal3Values(1 / bounds.width, 1 / bounds.height, 1) *
        Matrix4.translationValues(-bounds.left, -bounds.top, 0) *
        transform *
        Matrix4.diagonal3Values(size.width, size.height, 1);
    // Project the widget's z=0 plane. Inverting this 2D homography also handles
    // perspective tilt; a full 4D inverse with z=0 would not unproject the plane.
    final plane = Matrix4.identity();
    for (final row in [0, 1, 3]) {
      for (final col in [0, 1, 3]) {
        plane.setEntry(row, col, normalized.entry(row, col));
      }
    }
    final inverse = Matrix4.copy(plane);
    if (inverse.invert() == 0) {
      return ui.ImageFilter.blur(sigmaX: 0, sigmaY: 0);
    }
    final values = <double>[
      for (final matrix in [inverse, plane])
        for (final col in [0, 1, 3])
          for (final row in [0, 1, 3]) matrix.entry(row, col),
    ];
    if (_filter == null ||
        _filterSize != size ||
        !listEquals(values, _transformValues)) {
      final vertical =
          _settings.edge == EdgeAlign.top || _settings.edge == EdgeAlign.bottom;
      for (var i = 0; i < 2; i++) {
        final shader = i == 0 ? _settings.first : _settings.second;
        // Blur the gradient axis FIRST. The second pass then samples rows or
        // columns with the same sigma, preserving the variable Gaussian kernel.
        final horizontal = vertical ? i == 1 : i == 0;
        shader
          ..setFloat(2, size.width)
          ..setFloat(3, size.height)
          ..setFloat(4, horizontal ? 1 : 0)
          ..setFloat(5, horizontal ? 0 : 1)
          ..setFloat(6, _settings.edge.index.toDouble())
          ..setFloat(7, _settings.extent)
          ..setFloat(8, _settings.sigma)
          ..setFloat(9, _settings.transition);
        for (var j = 0; j < values.length; j++) {
          shader.setFloat(10 + j, values[j]);
        }
      }
      _filter = ui.ImageFilter.compose(
        outer: ui.ImageFilter.shader(_settings.second),
        inner: ui.ImageFilter.shader(_settings.first),
      );
      _filterSize = size;
      _transformValues = values;
    }
    return _filter!;
  }
}

class _FogImageFilterLayer extends ImageFilterLayer {
  _FogImageFilterLayer(this.buildFilter);
  final ui.ImageFilter Function() buildFilter;

  // Ancestor transforms can animate without repainting the child. Refresh the
  // mapping when a scene is submitted, without scheduling frames or a ticker.
  @override
  bool get alwaysNeedsAddToScene => true;

  // OffsetLayer's setter normally marks a translated layer dirty. This layer
  // is already unconditionally submitted, including when its offset changes.
  @override
  void markNeedsAddToScene() {}

  @override
  ui.ImageFilter get imageFilter => buildFilter();
}
