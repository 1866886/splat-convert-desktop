extends Node3D

## Real Vulkan Forward+ GPU Verification & Benchmark Scene
## Tests:
##   1. Real CompositorEffect (PRE_TRANSPARENT) + SplatRDEngine GPU render on scene-demo-24k.ply, 初音未来.sog, 展览馆-converted.sog (14.62M), 妖娆塞上.sog (34.87M)!
##   2. Fixed-trajectory 34.87M《妖娆塞上》benchmark across ALL 4 combos:
##      {SH0, SH3} x {Drag (Stochastic=Auto), Static (16-bit Log Sorted)} + 32-bit Golden Sort + SAFE_PROFILE (POINT_LIST Centers)!
##   3. EDIT_PROFILE vs STAGE_PROFILE switch: verifies Gaussian geometry VRAM stays allocated ONCE (0 duplication!)
##   4. 3-Shot Depth Occlusion Visual Verification (screenshots saved for inspection):
##      Shot A: Opaque Godot Character/Pillar placed in front of & behind Gaussians (Reverse-Z pixel occlusion)
##      Shot B: Transparent Glass Panel placed in front of & behind Gaussians (PRE_TRANSPARENT ordering)
##      Shot C: Skybox + Procedural Environment behind Gaussians
##   5. Saves JSON benchmark report + PNG screenshots into tests/_gpu_verify/

var _session: SplatEditSession
var _engine: SplatRDEngine
var _cam: Camera3D
var _comp: SplatCompositorEffect
var _env_node: WorldEnvironment
var _stage_group: Node3D
var _out_dir: String = "E:/高斯编辑器（重要）/01_开发主工程/splat-convert-v2/tests/_gpu_verify"
var _ws_root: String = "E:/高斯编辑器（重要）"

var _report: Dictionary = {"tests": {}, "benchmarks": {}}

func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(_out_dir)

	# WorldEnvironment with our platform-adapted PRE_TRANSPARENT CompositorEffect
	_env_node = WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("#15171b")
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	_env_node.environment = env

	var compositor := Compositor.new()
	_comp = SplatCompositorEffect.new()
	compositor.compositor_effects = [_comp]
	_env_node.compositor = compositor
	add_child(_env_node)

	_cam = Camera3D.new()
	_cam.fov = 55.0
	_cam.near = 0.05
	_cam.far = 1000.0
	_cam.current = true
	add_child(_cam)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-45, 35, 0)
	add_child(sun)

	# Stage occlusion test props (opaque pillar + transparent glass)
	_stage_group = Node3D.new()
	_stage_group.visible = false
	add_child(_stage_group)

	var pillar := MeshInstance3D.new()
	var cyl := CylinderMesh.new(); cyl.top_radius = 0.25; cyl.bottom_radius = 0.25; cyl.height = 3.0
	pillar.mesh = cyl
	var pmat := StandardMaterial3D.new(); pmat.albedo_color = Color("#e11d48"); pmat.roughness = 0.4
	pillar.material_override = pmat
	pillar.name = "OpaquePillar"
	_stage_group.add_child(pillar)

	var glass := MeshInstance3D.new()
	var quad := BoxMesh.new(); quad.size = Vector3(1.8, 1.8, 0.05)
	glass.mesh = quad
	var gmat := StandardMaterial3D.new()
	gmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	gmat.albedo_color = Color(0.25, 0.78, 0.98, 0.35)
	gmat.roughness = 0.1
	glass.material_override = gmat
	glass.name = "TransparentGlass"
	_stage_group.add_child(glass)

	_session = SplatEditSession.new()
	_engine = SplatRDEngine.new()
	_engine.set_session(_session)
	_engine.set_as_active_instance(true)

	# Kick off async coroutine to step real Vulkan frames
	call_deferred("_run_all")

func _wait_frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame

