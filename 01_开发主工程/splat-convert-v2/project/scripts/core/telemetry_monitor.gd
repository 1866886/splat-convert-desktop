class_name TelemetryMonitor
extends Node

## 0.5s Hardware & 3DGS Render Telemetry + HangWatchdog (auto Safe Mode recovery)
## + Configurable V1.9 Perf HUD formatter (FPS, Frame ms, GPU Name, VRAM, System RAM, App RAM, Render Mode, Scene Points).

signal telemetry_updated(snapshot: Dictionary)
signal hang_detected(stall_ms: float)

var rd_engine: SplatRDEngine
var session: SplatEditSession
var watchdog_enabled: bool = true
var stall_threshold_ms: float = 5000.0
var required_consecutive_stalls: int = 3

var _accum: float = 0.0
var _last_tick_ms: int = 0
var _suspended_depth: int = 0
var _grace_until_ms: int = 0
var _consecutive_stalls: int = 0
var _ema_frame_ms: float = 16.6
var _fps_history: PackedFloat32Array = PackedFloat32Array()
var _gpu_name_short: String = ""
var last_snapshot: Dictionary = {}

func _ready() -> void:
	_last_tick_ms = Time.get_ticks_msec()
	_grace_until_ms = _last_tick_ms + 5000
	var raw_gpu := RenderingServer.get_video_adapter_name()
	_gpu_name_short = raw_gpu.replace("NVIDIA GeForce ", "").replace("AMD Radeon ", "").strip_edges()

func suspend_watchdog(suspended: bool) -> void:
	if suspended:
		_suspended_depth += 1
	else:
		_suspended_depth = maxi(0, _suspended_depth - 1)
		_last_tick_ms = Time.get_ticks_msec()
		_consecutive_stalls = 0

func notify_asset_loaded(grace_ms: int = 5000) -> void:
	_last_tick_ms = Time.get_ticks_msec()
	_grace_until_ms = _last_tick_ms + grace_ms
	_consecutive_stalls = 0
	_ema_frame_ms = 16.6

