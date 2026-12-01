#pragma once

#include <algorithm>
#include <cstdint>
#include <thread>

namespace splat {

// Adaptive Multi-Threading Scheduler (V2.0 Engineering Spec):
// Classifies parallel workloads by hardware bottleneck so high-core-count workstations (24/32/64+ threads)
// unlock massive speedup without oversubscribing UI/Vulkan threads or thrashing dual-channel RAM buses,
// while low-core laptops (2/4/6 threads) degrade cleanly without oversubscription.
enum class AlgoThreadClass : uint8_t {
    // Compute / L2-cache-bound spatial hashing, 256-shard voxel grids, multi-view occlusion & 3D fusion
    COMPUTE_SPATIAL = 0,
    // Memory-bandwidth-bound linear scans (state counts, selection apply, preview bitmask, GPU 64-bit unpack)
    BANDWIDTH_SCAN  = 1,
    // Strided sampling, histogram, file parsing, chunk bounds & Morton encoding
    STRIDED_IO      = 2,
};

constexpr uint32_t kThreadCapComputeSpatial = 64u;
constexpr uint32_t kThreadCapBandwidthScan  = 24u;
constexpr uint32_t kThreadCapStridedIO      = 16u;
constexpr uint32_t kVoxelSpatialShards      = 256u;

inline uint32_t detect_hardware_threads() {
    uint32_t hw = std::thread::hardware_concurrency();
    return (hw > 0u) ? hw : 1u;
}

// Companion Design #1: Reserve UI / Vulkan render-submission headroom on multi-core hosts:
//   hw <= 2  -> hw      (OS scheduler shares both threads)
//   hw 3..7  -> hw - 1  (reserve 1 thread for Godot main UI / Vulkan submit)
//   hw >= 8  -> hw - 2  (reserve 2 threads for Godot UI + Vulkan render/compositor)
inline uint32_t usable_worker_budget(uint32_t hw_threads) {
    if (hw_threads <= 2u) return std::max<uint32_t>(1u, hw_threads);
    if (hw_threads < 8u)  return hw_threads - 1u;
    return hw_threads - 2u;
}

inline uint32_t thread_cap_for_class(AlgoThreadClass cls) {
    switch (cls) {
        case AlgoThreadClass::COMPUTE_SPATIAL: return kThreadCapComputeSpatial;
        case AlgoThreadClass::BANDWIDTH_SCAN:  return kThreadCapBandwidthScan;
        case AlgoThreadClass::STRIDED_IO:      return kThreadCapStridedIO;
    }
    return kThreadCapBandwidthScan;
}

inline uint32_t pick_worker_threads(
    AlgoThreadClass cls,
    uint64_t work_items,
    uint64_t min_items_for_mt = 65536u,
    uint64_t min_items_per_thread = 16384u) {

    if (work_items < min_items_for_mt) return 1u;
    const uint32_t hw = detect_hardware_threads();
    if (hw <= 1u) return 1u;

    const uint32_t usable = usable_worker_budget(hw);
    const uint32_t cap = thread_cap_for_class(cls);
    const uint32_t by_work = (min_items_per_thread > 0u)
        ? uint32_t(std::min<uint64_t>(cap, (work_items + min_items_per_thread - 1u) / min_items_per_thread))
        : cap;

    return std::max<uint32_t>(1u, std::min({usable, cap, by_work}));
}

} // namespace splat
