extends Control

const MAIN_APP_SCENE := preload("res://scenes/main_app.tscn")
const MIKU_PATH := "E:/高斯编辑器（重要）/04_测试素材/真实场景/初音未来.sog"
const ART_DIR := "C:/Users/186/.gemini/antigravity/brain/54239847-869d-4cc7-8872-356b311aa9d2/"

var _passed := 0
var _failed := 0
var _app: Control

func _check(cond: bool, label: String) -> void:
	if cond:
		_passed += 1
		print("  [PASS] ", label)
	else:
		_failed += 1
		printerr("  [FAIL] ", label)

func _wait_frames(n: int = 3) -> void:
	for _i in n:
		await get_tree().process_frame

func _ready() -> void:
	_app = MAIN_APP_SCENE.instantiate()
	add_child(_app)
	call_deferred("_run_all")

func _run_all() -> void:
	print("=== Module 2 Basic Selection (2~6) Verification ===")
	await _wait_frames(5)
	var ed: SplatEditor3D = _app._editor_3d

	# Load real 1.32M Miku scene
	var load_res: Dictionary = ed.open_asset_path(MIKU_PATH)
	_check(bool(load_res.get("ok", false)), "Loaded Miku 1.32M asset")
	await _wait_frames(8)
	ed._on_shortcut_action("select_tool", "auto_align")
	await _wait_frames(4)
	var b: Dictionary = ed.session.get_bounds()
	var xf0: Transform3D = ed.session.get_object_transform(0)
	var wmin := xf0 * Vector3(b["min"])
	var wmax := xf0 * Vector3(b["max"])
	ed._cam_ctrl.focus_bounds(wmin.min(wmax), wmin.max(wmax), false, true)
	ed.rd_engine.invalidate_render_cache()
	await _wait_frames(8)

	var vp_sz: Vector2 = ed._sub_vp.size
	var cx := vp_sz.x * 0.5
	var cy := vp_sz.y * 0.5
	print("  Viewport size: ", vp_sz, " total_points=", ed.session.get_counts().get("total", 0))

	# ------------------------------------------------------------------
	# 1. Box Selection (2) + Boolean Ops + Dashed Preview Screenshot
	# ------------------------------------------------------------------
	ed._on_shortcut_action("select_tool", "box")
	await _wait_frames(2)
	_check(ed.active_tool == "box", "Switched to Box tool (2)")
	_check(ed._context_bar.visible, "Context bar visible for Box tool")

	# Preview screenshot of dashed box
	ed._overlay.is_dragging_shape = true
	ed._overlay.drag_start = Vector2(cx - 140.0, cy - 160.0)
	ed._overlay.drag_end = Vector2(cx + 140.0, cy + 160.0)
	ed._overlay.queue_redraw()
	await _wait_frames(3)
	get_viewport().get_texture().get_image().save_png(ART_DIR + "m2_box_dashed.png")

	# Commit Box Replace
	ed._overlay.is_dragging_shape = false
	ed._commit_2d_selection()
	await _wait_frames(2)
	var box_sel: int = int(ed.session.get_counts().get("selected", 0))
	_check(box_sel > 1000, "Box Replace selected splats (%d)" % box_sel)

	# Box Subtract inner core
	ed._context_bar.permanent_bool_op = 2 # subtract
	ed._overlay.drag_start = Vector2(cx - 50.0, cy - 50.0)
	ed._overlay.drag_end = Vector2(cx + 50.0, cy + 50.0)
	ed._commit_2d_selection()
	await _wait_frames(2)
	var box_after_sub: int = int(ed.session.get_counts().get("selected", 0))
	_check(box_after_sub < box_sel and box_after_sub > 0, "Box Subtract reduced selection (%d -> %d)" % [box_sel, box_after_sub])

	# Box Intersect
	ed._context_bar.permanent_bool_op = 3 # intersect
	ed._overlay.drag_start = Vector2(cx - 140.0, cy - 160.0)
	ed._overlay.drag_end = Vector2(cx, cy + 160.0)
	ed._commit_2d_selection()
	await _wait_frames(2)
	var box_after_inter: int = int(ed.session.get_counts().get("selected", 0))
	_check(box_after_inter < box_after_sub and box_after_inter > 0, "Box Intersect narrowed selection (%d -> %d)" % [box_after_sub, box_after_inter])
	ed._context_bar.permanent_bool_op = 0

	# ------------------------------------------------------------------
	# 2. Visible-Only (R32UI Occlusion) & Whole Gaussian Footprint Tests
	# ------------------------------------------------------------------
	ed.session.clear_selection()
	ed._context_bar.visible_only = false
	ed.rd_engine.set_selection_footprint_scale(0.0)
	ed._overlay.drag_start = Vector2(cx - 120.0, cy - 120.0)
	ed._overlay.drag_end = Vector2(cx + 120.0, cy + 120.0)
	ed._commit_2d_selection()
	await _wait_frames(2)
	var thru_cnt: int = int(ed.session.get_counts().get("selected", 0))

	ed.session.clear_selection()
	ed._context_bar.visible_only = true
	ed._overlay.drag_start = Vector2(cx - 120.0, cy - 120.0)
	ed._overlay.drag_end = Vector2(cx + 120.0, cy + 120.0)
	ed._commit_2d_selection()
	await _wait_frames(2)
	var vis_cnt: int = int(ed.session.get_counts().get("selected", 0))
	_check(vis_cnt > 100 and vis_cnt < thru_cnt, "Visible-Only R32UI occlusion filters back-side splats (vis=%d < thru=%d)" % [vis_cnt, thru_cnt])
	ed._context_bar.visible_only = false

	# Whole Gaussian (2*sqrt(2)*sigma projected ellipse) vs Center-exact on tight 18x18 box
	ed.session.clear_selection()
	ed.rd_engine.set_selection_footprint_scale(0.0)
	ed._overlay.drag_start = Vector2(cx - 9.0, cy - 9.0)
	ed._overlay.drag_end = Vector2(cx + 9.0, cy + 9.0)
	ed._commit_2d_selection()
	var center_cnt: int = int(ed.session.get_counts().get("selected", 0))

	ed.session.clear_selection()
	ed.rd_engine.set_selection_footprint_scale(1.5)
	ed._overlay.drag_start = Vector2(cx - 9.0, cy - 9.0)
	ed._overlay.drag_end = Vector2(cx + 9.0, cy + 9.0)
	ed._commit_2d_selection()
	var whole_cnt: int = int(ed.session.get_counts().get("selected", 0))
	_check(whole_cnt > center_cnt, "Whole Gaussian footprint expands boundary hits (whole=%d > center=%d)" % [whole_cnt, center_cnt])
	ed.rd_engine.set_selection_footprint_scale(0.0)

	# ------------------------------------------------------------------
	# 3. Ellipse Selection (4) + Dashed Preview Screenshot
	# ------------------------------------------------------------------
	ed._on_shortcut_action("select_tool", "ellipse")
	ed.session.clear_selection()
	ed._overlay.is_dragging_shape = true
	ed._overlay.drag_start = Vector2(cx - 130.0, cy - 150.0)
	ed._overlay.drag_end = Vector2(cx + 130.0, cy + 150.0)
	ed._overlay.queue_redraw()
	await _wait_frames(3)
	get_viewport().get_texture().get_image().save_png(ART_DIR + "m2_ellipse_dashed.png")
	ed._overlay.is_dragging_shape = false
	ed._commit_2d_selection()
	var ell_cnt: int = int(ed.session.get_counts().get("selected", 0))
	_check(ell_cnt > 1000, "Ellipse selection hit splats (%d)" % ell_cnt)

	# ------------------------------------------------------------------
	# 4. Lasso (3) Non-Zero Winding + Polygon (5) Start Snap & Backspace
	# ------------------------------------------------------------------
	ed._on_shortcut_action("select_tool", "lasso")
	ed.session.clear_selection()
	# Self-intersecting figure-8 + overlapping loop to verify Non-Zero Winding fill & selection parity!
	ed._overlay.is_dragging_shape = true
	ed._overlay.lasso_points = PackedVector2Array([
		Vector2(cx - 140, cy - 100), Vector2(cx + 20, cy - 100),
		Vector2(cx + 140, cy + 100), Vector2(cx - 20, cy + 100),
		Vector2(cx - 140, cy - 100), Vector2(cx - 80, cy + 110),
		Vector2(cx + 120, cy - 90), Vector2(cx + 60, cy + 120),
	])
	ed._overlay.queue_redraw()
	await _wait_frames(3)
	get_viewport().get_texture().get_image().save_png(ART_DIR + "m2_lasso_self_intersect.png")
	ed._overlay.is_dragging_shape = false
	ed._commit_2d_selection()
	var lasso_cnt: int = int(ed.session.get_counts().get("selected", 0))
	_check(lasso_cnt > 1000, "Lasso Dan Sunday Non-Zero Winding selected splats (%d)" % lasso_cnt)

	ed._on_shortcut_action("select_tool", "polygon")
	ed.session.clear_selection()
	ed._overlay.polygon_points = PackedVector2Array([
		Vector2(cx - 90, cy - 110),
		Vector2(cx + 95, cy - 85),
		Vector2(cx + 75, cy + 110),
		Vector2(cx - 110, cy + 70),
	])
	ed._overlay.mouse_inside = true
	ed._overlay.mouse_pos = Vector2(cx - 86, cy - 106) # within 13px of vertex 0 -> yellow snap ring!
	ed._overlay.queue_redraw()
	await _wait_frames(3)
	get_viewport().get_texture().get_image().save_png(ART_DIR + "m2_polygon_snap.png")

	# Backspace pops last vertex instead of deleting splats
	ed._on_shortcut_action("polygon_undo_vertex", null)
	_check(ed._overlay.polygon_points.size() == 3, "Polygon Backspace pops last vertex (4 -> 3)")
	ed._on_shortcut_action("confirm_close_polygon", null)
	var poly_cnt: int = int(ed.session.get_counts().get("selected", 0))
	_check(poly_cnt > 500 and ed._overlay.polygon_points.is_empty(), "Polygon Enter closes & selects (%d)" % poly_cnt)

	# ------------------------------------------------------------------
	# 5. Brush (6): Continuous Capsule Interpolation + Single-Stroke Undo + Replace + Ring Screenshot
	# ------------------------------------------------------------------
	ed._on_shortcut_action("select_tool", "brush")
	ed.session.clear_selection()
	await _wait_frames(2)

	# Test [ / ] radius shortcut
	var r0: float = ed._context_bar.brush_radius
	ed._on_shortcut_action("brush_radius_delta", 8.0)
	_check(is_equal_approx(ed._context_bar.brush_radius, r0 + 8.0) and is_equal_approx(ed._overlay.brush_radius, r0 + 8.0), "Brush ] increases radius by +8px")
	ed._on_shortcut_action("brush_radius_delta", -8.0)
	_check(is_equal_approx(ed._context_bar.brush_radius, r0), "Brush [ decreases radius by -8px")

	# Simulate 1 fast continuous stroke across Miku (200px jump between only 2 endpoints -> tests capsule interpolation!)
	var hist_before: int = ed.session.get_history_list().size()
	var mb_down := InputEventMouseButton.new()
	mb_down.button_index = MOUSE_BUTTON_LEFT; mb_down.pressed = true
	mb_down.position = Vector2(cx - 120.0, cy - 20.0)
	ed._handle_active_tool_input(mb_down)

	var mm1 := InputEventMouseMotion.new()
	mm1.position = Vector2(cx + 120.0, cy + 20.0)
	ed._overlay.mouse_inside = true
	ed._overlay.mouse_pos = mm1.position
	ed._handle_active_tool_input(mm1)
	# Also preview Ctrl temp-override highlight on context bar!
	ed._context_bar.set_temp_bool_op(1)
	ed._overlay.queue_redraw()
	await _wait_frames(3)
	get_viewport().get_texture().get_image().save_png(ART_DIR + "m2_brush_stroke_ring.png")
	ed._context_bar.set_temp_bool_op(-1)

	var mb_up := InputEventMouseButton.new()
	mb_up.button_index = MOUSE_BUTTON_LEFT; mb_up.pressed = false
	mb_up.position = Vector2(cx + 120.0, cy + 20.0)
	ed._handle_active_tool_input(mb_up)
	await _wait_frames(2)

	var brush_sel: int = int(ed.session.get_counts().get("selected", 0))
	var hist_after: int = ed.session.get_history_list().size()
	_check(brush_sel > 500, "Brush continuous capsule stroke selected splats across 240px jump (%d)" % brush_sel)
	_check(hist_after == hist_before + 1, "Brush entire stroke merged into EXACTLY 1 undo entry (%d -> %d)" % [hist_before, hist_after])

	# Verify 1 single Undo reverts entire brush stroke cleanly to 0!
	ed.session.undo()
	var after_undo: int = int(ed.session.get_counts().get("selected", 0))
	_check(after_undo == 0, "Single Ctrl+Z cleanly undoes entire brush stroke (selected=%d)" % after_undo)
	ed.session.redo()
	var after_redo: int = int(ed.session.get_counts().get("selected", 0))
	_check(after_redo == brush_sel, "Single Ctrl+Shift+Z cleanly redoes entire brush stroke (selected=%d)" % after_redo)

	# Verify Brush Replace mode replaces previous selection rather than forcing Add
	ed._context_bar.permanent_bool_op = 0 # Replace
	ed._commit_brush_stroke(PackedVector2Array([Vector2(cx, cy - 110.0), Vector2(cx, cy - 80.0)]), 0)
	var after_replace: int = int(ed.session.get_counts().get("selected", 0))
	_check(after_replace > 0 and after_replace != brush_sel, "Brush Replace mode properly replaces prior selection (%d -> %d)" % [brush_sel, after_replace])

	print("=== Module 2 Summary: %d PASSED, %d FAILED ===" % [_passed, _failed])
	get_tree().quit(0 if _failed == 0 else 1)
