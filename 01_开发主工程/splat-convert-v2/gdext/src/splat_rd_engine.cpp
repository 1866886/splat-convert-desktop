#include "splat_rd_engine.h"
#include "splat_algorithms.h"
#include "splat_threading.h"

#include <godot_cpp/classes/rendering_server.hpp>
#include <godot_cpp/classes/rd_shader_spirv.hpp>
#include <godot_cpp/classes/rd_uniform.hpp>
#include <godot_cpp/classes/rd_texture_format.hpp>
#include <godot_cpp/classes/rd_texture_view.hpp>
#include <godot_cpp/classes/rd_sampler_state.hpp>
#include <godot_cpp/classes/rd_attachment_format.hpp>
#include <godot_cpp/classes/rd_pipeline_rasterization_state.hpp>
#include <godot_cpp/classes/rd_pipeline_multisample_state.hpp>
#include <godot_cpp/classes/rd_pipeline_depth_stencil_state.hpp>
#include <godot_cpp/classes/rd_pipeline_color_blend_state.hpp>
#include <godot_cpp/classes/rd_pipeline_color_blend_state_attachment.hpp>
#include <godot_cpp/classes/rd_pipeline_specialization_constant.hpp>
#include <godot_cpp/classes/uniform_set_cache_rd.hpp>
#include <godot_cpp/classes/file_access.hpp>
#include <godot_cpp/classes/resource_loader.hpp>
#include <godot_cpp/classes/texture2d.hpp>
#include <godot_cpp/classes/time.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/utility_functions.hpp>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstring>
#ifdef _MSC_VER
#include <intrin.h>
#endif
#if defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <dxgi1_4.h>
#include <ole2.h>
#include <shellapi.h>
#include <mutex>
#pragma comment(lib, "ole32.lib")
#pragma comment(lib, "shell32.lib")
#endif

using namespace godot;

namespace {

inline uint32_t ctz32(uint32_t v) {
#if defined(_MSC_VER)
    unsigned long idx = 0;
    _BitScanForward(&idx, v);
    return uint32_t(idx);
#else
    return uint32_t(__builtin_ctz(v));
#endif
}

inline uint32_t ctz64(uint64_t v) {
#if defined(_MSC_VER) && defined(_M_X64)
    unsigned long idx = 0;
    _BitScanForward64(&idx, v);
    return uint32_t(idx);
#elif defined(__GNUC__) || defined(__clang__)
    return uint32_t(__builtin_ctzll(v));
#else
    uint32_t lo = uint32_t(v & 0xFFFFFFFFULL);
    return lo ? ctz32(lo) : (32u + ctz32(uint32_t(v >> 32u)));
#endif
}

inline uint64_t fnv1a_bytes(const void *data, size_t len, uint64_t h = 14695981039346656037ULL) {
    const uint8_t *p = static_cast<const uint8_t *>(data);
    for (size_t i = 0; i < len; ++i) {
        h ^= uint64_t(p[i]);
        h *= 1099511628211ULL;
    }
    return h;
}

template <typename T>
inline uint64_t fnv1a_pod(const T &v, uint64_t h) {
    return fnv1a_bytes(&v, sizeof(T), h);
}

std::atomic<SplatRDEngine *> g_active_engine{nullptr};
constexpr uint32_t kElementsPerBlock = 4096u;
constexpr uint32_t kDefaultMaxVisible = 8u * 1024u * 1024u; // 8M compacted visible splats (adaptively grows up to 16M)

Ref<RDUniform> make_ssbo_uniform(int32_t binding, const RID &buf) {
    Ref<RDUniform> u;
    u.instantiate();
    u->set_uniform_type(RenderingDevice::UNIFORM_TYPE_STORAGE_BUFFER);
    u->set_binding(binding);
    u->add_id(buf);
    return u;
}

Ref<RDUniform> make_ubo_uniform(int32_t binding, const RID &buf) {
    Ref<RDUniform> u;
    u.instantiate();
    u->set_uniform_type(RenderingDevice::UNIFORM_TYPE_UNIFORM_BUFFER);
    u->set_binding(binding);
    u->add_id(buf);
    return u;
}

Ref<RDUniform> make_sampler_tex_uniform(int32_t binding, const RID &sampler, const RID &tex) {
    Ref<RDUniform> u;
    u.instantiate();
    u->set_uniform_type(RenderingDevice::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE);
    u->set_binding(binding);
    u->add_id(sampler);
    u->add_id(tex);
    return u;
}

Ref<RDUniform> make_image_uniform(int32_t binding, const RID &tex) {
    Ref<RDUniform> u;
    u.instantiate();
    u->set_uniform_type(RenderingDevice::UNIFORM_TYPE_IMAGE);
    u->set_binding(binding);
    u->add_id(tex);
    return u;
}

TypedArray<RDPipelineSpecializationConstant> make_spec_u32(int32_t id0, uint32_t v0, int32_t id1 = -1, uint32_t v1 = 0, int32_t id2 = -1, uint32_t v2 = 0) {
    TypedArray<RDPipelineSpecializationConstant> arr;
    Ref<RDPipelineSpecializationConstant> c0;
    c0.instantiate();
    c0->set_constant_id(id0);
    c0->set_value(int32_t(v0));
    arr.push_back(c0);
    if (id1 >= 0) {
        Ref<RDPipelineSpecializationConstant> c1;
        c1.instantiate();
        c1->set_constant_id(id1);
        c1->set_value(int32_t(v1));
        arr.push_back(c1);
    }
    if (id2 >= 0) {
        Ref<RDPipelineSpecializationConstant> c2;
        c2.instantiate();
        c2->set_constant_id(id2);
        c2->set_value(int32_t(v2));
        arr.push_back(c2);
    }
    return arr;
}

template <typename T>
PackedByteArray to_pba(const T &pod) {
    PackedByteArray a;
    a.resize(sizeof(T));
    std::memcpy(a.ptrw(), &pod, sizeof(T));
    return a;
}

template <typename T>
PackedByteArray vec_to_pba(const std::vector<T> &v) {
    PackedByteArray a;
    a.resize(int64_t(v.size() * sizeof(T)));
    if (!v.empty()) std::memcpy(a.ptrw(), v.data(), v.size() * sizeof(T));
    return a;
}

void write_transform_col_major(const Transform3D &xf, float out16[16]) {
    Vector3 c0 = xf.basis.get_column(0);
    Vector3 c1 = xf.basis.get_column(1);
    Vector3 c2 = xf.basis.get_column(2);
    Vector3 o = xf.origin;
    out16[0] = c0.x; out16[1] = c0.y; out16[2] = c0.z; out16[3] = 0.0f;
    out16[4] = c1.x; out16[5] = c1.y; out16[6] = c1.z; out16[7] = 0.0f;
    out16[8] = c2.x; out16[9] = c2.y; out16[10] = c2.z; out16[11] = 0.0f;
    out16[12] = o.x; out16[13] = o.y; out16[14] = o.z; out16[15] = 1.0f;
}

void write_proj_col_major(const Projection &p, float out16[16]) {
    out16[0]  = p.columns[0].x; out16[1]  = p.columns[0].y; out16[2]  = p.columns[0].z; out16[3]  = p.columns[0].w;
    out16[4]  = p.columns[1].x; out16[5]  = p.columns[1].y; out16[6]  = p.columns[1].z; out16[7]  = p.columns[1].w;
    out16[8]  = p.columns[2].x; out16[9]  = p.columns[2].y; out16[10] = p.columns[2].z; out16[11] = p.columns[2].w;
    out16[12] = p.columns[3].x; out16[13] = p.columns[3].y; out16[14] = p.columns[3].z; out16[15] = p.columns[3].w;
}

void mul_mat4_col(const float a[16], const float b[16], float out[16]) {
    for (int col = 0; col < 4; ++col) {
        for (int row = 0; row < 4; ++row) {
            float s = 0.0f;
            for (int k = 0; k < 4; ++k) s += a[k * 4 + row] * b[col * 4 + k];
            out[col * 4 + row] = s;
        }
    }
}

void fill_identity_lut(std::vector<uint8_t> &lut) {
    lut.resize(256u * 16u * 4u);
    for (int g = 0; g < 16; ++g) {
        for (int b = 0; b < 16; ++b) {
            for (int r = 0; r < 16; ++r) {
                int x = b * 16 + r;
                size_t idx = size_t(g * 256 + x) * 4u;
                lut[idx + 0] = uint8_t(std::lround(r * 255.0f / 15.0f));
                lut[idx + 1] = uint8_t(std::lround(g * 255.0f / 15.0f));
                lut[idx + 2] = uint8_t(std::lround(b * 255.0f / 15.0f));
                lut[idx + 3] = 255u;
            }
        }
    }
}

} // anonymous namespace

void SplatRDEngine::_bind_methods() {
    ClassDB::bind_method(D_METHOD("set_as_active_instance", "active"), &SplatRDEngine::set_as_active_instance);
    ClassDB::bind_method(D_METHOD("set_session", "session"), &SplatRDEngine::set_session);
    ClassDB::bind_method(D_METHOD("get_session"), &SplatRDEngine::get_session);
    ClassDB::bind_method(D_METHOD("set_shader_dir", "dir"), &SplatRDEngine::set_shader_dir);

    ClassDB::bind_method(D_METHOD("set_render_profile", "profile"), &SplatRDEngine::set_render_profile);
    ClassDB::bind_method(D_METHOD("get_render_profile"), &SplatRDEngine::get_render_profile);
    ClassDB::bind_method(D_METHOD("set_display_mode", "mode"), &SplatRDEngine::set_display_mode);
    ClassDB::bind_method(D_METHOD("get_display_mode"), &SplatRDEngine::get_display_mode);
    ClassDB::bind_method(D_METHOD("set_active_sh_degree", "deg"), &SplatRDEngine::set_active_sh_degree);
    ClassDB::bind_method(D_METHOD("get_active_sh_degree"), &SplatRDEngine::get_active_sh_degree);
    ClassDB::bind_method(D_METHOD("set_min_splat_size", "px"), &SplatRDEngine::set_min_splat_size);
    ClassDB::bind_method(D_METHOD("get_min_splat_size"), &SplatRDEngine::get_min_splat_size);
    ClassDB::bind_method(D_METHOD("set_splat_scale", "mul"), &SplatRDEngine::set_splat_scale);
    ClassDB::bind_method(D_METHOD("set_opacity_multiplier", "mul"), &SplatRDEngine::set_opacity_multiplier);
    ClassDB::bind_method(D_METHOD("set_point_size", "px"), &SplatRDEngine::set_point_size);
    ClassDB::bind_method(D_METHOD("set_radial_sort", "enabled"), &SplatRDEngine::set_radial_sort);
    ClassDB::bind_method(D_METHOD("set_use_32bit_sort_key", "enabled"), &SplatRDEngine::set_use_32bit_sort_key);
    ClassDB::bind_method(D_METHOD("set_sort_backend", "backend"), &SplatRDEngine::set_sort_backend);
    ClassDB::bind_method(D_METHOD("get_sort_backend_name"), &SplatRDEngine::get_sort_backend_name);
    ClassDB::bind_method(D_METHOD("set_chunk_cull_enabled", "enabled"), &SplatRDEngine::set_chunk_cull_enabled);
    ClassDB::bind_method(D_METHOD("get_chunk_cull_enabled"), &SplatRDEngine::get_chunk_cull_enabled);
    ClassDB::bind_method(D_METHOD("set_hiz_occlusion_enabled", "enabled"), &SplatRDEngine::set_hiz_occlusion_enabled);
    ClassDB::bind_method(D_METHOD("get_hiz_occlusion_enabled"), &SplatRDEngine::get_hiz_occlusion_enabled);
    ClassDB::bind_method(D_METHOD("set_static_cache_enabled", "enabled"), &SplatRDEngine::set_static_cache_enabled);
    ClassDB::bind_method(D_METHOD("get_static_cache_enabled"), &SplatRDEngine::get_static_cache_enabled);
    ClassDB::bind_method(D_METHOD("invalidate_render_cache"), &SplatRDEngine::invalidate_render_cache);
    ClassDB::bind_method(D_METHOD("set_gpu_selection_enabled", "enabled"), &SplatRDEngine::set_gpu_selection_enabled);
    ClassDB::bind_method(D_METHOD("set_selection_footprint_scale", "scale"), &SplatRDEngine::set_selection_footprint_scale);
    ClassDB::bind_method(D_METHOD("get_selection_footprint_scale"), &SplatRDEngine::get_selection_footprint_scale);
    ClassDB::bind_method(D_METHOD("set_stochastic_alpha_mode", "mode"), &SplatRDEngine::set_stochastic_alpha_mode);
    ClassDB::bind_method(D_METHOD("set_camera_dragging", "dragging"), &SplatRDEngine::set_camera_dragging);
    ClassDB::bind_method(D_METHOD("set_show_selection_tint", "show"), &SplatRDEngine::set_show_selection_tint);
    ClassDB::bind_method(D_METHOD("set_isolate_selected", "isolate"), &SplatRDEngine::set_isolate_selected);
    ClassDB::bind_method(D_METHOD("set_split_compare", "enabled", "split_x_norm"), &SplatRDEngine::set_split_compare, DEFVAL(0.5f));
    ClassDB::bind_method(D_METHOD("set_csg_tint_enabled", "enabled"), &SplatRDEngine::set_csg_tint_enabled);
    ClassDB::bind_method(D_METHOD("set_grid_visible", "visible"), &SplatRDEngine::set_grid_visible);
    ClassDB::bind_method(D_METHOD("get_grid_visible"), &SplatRDEngine::get_grid_visible);
    ClassDB::bind_method(D_METHOD("set_grid_ref_distance", "dist"), &SplatRDEngine::set_grid_ref_distance);
    ClassDB::bind_method(D_METHOD("set_stage_lighting", "sun_dir", "sun_col", "blend", "exposure"), &SplatRDEngine::set_stage_lighting);

    ClassDB::bind_method(D_METHOD("set_color_grade_dict", "grade"), &SplatRDEngine::set_color_grade_dict);
    ClassDB::bind_method(D_METHOD("set_grade_target_objects", "obj_ids"), &SplatRDEngine::set_grade_target_objects);
    ClassDB::bind_method(D_METHOD("evaluate_pre_hsl_grade", "raw_color"), &SplatRDEngine::evaluate_pre_hsl_grade);
    ClassDB::bind_method(D_METHOD("load_lut_png", "path"), &SplatRDEngine::load_lut_png);
    ClassDB::bind_method(D_METHOD("clear_lut"), &SplatRDEngine::clear_lut);
    ClassDB::bind_method(D_METHOD("set_csg_program", "prim_kinds", "inv_mats16", "ops", "enabled", "invert"), &SplatRDEngine::set_csg_program);
    ClassDB::bind_method(D_METHOD("get_csg_program_dict"), &SplatRDEngine::get_csg_program_dict);
    ClassDB::bind_method(D_METHOD("set_measure_viz", "mode", "origin", "normal", "axis_u", "axis_v", "poly_uv", "poly_bounds_uv", "max_height", "translucent_alpha", "grid_ghost_alpha"), &SplatRDEngine::set_measure_viz, DEFVAL(0.30f), DEFVAL(0.06f));
    ClassDB::bind_method(D_METHOD("clear_measure_viz"), &SplatRDEngine::clear_measure_viz);

    ClassDB::bind_method(D_METHOD("run_gpu_selection", "mode", "bool_op", "cam_xform", "cam_proj", "viewport_size", "shape_params", "poly_verts", "filter_color", "tolerance", "visible_only", "mask_image", "record_history"), &SplatRDEngine::run_gpu_selection, DEFVAL(true));
    ClassDB::bind_method(D_METHOD("pick_splat_at_pixel", "pixel", "cam_xform", "cam_proj", "viewport_size"), &SplatRDEngine::pick_splat_at_pixel);
    ClassDB::bind_method(D_METHOD("pick_surface_at_pixel", "pixel", "cam_xform", "cam_proj", "viewport_size", "allow_soft_fallback"), &SplatRDEngine::pick_surface_at_pixel, DEFVAL(true));
    ClassDB::bind_method(D_METHOD("invalidate_pick_cache"), &SplatRDEngine::invalidate_pick_cache);
    ClassDB::bind_method(D_METHOD("compute_model_histogram", "bins"), &SplatRDEngine::compute_model_histogram, DEFVAL(64));
    ClassDB::bind_method(D_METHOD("capture_splat_image"), &SplatRDEngine::capture_splat_image);
    ClassDB::bind_method(
        D_METHOD("render_offscreen_view", "cam_xform", "cam_proj", "color_size", "pick_size", "hide_selection", "pick_alpha_thresh", "clear_color"),
        &SplatRDEngine::render_offscreen_view,
        DEFVAL(Vector2i(0, 0)), DEFVAL(true), DEFVAL(0.05f), DEFVAL(Color(0.086f, 0.094f, 0.114f, 1.0f)));
    ClassDB::bind_method(D_METHOD("get_render_stats"), &SplatRDEngine::get_render_stats);
    ClassDB::bind_static_method("SplatRDEngine", D_METHOD("apply_windows_dark_chrome", "hwnd"), &SplatRDEngine::apply_windows_dark_chrome, DEFVAL(int64_t(0)));
    ClassDB::bind_static_method("SplatRDEngine", D_METHOD("install_win32_drop_target", "hwnd"), &SplatRDEngine::install_win32_drop_target, DEFVAL(int64_t(0)));
    ClassDB::bind_static_method("SplatRDEngine", D_METHOD("uninstall_win32_drop_target"), &SplatRDEngine::uninstall_win32_drop_target);
    ClassDB::bind_static_method("SplatRDEngine", D_METHOD("poll_win32_drop_state"), &SplatRDEngine::poll_win32_drop_state);
    ClassDB::bind_static_method("SplatRDEngine", D_METHOD("query_system_telemetry"), &SplatRDEngine::query_system_telemetry);
    ClassDB::bind_method(D_METHOD("release_gpu_resources"), &SplatRDEngine::release_gpu_resources);
}

SplatRDEngine::SplatRDEngine() {
    fill_identity_lut(lut_rgba_);
}

SplatRDEngine::~SplatRDEngine() {
    if (g_active_engine.load() == this) {
        g_active_engine.store(nullptr);
    }
    release_gpu_resources();
}

SplatRDEngine *SplatRDEngine::get_active_instance() {
    return g_active_engine.load();
}

void SplatRDEngine::set_as_active_instance(bool p_active) {
    if (p_active) g_active_engine.store(this);
    else if (g_active_engine.load() == this) g_active_engine.store(nullptr);
}

void SplatRDEngine::set_session(const Ref<SplatEditSession> &p_session) {
    std::lock_guard<std::mutex> lk(mutex_);
    session_ = p_session;
    uploaded_asset_rev_ = 0;
    uploaded_state_rev_ = 0;
    has_valid_sort_cache_ = false;
    has_valid_image_cache_ = false;
    prev_hiz_valid_ = false;
    last_final_vals_ = RID();
    last_scene_depth_ = RID();
    invalidate_pick_caches_locked();
}

Ref<SplatEditSession> SplatRDEngine::get_session() const {
    std::lock_guard<std::mutex> lk(mutex_);
    return session_;
}

void SplatRDEngine::set_shader_dir(const String &p_dir) { std::lock_guard<std::mutex> lk(mutex_); shader_dir_ = p_dir; }
void SplatRDEngine::set_render_profile(int32_t p_profile) { std::lock_guard<std::mutex> lk(mutex_); render_profile_ = std::clamp(p_profile, 0, 2); }
void SplatRDEngine::set_display_mode(int32_t p_mode) { std::lock_guard<std::mutex> lk(mutex_); display_mode_ = std::clamp(p_mode, 0, 3); }
void SplatRDEngine::set_active_sh_degree(int32_t p_deg) { std::lock_guard<std::mutex> lk(mutex_); active_sh_degree_ = std::clamp(p_deg, 0, 3); }
void SplatRDEngine::set_min_splat_size(float p_px) { std::lock_guard<std::mutex> lk(mutex_); min_splat_size_ = std::clamp(p_px, 0.0f, 32.0f); need_counter_readback_ = true; }
void SplatRDEngine::set_splat_scale(float p_mul) { std::lock_guard<std::mutex> lk(mutex_); splat_scale_ = std::clamp(p_mul, 0.05f, 10.0f); }
void SplatRDEngine::set_opacity_multiplier(float p_mul) { std::lock_guard<std::mutex> lk(mutex_); opacity_mul_ = std::clamp(p_mul, 0.0f, 3.0f); }
void SplatRDEngine::set_point_size(float p_px) { std::lock_guard<std::mutex> lk(mutex_); point_size_ = std::clamp(p_px, 1.0f, 16.0f); }
void SplatRDEngine::set_radial_sort(bool p_enabled) { std::lock_guard<std::mutex> lk(mutex_); radial_sort_ = p_enabled; }
void SplatRDEngine::set_use_32bit_sort_key(bool p_enabled) { std::lock_guard<std::mutex> lk(mutex_); use_32bit_key_ = p_enabled; }
void SplatRDEngine::set_sort_backend(int32_t p_backend) { std::lock_guard<std::mutex> lk(mutex_); sorter_.set_backend(p_backend); }
String SplatRDEngine::get_sort_backend_name() const { std::lock_guard<std::mutex> lk(mutex_); return sorter_.get_active_backend_name(); }
void SplatRDEngine::set_chunk_cull_enabled(bool p_enabled) { std::lock_guard<std::mutex> lk(mutex_); chunk_cull_enabled_ = p_enabled; has_valid_sort_cache_ = false; has_valid_image_cache_ = false; }
void SplatRDEngine::set_hiz_occlusion_enabled(bool p_enabled) { std::lock_guard<std::mutex> lk(mutex_); hiz_occlusion_enabled_ = p_enabled; prev_hiz_valid_ = false; has_valid_sort_cache_ = false; has_valid_image_cache_ = false; }
void SplatRDEngine::set_static_cache_enabled(bool p_enabled) { std::lock_guard<std::mutex> lk(mutex_); static_cache_enabled_ = p_enabled; if (!p_enabled) { has_valid_sort_cache_ = false; has_valid_image_cache_ = false; } }
void SplatRDEngine::invalidate_render_cache() { std::lock_guard<std::mutex> lk(mutex_); render_cache_nonce_++; depth_cache_dirty_ = true; has_valid_image_cache_ = false; invalidate_pick_caches_locked(); }
void SplatRDEngine::invalidate_pick_cache() { std::lock_guard<std::mutex> lk(mutex_); invalidate_pick_caches_locked(); }
void SplatRDEngine::invalidate_pick_caches_locked() {
    pick_cache_primary_.sig = 0; pick_cache_primary_.pw = 0; pick_cache_primary_.ph = 0; pick_cache_primary_.id_grid.clear();
    pick_cache_fallback_.sig = 0; pick_cache_fallback_.pw = 0; pick_cache_fallback_.ph = 0; pick_cache_fallback_.id_grid.clear();
    pick_cache_soft_.sig = 0; pick_cache_soft_.pw = 0; pick_cache_soft_.ph = 0; pick_cache_soft_.id_grid.clear();
}
void SplatRDEngine::set_gpu_selection_enabled(bool p_enabled) { std::lock_guard<std::mutex> lk(mutex_); gpu_selection_enabled_ = p_enabled; }
void SplatRDEngine::set_selection_footprint_scale(float p_scale) { std::lock_guard<std::mutex> lk(mutex_); selection_footprint_scale_ = std::clamp(p_scale, 0.0f, 3.0f); }
void SplatRDEngine::set_stochastic_alpha_mode(int32_t p_mode) { std::lock_guard<std::mutex> lk(mutex_); stochastic_mode_ = std::clamp(p_mode, 0, 2); }
void SplatRDEngine::set_camera_dragging(bool p_dragging) { std::lock_guard<std::mutex> lk(mutex_); camera_dragging_ = p_dragging; }
void SplatRDEngine::set_show_selection_tint(bool p_show) { std::lock_guard<std::mutex> lk(mutex_); show_selection_tint_ = p_show; }
void SplatRDEngine::set_isolate_selected(bool p_isolate) { std::lock_guard<std::mutex> lk(mutex_); isolate_selected_ = p_isolate; }
void SplatRDEngine::set_split_compare(bool p_enabled, float p_split_x_norm) { std::lock_guard<std::mutex> lk(mutex_); split_compare_ = p_enabled; split_x_norm_ = std::clamp(p_split_x_norm, 0.05f, 0.95f); }
void SplatRDEngine::set_csg_tint_enabled(bool p_enabled) { std::lock_guard<std::mutex> lk(mutex_); csg_tint_enabled_ = p_enabled; }
void SplatRDEngine::set_grid_visible(bool p_visible) { std::lock_guard<std::mutex> lk(mutex_); show_grid_ = p_visible; }
void SplatRDEngine::set_grid_ref_distance(float p_dist) { std::lock_guard<std::mutex> lk(mutex_); grid_ref_dist_ = std::isfinite(p_dist) ? std::max(0.05f, p_dist) : 5.0f; }

void SplatRDEngine::set_stage_lighting(const Vector3 &p_sun_dir, const Color &p_sun_col, float p_blend, float p_exposure) {
    std::lock_guard<std::mutex> lk(mutex_);
    stage_sun_dir_ = p_sun_dir.normalized();
    stage_sun_col_ = p_sun_col;
    stage_lighting_blend_ = std::clamp(p_blend, 0.0f, 1.0f);
    stage_exposure_ = std::clamp(p_exposure, 0.1f, 8.0f);
}

void SplatRDEngine::set_color_grade_dict(const Dictionary &p_grade) {
    std::lock_guard<std::mutex> lk(mutex_);
    splat::ColorGradeParams g;
    g.black_point = float(double(p_grade.get("blackPoint", 0.0)));
    g.white_point = float(double(p_grade.get("whitePoint", 1.0)));
    g.gamma = float(double(p_grade.get("gamma", 1.0)));
    g.out_black = float(double(p_grade.get("outBlack", 0.0)));
    g.out_white = float(double(p_grade.get("outWhite", 1.0)));
    g.light_enabled = bool(p_grade.get("lightEnabled", true));
    g.color_enabled = bool(p_grade.get("colorEnabled", true));
    g.hsl_enabled = bool(p_grade.get("hslEnabled", true));
    g.lut_enabled = bool(p_grade.get("lutEnabled", true));
    g.exposure = float(double(p_grade.get("exposure", 0.0)));
    g.brightness = float(double(p_grade.get("brightness", 0.0)));
    g.contrast = float(double(p_grade.get("contrast", 1.0)));
    g.highlights = float(double(p_grade.get("highlights", 0.0)));
    g.shadows = float(double(p_grade.get("shadows", 0.0)));
    g.whites = float(double(p_grade.get("whites", 0.0)));
    g.blacks = float(double(p_grade.get("blacks", 0.0)));
    g.transparency = float(double(p_grade.get("transparency", 1.0)));
    g.temperature = float(double(p_grade.get("temperature", 0.0)));
    g.tint_shift = float(double(p_grade.get("tintShift", 0.0)));
    g.vibrance = float(double(p_grade.get("vibrance", 0.0)));
    g.saturation = float(double(p_grade.get("saturation", 1.0)));
    g.lut_intensity = float(double(p_grade.get("lutIntensity", 0.0)));
    splat::init_identity_curve_lut(g.curve_lut);
    g.curve_enabled = false;
    bool curve_flag = bool(p_grade.get("curveEnabled", true));
    if (curve_flag && p_grade.has("curveLut") && p_grade["curveLut"].get_type() == Variant::ARRAY) {
        Array cl = p_grade["curveLut"];
        if (cl.size() == 256) {
            bool non_id = false;
            for (int i = 0; i < 256; ++i) {
                uint32_t w = uint32_t(int64_t(cl[i]));
                g.curve_lut[i] = w;
                uint32_t idw = uint32_t(i) | (uint32_t(i) << 8) | (uint32_t(i) << 16) | (uint32_t(i) << 24);
                if (w != idw) non_id = true;
            }
            g.curve_enabled = non_id;
        }
    } else if (curve_flag && p_grade.has("curves") && p_grade["curves"].get_type() == Variant::DICTIONARY) {
        Dictionary cd = p_grade["curves"];
        const char *keys[4] = {"rgb", "r", "g", "b"};
        uint8_t ch[4][256];
        bool non_id = false;
        for (int c = 0; c < 4; ++c) {
            std::vector<std::pair<float, float>> pts;
            if (cd.has(keys[c]) && cd[keys[c]].get_type() == Variant::ARRAY) {
                Array a = cd[keys[c]];
                for (int i = 0; i < a.size(); ++i) {
                    if (a[i].get_type() == Variant::ARRAY) {
                        Array p = a[i];
                        if (p.size() >= 2) pts.emplace_back(float(double(p[0])), float(double(p[1])));
                    }
                }
            }
            splat::bake_curve_channel_256(pts, ch[c]);
            for (int i = 0; i < 256; ++i) if (ch[c][i] != uint8_t(i)) non_id = true;
        }
        for (int i = 0; i < 256; ++i) {
            g.curve_lut[i] = uint32_t(ch[0][i]) | (uint32_t(ch[1][i]) << 8) | (uint32_t(ch[2][i]) << 16) | (uint32_t(ch[3][i]) << 24);
        }
        g.curve_enabled = non_id;
    }

    auto read8 = [&](const char *k, float dst[8]) {
        if (p_grade.has(k) && p_grade[k].get_type() == Variant::ARRAY) {
            Array a = p_grade[k];
            for (int i = 0; i < 8 && i < a.size(); ++i) dst[i] = float(double(a[i]));
        }
    };
    read8("hslHue", g.hsl_hue);
    read8("hslSat", g.hsl_sat);
    read8("hslLight", g.hsl_light);

    if (p_grade.has("pointColor") && p_grade["pointColor"].get_type() == Variant::DICTIONARY) {
        Dictionary pc = p_grade["pointColor"];
        g.pc_enabled = bool(pc.get("enabled", false));
        g.pc_visualize = bool(pc.get("visualizeRange", false));
        g.pc_tolerance = float(double(pc.get("tolerance", 0.24)));
        g.pc_color_range = float(double(pc.get("colorRange", 0.52)));
        g.pc_hue = float(double(pc.get("hue", 0.0)));
        g.pc_sat = float(double(pc.get("sat", 0.0)));
        g.pc_light = float(double(pc.get("light", 0.0)));
        if (pc.has("targetHsl") && pc["targetHsl"].get_type() == Variant::ARRAY) {
            Array th = pc["targetHsl"];
            for (int i = 0; i < 3 && i < th.size(); ++i) g.pc_target_hsl[i] = float(double(th[i]));
        }
    }
    g.lut_rgba = lut_rgba_;
    grade_ = g;
    grade_modified_ = bool(p_grade.get("modified", true));
    has_valid_image_cache_ = false;
}

void SplatRDEngine::set_grade_target_objects(const PackedInt32Array &p_obj_ids) {
    std::lock_guard<std::mutex> lk(mutex_);
    grade_target_obj_ids_.clear();
    grade_target_obj_ids_.reserve(size_t(p_obj_ids.size()));
    for (int64_t i = 0; i < p_obj_ids.size(); ++i) {
        if (p_obj_ids[i] >= 0) grade_target_obj_ids_.push_back(uint32_t(p_obj_ids[i]));
    }
    has_valid_image_cache_ = false;
}

Color SplatRDEngine::evaluate_pre_hsl_grade(const Color &p_raw_color) const {
    std::lock_guard<std::mutex> lk(mutex_);
    if (!grade_modified_) return p_raw_color;
    splat::ColorGradeParams g = grade_;
    g.hsl_enabled = false;
    g.pc_enabled = false;
    g.lut_enabled = false;
    g.out_black = 0.0f;
    g.out_white = 1.0f;
    float r = p_raw_color.r, gr = p_raw_color.g, b = p_raw_color.b, a = p_raw_color.a;
    splat::apply_color_grade_cpu(r, gr, b, a, g, false);
    return Color(r, gr, b, a);
}

