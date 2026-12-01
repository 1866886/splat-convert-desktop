#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/classes/rendering_device.hpp>
#include <godot_cpp/classes/render_scene_buffers_rd.hpp>
#include <godot_cpp/classes/render_scene_data_rd.hpp>
#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/variant/rid.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/transform3d.hpp>
#include <godot_cpp/variant/projection.hpp>

#include "splat_types.h"
#include "splat_session.h"
#include "splat_radix_sorter.h"
#include <mutex>
#include <thread>
#include <vector>
#include <string>

namespace godot {

// Unified C++ RenderingDevice 3DGS Engine for Godot 4.6 (Windows Forward+ & Android Mobile)
// - Single shared static geometry + quantized SH VRAM allocation across EDIT_PROFILE / STAGE_PROFILE / SAFE_PROFILE
// - Specialization Constants for EDIT_PROFILE vs STAGE_PROFILE and Normal vs Stochastic Alpha OIT
// - Range-normalized 16-bit log depth key + 32-bit golden reference + mobile-safe Reduce-then-Scan radix sort
// - True hardware POINT_LIST + Z-Buffer + SH0 for SAFE_PROFILE & Centers display mode
// - GPU Compute selection (Box/Lasso/Ellipse/Polygon/Brush/CSG/Color/Opacity/Size/Semantic Mask)
// - On-demand offscreen R32UI exact (sourceIndex + 1) ID pick buffer
class SplatRDEngine : public RefCounted {
    GDCLASS(SplatRDEngine, RefCounted);

protected:
    static void _bind_methods();

public:
    SplatRDEngine();
    ~SplatRDEngine() override;

    static SplatRDEngine *get_active_instance();
    void set_as_active_instance(bool p_active);

    // Session binding & GPU resource synchronization
    void set_session(const Ref<SplatEditSession> &p_session);
    Ref<SplatEditSession> get_session() const;
    void set_shader_dir(const String &p_dir);

    // Profile & rendering controls
    void set_render_profile(int32_t p_profile);        // 0=EDIT, 1=STAGE, 2=SAFE
    int32_t get_render_profile() const { return render_profile_; }
    void set_display_mode(int32_t p_mode);             // 0=SPLAT, 1=CENTERS, 2=RINGS
    int32_t get_display_mode() const { return display_mode_; }
    void set_active_sh_degree(int32_t p_deg);          // 0..3 (manual switch; default 3 in Edit)
    int32_t get_active_sh_degree() const { return active_sh_degree_; }
    void set_min_splat_size(float p_px);               // default 2.0 px
    float get_min_splat_size() const { return min_splat_size_; }
    void set_splat_scale(float p_mul);
    void set_opacity_multiplier(float p_mul);
    void set_point_size(float p_px);
    void set_radial_sort(bool p_enabled);
    void set_use_32bit_sort_key(bool p_enabled);
    void set_sort_backend(int32_t p_backend);          // 0=Auto, 1=PocketSplat-Mask, 2=PocketSplat-Ballot
    String get_sort_backend_name() const;
    void set_chunk_cull_enabled(bool p_enabled);       // PocketSplat 256-splat coarse frustum + size chunk cull
    bool get_chunk_cull_enabled() const { return chunk_cull_enabled_; }
    void set_hiz_occlusion_enabled(bool p_enabled);    // Tier 2c: SuperSplat 16x16 conservative temporal Hi-Z occlusion cull
    bool get_hiz_occlusion_enabled() const { return hiz_occlusion_enabled_; }
    void set_static_cache_enabled(bool p_enabled);     // Tier 1a: skip preprocess+sort (+draw in static Edit) when unchanged
    bool get_static_cache_enabled() const { return static_cache_enabled_; }
    void invalidate_render_cache();
    void set_gpu_selection_enabled(bool p_enabled);    // Real Vulkan Compute selection (splat_select.comp)
    void set_selection_footprint_scale(float p_scale); // Tier 2a: 0.0 = center-exact (default), >0 = SuperSplat footprint radius
    float get_selection_footprint_scale() const { return selection_footprint_scale_; }
    void set_stochastic_alpha_mode(int32_t p_mode);    // 0=OFF, 1=AUTO (on drag), 2=ALWAYS
    void set_camera_dragging(bool p_dragging);
    void set_show_selection_tint(bool p_show);
    void set_isolate_selected(bool p_isolate);
    void set_split_compare(bool p_enabled, float p_split_x_norm = 0.5f);
    void set_csg_tint_enabled(bool p_enabled);
    void set_grid_visible(bool p_visible);
    bool get_grid_visible() const { return show_grid_; }
    void set_grid_ref_distance(float p_dist);
    void set_stage_lighting(const Vector3 &p_sun_dir, const Color &p_sun_col, float p_blend, float p_exposure);

