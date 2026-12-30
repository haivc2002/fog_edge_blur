import 'dart:typed_data';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fog_edge_blur/fog_edge_blur.dart';

class _Pattern extends CustomPainter {
  const _Pattern({this.horizontal = false, this.color});
  final bool horizontal;
  final Color? color;
  @override
  void paint(Canvas canvas, Size size) {
    if (color != null) {
      canvas.drawRect(Offset.zero & size, Paint()..color = color!);
      return;
    }
    for (var i = 0; i < 200; i += 2) {
      canvas.drawRect(
        horizontal
            ? Rect.fromLTWH(0, i.toDouble(), size.width, 2)
            : Rect.fromLTWH(i.toDouble(), 0, 2, size.height),
        Paint()..color = i % 4 == 0 ? Colors.black : Colors.white,
      );
    }
  }

  @override
  bool shouldRepaint(_Pattern oldDelegate) =>
      horizontal != oldDelegate.horizontal || color != oldDelegate.color;
}

class _Step extends CustomPainter {
  const _Step(this.at, {required this.horizontal});
  final double at;
  final bool horizontal;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    canvas.drawRect(
      Offset.zero & (horizontal ? Size(at, 200) : Size(200, at)),
      Paint()..color = Colors.black,
    );
  }

  @override
  bool shouldRepaint(_Step oldDelegate) => false;
}

/// Normal cumulative distribution, integrated numerically.
double _normal(double x) {
  var sum = 0.0;
  for (var i = 0; i < 2000; i++) {
    final z = (i + .5) * x / 2000;
    sum += math.exp(-z * z / 2);
  }
  return .5 + sum * x / 2000 / math.sqrt(2 * math.pi);
}

class _Pixels {
  _Pixels(this.width, this.bytes);
  final int width;
  final Uint8List bytes;
  List<int> at(int x, int y) =>
      bytes.sublist((y * width + x) * 4, (y * width + x) * 4 + 4);
  double contrast({
    required int line,
    bool horizontal = true,
    int start = 20,
    int end = 180,
  }) {
    final values = [
      for (var p = start; p < end; p++)
        horizontal ? at(p, line)[0] : at(line, p)[0],
    ];
    return values.reduce((a, b) => a > b ? a : b) -
        values.reduce((a, b) => a < b ? a : b).toDouble();
  }
}

Future<_Pixels> _capture(
  WidgetTester t,
  Widget child, {
  double ratio = 1,
  double padding = 0,
}) async {
  await t.runAsync(FogEdgeBlur.precacheShaders);
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(320, 320);
  addTearDown(t.view.resetDevicePixelRatio);
  addTearDown(t.view.resetPhysicalSize);
  await t.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
        child: RepaintBoundary(
          key: const ValueKey('scene'),
          child: Padding(
            padding: EdgeInsets.all(padding),
            child: SizedBox(width: 200, height: 200, child: child),
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  return _read(t, ratio: ratio);
}

Future<_Pixels> _read(WidgetTester t, {double ratio = 1}) async {
  final image = (await t.runAsync(
    () => t
        .renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('scene')),
        )
        .toImage(pixelRatio: ratio),
  ))!;
  final data = (await t.runAsync(
    () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
  ))!;
  final result = _Pixels(
    image.width,
    Uint8List.fromList(data.buffer.asUint8List()),
  );
  image.dispose();
  return result;
}

