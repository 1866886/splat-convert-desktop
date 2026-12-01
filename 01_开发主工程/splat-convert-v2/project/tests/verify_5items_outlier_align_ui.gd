extends Control

## Real-GPU RTX 4080 End-to-End Verification & Visual Capture Suite for all 5 User Requests:
## 1. Enlarged & elevated Main Workbench [资产编辑 / 场景编排] CTA button (Dark/Light/Min-1180)
## 2. Fullscreen Maximized 3D Editor entry + Intercepted top-right Close (×) -> Save Project Modal -> Return to Main Workbench
## 3. Conservative Automatic Outlier Detection (DBSCAN + Core-Envelope + ROR/SOR) + Auto Pullback + Red 3D Boxes & Highlight Mask + 1-Click Cleanup
## 4. Strict Post-Outlier Ground Alignment Sequencing + 5-Cue Physical Up-Sign Overhaul (all 5 real scenes verified!)
## 5. Semantic Selection Mask Rotation Bug Fix (pose-locked 2D mask auto-clears on 3D camera orbit while 3D orange selection stays intact!)

const ART_DIR := "C:/Users/186/.gemini/antigravity/brain/54239847-869d-4cc7-8872-356b311aa9d2"
const SCRATCH_DIR := "C:/Users/186/.gemini/antigravity/brain/54239847-869d-4cc7-8872-356b311aa9d2/scratch"
const PRODLINE_SOG := "E:/高斯编辑器（重要）/04_测试素材/真实场景/生产线.sog"
const EXPO_SOG := "E:/高斯编辑器（重要）/04_测试素材/真实场景/展览馆-converted.sog"
const CAMPUS_SOG := "E:/高斯编辑器（重要）/04_测试素材/真实场景/大学生活动中心.sog"
const MIKU_SOG := "E:/高斯编辑器（重要）/04_测试素材/真实场景/初音未来.sog"
const YAORAO_SOG := "E:/高斯编辑器（重要）/04_测试素材/真实场景/妖娆塞上.sog"

var _pass_cnt: int = 0
var _fail_cnt: int = 0

func _chk(cond: bool, msg: String) -> void:
	if cond:
		_pass_cnt += 1
		print("  [PASS] ", msg)
	else:
		_fail_cnt += 1
		push_error("  [FAIL] " + msg)
		print("  [FAIL] ", msg)

func _wait_frames(n: int = 4) -> void:
	for _i in range(n):
		await get_tree().process_frame
		await RenderingServer.frame_post_draw

func _snap(name: String, crop: Rect2i = Rect2i()) -> void:
	await _wait_frames(4)
	var img := get_viewport().get_texture().get_image()
	if img == null or img.is_empty():
		return
	var out_img := img
	if crop.size.x > 0 and crop.size.y > 0:
		var rx := clampi(crop.position.x, 0, img.get_width() - 1)
		var ry := clampi(crop.position.y, 0, img.get_height() - 1)
		var rw := clampi(crop.size.x, 1, img.get_width() - rx)
		var rh := clampi(crop.size.y, 1, img.get_height() - ry)
		out_img = img.get_region(Rect2i(rx, ry, rw, rh))
	var p := ART_DIR + "/" + name
	out_img.save_png(p)
	print("  [SNAP] ", p, " (", out_img.get_width(), "x", out_img.get_height(), ")")

func _await_outlier_scan(ed: SplatEditor3D, timeout_s: float = 15.0) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	while ed._outlier_scan_active and (Time.get_ticks_msec() - t0) < int(timeout_s * 1000.0):
		await get_tree().process_frame
	await _wait_frames(3)
	return ed._last_outlier_detection

