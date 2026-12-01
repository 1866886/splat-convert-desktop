#include "splat_io.h"
#include "splat_threading.h"

#include <godot_cpp/classes/file_access.hpp>
#include <godot_cpp/classes/zip_reader.hpp>
#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/json.hpp>
#include <godot_cpp/classes/dir_access.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/array.hpp>

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <limits>
#include <sstream>
#include <thread>
#include <unordered_map>

#if defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#endif

namespace splat {

// ============================================================================
// Self-contained streaming SHA-256 (zero external OpenSSL dependency)
// ============================================================================
namespace {

struct Sha256Ctx {
    uint32_t state[8] = {
        0x6a09e667u, 0xbb67ae85u, 0x3c6ef372u, 0xa54ff53au,
        0x510e527fu, 0x9b05688cu, 0x1f83d9abu, 0x5be0cd19u
    };
    uint64_t bitlen = 0;
    uint8_t buf[64] = {};
    size_t buflen = 0;

    static inline uint32_t rotr(uint32_t x, uint32_t n) { return (x >> n) | (x << (32u - n)); }

    void transform(const uint8_t data[64]) {
        static constexpr uint32_t k[64] = {
            0x428a2f98u,0x71374491u,0xb5c0fbcfu,0xe9b5dba5u,0x3956c25bu,0x59f111f1u,0x923f82a4u,0xab1c5ed5u,
            0xd807aa98u,0x12835b01u,0x243185beu,0x550c7dc3u,0x72be5d74u,0x80deb1feu,0x9bdc06a7u,0xc19bf174u,
            0xe49b69c1u,0xefbe4786u,0x0fc19dc6u,0x240ca1ccu,0x2de92c6fu,0x4a7484aau,0x5cb0a9dcu,0x76f988dau,
            0x983e5152u,0xa831c66du,0xb00327c8u,0xbf597fc7u,0xc6e00bf3u,0xd5a79147u,0x06ca6351u,0x14292967u,
            0x27b70a85u,0x2e1b2138u,0x4d2c6dfcu,0x53380d13u,0x650a7354u,0x766a0abbu,0x81c2c92eu,0x92722c85u,
            0xa2bfe8a1u,0xa81a664bu,0xc24b8b70u,0xc76c51a3u,0xd192e819u,0xd6990624u,0xf40e3585u,0x106aa070u,
            0x19a4c116u,0x1e376c08u,0x2748774cu,0x34b0bcb5u,0x391c0cb3u,0x4ed8aa4au,0x5b9cca4fu,0x682e6ff3u,
            0x748f82eeu,0x78a5636fu,0x84c87814u,0x8cc70208u,0x90befffaU,0xa4506cebu,0xbef9a3f7u,0xc67178f2u
        };
        uint32_t m[64];
        for (int i = 0; i < 16; ++i) {
            m[i] = (uint32_t(data[i*4]) << 24) | (uint32_t(data[i*4+1]) << 16) |
                   (uint32_t(data[i*4+2]) << 8) | uint32_t(data[i*4+3]);
        }
        for (int i = 16; i < 64; ++i) {
            uint32_t s0 = rotr(m[i-15], 7) ^ rotr(m[i-15], 18) ^ (m[i-15] >> 3);
            uint32_t s1 = rotr(m[i-2], 17) ^ rotr(m[i-2], 19) ^ (m[i-2] >> 10);
            m[i] = m[i-16] + s0 + m[i-7] + s1;
        }
        uint32_t a=state[0], b=state[1], c=state[2], d=state[3];
        uint32_t e=state[4], f=state[5], g=state[6], h=state[7];
        for (int i = 0; i < 64; ++i) {
            uint32_t S1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
            uint32_t ch = (e & f) ^ ((~e) & g);
            uint32_t t1 = h + S1 + ch + k[i] + m[i];
            uint32_t S0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
            uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
            uint32_t t2 = S0 + maj;
            h = g; g = f; f = e; e = d + t1;
            d = c; c = b; b = a; a = t1 + t2;
        }
        state[0]+=a; state[1]+=b; state[2]+=c; state[3]+=d;
        state[4]+=e; state[5]+=f; state[6]+=g; state[7]+=h;
    }

    void update(const uint8_t *data, size_t len) {
        for (size_t i = 0; i < len; ++i) {
            buf[buflen++] = data[i];
            if (buflen == 64) {
                transform(buf);
                bitlen += 512;
                buflen = 0;
            }
        }
    }

