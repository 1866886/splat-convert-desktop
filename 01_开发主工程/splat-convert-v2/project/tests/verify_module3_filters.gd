extends Control

const MIKU_SOG := "E:/高斯编辑器（重要）/04_测试素材/真实场景/初音未来.sog"
const SHOT_DIR := "C:/Users/186/.gemini/antigravity/brain/54239847-869d-4cc7-8872-356b311aa9d2"

var _app: Control
var _ed: SplatEditor3D
var _passed: int = 0
var _failed: int = 0

func _check(cond: bool, label: String, detail: String = "") -> void:
	if cond:
		_passed += 1
		print("  [PASS] ", label, (" — " + detail) if not detail.is_empty() else "")
	else:
		_failed += 1
		push_error("  [FAIL] " + label + ((" — " + detail) if not detail.is_empty() else ""))

func _ready() -> void:
	var main_sc := load("res://scenes/main_app.tscn") as PackedScene
	_app = main_sc.instantiate()
	add_child(_app)
	call_deferred("_run_all")

func _wait_frames(n: int = 4) -> void:
	for i in n:
		await get_tree().process_frame

func _save_shot(filename: String) -> void:
	await _wait_frames(5)
	var img := get_viewport().get_texture().get_image()
	if img != null and not img.is_empty():
		img.save_png(SHOT_DIR + "/" + filename)

