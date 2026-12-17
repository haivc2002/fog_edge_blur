# Demo media

These images and animations are captured from the live Flutter example with
Impeller enabled. No network images or simulated blur are used.

- `static_demo.png`: the default top-edge example (`sigma: 6`, transition 60%).
- `demo_with_edgeIntensity_0.2.png`: top, bottom, right and left edges, with a 20% transition.
- `demo_with_edgeIntensity_1.0.png`: the same four edges, with a 100% transition.
- `demo_animation.webp`: a lossless six-second scrolling loop at 20 frames per second.
- `demo_animation.gif`: a GIF alternative of the same scrolling loop.

## Regenerate

From `example/`, run with Flutter 3.47.1 or newer. Replace `/path/to/flutter`
with your Flutter SDK directory. The SDK fonts provide readable text and icons
in the offscreen capture.

```sh
flutter pub get
flutter test --enable-impeller tool/capture_demo.dart \
  --dart-define=DEMO_FONT_DIR=/path/to/flutter/bin/cache/artifacts/material_fonts
```

The tool writes the PNG previews into `demo/` and the animation frames into
`/tmp/fog-demo-frames`. Encode those frames with FFmpeg:

```sh
ffmpeg -y -framerate 20 -i /tmp/fog-demo-frames/frame-%03d.png \
  -c:v libwebp_anim -lossless 1 -compression_level 5 -loop 0 ../demo/demo_animation.webp

ffmpeg -y -framerate 20 -i /tmp/fog-demo-frames/frame-%03d.png \
  -filter_complex '[0:v]split[a][b];[a]palettegen=max_colors=256:stats_mode=diff[p];[b][p]paletteuse=dither=sierra2_4a' \
  -loop 0 ../demo/demo_animation.gif
```

Media stays in the repository and is linked from the package README; `demo/`
is excluded from the published archive by `.pubignore`.
