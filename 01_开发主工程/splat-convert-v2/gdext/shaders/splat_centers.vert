#version 460
// Splat Convert V2.0 — Centers Mode & SAFE_PROFILE Hardware VK_PRIMITIVE_TOPOLOGY_POINT_LIST
// - SAFE_PROFILE (safe_mode_fast > 0.5): ZERO sorting, ZERO color-grade/CSG/measure overhead (100+ FPS救场!)
// - Normal Centers Mode: Full Scoped Color Grading + Split Compare + 4 Measure Temporary Views + CSG Scope Tint + Depth Occlusion!

struct SplatBaseGeom {
    float px;
    float py;
    float pz;
    uint rgba8;
    uint scale_xy_f16;
    uint scale_z_qw_f16;
    uint quat_xy_f16;
    uint quat_z_shlabel;
};

layout(std430, set = 0, binding = 0) readonly buffer BaseGeomBuf {
    SplatBaseGeom geom[];
};

layout(std430, set = 0, binding = 1) readonly buffer StateObjBuf {
    uint state_obj[];
};

layout(std140, set = 0, binding = 2) uniform FrameParams {
    mat4 view_mat;
    mat4 proj_mat;
    vec4 cam_pos_near;
    vec4 viewport_info;
    vec4 depth_params;
    uvec4 counts_flags;
    vec4 split_and_misc;

    vec4 cg_levels;
    vec4 cg_out_light;
    vec4 cg_tones;
    vec4 cg_color;
    vec4 cg_tint_lut;
    vec4 cg_hsl_h0;
    vec4 cg_hsl_h1;
    vec4 cg_hsl_s0;
    vec4 cg_hsl_s1;
    vec4 cg_hsl_l0;
    vec4 cg_hsl_l1;
    vec4 cg_pc_target;
    vec4 cg_pc_params;
    vec4 cg_pc_light;
    uvec4 cg_curve_lut[64];

    vec4 stage_light_dir;
    vec4 stage_light_col;

    mat4 obj_mats[64];
    uvec4 obj_flags[16];

    uvec4 csg_header;
    uvec4 csg_kinds[6];
    mat4  csg_inv_mats[24];
    uvec4 csg_ops[12];

    mat4  prev_view_proj;
    vec4  prev_view_z_row;
    vec4  prev_clip_z;
    vec4  prev_hiz_info;

    uvec4 measure_viz_header;
    vec4  measure_origin;
    vec4  measure_normal;
    vec4  measure_axis_u;
    vec4  measure_axis_v;
    vec4  measure_poly_bounds;
    vec4  measure_viz_params;
    vec4  measure_poly_packed[24];
} u;

layout(std140, set = 0, binding = 3) uniform CentersParams {
    mat4 view_proj;
    vec4 misc;  // x = point_size_px, y = y_flip, z = show_sel_tint, w = isolate_sel
    vec4 misc2; // x = safe_mode_fast (1.0 = skip grade/csg/measure), y = csg_tint_mix, z = sel_tint_mix, w = 0
} cu;

layout(set = 0, binding = 4) uniform sampler2D u_lut_tex;

layout(location = 0) out vec4 v_color;
layout(location = 1) out float v_ndc_z;

vec3 rgb2hsl(vec3 c) {
    float maxc = max(c.r, max(c.g, c.b));
    float minc = min(c.r, min(c.g, c.b));
    float l = 0.5 * (maxc + minc);
    float d = maxc - minc;
    float h = 0.0, s = 0.0;
    if (d > 1e-6) {
        s = (l < 0.5) ? (d / (maxc + minc)) : (d / (2.0 - maxc - minc));
        if (maxc == c.r) h = (c.g - c.b) / d + (c.g < c.b ? 6.0 : 0.0);
        else if (maxc == c.g) h = (c.b - c.r) / d + 2.0;
        else h = (c.r - c.g) / d + 4.0;
        h *= 0.16666667;
    }
    return vec3(h, s, l);
}

float hue2rgb(float p, float q, float t) {
    if (t < 0.0) t += 1.0;
    if (t > 1.0) t -= 1.0;
    if (t < 0.16666667) return p + (q - p) * 6.0 * t;
    if (t < 0.5) return q;
    if (t < 0.66666667) return p + (q - p) * (0.66666667 - t) * 6.0;
    return p;
}

