import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fog_edge_blur/fog_edge_blur.dart';
import 'package:fog_edge_blur_example/main.dart';

void main() {
  testWidgets('example exposes live blur controls and scrollable content', (
    t,
  ) async {
    await t.runAsync(FogEdgeBlur.precacheShaders);
    await t.pumpWidget(const MyApp());
    await t.pumpAndSettle();
    expect(find.text('FogEdgeBlur'), findsOneWidget);
    expect(find.byType(Slider), findsNWidgets(2));
    await t.tap(find.text('Rotate'));
    await t.pumpAndSettle();
    expect(find.text('Reset rotation'), findsOneWidget);
    await t.drag(find.byType(ListView), const Offset(0, -300));
    await t.pumpAndSettle();
    expect(find.text('Card 3'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