bool SplatRDEngine::load_lut_png(const String &p_path) {
    Ref<Image> img;
    if (p_path.begins_with("res://") && ResourceLoader::get_singleton() && ResourceLoader::get_singleton()->exists(p_path)) {
        Ref<Resource> res = ResourceLoader::get_singleton()->load(p_path);
        Ref<Texture2D> tex = res;
        if (tex.is_valid()) {
            img = tex->get_image();
            if (img.is_valid() && img->is_compressed()) img->decompress();
        }
    }
    if (img.is_null() || img->is_empty()) {
        PackedByteArray png_bytes = FileAccess::get_file_as_bytes(p_path);
        if (!png_bytes.is_empty()) {
            img.instantiate();
            if (img->load_png_from_buffer(png_bytes) != OK) img.unref();
        }
    }
    if (img.is_null() || img->is_empty()) {
        img = Image::load_from_file(p_path);
    }
    if (img.is_null() || img->is_empty()) return false;
    img->convert(Image::FORMAT_RGBA8);
    if (img->get_width() != 256 || img->get_height() != 16) img->resize(256, 16);
    PackedByteArray bytes = img->get_data();
    std::lock_guard<std::mutex> lk(mutex_);
    lut_rgba_.assign(bytes.ptr(), bytes.ptr() + bytes.size());
    grade_.lut_rgba = lut_rgba_;
    lut_dirty_ = true;
    lut_rev_++;
    return true;
}

void SplatRDEngine::clear_lut() {
    std::lock_guard<std::mutex> lk(mutex_);
    fill_identity_lut(lut_rgba_);
    grade_.lut_rgba = lut_rgba_;
    grade_.lut_intensity = 0.0f;
    lut_dirty_ = true;
    lut_rev_++;
}

void SplatRDEngine::set_csg_program(const PackedInt32Array &p_prim_kinds, const PackedFloat32Array &p_inv_mats16, const PackedInt32Array &p_ops, bool p_enabled, bool p_invert) {
    std::lock_guard<std::mutex> lk(mutex_);
    csg_enabled_ = p_enabled;
    csg_invert_ = p_invert;
    csg_prim_count_ = uint32_t(std::min<int64_t>(p_prim_kinds.size(), splat::kMaxCsgPrims));
    csg_op_count_ = uint32_t(std::min<int64_t>(p_ops.size(), splat::kMaxCsgOps));
    for (uint32_t i = 0; i < csg_prim_count_; ++i) {
        csg_kinds_[i] = uint32_t(p_prim_kinds[i]);
        if ((i + 1) * 16 <= uint32_t(p_inv_mats16.size())) {
            std::memcpy(csg_inv_mats_[i], p_inv_mats16.ptr() + i * 16, sizeof(float) * 16);
        }
    }
    for (uint32_t i = 0; i < csg_op_count_; ++i) {
        csg_ops_[i] = uint32_t(p_ops[i]);
    }
}

void SplatRDEngine::set_measure_viz(
    int32_t p_mode,
    const Vector3 &p_origin,
    const Vector3 &p_normal,
    const Vector3 &p_axis_u,
    const Vector3 &p_axis_v,
    const PackedVector2Array &p_poly_uv,
    const Vector4 &p_poly_bounds_uv,
    float p_max_height,
    float p_translucent_alpha,
    float p_grid_ghost_alpha) {
    std::lock_guard<std::mutex> lk(mutex_);
    if (p_mode <= 0 || p_poly_uv.size() < 3) {
        measure_viz_mode_ = 0u;
        measure_poly_count_ = 0u;
        has_valid_sort_cache_ = false;
        has_valid_image_cache_ = false;
        return;
    }
    uint32_t cnt = uint32_t(std::min<int64_t>(p_poly_uv.size(), 48));
    measure_viz_mode_ = uint32_t(std::clamp(p_mode, 0, 3));
    measure_poly_count_ = cnt;
    measure_origin_[0] = p_origin.x; measure_origin_[1] = p_origin.y; measure_origin_[2] = p_origin.z; measure_origin_[3] = 0.0f;
    measure_normal_[0] = p_normal.x; measure_normal_[1] = p_normal.y; measure_normal_[2] = p_normal.z; measure_normal_[3] = 0.0f;
    measure_axis_u_[0] = p_axis_u.x; measure_axis_u_[1] = p_axis_u.y; measure_axis_u_[2] = p_axis_u.z; measure_axis_u_[3] = 0.0f;
    measure_axis_v_[0] = p_axis_v.x; measure_axis_v_[1] = p_axis_v.y; measure_axis_v_[2] = p_axis_v.z; measure_axis_v_[3] = 0.0f;
    measure_poly_bounds_[0] = p_poly_bounds_uv.x;
    measure_poly_bounds_[1] = p_poly_bounds_uv.y;
    measure_poly_bounds_[2] = p_poly_bounds_uv.z;
    measure_poly_bounds_[3] = p_poly_bounds_uv.w;
    measure_viz_params_[0] = std::max(0.02f, p_max_height);
    measure_viz_params_[1] = std::clamp(p_translucent_alpha, 0.02f, 1.0f);
    measure_viz_params_[2] = std::clamp(p_grid_ghost_alpha, 0.01f, 1.0f);
    measure_viz_params_[3] = 0.0f;
    for (uint32_t s = 0; s < 24u; ++s) {
        uint32_t i0 = s * 2u;
        uint32_t i1 = i0 + 1u;
        Vector2 p0 = (i0 < cnt) ? p_poly_uv[i0] : Vector2(0.0f, 0.0f);
        Vector2 p1 = (i1 < cnt) ? p_poly_uv[i1] : Vector2(0.0f, 0.0f);
        measure_poly_packed_[s][0] = p0.x;
        measure_poly_packed_[s][1] = p0.y;
        measure_poly_packed_[s][2] = p1.x;
        measure_poly_packed_[s][3] = p1.y;
    }
    has_valid_sort_cache_ = false;
    has_valid_image_cache_ = false;
}

void SplatRDEngine::clear_measure_viz() {
    std::lock_guard<std::mutex> lk(mutex_);
    if (measure_viz_mode_ != 0u || measure_poly_count_ != 0u) {
        measure_viz_mode_ = 0u;
        measure_poly_count_ = 0u;
        has_valid_sort_cache_ = false;
        has_valid_image_cache_ = false;
    }
}

RID SplatRDEngine::load_compute_shader_rt(RenderingDevice *rd, const String &spv_name) {
    PackedByteArray bytes = FileAccess::get_file_as_bytes(shader_dir_.path_join(spv_name));
    if (bytes.is_empty()) {
        rd_last_error_ = "Missing compute SPIR-V: " + spv_name;
        return RID();
    }
    Ref<RDShaderSPIRV> spirv;
    spirv.instantiate();
    spirv->set_stage_bytecode(RenderingDevice::SHADER_STAGE_COMPUTE, bytes);
    return rd->shader_create_from_spirv(spirv, spv_name);
}

RID SplatRDEngine::load_graphics_shader_rt(RenderingDevice *rd, const String &vert_spv, const String &frag_spv) {
    PackedByteArray vb = FileAccess::get_file_as_bytes(shader_dir_.path_join(vert_spv));
    PackedByteArray fb = FileAccess::get_file_as_bytes(shader_dir_.path_join(frag_spv));
    if (vb.is_empty() || fb.is_empty()) {
        rd_last_error_ = "Missing graphics SPIR-V: " + vert_spv + " / " + frag_spv;
        return RID();
    }
    Ref<RDShaderSPIRV> spirv;
    spirv.instantiate();
    spirv->set_stage_bytecode(RenderingDevice::SHADER_STAGE_VERTEX, vb);
    spirv->set_stage_bytecode(RenderingDevice::SHADER_STAGE_FRAGMENT, fb);
    return rd->shader_create_from_spirv(spirv, vert_spv);
}

bool SplatRDEngine::ensure_initialized_rt(RenderingDevice *rd) {
    if (rd_initialized_) return true;
    if (rd_failed_ || !rd) return false;

    sh_chunk_cull_ = load_compute_shader_rt(rd, "splat_chunk_cull.comp.spv");
    sh_preprocess_ = load_compute_shader_rt(rd, "splat_preprocess.comp.spv");
    sh_prepare_sort_ = load_compute_shader_rt(rd, "splat_prepare_sort.comp.spv");
    sh_splat_ = load_graphics_shader_rt(rd, "splat.vert.spv", "splat.frag.spv");
    sh_centers_ = load_graphics_shader_rt(rd, "splat_centers.vert.spv", "splat_centers.frag.spv");
    sh_id_pick_ = load_graphics_shader_rt(rd, "splat_id_pick.vert.spv", "splat_id_pick.frag.spv");
    sh_hiz_depth_ = load_graphics_shader_rt(rd, "splat_hiz_depth.vert.spv", "splat_hiz_depth.frag.spv");
    sh_depth_reduce_ = load_compute_shader_rt(rd, "splat_depth_reduce.comp.spv");
    sh_vis_scatter_ = load_compute_shader_rt(rd, "splat_vis_scatter.comp.spv");
    sh_select_ = load_compute_shader_rt(rd, "splat_select.comp.spv");
    sh_histogram_ = load_compute_shader_rt(rd, "splat_histogram.comp.spv");
    sh_composite_ = load_compute_shader_rt(rd, "composite_to_scene.comp.spv");

    if (!sh_chunk_cull_.is_valid() || !sh_preprocess_.is_valid() || !sh_prepare_sort_.is_valid() || !sh_splat_.is_valid() ||
        !sh_centers_.is_valid() || !sh_id_pick_.is_valid() || !sh_hiz_depth_.is_valid() || !sh_depth_reduce_.is_valid() ||
        !sh_vis_scatter_.is_valid() || !sh_select_.is_valid() || !sh_histogram_.is_valid() || !sh_composite_.is_valid() ||
        !sorter_.init(rd, shader_dir_, rd_last_error_)) {
        rd_failed_ = true;
        UtilityFunctions::push_error("[SplatRDEngine] Shader/Sorter load failed: " + rd_last_error_);
        return false;
    }

    // Compute pipelines (including EDIT_PROFILE vs STAGE_PROFILE vs OVERDRAW Specialization Constants!)
    pip_chunk_cull_        = rd->compute_pipeline_create(sh_chunk_cull_);
    pip_prepare_sort_      = rd->compute_pipeline_create(sh_prepare_sort_);
    pip_depth_reduce_      = rd->compute_pipeline_create(sh_depth_reduce_);
    pip_vis_scatter_       = rd->compute_pipeline_create(sh_vis_scatter_);
    pip_select_            = rd->compute_pipeline_create(sh_select_);
    pip_histogram_         = rd->compute_pipeline_create(sh_histogram_);
    pip_preprocess_edit_   = rd->compute_pipeline_create(sh_preprocess_, make_spec_u32(0, 0u));
    pip_preprocess_stage_  = rd->compute_pipeline_create(sh_preprocess_, make_spec_u32(0, 1u));
    pip_composite_edit_    = rd->compute_pipeline_create(sh_composite_, make_spec_u32(0, 0u));
    pip_composite_stage_   = rd->compute_pipeline_create(sh_composite_, make_spec_u32(0, 1u));
    pip_composite_overdraw_= rd->compute_pipeline_create(sh_composite_, make_spec_u32(0, 2u));

    // Samplers
    Ref<RDSamplerState> sl; sl.instantiate();
    sl->set_min_filter(RenderingDevice::SAMPLER_FILTER_LINEAR);
    sl->set_mag_filter(RenderingDevice::SAMPLER_FILTER_LINEAR);
    sl->set_repeat_u(RenderingDevice::SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE);
    sl->set_repeat_v(RenderingDevice::SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE);
    sampler_linear_ = rd->sampler_create(sl);

    Ref<RDSamplerState> sn; sn.instantiate();
    sn->set_min_filter(RenderingDevice::SAMPLER_FILTER_NEAREST);
    sn->set_mag_filter(RenderingDevice::SAMPLER_FILTER_NEAREST);
    sn->set_repeat_u(RenderingDevice::SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE);
    sn->set_repeat_v(RenderingDevice::SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE);
    sampler_nearest_ = rd->sampler_create(sn);

    // 1x1 fallback Reverse-Z depth texture (0.0 = far plane so nothing occluded when depth unavailable)
    Ref<RDTextureFormat> df; df.instantiate();
    df->set_format(RenderingDevice::DATA_FORMAT_R32_SFLOAT);
    df->set_width(1); df->set_height(1);
    df->set_usage_bits(RenderingDevice::TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice::TEXTURE_USAGE_CAN_UPDATE_BIT);
    float zero_d = 0.0f;
    TypedArray<PackedByteArray> dinit; dinit.push_back(to_pba(zero_d));
    fallback_depth_tex_ = rd->texture_create(df, Ref<RDTextureView>(memnew(RDTextureView)), dinit);

    // 1x1 dummy mask texture
    Ref<RDTextureFormat> mf; mf.instantiate();
    mf->set_format(RenderingDevice::DATA_FORMAT_R8_UNORM);
    mf->set_width(1); mf->set_height(1);
    mf->set_usage_bits(RenderingDevice::TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice::TEXTURE_USAGE_CAN_UPDATE_BIT);
    uint8_t zero_m = 0;
    TypedArray<PackedByteArray> minit; minit.push_back(to_pba(zero_m));
    dummy_mask_tex_ = rd->texture_create(mf, Ref<RDTextureView>(memnew(RDTextureView)), minit);

    // Persistent small UBOs & indirect counter buffers
    PackedByteArray empty_ubo; empty_ubo.resize(sizeof(splat::FrameParamsUBO)); std::memset(empty_ubo.ptrw(), 0, sizeof(splat::FrameParamsUBO));
    buf_frame_ubo_ = rd->uniform_buffer_create(sizeof(splat::FrameParamsUBO), empty_ubo);

    PackedByteArray empty_cubo; empty_cubo.resize(sizeof(splat::CentersParamsUBO)); std::memset(empty_cubo.ptrw(), 0, sizeof(splat::CentersParamsUBO));
    buf_centers_ubo_ = rd->uniform_buffer_create(sizeof(splat::CentersParamsUBO), empty_cubo);

    uint32_t zeros4[4] = {};
    buf_counters_ = rd->storage_buffer_create(16, to_pba(zeros4));

    uint32_t zeros16[16] = {};
    buf_sort_args_ = rd->storage_buffer_create(64, to_pba(zeros16));
    buf_indirect_cmd_ = rd->storage_buffer_create(64, to_pba(zeros16), RenderingDevice::STORAGE_BUFFER_USAGE_DISPATCH_INDIRECT);
    buf_chunk_args_ = rd->storage_buffer_create(16, to_pba(zeros4));
    buf_chunk_indirect_ = rd->storage_buffer_create(16, to_pba(zeros4), RenderingDevice::STORAGE_BUFFER_USAGE_DISPATCH_INDIRECT);
    splat::ChunkCullUBO empty_chunk_ubo{};
    buf_chunk_ubo_ = rd->uniform_buffer_create(sizeof(splat::ChunkCullUBO), to_pba(empty_chunk_ubo));
    uint32_t prep_init[4] = {kDefaultMaxVisible, kElementsPerBlock, 0u, 0u};
    buf_prep_ubo_ = rd->uniform_buffer_create(16, to_pba(prep_init));
    splat::CompositeParamsUBO comp_init{};
    comp_init.params[0] = 1.0f; comp_init.params[1] = 1.0f; comp_init.params[2] = 1.0f; comp_init.params[3] = -10.0f;
    buf_comp_ubo_ = rd->uniform_buffer_create(sizeof(splat::CompositeParamsUBO), to_pba(comp_init));
    if (!buf_sel_ubo_.is_valid()) {
        PackedByteArray empty_subo; empty_subo.resize(sizeof(splat::SelectParamsUBO)); std::memset(empty_subo.ptrw(), 0, sizeof(splat::SelectParamsUBO));
        buf_sel_ubo_ = rd->uniform_buffer_create(sizeof(splat::SelectParamsUBO), empty_subo);
    }
    if (!buf_sel_vis_bits_.is_valid()) {
        sel_vis_words_cap_ = 4u;
        buf_sel_vis_bits_ = rd->storage_buffer_create(16u, to_pba(zeros4));
    }

    // Build graphics pipelines using deterministic attachment formats
    auto make_color_fmt = [&]() -> int64_t {
        TypedArray<RDAttachmentFormat> atts;
        Ref<RDAttachmentFormat> c; c.instantiate();
        c->set_format(RenderingDevice::DATA_FORMAT_R16G16B16A16_SFLOAT);
        c->set_samples(RenderingDevice::TEXTURE_SAMPLES_1);
        c->set_usage_flags(RenderingDevice::TEXTURE_USAGE_COLOR_ATTACHMENT_BIT | RenderingDevice::TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice::TEXTURE_USAGE_CAN_COPY_FROM_BIT);
        atts.push_back(c);
        return rd->framebuffer_format_create(atts);
    };
    auto make_color_depth_fmt = [&]() -> int64_t {
        TypedArray<RDAttachmentFormat> atts;
        Ref<RDAttachmentFormat> c; c.instantiate();
        c->set_format(RenderingDevice::DATA_FORMAT_R16G16B16A16_SFLOAT);
        c->set_samples(RenderingDevice::TEXTURE_SAMPLES_1);
        c->set_usage_flags(RenderingDevice::TEXTURE_USAGE_COLOR_ATTACHMENT_BIT | RenderingDevice::TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice::TEXTURE_USAGE_CAN_COPY_FROM_BIT);
        atts.push_back(c);
        Ref<RDAttachmentFormat> d; d.instantiate();
        d->set_format(RenderingDevice::DATA_FORMAT_D32_SFLOAT);
        d->set_samples(RenderingDevice::TEXTURE_SAMPLES_1);
        d->set_usage_flags(RenderingDevice::TEXTURE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT | RenderingDevice::TEXTURE_USAGE_SAMPLING_BIT);
        atts.push_back(d);
        return rd->framebuffer_format_create(atts);
    };
    auto make_id_fmt = [&]() -> int64_t {
        TypedArray<RDAttachmentFormat> atts;
        Ref<RDAttachmentFormat> c; c.instantiate();
        c->set_format(RenderingDevice::DATA_FORMAT_R32_UINT);
        c->set_samples(RenderingDevice::TEXTURE_SAMPLES_1);
        c->set_usage_flags(RenderingDevice::TEXTURE_USAGE_COLOR_ATTACHMENT_BIT | RenderingDevice::TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice::TEXTURE_USAGE_CAN_COPY_FROM_BIT);
        atts.push_back(c);
        Ref<RDAttachmentFormat> d; d.instantiate();
        d->set_format(RenderingDevice::DATA_FORMAT_D32_SFLOAT);
        d->set_samples(RenderingDevice::TEXTURE_SAMPLES_1);
        d->set_usage_flags(RenderingDevice::TEXTURE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT | RenderingDevice::TEXTURE_USAGE_SAMPLING_BIT);
        atts.push_back(d);
        return rd->framebuffer_format_create(atts);
    };
    auto make_depth_only_fmt = [&]() -> int64_t {
        TypedArray<RDAttachmentFormat> atts;
        Ref<RDAttachmentFormat> d; d.instantiate();
        d->set_format(RenderingDevice::DATA_FORMAT_D32_SFLOAT);
        d->set_samples(RenderingDevice::TEXTURE_SAMPLES_1);
        d->set_usage_flags(RenderingDevice::TEXTURE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT | RenderingDevice::TEXTURE_USAGE_SAMPLING_BIT);
        atts.push_back(d);
        return rd->framebuffer_format_create(atts);
    };

    const int64_t fmt_color = make_color_fmt();
    const int64_t fmt_color_depth = make_color_depth_fmt();
    const int64_t fmt_id = make_id_fmt();
    const int64_t fmt_depth_only = make_depth_only_fmt();

    Ref<RDPipelineRasterizationState> rast; rast.instantiate();
    rast->set_cull_mode(RenderingDevice::POLYGON_CULL_DISABLED);
    Ref<RDPipelineMultisampleState> msaa; msaa.instantiate();
    msaa->set_sample_count(RenderingDevice::TEXTURE_SAMPLES_1);

    // 1. Sorted Premultiplied Alpha Splat Pipeline (Back-to-Front: ONE + ONE_MINUS_SRC_ALPHA)
    Ref<RDPipelineDepthStencilState> ds_off; ds_off.instantiate();
    ds_off->set_enable_depth_test(false);
    ds_off->set_enable_depth_write(false);

    Ref<RDPipelineColorBlendStateAttachment> ba_premul; ba_premul.instantiate();
    ba_premul->set_enable_blend(true);
    ba_premul->set_src_color_blend_factor(RenderingDevice::BLEND_FACTOR_ONE);
    ba_premul->set_dst_color_blend_factor(RenderingDevice::BLEND_FACTOR_ONE_MINUS_SRC_ALPHA);
    ba_premul->set_color_blend_op(RenderingDevice::BLEND_OP_ADD);
    ba_premul->set_src_alpha_blend_factor(RenderingDevice::BLEND_FACTOR_ONE);
    ba_premul->set_dst_alpha_blend_factor(RenderingDevice::BLEND_FACTOR_ONE_MINUS_SRC_ALPHA);
    ba_premul->set_alpha_blend_op(RenderingDevice::BLEND_OP_ADD);
    Ref<RDPipelineColorBlendState> blend_premul; blend_premul.instantiate();
    TypedArray<RDPipelineColorBlendStateAttachment> ba_arr1; ba_arr1.push_back(ba_premul);
    blend_premul->set_attachments(ba_arr1);

    pip_splat_sorted_ = rd->render_pipeline_create(
        sh_splat_, fmt_color, RenderingDevice::INVALID_FORMAT_ID,
        RenderingDevice::RENDER_PRIMITIVE_TRIANGLES, rast, msaa, ds_off, blend_premul, 0, 0,
        make_spec_u32(0, 0u, 1, 1u, 2, 0u));
    pip_splat_sorted_nodepth_ = rd->render_pipeline_create(
        sh_splat_, fmt_color, RenderingDevice::INVALID_FORMAT_ID,
        RenderingDevice::RENDER_PRIMITIVE_TRIANGLES, rast, msaa, ds_off, blend_premul, 0, 0,
        make_spec_u32(0, 0u, 1, 0u, 2, 0u));

    // 1b. SuperSplat Overdraw Heatmap Additive Pipeline (ONE + ONE into RGBA16F, no sorting needed!)
    Ref<RDPipelineColorBlendStateAttachment> ba_add; ba_add.instantiate();
    ba_add->set_enable_blend(true);
    ba_add->set_src_color_blend_factor(RenderingDevice::BLEND_FACTOR_ONE);
    ba_add->set_dst_color_blend_factor(RenderingDevice::BLEND_FACTOR_ONE);
    ba_add->set_color_blend_op(RenderingDevice::BLEND_OP_ADD);
    ba_add->set_src_alpha_blend_factor(RenderingDevice::BLEND_FACTOR_ONE);
    ba_add->set_dst_alpha_blend_factor(RenderingDevice::BLEND_FACTOR_ONE);
    ba_add->set_alpha_blend_op(RenderingDevice::BLEND_OP_ADD);
    Ref<RDPipelineColorBlendState> blend_add; blend_add.instantiate();
    TypedArray<RDPipelineColorBlendStateAttachment> ba_arr_add; ba_arr_add.push_back(ba_add);
    blend_add->set_attachments(ba_arr_add);
    pip_splat_overdraw_ = rd->render_pipeline_create(
        sh_splat_, fmt_color, RenderingDevice::INVALID_FORMAT_ID,
        RenderingDevice::RENDER_PRIMITIVE_TRIANGLES, rast, msaa, ds_off, blend_add, 0, 0,
        make_spec_u32(0, 0u, 1, 1u, 2, 1u));

    // 2. Stochastic Alpha OIT Pipeline (Hardware Reverse-Z Depth Test + Write, ZERO sorting!)
    Ref<RDPipelineDepthStencilState> ds_revz; ds_revz.instantiate();
    ds_revz->set_enable_depth_test(true);
    ds_revz->set_enable_depth_write(true);
    ds_revz->set_depth_compare_operator(RenderingDevice::COMPARE_OP_GREATER_OR_EQUAL);

    Ref<RDPipelineColorBlendStateAttachment> ba_opaque; ba_opaque.instantiate();
    ba_opaque->set_enable_blend(false);
    Ref<RDPipelineColorBlendState> blend_opaque; blend_opaque.instantiate();
    TypedArray<RDPipelineColorBlendStateAttachment> ba_arr2; ba_arr2.push_back(ba_opaque);
    blend_opaque->set_attachments(ba_arr2);

    pip_splat_stochastic_ = rd->render_pipeline_create(
        sh_splat_, fmt_color_depth, RenderingDevice::INVALID_FORMAT_ID,
        RenderingDevice::RENDER_PRIMITIVE_TRIANGLES, rast, msaa, ds_revz, blend_opaque, 0, 0,
        make_spec_u32(0, 1u, 1, 1u));

    // 3. SAFE_PROFILE / Centers True Hardware POINT_LIST + Z-Buffer Pipeline
    pip_centers_ = rd->render_pipeline_create(
        sh_centers_, fmt_color_depth, RenderingDevice::INVALID_FORMAT_ID,
        RenderingDevice::RENDER_PRIMITIVE_POINTS, rast, msaa, ds_revz, blend_opaque);

    // 4. On-demand Offscreen R32UI ID Pick Pipeline (Reverse-Z nearest surface!)
    pip_id_pick_ = rd->render_pipeline_create(
        sh_id_pick_, fmt_id, RenderingDevice::INVALID_FORMAT_ID,
        RenderingDevice::RENDER_PRIMITIVE_TRIANGLES, rast, msaa, ds_revz, blend_opaque);

    // 5. Tier 2c: Depth-only Conservative Opaque-Core Prepass Pipeline (SuperSplat Hi-Z)
    Ref<RDPipelineColorBlendState> blend_empty; blend_empty.instantiate();
    pip_hiz_depth_ = rd->render_pipeline_create(
        sh_hiz_depth_, fmt_depth_only, RenderingDevice::INVALID_FORMAT_ID,
        RenderingDevice::RENDER_PRIMITIVE_TRIANGLES, rast, msaa, ds_revz, blend_empty);

    ensure_lut_uploaded_rt(rd);
    rd_initialized_ = true;
    return true;
}

void SplatRDEngine::ensure_lut_uploaded_rt(RenderingDevice *rd) {
    if (!lut_dirty_ && lut_tex_.is_valid()) return;
    if (lut_rgba_.size() < 256u * 16u * 4u) fill_identity_lut(lut_rgba_);
    PackedByteArray bytes;
    bytes.resize(int64_t(lut_rgba_.size()));
    std::memcpy(bytes.ptrw(), lut_rgba_.data(), lut_rgba_.size());
    if (!lut_tex_.is_valid()) {
        Ref<RDTextureFormat> tf; tf.instantiate();
        tf->set_format(RenderingDevice::DATA_FORMAT_R8G8B8A8_UNORM);
        tf->set_width(256); tf->set_height(16);
        tf->set_usage_bits(RenderingDevice::TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice::TEXTURE_USAGE_CAN_UPDATE_BIT);
        TypedArray<PackedByteArray> init; init.push_back(bytes);
        lut_tex_ = rd->texture_create(tf, Ref<RDTextureView>(memnew(RDTextureView)), init);
    } else {
        rd->texture_update(lut_tex_, 0, bytes);
    }
    lut_dirty_ = false;
}

void SplatRDEngine::free_targets_rt(RenderingDevice *rd) {
    auto safe_free = [&](RID &r) { if (r.is_valid()) { rd->free_rid(r); r = RID(); } };
    safe_free(fb_splat_color_);
    safe_free(fb_splat_depth_);
    safe_free(fb_hiz_qdepth_);
    safe_free(fb_id_pick_);
    safe_free(fb_pick_small_);
    safe_free(fb_offscreen_color_);
    safe_free(tex_splat_color_);
    safe_free(tex_splat_depth_);
    safe_free(tex_id_pick_);
    safe_free(tex_pick_id_small_);
    safe_free(tex_pick_depth_small_);
    safe_free(tex_offscreen_color_);
    safe_free(tex_hiz_qdepth_);
    safe_free(tex_hiz_depth_);
    target_size_ = Vector2i(0, 0);
    pick_small_size_ = Vector2i(0, 0);
    offscreen_color_size_ = Vector2i(0, 0);
    hiz_qsize_ = Vector2i(0, 0);
    hiz_blocks_ = Vector2i(0, 0);
    vram_targets_bytes_ = 0;
    has_valid_sort_cache_ = false;
    has_valid_image_cache_ = false;
    prev_hiz_valid_ = false;
    last_final_vals_ = RID();
    last_scene_depth_ = RID();
    invalidate_pick_caches_locked();
}

bool SplatRDEngine::ensure_pick_small_target_rt(RenderingDevice *rd, const Vector2i &size) {
    if (size == pick_small_size_ && fb_pick_small_.is_valid()) return true;
    auto safe_free = [&](RID &r) { if (r.is_valid()) { rd->free_rid(r); r = RID(); } };
    safe_free(fb_pick_small_);
    safe_free(tex_pick_id_small_);
    safe_free(tex_pick_depth_small_);
    pick_small_size_ = Vector2i(0, 0);
    if (size.x <= 0 || size.y <= 0) return false;

    Ref<RDTextureFormat> idf; idf.instantiate();
    idf->set_format(RenderingDevice::DATA_FORMAT_R32_UINT);
    idf->set_width(size.x); idf->set_height(size.y);
    idf->set_usage_bits(RenderingDevice::TEXTURE_USAGE_COLOR_ATTACHMENT_BIT | RenderingDevice::TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice::TEXTURE_USAGE_CAN_COPY_FROM_BIT);
    tex_pick_id_small_ = rd->texture_create(idf, Ref<RDTextureView>(memnew(RDTextureView)));

    Ref<RDTextureFormat> df; df.instantiate();
    df->set_format(RenderingDevice::DATA_FORMAT_D32_SFLOAT);
    df->set_width(size.x); df->set_height(size.y);
    df->set_usage_bits(RenderingDevice::TEXTURE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT);
    tex_pick_depth_small_ = rd->texture_create(df, Ref<RDTextureView>(memnew(RDTextureView)));

    TypedArray<RID> atts; atts.push_back(tex_pick_id_small_); atts.push_back(tex_pick_depth_small_);
    fb_pick_small_ = rd->framebuffer_create(atts);
    if (!fb_pick_small_.is_valid()) return false;
    pick_small_size_ = size;
    return true;
}

bool SplatRDEngine::ensure_offscreen_color_target_rt(RenderingDevice *rd, const Vector2i &size) {
    if (size == offscreen_color_size_ && fb_offscreen_color_.is_valid()) return true;
    auto safe_free = [&](RID &r) { if (r.is_valid()) { rd->free_rid(r); r = RID(); } };
    safe_free(fb_offscreen_color_);
    safe_free(tex_offscreen_color_);
    offscreen_color_size_ = Vector2i(0, 0);
    if (size.x <= 0 || size.y <= 0) return false;

    Ref<RDTextureFormat> cf; cf.instantiate();
    cf->set_format(RenderingDevice::DATA_FORMAT_R16G16B16A16_SFLOAT);
    cf->set_width(size.x); cf->set_height(size.y);
    cf->set_usage_bits(RenderingDevice::TEXTURE_USAGE_COLOR_ATTACHMENT_BIT | RenderingDevice::TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice::TEXTURE_USAGE_CAN_COPY_FROM_BIT);
    tex_offscreen_color_ = rd->texture_create(cf, Ref<RDTextureView>(memnew(RDTextureView)));

    TypedArray<RID> c_only; c_only.push_back(tex_offscreen_color_);
    fb_offscreen_color_ = rd->framebuffer_create(c_only);
    if (!fb_offscreen_color_.is_valid()) return false;
    offscreen_color_size_ = size;
    return true;
}

