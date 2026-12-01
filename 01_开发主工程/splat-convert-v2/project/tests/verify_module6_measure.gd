extends Control

const ARTIFACT_DIR := "C:/Users/186/.gemini/antigravity/brain/54239847-869d-4cc7-8872-356b311aa9d2"
const ASSET_PATH := "E:/高斯编辑器（重要）/04_测试素材/真实场景/初音未来.sog"

var _app: Control
var _ed: SplatEditor3D
var _pass_cnt: int = 0
var _fail_cnt: int = 0

func _chk(cond: bool, msg: String) -> void:
	if cond:
		_pass_cnt += 1
		print("  [PASS] ", msg)
	else:
		_fail_cnt += 1
		print("  [FAIL] ", msg)

func _wait_frames(n: int = 4) -> void:
	for _i in n:
		await get_tree().process_frame

func _snap(fname: String) -> void:
	await _wait_frames(5)
	var img := get_viewport().get_texture().get_image()
	if img != null and not img.is_empty():
		var out_p := ARTIFACT_DIR.path_join(fname)
		img.save_png(out_p)
		print("  [SNAP] ", out_p)

func _ready() -> void:
	print("=== MODULE 6 VERIFICATION: Smart Measure, 2.5D Pile Volume, Smart Edge Snap & Scale Calib ===")
	var scn := load("res://scenes/main_app.tscn") as PackedScene
	_app = scn.instantiate() as Control
	add_child(_app)
	await _wait_frames(4)
	if _app.has_method("_show_editor"):
		_app.call("_show_editor")
	_ed = _app._editor_3d as SplatEditor3D
	await _wait_frames(3)

	var load_res := _ed.open_asset_path(ASSET_PATH)
	_chk(bool(load_res.get("ok", false)), "Loaded real SOG asset (初音未来.sog)")
	await _wait_frames(8)

	# Compute solid model bounds center for deterministic test geometry on the real model
	var b := _ed.session.get_bounds()
	var bmin: Vector3 = b["min"]
	var bmax: Vector3 = b["max"]
	var bc: Vector3 = b["center"]
	var span := (bmax - bmin)
	print("  [INFO] Asset bounds min=", bmin, " max=", bmax, " center=", bc)

	# -------------------------------------------------------------------------
	# 1. Scale Calibration (Shift+T) + Persistence + Undo/Redo + 1:1 Reset
	# -------------------------------------------------------------------------
	_ed._select_tool("scale_cal")
	await _wait_frames(2)
	var cp0 := bc + Vector3(-1.0, 0.0, 0.0)
	var cp1 := bc + Vector3(1.0, 0.0, 0.0)
	_ed.scale_calib_pts = PackedVector3Array([cp0, cp1])
	_ed._recompute_measurement()
	await _wait_frames(3)
	_chk(_ed._measure_card.visible, "Scale Calibration card visible when 2 points placed")
	_chk(_ed._context_bar.scale_pick_count == 2, "Context bar reflects 2/2 scale calibration points")
	await _snap("m6_scale_calib.png")

	var cal_ok := _ed.apply_scale_calibration(5.0, "cm", true)
	_chk(cal_ok, "apply_scale_calibration(5.0m, cm) succeeded")
	_chk(absf(_ed.measure_scale_factor - 2.5) < 1e-4, "Scale factor = 5.0 / 2.0 = 2.5000")
	_chk(_ed.measure_scale_calibrated, "measure_scale_calibrated flag set true")
	_chk(_ed.session.get_measure_scale_json().contains("2.5"), "Scale config persisted into session.get_measure_scale_json()")

	# Undo & Redo Scale Calibration via global session history!
	_ed._on_shortcut_action("undo", null)
	await _wait_frames(2)
	_chk(absf(_ed.measure_scale_factor - 1.0) < 1e-4 and not _ed.measure_scale_calibrated, "Ctrl+Z reverts Scale Calibration back to 1:1")
	_ed._on_shortcut_action("redo", null)
	await _wait_frames(2)
	_chk(absf(_ed.measure_scale_factor - 2.5) < 1e-4 and _ed.measure_scale_calibrated, "Ctrl+Y reapplies Scale Calibration (2.5x)")

	# Reset 1:1
	_ed.reset_scale_calibration(true)
	await _wait_frames(2)
	_chk(absf(_ed.measure_scale_factor - 1.0) < 1e-4 and not _ed.measure_scale_calibrated, "Reset 1:1 restores factor=1.0")
	_ed._measure_card.current_unit = "m"

	# -------------------------------------------------------------------------
	# 2. Smart Measure: 2-Point Distance, Polyline, Backspace Anti-Delete, Polygon Close
	# -------------------------------------------------------------------------
	# Select some splats first to prove Backspace NEVER deletes splats during measuring!
	var sel_ids := PackedInt32Array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9])
	_ed.session.apply_selection_indices(sel_ids, 0, "Test Select")
	var del_before: int = int(_ed.session.get_counts().get("deleted", 0))

	_ed._select_tool("measure")
	await _wait_frames(2)
	var rx := maxf(0.35, span.x * 0.28)
	var rz := maxf(0.35, span.z * 0.28)
	var base_y := bmin.y + span.y * 0.12
	var p0 := Vector3(bc.x - rx, base_y, bc.z - rz)
	var p1 := Vector3(bc.x + rx, base_y + 0.05, bc.z - rz)
	var p2 := Vector3(bc.x + rx, base_y + 0.02, bc.z + rz)
	var p3 := Vector3(bc.x - rx, base_y - 0.03, bc.z + rz)

	_ed.measure_pts = PackedVector3Array([p0, p1])
	_ed._recompute_measurement()
	await _wait_frames(2)
	_chk(String(_ed.measure_metrics.get("mode", "")) == "two_point", "2 points enters two_point mode")
	_chk(absf(float(_ed.measure_metrics.get("distance", 0.0)) - p0.distance_to(p1)) < 1e-3, "2-point straight distance exact")
	_chk(_ed._measure_card.visible, "Floating measure card visible for 2-point distance")

	_ed.measure_pts = PackedVector3Array([p0, p1, p2, p3])
	_ed._recompute_measurement()
	await _wait_frames(3)
	_chk(String(_ed.measure_metrics.get("mode", "")) == "polyline", "4 open points enters polyline mode")
	_chk(_ed.measure_metrics.get("segments", PackedFloat32Array()).size() == 3, "Polyline reports 3 individual segment lengths")
	await _snap("m6_measure_polyline.png")

	# Backspace must undo ONLY last point, zero deleted splats!
	_ed._on_shortcut_action("measure_undo_point", null)
	await _wait_frames(2)
	var del_after: int = int(_ed.session.get_counts().get("deleted", 0))
	_chk(_ed.measure_pts.size() == 3, "Backspace undoes last measure point (4 -> 3)")
	_chk(del_after == del_before, "Backspace during measure NEVER deletes selected splats")

	# Restore 4th point and close polygon
	_ed.measure_pts.append(p3)
	_ed._close_measure_polygon()
	await _wait_frames(3)
	_chk(_ed.measure_closed, "Polygon closed cleanly")
	_chk(_ed._measure_card.sub_mode == "area", "Closed polygon defaults to Area Mode")
	_chk(float(_ed.measure_metrics.get("base_area", 0.0)) > 0.1, "Horizontal projected area > 0")
	_chk(float(_ed.measure_metrics.get("fitted_area", 0.0)) > 0.1, "PCA fitted plane area > 0")
	_chk(float(_ed.measure_metrics.get("surface_area", 0.0)) >= float(_ed.measure_metrics.get("fitted_area", 0.0)) * 0.95, "3D surface area >= fitted plane area")
	_chk(_ed._measure_vis.get_handle_count() == 4, "3D MeasureVisual3D created 4 interactive vertex handles")

	# -------------------------------------------------------------------------
	# 3. True One-Click Smart Edge-Snap + Global Undo/Redo
	# -------------------------------------------------------------------------
	var coarse_pts := PackedVector3Array(_ed.measure_pts)
	var snap_ok := _ed.run_smart_snap(36)
	await _wait_frames(4)
	_chk(snap_ok, "run_smart_snap(36) succeeded")
	_chk(_ed.measure_pts.size() == 36 and _ed.measure_snapped, "Smart snap resampled to 36 contour-fitted vertices")
	# Check vertices actually snapped geometrically (not just linear interpolation on the coarse plane)
	var max_dev := 0.0
	for pt in _ed.measure_pts:
		max_dev = maxf(max_dev, absf(pt.y - base_y))
	_chk(max_dev > 0.01, "Smart snap attracted vertices onto real 3D geometry (max Y dev = %.3f)" % max_dev)
	await _snap("m6_smart_snap_area.png")

	# Single Ctrl+Z reverts Smart Snap back to 4 coarse vertices!
	_ed._on_shortcut_action("undo", null)
	await _wait_frames(2)
	_chk(_ed.measure_pts.size() == 4 and not _ed.measure_snapped, "Ctrl+Z reverts Smart Edge Snap back to 4 vertices")
	_ed._on_shortcut_action("redo", null)
	await _wait_frames(2)
	_chk(_ed.measure_pts.size() == 36 and _ed.measure_snapped, "Ctrl+Y restores Smart Edge Snap (36 vertices)")

	# -------------------------------------------------------------------------
	# 4. 3D Vertex Dragging & Soft-Selection Elastic Deformation
	# -------------------------------------------------------------------------
	var v0_before := _ed.measure_pts[0]
	var v1_before := _ed.measure_pts[1]
	var v18_before := _ed.measure_pts[18]
	var drag_ok := _ed.drag_measure_vertex_direct(0, Vector3(0.25, 0.0, 0.0))
	await _wait_frames(2)
	_chk(drag_ok, "drag_measure_vertex_direct succeeded")
	_chk(absf((_ed.measure_pts[0] - v0_before).x - 0.25) < 1e-4, "Dragged vertex #0 moved by exact +0.25m")
	var v1_dx := (_ed.measure_pts[1] - v1_before).x
	var v18_dx := (_ed.measure_pts[18] - v18_before).x
	_chk(v1_dx > 0.05 and v1_dx < 0.24, "Dense polygon soft-selection smoothly deformed neighbor #1 (dx=%.3f)" % v1_dx)
	_chk(absf(v18_dx) < 1e-5, "Opposite vertex #18 remained anchored (dx=%.5f)" % v18_dx)
	_ed._on_shortcut_action("undo", null)
	await _wait_frames(2)
	_chk(_ed.measure_pts[0].distance_to(v0_before) < 1e-4, "Ctrl+Z reverted vertex drag")

	# -------------------------------------------------------------------------
	# 5. 2.5D Pile Volume Mode + 4 Base Modes + Offset + Manual Peak + 3D Heatmap / Grid
	# -------------------------------------------------------------------------
	_ed._measure_card.set_sub_mode("volume")
	await _wait_frames(4)
	_chk(_ed._measure_card.sub_mode == "volume", "Switched to 2.5D Pile Volume Mode")
	var vol0 := float(_ed.measure_metrics.get("volume", 0.0))
	var max_h0 := float(_ed.measure_metrics.get("max_height", 0.0))
	var in_cnt := int(_ed.measure_metrics.get("inside_point_count", 0))
	var grid_lines: PackedVector3Array = _ed.measure_metrics.get("grid_line_positions", PackedVector3Array())
	var grid_tris: PackedVector3Array = _ed.measure_metrics.get("grid_tri_positions", PackedVector3Array())
	_chk(in_cnt > 100, "2.5D Pile integration sampled %d solid Gaussians inside polygon" % in_cnt)
	_chk(vol0 > 0.001, "Estimated Pile Volume > 0 (%.4f m³)" % vol0)
	_chk(max_h0 > 0.05, "Pile Max Height > 0 (%.3f m)" % max_h0)
	_chk(grid_lines.size() >= 6, "2.5D Surface Wireframe emitted %d vertices" % grid_lines.size())
	_chk(grid_tris.size() >= 6, "3D Thermal Elevation Mesh emitted %d vertices" % grid_tris.size())
	_chk(_ed._measure_vis.get_handle_count() == 38, "3D Handles include 36 vertices + basePlane octahedron + peak top sphere (38 total)")

	# Test all 4 base plane modes
	_ed._set_measure_base_mode(1) # lowest
	await _wait_frames(2)
	_chk(_ed.measure_base_mode == 1 and bool(_ed.measure_metrics.get("ok", false)), "Base mode 1 (Lowest) computed cleanly")
	_ed._set_measure_base_mode(2) # horizontal
	await _wait_frames(2)
	_chk(_ed.measure_base_mode == 2 and bool(_ed.measure_metrics.get("ok", false)), "Base mode 2 (Horizontal) computed cleanly")
	var tp_ok := _ed.set_measure_three_point_base_direct(
		Vector3(bc.x - 0.5, base_y, bc.z - 0.5),
		Vector3(bc.x + 0.5, base_y + 0.08, bc.z - 0.5),
		Vector3(bc.x, base_y - 0.04, bc.z + 0.5)
	)
	await _wait_frames(2)
	_chk(tp_ok and _ed.measure_base_mode == 3 and bool(_ed.measure_metrics.get("ok", false)), "Base mode 3 (3-Point custom) computed cleanly")
	_ed._set_measure_base_mode(0) # back to fit
	await _wait_frames(2)

	# Base plane height offset lowers base -> increases max_height & volume!
	var mh_before_off := float(_ed.measure_metrics.get("max_height", 0.0))
	var vol_before_off := float(_ed.measure_metrics.get("volume", 0.0))
	_ed.set_measure_base_offset_direct(-0.25, true)
	await _wait_frames(2)
	var mh_after_off := float(_ed.measure_metrics.get("max_height", 0.0))
	var vol_after_off := float(_ed.measure_metrics.get("volume", 0.0))
	_chk(mh_after_off > mh_before_off + 0.20, "Lowering base by -0.25m raised max height (%.3f -> %.3f)" % [mh_before_off, mh_after_off])
	_chk(vol_after_off > vol_before_off, "Lowering base increased pile volume (%.4f -> %.4f)" % [vol_before_off, vol_after_off])
	_ed.set_measure_base_offset_direct(0.0, false)

	# Manual Peak override + Reset Auto (shift along active base_normal!)
	var auto_peak: Vector3 = _ed.measure_metrics.get("peak_world_pos", bc)
	var bp_nrm: Vector3 = _ed.measure_metrics.get("base_normal", Vector3.UP)
	var auto_h := float(_ed.measure_metrics.get("max_height", 0.0))
	_ed.set_measure_manual_peak_direct(auto_peak + bp_nrm * 0.5)
	await _wait_frames(2)
	_chk(_ed.measure_has_manual_peak and float(_ed.measure_metrics.get("max_height", 0.0)) > auto_h + 0.45, "Manual peak override raised max height along base normal")
	_ed.reset_measure_manual_peak()
	await _wait_frames(2)
	_chk(not _ed.measure_has_manual_peak and absf(float(_ed.measure_metrics.get("max_height", 0.0)) - auto_h) < 1e-3, "Reset peak restored auto max height")

	# GPU Heap Temporary Views: Heatmap (2) + Grid Compare (3) + Esc Restore (0)
	_ed.set_measure_viz_mode(2)
	await _snap("m6_pile_heatmap_3d.png")
	_chk(_ed.measure_viz_mode == 2, "GPU Heap View Mode 2 (Height Heatmap) active")

	_ed.set_measure_viz_mode(3)
	await _snap("m6_pile_grid_compare.png")
	_chk(_ed.measure_viz_mode == 3, "GPU Heap View Mode 3 (Grid Compare) active")

	# Escape must restore vizMode 3 -> 0 WITHOUT destroying polygon!
	_ed._run_escape_waterfall()
	await _wait_frames(2)
	_chk(_ed.measure_viz_mode == 0 and _ed.measure_closed and _ed.active_tool == "measure", "Esc exits Heap Inspection View -> Standard without clearing polygon")

	# -------------------------------------------------------------------------
	# 6. Pinning & Dynamic Unit Switch (m -> cm)
	# -------------------------------------------------------------------------
	var pin_item := _ed.pin_current_measurement()
	await _wait_frames(2)
	_chk(not pin_item.is_empty() and _ed._pinned_measures.size() == 1, "Pinned pile measurement cleanly")
	_chk(_ed.measure_pts.is_empty() and not _ed.measure_closed, "Pin cleared active measurement for next target")
	_chk(_ed._overlay.pinned_measures.size() == 1 and String(_ed._overlay.pinned_measures[0]["text"]).contains("m³"), "Pinned overlay badge formatted in m³")

	_ed._measure_card.current_unit = "cm"
	_ed._recompute_measurement()
	await _wait_frames(2)
	_chk(String(_ed._overlay.pinned_measures[0]["text"]).contains("cm³"), "Unit switch dynamically reformatted pinned badge to cm³")

	print("=== MODULE 6 SUMMARY: PASS=%d  FAIL=%d ===" % [_pass_cnt, _fail_cnt])
	get_tree().quit(0 if _fail_cnt == 0 else 1)