    // Camera-Raw Color Grading + 3D LUT + CSG Program upload
    void set_color_grade_dict(const Dictionary &p_grade);
    void set_grade_target_objects(const PackedInt32Array &p_obj_ids);
    Color evaluate_pre_hsl_grade(const Color &p_raw_color) const;
    bool load_lut_png(const String &p_path);
    void clear_lut();
    void set_csg_program(const PackedInt32Array &p_prim_kinds, const PackedFloat32Array &p_inv_mats16, const PackedInt32Array &p_ops, bool p_enabled, bool p_invert);
    Dictionary get_csg_program_dict() const;
    // Non-destructive 3DGS Heap Measurement GPU Temporary View Modes (0=Std, 1=Translucent, 2=Heatmap, 3=GridCompare)
    void set_measure_viz(
        int32_t p_mode,
        const Vector3 &p_origin,
        const Vector3 &p_normal,
        const Vector3 &p_axis_u,
        const Vector3 &p_axis_v,
        const PackedVector2Array &p_poly_uv,
        const Vector4 &p_poly_bounds_uv,
        float p_max_height,
        float p_translucent_alpha = 0.30f,
        float p_grid_ghost_alpha = 0.06f);
    void clear_measure_viz();

    // GPU Compute Selection (executes synchronously on RD or queues on render thread, returns changed count)
    Dictionary run_gpu_selection(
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
        bool p_record_history = true);

    // On-demand exact pixel pick (anti-floater solid surface + object transforms + soft fallback)
    Dictionary pick_splat_at_pixel(
        const Vector2i &p_pixel,
        const Transform3D &p_cam_xform,
        const Projection &p_cam_proj,
        const Vector2i &p_viewport_size);

    // Exact V1.9 SolidSurfacePicker port (2-pass alpha 0.45/0.16, 5x5 45th-pct median depth, 9x9 Jacobi PCA normal)
    Dictionary pick_surface_at_pixel(
        const Vector2i &p_pixel,
        const Transform3D &p_cam_xform,
        const Projection &p_cam_proj,
        const Vector2i &p_viewport_size,
        bool p_allow_soft_fallback = true);

    void invalidate_pick_cache();

    // Model-only RGB+Luminance 64-bin histogram (sampled from CPU asset + active grade)
    Dictionary compute_model_histogram(int32_t p_bins = 64) const;

    // Capture last rendered Gaussian RGBA image (for SAM 2.1 Tiny / LaMa / F12 screenshot / ΔE verify)
    Ref<Image> capture_splat_image();

    // Silent Offscreen Vulkan RD Color + R32UI Pick Capture for ANY Perspective or Orthographic Camera Pose
    // Powers: V1.9 M08 Semantic 2D/3D Multi-View & M09 Plane Inpaint L2 (LaMa 512x512 Ortho Planar Reprojection)
    Dictionary render_offscreen_view(
        const Transform3D &p_cam_xform,
        const Projection &p_cam_proj,
        const Vector2i &p_color_size,
        const Vector2i &p_pick_size = Vector2i(0, 0),
        bool p_hide_selection = true,
        float p_pick_alpha_thresh = 0.05f,
        const Color &p_clear_color = Color(0.086f, 0.094f, 0.114f, 1.0f));

    // Diagnostics & Telemetry (strictly separated Gaussian VRAM vs Stage Lighting VRAM + timings)
    Dictionary get_render_stats() const;
    static bool apply_windows_dark_chrome(int64_t p_hwnd = 0);
    static bool install_win32_drop_target(int64_t p_hwnd = 0);
    static void uninstall_win32_drop_target();
    static Dictionary poll_win32_drop_state();
    static Dictionary query_system_telemetry();

    // Called on Godot Render Thread by SplatCompositorEffect::_render_callback
    void render_in_compositor(
        RenderSceneBuffersRD *p_scene_buffers,
        RenderSceneDataRD *p_scene_data,
        int32_t p_view);

