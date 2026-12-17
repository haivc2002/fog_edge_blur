#include <flutter/runtime_effect.glsl>

// Variable-radius, separable Gaussian edge blur.
// Coordinates stay local to the child; no screen-space origin or widget capture.
uniform vec2 uSize;
uniform vec2 uBounds;
uniform vec2 uAxis;
uniform float uEdge;
uniform float uExtent;
uniform float uSigma;
uniform float uTransition;
uniform mat3 uToLocal;
uniform mat3 uToTexture;
uniform sampler2D uInput;
out vec4 fragColor;

vec4 samplePixel(vec2 position) {
  // Image-filter snapshots include a one-device-pixel transparent gutter.
  // Extend the authored edge texel, rather than convolving that gutter into it.
  // FilterQuality.low on sampler zero performs the bilinear interpolation in
  // hardware, replacing up to four manual texture reads for each Gaussian tap.
  vec2 uv = clamp(position, vec2(1.5), max(vec2(1.5), uSize - 1.5)) / uSize;
#ifdef IMPELLER_TARGET_OPENGLES
#ifndef IMPELLER_OPENGLES_UNFLIPPED_DEPRECATED
  uv.y = 1.0 - uv.y;
#endif
#endif
  return texture(uInput, uv);
}

vec2 texturePosition(vec2 local, vec2 contentSize) {
  vec3 projected = uToTexture * vec3(local / uBounds, 1.0);
  return projected.xy / projected.z * contentSize + 1.0;
}

void main() {
  vec2 position = FlutterFragCoord().xy;
  vec2 bounds = max(uBounds, vec2(0.0001));
  vec2 contentSize = max(uSize - 2.0, vec2(1.0));
  vec3 unprojected = uToLocal * vec3((position - 1.0) / contentSize, 1.0);
  vec2 local = unprojected.xy / unprojected.z * bounds;
  if (any(lessThan(local, vec2(0.0))) || any(greaterThan(local, bounds))) {
    fragColor = samplePixel(position);
    return;
  }
  bool vertical = uEdge < 1.5;
  float axisLength = vertical ? bounds.y : bounds.x;
  float extent = min(uExtent, axisLength);
  float depth = uEdge < 0.5 ? local.y :
                uEdge < 1.5 ? bounds.y - local.y :
                uEdge < 2.5 ? bounds.x - local.x : local.x;
  vec4 center = samplePixel(position);
  if (extent <= 0.0 || depth >= extent || uSigma <= 0.0) {
    fragColor = center;
    return;
  }
  float ramp = uTransition <= 0.0 ? 1.0 :
      smoothstep(0.0, extent * uTransition, extent - depth);
  // Sigma stays in logical pixels even on high-density or scaled surfaces.
  float density = max(length(texturePosition(local + uAxis, contentSize) - position), 0.0001);
  vec2 pixelMargin = vec2(1.5) / max(vec2(
      length(texturePosition(local + vec2(1, 0), contentSize) - position),
      length(texturePosition(local + vec2(0, 1), contentSize) - position)), vec2(0.0001));
  pixelMargin = min(pixelMargin, bounds * 0.5);
  float sigma = uSigma * ramp * density;
  if (sigma <= 0.15) {
    fragColor = center;
    return;
  }
  float gaussian = exp(-0.5 / (sigma * sigma));
  float ratioStep = gaussian * gaussian;
  float ratio = gaussian * ratioStep;
  float weight = gaussian;
  float support = 3.0 * sigma;
  vec4 sum = center;
  float total = 1.0;
  // Adjacent Gaussian taps are combined using bilinear interpolation. The
  // tapered three-sigma tail avoids jumps when another tap enters the kernel.
  // 768 pixels covers sigma 64 at up to 4x density without changing its value.
  for (int i = 1; i <= 768; i += 2) {
    float distance = float(i);
    if (distance > support) break;
    float next = weight * ratio;
    float a = weight * (1.0 - smoothstep(2.5, 3.0, distance / sigma));
    float b = next * (1.0 - smoothstep(2.5, 3.0, (distance + 1.0) / sigma));
    float pair = a + b;
    vec2 offset = uAxis * (distance + b / max(pair, 0.000001)) / density;
    vec2 low = texturePosition(clamp(local - offset, pixelMargin, bounds - pixelMargin), contentSize);
    vec2 high = texturePosition(clamp(local + offset, pixelMargin, bounds - pixelMargin), contentSize);
    sum += (samplePixel(low) + samplePixel(high)) * pair;
    total += 2.0 * pair;
    ratio *= ratioStep;
    weight = next * ratio;
    ratio *= ratioStep;
  }
  // Premultiplied RGBA is filtered once. Do not fade a blurred image over a
  // sharp copy, force opaque alpha, or add noise to conceal kernel artifacts.
  fragColor = sum / total;
}
