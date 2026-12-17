import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fog_edge_blur/fog_edge_blur.dart';
import 'package:fog_edge_blur_example/main.dart';

// Run as a Flutter test with Impeller; see demo/README.md.
void main() {
  testWidgets('capture the live example for package previews', (tester) async {
    const fontDir = String.fromEnvironment('DEMO_FONT_DIR');
    if (fontDir.isEmpty) {
      throw StateError('Pass DEMO_FONT_DIR from your Flutter SDK.');
    }
    await tester.runAsync(() async {
      for (final entry in {
        'Roboto': ['Roboto-Regular.ttf', 'Roboto-Bold.ttf'],
        'MaterialIcons': ['MaterialIcons-Regular.otf'],
      }.entries) {
        final loader = FontLoader(entry.key);
        for (final name in entry.value) {
          final bytes = await File('$fontDir/$name').readAsBytes();
          loader.addFont(Future.value(ByteData.sublistView(bytes)));
        }
        await loader.load();
      }
    });
    expect(FogEdgeBlur.isSupported, isTrue);
    await tester.runAsync(FogEdgeBlur.precacheShaders);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final output = Directory('../demo');
    final frames = Directory(
      const String.fromEnvironment(
        'DEMO_FRAMES',
        defaultValue: '/tmp/fog-demo-frames',
      ),
    );
    await tester.runAsync(() => frames.create(recursive: true));

    Future<void> mount() async {
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('scene'),
          child: MyApp(key: UniqueKey()),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<ui.Image> capture({double ratio = 1}) async =>
        (await tester.runAsync(
          () => tester
              .renderObject<RenderRepaintBoundary>(
                find.byKey(const ValueKey('scene')),
              )
              .toImage(pixelRatio: ratio),
        ))!;
    Future<void> save(ui.Image image, String path) async {
      final png = (await tester.runAsync(
        () => image.toByteData(format: ui.ImageByteFormat.png),
      ))!;
      await tester.runAsync(
        () => File(path).writeAsBytes(png.buffer.asUint8List()),
      );
    }

    await mount();
    final still = await capture(ratio: 2);
    await save(still, '${output.path}/static_demo.png');
    still.dispose();
    for (final transition in [.2, 1.0]) {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      for (final (i, edge) in EdgeAlign.values.indexed) {
        final dropdown = tester.widget<DropdownButton<EdgeAlign>>(
          find.byType(DropdownButton<EdgeAlign>),
        );
        dropdown.onChanged!(edge);
        tester.widgetList<Slider>(find.byType(Slider)).last.onChanged!(
          transition,
        );
        await tester.pumpAndSettle();
        final image = await capture();
        canvas.drawImage(image, Offset(i * 390.0, 0), Paint());
        // The picture holds its own image reference.
        image.dispose();
      }
      final picture = recorder.endRecording();
      final image = (await tester.runAsync(() => picture.toImage(1560, 844)))!;
      await save(
        image,
        '${output.path}/demo_with_edgeIntensity_${transition.toStringAsFixed(1)}.png',
      );
      image.dispose();
      picture.dispose();
    }
    await mount();
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).last)
        .position;
    for (var i = 0; i < 120; i++) {
      position.jumpTo(450 * (1 - math.cos(2 * math.pi * i / 120)));
      await tester.pump(const Duration(milliseconds: 50));
      final image = await capture();
      await save(
        image,
        '${frames.path}/frame-${i.toString().padLeft(3, '0')}.png',
      );
      image.dispose();
    }
    expect(tester.takeException(), isNull);
  });
}
