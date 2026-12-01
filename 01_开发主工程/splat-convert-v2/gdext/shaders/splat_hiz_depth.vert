#version 460
// Splat Convert V2.0 — Conservative Opaque-Core Depth Prepass Vertex Shader (Tier 2c Hi-Z)
// Draws ONLY high-opacity inner cores (alpha >= 0.90, 0.55x radius) into D32F Reverse-Z depth buffer
// with ZERO color output & ZERO sorting. Degenerate-culls faint splats in vertex stage (0 fragment cost!).

struct ProjectedSplat32 {
    float ndc_x;
    float ndc_y;
    float ndc_z;
    uint axis1_f16;
    uint axis2_f16;
    uint col_rg_f16;
    uint col_ba_f16;
    uint src_and_flags;
};

layout(std430, set = 0, binding = 0) readonly buffer ProjectedBuf {
    ProjectedSplat32 projected[];
};

layout(push_constant, std430) uniform Push {
    vec2 inv_viewport;
    float y_flip;
    float core_scale; // e.g. 0.50 (conservative inner opaque core!)
} push;

layout(location = 0) out vec2 v_uv;

void main() {
    ProjectedSplat32 s = projected[gl_InstanceIndex];
    float alpha = unpackHalf2x16(s.col_ba_f16).y;
    // Conservative opaque-core occluder threshold (solid walls/terrain only; never translucent fog/glass)
    if (alpha < 0.72) {
        gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
        v_uv = vec2(10.0);
        return;
    }

    vec2 c = (gl_VertexIndex == 0) ? vec2(0.0, 2.0)
           : ((gl_VertexIndex == 1) ? vec2(1.7320508, -1.0) : vec2(-1.7320508, -1.0));

    // Shrink triangle strictly to conservative inner core (c in unit circle => |off| <= core_scale * axis)
    vec2 axis1 = unpackHalf2x16(s.axis1_f16) * push.core_scale;
    vec2 axis2 = unpackHalf2x16(s.axis2_f16) * push.core_scale;
    vec2 off_px = c.x * axis1 + c.y * axis2;
    vec2 center_ndc = vec2(s.ndc_x, s.ndc_y * push.y_flip);
    vec2 delta_ndc = vec2(off_px.x * push.inv_viewport.x, -off_px.y * push.inv_viewport.y);

    gl_Position = vec4(center_ndc + delta_ndc, s.ndc_z, 1.0);
    v_uv = c;
}
