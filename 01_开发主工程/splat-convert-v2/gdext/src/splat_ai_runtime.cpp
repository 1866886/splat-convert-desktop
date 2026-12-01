#include "splat_ai_runtime.h"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/classes/project_settings.hpp>
#include <godot_cpp/classes/file_access.hpp>
#include <godot_cpp/classes/dir_access.hpp>
#include <godot_cpp/classes/os.hpp>
#include <godot_cpp/classes/time.hpp>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <vector>

#if defined(_WIN32) && defined(SPLAT_HAS_ORT_DML)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <onnxruntime_c_api.h>
#include <dml_provider_factory.h>
#endif

using namespace godot;

namespace {

inline float fast_sigmoid(float x) {
    float c = std::clamp(x, -20.0f, 20.0f);
    return 1.0f / (1.0f + std::exp(-c));
}

inline String to_lower_ascii(const String &s) {
    return s.to_lower();
}

#if defined(_WIN32) && defined(SPLAT_HAS_ORT_DML)
std::wstring utf8_to_wide(const String &s) {
    CharString cs = s.utf8();
    int n = MultiByteToWideChar(CP_UTF8, 0, cs.get_data(), -1, nullptr, 0);
    std::wstring w(static_cast<size_t>(std::max(0, n)), L'\0');
    if (n > 0) {
        MultiByteToWideChar(CP_UTF8, 0, cs.get_data(), -1, &w[0], n);
    }
    return w;
}
#endif

void push_unique_dir(std::vector<String> &out, const String &raw_dir) {
    if (raw_dir.is_empty()) return;
    String norm = raw_dir.replace("\\", "/").simplify_path();
    while (norm.ends_with("/") && norm.length() > 3) {
        norm = norm.substr(0, norm.length() - 1);
    }
    if (norm.is_empty()) return;
    for (const String &existing : out) {
        if (existing.nocasecmp_to(norm) == 0) return;
    }
    out.push_back(norm);
}

std::vector<String> collect_model_search_roots(const String &p_extra_dir) {
    std::vector<String> roots;
    if (!p_extra_dir.is_empty()) {
        push_unique_dir(roots, p_extra_dir);
    }
    OS *os = OS::get_singleton();
    if (os) {
        String env_dir = os->get_environment("SPLAT_MODELS_DIR");
        if (!env_dir.is_empty()) push_unique_dir(roots, env_dir);

        String exe_path = os->get_executable_path().replace("\\", "/");
        if (!exe_path.is_empty()) {
            String exe_dir = exe_path.get_base_dir();
            String exe_parent = exe_dir.get_base_dir();
            // Portable layout: <Preview>/runtime/Splat-Convert-Studio-V2.0.exe -> <Preview>/models
            push_unique_dir(roots, exe_parent.path_join("models"));
            push_unique_dir(roots, exe_parent.path_join("data/models"));
            push_unique_dir(roots, exe_dir.path_join("models"));
            push_unique_dir(roots, exe_dir.path_join("data/models"));
        }

        String local_app = os->get_environment("LOCALAPPDATA");
        if (!local_app.is_empty()) {
            push_unique_dir(roots, local_app.path_join("SplatConvertStudio/models"));
        }
        String appdata = os->get_environment("APPDATA");
        if (!appdata.is_empty()) {
            push_unique_dir(roots, appdata.path_join("SplatConvertStudio/models"));
        }
    }

    ProjectSettings *ps = ProjectSettings::get_singleton();
    if (ps) {
        String proj_dir = ps->globalize_path("res://").replace("\\", "/");
        while (proj_dir.ends_with("/") && proj_dir.length() > 3) {
            proj_dir = proj_dir.substr(0, proj_dir.length() - 1);
        }
        String proj_parent = proj_dir.get_base_dir();
        String dev_parent = proj_parent.get_base_dir();
        String ws_root = dev_parent.get_base_dir();

        push_unique_dir(roots, proj_dir.path_join("models"));
        push_unique_dir(roots, proj_parent.path_join("models"));
        push_unique_dir(roots, proj_parent.path_join("data/models"));
        push_unique_dir(roots, dev_parent.path_join("05_离线AI模型"));
        push_unique_dir(roots, ws_root.path_join("05_离线AI模型"));
        push_unique_dir(roots, ps->globalize_path("user://models"));
    }
    return roots;
}

bool check_sam21_dir(const String &dir, String &out_enc, String &out_dec) {
    String enc = dir.path_join("vision_encoder_fp16.onnx");
    if (!FileAccess::file_exists(enc)) enc = dir.path_join("vision_encoder.onnx");
    String dec = dir.path_join("prompt_encoder_mask_decoder_fp16.onnx");
    if (!FileAccess::file_exists(dec)) dec = dir.path_join("prompt_encoder_mask_decoder.onnx");
    if (!FileAccess::file_exists(enc) || !FileAccess::file_exists(dec)) return false;
    // If FP16 split external weights are expected, ensure .onnx_data isn't missing when graph is small (<1 MB)
    if (enc.ends_with("_fp16.onnx")) {
        Ref<FileAccess> f = FileAccess::open(enc, FileAccess::READ);
        if (f.is_valid() && f->get_length() < 1024 * 1024) {
            if (!FileAccess::file_exists(enc + "_data")) return false;
        }
    }
    if (dec.ends_with("_fp16.onnx")) {
        Ref<FileAccess> f = FileAccess::open(dec, FileAccess::READ);
        if (f.is_valid() && f->get_length() < 1024 * 1024) {
            if (!FileAccess::file_exists(dec + "_data")) return false;
        }
    }
    out_enc = enc;
    out_dec = dec;
    return true;
}

bool check_mobilesam_dir(const String &dir, String &out_enc, String &out_dec) {
    String enc = dir.path_join("mobile_sam_image_encoder.onnx");
    String dec = dir.path_join("sam_mask_decoder_multi.onnx");
    if (!FileAccess::file_exists(enc) || !FileAccess::file_exists(dec)) return false;
    out_enc = enc;
    out_dec = dec;
    return true;
}

bool check_lama_file(const String &root, String &out_path) {
    const char *rels[] = {
        "lama/lama_fp32.onnx",
        "lama_fp32.onnx",
        "lama/lama.onnx",
        "lama.onnx",
    };
    for (const char *rel : rels) {
        String p = root.path_join(rel);
        if (FileAccess::file_exists(p)) {
            Ref<FileAccess> f = FileAccess::open(p, FileAccess::READ);
            if (f.is_valid() && f->get_length() > 1024 * 1024) {
                out_path = p;
                return true;
            }
        }
    }
    return false;
}

// Optional Apache-2.0 / MIT 2D Sky Segmentation ONNX auto-discovery (never bundles non-commercial weights!)
bool check_sky_seg_file(const String &root, String &out_path) {
    const char *rels[] = {
        "sky_seg/sky_seg.onnx",
        "sky_seg/skyseg.onnx",
        "skyseg/sky_seg.onnx",
        "sky_seg.onnx",
    };
    for (const char *rel : rels) {
        String p = root.path_join(rel);
        if (FileAccess::file_exists(p)) {
            Ref<FileAccess> f = FileAccess::open(p, FileAccess::READ);
            if (f.is_valid() && f->get_length() > 256 * 1024) {
                out_path = p;
                return true;
            }
        }
    }
    return false;
}

// Exact V1.9 sam-runtime.js projectLogitsToMask: bilinear upsample logits to dstW x dstH + sigmoid confidence
void project_logits_to_mask(
    const float *logits, int mw, int mh, int dst_w, int dst_h,
    PackedByteArray &out_mask, PackedByteArray &out_conf, int32_t &out_pos_pixels) {

    out_mask.resize(static_cast<int64_t>(dst_w) * static_cast<int64_t>(dst_h));
    out_conf.resize(static_cast<int64_t>(dst_w) * static_cast<int64_t>(dst_h));
    uint8_t *m_ptr = out_mask.ptrw();
    uint8_t *c_ptr = out_conf.ptrw();
    int32_t pos = 0;

    for (int y = 0; y < dst_h; ++y) {
        float my = std::clamp(((float(y) + 0.5f) / float(dst_h)) * float(mh) - 0.5f, 0.0f, float(mh - 1));
        int y0 = int(std::floor(my));
        int y1 = std::min(mh - 1, y0 + 1);
        float fy = my - float(y0);
        const float *row0 = logits + size_t(y0) * size_t(mw);
        const float *row1 = logits + size_t(y1) * size_t(mw);
        size_t dst_row = size_t(y) * size_t(dst_w);
        for (int x = 0; x < dst_w; ++x) {
            float mx = std::clamp(((float(x) + 0.5f) / float(dst_w)) * float(mw) - 0.5f, 0.0f, float(mw - 1));
            int x0 = int(std::floor(mx));
            int x1 = std::min(mw - 1, x0 + 1);
            float fx = mx - float(x0);
            float top = row0[x0] * (1.0f - fx) + row0[x1] * fx;
            float bot = row1[x0] * (1.0f - fx) + row1[x1] * fx;
            float v = top * (1.0f - fy) + bot * fy;
            if (v > 0.0f) {
                m_ptr[dst_row + size_t(x)] = 255u;
                pos++;
            } else {
                m_ptr[dst_row + size_t(x)] = 0u;
            }
            c_ptr[dst_row + size_t(x)] = uint8_t(std::clamp(std::lround(255.0f * fast_sigmoid(v)), 0L, 255L));
        }
    }
    out_pos_pixels = pos;
}

// Exact V1.9 sam-runtime.js extractMaskedPrototype: L2-normalized 256-D pooled embedding (<0.1ms)
PackedFloat32Array extract_masked_prototype(
    const std::vector<float> &embed_data,
    const std::vector<int64_t> &embed_shape,
    const uint8_t *mask_bytes, int mask_w, int mask_h) {

    PackedFloat32Array proto;
    if (embed_data.empty() || embed_shape.size() < 4 || !mask_bytes || mask_w <= 0 || mask_h <= 0) {
        return proto;
    }
    const int64_t C = embed_shape[1];
    const int64_t fh = embed_shape[2];
    const int64_t fw = embed_shape[3];
    if (C <= 0 || fh <= 0 || fw <= 0 || size_t(C * fh * fw) > embed_data.size()) {
        return proto;
    }
    std::vector<float> acc(static_cast<size_t>(C), 0.0f);
    const size_t plane = static_cast<size_t>(fh * fw);
    int count = 0;

    for (int64_t fy = 0; fy < fh; ++fy) {
        int my = std::min(mask_h - 1, int(std::floor((float(fy) + 0.5f) / float(fh) * float(mask_h))));
        const uint8_t *mrow = mask_bytes + size_t(my) * size_t(mask_w);
        for (int64_t fx = 0; fx < fw; ++fx) {
            int mx = std::min(mask_w - 1, int(std::floor((float(fx) + 0.5f) / float(fw) * float(mask_w))));
            if (mrow[mx] == 0u) continue;
            size_t pix = static_cast<size_t>(fy * fw + fx);
            for (int64_t c = 0; c < C; ++c) {
                acc[static_cast<size_t>(c)] += embed_data[static_cast<size_t>(c) * plane + pix];
            }
            count++;
        }
    }
    if (count == 0) return proto;
    double norm_sq = 0.0;
    const float inv_cnt = 1.0f / float(count);
    for (int64_t c = 0; c < C; ++c) {
        acc[static_cast<size_t>(c)] *= inv_cnt;
        double v = double(acc[static_cast<size_t>(c)]);
        norm_sq += v * v;
    }
    float inv_norm = (norm_sq > 1e-12) ? float(1.0 / std::sqrt(norm_sq)) : 0.0f;
    proto.resize(int64_t(C));
    float *pw = proto.ptrw();
    for (int64_t c = 0; c < C; ++c) {
        pw[c] = acc[static_cast<size_t>(c)] * inv_norm;
    }
    return proto;
}

} // namespace