    // Explicit cleanup on render thread
    void release_gpu_resources();

private:
    bool ensure_initialized_rt(RenderingDevice *rd);
    bool ensure_asset_uploaded_rt(RenderingDevice *rd);
    void sync_state_if_dirty_rt(RenderingDevice *rd);
    bool ensure_targets_rt(RenderingDevice *rd, const Vector2i &size);
    bool ensure_sort_buffers_rt(RenderingDevice *rd, uint32_t max_visible);
    void ensure_lut_uploaded_rt(RenderingDevice *rd);
    RID load_compute_shader_rt(RenderingDevice *rd, const String &spv_name);
    RID load_graphics_shader_rt(RenderingDevice *rd, const String &vert_spv, const String &frag_spv);
    void free_targets_rt(RenderingDevice *rd);
    void free_asset_buffers_rt(RenderingDevice *rd);
    void free_sort_buffers_rt(RenderingDevice *rd);
    void fill_frame_ubo(splat::FrameParamsUBO &ubo, const Transform3D &cam_xform, const Projection &cam_proj, const Vector2i &size, bool is_ortho, float &out_y_flip);
    void run_id_pick_pass_rt(RenderingDevice *rd, const Vector2i &size, float y_flip, uint32_t visible_count);
    bool ensure_pick_small_target_rt(RenderingDevice *rd, const Vector2i &size);
    bool ensure_offscreen_color_target_rt(RenderingDevice *rd, const Vector2i &size);
    void invalidate_pick_caches_locked();
    Dictionary pick_surface_impl(
        const Vector2i &p_pixel,
        const Transform3D &p_cam_xform,
        const Projection &p_cam_proj,
        const Vector2i &p_viewport_size,
        bool p_allow_soft_fallback,
        bool p_allow_mist_fallback);

    mutable std::mutex mutex_;
    Ref<SplatEditSession> session_;
    String shader_dir_ = "res://bin/shaders";

    // Render parameters
    int32_t render_profile_ = splat::PROFILE_EDIT;
    int32_t display_mode_ = splat::DISPLAY_SPLAT;
    int32_t active_sh_degree_ = 3;
    float min_splat_size_ = 0.8f; // 0.8px smooth sub-pixel fade (0.36..0.92px) -> solid buildings, zero popping!
    float splat_scale_ = 1.0f;
    float opacity_mul_ = 1.0f;
    float point_size_ = 2.0f;
    bool radial_sort_ = true;
    bool use_32bit_key_ = true;   // 32-bit exact float depth default on desktop -> 0 depth-tie atomicAdd flicker!
    bool chunk_cull_enabled_ = true;
    bool hiz_occlusion_enabled_ = false;
    bool static_cache_enabled_ = true;
    bool gpu_selection_enabled_ = true;
    int32_t stochastic_mode_ = 0; // 0 = OFF (always clean GPU radix-sorted alpha!), 1 = Auto, 2 = Always
    bool camera_dragging_ = false;
    bool show_selection_tint_ = true;
    bool isolate_selected_ = false;
    bool split_compare_ = false;
    float split_x_norm_ = 0.5f;
    bool csg_tint_enabled_ = false;
    bool show_grid_ = true;
    float grid_ref_dist_ = 5.0f;
    float ring_width_ = 0.04f;

    // Stage lighting params
    Vector3 stage_sun_dir_ = Vector3(0.4f, 0.8f, 0.4f);
    Color stage_sun_col_ = Color(1.0f, 0.98f, 0.94f, 1.0f);
    float stage_lighting_blend_ = 0.0f;
    float stage_exposure_ = 1.0f;

    // Color grade & LUT
    splat::ColorGradeParams grade_;
    std::vector<uint32_t> grade_target_obj_ids_;
    bool grade_modified_ = false;
    bool lut_dirty_ = true;
    std::vector<uint8_t> lut_rgba_; // 256x16x4

    // CSG program
    bool csg_enabled_ = false;
    bool csg_invert_ = false;
    uint32_t csg_prim_count_ = 0;
    uint32_t csg_op_count_ = 0;
    uint32_t csg_kinds_[splat::kMaxCsgPrims] = {};
    float csg_inv_mats_[splat::kMaxCsgPrims][16] = {};
    uint32_t csg_ops_[splat::kMaxCsgOps] = {};

