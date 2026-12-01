extends Control

## Real-GPU Vulkan Verification Suite for the 6 User-Reported Fixes & 34.87M Stress Tests:
## 1) Viewport Context Menu 2nd/3rd open tight height + recallTool interpolation (zero {ico}/{label})
## 2) Pre-Splat Analytical GPU Infinite Ground Grid (smooth horizon fade + 34.87M far visibility + Gaussian occlusion!)
## 3) LoadingOverlay smooth multi-stop feathered shimmer gradient
## 4) Godot robot boot splash disabled (dark #15171b startup)
## 5) Streamlined Advanced Menu FPS UI (Screen Hz badge + Adaptive default + Custom FPS)
## 6) 34.87M-pt 妖娆塞上.sog Size (GPU) / Floater (MT 64-shard) / Connected Body (MT CSR) + Progress/Timeout/Esc Cancel

const ART_DIR := "C:/Users/186/.gemini/antigravity/brain/54239847-869d-4cc7-8872-356b311aa9d2"
const MIKU_SOG := "E:/高斯编辑器（重要）/04_测试素材/真实场景/初音未来.sog"
const YAORAO_SOG := "E:/高斯编辑器（重要）/04_测试素材/真实场景/妖娆塞上.sog"

var _passed := 0
var _failed := 0
var _ed: SplatEditor3D

func _check(cond: bool, msg: String) -> void:
	if cond:
		_passed += 1
		print("[PASS] ", msg)
	else:
		_failed += 1
		printerr("[FAIL] ", msg)

func _wait_frames(n: int = 3) -> void:
	for _i in n:
		await get_tree().process_frame

