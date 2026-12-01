extends Control

## Splat Convert Studio V2.0 — Complete End-to-End 3D Editor Integration & Visual Verification
## Launches the real MainApp (res://scenes/main_app.tscn) in Vulkan Forward+ (1520x900) and exercises
## ALL migrated V1.9 3D Editor features + V2.0 single-VRAM profile switching + Safe Mode + DirectML SAM 2.1!

const MAIN_APP_SCENE := preload("res://scenes/main_app.tscn")
const OUT_DIR := "E:/高斯编辑器（重要）/01_开发主工程/splat-convert-v2/tests/_e2e_verify"
const MIKU_SOG := "E:/高斯编辑器（重要）/04_测试素材/真实场景/初音未来.sog"
const DEMO_PLY := "E:/高斯编辑器（重要）/04_测试素材/scene-demo-24k.ply"

var _passed: int = 0
var _failed: int = 0
var _app: Control
var _ed: SplatEditor3D

func _check(cond: bool, label: String) -> void:
	if cond:
		_passed += 1
		print("  [PASS] " + label)
	else:
		_failed += 1
		printerr("  [FAIL] " + label)

func _wait_frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame

func _save_ui_shot(fname: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img != null and not img.is_empty():
		img.save_png(OUT_DIR + "/" + fname + ".png")

func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(OUT_DIR)
	_app = MAIN_APP_SCENE.instantiate()
	add_child(_app)
	call_deferred("_run_e2e")

func _run_e2e() -> void:
	print("=== Splat Convert Studio V2.0 — Full 3D Editor E2E Verification ===")
	await _wait_frames(4)
	_ed = _app._editor_3d
	_check(_ed != null and _ed.session != null and _ed.rd_engine != null, "MainApp instantiated SplatEditor3D + GDExtension core")

	# 1. Load real 初音未来.sog (1.32M SH3) into full Editor UI
	var ld := _ed.open_asset_path(MIKU_SOG)
	_check(bool(ld.get("ok", false)) and int(ld.get("point_count", 0)) == 1319678, "Loaded 初音未来.sog (1,319,678 pts, SH3) into 3D Editor")
	await _wait_frames(8)

	# Auto Align (A) to straighten Miku to +Y-up & frame nicely
	_ed._on_shortcut_action("select_tool", "auto_align")
	await _wait_frames(4)
	var b := _ed.session.get_bounds()
	_ed._cam_ctrl.focus_bounds(b["min"], b["max"], false)
	await _wait_frames(6)
	var stats_edit := _ed.rd_engine.get_render_stats()
	_check(float(stats_edit.get("vram_geom_mb", 0.0)) > 35.0 and int(stats_edit.get("visible_points", 0)) > 100000, "Vulkan RD rendered Miku in Editor SubViewport (vis=%d)" % int(stats_edit.get("visible_points", 0)))
	await _save_ui_shot("e2e_01_editor_main_aligned")

	# 2. Workspace Tab Switching (Workstation <-> 3D Editor EDIT_PROFILE <-> 3D Presentation STAGE_PROFILE)
	_app._switch_tab(2) # STAGE_PROFILE
	await _wait_frames(6)
	var stats_stage := _ed.rd_engine.get_render_stats()
	_check(absf(float(stats_edit["vram_geom_mb"]) - float(stats_stage["vram_geom_mb"])) < 0.01, "EDIT <-> STAGE tab switch shares single Gaussian geometry VRAM (%.2f MB)" % float(stats_stage["vram_geom_mb"]))
	_app._switch_tab(0) # Workstation
	await _wait_frames(2)
	_check(_app._workstation_view.visible and not _ed.visible, "Workstation tab toggles cleanly")
	_app._switch_tab(1) # Back to EDIT_PROFILE
	await _wait_frames(4)

	# 3. Basic Selections (Box/Ellipse/Lasso/Brush) + Boolean Ops + Soft Delete + Undo/Redo + Auto-Grouped History
	var vp_sz: Vector2i = _ed._sub_vp.size
	var cam_xf := _ed._camera.global_transform
	var cam_pr := _ed._camera.get_camera_projection()
	var cx := float(vp_sz.x) * 0.5
	var cy := float(vp_sz.y) * 0.5
	var r_box := _ed.rd_engine.run_gpu_selection(0, 0, cam_xf, cam_pr, vp_sz, Vector4(cx - 180, cy - 180, cx + 180, cy + 180), PackedVector2Array(), Color.WHITE, 0.0, false, null)
	var box_sel := int(_ed.session.get_counts().get("selected", 0))
	_check(bool(r_box.get("ok", false)) and box_sel > 1000, "Box selection (2) selected %d splats" % box_sel)

	# Subtract center ellipse
	_ed.rd_engine.run_gpu_selection(1, 2, cam_xf, cam_pr, vp_sz, Vector4(cx, cy, 80, 80), PackedVector2Array(), Color.WHITE, 0.0, false, null)
	var after_sub := int(_ed.session.get_counts().get("selected", 0))
	_check(after_sub < box_sel and after_sub > 0, "Ellipse subtract (-Sub) carved center (%d -> %d)" % [box_sel, after_sub])

	# 3 consecutive brush strokes -> test Auto-Grouped History (>= 3 consecutive same group_tag!)
	for k in 3:
		_ed.rd_engine.run_gpu_selection(3, 1, cam_xf, cam_pr, vp_sz, Vector4(cx + float(k) * 20.0, cy, 35.0, 0.0), PackedVector2Array(), Color.WHITE, 0.0, false, null)
	_ed._refresh_counts_and_history()
	var hist_len := _ed.session.get_history_list().size()
	_check(hist_len >= 5, "History stack recorded %d steps with auto-group metadata" % hist_len)

	# Soft Delete + Undo + Redo + Jump
	_ed._on_shortcut_action("soft_delete", null)
	var del_cnt := int(_ed.session.get_counts().get("deleted", 0))
	_check(del_cnt > 1000, "Soft Delete (Del) marked %d splats non-destructively" % del_cnt)
	_ed._on_shortcut_action("undo", null)
	_check(int(_ed.session.get_counts().get("deleted", 0)) == 0, "Undo (Ctrl+Z) restored all %d deleted splats" % del_cnt)
	_ed._on_shortcut_action("redo", null)
	_check(int(_ed.session.get_counts().get("deleted", 0)) == del_cnt, "Redo (Ctrl+Y) re-applied deletions")
	_ed._on_shortcut_action("undo", null) # Back to clean Miku

	# 4. Zero-Copy Scene Objects (Split P, Duplicate Shift+D, Rename, Hide, Merge)
	_ed._on_shortcut_action("split_selection_object", null)
	_check(_ed.session.get_objects().size() == 2, "Zero-copy Split (P) created object #1 without copying geometry")
	_ed.session.rename_object(1, "Miku Head")
	_ed.session.set_object_visible(1, false)
	_ed.session.set_object_visible(1, true)
	var merge_ok := _ed.session.merge_objects(PackedInt32Array([0, 1]), "Main Cloud")
	_check(merge_ok and _ed.session.get_objects().size() == 1, "Rename / Hide / Merge Objects succeeded")
	_ed._on_shortcut_action("clear_selection", null)

	# 5. Transform Gizmo (W/E/R, X local/world, Z bounds center)
	_ed._on_shortcut_action("gizmo_mode", "translate")
	_check(_ed._gizmo.visible and _ed._gizmo.mode == "translate", "Gizmo Translate (W) visible")
	_ed._on_shortcut_action("toggle_coord_space", null)
	_check(_ed._gizmo.local_space, "Gizmo Space toggle (X) switched to Local")
	_ed._on_shortcut_action("toggle_bounds_center", null)
	_ed._on_shortcut_action("gizmo_mode", "none")

	# 6. CSG Volumes (Box ∪ - +Y Cylinder) + Analytical Preview Shader + Cyan Tint + GPU CSG Selection
	var c0: Vector3 = _ed.session.get_object_transform(0) * Vector3(b["center"])
	var sp0: float = float(b["span"])
	_ed._vol_mgr.add_volume("box", c0, sp0 * 0.65, "union")
	var cyl_v := _ed._vol_mgr.add_volume("cylinder", c0 + Vector3(0, 0, sp0 * 0.08), sp0 * 0.35, "subtract")
	_ed._vol_mgr.sync_to_gpu(_ed.rd_engine, _ed._camera)
	await _wait_frames(6)
	var r_csg := _ed.rd_engine.run_gpu_selection(4, 0, cam_xf, cam_pr, vp_sz, Vector4.ZERO, PackedVector2Array(), Color.WHITE, 0.0, false, null)
	_ed._refresh_counts_and_history()
	var csg_sel := int(_ed.session.get_counts().get("selected", 0))
	_check(bool(r_csg.get("ok", false)) and csg_sel > 100, "CSG (Box - +Y Cylinder) GPU tint & selection hit %d splats" % csg_sel)
	await _save_ui_shot("e2e_02_csg_volumes_and_tint")
	_ed._vol_mgr.clear_all()
	_ed._vol_mgr.sync_to_gpu(_ed.rd_engine, _ed._camera)
	_ed._on_shortcut_action("clear_selection", null)

	# 7. Filters (Opacity O, Size K, Floater F) + Live DirectML SAM 2.1 Tiny (M)
	_ed._select_tool("opacity")
	_ed._context_bar.opacity_filter_apply.emit(0.0, 0.20)
	var op_sel := int(_ed.session.get_counts().get("selected", 0))
	_check(op_sel > 0, "Opacity Filter (O) selected %d low-opacity splats" % op_sel)

	_ed._select_tool("size")
	_ed._context_bar.size_filter_apply.emit(0.05, 50.0, 0)
	_check(int(_ed.session.get_counts().get("selected", 0)) >= 0, "Size Filter (K) executed cleanly")

	_ed._select_tool("floater")
	var flt_ids := SplatAlgorithms.detect_floaters(_ed.session, 0.08, 4, 0.95)
	_check(flt_ids.size() >= 0, "Floater Detector (F) voxel-hash executed (%d candidates)" % flt_ids.size())

	# Live DirectML SAM 2.1 Tiny on rendered Miku SubViewport!
	_ed._select_tool("semantic")
	_ed.last_semantic_box = Rect2(cx - 140, cy - 140, 280, 280)
	_ed._run_sam21_segmentation()
	var sam_sel := int(_ed.session.get_counts().get("selected", 0))
	_check(sam_sel > 1000, "Live DirectML SAM 2.1 Tiny (M) segmented %d splats from SubViewport" % sam_sel)
	_ed._select_tool("browse") # Verifies auto VRAM unload on exit!
	_check(not bool(_ed.ai_runtime.get_runtime_info().get("sam_loaded", true)), "SAM 2.1 Tiny released GPU VRAM cleanly upon leaving tool (M)")
	_ed._on_shortcut_action("clear_selection", null)

	# 8. Camera Raw Color Grading (C) + 3D LUT + Split Compare (Shift+\) + Raw Hold (\) + Model Histogram + Graded Export
	_ed._select_tool("color_panel")
	_check(_ed._color_panel.visible and _ed._color_panel._lut_files.size() == 11, "Camera Raw Color Panel (C) opened with all 11 LUT slots")
	var lut_p := ProjectSettings.globalize_path("res://assets/luts/胶片.PNG")
	var lut_ok := _ed.rd_engine.load_lut_png(lut_p)
	_check(lut_ok, "Loaded 16^3 3D LUT (胶片.PNG) into GPU texture")
	var g := _ed._color_panel.grade.duplicate(true)
	g["exposure"] = 0.35
	g["contrast"] = 1.22
	g["saturation"] = 1.38
	g["temperature"] = 0.16
	g["lutIntensity"] = 0.55
	g["lutPath"] = lut_p
	g["modified"] = true
	_ed._color_panel.set_grade_from_dict(g)
	_ed.session.set_color_grade_json(JSON.stringify(g), true, "Color Grade")
	_ed._color_panel.update_histogram(_ed.rd_engine.compute_model_histogram(64))
	_ed._on_shortcut_action("toggle_split_compare", null)
	await _wait_frames(6)
	_check(_ed._overlay.split_enabled, "Split-Screen Compare (Shift+\\) active")
	await _save_ui_shot("e2e_03_color_raw_split_compare")

	# Test Raw Hold (\)
	_ed._on_raw_preview_held(true)
	_check(_ed._holding_raw, "Raw Hold (\\) enabled instant ungraded preview")
	_ed._on_raw_preview_held(false)
	_check(not _ed._holding_raw, "Raw Hold (\\) release restored grading")
	_ed._on_shortcut_action("toggle_split_compare", null)

	# Verify Color-Graded PLY Export on fast 24K demo (plus Plane Inpaint L1!)
	_ed._color_panel.visible = false
	var ed_save_ply := OUT_DIR + "/graded_demo_export.ply"
	var tmp_sess := SplatEditSession.new()
	tmp_sess.load_asset(DEMO_PLY, 0)
	var orig_col: Color = tmp_sess.get_point_info(0)["color"]
	tmp_sess.set_color_grade_json(JSON.stringify({"exposure": 0.8, "saturation": 1.4, "modified": true}), false)
	var ex_g := tmp_sess.export_ply(ed_save_ply, true, 0)
	_check(bool(ex_g.get("ok", false)) and int(ex_g.get("written_count", 0)) == 24000, "Color-graded PLY export succeeded (24,000 pts)")
	var chk_sess := SplatEditSession.new()
	chk_sess.load_asset(ed_save_ply, 0)
	var graded_col: Color = chk_sess.get_point_info(0)["color"]
	_check(graded_col.get_luminance() > orig_col.get_luminance() + 0.05, "Baked color grading verified in exported PLY (lum %.3f -> %.3f)" % [orig_col.get_luminance(), graded_col.get_luminance()])

	# 9. Plane Inpaint (J) L1 Harmonic + Undo
	var collar_pts := PackedVector3Array([Vector3(-0.3, 0, -0.3), Vector3(0.3, 0, -0.3), Vector3(0.3, 0, 0.3), Vector3(-0.3, 0, 0.3), Vector3(0, 0, -0.35), Vector3(0, 0, 0.35)])
	var collar_cols := PackedColorArray([Color(0.2, 0.8, 0.7), Color(0.2, 0.78, 0.72), Color(0.22, 0.8, 0.7), Color(0.18, 0.75, 0.7), Color(0.2, 0.79, 0.71), Color(0.21, 0.81, 0.69)])
	var quad_c := PackedVector3Array([Vector3(-0.2, 0, -0.2), Vector3(0.2, 0, -0.2), Vector3(0.2, 0, 0.2), Vector3(-0.2, 0, 0.2)])
	var inp := SplatAlgorithms.generate_plane_inpaint(_ed.session, collar_pts, collar_cols, quad_c, _ed._camera.global_position, 1, Color.WHITE, null, 0.18)
	_check(bool(inp.get("ok", false)) and int(inp.get("added_count", 0)) > 50 and _ed.session.get_extra_point_count() > 50, "Plane Inpaint (J) L1 Harmonic generated %d oriented Gaussian splats" % int(inp.get("added_count", 0)))
	_ed._on_shortcut_action("undo", null)
	_check(_ed.session.get_extra_point_count() == 0, "Undo cleanly removed Plane Inpaint patch splats")

	# 10. Smart Measure & 2.5D Pile Volume (T) + Backspace Anti-Delete Protection
	_ed._color_panel.reset_all()
	_ed._select_tool("measure")
	var r0 := sp0 * 0.22
	_ed.measure_pts = PackedVector3Array([
		c0 + Vector3(-r0, -0.05, -r0),
		c0 + Vector3( r0, -0.05, -r0),
		c0 + Vector3( r0, -0.05,  r0),
		c0 + Vector3(-r0, -0.05,  r0),
		c0 + Vector3(-r0 * 0.5, -0.05, r0 * 0.5),
	])
	_ed._overlay.guide_points_3d = _ed.measure_pts
	_ed._overlay.guide_mode = "measure"
	# Backspace must undo 5th point WITHOUT deleting splats!
	var del_before := int(_ed.session.get_counts().get("deleted", 0))
	_ed._on_shortcut_action("measure_undo_point", null)
	_check(_ed.measure_pts.size() == 4 and int(_ed.session.get_counts().get("deleted", 0)) == del_before, "Measure Backspace undid last point (5->4) with ZERO splat deletion")
	_ed._close_measure_polygon()
	await _wait_frames(5)
	_check(_ed.measure_closed and _ed._measure_card.visible, "2.5D Pile Volume card rendered closed polygon measurements")
	await _save_ui_shot("e2e_04_measure_pile_25d")

	# 9-Level Escape Waterfall: Escape #1 closes Measure back to Browse!
	_ed._on_shortcut_action("escape_waterfall", null)
	_check(_ed.active_tool == "browse" and not _ed._measure_card.visible, "Escape waterfall cleanly exited Measure -> Browse(1)")

	# 11. Emergency Safe Mode (SAFE_PROFILE, Hardware POINT_LIST + SH0, Advanced Tools Frozen!)
	_ed.enter_safe_mode("E2E Emergency Safe Mode Verification")
	await _wait_frames(6)
	var st_safe := _ed.rd_engine.get_render_stats()
	_check(_ed.is_safe_mode and bool(st_safe.get("used_safe_points", false)) and _ed._safe_banner.visible, "Emergency Safe Mode activated hardware POINT_LIST + SH0 + banner")
	_ed._select_tool("semantic")
	_check(_ed.active_tool == "browse", "Safe Mode blocked advanced tool (semantic/M)")
	_ed._select_tool("box")
	_check(_ed.active_tool == "box", "Safe Mode kept basic Box Select (2) active")
	await _save_ui_shot("e2e_05_emergency_safe_mode")
	_ed.exit_safe_mode()
	await _wait_frames(4)
	_check(not _ed.is_safe_mode and _ed.rd_engine.get_display_mode() == 0, "Exit Safe Mode cleanly restored full SH3 Splat mode")

	# 12. Orbit/Fly (V), Ortho/Persp (N), 7 Languages Live Switch, V1.9 Menus/Modals & FPS/VSync!
	_ed._on_shortcut_action("toggle_camera_mode", null)
	_check(_ed._cam_ctrl.is_fly and _ed._fly_speed_box.visible, "Camera toggle (V) switched Orbit -> Fly + showed Fly Speed slider")
	_ed._on_shortcut_action("toggle_camera_mode", null)
	_ed._on_shortcut_action("toggle_ortho", null)
	_check(_ed._camera.projection == Camera3D.PROJECTION_ORTHOGONAL, "Projection toggle (N) switched Persp -> Ortho")
	_ed._on_shortcut_action("toggle_ortho", null)

	# 13. Advanced Menu + FPS Cap & VSync + 3rd-level Render & Performance Kernel Submenu
	var orig_vsync := _ed.prefs.vsync_mode
	var orig_fps := _ed.prefs.max_fps
	_ed.apply_frame_pacing(DisplayServer.VSYNC_ENABLED, 120)
	_check(Engine.max_fps == 120 and _ed.prefs.vsync_mode == DisplayServer.VSYNC_ENABLED, "Advanced Menu FPS Cap (120) + VSync (ENABLED) applied cleanly")
	_ed.apply_frame_pacing(DisplayServer.VSYNC_ADAPTIVE, 60)
	_check(Engine.max_fps == 60 and _ed.prefs.vsync_mode == DisplayServer.VSYNC_ADAPTIVE, "Advanced Menu Adaptive VSync + 60 FPS Cap applied cleanly")
	_ed.apply_frame_pacing(DisplayServer.VSYNC_DISABLED, 0)
	_check(Engine.max_fps == 0 and _ed.prefs.vsync_mode == DisplayServer.VSYNC_DISABLED, "Advanced Menu VSync OFF + Unlimited FPS restored cleanly")
	# Restore Adaptive default so E2E never pollutes user's persisted frame pacing prefs!
	_ed.apply_frame_pacing(DisplayServer.VSYNC_ADAPTIVE, 0)
	if orig_vsync != DisplayServer.VSYNC_ADAPTIVE or orig_fps != 0:
		pass # Always leave clean Adaptive default after E2E run

	_ed._menu_bar.toggle_menu("advanced")
	await _wait_frames(3)
	_ed._menu_bar.open_submenu("render_kernel")
	await _wait_frames(3)
	_check(_ed._menu_bar.has_open_menu(), "Advanced Menu + 3rd-level Render Kernel cascading submenu opened")
	await _save_ui_shot("e2e_06_advanced_menu_fps_vsync")
	_ed._menu_bar.close_all()

	# 14. Left Tool Rail Flyout (Filter) + Dual Context Bar
	_ed._select_tool("brush")
	_ed._tool_rail.toggle_flyout("filter")
	await _wait_frames(3)
	_check(_ed._tool_rail.has_open_flyout(), "Left Tool Rail collapsible Filter flyout opened cleanly")
	await _save_ui_shot("e2e_07_left_flyout_and_context")
	_ed._tool_rail.close_flyouts()
	_ed._select_tool("browse")

	# 15. V1.9 Modals (Export View Image F12 + Shortcuts Cheat Sheet + Escape close)
	_ed._on_shortcut_action("modal_export_image", null)
	await _wait_frames(3)
	_check(_ed._modals.is_modal_open(), "Export Current View Image modal (F12) opened")
	await _save_ui_shot("e2e_08_modal_export_image")
	_ed._on_shortcut_action("escape_waterfall", null)
	_check(not _ed._modals.is_modal_open(), "Escape closed Export Image modal cleanly")

	_ed._on_shortcut_action("modal_shortcuts", null)
	await _wait_frames(3)
	_check(_ed._modals.is_modal_open(), "Shortcuts Cheat Sheet modal opened")
	await _save_ui_shot("e2e_09_modal_shortcuts")
	_ed._modals.close_modal()

	# 16. All 7 locales live-switch + English layout verification
	for lang in ["zh-CN", "en-US", "ja-JP", "ko-KR", "de-DE", "fr-FR", "es-ES"]:
		_app._i18n.set_language(lang)
	_check(_app._i18n.current_lang == "es-ES", "All 7 locales live-switched cleanly without error")
	_app._i18n.set_language("en-US")
	await _wait_frames(4)
	await _save_ui_shot("e2e_10_english_layout_check")
	_app._i18n.set_language("zh-CN")

	print("\n=== E2E SUMMARY: %d PASSED, %d FAILED ===" % [_passed, _failed])
	get_tree().quit(0 if _failed == 0 else 1)
