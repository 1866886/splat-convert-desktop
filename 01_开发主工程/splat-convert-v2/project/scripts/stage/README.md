# `scripts/stage/` — 场景编排页（`STAGE_PROFILE`）专属模块目录

> **架构红线（详见根目录 `AGENTS.md` 第 0 节）**：
> - 本目录专门承载 M2「场景编排页」的全部动态交互编排模块（天空盒与实时光照、SH 探针与分区 ReflectionProbe、Jolt 碰撞体代理、`.glb` 角色与道具混排、相机运镜路径与漫游模式、3D 热点与 Portal、`project_bundle/scene.json` 读写与独立 EXE/APK 封装桥接）。
> - **单向只读继承**：所有编排模块共享 `SplatEditSession` / `SplatRDEngine` 单份高斯显存，严禁在编排页内改写「资产编辑页」的静态点云几何或静态调色。
> - **禁止向 `editor_3d.gd` 继续堆叠编排业务逻辑**；`editor_3d.gd` 仅保留公共视口底座与顶层路由。
