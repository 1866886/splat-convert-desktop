#include "splat_session.h"
#include "splat_threading.h"

#include <godot_cpp/classes/json.hpp>
#include <godot_cpp/classes/file_access.hpp>
#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/resource_loader.hpp>
#include <godot_cpp/classes/texture2d.hpp>
#include <godot_cpp/classes/time.hpp>
#include <godot_cpp/classes/dir_access.hpp>
#include <godot_cpp/classes/marshalls.hpp>
#include <godot_cpp/core/class_db.hpp>

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <thread>
#include <unordered_set>

#if defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#endif

using namespace godot;

namespace {

constexpr int32_t kMaxHistorySteps = 80;
constexpr uint64_t kAutoGroupWindowMs = 1500;

Transform3D mat16_to_transform3d(const float m[16]) {
    Basis b;
    b.set_column(0, Vector3(m[0], m[1], m[2]));
    b.set_column(1, Vector3(m[4], m[5], m[6]));
    b.set_column(2, Vector3(m[8], m[9], m[10]));
    Vector3 origin(m[12], m[13], m[14]);
    return Transform3D(b, origin);
}

void transform3d_to_mat16(const Transform3D &xf, float m[16]) {
    Vector3 c0 = xf.basis.get_column(0);
    Vector3 c1 = xf.basis.get_column(1);
    Vector3 c2 = xf.basis.get_column(2);
    Vector3 o = xf.origin;
    m[0] = c0.x; m[1] = c0.y; m[2] = c0.z; m[3] = 0.0f;
    m[4] = c1.x; m[5] = c1.y; m[6] = c1.z; m[7] = 0.0f;
    m[8] = c2.x; m[9] = c2.y; m[10] = c2.z; m[11] = 0.0f;
    m[12] = o.x; m[13] = o.y; m[14] = o.z; m[15] = 1.0f;
}

Array mat16_to_array(const float m[16]) {
    Array a;
    a.resize(16);
    for (int i = 0; i < 16; ++i) a[i] = double(m[i]);
    return a;
}

bool array_to_mat16(const Array &a, float m[16]) {
    if (a.size() != 16) return false;
    for (int i = 0; i < 16; ++i) m[i] = float(double(a[i]));
    return true;
}

// Exact pure-TRS zero-shear legacy z-up cylinder migration (matches V1.9 recipe-codec.mjs bit-for-bit!)
void migrate_zup_cylinder_trs(Dictionary &item) {
    auto read3 = [](const Variant &v, double def) -> std::array<double, 3> {
        if (v.get_type() == Variant::ARRAY) {
            Array a = v;
            if (a.size() >= 3) return {double(a[0]), double(a[1]), double(a[2])};
        }
        return {def, def, def};
    };
    auto rot = read3(item.get("rotation", item.get("rot", Array())), 0.0);
    auto sc = read3(item.get("scale", Array()), 1.0);
    double c1 = std::cos(rot[0] * 0.5), s1 = std::sin(rot[0] * 0.5);
    double c2 = std::cos(rot[1] * 0.5), s2 = std::sin(rot[1] * 0.5);
    double c3 = std::cos(rot[2] * 0.5), s3 = std::sin(rot[2] * 0.5);
    double qx = s1*c2*c3 + c1*s2*s3;
    double qy = c1*s2*c3 - s1*c2*s3;
    double qz = c1*c2*s3 + s1*s2*c3;
    double qw = c1*c2*c3 - s1*s2*s3;
    // Multiply by Rx(+90 deg) = (SQRT1_2, 0, 0, SQRT1_2)
    constexpr double kS = 0.7071067811865475244;
    double nx = qw*kS + qx*kS;
    double ny = qy*kS + qz*kS;
    double nz = qz*kS - qy*kS;
    double nw = qw*kS - qx*kS;
    double l = std::sqrt(nx*nx + ny*ny + nz*nz + nw*nw);
    if (l > 1e-12) { nx /= l; ny /= l; nz /= l; nw /= l; }

    double x2 = nx+nx, y2 = ny+ny, z2 = nz+nz;
    double xx = nx*x2, xy = nx*y2, xz = nx*z2;
    double yy = ny*y2, yz = ny*z2, zz = nz*z2;
    double wx = nw*x2, wy = nw*y2, wz = nw*z2;
    double m11 = 1.0 - (yy + zz), m12 = xy - wz, m13 = xz + wy;
    double m22 = 1.0 - (xx + zz), m23 = yz - wx;
    double m32 = yz + wx, m33 = 1.0 - (xx + yy);
    double cl = std::clamp(m13, -1.0, 1.0);
    double ry = std::asin(cl);
    double rx = (std::fabs(cl) < 0.9999999) ? std::atan2(-m23, m33) : std::atan2(m32, m22);
    double rz = (std::fabs(cl) < 0.9999999) ? std::atan2(-m12, m11) : 0.0;

    Array new_rot; new_rot.push_back(rx); new_rot.push_back(ry); new_rot.push_back(rz);
    Array new_sc; new_sc.push_back(sc[0]); new_sc.push_back(sc[2]); new_sc.push_back(sc[1]);
    item["rotation"] = new_rot;
    item["scale"] = new_sc;
    item["primitiveCoordSystem"] = "y-up";
}

Array encode_flag_ranges(const std::vector<uint32_t> &state, uint32_t flag_bit, int32_t filter_obj_id = -1) {
    Array ranges;
    const uint32_t n = uint32_t(state.size());
    uint32_t i = 0;
    while (i < n) {
        bool match = ((state[i] & flag_bit) != 0u) &&
                     (filter_obj_id < 0 || int32_t((state[i] >> 8u) & 0xFFFFu) == filter_obj_id);
        if (!match) { ++i; continue; }
        uint32_t start = i;
        while (i < n) {
            bool m = ((state[i] & flag_bit) != 0u) &&
                     (filter_obj_id < 0 || int32_t((state[i] >> 8u) & 0xFFFFu) == filter_obj_id);
            if (!m) break;
            ++i;
        }
        Array pair;
        pair.push_back(int64_t(start));
        pair.push_back(int64_t(i - start));
        ranges.push_back(pair);
    }
    return ranges;
}

Array encode_bool_rle(const std::vector<uint32_t> &state, uint32_t flag_bit) {
    Array out;
    bool cur = false;
    uint32_t run = 0;
    for (uint32_t st : state) {
        bool bit = (st & flag_bit) != 0u;
        if (bit == cur) {
            run++;
        } else {
            out.push_back(int64_t(run));
            cur = bit;
            run = 1;
        }
    }
    if (run > 0) out.push_back(int64_t(run));
    return out;
}

bool atomic_write_utf8_text(const String &path, const String &content, String &out_err) {
    String tmp = path + String(".splat_tmp");
    Ref<FileAccess> fa = FileAccess::open(tmp, FileAccess::WRITE);
    if (fa.is_null()) {
        out_err = "WRITABLE_CHECK_FAILED: Directory or file is read-only: " + path;
        return false;
    }
    PackedByteArray bytes = content.to_utf8_buffer();
    fa->store_buffer(bytes);
    fa->flush();
    Error err = fa->get_error();
    fa->close();
    if (err != OK) {
        DirAccess::remove_absolute(tmp);
        out_err = "WRITE_ERROR: Failed writing temporary recipe file: " + tmp;
        return false;
    }
#if defined(_WIN32)
    auto to_w = [](const String &s) -> std::wstring {
        CharString cs = s.utf8();
        int n = MultiByteToWideChar(CP_UTF8, 0, cs.get_data(), -1, nullptr, 0);
        std::wstring w(size_t(std::max(0, n)), L'\0');
        if (n > 0) MultiByteToWideChar(CP_UTF8, 0, cs.get_data(), -1, &w[0], n);
        return w;
    };
    if (!MoveFileExW(to_w(tmp).c_str(), to_w(path).c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
        DirAccess::remove_absolute(tmp);
        out_err = "ATOMIC_RENAME_FAILED: Target recipe path is locked or read-only: " + path;
        return false;
    }
#else
    if (DirAccess::rename_absolute(tmp, path) != OK) {
        DirAccess::remove_absolute(tmp);
        out_err = "ATOMIC_RENAME_FAILED: " + path;
        return false;
    }
#endif
    return true;
}

void extract_rot_quat_scale_mat16(const float m[16], float &ow, float &ox, float &oy, float &oz, float &sx, float &sy, float &sz) {
    sx = std::max(1e-6f, std::sqrt(m[0]*m[0] + m[1]*m[1] + m[2]*m[2]));
    sy = std::max(1e-6f, std::sqrt(m[4]*m[4] + m[5]*m[5] + m[6]*m[6]));
    sz = std::max(1e-6f, std::sqrt(m[8]*m[8] + m[9]*m[9] + m[10]*m[10]));
    float r00 = m[0]/sx, r10 = m[1]/sx, r20 = m[2]/sx;
    float r01 = m[4]/sy, r11 = m[5]/sy, r21 = m[6]/sy;
    float r02 = m[8]/sz, r12 = m[9]/sz, r22 = m[10]/sz;
    float tr = r00 + r11 + r22;
    if (tr > 0.0f) {
        float s = std::sqrt(tr + 1.0f) * 2.0f;
        ow = 0.25f * s; ox = (r21 - r12) / s; oy = (r02 - r20) / s; oz = (r10 - r01) / s;
    } else if (r00 > r11 && r00 > r22) {
        float s = std::sqrt(1.0f + r00 - r11 - r22) * 2.0f;
        ow = (r21 - r12) / s; ox = 0.25f * s; oy = (r01 + r10) / s; oz = (r02 + r20) / s;
    } else if (r11 > r22) {
        float s = std::sqrt(1.0f + r11 - r00 - r22) * 2.0f;
        ow = (r02 - r20) / s; ox = (r01 + r10) / s; oy = 0.25f * s; oz = (r12 + r21) / s;
    } else {
        float s = std::sqrt(1.0f + r22 - r00 - r11) * 2.0f;
        ow = (r10 - r01) / s; ox = (r02 + r20) / s; oy = (r12 + r21) / s; oz = 0.25f * s;
    }
    float l = std::sqrt(ow*ow + ox*ox + oy*oy + oz*oz);
    if (l > 1e-8f) { ow /= l; ox /= l; oy /= l; oz /= l; }
}

splat::SplatBaseGeom bake_mat16_into_splat(const splat::SplatBaseGeom &g, const float m[16]) {
    splat::SplatBaseGeom out = g;
    float px = g.px, py = g.py, pz = g.pz;
    out.px = m[0]*px + m[4]*py + m[8]*pz  + m[12];
    out.py = m[1]*px + m[5]*py + m[9]*pz  + m[13];
    out.pz = m[2]*px + m[6]*py + m[10]*pz + m[14];

    float lsx = splat::half_to_float(uint16_t(g.scale_xy_f16 & 0xFFFFu));
    float lsy = splat::half_to_float(uint16_t(g.scale_xy_f16 >> 16));
    float lsz = splat::half_to_float(uint16_t(g.scale_z_qw_f16 & 0xFFFFu));
    float qw  = splat::half_to_float(uint16_t(g.scale_z_qw_f16 >> 16));
    float qx  = splat::half_to_float(uint16_t(g.quat_xy_f16 & 0xFFFFu));
    float qy  = splat::half_to_float(uint16_t(g.quat_xy_f16 >> 16));
    float qz  = splat::half_to_float(uint16_t(g.quat_z_shlabel & 0xFFFFu));

    float mw, mx, my, mz, msx, msy, msz;
    extract_rot_quat_scale_mat16(m, mw, mx, my, mz, msx, msy, msz);
    float nw = mw*qw - mx*qx - my*qy - mz*qz;
    float nx = mw*qx + mx*qw + my*qz - mz*qy;
    float ny = mw*qy - mx*qz + my*qw + mz*qx;
    float nz = mw*qz + mx*qy - my*qx + mz*qw;
    float ql = std::sqrt(nw*nw + nx*nx + ny*ny + nz*nz);
    if (ql > 1e-8f) { nw /= ql; nx /= ql; ny /= ql; nz /= ql; }
    lsx += std::log(msx);
    lsy += std::log(msy);
    lsz += std::log(msz);
    out.scale_xy_f16   = splat::pack_half2f(lsx, lsy);
    out.scale_z_qw_f16 = splat::pack_half2f(lsz, nw);
    out.quat_xy_f16    = splat::pack_half2f(nx, ny);
    out.quat_z_shlabel = splat::pack_half2(splat::float_to_half(nz), 0u);
    return out;
}

} // anonymous namespace

void SplatEditSession::_bind_methods() {
    ClassDB::bind_method(D_METHOD("load_asset", "path", "max_sh_degree"), &SplatEditSession::load_asset, DEFVAL(3));
    ClassDB::bind_method(D_METHOD("clear_session"), &SplatEditSession::clear_session);
    ClassDB::bind_method(D_METHOD("has_asset"), &SplatEditSession::has_asset);
    ClassDB::bind_method(D_METHOD("get_point_count"), &SplatEditSession::get_point_count);
    ClassDB::bind_method(D_METHOD("get_extra_point_count"), &SplatEditSession::get_extra_point_count);
    ClassDB::bind_method(D_METHOD("get_sh_degree"), &SplatEditSession::get_sh_degree);
    ClassDB::bind_method(D_METHOD("get_source_path"), &SplatEditSession::get_source_path);
    ClassDB::bind_method(D_METHOD("get_source_sha256"), &SplatEditSession::get_source_sha256);
    ClassDB::bind_method(D_METHOD("get_source_format"), &SplatEditSession::get_source_format);
    ClassDB::bind_method(D_METHOD("get_bounds"), &SplatEditSession::get_bounds);
    ClassDB::bind_method(D_METHOD("compute_exact_world_bounds", "obj_ids"), &SplatEditSession::compute_exact_world_bounds, DEFVAL(PackedInt32Array()));
    ClassDB::bind_method(D_METHOD("compute_fast_world_bounds", "obj_ids"), &SplatEditSession::compute_fast_world_bounds, DEFVAL(PackedInt32Array()));
    ClassDB::bind_method(D_METHOD("get_counts"), &SplatEditSession::get_counts);

    ClassDB::bind_method(D_METHOD("apply_selection_indices", "indices", "bool_op", "label"), &SplatEditSession::apply_selection_indices, DEFVAL("Select"));
    ClassDB::bind_method(D_METHOD("apply_gpu_delta_buffer", "delta_bytes", "delta_count", "label"), &SplatEditSession::apply_gpu_delta_buffer, DEFVAL("GPU Select"));
    ClassDB::bind_method(D_METHOD("begin_selection_preview"), &SplatEditSession::begin_selection_preview);
    ClassDB::bind_method(D_METHOD("restore_selection_preview", "keep_active"), &SplatEditSession::restore_selection_preview, DEFVAL(true));
    ClassDB::bind_method(D_METHOD("commit_selection_preview", "label"), &SplatEditSession::commit_selection_preview, DEFVAL("Filter Select"));
    ClassDB::bind_method(D_METHOD("cancel_selection_preview"), &SplatEditSession::cancel_selection_preview);
    ClassDB::bind_method(D_METHOD("has_selection_preview"), &SplatEditSession::has_selection_preview);

    ClassDB::bind_method(D_METHOD("has_sky_cleanup_cache"), &SplatEditSession::has_sky_cleanup_cache);
    ClassDB::bind_method(D_METHOD("has_sky_cleanup_preview"), &SplatEditSession::has_sky_cleanup_preview);
    ClassDB::bind_method(D_METHOD("get_sky_cleanup_info"), &SplatEditSession::get_sky_cleanup_info);
    ClassDB::bind_method(D_METHOD("begin_sky_cleanup_preview"), &SplatEditSession::begin_sky_cleanup_preview);
    ClassDB::bind_method(
        D_METHOD("update_sky_cleanup_preview", "sky_strength", "spike_enabled", "spike_strength", "halo_strength", "horizon_strength", "hide_preview"),
        &SplatEditSession::update_sky_cleanup_preview,
        DEFVAL(0.55f), DEFVAL(true), DEFVAL(0.72f), DEFVAL(0.45f), DEFVAL(0.25f), DEFVAL(true));
    ClassDB::bind_method(D_METHOD("commit_sky_cleanup", "as_selection_only", "label"), &SplatEditSession::commit_sky_cleanup, DEFVAL(false), DEFVAL("一键清理天空"));
    ClassDB::bind_method(D_METHOD("cancel_sky_cleanup", "free_cache"), &SplatEditSession::cancel_sky_cleanup, DEFVAL(true));
    ClassDB::bind_method(D_METHOD("clear_sky_cleanup_cache"), &SplatEditSession::clear_sky_cleanup_cache);
    ClassDB::bind_method(D_METHOD("set_sky_peel_mask", "indices"), &SplatEditSession::set_sky_peel_mask);
    ClassDB::bind_method(D_METHOD("clear_sky_peel_mask"), &SplatEditSession::clear_sky_peel_mask);

    ClassDB::bind_method(D_METHOD("select_all"), &SplatEditSession::select_all);
    ClassDB::bind_method(D_METHOD("clear_selection"), &SplatEditSession::clear_selection);
    ClassDB::bind_method(D_METHOD("invert_selection"), &SplatEditSession::invert_selection);
    ClassDB::bind_method(D_METHOD("soft_delete_selected"), &SplatEditSession::soft_delete_selected);
    ClassDB::bind_method(D_METHOD("soft_delete_indices", "indices", "label"), &SplatEditSession::soft_delete_indices, DEFVAL("清理离群点"));
    ClassDB::bind_method(D_METHOD("hide_selected"), &SplatEditSession::hide_selected);
    ClassDB::bind_method(D_METHOD("unhide_all"), &SplatEditSession::unhide_all);
    ClassDB::bind_method(D_METHOD("lock_selected", "lock"), &SplatEditSession::lock_selected);

    ClassDB::bind_method(D_METHOD("get_objects"), &SplatEditSession::get_objects);
    ClassDB::bind_method(D_METHOD("create_object_from_selection", "name", "duplicate_mode"), &SplatEditSession::create_object_from_selection, DEFVAL(false));
    ClassDB::bind_method(D_METHOD("duplicate_objects", "obj_ids", "label"), &SplatEditSession::duplicate_objects, DEFVAL("Duplicate Objects"));
    ClassDB::bind_method(D_METHOD("rename_object", "obj_id", "name"), &SplatEditSession::rename_object);
    ClassDB::bind_method(D_METHOD("set_object_visible", "obj_id", "visible"), &SplatEditSession::set_object_visible);
    ClassDB::bind_method(D_METHOD("set_objects_visible_batch", "obj_ids", "vis_flags", "label"), &SplatEditSession::set_objects_visible_batch, DEFVAL("Toggle Visibility"));
    ClassDB::bind_method(D_METHOD("set_object_locked", "obj_id", "locked"), &SplatEditSession::set_object_locked);
    ClassDB::bind_method(D_METHOD("set_object_transform", "obj_id", "xform", "record_undo", "label"), &SplatEditSession::set_object_transform, DEFVAL(false), DEFVAL("Transform Object"));
    ClassDB::bind_method(D_METHOD("set_objects_transforms_batch", "obj_ids", "xforms", "record_undo", "label"), &SplatEditSession::set_objects_transforms_batch, DEFVAL(false), DEFVAL("Transform Objects"));
    ClassDB::bind_method(D_METHOD("get_object_transform", "obj_id"), &SplatEditSession::get_object_transform);
    ClassDB::bind_method(D_METHOD("merge_objects", "obj_ids", "merged_name"), &SplatEditSession::merge_objects);
    ClassDB::bind_method(D_METHOD("delete_object", "obj_id"), &SplatEditSession::delete_object);
    ClassDB::bind_method(D_METHOD("delete_objects_batch", "obj_ids"), &SplatEditSession::delete_objects_batch);
    ClassDB::bind_method(D_METHOD("select_object_points", "obj_id", "bool_op"), &SplatEditSession::select_object_points, DEFVAL(0));
    ClassDB::bind_method(D_METHOD("reorder_object", "obj_id", "target_index"), &SplatEditSession::reorder_object);

    ClassDB::bind_method(D_METHOD("get_object_groups"), &SplatEditSession::get_object_groups);
    ClassDB::bind_method(D_METHOD("create_object_group", "obj_ids", "name"), &SplatEditSession::create_object_group, DEFVAL("物体组"));
    ClassDB::bind_method(D_METHOD("ungroup_object_group", "group_id"), &SplatEditSession::ungroup_object_group);
    ClassDB::bind_method(D_METHOD("rename_object_group", "group_id", "name"), &SplatEditSession::rename_object_group);
    ClassDB::bind_method(D_METHOD("set_object_group_visible", "group_id", "visible"), &SplatEditSession::set_object_group_visible);
    ClassDB::bind_method(D_METHOD("set_object_group_collapsed", "group_id", "collapsed"), &SplatEditSession::set_object_group_collapsed);
    ClassDB::bind_method(D_METHOD("delete_object_group", "group_id"), &SplatEditSession::delete_object_group);
    ClassDB::bind_method(D_METHOD("move_object_to_group", "obj_id", "group_id"), &SplatEditSession::move_object_to_group);

    ClassDB::bind_method(D_METHOD("append_inpaint_splats", "positions", "colors", "scales", "quats_xyzw", "label", "object_name"), &SplatEditSession::append_inpaint_splats, DEFVAL("Plane Inpaint"), DEFVAL(""));
    ClassDB::bind_method(D_METHOD("get_last_created_object_id"), &SplatEditSession::get_last_created_object_id);
    ClassDB::bind_method(D_METHOD("set_volumes_json", "json", "record_undo", "label"), &SplatEditSession::set_volumes_json, DEFVAL(false), DEFVAL("Volumes"));
    ClassDB::bind_method(D_METHOD("get_volumes_json"), &SplatEditSession::get_volumes_json);
    ClassDB::bind_method(D_METHOD("set_color_grade_json", "json", "record_undo", "label"), &SplatEditSession::set_color_grade_json, DEFVAL(false), DEFVAL("Color Grade"));
    ClassDB::bind_method(D_METHOD("get_color_grade_json"), &SplatEditSession::get_color_grade_json);
    ClassDB::bind_method(D_METHOD("set_measure_scale_json", "json", "record_undo", "label"), &SplatEditSession::set_measure_scale_json, DEFVAL(false), DEFVAL("Scale Calibration"));
    ClassDB::bind_method(D_METHOD("get_measure_scale_json"), &SplatEditSession::get_measure_scale_json);
    ClassDB::bind_method(D_METHOD("set_measure_state_json", "json", "record_undo", "label"), &SplatEditSession::set_measure_state_json, DEFVAL(false), DEFVAL("Measurement"));
    ClassDB::bind_method(D_METHOD("get_measure_state_json"), &SplatEditSession::get_measure_state_json);
    ClassDB::bind_method(D_METHOD("set_camera_track_json", "json"), &SplatEditSession::set_camera_track_json);
    ClassDB::bind_method(D_METHOD("get_camera_track_json"), &SplatEditSession::get_camera_track_json);
    ClassDB::bind_method(D_METHOD("snapshot_meta_json"), &SplatEditSession::snapshot_meta_json);
    ClassDB::bind_method(D_METHOD("commit_meta_snapshot", "before_meta_json", "label", "group_tag"), &SplatEditSession::commit_meta_snapshot, DEFVAL(""));

    ClassDB::bind_method(D_METHOD("set_max_history_steps", "max_steps"), &SplatEditSession::set_max_history_steps);
    ClassDB::bind_method(D_METHOD("get_max_history_steps"), &SplatEditSession::get_max_history_steps);
    ClassDB::bind_method(D_METHOD("can_undo"), &SplatEditSession::can_undo);
    ClassDB::bind_method(D_METHOD("can_redo"), &SplatEditSession::can_redo);
    ClassDB::bind_method(D_METHOD("undo"), &SplatEditSession::undo);
    ClassDB::bind_method(D_METHOD("redo"), &SplatEditSession::redo);
    ClassDB::bind_method(D_METHOD("get_history_list"), &SplatEditSession::get_history_list);
    ClassDB::bind_method(D_METHOD("get_history_cursor"), &SplatEditSession::get_history_cursor);
    ClassDB::bind_method(D_METHOD("jump_to_history", "target_cursor"), &SplatEditSession::jump_to_history);
    ClassDB::bind_method(D_METHOD("clear_history"), &SplatEditSession::clear_history);

    ClassDB::bind_method(D_METHOD("inspect_recipe_json", "json"), &SplatEditSession::inspect_recipe_json);
    ClassDB::bind_method(D_METHOD("load_recipe_file", "recipe_path", "strict_source_check"), &SplatEditSession::load_recipe_file, DEFVAL(true));
    ClassDB::bind_method(D_METHOD("load_recipe_json", "json", "strict_source_check"), &SplatEditSession::load_recipe_json, DEFVAL(true));
    ClassDB::bind_method(D_METHOD("save_recipe_file", "recipe_path", "allow_force_overwrite", "export_obj_ids"), &SplatEditSession::save_recipe_file, DEFVAL(false), DEFVAL(PackedInt32Array()));
    ClassDB::bind_method(D_METHOD("encode_recipe_json", "allow_force_overwrite", "export_obj_ids"), &SplatEditSession::encode_recipe_json, DEFVAL(false), DEFVAL(PackedInt32Array()));

    ClassDB::bind_method(D_METHOD("export_ply", "out_path", "apply_grade", "sh_degree", "filter_obj_ids"), &SplatEditSession::export_ply, DEFVAL(true), DEFVAL(3), DEFVAL(PackedInt32Array()));
    ClassDB::bind_method(D_METHOD("export_spz", "out_path", "apply_grade", "sh_degree", "filter_obj_ids"), &SplatEditSession::export_spz, DEFVAL(true), DEFVAL(3), DEFVAL(PackedInt32Array()));

    ClassDB::bind_method(D_METHOD("get_point_info", "src_idx"), &SplatEditSession::get_point_info);
    ClassDB::bind_method(D_METHOD("get_deleted_source_indices"), &SplatEditSession::get_deleted_source_indices);
    ClassDB::bind_method(D_METHOD("get_selected_source_indices"), &SplatEditSession::get_selected_source_indices);
}

SplatEditSession::SplatEditSession() = default;
SplatEditSession::~SplatEditSession() = default;

bool SplatEditSession::is_identity_mat(const float m[16]) const {
    static constexpr float id[16] = {1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1};
    for (int i = 0; i < 16; ++i) if (std::fabs(m[i] - id[i]) > 1e-6f) return false;
    return true;
}

Dictionary SplatEditSession::load_asset(const String &p_path, int32_t p_max_sh_degree) {
    Dictionary res;
    auto loaded = std::make_shared<splat::SplatAssetData>();
    std::string err;
    uint64_t t0 = Time::get_singleton()->get_ticks_usec();
    bool ok = splat::load_splat_asset(p_path.utf8().get_data(), uint32_t(std::clamp(p_max_sh_degree, 0, 3)), *loaded, err);
    double load_ms = double(Time::get_singleton()->get_ticks_usec() - t0) / 1000.0;

    if (!ok) {
        res["ok"] = false;
        res["error"] = String::utf8(err.c_str());
        return res;
    }

    asset_ = loaded;
    state_obj_.assign(asset_->point_count, 0u);
    extra_splats_.clear();
    extra_state_obj_.clear();
    last_created_obj_id_ = 0;
    objects_.clear();
    obj_groups_.clear();
    next_obj_group_id_ = 1;
    local_bounds_dirty_ = true;
    SceneObjectRecord main_obj;
    main_obj.id = 0;
    main_obj.name = "Main Cloud";
    main_obj.visible = true;
    objects_.push_back(main_obj);

    history_.clear();
    history_cursor_ = 0;
    clear_sky_cleanup_cache();
    preserved_version_ = 0;
    preserved_supported_ = true;
    preserved_coord_system_ = "y-up";
    preserved_original_json_.clear();
    volumes_json_ = "{\"items\":[],\"groups\":[],\"primitiveCoordSystem\":\"y-up\"}";
    color_grade_json_ = "{}";
    measure_scale_json_ = "{\"factor\":1.0,\"unit\":\"m\",\"calibrated\":false}";
    measure_state_json_.clear();
    camera_track_json_.clear();
    groups_json_ = "[]";

    recompute_counts();
    asset_revision_++;
    state_revision_++;

    res["ok"] = true;
    res["point_count"] = int64_t(asset_->point_count);
    res["sh_degree"] = int32_t(asset_->sh_degree);
    res["sh_mode"] = int32_t(asset_->sh_mode);
    res["format"] = String::utf8(asset_->format.c_str());
    res["sha256"] = String::utf8(asset_->sha256.c_str());
    res["load_ms"] = load_ms;
    res["bounds"] = get_bounds();
    return res;
}

void SplatEditSession::clear_session() {
    asset_.reset();
    state_obj_.clear();
    extra_splats_.clear();
    extra_state_obj_.clear();
    last_created_obj_id_ = 0;
    objects_.clear();
    obj_groups_.clear();
    next_obj_group_id_ = 1;
    local_bounds_dirty_ = true;
    history_.clear();
    history_cursor_ = 0;
    preview_sel_bits_.clear();
    preview_sel_n_ = 0;
    preview_sel_active_ = false;
    clear_sky_cleanup_cache();
    cnt_selected_ = cnt_deleted_ = cnt_hidden_ = cnt_locked_ = 0;
    asset_revision_++;
    state_revision_++;
}

bool SplatEditSession::has_asset() const { return asset_ && asset_->point_count > 0; }
int32_t SplatEditSession::get_point_count() const { return asset_ ? int32_t(asset_->point_count) : 0; }
int32_t SplatEditSession::get_extra_point_count() const { return int32_t(extra_splats_.size()); }
int32_t SplatEditSession::get_sh_degree() const { return asset_ ? int32_t(asset_->sh_degree) : 0; }
String SplatEditSession::get_source_path() const { return asset_ ? String::utf8(asset_->source_path.c_str()) : ""; }
String SplatEditSession::get_source_sha256() const { return asset_ ? String::utf8(asset_->sha256.c_str()) : ""; }
String SplatEditSession::get_source_format() const { return asset_ ? String::utf8(asset_->format.c_str()) : ""; }

Dictionary SplatEditSession::get_bounds() const {
    Dictionary d;
    if (!asset_) {
        d["min"] = Vector3(); d["max"] = Vector3(); d["center"] = Vector3(); d["span"] = 1.0;
        d["raw_min"] = Vector3(); d["raw_max"] = Vector3(); d["raw_span"] = 1.0;
        return d;
    }
    Vector3 cmn(asset_->core_bounds_min[0], asset_->core_bounds_min[1], asset_->core_bounds_min[2]);
    Vector3 cmx(asset_->core_bounds_max[0], asset_->core_bounds_max[1], asset_->core_bounds_max[2]);
    Vector3 rmn(asset_->bounds_min[0], asset_->bounds_min[1], asset_->bounds_min[2]);
    Vector3 rmx(asset_->bounds_max[0], asset_->bounds_max[1], asset_->bounds_max[2]);
    d["min"] = cmn;
    d["max"] = cmx;
    d["center"] = (cmn + cmx) * 0.5f;
    d["span"] = std::max(0.01f, cmn.distance_to(cmx));
    d["raw_min"] = rmn;
    d["raw_max"] = rmx;
    d["raw_span"] = std::max(0.01f, rmn.distance_to(rmx));
    return d;
}

Dictionary SplatEditSession::compute_exact_world_bounds(const PackedInt32Array &p_obj_ids) const {
    Dictionary d;
    d["valid"] = false;
    d["min"] = Vector3();
    d["max"] = Vector3();
    d["center"] = Vector3();
    d["span"] = 0.0;
    d["count"] = int64_t(0);
    if (!asset_ && extra_splats_.empty()) return d;

    const bool filter_active = p_obj_ids.size() > 0;
    std::unordered_set<uint32_t> filter_set;
    if (filter_active) {
        filter_set.reserve(size_t(p_obj_ids.size()));
        for (int64_t i = 0; i < p_obj_ids.size(); ++i) {
            if (p_obj_ids[i] >= 0) filter_set.insert(uint32_t(p_obj_ids[i]));
        }
    }

    const SceneObjectRecord *obj_lut[splat::kMaxObjects];
    std::memset(obj_lut, 0, sizeof(obj_lut));
    bool any_obj = false;
    for (const auto &o : objects_) {
        if (!o.visible) continue;
        if (filter_active && filter_set.find(o.id) == filter_set.end()) continue;
        if (o.id < splat::kMaxObjects) {
            obj_lut[o.id] = &o;
            any_obj = true;
        }
    }
    if (!any_obj) return d;

    double min_x = 1e30, min_y = 1e30, min_z = 1e30;
    double max_x = -1e30, max_y = -1e30, max_z = -1e30;
    int64_t count = 0;
    const uint32_t skip_mask = splat::FLAG_DELETED | splat::FLAG_HIDDEN;

    auto accum_pt = [&](const splat::SplatBaseGeom &g, uint32_t st) {
        if (st & skip_mask) return;
        const uint32_t oid = (st >> 8u) & 0xFFFFu;
        if (oid >= splat::kMaxObjects) return;
        const SceneObjectRecord *rec = obj_lut[oid];
        if (!rec) return;
        const double lx = double(g.px);
        const double ly = double(g.py);
        const double lz = double(g.pz);
        if (!std::isfinite(lx) || !std::isfinite(ly) || !std::isfinite(lz)) return;
        double wx, wy, wz;
        if (rec->is_identity) {
            wx = lx; wy = ly; wz = lz;
        } else {
            const float *m = rec->matrix;
            wx = double(m[0]) * lx + double(m[4]) * ly + double(m[8])  * lz + double(m[12]);
            wy = double(m[1]) * lx + double(m[5]) * ly + double(m[9])  * lz + double(m[13]);
            wz = double(m[2]) * lx + double(m[6]) * ly + double(m[10]) * lz + double(m[14]);
            if (!std::isfinite(wx) || !std::isfinite(wy) || !std::isfinite(wz)) return;
        }
        if (wx < min_x) min_x = wx;
        if (wy < min_y) min_y = wy;
        if (wz < min_z) min_z = wz;
        if (wx > max_x) max_x = wx;
        if (wy > max_y) max_y = wy;
        if (wz > max_z) max_z = wz;
        count++;
    };

    if (asset_) {
        const size_t n = std::min(asset_->geom.size(), state_obj_.size());
        const splat::SplatBaseGeom *gp = asset_->geom.data();
        const uint32_t *sp = state_obj_.data();
        for (size_t i = 0; i < n; ++i) {
            accum_pt(gp[i], sp[i]);
        }
    }
    const size_t en = std::min(extra_splats_.size(), extra_state_obj_.size());
    for (size_t i = 0; i < en; ++i) {
        accum_pt(extra_splats_[i], extra_state_obj_[i]);
    }

    if (count > 0) {
        Vector3 vmn{static_cast<float>(min_x), static_cast<float>(min_y), static_cast<float>(min_z)};
        Vector3 vmx{static_cast<float>(max_x), static_cast<float>(max_y), static_cast<float>(max_z)};
        d["valid"] = true;
        d["min"] = vmn;
        d["max"] = vmx;
        d["center"] = (vmn + vmx) * 0.5f;
        d["span"] = std::max(0.01f, vmn.distance_to(vmx));
        d["count"] = count;
    }
    return d;
}

void SplatEditSession::ensure_local_bounds_cache() const {
    if (!local_bounds_dirty_) return;
    const SceneObjectRecord *obj_lut[splat::kMaxObjects];
    std::memset(obj_lut, 0, sizeof(obj_lut));
    double mn[splat::kMaxObjects][3];
    double mx[splat::kMaxObjects][3];
    bool has_pt[splat::kMaxObjects] = {};
    for (const auto &o : objects_) {
        o.local_bounds_valid = false;
        if (o.id < splat::kMaxObjects) {
            obj_lut[o.id] = &o;
            mn[o.id][0] = mn[o.id][1] = mn[o.id][2] = 1e30;
            mx[o.id][0] = mx[o.id][1] = mx[o.id][2] = -1e30;
        }
    }
    const uint32_t skip_mask = splat::FLAG_DELETED | splat::FLAG_HIDDEN;
    auto acc = [&](const splat::SplatBaseGeom &g, uint32_t st) {
        if (st & skip_mask) return;
        const uint32_t oid = (st >> 8u) & 0xFFFFu;
        if (oid >= splat::kMaxObjects || !obj_lut[oid]) return;
        if (!std::isfinite(g.px) || !std::isfinite(g.py) || !std::isfinite(g.pz)) return;
        if (g.px < mn[oid][0]) mn[oid][0] = g.px;
        if (g.py < mn[oid][1]) mn[oid][1] = g.py;
        if (g.pz < mn[oid][2]) mn[oid][2] = g.pz;
        if (g.px > mx[oid][0]) mx[oid][0] = g.px;
        if (g.py > mx[oid][1]) mx[oid][1] = g.py;
        if (g.pz > mx[oid][2]) mx[oid][2] = g.pz;
        has_pt[oid] = true;
    };
    if (asset_) {
        const size_t n = std::min(asset_->geom.size(), state_obj_.size());
        const splat::SplatBaseGeom *gp = asset_->geom.data();
        const uint32_t *sp = state_obj_.data();
        for (size_t i = 0; i < n; ++i) acc(gp[i], sp[i]);
    }
    const size_t en = std::min(extra_splats_.size(), extra_state_obj_.size());
    for (size_t i = 0; i < en; ++i) acc(extra_splats_[i], extra_state_obj_[i]);

    for (const auto &o : objects_) {
        if (o.id < splat::kMaxObjects && has_pt[o.id]) {
            o.local_min[0] = float(mn[o.id][0]); o.local_min[1] = float(mn[o.id][1]); o.local_min[2] = float(mn[o.id][2]);
            o.local_max[0] = float(mx[o.id][0]); o.local_max[1] = float(mx[o.id][1]); o.local_max[2] = float(mx[o.id][2]);
            o.local_bounds_valid = true;
        }
    }
    local_bounds_dirty_ = false;
}

Dictionary SplatEditSession::compute_fast_world_bounds(const PackedInt32Array &p_obj_ids) const {
    Dictionary d;
    d["valid"] = false;
    d["min"] = Vector3();
    d["max"] = Vector3();
    d["center"] = Vector3();
    d["span"] = 0.0;
    d["count"] = int64_t(0);
    if (!asset_ && extra_splats_.empty()) return d;

    ensure_local_bounds_cache();

    const bool filter_active = p_obj_ids.size() > 0;
    std::unordered_set<uint32_t> filter_set;
    if (filter_active) {
        filter_set.reserve(size_t(p_obj_ids.size()));
        for (int64_t i = 0; i < p_obj_ids.size(); ++i) {
            if (p_obj_ids[i] >= 0) filter_set.insert(uint32_t(p_obj_ids[i]));
        }
    }

    double min_x = 1e30, min_y = 1e30, min_z = 1e30;
    double max_x = -1e30, max_y = -1e30, max_z = -1e30;
    bool any = false;
    for (const auto &o : objects_) {
        if (!o.visible || !o.local_bounds_valid) continue;
        if (filter_active && filter_set.find(o.id) == filter_set.end()) continue;
        const float xs[2] = {o.local_min[0], o.local_max[0]};
        const float ys[2] = {o.local_min[1], o.local_max[1]};
        const float zs[2] = {o.local_min[2], o.local_max[2]};
        const float *m = o.matrix;
        for (int ix = 0; ix < 2; ++ix) {
            for (int iy = 0; iy < 2; ++iy) {
                for (int iz = 0; iz < 2; ++iz) {
                    double lx = xs[ix], ly = ys[iy], lz = zs[iz];
                    double wx = o.is_identity ? lx : (double(m[0])*lx + double(m[4])*ly + double(m[8])*lz  + double(m[12]));
                    double wy = o.is_identity ? ly : (double(m[1])*lx + double(m[5])*ly + double(m[9])*lz  + double(m[13]));
                    double wz = o.is_identity ? lz : (double(m[2])*lx + double(m[6])*ly + double(m[10])*lz + double(m[14]));
                    if (wx < min_x) min_x = wx;
                    if (wy < min_y) min_y = wy;
                    if (wz < min_z) min_z = wz;
                    if (wx > max_x) max_x = wx;
                    if (wy > max_y) max_y = wy;
                    if (wz > max_z) max_z = wz;
                    any = true;
                }
            }
        }
    }
    if (any) {
        Vector3 vmn{static_cast<float>(min_x), static_cast<float>(min_y), static_cast<float>(min_z)};
        Vector3 vmx{static_cast<float>(max_x), static_cast<float>(max_y), static_cast<float>(max_z)};
        d["valid"] = true;
        d["min"] = vmn;
        d["max"] = vmx;
        d["center"] = (vmn + vmx) * 0.5f;
        d["span"] = std::max(0.01f, vmn.distance_to(vmx));
        d["count"] = int64_t(1);
    }
    return d;
}

Dictionary SplatEditSession::get_counts() const {
    Dictionary d;
    const uint32_t total = (asset_ ? asset_->point_count : 0u) + uint32_t(extra_splats_.size());
    d["total"] = int64_t(total);
    d["base_total"] = int64_t(asset_ ? asset_->point_count : 0u);
    d["extra"] = int64_t(extra_splats_.size());
    d["selected"] = int64_t(cnt_selected_);
    d["deleted"] = int64_t(cnt_deleted_);
    d["hidden"] = int64_t(cnt_hidden_);
    d["locked"] = int64_t(cnt_locked_);
    d["active"] = int64_t(total >= cnt_deleted_ ? (total - cnt_deleted_) : 0u);
    return d;
}

void SplatEditSession::recompute_counts() {
    uint32_t s = 0, del = 0, hid = 0, lck = 0;
    auto scan = [&](const std::vector<uint32_t> &vec) {
        const size_t sz = vec.size();
        if (sz < 262144u) {
            for (uint32_t st : vec) {
                if (st & splat::FLAG_DELETED) { del++; continue; }
                if (st & splat::FLAG_HIDDEN) hid++;
                if (st & splat::FLAG_LOCKED) lck++;
                if (st & splat::FLAG_SELECTED) s++;
            }
            return;
        }
        const uint32_t nt = splat::pick_worker_threads(splat::AlgoThreadClass::BANDWIDTH_SCAN, sz, 262144u, 65536u);
        struct Loc { uint32_t s = 0, del = 0, hid = 0, lck = 0; };
        std::vector<Loc> locs(nt);
        const uint32_t *ptr = vec.data();
        auto work = [&](uint32_t tid) {
            size_t i0 = (sz * tid) / nt;
            size_t i1 = (sz * (tid + 1u)) / nt;
            uint32_t ls = 0, ldel = 0, lhid = 0, llck = 0;
            for (size_t i = i0; i < i1; ++i) {
                uint32_t st = ptr[i];
                if (st & splat::FLAG_DELETED) { ldel++; continue; }
                if (st & splat::FLAG_HIDDEN) lhid++;
                if (st & splat::FLAG_LOCKED) llck++;
                if (st & splat::FLAG_SELECTED) ls++;
            }
            locs[tid] = {ls, ldel, lhid, llck};
        };
        if (nt > 1u) {
            std::vector<std::thread> ths;
            ths.reserve(nt - 1u);
            for (uint32_t t = 1u; t < nt; ++t) ths.emplace_back(work, t);
            work(0u);
            for (auto &th : ths) th.join();
        } else {
            work(0u);
        }
        for (const auto &l : locs) {
            s += l.s; del += l.del; hid += l.hid; lck += l.lck;
        }
    };
    scan(state_obj_);
    scan(extra_state_obj_);
    cnt_selected_ = s;
    cnt_deleted_ = del;
    cnt_hidden_ = hid;
    cnt_locked_ = lck;
}

void SplatEditSession::set_max_history_steps(int32_t p_max_steps) {
    max_history_steps_ = std::clamp(p_max_steps, 10, 500);
    while (int32_t(history_.size()) > max_history_steps_) {
        history_.erase(history_.begin());
        if (history_cursor_ > 0) history_cursor_--;
    }
}

void SplatEditSession::push_history(HistoryEntry &&entry) {
    if (history_cursor_ < int32_t(history_.size())) {
        history_.erase(history_.begin() + history_cursor_, history_.end());
    }
    entry.timestamp_ms = Time::get_singleton()->get_ticks_msec();
    history_.push_back(std::move(entry));
    const int32_t cap = std::clamp(max_history_steps_, 10, 500);
    while (int32_t(history_.size()) > cap) {
        history_.erase(history_.begin());
    }
    history_cursor_ = int32_t(history_.size());
}

void SplatEditSession::push_external_deltas(std::vector<HistoryDeltaItem> &&deltas, const std::string &label, const std::string &group_tag) {
    if (deltas.empty()) return;
    HistoryEntry he;
    he.label = label;
    he.group_tag = group_tag.empty() ? label : group_tag;
    he.point_deltas = std::move(deltas);
    push_history(std::move(he));
    local_bounds_dirty_ = true;
    recompute_counts();
    state_revision_++;
}

int32_t SplatEditSession::apply_selection_indices(const PackedInt32Array &p_indices, int32_t p_bool_op, const String &p_label) {
    if (!has_asset()) return 0;
    const uint32_t n = total_state_count();
    std::vector<uint8_t> hit_mask(n, 0);
    const int32_t *ptr = p_indices.ptr();
    const int64_t idx_cnt = p_indices.size();
    for (int64_t i = 0; i < idx_cnt; ++i) {
        int32_t idx = ptr[i];
        if (idx >= 0 && uint32_t(idx) < n) hit_mask[uint32_t(idx)] = 1;
    }

    const uint32_t nt = splat::pick_worker_threads(splat::AlgoThreadClass::BANDWIDTH_SCAN, n, 262144u, 65536u);
    std::vector<std::vector<HistoryDeltaItem>> per_t(nt);
    auto work = [&](uint32_t tid) {
        uint32_t i0 = uint32_t((uint64_t(n) * tid) / nt);
        uint32_t i1 = uint32_t((uint64_t(n) * (tid + 1u)) / nt);
        auto &loc = per_t[tid];
        for (uint32_t i = i0; i < i1; ++i) {
            uint32_t st = get_state_at(i);
            if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN | splat::FLAG_LOCKED)) continue;
            bool was = (st & splat::FLAG_SELECTED) != 0u;
            bool hit = hit_mask[i] != 0;
            bool now = was;
            if (p_bool_op == 0) now = hit;
            else if (p_bool_op == 1) now = was || hit;
            else if (p_bool_op == 2) now = was && !hit;
            else if (p_bool_op == 3) now = was && hit;
            if (now != was) {
                uint32_t next_st = now ? (st | splat::FLAG_SELECTED) : (st & ~splat::FLAG_SELECTED);
                loc.push_back({i, st, next_st});
                set_state_at(i, next_st);
            }
        }
    };
    if (nt > 1u) {
        std::vector<std::thread> ths;
        ths.reserve(nt - 1u);
        for (uint32_t t = 1u; t < nt; ++t) ths.emplace_back(work, t);
        work(0u);
        for (auto &th : ths) th.join();
    } else {
        work(0u);
    }

    size_t total_ch = 0u;
    for (const auto &v : per_t) total_ch += v.size();
    std::vector<HistoryDeltaItem> deltas;
    deltas.reserve(total_ch);
    for (const auto &v : per_t) deltas.insert(deltas.end(), v.begin(), v.end());
    int32_t changed = int32_t(deltas.size());
    if (changed > 0) {
        push_external_deltas(std::move(deltas), p_label.utf8().get_data(), "select");
    }
    return changed;
}

