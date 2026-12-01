extends Node3D

## Strict Apples-to-Apples V1.9 (WebView2 & Native Vulkan 1.3 Bypass) vs V2.0 (Godot 4.6 RD) Benchmark
## Resolution: 1520x900, RTX 4080 Laptop GPU, identical scenes: 展览馆-converted.sog (14.62M) & 妖娆塞上.sog (34.87M)
## Tests BOTH min_splat_size=0.0 (100% full points, strict apples-to-apples) AND min_splat_size=2.0 (V2.0 default),
## across SH0 / SH3 / Static / Drag / Safe POINT_LIST + Box Select Latency + RAM/VRAM!

const OUT_JSON := "E:/高斯编辑器（重要）/01_开发主工程/splat-convert-v2/tests/_gpu_verify/v19_vs_v20_bench.json"
const WS_ROOT := "E:/高斯编辑器（重要）"

var _session: SplatEditSession
var _engine: SplatRDEngine
var _cam: Camera3D

func _ready() -> void:
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("#15171b")
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	we.environment = env
	var comp := Compositor.new()
	comp.compositor_effects = [SplatCompositorEffect.new()]
	we.compositor = comp
	add_child(we)

	_cam = Camera3D.new()
	_cam.fov = 55.0
	_cam.near = 0.05
	_cam.far = 2000.0
	_cam.current = true
	add_child(_cam)

	_session = SplatEditSession.new()
	_engine = SplatRDEngine.new()
	_engine.set_session(_session)
	_engine.set_as_active_instance(true)

	call_deferred("_run")

func _wait_frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame

func _frame_scene() -> void:
	var b := _session.get_bounds()
	var c: Vector3 = b["center"]
	var sp: float = maxf(0.5, float(b["span"]))
	var d := sp * 0.72
	_cam.near = clampf(sp * 0.0005, 0.02, 0.25)
	_cam.far = maxf(500.0, sp * 30.0)
	_cam.global_position = c + Vector3(sin(0.4) * d, sp * 0.20, cos(0.4) * d)
	_cam.look_at(c, Vector3.UP)

func _measure(label: String, sh_deg: int, min_sz: float, dragging: bool, safe_mode: bool, frames: int = 36) -> Dictionary:
	_engine.set_render_profile(2 if safe_mode else 0)
	_engine.set_display_mode(1 if safe_mode else 0)
	_engine.set_active_sh_degree(sh_deg)
	_engine.set_min_splat_size(min_sz)
	_engine.set_use_32bit_sort_key(false)
	_engine.set_stochastic_alpha_mode(1)
	_engine.set_camera_dragging(dragging)
	await _wait_frames(6)

	var b := _session.get_bounds()
	var c: Vector3 = b["center"]
	var sp: float = maxf(0.5, float(b["span"]))
	var d := sp * 0.72

	var arr := PackedFloat64Array()
	var t_prev := Time.get_ticks_usec()
	for i in frames:
		if dragging:
			var ang := 0.4 + float(i) * 0.04
			_cam.global_position = c + Vector3(sin(ang) * d, sp * 0.20, cos(ang) * d)
			_cam.look_at(c, Vector3.UP)
		await get_tree().process_frame
		var t_now := Time.get_ticks_usec()
		arr.append(float(t_now - t_prev) / 1000.0)
		t_prev = t_now

	var s := Array(arr)
	s.sort()
	var avg := 0.0
	for v in s: avg += float(v)
	avg /= maxf(1.0, float(s.size()))
	var p50: float = float(s[int(s.size() * 0.50)])
	var p95: float = float(s[mini(s.size() - 1, int(s.size() * 0.95))])
	var p99: float = float(s[mini(s.size() - 1, int(s.size() * 0.99))])
	var st := _engine.get_render_stats()
	var res := {
		"label": label, "sh_degree": sh_deg, "min_splat_size": min_sz,
		"dragging": dragging, "safe_points": safe_mode,
		"avg_ms": snapped(avg, 0.01), "avg_fps": snapped(1000.0 / maxf(0.1, avg), 0.1),
		"p50_ms": snapped(p50, 0.01), "p95_ms": snapped(p95, 0.01), "p99_ms": snapped(p99, 0.01),
		"visible_points": int(st.get("visible_points", 0)),
		"vram_gaussian_mb": snapped(float(st.get("vram_gaussian_total_mb", 0.0)), 0.1),
		"vram_geom_mb": snapped(float(st.get("vram_geom_mb", 0.0)), 0.1),
		"vram_sh_mb": snapped(float(st.get("vram_sh_mb", 0.0)), 0.1),
		"vram_sort_mb": snapped(float(st.get("vram_sort_mb", 0.0)), 0.1),
	}
	print("  %-28s | avg=%6.2fms (%5.1f FPS) | p50=%6.2f p95=%6.2f p99=%6.2f | vis=%9d | GS_VRAM=%6.1f MB" % [
		label, res["avg_ms"], res["avg_fps"], res["p50_ms"], res["p95_ms"], res["p99_ms"], res["visible_points"], res["vram_gaussian_mb"]
	])
	return res