Widget _fog({
  EdgeAlign edge = EdgeAlign.top,
  double sigma = 6,
  double transition = .6,
  Color? color,
}) => FogEdgeBlur(
  sigma: sigma,
  edgeIntensity: transition,
  edgeAlign: edge,
  fogEdgeChild: const FogEdgeChild(heightEdge: 80),
  child: CustomPaint(
    painter: _Pattern(
      horizontal: edge == EdgeAlign.left || edge == EdgeAlign.right,
      color: color,
    ),
    child: const SizedBox.expand(),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('filters on the current renderer without a ticker', (t) async {
    expect(FogEdgeBlur.isSupported, isTrue);
    await _capture(t, _fog());
    expect(
      find.byWidgetPredicate((w) => w.runtimeType.toString() == 'FogFilter'),
      findsOneWidget,
    );
    expect(t.binding.hasScheduledFrame, isFalse);
    expect(t.takeException(), isNull);
  });
  for (final edge in EdgeAlign.values) {
    testWidgets(
      '$edge has true blur at its outer edge and an unchanged clear body',
      (t) async {
        final p = await _capture(t, _fog(edge: edge));
        final vertical = edge == EdgeAlign.top || edge == EdgeAlign.bottom;
        final near = edge == EdgeAlign.top || edge == EdgeAlign.left ? 12 : 187;
        final clear = edge == EdgeAlign.top || edge == EdgeAlign.left
            ? 100
            : 99;
        expect(p.contrast(line: near, horizontal: vertical), lessThan(15));
        expect(p.contrast(line: clear, horizontal: vertical), greaterThan(240));
        for (var i = 20; i < 180; i++) {
          final pixel = vertical ? p.at(i, clear) : p.at(clear, i);
          // Hardware-linear sampling at a texel center can round by one
          // 8-bit level. The stripe position and alpha must remain unchanged.
          final expected = i % 4 < 2 ? 0 : 255;
          for (var channel = 0; channel < 3; channel++) {
            expect(pixel[channel], closeTo(expected, 1));
          }
          expect(pixel[3], 255);
        }
        expect(t.takeException(), isNull);
      },
    );
  }
  testWidgets('uniform opaque content has no dark or transparent gutters', (
    t,
  ) async {
    final p = await _capture(t, _fog(color: Colors.white));
    for (final x in [0, 1, 20, 100, 198, 199]) {
      for (final y in [0, 1, 20, 79, 80, 100, 198, 199]) {
        expect(p.at(x, y), [255, 255, 255, 255], reason: 'At $x,$y');
      }
    }
  });
  for (final edge in EdgeAlign.values) {
    testWidgets('sigma 20 at 3x keeps $edge smooth and the body sharp', (
      t,
    ) async {
      final p = await _capture(t, _fog(edge: edge, sigma: 20), ratio: 3);
      final vertical = edge == EdgeAlign.top || edge == EdgeAlign.bottom;
      final near = edge == EdgeAlign.top || edge == EdgeAlign.left ? 30 : 569;
      // Stay beyond the 60-logical-pixel kernel halo. Edge extension of a
      // black stripe legitimately biases the Gaussian near the widget edge.
      expect(
        p.contrast(line: near, horizontal: vertical, start: 210, end: 390),
        lessThan(20),
      );
      final clear = 300;
      for (var i = 30; i < 170; i++) {
        final pixel = vertical ? p.at(i * 3, clear) : p.at(clear, i * 3);
        final expected = i % 4 < 2 ? 0 : 255;
        // One 8-bit level per pass, as above; a sigma this large takes four.
        expect(pixel[0], closeTo(expected, 4));
        expect(pixel[3], 255);
      }
      final white = await _capture(
        t,
        _fog(edge: edge, sigma: 20, color: Colors.white),
        ratio: 3,
      );
      for (final x in [0, 1, 300, 598, 599]) {
        for (final y in [0, 1, 300, 598, 599]) {
          expect(white.at(x, y), [255, 255, 255, 255]);
        }
      }
    });
  }
  testWidgets('transparent authored content keeps its alpha', (t) async {
    final p = await _capture(t, _fog(color: const Color(0x800000FF)));
    for (final y in [1, 20, 60, 100]) {
      expect(p.at(100, y)[3], closeTo(128, 1));
    }
  });
  testWidgets('sigma zero is an exact bypass without a filter layer', (
    t,
  ) async {
    final p = await _capture(t, _fog(sigma: 0));
    expect(
      find.byWidgetPredicate((w) => w.runtimeType.toString() == 'FogFilter'),
      findsNothing,
    );
    expect(p.at(0, 0), [0, 0, 0, 255]);
    expect(p.at(2, 0), [255, 255, 255, 255]);
  });
  testWidgets('extent zero leaves the image unchanged', (t) async {
    final p = await _capture(
      t,
      const FogEdgeBlur(
        edgeAlign: EdgeAlign.top,
        fogEdgeChild: FogEdgeChild(heightEdge: 0),
        child: CustomPaint(painter: _Pattern(), child: SizedBox.expand()),
      ),
    );
    expect(p.at(50, 20), [255, 255, 255, 255]);
    expect(p.at(52, 20), [0, 0, 0, 255]);
  });
  test('validates finite parameter ranges', () {
    expect(() => _fog(sigma: -1), throwsAssertionError);
    expect(() => _fog(sigma: double.nan), throwsAssertionError);
    expect(() => _fog(transition: 1.1), throwsAssertionError);
    expect(
      () => FogEdgeChild(heightEdge: double.infinity),
      throwsAssertionError,
    );
  });
  testWidgets(
    'ramp changes Gaussian radius rather than mixing in a sharp copy',
    (t) async {
      final p = await _capture(t, _fog());
      final ramp = 8.5 / 48;
      final sigma = 6 * ramp * ramp * (3 - 2 * ramp);
      final w = math.exp(-.5 / (sigma * sigma));
      final expected = 255 * w / (1 + 2 * w);
      expect(p.at(20, 71)[0], closeTo(expected, 3));
      var previous = p.contrast(line: 60);
      for (var y = 61; y < 80; y++) {
        final current = p.contrast(line: y);
        expect(current, greaterThanOrEqualTo(previous - 1));
        expect(current - previous, lessThan(80));
        previous = current;
      }
    },
  );
  for (final edge in [EdgeAlign.top, EdgeAlign.left]) {
    for (final along in [true, false]) {
      testWidgets('a large sigma is still a true Gaussian at transition zero, '
          '$edge ${along ? 'along' : 'across'} the band', (t) async {
        const sigma = 24.0;
        final vertical = edge == EdgeAlign.top;
        // A black-to-white step at 40 (across, inside the band) or 100.
        final at = along ? 100.0 : 40.0;
        final p = await _capture(
          t,
          FogEdgeBlur(
            sigma: sigma,
            edgeIntensity: 0,
            edgeAlign: edge,
            fogEdgeChild: const FogEdgeChild(heightEdge: 120),
            child: CustomPaint(
              painter: _Step(at, horizontal: vertical == along),
              child: const SizedBox.expand(),
            ),
          ),
        );
        var previous = -1;
        for (var i = 1; i < (along ? 199 : 119); i++) {
          final value = (vertical == along ? p.at(i, 60) : p.at(60, i))[0];
          final expected = 255 * _normal((i + .5 - at) / sigma);
          expect(value, closeTo(expected, 4), reason: 'At $i');
          // Allow for 8-bit rounding between passes.
          expect(value, greaterThanOrEqualTo(previous - 2));
          previous = value;
        }
      });
    }
  }
  testWidgets('rotation moves the blur with the child', (t) async {
    final p = await _capture(
      t,
      Transform.rotate(angle: math.pi / 2, child: _fog()),
    );
    expect(p.contrast(line: 187, horizontal: false), lessThan(15));
    expect(p.contrast(line: 99, horizontal: false), greaterThan(240));
  });
  testWidgets(
    'translation does not shift the source relative to its clear body',
    (t) async {
      final original = await _capture(t, _fog(), padding: 20);
      final translated = await _capture(
        t,
        Transform.translate(offset: const Offset(13, 17), child: _fog()),
        padding: 20,
      );
      for (var x = 20; x < 160; x++) {
        for (final y in [12, 40, 71, 100, 150]) {
          final a = original.at(x + 20, y + 20),
              b = translated.at(x + 33, y + 37);
          for (var c = 0; c < 4; c++) {
            // Native snapshot rounding may change blurred channels by a few
            // 8-bit levels; the unfiltered source must stay bit-exact.
            expect(b[c], y >= 80 ? a[c] : closeTo(a[c], 3));
          }
        }
      }
    },
  );
  testWidgets(
    'high-density rendering keeps boundaries opaque and clear pixels aligned',
    (t) async {
      final white = await _capture(t, _fog(color: Colors.white), ratio: 3);
      for (final x in [0, 1, 300, 598, 599]) {
        expect(white.at(x, 1), [255, 255, 255, 255]);
      }
      final p = await _capture(t, _fog(), ratio: 3);
      expect(p.at(60, 300), [0, 0, 0, 255]);
      expect(p.at(66, 300), [255, 255, 255, 255]);
    },
  );
  testWidgets(
    'scrolling updates the live child and overlays remain interactive',
    (t) async {
      await t.runAsync(FogEdgeBlur.precacheShaders);
      var taps = 0;
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 200,
              height: 240,
              child: FogEdgeBlur(
                edgeAlign: EdgeAlign.top,
                fogEdgeChild: FogEdgeChild(
                  heightEdge: 80,
                  child: Align(
                    alignment: Alignment.topRight,
                    child: IconButton(
                      onPressed: () => taps++,
                      icon: const Icon(Icons.add),
                    ),
                  ),
                ),
                child: ListView.builder(
                  controller: controller,
                  itemCount: 30,
                  itemBuilder: (_, i) =>
                      SizedBox(height: 40, child: Text('Row $i')),
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byType(IconButton));
      await t.pumpAndSettle();
      expect(taps, 1);
      await t.dragFrom(const Offset(30, 70), const Offset(0, -140));
      await t.pumpAndSettle();
      expect(controller.offset, greaterThan(80));
      expect(t.binding.hasScheduledFrame, isFalse);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('an ancestor can rotate and tilt without repainting the child', (
    t,
  ) async {
    final pose = ValueNotifier<Matrix4>(Matrix4.identity());
    addTearDown(pose.dispose);
    final fog = KeyedSubtree(key: const ValueKey('movingFog'), child: _fog());
    await _capture(
      t,
      ValueListenableBuilder<Matrix4>(
        valueListenable: pose,
        child: fog,
        builder: (_, matrix, child) => Transform(
          alignment: Alignment.center,
          transform: matrix,
          child: child,
        ),
      ),
      padding: 60,
    );
    for (final matrix in [
      Matrix4.rotationZ(math.pi / 2),
      Matrix4.rotationZ(.22),
      Matrix4.diagonal3Values(.85, .85, 1),
      (Matrix4.identity()..setEntry(3, 2, .001)) *
          Matrix4.rotationY(.4) *
          Matrix4.rotationZ(.15),
    ]) {
      pose.value = matrix;
      await t.pump();
      final p = await _read(t);
      final box = t.renderObject<RenderBox>(
        find.byKey(const ValueKey('movingFog')),
      );
      final scene = t.renderObject<RenderBox>(
        find.byKey(const ValueKey('scene')),
      );
      double contrast(int row) {
        final values = [
          for (var x = 20; x < 180; x++)
            p.at(
              box
                  .localToGlobal(Offset(x + .5, row + .5), ancestor: scene)
                  .dx
                  .floor(),
              box
                  .localToGlobal(Offset(x + .5, row + .5), ancestor: scene)
                  .dy
                  .floor(),
            )[0],
        ];
        return (values.reduce(math.max) - values.reduce(math.min)).toDouble();
      }

      expect(contrast(12), lessThan(40));
      expect(contrast(100), greaterThan(150));
      expect(t.takeException(), isNull);
    }
    expect(t.binding.hasScheduledFrame, isFalse);
  });
  testWidgets(
    'authored transparency composites over the actual surrounding scene',
    (t) async {
      final p = await _capture(
        t,
        ColoredBox(
          color: const Color(0xFFFF0000),
          child: _fog(color: const Color(0x800000FF)),
        ),
      );
      for (final y in [1, 20, 60, 100]) {
        final rgba = p.at(100, y);
        expect(rgba[0], closeTo(127, 1));
        expect(rgba[2], closeTo(128, 1));
        expect(rgba[3], 255);
      }
    },
  );
}
