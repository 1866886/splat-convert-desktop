#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/packed_color_array.hpp>
#include <godot_cpp/variant/transform3d.hpp>
#include <godot_cpp/variant/projection.hpp>

#include "splat_session.h"

namespace godot {

// High-speed C++20 geometry, alignment, filtering, inpainting, and 2.5D measurement algorithms
// migrated directly from V1.9 (alignment.js, selection.js, plane-inpaint.js, measure/geometry-engine.js).
class SplatAlgorithms : public RefCounted {
    GDCLASS(SplatAlgorithms, RefCounted);

protected:
    static void _bind_methods();

public:
    // 0. Global thread-safe cancellation, live progress & adaptive multi-threading telemetry
    static void reset_task_state();
    static void request_cancel();
    static bool is_cancel_requested();
    static Dictionary get_task_progress();
    static Dictionary get_thread_policy_info();

    // 1. Auto Alignment (A): RANSAC ground plane + PCA normal + 90-deg XZ wall voting + Y=0 ground snap
    static Dictionary compute_auto_align(const Ref<SplatEditSession> &p_session, int32_t p_obj_id = 0);
    // Detect tilted scene candidate on load (returns {should_prompt, tilt_deg, ...})
    static Dictionary detect_tilted_scene(const Ref<SplatEditSession> &p_session, int32_t p_obj_id = 0);
    // Vertical 2-point alignment (U): align p0->p1 to +Y
    static Transform3D compute_vertical_align(const Transform3D &p_current, const Vector3 &p0, const Vector3 &p1, bool p_flip = false);
    // 3-point plane alignment (L): align plane (p0,p1,p2) to Y=0 with denser side facing +Y
    static Transform3D compute_plane_align(const Ref<SplatEditSession> &p_session, const Transform3D &p_current, const Vector3 &p0, const Vector3 &p1, const Vector3 &p2, bool p_flip = false);
    // OpenCV (-Y) -> +Y-up flip + 5th percentile ground Y=0
    static Transform3D compute_opencv_yup_flip(const Ref<SplatEditSession> &p_session, const Transform3D &p_current);
    // Rigid 180-deg flip around world X axis passing through pivot (matches V1.9 flipLastAligned180)
    static Transform3D compute_flip_180_around_pivot(const Transform3D &p_current, const Vector3 &p_pivot);

    // 2. Floater Detection (F): 53-bit spatial voxel hash 3x3x3 neighborhood density <= max_neighbors (world-space, CSG-scoped)
    static PackedInt32Array detect_floaters(const Ref<SplatEditSession> &p_session, float p_voxel_size = 0.12f, int32_t p_max_neighbors = 5, float p_max_opacity = 0.95f, const Dictionary &p_csg_dict = Dictionary());

    // 2b. Conservative Post-Load Automatic Outlier Detection (Multi-Threaded Voxel-DBSCAN + Core-Envelope Guard + ROR/SOR Verification)
    static Dictionary detect_scene_outliers(const Ref<SplatEditSession> &p_session, int32_t p_obj_id = 0);

    // 3. Connected Component BFS (world-space flat CSR spatial grid BFS from seed source_index, CSG-scoped)
    static PackedInt32Array select_connected_component(const Ref<SplatEditSession> &p_session, int32_t p_seed_src_idx, float p_voxel_size = 0.15f, const Dictionary &p_csg_dict = Dictionary());

    // 3b. Fast Filter Distribution Histogram (kind: 0=opacity [0..1], 1=world-space size metric 0=max/1=mean/2=ratio)
    static Dictionary compute_filter_histogram(const Ref<SplatEditSession> &p_session, int32_t p_kind, int32_t p_metric = 0, int32_t p_bins = 48);

    // 4. Plane Inpainting (J): L0 solid / L1 harmonic diffusion + PatchMatch / L2 LaMa texture -> oriented Gaussian patch
    static Dictionary generate_plane_inpaint(
        const Ref<SplatEditSession> &p_session,
        const PackedVector3Array &p_collar_points,
        const PackedColorArray &p_collar_colors,
        const PackedVector3Array &p_quad_corners,
        const Vector3 &p_cam_pos,
        int32_t p_level, // 0=L0 solid, 1=L1 harmonic, 2=L2 LaMa
        const Color &p_solid_color,
        const Ref<Image> &p_lama_rgb,
        float p_edge_feather = 0.18f);

    // 4b. Exact 1:1 V1.9 Plane Inpaint Pipeline (R32UI collar sampling + RANSAC plane + ray-plane unproject + L2 512x512 Ortho)
    static Dictionary fit_inpaint_plane_from_pick(
        const Ref<SplatEditSession> &p_session,
        const Transform3D &p_cam_xform,
        const Projection &p_cam_proj,
        const Vector4 &p_box_norm01,
        const PackedByteArray &p_pick_ids,
        int32_t p_pick_w,
        int32_t p_pick_h);

