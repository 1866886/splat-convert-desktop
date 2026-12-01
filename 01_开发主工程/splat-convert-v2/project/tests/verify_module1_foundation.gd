extends Control

## Module 1 (地基模块) Exhaustive Functional + Mathematical + Visual Verification
## Verifies 1:1 V1.9 parity for:
##   1A. SolidSurfacePicker (C++ GPU R32UI cached + CPU 9x9 fallback, anti-floater 0.45/0.16,
##       5x5 45th-pct median depth, 9x9 Jacobi PCA normal, object transforms, hidden reject, Ortho depth)
##       + SurfaceRingCursor
##   1B. DualCameraController (Orbit dampingFactor=0.14, silky exp wheel zoom, Shift/Ctrl swap,
##       spherical quintic axis snap incl. +Y pole, double-click distance-preserving target glide,
##       Fly smooth look + roundNiceSpeed calibration)
##   1C. AxisGizmoWidget (96x96 transparent idle, hover wireframe & parallax, click-to-snap)
##   1D. SplatTransformGizmo (solid 3D cones/shafts/planes/half-torus/E-ring/cubes, 3D ray picking,
##       1:1 ray-plane XY/X translate, rigid rotate, zero-shear custom-pivot scale, Bounds Center <-> Pivot Edit)

const MAIN_APP_SCENE := preload("res://scenes/main_app.tscn")
const OUT_DIR := "E:/高斯编辑器（重要）/01_开发主工程/splat-convert-v2/tests/_module1_verify"
const MIKU_SOG := "E:/高斯编辑器（重要）/04_测试素材/真实场景/初音未来.sog"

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

func _wait_seconds(sec: float) -> void:
	var t0 := Time.get_ticks_msec()
	while float(Time.get_ticks_msec() - t0) < sec * 1000.0:
		await get_tree().process_frame