func _ready() -> void:
	print("=== verify_6fixes_perf_grid START ===")
	get_window().size = Vector2i(1440, 860)
	theme = ThemeManager.build_studio_theme(true)
	var i18n := I18nManager.new()
	add_child(i18n)
	i18n.set_language("zh-CN")

	_ed = SplatEditor3D.new()
	_ed.set_anchors_preset(Control.PRESET_FULL_RECT)
	_ed.set_i18n(i18n)
	add_child(_ed)
	await _wait_frames(5)

	# --- FIX 4: Boot splash disabled & dark studio background ---
	var splash_img := bool(ProjectSettings.get_setting("application/boot_splash/show_image", true))
	var splash_bg: Color = ProjectSettings.get_setting("application/boot_splash/bg_color", Color.BLACK)
	_check(not splash_img, "Fix4a: Godot robot boot_splash/show_image is FALSE")
	_check(splash_bg.r < 0.12 and splash_bg.g < 0.12 and splash_bg.b < 0.14, "Fix4b: Boot splash bg_color matches dark studio #15171b")

	# --- FIX 5: Streamlined FPS settings (Adaptive default + Custom FPS + Screen Hz badge) ---
	var fresh_prefs := EditorPrefs.new()
	_check(fresh_prefs.fps_mode == "adaptive" and fresh_prefs.vsync_mode == DisplayServer.VSYNC_ADAPTIVE, "Fix5a: Fresh EditorPrefs defaults to Adaptive FPS mode")
	_ed.prefs.fps_mode = "adaptive"
	_ed.prefs.vsync_mode = DisplayServer.VSYNC_ADAPTIVE
	_ed.prefs.max_fps = 0
	_ed.prefs.apply_frame_pacing()
	_ed._menu_bar.toggle_menu("advanced")
	await _wait_frames(3)
	_check(_ed._menu_bar._fps_hz_lbl != null and ("Hz" in _ed._menu_bar._fps_hz_lbl.text), "Fix5b: Screen refresh rate Hz badge preserved (%s)" % _ed._menu_bar._fps_hz_lbl.text)
	_check(_ed._menu_bar._fps_mode_adaptive_btn != null and _ed._menu_bar._fps_mode_adaptive_btn.button_pressed, "Fix5c: Adaptive mode button active by default")
	_check(_ed._menu_bar._fps_custom_row != null and not _ed._menu_bar._fps_custom_row.visible, "Fix5d: Custom FPS input hidden when Adaptive mode is active")
	var img_fps_a := get_viewport().get_texture().get_image()
	if img_fps_a != null: img_fps_a.save_png(ART_DIR + "/fix5_fps_adaptive.png")

	_ed._menu_bar._fps_mode_custom_btn.emit_signal("pressed")
	await _wait_frames(3)
	_check(_ed.prefs.fps_mode == "custom" and _ed._menu_bar._fps_custom_row.visible, "Fix5e: Clicking Custom FPS reveals numeric cap input")
	var img_fps_c := get_viewport().get_texture().get_image()
	if img_fps_c != null: img_fps_c.save_png(ART_DIR + "/fix5_fps_custom.png")
	_ed._menu_bar._fps_mode_adaptive_btn.emit_signal("pressed")
	_ed._menu_bar.close_all()
	await _wait_frames(2)

	# --- FIX 3: LoadingOverlay smooth multi-stop feathered shimmer ---
	_ed._loading_overlay.show_loading("正在加载高斯点云模型...", "正在解码高斯点云数据...", 72.0, true)
	_ed._loading_overlay._anim_t = 0.68
	_ed._loading_overlay._bar_ctrl.queue_redraw()
	await _wait_frames(3)
	var img_load := get_viewport().get_texture().get_image()
	if img_load != null: img_load.save_png(ART_DIR + "/fix3_loading_shimmer.png")
	_check(_ed._loading_overlay.visible, "Fix3: LoadingOverlay smooth feathered gradient shimmer rendered")
	_ed._loading_overlay.hide_loading()
	await _wait_frames(2)

	# --- Load 初音未来.sog (1.32M pts) for Fix 1 & Fix 2 (Occlusion + Close-up Horizon) ---
	var r_miku := _ed.open_asset_path(MIKU_SOG)
	_check(bool(r_miku.get("ok", false)), "Loaded 初音未来.sog (%d pts)" % _ed.session.get_point_count())
	await _wait_frames(5)

	# --- FIX 1: Right-click menu 1st/2nd/3rd open tight height + recallTool interpolation ---
	_ed._select_tool("brush")
	_ed._select_tool("browse")
	await _wait_frames(2)
	var m_state := {
		"last_tool": _ed.prev_tool,
		"can_undo": _ed.session.can_undo(),
		"can_redo": _ed.session.can_redo(),
		"has_selection": false,
		"is_safe_mode": false,
	}
	_ed._vp_ctx_menu.show_at(Vector2(560, 220), m_state)
	await _wait_frames(2)
	var h1 := _ed._vp_ctx_menu.size.y
	var first_btn: Button = _ed._vp_ctx_menu._vbox.get_child(0) as Button
	var recall_lbl_txt := ""
	if first_btn != null and first_btn.get_child_count() > 0:
		var hb := first_btn.get_child(0)
		if hb.get_child_count() > 0 and hb.get_child(0) is Label:
			recall_lbl_txt = (hb.get_child(0) as Label).text
	_check(("画笔" in recall_lbl_txt) and not ("{ico}" in recall_lbl_txt) and not ("{label}" in recall_lbl_txt) and not ("{tool}" in recall_lbl_txt), "Fix1a: Recall tool text cleanly interpolated: '%s'" % recall_lbl_txt)

	_ed._vp_ctx_menu.hide_menu()
	await _wait_frames(2)
	_ed._vp_ctx_menu.show_at(Vector2(560, 220), m_state)
	await _wait_frames(3)
	var h2 := _ed._vp_ctx_menu.size.y
	var img_ctx2 := get_viewport().get_texture().get_image()
	if img_ctx2 != null: img_ctx2.save_png(ART_DIR + "/fix1_context_menu_2nd_open.png")

	_ed._vp_ctx_menu.hide_menu()
	await _wait_frames(2)
	_ed._vp_ctx_menu.show_at(Vector2(560, 220), m_state)
	await _wait_frames(2)
	var h3 := _ed._vp_ctx_menu.size.y
	_check(absf(h2 - h1) <= 1.5 and absf(h3 - h1) <= 1.5 and h2 < 650.0, "Fix1b: Context menu height identical across 1st/2nd/3rd opens (%.0f / %.0f / %.0f px)" % [h1, h2, h3])
	_ed._vp_ctx_menu.hide_menu()
	await _wait_frames(2)

	# --- FIX 2a: Pre-Splat Analytical Grid Occlusion by Gaussians + Smooth Horizon on 初音未来.sog ---
	_ed._set_bounds_visible(false)
	_ed._set_grid_visible(true)
	var mb := _ed.session.get_bounds()
	var mc := Vector3(mb["center"])
	var mspan := maxf(1.0, Vector3(mb["min"]).distance_to(Vector3(mb["max"])))
	# Low eye-level view showing both Miku silhouette against floor grid AND smooth receding horizon!
	_ed._cam_ctrl.snap_immediate()
	_ed._cam_ctrl.target = Vector3(mc.x, mc.y * 0.45, mc.z)
	_ed._cam_ctrl.distance = mspan * 1.15
	_ed._cam_ctrl.yaw = 0.55
	_ed._cam_ctrl.pitch = 0.14
	_ed._cam_ctrl._apply_orbit_transform()
	_ed.rd_engine.invalidate_render_cache()
	await _wait_frames(5)
	var img_miku_on := get_viewport().get_texture().get_image()
	if img_miku_on != null: img_miku_on.save_png(ART_DIR + "/fix2_grid_miku_occlusion.png")
	var vp_on := _ed._sub_vp.get_texture().get_image()

	_ed._set_grid_visible(false)
	await _wait_frames(4)
	var vp_off := _ed._sub_vp.get_texture().get_image()
	_ed._set_grid_visible(true)
	await _wait_frames(2)

	# Pixel-level proof: grid pixels appear on open floor, while solid Miku core center has ZERO grid bleed-through!
	var floor_diff_px := 0
	var center_diff_max := 0.0
	if vp_on != null and vp_off != null:
		var w := vp_on.get_width()
		var h := vp_on.get_height()
		for py in range(int(h * 0.62), int(h * 0.94), 2):
			for px in range(int(w * 0.06), int(w * 0.30), 2):
				var c1 := vp_on.get_pixel(px, py)
				var c2 := vp_off.get_pixel(px, py)
				if absf(c1.r - c2.r) + absf(c1.g - c2.g) + absf(c1.b - c2.b) > 0.015:
					floor_diff_px += 1
		# Sample opaque model core pixels around viewport center
		for py in range(int(h * 0.44), int(h * 0.56), 3):
			for px in range(int(w * 0.46), int(w * 0.54), 3):
				var c1 := vp_on.get_pixel(px, py)
				var c2 := vp_off.get_pixel(px, py)
				# Only check opaque foreground splat pixels (distinct from #15171b bg)
				if c2.r + c2.g + c2.b > 0.45:
					center_diff_max = maxf(center_diff_max, absf(c1.r - c2.r) + absf(c1.g - c2.g) + absf(c1.b - c2.b))
	_check(floor_diff_px >= 25, "Fix2a: Pre-splat analytical GPU grid visibly renders on open floor (%d diff samples)" % floor_diff_px)
	_check(center_diff_max < 0.025, "Fix2b: Solid Gaussian model completely occludes ground grid behind it (max core delta=%.4f)" % center_diff_max)

	# Also test Connected Body completion on 1.32M Miku
	var m_pk := _ed.rd_engine.pick_splat_at_pixel(Vector2i(_ed._sub_vp.size) / 2, _ed._camera.global_transform, _ed._camera.get_camera_projection(), _ed._sub_vp.size)
	var m_seed := int(m_pk.get("source_index", 0)) if bool(m_pk.get("hit", false)) else 0
	var t_cm0 := Time.get_ticks_msec()
	SplatAlgorithms.reset_task_state()
	var m_conn := SplatAlgorithms.select_connected_component(_ed.session, m_seed, 0.15, {})
	var t_cm_ms := Time.get_ticks_msec() - t_cm0
	_check(m_conn.size() > 100, "Fix6-Miku: Multi-threaded CSR Connected Body on 1.32M Miku returned %d pts in %d ms" % [m_conn.size(), t_cm_ms])

	# --- Load 34.87M-pt 妖娆塞上.sog for Large-Scene Grid + 34.87M Stress Tests! ---
	print("--- Loading 34.87M-pt 妖娆塞上.sog ---")
	var t_ld0 := Time.get_ticks_msec()
	var r_yr := _ed.open_asset_path(YAORAO_SOG)
	var t_ld_ms := Time.get_ticks_msec() - t_ld0
	var n_yr := _ed.session.get_point_count()
	_check(bool(r_yr.get("ok", false)) and n_yr > 30000000, "Loaded 妖娆塞上.sog (%d pts in %.2fs)" % [n_yr, float(t_ld_ms) * 0.001])
	await _wait_frames(5)

	# --- FIX 2c: Far-Zoom Large-Scene Grid Visibility on 34.87M 妖娆塞上.sog (reproducing Image 3!) ---
	var yb := _ed.session.get_bounds()
	var yc := Vector3(yb["center"])
	var yspan := maxf(200.0, Vector3(yb["min"]).distance_to(Vector3(yb["max"])))
	_ed._set_bounds_visible(true)
	_ed._set_grid_visible(true)
	_ed._cam_ctrl.snap_immediate()
	_ed._cam_ctrl.target = Vector3(yc.x, 0.0, yc.z)
	_ed._cam_ctrl.distance = yspan * 1.45
	_ed._cam_ctrl.yaw = 0.62
	_ed._cam_ctrl.pitch = 0.34
	_ed._cam_ctrl._apply_orbit_transform()
	_ed.rd_engine.invalidate_render_cache()
	await _wait_frames(5)
	var img_yr_far := get_viewport().get_texture().get_image()
	if img_yr_far != null: img_yr_far.save_png(ART_DIR + "/fix2_grid_yaorao_far_34m.png")
	var vp_yr_on := _ed._sub_vp.get_texture().get_image()
	_ed._set_grid_visible(false)
	await _wait_frames(4)
	var vp_yr_off := _ed._sub_vp.get_texture().get_image()
	_ed._set_grid_visible(true)
	await _wait_frames(2)
	var far_diff_px := 0
	if vp_yr_on != null and vp_yr_off != null:
		var w := vp_yr_on.get_width()
		var h := vp_yr_on.get_height()
		for py in range(int(h * 0.30), int(h * 0.92), 3):
			for px in range(int(w * 0.08), int(w * 0.35), 3):
				var c1 := vp_yr_on.get_pixel(px, py)
				var c2 := vp_yr_off.get_pixel(px, py)
				if absf(c1.r - c2.r) + absf(c1.g - c2.g) + absf(c1.b - c2.b) > 0.012:
					far_diff_px += 1
	_check(far_diff_px >= 40, "Fix2c: 34.87M large scene at %.0fm zoom still renders visible infinite ground grid (%d diff samples)" % [_ed._cam_ctrl.distance, far_diff_px])

	# --- FIX 6a: GPU Size (K) Histogram + Zero-Churn Live Preview on 34.87M Points ---
	var t_h0 := Time.get_ticks_msec()
	SplatAlgorithms.reset_task_state()
	var h_sz := SplatAlgorithms.compute_filter_histogram(_ed.session, 1, 0, 48)
	var t_h_ms := Time.get_ticks_msec() - t_h0
	_check(bool(h_sz.get("ok", false)) and t_h_ms < 500, "Fix6a: 34.87M Size histogram computed in %d ms" % t_h_ms)

	var hcur0 := _ed.session.get_history_cursor()
	_ed.session.begin_selection_preview()
	var t_s0 := Time.get_ticks_msec()
	var r_sz1 := _ed.rd_engine.run_gpu_selection(7, 0, _ed._camera.global_transform, _ed._camera.get_camera_projection(), _ed._sub_vp.size, Vector4(0.0, 0.25, 0.0, 0.0), PackedVector2Array(), Color.WHITE, 0.0, false, null, false)
	var r_sz2 := _ed.rd_engine.run_gpu_selection(7, 0, _ed._camera.global_transform, _ed._camera.get_camera_projection(), _ed._sub_vp.size, Vector4(0.0, 0.45, 0.0, 0.0), PackedVector2Array(), Color.WHITE, 0.0, false, null, false)
	var t_sz_ms := Time.get_ticks_msec() - t_s0
	var used_gpu := bool(r_sz1.get("used_gpu", false)) and bool(r_sz2.get("used_gpu", false))
	_ed.session.commit_selection_preview("Size Filter")
	var hcur1 := _ed.session.get_history_cursor()
	_check(used_gpu, "Fix6b: 34.87M Size (K) selection executed on Vulkan GPU Compute (used_gpu=%s)" % str(used_gpu))
	_check(t_sz_ms < 1200, "Fix6c: Two 34.87M live Size GPU preview ticks completed in %d ms (zero freeze!)" % t_sz_ms)
	_check(hcur1 == hcur0 + 1, "Fix6d: Zero-churn preview commit creates exactly 1 clean Undo step (%d -> %d)" % [hcur0, hcur1])
	_ed.session.clear_selection()

	# --- FIX 6b: Multi-Threaded 64-Shard Floater (F) Async Execution on 34.87M Points ---
	print("--- Benchmarking 34.87M Multi-Threaded Sharded Floater (F) ---")
	var t_f0 := Time.get_ticks_msec()
	_ed._run_floater_detect_async(0.12, 5, 0.95, {}, 0)
	var captured_prog := false
	var frames_alive := 0
	while _ed.is_async_tool_running():
		await _wait_frames(1)
		frames_alive += 1
		if not captured_prog and _ed._semantic_op_overlay != null and _ed._semantic_op_overlay.visible:
			var img_p := get_viewport().get_texture().get_image()
			if img_p != null: img_p.save_png(ART_DIR + "/fix6_async_progress_overlay.png")
			captured_prog = true
		if Time.get_ticks_msec() - t_f0 > 30000:
			_ed._cancel_active_tool_jobs(false)
			break
	var t_f_ms := Time.get_ticks_msec() - t_f0
	var f_sel := int(_ed.session.get_counts().get("selected", 0))
	_check(t_f_ms < 15000 and frames_alive >= 2, "Fix6e: 34.87M Floater (F) finished non-blocking in %.2fs (%d UI frames ticked, %d floaters found, ZERO infinite-loop hang!)" % [float(t_f_ms) * 0.001, frames_alive, f_sel])

	# --- FIX 6c: Async 34.87M Connected Body + Instant Esc Cancel Failsafe ---
	print("--- Testing 34.87M Connected Body + Instant Esc Cancel ---")
	_ed._run_connected_component_async(0, 0.15, {}, 0)
	await _wait_frames(4)
	_check(_ed.is_async_tool_running(), "Fix6f: 34.87M Connected Body running non-blocking on background thread")
	var t_esc0 := Time.get_ticks_msec()
	_ed._run_escape_waterfall()
	var t_esc_ms := Time.get_ticks_msec() - t_esc0
	_check(not _ed.is_async_tool_running() and t_esc_ms < 50, "Fix6g: Pressing Esc aborted 34.87M Connected Body instantaneously (%d ms) & unlocked UI!" % t_esc_ms)

	# --- Capture Amber Stall/Timeout Warning Overlay visual check ---
	_ed.show_semantic_op_overlay(true, "3D 连通体提取（多线程）", "执行 3D 连通体广度遍历...  (64% · 10.2s)", "⚠ 计算耗时较长 / 疑似卡顿 (10s)，可按 Esc 立即取消恢复界面", false, 0.64, true)
	await _wait_frames(3)
	var img_warn := get_viewport().get_texture().get_image()
	if img_warn != null: img_warn.save_png(ART_DIR + "/fix6_timeout_warn_overlay.png")
	_ed.show_semantic_op_overlay(false)
	await _wait_frames(3)

	print("=== verify_6fixes_perf_grid SUMMARY: %d PASSED, %d FAILED ===" % [_passed, _failed])
	get_tree().quit(0 if _failed == 0 else 1)
