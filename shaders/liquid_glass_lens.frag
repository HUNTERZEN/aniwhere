#version 460 core
#include <flutter/runtime_effect.glsl>

// Ported & tuned from https://github.com/zakisheriff/Liquid-Glass (src/engine/refraction.ts)
// Floats 0, 1: uSize (set automatically by Impeller ImageFilter.shader to physical texture size)
uniform vec2 uSize;
uniform float uLift;       // 0.0 = resting pill, 1.0 = fully inflated liquid droplet lens
uniform float uDpr;        // devicePixelRatio so optical bezel/hairline match logical px
uniform float uIsDark;     // 1.0 = dark theme, 0.0 = light theme
uniform float uStrength;   // refraction intensity multiplier (~1.0)
uniform sampler2D uTex;    // live backdrop behind the bar

out vec4 fragColor;

vec2 sampleTex(vec2 uv) {
  vec2 c = clamp(uv, vec2(0.002), vec2(0.998));
#ifdef IMPELLER_TARGET_OPENGLES
  c.y = 1.0 - c.y;
#endif
  return c;
}

vec3 boostSaturationAndBrightness(vec3 rgb, float sat, float bright) {
  float luma = dot(rgb, vec3(0.2126, 0.7152, 0.0722));
  vec3 saturated = mix(vec3(luma), rgb, sat);
  return clamp(saturated * bright, 0.0, 1.0);
}

void main() {
  vec2 safeSize = max(uSize, vec2(1.0));
  float dpr = max(uDpr, 1.0);
  vec2 box = safeSize / dpr; // logical W x H
  vec2 fragLogical = FlutterFragCoord().xy / dpr;
  vec2 p = fragLogical - 0.5 * box;

  float lift = clamp(uLift, 0.0, 1.15);
  float liftClamped = clamp(lift, 0.0, 1.0);

  if (liftClamped <= 0.002) {
    vec2 rawUv = FlutterFragCoord().xy / safeSize;
    fragColor = texture(uTex, sampleTex(rawUv));
    return;
  }

  float hw = 0.5 * box.x;
  float hh = 0.5 * box.y;
  float radius = min(hw, hh);

  // Signed distance inward from rounded capsule boundary (d = 0 on rim, d > 0 inside)
  float qx = abs(p.x) - (hw - radius);
  float qy = abs(p.y) - (hh - radius);
  vec2 o = max(vec2(qx, qy), vec2(0.0));
  float len = length(o);
  float d = radius - (len + min(max(qx, qy), 0.0));

  // Exact outward unit normal (refraction.ts lines 248-259)
  vec2 n;
  if (len > 1e-4) {
    n = (o / len) * sign(p);
  } else if (qx > qy) {
    n = vec2(sign(p.x), 0.0);
  } else {
    n = vec2(0.0, sign(p.y));
  }

  // Crisp outer 10.5px convex squircle bevel so center ~78% stays distortion-free & crystal sharp
  float bezel = min(10.5, radius * 0.28);

  // 1. Clean interior optical magnification (~1.13x)
  float zoom = mix(1.0, 1.13, liftClamped);
  vec2 magnifiedP = p / zoom;

  // 2. Smooth squircle rim refraction strictly inside the outer bezel (max ~5.2px shift, never smears center)
  float edgeDisp = 0.0;
  float rimFactor = 0.0;
  if (d >= -1.0 && d < bezel) {
    float u = clamp(d / bezel, 0.0, 1.0);
    float oneMinusU = 1.0 - u;
    // Smooth cubic squircle bevel compression toward the interior
    rimFactor = oneMinusU * oneMinusU;
    edgeDisp = -bezel * 0.48 * rimFactor * uStrength * lift;
  }

  vec2 bendVec = n * edgeDisp;

  // 3. Prismatic 3-ray RGB chromatic dispersion concentrated strictly along the curved bevel rim
  // (Center has bendVec == 0, so R/G/B coincide 100% for razor-sharp center clarity!)
  float spread = 0.36 * liftClamped;
  vec2 uvR = (0.5 * box + magnifiedP + bendVec * (1.0 + spread)) / box;
  vec2 uvG = (0.5 * box + magnifiedP + bendVec) / box;
  vec2 uvB = (0.5 * box + magnifiedP + bendVec * (1.0 - spread)) / box;

  vec3 col = vec3(
    texture(uTex, sampleTex(uvR)).r,
    texture(uTex, sampleTex(uvG)).g,
    texture(uTex, sampleTex(uvB)).b
  );

  // 4. Optical saturation boost
  float targetSat = mix(1.0, 1.45, liftClamped);
  float targetBright = mix(1.0, uIsDark > 0.5 ? 1.02 : 1.03, liftClamped);
  col = boostSaturationAndBrightness(col, targetSat, targetBright);

  // 5. Subtle optical glass contrast tint so bright white artwork behind the lens never washes out tab icons
  if (uIsDark > 0.5) {
    col = mix(col, vec3(0.06, 0.07, 0.09), 0.20 * liftClamped);
    col = mix(col, vec3(1.0), 0.05 * liftClamped);
  } else {
    col = mix(col, vec3(1.0), 0.14 * liftClamped);
  }

  // 6. Subtle inner bevel depth shadow + diagonal iridescent specular hairline rim (refraction.ts lines 290-368)
  if (d >= -1.0 && d < bezel * 1.35) {
    // Soft meniscus depth shading just inside the rim
    float meniscusDark = exp(-pow((d - 2.2) / 2.0, 2.0)) * (uIsDark > 0.5 ? 0.16 : 0.08) * liftClamped;
    col *= (1.0 - meniscusDark);

    float facing = -(n.x + n.y) * 0.70710678;
    float light = 0.22 + 0.78 * pow(abs(facing), 2.2) * (facing > 0.0 ? 1.0 : 0.65);
    float hair = max(0.65, 0.90 / dpr);
    float line = exp(-pow((d - hair) / hair, 2.0));
    float inner = exp(-pow(d / max(1.0, bezel * 0.55), 2.0)) * 0.14;
    float edgeAA = clamp(d * dpr + 1.0, 0.0, 1.0);
    float rimA = clamp((line * 0.95 + inner) * light * edgeAA, 0.0, 1.0);
    float rimOpacity = rimA * (uIsDark > 0.5 ? 0.72 : 0.82) * liftClamped;

    float h = atan(n.y, n.x);
    float k = 0.16;
    vec3 rimHue = vec3(
      1.0 - k + k * (0.5 + 0.5 * cos(h)),
      1.0 - k + k * (0.5 + 0.5 * cos(h - 2.1)),
      1.0 - k + k * (0.5 + 0.5 * cos(h + 2.1))
    );
    col = mix(col, rimHue, rimOpacity);

    if (uIsDark < 0.5) {
      float contour = exp(-pow((d - 0.5) / 0.7, 2.0)) * 0.20 * liftClamped * edgeAA;
      col = mix(col, vec3(0.18, 0.19, 0.21), contour);
    }
  }

  fragColor = vec4(col, 1.0);
}