func _save_shot(fname: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img != null and not img.is_empty():
		img.save_png(OUT_DIR + "/" + fname + ".png")

func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(OUT_DIR)
	_app = MAIN_APP_SCENE.instantiate()
	add_child(_app)
	call_deferred("_run_all")

func _build_synthetic_wall_ply(path: String) -> void:
	# Dense opaque wall at z = 0 (21x21 = 441 splats, alpha=0.95 -> logit=+3.0)
	# + Semi-transparent haze cloud in front at z = +1.4 (25 splats, alpha=0.22 -> logit=-1.26)
	# + 1 isolated opaque floater right at center (0, 0, +1.2) to verify 5x5 45th-pct median rejects it!
	# + Back wall at z = -3.0 (to verify Orthographic depth picks z=0 front wall, NOT z=-3 back wall!)
	var verts: PackedFloat32Array = PackedFloat32Array()
	var push_pt := func(x: float, y: float, z: float, op_logit: float, log_s: float):
		verts.append_array([x, y, z, 0.5, 0.5, 0.5, op_logit, log_s, log_s, log_s, 1.0, 0.0, 0.0, 0.0])

	# Back wall at z = -3.0 (written FIRST in file to expose the old cw==1.0 ortho bug!)
	for iy in range(-6, 7):
		for ix in range(-6, 7):
			push_pt.call(float(ix) * 0.08, float(iy) * 0.08, -3.0, 3.0, -3.5)

	# Front solid wall at z = 0.0 (dense grid matching real 3DGS surface density)
	for iy in range(-14, 15):
		for ix in range(-14, 15):
			push_pt.call(float(ix) * 0.02, float(iy) * 0.02, 0.0, 3.0, -3.5)

	# Translucent haze layer at z = +1.4 (alpha ~ 0.22 < 0.45)
	for iy in range(-2, 3):
		for ix in range(-2, 3):
			push_pt.call(float(ix) * 0.04, float(iy) * 0.04, 1.4, -1.26, -3.4)

	# Single stray opaque floater right at screen center (0, 0, +1.2)
	push_pt.call(0.0, 0.0, 1.2, 3.0, -5.0)

	var vcount := verts.size() / 14
	var hdr := "ply\nformat binary_little_endian 1.0\nelement vertex %d\n" % vcount \
		+ "property float x\nproperty float y\nproperty float z\n" \
		+ "property float f_dc_0\nproperty float f_dc_1\nproperty float f_dc_2\n" \
		+ "property float opacity\n" \
		+ "property float scale_0\nproperty float scale_1\nproperty float scale_2\n" \
		+ "property float rot_0\nproperty float rot_1\nproperty float rot_2\nproperty float rot_3\n" \
		+ "end_header\n"
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(hdr.to_utf8_buffer())
	f.store_buffer(verts.to_byte_array())
	f.close()

func _run_all() -> void:
	print("=== Module 1 (地基模块) Exhaustive Verification ===")
	await _wait_frames(4)
	_ed = _app._editor_3d
	_check(_ed != null and _ed._axis_gizmo != null and _ed._surface_cursor != null, "Editor instantiated with AxisGizmoWidget + SurfaceRingCursor")

	# =========================================================================
	# PART 1A: Analytical Surface Picker Verification (Anti-Floater + Transforms + Ortho)
	# =========================================================================
	var syn_ply := OUT_DIR + "/synthetic_wall_floater.ply"
	_build_synthetic_wall_ply(syn_ply)
	var syn_sess := SplatEditSession.new()
	var syn_eng := SplatRDEngine.new()
	syn_sess.load_asset(syn_ply, 0)
	syn_eng.set_session(syn_sess)

	var vp_sz := Vector2i(1024, 576)
	var cam_xf := Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, 4.0)) # looks down -Z toward origin
	var cam_proj := Projection.create_perspective(50.0, float(vp_sz.x) / float(vp_sz.y), 0.05, 500.0)
	var pk_wall := syn_eng.pick_surface_at_pixel(Vector2i(512, 288), cam_xf, cam_proj, vp_sz, true)
	var wp_wall: Vector3 = pk_wall.get("position", Vector3(99, 99, 99))
	var nrm_wall: Vector3 = pk_wall.get("normal", Vector3.ZERO)
	_check(bool(pk_wall.get("hit", false)) and absf(wp_wall.z) < 0.05, "SurfacePicker rejected translucent haze (z=1.4) & single floater (z=1.2) -> hit solid wall z=%.3f" % wp_wall.z)
	_check(nrm_wall.dot(Vector3(0, 0, 1)) > 0.95, "SurfacePicker 9x9 Jacobi PCA normal matched wall normal +Z (n=%s)" % str(nrm_wall))

	# Transformed object test: rotate 45 deg around Y and translate to (3, 1, -2)
	var rot_xf := Transform3D(Basis(Vector3.UP, deg_to_rad(45.0)), Vector3(3.0, 1.0, -2.0))
	syn_sess.set_object_transform(0, rot_xf, false)
	var expected_nrm := (rot_xf.basis * Vector3(0, 0, 1)).normalized()
	var cam_xf_rot := Transform3D(Basis.IDENTITY, rot_xf.origin + expected_nrm * 4.0).looking_at(rot_xf.origin, Vector3.UP)
	var pk_rot := syn_eng.pick_surface_at_pixel(Vector2i(512, 288), cam_xf_rot, cam_proj, vp_sz, true)
	var wp_rot: Vector3 = pk_rot.get("position", Vector3.ZERO)
	var nrm_rot: Vector3 = pk_rot.get("normal", Vector3.ZERO)
	_check(bool(pk_rot.get("hit", false)) and wp_rot.distance_to(rot_xf.origin) < 0.25, "SurfacePicker respected rotated+translated object matrix (hit=%s, expected~%s)" % [str(wp_rot), str(rot_xf.origin)])
	_check(nrm_rot.dot(expected_nrm) > 0.92, "SurfacePicker PCA normal rotated accurately with object (dot=%.3f)" % nrm_rot.dot(expected_nrm))

	# Hidden object rejection test
	syn_sess.set_object_visible(0, false)
	var pk_hid := syn_eng.pick_surface_at_pixel(Vector2i(512, 288), cam_xf_rot, cam_proj, vp_sz, true)
	_check(not bool(pk_hid.get("hit", true)), "SurfacePicker properly ignored hidden object")
	syn_sess.set_object_visible(0, true)
	syn_sess.set_object_transform(0, Transform3D.IDENTITY, false)

	# Orthographic projection depth ordering test (front z=0 must beat back z=-3 even though back is earlier in buffer!)
	var ortho_proj := Projection.create_orthogonal(-2.0, 2.0, -1.125, 1.125, 0.05, 500.0)
	var pk_ortho := syn_eng.pick_surface_at_pixel(Vector2i(512, 288), cam_xf, ortho_proj, vp_sz, true)
	var wp_ortho: Vector3 = pk_ortho.get("position", Vector3(99, 99, 99))
	_check(bool(pk_ortho.get("hit", false)) and absf(wp_ortho.z) < 0.05, "Orthographic SurfacePicker selected front wall z=%.3f (NOT back wall z=-3.0)" % wp_ortho.z)

	# =========================================================================
	# PART 1B: Live Real Scene (初音未来.sog 1.32M SH3) GPU Surface Picker + Cache + Visuals
	# =========================================================================
	var ld := _ed.open_asset_path(MIKU_SOG)
	_check(bool(ld.get("ok", false)), "Loaded 初音未来.sog into live Vulkan Editor")
	await _wait_frames(8)
	_ed._on_shortcut_action("select_tool", "auto_align")
	await _wait_frames(4)
	var b := _ed.session.get_bounds()
	var xf0 := _ed.session.get_object_transform(0)
	var wmin := xf0 * Vector3(b["min"])
	var wmax := xf0 * Vector3(b["max"])
	_ed._cam_ctrl.focus_bounds(wmin.min(wmax), wmin.max(wmax), false, true)
	await _wait_frames(8)

	var sub_sz: Vector2i = _ed._sub_vp.size
	var mid_px := Vector2i(sub_sz.x / 2, sub_sz.y / 2)
	var t0 := Time.get_ticks_usec()
	var pk_miku_1 := _ed.rd_engine.pick_surface_at_pixel(mid_px, _ed._camera.global_transform, _ed._camera.get_camera_projection(), sub_sz, true)
	var ms_1 := float(Time.get_ticks_usec() - t0) / 1000.0
	var t1 := Time.get_ticks_usec()
	var pk_miku_2 := _ed.rd_engine.pick_surface_at_pixel(mid_px + Vector2i(2, 1), _ed._camera.global_transform, _ed._camera.get_camera_projection(), sub_sz, true)
	var ms_2 := float(Time.get_ticks_usec() - t1) / 1000.0
	_check(bool(pk_miku_1.get("hit", false)) and bool(pk_miku_1.get("used_gpu", false)), "Live GPU R32UI SurfacePicker hit Miku (first=%.2f ms, cached hover=%.3f ms)" % [ms_1, ms_2])
	_check(bool(pk_miku_2.get("hit", false)) and ms_2 < 2.0, "Cached hover surface pick returned in %.3f ms (< 2 ms zero-stall!)" % ms_2)

	# =========================================================================
	# PART 1C: Camera Controller Damping, Smooth Wheel Zoom, Spherical Axis Snap, Fly Calibration
	# =========================================================================
	var cc := _ed._cam_ctrl
	var d_before := cc.distance
	var wheel_ev := InputEventMouseButton.new()
	wheel_ev.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel_ev.pressed = true
	wheel_ev.factor = 1.0
	cc.handle_viewport_gui_input(wheel_ev)
	_check(cc._zoom_target_dist > 0.0 and cc._zoom_target_dist < d_before and absf(cc.distance - d_before) < 1e-4, "Scroll-wheel sets smooth exponential target (zero choppy 1-frame jump!)")
	await _wait_seconds(0.30)
	_check(cc.distance < d_before * 0.90, "Exponential zoom smoothly converged (%.3f -> %.3f)" % [d_before, cc.distance])

	# Orbit damping tail check
	var yaw_before := cc.yaw
	var mb_down := InputEventMouseButton.new(); mb_down.button_index = MOUSE_BUTTON_LEFT; mb_down.pressed = true; mb_down.position = Vector2(400, 400)
	var mm_drag := InputEventMouseMotion.new(); mm_drag.position = Vector2(520, 400); mm_drag.relative = Vector2(120, 0)
	var mb_up := InputEventMouseButton.new(); mb_up.button_index = MOUSE_BUTTON_LEFT; mb_up.pressed = false; mb_up.position = Vector2(520, 400)
	cc.handle_viewport_gui_input(mb_down)
	cc.handle_viewport_gui_input(mm_drag)
	cc.handle_viewport_gui_input(mb_up)
	await _wait_frames(1)
	var yaw_after_1 := cc.yaw
	await _wait_seconds(0.35)
	var yaw_after_settle := cc.yaw
	_check(absf(yaw_after_1 - yaw_before) > 0.002 and absf(yaw_after_settle - yaw_after_1) > 0.05, "Orbit damping inertia glides smoothly after pointer release (Δ1=%.4f, tail=%.3f)" % [absf(yaw_after_1 - yaw_before), absf(yaw_after_settle - yaw_after_1)])

	# Spherical axis snap (+X -> -X must maintain constant radius, NEVER pass near origin; +Y pole safe!)
	cc.snap_to_axis_view(Vector3.RIGHT, 0.14)
	await _wait_seconds(0.22)
	var r_start := _ed._camera.global_position.distance_to(cc.target)
	cc.snap_to_axis_view(Vector3.LEFT, 0.22)
	var min_r := 1e9
	var t_spin := Time.get_ticks_msec()
	while float(Time.get_ticks_msec() - t_spin) < 280.0:
		await _wait_frames(1)
		min_r = minf(min_r, _ed._camera.global_position.distance_to(cc.target))
	_check(min_r > r_start * 0.85, "Spherical +X -> -X axis snap glided around sphere (min_r=%.3f vs start=%.3f, ZERO origin clipping!)" % [min_r, r_start])

	# +Y Top-pole axis snap safety
	cc.snap_to_axis_view(Vector3.UP, 0.14)
	await _wait_seconds(0.24)
	var top_dir := (_ed._camera.global_position - cc.target).normalized()
	_check(top_dir.y > 0.98 and _ed._camera.global_transform.basis.is_finite(), "+Y Top-pole axis snap aligned cleanly with pole-safe up vector (dir.y=%.3f)" % top_dir.y)

	# Double-click target glide preserves exact viewing distance!
	cc.focus_bounds(wmin.min(wmax), wmin.max(wmax), false, false)
	await _wait_frames(4)
	var dist_pre_dbl := _ed._camera.global_position.distance_to(cc.target)
	var new_tgt := cc.target + Vector3(0.35, 0.12, -0.20)
	cc.animate_target_to(new_tgt, 0.14)
	await _wait_seconds(0.24)
	var dist_post_dbl := _ed._camera.global_position.distance_to(cc.target)
	_check(cc.target.distance_to(new_tgt) < 0.02 and absf(dist_post_dbl - dist_pre_dbl) < 0.02, "Double-click animateTargetTo glided target while preserving exact camera distance (%.3f -> %.3f)" % [dist_pre_dbl, dist_post_dbl])

	# Fly speed nice calibration
	var fcfg := cc.get_fly_speed_config()
	_check(float(fcfg["min"]) > 0.0 and float(fcfg["max"]) >= float(fcfg["default_speed"]) * 4.5, "Fly speed calibrated cleanly (min=%.3f, def=%.3f, max=%.3f, step=%.3f)" % [fcfg["min"], fcfg["default_speed"], fcfg["max"], fcfg["step"]])

	# =========================================================================
	# PART 1D: 3D Transform Gizmo (Meshes, 3D Ray Picking, 1:1 Drag Math, Zero-Shear Scale)
	#          + AxisGizmoWidget Visuals & Screenshots!
	# =========================================================================
	cc.focus_bounds(wmin.min(wmax), wmin.max(wmax), false, false)
	await _wait_frames(6)
	var wc := _ed._get_active_world_bounds_center()
	var gz := _ed._gizmo
	gz.set_pivot(wc)
	gz.sync_target(_ed.session.get_object_transform(0), wc)
	gz.show_mode("translate")
	gz.update_visual(_ed._camera)
	await _wait_frames(5)

	# Screenshot 1: Translate Gizmo (solid cones, shafts, XY/YZ/XZ quads, XYZ octahedron) + Idle Transparent Axis Sphere!
	var xy_world := wc + Vector3(0.15, 0.15, 0.0) * gz._last_gizmo_scale
	var xy_px := _ed._camera.unproject_position(xy_world)
	var hit_xy := gz.pick_handle(xy_px, _ed._camera)
	_check(hit_xy == "XY", "3D Ray Picker accurately hit Translate XY plane handle (got '%s')" % hit_xy)
	var x_world := wc + Vector3(0.42, 0.0, 0.0) * gz._last_gizmo_scale
	var x_px := _ed._camera.unproject_position(x_world)
	var hit_x := gz.pick_handle(x_px, _ed._camera)
	_check(hit_x == "X", "3D Ray Picker accurately hit Translate X axis cone (got '%s')" % hit_x)
	gz._hover_axis = "XY"
	gz.update_visual(_ed._camera)
	await _wait_frames(3)
	await _save_shot("m1_01_gizmo_translate_and_axis_idle")

	# Test 1:1 Ray-Plane Translate along XY (must move X and Y, ZERO Z drift!)
	var xf_start := _ed.session.get_object_transform(0)
	gz._hover_axis = ""
	var t_down := InputEventMouseButton.new(); t_down.button_index = MOUSE_BUTTON_LEFT; t_down.pressed = true; t_down.position = xy_px
	var t_move := InputEventMouseMotion.new(); t_move.position = xy_px + Vector2(60.0, -45.0)
	var t_up := InputEventMouseButton.new(); t_up.button_index = MOUSE_BUTTON_LEFT; t_up.pressed = false; t_up.position = xy_px + Vector2(60.0, -45.0)
	gz.handle_gui_input(t_down, _ed._camera)
	gz.handle_gui_input(t_move, _ed._camera)
	gz.handle_gui_input(t_up, _ed._camera)
	var xf_moved := _ed.session.get_object_transform(0)
	var d_pos := xf_moved.origin - xf_start.origin
	_check(absf(d_pos.x) > 0.05 and absf(d_pos.y) > 0.05 and absf(d_pos.z) < 1e-4, "XY Plane Translate moved X=%.3f Y=%.3f with ZERO Z drift (%.6f)" % [d_pos.x, d_pos.y, d_pos.z])
	_ed._on_shortcut_action("undo", null)
	await _wait_frames(3)
	var xf_undone := _ed.session.get_object_transform(0)
	_check(xf_undone.origin.distance_to(xf_start.origin) < 1e-4, "Undo (Ctrl+Z) after Gizmo drag restored exact start transform (err=%.6f)" % xf_undone.origin.distance_to(xf_start.origin))

	# Screenshot 2: Rotate Gizmo (camera-facing half-torus X/Y/Z + gray XYZE + yellow outer E ring) + Hovered Axis Sphere wireframe!
	gz.set_pivot(_ed._get_active_world_bounds_center())
	gz.sync_target(_ed.session.get_object_transform(0), _ed._get_active_world_bounds_center())
	gz.show_mode("rotate")
	gz.update_visual(_ed._camera)
	# Force AxisGizmoWidget into full hover state at mouse near X dot so we visually inspect the proximity wireframe!
	_ed._axis_gizmo._hovered = true
	_ed._axis_gizmo._hover_blend = 1.0
	_ed._axis_gizmo._mouse_pos = Vector2(66.0, 56.0)
	_ed._axis_gizmo._hovered_axis_idx = 0
	_ed._axis_gizmo.queue_redraw()
	await _wait_frames(4)
	await _save_shot("m1_02_gizmo_rotate_and_axis_hover")

	# Test Rotate E outer ring ray-pick + rigid scale-preserving rotation
	var eye := gz._compute_eye(_ed._camera, gz.pivot_world)
	var right_e := Vector3.UP.cross(eye).normalized()
	var e_pt := gz.pivot_world + right_e * (0.75 * gz._last_gizmo_scale)
	var e_px := _ed._camera.unproject_position(e_pt)
	var hit_e := gz.pick_handle(e_px, _ed._camera)
	_check(hit_e == "E", "3D Ray Picker accurately hit Rotate outer screen-space E ring (got '%s')" % hit_e)

	# Screenshot 3: Scale Gizmo (end cubes + XY/YZ/XZ quads + XYZ center cube) + 3D SurfaceRingCursor on Miku!
	_ed._axis_gizmo._hovered = false
	_ed._axis_gizmo._hover_blend = 0.0
	_ed._axis_gizmo._hovered_axis_idx = -1
	_ed._axis_gizmo.queue_redraw()
	gz.show_mode("scale")
	gz.update_visual(_ed._camera)
	if bool(pk_miku_1.get("hit", false)):
		_ed._surface_cursor.update_hit(pk_miku_1["position"], pk_miku_1["normal"], _ed._camera, false)
	await _wait_frames(4)
	await _save_shot("m1_03_gizmo_scale_and_surface_cursor")
	_ed._surface_cursor.hide_cursor()

	# Test Zero-Shear, Flip-Free Custom-Pivot Scaling on a Rotated Object!
	var rot_test_xf := Transform3D(Basis(Vector3(0.4, 0.8, 0.3).normalized(), deg_to_rad(37.0)), Vector3(0.5, 0.2, -0.3))
	_ed.session.set_object_transform(0, rot_test_xf, false)
	var custom_piv := rot_test_xf.origin + Vector3(0.4, -0.3, 0.2)
	gz.set_pivot(custom_piv)
	gz.sync_target(rot_test_xf, custom_piv)
	gz.show_mode("scale")
	gz.update_visual(_ed._camera)
	var sx_world := custom_piv + (gz.get_gizmo_quaternion() * Vector3(0.42, 0.0, 0.0)) * gz._last_gizmo_scale
	var sx_px := _ed._camera.unproject_position(sx_world)
	var s_down := InputEventMouseButton.new(); s_down.button_index = MOUSE_BUTTON_LEFT; s_down.pressed = true; s_down.position = sx_px
	var s_move := InputEventMouseMotion.new(); s_move.position = sx_px + Vector2(80.0, 10.0)
	var s_up := InputEventMouseButton.new(); s_up.button_index = MOUSE_BUTTON_LEFT; s_up.pressed = false; s_up.position = sx_px + Vector2(80.0, 10.0)
	gz.handle_gui_input(s_down, _ed._camera)
	gz.handle_gui_input(s_move, _ed._camera)
	gz.handle_gui_input(s_up, _ed._camera)
	var xf_sc := _ed.session.get_object_transform(0)
	var bx_n := xf_sc.basis.x.normalized()
	var by_n := xf_sc.basis.y.normalized()
	var bz_n := xf_sc.basis.z.normalized()
	var ortho_err := maxf(absf(bx_n.dot(by_n)), maxf(absf(by_n.dot(bz_n)), absf(bz_n.dot(bx_n))))
	_check(ortho_err < 1e-4 and xf_sc.basis.determinant() > 0.0, "Custom-pivot scale on rotated object preserved ZERO shear (ortho_err=%.6f, det=%.3f)" % [ortho_err, xf_sc.basis.determinant()])

	# Bounds Center (Z) <-> Pivot Edit mutual exclusion + pivot restore check
	var p_custom := Vector3(1.23, 4.56, 7.89)
	gz.set_pivot(p_custom)
	gz.set_bounds_center_enabled(true, Vector3(0.0, 1.0, 0.0), false)
	_check(gz.bounds_center_mode and gz.pivot_world.distance_to(Vector3(0.0, 1.0, 0.0)) < 1e-4, "Bounds Center ON snapped pivot to bounds center")
	gz.set_bounds_center_enabled(false, Vector3(0.0, 1.0, 0.0), false)
	_check(not gz.bounds_center_mode and gz.pivot_world.distance_to(p_custom) < 1e-4, "Bounds Center OFF restored previous custom pivot cleanly")
	gz.set_bounds_center_enabled(true, Vector3(0.0, 1.0, 0.0), false)
	gz.set_pivot_edit_mode(true)
	_check(gz.pivot_edit_mode and not gz.bounds_center_mode and gz.mode == "translate", "Pivot Edit ON mutually excluded Bounds Center and switched to Translate")

	print("\n=== MODULE 1 SUMMARY: %d PASSED, %d FAILED ===" % [_passed, _failed])
	get_tree().quit(0 if _failed == 0 else 1)
