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
// Size of the child's transformed bounding box, and how much of it the view
// and ancestor clips hide on each side, all in device pixels.
uniform vec2 uFullSize;
uniform vec2 uHiddenBefore;
uniform vec2 uHiddenAfter;
// 0: the whole Gaussian. A large one is split in two passes per axis, whose
// variances add up to it: 1, a small dense blur; 2, the rest, with taps spaced
// as far apart as the detail left by pass 1 allows. The number of taps then
// grows with the square root of sigma instead of sigma itself.
uniform float uStage;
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

// The input texture normally spans the whole bounding box, but the engine trims
// it to the visible part once enough of the child is off screen or clipped.
// Only the texture's size tells which happened. Returns where the texture
// starts inside the bounding box (xy) and device pixels per texel (zw).
vec4 textureWindow(vec2 contentSize) {
  vec2 missing = uFullSize - contentSize;
  vec2 hidden = uHiddenBefore + uHiddenAfter;
  // Texture sizes are truncated to whole pixels: under 1.5 is not a trim.
  if (all(lessThan(abs(missing), vec2(1.5)))) return vec4(0.0, 0.0, 1.0, 1.0);
  if (any(lessThan(missing, vec2(-1.5))) || max(hidden.x, hidden.y) <= 0.0) {
    // Captured at another scale, e.g. RepaintBoundary.toImage(pixelRatio:).
    return vec4(0.0, 0.0, uFullSize / contentSize);
  }
  // Trimmed. If the prediction is off (an ancestor filter can widen the limit),
  // still split what is really missing between the two sides in proportion.
  vec2 start = uHiddenBefore;
  vec2 share = uHiddenBefore / max(hidden, vec2(0.0001));
  if (abs(missing.x - hidden.x) >= 1.5) start.x = share.x * max(missing.x, 0.0);
  if (abs(missing.y - hidden.y) >= 1.5) start.y = share.y * max(missing.y, 0.0);
  return vec4(start, 1.0, 1.0);
}

vec2 onLine(vec3 projected, vec4 window) {
  return (projected.xy / projected.z * uFullSize - window.xy) / window.zw + 1.0;
}

vec2 texturePosition(vec2 local, vec4 window) {
  return onLine(uToTexture * vec3(local / uBounds, 1.0), window);
}

float rampAt(float depth, float extent) {
  if (depth >= extent) return 0.0;
  return uTransition <= 0.0 ? 1.0 :
      smoothstep(0.0, extent * uTransition, extent - depth);
}

// Sigma of the dense pass, in texels, for a total of `sigma`.
float denseSigma(float sigma) {
  return min(0.5 * sigma, 1.15 * sqrt(sigma));
}

// Tap spacing that keeps aliasing below one 8-bit level after that pass.
float spacing(float sigma) {
  return max(2.0, 1.6 * denseSigma(sigma));
}

