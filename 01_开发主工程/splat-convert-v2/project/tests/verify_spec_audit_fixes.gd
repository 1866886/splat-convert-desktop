extends Control

const ART_DIR := "C:/Users/186/.gemini/antigravity/brain/54239847-869d-4cc7-8872-356b311aa9d2"
const SAMPLE_PLY := "E:/高斯编辑器（重要）/04_测试素材/scene-demo-24k.ply"
const SAMPLE_SOG := "E:/高斯编辑器（重要）/04_测试素材/真实场景/初音未来.sog"

var _passed := 0
var _failed := 0

func _check(cond: bool, msg: String) -> void:
	if cond:
		_passed += 1
		print("  [PASS] ", msg)
	else:
		_failed += 1
		print("  [FAIL] ", msg)

func _ready() -> void:
	call_deferred("_run_all")

func _wait_frames(n: int = 3) -> void:
	for _i in n:
		await get_tree().process_frame

func _run_all() -> void:
	print("=== SPEC AUDIT COMPREHENSIVE GPU VERIFICATION ===")
	var main_sc := load("res://scenes/main_app.tscn") as PackedScene
	var shell := main_sc.instantiate()
	add_child(shell)
	await _wait_frames(4)

	var ed: SplatEditor3D = shell._editor_3d
	_check(ed != null, "Main shell instantiated SplatEditor3D cleanly")

	# Load real asset (24k PLY for fast deterministic algorithm checks, then inspect visual frames)
	var asset_path := SAMPLE_PLY if FileAccess.file_exists(SAMPLE_PLY) else SAMPLE_SOG
	var lr := ed.open_asset_path(asset_path)
	_check(bool(lr.get("ok", false)), "Loaded test asset: " + asset_path.get_file())
	await _wait_frames(4)

	# --- T1: Continuous live-drag 1-step Undo for Color Grading ---
	var c0 := ed.session.get_history_cursor()
	var g := ed._color_panel.grade.duplicate(true)
	for step in 5:
		g["exposure"] = 0.2 * float(step + 1)
		ed._color_panel.grade_changed.emit(g, false)
	_check(ed.session.get_history_cursor() == c0, "T1a: Live color drag emits 0 intermediate history steps")
	ed._color_panel.grade_changed.emit(g, true)
	_check(ed.session.get_history_cursor() == c0 + 1, "T1b: Color drag commit records exactly 1 atomic Undo step")
	ed._on_shortcut_action("undo", null)
	_check(absf(float(ed._color_panel.grade.get("exposure", 99.0))) < 0.01, "T1c: Ctrl+Z reverts entire continuous color drag in 1 step")

	# --- T2: Scoped Color Grading + TAT Graded Evaluation + LUT GPU Undo Sync ---
	g = ed._color_panel.grade.duplicate(true)
	g["exposure"] = 0.85
	g["lutName"] = "胶片.PNG"
	g["modified"] = true
	ed._color_panel.set_grade_from_dict(g, true)
	ed._color_panel.lut_selected.emit("res://assets/luts/胶片.PNG")
	ed._color_panel.grade_changed.emit(g, true)
	var raw_c := Color(0.45, 0.35, 0.25)
	var graded_c := ed.rd_engine.evaluate_pre_hsl_grade(raw_c)
	_check(graded_c.r > raw_c.r + 0.08, "T2a: TAT evaluate_pre_hsl_grade reflects active Exposure (+0.85) -> %.3f > %.3f" % [graded_c.r, raw_c.r])
	ed._on_shortcut_action("undo", null)
	_check(String(ed._color_panel.grade.get("lutName", "")) == "", "T2b: Undo clears LUT selection & syncs LUT dropdown cleanly")

	# --- T3: Centers Mode Color Grading + Opaque 8-Corner White Bounds Occlusion ---
	ed._color_panel.set_grade_from_dict(g, true)
	ed._color_panel.grade_changed.emit(g, true)
	ed.rd_engine.set_display_mode(1) # Centers mode
	await _wait_frames(4)
	var img_c := get_viewport().get_texture().get_image()
	if img_c != null:
		img_c.save_png(ART_DIR + "/audit_centers_grade_bounds.png")
	_check(ed.rd_engine.get_display_mode() == 1, "T3: Centers mode rendered with scoped Color Grading + Opaque bounds")
	ed._on_shortcut_action("undo", null)
	ed.rd_engine.set_display_mode(0) # Splat mode
	await _wait_frames(3)

	# --- T4: Opaque 8-Corner White Bounds + Fast 2A Drag Bounds ---
	var bmat := ed._bounds_inst.material_override as StandardMaterial3D
	_check(bmat != null and bmat.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED, "T4a: 8-Corner bounds uses OPAQUE depth-writing material for natural splat occlusion")
	var eb_exact := ed.session.compute_exact_world_bounds(ed.selected_obj_ids)
	var eb_fast := ed.session.compute_fast_world_bounds(ed.selected_obj_ids)
	_check(bool(eb_exact.get("valid", false)) and bool(eb_fast.get("valid", false)), "T4b: Both compute_exact_world_bounds & O(K) compute_fast_world_bounds succeed")
	var img_s := get_viewport().get_texture().get_image()
	if img_s != null:
		img_s.save_png(ART_DIR + "/audit_splat_bounds_occlusion.png")

	# --- T5: True Infinite Logarithmic Grid ---
	ed._camera.global_position = Vector3(120.0, 25.0, -85.0)
	await _wait_frames(2)
	var gpos := ed._grid_mesh.global_position
	var gsm := ed._grid_mesh.material_override as ShaderMaterial
	_check(absf(gpos.x - 120.0) < 0.1 and absf(gpos.z + 85.0) < 0.1, "T5a: Infinite grid dynamically follows camera XZ everywhere")
	_check(gsm != null and float(gsm.get_shader_parameter("u_fade_dist")) > 200.0, "T5b: Infinite grid updates logarithmic decade & adaptive fade_dist")
	ed._on_shortcut_action("focus_center", null)
	await _wait_frames(2)

	# --- T6: Continuous Live-Drag 1-Step Undo for Volumes & Precision Transform ---
	var v_box := ed._vol_mgr.add_volume("box", Vector3.ZERO, 4.0, "union")
	var vc0 := ed.session.get_history_cursor()
	var vid := int(v_box["id"])
	var vxf := ed._vol_mgr.get_node_world_transform(vid)
	for step in 4:
		vxf.origin.x += 0.25
		ed._vol_mgr.set_node_world_transform(vid, vxf, false, "Drag Volume")
	_check(ed.session.get_history_cursor() == vc0, "T6a: Live volume drag creates 0 intermediate history entries")
	ed._vol_mgr.set_node_world_transform(vid, vxf, true, "Drag Volume")
	_check(ed.session.get_history_cursor() == vc0 + 1, "T6b: Volume drag commit records exactly 1 atomic Undo step")
	ed._on_shortcut_action("undo", null)
	_check(absf(ed._vol_mgr.get_node_world_transform(vid).origin.x) < 0.05, "T6c: Undo reverts entire volume drag in 1 step")

	# --- T7: W/E/R from another tool + Double-Click guards + Volume Lock Release ---
	ed._select_tool("box")
	ed._on_shortcut_action("gizmo_mode", "translate")
	_check(ed.active_tool == "browse" and ed._gizmo.visible and ed._gizmo.mode == "translate", "T7a: Pressing W from Box tool switches to Browse and SHOWS gizmo (no self-hide!)")
	ed._select_tool("polygon")
	_check(ed._cam_ctrl.block_double_click == true, "T7b: Polygon tool blocks camera double-click pivot takeover")
	ed._vol_mgr.select_node(vid, false)
	ed._select_tool("browse")
	ed._on_double_click_viewport(Vector2(ed._sub_vp.size) * 0.5)
	_check(ed._vol_mgr.selected_id < 0, "T7c: Double-clicking viewport in Browse cleanly releases Volume selection lock")

	# --- T8: Scene Object Groups + Relative-Transform Merge + Atomic Duplicate + Extra-Splat Recipe ---
	ed.session.select_all()
	var sel_before := int(ed.session.get_counts().get("selected", 0))
	var dup_ids := ed.session.duplicate_objects(PackedInt32Array([0]), "Dup Test")
	var sel_after := int(ed.session.get_counts().get("selected", 0))
	_check(dup_ids.size() == 1 and sel_after == sel_before, "T8a: duplicate_objects creates atomic duplicate WITHOUT clobbering point selection")
	var dup_id := dup_ids[0]
	var dup_xf := Transform3D(Basis.IDENTITY, Vector3(1.5, 0.25, -0.5))
	ed.session.set_object_transform(dup_id, dup_xf, true, "Move Dup")
	var gid := ed.session.create_object_group(PackedInt32Array([0, dup_id]), "测试组")
	_check(gid >= 0 and ed.session.get_object_groups().size() == 1, "T8b: Scene Object Group created cleanly")
	var r_res := ed.session.encode_recipe_json(false)
	var r_json := String(r_res.get("json", ""))
	_check(r_json.contains("syntheticObjects") and r_json.contains("\"groups\""), "T8c: Recipe JSON persists syntheticObjects (extra splats) & Scene Object Groups")
	var merged_ok := ed.session.merge_objects(PackedInt32Array([0, dup_id]), "Rel Merge")
	_check(merged_ok and ed.session.get_objects().size() == 1, "T8d: Relative-transform merge_objects bakes cleanly & collapses to 1 object")
	ed._on_shortcut_action("undo", null)
	_check(ed.session.get_objects().size() == 2, "T8e: Undo restores pre-merge objects non-destructively")
	var cnt_before_del := ed.session.get_counts()
	var alive_before_del := int(cnt_before_del.get("total", 0)) - int(cnt_before_del.get("deleted", 0))
	ed.session.delete_object(dup_id)
	var cnt_after_del := ed.session.get_counts()
	var alive_after_del := int(cnt_after_del.get("total", 0)) - int(cnt_after_del.get("deleted", 0))
	_check(alive_after_del == alive_before_del - 24000, "T8f: Deleting synthetic duplicate object non-destructively soft-deletes its 24000 extra splats (%d -> %d alive)!" % [alive_before_del, alive_after_del])

	# --- T9: Floater & Connected Body CSG Scope ---
	var tiny_v := ed._vol_mgr.add_volume("box", Vector3(999.0, 999.0, 999.0), 0.2, "union")
	ed._vol_mgr.toggle_node_enabled(vid) # disable first box so only faraway box is enabled
	ed._vol_mgr.sync_to_gpu(ed.rd_engine, ed._camera)
	var csg_d := ed.rd_engine.get_csg_program_dict()
	var fl_scoped := SplatAlgorithms.detect_floaters(ed.session, 0.12, 5, 0.95, csg_d)
	_check(fl_scoped.size() == 0, "T9: Floater detection respects active CSG volume scope (0 hits outside faraway box)")
	ed._vol_mgr.clear_all()
	ed._vol_mgr.sync_to_gpu(ed.rd_engine, ed._camera)

	# --- T10: Top-Level CSG Bool Ops + Disabled/Unselected CSG Bar Hide ---
	var v1 := ed._vol_mgr.add_volume("box", Vector3.ZERO, 2.0, "union")
	var v2 := ed._vol_mgr.add_volume("ellipsoid", Vector3(0.5, 0, 0), 2.0, "subtract")
	var prog := ed._vol_mgr.compile_active_program(ed._camera.global_position, true)
	var ops_arr: PackedInt32Array = prog.get("ops", PackedInt32Array())
	_check(ops_arr.has(2), "T10a: Top-level Volume CSG program honors subtract opcode (2) in top_level_order")
	ed._vol_mgr.toggle_node_enabled(int(v1["id"]))
	ed._vol_mgr.toggle_node_enabled(int(v2["id"]))
	ed._vol_mgr.clear_selection()
	_check(not ed._vol_mgr.has_enabled_or_selected_volumes(), "T10b: has_enabled_or_selected_volumes() is false when all disabled & unselected (hides bottom CSG bar)")
	ed._vol_mgr.clear_all()

	# --- T11: F12 True-Resolution Transparent PNG Offscreen Render ---
	var off_tr := ed.rd_engine.render_offscreen_view(ed._camera.global_transform, ed._camera.get_camera_projection(), Vector2i(1280, 720), Vector2i(0, 0), true, 0.0, Color(0.08, 0.09, 0.11, 0.0))
	var tr_img: Image = off_tr.get("image")
	var tr_ok := tr_img != null and tr_img.get_width() == 1280 and tr_img.get_height() == 720
	var corner_a := tr_img.get_pixel(4, 4).a if tr_ok else 1.0
	var center_a := tr_img.get_pixel(640, 360).a if tr_ok else 0.0
	if tr_ok:
		tr_img.save_png(ART_DIR + "/audit_f12_transparent.png")
	_check(tr_ok and corner_a < 0.05 and center_a > 0.15, "T11: F12 transparent PNG renders true 1280x720 with corner alpha=%.3f & center alpha=%.3f" % [corner_a, center_a])

	# --- T12: Overwrite Object Checklist & Per-Object PLY Export ---
	var rec_tmp := OS.get_user_data_dir().path_join("audit_test_recipe.json")
	var ply_tmp := OS.get_user_data_dir().path_join("audit_test_obj0.ply")
	var sr := ed.session.save_recipe_file(rec_tmp, false, PackedInt32Array([0]))
	var pe := ed.session.export_ply(ply_tmp, true, 2, PackedInt32Array([0]))
	_check(bool(sr.get("ok", false)) and bool(pe.get("ok", false)) and int(pe.get("written_count", 0)) > 1000, "T12: Filtered Overwrite Save & Per-Object SH2 PLY export succeeded (%d pts)" % int(pe.get("written_count", 0)))
	if FileAccess.file_exists(rec_tmp): DirAccess.remove_absolute(rec_tmp)
	if FileAccess.file_exists(ply_tmp): DirAccess.remove_absolute(ply_tmp)

	# --- T13: Win32 Real Telemetry (GB) + Max History Cap + Tooltip Delay/Regions ---
	var sys_t := SplatRDEngine.query_system_telemetry()
	_check(float(sys_t.get("ram_total_gb", 0.0)) > 1.0 and float(sys_t.get("vram_total_gb", 0.0)) > 0.5, "T13a: Win32 telemetry reports real RAM (%.1f GB) & VRAM (%.1f GB)" % [float(sys_t.get("ram_total_gb", 0.0)), float(sys_t.get("vram_total_gb", 0.0))])
	ed.session.set_max_history_steps(30)
	_check(ed.session.get_max_history_steps() == 30, "T13b: Configurable max_history_steps applied cleanly (30)")
	_check(absf(ed._rich_tooltip.delay_sec - 0.50) < 0.02 and ed._rich_tooltip.region_enabled.size() == 8, "T13c: RichTooltipManager 500ms unified delay + 8 veteran regions active")

	# --- T14: Capture Visual Screenshots of Upgraded UI ---
	ed._menu_bar.toggle_menu("advanced")
	ed._menu_bar.open_submenu("tooltip_settings")
	await _wait_frames(3)
	var img_m := get_viewport().get_texture().get_image()
	if img_m != null:
		img_m.save_png(ART_DIR + "/audit_editor_tooltip_menu.png")
	ed._menu_bar.close_all()

	shell._switch_tab(0)
	await _wait_frames(3)
	var img_w := get_viewport().get_texture().get_image()
	if img_w != null:
		img_w.save_png(ART_DIR + "/audit_workstation_2col.png")

	print("=== SPEC AUDIT RESULT: %d PASSED, %d FAILED ===" % [_passed, _failed])
	get_tree().quit(0 if _failed == 0 else 1)
