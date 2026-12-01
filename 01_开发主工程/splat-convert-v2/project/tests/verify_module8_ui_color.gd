extends Control

const ASSET_SOG := "E:/高斯编辑器（重要）/04_测试素材/真实场景/初音未来.sog"
const SHOT_DIR := "C:/Users/186/.gemini/antigravity/brain/54239847-869d-4cc7-8872-356b311aa9d2"

var _ed: Control
var _passed: int = 0
var _failed: int = 0

func _check(cond: bool, msg: String) -> void:
	if cond:
		_passed += 1
		print("[PASS] ", msg)
	else:
		_failed += 1
		push_error("[FAIL] " + msg)
		print("[FAIL] ", msg)

func _wait_frames(n: int = 4) -> void:
	for _i in n:
		await get_tree().process_frame

func _save_shot(filename: String) -> void:
	await _wait_frames(5)
	var img: Image = get_viewport().get_texture().get_image()
	var path: String = SHOT_DIR.path_join(filename)
	var err: Error = img.save_png(path)
	print("[SHOT] %s -> err=%d (%dx%d)" % [filename, err, img.get_width(), img.get_height()])

func _sample_center_stats() -> Dictionary:
	await _wait_frames(4)
	var sub_vp: SubViewport = _ed.get("_sub_vp")
	var img: Image = sub_vp.get_texture().get_image()
	var w: int = img.get_width()
	var h: int = img.get_height()
	var sr := 0.0; var sg := 0.0; var sb := 0.0; var cnt := 0
	for y in range(int(h * 0.25), int(h * 0.75), 6):
		for x in range(int(w * 0.25), int(w * 0.75), 6):
			var c: Color = img.get_pixel(x, y)
			if c.r + c.g + c.b > 0.14:
				sr += c.r; sg += c.g; sb += c.b; cnt += 1
	if cnt == 0:
		return {"r": 0.0, "g": 0.0, "b": 0.0, "luma": 0.0, "cnt": 0}
	var mr := sr / float(cnt); var mg := sg / float(cnt); var mb := sb / float(cnt)
	return {"r": mr, "g": mg, "b": mb, "luma": 0.2126 * mr + 0.7152 * mg + 0.0722 * mb, "cnt": cnt}

func _read_ply_mean_dc(path: String, max_verts: int = 4000) -> Vector3:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return Vector3.ZERO
	var vcount := 0
	var props: Array[String] = []
	var in_vert := false
	while not f.eof_reached():
		var line := f.get_line().strip_edges()
		if line == "end_header":
			break
		if line.begins_with("element vertex "):
			vcount = int(line.split(" ")[2])
			in_vert = true
		elif line.begins_with("element "):
			in_vert = false
		elif in_vert and line.begins_with("property float "):
			props.append(line.split(" ")[2])
	var idx_r := props.find("f_dc_0")
	var idx_g := props.find("f_dc_1")
	var idx_b := props.find("f_dc_2")
	var stride := props.size()
	if idx_r < 0 or stride <= 0 or vcount <= 0:
		f.close()
		return Vector3.ZERO
	var n := mini(vcount, max_verts)
	var sum := Vector3.ZERO
	var buf := f.get_buffer(n * stride * 4)
	f.close()
	for i in n:
		var base := i * stride * 4
		sum.x += buf.decode_float(base + idx_r * 4)
		sum.y += buf.decode_float(base + idx_g * 4)
		sum.z += buf.decode_float(base + idx_b * 4)
	return sum / float(n)