void SplatEditSession::begin_selection_preview() {
    if (!has_asset()) return;
    if (preview_sel_active_) return;
    const uint32_t n = total_state_count();
    const uint32_t words = (n + 63u) / 64u;
    preview_sel_bits_.assign(words, 0ULL);
    preview_sel_n_ = n;
    const uint32_t nt = splat::pick_worker_threads(splat::AlgoThreadClass::BANDWIDTH_SCAN, words, 4096u, 1024u);
    auto work = [&](uint32_t tid) {
        uint32_t w0 = (words * tid) / nt;
        uint32_t w1 = (words * (tid + 1u)) / nt;
        for (uint32_t wi = w0; wi < w1; ++wi) {
            uint64_t mask = 0ULL;
            uint32_t base = wi << 6u;
            uint32_t lim = std::min<uint32_t>(64u, n - base);
            for (uint32_t b = 0; b < lim; ++b) {
                if (get_state_at(base + b) & splat::FLAG_SELECTED) mask |= (1ULL << b);
            }
            preview_sel_bits_[wi] = mask;
        }
    };
    if (nt > 1u) {
        std::vector<std::thread> ths;
        for (uint32_t t = 1u; t < nt; ++t) ths.emplace_back(work, t);
        work(0u);
        for (auto &th : ths) th.join();
    } else {
        work(0u);
    }
    preview_sel_active_ = true;
}

