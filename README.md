# FogEdgeBlur

A live, variable-radius Gaussian blur along the **top, bottom, left or right**
edge of a Flutter widget. The radius increases smoothly toward the outer edge;
foreground controls stay sharp and interactive.

## Preview

![Live scrolling with a sharp overlay](https://raw.githubusercontent.com/haivc2002/fog_edge_blur/main/demo/demo_animation.webp)

[GIF preview](https://raw.githubusercontent.com/haivc2002/fog_edge_blur/main/demo/demo_animation.gif)
· [Static preview](https://raw.githubusercontent.com/haivc2002/fog_edge_blur/main/demo/static_demo.png)
· [All four edges, transition 20%](https://raw.githubusercontent.com/haivc2002/fog_edge_blur/main/demo/demo_with_edgeIntensity_0.2.png)
· [All four edges, transition 100%](https://raw.githubusercontent.com/haivc2002/fog_edge_blur/main/demo/demo_with_edgeIntensity_1.0.png)

## Requirements

- Flutter **3.47.1+**, Dart **3.10.0+**.
- Works with **Impeller enabled or disabled**. The rendering path is selected
  automatically; there is nothing to configure.
- No platform plugin, method channel, CocoaPods or Swift package configuration.
  The package contains Flutter code and one shader asset.

Both paths apply the same Gaussian with the same parameters.
Setting `sigma: 0` skips the filter and retains the tint and foreground.

## Install

```yaml
dependencies:
  fog_edge_blur: ^0.3.0
```

```sh
flutter pub get
```

## Usage

Only one import is needed:

```dart
import 'package:flutter/material.dart';
import 'package:fog_edge_blur/fog_edge_blur.dart';

class Journal extends StatelessWidget {
  const Journal({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: FogEdgeBlur(
          edgeAlign: EdgeAlign.top,
          sigma: 6,
          edgeIntensity: 0.6,
          fogEdgeChild: FogEdgeChild(
            heightEdge: 120,
            colorEdge: Theme.of(context)
                .colorScheme.surface.withValues(alpha: 0.4),
            child: const Center(
              child: Text('Journal', style: TextStyle(fontSize: 24)),
            ),
          ),
          child: ListView.builder(
            padding: const EdgeInsets.only(top: 120),
            itemCount: 50,
            itemBuilder: (context, index) => ListTile(
              title: Text('Entry $index'),
            ),
          ),
        ),
      ),
    );
  }
}
```

`FogEdgeBlur` filters its **child**, not unrelated widgets behind it. Give the
child finite painted bounds; it may be a list, grid, scroll view, image, or any
other Flutter widget. Foreground content belongs in `FogEdgeChild.child` so it
is not blurred. Empty parts of the overlay pass pointer events to the content.

Wrap the widget with `ClipRRect` if you want rounded outer corners. The blur is
computed in child-local coordinates, so it follows ancestor translation,
rotation and scale instead of treating the widget as a screen-aligned rectangle,
including while it is partly off screen or clipped. Anything the child paints
outside its own bounds is clipped; put outer shadows around `FogEdgeBlur`.

## Parameters

| Parameter | Default | Meaning |
| --- | --- | --- |
| `child` | required | Live content to filter. |
| `edgeAlign` | required | `EdgeAlign.top`, `.bottom`, `.left`, or `.right`. |
| `fogEdgeChild` | required | Edge extent, optional tint and sharp foreground. |
| `sigma` | `6` | Maximum Gaussian sigma in logical pixels, from `0` to `64`. |
| `edgeIntensity` | `0.6` | Fraction of the edge band used for the clear-to-blur transition, from `0` to `1`. |
| `FogEdgeChild.heightEdge` | required | Band extent in logical pixels: height for top/bottom, width for left/right. Nonnegative; the blur band is limited to the available size. |
| `FogEdgeChild.colorEdge` | transparent | Tint fading from this color at the outer edge to transparent at the inner boundary. Independent of sigma. |
| `FogEdgeChild.child` | none | Sharp foreground content, including interactive controls. |

### Transition versus blur strength

For a top edge with `heightEdge: 100` and `edgeIntensity: 0.6`:

- The outer **40 pixels** stay at maximum sigma.
- Across the inner **60 pixels**, sigma decreases smoothly to zero.
- Below the band, the original content remains unchanged.

With `edgeIntensity: 1`, the transition uses the entire band. With
`edgeIntensity: 0`, the band uses maximum sigma up to an abrupt inner boundary.
The same rule applies symmetrically to all four edges.

Changing `sigma` changes the radius; changing `edgeIntensity` changes the
transition's footprint. Neither parameter fades a blurred copy over a sharp one.

### First-frame shader loading

Programs are cached, and each widget owns its mutable shader instances.
For blur on the first displayed frame, preload before `runApp`:

```dart
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await FogEdgeBlur.precacheShaders();
  runApp(const MyApp());
}
```

Without preloading, content and the tint/foreground render while the program
loads asynchronously. Loading failures are reported through Flutter's error
handler; they are not silently replaced with a different blur algorithm.

## Rendering and performance

GPU shader passes apply a variable-radius Gaussian blur, first along the gradient
axis and then across it. Hardware bilinear sampling and paired Gaussian taps
reduce texture reads. A large sigma is split into two smaller blurs per axis: a
dense one, then a sparse one. Together they equal the authored Gaussian with far
fewer reads.

- **Impeller** runs the passes as a live image filter on the child.
- **Skia** runs them on a GPU image of the edge band, refreshed every frame.
  Native platform views may be missing from the blurred band there.
- Content updates live without CPU readbacks or a repaint ticker.
- Filters and shader programs are reused while content changes.
- Premultiplied color and authored transparency are preserved.
- Clear content stays at native resolution.

Cost depends on sigma, device-pixel density, painted area and content complexity.
Measure scrolling in Profile/Release on your target devices.

## Example and validation

The [`example`](example) app includes scrollable striped cards, all four edges,
sigma/transition controls and a rotation toggle, with no network-image dependency.

```sh
flutter test --enable-impeller
flutter test
flutter analyze
cd example
flutter run
```

Package tests exercise rendered pixels (blur versus unchanged clear content,
all four edges, alpha and image boundaries) as well as parameters and interaction.

## License

[MIT](LICENSE).