bool SplatRDEngine::ensure_targets_rt(RenderingDevice *rd, const Vector2i &size) {
    if (size == target_size_ && fb_splat_color_.is_valid()) return true;
    free_targets_rt(rd);
    if (size.x <= 0 || size.y <= 0) return false;

    Ref<RDTextureFormat> cf; cf.instantiate();
    cf->set_format(RenderingDevice::DATA_FORMAT_R16G16B16A16_SFLOAT);
    cf->set_width(size.x); cf->set_height(size.y);
    cf->set_usage_bits(RenderingDevice::TEXTURE_USAGE_COLOR_ATTACHMENT_BIT | RenderingDevice::TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice::TEXTURE_USAGE_CAN_COPY_FROM_BIT);
    tex_splat_color_ = rd->texture_create(cf, Ref<RDTextureView>(memnew(RDTextureView)));

    Ref<RDTextureFormat> df; df.instantiate();
    df->set_format(RenderingDevice::DATA_FORMAT_D32_SFLOAT);
    df->set_width(size.x); df->set_height(size.y);
    df->set_usage_bits(RenderingDevice::TEXTURE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT | RenderingDevice::TEXTURE_USAGE_SAMPLING_BIT);
    tex_splat_depth_ = rd->texture_create(df, Ref<RDTextureView>(memnew(RDTextureView)));

    Ref<RDTextureFormat> idf; idf.instantiate();
    idf->set_format(RenderingDevice::DATA_FORMAT_R32_UINT);
    idf->set_width(size.x); idf->set_height(size.y);
    idf->set_usage_bits(RenderingDevice::TEXTURE_USAGE_COLOR_ATTACHMENT_BIT | RenderingDevice::TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice::TEXTURE_USAGE_CAN_COPY_FROM_BIT);
    tex_id_pick_ = rd->texture_create(idf, Ref<RDTextureView>(memnew(RDTextureView)));

    const int32_t qw = std::max<int32_t>(1, (size.x + 3) / 4);
    const int32_t qh = std::max<int32_t>(1, (size.y + 3) / 4);
    hiz_qsize_ = Vector2i(qw, qh);
    Ref<RDTextureFormat> qdf; qdf.instantiate();
    qdf->set_format(RenderingDevice::DATA_FORMAT_D32_SFLOAT);
    qdf->set_width(qw); qdf->set_height(qh);
    qdf->set_usage_bits(RenderingDevice::TEXTURE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT | RenderingDevice::TEXTURE_USAGE_SAMPLING_BIT);
    tex_hiz_qdepth_ = rd->texture_create(qdf, Ref<RDTextureView>(memnew(RDTextureView)));

    const int32_t bx = std::max<int32_t>(1, (qw + 3) / 4);
    const int32_t by = std::max<int32_t>(1, (qh + 3) / 4);
    hiz_blocks_ = Vector2i(bx, by);
    Ref<RDTextureFormat> hf; hf.instantiate();
    hf->set_format(RenderingDevice::DATA_FORMAT_R32_SFLOAT);
    hf->set_width(bx); hf->set_height(by);
    hf->set_usage_bits(RenderingDevice::TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice::TEXTURE_USAGE_STORAGE_BIT);
    PackedByteArray hiz_init; hiz_init.resize(int64_t(bx) * int64_t(by) * 4);
    std::memset(hiz_init.ptrw(), 0, size_t(hiz_init.size()));
    TypedArray<PackedByteArray> hinit; hinit.push_back(hiz_init);
    tex_hiz_depth_ = rd->texture_create(hf, Ref<RDTextureView>(memnew(RDTextureView)), hinit);

    TypedArray<RID> c_only; c_only.push_back(tex_splat_color_);
    fb_splat_color_ = rd->framebuffer_create(c_only);

    TypedArray<RID> c_depth; c_depth.push_back(tex_splat_color_); c_depth.push_back(tex_splat_depth_);
    fb_splat_depth_ = rd->framebuffer_create(c_depth);

    TypedArray<RID> d_only; d_only.push_back(tex_hiz_qdepth_);
    fb_hiz_qdepth_ = rd->framebuffer_create(d_only);

    TypedArray<RID> id_depth; id_depth.push_back(tex_id_pick_); id_depth.push_back(tex_splat_depth_);
    fb_id_pick_ = rd->framebuffer_create(id_depth);

    target_size_ = size;
    vram_targets_bytes_ = uint64_t(size.x) * uint64_t(size.y) * (8u + 4u + 4u)
                        + uint64_t(qw) * uint64_t(qh) * 4u
                        + uint64_t(bx) * uint64_t(by) * 4u;
    return fb_splat_color_.is_valid() && fb_splat_depth_.is_valid() && fb_hiz_qdepth_.is_valid() && fb_id_pick_.is_valid() && tex_hiz_depth_.is_valid();
}

void SplatRDEngine::free_sort_buffers_rt(RenderingDevice *rd) {
    if (buf_projected_.is_valid()) { rd->free_rid(buf_projected_); buf_projected_ = RID(); }
    sort_capacity_ = 0; vram_sort_bytes_ = 0;
    has_valid_sort_cache_ = false;
    has_valid_image_cache_ = false;
    last_final_vals_ = RID();
}

bool SplatRDEngine::ensure_sort_buffers_rt(RenderingDevice *rd, uint32_t want_visible) {
    uint32_t cap = std::clamp(want_visible, 65536u, 36u * 1024u * 1024u);
    if (sort_capacity_ >= cap && buf_projected_.is_valid() && sorter_.capacity() >= cap) return true;
    free_sort_buffers_rt(rd);

    uint64_t proj_b = uint64_t(cap) * sizeof(splat::ProjectedSplatGPU);
    buf_projected_ = rd->storage_buffer_create(uint32_t(proj_b));
    if (!sorter_.ensure_capacity(rd, cap)) return false;

    sort_capacity_ = cap;
    vram_sort_bytes_ = proj_b + sorter_.vram_bytes();
    return buf_projected_.is_valid();
}

void SplatRDEngine::free_asset_buffers_rt(RenderingDevice *rd) {
    auto sf = [&](RID &r) { if (r.is_valid()) { rd->free_rid(r); r = RID(); } };
    sf(buf_geom_); sf(buf_state_); sf(buf_sh_); sf(buf_chunks_); sf(buf_chunk_list_);
    uploaded_point_count_ = 0; uploaded_extra_count_ = 0; uploaded_chunk_count_ = 0; last_visible_chunks_ = 0;
    vram_geom_bytes_ = 0; vram_sh_bytes_ = 0; vram_state_bytes_ = 0; vram_chunk_bytes_ = 0;
    has_render_order_ = false;
    has_valid_sort_cache_ = false;
    has_valid_image_cache_ = false;
    prev_hiz_valid_ = false;
    last_final_vals_ = RID();
    last_scene_depth_ = RID();
    invalidate_pick_caches_locked();
}

bool SplatRDEngine::ensure_asset_uploaded_rt(RenderingDevice *rd) {
    if (session_.is_null() || !session_->has_asset()) return false;
    auto asset = session_->asset_ptr();
    const uint64_t rev = session_->get_asset_revision();
    const uint32_t extra_cnt = uint32_t(session_->extra_splats_vec().size());

    if (rev == uploaded_asset_rev_ && extra_cnt == uploaded_extra_count_ && buf_geom_.is_valid()) {
        sync_state_if_dirty_rt(rd);
        if (desired_sort_cap_ > sort_capacity_) {
            ensure_sort_buffers_rt(rd, desired_sort_cap_);
            desired_sort_cap_ = 0;
        }
        return true;
    }

    uint64_t t0 = Time::get_singleton()->get_ticks_usec();
    free_asset_buffers_rt(rd);

    const uint32_t total = asset->point_count + extra_cnt;
    // Upload base geometry (32 B/pt, allocated ONCE across Edit & Stage!)
    PackedByteArray geom_bytes;
    geom_bytes.resize(int64_t(uint64_t(total) * sizeof(splat::SplatBaseGeom)));
    uint8_t *gp = geom_bytes.ptrw();
    std::memcpy(gp, asset->geom.data(), size_t(asset->point_count) * sizeof(splat::SplatBaseGeom));
    if (extra_cnt > 0) {
        std::memcpy(gp + size_t(asset->point_count) * sizeof(splat::SplatBaseGeom),
                    session_->extra_splats_vec().data(),
                    size_t(extra_cnt) * sizeof(splat::SplatBaseGeom));
    }
    buf_geom_ = rd->storage_buffer_create(uint32_t(geom_bytes.size()), geom_bytes);
    vram_geom_bytes_ = uint64_t(geom_bytes.size());

    // Upload lightweight mutable state_obj (4 B/pt), including extra inpaint/duplicate splats!
    PackedByteArray state_bytes;
    state_bytes.resize(int64_t(uint64_t(total) * 4u));
    std::memset(state_bytes.ptrw(), 0, size_t(state_bytes.size()));
    std::memcpy(state_bytes.ptrw(), session_->state_vec().data(), size_t(asset->point_count) * 4u);
    if (extra_cnt > 0 && session_->extra_state_vec().size() == extra_cnt) {
        std::memcpy(state_bytes.ptrw() + size_t(asset->point_count) * 4u,
                    session_->extra_state_vec().data(),
                    size_t(extra_cnt) * 4u);
    }
    buf_state_ = rd->storage_buffer_create(uint32_t(state_bytes.size()), state_bytes);
    vram_state_bytes_ = uint64_t(state_bytes.size());

    // Upload quantized SH (SOG FP16 palette ~6MB, OR PLY int8 48B/pt, OR 4-byte dummy)
    if (!asset->sh_words.empty()) {
        PackedByteArray sh_b = vec_to_pba(asset->sh_words);
        buf_sh_ = rd->storage_buffer_create(uint32_t(sh_b.size()), sh_b);
        vram_sh_bytes_ = uint64_t(sh_b.size());
    } else {
        uint32_t dummy = 0;
        buf_sh_ = rd->storage_buffer_create(4, to_pba(dummy));
        vram_sh_bytes_ = 4;
    }

    // Upload conservative 256-splat chunk bounds & allocate chunk_list (PocketSplat coarse culling, ~3.8 MiB for 35M!)
    // Tier 1c: when asset->render_order is present (unordered PLY/SPZ), pack [chunk_list (C) | render_order (N)]
    // into the SAME binding 9 SSBO so total SSBO count stays <= 8 (mobile-safe, zero sourceIndex contract break!).
    uploaded_chunk_count_ = uint32_t(asset->chunks.size());
    has_render_order_ = (asset->render_order.size() == asset->point_count && uploaded_chunk_count_ > 0);
    if (uploaded_chunk_count_ > 0) {
        PackedByteArray ch_b = vec_to_pba(asset->chunks);
        buf_chunks_ = rd->storage_buffer_create(uint32_t(ch_b.size()), ch_b);
        const uint64_t list_words = uint64_t(uploaded_chunk_count_) + (has_render_order_ ? uint64_t(asset->point_count) : 0u);
        buf_chunk_list_ = rd->storage_buffer_create(uint32_t(list_words * 4u));
        if (has_render_order_) {
            PackedByteArray ro_b = vec_to_pba(asset->render_order);
            rd->buffer_update(buf_chunk_list_, uploaded_chunk_count_ * 4u, uint32_t(ro_b.size()), ro_b);
        }
        vram_chunk_bytes_ = uint64_t(ch_b.size()) + list_words * 4u;
    } else {
        uint32_t dummy = 0;
        buf_chunks_ = rd->storage_buffer_create(32, to_pba(splat::SplatChunkBounds{}));
        buf_chunk_list_ = rd->storage_buffer_create(4, to_pba(dummy));
        vram_chunk_bytes_ = 36;
    }
    last_visible_chunks_ = uploaded_chunk_count_;

    uploaded_asset_rev_ = rev;
    uploaded_state_rev_ = session_->get_state_revision();
    uploaded_point_count_ = total;
    uploaded_extra_count_ = extra_cnt;

    // Size compacted sort pool intelligently: min(total, 14M) initially; auto-grows up to 36M if visible_count exceeds cap,
    // and shrinks cleanly when switching from a huge scene (e.g. 35M) down to a small asset (e.g. 1.3M)!
    uint32_t sort_cap = (total <= kDefaultMaxVisible) ? total : std::min<uint32_t>(total, 14u * 1024u * 1024u);
    if (sort_capacity_ > std::max<uint32_t>(sort_cap * 2u, 262144u)) {
        free_sort_buffers_rt(rd);
    }
    desired_sort_cap_ = 0;
    need_counter_readback_ = true;
    ensure_sort_buffers_rt(rd, sort_cap);

    last_upload_ms_ = double(Time::get_singleton()->get_ticks_usec() - t0) / 1000.0;
    return buf_geom_.is_valid() && buf_state_.is_valid() && buf_sh_.is_valid();
}

void SplatRDEngine::sync_state_if_dirty_rt(RenderingDevice *rd) {
    if (!buf_state_.is_valid() || session_.is_null()) return;
    uint64_t srev = session_->get_state_revision();
    if (srev == uploaded_state_rev_) return;
    const auto &sv = session_->state_vec();
    if (!sv.empty()) {
        PackedByteArray bytes = vec_to_pba(sv);
        rd->buffer_update(buf_state_, 0, uint32_t(bytes.size()), bytes);
    }
    const auto &esv = session_->extra_state_vec();
    if (!esv.empty() && esv.size() == uploaded_extra_count_) {
        PackedByteArray ebytes = vec_to_pba(esv);
        rd->buffer_update(buf_state_, uint32_t(sv.size() * 4u), uint32_t(ebytes.size()), ebytes);
    }
    uploaded_state_rev_ = srev;
}

void SplatRDEngine::fill_frame_ubo(splat::FrameParamsUBO &ubo, const Transform3D &cam_xform, const Projection &cam_proj, const Vector2i &size, bool is_ortho, float &out_y_flip) {
    std::memset(&ubo, 0, sizeof(ubo));
    Transform3D view_xf = cam_xform.affine_inverse();
    write_transform_col_major(view_xf, ubo.view_mat);
    write_proj_col_major(cam_proj, ubo.proj_mat);

    // Godot 4.6 RenderSceneDataRD projection already applies Vulkan Y orientation (proj[1][1] < 0 -> y_flip = +1)
    // If proj[1][1] > 0 (standard GDScript Camera3D projection), invert Y so NDC matches Vulkan framebuffer!
    out_y_flip = (cam_proj.columns[1].y < 0.0f) ? 1.0f : -1.0f;

    // Extract true near plane cleanly for BOTH Godot Vulkan Reverse-Z and standard projections
    float near_z = 0.02f;
    if (!is_ortho) {
        if (std::fabs(cam_proj.columns[2].w + 1.0f) < 0.05f && cam_proj.columns[3].z > 0.0f) {
            // Godot Vulkan Reverse-Z: ndc.z = (-p22*vz + p32) / vz = 1 at vz = near => near = p32 / (1 + p22)
            near_z = cam_proj.columns[3].z / std::max(0.1f, 1.0f + cam_proj.columns[2].z);
        } else {
            near_z = std::fabs(cam_proj.get_z_near());
        }
        near_z = std::clamp(near_z, 0.01f, 0.20f);
    }
    ubo.cam_pos_near[0] = cam_xform.origin.x;
    ubo.cam_pos_near[1] = cam_xform.origin.y;
    ubo.cam_pos_near[2] = cam_xform.origin.z;
    ubo.cam_pos_near[3] = near_z;

    float fx = std::fabs(cam_proj.columns[0].x) * float(size.x) * 0.5f;
    float fy = std::fabs(cam_proj.columns[1].y) * float(size.y) * 0.5f;
    ubo.viewport_info[0] = float(size.x);
    ubo.viewport_info[1] = float(size.y);
    ubo.viewport_info[2] = std::max(1.0f, fx);
    ubo.viewport_info[3] = std::max(1.0f, fy);

    // Compute EXACT closest distance from camera to FULL transformed AABB across visible objects
    // (NOT just the 8 far corners, and NOT trimmed core_bounds!).
    // When camera is INSIDE a building, doorway, or close to a face, closest_dist = 0 -> d_min = near_z,
    // preventing interior/close-up splats from clamping to key=65535 and losing depth sort order!
    auto asset = session_->asset_ptr();
    float closest_dist = 1e30f;
    float far_dist = 0.0f;
    const auto &objs = session_->objects_vec();
    auto eval_aabb_xf = [&](const Transform3D &xf, bool has_xf) {
        Vector3 cam_in_local = has_xf ? xf.affine_inverse().xform(cam_xform.origin) : cam_xform.origin;
        Vector3 closest_local(
            std::clamp(cam_in_local.x, asset->bounds_min[0], asset->bounds_max[0]),
            std::clamp(cam_in_local.y, asset->bounds_min[1], asset->bounds_max[1]),
            std::clamp(cam_in_local.z, asset->bounds_min[2], asset->bounds_max[2]));
        Vector3 closest_world = has_xf ? xf.xform(closest_local) : closest_local;
        closest_dist = std::min(closest_dist, cam_xform.origin.distance_to(closest_world));
        for (int cx = 0; cx < 2; ++cx) {
            for (int cy = 0; cy < 2; ++cy) {
                for (int cz = 0; cz < 2; ++cz) {
                    Vector3 corner(cx ? asset->bounds_max[0] : asset->bounds_min[0],
                                   cy ? asset->bounds_max[1] : asset->bounds_min[1],
                                   cz ? asset->bounds_max[2] : asset->bounds_min[2]);
                    if (has_xf) corner = xf.xform(corner);
                    Vector3 vp = view_xf.xform(corner);
                    float d = radial_sort_ ? vp.length() : std::max(0.0f, -vp.z);
                    far_dist = std::max(far_dist, d * 1.15f);
                }
            }
        }
    };
    if (objs.empty()) {
        eval_aabb_xf(Transform3D(), false);
    } else {
        for (const auto &o : objs) {
            if (!o.visible) continue;
            if (o.is_identity) {
                eval_aabb_xf(Transform3D(), false);
            } else {
                Transform3D xf;
                const float *m = o.matrix;
                xf.basis.set_column(0, Vector3(m[0], m[1], m[2]));
                xf.basis.set_column(1, Vector3(m[4], m[5], m[6]));
                xf.basis.set_column(2, Vector3(m[8], m[9], m[10]));
                xf.origin = Vector3(m[12], m[13], m[14]);
                eval_aabb_xf(xf, true);
            }
        }
    }
    if (closest_dist > 1e20f) closest_dist = near_z;

    float d_min = std::max(near_z, std::max(0.02f, closest_dist * 0.80f));
    float d_max = std::clamp(std::max(far_dist, d_min * 2.0f), d_min * 2.0f, d_min * 100000.0f);
    float ln_min = std::log(d_min);
    float ln_max = std::log(d_max);
    ubo.depth_params[0] = ln_min;
    ubo.depth_params[1] = 1.0f / std::max(1e-4f, ln_max - ln_min);
    ubo.depth_params[2] = min_splat_size_;
    ubo.depth_params[3] = splat_scale_;

    uint32_t gflags = 0u;
    if (radial_sort_) gflags |= 1u;
    if (use_32bit_key_) gflags |= 2u;
    if (is_ortho) gflags |= 4u;
    if (show_selection_tint_) gflags |= 8u;
    if (grade_modified_) gflags |= 16u;
    if (csg_tint_enabled_ && csg_enabled_) gflags |= 32u;
    if (split_compare_) gflags |= 64u;
    if (display_mode_ == splat::DISPLAY_RINGS) gflags |= 128u;
    if (isolate_selected_) gflags |= 256u;
    if (render_profile_ == splat::PROFILE_STAGE && stage_lighting_blend_ > 1e-4f) gflags |= 512u;
    if (session_.is_valid() && int64_t(session_->get_counts().get("selected", 0)) > 0) gflags |= 4096u;

    uint32_t eff_sh = (render_profile_ == splat::PROFILE_SAFE) ? 0u : std::min<uint32_t>(uint32_t(active_sh_degree_), asset->sh_degree);
    uint32_t sh_info = (eff_sh & 0xFu) | ((uint32_t(asset->sh_mode) & 0xFu) << 4u) | (asset->sh_palette_stride_words << 16u);

    ubo.counts_flags[0] = uploaded_point_count_;
    ubo.counts_flags[1] = sort_capacity_;
    ubo.counts_flags[2] = gflags;
    ubo.counts_flags[3] = sh_info;

    ubo.split_and_misc[0] = split_x_norm_ * 2.0f - 1.0f;
    ubo.split_and_misc[1] = opacity_mul_;
    ubo.split_and_misc[2] = ring_width_;
    ubo.split_and_misc[3] = 0.36f;

    // Color grade params
    ubo.cg_levels[0] = grade_.black_point; ubo.cg_levels[1] = grade_.white_point;
    ubo.cg_levels[2] = grade_.gamma; ubo.cg_levels[3] = grade_.light_enabled ? grade_.exposure : 0.0f;
    ubo.cg_out_light[0] = grade_.out_black; ubo.cg_out_light[1] = grade_.out_white;
    ubo.cg_out_light[2] = grade_.light_enabled ? grade_.contrast : 1.0f;
    ubo.cg_out_light[3] = grade_.light_enabled ? grade_.transparency : 1.0f;
    ubo.cg_tones[0] = grade_.light_enabled ? grade_.highlights : 0.0f;
    ubo.cg_tones[1] = grade_.light_enabled ? grade_.shadows : 0.0f;
    ubo.cg_tones[2] = grade_.light_enabled ? grade_.whites : 0.0f;
    ubo.cg_tones[3] = grade_.light_enabled ? grade_.blacks : 0.0f;
    ubo.cg_color[0] = grade_.color_enabled ? grade_.temperature : 0.0f;
    ubo.cg_color[1] = grade_.color_enabled ? grade_.tint_shift : 0.0f;
    ubo.cg_color[2] = grade_.color_enabled ? grade_.vibrance : 0.0f;
    ubo.cg_color[3] = grade_.color_enabled ? grade_.saturation : 1.0f;
    ubo.cg_tint_lut[0] = grade_.color_enabled ? grade_.tint[0] : 1.0f;
    ubo.cg_tint_lut[1] = grade_.color_enabled ? grade_.tint[1] : 1.0f;
    ubo.cg_tint_lut[2] = grade_.color_enabled ? grade_.tint[2] : 1.0f;
    ubo.cg_tint_lut[3] = grade_.lut_enabled ? grade_.lut_intensity : 0.0f;
    for (int i = 0; i < 4; ++i) {
        ubo.cg_hsl_h0[i] = grade_.hsl_enabled ? grade_.hsl_hue[i] : 0.0f;
        ubo.cg_hsl_h1[i] = grade_.hsl_enabled ? grade_.hsl_hue[i + 4] : 0.0f;
        ubo.cg_hsl_s0[i] = grade_.hsl_enabled ? grade_.hsl_sat[i] : 0.0f;
        ubo.cg_hsl_s1[i] = grade_.hsl_enabled ? grade_.hsl_sat[i + 4] : 0.0f;
        ubo.cg_hsl_l0[i] = grade_.hsl_enabled ? grade_.hsl_light[i] : 0.0f;
        ubo.cg_hsl_l1[i] = grade_.hsl_enabled ? grade_.hsl_light[i + 4] : 0.0f;
    }
    ubo.cg_pc_target[0] = grade_.pc_target_hsl[0]; ubo.cg_pc_target[1] = grade_.pc_target_hsl[1];
    ubo.cg_pc_target[2] = grade_.pc_target_hsl[2];
    ubo.cg_pc_target[3] = (grade_.hsl_enabled && grade_.pc_enabled) ? (grade_.pc_visualize ? 2.0f : 1.0f) : 0.0f;
    ubo.cg_pc_params[0] = grade_.pc_tolerance; ubo.cg_pc_params[1] = grade_.pc_color_range;
    ubo.cg_pc_params[2] = grade_.pc_hue; ubo.cg_pc_params[3] = grade_.pc_sat;
    ubo.cg_pc_light[0] = grade_.pc_light; ubo.cg_pc_light[1] = grade_.light_enabled ? grade_.brightness : 0.0f;
    ubo.cg_pc_light[2] = asset->ply_sh_scale;
    ubo.cg_pc_light[3] = grade_.curve_enabled ? 1.0f : 0.0f;
    if (grade_.curve_enabled) {
        std::memcpy(ubo.cg_curve_lut, grade_.curve_lut, sizeof(ubo.cg_curve_lut));
    }

    ubo.stage_light_dir[0] = stage_sun_dir_.x; ubo.stage_light_dir[1] = stage_sun_dir_.y;
    ubo.stage_light_dir[2] = stage_sun_dir_.z; ubo.stage_light_dir[3] = stage_lighting_blend_;
    ubo.stage_light_col[0] = stage_sun_col_.r; ubo.stage_light_col[1] = stage_sun_col_.g;
    ubo.stage_light_col[2] = stage_sun_col_.b; ubo.stage_light_col[3] = stage_exposure_;

    // Multi-object transforms & scoped color-grade target flags (bit0=visible, bit1=non_id, bit2=grade_target)
    const bool has_grade_targets = !grade_target_obj_ids_.empty();
    for (uint32_t i = 0; i < 64; ++i) splat::identity_mat4(ubo.obj_mats[i]);
    for (const auto &o : session_->objects_vec()) {
        if (o.id >= 64) continue;
        std::memcpy(ubo.obj_mats[o.id], o.matrix, sizeof(float) * 16);
        bool is_gt = !has_grade_targets ||
                     (std::find(grade_target_obj_ids_.begin(), grade_target_obj_ids_.end(), o.id) != grade_target_obj_ids_.end());
        uint32_t of = (o.visible ? 1u : 0u) | (o.is_identity ? 0u : 2u) | (is_gt ? 4u : 0u);
        ubo.obj_flags[o.id >> 2u][o.id & 3u] = of;
    }

    // CSG program
    ubo.csg_header[0] = csg_prim_count_;
    ubo.csg_header[1] = csg_op_count_;
    ubo.csg_header[2] = csg_enabled_ ? 1u : 0u;
    ubo.csg_header[3] = csg_invert_ ? 1u : 0u;
    for (uint32_t i = 0; i < csg_prim_count_; ++i) {
        ubo.csg_kinds[i >> 2u][i & 3u] = csg_kinds_[i];
        std::memcpy(ubo.csg_inv_mats[i], csg_inv_mats_[i], sizeof(float) * 16);
    }
    for (uint32_t i = 0; i < csg_op_count_; ++i) {
        ubo.csg_ops[i >> 2u][i & 3u] = csg_ops_[i];
    }

    // Measure Heap GPU temporary view override
    ubo.measure_viz_header[0] = measure_viz_mode_;
    ubo.measure_viz_header[1] = measure_poly_count_;
    ubo.measure_viz_header[2] = 0u;
    ubo.measure_viz_header[3] = 0u;
    std::memcpy(ubo.measure_origin, measure_origin_, sizeof(float) * 4);
    std::memcpy(ubo.measure_normal, measure_normal_, sizeof(float) * 4);
    std::memcpy(ubo.measure_axis_u, measure_axis_u_, sizeof(float) * 4);
    std::memcpy(ubo.measure_axis_v, measure_axis_v_, sizeof(float) * 4);
    std::memcpy(ubo.measure_poly_bounds, measure_poly_bounds_, sizeof(float) * 4);
    std::memcpy(ubo.measure_viz_params, measure_viz_params_, sizeof(float) * 4);
    std::memcpy(ubo.measure_poly_packed, measure_poly_packed_, sizeof(measure_poly_packed_));
}