void SplatEditSession::restore_selection_preview(bool p_keep_active) {
    if (!preview_sel_active_ || !has_asset()) return;
    const uint32_t n = std::min<uint32_t>(total_state_count(), preview_sel_n_);
    const uint32_t words = std::min<uint32_t>(uint32_t(preview_sel_bits_.size()), (n + 63u) / 64u);
    const uint32_t nt = splat::pick_worker_threads(splat::AlgoThreadClass::BANDWIDTH_SCAN, words, 4096u, 1024u);
    auto work = [&](uint32_t tid) {
        uint32_t w0 = (words * tid) / nt;
        uint32_t w1 = (words * (tid + 1u)) / nt;
        for (uint32_t wi = w0; wi < w1; ++wi) {
            uint64_t mask = preview_sel_bits_[wi];
            uint32_t base = wi << 6u;
            uint32_t lim = std::min<uint32_t>(64u, n - base);
            for (uint32_t b = 0; b < lim; ++b) {
                uint32_t idx = base + b;
                uint32_t st = get_state_at(idx);
                bool want = ((mask >> b) & 1ULL) != 0ULL;
                bool cur = (st & splat::FLAG_SELECTED) != 0u;
                if (want != cur) {
                    set_state_at(idx, want ? (st | splat::FLAG_SELECTED) : (st & ~splat::FLAG_SELECTED));
                }
            }
        }
    };
    if (nt > 1u) {
        std::vector<std::thread> ths;
        for (uint32_t t = 1u; t < nt; ++t) ths.emplace_back(work, t);
        work(0u);
        for (auto &th : ths) th.join();
    } else {
        work(0u);
    }
    if (!p_keep_active) {
        preview_sel_bits_.clear();
        preview_sel_n_ = 0;
        preview_sel_active_ = false;
    }
    local_bounds_dirty_ = true;
    recompute_counts();
    state_revision_++;
}

int32_t SplatEditSession::commit_selection_preview(const String &p_label) {
    if (!preview_sel_active_ || !has_asset()) return 0;
    const uint32_t n = std::min<uint32_t>(total_state_count(), preview_sel_n_);
    const uint32_t words = std::min<uint32_t>(uint32_t(preview_sel_bits_.size()), (n + 63u) / 64u);
    const uint32_t nt = splat::pick_worker_threads(splat::AlgoThreadClass::BANDWIDTH_SCAN, words, 4096u, 1024u);
    std::vector<std::vector<HistoryDeltaItem>> per_t(nt);
    auto work = [&](uint32_t tid) {
        uint32_t w0 = (words * tid) / nt;
        uint32_t w1 = (words * (tid + 1u)) / nt;
        auto &loc = per_t[tid];
        for (uint32_t wi = w0; wi < w1; ++wi) {
            uint64_t old_mask = preview_sel_bits_[wi];
            uint32_t base = wi << 6u;
            uint32_t lim = std::min<uint32_t>(64u, n - base);
            for (uint32_t b = 0; b < lim; ++b) {
                uint32_t idx = base + b;
                uint32_t st = get_state_at(idx);
                bool was = ((old_mask >> b) & 1ULL) != 0ULL;
                bool now = (st & splat::FLAG_SELECTED) != 0u;
                if (now != was) {
                    uint32_t old_st = was ? (st | splat::FLAG_SELECTED) : (st & ~splat::FLAG_SELECTED);
                    loc.push_back({idx, old_st, st});
                }
            }
        }
    };
    if (nt > 1u) {
        std::vector<std::thread> ths;
        for (uint32_t t = 1u; t < nt; ++t) ths.emplace_back(work, t);
        work(0u);
        for (auto &th : ths) th.join();
    } else {
        work(0u);
    }
    preview_sel_bits_.clear();
    preview_sel_n_ = 0;
    preview_sel_active_ = false;

    size_t total_ch = 0u;
    for (const auto &v : per_t) total_ch += v.size();
    if (total_ch == 0u) return 0;
    std::vector<HistoryDeltaItem> deltas;
    deltas.reserve(total_ch);
    for (const auto &v : per_t) deltas.insert(deltas.end(), v.begin(), v.end());
    push_external_deltas(std::move(deltas), p_label.utf8().get_data(), "select");
    return int32_t(total_ch);
}

void SplatEditSession::cancel_selection_preview() {
    restore_selection_preview(false);
}

// ============================================================================
// Non-Destructive One-Click Sky Cleanup Preview & Atomic Commit (M09b)
// ============================================================================
Dictionary SplatEditSession::get_sky_cleanup_info() const {
    Dictionary d;
    d["valid"] = sky_cache_.valid;
    d["preview_active"] = preview_sky_active_;
    d["is_aerial"] = sky_cache_.is_aerial;
    d["used_onnx"] = sky_cache_.used_onnx;
    d["point_count"] = int64_t(sky_cache_.point_count);
    d["core_center"] = sky_cache_.core_center;
    d["core_radius"] = sky_cache_.core_radius;
    d["ground_y"] = sky_cache_.ground_y;
    d["bldg_height"] = sky_cache_.bldg_height;
    d["core_med_scale"] = sky_cache_.core_med_scale;
    d["mean_sky_color"] = sky_cache_.mean_sky_color;
    d["views_used"] = sky_cache_.views_used;
    d["peel_rounds"] = sky_cache_.peel_rounds;
    d["analyze_ms"] = sky_cache_.analyze_ms;
    d["cache_mb"] = sky_cache_.valid ? (double(sky_cache_.point_count) * 4.0 / (1024.0 * 1024.0)) : 0.0;
    return d;
}

void SplatEditSession::clear_sky_cleanup_cache() {
    if (sky_peel_active_) {
        clear_sky_peel_mask();
    }
    if (preview_sky_active_) {
        cancel_sky_cleanup(false);
    }
    sky_cache_.clear_and_shrink();
    sky_staging_.clear_and_shrink();
    std::vector<uint64_t>().swap(preview_sky_hidden_bits_);
    std::vector<uint64_t>().swap(preview_sky_sel_bits_);
    preview_sky_n_ = 0;
    preview_sky_active_ = false;
    sky_peel_active_ = false;
}

void SplatEditSession::set_sky_peel_mask(const PackedInt32Array &p_indices) {
    if (!has_asset()) return;
    const uint32_t n = total_state_count();
    if (!sky_peel_active_ && !preview_sky_active_) {
        const uint32_t words = (n + 63u) / 64u;
        preview_sky_hidden_bits_.assign(words, 0ULL);
        preview_sky_n_ = n;
        const uint32_t nt = splat::pick_worker_threads(splat::AlgoThreadClass::BANDWIDTH_SCAN, words, 4096u, 1024u);
        auto snap = [&](uint32_t tid) {
            uint32_t w0 = (words * tid) / nt;
            uint32_t w1 = (words * (tid + 1u)) / nt;
            for (uint32_t wi = w0; wi < w1; ++wi) {
                uint64_t hm = 0ULL;
                uint32_t base = wi << 6u;
                uint32_t lim = std::min<uint32_t>(64u, n - base);
                for (uint32_t b = 0; b < lim; ++b) {
                    if (get_state_at(base + b) & splat::FLAG_HIDDEN) hm |= (1ULL << b);
                }
                preview_sky_hidden_bits_[wi] = hm;
            }
        };
        if (nt > 1u) {
            std::vector<std::thread> ths;
            for (uint32_t t = 1u; t < nt; ++t) ths.emplace_back(snap, t);
            snap(0u);
            for (auto &th : ths) th.join();
        } else {
            snap(0u);
        }
        sky_peel_active_ = true;
    }
    const int32_t *ptr = p_indices.ptr();
    const int64_t cnt = p_indices.size();
    for (int64_t k = 0; k < cnt; ++k) {
        int32_t idx = ptr[k];
        if (idx >= 0 && uint32_t(idx) < n) {
            uint32_t st = get_state_at(uint32_t(idx));
            if (!(st & (splat::FLAG_DELETED | splat::FLAG_LOCKED))) {
                set_state_at(uint32_t(idx), st | splat::FLAG_HIDDEN);
            }
        }
    }
    state_revision_++;
}

void SplatEditSession::clear_sky_peel_mask() {
    if (!sky_peel_active_ || !has_asset()) {
        sky_peel_active_ = false;
        return;
    }
    const uint32_t n = std::min<uint32_t>(total_state_count(), preview_sky_n_);
    const uint32_t words = std::min<uint32_t>(uint32_t(preview_sky_hidden_bits_.size()), (n + 63u) / 64u);
    const uint32_t nt = splat::pick_worker_threads(splat::AlgoThreadClass::BANDWIDTH_SCAN, words, 4096u, 1024u);
    auto rest = [&](uint32_t tid) {
        uint32_t w0 = (words * tid) / nt;
        uint32_t w1 = (words * (tid + 1u)) / nt;
        for (uint32_t wi = w0; wi < w1; ++wi) {
            uint64_t hm = preview_sky_hidden_bits_[wi];
            uint32_t base = wi << 6u;
            uint32_t lim = std::min<uint32_t>(64u, n - base);
            for (uint32_t b = 0; b < lim; ++b) {
                uint32_t idx = base + b;
                uint32_t st = get_state_at(idx);
                bool want = ((hm >> b) & 1ULL) != 0ULL;
                bool cur = (st & splat::FLAG_HIDDEN) != 0u;
                if (want != cur) {
                    set_state_at(idx, want ? (st | splat::FLAG_HIDDEN) : (st & ~splat::FLAG_HIDDEN));
                }
            }
        }
    };
    if (nt > 1u) {
        std::vector<std::thread> ths;
        for (uint32_t t = 1u; t < nt; ++t) ths.emplace_back(rest, t);
        rest(0u);
        for (auto &th : ths) th.join();
    } else {
        rest(0u);
    }
    if (!preview_sky_active_) {
        std::vector<uint64_t>().swap(preview_sky_hidden_bits_);
        preview_sky_n_ = 0;
    }
    sky_peel_active_ = false;
    recompute_counts();
    state_revision_++;
}