struct SplatAIRuntime::Impl {
    bool initialized = false;
    bool using_dml = false;
    String provider_name = "Unavailable";
    String last_error;

    bool sam_loaded = false;
    bool lama_loaded = false;
    bool sky_seg_loaded = false;
    String sam_model_id = "";
    String sam_model_name = "SAM 2.1 Hiera Tiny (FP16)";
    String sam_schema = ""; // "sam21-hf" | "mobilesam"
    String sam_loaded_dir = "";
    String lama_loaded_path = "";
    String sky_seg_loaded_path = "";
    int32_t sky_seg_in_w = 384;
    int32_t sky_seg_in_h = 384;
    int32_t enc_orig_w = 0;
    int32_t enc_orig_h = 0;
    String cached_frame_key;

#if defined(_WIN32) && defined(SPLAT_HAS_ORT_DML)
    HMODULE h_ort = nullptr;
    const OrtApi *api = nullptr;
    OrtEnv *env = nullptr;
    OrtSessionOptions *sess_opts = nullptr;
    OrtSessionOptions *cpu_opts = nullptr;
    OrtSession *sam_enc_sess = nullptr;
    OrtSession *sam_dec_sess = nullptr;
    OrtSession *lama_sess = nullptr;
    OrtSession *sky_seg_sess = nullptr;

    // Cached SAM encoder embeddings for instant interactive multi-prompt decode
    std::vector<std::vector<float>> sam_embed_data;
    std::vector<std::vector<int64_t>> sam_embed_shapes;
    std::vector<std::string> sam_enc_out_names;
#endif
};

void SplatAIRuntime::_bind_methods() {
    ClassDB::bind_method(D_METHOD("get_runtime_info"), &SplatAIRuntime::get_runtime_info);
    ClassDB::bind_method(D_METHOD("get_sam_status_label"), &SplatAIRuntime::get_sam_status_label);
    ClassDB::bind_method(D_METHOD("get_primary_models_dir"), &SplatAIRuntime::get_primary_models_dir);
    ClassDB::bind_method(D_METHOD("initialize_runtime", "dll_dir"), &SplatAIRuntime::initialize_runtime, DEFVAL(""));
    ClassDB::bind_method(D_METHOD("discover_models", "extra_dir"), &SplatAIRuntime::discover_models, DEFVAL(""));
    ClassDB::bind_method(D_METHOD("load_sam21_models", "model_dir"), &SplatAIRuntime::load_sam21_models);
    ClassDB::bind_method(D_METHOD("load_sam21_auto", "preferred_id"), &SplatAIRuntime::load_sam21_auto, DEFVAL(""));
    ClassDB::bind_method(D_METHOD("sam21_encode_image", "image", "frame_key"), &SplatAIRuntime::sam21_encode_image, DEFVAL(""));
    ClassDB::bind_method(
        D_METHOD("sam21_decode_mask", "points_norm", "labels", "box_norm", "has_box", "out_w", "out_h", "reference_area_ratio"),
        &SplatAIRuntime::sam21_decode_mask,
        DEFVAL(0), DEFVAL(0), DEFVAL(0.0f));
    ClassDB::bind_method(
        D_METHOD("segment_box_fallback", "image", "box_norm", "out_w", "out_h"),
        &SplatAIRuntime::segment_box_fallback,
        DEFVAL(256), DEFVAL(256));
    ClassDB::bind_static_method("SplatAIRuntime", D_METHOD("cosine_similarity", "a", "b"), &SplatAIRuntime::cosine_similarity);
    ClassDB::bind_method(D_METHOD("unload_sam21"), &SplatAIRuntime::unload_sam21);
    ClassDB::bind_method(D_METHOD("load_lama_model", "model_path"), &SplatAIRuntime::load_lama_model);
    ClassDB::bind_method(D_METHOD("load_lama_auto"), &SplatAIRuntime::load_lama_auto);
    ClassDB::bind_method(D_METHOD("lama_inpaint", "rgb_image", "mask_image"), &SplatAIRuntime::lama_inpaint);
    ClassDB::bind_method(D_METHOD("unload_lama"), &SplatAIRuntime::unload_lama);
    ClassDB::bind_method(D_METHOD("load_sky_seg_model", "model_path"), &SplatAIRuntime::load_sky_seg_model);
    ClassDB::bind_method(D_METHOD("load_sky_seg_auto"), &SplatAIRuntime::load_sky_seg_auto);
    ClassDB::bind_method(D_METHOD("run_sky_seg", "rgb_image", "out_w", "out_h"), &SplatAIRuntime::run_sky_seg, DEFVAL(0), DEFVAL(0));
    ClassDB::bind_method(D_METHOD("unload_sky_seg"), &SplatAIRuntime::unload_sky_seg);
}

SplatAIRuntime::SplatAIRuntime() : impl_(new Impl()) {}

SplatAIRuntime::~SplatAIRuntime() {
    unload_sam21();
    unload_lama();
    unload_sky_seg();
#if defined(_WIN32) && defined(SPLAT_HAS_ORT_DML)
    if (impl_->api) {
        if (impl_->sess_opts) impl_->api->ReleaseSessionOptions(impl_->sess_opts);
        if (impl_->cpu_opts) impl_->api->ReleaseSessionOptions(impl_->cpu_opts);
        if (impl_->env) impl_->api->ReleaseEnv(impl_->env);
    }
    if (impl_->h_ort) FreeLibrary(impl_->h_ort);
#endif
    delete impl_;
    impl_ = nullptr;
}

Dictionary SplatAIRuntime::get_runtime_info() const {
    Dictionary d;
    d["initialized"] = impl_->initialized;
    d["using_directml"] = impl_->using_dml;
    d["provider"] = impl_->provider_name;
    d["sam_loaded"] = impl_->sam_loaded;
    d["sam_model_id"] = impl_->sam_model_id;
    d["sam_model_name"] = impl_->sam_model_name;
    d["sam_schema"] = impl_->sam_schema;
    d["sam_loaded_dir"] = impl_->sam_loaded_dir;
    d["lama_loaded"] = impl_->lama_loaded;
    d["lama_loaded_path"] = impl_->lama_loaded_path;
    d["sky_seg_loaded"] = impl_->sky_seg_loaded;
    d["sky_seg_loaded_path"] = impl_->sky_seg_loaded_path;
    d["last_error"] = impl_->last_error;
    return d;
}

String SplatAIRuntime::get_sam_status_label() const {
    if (!impl_->sam_loaded) {
        return impl_->sam_model_name + String(" · Standby");
    }
    return impl_->sam_model_name + String(" · ") + impl_->provider_name;
}

String SplatAIRuntime::get_primary_models_dir() const {
    // Prefer portable <exe_parent>/models if it exists (or if running from portable runtime/), else user://models
    OS *os = OS::get_singleton();
    if (os) {
        String exe_path = os->get_executable_path().replace("\\", "/");
        if (!exe_path.is_empty()) {
            String exe_dir = exe_path.get_base_dir();
            String exe_parent = exe_dir.get_base_dir();
            String portable_models = exe_parent.path_join("models");
            if (DirAccess::dir_exists_absolute(portable_models) || exe_dir.ends_with("/runtime")) {
                return portable_models;
            }
        }
    }
    ProjectSettings *ps = ProjectSettings::get_singleton();
    if (ps) {
        String proj_models = ps->globalize_path("res://models").replace("\\", "/");
        if (DirAccess::dir_exists_absolute(proj_models)) return proj_models;
        return ps->globalize_path("user://models").replace("\\", "/");
    }
    return "models";
}