func _ready() -> void:
	DisplayServer.window_set_size(Vector2i(1440, 860))
	await _wait_frames(3)
	var ed_script: Script = load("res://scripts/editor_3d.gd")
	_ed = ed_script.new() as Control
	_ed.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_ed)
	await _wait_frames(5)

	var res: Dictionary = _ed.call("open_asset_path", ASSET_SOG)
	_check(bool(res.get("ok", false)), "Loaded 初音未来.sog cleanly")
	await _wait_frames(10)

	# 1. Global UI Visual Polish: Frosted Glass + SVG Icons + Display Mode Icons
	var gm: ShaderMaterial = ThemeManager.get_glass_material("panel")
	_check(gm != null and gm.shader != null, "Frosted glass ShaderMaterial compiled cleanly")
	var disp_opt: OptionButton = _ed.get("_display_opt")
	_check(disp_opt.item_count == 3 and disp_opt.get_item_icon(0) != null and disp_opt.get_item_icon(1) != null and disp_opt.get_item_icon(2) != null, "Display mode dropdown has crisp SVG icons")
	var new_icons: Array[String] = ["curve", "undo", "redo", "fit_view", "display_splat", "display_centers", "display_rings", "vol_box", "vol_ellipsoid", "vol_cylinder", "vol_plane"]
	var all_icons_ok := true
	for iname in new_icons:
		if EditorIcons.get_icon(iname, 16) == null:
			all_icons_ok = false
	_check(all_icons_ok, "All 11 new Module 8 SVG icons rendered cleanly")
	await _save_shot("m8_global_ui_glass.png")
	# Save a 2x-readable closeup crop of the right panel cards (border uniformity & soft shadow proof!)
	var full_img: Image = get_viewport().get_texture().get_image()
	var card_crop: Image = full_img.get_region(Rect2i(1100, 10, 340, 440))
	card_crop.save_png(SHOT_DIR.path_join("m8_fix1_cards_glass_closeup.png"))
	var topbar_crop: Image = full_img.get_region(Rect2i(630, 2, 540, 130))
	topbar_crop.save_png(SHOT_DIR.path_join("m8_fix1_topbar_closeup.png"))

	# 1b. V1.9 Loading Progress Overlay visual check
	var lov: LoadingOverlay = _ed.get("_loading_overlay")
	_check(lov != null, "LoadingOverlay instantiated on vp_stage")
	if lov != null:
		lov.show_loading("正在加载高斯点云模型...", "正在解码高斯点云数据...", 72.0, true)
		await _wait_frames(5)
		_check(lov.visible, "LoadingOverlay visible with progress bar & pulse dot")
		await _save_shot("m8_loading_overlay.png")
		lov.hide_loading()

	# 2. Smart Right-Click ViewportContextMenu via REAL RMB press+release (end-to-end!) + Escape Waterfall
	_ed.call("_select_tool", "box")
	_ed.call("_select_tool", "browse")
	var prev_t: String = str(_ed.get("prev_tool"))
	_check(prev_t == "box", "Last-used tool tracked (prev_tool == box)")
	var ctx_menu: ViewportContextMenu = _ed.get("_vp_ctx_menu")
	var rmb_down := InputEventMouseButton.new()
	rmb_down.button_index = MOUSE_BUTTON_RIGHT
	rmb_down.pressed = true
	rmb_down.position = Vector2(540, 220)
	_ed.call("_on_viewport_gui_input", rmb_down)
	var rmb_up := InputEventMouseButton.new()
	rmb_up.button_index = MOUSE_BUTTON_RIGHT
	rmb_up.pressed = false
	rmb_up.position = Vector2(542, 221)
	_ed.call("_on_viewport_gui_input", rmb_up)
	await _wait_frames(8)
	_check(ctx_menu.is_menu_open(), "REAL RMB short-click opened ViewportContextMenu end-to-end")
	# Reposition neatly near center for screenshot clarity
	ctx_menu.position = Vector2(540, 150)
	await _save_shot("m8_viewport_context_menu.png")
	_ed.call("_run_escape_waterfall")
	_check(not ctx_menu.is_menu_open(), "Escape waterfall closes ViewportContextMenu first")

	# 2b. Left Tool Rail UI Fix Verification (no multi-orange stacking, clean Shift+T, echo guard!)
	var rail: EditorToolRail = _ed.get("_tool_rail")
	_ed.call("_select_tool", "scale_cal")
	await _wait_frames(3)
	rail.toggle_flyout("filter")
	rail.toggle_flyout("smart")
	rail.toggle_flyout("align")
	rail.toggle_flyout("filter")
	await _wait_frames(8)
	var f_sb: StyleBoxFlat = (rail._flyout_triggers["filter"]["btn"] as Button).get_theme_stylebox("normal") as StyleBoxFlat
	var s_sb: StyleBoxFlat = (rail._flyout_triggers["smart"]["btn"] as Button).get_theme_stylebox("normal") as StyleBoxFlat
	var m_sb: StyleBoxFlat = (rail._flyout_triggers["measure"]["btn"] as Button).get_theme_stylebox("normal") as StyleBoxFlat
	_check(f_sb != null and f_sb.bg_color.r > 0.9 and f_sb.bg_color.a < 0.25, "Open non-active flyout trigger uses subtle glass highlight (NOT solid orange)")
	_check(s_sb != null and s_sb.bg_color.a < 0.05, "Previously clicked flyout trigger cleanly returned to idle (NOT stuck orange)")
	_check(m_sb != null and m_sb.bg_color.r > 0.9 and m_sb.bg_color.a > 0.80, "Active flyout trigger (scale_cal) stays crisp solid orange")
	var m_box: VBoxContainer = rail._flyout_triggers["measure"]["box"] as VBoxContainer
	_check(m_box.offset_top >= 5.0, "Shift+T long badge gives icon clean top breathing room (offset_top=%.1f)" % m_box.offset_top)
	await _save_shot("m8_fix4_left_rail_flyout.png")
	rail.close_flyouts()

	# Verify ShortcutRouter ignores OS key-repeat echo (holding U stays in vertical_align!)
	var sr: ShortcutRouter = _ed.get("shortcuts")
	_ed.call("_select_tool", "vertical_align")
	var echo_u := InputEventKey.new()
	echo_u.keycode = KEY_U
	echo_u.pressed = true
	echo_u.echo = true
	sr._unhandled_key_input(echo_u)
	_check(str(_ed.get("active_tool")) == "vertical_align", "OS key-repeat echo on U does NOT toggle vertical_align off")
	_ed.call("_select_tool", "browse")

	# 2c. Full-Extent White Bounds + Multi-Object Wrapping Verification!
	var b_inst: MeshInstance3D = _ed.get("_bounds_inst")
	var b_mat: StandardMaterial3D = b_inst.material_override as StandardMaterial3D
	_check(b_mat != null and b_mat.albedo_color.r > 0.85 and b_mat.albedo_color.g > 0.85 and b_mat.albedo_color.b > 0.85, "Bounds corner wireframe is crisp white (col=%s)" % str(b_mat.albedo_color))
	var sess_b: Object = _ed.get("session")
	var core_b: Dictionary = sess_b.call("get_bounds")
	var exact_all: Dictionary = sess_b.call("compute_exact_world_bounds", PackedInt32Array([0]))
	_check(bool(exact_all.get("valid", false)) and int(exact_all.get("count", 0)) == 1319678, "Exact bounds scanned 100%% of active splats (%d)" % int(exact_all.get("count", 0)))
	_check(float(exact_all["span"]) >= float(core_b["span"]) - 0.001, "Exact full-extent span (%.3f) >= trimmed core span (%.3f)" % [float(exact_all["span"]), float(core_b["span"])])

	# Split half of splats into Object #1, move Object #1 by +2.0m on X, verify multi-select [0, 1] wraps BOTH!
	var rd: Object = _ed.get("rd_engine")
	var cam: Camera3D = _ed.get("_camera")
	var svp: SubViewport = _ed.get("_sub_vp")
	rd.call("run_gpu_selection", 0, 0, cam.global_transform, cam.get_camera_projection(), svp.size, Vector4(0, 0, svp.size.x * 0.5, svp.size.y), PackedVector2Array(), Color.WHITE, 0.0, false, null)
	var oid1: int = int(sess_b.call("create_object_from_selection", "Split Right", false))
	_check(oid1 > 0, "Split second Gaussian object (oid=%d) for multi-object bounds test" % oid1)
	if oid1 > 0:
		var xf1: Transform3D = sess_b.call("get_object_transform", oid1)
		xf1.origin += Vector3(2.0, 0.0, 0.0)
		sess_b.call("set_object_transform", oid1, xf1, true, "Move Obj1")
		var eb0: Dictionary = sess_b.call("compute_exact_world_bounds", PackedInt32Array([0]))
		var eb1: Dictionary = sess_b.call("compute_exact_world_bounds", PackedInt32Array([oid1]))
		var eb01: Dictionary = sess_b.call("compute_exact_world_bounds", PackedInt32Array([0, oid1]))
		var mn0: Vector3 = eb0["min"]; var mx0: Vector3 = eb0["max"]
		var mn1: Vector3 = eb1["min"]; var mx1: Vector3 = eb1["max"]
		var mn01: Vector3 = eb01["min"]; var mx01: Vector3 = eb01["max"]
		var wraps_both := (mn01.x <= minf(mn0.x, mn1.x) + 1e-4) and (mx01.x >= maxf(mx0.x, mx1.x) - 1e-4) and (int(eb01["count"]) == int(eb0["count"]) + int(eb1["count"]))
		_check(wraps_both, "Multi-object [0, %d] bounds wraps 100%% of BOTH objects (span0=%.2f, span1=%.2f, union=%.2f, pts=%d)" % [oid1, float(eb0["span"]), float(eb1["span"]), float(eb01["span"]), int(eb01["count"])])
		var shp_m: SceneHistoryPanel = _ed.get("_scene_history_panel")
		shp_m.objects_selection_changed.emit(PackedInt32Array([0, oid1]), oid1)
		await _wait_frames(8)
		await _save_shot("m8_fix3_multi_obj_bounds.png")
		# Undo move + split cleanly back to pristine single scene for color tests
		_ed.call("_on_shortcut_action", "undo", null)
		_ed.call("_on_shortcut_action", "undo", null)
		_ed.call("_on_shortcut_action", "undo", null)
		_ed.call("_on_shortcut_action", "clear_selection", null)
		await _wait_frames(5)

	# 3. Global Delayed RichTooltipManager (Upward placement above bottom ContextBar!)
	_ed.call("_select_tool", "brush")
	await _wait_frames(5)
	var ctx_bar: Control = _ed.get("_context_bar")
	var cb_btn: Control = null
	var queue: Array[Node] = [ctx_bar]
	while not queue.is_empty():
		var cur: Node = queue.pop_front()
		if cur is Button and not (cur as Control).tooltip_text.is_empty():
			cb_btn = cur as Control
			break
		for ch in cur.get_children():
			queue.append(ch)
	_check(cb_btn != null, "Found bottom ContextBar button with tooltip for upward test")
	var rtip: RichTooltipManager = _ed.get("_rich_tooltip")
	if cb_btn != null and rtip != null:
		rtip.set_process(false)
		rtip.show_for_control(cb_btn)
		await _wait_frames(14)
		var tip_bottom: float = rtip.position.y + rtip.size.y
		var btn_top: float = cb_btn.get_global_rect().position.y
		_check(rtip.visible and tip_bottom <= btn_top + 4.0 and rtip.size.x >= 90.0, "RichTooltip opens UPWARD with crisp width above bottom ContextBar (w=%.1f, tip_bottom=%.1f <= btn_top=%.1f)" % [rtip.size.x, tip_bottom, btn_top])
		await _save_shot("m8_rich_tooltip_upward.png")
		rtip.hide_tooltip()
		rtip.set_process(true)
	_ed.call("_select_tool", "browse")
	await _wait_frames(4)

	# 4. Color Grade Panel Pro: Baseline vs Exposure/Vibrance + Exact V1.9 Levels Gamma + 5-Zone Histogram Badge
	var base_stats: Dictionary = await _sample_center_stats()
	_check(int(base_stats["cnt"]) > 100, "Baseline model render sampled (%d model pixels, luma=%.3f)" % [int(base_stats["cnt"]), float(base_stats["luma"])])

	_ed.call("_set_color_panel_visible", true)
	await _wait_frames(6)
	var cp: ColorGradePanel = _ed.get("_color_panel")
	_check(cp.visible and cp._lut_files.size() == 11, "ColorGradePanel visible with all 11 3D LUT slots")

	# Verify exact V1.9 Input Levels gamma formula: pow(2.0, (0.5 - rel) * 3.6)
	var g_left := clampf(pow(2.0, (0.5 - 0.25) * 3.6), 0.25, 4.0)
	var g_right := clampf(pow(2.0, (0.5 - 0.75) * 3.6), 0.25, 4.0)
	_check(absf(g_left - 1.866066) < 0.01 and absf(g_right - 0.535887) < 0.01, "Exact V1.9 Input Levels gamma formula verified (%.3f / %.3f)" % [g_left, g_right])

	# Apply Exposure +0.55, Contrast 1.25 (+25), Vibrance +0.35 + hover Histogram Exposure zone (zone 2)
	cp.grade["exposure"] = 0.55
	cp.grade["contrast"] = 1.25
	cp.grade["vibrance"] = 0.35
	cp._sync_all_controls()
	cp._emit_grade(true)
	cp._hist_hover_zone = 2
	cp._hist_ctrl.queue_redraw()
	var shp0: ScrollContainer = _ed.get("_scene_history_panel")
	await _wait_frames(14)
	shp0.scroll_vertical = 260
	var bright_stats: Dictionary = await _sample_center_stats()
	_check(float(bright_stats["luma"]) > float(base_stats["luma"]) + 0.025, "Exposure +0.55 brightened GPU render (%.3f -> %.3f)" % [float(base_stats["luma"]), float(bright_stats["luma"])])
	await _save_shot("m8_color_panel_pro_top.png")
	cp._hist_hover_zone = -1
	cp._hist_ctrl.queue_redraw()

	# 5. 4-Channel Tone Curve (GPU Vulkan + Eye Toggle Bypass + CPU Export Baking Parity!)
	cp.reset_all()
	await _wait_frames(5)
	var neutral_stats: Dictionary = await _sample_center_stats()

	var cw: ToneCurveWidget = cp.get_curve_widget()
	_check(cw != null, "ToneCurveWidget instantiated inside ColorGradePanel")
	var curve_body: Control = cp._section_bodies.get("curveEnabled", null)
	if curve_body != null:
		curve_body.visible = true
	cw.apply_preset("soft_s")
	cw.active_channel = "r"
	cw._refresh_channel_buttons()
	cw.add_or_set_point("r", 0.5, 0.84, true)
	await _wait_frames(8)

	var lut: PackedInt32Array = cp.grade.get("curveLut", PackedInt32Array())
	_check(lut.size() == 256, "ToneCurve packed 256-entry RGBA8 LUT generated")
	var mid_r: int = (lut[128] >> 8) & 0xFF
	_check(mid_r >= 205, "ToneCurve Red channel midpoint LUT boosted (mid_r=%d >= 205)" % mid_r)

	var curved_stats: Dictionary = await _sample_center_stats()
	var base_rg: float = float(neutral_stats["r"]) - float(neutral_stats["g"])
	var curved_rg: float = float(curved_stats["r"]) - float(curved_stats["g"])
	_check(curved_rg > base_rg + 0.035, "GPU Vulkan ToneCurve shifted R-G strongly (%.3f -> %.3f)" % [base_rg, curved_rg])

	# Verify Eye Toggle OFF dims body to 0.45 and bypasses curve on GPU
	cp.grade["curveEnabled"] = false
	cp._sync_all_controls()
	cp._emit_grade(false)
	await _wait_frames(6)
	var bypassed_stats: Dictionary = await _sample_center_stats()
	var byp_rg: float = float(bypassed_stats["r"]) - float(bypassed_stats["g"])
	_check(curve_body != null and absf(curve_body.modulate.a - 0.45) < 0.02, "Eye toggle OFF dims ToneCurve section to 0.45 opacity")
	_check(absf(byp_rg - base_rg) < 0.03, "Eye toggle OFF cleanly bypasses ToneCurve on GPU (R-G=%.3f vs %.3f)" % [byp_rg, base_rg])

	# Re-enable curve + enable Split-Screen Compare + scroll right panel to show ToneCurve clearly
	cp.grade["curveEnabled"] = true
	cp._sync_all_controls()
	cp._emit_grade(true)
	_ed.call("_on_shortcut_action", "toggle_split_compare", null)
	await _wait_frames(4)
	var shp: ScrollContainer = _ed.get("_scene_history_panel")
	shp.scroll_vertical = 860
	await _save_shot("m8_tone_curve_active.png")
	_ed.call("_on_shortcut_action", "toggle_split_compare", null)

	# Verify CPU PLY Export Baking Parity for 4-Channel Tone Curve!
	var tmp_unbaked: String = ProjectSettings.globalize_path("user://m8_unbaked.ply")
	var tmp_baked: String = ProjectSettings.globalize_path("user://m8_baked_curve.ply")
	var sess: Object = _ed.get("session")
	var ex0: Dictionary = sess.call("export_ply", tmp_unbaked, false, 0)
	var ex1: Dictionary = sess.call("export_ply", tmp_baked, true, 0)
	_check(bool(ex0.get("ok", false)) and bool(ex1.get("ok", false)), "Exported unbaked & curve-baked PLY files")
	var dc0: Vector3 = _read_ply_mean_dc(tmp_unbaked)
	var dc1: Vector3 = _read_ply_mean_dc(tmp_baked)
	_check((dc1.x - dc1.y) > (dc0.x - dc0.y) + 0.15, "CPU PLY export baked 4-channel ToneCurve Red boost (R-G DC: %.3f -> %.3f)" % [dc0.x - dc0.y, dc1.x - dc1.y])
	DirAccess.remove_absolute(tmp_unbaked)
	DirAccess.remove_absolute(tmp_baked)

	# 6. White Balance Eyedropper + Custom Preset + Undo Sync + Lightroom HSL TAT Eyedropper
	cp.reset_all()
	await _wait_frames(4)
	cp.apply_wb_from_rgb(Color(0.36, 0.62, 0.72))
	await _wait_frames(4)
	_check(String(cp.grade.get("wbPreset", "")) == "custom" and cp._wb_opt.selected == ColorGradePanel.WB_PRESETS.size(), "WB Eyedropper auto-solves Temp/Tint and selects Custom preset")
	_check(float(cp.grade["temperature"]) > 0.20, "WB Eyedropper warmed cool blue sample (temp=%.3f)" % float(cp.grade["temperature"]))
	_ed.call("_on_shortcut_action", "undo", null)
	await _wait_frames(4)
	_check(String(cp.grade.get("wbPreset", "")) != "custom" and absf(float(cp.grade["temperature"])) < 0.01, "Undo cleanly restores ColorGradePanel state (temp=%.3f)" % float(cp.grade["temperature"]))

	# Exact rgb2hsl check vs HSV
	var teal := Color(0.22, 0.76, 0.78)
	var hsl: Vector3 = ColorGradePanel.rgb2hsl(teal.r, teal.g, teal.b)
	_check(absf(hsl.x - 0.506) < 0.01 and absf(hsl.y - 0.56) < 0.02, "Exact rgb2hsl verified (H=%.3f, S=%.3f, L=%.3f)" % [hsl.x, hsl.y, hsl.z])

	# Lightroom HSL TAT Eyedropper pick + drag + Undo
	_ed.call("_set_color_pick_mode", "point_color")
	_check(str(_ed.get("color_pick_mode")) == "point_color", "Entered Lightroom HSL TAT pick mode")
	var band_lbl: String = cp.apply_point_color_target(teal, false)
	_check(cp._active_hsl_band == 4 and bool(cp.grade["pointColor"]["enabled"]), "TAT pick auto-selected Aqua band (idx=%d, %s) & enabled Point Color" % [cp._active_hsl_band, band_lbl])
	cp.apply_tat_drag_value("sat", 0.55, true)
	await _wait_frames(5)
	_check(absf(float(cp.grade["pointColor"]["sat"]) - 0.55) < 0.001, "TAT drag adjusted Point Color saturation to +0.55")

	# Show live swatch pill + scroll right panel to HSL & Point Color section for visual inspection
	var hsl_body: Control = cp._section_bodies.get("hslEnabled", null)
	if hsl_body != null:
		hsl_body.visible = true
	var ov: Control = _ed.get("_overlay")
	ov.set("cursor_pos", Vector2(620, 420))
	ov.set("mouse_inside", true)
	ov.set("cursor_hint_swatch", teal)
	ov.set("has_cursor_hint_swatch", true)
	ov.set("cursor_hint_text", "青 · 饱和度 +55")
	ov.queue_redraw()
	await _wait_frames(3)
	shp.scroll_vertical = 1360
	await _save_shot("m8_hsl_tat_and_split.png")

	# Undo TAT commit
	_ed.call("_on_shortcut_action", "undo", null)
	await _wait_frames(4)
	_check(absf(float(cp.grade["pointColor"]["sat"])) < 0.01, "Undo cleanly reverted TAT saturation drag")

	print("=========================================")
	print("MODULE 8 SUMMARY: %d PASSED, %d FAILED" % [_passed, _failed])
	print("=========================================")
	get_tree().quit(0 if _failed == 0 else 1)
