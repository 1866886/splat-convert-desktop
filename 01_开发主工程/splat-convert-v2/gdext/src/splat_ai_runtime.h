#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>

#include <string>

namespace godot {

// Native C++20 ONNX Runtime (DirectML GPU default / CPU fallback) AI Engine
// Full V1.9 parity (sam-runtime.js + lama-runtime.js + ModelManager.cs) + offline auto-discovery:
//   - Offline Model Auto-Discovery across exe-relative portable dirs, res://models, user://models,
//     %LOCALAPPDATA%/SplatConvertStudio/models, SPLAT_MODELS_DIR env, and sibling V1.9 cache.
//   - SAM 2.1 Tiny / Small FP16 (`sam21-hf`) + MobileSAM (`mobilesam`) + GrabCut-style color fallback:
//     * Cached image embeddings keyed by frame_key for instant multi-prompt refinement
//     * Multimask IoU * box-containment ranking (prevents loose boxes from spilling onto walls/floor)
//     * Bilinear logit upsampling + confidence map + object_score + 256-D L2-normalized semantic prototype
//   - LaMa FP32 512x512 planar inpainting with dynamic input/output tensor name detection.
class SplatAIRuntime : public RefCounted {
    GDCLASS(SplatAIRuntime, RefCounted);

protected:
    static void _bind_methods();

public:
    SplatAIRuntime();
    ~SplatAIRuntime() override;

    Dictionary get_runtime_info() const;
    String get_sam_status_label() const;
    String get_primary_models_dir() const;
    bool initialize_runtime(const String &p_dll_dir = "");

    // Offline Model Auto-Discovery (portable / dev / user appdata / custom dir)
    Dictionary discover_models(const String &p_extra_dir = "") const;

    // SAM 2.1 / MobileSAM workflow
    Dictionary load_sam21_models(const String &p_model_dir);
    Dictionary load_sam21_auto(const String &p_preferred_id = "");
    Dictionary sam21_encode_image(const Ref<Image> &p_image, const String &p_frame_key = "");
    Dictionary sam21_decode_mask(
        const PackedVector2Array &p_points_norm,
        const PackedInt32Array &p_labels,
        const Vector4 &p_box_norm,
        bool p_has_box,
        int32_t p_out_w = 0,
        int32_t p_out_h = 0,
        float p_reference_area_ratio = 0.0f);
    Dictionary segment_box_fallback(
        const Ref<Image> &p_image,
        const Vector4 &p_box_norm,
        int32_t p_out_w = 256,
        int32_t p_out_h = 256) const;
    static float cosine_similarity(const PackedFloat32Array &p_a, const PackedFloat32Array &p_b);
    void unload_sam21();

    // LaMa L2 Inpainting workflow
    Dictionary load_lama_model(const String &p_model_path);
    Dictionary load_lama_auto();
    Dictionary lama_inpaint(const Ref<Image> &p_rgb_image, const Ref<Image> &p_mask_image);
    void unload_lama();

    // Optional pluggable Apache-2.0 / MIT 2D Sky Segmentation ONNX hook (models/sky_seg/sky_seg.onnx)
    Dictionary load_sky_seg_model(const String &p_model_path);
    Dictionary load_sky_seg_auto();
    Dictionary run_sky_seg(const Ref<Image> &p_rgb_image, int32_t p_out_w = 0, int32_t p_out_h = 0);
    void unload_sky_seg();

private:
    struct Impl;
    Impl *impl_ = nullptr;
};

} // namespace godot