void SplatRDEngine::render_in_compositor(RenderSceneBuffersRD *p_scene_buffers, RenderSceneDataRD *p_scene_data, int32_t p_view) {
    std::lock_guard<std::mutex> lk(mutex_);
    render_thread_id_ = std::this_thread::get_id();
    RenderingDevice *rd = RenderingServer::get_singleton()->get_rendering_device();
    if (!rd || !ensure_initialized_rt(rd)) return;

    const bool has_splats = ensure_asset_uploaded_rt(rd) && (uploaded_point_count_ > 0);
    if (!has_splats && !show_grid_) return;

    Vector2i size = p_scene_buffers->get_internal_size();
    if (size.x <= 0 || size.y <= 0) return;
    if (has_splats) {
        if (!ensure_targets_rt(rd, size)) return;
        ensure_lut_uploaded_rt(rd);
    }

    uint64_t t0 = Time::get_singleton()->get_ticks_usec();
    frame_counter_++;

    Transform3D cam_xform = p_scene_data->get_cam_transform();
    Projection cam_proj = p_scene_data->get_cam_projection();
    bool is_ortho = cam_proj.is_orthogonal();
    last_cam_xform_ = cam_xform;
    last_cam_proj_ = cam_proj;

    RID scene_color = p_scene_buffers->get_color_layer(p_view, false);
    RID scene_depth = p_scene_buffers->get_depth_layer(p_view, false);
    if (!scene_color.is_valid()) return;
    if (!scene_depth.is_valid()) scene_depth = fallback_depth_tex_;

    const bool use_safe_points = has_splats && ((render_profile_ == splat::PROFILE_SAFE) || (display_mode_ == splat::DISPLAY_CENTERS));
    const bool use_overdraw = has_splats && (!use_safe_points) && (display_mode_ == splat::DISPLAY_OVERDRAW);
    const bool use_stochastic = has_splats && (!use_safe_points) && (!use_overdraw) && ((stochastic_mode_ == 2) || (stochastic_mode_ == 1 && camera_dragging_));
    last_used_safe_points_ = use_safe_points;
    last_used_stochastic_ = use_stochastic;

    float y_flip = (cam_proj.columns[1].y < 0.0f) ? 1.0f : -1.0f;
    last_y_flip_ = y_flip;
    splat::FrameParamsUBO ubo;
    if (has_splats) {
        fill_frame_ubo(ubo, cam_xform, cam_proj, size, is_ortho, y_flip);
        last_y_flip_ = y_flip;
    }

    if (has_splats && use_safe_points) {
        // ====================================================================
        // SAFE_PROFILE / Centers Path: True VK_PRIMITIVE_TOPOLOGY_POINT_LIST + Z-Buffer + Scene Depth Occlusion
        // - SAFE_PROFILE: skips color grading / CSG / measure for 100+ FPS emergency recovery
        // - Normal Centers Mode: full Scoped Color Grading + Split Compare + 4 Measure Views + CSG Tint!
        // ====================================================================
        rd->buffer_update(buf_frame_ubo_, 0, sizeof(ubo), to_pba(ubo));

        splat::CentersParamsUBO cubo;
        std::memset(&cubo, 0, sizeof(cubo));
        mul_mat4_col(ubo.proj_mat, ubo.view_mat, cubo.view_proj);
        cubo.misc[0] = point_size_;
        cubo.misc[1] = y_flip;
        cubo.misc[2] = show_selection_tint_ ? 1.0f : 0.0f;
        cubo.misc[3] = isolate_selected_ ? 1.0f : 0.0f;
        cubo.misc2[0] = (render_profile_ == splat::PROFILE_SAFE) ? 1.0f : 0.0f;
        cubo.misc2[1] = 0.36f;
        cubo.misc2[2] = 0.72f;
        cubo.misc2[3] = 0.0f;
        rd->buffer_update(buf_centers_ubo_, 0, sizeof(cubo), to_pba(cubo));

        TypedArray<RDUniform> us;
        us.push_back(make_ssbo_uniform(0, buf_geom_));
        us.push_back(make_ssbo_uniform(1, buf_state_));
        us.push_back(make_ubo_uniform(2, buf_frame_ubo_));
        us.push_back(make_ubo_uniform(3, buf_centers_ubo_));
        us.push_back(make_sampler_tex_uniform(4, sampler_linear_, lut_tex_));
        us.push_back(make_sampler_tex_uniform(5, sampler_nearest_, scene_depth));
        RID uset = UniformSetCacheRD::get_cache(sh_centers_, 0, us);

        PackedColorArray clear_c; clear_c.push_back(Color(0, 0, 0, 0));
        int64_t dl = rd->draw_list_begin(fb_splat_depth_, RenderingDevice::DRAW_CLEAR_ALL, clear_c, 0.0f, 0);
        rd->draw_list_bind_render_pipeline(dl, pip_centers_);
        rd->draw_list_bind_uniform_set(dl, uset, 0);
        rd->draw_list_draw(dl, false, 1, uploaded_point_count_);
        rd->draw_list_end();
        last_visible_count_ = uploaded_point_count_;
        has_valid_sort_cache_ = false;
        has_valid_image_cache_ = false;
        prev_hiz_valid_ = false;
        last_hiz_active_ = false;
        last_sort_cache_hit_ = false;
        last_image_cache_hit_ = false;
    } else if (has_splats) {
        // ====================================================================
        // Full 3DGS GPU Pipeline + Tier 1a Static Frame Dirty Cache + Tier 2c Hi-Z Occlusion:
        //   Level 1 Hit -> Skip Chunk Cull + Preprocess + Prepare + 4-pass Radix Sort
        //   Level 2 Hit (EDIT static) -> Also Skip Indirect Draw, composite cached RGBA16F (0.08ms!)
        // ====================================================================
        bool has_multi_obj_transform = false;
        const auto &objs_cur = session_->objects_vec();
        for (const auto &o : objs_cur) {
            if (o.id > 0 && !o.is_identity) { has_multi_obj_transform = true; break; }
        }
        const bool use_chunk_cull = chunk_cull_enabled_ && uploaded_chunk_count_ > 16u &&
                                    uploaded_extra_count_ == 0u && !is_ortho && !has_multi_obj_transform &&
                                    buf_chunks_.is_valid() && buf_chunk_list_.is_valid();
        if (use_chunk_cull) {
            ubo.counts_flags[2] |= 1024u; // bit10 = use_chunk_list
            if (has_render_order_) {
                ubo.counts_flags[2] |= 2048u; // bit11 = Morton render_order packed in buf_chunk_list_[chunk_cnt..]
            }
        }

        // Tier 2c: SuperSplat Conservative Temporal Hi-Z Occlusion Culling eligibility
        uint64_t hiz_scene_hash = fnv1a_pod(uploaded_asset_rev_, 14695981039346656037ULL);
        hiz_scene_hash = fnv1a_pod(uploaded_state_rev_, hiz_scene_hash);
        hiz_scene_hash = fnv1a_pod(opacity_mul_, hiz_scene_hash);
        hiz_scene_hash = fnv1a_pod(splat_scale_, hiz_scene_hash);
        hiz_scene_hash = fnv1a_pod(min_splat_size_, hiz_scene_hash);
        hiz_scene_hash = fnv1a_pod(isolate_selected_, hiz_scene_hash);
        hiz_scene_hash = fnv1a_pod(measure_viz_mode_, hiz_scene_hash);
        hiz_scene_hash = fnv1a_bytes(ubo.obj_mats, sizeof(ubo.obj_mats), hiz_scene_hash);
        hiz_scene_hash = fnv1a_bytes(ubo.obj_flags, sizeof(ubo.obj_flags), hiz_scene_hash);

        bool hiz_active = false;
        if (hiz_occlusion_enabled_ && !use_overdraw && !is_ortho &&
            display_mode_ != splat::DISPLAY_RINGS && !isolate_selected_ &&
            prev_hiz_valid_ && hiz_scene_hash == prev_hiz_scene_hash_ && tex_hiz_depth_.is_valid()) {
            auto asset_h = session_->asset_ptr();
            float dx = asset_h->core_bounds_max[0] - asset_h->core_bounds_min[0];
            float dy = asset_h->core_bounds_max[1] - asset_h->core_bounds_min[1];
            float dz = asset_h->core_bounds_max[2] - asset_h->core_bounds_min[2];
            float core_span = std::max(1.0f, std::sqrt(dx*dx + dy*dy + dz*dz));
            float cos_ang = std::clamp(cam_xform.basis.get_column(2).dot(prev_hiz_cam_xform_.basis.get_column(2)), -1.0f, 1.0f);
            float move_d = cam_xform.origin.distance_to(prev_hiz_cam_xform_.origin);
            // Auto-bypass on huge whip-pan (>10 deg/frame) or teleport (>12% span) to prevent disocclusion pop!
            if (cos_ang >= 0.985f && move_d <= 0.12f * core_span) {
                hiz_active = true;
                std::memcpy(ubo.prev_view_proj, prev_hiz_vp_, sizeof(float) * 16);
                std::memcpy(ubo.prev_view_z_row, prev_hiz_view_z_row_, sizeof(float) * 4);
                std::memcpy(ubo.prev_clip_z, prev_hiz_clip_z_, sizeof(float) * 4);
                std::memcpy(ubo.prev_hiz_info, prev_hiz_info_, sizeof(float) * 4);
                ubo.prev_hiz_info[3] = 1.0f;
            }
        }
        last_hiz_active_ = hiz_active;

        // Compute fast 64-bit FNV-1a signature over entire frame UBO + asset/state/LUT/backend state
        uint64_t fhash = fnv1a_bytes(&ubo, sizeof(ubo));
        fhash = fnv1a_pod(uploaded_asset_rev_, fhash);
        fhash = fnv1a_pod(uploaded_state_rev_, fhash);
        fhash = fnv1a_pod(lut_rev_, fhash);
        fhash = fnv1a_pod(sort_capacity_, fhash);
        fhash = fnv1a_pod(render_profile_, fhash);
        fhash = fnv1a_pod(display_mode_, fhash);
        fhash = fnv1a_pod(use_stochastic, fhash);
        int32_t sort_bk = sorter_.get_backend();
        fhash = fnv1a_pod(sort_bk, fhash);
        fhash = fnv1a_pod(ring_width_, fhash);
        fhash = fnv1a_pod(p_view, fhash);
        fhash = fnv1a_pod(render_cache_nonce_, fhash);

        const bool sort_cache_hit = static_cache_enabled_ && !use_stochastic &&
                                    !pending_pick_ && !pending_capture_ &&
                                    desired_sort_cap_ == 0u && has_valid_sort_cache_ &&
                                    fhash == last_sort_hash_ && last_final_vals_.is_valid();
        const bool image_cache_hit = sort_cache_hit && (render_profile_ == splat::PROFILE_EDIT) &&
                                     has_valid_image_cache_ && !depth_cache_dirty_ &&
                                     scene_depth == last_scene_depth_;
        last_sort_cache_hit_ = sort_cache_hit;
        last_image_cache_hit_ = image_cache_hit;

        RID final_vals = sort_cache_hit ? last_final_vals_ : sorter_.vals_in_buf();

        if (!sort_cache_hit) {
            rd->buffer_update(buf_frame_ubo_, 0, sizeof(ubo), to_pba(ubo));
            uint32_t zero_cnt[4] = {};
            rd->buffer_update(buf_counters_, 0, 16, to_pba(zero_cnt));

            // Pass 0 (Compute List 0): PocketSplat 256-splat Conservative Chunk Frustum + Min-Splat-Size Cull
            if (use_chunk_cull) {
                splat::ChunkCullUBO cubo{};
                float obj0_m[16];
                splat::identity_mat4(obj0_m);
                float obj0_max_s = 1.0f;
                if (!objs_cur.empty() && !objs_cur[0].is_identity) {
                    std::memcpy(obj0_m, objs_cur[0].matrix, sizeof(float) * 16);
                    float sx = std::sqrt(obj0_m[0]*obj0_m[0] + obj0_m[1]*obj0_m[1] + obj0_m[2]*obj0_m[2]);
                    float sy = std::sqrt(obj0_m[4]*obj0_m[4] + obj0_m[5]*obj0_m[5] + obj0_m[6]*obj0_m[6]);
                    float sz = std::sqrt(obj0_m[8]*obj0_m[8] + obj0_m[9]*obj0_m[9] + obj0_m[10]*obj0_m[10]);
                    obj0_max_s = std::max({sx, sy, sz, 1e-4f});
                }
                mul_mat4_col(ubo.view_mat, obj0_m, cubo.view_obj0);
                mul_mat4_col(ubo.proj_mat, cubo.view_obj0, cubo.proj_view_obj0);
                float fx = ubo.viewport_info[2], fy = ubo.viewport_info[3];
                float vw = ubo.viewport_info[0], vh = ubo.viewport_info[1];
                float tx = (vw * 0.5f) / std::max(1.0f, fx);
                float ty = (vh * 0.5f) / std::max(1.0f, fy);
                cubo.focal_and_limits[0] = fx;
                cubo.focal_and_limits[1] = fy;
                cubo.focal_and_limits[2] = vw;
                cubo.focal_and_limits[3] = vh;
                cubo.cull_params[0] = ubo.cam_pos_near[3];
                cubo.cull_params[1] = min_splat_size_;
                cubo.cull_params[2] = splat_scale_ * obj0_max_s;
                cubo.cull_params[3] = 1.35f * std::sqrt(1.0f + tx * tx + ty * ty);
                cubo.counts[0] = uploaded_chunk_count_;
                rd->buffer_update(buf_chunk_ubo_, 0, sizeof(cubo), to_pba(cubo));

                TypedArray<RDUniform> u_cc;
                u_cc.push_back(make_ssbo_uniform(0, buf_chunks_));
                u_cc.push_back(make_ssbo_uniform(1, buf_chunk_list_));
                u_cc.push_back(make_ssbo_uniform(2, buf_chunk_args_));
                u_cc.push_back(make_ubo_uniform(3, buf_chunk_ubo_));
                RID uset_cc = UniformSetCacheRD::get_cache(sh_chunk_cull_, 0, u_cc);

                int64_t cl0 = rd->compute_list_begin();
                rd->compute_list_bind_compute_pipeline(cl0, pip_chunk_cull_);
                rd->compute_list_bind_uniform_set(cl0, uset_cc, 0);
                rd->compute_list_dispatch(cl0, 1, 1, 1);
                rd->compute_list_end();

                // Copy indirect dispatch command into dedicated INDIRECT-ONLY buffer -> 0 Vulkan sync hazards!
                rd->buffer_copy(buf_chunk_args_, buf_chunk_indirect_, 0, 0, 12);
            }

            // Pass 1: Preprocess, Cull, SH0-3, Camera-Raw Grade, Depth Keygen
            TypedArray<RDUniform> u_pre;
            u_pre.push_back(make_ssbo_uniform(0, buf_geom_));
            u_pre.push_back(make_ssbo_uniform(1, buf_state_));
            u_pre.push_back(make_ssbo_uniform(2, buf_sh_));
            u_pre.push_back(make_ubo_uniform(3, buf_frame_ubo_));
            u_pre.push_back(make_sampler_tex_uniform(4, sampler_linear_, lut_tex_));
            u_pre.push_back(make_ssbo_uniform(5, buf_projected_));
            u_pre.push_back(make_ssbo_uniform(6, sorter_.keys_in_buf()));
            u_pre.push_back(make_ssbo_uniform(7, sorter_.vals_in_buf()));
            u_pre.push_back(make_ssbo_uniform(8, buf_counters_));
            u_pre.push_back(make_ssbo_uniform(9, buf_chunk_list_));
            u_pre.push_back(make_sampler_tex_uniform(10, sampler_nearest_, tex_hiz_depth_.is_valid() ? tex_hiz_depth_ : fallback_depth_tex_));
            RID uset_pre = UniformSetCacheRD::get_cache(sh_preprocess_, 0, u_pre);

            // Pass 2: Prepare Indirect SortArgs & DrawIndirectCommand (UBO-based, zero compute push constants!)
            struct { uint32_t max_vis, epb, p0, p1; } prep_pc = {sort_capacity_, kElementsPerBlock, 0, 0};
            rd->buffer_update(buf_prep_ubo_, 0, sizeof(prep_pc), to_pba(prep_pc));
            TypedArray<RDUniform> u_args;
            u_args.push_back(make_ssbo_uniform(0, buf_counters_));
            u_args.push_back(make_ssbo_uniform(1, buf_sort_args_));
            u_args.push_back(make_ubo_uniform(2, buf_prep_ubo_));
            RID uset_args = UniformSetCacheRD::get_cache(sh_prepare_sort_, 0, u_args);

            // Compute List 1: Preprocess (Indirect over surviving chunks OR linear fallback) + Prepare Indirect SortArgs
            int64_t cl = rd->compute_list_begin();
            rd->compute_list_bind_compute_pipeline(cl, (render_profile_ == splat::PROFILE_STAGE) ? pip_preprocess_stage_ : pip_preprocess_edit_);
            rd->compute_list_bind_uniform_set(cl, uset_pre, 0);
            if (use_chunk_cull) {
                rd->compute_list_dispatch_indirect(cl, buf_chunk_indirect_, 0);
            } else {
                rd->compute_list_dispatch(cl, (uploaded_point_count_ + 255u) / 256u, 1, 1);
                last_visible_chunks_ = uploaded_chunk_count_;
            }
            rd->compute_list_add_barrier(cl);

            rd->compute_list_bind_compute_pipeline(cl, pip_prepare_sort_);
            rd->compute_list_bind_uniform_set(cl, uset_args, 0);
            rd->compute_list_dispatch(cl, 1, 1, 1);
            rd->compute_list_end();

            // Copy indirect dispatch/draw arguments into a dedicated INDIRECT-ONLY buffer:
            // Forces Godot's RenderingDeviceGraph to emit COMPUTE_WRITE -> TRANSFER -> DRAW_INDIRECT_READ
            // (Zero VK_LAYER_VALIDATE_SYNC RAW hazards!)
            rd->buffer_copy(buf_sort_args_, buf_indirect_cmd_, 8, 0, 28);

            // Pass 3 (Compute List 2): Modular PocketSplat Reduce-then-Scan Radix Sort (skipped in Stochastic & Overdraw!)
            last_proj_state_rev_ = session_->get_state_revision();
            if (!use_stochastic && !use_overdraw) {
                final_vals = sorter_.record_sort(rd, buf_sort_args_, buf_indirect_cmd_, 0, use_32bit_key_);
                last_sort_hash_ = fhash;
                last_final_vals_ = final_vals;
                has_valid_sort_cache_ = true;
            } else if (use_overdraw) {
                last_sort_hash_ = fhash;
                last_final_vals_ = final_vals;
                has_valid_sort_cache_ = true;
            } else {
                has_valid_sort_cache_ = false;
            }
            has_valid_image_cache_ = false;
        }

        // Pass 4: Indirect Draw Gaussians into offscreen RGBA16F (skipped on Level-2 static image cache hit!)
        if (!image_cache_hit) {
            // SuperSplat Visible-Only Rings Pass (ported from projected-splat-renderer.ts idPass + scatterVisibility):
            // Renders frontmost Reverse-Z surface IDs once and scatters 1-bit flags into buf_sel_vis_bits_ so
            // Rings mode overlays subtle rings ONLY on visible surface splats (+ all selected splats) —
            // eliminating occluded interior ring clutter while keeping full Gaussian fill underneath!
            bool use_vis_rings = false;
            if (display_mode_ == splat::DISPLAY_RINGS && !use_overdraw &&
                pip_id_pick_.is_valid() && pip_vis_scatter_.is_valid() &&
                fb_id_pick_.is_valid() && buf_sel_ubo_.is_valid()) {
                const uint32_t vis_words = std::max<uint32_t>(4u, (uploaded_point_count_ + 31u) / 32u);
                if (!buf_sel_vis_bits_.is_valid() || sel_vis_words_cap_ < vis_words) {
                    if (buf_sel_vis_bits_.is_valid()) rd->free_rid(buf_sel_vis_bits_);
                    sel_vis_words_cap_ = vis_words;
                    buf_sel_vis_bits_ = rd->storage_buffer_create(uint32_t(uint64_t(sel_vis_words_cap_) * 4u));
                }
                if (buf_sel_vis_bits_.is_valid()) {
                    rd->buffer_clear(buf_sel_vis_bits_, 0, vis_words * 4u);
                    TypedArray<RDUniform> u_id;
                    u_id.push_back(make_ssbo_uniform(0, buf_projected_));
                    RID uset_id = UniformSetCacheRD::get_cache(sh_id_pick_, 0, u_id);
                    struct { float inv_w, inv_h, y_flip, alpha_th; } id_pc = {
                        2.0f / float(size.x), 2.0f / float(size.y), y_flip, 0.008f
                    };
                    PackedColorArray clear_id; clear_id.push_back(Color(0, 0, 0, 0));
                    int64_t dl_id = rd->draw_list_begin(fb_id_pick_, RenderingDevice::DRAW_CLEAR_ALL, clear_id, 0.0f, 0);
                    rd->draw_list_bind_render_pipeline(dl_id, pip_id_pick_);
                    rd->draw_list_bind_uniform_set(dl_id, uset_id, 0);
                    rd->draw_list_set_push_constant(dl_id, to_pba(id_pc), sizeof(id_pc));
                    rd->draw_list_draw_indirect(dl_id, false, buf_indirect_cmd_, 12, 1, 16);
                    rd->draw_list_end();

                    uint32_t vis_counts[4] = { uploaded_point_count_, 0u, 1u, vis_words };
                    rd->buffer_update(buf_sel_ubo_, uint32_t(offsetof(splat::SelectParamsUBO, counts)), 16u, to_pba(vis_counts));

                    TypedArray<RDUniform> u_vs;
                    u_vs.push_back(make_sampler_tex_uniform(0, sampler_nearest_, tex_id_pick_));
                    u_vs.push_back(make_ssbo_uniform(1, buf_sel_vis_bits_));
                    u_vs.push_back(make_ubo_uniform(2, buf_sel_ubo_));
                    RID uset_vs = UniformSetCacheRD::get_cache(sh_vis_scatter_, 0, u_vs);
                    int64_t cl_vs = rd->compute_list_begin();
                    rd->compute_list_bind_compute_pipeline(cl_vs, pip_vis_scatter_);
                    rd->compute_list_bind_uniform_set(cl_vs, uset_vs, 0);
                    rd->compute_list_dispatch(cl_vs, (uint32_t(size.x) + 7u) / 8u, (uint32_t(size.y) + 7u) / 8u, 1);
                    rd->compute_list_end();
                    use_vis_rings = true;
                }
            }

            TypedArray<RDUniform> u_draw;
            u_draw.push_back(make_ssbo_uniform(0, buf_projected_));
            u_draw.push_back(make_ssbo_uniform(1, final_vals));
            u_draw.push_back(make_sampler_tex_uniform(2, sampler_nearest_, scene_depth));
            u_draw.push_back(make_ssbo_uniform(3, buf_sel_vis_bits_));
            RID uset_draw = UniformSetCacheRD::get_cache(sh_splat_, 0, u_draw);

            struct {
                float inv_w, inv_h;
                uint32_t use_sorted, frame_seed;
                float ring_w, csg_mix, sel_mix, y_flip;
            } draw_pc = {
                2.0f / float(size.x), 2.0f / float(size.y),
                ((use_stochastic || use_overdraw) ? 0u : 1u) | (use_vis_rings ? 2u : 0u), uint32_t(frame_counter_),
                ring_width_, 0.36f, 0.54f, y_flip
            };

            PackedColorArray clear_c; clear_c.push_back(Color(0, 0, 0, 0));
            RID target_fb = use_stochastic ? fb_splat_depth_ : fb_splat_color_;
            RID target_pip = use_overdraw ? pip_splat_overdraw_ : (use_stochastic ? pip_splat_stochastic_ : pip_splat_sorted_);
            int64_t dl = rd->draw_list_begin(target_fb, RenderingDevice::DRAW_CLEAR_ALL, clear_c, 0.0f, 0);
            rd->draw_list_bind_render_pipeline(dl, target_pip);
            rd->draw_list_bind_uniform_set(dl, uset_draw, 0);
            rd->draw_list_set_push_constant(dl, to_pba(draw_pc), sizeof(draw_pc));
            rd->draw_list_draw_indirect(dl, false, buf_indirect_cmd_, 12, 1, 16);
            rd->draw_list_end();

            if (!use_stochastic) {
                has_valid_image_cache_ = true;
                depth_cache_dirty_ = false;
                last_scene_depth_ = scene_depth;
            }

            // Tier 2c: Update Quarter-Res Conservative Hi-Z Farthest-Depth Map for NEXT frame (~0.2ms, 16x fewer pixels!)
            if (hiz_occlusion_enabled_ && !use_overdraw && !is_ortho &&
                display_mode_ != splat::DISPLAY_RINGS && !isolate_selected_ &&
                fb_hiz_qdepth_.is_valid() && tex_hiz_depth_.is_valid()) {
                // Pass 4b: Quarter-res depth-only opaque-core prepass (alpha >= 0.72, 0.62x inner core)
                {
                    TypedArray<RDUniform> u_hz;
                    u_hz.push_back(make_ssbo_uniform(0, buf_projected_));
                    RID uset_hz = UniformSetCacheRD::get_cache(sh_hiz_depth_, 0, u_hz);
                    struct { float inv_w, inv_h, y_flip, core_scale; } hz_pc = {
                        2.0f / float(size.x), 2.0f / float(size.y), y_flip, 0.62f
                    };
                    int64_t dl_hz = rd->draw_list_begin(fb_hiz_qdepth_, RenderingDevice::DRAW_CLEAR_DEPTH, PackedColorArray(), 0.0f, 0);
                    rd->draw_list_bind_render_pipeline(dl_hz, pip_hiz_depth_);
                    rd->draw_list_bind_uniform_set(dl_hz, uset_hz, 0);
                    rd->draw_list_set_push_constant(dl_hz, to_pba(hz_pc), sizeof(hz_pc));
                    rd->draw_list_draw_indirect(dl_hz, false, buf_indirect_cmd_, 12, 1, 16);
                    rd->draw_list_end();
                }

                // Pass 4c: SuperSplat 4x4 Quarter-Res (=16x16 Full-Res) Block Reduction (Reverse-Z MIN)
                TypedArray<RDUniform> u_red;
                u_red.push_back(make_sampler_tex_uniform(0, sampler_nearest_, tex_hiz_qdepth_));
                u_red.push_back(make_image_uniform(1, tex_hiz_depth_));
                RID uset_red = UniformSetCacheRD::get_cache(sh_depth_reduce_, 0, u_red);
                int64_t cl_red = rd->compute_list_begin();
                rd->compute_list_bind_compute_pipeline(cl_red, pip_depth_reduce_);
                rd->compute_list_bind_uniform_set(cl_red, uset_red, 0);
                rd->compute_list_dispatch(cl_red, uint32_t(hiz_blocks_.x), uint32_t(hiz_blocks_.y), 1);
                rd->compute_list_end();

                // Snapshot current camera & projection for next frame's reprojection
                mul_mat4_col(ubo.proj_mat, ubo.view_mat, prev_hiz_vp_);
                prev_hiz_view_z_row_[0] = ubo.view_mat[2];
                prev_hiz_view_z_row_[1] = ubo.view_mat[6];
                prev_hiz_view_z_row_[2] = ubo.view_mat[10];
                prev_hiz_view_z_row_[3] = ubo.view_mat[14];
                prev_hiz_clip_z_[0] = cam_proj.columns[2].z;
                prev_hiz_clip_z_[1] = cam_proj.columns[3].z;
                prev_hiz_clip_z_[2] = 0.0f;
                prev_hiz_clip_z_[3] = y_flip;
                prev_hiz_info_[0] = float(hiz_qsize_.x * 4);
                prev_hiz_info_[1] = float(hiz_qsize_.y * 4);
                prev_hiz_info_[2] = ubo.viewport_info[2];
                prev_hiz_info_[3] = 1.0f;
                prev_hiz_cam_xform_ = cam_xform;
                prev_hiz_scene_hash_ = hiz_scene_hash;
                if (!prev_hiz_valid_) need_counter_readback_ = true;
                prev_hiz_valid_ = true;
            }
        }
        // Optional on-demand offscreen R32UI exact ID pick
        if (pending_pick_) {
            run_id_pick_pass_rt(rd, size, y_flip, 0);
        }
    }

    // Pass 5: Pre-Splat Analytical Infinite Ground Grid + Composite RGBA16F Gaussians onto Godot scene_buffers color layer
    {
        splat::CompositeParamsUBO comp_ubo{};
        comp_ubo.params[0] = float(size.x);
        comp_ubo.params[1] = float(size.y);
        comp_ubo.params[2] = (render_profile_ == splat::PROFILE_STAGE) ? stage_exposure_ : 1.0f;
        comp_ubo.params[3] = (has_splats && split_compare_) ? (split_x_norm_ * float(size.x)) : -10.0f;

        Vector3 c_pos = cam_xform.origin;
        Vector3 c_right = cam_xform.basis.get_column(0);
        Vector3 c_up = cam_xform.basis.get_column(1);
        Vector3 c_back = cam_xform.basis.get_column(2);
        comp_ubo.cam_pos_grid[0] = c_pos.x;
        comp_ubo.cam_pos_grid[1] = c_pos.y;
        comp_ubo.cam_pos_grid[2] = c_pos.z;
        comp_ubo.cam_pos_grid[3] = show_grid_ ? 1.0f : 0.0f;

        comp_ubo.cam_right[0] = c_right.x; comp_ubo.cam_right[1] = c_right.y; comp_ubo.cam_right[2] = c_right.z;
        comp_ubo.cam_right[3] = is_ortho ? 1.0f : 0.0f;
        comp_ubo.cam_up[0] = c_up.x; comp_ubo.cam_up[1] = c_up.y; comp_ubo.cam_up[2] = c_up.z;
        comp_ubo.cam_up[3] = y_flip;
        comp_ubo.cam_back[0] = c_back.x; comp_ubo.cam_back[1] = c_back.y; comp_ubo.cam_back[2] = c_back.z;
        comp_ubo.cam_back[3] = has_splats ? 1.0f : 0.0f;

        comp_ubo.proj_xy[0] = cam_proj.columns[0].x;
        comp_ubo.proj_xy[1] = cam_proj.columns[1].y;
        comp_ubo.proj_xy[2] = is_ortho ? cam_proj.columns[3].x : cam_proj.columns[2].x;
        comp_ubo.proj_xy[3] = is_ortho ? cam_proj.columns[3].y : cam_proj.columns[2].y;
        comp_ubo.proj_zw[0] = cam_proj.columns[2].z;
        comp_ubo.proj_zw[1] = cam_proj.columns[3].z;
        comp_ubo.proj_zw[2] = cam_proj.columns[2].w;
        comp_ubo.proj_zw[3] = cam_proj.columns[3].w;

        // Continuous 8-decade logarithmic LOD (1cm .. 100km) driven by max(|cam.y|, orbit_dist * 0.55)
        // Ensures huge scenes zoomed 100m..10km away STILL show crisp grounded grid + silky smooth horizon!
        float ortho_h = (is_ortho && std::fabs(cam_proj.columns[1].y) > 1e-5f) ? (2.0f / std::fabs(cam_proj.columns[1].y)) : 10.0f;
        float eff_scale = is_ortho
            ? std::max(0.05f, ortho_h * 0.55f)
            : std::max(0.15f, std::max(std::fabs(c_pos.y), grid_ref_dist_ * 0.55f));
        float log_s = std::clamp(std::log10(eff_scale) - 0.65f, -2.0f, 5.0f);
        float g_lvl = std::floor(log_s);
        float g_frac = log_s - g_lvl;
        float fade_d = std::clamp(eff_scale * 24.0f, 24.0f, 500000.0f);
        comp_ubo.grid_params[0] = g_lvl;
        comp_ubo.grid_params[1] = g_frac;
        comp_ubo.grid_params[2] = fade_d;
        comp_ubo.grid_params[3] = eff_scale;

        rd->buffer_update(buf_comp_ubo_, 0, sizeof(comp_ubo), to_pba(comp_ubo));

        RID splat_tex_bind = (has_splats && tex_splat_color_.is_valid()) ? tex_splat_color_ : dummy_mask_tex_;
        TypedArray<RDUniform> u_comp;
        u_comp.push_back(make_image_uniform(0, scene_color));
        u_comp.push_back(make_sampler_tex_uniform(1, sampler_nearest_, splat_tex_bind));
        u_comp.push_back(make_ubo_uniform(2, buf_comp_ubo_));
        u_comp.push_back(make_sampler_tex_uniform(3, sampler_nearest_, scene_depth));
        RID uset_comp = UniformSetCacheRD::get_cache(sh_composite_, 0, u_comp);

        RID comp_pip = use_overdraw ? pip_composite_overdraw_
            : ((render_profile_ == splat::PROFILE_STAGE) ? pip_composite_stage_ : pip_composite_edit_);
        int64_t cl = rd->compute_list_begin();
        rd->compute_list_bind_compute_pipeline(cl, comp_pip);
        rd->compute_list_bind_uniform_set(cl, uset_comp, 0);
        rd->compute_list_dispatch(cl, (uint32_t(size.x) + 15u) / 16u, (uint32_t(size.y) + 15u) / 16u, 1);
        rd->compute_list_end();
    }

    // Optional readback of clean model-only RGBA image for SAM 2.1 / LaMa / F12 / ΔE checks
    if (has_splats && pending_capture_) {
        captured_rgba16f_ = rd->texture_get_data(tex_splat_color_, 0);
        captured_size_ = size;
        pending_capture_ = false;
    }

    // Lightweight periodic readback of visible count + rapid dynamic sort pool auto-grow
    // (explicit need_counter_readback_ always runs once so stats stay fresh even after static cache engages!)
    if (has_splats && (need_counter_readback_ || (!last_image_cache_hit_ && ((frame_counter_ % 30u) == 1u || (sort_capacity_ < uploaded_point_count_ && (frame_counter_ % 6u) == 1u)))) && !use_safe_points) {
        need_counter_readback_ = false;
        PackedByteArray cb = rd->buffer_get_data(buf_counters_, 0, 8);
        if (cb.size() >= 8) {
            uint32_t cvals[2] = {};
            std::memcpy(cvals, cb.ptr(), 8);
            last_visible_count_ = cvals[1];
            const uint32_t max_allowed = std::min<uint32_t>(uploaded_point_count_, 36u * 1024u * 1024u);
            if (cvals[0] > sort_capacity_ && sort_capacity_ < max_allowed) {
                desired_sort_cap_ = std::min<uint32_t>(max_allowed, uint32_t(double(cvals[0]) * 1.20) + 262144u);
                need_counter_readback_ = true;
            }
        }
        if (chunk_cull_enabled_ && buf_chunk_args_.is_valid() && uploaded_chunk_count_ > 16u) {
            PackedByteArray ccb = rd->buffer_get_data(buf_chunk_args_, 12, 4);
            if (ccb.size() >= 4) {
                std::memcpy(&last_visible_chunks_, ccb.ptr(), 4);
            }
        }
    }

    last_frame_ms_ = double(Time::get_singleton()->get_ticks_usec() - t0) / 1000.0;
}

void SplatRDEngine::run_id_pick_pass_rt(RenderingDevice *rd, const Vector2i &size, float y_flip, uint32_t /*visible_count*/) {
    TypedArray<RDUniform> u_id;
    u_id.push_back(make_ssbo_uniform(0, buf_projected_));
    RID uset_id = UniformSetCacheRD::get_cache(sh_id_pick_, 0, u_id);
    struct { float inv_w, inv_h, y_flip, alpha_th; } id_pc = {2.0f / float(size.x), 2.0f / float(size.y), y_flip, 0.12f};

    PackedColorArray clear_id; clear_id.push_back(Color(0, 0, 0, 0));
    int64_t dl = rd->draw_list_begin(fb_id_pick_, RenderingDevice::DRAW_CLEAR_ALL, clear_id, 0.0f, 0);
    rd->draw_list_bind_render_pipeline(dl, pip_id_pick_);
    rd->draw_list_bind_uniform_set(dl, uset_id, 0);
    rd->draw_list_set_push_constant(dl, to_pba(id_pc), sizeof(id_pc));
    rd->draw_list_draw_indirect(dl, false, buf_indirect_cmd_, 12, 1, 16);
    rd->draw_list_end();

    PackedByteArray id_data = rd->texture_get_data(tex_id_pick_, 0);
    int32_t px = std::clamp(pick_pixel_.x, 0, size.x - 1);
    int32_t py = std::clamp(pick_pixel_.y, 0, size.y - 1);
    size_t byte_off = (size_t(py) * size_t(size.x) + size_t(px)) * 4u;
    pick_result_id_ = 0;
    if (byte_off + 4 <= size_t(id_data.size())) {
        std::memcpy(&pick_result_id_, id_data.ptr() + byte_off, 4);
    }
    pending_pick_ = false;
    pick_done_ = true;
}