void SplatEditSession::begin_sky_cleanup_preview() {
    if (!has_asset() || preview_sky_active_) return;
    if (sky_peel_active_) clear_sky_peel_mask();
    const uint32_t n = total_state_count();
    const uint32_t words = (n + 63u) / 64u;
    preview_sky_hidden_bits_.assign(words, 0ULL);
    preview_sky_sel_bits_.assign(words, 0ULL);
    preview_sky_n_ = n;
    const uint32_t nt = splat::pick_worker_threads(splat::AlgoThreadClass::BANDWIDTH_SCAN, words, 4096u, 1024u);
    auto snap = [&](uint32_t tid) {
        uint32_t w0 = (words * tid) / nt;
        uint32_t w1 = (words * (tid + 1u)) / nt;
        for (uint32_t wi = w0; wi < w1; ++wi) {
            uint64_t hm = 0ULL, sm = 0ULL;
            uint32_t base = wi << 6u;
            uint32_t lim = std::min<uint32_t>(64u, n - base);
            for (uint32_t b = 0; b < lim; ++b) {
                uint32_t st = get_state_at(base + b);
                if (st & splat::FLAG_HIDDEN) hm |= (1ULL << b);
                if (st & splat::FLAG_SELECTED) sm |= (1ULL << b);
            }
            preview_sky_hidden_bits_[wi] = hm;
            preview_sky_sel_bits_[wi] = sm;
        }
    };
    if (nt > 1u) {
        std::vector<std::thread> ths;
        for (uint32_t t = 1u; t < nt; ++t) ths.emplace_back(snap, t);
        snap(0u);
        for (auto &th : ths) th.join();
    } else {
        snap(0u);
    }
    preview_sky_active_ = true;
}

Dictionary SplatEditSession::update_sky_cleanup_preview(
    float p_sky_strength,
    bool p_spike_enabled,
    float p_spike_strength,
    float p_halo_strength,
    float p_horizon_strength,
    bool p_hide_preview) {

    Dictionary out;
    if (!has_asset() || !sky_cache_.valid) {
        out["ok"] = false;
        out["error"] = "Sky cleanup cache not ready";
        return out;
    }
    if (!preview_sky_active_) {
        begin_sky_cleanup_preview();
    }

    uint64_t t0 = Time::get_singleton() ? Time::get_singleton()->get_ticks_usec() : 0u;
    sky_last_sky_str_ = std::clamp(p_sky_strength, 0.0f, 1.0f);
    sky_last_spike_on_ = p_spike_enabled;
    sky_last_spike_str_ = std::clamp(p_spike_strength, 0.0f, 1.0f);
    sky_last_halo_str_ = std::clamp(p_halo_strength, 0.0f, 1.0f);
    sky_last_horizon_str_ = std::clamp(p_horizon_strength, 0.0f, 1.0f);
    sky_last_hide_mode_ = p_hide_preview;

    auto strength_to_cut = [](float s) -> uint32_t {
        if (s <= 0.005f) return 256u;
        return uint32_t(std::clamp(std::lround((1.0f - s) * 255.0f), 10L, 254L));
    };
    const uint32_t sky_cut = strength_to_cut(sky_last_sky_str_);
    const uint32_t spike_cut = sky_last_spike_on_ ? strength_to_cut(sky_last_spike_str_) : 256u;
    const uint32_t halo_cut = strength_to_cut(sky_last_halo_str_);
    const uint32_t hor_cut = strength_to_cut(sky_last_horizon_str_);

    const uint32_t n = std::min<uint32_t>({total_state_count(), preview_sky_n_, sky_cache_.point_count});
    const uint32_t words = std::min<uint32_t>(uint32_t(preview_sky_hidden_bits_.size()), (n + 63u) / 64u);
    const uint8_t *p_sky = sky_cache_.sky_score.data();
    const uint8_t *p_spk = sky_cache_.spike_score.data();
    const uint8_t *p_hal = sky_cache_.halo_score.data();
    const uint8_t *p_hor = sky_cache_.horizon_score.data();

    const uint32_t nt = splat::pick_worker_threads(splat::AlgoThreadClass::BANDWIDTH_SCAN, words, 4096u, 1024u);
    struct LocCounts { uint64_t tot = 0, sky = 0, spk = 0, hal = 0, hor = 0, active = 0; };
    std::vector<LocCounts> per_t(nt);

    auto work = [&](uint32_t tid) {
        uint32_t w0 = (words * tid) / nt;
        uint32_t w1 = (words * (tid + 1u)) / nt;
        LocCounts lc;
        for (uint32_t wi = w0; wi < w1; ++wi) {
            uint64_t hm = preview_sky_hidden_bits_[wi];
            uint64_t sm = preview_sky_sel_bits_[wi];
            uint32_t base = wi << 6u;
            uint32_t lim = std::min<uint32_t>(64u, n - base);
            for (uint32_t b = 0; b < lim; ++b) {
                uint32_t idx = base + b;
                uint32_t st = get_state_at(idx);
                if (st & (splat::FLAG_DELETED | splat::FLAG_LOCKED)) continue;
                bool orig_h = ((hm >> b) & 1ULL) != 0ULL;
                bool orig_s = ((sm >> b) & 1ULL) != 0ULL;
                if (orig_h) continue;
                lc.active++;
                bool m_sky = uint32_t(p_sky[idx]) >= sky_cut;
                bool m_spk = uint32_t(p_spk[idx]) >= spike_cut;
                bool m_hal = uint32_t(p_hal[idx]) >= halo_cut;
                bool m_hor = uint32_t(p_hor[idx]) >= hor_cut;
                bool hit = m_sky || m_spk || m_hal || m_hor;
                if (hit) {
                    lc.tot++;
                    if (m_sky) lc.sky++;
                    else if (m_spk) lc.spk++;
                    else if (m_hal) lc.hal++;
                    else lc.hor++;
                }
                uint32_t ns = st;
                if (p_hide_preview) {
                    ns = hit ? ((ns | splat::FLAG_HIDDEN) & ~splat::FLAG_SELECTED)
                             : ((ns & ~splat::FLAG_HIDDEN) | (orig_s ? splat::FLAG_SELECTED : 0u));
                    if (!hit && !orig_s) ns &= ~splat::FLAG_SELECTED;
                } else {
                    ns &= ~splat::FLAG_HIDDEN;
                    if (orig_s || hit) ns |= splat::FLAG_SELECTED;
                    else ns &= ~splat::FLAG_SELECTED;
                }
                if (ns != st) set_state_at(idx, ns);
            }
        }
        per_t[tid] = lc;
    };
    if (nt > 1u) {
        std::vector<std::thread> ths;
        for (uint32_t t = 1u; t < nt; ++t) ths.emplace_back(work, t);
        work(0u);
        for (auto &th : ths) th.join();
    } else {
        work(0u);
    }

    LocCounts sum;
    for (const auto &lc : per_t) {
        sum.tot += lc.tot; sum.sky += lc.sky; sum.spk += lc.spk;
        sum.hal += lc.hal; sum.hor += lc.hor; sum.active += lc.active;
    }
    local_bounds_dirty_ = true;
    recompute_counts();
    state_revision_++;
    double elapsed_ms = Time::get_singleton() ? double(Time::get_singleton()->get_ticks_usec() - t0) / 1000.0 : 0.0;

    out["ok"] = true;
    out["matched_total"] = int64_t(sum.tot);
    out["matched_sky"] = int64_t(sum.sky);
    out["matched_spike"] = int64_t(sum.spk);
    out["matched_halo"] = int64_t(sum.hal);
    out["matched_horizon"] = int64_t(sum.hor);
    out["active_total"] = int64_t(sum.active);
    out["ratio_pct"] = (sum.active > 0) ? (100.0 * double(sum.tot) / double(sum.active)) : 0.0;
    out["elapsed_ms"] = elapsed_ms;
    return out;
}

Dictionary SplatEditSession::commit_sky_cleanup(bool p_as_selection_only, const String &p_label) {
    Dictionary out;
    if (!has_asset() || !sky_cache_.valid || !preview_sky_active_) {
        out["ok"] = false;
        out["changed"] = 0;
        return out;
    }
    auto strength_to_cut = [](float s) -> uint32_t {
        if (s <= 0.005f) return 256u;
        return uint32_t(std::clamp(std::lround((1.0f - s) * 255.0f), 10L, 254L));
    };
    const uint32_t sky_cut = strength_to_cut(sky_last_sky_str_);
    const uint32_t spike_cut = sky_last_spike_on_ ? strength_to_cut(sky_last_spike_str_) : 256u;
    const uint32_t halo_cut = strength_to_cut(sky_last_halo_str_);
    const uint32_t hor_cut = strength_to_cut(sky_last_horizon_str_);

    const uint32_t n = std::min<uint32_t>({total_state_count(), preview_sky_n_, sky_cache_.point_count});
    const uint32_t words = std::min<uint32_t>(uint32_t(preview_sky_hidden_bits_.size()), (n + 63u) / 64u);
    const uint8_t *p_sky = sky_cache_.sky_score.data();
    const uint8_t *p_spk = sky_cache_.spike_score.data();
    const uint8_t *p_hal = sky_cache_.halo_score.data();
    const uint8_t *p_hor = sky_cache_.horizon_score.data();

    const uint32_t nt = splat::pick_worker_threads(splat::AlgoThreadClass::BANDWIDTH_SCAN, words, 4096u, 1024u);
    std::vector<std::vector<HistoryDeltaItem>> per_t(nt);

    auto work = [&](uint32_t tid) {
        uint32_t w0 = (words * tid) / nt;
        uint32_t w1 = (words * (tid + 1u)) / nt;
        auto &loc = per_t[tid];
        for (uint32_t wi = w0; wi < w1; ++wi) {
            uint64_t hm = preview_sky_hidden_bits_[wi];
            uint64_t sm = preview_sky_sel_bits_[wi];
            uint32_t base = wi << 6u;
            uint32_t lim = std::min<uint32_t>(64u, n - base);
            for (uint32_t b = 0; b < lim; ++b) {
                uint32_t idx = base + b;
                uint32_t cur_st = get_state_at(idx);
                if (cur_st & (splat::FLAG_DELETED | splat::FLAG_LOCKED)) continue;
                bool orig_h = ((hm >> b) & 1ULL) != 0ULL;
                bool orig_s = ((sm >> b) & 1ULL) != 0ULL;
                // Reconstruct exact pre-preview state
                uint32_t before_st = cur_st;
                if (orig_h) before_st |= splat::FLAG_HIDDEN; else before_st &= ~splat::FLAG_HIDDEN;
                if (orig_s) before_st |= splat::FLAG_SELECTED; else before_st &= ~splat::FLAG_SELECTED;

                if (orig_h) {
                    if (cur_st != before_st) set_state_at(idx, before_st);
                    continue;
                }
                bool hit = (uint32_t(p_sky[idx]) >= sky_cut) ||
                           (uint32_t(p_spk[idx]) >= spike_cut) ||
                           (uint32_t(p_hal[idx]) >= halo_cut) ||
                           (uint32_t(p_hor[idx]) >= hor_cut);
                uint32_t after_st = before_st;
                if (p_as_selection_only) {
                    if (hit) after_st |= splat::FLAG_SELECTED;
                    else after_st &= ~splat::FLAG_SELECTED;
                } else {
                    if (hit) {
                        after_st = (after_st | splat::FLAG_DELETED) & ~splat::FLAG_SELECTED;
                    }
                }
                set_state_at(idx, after_st);
                if (after_st != before_st) {
                    loc.push_back({idx, before_st, after_st});
                }
            }
        }
    };
    if (nt > 1u) {
        std::vector<std::thread> ths;
        for (uint32_t t = 1u; t < nt; ++t) ths.emplace_back(work, t);
        work(0u);
        for (auto &th : ths) th.join();
    } else {
        work(0u);
    }

    // Free temporary sky score cache + preview bitsets immediately
    preview_sky_active_ = false;
    sky_peel_active_ = false;
    preview_sky_n_ = 0;
    std::vector<uint64_t>().swap(preview_sky_hidden_bits_);
    std::vector<uint64_t>().swap(preview_sky_sel_bits_);
    sky_cache_.clear_and_shrink();
    sky_staging_.clear_and_shrink();

    size_t total_ch = 0u;
    for (const auto &v : per_t) total_ch += v.size();
    if (total_ch > 0u) {
        std::vector<HistoryDeltaItem> deltas;
        deltas.reserve(total_ch);
        for (auto &v : per_t) deltas.insert(deltas.end(), v.begin(), v.end());
        std::string lbl = p_label.is_empty() ? (p_as_selection_only ? "Sky Selection" : "Sky Cleanup") : p_label.utf8().get_data();
        push_external_deltas(std::move(deltas), lbl, p_as_selection_only ? "select" : "sky_cleanup");
    } else {
        local_bounds_dirty_ = true;
        recompute_counts();
        state_revision_++;
    }
    out["ok"] = true;
    out["changed"] = int64_t(total_ch);
    out["as_selection"] = p_as_selection_only;
    return out;
}

void SplatEditSession::cancel_sky_cleanup(bool p_free_cache) {
    if (sky_peel_active_) {
        clear_sky_peel_mask();
    }
    if (preview_sky_active_ && has_asset()) {
        const uint32_t n = std::min<uint32_t>(total_state_count(), preview_sky_n_);
        const uint32_t words = std::min<uint32_t>(uint32_t(preview_sky_hidden_bits_.size()), (n + 63u) / 64u);
        const uint32_t nt = splat::pick_worker_threads(splat::AlgoThreadClass::BANDWIDTH_SCAN, words, 4096u, 1024u);
        auto rest = [&](uint32_t tid) {
            uint32_t w0 = (words * tid) / nt;
            uint32_t w1 = (words * (tid + 1u)) / nt;
            for (uint32_t wi = w0; wi < w1; ++wi) {
                uint64_t hm = preview_sky_hidden_bits_[wi];
                uint64_t sm = preview_sky_sel_bits_[wi];
                uint32_t base = wi << 6u;
                uint32_t lim = std::min<uint32_t>(64u, n - base);
                for (uint32_t b = 0; b < lim; ++b) {
                    uint32_t idx = base + b;
                    uint32_t st = get_state_at(idx);
                    bool orig_h = ((hm >> b) & 1ULL) != 0ULL;
                    bool orig_s = ((sm >> b) & 1ULL) != 0ULL;
                    uint32_t ns = st;
                    if (orig_h) ns |= splat::FLAG_HIDDEN; else ns &= ~splat::FLAG_HIDDEN;
                    if (orig_s) ns |= splat::FLAG_SELECTED; else ns &= ~splat::FLAG_SELECTED;
                    if (ns != st) set_state_at(idx, ns);
                }
            }
        };
        if (nt > 1u) {
            std::vector<std::thread> ths;
            for (uint32_t t = 1u; t < nt; ++t) ths.emplace_back(rest, t);
            rest(0u);
            for (auto &th : ths) th.join();
        } else {
            rest(0u);
        }
        preview_sky_active_ = false;
        preview_sky_n_ = 0;
        std::vector<uint64_t>().swap(preview_sky_hidden_bits_);
        std::vector<uint64_t>().swap(preview_sky_sel_bits_);
        local_bounds_dirty_ = true;
        recompute_counts();
        state_revision_++;
    }
    if (p_free_cache) {
        sky_cache_.clear_and_shrink();
        sky_staging_.clear_and_shrink();
    }
}

int32_t SplatEditSession::apply_gpu_delta_buffer(const PackedByteArray &p_delta_bytes, int32_t p_delta_count, const String &p_label) {
    if (!has_asset() || p_delta_count <= 0) return 0;
    const uint32_t n = total_state_count();
    const uint32_t max_entries = uint32_t(p_delta_bytes.size() / 4);
    const uint32_t cnt = std::min<uint32_t>(uint32_t(p_delta_count), max_entries);
    const uint32_t *words = reinterpret_cast<const uint32_t *>(p_delta_bytes.ptr());

    std::vector<HistoryDeltaItem> deltas;
    deltas.reserve(cnt);
    for (uint32_t k = 0; k < cnt; ++k) {
        uint32_t w = words[k];
        uint32_t idx = w & 0x7FFFFFFFu;
        bool became_sel = (w & 0x80000000u) != 0u;
        if (idx >= n) continue;
        uint32_t old_st = get_state_at(idx);
        uint32_t new_st = became_sel ? (old_st | splat::FLAG_SELECTED) : (old_st & ~splat::FLAG_SELECTED);
        if (new_st != old_st) {
            deltas.push_back({idx, old_st, new_st});
            set_state_at(idx, new_st);
        }
    }
    int32_t changed = int32_t(deltas.size());
    if (changed > 0) {
        push_external_deltas(std::move(deltas), p_label.utf8().get_data(), "select");
    }
    return changed;
}

int32_t SplatEditSession::select_all() {
    std::vector<HistoryDeltaItem> deltas;
    const uint32_t n = total_state_count();
    for (uint32_t i = 0; i < n; ++i) {
        uint32_t st = get_state_at(i);
        if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN | splat::FLAG_LOCKED)) continue;
        if (!(st & splat::FLAG_SELECTED)) {
            uint32_t ns = st | splat::FLAG_SELECTED;
            deltas.push_back({i, st, ns});
            set_state_at(i, ns);
        }
    }
    int32_t ch = int32_t(deltas.size());
    if (ch > 0) push_external_deltas(std::move(deltas), "Select All", "select");
    return ch;
}

int32_t SplatEditSession::clear_selection() {
    std::vector<HistoryDeltaItem> deltas;
    const uint32_t n = total_state_count();
    for (uint32_t i = 0; i < n; ++i) {
        uint32_t st = get_state_at(i);
        if (st & splat::FLAG_SELECTED) {
            uint32_t ns = st & ~splat::FLAG_SELECTED;
            deltas.push_back({i, st, ns});
            set_state_at(i, ns);
        }
    }
    int32_t ch = int32_t(deltas.size());
    if (ch > 0) push_external_deltas(std::move(deltas), "Clear Selection", "select");
    return ch;
}

int32_t SplatEditSession::invert_selection() {
    std::vector<HistoryDeltaItem> deltas;
    const uint32_t n = total_state_count();
    for (uint32_t i = 0; i < n; ++i) {
        uint32_t st = get_state_at(i);
        if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN | splat::FLAG_LOCKED)) continue;
        uint32_t ns = st ^ splat::FLAG_SELECTED;
        deltas.push_back({i, st, ns});
        set_state_at(i, ns);
    }
    int32_t ch = int32_t(deltas.size());
    if (ch > 0) push_external_deltas(std::move(deltas), "Invert Selection", "select");
    return ch;
}

int32_t SplatEditSession::soft_delete_selected() {
    std::vector<HistoryDeltaItem> deltas;
    const uint32_t n = total_state_count();
    for (uint32_t i = 0; i < n; ++i) {
        uint32_t st = get_state_at(i);
        if ((st & splat::FLAG_SELECTED) && !(st & (splat::FLAG_DELETED | splat::FLAG_LOCKED))) {
            uint32_t ns = (st & ~splat::FLAG_SELECTED) | splat::FLAG_DELETED;
            deltas.push_back({i, st, ns});
            set_state_at(i, ns);
        }
    }
    int32_t ch = int32_t(deltas.size());
    if (ch > 0) push_external_deltas(std::move(deltas), "Delete Selected", "delete");
    return ch;
}

