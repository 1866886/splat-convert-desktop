#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/transform3d.hpp>

#include "splat_types.h"
#include "splat_io.h"
#include <memory>
#include <vector>
#include <string>

namespace godot {

struct SceneObjectRecord {
    uint32_t id = 0;
    std::string name;
    bool visible = true;
    bool locked = false;
    int32_t group_id = -1;
    float matrix[16];
    bool is_identity = true;
    mutable float local_min[3] = {0.0f, 0.0f, 0.0f};
    mutable float local_max[3] = {0.0f, 0.0f, 0.0f};
    mutable bool local_bounds_valid = false;
    SceneObjectRecord() { splat::identity_mat4(matrix); }
};

struct SceneObjectGroup {
    int32_t id = 0;
    std::string name;
    bool visible = true;
    bool collapsed = false;
};

struct HistoryDeltaItem {
    uint32_t src_idx;
    uint32_t before_state;
    uint32_t after_state;
};

struct SkyCleanupCache {
    bool valid = false;
    bool is_aerial = true;
    bool used_onnx = false;
    uint32_t point_count = 0;
    std::vector<uint8_t> sky_score;     // 0..255 (Zone 1 multi-layer sky & independent clouds)
    std::vector<uint8_t> spike_score;   // 0..255 (Zone 3 mid/far vertical spikes & giant fog blobs)
    std::vector<uint8_t> halo_score;    // 0..255 (Zone 2 rooftop white cap halo)
    std::vector<uint8_t> horizon_score; // 0..255 (Zone 4 far horizon sky-ground white glue)
    Vector3 core_center = Vector3(0.0f, 0.0f, 0.0f);
    float core_radius = 1.0f;
    float ground_y = 0.0f;
    float bldg_height = 1.0f;
    float core_med_scale = 0.05f;
    Color mean_sky_color = Color(0.62f, 0.76f, 0.90f, 1.0f);
    int32_t views_used = 0;
    int32_t peel_rounds = 0;
    double analyze_ms = 0.0;

    void clear_and_shrink() {
        valid = false;
        is_aerial = true;
        used_onnx = false;
        point_count = 0;
        std::vector<uint8_t>().swap(sky_score);
        std::vector<uint8_t>().swap(spike_score);
        std::vector<uint8_t>().swap(halo_score);
        std::vector<uint8_t>().swap(horizon_score);
        views_used = 0;
        peel_rounds = 0;
        analyze_ms = 0.0;
    }
};

struct SkyVoteStaging {
    bool active = false;
    uint32_t point_count = 0;
    std::vector<float> sky_votes;
    std::vector<float> fg_votes;
    std::vector<uint8_t> border_touch;
    std::vector<uint8_t> peeled_mask;
    Color learned_sky_rgb = Color(0.62f, 0.76f, 0.90f, 1.0f);
    bool sky_rgb_learned = false;
    int32_t total_views = 0;
    int32_t rounds_done = 0;
    bool used_onnx = false;

    void clear_and_shrink() {
        active = false;
        point_count = 0;
        std::vector<float>().swap(sky_votes);
        std::vector<float>().swap(fg_votes);
        std::vector<uint8_t>().swap(border_touch);
        std::vector<uint8_t>().swap(peeled_mask);
        sky_rgb_learned = false;
        total_views = 0;
        rounds_done = 0;
        used_onnx = false;
    }
};

struct HistoryEntry {
    std::string label;
    std::string group_tag;
    uint64_t timestamp_ms = 0;
    std::vector<HistoryDeltaItem> point_deltas;
    // Optional structural state snapshots (lightweight JSON strings for objects/volumes/grade/measure)
    std::string before_meta_json;
    std::string after_meta_json;
    uint32_t before_extra_count = 0;
    uint32_t after_extra_count = 0;
    std::vector<splat::SplatBaseGeom> added_extra_splats;
    std::vector<uint32_t> added_extra_states;
};

// Single-writer non-destructive 3DGS editing session (Godot RefCounted class exposed to GDScript).
// Enforces:
//   - Immutable source asset & stable sourceIndex (0 .. point_count-1)
//   - Zero-copy scene objects/layers via state_obj bitmask
//   - Sparse auto-grouped Undo/Redo history
//   - Full v1-v4 recipe compatibility (zero silent v4->v3 downgrade, idempotent z-up cylinder migration)
//   - 3 safety guards: source-replaced SHA-256 check, GPU-failure CPU-authoritative save, read-only dir guard
class SplatEditSession : public RefCounted {
    GDCLASS(SplatEditSession, RefCounted);

protected:
    static void _bind_methods();

public:
    SplatEditSession();
    ~SplatEditSession() override;

