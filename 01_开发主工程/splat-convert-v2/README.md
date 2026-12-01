# Splat Convert Studio V2.0

**Godot 4.6 (`4.6.2-stable`) + C++20 `RenderingDevice` GDExtension 3D Gaussian Splatting (3DGS) Cleaning Editor**

> **创作者归属保证**：你用本软件编辑、压缩或封装导出的任何 `.ply` / `.sog` / `.exe` / `.apk` 成品，其版权与商业分发权 **100% 归你所有**，本软件不主张任何权利，无需开源你的业务资产。

---

## Architecture Highlights

- **Single-Process Unified Kernel**: One Godot 4.6 process and one C++20 `RenderingDevice` GDExtension (`libsplat_core`) powering `[Workstation]`, `[3D Cleaning Editor (EDIT_PROFILE)]`, and `[3D Presentation (STAGE_PROFILE)]` with a **single shared Gaussian geometry VRAM allocation** (zero duplication when switching workspaces).
- **Platform-Adapted `CompositorEffect` (`PRE_TRANSPARENT`)**: Reads Godot's resolved Reverse-Z opaque depth buffer for pixel-exact 3DGS ↔ Mesh occlusion (opaque props in front/behind, transparent glass rendered cleanly after Gaussians, skybox behind Gaussians).
- **Compact Quantized VRAM (`32 B/pt` Base Geometry + Quantized SH3)**:
  - `SplatBaseGeom` (`32 B/pt`): FP32 pos, RGBA8 DC, FP16 log-scale & unit quaternion, and SOG 16-bit `shN` palette label packed into `quat_z_shlabel` (**6.0 MB total SH3 palette VRAM** even on a 34.87M-point `.sog` scene!).
  - Zero-copy `4 B/pt` `StateObjBuf` (`flags | obj_id << 8`) with stable `sourceIndex` across culling, sorting, object splits, and Undo/Redo.
- **SuperSplat 4 Interactive Edit Optimizations + Mobile-Safe GPU Sort**:
  - Full live SH0–3 preview (default SH3), `Stochastic Alpha = Auto` (zero-sort hardware Reverse-Z OIT during camera drag), true unblurred `Min Splat Size = 2.0 px` sub-pixel culling (never hides giant floaters), and `Radial` distance sort.
  - Range-normalized **16-bit logarithmic depth key** (`~0.045 mm` step at `0.3 m`) + **32-bit exact float golden sort** toggle, driven by a portable subgroup-agnostic **Reduce-then-Scan Radix Sort** (fixed 256 workgroup, 8 KB shared memory, zero forward-progress spinlocks, ≤ 7 SSBOs).