vec3 hsl2rgb(vec3 hsl) {
    if (hsl.y < 1e-6) return vec3(hsl.z);
    float q = (hsl.z < 0.5) ? (hsl.z * (1.0 + hsl.y)) : (hsl.z + hsl.y - hsl.z * hsl.y);
    float p = 2.0 * hsl.z - q;
    return vec3(hue2rgb(p, q, hsl.x + 0.33333333), hue2rgb(p, q, hsl.x), hue2rgb(p, q, hsl.x - 0.33333333));
}

vec3 sample_lut_16(vec3 c) {
    vec3 sc = clamp(c, 0.0, 1.0) * 15.0;
    float b0 = floor(sc.b);
    float b1 = min(15.0, b0 + 1.0);
    float fb = sc.b - b0;
    float u0 = (b0 * 16.0 + sc.r + 0.5) / 256.0;
    float u1 = (b1 * 16.0 + sc.r + 0.5) / 256.0;
    float v  = (sc.g + 0.5) / 16.0;
    return mix(textureLod(u_lut_tex, vec2(u0, v), 0.0).rgb, textureLod(u_lut_tex, vec2(u1, v), 0.0).rgb, fb);
}

vec4 fetch_curve_entry(uint idx) {
    return unpackUnorm4x8(u.cg_curve_lut[idx >> 2u][idx & 3u]);
}

vec3 apply_tone_curve(vec3 c) {
    vec3 f = clamp(c, 0.0, 1.0) * 255.0;
    uvec3 i0 = uvec3(floor(f));
    uvec3 i1 = min(uvec3(255u), i0 + uvec3(1u));
    vec3 t = f - vec3(i0);
    float rr = mix(fetch_curve_entry(i0.r).g, fetch_curve_entry(i1.r).g, t.r);
    float gg = mix(fetch_curve_entry(i0.g).b, fetch_curve_entry(i1.g).b, t.g);
    float bb = mix(fetch_curve_entry(i0.b).a, fetch_curve_entry(i1.b).a, t.b);

    vec3 fm = clamp(vec3(rr, gg, bb), 0.0, 1.0) * 255.0;
    uvec3 m0 = uvec3(floor(fm));
    uvec3 m1 = min(uvec3(255u), m0 + uvec3(1u));
    vec3 tm = fm - vec3(m0);
    return vec3(
        mix(fetch_curve_entry(m0.r).r, fetch_curve_entry(m1.r).r, tm.r),
        mix(fetch_curve_entry(m0.g).r, fetch_curve_entry(m1.g).r, tm.g),
        mix(fetch_curve_entry(m0.b).r, fetch_curve_entry(m1.b).r, tm.b)
    );
}

