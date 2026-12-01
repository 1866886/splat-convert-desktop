#pragma once

#include "splat_types.h"
#include <functional>
#include <string>

namespace splat {

struct ColorGradeParams {
    float black_point = 0.0f;
    float white_point = 1.0f;
    float gamma = 1.0f;
    float out_black = 0.0f;
    float out_white = 1.0f;
    bool light_enabled = true;
    bool color_enabled = true;
    bool hsl_enabled = true;
    bool lut_enabled = true;
    bool curve_enabled = false;
    uint32_t curve_lut[256] = {};
    float exposure = 0.0f;
    float brightness = 0.0f;
    float contrast = 1.0f;
    float highlights = 0.0f;
    float shadows = 0.0f;
    float whites = 0.0f;
    float blacks = 0.0f;
    float transparency = 1.0f;
    float temperature = 0.0f;
    float tint_shift = 0.0f;
    float tint[3] = {1.0f, 1.0f, 1.0f};
    float vibrance = 0.0f;
    float saturation = 1.0f;
    float hsl_hue[8] = {};
    float hsl_sat[8] = {};
    float hsl_light[8] = {};
    bool pc_enabled = false;
    bool pc_visualize = false;
    float pc_target_hsl[3] = {0.0f, 0.5f, 0.5f};
    float pc_tolerance = 0.24f;
    float pc_color_range = 0.52f;
    float pc_hue = 0.0f;
    float pc_sat = 0.0f;
    float pc_light = 0.0f;
    float lut_intensity = 0.0f;
    std::vector<uint8_t> lut_rgba; // Optional 256x16x4
};

// Compute streaming SHA-256 hex digest of an on-disk file without loading it all into RAM
std::string compute_file_sha256(const std::string &utf8_path, std::string &out_error);

// Fast unified loader supporting .ply, .sog (v2), .spz, .splat, .sgc3
bool load_splat_asset(const std::string &utf8_path, uint32_t max_sh_degree, SplatAssetData &out, std::string &out_error);

// Lossless streaming multi-threaded PLY exporter (when source is .ply, streams directly from source file
// with ZERO re-quantization loss; when source is .sog/.spz, reconstructs standard 3DGS binary PLY).
// Supports soft-deletion mask, per-object matrices, color grade baking, and appended inpaint splats.
// Atomic .tmp write + rename with writable-directory guard.
bool export_splat_ply(
    const SplatAssetData &asset,
    const std::vector<uint32_t> &state_obj,
    const float obj_mats[64][16],
    const uint32_t obj_visible_mask[64],
    const std::vector<SplatBaseGeom> &extra_splats,
    const std::vector<uint32_t> &extra_state_obj,
    const ColorGradeParams *grade_opt,
    bool apply_grade,
    const uint32_t obj_grade_mask[64],
    bool grade_selection_only,
    uint32_t export_sh_degree,
    const std::string &out_utf8_path,
    uint32_t &out_written_count,
    std::string &out_error);

// Native SPZ v2/v3 exporter (compressed gzip payload)
bool export_splat_spz(
    const SplatAssetData &asset,
    const std::vector<uint32_t> &state_obj,
    const float obj_mats[64][16],
    const uint32_t obj_visible_mask[64],
    const std::vector<SplatBaseGeom> &extra_splats,
    const std::vector<uint32_t> &extra_state_obj,
    const ColorGradeParams *grade_opt,
    bool apply_grade,
    const uint32_t obj_grade_mask[64],
    bool grade_selection_only,
    uint32_t export_sh_degree,
    const std::string &out_utf8_path,
    uint32_t &out_written_count,
    std::string &out_error);

// Exact CPU color grading matching V1.9 color-grade.js and splat_preprocess.comp bit-for-bit
void init_identity_curve_lut(uint32_t out_lut[256]);
void bake_curve_channel_256(const std::vector<std::pair<float, float>> &pts, uint8_t out_ch[256]);
void apply_color_grade_cpu(float &r, float &g, float &b, float &a, const ColorGradeParams &gpar, bool for_bake = false);
void apply_color_grade_sh_cpu(float &r, float &g, float &b, const ColorGradeParams &gpar);

} // namespace splat
