#version 460 core
#include <flutter/runtime_effect.glsl>

precision highp float;

// Draws concentric wavefronts around up to seven sources. The first source is
// this device (uSelf colour), the rest are other devices (uPeer colour). Where
// fronts from both kinds cross, they add up to uMeet.

uniform vec2 uSize;
uniform float uPhase;   // radians, advances the fronts outwards
uniform float uReach;   // how far the fronts have travelled, 0..1
uniform float uSpacing; // logical pixels between fronts
uniform float uCount;
uniform vec3 uSelf;
uniform vec3 uPeer;
uniform vec3 uMeet;
uniform vec4 uSources[7]; // x, y in pixels, strength, unused

out vec4 fragColor;

const float TAU = 6.2831853;

void main() {
  vec2 p = FlutterFragCoord().xy;
  float diagonal = length(uSize);
  float own = 0.0;
  float other = 0.0;

  for (int i = 0; i < 7; i++) {
    if (float(i) >= uCount) break;
    vec4 s = uSources[i];
    float d = distance(p, s.xy);
    float crest = 0.5 + 0.5 * cos(d / uSpacing * TAU - uPhase);
    // A thin bright line on each crest over a faint swell.
    float front = smoothstep(0.93, 1.0, crest) + 0.10 * crest;
    float range = (i == 0 ? 0.62 : 0.36) * diagonal;
    float fade = pow(clamp(1.0 - d / range, 0.0, 1.0), 1.5);
    float travelled = 1.0 - smoothstep(uReach * range - 24.0, uReach * range, d);
    float v = front * fade * travelled * s.z;
    if (i == 0) own += v; else other = max(other, v * 0.75);
  }

  own = clamp(own, 0.0, 1.0);
  other = clamp(other, 0.0, 1.0);
  float meet = clamp(own * other * 5.0, 0.0, 1.0);
  float total = max(own, other);
  vec3 color = mix(uSelf, uPeer, other / max(own + other, 0.0001));
  color = mix(color, uMeet, meet);
  float alpha = clamp(total * 0.8 + meet * 0.35, 0.0, 1.0);
  fragColor = vec4(color * alpha, alpha);
}