func _process(delta: float) -> void:
	var now_ms := Time.get_ticks_msec()
	var frame_gap := float(now_ms - _last_tick_ms)
	_last_tick_ms = now_ms

	if delta > 0.0 and delta < 1.0:
		_ema_frame_ms = lerpf(_ema_frame_ms, delta * 1000.0, 0.15)

	# Only trip Emergency Safe Mode on genuine SUSTAINED render hangs (3 consecutive >5s frames)
	if watchdog_enabled and _suspended_depth == 0 and now_ms > _grace_until_ms and DisplayServer.window_is_focused() and session != null and session.has_asset():
		if frame_gap >= stall_threshold_ms:
			_consecutive_stalls += 1
			if _consecutive_stalls >= required_consecutive_stalls:
				_consecutive_stalls = 0
				hang_detected.emit(frame_gap)
		else:
			_consecutive_stalls = 0
	else:
		_consecutive_stalls = 0

	_accum += delta
	if _accum < 0.5:
		return
	_accum = 0.0

	var eng_fps := float(Engine.get_frames_per_second())
	var ema_fps := 1000.0 / maxf(0.1, _ema_frame_ms)
	var fps := ema_fps if (now_ms <= _grace_until_ms or (eng_fps < 2.0 and ema_fps > 5.0)) else eng_fps
	_fps_history.append(fps)
	if _fps_history.size() > 60:
		_fps_history.remove_at(0)

	var rstats := rd_engine.get_render_stats() if rd_engine != null else {}
	var sys := SplatRDEngine.query_system_telemetry() if ClassDB.class_exists("SplatRDEngine") else {}
	var counts := session.get_counts() if session != null else {}
	var mem_static_mb := float(OS.get_static_memory_usage()) / (1024.0 * 1024.0)
	var vram_godot_mb := float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED)) / (1024.0 * 1024.0)

	var mem_info := OS.get_memory_info()
	var ram_total_gb := float(sys.get("ram_total_gb", 0.0))
	var ram_used_gb := float(sys.get("ram_used_gb", 0.0))
	if ram_total_gb <= 0.05:
		ram_total_gb = float(mem_info.get("physical", 0)) / 1073741824.0
		var ram_free_gb := float(mem_info.get("free", 0)) / 1073741824.0
		ram_used_gb = clampf(ram_total_gb - ram_free_gb, 0.0, ram_total_gb)

	var sys_gpu_name := String(sys.get("gpu_name", ""))
	var gpu_short := sys_gpu_name.replace("NVIDIA GeForce ", "").replace("AMD Radeon ", "").strip_edges() if not sys_gpu_name.is_empty() else _gpu_name_short

	last_snapshot = {
		"fps": fps,
		"fps_history": _fps_history,
		"frame_ms": _ema_frame_ms,
		"upload_ms": float(rstats.get("last_upload_ms", 0.0)),
		"gpu_name": gpu_short,
		"gpu_pct": float(sys.get("gpu_pct", -1.0)),
		"vram_used_gb": float(sys.get("vram_used_gb", -1.0)),
		"vram_total_gb": float(sys.get("vram_total_gb", -1.0)),
		"gpu_shared_gb": float(sys.get("gpu_shared_gb", -1.0)),
		"gpu_temp_c": float(sys.get("gpu_temp_c", -1.0)),
		"gpu_power_w": float(sys.get("gpu_power_w", -1.0)),
		"vram_gaussian_mb": float(rstats.get("vram_gaussian_total_mb", 0.0)),
		"vram_geom_mb": float(rstats.get("vram_geom_mb", 0.0)),
		"vram_sh_mb": float(rstats.get("vram_sh_mb", 0.0)),
		"vram_sort_mb": float(rstats.get("vram_sort_mb", 0.0)),
		"vram_godot_mb": vram_godot_mb,
		"cpu_pct": float(sys.get("cpu_pct", -1.0)),
		"ram_used_gb": ram_used_gb,
		"ram_total_gb": ram_total_gb,
		"commit_avail_gb": float(sys.get("commit_avail_gb", 0.0)),
		"ram_mb": mem_static_mb,
		"total_points": int(counts.get("total", 0)),
		"active_points": int(counts.get("active", 0)),
		"visible_points": int(rstats.get("visible_points", 0)),
		"selected_points": int(counts.get("selected", 0)),
		"deleted_points": int(counts.get("deleted", 0)),
		"sh_degree": int(rstats.get("sh_degree", 0)),
		"display_mode": int(rd_engine.get_display_mode()) if rd_engine != null else 0,
		"profile": int(rstats.get("profile", 0)),
		"used_stochastic": bool(rstats.get("used_stochastic", false)),
		"used_safe_points": bool(rstats.get("used_safe_points", false)),
		"use_32bit_key": bool(rstats.get("use_32bit_key", true)),
		"static_cache_hit": int(rstats.get("static_cache_level", 0)),
		"hiz_enabled": bool(rd_engine.get_hiz_occlusion_enabled()) if rd_engine != null else false,
	}
	telemetry_updated.emit(last_snapshot)

