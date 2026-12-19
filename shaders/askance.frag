#version 460 core
#include <flutter/runtime_effect.glsl>

// Askance value engine.
//
// Samples a pre-blurred, already-cropped copy of the source (blur is the
// "detail" control and must happen in screen space, so it is done on the
// Flutter side into an offscreen image of exactly the output resolution).
// This pass does steps 3-5 of the pipeline: sRGB -> CIE L*, absolute
// quantisation into `uSteps` bands, then paint from a ramp solved for even
// L* on the CPU and handed in as uC0..uC6.

uniform vec2 uSize;      // logical size of the drawn rect
uniform vec2 uOrigin;    // its top-left, in the same space as FlutterFragCoord
uniform vec2 uDevice;    // the same rect in output pixels
uniform float uSteps;    // 2..7
uniform float uMode;     // 0 = value map, 1 = skeleton, 2 = family outline
uniform float uLineWidth;// skeleton stroke, output px
uniform float uBias;     // slides every threshold together, in L*/100

uniform vec3 uC0;
uniform vec3 uC1;
uniform vec3 uC2;
uniform vec3 uC3;
uniform vec3 uC4;
uniform vec3 uC5;
uniform vec3 uC6;

// Skeleton only: how many bands, counted from the darkest, are filled with
// their ramp colour. The rest stay ground — the untouched paper of a real
// painting blocked in dark-first.
uniform float uFill;

// Spreads the steps apart or squeezes them together about the middle, -1..1.
// With uBias, the picture's tone curve, which PHOTO shows the photograph
// through too.
uniform float uContrast;

// How many bands, darkest first, are the shadow family, and the colour the
// family outline is drawn in. Everything off the outline is left
// transparent, so it lies over whatever is under it: the value map, the
// photograph, a drawing.
uniform float uShadowSteps;
uniform vec3 uOutline;

// Where the line between the families falls, in toned lightness. Zero keeps
// it on the band boundary uShadowSteps / uSteps, and the ladder even. Above
// zero each family is banded on its own: the shadow's steps share 0..uLine,
// the light's uLine..1.
uniform float uLine;

// How far the border between two neighbouring values is softened, 0..1, on
// the value map only. Zero is a hard cut. One runs each value into the next
// from the middle of its band, which is continuous tone.
uniform float uSoft;

uniform sampler2D uSrc;

out vec4 fragColor;

const vec3 SKELETON_GROUND = vec3(243.0, 242.0, 242.0) / 255.0;
const vec3 SKELETON_INK = vec3(32.0, 30.0, 29.0) / 255.0;

vec3 rampAt(float i) {
  if (i < 0.5) return uC0;
  if (i < 1.5) return uC1;
  if (i < 2.5) return uC2;
  if (i < 3.5) return uC3;
  if (i < 4.5) return uC4;
  if (i < 5.5) return uC5;
  return uC6;
}

// sRGB -> CIE L*, 0..100. Not a luma shortcut: L* tracks Munsell value, which
// is the whole point of the tool.
float lstar(vec3 c) {
  vec3 lin = mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));
  float y = dot(lin, vec3(0.2126, 0.7152, 0.0722));
  return y > 0.008856 ? 116.0 * pow(y, 1.0 / 3.0) - 16.0 : 903.3 * y;
}

// The tone curve, as photo.frag and toneCurve have it.
float tone(float v) {
  float k = pow(4.0, uContrast);
  return clamp((v - 0.5) * k + 0.5 + uBias, 0.0, 1.0);
}

// Where a pixel stands on the ladder of values: its band is the whole part,
// and the rest is how far through that band it has got.
// Thresholds are absolute, never derived from what happens to be on screen,
// so a pixel keeps its value between a wide view and a close-up.
float ladderAt(vec2 devPx) {
  vec3 c = texture(uSrc, devPx / uDevice).rgb;
  // Banded through the tone curve: uBias slides the whole ladder of
  // thresholds at once, uContrast spreads or squeezes it about the middle.
  float t = tone(lstar(c) / 100.0);
  if (uLine <= 0.0) {
    return t * uSteps;
  }
  if (t < uLine) {
    return t / uLine * uShadowSteps;
  }
  return uShadowSteps + (t - uLine) / (1.0 - uLine) * (uSteps - uShadowSteps);
}

float bandAt(vec2 devPx) {
  return clamp(floor(ladderAt(devPx)), 0.0, uSteps - 1.0);
}

// The value map's colour with its borders softened: either side of a
// threshold, within uSoft / 2 of a band, one value runs into the next. How
// wide that looks on screen is the photograph's doing. Where it changes
// fast the border stays crisp, and where a form turns slowly it spreads.
vec3 softAt(vec2 devPx) {
  // Measured from band middles, so the whole part is the band below the
  // nearest threshold and the rest is 0.5 exactly on it.
  float y = ladderAt(devPx) - 0.5;
  float below = floor(y);
  float mixed = clamp((fract(y) - 0.5) / uSoft + 0.5, 0.0, 1.0);
  return mix(
    rampAt(clamp(below, 0.0, uSteps - 1.0)),
    rampAt(clamp(below + 1.0, 0.0, uSteps - 1.0)),
    mixed
  );
}

bool inShadow(vec2 devPx) {
  return bandAt(devPx) < uShadowSteps - 0.5;
}

void main() {
  // The rect is only the part of the frame the photograph occupies, so
  // fragment coordinates have to be made relative to it before they mean
  // anything to the sampler.
  vec2 devPx = (FlutterFragCoord().xy - uOrigin) / uSize * uDevice;

  if (uMode > 1.5) {
    // Inked wherever a pixel uLineWidth away, in any of eight directions,
    // is in the other family, so the line straddles the boundary evenly
    // whichever way it runs. Eight taps however wide the line, which keeps
    // it cheap enough to sit over a pinch.
    bool here = inShadow(devPx);
    float r = uLineWidth;
    float d = r * 0.7071;
    bool ink =
      inShadow(devPx + vec2(r, 0.0)) != here ||
      inShadow(devPx - vec2(r, 0.0)) != here ||
      inShadow(devPx + vec2(0.0, r)) != here ||
      inShadow(devPx - vec2(0.0, r)) != here ||
      inShadow(devPx + vec2(d, d)) != here ||
      inShadow(devPx - vec2(d, d)) != here ||
      inShadow(devPx + vec2(d, -d)) != here ||
      inShadow(devPx - vec2(d, -d)) != here;
    fragColor = ink ? vec4(uOutline, 1.0) : vec4(0.0);
    return;
  }

  if (uMode > 0.5) {
    // Ink a pixel if any of the uLineWidth pixels to its left sits on a band
    // boundary, which grows the 1px edge rightwards exactly as the reference
    // implementation does. Bound is constant so the loop unrolls.
    bool ink = false;
    for (int k = 0; k < 8; k++) {
      if (float(k) >= uLineWidth) continue;
      vec2 p = devPx - vec2(float(k), 0.0);
      float b = bandAt(p);
      if (b != bandAt(p + vec2(1.0, 0.0)) || b != bandAt(p + vec2(0.0, 1.0))) {
        ink = true;
      }
    }
    float band = bandAt(devPx);
    vec3 base = band < uFill - 0.5 ? rampAt(band) : SKELETON_GROUND;
    fragColor = vec4(ink ? SKELETON_INK : base, 1.0);
    return;
  }

  fragColor = vec4(uSoft > 0.0 ? softAt(devPx) : rampAt(bandAt(devPx)), 1.0);
}
