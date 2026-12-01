extends Node

## Real-GPU Verification Suite for ALL 7 User Items:
## 1. Adaptive FPS default + inconsistent-prefs normalization
## 2. Adaptive multi-threading caps (64/24/16 + UI headroom + 256 spatial shards)
## 3. Dual-Handle FilterHistogramBar drag (left handle / right handle / band pan / dblclick reset)
## 4. Elevated & enlarged bottom Context Bar
## 5. Deleted top ws_bar + inline [ 资产编辑 | 场景编排 ] pill beside top-left menu capsule + Theme/Lang in Advanced
## 6. Semantic Segmentation: 2nd/3rd use after leaving tool or pressing Esc + Auto-3D on 妖娆塞上 pavilion roof
## 7. Semantic Segmentation: Floating object spherical orbit (with underside views!) + complete volumetric recall on 初音未来 pink hair ring!

const ARTIFACT_DIR := "C:/Users/186/.gemini/antigravity/brain/54239847-869d-4cc7-8872-356b311aa9d2"
const MIKU_SOG := "E:/高斯编辑器（重要）/04_测试素材/真实场景/初音未来.sog"
const PAIFANG_SOG := "E:/高斯编辑器（重要）/04_测试素材/真实场景/妖娆塞上.sog"

var _pass_cnt: int = 0
var _fail_cnt: int = 0
var _app: Control
var _ed: SplatEditor3D

func _check(cond: bool, msg: String) -> void:
	if cond:
		_pass_cnt += 1
		print("[PASS] ", msg)
	else:
		_fail_cnt += 1
		printerr("[FAIL] ", msg)

func _wait_frames(n: int = 4) -> void:
	for _i in n:
		await get_tree().process_frame

func _snap(name_s: String) -> void:
	await _wait_frames(3)
	var img := get_viewport().get_texture().get_image()
	if img != null and not img.is_empty():
		var out_p := ARTIFACT_DIR + "/" + name_s + ".png"
		img.save_png(out_p)
		print("  [SHOT] ", out_p)

func _send_mouse_btn(ctrl: Control, pos: Vector2, pressed: bool, dbl: bool = false) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = pressed
	ev.double_click = dbl
	ev.position = pos
	ctrl._gui_input(ev)

func _send_mouse_move(ctrl: Control, pos: Vector2) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = pos
	ev.button_mask = MOUSE_BUTTON_MASK_LEFT
	ctrl._gui_input(ev)

