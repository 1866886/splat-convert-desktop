extends Control

const MAIN_APP := preload("res://scenes/main_app.tscn")
const ASSET_SCENE := "E:/高斯编辑器（重要）/04_测试素材/真实场景/展览馆-converted.sog"
const ASSET_PROP := "E:/高斯编辑器（重要）/04_测试素材/真实场景/初音未来.sog"
const ARTIFACT_DIR := "C:/Users/186/.gemini/antigravity/brain/54239847-869d-4cc7-8872-356b311aa9d2"

var _app: Node
var _ed: SplatEditor3D
var _pass := 0
var _fail := 0

func _check(cond: bool, msg: String) -> void:
	if cond:
		_pass += 1
		print("  [PASS] ", msg)
	else:
		_fail += 1
		push_error("  [FAIL] " + msg)

func _wait_frames(n: int = 4) -> void:
	for i in n:
		await get_tree().process_frame

func _save_shot(fname: String) -> void:
	await _wait_frames(5)
	var img := get_viewport().get_texture().get_image()
	if img != null and not img.is_empty():
		var out_path := ARTIFACT_DIR + "/" + fname
		var err := img.save_png(out_path)
		print("  [SHOT] ", out_path, " err=", err)

func _xf_close(a: Transform3D, b: Transform3D, eps: float = 1e-3) -> bool:
	if a.origin.distance_to(b.origin) > eps:
		return false
	for c in 3:
		if a.basis[c].distance_to(b.basis[c]) > eps:
			return false
	return true