// ============================================================================
// GPU Compute & CPU-Consistent Selection (strictly preserves sourceIndex invariance!)
// ============================================================================
Dictionary SplatRDEngine::run_gpu_selection(
    int32_t p_mode,
    int32_t p_bool_op,
    const Transform3D &p_cam_xform,
    const Projection &p_cam_proj,
    const Vector2i &p_viewport_size,
    const Vector4 &p_shape_params,
    const PackedVector2Array &p_poly_verts,
    const Color &p_filter_color,
    float p_tolerance,
    bool p_visible_only,
    const Ref<Image> &p_mask_image,
    bool p_record_history) {

    Dictionary res;
    std::lock_guard<std::mutex> lk(mutex_);
    if (session_.is_null() || !session_->has_asset()) { res["ok"] = false; return res; }

    auto asset = session_->asset_ptr();
    const uint32_t n_base = asset->point_count;
    const auto &extra_geom = session_->extra_splats_vec();
    auto &extra_state = session_->mutable_extra_state_vec();
    const uint32_t n_extra = uint32_t(std::min(extra_geom.size(), extra_state.size()));
    const uint32_t n = n_base + n_extra;
    auto &state = session_->mutable_state_vec();
    auto get_st = [&](uint32_t idx) -> uint32_t { return (idx < n_base) ? state[idx] : extra_state[idx - n_base]; };
    auto set_st = [&](uint32_t idx, uint32_t v) { if (idx < n_base) state[idx] = v; else extra_state[idx - n_base] = v; };
    auto get_gm = [&](uint32_t idx) -> const splat::SplatBaseGeom & { return (idx < n_base) ? asset->geom[idx] : extra_geom[idx - n_base]; };

    // Normalize projection to Vulkan Reverse-Z [0..1] (1=near, 0=far) so both OpenGL-convention
    // GDScript Camera3D.get_camera_projection() and Vulkan Compositor projections behave identically!
    Projection revz_proj = p_cam_proj;
    if (revz_proj.columns[1].y > 0.0f) {
        for (int k = 0; k < 4; ++k) {
            revz_proj.columns[k].z = 0.5f * (revz_proj.columns[k].w - revz_proj.columns[k].z);
        }
    }
    const bool is_ortho = revz_proj.is_orthogonal();

    // Always evaluate against FULL static source geometry (0 .. N-1) so Min Splat Size culling,
    // frustum culling, or GPU sort order NEVER alter selected sourceIndex targets!
    float view_m[16], proj_m[16], vp_m[16];
    write_transform_col_major(p_cam_xform.affine_inverse(), view_m);
    write_proj_col_major(revz_proj, proj_m);
    mul_mat4_col(proj_m, view_m, vp_m);
    const float y_sign = (revz_proj.columns[1].y < 0.0f) ? -1.0f : 1.0f;

    float obj_mats[64][16];
    uint8_t obj_vis[64] = {};
    uint8_t obj_non_id[64] = {};
    for (uint32_t i = 0; i < 64; ++i) splat::identity_mat4(obj_mats[i]);
    for (const auto &o : session_->objects_vec()) {
        if (o.id < 64) {
            std::memcpy(obj_mats[o.id], o.matrix, sizeof(float) * 16);
            obj_vis[o.id] = o.visible ? 1 : 0;
            obj_non_id[o.id] = o.is_identity ? 0 : 1;
        }
    }

    const int64_t poly_n = p_poly_verts.size();
    const Vector2 *poly_ptr = p_poly_verts.ptr();
    const float vw = float(std::max(1, p_viewport_size.x));
    const float vh = float(std::max(1, p_viewport_size.y));

    Ref<Image> mask_l8;
    const uint8_t *mask_ptr = nullptr;
    int mw = 0, mh = 0;
    if (p_mode == 8 && p_mask_image.is_valid() && !p_mask_image->is_empty()) {
        mask_l8 = p_mask_image->duplicate();
        mask_l8->convert(Image::FORMAT_L8);
        mw = mask_l8->get_width();
        mh = mask_l8->get_height();
        mask_ptr = mask_l8->get_data().ptr();
    }

    uint64_t t0 = Time::get_singleton()->get_ticks_usec();
    std::vector<HistoryDeltaItem> deltas;

    static const char *kModeLabels[9] = {
        "Box Select", "Ellipse Select", "Lasso/Polygon Select", "Brush Select",
        "CSG Volume Select", "Color Eyedropper", "Opacity Filter", "Size Filter", "Semantic Mask Select"
    };
    const char *lbl = (p_mode >= 0 && p_mode <= 8) ? kModeLabels[p_mode] : "Select";

    // ========================================================================
    // Real Vulkan GPU Compute Selection Path (splat_select.comp)
    // Executes directly on full static GPU buf_geom_ + buf_state_ (0..N-1),
    // reads back ONLY compact changed delta_indices, and skips 139MB re-upload!
    // Automatically falls back to 8-thread CPU in headless tests / multi-thread RD.
    // ========================================================================
    RenderingServer *rs = RenderingServer::get_singleton();
    RenderingDevice *rd = rs ? rs->get_rendering_device() : nullptr;
    const bool use_vis_filter = p_visible_only && (p_mode <= 3 || p_mode == 8);
    const bool can_use_gpu = gpu_selection_enabled_ && rd && rd_initialized_ &&
                             pip_select_.is_valid() && buf_geom_.is_valid() && buf_state_.is_valid() &&
                             uploaded_asset_rev_ == session_->get_asset_revision() &&
                             uploaded_extra_count_ == n_extra &&
                             render_thread_id_ == std::this_thread::get_id() &&
                             (!use_vis_filter || (pip_vis_scatter_.is_valid() && pip_id_pick_.is_valid()));
    if (can_use_gpu) {
        sync_state_if_dirty_rt(rd);

        if (!buf_sel_ubo_.is_valid()) {
            splat::SelectParamsUBO empty_s{};
            buf_sel_ubo_ = rd->uniform_buffer_create(sizeof(splat::SelectParamsUBO), to_pba(empty_s));
        }
        const uint32_t vis_words_needed = use_vis_filter ? std::max<uint32_t>(1u, (n + 31u) / 32u) : 1u;
        if (!buf_sel_vis_bits_.is_valid() || sel_vis_words_cap_ < vis_words_needed) {
            if (buf_sel_vis_bits_.is_valid()) rd->free_rid(buf_sel_vis_bits_);
            sel_vis_words_cap_ = vis_words_needed;
            buf_sel_vis_bits_ = rd->storage_buffer_create(uint32_t(uint64_t(sel_vis_words_cap_) * 4u));
        }
        if (use_vis_filter) {
            // Tier 2a (SuperSplat GPU Visible-Only Selection):
            // 1) Zero 1-bit visibility bitset (4.36 MiB for 35M splats)
            // 2) Render exact Hardware Reverse-Z R32UI visible surface IDs (reusing buf_projected_ if fresh!)
            // 3) Scatter visible sourceIndex bits on GPU via splat_vis_scatter.comp right before splat_select.comp!
            rd->buffer_clear(buf_sel_vis_bits_, 0, vis_words_needed * 4u);
            Vector2i vis_sz = (target_size_.x > 0 && target_size_.y > 0) ? target_size_ : Vector2i(std::max(1, p_viewport_size.x), std::max(1, p_viewport_size.y));
            ensure_targets_rt(rd, vis_sz);

            float vis_y_flip = last_y_flip_;
            const bool need_fresh_proj = !buf_projected_.is_valid() || !buf_indirect_cmd_.is_valid() ||
                                         last_used_safe_points_ || !last_cam_xform_.is_equal_approx(p_cam_xform);
            if (need_fresh_proj) {
                if (!buf_projected_.is_valid()) {
                    ensure_sort_buffers_rt(rd, std::min<uint32_t>(uploaded_point_count_, 14u * 1024u * 1024u));
                }
                splat::FrameParamsUBO vubo;
                fill_frame_ubo(vubo, p_cam_xform, revz_proj, vis_sz, is_ortho, vis_y_flip);
                rd->buffer_update(buf_frame_ubo_, 0, sizeof(vubo), to_pba(vubo));
                uint32_t zero_cnt[4] = {};
                rd->buffer_update(buf_counters_, 0, 16, to_pba(zero_cnt));
                struct { uint32_t max_vis, epb, p0, p1; } prep_pc = {sort_capacity_, kElementsPerBlock, 0, 0};
                rd->buffer_update(buf_prep_ubo_, 0, sizeof(prep_pc), to_pba(prep_pc));

                TypedArray<RDUniform> u_pre;
                u_pre.push_back(make_ssbo_uniform(0, buf_geom_));
                u_pre.push_back(make_ssbo_uniform(1, buf_state_));
                u_pre.push_back(make_ssbo_uniform(2, buf_sh_));
                u_pre.push_back(make_ubo_uniform(3, buf_frame_ubo_));
                u_pre.push_back(make_sampler_tex_uniform(4, sampler_linear_, lut_tex_));
                u_pre.push_back(make_ssbo_uniform(5, buf_projected_));
                u_pre.push_back(make_ssbo_uniform(6, sorter_.keys_in_buf()));
                u_pre.push_back(make_ssbo_uniform(7, sorter_.vals_in_buf()));
                u_pre.push_back(make_ssbo_uniform(8, buf_counters_));
                u_pre.push_back(make_ssbo_uniform(9, buf_chunk_list_));
                u_pre.push_back(make_sampler_tex_uniform(10, sampler_nearest_, tex_hiz_depth_.is_valid() ? tex_hiz_depth_ : fallback_depth_tex_));
                RID uset_pre = UniformSetCacheRD::get_cache(sh_preprocess_, 0, u_pre);

                TypedArray<RDUniform> u_args;
                u_args.push_back(make_ssbo_uniform(0, buf_counters_));
                u_args.push_back(make_ssbo_uniform(1, buf_sort_args_));
                u_args.push_back(make_ubo_uniform(2, buf_prep_ubo_));
                RID uset_args = UniformSetCacheRD::get_cache(sh_prepare_sort_, 0, u_args);

                int64_t clp = rd->compute_list_begin();
                rd->compute_list_bind_compute_pipeline(clp, pip_preprocess_edit_);
                rd->compute_list_bind_uniform_set(clp, uset_pre, 0);
                rd->compute_list_dispatch(clp, (uploaded_point_count_ + 255u) / 256u, 1, 1);
                rd->compute_list_add_barrier(clp);
                rd->compute_list_bind_compute_pipeline(clp, pip_prepare_sort_);
                rd->compute_list_bind_uniform_set(clp, uset_args, 0);
                rd->compute_list_dispatch(clp, 1, 1, 1);
                rd->compute_list_end();

                rd->buffer_copy(buf_sort_args_, buf_indirect_cmd_, 8, 0, 28);
                has_valid_sort_cache_ = false;
                has_valid_image_cache_ = false;
            }

            TypedArray<RDUniform> u_id;
            u_id.push_back(make_ssbo_uniform(0, buf_projected_));
            RID uset_id = UniformSetCacheRD::get_cache(sh_id_pick_, 0, u_id);
            struct { float inv_w, inv_h, y_flip, alpha_th; } id_pc = {2.0f / float(vis_sz.x), 2.0f / float(vis_sz.y), vis_y_flip, 0.04f};
            PackedColorArray clear_id; clear_id.push_back(Color(0, 0, 0, 0));
            int64_t dl_id = rd->draw_list_begin(fb_id_pick_, RenderingDevice::DRAW_CLEAR_ALL, clear_id, 0.0f, 0);
            rd->draw_list_bind_render_pipeline(dl_id, pip_id_pick_);
            rd->draw_list_bind_uniform_set(dl_id, uset_id, 0);
            rd->draw_list_set_push_constant(dl_id, to_pba(id_pc), sizeof(id_pc));
            rd->draw_list_draw_indirect(dl_id, false, buf_indirect_cmd_, 12, 1, 16);
            rd->draw_list_end();
        }
        const uint32_t wg_count = (n + 255u) / 256u;
        const uint32_t words_needed = std::max<uint32_t>(8u, wg_count * 8u);
        if (!buf_sel_delta_.is_valid() || sel_delta_words_cap_ < words_needed) {
            if (buf_sel_delta_.is_valid()) rd->free_rid(buf_sel_delta_);
            sel_delta_words_cap_ = words_needed;
            buf_sel_delta_ = rd->storage_buffer_create(uint32_t(uint64_t(sel_delta_words_cap_) * 4u));
        }
        const uint32_t need_poly = std::max<uint32_t>(16u, uint32_t(poly_n));
        if (!buf_sel_poly_.is_valid() || sel_poly_cap_ < need_poly) {
            if (buf_sel_poly_.is_valid()) rd->free_rid(buf_sel_poly_);
            sel_poly_cap_ = std::max<uint32_t>(need_poly, 256u);
            buf_sel_poly_ = rd->storage_buffer_create(uint32_t(uint64_t(sel_poly_cap_) * 8u));
        }
        if (poly_n > 0) {
            PackedByteArray pb;
            pb.resize(int64_t(poly_n * 8));
            float *pf = reinterpret_cast<float *>(pb.ptrw());
            for (int64_t i = 0; i < poly_n; ++i) {
                pf[i * 2 + 0] = poly_ptr[i].x;
                pf[i * 2 + 1] = poly_ptr[i].y;
            }
            rd->buffer_update(buf_sel_poly_, 0, uint32_t(pb.size()), pb);
        }

        // Upload optional SAM 2.1 2D mask texture (freed immediately after dispatch)
        RID temp_mask_tex;
        RID active_mask_tex = dummy_mask_tex_;
        if (p_mode == 8 && mask_ptr && mw > 0 && mh > 0) {
            Ref<RDTextureFormat> mf; mf.instantiate();
            mf->set_format(RenderingDevice::DATA_FORMAT_R8_UNORM);
            mf->set_width(mw); mf->set_height(mh);
            mf->set_usage_bits(RenderingDevice::TEXTURE_USAGE_SAMPLING_BIT);
            TypedArray<PackedByteArray> init; init.push_back(mask_l8->get_data());
            temp_mask_tex = rd->texture_create(mf, Ref<RDTextureView>(memnew(RDTextureView)), init);
            if (temp_mask_tex.is_valid()) active_mask_tex = temp_mask_tex;
        }

        // Fill std140 SelectParamsUBO matching splat_select.comp bit-for-bit
        splat::SelectParamsUBO subo{};
        std::memcpy(subo.view_proj, vp_m, sizeof(float) * 16);
        subo.viewport_and_mode[0] = vw;
        subo.viewport_and_mode[1] = vh;
        subo.viewport_and_mode[2] = float(p_mode);
        subo.viewport_and_mode[3] = float(p_bool_op);
        subo.shape_params[0] = p_shape_params.x;
        subo.shape_params[1] = p_shape_params.y;
        subo.shape_params[2] = p_shape_params.z;
        subo.shape_params[3] = p_shape_params.w;
        subo.filter_color[0] = p_filter_color.r;
        subo.filter_color[1] = p_filter_color.g;
        subo.filter_color[2] = p_filter_color.b;
        subo.filter_color[3] = p_tolerance;
        subo.counts[0] = n;
        subo.counts[1] = uint32_t(poly_n);
        subo.counts[2] = use_vis_filter ? 1u : 0u;
        subo.counts[3] = words_needed;
        subo.mask_info[0] = float(mw);
        subo.mask_info[1] = float(mh);
        subo.mask_info[2] = y_sign;
        subo.mask_info[3] = selection_footprint_scale_;
        for (uint32_t i = 0; i < 64; ++i) splat::identity_mat4(subo.obj_mats[i]);
        for (const auto &o : session_->objects_vec()) {
            if (o.id >= 64) continue;
            std::memcpy(subo.obj_mats[o.id], o.matrix, sizeof(float) * 16);
            subo.obj_flags[o.id >> 2u][o.id & 3u] = (o.visible ? 1u : 0u) | (o.is_identity ? 0u : 2u);
        }
        subo.csg_header[0] = csg_prim_count_;
        subo.csg_header[1] = csg_op_count_;
        subo.csg_header[2] = csg_enabled_ ? 1u : 0u;
        subo.csg_header[3] = csg_invert_ ? 1u : 0u;
        for (uint32_t i = 0; i < csg_prim_count_; ++i) {
            subo.csg_kinds[i >> 2u][i & 3u] = csg_kinds_[i];
            std::memcpy(subo.csg_inv_mats[i], csg_inv_mats_[i], sizeof(float) * 16);
        }
        for (uint32_t i = 0; i < csg_op_count_; ++i) {
            subo.csg_ops[i >> 2u][i & 3u] = csg_ops_[i];
        }

        rd->buffer_update(buf_sel_ubo_, 0, sizeof(subo), to_pba(subo));

        TypedArray<RDUniform> usel;
        usel.push_back(make_ssbo_uniform(0, buf_geom_));
        usel.push_back(make_ssbo_uniform(1, buf_state_));
        usel.push_back(make_ssbo_uniform(2, buf_sel_poly_));
        usel.push_back(make_ssbo_uniform(3, buf_sel_vis_bits_));
        usel.push_back(make_ssbo_uniform(4, buf_sel_delta_));
        usel.push_back(make_ubo_uniform(5, buf_sel_ubo_));
        usel.push_back(make_sampler_tex_uniform(6, sampler_nearest_, active_mask_tex));
        RID uset_sel = temp_mask_tex.is_valid()
            ? rd->uniform_set_create(usel, sh_select_, 0)
            : UniformSetCacheRD::get_cache(sh_select_, 0, usel);

        int64_t cl = rd->compute_list_begin();
        if (use_vis_filter) {
            TypedArray<RDUniform> u_vs;
            u_vs.push_back(make_sampler_tex_uniform(0, sampler_nearest_, tex_id_pick_));
            u_vs.push_back(make_ssbo_uniform(1, buf_sel_vis_bits_));
            u_vs.push_back(make_ubo_uniform(2, buf_sel_ubo_));
            RID uset_vs = UniformSetCacheRD::get_cache(sh_vis_scatter_, 0, u_vs);
            rd->compute_list_bind_compute_pipeline(cl, pip_vis_scatter_);
            rd->compute_list_bind_uniform_set(cl, uset_vs, 0);
            rd->compute_list_dispatch(cl, (uint32_t(target_size_.x) + 7u) / 8u, (uint32_t(target_size_.y) + 7u) / 8u, 1);
            rd->compute_list_add_barrier(cl);
        }
        rd->compute_list_bind_compute_pipeline(cl, pip_select_);
        rd->compute_list_bind_uniform_set(cl, uset_sel, 0);
        rd->compute_list_dispatch(cl, wg_count, 1, 1);
        rd->compute_list_end();

        // Single compact 1-bit-per-splat readback (4.36 MiB for 35M splats, 32x smaller than buf_state_!)
        PackedByteArray bits_b = rd->buffer_get_data(buf_sel_delta_, 0, words_needed * 4u);
        if (temp_mask_tex.is_valid()) {
            rd->free_rid(uset_sel);
            rd->free_rid(temp_mask_tex);
        }

        const uint32_t actual_words = std::min(words_needed, uint32_t(bits_b.size() / 4));
        const uint32_t actual_qwords = actual_words / 2u;
        const uint64_t *qbits_ptr = reinterpret_cast<const uint64_t *>(bits_b.ptr());
        const uint32_t *bits_ptr = reinterpret_cast<const uint32_t *>(bits_b.ptr());
        const uint32_t uthreads = splat::pick_worker_threads(splat::AlgoThreadClass::BANDWIDTH_SCAN, actual_words, 4096u, 1024u);
        std::vector<std::vector<HistoryDeltaItem>> per_u(uthreads);
        std::vector<size_t> per_ch(uthreads, 0u);
        auto unpack_worker = [&](uint32_t tid) {
            uint32_t q0 = (actual_qwords * tid) / uthreads;
            uint32_t q1 = (actual_qwords * (tid + 1u)) / uthreads;
            auto &loc = per_u[tid];
            size_t ch = 0u;
            for (uint32_t qi = q0; qi < q1; ++qi) {
                uint64_t qw = qbits_ptr[qi];
                if (qw == 0ULL) continue; // fast-skip 64 unchanged splats in 1 cycle!
                uint32_t base_idx = qi << 6u;
                while (qw != 0ULL) {
                    uint32_t b = ctz64(qw);
                    qw &= (qw - 1ULL);
                    uint32_t idx = base_idx | b;
                    if (idx >= n) break;
                    uint32_t old_st = get_st(idx);
                    uint32_t new_st = old_st ^ splat::FLAG_SELECTED;
                    set_st(idx, new_st);
                    if (p_record_history) loc.push_back({idx, old_st, new_st});
                    ch++;
                }
            }
            // Handle trailing odd 32-bit word on last thread
            if (tid + 1u == uthreads && (actual_words & 1u) != 0u) {
                uint32_t wi = actual_words - 1u;
                uint32_t w = bits_ptr[wi];
                uint32_t base_idx = wi << 5u;
                while (w != 0u) {
                    uint32_t b = ctz32(w);
                    w &= (w - 1u);
                    uint32_t idx = base_idx | b;
                    if (idx >= n) break;
                    uint32_t old_st = get_st(idx);
                    uint32_t new_st = old_st ^ splat::FLAG_SELECTED;
                    set_st(idx, new_st);
                    if (p_record_history) loc.push_back({idx, old_st, new_st});
                    ch++;
                }
            }
            per_ch[tid] = ch;
        };
        if (uthreads > 1u) {
            std::vector<std::thread> ths;
            ths.reserve(uthreads - 1u);
            for (uint32_t t = 1u; t < uthreads; ++t) ths.emplace_back(unpack_worker, t);
            unpack_worker(0u);
            for (auto &th : ths) th.join();
        } else {
            unpack_worker(0u);
        }

        size_t total_ch = 0;
        for (size_t c : per_ch) total_ch += c;
        if (total_ch > 0) {
            if (p_record_history) {
                deltas.reserve(total_ch);
                for (const auto &v : per_u) deltas.insert(deltas.end(), v.begin(), v.end());
                session_->push_external_deltas(std::move(deltas), lbl, "select");
            } else {
                // Live preview mode: ZERO HistoryDeltaItem allocation + ZERO 139MB PCIe re-upload!
                session_->bump_state_revision();
            }
            // GPU buf_state_ is ALREADY updated in-place -> skip redundant 139 MB PCIe re-upload!
            uploaded_state_rev_ = session_->get_state_revision();
        }

        last_select_used_gpu_ = true;
        double ms = double(Time::get_singleton()->get_ticks_usec() - t0) / 1000.0;
        res["ok"] = true;
        res["used_gpu"] = true;
        res["changed"] = int64_t(total_ch);
        res["elapsed_ms"] = ms;
        res["counts"] = session_->get_counts();
        return res;
    }

    last_select_used_gpu_ = false;

    auto eval_csg_local = [&](float x, float y, float z) -> bool {
        if (csg_prim_count_ == 0 || csg_op_count_ == 0) return false;
        bool st[16]; int sp = 0;
        for (uint32_t i = 0; i < csg_op_count_ && i < 48; ++i) {
            uint32_t pk = csg_ops_[i], op = pk & 3u;
            if (op == 0u) {
                uint32_t idx = pk >> 2u;
                if (idx < csg_prim_count_) {
                    const float *m = csg_inv_mats_[idx];
                    float lx = m[0]*x + m[4]*y + m[8]*z + m[12];
                    float ly = m[1]*x + m[5]*y + m[9]*z + m[13];
                    float lz = m[2]*x + m[6]*y + m[10]*z + m[14];
                    uint32_t k = csg_kinds_[idx];
                    bool h = false;
                    if (k == 0u) h = (std::fabs(lx)<=1 && std::fabs(ly)<=1 && std::fabs(lz)<=1);
                    else if (k == 1u) h = (lx*lx+ly*ly+lz*lz<=1);
                    else if (k == 2u) h = (lx*lx+lz*lz<=1 && std::fabs(ly)<=1);
                    else if (k == 3u) h = (lz >= 0.0f);
                    else if (k == 4u) h = (lz <= 0.0f);
                    if (sp < 16) st[sp++] = h;
                }
            } else if (sp >= 2) {
                bool b = st[--sp], a = st[--sp];
                st[sp++] = (op == 1u) ? (a || b) : ((op == 2u) ? (a && !b) : (a && b));
            }
        }
        bool inside = (sp > 0) ? st[sp - 1] : false;
        return csg_invert_ ? !inside : inside;
    };

    // Exact Dan Sunday Non-Zero Winding Number (1:1 parity with GPU shader & V1.9 selection.js)
    auto point_in_poly_cpu = [&](float px, float py) -> bool {
        if (poly_n < 3) return false;
        int wn = 0;
        for (int64_t a = 0, b = poly_n - 1; a < poly_n; b = a++) {
            float x1 = poly_ptr[b].x, y1 = poly_ptr[b].y;
            float x2 = poly_ptr[a].x, y2 = poly_ptr[a].y;
            if (y1 <= py) {
                if (y2 > py && (x2 - x1) * (py - y1) - (px - x1) * (y2 - y1) > 0.0f) wn++;
            } else {
                if (y2 <= py && (x2 - x1) * (py - y1) - (px - x1) * (y2 - y1) < 0.0f) wn--;
            }
        }
        return wn != 0;
    };

    auto near_poly_edge_cpu = [&](float px, float py, float r_px) -> bool {
        if (poly_n < 2 || r_px <= 0.0f) return false;
        float r2 = r_px * r_px;
        for (int64_t a = 0, b = poly_n - 1; a < poly_n; b = a++) {
            float ax = poly_ptr[b].x, ay = poly_ptr[b].y;
            float dx = poly_ptr[a].x - ax, dy = poly_ptr[a].y - ay;
            float denom = std::max(dx * dx + dy * dy, 1e-6f);
            float t = std::clamp(((px - ax) * dx + (py - ay) * dy) / denom, 0.0f, 1.0f);
            float ex = px - (ax + dx * t), ey = py - (ay + dy * t);
            if (ex * ex + ey * ey <= r2) return true;
        }
        return false;
    };

    auto near_brush_stroke_cpu = [&](float px, float py, float r_px) -> bool {
        if (poly_n <= 0) return false;
        float r2 = r_px * r_px;
        if (poly_n == 1) {
            float dx = px - poly_ptr[0].x, dy = py - poly_ptr[0].y;
            return dx * dx + dy * dy <= r2;
        }
        for (int64_t k = 1; k < poly_n; ++k) {
            float ax = poly_ptr[k - 1].x, ay = poly_ptr[k - 1].y;
            float dx = poly_ptr[k].x - ax, dy = poly_ptr[k].y - ay;
            float denom = std::max(dx * dx + dy * dy, 1e-6f);
            float t = std::clamp(((px - ax) * dx + (py - ay) * dy) / denom, 0.0f, 1.0f);
            float ex = px - (ax + dx * t), ey = py - (ay + dy * t);
            if (ex * ex + ey * ey <= r2) return true;
        }
        return false;
    };

    const bool use_whole_gaussian = (selection_footprint_scale_ > 1e-4f) && (p_mode <= 3);
    auto compute_ellipse_px_cpu = [&](const splat::SplatBaseGeom &g, uint32_t oid, float ndc_x, float ndc_y, float cw,
                                      float &out_ex, float &out_ey, float &out_maj) {
        float sx = std::exp(std::clamp(splat::half_to_float(uint16_t(g.scale_xy_f16 & 0xFFFFu)), -18.0f, 10.0f));
        float sy = std::exp(std::clamp(splat::half_to_float(uint16_t(g.scale_xy_f16 >> 16)), -18.0f, 10.0f));
        float sz = std::exp(std::clamp(splat::half_to_float(uint16_t(g.scale_z_qw_f16 & 0xFFFFu)), -18.0f, 10.0f));
        float qx = splat::half_to_float(uint16_t(g.quat_xy_f16 & 0xFFFFu));
        float qy = splat::half_to_float(uint16_t(g.quat_xy_f16 >> 16));
        float qz = splat::half_to_float(uint16_t(g.quat_z_shlabel & 0xFFFFu));
        float qw = splat::half_to_float(uint16_t(g.scale_z_qw_f16 >> 16));
        float qlen = std::sqrt(qx * qx + qy * qy + qz * qz + qw * qw);
        if (qlen > 1e-6f) {
            float invq = 1.0f / qlen;
            qx *= invq; qy *= invq; qz *= invq; qw *= invq;
        } else {
            qx = 0.0f; qy = 0.0f; qz = 0.0f; qw = 1.0f;
        }
        float x2 = qx + qx, y2 = qy + qy, z2 = qz + qz;
        float xx = qx * x2, xy = qx * y2, xz = qx * z2;
        float yy = qy * y2, yz = qy * z2, zz = qz * z2;
        float wx = qw * x2, wy = qw * y2, wz = qw * z2;

        float cols[3][3] = {
            {(1.0f - (yy + zz)) * sx, (xy + wz) * sx, (xz - wy) * sx},
            {(xy - wz) * sy, (1.0f - (xx + zz)) * sy, (yz + wx) * sy},
            {(xz + wy) * sz, (yz - wx) * sz, (1.0f - (xx + yy)) * sz}
        };
        if (obj_non_id[oid]) {
            const float *m = obj_mats[oid];
            for (int k = 0; k < 3; ++k) {
                float vx = cols[k][0], vy = cols[k][1], vz = cols[k][2];
                cols[k][0] = m[0] * vx + m[4] * vy + m[8] * vz;
                cols[k][1] = m[1] * vx + m[5] * vy + m[9] * vz;
                cols[k][2] = m[2] * vx + m[6] * vy + m[10] * vz;
            }
        }
        float sxx = 0.0f, sxy = 0.0f, syy = 0.0f;
        float inv_cw = is_ortho ? 1.0f : (1.0f / std::max(cw, 1e-5f));
        for (int k = 0; k < 3; ++k) {
            float vx = cols[k][0], vy = cols[k][1], vz = cols[k][2];
            float cx = vp_m[0] * vx + vp_m[4] * vy + vp_m[8] * vz;
            float cy = vp_m[1] * vx + vp_m[5] * vy + vp_m[9] * vz;
            float dw = vp_m[3] * vx + vp_m[7] * vy + vp_m[11] * vz;
            float dx = is_ortho ? cx : (cx - ndc_x * dw) * inv_cw;
            float dy = is_ortho ? cy : (cy - ndc_y * dw) * inv_cw;
            sxx += dx * dx;
            sxy += dx * dy;
            syy += dy * dy;
        }
        const float kSigma = std::clamp(selection_footprint_scale_, 0.25f, 4.0f);
        float ex_ndc = std::min(0.8f, kSigma * std::sqrt(std::max(0.0f, sxx)));
        float ey_ndc = std::min(0.8f, kSigma * std::sqrt(std::max(0.0f, syy)));
        float mid = 0.5f * (sxx + syy);
        float disc = std::sqrt(std::max(0.0f, (sxx - syy) * (sxx - syy) * 0.25f + sxy * sxy));
        float maj_ndc = std::min(0.8f, kSigma * std::sqrt(std::max(0.0f, mid + disc)));
        out_ex = ex_ndc * (0.5f * vw);
        out_ey = ey_ndc * (0.5f * vh);
        out_maj = maj_ndc * (0.5f * std::max(vw, vh));
    };

    // CPU Fallback Visible-Only Z-Buffer (mirrors GPU R32UI Reverse-Z occlusion for headless tests & CPU fallback!)
    std::vector<uint8_t> cpu_vis_mask;
    if (use_vis_filter) {
        const float z_scale = std::min(1.0f, 960.0f / std::max({vw, vh, 1.0f}));
        const int zw = std::max(64, int(std::round(vw * z_scale)));
        const int zh = std::max(64, int(std::round(vh * z_scale)));
        std::vector<float> zbuf(size_t(zw) * size_t(zh), -1.0f);
        std::vector<uint32_t> idbuf(size_t(zw) * size_t(zh), 0u);
        for (uint32_t i = 0; i < n; ++i) {
            uint32_t st = get_st(i);
            if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN | splat::FLAG_LOCKED)) continue;
            uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
            if (!obj_vis[oid]) continue;
            const auto &g = get_gm(i);
            if (((g.rgba8 >> 24u) & 0xFFu) < 10u) continue; // alpha < ~0.04
            float wx = g.px, wy = g.py, wz = g.pz;
            if (obj_non_id[oid]) {
                const float *m = obj_mats[oid];
                float nx = m[0]*wx + m[4]*wy + m[8]*wz + m[12];
                float ny = m[1]*wx + m[5]*wy + m[9]*wz + m[13];
                float nz = m[2]*wx + m[6]*wy + m[10]*wz + m[14];
                wx = nx; wy = ny; wz = nz;
            }
            float cx = vp_m[0]*wx + vp_m[4]*wy + vp_m[8]*wz + vp_m[12];
            float cy = vp_m[1]*wx + vp_m[5]*wy + vp_m[9]*wz + vp_m[13];
            float cz = vp_m[2]*wx + vp_m[6]*wy + vp_m[10]*wz + vp_m[14];
            float cw = vp_m[3]*wx + vp_m[7]*wy + vp_m[11]*wz + vp_m[15];
            if (!is_ortho && cw <= 1e-5f) continue;
            float invw = is_ortho ? 1.0f : (1.0f / cw);
            float ndc_x = cx * invw, ndc_y = cy * invw, ndc_z = cz * invw;
            if (ndc_z < 0.0f || ndc_z > 1.0f) continue;
            float sx = (ndc_x * 0.5f + 0.5f) * float(zw);
            float sy = (0.5f - ndc_y * 0.5f * y_sign) * float(zh);
            float ex_px = 0.0f, ey_px = 0.0f, maj_px = 0.0f;
            compute_ellipse_px_cpu(g, oid, ndc_x, ndc_y, cw, ex_px, ey_px, maj_px);
            int rx = std::clamp(int(std::ceil(ex_px * z_scale * 0.65f)), 0, 12);
            int ry = std::clamp(int(std::ceil(ey_px * z_scale * 0.65f)), 0, 12);
            int px_c = int(std::floor(sx));
            int py_c = int(std::floor(sy));
            int x0 = std::max(0, px_c - rx), x1 = std::min(zw - 1, px_c + rx);
            int y0 = std::max(0, py_c - ry), y1 = std::min(zh - 1, py_c + ry);
            float inv_rx2 = 1.0f / float(std::max(1, rx * rx));
            float inv_ry2 = 1.0f / float(std::max(1, ry * ry));
            for (int py = y0; py <= y1; ++py) {
                float dy = float(py - py_c);
                for (int px = x0; px <= x1; ++px) {
                    float dx = float(px - px_c);
                    if (rx > 0 && ry > 0 && (dx * dx * inv_rx2 + dy * dy * inv_ry2) > 1.0f) continue;
                    size_t off = size_t(py) * size_t(zw) + size_t(px);
                    if (ndc_z > zbuf[off]) { // Reverse-Z: larger ndc_z is closer
                        zbuf[off] = ndc_z;
                        idbuf[off] = i + 1u;
                    }
                }
            }
        }
        cpu_vis_mask.assign(n, 0u);
        for (uint32_t id1 : idbuf) {
            if (id1 > 0u && (id1 - 1u) < n) cpu_vis_mask[id1 - 1u] = 1u;
        }
    }

    // Multi-threaded SIMD-friendly scan (per-class adaptive cap up to 24 threads, cancellable via SplatAlgorithms::request_cancel!)
    const uint32_t threads_n = splat::pick_worker_threads(splat::AlgoThreadClass::BANDWIDTH_SCAN, n, 131072u, 65536u);
    std::vector<std::vector<HistoryDeltaItem>> per_t(threads_n);
    std::vector<size_t> per_ch_cpu(threads_n, 0u);

    auto worker = [&](uint32_t tid) {
        const uint32_t s_i = uint32_t((uint64_t(n) * tid) / threads_n);
        const uint32_t e_i = uint32_t((uint64_t(n) * (tid + 1)) / threads_n);
        auto &loc_d = per_t[tid];
        size_t ch = 0u;

        for (uint32_t i = s_i; i < e_i; ++i) {
            if ((i & 65535u) == 0u && SplatAlgorithms::is_cancel_requested()) break;
            uint32_t st = get_st(i);
            if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN | splat::FLAG_LOCKED)) continue;
            uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
            if (!obj_vis[oid]) continue;

            const auto &g = get_gm(i);
            float wx = g.px, wy = g.py, wz = g.pz;
            if (obj_non_id[oid]) {
                const float *m = obj_mats[oid];
                float nx = m[0]*wx + m[4]*wy + m[8]*wz + m[12];
                float ny = m[1]*wx + m[5]*wy + m[9]*wz + m[13];
                float nz = m[2]*wx + m[6]*wy + m[10]*wz + m[14];
                wx = nx; wy = ny; wz = nz;
            }

            // Active CSG scope constrains screen-space selection tools (matching V1.9 contract!)
            if (p_mode != 4 && csg_enabled_ && csg_prim_count_ > 0 && !eval_csg_local(wx, wy, wz)) {
                if (p_bool_op == 0 && (st & splat::FLAG_SELECTED)) {
                    uint32_t ns = st & ~splat::FLAG_SELECTED;
                    if (p_record_history) loc_d.push_back({i, st, ns});
                    set_st(i, ns);
                    ch++;
                }
                continue;
            }

            bool hit = false;
            if (p_mode <= 3 || p_mode == 8) {
                float cx = vp_m[0]*wx + vp_m[4]*wy + vp_m[8]*wz + vp_m[12];
                float cy = vp_m[1]*wx + vp_m[5]*wy + vp_m[9]*wz + vp_m[13];
                float cz = vp_m[2]*wx + vp_m[6]*wy + vp_m[10]*wz + vp_m[14];
                float cw = vp_m[3]*wx + vp_m[7]*wy + vp_m[11]*wz + vp_m[15];
                if (is_ortho || cw > 1e-5f) {
                    float invw = is_ortho ? 1.0f : (1.0f / cw);
                    float ndc_x = cx * invw, ndc_y = cy * invw, ndc_z = cz * invw;
                    if (ndc_z >= 0.0f && ndc_z <= 1.0f) {
                        float sx = (ndc_x * 0.5f + 0.5f) * vw;
                        float sy = (0.5f - ndc_y * 0.5f * y_sign) * vh;
                        float ex_px = 0.0f, ey_px = 0.0f, maj_px = 0.0f;
                        if (use_whole_gaussian) {
                            compute_ellipse_px_cpu(g, oid, ndc_x, ndc_y, cw, ex_px, ey_px, maj_px);
                        }
                        if (p_mode == 0) {
                            hit = (sx + ex_px >= p_shape_params.x && sx - ex_px <= p_shape_params.z &&
                                   sy + ey_px >= p_shape_params.y && sy - ey_px <= p_shape_params.w);
                        } else if (p_mode == 1) {
                            float dx = (sx - p_shape_params.x) / std::max(1e-4f, p_shape_params.z + ex_px);
                            float dy = (sy - p_shape_params.y) / std::max(1e-4f, p_shape_params.w + ey_px);
                            hit = (dx * dx + dy * dy) <= 1.0f;
                        } else if (p_mode == 2 && poly_n >= 3) {
                            if (sx + ex_px >= p_shape_params.x && sx - ex_px <= p_shape_params.z &&
                                sy + ey_px >= p_shape_params.y && sy - ey_px <= p_shape_params.w) {
                                hit = point_in_poly_cpu(sx, sy);
                                if (!hit && maj_px > 0.0f) {
                                    hit = point_in_poly_cpu(sx + ex_px, sy) ||
                                          point_in_poly_cpu(sx - ex_px, sy) ||
                                          point_in_poly_cpu(sx, sy + ey_px) ||
                                          point_in_poly_cpu(sx, sy - ey_px) ||
                                          near_poly_edge_cpu(sx, sy, maj_px);
                                }
                            }
                        } else if (p_mode == 3) {
                            if (poly_n > 0) {
                                float br = std::max(1.0f, p_tolerance) + maj_px;
                                if (sx >= (p_shape_params.x - br) && sx <= (p_shape_params.z + br) &&
                                    sy >= (p_shape_params.y - br) && sy <= (p_shape_params.w + br)) {
                                    hit = near_brush_stroke_cpu(sx, sy, br);
                                }
                            } else {
                                float dx = sx - p_shape_params.x, dy = sy - p_shape_params.y;
                                float br = p_shape_params.z + maj_px;
                                hit = (dx * dx + dy * dy) <= (br * br);
                            }
                        } else if (p_mode == 8 && mask_ptr && mw > 0 && mh > 0) {
                            int mx = int(sx / vw * float(mw));
                            int my = int(sy / vh * float(mh));
                            if (mx >= 0 && mx < mw && my >= 0 && my < mh) hit = mask_ptr[my * mw + mx] > 127u;
                        }
                    }
                }
                if (hit && use_vis_filter && i < cpu_vis_mask.size() && cpu_vis_mask[i] == 0u) {
                    hit = false;
                }
            } else if (p_mode == 4) {
                hit = eval_csg_local(wx, wy, wz);
            } else if (p_mode == 5) {
                float r = float(g.rgba8 & 0xFFu) / 255.0f;
                float gr = float((g.rgba8 >> 8) & 0xFFu) / 255.0f;
                float b = float((g.rgba8 >> 16) & 0xFFu) / 255.0f;
                float tol = std::max(0.0f, p_tolerance);
                if (p_shape_params.x > 0.5f) {
                    auto rgb2hsl_cpu = [](float cr, float cg, float cb, float &oh, float &os, float &ol) {
                        float maxc = std::max({cr, cg, cb});
                        float minc = std::min({cr, cg, cb});
                        ol = (maxc + minc) * 0.5f;
                        float d = maxc - minc;
                        oh = 0.0f; os = 0.0f;
                        if (d > 1e-6f) {
                            os = (ol < 0.5f) ? (d / (maxc + minc)) : (d / (2.0f - maxc - minc));
                            if (maxc == cr) oh = (cg - cb) / d + (cg < cb ? 6.0f : 0.0f);
                            else if (maxc == cg) oh = (cb - cr) / d + 2.0f;
                            else oh = (cr - cg) / d + 4.0f;
                            oh *= 0.16666667f;
                        }
                    };
                    float h, s, l, th, ts, tl;
                    rgb2hsl_cpu(r, gr, b, h, s, l);
                    rgb2hsl_cpu(p_filter_color.r, p_filter_color.g, p_filter_color.b, th, ts, tl);
                    float dh = std::fabs(h - th);
                    dh = std::min(dh, 1.0f - dh);
                    float ds = std::fabs(s - ts);
                    float dl = std::fabs(l - tl);
                    hit = (dh <= tol * 0.45f && ds <= tol * 1.4f && dl <= tol * 1.4f);
                } else {
                    float dr = r - p_filter_color.r, dg = gr - p_filter_color.g, db = b - p_filter_color.b;
                    hit = (dr*dr + dg*dg + db*db) <= (tol * tol * 3.0f);
                }
            } else if (p_mode == 6) {
                int a8 = int((g.rgba8 >> 24u) & 0xFFu);
                float lo_f = std::min(p_shape_params.x, p_shape_params.y);
                float hi_f = std::max(p_shape_params.x, p_shape_params.y);
                int lo = int(std::ceil(lo_f * 255.0f - 1e-4f));
                int hi = int(std::floor(hi_f * 255.0f + 1e-4f));
                hit = (a8 >= lo && a8 <= hi);
            } else if (p_mode == 7) {
                float obj_mul = 1.0f;
                if (obj_non_id[oid]) {
                    const float *m = obj_mats[oid];
                    float os0 = std::sqrt(m[0]*m[0] + m[1]*m[1] + m[2]*m[2]);
                    float os1 = std::sqrt(m[4]*m[4] + m[5]*m[5] + m[6]*m[6]);
                    float os2 = std::sqrt(m[8]*m[8] + m[9]*m[9] + m[10]*m[10]);
                    obj_mul = ((os0 > 1e-6f ? os0 : 1.0f) + (os1 > 1e-6f ? os1 : 1.0f) + (os2 > 1e-6f ? os2 : 1.0f)) * 0.33333333f;
                }
                float sx = std::exp(std::clamp(splat::half_to_float(uint16_t(g.scale_xy_f16 & 0xFFFFu)), -18.0f, 10.0f)) * obj_mul;
                float sy = std::exp(std::clamp(splat::half_to_float(uint16_t(g.scale_xy_f16 >> 16)), -18.0f, 10.0f)) * obj_mul;
                float sz = std::exp(std::clamp(splat::half_to_float(uint16_t(g.scale_z_qw_f16 & 0xFFFFu)), -18.0f, 10.0f)) * obj_mul;
                float mx = std::max({sx, sy, sz});
                float mn = std::max(1e-6f, std::min({sx, sy, sz}));
                float metric = mx;
                if (p_shape_params.z > 1.5f) metric = mx / mn;
                else if (p_shape_params.z > 0.5f) metric = (sx + sy + sz) * 0.33333333f;
                float lo_f = std::min(p_shape_params.x, p_shape_params.y);
                float hi_f = std::max(p_shape_params.x, p_shape_params.y);
                hit = (metric >= lo_f && metric <= hi_f);
            }

            bool was = (st & splat::FLAG_SELECTED) != 0u;
            bool now = was;
            if (p_bool_op == 0) now = hit;
            else if (p_bool_op == 1) now = was || hit;
            else if (p_bool_op == 2) now = was && !hit;
            else if (p_bool_op == 3) now = was && hit;

            if (now != was) {
                uint32_t ns = now ? (st | splat::FLAG_SELECTED) : (st & ~splat::FLAG_SELECTED);
                if (p_record_history) loc_d.push_back({i, st, ns});
                set_st(i, ns);
                ch++;
            }
        }
        per_ch_cpu[tid] = ch;
    };

    if (threads_n > 1) {
        std::vector<std::thread> ths;
        ths.reserve(threads_n - 1u);
        for (uint32_t t = 1; t < threads_n; ++t) ths.emplace_back(worker, t);
        worker(0);
        for (auto &th : ths) th.join();
    } else {
        worker(0);
    }

    size_t total_ch = 0;
    for (size_t c : per_ch_cpu) total_ch += c;
    if (total_ch > 0) {
        if (p_record_history) {
            deltas.reserve(total_ch);
            for (auto &v : per_t) deltas.insert(deltas.end(), v.begin(), v.end());
            session_->push_external_deltas(std::move(deltas), lbl, "select");
        } else {
            session_->bump_state_revision();
        }
    }

    double ms = double(Time::get_singleton()->get_ticks_usec() - t0) / 1000.0;
    res["ok"] = true;
    res["used_gpu"] = false;
    res["changed"] = int64_t(total_ch);
    res["elapsed_ms"] = ms;
    res["counts"] = session_->get_counts();
    return res;
}