int32_t SplatEditSession::soft_delete_indices(const PackedInt32Array &p_indices, const String &p_label) {
    const uint32_t n = total_state_count();
    const int64_t m = p_indices.size();
    if (n == 0u || m <= 0) return 0;
    const int32_t *ptr = p_indices.ptr();
    std::vector<HistoryDeltaItem> deltas;
    deltas.reserve(size_t(m));
    for (int64_t k = 0; k < m; ++k) {
        int32_t raw_i = ptr[k];
        if (raw_i < 0 || uint32_t(raw_i) >= n) continue;
        uint32_t i = uint32_t(raw_i);
        uint32_t st = get_state_at(i);
        if (st & (splat::FLAG_DELETED | splat::FLAG_LOCKED)) continue;
        uint32_t ns = (st & ~splat::FLAG_SELECTED) | splat::FLAG_DELETED;
        deltas.push_back({i, st, ns});
        set_state_at(i, ns);
    }
    int32_t ch = int32_t(deltas.size());
    if (ch > 0) {
        CharString cs = p_label.utf8();
        std::string lbl = (cs.length() > 0) ? std::string(cs.get_data()) : std::string("清理离群点");
        push_external_deltas(std::move(deltas), lbl, "delete");
    }
    return ch;
}

int32_t SplatEditSession::hide_selected() {
    std::vector<HistoryDeltaItem> deltas;
    const uint32_t n = total_state_count();
    for (uint32_t i = 0; i < n; ++i) {
        uint32_t st = get_state_at(i);
        if ((st & splat::FLAG_SELECTED) && !(st & splat::FLAG_DELETED)) {
            uint32_t ns = (st & ~splat::FLAG_SELECTED) | splat::FLAG_HIDDEN;
            deltas.push_back({i, st, ns});
            set_state_at(i, ns);
        }
    }
    int32_t ch = int32_t(deltas.size());
    if (ch > 0) push_external_deltas(std::move(deltas), "Hide Selected", "visibility");
    return ch;
}

int32_t SplatEditSession::unhide_all() {
    std::vector<HistoryDeltaItem> deltas;
    const uint32_t n = total_state_count();
    for (uint32_t i = 0; i < n; ++i) {
        uint32_t st = get_state_at(i);
        if (st & splat::FLAG_HIDDEN) {
            uint32_t ns = st & ~splat::FLAG_HIDDEN;
            deltas.push_back({i, st, ns});
            set_state_at(i, ns);
        }
    }
    int32_t ch = int32_t(deltas.size());
    if (ch > 0) push_external_deltas(std::move(deltas), "Unhide All", "visibility");
    return ch;
}

int32_t SplatEditSession::lock_selected(bool p_lock) {
    std::vector<HistoryDeltaItem> deltas;
    const uint32_t n = total_state_count();
    for (uint32_t i = 0; i < n; ++i) {
        uint32_t st = get_state_at(i);
        if (st & splat::FLAG_SELECTED) {
            uint32_t ns = p_lock ? (st | splat::FLAG_LOCKED) : (st & ~splat::FLAG_LOCKED);
            if (ns != st) {
                deltas.push_back({i, st, ns});
                set_state_at(i, ns);
            }
        }
    }
    int32_t ch = int32_t(deltas.size());
    if (ch > 0) push_external_deltas(std::move(deltas), p_lock ? "Lock Selected" : "Unlock Selected", "lock");
    return ch;
}

// ============================================================================
// Zero-copy Scene Objects / Layers
// ============================================================================
Array SplatEditSession::get_objects() const {
    Array arr;
    std::vector<uint32_t> counts(64, 0);
    for (uint32_t st : state_obj_) {
        if (st & splat::FLAG_DELETED) continue;
        uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
        counts[oid]++;
    }
    for (uint32_t st : extra_state_obj_) {
        if (st & splat::FLAG_DELETED) continue;
        uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
        counts[oid]++;
    }
    for (const auto &o : objects_) {
        Dictionary d;
        d["id"] = int32_t(o.id);
        d["name"] = String::utf8(o.name.c_str());
        d["visible"] = o.visible;
        d["locked"] = o.locked;
        d["group_id"] = o.group_id;
        d["count"] = int64_t(o.id < 64 ? counts[o.id] : 0);
        d["transform"] = mat16_to_transform3d(o.matrix);
        arr.push_back(d);
    }
    return arr;
}

int32_t SplatEditSession::create_object_from_selection(const String &p_name, bool p_duplicate_mode) {
    if (!has_asset() || objects_.size() >= splat::kMaxObjects) return -1;
    uint32_t new_id = 0;
    for (const auto &o : objects_) new_id = std::max(new_id, o.id + 1u);
    if (new_id >= splat::kMaxObjects) return -1;

    std::string before_meta = encode_meta_json();
    std::vector<HistoryDeltaItem> deltas;
    const uint32_t n_base = uint32_t(state_obj_.size());
    const uint32_t n_total = total_state_count();

    // Find primary source object transform (for clean split/duplicate inheritance when selection comes from a single object)
    int32_t single_src_oid = -2;
    for (uint32_t i = 0; i < n_total; ++i) {
        uint32_t st = get_state_at(i);
        if ((st & splat::FLAG_SELECTED) && !(st & splat::FLAG_DELETED)) {
            int32_t oid = int32_t((st >> 8u) & 0xFFFFu);
            if (single_src_oid == -2) single_src_oid = oid;
            else if (single_src_oid != oid) { single_src_oid = -1; break; }
        }
    }

    auto copy_src_mat = [&](SceneObjectRecord &rec) {
        if (single_src_oid >= 0) {
            for (const auto &o : objects_) {
                if (int32_t(o.id) == single_src_oid) {
                    std::memcpy(rec.matrix, o.matrix, sizeof(float) * 16);
                    rec.is_identity = o.is_identity;
                    break;
                }
            }
        }
    };

    if (!p_duplicate_mode) {
        for (uint32_t i = 0; i < n_total; ++i) {
            uint32_t st = get_state_at(i);
            if ((st & splat::FLAG_SELECTED) && !(st & splat::FLAG_DELETED)) {
                uint32_t ns = (st & 0xFF0000FFu) | (new_id << 8u);
                deltas.push_back({i, st, ns});
                set_state_at(i, ns);
            }
        }
        if (deltas.empty()) return -1;
    } else {
        std::vector<splat::SplatBaseGeom> dup;
        for (uint32_t i = 0; i < n_total; ++i) {
            uint32_t st = get_state_at(i);
            if ((st & splat::FLAG_SELECTED) && !(st & splat::FLAG_DELETED)) {
                const splat::SplatBaseGeom &g = (i < n_base) ? asset_->geom[i] : extra_splats_[i - n_base];
                dup.push_back(g);
                uint32_t ns = st & ~splat::FLAG_SELECTED;
                deltas.push_back({i, st, ns});
                set_state_at(i, ns);
            }
        }
        if (dup.empty()) return -1;
        uint32_t before_ex = uint32_t(extra_splats_.size());
        extra_splats_.insert(extra_splats_.end(), dup.begin(), dup.end());
        std::vector<uint32_t> dup_states(dup.size(), new_id << 8u);
        extra_state_obj_.insert(extra_state_obj_.end(), dup_states.begin(), dup_states.end());
        SceneObjectRecord rec;
        rec.id = new_id;
        rec.name = p_name.utf8().get_data();
        copy_src_mat(rec);
        objects_.push_back(rec);
        last_created_obj_id_ = int32_t(new_id);

        HistoryEntry he;
        he.label = "Duplicate Selection";
        he.group_tag = "scene";
        he.point_deltas = std::move(deltas);
        he.before_meta_json = before_meta;
        he.after_meta_json = encode_meta_json();
        he.before_extra_count = before_ex;
        he.after_extra_count = uint32_t(extra_splats_.size());
        he.added_extra_splats = std::move(dup);
        he.added_extra_states = std::move(dup_states);
        push_history(std::move(he));
        local_bounds_dirty_ = true;
        recompute_counts();
        state_revision_++;
        return int32_t(new_id);
    }

    SceneObjectRecord rec;
    rec.id = new_id;
    rec.name = p_name.utf8().get_data();
    copy_src_mat(rec);
    objects_.push_back(rec);
    last_created_obj_id_ = int32_t(new_id);

    HistoryEntry he;
    he.label = "Split Selection";
    he.group_tag = "scene";
    he.point_deltas = std::move(deltas);
    he.before_meta_json = before_meta;
    he.after_meta_json = encode_meta_json();
    push_history(std::move(he));
    local_bounds_dirty_ = true;
    recompute_counts();
    state_revision_++;
    return int32_t(new_id);
}

PackedInt32Array SplatEditSession::duplicate_objects(const PackedInt32Array &p_obj_ids, const String &p_label) {
    PackedInt32Array created;
    if (!has_asset() || p_obj_ids.is_empty()) return created;

    std::unordered_set<uint32_t> src_set;
    std::vector<SceneObjectRecord> src_recs;
    for (int64_t i = 0; i < p_obj_ids.size(); ++i) {
        uint32_t oid = uint32_t(std::max<int32_t>(0, p_obj_ids[i]));
        if (src_set.count(oid)) continue;
        for (const auto &o : objects_) {
            if (o.id == oid) {
                src_set.insert(oid);
                src_recs.push_back(o);
                break;
            }
        }
    }
    if (src_recs.empty()) return created;

    uint32_t next_id = 0;
    for (const auto &o : objects_) next_id = std::max(next_id, o.id + 1u);
    if (next_id + src_recs.size() > splat::kMaxObjects) return created;

    std::string before_meta = encode_meta_json();
    uint32_t before_ex = uint32_t(extra_splats_.size());

    uint32_t oid_map[splat::kMaxObjects];
    std::memset(oid_map, 0xFF, sizeof(oid_map));
    for (const auto &sr : src_recs) {
        if (sr.id >= splat::kMaxObjects) continue;
        uint32_t nid = next_id++;
        oid_map[sr.id] = nid;
        SceneObjectRecord nr = sr;
        nr.id = nid;
        nr.name = sr.name + " (Copy)";
        nr.local_bounds_valid = false;
        objects_.push_back(nr);
        created.push_back(int32_t(nid));
        last_created_obj_id_ = int32_t(nid);
    }

    std::vector<splat::SplatBaseGeom> added_geom;
    std::vector<uint32_t> added_st;
    const uint32_t n_base = uint32_t(state_obj_.size());
    for (uint32_t i = 0; i < n_base; ++i) {
        uint32_t st = state_obj_[i];
        if (st & splat::FLAG_DELETED) continue;
        uint32_t oid = (st >> 8u) & 0xFFFFu;
        if (oid < splat::kMaxObjects && oid_map[oid] < splat::kMaxObjects) {
            added_geom.push_back(asset_->geom[i]);
            added_st.push_back((st & (splat::FLAG_HIDDEN | splat::FLAG_LOCKED)) | (oid_map[oid] << 8u));
        }
    }
    for (uint32_t k = 0; k < before_ex; ++k) {
        uint32_t st = extra_state_obj_[k];
        if (st & splat::FLAG_DELETED) continue;
        uint32_t oid = (st >> 8u) & 0xFFFFu;
        if (oid < splat::kMaxObjects && oid_map[oid] < splat::kMaxObjects) {
            added_geom.push_back(extra_splats_[k]);
            added_st.push_back((st & (splat::FLAG_HIDDEN | splat::FLAG_LOCKED)) | (oid_map[oid] << 8u));
        }
    }

    if (added_geom.empty()) {
        // Roll back object records if empty
        objects_.resize(objects_.size() - size_t(created.size()));
        return PackedInt32Array();
    }

    extra_splats_.insert(extra_splats_.end(), added_geom.begin(), added_geom.end());
    extra_state_obj_.insert(extra_state_obj_.end(), added_st.begin(), added_st.end());

    HistoryEntry he;
    std::string lbl = p_label.utf8().get_data();
    he.label = lbl.empty() ? "Duplicate Objects" : lbl;
    he.group_tag = "scene";
    he.before_meta_json = std::move(before_meta);
    he.after_meta_json = encode_meta_json();
    he.before_extra_count = before_ex;
    he.after_extra_count = uint32_t(extra_splats_.size());
    he.added_extra_splats = std::move(added_geom);
    he.added_extra_states = std::move(added_st);
    push_history(std::move(he));
    local_bounds_dirty_ = true;
    recompute_counts();
    state_revision_++;
    return created;
}

bool SplatEditSession::rename_object(int32_t p_obj_id, const String &p_name) {
    for (auto &o : objects_) {
        if (int32_t(o.id) == p_obj_id) {
            std::string ns = p_name.utf8().get_data();
            if (ns == o.name) return true;
            std::string before = encode_meta_json();
            o.name = ns;
            HistoryEntry he;
            he.label = "Rename Object"; he.group_tag = "scene";
            he.before_meta_json = before; he.after_meta_json = encode_meta_json();
            push_history(std::move(he));
            return true;
        }
    }
    return false;
}

bool SplatEditSession::set_object_visible(int32_t p_obj_id, bool p_visible) {
    for (auto &o : objects_) {
        if (int32_t(o.id) == p_obj_id) {
            if (o.visible == p_visible) return true;
            std::string before = encode_meta_json();
            o.visible = p_visible;
            HistoryEntry he;
            he.label = "Toggle Object Visibility"; he.group_tag = "visibility";
            he.before_meta_json = before; he.after_meta_json = encode_meta_json();
            push_history(std::move(he));
            state_revision_++;
            return true;
        }
    }
    return false;
}

bool SplatEditSession::set_objects_visible_batch(const PackedInt32Array &p_obj_ids, const PackedByteArray &p_vis_flags, const String &p_label) {
    if (p_obj_ids.is_empty() || p_obj_ids.size() != p_vis_flags.size()) return false;
    std::string before = encode_meta_json();
    bool any_changed = false;
    for (int64_t i = 0; i < p_obj_ids.size(); ++i) {
        int32_t oid = p_obj_ids[i];
        bool v = p_vis_flags[i] != 0;
        for (auto &o : objects_) {
            if (int32_t(o.id) == oid && o.visible != v) {
                o.visible = v;
                any_changed = true;
                break;
            }
        }
    }
    if (!any_changed) return false;
    HistoryEntry he;
    std::string lbl = p_label.utf8().get_data();
    he.label = lbl.empty() ? "Toggle Visibility" : lbl;
    he.group_tag = "visibility";
    he.before_meta_json = std::move(before);
    he.after_meta_json = encode_meta_json();
    push_history(std::move(he));
    state_revision_++;
    return true;
}

bool SplatEditSession::set_object_locked(int32_t p_obj_id, bool p_locked) {
    for (auto &o : objects_) {
        if (int32_t(o.id) == p_obj_id) {
            o.locked = p_locked;
            return true;
        }
    }
    return false;
}

bool SplatEditSession::set_object_transform(int32_t p_obj_id, const Transform3D &p_xform, bool p_record_undo, const String &p_label) {
    for (auto &o : objects_) {
        if (int32_t(o.id) == p_obj_id) {
            std::string before = p_record_undo ? encode_meta_json() : "";
            transform3d_to_mat16(p_xform, o.matrix);
            o.is_identity = is_identity_mat(o.matrix);
            if (p_record_undo) {
                std::string after = encode_meta_json();
                if (after != before) {
                    HistoryEntry he;
                    std::string lbl = p_label.utf8().get_data();
                    he.label = lbl.empty() ? "Transform Object" : lbl;
                    he.group_tag = "transform";
                    he.before_meta_json = std::move(before);
                    he.after_meta_json = std::move(after);
                    push_history(std::move(he));
                }
            }
            state_revision_++;
            return true;
        }
    }
    return false;
}

bool SplatEditSession::set_objects_transforms_batch(const PackedInt32Array &p_obj_ids, const Array &p_xforms, bool p_record_undo, const String &p_label) {
    if (p_obj_ids.is_empty() || p_obj_ids.size() != p_xforms.size()) return false;
    std::string before = p_record_undo ? encode_meta_json() : "";
    bool any = false;
    for (int64_t i = 0; i < p_obj_ids.size(); ++i) {
        int32_t oid = p_obj_ids[i];
        Transform3D xf = p_xforms[i];
        for (auto &o : objects_) {
            if (int32_t(o.id) == oid) {
                transform3d_to_mat16(xf, o.matrix);
                o.is_identity = is_identity_mat(o.matrix);
                any = true;
                break;
            }
        }
    }
    if (!any) return false;
    if (p_record_undo) {
        std::string after = encode_meta_json();
        if (after != before) {
            HistoryEntry he;
            std::string lbl = p_label.utf8().get_data();
            he.label = lbl.empty() ? "Transform Objects" : lbl;
            he.group_tag = "transform";
            he.before_meta_json = std::move(before);
            he.after_meta_json = std::move(after);
            push_history(std::move(he));
        }
    }
    state_revision_++;
    return true;
}

Transform3D SplatEditSession::get_object_transform(int32_t p_obj_id) const {
    for (const auto &o : objects_) {
        if (int32_t(o.id) == p_obj_id) return mat16_to_transform3d(o.matrix);
    }
    return Transform3D();
}

