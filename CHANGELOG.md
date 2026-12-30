## 0.3.0

- Blur with Impeller disabled too. On Skia the same shader runs on a cropped GPU
  image of the edge band; clear content is still drawn directly. Nonzero sigma
  no longer throws `UnsupportedError` there, and `FogEdgeBlur.isSupported` is
  now always `true`.
- Make large sigmas much cheaper, most of all near `edgeIntensity: 0`, where the
  whole band uses the maximum radius. A large Gaussian is now split into a dense
  and a sparse pass per axis, so its cost no longer grows in step with sigma.
  The authored sigma and the variable radius are unchanged.
- Fix unblurred pixels along the outer edges of the band when the widget sits at
  a fractional pixel position, and faint ripples when it is rotated.

## 0.2.1

- Fix the blur band jumping, stretching or turning away from the child while it
  is dragged, rotated, tilted or zoomed partly outside the view or an ancestor
  clip. The shader now accounts for the engine trimming its input texture.
- Fix the band shifting when the child paints outside its bounds. Such overflow
  (for example a shadow) is now clipped; draw it around `FogEdgeBlur` instead.

## 0.2.0

### Breaking changes

- Replace `BlurVersion.original` and `.advanced` with a single variable-radius
  Gaussian blur pipeline.
- Remove `BlurVersion`, `BlurQuality`, `blurVersion`, and `quality`. Sigma now
  represents the authored radius without scaling by a quality preset.
- Change the default `sigma` to `6` and `edgeIntensity` to `0.6`.
- Require Flutter 3.47.1+ / Dart 3.10+ and an Impeller renderer for nonzero blur.
  Remove any `EnableImpeller=false` override.
- Convert the plugin to a pure Flutter shader package, removing the native
  Impeller check, platform-channel templates and unused blur-side helper types.

### Rendering and performance

- Compose two variable-radius Gaussian passes on the GPU, without scene
  captures, image readbacks or a continuously running repaint ticker.
- Use hardware-linear texture sampling and paired Gaussian taps to reduce
  texture reads without reducing the authored sigma.
- Preserve native-resolution clear content, premultiplied color and authored
  alpha; exclude transparent snapshot gutters from edge sampling.
- Keep filter coordinates local to the child through translation, rotation,
  scale and perspective tilt.
- Reuse a shared sampler configuration image, shader program and cached filters.
- Apply tint independently of blur and keep foreground overlays interactive.
- Hardware interpolation may differ from manual interpolation by one 8-bit
  level. Recheck input sampler behavior when upgrading the Flutter engine.

### API, examples and validation

- Retain `precacheShaders()` and add `FogEdgeBlur.isSupported` for renderer
  capability checks.
- Validate parameter ranges and support zero sigma and zero extent.
- Add rendered-pixel tests for all four edges, sigma 20 at 3x density, alpha,
  image boundaries, transforms, live scrolling and overlay interaction.
- Replace placeholder tests and the network-dependent example; document setup,
  API usage, migration and performance considerations.

### Migration from 0.0.x

1. Remove `blurVersion: BlurVersion.original` / `.advanced`.
2. Remove `quality: BlurQuality.*`. Sigma is no longer secretly reduced by a
   quality preset. There is one rendering algorithm.
3. Keep `edgeAlign`, `fogEdgeChild`, `sigma`, and `edgeIntensity`.
4. Defaults changed from sigma `10` / transition `0.2` to `6` / `0.6`.
   Pass explicit values to retain your chosen blur radius and transition footprint.
5. Remove imports of `fog_edge_blur_meta_check.dart`, `blur_side.dart` and
   `blur_side_base.dart`. The obsolete platform check and unused side helper
   types have been removed.
6. Keep Impeller enabled and meet the minimum Flutter/Dart versions above.

## 0.0.2
- Initial release of the FogEdgeBlur plugin.
- Added fog edge blur for customizable top - bottom - right - left overlays.

## 0.0.3
- Fix the scroll touch area on the blurry region.
- Limiting Sigma values to ensure UI quality.

## 0.0.5
- Improve edge blur transition logic to scale proportionally to the blur region size.
- Fix streaking/stretching artifacts at the blur boundary when `edgeIntensity` is set to 0.0.

## 0.0.6
- **New Feature**: Introduce `BlurVersion` enum to support dual rendering pipelines (`original` and `advanced`).
- **Original Mode** (Default): Uses a highly optimized hardware-accelerated gradient mix for ultra-smooth 120fps performance without banding artifacts.
- **Advanced Mode**: Implements true dynamic-radius variable blur. Includes Minimum Sigma Clamping, Sub-threshold Soft Blending, and AAA-grade Interleaved Gradient Noise (IGN) dithering to eliminate pixelation and banding.

## 0.0.7
- Fix broken demo images in README.md.

## 0.0.12
- **New Feature**: Added support for Swift Package Manager (SPM). This prepares the plugin for Flutter 3.44+ where SPM becomes the default for iOS and macOS.