namespace {

// Exact 12-iteration 3x3 symmetric Jacobi eigensolver (1:1 port of V1.9 surface-picker.js smallestEigenvector3x3)
static Vector3 smallest_eigenvector_3x3(double c00, double c01, double c02, double c11, double c12, double c22) {
    double A[3][3] = {
        {c00, c01, c02},
        {c01, c11, c12},
        {c02, c12, c22}
    };
    double V[3][3] = {
        {1.0, 0.0, 0.0},
        {0.0, 1.0, 0.0},
        {0.0, 0.0, 1.0}
    };
    for (int iter = 0; iter < 12; ++iter) {
        int p = 0, q = 1;
        double max_off = std::fabs(A[0][1]);
        if (std::fabs(A[0][2]) > max_off) { p = 0; q = 2; max_off = std::fabs(A[0][2]); }
        if (std::fabs(A[1][2]) > max_off) { p = 1; q = 2; max_off = std::fabs(A[1][2]); }
        if (max_off < 1e-10) break;
        double tau = (A[q][q] - A[p][p]) / (2.0 * A[p][q]);
        double t = (tau >= 0.0)
            ? (1.0 / (tau + std::sqrt(1.0 + tau * tau)))
            : (-1.0 / (-tau + std::sqrt(1.0 + tau * tau)));
        double c = 1.0 / std::sqrt(1.0 + t * t);
        double s = t * c;
        double app = A[p][p], aqq = A[q][q], apq = A[p][q];
        A[p][p] = c * c * app - 2.0 * s * c * apq + s * s * aqq;
        A[q][q] = s * s * app + 2.0 * s * c * apq + c * c * aqq;
        A[p][q] = A[q][p] = 0.0;
        int r = 3 - p - q;
        double arp = A[r][p], arq = A[r][q];
        A[r][p] = A[p][r] = c * arp - s * arq;
        A[r][q] = A[q][r] = s * arp + c * arq;
        for (int k = 0; k < 3; ++k) {
            double vkp = V[k][p], vkq = V[k][q];
            V[k][p] = c * vkp - s * vkq;
            V[k][q] = s * vkp + c * vkq;
        }
    }
    int min_idx = 0;
    if (A[1][1] < A[min_idx][min_idx]) min_idx = 1;
    if (A[2][2] < A[min_idx][min_idx]) min_idx = 2;
    const float nx_v = static_cast<float>(V[0][min_idx]);
    const float ny_v = static_cast<float>(V[1][min_idx]);
    const float nz_v = static_cast<float>(V[2][min_idx]);
    Vector3 nrm(nx_v, ny_v, nz_v);
    float len = nrm.length();
    return (len > 1e-6f) ? (nrm / len) : Vector3(0.0f, 1.0f, 0.0f);
}

static inline Vector3 xform_point_world(const splat::SplatBaseGeom &g, uint32_t oid, const float obj_mats[64][16], const uint8_t obj_non_id[64]) {
    if (oid < 64u && obj_non_id[oid]) {
        const float *m = obj_mats[oid];
        return Vector3(
            m[0] * g.px + m[4] * g.py + m[8] * g.pz + m[12],
            m[1] * g.px + m[5] * g.py + m[9] * g.pz + m[13],
            m[2] * g.px + m[6] * g.py + m[10] * g.pz + m[14]);
    }
    return Vector3(g.px, g.py, g.pz);
}

struct SurfaceSampleResult {
    bool hit = false;
    int32_t idx = -1;
    Vector3 world_pos;
    Vector3 normal;
    float depth = 0.0f;
};

// Exact V1.9 SolidSurfacePicker::_sampleWindow() (5x5 45th-pct median depth + center preference + 9x9 Jacobi PCA normal)
static SurfaceSampleResult sample_surface_window_grid(
    const uint32_t *grid, int32_t gw, int32_t gh, int32_t cx, int32_t cy,
    const splat::SplatAssetData *asset, const std::vector<uint32_t> &state,
    const float obj_mats[64][16], const uint8_t obj_vis[64], const uint8_t obj_non_id[64],
    const float view_m[16], const Vector3 &cam_pos) {

    SurfaceSampleResult out;
    const uint32_t n = asset->point_count;

    struct CoreHit {
        uint32_t idx;
        Vector3 wp;
        float depth;
        int d2;
    };
    CoreHit core_hits[25];
    uint32_t seen_core[25];
    int core_cnt = 0;

    // 1. Collect solid hits in 5x5 core window for robust median-depth selection (rejects single-splat floaters!)
    for (int dy = -2; dy <= 2; ++dy) {
        int py = cy + dy;
        if (py < 0 || py >= gh) continue;
        for (int dx = -2; dx <= 2; ++dx) {
            int px = cx + dx;
            if (px < 0 || px >= gw) continue;
            uint32_t id1 = grid[size_t(py) * size_t(gw) + size_t(px)];
            if (id1 == 0u) continue;
            uint32_t idx = id1 - 1u;
            if (idx >= n) continue;
            uint32_t st = state[idx];
            if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN)) continue;
            uint32_t oid = (st >> 8u) & 0xFFFFu;
            if (oid < 64u && !obj_vis[oid]) continue;
            bool dup = false;
            for (int k = 0; k < core_cnt; ++k) {
                if (seen_core[k] == idx) { dup = true; break; }
            }
            if (dup) continue;
            seen_core[core_cnt] = idx;
            Vector3 wp = xform_point_world(asset->geom[idx], oid, obj_mats, obj_non_id);
            float cam_z = view_m[2] * wp.x + view_m[6] * wp.y + view_m[10] * wp.z + view_m[14];
            float depth = -cam_z;
            core_hits[core_cnt++] = {idx, wp, depth, dx * dx + dy * dy};
        }
    }
    if (core_cnt == 0) return out;

    // Median-depth pick: sort ascending by camera depth and take 45th percentile
    std::sort(core_hits, core_hits + core_cnt, [](const CoreHit &a, const CoreHit &b) {
        return a.depth < b.depth;
    });
    int chosen_i = std::min(core_cnt - 1, int(std::floor(double(core_cnt) * 0.45)));
    CoreHit chosen = core_hits[chosen_i];

    // Prefer center pixel if its depth is consistent with the median cluster!
    for (int k = 0; k < core_cnt; ++k) {
        if (core_hits[k].d2 == 0) {
            float spread = std::max(0.03f, std::fabs(chosen.depth) * 0.035f);
            if (std::fabs(core_hits[k].depth - chosen.depth) <= spread) {
                chosen = core_hits[k];
            }
            break;
        }
    }

    // 2. Gather depth-coherent neighborhood in 9x9 window (dy/dx in [-4..4], exact V1.9 lines 164-183)
    Vector3 neigh[81];
    uint32_t seen_n[81];
    int neigh_cnt = 0;
    int seen_n_cnt = 0;
    const float depth_tol = std::max(0.06f, std::fabs(chosen.depth) * 0.08f);

    for (int dy = -4; dy <= 4; ++dy) {
        int py = cy + dy;
        if (py < 0 || py >= gh) continue;
        for (int dx = -4; dx <= 4; ++dx) {
            int px = cx + dx;
            if (px < 0 || px >= gw) continue;
            uint32_t id1 = grid[size_t(py) * size_t(gw) + size_t(px)];
            if (id1 == 0u) continue;
            uint32_t idx = id1 - 1u;
            if (idx >= n) continue;
            bool dup = false;
            for (int k = 0; k < seen_n_cnt; ++k) {
                if (seen_n[k] == idx) { dup = true; break; }
            }
            if (dup) continue;
            seen_n[seen_n_cnt++] = idx;
            uint32_t st = state[idx];
            if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN)) continue;
            uint32_t oid = (st >> 8u) & 0xFFFFu;
            if (oid < 64u && !obj_vis[oid]) continue;
            Vector3 wp = xform_point_world(asset->geom[idx], oid, obj_mats, obj_non_id);
            float d = -(view_m[2] * wp.x + view_m[6] * wp.y + view_m[10] * wp.z + view_m[14]);
            if (std::fabs(d - chosen.depth) <= depth_tol) {
                neigh[neigh_cnt++] = wp;
            }
        }
    }

    Vector3 to_cam = cam_pos - chosen.wp;
    float to_cam_len = to_cam.length();
    to_cam = (to_cam_len > 1e-6f) ? (to_cam / to_cam_len) : Vector3(0.0f, 1.0f, 0.0f);
    Vector3 normal = to_cam;

    if (neigh_cnt >= 5) {
        double mx = 0.0, my = 0.0, mz = 0.0;
        for (int k = 0; k < neigh_cnt; ++k) {
            mx += double(neigh[k].x);
            my += double(neigh[k].y);
            mz += double(neigh[k].z);
        }
        double inv = 1.0 / double(neigh_cnt);
        mx *= inv; my *= inv; mz *= inv;
        double c00 = 0.0, c01 = 0.0, c02 = 0.0, c11 = 0.0, c12 = 0.0, c22 = 0.0;
        for (int k = 0; k < neigh_cnt; ++k) {
            double rx = double(neigh[k].x) - mx;
            double ry = double(neigh[k].y) - my;
            double rz = double(neigh[k].z) - mz;
            c00 += rx * rx; c01 += rx * ry; c02 += rx * rz;
            c11 += ry * ry; c12 += ry * rz; c22 += rz * rz;
        }
        Vector3 nrm = smallest_eigenvector_3x3(c00, c01, c02, c11, c12, c22);
        if (nrm.length_squared() > 0.5f) {
            if (nrm.dot(to_cam) < 0.0f) nrm = -nrm;
            normal = nrm;
        }
    }

    out.hit = true;
    out.idx = int32_t(chosen.idx);
    out.world_pos = chosen.wp;
    out.normal = normal;
    out.depth = chosen.depth;
    return out;
}

} // anonymous namespace

Dictionary SplatRDEngine::pick_surface_impl(
    const Vector2i &p_pixel,
    const Transform3D &p_cam_xform,
    const Projection &p_cam_proj,
    const Vector2i &p_viewport_size,
    bool p_allow_soft_fallback,
    bool p_allow_mist_fallback) {

    Dictionary res;
    std::lock_guard<std::mutex> lk(mutex_);
    if (session_.is_null() || !session_->has_asset()) { res["hit"] = false; return res; }

    auto asset = session_->asset_ptr();
    const auto &state = session_->state_vec();
    const uint32_t n = asset->point_count;
    if (n == 0u) { res["hit"] = false; return res; }

    const int32_t vw_i = std::max(1, p_viewport_size.x);
    const int32_t vh_i = std::max(1, p_viewport_size.y);
    const float vw = float(vw_i);
    const float vh = float(vh_i);
    const float nx = std::clamp(float(p_pixel.x) / vw, 0.0f, 1.0f);
    const float ny = std::clamp(float(p_pixel.y) / vh, 0.0f, 1.0f);

    // Exact V1.9 downsampled pick grid sizing (max dimension = 512, min = 64)
    const float scale = std::min(1.0f, 512.0f / float(std::max(vw_i, vh_i)));
    const int32_t pw = std::max(64, int32_t(std::lround(vw * scale)));
    const int32_t ph = std::max(64, int32_t(std::lround(vh * scale)));
    const int32_t cx = std::clamp(int32_t(std::lround(nx * float(pw - 1))), 0, pw - 1);
    const int32_t cy = std::clamp(int32_t(std::lround(ny * float(ph - 1))), 0, ph - 1);

    float view_m[16], proj_m[16], vp_m[16];
    const Transform3D view_xf = p_cam_xform.affine_inverse();
    write_transform_col_major(view_xf, view_m);
    write_proj_col_major(p_cam_proj, proj_m);
    mul_mat4_col(proj_m, view_m, vp_m);
    const float y_sign = (p_cam_proj.columns[1].y < 0.0f) ? -1.0f : 1.0f;
    const bool is_ortho = p_cam_proj.is_orthogonal();

    float obj_mats[64][16];
    uint8_t obj_vis[64] = {};
    uint8_t obj_non_id[64] = {};
    for (uint32_t i = 0; i < 64u; ++i) splat::identity_mat4(obj_mats[i]);
    for (const auto &o : session_->objects_vec()) {
        if (o.id < 64u) {
            std::memcpy(obj_mats[o.id], o.matrix, sizeof(float) * 16);
            obj_vis[o.id] = o.visible ? 1u : 0u;
            obj_non_id[o.id] = o.is_identity ? 0u : 1u;
        }
    }

    const bool is_centers = (display_mode_ == splat::DISPLAY_CENTERS) || (render_profile_ == splat::PROFILE_SAFE);
    const float primary_thresh = is_centers ? 0.0f : 0.45f;

    // Build exact cache signature (matching V1.9 SolidSurfacePicker::_buildSig + full multi-object & state rev)
    uint64_t base_sig = 14695981039346656037ULL;
    base_sig = fnv1a_pod(session_->get_asset_revision(), base_sig);
    base_sig = fnv1a_pod(session_->get_state_revision(), base_sig);
    base_sig = fnv1a_pod(display_mode_, base_sig);
    base_sig = fnv1a_pod(render_profile_, base_sig);
    base_sig = fnv1a_pod(vw_i, base_sig);
    base_sig = fnv1a_pod(vh_i, base_sig);
    base_sig = fnv1a_pod(is_ortho, base_sig);
    base_sig = fnv1a_pod(isolate_selected_, base_sig);
    base_sig = fnv1a_pod(opacity_mul_, base_sig);
    base_sig = fnv1a_pod(splat_scale_, base_sig);
    // Quantize camera pose slightly like V1.9 toFixed(3)/toFixed(2) while keeping exact responsiveness
    int32_t qcam[14] = {
        int32_t(std::lround(view_m[0] * 1000.0f)), int32_t(std::lround(view_m[4] * 1000.0f)),
        int32_t(std::lround(view_m[8] * 1000.0f)), int32_t(std::lround(view_m[1] * 1000.0f)),
        int32_t(std::lround(view_m[5] * 1000.0f)), int32_t(std::lround(view_m[9] * 1000.0f)),
        int32_t(std::lround(view_m[12] * 200.0f)), int32_t(std::lround(view_m[13] * 200.0f)),
        int32_t(std::lround(view_m[14] * 200.0f)),
        int32_t(std::lround(proj_m[0] * 1000.0f)), int32_t(std::lround(proj_m[5] * 1000.0f)),
        int32_t(std::lround(proj_m[10] * 1000.0f)), int32_t(std::lround(proj_m[14] * 1000.0f)),
        int32_t(n)
    };
    base_sig = fnv1a_bytes(qcam, sizeof(qcam), base_sig);
    for (const auto &o : session_->objects_vec()) {
        if (o.id < 64u) {
            base_sig = fnv1a_pod(o.id, base_sig);
            base_sig = fnv1a_pod(o.visible, base_sig);
            base_sig = fnv1a_bytes(o.matrix, sizeof(float) * 16, base_sig);
        }
    }

    // Check if we can execute cached GPU R32UI + Hardware Reverse-Z ID pick pass (zero CPU scan on 35M clouds!)
    RenderingServer *rs = RenderingServer::get_singleton();
    RenderingDevice *rd = rs ? rs->get_rendering_device() : nullptr;
    const bool can_gpu_pick = !is_centers && rd && rd_initialized_ && pip_id_pick_.is_valid() &&
                              buf_geom_.is_valid() && buf_state_.is_valid() &&
                              uploaded_asset_rev_ == session_->get_asset_revision() &&
                              render_thread_id_ == std::this_thread::get_id() &&
                              ensure_pick_small_target_rt(rd, Vector2i(pw, ph));

    auto run_gpu_pass = [&](SurfacePickCacheSlot &slot, float alpha_th) -> SurfaceSampleResult {
        uint64_t slot_sig = fnv1a_pod(alpha_th, base_sig);
        if (slot.sig != slot_sig || slot.pw != pw || slot.ph != ph || slot.id_grid.size() != size_t(pw) * size_t(ph)) {
            sync_state_if_dirty_rt(rd);
            const bool proj_fresh = buf_projected_.is_valid() && buf_indirect_cmd_.is_valid() &&
                                    !last_used_safe_points_ &&
                                    last_proj_state_rev_ == session_->get_state_revision() &&
                                    last_cam_xform_.is_equal_approx(p_cam_xform) &&
                                    (last_cam_proj_.is_orthogonal() == is_ortho) &&
                                    target_size_.x > 0 && target_size_.y > 0;
            Vector2i proj_sz = proj_fresh ? target_size_ : Vector2i(vw_i, vh_i);
            float proj_y_flip = last_y_flip_;
            if (!proj_fresh) {
                if (!buf_projected_.is_valid()) {
                    ensure_sort_buffers_rt(rd, std::min<uint32_t>(uploaded_point_count_, 14u * 1024u * 1024u));
                }
                // Convert OpenGL Camera3D projection (ndc.z in [-1..1]) to Vulkan Reverse-Z (ndc.z in [1..0]) if needed!
                Projection revz_proj = p_cam_proj;
                if (revz_proj.columns[1].y > 0.0f) {
                    for (int k = 0; k < 4; ++k) {
                        revz_proj.columns[k].z = 0.5f * (revz_proj.columns[k].w - revz_proj.columns[k].z);
                    }
                }
                splat::FrameParamsUBO vubo;
                fill_frame_ubo(vubo, p_cam_xform, revz_proj, proj_sz, is_ortho, proj_y_flip);
                rd->buffer_update(buf_frame_ubo_, 0, sizeof(vubo), to_pba(vubo));
                uint32_t zero_cnt[4] = {};
                rd->buffer_update(buf_counters_, 0, 16, to_pba(zero_cnt));
                struct { uint32_t max_vis, epb, p0, p1; } prep_pc = {sort_capacity_, kElementsPerBlock, 0, 0};
                rd->buffer_update(buf_prep_ubo_, 0, sizeof(prep_pc), to_pba(prep_pc));

                TypedArray<RDUniform> u_pre;
                u_pre.push_back(make_ssbo_uniform(0, buf_geom_));
                u_pre.push_back(make_ssbo_uniform(1, buf_state_));
                u_pre.push_back(make_ssbo_uniform(2, buf_sh_));
                u_pre.push_back(make_ubo_uniform(3, buf_frame_ubo_));
                u_pre.push_back(make_sampler_tex_uniform(4, sampler_linear_, lut_tex_));
                u_pre.push_back(make_ssbo_uniform(5, buf_projected_));
                u_pre.push_back(make_ssbo_uniform(6, sorter_.keys_in_buf()));
                u_pre.push_back(make_ssbo_uniform(7, sorter_.vals_in_buf()));
                u_pre.push_back(make_ssbo_uniform(8, buf_counters_));
                u_pre.push_back(make_ssbo_uniform(9, buf_chunk_list_));
                u_pre.push_back(make_sampler_tex_uniform(10, sampler_nearest_, tex_hiz_depth_.is_valid() ? tex_hiz_depth_ : fallback_depth_tex_));
                RID uset_pre = UniformSetCacheRD::get_cache(sh_preprocess_, 0, u_pre);

                TypedArray<RDUniform> u_args;
                u_args.push_back(make_ssbo_uniform(0, buf_counters_));
                u_args.push_back(make_ssbo_uniform(1, buf_sort_args_));
                u_args.push_back(make_ubo_uniform(2, buf_prep_ubo_));
                RID uset_args = UniformSetCacheRD::get_cache(sh_prepare_sort_, 0, u_args);

                int64_t clp = rd->compute_list_begin();
                rd->compute_list_bind_compute_pipeline(clp, pip_preprocess_edit_);
                rd->compute_list_bind_uniform_set(clp, uset_pre, 0);
                rd->compute_list_dispatch(clp, (uploaded_point_count_ + 255u) / 256u, 1, 1);
                rd->compute_list_add_barrier(clp);
                rd->compute_list_bind_compute_pipeline(clp, pip_prepare_sort_);
                rd->compute_list_bind_uniform_set(clp, uset_args, 0);
                rd->compute_list_dispatch(clp, 1, 1, 1);
                rd->compute_list_end();

                rd->buffer_copy(buf_sort_args_, buf_indirect_cmd_, 8, 0, 28);
                has_valid_sort_cache_ = false;
                has_valid_image_cache_ = false;
                last_proj_state_rev_ = session_->get_state_revision();
            }

            TypedArray<RDUniform> u_id;
            u_id.push_back(make_ssbo_uniform(0, buf_projected_));
            RID uset_id = UniformSetCacheRD::get_cache(sh_id_pick_, 0, u_id);
            struct { float inv_w, inv_h, y_flip, alpha_th; } id_pc = {
                2.0f / float(proj_sz.x), 2.0f / float(proj_sz.y), proj_y_flip, alpha_th
            };
            PackedColorArray clear_id; clear_id.push_back(Color(0, 0, 0, 0));
            int64_t dl_id = rd->draw_list_begin(fb_pick_small_, RenderingDevice::DRAW_CLEAR_ALL, clear_id, 0.0f, 0);
            rd->draw_list_bind_render_pipeline(dl_id, pip_id_pick_);
            rd->draw_list_bind_uniform_set(dl_id, uset_id, 0);
            rd->draw_list_set_push_constant(dl_id, to_pba(id_pc), sizeof(id_pc));
            rd->draw_list_draw_indirect(dl_id, false, buf_indirect_cmd_, 12, 1, 16);
            rd->draw_list_end();

            PackedByteArray raw = rd->texture_get_data(tex_pick_id_small_, 0);
            slot.id_grid.assign(size_t(pw) * size_t(ph), 0u);
            if (size_t(raw.size()) >= slot.id_grid.size() * 4u) {
                std::memcpy(slot.id_grid.data(), raw.ptr(), slot.id_grid.size() * 4u);
            }
            slot.sig = slot_sig;
            slot.pw = pw;
            slot.ph = ph;
            slot.alpha_threshold = alpha_th;
        }
        return sample_surface_window_grid(
            slot.id_grid.data(), pw, ph, cx, cy,
            asset.get(), state, obj_mats, obj_vis, obj_non_id, view_m, p_cam_xform.origin);
    };

    // Multi-threaded 100%-cloud CPU 9x9 local Z-buffer fallback (Headless / Centers / Safe / Multi-threaded RD)
    // ZERO stride skipping, full per-object transforms + visibility, exact Ortho & Persp camera depth!
    auto run_cpu_pass = [&](float alpha_th) -> SurfaceSampleResult {
        const float min_a_u8 = alpha_th * 255.0f;
        const float fx_small = std::fabs(proj_m[0]) * float(pw) * 0.5f;
        const int32_t x0 = cx - 4;
        const int32_t y0 = cy - 4;
        const uint32_t num_threads = splat::pick_worker_threads(splat::AlgoThreadClass::STRIDED_IO, n, 65536u, 32768u);

        struct LocalGrid {
            float depth[81];
            uint32_t id[81];
            LocalGrid() {
                for (int k = 0; k < 81; ++k) { depth[k] = 1e30f; id[k] = 0u; }
            }
        };
        std::vector<LocalGrid> grids(num_threads);

        auto worker = [&](uint32_t tid) {
            const uint32_t begin = uint32_t((uint64_t(n) * tid) / num_threads);
            const uint32_t end = uint32_t((uint64_t(n) * (tid + 1u)) / num_threads);
            LocalGrid &lg = grids[tid];
            const splat::SplatBaseGeom *geom = asset->geom.data();
            const uint32_t *st_ptr = state.data();
            const float fpw = float(pw - 1);
            const float fph = float(ph - 1);
            const float op_mul = opacity_mul_;

            for (uint32_t i = begin; i < end; ++i) {
                uint32_t st = st_ptr[i];
                if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN)) continue;
                if (isolate_selected_ && !(st & splat::FLAG_SELECTED)) continue;
                uint32_t oid = (st >> 8u) & 0xFFFFu;
                if (oid < 64u && !obj_vis[oid]) continue;
                const auto &g = geom[i];
                float a_u8 = float(g.rgba8 >> 24u) * op_mul;
                if (a_u8 < min_a_u8) continue;

                float wx = g.px, wy = g.py, wz = g.pz;
                if (oid < 64u && obj_non_id[oid]) {
                    const float *m = obj_mats[oid];
                    wx = m[0] * g.px + m[4] * g.py + m[8] * g.pz + m[12];
                    wy = m[1] * g.px + m[5] * g.py + m[9] * g.pz + m[13];
                    wz = m[2] * g.px + m[6] * g.py + m[10] * g.pz + m[14];
                }

                float vz = -(view_m[2] * wx + view_m[6] * wy + view_m[10] * wz + view_m[14]);
                if (!is_ortho && vz <= 0.02f) continue;

                float clx = vp_m[0] * wx + vp_m[4] * wy + vp_m[8] * wz + vp_m[12];
                float cly = vp_m[1] * wx + vp_m[5] * wy + vp_m[9] * wz + vp_m[13];
                float clw = vp_m[3] * wx + vp_m[7] * wy + vp_m[11] * wz + vp_m[15];
                if (std::fabs(clw) < 1e-6f) continue;
                float invw = 1.0f / clw;
                float gx = (clx * invw * 0.5f + 0.5f) * fpw;
                float gy = (0.5f - cly * invw * 0.5f * y_sign) * fph;
                float lx = gx - float(x0);
                float ly = gy - float(y0);
                if (lx < -2.5f || lx > 10.5f || ly < -2.5f || ly > 10.5f) continue;

                int rad = 0;
                if (!is_centers) {
                    float lsx = splat::half_to_float(uint16_t(g.scale_xy_f16 & 0xFFFFu));
                    float lsy = splat::half_to_float(uint16_t(g.scale_xy_f16 >> 16));
                    float lsz = splat::half_to_float(uint16_t(g.scale_z_qw_f16 & 0xFFFFu));
                    float max_s = std::exp(std::clamp(std::max({lsx, lsy, lsz}), -12.0f, 6.0f)) * splat_scale_;
                    float px_r = is_ortho ? (max_s * fx_small) : (max_s * fx_small / std::max(0.05f, vz));
                    rad = std::clamp(int(std::floor(px_r * 1.15f)), 0, 2);
                }

                int icx = int(std::lround(lx));
                int icy = int(std::lround(ly));
                int min_y = std::max(0, icy - rad);
                int max_y = std::min(8, icy + rad);
                int min_x = std::max(0, icx - rad);
                int max_x = std::min(8, icx + rad);
                for (int yy = min_y; yy <= max_y; ++yy) {
                    int row = yy * 9;
                    for (int xx = min_x; xx <= max_x; ++xx) {
                        int cell = row + xx;
                        if (vz < lg.depth[cell]) {
                            lg.depth[cell] = vz;
                            lg.id[cell] = i + 1u;
                        }
                    }
                }
            }
        };

        if (num_threads > 1u) {
            std::vector<std::thread> ths;
            ths.reserve(num_threads - 1u);
            for (uint32_t t = 1u; t < num_threads; ++t) ths.emplace_back(worker, t);
            worker(0u);
            for (auto &th : ths) th.join();
        } else {
            worker(0u);
        }

        uint32_t merged_id[81];
        float merged_d[81];
        for (int k = 0; k < 81; ++k) {
            merged_d[k] = grids[0].depth[k];
            merged_id[k] = grids[0].id[k];
        }
        for (uint32_t t = 1u; t < num_threads; ++t) {
            for (int k = 0; k < 81; ++k) {
                if (grids[t].depth[k] < merged_d[k]) {
                    merged_d[k] = grids[t].depth[k];
                    merged_id[k] = grids[t].id[k];
                }
            }
        }
        return sample_surface_window_grid(
            merged_id, 9, 9, 4, 4,
            asset.get(), state, obj_mats, obj_vis, obj_non_id, view_m, p_cam_xform.origin);
    };

    // Pass 1: Strict solid-surface alpha cutoff (0.45 in Splat/Rings, 0.0 in Centers)
    SurfaceSampleResult sr = can_gpu_pick ? run_gpu_pass(pick_cache_primary_, primary_thresh) : run_cpu_pass(primary_thresh);
    int pass_used = 1;

    // Pass 2: Graceful fallback for ultra-soft / low-opacity regions (still filters <0.16 fog)
    if (!sr.hit && p_allow_soft_fallback && primary_thresh > 0.16f) {
        sr = can_gpu_pick ? run_gpu_pass(pick_cache_fallback_, 0.16f) : run_cpu_pass(0.16f);
        pass_used = 2;
    }

    // Optional Pass 3: Eyedropper / point-pick soft mist fallback (0.06, matching V1.9 pickSinglePoint)
    if (!sr.hit && p_allow_mist_fallback && primary_thresh > 0.06f) {
        sr = can_gpu_pick ? run_gpu_pass(pick_cache_soft_, 0.06f) : run_cpu_pass(0.06f);
        pass_used = 3;
    }

    if (!sr.hit || sr.idx < 0) {
        res["hit"] = false;
        res["used_gpu"] = can_gpu_pick;
        return res;
    }

    res = session_->get_point_info(sr.idx);
    res["hit"] = true;
    res["position"] = sr.world_pos;
    res["normal"] = sr.normal;
    res["depth"] = sr.depth;
    res["used_gpu"] = can_gpu_pick;
    res["pass"] = pass_used;
    return res;
}