vec4 apply_color_grade(vec3 rgb, float alpha) {
    float expGain = exp2(u.cg_levels.w);
    float bp = u.cg_levels.x;
    float wp = u.cg_levels.y;
    float invSpan = 1.0 / max(0.001, wp - bp);
    float temp = u.cg_color.x;
    float ts = u.cg_color.y;
    vec3 tint = u.cg_tint_lut.xyz * vec3(1.0 + ts * 0.22, 1.0 - ts * 0.45, 1.0 + ts * 0.22);
    vec3 scaleRgb = vec3(expGain * invSpan) * tint * vec3(1.0 + temp, 1.0, 1.0 - temp);
    vec3 c = (rgb - vec3(bp)) * scaleRgb + vec3(u.cg_pc_light.y);
    c = (c - vec3(0.5)) * u.cg_out_light.z + vec3(0.5);
    if (dot(abs(u.cg_tones), vec4(1.0)) > 1e-4) {
        float lum = clamp(dot(c, vec3(0.299, 0.587, 0.114)), 0.0, 1.0);
        float invL = 1.0 - lum;
        float shW = invL * invL;
        float hiW = lum * lum;
        c += vec3(u.cg_tones.y * 0.34 * shW + u.cg_tones.x * 0.34 * hiW + u.cg_tones.w * 0.28 * (shW * invL) + u.cg_tones.z * 0.28 * (hiW * lum));
    }
    if (abs(u.cg_color.z) > 1e-4) {
        float curSat = clamp(max(c.r, max(c.g, c.b)) - min(c.r, min(c.g, c.b)), 0.0, 1.0);
        float greyV = dot(c, vec3(0.299, 0.587, 0.114));
        c = mix(vec3(greyV), c, 1.0 + u.cg_color.z * (1.0 - curSat) * 0.85);
    }
    float grey = dot(c, vec3(0.299, 0.587, 0.114));
    c = clamp(mix(vec3(grey), c, u.cg_color.w), 0.0, 1.0);
    if (abs(u.cg_levels.z - 1.0) > 1e-3) {
        c = pow(max(c, vec3(1e-4)), vec3(1.0 / max(0.1, u.cg_levels.z)));
    }
    if (u.cg_pc_light.w > 0.5) c = apply_tone_curve(c);
    float hslSum = dot(abs(u.cg_hsl_h0), vec4(1.0)) + dot(abs(u.cg_hsl_h1), vec4(1.0))
                 + dot(abs(u.cg_hsl_s0), vec4(1.0)) + dot(abs(u.cg_hsl_s1), vec4(1.0))
                 + dot(abs(u.cg_hsl_l0), vec4(1.0)) + dot(abs(u.cg_hsl_l1), vec4(1.0));
    if (hslSum > 1e-4) {
        const float centers[8] = float[8](0.0, 30.0/360.0, 60.0/360.0, 120.0/360.0, 165.0/360.0, 220.0/360.0, 275.0/360.0, 315.0/360.0);
        const float hwidths[8] = float[8](20.0/360.0, 20.0/360.0, 20.0/360.0, 25.0/360.0, 20.0/360.0, 25.0/360.0, 20.0/360.0, 20.0/360.0);
        vec3 hsl = rgb2hsl(c);
        float tw = 0.0, sh = 0.0, ss = 0.0, sl = 0.0;
        for (int i = 0; i < 8; ++i) {
            float d = abs(hsl.x - centers[i]); d = min(d, 1.0 - d);
            if (d < hwidths[i]) {
                float t = 1.0 - d / hwidths[i]; float w = t * t * (3.0 - 2.0 * t);
                tw += w;
                sh += w * ((i < 4) ? u.cg_hsl_h0[i] : u.cg_hsl_h1[i - 4]);
                ss += w * ((i < 4) ? u.cg_hsl_s0[i] : u.cg_hsl_s1[i - 4]);
                sl += w * ((i < 4) ? u.cg_hsl_l0[i] : u.cg_hsl_l1[i - 4]);
            }
        }
        if (tw > 1e-4) {
            float invW = 1.0 / tw;
            c = hsl2rgb(vec3(fract(hsl.x + sh * invW), clamp(hsl.y + ss * invW, 0.0, 1.0), clamp(hsl.z + sl * invW, 0.0, 1.0)));
        }
    }
    if (u.cg_pc_target.w > 0.5) {
        vec3 hsl = rgb2hsl(c);
        float dh = abs(hsl.x - u.cg_pc_target.x); dh = min(dh, 1.0 - dh);
        float hw = max(0.015, u.cg_pc_params.x * 0.36);
        float wh = smoothstep(0.0, 1.0, 1.0 - dh / hw);
        float satTol = 0.14 + u.cg_pc_params.y * 0.86;
        float ws = smoothstep(0.0, 1.0, 1.0 - max(0.0, abs(hsl.y - u.cg_pc_target.y) - satTol * 0.32) / (satTol * 0.68 + 1e-4));
        float lumTol = 0.18 + u.cg_pc_params.y * 0.82;
        float wl = smoothstep(0.0, 1.0, 1.0 - max(0.0, abs(hsl.z - u.cg_pc_target.z) - lumTol * 0.32) / (lumTol * 0.68 + 1e-4));
        float wpc = wh * ws * wl;
        if (u.cg_pc_target.w > 1.5) {
            c = mix(vec3(dot(c, vec3(0.299, 0.587, 0.114)) * 0.45), c, wpc);
        } else if (wpc > 1e-4) {
            c = hsl2rgb(vec3(fract(hsl.x + u.cg_pc_params.z * wpc), clamp(hsl.y + u.cg_pc_params.w * wpc, 0.0, 1.0), clamp(hsl.z + u.cg_pc_light.x * wpc, 0.0, 1.0)));
        }
    }
    if (u.cg_tint_lut.w > 1e-4) c = mix(c, sample_lut_16(c), clamp(u.cg_tint_lut.w, 0.0, 1.0));
    if (abs(u.cg_out_light.x) > 1e-4 || abs(u.cg_out_light.y - 1.0) > 1e-4) {
        c = vec3(u.cg_out_light.x) + clamp(c, 0.0, 1.0) * (u.cg_out_light.y - u.cg_out_light.x);
    }
    return vec4(clamp(c, 0.0, 1.0), clamp(alpha * u.cg_out_light.w, 0.0, 1.0));
}