    // Asset Loading (keeps immutable base geometry in shared_ptr for zero-copy GPU upload)
    Dictionary load_asset(const String &p_path, int32_t p_max_sh_degree = 3);
    void clear_session();
    bool has_asset() const;
    int32_t get_point_count() const;
    int32_t get_extra_point_count() const;
    int32_t get_sh_degree() const;
    String get_source_path() const;
    String get_source_sha256() const;
    String get_source_format() const;
    Dictionary get_bounds() const;
    Dictionary compute_exact_world_bounds(const PackedInt32Array &p_obj_ids = PackedInt32Array()) const;
    Dictionary compute_fast_world_bounds(const PackedInt32Array &p_obj_ids = PackedInt32Array()) const;
    Dictionary get_counts() const;

    // Atomic state editing operations (all preserve sourceIndex & push sparse Undo delta)
    int32_t apply_selection_indices(const PackedInt32Array &p_indices, int32_t p_bool_op, const String &p_label = "Select");
    int32_t apply_gpu_delta_buffer(const PackedByteArray &p_delta_bytes, int32_t p_delta_count, const String &p_label = "GPU Select");
    void begin_selection_preview();
    void restore_selection_preview(bool p_keep_active = true);
    int32_t commit_selection_preview(const String &p_label = "Filter Select");
    void cancel_selection_preview();
    bool has_selection_preview() const { return preview_sel_active_; }

    // Non-destructive One-Click Sky Cleanup preview cache & atomic commit (M09b)
    bool has_sky_cleanup_cache() const { return sky_cache_.valid; }
    bool has_sky_cleanup_preview() const { return preview_sky_active_; }
    Dictionary get_sky_cleanup_info() const;
    void begin_sky_cleanup_preview();
    Dictionary update_sky_cleanup_preview(
        float p_sky_strength = 0.55f,
        bool p_spike_enabled = true,
        float p_spike_strength = 0.72f,
        float p_halo_strength = 0.45f,
        float p_horizon_strength = 0.25f,
        bool p_hide_preview = true);
    Dictionary commit_sky_cleanup(bool p_as_selection_only = false, const String &p_label = "一键清理天空");
    void cancel_sky_cleanup(bool p_free_cache = true);
    void clear_sky_cleanup_cache();
    void set_sky_peel_mask(const PackedInt32Array &p_indices);
    void clear_sky_peel_mask();

    int32_t select_all();
    int32_t clear_selection();
    int32_t invert_selection();
    int32_t soft_delete_selected();
    int32_t soft_delete_indices(const PackedInt32Array &p_indices, const String &p_label = "清理离群点");
    int32_t hide_selected();
    int32_t unhide_all();
    int32_t lock_selected(bool p_lock);

    // Zero-copy Scene Graph / Layer Operations
    Array get_objects() const;
    int32_t create_object_from_selection(const String &p_name, bool p_duplicate_mode = false);
    PackedInt32Array duplicate_objects(const PackedInt32Array &p_obj_ids, const String &p_label = "Duplicate Objects");
    bool rename_object(int32_t p_obj_id, const String &p_name);
    bool set_object_visible(int32_t p_obj_id, bool p_visible);
    bool set_objects_visible_batch(const PackedInt32Array &p_obj_ids, const PackedByteArray &p_vis_flags, const String &p_label = "Toggle Visibility");
    bool set_object_locked(int32_t p_obj_id, bool p_locked);
    bool set_object_transform(int32_t p_obj_id, const Transform3D &p_xform, bool p_record_undo = false, const String &p_label = "Transform Object");
    bool set_objects_transforms_batch(const PackedInt32Array &p_obj_ids, const Array &p_xforms, bool p_record_undo = false, const String &p_label = "Transform Objects");
    Transform3D get_object_transform(int32_t p_obj_id) const;
    bool merge_objects(const PackedInt32Array &p_obj_ids, const String &p_merged_name);
    bool delete_object(int32_t p_obj_id);
    bool delete_objects_batch(const PackedInt32Array &p_obj_ids);
    int32_t select_object_points(int32_t p_obj_id, int32_t p_bool_op = 0);
    bool reorder_object(int32_t p_obj_id, int32_t p_target_index);