Dictionary SplatAIRuntime::discover_models(const String &p_extra_dir) const {
    Dictionary out;
    std::vector<String> roots = collect_model_search_roots(p_extra_dir);

    PackedStringArray searched_roots;
    for (const String &r : roots) searched_roots.push_back(r);

    struct SpecDef {
        const char *id;
        const char *category;
        const char *schema;
        const char *subdir;
        const char *display_name;
        int32_t approx_mb;
    };
    const SpecDef specs[] = {
        {"sam21-tiny-fp16",  "semantic", "sam21-hf",  "sam21_tiny_fp16",  "SAM 2.1 Hiera Tiny (FP16)",  74},
        {"mobilesam",        "semantic", "mobilesam", "mobilesam",        "MobileSAM (Fast)",           43},
        {"sam21-small-fp16", "semantic", "sam21-hf",  "sam21_small_fp16", "SAM 2.1 Hiera Small (FP16)", 88},
        {"lama-fp32",        "inpaint",  "lama",      "lama",             "LaMa FP32 (512x512)",       198},
    };

    Array models_arr;
    String best_sam_dir;
    String best_sam_id;
    String best_lama_path;
    String found_root;

    for (const SpecDef &sp : specs) {
        Dictionary m;
        m["id"] = String(sp.id);
        m["category"] = String(sp.category);
        m["schema"] = String(sp.schema);
        m["display_name"] = String(sp.display_name);
        m["approx_size_mb"] = sp.approx_mb;
        bool installed = false;
        String found_path;

        for (const String &root : roots) {
            if (std::strcmp(sp.schema, "sam21-hf") == 0) {
                String enc, dec;
                String sub = root.path_join(sp.subdir);
                if (check_sam21_dir(sub, enc, dec)) {
                    installed = true;
                    found_path = sub;
                    if (found_root.is_empty()) found_root = root;
                    break;
                }
                if (std::strcmp(sp.id, "sam21-tiny-fp16") == 0 && check_sam21_dir(root, enc, dec)) {
                    installed = true;
                    found_path = root;
                    if (found_root.is_empty()) found_root = root;
                    break;
                }
            } else if (std::strcmp(sp.schema, "mobilesam") == 0) {
                String enc, dec;
                String sub = root.path_join(sp.subdir);
                if (check_mobilesam_dir(sub, enc, dec)) {
                    installed = true;
                    found_path = sub;
                    if (found_root.is_empty()) found_root = root;
                    break;
                }
            } else if (std::strcmp(sp.schema, "lama") == 0) {
                String lp;
                if (check_lama_file(root, lp)) {
                    installed = true;
                    found_path = lp;
                    if (found_root.is_empty()) found_root = root;
                    break;
                }
            }
        }

        m["installed"] = installed;
        m["path"] = found_path;
        models_arr.push_back(m);

        if (installed && std::strcmp(sp.category, "semantic") == 0 && best_sam_dir.is_empty()) {
            best_sam_dir = found_path;
            best_sam_id = String(sp.id);
        }
        if (installed && std::strcmp(sp.category, "inpaint") == 0 && best_lama_path.is_empty()) {
            best_lama_path = found_path;
        }
    }

    String best_sky_seg_path;
    for (const String &root : roots) {
        String sp_path;
        if (check_sky_seg_file(root, sp_path)) {
            best_sky_seg_path = sp_path;
            break;
        }
    }

    out["models"] = models_arr;
    out["sam_ready"] = !best_sam_dir.is_empty();
    out["sam_dir"] = best_sam_dir;
    out["sam_id"] = best_sam_id;
    out["lama_ready"] = !best_lama_path.is_empty();
    out["lama_path"] = best_lama_path;
    out["sky_seg_ready"] = !best_sky_seg_path.is_empty();
    out["sky_seg_path"] = best_sky_seg_path;
    out["models_root"] = found_root.is_empty() ? get_primary_models_dir() : found_root;
    out["primary_writable_dir"] = get_primary_models_dir();
    out["searched_roots"] = searched_roots;
    return out;
}

bool SplatAIRuntime::initialize_runtime(const String &p_dll_dir) {
    if (impl_->initialized) return true;
#if defined(_WIN32) && defined(SPLAT_HAS_ORT_DML)
    std::vector<String> candidates;
    if (!p_dll_dir.is_empty()) candidates.push_back(p_dll_dir.path_join("onnxruntime.dll"));
    if (ProjectSettings::get_singleton()) {
        String bin_dir = ProjectSettings::get_singleton()->globalize_path("res://bin/windows");
        candidates.push_back(bin_dir.path_join("onnxruntime.dll"));
    }
    if (OS::get_singleton()) {
        String exe_dir = OS::get_singleton()->get_executable_path().replace("\\", "/").get_base_dir();
        candidates.push_back(exe_dir.path_join("onnxruntime.dll"));
        candidates.push_back(exe_dir.get_base_dir().path_join("project/bin/windows/onnxruntime.dll"));
    }
    candidates.push_back("onnxruntime.dll");

    for (const String &c : candidates) {
        impl_->h_ort = LoadLibraryW(utf8_to_wide(c).c_str());
        if (impl_->h_ort) break;
    }
    if (!impl_->h_ort) {
        impl_->last_error = "onnxruntime.dll not found";
        return false;
    }

    using GetApiBaseFn = const OrtApiBase *(ORT_API_CALL *)();
    auto get_base = reinterpret_cast<GetApiBaseFn>(GetProcAddress(impl_->h_ort, "OrtGetApiBase"));
    if (!get_base) { impl_->last_error = "OrtGetApiBase missing"; return false; }
    impl_->api = get_base()->GetApi(ORT_API_VERSION);
    if (!impl_->api) { impl_->last_error = "ORT API version mismatch"; return false; }

    OrtStatus *st = impl_->api->CreateEnv(ORT_LOGGING_LEVEL_WARNING, "SplatConvertV2", &impl_->env);
    if (st) { impl_->api->ReleaseStatus(st); impl_->last_error = "CreateEnv failed"; return false; }

    st = impl_->api->CreateSessionOptions(&impl_->sess_opts);
    if (st) { impl_->api->ReleaseStatus(st); return false; }
    impl_->api->SetIntraOpNumThreads(impl_->sess_opts, 4);
    impl_->api->SetSessionGraphOptimizationLevel(impl_->sess_opts, ORT_ENABLE_BASIC);
    impl_->api->DisableMemPattern(impl_->sess_opts);
    impl_->api->SetSessionExecutionMode(impl_->sess_opts, ORT_SEQUENTIAL);

    // Prepare CPU fallback session options too
    st = impl_->api->CreateSessionOptions(&impl_->cpu_opts);
    if (!st && impl_->cpu_opts) {
        impl_->api->SetIntraOpNumThreads(impl_->cpu_opts, 4);
        impl_->api->SetSessionGraphOptimizationLevel(impl_->cpu_opts, ORT_ENABLE_ALL);
    } else if (st) {
        impl_->api->ReleaseStatus(st);
    }

    // Prefer DirectML (works on NVIDIA, AMD, and Intel GPUs without 1.5GB CUDA!)
    using AppendDmlFn = OrtStatus *(ORT_API_CALL *)(OrtSessionOptions *, int);
    auto append_dml = reinterpret_cast<AppendDmlFn>(GetProcAddress(impl_->h_ort, "OrtSessionOptionsAppendExecutionProvider_DML"));
    if (append_dml) {
        OrtStatus *dst = append_dml(impl_->sess_opts, 0);
        if (!dst) {
            impl_->using_dml = true;
            impl_->provider_name = "DirectML (GPU)";
        } else {
            impl_->api->ReleaseStatus(dst);
            impl_->provider_name = "CPU";
        }
    } else {
        impl_->provider_name = "CPU";
    }
    impl_->initialized = true;
    return true;
#else
    impl_->last_error = "ONNX Runtime DirectML only compiled on Win64";
    return false;
#endif
}

Dictionary SplatAIRuntime::load_sam21_models(const String &p_model_dir) {
    Dictionary res;
    if (!initialize_runtime()) {
        res["ok"] = false; res["error"] = impl_->last_error; return res;
    }
    unload_sam21();
#if defined(_WIN32) && defined(SPLAT_HAS_ORT_DML)
    String enc_p, dec_p;
    String schema;
    if (check_sam21_dir(p_model_dir, enc_p, dec_p)) {
        schema = "sam21-hf";
    } else if (check_mobilesam_dir(p_model_dir, enc_p, dec_p)) {
        schema = "mobilesam";
    } else {
        res["ok"] = false;
        res["error"] = "SAM 2.1 / MobileSAM ONNX files not found in: " + p_model_dir;
        return res;
    }

    OrtSessionOptions *opts = impl_->sess_opts;
    OrtStatus *s1 = impl_->api->CreateSession(impl_->env, utf8_to_wide(enc_p).c_str(), opts, &impl_->sam_enc_sess);
    if (s1 && impl_->using_dml && impl_->cpu_opts) {
        impl_->api->ReleaseStatus(s1);
        opts = impl_->cpu_opts;
        s1 = impl_->api->CreateSession(impl_->env, utf8_to_wide(enc_p).c_str(), opts, &impl_->sam_enc_sess);
        if (!s1) {
            impl_->using_dml = false;
            impl_->provider_name = "CPU";
        }
    }
    if (s1) {
        impl_->last_error = String::utf8(impl_->api->GetErrorMessage(s1));
        impl_->api->ReleaseStatus(s1);
        res["ok"] = false; res["error"] = impl_->last_error; return res;
    }

    OrtStatus *s2 = impl_->api->CreateSession(impl_->env, utf8_to_wide(dec_p).c_str(), opts, &impl_->sam_dec_sess);
    if (s2) {
        impl_->last_error = String::utf8(impl_->api->GetErrorMessage(s2));
        impl_->api->ReleaseStatus(s2);
        unload_sam21();
        res["ok"] = false; res["error"] = impl_->last_error; return res;
    }

    impl_->sam_loaded = true;
    impl_->sam_schema = schema;
    impl_->sam_loaded_dir = p_model_dir;
    String low = to_lower_ascii(p_model_dir);
    if (schema == "mobilesam") {
        impl_->sam_model_id = "mobilesam";
        impl_->sam_model_name = "MobileSAM (Fast)";
    } else if (low.find("small") >= 0) {
        impl_->sam_model_id = "sam21-small-fp16";
        impl_->sam_model_name = "SAM 2.1 Hiera Small (FP16)";
    } else {
        impl_->sam_model_id = "sam21-tiny-fp16";
        impl_->sam_model_name = "SAM 2.1 Hiera Tiny (FP16)";
    }

    res["ok"] = true;
    res["provider"] = impl_->provider_name;
    res["schema"] = impl_->sam_schema;
    res["model_id"] = impl_->sam_model_id;
    res["model_name"] = impl_->sam_model_name;
    res["model_dir"] = p_model_dir;
    return res;
#else
    res["ok"] = false; res["error"] = "ORT unavailable"; return res;
#endif
}