func _ready() -> void:
	print("=== Module 5: Alignment Suite (Auto / U / L / Flip / Tilt Banner / Guides / Undo) Verification ===")
	_app = MAIN_APP.instantiate()
	add_child(_app)
	await _wait_frames(4)
	_ed = _app._editor_3d as SplatEditor3D
	_check(_ed != null, "SplatEditor3D mounted inside MainApp")
	if _ed == null:
		get_tree().quit(1)
		return

	# Switch into 3D editor tab if needed
	if _app.has_method("_show_editor"):
		_app._show_editor()
	await _wait_frames(4)

	# 1. Verify Align Flyout contains all 4 tools (Auto / U / L / OpenCV Flip)
	var rail: EditorToolRail = _ed._tool_rail
	_check(rail._flyout_item_btns.has("auto_align"), "Align flyout has auto_align (A)")
	_check(rail._flyout_item_btns.has("vertical_align"), "Align flyout has vertical_align (U)")
	_check(rail._flyout_item_btns.has("plane_align"), "Align flyout has plane_align (L)")
	_check(rail._flyout_item_btns.has("opencv_flip"), "Align flyout has opencv_flip (Flip 180°)")

	# 2. Load 初音未来.sog: verify non-architectural small_object safely abstains from auto ground-tilt banner!
	var r_prop := _ed.open_asset_path(ASSET_PROP)
	_check(bool(r_prop.get("ok", false)), "Loaded asset 初音未来.sog")
	await _wait_frames(4)
	var miku_tilt := SplatAlgorithms.detect_tilted_scene(_ed.session, 0)
	var miku_auto := SplatAlgorithms.compute_auto_align(_ed.session, 0)
	print("  [INFO] 初音未来 tilt check: ", miku_tilt, " | auto_align tilt_deg=", miku_auto.get("tilt_deg", -1))
	_check(not bool(miku_tilt.get("should_prompt", true)) and String(miku_tilt.get("scene_class", "")) == "small_object", "Non-ground figurine/prop cleanly classified as small_object with zero false ground-tilt prompt")
	# Scale to compact figurine size (< 2.2m span) -> MUST also never falsely trigger tilted-scene banner!
	_ed.session.set_object_transform(0, Transform3D(Basis.from_scale(Vector3(0.25, 0.25, 0.25)), Vector3.ZERO), false)
	var figurine_tilt := SplatAlgorithms.detect_tilted_scene(_ed.session, 0)
	_check(not bool(figurine_tilt.get("should_prompt", true)) and String(figurine_tilt.get("scene_class", "")) == "small_object", "Compact figurine/prop (<2.2m span) does NOT falsely trigger tilted-scene banner")

	# 3. Load architectural scene (展览馆) + Auto-Align + Tilt Banner verification
	var r_scene := _ed.open_asset_path(ASSET_SCENE)
	_check(bool(r_scene.get("ok", false)), "Loaded scene asset 展览馆-converted.sog")
	await _wait_frames(6)

	# First auto-align to establish a known level reference, then tilt by 22 deg to test tilt detector & banner deterministically!
	var ar0 := _ed._execute_auto_align(false)
	_check(bool(ar0.get("ok", false)), "Baseline compute_auto_align succeeded")
	await _wait_frames(4)
	var level_xf := _ed.session.get_object_transform(0)
	var det_level := SplatAlgorithms.detect_tilted_scene(_ed.session, 0)
	print("  [INFO] After baseline auto-align tilt check: ", det_level)
	_check(not bool(det_level.get("should_prompt", false)) and float(det_level.get("tilt_deg", 99.0)) < 3.5, "Already-level scene has tilt < 3.5° and should_prompt == false")

	# Intentionally tilt the scene by 22° around X + 10° around Z + shift (2.0, 2.5, -1.5)
	var tilt_basis := Basis(Vector3(1, 0, 0), deg_to_rad(22.0)) * Basis(Vector3(0, 0, 1), deg_to_rad(10.0))
	var tilted_xf := Transform3D(tilt_basis, Vector3(2.0, 2.5, -1.5)) * level_xf
	_ed.session.set_object_transform(0, tilted_xf, true, "Test Tilt")
	_ed._focus_active_object_bounds(false)
	await _wait_frames(4)

	var det_tilted := SplatAlgorithms.detect_tilted_scene(_ed.session, 0)
	print("  [INFO] Tilted scene check: ", det_tilted)
	_check(bool(det_tilted.get("should_prompt", false)), "Tilted scene (22°) triggers should_prompt == true")
	var det_deg := float(det_tilted.get("tilt_deg", 0.0))
	_check(det_deg >= 18.0 and det_deg <= 28.0, "Detected tilt angle accurate (~24°, got %.1f°)" % det_deg)

	# Show tilt banner with detected degree & capture screenshot
	_ed._last_tilt_detection = det_tilted
	_ed._update_tilt_banner_text()
	_ed._tilt_banner.visible = true
	_check(_ed._tilt_desc_lbl.text.contains("%.1f" % det_deg), "Tilt banner displays exact detected tilt angle (%.1f°)" % det_deg)
	await _save_shot("m5_tilt_banner.png")

	# 4. Trigger Auto-Align (animated) via tool selection & verify Quintic Ease-Out animation + history + Undo
	var cur_before_auto := _ed.session.get_history_cursor()
	_ed._select_tool("auto_align")
	_check(not _ed._tilt_banner.visible, "Auto-Align hides tilt banner immediately")
	_check(_ed.is_transform_animating(), "Auto-Align runs smooth Quintic Ease-Out animation")
	await _wait_frames(4)
	_ed.finish_transform_anim_now()
	await _wait_frames(4)
	_check(not _ed.is_transform_animating(), "Auto-Align animation completed cleanly")
	_check(_ed.session.get_history_cursor() == cur_before_auto + 1, "Auto-Align pushed exactly 1 atomic history step")
	var hist_list := _ed.session.get_history_list()
	var last_lbl := String(hist_list[hist_list.size() - 1].get("label", "")) if not hist_list.is_empty() else ""
	_check(last_lbl.contains("自动对齐") or last_lbl.contains("Auto"), "Auto-Align history label localized: '%s'" % last_lbl)
	var det_post_auto := SplatAlgorithms.detect_tilted_scene(_ed.session, 0)
	_check(float(det_post_auto.get("tilt_deg", 99.0)) < 2.5, "Post Auto-Align ground tilt < 2.5° (got %.2f°)" % float(det_post_auto.get("tilt_deg", 99.0)))

	# Undo Auto-Align restores exact tilted_xf
	_ed._on_shortcut_action("undo", null)
	await _wait_frames(2)
	_check(_xf_close(_ed.session.get_object_transform(0), tilted_xf, 1e-3), "Undo Auto-Align restores exact pre-align transform")

	# Restore level_xf for clean U / L visual checks
	_ed.session.set_object_transform(0, level_xf, false)
	_ed._focus_active_object_bounds(false)
	await _wait_frames(5)

	# 5. Vertical Align (U) — Live hover rubber-band guide + Backspace undo + exact math + Flip 180° + Coalesced Undo
	_ed._select_tool("vertical_align")
	await _wait_frames(3)
	var b := _ed.session.get_bounds()
	var center_w := level_xf * Vector3(b["center"])
	var p_v0 := center_w + Vector3(-0.35, -0.45, 0.15)
	var p_v1 := p_v0 + Vector3(0.42, 1.35, -0.22)

	# Place Point 1 and simulate live hover at Point 2 -> capture screenshot of live rubber-band + cyan +Y ref + angle badge!
	_ed.align_pts.append(p_v0)
	_ed._overlay.guide_points_3d = _ed.align_pts
	_ed._overlay.guide_mode = "vertical"
	_ed._overlay.mouse_inside = true
	_ed._overlay.mouse_pos = _ed._camera.unproject_position(p_v1)
	_ed._update_align_hover_preview(true, p_v1)
	_ed._sync_context_bar_and_rebuild()
	_check(_ed._overlay.has_guide_hover_point, "Vertical Align live hover preview active")
	_check(not _ed._overlay.guide_angle_badge.is_empty(), "Vertical Align live tilt angle badge computed: '%s'" % _ed._overlay.guide_angle_badge)
	await _save_shot("m5_vertical_live_guide.png")

	# Test Backspace point undo (must NOT delete splats!)
	var del_before: int = int(_ed.session.get_counts().get("deleted", 0))
	_ed._on_shortcut_action("align_undo_point", null)
	_check(_ed.align_pts.size() == 0, "Backspace removes last picked Vertical Align point")
	_check(int(_ed.session.get_counts().get("deleted", 0)) == del_before, "Backspace in Vertical Align deletes ZERO splats")

	# Test coincident point guard
	_ed.align_pts = PackedVector3Array([p_v0, p_v0])
	_ed._apply_alignment_points()
	_check(_ed.align_pts.size() == 0 and not _ed._context_bar.align_completed, "Coincident vertical points rejected safely")

	# Apply valid 2-point Vertical Align
	var pre_u_xf := _ed.session.get_object_transform(0)
	var pre_u_cur := _ed.session.get_history_cursor()
	_ed.align_pts = PackedVector3Array([p_v0, p_v1])
	_ed._apply_alignment_points()
	_check(_ed.is_transform_animating(), "Vertical Align triggers smooth animation")
	_ed.finish_transform_anim_now()
	await _wait_frames(3)
	var post_u_xf := _ed.session.get_object_transform(0)
	var delta_u := post_u_xf * pre_u_xf.affine_inverse()
	var aligned_dir := (delta_u * p_v1 - delta_u * p_v0).normalized()
	var v_err_deg := rad_to_deg(acos(clampf(aligned_dir.dot(Vector3.UP), -1.0, 1.0)))
	_check(v_err_deg < 0.01, "Vertical Align aligns segment to +Y within 0.01° (err=%.5f°)" % v_err_deg)
	_check((delta_u * p_v0).distance_to(p_v0) < 1e-4, "Vertical Align preserves p0 pivot position")
	_check(_ed._context_bar.align_completed and _ed.align_pts.size() == 0, "Vertical Align clears guides and shows Flip/Undo/Repick bar")
	await _save_shot("m5_vertical_done_bar.png")

	# Flip 180° #1 -> should point -Y AND coalesce into exact 1 history step!
	_ed._flip_last_aligned_180()
	_check(_ed.is_transform_animating(), "Vertical Flip 180° animates smoothly")
	_ed.finish_transform_anim_now()
	var flip_u_xf := _ed.session.get_object_transform(0)
	var delta_uf := flip_u_xf * pre_u_xf.affine_inverse()
	var flipped_dir := (delta_uf * p_v1 - delta_uf * p_v0).normalized()
	var vf_err_deg := rad_to_deg(acos(clampf(flipped_dir.dot(Vector3.DOWN), -1.0, 1.0)))
	_check(vf_err_deg < 0.01, "Vertical Flip 180° aligns segment to -Y within 0.01° (err=%.5f°)" % vf_err_deg)
	_check(_ed.session.get_history_cursor() == pre_u_cur + 1, "Vertical Align + Flip 180° coalesced into 1 single Undo step")

	# Flip 180° #2 -> toggles cleanly back to +Y with zero drift!
	_ed._flip_last_aligned_180()
	_ed.finish_transform_anim_now()
	_check(_xf_close(_ed.session.get_object_transform(0), post_u_xf, 1e-4), "Second Flip 180° restores exact +Y aligned pose with zero drift")
	_check(_ed.session.get_history_cursor() == pre_u_cur + 1, "Repeated Flip 180° keeps history at 1 single Undo step")

	# Single-step Undo reverts directly to pre_u_xf!
	_ed._context_bar.align_undo_requested.emit()
	await _wait_frames(2)
	_check(_xf_close(_ed.session.get_object_transform(0), pre_u_xf, 1e-4), "Single Undo after Vertical Align + Flip restores exact pre-align pose")

	# 6. 3-Point Plane Align (L) — Live warm-orange triangle + normal arrow + Y=0 grounding + Flip/Undo
	_ed._select_tool("plane_align")
	await _wait_frames(3)
	var n_plane := Vector3(0.28, 0.92, -0.26).normalized()
	var u_ax := n_plane.cross(Vector3.FORWARD).normalized()
	var v_ax := n_plane.cross(u_ax).normalized()
	var p_l0 := center_w + Vector3(0.0, -0.3, 0.0)
	var p_l1 := p_l0 + u_ax * 1.4
	var p_l2 := p_l0 + v_ax * 1.2 + u_ax * 0.35

	# Place 2 points & hover 3rd point -> capture live warm-orange triangle + normal arrow screenshot!
	_ed.align_pts = PackedVector3Array([p_l0, p_l1])
	_ed._overlay.guide_points_3d = _ed.align_pts
	_ed._overlay.guide_mode = "plane"
	_ed._overlay.mouse_inside = true
	_ed._overlay.mouse_pos = _ed._camera.unproject_position(p_l2)
	_ed._update_align_hover_preview(true, p_l2)
	_ed._sync_context_bar_and_rebuild()
	_check(_ed._overlay.has_guide_hover_point and not _ed._overlay.guide_angle_badge.is_empty(), "Plane Align live triangle + angle badge active: '%s'" % _ed._overlay.guide_angle_badge)
	await _save_shot("m5_plane_live_triangle.png")

	# Collinear guard check
	_ed.align_pts = PackedVector3Array([p_l0, p_l0 + u_ax, p_l0 + u_ax * 2.0])
	_ed._apply_alignment_points()
	_check(_ed.align_pts.size() == 0 and not _ed._context_bar.align_completed, "Collinear 3 points rejected safely")

	# Apply valid 3-point Plane Align
	var pre_l_xf := _ed.session.get_object_transform(0)
	var pre_l_cur := _ed.session.get_history_cursor()
	_ed.align_pts = PackedVector3Array([p_l0, p_l1, p_l2])
	_ed._apply_alignment_points()
	_ed.finish_transform_anim_now()
	var post_l_xf := _ed.session.get_object_transform(0)
	var delta_l := post_l_xf * pre_l_xf.affine_inverse()
	var q0 := delta_l * p_l0
	var q1 := delta_l * p_l1
	var q2 := delta_l * p_l2
	var max_abs_y := maxf(absf(q0.y), maxf(absf(q1.y), absf(q2.y)))
	_check(max_abs_y < 1e-4, "Plane Align grounds all 3 triangle points to Y=0 (max|y|=%.6f)" % max_abs_y)
	var aligned_n := (q1 - q0).cross(q2 - q0).normalized()
	var p_err_deg := rad_to_deg(acos(clampf(absf(aligned_n.y), 0.0, 1.0)))
	_check(p_err_deg < 0.01, "Plane Align levels plane normal to +/-Y within 0.01° (err=%.5f°)" % p_err_deg)

	# Flip 180° after Plane Align -> stays on Y=0 AND reverses normal cleanly in 1 history step!
	_ed._flip_last_aligned_180()
	_ed.finish_transform_anim_now()
	var flip_l_xf := _ed.session.get_object_transform(0)
	var delta_lf := flip_l_xf * pre_l_xf.affine_inverse()
	var fq0 := delta_lf * p_l0
	var fq1 := delta_lf * p_l1
	var fq2 := delta_lf * p_l2
	var flipped_n := (fq1 - fq0).cross(fq2 - fq0).normalized()
	_check(maxf(absf(fq0.y), maxf(absf(fq1.y), absf(fq2.y))) < 1e-4, "Plane Flip 180° keeps grounded plane exactly on Y=0")
	_check(aligned_n.dot(flipped_n) < -0.9999, "Plane Flip 180° cleanly reverses plane normal 180°")
	_check(_ed.session.get_history_cursor() == pre_l_cur + 1, "Plane Align + Flip 180° coalesced into 1 single Undo step")

	_ed._context_bar.align_undo_requested.emit()
	await _wait_frames(2)
	_check(_xf_close(_ed.session.get_object_transform(0), pre_l_xf, 1e-4), "Single Undo after Plane Align + Flip restores exact pre-align pose")

	# 7. OpenCV (-Y) -> +Y-Up 180° Flip via Align Flyout tool ID + Undo
	var pre_cv_xf := _ed.session.get_object_transform(0)
	var pre_cv_cur := _ed.session.get_history_cursor()
	_ed._select_tool("opencv_flip")
	_check(_ed.is_transform_animating(), "OpenCV 180° Flip animates smoothly")
	_ed.finish_transform_anim_now()
	await _wait_frames(2)
	var post_cv_xf := _ed.session.get_object_transform(0)
	var delta_cv := post_cv_xf * pre_cv_xf.affine_inverse()
	_check(delta_cv.basis.y.dot(Vector3.DOWN) > 0.9999, "OpenCV Flip rotates +Y to -Y by exact 180° around X")
	_check(_ed.session.get_history_cursor() == pre_cv_cur + 1, "OpenCV Flip records 1 history step")
	_ed._on_shortcut_action("undo", null)
	_check(_xf_close(_ed.session.get_object_transform(0), pre_cv_xf, 1e-4), "Undo OpenCV Flip restores exact pre-flip pose")

	print("==============================================")
	print("MODULE 5 ALIGNMENT RESULT: ", _pass, " PASSED, ", _fail, " FAILED")
	print("==============================================")
	get_tree().quit(0 if _fail == 0 else 1)
