import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:fog_edge_blur/fog_edge_blur.dart';
import 'package:fog_edge_blur_example/main.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Impeller renders scrolling content under the fog overlay', (
    t,
  ) async {
    expect(FogEdgeBlur.isSupported, isTrue);
    await FogEdgeBlur.precacheShaders();
    await t.pumpWidget(const MyApp());
    await t.pumpAndSettle();
    await t.drag(find.byType(ListView), const Offset(0, -400));
    await t.pumpAndSettle();
    await t.tap(find.text('Rotate'));
    await t.pumpAndSettle();
    expect(find.text('Sharp overlay'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