Dictionary SplatAIRuntime::load_sam21_auto(const String &p_preferred_id) {
    Dictionary disc = discover_models();
    Array models = disc.get("models", Array());
    String target_dir;

    if (!p_preferred_id.is_empty()) {
        for (int i = 0; i < models.size(); ++i) {
            Dictionary m = models[i];
            if (String(m.get("id", "")) == p_preferred_id && bool(m.get("installed", false))) {
                target_dir = String(m.get("path", ""));
                break;
            }
        }
    }
    if (target_dir.is_empty()) {
        target_dir = String(disc.get("sam_dir", ""));
    }
    if (target_dir.is_empty()) {
        Dictionary res;
        res["ok"] = false;
        res["missing"] = true;
        res["error"] = "No offline SAM 2.1 / MobileSAM model found";
        res["models_root"] = disc.get("primary_writable_dir", "");
        res["searched_roots"] = disc.get("searched_roots", PackedStringArray());
        return res;
    }
    if (impl_->sam_loaded && impl_->sam_loaded_dir.nocasecmp_to(target_dir) == 0) {
        Dictionary res;
        res["ok"] = true;
        res["provider"] = impl_->provider_name;
        res["schema"] = impl_->sam_schema;
        res["model_id"] = impl_->sam_model_id;
        res["model_name"] = impl_->sam_model_name;
        res["model_dir"] = target_dir;
        res["cached"] = true;
        return res;
    }
    return load_sam21_models(target_dir);
}

Dictionary SplatAIRuntime::sam21_encode_image(const Ref<Image> &p_image, const String &p_frame_key) {
    Dictionary res;
    if (!impl_->sam_loaded || p_image.is_null() || p_image->is_empty()) {
        res["ok"] = false; res["error"] = "SAM 2.1 not loaded or empty image"; return res;
    }
#if defined(_WIN32) && defined(SPLAT_HAS_ORT_DML)
    if (!p_frame_key.is_empty() && p_frame_key == impl_->cached_frame_key && !impl_->sam_embed_data.empty()) {
        res["ok"] = true;
        res["cached"] = true;
        res["embedding_count"] = int32_t(impl_->sam_embed_data.size());
        return res;
    }

    uint64_t t0 = Time::get_singleton() ? Time::get_singleton()->get_ticks_usec() : 0u;
    impl_->enc_orig_w = p_image->get_width();
    impl_->enc_orig_h = p_image->get_height();

    Ref<Image> img = p_image->duplicate();
    img->convert(Image::FORMAT_RGB8);
    if (img->get_width() != 1024 || img->get_height() != 1024) {
        img->resize(1024, 1024, Image::INTERPOLATE_BILINEAR);
    }
    PackedByteArray bytes = img->get_data();
    const uint8_t *src = bytes.ptr();

    // Exact V1.9 sam-runtime.js ImageNet normalize (CHW float32 [1, 3, 1024, 1024])
    constexpr float mean[3] = {0.485f, 0.456f, 0.406f};
    constexpr float stdv[3] = {0.229f, 0.224f, 0.225f};
    const size_t plane = 1024u * 1024u;
    std::vector<float> input_tensor(3u * plane);
    for (size_t i = 0; i < plane; ++i) {
        input_tensor[0 * plane + i] = (float(src[i * 3 + 0]) / 255.0f - mean[0]) / stdv[0];
        input_tensor[1 * plane + i] = (float(src[i * 3 + 1]) / 255.0f - mean[1]) / stdv[1];
        input_tensor[2 * plane + i] = (float(src[i * 3 + 2]) / 255.0f - mean[2]) / stdv[2];
    }

    OrtMemoryInfo *mem = nullptr;
    impl_->api->CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &mem);
    int64_t in_shape[4] = {1, 3, 1024, 1024};
    OrtValue *in_val = nullptr;
    impl_->api->CreateTensorWithDataAsOrtValue(mem, input_tensor.data(), input_tensor.size() * sizeof(float), in_shape, 4, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &in_val);

    OrtAllocator *alloc = nullptr;
    impl_->api->GetAllocatorWithDefaultOptions(&alloc);
    char *in_name = nullptr;
    impl_->api->SessionGetInputName(impl_->sam_enc_sess, 0, alloc, &in_name);
    size_t out_cnt = 0;
    impl_->api->SessionGetOutputCount(impl_->sam_enc_sess, &out_cnt);
    std::vector<char *> out_names(out_cnt);
    std::vector<const char *> out_cnames(out_cnt);
    for (size_t i = 0; i < out_cnt; ++i) {
        impl_->api->SessionGetOutputName(impl_->sam_enc_sess, i, alloc, &out_names[i]);
        out_cnames[i] = out_names[i];
    }

    const char *in_cnames[1] = {in_name};
    std::vector<OrtValue *> out_vals(out_cnt, nullptr);
    OrtStatus *st = impl_->api->Run(impl_->sam_enc_sess, nullptr, in_cnames, &in_val, 1, out_cnames.data(), out_cnt, out_vals.data());

    impl_->sam_embed_data.clear();
    impl_->sam_embed_shapes.clear();
    impl_->sam_enc_out_names.clear();
    impl_->cached_frame_key = "";
    if (!st) {
        for (size_t i = 0; i < out_cnt; ++i) {
            OrtTensorTypeAndShapeInfo *info = nullptr;
            impl_->api->GetTensorTypeAndShape(out_vals[i], &info);
            size_t dims = 0;
            impl_->api->GetDimensionsCount(info, &dims);
            std::vector<int64_t> sh(dims);
            impl_->api->GetDimensions(info, sh.data(), dims);
            size_t elems = 0;
            impl_->api->GetTensorShapeElementCount(info, &elems);
            float *fp = nullptr;
            impl_->api->GetTensorMutableData(out_vals[i], reinterpret_cast<void **>(&fp));
            impl_->sam_embed_data.emplace_back(fp, fp + elems);
            impl_->sam_embed_shapes.push_back(std::move(sh));
            impl_->sam_enc_out_names.emplace_back(out_names[i]);
            impl_->api->ReleaseTensorTypeAndShapeInfo(info);
            impl_->api->ReleaseValue(out_vals[i]);
        }
        impl_->cached_frame_key = p_frame_key;
        double ms = Time::get_singleton() ? double(Time::get_singleton()->get_ticks_usec() - t0) / 1000.0 : 0.0;
        res["ok"] = true;
        res["cached"] = false;
        res["embedding_count"] = int32_t(out_cnt);
        res["elapsed_ms"] = ms;
    } else {
        impl_->last_error = String::utf8(impl_->api->GetErrorMessage(st));
        impl_->api->ReleaseStatus(st);
        res["ok"] = false;
        res["error"] = impl_->last_error;
    }

    impl_->api->AllocatorFree(alloc, in_name);
    for (char *cn : out_names) impl_->api->AllocatorFree(alloc, cn);
    impl_->api->ReleaseValue(in_val);
    impl_->api->ReleaseMemoryInfo(mem);
    return res;
#else
    res["ok"] = false; return res;
#endif
}