bool SplatEditSession::merge_objects(const PackedInt32Array &p_obj_ids, const String &p_merged_name) {
    if (p_obj_ids.size() < 2) return false;
    uint32_t target_id = uint32_t(p_obj_ids[0]);
    const SceneObjectRecord *target_rec = nullptr;
    for (const auto &o : objects_) {
        if (o.id == target_id) { target_rec = &o; break; }
    }
    if (!target_rec) return false;
    Transform3D inv_target = mat16_to_transform3d(target_rec->matrix).affine_inverse();

    std::unordered_set<uint32_t> absorb;
    float rel_mats[splat::kMaxObjects][16];
    bool rel_non_id[splat::kMaxObjects] = {};
    for (uint32_t k = 0; k < splat::kMaxObjects; ++k) splat::identity_mat4(rel_mats[k]);

    for (int64_t i = 1; i < p_obj_ids.size(); ++i) {
        uint32_t sid = uint32_t(p_obj_ids[i]);
        if (sid == target_id || sid >= splat::kMaxObjects) continue;
        for (const auto &o : objects_) {
            if (o.id == sid) {
                absorb.insert(sid);
                Transform3D rel = inv_target * mat16_to_transform3d(o.matrix);
                transform3d_to_mat16(rel, rel_mats[sid]);
                rel_non_id[sid] = !is_identity_mat(rel_mats[sid]);
                break;
            }
        }
    }
    if (absorb.empty()) return false;

    std::string before = encode_meta_json();
    uint32_t before_ex = uint32_t(extra_splats_.size());
    std::vector<HistoryDeltaItem> deltas;
    std::vector<splat::SplatBaseGeom> baked_extra;
    std::vector<uint32_t> baked_states;

    const uint32_t n_base = uint32_t(state_obj_.size());
    for (uint32_t i = 0; i < n_base; ++i) {
        uint32_t st = state_obj_[i];
        uint32_t oid = (st >> 8u) & 0xFFFFu;
        if (!absorb.count(oid)) continue;
        if (rel_non_id[oid]) {
            if (!(st & splat::FLAG_DELETED)) {
                baked_extra.push_back(bake_mat16_into_splat(asset_->geom[i], rel_mats[oid]));
                baked_states.push_back((st & 0xFFu) | (target_id << 8u));
                uint32_t ns = (st & ~splat::FLAG_SELECTED) | splat::FLAG_DELETED;
                deltas.push_back({i, st, ns});
                state_obj_[i] = ns;
            }
        } else {
            uint32_t ns = (st & 0xFF0000FFu) | (target_id << 8u);
            deltas.push_back({i, st, ns});
            state_obj_[i] = ns;
        }
    }
    for (uint32_t k = 0; k < before_ex; ++k) {
        uint32_t st = extra_state_obj_[k];
        uint32_t oid = (st >> 8u) & 0xFFFFu;
        if (!absorb.count(oid)) continue;
        if (rel_non_id[oid]) {
            if (!(st & splat::FLAG_DELETED)) {
                baked_extra.push_back(bake_mat16_into_splat(extra_splats_[k], rel_mats[oid]));
                baked_states.push_back((st & 0xFFu) | (target_id << 8u));
                uint32_t ns = (st & ~splat::FLAG_SELECTED) | splat::FLAG_DELETED;
                deltas.push_back({n_base + k, st, ns});
                extra_state_obj_[k] = ns;
            }
        } else {
            uint32_t ns = (st & 0xFF0000FFu) | (target_id << 8u);
            deltas.push_back({n_base + k, st, ns});
            extra_state_obj_[k] = ns;
        }
    }

    if (!baked_extra.empty()) {
        extra_splats_.insert(extra_splats_.end(), baked_extra.begin(), baked_extra.end());
        extra_state_obj_.insert(extra_state_obj_.end(), baked_states.begin(), baked_states.end());
    }

    objects_.erase(std::remove_if(objects_.begin(), objects_.end(), [&](const SceneObjectRecord &o) {
        return absorb.count(o.id) > 0;
    }), objects_.end());
    for (auto &o : objects_) {
        if (o.id == target_id && !p_merged_name.is_empty()) o.name = p_merged_name.utf8().get_data();
    }

    HistoryEntry he;
    he.label = "Merge Objects"; he.group_tag = "scene";
    he.point_deltas = std::move(deltas);
    he.before_meta_json = std::move(before);
    he.after_meta_json = encode_meta_json();
    he.before_extra_count = before_ex;
    he.after_extra_count = uint32_t(extra_splats_.size());
    he.added_extra_splats = std::move(baked_extra);
    he.added_extra_states = std::move(baked_states);
    push_history(std::move(he));
    local_bounds_dirty_ = true;
    recompute_counts();
    state_revision_++;
    return true;
}

bool SplatEditSession::delete_object(int32_t p_obj_id) {
    PackedInt32Array one;
    one.push_back(p_obj_id);
    return delete_objects_batch(one);
}

bool SplatEditSession::delete_objects_batch(const PackedInt32Array &p_obj_ids) {
    if (objects_.size() <= 1 || p_obj_ids.is_empty()) return false;
    std::unordered_set<uint32_t> del_set;
    for (int64_t i = 0; i < p_obj_ids.size(); ++i) {
        if (p_obj_ids[i] >= 0) del_set.insert(uint32_t(p_obj_ids[i]));
    }
    // Always preserve at least 1 surviving scene object
    size_t matching = 0;
    for (const auto &o : objects_) if (del_set.count(o.id)) matching++;
    if (matching == 0 || matching >= objects_.size()) {
        // Keep the first object in the scene if user tried to delete all
        if (matching >= objects_.size() && !objects_.empty()) {
            del_set.erase(objects_.front().id);
            matching = 0;
            for (const auto &o : objects_) if (del_set.count(o.id)) matching++;
        }
        if (matching == 0) return false;
    }

    std::string before = encode_meta_json();
    std::vector<HistoryDeltaItem> deltas;
    const uint32_t n_total = total_state_count();
    for (uint32_t i = 0; i < n_total; ++i) {
        uint32_t st = get_state_at(i);
        uint32_t oid = (st >> 8u) & 0xFFFFu;
        if (del_set.count(oid) && !(st & splat::FLAG_DELETED)) {
            uint32_t ns = (st & ~splat::FLAG_SELECTED) | splat::FLAG_DELETED;
            deltas.push_back({i, st, ns});
            set_state_at(i, ns);
        }
    }
    objects_.erase(std::remove_if(objects_.begin(), objects_.end(), [&](const SceneObjectRecord &o) {
        return del_set.count(o.id) > 0;
    }), objects_.end());

    // Prune now-empty object groups
    obj_groups_.erase(std::remove_if(obj_groups_.begin(), obj_groups_.end(), [&](const SceneObjectGroup &g) {
        for (const auto &o : objects_) if (o.group_id == g.id) return false;
        return true;
    }), obj_groups_.end());

    HistoryEntry he;
    he.label = (matching > 1) ? "Delete Objects" : "Delete Object";
    he.group_tag = "scene";
    he.point_deltas = std::move(deltas);
    he.before_meta_json = std::move(before);
    he.after_meta_json = encode_meta_json();
    push_history(std::move(he));
    local_bounds_dirty_ = true;
    recompute_counts();
    state_revision_++;
    return true;
}

int32_t SplatEditSession::select_object_points(int32_t p_obj_id, int32_t p_bool_op) {
    std::vector<HistoryDeltaItem> deltas;
    const uint32_t n_total = total_state_count();
    for (uint32_t i = 0; i < n_total; ++i) {
        uint32_t st = get_state_at(i);
        if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN)) continue;
        bool hit = (int32_t((st >> 8u) & 0xFFFFu) == p_obj_id);
        bool was = (st & splat::FLAG_SELECTED) != 0u;
        bool now = (p_bool_op == 0) ? hit : ((p_bool_op == 1) ? (was || hit) : (was && !hit));
        if (now != was) {
            uint32_t ns = now ? (st | splat::FLAG_SELECTED) : (st & ~splat::FLAG_SELECTED);
            deltas.push_back({i, st, ns});
            set_state_at(i, ns);
        }
    }
    int32_t ch = int32_t(deltas.size());
    if (ch > 0) push_external_deltas(std::move(deltas), "Select Object", "select");
    return ch;
}

bool SplatEditSession::reorder_object(int32_t p_obj_id, int32_t p_target_index) {
    int32_t src_idx = -1;
    for (size_t i = 0; i < objects_.size(); ++i) {
        if (int32_t(objects_[i].id) == p_obj_id) { src_idx = int32_t(i); break; }
    }
    if (src_idx < 0) return false;
    int32_t dst_idx = std::clamp(p_target_index, 0, int32_t(objects_.size()) - 1);
    if (src_idx == dst_idx) return false;
    std::string before = encode_meta_json();
    SceneObjectRecord rec = objects_[size_t(src_idx)];
    objects_.erase(objects_.begin() + src_idx);
    objects_.insert(objects_.begin() + dst_idx, rec);
    HistoryEntry he;
    he.label = "Reorder Object"; he.group_tag = "scene";
    he.before_meta_json = std::move(before); he.after_meta_json = encode_meta_json();
    push_history(std::move(he));
    return true;
}

// ============================================================================
// Scene Object Groups
// ============================================================================
Array SplatEditSession::get_object_groups() const {
    Array arr;
    for (const auto &g : obj_groups_) {
        Dictionary d;
        d["id"] = g.id;
        d["name"] = String::utf8(g.name.c_str());
        d["visible"] = g.visible;
        d["collapsed"] = g.collapsed;
        arr.push_back(d);
    }
    return arr;
}

int32_t SplatEditSession::create_object_group(const PackedInt32Array &p_obj_ids, const String &p_name) {
    if (p_obj_ids.is_empty()) return -1;
    std::unordered_set<uint32_t> id_set;
    for (int64_t i = 0; i < p_obj_ids.size(); ++i) {
        if (p_obj_ids[i] >= 0) id_set.insert(uint32_t(p_obj_ids[i]));
    }
    bool any = false;
    for (const auto &o : objects_) if (id_set.count(o.id)) { any = true; break; }
    if (!any) return -1;

    std::string before = encode_meta_json();
    SceneObjectGroup g;
    g.id = next_obj_group_id_++;
    g.name = p_name.is_empty() ? ("物体组 " + std::to_string(g.id)) : p_name.utf8().get_data();
    g.visible = true;
    g.collapsed = false;
    obj_groups_.push_back(g);
    for (auto &o : objects_) {
        if (id_set.count(o.id)) o.group_id = g.id;
    }
    HistoryEntry he;
    he.label = "Group Objects"; he.group_tag = "scene";
    he.before_meta_json = std::move(before); he.after_meta_json = encode_meta_json();
    push_history(std::move(he));
    return g.id;
}

bool SplatEditSession::ungroup_object_group(int32_t p_group_id) {
    auto it = std::find_if(obj_groups_.begin(), obj_groups_.end(), [&](const SceneObjectGroup &g) { return g.id == p_group_id; });
    if (it == obj_groups_.end()) return false;
    std::string before = encode_meta_json();
    for (auto &o : objects_) {
        if (o.group_id == p_group_id) o.group_id = -1;
    }
    obj_groups_.erase(it);
    HistoryEntry he;
    he.label = "Ungroup Objects"; he.group_tag = "scene";
    he.before_meta_json = std::move(before); he.after_meta_json = encode_meta_json();
    push_history(std::move(he));
    return true;
}

bool SplatEditSession::rename_object_group(int32_t p_group_id, const String &p_name) {
    for (auto &g : obj_groups_) {
        if (g.id == p_group_id) {
            std::string ns = p_name.utf8().get_data();
            if (ns == g.name) return true;
            std::string before = encode_meta_json();
            g.name = ns;
            HistoryEntry he;
            he.label = "Rename Group"; he.group_tag = "scene";
            he.before_meta_json = std::move(before); he.after_meta_json = encode_meta_json();
            push_history(std::move(he));
            return true;
        }
    }
    return false;
}

bool SplatEditSession::set_object_group_visible(int32_t p_group_id, bool p_visible) {
    for (auto &g : obj_groups_) {
        if (g.id == p_group_id) {
            std::string before = encode_meta_json();
            g.visible = p_visible;
            for (auto &o : objects_) {
                if (o.group_id == p_group_id) o.visible = p_visible;
            }
            HistoryEntry he;
            he.label = "Toggle Group Visibility"; he.group_tag = "visibility";
            he.before_meta_json = std::move(before); he.after_meta_json = encode_meta_json();
            push_history(std::move(he));
            state_revision_++;
            return true;
        }
    }
    return false;
}

bool SplatEditSession::set_object_group_collapsed(int32_t p_group_id, bool p_collapsed) {
    for (auto &g : obj_groups_) {
        if (g.id == p_group_id) { g.collapsed = p_collapsed; return true; }
    }
    return false;
}

bool SplatEditSession::delete_object_group(int32_t p_group_id) {
    PackedInt32Array members;
    for (const auto &o : objects_) {
        if (o.group_id == p_group_id) members.push_back(int32_t(o.id));
    }
    if (members.is_empty()) return ungroup_object_group(p_group_id);
    if (size_t(members.size()) >= objects_.size()) {
        // Cannot delete all objects in scene — ungroup instead so at least 1 remains
        return false;
    }
    return delete_objects_batch(members);
}

bool SplatEditSession::move_object_to_group(int32_t p_obj_id, int32_t p_group_id) {
    if (p_group_id >= 0) {
        bool exists = false;
        for (const auto &g : obj_groups_) if (g.id == p_group_id) { exists = true; break; }
        if (!exists) return false;
    }
    for (auto &o : objects_) {
        if (int32_t(o.id) == p_obj_id) {
            if (o.group_id == p_group_id) return true;
            std::string before = encode_meta_json();
            o.group_id = p_group_id;
            HistoryEntry he;
            he.label = "Move Object To Group"; he.group_tag = "scene";
            he.before_meta_json = std::move(before); he.after_meta_json = encode_meta_json();
            push_history(std::move(he));
            return true;
        }
    }
    return false;
}

int32_t SplatEditSession::append_inpaint_splats(
    const PackedVector3Array &p_positions,
    const PackedColorArray &p_colors,
    const PackedVector3Array &p_scales,
    const PackedFloat32Array &p_quats_xyzw,
    const String &p_label,
    const String &p_object_name) {
    const int64_t n = p_positions.size();
    if (n <= 0 || p_colors.size() < n || p_scales.size() < n || p_quats_xyzw.size() < n * 4) return 0;

    std::string before_meta;
    uint32_t target_obj_id = 0u;
    if (!p_object_name.is_empty() && objects_.size() < 64u) {
        before_meta = encode_meta_json();
        uint32_t next_id = 1u;
        for (const auto &o : objects_) {
            if (o.id >= next_id) next_id = o.id + 1u;
        }
        if (next_id < 64u) {
            target_obj_id = next_id;
            SceneObjectRecord rec;
            rec.id = target_obj_id;
            rec.name = p_object_name.utf8().get_data();
            rec.visible = true;
            objects_.push_back(rec);
            last_created_obj_id_ = int32_t(target_obj_id);
        }
    }

    uint32_t before_ex = uint32_t(extra_splats_.size());
    std::vector<splat::SplatBaseGeom> added;
    added.reserve(static_cast<size_t>(n));
    for (int64_t i = 0; i < n; ++i) {
        Vector3 p = p_positions[i];
        Color c = p_colors[i];
        Vector3 s = p_scales[i];
        float qx = p_quats_xyzw[i * 4 + 0];
        float qy = p_quats_xyzw[i * 4 + 1];
        float qz = p_quats_xyzw[i * 4 + 2];
        float qw = p_quats_xyzw[i * 4 + 3];
        added.push_back(splat::SplatBaseGeom{
            p.x, p.y, p.z,
            splat::pack_rgba8(c.r, c.g, c.b, c.a),
            splat::pack_half2f(s.x, s.y),
            splat::pack_half2f(s.z, qw),
            splat::pack_half2f(qx, qy),
            splat::pack_half2(splat::float_to_half(qz), 0u)
        });
    }
    std::vector<uint32_t> added_st(added.size(), target_obj_id << 8u);
    extra_splats_.insert(extra_splats_.end(), added.begin(), added.end());
    extra_state_obj_.insert(extra_state_obj_.end(), added_st.begin(), added_st.end());

    HistoryEntry he;
    he.label = p_label.utf8().get_data();
    he.group_tag = "inpaint";
    if (!before_meta.empty()) {
        he.before_meta_json = std::move(before_meta);
        he.after_meta_json = encode_meta_json();
    }
    he.before_extra_count = before_ex;
    he.after_extra_count = uint32_t(extra_splats_.size());
    he.added_extra_splats = std::move(added);
    he.added_extra_states = std::move(added_st);
    push_history(std::move(he));
    local_bounds_dirty_ = true;
    recompute_counts();
    state_revision_++;
    return int32_t(n);
}

void SplatEditSession::set_volumes_json(const String &p_json, bool p_record_undo, const String &p_label) {
    std::string next = p_json.utf8().get_data();
    if (next == volumes_json_) return;
    if (p_record_undo) {
        std::string before = encode_meta_json();
        volumes_json_ = next;
        HistoryEntry he;
        he.label = p_label.utf8().get_data(); he.group_tag = "volume";
        he.before_meta_json = before; he.after_meta_json = encode_meta_json();
        push_history(std::move(he));
    } else {
        volumes_json_ = next;
    }
}
String SplatEditSession::get_volumes_json() const { return String::utf8(volumes_json_.c_str()); }

void SplatEditSession::set_color_grade_json(const String &p_json, bool p_record_undo, const String &p_label) {
    std::string next = p_json.utf8().get_data();
    if (next == color_grade_json_) return;
    if (p_record_undo) {
        std::string before = encode_meta_json();
        color_grade_json_ = next;
        HistoryEntry he;
        he.label = p_label.utf8().get_data(); he.group_tag = "color";
        he.before_meta_json = before; he.after_meta_json = encode_meta_json();
        push_history(std::move(he));
    } else {
        color_grade_json_ = next;
    }
}
String SplatEditSession::get_color_grade_json() const { return String::utf8(color_grade_json_.c_str()); }
void SplatEditSession::set_measure_scale_json(const String &p_json, bool p_record_undo, const String &p_label) {
    std::string next = p_json.utf8().get_data();
    if (next == measure_scale_json_) return;
    if (p_record_undo) {
        std::string before = encode_meta_json();
        measure_scale_json_ = next;
        HistoryEntry he;
        he.label = p_label.utf8().get_data(); he.group_tag = "measure";
        he.before_meta_json = before; he.after_meta_json = encode_meta_json();
        push_history(std::move(he));
    } else {
        measure_scale_json_ = next;
    }
}
String SplatEditSession::get_measure_scale_json() const { return String::utf8(measure_scale_json_.c_str()); }
void SplatEditSession::set_measure_state_json(const String &p_json, bool p_record_undo, const String &p_label) {
    std::string next = p_json.utf8().get_data();
    if (next == measure_state_json_) return;
    if (p_record_undo) {
        std::string before = encode_meta_json();
        measure_state_json_ = next;
        HistoryEntry he;
        he.label = p_label.utf8().get_data(); he.group_tag = "measure";
        he.before_meta_json = before; he.after_meta_json = encode_meta_json();
        push_history(std::move(he));
    } else {
        measure_state_json_ = next;
    }
}
String SplatEditSession::get_measure_state_json() const { return String::utf8(measure_state_json_.c_str()); }
void SplatEditSession::set_camera_track_json(const String &p_json) { camera_track_json_ = p_json.utf8().get_data(); }
String SplatEditSession::get_camera_track_json() const { return String::utf8(camera_track_json_.c_str()); }

String SplatEditSession::snapshot_meta_json() const {
    return String::utf8(encode_meta_json().c_str());
}

bool SplatEditSession::commit_meta_snapshot(const String &p_before_meta_json, const String &p_label, const String &p_group_tag) {
    std::string before = p_before_meta_json.utf8().get_data();
    std::string after = encode_meta_json();
    if (before.empty() || before == after) return false;
    HistoryEntry he;
    std::string lbl = p_label.utf8().get_data();
    std::string tag = p_group_tag.utf8().get_data();
    he.label = lbl.empty() ? "Edit" : lbl;
    he.group_tag = tag.empty() ? he.label : tag;
    he.before_meta_json = std::move(before);
    he.after_meta_json = std::move(after);
    push_history(std::move(he));
    return true;
}

std::string SplatEditSession::encode_meta_json() const {
    Dictionary d;
    Array objs;
    for (const auto &o : objects_) {
        Dictionary od;
        od["id"] = int32_t(o.id);
        od["name"] = String::utf8(o.name.c_str());
        od["visible"] = o.visible;
        od["locked"] = o.locked;
        od["group_id"] = o.group_id;
        od["matrix"] = mat16_to_array(o.matrix);
        objs.push_back(od);
    }
    d["objects"] = objs;
    Array grps;
    for (const auto &g : obj_groups_) {
        Dictionary gd;
        gd["id"] = g.id;
        gd["name"] = String::utf8(g.name.c_str());
        gd["visible"] = g.visible;
        gd["collapsed"] = g.collapsed;
        grps.push_back(gd);
    }
    d["obj_groups"] = grps;
    d["next_obj_group_id"] = next_obj_group_id_;
    d["volumes"] = String::utf8(volumes_json_.c_str());
    d["color_grade"] = String::utf8(color_grade_json_.c_str());
    d["measure_scale"] = String::utf8(measure_scale_json_.c_str());
    d["measure_state"] = String::utf8(measure_state_json_.c_str());
    return JSON::stringify(d).utf8().get_data();
}