void main() {
  vec2 position = FlutterFragCoord().xy;
  vec2 bounds = max(uBounds, vec2(0.0001));
  vec2 contentSize = max(uSize - 2.0, vec2(1.0));
  vec4 window = textureWindow(contentSize);
  vec2 inBox = ((position - 1.0) * window.zw + window.xy) / max(uFullSize, vec2(0.0001));
  vec3 unprojected = uToLocal * vec3(inBox, 1.0);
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
  // Sigma stays in logical pixels even on high-density or scaled surfaces.
  float density = max(length(texturePosition(local + uAxis, window) - position), 0.0001);
  vec2 pixelMargin = vec2(1.5) / max(vec2(
      length(texturePosition(local + vec2(1, 0), window) - position),
      length(texturePosition(local + vec2(0, 1), window) - position)), vec2(0.0001));
  pixelMargin = min(pixelMargin, bounds * 0.5);
  float fullSigma = uSigma * density;
  float total = fullSigma * rampAt(depth, extent);
  float dense = denseSigma(total);
  float sigma = uStage < 0.5 ? total :
                uStage < 1.5 ? dense : sqrt(total * total - dense * dense);
  if (sigma <= 0.15) {
    fragColor = center;
    return;
  }
  // A straight line stays one under a homography: project it once, then step.
  vec2 base = clamp(local, pixelMargin, bounds - pixelMargin);
  float along = dot(base, uAxis);
  float reachLow = along - dot(pixelMargin, uAxis);
  float reachHigh = dot(bounds - pixelMargin, uAxis) - along;
  vec3 lineStart = uToTexture * vec3(base / uBounds, 1.0);
  vec3 lineStep = uToTexture * vec3(uAxis / uBounds, 0.0);
  // The unclamped position along the axis, so taps stay on the texel grid.
  float shift = dot(local, uAxis) - along;
  float support = 3.0 * sigma;
  vec4 sum = center;
  float weights = 1.0;

  if (uStage > 1.5 && spacing(total) > 2.0) {
    float across = vertical ? uAxis.y : uAxis.x;
    if (across < 0.5) {
      // Along the band sigma is constant: even steps, both sides at once.
      float width = spacing(total);
      float x = width / sigma;
      float ratioStep = exp(-x * x);
      // Midpoints of the steps that follow the centre texel.
      float middle = 0.5 + 0.5 * width;
      float m = middle / sigma;
      float weight = width * exp(-0.5 * m * m);
      float ratio = exp(-x * m - 0.5 * x * x);
      for (int i = 0; i < 200; i++) {
        if (middle > support) break;
        float w = weight * (1.0 - smoothstep(2.5, 3.0, middle / sigma));
        float offset = middle / density;
        float low = clamp(shift - offset, -reachLow, reachHigh);
        float high = clamp(shift + offset, -reachLow, reachHigh);
        sum += (samplePixel(onLine(lineStart + lineStep * low, window)) +
                samplePixel(onLine(lineStart + lineStep * high, window))) * w;
        weights += 2.0 * w;
        weight *= ratio;
        ratio *= ratioStep;
        middle += width;
      }
      fragColor = sum / weights;
      return;
    }
    // Across the band sigma changes from tap to tap.
    float inward = (uEdge < 0.5 || uEdge > 2.5) ? 1.0 : -1.0;
    for (int side = 0; side < 2; side++) {
      float direction = side == 0 ? -1.0 : 1.0;
      float slope = direction * inward / density;
      float start = 0.5;
      for (int i = 0; i < 400; i++) {
        if (start > support) break;
        float width = spacing(fullSigma * rampAt(max(depth + slope * start, 0.0), extent));
        if (slope > 0.0) {
          // Towards the clear content the dense pass fades: tighten in time.
          width = min(width, spacing(fullSigma * rampAt(depth + slope * (start + width), extent)));
        }
        float middle = start + width * 0.5;
        if (width <= 2.0) {
          // Unfiltered texels: average whole pairs, at their shared corner.
          middle = ceil(start - 0.5) + 1.5;
          width = middle + 1.0 - start;
        }
        float x = middle / sigma;
        float weight = width * exp(-0.5 * x * x) * (1.0 - smoothstep(2.5, 3.0, x));
        float t = clamp(shift + direction * middle / density, -reachLow, reachHigh);
        sum += samplePixel(onLine(lineStart + lineStep * t, window)) * weight;
        weights += weight;
        start += width;
      }
    }
    fragColor = sum / weights;
    return;
  }

  float gaussian = exp(-0.5 / (sigma * sigma));
  float ratioStep = gaussian * gaussian;
  float ratio = gaussian * ratioStep;
  float weight = gaussian;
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
    float offset = (distance + b / max(pair, 0.000001)) / density;
    float low = clamp(shift - offset, -reachLow, reachHigh);
    float high = clamp(shift + offset, -reachLow, reachHigh);
    sum += (samplePixel(onLine(lineStart + lineStep * low, window)) +
            samplePixel(onLine(lineStart + lineStep * high, window))) * pair;
    weights += 2.0 * pair;
    ratio *= ratioStep;
    weight = next * ratio;
    ratio *= ratioStep;
  }
  // Premultiplied RGBA is filtered once. Do not fade a blurred image over a
  // sharp copy, force opaque alpha, or add noise to conceal kernel artifacts.
  fragColor = sum / weights;
}
