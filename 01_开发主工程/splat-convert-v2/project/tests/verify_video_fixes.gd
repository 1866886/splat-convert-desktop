extends Control

## Targeted Regression Verification for ALL 3 Issues Captured in User's Screen-Recording Videos:
## 1. Miku ultra-closeup inside AABB while dragging (zero stochastic noise, zero back-hair bleed-through!)
## 2. Exhibition Hall (14.62M) interior closeup while dragging (zero AABB d_min sort collapse, zero edge popping!)
## 3. Yaorao Saishang (34.87M) loaded through real MainApp + TelemetryMonitor watchdog (MUST NOT trip Safe Mode!)

const MAIN_APP_SCENE := preload("res://scenes/main_app.tscn")
const OUT_DIR := "E:/高斯编辑器（重要）/01_开发主工程/splat-convert-v2/tests/_video_fix_verify"
const MIKU := "E:/高斯编辑器（重要）/04_测试素材/真实场景/初音未来.sog"
const HALL := "E:/高斯编辑器（重要）/04_测试素材/真实场景/展览馆-converted.sog"
const YAORAO := "E:/高斯编辑器（重要）/04_测试素材/真实场景/妖娆塞上.sog"

var _app: Control
var _ed: SplatEditor3D
var _ok: int = 0
var _fail: int = 0

func _check(cond: bool, msg: String) -> void:
	if cond:
		_ok += 1
		print("  [PASS] " + msg)
	else:
		_fail += 1
		printerr("  [FAIL] " + msg)

func _wait_frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame

func _shot(name_s: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img != null and not img.is_empty():
		img.save_png(OUT_DIR + "/" + name_s + ".png")

func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(OUT_DIR)
	_app = MAIN_APP_SCENE.instantiate()
	add_child(_app)
	call_deferred("_run")

func _run() -> void:
	print("=== Verifying Fixes for User Video Issues ===")
	await _wait_frames(4)
	_ed = _app._editor_3d

	# 1. Miku face straight-on ultra-closeup INSIDE AABB while dragging! (Matches Video 1 00:14)
	_ed.open_asset_path(MIKU)
	await _wait_frames(5)
	var bm := _ed.session.get_bounds()
	var cm: Vector3 = bm["center"]
	var spm: float = float(bm["span"])
	_ed._cam_ctrl.cancel_animation()
	_ed._cam_ctrl.target = cm + Vector3(0.0, spm * 0.16, 0.0)
	_ed._cam_ctrl.distance = spm * 0.48
	_ed._cam_ctrl.yaw = 0.65
	_ed._cam_ctrl.pitch = 0.22
	_ed._cam_ctrl._apply_orbit_transform()
	_ed.rd_engine.set_camera_dragging(true)
	await _wait_frames(8)
	var st1 := _ed.rd_engine.get_render_stats()
	_check(not bool(st1.get("used_stochastic", true)), "Miku drag renders full sorted alpha (NO noisy 1-sample stochastic)")
	_check(not _ed.is_safe_mode, "Miku did NOT trip Safe Mode")
	await _shot("fix_01_miku_closeup_drag")

	# 2. Exhibition Hall (14.62M) camera RIGHT INSIDE the building while dragging! (Matches Video 2 00:10-00:23)
	_ed.open_asset_path(HALL)
	await _wait_frames(6)
	var bh := _ed.session.get_bounds()
	var ch: Vector3 = bh["center"]
	var sph: float = float(bh["span"])
	_ed._cam_ctrl.cancel_animation()
	_ed._cam_ctrl.target = ch + Vector3(sph * 0.08, 0.0, sph * 0.05)
	_ed._cam_ctrl.distance = sph * 0.16
	_ed._cam_ctrl.yaw = 1.1
	_ed._cam_ctrl.pitch = 0.08
	_ed._cam_ctrl._apply_orbit_transform()
	_ed.rd_engine.set_camera_dragging(true)
	await _wait_frames(8)
	_check(not _ed.is_safe_mode and not bool(_ed.rd_engine.get_render_stats().get("used_stochastic", true)), "Exhibition Hall interior drag clean & sorted (NO Safe Mode, NO stochastic)")
	await _shot("fix_02_hall_interior_drag")

	# 3. Yaorao Saishang (34.87M) loaded via real open_asset_path() with active Watchdog!
	var ld3 := _ed.open_asset_path(YAORAO)
	_check(bool(ld3.get("ok", false)) and int(ld3.get("point_count", 0)) == 34873964, "Loaded 妖娆塞上.sog (34,873,964 pts, SH3) via MainApp")
	await _wait_frames(18)
	var st3 := _ed.rd_engine.get_render_stats()
	_check(not _ed.is_safe_mode and not bool(st3.get("used_safe_points", true)), "妖娆塞上 opened directly in FULL SH3 Splat mode (did NOT trip Safe Mode!)")
	_check(int(st3.get("sh_degree", 0)) == 3 and int(st3.get("visible_points", 0)) > 500000, "妖娆塞上 rendering SH3 cleanly (vis=%d)" % int(st3.get("visible_points", 0)))
	await _shot("fix_03_yaorao_35m_full_sh3_editor")

	print("=== VIDEO FIX VERIFY: %d PASSED, %d FAILED ===" % [_ok, _fail])
	get_tree().quit(0 if _fail == 0 else 1)