func _ready() -> void:
	DisplayServer.window_set_size(Vector2i(1600, 920))
	var main_sc := load("res://scenes/main_app.tscn") as PackedScene
	_app = main_sc.instantiate()
	add_child(_app)
	await _wait_frames(8)
	_ed = _app._editor_3d

	print("=== Verify 7 Fixes: FPS Default + 64T/256-Shard + UI Layout + Dual Slider + Semantic 3D Spherical ===")

	# ---- ITEM 1: Adaptive FPS Default & Invariant ----
	var fresh_p := EditorPrefs.new()
	_check(fresh_p.fps_mode == "adaptive" and fresh_p.vsync_mode == DisplayServer.VSYNC_ADAPTIVE and fresh_p.max_fps == 0,
		"Item1a: Fresh EditorPrefs defaults strictly to Adaptive FPS (VSYNC_ADAPTIVE, max_fps=0)")
	_ed.prefs.fps_mode = "adaptive"
	_ed.prefs.vsync_mode = DisplayServer.VSYNC_DISABLED
	_ed.prefs.max_fps = 144
	_ed.prefs.apply_frame_pacing()
	_check(_ed.prefs.vsync_mode == DisplayServer.VSYNC_ADAPTIVE and _ed.prefs.max_fps == 0 and Engine.max_fps == 0,
		"Item1b: Adaptive mode invariant strictly forces VSYNC_ADAPTIVE + max_fps=0")
	_ed._menu_bar.sync_from_prefs(_ed.rd_engine.get_display_mode())
	_ed._menu_bar.toggle_menu("advanced")
	await _wait_frames(3)
	_check(_ed._menu_bar._fps_mode_adaptive_btn != null and _ed._menu_bar._fps_mode_adaptive_btn.button_pressed,
		"Item1c: Advanced menu shows Adaptive button active by default")
	_check(not ("_adv_theme_btn" in _ed._menu_bar) and not ("_adv_lang_opt" in _ed._menu_bar),
		"Item5e (r8): 3D Editor Advanced menu has zero Theme/Language bar (Editor locked Dark, language follows Main UI)")
	await _snap("fix7_01_adv_fps_theme_lang")
	_ed._menu_bar.close_all()

	# ---- ITEM 2: Adaptive Per-Algorithm Threading Policy & 256 Shards ----
	var tp := SplatAlgorithms.get_thread_policy_info()
	print("  [THREAD POLICY] ", tp)
	_check(int(tp.get("compute_spatial_cap", 0)) == 64 and int(tp.get("bandwidth_scan_cap", 0)) == 24 and int(tp.get("strided_io_cap", 0)) == 16,
		"Item2a: Per-algorithm thread caps match 64 / 24 / 16 spec")
	_check(int(tp.get("voxel_shards", 0)) == 256,
		"Item2b: Spatial macro-block sharding upgraded to 256 shards")
	var hw := int(tp.get("hardware_threads", 1))
	var resv := int(tp.get("reserved_ui_threads", 0))
	_check((hw < 3) or (resv >= 1),
		"Item2c: UI/Vulkan thread headroom reserved (hw=%d, reserved=%d, compute=%d, bw=%d, io=%d)" % [hw, resv, int(tp.get("effective_compute_threads", 0)), int(tp.get("effective_bandwidth_threads", 0)), int(tp.get("effective_io_threads", 0))])

	# ---- ITEM 5: Deleted Top ws_bar + Inline [ 资产编辑 | 场景编排 ] Capsule ----
	_check(absf(_ed.global_position.y) <= 1.0,
		"Item5a: Top 34px ws_bar completely removed — 3D Editor starts at y=0 (y=%.1f)" % _ed.global_position.y)
	_check(_ed._ws_mode_pill != null and _ed._ws_mode_pill.visible and _ed._btn_ws_clean.text == "资产编辑" and _ed._btn_ws_stage.text == "场景编排",
		"Item5b: Inline [ 资产编辑 | 场景编排 ] frosted capsule present with exact renamed labels")
	var mb_r := _ed._menu_bar.get_global_rect()
	var wp_r := _ed._ws_mode_pill.get_global_rect()
	_check(wp_r.position.x > mb_r.end.x and absf(wp_r.position.y - mb_r.position.y) <= 3.0,
		"Item5c: [ 资产编辑 | 场景编排 ] capsule sits right beside top-left menu bar and vertically aligned (menu_y=%.1f, pill_y=%.1f)" % [mb_r.position.y, wp_r.position.y])
	_ed._btn_ws_stage.emit_signal("pressed")
	await _wait_frames(2)
	_check(_ed.current_profile == 1 and _ed._btn_ws_stage.button_pressed, "Item5d: Clicking 场景编排 switches to STAGE_PROFILE smoothly")
	_ed._btn_ws_clean.emit_signal("pressed")
	await _wait_frames(2)
	_check(_ed.current_profile == 0 and _ed._btn_ws_clean.button_pressed, "Item5d2: Clicking 资产编辑 restores EDIT_PROFILE cleanly")

	# ---- Load Real Scene 1: 初音未来.sog (1.32M pts) ----
	var lr1 := _ed.open_asset_path(MIKU_SOG)
	_check(bool(lr1.get("ok", false)), "Loaded real scene 初音未来.sog (%d pts)" % _ed.session.get_point_count())
	await _wait_frames(6)

	# ---- ITEM 3 & ITEM 4: Dual-Handle FilterHistogramBar + Elevated/Enlarged ContextBar ----
	_ed._select_tool("opacity")
	await _wait_frames(4)
	var cb_r := _ed._context_bar.get_global_rect()
	var vp_h := float(get_viewport().get_visible_rect().size.y)
	var card_h := 0.0
	if _ed._context_bar.get_child_count() > 0:
		card_h = (_ed._context_bar.get_child(0) as Control).size.y
	_check(vp_h - cb_r.end.y >= 100.0 and card_h >= 46.0,
		"Item4: ContextBar elevated comfortably above bottom edge (bottom_gap=%.0fpx) & enlarged (card_h=%.0fpx)" % [vp_h - cb_r.end.y, card_h])

	var hbar: FilterHistogramBar = _ed._context_bar._opacity_hist_bar
	_check(hbar != null and hbar.size.x >= 180.0 and hbar.size.y >= 32.0,
		"Item3a: FilterHistogramBar enlarged to %.0fx%.0f" % [hbar.size.x if hbar else 0.0, hbar.size.y if hbar else 0.0])

	# Test 1: Drag RIGHT handle from 0.15 -> 0.55 (left handle MUST remain ~0.00!)
	hbar.set_selected_range(0.0, 0.15)
	var rx0 := hbar._val_to_x(0.15)
	var rx1 := hbar._val_to_x(0.55)
	_send_mouse_btn(hbar, Vector2(rx0, 17.0), true)
	_send_mouse_move(hbar, Vector2(rx1, 17.0))
	_send_mouse_btn(hbar, Vector2(rx1, 17.0), false)
	_check(absf(hbar.sel_min - 0.0) < 0.02 and absf(hbar.sel_max - 0.55) < 0.03,
		"Item3b: Dragging RIGHT handle adjusts ONLY sel_max (%.2f..%.2f)" % [hbar.sel_min, hbar.sel_max])

	# Test 2: Drag LEFT handle from 0.00 -> 0.20 (right handle MUST remain ~0.55!)
	var lx0 := hbar._val_to_x(hbar.sel_min)
	var lx1 := hbar._val_to_x(0.20)
	_send_mouse_btn(hbar, Vector2(lx0, 17.0), true)
	_send_mouse_move(hbar, Vector2(lx1, 17.0))
	_send_mouse_btn(hbar, Vector2(lx1, 17.0), false)
	_check(absf(hbar.sel_min - 0.20) < 0.03 and absf(hbar.sel_max - 0.55) < 0.03,
		"Item3c: Dragging LEFT handle adjusts ONLY sel_min (%.2f..%.2f)" % [hbar.sel_min, hbar.sel_max])

	# Test 3: Drag MIDDLE orange band +0.15 (preserves exact width ~0.35!)
	var span_before := hbar.sel_max - hbar.sel_min
	var mid_x0 := hbar._val_to_x((hbar.sel_min + hbar.sel_max) * 0.5)
	var mid_x1 := hbar._val_to_x((hbar.sel_min + hbar.sel_max) * 0.5 + 0.15)
	_send_mouse_btn(hbar, Vector2(mid_x0, 17.0), true)
	_send_mouse_move(hbar, Vector2(mid_x1, 17.0))
	_send_mouse_btn(hbar, Vector2(mid_x1, 17.0), false)
	_check(absf((hbar.sel_max - hbar.sel_min) - span_before) < 0.03 and hbar.sel_min > 0.30,
		"Item3d: Dragging orange middle band pans window preserving width (%.2f..%.2f, w=%.2f)" % [hbar.sel_min, hbar.sel_max, hbar.sel_max - hbar.sel_min])

	await _snap("fix7_02_elevated_contextbar_slider")

	# Test 4: Double-click resets to [0.00, 0.15]
	_send_mouse_btn(hbar, Vector2(90.0, 17.0), true, true)
	_send_mouse_btn(hbar, Vector2(90.0, 17.0), false, false)
	_check(absf(hbar.sel_min - 0.0) < 0.02 and absf(hbar.sel_max - 0.15) < 0.02,
		"Item3e: Double-clicking histogram bar resets range to default [0.00..0.15]")
	_ed.session.cancel_selection_preview()
	_ed._select_tool("browse")

	# Also verify 256-shard Floater detection on 1.32M Miku scene
	var t_fl0 := Time.get_ticks_msec()
	var fl_ids := SplatAlgorithms.detect_floaters(_ed.session, 0.12, 5, 0.95)
	var fl_ms := Time.get_ticks_msec() - t_fl0
	_check(fl_ids.size() >= 0 and fl_ms < 2000, "Item2d: 256-shard Floater detection on 1.32M completed in %dms (%d floaters)" % [fl_ms, fl_ids.size()])

	# ---- ITEM 7: Floating Pink Hair Ring on 初音未来.sog (Spherical Orbit + Complete Volumetric Recall!) ----
	# Stand Miku upright (+Y up) just like Video 2, then frame her floating pink square hair ring!
	_ed._execute_auto_align(false)
	await _wait_frames(4)
	var b_miku := _ed.session.get_bounds()
	var m_ctr := Vector3(b_miku["center"])
	var m_rad := maxf(0.5, (Vector3(b_miku["max"]) - Vector3(b_miku["min"])).length() * 0.5)
	# Position camera looking slightly downward from front-side toward Miku's head/hair accessories
	_ed._camera.global_position = m_ctr + Vector3(0.0, m_rad * 0.28, m_rad * 1.15)
	_ed._camera.look_at(m_ctr + Vector3(0.0, m_rad * 0.18, 0.0), Vector3.UP)
	_ed._cam_ctrl.target = m_ctr + Vector3(0.0, m_rad * 0.18, 0.0)
	_ed.rd_engine.invalidate_render_cache()
	await _wait_frames(5)

	# Locate screen bounding box of bright pink/magenta splats (Miku's upper floating hair ring at x=0.52..0.72, y=0.04..0.44!)
	var off_scan := _ed.rd_engine.render_offscreen_view(_ed._camera.global_transform, _ed._camera.get_camera_projection(), Vector2i(640, 368), Vector2i(320, 184), true, 0.05)
	var scan_img: Image = off_scan.get("image")
	var pink_x0 := 9999.0; var pink_y0 := 9999.0; var pink_x1 := -1.0; var pink_y1 := -1.0
	var pink_cnt := 0
	if scan_img != null and not scan_img.is_empty():
		var sw := scan_img.get_width(); var sh := scan_img.get_height()
		for y in range(int(sh * 0.04), int(sh * 0.38)):
			for x in range(int(sw * 0.56), int(sw * 0.66)):
				var c := scan_img.get_pixel(x, y)
				if c.r > 0.48 and c.r - c.g > 0.22 and c.b > 0.16:
					pink_cnt += 1
					pink_x0 = minf(pink_x0, float(x) / float(sw))
					pink_y0 = minf(pink_y0, float(y) / float(sh))
					pink_x1 = maxf(pink_x1, float(x) / float(sw))
					pink_y1 = maxf(pink_y1, float(y) / float(sh))
	print("  [MIKU RING SCAN] pink_px=%d norm_box=(%.3f,%.3f..%.3f,%.3f)" % [pink_cnt, pink_x0, pink_y0, pink_x1, pink_y1])

	var vp_sz := Vector2(_ed._sub_vp.size)
	var ring_box: Rect2
	if pink_cnt >= 20 and pink_x1 > pink_x0 + 0.015:
		var px0 := clampf(pink_x0 - 0.025, 0.02, 0.95) * vp_sz.x
		var py0 := clampf(pink_y0 - 0.025, 0.02, 0.95) * vp_sz.y
		var px1 := clampf(pink_x1 + 0.025, 0.05, 0.98) * vp_sz.x
		var py1 := clampf(pink_y1 + 0.025, 0.05, 0.98) * vp_sz.y
		ring_box = Rect2(px0, py0, maxf(48.0, px1 - px0), maxf(48.0, py1 - py0))
	else:
		ring_box = Rect2(vp_sz.x * 0.54, vp_sz.y * 0.06, vp_sz.x * 0.14, vp_sz.y * 0.34)

	_ed._select_tool("semantic")
	_ed._context_bar.semantic_mode = 0 # Auto
	_ed.prefs.semantic_silent_3d = true
	_ed.prefs.semantic_views_3d = 6
	_ed.last_semantic_box = ring_box
	var res_ring := _ed._run_sam21_segmentation(false, 0, 0)
	print("  [ITEM 7 MIKU RING] res=", res_ring)
	_check(bool(res_ring.get("ok", false)) and String(res_ring.get("resolved_mode", "")) == "3d",
		"Item7a: Miku floating hair ring auto-classified as 3D (mode=%s, hits=%d)" % [String(res_ring.get("resolved_mode", "")), int(res_ring.get("hit_count", 0))])
	_check(bool(res_ring.get("is_floating", false)) and int(res_ring.get("underside_views", 0)) >= 1,
		"Item7b: Floating hair ring triggered Spherical Orbit with lower-hemisphere underside views (is_floating=%s, underside_views=%d, support_cov=%.2f)" % [str(res_ring.get("is_floating", false)), int(res_ring.get("underside_views", 0)), float(res_ring.get("under_support_coverage", -1.0))])
	_check(int(res_ring.get("hit_count", 0)) >= 1500,
		"Item7c: Volumetric 3D fusion captured rich full ring volume (%d Gaussians)" % int(res_ring.get("hit_count", 0)))
	await _snap("fix7_04_miku_floating_ring_selected")

	# Split & lift the floating pink hair ring into clear dark sky to visually inspect 100% completeness!
	var split_oid: int = _ed.session.create_object_from_selection("Floating Ring Test", false)
	if split_oid > 0:
		var oxf := _ed.session.get_object_transform(split_oid)
		oxf.origin += Vector3(-m_rad * 0.24, m_rad * 0.14, 0.0)
		_ed.session.set_object_transform(split_oid, oxf, true, "Move Split Ring")
		_ed.session.clear_selection()
		_ed._overlay.clear_semantic_mask_preview()
		_ed._refresh_all_panels()
		_ed.rd_engine.invalidate_render_cache()
		await _wait_frames(5)
		await _snap("fix7_05_miku_floating_ring_split")

	# ---- ITEM 6A: Repeated 2nd & 3rd Interactive Semantic Invocation (after leaving tool & after Esc!) ----
	# Leave Semantic -> Browse (this previously set _semantic_cancel_requested = true and KILLED all future semantic calls!)
	_ed._select_tool("browse")
	await _wait_frames(2)
	_ed._select_tool("semantic")
	await _wait_frames(2)
	_ed.session.clear_selection()
	_ed.last_semantic_box = Rect2(vp_sz.x * 0.36, vp_sz.y * 0.30, vp_sz.x * 0.28, vp_sz.y * 0.30)
	await _ed._run_sam21_interactive_async(false, 0, 0)
	var cnt_2nd := int(_ed.session.get_counts().get("selected", 0))
	_check(cnt_2nd > 0 and not _ed._semantic_busy,
		"Item6a: 2nd interactive Semantic run after leaving & re-entering tool succeeded (%d pts)" % cnt_2nd)

	# Press Esc waterfall while in Semantic (exits to browse) -> re-enter Semantic -> 3rd interactive call!
	_ed._on_shortcut_action("escape_waterfall", null)
	await _wait_frames(2)
	_ed._select_tool("semantic")
	await _wait_frames(2)
	_ed.session.clear_selection()
	_ed.last_semantic_box = Rect2(vp_sz.x * 0.40, vp_sz.y * 0.28, vp_sz.x * 0.22, vp_sz.y * 0.26)
	await _ed._run_sam21_interactive_async(false, 0, 0)
	var cnt_3rd := int(_ed.session.get_counts().get("selected", 0))
	_check(cnt_3rd > 0 and not _ed._semantic_busy,
		"Item6b: 3rd interactive Semantic run after Esc exit + re-enter succeeded (%d pts)" % cnt_3rd)

	# ---- ITEM 6B: Real Scene 2 — 妖娆塞上.sog (34.87M) Stone Archway Roof Auto-3D Classification! ----
	if FileAccess.file_exists(PAIFANG_SOG):
		_ed._select_tool("browse")
		var lr2 := _ed.open_asset_path(PAIFANG_SOG)
		_check(bool(lr2.get("ok", false)), "Loaded real scene 妖娆塞上.sog (%d pts)" % _ed.session.get_point_count())
		_ed._execute_auto_align(false)
		await _wait_frames(6)

		# Frame the central carved archway upper roof silhouetted against background (matching Video 1!)
		var bp := _ed.session.get_bounds()
		var p_ctr := Vector3(bp["center"])
		var p_rad := maxf(2.0, (Vector3(bp["max"]) - Vector3(bp["min"])).length() * 0.5)
		# Use the fitted front view where archway sits centrally, box upper-center carved stone roof
		var roof_box := Rect2(vp_sz.x * 0.38, vp_sz.y * 0.24, vp_sz.x * 0.24, vp_sz.y * 0.20)
		_ed._select_tool("semantic")
		_ed._context_bar.semantic_mode = 0 # Auto
		_ed.prefs.semantic_silent_3d = true
		_ed.prefs.semantic_views_3d = 6
		_ed.last_semantic_box = roof_box
		var res_roof := _ed._run_sam21_segmentation(false, 0, 0)
		print("  [ITEM 6B PAIFANG ROOF] res=", res_roof)
		_check(bool(res_roof.get("ok", false)) and String(res_roof.get("resolved_mode", "")) == "3d",
			"Item6c: 妖娆塞上 3D carved archway roof auto-classified as 3D (NOT 2D! mode=%s, reason=%s, hits=%d)" % [
				String(res_roof.get("resolved_mode", "")),
				String(Dictionary(res_roof.get("auto_decision", {})).get("reason", "")),
				int(res_roof.get("hit_count", 0))
			])
		await _snap("fix7_06_paifang_roof_auto3d")
	else:
		print("  [SKIP] 妖娆塞上.sog not present")

	# Ensure clean Adaptive FPS saved to user prefs at end of test!
	_ed.apply_frame_pacing(DisplayServer.VSYNC_ADAPTIVE, 0)

	print("=== VERIFY 7 FIXES SUMMARY: %d PASSED, %d FAILED ===" % [_pass_cnt, _fail_cnt])
	get_tree().quit(0 if _fail_cnt == 0 else 1)