Dictionary SplatRDEngine::pick_surface_at_pixel(
    const Vector2i &p_pixel,
    const Transform3D &p_cam_xform,
    const Projection &p_cam_proj,
    const Vector2i &p_viewport_size,
    bool p_allow_soft_fallback) {
    return pick_surface_impl(p_pixel, p_cam_xform, p_cam_proj, p_viewport_size, p_allow_soft_fallback, false);
}

Dictionary SplatRDEngine::pick_splat_at_pixel(
    const Vector2i &p_pixel,
    const Transform3D &p_cam_xform,
    const Projection &p_cam_proj,
    const Vector2i &p_viewport_size) {
    return pick_surface_impl(p_pixel, p_cam_xform, p_cam_proj, p_viewport_size, true, true);
}

Dictionary SplatRDEngine::compute_model_histogram(int32_t p_bins) const {
    Dictionary res;
    std::lock_guard<std::mutex> lk(mutex_);
    const int bins = std::clamp(p_bins, 16, 256);
    PackedInt32Array rh, gh, bh, lh;
    rh.resize(bins); gh.resize(bins); bh.resize(bins); lh.resize(bins);
    std::memset(rh.ptrw(), 0, size_t(bins) * 4u);
    std::memset(gh.ptrw(), 0, size_t(bins) * 4u);
    std::memset(bh.ptrw(), 0, size_t(bins) * 4u);
    std::memset(lh.ptrw(), 0, size_t(bins) * 4u);

    int32_t max_bin = 1, clip_hi = 0, clip_lo = 0, sampled = 0;
    bool used_gpu = false;

    if (session_.is_valid() && session_->has_asset()) {
        auto asset = session_->asset_ptr();
        const uint32_t n_base = asset->point_count;
        const auto &extra_geom = session_->extra_splats_vec();
        const auto &extra_state = session_->extra_state_vec();
        const uint32_t n_extra = uint32_t(std::min(extra_geom.size(), extra_state.size()));
        const uint32_t n = n_base + n_extra;
        const bool has_sel = int64_t(session_->get_counts().get("selected", 0)) > 0;
        const bool has_grade_targets = !grade_target_obj_ids_.empty();

        uint32_t obj_flags_arr[16][4] = {};
        uint8_t obj_vis[64] = {};
        uint8_t obj_grade[64] = {};
        for (const auto &o : session_->objects_vec()) {
            if (o.id >= 64) continue;
            bool is_gt = !has_grade_targets ||
                         (std::find(grade_target_obj_ids_.begin(), grade_target_obj_ids_.end(), o.id) != grade_target_obj_ids_.end());
            obj_vis[o.id] = o.visible ? 1u : 0u;
            obj_grade[o.id] = is_gt ? 1u : 0u;
            obj_flags_arr[o.id >> 2u][o.id & 3u] = (o.visible ? 1u : 0u) | (o.is_identity ? 0u : 2u) | (is_gt ? 4u : 0u);
        }

        // Tier 2b: Full-Cloud 100% GPU Histogram (splat_histogram.comp, shared-memory privatization, 4 KB readback!)
        RenderingServer *rs = RenderingServer::get_singleton();
        RenderingDevice *rd = rs ? rs->get_rendering_device() : nullptr;
        const bool can_gpu_hist = rd && rd_initialized_ && pip_histogram_.is_valid() &&
                                  buf_geom_.is_valid() && buf_state_.is_valid() && buf_frame_ubo_.is_valid() &&
                                  lut_tex_.is_valid() && uploaded_asset_rev_ == session_->get_asset_revision() &&
                                  uploaded_extra_count_ == n_extra &&
                                  render_thread_id_ == std::this_thread::get_id() && n > 0u;
        if (can_gpu_hist) {
            // Ensure current grade uniforms AND object visibility/target flags are up-to-date in buf_frame_ubo_!
            rd->buffer_update(buf_frame_ubo_, uint32_t(offsetof(splat::FrameParamsUBO, obj_flags)), sizeof(obj_flags_arr), to_pba(obj_flags_arr));
            if (grade_modified_) {
                struct GradeSlice {
                    float cg_levels[4], cg_out_light[4], cg_tones[4], cg_color[4], cg_tint_lut[4];
                    float cg_hsl_h0[4], cg_hsl_h1[4], cg_hsl_s0[4], cg_hsl_s1[4], cg_hsl_l0[4], cg_hsl_l1[4];
                    float cg_pc_target[4], cg_pc_params[4], cg_pc_light[4];
                    uint32_t cg_curve_lut[64][4];
                } gs{};
                gs.cg_levels[0] = grade_.black_point; gs.cg_levels[1] = grade_.white_point;
                gs.cg_levels[2] = grade_.gamma; gs.cg_levels[3] = grade_.light_enabled ? grade_.exposure : 0.0f;
                gs.cg_out_light[0] = grade_.out_black; gs.cg_out_light[1] = grade_.out_white;
                gs.cg_out_light[2] = grade_.light_enabled ? grade_.contrast : 1.0f;
                gs.cg_out_light[3] = grade_.light_enabled ? grade_.transparency : 1.0f;
                gs.cg_tones[0] = grade_.light_enabled ? grade_.highlights : 0.0f;
                gs.cg_tones[1] = grade_.light_enabled ? grade_.shadows : 0.0f;
                gs.cg_tones[2] = grade_.light_enabled ? grade_.whites : 0.0f;
                gs.cg_tones[3] = grade_.light_enabled ? grade_.blacks : 0.0f;
                gs.cg_color[0] = grade_.color_enabled ? grade_.temperature : 0.0f;
                gs.cg_color[1] = grade_.color_enabled ? grade_.tint_shift : 0.0f;
                gs.cg_color[2] = grade_.color_enabled ? grade_.vibrance : 0.0f;
                gs.cg_color[3] = grade_.color_enabled ? grade_.saturation : 1.0f;
                gs.cg_tint_lut[0] = grade_.color_enabled ? grade_.tint[0] : 1.0f;
                gs.cg_tint_lut[1] = grade_.color_enabled ? grade_.tint[1] : 1.0f;
                gs.cg_tint_lut[2] = grade_.color_enabled ? grade_.tint[2] : 1.0f;
                gs.cg_tint_lut[3] = grade_.lut_enabled ? grade_.lut_intensity : 0.0f;
                for (int i = 0; i < 4; ++i) {
                    gs.cg_hsl_h0[i] = grade_.hsl_enabled ? grade_.hsl_hue[i] : 0.0f;
                    gs.cg_hsl_h1[i] = grade_.hsl_enabled ? grade_.hsl_hue[i + 4] : 0.0f;
                    gs.cg_hsl_s0[i] = grade_.hsl_enabled ? grade_.hsl_sat[i] : 0.0f;
                    gs.cg_hsl_s1[i] = grade_.hsl_enabled ? grade_.hsl_sat[i + 4] : 0.0f;
                    gs.cg_hsl_l0[i] = grade_.hsl_enabled ? grade_.hsl_light[i] : 0.0f;
                    gs.cg_hsl_l1[i] = grade_.hsl_enabled ? grade_.hsl_light[i + 4] : 0.0f;
                }
                gs.cg_pc_target[0] = grade_.pc_target_hsl[0]; gs.cg_pc_target[1] = grade_.pc_target_hsl[1];
                gs.cg_pc_target[2] = grade_.pc_target_hsl[2];
                gs.cg_pc_target[3] = (grade_.hsl_enabled && grade_.pc_enabled) ? (grade_.pc_visualize ? 2.0f : 1.0f) : 0.0f;
                gs.cg_pc_params[0] = grade_.pc_tolerance; gs.cg_pc_params[1] = grade_.pc_color_range;
                gs.cg_pc_params[2] = grade_.pc_hue; gs.cg_pc_params[3] = grade_.pc_sat;
                gs.cg_pc_light[0] = grade_.pc_light; gs.cg_pc_light[1] = grade_.light_enabled ? grade_.brightness : 0.0f;
                gs.cg_pc_light[2] = asset->ply_sh_scale;
                gs.cg_pc_light[3] = grade_.curve_enabled ? 1.0f : 0.0f;
                if (grade_.curve_enabled) {
                    std::memcpy(gs.cg_curve_lut, grade_.curve_lut, sizeof(gs.cg_curve_lut));
                }
                rd->buffer_update(buf_frame_ubo_, uint32_t(offsetof(splat::FrameParamsUBO, cg_levels)), sizeof(gs), to_pba(gs));
            }
            const uint32_t hist_bytes = (4u * 256u + 4u) * 4u;
            if (!buf_hist_.is_valid()) buf_hist_ = rd->storage_buffer_create(hist_bytes);
            if (!buf_hist_ubo_.is_valid()) {
                uint32_t z4[4] = {};
                buf_hist_ubo_ = rd->uniform_buffer_create(16, to_pba(z4));
            }
            rd->buffer_clear(buf_hist_, 0, hist_bytes);
            uint32_t hp[4] = {n, uint32_t(bins), has_sel ? 1u : 0u, grade_modified_ ? 1u : 0u};
            rd->buffer_update(buf_hist_ubo_, 0, 16, to_pba(hp));

            TypedArray<RDUniform> uh;
            uh.push_back(make_ssbo_uniform(0, buf_geom_));
            uh.push_back(make_ssbo_uniform(1, buf_state_));
            uh.push_back(make_ssbo_uniform(2, buf_hist_));
            uh.push_back(make_ubo_uniform(3, buf_frame_ubo_));
            uh.push_back(make_sampler_tex_uniform(4, sampler_linear_, lut_tex_));
            uh.push_back(make_ubo_uniform(5, buf_hist_ubo_));
            RID uset_h = UniformSetCacheRD::get_cache(sh_histogram_, 0, uh);

            const uint32_t wg = std::min<uint32_t>(4096u, (n + 255u) / 256u);
            int64_t cl = rd->compute_list_begin();
            rd->compute_list_bind_compute_pipeline(cl, pip_histogram_);
            rd->compute_list_bind_uniform_set(cl, uset_h, 0);
            rd->compute_list_dispatch(cl, wg, 1, 1);
            rd->compute_list_end();

            PackedByteArray hb = rd->buffer_get_data(buf_hist_, 0, hist_bytes);
            if (hb.size() >= int64_t(hist_bytes)) {
                const uint32_t *hp_out = reinterpret_cast<const uint32_t *>(hb.ptr());
                int32_t *rp = rh.ptrw(), *gp = gh.ptrw(), *bp = bh.ptrw(), *lp = lh.ptrw();
                for (int i = 0; i < bins; ++i) {
                    rp[i] = int32_t(hp_out[i]);
                    gp[i] = int32_t(hp_out[256 + i]);
                    bp[i] = int32_t(hp_out[512 + i]);
                    lp[i] = int32_t(hp_out[768 + i]);
                    max_bin = std::max({max_bin, rp[i], gp[i], bp[i], lp[i]});
                }
                sampled = int32_t(hp_out[1024]);
                clip_hi = int32_t(hp_out[1025]);
                clip_lo = int32_t(hp_out[1026]);
                used_gpu = true;
            }
        }

        if (!used_gpu) {
            const auto &state = session_->state_vec();
            const uint32_t step = std::max(1u, n / 28000u);
            for (uint32_t i = 0; i < n; i += step) {
                uint32_t st = (i < n_base) ? state[i] : extra_state[i - n_base];
                if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN)) continue;
                uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
                if (!obj_vis[oid]) continue;
                if (has_sel) {
                    if (!(st & splat::FLAG_SELECTED)) continue;
                } else {
                    if (!obj_grade[oid]) continue;
                }
                uint32_t c = (i < n_base) ? asset->geom[i].rgba8 : extra_geom[i - n_base].rgba8;
                float r = float(c & 0xFFu) / 255.0f;
                float g = float((c >> 8) & 0xFFu) / 255.0f;
                float b = float((c >> 16) & 0xFFu) / 255.0f;
                float a = 1.0f;
                if (grade_modified_) splat::apply_color_grade_cpu(r, g, b, a, grade_, false);
                sampled++;
                if (r >= 0.99f || g >= 0.99f || b >= 0.99f) clip_hi++;
                if (r <= 0.01f && g <= 0.01f && b <= 0.01f) clip_lo++;
                float l = 0.299f * r + 0.587f * g + 0.114f * b;
                int br = std::clamp(int(r * bins), 0, bins - 1);
                int bg = std::clamp(int(g * bins), 0, bins - 1);
                int bb = std::clamp(int(b * bins), 0, bins - 1);
                int bl = std::clamp(int(l * bins), 0, bins - 1);
                max_bin = std::max({max_bin, ++rh[br], ++gh[bg], ++bh[bb], ++lh[bl]});
            }
        }
    }
    res["r"] = rh; res["g"] = gh; res["b"] = bh; res["l"] = lh;
    res["max_bin"] = max_bin;
    res["sampled"] = sampled;
    res["used_gpu"] = used_gpu;
    res["clipped_hi_ratio"] = sampled > 0 ? double(clip_hi) / double(sampled) : 0.0;
    res["clipped_lo_ratio"] = sampled > 0 ? double(clip_lo) / double(sampled) : 0.0;
    return res;
}

Ref<Image> SplatRDEngine::capture_splat_image() {
    std::lock_guard<std::mutex> lk(mutex_);
    if (captured_rgba16f_.is_empty() || captured_size_.x <= 0 || captured_size_.y <= 0) {
        pending_capture_ = true;
        return Ref<Image>();
    }
    Ref<Image> img = Image::create_from_data(captured_size_.x, captured_size_.y, false, Image::FORMAT_RGBAH, captured_rgba16f_);
    img->convert(Image::FORMAT_RGBA8);
    pending_capture_ = true; // Refresh on next frame
    return img;
}

Dictionary SplatRDEngine::get_csg_program_dict() const {
    std::lock_guard<std::mutex> lk(mutex_);
    Dictionary d;
    d["enabled"] = csg_enabled_;
    d["invert"] = csg_invert_;
    PackedInt32Array kinds;
    PackedFloat32Array inv_mats;
    PackedInt32Array ops;
    kinds.resize(int64_t(csg_prim_count_));
    inv_mats.resize(int64_t(csg_prim_count_) * 16);
    for (uint32_t i = 0; i < csg_prim_count_; ++i) {
        kinds[int64_t(i)] = int32_t(csg_kinds_[i]);
        for (int k = 0; k < 16; ++k) inv_mats[int64_t(i) * 16 + k] = csg_inv_mats_[i][k];
    }
    ops.resize(int64_t(csg_op_count_));
    for (uint32_t i = 0; i < csg_op_count_; ++i) ops[int64_t(i)] = int32_t(csg_ops_[i]);
    d["prim_kinds"] = kinds;
    d["inv_mats16"] = inv_mats;
    d["ops"] = ops;
    return d;
}