func _run() -> void:
	var out := {"scenes": {}}
	var list := [
		{"key": "hall_14m", "name": "展览馆-converted.sog", "path": WS_ROOT + "/04_测试素材/真实场景/展览馆-converted.sog"},
		{"key": "saishang_35m", "name": "妖娆塞上.sog", "path": WS_ROOT + "/04_测试素材/真实场景/妖娆塞上.sog"},
	]
	for item in list:
		print("\n=== Scene: %s ===" % item["name"])
		var t0 := Time.get_ticks_usec()
		var ld := _session.load_asset(item["path"], 3)
		var decode_ms := float(Time.get_ticks_usec() - t0) / 1000.0
		_frame_scene()
		_engine.set_min_splat_size(2.0)
		_engine.set_active_sh_degree(3)
		_engine.set_camera_dragging(false)
		await _wait_frames(3)
		var first_edit_ms := float(Time.get_ticks_usec() - t0) / 1000.0
		var st0 := _engine.get_render_stats()

		# Box Select latency over 60% viewport center
		var t_sel0 := Time.get_ticks_usec()
		var rsel := _engine.run_gpu_selection(0, 0, _cam.global_transform, _cam.get_camera_projection(), Vector2i(1520, 900), Vector4(300, 180, 1220, 720), PackedVector2Array(), Color.WHITE, 0.0, false, null)
		var box_sel_ms := float(Time.get_ticks_usec() - t_sel0) / 1000.0
		var sel_cnt := int(_session.get_counts().get("selected", 0))
		_session.clear_selection()
		print("  FirstEditable=%.2fs (decode=%.2fs, upload=%.2fs) | BoxSelect=%.1fms (%d pts)" % [
			first_edit_ms / 1000.0, decode_ms / 1000.0, float(st0.get("last_upload_ms", 0.0)) / 1000.0, box_sel_ms, sel_cnt
		])

		var combos := []
		# Default V2.0 SuperSplat Edit (MinSplatSize = 2.0 px)
		combos.append(await _measure("SH0_MinSz2_Static", 0, 2.0, false, false, 36))
		combos.append(await _measure("SH3_MinSz2_Static", 3, 2.0, false, false, 36))
		combos.append(await _measure("SH3_MinSz2_Drag_Stoch", 3, 2.0, true, false, 36))
		# Strict Apples-to-Apples (MinSplatSize = 0.0 px, NO sub-pixel culling!)
		combos.append(await _measure("SH0_MinSz0_FullPts_Static", 0, 0.0, false, false, 24))
		combos.append(await _measure("SH3_MinSz0_FullPts_Static", 3, 0.0, false, false, 24))
		combos.append(await _measure("SH3_MinSz0_FullPts_Drag", 3, 0.0, true, false, 24))
		# Emergency Safe Mode (100% points hardware POINT_LIST)
		combos.append(await _measure("SAFE_POINT_LIST_SH0", 0, 0.0, true, true, 36))

		var mem := OS.get_memory_info()
		out["scenes"][item["key"]] = {
			"file": item["name"],
			"point_count": int(ld.get("point_count", 0)),
			"decode_sec": snapped(decode_ms / 1000.0, 0.001),
			"upload_sec": snapped(float(st0.get("last_upload_ms", 0.0)) / 1000.0, 0.001),
			"first_editable_sec": snapped(first_edit_ms / 1000.0, 0.001),
			"box_select_ms": snapped(box_sel_ms, 0.1),
			"box_selected_count": sel_cnt,
			"combos": combos,
			"godot_static_mem_mb": snapped(float(OS.get_static_memory_usage()) / (1024.0 * 1024.0), 0.1),
		}

	var fa := FileAccess.open(OUT_JSON, FileAccess.WRITE)
	if fa != null:
		fa.store_string(JSON.stringify(out, "  "))
		fa.close()
	print("\n=== Apples-to-Apples V1.9 vs V2.0 Benchmark DONE ===")
	get_tree().quit(0)