    // Scene Object Groups
    Array get_object_groups() const;
    int32_t create_object_group(const PackedInt32Array &p_obj_ids, const String &p_name = "物体组");
    bool ungroup_object_group(int32_t p_group_id);
    bool rename_object_group(int32_t p_group_id, const String &p_name);
    bool set_object_group_visible(int32_t p_group_id, bool p_visible);
    bool set_object_group_collapsed(int32_t p_group_id, bool p_collapsed);
    bool delete_object_group(int32_t p_group_id);
    bool move_object_to_group(int32_t p_obj_id, int32_t p_group_id);

    // Extra inpaint splats (L0 / L1 / L2 plane inpaint append; optional non-destructive Scene Object!)
    int32_t append_inpaint_splats(
        const PackedVector3Array &p_positions,
        const PackedColorArray &p_colors,
        const PackedVector3Array &p_scales,
        const PackedFloat32Array &p_quats_xyzw,
        const String &p_label = "Plane Inpaint",
        const String &p_object_name = "");
    int32_t get_last_created_object_id() const { return last_created_obj_id_; }

    // Metadata snapshots (CSG volumes, Camera-Raw grade, measureScale, cameraTrack, groups)
    void set_volumes_json(const String &p_json, bool p_record_undo = false, const String &p_label = "Volumes");
    String get_volumes_json() const;
    void set_color_grade_json(const String &p_json, bool p_record_undo = false, const String &p_label = "Color Grade");
    String get_color_grade_json() const;
    void set_measure_scale_json(const String &p_json, bool p_record_undo = false, const String &p_label = "Scale Calibration");
    String get_measure_scale_json() const;
    void set_measure_state_json(const String &p_json, bool p_record_undo = false, const String &p_label = "Measurement");
    String get_measure_state_json() const;
    void set_camera_track_json(const String &p_json);
    String get_camera_track_json() const;
    String snapshot_meta_json() const;
    bool commit_meta_snapshot(const String &p_before_meta_json, const String &p_label, const String &p_group_tag = "");

    // Auto-grouped Undo / Redo History
    void set_max_history_steps(int32_t p_max_steps);
    int32_t get_max_history_steps() const { return max_history_steps_; }
    bool can_undo() const;
    bool can_redo() const;
    Dictionary undo();
    Dictionary redo();
    Array get_history_list() const;
    int32_t get_history_cursor() const;
    bool jump_to_history(int32_t p_target_cursor);
    void clear_history();

    // Full v1-v4 Non-Destructive Recipe Codec + 3 Safety Guards (M0.4)
    Dictionary inspect_recipe_json(const String &p_json) const;
    Dictionary load_recipe_file(const String &p_recipe_path, bool p_strict_source_check = true);
    Dictionary load_recipe_json(const String &p_json, bool p_strict_source_check = true);
    Dictionary save_recipe_file(const String &p_recipe_path, bool p_allow_force_overwrite = false, const PackedInt32Array &p_export_obj_ids = PackedInt32Array()) const;
    Dictionary encode_recipe_json(bool p_allow_force_overwrite = false, const PackedInt32Array &p_export_obj_ids = PackedInt32Array()) const;

    // Direct Export (lossless streaming PLY / native SPZ; optional object ID filter for per-object/per-group export!)
    Dictionary export_ply(const String &p_out_path, bool p_apply_grade = true, int32_t p_sh_degree = 3, const PackedInt32Array &p_filter_obj_ids = PackedInt32Array()) const;
    Dictionary export_spz(const String &p_out_path, bool p_apply_grade = true, int32_t p_sh_degree = 3, const PackedInt32Array &p_filter_obj_ids = PackedInt32Array()) const;

    // Point Queries & Diagnostics (for tests, alignment, measure, filters)
    Dictionary get_point_info(int32_t p_src_idx) const;
    PackedInt32Array get_deleted_source_indices() const;
    PackedInt32Array get_selected_source_indices() const;
    uint64_t get_state_revision() const { return state_revision_; }
    uint64_t get_asset_revision() const { return asset_revision_; }