static func format_perf_hud(snap: Dictionary, fields: Dictionary, i18n: I18nManager = null) -> String:
	if snap.is_empty():
		return ""
	var parts := PackedStringArray()

	# 1. FPS & Frame Time
	var r_segs := PackedStringArray()
	if bool(fields.get("fps", true)):
		r_segs.append("%d FPS" % int(round(float(snap.get("fps", 0.0)))))
	if bool(fields.get("frameMs", false)):
		r_segs.append("%.1f ms" % float(snap.get("frame_ms", 0.0)))
	if not r_segs.is_empty():
		parts.append(" · ".join(r_segs))

	# 2. GPU Utilization / VRAM (Windows GB = 1024^3) / Shared / Temp & Power
	var g_segs := PackedStringArray()
	if bool(fields.get("gpuName", false)):
		var gn := String(snap.get("gpu_name", ""))
		if not gn.is_empty():
			g_segs.append(gn)
	var gpu_pct := float(snap.get("gpu_pct", -1.0))
	if bool(fields.get("gpuPct", true)) and gpu_pct >= 0.0:
		g_segs.append("GPU %d%%" % int(round(gpu_pct)))
	if bool(fields.get("vram", true)):
		var vu := float(snap.get("vram_used_gb", -1.0))
		var vt := float(snap.get("vram_total_gb", -1.0))
		if vu >= 0.0 and vt > 0.1:
			g_segs.append("VRAM %.1f/%.1f GB" % [vu, vt])
		else:
			var gs_mb := float(snap.get("vram_gaussian_mb", 0.0))
			if gs_mb >= 1024.0:
				g_segs.append("VRAM %.2f GB" % (gs_mb / 1024.0))
			else:
				g_segs.append("VRAM %.0f MB" % gs_mb)
	if bool(fields.get("vramDetail", false)):
		g_segs.append("G:%.0f/SH:%.0f/S:%.0f MB" % [
			float(snap.get("vram_geom_mb", 0.0)),
			float(snap.get("vram_sh_mb", 0.0)),
			float(snap.get("vram_sort_mb", 0.0)),
		])
	if bool(fields.get("gpuShared", false)) and float(snap.get("gpu_shared_gb", -1.0)) >= 0.0:
		g_segs.append("Shared %.1f GB" % float(snap.get("gpu_shared_gb", 0.0)))
	if bool(fields.get("gpuTempPower", false)):
		var tc := float(snap.get("gpu_temp_c", -1.0))
		var pw := float(snap.get("gpu_power_w", -1.0))
		if tc >= 0.0 and pw >= 0.0:
			g_segs.append("%d°C %.0fW" % [int(round(tc)), pw])
		elif tc >= 0.0:
			g_segs.append("%d°C" % int(round(tc)))
	if not g_segs.is_empty():
		parts.append(" ".join(g_segs))

	# 3. CPU & RAM / Commit / App RAM (Windows GB)
	var c_segs := PackedStringArray()
	var cpu_pct := float(snap.get("cpu_pct", -1.0))
	if bool(fields.get("cpuPct", true)) and cpu_pct >= 0.0:
		c_segs.append("CPU %d%%" % int(round(cpu_pct)))
	if bool(fields.get("ram", true)) and float(snap.get("ram_total_gb", 0.0)) > 0.1:
		c_segs.append("RAM %.1f/%.1f GB" % [float(snap.get("ram_used_gb", 0.0)), float(snap.get("ram_total_gb", 0.0))])
	if bool(fields.get("commitRam", false)) and float(snap.get("commit_avail_gb", 0.0)) > 0.05:
		c_segs.append("Commit %.1f GB" % float(snap.get("commit_avail_gb", 0.0)))
	if bool(fields.get("appRam", false)):
		c_segs.append("App %.2f GB" % (float(snap.get("ram_mb", 0.0)) / 1024.0))
	if not c_segs.is_empty():
		parts.append(" ".join(c_segs))

	# 4. Render Kernel Mode (SH / Sort / Hi-Z)
	if bool(fields.get("renderMode", false)):
		var mtag := "SAFE" if bool(snap.get("used_safe_points", false)) else ("OIT" if bool(snap.get("used_stochastic", false)) else ("32b" if bool(snap.get("use_32bit_key", true)) else "16b"))
		var extra := "+HiZ" if bool(snap.get("hiz_enabled", false)) else ""
		parts.append("SH%d %s%s" % [int(snap.get("sh_degree", 3)), mtag, extra])

	# 5. Scene Points & Display Mode
	if bool(fields.get("scenePoints", false)):
		var vis := int(snap.get("visible_points", 0))
		var pstr := "%.2fM" % (float(vis) / 1e6) if vis >= 1000000 else ("%.1fK" % (float(vis) / 1e3) if vis >= 1000 else str(vis))
		var mode_keys := ["editor.toolbar.splatMode", "editor.toolbar.centerMode", "editor.toolbar.ringsMode", "editor.adv.overdraw"]
		var mode_defs := ["泼溅", "中心", "环", "过绘制"]
		var dm := clampi(int(snap.get("display_mode", 0)), 0, 3)
		var m_lbl: String = i18n.t(String(mode_keys[dm]), {}, String(mode_defs[dm])) if i18n != null else String(mode_defs[dm])
		parts.append("%s %s" % [m_lbl, pstr])

	return "  |  ".join(parts)