    std::string final_hex() {
        size_t i = buflen;
        if (buflen < 56) {
            buf[i++] = 0x80;
            while (i < 56) buf[i++] = 0;
        } else {
            buf[i++] = 0x80;
            while (i < 64) buf[i++] = 0;
            transform(buf);
            std::memset(buf, 0, 56);
        }
        bitlen += uint64_t(buflen) * 8u;
        for (int j = 0; j < 8; ++j) buf[63 - j] = uint8_t((bitlen >> (j * 8)) & 0xFFu);
        transform(buf);
        static const char *hex = "0123456789abcdef";
        std::string out(64, '0');
        for (int j = 0; j < 8; ++j) {
            for (int k = 0; k < 4; ++k) {
                uint8_t byte = uint8_t((state[j] >> (24 - k * 8)) & 0xFFu);
                out[(j * 4 + k) * 2]     = hex[byte >> 4];
                out[(j * 4 + k) * 2 + 1] = hex[byte & 0xFu];
            }
        }
        return out;
    }
};

FILE *fopen_utf8(const std::string &utf8_path, const char *mode) {
#if defined(_WIN32)
    if (utf8_path.empty()) return nullptr;
    int wlen = MultiByteToWideChar(CP_UTF8, 0, utf8_path.c_str(), -1, nullptr, 0);
    if (wlen <= 0) return nullptr;
    std::wstring wpath(size_t(wlen), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, utf8_path.c_str(), -1, &wpath[0], wlen);
    std::wstring wmode;
    for (const char *p = mode; *p; ++p) wmode.push_back(wchar_t(*p));
    FILE *f = nullptr;
    if (_wfopen_s(&f, wpath.c_str(), wmode.c_str()) != 0) return nullptr;
    return f;
#else
    return std::fopen(utf8_path.c_str(), mode);
#endif
}

bool rename_utf8_replace(const std::string &src_utf8, const std::string &dst_utf8) {
#if defined(_WIN32)
    auto to_w = [](const std::string &s) -> std::wstring {
        int n = MultiByteToWideChar(CP_UTF8, 0, s.c_str(), -1, nullptr, 0);
        std::wstring w(size_t(std::max(0, n)), L'\0');
        if (n > 0) MultiByteToWideChar(CP_UTF8, 0, s.c_str(), -1, &w[0], n);
        return w;
    };
    return MoveFileExW(to_w(src_utf8).c_str(), to_w(dst_utf8).c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH) != 0;
#else
    return std::rename(src_utf8.c_str(), dst_utf8.c_str()) == 0;
#endif
}

void remove_utf8(const std::string &p) {
#if defined(_WIN32)
    int n = MultiByteToWideChar(CP_UTF8, 0, p.c_str(), -1, nullptr, 0);
    if (n > 0) {
        std::wstring w(size_t(n), L'\0');
        MultiByteToWideChar(CP_UTF8, 0, p.c_str(), -1, &w[0], n);
        DeleteFileW(w.c_str());
    }
#else
    std::remove(p.c_str());
#endif
}

bool fread_exact(FILE *f, void *dst, size_t bytes) {
    auto *ptr = static_cast<uint8_t *>(dst);
    size_t done = 0;
    while (done < bytes) {
        size_t n = std::fread(ptr + done, 1, bytes - done, f);
        if (n == 0) return false;
        done += n;
    }
    return true;
}

std::string to_lower_ext(const std::string &path) {
    auto dot = path.find_last_of('.');
    if (dot == std::string::npos) return "";
    std::string ext = path.substr(dot);
    for (char &c : ext) c = char(std::tolower(static_cast<unsigned char>(c)));
    return ext;
}

inline uint32_t part1by2_10bit(uint32_t x) {
    x &= 0x000003FFu;
    x = (x ^ (x << 16)) & 0xFF0000FFu;
    x = (x ^ (x << 8))  & 0x0300F00Fu;
    x = (x ^ (x << 4))  & 0x030C30C3u;
    x = (x ^ (x << 2))  & 0x09249249u;
    return x;
}

inline uint32_t encode_morton30(uint32_t x, uint32_t y, uint32_t z) {
    return part1by2_10bit(x) | (part1by2_10bit(y) << 1) | (part1by2_10bit(z) << 2);
}

void compute_bounds(SplatAssetData &out) {
    out.render_order.clear();
    if (out.geom.empty()) {
        for (int i = 0; i < 3; ++i) {
            out.bounds_min[i] = out.bounds_max[i] = 0.0f;
            out.core_bounds_min[i] = out.core_bounds_max[i] = 0.0f;
        }
        return;
    }
    float mn[3] = {1e30f, 1e30f, 1e30f};
    float mx[3] = {-1e30f, -1e30f, -1e30f};
    const size_t n = out.geom.size();
    const size_t step = std::max<size_t>(1, n / 65536u);
    std::vector<float> sx, sy, sz;
    sx.reserve(std::min<size_t>(n, 65536u));
    sy.reserve(std::min<size_t>(n, 65536u));
    sz.reserve(std::min<size_t>(n, 65536u));

    for (size_t idx = 0; idx < n; ++idx) {
        const auto &g = out.geom[idx];
        if (!std::isfinite(g.px) || !std::isfinite(g.py) || !std::isfinite(g.pz)) continue;
        mn[0] = std::min(mn[0], g.px); mx[0] = std::max(mx[0], g.px);
        mn[1] = std::min(mn[1], g.py); mx[1] = std::max(mx[1], g.py);
        mn[2] = std::min(mn[2], g.pz); mx[2] = std::max(mx[2], g.pz);
        if ((idx % step) == 0u && ((g.rgba8 >> 24u) >= 24u)) {
            sx.push_back(g.px); sy.push_back(g.py); sz.push_back(g.pz);
        }
    }
    for (int i = 0; i < 3; ++i) {
        out.bounds_min[i] = (mn[i] < 1e29f) ? mn[i] : 0.0f;
        out.bounds_max[i] = (mx[i] > -1e29f) ? mx[i] : 0.0f;
        out.core_bounds_min[i] = out.bounds_min[i];
        out.core_bounds_max[i] = out.bounds_max[i];
    }
    if (sx.size() >= 64) {
        auto q = [](std::vector<float> &v, float p) {
            size_t k = size_t(std::clamp(p, 0.0f, 1.0f) * float(v.size() - 1));
            std::nth_element(v.begin(), v.begin() + k, v.end());
            return v[k];
        };
        out.core_bounds_min[0] = q(sx, 0.02f); out.core_bounds_max[0] = q(sx, 0.98f);
        out.core_bounds_min[1] = q(sy, 0.02f); out.core_bounds_max[1] = q(sy, 0.98f);
        out.core_bounds_min[2] = q(sz, 0.02f); out.core_bounds_max[2] = q(sz, 0.98f);
    }

    // Tier 1c: Zero-Contract-Break Morton Spatial Grouping for Spatially Unordered PLY/SPZ!
    // Samples up to 256 raw 256-splat blocks (<0.1ms). Already-ordered SOG v2 has tiny block diag (~3-6% span)
    // and skips grouping automatically; shuffled PLY/SPZ gets a parallel 30-bit Z-order render_order[]
    // while keeping geom[0..N-1] strictly untouched (100% sourceIndex invariant!).
    const size_t chunk_cnt = (n + 255u) / 256u;
    const uint32_t threads_n = splat::pick_worker_threads(splat::AlgoThreadClass::STRIDED_IO, chunk_cnt, 1024u, 256u);
    const float cext[3] = {
        std::max(1e-5f, out.core_bounds_max[0] - out.core_bounds_min[0]),
        std::max(1e-5f, out.core_bounds_max[1] - out.core_bounds_min[1]),
        std::max(1e-5f, out.core_bounds_max[2] - out.core_bounds_min[2]),
    };
    const float core_span = std::sqrt(cext[0]*cext[0] + cext[1]*cext[1] + cext[2]*cext[2]);
    bool use_morton = false;
    if (n > 4096u && core_span > 1e-4f && out.format != "sog") {
        const size_t sample_blocks = std::min<size_t>(chunk_cnt, 256u);
        const size_t c_stride = std::max<size_t>(1, chunk_cnt / sample_blocks);
        double diag_sum = 0.0;
        size_t diag_cnt = 0;
        for (size_t c = 0; c < chunk_cnt && diag_cnt < sample_blocks; c += c_stride) {
            const size_t p0 = c * 256u;
            const size_t p1 = std::min(n, p0 + 256u);
            float bmn[3] = {1e30f, 1e30f, 1e30f}, bmx[3] = {-1e30f, -1e30f, -1e30f};
            for (size_t i = p0; i < p1; ++i) {
                const auto &g = out.geom[i];
                if (!std::isfinite(g.px) || !std::isfinite(g.py) || !std::isfinite(g.pz)) continue;
                bmn[0] = std::min(bmn[0], g.px); bmx[0] = std::max(bmx[0], g.px);
                bmn[1] = std::min(bmn[1], g.py); bmx[1] = std::max(bmx[1], g.py);
                bmn[2] = std::min(bmn[2], g.pz); bmx[2] = std::max(bmx[2], g.pz);
            }
            if (bmn[0] < 1e29f) {
                float dx = bmx[0] - bmn[0], dy = bmx[1] - bmn[1], dz = bmx[2] - bmn[2];
                diag_sum += std::sqrt(dx*dx + dy*dy + dz*dz);
                diag_cnt++;
            }
        }
        if (diag_cnt > 0 && (diag_sum / double(diag_cnt)) > 0.15 * double(core_span)) {
            use_morton = true;
        }
    }

    if (use_morton) {
        std::vector<uint32_t> codes(n);
        const float inv_e[3] = {1023.0f / cext[0], 1023.0f / cext[1], 1023.0f / cext[2]};
        const uint32_t m_threads = splat::pick_worker_threads(splat::AlgoThreadClass::STRIDED_IO, n, 65536u, 32768u);
        auto encode_worker = [&](uint32_t tid) {
            const size_t i0 = (n * tid) / m_threads;
            const size_t i1 = (n * (tid + 1u)) / m_threads;
            for (size_t i = i0; i < i1; ++i) {
                const auto &g = out.geom[i];
                if (!std::isfinite(g.px) || !std::isfinite(g.py) || !std::isfinite(g.pz)) {
                    codes[i] = 0u;
                    continue;
                }
                uint32_t qx = uint32_t(std::clamp((g.px - out.core_bounds_min[0]) * inv_e[0], 0.0f, 1023.0f));
                uint32_t qy = uint32_t(std::clamp((g.py - out.core_bounds_min[1]) * inv_e[1], 0.0f, 1023.0f));
                uint32_t qz = uint32_t(std::clamp((g.pz - out.core_bounds_min[2]) * inv_e[2], 0.0f, 1023.0f));
                codes[i] = encode_morton30(qx, qy, qz);
            }
        };
        if (m_threads > 1u) {
            std::vector<std::thread> ths;
            for (uint32_t t = 1u; t < m_threads; ++t) ths.emplace_back(encode_worker, t);
            encode_worker(0u);
            for (auto &th : ths) th.join();
        } else {
            encode_worker(0u);
        }

        // Fast parallel 3-pass 10-bit LSD radix sort (linear O(N), 100% deterministic!)
        std::vector<uint32_t> src(n), dst(n);
        for (size_t i = 0; i < n; ++i) src[i] = uint32_t(i);
        std::vector<uint32_t> hists(size_t(m_threads) * 1024u);
        for (uint32_t pass = 0; pass < 3u; ++pass) {
            const uint32_t shift = pass * 10u;
            std::fill(hists.begin(), hists.end(), 0u);
            auto count_worker = [&](uint32_t tid) {
                const size_t i0 = (n * tid) / m_threads;
                const size_t i1 = (n * (tid + 1u)) / m_threads;
                uint32_t *h = hists.data() + size_t(tid) * 1024u;
                for (size_t i = i0; i < i1; ++i) {
                    h[(codes[src[i]] >> shift) & 0x3FFu]++;
                }
            };
            if (m_threads > 1u) {
                std::vector<std::thread> ths;
                for (uint32_t t = 1u; t < m_threads; ++t) ths.emplace_back(count_worker, t);
                count_worker(0u);
                for (auto &th : ths) th.join();
            } else {
                count_worker(0u);
            }
            uint32_t running = 0u;
            for (uint32_t b = 0; b < 1024u; ++b) {
                for (uint32_t t = 0; t < m_threads; ++t) {
                    uint32_t &cell = hists[size_t(t) * 1024u + b];
                    uint32_t cnt = cell;
                    cell = running;
                    running += cnt;
                }
            }
            auto scatter_worker = [&](uint32_t tid) {
                const size_t i0 = (n * tid) / m_threads;
                const size_t i1 = (n * (tid + 1u)) / m_threads;
                uint32_t *off = hists.data() + size_t(tid) * 1024u;
                for (size_t i = i0; i < i1; ++i) {
                    uint32_t idx = src[i];
                    uint32_t b = (codes[idx] >> shift) & 0x3FFu;
                    dst[off[b]++] = idx;
                }
            };
            if (m_threads > 1u) {
                std::vector<std::thread> ths;
                for (uint32_t t = 1u; t < m_threads; ++t) ths.emplace_back(scatter_worker, t);
                scatter_worker(0u);
                for (auto &th : ths) th.join();
            } else {
                scatter_worker(0u);
            }
            src.swap(dst);
        }
        out.render_order.swap(src);
    }

    // Build conservative 256-splat chunk bounds in parallel (over render_order when Morton-grouped, else direct 0..N-1)
    out.chunks.resize(chunk_cnt);
    const uint32_t *ro_ptr = out.render_order.empty() ? nullptr : out.render_order.data();
    auto build_chunks = [&](uint32_t tid) {
        const size_t c0 = (chunk_cnt * tid) / threads_n;
        const size_t c1 = (chunk_cnt * (tid + 1u)) / threads_n;
        for (size_t c = c0; c < c1; ++c) {
            const size_t p0 = c * 256u;
            const size_t p1 = std::min(n, p0 + 256u);
            float cmn[3] = {1e30f, 1e30f, 1e30f};
            float cmx[3] = {-1e30f, -1e30f, -1e30f};
            float c_max_s = 0.0f;
            float c_max_r = 0.0f;
            bool any_valid = false;
            for (size_t i = p0; i < p1; ++i) {
                const size_t src_i = ro_ptr ? size_t(ro_ptr[i]) : i;
                const auto &g = out.geom[src_i];
                if (!std::isfinite(g.px) || !std::isfinite(g.py) || !std::isfinite(g.pz)) continue;
                float lsx = std::clamp(half_to_float(uint16_t(g.scale_xy_f16 & 0xFFFFu)), -16.0f, 8.0f);
                float lsy = std::clamp(half_to_float(uint16_t(g.scale_xy_f16 >> 16)), -16.0f, 8.0f);
                float lsz = std::clamp(half_to_float(uint16_t(g.scale_z_qw_f16 & 0xFFFFu)), -16.0f, 8.0f);
                float smax = std::exp(std::max({lsx, lsy, lsz}));
                float rad = 3.0f * smax;
                cmn[0] = std::min(cmn[0], g.px - rad); cmx[0] = std::max(cmx[0], g.px + rad);
                cmn[1] = std::min(cmn[1], g.py - rad); cmx[1] = std::max(cmx[1], g.py + rad);
                cmn[2] = std::min(cmn[2], g.pz - rad); cmx[2] = std::max(cmx[2], g.pz + rad);
                c_max_s = std::max(c_max_s, smax);
                c_max_r = std::max(c_max_r, rad);
                any_valid = true;
            }
            if (!any_valid) {
                out.chunks[c] = SplatChunkBounds{0, 0, 0, 0, 0, 0, 0, 0};
            } else {
                out.chunks[c] = SplatChunkBounds{cmn[0], cmn[1], cmn[2], c_max_r, cmx[0], cmx[1], cmx[2], c_max_s};
            }
        }
    };
    if (threads_n > 1u) {
        std::vector<std::thread> ths;
        for (uint32_t t = 1u; t < threads_n; ++t) ths.emplace_back(build_chunks, t);
        build_chunks(0u);
        for (auto &th : ths) th.join();
    } else {
        build_chunks(0u);
    }
}

inline float clamp01(float v) { return v < 0.0f ? 0.0f : (v > 1.0f ? 1.0f : v); }
inline float smoothstep01(float t) { float c = clamp01(t); return c * c * (3.0f - 2.0f * c); }

void rgb2hsl_cpu(float r, float g, float b, float &h, float &s, float &l) {
    float maxc = std::max({r, g, b});
    float minc = std::min({r, g, b});
    l = 0.5f * (maxc + minc);
    float d = maxc - minc;
    h = 0.0f; s = 0.0f;
    if (d > 1e-6f) {
        s = (l < 0.5f) ? (d / (maxc + minc)) : (d / (2.0f - maxc - minc));
        if (maxc == r) h = (g - b) / d + (g < b ? 6.0f : 0.0f);
        else if (maxc == g) h = (b - r) / d + 2.0f;
        else h = (r - g) / d + 4.0f;
        h *= 0.16666667f;
    }
}

float hue2rgb_cpu(float p, float q, float t) {
    if (t < 0.0f) t += 1.0f;
    if (t > 1.0f) t -= 1.0f;
    if (t < 0.16666667f) return p + (q - p) * 6.0f * t;
    if (t < 0.5f) return q;
    if (t < 0.66666667f) return p + (q - p) * (0.66666667f - t) * 6.0f;
    return p;
}

void hsl2rgb_cpu(float h, float s, float l, float &r, float &g, float &b) {
    if (s < 1e-6f) { r = g = b = l; return; }
    float q = (l < 0.5f) ? (l * (1.0f + s)) : (l + s - l * s);
    float p = 2.0f * l - q;
    r = hue2rgb_cpu(p, q, h + 0.33333333f);
    g = hue2rgb_cpu(p, q, h);
    b = hue2rgb_cpu(p, q, h - 0.33333333f);
}

void sample_lut_cpu(const std::vector<uint8_t> &lut, float r, float g, float b, float &or_, float &og, float &ob) {
    if (lut.size() < 256u * 16u * 4u) { or_ = r; og = g; ob = b; return; }
    float sr = clamp01(r) * 15.0f, sg = clamp01(g) * 15.0f, sb = clamp01(b) * 15.0f;
    int r0 = int(std::floor(sr)), r1 = std::min(15, r0 + 1); float fr = sr - r0;
    int g0 = int(std::floor(sg)), g1 = std::min(15, g0 + 1); float fg = sg - g0;
    int b0 = int(std::floor(sb)), b1 = std::min(15, b0 + 1); float fb = sb - b0;
    auto fetch = [&](int ri, int gi, int bi) -> std::array<float, 3> {
        int x = bi * 16 + ri;
        size_t idx = size_t(gi * 256 + x) * 4u;
        return {lut[idx] / 255.0f, lut[idx + 1] / 255.0f, lut[idx + 2] / 255.0f};
    };
    auto lerp3 = [](const std::array<float,3> &a, const std::array<float,3> &b3, float t) -> std::array<float,3> {
        return {a[0] + (b3[0] - a[0]) * t, a[1] + (b3[1] - a[1]) * t, a[2] + (b3[2] - a[2]) * t};
    };
    auto c00 = lerp3(fetch(r0, g0, b0), fetch(r1, g0, b0), fr);
    auto c10 = lerp3(fetch(r0, g1, b0), fetch(r1, g1, b0), fr);
    auto c01 = lerp3(fetch(r0, g0, b1), fetch(r1, g0, b1), fr);
    auto c11 = lerp3(fetch(r0, g1, b1), fetch(r1, g1, b1), fr);
    auto c0 = lerp3(c00, c10, fg);
    auto c1 = lerp3(c01, c11, fg);
    auto res = lerp3(c0, c1, fb);
    or_ = res[0]; og = res[1]; ob = res[2];
}

// ============================================================================
// Format Loaders: PLY, SOG v2, SPZ v2/v3, SPLAT, SGC3
// ============================================================================
enum class PlyPropType { F32, F64, U8, I8, U16, I16, U32, I32 };
struct PlyProp { PlyPropType type; uint32_t offset; };

inline float read_ply_prop(const uint8_t *row, const PlyProp &p) {
    switch (p.type) {
        case PlyPropType::F32: { float v; std::memcpy(&v, row + p.offset, 4); return v; }
        case PlyPropType::F64: { double v; std::memcpy(&v, row + p.offset, 8); return float(v); }
        case PlyPropType::U8:  return float(row[p.offset]);
        case PlyPropType::I8:  return float(int8_t(row[p.offset]));
        case PlyPropType::U16: { uint16_t v; std::memcpy(&v, row + p.offset, 2); return float(v); }
        case PlyPropType::I16: { int16_t v; std::memcpy(&v, row + p.offset, 2); return float(v); }
        case PlyPropType::U32: { uint32_t v; std::memcpy(&v, row + p.offset, 4); return float(v); }
        case PlyPropType::I32: { int32_t v; std::memcpy(&v, row + p.offset, 4); return float(v); }
    }
    return 0.0f;
}

bool load_ply(const std::string &path, uint32_t max_sh_deg, SplatAssetData &out, std::string &err) {
    FILE *f = fopen_utf8(path, "rb");
    if (!f) { err = "Cannot open PLY: " + path; return false; }

    std::string header;
    header.reserve(4096);
    char buf[512];
    bool found_end = false;
    while (std::fgets(buf, sizeof(buf), f)) {
        header.append(buf);
        if (std::strncmp(buf, "end_header", 10) == 0 && (buf[10] == '\n' || buf[10] == '\r' || buf[10] == '\0')) {
            found_end = true;
            break;
        }
        if (header.size() > 262144) break;
    }
    if (!found_end) { std::fclose(f); err = "PLY end_header not found"; return false; }

    std::istringstream iss(header);
    std::string line;
    bool is_binary_le = false;
    bool is_ascii = false;
    bool in_vertex = false;
    uint32_t vertex_count = 0;
    uint32_t stride = 0;
    std::unordered_map<std::string, PlyProp> props;
    std::vector<std::string> prop_order;

    while (std::getline(iss, line)) {
        while (!line.empty() && (line.back() == '\r' || line.back() == ' ' || line.back() == '\t')) line.pop_back();
        if (line.empty()) continue;
        std::istringstream ls(line);
        std::string tok;
        ls >> tok;
        if (tok == "format") {
            std::string fmt; ls >> fmt;
            is_binary_le = (fmt == "binary_little_endian");
            is_ascii = (fmt == "ascii");
        } else if (tok == "element") {
            std::string elem; uint32_t cnt = 0; ls >> elem >> cnt;
            in_vertex = (elem == "vertex");
            if (in_vertex) vertex_count = cnt;
        } else if (tok == "property" && in_vertex) {
            std::string ptype, pname; ls >> ptype >> pname;
            if (ptype == "list") { std::fclose(f); err = "PLY list property on vertex not supported"; return false; }
            PlyPropType pt = PlyPropType::F32; uint32_t sz = 4;
            if (ptype == "float" || ptype == "float32") { pt = PlyPropType::F32; sz = 4; }
            else if (ptype == "double" || ptype == "float64") { pt = PlyPropType::F64; sz = 8; }
            else if (ptype == "uchar" || ptype == "uint8") { pt = PlyPropType::U8; sz = 1; }
            else if (ptype == "char" || ptype == "int8") { pt = PlyPropType::I8; sz = 1; }
            else if (ptype == "ushort" || ptype == "uint16") { pt = PlyPropType::U16; sz = 2; }
            else if (ptype == "short" || ptype == "int16") { pt = PlyPropType::I16; sz = 2; }
            else if (ptype == "uint" || ptype == "uint32") { pt = PlyPropType::U32; sz = 4; }
            else if (ptype == "int" || ptype == "int32") { pt = PlyPropType::I32; sz = 4; }
            props[pname] = PlyProp{pt, stride};
            prop_order.push_back(pname);
            stride += sz;
        }
    }

    if ((!is_binary_le && !is_ascii) || vertex_count == 0 || !props.count("x") || !props.count("y") || !props.count("z")) {
        std::fclose(f);
        err = "Unsupported or invalid PLY header";
        return false;
    }

    uint32_t rest_props = 0;
    for (uint32_t k = 0; k < 45; ++k) {
        if (props.count("f_rest_" + std::to_string(k))) rest_props = k + 1;
        else break;
    }
    uint32_t file_sh_deg = 0, rest_per_chan = 0;
    if (rest_props >= 45) { file_sh_deg = 3; rest_per_chan = 15; }
    else if (rest_props >= 24) { file_sh_deg = 2; rest_per_chan = 8; }
    else if (rest_props >= 9) { file_sh_deg = 1; rest_per_chan = 3; }

    const uint32_t active_sh = std::min(file_sh_deg, std::min<uint32_t>(3u, max_sh_deg));
    const uint32_t coeffs_to_load = (active_sh == 3) ? 15u : (active_sh == 2 ? 8u : (active_sh == 1 ? 3u : 0u));

    out.format = "ply";
    out.point_count = vertex_count;
    out.sh_degree = active_sh;
    out.sh_mode = (active_sh > 0) ? SH_MODE_PLY_INT8 : SH_MODE_NONE;
    out.ply_sh_scale = 2.0f; // Fixed symmetric [-2.0, +2.0] int8 quantization range (super fast single-pass load!)
    out.geom.resize(vertex_count);
    if (active_sh > 0) out.sh_words.assign(size_t(vertex_count) * 12u, 0u);
    else out.sh_words.clear();

    const bool has_dc = props.count("f_dc_0") && props.count("f_dc_1") && props.count("f_dc_2");
    const bool has_rgb = props.count("red") && props.count("green") && props.count("blue");
    const bool has_op_lin = props.count("opacity_linear") > 0;
    const bool has_op = props.count("opacity") > 0;
    const bool has_scale = props.count("scale_0") && props.count("scale_1") && props.count("scale_2");
    const bool has_rot = props.count("rot_0") && props.count("rot_1") && props.count("rot_2") && props.count("rot_3");

    if (is_binary_le) {
        const auto pX = props["x"], pY = props["y"], pZ = props["z"];
        PlyProp pDc[3] = {}, pRgb[3] = {}, pSc[3] = {}, pRot[4] = {}, pOp = {}, pRest[45] = {};
        if (has_dc) { pDc[0] = props["f_dc_0"]; pDc[1] = props["f_dc_1"]; pDc[2] = props["f_dc_2"]; }
        if (has_rgb) { pRgb[0] = props["red"]; pRgb[1] = props["green"]; pRgb[2] = props["blue"]; }
        if (has_op_lin) pOp = props["opacity_linear"];
        else if (has_op) pOp = props["opacity"];
        if (has_scale) { pSc[0] = props["scale_0"]; pSc[1] = props["scale_1"]; pSc[2] = props["scale_2"]; }
        if (has_rot) { pRot[0] = props["rot_0"]; pRot[1] = props["rot_1"]; pRot[2] = props["rot_2"]; pRot[3] = props["rot_3"]; }
        for (uint32_t k = 0; k < rest_per_chan * 3; ++k) pRest[k] = props["f_rest_" + std::to_string(k)];

        const uint32_t chunk_pts = std::max<uint32_t>(1u, (8u * 1024u * 1024u) / std::max<uint32_t>(stride, 1u));
        std::vector<uint8_t> raw(size_t(chunk_pts) * stride);
        const float inv_sh_scale = 127.0f / out.ply_sh_scale;

        uint32_t done = 0;
        while (done < vertex_count) {
            const uint32_t take = std::min(chunk_pts, vertex_count - done);
            if (!fread_exact(f, raw.data(), size_t(take) * stride)) {
                std::fclose(f); err = "Truncated binary PLY data"; return false;
            }
            for (uint32_t i = 0; i < take; ++i) {
                const uint8_t *row = raw.data() + size_t(i) * stride;
                const uint32_t idx = done + i;
                float x = read_ply_prop(row, pX), y = read_ply_prop(row, pY), z = read_ply_prop(row, pZ);
                if (!std::isfinite(x) || !std::isfinite(y) || !std::isfinite(z)) x = y = z = 0.0f;

                float r = 0.5f, g = 0.5f, b = 0.5f;
                if (has_dc) {
                    r = 0.5f + kShC0 * read_ply_prop(row, pDc[0]);
                    g = 0.5f + kShC0 * read_ply_prop(row, pDc[1]);
                    b = 0.5f + kShC0 * read_ply_prop(row, pDc[2]);
                } else if (has_rgb) {
                    r = read_ply_prop(row, pRgb[0]) / 255.0f;
                    g = read_ply_prop(row, pRgb[1]) / 255.0f;
                    b = read_ply_prop(row, pRgb[2]) / 255.0f;
                }
                float alpha = 1.0f;
                if (has_op_lin) alpha = read_ply_prop(row, pOp);
                else if (has_op) {
                    float op = std::clamp(read_ply_prop(row, pOp), -30.0f, 30.0f);
                    alpha = 1.0f / (1.0f + std::exp(-op));
                }

                float sx = -6.0f, sy = -6.0f, sz = -6.0f;
                if (has_scale) {
                    sx = read_ply_prop(row, pSc[0]);
                    sy = read_ply_prop(row, pSc[1]);
                    sz = read_ply_prop(row, pSc[2]);
                }
                float qw = 1.0f, qx = 0.0f, qy = 0.0f, qz = 0.0f;
                if (has_rot) {
                    qw = read_ply_prop(row, pRot[0]);
                    qx = read_ply_prop(row, pRot[1]);
                    qy = read_ply_prop(row, pRot[2]);
                    qz = read_ply_prop(row, pRot[3]);
                    float ql = std::sqrt(qw*qw + qx*qx + qy*qy + qz*qz);
                    if (ql > 1e-8f && std::isfinite(ql)) { float inv = 1.0f / ql; qw *= inv; qx *= inv; qy *= inv; qz *= inv; }
                    else { qw = 1.0f; qx = qy = qz = 0.0f; }
                }

                out.geom[idx] = SplatBaseGeom{
                    x, y, z,
                    pack_rgba8(r, g, b, alpha),
                    pack_half2f(sx, sy),
                    pack_half2f(sz, qw),
                    pack_half2f(qx, qy),
                    pack_half2(float_to_half(qz), 0u)
                };

                if (active_sh > 0) {
                    int8_t qsh[48] = {};
                    for (uint32_t c = 0; c < coeffs_to_load; ++c) {
                        float vr = read_ply_prop(row, pRest[c]);
                        float vg = read_ply_prop(row, pRest[rest_per_chan + c]);
                        float vb = read_ply_prop(row, pRest[rest_per_chan * 2 + c]);
                        qsh[c * 3 + 0] = int8_t(std::clamp(std::lround(vr * inv_sh_scale), -127L, 127L));
                        qsh[c * 3 + 1] = int8_t(std::clamp(std::lround(vg * inv_sh_scale), -127L, 127L));
                        qsh[c * 3 + 2] = int8_t(std::clamp(std::lround(vb * inv_sh_scale), -127L, 127L));
                    }
                    std::memcpy(&out.sh_words[size_t(idx) * 12u], qsh, 48);
                }
            }
            done += take;
        }
    } else {
        // ASCII PLY fallback
        std::unordered_map<std::string, int> col_idx;
        for (int i = 0; i < int(prop_order.size()); ++i) col_idx[prop_order[i]] = i;
        std::vector<float> vals(prop_order.size(), 0.0f);
        char linebuf[4096];
        for (uint32_t idx = 0; idx < vertex_count; ++idx) {
            if (!std::fgets(linebuf, sizeof(linebuf), f)) { std::fclose(f); err = "Truncated ASCII PLY"; return false; }
            std::istringstream ls(linebuf);
            for (size_t k = 0; k < vals.size(); ++k) ls >> vals[k];
            float x = vals[col_idx["x"]], y = vals[col_idx["y"]], z = vals[col_idx["z"]];
            float r = 0.5f, g = 0.5f, b = 0.5f, alpha = 1.0f;
            if (has_dc) {
                r = 0.5f + kShC0 * vals[col_idx["f_dc_0"]];
                g = 0.5f + kShC0 * vals[col_idx["f_dc_1"]];
                b = 0.5f + kShC0 * vals[col_idx["f_dc_2"]];
            } else if (has_rgb) {
                r = vals[col_idx["red"]] / 255.0f; g = vals[col_idx["green"]] / 255.0f; b = vals[col_idx["blue"]] / 255.0f;
            }
            if (has_op_lin) alpha = vals[col_idx["opacity_linear"]];
            else if (has_op) alpha = 1.0f / (1.0f + std::exp(-std::clamp(vals[col_idx["opacity"]], -30.0f, 30.0f)));
            float sx = has_scale ? vals[col_idx["scale_0"]] : -6.0f;
            float sy = has_scale ? vals[col_idx["scale_1"]] : -6.0f;
            float sz = has_scale ? vals[col_idx["scale_2"]] : -6.0f;
            float qw = has_rot ? vals[col_idx["rot_0"]] : 1.0f;
            float qx = has_rot ? vals[col_idx["rot_1"]] : 0.0f;
            float qy = has_rot ? vals[col_idx["rot_2"]] : 0.0f;
            float qz = has_rot ? vals[col_idx["rot_3"]] : 0.0f;
            float ql = std::sqrt(qw*qw + qx*qx + qy*qy + qz*qz);
            if (ql > 1e-8f) { qw /= ql; qx /= ql; qy /= ql; qz /= ql; }
            out.geom[idx] = SplatBaseGeom{x, y, z, pack_rgba8(r, g, b, alpha), pack_half2f(sx, sy), pack_half2f(sz, qw), pack_half2f(qx, qy), pack_half2(float_to_half(qz), 0u)};
        }
    }

    std::fclose(f);
    compute_bounds(out);
    return true;
}

bool load_sog_v2(const std::string &path, uint32_t max_sh_deg, SplatAssetData &out, std::string &err) {
    using namespace godot;
    Ref<ZIPReader> zip;
    zip.instantiate();
    Error e = zip->open(String::utf8(path.c_str()));
    if (e != OK) { err = "Unable to open SOG archive: " + path; return false; }

    PackedByteArray meta_bytes = zip->read_file("meta.json");
    if (meta_bytes.is_empty()) { zip->close(); err = "SOG missing meta.json"; return false; }
    String meta_str = meta_bytes.get_string_from_utf8();
    Variant parsed = JSON::parse_string(meta_str);
    if (parsed.get_type() != Variant::DICTIONARY) { zip->close(); err = "Invalid SOG meta.json"; return false; }
    Dictionary meta = parsed;
    if (int(meta.get("version", -1)) != 2) { zip->close(); err = "Only SOG v2 is supported"; return false; }

    const uint32_t count = uint32_t(int64_t(meta.get("count", 0)));
    if (count == 0 || count > 80000000u) { zip->close(); err = "Invalid SOG point count"; return false; }

    auto load_webp = [&](const String &fname, Image::Format target_fmt, PackedByteArray &dst, int &w, int &h) -> bool {
        PackedByteArray raw = zip->read_file(fname);
        if (raw.is_empty()) { err = std::string("SOG missing entry: ") + fname.utf8().get_data(); return false; }
        Ref<Image> img;
        img.instantiate();
        if (img->load_webp_from_buffer(raw) != OK) { err = std::string("WebP decode failed: ") + fname.utf8().get_data(); return false; }
        if (img->get_format() != target_fmt) img->convert(target_fmt);
        w = img->get_width();
        h = img->get_height();
        dst = img->get_data();
        return true;
    };

    Dictionary means_m = meta.get("means", Dictionary());
    Dictionary scales_m = meta.get("scales", Dictionary());
    Dictionary quats_m = meta.get("quats", Dictionary());
    Dictionary sh0_m = meta.get("sh0", Dictionary());
    Array means_f = means_m.get("files", Array());
    Array scales_f = scales_m.get("files", Array());
    Array quats_f = quats_m.get("files", Array());
    Array sh0_f = sh0_m.get("files", Array());
    if (means_f.size() < 2 || scales_f.is_empty() || quats_f.is_empty() || sh0_f.is_empty()) {
        zip->close(); err = "Incomplete SOG metadata files"; return false;
    }

    PackedByteArray ml_data, mu_data, sc_data, qt_data, sh0_data;
    int mw = 0, mh = 0, tw = 0, th = 0;
    if (!load_webp(String(means_f[0]), Image::FORMAT_RGB8, ml_data, mw, mh) ||
        !load_webp(String(means_f[1]), Image::FORMAT_RGB8, mu_data, tw, th) ||
        !load_webp(String(scales_f[0]), Image::FORMAT_RGB8, sc_data, tw, th) ||
        !load_webp(String(quats_f[0]), Image::FORMAT_RGBA8, qt_data, tw, th) ||
        !load_webp(String(sh0_f[0]), Image::FORMAT_RGBA8, sh0_data, tw, th)) {
        zip->close(); return false;
    }
    if (uint64_t(mw) * uint64_t(mh) < count) { zip->close(); err = "SOG atlas smaller than count"; return false; }

    auto read_vec3 = [](const Array &a) -> std::array<float, 3> {
        return {
            a.size() > 0 ? float(double(a[0])) : 0.0f,
            a.size() > 1 ? float(double(a[1])) : 0.0f,
            a.size() > 2 ? float(double(a[2])) : 0.0f
        };
    };
    auto read_cb = [](const Array &a) -> std::array<float, 256> {
        std::array<float, 256> cb{};
        int n = std::min(256, int(a.size()));
        for (int i = 0; i < n; ++i) cb[i] = float(double(a[i]));
        return cb;
    };

    auto mins = read_vec3(means_m.get("mins", Array()));
    auto maxs = read_vec3(means_m.get("maxs", Array()));
    auto sc_cb = read_cb(scales_m.get("codebook", Array()));
    auto sh0_cb = read_cb(sh0_m.get("codebook", Array()));

    // Optional SH1-3 palette (kept in super-compact FP16 palette form — ZERO 6 GB expansion!)
    uint32_t sh_bands = 0;
    uint32_t palette_count = 0;
    PackedByteArray shn_labels_data;
    out.sh_words.clear();
    out.sh_mode = SH_MODE_NONE;
    out.sh_palette_count = 0;
    out.sh_palette_stride_words = 24u;

    if (meta.has("shN") && max_sh_deg > 0) {
        Dictionary shn_m = meta.get("shN", Dictionary());
        uint32_t file_bands = uint32_t(int(shn_m.get("bands", 0)));
        uint32_t coeffs_per_chan = (file_bands == 3) ? 15u : (file_bands == 2 ? 8u : (file_bands == 1 ? 3u : 0u));
        Array shn_f = shn_m.get("files", Array());
        uint32_t pal_cnt = uint32_t(int64_t(shn_m.get("count", 0)));
        if (coeffs_per_chan > 0 && shn_f.size() >= 2 && pal_cnt > 0 && pal_cnt <= 65536u) {
            PackedByteArray cent_data;
            int cw = 0, ch = 0, lw = 0, lh = 0;
            if (load_webp(String(shn_f[0]), Image::FORMAT_RGB8, cent_data, cw, ch) &&
                load_webp(String(shn_f[1]), Image::FORMAT_RGBA8, shn_labels_data, lw, lh)) {
                auto shn_cb = read_cb(shn_m.get("codebook", Array()));
                sh_bands = std::min(file_bands, std::min<uint32_t>(3u, max_sh_deg));
                palette_count = pal_cnt;
                out.sh_mode = SH_MODE_SOG_PALETTE;
                out.sh_palette_count = pal_cnt;
                out.sh_palette_stride_words = 24u; // 48 halfs per centroid (15 coeffs * 3 = 45 + 3 pad)
                out.sh_words.assign(size_t(pal_cnt) * 24u, 0u);
                const uint8_t *cent_ptr = cent_data.ptr();
                const size_t cent_sz = size_t(cent_data.size());
                const uint32_t active_coeffs = (sh_bands == 3) ? 15u : (sh_bands == 2 ? 8u : 3u);
                for (uint32_t c = 0; c < pal_cnt; ++c) {
                    uint16_t hbuf[48] = {};
                    const uint32_t cy = c / 64u;
                    const uint32_t cx_base = (c % 64u) * coeffs_per_chan;
                    for (uint32_t k = 0; k < active_coeffs; ++k) {
                        size_t off = (size_t(cy) * size_t(cw) + size_t(cx_base + k)) * 3u;
                        if (off + 2 < cent_sz) {
                            hbuf[k * 3 + 0] = float_to_half(shn_cb[cent_ptr[off + 0]]);
                            hbuf[k * 3 + 1] = float_to_half(shn_cb[cent_ptr[off + 1]]);
                            hbuf[k * 3 + 2] = float_to_half(shn_cb[cent_ptr[off + 2]]);
                        }
                    }
                    uint32_t *dst = &out.sh_words[size_t(c) * 24u];
                    for (uint32_t w = 0; w < 24u; ++w) {
                        dst[w] = pack_half2(hbuf[w * 2], hbuf[w * 2 + 1]);
                    }
                }
            }
        }
    }
    zip->close();

    out.format = "sog";
    out.point_count = count;
    out.sh_degree = sh_bands;
    out.geom.resize(count);

    const uint8_t *ml = ml_data.ptr();
    const uint8_t *mu = mu_data.ptr();
    const uint8_t *sc = sc_data.ptr();
    const uint8_t *qt = qt_data.ptr();
    const uint8_t *sh0 = sh0_data.ptr();
    const uint8_t *lbl = shn_labels_data.is_empty() ? nullptr : shn_labels_data.ptr();
    const bool has_lbl = (lbl != nullptr && out.sh_mode == SH_MODE_SOG_PALETTE);

    // Parallel decode across CPU threads (adaptive STRIDED_IO cap up to 16 threads, UI headroom reserved)
    const uint32_t num_threads = splat::pick_worker_threads(splat::AlgoThreadClass::STRIDED_IO, count, 32768u, 16384u);
    auto worker = [&](uint32_t tid) {
        const uint32_t start = uint32_t((uint64_t(count) * tid) / num_threads);
        const uint32_t end = uint32_t((uint64_t(count) * (tid + 1)) / num_threads);
        constexpr float kSqrt2 = 1.4142135623730951f;
        const float dx = (maxs[0] - mins[0]) / 65535.0f;
        const float dy = (maxs[1] - mins[1]) / 65535.0f;
        const float dz = (maxs[2] - mins[2]) / 65535.0f;

        auto unlog = [](float v) -> float {
            return (v < 0.0f ? -1.0f : 1.0f) * (std::exp(std::fabs(v)) - 1.0f);
        };

        for (uint32_t i = start; i < end; ++i) {
            const size_t o3 = size_t(i) * 3u;
            const size_t o4 = size_t(i) * 4u;

            uint32_t qx16 = (uint32_t(mu[o3 + 0]) << 8) | uint32_t(ml[o3 + 0]);
            uint32_t qy16 = (uint32_t(mu[o3 + 1]) << 8) | uint32_t(ml[o3 + 1]);
            uint32_t qz16 = (uint32_t(mu[o3 + 2]) << 8) | uint32_t(ml[o3 + 2]);
            float px = unlog(mins[0] + dx * float(qx16));
            float py = unlog(mins[1] + dy * float(qy16));
            float pz = unlog(mins[2] + dz * float(qz16));

            float lsx = sc_cb[sc[o3 + 0]];
            float lsy = sc_cb[sc[o3 + 1]];
            float lsz = sc_cb[sc[o3 + 2]];

            int mode = int(qt[o4 + 3]) - 252;
            if (mode < 0 || mode > 3) mode = 0;
            float dec[3] = {
                (float(qt[o4 + 0]) / 255.0f - 0.5f) * kSqrt2,
                (float(qt[o4 + 1]) / 255.0f - 0.5f) * kSqrt2,
                (float(qt[o4 + 2]) / 255.0f - 0.5f) * kSqrt2
            };
            float comps[4] = {};
            int di = 0;
            float sum_sq = 0.0f;
            for (int c = 0; c < 4; ++c) {
                if (c == mode) continue;
                comps[c] = dec[di];
                sum_sq += dec[di] * dec[di];
                ++di;
            }
            comps[mode] = std::sqrt(std::max(0.0f, 1.0f - sum_sq));
            // comps = [w, x, y, z]
            float qw = comps[0], qx = comps[1], qy = comps[2], qz = comps[3];

            float r = 0.5f + kShC0 * sh0_cb[sh0[o4 + 0]];
            float g = 0.5f + kShC0 * sh0_cb[sh0[o4 + 1]];
            float b = 0.5f + kShC0 * sh0_cb[sh0[o4 + 2]];
            float a = float(sh0[o4 + 3]) / 255.0f;

            uint16_t label = 0;
            if (has_lbl) {
                uint32_t l = uint32_t(lbl[o4 + 0]) | (uint32_t(lbl[o4 + 1]) << 8);
                label = uint16_t(std::min(l, palette_count - 1u));
            }

            out.geom[i] = SplatBaseGeom{
                px, py, pz,
                pack_rgba8(r, g, b, a),
                pack_half2f(lsx, lsy),
                pack_half2f(lsz, qw),
                pack_half2f(qx, qy),
                pack_half2(float_to_half(qz), label)
            };
        }
    };

    std::vector<std::thread> threads;
    for (uint32_t t = 1; t < num_threads; ++t) threads.emplace_back(worker, t);
    worker(0);
    for (auto &th : threads) th.join();

    compute_bounds(out);
    return true;
}

bool load_spz(const std::string &path, uint32_t max_sh_deg, SplatAssetData &out, std::string &err) {
    using namespace godot;
    PackedByteArray compressed = FileAccess::get_file_as_bytes(String::utf8(path.c_str()));
    if (compressed.is_empty()) { err = "Cannot open SPZ: " + path; return false; }

    PackedByteArray raw = compressed.decompress_dynamic(-1, FileAccess::COMPRESSION_GZIP);
    if (raw.size() < 16) { err = "Failed to gzip-decompress SPZ (or unsupported v4 zstd SPZ)"; return false; }

    const uint8_t *p = raw.ptr();
    const size_t total = size_t(raw.size());
    uint32_t magic = 0, version = 0, num_pts = 0;
    std::memcpy(&magic, p + 0, 4);
    std::memcpy(&version, p + 4, 4);
    std::memcpy(&num_pts, p + 8, 4);
    if (magic != 0x5053474Eu || (version != 2u && version != 3u) || num_pts == 0) {
        err = "Unsupported SPZ header magic/version";
        return false;
    }
    const uint8_t sh_deg = p[12];
    const uint8_t frac_bits = p[13];
    const float pos_scale = 1.0f / float(1u << frac_bits);
    const uint32_t sh_dim = (sh_deg == 3) ? 15u : (sh_deg == 2 ? 8u : (sh_deg == 1 ? 3u : 0u));
    const size_t rot_bytes = (version >= 3) ? 4u : 3u;

    size_t off = 16;
    const size_t pos_sz = size_t(num_pts) * 9u;
    const size_t alpha_sz = size_t(num_pts);
    const size_t color_sz = size_t(num_pts) * 3u;
    const size_t scale_sz = size_t(num_pts) * 3u;
    const size_t rot_sz = size_t(num_pts) * rot_bytes;
    const size_t sh_sz = size_t(num_pts) * sh_dim * 3u;
    if (off + pos_sz + alpha_sz + color_sz + scale_sz + rot_sz + sh_sz > total) {
        err = "Truncated SPZ stream";
        return false;
    }

    const uint8_t *pos_ptr = p + off; off += pos_sz;
    const uint8_t *alpha_ptr = p + off; off += alpha_sz;
    const uint8_t *color_ptr = p + off; off += color_sz;
    const uint8_t *scale_ptr = p + off; off += scale_sz;
    const uint8_t *rot_ptr = p + off; off += rot_sz;
    const uint8_t *sh_ptr = p + off;

    const uint32_t active_sh = std::min<uint32_t>(sh_deg, std::min<uint32_t>(3u, max_sh_deg));
    const uint32_t active_dim = (active_sh == 3) ? 15u : (active_sh == 2 ? 8u : (active_sh == 1 ? 3u : 0u));

    out.format = "spz";
    out.point_count = num_pts;
    out.sh_degree = active_sh;
    out.sh_mode = (active_sh > 0) ? SH_MODE_PLY_INT8 : SH_MODE_NONE;
    out.ply_sh_scale = 1.0f;
    out.geom.resize(num_pts);
    if (active_sh > 0) out.sh_words.assign(size_t(num_pts) * 12u, 0u);
    else out.sh_words.clear();

    constexpr float kColorScale = 0.15f;
    for (uint32_t i = 0; i < num_pts; ++i) {
        auto read_i24 = [&](size_t boff) -> float {
            int32_t v = int32_t(pos_ptr[boff]) | (int32_t(pos_ptr[boff+1]) << 8) | (int32_t(pos_ptr[boff+2]) << 16);
            if (v & 0x800000) v |= int32_t(0xFF000000u);
            return float(v) * pos_scale;
        };
        float px = read_i24(size_t(i) * 9u + 0u);
        float py = read_i24(size_t(i) * 9u + 3u);
        float pz = read_i24(size_t(i) * 9u + 6u);

        float a = float(alpha_ptr[i]) / 255.0f;
        float r = 0.5f + kShC0 * ((float(color_ptr[i*3+0]) / 255.0f - 0.5f) / kColorScale);
        float g = 0.5f + kShC0 * ((float(color_ptr[i*3+1]) / 255.0f - 0.5f) / kColorScale);
        float b = 0.5f + kShC0 * ((float(color_ptr[i*3+2]) / 255.0f - 0.5f) / kColorScale);

        float lsx = float(scale_ptr[i*3+0]) / 16.0f - 10.0f;
        float lsy = float(scale_ptr[i*3+1]) / 16.0f - 10.0f;
        float lsz = float(scale_ptr[i*3+2]) / 16.0f - 10.0f;

        float qx = 0.0f, qy = 0.0f, qz = 0.0f, qw = 1.0f;
        if (version == 2u) {
            qx = float(rot_ptr[i*3+0]) / 127.5f - 1.0f;
            qy = float(rot_ptr[i*3+1]) / 127.5f - 1.0f;
            qz = float(rot_ptr[i*3+2]) / 127.5f - 1.0f;
            qw = std::sqrt(std::max(0.0f, 1.0f - qx*qx - qy*qy - qz*qz));
        } else {
            uint32_t comp = 0;
            std::memcpy(&comp, rot_ptr + size_t(i) * 4u, 4);
            const uint32_t i_largest = comp >> 30u;
            float q[4] = {};
            float sum_sq = 0.0f;
            constexpr float kSqrt1_2 = 0.7071067811865475f;
            for (int k = 3; k >= 0; --k) {
                if (uint32_t(k) != i_largest) {
                    uint32_t mag = comp & 0x1FFu;
                    uint32_t neg = (comp >> 9u) & 1u;
                    comp >>= 10u;
                    float v = kSqrt1_2 * float(mag) / 511.0f;
                    if (neg) v = -v;
                    q[k] = v;
                    sum_sq += v * v;
                }
            }
            q[i_largest] = std::sqrt(std::max(0.0f, 1.0f - sum_sq));
            qx = q[0]; qy = q[1]; qz = q[2]; qw = q[3];
        }

        out.geom[i] = SplatBaseGeom{
            px, py, pz,
            pack_rgba8(r, g, b, a),
            pack_half2f(lsx, lsy),
            pack_half2f(lsz, qw),
            pack_half2f(qx, qy),
            pack_half2(float_to_half(qz), 0u)
        };

        if (active_sh > 0) {
            int8_t qsh[48] = {};
            const uint8_t *src = sh_ptr + size_t(i) * sh_dim * 3u;
            for (uint32_t k = 0; k < active_dim * 3u; ++k) {
                float v = (float(src[k]) - 128.0f) / 128.0f;
                qsh[k] = int8_t(std::clamp(std::lround(v * 127.0f), -127L, 127L));
            }
            std::memcpy(&out.sh_words[size_t(i) * 12u], qsh, 48);
        }
    }

    compute_bounds(out);
    return true;
}

bool load_splat_raw(const std::string &path, SplatAssetData &out, std::string &err) {
    FILE *f = fopen_utf8(path, "rb");
    if (!f) { err = "Cannot open .splat: " + path; return false; }
    std::fseek(f, 0, SEEK_END);
    long sz = std::ftell(f);
    std::fseek(f, 0, SEEK_SET);
    if (sz <= 0 || (sz % 32) != 0) { std::fclose(f); err = "Invalid .splat size"; return false; }
    const uint32_t n = uint32_t(sz / 32);
    out.format = "splat";
    out.point_count = n;
    out.sh_degree = 0;
    out.sh_mode = SH_MODE_NONE;
    out.geom.resize(n);
    out.sh_words.clear();

    std::vector<uint8_t> raw(size_t(n) * 32u);
    if (!fread_exact(f, raw.data(), raw.size())) { std::fclose(f); err = "Truncated .splat"; return false; }
    std::fclose(f);

    for (uint32_t i = 0; i < n; ++i) {
        const uint8_t *r = raw.data() + size_t(i) * 32u;
        float pos[3], sc[3];
        std::memcpy(pos, r + 0, 12);
        std::memcpy(sc, r + 12, 12);
        uint32_t rgba8 = 0;
        std::memcpy(&rgba8, r + 24, 4);
        float qw = (float(r[28]) - 128.0f) / 128.0f;
        float qx = (float(r[29]) - 128.0f) / 128.0f;
        float qy = (float(r[30]) - 128.0f) / 128.0f;
        float qz = (float(r[31]) - 128.0f) / 128.0f;
        float ql = std::sqrt(qw*qw + qx*qx + qy*qy + qz*qz);
        if (ql > 1e-6f) { qw/=ql; qx/=ql; qy/=ql; qz/=ql; } else { qw=1; qx=qy=qz=0; }
        out.geom[i] = SplatBaseGeom{
            pos[0], pos[1], pos[2], rgba8,
            pack_half2f(std::log(std::max(sc[0], 1e-6f)), std::log(std::max(sc[1], 1e-6f))),
            pack_half2f(std::log(std::max(sc[2], 1e-6f)), qw),
            pack_half2f(qx, qy),
            pack_half2(float_to_half(qz), 0u)
        };
    }
    compute_bounds(out);
    return true;
}

bool load_sgc3(const std::string &path, SplatAssetData &out, std::string &err) {
    FILE *f = fopen_utf8(path, "rb");
    if (!f) { err = "Cannot open SGC3"; return false; }
    uint32_t hdr[8] = {};
    if (!fread_exact(f, hdr, sizeof(hdr)) || std::memcmp(&hdr[0], "SGC3", 4) != 0) {
        std::fclose(f); err = "Invalid SGC3 header"; return false;
    }
    const uint32_t used = hdr[3];
    out.format = "sgc3";
    out.point_count = used;
    out.sh_degree = 0;
    out.sh_mode = SH_MODE_NONE;
    out.geom.resize(used);
    out.sh_words.clear();

    std::vector<float> pos(size_t(used) * 3u);
    std::vector<uint16_t> sc(size_t(used) * 3u);
    std::vector<uint16_t> qt(size_t(used) * 4u);
    std::vector<uint32_t> rgba(used);
    if (!fread_exact(f, pos.data(), pos.size() * 4u) ||
        !fread_exact(f, sc.data(), sc.size() * 2u)) { std::fclose(f); err = "Truncated SGC3"; return false; }
    size_t sc_bytes = sc.size() * 2u;
    if ((sc_bytes & 3u) != 0) { uint8_t pad[4]; fread_exact(f, pad, 4u - (sc_bytes & 3u)); }
    if (!fread_exact(f, qt.data(), qt.size() * 2u) ||
        !fread_exact(f, rgba.data(), rgba.size() * 4u)) { std::fclose(f); err = "Truncated SGC3 quats/rgba"; return false; }
    std::fclose(f);

    for (uint32_t i = 0; i < used; ++i) {
        out.geom[i] = SplatBaseGeom{
            pos[i*3+0], pos[i*3+1], pos[i*3+2], rgba[i],
            pack_half2(sc[i*3+0], sc[i*3+1]),
            pack_half2(sc[i*3+2], qt[i*4+3]),
            pack_half2(qt[i*4+0], qt[i*4+1]),
            pack_half2(qt[i*4+2], 0u)
        };
    }
    compute_bounds(out);
    return true;
}

} // anonymous namespace

std::string compute_file_sha256(const std::string &utf8_path, std::string &out_error) {
    FILE *f = fopen_utf8(utf8_path, "rb");
    if (!f) { out_error = "Cannot open file for SHA-256: " + utf8_path; return ""; }
    Sha256Ctx ctx;
    std::vector<uint8_t> buf(4u * 1024u * 1024u);
    while (true) {
        size_t n = std::fread(buf.data(), 1, buf.size(), f);
        if (n > 0) ctx.update(buf.data(), n);
        if (n < buf.size()) break;
    }
    std::fclose(f);
    return ctx.final_hex();
}

bool load_splat_asset(const std::string &utf8_path, uint32_t max_sh_degree, SplatAssetData &out, std::string &out_error) {
    out = SplatAssetData{};
    out.source_path = utf8_path;
    std::string sha_err;
    out.sha256 = compute_file_sha256(utf8_path, sha_err);
    if (out.sha256.empty()) { out_error = sha_err; return false; }

    std::string ext = to_lower_ext(utf8_path);
    if (ext == ".sog") return load_sog_v2(utf8_path, max_sh_degree, out, out_error);
    if (ext == ".ply") return load_ply(utf8_path, max_sh_degree, out, out_error);
    if (ext == ".spz") return load_spz(utf8_path, max_sh_degree, out, out_error);
    if (ext == ".splat") return load_splat_raw(utf8_path, out, out_error);
    if (ext == ".sgc3" || ext == ".bin") return load_sgc3(utf8_path, out, out_error);

    // Fallback: sniff magic bytes
    FILE *f = fopen_utf8(utf8_path, "rb");
    if (!f) { out_error = "Cannot open file: " + utf8_path; return false; }
    uint8_t magic[4] = {};
    size_t n = std::fread(magic, 1, 4, f);
    std::fclose(f);
    if (n >= 3 && std::memcmp(magic, "ply", 3) == 0) return load_ply(utf8_path, max_sh_degree, out, out_error);
    if (n == 4 && std::memcmp(magic, "SGC3", 4) == 0) return load_sgc3(utf8_path, out, out_error);
    if (n >= 2 && magic[0] == 'P' && magic[1] == 'K') return load_sog_v2(utf8_path, max_sh_degree, out, out_error);
    if (n >= 2 && magic[0] == 0x1Fu && magic[1] == 0x8Bu) return load_spz(utf8_path, max_sh_degree, out, out_error);

    out_error = "Unsupported 3DGS format: " + ext;
    return false;
}

void init_identity_curve_lut(uint32_t out_lut[256]) {
    for (uint32_t i = 0; i < 256u; ++i) {
        out_lut[i] = i | (i << 8) | (i << 16) | (i << 24);
    }
}

// Fritsch-Carlson Monotone Cubic Hermite Spline (zero overshoot, matches ToneCurveWidget bit-for-bit)
void bake_curve_channel_256(const std::vector<std::pair<float, float>> &raw_pts, uint8_t out_ch[256]) {
    std::vector<std::pair<float, float>> pts = raw_pts;
    if (pts.size() < 2) {
        for (int i = 0; i < 256; ++i) out_ch[i] = static_cast<uint8_t>(i);
        return;
    }
    std::sort(pts.begin(), pts.end(), [](const auto &a, const auto &b) { return a.first < b.first; });
    const size_t n = pts.size();
    std::vector<float> dx(n - 1), dy(n - 1), d(n - 1), m(n, 0.0f);
    for (size_t i = 0; i + 1 < n; ++i) {
        dx[i] = std::max(1e-5f, pts[i + 1].first - pts[i].first);
        dy[i] = pts[i + 1].second - pts[i].second;
        d[i] = dy[i] / dx[i];
    }
    m[0] = d[0];
    m[n - 1] = d[n - 2];
    for (size_t i = 1; i + 1 < n; ++i) {
        if (d[i - 1] * d[i] <= 0.0f) {
            m[i] = 0.0f;
        } else {
            m[i] = 0.5f * (d[i - 1] + d[i]);
        }
    }
    for (size_t i = 0; i + 1 < n; ++i) {
        if (std::fabs(d[i]) < 1e-6f) {
            m[i] = 0.0f;
            m[i + 1] = 0.0f;
        } else {
            float a = m[i] / d[i];
            float b = m[i + 1] / d[i];
            float h = std::hypot(a, b);
            if (h > 3.0f) {
                float tau = 3.0f / h;
                m[i] = tau * a * d[i];
                m[i + 1] = tau * b * d[i];
            }
        }
    }
    size_t seg = 0;
    for (int i = 0; i < 256; ++i) {
        float x = float(i) / 255.0f;
        float y = x;
        if (x <= pts.front().first) {
            y = pts.front().second;
        } else if (x >= pts.back().first) {
            y = pts.back().second;
        } else {
            while (seg + 1 < n - 1 && x > pts[seg + 1].first) ++seg;
            float h = dx[seg];
            float t = clamp01((x - pts[seg].first) / h);
            float t2 = t * t;
            float t3 = t2 * t;
            float h00 = 2.0f * t3 - 3.0f * t2 + 1.0f;
            float h10 = t3 - 2.0f * t2 + t;
            float h01 = -2.0f * t3 + 3.0f * t2;
            float h11 = t3 - t2;
            y = h00 * pts[seg].second + h10 * h * m[seg] + h01 * pts[seg + 1].second + h11 * h * m[seg + 1];
        }
        out_ch[i] = static_cast<uint8_t>(std::clamp(std::lround(clamp01(y) * 255.0f), 0L, 255L));
    }
}

static inline float sample_curve_ch_cpu(const uint32_t lut[256], float v, uint32_t shift) {
    float f = clamp01(v) * 255.0f;
    int i0 = std::clamp(int(std::floor(f)), 0, 255);
    int i1 = std::min(255, i0 + 1);
    float t = f - float(i0);
    float y0 = float((lut[i0] >> shift) & 0xFFu) / 255.0f;
    float y1 = float((lut[i1] >> shift) & 0xFFu) / 255.0f;
    return y0 + (y1 - y0) * t;
}

void apply_color_grade_cpu(float &r, float &g, float &b, float &a, const ColorGradeParams &gpar, bool for_bake) {
    const float exp_gain = gpar.light_enabled ? std::pow(2.0f, gpar.exposure) : 1.0f;
    const float bp = gpar.black_point;
    const float wp = gpar.white_point;
    const float inv_span = 1.0f / std::max(0.001f, wp - bp);
    const float temp = gpar.color_enabled ? gpar.temperature : 0.0f;
    const float ts = gpar.color_enabled ? gpar.tint_shift : 0.0f;
    const float tr = (gpar.color_enabled ? gpar.tint[0] : 1.0f) * (1.0f + ts * 0.22f);
    const float tg = (gpar.color_enabled ? gpar.tint[1] : 1.0f) * (1.0f - ts * 0.45f);
    const float tb = (gpar.color_enabled ? gpar.tint[2] : 1.0f) * (1.0f + ts * 0.22f);

    float cr = (r - bp) * (exp_gain * inv_span * tr * (1.0f + temp)) + (gpar.light_enabled ? gpar.brightness : 0.0f);
    float cg = (g - bp) * (exp_gain * inv_span * tg) + (gpar.light_enabled ? gpar.brightness : 0.0f);
    float cb = (b - bp) * (exp_gain * inv_span * tb * (1.0f - temp)) + (gpar.light_enabled ? gpar.brightness : 0.0f);

    const float contrast = gpar.light_enabled ? gpar.contrast : 1.0f;
    cr = (cr - 0.5f) * contrast + 0.5f;
    cg = (cg - 0.5f) * contrast + 0.5f;
    cb = (cb - 0.5f) * contrast + 0.5f;

    if (gpar.light_enabled && (std::fabs(gpar.shadows) > 1e-4f || std::fabs(gpar.highlights) > 1e-4f ||
                               std::fabs(gpar.blacks) > 1e-4f || std::fabs(gpar.whites) > 1e-4f)) {
        float lum = clamp01(cr * 0.299f + cg * 0.587f + cb * 0.114f);
        float invL = 1.0f - lum;
        float shW = invL * invL;
        float hiW = lum * lum;
        float delta = gpar.shadows * 0.34f * shW + gpar.highlights * 0.34f * hiW +
                      gpar.blacks * 0.28f * shW * invL + gpar.whites * 0.28f * hiW * lum;
        cr += delta; cg += delta; cb += delta;
    }

    if (gpar.color_enabled && std::fabs(gpar.vibrance) > 1e-4f) {
        float curSat = clamp01(std::max({cr, cg, cb}) - std::min({cr, cg, cb}));
        float greyV = cr * 0.299f + cg * 0.587f + cb * 0.114f;
        float vg = 1.0f + gpar.vibrance * (1.0f - curSat) * 0.85f;
        cr = greyV + (cr - greyV) * vg;
        cg = greyV + (cg - greyV) * vg;
        cb = greyV + (cb - greyV) * vg;
    }

    const float sat = gpar.color_enabled ? gpar.saturation : 1.0f;
    float grey = cr * 0.299f + cg * 0.587f + cb * 0.114f;
    cr = clamp01(grey + (cr - grey) * sat);
    cg = clamp01(grey + (cg - grey) * sat);
    cb = clamp01(grey + (cb - grey) * sat);

    if (std::fabs(gpar.gamma - 1.0f) > 1e-3f) {
        float invG = 1.0f / std::max(0.1f, gpar.gamma);
        cr = std::pow(std::max(cr, 1e-4f), invG);
        cg = std::pow(std::max(cg, 1e-4f), invG);
        cb = std::pow(std::max(cb, 1e-4f), invG);
    }

    // 4-Channel Monotone Cubic Tone Curve (R/G/B per-channel then Master RGB)
    if (gpar.curve_enabled) {
        cr = sample_curve_ch_cpu(gpar.curve_lut, cr, 8u);
        cg = sample_curve_ch_cpu(gpar.curve_lut, cg, 16u);
        cb = sample_curve_ch_cpu(gpar.curve_lut, cb, 24u);
        cr = sample_curve_ch_cpu(gpar.curve_lut, cr, 0u);
        cg = sample_curve_ch_cpu(gpar.curve_lut, cg, 0u);
        cb = sample_curve_ch_cpu(gpar.curve_lut, cb, 0u);
    }

    if (gpar.hsl_enabled) {
        static constexpr float centers[8] = {0.0f, 30.0f/360.0f, 60.0f/360.0f, 120.0f/360.0f, 165.0f/360.0f, 220.0f/360.0f, 275.0f/360.0f, 315.0f/360.0f};
        static constexpr float hwidths[8] = {20.0f/360.0f, 20.0f/360.0f, 20.0f/360.0f, 25.0f/360.0f, 20.0f/360.0f, 25.0f/360.0f, 20.0f/360.0f, 20.0f/360.0f};
        bool any_hsl = false;
        for (int i = 0; i < 8; ++i) {
            if (std::fabs(gpar.hsl_hue[i]) > 1e-4f || std::fabs(gpar.hsl_sat[i]) > 1e-4f || std::fabs(gpar.hsl_light[i]) > 1e-4f) {
                any_hsl = true; break;
            }
        }
        if (any_hsl) {
            float h0, s0, l0;
            rgb2hsl_cpu(cr, cg, cb, h0, s0, l0);
            float tw = 0.0f, sh = 0.0f, ss = 0.0f, sl = 0.0f;
            for (int i = 0; i < 8; ++i) {
                float d = std::fabs(h0 - centers[i]);
                d = std::min(d, 1.0f - d);
                if (d < hwidths[i]) {
                    float t = 1.0f - d / hwidths[i];
                    float w = t * t * (3.0f - 2.0f * t);
                    tw += w; sh += w * gpar.hsl_hue[i]; ss += w * gpar.hsl_sat[i]; sl += w * gpar.hsl_light[i];
                }
            }
            if (tw > 1e-4f) {
                float invW = 1.0f / tw;
                float nh = std::fmod(std::fmod(h0 + sh * invW, 1.0f) + 1.0f, 1.0f);
                hsl2rgb_cpu(nh, clamp01(s0 + ss * invW), clamp01(l0 + sl * invW), cr, cg, cb);
            }
        }
        if (gpar.pc_enabled) {
            float h0, s0, l0;
            rgb2hsl_cpu(cr, cg, cb, h0, s0, l0);
            float dh = std::fabs(h0 - gpar.pc_target_hsl[0]); dh = std::min(dh, 1.0f - dh);
            float hw = std::max(0.015f, gpar.pc_tolerance * 0.36f);
            float wh = smoothstep01(1.0f - dh / hw);
            float satTol = 0.14f + gpar.pc_color_range * 0.86f;
            float ws = smoothstep01(1.0f - std::max(0.0f, std::fabs(s0 - gpar.pc_target_hsl[1]) - satTol * 0.32f) / (satTol * 0.68f + 1e-4f));
            float lumTol = 0.18f + gpar.pc_color_range * 0.82f;
            float wl = smoothstep01(1.0f - std::max(0.0f, std::fabs(l0 - gpar.pc_target_hsl[2]) - lumTol * 0.32f) / (lumTol * 0.68f + 1e-4f));
            float wpc = wh * ws * wl;
            if (!for_bake && gpar.pc_visualize) {
                float lumVis = (cr * 0.299f + cg * 0.587f + cb * 0.114f) * 0.45f;
                cr = lumVis + (cr - lumVis) * wpc;
                cg = lumVis + (cg - lumVis) * wpc;
                cb = lumVis + (cb - lumVis) * wpc;
            } else if (wpc > 1e-4f) {
                float nh = std::fmod(std::fmod(h0 + gpar.pc_hue * wpc, 1.0f) + 1.0f, 1.0f);
                hsl2rgb_cpu(nh, clamp01(s0 + gpar.pc_sat * wpc), clamp01(l0 + gpar.pc_light * wpc), cr, cg, cb);
            }
        }
    }

    if (gpar.lut_enabled && !gpar.lut_rgba.empty() && gpar.lut_intensity > 1e-4f) {
        float lr, lg, lb;
        sample_lut_cpu(gpar.lut_rgba, cr, cg, cb, lr, lg, lb);
        float k = clamp01(gpar.lut_intensity);
        cr += (lr - cr) * k; cg += (lg - cg) * k; cb += (lb - cb) * k;
    }

    if (std::fabs(gpar.out_black) > 1e-4f || std::fabs(gpar.out_white - 1.0f) > 1e-4f) {
        float span = gpar.out_white - gpar.out_black;
        cr = gpar.out_black + clamp01(cr) * span;
        cg = gpar.out_black + clamp01(cg) * span;
        cb = gpar.out_black + clamp01(cb) * span;
    }

    r = clamp01(cr); g = clamp01(cg); b = clamp01(cb);
    a = clamp01(a * (gpar.light_enabled ? gpar.transparency : 1.0f));
}

void apply_color_grade_sh_cpu(float &r, float &g, float &b, const ColorGradeParams &gpar) {
    const float exp_gain = gpar.light_enabled ? std::pow(2.0f, gpar.exposure) : 1.0f;
    const float inv_span = 1.0f / std::max(0.001f, gpar.white_point - gpar.black_point);
    const float out_span = gpar.out_white - gpar.out_black;
    const float contrast = gpar.light_enabled ? gpar.contrast : 1.0f;
    const float temp = gpar.color_enabled ? gpar.temperature : 0.0f;
    const float ts = gpar.color_enabled ? gpar.tint_shift : 0.0f;
    const float tr = (gpar.color_enabled ? gpar.tint[0] : 1.0f) * (1.0f + ts * 0.22f);
    const float tg = (gpar.color_enabled ? gpar.tint[1] : 1.0f) * (1.0f - ts * 0.45f);
    const float tb = (gpar.color_enabled ? gpar.tint[2] : 1.0f) * (1.0f + ts * 0.22f);
    const float k = exp_gain * inv_span * out_span * contrast;
    float cr = r * k * tr * (1.0f + temp);
    float cg = g * k * tg;
    float cb = b * k * tb * (1.0f - temp);
    const float sat = gpar.color_enabled ? gpar.saturation : 1.0f;
    float grey = cr * 0.299f + cg * 0.587f + cb * 0.114f;
    r = grey + (cr - grey) * sat;
    g = grey + (cg - grey) * sat;
    b = grey + (cb - grey) * sat;
}

static bool mat4_is_identity(const float m[16]) {
    static constexpr float id[16] = {1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1};
    for (int i = 0; i < 16; ++i) if (std::fabs(m[i] - id[i]) > 1e-6f) return false;
    return true;
}

static void mul_mat4_pt(const float m[16], float &x, float &y, float &z) {
    float nx = m[0]*x + m[4]*y + m[8]*z + m[12];
    float ny = m[1]*x + m[5]*y + m[9]*z + m[13];
    float nz = m[2]*x + m[6]*y + m[10]*z + m[14];
    x = nx; y = ny; z = nz;
}

static void extract_rot_quat_scale(const float m[16], float &qw, float &qx, float &qy, float &qz, float &sx, float &sy, float &sz) {
    sx = std::sqrt(m[0]*m[0] + m[1]*m[1] + m[2]*m[2]);
    sy = std::sqrt(m[4]*m[4] + m[5]*m[5] + m[6]*m[6]);
    sz = std::sqrt(m[8]*m[8] + m[9]*m[9] + m[10]*m[10]);
    if (sx < 1e-8f) sx = 1.0f;
    if (sy < 1e-8f) sy = 1.0f;
    if (sz < 1e-8f) sz = 1.0f;
    float r00 = m[0]/sx, r10 = m[1]/sx, r20 = m[2]/sx;
    float r01 = m[4]/sy, r11 = m[5]/sy, r21 = m[6]/sy;
    float r02 = m[8]/sz, r12 = m[9]/sz, r22 = m[10]/sz;
    float tr = r00 + r11 + r22;
    if (tr > 0.0f) {
        float s = std::sqrt(tr + 1.0f) * 2.0f;
        qw = 0.25f * s; qx = (r21 - r12) / s; qy = (r02 - r20) / s; qz = (r10 - r01) / s;
    } else if (r00 > r11 && r00 > r22) {
        float s = std::sqrt(1.0f + r00 - r11 - r22) * 2.0f;
        qw = (r21 - r12) / s; qx = 0.25f * s; qy = (r01 + r10) / s; qz = (r02 + r20) / s;
    } else if (r11 > r22) {
        float s = std::sqrt(1.0f + r11 - r00 - r22) * 2.0f;
        qw = (r02 - r20) / s; qx = (r01 + r10) / s; qy = 0.25f * s; qz = (r12 + r21) / s;
    } else {
        float s = std::sqrt(1.0f + r22 - r00 - r11) * 2.0f;
        qw = (r10 - r01) / s; qx = (r02 + r20) / s; qy = (r12 + r21) / s; qz = 0.25f * s;
    }
}

static void mul_quat_wxyz(float aw, float ax, float ay, float az, float bw, float bx, float by, float bz,
                          float &ow, float &ox, float &oy, float &oz) {
    ow = aw*bw - ax*bx - ay*by - az*bz;
    ox = aw*bx + ax*bw + ay*bz - az*by;
    oy = aw*by - ax*bz + ay*bw + az*bx;
    oz = aw*bz + ax*by - ay*bx + az*bw;
    float l = std::sqrt(ow*ow + ox*ox + oy*oy + oz*oz);
    if (l > 1e-8f) { ow /= l; ox /= l; oy /= l; oz /= l; }
}

bool export_splat_ply(
    const SplatAssetData &asset,
    const std::vector<uint32_t> &state_obj,
    const float obj_mats[64][16],
    const uint32_t obj_visible_mask[64],
    const std::vector<SplatBaseGeom> &extra_splats,
    const std::vector<uint32_t> &extra_state_obj,
    const ColorGradeParams *grade_opt,
    bool apply_grade,
    const uint32_t obj_grade_mask[64],
    bool grade_selection_only,
    uint32_t export_sh_degree,
    const std::string &out_utf8_path,
    uint32_t &out_written_count,
    std::string &out_error) {

    out_written_count = 0;
    if (out_utf8_path == asset.source_path) {
        out_error = "REFUSED_OVERWRITE_SOURCE: Export path must differ from read-only source asset.";
        return false;
    }

    const uint32_t n = asset.point_count;
    uint32_t keep_count = 0;
    for (uint32_t i = 0; i < n; ++i) {
        uint32_t st = (i < state_obj.size()) ? state_obj[i] : 0u;
        if ((st & (FLAG_DELETED | FLAG_HIDDEN)) != 0u) continue;
        uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
        if (obj_visible_mask[oid] == 0u) continue;
        keep_count++;
    }
    uint32_t keep_extra = 0;
    for (size_t k = 0; k < extra_splats.size(); ++k) {
        uint32_t st = (k < extra_state_obj.size()) ? extra_state_obj[k] : 0u;
        if ((st & (FLAG_DELETED | FLAG_HIDDEN)) != 0u) continue;
        uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
        if (obj_visible_mask[oid] == 0u) continue;
        keep_extra++;
    }
    const uint32_t total_out = keep_count + keep_extra;

    // Atomic .tmp file write (guards read-only directories!)
    std::string tmp_path = out_utf8_path + ".splat_tmp";
    FILE *fout = fopen_utf8(tmp_path, "wb");
    if (!fout) {
        out_error = "WRITABLE_CHECK_FAILED: Cannot create temporary output file at " + tmp_path;
        return false;
    }

    // Lossless passthrough fast-path when source is binary PLY and no extra splats & no transforms/grade
    bool any_non_id = false;
    for (uint32_t o = 0; o < 64; ++o) {
        if (obj_visible_mask[o] && !mat4_is_identity(obj_mats[o])) { any_non_id = true; break; }
    }
    const bool pure_ply_filter = (asset.format == "ply" && keep_extra == 0u && !any_non_id && !apply_grade && export_sh_degree >= asset.sh_degree);

    if (pure_ply_filter) {
        FILE *fin = fopen_utf8(asset.source_path, "rb");
        if (fin) {
            std::string hdr;
            char linebuf[512];
            uint32_t stride = 0;
            bool in_v = false, bin_le = false;
            while (std::fgets(linebuf, sizeof(linebuf), fin)) {
                std::string l(linebuf);
                if (l.rfind("format binary_little_endian", 0) == 0) bin_le = true;
                if (l.rfind("element vertex ", 0) == 0) {
                    in_v = true;
                    hdr += "element vertex " + std::to_string(total_out) + "\n";
                    continue;
                } else if (l.rfind("element ", 0) == 0) {
                    in_v = false;
                } else if (in_v && l.rfind("property ", 0) == 0) {
                    std::istringstream ls(l);
                    std::string p1, pt; ls >> p1 >> pt;
                    if (pt == "float" || pt == "float32" || pt == "int" || pt == "int32" || pt == "uint" || pt == "uint32") stride += 4;
                    else if (pt == "double" || pt == "float64") stride += 8;
                    else if (pt == "short" || pt == "int16" || pt == "ushort" || pt == "uint16") stride += 2;
                    else stride += 1;
                }
                hdr += l;
                if (l.rfind("end_header", 0) == 0) break;
            }
            if (bin_le && stride > 0) {
                std::fwrite(hdr.data(), 1, hdr.size(), fout);
                const uint32_t chunk = std::max<uint32_t>(1u, (4u * 1024u * 1024u) / stride);
                std::vector<uint8_t> inbuf(size_t(chunk) * stride);
                std::vector<uint8_t> outbuf;
                outbuf.reserve(inbuf.size());
                uint32_t done = 0;
                while (done < n) {
                    uint32_t take = std::min(chunk, n - done);
                    if (!fread_exact(fin, inbuf.data(), size_t(take) * stride)) {
                        std::fclose(fin); std::fclose(fout); remove_utf8(tmp_path);
                        out_error = "Truncated source PLY during lossless stream bake";
                        return false;
                    }
                    outbuf.clear();
                    for (uint32_t i = 0; i < take; ++i) {
                        uint32_t st = state_obj[done + i];
                        if ((st & (FLAG_DELETED | FLAG_HIDDEN)) != 0u) continue;
                        uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
                        if (obj_visible_mask[oid] == 0u) continue;
                        const uint8_t *row = inbuf.data() + size_t(i) * stride;
                        outbuf.insert(outbuf.end(), row, row + stride);
                    }
                    if (!outbuf.empty()) std::fwrite(outbuf.data(), 1, outbuf.size(), fout);
                    done += take;
                }
                std::fclose(fin);
                if (std::fflush(fout) != 0 || std::ferror(fout)) {
                    std::fclose(fout); remove_utf8(tmp_path);
                    out_error = "Disk write error while flushing PLY";
                    return false;
                }
                std::fclose(fout);
                if (!rename_utf8_replace(tmp_path, out_utf8_path)) {
                    remove_utf8(tmp_path);
                    out_error = "Atomic rename failed for " + out_utf8_path;
                    return false;
                }
                out_written_count = total_out;
                return true;
            }
            std::fclose(fin);
        }
    }

    // Standard full reconstruction binary PLY export (works for .sog, .spz, .ply + transforms + grading + inpaint)
    const uint32_t sh_deg = std::min<uint32_t>(std::min<uint32_t>(export_sh_degree, asset.sh_degree), 3u);
    const uint32_t rest_per_chan = (sh_deg == 3) ? 15u : (sh_deg == 2 ? 8u : (sh_deg == 1 ? 3u : 0u));
    const uint32_t total_rest = rest_per_chan * 3u;

    std::ostringstream hs;
    hs << "ply\nformat binary_little_endian 1.0\n"
       << "element vertex " << total_out << "\n"
       << "property float x\nproperty float y\nproperty float z\n"
       << "property float f_dc_0\nproperty float f_dc_1\nproperty float f_dc_2\n";
    for (uint32_t k = 0; k < total_rest; ++k) hs << "property float f_rest_" << k << "\n";
    hs << "property float opacity\n"
       << "property float scale_0\nproperty float scale_1\nproperty float scale_2\n"
       << "property float rot_0\nproperty float rot_1\nproperty float rot_2\nproperty float rot_3\n"
       << "end_header\n";
    std::string hdr_str = hs.str();
    std::fwrite(hdr_str.data(), 1, hdr_str.size(), fout);

    const uint32_t floats_per_v = 14u + total_rest;
    std::vector<float> row_buf;
    row_buf.reserve(size_t(floats_per_v) * 4096u);

    auto flush_rows = [&]() -> bool {
        if (row_buf.empty()) return true;
        size_t want = row_buf.size() * sizeof(float);
        bool ok = (std::fwrite(row_buf.data(), 1, want, fout) == want);
        row_buf.clear();
        return ok;
    };

    auto emit_splat = [&](const SplatBaseGeom &g, uint32_t src_idx, bool is_extra, uint32_t oid, uint32_t st) {
        float px = g.px, py = g.py, pz = g.pz;
        float r = float(g.rgba8 & 0xFFu) / 255.0f;
        float gr = float((g.rgba8 >> 8) & 0xFFu) / 255.0f;
        float b = float((g.rgba8 >> 16) & 0xFFu) / 255.0f;
        float a = float((g.rgba8 >> 24) & 0xFFu) / 255.0f;
        float lsx = half_to_float(uint16_t(g.scale_xy_f16 & 0xFFFFu));
        float lsy = half_to_float(uint16_t(g.scale_xy_f16 >> 16));
        float lsz = half_to_float(uint16_t(g.scale_z_qw_f16 & 0xFFFFu));
        float qw  = half_to_float(uint16_t(g.scale_z_qw_f16 >> 16));
        float qx  = half_to_float(uint16_t(g.quat_xy_f16 & 0xFFFFu));
        float qy  = half_to_float(uint16_t(g.quat_xy_f16 >> 16));
        float qz  = half_to_float(uint16_t(g.quat_z_shlabel & 0xFFFFu));

        if (oid < 64u && !mat4_is_identity(obj_mats[oid])) {
            mul_mat4_pt(obj_mats[oid], px, py, pz);
            float mw, mx, my, mz, msx, msy, msz;
            extract_rot_quat_scale(obj_mats[oid], mw, mx, my, mz, msx, msy, msz);
            mul_quat_wxyz(mw, mx, my, mz, qw, qx, qy, qz, qw, qx, qy, qz);
            lsx += std::log(msx); lsy += std::log(msy); lsz += std::log(msz);
        }

        const bool in_grade = apply_grade && grade_opt &&
            (grade_selection_only ? ((st & FLAG_SELECTED) != 0u) : (oid < 64u && obj_grade_mask[oid] != 0u));
        if (in_grade) {
            apply_color_grade_cpu(r, gr, b, a, *grade_opt, true);
        }

        float dc0 = (r - 0.5f) / kShC0;
        float dc1 = (gr - 0.5f) / kShC0;
        float dc2 = (b - 0.5f) / kShC0;
        float ac = std::clamp(a, 1e-4f, 1.0f - 1e-4f);
        float op_logit = std::log(ac / (1.0f - ac));

        row_buf.push_back(px); row_buf.push_back(py); row_buf.push_back(pz);
        row_buf.push_back(dc0); row_buf.push_back(dc1); row_buf.push_back(dc2);

        if (total_rest > 0) {
            float sh_planar[45] = {};
            if (!is_extra && asset.sh_mode != SH_MODE_NONE) {
                for (uint32_t c = 0; c < rest_per_chan; ++c) {
                    float sr = 0.0f, sg = 0.0f, sb = 0.0f;
                    if (asset.sh_mode == SH_MODE_SOG_PALETTE) {
                        uint32_t lbl = g.quat_z_shlabel >> 16u;
                        uint32_t bw = lbl * asset.sh_palette_stride_words;
                        uint32_t h0 = c * 3u;
                        auto get_h = [&](uint32_t hi) -> float {
                            uint32_t w = asset.sh_words[bw + (hi >> 1u)];
                            return half_to_float(uint16_t((hi & 1u) ? (w >> 16) : (w & 0xFFFFu)));
                        };
                        sr = get_h(h0); sg = get_h(h0 + 1); sb = get_h(h0 + 2);
                    } else if (asset.sh_mode == SH_MODE_PLY_INT8) {
                        const int8_t *qsh = reinterpret_cast<const int8_t *>(&asset.sh_words[size_t(src_idx) * 12u]);
                        float s = asset.ply_sh_scale / 127.0f;
                        sr = qsh[c*3+0] * s; sg = qsh[c*3+1] * s; sb = qsh[c*3+2] * s;
                    }
                    if (in_grade) apply_color_grade_sh_cpu(sr, sg, sb, *grade_opt);
                    sh_planar[c] = sr;
                    sh_planar[rest_per_chan + c] = sg;
                    sh_planar[rest_per_chan * 2 + c] = sb;
                }
            }
            for (uint32_t k = 0; k < total_rest; ++k) row_buf.push_back(sh_planar[k]);
        }

        row_buf.push_back(op_logit);
        row_buf.push_back(lsx); row_buf.push_back(lsy); row_buf.push_back(lsz);
        row_buf.push_back(qw); row_buf.push_back(qx); row_buf.push_back(qy); row_buf.push_back(qz);
    };

    for (uint32_t i = 0; i < n; ++i) {
        uint32_t st = (i < state_obj.size()) ? state_obj[i] : 0u;
        if ((st & (FLAG_DELETED | FLAG_HIDDEN)) != 0u) continue;
        uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
        if (obj_visible_mask[oid] == 0u) continue;
        emit_splat(asset.geom[i], i, false, oid, st);
        if (row_buf.size() >= size_t(floats_per_v) * 4096u) {
            if (!flush_rows()) { std::fclose(fout); remove_utf8(tmp_path); out_error = "PLY write failed"; return false; }
        }
    }
    for (size_t k = 0; k < extra_splats.size(); ++k) {
        uint32_t st = (k < extra_state_obj.size()) ? extra_state_obj[k] : 0u;
        if ((st & (FLAG_DELETED | FLAG_HIDDEN)) != 0u) continue;
        uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
        if (obj_visible_mask[oid] == 0u) continue;
        emit_splat(extra_splats[k], 0, true, oid, st);
        if (row_buf.size() >= size_t(floats_per_v) * 4096u) {
            if (!flush_rows()) { std::fclose(fout); remove_utf8(tmp_path); out_error = "PLY write failed"; return false; }
        }
    }
    if (!flush_rows() || std::fflush(fout) != 0 || std::ferror(fout)) {
        std::fclose(fout); remove_utf8(tmp_path);
        out_error = "PLY final flush failed";
        return false;
    }
    std::fclose(fout);
    if (!rename_utf8_replace(tmp_path, out_utf8_path)) {
        remove_utf8(tmp_path);
        out_error = "Atomic rename failed for " + out_utf8_path;
        return false;
    }
    out_written_count = total_out;
    return true;
}

bool export_splat_spz(
    const SplatAssetData &asset,
    const std::vector<uint32_t> &state_obj,
    const float obj_mats[64][16],
    const uint32_t obj_visible_mask[64],
    const std::vector<SplatBaseGeom> &extra_splats,
    const std::vector<uint32_t> &extra_state_obj,
    const ColorGradeParams *grade_opt,
    bool apply_grade,
    const uint32_t obj_grade_mask[64],
    bool grade_selection_only,
    uint32_t export_sh_degree,
    const std::string &out_utf8_path,
    uint32_t &out_written_count,
    std::string &out_error) {

    using namespace godot;
    out_written_count = 0;
    if (out_utf8_path == asset.source_path) {
        out_error = "REFUSED_OVERWRITE_SOURCE";
        return false;
    }

    std::vector<uint32_t> keep_ids;
    keep_ids.reserve(asset.point_count);
    for (uint32_t i = 0; i < asset.point_count; ++i) {
        uint32_t st = (i < state_obj.size()) ? state_obj[i] : 0u;
        if ((st & (FLAG_DELETED | FLAG_HIDDEN)) != 0u) continue;
        uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
        if (obj_visible_mask[oid] == 0u) continue;
        keep_ids.push_back(i);
    }
    std::vector<uint32_t> keep_extra_ids;
    keep_extra_ids.reserve(extra_splats.size());
    for (uint32_t k = 0; k < uint32_t(extra_splats.size()); ++k) {
        uint32_t st = (k < extra_state_obj.size()) ? extra_state_obj[k] : 0u;
        if ((st & (FLAG_DELETED | FLAG_HIDDEN)) != 0u) continue;
        uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
        if (obj_visible_mask[oid] == 0u) continue;
        keep_extra_ids.push_back(k);
    }
    const uint32_t total = uint32_t(keep_ids.size() + keep_extra_ids.size());
    const uint8_t sh_deg = uint8_t(std::min<uint32_t>(std::min<uint32_t>(export_sh_degree, asset.sh_degree), 3u));
    const uint32_t sh_dim = (sh_deg == 3) ? 15u : (sh_deg == 2 ? 8u : (sh_deg == 1 ? 3u : 0u));
    const uint8_t frac_bits = 12;
    const float pos_mul = float(1u << frac_bits);

    const size_t total_bytes = 16u + size_t(total) * (9u + 1u + 3u + 3u + 3u + sh_dim * 3u);
    PackedByteArray raw;
    raw.resize(int64_t(total_bytes));
    uint8_t *p = raw.ptrw();

    uint32_t magic = 0x5053474Eu, ver = 2u;
    std::memcpy(p + 0, &magic, 4);
    std::memcpy(p + 4, &ver, 4);
    std::memcpy(p + 8, &total, 4);
    p[12] = sh_deg; p[13] = frac_bits; p[14] = 0; p[15] = 0;

    uint8_t *pos_dst = p + 16;
    uint8_t *alpha_dst = pos_dst + size_t(total) * 9u;
    uint8_t *col_dst = alpha_dst + size_t(total);
    uint8_t *sc_dst = col_dst + size_t(total) * 3u;
    uint8_t *rot_dst = sc_dst + size_t(total) * 3u;
    uint8_t *sh_dst = rot_dst + size_t(total) * 3u;

    auto write_i24 = [](uint8_t *dst, float v, float mul) {
        int32_t q = int32_t(std::clamp(std::lround(v * mul), -8388607L, 8388607L));
        dst[0] = uint8_t(q & 0xFF);
        dst[1] = uint8_t((q >> 8) & 0xFF);
        dst[2] = uint8_t((q >> 16) & 0xFF);
    };

    auto encode_one = [&](uint32_t out_i, const SplatBaseGeom &g, uint32_t src_idx, bool is_extra, uint32_t oid, uint32_t st) {
        float px = g.px, py = g.py, pz = g.pz;
        float r = float(g.rgba8 & 0xFFu) / 255.0f;
        float gr = float((g.rgba8 >> 8) & 0xFFu) / 255.0f;
        float b = float((g.rgba8 >> 16) & 0xFFu) / 255.0f;
        float a = float((g.rgba8 >> 24) & 0xFFu) / 255.0f;
        float lsx = half_to_float(uint16_t(g.scale_xy_f16 & 0xFFFFu));
        float lsy = half_to_float(uint16_t(g.scale_xy_f16 >> 16));
        float lsz = half_to_float(uint16_t(g.scale_z_qw_f16 & 0xFFFFu));
        float qw  = half_to_float(uint16_t(g.scale_z_qw_f16 >> 16));
        float qx  = half_to_float(uint16_t(g.quat_xy_f16 & 0xFFFFu));
        float qy  = half_to_float(uint16_t(g.quat_xy_f16 >> 16));
        float qz  = half_to_float(uint16_t(g.quat_z_shlabel & 0xFFFFu));
        if (oid < 64u && !mat4_is_identity(obj_mats[oid])) {
            mul_mat4_pt(obj_mats[oid], px, py, pz);
            float mw, mx, my, mz, msx, msy, msz;
            extract_rot_quat_scale(obj_mats[oid], mw, mx, my, mz, msx, msy, msz);
            mul_quat_wxyz(mw, mx, my, mz, qw, qx, qy, qz, qw, qx, qy, qz);
            lsx += std::log(msx); lsy += std::log(msy); lsz += std::log(msz);
        }
        const bool in_grade = apply_grade && grade_opt &&
            (grade_selection_only ? ((st & FLAG_SELECTED) != 0u) : (oid < 64u && obj_grade_mask[oid] != 0u));
        if (in_grade) apply_color_grade_cpu(r, gr, b, a, *grade_opt, true);
        if (qw < 0.0f) { qw = -qw; qx = -qx; qy = -qy; qz = -qz; }

        write_i24(pos_dst + size_t(out_i) * 9u + 0u, px, pos_mul);
        write_i24(pos_dst + size_t(out_i) * 9u + 3u, py, pos_mul);
        write_i24(pos_dst + size_t(out_i) * 9u + 6u, pz, pos_mul);
        alpha_dst[out_i] = clamp_u8(a);
        constexpr float kCS = 0.15f;
        col_dst[out_i*3+0] = clamp_u8(((r - 0.5f) / kShC0) * kCS + 0.5f);
        col_dst[out_i*3+1] = clamp_u8(((gr - 0.5f) / kShC0) * kCS + 0.5f);
        col_dst[out_i*3+2] = clamp_u8(((b - 0.5f) / kShC0) * kCS + 0.5f);
        sc_dst[out_i*3+0] = uint8_t(std::clamp(std::lround((lsx + 10.0f) * 16.0f), 0L, 255L));
        sc_dst[out_i*3+1] = uint8_t(std::clamp(std::lround((lsy + 10.0f) * 16.0f), 0L, 255L));
        sc_dst[out_i*3+2] = uint8_t(std::clamp(std::lround((lsz + 10.0f) * 16.0f), 0L, 255L));
        rot_dst[out_i*3+0] = uint8_t(std::clamp(std::lround((qx + 1.0f) * 127.5f), 0L, 255L));
        rot_dst[out_i*3+1] = uint8_t(std::clamp(std::lround((qy + 1.0f) * 127.5f), 0L, 255L));
        rot_dst[out_i*3+2] = uint8_t(std::clamp(std::lround((qz + 1.0f) * 127.5f), 0L, 255L));

        if (sh_dim > 0) {
            uint8_t *sd = sh_dst + size_t(out_i) * sh_dim * 3u;
            std::memset(sd, 128, sh_dim * 3u);
            if (!is_extra && asset.sh_mode != SH_MODE_NONE) {
                for (uint32_t c = 0; c < sh_dim; ++c) {
                    float sr = 0, sg = 0, sb = 0;
                    if (asset.sh_mode == SH_MODE_SOG_PALETTE) {
                        uint32_t lbl = g.quat_z_shlabel >> 16u;
                        uint32_t bw = lbl * asset.sh_palette_stride_words;
                        auto gh = [&](uint32_t hi) { uint32_t w = asset.sh_words[bw + (hi>>1)]; return half_to_float(uint16_t((hi&1)?(w>>16):(w&0xFFFFu))); };
                        sr = gh(c*3); sg = gh(c*3+1); sb = gh(c*3+2);
                    } else {
                        const int8_t *qsh = reinterpret_cast<const int8_t *>(&asset.sh_words[size_t(src_idx) * 12u]);
                        float s = asset.ply_sh_scale / 127.0f;
                        sr = qsh[c*3]*s; sg = qsh[c*3+1]*s; sb = qsh[c*3+2]*s;
                    }
                    if (in_grade) apply_color_grade_sh_cpu(sr, sg, sb, *grade_opt);
                    sd[c*3+0] = uint8_t(std::clamp(std::lround(sr * 128.0f + 128.0f), 0L, 255L));
                    sd[c*3+1] = uint8_t(std::clamp(std::lround(sg * 128.0f + 128.0f), 0L, 255L));
                    sd[c*3+2] = uint8_t(std::clamp(std::lround(sb * 128.0f + 128.0f), 0L, 255L));
                }
            }
        }
    };

    for (uint32_t k = 0; k < keep_ids.size(); ++k) {
        uint32_t idx = keep_ids[k];
        uint32_t st = state_obj[idx];
        uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
        encode_one(k, asset.geom[idx], idx, false, oid, st);
    }
    for (uint32_t k = 0; k < keep_extra_ids.size(); ++k) {
        uint32_t ek = keep_extra_ids[k];
        uint32_t st = (ek < extra_state_obj.size()) ? extra_state_obj[ek] : 0u;
        uint32_t oid = std::min<uint32_t>((st >> 8u) & 0xFFFFu, 63u);
        encode_one(uint32_t(keep_ids.size()) + k, extra_splats[ek], 0, true, oid, st);
    }

    PackedByteArray gz = raw.compress(FileAccess::COMPRESSION_GZIP);
    std::string tmp_path = out_utf8_path + ".splat_tmp";
    FILE *fout = fopen_utf8(tmp_path, "wb");
    if (!fout) { out_error = "WRITABLE_CHECK_FAILED: Cannot write " + tmp_path; return false; }
    bool ok = (std::fwrite(gz.ptr(), 1, size_t(gz.size()), fout) == size_t(gz.size())) && (std::fflush(fout) == 0);
    std::fclose(fout);
    if (!ok || !rename_utf8_replace(tmp_path, out_utf8_path)) {
        remove_utf8(tmp_path);
        out_error = "Failed to save SPZ atomically";
        return false;
    }
    out_written_count = total;
    return true;
}

} // namespace splat
