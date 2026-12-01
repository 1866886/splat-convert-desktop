#version 460
// Splat Convert V2.0 — 3DGS Fragment Shader
// Renormalized truncated-Gaussian kernel (sqrt(8)*sigma) ported from PocketSplat / PlayCanvas (MIT),
// combined with Godot Reverse-Z scene depth occlusion, Rings mode, Selection & CSG highlight tints.

layout(constant_id = 0) const int kStochasticMode = 0;
layout(constant_id = 1) const int kEnableSceneDepthTest = 1;
layout(constant_id = 2) const int kOverdrawMode = 0;

layout(set = 0, binding = 2) uniform sampler2D u_scene_depth;

layout(push_constant, std430) uniform Push {
    vec2 inv_viewport;
    uint use_sorted;
    uint frame_seed;
    float ring_width;
    float csg_tint_mix;
    float sel_tint_mix;
    float y_flip;
} push;

layout(location = 0) in vec2 v_uv;
layout(location = 1) in flat vec4 v_color;
layout(location = 2) in flat uint v_flags;
layout(location = 3) in float v_ndc_z;

layout(location = 0) out vec4 out_color;

float ign_hash(vec2 p, uint seed) {
    vec2 q = p + vec2(float(seed & 63u) * 5.588238, float((seed >> 6u) & 63u) * 7.1317);
    return fract(52.9829189 * fract(dot(q, vec2(0.06711056, 0.00583715))));
}

void main() {
    // Pixel-exact Reverse-Z occlusion against Godot main opaque scene depth (larger Z = closer)
    if (kEnableSceneDepthTest != 0) {
        ivec2 px = ivec2(gl_FragCoord.xy);
        float scene_z = texelFetch(u_scene_depth, px, 0).r;
        if (v_ndc_z < scene_z) {
            discard;
        }
    }

    float r2 = dot(v_uv, v_uv);
    if (r2 > 8.0) discard;

    // Renormalized Gaussian kernel reaching exact 0 at r = sqrt(8)*sigma (eliminates silhouette step-off streaks)
    const float kExp4 = 0.0183156393; // e^-4
    float g = (exp(-0.5 * r2) - kExp4) * (1.0 / (1.0 - kExp4));
    float alpha = min(0.99, v_color.a * g);
    bool is_ring = (v_flags & 4u) != 0u;
    if (!is_ring && alpha < (1.0 / 255.0)) discard;

    // Tier 2b (SuperSplat Overdraw Heatmap): accumulate exact fragment overdraw count in R16F (additive ONE+ONE)
    if (kOverdrawMode != 0) {
        out_color = vec4(1.0, 0.0, 0.0, 1.0);
        return;
    }

    vec3 base_col = v_color.rgb;
    vec3 col = base_col;

    // CSG active volume real-time cyan-blue highlight tint
    if ((v_flags & 2u) != 0u) {
        col = mix(col, vec3(0.18, 0.78, 0.98), push.csg_tint_mix);
    }
    // Selected splat warm orange-gold tint (overrides CSG tint for clarity)
    bool is_selected = (v_flags & 1u) != 0u;
    if (is_selected) {
        col = mix(col, vec3(1.0, 0.56, 0.12), push.sel_tint_mix);
    }

    // SuperSplat-style Rings Display Mode (directly ported from PlayCanvas SuperSplat projected-splat-shader.ts):
    // Preserves the original Gaussian fill in full and Porter-Duff Over-composites a delicate, faint
    // anti-aliased footprint ring along the outer sqrt(8)*sigma boundary to visualize splat extent.
    if (is_ring) {
        float radius = r2 * 0.125; // normalized squared radius in [0, 1] matching SuperSplat
        float dr = max(fwidth(radius), 1e-4);
        // Subtle hairline stroke: ~1.15..2.1px anti-aliased width (never thick ribbons on huge close-up splats)
        float rel_w = clamp(push.ring_width, 0.012, 0.15);
        float band_w = clamp(rel_w, dr * 1.10, dr * 2.15);
        float inner_edge = 1.0 - band_w;
        float aa = dr * 0.85;
        float ring_mask = smoothstep(inner_edge - aa, inner_edge + aa * 0.35, radius)
                        * (1.0 - smoothstep(1.0 - aa * 0.65, 1.0, radius));
        // Fade out rings smoothly on tiny distant sub-4px splats so dense backgrounds stay clean & crisp
        float size_fade = smoothstep(0.48, 0.10, dr);
        float ring_alpha = ring_mask * (is_selected ? 0.78 : (0.36 * size_fade));
        if (ring_alpha > 1e-4) {
            // Unselected ring inherits splat's own subtle color (SuperSplat tintRings=false default);
            // selected ring uses crisp warm orange-gold highlight.
            vec3 ring_col = is_selected ? mix(base_col, vec3(1.0, 0.60, 0.14), 0.85) : base_col;
            float band_alpha = ring_alpha + alpha * (1.0 - ring_alpha);
            col = (ring_col * ring_alpha + col * (alpha * (1.0 - ring_alpha))) / max(band_alpha, 1e-6);
            alpha = min(0.99, band_alpha);
        } else if (kStochasticMode == 0 && radius < inner_edge) {
            // Very subtle SuperSplat interior floor on larger faint splats so invisible floaters read as faint discs inside their rings
            alpha = max(alpha, (is_selected ? 0.045 : 0.022) * size_fade);
        }
        if (alpha < (1.0 / 255.0)) discard;
    }

    // Optional Stochastic Alpha OIT mode (off by default; user-selectable for ultra-low-end GPUs)
    if (kStochasticMode != 0) {
        if (alpha < 0.08) discard;
        float thresh = ign_hash(gl_FragCoord.xy, push.frame_seed);
        if (alpha < thresh) discard;
        out_color = vec4(col, 1.0);
        return;
    }

    // Premultiplied alpha output for Back-to-Front blending
    out_color = vec4(col * alpha, alpha);
}