bool eval_csg_world(vec3 wp) {
    uint prim_cnt = u.csg_header.x;
    uint op_cnt = u.csg_header.y;
    if (prim_cnt == 0u || op_cnt == 0u) return false;
    bool st[16];
    int sp = 0;
    for (uint i = 0u; i < op_cnt && i < 48u; ++i) {
        uint packed = u.csg_ops[i >> 2u][i & 3u];
        uint op = packed & 3u;
        if (op == 0u) {
            uint idx = packed >> 2u;
            if (idx < prim_cnt && idx < 24u) {
                vec3 p = (u.csg_inv_mats[idx] * vec4(wp, 1.0)).xyz;
                uint kind = u.csg_kinds[idx >> 2u][idx & 3u];
                bool hit = false;
                if (kind == 0u) hit = abs(p.x) <= 1.0 && abs(p.y) <= 1.0 && abs(p.z) <= 1.0;
                else if (kind == 1u) hit = dot(p, p) <= 1.0;
                else if (kind == 2u) hit = (p.x * p.x + p.z * p.z) <= 1.0 && abs(p.y) <= 1.0;
                else if (kind == 3u) hit = p.z >= 0.0;
                else if (kind == 4u) hit = p.z <= 0.0;
                if (sp < 16) st[sp++] = hit;
            }
        } else if (sp >= 2) {
            bool b = st[--sp];
            bool a = st[--sp];
            if (op == 1u) st[sp++] = a || b;
            else if (op == 2u) st[sp++] = a && !b;
            else st[sp++] = a && b;
        }
    }
    bool inside = (sp > 0) ? st[sp - 1] : false;
    return (u.csg_header.w != 0u) ? !inside : inside;
}

vec2 fetch_measure_vertex(uint idx) {
    vec4 packed = u.measure_poly_packed[idx >> 1u];
    return ((idx & 1u) == 0u) ? packed.xy : packed.zw;
}

bool point_in_measure_poly(vec2 p) {
    uint cnt = u.measure_viz_header.y;
    if (cnt < 3u) return false;
    if (p.x < u.measure_poly_bounds.x || p.x > u.measure_poly_bounds.z ||
        p.y < u.measure_poly_bounds.y || p.y > u.measure_poly_bounds.w) return false;
    int wn = 0;
    vec2 vPrev = fetch_measure_vertex(cnt - 1u);
    for (uint i = 0u; i < 48u; ++i) {
        if (i >= cnt) break;
        vec2 vCur = fetch_measure_vertex(i);
        if (vPrev.y <= p.y) {
            if (vCur.y > p.y && (vCur.x - vPrev.x) * (p.y - vPrev.y) - (p.x - vPrev.x) * (vCur.y - vPrev.y) > 0.0) wn++;
        } else {
            if (vCur.y <= p.y && (vCur.x - vPrev.x) * (p.y - vPrev.y) - (p.x - vPrev.x) * (vCur.y - vPrev.y) < 0.0) wn--;
        }
        vPrev = vCur;
    }
    return wn != 0;
}

vec3 height_heatmap_ramp(float t) {
    float x = clamp(t, 0.0, 1.0);
    vec3 c0 = vec3(0.11, 0.34, 0.96), c1 = vec3(0.06, 0.78, 0.92), c2 = vec3(0.20, 0.86, 0.36), c3 = vec3(0.98, 0.82, 0.14), c4 = vec3(0.96, 0.18, 0.16);
    if (x < 0.25) return mix(c0, c1, x * 4.0);
    if (x < 0.50) return mix(c1, c2, (x - 0.25) * 4.0);
    if (x < 0.75) return mix(c2, c3, (x - 0.50) * 4.0);
    return mix(c3, c4, (x - 0.75) * 4.0);
}