    // Internal C++ accessors shared with SplatRDEngine & SplatAlgorithms (zero-copy!)
    std::shared_ptr<const splat::SplatAssetData> asset_ptr() const { return asset_; }
    const std::vector<uint32_t> &state_vec() const { return state_obj_; }
    std::vector<uint32_t> &mutable_state_vec() { return state_obj_; }
    const std::vector<splat::SplatBaseGeom> &extra_splats_vec() const { return extra_splats_; }
    const std::vector<uint32_t> &extra_state_vec() const { return extra_state_obj_; }
    std::vector<uint32_t> &mutable_extra_state_vec() { return extra_state_obj_; }
    const std::vector<SceneObjectRecord> &objects_vec() const { return objects_; }
    SkyCleanupCache &mutable_sky_cache() { return sky_cache_; }
    const SkyCleanupCache &sky_cache() const { return sky_cache_; }
    SkyVoteStaging &mutable_sky_staging() { return sky_staging_; }
    void bump_state_revision() { state_revision_++; local_bounds_dirty_ = true; recompute_counts(); }
    void push_external_deltas(std::vector<HistoryDeltaItem> &&deltas, const std::string &label, const std::string &group_tag = "");

private:
    void ensure_local_bounds_cache() const;
    void recompute_counts();
    void push_history(HistoryEntry &&entry);
    std::string encode_meta_json() const;
    void apply_meta_json(const std::string &json_str);
    bool is_identity_mat(const float m[16]) const;
    uint32_t total_state_count() const { return uint32_t(state_obj_.size() + extra_state_obj_.size()); }
    uint32_t get_state_at(uint32_t idx) const {
        return (idx < state_obj_.size()) ? state_obj_[idx] : extra_state_obj_[idx - state_obj_.size()];
    }
    void set_state_at(uint32_t idx, uint32_t val) {
        if (idx < state_obj_.size()) state_obj_[idx] = val;
        else if (idx - state_obj_.size() < extra_state_obj_.size()) extra_state_obj_[idx - state_obj_.size()] = val;
    }

    std::shared_ptr<splat::SplatAssetData> asset_;
    std::vector<uint32_t> state_obj_;
    std::vector<splat::SplatBaseGeom> extra_splats_;
    std::vector<uint32_t> extra_state_obj_;
    std::vector<SceneObjectRecord> objects_;
    std::vector<SceneObjectGroup> obj_groups_;
    int32_t next_obj_group_id_ = 1;
    int32_t last_created_obj_id_ = 0;
    mutable bool local_bounds_dirty_ = true;
    int32_t max_history_steps_ = 50;

    // Cached O(1) counts
    uint32_t cnt_selected_ = 0;
    uint32_t cnt_deleted_ = 0;
    uint32_t cnt_hidden_ = 0;
    uint32_t cnt_locked_ = 0;

    // Lightweight metadata strings (JSON)
    std::string volumes_json_ = "{\"items\":[],\"groups\":[],\"primitiveCoordSystem\":\"y-up\"}";
    std::string color_grade_json_ = "{}";
    std::string measure_scale_json_ = "{}";
    std::string measure_state_json_ = "";
    std::string camera_track_json_ = "";
    std::string groups_json_ = "[]";

    // Preserved recipe metadata for lossless v4 / unknown-field round-tripping
    int32_t preserved_version_ = 0;
    bool preserved_supported_ = true;
    std::string preserved_coord_system_ = "y-up";
    std::string preserved_original_json_;

    // Sparse Undo/Redo stack
    std::vector<HistoryEntry> history_;
    int32_t history_cursor_ = 0;

    // Zero-churn 1-bit-per-splat selection preview snapshot (4.36 MB for 35M splats!)
    std::vector<uint64_t> preview_sel_bits_;
    uint32_t preview_sel_n_ = 0;
    bool preview_sel_active_ = false;

    // Non-destructive Aerial Sky Cleanup cache (4 B/splat while active; freed to 0 B on Apply/Cancel!)
    SkyCleanupCache sky_cache_;
    SkyVoteStaging sky_staging_;
    std::vector<uint64_t> preview_sky_hidden_bits_;
    std::vector<uint64_t> preview_sky_sel_bits_;
    uint32_t preview_sky_n_ = 0;
    bool preview_sky_active_ = false;
    bool sky_peel_active_ = false;
    float sky_last_sky_str_ = 0.55f;
    bool sky_last_spike_on_ = true;
    float sky_last_spike_str_ = 0.72f;
    float sky_last_halo_str_ = 0.45f;
    float sky_last_horizon_str_ = 0.25f;
    bool sky_last_hide_mode_ = true;

    uint64_t asset_revision_ = 0;
    uint64_t state_revision_ = 0;
};

} // namespace godot