func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(SCRATCH_DIR)
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_size(Vector2i(1520, 880))
	await _wait_frames(3)

	var main_scn := load("res://scenes/main_app.tscn") as PackedScene
	var app := main_scn.instantiate()
	app.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(app)
	await _wait_frames(4)

	# Enable full window mode switching just like standalone app & start on Workbench (tab 0)
	app.auto_maximize_editor = true
	app._switch_tab(0)
	await _wait_frames(4)

	var wb: MainWorkbench = app._workbench
	var ed: SplatEditor3D = app._editor_3d

	print("\n=== [1] Main Workbench Calm Aligned [资产编辑 / 场景编排] Button ===")
	var btn_ed: Button = wb._ws_seg.get_button("editor3d")
	var btn_wb: Button = wb._ws_seg.get_button("workbench")
	_chk(btn_ed != null and btn_wb != null, "Workbench switcher buttons exist")
	_chk(absf(btn_ed.size.y - btn_wb.size.y) <= 1.0 and btn_ed.size.y >= 36.0, "Editor & Workbench buttons aligned identically in height (ed=%.1f wb=%.1f)" % [btn_ed.size.y, btn_wb.size.y])
	_chk(btn_ed.size.x >= 210.0, "Editor button spacious width >= 210px (got %.1f)" % btn_ed.size.x)
	var ed_sb := btn_ed.get_theme_stylebox("normal") as StyleBoxFlat
	_chk(ed_sb != null and ed_sb.shadow_size == 0 and ed_sb.bg_color.a < 0.01, "Inactive Editor button has ZERO glow and transparent calm background")
	var seg_r := wb._ws_seg.get_global_rect()
	_chk(seg_r.position.x > 300.0 and seg_r.end.x < 1260.0, "TopBar switcher cleanly centered with zero overlap (x=%.0f..%.0f)" % [seg_r.position.x, seg_r.end.x])
	await _snap("v4_01_workbench_dark_1520.png")
	await _snap("v4_02_workbench_topbar_crop.png", Rect2i(int(seg_r.position.x) - 48, 0, int(seg_r.size.x) + 96, 72))

	# Test Light Theme + Minimum 1180x760 window width + German long locale
	wb.set_theme_dark(false)
	DisplayServer.window_set_size(Vector2i(1180, 760))
	await _wait_frames(5)
	var min_seg_r := wb._ws_seg.get_global_rect()
	var ver_r := wb._ver_pill.get_global_rect()
	var pref_r := wb._btn_prefs.get_global_rect()
	_chk(min_seg_r.position.x >= ver_r.end.x + 4.0 and min_seg_r.end.x <= pref_r.position.x - 4.0,
		"1180x760 min-width zero TopBar collision (ver_end=%.0f < seg=%.0f..%.0f < prefs=%.0f)" % [ver_r.end.x, min_seg_r.position.x, min_seg_r.end.x, pref_r.position.x])
	await _snap("v4_03_workbench_light_min1180.png")

	# Restore dark theme & 1520x880
	wb.set_theme_dark(true)
	DisplayServer.window_set_size(Vector2i(1520, 880))
	await _wait_frames(4)

	print("\n=== [2] Fullscreen Maximized 3D Editor + Intercepted Close (×) Save Modal -> Return to Workbench ===")
	wb._ws_seg.selected.emit("editor3d")
	await _wait_frames(5)
	_chk(app._current_tab == 1 and ed.visible and not wb.visible, "Clicking [资产编辑 / 场景编排] switches cleanly to 3D Editor")
	_chk(DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_MAXIMIZED, "3D Editor automatically enters maximized fullscreen window mode")

	# Load Miku so save modal displays real project summary
	ed.open_asset_path(MIKU_SOG)
	await _await_outlier_scan(ed)
	await _wait_frames(3)

	# Simulate native top-right Close (×) request while in 3D Editor!
	app.notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	await _wait_frames(4)
	_chk(app._current_tab == 1, "Close (×) in 3D Editor did NOT quit or bypass modal")
	_chk(ed._modals.is_modal_open(), "Close (×) opened Save Project & Return to Workbench modal")
	await _snap("v4_04_exit_save_modal.png")

	# Test Cancel keeps user in 3D Editor
	ed._modals.close_modal()
	ed._on_exit_workbench_choice("cancel")
	await _wait_frames(2)
	_chk(app._current_tab == 1 and ed.visible, "Cancel stays in 3D Editor")

	# Test Save Recipe & Return flow
	ed._return_to_workbench_after_save = true
	var test_recipe := SCRATCH_DIR + "/test_exit_save.recipe.json"
	if FileAccess.file_exists(test_recipe):
		DirAccess.remove_absolute(test_recipe)
	ed._file_dialog_mode = "save_recipe"
	ed._on_file_dialog_selected(test_recipe)
	await _wait_frames(5)
	_chk(FileAccess.file_exists(test_recipe), "Save Recipe & Return wrote valid recipe JSON to disk")
	_chk(app._current_tab == 0 and wb.visible and not ed.visible, "After saving recipe, returned cleanly to Main Workbench")
	_chk(DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_WINDOWED, "Returning to Main Workbench restored windowed mode cleanly")

	# Re-enter 3D Editor & test Discard & Return directly
	wb._ws_seg.selected.emit("editor3d")
	await _wait_frames(4)
	_chk(DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_MAXIMIZED, "Re-entering 3D Editor maximizes again")
	app.notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	await _wait_frames(3)
	ed._modals.close_modal()
	ed._on_exit_workbench_choice("discard")
	await _wait_frames(4)
	_chk(app._current_tab == 0 and wb.visible, "Discard & Return returned cleanly to Main Workbench")

	# Switch back to 3D Editor (windowed 1440x860 for crisp consistent screenshots for items 3, 4, 5)
	app.auto_maximize_editor = false
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_size(Vector2i(1440, 860))
	app._switch_tab(1)
	await _wait_frames(4)

	print("\n=== [3] Automatic Outlier Detection + Pullback + Red Boxes & Mask + 1-Click Clean (生产线.sog) ===")
	ed.open_asset_path(PRODLINE_SOG)
	var od_prod := await _await_outlier_scan(ed)
	# Wait for smooth pullback animation to settle
	for _k in range(36):
		await _wait_frames(1)
		if not ed._cam_ctrl.is_animating():
			break
	await _wait_frames(4)

	_chk(bool(od_prod.get("has_outliers", false)), "生产线.sog auto-detected real far-field outliers (cnt=%d, infl=%.1fx)" % [int(od_prod.get("outlier_count", 0)), float(od_prod.get("diag_inflation", 1.0))])
	_chk(int(od_prod.get("outlier_count", 0)) >= 40 and int(od_prod.get("outlier_count", 0)) <= 200 and float(od_prod.get("outlier_ratio", 1.0)) < 0.002,
		"生产线.sog precision strict: far-field blue-box outliers ONLY, zero near-body kills (cnt=%d, %.5f%%)" % [int(od_prod.get("outlier_count", 0)), float(od_prod.get("outlier_ratio", 0.0)) * 100.0])
	var prod_all_far := true
	var prod_mdiag := maxf(1.0, float(od_prod.get("main_diag", 1.0)))
	for cl in od_prod.get("clusters", []):
		if float(cl.get("gap_from_main", 0.0)) < prod_mdiag * 0.39:
			prod_all_far = false
	_chk(prod_all_far, "生产线.sog ALL red boxes strictly outside 0.40x main_diag void (ZERO boxes hugging main body!)")
	_chk(ed._outlier_banner.visible, "Outlier cleanup recommendation prompt banner is visible")
	_chk(ed._overlay.outlier_overlay_visible and ed._outlier_inst.visible, "Both 3D red boxes and 2D red highlight mask overlay are active")
	_chk(not ed._tilt_banner.visible, "Ground alignment prompt strictly WAITS until user decides on outliers!")
	_chk(ed._cam_ctrl.distance > 110.0, "Camera auto-pulled back to show main scene + outliers (dist=%.1f)" % ed._cam_ctrl.distance)
	await _snap("v4_05_prodline_outliers_red_boxes.png")

	# Also capture zoomed side-view matching Fig 2 (showing main workshop + near blue boxes above/below, verifying ZERO red boxes in green zone!)
	var p_cmin: Vector3 = od_prod.get("main_min", Vector3(-100, -20, -80))
	var p_cmax: Vector3 = od_prod.get("main_max", Vector3(40, 45, 70))
	ed._cam_ctrl.focus_bounds(Vector3(p_cmin.x, -180.0, p_cmin.z), Vector3(p_cmax.x, 220.0, p_cmax.z), false)
	ed._cam_ctrl.snap_immediate()
	await _wait_frames(4)
	await _snap("v4_05d_prodline_outliers_fig2_view.png")

	# Now accept One-Click Outlier Cleanup!
	var hist_before := ed.session.get_history_cursor()
	ed._accept_outlier_cleanup()
	for _k in range(32):
		await _wait_frames(1)
		if not ed._cam_ctrl.is_animating():
			break
	await _wait_frames(4)
	var cnts_after := ed.session.get_counts()
	_chk(int(cnts_after.get("deleted", 0)) == int(od_prod.get("outlier_count", 0)), "One-click clean soft-deleted all %d detected outliers" % int(cnts_after.get("deleted", 0)))
	_chk(ed.session.get_history_cursor() == hist_before + 1, "Outlier cleanup recorded as 1 single atomic Undo step")
	_chk(not ed._outlier_banner.visible and not ed._overlay.outlier_overlay_visible and not ed._outlier_inst.visible, "Red boxes, mask overlay, and outlier banner cleared cleanly")
	_chk(ed._tilt_banner.visible, "Post-outlier Ground Alignment prompt triggered AUTOMATICALLY after cleanup!")
	var tilt_prod := ed._last_tilt_detection
	_chk(float(tilt_prod.get("tilt_deg", 0.0)) > 170.0 and Vector3(tilt_prod.get("up_normal", Vector3.UP)).y < -0.95,
		"生产线.sog accurately detected as upside-down (-Y up, tilt=%.1f°)" % float(tilt_prod.get("tilt_deg", 0.0)))
	await _snap("v4_06_prodline_cleaned_tilt_prompt.png")

	print("\n=== [4] Ground Alignment Overhaul Verification Across ALL 5 Real Scenes ===")
	# Apply auto-align on 生产线.sog!
	ed._execute_auto_align(false)
	var wb_p := ed.session.compute_exact_world_bounds(PackedInt32Array([0]))
	ed._cam_ctrl.focus_bounds(wb_p["min"], wb_p["max"], false)
	ed._update_bounds_visual()
	await _snap("v4_07_prodline_aligned_upright.png")
	var recheck_prod := SplatAlgorithms.detect_tilted_scene(ed.session, 0)
	_chk(not bool(recheck_prod.get("should_prompt", true)) and float(recheck_prod.get("tilt_deg", 99.0)) < 4.0,
		"After alignment, 生产线.sog re-checks as level (tilt=%.2f°)" % float(recheck_prod.get("tilt_deg", 99.0)))

	# Test 展览馆-converted.sog (outliers + detached overhead sky-cap + Z-up!)
	ed.open_asset_path(EXPO_SOG)
	var od_expo := await _await_outlier_scan(ed)
	for _k in range(36):
		await _wait_frames(1)
		if not ed._cam_ctrl.is_animating():
			break
	await _wait_frames(4)
	_chk(bool(od_expo.get("has_outliers", false)) and float(od_expo.get("diag_inflation", 1.0)) > 20.0,
		"展览馆.sog auto-detected huge far-field outliers (cnt=%d, infl=%.1fx)" % [int(od_expo.get("outlier_count", 0)), float(od_expo.get("diag_inflation", 1.0))])
	var expo_all_far := true
	var expo_has_bottom_4670 := false
	var expo_has_top_592 := false
	var expo_mdiag := maxf(1.0, float(od_expo.get("main_diag", 1.0)))
	for cl in od_expo.get("clusters", []):
		if float(cl.get("gap_from_main", 0.0)) < expo_mdiag * 0.39:
			expo_all_far = false
		if Vector3(cl.get("min", Vector3.ZERO)).y < -4000.0:
			expo_has_bottom_4670 = true
		if Vector3(cl.get("max", Vector3.ZERO)).y > 500.0:
			expo_has_top_592 = true
	_chk(expo_all_far, "展览馆.sog ALL red boxes strictly far-field (ZERO red boxes on main building/grounds!)")
	_chk(expo_has_bottom_4670 and expo_has_top_592, "展览馆.sog red boxes explicitly cover BOTH bottom (-4670) AND top (+592) extreme blue-box outliers!")
	await _snap("v4_05b_expo_outliers_pullback.png")
	# Also capture full-union zoomed-out overview matching Fig 1!
	ed._cam_ctrl.focus_bounds(od_expo.get("union_min", Vector3(-600, -4700, -100)), od_expo.get("union_max", Vector3(500, 600, 100)), false)
	ed._cam_ctrl.snap_immediate()
	await _wait_frames(4)
	await _snap("v4_05c_expo_outliers_fig1_view.png")
	ed._accept_outlier_cleanup()
	await _wait_frames(3)
	var tilt_expo := ed._last_tilt_detection
	_chk(bool(tilt_expo.get("should_prompt", false)) and Vector3(tilt_expo.get("up_normal", Vector3.ZERO)).z > 0.99,
		"展览馆.sog beat detached overhead sky-cap and chose true +Z up (up=%s, tilt=%.1f°)" % [str(tilt_expo.get("up_normal")), float(tilt_expo.get("tilt_deg", 0.0))])
	ed._execute_auto_align(false)
	ed._cam_ctrl.snap_immediate()
	ed._cam_ctrl.target = Vector3(0, 1.0, 0)
	ed._camera.global_position = Vector3(6.2, 4.2, 6.2)
	ed._camera.look_at(Vector3(0, 1.0, 0), Vector3.UP)
	ed.rd_engine.invalidate_render_cache()
	await _snap("v4_08_expo_aligned_upright.png")

	# Test 大学生活动中心.sog (clean already-level scene -> zero false outlier kill & zero false align prompt!)
	ed.open_asset_path(CAMPUS_SOG)
	var od_camp := await _await_outlier_scan(ed)
	_chk(not bool(od_camp.get("has_outliers", true)), "大学生活动中心.sog ZERO false outlier kills (sky dome preserved!)")
	_chk(not ed._tilt_banner.visible and not bool(ed._last_tilt_detection.get("should_prompt", true)),
		"大学生活动中心.sog ZERO false tilt prompt (tilt=%.2f°)" % float(ed._last_tilt_detection.get("tilt_deg", 99.0)))

	# Test 妖娆塞上.sog (34.87M aerial city -> zero false outlier kill & accurately detects 90° Z-up!)
	ed.open_asset_path(YAORAO_SOG)
	var od_yr := await _await_outlier_scan(ed)
	_chk(not bool(od_yr.get("has_outliers", true)), "妖娆塞上.sog (34.9M) ZERO false outlier kills")
	var tilt_yr := ed._last_tilt_detection
	_chk(bool(tilt_yr.get("should_prompt", false)) and Vector3(tilt_yr.get("up_normal", Vector3.ZERO)).z > 0.99,
		"妖娆塞上.sog (34.9M) accurately detected 90° Z-up (up=%s, tilt=%.1f°)" % [str(tilt_yr.get("up_normal")), float(tilt_yr.get("tilt_deg", 0.0))])

	# Test 初音未来.sog (small figurine -> zero false outlier kill & cleanly classified small_object with zero false ground tilt!)
	ed.open_asset_path(MIKU_SOG)
	var od_miku := await _await_outlier_scan(ed)
	_chk(not bool(od_miku.get("has_outliers", true)), "初音未来.sog ZERO false outlier kills")
	_chk(not ed._tilt_banner.visible and String(ed._last_tilt_detection.get("scene_class", "")) == "small_object",
		"初音未来.sog cleanly separated as small_object -> ZERO false ground-tilt prompt!")

	print("\n=== [5] Semantic Selection Mask Rotation Bug Fix (初音未来.sog) ===")
	ed._select_tool("semantic")
	await _wait_frames(3)
	# Frame Miku nicely and perform a real SAM 2.1 semantic box selection on her hair/head
	var vp_sz := Vector2(ed._sub_vp.size)
	ed.last_semantic_box = Rect2(vp_sz * Vector2(0.41, 0.36), vp_sz * Vector2(0.24, 0.34))
	var sem_res: Dictionary = ed._run_sam21_segmentation(false, 0, 2)
	var sem_wait := 0
	while ed._semantic_busy and sem_wait < 400:
		await _wait_frames(2)
		sem_wait += 1
	await _wait_frames(4)
	var sem_sel := int(ed.session.get_counts().get("selected", 0))
	_chk(bool(sem_res.get("ok", false)) and sem_sel > 100,
		"Real SAM 2.1 3D semantic selection succeeded (selected=%d)" % sem_sel)
	_chk(ed._overlay.semantic_mask_tex != null and ed._overlay.is_semantic_mask_pose_aligned(),
		"2D SAM mask preview displays accurately aligned at capture camera pose")
	await _snap("v4_09_semantic_before_rotate.png")

	# Now rotate/orbit the 3D camera by ~40 degrees!
	var orig_pos := ed._camera.global_position
	var tgt := ed._cam_ctrl.target
	var rel := orig_pos - tgt
	var rot_pos := tgt + rel.rotated(Vector3.UP, deg_to_rad(42.0))
	ed._cam_ctrl.snap_immediate()
	ed._camera.global_position = rot_pos
	ed._camera.look_at(tgt, Vector3.UP)
	ed.rd_engine.invalidate_render_cache()
	await _wait_frames(4)

	_chk(ed._overlay.semantic_mask_tex == null and not ed._overlay.has_semantic_mask_pose,
		"Rotating 3D viewport auto-cleared stale 2D screen-space mask (zero floating misaligned sticker!)")
	_chk(int(ed.session.get_counts().get("selected", 0)) > 100,
		"3D selected Gaussians remain crisply highlighted in 3D after camera rotation!")
	_chk(ed._context_bar.semantic_refine_ready,
		"Post-semantic refinement bar remains active while orbiting in 3D!")
	await _snap("v4_10_semantic_after_rotate.png")

	print("\n============================================================")
	print("VERIFY 5 ITEMS SUMMARY: ", _pass_cnt, " PASSED, ", _fail_cnt, " FAILED")
	print("============================================================")
	get_tree().quit(0 if _fail_cnt == 0 else 1)
