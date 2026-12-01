#version 460
// Writes exact (sourceIndex + 1) to R32UI framebuffer attachment. 0 = empty background.

layout(push_constant, std430) uniform Push {
    vec2 inv_viewport;
    float y_flip;
    float alpha_threshold;
} push;

layout(location = 0) in vec2 v_uv;
layout(location = 1) in flat float v_alpha;
layout(location = 2) in flat uint v_src_id_plus1;

layout(location = 0) out uint out_id;

void main() {
    float r2 = dot(v_uv, v_uv);
    if (r2 > 8.0) discard;
    const float kExp4 = 0.0183156393;
    float a = v_alpha * (exp(-0.5 * r2) - kExp4) * (1.0 / (1.0 - kExp4));
    if (a < push.alpha_threshold) discard;
    out_id = v_src_id_plus1;
}
