# Third-Party Licenses — Splat Convert Desktop V2.0

This project is licensed under the **Apache License, Version 2.0** (see `LICENSE` and `NOTICE`).
All bundled and referenced third-party components use permissive open-source licenses (MIT / Apache-2.0 / ISC / BSD) compatible with Apache 2.0. Zero GPLv3/AGPLv3 or Non-Commercial (NC) code is included.

| Component | Upstream URL | License | Usage in V2.0 |
| --- | --- | :---: | --- |
| **Godot Engine 4.6** | https://github.com/godotengine/godot | MIT | Core native desktop/mobile engine, RenderingDevice, UI & Jolt Physics |
| **godot-cpp** | https://github.com/godotengine/godot-cpp | MIT | Official C++ GDExtension bindings |
| **Niantic SPZ** | https://github.com/nianticlabs/spz | MIT | Native C++ `.spz` compression/decompression codec |
| **ONNX Runtime (DirectML)** | https://github.com/microsoft/onnxruntime | MIT | Native C++ local AI inference (SAM 2.1 Tiny & LaMa) |
| **godot-gaussian-splatting (GDGS)** | https://github.com/ReconWorldLab/godot-gaussian-splatting | MIT | Reference for Godot `CompositorEffect` Reverse-Z depth occlusion & SOG v2 decoder |
| **PocketSplat** | https://github.com/Artemarius/pocketsplat | MIT | Direct port (with Godot 4.6 UBO & guard adaptation) of Reduce-then-Scan GPU radix sort (`radix_upsweep`, `radix_spine`, `radix_downsweep` Mask & Ballot variants), 256-splat conservative chunk cull (`splat_chunk_cull.comp`), oriented-ellipse circumscribed single-triangle primitive (`kDrawMode=3`) and compact 32B projected cache, Copyright (c) 2026 Artem Shamsuarov |
| **PlayCanvas Engine / SuperSplat / splat-transform** | https://github.com/playcanvas/supersplat | MIT | Direct port (adapted to Godot 4.6 Vulkan Reverse-Z) of GPU visible-only ID bitset scatter (`splat_vis_scatter.comp` ← `projected-splat-visibility-shader.ts`), 12-stop logarithmic Overdraw Heatmap ramp & legend (`composite_to_scene.comp` / `overdraw_legend.gd` ← `overdraw-legend.ts`), shared-memory GPU histogram (`splat_histogram.comp` ← `calc-histogram.ts`), footprint-aware 2D selection, and 16×16 conservative temporal Hi-Z depth reduction & occlusion cull (`splat_depth_reduce.comp` / `splat_preprocess.comp` ← `projected-splat-depth-reduce-shader.ts` & `projected-splat-projector-shader.ts`); plus SOG v2 & SH quantization reference, Copyright (c) PlayCanvas Ltd |
| **NVIDIA vk_gaussian_splatting** | https://github.com/nvpro-samples/vk_gaussian_splatting | Apache-2.0 | Architectural reference for generic GPU frustum culling, compaction, and Indirect Draw (no Vulkan 1.4/RT/DLSS/Slang extensions used) |
| **Lucide Icons** | https://github.com/lucide-icons/lucide | ISC | Editor toolbar SVG icons |
| **SAM 2.1 Tiny (ONNX weights)** | https://github.com/facebookresearch/sam2 | Apache-2.0 | Local 2D/3D semantic segmentation model weights |
| **LaMa Inpainting (ONNX weights)** | https://github.com/advimman/lama | Apache-2.0 | Optional local L2 plane inpainting model weights |