    static Dictionary generate_plane_inpaint_v2(
        const Ref<SplatEditSession> &p_session,
        const Dictionary &p_fit_dict,
        int32_t p_level, // 0=L0 solid, 1=L1 harmonic+PatchMatch, 2=L2 LaMa analytical reprojection
        const Color &p_solid_color,
        const Ref<Image> &p_lama_rgb,
        float p_edge_feather = 0.18f,
        const String &p_object_name = "");

    // 4c. Exact 1:1 V1.9 Semantic 2D/3D Engine (semantic-engine.js + occlusion-worker.js in C++20)
    static Dictionary classify_semantic_dimension(
        const Ref<SplatEditSession> &p_session,
        const Transform3D &p_cam_xform,
        const Ref<Image> &p_mask_img,
        const PackedByteArray &p_pick_ids,
        int32_t p_pick_w,
        int32_t p_pick_h);

    static PackedInt32Array resolve_semantic_2d_selection(
        const Ref<SplatEditSession> &p_session,
        const Transform3D &p_cam_xform,
        const Projection &p_cam_proj,
        const Ref<Image> &p_mask_img,
        const PackedByteArray &p_pick_ids,
        int32_t p_pick_w,
        int32_t p_pick_h,
        int32_t p_depth_mode, // 0=surface, 1=through
        float p_through_depth_m = 0.8f,
        bool p_infinite_depth = false,
        const Dictionary &p_csg_dict = Dictionary());

    static Dictionary plan_semantic_3d_views(
        const Ref<SplatEditSession> &p_session,
        const Transform3D &p_cam_xform,
        const Projection &p_cam_proj,
        const Ref<Image> &p_mask_img,
        const PackedByteArray &p_pick_ids,
        int32_t p_pick_w,
        int32_t p_pick_h,
        int32_t p_view_count = 6);

    static PackedInt32Array fuse_semantic_3d_views(
        const Ref<SplatEditSession> &p_session,
        const PackedInt32Array &p_primary_visible,
        const PackedInt32Array &p_primary_bg,
        const Vector3 &p_anchor_center,
        float p_obj_radius,
        const Array &p_view_observations,
        const Dictionary &p_csg_dict = Dictionary(),
        bool p_is_floating = false);

    // 4c-2. Post-Semantic Selection Refinement & Monochrome Closed-Shell Object Selection (OKLab + 3D Voxel Region Growing + Closed-Shell Exterior Flood-Fill)
    static Dictionary refine_semantic_selection(
        const Ref<SplatEditSession> &p_session,
        const PackedInt32Array &p_base_indices,
        bool p_monochrome_mode = false,
        float p_tolerance = 0.0f,
        float p_color_tol = 0.24f,
        float p_search_radius_scale = 0.35f,
        bool p_fill_closed_interior = true,
        bool p_connected_only = true,
        const Dictionary &p_csg_dict = Dictionary());

    // 4d. Five-Stage Aerial 3DGS Sky Cleanup Engine (M09b: Multi-View Onion-Peeling + 3D Spikes + Rooftop Halo + Far Horizon)
    static Dictionary plan_sky_cleanup_rig(
        const Ref<SplatEditSession> &p_session,
        int32_t p_view_count = 12);

    static Dictionary process_sky_cleanup_round(
        const Ref<SplatEditSession> &p_session,
        const Dictionary &p_plan,
        const Array &p_captures,
        int32_t p_round_idx = 0);

    static Dictionary finalize_sky_cleanup_scores(
        const Ref<SplatEditSession> &p_session,
        const Dictionary &p_plan);

    // 5. Smart Measurement & 2.5D Pile Volume Integration (T / Shift+T — 1:1 V1.9 geometry-engine.js)
    static Dictionary compute_pile_volume_25d(
        const Ref<SplatEditSession> &p_session,
        const PackedVector3Array &p_polygon_world,
        int32_t p_base_mode, // 0=fit, 1=lowest, 2=horizontal, 3=three_point
        const PackedVector3Array &p_base_points,
        float p_base_height_offset,
        bool p_noise_filter,
        float p_scale_factor = 1.0f,
        bool p_has_manual_peak = false,
        const Vector3 &p_manual_peak_world = Vector3());

    // 5b. One-Click Smart Edge Snapping (1:1 V1.9 geometry-engine.js smartSnapPolygonToEdges)
    static PackedVector3Array smart_snap_polygon_to_edges(
        const Ref<SplatEditSession> &p_session,
        const PackedVector3Array &p_polygon_world,
        int32_t p_target_vertex_count = 36);

    // 6. Analytical CPU CSG Program Evaluator (for automated 100% GPU-vs-CPU verification)
    static bool evaluate_csg_cpu(
        const PackedInt32Array &p_prim_kinds,
        const PackedFloat32Array &p_inv_mats16,
        const PackedInt32Array &p_ops,
        const Vector3 &p_world_pos);
};

} // namespace godot
