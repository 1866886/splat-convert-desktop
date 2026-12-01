#pragma once

#include <cstdint>
#include <cmath>
#include <cstring>
#include <algorithm>
#include <vector>
#include <string>

namespace splat {

static constexpr float kShC0 = 0.28209479177387814f;
static constexpr uint32_t kMaxObjects = 64u;
static constexpr uint32_t kMaxCsgPrims = 24u;
static constexpr uint32_t kMaxCsgOps = 48u;

enum PointFlag : uint32_t {
    FLAG_SELECTED = 1u,
    FLAG_DELETED  = 2u,
    FLAG_HIDDEN   = 4u,
    FLAG_LOCKED   = 8u,
};

enum ShStorageMode : uint32_t {
    SH_MODE_NONE        = 0u,
    SH_MODE_SOG_PALETTE = 1u, // SOG v2: centroid table FP16 packed, index in quat_z_shlabel >> 16
    SH_MODE_PLY_INT8    = 2u, // PLY/SPZ: 48 int8 (12 uint32) per splat scaled by ply_sh_scale
};

enum RenderProfile : uint32_t {
    PROFILE_EDIT  = 0u,
    PROFILE_STAGE = 1u,
    PROFILE_SAFE  = 2u,
};

enum DisplayMode : uint32_t {
    DISPLAY_SPLAT    = 0u,
    DISPLAY_CENTERS  = 1u,
    DISPLAY_RINGS    = 2u,
    DISPLAY_OVERDRAW = 3u,
};

// 32-byte compact base geometry — allocated ONCE and shared read-only across Edit & Stage profiles!
struct alignas(16) SplatBaseGeom {
    float px;
    float py;
    float pz;
    uint32_t rgba8;          // R8G8B8A8 (sRGB DC color + linear opacity)
    uint32_t scale_xy_f16;   // half2(log_sx, log_sy)
    uint32_t scale_z_qw_f16; // half2(log_sz, qw)
    uint32_t quat_xy_f16;    // half2(qx, qy)
    uint32_t quat_z_shlabel; // low16 = f16(qz), high16 = uint16 SOG shN palette label
};
static_assert(sizeof(SplatBaseGeom) == 32, "SplatBaseGeom must be strictly 32 bytes");

// 32-byte compact visible projected splat (2 x uvec4: -33.3% VRAM & bandwidth vs 48B!)
// Full FP32 NDC + Reverse-Z, FP16 oriented half-axes, FP16 HDR RGBA, 28-bit src_idx (up to 268M) + 4-bit flags.
struct alignas(16) ProjectedSplatGPU {
    float ndc_x;
    float ndc_y;
    float ndc_z;
    uint32_t axis1_f16;      // packHalf2x16(axis1_px)
    uint32_t axis2_f16;      // packHalf2x16(axis2_px)
    uint32_t col_rg_f16;     // packHalf2x16(color.rg)
    uint32_t col_ba_f16;     // packHalf2x16(vec2(color.b, alpha))
    uint32_t src_and_flags;  // low28 = src_idx, bits 28..31 = vis_flags
};
static_assert(sizeof(ProjectedSplatGPU) == 32, "ProjectedSplatGPU must be strictly 32 bytes");

// Exact std140 UBO layout matching splat_preprocess.comp FrameParams
struct alignas(16) FrameParamsUBO {
    float view_mat[16];
    float proj_mat[16];
    float cam_pos_near[4];
    float viewport_info[4];
    float depth_params[4];
    uint32_t counts_flags[4];
    float split_and_misc[4];

    // Camera-Raw color grade
    float cg_levels[4];
    float cg_out_light[4];
    float cg_tones[4];
    float cg_color[4];
    float cg_tint_lut[4];
    float cg_hsl_h0[4];
    float cg_hsl_h1[4];
    float cg_hsl_s0[4];
    float cg_hsl_s1[4];
    float cg_hsl_l0[4];
    float cg_hsl_l1[4];
    float cg_pc_target[4];
    float cg_pc_params[4];
    float cg_pc_light[4];        // w = curve_enabled (1.0 / 0.0)
    uint32_t cg_curve_lut[64][4]; // 256 packed RGBA8 entries: R=master RGB, G=Red, B=Green, A=Blue

    // Stage lighting
    float stage_light_dir[4];
    float stage_light_col[4];

    // Multi-object transforms
    float obj_mats[64][16];
    uint32_t obj_flags[16][4];