Dictionary SplatAIRuntime::sam21_decode_mask(
    const PackedVector2Array &p_points_norm,
    const PackedInt32Array &p_labels,
    const Vector4 &p_box_norm,
    bool p_has_box,
    int32_t p_out_w,
    int32_t p_out_h,
    float p_reference_area_ratio) {

    Dictionary res;
    if (!impl_->sam_loaded) { res["ok"] = false; res["error"] = "SAM 2.1 not loaded"; return res; }
#if defined(_WIN32) && defined(SPLAT_HAS_ORT_DML)
    if (impl_->sam_embed_data.empty()) {
        res["ok"] = false; res["error"] = "Call sam21_encode_image() first"; return res;
    }

    const float bx0_n = std::clamp(std::min(p_box_norm.x, p_box_norm.z), 0.0f, 1.0f);
    const float by0_n = std::clamp(std::min(p_box_norm.y, p_box_norm.w), 0.0f, 1.0f);
    const float bx1_n = std::clamp(std::max(p_box_norm.x, p_box_norm.z), 0.0f, 1.0f);
    const float by1_n = std::clamp(std::max(p_box_norm.y, p_box_norm.w), 0.0f, 1.0f);
    float box_data[4] = {bx0_n * 1024.0f, by0_n * 1024.0f, bx1_n * 1024.0f, by1_n * 1024.0f};

    std::vector<float> coords;
    std::vector<int64_t> labels_i64;
    std::vector<float> labels_f32;

    if (impl_->sam_schema == "mobilesam" && p_has_box) {
        // SAM1 / MobileSAM encodes box corners as point_labels = [2, 3]
        coords.push_back(box_data[0]); coords.push_back(box_data[1]);
        labels_i64.push_back(2); labels_f32.push_back(2.0f);
        coords.push_back(box_data[2]); coords.push_back(box_data[3]);
        labels_i64.push_back(3); labels_f32.push_back(3.0f);
    }
    for (int64_t i = 0; i < p_points_norm.size() && i < p_labels.size(); ++i) {
        coords.push_back(std::clamp(p_points_norm[i].x, 0.0f, 1.0f) * 1024.0f);
        coords.push_back(std::clamp(p_points_norm[i].y, 0.0f, 1.0f) * 1024.0f);
        labels_i64.push_back(int64_t(p_labels[i]));
        labels_f32.push_back(float(p_labels[i]));
    }
    if (!p_has_box && labels_i64.empty()) {
        res["ok"] = false; res["error"] = "Empty prompt"; return res;
    }

    OrtMemoryInfo *mem = nullptr;
    impl_->api->CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &mem);
    OrtAllocator *alloc = nullptr;
    impl_->api->GetAllocatorWithDefaultOptions(&alloc);

    size_t in_cnt = 0, out_cnt = 0;
    impl_->api->SessionGetInputCount(impl_->sam_dec_sess, &in_cnt);
    impl_->api->SessionGetOutputCount(impl_->sam_dec_sess, &out_cnt);
    std::vector<char *> in_names(in_cnt), out_names(out_cnt);
    std::vector<const char *> in_cnames(in_cnt), out_cnames(out_cnt);
    std::vector<OrtValue *> in_vals(in_cnt, nullptr), out_vals(out_cnt, nullptr);

    const int64_t n_pts = int64_t(labels_i64.size());
    static float dummy_f = 0.0f;
    static int64_t dummy_i64 = 0;
    std::vector<float> zero_mask(256u * 256u, 0.0f);
    float orig_im_size[2] = {1024.0f, 1024.0f};

    for (size_t i = 0; i < in_cnt; ++i) {
        impl_->api->SessionGetInputName(impl_->sam_dec_sess, i, alloc, &in_names[i]);
        in_cnames[i] = in_names[i];
        std::string nm(in_names[i]);
        bool matched = false;
        for (size_t e = 0; e < impl_->sam_enc_out_names.size(); ++e) {
            if (nm == impl_->sam_enc_out_names[e] || (impl_->sam_schema == "mobilesam" && nm.find("embed") != std::string::npos)) {
                impl_->api->CreateTensorWithDataAsOrtValue(mem, impl_->sam_embed_data[e].data(),
                    impl_->sam_embed_data[e].size() * sizeof(float),
                    impl_->sam_embed_shapes[e].data(), impl_->sam_embed_shapes[e].size(),
                    ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &in_vals[i]);
                matched = true;
                break;
            }
        }
        if (matched) continue;

        if (nm == "input_boxes") {
            if (p_has_box) {
                int64_t bsh[3] = {1, 1, 4};
                impl_->api->CreateTensorWithDataAsOrtValue(mem, box_data, sizeof(box_data), bsh, 3, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &in_vals[i]);
            } else {
                int64_t bsh[3] = {1, 0, 4};
                impl_->api->CreateTensorWithDataAsOrtValue(mem, &dummy_f, 0, bsh, 3, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &in_vals[i]);
            }
        } else if (nm.find("point_coords") != std::string::npos || nm == "input_points") {
            std::vector<int64_t> sh = (nm == "input_points") ? std::vector<int64_t>{1, 1, n_pts, 2} : std::vector<int64_t>{1, n_pts, 2};
            void *dp = coords.empty() ? static_cast<void *>(&dummy_f) : static_cast<void *>(coords.data());
            impl_->api->CreateTensorWithDataAsOrtValue(mem, dp, coords.size() * sizeof(float), sh.data(), sh.size(), ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &in_vals[i]);
        } else if (nm.find("point_labels") != std::string::npos || nm == "input_labels") {
            OrtTypeInfo *ti = nullptr;
            impl_->api->SessionGetInputTypeInfo(impl_->sam_dec_sess, i, &ti);
            const OrtTensorTypeAndShapeInfo *tsi = nullptr;
            impl_->api->CastTypeInfoToTensorInfo(ti, &tsi);
            ONNXTensorElementDataType dt = ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64;
            impl_->api->GetTensorElementType(tsi, &dt);
            impl_->api->ReleaseTypeInfo(ti);
            std::vector<int64_t> sh = (nm == "input_labels") ? std::vector<int64_t>{1, 1, n_pts} : std::vector<int64_t>{1, n_pts};
            if (dt == ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64) {
                void *dp = labels_i64.empty() ? static_cast<void *>(&dummy_i64) : static_cast<void *>(labels_i64.data());
                impl_->api->CreateTensorWithDataAsOrtValue(mem, dp, labels_i64.size() * sizeof(int64_t), sh.data(), sh.size(), ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64, &in_vals[i]);
            } else {
                void *dp = labels_f32.empty() ? static_cast<void *>(&dummy_f) : static_cast<void *>(labels_f32.data());
                impl_->api->CreateTensorWithDataAsOrtValue(mem, dp, labels_f32.size() * sizeof(float), sh.data(), sh.size(), ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &in_vals[i]);
            }
        } else if (nm == "mask_input") {
            int64_t msh[4] = {1, 1, 256, 256};
            impl_->api->CreateTensorWithDataAsOrtValue(mem, zero_mask.data(), zero_mask.size() * sizeof(float), msh, 4, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &in_vals[i]);
        } else if (nm == "has_mask_input") {
            int64_t hsh[1] = {1};
            impl_->api->CreateTensorWithDataAsOrtValue(mem, &dummy_f, sizeof(float), hsh, 1, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &in_vals[i]);
        } else if (nm == "orig_im_size" || nm == "img_size") {
            int64_t osh[1] = {2};
            impl_->api->CreateTensorWithDataAsOrtValue(mem, orig_im_size, sizeof(orig_im_size), osh, 1, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &in_vals[i]);
        } else {
            int64_t z_sh[1] = {1};
            impl_->api->CreateTensorWithDataAsOrtValue(mem, &dummy_f, sizeof(float), z_sh, 1, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &in_vals[i]);
        }
    }
    for (size_t i = 0; i < out_cnt; ++i) {
        impl_->api->SessionGetOutputName(impl_->sam_dec_sess, i, alloc, &out_names[i]);
        out_cnames[i] = out_names[i];
    }

    OrtStatus *st = impl_->api->Run(impl_->sam_dec_sess, nullptr, in_cnames.data(), in_vals.data(), in_cnt, out_cnames.data(), out_cnt, out_vals.data());
    if (!st && out_cnt > 0) {
        int mask_idx = 0;
        int iou_idx = -1;
        int obj_idx = -1;
        for (size_t i = 0; i < out_cnt; ++i) {
            std::string nm(out_names[i]);
            if (nm == "pred_masks" || nm == "masks" || nm == "low_res_masks" || (nm.find("mask") != std::string::npos && mask_idx == 0)) {
                mask_idx = int(i);
            }
            if (nm == "iou_scores" || nm == "iou_predictions" || nm.find("iou") != std::string::npos) {
                iou_idx = int(i);
            }
            if (nm == "object_score_logits" || nm.find("object_score") != std::string::npos) {
                obj_idx = int(i);
            }
        }

        OrtTensorTypeAndShapeInfo *info = nullptr;
        impl_->api->GetTensorTypeAndShape(out_vals[mask_idx], &info);
        size_t dims = 0; impl_->api->GetDimensionsCount(info, &dims);
        std::vector<int64_t> sh(dims); impl_->api->GetDimensions(info, sh.data(), dims);
        size_t mask_total_elems = 0;
        impl_->api->GetTensorShapeElementCount(info, &mask_total_elems);
        int mh = int(sh[dims - 2]), mw = int(sh[dims - 1]);
        size_t plane = static_cast<size_t>(mh) * static_cast<size_t>(mw);
        float *all_logits = nullptr;
        impl_->api->GetTensorMutableData(out_vals[mask_idx], reinterpret_cast<void **>(&all_logits));
        impl_->api->ReleaseTensorTypeAndShapeInfo(info);

        // Read IoU scores across all multimask candidates (exact V1.9 sam-runtime.js:406-443!)
        std::vector<float> scores;
        if (iou_idx >= 0 && out_vals[iou_idx]) {
            OrtTensorTypeAndShapeInfo *ii = nullptr;
            impl_->api->GetTensorTypeAndShape(out_vals[iou_idx], &ii);
            size_t sc_elems = 0;
            impl_->api->GetTensorShapeElementCount(ii, &sc_elems);
            float *sp = nullptr;
            impl_->api->GetTensorMutableData(out_vals[iou_idx], reinterpret_cast<void **>(&sp));
            scores.assign(sp, sp + sc_elems);
            impl_->api->ReleaseTensorTypeAndShapeInfo(ii);
        }
        if (scores.empty()) scores.push_back(0.8f);

        const int num_cand = std::max(1, int(std::min(scores.size(), plane > 0 ? (mask_total_elems / plane) : size_t(1))));
        const int mbx0 = p_has_box ? std::max(0, int(std::floor((bx0_n - 0.05f) * float(mw)))) : 0;
        const int mby0 = p_has_box ? std::max(0, int(std::floor((by0_n - 0.05f) * float(mh)))) : 0;
        const int mbx1 = p_has_box ? std::min(mw - 1, int(std::ceil((bx1_n + 0.05f) * float(mw)))) : (mw - 1);
        const int mby1 = p_has_box ? std::min(mh - 1, int(std::ceil((by1_n + 0.05f) * float(mh)))) : (mh - 1);

        int best_k = 0;
        float best_score = -1e30f;
        for (int k = 0; k < num_cand; ++k) {
            int pos = 0;
            int in_box = 0;
            const float *cand = all_logits + size_t(k) * plane;
            for (int my = 0; my < mh; ++my) {
                bool y_in = (my >= mby0 && my <= mby1);
                const float *row = cand + size_t(my) * size_t(mw);
                for (int mx = 0; mx < mw; ++mx) {
                    if (row[mx] > 0.0f) {
                        pos++;
                        if (y_in && mx >= mbx0 && mx <= mbx1) in_box++;
                    }
                }
            }
            float ratio = float(pos) / float(std::max<size_t>(1, plane));
            if (p_reference_area_ratio > 0.0f &&
                (ratio < p_reference_area_ratio * 0.14f || ratio > std::min(0.75f, p_reference_area_ratio * 4.5f))) {
                continue;
            }
            float in_box_frac = (pos > 0) ? (float(in_box) / float(pos)) : 0.0f;
            float ranked = p_has_box ? (scores[size_t(k)] * (0.35f + 0.65f * in_box_frac)) : scores[size_t(k)];
            if (ranked > best_score) {
                best_score = ranked;
                best_k = k;
            }
        }
        if (best_score < -1e20f) {
            for (int k = 0; k < num_cand; ++k) {
                if (scores[size_t(k)] > best_score) {
                    best_score = scores[size_t(k)];
                    best_k = k;
                }
            }
        }

        // Object presence score (SAM 2.1 object_score_logits)
        float object_score = 0.95f;
        if (obj_idx >= 0 && out_vals[obj_idx]) {
            OrtTensorTypeAndShapeInfo *oi = nullptr;
            impl_->api->GetTensorTypeAndShape(out_vals[obj_idx], &oi);
            size_t oe = 0;
            impl_->api->GetTensorShapeElementCount(oi, &oe);
            if (oe > 0) {
                float *op = nullptr;
                impl_->api->GetTensorMutableData(out_vals[obj_idx], reinterpret_cast<void **>(&op));
                object_score = fast_sigmoid(op[0]);
            }
            impl_->api->ReleaseTensorTypeAndShapeInfo(oi);
        }

        const int dst_w = (p_out_w > 0) ? p_out_w : mw;
        const int dst_h = (p_out_h > 0) ? p_out_h : mh;
        PackedByteArray mask_bytes, conf_bytes;
        int32_t pos_pixels = 0;
        project_logits_to_mask(all_logits + size_t(best_k) * plane, mw, mh, dst_w, dst_h, mask_bytes, conf_bytes, pos_pixels);

        Ref<Image> mask_img = Image::create_from_data(dst_w, dst_h, false, Image::FORMAT_L8, mask_bytes);
        Ref<Image> conf_img = Image::create_from_data(dst_w, dst_h, false, Image::FORMAT_L8, conf_bytes);

        // Extract 256-D L2-normalized semantic prototype from image_embeddings.2 (or first embedding)
        size_t main_emb_idx = 0;
        for (size_t e = 0; e < impl_->sam_enc_out_names.size(); ++e) {
            if (impl_->sam_enc_out_names[e] == "image_embeddings.2") {
                main_emb_idx = e;
                break;
            }
        }
        PackedFloat32Array proto = extract_masked_prototype(
            impl_->sam_embed_data[main_emb_idx],
            impl_->sam_embed_shapes[main_emb_idx],
            mask_bytes.ptr(), dst_w, dst_h);

        res["ok"] = true;
        res["mask"] = mask_img;
        res["confidence"] = conf_img;
        res["predicted_iou"] = scores[size_t(best_k)];
        res["object_score"] = object_score;
        res["prototype"] = proto;
        res["best_candidate"] = best_k;
        res["mask_area_ratio"] = float(pos_pixels) / float(std::max(1, dst_w * dst_h));
        res["width"] = dst_w;
        res["height"] = dst_h;
    } else {
        impl_->last_error = st ? String::utf8(impl_->api->GetErrorMessage(st)) : String("No output");
        if (st) impl_->api->ReleaseStatus(st);
        res["ok"] = false; res["error"] = impl_->last_error;
    }

    for (auto *v : in_vals) if (v) impl_->api->ReleaseValue(v);
    for (auto *v : out_vals) if (v) impl_->api->ReleaseValue(v);
    for (char *s : in_names) impl_->api->AllocatorFree(alloc, s);
    for (char *s : out_names) impl_->api->AllocatorFree(alloc, s);
    impl_->api->ReleaseMemoryInfo(mem);
    return res;