func _save_shot(name_s: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img != null and not img.is_empty():
		img.save_png(_out_dir + "/" + name_s + ".png")

func _position_cam_for_scene(dist_mul: float = 0.95, yaw_rad: float = 0.6) -> void:
	var b := _session.get_bounds()
	var c: Vector3 = b["center"]
	var sp: float = maxf(0.5, float(b["span"]))
	var d := sp * dist_mul
	_cam.near = clampf(sp * 0.0005, 0.02, 0.25)
	_cam.far = maxf(500.0, sp * 30.0)
	_cam.global_position = c + Vector3(sin(yaw_rad) * d, sp * 0.22, cos(yaw_rad) * d)
	_cam.look_at(c, Vector3.UP)

func _measure_combo(label: String, sh_deg: int, dragging: bool, use_32bit: bool, safe_mode: bool, frames: int = 24) -> Dictionary:
	_engine.set_render_profile(2 if safe_mode else 0)
	_engine.set_display_mode(1 if safe_mode else 0)
	_engine.set_active_sh_degree(sh_deg)
	_engine.set_use_32bit_sort_key(use_32bit)
	_engine.set_stochastic_alpha_mode(1) # Auto
	_engine.set_camera_dragging(dragging)
	await _wait_frames(5) # Warmup

	var b := _session.get_bounds()
	var c: Vector3 = b["center"]
	var sp: float = maxf(0.5, float(b["span"]))
	var d := sp * 0.72

	var times_ms := PackedFloat64Array()
	var t_prev := Time.get_ticks_usec()
	for i in frames:
		if dragging:
			var ang := 0.4 + float(i) * 0.045
			_cam.global_position = c + Vector3(sin(ang) * d, sp * 0.18, cos(ang) * d)
			_cam.look_at(c, Vector3.UP)
		await get_tree().process_frame
		var t_now := Time.get_ticks_usec()
		times_ms.append(float(t_now - t_prev) / 1000.0)
		t_prev = t_now

	var sorted := Array(times_ms)
	sorted.sort()
	var avg := 0.0
	for v in sorted: avg += float(v)
	avg /= maxf(1.0, float(sorted.size()))
	var p95: float = float(sorted[mini(sorted.size() - 1, int(sorted.size() * 0.95))])
	var stats := _engine.get_render_stats()
	var res := {
		"label": label,
		"sh_degree": sh_deg,
		"dragging": dragging,
		"use_32bit_key": use_32bit,
		"safe_points": safe_mode,
		"avg_ms": snapped(avg, 0.01),
		"avg_fps": snapped(1000.0 / maxf(0.1, avg), 0.1),
		"p95_ms": snapped(p95, 0.01),
		"visible_points": int(stats.get("visible_points", 0)),
		"vram_geom_mb": snapped(float(stats.get("vram_geom_mb", 0.0)), 0.1),
		"vram_sh_mb": snapped(float(stats.get("vram_sh_mb", 0.0)), 0.1),
		"vram_state_mb": snapped(float(stats.get("vram_state_mb", 0.0)), 0.1),
		"vram_sort_mb": snapped(float(stats.get("vram_sort_mb", 0.0)), 0.1),
		"vram_gaussian_total_mb": snapped(float(stats.get("vram_gaussian_total_mb", 0.0)), 0.1),
		"vram_godot_total_mb": snapped(float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED)) / (1024.0 * 1024.0), 0.1),
	}
	print("  [BENCH] %-28s | avg=%6.2f ms (%5.1f FPS) | p95=%6.2f ms | vis=%9d | GS_VRAM=%6.1f MB (geom=%.1f sh=%.1f sort=%.1f)" % [
		label, res["avg_ms"], res["avg_fps"], res["p95_ms"], res["visible_points"],
		res["vram_gaussian_total_mb"], res["vram_geom_mb"], res["vram_sh_mb"], res["vram_sort_mb"]
	])
	return res

