#include "splat_radix_sorter.h"

#include <godot_cpp/classes/file_access.hpp>
#include <godot_cpp/classes/rd_shader_spirv.hpp>
#include <godot_cpp/classes/rd_uniform.hpp>
#include <godot_cpp/classes/rd_pipeline_specialization_constant.hpp>
#include <godot_cpp/classes/uniform_set_cache_rd.hpp>
#include <godot_cpp/classes/os.hpp>

#include <algorithm>
#include <cstring>

using namespace godot;

namespace {

Ref<RDUniform> mk_ssbo(int32_t binding, const RID &buf) {
    Ref<RDUniform> u;
    u.instantiate();
    u->set_uniform_type(RenderingDevice::UNIFORM_TYPE_STORAGE_BUFFER);
    u->set_binding(binding);
    u->add_id(buf);
    return u;
}

Ref<RDUniform> mk_ubo(int32_t binding, const RID &buf) {
    Ref<RDUniform> u;
    u.instantiate();
    u->set_uniform_type(RenderingDevice::UNIFORM_TYPE_UNIFORM_BUFFER);
    u->set_binding(binding);
    u->add_id(buf);
    return u;
}

TypedArray<RDPipelineSpecializationConstant> mk_spec_i32(int32_t id, int32_t val) {
    TypedArray<RDPipelineSpecializationConstant> arr;
    Ref<RDPipelineSpecializationConstant> c;
    c.instantiate();
    c->set_constant_id(id);
    c->set_value(val);
    arr.push_back(c);
    return arr;
}

template <typename T>
PackedByteArray pod_to_pba(const T &pod) {
    PackedByteArray a;
    a.resize(sizeof(T));
    std::memcpy(a.ptrw(), &pod, sizeof(T));
    return a;
}

RID load_comp_spv(RenderingDevice *rd, const String &shader_dir, const String &spv_name, String &out_error) {
    PackedByteArray bytes = FileAccess::get_file_as_bytes(shader_dir.path_join(spv_name));
    if (bytes.is_empty()) {
        out_error = "SplatRadixSorter missing SPIR-V: " + spv_name;
        return RID();
    }
    Ref<RDShaderSPIRV> spirv;
    spirv.instantiate();
    spirv->set_stage_bytecode(RenderingDevice::SHADER_STAGE_COMPUTE, bytes);
    return rd->shader_create_from_spirv(spirv, spv_name);
}

} // anonymous namespace

bool SplatRadixSorter::init(RenderingDevice *rd, const String &shader_dir, String &out_error) {
    if (initialized_) return true;
    if (!rd) { out_error = "Null RenderingDevice"; return false; }

    String dev_name = rd->get_device_name().to_lower();
    is_mobile_gpu_ = dev_name.contains("adreno") || dev_name.contains("mali") ||
                     dev_name.contains("immortalis") || dev_name.contains("powervr") ||
                     OS::get_singleton()->get_name() == "Android";

    sh_up_ = load_comp_spv(rd, shader_dir, "radix_upsweep.comp.spv", out_error);
    sh_spine_ = load_comp_spv(rd, shader_dir, "radix_spine.comp.spv", out_error);
    sh_down_mask_ = load_comp_spv(rd, shader_dir, "radix_downsweep.comp.spv", out_error);
    if (!sh_up_.is_valid() || !sh_spine_.is_valid() || !sh_down_mask_.is_valid()) {
        return false;
    }

    pip_up_ = rd->compute_pipeline_create(sh_up_);
    pip_spine_ = rd->compute_pipeline_create(sh_spine_);
    // PocketSplat occupancy tuning: 8 padding rows (~18 KB shared mem) optimal on Adreno mobile, 0 on desktop
    const int32_t pad_rows = is_mobile_gpu_ ? 8 : 0;
    pip_down_mask_ = rd->compute_pipeline_create(sh_down_mask_, mk_spec_i32(0, pad_rows));

    // Optional PocketSplat Subgroup Ballot downsweep (gracefully skipped if device lacks ballot support)
    String ballot_err;
    sh_down_ballot_ = load_comp_spv(rd, shader_dir, "radix_downsweep_ballot.comp.spv", ballot_err);
    if (sh_down_ballot_.is_valid()) {
        // 16 count rows fits any >=16-lane subgroup (NVIDIA 32 -> 8 rows, AMD 32/64, Adreno 64/128, Mali 16/32)
        pip_down_ballot_ = rd->compute_pipeline_create(sh_down_ballot_, mk_spec_i32(0, 16));
        ballot_available_ = pip_down_ballot_.is_valid();
    }

    // Static pass parameter UBOs (zero per-frame upload!)
    const uint32_t radix_cfg[5][4] = {
        {0u,  kElementsPerBlock, 1u, 0u}, // [0] pass 0 (shift 0, write keys)
        {8u,  kElementsPerBlock, 0u, 0u}, // [1] pass 1 final for 16-bit (shift 8, values-only!)
        {8u,  kElementsPerBlock, 1u, 0u}, // [2] pass 1 mid for 32-bit (shift 8, write keys)
        {16u, kElementsPerBlock, 1u, 0u}, // [3] pass 2 for 32-bit (shift 16, write keys)
        {24u, kElementsPerBlock, 0u, 0u}, // [4] pass 3 final for 32-bit (shift 24, values-only!)
    };
    for (int i = 0; i < 5; ++i) {
        buf_pass_ubo_[i] = rd->uniform_buffer_create(16, pod_to_pba(radix_cfg[i]));
    }

    initialized_ = pip_up_.is_valid() && pip_spine_.is_valid() && pip_down_mask_.is_valid();
    return initialized_;
}