vec4 apply_measure_viz_override(vec3 col, float a, vec3 world_pos) {
    uint mode = u.measure_viz_header.x;
    if (mode == 0u || u.measure_viz_header.y < 3u) return vec4(col, a);
    vec3 rel = world_pos - u.measure_origin.xyz;
    vec2 uv = vec2(dot(rel, u.measure_axis_u.xyz), dot(rel, u.measure_axis_v.xyz));
    if (!point_in_measure_poly(uv)) return vec4(col, a);
    float h = dot(rel, u.measure_normal.xyz);
    float maxH = max(0.02, u.measure_viz_params.x);
    if (h < -maxH * 0.22) return vec4(col, a);
    if (mode == 1u) return vec4(col, a * u.measure_viz_params.y);
    if (mode == 2u) return vec4(mix(col, height_heatmap_ramp(h / maxH), 0.78), a);
    if (mode == 3u) return vec4(col, a * u.measure_viz_params.z);
    return vec4(col, a);
}

void main() {
    uint idx = gl_VertexIndex;
    uint st = state_obj[idx];
    uint flags = st & 0xFFu;
    if ((flags & 6u) != 0u) {
        gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
        gl_PointSize = 0.0;
        v_color = vec4(0.0);
        v_ndc_z = 0.0;
        return;
    }

    uint obj_id = min((st >> 8u) & 0xFFFFu, 63u);
    uint o_flag = u.obj_flags[obj_id >> 2u][obj_id & 3u];
    if ((o_flag & 1u) == 0u || (cu.misc.w > 0.5 && (flags & 1u) == 0u)) {
        gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
        gl_PointSize = 0.0;
        v_color = vec4(0.0);
        v_ndc_z = 0.0;
        return;
    }

    SplatBaseGeom g = geom[idx];
    vec3 wp = vec3(g.px, g.py, g.pz);
    if ((o_flag & 2u) != 0u) {
        wp = (u.obj_mats[obj_id] * vec4(wp, 1.0)).xyz;
    }

    vec4 clip = cu.view_proj * vec4(wp, 1.0);
    float inv_w = (abs(clip.w) > 1e-6) ? (1.0 / clip.w) : 1.0;
    vec3 ndc = clip.xyz * inv_w;
    clip.y *= cu.misc.y;
    gl_Position = clip;
    gl_PointSize = max(1.0, cu.misc.x);
    v_ndc_z = ndc.z;

    vec4 rgba = unpackUnorm4x8(g.rgba8);
    if (rgba.a < 0.02) {
        gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
        gl_PointSize = 0.0;
        v_color = vec4(0.0);
        v_ndc_z = 0.0;
        return;
    }
    vec3 col = rgba.rgb;
    float alpha = 1.0;
    uint global_flags = u.counts_flags.z;

    if (cu.misc2.x < 0.5) {
        bool split_on = (global_flags & 64u) != 0u;
        bool is_raw_side = split_on && (ndc.x < u.split_and_misc.x);
        bool sel_scoped_grade = (global_flags & 4096u) != 0u;
        bool in_grade_scope = sel_scoped_grade ? ((flags & 1u) != 0u) : ((o_flag & 4u) != 0u);
        if ((global_flags & 16u) != 0u && !is_raw_side && in_grade_scope) {
            vec4 graded = apply_color_grade(col, alpha);
            col = graded.rgb;
            alpha = graded.a;
        }
        if (u.measure_viz_header.x != 0u) {
            vec4 mv = apply_measure_viz_override(col, alpha, wp);
            col = mv.rgb;
            alpha = mv.a;
        }
        if ((global_flags & 32u) != 0u && u.csg_header.z != 0u) {
            if (eval_csg_world(wp)) {
                col = mix(col, vec3(0.18, 0.78, 0.98), max(0.32, cu.misc2.y));
            }
        }
    }

    if ((flags & 1u) != 0u && cu.misc.z > 0.5) {
        col = mix(col, vec3(1.0, 0.56, 0.12), max(0.72, cu.misc2.z));
    }
    v_color = vec4(col, alpha);
}
