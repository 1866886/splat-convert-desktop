#version 460
// Splat Convert V2.0 — Instanced 3DGS Single-Triangle Oriented-Ellipse Vertex Shader
// Directly ports PocketSplat (MIT, Copyright 2026 Artem Shamsuarov):
// - 32-byte compact ProjectedSplat32 record (-33.3% VRAM & bandwidth vs 48B)
// - Circumscribed equilateral triangle (kDrawMode=3, 3 vertices instead of 6 -> 50% vertex & triangle load!)
// - Sigma-unit UV interpolation (zero conic inversion instability, zero needle flashes, zero box seams)

struct ProjectedSplat32 {
    float ndc_x;
    float ndc_y;
    float ndc_z;
    uint axis1_f16;      // packHalf2x16(axis1_px)
    uint axis2_f16;      // packHalf2x16(axis2_px)
    uint col_rg_f16;     // packHalf2x16(color.rg)
    uint col_ba_f16;     // packHalf2x16(vec2(color.b, alpha))
    uint src_and_flags;  // low28 = src_idx, bits 28..31 = vis_flags
};

layout(std430, set = 0, binding = 0) readonly buffer ProjectedBuf {
    ProjectedSplat32 projected[];
};

layout(std430, set = 0, binding = 1) readonly buffer SortedValsBuf {
    uint sorted_vals[];
};

layout(std430, set = 0, binding = 3) readonly buffer VisibleMaskBuf {
    uint visible_bits[];
};

layout(push_constant, std430) uniform Push {
    vec2 inv_viewport;   // (2.0 / width, 2.0 / height)
    uint use_sorted;     // bit0: 1=read sorted_vals[gl_InstanceIndex], bit1: 1=SuperSplat visible-only ring filter
    uint frame_seed;     // frame counter for stochastic temporal dither
    float ring_width;    // SuperSplat normalized ringSize (default 0.04)
    float csg_tint_mix;  // e.g. 0.42
    float sel_tint_mix;  // e.g. 0.52
    float y_flip;        // +1.0 or -1.0 to match Godot RenderingDevice framebuffer Y orientation
} push;

layout(location = 0) out vec2 v_uv;
layout(location = 1) out flat vec4 v_color;
layout(location = 2) out flat uint v_flags;
layout(location = 3) out float v_ndc_z;

void main() {
    uint slot = ((push.use_sorted & 1u) != 0u) ? sorted_vals[gl_InstanceIndex] : gl_InstanceIndex;
    ProjectedSplat32 s = projected[slot];

    // PocketSplat kDrawMode=3: equilateral triangle circumscribing unit circle (incircle radius = 1)
    // i=0: (0, 2), i=1: (sqrt(3), -1), i=2: (-sqrt(3), -1)
    vec2 c = (gl_VertexIndex == 0) ? vec2(0.0, 2.0)
           : ((gl_VertexIndex == 1) ? vec2(1.7320508, -1.0) : vec2(-1.7320508, -1.0));

    vec2 axis1 = unpackHalf2x16(s.axis1_f16);
    vec2 axis2 = unpackHalf2x16(s.axis2_f16);
    vec2 off_px = c.x * axis1 + c.y * axis2;

    // Vulkan framebuffer Y-axis: center uses push.y_flip; EWA +Y (up) maps to Vulkan -Y (top)
    vec2 center_ndc = vec2(s.ndc_x, s.ndc_y * push.y_flip);
    vec2 delta_ndc = vec2(off_px.x * push.inv_viewport.x, -off_px.y * push.inv_viewport.y);

    vec2 rg = unpackHalf2x16(s.col_rg_f16);
    vec2 ba = unpackHalf2x16(s.col_ba_f16);
    uint src_idx = s.src_and_flags & 0x0FFFFFFFu;
    uint vflags = s.src_and_flags >> 28u;

    // Reconstruct opacity-adaptive support cutoff s_cut exactly matching splat_preprocess.comp
    const float kExp4 = 0.0183156393;
    float s_cut = sqrt(max(-2.0 * log(kExp4 + (1.0 - kExp4) / (255.0 * max(ba.y, 1.0 / 255.0))), 0.0));
    if ((vflags & 4u) != 0u) {
        s_cut = 2.8284271;
        // SuperSplat visible-only ring filter (evaluated once per splat vertex instead of per fragment!):
        // Unselected occluded interior splats keep full Gaussian fill while skipping ring overlay to prevent clutter & overdraw!
        if ((push.use_sorted & 2u) != 0u && (vflags & 1u) == 0u) {
            bool is_vis = ((visible_bits[src_idx >> 5u] & (1u << (src_idx & 31u))) != 0u);
            if (!is_vis) {
                vflags &= ~4u;
            }
        }
    }

    gl_Position = vec4(center_ndc + delta_ndc, s.ndc_z, 1.0);
    v_uv = c * s_cut;
    v_color = vec4(rg.x, rg.y, ba.x, ba.y);
    v_flags = vflags;
    v_ndc_z = s.ndc_z;
}
