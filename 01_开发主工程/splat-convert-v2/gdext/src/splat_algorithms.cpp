#include "splat_algorithms.h"
#include "splat_threading.h"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/classes/image.hpp>

#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstring>
#include <mutex>
#include <queue>
#include <random>
#include <string>
#include <thread>
#include <unordered_map>
#include <unordered_set>
#include <vector>

using namespace godot;

namespace {

std::atomic<bool> g_algo_cancel{false};
std::atomic<float> g_algo_progress{0.0f};
std::mutex g_algo_stage_mtx;
std::string g_algo_stage;

inline bool algo_canceled() {
    return g_algo_cancel.load(std::memory_order_relaxed);
}

inline void algo_set_progress(float p, const char *stage = nullptr) {
    g_algo_progress.store(std::clamp(p, 0.0f, 1.0f), std::memory_order_relaxed);
    if (stage != nullptr) {
        std::lock_guard<std::mutex> lk(g_algo_stage_mtx);
        g_algo_stage = stage;
    }
}

constexpr double kPi = 3.14159265358979323846;

inline Vector3 transform_src_pt(const splat::SplatBaseGeom &g, const float m[16], bool is_id) {
    if (is_id) return Vector3(g.px, g.py, g.pz);
    return Vector3(
        m[0]*g.px + m[4]*g.py + m[8]*g.pz + m[12],
        m[1]*g.px + m[5]*g.py + m[9]*g.pz + m[13],
        m[2]*g.px + m[6]*g.py + m[10]*g.pz + m[14]);
}

// 3x3 symmetric Jacobi eigensolver -> returns eigenvalues & eigenvectors sorted ascending (smallest eigenvalue = normal!)
void jacobi_eigen_3x3(const double A_in[6], double evals[3], Vector3 evecs[3]) {
    double A[3][3] = {
        {A_in[0], A_in[1], A_in[2]},
        {A_in[1], A_in[3], A_in[4]},
        {A_in[2], A_in[4], A_in[5]}
    };
    double V[3][3] = {{1,0,0},{0,1,0},{0,0,1}};
    for (int iter = 0; iter < 32; ++iter) {
        int p = 0, q = 1;
        double mx = std::fabs(A[0][1]);
        if (std::fabs(A[0][2]) > mx) { mx = std::fabs(A[0][2]); p = 0; q = 2; }
        if (std::fabs(A[1][2]) > mx) { mx = std::fabs(A[1][2]); p = 1; q = 2; }
        if (mx < 1e-12) break;
        double tau = (A[q][q] - A[p][p]) / (2.0 * A[p][q]);
        double t = (tau >= 0.0) ? (1.0 / (tau + std::sqrt(1.0 + tau * tau))) : (-1.0 / (-tau + std::sqrt(1.0 + tau * tau)));
        double c = 1.0 / std::sqrt(1.0 + t * t);
        double s = t * c;
        double app = A[p][p], aqq = A[q][q], apq = A[p][q];
        A[p][p] = app - t * apq;
        A[q][q] = aqq + t * apq;
        A[p][q] = A[q][p] = 0.0;
        for (int r = 0; r < 3; ++r) {
            if (r != p && r != q) {
                double arp = A[r][p], arq = A[r][q];
                A[r][p] = A[p][r] = c * arp - s * arq;
                A[r][q] = A[q][r] = s * arp + c * arq;
            }
            double vrp = V[r][p], vrq = V[r][q];
            V[r][p] = c * vrp - s * vrq;
            V[r][q] = s * vrp + c * vrq;
        }
    }
    int ord[3] = {0, 1, 2};
    std::sort(ord, ord + 3, [&](int i, int j) { return A[i][i] < A[j][j]; });
    for (int k = 0; k < 3; ++k) {
        int idx = ord[k];
        evals[k] = A[idx][idx];
        evecs[k] = Vector3(float(V[0][idx]), float(V[1][idx]), float(V[2][idx])).normalized();
    }
}

Basis rotation_from_to(const Vector3 &from_u, const Vector3 &to_u) {
    Vector3 a = from_u.normalized();
    Vector3 b = to_u.normalized();
    float d = a.dot(b);
    if (d > 0.99999f) return Basis();
    if (d < -0.99999f) {
        Vector3 orth = (std::fabs(a.x) < 0.8f) ? Vector3(1, 0, 0) : Vector3(0, 0, 1);
        Vector3 axis = a.cross(orth).normalized();
        return Basis(axis, float(kPi));
    }
    Vector3 axis = a.cross(b).normalized();
    float angle = std::acos(std::clamp(d, -1.0f, 1.0f));
    return Basis(axis, angle);
}

inline uint64_t pack_voxel_key(int64_t ix, int64_t iy, int64_t iz) {
    constexpr int64_t kOff = 1LL << 17;
    uint64_t ux = uint64_t(std::clamp(ix + kOff, 0LL, (1LL << 18) - 1));
    uint64_t uy = uint64_t(std::clamp(iy + kOff, 0LL, (1LL << 18) - 1));
    uint64_t uz = uint64_t(std::clamp(iz + kOff, 0LL, (1LL << 18) - 1));
    return (ux << 36) | (uy << 18) | uz;
}

bool point_in_poly_2d(float x, float z, const std::vector<Vector2> &poly) {
    bool inside = false;
    size_t n = poly.size();
    for (size_t i = 0, j = n - 1; i < n; j = i++) {
        float xi = poly[i].x, yi = poly[i].y;
        float xj = poly[j].x, yj = poly[j].y;
        if (((yi > z) != (yj > z)) && (x < (xj - xi) * (z - yi) / (yj - yi + 1e-8f) + xi)) {
            inside = !inside;
        }
    }
    return inside;
}

} // anonymous namespace

void SplatAlgorithms::_bind_methods() {
    ClassDB::bind_static_method("SplatAlgorithms", D_METHOD("reset_task_state"), &SplatAlgorithms::reset_task_state);
    ClassDB::bind_static_method("SplatAlgorithms", D_METHOD("request_cancel"), &SplatAlgorithms::request_cancel);
    ClassDB::bind_static_method("SplatAlgorithms", D_METHOD("is_cancel_requested"), &SplatAlgorithms::is_cancel_requested);
    ClassDB::bind_static_method("SplatAlgorithms", D_METHOD("get_task_progress"), &SplatAlgorithms::get_task_progress);
    ClassDB::bind_static_method("SplatAlgorithms", D_METHOD("get_thread_policy_info"), &SplatAlgorithms::get_thread_policy_info);
    ClassDB::bind_static_method("SplatAlgorithms", D_METHOD("compute_auto_align", "session", "obj_id"), &SplatAlgorithms::compute_auto_align, DEFVAL(0));
    ClassDB::bind_static_method("SplatAlgorithms", D_METHOD("detect_tilted_scene", "session", "obj_id"), &SplatAlgorithms::detect_tilted_scene, DEFVAL(0));
    ClassDB::bind_static_method("SplatAlgorithms", D_METHOD("compute_vertical_align", "current", "p0", "p1", "flip"), &SplatAlgorithms::compute_vertical_align, DEFVAL(false));
    ClassDB::bind_static_method("SplatAlgorithms", D_METHOD("compute_plane_align", "session", "current", "p0", "p1", "p2", "flip"), &SplatAlgorithms::compute_plane_align, DEFVAL(false));
    ClassDB::bind_static_method("SplatAlgorithms", D_METHOD("compute_opencv_yup_flip", "session", "current"), &SplatAlgorithms::compute_opencv_yup_flip);
    ClassDB::bind_static_method("SplatAlgorithms", D_METHOD("compute_flip_180_around_pivot", "current", "pivot"), &SplatAlgorithms::compute_flip_180_around_pivot);
    ClassDB::bind_static_method("SplatAlgorithms", D_METHOD("detect_floaters", "session", "voxel_size", "max_neighbors", "max_opacity", "csg_dict"), &SplatAlgorithms::detect_floaters, DEFVAL(0.12f), DEFVAL(5), DEFVAL(0.95f), DEFVAL(Dictionary()));
    ClassDB::bind_static_method("SplatAlgorithms", D_METHOD("detect_scene_outliers", "session", "obj_id"), &SplatAlgorithms::detect_scene_outliers, DEFVAL(0));
    ClassDB::bind_static_method("SplatAlgorithms", D_METHOD("select_connected_component", "session", "seed_src_idx", "voxel_size", "csg_dict"), &SplatAlgorithms::select_connected_component, DEFVAL(0.15f), DEFVAL(Dictionary()));
    ClassDB::bind_static_method("SplatAlgorithms", D_METHOD("compute_filter_histogram", "session", "kind", "metric", "bins"), &SplatAlgorithms::compute_filter_histogram, DEFVAL(0), DEFVAL(48));
    ClassDB::bind_static_method("SplatAlgorithms", D_METHOD("generate_plane_inpaint", "session", "collar_points", "collar_colors", "quad_corners", "cam_pos", "level", "solid_color", "lama_rgb", "edge_feather"), &SplatAlgorithms::generate_plane_inpaint, DEFVAL(0.18f));
    ClassDB::bind_static_method("SplatAlgorithms", D_METHOD("fit_inpaint_plane_from_pick", "session", "cam_xform", "cam_proj", "box_norm01", "pick_ids", "pick_w", "pick_h"), &SplatAlgorithms::fit_inpaint_plane_from_pick);
    ClassDB::bind_static_method("SplatAlgorithms", D_METHOD("generate_plane_inpaint_v2", "session", "fit_dict", "level", "solid_color", "lama_rgb", "edge_feather", "object_name"), &SplatAlgorithms::generate_plane_inpaint_v2, DEFVAL(0.18f), DEFVAL(""));
    ClassDB::bind_static_method("SplatAlgorithms", D_METHOD("classify_semantic_dimension", "session", "cam_xform", "mask_img", "pick_ids", "pick_w", "pick_h"), &SplatAlgorithms::classify_semantic_dimension);
    ClassDB::bind_static_method("SplatAlgorithms", D_METHOD("resolve_semantic_2d_selection", "session", "cam_xform", "cam_proj", "mask_img", "pick_ids", "pick_w", "pick_h", "depth_mode", "through_depth_m", "infinite_depth", "csg_dict"), &SplatAlgorithms::resolve_semantic_2d_selection, DEFVAL(0.8f), DEFVAL(false), DEFVAL(Dictionary()));
    ClassDB::bind_static_method("SplatAlgorithms", D_METHOD("plan_semantic_3d_views", "session", "cam_xform", "cam_proj", "mask_img", "pick_ids", "pick_w", "pick_h", "view_count"), &SplatAlgorithms::plan_semantic_3d_views, DEFVAL(6));
    ClassDB::bind_static_method("SplatAlgorithms", D_METHOD("fuse_semantic_3d_views", "session", "primary_visible", "primary_bg", "anchor_center", "obj_radius", "view_observations", "csg_dict", "is_floating"), &SplatAlgorithms::fuse_semantic_3d_views, DEFVAL(Dictionary()), DEFVAL(false));
    ClassDB::bind_static_method("SplatAlgorithms", D_METHOD("refine_semantic_selection", "session", "base_indices", "monochrome_mode", "tolerance", "color_tol", "search_radius_scale", "fill_closed_interior", "connected_only", "csg_dict"), &SplatAlgorithms::refine_semantic_selection, DEFVAL(false), DEFVAL(0.0f), DEFVAL(0.24f), DEFVAL(0.35f), DEFVAL(true), DEFVAL(true), DEFVAL(Dictionary()));
    ClassDB::bind_static_method("SplatAlgorithms", D_METHOD("plan_sky_cleanup_rig", "session", "view_count"), &SplatAlgorithms::plan_sky_cleanup_rig, DEFVAL(12));
    ClassDB::bind_static_method("SplatAlgorithms", D_METHOD("process_sky_cleanup_round", "session", "plan", "captures", "round_idx"), &SplatAlgorithms::process_sky_cleanup_round, DEFVAL(0));
    ClassDB::bind_static_method("SplatAlgorithms", D_METHOD("finalize_sky_cleanup_scores", "session", "plan"), &SplatAlgorithms::finalize_sky_cleanup_scores);
    ClassDB::bind_static_method("SplatAlgorithms", D_METHOD("compute_pile_volume_25d", "session", "polygon_world", "base_mode", "base_points", "base_height_offset", "noise_filter", "scale_factor", "has_manual_peak", "manual_peak_world"), &SplatAlgorithms::compute_pile_volume_25d, DEFVAL(1.0f), DEFVAL(false), DEFVAL(Vector3()));
    ClassDB::bind_static_method("SplatAlgorithms", D_METHOD("smart_snap_polygon_to_edges", "session", "polygon_world", "target_vertex_count"), &SplatAlgorithms::smart_snap_polygon_to_edges, DEFVAL(36));
    ClassDB::bind_static_method("SplatAlgorithms", D_METHOD("evaluate_csg_cpu", "prim_kinds", "inv_mats16", "ops", "world_pos"), &SplatAlgorithms::evaluate_csg_cpu);
}

namespace {

struct AlignSamplePt {
    Vector3 pos;
    float luma = 0.5f;
    float blue_excess = 0.0f;
    float max_scale = 0.05f;
    uint8_t alpha_u8 = 255u;
};

struct AlignPlaneCandidate {
    double score = 0.0;
    int inliers = 0;
    Vector3 normal = Vector3(0, 1, 0);
    Vector3 anchor = Vector3(0, 0, 0);
    float d = 0.0f;
    float one_sidedness = 0.0f;
    float coverage = 0.0f;
};

struct AlignLCG {
    uint32_t seed = 4219u;
    explicit AlignLCG(uint32_t s) : seed(s) {}
    inline double next01() {
        seed = seed * 1664525u + 1013904223u;
        return double(seed) / 4294967296.0;
    }
    inline size_t next_index(size_t count) {
        size_t idx = size_t(next01() * double(count));
        return (idx < count) ? idx : (count - 1);
    }
};

static std::vector<AlignSamplePt> sample_align_rich_points(
    const Ref<SplatEditSession> &p_session,
    int32_t p_obj_id,
    uint32_t p_max_samples,
    uint8_t p_min_alpha_u8) {

    std::vector<AlignSamplePt> pts;
    if (p_session.is_null() || !p_session->has_asset()) return pts;
    auto asset = p_session->asset_ptr();
    const auto &state = p_session->state_vec();
    const uint32_t n = asset->point_count;
    if (n == 0u) return pts;

    bool vis[64];
    bool non_id[64];
    float mats[64][16];
    float scale_mul[64];
    for (int i = 0; i < 64; ++i) {
        vis[i] = true;
        non_id[i] = false;
        splat::identity_mat4(mats[i]);
        scale_mul[i] = 1.0f;
    }
    for (const auto &o : p_session->objects_vec()) {
        if (o.id >= 64u) continue;
        vis[o.id] = o.visible;
        non_id[o.id] = !o.is_identity;
        std::memcpy(mats[o.id], o.matrix, sizeof(float) * 16);
        if (!o.is_identity) {
            const float *m = o.matrix;
            float s0 = std::sqrt(m[0]*m[0] + m[1]*m[1] + m[2]*m[2]);
            float s1 = std::sqrt(m[4]*m[4] + m[5]*m[5] + m[6]*m[6]);
            float s2 = std::sqrt(m[8]*m[8] + m[9]*m[9] + m[10]*m[10]);
            scale_mul[o.id] = ((s0 > 1e-6f ? s0 : 1.0f) + (s1 > 1e-6f ? s1 : 1.0f) + (s2 > 1e-6f ? s2 : 1.0f)) * 0.33333333f;
        }
    }

    const uint32_t step = std::max(1u, n / std::max(1u, p_max_samples));
    pts.reserve(std::min<size_t>(n, p_max_samples + 64u));
    for (uint32_t i = 0; i < n; i += step) {
        uint32_t st = state[i];
        if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN)) continue;
        uint32_t oid = (st >> 8u) & 0xFFFFu;
        if (p_obj_id >= 0 && oid != uint32_t(p_obj_id)) continue;
        uint32_t slot = std::min<uint32_t>(oid, 63u);
        if (!vis[slot]) continue;
        const auto &gm = asset->geom[i];
        uint8_t a = uint8_t((gm.rgba8 >> 24u) & 0xFFu);
        if (a < p_min_alpha_u8) continue;
        float r = float(gm.rgba8 & 0xFFu) * (1.0f / 255.0f);
        float g = float((gm.rgba8 >> 8u) & 0xFFu) * (1.0f / 255.0f);
        float b = float((gm.rgba8 >> 16u) & 0xFFu) * (1.0f / 255.0f);
        float sx = std::exp(std::clamp(splat::half_to_float(uint16_t(gm.scale_xy_f16 & 0xFFFFu)), -14.0f, 8.0f));
        float sy = std::exp(std::clamp(splat::half_to_float(uint16_t(gm.scale_xy_f16 >> 16u)), -14.0f, 8.0f));
        float sz = std::exp(std::clamp(splat::half_to_float(uint16_t(gm.scale_z_qw_f16 & 0xFFFFu)), -14.0f, 8.0f));
        float ms = std::max(sx, std::max(sy, sz)) * scale_mul[slot];
        AlignSamplePt sp;
        sp.pos = transform_src_pt(gm, mats[slot], !non_id[slot]);
        sp.luma = 0.2126f * r + 0.7152f * g + 0.0722f * b;
        sp.blue_excess = b - std::max(r, g);
        sp.max_scale = ms;
        sp.alpha_u8 = a;
        pts.push_back(sp);
    }
    return pts;
}

static void refine_plane_normal_pca(
    const std::vector<Vector3> &inliers,
    const Vector3 &fallback_normal,
    Vector3 &out_normal,
    Vector3 &out_centroid) {

    if (inliers.size() < 6) {
        out_normal = fallback_normal.normalized();
        out_centroid = inliers.empty() ? Vector3(0, 0, 0) : inliers[0];
        return;
    }
    double mx = 0.0, my = 0.0, mz = 0.0;
    for (const auto &p : inliers) { mx += p.x; my += p.y; mz += p.z; }
    const double inv_n = 1.0 / double(inliers.size());
    mx *= inv_n; my *= inv_n; mz *= inv_n;

    double cov[6] = {};
    for (const auto &p : inliers) {
        double dx = p.x - mx, dy = p.y - my, dz = p.z - mz;
        cov[0] += dx * dx; cov[1] += dx * dy; cov[2] += dx * dz;
        cov[3] += dy * dy; cov[4] += dy * dz; cov[5] += dz * dz;
    }
    double evals[3];
    Vector3 evecs[3];
    jacobi_eigen_3x3(cov, evals, evecs);
    Vector3 nrm = evecs[0].normalized();
    if (nrm.dot(fallback_normal) < 0.0f) nrm = -nrm;
    out_normal = nrm;
    out_centroid = Vector3(float(mx), float(my), float(mz));
}

static float percentile_inplace(std::vector<float> &v, float q) {
    if (v.empty()) return 0.0f;
    size_t k = size_t(std::clamp(q, 0.0f, 1.0f) * float(v.size() - 1));
    std::nth_element(v.begin(), v.begin() + k, v.end());
    return v[k];
}

static void build_tangent_basis(const Vector3 &n_unit, Vector3 &u_out, Vector3 &v_out) {
    Vector3 ref = (std::fabs(n_unit.x) < 0.8f) ? Vector3(1, 0, 0) : Vector3(0, 0, 1);
    u_out = n_unit.cross(ref).normalized();
    v_out = n_unit.cross(u_out).normalized();
}

// Measure 2D horizontal footprint coverage of plane inliers relative to full scene projection
static float compute_plane_footprint_coverage(
    const std::vector<Vector3> &all_pts,
    const std::vector<Vector3> &inlier_pts,
    const Vector3 &n_unit) {

    if (all_pts.empty() || inlier_pts.empty()) return 0.0f;
    Vector3 u, v;
    build_tangent_basis(n_unit, u, v);
    std::vector<float> us, vs;
    us.reserve(all_pts.size());
    vs.reserve(all_pts.size());
    const size_t step = std::max<size_t>(1u, all_pts.size() / 6000u);
    for (size_t i = 0; i < all_pts.size(); i += step) {
        us.push_back(all_pts[i].dot(u));
        vs.push_back(all_pts[i].dot(v));
    }
    float u0 = percentile_inplace(us, 0.03f), u1 = percentile_inplace(us, 0.97f);
    float v0 = percentile_inplace(vs, 0.03f), v1 = percentile_inplace(vs, 0.97f);
    float du = std::max(1e-4f, u1 - u0);
    float dv = std::max(1e-4f, v1 - v0);

    constexpr int kG = 24;
    uint8_t occ_all[kG * kG] = {};
    uint8_t occ_inl[kG * kG] = {};
    for (size_t i = 0; i < all_pts.size(); i += step) {
        int gx = std::clamp(int(((all_pts[i].dot(u) - u0) / du) * float(kG)), 0, kG - 1);
        int gy = std::clamp(int(((all_pts[i].dot(v) - v0) / dv) * float(kG)), 0, kG - 1);
        occ_all[gy * kG + gx] = 1u;
    }
    const size_t istep = std::max<size_t>(1u, inlier_pts.size() / 6000u);
    for (size_t i = 0; i < inlier_pts.size(); i += istep) {
        int gx = std::clamp(int(((inlier_pts[i].dot(u) - u0) / du) * float(kG)), 0, kG - 1);
        int gy = std::clamp(int(((inlier_pts[i].dot(v) - v0) / dv) * float(kG)), 0, kG - 1);
        occ_inl[gy * kG + gx] = 1u;
    }
    int c_all = 0, c_inl = 0;
    for (int k = 0; k < kG * kG; ++k) {
        if (occ_all[k]) c_all++;
        if (occ_inl[k]) c_inl++;
    }
    return (c_all > 0) ? (float(c_inl) / float(c_all)) : 0.0f;
}

struct SceneOrientationAnalysis {
    bool ok = false;
    bool should_prompt = false;
    std::string scene_class = "unknown"; // "ground" | "object_pedestal" | "ambiguous"
    std::string reason = "unknown";
    Vector3 up_normal = Vector3(0, 1, 0);
    Vector3 ground_anchor = Vector3(0, 0, 0);
    Transform3D target_xf = Transform3D();
    Transform3D delta_xf = Transform3D();
    bool wall_detected = false;
    float tilt_deg = 0.0f;
    float inlier_ratio = 0.0f;
    float one_sided = 0.0f;
    float footprint_coverage = 0.0f;
    float flatness_ratio = 1.0f;
    float mid_to_thin = 1.0f;
    float max_to_mid = 1.0f;
    float oblate_index = 1.0f;
    float total_span = 0.0f;
    float s_thin = 0.0f;
    float s_mid = 0.0f;
    float s_wide = 0.0f;
    float up_vote_total = 0.0f;
    float vote_sheet = 0.0f;
    float vote_onesided = 0.0f;
    float vote_sky_luma = 0.0f;
    float vote_world_prior = 0.0f;
    float pedestal_confidence = 0.0f;
};

static SceneOrientationAnalysis analyze_scene_orientation(const Ref<SplatEditSession> &p_session, int32_t p_obj_id, bool p_allow_forced_align) {
    SceneOrientationAnalysis out;
    if (p_session.is_null() || !p_session->has_asset()) {
        out.reason = "no-asset";
        return out;
    }
    Transform3D cur_xf = (p_obj_id >= 0) ? p_session->get_object_transform(p_obj_id) : p_session->get_object_transform(0);

    // Sample ALL active points (including sky/haze for up-sign sky stratification!) AND crisp surface points for geometry
    std::vector<AlignSamplePt> all_raw = sample_align_rich_points(p_session, p_obj_id, 32000u, 24u);
    if (all_raw.size() < 60u) {
        all_raw = sample_align_rich_points(p_session, p_obj_id, 24000u, 0u);
    }
    if (all_raw.size() < 30u) {
        out.reason = "insufficient-valid-samples";
        return out;
    }

    // Median & P96 Gaussian scale of opaque points -> filters giant blurry sky/fog domes out while preserving multi-LOD terrain!
    std::vector<float> scales;
    scales.reserve(all_raw.size());
    for (const auto &sp : all_raw) {
        if (sp.alpha_u8 >= 80u) scales.push_back(sp.max_scale);
    }
    if (scales.empty()) {
        for (const auto &sp : all_raw) scales.push_back(sp.max_scale);
    }
    std::vector<float> scales_copy = scales;
    const float med_scale = std::max(1e-5f, percentile_inplace(scales, 0.50f));
    const float p96_scale = std::max(med_scale, percentile_inplace(scales_copy, 0.96f));
    const float crisp_scale_cap = p96_scale * 2.4f;

    std::vector<AlignSamplePt> crisp_raw;
    crisp_raw.reserve(all_raw.size());
    for (const auto &sp : all_raw) {
        if (sp.alpha_u8 >= 72u && sp.max_scale <= crisp_scale_cap) crisp_raw.push_back(sp);
    }
    if (crisp_raw.size() < 200u) {
        crisp_raw.clear();
        for (const auto &sp : all_raw) {
            if (sp.alpha_u8 >= 48u) crisp_raw.push_back(sp);
        }
        if (crisp_raw.size() < 30u) crisp_raw = all_raw;
    }

    // Trim extreme 2%-98% per-axis outliers so stray runaway splats never corrupt PCA or RANSAC
    std::vector<float> rxs(crisp_raw.size()), rys(crisp_raw.size()), rzs(crisp_raw.size());
    for (size_t i = 0; i < crisp_raw.size(); ++i) {
        rxs[i] = crisp_raw[i].pos.x;
        rys[i] = crisp_raw[i].pos.y;
        rzs[i] = crisp_raw[i].pos.z;
    }
    float x_lo = percentile_inplace(rxs, 0.02f), x_hi = percentile_inplace(rxs, 0.98f);
    float y_lo = percentile_inplace(rys, 0.02f), y_hi = percentile_inplace(rys, 0.98f);
    float z_lo = percentile_inplace(rzs, 0.02f), z_hi = percentile_inplace(rzs, 0.98f);

    std::vector<Vector3> pts;
    pts.reserve(crisp_raw.size());
    for (const auto &sp : crisp_raw) {
        const Vector3 &p = sp.pos;
        if (p.x >= x_lo && p.x <= x_hi && p.y >= y_lo && p.y <= y_hi && p.z >= z_lo && p.z <= z_hi) {
            pts.push_back(p);
        }
    }
    if (pts.size() < 30u) {
        pts.clear();
        for (const auto &sp : crisp_raw) pts.push_back(sp.pos);
    }

    // Stage 1: Rotation-Invariant Intrinsic 3x3 Covariance PCA
    double mx = 0.0, my = 0.0, mz = 0.0;
    for (const auto &p : pts) { mx += p.x; my += p.y; mz += p.z; }
    const double inv_n = 1.0 / double(pts.size());
    mx *= inv_n; my *= inv_n; mz *= inv_n;
    const Vector3 centroid{float(mx), float(my), float(mz)};

    double cov[6] = {};
    for (const auto &p : pts) {
        double dx = p.x - mx, dy = p.y - my, dz = p.z - mz;
        cov[0] += dx * dx; cov[1] += dx * dy; cov[2] += dx * dz;
        cov[3] += dy * dy; cov[4] += dy * dz; cov[5] += dz * dz;
    }
    double evals[3];
    Vector3 evecs[3]; // evecs[0] = thinnest axis, evecs[1] = middle, evecs[2] = longest
    jacobi_eigen_3x3(cov, evals, evecs);

    float pca_spans[3] = {};
    for (int ax = 0; ax < 3; ++ax) {
        std::vector<float> proj(pts.size());
        for (size_t i = 0; i < pts.size(); ++i) proj[i] = pts[i].dot(evecs[ax]);
        std::vector<float> proj2 = proj;
        pca_spans[ax] = std::max(1e-4f, percentile_inplace(proj, 0.985f) - percentile_inplace(proj2, 0.015f));
    }
    // Re-order axes strictly by robust P5..P95 span ascending (immune to heavy-tail skewness!)
    int ord[3] = {0, 1, 2};
    std::sort(ord, ord + 3, [&](int a, int b) { return pca_spans[a] < pca_spans[b]; });
    const Vector3 e_thin = evecs[ord[0]].normalized();
    const Vector3 e_mid  = evecs[ord[1]].normalized();
    const Vector3 e_wide = evecs[ord[2]].normalized();
    const float s_thin = pca_spans[ord[0]];
    const float s_mid  = pca_spans[ord[1]];
    const float s_wide = pca_spans[ord[2]];
    const float total_span = std::sqrt(s_thin * s_thin + s_mid * s_mid + s_wide * s_wide);

    const float flatness = s_wide / std::max(1e-4f, s_thin);
    const float mid_to_thin = s_mid / std::max(1e-4f, s_thin);
    const float max_to_mid = s_wide / std::max(1e-4f, s_mid);
    const float oblate_index = mid_to_thin / std::max(1e-4f, max_to_mid);

    out.s_thin = s_thin;
    out.s_mid = s_mid;
    out.s_wide = s_wide;
    out.total_span = total_span;
    out.flatness_ratio = flatness;
    out.mid_to_thin = mid_to_thin;
    out.max_to_mid = max_to_mid;
    out.oblate_index = oblate_index;

    // Classify scene strictly with wide safety margin:
    // - SCENE_GROUND: broad horizontal slab (aerial/terrain/architecture: oblate_index >= 1.55 & mid_to_thin >= 1.75)
    // - Indoor room fallback: oblate_index >= 1.25 & mid_to_thin >= 1.40 (verified later by strict broad-floor check)
    // - SMALL OBJECT / NON-GROUND PROP: oblate_index < 1.25 -> strictly abstain from auto-prompting!
    //   Empirical verification on figurines (e.g. 初音未来.sog) confirms pure geometry cannot unambiguously separate
    //   an unphotographed hollow base from dense hair/head or distinguish standing figurines from horizontal props,
    //   so auto-detection safely abstains (zero false tilts, zero risk to aerial/ground scenes; user uses U/L tools).
    const bool is_strong_ground_shape = (mid_to_thin >= 1.75f && flatness >= 2.20f && oblate_index >= 1.55f);
    const bool is_room_candidate = (!is_strong_ground_shape && mid_to_thin >= 1.40f && flatness >= 1.65f && oblate_index >= 1.25f);

    if (!is_strong_ground_shape && !is_room_candidate && !p_allow_forced_align) {
        out.ok = true;
        out.scene_class = (oblate_index < 1.25f) ? "small_object" : "ambiguous";
        out.should_prompt = false;
        out.reason = (oblate_index < 1.25f) ? "small-object-skipped-for-safety" : "not-scene-like-aspect";
        return out;
    }

    // =========================================================================
    // BRANCH B: Aerial / Architectural / Indoor Ground-Plane Alignment
    // =========================================================================
    // Intrinsic vertical thickness tolerance (FIXES slab explosion on wide flat aerial terrains like 妖娆塞上!)
    const float tol = std::clamp(s_thin * 0.075f, s_wide * 0.0018f, s_wide * 0.018f);
    const float slab = tol * 1.5f;

    AlignLCG rng(4219u);
    std::vector<AlignPlaneCandidate> candidates;
    candidates.reserve(96);
    const size_t stride = std::max<size_t>(1u, pts.size() / 2800u);
    const float sample_total = float(std::max<size_t>(1u, (pts.size() + stride - 1u) / stride));

    auto eval_and_push_plane = [&](const Vector3 &raw_n, const Vector3 &anchor_pt) {
        Vector3 nrm = raw_n.normalized();
        if (nrm.length_squared() < 0.5f) return;
        int inliers = 0, pos_side = 0, neg_side = 0;
        float d0 = nrm.dot(anchor_pt);
        for (size_t i = 0; i < pts.size(); i += stride) {
            float sd = nrm.dot(pts[i]) - d0;
            if (std::fabs(sd) <= tol) inliers++;
            else if (sd > slab) pos_side++;
            else if (sd < -slab) neg_side++;
        }
        if (inliers < 24) return;
        Vector3 cand_n = (neg_side > pos_side) ? -nrm : nrm;
        float off_total = float(std::max(1, pos_side + neg_side));
        float one_sided = (pos_side + neg_side >= 16) ? (float(std::max(pos_side, neg_side)) / off_total) : 0.75f;

        // Orientation-symmetric score (NO broken -Y penalty!): favor broad planar sheets aligned with scene thin axis
        float thin_align = std::fabs(cand_n.dot(e_thin));
        float thin_bonus = (flatness >= 2.5f) ? (0.55f + 0.55f * thin_align) : (0.85f + 0.15f * thin_align);
        double score = (double(inliers) / double(sample_total)) * (0.45 + 0.55 * double(one_sided)) * double(thin_bonus);

        float d_signed = cand_n.dot(anchor_pt);
        bool merged = false;
        for (auto &prev : candidates) {
            if (std::fabs(prev.normal.dot(cand_n)) > 0.96f &&
                std::fabs(std::fabs(prev.d) - std::fabs(d_signed)) < tol * 3.5f &&
                prev.normal.dot(cand_n) > 0.0f) {
                if (score > prev.score) {
                    prev.score = score;
                    prev.inliers = inliers;
                    prev.normal = cand_n;
                    prev.anchor = anchor_pt;
                    prev.d = d_signed;
                    prev.one_sidedness = one_sided;
                }
                merged = true;
                break;
            }
        }
        if (!merged) {
            candidates.push_back({score, inliers, cand_n, anchor_pt, d_signed, one_sided, 0.0f});
        }
    };

    // 1. Deterministic PCA-thin-axis plane seeds at key height quantiles (guarantees optimal terrain plane is always tested!)
    {
        std::vector<float> h_thin(pts.size());
        for (size_t i = 0; i < pts.size(); ++i) h_thin[i] = pts[i].dot(e_thin);
        const float qs[7] = {0.08f, 0.16f, 0.26f, 0.50f, 0.74f, 0.84f, 0.92f};
        for (float q : qs) {
            std::vector<float> hc = h_thin;
            float hq = percentile_inplace(hc, q);
            Vector3 anch = centroid + e_thin * (hq - centroid.dot(e_thin));
            eval_and_push_plane(e_thin, anch);
        }
    }

    // 2. Random 3-point RANSAC triplets (finds exact tilted ground slabs even if buildings skew global PCA!)
    for (int it = 0; it < 360; ++it) {
        const Vector3 &a = pts[rng.next_index(pts.size())];
        const Vector3 &b = pts[rng.next_index(pts.size())];
        const Vector3 &c = pts[rng.next_index(pts.size())];
        Vector3 nrm = (b - a).cross(c - a);
        float len = nrm.length();
        if (len < 1e-6f) continue;
        eval_and_push_plane(nrm / len, a);
    }

    std::sort(candidates.begin(), candidates.end(), [](const AlignPlaneCandidate &u, const AlignPlaneCandidate &v) {
        return u.score > v.score;
    });

    // Refine top 6 candidates with full Jacobi PCA + 2D horizontal footprint coverage scoring!
    Vector3 best_normal = e_thin;
    Vector3 best_anchor = centroid;
    float best_inlier_ratio = 0.0f;
    float best_one_sided = 0.0f;
    float best_coverage = 0.0f;
    double best_refined_score = -1.0;

    const size_t top_k = std::min<size_t>(candidates.size(), 6u);
    for (size_t ci = 0; ci < top_k; ++ci) {
        const auto &cand = candidates[ci];
        float d0 = cand.normal.dot(cand.anchor);
        std::vector<Vector3> inl;
        inl.reserve(pts.size() / 4u);
        for (const auto &p : pts) {
            if (std::fabs(cand.normal.dot(p) - d0) <= tol * 1.25f) inl.push_back(p);
        }
        if (inl.size() < 24u) continue;
        Vector3 ref_n, ref_c;
        refine_plane_normal_pca(inl, cand.normal, ref_n, ref_c);

        // Re-count one-sidedness relative to refined plane
        int pos_c = 0, neg_c = 0;
        float dr = ref_n.dot(ref_c);
        for (const auto &p : pts) {
            float sd = ref_n.dot(p) - dr;
            if (sd > slab) pos_c++;
            else if (sd < -slab) neg_c++;
        }
        if (neg_c > pos_c) ref_n = -ref_n;
        int off_c = pos_c + neg_c;
        float os = (off_c >= 30) ? (float(std::max(pos_c, neg_c)) / float(off_c)) : 0.72f;
        float ir = float(inl.size()) / float(std::max<size_t>(1u, pts.size()));
        float cov2d = compute_plane_footprint_coverage(pts, inl, ref_n);
        float thin_align = std::fabs(ref_n.dot(e_thin));
        float thin_bonus = (flatness >= 2.5f) ? (0.45f + 0.55f * thin_align) : 1.0f;
        double rscore = double(ir) * (0.35 + 0.65 * double(cov2d)) * (0.45 + 0.55 * double(os)) * double(thin_bonus);
        if (rscore > best_refined_score) {
            best_refined_score = rscore;
            best_normal = ref_n;
            best_anchor = ref_c;
            best_inlier_ratio = ir;
            best_one_sided = os;
            best_coverage = cov2d;
        }
    }

    // =========================================================================
    // Stage 3: 5-Cue Physical Up-Sign Disambiguation (+best_normal vs -best_normal)
    // Handles +Y, -Y (OpenCV), +Z, -Z, AND detached overhead flat sky-caps (like 展览馆)!
    // =========================================================================
    Vector3 axis_n = best_normal.normalized();
    Vector3 tu, tv;
    build_tangent_basis(axis_n, tu, tv);

    // Project crisp surface points onto axis_n and (tu, tv)
    std::vector<float> ch(pts.size()), cu(pts.size()), cv(pts.size());
    for (size_t i = 0; i < pts.size(); ++i) {
        ch[i] = pts[i].dot(axis_n);
        cu[i] = pts[i].dot(tu);
        cv[i] = pts[i].dot(tv);
    }
    std::vector<float> ch_tmp = ch, cu_tmp = cu, cv_tmp = cv;
    float h_p02 = percentile_inplace(ch_tmp, 0.02f);
    float h_p98 = percentile_inplace(ch_tmp, 0.98f);
    float h_med = percentile_inplace(ch_tmp, 0.50f);
    float h_span = std::max(1e-4f, h_p98 - h_p02);
    float u_lo = percentile_inplace(cu_tmp, 0.03f), u_hi = percentile_inplace(cu_tmp, 0.97f);
    float v_lo = percentile_inplace(cv_tmp, 0.03f), v_hi = percentile_inplace(cv_tmp, 0.97f);
    float du = std::max(1e-4f, u_hi - u_lo);
    float dv = std::max(1e-4f, v_hi - v_lo);

    // Cue 1: Horizontal Footprint Sheet Position, Taper & Detached Overhead Sky-Cap Detection
    constexpr int kBins = 20;
    constexpr int kCellG = 28;
    std::vector<uint8_t> bin_occ(kBins * kCellG * kCellG, 0u);
    int bin_pts[kBins] = {};
    for (size_t i = 0; i < pts.size(); ++i) {
        int b = std::clamp(int(((ch[i] - h_p02) / h_span) * float(kBins)), 0, kBins - 1);
        int gx = std::clamp(int(((cu[i] - u_lo) / du) * float(kCellG)), 0, kCellG - 1);
        int gy = std::clamp(int(((cv[i] - v_lo) / dv) * float(kCellG)), 0, kCellG - 1);
        bin_occ[(b * kCellG + gy) * kCellG + gx] = 1u;
        bin_pts[b]++;
    }
    int bin_area[kBins] = {};
    int max_area = 1;
    int total_bin_pts = 0;
    for (int b = 0; b < kBins; ++b) {
        int a = 0;
        const uint8_t *row = &bin_occ[b * kCellG * kCellG];
        for (int k = 0; k < kCellG * kCellG; ++k) a += row[k];
        bin_area[b] = a;
        if (a > max_area) max_area = a;
        total_bin_pts += bin_pts[b];
    }

    // Detached Overhead Sky-Cap / Artificial Top-Plane Detector:
    // Real ground supports buildings DIRECTLY on top of it (continuous high density right next to ground).
    // An artificial flat sky-cap/ceiling sheet sits at one extreme separated by a deep low-density air gap
    // from the bulk (>50%) of the scene on the far side!
    auto detect_detached_cap = [&](bool check_low_end) -> float {
        int b_end = check_low_end ? 0 : (kBins - 1);
        int dir = check_low_end ? 1 : -1;
        int cap_pts = bin_pts[b_end] + bin_pts[b_end + dir];
        int cap_area = std::max(bin_area[b_end], bin_area[b_end + dir]);
        if (cap_pts < int(float(total_bin_pts) * 0.12f) || cap_area < int(float(max_area) * 0.65f)) return 0.0f;
        // Look at the next 2 slices immediately adjacent to the end sheet (indices 2..5 from that end)
        int gap_min_pts = std::min(bin_pts[b_end + 2 * dir] + bin_pts[b_end + 3 * dir],
                                   bin_pts[b_end + 3 * dir] + bin_pts[b_end + 4 * dir]);
        int gap_min_area = std::min(std::max(bin_area[b_end + 2 * dir], bin_area[b_end + 3 * dir]),
                                    std::max(bin_area[b_end + 3 * dir], bin_area[b_end + 4 * dir]));
        // Count the bulk scene mass on the FAR side across the gap (slices 6..19 from that end)
        int far_mass = 0;
        int far_peak_pts = 0;
        for (int k = 6; k < kBins; ++k) {
            int idx = check_low_end ? k : (kBins - 1 - k);
            far_mass += bin_pts[idx];
            if (k + 1 < kBins) {
                int idx2 = check_low_end ? (k + 1) : (kBins - 2 - k);
                far_peak_pts = std::max(far_peak_pts, bin_pts[idx] + bin_pts[idx2]);
            }
        }
        // Signature of a detached floating sky-cap:
        // 1. Sharp cliff drop right after the cap (gap <= 22% of cap_pts AND gap_area <= 32% of cap_area)
        // 2. Mass RISES BACK UP significantly across the gap into the real buildings/ground (far_peak >= 2.2 * gap AND far_mass >= 50%)
        bool has_air_gap = (float(gap_min_pts) <= float(cap_pts) * 0.22f) && (float(gap_min_area) <= float(cap_area) * 0.35f);
        bool has_far_body = (far_mass >= int(float(total_bin_pts) * 0.50f)) && (float(far_peak_pts) >= float(std::max(1, gap_min_pts)) * 2.2f);
        if (has_air_gap && has_far_body) {
            return 1.0f;
        }
        return 0.0f;
    };
    float cap_at_lo = detect_detached_cap(true);  // If 1.0 -> low end is a floating SKY-CAP, so -axis_n is UP!
    float cap_at_hi = detect_detached_cap(false); // If 1.0 -> high end is a floating SKY-CAP, so +axis_n is UP!

    // Area-weighted centroid of dominant ground-sheet slices (excluding a detected floating sky-cap!)
    int b_start = (cap_at_lo > 0.5f) ? 4 : 0;
    int b_end_i = (cap_at_hi > 0.5f) ? (kBins - 4) : kBins;
    int eff_max_area = 1;
    for (int b = b_start; b < b_end_i; ++b) eff_max_area = std::max(eff_max_area, bin_area[b]);
    double sheet_num = 0.0, sheet_den = 0.0;
    for (int b = b_start; b < b_end_i; ++b) {
        if (bin_area[b] >= int(float(eff_max_area) * 0.65f)) {
            double w = double(bin_area[b]) * double(bin_area[b]);
            sheet_num += w * ((double(b) + 0.5) / double(kBins));
            sheet_den += w;
        }
    }
    float q_sheet = (sheet_den > 0.0) ? float(sheet_num / sheet_den) : 0.5f;
    float bot_area = 0.0f, top_area = 0.0f;
    for (int b = 0; b < 5; ++b) {
        if (b >= b_start) bot_area += float(bin_area[b]);
        if (kBins - 1 - b < b_end_i) top_area += float(bin_area[kBins - 1 - b]);
    }
    float taper_signal = (bot_area - top_area) / std::max(1.0f, bot_area + top_area);
    float sheet_pos_signal = std::clamp((0.50f - q_sheet) * 2.5f, -1.0f, 1.0f);
    float vote_sheet = 3.0f * (0.60f * sheet_pos_signal + 0.40f * taper_signal) + 6.0f * (cap_at_hi - cap_at_lo);

    // Cue 2: One-Sided Mass Relative to Refined Dominant Ground Plane (inverted if the plane WAS a detached sky-cap!)
    int above_g = 0, below_g = 0;
    float dg = axis_n.dot(best_anchor);
    for (const auto &p : pts) {
        float sd = axis_n.dot(p) - dg;
        if (sd > slab) above_g++;
        else if (sd < -slab) below_g++;
    }
    float onesided_signed = (above_g + below_g >= 30) ? (float(above_g - below_g) / float(above_g + below_g)) : 0.0f;
    // If best_anchor sat inside the detached sky-cap, its one-sidedness points DOWN into the scene, NOT up!
    float anchor_u = (dg - h_p02) / h_span;
    if ((cap_at_lo > 0.5f && anchor_u < 0.20f) || (cap_at_hi > 0.5f && anchor_u > 0.80f)) {
        onesided_signed = -onesided_signed;
    }
    float vote_onesided = 2.4f * onesided_signed;

    // Cue 3: Sky Dome / Large Splat Scale & Sunlit Luminance Stratification (ALL active samples within local scene volume!)
    double luma_hi_sum = 0.0, luma_lo_sum = 0.0;
    double lscale_hi_sum = 0.0, lscale_lo_sum = 0.0;
    int luma_hi_cnt = 0, luma_lo_cnt = 0;
    int sky_hi_cnt = 0, sky_lo_cnt = 0;
    const float u_pad = du * 1.25f, v_pad = dv * 1.25f;
    const float h_ext = std::max(h_span * 1.2f, s_wide * 0.45f);
    for (const auto &sp : all_raw) {
        float pu = sp.pos.dot(tu);
        float pv = sp.pos.dot(tv);
        if (pu < u_lo - u_pad || pu > u_hi + u_pad || pv < v_lo - v_pad || pv > v_hi + v_pad) continue;
        float ph = sp.pos.dot(axis_n);
        if (ph < h_p02 - h_ext || ph > h_p98 + h_ext) continue;

        bool is_sky_blob = (sp.max_scale > med_scale * 2.2f) && (sp.luma > 0.56f || sp.blue_excess > 0.05f);
        if (ph > h_med + h_span * 0.12f) {
            if (sp.alpha_u8 >= 64u && ph <= h_p98 + h_span * 0.25f) {
                luma_hi_sum += double(sp.luma);
                lscale_hi_sum += double(std::log(std::max(1e-6f, sp.max_scale)));
                luma_hi_cnt++;
            }
            if (is_sky_blob) sky_hi_cnt++;
        } else if (ph < h_med - h_span * 0.12f) {
            if (sp.alpha_u8 >= 64u && ph >= h_p02 - h_span * 0.25f) {
                luma_lo_sum += double(sp.luma);
                lscale_lo_sum += double(std::log(std::max(1e-6f, sp.max_scale)));
                luma_lo_cnt++;
            }
            if (is_sky_blob) sky_lo_cnt++;
        }
    }
    float sky_sig = (sky_hi_cnt + sky_lo_cnt >= 16)
        ? (float(sky_hi_cnt - sky_lo_cnt) / float(sky_hi_cnt + sky_lo_cnt))
        : 0.0f;
    float mean_luma_hi = (luma_hi_cnt >= 20) ? float(luma_hi_sum / double(luma_hi_cnt)) : 0.5f;
    float mean_luma_lo = (luma_lo_cnt >= 20) ? float(luma_lo_sum / double(luma_lo_cnt)) : 0.5f;
    float luma_sig = std::clamp((mean_luma_hi - mean_luma_lo) / 0.14f, -1.0f, 1.0f);
    float mean_ls_hi = (luma_hi_cnt >= 20) ? float(lscale_hi_sum / double(luma_hi_cnt)) : 0.0f;
    float mean_ls_lo = (luma_lo_cnt >= 20) ? float(lscale_lo_sum / double(luma_lo_cnt)) : 0.0f;
    float scale_sig = std::clamp((mean_ls_hi - mean_ls_lo) / 0.55f, -1.0f, 1.0f);
    float vote_sky_luma = 3.6f * (0.45f * sky_sig + 0.30f * scale_sig + 0.25f * luma_sig);

    // Cue 4: Gentle Raw World-Y Tie-Breaker (only decides when physical cues cancel out in symmetric indoor rooms!)
    float vote_world_prior = (std::fabs(axis_n.y) > 0.90f) ? (0.55f * (axis_n.y > 0.0f ? 1.0f : -1.0f)) : 0.0f;

    float total_vote = vote_sheet + vote_onesided + vote_sky_luma + vote_world_prior;
    if (total_vote < 0.0f) {
        axis_n = -axis_n;
    }

    // Recompute exact ground elevation along finalized +axis_n (snap bottom ground sheet to Y=0!)
    float anchor_h = 0.0f;
    {
        std::vector<float> inl_h;
        inl_h.reserve(pts.size() / 4u);
        float d_chk = axis_n.dot(best_anchor);
        for (const auto &p : pts) {
            float hp = p.dot(axis_n);
            if (std::fabs(hp - d_chk) <= tol * 1.4f) inl_h.push_back(hp);
        }
        // If best_anchor sat on a high roof/ceiling instead of the lower floor, snap anchor to lower ground percentile
        std::vector<float> all_h(pts.size());
        for (size_t i = 0; i < pts.size(); ++i) all_h[i] = pts[i].dot(axis_n);
        float p06_h = percentile_inplace(all_h, 0.06f);
        float p35_h = percentile_inplace(all_h, 0.35f);
        if (!inl_h.empty()) {
            float med_inl = percentile_inplace(inl_h, 0.50f);
            anchor_h = (med_inl <= p35_h) ? med_inl : p06_h;
        } else {
            anchor_h = p06_h;
        }
        best_anchor = centroid + axis_n * (anchor_h - centroid.dot(axis_n));
    }

    Basis rot_ground = rotation_from_to(axis_n, Vector3(0, 1, 0));
    std::vector<Vector3> leveled;
    leveled.reserve(pts.size());
    for (const auto &p : pts) leveled.push_back(rot_ground.xform(p));
    float ground_y = rot_ground.xform(best_anchor).y;

    // Stage 4: Dominant vertical wall detection with 90-deg angle histogram voting
    std::vector<Vector3> wall_pts;
    wall_pts.reserve(leveled.size());
    for (const auto &p : leveled) {
        if (p.y > ground_y + tol * 2.2f) wall_pts.push_back(p);
    }

    float yaw_angle = 0.0f;
    bool wall_detected = false;
    if (wall_pts.size() >= 60u) {
        float angle_bins[90] = {};
        const size_t w_stride = std::max<size_t>(1u, wall_pts.size() / 2000u);
        const float min_wall_votes = float(std::min<size_t>(wall_pts.size(), 2000u)) * 0.06f;
        for (int it = 0; it < 220; ++it) {
            const Vector3 &a = wall_pts[rng.next_index(wall_pts.size())];
            const Vector3 &b = wall_pts[rng.next_index(wall_pts.size())];
            float dx = b.x - a.x;
            float dz = b.z - a.z;
            float l = std::sqrt(dx * dx + dz * dz);
            if (l < s_wide * 0.03f) continue;
            float nx = -dz / l;
            float nz = dx / l;
            float d = nx * a.x + nz * a.z;
            int count = 0;
            for (size_t i = 0; i < wall_pts.size(); i += w_stride) {
                if (std::fabs(nx * wall_pts[i].x + nz * wall_pts[i].z - d) <= tol * 1.2f) count++;
            }
            if (float(count) > min_wall_votes) {
                float deg = std::atan2(nz, nx) * (180.0f / float(kPi));
                deg = std::fmod(std::fmod(deg, 90.0f) + 90.0f, 90.0f);
                int bin = std::clamp(int(std::floor(deg)), 0, 89);
                angle_bins[bin] += float(count) * float(count);
            }
        }
        int best_bin = -1;
        float best_vote = 0.0f;
        for (int b = 0; b < 90; ++b) {
            float v = angle_bins[(b + 89) % 90] * 0.5f + angle_bins[b] + angle_bins[(b + 1) % 90] * 0.5f;
            if (v > best_vote) {
                best_vote = v;
                best_bin = b;
            }
        }
        if (best_bin >= 0 && best_vote > 0.0f) {
            wall_detected = true;
            float raw_rad = (float(best_bin) + 0.5f) * (float(kPi) / 180.0f);
            float snap = std::round(raw_rad / (float(kPi) * 0.5f)) * (float(kPi) * 0.5f);
            yaw_angle = -(snap - raw_rad);
        }
    }

    Basis total_rot = Basis(Vector3(0, 1, 0), yaw_angle) * rot_ground;

    // Center XZ median at (0, 0) and rest ground anchor on Y = 0
    std::vector<float> final_xs, final_zs;
    final_xs.reserve(pts.size());
    final_zs.reserve(pts.size());
    for (const auto &p : pts) {
        Vector3 q = total_rot.xform(p);
        final_xs.push_back(q.x);
        final_zs.push_back(q.z);
    }
    float med_x = percentile_inplace(final_xs, 0.5f);
    float med_z = percentile_inplace(final_zs, 0.5f);
    Vector3 anchor_after = total_rot.xform(best_anchor);

    Transform3D delta_xf(total_rot, Vector3(-med_x, -anchor_after.y, -med_z));
    Transform3D target_xf = delta_xf * cur_xf;
    float tilt_deg = std::acos(std::clamp(axis_n.y, -1.0f, 1.0f)) * (180.0f / float(kPi));

    // Room fallback must prove a genuine broad flat floor; strong ground shape allows rolling hills/terrains too!
    bool plane_valid = is_strong_ground_shape
        ? (best_inlier_ratio >= 0.08f && best_coverage >= 0.20f)
        : (best_inlier_ratio >= 0.22f && best_coverage >= 0.50f && best_one_sided >= 0.85f);
    bool should_prompt = plane_valid && (tilt_deg >= 4.0f);

    out.ok = true;
    out.scene_class = "ground";
    out.up_normal = axis_n;
    out.ground_anchor = best_anchor;
    out.delta_xf = delta_xf;
    out.target_xf = target_xf;
    out.wall_detected = wall_detected;
    out.tilt_deg = tilt_deg;
    out.inlier_ratio = best_inlier_ratio;
    out.one_sided = best_one_sided;
    out.footprint_coverage = best_coverage;
    out.up_vote_total = total_vote;
    out.vote_sheet = vote_sheet;
    out.vote_onesided = vote_onesided;
    out.vote_sky_luma = vote_sky_luma;
    out.vote_world_prior = vote_world_prior;
    out.should_prompt = should_prompt;
    out.reason = should_prompt
        ? ((tilt_deg >= 150.0f) ? "upside-down-scene-detected" : "tilted-scene-detected")
        : (tilt_deg < 4.0f ? "already-level" : "criteria-not-met");
    return out;
}

} // anonymous namespace

void SplatAlgorithms::reset_task_state() {
    g_algo_cancel.store(false, std::memory_order_release);
    g_algo_progress.store(0.0f, std::memory_order_relaxed);
    std::lock_guard<std::mutex> lk(g_algo_stage_mtx);
    g_algo_stage.clear();
}

void SplatAlgorithms::request_cancel() {
    g_algo_cancel.store(true, std::memory_order_release);
}

bool SplatAlgorithms::is_cancel_requested() {
    return g_algo_cancel.load(std::memory_order_acquire);
}

Dictionary SplatAlgorithms::get_task_progress() {
    Dictionary d;
    d["progress"] = g_algo_progress.load(std::memory_order_relaxed);
    d["canceled"] = g_algo_cancel.load(std::memory_order_relaxed);
    {
        std::lock_guard<std::mutex> lk(g_algo_stage_mtx);
        d["stage"] = String::utf8(g_algo_stage.c_str());
    }
    return d;
}

Dictionary SplatAlgorithms::compute_auto_align(const Ref<SplatEditSession> &p_session, int32_t p_obj_id) {
    Dictionary res;
    SceneOrientationAnalysis an = analyze_scene_orientation(p_session, p_obj_id, true);
    if (!an.ok) {
        res["ok"] = false;
        res["error"] = String::utf8(an.reason.c_str());
        return res;
    }
    res["ok"] = true;
    res["scene_class"] = String::utf8(an.scene_class.c_str());
    res["transform"] = an.target_xf;
    res["delta_transform"] = an.delta_xf;
    res["wall_detected"] = an.wall_detected;
    res["tilt_deg"] = an.tilt_deg;
    res["inlier_ratio"] = an.inlier_ratio;
    res["one_sided"] = an.one_sided;
    res["footprint_coverage"] = an.footprint_coverage;
    res["span"] = an.total_span;
    res["up_normal"] = an.up_normal;
    res["up_vote_total"] = an.up_vote_total;
    res["vote_sheet"] = an.vote_sheet;
    res["vote_onesided"] = an.vote_onesided;
    res["vote_sky_luma"] = an.vote_sky_luma;
    res["vote_world_prior"] = an.vote_world_prior;
    res["oblate_index"] = an.oblate_index;
    res["pedestal_confidence"] = an.pedestal_confidence;
    return res;
}

Dictionary SplatAlgorithms::detect_tilted_scene(const Ref<SplatEditSession> &p_session, int32_t p_obj_id) {
    Dictionary res;
    res["ok"] = false;
    res["should_prompt"] = false;
    if (p_session.is_null() || !p_session->has_asset()) {
        res["reason"] = "no-asset";
        return res;
    }
    if (p_session->get_point_count() < 10000) {
        res["reason"] = "point-count-too-small";
        return res;
    }

    SceneOrientationAnalysis an = analyze_scene_orientation(p_session, p_obj_id, false);
    res["ok"] = an.ok;
    res["should_prompt"] = an.should_prompt;
    res["scene_class"] = String::utf8(an.scene_class.c_str());
    res["reason"] = String::utf8(an.reason.c_str());
    res["tilt_deg"] = an.tilt_deg;
    res["inlier_ratio"] = an.inlier_ratio;
    res["one_sided_ratio"] = an.one_sided;
    res["footprint_coverage"] = an.footprint_coverage;
    res["total_span"] = an.total_span;
    res["flatness_ratio"] = an.flatness_ratio;
    res["mid_to_thin"] = an.mid_to_thin;
    res["max_to_mid"] = an.max_to_mid;
    res["oblate_index"] = an.oblate_index;
    res["up_normal"] = an.up_normal;
    res["up_vote_total"] = an.up_vote_total;
    res["vote_sheet"] = an.vote_sheet;
    res["vote_onesided"] = an.vote_onesided;
    res["vote_sky_luma"] = an.vote_sky_luma;
    res["vote_world_prior"] = an.vote_world_prior;
    res["pedestal_confidence"] = an.pedestal_confidence;
    if (an.should_prompt) {
        res["transform"] = an.target_xf;
        res["wall_detected"] = an.wall_detected;
    }
    return res;
}

Transform3D SplatAlgorithms::compute_vertical_align(const Transform3D &p_current, const Vector3 &p0, const Vector3 &p1, bool p_flip) {
    Vector3 diff = p1 - p0;
    if (diff.length_squared() < 1e-10f) return p_current;
    Vector3 dir = diff.normalized();
    if (p_flip) dir = -dir;
    Basis rot = rotation_from_to(dir, Vector3(0, 1, 0));
    Vector3 shift = p0 - rot.xform(p0);
    return Transform3D(rot, shift) * p_current;
}

Transform3D SplatAlgorithms::compute_plane_align(const Ref<SplatEditSession> &p_session, const Transform3D &p_current, const Vector3 &p0, const Vector3 &p1, const Vector3 &p2, bool p_flip) {
    Vector3 cross = (p1 - p0).cross(p2 - p0);
    if (cross.length_squared() < 1e-10f) return p_current;
    Vector3 nrm = cross.normalized();

    // 1:1 V1.9 alignment.js:96-108 — Orient denser side (skipping deleted/hidden) toward +Y
    if (p_session.is_valid() && p_session->has_asset()) {
        auto asset = p_session->asset_ptr();
        const auto &state = p_session->state_vec();
        const uint32_t n = asset->point_count;
        uint32_t step = std::max(1u, n / 25000u);
        int pos_cnt = 0, neg_cnt = 0;
        for (uint32_t i = 0; i < n; i += step) {
            if (state[i] & (splat::FLAG_DELETED | splat::FLAG_HIDDEN)) continue;
            Vector3 wp = p_current.xform(Vector3(asset->geom[i].px, asset->geom[i].py, asset->geom[i].pz));
            if ((wp - p0).dot(nrm) >= 0.0f) pos_cnt++;
            else neg_cnt++;
        }
        if (neg_cnt > pos_cnt) nrm = -nrm;
    }
    if (p_flip) nrm = -nrm;
    Basis rot = rotation_from_to(nrm, Vector3(0, 1, 0));
    // 1:1 V1.9 alignment.js:111-115 — Ground triangle centroid onto Y = 0
    Vector3 center = (p0 + p1 + p2) * (1.0f / 3.0f);
    Vector3 rot_center = rot.xform(center);
    Transform3D delta(rot, Vector3(0.0f, -rot_center.y, 0.0f));
    return delta * p_current;
}

Transform3D SplatAlgorithms::compute_opencv_yup_flip(const Ref<SplatEditSession> &p_session, const Transform3D &p_current) {
    Basis rot_x180(Vector3(1, 0, 0), float(kPi));
    Transform3D flipped = Transform3D(rot_x180, Vector3()) * p_current;
    if (p_session.is_valid() && p_session->has_asset()) {
        auto asset = p_session->asset_ptr();
        const auto &state = p_session->state_vec();
        const uint32_t n = asset->point_count;
        uint32_t step = std::max(1u, n / 16000u);
        std::vector<float> ys;
        ys.reserve(16000);
        for (uint32_t i = 0; i < n; i += step) {
            if (state[i] & (splat::FLAG_DELETED | splat::FLAG_HIDDEN)) continue;
            ys.push_back(flipped.xform(Vector3(asset->geom[i].px, asset->geom[i].py, asset->geom[i].pz)).y);
        }
        if (!ys.empty()) {
            float floor_y = percentile_inplace(ys, 0.05f);
            flipped.origin.y -= floor_y;
        }
    }
    return flipped;
}

Transform3D SplatAlgorithms::compute_flip_180_around_pivot(const Transform3D &p_current, const Vector3 &p_pivot) {
    Basis rot_x180(Vector3(1, 0, 0), float(kPi));
    Vector3 shift = p_pivot - rot_x180.xform(p_pivot);
    return Transform3D(rot_x180, shift) * p_current;
}

namespace {
// 63-bit spatial voxel key (21 bits/axis = [-1,048,576 .. +1,048,574] per axis, bit63 free for flag, UINT64_MAX = skipped)
constexpr int64_t kOff21 = 1LL << 20;
constexpr int64_t kMaxCoord21 = (1LL << 21) - 2LL;
constexpr uint64_t kMask21 = (1ULL << 21) - 1ULL;
constexpr uint64_t kKeyMask63 = (1ULL << 63) - 1ULL;
constexpr uint64_t kCandBit63 = 1ULL << 63;
constexpr uint64_t kSkippedKey63 = ~uint64_t(0);
// Companion Design #2: 256 spatial 16x16x16 macro-block shards -> 4x load-balance granularity up to 64 threads + high L2 hit rate!
constexpr uint32_t kNumVoxelShards = splat::kVoxelSpatialShards;

inline uint64_t pack_voxel_key63(int64_t ix, int64_t iy, int64_t iz) {
    uint64_t ux = uint64_t(std::clamp(ix + kOff21, 0LL, kMaxCoord21));
    uint64_t uy = uint64_t(std::clamp(iy + kOff21, 0LL, kMaxCoord21));
    uint64_t uz = uint64_t(std::clamp(iz + kOff21, 0LL, kMaxCoord21));
    return (ux << 42) | (uy << 21) | uz;
}

inline void unpack_voxel_key63(uint64_t k, int64_t &ix, int64_t &iy, int64_t &iz) {
    ix = int64_t((k >> 42) & kMask21) - kOff21;
    iy = int64_t((k >> 21) & kMask21) - kOff21;
    iz = int64_t(k & kMask21) - kOff21;
}

inline uint64_t mix64_voxel(uint64_t k) {
    k ^= k >> 33;
    k *= 0xff51afd7ed558ccdULL;
    k ^= k >> 33;
    k *= 0xc4ceb9fe1a85ec53ULL;
    return k ^ (k >> 33);
}

inline uint32_t voxel_shard_of(uint64_t k) {
    // 16x16x16 spatial block sharding: keeps >82% of 3x3x3 neighbor probes inside the SAME L2-resident shard!
    uint64_t bx = (k >> 46) & 0x1FFFFULL;
    uint64_t by = (k >> 25) & 0x1FFFFULL;
    uint64_t bz = (k >> 4) & 0x1FFFFULL;
    uint64_t bk = (bx << 34) ^ (by << 17) ^ bz;
    return uint32_t(mix64_voxel(bk) & (kNumVoxelShards - 1u));
}

inline size_t next_pow2_min16(size_t v) {
    size_t c = 16u;
    while (c < v) c <<= 1u;
    return c;
}

// Dynamically sized flat open-addressing map (strictly load-factor <= 0.50 -> mathematically impossible to hang/overflow!)
struct ShardU32Table {
    static constexpr uint64_t kEmpty = ~uint64_t(0);
    std::vector<uint64_t> keys;
    std::vector<uint32_t> vals;
    uint32_t mask = 0;

    void init_exact(size_t unique_count) {
        if (unique_count == 0u) {
            keys.clear();
            vals.clear();
            mask = 0u;
            return;
        }
        size_t cap = next_pow2_min16(unique_count * 2u + 8u);
        keys.assign(cap, kEmpty);
        vals.assign(cap, 0u);
        mask = uint32_t(cap - 1u);
    }

    inline void insert_unique(uint64_t k, uint32_t v) {
        uint32_t s = uint32_t(mix64_voxel(k)) & mask;
        while (keys[s] != kEmpty) {
            s = (s + 1u) & mask;
        }
        keys[s] = k;
        vals[s] = v;
    }

    inline uint32_t find_or_zero(uint64_t k) const {
        if (keys.empty()) return 0u;
        uint32_t s = uint32_t(mix64_voxel(k)) & mask;
        while (true) {
            uint64_t cur = keys[s];
            if (cur == k) return vals[s];
            if (cur == kEmpty) return 0u;
            s = (s + 1u) & mask;
        }
    }

    inline int32_t find_val_or_neg1(uint64_t k) const {
        if (keys.empty()) return -1;
        uint32_t s = uint32_t(mix64_voxel(k)) & mask;
        while (true) {
            uint64_t cur = keys[s];
            if (cur == k) return int32_t(vals[s]);
            if (cur == kEmpty) return -1;
            s = (s + 1u) & mask;
        }
    }
};

struct ObjFastTable {
    bool vis[64];
    bool non_id[64];
    float mats[64][16];
    float scale_mul[64];

    void fill(const Ref<SplatEditSession> &p_session) {
        for (int i = 0; i < 64; ++i) {
            vis[i] = true;
            non_id[i] = false;
            splat::identity_mat4(mats[i]);
            scale_mul[i] = 1.0f;
        }
        for (const auto &o : p_session->objects_vec()) {
            if (o.id >= 64u) continue;
            vis[o.id] = o.visible;
            non_id[o.id] = !o.is_identity;
            std::memcpy(mats[o.id], o.matrix, sizeof(float) * 16);
            if (!o.is_identity) {
                const float *m = o.matrix;
                float s0 = std::sqrt(m[0]*m[0] + m[1]*m[1] + m[2]*m[2]);
                float s1 = std::sqrt(m[4]*m[4] + m[5]*m[5] + m[6]*m[6]);
                float s2 = std::sqrt(m[8]*m[8] + m[9]*m[9] + m[10]*m[10]);
                scale_mul[o.id] = ((s0 > 1e-6f ? s0 : 1.0f) + (s1 > 1e-6f ? s1 : 1.0f) + (s2 > 1e-6f ? s2 : 1.0f)) * 0.33333333f;
            }
        }
    }
};
struct CsgScopeEval {
    bool active = false;
    bool invert = false;
    PackedInt32Array kinds;
    PackedFloat32Array inv_mats;
    PackedInt32Array ops;

    void init(const Dictionary &d) {
        active = bool(d.get("enabled", false));
        invert = bool(d.get("invert", false));
        if (!active) return;
        kinds = d.get("prim_kinds", PackedInt32Array());
        inv_mats = d.get("inv_mats16", PackedFloat32Array());
        ops = d.get("ops", PackedInt32Array());
        if (kinds.is_empty() || ops.is_empty()) active = false;
    }

    bool allows(const Vector3 &wp) const {
        if (!active) return true;
        bool inside = SplatAlgorithms::evaluate_csg_cpu(kinds, inv_mats, ops, wp);
        return invert ? !inside : inside;
    }
};

} // namespace

// Multi-Threaded 64-Shard Flat Voxel Density Floater Detector (zero infinite-loop risk at 35M+ splats, cancellable)
PackedInt32Array SplatAlgorithms::detect_floaters(const Ref<SplatEditSession> &p_session, float p_voxel_size, int32_t p_max_neighbors, float p_max_opacity, const Dictionary &p_csg_dict) {
    PackedInt32Array out;
    if (p_session.is_null() || !p_session->has_asset()) return out;
    auto asset = p_session->asset_ptr();
    const auto &state = p_session->state_vec();
    const auto &extra_geom = p_session->extra_splats_vec();
    const auto &extra_state = p_session->extra_state_vec();
    const uint32_t n_base = asset->point_count;
    const uint32_t n_extra = uint32_t(std::min(extra_geom.size(), extra_state.size()));
    const uint32_t n = n_base + n_extra;
    if (n == 0u || algo_canceled()) return out;

    auto get_st = [&](uint32_t i) -> uint32_t { return (i < n_base) ? state[i] : extra_state[i - n_base]; };
    auto get_gm = [&](uint32_t i) -> const splat::SplatBaseGeom & { return (i < n_base) ? asset->geom[i] : extra_geom[i - n_base]; };

    CsgScopeEval csg;
    csg.init(p_csg_dict);

    const float inv_v = 1.0f / std::max(1e-4f, p_voxel_size);
    const float max_alpha_u8 = std::clamp(p_max_opacity, 0.0f, 1.0f) * 255.0f + 1e-3f;
    ObjFastTable objs;
    objs.fill(p_session);

    const uint32_t n_threads = splat::pick_worker_threads(splat::AlgoThreadClass::COMPUTE_SPATIAL, n, 65536u, 32768u);

    // Stage 1 (0..32%): Parallel voxel quantization + shard histogram
    algo_set_progress(0.02f, "量化三维体素网格...");
    std::vector<uint64_t> pt_keys(n, kSkippedKey63);
    std::vector<std::array<uint32_t, kNumVoxelShards>> th_counts(n_threads);
    for (auto &a : th_counts) a.fill(0u);
    std::atomic<uint32_t> done_chunks{0u};
    const uint32_t total_chunks = std::max(1u, (n + 65535u) / 65536u);

    auto run_parallel = [&](auto &&fn) {
        if (n_threads <= 1u) {
            fn(0u);
            return;
        }
        std::vector<std::thread> ths;
        ths.reserve(n_threads - 1u);
        for (uint32_t t = 1u; t < n_threads; ++t) ths.emplace_back(fn, t);
        fn(0u);
        for (auto &th : ths) th.join();
    };

    run_parallel([&](uint32_t tid) {
        const uint32_t i0 = uint32_t((uint64_t(n) * tid) / n_threads);
        const uint32_t i1 = uint32_t((uint64_t(n) * (tid + 1u)) / n_threads);
        auto &loc_cnt = th_counts[tid];
        for (uint32_t i = i0; i < i1; ++i) {
            if ((i & 65535u) == 0u) {
                if (algo_canceled()) return;
                uint32_t dc = done_chunks.fetch_add(1u, std::memory_order_relaxed) + 1u;
                if (tid == 0u) algo_set_progress(0.02f + 0.30f * std::min(1.0f, float(dc) / float(total_chunks)));
            }
            uint32_t st = get_st(i);
            if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN)) continue;
            uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
            if (!objs.vis[oid]) continue;
            const auto &gm = get_gm(i);
            Vector3 wp = transform_src_pt(gm, objs.mats[oid], !objs.non_id[oid]);
            int64_t ix = int64_t(std::floor(wp.x * inv_v));
            int64_t iy = int64_t(std::floor(wp.y * inv_v));
            int64_t iz = int64_t(std::floor(wp.z * inv_v));
            uint64_t k = pack_voxel_key63(ix, iy, iz);
            bool is_cand = ((st & splat::FLAG_LOCKED) == 0u) &&
                           (float((gm.rgba8 >> 24u) & 0xFFu) <= max_alpha_u8) &&
                           (!csg.active || csg.allows(wp));
            pt_keys[i] = k | (is_cand ? kCandBit63 : 0ULL);
            loc_cnt[voxel_shard_of(k)]++;
        }
    });
    if (algo_canceled()) return out;

    // Stage 2 (32..48%): Parallel lock-free scatter into 256 spatial macro-block shards
    algo_set_progress(0.34f, "分片构建空间哈希...");
    std::vector<std::vector<uint64_t>> shard_keys(kNumVoxelShards);
    std::vector<std::array<uint32_t, kNumVoxelShards>> th_offsets(n_threads);
    for (uint32_t s = 0; s < kNumVoxelShards; ++s) {
        uint32_t acc = 0u;
        for (uint32_t t = 0; t < n_threads; ++t) {
            th_offsets[t][s] = acc;
            acc += th_counts[t][s];
        }
        shard_keys[s].resize(acc);
    }

    run_parallel([&](uint32_t tid) {
        const uint32_t i0 = uint32_t((uint64_t(n) * tid) / n_threads);
        const uint32_t i1 = uint32_t((uint64_t(n) * (tid + 1u)) / n_threads);
        auto cur_off = th_offsets[tid];
        for (uint32_t i = i0; i < i1; ++i) {
            if ((i & 65535u) == 0u && algo_canceled()) return;
            uint64_t pk = pt_keys[i];
            if (pk == kSkippedKey63) continue;
            uint64_t k = pk & kKeyMask63;
            uint32_t s = voxel_shard_of(k);
            shard_keys[s][cur_off[s]++] = k;
        }
    });
    if (algo_canceled()) return out;

    // Stage 3 (48..72%): Parallel per-shard sort + RLE + dynamically sized flat open-addressing count tables
    algo_set_progress(0.50f, "统计体素密度分布...");
    std::vector<ShardU32Table> shard_tables(kNumVoxelShards);
    std::atomic<uint32_t> next_shard{0u};
    std::atomic<uint32_t> done_shards{0u};

    run_parallel([&](uint32_t tid) {
        while (true) {
            if (algo_canceled()) return;
            uint32_t s = next_shard.fetch_add(1u, std::memory_order_relaxed);
            if (s >= kNumVoxelShards) break;
            auto &sk = shard_keys[s];
            if (!sk.empty()) {
                std::sort(sk.begin(), sk.end());
                size_t uniq = 1u;
                for (size_t j = 1u; j < sk.size(); ++j) {
                    if (sk[j] != sk[j - 1u]) uniq++;
                }
                shard_tables[s].init_exact(uniq);
                size_t j = 0u;
                while (j < sk.size()) {
                    uint64_t kv = sk[j];
                    size_t j_end = j + 1u;
                    while (j_end < sk.size() && sk[j_end] == kv) j_end++;
                    shard_tables[s].insert_unique(kv, uint32_t(j_end - j));
                    j = j_end;
                }
                std::vector<uint64_t>().swap(sk); // release shard temp buffer immediately!
            }
            uint32_t ds = done_shards.fetch_add(1u, std::memory_order_relaxed) + 1u;
            if (tid == 0u) algo_set_progress(0.50f + 0.22f * (float(ds) / float(kNumVoxelShards)));
        }
    });
    if (algo_canceled()) return out;

    // Stage 3b (68..86%): Parallel Unique-Voxel 3x3x3 Density Tagging (evaluates each occupied voxel ONCE instead of per-point!)
    // Combined with 16x16x16 spatial block sharding -> >82% neighbor hits stay inside the same L2-hot shard!
    algo_set_progress(0.68f, "多线程体素邻域密度判定...");
    constexpr uint32_t kFloaterBit = 0x80000000u;
    constexpr uint32_t kCountMask = 0x7FFFFFFFu;
    next_shard.store(0u, std::memory_order_relaxed);
    done_shards.store(0u, std::memory_order_relaxed);

    run_parallel([&](uint32_t tid) {
        while (true) {
            if (algo_canceled()) return;
            uint32_t s = next_shard.fetch_add(1u, std::memory_order_relaxed);
            if (s >= kNumVoxelShards) break;
            auto &tbl = shard_tables[s];
            const size_t cap = tbl.keys.size();
            for (size_t slot = 0u; slot < cap; ++slot) {
                uint64_t k0 = tbl.keys[slot];
                if (k0 == ShardU32Table::kEmpty) continue;
                int32_t neighbors = int32_t(tbl.vals[slot] & kCountMask) - 1;
                if (neighbors > p_max_neighbors) continue;

                int64_t ix, iy, iz;
                unpack_voxel_key63(k0, ix, iy, iz);
                bool exceeded = false;
                for (int dz = -1; dz <= 1 && !exceeded; ++dz) {
                    for (int dy = -1; dy <= 1 && !exceeded; ++dy) {
                        for (int dx = -1; dx <= 1; ++dx) {
                            if (dx == 0 && dy == 0 && dz == 0) continue;
                            uint64_t nk = pack_voxel_key63(ix + dx, iy + dy, iz + dz);
                            uint32_t c = shard_tables[voxel_shard_of(nk)].find_or_zero(nk) & kCountMask;
                            if (c > 0u) {
                                neighbors += int32_t(c);
                                if (neighbors > p_max_neighbors) {
                                    exceeded = true;
                                    break;
                                }
                            }
                        }
                    }
                }
                if (!exceeded && neighbors <= p_max_neighbors) {
                    tbl.vals[slot] |= kFloaterBit;
                }
            }
            uint32_t ds = done_shards.fetch_add(1u, std::memory_order_relaxed) + 1u;
            if (tid == 0u) algo_set_progress(0.68f + 0.18f * (float(ds) / float(kNumVoxelShards)));
        }
    });
    if (algo_canceled()) return out;

    // Stage 4 (86..100%): Parallel 1-Lookup Point Extraction (ZERO 26-neighbor loops per point!)
    algo_set_progress(0.86f, "汇总孤立悬浮点索引...");
    std::vector<std::vector<int32_t>> per_t_out(n_threads);
    done_chunks.store(0u, std::memory_order_relaxed);

    run_parallel([&](uint32_t tid) {
        const uint32_t i0 = uint32_t((uint64_t(n) * tid) / n_threads);
        const uint32_t i1 = uint32_t((uint64_t(n) * (tid + 1u)) / n_threads);
        auto &loc = per_t_out[tid];
        for (uint32_t i = i0; i < i1; ++i) {
            if ((i & 65535u) == 0u) {
                if (algo_canceled()) return;
                uint32_t dc = done_chunks.fetch_add(1u, std::memory_order_relaxed) + 1u;
                if (tid == 0u) algo_set_progress(0.86f + 0.12f * std::min(1.0f, float(dc) / float(total_chunks)));
            }
            uint64_t pk = pt_keys[i];
            if (pk == kSkippedKey63 || (pk & kCandBit63) == 0ULL) continue;
            uint64_t k0 = pk & kKeyMask63;
            if ((shard_tables[voxel_shard_of(k0)].find_or_zero(k0) & kFloaterBit) != 0u) {
                loc.push_back(int32_t(i));
            }
        }
    });
    if (algo_canceled()) return out;

    size_t total_out = 0u;
    for (const auto &v : per_t_out) total_out += v.size();
    out.resize(int64_t(total_out));
    int32_t *dst = out.ptrw();
    size_t wp_off = 0u;
    for (const auto &v : per_t_out) {
        if (!v.empty()) {
            std::memcpy(dst + wp_off, v.data(), v.size() * sizeof(int32_t));
            wp_off += v.size();
        }
    }
    algo_set_progress(1.0f, "悬浮点检测完成");
    return out;
}

// Multi-Threaded 64-Shard Flat CSR Spatial Grid + Voxel-Level BFS Connected Component (zero infinite-loop risk, cancellable)
PackedInt32Array SplatAlgorithms::select_connected_component(const Ref<SplatEditSession> &p_session, int32_t p_seed_src_idx, float p_voxel_size, const Dictionary &p_csg_dict) {
    PackedInt32Array out;
    if (p_session.is_null() || !p_session->has_asset()) return out;
    auto asset = p_session->asset_ptr();
    const auto &state = p_session->state_vec();
    const auto &extra_geom = p_session->extra_splats_vec();
    const auto &extra_state = p_session->extra_state_vec();
    const uint32_t n_base = asset->point_count;
    const uint32_t n_extra = uint32_t(std::min(extra_geom.size(), extra_state.size()));
    const uint32_t n = n_base + n_extra;
    if (p_seed_src_idx < 0 || uint32_t(p_seed_src_idx) >= n || algo_canceled()) return out;

    auto get_st = [&](uint32_t i) -> uint32_t { return (i < n_base) ? state[i] : extra_state[i - n_base]; };
    auto get_gm = [&](uint32_t i) -> const splat::SplatBaseGeom & { return (i < n_base) ? asset->geom[i] : extra_geom[i - n_base]; };

    CsgScopeEval csg;
    csg.init(p_csg_dict);

    const float inv_v = 1.0f / std::max(0.005f, p_voxel_size);
    ObjFastTable objs;
    objs.fill(p_session);

    // Quick seed validation before scanning 35M points
    uint32_t seed_st = get_st(uint32_t(p_seed_src_idx));
    if (seed_st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN | splat::FLAG_LOCKED)) return out;
    uint32_t seed_oid = std::min<uint32_t>((seed_st >> 8u) & 0xFFFFu, 63u);
    if (!objs.vis[seed_oid]) return out;
    Vector3 seed_wp = transform_src_pt(get_gm(uint32_t(p_seed_src_idx)), objs.mats[seed_oid], !objs.non_id[seed_oid]);
    if (csg.active && !csg.allows(seed_wp)) return out;
    int64_t sx = int64_t(std::floor(seed_wp.x * inv_v));
    int64_t sy = int64_t(std::floor(seed_wp.y * inv_v));
    int64_t sz = int64_t(std::floor(seed_wp.z * inv_v));

    const uint32_t n_threads = splat::pick_worker_threads(splat::AlgoThreadClass::COMPUTE_SPATIAL, n, 65536u, 32768u);
    auto run_parallel = [&](auto &&fn) {
        if (n_threads <= 1u) { fn(0u); return; }
        std::vector<std::thread> ths;
        ths.reserve(n_threads - 1u);
        for (uint32_t t = 1u; t < n_threads; ++t) ths.emplace_back(fn, t);
        fn(0u);
        for (auto &th : ths) th.join();
    };

    // Stage 1 (0..30%): Parallel voxel quantization + shard histogram
    algo_set_progress(0.02f, "量化 3D 连通体素网格...");
    std::vector<uint64_t> pt_keys(n, kSkippedKey63);
    std::vector<std::array<uint32_t, kNumVoxelShards>> th_counts(n_threads);
    for (auto &a : th_counts) a.fill(0u);
    std::atomic<uint32_t> done_chunks{0u};
    const uint32_t total_chunks = std::max(1u, (n + 65535u) / 65536u);

    run_parallel([&](uint32_t tid) {
        const uint32_t i0 = uint32_t((uint64_t(n) * tid) / n_threads);
        const uint32_t i1 = uint32_t((uint64_t(n) * (tid + 1u)) / n_threads);
        auto &loc_cnt = th_counts[tid];
        for (uint32_t i = i0; i < i1; ++i) {
            if ((i & 65535u) == 0u) {
                if (algo_canceled()) return;
                uint32_t dc = done_chunks.fetch_add(1u, std::memory_order_relaxed) + 1u;
                if (tid == 0u) algo_set_progress(0.02f + 0.28f * std::min(1.0f, float(dc) / float(total_chunks)));
            }
            uint32_t st = get_st(i);
            if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN | splat::FLAG_LOCKED)) continue;
            uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
            if (!objs.vis[oid]) continue;
            Vector3 wp = transform_src_pt(get_gm(i), objs.mats[oid], !objs.non_id[oid]);
            if (csg.active && !csg.allows(wp)) continue;
            uint64_t k = pack_voxel_key63(
                int64_t(std::floor(wp.x * inv_v)),
                int64_t(std::floor(wp.y * inv_v)),
                int64_t(std::floor(wp.z * inv_v)));
            pt_keys[i] = k;
            loc_cnt[voxel_shard_of(k)]++;
        }
    });
    if (algo_canceled()) return out;

    // Stage 2 (30..46%): Parallel lock-free scatter of (key, pt_idx) into 256 spatial shards
    algo_set_progress(0.32f, "构建多线程 CSR 空间索引...");
    struct ShardPt { uint64_t key; int32_t idx; };
    std::vector<std::vector<ShardPt>> shard_pts(kNumVoxelShards);
    std::vector<std::array<uint32_t, kNumVoxelShards>> th_offsets(n_threads);
    for (uint32_t s = 0; s < kNumVoxelShards; ++s) {
        uint32_t acc = 0u;
        for (uint32_t t = 0; t < n_threads; ++t) {
            th_offsets[t][s] = acc;
            acc += th_counts[t][s];
        }
        shard_pts[s].resize(acc);
    }

    run_parallel([&](uint32_t tid) {
        const uint32_t i0 = uint32_t((uint64_t(n) * tid) / n_threads);
        const uint32_t i1 = uint32_t((uint64_t(n) * (tid + 1u)) / n_threads);
        auto cur_off = th_offsets[tid];
        for (uint32_t i = i0; i < i1; ++i) {
            if ((i & 65535u) == 0u && algo_canceled()) return;
            uint64_t k = pt_keys[i];
            if (k == kSkippedKey63) continue;
            uint32_t s = voxel_shard_of(k);
            shard_pts[s][cur_off[s]++] = {k, int32_t(i)};
        }
    });
    std::vector<uint64_t>().swap(pt_keys); // free 278MB early!
    if (algo_canceled()) return out;

    // Stage 3 (46..72%): Parallel per-shard sort + CSR voxel table
    algo_set_progress(0.48f, "排序并压缩连通体素桶...");
    struct ShardCSR {
        ShardU32Table map; // key -> local voxel id
        std::vector<uint32_t> v_start;
        std::vector<uint32_t> v_count;
        std::vector<uint8_t> v_visited;
        std::vector<int32_t> pt_indices;
    };
    std::vector<ShardCSR> shards(kNumVoxelShards);
    std::atomic<uint32_t> next_shard{0u};
    std::atomic<uint32_t> done_shards{0u};

    run_parallel([&](uint32_t tid) {
        while (true) {
            if (algo_canceled()) return;
            uint32_t s = next_shard.fetch_add(1u, std::memory_order_relaxed);
            if (s >= kNumVoxelShards) break;
            auto &sp = shard_pts[s];
            if (!sp.empty()) {
                std::sort(sp.begin(), sp.end(), [](const ShardPt &a, const ShardPt &b) { return a.key < b.key; });
                size_t uniq = 1u;
                for (size_t j = 1u; j < sp.size(); ++j) {
                    if (sp[j].key != sp[j - 1u].key) uniq++;
                }
                auto &sh = shards[s];
                sh.map.init_exact(uniq);
                sh.v_start.reserve(uniq);
                sh.v_count.reserve(uniq);
                sh.v_visited.assign(uniq, 0u);
                sh.pt_indices.resize(sp.size());

                uint32_t vid = 0u;
                size_t j = 0u;
                while (j < sp.size()) {
                    uint64_t kv = sp[j].key;
                    size_t j_end = j;
                    while (j_end < sp.size() && sp[j_end].key == kv) {
                        sh.pt_indices[j_end] = sp[j_end].idx;
                        j_end++;
                    }
                    sh.map.insert_unique(kv, vid);
                    sh.v_start.push_back(uint32_t(j));
                    sh.v_count.push_back(uint32_t(j_end - j));
                    vid++;
                    j = j_end;
                }
                std::vector<ShardPt>().swap(sp); // free shard pair buffer immediately!
            }
            uint32_t ds = done_shards.fetch_add(1u, std::memory_order_relaxed) + 1u;
            if (tid == 0u) algo_set_progress(0.48f + 0.24f * (float(ds) / float(kNumVoxelShards)));
        }
    });
    if (algo_canceled()) return out;

    // Stage 4 (72..92%): Fast Voxel-Level BFS (26-connected, visits each unique voxel at most once!)
    algo_set_progress(0.74f, "执行 3D 连通体广度遍历...");
    uint64_t seed_k = pack_voxel_key63(sx, sy, sz);
    uint32_t seed_sh = voxel_shard_of(seed_k);
    int32_t seed_vid = shards[seed_sh].map.find_val_or_neg1(seed_k);
    if (seed_vid < 0) return out;

    struct BfsCell { int32_t x, y, z; uint32_t sh; uint32_t vid; };
    std::vector<BfsCell> q;
    q.reserve(8192);
    q.push_back({int32_t(sx), int32_t(sy), int32_t(sz), seed_sh, uint32_t(seed_vid)});
    shards[seed_sh].v_visited[uint32_t(seed_vid)] = 1u;

    size_t head = 0u;
    size_t total_pts = 0u;
    while (head < q.size()) {
        if ((head & 4095u) == 0u) {
            if (algo_canceled()) return out;
            float frac = float(head) / float(std::max<size_t>(head + 4096u, q.size()));
            algo_set_progress(0.74f + 0.18f * frac);
        }
        BfsCell c = q[head++];
        total_pts += shards[c.sh].v_count[c.vid];

        for (int dz = -1; dz <= 1; ++dz) {
            for (int dy = -1; dy <= 1; ++dy) {
                for (int dx = -1; dx <= 1; ++dx) {
                    if (dx == 0 && dy == 0 && dz == 0) continue;
                    int64_t nx = int64_t(c.x) + dx;
                    int64_t ny = int64_t(c.y) + dy;
                    int64_t nz = int64_t(c.z) + dz;
                    uint64_t nk = pack_voxel_key63(nx, ny, nz);
                    uint32_t nsh = voxel_shard_of(nk);
                    int32_t nvid = shards[nsh].map.find_val_or_neg1(nk);
                    if (nvid >= 0 && !shards[nsh].v_visited[uint32_t(nvid)]) {
                        shards[nsh].v_visited[uint32_t(nvid)] = 1u;
                        q.push_back({int32_t(nx), int32_t(ny), int32_t(nz), nsh, uint32_t(nvid)});
                    }
                }
            }
        }
    }
    if (algo_canceled()) return out;

    // Stage 5 (92..100%): Single-allocation flat copy of all reached voxel point slices
    algo_set_progress(0.94f, "汇总连通体选区点集...");
    out.resize(int64_t(total_pts));
    int32_t *dst = out.ptrw();
    size_t wp_off = 0u;
    for (const auto &c : q) {
        const auto &sh = shards[c.sh];
        uint32_t st = sh.v_start[c.vid];
        uint32_t cnt = sh.v_count[c.vid];
        if (cnt > 0u) {
            std::memcpy(dst + wp_off, sh.pt_indices.data() + st, size_t(cnt) * sizeof(int32_t));
            wp_off += cnt;
        }
    }
    algo_set_progress(1.0f, "3D 连通体提取完成");
    return out;
}

// Far-Field Volume-Inflating Outlier Detector (Multi-Scale Density-Continuous MainBody + Isotropic Void Gate + SOR + Extreme-Axis Box Priority)
// Strict principle: ONLY remove tiny/low-visual-contribution stray points sitting FAR across empty void outside the true main body
// that severely inflate the model's bounding volume — NEVER touch the main body or near-field surrounding environment!
Dictionary SplatAlgorithms::detect_scene_outliers(const Ref<SplatEditSession> &p_session, int32_t p_obj_id) {
    Dictionary res;
    res["ok"] = false;
    res["has_outliers"] = false;
    res["outlier_count"] = 0;
    res["outlier_ratio"] = 0.0f;
    res["cluster_count"] = 0;
    res["indices"] = PackedInt32Array();
    res["clusters"] = Array();
    if (p_session.is_null() || !p_session->has_asset() || algo_canceled()) {
        res["reason"] = "no-asset";
        return res;
    }

    auto t_start = std::chrono::steady_clock::now();
    auto asset = p_session->asset_ptr();
    const auto &state = p_session->state_vec();
    const uint32_t n = asset->point_count;
    if (n < 500u) {
        res["ok"] = true;
        res["reason"] = "too-few-points";
        return res;
    }

    ObjFastTable objs;
    objs.fill(p_session);

    // Stage 1: Fast quantile sampling (up to 120K active points) -> robust P2..P98 core scale
    algo_set_progress(0.05f, "估算主场景核心包络...");
    const uint32_t q_step = std::max(1u, n / 120000u);
    std::vector<float> sxs, sys, szs;
    sxs.reserve(std::min<size_t>(n, 120064u));
    sys.reserve(std::min<size_t>(n, 120064u));
    szs.reserve(std::min<size_t>(n, 120064u));
    for (uint32_t i = 0; i < n; i += q_step) {
        uint32_t st = state[i];
        if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN)) continue;
        uint32_t oid = (st >> 8u) & 0xFFFFu;
        if (p_obj_id >= 0 && oid != uint32_t(p_obj_id)) continue;
        uint32_t slot = std::min<uint32_t>(oid, 63u);
        if (!objs.vis[slot]) continue;
        Vector3 wp = transform_src_pt(asset->geom[i], objs.mats[slot], !objs.non_id[slot]);
        if (!std::isfinite(wp.x) || !std::isfinite(wp.y) || !std::isfinite(wp.z)) continue;
        sxs.push_back(wp.x);
        sys.push_back(wp.y);
        szs.push_back(wp.z);
    }
    if (sxs.size() < 200u || algo_canceled()) {
        res["ok"] = true;
        res["reason"] = "insufficient-active-points";
        return res;
    }

    const Vector3 core_min(percentile_inplace(sxs, 0.02f), percentile_inplace(sys, 0.02f), percentile_inplace(szs, 0.02f));
    const Vector3 core_max(percentile_inplace(sxs, 0.98f), percentile_inplace(sys, 0.98f), percentile_inplace(szs, 0.98f));
    const Vector3 core_span = (core_max - core_min).max(Vector3(1e-4f, 1e-4f, 1e-4f));
    const float core_diag = std::max(1e-3f, core_span.length());
    const Vector3 core_center = (core_min + core_max) * 0.5f;

    // Adaptive macro-voxel size (~42 voxels across core diagonal)
    const float v_macro = std::clamp(core_diag * 0.024f, 1e-4f, 1e4f);
    const float inv_v = 1.0f / v_macro;
    constexpr uint64_t kExtremeOutlierKey63 = (~uint64_t(0)) - 1ULL;
    constexpr int64_t kSafeVoxLimit = 900000LL;

    const uint32_t n_threads = splat::pick_worker_threads(splat::AlgoThreadClass::COMPUTE_SPATIAL, n, 65536u, 32768u);
    auto run_parallel = [&](auto &&fn) {
        if (n_threads <= 1u) { fn(0u); return; }
        std::vector<std::thread> ths;
        ths.reserve(n_threads - 1u);
        for (uint32_t t = 1u; t < n_threads; ++t) ths.emplace_back(fn, t);
        fn(0u);
        for (auto &th : ths) th.join();
    };

    // Stage 2: Parallel macro-voxel quantization + exact bounds scan + 256-shard histogram
    algo_set_progress(0.15f, "多线程量化体素空间网格...");
    std::vector<uint64_t> pt_keys(n, kSkippedKey63);
    std::vector<std::array<uint32_t, kNumVoxelShards>> th_counts(n_threads);
    std::vector<uint32_t> th_active(n_threads, 0u);
    std::vector<uint32_t> th_extreme(n_threads, 0u);
    std::vector<Vector3> th_emin(n_threads, Vector3(1e30f, 1e30f, 1e30f));
    std::vector<Vector3> th_emax(n_threads, Vector3(-1e30f, -1e30f, -1e30f));
    for (auto &a : th_counts) a.fill(0u);

    run_parallel([&](uint32_t tid) {
        const uint32_t i0 = uint32_t((uint64_t(n) * tid) / n_threads);
        const uint32_t i1 = uint32_t((uint64_t(n) * (tid + 1u)) / n_threads);
        auto &loc_cnt = th_counts[tid];
        Vector3 lmin(1e30f, 1e30f, 1e30f);
        Vector3 lmax(-1e30f, -1e30f, -1e30f);
        uint32_t lact = 0u, lext = 0u;
        for (uint32_t i = i0; i < i1; ++i) {
            if ((i & 65535u) == 0u && algo_canceled()) return;
            uint32_t st = state[i];
            if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN)) continue;
            uint32_t oid = (st >> 8u) & 0xFFFFu;
            if (p_obj_id >= 0 && oid != uint32_t(p_obj_id)) continue;
            uint32_t slot = std::min<uint32_t>(oid, 63u);
            if (!objs.vis[slot]) continue;
            Vector3 wp = transform_src_pt(asset->geom[i], objs.mats[slot], !objs.non_id[slot]);
            if (!std::isfinite(wp.x) || !std::isfinite(wp.y) || !std::isfinite(wp.z)) continue;
            lact++;
            lmin = lmin.min(wp);
            lmax = lmax.max(wp);
            double fx = std::floor(double(wp.x - core_center.x) * double(inv_v));
            double fy = std::floor(double(wp.y - core_center.y) * double(inv_v));
            double fz = std::floor(double(wp.z - core_center.z) * double(inv_v));
            if (std::fabs(fx) > double(kSafeVoxLimit) || std::fabs(fy) > double(kSafeVoxLimit) || std::fabs(fz) > double(kSafeVoxLimit)) {
                pt_keys[i] = kExtremeOutlierKey63;
                lext++;
                continue;
            }
            uint64_t k = pack_voxel_key63(int64_t(fx), int64_t(fy), int64_t(fz));
            pt_keys[i] = k;
            loc_cnt[voxel_shard_of(k)]++;
        }
        th_active[tid] = lact;
        th_extreme[tid] = lext;
        th_emin[tid] = lmin;
        th_emax[tid] = lmax;
    });
    if (algo_canceled()) { res["reason"] = "canceled"; return res; }

    uint32_t active_count = 0u, extreme_count = 0u;
    Vector3 exact_min(1e30f, 1e30f, 1e30f), exact_max(-1e30f, -1e30f, -1e30f);
    for (uint32_t t = 0; t < n_threads; ++t) {
        active_count += th_active[t];
        extreme_count += th_extreme[t];
        exact_min = exact_min.min(th_emin[t]);
        exact_max = exact_max.max(th_emax[t]);
    }
    if (active_count < 500u) {
        res["ok"] = true;
        res["reason"] = "too-few-active";
        return res;
    }
    const float exact_diag = std::max(1e-3f, (exact_max - exact_min).length());

    // Fast exit: if exact full AABB barely exceeds trimmed P2..P98 core (< 1.25x), scene is completely clean!
    if (extreme_count == 0u && exact_diag < core_diag * 1.25f) {
        double elapsed_ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t_start).count();
        res["ok"] = true;
        res["has_outliers"] = false;
        res["reason"] = "tight-clean-bounds";
        res["core_diag"] = core_diag;
        res["exact_diag"] = exact_diag;
        res["clean_min"] = exact_min;
        res["clean_max"] = exact_max;
        res["clean_center"] = (exact_min + exact_max) * 0.5f;
        res["union_min"] = exact_min;
        res["union_max"] = exact_max;
        res["union_center"] = (exact_min + exact_max) * 0.5f;
        res["elapsed_ms"] = elapsed_ms;
        algo_set_progress(1.0f, "未发现离群点");
        return res;
    }

    // Parallel scatter into 256 spatial shards -> sort & RLE unique occupied macro-voxels
    algo_set_progress(0.36f, "构建多片空间体素索引...");
    std::vector<std::vector<uint64_t>> shard_keys(kNumVoxelShards);
    std::vector<std::array<uint32_t, kNumVoxelShards>> th_offsets(n_threads);
    for (uint32_t s = 0; s < kNumVoxelShards; ++s) {
        uint32_t acc = 0u;
        for (uint32_t t = 0; t < n_threads; ++t) {
            th_offsets[t][s] = acc;
            acc += th_counts[t][s];
        }
        shard_keys[s].resize(acc);
    }

    run_parallel([&](uint32_t tid) {
        const uint32_t i0 = uint32_t((uint64_t(n) * tid) / n_threads);
        const uint32_t i1 = uint32_t((uint64_t(n) * (tid + 1u)) / n_threads);
        auto cur_off = th_offsets[tid];
        for (uint32_t i = i0; i < i1; ++i) {
            if ((i & 65535u) == 0u && algo_canceled()) return;
            uint64_t k = pt_keys[i];
            if (k == kSkippedKey63 || k == kExtremeOutlierKey63) continue;
            uint32_t s = voxel_shard_of(k);
            shard_keys[s][cur_off[s]++] = k;
        }
    });
    if (algo_canceled()) { res["reason"] = "canceled"; return res; }

    struct UniqueVox {
        uint64_t key;
        int32_t ix, iy, iz;
        uint32_t count;
    };
    std::vector<std::vector<UniqueVox>> shard_voxels(kNumVoxelShards);
    std::atomic<uint32_t> next_sh{0u};
    run_parallel([&](uint32_t) {
        while (true) {
            if (algo_canceled()) return;
            uint32_t s = next_sh.fetch_add(1u, std::memory_order_relaxed);
            if (s >= kNumVoxelShards) break;
            auto &sk = shard_keys[s];
            if (sk.empty()) continue;
            std::sort(sk.begin(), sk.end());
            auto &sv = shard_voxels[s];
            size_t j = 0u;
            while (j < sk.size()) {
                uint64_t kv = sk[j];
                size_t je = j + 1u;
                while (je < sk.size() && sk[je] == kv) je++;
                int64_t ix, iy, iz;
                unpack_voxel_key63(kv, ix, iy, iz);
                sv.push_back({kv, int32_t(ix), int32_t(iy), int32_t(iz), uint32_t(je - j)});
                j = je;
            }
            std::vector<uint64_t>().swap(sk);
        }
    });
    if (algo_canceled()) { res["reason"] = "canceled"; return res; }

    // Flatten unique macro-voxels & build shard lookup tables (key -> global vid)
    std::vector<uint32_t> shard_base(kNumVoxelShards + 1u, 0u);
    for (uint32_t s = 0; s < kNumVoxelShards; ++s) {
        shard_base[s + 1u] = shard_base[s] + uint32_t(shard_voxels[s].size());
    }
    const uint32_t total_voxels = shard_base[kNumVoxelShards];
    std::vector<UniqueVox> voxels(total_voxels);
    std::vector<ShardU32Table> shard_vid_map(kNumVoxelShards);
    next_sh.store(0u, std::memory_order_relaxed);
    run_parallel([&](uint32_t) {
        while (true) {
            uint32_t s = next_sh.fetch_add(1u, std::memory_order_relaxed);
            if (s >= kNumVoxelShards) break;
            const auto &sv = shard_voxels[s];
            if (sv.empty()) continue;
            uint32_t base = shard_base[s];
            shard_vid_map[s].init_exact(sv.size());
            for (size_t k = 0; k < sv.size(); ++k) {
                uint32_t gid = base + uint32_t(k);
                voxels[gid] = sv[k];
                shard_vid_map[s].insert_unique(sv[k].key, gid);
            }
            std::vector<UniqueVox>().swap(shard_voxels[s]);
        }
    });
    if (algo_canceled()) { res["reason"] = "canceled"; return res; }

    // Stage 3: 26-Connected Voxel-DBSCAN + Multi-Scale Dense MainBody Envelope Construction
    algo_set_progress(0.58f, "构建多尺度主体包络与连通域分析...");
    std::vector<int32_t> vox_comp(total_voxels, -1);
    struct CompInfo {
        uint64_t point_count = 0u;
        uint32_t voxel_count = 0u;
        Vector3 vmin = Vector3(1e30f, 1e30f, 1e30f);
        Vector3 vmax = Vector3(-1e30f, -1e30f, -1e30f);
        bool is_main = false;
        bool is_outlier = false;
        float gap_main = 0.0f;
    };
    std::vector<CompInfo> comps;
    std::vector<uint32_t> bfs_q;
    bfs_q.reserve(std::min<uint32_t>(total_voxels, 65536u));

    for (uint32_t v0 = 0; v0 < total_voxels; ++v0) {
        if (vox_comp[v0] >= 0) continue;
        if ((v0 & 8191u) == 0u && algo_canceled()) { res["reason"] = "canceled"; return res; }
        int32_t cid = int32_t(comps.size());
        CompInfo ci;
        bfs_q.clear();
        bfs_q.push_back(v0);
        vox_comp[v0] = cid;
        size_t head = 0u;
        while (head < bfs_q.size()) {
            uint32_t vid = bfs_q[head++];
            const auto &vx = voxels[vid];
            ci.point_count += vx.count;
            ci.voxel_count++;
            Vector3 b0 = core_center + Vector3(float(vx.ix) * v_macro, float(vx.iy) * v_macro, float(vx.iz) * v_macro);
            Vector3 b1 = b0 + Vector3(v_macro, v_macro, v_macro);
            ci.vmin = ci.vmin.min(b0);
            ci.vmax = ci.vmax.max(b1);

            for (int dz = -1; dz <= 1; ++dz) {
                for (int dy = -1; dy <= 1; ++dy) {
                    for (int dx = -1; dx <= 1; ++dx) {
                        if (dx == 0 && dy == 0 && dz == 0) continue;
                        uint64_t nk = pack_voxel_key63(int64_t(vx.ix) + dx, int64_t(vx.iy) + dy, int64_t(vx.iz) + dz);
                        int32_t nvid = shard_vid_map[voxel_shard_of(nk)].find_val_or_neg1(nk);
                        if (nvid >= 0 && vox_comp[uint32_t(nvid)] < 0) {
                            vox_comp[uint32_t(nvid)] = cid;
                            bfs_q.push_back(uint32_t(nvid));
                        }
                    }
                }
            }
        }
        comps.push_back(ci);
    }

    // Seed MainBody: largest connected component C_0 + any major object (>= max(3000, 1.2% N))
    int32_t largest_cid = -1;
    uint64_t largest_pts = 0u;
    for (int32_t c = 0; c < int32_t(comps.size()); ++c) {
        if (comps[c].point_count > largest_pts) {
            largest_pts = comps[c].point_count;
            largest_cid = c;
        }
    }
    const uint64_t major_comp_thresh = std::max<uint64_t>(3000u, uint64_t(double(active_count) * 0.012));
    for (int32_t c = 0; c < int32_t(comps.size()); ++c) {
        if (c == largest_cid || comps[c].point_count >= major_comp_thresh) {
            comps[c].is_main = true;
        }
    }

    // Fine 2*v_macro proximity guard (1 pass): absorbs antennas, poles, foliage tips right beside MainBody
    auto floor_div_k = [](int32_t a, int32_t k) -> int64_t {
        return int64_t(a >= 0 ? (a / k) : ((a - (k - 1)) / k));
    };
    {
        std::unordered_set<uint64_t> main_coarse;
        main_coarse.reserve(std::min<size_t>(total_voxels, 65536u));
        for (uint32_t v = 0; v < total_voxels; ++v) {
            if (!comps[vox_comp[v]].is_main) continue;
            int64_t cx = floor_div_k(voxels[v].ix, 2);
            int64_t cy = floor_div_k(voxels[v].iy, 2);
            int64_t cz = floor_div_k(voxels[v].iz, 2);
            for (int dz = -1; dz <= 1; ++dz)
                for (int dy = -1; dy <= 1; ++dy)
                    for (int dx = -1; dx <= 1; ++dx)
                        main_coarse.insert(pack_voxel_key63(cx + dx, cy + dy, cz + dz));
        }
        for (uint32_t v = 0; v < total_voxels; ++v) {
            int32_t cid = vox_comp[v];
            if (comps[cid].is_main) continue;
            uint64_t ck = pack_voxel_key63(floor_div_k(voxels[v].ix, 2), floor_div_k(voxels[v].iy, 2), floor_div_k(voxels[v].iz, 2));
            if (main_coarse.find(ck) != main_coarse.end()) {
                comps[cid].is_main = true;
            }
        }
    }

    // Compute initial MainBody bounds -> then perform Density-Gated Environment Continuity BFS on coarse macro-cells!
    // This seamlessly binds continuous outer-ring SfM trees/roads/terrain (high local point density per coarse cell, e.g. 展览馆 grounds)
    // into MainBody, while strictly refusing to bridge through sparse wispy air puffs or empty voids!
    Vector3 main_min(1e30f, 1e30f, 1e30f), main_max(-1e30f, -1e30f, -1e30f);
    for (const auto &ci : comps) {
        if (ci.is_main) {
            main_min = main_min.min(ci.vmin);
            main_max = main_max.max(ci.vmax);
        }
    }
    if (main_min.x > main_max.x) { main_min = core_min; main_max = core_max; }
    float main_diag = std::max(core_diag, (main_max - main_min).length());

    {
        // Coarse cell scale: ~6% of initial main_diag (at least 4*v_macro, capped at 32*v_macro)
        const int32_t env_mult = std::clamp(int32_t(std::round((main_diag * 0.06f) / v_macro)), 4, 32);
        const uint64_t env_dense_pts = std::max<uint64_t>(24u, uint64_t(double(active_count) * 0.0000025));
        struct EnvCell {
            int64_t x, y, z;
            uint64_t pts = 0u;
            bool is_main = false;
        };
        std::unordered_map<uint64_t, EnvCell> env_cells;
        env_cells.reserve(std::min<size_t>(total_voxels, 32768u));
        for (uint32_t v = 0; v < total_voxels; ++v) {
            int64_t ex = floor_div_k(voxels[v].ix, env_mult);
            int64_t ey = floor_div_k(voxels[v].iy, env_mult);
            int64_t ez = floor_div_k(voxels[v].iz, env_mult);
            if (std::abs(ex) > 500000LL || std::abs(ey) > 500000LL || std::abs(ez) > 500000LL) continue;
            uint64_t ek = pack_voxel_key63(ex, ey, ez);
            auto &ec = env_cells[ek];
            if (ec.pts == 0u) { ec.x = ex; ec.y = ey; ec.z = ez; }
            ec.pts += voxels[v].count;
            if (comps[vox_comp[v]].is_main) ec.is_main = true;
        }
        // BFS from seeded MainBody coarse cells ONLY through dense real-environment cells (>= env_dense_pts)
        std::vector<uint64_t> eq;
        eq.reserve(env_cells.size());
        for (const auto &kv : env_cells) {
            if (kv.second.is_main) eq.push_back(kv.first);
        }
        for (size_t head = 0; head < eq.size(); ++head) {
            const EnvCell cur = env_cells[eq[head]];
            for (int dz = -1; dz <= 1; ++dz) {
                for (int dy = -1; dy <= 1; ++dy) {
                    for (int dx = -1; dx <= 1; ++dx) {
                        if (dx == 0 && dy == 0 && dz == 0) continue;
                        uint64_t nk = pack_voxel_key63(cur.x + dx, cur.y + dy, cur.z + dz);
                        auto it = env_cells.find(nk);
                        if (it != env_cells.end() && !it->second.is_main && it->second.pts >= env_dense_pts) {
                            it->second.is_main = true;
                            eq.push_back(nk);
                        }
                    }
                }
            }
        }
        // Absorb fine components sitting inside connected dense MainBody environment cells
        for (uint32_t v = 0; v < total_voxels; ++v) {
            int32_t cid = vox_comp[v];
            if (comps[cid].is_main) continue;
            int64_t ex = floor_div_k(voxels[v].ix, env_mult);
            int64_t ey = floor_div_k(voxels[v].iy, env_mult);
            int64_t ez = floor_div_k(voxels[v].iz, env_mult);
            if (std::abs(ex) > 500000LL || std::abs(ey) > 500000LL || std::abs(ez) > 500000LL) continue;
            auto it = env_cells.find(pack_voxel_key63(ex, ey, ez));
            if (it != env_cells.end() && it->second.is_main) {
                comps[cid].is_main = true;
            }
        }
    }

    // Freeze true MainBody envelope [main_min, main_max] & compute MainBody radial statistics
    main_min = Vector3(1e30f, 1e30f, 1e30f);
    main_max = Vector3(-1e30f, -1e30f, -1e30f);
    for (const auto &ci : comps) {
        if (ci.is_main) {
            main_min = main_min.min(ci.vmin);
            main_max = main_max.max(ci.vmax);
        }
    }
    if (main_min.x > main_max.x) { main_min = core_min; main_max = core_max; }
    main_diag = std::max(core_diag, (main_max - main_min).length());
    const Vector3 main_center = (main_min + main_max) * 0.5f;

    // Stage 4: Strict Isotropic Far-Field Void + Low-Visual-Contribution + Radial SOR Confirmation
    // Completely removes anisotropic thin-axis bias (NEVER touches points inside or closely hovering over flat scenes!).
    algo_set_progress(0.75f, "执行远场空隙与低视觉贡献严格核验...");
    double r_sum = 0.0, r2_sum = 0.0;
    uint64_t main_pts_total = 0u;
    for (uint32_t v = 0; v < total_voxels; ++v) {
        if (!comps[vox_comp[v]].is_main) continue;
        Vector3 vc = core_center + Vector3((float(voxels[v].ix) + 0.5f) * v_macro, (float(voxels[v].iy) + 0.5f) * v_macro, (float(voxels[v].iz) + 0.5f) * v_macro);
        double d = double(vc.distance_to(main_center));
        double w = double(voxels[v].count);
        r_sum += w * d;
        r2_sum += w * d * d;
        main_pts_total += voxels[v].count;
    }
    const double mean_r = (main_pts_total > 0u) ? (r_sum / double(main_pts_total)) : double(main_diag * 0.3f);
    const double var_r = (main_pts_total > 0u) ? std::max(0.0, (r2_sum / double(main_pts_total)) - mean_r * mean_r) : double(main_diag * main_diag * 0.04);
    const double std_r = std::max(double(main_diag * 0.05f), std::sqrt(var_r));
    const float sor_thresh = float(mean_r + 3.0 * std_r);

    // Negligible visual contribution point caps (protects legitimate secondary buildings/objects)
    const uint64_t cap_mid_far_pts   = std::max<uint64_t>(500u, uint64_t(double(active_count) * 0.0015));
    const uint64_t cap_ultra_far_pts = std::max<uint64_t>(2500u, uint64_t(double(active_count) * 0.005));

    uint64_t confirmed_vox_outliers = 0u;
    float max_gap_ratio = 0.0f;
    for (auto &ci : comps) {
        if (ci.is_main) continue;
        // Strict isotropic 3D external void gap outside the frozen MainBody AABB [main_min, main_max]
        float gx = std::max(0.0f, std::max(main_min.x - ci.vmax.x, ci.vmin.x - main_max.x));
        float gy = std::max(0.0f, std::max(main_min.y - ci.vmax.y, ci.vmin.y - main_max.y));
        float gz = std::max(0.0f, std::max(main_min.z - ci.vmax.z, ci.vmin.z - main_max.z));
        float gap_main = std::sqrt(gx * gx + gy * gy + gz * gz);
        ci.gap_main = gap_main;
        float gap_ratio = gap_main / main_diag;

        // Hard Far-Field Void Gate: anything inside or within 40% of main_diag from MainBody is STRICTLY PROTECTED!
        if (gap_ratio < 0.40f) continue;

        Vector3 cc = (ci.vmin + ci.vmax) * 0.5f;
        float dist_center = cc.distance_to(main_center);

        bool pass_far = false;
        if (gap_ratio >= 1.25f) {
            // Ultra-far bounding-box exploder (> 1.25x entire main body diagonal across empty space)
            pass_far = (ci.point_count <= cap_ultra_far_pts);
        } else if (gap_ratio >= 0.75f) {
            // Clearly far detached stray debris (> 0.75x main_diag void)
            pass_far = (ci.point_count <= cap_mid_far_pts);
        } else {
            // Outer-band [0.40x .. 0.75x): require BOTH low visual mass AND statistical radial SOR confirmation
            pass_far = (ci.point_count <= cap_mid_far_pts) && (dist_center >= sor_thresh);
        }

        if (pass_far) {
            ci.is_outlier = true;
            confirmed_vox_outliers += ci.point_count;
            if (gap_ratio > max_gap_ratio) max_gap_ratio = gap_ratio;
        }
    }

    const uint64_t total_outliers = confirmed_vox_outliers + uint64_t(extreme_count);
    const float outlier_ratio = float(double(total_outliers) / double(std::max(1u, active_count)));

    // Stage 5: Gather confirmed outlier indices + exact clean/union bounds + extreme-axis-prioritized red boxes
    algo_set_progress(0.86f, "汇总远场离群点索引与高亮标注框...");
    std::vector<uint8_t> vox_is_out(total_voxels, 0u);
    for (uint32_t v = 0; v < total_voxels; ++v) {
        if (comps[vox_comp[v]].is_outlier) vox_is_out[v] = 1u;
    }

    std::vector<std::vector<int32_t>> th_out_ids(n_threads);
    std::vector<Vector3> th_cmin(n_threads, Vector3(1e30f, 1e30f, 1e30f));
    std::vector<Vector3> th_cmax(n_threads, Vector3(-1e30f, -1e30f, -1e30f));
    std::vector<Vector3> th_omin(n_threads, Vector3(1e30f, 1e30f, 1e30f));
    std::vector<Vector3> th_omax(n_threads, Vector3(-1e30f, -1e30f, -1e30f));
    std::vector<std::vector<Vector3>> th_extreme_pts(n_threads);

    run_parallel([&](uint32_t tid) {
        const uint32_t i0 = uint32_t((uint64_t(n) * tid) / n_threads);
        const uint32_t i1 = uint32_t((uint64_t(n) * (tid + 1u)) / n_threads);
        Vector3 cmin(1e30f, 1e30f, 1e30f), cmax(-1e30f, -1e30f, -1e30f);
        Vector3 omin(1e30f, 1e30f, 1e30f), omax(-1e30f, -1e30f, -1e30f);
        auto &oids = th_out_ids[tid];
        auto &epts = th_extreme_pts[tid];
        for (uint32_t i = i0; i < i1; ++i) {
            uint64_t k = pt_keys[i];
            if (k == kSkippedKey63) continue;
            uint32_t st = state[i];
            uint32_t slot = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
            Vector3 wp = transform_src_pt(asset->geom[i], objs.mats[slot], !objs.non_id[slot]);
            bool is_o = false;
            if (k == kExtremeOutlierKey63) {
                is_o = true;
                if (epts.size() < 2048u) epts.push_back(wp);
            } else {
                int32_t vid = shard_vid_map[voxel_shard_of(k)].find_val_or_neg1(k);
                if (vid >= 0 && vox_is_out[uint32_t(vid)]) is_o = true;
            }
            if (is_o) {
                oids.push_back(int32_t(i));
                omin = omin.min(wp);
                omax = omax.max(wp);
            } else {
                cmin = cmin.min(wp);
                cmax = cmax.max(wp);
            }
        }
        th_cmin[tid] = cmin; th_cmax[tid] = cmax;
        th_omin[tid] = omin; th_omax[tid] = omax;
    });

    Vector3 clean_min(1e30f, 1e30f, 1e30f), clean_max(-1e30f, -1e30f, -1e30f);
    Vector3 out_min(1e30f, 1e30f, 1e30f), out_max(-1e30f, -1e30f, -1e30f);
    size_t gathered_out = 0u;
    for (uint32_t t = 0; t < n_threads; ++t) {
        clean_min = clean_min.min(th_cmin[t]);
        clean_max = clean_max.max(th_cmax[t]);
        out_min = out_min.min(th_omin[t]);
        out_max = out_max.max(th_omax[t]);
        gathered_out += th_out_ids[t].size();
    }
    if (clean_min.x > clean_max.x) { clean_min = main_min; clean_max = main_max; }
    const float clean_diag = std::max(1e-3f, (clean_max - clean_min).length());
    const Vector3 clean_center = (clean_min + clean_max) * 0.5f;
    const float diag_inflation = exact_diag / clean_diag;

    // Conservative global trigger gate: must genuinely inflate bounding box (>= 1.45x) or contain runaway extreme points,
    // and never exceed 5% of total scene points!
    const bool has_outliers = (
        gathered_out > 0u &&
        outlier_ratio <= 0.05f &&
        (
            (diag_inflation >= 1.45f) ||
            (extreme_count > 0u)
        )
    );

    double elapsed_ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t_start).count();
    res["ok"] = true;
    res["has_outliers"] = has_outliers;
    res["outlier_count"] = int64_t(gathered_out);
    res["outlier_ratio"] = outlier_ratio;
    res["core_diag"] = core_diag;
    res["main_diag"] = main_diag;
    res["clean_diag"] = clean_diag;
    res["exact_diag"] = exact_diag;
    res["diag_inflation"] = diag_inflation;
    res["main_min"] = main_min;
    res["main_max"] = main_max;
    res["clean_min"] = clean_min;
    res["clean_max"] = clean_max;
    res["clean_center"] = clean_center;
    res["union_min"] = exact_min;
    res["union_max"] = exact_max;
    res["union_center"] = (exact_min + exact_max) * 0.5f;
    res["elapsed_ms"] = elapsed_ms;

    if (!has_outliers) {
        res["reason"] = (outlier_ratio > 0.05f) ? "safety-cap-abstained" : "no-significant-outliers";
        algo_set_progress(1.0f, "未发现需清理离群点");
        return res;
    }

    PackedInt32Array out_indices;
    out_indices.resize(int64_t(gathered_out));
    int32_t *dst_ptr = out_indices.ptrw();
    size_t wp_off = 0u;
    for (uint32_t t = 0; t < n_threads; ++t) {
        if (!th_out_ids[t].empty()) {
            std::memcpy(dst_ptr + wp_off, th_out_ids[t].data(), th_out_ids[t].size() * sizeof(int32_t));
            wp_off += th_out_ids[t].size();
        }
    }
    res["indices"] = out_indices;

    // Group confirmed far-field outlier components into clean, non-overlapping visual red callout boxes
    // STRICTLY guarding the MainBody zone AND guaranteeing coverage of the extreme bounding-box-stretching outliers!
    struct VisualBox {
        Vector3 bmin;
        Vector3 bmax;
        uint64_t count = 0u;
        float gap_main = 0.0f;
        bool merged_away = false;
    };
    auto compute_gap_main = [&](const Vector3 &mn, const Vector3 &mx) -> float {
        float gx = std::max(0.0f, std::max(main_min.x - mx.x, mn.x - main_max.x));
        float gy = std::max(0.0f, std::max(main_min.y - mx.y, mn.y - main_max.y));
        float gz = std::max(0.0f, std::max(main_min.z - mx.z, mn.z - main_max.z));
        return std::sqrt(gx * gx + gy * gy + gz * gz);
    };

    std::vector<VisualBox> vboxes;
    for (const auto &ci : comps) {
        if (ci.is_outlier && ci.point_count > 0u) {
            vboxes.push_back({ci.vmin, ci.vmax, ci.point_count, ci.gap_main, false});
        }
    }
    if (extreme_count > 0u) {
        for (uint32_t t = 0; t < n_threads; ++t) {
            for (const auto &op : th_extreme_pts[t]) {
                Vector3 mn = op - Vector3(v_macro, v_macro, v_macro);
                Vector3 mx = op + Vector3(v_macro, v_macro, v_macro);
                vboxes.push_back({mn, mx, 1u, compute_gap_main(mn, mx), false});
            }
        }
    }

    // Sort farthest-first so far-field regions coalesce cleanly without dragging close specks inward
    std::sort(vboxes.begin(), vboxes.end(), [](const VisualBox &a, const VisualBox &b) {
        return a.gap_main > b.gap_main;
    });
    // Strict no-entry guard around MainBody (padded by 16% of main_diag so NO merged red box ever touches the main scene!)
    const Vector3 guard_pad(main_diag * 0.16f, main_diag * 0.16f, main_diag * 0.16f);
    const Vector3 guard_min = main_min - guard_pad;
    const Vector3 guard_max = main_max + guard_pad;
    auto aabb_overlaps_guard = [&](const Vector3 &mn, const Vector3 &mx) -> bool {
        return (mn.x < guard_max.x && mx.x > guard_min.x) &&
               (mn.y < guard_max.y && mx.y > guard_min.y) &&
               (mn.z < guard_max.z && mx.z > guard_min.z);
    };

    for (size_t i = 0; i < vboxes.size(); ++i) {
        if (vboxes[i].merged_away) continue;
        bool changed = true;
        while (changed) {
            changed = false;
            float di = vboxes[i].gap_main;
            for (size_t j = i + 1u; j < vboxes.size(); ++j) {
                if (vboxes[j].merged_away) continue;
                float d_avg = 0.5f * (di + vboxes[j].gap_main);
                float merge_gap = std::max(main_diag * 0.16f, d_avg * 0.24f);
                float max_box_diag = std::max(main_diag * 0.72f, d_avg * 0.55f);
                float gx = std::max(0.0f, std::max(vboxes[i].bmin.x - vboxes[j].bmax.x, vboxes[j].bmin.x - vboxes[i].bmax.x));
                float gy = std::max(0.0f, std::max(vboxes[i].bmin.y - vboxes[j].bmax.y, vboxes[j].bmin.y - vboxes[i].bmax.y));
                float gz = std::max(0.0f, std::max(vboxes[i].bmin.z - vboxes[j].bmax.z, vboxes[j].bmin.z - vboxes[i].bmax.z));
                if (std::sqrt(gx * gx + gy * gy + gz * gz) <= merge_gap) {
                    Vector3 comb_min = vboxes[i].bmin.min(vboxes[j].bmin);
                    Vector3 comb_max = vboxes[i].bmax.max(vboxes[j].bmax);
                    if (aabb_overlaps_guard(comb_min, comb_max)) continue;
                    if ((comb_max - comb_min).length() > max_box_diag) continue;
                    vboxes[i].bmin = comb_min;
                    vboxes[i].bmax = comb_max;
                    vboxes[i].count += vboxes[j].count;
                    vboxes[i].gap_main = compute_gap_main(comb_min, comb_max);
                    vboxes[j].merged_away = true;
                    di = vboxes[i].gap_main;
                    changed = true;
                }
            }
        }
    }

    std::vector<VisualBox> merged_boxes;
    for (const auto &vb : vboxes) {
        if (!vb.merged_away) merged_boxes.push_back(vb);
    }

    // Extreme-Axis-First Selection (up to 12 callout boxes):
    // 1. ALWAYS include the boxes driving the 6 extreme bounding-box faces (min/max X, Y, Z) so farthest blue-zone drivers are NEVER dropped!
    // 2. Fill remaining slots by bounding-box bloat impact = gap_main * (1 + 0.30 * log2(count + 1)) descending.
    std::vector<uint8_t> picked(merged_boxes.size(), 0u);
    std::vector<VisualBox> final_boxes;
    if (!merged_boxes.empty()) {
        size_t ex_idx[6] = {0, 0, 0, 0, 0, 0};
        for (size_t k = 1u; k < merged_boxes.size(); ++k) {
            if (merged_boxes[k].bmin.x < merged_boxes[ex_idx[0]].bmin.x) ex_idx[0] = k;
            if (merged_boxes[k].bmax.x > merged_boxes[ex_idx[1]].bmax.x) ex_idx[1] = k;
            if (merged_boxes[k].bmin.y < merged_boxes[ex_idx[2]].bmin.y) ex_idx[2] = k;
            if (merged_boxes[k].bmax.y > merged_boxes[ex_idx[3]].bmax.y) ex_idx[3] = k;
            if (merged_boxes[k].bmin.z < merged_boxes[ex_idx[4]].bmin.z) ex_idx[4] = k;
            if (merged_boxes[k].bmax.z > merged_boxes[ex_idx[5]].bmax.z) ex_idx[5] = k;
        }
        for (int e = 0; e < 6; ++e) {
            size_t idx = ex_idx[e];
            if (!picked[idx]) {
                picked[idx] = 1u;
                final_boxes.push_back(merged_boxes[idx]);
            }
        }
        std::vector<size_t> rem;
        for (size_t k = 0u; k < merged_boxes.size(); ++k) {
            if (!picked[k]) rem.push_back(k);
        }
        auto impact_score = [](const VisualBox &b) -> float {
            return b.gap_main * (1.0f + 0.30f * std::log2(float(b.count) + 1.0f));
        };
        std::sort(rem.begin(), rem.end(), [&](size_t a, size_t b) {
            return impact_score(merged_boxes[a]) > impact_score(merged_boxes[b]);
        });
        for (size_t idx : rem) {
            if (final_boxes.size() >= 12u) break;
            final_boxes.push_back(merged_boxes[idx]);
        }
        // Order final display boxes by impact score descending so #1..#6 callout tags mark the most dramatic outliers first!
        std::sort(final_boxes.begin(), final_boxes.end(), [&](const VisualBox &a, const VisualBox &b) {
            return impact_score(a) > impact_score(b);
        });
    }

    // Smart camera pullback bounds: frame MainBody + readable-range far outliers (<= 2.5 * clean_diag)
    // so the main scene stays large & unmistakably recognizable in the center while far red boxes & edge arrows stand out!
    Vector3 vis_min = clean_min;
    Vector3 vis_max = clean_max;
    double cov_xx = 0.0, cov_xz = 0.0, cov_zz = 0.0, cov_yy = 0.0;
    Vector3 max_disp_vec(0, 0, 0);
    float max_disp_len = 0.0f;
    bool any_in_range = false;
    Array clusters_arr;
    for (const auto &fb : final_boxes) {
        Vector3 fc = (fb.bmin + fb.bmax) * 0.5f;
        float d_core = fc.distance_to(clean_center);
        bool is_extreme = (d_core > clean_diag * 2.5f);
        if (!is_extreme) {
            vis_min = vis_min.min(fb.bmin);
            vis_max = vis_max.max(fb.bmax);
            any_in_range = true;
            Vector3 dir = fc - clean_center;
            double w = std::sqrt(double(fb.count)) + 1.0;
            cov_xx += w * double(dir.x) * double(dir.x);
            cov_xz += w * double(dir.x) * double(dir.z);
            cov_zz += w * double(dir.z) * double(dir.z);
            cov_yy += w * double(dir.y) * double(dir.y);
            if (d_core > max_disp_len) { max_disp_len = d_core; max_disp_vec = dir; }
        }
        Dictionary cd;
        cd["min"] = fb.bmin;
        cd["max"] = fb.bmax;
        cd["center"] = fc;
        cd["count"] = int64_t(fb.count);
        cd["gap_from_main"] = fb.gap_main;
        cd["dist_from_core"] = d_core;
        cd["is_extreme_far"] = is_extreme;
        clusters_arr.append(cd);
    }
    if (!any_in_range && !final_boxes.empty()) {
        for (size_t k = 0u; k < std::min<size_t>(final_boxes.size(), 4u); ++k) {
            Vector3 p0 = (final_boxes[k].bmin + final_boxes[k].bmax) * 0.5f;
            Vector3 d = (p0 - clean_center);
            if (d.length_squared() < 1e-6f) continue;
            d.normalize();
            Vector3 clamped_pt = clean_center + d * (clean_diag * 2.8f);
            vis_min = vis_min.min(clamped_pt);
            vis_max = vis_max.max(clamped_pt);
            cov_xx += double(d.x) * double(d.x);
            cov_xz += double(d.x) * double(d.z);
            cov_zz += double(d.z) * double(d.z);
            cov_yy += double(d.y) * double(d.y);
            if (k == 0u) max_disp_vec = d;
        }
    }

    // Principal horizontal spread axis via 2x2 symmetric eigendecomposition (never cancels opposite-side outliers!)
    Vector3 spread_axis(0, 1, 0);
    double horiz_energy = cov_xx + cov_zz;
    if (horiz_energy > cov_yy * 0.15 && horiz_energy > 1e-6) {
        double tr = cov_xx + cov_zz;
        double diff = cov_xx - cov_zz;
        double disc = std::sqrt(std::max(0.0, diff * diff + 4.0 * cov_xz * cov_xz));
        double lam1 = 0.5 * (tr + disc);
        double vx = (std::fabs(cov_xz) > 1e-9) ? (lam1 - cov_zz) : ((cov_xx >= cov_zz) ? 1.0 : 0.0);
        double vz = (std::fabs(cov_xz) > 1e-9) ? cov_xz : ((cov_xx >= cov_zz) ? 0.0 : 1.0);
        double vn = std::sqrt(vx * vx + vz * vz);
        if (vn > 1e-9) spread_axis = Vector3(float(vx / vn), 0.0f, float(vz / vn));
    } else if (max_disp_vec.length_squared() > 1e-6f) {
        spread_axis = max_disp_vec.normalized();
    }

    res["clusters"] = clusters_arr;
    res["cluster_count"] = int(final_boxes.size());
    res["camera_focus_min"] = vis_min;
    res["camera_focus_max"] = vis_max;
    res["outlier_dir"] = spread_axis;
    res["reason"] = "outliers-detected";
    algo_set_progress(1.0f, "远场离群点检测完成");
    return res;
}

Dictionary SplatAlgorithms::compute_filter_histogram(const Ref<SplatEditSession> &p_session, int32_t p_kind, int32_t p_metric, int32_t p_bins) {
    Dictionary res;
    int32_t bins = std::clamp(p_bins, 8, 128);
    PackedFloat32Array out_bins;
    out_bins.resize(bins);
    for (int32_t b = 0; b < bins; ++b) out_bins[b] = 0.0f;

    res["ok"] = false;
    res["bins"] = out_bins;
    res["range_min"] = 0.0f;
    res["range_max"] = (p_kind == 0) ? 1.0f : 0.5f;
    res["p5"] = 0.0f;
    res["p95"] = (p_kind == 0) ? 1.0f : 0.5f;
    res["sampled"] = 0;
    if (p_session.is_null() || !p_session->has_asset() || algo_canceled()) return res;

    auto asset = p_session->asset_ptr();
    const auto &state = p_session->state_vec();
    const uint32_t n = asset->point_count;
    if (n == 0u) return res;

    ObjFastTable objs;
    objs.fill(p_session);

    const uint32_t step = std::max(1u, n / 240000u);
    const uint32_t sample_slots = (n + step - 1u) / step;
    const uint32_t n_threads = splat::pick_worker_threads(splat::AlgoThreadClass::STRIDED_IO, sample_slots, 32768u, 16384u);
    std::vector<std::vector<float>> per_t_vals(n_threads);

    auto worker = [&](uint32_t tid) {
        uint32_t s0 = uint32_t((uint64_t(sample_slots) * tid) / n_threads);
        uint32_t s1 = uint32_t((uint64_t(sample_slots) * (tid + 1u)) / n_threads);
        auto &lv = per_t_vals[tid];
        lv.reserve(s1 - s0);
        for (uint32_t s = s0; s < s1; ++s) {
            if ((s & 16383u) == 0u && algo_canceled()) return;
            uint32_t i = s * step;
            if (i >= n) break;
            uint32_t st = state[i];
            if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN)) continue;
            uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
            if (!objs.vis[oid]) continue;
            const auto &g = asset->geom[i];
            if (p_kind == 0) {
                lv.push_back(float((g.rgba8 >> 24u) & 0xFFu) / 255.0f);
            } else {
                float mul = objs.scale_mul[oid];
                float sx = std::exp(std::clamp(splat::half_to_float(uint16_t(g.scale_xy_f16 & 0xFFFFu)), -18.0f, 10.0f)) * mul;
                float sy = std::exp(std::clamp(splat::half_to_float(uint16_t(g.scale_xy_f16 >> 16)), -18.0f, 10.0f)) * mul;
                float sz = std::exp(std::clamp(splat::half_to_float(uint16_t(g.scale_z_qw_f16 & 0xFFFFu)), -18.0f, 10.0f)) * mul;
                float mx = std::max({sx, sy, sz});
                float mn = std::max(1e-6f, std::min({sx, sy, sz}));
                float v = mx;
                if (p_metric == 2) v = mx / mn;
                else if (p_metric == 1) v = (sx + sy + sz) * 0.33333333f;
                if (std::isfinite(v)) lv.push_back(v);
            }
        }
    };
    if (n_threads > 1u) {
        std::vector<std::thread> ths;
        for (uint32_t t = 1u; t < n_threads; ++t) ths.emplace_back(worker, t);
        worker(0u);
        for (auto &th : ths) th.join();
    } else {
        worker(0u);
    }
    if (algo_canceled()) return res;

    size_t total_v = 0u;
    for (const auto &lv : per_t_vals) total_v += lv.size();
    std::vector<float> vals;
    vals.reserve(total_v);
    for (const auto &lv : per_t_vals) vals.insert(vals.end(), lv.begin(), lv.end());

    if (vals.empty()) return res;

    auto quantile_of = [&](float q) -> float {
        size_t k = size_t(std::clamp(q, 0.0f, 1.0f) * float(vals.size() - 1));
        std::nth_element(vals.begin(), vals.begin() + k, vals.end());
        return vals[k];
    };
    float p5 = quantile_of(0.05f);
    float p95 = quantile_of(0.95f);
    float p99 = quantile_of(0.99f);
    float r_min = 0.0f;
    float r_max = (p_kind == 0) ? 1.0f : std::max(0.05f, std::min(50.0f, p99 * 1.15f));

    std::vector<uint32_t> counts(size_t(bins), 0u);
    float inv_span = 1.0f / std::max(1e-6f, r_max - r_min);
    uint32_t max_c = 1u;
    for (float v : vals) {
        int b = std::clamp(int(std::floor((v - r_min) * inv_span * float(bins))), 0, bins - 1);
        counts[size_t(b)]++;
        if (counts[size_t(b)] > max_c) max_c = counts[size_t(b)];
    }
    float denom = std::sqrt(float(max_c));
    for (int32_t b = 0; b < bins; ++b) {
        out_bins[b] = (counts[size_t(b)] > 0u) ? (std::sqrt(float(counts[size_t(b)])) / denom) : 0.0f;
    }

    res["ok"] = true;
    res["bins"] = out_bins;
    res["range_min"] = r_min;
    res["range_max"] = r_max;
    res["p5"] = p5;
    res["p95"] = p95;
    res["sampled"] = int64_t(vals.size());
    return res;
}

namespace {

struct SupportPlaneFit {
    bool ok = false;
    Vector3 origin;
    Vector3 normal;
    Vector3 tangent_u;
    Vector3 tangent_v;
    Quaternion quat;
    float inlier_ratio = 0.0f;
};

// Exact 1:1 V1.9 plane-inpaint.js fitSupportPlaneRansac (deterministic 140-iter RANSAC + inlier mean refinement)
SupportPlaneFit fit_support_plane_ransac(const std::vector<Vector3> &pts, const Vector3 &cam_pos) {
    SupportPlaneFit out;
    const size_t m = pts.size();
    if (m < 3u) return out;

    Vector3 mean(0, 0, 0);
    for (const Vector3 &p : pts) mean += p;
    mean /= float(m);

    double avg_dist = 0.0;
    for (const Vector3 &p : pts) avg_dist += double(p.distance_to(mean));
    avg_dist = std::max(0.02, avg_dist / double(m));
    const float inlier_thresh = std::max(0.008f, float(avg_dist * 0.075));

    Vector3 best_normal(0, 0, 1);
    Vector3 best_origin = mean;
    int best_count = -1;

    const int iters = std::min(140, std::max(40, int(m)));
    uint32_t seed = 1337u;
    auto next_rand = [&]() -> double {
        seed = seed * 1664525u + 1013904223u;
        return double(seed) / 4294967296.0;
    };

    for (int it = 0; it < iters; ++it) {
        size_t i0 = std::min(m - 1u, size_t(std::floor(next_rand() * double(m))));
        size_t i1 = std::min(m - 1u, size_t(std::floor(next_rand() * double(m))));
        size_t i2 = std::min(m - 1u, size_t(std::floor(next_rand() * double(m))));
        if (i0 == i1 || i1 == i2 || i0 == i2) continue;
        Vector3 cand_n = (pts[i1] - pts[i0]).cross(pts[i2] - pts[i0]);
        float len = cand_n.length();
        if (len < 1e-6f) continue;
        cand_n /= len;

        const Vector3 &p0 = pts[i0];
        int count = 0;
        for (size_t k = 0; k < m; ++k) {
            float d = std::fabs((pts[k] - p0).dot(cand_n));
            if (d <= inlier_thresh) count++;
        }
        if (count > best_count) {
            best_count = count;
            best_normal = cand_n;
            best_origin = p0;
        }
    }

    Vector3 refined_origin(0, 0, 0);
    int inlier_n = 0;
    const float refine_th = inlier_thresh * 1.4f;
    for (size_t k = 0; k < m; ++k) {
        if (std::fabs((pts[k] - best_origin).dot(best_normal)) <= refine_th) {
            refined_origin += pts[k];
            inlier_n++;
        }
    }
    if (inlier_n >= 3) refined_origin /= float(inlier_n);
    else refined_origin = mean;

    // Orient normal toward camera
    if (best_normal.dot(cam_pos - refined_origin) < 0.0f) {
        best_normal = -best_normal;
    }

    // Orthonormal planar basis (u, v, n) matching V1.9 plane-inpaint.js:101-107
    Vector3 ref = (std::fabs(best_normal.z) < 0.9f) ? Vector3(0, 0, 1) : Vector3(1, 0, 0);
    Vector3 tan_u = ref.cross(best_normal).normalized();
    Vector3 tan_v = best_normal.cross(tan_u).normalized();
    Basis rot_b;
    rot_b.set_column(0, tan_u);
    rot_b.set_column(1, tan_v);
    rot_b.set_column(2, best_normal);

    out.ok = true;
    out.origin = refined_origin;
    out.normal = best_normal;
    out.tangent_u = tan_u;
    out.tangent_v = tan_v;
    out.quat = rot_b.get_rotation_quaternion().normalized();
    out.inlier_ratio = float(inlier_n) / float(m);
    return out;
}

// Exact 1:1 V1.9 plane-inpaint.js isInsideQuadUV (convex quad membership)
bool is_inside_quad_uv(float u, float v, const std::vector<Vector2> &quad_uv) {
    if (quad_uv.size() < 3u) return true;
    int sign = 0;
    const size_t n = quad_uv.size();
    for (size_t i = 0; i < n; ++i) {
        const Vector2 &a = quad_uv[i];
        const Vector2 &b = quad_uv[(i + 1u) % n];
        float cross = (b.x - a.x) * (v - a.y) - (b.y - a.y) * (u - a.x);
        if (std::fabs(cross) < 1e-7f) continue;
        int s = (cross > 0.0f) ? 1 : -1;
        if (sign == 0) sign = s;
        else if (sign != s) return false;
    }
    return true;
}

// Exact 1:1 V1.9 plane-inpaint.js fillGridL1: up to 80 Laplace iterations + 35% PatchMatch high-pass grain transfer
void fill_grid_l1_inplace(std::vector<float> &rgb_out, const std::vector<float> &rgb_known, const std::vector<uint8_t> &known_mask, int gw, int gh) {
    const size_t total = static_cast<size_t>(gw) * static_cast<size_t>(gh);
    rgb_out.assign(total * 3u, 140.0f);

    double sum_r = 0.0, sum_g = 0.0, sum_b = 0.0;
    std::vector<size_t> known_list;
    known_list.reserve(total / 2u);
    for (size_t i = 0; i < total; ++i) {
        if (known_mask[i]) {
            rgb_out[i * 3u + 0] = rgb_known[i * 3u + 0];
            rgb_out[i * 3u + 1] = rgb_known[i * 3u + 1];
            rgb_out[i * 3u + 2] = rgb_known[i * 3u + 2];
            sum_r += double(rgb_known[i * 3u + 0]);
            sum_g += double(rgb_known[i * 3u + 1]);
            sum_b += double(rgb_known[i * 3u + 2]);
            known_list.push_back(i);
        }
    }
    const float avg_r = known_list.empty() ? 140.0f : float(sum_r / double(known_list.size()));
    const float avg_g = known_list.empty() ? 140.0f : float(sum_g / double(known_list.size()));
    const float avg_b = known_list.empty() ? 140.0f : float(sum_b / double(known_list.size()));
    for (size_t i = 0; i < total; ++i) {
        if (!known_mask[i]) {
            rgb_out[i * 3u + 0] = avg_r;
            rgb_out[i * 3u + 1] = avg_g;
            rgb_out[i * 3u + 2] = avg_b;
        }
    }

    std::vector<float> tmp = rgb_out;
    const int iters = std::min(80, std::max(24, std::max(gw, gh)));
    for (int it = 0; it < iters; ++it) {
        tmp = rgb_out;
        for (int y = 1; y < gh - 1; ++y) {
            for (int x = 1; x < gw - 1; ++x) {
                size_t idx = static_cast<size_t>(y) * static_cast<size_t>(gw) + static_cast<size_t>(x);
                if (known_mask[idx]) continue;
                size_t l = (idx - 1u) * 3u, r = (idx + 1u) * 3u;
                size_t u = (idx - size_t(gw)) * 3u, d = (idx + size_t(gw)) * 3u;
                size_t i3 = idx * 3u;
                tmp[i3 + 0] = 0.25f * (rgb_out[l + 0] + rgb_out[r + 0] + rgb_out[u + 0] + rgb_out[d + 0]);
                tmp[i3 + 1] = 0.25f * (rgb_out[l + 1] + rgb_out[r + 1] + rgb_out[u + 1] + rgb_out[d + 1]);
                tmp[i3 + 2] = 0.25f * (rgb_out[l + 2] + rgb_out[r + 2] + rgb_out[u + 2] + rgb_out[d + 2]);
            }
        }
        rgb_out.swap(tmp);
    }

    // Subtle high-frequency texture detail transfer from nearby known collar pixels (avoids flat plastic look!)
    if (known_list.size() >= 12u) {
        uint32_t seed = 424242u;
        auto rand01 = [&]() -> double {
            seed = seed * 1664525u + 1013904223u;
            return double(seed) / 4294967296.0;
        };
        for (int y = 1; y < gh - 1; ++y) {
            for (int x = 1; x < gw - 1; ++x) {
                size_t idx = static_cast<size_t>(y) * static_cast<size_t>(gw) + static_cast<size_t>(x);
                if (known_mask[idx]) continue;
                size_t s_idx = known_list[std::min(known_list.size() - 1u, size_t(std::floor(rand01() * double(known_list.size()))))];
                int sx = int(s_idx % size_t(gw));
                int sy = int(s_idx / size_t(gw));
                if (sx > 0 && sx < gw - 1 && sy > 0 && sy < gh - 1 && known_mask[s_idx - 1u]) {
                    size_t s3 = s_idx * 3u;
                    size_t n3 = (s_idx - 1u) * 3u;
                    size_t i3 = idx * 3u;
                    float dr = (rgb_known[s3 + 0] - rgb_known[n3 + 0]) * 0.35f;
                    float dg = (rgb_known[s3 + 1] - rgb_known[n3 + 1]) * 0.35f;
                    float db = (rgb_known[s3 + 2] - rgb_known[n3 + 2]) * 0.35f;
                    rgb_out[i3 + 0] = std::clamp(rgb_out[i3 + 0] + dr, 0.0f, 255.0f);
                    rgb_out[i3 + 1] = std::clamp(rgb_out[i3 + 1] + dg, 0.0f, 255.0f);
                    rgb_out[i3 + 2] = std::clamp(rgb_out[i3 + 2] + db, 0.0f, 255.0f);
                }
            }
        }
    }
}

void write_xf_proj_vp(const Transform3D &cam_xform, const Projection &cam_proj, float vp_m[16], float &out_y_sign) {
    Transform3D view_xf = cam_xform.affine_inverse();
    float vm[16] = {
        view_xf.basis.rows[0].x, view_xf.basis.rows[1].x, view_xf.basis.rows[2].x, 0.0f,
        view_xf.basis.rows[0].y, view_xf.basis.rows[1].y, view_xf.basis.rows[2].y, 0.0f,
        view_xf.basis.rows[0].z, view_xf.basis.rows[1].z, view_xf.basis.rows[2].z, 0.0f,
        view_xf.origin.x,        view_xf.origin.y,        view_xf.origin.z,        1.0f
    };
    float pm[16];
    for (int c = 0; c < 4; ++c) {
        pm[c * 4 + 0] = cam_proj.columns[c].x;
        pm[c * 4 + 1] = cam_proj.columns[c].y;
        pm[c * 4 + 2] = cam_proj.columns[c].z;
        pm[c * 4 + 3] = cam_proj.columns[c].w;
    }
    for (int col = 0; col < 4; ++col) {
        for (int row = 0; row < 4; ++row) {
            float s = 0.0f;
            for (int k = 0; k < 4; ++k) s += pm[k * 4 + row] * vm[col * 4 + k];
            vp_m[col * 4 + row] = s;
        }
    }
    out_y_sign = (cam_proj.columns[1].y < 0.0f) ? -1.0f : 1.0f;
}

bool unproject_screen01_to_plane(
    float nx01, float ny01,
    const Transform3D &cam_xform, const Projection &cam_proj,
    const Vector3 &plane_origin, const Vector3 &plane_normal,
    Vector3 &out_hit) {

    const float ndc_x = nx01 * 2.0f - 1.0f;
    const float y_sign = (cam_proj.columns[1].y < 0.0f) ? -1.0f : 1.0f;
    const float ndc_y = (1.0f - ny01 * 2.0f) * y_sign;
    const Projection inv_p = cam_proj.inverse();
    Vector3 ray_orig, ray_dir;

    if (cam_proj.is_orthogonal()) {
        Vector4 p_near = inv_p.xform(Vector4(ndc_x, ndc_y, -1.0f, 1.0f));
        Vector4 p_far  = inv_p.xform(Vector4(ndc_x, ndc_y,  1.0f, 1.0f));
        Vector3 vn = Vector3(p_near.x, p_near.y, p_near.z) / std::max(1e-6f, std::fabs(p_near.w));
        Vector3 vf = Vector3(p_far.x,  p_far.y,  p_far.z)  / std::max(1e-6f, std::fabs(p_far.w));
        ray_orig = cam_xform.xform(vn);
        ray_dir = (cam_xform.xform(vf) - ray_orig).normalized();
    } else {
        Vector4 p_far = inv_p.xform(Vector4(ndc_x, ndc_y, 1.0f, 1.0f));
        float w = (std::fabs(p_far.w) > 1e-6f) ? p_far.w : 1.0f;
        Vector3 v_dir = Vector3(p_far.x / w, p_far.y / w, p_far.z / w);
        if (v_dir.z > 0.0f) v_dir = -v_dir;
        ray_orig = cam_xform.origin;
        ray_dir = cam_xform.basis.xform(v_dir).normalized();
    }

    float denom = ray_dir.dot(plane_normal);
    if (std::fabs(denom) < 1e-5f) return false;
    float t = (plane_origin - ray_orig).dot(plane_normal) / denom;
    if (!cam_proj.is_orthogonal() && t <= 1e-4f) return false;
    out_hit = ray_orig + ray_dir * t;
    return true;
}

bool extract_mask_l8_at_size(const Ref<Image> &p_mask_img, int target_w, int target_h, std::vector<uint8_t> &out_mask) {
    if (p_mask_img.is_null() || p_mask_img->is_empty() || target_w <= 0 || target_h <= 0) return false;
    Ref<Image> m = p_mask_img->duplicate();
    if (m->get_format() != Image::FORMAT_L8) m->convert(Image::FORMAT_L8);
    if (m->get_width() != target_w || m->get_height() != target_h) {
        m->resize(target_w, target_h, Image::INTERPOLATE_BILINEAR);
    }
    PackedByteArray bytes = m->get_data();
    const size_t total = static_cast<size_t>(target_w) * static_cast<size_t>(target_h);
    if (static_cast<size_t>(bytes.size()) < total) return false;
    out_mask.resize(total);
    const uint8_t *sp = bytes.ptr();
    for (size_t i = 0; i < total; ++i) out_mask[i] = (sp[i] > 127u) ? 1u : 0u;
    return true;
}

} // namespace

Dictionary SplatAlgorithms::generate_plane_inpaint(
    const Ref<SplatEditSession> &p_session,
    const PackedVector3Array &p_collar_points,
    const PackedColorArray &p_collar_colors,
    const PackedVector3Array &p_quad_corners,
    const Vector3 &p_cam_pos,
    int32_t p_level,
    const Color &p_solid_color,
    const Ref<Image> &p_lama_rgb,
    float p_edge_feather) {

    Dictionary res;
    if (p_collar_points.size() < 6 || p_quad_corners.size() < 4) {
        res["ok"] = false; res["error"] = "Need >= 6 collar points and 4 quad corners";
        return res;
    }

    std::vector<Vector3> pts_vec(static_cast<size_t>(p_collar_points.size()));
    for (int64_t i = 0; i < p_collar_points.size(); ++i) pts_vec[static_cast<size_t>(i)] = p_collar_points[i];
    SupportPlaneFit pf = fit_support_plane_ransac(pts_vec, p_cam_pos);
    if (!pf.ok) {
        res["ok"] = false; res["error"] = "Plane RANSAC fit failed";
        return res;
    }

    std::vector<Vector2> q_uv(4);
    float umin = 1e30f, umax = -1e30f, vmin = 1e30f, vmax = -1e30f;
    for (int k = 0; k < 4; ++k) {
        Vector3 d = p_quad_corners[k] - pf.origin;
        float u = d.dot(pf.tangent_u), v = d.dot(pf.tangent_v);
        q_uv[static_cast<size_t>(k)] = Vector2(u, v);
        umin = std::min(umin, u); umax = std::max(umax, u);
        vmin = std::min(vmin, v); vmax = std::max(vmax, v);
    }
    float hole_w = std::max(0.01f, umax - umin);
    float hole_h = std::max(0.01f, vmax - vmin);
    int cells_u = std::clamp(int(std::lround(hole_w / std::max(hole_w, hole_h) * 48.0f)), 14, 84);
    int cells_v = std::clamp(int(std::lround(hole_h / std::max(hole_w, hole_h) * 48.0f)), 14, 84);
    float step_u = hole_w / float(cells_u);
    float step_v = hole_h / float(cells_v);

    const int pad = 6;
    const int gw = cells_u + pad * 2, gh = cells_v + pad * 2;
    std::vector<float> rgb_filled;
    if (p_level == 1 && p_collar_colors.size() == p_collar_points.size()) {
        std::vector<float> rgb_known(static_cast<size_t>(gw * gh) * 3u, 0.0f);
        std::vector<float> w_grid(static_cast<size_t>(gw * gh), 0.0f);
        std::vector<uint8_t> known(static_cast<size_t>(gw * gh), 0u);
        const float u_orig = umin - float(pad) * step_u;
        const float v_orig = vmin - float(pad) * step_v;
        for (int64_t i = 0; i < p_collar_points.size(); ++i) {
            Vector3 d = p_collar_points[i] - pf.origin;
            int gx = int(std::floor((d.dot(pf.tangent_u) - u_orig) / step_u));
            int gy = int(std::floor((d.dot(pf.tangent_v) - v_orig) / step_v));
            if (gx < 0 || gx >= gw || gy < 0 || gy >= gh) continue;
            size_t id = static_cast<size_t>(gy * gw + gx);
            rgb_known[id * 3u + 0] += p_collar_colors[i].r * 255.0f;
            rgb_known[id * 3u + 1] += p_collar_colors[i].g * 255.0f;
            rgb_known[id * 3u + 2] += p_collar_colors[i].b * 255.0f;
            w_grid[id] += 1.0f;
            known[id] = 1u;
        }
        for (size_t id = 0; id < w_grid.size(); ++id) {
            if (w_grid[id] > 0.0f) {
                rgb_known[id * 3u + 0] /= w_grid[id];
                rgb_known[id * 3u + 1] /= w_grid[id];
                rgb_known[id * 3u + 2] /= w_grid[id];
            }
        }
        fill_grid_l1_inplace(rgb_filled, rgb_known, known, gw, gh);
    }

    Vector3 log_scale(
        std::log(std::max(1e-5f, step_u * 0.78f)),
        std::log(std::max(1e-5f, step_v * 0.78f)),
        std::log(std::max(1e-5f, std::min(step_u, step_v) * 0.055f)));

    PackedVector3Array out_pos;
    PackedColorArray out_col;
    PackedVector3Array out_sc;
    PackedFloat32Array out_q;
    float feather = std::clamp(p_edge_feather, 0.05f, 0.45f);

    for (int iv = 0; iv < cells_v; ++iv) {
        float fv = (float(iv) + 0.5f) / float(cells_v);
        float v = vmin + fv * hole_h;
        float ev = std::min(fv, 1.0f - fv) / feather;
        for (int iu = 0; iu < cells_u; ++iu) {
            float fu = (float(iu) + 0.5f) / float(cells_u);
            float u = umin + fu * hole_w;
            if (!is_inside_quad_uv(u, v, q_uv)) continue;

            float eu = std::min(fu, 1.0f - fu) / feather;
            float edge_alpha = std::clamp(std::min(eu, ev), 0.42f, 1.0f) * (244.0f / 255.0f);

            Color c = p_solid_color;
            if (p_level == 1 && !rgb_filled.empty()) {
                size_t s3 = static_cast<size_t>((iv + pad) * gw + (iu + pad)) * 3u;
                c = Color(rgb_filled[s3] / 255.0f, rgb_filled[s3 + 1] / 255.0f, rgb_filled[s3 + 2] / 255.0f, 1.0f);
            } else if (p_level == 2 && p_lama_rgb.is_valid() && !p_lama_rgb->is_empty()) {
                int px = std::clamp(int(fu * float(p_lama_rgb->get_width() - 1)), 0, p_lama_rgb->get_width() - 1);
                int py = std::clamp(int((1.0f - fv) * float(p_lama_rgb->get_height() - 1)), 0, p_lama_rgb->get_height() - 1);
                c = p_lama_rgb->get_pixel(px, py);
            }
            c.a = edge_alpha;

            out_pos.push_back(pf.origin + pf.tangent_u * u + pf.tangent_v * v);
            out_col.push_back(c);
            out_sc.push_back(log_scale);
            out_q.push_back(pf.quat.x); out_q.push_back(pf.quat.y); out_q.push_back(pf.quat.z); out_q.push_back(pf.quat.w);
        }
    }

    int32_t added = 0;
    if (p_session.is_valid() && out_pos.size() > 0) {
        added = p_session->append_inpaint_splats(out_pos, out_col, out_sc, out_q, "Plane Inpaint");
    }
    res["ok"] = true;
    res["added_count"] = added;
    res["plane_normal"] = pf.normal;
    res["plane_origin"] = pf.origin;
    return res;
}

Dictionary SplatAlgorithms::fit_inpaint_plane_from_pick(
    const Ref<SplatEditSession> &p_session,
    const Transform3D &p_cam_xform,
    const Projection &p_cam_proj,
    const Vector4 &p_box_norm01,
    const PackedByteArray &p_pick_ids,
    int32_t p_pick_w,
    int32_t p_pick_h) {

    Dictionary res;
    if (p_session.is_null() || !p_session->has_asset() || p_pick_w <= 0 || p_pick_h <= 0) {
        res["ok"] = false; res["error"] = "Invalid session or pick buffer"; return res;
    }
    const size_t pick_cnt = static_cast<size_t>(p_pick_w) * static_cast<size_t>(p_pick_h);
    if (static_cast<size_t>(p_pick_ids.size()) < pick_cnt * 4u) {
        res["ok"] = false; res["error"] = "Pick buffer too small"; return res;
    }

    auto asset = p_session->asset_ptr();
    const auto &state = p_session->state_vec();
    const uint32_t n = asset->point_count;
    const uint32_t *pick_ptr = reinterpret_cast<const uint32_t *>(p_pick_ids.ptr());

    ObjFastTable objs;
    objs.fill(p_session);

    const float x0n = std::clamp(std::min(p_box_norm01.x, p_box_norm01.z), 0.0f, 1.0f);
    const float y0n = std::clamp(std::min(p_box_norm01.y, p_box_norm01.w), 0.0f, 1.0f);
    const float x1n = std::clamp(std::max(p_box_norm01.x, p_box_norm01.z), 0.0f, 1.0f);
    const float y1n = std::clamp(std::max(p_box_norm01.y, p_box_norm01.w), 0.0f, 1.0f);

    // Exact V1.9 plane-inpaint.js:273-305 outer collar sampling around hole box!
    const int bx0 = std::max(0, int(std::floor(x0n * float(p_pick_w))));
    const int by0 = std::max(0, int(std::floor(y0n * float(p_pick_h))));
    const int bx1 = std::min(p_pick_w - 1, int(std::ceil(x1n * float(p_pick_w))));
    const int by1 = std::min(p_pick_h - 1, int(std::ceil(y1n * float(p_pick_h))));
    const int bw = std::max(4, bx1 - bx0);
    const int bh = std::max(4, by1 - by0);
    const int pad_x = std::clamp(int(std::lround(double(bw) * 0.35)), 8, 48);
    const int pad_y = std::clamp(int(std::lround(double(bh) * 0.35)), 8, 48);
    const int step = std::max(1, int(std::floor(std::sqrt(double((bw + pad_x * 2) * (bh + pad_y * 2)) / 1400.0))));

    std::vector<Vector3> collar_pts;
    PackedVector3Array collar_pts_out;
    PackedColorArray collar_cols_out;
    std::vector<float> collar_scales;
    std::unordered_set<uint32_t> seen;
    collar_pts.reserve(1500);
    collar_scales.reserve(1500);

    for (int y = std::max(0, by0 - pad_y); y <= std::min(p_pick_h - 1, by1 + pad_y); y += step) {
        const size_t row = static_cast<size_t>(y) * static_cast<size_t>(p_pick_w);
        for (int x = std::max(0, bx0 - pad_x); x <= std::min(p_pick_w - 1, bx1 + pad_x); x += step) {
            if (x >= bx0 && x <= bx1 && y >= by0 && y <= by1) continue;
            uint32_t id1 = pick_ptr[row + size_t(x)];
            if (id1 == 0u || id1 - 1u >= n) continue;
            uint32_t idx = id1 - 1u;
            if (!seen.insert(idx).second) continue;
            uint32_t st = state[idx];
            if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN)) continue;
            uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
            if (!objs.vis[oid]) continue;
            const auto &g = asset->geom[idx];
            Vector3 wp = transform_src_pt(g, objs.mats[oid], !objs.non_id[oid]);
            collar_pts.push_back(wp);
            collar_pts_out.push_back(wp);
            Color col(
                float(g.rgba8 & 0xFFu) / 255.0f,
                float((g.rgba8 >> 8u) & 0xFFu) / 255.0f,
                float((g.rgba8 >> 16u) & 0xFFu) / 255.0f,
                1.0f);
            collar_cols_out.push_back(col);
            float sx = splat::half_to_float(uint16_t(g.scale_xy_f16 & 0xFFFFu));
            float sy = splat::half_to_float(uint16_t(g.scale_xy_f16 >> 16));
            float sz = splat::half_to_float(uint16_t(g.scale_z_qw_f16 & 0xFFFFu));
            float s_log = (sx + sy + sz) / 3.0f;
            collar_scales.push_back(std::exp(std::clamp(s_log, -10.0f, 1.0f)) * objs.scale_mul[oid]);
        }
    }

    if (collar_pts.size() < 12u) {
        res["ok"] = false;
        res["error"] = "Insufficient collar surface points around hole (need >= 12)";
        res["collar_count"] = int32_t(collar_pts.size());
        return res;
    }

    SupportPlaneFit pf = fit_support_plane_ransac(collar_pts, p_cam_xform.origin);
    if (!pf.ok) {
        res["ok"] = false; res["error"] = "RANSAC plane fit failed"; return res;
    }

    std::sort(collar_scales.begin(), collar_scales.end());
    float med_scale = collar_scales.empty() ? 0.015f : collar_scales[collar_scales.size() / 2u];

    // Exact V1.9 plane-inpaint.js:318-341 ray-plane intersection of the 4 hole box corners!
    const Vector2 corners01[4] = {
        Vector2(x0n, y0n), Vector2(x1n, y0n), Vector2(x1n, y1n), Vector2(x0n, y1n)
    };
    float u_min = 1e30f, u_max = -1e30f, v_min = 1e30f, v_max = -1e30f;
    PackedVector2Array quad_uv;
    PackedVector3Array quad_world;
    std::vector<Vector2> quad_uv_vec;
    for (int k = 0; k < 4; ++k) {
        Vector3 hit;
        if (!unproject_screen01_to_plane(corners01[k].x, corners01[k].y, p_cam_xform, p_cam_proj, pf.origin, pf.normal, hit)) {
            continue;
        }
        Vector3 rel = hit - pf.origin;
        float u = rel.dot(pf.tangent_u);
        float v = rel.dot(pf.tangent_v);
        quad_uv.push_back(Vector2(u, v));
        quad_uv_vec.push_back(Vector2(u, v));
        quad_world.push_back(hit);
        u_min = std::min(u_min, u); u_max = std::max(u_max, u);
        v_min = std::min(v_min, v); v_max = std::max(v_max, v);
    }

    if (quad_uv.size() < 3 || (u_max - u_min) < 1e-4f || (v_max - v_min) < 1e-4f) {
        res["ok"] = false; res["error"] = "Camera ray nearly parallel to fitted support plane"; return res;
    }

    const float hole_w = u_max - u_min;
    const float hole_h = v_max - v_min;
    const float spacing = std::max(med_scale * 1.15f, std::max(hole_w, hole_h) / 72.0f);
    const int32_t cells_u = std::clamp(int32_t(std::lround(hole_w / std::max(1e-4f, spacing))), 14, 84);
    const int32_t cells_v = std::clamp(int32_t(std::lround(hole_h / std::max(1e-4f, spacing))), 14, 84);

    // Build exact L2 LaMa 512x512 top-down orthographic camera framing 2.35x hole span (V1.9 plane-inpaint.js:398-442)
    const float u_mid = 0.5f * (u_min + u_max);
    const float v_mid = 0.5f * (v_min + v_max);
    const Vector3 hole_center = pf.origin + pf.tangent_u * u_mid + pf.tangent_v * v_mid;
    const float span = std::max(hole_w, hole_h) * 2.35f;
    const float half_span = span * 0.5f;
    const float cam_dist = std::max(span * 1.6f, 0.8f);

    Basis ortho_basis;
    ortho_basis.set_column(0, pf.tangent_u);
    ortho_basis.set_column(1, pf.tangent_v);
    ortho_basis.set_column(2, pf.normal); // Camera looks down -Z = -normal!
    Transform3D ortho_xform(ortho_basis, hole_center + pf.normal * cam_dist);
    Projection ortho_proj = Projection::create_orthogonal(-half_span, half_span, -half_span, half_span, 0.01f, cam_dist * 4.0f);

    // Construct exact 512x512 binary mask matching projected convex quad_uv (dilated 2px for clean LaMa seams)
    constexpr int S = 512;
    PackedByteArray mask512;
    mask512.resize(static_cast<int64_t>(S * S));
    uint8_t *mp = mask512.ptrw();
    std::memset(mp, 0, static_cast<size_t>(S * S));
    for (int py = 0; py < S; ++py) {
        float v = v_mid + (0.5f - (float(py) + 0.5f) / float(S)) * span;
        for (int px = 0; px < S; ++px) {
            float u = u_mid + ((float(px) + 0.5f) / float(S) - 0.5f) * span;
            if (is_inside_quad_uv(u, v, quad_uv_vec)) {
                mp[size_t(py) * size_t(S) + size_t(px)] = 255u;
            }
        }
    }
    Ref<Image> lama_mask = Image::create_from_data(S, S, false, Image::FORMAT_L8, mask512);

    res["ok"] = true;
    res["origin"] = pf.origin;
    res["normal"] = pf.normal;
    res["tangent_u"] = pf.tangent_u;
    res["tangent_v"] = pf.tangent_v;
    res["quat"] = pf.quat;
    res["inlier_ratio"] = pf.inlier_ratio;
    res["collar_count"] = int32_t(collar_pts.size());
    res["collar_points"] = collar_pts_out;
    res["collar_colors"] = collar_cols_out;
    res["med_scale"] = med_scale;
    res["u_min"] = u_min;
    res["u_max"] = u_max;
    res["v_min"] = v_min;
    res["v_max"] = v_max;
    res["u_mid"] = u_mid;
    res["v_mid"] = v_mid;
    res["hole_w"] = hole_w;
    res["hole_h"] = hole_h;
    res["cells_u"] = cells_u;
    res["cells_v"] = cells_v;
    res["quad_uv"] = quad_uv;
    res["quad_world"] = quad_world;
    res["hole_center"] = hole_center;
    res["ortho_span"] = span;
    res["ortho_xform"] = ortho_xform;
    res["ortho_proj"] = ortho_proj;
    res["lama_mask"] = lama_mask;
    return res;
}

Dictionary SplatAlgorithms::generate_plane_inpaint_v2(
    const Ref<SplatEditSession> &p_session,
    const Dictionary &p_fit_dict,
    int32_t p_level,
    const Color &p_solid_color,
    const Ref<Image> &p_lama_rgb,
    float p_edge_feather,
    const String &p_object_name) {

    Dictionary res;
    if (!bool(p_fit_dict.get("ok", false))) {
        res["ok"] = false; res["error"] = "Invalid plane fit data"; return res;
    }

    const Vector3 origin = p_fit_dict["origin"];
    const Vector3 normal = p_fit_dict["normal"];
    const Vector3 tan_u = p_fit_dict["tangent_u"];
    const Vector3 tan_v = p_fit_dict["tangent_v"];
    const Quaternion quat = p_fit_dict["quat"];
    const float u_min = float(p_fit_dict["u_min"]);
    const float u_max = float(p_fit_dict["u_max"]);
    const float v_min = float(p_fit_dict["v_min"]);
    const float v_max = float(p_fit_dict["v_max"]);
    const float u_mid = float(p_fit_dict["u_mid"]);
    const float v_mid = float(p_fit_dict["v_mid"]);
    const float hole_w = std::max(1e-4f, u_max - u_min);
    const float hole_h = std::max(1e-4f, v_max - v_min);
    const float ortho_span = float(p_fit_dict.get("ortho_span", std::max(hole_w, hole_h) * 2.35f));
    const int32_t cells_u = std::clamp(int32_t(p_fit_dict["cells_u"]), 14, 84);
    const int32_t cells_v = std::clamp(int32_t(p_fit_dict["cells_v"]), 14, 84);
    const float step_u = hole_w / float(cells_u);
    const float step_v = hole_h / float(cells_v);

    PackedVector2Array quad_uv_pa = p_fit_dict.get("quad_uv", PackedVector2Array());
    std::vector<Vector2> quad_uv(static_cast<size_t>(quad_uv_pa.size()));
    for (int64_t i = 0; i < quad_uv_pa.size(); ++i) quad_uv[static_cast<size_t>(i)] = quad_uv_pa[i];

    // Prepare patch color grid [cells_u * cells_v * 3] in [0..255]
    std::vector<float> patch_rgb(static_cast<size_t>(cells_u) * static_cast<size_t>(cells_v) * 3u, 180.0f);
    int32_t effective_level = p_level;

    if (p_level == 0) {
        const float sr = std::clamp(p_solid_color.r * 255.0f, 0.0f, 255.0f);
        const float sg = std::clamp(p_solid_color.g * 255.0f, 0.0f, 255.0f);
        const float sb = std::clamp(p_solid_color.b * 255.0f, 0.0f, 255.0f);
        for (size_t i = 0; i < static_cast<size_t>(cells_u * cells_v); ++i) {
            patch_rgb[i * 3u + 0] = sr;
            patch_rgb[i * 3u + 1] = sg;
            patch_rgb[i * 3u + 2] = sb;
        }
    } else if (p_level == 2 && p_lama_rgb.is_valid() && !p_lama_rgb->is_empty()) {
        // Exact V1.9 plane-inpaint.js:448-461 analytical planar reprojection (0 depth drift!)
        Ref<Image> img = p_lama_rgb;
        const int S_w = img->get_width();
        const int S_h = img->get_height();
        for (int iv = 0; iv < cells_v; ++iv) {
            float v = v_min + (float(iv) + 0.5f) * step_v;
            int py = std::clamp(int(std::floor((0.5f - (v - v_mid) / ortho_span) * float(S_h))), 0, S_h - 1);
            for (int iu = 0; iu < cells_u; ++iu) {
                float u = u_min + (float(iu) + 0.5f) * step_u;
                int px = std::clamp(int(std::floor(((u - u_mid) / ortho_span + 0.5f) * float(S_w))), 0, S_w - 1);
                Color c = img->get_pixel(px, py);
                size_t d3 = static_cast<size_t>(iv * cells_u + iu) * 3u;
                patch_rgb[d3 + 0] = c.r * 255.0f;
                patch_rgb[d3 + 1] = c.g * 255.0f;
                patch_rgb[d3 + 2] = c.b * 255.0f;
            }
        }
    } else {
        // L1 Harmonic Diffusion + PatchMatch grain transfer (also safe fallback if L2 image missing)
        effective_level = 1;
        const int pad = 6;
        const int gw = cells_u + pad * 2;
        const int gh = cells_v + pad * 2;
        std::vector<float> rgb_known(static_cast<size_t>(gw * gh) * 3u, 0.0f);
        std::vector<float> w_grid(static_cast<size_t>(gw * gh), 0.0f);
        std::vector<uint8_t> known(static_cast<size_t>(gw * gh), 0u);
        const float u_orig = u_min - float(pad) * step_u;
        const float v_orig = v_min - float(pad) * step_v;

        PackedVector3Array c_pts = p_fit_dict.get("collar_points", PackedVector3Array());
        PackedColorArray c_cols = p_fit_dict.get("collar_colors", PackedColorArray());
        const int64_t cn = std::min(c_pts.size(), c_cols.size());
        for (int64_t k = 0; k < cn; ++k) {
            Vector3 rel = c_pts[k] - origin;
            int gx = int(std::floor((rel.dot(tan_u) - u_orig) / step_u));
            int gy = int(std::floor((rel.dot(tan_v) - v_orig) / step_v));
            if (gx < 0 || gx >= gw || gy < 0 || gy >= gh) continue;
            if (gx >= pad && gx < pad + cells_u && gy >= pad && gy < pad + cells_v) continue;
            size_t idx = static_cast<size_t>(gy * gw + gx);
            rgb_known[idx * 3u + 0] += c_cols[k].r * 255.0f;
            rgb_known[idx * 3u + 1] += c_cols[k].g * 255.0f;
            rgb_known[idx * 3u + 2] += c_cols[k].b * 255.0f;
            w_grid[idx] += 1.0f;
            known[idx] = 1u;
        }
        for (size_t i = 0; i < w_grid.size(); ++i) {
            if (w_grid[i] > 0.0f) {
                rgb_known[i * 3u + 0] /= w_grid[i];
                rgb_known[i * 3u + 1] /= w_grid[i];
                rgb_known[i * 3u + 2] /= w_grid[i];
            }
        }
        std::vector<float> filled;
        fill_grid_l1_inplace(filled, rgb_known, known, gw, gh);
        for (int iv = 0; iv < cells_v; ++iv) {
            for (int iu = 0; iu < cells_u; ++iu) {
                size_t s3 = static_cast<size_t>((iv + pad) * gw + (iu + pad)) * 3u;
                size_t d3 = static_cast<size_t>(iv * cells_u + iu) * 3u;
                patch_rgb[d3 + 0] = filled[s3 + 0];
                patch_rgb[d3 + 1] = filled[s3 + 1];
                patch_rgb[d3 + 2] = filled[s3 + 2];
            }
        }
    }

    // Emit flat plane-aligned anisotropic 3D Gaussians strictly inside quad_uv!
    const Vector3 log_scale(
        std::log(std::max(1e-4f, step_u * 0.78f)),
        std::log(std::max(1e-4f, step_v * 0.78f)),
        std::log(std::max(1e-5f, std::min(step_u, step_v) * 0.055f)));
    const float feather = std::clamp(p_edge_feather, 0.05f, 0.45f);

    PackedVector3Array out_pos;
    PackedColorArray out_col;
    PackedVector3Array out_sc;
    PackedFloat32Array out_q;
    for (int iv = 0; iv < cells_v; ++iv) {
        float fv = (float(iv) + 0.5f) / float(cells_v);
        float v = v_min + fv * hole_h;
        float ev = std::min(fv, 1.0f - fv) / feather;
        for (int iu = 0; iu < cells_u; ++iu) {
            float fu = (float(iu) + 0.5f) / float(cells_u);
            float u = u_min + fu * hole_w;
            if (!is_inside_quad_uv(u, v, quad_uv)) continue;
            float eu = std::min(fu, 1.0f - fu) / feather;
            float edge_alpha = std::clamp(std::min(eu, ev), 0.42f, 1.0f) * (244.0f / 255.0f);
            size_t c3 = static_cast<size_t>(iv * cells_u + iu) * 3u;
            Color c(
                std::clamp(patch_rgb[c3 + 0] / 255.0f, 0.0f, 1.0f),
                std::clamp(patch_rgb[c3 + 1] / 255.0f, 0.0f, 1.0f),
                std::clamp(patch_rgb[c3 + 2] / 255.0f, 0.0f, 1.0f),
                edge_alpha);
            out_pos.push_back(origin + tan_u * u + tan_v * v);
            out_col.push_back(c);
            out_sc.push_back(log_scale);
            out_q.push_back(quat.x); out_q.push_back(quat.y); out_q.push_back(quat.z); out_q.push_back(quat.w);
        }
    }

    if (out_pos.is_empty()) {
        res["ok"] = false; res["error"] = "Projected quad produced 0 valid patch cells"; return res;
    }

    String lbl = String("Plane Inpaint L") + String::num_int64(effective_level);
    int32_t added = 0;
    int32_t obj_id = 0;
    if (p_session.is_valid()) {
        added = p_session->append_inpaint_splats(out_pos, out_col, out_sc, out_q, lbl, p_object_name);
        obj_id = p_session->get_last_created_object_id();
    }
    res["ok"] = true;
    res["mode"] = effective_level;
    res["added_count"] = added;
    res["object_id"] = obj_id;
    res["plane_normal"] = normal;
    res["plane_origin"] = origin;
    return res;
}

// ============================================================================
// Exact 1:1 V1.9 Semantic 2D/3D Segmentation Engine (semantic-engine.js + occlusion-worker.js)
// ============================================================================

Dictionary SplatAlgorithms::classify_semantic_dimension(
    const Ref<SplatEditSession> &p_session,
    const Transform3D &p_cam_xform,
    const Ref<Image> &p_mask_img,
    const PackedByteArray &p_pick_ids,
    int32_t p_pick_w,
    int32_t p_pick_h) {

    Dictionary res;
    res["mode"] = "3d";
    res["reason"] = "default_3d";
    res["metrics"] = Dictionary();
    if (p_session.is_null() || !p_session->has_asset() || p_pick_w <= 0 || p_pick_h <= 0) return res;

    std::vector<uint8_t> mask;
    if (!extract_mask_l8_at_size(p_mask_img, p_pick_w, p_pick_h, mask)) return res;
    const size_t pick_cnt = static_cast<size_t>(p_pick_w) * static_cast<size_t>(p_pick_h);
    if (static_cast<size_t>(p_pick_ids.size()) < pick_cnt * 4u) return res;

    auto asset = p_session->asset_ptr();
    const auto &state = p_session->state_vec();
    const uint32_t n = asset->point_count;
    const uint32_t *pick_ptr = reinterpret_cast<const uint32_t *>(p_pick_ids.ptr());

    ObjFastTable objs;
    objs.fill(p_session);

    const Vector3 cam_pos = p_cam_xform.origin;
    const Vector3 cam_fwd = -p_cam_xform.basis.get_column(2).normalized();

    int x_min = p_pick_w, x_max = 0, y_min = p_pick_h, y_max = 0;
    int mask_pix_cnt = 0;
    for (int y = 0; y < p_pick_h; ++y) {
        size_t row = static_cast<size_t>(y) * static_cast<size_t>(p_pick_w);
        for (int x = 0; x < p_pick_w; ++x) {
            if (mask[row + size_t(x)]) {
                mask_pix_cnt++;
                if (x < x_min) x_min = x;
                if (x > x_max) x_max = x;
                if (y < y_min) y_min = y;
                if (y > y_max) y_max = y;
            }
        }
    }
    if (mask_pix_cnt < 16) {
        res["reason"] = "few_pixels";
        return res;
    }

    const int ring_pad = std::clamp(int(std::lround(double(std::max(x_max - x_min, y_max - y_min)) * 0.16)), 6, 24);
    const int stride = std::max(1, int(std::floor(std::sqrt(double(mask_pix_cnt) / 1600.0))));

    auto get_depth_at = [&](int x, int y, uint32_t &out_idx, Vector3 &out_pos, float &out_depth) -> bool {
        if (x < 0 || x >= p_pick_w || y < 0 || y >= p_pick_h) return false;
        uint32_t id1 = pick_ptr[static_cast<size_t>(y) * static_cast<size_t>(p_pick_w) + static_cast<size_t>(x)];
        if (id1 == 0u || id1 - 1u >= n) return false;
        uint32_t idx = id1 - 1u;
        uint32_t st = state[idx];
        if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN)) return false;
        uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
        if (!objs.vis[oid]) return false;
        out_idx = idx;
        out_pos = transform_src_pt(asset->geom[idx], objs.mats[oid], !objs.non_id[oid]);
        out_depth = (out_pos - cam_pos).dot(cam_fwd);
        return true;
    };

    std::vector<Vector3> in_pts, ring_pts;
    std::unordered_set<uint32_t> seen_in, seen_ring;
    in_pts.reserve(1800);
    ring_pts.reserve(1800);
    int border_total = 0, border_void_hits = 0;
    int border_tested = 0, border_jump_hits = 0;
    int ring_quad_cnt[4] = {0, 0, 0, 0}; // 0=left, 1=right, 2=top, 3=bottom around mask center
    const float mask_cx = 0.5f * float(x_min + x_max);
    const float mask_cy = 0.5f * float(y_min + y_max);
    std::vector<float> in_depths;
    in_depths.reserve(1800);
    const int d_step = std::max(3, int(std::lround(double(ring_pad) * 0.4)));
    const int dirs[4][2] = {{d_step, 0}, {-d_step, 0}, {0, d_step}, {0, -d_step}};

    for (int y = std::max(0, y_min - ring_pad); y <= std::min(p_pick_h - 1, y_max + ring_pad); y += stride) {
        for (int x = std::max(0, x_min - ring_pad); x <= std::min(p_pick_w - 1, x_max + ring_pad); x += stride) {
            bool inside = mask[static_cast<size_t>(y) * static_cast<size_t>(p_pick_w) + static_cast<size_t>(x)] != 0u;
            uint32_t s_idx = 0; Vector3 s_pos; float s_depth = 0.0f;
            if (!get_depth_at(x, y, s_idx, s_pos, s_depth)) continue;
            if (inside) {
                if (in_pts.size() < 1800u && seen_in.insert(s_idx).second) {
                    in_pts.push_back(s_pos);
                    if (s_depth > 0.0f) in_depths.push_back(s_depth);
                }
                for (int d = 0; d < 4; ++d) {
                    int nx = x + dirs[d][0], ny = y + dirs[d][1];
                    if (nx < 0 || nx >= p_pick_w || ny < 0 || ny >= p_pick_h) continue;
                    if (mask[static_cast<size_t>(ny) * static_cast<size_t>(p_pick_w) + static_cast<size_t>(nx)] == 0u) {
                        border_total++;
                        uint32_t o_idx = 0; Vector3 o_pos; float o_depth = 0.0f;
                        if (get_depth_at(nx, ny, o_idx, o_pos, o_depth)) {
                            border_tested++;
                            float rel_jump = std::fabs(o_depth - s_depth) / std::max(0.25f, s_depth);
                            if (rel_jump > 0.045f) border_jump_hits++;
                        } else {
                            // Outside neighbor is empty sky / free space -> protruding 3D silhouette, NOT a flush wall decal!
                            border_void_hits++;
                        }
                        break;
                    }
                }
            } else {
                if (ring_pts.size() < 1800u && seen_ring.insert(s_idx).second) {
                    ring_pts.push_back(s_pos);
                    float dx = float(x) - mask_cx;
                    float dy = float(y) - mask_cy;
                    if (std::fabs(dx) >= std::fabs(dy)) ring_quad_cnt[dx < 0.0f ? 0 : 1]++;
                    else ring_quad_cnt[dy < 0.0f ? 2 : 3]++;
                }
            }
        }
    }

    if (in_pts.size() < 24u || ring_pts.size() < 24u) {
        res["reason"] = "few_ring_3d";
        return res;
    }

    // 1. PCA flatness of inside points
    Vector3 in_mean(0, 0, 0);
    for (const Vector3 &p : in_pts) in_mean += p;
    in_mean /= float(in_pts.size());
    double icov[6] = {};
    float obj_rad_sq = 0.0f;
    for (const Vector3 &p : in_pts) {
        Vector3 d = p - in_mean;
        icov[0] += d.x * d.x; icov[1] += d.x * d.y; icov[2] += d.x * d.z;
        icov[3] += d.y * d.y; icov[4] += d.y * d.z; icov[5] += d.z * d.z;
        obj_rad_sq = std::max(obj_rad_sq, d.length_squared());
    }
    for (int k = 0; k < 6; ++k) icov[k] /= double(in_pts.size());
    const float obj_rad = std::max(0.02f, std::sqrt(obj_rad_sq));
    double in_ev[3]; Vector3 in_vec[3];
    jacobi_eigen_3x3(icov, in_ev, in_vec); // sorted ascending: [0]=smallest(normal), [1]=mid, [2]=largest
    const double in_planarity = std::max(0.0, in_ev[0]) / std::max(in_ev[1], 1e-8);

    // 2. Plane fit on surrounding ring points
    Vector3 r_mean(0, 0, 0);
    for (const Vector3 &p : ring_pts) r_mean += p;
    r_mean /= float(ring_pts.size());
    double rcov[6] = {};
    for (const Vector3 &p : ring_pts) {
        Vector3 d = p - r_mean;
        rcov[0] += d.x * d.x; rcov[1] += d.x * d.y; rcov[2] += d.x * d.z;
        rcov[3] += d.y * d.y; rcov[4] += d.y * d.z; rcov[5] += d.z * d.z;
    }
    for (int k = 0; k < 6; ++k) rcov[k] /= double(ring_pts.size());
    double r_ev[3]; Vector3 r_vec[3];
    jacobi_eigen_3x3(rcov, r_ev, r_vec);
    const Vector3 ring_normal = r_vec[0];
    const double ring_planarity = std::max(0.0, r_ev[0]) / std::max(r_ev[1], 1e-8);

    // 3. Behind-surface volumetric thickness probe (detects thick 3D roofs/boxes whose front slope looks flat from 1 view!)
    float behind_thickness_ratio = 0.0f;
    if (!in_depths.empty()) {
        std::sort(in_depths.begin(), in_depths.end());
        const float d_front = in_depths[size_t(double(in_depths.size()) * 0.25)];
        const float probe_r2 = (obj_rad * 1.12f) * (obj_rad * 1.12f);
        const float d_min_b = d_front + obj_rad * 0.14f;
        const float d_max_b = d_front + obj_rad * 1.65f;
        const uint32_t probe_step = std::max<uint32_t>(1u, n / 120000u);
        std::vector<float> behind_offs;
        behind_offs.reserve(512);
        for (uint32_t i = 0; i < n; i += probe_step) {
            uint32_t st = state[i];
            if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN)) continue;
            uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
            if (!objs.vis[oid]) continue;
            Vector3 wp = transform_src_pt(asset->geom[i], objs.mats[oid], !objs.non_id[oid]);
            if ((wp - in_mean).length_squared() > probe_r2) continue;
            float dp = (wp - cam_pos).dot(cam_fwd);
            if (dp < d_min_b || dp > d_max_b) continue;
            float off = std::fabs((wp - in_mean).dot(in_vec[0]));
            behind_offs.push_back(off);
            if (behind_offs.size() >= 1024u) break;
        }
        if (behind_offs.size() >= 16u) {
            std::sort(behind_offs.begin(), behind_offs.end());
            behind_thickness_ratio = behind_offs[size_t(double(behind_offs.size()) * 0.80)] / obj_rad;
        }
    }

    // 4. Protrusion, sky-void silhouette, raw depth cliff & plane-relative border discontinuity
    std::vector<float> dists(in_pts.size());
    int border_plane_jump = 0;
    const float plane_step_thresh = std::max(0.015f, obj_rad * 0.08f);
    for (size_t i = 0; i < in_pts.size(); ++i) {
        float d = std::fabs((in_pts[i] - r_mean).dot(ring_normal));
        dists[i] = d;
        if (d > plane_step_thresh) border_plane_jump++;
    }
    std::sort(dists.begin(), dists.end());
    const float p50_protrusion = dists[dists.size() / 2u] / obj_rad;
    const float p90_protrusion = dists[std::min(dists.size() - 1u, size_t(double(dists.size()) * 0.9))] / obj_rad;
    const float normal_dot = std::fabs(in_vec[0].dot(ring_normal));
    const float border_plane_jump_ratio = float(border_plane_jump) / float(std::max<size_t>(1u, in_pts.size()));
    const float raw_depth_jump_ratio = (border_tested > 0) ? (float(border_jump_hits) / float(border_tested)) : 0.0f;
    const float border_void_ratio = (border_total > 0) ? (float(border_void_hits) / float(border_total)) : 0.0f;
    const float border_discontinuity_ratio = (border_total > 0) ? (float(border_void_hits + border_jump_hits) / float(border_total)) : 0.0f;
    int covered_quads = 0;
    for (int q = 0; q < 4; ++q) {
        if (ring_quad_cnt[q] >= 4) covered_quads++;
    }

    // Upgraded Strict 3D-Prior Classifier:
    // Only classifies as 2D when flush-embedded inside a surrounding coplanar host plane on >=3 sides,
    // with ZERO sky-void silhouette, ZERO sharp depth cliff, and ZERO volumetric thickness behind the front skin!
    const bool is_flat_coplanar_2d =
        covered_quads >= 3 &&
        border_void_ratio < 0.10f &&
        raw_depth_jump_ratio < 0.16f &&
        border_discontinuity_ratio < 0.16f &&
        in_planarity < 0.032 &&
        ring_planarity < 0.068 &&
        normal_dot > 0.94f &&
        p50_protrusion < 0.038f &&
        p90_protrusion < 0.080f &&
        border_plane_jump_ratio < 0.12f &&
        behind_thickness_ratio < 0.16f;

    Dictionary metrics;
    metrics["in_planarity"] = in_planarity;
    metrics["ring_planarity"] = ring_planarity;
    metrics["normal_dot"] = normal_dot;
    metrics["p50_protrusion"] = p50_protrusion;
    metrics["p90_protrusion"] = p90_protrusion;
    metrics["border_plane_jump_ratio"] = border_plane_jump_ratio;
    metrics["raw_depth_jump_ratio"] = raw_depth_jump_ratio;
    metrics["border_void_ratio"] = border_void_ratio;
    metrics["border_discontinuity_ratio"] = border_discontinuity_ratio;
    metrics["covered_quads"] = covered_quads;
    metrics["behind_thickness_ratio"] = behind_thickness_ratio;

    res["mode"] = is_flat_coplanar_2d ? "2d" : "3d";
    res["reason"] = is_flat_coplanar_2d ? "coplanar_2d" : (border_void_ratio >= 0.10f ? "silhouette_void_3d" : (raw_depth_jump_ratio >= 0.16f ? "depth_cliff_3d" : (behind_thickness_ratio >= 0.16f ? "thick_volume_3d" : "volumetric_3d")));
    res["metrics"] = metrics;
    return res;
}

PackedInt32Array SplatAlgorithms::resolve_semantic_2d_selection(
    const Ref<SplatEditSession> &p_session,
    const Transform3D &p_cam_xform,
    const Projection &p_cam_proj,
    const Ref<Image> &p_mask_img,
    const PackedByteArray &p_pick_ids,
    int32_t p_pick_w,
    int32_t p_pick_h,
    int32_t p_depth_mode,
    float p_through_depth_m,
    bool p_infinite_depth,
    const Dictionary &p_csg_dict) {

    PackedInt32Array out;
    if (p_session.is_null() || !p_session->has_asset() || p_pick_w <= 0 || p_pick_h <= 0) return out;

    std::vector<uint8_t> mask;
    if (!extract_mask_l8_at_size(p_mask_img, p_pick_w, p_pick_h, mask)) return out;
    const size_t pick_cnt = static_cast<size_t>(p_pick_w) * static_cast<size_t>(p_pick_h);
    if (static_cast<size_t>(p_pick_ids.size()) < pick_cnt * 4u) return out;

    auto asset = p_session->asset_ptr();
    const auto &state = p_session->state_vec();
    const uint32_t n = asset->point_count;
    const uint32_t *pick_ptr = reinterpret_cast<const uint32_t *>(p_pick_ids.ptr());

    ObjFastTable objs;
    objs.fill(p_session);
    CsgScopeEval csg;
    csg.init(p_csg_dict);

    const Vector3 cam_pos = p_cam_xform.origin;
    const Vector3 cam_fwd = -p_cam_xform.basis.get_column(2).normalized();
    const bool is_ortho = p_cam_proj.is_orthogonal();
    float vp_m[16];
    float y_sign = 1.0f;
    write_xf_proj_vp(p_cam_xform, p_cam_proj, vp_m, y_sign);

    std::vector<uint8_t> hit_mask(static_cast<size_t>(n), 0u);
    std::vector<float> front_depths;
    front_depths.reserve(4096);

    // 1. Collect visible surface hits & estimate front surface depth d0 (V1.9 semantic-engine.js:497-513)
    for (int y = 0; y < p_pick_h; ++y) {
        const size_t row = static_cast<size_t>(y) * static_cast<size_t>(p_pick_w);
        for (int x = 0; x < p_pick_w; ++x) {
            if (!mask[row + size_t(x)]) continue;
            uint32_t id1 = pick_ptr[row + size_t(x)];
            if (id1 == 0u || id1 - 1u >= n) continue;
            uint32_t idx = id1 - 1u;
            uint32_t st = state[idx];
            if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN | splat::FLAG_LOCKED)) continue;
            uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
            if (!objs.vis[oid]) continue;
            Vector3 wp = transform_src_pt(asset->geom[idx], objs.mats[oid], !objs.non_id[oid]);
            if (!csg.allows(wp)) continue;
            hit_mask[idx] = 1u;
            if (front_depths.size() < 4096u) {
                float d = (wp - cam_pos).dot(cam_fwd);
                if (d > 0.0f) front_depths.push_back(d);
            }
        }
    }

    // 2. Determine depth range [d_min, d_max]
    float d_min = 0.001f;
    float d_max = 1e30f;
    bool run_proj = true;
    if (p_depth_mode == 0) {
        // Surface mode with tiny multi-layer skin pad (V1.9 semantic-engine.js:515-524)
        if (!front_depths.empty()) {
            std::sort(front_depths.begin(), front_depths.end());
            float d_front = front_depths[size_t(double(front_depths.size()) * 0.12)];
            float d_rear  = front_depths[std::min(front_depths.size() - 1u, size_t(double(front_depths.size()) * 0.92))];
            float skin_pad = std::max(0.02f, (d_rear - d_front) * 0.15f + 0.015f);
            d_min = d_front - skin_pad;
            d_max = d_rear + skin_pad;
        } else {
            run_proj = false;
        }
    } else if (!p_infinite_depth) {
        // Through finite depth from visible front surface d0 (V1.9 semantic-engine.js:530-535)
        std::sort(front_depths.begin(), front_depths.end());
        float d0 = front_depths.empty() ? 0.001f : front_depths[size_t(double(front_depths.size()) * 0.10)];
        d_min = std::max(0.001f, d0 - 0.03f);
        d_max = d0 + std::max(0.02f, p_through_depth_m);
    }

    if (run_proj) {
        for (uint32_t i = 0; i < n; ++i) {
            if (hit_mask[i]) continue;
            uint32_t st = state[i];
            if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN | splat::FLAG_LOCKED)) continue;
            uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
            if (!objs.vis[oid]) continue;
            Vector3 wp = transform_src_pt(asset->geom[i], objs.mats[oid], !objs.non_id[oid]);
            float depth = (wp - cam_pos).dot(cam_fwd);
            if (depth < d_min || depth > d_max) continue;
            float cw = vp_m[3] * wp.x + vp_m[7] * wp.y + vp_m[11] * wp.z + vp_m[15];
            if (!is_ortho && cw <= 1e-5f) continue;
            float invw = is_ortho ? 1.0f : (1.0f / cw);
            float nx = ((vp_m[0] * wp.x + vp_m[4] * wp.y + vp_m[8] * wp.z + vp_m[12]) * invw + 1.0f) * 0.5f;
            float ny = (1.0f - (vp_m[1] * wp.x + vp_m[5] * wp.y + vp_m[9] * wp.z + vp_m[13]) * invw * y_sign) * 0.5f;
            if (nx < 0.0f || nx >= 1.0f || ny < 0.0f || ny >= 1.0f) continue;
            int mx = int(std::floor(nx * float(p_pick_w)));
            int my = int(std::floor(ny * float(p_pick_h)));
            if (mask[static_cast<size_t>(my) * static_cast<size_t>(p_pick_w) + static_cast<size_t>(mx)]) {
                if (!csg.allows(wp)) continue;
                hit_mask[i] = 1u;
            }
        }
    }

    size_t cnt = 0;
    for (uint32_t i = 0; i < n; ++i) if (hit_mask[i]) cnt++;
    out.resize(static_cast<int64_t>(cnt));
    int32_t *op = out.ptrw();
    int64_t w = 0;
    for (uint32_t i = 0; i < n; ++i) if (hit_mask[i]) op[w++] = int32_t(i);
    return out;
}

namespace {

struct NominalSlot {
    float yaw_deg;
    float elev_deg;
    float dist_mul;
    bool abs_elev = false;
    bool is_underside = false;
};

std::vector<NominalSlot> build_nominal_3d_slots(int32_t total_views, bool is_floating, bool has_overhang) {
    if (is_floating) {
        // True Spherical Orbit Rig: equatorial 360° + upper dome + dedicated LOWER-HEMISPHERE underside views (-34°..-48°)!
        if (total_views <= 4) {
            return {
                {-68,   6, 1.05f, true, false},
                { 68,   6, 1.05f, true, false},
                {180,  10, 1.08f, true, false},
                {  0,  42, 1.10f, true, false},
                {180, -38, 1.10f, true, true},
            };
        }
        if (total_views <= 6) {
            return {
                { -58,   4, 1.04f, true, false},
                {  58,   4, 1.04f, true, false},
                {-128,   6, 1.06f, true, false},
                { 128,   6, 1.06f, true, false},
                {   0,  44, 1.10f, true, false},
                { -45, -36, 1.10f, true, true},
                { 135, -42, 1.10f, true, true},
            };
        }
        if (total_views <= 8) {
            return {
                { -55,   2, 1.04f, true, false},
                {  55,   2, 1.04f, true, false},
                {-115,   4, 1.06f, true, false},
                { 115,   4, 1.06f, true, false},
                { 180,   6, 1.08f, true, false},
                { -30,  44, 1.10f, true, false},
                { 150,  44, 1.10f, true, false},
                {  20, -38, 1.10f, true, true},
                {-155, -44, 1.10f, true, true},
            };
        }
        return {
            { -50,   0, 1.04f, true, false}, {  50,   0, 1.04f, true, false},
            {-105,   4, 1.05f, true, false}, { 105,   4, 1.05f, true, false},
            {-155,   4, 1.07f, true, false}, { 155,   4, 1.07f, true, false},
            {   0,  44, 1.10f, true, false}, {-120,  44, 1.10f, true, false}, {120,  44, 1.10f, true, false},
            {  60, -38, 1.10f, true, true},  { -60, -38, 1.10f, true, true},  {180, -46, 1.12f, true, true},
        };
    }

    std::vector<NominalSlot> slots;
    if (total_views <= 4) {
        slots = {{-60, 0, 1.04f, false, false}, {60, 0, 1.04f, false, false}, {0, 35, 1.08f, false, false}};
    } else if (total_views <= 6) {
        slots = {{-55, 0, 1.04f, false, false}, {55, 0, 1.04f, false, false}, {-125, 4, 1.06f, false, false}, {125, 4, 1.06f, false, false}, {0, 35, 1.08f, false, false}};
    } else if (total_views <= 8) {
        slots = {{-50, 0, 1.04f, false, false}, {50, 0, 1.04f, false, false}, {-105, 4, 1.06f, false, false}, {105, 4, 1.06f, false, false}, {180, 6, 1.08f, false, false}, {-35, 36, 1.08f, false, false}, {145, -18, 1.08f, true, true}};
    } else {
        slots = {
            {-45, 0, 1.04f, false, false}, {45, 0, 1.04f, false, false}, {-90, 3, 1.05f, false, false}, {90, 3, 1.05f, false, false},
            {-135, 5, 1.06f, false, false}, {135, 5, 1.06f, false, false}, {180, 6, 1.08f, false, false},
            {0, 35, 1.08f, false, false}, {-120, 35, 1.08f, false, false}, {120, -22, 1.08f, true, true}, {180, 52, 1.12f, false, false}
        };
    }
    if (has_overhang && total_views <= 6) {
        // Add 1 dedicated upward-looking underside/eaves camera for overhanging roofs & brackets!
        slots.push_back({180, -24, 1.08f, true, true});
    }
    return slots;
}

Vector3 make_orbit_pose_pos(const Vector3 &base_offset, const Vector3 &anchor_pos, float yaw_deg, float elev_deg, float dist_mul, bool abs_elev = false) {
    float dist = std::max(0.12f, base_offset.length() * dist_mul);
    float base_horiz = std::hypot(base_offset.x, base_offset.z);
    float base_azim = std::atan2(base_offset.x, base_offset.z);
    float base_elev = std::atan2(base_offset.y, std::max(1e-5f, base_horiz));
    float azim = base_azim + yaw_deg * float(kPi / 180.0);
    float raw_elev = abs_elev ? (elev_deg * float(kPi / 180.0)) : (base_elev + elev_deg * float(kPi / 180.0));
    float elev = std::clamp(raw_elev, -1.25f, 1.42f);
    float cos_e = std::cos(elev);
    return Vector3(
        anchor_pos.x + dist * cos_e * std::sin(azim),
        anchor_pos.y + dist * std::sin(elev),
        anchor_pos.z + dist * cos_e * std::cos(azim));
}

struct OccEvalResult {
    bool accepted = false;
    float visible_ratio = 0.0f;
    float occluded_ratio = 1.0f;
    float clearance = 0.0f;
    Vector4 projected_box = Vector4(0.2f, 0.2f, 0.8f, 0.8f);
    std::vector<Vector2> visible_points;
};

// Exact 1:1 C++20 port of V1.9 occlusion-worker.js evaluatePose() (128x96 Z-buffer + 2D depth-component BFS!)
OccEvalResult eval_pose_occlusion(
    const Vector3 &pos, const Vector3 &target, float fov_deg, float aspect,
    const std::vector<Vector3> &scene_pos, const std::vector<float> &scene_scale,
    const std::vector<Vector3> &anchors, const Vector3 &obj_min, const Vector3 &obj_max, float obj_radius) {

    constexpr int W = 128;
    constexpr int H = 96;
    constexpr int PIX = W * H;

    OccEvalResult out;
    Vector3 fwd = target - pos;
    float dist = fwd.length();
    if (dist < 1e-4f) return out;
    fwd /= dist;
    Vector3 up(0, 1, 0);
    Vector3 right = fwd.cross(up);
    if (right.length_squared() < 1e-8f) right = Vector3(1, 0, 0);
    else right.normalize();
    Vector3 true_up = right.cross(fwd);

    const float flen_y = 1.0f / std::tan(std::clamp(fov_deg, 15.0f, 120.0f) * float(kPi / 360.0));
    const float asp = std::max(0.25f, aspect);

    auto project_pt = [&](const Vector3 &p, float &nx, float &ny, float &depth) -> bool {
        Vector3 d = p - pos;
        depth = d.dot(fwd);
        if (depth <= 1e-4f) return false;
        float cx = d.dot(right);
        float cy = d.dot(true_up);
        float ndc_x = (cx / depth) * (flen_y / asp);
        float ndc_y = (cy / depth) * flen_y;
        nx = (ndc_x + 1.0f) * 0.5f;
        ny = (1.0f - ndc_y) * 0.5f;
        return true;
    };

    float depth_buf[PIX];
    uint8_t anchor_pix[PIX];
    int32_t comp_id[PIX];
    int32_t bfs_q[PIX];
    for (int i = 0; i < PIX; ++i) { depth_buf[i] = 1e30f; anchor_pix[i] = 0u; comp_id[i] = -1; }

    const float min_clear_dist = std::max(0.08f, std::min(obj_radius * 0.35f, dist * 0.14f));
    int cam_blocked = 0;
    float nearest_front = 1e30f;
    const float max_d = dist + obj_radius * 2.5f;

    for (size_t i = 0; i < scene_pos.size(); ++i) {
        Vector3 d = scene_pos[i] - pos;
        float depth = d.dot(fwd);
        if (depth <= 1e-4f || depth > max_d) continue;
        float cx = d.dot(right);
        float cy = d.dot(true_up);
        float ndc_x = (cx / depth) * (flen_y / asp);
        float ndc_y = (cy / depth) * flen_y;
        if (ndc_x < -1.05f || ndc_x > 1.05f || ndc_y < -1.05f || ndc_y > 1.05f) continue;
        if (depth < min_clear_dist && std::fabs(ndc_x) < 0.7f && std::fabs(ndc_y) < 0.7f) cam_blocked++;
        if (depth < nearest_front) nearest_front = depth;

        int gx = std::clamp(int(std::floor((ndc_x + 1.0f) * 0.5f * float(W))), 0, W - 1);
        int gy = std::clamp(int(std::floor((1.0f - ndc_y) * 0.5f * float(H))), 0, H - 1);
        int px_rad = std::clamp(int(std::lround((scene_scale[i] * flen_y * float(H) * 0.5f) / depth)), 0, 3);
        for (int oy = -px_rad; oy <= px_rad; ++oy) {
            int py = gy + oy;
            if (py < 0 || py >= H) continue;
            int row = py * W;
            for (int ox = -px_rad; ox <= px_rad; ++ox) {
                int px = gx + ox;
                if (px < 0 || px >= W) continue;
                int idx = row + px;
                if (depth < depth_buf[idx]) depth_buf[idx] = depth;
            }
        }
    }
    if (cam_blocked >= 6) return out;

    // 2. Project target 3D AABB
    float min_nx = 1e30f, min_ny = 1e30f, max_nx = -1e30f, max_ny = -1e30f;
    for (int ix = 0; ix < 2; ++ix) {
        float x = ix ? obj_max.x : obj_min.x;
        for (int iy = 0; iy < 2; ++iy) {
            float y = iy ? obj_max.y : obj_min.y;
            for (int iz = 0; iz < 2; ++iz) {
                float z = iz ? obj_max.z : obj_min.z;
                float nx, ny, dp;
                if (!project_pt(Vector3(x, y, z), nx, ny, dp)) continue;
                min_nx = std::min(min_nx, nx); min_ny = std::min(min_ny, ny);
                max_nx = std::max(max_nx, nx); max_ny = std::max(max_ny, ny);
            }
        }
    }
    if (min_nx > 1e20f || max_nx < 0.02f || min_nx > 0.98f || max_ny < 0.02f || min_ny > 0.98f) return out;

    // 3. Project base anchors
    struct AProj { int idx; bool has_front_dev; float nx, ny; };
    std::vector<AProj> aproj;
    aproj.reserve(anchors.size());
    const float depth_dev_thresh = std::max(obj_radius * 1.12f, 0.08f);
    for (const Vector3 &ap : anchors) {
        float nx, ny, dp;
        if (!project_pt(ap, nx, ny, dp) || nx < 0.01f || nx > 0.99f || ny < 0.01f || ny > 0.99f) continue;
        int gx = std::clamp(int(std::floor(nx * float(W))), 0, W - 1);
        int gy = std::clamp(int(std::floor(ny * float(H))), 0, H - 1);
        int idx = gy * W + gx;
        float sz = depth_buf[idx];
        bool has_front = (sz < 1e20f) && ((dp - sz) > depth_dev_thresh);
        if (!has_front && dp < depth_buf[idx]) {
            depth_buf[idx] = dp;
            anchor_pix[idx] = 1u;
        }
        aproj.push_back({idx, has_front, nx, ny});
    }
    if (aproj.empty()) return out;

    // 4. 2D Depth-discontinuity connected components
    int next_comp = 0;
    const float nb_jump = std::max(obj_radius * 0.42f, 0.07f);
    for (int start = 0; start < PIX; ++start) {
        if (comp_id[start] != -1 || depth_buf[start] > 1e20f) continue;
        int cid = next_comp++;
        int head = 0, tail = 0;
        comp_id[start] = cid;
        bfs_q[tail++] = start;
        while (head < tail) {
            int cur = bfs_q[head++];
            float cz = depth_buf[cur];
            int cx = cur % W, cy = cur / W;
            float tol = std::max(nb_jump, cz * 0.08f);
            auto try_nb = [&](int nb) {
                if (comp_id[nb] != -1) return;
                float nz = depth_buf[nb];
                if (nz < 1e20f && std::fabs(nz - cz) <= tol) {
                    comp_id[nb] = cid;
                    bfs_q[tail++] = nb;
                }
            };
            if (cx > 0) try_nb(cur - 1);
            if (cx + 1 < W) try_nb(cur + 1);
            if (cy > 0) try_nb(cur - W);
            if (cy + 1 < H) try_nb(cur + W);
        }
    }

    std::unordered_set<int> anchor_comps;
    for (int i = 0; i < PIX; ++i) {
        if (anchor_pix[i] && comp_id[i] >= 0) anchor_comps.insert(comp_id[i]);
    }

    int occ_cnt = 0, vis_cnt = 0;
    for (const AProj &a : aproj) {
        if (a.has_front_dev) {
            int fc = comp_id[a.idx];
            if (anchor_comps.empty() || anchor_comps.find(fc) == anchor_comps.end()) {
                occ_cnt++;
                continue;
            }
        }
        vis_cnt++;
        if (out.visible_points.size() < 4u) out.visible_points.push_back(Vector2(a.nx, a.ny));
    }

    out.visible_ratio = float(vis_cnt) / float(aproj.size());
    out.occluded_ratio = float(occ_cnt) / float(aproj.size());
    out.clearance = (nearest_front < 1e20f) ? nearest_front : dist;

    float pad_x = std::max(0.03f, (max_nx - min_nx) * 0.12f);
    float pad_y = std::max(0.03f, (max_ny - min_ny) * 0.12f);
    float bx0 = std::max(0.01f, min_nx - pad_x);
    float by0 = std::max(0.01f, min_ny - pad_y);
    float bx1 = std::min(0.99f, max_nx + pad_x);
    float by1 = std::min(0.99f, max_ny + pad_y);
    float box_area = std::max(0.0f, bx1 - bx0) * std::max(0.0f, by1 - by0);
    out.projected_box = Vector4(bx0, by0, bx1, by1);
    out.accepted = (out.occluded_ratio <= 0.38f && out.visible_ratio >= 0.55f && box_area >= 0.002f && box_area <= 0.92f);
    return out;
}

} // namespace

Dictionary SplatAlgorithms::plan_semantic_3d_views(
    const Ref<SplatEditSession> &p_session,
    const Transform3D &p_cam_xform,
    const Projection &p_cam_proj,
    const Ref<Image> &p_mask_img,
    const PackedByteArray &p_pick_ids,
    int32_t p_pick_w,
    int32_t p_pick_h,
    int32_t p_view_count) {

    Dictionary res;
    res["ok"] = false;
    if (p_session.is_null() || !p_session->has_asset() || p_pick_w <= 0 || p_pick_h <= 0) return res;

    std::vector<uint8_t> mask;
    if (!extract_mask_l8_at_size(p_mask_img, p_pick_w, p_pick_h, mask)) return res;
    const size_t pick_cnt = static_cast<size_t>(p_pick_w) * static_cast<size_t>(p_pick_h);
    if (static_cast<size_t>(p_pick_ids.size()) < pick_cnt * 4u) return res;

    auto asset = p_session->asset_ptr();
    const auto &state = p_session->state_vec();
    const uint32_t n = asset->point_count;
    const uint32_t *pick_ptr = reinterpret_cast<const uint32_t *>(p_pick_ids.ptr());

    ObjFastTable objs;
    objs.fill(p_session);

    std::vector<uint8_t> prim_vis(static_cast<size_t>(n), 0u);
    std::vector<uint8_t> prim_bg(static_cast<size_t>(n), 0u);
    std::vector<uint32_t> prim_surf_idx;
    prim_surf_idx.reserve(4096);
    int mask_pix = 0;

    for (size_t i = 0; i < pick_cnt; ++i) {
        uint32_t id1 = pick_ptr[i];
        if (mask[i]) {
            mask_pix++;
            if (id1 > 0u && id1 - 1u < n) {
                uint32_t idx = id1 - 1u;
                if (!prim_vis[idx]) {
                    prim_vis[idx] = 1u;
                    prim_surf_idx.push_back(idx);
                }
            }
        } else if (id1 > 0u && id1 - 1u < n) {
            prim_bg[id1 - 1u] = 1u;
        }
    }
    if (prim_surf_idx.empty()) return res;

    PackedInt32Array prim_vis_pa;
    prim_vis_pa.resize(static_cast<int64_t>(prim_surf_idx.size()));
    for (size_t k = 0; k < prim_surf_idx.size(); ++k) prim_vis_pa[int64_t(k)] = int32_t(prim_surf_idx[k]);

    std::vector<int32_t> bg_vec;
    bg_vec.reserve(8192);
    for (uint32_t i = 0; i < n; ++i) {
        if (prim_bg[i] && !prim_vis[i]) bg_vec.push_back(int32_t(i));
    }
    PackedInt32Array prim_bg_pa;
    prim_bg_pa.resize(static_cast<int64_t>(bg_vec.size()));
    if (!bg_vec.empty()) std::memcpy(prim_bg_pa.ptrw(), bg_vec.data(), bg_vec.size() * sizeof(int32_t));

    // Robust 5th..95th percentile AABB & anchor center
    std::vector<float> xs, ys, zs;
    xs.reserve(prim_surf_idx.size()); ys.reserve(prim_surf_idx.size()); zs.reserve(prim_surf_idx.size());
    for (uint32_t idx : prim_surf_idx) {
        uint32_t oid = std::min<uint32_t>((state[idx] >> 8u) & 0xFFFFu, 63u);
        Vector3 wp = transform_src_pt(asset->geom[idx], objs.mats[oid], !objs.non_id[oid]);
        xs.push_back(wp.x); ys.push_back(wp.y); zs.push_back(wp.z);
    }
    std::sort(xs.begin(), xs.end());
    std::sort(ys.begin(), ys.end());
    std::sort(zs.begin(), zs.end());
    size_t p_lo = size_t(double(xs.size()) * 0.05);
    size_t p_hi = std::max(p_lo, std::min(xs.size() - 1u, size_t(double(xs.size()) * 0.95)));
    Vector3 obj_min(xs[p_lo], ys[p_lo], zs[p_lo]);
    Vector3 obj_max(xs[p_hi], ys[p_hi], zs[p_hi]);
    Vector3 anchor_center = (obj_min + obj_max) * 0.5f;
    float obj_radius = std::max(0.04f, 0.5f * (obj_max - obj_min).length());

    // Up to 28 spatially spread anchors
    std::vector<Vector3> anchors;
    size_t a_step = std::max<size_t>(1u, prim_surf_idx.size() / 28u);
    for (size_t k = 0; k < prim_surf_idx.size() && anchors.size() < 28u; k += a_step) {
        uint32_t idx = prim_surf_idx[k];
        uint32_t oid = std::min<uint32_t>((state[idx] >> 8u) & 0xFFFFu, 63u);
        Vector3 wp = transform_src_pt(asset->geom[idx], objs.mats[oid], !objs.non_id[oid]);
        if (wp.distance_to(anchor_center) <= obj_radius * 1.65f) anchors.push_back(wp);
    }
    if (anchors.empty()) anchors.push_back(anchor_center);

    // Stratified sample of non-target scene points (<= 140k) + 8x8 Contact-Slab Underside Support Probe (Floating Object Detection!)
    const uint32_t sample_step = std::max<uint32_t>(1u, n / 140000u);
    std::vector<Vector3> scene_pos;
    std::vector<float> scene_scale;
    scene_pos.reserve(std::min<size_t>(n, 140000u));
    scene_scale.reserve(std::min<size_t>(n, 140000u));
    const float core_r2 = (obj_radius * 0.92f) * (obj_radius * 0.92f);

    // Tight physical contact slab directly beneath the object's true lowest point (1st percentile y_bot)
    // Excludes points projecting inside the primary mask so the object's own un-picked underside splats never spoof a floor!
    const float y_bot = ys[size_t(double(ys.size()) * 0.01)];
    uint8_t under_grid[64] = {};
    const float pad_xz = std::max(0.012f, obj_radius * 0.06f);
    const float ux0 = obj_min.x - pad_xz, ux1 = obj_max.x + pad_xz;
    const float uz0 = obj_min.z - pad_xz, uz1 = obj_max.z + pad_xz;
    const float inv_ux = 8.0f / std::max(1e-4f, ux1 - ux0);
    const float inv_uz = 8.0f / std::max(1e-4f, uz1 - uz0);
    const float uy_hi = y_bot - std::max(0.008f, obj_radius * 0.03f);
    const float uy_lo = y_bot - std::max(0.032f, obj_radius * 0.22f);

    float prim_vp_m[16];
    float prim_y_sign = 1.0f;
    write_xf_proj_vp(p_cam_xform, p_cam_proj, prim_vp_m, prim_y_sign);
    const bool prim_ortho = p_cam_proj.is_orthogonal();

    const uint32_t probe_step = std::max<uint32_t>(1u, n / 360000u);
    for (uint32_t i = 0; i < n; i += probe_step) {
        uint32_t st = state[i];
        if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN)) continue;
        if (prim_vis[i]) continue;
        uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
        if (!objs.vis[oid]) continue;
        const auto &g = asset->geom[i];
        Vector3 wp = transform_src_pt(g, objs.mats[oid], !objs.non_id[oid]);

        // Test tight contact slab directly beneath y_bot (skip own splats projecting inside primary mask!)
        if (wp.y >= uy_lo && wp.y <= uy_hi && wp.x >= ux0 && wp.x <= ux1 && wp.z >= uz0 && wp.z <= uz1) {
            bool inside_prim_mask = false;
            float cw = prim_vp_m[3] * wp.x + prim_vp_m[7] * wp.y + prim_vp_m[11] * wp.z + prim_vp_m[15];
            if (prim_ortho || cw > 1e-5f) {
                float invw = prim_ortho ? 1.0f : (1.0f / cw);
                float nx = ((prim_vp_m[0] * wp.x + prim_vp_m[4] * wp.y + prim_vp_m[8] * wp.z + prim_vp_m[12]) * invw + 1.0f) * 0.5f;
                float ny = (1.0f - (prim_vp_m[1] * wp.x + prim_vp_m[5] * wp.y + prim_vp_m[9] * wp.z + prim_vp_m[13]) * invw * prim_y_sign) * 0.5f;
                if (nx >= 0.0f && nx < 1.0f && ny >= 0.0f && ny < 1.0f) {
                    int mx = int(std::floor(nx * float(p_pick_w)));
                    int my = int(std::floor(ny * float(p_pick_h)));
                    inside_prim_mask = (mask[static_cast<size_t>(my) * static_cast<size_t>(p_pick_w) + static_cast<size_t>(mx)] != 0u);
                }
            }
            if (!inside_prim_mask) {
                int gx = std::clamp(int(std::floor((wp.x - ux0) * inv_ux)), 0, 7);
                int gz = std::clamp(int(std::floor((wp.z - uz0) * inv_uz)), 0, 7);
                under_grid[gz * 8 + gx] = 1u;
            }
        }

        if ((i % sample_step) != 0u) continue;
        if ((wp - anchor_center).length_squared() < core_r2) continue;
        scene_pos.push_back(wp);
        float sx = splat::half_to_float(uint16_t(g.scale_xy_f16 & 0xFFFFu));
        float sy = splat::half_to_float(uint16_t(g.scale_xy_f16 >> 16));
        float sz = splat::half_to_float(uint16_t(g.scale_z_qw_f16 & 0xFFFFu));
        float max_l = std::max({sx, sy, sz});
        scene_scale.push_back(std::min(0.6f, std::exp(std::clamp(max_l, -10.0f, 2.0f)) * objs.scale_mul[oid]));
    }

    int under_occ_cells = 0;
    for (int k = 0; k < 64; ++k) under_occ_cells += int(under_grid[k]);
    const float under_support_coverage = float(under_occ_cells) / 64.0f;
    const bool is_floating = (under_support_coverage < 0.30f);
    const bool has_overhang = (!is_floating && under_support_coverage < 0.50f);

    // Build candidate poses across all slots & tiers (Tier 0 / Tier 1 / Tier 2)
    Vector3 base_offset = p_cam_xform.origin - anchor_center;
    float base_len = base_offset.length();
    if (base_len < 1e-4f) base_offset = Vector3(0, 0, 1);
    float ideal_dist = std::clamp(base_len, obj_radius * 2.4f, obj_radius * 14.0f);
    base_offset = base_offset.normalized() * ideal_dist;

    const float fov_deg = (std::fabs(p_cam_proj.columns[1].y) > 1e-5f)
        ? float(2.0 * std::atan(1.0 / double(std::fabs(p_cam_proj.columns[1].y))) * (180.0 / kPi))
        : 50.0f;
    const float aspect = (std::fabs(p_cam_proj.columns[0].x) > 1e-5f)
        ? float(std::fabs(p_cam_proj.columns[1].y) / std::fabs(p_cam_proj.columns[0].x))
        : (float(p_pick_w) / float(std::max(1, p_pick_h)));

    struct CandPose {
        int slot_idx;
        int tier;
        bool is_underside;
        float elev_deg;
        Vector3 pos;
        Vector3 dir;
        OccEvalResult ev;
    };
    std::vector<CandPose> cands;
    auto slots = build_nominal_3d_slots(p_view_count, is_floating, has_overhang);
    for (int si = 0; si < int(slots.size()); ++si) {
        const auto &sl = slots[static_cast<size_t>(si)];
        auto push_c = [&](int tier, float yaw, float elev, float dmul, bool abs_e) {
            Vector3 p = make_orbit_pose_pos(base_offset, anchor_center, yaw, elev, dmul, abs_e);
            Vector3 dir = (p - anchor_center).normalized();
            float actual_elev_deg = float(std::asin(std::clamp(dir.y, -1.0f, 1.0f)) * (180.0 / kPi));
            cands.push_back({si, tier, sl.is_underside || actual_elev_deg < -15.0f, actual_elev_deg, p, dir, {}});
        };
        push_c(0, sl.yaw_deg, sl.elev_deg, sl.dist_mul, sl.abs_elev);
        if (sl.is_underside) {
            // Lower-hemisphere occlusion rerouting: ALWAYS stay below equator (-68°..-20°) to inspect underside cleanly!
            push_c(1, sl.yaw_deg - 20.0f, std::clamp(sl.elev_deg - 6.0f, -68.0f, -20.0f), sl.dist_mul * 1.15f, true);
            push_c(1, sl.yaw_deg + 20.0f, std::clamp(sl.elev_deg - 6.0f, -68.0f, -20.0f), sl.dist_mul * 1.15f, true);
            push_c(1, sl.yaw_deg,         std::clamp(sl.elev_deg - 14.0f, -68.0f, -22.0f), sl.dist_mul * 1.22f, true);
            push_c(1, sl.yaw_deg,         std::clamp(sl.elev_deg + 10.0f, -60.0f, -20.0f), sl.dist_mul * 1.18f, true);
            push_c(2, sl.yaw_deg + 48.0f, std::clamp(sl.elev_deg - 8.0f, -68.0f, -22.0f), sl.dist_mul * 1.26f, true);
            push_c(2, sl.yaw_deg - 48.0f, std::clamp(sl.elev_deg - 8.0f, -68.0f, -22.0f), sl.dist_mul * 1.26f, true);
        } else {
            push_c(1, sl.yaw_deg - 16.0f, sl.elev_deg + 8.0f, sl.dist_mul * 1.18f, sl.abs_elev);
            push_c(1, sl.yaw_deg + 16.0f, sl.elev_deg + 8.0f, sl.dist_mul * 1.18f, sl.abs_elev);
            push_c(1, sl.yaw_deg, sl.elev_deg + 22.0f, sl.dist_mul * 1.24f, sl.abs_elev);
            push_c(1, sl.yaw_deg, is_floating ? (sl.elev_deg - 16.0f) : std::max(-10.0f, sl.elev_deg - 12.0f), sl.dist_mul * 1.22f, sl.abs_elev);
            push_c(2, sl.yaw_deg + 42.0f, sl.elev_deg + 28.0f, sl.dist_mul * 1.28f, sl.abs_elev);
            push_c(2, sl.yaw_deg - 42.0f, sl.elev_deg + 28.0f, sl.dist_mul * 1.28f, sl.abs_elev);
        }
    }

    // Parallel multi-threaded evaluation across adaptive COMPUTE_SPATIAL threads!
    const uint32_t num_threads = splat::pick_worker_threads(splat::AlgoThreadClass::COMPUTE_SPATIAL, cands.size(), 4u, 2u);
    if (num_threads > 1u && cands.size() >= 4u) {
        std::vector<std::thread> ths;
        for (uint32_t t = 0; t < num_threads; ++t) {
            ths.emplace_back([&, t]() {
                for (size_t i = t; i < cands.size(); i += num_threads) {
                    cands[i].ev = eval_pose_occlusion(cands[i].pos, anchor_center, fov_deg, aspect, scene_pos, scene_scale, anchors, obj_min, obj_max, obj_radius);
                }
            });
        }
        for (auto &th : ths) th.join();
    } else {
        for (auto &c : cands) {
            c.ev = eval_pose_occlusion(c.pos, anchor_center, fov_deg, aspect, scene_pos, scene_scale, anchors, obj_min, obj_max, obj_radius);
        }
    }

    // Select best non-overlapping valid pose per slot (Tier 0 -> 1 -> 2 with >= 26 deg separation)
    std::vector<Vector3> chosen_dirs;
    chosen_dirs.push_back(base_offset.normalized());
    const float min_sep_cos = std::cos(26.0f * float(kPi / 180.0));
    Array planned_views;
    int32_t skipped_views = 0;
    int32_t underside_views = 0;

    for (int si = 0; si < int(slots.size()); ++si) {
        const CandPose *picked = nullptr;
        for (int tier = 0; tier <= 2 && !picked; ++tier) {
            std::vector<const CandPose *> tc;
            for (const auto &c : cands) {
                if (c.slot_idx == si && c.tier == tier && c.ev.accepted) tc.push_back(&c);
            }
            std::sort(tc.begin(), tc.end(), [](const CandPose *a, const CandPose *b) {
                if (std::fabs(a->ev.visible_ratio - b->ev.visible_ratio) > 1e-4f) return a->ev.visible_ratio > b->ev.visible_ratio;
                return a->ev.clearance > b->ev.clearance;
            });
            for (const CandPose *cand : tc) {
                if (tier == 2) {
                    bool too_close = false;
                    for (const Vector3 &d : chosen_dirs) {
                        if (d.dot(cand->dir) > min_sep_cos) { too_close = true; break; }
                    }
                    if (too_close) continue;
                }
                picked = cand;
                break;
            }
        }
        if (picked) {
            chosen_dirs.push_back(picked->dir);
            if (picked->is_underside) underside_views++;
            Dictionary vd;
            vd["pos"] = picked->pos;
            vd["target"] = anchor_center;
            vd["dir"] = picked->dir;
            vd["elev_deg"] = picked->elev_deg;
            vd["is_underside"] = picked->is_underside;
            vd["projected_box"] = picked->ev.projected_box;
            vd["visible_ratio"] = picked->ev.visible_ratio;
            vd["clearance"] = picked->ev.clearance;
            PackedVector2Array vpts;
            for (const Vector2 &vp : picked->ev.visible_points) vpts.push_back(vp);
            vd["visible_points"] = vpts;
            planned_views.push_back(vd);
        } else {
            skipped_views++;
        }
    }

    res["ok"] = true;
    res["primary_visible"] = prim_vis_pa;
    res["primary_bg"] = prim_bg_pa;
    res["primary_area_ratio"] = float(mask_pix) / float(std::max<size_t>(1u, pick_cnt));
    res["anchor_center"] = anchor_center;
    res["obj_radius"] = obj_radius;
    res["obj_min"] = obj_min;
    res["obj_max"] = obj_max;
    res["is_floating"] = is_floating;
    res["under_support_coverage"] = under_support_coverage;
    res["underside_views"] = underside_views;
    res["planned_views"] = planned_views;
    res["skipped_views"] = skipped_views;
    return res;
}

PackedInt32Array SplatAlgorithms::fuse_semantic_3d_views(
    const Ref<SplatEditSession> &p_session,
    const PackedInt32Array &p_primary_visible,
    const PackedInt32Array &p_primary_bg,
    const Vector3 &p_anchor_center,
    float p_obj_radius,
    const Array &p_view_observations,
    const Dictionary &p_csg_dict,
    bool p_is_floating) {

    PackedInt32Array out;
    if (p_session.is_null() || !p_session->has_asset()) return out;
    auto asset = p_session->asset_ptr();
    const auto &state = p_session->state_vec();
    const uint32_t n = asset->point_count;
    if (n == 0u) return out;

    ObjFastTable objs;
    objs.fill(p_session);
    CsgScopeEval csg;
    csg.init(p_csg_dict);

    std::vector<uint8_t> prim_vis(static_cast<size_t>(n), 0u);
    std::vector<uint8_t> prim_bg(static_cast<size_t>(n), 0u);
    for (int64_t i = 0; i < p_primary_visible.size(); ++i) {
        int32_t idx = p_primary_visible[i];
        if (idx >= 0 && uint32_t(idx) < n) prim_vis[size_t(idx)] = 1u;
    }
    for (int64_t i = 0; i < p_primary_bg.size(); ++i) {
        int32_t idx = p_primary_bg[i];
        if (idx >= 0 && uint32_t(idx) < n && !prim_vis[size_t(idx)]) prim_bg[size_t(idx)] = 1u;
    }

    // Build candidate pool within 2.35 * obj_radius (captures full ring/overhang/interior Gaussians!)
    const float max_cand_r2 = (p_obj_radius * 2.35f) * (p_obj_radius * 2.35f);
    std::vector<uint32_t> cand_list;
    std::vector<Vector3> cand_pos;
    cand_list.reserve(65536);
    cand_pos.reserve(65536);
    for (uint32_t i = 0; i < n; ++i) {
        uint32_t st = state[i];
        if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN | splat::FLAG_LOCKED)) continue;
        uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
        if (!objs.vis[oid]) continue;
        Vector3 wp = transform_src_pt(asset->geom[i], objs.mats[oid], !objs.non_id[oid]);
        if (prim_vis[i] || (wp - p_anchor_center).length_squared() <= max_cand_r2) {
            if (csg.allows(wp)) {
                cand_list.push_back(i);
                cand_pos.push_back(wp);
            }
        }
    }
    const size_t cand_cnt = cand_list.size();
    if (cand_cnt == 0u) return out;

    // Compact per-candidate arrays (cache-friendly + multi-threaded up to 64 COMPUTE_SPATIAL threads!)
    std::vector<float> pos_score(cand_cnt, 0.0f);
    std::vector<float> neg_score(cand_cnt, 0.0f);
    std::vector<uint8_t> pos_views(cand_cnt, 0u);
    std::vector<uint8_t> neg_views(cand_cnt, 0u);
    std::vector<uint8_t> in_frustum_views(cand_cnt, 0u);
    std::vector<uint8_t> sil_views(cand_cnt, 0u);
    std::vector<uint8_t> sil_near_views(cand_cnt, 0u);

    bool has_primary_obs = false;
    for (int vi = 0; vi < p_view_observations.size(); ++vi) {
        Dictionary obs = p_view_observations[vi];
        if (bool(obs.get("is_primary", false))) { has_primary_obs = true; break; }
    }

    for (size_t ci = 0; ci < cand_cnt; ++ci) {
        uint32_t idx = cand_list[ci];
        if (prim_vis[idx]) {
            pos_score[ci] += 1.6f;
            pos_views[ci] = 1u;
            if (!has_primary_obs) {
                in_frustum_views[ci] = 1u;
                sil_views[ci] = 1u;
                sil_near_views[ci] = 1u;
            }
        }
        if (prim_bg[idx]) {
            neg_score[ci] += 1.8f;
            neg_views[ci] = 1u;
        }
    }

    int total_valid_views = has_primary_obs ? 0 : 1;
    std::vector<uint8_t> seen_vis(static_cast<size_t>(n), 0u);
    std::vector<uint8_t> inside_vis(static_cast<size_t>(n), 0u);
    const uint32_t n_threads = splat::pick_worker_threads(splat::AlgoThreadClass::COMPUTE_SPATIAL, cand_cnt, 16384u, 8192u);

    // Stage A: Multi-View Visibility + Full-View Dilated Silhouette Projection (INCLUDING Primary View!)
    for (int vi = 0; vi < p_view_observations.size(); ++vi) {
        Dictionary obs = p_view_observations[vi];
        Transform3D v_xf = obs["cam_xform"];
        Projection v_proj = obs["cam_proj"];
        Ref<Image> v_mask_img = obs["mask"];
        PackedByteArray v_pick = obs["pick_ids"];
        int32_t vw = int32_t(obs["pick_w"]);
        int32_t vh = int32_t(obs["pick_h"]);
        float weight = float(obs.get("weight", 1.0f));
        const bool is_primary = bool(obs.get("is_primary", false));

        std::vector<uint8_t> v_mask;
        if (!extract_mask_l8_at_size(v_mask_img, vw, vh, v_mask)) continue;
        const size_t pcnt = static_cast<size_t>(vw) * static_cast<size_t>(vh);
        if (static_cast<size_t>(v_pick.size()) < pcnt * 4u) continue;
        const uint32_t *v_pick_ptr = reinterpret_cast<const uint32_t *>(v_pick.ptr());

        // 1px 3x3 morphological dilation of mask so razor-thin rims (e.g. hair rings) don't lose edge Gaussians!
        std::vector<uint8_t> v_mask_dil(pcnt, 0u);
        for (int y = 0; y < vh; ++y) {
            const int y0 = std::max(0, y - 1), y1 = std::min(vh - 1, y + 1);
            size_t drow = static_cast<size_t>(y) * static_cast<size_t>(vw);
            for (int x = 0; x < vw; ++x) {
                if (v_mask[drow + size_t(x)]) { v_mask_dil[drow + size_t(x)] = 1u; continue; }
                bool hit = false;
                const int x0 = std::max(0, x - 1), x1 = std::min(vw - 1, x + 1);
                for (int ny = y0; ny <= y1 && !hit; ++ny) {
                    size_t srow = static_cast<size_t>(ny) * static_cast<size_t>(vw);
                    for (int nx = x0; nx <= x1; ++nx) {
                        if (v_mask[srow + size_t(nx)]) { hit = true; break; }
                    }
                }
                if (hit) v_mask_dil[drow + size_t(x)] = 1u;
            }
        }

        total_valid_views++;
        if (!is_primary) {
            std::fill(seen_vis.begin(), seen_vis.end(), 0u);
            std::fill(inside_vis.begin(), inside_vis.end(), 0u);
            for (size_t p = 0; p < pcnt; ++p) {
                uint32_t id1 = v_pick_ptr[p];
                if (id1 == 0u || id1 - 1u >= n) continue;
                uint32_t idx = id1 - 1u;
                seen_vis[idx] = 1u;
                if (v_mask[p]) inside_vis[idx] = 1u;
            }
        }

        float vp_m[16];
        float y_sign = 1.0f;
        write_xf_proj_vp(v_xf, v_proj, vp_m, y_sign);
        const bool is_ortho = v_proj.is_orthogonal();

        auto proj_worker = [&](uint32_t tid) {
            size_t c0 = (cand_cnt * tid) / n_threads;
            size_t c1 = (cand_cnt * (tid + 1u)) / n_threads;
            for (size_t ci = c0; ci < c1; ++ci) {
                uint32_t idx = cand_list[ci];
                if (!is_primary && seen_vis[idx]) {
                    if (inside_vis[idx]) { pos_score[ci] += weight; pos_views[ci]++; }
                    else                 { neg_score[ci] += weight; neg_views[ci]++; }
                }
                const Vector3 &wp = cand_pos[ci];
                float cw = vp_m[3] * wp.x + vp_m[7] * wp.y + vp_m[11] * wp.z + vp_m[15];
                if (is_ortho || cw > 1e-5f) {
                    float invw = is_ortho ? 1.0f : (1.0f / cw);
                    float nx = ((vp_m[0] * wp.x + vp_m[4] * wp.y + vp_m[8] * wp.z + vp_m[12]) * invw + 1.0f) * 0.5f;
                    float ny = (1.0f - (vp_m[1] * wp.x + vp_m[5] * wp.y + vp_m[9] * wp.z + vp_m[13]) * invw * y_sign) * 0.5f;
                    if (nx >= 0.0f && nx < 1.0f && ny >= 0.0f && ny < 1.0f) {
                        in_frustum_views[ci]++;
                        int mx = int(std::floor(nx * float(vw)));
                        int my = int(std::floor(ny * float(vh)));
                        size_t off = static_cast<size_t>(my) * static_cast<size_t>(vw) + static_cast<size_t>(mx);
                        if (v_mask[off]) sil_views[ci]++;
                        if (v_mask_dil[off]) sil_near_views[ci]++;
                    }
                }
            }
        };
        if (n_threads > 1u) {
            std::vector<std::thread> ths;
            ths.reserve(n_threads - 1u);
            for (uint32_t t = 1u; t < n_threads; ++t) ths.emplace_back(proj_worker, t);
            proj_worker(0u);
            for (auto &th : ths) th.join();
        } else {
            proj_worker(0u);
        }
    }

    // Stage B: Perceptual Opponent-Color Palette of Verified Foreground vs Local Background
    struct OppCol { float L, a, b; };
    auto decode_opp = [&](uint32_t idx) -> OppCol {
        uint32_t rgba = asset->geom[idx].rgba8;
        float r = float(rgba & 0xFFu) * (1.0f / 255.0f);
        float g = float((rgba >> 8u) & 0xFFu) * (1.0f / 255.0f);
        float b = float((rgba >> 16u) & 0xFFu) * (1.0f / 255.0f);
        return {
            0.299f * r + 0.587f * g + 0.114f * b,
            (r - g) * 1.35f,
            (0.5f * (r + g) - b) * 1.15f
        };
    };
    auto build_palette = [&](const std::vector<OppCol> &samples, float min_share) -> std::vector<OppCol> {
        struct Bucket { float L = 0, a = 0, b = 0; int cnt = 0; };
        std::unordered_map<uint32_t, Bucket> bmap;
        bmap.reserve(128);
        for (const auto &c : samples) {
            uint32_t qL = uint32_t(std::clamp(int(c.L * 10.0f), 0, 10));
            uint32_t qa = uint32_t(std::clamp(int((c.a + 1.4f) * 4.5f), 0, 12));
            uint32_t qb = uint32_t(std::clamp(int((c.b + 1.2f) * 4.5f), 0, 12));
            uint32_t bk = (qL << 10) | (qa << 5) | qb;
            auto &b = bmap[bk];
            b.L += c.L; b.a += c.a; b.b += c.b; b.cnt++;
        }
        std::vector<Bucket> sorted;
        sorted.reserve(bmap.size());
        for (const auto &kv : bmap) sorted.push_back(kv.second);
        std::sort(sorted.begin(), sorted.end(), [](const Bucket &x, const Bucket &y) { return x.cnt > y.cnt; });
        std::vector<OppCol> pal;
        const int min_cnt = std::max(2, int(std::ceil(float(samples.size()) * min_share)));
        const size_t keep_n = std::min<size_t>(sorted.size(), 28u);
        pal.reserve(keep_n);
        for (size_t k = 0; k < keep_n; ++k) {
            if (k >= 2u && sorted[k].cnt < min_cnt) break; // Drop <1.8% mask-edge color bleed outliers!
            float inv = 1.0f / float(std::max(1, sorted[k].cnt));
            pal.push_back({sorted[k].L * inv, sorted[k].a * inv, sorted[k].b * inv});
        }
        return pal;
    };

    std::vector<OppCol> fg_samples, bg_samples;
    fg_samples.reserve(2048);
    bg_samples.reserve(2048);
    const float bg_col_r2 = (p_obj_radius * 1.85f) * (p_obj_radius * 1.85f);
    for (size_t ci = 0; ci < cand_cnt; ++ci) {
        uint32_t idx = cand_list[ci];
        if (prim_vis[idx] && pos_score[ci] >= neg_score[ci] * 1.1f && fg_samples.size() < 2048u) {
            fg_samples.push_back(decode_opp(idx));
        } else if (!prim_vis[idx] && pos_views[ci] >= 2u && neg_views[ci] == 0u && fg_samples.size() < 2048u) {
            fg_samples.push_back(decode_opp(idx));
        } else if (prim_bg[idx] && pos_views[ci] == 0u && (cand_pos[ci] - p_anchor_center).length_squared() <= bg_col_r2 && bg_samples.size() < 2048u) {
            bg_samples.push_back(decode_opp(idx));
        }
    }
    const std::vector<OppCol> fg_pal = build_palette(fg_samples, 0.018f);
    const std::vector<OppCol> bg_pal = build_palette(bg_samples, 0.012f);

    auto min_dist_sq = [](const OppCol &c, const std::vector<OppCol> &pal) -> float {
        float best = 1e9f;
        for (const auto &p : pal) {
            float dL = (c.L - p.L) * 0.85f;
            float da = (c.a - p.a);
            float db = (c.b - p.b);
            float d2 = dL * dL + da * da + db * db;
            if (d2 < best) best = d2;
        }
        return best;
    };

    auto eval_fg_affinity = [&](uint32_t idx, float &out_dfg_sq) -> float {
        if (fg_pal.empty()) { out_dfg_sq = 0.0f; return 0.55f; }
        OppCol c = decode_opp(idx);
        float d_fg2 = min_dist_sq(c, fg_pal);
        out_dfg_sq = d_fg2;
        float fg_sim = std::exp(-d_fg2 / 0.042f);
        if (bg_pal.empty()) return fg_sim;
        float d_bg2 = min_dist_sq(c, bg_pal);
        float bg_sim = std::exp(-d_bg2 / 0.042f);
        return (fg_sim + 0.04f) / (fg_sim + bg_sim + 0.08f);
    };

    // Stage C: High-Recall Volumetric Visual-Hull + Uncontested Back/Underside Surface Fusion
    std::vector<uint8_t> cand_kept(cand_cnt, 0u);
    std::vector<uint8_t> cand_hard_bg(cand_cnt, 0u);
    std::vector<float> cand_aff(cand_cnt, 0.5f);
    std::vector<float> cand_dfg2(cand_cnt, 0.0f);

    auto vote_worker = [&](uint32_t tid) {
        size_t c0 = (cand_cnt * tid) / n_threads;
        size_t c1 = (cand_cnt * (tid + 1u)) / n_threads;
        for (size_t ci = c0; ci < c1; ++ci) {
            uint32_t idx = cand_list[ci];
            float p = pos_score[ci];
            float ng = neg_score[ci];
            int fr_v = std::max<int>(1, int(in_frustum_views[ci]));
            float sil_r = float(sil_views[ci]) / float(fr_v);
            float sil_near_r = float(sil_near_views[ci]) / float(fr_v);
            float dfg2 = 0.0f;
            float aff = eval_fg_affinity(idx, dfg2);
            cand_aff[ci] = aff;
            cand_dfg2[ci] = dfg2;

            bool keep = false;
            bool hbg = false;
            if (prim_vis[idx]) {
                keep = (p >= ng * 0.85f) && (aff >= 0.20f || p >= ng * 1.6f);
                hbg = !keep;
            } else if (prim_bg[idx]) {
                // Only override primary bg if strongly confirmed by >=2 other views AND color-matches foreground
                if (pos_views[ci] >= 2u && p >= ng * 1.35f && aff >= 0.62f) keep = true;
                else hbg = true;
            } else if (pos_views[ci] >= 2u && p >= ng * 1.10f) {
                // Guard against oblique SAM bleed across hollow rings onto strongly contrasting background (e.g. cyan hair vs pink ring!)
                if (aff >= 0.24f) keep = true;
                else if (pos_views[ci] >= 3u && p >= ng * 1.90f && sil_r >= 0.72f) keep = true;
                else hbg = true;
            } else if (pos_views[ci] == 1u && neg_views[ci] == 0u && (sil_near_r >= 0.40f || total_valid_views <= 2) && aff >= 0.32f) {
                // Directly visible uncontested back / underside surface splat!
                keep = true;
            } else if (pos_views[ci] == 0u && neg_views[ci] == 0u) {
                // Interior / sub-surface Gaussians (reject strongly contrasting background passing through hollow holes!)
                if (sil_r >= 0.58f && aff >= 0.35f) keep = true;
                else if (sil_near_r >= 0.48f && aff >= 0.64f && dfg2 < 0.060f) keep = true;
            } else if (pos_views[ci] >= 1u && p >= ng * 0.85f && sil_near_r >= 0.48f && aff >= 0.66f) {
                keep = true;
            } else if (neg_views[ci] >= 2u && pos_views[ci] == 0u) {
                hbg = true;
            }
            cand_kept[ci] = keep ? 1u : 0u;
            cand_hard_bg[ci] = hbg ? 1u : 0u;
        }
    };
    if (n_threads > 1u) {
        std::vector<std::thread> ths;
        ths.reserve(n_threads - 1u);
        for (uint32_t t = 1u; t < n_threads; ++t) ths.emplace_back(vote_worker, t);
        vote_worker(0u);
        for (auto &th : ths) th.join();
    } else {
        vote_worker(0u);
    }

    std::vector<uint32_t> active_ci;
    active_ci.reserve(cand_cnt / 4u + 64u);
    for (size_t ci = 0; ci < cand_cnt; ++ci) {
        if (cand_kept[ci]) active_ci.push_back(uint32_t(ci));
    }

    if (active_ci.size() < 16u) {
        out.resize(static_cast<int64_t>(active_ci.size()));
        for (size_t k = 0; k < active_ci.size(); ++k) out[int64_t(k)] = int32_t(cand_list[active_ci[k]]);
        return out;
    }

    // Stage D1: 3D Anchor-Connected Spatial Voxel Graph BFS (eliminates disconnected visual-hull ghosts)
    const float cell_size = std::clamp(p_obj_radius * 0.22f, 0.02f, 0.14f);
    const float inv_cell = 1.0f / cell_size;
    std::unordered_map<uint64_t, std::vector<uint32_t>> grid;
    grid.reserve(active_ci.size() / 2u + 64u);

    for (size_t k = 0; k < active_ci.size(); ++k) {
        const Vector3 &wp = cand_pos[active_ci[k]];
        uint64_t key = pack_voxel_key(int64_t(std::floor(wp.x * inv_cell)), int64_t(std::floor(wp.y * inv_cell)), int64_t(std::floor(wp.z * inv_cell)));
        grid[key].push_back(uint32_t(k));
    }

    std::vector<uint8_t> visited(active_ci.size(), 0u);
    std::vector<uint32_t> q;
    q.reserve(active_ci.size());
    const float seed_r = p_obj_radius * 1.55f;
    for (size_t k = 0; k < active_ci.size(); ++k) {
        uint32_t ci = active_ci[k];
        if (prim_vis[cand_list[ci]] && cand_pos[ci].distance_to(p_anchor_center) <= seed_r) {
            visited[k] = 1u;
            q.push_back(uint32_t(k));
        }
    }
    if (q.empty()) {
        out.resize(static_cast<int64_t>(active_ci.size()));
        for (size_t k = 0; k < active_ci.size(); ++k) out[int64_t(k)] = int32_t(cand_list[active_ci[k]]);
        return out;
    }

    const float max_step_sq = (cell_size * 1.72f) * (cell_size * 1.72f);
    size_t head = 0;
    while (head < q.size()) {
        uint32_t uk = q[head++];
        const Vector3 &up = cand_pos[active_ci[uk]];
        int64_t ix = int64_t(std::floor(up.x * inv_cell));
        int64_t iy = int64_t(std::floor(up.y * inv_cell));
        int64_t iz = int64_t(std::floor(up.z * inv_cell));
        for (int dz = -1; dz <= 1; ++dz) {
            for (int dy = -1; dy <= 1; ++dy) {
                for (int dx = -1; dx <= 1; ++dx) {
                    auto it = grid.find(pack_voxel_key(ix + dx, iy + dy, iz + dz));
                    if (it == grid.end()) continue;
                    for (uint32_t vk : it->second) {
                        if (visited[vk]) continue;
                        if ((cand_pos[active_ci[vk]] - up).length_squared() <= max_step_sq) {
                            visited[vk] = 1u;
                            q.push_back(vk);
                        }
                    }
                }
            }
        }
    }

    std::vector<uint8_t> final_ci(cand_cnt, 0u);
    std::vector<uint32_t> selected_cis;
    selected_cis.reserve(q.size() * 2u);
    for (uint32_t lk : q) {
        if (visited[lk]) {
            uint32_t ci = active_ci[lk];
            final_ci[ci] = 1u;
            selected_cis.push_back(ci);
        }
    }

    // Stage D2: Sub-Surface Volumetric Core & Color-Coherent Occluded Back-Side Completion!
    // Captures translucent interior Gaussian layers + occluded rear arcs (e.g. floating hair ring behind pigtail)
    // while strictly blocking contrasting background materials via opponent-color affinity!
    {
        const float fill_cell = std::clamp(p_obj_radius * 0.14f, 0.012f, 0.075f);
        const float inv_fill = 1.0f / fill_cell;
        std::unordered_set<uint64_t> core_voxels;
        core_voxels.reserve(selected_cis.size() + 256u);
        for (uint32_t ci : selected_cis) {
            const Vector3 &wp = cand_pos[ci];
            core_voxels.insert(pack_voxel_key(int64_t(std::floor(wp.x * inv_fill)), int64_t(std::floor(wp.y * inv_fill)), int64_t(std::floor(wp.z * inv_fill))));
        }

        // Build candidate voxel map for bounded 3-hop color-coherent occluded growth
        std::unordered_map<uint64_t, std::vector<uint32_t>> rem_voxels;
        rem_voxels.reserve(cand_cnt / 4u + 128u);
        const float grow_r2 = (p_obj_radius * 1.55f) * (p_obj_radius * 1.55f);

        for (size_t ci = 0; ci < cand_cnt; ++ci) {
            if (final_ci[ci] || cand_hard_bg[ci]) continue;
            const Vector3 &wp = cand_pos[ci];
            if ((wp - p_anchor_center).length_squared() > grow_r2) continue;
            int fr_v = std::max<int>(1, int(in_frustum_views[ci]));
            float sil_near_r = float(sil_near_views[ci]) / float(fr_v);
            if (sil_near_r < 0.25f) continue;

            int64_t ix = int64_t(std::floor(wp.x * inv_fill));
            int64_t iy = int64_t(std::floor(wp.y * inv_fill));
            int64_t iz = int64_t(std::floor(wp.z * inv_fill));
            uint64_t vk = pack_voxel_key(ix, iy, iz);

            // Pass 1: Direct sub-surface / core voxel enclosure
            bool in_same = (core_voxels.find(vk) != core_voxels.end());
            int nb_core = in_same ? 2 : 0;
            if (!in_same) {
                for (int dz = -1; dz <= 1 && nb_core < 2; ++dz) {
                    for (int dy = -1; dy <= 1 && nb_core < 2; ++dy) {
                        for (int dx = -1; dx <= 1 && nb_core < 2; ++dx) {
                            if (dx == 0 && dy == 0 && dz == 0) continue;
                            if (core_voxels.find(pack_voxel_key(ix + dx, iy + dy, iz + dz)) != core_voxels.end()) nb_core++;
                        }
                    }
                }
            }
            if ((in_same && cand_aff[ci] >= 0.38f) || (nb_core >= 2 && sil_near_r >= 0.36f && cand_aff[ci] >= 0.44f)) {
                final_ci[ci] = 1u;
                selected_cis.push_back(uint32_t(ci));
                continue;
            }
            // Eligible for bounded color-coherent occluded back-side growth if strong FG color match!
            if (cand_aff[ci] >= 0.72f && cand_dfg2[ci] < 0.052f && neg_views[ci] <= 1u) {
                rem_voxels[vk].push_back(uint32_t(ci));
            }
        }

        // Pass 2: Bounded 3-hop color-coherent voxel flood for occluded back arcs
        std::vector<uint64_t> frontier(core_voxels.begin(), core_voxels.end());
        for (int hop = 0; hop < 3 && !frontier.empty() && !rem_voxels.empty(); ++hop) {
            std::vector<uint64_t> next_frontier;
            for (uint64_t fk : frontier) {
                constexpr int64_t kOff18 = 1LL << 17;
                constexpr uint64_t kMask18 = (1ULL << 18) - 1ULL;
                int64_t ix = int64_t((fk >> 36) & kMask18) - kOff18;
                int64_t iy = int64_t((fk >> 18) & kMask18) - kOff18;
                int64_t iz = int64_t(fk & kMask18) - kOff18;
                for (int dz = -1; dz <= 1; ++dz) {
                    for (int dy = -1; dy <= 1; ++dy) {
                        for (int dx = -1; dx <= 1; ++dx) {
                            if (dx == 0 && dy == 0 && dz == 0) continue;
                            uint64_t nk = pack_voxel_key(ix + dx, iy + dy, iz + dz);
                            auto it = rem_voxels.find(nk);
                            if (it == rem_voxels.end()) continue;
                            for (uint32_t ci : it->second) {
                                if (!final_ci[ci]) {
                                    final_ci[ci] = 1u;
                                    selected_cis.push_back(ci);
                                }
                            }
                            if (core_voxels.insert(nk).second) {
                                next_frontier.push_back(nk);
                            }
                            rem_voxels.erase(it);
                        }
                    }
                }
            }
            frontier.swap(next_frontier);
        }
    }

    // Stage D3: Strict +Y-up bottom support-plane leak trimming (SKIPPED for floating objects so undersides stay 100% intact!)
    if (!p_is_floating && selected_cis.size() > 64u) {
        std::vector<float> y_vals(selected_cis.size());
        for (size_t k = 0; k < selected_cis.size(); ++k) y_vals[k] = cand_pos[selected_cis[k]].y;
        std::sort(y_vals.begin(), y_vals.end());
        float y_floor = y_vals[size_t(double(y_vals.size()) * 0.03)];
        float y_cut = y_floor + std::max(0.012f, p_obj_radius * 0.06f);
        float horiz_cut_sq = (p_obj_radius * 1.28f) * (p_obj_radius * 1.28f);
        for (uint32_t ci : selected_cis) {
            if (cand_pos[ci].y <= y_cut && !prim_vis[cand_list[ci]]) {
                float dx = cand_pos[ci].x - p_anchor_center.x;
                float dz = cand_pos[ci].z - p_anchor_center.z;
                if (dx * dx + dz * dz > horiz_cut_sq) final_ci[ci] = 0u;
            }
        }
    }

    size_t final_cnt = 0;
    for (uint32_t ci : selected_cis) if (final_ci[ci]) final_cnt++;
    out.resize(static_cast<int64_t>(final_cnt));
    int32_t *op = out.ptrw();
    int64_t w = 0;
    for (uint32_t ci : selected_cis) if (final_ci[ci]) op[w++] = int32_t(cand_list[ci]);
    return out;
}

namespace {

struct MeasurePlaneFrame {
    Vector3 origin = Vector3();
    Vector3 normal = Vector3(0, 1, 0);
    Vector3 u = Vector3(1, 0, 0);
    Vector3 v = Vector3(0, 0, 1);
};

// 1:1 V1.9 geometry-engine.js buildOrthonormalBasis
MeasurePlaneFrame build_measure_basis(const Vector3 &p_normal, const Vector3 &p_origin) {
    MeasurePlaneFrame f;
    f.origin = p_origin;
    f.normal = (p_normal.length_squared() > 1e-10f) ? p_normal.normalized() : Vector3(0, 1, 0);
    Vector3 ref = (std::fabs(f.normal.y) < 0.9f) ? Vector3(0, 1, 0) : Vector3(1, 0, 0);
    f.u = ref.cross(f.normal).normalized();
    f.v = f.normal.cross(f.u).normalized();
    return f;
}

// 1:1 V1.9 geometry-engine.js fitPlaneFromPoints (Jacobi 3x3 covariance PCA, normal -> +Y)
MeasurePlaneFrame fit_measure_plane_pca(const PackedVector3Array &pts) {
    const int64_t nv = pts.size();
    if (nv < 3) return build_measure_basis(Vector3(0, 1, 0), Vector3());
    double mx = 0.0, my = 0.0, mz = 0.0;
    for (int64_t i = 0; i < nv; ++i) {
        mx += double(pts[i].x); my += double(pts[i].y); mz += double(pts[i].z);
    }
    const double inv = 1.0 / double(nv);
    mx *= inv; my *= inv; mz *= inv;

    double cov[6] = {0, 0, 0, 0, 0, 0};
    for (int64_t i = 0; i < nv; ++i) {
        double dx = double(pts[i].x) - mx;
        double dy = double(pts[i].y) - my;
        double dz = double(pts[i].z) - mz;
        cov[0] += dx * dx; cov[1] += dx * dy; cov[2] += dx * dz;
        cov[3] += dy * dy; cov[4] += dy * dz; cov[5] += dz * dz;
    }
    double evals[3];
    Vector3 evecs[3];
    jacobi_eigen_3x3(cov, evals, evecs);
    Vector3 nrm = evecs[0]; // smallest eigenvalue = plane normal
    if (nrm.y < -1e-4f) nrm = -nrm;
    return build_measure_basis(nrm, Vector3(float(mx), float(my), float(mz)));
}

// 1:1 V1.9 geometry-engine.js buildBasePlane (0=fit, 1=lowest, 2=horizontal, 3=three_point)
MeasurePlaneFrame build_measure_base_plane(
    const PackedVector3Array &boundary_pts,
    int32_t base_mode,
    float height_offset,
    const PackedVector3Array &three_pts) {

    MeasurePlaneFrame base;
    bool has_base = false;
    if (base_mode == 3 && three_pts.size() >= 3) {
        Vector3 e1 = three_pts[1] - three_pts[0];
        Vector3 e2 = three_pts[2] - three_pts[0];
        Vector3 nrm = e1.cross(e2);
        if (nrm.length_squared() > 1e-10f) {
            nrm.normalize();
            if (nrm.y < -1e-4f) nrm = -nrm;
            Vector3 orig = (three_pts[0] + three_pts[1] + three_pts[2]) / 3.0f;
            base = build_measure_basis(nrm, orig);
            has_base = true;
        }
    }
    if (!has_base) {
        if (base_mode == 1 || base_mode == 2) {
            double mx = 0.0, my = 0.0, mz = 0.0;
            float min_y = 1e30f;
            const int64_t nv = boundary_pts.size();
            for (int64_t i = 0; i < nv; ++i) {
                mx += double(boundary_pts[i].x);
                my += double(boundary_pts[i].y);
                mz += double(boundary_pts[i].z);
                if (boundary_pts[i].y < min_y) min_y = boundary_pts[i].y;
            }
            const double inv = 1.0 / double(std::max<int64_t>(1, nv));
            float oy = (base_mode == 1) ? min_y : float(my * inv);
            base = build_measure_basis(Vector3(0, 1, 0), Vector3(float(mx * inv), oy, float(mz * inv)));
        } else {
            base = fit_measure_plane_pca(boundary_pts);
        }
    }
    if (std::fabs(height_offset) > 1e-7f) {
        base.origin += base.normal * height_offset;
    }
    return base;
}

double shoelace_area_2d(const std::vector<Vector2> &poly) {
    const size_t n = poly.size();
    if (n < 3) return 0.0;
    double sum = 0.0;
    for (size_t i = 0, j = n - 1; i < n; j = i++) {
        sum += double(poly[j].x) * double(poly[i].y) - double(poly[i].x) * double(poly[j].y);
    }
    return std::fabs(sum) * 0.5;
}

bool point_in_poly_2d_wn(float px, float py, const std::vector<Vector2> &poly) {
    int wn = 0;
    const size_t len = poly.size();
    for (size_t i = 0, j = len - 1; i < len; j = i++) {
        const float x1 = poly[j].x, y1 = poly[j].y;
        const float x2 = poly[i].x, y2 = poly[i].y;
        if (y1 <= py) {
            if (y2 > py && (x2 - x1) * (py - y1) - (px - x1) * (y2 - y1) > 0.0f) wn++;
        } else {
            if (y2 <= py && (x2 - x1) * (py - y1) - (px - x1) * (y2 - y1) < 0.0f) wn--;
        }
    }
    return wn != 0;
}

} // namespace

Dictionary SplatAlgorithms::compute_pile_volume_25d(
    const Ref<SplatEditSession> &p_session,
    const PackedVector3Array &p_polygon_world,
    int32_t p_base_mode,
    const PackedVector3Array &p_base_points,
    float p_base_height_offset,
    bool p_noise_filter,
    float p_scale_factor,
    bool p_has_manual_peak,
    const Vector3 &p_manual_peak_world) {

    Dictionary res;
    const int64_t nv = p_polygon_world.size();
    if (p_session.is_null() || !p_session->has_asset() || nv < 3) {
        res["ok"] = false; res["error"] = "Need >= 3 polygon vertices"; return res;
    }

    // 1. Perimeter, XZ horizontal projected area, and PCA fitted plane area (1:1 V1.9 geometry-engine.js:215-225)
    std::vector<Vector2> poly_xz;
    poly_xz.reserve(size_t(nv));
    double perim = 0.0;
    for (int64_t i = 0; i < nv; ++i) {
        const Vector3 &p = p_polygon_world[i];
        const Vector3 &q = p_polygon_world[(i + 1) % nv];
        poly_xz.push_back(Vector2(p.x, p.z));
        perim += double(p.distance_to(q));
    }
    const double projected_area = shoelace_area_2d(poly_xz);

    MeasurePlaneFrame fitted_plane = fit_measure_plane_pca(p_polygon_world);
    std::vector<Vector2> fitted_poly2d;
    fitted_poly2d.reserve(size_t(nv));
    for (int64_t i = 0; i < nv; ++i) {
        Vector3 d = p_polygon_world[i] - fitted_plane.origin;
        fitted_poly2d.push_back(Vector2(d.dot(fitted_plane.u), d.dot(fitted_plane.v)));
    }
    const double fitted_plane_area = shoelace_area_2d(fitted_poly2d);

    // 2. Reference base plane (0=fit, 1=lowest, 2=horizontal, 3=three_point) + offset along base normal
    MeasurePlaneFrame base_plane = build_measure_base_plane(p_polygon_world, p_base_mode, p_base_height_offset, p_base_points);
    const Vector3 origin = base_plane.origin;
    const Vector3 normal = base_plane.normal;
    const Vector3 u = base_plane.u;
    const Vector3 v = base_plane.v;

    // 3. Project boundary vertices into basePlane (u, v) frame
    std::vector<Vector2> poly_uv_vec;
    PackedVector2Array poly_uv_out;
    poly_uv_vec.reserve(size_t(nv));
    poly_uv_out.resize(nv);
    float min_u = 1e30f, max_u = -1e30f, min_v = 1e30f, max_v = -1e30f;
    for (int64_t i = 0; i < nv; ++i) {
        Vector3 d = p_polygon_world[i] - origin;
        float pu = d.dot(u);
        float pv = d.dot(v);
        poly_uv_vec.push_back(Vector2(pu, pv));
        poly_uv_out[i] = Vector2(pu, pv);
        min_u = std::min(min_u, pu); max_u = std::max(max_u, pu);
        min_v = std::min(min_v, pv); max_v = std::max(max_v, pv);
    }

    const float span_u = std::max(1e-4f, max_u - min_u);
    const float span_v = std::max(1e-4f, max_v - min_v);
    const float max_span = std::max(span_u, span_v);

    const int grid_res = 44;
    const int nx = std::max(14, std::min(grid_res, int(std::round((span_u / max_span) * float(grid_res)))));
    const int ny = std::max(14, std::min(grid_res, int(std::round((span_v / max_span) * float(grid_res)))));
    const float cell_w = span_u / float(nx);
    const float cell_h = span_v / float(ny);
    const double cell_area = double(cell_w) * double(cell_h);
    const int total_cells = nx * ny;

    std::vector<uint8_t> inside_mask(static_cast<size_t>(total_cells), 0u);
    for (int iy = 0; iy < ny; ++iy) {
        float cv = min_v + (float(iy) + 0.5f) * cell_h;
        for (int ix = 0; ix < nx; ++ix) {
            float cu = min_u + (float(ix) + 0.5f) * cell_w;
            if (point_in_poly_2d_wn(cu, cv, poly_uv_vec)) {
                inside_mask[size_t(iy * nx + ix)] = 1u;
            }
        }
    }

    // 4. Bucket real world-transformed solid cloud points inside polygon prism (1:1 V1.9 geometry-engine.js:264-320)
    auto asset = p_session->asset_ptr();
    const auto &state = p_session->state_vec();
    const uint32_t n = asset->point_count;
    ObjFastTable objs;
    objs.fill(p_session);

    std::vector<std::vector<float>> cell_buckets(static_cast<size_t>(total_cells));
    const uint8_t alpha_cutoff = p_noise_filter ? 96u : 24u;
    const uint32_t stride = (n > 1200000u) ? std::max(1u, n / 600000u) : 1u;
    const float max_allowed_h = max_span * 3.0f;
    const float min_allowed_h = -max_span * 0.5f;

    int32_t inside_point_count = 0;
    for (uint32_t i = 0; i < n; i += stride) {
        uint32_t st = state[i];
        if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN)) continue;
        const auto &g = asset->geom[i];
        if (uint8_t(g.rgba8 >> 24u) < alpha_cutoff) continue;
        uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
        if (!objs.vis[oid]) continue;

        Vector3 wp = transform_src_pt(g, objs.mats[oid], !objs.non_id[oid]);
        Vector3 d = wp - origin;
        float pu = d.dot(u);
        if (pu < min_u || pu > max_u) continue;
        float pv = d.dot(v);
        if (pv < min_v || pv > max_v) continue;

        int ix = std::clamp(int(std::floor((pu - min_u) / cell_w)), 0, nx - 1);
        int iy = std::clamp(int(std::floor((pv - min_v) / cell_h)), 0, ny - 1);
        int c_idx = iy * nx + ix;
        if (!inside_mask[size_t(c_idx)]) continue;

        float ph = d.dot(normal);
        if (ph < min_allowed_h || ph > max_allowed_h) continue;

        auto &b = cell_buckets[size_t(c_idx)];
        if (b.size() < 48u) b.push_back(ph);
        inside_point_count++;
    }

    // 5. Robust upper surface estimate per cell (P78 when noiseFilter ON, P95 when OFF)
    std::vector<float> heights(size_t(total_cells), 0.0f);
    std::vector<uint8_t> valid_cell(size_t(total_cells), 0u);
    const size_t min_cell_pts = p_noise_filter ? 2u : 1u;
    const float quant_p = p_noise_filter ? 0.78f : 0.95f;

    for (int c_idx = 0; c_idx < total_cells; ++c_idx) {
        if (!inside_mask[size_t(c_idx)]) continue;
        auto &b = cell_buckets[size_t(c_idx)];
        if (b.size() < min_cell_pts) continue;
        size_t q_idx = std::min(b.size() - 1u, size_t(std::floor(float(b.size()) * quant_p)));
        std::nth_element(b.begin(), b.begin() + q_idx, b.end());
        heights[size_t(c_idx)] = b[q_idx];
        valid_cell[size_t(c_idx)] = 1u;
    }

    // 6. Smoothly fill small unpopulated interior cells via 8-neighbor averaging (up to 4 passes, cnt >= 2)
    for (int pass = 0; pass < 4; ++pass) {
        bool filled_any = false;
        std::vector<float> next_h = heights;
        std::vector<uint8_t> next_v = valid_cell;
        for (int iy = 0; iy < ny; ++iy) {
            for (int ix = 0; ix < nx; ++ix) {
                int c_idx = iy * nx + ix;
                if (!inside_mask[size_t(c_idx)] || valid_cell[size_t(c_idx)]) continue;
                float sum = 0.0f;
                int cnt = 0;
                for (int dy = -1; dy <= 1; ++dy) {
                    int nyi = iy + dy;
                    if (nyi < 0 || nyi >= ny) continue;
                    for (int dx = -1; dx <= 1; ++dx) {
                        int nxi = ix + dx;
                        if (nxi < 0 || nxi >= nx) continue;
                        int ni = nyi * nx + nxi;
                        if (valid_cell[size_t(ni)]) {
                            sum += heights[size_t(ni)];
                            cnt++;
                        }
                    }
                }
                if (cnt >= 2) {
                    next_h[size_t(c_idx)] = sum / float(cnt);
                    next_v[size_t(c_idx)] = 1u;
                    filled_any = true;
                }
            }
        }
        heights.swap(next_h);
        valid_cell.swap(next_v);
        if (!filled_any) break;
    }

    // 7. 1-pass gentle 3x3 median spike suppression for peak detection when noiseFilter ON (1:1 V1.9:374-396)
    std::vector<float> peak_heights = heights;
    if (p_noise_filter) {
        std::vector<float> nvals;
        nvals.reserve(9);
        for (int iy = 1; iy < ny - 1; ++iy) {
            for (int ix = 1; ix < nx - 1; ++ix) {
                int c_idx = iy * nx + ix;
                if (!valid_cell[size_t(c_idx)]) continue;
                nvals.clear();
                for (int dy = -1; dy <= 1; ++dy) {
                    for (int dx = -1; dx <= 1; ++dx) {
                        int ni = (iy + dy) * nx + (ix + dx);
                        if (valid_cell[size_t(ni)]) nvals.push_back(heights[size_t(ni)]);
                    }
                }
                if (nvals.size() >= 4u) {
                    size_t mid = nvals.size() / 2u;
                    std::nth_element(nvals.begin(), nvals.begin() + mid, nvals.end());
                    float med = nvals[mid];
                    if (heights[size_t(c_idx)] > med + max_span * 0.14f) {
                        peak_heights[size_t(c_idx)] = med;
                    }
                }
            }
        }
    }

    // 8. Integrate Volume, Mean Height, Max Height & Peak Position
    double volume_raw = 0.0;
    double pos_height_sum = 0.0;
    int valid_inside_count = 0;
    float auto_max_h = 0.0f;
    float peak_u = (min_u + max_u) * 0.5f;
    float peak_v = (min_v + max_v) * 0.5f;

    PackedFloat32Array out_hmap;
    out_hmap.resize(total_cells);

    for (int iy = 0; iy < ny; ++iy) {
        float cv = min_v + (float(iy) + 0.5f) * cell_h;
        for (int ix = 0; ix < nx; ++ix) {
            int c_idx = iy * nx + ix;
            if (!inside_mask[size_t(c_idx)]) {
                out_hmap[c_idx] = 0.0f;
                continue;
            }
            float h = valid_cell[size_t(c_idx)] ? peak_heights[size_t(c_idx)] : 0.0f;
            float pos_h = std::max(0.0f, h);
            out_hmap[c_idx] = pos_h;
            volume_raw += double(pos_h) * cell_area;
            pos_height_sum += double(pos_h);
            valid_inside_count++;
            if (pos_h > auto_max_h) {
                auto_max_h = pos_h;
                peak_u = min_u + (float(ix) + 0.5f) * cell_w;
                peak_v = cv;
            }
        }
    }
    const double mean_height_raw = (valid_inside_count > 0) ? (pos_height_sum / double(valid_inside_count)) : 0.0;

    // 9. Exact 3D surface area from height-field triangles + wireframe & triangulated thermal mesh geometry!
    auto to_world = [&](float cu, float cv, float ch) -> Vector3 {
        return origin + u * cu + v * cv + normal * ch;
    };

    double surface_area_raw = 0.0;
    PackedVector3Array grid_lines;
    PackedVector3Array grid_tris;
    PackedFloat32Array grid_tri_h;
    const float inv_max_h = 1.0f / std::max(0.02f, auto_max_h);

    for (int iy = 0; iy < ny; ++iy) {
        float cv0 = min_v + (float(iy) + 0.5f) * cell_h;
        float cv1 = min_v + (float(iy) + 1.5f) * cell_h;
        for (int ix = 0; ix < nx; ++ix) {
            int c00 = iy * nx + ix;
            if (!inside_mask[size_t(c00)] || !valid_cell[size_t(c00)]) continue;
            float cu0 = min_u + (float(ix) + 0.5f) * cell_w;
            float cu1 = min_u + (float(ix) + 1.5f) * cell_w;
            float h00 = peak_heights[size_t(c00)];
            Vector3 pA = to_world(cu0, cv0, h00);

            bool has_right = (ix + 1 < nx) && inside_mask[size_t(c00 + 1)] && valid_cell[size_t(c00 + 1)];
            bool has_up = (iy + 1 < ny) && inside_mask[size_t(c00 + nx)] && valid_cell[size_t(c00 + nx)];
            bool has_diag = (ix + 1 < nx) && (iy + 1 < ny) && inside_mask[size_t(c00 + nx + 1)] && valid_cell[size_t(c00 + nx + 1)];

            Vector3 pB, pC, pD;
            float h10 = 0.0f, h01 = 0.0f, h11 = 0.0f;
            if (has_right) {
                h10 = peak_heights[size_t(c00 + 1)];
                pB = to_world(cu1, cv0, h10);
                grid_lines.push_back(pA);
                grid_lines.push_back(pB);
            }
            if (has_up) {
                h01 = peak_heights[size_t(c00 + nx)];
                pC = to_world(cu0, cv1, h01);
                grid_lines.push_back(pA);
                grid_lines.push_back(pC);
            }
            if (has_right && has_up && has_diag) {
                h11 = peak_heights[size_t(c00 + nx + 1)];
                pD = to_world(cu1, cv1, h11);
                surface_area_raw += double((pB - pA).cross(pD - pA).length()) * 0.5;
                surface_area_raw += double((pD - pA).cross(pC - pA).length()) * 0.5;

                float t00 = std::clamp(std::max(0.0f, h00) * inv_max_h, 0.0f, 1.0f);
                float t10 = std::clamp(std::max(0.0f, h10) * inv_max_h, 0.0f, 1.0f);
                float t01 = std::clamp(std::max(0.0f, h01) * inv_max_h, 0.0f, 1.0f);
                float t11 = std::clamp(std::max(0.0f, h11) * inv_max_h, 0.0f, 1.0f);
                grid_tris.push_back(pA); grid_tris.push_back(pB); grid_tris.push_back(pD);
                grid_tri_h.push_back(t00); grid_tri_h.push_back(t10); grid_tri_h.push_back(t11);
                grid_tris.push_back(pA); grid_tris.push_back(pD); grid_tris.push_back(pC);
                grid_tri_h.push_back(t00); grid_tri_h.push_back(t11); grid_tri_h.push_back(t01);
            }
        }
    }
    if (surface_area_raw < fitted_plane_area * 0.95) {
        surface_area_raw = std::max(surface_area_raw, fitted_plane_area);
    }

    // 10. Resolve peak position (respect manual user pole drag override if set!)
    Vector3 peak_world_pos;
    Vector3 peak_base_pos;
    float max_height_raw = auto_max_h;
    if (p_has_manual_peak) {
        peak_world_pos = p_manual_peak_world;
        max_height_raw = std::max(0.0f, (peak_world_pos - origin).dot(normal));
        peak_base_pos = peak_world_pos - normal * max_height_raw;
    } else {
        peak_world_pos = to_world(peak_u, peak_v, auto_max_h);
        peak_base_pos = to_world(peak_u, peak_v, 0.0f);
    }

    // Project boundary vertices onto base plane for crisp 3D base plane rendering
    PackedVector3Array base_boundary_3d;
    base_boundary_3d.resize(nv);
    for (int64_t i = 0; i < nv; ++i) {
        base_boundary_3d[i] = to_world(poly_uv_vec[size_t(i)].x, poly_uv_vec[size_t(i)].y, 0.0f);
    }

    const double s = std::max(1e-6, double(p_scale_factor));
    res["ok"] = true;
    res["volume"] = volume_raw * s * s * s;
    res["base_area"] = projected_area * s * s;
    res["projected_area"] = projected_area * s * s;
    res["fitted_area"] = fitted_plane_area * s * s;
    res["surface_area"] = surface_area_raw * s * s;
    res["perimeter"] = perim * s;
    res["max_height"] = double(max_height_raw) * s;
    res["mean_height"] = mean_height_raw * s;
    res["max_height_raw"] = max_height_raw;
    res["peak_world_pos"] = peak_world_pos;
    res["peak_base_pos"] = peak_base_pos;
    res["base_origin"] = origin;
    res["base_normal"] = normal;
    res["base_u"] = u;
    res["base_v"] = v;
    res["base_boundary_3d"] = base_boundary_3d;
    res["poly_uv"] = poly_uv_out;
    res["poly_bounds_uv"] = Vector4(min_u, min_v, max_u, max_v);
    res["grid_line_positions"] = grid_lines;
    res["grid_tri_positions"] = grid_tris;
    res["grid_tri_heights"] = grid_tri_h;
    res["inside_point_count"] = inside_point_count;
    // Backward-compatible keys
    res["grid_size"] = nx;
    res["grid_ny"] = ny;
    res["grid_min"] = Vector2(min_u, min_v);
    res["grid_max"] = Vector2(max_u, max_v);
    res["base_plane"] = normal;
    res["heightmap"] = out_hmap;
    return res;
}

PackedVector3Array SplatAlgorithms::smart_snap_polygon_to_edges(
    const Ref<SplatEditSession> &p_session,
    const PackedVector3Array &p_polygon_world,
    int32_t p_target_vertex_count) {

    const int64_t nv = p_polygon_world.size();
    if (p_session.is_null() || !p_session->has_asset() || nv < 3) {
        return p_polygon_world;
    }

    // 1:1 V1.9 geometry-engine.js:520-695 smartSnapPolygonToEdges
    MeasurePlaneFrame plane = fit_measure_plane_pca(p_polygon_world);
    const Vector3 origin = plane.origin;
    const Vector3 normal = plane.normal;
    const Vector3 u = plane.u;
    const Vector3 v = plane.v;

    // 1. Uniform arc-length resampling along closed coarse polygon
    std::vector<double> cum_len(size_t(nv) + 1u, 0.0);
    double total_perim = 0.0;
    for (int64_t i = 0; i < nv; ++i) {
        total_perim += double(p_polygon_world[i].distance_to(p_polygon_world[(i + 1) % nv]));
        cum_len[size_t(i + 1)] = total_perim;
    }
    if (total_perim < 1e-6) return p_polygon_world;

    const int N = std::max(18, std::min(44, int(p_target_vertex_count)));
    PackedVector3Array resampled;
    resampled.resize(N);
    for (int k = 0; k < N; ++k) {
        double target_d = (double(k) / double(N)) * total_perim;
        int64_t seg = 0;
        while (seg < nv - 1 && cum_len[size_t(seg + 1)] < target_d) seg++;
        double seg_len = std::max(1e-6, cum_len[size_t(seg + 1)] - cum_len[size_t(seg)]);
        float t = float(std::clamp((target_d - cum_len[size_t(seg)]) / seg_len, 0.0, 1.0));
        resampled[k] = p_polygon_world[seg].lerp(p_polygon_world[(seg + 1) % nv], t);
    }

    // Project resampled polygon into plane (u, v, h)
    struct UVH { float u, v, h; };
    std::vector<UVH> uv_pts(static_cast<size_t>(N));
    float min_u = 1e30f, max_u = -1e30f, min_v = 1e30f, max_v = -1e30f;
    for (int k = 0; k < N; ++k) {
        Vector3 d = resampled[k] - origin;
        uv_pts[size_t(k)] = { d.dot(u), d.dot(v), d.dot(normal) };
        min_u = std::min(min_u, uv_pts[size_t(k)].u); max_u = std::max(max_u, uv_pts[size_t(k)].u);
        min_v = std::min(min_v, uv_pts[size_t(k)].v); max_v = std::max(max_v, uv_pts[size_t(k)].v);
    }
    const float radius = std::max(0.05f, std::hypot(max_u - min_u, max_v - min_v) * 0.5f);
    const float search_half = radius * 0.18f;
    const float pad = search_half * 1.4f;

    // 2. Collect solid world-transformed cloud samples in padded local band around polygon
    auto asset = p_session->asset_ptr();
    const auto &state = p_session->state_vec();
    const uint32_t n = asset->point_count;
    ObjFastTable objs;
    objs.fill(p_session);

    const uint32_t stride = (n > 600000u) ? std::max(1u, n / 400000u) : 1u;
    const float g_min_u = min_u - pad, g_max_u = max_u + pad;
    const float g_min_v = min_v - pad, g_max_v = max_v + pad;
    const int grid_n = 40;
    const float g_step_u = std::max(1e-5f, (g_max_u - g_min_u) / float(grid_n));
    const float g_step_v = std::max(1e-5f, (g_max_v - g_min_v) / float(grid_n));

    std::vector<float> grid_h(size_t(grid_n * grid_n), 0.0f);
    std::vector<uint32_t> grid_cnt(size_t(grid_n * grid_n), 0u);
    uint32_t sample_count = 0u;

    for (uint32_t i = 0; i < n; i += stride) {
        uint32_t st = state[i];
        if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN)) continue;
        const auto &g = asset->geom[i];
        if (uint8_t(g.rgba8 >> 24u) < 90u) continue;
        uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
        if (!objs.vis[oid]) continue;

        Vector3 wp = transform_src_pt(g, objs.mats[oid], !objs.non_id[oid]);
        Vector3 d = wp - origin;
        float pu = d.dot(u);
        if (pu < g_min_u || pu > g_max_u) continue;
        float pv = d.dot(v);
        if (pv < g_min_v || pv > g_max_v) continue;
        float ph = d.dot(normal);
        if (std::fabs(ph) > radius * 2.5f) continue;

        int gx = std::clamp(int(std::floor((pu - g_min_u) / g_step_u)), 0, grid_n - 1);
        int gy = std::clamp(int(std::floor((pv - g_min_v) / g_step_v)), 0, grid_n - 1);
        size_t idx = size_t(gy * grid_n + gx);
        grid_h[idx] += ph;
        grid_cnt[idx]++;
        sample_count++;
    }

    if (sample_count < 30u) {
        return resampled;
    }

    for (size_t i = 0; i < size_t(grid_n * grid_n); ++i) {
        if (grid_cnt[i] > 0u) grid_h[i] /= float(grid_cnt[i]);
    }

    auto query_grid = [&](float qu, float qv, float &out_h, uint32_t &out_cnt) {
        int gx = std::clamp(int(std::floor((qu - g_min_u) / g_step_u)), 0, grid_n - 1);
        int gy = std::clamp(int(std::floor((qv - g_min_v) / g_step_v)), 0, grid_n - 1);
        size_t idx = size_t(gy * grid_n + gx);
        out_h = grid_h[idx];
        out_cnt = grid_cnt[idx];
    };

    // 3. Snap each resampled vertex along its perpendicular normal strip to maximum geometric edge energy
    std::vector<UVH> snapped_uv = uv_pts;
    constexpr int bins = 11;
    float strip_h[bins];
    float strip_occ[bins];

    for (int k = 0; k < N; ++k) {
        const UVH &prev = uv_pts[size_t((k - 1 + N) % N)];
        const UVH &cur = uv_pts[size_t(k)];
        const UVH &next = uv_pts[size_t((k + 1) % N)];
        float tx = next.u - prev.u;
        float ty = next.v - prev.v;
        float tl = std::hypot(tx, ty);
        if (tl < 1e-6f) tl = 1.0f;
        float perp_u = -ty / tl;
        float perp_v = tx / tl;

        for (int b = 0; b < bins; ++b) {
            float s = ((float(b) / float(bins - 1)) * 2.0f - 1.0f) * search_half;
            float qh = 0.0f;
            uint32_t qc = 0u;
            query_grid(cur.u + perp_u * s, cur.v + perp_v * s, qh, qc);
            strip_h[b] = qh;
            strip_occ[b] = (qc > 0u) ? 1.0f : 0.0f;
        }

        float best_score = -1.0f;
        float best_offset = 0.0f;
        float best_h = cur.h;
        for (int b = 1; b < bins - 1; ++b) {
            if (strip_occ[b] < 0.5f) continue;
            float grad = std::fabs(strip_h[b + 1] - strip_h[b - 1]);
            float curv = std::fabs(strip_h[b + 1] - 2.0f * strip_h[b] + strip_h[b - 1]);
            float occ_edge = std::fabs(strip_occ[b + 1] - strip_occ[b - 1]) * radius * 0.25f;
            float dist_penalty = 1.0f - 0.35f * std::fabs((float(b) / float(bins - 1)) * 2.0f - 1.0f);
            float score = (grad * 0.6f + curv * 1.4f + occ_edge) * dist_penalty;
            if (score > best_score) {
                best_score = score;
                best_offset = ((float(b) / float(bins - 1)) * 2.0f - 1.0f) * search_half;
                best_h = strip_h[b];
            }
        }
        if (best_score > 1e-4f) {
            snapped_uv[size_t(k)].u = cur.u + perp_u * best_offset;
            snapped_uv[size_t(k)].v = cur.v + perp_v * best_offset;
            snapped_uv[size_t(k)].h = best_h;
        }
    }

    // 4. Two-pass gentle Laplacian smoothing along closed contour + surface re-projection
    for (int pass = 0; pass < 2; ++pass) {
        std::vector<UVH> copy = snapped_uv;
        for (int k = 0; k < N; ++k) {
            const UVH &p0 = copy[size_t((k - 1 + N) % N)];
            const UVH &p1 = copy[size_t(k)];
            const UVH &p2 = copy[size_t((k + 1) % N)];
            snapped_uv[size_t(k)].u = p1.u * 0.55f + (p0.u + p2.u) * 0.225f;
            snapped_uv[size_t(k)].v = p1.v * 0.55f + (p0.v + p2.v) * 0.225f;
            float qh = 0.0f;
            uint32_t qc = 0u;
            query_grid(snapped_uv[size_t(k)].u, snapped_uv[size_t(k)].v, qh, qc);
            snapped_uv[size_t(k)].h = (qc > 0u) ? qh : (p1.h * 0.55f + (p0.h + p2.h) * 0.225f);
        }
    }

    PackedVector3Array out;
    out.resize(N);
    for (int k = 0; k < N; ++k) {
        out[k] = origin + u * snapped_uv[size_t(k)].u + v * snapped_uv[size_t(k)].v + normal * snapped_uv[size_t(k)].h;
    }
    return out;
}

bool SplatAlgorithms::evaluate_csg_cpu(
    const PackedInt32Array &p_prim_kinds,
    const PackedFloat32Array &p_inv_mats16,
    const PackedInt32Array &p_ops,
    const Vector3 &p_world_pos) {

    const int64_t prim_cnt = p_prim_kinds.size();
    const int64_t op_cnt = p_ops.size();
    if (prim_cnt <= 0 || op_cnt <= 0 || p_inv_mats16.size() < prim_cnt * 16) return false;

    bool st[16];
    int sp = 0;
    for (int64_t i = 0; i < op_cnt && i < 48; ++i) {
        int32_t packed = p_ops[i];
        int32_t op = packed & 3;
        if (op == 0) {
            int32_t idx = packed >> 2;
            if (idx >= 0 && idx < prim_cnt) {
                const float *m = p_inv_mats16.ptr() + idx * 16;
                float lx = m[0]*p_world_pos.x + m[4]*p_world_pos.y + m[8]*p_world_pos.z + m[12];
                float ly = m[1]*p_world_pos.x + m[5]*p_world_pos.y + m[9]*p_world_pos.z + m[13];
                float lz = m[2]*p_world_pos.x + m[6]*p_world_pos.y + m[10]*p_world_pos.z + m[14];
                int32_t kind = p_prim_kinds[idx];
                bool hit = false;
                if (kind == 0) hit = std::fabs(lx) <= 1.0f && std::fabs(ly) <= 1.0f && std::fabs(lz) <= 1.0f;
                else if (kind == 1) hit = (lx*lx + ly*ly + lz*lz) <= 1.0f;
                else hit = (lx*lx + lz*lz) <= 1.0f && std::fabs(ly) <= 1.0f;
                if (sp < 16) st[sp++] = hit;
            }
        } else if (sp >= 2) {
            bool b = st[--sp];
            bool a = st[--sp];
            if (op == 1) st[sp++] = a || b;
            else if (op == 2) st[sp++] = a && !b;
            else st[sp++] = a && b;
        }
    }
    return sp > 0 ? st[sp - 1] : false;
}

Dictionary SplatAlgorithms::get_thread_policy_info() {
    const uint32_t hw = splat::detect_hardware_threads();
    const uint32_t usable = splat::usable_worker_budget(hw);
    Dictionary d;
    d["hardware_threads"] = int32_t(hw);
    d["usable_worker_budget"] = int32_t(usable);
    d["reserved_ui_threads"] = int32_t(hw > usable ? (hw - usable) : 0u);
    d["compute_spatial_cap"] = int32_t(splat::kThreadCapComputeSpatial);
    d["bandwidth_scan_cap"] = int32_t(splat::kThreadCapBandwidthScan);
    d["strided_io_cap"] = int32_t(splat::kThreadCapStridedIO);
    d["voxel_shards"] = int32_t(splat::kVoxelSpatialShards);
    d["effective_compute_threads"] = int32_t(splat::pick_worker_threads(splat::AlgoThreadClass::COMPUTE_SPATIAL, 35000000u));
    d["effective_bandwidth_threads"] = int32_t(splat::pick_worker_threads(splat::AlgoThreadClass::BANDWIDTH_SCAN, 35000000u));
    d["effective_io_threads"] = int32_t(splat::pick_worker_threads(splat::AlgoThreadClass::STRIDED_IO, 35000000u));
    return d;
}

// ============================================================================
// M09b: Five-Stage Aerial 3DGS Sky Cleanup Engine
//   Stage 0: Density-Locked Core Scene Estimation + Complementary Virtual Camera Rig
//   Stage 1: Multi-View Hybrid 2D+3D Sky Probability (+ optional Apache-2.0 sky_seg.onnx)
//   Stage 2: Iterative Onion-Peeling Hide-and-Rerender (Transparent Sky-Color Backfill)
//   Stage 3: Pure 3D World Vertical Spikes & Giant Pale Fog Blobs (Exact World sigma_y / sigma_xz)
//   Stage 4: Rooftop White Halo Cap (HaloScore) & Conservative Far Horizon (HorizonScore)
// ============================================================================

namespace {

Transform3D sky_look_at(const Vector3 &eye, const Vector3 &target, const Vector3 &up_hint = Vector3(0.0f, 1.0f, 0.0f)) {
    Vector3 fwd = target - eye;
    if (fwd.length_squared() < 1e-8f) fwd = Vector3(0.0f, 0.0f, -1.0f);
    else fwd = fwd.normalized();
    Vector3 up = up_hint;
    if (std::fabs(fwd.dot(up)) > 0.992f) up = Vector3(1.0f, 0.0f, 0.0f);
    Vector3 right = fwd.cross(up).normalized();
    Vector3 true_up = right.cross(fwd).normalized();
    Basis b;
    b.set_column(0, right);
    b.set_column(1, true_up);
    b.set_column(2, -fwd);
    return Transform3D(b, eye);
}

inline void decode_splat_world_cov(
    const splat::SplatBaseGeom &g,
    const float m[16],
    bool non_id,
    float &out_sigma_y,
    float &out_sigma_xz,
    float &out_smax,
    float &out_smin,
    float &out_vert_align) {

    float sx = std::exp(std::clamp(splat::half_to_float(uint16_t(g.scale_xy_f16 & 0xFFFFu)), -14.0f, 8.0f));
    float sy = std::exp(std::clamp(splat::half_to_float(uint16_t(g.scale_xy_f16 >> 16)), -14.0f, 8.0f));
    float sz = std::exp(std::clamp(splat::half_to_float(uint16_t(g.scale_z_qw_f16 & 0xFFFFu)), -14.0f, 8.0f));
    float qw = splat::half_to_float(uint16_t(g.scale_z_qw_f16 >> 16));
    float qx = splat::half_to_float(uint16_t(g.quat_xy_f16 & 0xFFFFu));
    float qy = splat::half_to_float(uint16_t(g.quat_xy_f16 >> 16));
    float qz = splat::half_to_float(uint16_t(g.quat_z_shlabel & 0xFFFFu));
    float qlen = std::sqrt(qx*qx + qy*qy + qz*qz + qw*qw);
    if (qlen > 1e-6f) {
        float invq = 1.0f / qlen;
        qx *= invq; qy *= invq; qz *= invq; qw *= invq;
    } else {
        qx = 0.0f; qy = 0.0f; qz = 0.0f; qw = 1.0f;
    }
    float x2 = qx + qx, y2 = qy + qy, z2 = qz + qz;
    float xx = qx*x2, xy = qx*y2, xz = qx*z2;
    float yy = qy*y2, yz = qy*z2, zz = qz*z2;
    float wx = qw*x2, wy = qw*y2, wz = qw*z2;

    float cols[3][3] = {
        {(1.0f - (yy + zz)) * sx, (xy + wz) * sx, (xz - wy) * sx},
        {(xy - wz) * sy, (1.0f - (xx + zz)) * sy, (yz + wx) * sy},
        {(xz + wy) * sz, (yz - wx) * sz, (1.0f - (xx + yy)) * sz}
    };
    if (non_id) {
        for (int k = 0; k < 3; ++k) {
            float vx = cols[k][0], vy = cols[k][1], vz = cols[k][2];
            cols[k][0] = m[0]*vx + m[4]*vy + m[8]*vz;
            cols[k][1] = m[1]*vx + m[5]*vy + m[9]*vz;
            cols[k][2] = m[2]*vx + m[6]*vy + m[10]*vz;
        }
    }
    float vx2 = cols[0][0]*cols[0][0] + cols[1][0]*cols[1][0] + cols[2][0]*cols[2][0];
    float vy2 = cols[0][1]*cols[0][1] + cols[1][1]*cols[1][1] + cols[2][1]*cols[2][1];
    float vz2 = cols[0][2]*cols[0][2] + cols[1][2]*cols[1][2] + cols[2][2]*cols[2][2];
    out_sigma_y = std::sqrt(std::max(0.0f, vy2));
    out_sigma_xz = std::sqrt(std::max(0.0f, std::max(vx2, vz2)));

    float len0 = std::sqrt(cols[0][0]*cols[0][0] + cols[0][1]*cols[0][1] + cols[0][2]*cols[0][2]);
    float len1 = std::sqrt(cols[1][0]*cols[1][0] + cols[1][1]*cols[1][1] + cols[1][2]*cols[1][2]);
    float len2 = std::sqrt(cols[2][0]*cols[2][0] + cols[2][1]*cols[2][1] + cols[2][2]*cols[2][2]);
    int imax = 0;
    float lmax = len0;
    if (len1 > lmax) { lmax = len1; imax = 1; }
    if (len2 > lmax) { lmax = len2; imax = 2; }
    out_smax = lmax;
    out_smin = std::min({len0, len1, len2});
    out_vert_align = (lmax > 1e-6f) ? (std::fabs(cols[imax][1]) / lmax) : 0.0f;
}

inline float eval_sky_color_affinity(
    float r, float g, float b,
    float sky_r, float sky_g, float sky_b,
    float ray_sin_pitch,
    bool dark_sky_mode = false) {

    const float lum = 0.299f * r + 0.587f * g + 0.114f * b;
    const float maxc = std::max({r, g, b});
    const float minc = std::min({r, g, b});
    const float sat = (maxc > 1e-4f) ? ((maxc - minc) / maxc) : 0.0f;

    // 1. Distance to scene's own learned sky palette (handles daytime blue, overcast white, sunset warm, AND dark twilight/night skies!)
    float dr = r - sky_r, dg = g - sky_g, db = b - sky_b;
    float d_sky = std::sqrt(dr*dr + dg*dg + db*db);
    float pal_sim = std::clamp(1.0f - d_sky / 0.34f, 0.0f, 1.0f);

    // Dark/twilight sky mode (e.g. night/dusk or dark-background trained aerial 3DGS like 妖娆塞上):
    // Dark low-saturation sky dome pixels & dim twilight clouds ARE sky when pointing upward!
    float dark_sim = 0.0f;
    if (dark_sky_mode && ray_sin_pitch > 0.02f && lum <= 0.36f && sat <= 0.48f) {
        dark_sim = std::clamp(1.0f - lum / 0.42f, 0.35f, 0.92f);
    }

    // Hard photometric rejections ONLY for vegetation / ground-level dirt when NOT matching learned dark sky
    if (!dark_sky_mode && lum < 0.18f) return pal_sim * 0.45f;
    if (g > b + 0.075f && g > r + 0.025f && sat > 0.18f && ray_sin_pitch < 0.22f) return 0.02f; // green foliage near horizon
    if (r > b + 0.18f && lum < 0.65f && sat > 0.28f && ray_sin_pitch < 0.14f) return 0.04f;     // low warm earth/sandstone

    // 2. Clear/hazy blue-cyan sky prior
    float blue_sim = 0.0f;
    if (b >= r - 0.03f && b >= g - 0.05f && lum >= 0.24f) {
        float b_lead = std::clamp((b - r + 0.04f) * 2.8f, 0.0f, 1.0f);
        blue_sim = std::clamp(0.45f + 0.55f * b_lead, 0.0f, 1.0f) * std::clamp((lum - 0.20f) * 2.5f, 0.0f, 1.0f);
    }

    // 3. Overcast white / pale-grey cloud prior (low saturation + bright!)
    float cloud_sim = 0.0f;
    if (lum >= 0.42f && sat <= 0.28f) {
        float l_f = std::clamp((lum - 0.38f) / 0.34f, 0.0f, 1.0f);
        float s_f = std::clamp(1.0f - sat / 0.30f, 0.0f, 1.0f);
        cloud_sim = l_f * (0.45f + 0.55f * s_f);
    }

    // 4. Warm dusk / sunset / tinted cloud prior (when pointing well upward into open sky!)
    float sunset_sim = 0.0f;
    if (ray_sin_pitch > 0.06f && lum >= 0.22f && r >= g - 0.05f) {
        float up_f = std::clamp((ray_sin_pitch - 0.04f) / 0.16f, 0.0f, 1.0f);
        sunset_sim = 0.78f * up_f;
    }

    return std::max({pal_sim, dark_sim, blue_sim, cloud_sim, sunset_sim});
}

} // anonymous namespace

Dictionary SplatAlgorithms::plan_sky_cleanup_rig(
    const Ref<SplatEditSession> &p_session,
    int32_t p_view_count) {

    Dictionary out;
    out["ok"] = false;
    if (p_session.is_null() || !p_session->has_asset()) {
        out["error"] = "No asset loaded";
        return out;
    }

    algo_set_progress(0.03f, "Stage 0 · 估计航拍核心场景与天空壳层...");
    auto asset = p_session->asset_ptr();
    const auto &state = p_session->state_vec();
    const auto &extra_geom = p_session->extra_splats_vec();
    const auto &extra_state = p_session->extra_state_vec();
    const uint32_t n_base = asset->point_count;
    const uint32_t n_extra = uint32_t(std::min(extra_geom.size(), extra_state.size()));
    const uint32_t n_total = n_base + n_extra;
    if (n_total < 64u) {
        out["error"] = "Scene too small";
        return out;
    }

    ObjFastTable objs;
    objs.fill(p_session);

    // 1. Stratified sample up to ~200K active solid points in world space
    struct SkySample {
        float x, y, z, smax, r, g, b, a;
    };
    const uint32_t target_samples = 200000u;
    const uint32_t step = std::max<uint32_t>(1u, n_base / target_samples);
    std::vector<SkySample> samples;
    samples.reserve(std::min<size_t>(n_base / step + 16u, target_samples + 256u));

    for (uint32_t i = 0; i < n_base; i += step) {
        if ((i & 65535u) == 0u && algo_canceled()) {
            out["canceled"] = true;
            return out;
        }
        uint32_t st = state[i];
        if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN)) continue;
        uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
        if (!objs.vis[oid]) continue;
        const auto &g = asset->geom[i];
        uint32_t c = g.rgba8;
        float a = float((c >> 24u) & 0xFFu) / 255.0f;
        if (a < 0.18f) continue;
        Vector3 wp = transform_src_pt(g, objs.mats[oid], !objs.non_id[oid]);
        if (!std::isfinite(wp.x) || !std::isfinite(wp.y) || !std::isfinite(wp.z)) continue;
        float lsx = splat::half_to_float(uint16_t(g.scale_xy_f16 & 0xFFFFu));
        float lsy = splat::half_to_float(uint16_t(g.scale_xy_f16 >> 16));
        float lsz = splat::half_to_float(uint16_t(g.scale_z_qw_f16 & 0xFFFFu));
        float smax = std::exp(std::clamp(std::max({lsx, lsy, lsz}), -14.0f, 8.0f)) * objs.scale_mul[oid];
        samples.push_back({
            wp.x, wp.y, wp.z, smax,
            float(c & 0xFFu) / 255.0f,
            float((c >> 8u) & 0xFFu) / 255.0f,
            float((c >> 16u) & 0xFFu) / 255.0f,
            a
        });
    }
    if (samples.size() < 64u) {
        out["error"] = "Not enough visible points";
        return out;
    }

    // 2. Iteratively-trimmed median locks tightly onto the dense architectural / subject core!
    auto kth_val = [](std::vector<float> &v, float frac) -> float {
        if (v.empty()) return 0.0f;
        size_t k = std::min(v.size() - 1u, size_t(double(v.size()) * std::clamp(double(frac), 0.0, 1.0)));
        std::nth_element(v.begin(), v.begin() + k, v.end());
        return v[k];
    };

    std::vector<float> xs, ys, zs;
    xs.reserve(samples.size()); ys.reserve(samples.size()); zs.reserve(samples.size());
    for (const auto &s : samples) { xs.push_back(s.x); ys.push_back(s.y); zs.push_back(s.z); }
    float cx = kth_val(xs, 0.50f);
    float cz = kth_val(zs, 0.50f);

    std::vector<float> radii;
    radii.reserve(samples.size());
    for (int iter = 0; iter < 2; ++iter) {
        radii.clear();
        for (const auto &s : samples) {
            float dx = s.x - cx, dz = s.z - cz;
            radii.push_back(std::sqrt(dx*dx + dz*dz));
        }
        float r_trim = std::max(0.5f, kth_val(radii, 0.65f));
        xs.clear(); zs.clear();
        for (const auto &s : samples) {
            float dx = s.x - cx, dz = s.z - cz;
            if (dx*dx + dz*dz <= r_trim * r_trim) {
                xs.push_back(s.x);
                zs.push_back(s.z);
            }
        }
        if (xs.size() >= 32u) {
            cx = kth_val(xs, 0.50f);
            cz = kth_val(zs, 0.50f);
        }
    }

    radii.clear();
    for (const auto &s : samples) {
        float dx = s.x - cx, dz = s.z - cz;
        radii.push_back(std::sqrt(dx*dx + dz*dz));
    }
    const float r50 = std::max(0.15f, kth_val(radii, 0.50f));
    const float r82 = std::max(r50 * 1.15f, kth_val(radii, 0.82f));
    const float r96 = std::max(r82 * 1.05f, kth_val(radii, 0.96f));
    const float r99 = std::max(r96, kth_val(radii, 0.99f));
    const float core_radius = std::max({r82, r50 * 1.60f, 0.5f});

    // Core vertical profile & median detail splat scale
    std::vector<float> core_ys, core_scales;
    core_ys.reserve(samples.size());
    core_scales.reserve(samples.size());
    for (const auto &s : samples) {
        float dx = s.x - cx, dz = s.z - cz;
        if (dx*dx + dz*dz <= core_radius * core_radius) {
            core_ys.push_back(s.y);
            if (s.a >= 0.35f) core_scales.push_back(s.smax);
        }
    }
    if (core_ys.size() < 32u) {
        for (const auto &s : samples) { core_ys.push_back(s.y); core_scales.push_back(s.smax); }
    }
    const float ground_y = kth_val(core_ys, 0.12f);
    const float roof_y = kth_val(core_ys, 0.94f);
    const float bldg_height = std::max({roof_y - ground_y, core_radius * 0.10f, 0.35f});
    const float core_med_scale = std::max(1e-4f, kth_val(core_scales, 0.50f));

    // Aerial open-scene vs compact figurine detection
    uint32_t outer_high_cnt = 0u;
    std::vector<float> sky_rs, sky_gs, sky_bs;
    sky_rs.reserve(4096u); sky_gs.reserve(4096u); sky_bs.reserve(4096u);
    for (const auto &s : samples) {
        float r_xz = std::sqrt((s.x - cx)*(s.x - cx) + (s.z - cz)*(s.z - cz));
        bool is_outer = (r_xz > core_radius * 1.38f) || (s.y > ground_y + bldg_height * 1.55f);
        if (is_outer) outer_high_cnt++;
        bool is_sky_seed = (s.y > ground_y + bldg_height * 1.65f) ||
                           (r_xz > core_radius * 1.55f && s.y > ground_y + bldg_height * 0.45f);
        if (is_sky_seed) {
            float lum = 0.299f * s.r + 0.587f * s.g + 0.114f * s.b;
            if (lum >= 0.34f) {
                sky_rs.push_back(s.r); sky_gs.push_back(s.g); sky_bs.push_back(s.b);
            }
        }
    }
    const float extent_ratio = r96 / std::max(r50, 1e-4f);
    const float flatness_ratio = r82 / std::max(bldg_height, 1e-4f);
    const float outer_high_ratio = float(outer_high_cnt) / float(samples.size());
    const bool is_aerial = (extent_ratio >= 3.20f && flatness_ratio >= 1.15f) ||
                           (flatness_ratio >= 2.20f && outer_high_ratio >= 0.020f) ||
                           (extent_ratio >= 5.00f);

    Color sky_rgb(0.64f, 0.77f, 0.90f, 1.0f);
    if (sky_rs.size() >= 24u) {
        sky_rgb = Color(kth_val(sky_rs, 0.50f), kth_val(sky_gs, 0.50f), kth_val(sky_bs, 0.50f), 1.0f);
    }

    // 3. Build Complementary Virtual Camera Rig
    const int32_t vc = std::clamp(p_view_count, 8, 18);
    const float z_near = std::clamp(core_radius * 0.004f, 0.04f, 2.0f);
    const float z_far = std::max({r99 * 6.0f, core_radius * 24.0f, 250.0f});
    const Projection persp_std = Projection::create_perspective(76.0f, 1.0f, z_near, z_far);
    const Projection persp_zen = Projection::create_perspective(94.0f, 1.0f, z_near, z_far);

    Array views;
    if (is_aerial) {
        const int n_low = std::max(4, vc / 2);          // 6 low-altitude upward cameras (rooftop halos + archways + overhead floaters)
        const int n_mid = std::max(3, vc - n_low - 1);  // 5 mid-altitude perimeter outward cameras (horizon + distant sky blobs)
        const float y_low = ground_y + std::clamp(bldg_height * 0.22f, core_radius * 0.025f, bldg_height * 0.42f);
        const float y_mid = ground_y + bldg_height * 1.15f;
        const float r_low = core_radius * 0.22f;
        const float r_mid = core_radius * 0.85f;
        const float look_d = std::max(core_radius * 2.0f, 10.0f);

        // Group A: Low-altitude outward / upward (+22 deg, 76 deg FOV) -> exposes building rooflines & overhead starry floaters!
        const float pitch_low = float(22.0 * kPi / 180.0);
        for (int k = 0; k < n_low; ++k) {
            float az = float(2.0 * kPi * double(k) / double(n_low));
            float ca = std::cos(az), sa = std::sin(az);
            Vector3 eye(cx + ca * r_low, y_low, cz + sa * r_low);
            Vector3 dir(ca * std::cos(pitch_low), std::sin(pitch_low), sa * std::cos(pitch_low));
            Dictionary vd;
            vd["xform"] = sky_look_at(eye, eye + dir * look_d);
            vd["proj"] = persp_std;
            vd["fov_deg"] = 76.0f;
            vd["kind"] = "low_upward";
            vd["elevation_deg"] = 22.0f;
            vd["weight"] = 1.15f;
            views.push_back(vd);
        }

        // Group B: Mid-altitude perimeter outward (+12 deg, 76 deg FOV) -> catches giant outer sky/cloud blobs & horizon!
        const float pitch_mid = float(12.0 * kPi / 180.0);
        for (int k = 0; k < n_mid; ++k) {
            float az = float(2.0 * kPi * (double(k) + 0.5) / double(n_mid));
            float ca = std::cos(az), sa = std::sin(az);
            Vector3 eye(cx + ca * r_mid, y_mid, cz + sa * r_mid);
            Vector3 dir(ca * std::cos(pitch_mid), std::sin(pitch_mid), sa * std::cos(pitch_mid));
            Dictionary vd;
            vd["xform"] = sky_look_at(eye, eye + dir * look_d);
            vd["proj"] = persp_std;
            vd["fov_deg"] = 76.0f;
            vd["kind"] = "mid_perimeter";
            vd["elevation_deg"] = 12.0f;
            vd["weight"] = 1.05f;
            views.push_back(vd);
        }

        // Group C: Overhead Zenith camera (+78 deg, 94 deg wide FOV) -> 100% overhead sky dome & starry floaters!
        {
            float pitch_zen = float(78.0 * kPi / 180.0);
            Vector3 eye(cx, ground_y + bldg_height * 0.30f, cz);
            Vector3 dir(std::cos(pitch_zen), std::sin(pitch_zen), 0.0f);
            Dictionary vd;
            vd["xform"] = sky_look_at(eye, eye + dir * look_d);
            vd["proj"] = persp_zen;
            vd["fov_deg"] = 94.0f;
            vd["kind"] = "zenith";
            vd["elevation_deg"] = 78.0f;
            vd["weight"] = 1.35f;
            views.push_back(vd);
        }
    } else {
        // Bounded compact object guard (e.g. Miku figurine): inward horizontal cameras from outside -> never nukes subject!
        const Vector3 ctr(cx, ground_y + bldg_height * 0.5f, cz);
        const float r_out = core_radius * 2.1f;
        for (int k = 0; k < 6; ++k) {
            float az = float(2.0 * kPi * double(k) / 6.0);
            Vector3 eye(cx + std::cos(az) * r_out, ctr.y + bldg_height * 0.15f, cz + std::sin(az) * r_out);
            Dictionary vd;
            vd["xform"] = sky_look_at(eye, ctr);
            vd["proj"] = persp_std;
            vd["fov_deg"] = 68.0f;
            vd["kind"] = "inward_guard";
            vd["elevation_deg"] = 5.0f;
            vd["weight"] = 1.0f;
            views.push_back(vd);
        }
    }

    // 4. Initialize per-session vote staging buffers (freed on finalize/cancel)
    auto &stg = p_session->mutable_sky_staging();
    stg.clear_and_shrink();
    stg.active = true;
    stg.point_count = n_total;
    stg.sky_votes.assign(n_total, 0.0f);
    stg.fg_votes.assign(n_total, 0.0f);
    stg.border_touch.assign(n_total, 0u);
    stg.peeled_mask.assign(n_total, 0u);
    stg.learned_sky_rgb = sky_rgb;
    stg.sky_rgb_learned = (sky_rs.size() >= 24u);

    out["ok"] = true;
    out["is_aerial"] = is_aerial;
    out["core_center"] = Vector3(cx, ground_y, cz);
    out["core_radius"] = core_radius;
    out["ground_y"] = ground_y;
    out["bldg_height"] = bldg_height;
    out["core_med_scale"] = core_med_scale;
    out["r50"] = r50;
    out["r82"] = r82;
    out["r96"] = r96;
    out["extent_ratio"] = extent_ratio;
    out["flatness_ratio"] = flatness_ratio;
    out["outer_high_ratio"] = outer_high_ratio;
    out["sky_rgb"] = sky_rgb;
    out["views"] = views;
    out["point_count"] = int64_t(n_total);
    return out;
}

Dictionary SplatAlgorithms::process_sky_cleanup_round(
    const Ref<SplatEditSession> &p_session,
    const Dictionary &p_plan,
    const Array &p_captures,
    int32_t p_round_idx) {

    Dictionary out;
    out["ok"] = false;
    if (p_session.is_null() || !p_session->has_asset() || p_captures.is_empty()) {
        out["error"] = "Invalid session or empty captures";
        return out;
    }

    auto &stg = p_session->mutable_sky_staging();
    auto asset = p_session->asset_ptr();
    const auto &state = p_session->state_vec();
    const auto &extra_geom = p_session->extra_splats_vec();
    const auto &extra_state = p_session->extra_state_vec();
    const uint32_t n_base = asset->point_count;
    const uint32_t n_extra = uint32_t(std::min(extra_geom.size(), extra_state.size()));
    const uint32_t n_total = n_base + n_extra;
    if (!stg.active || stg.point_count != n_total) {
        out["error"] = "Sky staging not initialized";
        return out;
    }

    const bool is_aerial = bool(p_plan.get("is_aerial", true));
    const Vector3 core_ctr = p_plan.get("core_center", Vector3());
    const float core_radius = std::max(0.25f, float(p_plan.get("core_radius", 5.0f)));
    const float ground_y = float(p_plan.get("ground_y", 0.0f));
    const float bldg_height = std::max(0.25f, float(p_plan.get("bldg_height", 3.0f)));
    const float core_med_scale = std::max(1e-4f, float(p_plan.get("core_med_scale", 0.05f)));

    ObjFastTable objs;
    objs.fill(p_session);

    auto get_geom_at = [&](uint32_t i) -> const splat::SplatBaseGeom & {
        return (i < n_base) ? asset->geom[i] : extra_geom[i - n_base];
    };
    auto get_state_at_loc = [&](uint32_t i) -> uint32_t {
        return (i < n_base) ? state[i] : extra_state[i - n_base];
    };

    struct PreparedView {
        int32_t w = 0, h = 0;
        float weight = 1.0f;
        float vp_m[16] = {};
        float y_sign = 1.0f;
        Vector3 cam_pos;
        Vector3 cam_fwd;
        bool valid = false;
        bool used_onnx = false;
        std::vector<float> p_sky;      // [0..1] per pixel
        std::vector<float> fg_depth;   // min foreground depth in 3x3 window (1e9 if none)
        std::vector<uint8_t> is_border; // 1 = 2px sky-foreground silhouette border
        std::vector<uint32_t> pick_ids;
    };

    const int num_caps = int(p_captures.size());
    std::vector<PreparedView> pviews;
    pviews.resize(static_cast<size_t>(num_caps));

    // Round 0: Refine learned sky RGB palette directly from rendered upper/distant sky pixels!
    if (p_round_idx == 0) {
        double sr = 0.0, sg = 0.0, sb = 0.0;
        uint64_t scnt = 0u;
        for (int vi = 0; vi < num_caps; ++vi) {
            Dictionary cd = p_captures[vi];
            Ref<Image> img = cd.get("image", Variant());
            PackedByteArray pids = cd.get("pick_ids", PackedByteArray());
            int32_t pw = int32_t(cd.get("pick_w", 0));
            int32_t ph = int32_t(cd.get("pick_h", 0));
            if (img.is_null() || img->is_empty() || pw <= 0 || ph <= 0) continue;
            if (img->get_format() != Image::FORMAT_RGBA8) img->convert(Image::FORMAT_RGBA8);
            const int32_t iw = img->get_width(), ih = img->get_height();
            if (iw != pw || ih != ph || size_t(pids.size()) < size_t(pw) * size_t(ph) * 4u) continue;
            PackedByteArray rgba = img->get_data();
            const uint8_t *rp = rgba.ptr();
            const uint32_t *pp = reinterpret_cast<const uint32_t *>(pids.ptr());
            const int32_t y_lim = std::max(8, (ih * 42) / 100);
            for (int32_t y = 0; y < y_lim; y += 2) {
                for (int32_t x = 0; x < iw; x += 2) {
                    size_t idx = size_t(y) * size_t(iw) + size_t(x);
                    if (rp[idx * 4u + 3u] < 45u) continue;
                    uint32_t id1 = pp[idx];
                    if (id1 == 0u || id1 - 1u >= n_total) continue;
                    uint32_t si = id1 - 1u;
                    uint32_t st = get_state_at_loc(si);
                    uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
                    Vector3 wp = transform_src_pt(get_geom_at(si), objs.mats[oid], !objs.non_id[oid]);
                    float r_xz = std::sqrt((wp.x - core_ctr.x)*(wp.x - core_ctr.x) + (wp.z - core_ctr.z)*(wp.z - core_ctr.z));
                    if (wp.y > ground_y + bldg_height * 1.45f || (r_xz > core_radius * 1.45f && wp.y > ground_y + bldg_height * 0.40f)) {
                        float r = float(rp[idx * 4u + 0u]) / 255.0f;
                        float g = float(rp[idx * 4u + 1u]) / 255.0f;
                        float b = float(rp[idx * 4u + 2u]) / 255.0f;
                        sr += r; sg += g; sb += b; scnt++;
                    }
                }
            }
        }
        if (scnt >= 120u) {
            stg.learned_sky_rgb = Color(float(sr / double(scnt)), float(sg / double(scnt)), float(sb / double(scnt)), 1.0f);
            stg.sky_rgb_learned = true;
        }
    }

    const float sky_r = stg.learned_sky_rgb.r;
    const float sky_g = stg.learned_sky_rgb.g;
    const float sky_b = stg.learned_sky_rgb.b;
    const float learned_sky_lum = 0.299f * sky_r + 0.587f * sky_g + 0.114f * sky_b;
    const bool dark_sky_mode = stg.sky_rgb_learned && (learned_sky_lum < 0.34f);

    // Extract raw capture bytes on main thread / before parallel per-view segmentation (avoids Godot COW races)
    struct RawCap {
        Transform3D xform;
        Projection proj;
        float fov_deg = 68.0f;
        float weight = 1.0f;
        int32_t w = 0, h = 0;
        std::vector<uint8_t> rgba;
        std::vector<uint32_t> pick;
        std::vector<uint8_t> onnx_l8;
        bool ok = false;
    };
    std::vector<RawCap> rcaps;
    rcaps.resize(static_cast<size_t>(num_caps));
    for (int vi = 0; vi < num_caps; ++vi) {
        Dictionary cd = p_captures[vi];
        Ref<Image> img = cd.get("image", Variant());
        PackedByteArray pids = cd.get("pick_ids", PackedByteArray());
        int32_t pw = int32_t(cd.get("pick_w", 0));
        int32_t ph = int32_t(cd.get("pick_h", 0));
        if (img.is_null() || img->is_empty() || pw <= 0 || ph <= 0) continue;
        Ref<Image> img_c = img;
        if (img_c->get_format() != Image::FORMAT_RGBA8) {
            img_c = img->duplicate();
            img_c->convert(Image::FORMAT_RGBA8);
        }
        if (img_c->get_width() != pw || img_c->get_height() != ph) {
            img_c = img_c->duplicate();
            img_c->resize(pw, ph, Image::INTERPOLATE_BILINEAR);
        }
        const size_t pix = size_t(pw) * size_t(ph);
        if (size_t(pids.size()) < pix * 4u) continue;
        auto &rc = rcaps[size_t(vi)];
        rc.xform = cd.get("xform", Transform3D());
        rc.proj = cd.get("proj", Projection());
        rc.fov_deg = float(cd.get("fov_deg", 68.0f));
        rc.weight = float(cd.get("weight", 1.0f));
        rc.w = pw; rc.h = ph;
        PackedByteArray rb = img_c->get_data();
        rc.rgba.assign(rb.ptr(), rb.ptr() + pix * 4u);
        rc.pick.resize(pix);
        std::memcpy(rc.pick.data(), pids.ptr(), pix * 4u);
        Ref<Image> oimg = cd.get("onnx_prob", Variant());
        if (oimg.is_valid() && !oimg->is_empty()) {
            Ref<Image> oc = oimg;
            if (oc->get_format() != Image::FORMAT_L8 || oc->get_width() != pw || oc->get_height() != ph) {
                oc = oimg->duplicate();
                if (oc->get_format() != Image::FORMAT_L8) oc->convert(Image::FORMAT_L8);
                if (oc->get_width() != pw || oc->get_height() != ph) oc->resize(pw, ph, Image::INTERPOLATE_BILINEAR);
            }
            PackedByteArray ob = oc->get_data();
            if (size_t(ob.size()) >= pix) {
                rc.onnx_l8.assign(ob.ptr(), ob.ptr() + pix);
            }
        }
        rc.ok = true;
    }

    // Step 2B: Parallel per-view Hybrid 2D + 3D Sky Segmentation + Connected Flood-Fill + Depth-Cliff Guard!
    const uint32_t v_threads = splat::pick_worker_threads(splat::AlgoThreadClass::COMPUTE_SPATIAL, uint64_t(num_caps), 2u, 1u);
    auto seg_view = [&](int vi) {
        const auto &rc = rcaps[size_t(vi)];
        if (!rc.ok || algo_canceled()) return;
        auto &pv = pviews[size_t(vi)];
        pv.w = rc.w; pv.h = rc.h;
        pv.weight = rc.weight;
        pv.cam_pos = rc.xform.origin;
        pv.cam_fwd = -rc.xform.basis.get_column(2).normalized();
        pv.used_onnx = !rc.onnx_l8.empty();
        write_xf_proj_vp(rc.xform, rc.proj, pv.vp_m, pv.y_sign);
        pv.pick_ids = rc.pick;

        const int W = rc.w, H = rc.h;
        const size_t P = size_t(W) * size_t(H);
        const Vector3 c_right = rc.xform.basis.get_column(0).normalized();
        const Vector3 c_up = rc.xform.basis.get_column(1).normalized();
        const float tan_hy = std::tan(rc.fov_deg * 0.5f * float(kPi / 180.0));
        const float tan_hx = tan_hy * (float(W) / float(std::max(1, H)));

        std::vector<float> rgb_bf(P * 3u);
        std::vector<float> lum_buf(P);
        std::vector<float> sin_pitch(P);
        std::vector<float> cam_dist(P, 1e9f);
        std::vector<float> pt_rxz(P, 1e9f);
        std::vector<float> col_sky(P, 0.0f);
        std::vector<float> geo_sky(P, 0.0f);
        std::vector<float> aff(P, 0.0f);
        std::vector<uint8_t> is_void(P, 0u);
        std::vector<uint8_t> hard_fg(P, 0u);

        // Pass 1: Backfill transparent pixels (Alpha < 0.05) with learned sky color + extract 3D pixel priors
        for (int y = 0; y < H; ++y) {
            float ndc_y = 1.0f - (float(y) + 0.5f) / float(H) * 2.0f;
            for (int x = 0; x < W; ++x) {
                size_t idx = size_t(y) * size_t(W) + size_t(x);
                float ndc_x = (float(x) + 0.5f) / float(W) * 2.0f - 1.0f;
                Vector3 rdir = (c_right * (ndc_x * tan_hx) + c_up * (ndc_y * tan_hy) + pv.cam_fwd).normalized();
                sin_pitch[idx] = rdir.y;

                uint8_t a8 = rc.rgba[idx * 4u + 3u];
                uint32_t id1 = rc.pick[idx];
                bool vd = (a8 < 13u) || (id1 == 0u) || (id1 - 1u >= n_total);
                is_void[idx] = vd ? 1u : 0u;

                float r = vd ? sky_r : (float(rc.rgba[idx * 4u + 0u]) / 255.0f);
                float g = vd ? sky_g : (float(rc.rgba[idx * 4u + 1u]) / 255.0f);
                float b = vd ? sky_b : (float(rc.rgba[idx * 4u + 2u]) / 255.0f);
                rgb_bf[idx * 3u + 0u] = r;
                rgb_bf[idx * 3u + 1u] = g;
                rgb_bf[idx * 3u + 2u] = b;
                lum_buf[idx] = 0.299f * r + 0.587f * g + 0.114f * b;
                col_sky[idx] = vd ? 1.0f : eval_sky_color_affinity(r, g, b, sky_r, sky_g, sky_b, rdir.y, dark_sky_mode);

                if (vd) {
                    geo_sky[idx] = (rdir.y > -0.04f) ? 1.0f : 0.20f;
                    continue;
                }

                uint32_t si = id1 - 1u;
                uint32_t st = get_state_at_loc(si);
                uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
                const auto &gm = get_geom_at(si);
                Vector3 wp = transform_src_pt(gm, objs.mats[oid], !objs.non_id[oid]);
                float d_cam = (wp - pv.cam_pos).dot(pv.cam_fwd);
                if (d_cam < 0.01f) d_cam = (wp - pv.cam_pos).length();
                cam_dist[idx] = d_cam;

                float rxz = std::sqrt((wp.x - core_ctr.x)*(wp.x - core_ctr.x) + (wp.z - core_ctr.z)*(wp.z - core_ctr.z));
                pt_rxz[idx] = rxz;
                float lsx = splat::half_to_float(uint16_t(gm.scale_xy_f16 & 0xFFFFu));
                float lsy = splat::half_to_float(uint16_t(gm.scale_xy_f16 >> 16));
                float lsz = splat::half_to_float(uint16_t(gm.scale_z_qw_f16 & 0xFFFFu));
                float smax = std::exp(std::clamp(std::max({lsx, lsy, lsz}), -14.0f, 8.0f)) * objs.scale_mul[oid];
                float pt_a = float((gm.rgba8 >> 24u) & 0xFFu) / 255.0f;

                // Hard Foreground Veto: ground below horizon OR solid detail inside core building envelope!
                bool fg_v = false;
                if (rdir.y < -0.045f) fg_v = true;
                else if (!is_aerial && rxz < core_radius * 1.35f) fg_v = true;
                else if (is_aerial && rxz < core_radius * 1.08f && wp.y < ground_y + bldg_height * 1.05f &&
                         smax < core_med_scale * 5.5f && pt_a >= 0.32f) {
                    fg_v = true;
                }
                hard_fg[idx] = fg_v ? 1u : 0u;

                if (fg_v) {
                    geo_sky[idx] = 0.02f;
                } else if (wp.y > ground_y + bldg_height * 1.65f && rdir.y > 0.02f) {
                    geo_sky[idx] = 0.94f;
                } else if (rxz > core_radius * 1.55f && rdir.y > 0.04f && wp.y > ground_y + bldg_height * 0.30f) {
                    geo_sky[idx] = 0.88f;
                } else if (rxz > core_radius * 1.22f && wp.y > ground_y + bldg_height * 0.85f && rdir.y > 0.02f) {
                    geo_sky[idx] = 0.76f;
                } else if (wp.y > ground_y + bldg_height * 1.25f && rdir.y > 0.06f) {
                    geo_sky[idx] = 0.68f;
                } else {
                    geo_sky[idx] = 0.16f;
                }
            }
        }

        // Pass 2: Texture-aware affinity fusion (+ optional DirectML sky_seg.onnx!)
        for (int y = 0; y < H; ++y) {
            int y0 = std::max(0, y - 1), y1 = std::min(H - 1, y + 1);
            for (int x = 0; x < W; ++x) {
                size_t idx = size_t(y) * size_t(W) + size_t(x);
                if (is_void[idx]) {
                    aff[idx] = (sin_pitch[idx] > -0.03f) ? 1.0f : 0.12f;
                    continue;
                }
                if (hard_fg[idx]) {
                    aff[idx] = 0.04f;
                    continue;
                }
                int x0 = std::max(0, x - 1), x1 = std::min(W - 1, x + 1);
                float gx = lum_buf[size_t(y) * W + x1] - lum_buf[size_t(y) * W + x0];
                float gy = lum_buf[size_t(y1) * W + x] - lum_buf[size_t(y0) * W + x];
                float grad = std::sqrt(gx*gx + gy*gy);
                float smooth_pen = (grad > 0.18f) ? std::clamp((grad - 0.18f) * 1.1f, 0.0f, 0.28f) : 0.0f;

                // High-altitude / giant blurry outer-sky cloud blobs: 3D open-sky geometry dominates even for warm/dark clouds!
                float geo_w = (geo_sky[idx] >= 0.86f && grad < 0.08f) ? 0.78f : 0.62f;
                float hyb = geo_w * geo_sky[idx] + (1.0f - geo_w) * col_sky[idx] - smooth_pen;
                if (pv.used_onnx) {
                    float po = float(rc.onnx_l8[idx]) / 255.0f;
                    hyb = 0.55f * po + 0.45f * std::clamp(hyb, 0.0f, 1.0f);
                }
                aff[idx] = std::clamp(hyb, 0.0f, 1.0f);
            }
        }

        // Pass 3: Multi-source 4-connected sky flood-fill from top edge + void + far sky archway openings
        std::vector<uint8_t> visited(P, 0u);
        std::vector<uint32_t> q;
        q.reserve(P / 2u);
        for (int y = 0; y < H; ++y) {
            for (int x = 0; x < W; ++x) {
                size_t idx = size_t(y) * size_t(W) + size_t(x);
                if (hard_fg[idx]) continue;
                bool seed = false;
                if (y < 3 && (is_void[idx] || aff[idx] >= 0.46f)) seed = true;
                else if (is_void[idx] && sin_pitch[idx] > 0.0f) seed = true;
                else if (is_aerial && sin_pitch[idx] > 0.02f && pt_rxz[idx] > core_radius * 1.48f && aff[idx] >= 0.68f && col_sky[idx] >= 0.42f) seed = true;
                if (seed) {
                    visited[idx] = 1u;
                    q.push_back(uint32_t(idx));
                }
            }
        }

        static constexpr int kDx[4] = {-1, 1, 0, 0};
        static constexpr int kDy[4] = {0, 0, -1, 1};
        size_t head = 0u;
        while (head < q.size()) {
            uint32_t cur = q[head++];
            int cx_p = int(cur % uint32_t(W));
            int cy_p = int(cur / uint32_t(W));
            float d_cur = cam_dist[cur];
            for (int k = 0; k < 4; ++k) {
                int nx = cx_p + kDx[k], ny = cy_p + kDy[k];
                if (nx < 0 || nx >= W || ny < 0 || ny >= H) continue;
                size_t nidx = size_t(ny) * size_t(W) + size_t(nx);
                if (visited[nidx] || hard_fg[nidx]) continue;
                if (sin_pitch[nidx] < -0.03f) continue;
                if (!is_void[nidx]) {
                    bool clear_high_sky = (geo_sky[nidx] >= 0.85f && sin_pitch[nidx] > 0.05f);
                    if (aff[nidx] < 0.44f || (!clear_high_sky && col_sky[nidx] < 0.26f)) continue;
                    // Depth-cliff stop: never bleed from distant sky across a sharp jump onto a close core building!
                    if (d_cur > core_radius * 1.15f && cam_dist[nidx] < d_cur * 0.62f && pt_rxz[nidx] < core_radius * 1.12f) {
                        continue;
                    }
                }
                visited[nidx] = 1u;
                q.push_back(uint32_t(nidx));
            }
        }

        // Pass 4: Final p_sky, 2px silhouette border erosion, and 3x3 foreground depth occlusion buffer
        pv.p_sky.assign(P, 0.0f);
        pv.is_border.assign(P, 0u);
        pv.fg_depth.assign(P, 1e9f);

        for (size_t i = 0; i < P; ++i) {
            if (visited[i]) {
                pv.p_sky[i] = is_void[i] ? 1.0f : std::clamp(0.45f + 0.55f * aff[i], 0.56f, 1.0f);
            } else if (!hard_fg[i] && is_aerial && geo_sky[i] >= 0.86f && col_sky[i] >= 0.45f && sin_pitch[i] > 0.03f) {
                pv.p_sky[i] = 0.72f;
            } else {
                pv.p_sky[i] = std::min(0.22f, aff[i] * 0.35f);
            }
        }

        for (int y = 0; y < H; ++y) {
            for (int x = 0; x < W; ++x) {
                size_t idx = size_t(y) * size_t(W) + size_t(x);
                float min_fg = 1e9f;
                bool near_fg = false;
                for (int dy = -2; dy <= 2; ++dy) {
                    int ny = y + dy;
                    if (ny < 0 || ny >= H) continue;
                    for (int dx = -2; dx <= 2; ++dx) {
                        int nx = x + dx;
                        if (nx < 0 || nx >= W) continue;
                        size_t nidx = size_t(ny) * size_t(W) + size_t(nx);
                        if (pv.p_sky[nidx] <= 0.25f) {
                            near_fg = true;
                            if (std::abs(dx) <= 1 && std::abs(dy) <= 1 && !is_void[nidx]) {
                                min_fg = std::min(min_fg, cam_dist[nidx]);
                            }
                        }
                    }
                }
                pv.fg_depth[idx] = min_fg;
                if (pv.p_sky[idx] >= 0.55f && near_fg) {
                    pv.is_border[idx] = 1u;
                    pv.p_sky[idx] = std::min<float>(pv.p_sky[idx], 0.58f);
                }
            }
        }
        pv.valid = true;
    };

    if (v_threads > 1u && num_caps > 1) {
        std::vector<std::thread> ths;
        for (uint32_t t = 0; t < v_threads; ++t) {
            ths.emplace_back([&, t]() {
                for (int vi = int(t); vi < num_caps; vi += int(v_threads)) seg_view(vi);
            });
        }
        for (auto &th : ths) th.join();
    } else {
        for (int vi = 0; vi < num_caps; ++vi) seg_view(vi);
    }

    if (algo_canceled()) {
        out["canceled"] = true;
        return out;
    }

    // Collect valid prepared views & accumulate direct R32UI hits first
    std::vector<const PreparedView *> valid_views;
    valid_views.reserve(size_t(num_caps));
    for (const auto &pv : pviews) {
        if (!pv.valid) continue;
        valid_views.push_back(&pv);
        if (pv.used_onnx) stg.used_onnx = true;
        const size_t P = pv.pick_ids.size();
        for (size_t k = 0; k < P; ++k) {
            uint32_t id1 = pv.pick_ids[k];
            if (id1 == 0u || id1 - 1u >= n_total) continue;
            uint32_t si = id1 - 1u;
            if (stg.peeled_mask[si]) continue;
            float ps = pv.p_sky[k];
            if (ps >= 0.55f) {
                float w = pv.weight * (pv.is_border[k] ? 0.65f : 2.15f) * ps;
                stg.sky_votes[si] += w;
                if (pv.is_border[k]) stg.border_touch[si] = 1u;
            } else if (ps <= 0.25f) {
                stg.fg_votes[si] += pv.weight * 1.95f * (1.0f - ps);
            }
        }
    }

    // Step 2C: Single cache-hot parallel projection scan over ALL 34.87M splats across all views!
    // Catches multi-layer semi-transparent sky/clouds behind front layers while strictly respecting building occlusion!
    const uint32_t n_valid_v = uint32_t(valid_views.size());
    const uint32_t nt = splat::pick_worker_threads(splat::AlgoThreadClass::COMPUTE_SPATIAL, n_total, 65536u, 32768u);
    auto proj_worker = [&](uint32_t tid) {
        const uint32_t i0 = uint32_t((uint64_t(n_total) * tid) / nt);
        const uint32_t i1 = uint32_t((uint64_t(n_total) * (tid + 1u)) / nt);
        for (uint32_t i = i0; i < i1; ++i) {
            if ((i & 65535u) == 0u && algo_canceled()) return;
            if (stg.peeled_mask[i]) continue;
            uint32_t st = get_state_at_loc(i);
            if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN | splat::FLAG_LOCKED)) continue;
            uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
            if (!objs.vis[oid]) continue;

            const auto &gm = get_geom_at(i);
            Vector3 wp = transform_src_pt(gm, objs.mats[oid], !objs.non_id[oid]);

            float sv = 0.0f, fv = 0.0f;
            uint8_t bt = 0u;
            for (uint32_t vi = 0; vi < n_valid_v; ++vi) {
                const PreparedView *pv = valid_views[vi];
                const float *vp = pv->vp_m;
                float cw = vp[3]*wp.x + vp[7]*wp.y + vp[11]*wp.z + vp[15];
                if (cw <= 1e-4f) continue;
                float invw = 1.0f / cw;
                float nx = ((vp[0]*wp.x + vp[4]*wp.y + vp[8]*wp.z + vp[12]) * invw + 1.0f) * 0.5f;
                if (nx < 0.0f || nx >= 1.0f) continue;
                float ny = (1.0f - (vp[1]*wp.x + vp[5]*wp.y + vp[9]*wp.z + vp[13]) * invw * pv->y_sign) * 0.5f;
                if (ny < 0.0f || ny >= 1.0f) continue;

                int px = int(nx * float(pv->w));
                int py = int(ny * float(pv->h));
                size_t pidx = size_t(py) * size_t(pv->w) + size_t(px);
                float ps = pv->p_sky[pidx];
                if (ps >= 0.55f) {
                    uint8_t bd = pv->is_border[pidx];
                    sv += pv->weight * (bd ? 0.35f : 0.95f) * ps;
                    if (bd) bt = 1u;
                } else if (ps <= 0.25f) {
                    float fd = pv->fg_depth[pidx];
                    float d_cam = (wp - pv->cam_pos).dot(pv->cam_fwd);
                    // Occlusion guard: only cast foreground vote if splat is on/in-front of foreground surface!
                    if (d_cam > 0.0f && d_cam <= fd * 1.08f) {
                        fv += pv->weight * 0.90f * (1.0f - ps);
                    }
                }
            }
            if (sv > 0.0f) stg.sky_votes[i] += sv;
            if (fv > 0.0f) stg.fg_votes[i] += fv;
            if (bt) stg.border_touch[i] = 1u;
        }
    };
    if (nt > 1u) {
        std::vector<std::thread> ths;
        for (uint32_t t = 1u; t < nt; ++t) ths.emplace_back(proj_worker, t);
        proj_worker(0u);
        for (auto &th : ths) th.join();
    } else {
        proj_worker(0u);
    }

    if (algo_canceled()) {
        out["canceled"] = true;
        return out;
    }

    // Step 2D: Extract newly verified high-confidence sky points for Onion-Peeling Round N+1!
    std::vector<std::vector<int32_t>> per_peel(nt);
    auto peel_worker = [&](uint32_t tid) {
        const uint32_t i0 = uint32_t((uint64_t(n_total) * tid) / nt);
        const uint32_t i1 = uint32_t((uint64_t(n_total) * (tid + 1u)) / nt);
        auto &loc = per_peel[tid];
        for (uint32_t i = i0; i < i1; ++i) {
            if (stg.peeled_mask[i]) continue;
            uint32_t st = get_state_at_loc(i);
            if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN | splat::FLAG_LOCKED)) continue;
            float sv = stg.sky_votes[i];
            if (sv < (is_aerial ? 1.35f : 2.50f)) continue;
            float fv = stg.fg_votes[i];
            float ratio = sv / (sv + fv + 0.55f);
            if (ratio >= (is_aerial ? 0.72f : 0.84f)) {
                stg.peeled_mask[i] = 1u;
                loc.push_back(int32_t(i));
            }
        }
    };
    if (nt > 1u) {
        std::vector<std::thread> ths;
        for (uint32_t t = 1u; t < nt; ++t) ths.emplace_back(peel_worker, t);
        peel_worker(0u);
        for (auto &th : ths) th.join();
    } else {
        peel_worker(0u);
    }

    size_t peel_tot = 0u;
    for (const auto &v : per_peel) peel_tot += v.size();
    PackedInt32Array peel_pa;
    peel_pa.resize(int64_t(peel_tot));
    if (peel_tot > 0u) {
        int32_t *dst = peel_pa.ptrw();
        size_t off = 0u;
        for (const auto &v : per_peel) {
            if (!v.empty()) {
                std::memcpy(dst + off, v.data(), v.size() * sizeof(int32_t));
                off += v.size();
            }
        }
    }

    stg.total_views += int32_t(valid_views.size());
    stg.rounds_done = std::max(stg.rounds_done, p_round_idx + 1);

    out["ok"] = true;
    out["peel_indices"] = peel_pa;
    out["peel_count"] = int64_t(peel_tot);
    out["peel_ratio"] = double(peel_tot) / double(std::max<uint32_t>(1u, n_total));
    out["mean_sky_color"] = stg.learned_sky_rgb;
    out["valid_views"] = int32_t(valid_views.size());
    out["used_onnx"] = stg.used_onnx;
    return out;
}

Dictionary SplatAlgorithms::finalize_sky_cleanup_scores(
    const Ref<SplatEditSession> &p_session,
    const Dictionary &p_plan) {

    Dictionary out;
    out["ok"] = false;
    if (p_session.is_null() || !p_session->has_asset()) {
        out["error"] = "No asset loaded";
        return out;
    }

    auto &stg = p_session->mutable_sky_staging();
    auto asset = p_session->asset_ptr();
    const auto &state = p_session->state_vec();
    const auto &extra_geom = p_session->extra_splats_vec();
    const auto &extra_state = p_session->extra_state_vec();
    const uint32_t n_base = asset->point_count;
    const uint32_t n_extra = uint32_t(std::min(extra_geom.size(), extra_state.size()));
    const uint32_t n_total = n_base + n_extra;
    if (!stg.active || stg.point_count != n_total) {
        out["error"] = "Sky staging missing";
        return out;
    }

    algo_set_progress(0.76f, "Stage 3 · 3D 冲天尖刺、雾球与楼顶白帽评分...");

    const bool is_aerial = bool(p_plan.get("is_aerial", true));
    const Vector3 core_ctr = p_plan.get("core_center", Vector3());
    const float core_radius = std::max(0.25f, float(p_plan.get("core_radius", 5.0f)));
    const float ground_y = float(p_plan.get("ground_y", 0.0f));
    const float bldg_height = std::max(0.25f, float(p_plan.get("bldg_height", 3.0f)));
    const float core_med_scale = std::max(1e-4f, float(p_plan.get("core_med_scale", 0.05f)));
    const float sky_r = stg.learned_sky_rgb.r;
    const float sky_g = stg.learned_sky_rgb.g;
    const float sky_b = stg.learned_sky_rgb.b;

    ObjFastTable objs;
    objs.fill(p_session);

    auto get_geom_at = [&](uint32_t i) -> const splat::SplatBaseGeom & {
        return (i < n_base) ? asset->geom[i] : extra_geom[i - n_base];
    };
    auto get_state_at_loc = [&](uint32_t i) -> uint32_t {
        return (i < n_base) ? state[i] : extra_state[i - n_base];
    };

    // 1. Build Polar Radial Height Envelope (36 az x 14 rings) + Core Building Column Grid (128x128) in 1 fast pass!
    constexpr int kAzBins = 36;
    constexpr int kRadBins = 14; // rho in [0..3.5]
    constexpr int kColG = 128;
    const float col_half = core_radius * 1.55f;
    const float inv_col_span = float(kColG) / std::max(1e-3f, 2.0f * col_half);

    const uint32_t nt = splat::pick_worker_threads(splat::AlgoThreadClass::COMPUTE_SPATIAL, n_total, 65536u, 32768u);

    struct GridAcc {
        std::array<float, kAzBins * kRadBins> env_y_max;
        std::array<uint32_t, kAzBins * kRadBins> env_cnt;
        std::vector<float> col_max_y;
        std::vector<float> col_scale_sum;
        std::vector<uint32_t> col_cnt;
        GridAcc()
            : col_max_y(size_t(kColG * kColG), -1e9f),
              col_scale_sum(size_t(kColG * kColG), 0.0f),
              col_cnt(size_t(kColG * kColG), 0u) {
            env_y_max.fill(-1e9f);
            env_cnt.fill(0u);
        }
    };
    std::vector<GridAcc> per_g(nt);
    const uint32_t env_step = std::max<uint32_t>(1u, n_total / 2400000u);

    auto env_worker = [&](uint32_t tid) {
        const uint32_t i0 = uint32_t((uint64_t(n_total) * tid) / nt);
        const uint32_t i1 = uint32_t((uint64_t(n_total) * (tid + 1u)) / nt);
        auto &ga = per_g[tid];
        for (uint32_t i = i0; i < i1; i += env_step) {
            if ((i & 65535u) == 0u && algo_canceled()) return;
            uint32_t st = get_state_at_loc(i);
            if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN)) continue;
            float sv = stg.sky_votes[i], fv = stg.fg_votes[i];
            if (sv / (sv + fv + 0.6f) >= 0.38f) continue; // exclude sky points from structural envelope!
            uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
            if (!objs.vis[oid]) continue;
            const auto &gm = get_geom_at(i);
            float a = float((gm.rgba8 >> 24u) & 0xFFu) / 255.0f;
            if (a < 0.38f) continue;
            float lsx = splat::half_to_float(uint16_t(gm.scale_xy_f16 & 0xFFFFu));
            float lsy = splat::half_to_float(uint16_t(gm.scale_xy_f16 >> 16));
            float lsz = splat::half_to_float(uint16_t(gm.scale_z_qw_f16 & 0xFFFFu));
            float smax = std::exp(std::clamp(std::max({lsx, lsy, lsz}), -14.0f, 8.0f)) * objs.scale_mul[oid];
            if (smax > core_med_scale * 7.5f) continue; // exclude giant floaters/spikes from building roof envelope!

            Vector3 wp = transform_src_pt(gm, objs.mats[oid], !objs.non_id[oid]);
            float dx = wp.x - core_ctr.x, dz = wp.z - core_ctr.z;
            float rxz = std::sqrt(dx*dx + dz*dz);
            float rho = rxz / core_radius;
            int rb = std::clamp(int(rho * 4.0f), 0, kRadBins - 1);
            float ang = std::atan2(dz, dx);
            int ab = int(std::floor((ang + float(kPi)) / float(2.0 * kPi) * float(kAzBins))) % kAzBins;
            if (ab < 0) ab += kAzBins;
            int eidx = ab * kRadBins + rb;
            ga.env_cnt[size_t(eidx)]++;
            if (wp.y > ga.env_y_max[size_t(eidx)] && wp.y < ground_y + bldg_height * 2.2f) {
                ga.env_y_max[size_t(eidx)] = wp.y;
            }

            int gx = int(std::floor((dx + col_half) * inv_col_span));
            int gz = int(std::floor((dz + col_half) * inv_col_span));
            if (gx >= 0 && gx < kColG && gz >= 0 && gz < kColG) {
                size_t cidx = size_t(gz * kColG + gx);
                ga.col_cnt[cidx]++;
                ga.col_scale_sum[cidx] += smax;
                if (wp.y > ga.col_max_y[cidx] && wp.y < ground_y + bldg_height * 1.85f) {
                    ga.col_max_y[cidx] = wp.y;
                }
            }
        }
    };
    if (nt > 1u) {
        std::vector<std::thread> ths;
        for (uint32_t t = 1u; t < nt; ++t) ths.emplace_back(env_worker, t);
        env_worker(0u);
        for (auto &th : ths) th.join();
    } else {
        env_worker(0u);
    }

    if (algo_canceled()) {
        stg.clear_and_shrink();
        out["canceled"] = true;
        return out;
    }

    std::array<float, kAzBins * kRadBins> env_y;
    env_y.fill(ground_y + bldg_height * 0.65f);
    for (int k = 0; k < kAzBins * kRadBins; ++k) {
        float mx = -1e9f;
        uint32_t cnt = 0u;
        for (uint32_t t = 0; t < nt; ++t) {
            cnt += per_g[t].env_cnt[size_t(k)];
            if (per_g[t].env_y_max[size_t(k)] > mx) mx = per_g[t].env_y_max[size_t(k)];
        }
        if (cnt >= 4u && mx > -1e8f) env_y[size_t(k)] = mx;
    }

    std::vector<float> col_max_y(size_t(kColG * kColG), ground_y);
    std::vector<float> col_med_sc(size_t(kColG * kColG), core_med_scale);
    std::vector<uint8_t> col_valid(size_t(kColG * kColG), 0u);
    for (size_t c = 0; c < size_t(kColG * kColG); ++c) {
        uint32_t cnt = 0u;
        float sc_sum = 0.0f, mx = -1e9f;
        for (uint32_t t = 0; t < nt; ++t) {
            cnt += per_g[t].col_cnt[c];
            sc_sum += per_g[t].col_scale_sum[c];
            if (per_g[t].col_max_y[c] > mx) mx = per_g[t].col_max_y[c];
        }
        if (cnt >= 3u && mx > -1e8f) {
            col_max_y[c] = mx;
            col_med_sc[c] = std::max(core_med_scale * 0.5f, sc_sum / float(cnt));
            col_valid[c] = 1u;
        }
    }
    per_g.clear();

    // 2. Allocate compact 4 B/splat SkyCleanupCache and score ALL 34.87M splats across 4 semantic zones in 1 parallel pass!
    algo_set_progress(0.86f, "Stage 4 · 生成四通道实时无损天空评分缓存...");
    auto &cache = p_session->mutable_sky_cache();
    cache.clear_and_shrink();
    cache.point_count = n_total;
    cache.is_aerial = is_aerial;
    cache.used_onnx = stg.used_onnx;
    cache.core_center = core_ctr;
    cache.core_radius = core_radius;
    cache.ground_y = ground_y;
    cache.bldg_height = bldg_height;
    cache.core_med_scale = core_med_scale;
    cache.mean_sky_color = stg.learned_sky_rgb;
    cache.views_used = stg.total_views;
    cache.peel_rounds = stg.rounds_done;
    cache.sky_score.assign(n_total, 0u);
    cache.spike_score.assign(n_total, 0u);
    cache.halo_score.assign(n_total, 0u);
    cache.horizon_score.assign(n_total, 0u);

    auto score_worker = [&](uint32_t tid) {
        const uint32_t i0 = uint32_t((uint64_t(n_total) * tid) / nt);
        const uint32_t i1 = uint32_t((uint64_t(n_total) * (tid + 1u)) / nt);
        uint8_t *o_sky = cache.sky_score.data();
        uint8_t *o_spk = cache.spike_score.data();
        uint8_t *o_hal = cache.halo_score.data();
        uint8_t *o_hor = cache.horizon_score.data();

        for (uint32_t i = i0; i < i1; ++i) {
            if ((i & 65535u) == 0u && algo_canceled()) return;
            uint32_t st = get_state_at_loc(i);
            if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN | splat::FLAG_LOCKED)) continue;
            uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
            if (!objs.vis[oid]) continue;

            const auto &gm = get_geom_at(i);
            Vector3 wp = transform_src_pt(gm, objs.mats[oid], !objs.non_id[oid]);
            float dx = wp.x - core_ctr.x, dz = wp.z - core_ctr.z;
            float rxz = std::sqrt(dx*dx + dz*dz);
            float rho = rxz / core_radius;
            float elev_deg = float(std::atan2(double(wp.y - ground_y), double(std::max(rxz, 1e-3f))) * (180.0 / kPi));

            uint32_t c = gm.rgba8;
            float r = float(c & 0xFFu) / 255.0f;
            float g = float((c >> 8u) & 0xFFu) / 255.0f;
            float b = float((c >> 16u) & 0xFFu) / 255.0f;
            float alpha = float((c >> 24u) & 0xFFu) / 255.0f;
            float lum = 0.299f * r + 0.587f * g + 0.114f * b;
            float maxc = std::max({r, g, b}), minc = std::min({r, g, b});
            float sat = (maxc > 1e-4f) ? ((maxc - minc) / maxc) : 0.0f;
            const float sky_r_l = stg.learned_sky_rgb.r;
            const float sky_g_l = stg.learned_sky_rgb.g;
            const float sky_b_l = stg.learned_sky_rgb.b;
            const bool dark_sky_l = stg.sky_rgb_learned && ((0.299f * sky_r_l + 0.587f * sky_g_l + 0.114f * sky_b_l) < 0.34f);
            float col_aff = eval_sky_color_affinity(r, g, b, sky_r_l, sky_g_l, sky_b_l, (wp.y > ground_y) ? 0.22f : -0.1f, dark_sky_l);

            float sv = stg.sky_votes[i];
            float fv = stg.fg_votes[i];
            float p_mv = sv / (sv + fv + 0.65f);
            // Confidence ramp when total votes are very small
            float conf = std::clamp((sv + fv) * 0.70f, 0.0f, 1.0f);
            float sky_f = p_mv * (0.25f + 0.75f * conf);

            // Local polar envelope & building column lookup
            int rb = std::clamp(int(rho * 4.0f), 0, kRadBins - 1);
            int ab = int(std::floor((std::atan2(dz, dx) + float(kPi)) / float(2.0 * kPi) * float(kAzBins))) % kAzBins;
            if (ab < 0) ab += kAzBins;
            float loc_env_y = env_y[size_t(ab * kRadBins + rb)];

            float col_roof_y = loc_env_y;
            float col_sc_ref = core_med_scale;
            bool has_col = false;
            {
                int gx = int(std::floor((dx + col_half) * inv_col_span));
                int gz = int(std::floor((dz + col_half) * inv_col_span));
                if (gx >= 0 && gx < kColG && gz >= 0 && gz < kColG) {
                    size_t cidx = size_t(gz * kColG + gx);
                    if (col_valid[cidx]) {
                        col_roof_y = col_max_y[cidx];
                        col_sc_ref = col_med_sc[cidx];
                        has_col = true;
                    }
                }
            }

            // ---- Exact World Covariance for ALL Zones ----
            float sigma_y = 0.0f, sigma_xz = 0.0f, smax = 0.0f, smin = 0.0f, vert_align = 0.0f;
            decode_splat_world_cov(gm, objs.mats[oid], objs.non_id[oid], sigma_y, sigma_xz, smax, smin, vert_align);
            const float aspect_v = sigma_y / std::max(sigma_xz, 1e-5f);
            const float roundness = smin / std::max(smax, 1e-5f);
            const float scale_ratio = smax / core_med_scale;
            const float sy_ratio = sigma_y / core_med_scale;

            // ---- Zone 1: Multi-Layer Sky Dome + High-Altitude Independent Clouds & Floating Sky Specks (SkyScore) ----
            if (is_aerial) {
                // 1a. High-altitude overhead dome / disconnected cloud islands (catches sky/clouds of ANY color — dark twilight, sunset orange, grey, blue!)
                bool very_high = (wp.y > ground_y + bldg_height * 1.55f) && (wp.y > loc_env_y + bldg_height * 0.35f);
                bool far_upper_dome = (rho > 1.42f) && (elev_deg > 10.0f) && (wp.y > ground_y + bldg_height * 0.55f);
                // 1b. Detached mid-air starry specks / wisps floating clearly above the building/tree directly beneath them!
                bool floating_above_roof = has_col
                    ? (wp.y > col_roof_y + std::max(bldg_height * 0.30f, core_med_scale * 12.0f) && wp.y > ground_y + bldg_height * 0.92f)
                    : (wp.y > ground_y + bldg_height * 1.35f && rho < 1.55f);

                if (very_high && fv < 1.1f) {
                    sky_f = std::max(sky_f, 0.88f);
                } else if (far_upper_dome && fv < 1.1f && (col_aff >= 0.22f || scale_ratio >= 6.0f)) {
                    sky_f = std::max(sky_f, 0.84f);
                } else if (floating_above_roof && fv < 0.75f && (p_mv >= 0.28f || alpha < 0.72f || scale_ratio >= 3.0f)) {
                    sky_f = std::max(sky_f, 0.80f);
                }
                // Extra high-altitude pure outer sky shell (far above all buildings regardless of color/darkness!)
                if (wp.y > ground_y + bldg_height * 2.15f && fv < 0.65f) {
                    sky_f = std::max(sky_f, 0.94f);
                }
                // Giant blurred outer-sky cloud/dome cards floating in mid/far sky (any color: sunset red-brown, twilight grey, blue!)
                if (rho >= 1.15f && wp.y + sigma_y * 0.60f > loc_env_y + bldg_height * 0.15f && scale_ratio >= 10.0f && (elev_deg >= 4.5f || (rho >= 1.38f && scale_ratio >= 15.0f && sigma_y >= std::max(core_med_scale * 8.0f, bldg_height * 0.12f))) && fv < 1.5f) {
                    sky_f = std::max(sky_f, 0.90f);
                }
                // Strict core ground/building protection against false sky votes
                if (rho < 1.05f && wp.y <= col_roof_y + bldg_height * 0.12f && wp.y < ground_y + bldg_height * 1.05f && fv > sv * 1.25f) {
                    sky_f = std::min(sky_f, 0.14f);
                }
                if (wp.y < ground_y - bldg_height * 0.15f && rho < 1.35f) {
                    sky_f = std::min(sky_f, 0.08f);
                }
            } else {
                // Compact figurine / indoor scene guard: never destroy core object splats!
                if (rho < 1.45f) sky_f = std::min(sky_f, 0.12f);
            }
            o_sky[i] = uint8_t(std::clamp(std::lround(sky_f * 255.0f), 0L, 255L));

            // ---- Zone 3: Mid/Far Vertical Sky Spikes & Giant Floating Fog/Cloud Blobs (SpikeScore, Default AGGRESSIVE!) ----
            float spk_f = 0.0f;
            if (is_aerial && (rho >= 0.62f || wp.y > loc_env_y + bldg_height * 0.25f)) {
                // Flat horizontal ground / distant terrain disc immunity!
                bool flat_ground_disc = (aspect_v < 0.28f) && (wp.y <= loc_env_y + bldg_height * 0.30f);
                // Giant floating sky/cloud/fog blobs & far horizon-lobe clouds towering above skyline (ANY color: warm sunset, dark grey, pale white!)
                bool giant_sky_blob = (rho >= 0.95f) &&
                                      (wp.y + sigma_y * 0.65f > loc_env_y + bldg_height * 0.12f) &&
                                      (sigma_y >= std::max(core_med_scale * 7.5f, bldg_height * 0.10f)) &&
                                      (roundness >= 0.20f || aspect_v >= 0.38f) &&
                                      (elev_deg >= 3.5f || (rho >= 1.32f && scale_ratio >= 14.0f));
                if (!flat_ground_disc && giant_sky_blob && fv < 1.8f) {
                    float sz_b = std::clamp((sy_ratio - 6.0f) / 16.0f, 0.40f, 1.0f);
                    float r_b = std::clamp((rho - 0.90f) / 0.80f, 0.25f, 1.0f);
                    spk_f = std::max(spk_f, std::clamp(0.58f + 0.27f * sz_b + 0.15f * r_b, 0.0f, 1.0f));
                }
                // Far-zone protruding vertical needle spikes (even high-opacity stretched towers/streaks along far horizon!)
                bool far_vertical_needle = (rho >= 1.12f) && (vert_align >= 0.56f) && (aspect_v >= 1.05f) &&
                                           (sigma_y >= std::max(core_med_scale * 5.2f, bldg_height * 0.055f)) &&
                                           (wp.y + sigma_y * 0.75f > loc_env_y + bldg_height * 0.06f);
                if (!flat_ground_disc && far_vertical_needle) {
                    float sz_n = std::clamp((sy_ratio - 4.5f) / 10.0f, 0.35f, 1.0f);
                    float asp_n = std::clamp((aspect_v - 0.9f) / 2.2f, 0.25f, 1.0f);
                    spk_f = std::max(spk_f, std::clamp(0.62f + 0.23f * sz_n + 0.15f * asp_n, 0.0f, 1.0f));
                }
                if (!flat_ground_disc && alpha < 0.80f && (dark_sky_l || lum >= 0.26f) && (sat <= 0.45f || col_aff >= 0.42f)) {
                    // Shape A: Vertical Sky Spike (冲天尖刺)
                    bool shape_a = (vert_align >= 0.48f) && (aspect_v >= 0.52f) &&
                                   (sigma_y >= std::max(core_med_scale * 4.0f, bldg_height * 0.032f));
                    // Shape B: Giant Pale / Twilight Fog Blob (巨型浅灰/雾球)
                    bool shape_b = (roundness >= 0.25f) && (alpha < 0.76f) &&
                                   (sigma_y >= std::max(core_med_scale * 4.8f, bldg_height * 0.048f));
                    if (shape_a || shape_b) {
                        bool inside_core = (rho < 0.80f);
                        bool protrudes = (wp.y > loc_env_y + bldg_height * 0.18f) || (wp.y + sigma_y * 1.5f > loc_env_y + bldg_height * 0.35f);
                        if (inside_core) {
                            // Inside core: strictly protect buildings/poles/trees — only catch protruding translucent sky spikes!
                            if (protrudes && wp.y > ground_y + bldg_height * 0.65f && alpha < 0.62f && (sat < 0.32f || col_aff > 0.48f)) {
                                float sz_f = std::clamp((sy_ratio - 4.0f) / 14.0f, 0.0f, 1.0f);
                                spk_f = std::max(spk_f, 0.45f + 0.50f * sz_f);
                            }
                        } else {
                            // Mid & Far zone (rho >= 0.80): AGGRESSIVE ("宁错杀不放过")!
                            float dist_f = std::clamp((rho - 0.75f) / 0.70f, 0.15f, 1.0f);
                            float sz_f = std::clamp((sy_ratio - 3.5f) / 11.0f, 0.15f, 1.0f);
                            float op_f = std::clamp((0.84f - alpha) / 0.55f, 0.20f, 1.0f);
                            float col_f = std::max(col_aff, std::clamp(1.0f - sat / 0.45f, 0.0f, 1.0f));
                            float prot_b = protrudes ? 0.24f : (p_mv >= 0.14f ? 0.16f : 0.0f);
                            float cand = std::clamp(0.32f * sz_f + 0.26f * dist_f + 0.22f * col_f + 0.20f * op_f + prot_b, 0.0f, 1.0f);
                            spk_f = std::max(spk_f, cand);
                            // Giant vertical needle/blob in mid/far -> guaranteed strong hit!
                            if (sy_ratio >= 10.0f && rho >= 1.00f && alpha < 0.76f) {
                                spk_f = std::max(spk_f, 0.88f);
                            }
                        }
                    }
                }
            }
            o_spk[i] = uint8_t(std::clamp(std::lround(spk_f * 255.0f), 0L, 255L));

            // ---- Zone 2: Building Rooftop White Halo Cap (HaloScore) ----
            float hal_f = 0.0f;
            if (is_aerial && rho <= 1.48f && has_col) {
                bool near_sky_boundary = (stg.border_touch[i] != 0u) || (p_mv >= 0.16f && p_mv <= 0.80f);
                if (near_sky_boundary && lum >= 0.56f && (sat <= 0.28f || col_aff >= 0.58f)) {
                    bool on_roof = (wp.y >= col_roof_y - bldg_height * 0.16f);
                    float loc_sc_ratio = smax / std::max(col_sc_ref, 1e-4f);
                    if (on_roof && (loc_sc_ratio >= 1.65f || alpha < 0.66f)) {
                        float sc_f = std::clamp((loc_sc_ratio - 1.35f) / 3.5f, 0.0f, 1.0f);
                        float pale_f = std::clamp((lum - 0.52f) / 0.35f, 0.0f, 1.0f) * std::clamp(1.0f - sat / 0.30f, 0.2f, 1.0f);
                        float semi_f = std::clamp((0.85f - alpha) / 0.55f, 0.15f, 1.0f);
                        float bdr_b = stg.border_touch[i] ? 0.18f : 0.0f;
                        hal_f = std::clamp(0.36f * sc_f + 0.34f * std::max(pale_f, col_aff) + 0.20f * semi_f + bdr_b, 0.0f, 1.0f);
                    }
                }
            }
            o_hal[i] = uint8_t(std::clamp(std::lround(hal_f * 255.0f), 0L, 255L));

            // ---- Zone 4: Far Horizon Sky-Ground Glued Giant White Ellipsoids (HorizonScore, Default CONSERVATIVE!) ----
            float hor_f = 0.0f;
            if (is_aerial && rho >= 1.28f && elev_deg >= -6.0f && elev_deg <= 22.0f) {
                if (scale_ratio >= 4.2f && lum >= 0.48f && (sat <= 0.34f || col_aff >= 0.52f)) {
                    float dist_f = std::clamp((rho - 1.25f) / 1.15f, 0.0f, 1.0f);
                    float big_f = std::clamp((scale_ratio - 4.0f) / 16.0f, 0.0f, 1.0f);
                    float white_f = std::clamp((lum - 0.48f) / 0.38f, 0.0f, 1.0f) * std::clamp(1.0f - sat / 0.34f, 0.1f, 1.0f);
                    float op_f = std::clamp((0.88f - alpha) / 0.60f, 0.15f, 1.0f);
                    hor_f = std::clamp(0.32f * white_f + 0.28f * dist_f + 0.24f * big_f + 0.16f * op_f, 0.0f, 1.0f);
                    // Only blazing-white huge sky-skirt cards at very outer rim hit >0.76 (caught at conservative default!)
                    if (rho > 1.75f && lum > 0.74f && sat < 0.18f && alpha < 0.68f && scale_ratio > 8.0f) {
                        hor_f = std::max(hor_f, 0.84f);
                    }
                }
            }
            o_hor[i] = uint8_t(std::clamp(std::lround(hor_f * 255.0f), 0L, 255L));
        }
    };

    if (nt > 1u) {
        std::vector<std::thread> ths;
        for (uint32_t t = 1u; t < nt; ++t) ths.emplace_back(score_worker, t);
        score_worker(0u);
        for (auto &th : ths) th.join();
    } else {
        score_worker(0u);
    }

    // Free temporary vote staging buffers immediately!
    stg.clear_and_shrink();

    if (algo_canceled()) {
        cache.clear_and_shrink();
        out["canceled"] = true;
        return out;
    }

    cache.valid = true;
    algo_set_progress(1.0f, "天空分析完成");

    out["ok"] = true;
    out["is_aerial"] = cache.is_aerial;
    out["used_onnx"] = cache.used_onnx;
    out["views_used"] = cache.views_used;
    out["peel_rounds"] = cache.peel_rounds;
    out["mean_sky_color"] = cache.mean_sky_color;
    out["core_radius"] = cache.core_radius;
    out["ground_y"] = cache.ground_y;
    out["bldg_height"] = cache.bldg_height;
    out["cache_mb"] = double(n_total) * 4.0 / (1024.0 * 1024.0);
    return out;
}

// ============================================================================
// 4c-2. Post-Semantic Selection Refinement & Monochrome Closed-Shell Selection
// ============================================================================
namespace {

struct OKLabCol {
    float L = 0.0f;
    float a = 0.0f;
    float b = 0.0f;
};

inline float srgb_to_linear_fast(float c) {
    return (c <= 0.04045f) ? (c * (1.0f / 12.92f)) : std::pow((c + 0.055f) * (1.0f / 1.055f), 2.4f);
}

inline float linear_to_srgb_fast(float c) {
    c = std::clamp(c, 0.0f, 1.0f);
    return (c <= 0.0031308f) ? (c * 12.92f) : (1.055f * std::pow(c, 1.0f / 2.4f) - 0.055f);
}

inline OKLabCol rgba8_to_oklab(uint32_t rgba8) {
    float r = srgb_to_linear_fast(float(rgba8 & 0xFFu) * (1.0f / 255.0f));
    float g = srgb_to_linear_fast(float((rgba8 >> 8u) & 0xFFu) * (1.0f / 255.0f));
    float b = srgb_to_linear_fast(float((rgba8 >> 16u) & 0xFFu) * (1.0f / 255.0f));
    float l = 0.4122214708f * r + 0.5363325363f * g + 0.0514459929f * b;
    float m = 0.2119034982f * r + 0.6806995451f * g + 0.1073969566f * b;
    float s = 0.0883024619f * r + 0.2817188376f * g + 0.6299787005f * b;
    float l_ = std::cbrt(std::max(0.0f, l));
    float m_ = std::cbrt(std::max(0.0f, m));
    float s_ = std::cbrt(std::max(0.0f, s));
    return {
        0.2104542553f * l_ + 0.7936177850f * m_ - 0.0040720468f * s_,
        1.9779984951f * l_ - 2.4285922050f * m_ + 0.4505937099f * s_,
        0.0259040371f * l_ + 0.7827717662f * m_ - 0.8086757660f * s_
    };
}

inline Color oklab_to_srgb_color(const OKLabCol &c) {
    float l_ = c.L + 0.3963377774f * c.a + 0.2158037573f * c.b;
    float m_ = c.L - 0.1055613458f * c.a - 0.0638541728f * c.b;
    float s_ = c.L - 0.0894841775f * c.a - 1.2914855480f * c.b;
    float l = l_ * l_ * l_;
    float m = m_ * m_ * m_;
    float s = s_ * s_ * s_;
    float r = +4.0767416621f * l - 3.3077115913f * m + 0.2309699292f * s;
    float g = -1.2684380046f * l + 2.6097574011f * m - 0.3413193965f * s;
    float b = -0.0041960863f * l - 0.7034186147f * m + 1.7076147010f * s;
    return Color(linear_to_srgb_fast(r), linear_to_srgb_fast(g), linear_to_srgb_fast(b), 1.0f);
}

inline uint64_t pack_vox_key_signed(int32_t ix, int32_t iy, int32_t iz) {
    constexpr int64_t kBias = 1048576; // 2^20 -> supports [-1M, +1M] voxels safely
    uint64_t ux = uint64_t(std::clamp<int64_t>(int64_t(ix) + kBias, 0, 2097151));
    uint64_t uy = uint64_t(std::clamp<int64_t>(int64_t(iy) + kBias, 0, 2097151));
    uint64_t uz = uint64_t(std::clamp<int64_t>(int64_t(iz) + kBias, 0, 2097151));
    return (ux << 42u) | (uy << 21u) | uz;
}

inline float extract_splat_max_world_scale(const splat::SplatBaseGeom &g, float obj_scale) {
    float sx = std::exp(std::clamp(splat::half_to_float(uint16_t(g.scale_xy_f16 & 0xFFFFu)), -16.0f, 6.0f));
    float sy = std::exp(std::clamp(splat::half_to_float(uint16_t((g.scale_xy_f16 >> 16u) & 0xFFFFu)), -16.0f, 6.0f));
    float sz = std::exp(std::clamp(splat::half_to_float(uint16_t(g.scale_z_qw_f16 & 0xFFFFu)), -16.0f, 6.0f));
    return std::max(sx, std::max(sy, sz)) * obj_scale;
}

} // namespace

Dictionary SplatAlgorithms::refine_semantic_selection(
    const Ref<SplatEditSession> &p_session,
    const PackedInt32Array &p_base_indices,
    bool p_monochrome_mode,
    float p_tolerance,
    float p_color_tol,
    float p_search_radius_scale,
    bool p_fill_closed_interior,
    bool p_connected_only,
    const Dictionary &p_csg_dict) {

    const auto t_start = std::chrono::steady_clock::now();
    Dictionary out;
    out["ok"] = false;
    out["indices"] = PackedInt32Array();
    out["surface_count"] = 0;
    out["interior_count"] = 0;
    out["closed_shell_detected"] = false;
    out["dominant_color"] = Color(0.55f, 0.56f, 0.58f, 1.0f);
    out["base_radius"] = 0.5f;
    out["elapsed_ms"] = 0.0;

    if (p_session.is_null() || !p_session->has_asset()) return out;
    auto asset = p_session->asset_ptr();
    const auto &state = p_session->state_vec();
    const uint32_t n = asset->point_count;
    if (n == 0u || p_base_indices.is_empty()) return out;

    ObjFastTable objs;
    objs.fill(p_session);
    float obj_max_scale[64];
    for (uint32_t oi = 0; oi < 64u; ++oi) {
        if (!objs.non_id[oi]) {
            obj_max_scale[oi] = 1.0f;
        } else {
            const float *m = objs.mats[oi];
            float sx = std::sqrt(m[0] * m[0] + m[1] * m[1] + m[2] * m[2]);
            float sy = std::sqrt(m[4] * m[4] + m[5] * m[5] + m[6] * m[6]);
            float sz = std::sqrt(m[8] * m[8] + m[9] * m[9] + m[10] * m[10]);
            obj_max_scale[oi] = std::max(sx, std::max(sy, sz));
        }
    }
    CsgScopeEval csg;
    csg.init(p_csg_dict);

    // 1. Validate & gather base semantic selection points
    std::vector<uint8_t> is_base(static_cast<size_t>(n), 0u);
    std::vector<uint32_t> base_ids;
    std::vector<Vector3> base_pos;
    base_ids.reserve(size_t(p_base_indices.size()));
    base_pos.reserve(size_t(p_base_indices.size()));

    const int32_t *base_ptr = p_base_indices.ptr();
    for (int64_t i = 0; i < p_base_indices.size(); ++i) {
        int32_t raw = base_ptr[i];
        if (raw < 0 || uint32_t(raw) >= n) continue;
        uint32_t idx = uint32_t(raw);
        if (is_base[idx]) continue;
        uint32_t st = state[idx];
        if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN | splat::FLAG_LOCKED)) continue;
        uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
        if (!objs.vis[oid]) continue;
        Vector3 wp = transform_src_pt(asset->geom[idx], objs.mats[oid], !objs.non_id[oid]);
        if (!csg.allows(wp)) continue;
        is_base[idx] = 1u;
        base_ids.push_back(idx);
        base_pos.push_back(wp);
    }
    const size_t base_cnt = base_ids.size();
    if (base_cnt == 0u) return out;

    // 2. Robust trimmed 2%..98% bounds & characteristic radius of the base semantic selection
    std::vector<float> xs, ys, zs;
    const size_t q_step = std::max<size_t>(1u, base_cnt / 8192u);
    xs.reserve((base_cnt + q_step - 1u) / q_step);
    ys.reserve(xs.capacity());
    zs.reserve(xs.capacity());
    for (size_t i = 0; i < base_cnt; i += q_step) {
        xs.push_back(base_pos[i].x);
        ys.push_back(base_pos[i].y);
        zs.push_back(base_pos[i].z);
    }
    auto quantile_val = [](std::vector<float> &v, float q) -> float {
        if (v.empty()) return 0.0f;
        size_t k = std::min(v.size() - 1u, size_t(std::floor(q * float(v.size() - 1u))));
        std::nth_element(v.begin(), v.begin() + k, v.end());
        return v[k];
    };
    Vector3 core_min(quantile_val(xs, 0.02f), quantile_val(ys, 0.02f), quantile_val(zs, 0.02f));
    Vector3 core_max(quantile_val(xs, 0.98f), quantile_val(ys, 0.98f), quantile_val(zs, 0.98f));
    Vector3 tight_min(quantile_val(xs, 0.005f), quantile_val(ys, 0.005f), quantile_val(zs, 0.005f));
    Vector3 tight_max(quantile_val(xs, 0.995f), quantile_val(ys, 0.995f), quantile_val(zs, 0.995f));
    Vector3 core_ext = core_max - core_min;
    const float r_base = std::max(0.05f, 0.5f * core_ext.length());
    out["base_radius"] = r_base;

    // 3. Opacity-weighted OKLab dominant color extraction (3D smoothed histogram peak + 2-step Mean-Shift)
    constexpr int kBL = 12, kBa = 20, kBb = 20;
    std::vector<float> hist_w(size_t(kBL * kBa * kBb), 0.0f);
    std::vector<float> hist_L(size_t(kBL * kBa * kBb), 0.0f);
    std::vector<float> hist_a(size_t(kBL * kBa * kBb), 0.0f);
    std::vector<float> hist_b(size_t(kBL * kBa * kBb), 0.0f);

    struct ColSample { OKLabCol c; float w; };
    std::vector<ColSample> samples;
    const size_t col_step = std::max<size_t>(1u, base_cnt / 32768u);
    samples.reserve((base_cnt + col_step - 1u) / col_step);

    auto bin_of = [&](const OKLabCol &c) -> int {
        int bL = std::clamp(int(std::floor(c.L * float(kBL))), 0, kBL - 1);
        int ba = std::clamp(int(std::floor((c.a + 0.36f) / 0.72f * float(kBa))), 0, kBa - 1);
        int bb = std::clamp(int(std::floor((c.b + 0.36f) / 0.72f * float(kBb))), 0, kBb - 1);
        return (bL * kBa + ba) * kBb + bb;
    };

    for (size_t i = 0; i < base_cnt; i += col_step) {
        uint32_t rgba = asset->geom[base_ids[i]].rgba8;
        float a_op = float((rgba >> 24u) & 0xFFu) * (1.0f / 255.0f);
        float w = (a_op < 0.06f) ? (a_op * 0.25f) : std::clamp(a_op, 0.06f, 1.0f);
        OKLabCol lab = rgba8_to_oklab(rgba);
        samples.push_back({lab, w});
        int bi = bin_of(lab);
        hist_w[bi] += w;
        hist_L[bi] += lab.L * w;
        hist_a[bi] += lab.a * w;
        hist_b[bi] += lab.b * w;
    }

    // 3x3x3 Parzen-smoothed density peak in OKLab histogram
    int best_bin = 0;
    float best_dens = -1.0f;
    for (int iL = 0; iL < kBL; ++iL) {
        for (int ia = 0; ia < kBa; ++ia) {
            for (int ib = 0; ib < kBb; ++ib) {
                int cidx = (iL * kBa + ia) * kBb + ib;
                if (hist_w[cidx] <= 0.0f) continue;
                float acc = 0.0f;
                for (int dL = -1; dL <= 1; ++dL) {
                    int nL = iL + dL;
                    if (nL < 0 || nL >= kBL) continue;
                    for (int da = -1; da <= 1; ++da) {
                        int na = ia + da;
                        if (na < 0 || na >= kBa) continue;
                        for (int db = -1; db <= 1; ++db) {
                            int nb = ib + db;
                            if (nb < 0 || nb >= kBb) continue;
                            int m = std::abs(dL) + std::abs(da) + std::abs(db);
                            float kw = (m == 0) ? 4.0f : ((m == 1) ? 2.0f : ((m == 2) ? 1.0f : 0.5f));
                            acc += hist_w[(nL * kBa + na) * kBb + nb] * kw;
                        }
                    }
                }
                if (acc > best_dens) {
                    best_dens = acc;
                    best_bin = cidx;
                }
            }
        }
    }

    OKLabCol dom{0.5f, 0.0f, 0.0f};
    if (hist_w[best_bin] > 1e-6f) {
        float inv = 1.0f / hist_w[best_bin];
        dom = {hist_L[best_bin] * inv, hist_a[best_bin] * inv, hist_b[best_bin] * inv};
    }
    // 2 iterations of opacity-weighted Mean-Shift to lock onto exact dominant surface pigment
    constexpr float kMsRad2 = 0.115f * 0.115f;
    for (int iter = 0; iter < 2; ++iter) {
        float sw = 0.0f, sL = 0.0f, sa = 0.0f, sb = 0.0f;
        for (const auto &sp : samples) {
            float dL = (sp.c.L - dom.L) * 0.65f;
            float da = sp.c.a - dom.a;
            float db = sp.c.b - dom.b;
            if (dL * dL + da * da + db * db <= kMsRad2) {
                sw += sp.w;
                sL += sp.c.L * sp.w;
                sa += sp.c.a * sp.w;
                sb += sp.c.b * sp.w;
            }
        }
        if (sw > 1e-5f) {
            float inv = 1.0f / sw;
            dom = {sL * inv, sa * inv, sb * inv};
        }
    }
    Color dom_srgb = oklab_to_srgb_color(dom);
    out["dominant_color"] = dom_srgb;

    const float dom_C = std::sqrt(dom.a * dom.a + dom.b * dom.b);
    const bool dom_chromatic = (dom_C >= 0.042f);
    const float u_a = dom_chromatic ? (dom.a / dom_C) : 1.0f;
    const float u_b = dom_chromatic ? (dom.b / dom_C) : 0.0f;

    auto oklab_mono_dist = [&](const OKLabCol &c) -> float {
        if (dom_chromatic) {
            float dL = (c.L - dom.L) * 0.42f; // shadows & highlights tolerated ~2.4x
            float da = c.a - dom.a;
            float db = c.b - dom.b;
            float d_para = da * u_a + db * u_b;      // saturation shift along same hue
            float d_perp = -da * u_b + db * u_a;     // true hue deviation (strict!)
            float d = std::sqrt(dL * dL + (d_para * 0.85f) * (d_para * 0.85f) + (d_perp * 1.70f) * (d_perp * 1.70f));
            // Guard against neutral gray background sneaking into vivid chromatic targets
            if (dom_C >= 0.085f && c.L > 0.24f) {
                float c_C = std::sqrt(c.a * c.a + c.b * c.b);
                float min_C = dom_C * 0.28f;
                if (c_C < min_C) d += (min_C - c_C) * 1.45f;
            }
            return d;
        } else {
            float dL = (c.L - dom.L) * 0.72f;
            float da = (c.a - dom.a) * 2.15f;
            float db = (c.b - dom.b) * 2.15f;
            return std::sqrt(dL * dL + da * da + db * db);
        }
    };

    // Estimate characteristic point spacing & adaptive voxel size
    float base_vol = std::max(1e-5f,
        std::max(core_ext.x, r_base * 0.15f) *
        std::max(core_ext.y, r_base * 0.15f) *
        std::max(core_ext.z, r_base * 0.15f));
    float med_step = std::cbrt(base_vol / float(std::max<size_t>(base_cnt, 1u)));
    const float vox_sz = std::clamp(std::max(r_base * 0.052f, med_step * 2.6f), 0.012f, 0.18f);
    const float inv_vox = 1.0f / vox_sz;

    // 4. Spatial candidate pool (skipped for pure contraction in standard mode -> <1ms on 35M scenes!)
    const float reach_scale = std::clamp(p_search_radius_scale, 0.02f, 2.5f);
    const bool need_neighbor_scan = p_monochrome_mode || (p_tolerance > 0.005f);
    const float margin = need_neighbor_scan
        ? std::clamp(reach_scale * r_base * (p_monochrome_mode ? 1.0f : std::clamp(p_tolerance, 0.05f, 1.0f)), 0.04f, std::max(8.0f, r_base * 2.5f))
        : 0.0f;

    Vector3 exp_min = tight_min - Vector3(margin, margin, margin);
    Vector3 exp_max = tight_max + Vector3(margin, margin, margin);

    std::vector<uint32_t> cand_ids;
    std::vector<Vector3> cand_pos;
    std::vector<uint8_t> cand_is_base;
    std::vector<float> cand_scale;

    if (!need_neighbor_scan) {
        cand_ids = base_ids;
        cand_pos = base_pos;
        cand_is_base.assign(base_cnt, 1u);
        cand_scale.resize(base_cnt, vox_sz * 0.5f);
    } else {
        const uint32_t nt_scan = splat::pick_worker_threads(splat::AlgoThreadClass::BANDWIDTH_SCAN, n, 65536u, 16384u);
        std::vector<std::vector<uint32_t>> t_ids(nt_scan);
        std::vector<std::vector<Vector3>> t_pos(nt_scan);
        std::vector<std::vector<uint8_t>> t_base(nt_scan);
        std::vector<std::vector<float>> t_sc(nt_scan);

        auto scan_worker = [&](uint32_t tid) {
            uint32_t i0 = uint32_t((uint64_t(n) * tid) / nt_scan);
            uint32_t i1 = uint32_t((uint64_t(n) * (tid + 1u)) / nt_scan);
            auto &lids = t_ids[tid];
            auto &lpos = t_pos[tid];
            auto &lbase = t_base[tid];
            auto &lsc = t_sc[tid];
            for (uint32_t i = i0; i < i1; ++i) {
                if ((i & 65535u) == 0u && algo_canceled()) return;
                uint32_t st = state[i];
                if (st & (splat::FLAG_DELETED | splat::FLAG_HIDDEN | splat::FLAG_LOCKED)) continue;
                uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
                if (!objs.vis[oid]) continue;
                const auto &g = asset->geom[i];
                Vector3 wp = transform_src_pt(g, objs.mats[oid], !objs.non_id[oid]);
                bool bflag = (is_base[i] != 0u);
                if (!bflag) {
                    if (wp.x < exp_min.x || wp.x > exp_max.x ||
                        wp.y < exp_min.y || wp.y > exp_max.y ||
                        wp.z < exp_min.z || wp.z > exp_max.z) continue;
                }
                if (!csg.allows(wp)) continue;
                lids.push_back(i);
                lpos.push_back(wp);
                lbase.push_back(bflag ? 1u : 0u);
                lsc.push_back(extract_splat_max_world_scale(g, obj_max_scale[oid]));
            }
        };
        if (nt_scan > 1u) {
            std::vector<std::thread> ths;
            ths.reserve(nt_scan - 1u);
            for (uint32_t t = 1u; t < nt_scan; ++t) ths.emplace_back(scan_worker, t);
            scan_worker(0u);
            for (auto &th : ths) th.join();
        } else {
            scan_worker(0u);
        }
        if (algo_canceled()) { out["canceled"] = true; return out; }

        size_t tot_c = 0;
        for (uint32_t t = 0; t < nt_scan; ++t) tot_c += t_ids[t].size();
        cand_ids.reserve(tot_c);
        cand_pos.reserve(tot_c);
        cand_is_base.reserve(tot_c);
        cand_scale.reserve(tot_c);
        for (uint32_t t = 0; t < nt_scan; ++t) {
            cand_ids.insert(cand_ids.end(), t_ids[t].begin(), t_ids[t].end());
            cand_pos.insert(cand_pos.end(), t_pos[t].begin(), t_pos[t].end());
            cand_is_base.insert(cand_is_base.end(), t_base[t].begin(), t_base[t].end());
            cand_scale.insert(cand_scale.end(), t_sc[t].begin(), t_sc[t].end());
        }
    }

    const size_t cand_cnt = cand_ids.size();
    if (cand_cnt == 0u) return out;

    // ========================================================================
    // PATH A: MONOCHROME OBJECT SELECTION MODE (+ Closed-Shell Interior Fill)
    // ========================================================================
    if (p_monochrome_mode) {
        const float mono_tol = std::clamp(p_tolerance, 0.02f, 0.55f);
        std::vector<uint8_t> color_ok(cand_cnt, 0u);
        std::vector<float> color_dist(cand_cnt, 9.0f);

        const uint32_t nt_col = splat::pick_worker_threads(splat::AlgoThreadClass::COMPUTE_SPATIAL, cand_cnt, 16384u, 8192u);
        auto col_worker = [&](uint32_t tid) {
            size_t c0 = (cand_cnt * tid) / nt_col;
            size_t c1 = (cand_cnt * (tid + 1u)) / nt_col;
            for (size_t ci = c0; ci < c1; ++ci) {
                uint32_t rgba = asset->geom[cand_ids[ci]].rgba8;
                float a_op = float((rgba >> 24u) & 0xFFu) * (1.0f / 255.0f);
                if (!cand_is_base[ci] && a_op < 0.025f) continue; // ignore invisible stray mist
                float d = oklab_mono_dist(rgba8_to_oklab(rgba));
                color_dist[ci] = d;
                if (d <= mono_tol) color_ok[ci] = 1u;
            }
        };
        if (nt_col > 1u) {
            std::vector<std::thread> ths;
            ths.reserve(nt_col - 1u);
            for (uint32_t t = 1u; t < nt_col; ++t) ths.emplace_back(col_worker, t);
            col_worker(0u);
            for (auto &th : ths) th.join();
        } else {
            col_worker(0u);
        }

        // Build 3D voxel connectivity index over dominant-color matches
        struct VoxCoord { int32_t x, y, z; };
        std::unordered_map<uint64_t, std::vector<uint32_t>> vox_pts;
        std::unordered_map<uint64_t, VoxCoord> vox_coords;
        std::unordered_set<uint64_t> seed_vox;
        vox_pts.reserve(cand_cnt / 4u + 64u);
        vox_coords.reserve(cand_cnt / 4u + 64u);

        for (size_t ci = 0; ci < cand_cnt; ++ci) {
            if (!color_ok[ci]) continue;
            const Vector3 &wp = cand_pos[ci];
            int32_t ix = int32_t(std::floor((wp.x - core_min.x) * inv_vox));
            int32_t iy = int32_t(std::floor((wp.y - core_min.y) * inv_vox));
            int32_t iz = int32_t(std::floor((wp.z - core_min.z) * inv_vox));
            uint64_t k = pack_vox_key_signed(ix, iy, iz);
            vox_pts[k].push_back(uint32_t(ci));
            vox_coords[k] = {ix, iy, iz};
            if (cand_is_base[ci]) seed_vox.insert(k);
        }

        // Fallback seed: if strict tolerance matched 0 base points, seed from closest-color base points
        if (seed_vox.empty()) {
            float best_d = 1e9f;
            size_t best_ci = 0;
            for (size_t ci = 0; ci < cand_cnt; ++ci) {
                if (cand_is_base[ci] && color_dist[ci] < best_d) {
                    best_d = color_dist[ci];
                    best_ci = ci;
                }
            }
            const Vector3 &wp = cand_pos[best_ci];
            int32_t ix = int32_t(std::floor((wp.x - core_min.x) * inv_vox));
            int32_t iy = int32_t(std::floor((wp.y - core_min.y) * inv_vox));
            int32_t iz = int32_t(std::floor((wp.z - core_min.z) * inv_vox));
            uint64_t k = pack_vox_key_signed(ix, iy, iz);
            vox_pts[k].push_back(uint32_t(best_ci));
            vox_coords[k] = {ix, iy, iz};
            seed_vox.insert(k);
        }

        // 26-connected voxel region growing (strictly bounded by step budget = margin / vox_sz + 1)
        const int max_grow_steps = std::max(1, int(std::ceil(margin * inv_vox)) + 1);
        std::unordered_map<uint64_t, int> visited_dist;
        visited_dist.reserve(vox_pts.size());
        std::queue<uint64_t> q;
        for (uint64_t sk : seed_vox) {
            visited_dist[sk] = 0;
            q.push(sk);
        }

        std::vector<uint8_t> surface_kept(cand_cnt, 0u);
        size_t surface_cnt = 0;
        Vector3 smin(1e20f, 1e20f, 1e20f);
        Vector3 smax(-1e20f, -1e20f, -1e20f);

        while (!q.empty()) {
            uint64_t cur_k = q.front();
            q.pop();
            int cur_d = visited_dist[cur_k];
            const auto &pts = vox_pts[cur_k];
            for (uint32_t ci : pts) {
                if (!surface_kept[ci]) {
                    surface_kept[ci] = 1u;
                    surface_cnt++;
                    const Vector3 &p = cand_pos[ci];
                    smin.x = std::min(smin.x, p.x); smin.y = std::min(smin.y, p.y); smin.z = std::min(smin.z, p.z);
                    smax.x = std::max(smax.x, p.x); smax.y = std::max(smax.y, p.y); smax.z = std::max(smax.z, p.z);
                }
            }
            if (cur_d >= max_grow_steps) continue;
            const VoxCoord vc = vox_coords[cur_k];
            for (int dx = -1; dx <= 1; ++dx) {
                for (int dy = -1; dy <= 1; ++dy) {
                    for (int dz = -1; dz <= 1; ++dz) {
                        if (dx == 0 && dy == 0 && dz == 0) continue;
                        uint64_t nk = pack_vox_key_signed(vc.x + dx, vc.y + dy, vc.z + dz);
                        if (visited_dist.find(nk) != visited_dist.end()) continue;
                        if (vox_pts.find(nk) == vox_pts.end()) continue;
                        visited_dist[nk] = cur_d + 1;
                        q.push(nk);
                    }
                }
            }
        }

        // Closed-Shell 3D Interior Inclusion:
        // Rasterize matched surface (footprint-aware) -> 1-voxel 18-conn morphological pinhole seal ->
        // 6-conn exterior flood-fill from padded boundary -> recover inner lining strictly inside shell_raw!
        std::vector<uint8_t> interior_kept(cand_cnt, 0u);
        size_t interior_cnt = 0;
        bool closed_shell_detected = false;

        if (p_fill_closed_interior && surface_cnt >= 16u) {
            Vector3 sext = smax - smin;
            float max_dim = std::max(sext.x, std::max(sext.y, sext.z));
            float min_dim = std::min(sext.x, std::min(sext.y, sext.z));
            if (max_dim > 1e-4f && min_dim > 1e-4f) {
                // Choose compact grid cell so grid spans <= 90 voxels along longest axis & >= ~10 across thin solid shells
                float target_cell = std::min(vox_sz * 0.85f, std::max(min_dim / 10.0f, max_dim / 84.0f));
                float cell = std::max(target_cell, max_dim / 84.0f);
                cell = std::max(cell, 1e-4f);
                float inv_cell = 1.0f / cell;

                const int pad = 2;
                int gx = std::clamp(int(std::ceil(sext.x * inv_cell)) + 1 + pad * 2, 7, 92);
                int gy = std::clamp(int(std::ceil(sext.y * inv_cell)) + 1 + pad * 2, 7, 92);
                int gz = std::clamp(int(std::ceil(sext.z * inv_cell)) + 1 + pad * 2, 7, 92);
                const size_t g_total = size_t(gx) * size_t(gy) * size_t(gz);

                std::vector<uint8_t> shell_raw(g_total, 0u);
                auto g_idx = [&](int x, int y, int z) -> size_t {
                    return (size_t(z) * size_t(gy) + size_t(y)) * size_t(gx) + size_t(x);
                };

                // Splat-footprint-aware shell rasterization
                for (size_t ci = 0; ci < cand_cnt; ++ci) {
                    if (!surface_kept[ci]) continue;
                    const Vector3 &p = cand_pos[ci];
                    int ix = std::clamp(int(std::floor((p.x - smin.x) * inv_cell)) + pad, pad, gx - 1 - pad);
                    int iy = std::clamp(int(std::floor((p.y - smin.y) * inv_cell)) + pad, pad, gy - 1 - pad);
                    int iz = std::clamp(int(std::floor((p.z - smin.z) * inv_cell)) + pad, pad, gz - 1 - pad);
                    shell_raw[g_idx(ix, iy, iz)] = 1u;

                    float rw = cand_scale[ci];
                    if (rw > cell * 0.55f) {
                        static constexpr int kD6[6][3] = {{1,0,0},{-1,0,0},{0,1,0},{0,-1,0},{0,0,1},{0,0,-1}};
                        for (int d = 0; d < 6; ++d) {
                            int nx = ix + kD6[d][0], ny = iy + kD6[d][1], nz = iz + kD6[d][2];
                            if (nx >= 1 && nx < gx - 1 && ny >= 1 && ny < gy - 1 && nz >= 1 && nz < gz - 1) {
                                shell_raw[g_idx(nx, ny, nz)] = 1u;
                            }
                        }
                    }
                }

                // 1-voxel 18-connected morphological barrier (seals 1..2 voxel 3DGS scan pinholes without closing open sheets)
                std::vector<uint8_t> shell_closed(g_total, 0u);
                for (int z = 1; z < gz - 1; ++z) {
                    for (int y = 1; y < gy - 1; ++y) {
                        for (int x = 1; x < gx - 1; ++x) {
                            size_t idx = g_idx(x, y, z);
                            if (shell_raw[idx]) {
                                shell_closed[idx] = 1u;
                                continue;
                            }
                            bool near_s = false;
                            for (int dz = -1; dz <= 1 && !near_s; ++dz) {
                                for (int dy = -1; dy <= 1 && !near_s; ++dy) {
                                    for (int dx = -1; dx <= 1; ++dx) {
                                        if (std::abs(dx) + std::abs(dy) + std::abs(dz) > 2) continue; // 18-connected
                                        if (shell_raw[g_idx(x + dx, y + dy, z + dz)]) {
                                            near_s = true;
                                            break;
                                        }
                                    }
                                }
                            }
                            if (near_s) shell_closed[idx] = 1u;
                        }
                    }
                }

                // 6-connected exterior flood-fill from all 6 outer boundary faces
                // vstate: 0 = unvisited, 2 = exterior air, 3 = strictly enclosed interior, 4 = inner lining
                std::vector<uint8_t> vstate(g_total, 0u);
                std::vector<uint32_t> bfs_q;
                bfs_q.reserve(g_total / 2u);

                auto try_push_ext = [&](int x, int y, int z) {
                    size_t idx = g_idx(x, y, z);
                    if (!shell_closed[idx] && vstate[idx] == 0u) {
                        vstate[idx] = 2u;
                        bfs_q.push_back(uint32_t(idx));
                    }
                };
                for (int z = 0; z < gz; ++z) {
                    for (int y = 0; y < gy; ++y) {
                        try_push_ext(0, y, z);
                        try_push_ext(gx - 1, y, z);
                    }
                }
                for (int z = 0; z < gz; ++z) {
                    for (int x = 0; x < gx; ++x) {
                        try_push_ext(x, 0, z);
                        try_push_ext(x, gy - 1, z);
                    }
                }
                for (int y = 0; y < gy; ++y) {
                    for (int x = 0; x < gx; ++x) {
                        try_push_ext(x, y, 0);
                        try_push_ext(x, y, gz - 1);
                    }
                }

                const size_t stride_y = size_t(gx);
                const size_t stride_z = size_t(gx) * size_t(gy);
                for (size_t head = 0; head < bfs_q.size(); ++head) {
                    uint32_t cur = bfs_q[head];
                    int x = int(cur % stride_y);
                    int y = int((cur / stride_y) % size_t(gy));
                    int z = int(cur / stride_z);
                    if (x > 0) {
                        size_t nb = cur - 1u;
                        if (!shell_closed[nb] && vstate[nb] == 0u) { vstate[nb] = 2u; bfs_q.push_back(uint32_t(nb)); }
                    }
                    if (x + 1 < gx) {
                        size_t nb = cur + 1u;
                        if (!shell_closed[nb] && vstate[nb] == 0u) { vstate[nb] = 2u; bfs_q.push_back(uint32_t(nb)); }
                    }
                    if (y > 0) {
                        size_t nb = cur - stride_y;
                        if (!shell_closed[nb] && vstate[nb] == 0u) { vstate[nb] = 2u; bfs_q.push_back(uint32_t(nb)); }
                    }
                    if (y + 1 < gy) {
                        size_t nb = cur + stride_y;
                        if (!shell_closed[nb] && vstate[nb] == 0u) { vstate[nb] = 2u; bfs_q.push_back(uint32_t(nb)); }
                    }
                    if (z > 0) {
                        size_t nb = cur - stride_z;
                        if (!shell_closed[nb] && vstate[nb] == 0u) { vstate[nb] = 2u; bfs_q.push_back(uint32_t(nb)); }
                    }
                    if (z + 1 < gz) {
                        size_t nb = cur + stride_z;
                        if (!shell_closed[nb] && vstate[nb] == 0u) { vstate[nb] = 2u; bfs_q.push_back(uint32_t(nb)); }
                    }
                }

                // Mark strictly enclosed interior voxels
                size_t enclosed_voxels = 0;
                for (size_t vi = 0; vi < g_total; ++vi) {
                    if (!shell_closed[vi] && vstate[vi] == 0u) {
                        vstate[vi] = 3u;
                        enclosed_voxels++;
                    }
                }

                if (enclosed_voxels > 0u) {
                    closed_shell_detected = true;
                    // Inner-lining recovery: expand ENCLOSED (3) by 1 step (6-conn) into (shell_closed && !shell_raw)
                    // Guaranteed zero exterior leakage because every 6-neighbor of ENCLOSED is either ENCLOSED or shell_closed!
                    for (int z = 1; z < gz - 1; ++z) {
                        for (int y = 1; y < gy - 1; ++y) {
                            for (int x = 1; x < gx - 1; ++x) {
                                size_t idx = g_idx(x, y, z);
                                if (vstate[idx] == 3u) {
                                    static constexpr int kD6[6][3] = {{1,0,0},{-1,0,0},{0,1,0},{0,-1,0},{0,0,1},{0,0,-1}};
                                    for (int d = 0; d < 6; ++d) {
                                        size_t nb = g_idx(x + kD6[d][0], y + kD6[d][1], z + kD6[d][2]);
                                        if (vstate[nb] == 0u && shell_closed[nb] && !shell_raw[nb]) {
                                            vstate[nb] = 4u;
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Select every active candidate Gaussian inside the enclosed closed-shell interior!
                    for (size_t ci = 0; ci < cand_cnt; ++ci) {
                        if (surface_kept[ci]) continue;
                        const Vector3 &p = cand_pos[ci];
                        if (p.x < smin.x || p.x > smax.x || p.y < smin.y || p.y > smax.y || p.z < smin.z || p.z > smax.z) continue;
                        int ix = std::clamp(int(std::floor((p.x - smin.x) * inv_cell)) + pad, 0, gx - 1);
                        int iy = std::clamp(int(std::floor((p.y - smin.y) * inv_cell)) + pad, 0, gy - 1);
                        int iz = std::clamp(int(std::floor((p.z - smin.z) * inv_cell)) + pad, 0, gz - 1);
                        uint8_t vs = vstate[g_idx(ix, iy, iz)];
                        if (vs == 3u || vs == 4u) {
                            interior_kept[ci] = 1u;
                            interior_cnt++;
                        }
                    }
                }
            }
        }

        PackedInt32Array res_ids;
        res_ids.resize(int64_t(surface_cnt + interior_cnt));
        int32_t *wptr = res_ids.ptrw();
        int64_t wi = 0;
        for (size_t ci = 0; ci < cand_cnt; ++ci) {
            if (surface_kept[ci] || interior_kept[ci]) {
                wptr[wi++] = int32_t(cand_ids[ci]);
            }
        }
        res_ids.resize(wi);

        double elapsed_ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t_start).count();
        out["ok"] = true;
        out["indices"] = res_ids;
        out["surface_count"] = int64_t(surface_cnt);
        out["interior_count"] = int64_t(interior_cnt);
        out["closed_shell_detected"] = closed_shell_detected;
        out["elapsed_ms"] = elapsed_ms;
        return out;
    }

    // ========================================================================
    // PATH B: STANDARD SEMANTIC SELECTION REFINEMENT (Expand / Contract + Palette + Connectivity)
    // ========================================================================
    // Build multi-color OKLab foreground palette (up to 18 clusters >= 1.2% share)
    struct PalEntry { OKLabCol c; float w; };
    std::vector<PalEntry> sorted_bins;
    float total_w = 0.0f;
    for (size_t bi = 0; bi < hist_w.size(); ++bi) {
        if (hist_w[bi] > 1e-5f) {
            total_w += hist_w[bi];
            float inv = 1.0f / hist_w[bi];
            sorted_bins.push_back({{hist_L[bi] * inv, hist_a[bi] * inv, hist_b[bi] * inv}, hist_w[bi]});
        }
    }
    std::sort(sorted_bins.begin(), sorted_bins.end(), [](const PalEntry &x, const PalEntry &y) { return x.w > y.w; });
    std::vector<OKLabCol> fg_pal;
    const float min_pal_w = total_w * 0.012f;
    for (size_t k = 0; k < sorted_bins.size() && fg_pal.size() < 18u; ++k) {
        if (k >= 2u && sorted_bins[k].w < min_pal_w) break;
        fg_pal.push_back(sorted_bins[k].c);
    }
    if (fg_pal.empty()) fg_pal.push_back(dom);

    auto palette_dist = [&](const OKLabCol &c) -> float {
        float best = 1e9f;
        for (const auto &p : fg_pal) {
            float dL = (c.L - p.L) * 0.55f;
            float da = c.a - p.a;
            float db = c.b - p.b;
            float d2 = dL * dL + da * da + db * db;
            if (d2 < best) best = d2;
        }
        return std::sqrt(best);
    };

    const float col_tol = std::clamp(p_color_tol, 0.04f, 0.70f);
    std::vector<uint8_t> kept(cand_cnt, 0u);
    for (size_t ci = 0; ci < cand_cnt; ++ci) {
        if (cand_is_base[ci]) kept[ci] = 1u;
    }

    if (p_tolerance < -0.005f) {
        // Contract / Prune boundary & color-bleed fringe points
        std::unordered_map<uint64_t, uint32_t> vox_cnt;
        vox_cnt.reserve(cand_cnt / 4u + 64u);
        std::vector<std::array<int32_t, 3>> c_vox(cand_cnt);
        for (size_t ci = 0; ci < cand_cnt; ++ci) {
            const Vector3 &wp = cand_pos[ci];
            int32_t ix = int32_t(std::floor((wp.x - core_min.x) * inv_vox));
            int32_t iy = int32_t(std::floor((wp.y - core_min.y) * inv_vox));
            int32_t iz = int32_t(std::floor((wp.z - core_min.z) * inv_vox));
            c_vox[ci] = {ix, iy, iz};
            vox_cnt[pack_vox_key_signed(ix, iy, iz)]++;
        }

        std::vector<float> scores(cand_cnt, 0.0f);
        uint32_t max_nb = 1u;
        std::vector<uint32_t> nb_dens(cand_cnt, 0u);
        for (size_t ci = 0; ci < cand_cnt; ++ci) {
            uint32_t acc = 0u;
            const auto &v = c_vox[ci];
            for (int dx = -1; dx <= 1; ++dx)
                for (int dy = -1; dy <= 1; ++dy)
                    for (int dz = -1; dz <= 1; ++dz) {
                        auto it = vox_cnt.find(pack_vox_key_signed(v[0] + dx, v[1] + dy, v[2] + dz));
                        if (it != vox_cnt.end()) acc += it->second;
                    }
            nb_dens[ci] = acc;
            if (acc > max_nb) max_nb = acc;
        }
        const float inv_log_max = 1.0f / std::max(1e-4f, std::log(float(max_nb) + 1.0f));
        for (size_t ci = 0; ci < cand_cnt; ++ci) {
            float dens_norm = std::log(float(nb_dens[ci]) + 1.0f) * inv_log_max;
            float cd = palette_dist(rgba8_to_oklab(asset->geom[cand_ids[ci]].rgba8));
            float col_pen = std::clamp(cd / std::max(0.05f, col_tol), 0.0f, 2.0f);
            scores[ci] = 0.58f * (1.0f - dens_norm) + 0.42f * col_pen;
        }

        float prune_frac = std::clamp(std::abs(p_tolerance) * 0.68f, 0.0f, 0.78f);
        std::vector<float> sorted_s = scores;
        size_t cut_k = std::min(sorted_s.size() - 1u, size_t(std::floor((1.0f - prune_frac) * float(sorted_s.size() - 1u))));
        std::nth_element(sorted_s.begin(), sorted_s.begin() + cut_k, sorted_s.end());
        float thresh = sorted_s[cut_k];
        for (size_t ci = 0; ci < cand_cnt; ++ci) {
            kept[ci] = (scores[ci] <= thresh) ? 1u : 0u;
        }
    } else if (p_tolerance > 0.005f) {
        // Expand outward into adjacent palette-matching neighborhood splats via 26-connected voxel BFS
        struct VoxCoord { int32_t x, y, z; };
        std::unordered_map<uint64_t, std::vector<uint32_t>> vox_pts;
        std::unordered_map<uint64_t, VoxCoord> vox_coords;
        std::unordered_set<uint64_t> seed_vox;
        vox_pts.reserve(cand_cnt / 4u + 64u);
        vox_coords.reserve(cand_cnt / 4u + 64u);

        std::vector<uint8_t> eligible(cand_cnt, 0u);
        const uint32_t nt_col = splat::pick_worker_threads(splat::AlgoThreadClass::COMPUTE_SPATIAL, cand_cnt, 16384u, 8192u);
        auto col_worker = [&](uint32_t tid) {
            size_t c0 = (cand_cnt * tid) / nt_col;
            size_t c1 = (cand_cnt * (tid + 1u)) / nt_col;
            for (size_t ci = c0; ci < c1; ++ci) {
                if (cand_is_base[ci]) { eligible[ci] = 1u; continue; }
                uint32_t rgba = asset->geom[cand_ids[ci]].rgba8;
                float a_op = float((rgba >> 24u) & 0xFFu) * (1.0f / 255.0f);
                if (a_op < 0.03f) continue;
                if (palette_dist(rgba8_to_oklab(rgba)) <= col_tol) eligible[ci] = 1u;
            }
        };
        if (nt_col > 1u) {
            std::vector<std::thread> ths;
            ths.reserve(nt_col - 1u);
            for (uint32_t t = 1u; t < nt_col; ++t) ths.emplace_back(col_worker, t);
            col_worker(0u);
            for (auto &th : ths) th.join();
        } else {
            col_worker(0u);
        }

        for (size_t ci = 0; ci < cand_cnt; ++ci) {
            if (!eligible[ci]) continue;
            const Vector3 &wp = cand_pos[ci];
            int32_t ix = int32_t(std::floor((wp.x - core_min.x) * inv_vox));
            int32_t iy = int32_t(std::floor((wp.y - core_min.y) * inv_vox));
            int32_t iz = int32_t(std::floor((wp.z - core_min.z) * inv_vox));
            uint64_t k = pack_vox_key_signed(ix, iy, iz);
            vox_pts[k].push_back(uint32_t(ci));
            vox_coords[k] = {ix, iy, iz};
            if (cand_is_base[ci]) seed_vox.insert(k);
        }

        const int max_steps = std::max(1, int(std::ceil(margin * inv_vox)));
        std::unordered_map<uint64_t, int> dist_map;
        dist_map.reserve(vox_pts.size());
        std::queue<uint64_t> q;
        for (uint64_t sk : seed_vox) { dist_map[sk] = 0; q.push(sk); }
        while (!q.empty()) {
            uint64_t ck = q.front(); q.pop();
            int cd = dist_map[ck];
            for (uint32_t ci : vox_pts[ck]) kept[ci] = 1u;
            if (cd >= max_steps) continue;
            const VoxCoord vc = vox_coords[ck];
            for (int dx = -1; dx <= 1; ++dx)
                for (int dy = -1; dy <= 1; ++dy)
                    for (int dz = -1; dz <= 1; ++dz) {
                        if (dx == 0 && dy == 0 && dz == 0) continue;
                        uint64_t nk = pack_vox_key_signed(vc.x + dx, vc.y + dy, vc.z + dz);
                        if (dist_map.find(nk) != dist_map.end()) continue;
                        if (vox_pts.find(nk) == vox_pts.end()) continue;
                        dist_map[nk] = cd + 1;
                        q.push(nk);
                    }
        }
    }

    // Optional Connected-Component Cleanup (strips detached stray noise)
    if (p_connected_only) {
        struct VoxCoord { int32_t x, y, z; };
        std::unordered_map<uint64_t, std::vector<uint32_t>> kvox;
        std::unordered_map<uint64_t, VoxCoord> kcoords;
        kvox.reserve(cand_cnt / 4u + 64u);
        for (size_t ci = 0; ci < cand_cnt; ++ci) {
            if (!kept[ci]) continue;
            const Vector3 &wp = cand_pos[ci];
            int32_t ix = int32_t(std::floor((wp.x - core_min.x) * inv_vox));
            int32_t iy = int32_t(std::floor((wp.y - core_min.y) * inv_vox));
            int32_t iz = int32_t(std::floor((wp.z - core_min.z) * inv_vox));
            uint64_t k = pack_vox_key_signed(ix, iy, iz);
            kvox[k].push_back(uint32_t(ci));
            kcoords[k] = {ix, iy, iz};
        }

        std::unordered_set<uint64_t> seen;
        seen.reserve(kvox.size());
        std::vector<std::vector<uint32_t>> comps;
        size_t max_comp_sz = 0;
        for (const auto &entry : kvox) {
            if (seen.find(entry.first) != seen.end()) continue;
            std::vector<uint32_t> comp_pts;
            std::queue<uint64_t> q;
            seen.insert(entry.first);
            q.push(entry.first);
            while (!q.empty()) {
                uint64_t ck = q.front(); q.pop();
                const auto &pts = kvox[ck];
                comp_pts.insert(comp_pts.end(), pts.begin(), pts.end());
                const VoxCoord vc = kcoords[ck];
                for (int dx = -1; dx <= 1; ++dx)
                    for (int dy = -1; dy <= 1; ++dy)
                        for (int dz = -1; dz <= 1; ++dz) {
                            if (dx == 0 && dy == 0 && dz == 0) continue;
                            uint64_t nk = pack_vox_key_signed(vc.x + dx, vc.y + dy, vc.z + dz);
                            if (seen.find(nk) != seen.end()) continue;
                            if (kvox.find(nk) == kvox.end()) continue;
                            seen.insert(nk);
                            q.push(nk);
                        }
            }
            if (comp_pts.size() > max_comp_sz) max_comp_sz = comp_pts.size();
            comps.push_back(std::move(comp_pts));
        }

        if (comps.size() > 1u && max_comp_sz >= 8u) {
            const size_t min_keep_sz = std::max<size_t>(4u, size_t(float(max_comp_sz) * 0.04f));
            std::fill(kept.begin(), kept.end(), 0u);
            for (const auto &comp : comps) {
                if (comp.size() >= min_keep_sz) {
                    for (uint32_t ci : comp) kept[ci] = 1u;
                }
            }
        }
    }

    size_t final_cnt = 0;
    for (size_t ci = 0; ci < cand_cnt; ++ci) if (kept[ci]) final_cnt++;
    PackedInt32Array res_ids;
    res_ids.resize(int64_t(final_cnt));
    int32_t *wptr = res_ids.ptrw();
    int64_t wi = 0;
    for (size_t ci = 0; ci < cand_cnt; ++ci) {
        if (kept[ci]) wptr[wi++] = int32_t(cand_ids[ci]);
    }

    double elapsed_ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t_start).count();
    out["ok"] = true;
    out["indices"] = res_ids;
    out["surface_count"] = int64_t(final_cnt);
    out["interior_count"] = 0;
    out["closed_shell_detected"] = false;
    out["elapsed_ms"] = elapsed_ms;
    return out;
}