Dictionary SplatRDEngine::render_offscreen_view(
    const Transform3D &p_cam_xform,
    const Projection &p_cam_proj,
    const Vector2i &p_color_size,
    const Vector2i &p_pick_size,
    bool p_hide_selection,
    float p_pick_alpha_thresh,
    const Color &p_clear_color) {

    Dictionary res;
    std::lock_guard<std::mutex> lk(mutex_);
    if (session_.is_null() || !session_->has_asset()) {
        res["ok"] = false; res["error"] = "No asset loaded"; return res;
    }

    const bool want_color = (p_color_size.x > 0 && p_color_size.y > 0);
    const bool want_pick = (p_pick_size.x > 0 && p_pick_size.y > 0);
    if (!want_color && !want_pick) {
        res["ok"] = false; res["error"] = "Empty target size"; return res;
    }

    const int32_t cw = want_color ? std::clamp(p_color_size.x, 32, 2048) : std::clamp(p_pick_size.x, 32, 1024);
    const int32_t ch = want_color ? std::clamp(p_color_size.y, 32, 2048) : std::clamp(p_pick_size.y, 32, 1024);
    const int32_t pw = want_pick ? std::clamp(p_pick_size.x, 32, 1024) : 0;
    const int32_t ph = want_pick ? std::clamp(p_pick_size.y, 32, 1024) : 0;

    RenderingServer *rs = RenderingServer::get_singleton();
    RenderingDevice *rd = rs ? rs->get_rendering_device() : nullptr;
    const bool can_gpu = rd && rd_initialized_ && ensure_asset_uploaded_rt(rd) &&
                         pip_preprocess_edit_.is_valid() && pip_prepare_sort_.is_valid() &&
                         pip_splat_sorted_nodepth_.is_valid() && pip_id_pick_.is_valid() &&
                         render_thread_id_ == std::this_thread::get_id() &&
                         (!want_color || ensure_offscreen_color_target_rt(rd, Vector2i(cw, ch))) &&
                         (!want_pick || ensure_pick_small_target_rt(rd, Vector2i(pw, ph)));

    const bool is_ortho = p_cam_proj.is_orthogonal();

    if (can_gpu) {
        sync_state_if_dirty_rt(rd);
        if (!buf_projected_.is_valid()) {
            ensure_sort_buffers_rt(rd, std::min<uint32_t>(uploaded_point_count_, 14u * 1024u * 1024u));
        }
        ensure_lut_uploaded_rt(rd);

        // Convert OpenGL Camera3D/Projection (ndc.z in [-1..1]) to Vulkan Reverse-Z [1..0] if needed
        Projection revz_proj = p_cam_proj;
        if (revz_proj.columns[1].y > 0.0f) {
            for (int k = 0; k < 4; ++k) {
                revz_proj.columns[k].z = 0.5f * (revz_proj.columns[k].w - revz_proj.columns[k].z);
            }
        }

        splat::FrameParamsUBO vubo;
        float y_flip = 1.0f;
        fill_frame_ubo(vubo, p_cam_xform, revz_proj, Vector2i(cw, ch), is_ortho, y_flip);
        if (p_hide_selection) {
            // Strip selection tint & CSG tint so SAM 2.1 / LaMa see pure uncontaminated scene colors!
            vubo.counts_flags[2] &= ~(1u | 2u);
        }
        // Disable chunk_cull & temporal Hi-Z so arbitrary offscreen virtual/ortho poses render 100% accurately!
        vubo.counts_flags[2] &= ~(1024u | 2048u);
        vubo.prev_hiz_info[3] = 0.0f;
        vubo.measure_viz_header[0] = 0u;

        rd->buffer_update(buf_frame_ubo_, 0, sizeof(vubo), to_pba(vubo));
        uint32_t zero_cnt[4] = {};
        rd->buffer_update(buf_counters_, 0, 16, to_pba(zero_cnt));
        struct { uint32_t max_vis, epb, p0, p1; } prep_pc = {sort_capacity_, kElementsPerBlock, 0, 0};
        rd->buffer_update(buf_prep_ubo_, 0, sizeof(prep_pc), to_pba(prep_pc));

        TypedArray<RDUniform> u_pre;
        u_pre.push_back(make_ssbo_uniform(0, buf_geom_));
        u_pre.push_back(make_ssbo_uniform(1, buf_state_));
        u_pre.push_back(make_ssbo_uniform(2, buf_sh_));
        u_pre.push_back(make_ubo_uniform(3, buf_frame_ubo_));
        u_pre.push_back(make_sampler_tex_uniform(4, sampler_linear_, lut_tex_));
        u_pre.push_back(make_ssbo_uniform(5, buf_projected_));
        u_pre.push_back(make_ssbo_uniform(6, sorter_.keys_in_buf()));
        u_pre.push_back(make_ssbo_uniform(7, sorter_.vals_in_buf()));
        u_pre.push_back(make_ssbo_uniform(8, buf_counters_));
        u_pre.push_back(make_ssbo_uniform(9, buf_chunk_list_));
        u_pre.push_back(make_sampler_tex_uniform(10, sampler_nearest_, fallback_depth_tex_));
        RID uset_pre = UniformSetCacheRD::get_cache(sh_preprocess_, 0, u_pre);

        TypedArray<RDUniform> u_args;
        u_args.push_back(make_ssbo_uniform(0, buf_counters_));
        u_args.push_back(make_ssbo_uniform(1, buf_sort_args_));
        u_args.push_back(make_ubo_uniform(2, buf_prep_ubo_));
        RID uset_args = UniformSetCacheRD::get_cache(sh_prepare_sort_, 0, u_args);

        int64_t clp = rd->compute_list_begin();
        rd->compute_list_bind_compute_pipeline(clp, pip_preprocess_edit_);
        rd->compute_list_bind_uniform_set(clp, uset_pre, 0);
        rd->compute_list_dispatch(clp, (uploaded_point_count_ + 255u) / 256u, 1, 1);
        rd->compute_list_add_barrier(clp);
        rd->compute_list_bind_compute_pipeline(clp, pip_prepare_sort_);
        rd->compute_list_bind_uniform_set(clp, uset_args, 0);
        rd->compute_list_dispatch(clp, 1, 1, 1);
        rd->compute_list_end();

        rd->buffer_copy(buf_sort_args_, buf_indirect_cmd_, 8, 0, 28);

        if (want_color) {
            RID final_vals = sorter_.record_sort(rd, buf_sort_args_, buf_indirect_cmd_, 0, use_32bit_key_);

            TypedArray<RDUniform> u_draw;
            u_draw.push_back(make_ssbo_uniform(0, buf_projected_));
            u_draw.push_back(make_ssbo_uniform(1, final_vals));
            u_draw.push_back(make_sampler_tex_uniform(2, sampler_nearest_, fallback_depth_tex_));
            u_draw.push_back(make_ssbo_uniform(3, buf_sel_vis_bits_));
            RID uset_draw = UniformSetCacheRD::get_cache(sh_splat_, 0, u_draw);

            struct {
                float inv_w, inv_h;
                uint32_t use_sorted, frame_seed;
                float ring_w, csg_mix, sel_mix, y_flip;
            } draw_pc = {
                2.0f / float(cw), 2.0f / float(ch),
                1u, uint32_t(frame_counter_),
                ring_width_, 0.0f, 0.0f, y_flip
            };

            PackedColorArray clear_c; clear_c.push_back(Color(0, 0, 0, 0));
            int64_t dl = rd->draw_list_begin(fb_offscreen_color_, RenderingDevice::DRAW_CLEAR_ALL, clear_c, 0.0f, 0);
            rd->draw_list_bind_render_pipeline(dl, pip_splat_sorted_nodepth_);
            rd->draw_list_bind_uniform_set(dl, uset_draw, 0);
            rd->draw_list_set_push_constant(dl, to_pba(draw_pc), sizeof(draw_pc));
            rd->draw_list_draw_indirect(dl, false, buf_indirect_cmd_, 12, 1, 16);
            rd->draw_list_end();

            PackedByteArray raw_h = rd->texture_get_data(tex_offscreen_color_, 0);
            const size_t pix_cnt = static_cast<size_t>(cw) * static_cast<size_t>(ch);
            PackedByteArray rgba8;
            rgba8.resize(static_cast<int64_t>(pix_cnt * 4u));
            uint8_t *dst = rgba8.ptrw();
            const uint16_t *hptr = reinterpret_cast<const uint16_t *>(raw_h.ptr());
            const float bgr = p_clear_color.r, bgg = p_clear_color.g, bgb = p_clear_color.b;
            const bool want_transparent = (p_clear_color.a < 0.01f);
            if (static_cast<size_t>(raw_h.size()) >= pix_cnt * 8u) {
                for (size_t i = 0; i < pix_cnt; ++i) {
                    // splat.frag outputs premultiplied sRGB (col*a, a) into RGBA16F
                    float r = splat::half_to_float(hptr[i * 4 + 0]);
                    float g = splat::half_to_float(hptr[i * 4 + 1]);
                    float b = splat::half_to_float(hptr[i * 4 + 2]);
                    float a = std::clamp(splat::half_to_float(hptr[i * 4 + 3]), 0.0f, 1.0f);
                    if (want_transparent) {
                        if (a > 1e-4f) {
                            float inv = 1.0f / a;
                            dst[i * 4 + 0] = uint8_t(std::clamp(std::lround(r * inv * 255.0f), 0L, 255L));
                            dst[i * 4 + 1] = uint8_t(std::clamp(std::lround(g * inv * 255.0f), 0L, 255L));
                            dst[i * 4 + 2] = uint8_t(std::clamp(std::lround(b * inv * 255.0f), 0L, 255L));
                            dst[i * 4 + 3] = uint8_t(std::clamp(std::lround(a * 255.0f), 0L, 255L));
                        } else {
                            dst[i * 4 + 0] = 0u; dst[i * 4 + 1] = 0u; dst[i * 4 + 2] = 0u; dst[i * 4 + 3] = 0u;
                        }
                    } else {
                        float inv_a = 1.0f - a;
                        dst[i * 4 + 0] = uint8_t(std::clamp(std::lround((r + bgr * inv_a) * 255.0f), 0L, 255L));
                        dst[i * 4 + 1] = uint8_t(std::clamp(std::lround((g + bgg * inv_a) * 255.0f), 0L, 255L));
                        dst[i * 4 + 2] = uint8_t(std::clamp(std::lround((b + bgb * inv_a) * 255.0f), 0L, 255L));
                        dst[i * 4 + 3] = 255u;
                    }
                }
            } else {
                std::memset(dst, 0, pix_cnt * 4u);
            }
            res["image"] = Image::create_from_data(cw, ch, false, Image::FORMAT_RGBA8, rgba8);
        }

        if (want_pick) {
            TypedArray<RDUniform> u_id;
            u_id.push_back(make_ssbo_uniform(0, buf_projected_));
            RID uset_id = UniformSetCacheRD::get_cache(sh_id_pick_, 0, u_id);
            struct { float inv_w, inv_h, y_flip, alpha_th; } id_pc = {
                2.0f / float(cw), 2.0f / float(ch), y_flip, p_pick_alpha_thresh
            };
            PackedColorArray clear_id; clear_id.push_back(Color(0, 0, 0, 0));
            int64_t dl_id = rd->draw_list_begin(fb_pick_small_, RenderingDevice::DRAW_CLEAR_ALL, clear_id, 0.0f, 0);
            rd->draw_list_bind_render_pipeline(dl_id, pip_id_pick_);
            rd->draw_list_bind_uniform_set(dl_id, uset_id, 0);
            rd->draw_list_set_push_constant(dl_id, to_pba(id_pc), sizeof(id_pc));
            rd->draw_list_draw_indirect(dl_id, false, buf_indirect_cmd_, 12, 1, 16);
            rd->draw_list_end();

            res["pick_ids"] = rd->texture_get_data(tex_pick_id_small_, 0);
            res["pick_w"] = pw;
            res["pick_h"] = ph;
        }

        // Invalidate main viewport sort/image cache so the next compositor frame redraws cleanly
        has_valid_sort_cache_ = false;
        has_valid_image_cache_ = false;
        last_proj_state_rev_ = 0;
        invalidate_pick_caches_locked();

        res["ok"] = true;
        res["used_gpu"] = true;
        return res;
    }

    // CPU Fallback rasterizer (headless / non-render-thread tests)
    auto asset = session_->asset_ptr();
    const auto &state = session_->state_vec();
    const uint32_t n = asset->point_count;
    float view_m[16], proj_m[16], vp_m[16];
    write_transform_col_major(p_cam_xform.affine_inverse(), view_m);
    write_proj_col_major(p_cam_proj, proj_m);
    mul_mat4_col(proj_m, view_m, vp_m);
    const float y_sign = (p_cam_proj.columns[1].y < 0.0f) ? -1.0f : 1.0f;

    float obj_mats[64][16];
    uint8_t obj_vis[64] = {}, obj_non_id[64] = {};
    for (uint32_t i = 0; i < 64u; ++i) splat::identity_mat4(obj_mats[i]);
    for (const auto &o : session_->objects_vec()) {
        if (o.id < 64u) {
            std::memcpy(obj_mats[o.id], o.matrix, sizeof(float) * 16);
            obj_vis[o.id] = o.visible ? 1u : 0u;
            obj_non_id[o.id] = o.is_identity ? 0u : 1u;
        }
    }

    const int32_t rw = want_pick ? pw : cw;
    const int32_t rh = want_pick ? ph : ch;
    const size_t rpix = static_cast<size_t>(rw) * static_cast<size_t>(rh);
    std::vector<float> zbuf(rpix, 1e30f);
    std::vector<uint32_t> idbuf(rpix, 0u);
    const float min_a = p_pick_alpha_thresh * 255.0f;

    for (uint32_t i = 0; i < n; ++i) {
        uint32_t st = state[i];
        if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN)) continue;
        uint32_t oid = (st >> 8u) & 0xFFFFu;
        if (oid < 64u && !obj_vis[oid]) continue;
        const auto &g = asset->geom[i];
        if (float(g.rgba8 >> 24u) < min_a) continue;
        Vector3 wp = xform_point_world(g, oid, obj_mats, obj_non_id);
        float vz = -(view_m[2] * wp.x + view_m[6] * wp.y + view_m[10] * wp.z + view_m[14]);
        if (!is_ortho && vz <= 0.02f) continue;
        float clx = vp_m[0] * wp.x + vp_m[4] * wp.y + vp_m[8] * wp.z + vp_m[12];
        float cly = vp_m[1] * wp.x + vp_m[5] * wp.y + vp_m[9] * wp.z + vp_m[13];
        float clw = vp_m[3] * wp.x + vp_m[7] * wp.y + vp_m[11] * wp.z + vp_m[15];
        if (!is_ortho && clw <= 1e-5f) continue;
        float invw = is_ortho ? 1.0f : (1.0f / clw);
        int gx = int(std::floor((clx * invw * 0.5f + 0.5f) * float(rw)));
        int gy = int(std::floor((0.5f - cly * invw * 0.5f * y_sign) * float(rh)));
        if (gx < 0 || gx >= rw || gy < 0 || gy >= rh) continue;
        size_t p = size_t(gy) * size_t(rw) + size_t(gx);
        if (vz < zbuf[p]) { zbuf[p] = vz; idbuf[p] = i + 1u; }
    }

    if (want_color) {
        PackedByteArray rgba8;
        rgba8.resize(static_cast<int64_t>(rpix * 4u));
        uint8_t *dst = rgba8.ptrw();
        uint8_t br = uint8_t(p_clear_color.r * 255.0f), bg = uint8_t(p_clear_color.g * 255.0f), bb = uint8_t(p_clear_color.b * 255.0f);
        uint8_t ba = (p_clear_color.a < 0.01f) ? 0u : 255u;
        for (size_t p = 0; p < rpix; ++p) {
            if (idbuf[p] > 0u) {
                uint32_t c = asset->geom[idbuf[p] - 1u].rgba8;
                dst[p * 4 + 0] = uint8_t(c & 0xFFu);
                dst[p * 4 + 1] = uint8_t((c >> 8u) & 0xFFu);
                dst[p * 4 + 2] = uint8_t((c >> 16u) & 0xFFu);
                dst[p * 4 + 3] = 255u;
            } else {
                dst[p * 4 + 0] = br; dst[p * 4 + 1] = bg; dst[p * 4 + 2] = bb; dst[p * 4 + 3] = ba;
            }
        }
        Ref<Image> img = Image::create_from_data(rw, rh, false, Image::FORMAT_RGBA8, rgba8);
        if (rw != cw || rh != ch) img->resize(cw, ch, Image::INTERPOLATE_BILINEAR);
        res["image"] = img;
    }
    if (want_pick) {
        PackedByteArray pb;
        pb.resize(static_cast<int64_t>(rpix * 4u));
        std::memcpy(pb.ptrw(), idbuf.data(), rpix * 4u);
        res["pick_ids"] = pb;
        res["pick_w"] = rw;
        res["pick_h"] = rh;
    }
    res["ok"] = true;
    res["used_gpu"] = false;
    return res;
}

Dictionary SplatRDEngine::get_render_stats() const {
    std::lock_guard<std::mutex> lk(mutex_);
    Dictionary d;
    d["initialized"] = rd_initialized_;
    d["failed"] = rd_failed_;
    d["last_error"] = rd_last_error_;
    d["frame_count"] = int64_t(frame_counter_);
    d["total_points"] = int64_t(uploaded_point_count_);
    d["visible_points"] = int64_t(last_visible_count_);
    d["last_frame_ms"] = last_frame_ms_;
    d["last_upload_ms"] = last_upload_ms_;
    d["profile"] = render_profile_;
    d["display_mode"] = display_mode_;
    d["sh_degree"] = active_sh_degree_;
    d["used_stochastic"] = last_used_stochastic_;
    d["used_safe_points"] = last_used_safe_points_;
    d["use_32bit_key"] = use_32bit_key_;
    d["radial_sort"] = radial_sort_;
    d["sort_backend"] = sorter_.get_active_backend_name();
    d["chunk_cull_enabled"] = chunk_cull_enabled_;
    d["hiz_occlusion_enabled"] = hiz_occlusion_enabled_;
    d["last_hiz_active"] = last_hiz_active_;
    d["morton_grouped"] = has_render_order_;
    d["total_chunks"] = int64_t(uploaded_chunk_count_);
    d["visible_chunks"] = int64_t(last_visible_chunks_);
    d["last_select_used_gpu"] = last_select_used_gpu_;
    d["selection_footprint_scale"] = selection_footprint_scale_;
    d["last_sort_cache_hit"] = last_sort_cache_hit_;
    d["last_image_cache_hit"] = last_image_cache_hit_;
    // Strictly separated Gaussian VRAM accounting (in bytes and MiB)
    uint64_t gs_total = vram_geom_bytes_ + vram_sh_bytes_ + vram_state_bytes_ + vram_chunk_bytes_ + vram_sort_bytes_ + vram_targets_bytes_;
    d["vram_geom_mb"] = double(vram_geom_bytes_) / (1024.0 * 1024.0);
    d["vram_sh_mb"] = double(vram_sh_bytes_) / (1024.0 * 1024.0);
    d["vram_state_mb"] = double(vram_state_bytes_) / (1024.0 * 1024.0);
    d["vram_chunk_mb"] = double(vram_chunk_bytes_) / (1024.0 * 1024.0);
    d["vram_sort_mb"] = double(vram_sort_bytes_) / (1024.0 * 1024.0);
    d["vram_targets_mb"] = double(vram_targets_bytes_) / (1024.0 * 1024.0);
    d["vram_gaussian_total_mb"] = double(gs_total) / (1024.0 * 1024.0);
    return d;
}

bool SplatRDEngine::apply_windows_dark_chrome(int64_t p_hwnd) {
#if defined(_WIN32)
    HWND hwnd = reinterpret_cast<HWND>(static_cast<intptr_t>(p_hwnd));
    if (!hwnd) hwnd = GetActiveWindow();
    if (!hwnd) hwnd = GetForegroundWindow();
    if (!hwnd) return false;
    HMODULE dwm = LoadLibraryA("dwmapi.dll");
    if (!dwm) return false;
    using DwmSetAttrFn = HRESULT(WINAPI *)(HWND, DWORD, LPCVOID, DWORD);
    auto set_attr = reinterpret_cast<DwmSetAttrFn>(GetProcAddress(dwm, "DwmSetWindowAttribute"));
    bool ok = false;
    if (set_attr) {
        BOOL dark = TRUE;
        // Win10 20H1+ (20) & pre-20H1 (19) immersive dark mode
        if (SUCCEEDED(set_attr(hwnd, 20, &dark, sizeof(dark))) || SUCCEEDED(set_attr(hwnd, 19, &dark, sizeof(dark)))) {
            ok = true;
        }
        // Win11: Caption #111419 (COLORREF 0x00191411), Border #252A33 (0x00332A25), Text #E2E8F0 (0x00F0E8E2)
        DWORD caption_col = RGB(0x11, 0x14, 0x19);
        DWORD border_col  = RGB(0x25, 0x2A, 0x33);
        DWORD text_col    = RGB(0xE2, 0xE8, 0xF0);
        set_attr(hwnd, 35, &caption_col, sizeof(caption_col));
        set_attr(hwnd, 34, &border_col, sizeof(border_col));
        set_attr(hwnd, 36, &text_col, sizeof(text_col));
    }
    FreeLibrary(dwm);
    return ok;
#else
    (void)p_hwnd;
    return false;
#endif
}

#if defined(_WIN32)
namespace {

class StudioOleDropTarget final : public IDropTarget {
public:
    std::atomic<LONG> ref_count_{1};
    std::atomic<bool> hovering_{false};
    std::mutex files_mtx_;
    std::vector<std::wstring> dropped_files_;

    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void **ppv) override {
        if (!ppv) return E_POINTER;
        if (riid == IID_IUnknown || riid == IID_IDropTarget) {
            *ppv = static_cast<IDropTarget *>(this);
            AddRef();
            return S_OK;
        }
        *ppv = nullptr;
        return E_NOINTERFACE;
    }

    ULONG STDMETHODCALLTYPE AddRef() override {
        return ULONG(ref_count_.fetch_add(1) + 1);
    }

    ULONG STDMETHODCALLTYPE Release() override {
        LONG r = ref_count_.fetch_sub(1) - 1;
        if (r == 0) {
            delete this;
        }
        return ULONG(r);
    }

    static bool has_hdrop(IDataObject *pDataObj) {
        if (!pDataObj) return false;
        FORMATETC fmt{};
        fmt.cfFormat = CF_HDROP;
        fmt.ptd = nullptr;
        fmt.dwAspect = DVASPECT_CONTENT;
        fmt.lindex = -1;
        fmt.tymed = TYMED_HGLOBAL;
        return pDataObj->QueryGetData(&fmt) == S_OK;
    }

    HRESULT STDMETHODCALLTYPE DragEnter(IDataObject *pDataObj, DWORD, POINTL, DWORD *pdwEffect) override {
        bool ok = has_hdrop(pDataObj);
        hovering_.store(ok, std::memory_order_release);
        if (pdwEffect) *pdwEffect = ok ? DROPEFFECT_COPY : DROPEFFECT_NONE;
        return S_OK;
    }

    HRESULT STDMETHODCALLTYPE DragOver(DWORD, POINTL, DWORD *pdwEffect) override {
        bool ok = hovering_.load(std::memory_order_acquire);
        if (pdwEffect) *pdwEffect = ok ? DROPEFFECT_COPY : DROPEFFECT_NONE;
        return S_OK;
    }

    HRESULT STDMETHODCALLTYPE DragLeave() override {
        hovering_.store(false, std::memory_order_release);
        return S_OK;
    }

    HRESULT STDMETHODCALLTYPE Drop(IDataObject *pDataObj, DWORD, POINTL, DWORD *pdwEffect) override {
        hovering_.store(false, std::memory_order_release);
        if (!pDataObj) {
            if (pdwEffect) *pdwEffect = DROPEFFECT_NONE;
            return S_OK;
        }
        FORMATETC fmt{};
        fmt.cfFormat = CF_HDROP;
        fmt.ptd = nullptr;
        fmt.dwAspect = DVASPECT_CONTENT;
        fmt.lindex = -1;
        fmt.tymed = TYMED_HGLOBAL;
        STGMEDIUM stg{};
        if (SUCCEEDED(pDataObj->GetData(&fmt, &stg))) {
            if (stg.tymed == TYMED_HGLOBAL && stg.hGlobal) {
                HDROP hdrop = static_cast<HDROP>(GlobalLock(stg.hGlobal));
                if (hdrop) {
                    UINT count = DragQueryFileW(hdrop, 0xFFFFFFFF, nullptr, 0);
                    std::lock_guard<std::mutex> lk(files_mtx_);
                    for (UINT i = 0; i < count; ++i) {
                        UINT len = DragQueryFileW(hdrop, i, nullptr, 0);
                        if (len > 0) {
                            std::wstring buf(len + 1, L'\0');
                            DragQueryFileW(hdrop, i, buf.data(), len + 1);
                            buf.resize(len);
                            dropped_files_.push_back(std::move(buf));
                        }
                    }
                    GlobalUnlock(stg.hGlobal);
                }
            }
            ReleaseStgMedium(&stg);
            if (pdwEffect) *pdwEffect = DROPEFFECT_COPY;
        } else {
            if (pdwEffect) *pdwEffect = DROPEFFECT_NONE;
        }
        return S_OK;
    }
};

static HWND g_ole_drop_hwnd = nullptr;
static StudioOleDropTarget *g_ole_drop_target = nullptr;
static bool g_ole_inited_by_us = false;

} // namespace
#endif

bool SplatRDEngine::install_win32_drop_target(int64_t p_hwnd) {
#if defined(_WIN32)
    HWND hwnd = reinterpret_cast<HWND>(static_cast<intptr_t>(p_hwnd));
    if (!hwnd) hwnd = GetActiveWindow();
    if (!hwnd) hwnd = GetForegroundWindow();
    if (!hwnd) return false;
    if (g_ole_drop_hwnd == hwnd && g_ole_drop_target != nullptr) {
        return true;
    }
    uninstall_win32_drop_target();

    HRESULT hr_ole = OleInitialize(nullptr);
    if (hr_ole == S_OK) {
        g_ole_inited_by_us = true;
    } else if (hr_ole != S_FALSE) {
        return false;
    }

    auto *target = new StudioOleDropTarget();
    HRESULT hr = RegisterDragDrop(hwnd, target);
    if (hr == DRAGDROP_E_ALREADYREGISTERED) {
        RevokeDragDrop(hwnd);
        hr = RegisterDragDrop(hwnd, target);
    }
    if (FAILED(hr)) {
        target->Release();
        if (g_ole_inited_by_us) {
            OleUninitialize();
            g_ole_inited_by_us = false;
        }
        return false;
    }
    g_ole_drop_hwnd = hwnd;
    g_ole_drop_target = target;
    return true;
#else
    (void)p_hwnd;
    return false;
#endif
}

void SplatRDEngine::uninstall_win32_drop_target() {
#if defined(_WIN32)
    if (g_ole_drop_hwnd) {
        RevokeDragDrop(g_ole_drop_hwnd);
        g_ole_drop_hwnd = nullptr;
    }
    if (g_ole_drop_target) {
        g_ole_drop_target->hovering_.store(false, std::memory_order_release);
        g_ole_drop_target->Release();
        g_ole_drop_target = nullptr;
    }
    if (g_ole_inited_by_us) {
        OleUninitialize();
        g_ole_inited_by_us = false;
    }
#endif
}

Dictionary SplatRDEngine::poll_win32_drop_state() {
    Dictionary out;
    PackedStringArray files;
#if defined(_WIN32)
    if (g_ole_drop_target) {
        out["installed"] = true;
        out["hovering"] = g_ole_drop_target->hovering_.load(std::memory_order_acquire);
        std::vector<std::wstring> batch;
        {
            std::lock_guard<std::mutex> lk(g_ole_drop_target->files_mtx_);
            if (!g_ole_drop_target->dropped_files_.empty()) {
                batch.swap(g_ole_drop_target->dropped_files_);
            }
        }
        for (const auto &ws : batch) {
            if (!ws.empty()) {
                int utf8_len = WideCharToMultiByte(CP_UTF8, 0, ws.c_str(), int(ws.size()), nullptr, 0, nullptr, nullptr);
                if (utf8_len > 0) {
                    std::string u8(utf8_len, '\0');
                    WideCharToMultiByte(CP_UTF8, 0, ws.c_str(), int(ws.size()), u8.data(), utf8_len, nullptr, nullptr);
                    files.push_back(String::utf8(u8.c_str(), utf8_len));
                }
            }
        }
    } else {
        out["installed"] = false;
        out["hovering"] = false;
    }
#else
    out["installed"] = false;
    out["hovering"] = false;
#endif
    out["files"] = files;
    return out;
}

Dictionary SplatRDEngine::query_system_telemetry() {
    Dictionary out;
    out["cpu_pct"] = -1.0;
    out["ram_used_gb"] = 0.0;
    out["ram_total_gb"] = 0.0;
    out["commit_avail_gb"] = 0.0;
    out["gpu_name"] = "";
    out["gpu_pct"] = -1.0;
    out["vram_used_gb"] = -1.0;
    out["vram_total_gb"] = -1.0;
    out["gpu_shared_gb"] = -1.0;
    out["gpu_temp_c"] = -1.0;
    out["gpu_power_w"] = -1.0;
#if defined(_WIN32)
    constexpr double kInvGB = 1.0 / (1024.0 * 1024.0 * 1024.0);

    // 1. CPU Utilization via GetSystemTimes delta
    static uint64_t prev_idle = 0, prev_kernel = 0, prev_user = 0;
    FILETIME ft_idle, ft_kernel, ft_user;
    if (GetSystemTimes(&ft_idle, &ft_kernel, &ft_user)) {
        auto to_u64 = [](const FILETIME &ft) -> uint64_t {
            return (uint64_t(ft.dwHighDateTime) << 32) | uint64_t(ft.dwLowDateTime);
        };
        uint64_t idle = to_u64(ft_idle), kern = to_u64(ft_kernel), user = to_u64(ft_user);
        if (prev_kernel != 0 || prev_user != 0) {
            uint64_t d_idle = (idle >= prev_idle) ? (idle - prev_idle) : 0;
            uint64_t d_tot = ((kern >= prev_kernel) ? (kern - prev_kernel) : 0) + ((user >= prev_user) ? (user - prev_user) : 0);
            if (d_tot > 0) {
                double busy = double(d_tot > d_idle ? (d_tot - d_idle) : 0) / double(d_tot) * 100.0;
                out["cpu_pct"] = std::clamp(busy, 0.0, 100.0);
            }
        }
        prev_idle = idle; prev_kernel = kern; prev_user = user;
    }

    // 2. Physical RAM & Available Commit Memory (Windows GB = 1024^3)
    MEMORYSTATUSEX ms{};
    ms.dwLength = sizeof(ms);
    if (GlobalMemoryStatusEx(&ms)) {
        out["ram_total_gb"] = double(ms.ullTotalPhys) * kInvGB;
        out["ram_used_gb"] = double(ms.ullTotalPhys - ms.ullAvailPhys) * kInvGB;
        out["commit_avail_gb"] = double(ms.ullAvailPageFile) * kInvGB;
    }

    // 3. DXGI GPU Name + Local Dedicated VRAM + Shared GPU RAM (works on NVIDIA, AMD, Intel!)
    static HMODULE s_dxgi = LoadLibraryA("dxgi.dll");
    static bool s_dxgi_init = false;
    static IDXGIAdapter3 *s_adapter3 = nullptr;
    static std::string s_gpu_name;
    static double s_vram_total_gb = -1.0;
    if (s_dxgi && !s_dxgi_init) {
        s_dxgi_init = true;
        using CreateFactoryFn = HRESULT(WINAPI *)(REFIID, void **);
        auto fn = reinterpret_cast<CreateFactoryFn>(GetProcAddress(s_dxgi, "CreateDXGIFactory1"));
        if (fn) {
            IDXGIFactory4 *fac = nullptr;
            if (SUCCEEDED(fn(__uuidof(IDXGIFactory4), reinterpret_cast<void **>(&fac))) && fac) {
                IDXGIAdapter1 *best_a1 = nullptr;
                SIZE_T best_vram = 0;
                for (UINT i = 0;; ++i) {
                    IDXGIAdapter1 *a1 = nullptr;
                    if (fac->EnumAdapters1(i, &a1) == DXGI_ERROR_NOT_FOUND) break;
                    DXGI_ADAPTER_DESC1 desc{};
                    if (SUCCEEDED(a1->GetDesc1(&desc)) && !(desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE)) {
                        if (!best_a1 || desc.DedicatedVideoMemory > best_vram) {
                            if (best_a1) best_a1->Release();
                            best_a1 = a1;
                            best_vram = desc.DedicatedVideoMemory;
                            int nb = WideCharToMultiByte(CP_UTF8, 0, desc.Description, -1, nullptr, 0, nullptr, nullptr);
                            if (nb > 1) {
                                s_gpu_name.resize(size_t(nb - 1));
                                WideCharToMultiByte(CP_UTF8, 0, desc.Description, -1, &s_gpu_name[0], nb, nullptr, nullptr);
                            }
                            s_vram_total_gb = double(desc.DedicatedVideoMemory) * kInvGB;
                            continue;
                        }
                    }
                    a1->Release();
                }
                if (best_a1) {
                    best_a1->QueryInterface(__uuidof(IDXGIAdapter3), reinterpret_cast<void **>(&s_adapter3));
                    best_a1->Release();
                }
                fac->Release();
            }
        }
    }
    if (!s_gpu_name.empty()) out["gpu_name"] = String::utf8(s_gpu_name.c_str());
    if (s_vram_total_gb > 0.0) out["vram_total_gb"] = s_vram_total_gb;
    if (s_adapter3) {
        DXGI_QUERY_VIDEO_MEMORY_INFO local_info{};
        if (SUCCEEDED(s_adapter3->QueryVideoMemoryInfo(0, DXGI_MEMORY_SEGMENT_GROUP_LOCAL, &local_info))) {
            out["vram_used_gb"] = double(local_info.CurrentUsage) * kInvGB;
        }
        DXGI_QUERY_VIDEO_MEMORY_INFO shared_info{};
        if (SUCCEEDED(s_adapter3->QueryVideoMemoryInfo(0, DXGI_MEMORY_SEGMENT_GROUP_NON_LOCAL, &shared_info))) {
            out["gpu_shared_gb"] = double(shared_info.CurrentUsage) * kInvGB;
        }
    }

    // 4. Optional dynamic NVML (NVIDIA GPU %, Temp C, Power W, exact total/used VRAM — silent fallback on non-NVIDIA)
    struct NvmlUtil { unsigned int gpu; unsigned int memory; };
    struct NvmlMem { unsigned long long total; unsigned long long free; unsigned long long used; };
    using NvmlInitFn = int (*)(void);
    using NvmlGetDevFn = int (*)(unsigned int, void **);
    using NvmlGetUtilFn = int (*)(void *, NvmlUtil *);
    using NvmlGetMemFn = int (*)(void *, NvmlMem *);
    using NvmlGetTempFn = int (*)(void *, int, unsigned int *);
    using NvmlGetPowFn = int (*)(void *, unsigned int *);
    static bool s_nvml_tried = false;
    static void *s_nvml_dev = nullptr;
    static NvmlGetUtilFn s_nvml_util = nullptr;
    static NvmlGetMemFn s_nvml_mem = nullptr;
    static NvmlGetTempFn s_nvml_temp = nullptr;
    static NvmlGetPowFn s_nvml_pow = nullptr;
    if (!s_nvml_tried) {
        s_nvml_tried = true;
        HMODULE nvml = LoadLibraryA("nvml.dll");
        if (!nvml) nvml = LoadLibraryA("C:\\Windows\\System32\\nvml.dll");
        if (nvml) {
            auto init_fn = reinterpret_cast<NvmlInitFn>(GetProcAddress(nvml, "nvmlInit_v2"));
            if (!init_fn) init_fn = reinterpret_cast<NvmlInitFn>(GetProcAddress(nvml, "nvmlInit"));
            auto dev_fn = reinterpret_cast<NvmlGetDevFn>(GetProcAddress(nvml, "nvmlDeviceGetHandleByIndex_v2"));
            if (!dev_fn) dev_fn = reinterpret_cast<NvmlGetDevFn>(GetProcAddress(nvml, "nvmlDeviceGetHandleByIndex"));
            if (init_fn && dev_fn && init_fn() == 0 && dev_fn(0, &s_nvml_dev) == 0 && s_nvml_dev) {
                s_nvml_util = reinterpret_cast<NvmlGetUtilFn>(GetProcAddress(nvml, "nvmlDeviceGetUtilizationRates"));
                s_nvml_mem  = reinterpret_cast<NvmlGetMemFn>(GetProcAddress(nvml, "nvmlDeviceGetMemoryInfo"));
                s_nvml_temp = reinterpret_cast<NvmlGetTempFn>(GetProcAddress(nvml, "nvmlDeviceGetTemperature"));
                s_nvml_pow  = reinterpret_cast<NvmlGetPowFn>(GetProcAddress(nvml, "nvmlDeviceGetPowerUsage"));
            }
        }
    }
    if (s_nvml_dev) {
        if (s_nvml_util) {
            NvmlUtil u{};
            if (s_nvml_util(s_nvml_dev, &u) == 0) out["gpu_pct"] = double(u.gpu);
        }
        if (s_nvml_mem) {
            NvmlMem m{};
            if (s_nvml_mem(s_nvml_dev, &m) == 0) {
                out["vram_used_gb"] = double(m.used) * kInvGB;
                out["vram_total_gb"] = double(m.total) * kInvGB;
            }
        }
        if (s_nvml_temp) {
            unsigned int tc = 0;
            if (s_nvml_temp(s_nvml_dev, 0, &tc) == 0) out["gpu_temp_c"] = double(tc);
        }
        if (s_nvml_pow) {
            unsigned int mw = 0;
            if (s_nvml_pow(s_nvml_dev, &mw) == 0) out["gpu_power_w"] = double(mw) / 1000.0;
        }
    }
#endif
    return out;
}

void SplatRDEngine::release_gpu_resources() {
    std::lock_guard<std::mutex> lk(mutex_);
    if (!rd_initialized_) return;
    RenderingServer *rs = RenderingServer::get_singleton();
    if (!rs) return;
    RenderingDevice *rd = rs->get_rendering_device();
    if (!rd) return;

    free_targets_rt(rd);
    free_sort_buffers_rt(rd);
    sorter_.release(rd);
    free_asset_buffers_rt(rd);

    auto sf = [&](RID &r) { if (r.is_valid()) { rd->free_rid(r); r = RID(); } };
    sf(pip_chunk_cull_); sf(pip_preprocess_edit_); sf(pip_preprocess_stage_); sf(pip_prepare_sort_);
    sf(pip_splat_sorted_); sf(pip_splat_stochastic_); sf(pip_splat_sorted_nodepth_); sf(pip_splat_overdraw_);
    sf(pip_centers_); sf(pip_id_pick_); sf(pip_hiz_depth_); sf(pip_depth_reduce_); sf(pip_vis_scatter_); sf(pip_select_); sf(pip_histogram_);
    sf(pip_composite_edit_); sf(pip_composite_stage_); sf(pip_composite_overdraw_);

    sf(sh_chunk_cull_); sf(sh_preprocess_); sf(sh_prepare_sort_);
    sf(sh_splat_); sf(sh_centers_); sf(sh_id_pick_); sf(sh_hiz_depth_); sf(sh_depth_reduce_); sf(sh_vis_scatter_); sf(sh_select_); sf(sh_histogram_); sf(sh_composite_);
    sf(sampler_linear_); sf(sampler_nearest_); sf(lut_tex_); sf(fallback_depth_tex_); sf(dummy_mask_tex_);
    sf(buf_frame_ubo_); sf(buf_centers_ubo_); sf(buf_counters_); sf(buf_sort_args_); sf(buf_indirect_cmd_);
    sf(buf_chunk_args_); sf(buf_chunk_indirect_); sf(buf_chunk_ubo_);
    sf(buf_sel_ubo_); sf(buf_sel_poly_); sf(buf_sel_vis_bits_); sf(buf_sel_delta_); sel_poly_cap_ = 0; sel_vis_words_cap_ = 0; sel_delta_words_cap_ = 0;
    sf(buf_prep_ubo_); sf(buf_comp_ubo_); sf(buf_hist_); sf(buf_hist_ubo_);

    rd_initialized_ = false;
}