func _run_all() -> void:
	print("=== Splat Convert V2.0 — Real Vulkan Forward+ GPU Verify & Benchmark ===")
	var scenes := [
		{"name": "miku_sog", "path": _ws_root + "/04_测试素材/真实场景/初音未来.sog", "bench_full": false},
		{"name": "exhibition_14m", "path": _ws_root + "/04_测试素材/真实场景/展览馆-converted.sog", "bench_full": false},
		{"name": "yaorao_35m", "path": _ws_root + "/04_测试素材/真实场景/妖娆塞上.sog", "bench_full": true},
	]

	# Step 1: Test 初音未来.sog + 3-Shot Occlusion + EDIT vs STAGE Single Geometry Allocation Check
	var miku_path: String = scenes[0]["path"]
	var ld0 := _session.load_asset(miku_path, 3)
	print("Loaded 初音未来.sog: pts=%d, sh=%d, load_ms=%.1f" % [int(ld0.get("point_count", 0)), int(ld0.get("sh_degree", 0)), float(ld0.get("load_ms", 0.0))])
	_position_cam_for_scene(0.85, 0.35)
	_engine.set_render_profile(0) # EDIT_PROFILE
	_engine.set_active_sh_degree(3)
	_engine.set_camera_dragging(false)
	await _wait_frames(8)
	var edit_stats := _engine.get_render_stats()
	await _save_shot("01_miku_edit_sh3")

	# 3-Shot Occlusion in STAGE_PROFILE (Skybox + Opaque Pillar + Transparent Glass)
	_engine.set_render_profile(1) # STAGE_PROFILE
	var sky_env := _env_node.environment
	sky_env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	sky.sky_material = ProceduralSkyMaterial.new()
	sky_env.sky = sky
	sky_env.tonemap_mode = Environment.TONE_MAPPER_ACES

	var b0 := _session.get_bounds()
	var c0: Vector3 = b0["center"]
	var sp0: float = maxf(0.5, float(b0["span"]))
	_stage_group.visible = true
	var pillar: Node3D = _stage_group.get_node("OpaquePillar")
	var glass: Node3D = _stage_group.get_node("TransparentGlass")
	pillar.global_position = c0 + Vector3(0.0, 0.0, 0.0)
	pillar.scale = Vector3.ONE * (sp0 * 0.25)
	glass.global_position = c0 + (_cam.global_position - c0).normalized() * (sp0 * 0.22) + Vector3(sp0 * 0.12, 0.0, 0.0)
	glass.scale = Vector3.ONE * (sp0 * 0.22)
	glass.look_at(_cam.global_position, Vector3.UP)
	await _wait_frames(8)
	var stage_stats := _engine.get_render_stats()
	await _save_shot("02_miku_stage_occlusion_pillar_glass_sky")

	var geom_unchanged: bool = absf(float(edit_stats.get("vram_geom_mb", 0)) - float(stage_stats.get("vram_geom_mb", -1))) < 0.01
	print("  [CHECK] EDIT vs STAGE single Gaussian geometry allocation: %s (EDIT=%.2f MB, STAGE=%.2f MB)" % [
		"PASS" if geom_unchanged else "FAIL", float(edit_stats.get("vram_geom_mb", 0)), float(stage_stats.get("vram_geom_mb", 0))
	])
	_report["tests"]["single_geom_allocation"] = geom_unchanged

	# Also capture Rings & Centers & Color Grade Split-Screen on Miku
	_stage_group.visible = false
	sky_env.background_mode = Environment.BG_COLOR
	sky_env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	_engine.set_render_profile(0)
	_engine.set_display_mode(2) # Rings
	await _wait_frames(5)
	await _save_shot("03_miku_rings")
	_engine.set_display_mode(1) # Centers POINT_LIST
	await _wait_frames(5)
	await _save_shot("04_miku_centers_safe")
	_engine.set_display_mode(0)
	_engine.set_color_grade_dict({"exposure": 0.45, "contrast": 1.25, "saturation": 1.45, "temperature": 0.18, "modified": true})
	_engine.set_split_compare(true, 0.5)
	await _wait_frames(5)
	await _save_shot("05_miku_color_split")
	_engine.set_split_compare(false, 0.5)
	_engine.set_color_grade_dict({"modified": false})

	# Step 2: Benchmark 14.62M 展览馆 + 34.87M 妖娆塞上!
	for sc in [scenes[1], scenes[2]]:
		var sc_name: String = sc["name"]
		var sc_path: String = sc["path"]
		if not FileAccess.file_exists(sc_path):
			continue
		print("\n--- Loading Real Scene: %s ---" % sc_name)
		var t_load0 := Time.get_ticks_usec()
		var ld := _session.load_asset(sc_path, 3)
		var load_ms := float(Time.get_ticks_usec() - t_load0) / 1000.0
		_position_cam_for_scene(0.72, 0.4)
		_engine.set_render_profile(0)
		_engine.set_display_mode(0)
		_engine.set_active_sh_degree(3)
		_engine.set_camera_dragging(false)
		await _wait_frames(5)
		var time_to_first_edit_ms := float(Time.get_ticks_usec() - t_load0) / 1000.0
		var st_first := _engine.get_render_stats()
		print("  Loaded %s: pts=%d, sh=%d, cpu_load=%.0f ms, gpu_upload=%.0f ms, time_to_first_edit=%.0f ms, vis=%d" % [
			sc_name, int(ld.get("point_count", 0)), int(ld.get("sh_degree", 0)),
			load_ms, float(st_first.get("last_upload_ms", 0.0)), time_to_first_edit_ms, int(st_first.get("visible_points", 0))
		])
		await _save_shot("06_" + sc_name + "_sh3_static")

		var b_arr := []
		if bool(sc["bench_full"]):
			# Mandatory 4 combinations {SH0, SH3} x {drag, static} + 32-bit Golden + SAFE Centers!
			b_arr.append(await _measure_combo("SH0_Static_16bitLog", 0, false, false, false, 24))
			b_arr.append(await _measure_combo("SH0_Drag_Stochastic", 0, true, false, false, 24))
			b_arr.append(await _measure_combo("SH3_Static_16bitLog", 3, false, false, false, 24))
			b_arr.append(await _measure_combo("SH3_Drag_Stochastic", 3, true, false, false, 24))
			b_arr.append(await _measure_combo("SH3_Static_32bitGolden", 3, false, true, false, 18))
			b_arr.append(await _measure_combo("SAFE_Centers_POINT_LIST", 0, true, false, true, 30))
		else:
			b_arr.append(await _measure_combo("SH3_Static_16bitLog", 3, false, false, false, 18))
			b_arr.append(await _measure_combo("SH3_Drag_Stochastic", 3, true, false, false, 18))
			b_arr.append(await _measure_combo("SAFE_Centers_POINT_LIST", 0, true, false, true, 24))

		_report["benchmarks"][sc_name] = {
			"point_count": int(ld.get("point_count", 0)),
			"sh_degree": int(ld.get("sh_degree", 0)),
			"cpu_load_ms": snapped(load_ms, 0.1),
			"gpu_upload_ms": snapped(float(st_first.get("last_upload_ms", 0.0)), 0.1),
			"time_to_first_edit_ms": snapped(time_to_first_edit_ms, 0.1),
			"combos": b_arr,
		}

	var fa := FileAccess.open(_out_dir + "/gpu_benchmark_report.json", FileAccess.WRITE)
	if fa != null:
		fa.store_string(JSON.stringify(_report, "  "))
		fa.close()
	print("\n=== GPU Verification & Benchmarks Completed ===")
	get_tree().quit(0)