#else
    res["ok"] = false; return res;
#endif
}

Dictionary SplatAIRuntime::segment_box_fallback(
    const Ref<Image> &p_image,
    const Vector4 &p_box_norm,
    int32_t p_out_w,
    int32_t p_out_h) const {

    Dictionary res;
    if (p_image.is_null() || p_image->is_empty()) {
        res["ok"] = false; res["error"] = "Empty image"; return res;
    }
    Ref<Image> rgb = p_image->duplicate();
    rgb->convert(Image::FORMAT_RGB8);
    const int src_w = rgb->get_width();
    const int src_h = rgb->get_height();
    const int out_w = std::max(32, p_out_w);
    const int out_h = std::max(32, p_out_h);
    const PackedByteArray bytes = rgb->get_data();
    const uint8_t *sp = bytes.ptr();

    const float bx0_n = std::clamp(std::min(p_box_norm.x, p_box_norm.z), 0.0f, 1.0f);
    const float by0_n = std::clamp(std::min(p_box_norm.y, p_box_norm.w), 0.0f, 1.0f);
    const float bx1_n = std::clamp(std::max(p_box_norm.x, p_box_norm.z), 0.0f, 1.0f);
    const float by1_n = std::clamp(std::max(p_box_norm.y, p_box_norm.w), 0.0f, 1.0f);

    const int x0 = std::max(0, int(std::floor(bx0_n * float(out_w))));
    const int y0 = std::max(0, int(std::floor(by0_n * float(out_h))));
    const int x1 = std::min(out_w - 1, int(std::ceil(bx1_n * float(out_w))));
    const int y1 = std::min(out_h - 1, int(std::ceil(by1_n * float(out_h))));
    const float cx = 0.5f * float(x0 + x1);
    const float cy = 0.5f * float(y0 + y1);
    const float rx = std::max(1.0f, 0.5f * float(x1 - x0));
    const float ry = std::max(1.0f, 0.5f * float(y1 - y0));

    auto sample_rgb = [&](int x, int y, float &r, float &g, float &b) {
        int sx = std::clamp(int((float(x) / float(out_w)) * float(src_w)), 0, src_w - 1);
        int sy = std::clamp(int((float(y) / float(out_h)) * float(src_h)), 0, src_h - 1);
        size_t off = (size_t(sy) * size_t(src_w) + size_t(sx)) * 3u;
        r = float(sp[off]); g = float(sp[off + 1]); b = float(sp[off + 2]);
    };

    float fg_r = 0, fg_g = 0, fg_b = 0, bg_r = 0, bg_g = 0, bg_b = 0;
    int fg_n = 0, bg_n = 0;
    for (int y = y0; y <= y1; y += 2) {
        for (int x = x0; x <= x1; x += 2) {
            float dx = (float(x) - cx) / rx, dy = (float(y) - cy) / ry;
            float r2 = dx * dx + dy * dy;
            float cr, cg, cb;
            sample_rgb(x, y, cr, cg, cb);
            if (r2 < 0.25f) { fg_r += cr; fg_g += cg; fg_b += cb; fg_n++; }
            else if (r2 > 0.85f) { bg_r += cr; bg_g += cg; bg_b += cb; bg_n++; }
        }
    }
    if (fg_n > 0) { fg_r /= float(fg_n); fg_g /= float(fg_n); fg_b /= float(fg_n); }
    if (bg_n > 0) { bg_r /= float(bg_n); bg_g /= float(bg_n); bg_b /= float(bg_n); }

    PackedFloat32Array proto;
    proto.resize(3);
    float pr = fg_r / 255.0f, pg = fg_g / 255.0f, pb = fg_b / 255.0f;
    float pn = std::sqrt(pr * pr + pg * pg + pb * pb);
    if (pn < 1e-6f) pn = 1.0f;
    proto[0] = pr / pn; proto[1] = pg / pn; proto[2] = pb / pn;

    PackedByteArray mask_bytes, conf_bytes;
    mask_bytes.resize(static_cast<int64_t>(out_w) * static_cast<int64_t>(out_h));
    conf_bytes.resize(static_cast<int64_t>(out_w) * static_cast<int64_t>(out_h));
    std::memset(mask_bytes.ptrw(), 0, size_t(mask_bytes.size()));
    std::memset(conf_bytes.ptrw(), 0, size_t(conf_bytes.size()));
    uint8_t *mp = mask_bytes.ptrw();
    uint8_t *cp = conf_bytes.ptrw();
    int32_t pos = 0;

    for (int y = y0; y <= y1; ++y) {
        for (int x = x0; x <= x1; ++x) {
            float dx = (float(x) - cx) / rx, dy = (float(y) - cy) / ry;
            float r2 = dx * dx + dy * dy;
            if (r2 > 1.0f) continue;
            float cr, cg, cb;
            sample_rgb(x, y, cr, cg, cb);
            float d_fg = std::sqrt((cr - fg_r) * (cr - fg_r) + (cg - fg_g) * (cg - fg_g) + (cb - fg_b) * (cb - fg_b));
            float d_bg = std::sqrt((cr - bg_r) * (cr - bg_r) + (cg - bg_g) * (cg - bg_g) + (cb - bg_b) * (cb - bg_b));
            if (d_fg <= d_bg * 1.15f || r2 < 0.32f) {
                size_t idx = size_t(y) * size_t(out_w) + size_t(x);
                mp[idx] = 255u;
                cp[idx] = uint8_t(std::lround(255.0f * std::max(0.55f, 1.0f - r2 * 0.4f)));
                pos++;
            }
        }
    }

    res["ok"] = true;
    res["fallback"] = true;
    res["mask"] = Image::create_from_data(out_w, out_h, false, Image::FORMAT_L8, mask_bytes);
    res["confidence"] = Image::create_from_data(out_w, out_h, false, Image::FORMAT_L8, conf_bytes);
    res["predicted_iou"] = 0.75f;
    res["object_score"] = 0.90f;
    res["prototype"] = proto;
    res["mask_area_ratio"] = float(pos) / float(std::max(1, out_w * out_h));
    res["width"] = out_w;
    res["height"] = out_h;
    return res;
}

float SplatAIRuntime::cosine_similarity(const PackedFloat32Array &p_a, const PackedFloat32Array &p_b) {
    if (p_a.is_empty() || p_a.size() != p_b.size()) return 0.0f;
    const float *a = p_a.ptr();
    const float *b = p_b.ptr();
    double dot = 0.0;
    for (int64_t i = 0; i < p_a.size(); ++i) dot += double(a[i]) * double(b[i]);
    return float(dot);
}

void SplatAIRuntime::unload_sam21() {
#if defined(_WIN32) && defined(SPLAT_HAS_ORT_DML)
    if (impl_->api) {
        if (impl_->sam_enc_sess) { impl_->api->ReleaseSession(impl_->sam_enc_sess); impl_->sam_enc_sess = nullptr; }
        if (impl_->sam_dec_sess) { impl_->api->ReleaseSession(impl_->sam_dec_sess); impl_->sam_dec_sess = nullptr; }
    }
    impl_->sam_embed_data.clear();
    impl_->sam_embed_shapes.clear();
    impl_->sam_enc_out_names.clear();
#endif
    impl_->sam_loaded = false;
    impl_->sam_loaded_dir = "";
    impl_->cached_frame_key = "";
}