func _run_all() -> void:
	print("=== Module 3 Verification: Advanced Filters (Y / O / K / F / Connected Body) ===")
	await _wait_frames(6)
	_ed = _app._editor_3d
	_check(_ed != null, "Editor3D initialized")
	if _ed == null:
		get_tree().quit(1)
		return

	var load_res: Dictionary = _ed.open_asset_path(MIKU_SOG)
	_check(bool(load_res.get("ok", false)), "Opened Miku SOG")
	await _wait_frames(8)
	var b: Dictionary = _ed.session.get_bounds()
	var xf0: Transform3D = _ed.session.get_object_transform(0)
	var wmin := xf0 * Vector3(b["min"])
	var wmax := xf0 * Vector3(b["max"])
	_ed._cam_ctrl.focus_bounds(wmin.min(wmax), wmin.max(wmax), false, true)
	_ed.rd_engine.invalidate_render_cache()
	await _wait_frames(8)
	var total := _ed.session.get_point_count()
	_check(total > 1000000, "Loaded 1.32M Miku SOG", "points=%d" % total)

	var vp_sz: Vector2 = _ed._sub_vp.size
	var center := vp_sz * 0.5

	# ------------------------------------------------------------------
	# 1. Eyedropper (Y): RGB + HSL + Live Tolerance Single-Undo + Swatch Pill
	# ------------------------------------------------------------------
	_ed._on_shortcut_action("select_tool", "eyedropper")
	await _wait_frames(4)
	_check(_ed.active_tool == "eyedropper", "Switched to Eyedropper (Y)")

	# Find a valid hit pixel near viewport center
	var hit_pos := center
	var pick := _ed.rd_engine.pick_splat_at_pixel(Vector2i(hit_pos), _ed._camera.global_transform, _ed._camera.get_camera_projection(), _ed._sub_vp.size)
	if not bool(pick.get("hit", false)):
		for oy in [-80, -40, 40, 80, -120, 120]:
			for ox in [-80, -40, 0, 40, 80]:
				var cand := center + Vector2(ox, oy)
				var pk := _ed.rd_engine.pick_splat_at_pixel(Vector2i(cand), _ed._camera.global_transform, _ed._camera.get_camera_projection(), _ed._sub_vp.size)
				if bool(pk.get("hit", false)):
					hit_pos = cand
					pick = pk
					break
			if bool(pick.get("hit", false)):
				break
	_check(bool(pick.get("hit", false)), "Picked target splat for Eyedropper", "src_idx=%s" % str(pick.get("source_index", -1)))

	# Trigger hover swatch pill
	_ed._hover_pick_last_ms = 0
	var mm := InputEventMouseMotion.new()
	mm.position = hit_pos
	_ed._overlay.mouse_inside = true
	_ed._overlay.mouse_pos = hit_pos
	_ed._on_viewport_gui_input(mm)
	await _wait_frames(2)
	_check(_ed._overlay.has_cursor_hint_swatch, "Eyedropper hover swatch pill active", _ed._overlay.cursor_hint_text)

	# Click to sample & select (RGB tol=0.14)
	var hist_before := _ed.session.get_history_cursor()
	_ed._execute_click_pick_tool(hit_pos)
	await _wait_frames(3)
	var sel_rgb_14 := int(_ed.session.get_counts().get("selected", 0))
	var hist_after_pick := _ed.session.get_history_cursor()
	_check(sel_rgb_14 > 0, "Eyedropper RGB(14%) selected splats", "sel=%d" % sel_rgb_14)
	await _save_shot("m3_eyedropper_swatch.png")

	# Live tolerance slider drag -> 30% (must expand selection AND keep 1 single undo step!)
	_ed._context_bar.eyedropper_tol = 0.30
	_ed._context_bar.eyedropper_tol_changed.emit(0.30)
	await _wait_frames(2)
	var sel_rgb_30 := int(_ed.session.get_counts().get("selected", 0))
	var hist_after_drag := _ed.session.get_history_cursor()
	_check(sel_rgb_30 >= sel_rgb_14 and sel_rgb_30 > 0, "Live tolerance 14%->30% expanded selection", "%d -> %d" % [sel_rgb_14, sel_rgb_30])
	_check(hist_after_drag == hist_after_pick, "Live tolerance drag coalesced into 1 Undo step", "before=%d pick=%d after=%d" % [hist_before, hist_after_pick, hist_after_drag])

	# Live space toggle RGB -> HSL perceptual mode
	_ed._context_bar.eyedropper_hsv = true
	_ed._context_bar.eyedropper_space_changed.emit(true)
	await _wait_frames(2)
	var sel_hsl_30 := int(_ed.session.get_counts().get("selected", 0))
	_check(sel_hsl_30 > 0 and sel_hsl_30 != sel_rgb_30, "HSL perceptual mode distinct from RGB mode", "rgb=%d hsl=%d" % [sel_rgb_30, sel_hsl_30])
	_check(_ed.session.get_history_cursor() == hist_after_pick, "Live RGB->HSL toggle kept 1 Undo step")

	# Verify GPU vs CPU fallback parity on HSL mode
	_ed.rd_engine.set_gpu_selection_enabled(false)
	_ed._apply_eyedropper_selection(0, true)
	var sel_hsl_cpu := int(_ed.session.get_counts().get("selected", 0))
	_ed.rd_engine.set_gpu_selection_enabled(true)
	_check(abs(sel_hsl_cpu - sel_hsl_30) <= 5, "Eyedropper HSL GPU-vs-CPU parity", "gpu=%d cpu=%d" % [sel_hsl_30, sel_hsl_cpu])

	# ------------------------------------------------------------------
	# 2. Opacity Filter (O) + Interactive Histogram + Min/Max Swap
	# ------------------------------------------------------------------
	_ed._on_shortcut_action("select_tool", "opacity")
	await _wait_frames(4)
	var op_hist := SplatAlgorithms.compute_filter_histogram(_ed.session, 0, 0, 48)
	_check(bool(op_hist.get("ok", false)) and (op_hist.get("bins") as PackedFloat32Array).size() == 48, "Opacity 48-bin histogram computed", "sampled=%d" % int(op_hist.get("sampled", 0)))
	_ed._context_bar.opacity_min = 0.0
	_ed._context_bar.opacity_max = 0.25
	_ed._context_bar.opacity_filter_apply.emit(0.0, 0.25)
	await _wait_frames(3)
	var sel_op_fwd := int(_ed.session.get_counts().get("selected", 0))
	_ed._context_bar.opacity_filter_apply.emit(0.25, 0.0)
	await _wait_frames(2)
	var sel_op_rev := int(_ed.session.get_counts().get("selected", 0))
	_check(sel_op_fwd > 0 and sel_op_fwd == sel_op_rev, "Opacity filter [0..0.25] & reversed [0.25..0] exact parity", "fwd=%d rev=%d" % [sel_op_fwd, sel_op_rev])
	await _save_shot("m3_opacity_histogram.png")

	# ------------------------------------------------------------------
	# 3. Size Filter (K) + World-Space Scale Multiplier + Histogram
	# ------------------------------------------------------------------
	_ed._on_shortcut_action("select_tool", "size")
	await _wait_frames(4)
	var sz_hist := SplatAlgorithms.compute_filter_histogram(_ed.session, 1, 0, 48)
	_check(bool(sz_hist.get("ok", false)) and (sz_hist.get("bins") as PackedFloat32Array).size() == 48, "Size 48-bin histogram computed", "p95=%.4f rmax=%.4f" % [float(sz_hist.get("p95", 0.0)), float(sz_hist.get("range_max", 0.0))])
	var p95 := float(sz_hist.get("p95", 0.1))
	_ed._context_bar.size_min = p95
	_ed._context_bar.size_max = 50.0
	_ed._context_bar.size_filter_apply.emit(p95, 50.0, 0)
	await _wait_frames(2)
	var sel_sz_1x := int(_ed.session.get_counts().get("selected", 0))

	# Scale object 0 by 2.5x -> world-space size increases -> MORE splats should exceed p95!
	var orig_xf := _ed.session.get_object_transform(0)
	var scaled_xf := Transform3D(orig_xf.basis.scaled(Vector3(2.5, 2.5, 2.5)), orig_xf.origin)
	_ed.session.set_object_transform(0, scaled_xf, false)
	_ed._context_bar.size_filter_apply.emit(p95, 50.0, 0)
	await _wait_frames(2)
	var sel_sz_25x := int(_ed.session.get_counts().get("selected", 0))
	_ed.session.set_object_transform(0, orig_xf, false)
	_check(sel_sz_25x > sel_sz_1x, "Size filter respects world-space object scale multiplier", "1x=%d 2.5x=%d" % [sel_sz_1x, sel_sz_25x])
	await _save_shot("m3_size_histogram.png")

	# ------------------------------------------------------------------
	# 4. Floater Detector (F): Fast Flat Hash + World Transform Invariance
	# ------------------------------------------------------------------
	_ed._on_shortcut_action("select_tool", "floater")
	await _wait_frames(4)
	var t0 := Time.get_ticks_msec()
	var flt_a := SplatAlgorithms.detect_floaters(_ed.session, 0.12, 5, 0.95)
	var dt_flt := Time.get_ticks_msec() - t0
	_check(flt_a.size() > 0 and dt_flt < 2000, "Floater detector fast on 1.32M cloud", "found=%d in %dms" % [flt_a.size(), dt_flt])

	# Translate object by an integer multiple of voxel_size (0.12 * 10 = 1.2m) -> exact same floater count!
	var trans_xf := Transform3D(orig_xf.basis, orig_xf.origin + Vector3(1.2, -2.4, 3.6))
	_ed.session.set_object_transform(0, trans_xf, false)
	var flt_b := SplatAlgorithms.detect_floaters(_ed.session, 0.12, 5, 0.95)
	_ed.session.set_object_transform(0, orig_xf, false)
	_check(flt_b.size() == flt_a.size(), "Floater detector world-space transform invariance", "orig=%d shifted=%d" % [flt_a.size(), flt_b.size()])
	_ed._context_bar.floater_detect_apply.emit(0.12, 5, 0.95)
	await _save_shot("m3_floater_bar.png")

	# ------------------------------------------------------------------
	# 5. 3D Connected Body (连通体): ToolRail + ContextBar + Fast CSR BFS
	# ------------------------------------------------------------------
	var has_connected_btn := _ed._tool_rail._flyout_item_btns.has("connected")
	_check(has_connected_btn, "3D Connected Body button exposed in Filter flyout")
	_ed._on_shortcut_action("select_tool", "connected")
	await _wait_frames(4)
	_check(_ed.active_tool == "connected" and _ed._context_bar.visible, "Switched to 3D Connected Body & context bar visible")

	var seed_idx := int(pick.get("source_index", 0))
	var t1 := Time.get_ticks_msec()
	var cc_small := SplatAlgorithms.select_connected_component(_ed.session, seed_idx, 0.04)
	var cc_large := SplatAlgorithms.select_connected_component(_ed.session, seed_idx, 0.20)
	var dt_cc := Time.get_ticks_msec() - t1
	_check(cc_small.size() > 0 and cc_large.size() >= cc_small.size(), "3D Connected Body BFS monotonic with radius", "r0.04=%d r0.20=%d (%dms)" % [cc_small.size(), cc_large.size(), dt_cc])

	# Click-pick execution
	_ed._context_bar.connected_radius = 0.15
	_ed._execute_click_pick_tool(hit_pos)
	await _wait_frames(3)
	var sel_cc := int(_ed.session.get_counts().get("selected", 0))
	_check(sel_cc > 0, "3D Connected Body click-pick selected component", "sel=%d" % sel_cc)
	await _save_shot("m3_connected_body.png")

	print("=== Module 3 Result: %d PASSED, %d FAILED ===" % [_passed, _failed])
	get_tree().quit(0 if _failed == 0 else 1)