    // Analytical CSG RPN program
    uint32_t csg_header[4];
    uint32_t csg_kinds[6][4];
    float csg_inv_mats[24][16];
    uint32_t csg_ops[12][4];

    // Tier 2c: SuperSplat Temporal Hi-Z Occlusion Culling (previous frame reprojection params)
    float prev_view_proj[16];
    float prev_view_z_row[4]; // Row 2 of prev_view: prev_depth = -dot(prev_view_z_row, vec4(world_pos, 1))
    float prev_clip_z[4];     // x = p22, y = p32, z = is_ortho, w = prev_y_flip
    float prev_hiz_info[4];   // x = prev_w, y = prev_hiz_h, z = prev_fx, w = enabled (1.0 / 0.0)

    // Non-destructive 3DGS Heap Measurement Temporary View Modes (1:1 V1.9 splat-shaders.js:157-268)
    // mode: 0=Standard, 1=Translucent X-Ray, 2=Height Heatmap (Blue->Red), 3=Mesh/Wireframe Compare
    uint32_t measure_viz_header[4];   // x = mode (0..3), y = poly_count (0..48), z = 0, w = 0
    float measure_origin[4];          // xyz = basePlane.origin
    float measure_normal[4];          // xyz = basePlane.normal
    float measure_axis_u[4];          // xyz = basePlane.u
    float measure_axis_v[4];          // xyz = basePlane.v
    float measure_poly_bounds[4];     // (minU, minV, maxU, maxV)
    float measure_viz_params[4];      // (maxHeight, translucentAlpha=0.30, gridGhostAlpha=0.06, 0)
    float measure_poly_packed[24][4]; // up to 48 (u, v) vertices packed 2 per vec4
};

struct alignas(16) CentersParamsUBO {
    float view_proj[16];
    float misc[4];
    float misc2[4];
};

struct alignas(16) SelectParamsUBO {
    float view_proj[16];
    float viewport_and_mode[4];
    float shape_params[4];
    float filter_color[4];
    uint32_t counts[4];
    float mask_info[4];
    float obj_mats[64][16];
    uint32_t obj_flags[16][4];
    uint32_t csg_header[4];
    uint32_t csg_kinds[6][4];
    float csg_inv_mats[24][16];
    uint32_t csg_ops[12][4];
};

// 32-byte conservative 256-splat chunk bounds for PocketSplat-style GPU Chunk Frustum & Size Culling
// Computed in original point order — NEVER reorders points (100% sourceIndex invariant!).
struct alignas(16) SplatChunkBounds {
    float min_x, min_y, min_z, max_radius;
    float max_x, max_y, max_z, max_scale;
};
static_assert(sizeof(SplatChunkBounds) == 32, "SplatChunkBounds must be strictly 32 bytes");

struct alignas(16) ChunkCullUBO {
    float view_obj0[16];
    float proj_view_obj0[16];
    float focal_and_limits[4];
    float cull_params[4];
    uint32_t counts[4];
};

// Exact std140 UBO layout matching composite_to_scene.comp (includes analytical pre-splat infinite XZ ground grid)
struct alignas(16) CompositeParamsUBO {
    float params[4];        // x = width, y = height, z = exposure_mul, w = split_x_px
    float cam_pos_grid[4];  // xyz = cam_pos, w = grid_enabled (1.0 / 0.0)
    float cam_right[4];     // xyz = basis.x, w = is_ortho (1.0 / 0.0)
    float cam_up[4];        // xyz = basis.y, w = y_flip (+1.0 / -1.0)
    float cam_back[4];      // xyz = basis.z (+Z camera axis; forward = -cam_back), w = has_splats (1.0 / 0.0)
    float proj_xy[4];       // x = p00, y = p11, z = p20 (persp) or p30 (ortho), w = p21 (persp) or p31 (ortho)
    float proj_zw[4];       // x = p22, y = p32, z = p23, w = p33
    float grid_params[4];   // x = grid_level (-2..5), y = grid_frac [0..1], z = fade_dist, w = ref_scale
};

struct SplatAssetData {
    std::string source_path;
    std::string format;           // "ply", "sog", "spz", "splat", "sgc3"
    std::string sha256;           // Streaming SHA-256 fingerprint of immutable source file
    uint32_t point_count = 0;
    uint32_t sh_degree = 0;       // 0..3
    ShStorageMode sh_mode = SH_MODE_NONE;
    uint32_t sh_palette_count = 0;
    uint32_t sh_palette_stride_words = 24; // 24 uint32 = 48 halfs per centroid
    float ply_sh_scale = 1.0f;    // Max abs SH coeff for PLY/SPZ int8 dequantization