Dictionary SplatAIRuntime::load_lama_model(const String &p_model_path) {
    Dictionary res;
    if (!initialize_runtime()) { res["ok"] = false; res["error"] = impl_->last_error; return res; }
    unload_lama();
#if defined(_WIN32) && defined(SPLAT_HAS_ORT_DML)
    if (!FileAccess::file_exists(p_model_path)) {
        res["ok"] = false; res["missing"] = true; res["error"] = "LaMa ONNX not found: " + p_model_path;
        return res;
    }
    std::wstring wp = utf8_to_wide(p_model_path);
    OrtStatus *st = impl_->api->CreateSession(impl_->env, wp.c_str(), impl_->sess_opts, &impl_->lama_sess);
    if (st && impl_->using_dml && impl_->cpu_opts) {
        impl_->api->ReleaseStatus(st);
        st = impl_->api->CreateSession(impl_->env, wp.c_str(), impl_->cpu_opts, &impl_->lama_sess);
    }
    if (st) {
        impl_->last_error = String::utf8(impl_->api->GetErrorMessage(st));
        impl_->api->ReleaseStatus(st);
        res["ok"] = false; res["error"] = impl_->last_error; return res;
    }
    impl_->lama_loaded = true;
    impl_->lama_loaded_path = p_model_path;
    res["ok"] = true;
    res["provider"] = impl_->provider_name;
    res["model_path"] = p_model_path;
    return res;
#else
    res["ok"] = false; return res;
#endif
}

Dictionary SplatAIRuntime::load_lama_auto() {
    Dictionary disc = discover_models();
    String lp = String(disc.get("lama_path", ""));
    if (lp.is_empty()) {
        Dictionary res;
        res["ok"] = false;
        res["missing"] = true;
        res["error"] = "LaMa FP32 ONNX (lama_fp32.onnx) not installed locally";
        res["models_root"] = disc.get("primary_writable_dir", "");
        res["searched_roots"] = disc.get("searched_roots", PackedStringArray());
        return res;
    }
    if (impl_->lama_loaded && impl_->lama_loaded_path.nocasecmp_to(lp) == 0) {
        Dictionary res;
        res["ok"] = true;
        res["provider"] = impl_->provider_name;
        res["model_path"] = lp;
        res["cached"] = true;
        return res;
    }
    return load_lama_model(lp);
}

Dictionary SplatAIRuntime::lama_inpaint(const Ref<Image> &p_rgb_image, const Ref<Image> &p_mask_image) {
    Dictionary res;
    if (!impl_->lama_loaded || p_rgb_image.is_null() || p_mask_image.is_null()) {
        res["ok"] = false; res["error"] = "LaMa not loaded or invalid image"; return res;
    }
#if defined(_WIN32) && defined(SPLAT_HAS_ORT_DML)
    uint64_t t0 = Time::get_singleton() ? Time::get_singleton()->get_ticks_usec() : 0u;
    Ref<Image> rgb = p_rgb_image->duplicate();
    rgb->convert(Image::FORMAT_RGB8);
    if (rgb->get_width() != 512 || rgb->get_height() != 512) rgb->resize(512, 512, Image::INTERPOLATE_BILINEAR);

    Ref<Image> msk = p_mask_image->duplicate();
    msk->convert(Image::FORMAT_L8);
    if (msk->get_width() != 512 || msk->get_height() != 512) msk->resize(512, 512, Image::INTERPOLATE_NEAREST);

    PackedByteArray rgb_bytes = rgb->get_data();
    PackedByteArray msk_bytes = msk->get_data();
    const uint8_t *rp = rgb_bytes.ptr();
    const uint8_t *mp = msk_bytes.ptr();

    constexpr size_t P = 512u * 512u;
    std::vector<float> img_t(3u * P), msk_t(P);
    for (size_t i = 0; i < P; ++i) {
        float m = (mp[i] > 127u) ? 1.0f : 0.0f;
        float keep = 1.0f - m;
        msk_t[i] = m;
        // Zero-out hole pixels so LaMa doesn't leak void background color (exact V1.9 lama-runtime.js:116)
        img_t[0 * P + i] = (float(rp[i * 3 + 0]) / 255.0f) * keep;
        img_t[1 * P + i] = (float(rp[i * 3 + 1]) / 255.0f) * keep;
        img_t[2 * P + i] = (float(rp[i * 3 + 2]) / 255.0f) * keep;
    }

    OrtAllocator *alloc = nullptr;
    impl_->api->GetAllocatorWithDefaultOptions(&alloc);
    size_t in_cnt = 0, out_cnt = 0;
    impl_->api->SessionGetInputCount(impl_->lama_sess, &in_cnt);
    impl_->api->SessionGetOutputCount(impl_->lama_sess, &out_cnt);
    std::vector<char *> in_names(in_cnt, nullptr);
    std::vector<char *> out_names(out_cnt, nullptr);
    std::string img_name = "image";
    std::string msk_name = "mask";
    std::string out_name = "output";
    for (size_t i = 0; i < in_cnt; ++i) {
        impl_->api->SessionGetInputName(impl_->lama_sess, i, alloc, &in_names[i]);
        String ln = String::utf8(in_names[i]).to_lower();
        if (ln.find("mask") >= 0) msk_name = in_names[i];
        else if (ln.find("img") >= 0 || ln.find("image") >= 0) img_name = in_names[i];
    }
    if (in_cnt >= 2 && img_name == msk_name) {
        img_name = in_names[0];
        msk_name = in_names[1];
    }
    if (out_cnt >= 1) {
        impl_->api->SessionGetOutputName(impl_->lama_sess, 0, alloc, &out_names[0]);
        out_name = out_names[0];
    }

    OrtMemoryInfo *mem = nullptr;
    impl_->api->CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &mem);
    int64_t sh_i[4] = {1, 3, 512, 512}, sh_m[4] = {1, 1, 512, 512};
    OrtValue *vi = nullptr, *vm = nullptr, *vo = nullptr;
    impl_->api->CreateTensorWithDataAsOrtValue(mem, img_t.data(), img_t.size() * sizeof(float), sh_i, 4, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &vi);
    impl_->api->CreateTensorWithDataAsOrtValue(mem, msk_t.data(), msk_t.size() * sizeof(float), sh_m, 4, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &vm);
    const char *ins[2] = {img_name.c_str(), msk_name.c_str()};
    const char *outs[1] = {out_name.c_str()};
    OrtValue *in_arr[2] = {vi, vm};
    OrtStatus *st = impl_->api->Run(impl_->lama_sess, nullptr, ins, in_arr, 2, outs, 1, &vo);
    if (!st && vo) {
        float *op = nullptr;
        impl_->api->GetTensorMutableData(vo, reinterpret_cast<void **>(&op));
        PackedByteArray out_b;
        out_b.resize(static_cast<int64_t>(P * 3u));
        uint8_t *dst = out_b.ptrw();
        // Strided full-tensor scan to reliably detect [0..255] vs [0..1] output scale (exact V1.9 lama-runtime.js:133-137)
        float mx = 0.0f;
        for (size_t i = 0; i < 3u * P; i += 257u) {
            if (op[i] > mx) mx = op[i];
        }
        const float scale = (mx <= 2.0f) ? 255.0f : 1.0f;
        for (size_t i = 0; i < P; ++i) {
            dst[i * 3 + 0] = uint8_t(std::clamp(std::lround(op[0 * P + i] * scale), 0L, 255L));
            dst[i * 3 + 1] = uint8_t(std::clamp(std::lround(op[1 * P + i] * scale), 0L, 255L));
            dst[i * 3 + 2] = uint8_t(std::clamp(std::lround(op[2 * P + i] * scale), 0L, 255L));
        }
        double ms = Time::get_singleton() ? double(Time::get_singleton()->get_ticks_usec() - t0) / 1000.0 : 0.0;
        res["ok"] = true;
        res["image"] = Image::create_from_data(512, 512, false, Image::FORMAT_RGB8, out_b);
        res["provider"] = impl_->provider_name;
        res["elapsed_ms"] = ms;
        impl_->api->ReleaseValue(vo);
    } else {
        impl_->last_error = st ? String::utf8(impl_->api->GetErrorMessage(st)) : String("LaMa run failed");
        if (st) impl_->api->ReleaseStatus(st);
        res["ok"] = false; res["error"] = impl_->last_error;
    }

    for (char *s : in_names) if (s) impl_->api->AllocatorFree(alloc, s);
    for (char *s : out_names) if (s) impl_->api->AllocatorFree(alloc, s);
    impl_->api->ReleaseValue(vi);
    impl_->api->ReleaseValue(vm);
    impl_->api->ReleaseMemoryInfo(mem);
    return res;
#else
    res["ok"] = false; return res;
#endif
}

void SplatAIRuntime::unload_lama() {
#if defined(_WIN32) && defined(SPLAT_HAS_ORT_DML)
    if (impl_->api && impl_->lama_sess) {
        impl_->api->ReleaseSession(impl_->lama_sess);
        impl_->lama_sess = nullptr;
    }
#endif
    impl_->lama_loaded = false;
    impl_->lama_loaded_path = "";
}

