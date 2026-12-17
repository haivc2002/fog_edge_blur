# FogEdgeBlur example

Run with Flutter 3.47.1+ on an Impeller device:

```sh
flutter pub get
flutter run
```

The example runs without network images. Change the edge, sigma and transition
fraction, scroll the striped cards, and rotate the widget to inspect alignment.
The foreground overlay should remain sharp and scrolling should work through it.

```sh
flutter test --enable-impeller
flutter test integration_test -d <device-id>
```
