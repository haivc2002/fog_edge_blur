import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show SynchronousFuture, listEquals;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../fog_edge_blur.dart';

/// One program shared by all instances; mutable shader uniforms are not shared.
abstract final class FogShaderProgram {
  /// Two axes, each split in two passes for a large sigma.
  static const maxPasses = 4;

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

  // On Impeller, ImageFilter.shader replaces sampler zero's texture with its live input,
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
    required this.shaders,
    required this.sigma,
    required this.edge,
    required this.extent,
    required this.transition,
    required super.child,
    super.key,
  });

  /// One instance per pass, [FogShaderProgram.maxPasses] in all.
  final List<ui.FragmentShader> shaders;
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

/// A child-local filter, not a screen-space backdrop or CPU snapshot.
/// The composited layer follows ancestor translation, rotation and perspective.
class _RenderFogFilter extends RenderProxyBox {
  _RenderFogFilter(this._settings);

  FogFilter _settings;
  ui.ImageFilter? _filter;
  Size? _filterSize;
  List<double>? _transformValues;
  final _clipLayer = LayerHandle<ClipRectLayer>();

  void update(FogFilter settings) {
    if (_settings.shaders == settings.shaders &&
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
  OffsetLayer updateCompositedLayer({covariant OffsetLayer? oldLayer}) {
    if (oldLayer != null) return oldLayer;
    return ui.ImageFilter.isShaderFilterSupported
        ? _FogImageFilterLayer(_buildFilter)
        : _FogSampledLayer(this);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (ui.ImageFilter.isShaderFilterSupported) {
      // Preserve the widget's full input bounds, including authored transparent
      // areas. This clear is inside our own image-filter layer, before its
      // child. Without that layer it would erase the scene behind.
      context.canvas.drawRect(
        offset & size,
        Paint()
          ..blendMode = BlendMode.src
          ..color = const Color(0x00000000),
      );
    }
    // The shader locates the child by the layer's bounds, so content painted
    // outside them (such as a shadow) must not enlarge the filtered texture.
    _clipLayer.layer = context.pushClipRect(
      true,
      offset,
      Offset.zero & size,
      super.paint,
      oldLayer: _clipLayer.layer,
    );
  }

  @override
  void dispose() {
    _clipLayer.layer = null;
    super.dispose();
  }

  /// The part of the scene the engine may draw [layer] into: the view, cut by
  /// every ancestor clip, in device pixels.
  Rect _visibleLimit(Layer layer, RenderObject root) {
    var limit = root is RenderView
        ? Offset.zero & root.flutterView.physicalSize
        : Rect.largest;
    final ancestors = <ContainerLayer>[];
    for (var l = layer.parent; l != null; l = l.parent) {
      ancestors.add(l);
    }
    final toScene = Matrix4.identity();
    for (var i = ancestors.length - 1; i >= 0; i--) {
      final ancestor = ancestors[i];
      final clip = switch (ancestor) {
        ClipRectLayer() => ancestor.clipRect,
        ClipRRectLayer() => ancestor.clipRRect?.outerRect,
        ClipRSuperellipseLayer() => ancestor.clipRSuperellipse?.outerRect,
        ClipPathLayer() => ancestor.clipPath?.getBounds(),
        _ => null,
      };
      if (clip != null) {
        limit = limit.intersect(MatrixUtils.transformRect(toScene, clip));
      }
      ancestor.applyTransform(i == 0 ? layer : ancestors[i - 1], toScene);
    }
    return limit;
  }

  /// getTransformTo(null) stops at logical pixels; the engine's texture and
  /// the clips are in device pixels.
  ({RenderObject root, Matrix4 transform}) _toDevice() {
    RenderObject root = this;
    while (root.parent != null) {
      root = root.parent!;
    }
    final transform = getTransformTo(null);
    return (
      root: root,
      transform: root is RenderView
          ? root.configuration.toMatrix() * transform as Matrix4
          : transform,
    );
  }

  bool get _vertical =>
      _settings.edge == EdgeAlign.top || _settings.edge == EdgeAlign.bottom;

  /// Sets the uniforms of every pass needed at [density] device pixels per
  /// logical pixel, and returns those passes in order. [geometry] holds the
  /// shader's matrices, full size and hidden sides.
  List<ui.FragmentShader> _configure(List<double> geometry, double density) {
    // Below this many device pixels the extra passes cost more than they save.
    final split = _settings.sigma * density > 16;
    final passes = split ? 4 : 2;
    for (var i = 0; i < passes; i++) {
      // Blur the gradient axis FIRST. The later passes then sample rows or
      // columns with the same sigma, preserving the variable Gaussian kernel.
      final gradientAxis = i < passes ~/ 2;
      final horizontal = _vertical ? !gradientAxis : gradientAxis;
      final shader = _settings.shaders[i]
        ..setFloat(2, size.width)
        ..setFloat(3, size.height)
        ..setFloat(4, horizontal ? 1 : 0)
        ..setFloat(5, horizontal ? 0 : 1)
        ..setFloat(6, _settings.edge.index.toDouble())
        ..setFloat(7, _settings.extent)
        ..setFloat(8, _settings.sigma)
        ..setFloat(9, _settings.transition);
      for (var j = 0; j < geometry.length; j++) {
        shader.setFloat(10 + j, geometry[j]);
      }
      shader.setFloat(10 + geometry.length, split ? 1.0 + i % 2 : 0);
    }
    return _settings.shaders.sublist(0, passes);
  }

  /// Device pixels per logical pixel of the child along each axis, measured
  /// at its centre.
  Offset _density(Matrix4 transform) {
    final center = size.center(Offset.zero);
    final at = MatrixUtils.transformPoint(transform, center);
    double along(Offset step) =>
        (MatrixUtils.transformPoint(transform, center + step) - at).distance;
    return Offset(along(const Offset(1, 0)), along(const Offset(0, 1)));
  }

  ui.ImageFilter _buildFilter(Layer layer) {
    final (:root, :transform) = _toDevice();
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
    final limit = _visibleLimit(layer, root);
    final values = <double>[
      for (final matrix in [inverse, plane])
        for (final col in [0, 1, 3])
          for (final row in [0, 1, 3]) matrix.entry(row, col),
      bounds.width,
      bounds.height,
      math.max(0, limit.left - bounds.left),
      math.max(0, limit.top - bounds.top),
      math.max(0, bounds.right - limit.right),
      math.max(0, bounds.bottom - limit.bottom),
    ];
    if (_filter == null ||
        _filterSize != size ||
        !listEquals(values, _transformValues)) {
      final density = _density(transform);
      _filter = _configure(values, math.max(density.dx, density.dy))
          .map<ui.ImageFilter>(ui.ImageFilter.shader)
          .reduce(
            (inner, outer) =>
                ui.ImageFilter.compose(outer: outer, inner: inner),
          );
      _filterSize = size;
      _transformValues = values;
    }
    return _filter!;
  }
}

class _FogImageFilterLayer extends ImageFilterLayer {
  _FogImageFilterLayer(this.buildFilter);
  final ui.ImageFilter Function(Layer layer) buildFilter;

  // Ancestor transforms can animate without repainting the child. Refresh the
  // mapping when a scene is submitted, without scheduling frames or a ticker.
  @override
  bool get alwaysNeedsAddToScene => true;

  // OffsetLayer's setter normally marks a translated layer dirty. This layer
  // is already unconditionally submitted, including when its offset changes.
  @override
  void markNeedsAddToScene() {}

  @override
  ui.ImageFilter get imageFilter => buildFilter(this);
}

/// Skia can draw a fragment shader but cannot use one as an image filter.
///
/// The clear content is drawn directly. Only the band, with the pixels its
/// kernel reaches, is copied to a GPU image, run through the same passes and
/// drawn in its place. Nothing is read back to the CPU.
class _FogSampledLayer extends OffsetLayer {
  _FogSampledLayer(this.renderObject);
  final _RenderFogFilter renderObject;

  /// The largest image side, in pixels, that every GPU accepts.
  static const _maxSide = 4096.0;

  // Content may scroll or an ancestor may move without repainting this layer.
  @override
  bool get alwaysNeedsAddToScene => true;

  @override
  void markNeedsAddToScene() {}

  @override
  void addToScene(ui.SceneBuilder builder) {
    final size = renderObject.size;
    final band = _bandRect(renderObject._settings, size);
    final density = band.isEmpty
        ? Offset.zero
        : renderObject._density(renderObject._toDevice().transform);
    if (!density.isFinite || density.dx <= 0 || density.dy <= 0) {
      super.addToScene(builder);
      return;
    }
    engineLayer = builder.pushOffset(
      offset.dx,
      offset.dy,
      oldLayer: engineLayer as ui.OffsetEngineLayer?,
    );
    // Hard edges on both sides: every pixel belongs to exactly one of them.
    builder
        .pushClipPath(
          Path()
            ..fillType = PathFillType.evenOdd
            ..addRect(Offset.zero & size)
            ..addRect(band),
          clipBehavior: Clip.hardEdge,
        )
        .dispose();
    addChildrenToScene(builder);
    builder.pop();
    final picture = _drawBand(band, size, density);
    try {
      builder.addPicture(Offset.zero, picture);
    } finally {
      picture.dispose();
    }
    builder.pop();
  }

  static Rect _bandRect(FogFilter settings, Size size) {
    final full = Offset.zero & size;
    final extent = settings.extent;
    return switch (settings.edge) {
      EdgeAlign.top => Rect.fromLTRB(0, 0, size.width, extent),
      EdgeAlign.bottom => Rect.fromLTRB(
        0,
        size.height - extent,
        size.width,
        size.height,
      ),
      EdgeAlign.left => Rect.fromLTRB(0, 0, extent, size.height),
      EdgeAlign.right => Rect.fromLTRB(
        size.width - extent,
        0,
        size.width,
        size.height,
      ),
    }.intersect(full);
  }

  ui.Picture _drawBand(Rect band, Size size, Offset density) {
    final settings = renderObject._settings;
    final reach = 3 * settings.sigma + 2;
    final source = Rect.fromLTRB(
      settings.edge == EdgeAlign.right ? band.left - reach : band.left,
      settings.edge == EdgeAlign.bottom ? band.top - reach : band.top,
      settings.edge == EdgeAlign.left ? band.right + reach : band.right,
      settings.edge == EdgeAlign.top ? band.bottom + reach : band.bottom,
    ).intersect(Offset.zero & size);
    final sx = math.min(density.dx, _maxSide / source.width);
    final sy = math.min(density.dy, _maxSide / source.height);
    // Start on a whole pixel of the screen, so that an unrotated child is
    // copied texel for texel.
    final phase = _pixelPhase(source.topLeft, sx, sy);
    final width = (source.width * sx + phase.dx).ceil();
    final height = (source.height * sy + phase.dy).ceil();
    // One pixel of gutter on each side, as on Impeller.
    final toImage = Matrix4.translationValues(1 + phase.dx, 1 + phase.dy, 0)
      ..scaleByDouble(sx, sy, 1, 1)
      ..translateByDouble(-source.left, -source.top, 0, 1);

    final capture = ui.SceneBuilder();
    capture.pushTransform(toImage.storage).dispose();
    for (var child = firstChild; child != null; child = child.nextSibling) {
      _addExisting(capture, child);
    }
    capture.pop();
    final scene = capture.build();
    ui.Image image;
    try {
      image = scene.toImageSync(width + 2, height + 2);
    } finally {
      scene.dispose();
    }

    final full = Offset(size.width * sx, size.height * sy);
    final hidden = Offset(source.left * sx, source.top * sy);
    const identity = <double>[1, 0, 0, 0, 1, 0, 0, 0, 1];
    final passes = renderObject._configure([
      ...identity,
      ...identity,
      full.dx,
      full.dy,
      hidden.dx,
      hidden.dy,
      math.max(0, full.dx - hidden.dx - width),
      math.max(0, full.dy - hidden.dy - height),
    ], math.max(sx, sy));
    try {
      for (final shader in passes.take(passes.length - 1)) {
        final recorder = ui.PictureRecorder();
        _drawPass(ui.Canvas(recorder), image, shader);
        final picture = recorder.endRecording();
        try {
          final next = picture.toImageSync(image.width, image.height);
          image.dispose();
          image = next;
        } finally {
          picture.dispose();
        }
      }
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder)
        ..clipRect(band, doAntiAlias: false)
        ..transform(Matrix4.inverted(toImage).storage);
      _drawPass(canvas, image, passes.last);
      return recorder.endRecording();
    } finally {
      image.dispose();
    }
  }

  Offset _pixelPhase(Offset local, double sx, double sy) {
    final transform = renderObject._toDevice().transform;
    final m = transform.storage;
    final upright =
        m[1].abs() < 1e-6 &&
        m[4].abs() < 1e-6 &&
        m[3] == 0 &&
        m[7] == 0 &&
        (m[0] / m[15] - sx).abs() < 1e-6 &&
        (m[5] / m[15] - sy).abs() < 1e-6;
    if (!upright) return Offset.zero;
    final at = MatrixUtils.transformPoint(transform, local);
    // Ignore rounding noise just below a whole pixel.
    double fraction(double v) {
      final f = v - v.floorToDouble();
      return f > 0.999 ? 0 : f;
    }

    return Offset(fraction(at.dx), fraction(at.dy));
  }

  static void _drawPass(
    ui.Canvas canvas,
    ui.Image image,
    ui.FragmentShader shader,
  ) {
    final width = image.width.toDouble();
    final height = image.height.toDouble();
    shader
      ..setFloat(0, width)
      ..setFloat(1, height)
      ..setImageSampler(0, image, filterQuality: ui.FilterQuality.low);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, width, height),
      Paint()
        ..shader = shader
        ..blendMode = BlendMode.srcOver,
    );
  }

  /// Reuses the engine layers just submitted to the main scene. Composing the
  /// live children again would take those layers away from it.
  static void _addExisting(ui.SceneBuilder builder, Layer layer) {
    final retained = layer.engineLayer;
    if (retained != null) {
      builder.addRetained(retained);
    } else if (layer is PictureLayer || layer is TextureLayer) {
      layer.addToScene(builder);
    } else if (layer is ContainerLayer) {
      for (
        var child = layer.firstChild;
        child != null;
        child = child.nextSibling
      ) {
        _addExisting(builder, child);
      }
    }
  }
}