void SplatEditSession::apply_meta_json(const std::string &json_str) {
    if (json_str.empty()) return;
    Variant v = JSON::parse_string(String::utf8(json_str.c_str()));
    if (v.get_type() != Variant::DICTIONARY) return;
    Dictionary d = v;
    if (d.has("objects")) {
        Array objs = d["objects"];
        objects_.clear();
        for (int64_t i = 0; i < objs.size(); ++i) {
            Dictionary od = objs[i];
            SceneObjectRecord r;
            r.id = uint32_t(int32_t(od.get("id", 0)));
            r.name = String(od.get("name", "Object")).utf8().get_data();
            r.visible = bool(od.get("visible", true));
            r.locked = bool(od.get("locked", false));
            r.group_id = int32_t(od.get("group_id", -1));
            array_to_mat16(od.get("matrix", Array()), r.matrix);
            r.is_identity = is_identity_mat(r.matrix);
            objects_.push_back(r);
        }
    }
    if (d.has("obj_groups") && d["obj_groups"].get_type() == Variant::ARRAY) {
        Array grps = d["obj_groups"];
        obj_groups_.clear();
        for (int64_t i = 0; i < grps.size(); ++i) {
            if (grps[i].get_type() != Variant::DICTIONARY) continue;
            Dictionary gd = grps[i];
            SceneObjectGroup g;
            g.id = int32_t(gd.get("id", 0));
            g.name = String(gd.get("name", "物体组")).utf8().get_data();
            g.visible = bool(gd.get("visible", true));
            g.collapsed = bool(gd.get("collapsed", false));
            obj_groups_.push_back(g);
        }
        next_obj_group_id_ = int32_t(d.get("next_obj_group_id", int32_t(obj_groups_.size()) + 1));
    }
    if (d.has("volumes")) volumes_json_ = String(d["volumes"]).utf8().get_data();
    if (d.has("color_grade")) color_grade_json_ = String(d["color_grade"]).utf8().get_data();
    if (d.has("measure_scale")) measure_scale_json_ = String(d["measure_scale"]).utf8().get_data();
    if (d.has("measure_state")) measure_state_json_ = String(d["measure_state"]).utf8().get_data();
    local_bounds_dirty_ = true;
}

bool SplatEditSession::can_undo() const { return history_cursor_ > 0; }
bool SplatEditSession::can_redo() const { return history_cursor_ < int32_t(history_.size()); }

Dictionary SplatEditSession::undo() {
    Dictionary res;
    if (!can_undo()) { res["ok"] = false; return res; }
    history_cursor_--;
    const HistoryEntry &he = history_[history_cursor_];
    for (auto it = he.point_deltas.rbegin(); it != he.point_deltas.rend(); ++it) {
        set_state_at(it->src_idx, it->before_state);
    }
    if (!he.before_meta_json.empty()) apply_meta_json(he.before_meta_json);
    if (he.after_extra_count != he.before_extra_count && he.before_extra_count <= extra_splats_.size()) {
        extra_splats_.resize(he.before_extra_count);
        if (he.before_extra_count <= extra_state_obj_.size()) {
            extra_state_obj_.resize(he.before_extra_count);
        }
    }
    local_bounds_dirty_ = true;
    recompute_counts();
    state_revision_++;
    res["ok"] = true;
    res["label"] = String::utf8(he.label.c_str());
    res["cursor"] = history_cursor_;
    return res;
}

Dictionary SplatEditSession::redo() {
    Dictionary res;
    if (!can_redo()) { res["ok"] = false; return res; }
    const HistoryEntry &he = history_[history_cursor_];
    if (!he.added_extra_splats.empty() && extra_splats_.size() == he.before_extra_count) {
        extra_splats_.insert(extra_splats_.end(), he.added_extra_splats.begin(), he.added_extra_splats.end());
        if (he.added_extra_states.size() == he.added_extra_splats.size()) {
            extra_state_obj_.insert(extra_state_obj_.end(), he.added_extra_states.begin(), he.added_extra_states.end());
        } else {
            extra_state_obj_.insert(extra_state_obj_.end(), he.added_extra_splats.size(), 0u);
        }
    }
    for (const auto &d : he.point_deltas) {
        set_state_at(d.src_idx, d.after_state);
    }
    if (!he.after_meta_json.empty()) apply_meta_json(he.after_meta_json);
    history_cursor_++;
    local_bounds_dirty_ = true;
    recompute_counts();
    state_revision_++;
    res["ok"] = true;
    res["label"] = String::utf8(he.label.c_str());
    res["cursor"] = history_cursor_;
    return res;
}

Array SplatEditSession::get_history_list() const {
    Array arr;
    for (size_t i = 0; i < history_.size(); ++i) {
        Dictionary d;
        d["index"] = int32_t(i + 1);
        d["label"] = String::utf8(history_[i].label.c_str());
        d["group_tag"] = String::utf8(history_[i].group_tag.c_str());
        d["delta_count"] = int64_t(history_[i].point_deltas.size());
        d["is_current"] = (int32_t(i + 1) == history_cursor_);
        d["is_future"] = (int32_t(i + 1) > history_cursor_);
        arr.push_back(d);
    }
    return arr;
}

int32_t SplatEditSession::get_history_cursor() const { return history_cursor_; }

bool SplatEditSession::jump_to_history(int32_t p_target_cursor) {
    p_target_cursor = std::clamp(p_target_cursor, 0, int32_t(history_.size()));
    while (history_cursor_ > p_target_cursor) undo();
    while (history_cursor_ < p_target_cursor) redo();
    return true;
}

void SplatEditSession::clear_history() {
    history_.clear();
    history_cursor_ = 0;
}

// ============================================================================
// Full v1-v4 Non-Destructive Recipe Codec + 3 Safety Guards (M0.4)
// ============================================================================
Dictionary SplatEditSession::inspect_recipe_json(const String &p_json) const {
    Dictionary res;
    String clean = p_json;
    if (clean.length() > 0 && clean[0] == 0xFEFF) clean = clean.substr(1);
    Variant v = JSON::parse_string(clean);
    if (v.get_type() != Variant::DICTIONARY) {
        res["supported"] = false; res["read_only"] = true; res["version"] = 0; res["kind"] = "invalid";
        res["warnings"] = Array();
        return res;
    }
    Dictionary r = v;
    int32_t ver = int32_t(r.get("version", 0));
    String cs = String(r.get("coordSystem", ""));
    bool inferred_zup = cs.is_empty();
    if (inferred_zup) cs = "z-up";

    Array warnings;
    if ((ver >= 1 && ver <= 4) && cs != "y-up" && cs != "z-up") {
        res["supported"] = false; res["read_only"] = true; res["version"] = ver;
        res["kind"] = "unsupported-coord-system"; res["coordSystem"] = cs;
        warnings.push_back("Unrecognized coordSystem: " + cs);
        res["warnings"] = warnings;
        return res;
    }
    if (ver < 1 || ver > 4) {
        res["supported"] = false; res["read_only"] = true; res["version"] = ver;
        res["kind"] = "unsupported";
        warnings.push_back("Unsupported future recipe version: " + String::num_int64(ver));
        res["warnings"] = warnings;
        return res;
    }
    res["supported"] = true;
    res["read_only"] = false;
    res["version"] = ver;
    res["coordSystem"] = cs;
    res["inferred_coord"] = inferred_zup;
    res["kind"] = (ver == 4) ? "resplat-v4" : ((ver == 3) ? "native-v3" : "legacy-v1-v2");
    if (ver == 4) warnings.push_back("Loaded v4 recipe; preserved as v4 without silent downgrade.");
    res["warnings"] = warnings;
    return res;
}

Dictionary SplatEditSession::load_recipe_file(const String &p_recipe_path, bool p_strict_source_check) {
    Dictionary res;
    Ref<FileAccess> fa = FileAccess::open(p_recipe_path, FileAccess::READ);
    if (fa.is_null()) {
        res["ok"] = false;
        res["error_code"] = "RECIPE_OPEN_FAILED";
        res["error"] = "Cannot open recipe file: " + p_recipe_path;
        return res;
    }
    String txt = fa->get_as_text();
    fa->close();
    return load_recipe_json(txt, p_strict_source_check);
}

Dictionary SplatEditSession::load_recipe_json(const String &p_json, bool p_strict_source_check) {
    Dictionary res;
    if (!has_asset()) {
        res["ok"] = false; res["error_code"] = "NO_ASSET"; res["error"] = "Load a 3DGS asset before loading a recipe.";
        return res;
    }

    Dictionary compat = inspect_recipe_json(p_json);
    preserved_version_ = int32_t(compat.get("version", 0));
    preserved_supported_ = bool(compat.get("supported", false));
    preserved_coord_system_ = String(compat.get("coordSystem", "y-up")).utf8().get_data();
    preserved_original_json_ = p_json.utf8().get_data();

    if (!preserved_supported_) {
        res["ok"] = false;
        res["error_code"] = "UNSUPPORTED_RECIPE_VERSION";
        res["read_only"] = true;
        res["compatibility"] = compat;
        return res;
    }

    String clean = p_json;
    if (clean.length() > 0 && clean[0] == 0xFEFF) clean = clean.substr(1);
    Dictionary recipe = JSON::parse_string(clean);

    // SAFETY GUARD #1: Source Asset Replaced / Version Mismatch check BEFORE mutating any indices!
    if (p_strict_source_check && recipe.has("assetBindings")) {
        Dictionary bindings = recipe["assetBindings"];
        Array keys = bindings.keys();
        for (int64_t i = 0; i < keys.size(); ++i) {
            Dictionary b = bindings[keys[i]];
            String b_sha = String(b.get("sha256", ""));
            int64_t b_cnt = int64_t(b.get("pointCount", -1));
            if (b_cnt >= 0 && uint32_t(b_cnt) != asset_->point_count) {
                res["ok"] = false;
                res["error_code"] = "ASSET_VERSION_MISMATCH";
                res["error"] = "Source asset point count mismatch (source file may have been replaced).";
                return res;
            }
            if (!b_sha.is_empty() && !asset_->sha256.empty() && b_sha != String::utf8(asset_->sha256.c_str())) {
                res["ok"] = false;
                res["error_code"] = "ASSET_VERSION_MISMATCH";
                res["error"] = "Source asset SHA-256 mismatch (source file was replaced or modified).";
                return res;
            }
        }
    }

    // Reset current state cleanly before applying recipe
    state_obj_.assign(asset_->point_count, 0u);
    extra_splats_.clear();
    extra_state_obj_.clear();
    obj_groups_.clear();
    next_obj_group_id_ = 1;
    uint32_t applied_deleted = 0;
    uint32_t migrated_cylinders = 0;

    auto apply_ranges = [&](const Array &ranges, uint32_t flag_bit) {
        for (int64_t i = 0; i < ranges.size(); ++i) {
            if (ranges[i].get_type() != Variant::ARRAY) continue;
            Array pair = ranges[i];
            if (pair.size() < 2) continue;
            int64_t s = int64_t(pair[0]);
            int64_t c = int64_t(pair[1]);
            int64_t e = std::min<int64_t>(int64_t(state_obj_.size()), s + c);
            for (int64_t idx = std::max<int64_t>(0, s); idx < e; ++idx) {
                if ((state_obj_[idx] & flag_bit) == 0u) {
                    state_obj_[idx] |= flag_bit;
                    if (flag_bit == splat::FLAG_DELETED) applied_deleted++;
                }
            }
        }
    };

    if (preserved_version_ == 3) {
        if (recipe.has("assetBindings")) {
            Dictionary bindings = recipe["assetBindings"];
            Array keys = bindings.keys();
            if (keys.size() > 0) {
                Dictionary b = bindings[keys[0]];
                if (b.has("deletedRanges")) apply_ranges(b["deletedRanges"], splat::FLAG_DELETED);
                if (b.has("entityMatrix") && !objects_.empty()) {
                    array_to_mat16(b["entityMatrix"], objects_[0].matrix);
                    objects_[0].is_identity = is_identity_mat(objects_[0].matrix);
                }
            }
        } else {
            if (recipe.has("deletedRanges")) apply_ranges(recipe["deletedRanges"], splat::FLAG_DELETED);
        }

        if (recipe.has("objects")) {
            Array objs = recipe["objects"];
            if (objs.size() > 0) {
                objects_.clear();
                for (int64_t i = 0; i < objs.size() && objects_.size() < splat::kMaxObjects; ++i) {
                    Dictionary od = objs[i];
                    SceneObjectRecord rec;
                    rec.id = uint32_t(int32_t(od.get("id", int32_t(i))));
                    rec.name = String(od.get("name", "Object")).utf8().get_data();
                    rec.visible = bool(od.get("visible", true));
                    Variant gv = od.get("groupId", Variant());
                    rec.group_id = (gv.get_type() == Variant::INT || gv.get_type() == Variant::FLOAT) ? int32_t(gv) : -1;
                    if (od.has("matrix")) {
                        array_to_mat16(od["matrix"], rec.matrix);
                        rec.is_identity = is_identity_mat(rec.matrix);
                    }
                    objects_.push_back(rec);
                    if (od.has("deletedRanges") && applied_deleted == 0) {
                        apply_ranges(od["deletedRanges"], splat::FLAG_DELETED);
                    }
                    if (rec.id > 0 && od.has("memberRanges") && od["memberRanges"].get_type() == Variant::ARRAY) {
                        Array mr = od["memberRanges"];
                        for (int64_t r = 0; r < mr.size(); ++r) {
                            Array pair = mr[r];
                            if (pair.size() < 2) continue;
                            int64_t s = int64_t(pair[0]), e = std::min<int64_t>(int64_t(state_obj_.size()), s + int64_t(pair[1]));
                            for (int64_t idx = std::max<int64_t>(0, s); idx < e; ++idx) {
                                state_obj_[idx] = (state_obj_[idx] & 0xFF0000FFu) | (rec.id << 8u);
                            }
                        }
                    }
                }
            }
        }

        if (recipe.has("groups") && recipe["groups"].get_type() == Variant::ARRAY) {
            Array grps = recipe["groups"];
            for (int64_t i = 0; i < grps.size(); ++i) {
                if (grps[i].get_type() != Variant::DICTIONARY) continue;
                Dictionary gd = grps[i];
                SceneObjectGroup g;
                g.id = int32_t(gd.get("id", int32_t(i + 1)));
                g.name = String(gd.get("name", "物体组")).utf8().get_data();
                g.visible = bool(gd.get("visible", true));
                g.collapsed = bool(gd.get("collapsed", false));
                obj_groups_.push_back(g);
                next_obj_group_id_ = std::max(next_obj_group_id_, g.id + 1);
            }
        }

        // Idempotent z-up -> y-up cylinder migration
        if (recipe.has("volumes") && recipe["volumes"].get_type() == Variant::DICTIONARY) {
            Dictionary vols = recipe["volumes"];
            String pcs = String(vols.get("primitiveCoordSystem", ""));
            bool need_mig = (pcs != "y-up") && (pcs == "z-up" || preserved_coord_system_ == "z-up");
            if (need_mig && vols.has("items") && vols["items"].get_type() == Variant::ARRAY) {
                Array items = vols["items"];
                for (int64_t i = 0; i < items.size(); ++i) {
                    if (items[i].get_type() != Variant::DICTIONARY) continue;
                    Dictionary it = items[i];
                    if (String(it.get("kind", "")) == "cylinder" && String(it.get("primitiveCoordSystem", "")) != "y-up") {
                        migrate_zup_cylinder_trs(it);
                        items[i] = it;
                        migrated_cylinders++;
                    }
                }
                vols["items"] = items;
            }
            vols["primitiveCoordSystem"] = "y-up";
            volumes_json_ = JSON::stringify(vols).utf8().get_data();
        }
    } else if (preserved_version_ == 4) {
        if (recipe.has("deletedRle") && recipe["deletedRle"].get_type() == Variant::ARRAY) {
            Array rle = recipe["deletedRle"];
            uint32_t ptr = 0;
            bool flag = false;
            for (int64_t k = 0; k < rle.size() && ptr < state_obj_.size(); ++k) {
                uint32_t run = uint32_t(std::max<int64_t>(0, int64_t(rle[k])));
                if (flag) {
                    uint32_t end = std::min<uint32_t>(uint32_t(state_obj_.size()), ptr + run);
                    for (uint32_t idx = ptr; idx < end; ++idx) {
                        state_obj_[idx] |= splat::FLAG_DELETED;
                        applied_deleted++;
                    }
                }
                ptr += run;
                flag = !flag;
            }
        }
        if (recipe.has("entityDeltaMatrix") && !objects_.empty()) {
            array_to_mat16(recipe["entityDeltaMatrix"], objects_[0].matrix);
            objects_[0].is_identity = is_identity_mat(objects_[0].matrix);
        }
    } else if (preserved_version_ == 1 || preserved_version_ == 2) {
        if (recipe.has("deletedIndices") && recipe["deletedIndices"].get_type() == Variant::ARRAY) {
            Array arr = recipe["deletedIndices"];
            for (int64_t i = 0; i < arr.size(); ++i) {
                int64_t idx = int64_t(arr[i]);
                if (idx >= 0 && uint32_t(idx) < state_obj_.size()) {
                    state_obj_[idx] |= splat::FLAG_DELETED;
                    applied_deleted++;
                }
            }
        }
    }

    // Restore synthetic / extra splats (Plane Inpaint patches, duplicated objects, baked merges)
    if (recipe.has("syntheticObjects") && recipe["syntheticObjects"].get_type() == Variant::DICTIONARY) {
        Dictionary syn = recipe["syntheticObjects"];
        uint32_t cnt = uint32_t(std::max<int64_t>(0, int64_t(syn.get("count", 0))));
        String geom_b64 = String(syn.get("geomB64", ""));
        String state_b64 = String(syn.get("stateB64", ""));
        if (cnt > 0 && !geom_b64.is_empty() && !state_b64.is_empty()) {
            Marshalls *m = Marshalls::get_singleton();
            if (m) {
                PackedByteArray gb = m->base64_to_raw(geom_b64);
                PackedByteArray sb = m->base64_to_raw(state_b64);
                if (size_t(gb.size()) == size_t(cnt) * sizeof(splat::SplatBaseGeom) &&
                    size_t(sb.size()) == size_t(cnt) * sizeof(uint32_t)) {
                    extra_splats_.resize(cnt);
                    extra_state_obj_.resize(cnt);
                    std::memcpy(extra_splats_.data(), gb.ptr(), size_t(gb.size()));
                    std::memcpy(extra_state_obj_.data(), sb.ptr(), size_t(sb.size()));
                }
            }
        }
    }

    if (recipe.has("colorGrade")) color_grade_json_ = JSON::stringify(recipe["colorGrade"]).utf8().get_data();
    if (recipe.has("measureScale")) measure_scale_json_ = JSON::stringify(recipe["measureScale"]).utf8().get_data();
    if (recipe.has("cameraTrack")) camera_track_json_ = JSON::stringify(recipe["cameraTrack"]).utf8().get_data();

    history_.clear();
    history_cursor_ = 0;
    local_bounds_dirty_ = true;
    recompute_counts();
    state_revision_++;

    res["ok"] = true;
    res["compatibility"] = compat;
    res["applied_deleted"] = int64_t(applied_deleted);
    res["migrated_cylinders"] = int64_t(migrated_cylinders);
    res["restored_extra"] = int64_t(extra_splats_.size());
    return res;
}

