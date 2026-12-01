#version 460
// Splat Convert V2.0 — Conservative Opaque-Core Depth Prepass Fragment Shader (Tier 2c Hi-Z)
// Pure depth-only output (no color attachments): discards triangle corners outside inscribed ellipse core.

layout(location = 0) in vec2 v_uv;

void main() {
    if (dot(v_uv, v_uv) > 1.0) discard;
}