    // Measure Heap GPU temporary view override (1:1 V1.9 cloud.js setMeasureVizUniforms)
    uint32_t measure_viz_mode_ = 0;
    uint32_t measure_poly_count_ = 0;
    float measure_origin_[4] = {0, 0, 0, 0};
    float measure_normal_[4] = {0, 1, 0, 0};
    float measure_axis_u_[4] = {1, 0, 0, 0};
    float measure_axis_v_[4] = {0, 0, 1, 0};
    float measure_poly_bounds_[4] = {0, 0, 0, 0};
    float measure_viz_params_[4] = {1.0f, 0.30f, 0.06f, 0.0f};
    float measure_poly_packed_[24][4] = {};

    // Render-thread GPU handles (Godot RenderingDevice RIDs)
    bool rd_initialized_ = false;
    bool rd_failed_ = false;
    String rd_last_error_;

    RID sh_chunk_cull_, pip_chunk_cull_;
    RID sh_preprocess_, pip_preprocess_edit_, pip_preprocess_stage_;
    RID sh_prepare_sort_, pip_prepare_sort_;
    RID sh_splat_, pip_splat_sorted_, pip_splat_stochastic_, pip_splat_sorted_nodepth_, pip_splat_overdraw_;
    RID sh_centers_, pip_centers_;
    RID sh_id_pick_, pip_id_pick_;
    RID sh_hiz_depth_, pip_hiz_depth_;
    RID sh_depth_reduce_, pip_depth_reduce_;
    RID sh_vis_scatter_, pip_vis_scatter_;
    RID sh_select_, pip_select_;
    RID sh_histogram_, pip_histogram_;
    RID sh_composite_, pip_composite_edit_, pip_composite_stage_, pip_composite_overdraw_;

    SplatRadixSorter sorter_;
    std::thread::id render_thread_id_{};

    RID sampler_linear_, sampler_nearest_;
    RID lut_tex_;
    RID fallback_depth_tex_;
    RID dummy_mask_tex_;

    // Single shared Gaussian asset GPU buffers
    uint64_t uploaded_asset_rev_ = 0;
    uint64_t uploaded_state_rev_ = 0;
    uint64_t last_proj_state_rev_ = 0;
    uint32_t uploaded_point_count_ = 0;
    uint32_t uploaded_extra_count_ = 0;
    RID buf_geom_;
    RID buf_state_;
    RID buf_sh_;
    RID buf_chunks_;        // 256-splat conservative AABB + max_scale (32 B/chunk, PocketSplat coarse cull)
    RID buf_chunk_list_;    // Surviving chunk indices written in ascending order by splat_chunk_cull.comp
    RID buf_chunk_args_;    // SSBO: {dispatch_x, dispatch_y, dispatch_z, visible_chunks}
    RID buf_chunk_indirect_;// INDIRECT-ONLY buffer copied via buffer_copy -> zero Vulkan RAW hazards!
    RID buf_chunk_ubo_;
    uint32_t uploaded_chunk_count_ = 0;
    uint32_t last_visible_chunks_ = 0;
    uint64_t vram_chunk_bytes_ = 0;
    bool has_render_order_ = false;

    // On-demand GPU Compute selection buffers (splat_select.comp)
    RID buf_sel_ubo_;
    RID buf_sel_poly_;
    uint32_t sel_poly_cap_ = 0;
    RID buf_sel_vis_bits_;
    uint32_t sel_vis_words_cap_ = 0;
    RID buf_sel_delta_;     // 1-bit-per-splat changed bitmask (4.36 MiB for 35M splats; zero global atomics!)
    uint32_t sel_delta_words_cap_ = 0;
    float selection_footprint_scale_ = 0.0f;
    bool last_select_used_gpu_ = false;

    RID buf_frame_ubo_;
    RID buf_centers_ubo_;
    RID buf_counters_;
    RID buf_sort_args_;     // SSBO only: {sort_count, num_blocks, dispatch_x/y/z, draw_cmd[4]}
    RID buf_indirect_cmd_;  // INDIRECT-ONLY buffer copied via buffer_copy -> clean Vulkan TRANSFER->DRAW_INDIRECT barrier!
    RID buf_prep_ubo_;
    RID buf_comp_ubo_;
    mutable RID buf_hist_;
    mutable RID buf_hist_ubo_;

    // Compacted visible projected buffer (sort buffers owned by modular SplatRadixSorter)
    uint32_t sort_capacity_ = 0;
    uint32_t desired_sort_cap_ = 0;
    bool need_counter_readback_ = true;
    RID buf_projected_;

