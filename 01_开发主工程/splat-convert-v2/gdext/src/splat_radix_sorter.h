#pragma once

#include <godot_cpp/classes/rendering_device.hpp>
#include <godot_cpp/variant/rid.hpp>
#include <godot_cpp/variant/string.hpp>
#include <cstdint>

namespace godot {

// Modular GPU 8-bit Reduce-then-Scan Radix Sorter (ported from PocketSplat MIT shaders).
// Decoupled from SplatRDEngine for independent A/B benchmarking, desktop/mobile backend selection,
// and guaranteed Godot RenderingDevice COMPUTE_SHADER -> DRAW_INDIRECT synchronization!
class SplatRadixSorter {
public:
    static constexpr uint32_t kElementsPerBlock = 4096u;

    enum Backend : int32_t {
        BACKEND_AUTO   = 0, // Auto-selects optimal backend (Ballot on desktop, Mask+pad8 on mobile)
        BACKEND_MASK   = 1, // Subgroup-independent PocketSplat Mask downsweep (zero subgroup assumptions)
        BACKEND_BALLOT = 2, // Subgroup-size-agnostic PocketSplat 8-round Ballot downsweep
    };

    SplatRadixSorter() = default;
    ~SplatRadixSorter() = default;

    bool init(RenderingDevice *rd, const String &shader_dir, String &out_error);
    bool ensure_capacity(RenderingDevice *rd, uint32_t capacity);
    void release(RenderingDevice *rd);

    void set_backend(int32_t p_backend);
    int32_t get_backend() const { return backend_pref_; }
    String get_active_backend_name() const;

    // Records all radix sort passes inside a dedicated compute list using a dedicated INDIRECT-ONLY
    // dispatch buffer (separate from sort_args_ssbo) so Godot's RenderingDeviceGraph emits clean barriers!
    RID record_sort(RenderingDevice *rd, RID sort_args_ssbo, RID indirect_dispatch_buf, uint32_t dispatch_offset_bytes, bool use_32bit);

    RID keys_in_buf() const { return buf_keys_a_; }
    RID vals_in_buf() const { return buf_vals_a_; }
    uint32_t capacity() const { return capacity_; }
    uint64_t vram_bytes() const { return vram_bytes_; }
    bool is_initialized() const { return initialized_; }

private:
    bool initialized_ = false;
    int32_t backend_pref_ = BACKEND_AUTO;
    bool ballot_available_ = false;
    bool is_mobile_gpu_ = false;

    RID sh_up_, pip_up_;
    RID sh_spine_, pip_spine_;
    RID sh_down_mask_, pip_down_mask_;
    RID sh_down_ballot_, pip_down_ballot_;
    RID buf_pass_ubo_[5]; // [0]=sh0 wk1, [1]=sh8 wk0, [2]=sh8 wk1, [3]=sh16 wk1, [4]=sh24 wk0

    uint32_t capacity_ = 0;
    uint32_t max_blocks_ = 0;
    uint64_t vram_bytes_ = 0;
    RID buf_keys_a_, buf_keys_b_;
    RID buf_vals_a_, buf_vals_b_;
    RID buf_histograms_;
    RID buf_digit_totals_;
};

} // namespace godot