bool SplatRadixSorter::ensure_capacity(RenderingDevice *rd, uint32_t want_capacity) {
    if (!rd) return false;
    uint32_t cap = std::clamp(want_capacity, 65536u, 36u * 1024u * 1024u);
    if (capacity_ >= cap && buf_keys_a_.is_valid() && buf_vals_b_.is_valid()) return true;

    auto sf = [&](RID &r) { if (r.is_valid()) { rd->free_rid(r); r = RID(); } };
    sf(buf_keys_a_); sf(buf_keys_b_); sf(buf_vals_a_); sf(buf_vals_b_);
    sf(buf_histograms_); sf(buf_digit_totals_);

    uint32_t max_blocks = (cap + kElementsPerBlock - 1u) / kElementsPerBlock;
    uint64_t kv_b = uint64_t(cap) * 4u;
    uint64_t hist_b = std::max<uint64_t>(uint64_t(max_blocks) * 256u * 4u, 1024u);

    buf_keys_a_       = rd->storage_buffer_create(uint32_t(kv_b));
    buf_keys_b_       = rd->storage_buffer_create(uint32_t(kv_b));
    buf_vals_a_       = rd->storage_buffer_create(uint32_t(kv_b));
    buf_vals_b_       = rd->storage_buffer_create(uint32_t(kv_b));
    buf_histograms_   = rd->storage_buffer_create(uint32_t(hist_b));
    buf_digit_totals_ = rd->storage_buffer_create(256u * 4u);

    capacity_ = cap;
    max_blocks_ = max_blocks;
    vram_bytes_ = kv_b * 4u + hist_b + 1024u;
    return buf_keys_a_.is_valid() && buf_vals_b_.is_valid() && buf_histograms_.is_valid();
}

void SplatRadixSorter::set_backend(int32_t p_backend) {
    backend_pref_ = std::clamp(p_backend, 0, 2);
}

String SplatRadixSorter::get_active_backend_name() const {
    bool use_ballot = false;
    if (backend_pref_ == BACKEND_BALLOT) use_ballot = ballot_available_;
    else if (backend_pref_ == BACKEND_AUTO) use_ballot = (!is_mobile_gpu_ && ballot_available_);
    return use_ballot ? "PocketSplat-Ballot" : "PocketSplat-Mask";
}

