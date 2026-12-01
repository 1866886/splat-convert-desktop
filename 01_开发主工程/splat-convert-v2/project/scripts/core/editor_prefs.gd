class_name EditorPrefs
extends RefCounted

## Persistent user preferences for Splat Convert Studio V2.0 3D Editor.
## Stores VSync mode, FPS cap, Perf HUD visible fields, semantic/inpaint prefs,
## and post-V1.9 rendering kernel switches inside user://splat_editor_prefs_v2.json.

const PREFS_PATH := "user://splat_editor_prefs_v2.json"

const DEFAULT_PERF_FIELDS := {
	"fps": true,
	"frameMs": false,
	"gpuName": false,
	"gpuPct": true,
	"vram": true,
	"vramDetail": false,
	"gpuShared": false,
	"gpuTempPower": false,
	"cpuPct": true,
	"ram": true,
	"commitRam": false,
	"appRam": false,
	"renderMode": false,
	"scenePoints": false,
}

const DEFAULT_TOOLTIP_REGIONS := {
	"topbar": true,
	"tool_rail": true,
	"scene_panel": true,
	"transform_panel": true,
	"color_panel": true,
	"context_bar": true,
	"modals": true,
	"workstation": true,
}

var fps_mode: String = "adaptive" # "adaptive" (default, matches display Hz) | "custom"
var custom_fps: int = 120 # remembered custom FPS cap when switching to "custom" (0=unlimited)
var vsync_mode: int = DisplayServer.VSYNC_ADAPTIVE # 0=Off, 1=Enabled, 2=Adaptive (default), 3=Mailbox
var max_fps: int = 0 # 0 = Unlimited (used in adaptive mode or custom=0), or user-specified FPS cap
var show_bounds: bool = true
var show_grid: bool = true
var theme_dark: bool = true
var max_history_steps: int = 50
var tooltip_delay_sec: float = 0.50
var tooltip_regions: Dictionary = DEFAULT_TOOLTIP_REGIONS.duplicate(true)

# Post-V1.9 rendering kernel controls (all surfaced under Advanced -> Render & Performance Kernel)
var sh_degree: int = 3
var min_splat_size: float = 0.8
var use_32bit_key: bool = true
var radial_sort: bool = true
var sort_backend: int = 0 # 0=Auto, 1=Mask, 2=Ballot
var static_cache: bool = true
var chunk_cull: bool = true
var hiz_cull: bool = false
var stochastic_mode: int = 0 # 0=Off, 1=Auto, 2=Always
var footprint_scale: float = 0.0 # 0.0=center-exact, 1.4832=Rings-matched whole splat

# Tool advanced prefs (V1.9 parity)
var semantic_silent_3d: bool = true
var semantic_views_3d: int = 6
var active_semantic_model: String = "sam21-tiny-fp16"

# Configurable Perf HUD fields
var perf_fields: Dictionary = DEFAULT_PERF_FIELDS.duplicate(true)

# Language (empty until first auto-detect or explicit user choice)
var language: String = ""
var language_user_set: bool = false