Dictionary SplatEditSession::encode_recipe_json(bool p_allow_force_overwrite, const PackedInt32Array &p_export_obj_ids) const {
    Dictionary res;
    if (!has_asset()) {
        res["ok"] = false; res["error"] = "No asset loaded";
        return res;
    }

    // Guard 1: Refuse silent overwrite of unsupported future/corrupt recipes
    if (!preserved_supported_ && !p_allow_force_overwrite) {
        res["ok"] = false;
        res["blocked"] = true;
        res["preserved_original"] = true;
        res["json"] = String::utf8(preserved_original_json_.c_str());
        return res;
    }

    auto make_synthetic_dict = [&]() -> Dictionary {
        Dictionary syn;
        if (extra_splats_.empty() || extra_splats_.size() != extra_state_obj_.size()) return syn;
        Marshalls *m = Marshalls::get_singleton();
        if (!m) return syn;
        PackedByteArray gb, sb;
        gb.resize(int64_t(extra_splats_.size() * sizeof(splat::SplatBaseGeom)));
        sb.resize(int64_t(extra_state_obj_.size() * sizeof(uint32_t)));
        std::memcpy(gb.ptrw(), extra_splats_.data(), size_t(gb.size()));
        std::memcpy(sb.ptrw(), extra_state_obj_.data(), size_t(sb.size()));
        syn["count"] = int64_t(extra_splats_.size());
        syn["geomB64"] = m->raw_to_base64(gb);
        syn["stateB64"] = m->raw_to_base64(sb);
        return syn;
    };

    Array del_ranges = encode_flag_ranges(state_obj_, splat::FLAG_DELETED);
    Dictionary binding;
    binding["assetId"] = "primary";
    binding["name"] = objects_.empty() ? String("Main Cloud") : String::utf8(objects_[0].name.c_str());
    binding["sha256"] = String::utf8(asset_->sha256.c_str());
    binding["pointCount"] = int64_t(asset_->point_count);
    binding["orderingVersion"] = "source-v1";
    binding["deletedRanges"] = del_ranges;
    binding["entityMatrix"] = objects_.empty() ? Array() : mat16_to_array(objects_[0].matrix);

    Dictionary bindings;
    bindings["primary"] = binding;

    // Guard 2: Opened v4 recipe stays v4 — NEVER silently downgrade v4 -> v3!
    if (preserved_version_ == 4 && !preserved_original_json_.empty()) {
        Variant orig_v = JSON::parse_string(String::utf8(preserved_original_json_.c_str()));
        Dictionary orig = (orig_v.get_type() == Variant::DICTIONARY) ? Dictionary(orig_v) : Dictionary();
        orig["version"] = 4;
        orig["coordSystem"] = String::utf8(preserved_coord_system_.c_str());
        orig["matrixSpace"] = "source";
        orig["deletedRle"] = encode_bool_rle(state_obj_, splat::FLAG_DELETED);
        orig["deletedCount"] = int64_t(cnt_deleted_);
        if (!objects_.empty()) orig["entityDeltaMatrix"] = mat16_to_array(objects_[0].matrix);
        orig["assetBindings"] = bindings;
        if (color_grade_json_.size() > 2) orig["colorGrade"] = JSON::parse_string(String::utf8(color_grade_json_.c_str()));
        if (measure_scale_json_.size() > 2) orig["measureScale"] = JSON::parse_string(String::utf8(measure_scale_json_.c_str()));
        if (!extra_splats_.empty()) orig["syntheticObjects"] = make_synthetic_dict();
        res["ok"] = true;
        res["blocked"] = false;
        res["version"] = 4;
        res["json"] = JSON::stringify(orig, "  ");
        return res;
    }

    // Standard lightweight v3 recipe (+Y-up, preserving extra fields if any)
    Dictionary out;
    if (preserved_version_ == 3 && !preserved_original_json_.empty()) {
        Variant orig_v = JSON::parse_string(String::utf8(preserved_original_json_.c_str()));
        if (orig_v.get_type() == Variant::DICTIONARY) out = orig_v;
    }
    out["version"] = 3;
    out["coordSystem"] = "y-up";
    out["matrixSpace"] = "source";
    out["deletedRanges"] = del_ranges;
    out["assetBindings"] = bindings;

    const bool has_explicit_export = !p_export_obj_ids.is_empty();
    std::unordered_set<int32_t> explicit_set;
    for (int64_t i = 0; i < p_export_obj_ids.size(); ++i) explicit_set.insert(p_export_obj_ids[i]);

    Array export_ids;
    Array objs;
    for (const auto &o : objects_) {
        bool inc = has_explicit_export ? (explicit_set.count(int32_t(o.id)) > 0) : o.visible;
        if (inc) export_ids.push_back(int32_t(o.id));
        Dictionary od;
        od["id"] = int32_t(o.id);
        od["name"] = String::utf8(o.name.c_str());
        od["visible"] = inc;
        od["groupId"] = o.group_id >= 0 ? Variant(o.group_id) : Variant();
        od["sourceKind"] = (o.id == 0) ? "original" : "split";
        od["memberRanges"] = (o.id == 0) ? Variant("all") : Variant(encode_flag_ranges(state_obj_, 0xFFFFFFFFu, int32_t(o.id)));
        od["deletedRanges"] = encode_flag_ranges(state_obj_, splat::FLAG_DELETED, int32_t(o.id));
        od["matrix"] = mat16_to_array(o.matrix);
        objs.push_back(od);
    }
    out["exportObjectIds"] = export_ids;
    out["objects"] = objs;
    out["groups"] = get_object_groups();
    out["volumes"] = JSON::parse_string(String::utf8(volumes_json_.c_str()));
    if (!extra_splats_.empty()) out["syntheticObjects"] = make_synthetic_dict();
    else out.erase("syntheticObjects");
    if (color_grade_json_.size() > 2) out["colorGrade"] = JSON::parse_string(String::utf8(color_grade_json_.c_str()));
    if (measure_scale_json_.size() > 2) out["measureScale"] = JSON::parse_string(String::utf8(measure_scale_json_.c_str()));
    if (!camera_track_json_.empty()) out["cameraTrack"] = JSON::parse_string(String::utf8(camera_track_json_.c_str()));

    res["ok"] = true;
    res["blocked"] = false;
    res["version"] = 3;
    res["json"] = JSON::stringify(out, "  ");
    return res;
}

Dictionary SplatEditSession::save_recipe_file(const String &p_recipe_path, bool p_allow_force_overwrite, const PackedInt32Array &p_export_obj_ids) const {
    // SAFETY GUARD #2: Pure CPU-authoritative save (works 100% even if GPU/Vulkan device is lost!)
    Dictionary enc = encode_recipe_json(p_allow_force_overwrite, p_export_obj_ids);
    if (!bool(enc.get("ok", false))) return enc;

    // SAFETY GUARD #3: Atomic write + read-only portable directory guard!
    String write_err;
    if (!atomic_write_utf8_text(p_recipe_path, String(enc["json"]), write_err)) {
        Dictionary fail;
        fail["ok"] = false;
        fail["error_code"] = "WRITABLE_CHECK_FAILED";
        fail["error"] = write_err;
        return fail;
    }
    enc["path"] = p_recipe_path;
    return enc;
}

static bool parse_color_grade_json_for_export(
    const std::string &json_str,
    splat::ColorGradeParams &g,
    uint32_t out_obj_grade_mask[64],
    bool &out_sel_only) {
    for (int i = 0; i < 64; ++i) out_obj_grade_mask[i] = 1u;
    out_sel_only = false;
    if (json_str.size() <= 2) return false;
    Variant v = JSON::parse_string(String::utf8(json_str.c_str()));
    if (v.get_type() != Variant::DICTIONARY) return false;
    Dictionary d = v;
    if (!bool(d.get("modified", true))) return false;
    out_sel_only = bool(d.get("selectionOnly", false));
    if (d.has("targetObjectIds") && d["targetObjectIds"].get_type() == Variant::ARRAY) {
        Array tids = d["targetObjectIds"];
        if (tids.size() > 0) {
            for (int i = 0; i < 64; ++i) out_obj_grade_mask[i] = 0u;
            for (int64_t i = 0; i < tids.size(); ++i) {
                int32_t oid = int32_t(tids[i]);
                if (oid >= 0 && oid < 64) out_obj_grade_mask[oid] = 1u;
            }
        }
    }
    g.black_point = float(double(d.get("blackPoint", 0.0)));
    g.white_point = float(double(d.get("whitePoint", 1.0)));
    g.gamma = float(double(d.get("gamma", 1.0)));
    g.out_black = float(double(d.get("outBlack", 0.0)));
    g.out_white = float(double(d.get("outWhite", 1.0)));
    g.light_enabled = bool(d.get("lightEnabled", true));
    g.color_enabled = bool(d.get("colorEnabled", true));
    g.hsl_enabled = bool(d.get("hslEnabled", true));
    g.lut_enabled = bool(d.get("lutEnabled", true));
    g.exposure = float(double(d.get("exposure", 0.0)));
    g.brightness = float(double(d.get("brightness", 0.0)));
    g.contrast = float(double(d.get("contrast", 1.0)));
    g.highlights = float(double(d.get("highlights", 0.0)));
    g.shadows = float(double(d.get("shadows", 0.0)));
    g.whites = float(double(d.get("whites", 0.0)));
    g.blacks = float(double(d.get("blacks", 0.0)));
    g.transparency = float(double(d.get("transparency", 1.0)));
    g.temperature = float(double(d.get("temperature", 0.0)));
    g.tint_shift = float(double(d.get("tintShift", 0.0)));
    g.vibrance = float(double(d.get("vibrance", 0.0)));
    g.saturation = float(double(d.get("saturation", 1.0)));
    g.lut_intensity = float(double(d.get("lutIntensity", 0.0)));
    splat::init_identity_curve_lut(g.curve_lut);
    g.curve_enabled = false;
    bool curve_flag = bool(d.get("curveEnabled", true));
    if (curve_flag && d.has("curveLut") && d["curveLut"].get_type() == Variant::ARRAY) {
        Array cl = d["curveLut"];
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
    } else if (curve_flag && d.has("curves") && d["curves"].get_type() == Variant::DICTIONARY) {
        Dictionary cd = d["curves"];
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
        if (d.has(k) && d[k].get_type() == Variant::ARRAY) {
            Array a = d[k];
            for (int i = 0; i < 8 && i < a.size(); ++i) dst[i] = float(double(a[i]));
        }
    };
    read8("hslHue", g.hsl_hue);
    read8("hslSat", g.hsl_sat);
    read8("hslLight", g.hsl_light);
    if (d.has("pointColor") && d["pointColor"].get_type() == Variant::DICTIONARY) {
        Dictionary pc = d["pointColor"];
        g.pc_enabled = bool(pc.get("enabled", false));
        g.pc_visualize = false; // Never bake range preview mask into export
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
    String lut_path = String(d.get("lutPath", ""));
    String lut_name = String(d.get("lutName", ""));
    auto lut_exists = [](const String &p) -> bool {
        if (p.is_empty()) return false;
        if (p.begins_with("res://") && ResourceLoader::get_singleton() && ResourceLoader::get_singleton()->exists(p)) return true;
        return FileAccess::file_exists(p);
    };
    if (!lut_exists(lut_path) && !lut_name.is_empty() && lut_name != "none") {
        String cand = String("res://assets/luts/") + lut_name;
        if (!cand.to_lower().ends_with(".png")) cand += ".png";
        if (lut_exists(cand)) lut_path = cand;
    }
    if (g.lut_intensity > 1e-4f && lut_exists(lut_path)) {
        Ref<Image> img;
        if (lut_path.begins_with("res://") && ResourceLoader::get_singleton() && ResourceLoader::get_singleton()->exists(lut_path)) {
            Ref<Resource> res = ResourceLoader::get_singleton()->load(lut_path);
            Ref<Texture2D> tex = res;
            if (tex.is_valid()) {
                img = tex->get_image();
                if (img.is_valid() && img->is_compressed()) img->decompress();
            }
        }
        if (img.is_null() || img->is_empty()) {
            PackedByteArray png_bytes = FileAccess::get_file_as_bytes(lut_path);
            if (!png_bytes.is_empty()) {
                img.instantiate();
                if (img->load_png_from_buffer(png_bytes) != OK) img.unref();
            }
        }
        if (img.is_null() || img->is_empty()) {
            img = Image::load_from_file(lut_path);
        }
        if (img.is_valid() && !img->is_empty()) {
            img->convert(Image::FORMAT_RGBA8);
            if (img->get_width() != 256 || img->get_height() != 16) img->resize(256, 16);
            PackedByteArray bytes = img->get_data();
            g.lut_rgba.assign(bytes.ptr(), bytes.ptr() + bytes.size());
        }
    }
    return true;
}

Dictionary SplatEditSession::export_ply(const String &p_out_path, bool p_apply_grade, int32_t p_sh_degree, const PackedInt32Array &p_filter_obj_ids) const {
    Dictionary res;
    if (!has_asset()) { res["ok"] = false; res["error"] = "No asset loaded"; return res; }
    float mats[64][16];
    uint32_t vis[64] = {};
    const bool use_filter = !p_filter_obj_ids.is_empty();
    std::unordered_set<uint32_t> fset;
    for (int64_t i = 0; i < p_filter_obj_ids.size(); ++i) {
        if (p_filter_obj_ids[i] >= 0) fset.insert(uint32_t(p_filter_obj_ids[i]));
    }
    for (uint32_t i = 0; i < 64; ++i) splat::identity_mat4(mats[i]);
    for (const auto &o : objects_) {
        if (o.id < 64) {
            std::memcpy(mats[o.id], o.matrix, sizeof(float) * 16);
            vis[o.id] = use_filter ? (fset.count(o.id) ? 1u : 0u) : (o.visible ? 1u : 0u);
        }
    }
    splat::ColorGradeParams gpar;
    uint32_t grade_mask[64];
    bool grade_sel_only = false;
    const bool has_grade = p_apply_grade && parse_color_grade_json_for_export(color_grade_json_, gpar, grade_mask, grade_sel_only);
    if (cnt_selected_ > 0u) grade_sel_only = true;
    uint32_t written = 0;
    std::string err;
    bool ok = splat::export_splat_ply(*asset_, state_obj_, mats, vis, extra_splats_, extra_state_obj_,
                                      has_grade ? &gpar : nullptr, has_grade, grade_mask, grade_sel_only,
                                      uint32_t(std::clamp(p_sh_degree, 0, 3)), p_out_path.utf8().get_data(), written, err);
    res["ok"] = ok;
    res["written_count"] = int64_t(written);
    if (!ok) res["error"] = String::utf8(err.c_str());
    return res;
}

Dictionary SplatEditSession::export_spz(const String &p_out_path, bool p_apply_grade, int32_t p_sh_degree, const PackedInt32Array &p_filter_obj_ids) const {
    Dictionary res;
    if (!has_asset()) { res["ok"] = false; res["error"] = "No asset loaded"; return res; }
    float mats[64][16];
    uint32_t vis[64] = {};
    const bool use_filter = !p_filter_obj_ids.is_empty();
    std::unordered_set<uint32_t> fset;
    for (int64_t i = 0; i < p_filter_obj_ids.size(); ++i) {
        if (p_filter_obj_ids[i] >= 0) fset.insert(uint32_t(p_filter_obj_ids[i]));
    }
    for (uint32_t i = 0; i < 64; ++i) splat::identity_mat4(mats[i]);
    for (const auto &o : objects_) {
        if (o.id < 64) {
            std::memcpy(mats[o.id], o.matrix, sizeof(float) * 16);
            vis[o.id] = use_filter ? (fset.count(o.id) ? 1u : 0u) : (o.visible ? 1u : 0u);
        }
    }
    splat::ColorGradeParams gpar;
    uint32_t grade_mask[64];
    bool grade_sel_only = false;
    const bool has_grade = p_apply_grade && parse_color_grade_json_for_export(color_grade_json_, gpar, grade_mask, grade_sel_only);
    if (cnt_selected_ > 0u) grade_sel_only = true;
    uint32_t written = 0;
    std::string err;
    bool ok = splat::export_splat_spz(*asset_, state_obj_, mats, vis, extra_splats_, extra_state_obj_,
                                      has_grade ? &gpar : nullptr, has_grade, grade_mask, grade_sel_only,
                                      uint32_t(std::clamp(p_sh_degree, 0, 3)), p_out_path.utf8().get_data(), written, err);
    res["ok"] = ok;
    res["written_count"] = int64_t(written);
    if (!ok) res["error"] = String::utf8(err.c_str());
    return res;
}

Dictionary SplatEditSession::get_point_info(int32_t p_src_idx) const {
    Dictionary d;
    if (!has_asset() || p_src_idx < 0) {
        d["valid"] = false; return d;
    }
    const uint32_t idx = uint32_t(p_src_idx);
    const uint32_t n_base = asset_->point_count;
    if (idx >= n_base + uint32_t(extra_splats_.size())) {
        d["valid"] = false; return d;
    }
    const splat::SplatBaseGeom &g = (idx < n_base) ? asset_->geom[idx] : extra_splats_[idx - n_base];
    const uint32_t st = get_state_at(idx);
    uint32_t oid = (st >> 8u) & 0xFFFFu;
    Vector3 local_pos(g.px, g.py, g.pz);
    Vector3 world_pos = local_pos;
    for (const auto &o : objects_) {
        if (o.id == oid) {
            if (!o.is_identity) {
                const float *m = o.matrix;
                world_pos = Vector3(
                    m[0] * g.px + m[4] * g.py + m[8] * g.pz + m[12],
                    m[1] * g.px + m[5] * g.py + m[9] * g.pz + m[13],
                    m[2] * g.px + m[6] * g.py + m[10] * g.pz + m[14]);
            }
            break;
        }
    }
    d["valid"] = true;
    d["source_index"] = p_src_idx;
    d["position"] = world_pos;
    d["local_position"] = local_pos;
    d["color"] = Color(
        float(g.rgba8 & 0xFFu) / 255.0f,
        float((g.rgba8 >> 8) & 0xFFu) / 255.0f,
        float((g.rgba8 >> 16) & 0xFFu) / 255.0f,
        float((g.rgba8 >> 24) & 0xFFu) / 255.0f);
    d["opacity"] = float((g.rgba8 >> 24) & 0xFFu) / 255.0f;
    float lsx = splat::half_to_float(uint16_t(g.scale_xy_f16 & 0xFFFFu));
    float lsy = splat::half_to_float(uint16_t(g.scale_xy_f16 >> 16));
    float lsz = splat::half_to_float(uint16_t(g.scale_z_qw_f16 & 0xFFFFu));
    d["scale"] = Vector3(std::exp(lsx), std::exp(lsy), std::exp(lsz));
    d["flags"] = int32_t(st & 0xFFu);
    d["object_id"] = int32_t((st >> 8u) & 0xFFFFu);
    d["deleted"] = (st & splat::FLAG_DELETED) != 0u;
    d["selected"] = (st & splat::FLAG_SELECTED) != 0u;
    return d;
}

PackedInt32Array SplatEditSession::get_deleted_source_indices() const {
    PackedInt32Array out;
    const uint32_t n = total_state_count();
    for (uint32_t i = 0; i < n; ++i) {
        if (get_state_at(i) & splat::FLAG_DELETED) out.push_back(int32_t(i));
    }
    return out;
}

PackedInt32Array SplatEditSession::get_selected_source_indices() const {
    PackedInt32Array out;
    const uint32_t n = total_state_count();
    for (uint32_t i = 0; i < n; ++i) {
        if (get_state_at(i) & splat::FLAG_SELECTED) out.push_back(int32_t(i));
    }
    return out;
}