RID SplatRadixSorter::record_sort(RenderingDevice *rd, RID sort_args_ssbo, RID indirect_dispatch_buf, uint32_t dispatch_offset_bytes, bool use_32bit) {
    if (!initialized_ || !rd || !buf_keys_a_.is_valid()) return buf_vals_a_;

    bool use_ballot = false;
    if (backend_pref_ == BACKEND_BALLOT) use_ballot = ballot_available_;
    else if (backend_pref_ == BACKEND_AUTO) use_ballot = (!is_mobile_gpu_ && ballot_available_);

    RID down_sh = use_ballot ? sh_down_ballot_ : sh_down_mask_;
    RID down_pip = use_ballot ? pip_down_ballot_ : pip_down_mask_;

    int64_t cl = rd->compute_list_begin();
    const uint32_t num_passes = use_32bit ? 4u : 2u;
    RID final_vals = buf_vals_a_;

    for (uint32_t pass = 0; pass < num_passes; ++pass) {
        const bool even = (pass & 1u) == 0u;
        RID k_in  = even ? buf_keys_a_ : buf_keys_b_;
        RID v_in  = even ? buf_vals_a_ : buf_vals_b_;
        RID k_out = even ? buf_keys_b_ : buf_keys_a_;
        RID v_out = even ? buf_vals_b_ : buf_vals_a_;

        int ubo_idx = 0;
        if (pass == 0u) ubo_idx = 0;
        else if (pass == 1u) ubo_idx = (num_passes == 2u) ? 1 : 2;
        else if (pass == 2u) ubo_idx = 3;
        else ubo_idx = 4;
        RID pass_ubo = buf_pass_ubo_[ubo_idx];

        // 1. Upsweep (per-block bin-major histograms)
        TypedArray<RDUniform> u_up;
        u_up.push_back(mk_ssbo(0, k_in));
        u_up.push_back(mk_ssbo(1, buf_histograms_));
        u_up.push_back(mk_ssbo(2, sort_args_ssbo));
        u_up.push_back(mk_ubo(3, pass_ubo));
        RID uset_up = UniformSetCacheRD::get_cache(sh_up_, 0, u_up);
        rd->compute_list_bind_compute_pipeline(cl, pip_up_);
        rd->compute_list_bind_uniform_set(cl, uset_up, 0);
        rd->compute_list_dispatch_indirect(cl, indirect_dispatch_buf, dispatch_offset_bytes);
        rd->compute_list_add_barrier(cl);

        // 2. Spine (256 workgroups, one per digit row)
        TypedArray<RDUniform> u_sp;
        u_sp.push_back(mk_ssbo(0, buf_histograms_));
        u_sp.push_back(mk_ssbo(1, sort_args_ssbo));
        u_sp.push_back(mk_ssbo(2, buf_digit_totals_));
        RID uset_sp = UniformSetCacheRD::get_cache(sh_spine_, 0, u_sp);
        rd->compute_list_bind_compute_pipeline(cl, pip_spine_);
        rd->compute_list_bind_uniform_set(cl, uset_sp, 0);
        rd->compute_list_dispatch(cl, 256, 1, 1);
        rd->compute_list_add_barrier(cl);

        // 3. Downsweep (PocketSplat software-pipelined Ballot or Mask scatter)
        TypedArray<RDUniform> u_dn;
        u_dn.push_back(mk_ssbo(0, k_in));
        u_dn.push_back(mk_ssbo(1, v_in));
        u_dn.push_back(mk_ssbo(2, k_out));
        u_dn.push_back(mk_ssbo(3, v_out));
        u_dn.push_back(mk_ssbo(4, buf_histograms_));
        u_dn.push_back(mk_ssbo(5, sort_args_ssbo));
        u_dn.push_back(mk_ssbo(6, buf_digit_totals_));
        u_dn.push_back(mk_ubo(7, pass_ubo));
        RID uset_dn = UniformSetCacheRD::get_cache(down_sh, 0, u_dn);
        rd->compute_list_bind_compute_pipeline(cl, down_pip);
        rd->compute_list_bind_uniform_set(cl, uset_dn, 0);
        rd->compute_list_dispatch_indirect(cl, indirect_dispatch_buf, dispatch_offset_bytes);
        rd->compute_list_add_barrier(cl);

        final_vals = v_out;
    }

    rd->compute_list_end();
    return final_vals;
}

void SplatRadixSorter::release(RenderingDevice *rd) {
    if (!rd) return;
    auto sf = [&](RID &r) { if (r.is_valid()) { rd->free_rid(r); r = RID(); } };
    sf(buf_keys_a_); sf(buf_keys_b_); sf(buf_vals_a_); sf(buf_vals_b_);
    sf(buf_histograms_); sf(buf_digit_totals_);
    for (int i = 0; i < 5; ++i) sf(buf_pass_ubo_[i]);
    sf(pip_up_); sf(pip_spine_); sf(pip_down_mask_); sf(pip_down_ballot_);
    sf(sh_up_); sf(sh_spine_); sf(sh_down_mask_); sf(sh_down_ballot_);
    capacity_ = 0;
    max_blocks_ = 0;
    vram_bytes_ = 0;
    ballot_available_ = false;
    initialized_ = false;
}
