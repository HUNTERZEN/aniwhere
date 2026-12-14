#version 460 core
#include <flutter/runtime_effect.glsl>

// Crystal-clear reflective iOS 26/27 Liquid Glass water-drop lens
// uSize is set automatically by Impeller to the backdrop texture size.
uniform vec2 uSize;
uniform vec2 uPillCenter;  // Pill center in backdrop physical pixels
uniform vec2 uPillSize;    // Pill width & height in backdrop physical pixels
uniform float uLift;       // 0.0 = resting pill, 1.0 = lifted water-drop lens
uniform float uDpr;        // devicePixelRatio
uniform float uIsDark;     // 1.0 = dark theme, 0.0 = light theme
uniform float uStrength;   // refraction strength multiplier
uniform float uLightX;     // 0.0 .. 1.0 pointer/pill specular light position
uniform sampler2D uTex;    // live backdrop (frosted bar + specular edges + page)

out vec4 fragColor;

vec2 tc(vec2 uv) {
  vec2 c = clamp(uv, vec2(0.002), vec2(0.998));
#ifdef IMPELLER_TARGET_OPENGLES
  c.y = 1.0 - c.y;
#endif
  return c;
}

void main() {
  vec2 texSize = max(uSize, vec2(1.0));
  vec2 pillSize = max(uPillSize, vec2(1.0));
  float dpr = max(uDpr, 1.0);
  vec2 frag = FlutterFragCoord().xy;
  float lift = clamp(uLift, 0.0, 1.0);

  if (lift <= 0.002) {
    fragColor = texture(uTex, tc(frag / texSize));
    return;
  }

  // Coordinates relative to the PILL center (never screen center!)
  vec2 p = frag - uPillCenter;
  vec2 hs = 0.5 * pillSize;
  float radius = min(hs.x, hs.y);
  vec2 q = abs(p) - (hs - vec2(radius));
  vec2 o = max(q, vec2(0.0));
  float len = length(o);
  float d = radius - (len + min(max(q.x, q.y), 0.0));

  vec2 n;
  if (len > 1e-4) {
    n = (o / len) * sign(p);
  } else if (q.x > q.y) {
    n = vec2(sign(p.x), 0.0);
  } else {
    n = vec2(0.0, sign(p.y));
  }

  // Sleek Apple iOS 26/27 Liquid Glass bevel (~8.5px logical) for clean edge refraction without bottom smear
  float bezel = min(8.5 * dpr, radius * 0.28);
  float rim = 0.0;
  if (d < bezel) {
    float u = clamp(d / bezel, 0.0, 1.0);
    float oneMinusU = 1.0 - u;
    rim = oneMinusU * oneMinusU;
  }

  // Gentle 1.06x center magnification centered on the pill + crisp rim refraction
  float zoom = mix(1.0, 1.06, lift);
  vec2 base = (uPillCenter + p / zoom) / texSize;
  vec2 bend = n * (-bezel * 0.28 * rim * uStrength * lift) / texSize;
  float spread = 0.09 * lift;

  vec3 col = vec3(
    texture(uTex, tc(base + bend * (1.0 + spread))).r,
    texture(uTex, tc(base + bend)).g,
    texture(uTex, tc(base + bend * (1.0 - spread))).b
  );

  // Clean luminous glass clarity (prevents muddy dark holes or harsh bottom-edge color bleed)
  float luma = dot(col, vec3(0.2126, 0.7152, 0.0722));
  col = mix(vec3(luma), col, mix(1.0, 1.18, lift));
  vec3 glassTint = uIsDark > 0.5 ? vec3(0.92, 0.95, 1.0) : vec3(1.0, 1.0, 1.0);
  col = mix(col, glassTint, (uIsDark > 0.5 ? 0.09 : 0.22) * lift);

  // Subtle aligned internal specular glow following uLightX inside the upper-center of the pill
  float lightOffset = (clamp(uLightX, 0.0, 1.0) - 0.5) * 0.7;
  vec2 normP = p / max(hs, vec2(1.0));
  float innerGlow = exp(-pow((normP.x - lightOffset) / 0.75, 2.0) - pow((normP.y + 0.35) / 0.85, 2.0));
  col = mix(col, vec3(1.0), innerGlow * (uIsDark > 0.5 ? 0.12 : 0.20) * lift);

  // Crisp 3D Apple Liquid Glass rim & inner bevel reflection
  if (d >= -1.0 && d < bezel * 1.4) {
    float edgeBand = exp(-pow((d - 2.2 * dpr) / (2.2 * dpr), 2.0));
    col *= (1.0 - edgeBand * (uIsDark > 0.5 ? 0.12 : 0.06) * lift);

    // Light direction shifts smoothly with hover/drag uLightX
    vec2 lightDir = normalize(vec2((clamp(uLightX, 0.0, 1.0) - 0.5) * 0.9 - 0.25, -0.88));
    float topSpec = pow(clamp(dot(n, lightDir), 0.0, 1.0), 2.2);
    float bottomBounce = pow(clamp(dot(n, -lightDir), 0.0, 1.0), 2.8) * 0.65;
    float specStrength = 0.28 + 0.72 * (topSpec + bottomBounce);

    float hair = max(0.85 * dpr, 1.05);
    float rimLine = exp(-pow((d - hair) / hair, 2.0));
    float innerSheen = exp(-pow((d - 2.8 * dpr) / (3.8 * dpr), 2.0)) * 0.26;
    float edgeAA = clamp(d + 1.0, 0.0, 1.0);

    float refAlpha = clamp((rimLine * 0.92 + innerSheen) * specStrength * edgeAA, 0.0, 1.0) * lift;
    col = mix(col, vec3(0.96, 0.98, 1.0), refAlpha * (uIsDark > 0.5 ? 0.82 : 0.92));
  }

  fragColor = vec4(col, 1.0);
}