    float bounds_min[3] = {0, 0, 0};
    float bounds_max[3] = {0, 0, 0};
    float core_bounds_min[3] = {0, 0, 0}; // 2%-98% trimmed core bounds (immune to rogue floaters!)
    float core_bounds_max[3] = {0, 0, 0};

    std::vector<SplatBaseGeom> geom;
    std::vector<uint32_t> sh_words; // Compact quantized SH (either SOG FP16 palette OR PLY int8)
    std::vector<SplatChunkBounds> chunks; // 256-splat conservative chunk AABBs for GPU coarse culling
    std::vector<uint32_t> render_order;   // Optional Morton render_idx -> sourceIndex map for spatially unordered PLY/SPZ (empty if already coherent like SOG)
};

// Fast IEEE 754 float32 <-> float16 helpers
inline uint16_t float_to_half(float val) {
    if (!std::isfinite(val)) return 0u;
    uint32_t x = 0;
    std::memcpy(&x, &val, 4);
    const uint32_t sign = (x >> 16) & 0x8000u;
    const int32_t exp = static_cast<int32_t>((x >> 23) & 0xFFu) - 112;
    uint32_t mant = x & 0x007FFFFFu;
    if (exp <= 0) {
        if (exp < -10) return static_cast<uint16_t>(sign);
        mant = (mant | 0x00800000u) >> (1 - exp);
        return static_cast<uint16_t>(sign | ((mant + 0x00001000u) >> 13));
    }
    if (exp >= 31) return static_cast<uint16_t>(sign | 0x7BFFu);
    // CRITICAL: Must ADD (+) rounding carry into exponent, NEVER bitwise-OR (|)!
    // With '|', odd exponents with mant >= 0x7FF000 (e.g. -7.998106 in 展览馆 scales codebook[118])
    // dropped the carry and snapped to -4.000 instead of -8.000 -> 54.5x spike along thin normal axis!
    uint32_t rounded = (static_cast<uint32_t>(exp) << 10) + ((mant + 0x00001000u) >> 13);
    if (rounded >= 0x7C00u) rounded = 0x7BFFu; // Clamp overflow to max finite FP16 (65504.0), never Inf
    return static_cast<uint16_t>(sign | rounded);
}

inline float half_to_float(uint16_t h) {
    const uint32_t sign = (static_cast<uint32_t>(h & 0x8000u)) << 16;
    const uint32_t exp  = (h >> 10) & 0x1Fu;
    const uint32_t mant = h & 0x03FFu;
    uint32_t out = 0;
    if (exp == 0) {
        if (mant == 0) {
            out = sign;
        } else {
            float f = static_cast<float>(mant) / 1024.0f * (1.0f / 16384.0f);
            return sign ? -f : f;
        }
    } else if (exp == 31) {
        out = sign | 0x7F800000u | (mant << 13);
    } else {
        out = sign | ((exp + 112u) << 23) | (mant << 13);
    }
    float res = 0.0f;
    std::memcpy(&res, &out, 4);
    return res;
}

inline uint32_t pack_half2(uint16_t lo, uint16_t hi) {
    return static_cast<uint32_t>(lo) | (static_cast<uint32_t>(hi) << 16);
}

inline uint32_t pack_half2f(float a, float b) {
    return pack_half2(float_to_half(a), float_to_half(b));
}

inline uint8_t clamp_u8(float v) {
    if (!std::isfinite(v) || v <= 0.0f) return 0u;
    if (v >= 1.0f) return 255u;
    return static_cast<uint8_t>(std::lround(v * 255.0f));
}

inline uint32_t pack_rgba8(float r, float g, float b, float a) {
    return static_cast<uint32_t>(clamp_u8(r)) |
           (static_cast<uint32_t>(clamp_u8(g)) << 8) |
           (static_cast<uint32_t>(clamp_u8(b)) << 16) |
           (static_cast<uint32_t>(clamp_u8(a)) << 24);
}

inline void identity_mat4(float m[16]) {
    std::memset(m, 0, sizeof(float) * 16);
    m[0] = m[5] = m[10] = m[15] = 1.0f;
}

} // namespace splat