- **Emergency Safe Mode (`SAFE_PROFILE`)**: True hardware `VK_PRIMITIVE_TOPOLOGY_POINT_LIST` + Reverse-Z Z-Buffer + `SH0` only, freezing advanced/AI/color/measure tools while preserving Browse / Box Select / Delete / Undo / Save.
- **Native C++ ONNX Runtime DirectML**: Built-in GPU acceleration for **SAM 2.1 Tiny** (`M`) and **LaMa** (`J` L2) without requiring a 1.5 GB CUDA runtime, with automatic VRAM release on tool exit.
- **100% V1.9 3D Editor Feature Parity (`+Y-up`)**:
  - 6 basic selection tools (`1–6`), 5 filter tools (`Y/O/K/F/M` + Connected Body), analytical RPN CSG volumes (`Box / Ellipsoid / +Y Cylinder` with cyan Gaussian scope tint + zero-shear face handles), Plane Inpaint (`J` L0/L1/L2), Camera Raw Color Grading (`C`, 5-zone model-only histogram, 8-band HSL, Point Color, 11 built-in `16³` 3D LUTs, `Shift+\` Split Compare, `\` Raw Hold, graded export baking), Alignment (`A/U/L` + OpenCV flip), Smart Measure & 2.5D Pile Volume (`T / Shift+T` with `Backspace` anti-delete protection), Auto-Grouped Collapsible History (`>= 3` steps), full `v1–v4` recipe compatibility & M0.4 safety guards, lossless streaming `.ply` & native `.spz` export, and 7-language live i18n.

---

## Verified Real GPU Benchmarks (RTX 4080 Laptop GPU, 1520×900, Vulkan Forward+)

| Scene | Points (SH) | Mode | Avg Frame | FPS | P95 | Visible Drawn | Gaussian VRAM | Time to First Edit |
| :--- | ---: | :--- | ---: | ---: | ---: | ---: | ---: | ---: |
| `展览馆-converted.sog` | 14,619,036 (SH3) | `SH3_Static_16bitLog` | 15.68 ms | 63.8 | 19.28 ms | 5,627,950 | 1.39 GB | 2.64 s |
| `展览馆-converted.sog` | 14,619,036 (SH3) | `SH3_Drag_Stochastic` | 11.25 ms | 88.9 | 12.39 ms | 5,627,950 | 1.39 GB | — |
| `展览馆-converted.sog` | 14,619,036 (SH3) | `SAFE_Centers_POINT_LIST` | 3.18 ms | 314.6 | 3.47 ms | 14,619,036 | 1.39 GB | — |
| `妖娆塞上.sog` | 34,873,964 (SH3) | `SH0_Static_16bitLog` | 6.66 ms | 150.2 | 7.25 ms | 1,776,704 | 2.07 GB | 7.54 s |
| `妖娆塞上.sog` | 34,873,964 (SH3) | `SH0_Drag_Stochastic` | 5.56 ms | 179.9 | 5.76 ms | 1,776,709 | 2.07 GB | — |
| `妖娆塞上.sog` | 34,873,964 (SH3) | `SH3_Static_16bitLog` | 6.38 ms | 156.7 | 6.81 ms | 1,524,092 | 2.07 GB | — |
| `妖娆塞上.sog` | 34,873,964 (SH3) | `SH3_Drag_Stochastic` | 5.93 ms | 168.7 | 6.55 ms | 1,744,665 | 2.07 GB | — |
| `妖娆塞上.sog` | 34,873,964 (SH3) | `SH3_Static_32bitGolden` | 7.29 ms | 137.1 | 15.23 ms | 1,524,092 | 2.07 GB | — |
| `妖娆塞上.sog` | 34,873,964 (SH3) | `SAFE_Centers_POINT_LIST` | 21.43 ms | 46.7 | 22.68 ms | 34,873,964 | 2.07 GB | — |

*(Default edit setting `Min Splat Size = 2.0 px`, `geom = 1,064.3 MB`, `sh = 6.0 MB`, `state = 133.0 MB`, `sort = 899.5 MB` on `妖娆塞上.sog`.)*

---

## Quick Start

```powershell
# 1. Build Vulkan 1.1 SPIR-V shaders & C++20 GDExtension (~2s incremental build)
pwsh -File .\scripts\build_gdext.ps1 -Target template_debug

# 2. Launch Splat Convert Studio V2.0 (optionally pre-loading a .ply/.sog/.spz asset)
pwsh -File .\scripts\launch_editor.ps1
pwsh -File .\scripts\launch_editor.ps1 -Asset "..\..\04_测试素材\真实场景\初音未来.sog"

# 3. Run full automated verification (38 M0 Core + 40 Editor E2E = 78 checks)
pwsh -File .\scripts\run_tests.ps1
# Add -Bench to also run the full 14.6M / 34.87M real GPU benchmark suite:
pwsh -File .\scripts\run_tests.ps1 -Bench
```

## License

Licensed under the **Apache License 2.0** — see [LICENSE](./LICENSE), [NOTICE](./NOTICE), and [THIRD_PARTY_LICENSES.md](./THIRD_PARTY_LICENSES.md).