Dictionary SplatAIRuntime::load_sky_seg_model(const String &p_model_path) {
    Dictionary res;
    if (!initialize_runtime()) { res["ok"] = false; res["error"] = impl_->last_error; return res; }
    unload_sky_seg();
#if defined(_WIN32) && defined(SPLAT_HAS_ORT_DML)
    if (!FileAccess::file_exists(p_model_path)) {
        res["ok"] = false; res["missing"] = true; res["error"] = "SkySeg ONNX not found: " + p_model_path;
        return res;
    }
    std::wstring wp = utf8_to_wide(p_model_path);
    OrtStatus *st = impl_->api->CreateSession(impl_->env, wp.c_str(), impl_->sess_opts, &impl_->sky_seg_sess);
    if (st && impl_->using_dml && impl_->cpu_opts) {
        impl_->api->ReleaseStatus(st);
        st = impl_->api->CreateSession(impl_->env, wp.c_str(), impl_->cpu_opts, &impl_->sky_seg_sess);
    }
    if (st) {
        impl_->last_error = String::utf8(impl_->api->GetErrorMessage(st));
        impl_->api->ReleaseStatus(st);
        res["ok"] = false; res["error"] = impl_->last_error; return res;
    }
    // Auto-detect static input HxW if fixed (e.g. 320x320 or 384x384 or 512x512)
    impl_->sky_seg_in_w = 384;
    impl_->sky_seg_in_h = 384;
    OrtTypeInfo *ti = nullptr;
    if (!impl_->api->SessionGetInputTypeInfo(impl_->sky_seg_sess, 0, &ti) && ti) {
        const OrtTensorTypeAndShapeInfo *tsi = nullptr;
        if (!impl_->api->CastTypeInfoToTensorInfo(ti, &tsi) && tsi) {
            size_t nd = 0;
            if (!impl_->api->GetDimensionsCount(tsi, &nd) && nd == 4) {
                int64_t dims[4] = {};
                if (!impl_->api->GetDimensions(tsi, dims, 4)) {
                    if (dims[2] >= 128 && dims[2] <= 1024 && dims[3] >= 128 && dims[3] <= 1024) {
                        impl_->sky_seg_in_h = int32_t(dims[2]);
                        impl_->sky_seg_in_w = int32_t(dims[3]);
                    }
                }
            }
        }
        impl_->api->ReleaseTypeInfo(ti);
    }
    impl_->sky_seg_loaded = true;
    impl_->sky_seg_loaded_path = p_model_path;
    res["ok"] = true;
    res["provider"] = impl_->provider_name;
    res["model_path"] = p_model_path;
    res["in_w"] = impl_->sky_seg_in_w;
    res["in_h"] = impl_->sky_seg_in_h;
    return res;
#else
    res["ok"] = false; return res;
#endif
}

Dictionary SplatAIRuntime::load_sky_seg_auto() {
    Dictionary disc = discover_models();
    String sp = String(disc.get("sky_seg_path", ""));
    if (sp.is_empty()) {
        Dictionary res;
        res["ok"] = false;
        res["missing"] = true;
        return res;
    }
    if (impl_->sky_seg_loaded && impl_->sky_seg_loaded_path.nocasecmp_to(sp) == 0) {
        Dictionary res;
        res["ok"] = true;
        res["provider"] = impl_->provider_name;
        res["model_path"] = sp;
        res["cached"] = true;
        return res;
    }
    return load_sky_seg_model(sp);
}

Dictionary SplatAIRuntime::run_sky_seg(const Ref<Image> &p_rgb_image, int32_t p_out_w, int32_t p_out_h) {
    Dictionary res;
    if (!impl_->sky_seg_loaded || p_rgb_image.is_null()) {
        res["ok"] = false; return res;
    }
#if defined(_WIN32) && defined(SPLAT_HAS_ORT_DML)
    const int32_t iw = impl_->sky_seg_in_w;
    const int32_t ih = impl_->sky_seg_in_h;
    const int32_t ow = (p_out_w > 0) ? p_out_w : p_rgb_image->get_width();
    const int32_t oh = (p_out_h > 0) ? p_out_h : p_rgb_image->get_height();
    Ref<Image> rgb = p_rgb_image->duplicate();
    rgb->convert(Image::FORMAT_RGB8);
    if (rgb->get_width() != iw || rgb->get_height() != ih) {
        rgb->resize(iw, ih, Image::INTERPOLATE_BILINEAR);
    }
    PackedByteArray rb = rgb->get_data();
    const uint8_t *rp = rb.ptr();
    const size_t P = size_t(iw) * size_t(ih);
    // ImageNet normalization (standard for SegFormer/Mask2Former/MobileNet sky ONNX models)
    static constexpr float kMean[3] = {0.485f, 0.456f, 0.406f};
    static constexpr float kStd[3]  = {0.229f, 0.224f, 0.225f};
    std::vector<float> in_t(3u * P);
    for (size_t i = 0; i < P; ++i) {
        in_t[0 * P + i] = (float(rp[i * 3 + 0]) / 255.0f - kMean[0]) / kStd[0];
        in_t[1 * P + i] = (float(rp[i * 3 + 1]) / 255.0f - kMean[1]) / kStd[1];
        in_t[2 * P + i] = (float(rp[i * 3 + 2]) / 255.0f - kMean[2]) / kStd[2];
    }
    OrtAllocator *alloc = nullptr;
    impl_->api->GetAllocatorWithDefaultOptions(&alloc);
    char *in_name = nullptr, *out_name = nullptr;
    impl_->api->SessionGetInputName(impl_->sky_seg_sess, 0, alloc, &in_name);
    impl_->api->SessionGetOutputName(impl_->sky_seg_sess, 0, alloc, &out_name);
    OrtMemoryInfo *mem = nullptr;
    impl_->api->CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &mem);
    int64_t sh_in[4] = {1, 3, ih, iw};
    OrtValue *vi = nullptr, *vo = nullptr;
    impl_->api->CreateTensorWithDataAsOrtValue(mem, in_t.data(), in_t.size() * sizeof(float), sh_in, 4, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &vi);
    const char *ins[1] = {in_name};
    const char *outs[1] = {out_name};
    OrtStatus *st = impl_->api->Run(impl_->sky_seg_sess, nullptr, ins, &vi, 1, outs, 1, &vo);
    if (!st && vo) {
        OrtTensorTypeAndShapeInfo *osi = nullptr;
        impl_->api->GetTensorTypeAndShape(vo, &osi);
        size_t nd = 0;
        impl_->api->GetDimensionsCount(osi, &nd);
        std::vector<int64_t> odims(nd, 1);
        impl_->api->GetDimensions(osi, odims.data(), nd);
        int32_t mh = (nd >= 2) ? int32_t(odims[nd - 2]) : ih;
        int32_t mw = (nd >= 1) ? int32_t(odims[nd - 1]) : iw;
        int32_t mc = (nd >= 3) ? int32_t(odims[nd - 3]) : 1;
        float *op = nullptr;
        impl_->api->GetTensorMutableData(vo, reinterpret_cast<void **>(&op));
        const size_t mpix = size_t(std::max(1, mw)) * size_t(std::max(1, mh));
        std::vector<float> prob(mpix, 0.0f);
        if (mc == 1) {
            float mn = 1e9f, mx = -1e9f;
            for (size_t i = 0; i < mpix; ++i) { mn = std::min(mn, op[i]); mx = std::max(mx, op[i]); }
            bool is_prob = (mn >= -0.05f && mx <= 1.05f);
            for (size_t i = 0; i < mpix; ++i) {
                prob[i] = is_prob ? std::clamp(op[i], 0.0f, 1.0f) : fast_sigmoid(op[i]);
            }
        } else if (mc == 2) {
            // 2-class logits: [bg, sky]
            for (size_t i = 0; i < mpix; ++i) {
                float a = op[i], b = op[mpix + i];
                float m = std::max(a, b);
                float ea = std::exp(a - m), eb = std::exp(b - m);
                prob[i] = eb / std::max(ea + eb, 1e-6f);
            }
        }
        PackedByteArray out_prob;
        out_prob.resize(int64_t(ow) * int64_t(oh));
        uint8_t *dst = out_prob.ptrw();
        for (int32_t y = 0; y < oh; ++y) {
            float fy = (float(y) + 0.5f) / float(oh) * float(mh) - 0.5f;
            int32_t y0 = std::clamp(int32_t(std::floor(fy)), 0, mh - 1);
            int32_t y1 = std::min(mh - 1, y0 + 1);
            float ty = std::clamp(fy - float(y0), 0.0f, 1.0f);
            for (int32_t x = 0; x < ow; ++x) {
                float fx = (float(x) + 0.5f) / float(ow) * float(mw) - 0.5f;
                int32_t x0 = std::clamp(int32_t(std::floor(fx)), 0, mw - 1);
                int32_t x1 = std::min(mw - 1, x0 + 1);
                float tx = std::clamp(fx - float(x0), 0.0f, 1.0f);
                float top = prob[size_t(y0) * mw + x0] * (1.0f - tx) + prob[size_t(y0) * mw + x1] * tx;
                float bot = prob[size_t(y1) * mw + x0] * (1.0f - tx) + prob[size_t(y1) * mw + x1] * tx;
                float v = top * (1.0f - ty) + bot * ty;
                dst[size_t(y) * ow + x] = uint8_t(std::clamp(std::lround(v * 255.0f), 0L, 255L));
            }
        }
        res["ok"] = true;
        res["prob_img"] = Image::create_from_data(ow, oh, false, Image::FORMAT_L8, out_prob);
        res["provider"] = impl_->provider_name;
        impl_->api->ReleaseTensorTypeAndShapeInfo(osi);
        impl_->api->ReleaseValue(vo);
    } else {
        if (st) impl_->api->ReleaseStatus(st);
        res["ok"] = false;
    }
    if (in_name) impl_->api->AllocatorFree(alloc, in_name);
    if (out_name) impl_->api->AllocatorFree(alloc, out_name);
    impl_->api->ReleaseValue(vi);
    impl_->api->ReleaseMemoryInfo(mem);
    return res;
#else
    res["ok"] = false; return res;
#endif
}

void SplatAIRuntime::unload_sky_seg() {
#if defined(_WIN32) && defined(SPLAT_HAS_ORT_DML)
    if (impl_->api && impl_->sky_seg_sess) {
        impl_->api->ReleaseSession(impl_->sky_seg_sess);
        impl_->sky_seg_sess = nullptr;
    }
#endif
    impl_->sky_seg_loaded = false;
    impl_->sky_seg_loaded_path = "";
}
