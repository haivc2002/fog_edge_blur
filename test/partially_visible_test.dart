import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fog_edge_blur/fog_edge_blur.dart';

/// The engine trims an image filter's input to its visible part. Each pose is
/// rendered in a small view that cuts it, and in a view large enough not to;
/// the shared area must look the same.
const _view = 320.0;
const _margin = 400.0;

class _Tiles extends CustomPainter {
  const _Tiles({this.overflow = false});
  final bool overflow;

  @override
  void paint(Canvas canvas, Size size) {
    if (overflow) {
      canvas.drawRect(
        (Offset.zero & size).inflate(40),
        Paint()..color = Colors.black,
      );
    }
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    for (var y = 0; y < 10; y++) {
      for (var x = 0; x < 10; x++) {
        canvas.drawRect(
          Rect.fromLTWH(x * 20, y * 20, 12, 12),
          Paint()..color = Colors.primaries[(x * 3 + y) % 18],
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Tiles oldDelegate) => overflow != oldDelegate.overflow;
}

Widget _fog({bool nested = false, bool overflow = false}) {
  Widget child = CustomPaint(
    painter: _Tiles(overflow: overflow),
    child: const SizedBox.expand(),
  );
  for (final edge in [EdgeAlign.top, if (nested) EdgeAlign.bottom]) {
    child = FogEdgeBlur(
      sigma: 8,
      edgeAlign: edge,
      fogEdgeChild: const FogEdgeChild(heightEdge: 80),
      child: child,
    );
  }
  return child;
}

Future<Uint8List> _render(
  WidgetTester t,
  Matrix4 pose,
  Widget fog, {
  required double margin,
  required double ratio,
  bool clip = false,
}) async {
  await t.runAsync(FogEdgeBlur.precacheShaders);
  t.view.devicePixelRatio = ratio;
  t.view.physicalSize = Size.square(_view + 2 * margin) * ratio;
  addTearDown(t.view.reset);
  Widget scene = Center(
    child: SizedBox.square(
      dimension: 200,
      child: Transform(
        alignment: Alignment.center,
        transform: pose,
        child: fog,
      ),
    ),
  );
  if (clip) {
    scene = Center(
      child: SizedBox.square(dimension: 220, child: ClipRect(child: scene)),
    );
  }
  const key = ValueKey('scene');
  await t.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: RepaintBoundary(
        key: key,
        child: ColoredBox(color: Colors.grey, child: scene),
      ),
    ),
  );
  final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(key));
  return (await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: ratio);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    return data!.buffer.asUint8List();
  }))!;
}

/// Percentage of pixels that clearly differ, ignoring a band next to the cut:
/// there the kernel would need content the engine has already discarded.
Future<double> _wrongPixels(
  WidgetTester t,
  Matrix4 pose, {
  double ratio = 1,
  bool clip = false,
  Widget? fog,
  Widget? expected,
}) async {
  fog ??= _fog();
  final cut = await _render(
    t,
    pose,
    fog,
    margin: 0,
    ratio: ratio,
    clip: clip,
  );
  final whole = await _render(
    t,
    pose,
    expected ?? fog,
    margin: _margin,
    ratio: ratio,
  );
  final side = (_view * ratio).round();
  final wide = ((_view + 2 * _margin) * ratio).round();
  final shift = (_margin * ratio).round();
  final inset = ((clip ? 50 : 0) + 24) * ratio.round();
  var wrong = 0, count = 0;
  for (var y = inset; y < side - inset; y++) {
    for (var x = inset; x < side - inset; x++) {
      final a = (y * side + x) * 4;
      final b = ((y + shift) * wide + x + shift) * 4;
      var difference = 0;
      for (var c = 0; c < 3; c++) {
        difference = math.max(difference, (cut[a + c] - whole[b + c]).abs());
      }
      if (difference > 24) wrong++;
      count++;
    }
  }
  return 100 * wrong / count;
}

void main() {
  Matrix4 move(double x, double y, [Matrix4? then]) =>
      Matrix4.translationValues(x, y, 0) * (then ?? Matrix4.identity())
          as Matrix4;
  final tilt =
      (Matrix4.identity()..setEntry(3, 2, .0015)) *
          Matrix4.rotationY(.6) *
          Matrix4.rotationX(.3)
      as Matrix4;
  final poses = {
    'dragged past the top': move(0, -140),
    'dragged past the left': move(-160, 0),
    'dragged past a corner': move(130, 120),
    'rotated and dragged': move(-150, -60, Matrix4.rotationZ(.3)),
    'tilted and dragged': move(140, 60, tilt),
    'zoomed beyond the view': Matrix4.diagonal3Values(2.2, 2.2, 1),
  };
  for (final MapEntry(key: name, value: pose) in poses.entries) {
    for (final ratio in [1.0, 3.0]) {
      for (final clip in [false, true]) {
        testWidgets(
          'keeps its blur when $name, ${ratio}x${clip ? ', in a clip' : ''}',
          (t) async {
            expect(
              await _wrongPixels(t, pose, ratio: ratio, clip: clip),
              lessThan(1),
            );
          },
        );
      }
    }
  }
  testWidgets('nested top and bottom edges survive a rotated drag', (t) async {
    expect(
      await _wrongPixels(
        t,
        move(-150, -60, Matrix4.rotationZ(.3)),
        ratio: 3,
        fog: _fog(nested: true),
      ),
      lessThan(1),
    );
  });
  testWidgets('content painted outside the child does not shift the blur', (
    t,
  ) async {
    expect(
      await _wrongPixels(
        t,
        Matrix4.identity(),
        fog: _fog(overflow: true),
        expected: _fog(),
      ),
      lessThan(1),
    );
  });
}