    // Offscreen render targets (matched to viewport internal size)
    Vector2i target_size_ = Vector2i(0, 0);
    RID tex_splat_color_;     // RGBA16F
    RID tex_splat_depth_;     // D32_SFLOAT (for Stochastic OIT, Centers Z-buffer, ID pick)
    RID tex_id_pick_;         // R32UI (on-demand exact ID buffer)
    RID tex_hiz_qdepth_;      // D32_SFLOAT Quarter-Res (W/4 x H/4) opaque-core depth prepass (16x faster!)
    RID tex_hiz_depth_;       // R32F 4x4-reduced (=16x16 full-res) farthest-depth map (SuperSplat Hi-Z)
    RID fb_splat_color_;      // Color-only framebuffer (sorted alpha blend)
    RID fb_splat_depth_;      // Color + Depth framebuffer (Stochastic OIT & Centers)
    RID fb_hiz_qdepth_;       // Depth-only Quarter-Res framebuffer (Tier 2c Hi-Z prepass)
    RID fb_id_pick_;          // R32UI + Depth framebuffer

    // Frame stats & VRAM budget telemetry
    uint64_t frame_counter_ = 0;
    uint64_t vram_geom_bytes_ = 0;
    uint64_t vram_sh_bytes_ = 0;
    uint64_t vram_state_bytes_ = 0;
    uint64_t vram_sort_bytes_ = 0;
    uint64_t vram_targets_bytes_ = 0;
    uint32_t last_visible_count_ = 0;
    double last_frame_ms_ = 0.0;
    double last_upload_ms_ = 0.0;
    bool last_used_stochastic_ = false;
    bool last_used_safe_points_ = false;
    bool last_sort_cache_hit_ = false;
    bool last_image_cache_hit_ = false;

    // Tier 1a: Static Frame Dirty Cache (Level 1 = skip cull/preprocess/sort; Level 2 = reuse tex_splat_color_)
    uint64_t last_sort_hash_ = 0;
    uint64_t lut_rev_ = 0;
    uint64_t render_cache_nonce_ = 0;
    bool has_valid_sort_cache_ = false;
    bool has_valid_image_cache_ = false;
    bool depth_cache_dirty_ = true;
    RID last_final_vals_;
    RID last_scene_depth_;

    // Tier 2c: Temporal Hi-Z previous frame camera & scene signature
    bool prev_hiz_valid_ = false;
    bool last_hiz_active_ = false;
    uint64_t prev_hiz_scene_hash_ = 0;
    Transform3D prev_hiz_cam_xform_;
    float prev_hiz_vp_[16] = {};
    float prev_hiz_view_z_row_[4] = {};
    float prev_hiz_clip_z_[4] = {};
    float prev_hiz_info_[4] = {};
    Vector2i hiz_qsize_ = Vector2i(0, 0);
    Vector2i hiz_blocks_ = Vector2i(0, 0);

    // Last camera snapshot for async pick/capture
    Transform3D last_cam_xform_;
    Projection last_cam_proj_;
    float last_y_flip_ = 1.0f;

    // Pending GPU readback requests (executed safely on render thread)
    bool pending_capture_ = false;
    PackedByteArray captured_rgba16f_;
    Vector2i captured_size_ = Vector2i(0, 0);

    bool pending_pick_ = false;
    Vector2i pick_pixel_ = Vector2i(0, 0);
    uint32_t pick_result_id_ = 0;
    bool pick_done_ = false;

    // Downsampled (max 512px) SolidSurfacePicker GPU target + CPU readback cache (V1.9 surface-picker.js 1:1)
    Vector2i pick_small_size_ = Vector2i(0, 0);
    RID tex_pick_id_small_;
    RID tex_pick_depth_small_;
    RID fb_pick_small_;

    // Reusable offscreen RGBA16F color target for silent 3D Semantic & LaMa Ortho captures
    Vector2i offscreen_color_size_ = Vector2i(0, 0);
    RID tex_offscreen_color_;
    RID fb_offscreen_color_;

    struct SurfacePickCacheSlot {
        uint64_t sig = 0;
        int32_t pw = 0;
        int32_t ph = 0;
        float alpha_threshold = -1.0f;
        std::vector<uint32_t> id_grid;
    };
    SurfacePickCacheSlot pick_cache_primary_;
    SurfacePickCacheSlot pick_cache_fallback_;
    SurfacePickCacheSlot pick_cache_soft_;
};

} // namespace godot