func load_from_disk() -> void:
	if not FileAccess.file_exists(PREFS_PATH):
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(PREFS_PATH))
	if not (parsed is Dictionary):
		return
	var d: Dictionary = parsed
	vsync_mode = clampi(int(d.get("vsync_mode", vsync_mode)), 0, 3)
	max_fps = clampi(int(d.get("max_fps", max_fps)), 0, 500)
	var raw_custom := clampi(int(d.get("custom_fps", max_fps if max_fps > 0 else custom_fps)), 0, 500)
	custom_fps = raw_custom
	if d.has("fps_mode"):
		var fm := String(d.get("fps_mode", "adaptive"))
		fps_mode = "custom" if fm == "custom" else "adaptive"
	else:
		# Clean migration from legacy prefs: default to adaptive unless user explicitly set a non-zero FPS cap
		fps_mode = "custom" if max_fps > 0 else "adaptive"
	# Enforce invariant: adaptive mode ALWAYS runs VSYNC_ADAPTIVE + max_fps = 0
	if fps_mode == "adaptive":
		vsync_mode = DisplayServer.VSYNC_ADAPTIVE
		max_fps = 0
		if custom_fps == 0 and not d.has("custom_fps"):
			custom_fps = 120
	show_bounds = bool(d.get("show_bounds", show_bounds))
	show_grid = bool(d.get("show_grid", show_grid))
	theme_dark = bool(d.get("theme_dark", theme_dark))
	max_history_steps = clampi(int(d.get("max_history_steps", max_history_steps)), 10, 500)
	tooltip_delay_sec = clampf(float(d.get("tooltip_delay_sec", tooltip_delay_sec)), 0.15, 2.0)
	var tr = d.get("tooltip_regions", null)
	if tr is Dictionary:
		for k in DEFAULT_TOOLTIP_REGIONS.keys():
			if tr.has(k):
				tooltip_regions[k] = bool(tr[k])
	sh_degree = clampi(int(d.get("sh_degree", sh_degree)), 0, 3)
	min_splat_size = clampf(float(d.get("min_splat_size", min_splat_size)), 0.0, 6.0)
	use_32bit_key = bool(d.get("use_32bit_key", use_32bit_key))
	radial_sort = bool(d.get("radial_sort", radial_sort))
	sort_backend = clampi(int(d.get("sort_backend", sort_backend)), 0, 2)
	static_cache = bool(d.get("static_cache", static_cache))
	chunk_cull = bool(d.get("chunk_cull", chunk_cull))
	hiz_cull = bool(d.get("hiz_cull", hiz_cull))
	stochastic_mode = clampi(int(d.get("stochastic_mode", stochastic_mode)), 0, 2)
	footprint_scale = clampf(float(d.get("footprint_scale", footprint_scale)), 0.0, 3.0)
	semantic_silent_3d = bool(d.get("semantic_silent_3d", semantic_silent_3d))
	var v3 := int(d.get("semantic_views_3d", semantic_views_3d))
	if v3 in [4, 6, 8, 12]:
		semantic_views_3d = v3
	active_semantic_model = String(d.get("active_semantic_model", active_semantic_model))
	language = String(d.get("language", language))
	language_user_set = bool(d.get("language_user_set", not language.is_empty()))
	var pf = d.get("perf_fields", null)
	if pf is Dictionary:
		for k in DEFAULT_PERF_FIELDS.keys():
			if pf.has(k):
				perf_fields[k] = bool(pf[k])

func save_to_disk() -> void:
	var payload := {
		"fps_mode": fps_mode,
		"custom_fps": custom_fps,
		"vsync_mode": vsync_mode,
		"max_fps": max_fps,
		"show_bounds": show_bounds,
		"show_grid": show_grid,
		"theme_dark": theme_dark,
		"max_history_steps": max_history_steps,
		"tooltip_delay_sec": tooltip_delay_sec,
		"tooltip_regions": tooltip_regions,
		"sh_degree": sh_degree,
		"min_splat_size": min_splat_size,
		"use_32bit_key": use_32bit_key,
		"radial_sort": radial_sort,
		"sort_backend": sort_backend,
		"static_cache": static_cache,
		"chunk_cull": chunk_cull,
		"hiz_cull": hiz_cull,
		"stochastic_mode": stochastic_mode,
		"footprint_scale": footprint_scale,
		"semantic_silent_3d": semantic_silent_3d,
		"semantic_views_3d": semantic_views_3d,
		"active_semantic_model": active_semantic_model,
		"perf_fields": perf_fields,
		"language": language,
		"language_user_set": language_user_set,
	}
	var fa := FileAccess.open(PREFS_PATH, FileAccess.WRITE)
	if fa != null:
		fa.store_string(JSON.stringify(payload, "  "))
		fa.close()

func apply_frame_pacing() -> void:
	# Keep adaptive mode invariant strictly synced with DisplayServer VSYNC_ADAPTIVE
	if fps_mode == "adaptive":
		vsync_mode = DisplayServer.VSYNC_ADAPTIVE
		max_fps = 0
	# Apply VSync mode & FPS cap safely (skip DisplayServer VSync when headless/dummy)
	var drv := DisplayServer.get_name()
	if drv != "headless":
		DisplayServer.window_set_vsync_mode(vsync_mode as DisplayServer.VSyncMode)
	Engine.max_fps = max_fps

func get_monitor_refresh_hz() -> int:
	if DisplayServer.get_name() == "headless":
		return 60
	var hz := DisplayServer.screen_get_refresh_rate()
	if hz <= 0.0:
		return 60
	return int(round(hz))

func reset_perf_fields() -> void:
	perf_fields = DEFAULT_PERF_FIELDS.duplicate(true)
	save_to_disk()
