#version 460
// On-demand offscreen R32UI ID Pick Pass — renders exact (sourceIndex + 1) with Hardware Reverse-Z Depth
// Uses the same 32-byte ProjectedSplat32 & PocketSplat 3-vertex circumscribed triangle as splat.vert.

struct ProjectedSplat32 {
    float ndc_x;
    float ndc_y;
    float ndc_z;
    uint axis1_f16;
    uint axis2_f16;
    uint col_rg_f16;
    uint col_ba_f16;
    uint src_and_flags; // low28 = src_idx, bits 28..31 = vis_flags
};

layout(std430, set = 0, binding = 0) readonly buffer ProjectedBuf {
    ProjectedSplat32 projected[];
};

layout(push_constant, std430) uniform Push {
    vec2 inv_viewport;
    float y_flip;
    float alpha_threshold;
} push;

layout(location = 0) out vec2 v_uv;
layout(location = 1) out flat float v_alpha;
layout(location = 2) out flat uint v_src_id_plus1;

void main() {
    ProjectedSplat32 s = projected[gl_InstanceIndex];
    vec2 c = (gl_VertexIndex == 0) ? vec2(0.0, 2.0)
           : ((gl_VertexIndex == 1) ? vec2(1.7320508, -1.0) : vec2(-1.7320508, -1.0));

    vec2 axis1 = unpackHalf2x16(s.axis1_f16);
    vec2 axis2 = unpackHalf2x16(s.axis2_f16);
    vec2 off_px = c.x * axis1 + c.y * axis2;
    vec2 center_ndc = vec2(s.ndc_x, s.ndc_y * push.y_flip);
    vec2 delta_ndc = vec2(off_px.x * push.inv_viewport.x, -off_px.y * push.inv_viewport.y);

    float alpha = unpackHalf2x16(s.col_ba_f16).y;
    uint vflags = s.src_and_flags >> 28u;
    const float kExp4 = 0.0183156393;
    float s_cut = sqrt(max(-2.0 * log(kExp4 + (1.0 - kExp4) / (255.0 * max(alpha, 1.0 / 255.0))), 0.0));
    if ((vflags & 4u) != 0u) {
        s_cut = 2.8284271;
    }

    gl_Position = vec4(center_ndc + delta_ndc, s.ndc_z, 1.0);
    v_uv = c * s_cut;
    v_alpha = alpha;
    v_src_id_plus1 = (s.src_and_flags & 0x0FFFFFFFu) + 1u;
}
