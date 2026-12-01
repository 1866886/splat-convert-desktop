class_name SplatTransformGizmo
extends Node3D

## 1:1 Port of V1.9 vendor/TransformControls.js + viewport.js Pivot/Transform Integration
## - Real 3D solid meshes for Translate (double cones, shafts, XY/YZ/XZ plane quads, XYZ octahedron),
##   Rotate (camera-facing half-torus X/Y/Z rings, XYZE gray trackball ring, E outer yellow screen ring),
##   and Scale (shafts, double end cubes, XY/YZ/XZ plane quads, XYZ center cube), plus live drag helpers.
## - Exact screen-space scaling (size = 0.85, Persp & Ortho), camera-alignment auto-hide
##   (AXIS_HIDE_THRESHOLD=0.99, PLANE_HIDE_THRESHOLD=0.20), and component-aware yellow highlight.
## - Exact 3D ray-vs-collider picking & 1:1 ray-plane mathematical drag projection (Persp & Ortho).
## - Exact V1.9 shear-free, flip-free, rotation-locked custom-pivot scaling & rigid rotate/translate.
## - Mutual-exclusion Bounds Center (Z) with saved pivot restore, Pivot Edit mode, Ctrl+Drag Duplicate.

signal transform_changed(new_xform: Transform3D, committed: bool)
signal ctrl_duplicate_requested()
signal dragging_changed(dragging: bool)

const GIZMO_SIZE := 0.85
const AXIS_HIDE_THRESHOLD := 0.99
const PLANE_HIDE_THRESHOLD := 0.20

const COL_RED := Color(1.0, 0.0, 0.0, 1.0)
const COL_GREEN := Color(0.0, 1.0, 0.0, 1.0)
const COL_BLUE := Color(0.0, 0.0, 1.0, 1.0)
const COL_RED_TRANS := Color(1.0, 0.0, 0.0, 0.50)
const COL_GREEN_TRANS := Color(0.0, 1.0, 0.0, 0.50)
const COL_BLUE_TRANS := Color(0.0, 0.0, 1.0, 0.50)
const COL_WHITE_TRANS := Color(1.0, 1.0, 1.0, 0.25)
const COL_YELLOW_TRANS := Color(1.0, 1.0, 0.0, 0.25)
const COL_YELLOW := Color(1.0, 1.0, 0.0, 1.0)
const COL_GRAY := Color(0.471, 0.471, 0.471, 1.0)
const COL_HELPER := Color(1.0, 1.0, 1.0, 0.50)

var mode: String = "none" # "none" | "translate" | "rotate" | "scale"
var local_space: bool = false
var bounds_center_mode: bool = false
var pivot_edit_mode: bool = false
var uniform_scale_lock: bool = false

var target_xform: Transform3D = Transform3D.IDENTITY
var pivot_world: Vector3 = Vector3.ZERO
var _saved_pivot_before_bounds: Vector3 = Vector3.ZERO
var _has_saved_pivot_before_bounds: bool = false
var _prev_mode_before_pivot_edit: String = "translate"

# 3D handle visual roots & per-handle records: [{name, node, mat, base_color, mode, is_helper}]
var _root_translate: Node3D
var _root_rotate: Node3D
var _root_scale: Node3D
var _handles_by_mode: Dictionary = {"translate": [], "rotate": [], "scale": []}

# Drag helper overlay lines & start/end markers
var _helper_imm: ImmediateMesh
var _helper_inst: MeshInstance3D
var _helper_start_dot: MeshInstance3D
var _helper_end_dot: MeshInstance3D

# Live state
var _dragging: bool = false
var _active_axis: String = "" # "" | "X" | "Y" | "Z" | "XY" | "YZ" | "XZ" | "XYZ" | "E" | "XYZE"
var _hover_axis: String = ""
var _last_gizmo_scale: float = 0.25
var _last_eye: Vector3 = Vector3(0, 0, 1)
var _last_cam_quat: Quaternion = Quaternion.IDENTITY

# Drag snapshot (exact TransformControls.js + viewport.js pivot math)
var _drag_start_xform: Transform3D = Transform3D.IDENTITY
var _drag_start_pivot_pos: Vector3 = Vector3.ZERO
var _drag_start_pivot_quat: Quaternion = Quaternion.IDENTITY
var _drag_start_pivot_quat_inv: Quaternion = Quaternion.IDENTITY
var _drag_start_basis_rot: Basis = Basis.IDENTITY
var _drag_start_world_quat: Quaternion = Quaternion.IDENTITY
var _drag_start_scale: Vector3 = Vector3.ONE
var _drag_plane_origin: Vector3 = Vector3.ZERO
var _drag_plane_normal: Vector3 = Vector3.UP
var _drag_point_start: Vector3 = Vector3.ZERO
var _drag_point_end: Vector3 = Vector3.ZERO
var _drag_rotation_axis: Vector3 = Vector3.UP
var _drag_rotation_angle: float = 0.0
var _drag_space: String = "world"
var _ctrl_dup_fired: bool = false

func _ready() -> void:
	_build_all_gizmo_meshes()
	visible = false

func is_dragging() -> bool:
	return _dragging

func get_drag_start_xform() -> Transform3D:
	return _drag_start_xform

func get_active_or_hover_axis() -> String:
	return _active_axis if _dragging else _hover_axis

func set_mode(next_mode: String) -> void:
	if mode == next_mode and next_mode != "none" and visible:
		hide_gizmo()
		return
	if next_mode == "none":
		hide_gizmo()
		return
	if pivot_edit_mode and next_mode != "translate":
		set_pivot_edit_mode(false)
	mode = next_mode
	visible = true
	_hover_axis = ""
	_active_axis = ""
	_sync_mode_visibility()

func show_mode(next_mode: String) -> void:
	if next_mode == "none":
		hide_gizmo()
		return
	mode = next_mode
	visible = true
	_hover_axis = ""
	_active_axis = ""
	_sync_mode_visibility()

func hide_gizmo() -> void:
	if pivot_edit_mode:
		pivot_edit_mode = false
	mode = "none"
	visible = false
	_dragging = false
	_active_axis = ""
	_hover_axis = ""
	_sync_mode_visibility()
	if _helper_imm != null:
		_helper_imm.clear_surfaces()
	if _helper_start_dot != null:
		_helper_start_dot.visible = false
	if _helper_end_dot != null:
		_helper_end_dot.visible = false

func set_bounds_center_enabled(on: bool, bounds_center: Vector3, skip_restore: bool = false) -> void:
	if on == bounds_center_mode:
		return
	bounds_center_mode = on
	if bounds_center_mode:
		if pivot_edit_mode:
			pivot_edit_mode = false
		_saved_pivot_before_bounds = pivot_world
		_has_saved_pivot_before_bounds = true
		pivot_world = bounds_center
	else:
		if not skip_restore and _has_saved_pivot_before_bounds:
			pivot_world = _saved_pivot_before_bounds
		_has_saved_pivot_before_bounds = false

func set_pivot_edit_mode(on: bool) -> void:
	if on == pivot_edit_mode:
		return
	pivot_edit_mode = on
	if pivot_edit_mode:
		if bounds_center_mode:
			bounds_center_mode = false
			_has_saved_pivot_before_bounds = false
		_prev_mode_before_pivot_edit = mode if mode != "none" else "translate"
		mode = "translate"
		visible = true
		_sync_mode_visibility()
	else:
		mode = _prev_mode_before_pivot_edit if _prev_mode_before_pivot_edit != "none" else "translate"
		_sync_mode_visibility()

func sync_target(xform: Transform3D, bounds_center: Vector3) -> void:
	target_xform = xform
	if bounds_center_mode and not _dragging and not pivot_edit_mode:
		pivot_world = bounds_center

func set_pivot(world_pt: Vector3) -> void:
	bounds_center_mode = false
	_has_saved_pivot_before_bounds = false
	pivot_world = world_pt

func get_gizmo_basis() -> Basis:
	var use_local := (mode == "scale") or local_space
	if use_local:
		return target_xform.basis.orthonormalized()
	return Basis.IDENTITY

func get_gizmo_quaternion() -> Quaternion:
	return get_gizmo_basis().get_rotation_quaternion()

func _compute_screen_factor(cam: Camera3D, world_pos: Vector3) -> float:
	if cam.projection == Camera3D.PROJECTION_ORTHOGONAL:
		return maxf(0.02, cam.size)
	var dist := maxf(0.02, world_pos.distance_to(cam.global_position))
	var fov_fac := minf(1.9 * tan(deg_to_rad(cam.fov) * 0.5), 7.0)
	return maxf(0.02, dist * fov_fac)

func _compute_eye(cam: Camera3D, world_pos: Vector3) -> Vector3:
	if cam.projection == Camera3D.PROJECTION_ORTHOGONAL:
		return cam.global_transform.basis.z.normalized() # -forward = toward viewer!
	var v := cam.global_position - world_pos
	return v.normalized() if v.length_squared() > 1e-10 else Vector3(0, 0, 1)

func _sync_mode_visibility() -> void:
	if _root_translate != null:
		_root_translate.visible = visible and (mode == "translate")
	if _root_rotate != null:
		_root_rotate.visible = visible and (mode == "rotate")
	if _root_scale != null:
		_root_scale.visible = visible and (mode == "scale")

func update_visual(cam: Camera3D) -> void:
	_sync_mode_visibility()
	if not visible or mode == "none" or cam == null:
		if _helper_imm != null:
			_helper_imm.clear_surfaces()
		if _helper_start_dot != null:
			_helper_start_dot.visible = false
		if _helper_end_dot != null:
			_helper_end_dot.visible = false
		return

	var factor := _compute_screen_factor(cam, pivot_world)
	var gizmo_scale := factor * GIZMO_SIZE / 4.0
	_last_gizmo_scale = gizmo_scale
	var eye := _compute_eye(cam, pivot_world)
	_last_eye = eye
	_last_cam_quat = cam.global_transform.basis.orthonormalized().get_rotation_quaternion()

	var q_space := get_gizmo_quaternion()
	var q_space_inv := q_space.inverse()
	var align_vec := q_space_inv * eye
	var active_ax := _active_axis if _dragging else _hover_axis

	var handles: Array = _handles_by_mode.get(mode, [])
	for rec in handles:
		var h_node: Node3D = rec["node"]
		var h_name: String = rec["name"]
		var h_mat: StandardMaterial3D = rec["mat"]
		var base_col: Color = rec["base_color"]

		h_node.visible = true
		h_node.global_position = pivot_world
		h_node.scale = Vector3.ONE * gizmo_scale

		if mode == "translate" or mode == "scale":
			h_node.global_transform.basis = Basis(q_space) * Basis.from_scale(Vector3.ONE * gizmo_scale)
			# Exact TransformControls.js AXIS_HIDE_THRESHOLD (0.99) & PLANE_HIDE_THRESHOLD (0.20)
			if h_name == "X":
				if absf((q_space * Vector3.RIGHT).dot(eye)) > AXIS_HIDE_THRESHOLD:
					h_node.visible = false
			elif h_name == "Y":
				if absf((q_space * Vector3.UP).dot(eye)) > AXIS_HIDE_THRESHOLD:
					h_node.visible = false
			elif h_name == "Z":
				if absf((q_space * Vector3.BACK).dot(eye)) > AXIS_HIDE_THRESHOLD:
					h_node.visible = false
			elif h_name == "XY":
				if absf((q_space * Vector3.BACK).dot(eye)) < PLANE_HIDE_THRESHOLD:
					h_node.visible = false
			elif h_name == "YZ":
				if absf((q_space * Vector3.RIGHT).dot(eye)) < PLANE_HIDE_THRESHOLD:
					h_node.visible = false
			elif h_name == "XZ":
				if absf((q_space * Vector3.UP).dot(eye)) < PLANE_HIDE_THRESHOLD:
					h_node.visible = false
		elif mode == "rotate":
			var h_q := q_space
			if h_name == "E" or h_name == "XYZE":
				h_q = _look_quat_z_toward(eye, Vector3.UP)
			elif h_name == "X":
				h_q = q_space * Quaternion(Vector3.RIGHT, atan2(-align_vec.y, align_vec.z))
			elif h_name == "Y":
				h_q = q_space * Quaternion(Vector3.UP, atan2(align_vec.x, align_vec.z))
			elif h_name == "Z":
				h_q = q_space * Quaternion(Vector3.BACK, atan2(align_vec.y, align_vec.x))
			h_node.global_transform.basis = Basis(h_q) * Basis.from_scale(Vector3.ONE * gizmo_scale)

		# Exact TransformControls.js component-aware yellow highlight!
		# Hovering "XY" highlights "XY", "X", AND "Y" in solid yellow (#ffff00, alpha=1.0)!
		var highlighted := false
		if not active_ax.is_empty():
			if h_name == active_ax:
				highlighted = true
			elif h_name.length() == 1 and active_ax.contains(h_name):
				highlighted = true
		h_mat.albedo_color = COL_YELLOW if highlighted else base_col

	_update_helpers(q_space, eye, gizmo_scale, active_ax)

func _update_helpers(q_space: Quaternion, eye: Vector3, gizmo_scale: float, active_ax: String) -> void:
	_helper_imm.clear_surfaces()
	_helper_start_dot.visible = false
	_helper_end_dot.visible = false
	if active_ax.is_empty():
		return

	var extent := maxf(20.0, gizmo_scale * 240.0)
	var line_origin := _drag_start_pivot_pos if _dragging else pivot_world
	var lines: Array[PackedVector3Array] = []

	if mode == "translate" or mode == "scale":
		var u_x := q_space * Vector3.RIGHT
		var u_y := q_space * Vector3.UP
		var u_z := q_space * Vector3.BACK
		if active_ax.contains("X"):
			lines.append(PackedVector3Array([line_origin - u_x * extent, line_origin + u_x * extent]))
		if active_ax.contains("Y"):
			lines.append(PackedVector3Array([line_origin - u_y * extent, line_origin + u_y * extent]))
		if active_ax.contains("Z"):
			lines.append(PackedVector3Array([line_origin - u_z * extent, line_origin + u_z * extent]))
		if mode == "translate" and _dragging:
			lines.append(PackedVector3Array([_drag_start_pivot_pos, pivot_world]))
			_helper_start_dot.global_position = _drag_start_pivot_pos
			_helper_start_dot.scale = Vector3.ONE * (gizmo_scale * 0.14)
			_helper_start_dot.visible = true
			_helper_end_dot.global_position = pivot_world
			_helper_end_dot.scale = Vector3.ONE * (gizmo_scale * 0.14)
			_helper_end_dot.visible = true
	elif mode == "rotate":
		if active_ax == "X" or active_ax == "Y" or active_ax == "Z":
			var u_dir := Vector3.RIGHT if active_ax == "X" else (Vector3.UP if active_ax == "Y" else Vector3.BACK)
			var ax_w := q_space * u_dir
			if absf(ax_w.dot(eye)) <= 0.9:
				lines.append(PackedVector3Array([pivot_world - ax_w * extent, pivot_world + ax_w * extent]))
		elif active_ax == "XYZE" and _dragging and _drag_rotation_axis.length_squared() > 1e-6:
			var ax_w := _drag_rotation_axis.normalized()
			lines.append(PackedVector3Array([pivot_world - ax_w * extent, pivot_world + ax_w * extent]))

	if lines.size() > 0:
		_helper_imm.surface_begin(Mesh.PRIMITIVE_LINES)
		for seg in lines:
			_helper_imm.surface_add_vertex(seg[0])
			_helper_imm.surface_add_vertex(seg[1])
		_helper_imm.surface_end()

func handle_gui_input(event: InputEvent, cam: Camera3D) -> bool:
	if not visible or mode == "none" or cam == null:
		return false

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				var hit_ax := pick_handle(mb.position, cam)
				if not hit_ax.is_empty():
					return _begin_drag(hit_ax, mb.position, cam, mb.ctrl_pressed or mb.meta_pressed)
			elif _dragging:
				_end_drag()
				return true

	if event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if not _dragging:
			_hover_axis = pick_handle(mm.position, cam)
			return false
		_update_drag(mm.position, cam)
		return true

	return false

func _begin_drag(hit_ax: String, mouse_pos: Vector2, cam: Camera3D, ctrl_down: bool) -> bool:
	_active_axis = hit_ax
	_hover_axis = hit_ax
	_ctrl_dup_fired = false

	# Exact V1.9 viewport.js Ctrl+Drag Translate Duplicate & Move!
	if mode == "translate" and ctrl_down and not pivot_edit_mode:
		_ctrl_dup_fired = true
		ctrl_duplicate_requested.emit()

	_drag_space = "local" if mode == "scale" else ("world" if hit_ax in ["E", "XYZE", "XYZ"] else ("local" if local_space else "world"))
	_drag_start_xform = target_xform
	_drag_start_pivot_pos = pivot_world
	_drag_start_pivot_quat = get_gizmo_quaternion()
	_drag_start_pivot_quat_inv = _drag_start_pivot_quat.inverse()
	_drag_start_basis_rot = target_xform.basis.orthonormalized()
	_drag_start_world_quat = _drag_start_basis_rot.get_rotation_quaternion()
	_drag_start_scale = Vector3(
		maxf(0.002, target_xform.basis.x.length()),
		maxf(0.002, target_xform.basis.y.length()),
		maxf(0.002, target_xform.basis.z.length()),
	)

	var eye := _compute_eye(cam, _drag_start_pivot_pos)
	_drag_plane_origin = _drag_start_pivot_pos
	_drag_plane_normal = _compute_drag_plane_normal(mode, hit_ax, _drag_space, _drag_start_pivot_quat, eye)

	var hit_pt := _intersect_mouse_plane(mouse_pos, cam, _drag_plane_origin, _drag_plane_normal)
	if not hit_pt["ok"]:
		_drag_plane_normal = eye
		hit_pt = _intersect_mouse_plane(mouse_pos, cam, _drag_plane_origin, _drag_plane_normal)
	_drag_point_start = Vector3(hit_pt["point"]) - _drag_start_pivot_pos if hit_pt["ok"] else Vector3.ZERO
	_drag_point_end = _drag_point_start
	_drag_rotation_axis = Vector3.UP
	_drag_rotation_angle = 0.0

	_dragging = true
	dragging_changed.emit(true)
	return true

func _update_drag(mouse_pos: Vector2, cam: Camera3D) -> void:
	var hit_pt := _intersect_mouse_plane(mouse_pos, cam, _drag_plane_origin, _drag_plane_normal)
	if not hit_pt["ok"]:
		return
	_drag_point_end = Vector3(hit_pt["point"]) - _drag_start_pivot_pos
	var offset := _drag_point_end - _drag_point_start
	var eye := _compute_eye(cam, _drag_start_pivot_pos)

	if mode == "translate":
		var local_off := offset
		if _drag_space == "local" and _active_axis != "XYZ":
			local_off = _drag_start_pivot_quat_inv * offset
		if not _active_axis.contains("X"):
			local_off.x = 0.0
		if not _active_axis.contains("Y"):
			local_off.y = 0.0
		if not _active_axis.contains("Z"):
			local_off.z = 0.0
		var world_shift := (_drag_start_pivot_quat * local_off) if (_drag_space == "local" and _active_axis != "XYZ") else local_off

		pivot_world = _drag_start_pivot_pos + world_shift
		if pivot_edit_mode:
			return
		target_xform = Transform3D(_drag_start_xform.basis, _drag_start_xform.origin + world_shift)
		transform_changed.emit(target_xform, false)
		return

	if mode == "rotate":
		var rot_speed: float
		if cam.projection == Camera3D.PROJECTION_ORTHOGONAL:
			rot_speed = 20.0 / maxf(0.05, cam.size * 1.1)
		else:
			rot_speed = 20.0 / maxf(0.05, _drag_start_pivot_pos.distance_to(cam.global_position))

		var in_plane := false
		if _active_axis == "XYZE":
			var ax := offset.cross(eye)
			if ax.length_squared() < 1e-10:
				return
			_drag_rotation_axis = ax.normalized()
			_drag_rotation_angle = offset.dot(_drag_rotation_axis.cross(eye)) * rot_speed
		elif _active_axis == "X" or _active_axis == "Y" or _active_axis == "Z":
			var unit_ax := Vector3.RIGHT if _active_axis == "X" else (Vector3.UP if _active_axis == "Y" else Vector3.BACK)
			var world_ax := (_drag_start_pivot_quat * unit_ax) if _drag_space == "local" else unit_ax
			_drag_rotation_axis = world_ax.normalized()
			var tangent := _drag_rotation_axis.cross(eye)
			if tangent.length() < 1e-4:
				in_plane = true
			else:
				_drag_rotation_angle = offset.dot(tangent.normalized()) * rot_speed

		if _active_axis == "E" or in_plane:
			_drag_rotation_axis = eye
			var sn := _drag_point_start.normalized()
			var en := _drag_point_end.normalized()
			if sn.length_squared() < 1e-8 or en.length_squared() < 1e-8:
				return
			var ang := acos(clampf(sn.dot(en), -1.0, 1.0))
			var sign_dir := 1.0 if en.cross(sn).dot(eye) < 0.0 else -1.0
			_drag_rotation_angle = ang * sign_dir

		if absf(_drag_rotation_angle) < 1e-7 or _drag_rotation_axis.length_squared() < 1e-8:
			target_xform = _drag_start_xform
		else:
			# Rigid orthogonal rotation around _drag_start_pivot_pos preserving exact start scale!
			var rot_q := Quaternion(_drag_rotation_axis.normalized(), _drag_rotation_angle)
			var rot_b := Basis(rot_q)
			var new_rot_b := (rot_b * _drag_start_basis_rot).orthonormalized()
			var new_b := Basis(
				new_rot_b.x * _drag_start_scale.x,
				new_rot_b.y * _drag_start_scale.y,
				new_rot_b.z * _drag_start_scale.z,
			)
			var rel := _drag_start_xform.origin - _drag_start_pivot_pos
			target_xform = Transform3D(new_b, _drag_start_pivot_pos + rot_b * rel)
		transform_changed.emit(target_xform, false)
		return

	if mode == "scale":
		# Exact V1.9 TransformControls.js lines 396-453 anti-flip, anti-zero-div scale calculation!
		var factor := _compute_screen_factor(cam, _drag_start_pivot_pos)
		var handle_ref_len := maxf(1e-4, factor * GIZMO_SIZE * 0.125)
		var sx := 1.0
		var sy := 1.0
		var sz := 1.0

		if _active_axis == "XYZ":
			var cam_right := cam.global_transform.basis.x.normalized()
			var cam_up := cam.global_transform.basis.y.normalized()
			var proj := (offset.dot(cam_right) + offset.dot(cam_up)) * 0.70710678
			var d := clampf(exp((proj / handle_ref_len) * 0.85), 0.02, 100.0)
			sx = d; sy = d; sz = d
		else:
			var ps_l := _drag_start_pivot_quat_inv * _drag_point_start
			var pe_l := _drag_start_pivot_quat_inv * _drag_point_end
			if _active_axis.contains("X"):
				sx = _calc_axis_scale(ps_l.x, pe_l.x, handle_ref_len)
			if _active_axis.contains("Y"):
				sy = _calc_axis_scale(ps_l.y, pe_l.y, handle_ref_len)
			if _active_axis.contains("Z"):
				sz = _calc_axis_scale(ps_l.z, pe_l.z, handle_ref_len)

		if uniform_scale_lock or Input.is_key_pressed(KEY_SHIFT):
			var u := sx
			if _active_axis == "Y":
				u = sy
			elif _active_axis == "Z":
				u = sz
			elif _active_axis != "X":
				u = pow(maxf(1e-6, sx * sy * sz), 1.0 / 3.0)
			sx = u; sy = u; sz = u

		# Exact V1.9 viewport.js lines 617-649: Shear-free, flip-free, rotation-locked scale around pivot!
		var rel_p := _drag_start_pivot_quat_inv * (_drag_start_xform.origin - _drag_start_pivot_pos)
		rel_p = Vector3(rel_p.x * sx, rel_p.y * sy, rel_p.z * sz)
		var next_origin := _drag_start_pivot_pos + (_drag_start_pivot_quat * rel_p)

		var q_node_to_pivot := _drag_start_pivot_quat_inv * _drag_start_world_quat
		var bx := q_node_to_pivot * Vector3.RIGHT
		var fx := Vector3(bx.x * sx, bx.y * sy, bx.z * sz).length()
		var by := q_node_to_pivot * Vector3.UP
		var fy := Vector3(by.x * sx, by.y * sy, by.z * sz).length()
		var bz := q_node_to_pivot * Vector3.BACK
		var fz := Vector3(bz.x * sx, bz.y * sy, bz.z * sz).length()

		var ns := Vector3(
			maxf(0.002, _drag_start_scale.x * fx),
			maxf(0.002, _drag_start_scale.y * fy),
			maxf(0.002, _drag_start_scale.z * fz),
		)
		var new_b := Basis(
			_drag_start_basis_rot.x * ns.x,
			_drag_start_basis_rot.y * ns.y,
			_drag_start_basis_rot.z * ns.z,
		)
		target_xform = Transform3D(new_b, next_origin)
		transform_changed.emit(target_xform, false)

func _end_drag() -> void:
	var was_pivot_edit := pivot_edit_mode
	_dragging = false
	_active_axis = ""
	dragging_changed.emit(false)
	if not was_pivot_edit and not target_xform.is_equal_approx(_drag_start_xform):
		transform_changed.emit(target_xform, true)

static func _calc_axis_scale(start_val: float, end_val: float, handle_ref_len: float) -> float:
	var sgn := 1.0 if start_val >= 0.0 else -1.0
	var denom := maxf(absf(start_val), handle_ref_len * 0.55)
	var raw := 1.0 + ((end_val - start_val) * sgn) / denom
	if not is_finite(raw):
		return 1.0
	return clampf(raw, 0.02, 100.0)

## Exact TransformControlsPlane normal calculation (TransformControls.js lines 1511-1580)
static func _compute_drag_plane_normal(p_mode: String, axis: String, space: String, q_space: Quaternion, eye: Vector3) -> Vector3:
	if p_mode == "rotate" or axis == "XYZ" or axis == "E" or axis == "XYZE":
		return eye
	var v1 := (q_space * Vector3.RIGHT) if space == "local" else Vector3.RIGHT
	var v2 := (q_space * Vector3.UP) if space == "local" else Vector3.UP
	var v3 := (q_space * Vector3.BACK) if space == "local" else Vector3.BACK
	var n := Vector3.ZERO
	match axis:
		"X":
			n = v1.cross(eye.cross(v1))
		"Y":
			n = v2.cross(eye.cross(v2))
		"Z":
			n = v3.cross(eye.cross(v3))
		"XY":
			n = v3
		"YZ":
			n = v1
		"XZ":
			n = v2
	return n.normalized() if n.length_squared() > 1e-8 else eye

func _intersect_mouse_plane(mouse_pos: Vector2, cam: Camera3D, plane_origin: Vector3, plane_normal: Vector3) -> Dictionary:
	var ro := cam.project_ray_origin(mouse_pos)
	var rd := cam.project_ray_normal(mouse_pos)
	var denom := rd.dot(plane_normal)
	if absf(denom) < 1e-6:
		return {"ok": false}
	var t := (plane_origin - ro).dot(plane_normal) / denom
	if t < -1e5 or t > 1e6:
		return {"ok": false}
	return {"ok": true, "point": ro + rd * t, "t": t}

## Exact 3D Ray-vs-Collider handle picker (matching TransformControls.js pickerTranslate/pickerRotate/pickerScale!)
func pick_handle(mouse_pos: Vector2, cam: Camera3D) -> String:
	if not visible or mode == "none" or cam == null:
		return ""
	if cam.projection == Camera3D.PROJECTION_PERSPECTIVE and cam.is_position_behind(pivot_world):
		return ""

	var factor := _compute_screen_factor(cam, pivot_world)
	var gizmo_scale := maxf(1e-5, factor * GIZMO_SIZE / 4.0)
	var eye := _compute_eye(cam, pivot_world)
	var q_space := get_gizmo_quaternion()
	var q_inv := q_space.inverse()

	var ro_w := cam.project_ray_origin(mouse_pos)
	var rd_w := cam.project_ray_normal(mouse_pos).normalized()
	var ro := q_inv * ((ro_w - pivot_world) / gizmo_scale)
	var rd := (q_inv * rd_w).normalized()
	var eye_l := (q_inv * eye).normalized()

	var best_name := ""
	var best_t := 1e20

	if mode == "translate" or mode == "scale":
		# 1. Center XYZ handle (Octahedron/Cube radius ~0.16)
		var t_xyz := _ray_sphere_t(ro, rd, Vector3.ZERO, 0.16)
		if t_xyz >= 0.0 and t_xyz < best_t:
			best_t = t_xyz
			best_name = "XYZ"

		# 2. Plane handles XY / YZ / XZ (0.20x0.20 quads centered at 0.15, respecting PLANE_HIDE_THRESHOLD)
		if absf((q_space * Vector3.BACK).dot(eye)) >= PLANE_HIDE_THRESHOLD:
			var t_xy := _ray_axis_quad_t(ro, rd, 2, 0.05, 0.25, 0.05, 0.25)
			if t_xy >= 0.0 and t_xy < best_t:
				best_t = t_xy; best_name = "XY"
		if absf((q_space * Vector3.RIGHT).dot(eye)) >= PLANE_HIDE_THRESHOLD:
			var t_yz := _ray_axis_quad_t(ro, rd, 0, 0.05, 0.25, 0.05, 0.25)
			if t_yz >= 0.0 and t_yz < best_t:
				best_t = t_yz; best_name = "YZ"
		if absf((q_space * Vector3.UP).dot(eye)) >= PLANE_HIDE_THRESHOLD:
			var t_xz := _ray_axis_quad_t(ro, rd, 1, 0.05, 0.25, 0.05, 0.25)
			if t_xz >= 0.0 and t_xz < best_t:
				best_t = t_xz; best_name = "XZ"

		# 3. Single axis handles X / Y / Z (double tapered picker cones along [-0.6..+0.6], respecting AXIS_HIDE_THRESHOLD)
		var axis_defs := [
			["X", Vector3.RIGHT],
			["Y", Vector3.UP],
			["Z", Vector3.BACK],
		]
		for ad in axis_defs:
			var aname: String = ad[0]
			var adir: Vector3 = ad[1]
			if absf((q_space * adir).dot(eye)) > AXIS_HIDE_THRESHOLD:
				continue
			var t_ax := _ray_double_axis_cone_t(ro, rd, adir, 0.62)
			if t_ax >= 0.0 and t_ax < best_t:
				best_t = t_ax; best_name = aname

	elif mode == "rotate":
		# 1. X / Y / Z front-facing half-torus rings (R=0.50, tube pick radius=0.095)
		var ring_defs := [
			["X", Vector3.RIGHT, atan2(-eye_l.y, eye_l.z)],
			["Y", Vector3.UP, atan2(eye_l.x, eye_l.z)],
			["Z", Vector3.BACK, atan2(eye_l.y, eye_l.x)],
		]
		for rd_item in ring_defs:
			var rname: String = rd_item[0]
			var rax: Vector3 = rd_item[1]
			var rot_ang: float = float(rd_item[2])
			var t_r := _ray_half_ring_t(ro, rd, rname, rax, rot_ang, 0.50, 0.095)
			if t_r >= 0.0 and t_r < best_t:
				best_t = t_r; best_name = rname

		# 2. Outer E screen-space ring (R=0.75, tube pick radius=0.10)
		var t_e := _ray_facing_ring_t(ro, rd, eye_l, 0.75, 0.10)
		if t_e >= 0.0 and t_e < best_t:
			best_t = t_e; best_name = "E"

		# 3. Inner XYZE trackball sphere (r=0.25)
		var t_ball := _ray_sphere_t(ro, rd, Vector3.ZERO, 0.25)
		if t_ball >= 0.0 and t_ball < best_t:
			best_t = t_ball; best_name = "XYZE"

	return best_name

# ============================================================================
# Analytical 3D Ray-Primitive Intersectors (gizmo local scaled space)
# ============================================================================

static func _ray_sphere_t(ro: Vector3, rd: Vector3, center: Vector3, radius: float) -> float:
	var oc := ro - center
	var b := oc.dot(rd)
	var c := oc.dot(oc) - radius * radius
	var disc := b * b - c
	if disc < 0.0:
		return -1.0
	var s := sqrt(disc)
	var t0 := -b - s
	if t0 >= 0.0:
		return t0
	var t1 := -b + s
	return t1 if t1 >= 0.0 else -1.0

static func _ray_axis_quad_t(ro: Vector3, rd: Vector3, normal_axis: int, u_min: float, u_max: float, v_min: float, v_max: float) -> float:
	var denom: float = rd[normal_axis]
	if absf(denom) < 1e-6:
		return -1.0
	var t := -ro[normal_axis] / denom
	if t < 0.0:
		return -1.0
	var p := ro + rd * t
	var u: float
	var v: float
	if normal_axis == 2:
		u = p.x; v = p.y # XY
	elif normal_axis == 0:
		u = p.y; v = p.z # YZ
	else:
		u = p.x; v = p.z # XZ
	if u >= u_min and u <= u_max and v >= v_min and v <= v_max:
		return t
	return -1.0

static func _ray_double_axis_cone_t(ro: Vector3, rd: Vector3, axis_dir: Vector3, half_len: float) -> float:
	# Closest points between ray (ro + t*rd) and segment (-half_len..+half_len)*axis_dir
	var a := rd.dot(rd) # 1.0
	var b := rd.dot(axis_dir)
	var c := 1.0 # axis_dir.dot(axis_dir)
	var d := rd.dot(ro)
	var e := axis_dir.dot(ro)
	var denom := a * c - b * b
	var t := 0.0
	var s := 0.0
	if absf(denom) < 1e-6:
		s = clampf(e, -half_len, half_len)
		t = maxf(0.0, (axis_dir * s - ro).dot(rd))
	else:
		t = (b * e - c * d) / denom
		s = (a * e - b * d) / denom
		s = clampf(s, -half_len, half_len)
		t = maxf(0.0, (axis_dir * s - ro).dot(rd))
	var p_ray := ro + rd * t
	var p_seg := axis_dir * s
	var dist := p_ray.distance_to(p_seg)
	# Matches Three.js CylinderGeometry(0.2, 0, 0.6) tapered pick cone (narrow at origin, generous near arrowhead!)
	var max_r := lerpf(0.055, 0.145, clampf(absf(s) / half_len, 0.0, 1.0))
	if dist <= max_r and absf(s) >= 0.08:
		return maxf(0.0, t - dist)
	return -1.0

static func _ray_facing_ring_t(ro: Vector3, rd: Vector3, eye_l: Vector3, ring_r: float, tube_r: float) -> float:
	var denom := rd.dot(eye_l)
	if absf(denom) < 1e-5:
		return -1.0
	var t := -ro.dot(eye_l) / denom
	if t < 0.0:
		return -1.0
	var p := ro + rd * t
	if absf(p.length() - ring_r) <= tube_r:
		return t
	return -1.0

static func _ray_half_ring_t(ro: Vector3, rd: Vector3, axis_name: String, axis_dir: Vector3, rot_ang: float, ring_r: float, tube_r: float) -> float:
	# Sample 28 points along the exact visible half-arc (works even edge-on where ray-plane fails!)
	var q_rot := Quaternion(axis_dir, rot_ang)
	var best_t := 1e20
	var hit := false
	const SEGS := 28
	var prev_p := Vector3.ZERO
	for i in range(SEGS + 1):
		var u := (float(i) / float(SEGS)) * PI
		var cu := cos(u) * ring_r
		var su := sin(u) * ring_r
		var base_p: Vector3
		if axis_name == "X":
			base_p = Vector3(0.0, cu, su)
		elif axis_name == "Y":
			base_p = Vector3(cu, 0.0, su)
		else:
			base_p = Vector3(su, cu, 0.0)
		var p := q_rot * base_p
		if i > 0:
			var seg_res := _ray_segment_closest(ro, rd, prev_p, p)
			if float(seg_res["dist"]) <= tube_r and float(seg_res["t"]) >= 0.0:
				var cand_t := maxf(0.0, float(seg_res["t"]) - float(seg_res["dist"]))
				if cand_t < best_t:
					best_t = cand_t
					hit = true
		prev_p = p
	return best_t if hit else -1.0

static func _ray_segment_closest(ro: Vector3, rd: Vector3, p0: Vector3, p1: Vector3) -> Dictionary:
	var seg := p1 - p0
	var seg_len2 := seg.length_squared()
	if seg_len2 < 1e-10:
		var t0 := maxf(0.0, (p0 - ro).dot(rd))
		return {"t": t0, "dist": (ro + rd * t0).distance_to(p0)}
	var r := ro - p0
	var a := 1.0 # rd.dot(rd)
	var b := rd.dot(seg)
	var c := seg_len2
	var d := rd.dot(r)
	var e := seg.dot(r)
	var denom := a * c - b * b
	var s := 0.0
	if absf(denom) > 1e-8:
		s = clampf((a * e - b * d) / denom, 0.0, 1.0)
	var p_seg := p0 + seg * s
	var t := maxf(0.0, (p_seg - ro).dot(rd))
	var p_ray := ro + rd * t
	return {"t": t, "dist": p_ray.distance_to(p_seg)}

static func _look_quat_z_toward(z_dir: Vector3, up_hint: Vector3) -> Quaternion:
	var z_ax := z_dir.normalized() if z_dir.length_squared() > 1e-8 else Vector3.BACK
	var x_ax := up_hint.cross(z_ax)
	if x_ax.length_squared() < 1e-6:
		x_ax = Vector3.RIGHT.cross(z_ax)
	x_ax = x_ax.normalized()
	var y_ax := z_ax.cross(x_ax).normalized()
	return Basis(x_ax, y_ax, z_ax).get_rotation_quaternion()

# ============================================================================
# Procedural 3D Gizmo Mesh Builders (Exact TransformControls.js Proportions)
# ============================================================================

func _make_gizmo_mat(col: Color, priority: int = 92) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.no_depth_test = true
	m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	m.albedo_color = col
	m.render_priority = priority
	return m

func _register_handle(p_mode: String, p_name: String, parent: Node3D, mesh: Mesh, base_col: Color, priority: int = 92) -> void:
	var mat := _make_gizmo_mat(base_col, priority)
	var mi := MeshInstance3D.new()
	mi.name = p_mode + "_" + p_name
	mi.mesh = mesh
	mi.material_override = mat
	mi.extra_cull_margin = 16384.0
	parent.add_child(mi)
	_handles_by_mode[p_mode].append({
		"name": p_name,
		"node": mi,
		"mat": mat,
		"base_color": base_col,
	})

func _build_all_gizmo_meshes() -> void:
	_root_translate = Node3D.new(); _root_translate.name = "GizmoTranslate"; add_child(_root_translate)
	_root_rotate = Node3D.new(); _root_rotate.name = "GizmoRotate"; add_child(_root_rotate)
	_root_scale = Node3D.new(); _root_scale.name = "GizmoScale"; add_child(_root_scale)

	# --- 1. TRANSLATE GIZMO (X/Y/Z shafts + +-0.5 cones, XY/YZ/XZ quads, XYZ center octahedron) ---
	_register_handle("translate", "X", _root_translate, _build_translate_axis_mesh(0), COL_RED, 93)
	_register_handle("translate", "Y", _root_translate, _build_translate_axis_mesh(1), COL_GREEN, 93)
	_register_handle("translate", "Z", _root_translate, _build_translate_axis_mesh(2), COL_BLUE, 93)
	_register_handle("translate", "XY", _root_translate, _build_plane_quad_mesh(Vector3(0.15, 0.15, 0.0), Basis.IDENTITY), COL_BLUE_TRANS, 91)
	_register_handle("translate", "YZ", _root_translate, _build_plane_quad_mesh(Vector3(0.0, 0.15, 0.15), Basis(Vector3.UP, PI * 0.5)), COL_RED_TRANS, 91)
	_register_handle("translate", "XZ", _root_translate, _build_plane_quad_mesh(Vector3(0.15, 0.0, 0.15), Basis(Vector3.RIGHT, -PI * 0.5)), COL_GREEN_TRANS, 91)
	_register_handle("translate", "XYZ", _root_translate, _build_octahedron_mesh(0.10), COL_WHITE_TRANS, 94)

	# --- 2. ROTATE GIZMO (X/Y/Z front half-torus rings, XYZE gray circle, E outer yellow circle) ---
	_register_handle("rotate", "XYZE", _root_rotate, _build_torus_arc_mesh(0.50, 1.0, 0.0085, 64, Basis(Vector3.UP, PI * 0.5)), COL_GRAY, 91)
	_register_handle("rotate", "X", _root_rotate, _build_torus_arc_mesh(0.50, 0.5, 0.009, 48, Basis.IDENTITY), COL_RED, 93)
	_register_handle("rotate", "Y", _root_rotate, _build_torus_arc_mesh(0.50, 0.5, 0.009, 48, Basis(Vector3.BACK, -PI * 0.5)), COL_GREEN, 93)
	_register_handle("rotate", "Z", _root_rotate, _build_torus_arc_mesh(0.50, 0.5, 0.009, 48, Basis(Vector3.UP, PI * 0.5)), COL_BLUE, 93)
	_register_handle("rotate", "E", _root_rotate, _build_torus_arc_mesh(0.75, 1.0, 0.009, 72, Basis(Vector3.UP, PI * 0.5)), COL_YELLOW_TRANS, 91)

	# --- 3. SCALE GIZMO (X/Y/Z shafts + +-0.5 cubes, XY/YZ/XZ quads, XYZ center cube) ---
	_register_handle("scale", "X", _root_scale, _build_scale_axis_mesh(0), COL_RED, 93)
	_register_handle("scale", "Y", _root_scale, _build_scale_axis_mesh(1), COL_GREEN, 93)
	_register_handle("scale", "Z", _root_scale, _build_scale_axis_mesh(2), COL_BLUE, 93)
	_register_handle("scale", "XY", _root_scale, _build_plane_quad_mesh(Vector3(0.15, 0.15, 0.0), Basis.IDENTITY), COL_BLUE_TRANS, 91)
	_register_handle("scale", "YZ", _root_scale, _build_plane_quad_mesh(Vector3(0.0, 0.15, 0.15), Basis(Vector3.UP, PI * 0.5)), COL_RED_TRANS, 91)
	_register_handle("scale", "XZ", _root_scale, _build_plane_quad_mesh(Vector3(0.15, 0.0, 0.15), Basis(Vector3.RIGHT, -PI * 0.5)), COL_GREEN_TRANS, 91)
	_register_handle("scale", "XYZ", _root_scale, _build_box_mesh(Vector3(0.10, 0.10, 0.10), Vector3.ZERO), COL_WHITE_TRANS, 94)

	# --- 4. DRAG HELPER LINES & START/END DOTS ---
	_helper_imm = ImmediateMesh.new()
	_helper_inst = MeshInstance3D.new()
	_helper_inst.mesh = _helper_imm
	_helper_inst.material_override = _make_gizmo_mat(COL_HELPER, 90)
	_helper_inst.extra_cull_margin = 16384.0
	add_child(_helper_inst)

	var dot_mesh := _build_octahedron_mesh(0.10)
	var dot_mat := _make_gizmo_mat(COL_HELPER, 95)
	_helper_start_dot = MeshInstance3D.new(); _helper_start_dot.mesh = dot_mesh; _helper_start_dot.material_override = dot_mat; _helper_start_dot.visible = false; add_child(_helper_start_dot)
	_helper_end_dot = MeshInstance3D.new(); _helper_end_dot.mesh = dot_mesh; _helper_end_dot.material_override = dot_mat; _helper_end_dot.visible = false; add_child(_helper_end_dot)

func _build_translate_axis_mesh(axis_idx: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var b_pos: Basis
	var b_neg: Basis
	var off_pos: Vector3
	var off_neg: Vector3
	if axis_idx == 0: # X
		b_pos = Basis(Vector3.BACK, -PI * 0.5)
		b_neg = Basis(Vector3.BACK, PI * 0.5)
		off_pos = Vector3(0.5, 0.0, 0.0)
		off_neg = Vector3(-0.5, 0.0, 0.0)
	elif axis_idx == 1: # Y
		b_pos = Basis.IDENTITY
		b_neg = Basis(Vector3.RIGHT, PI)
		off_pos = Vector3(0.0, 0.5, 0.0)
		off_neg = Vector3(0.0, -0.5, 0.0)
	else: # Z
		b_pos = Basis(Vector3.RIGHT, PI * 0.5)
		b_neg = Basis(Vector3.RIGHT, -PI * 0.5)
		off_pos = Vector3(0.0, 0.0, 0.5)
		off_neg = Vector3(0.0, 0.0, -0.5)
	# Shaft (0..0.5 along +axis)
	_st_add_cylinder(st, 0.0085, 0.0085, 0.50, 8, Transform3D(b_pos, Vector3.ZERO))
	# Positive arrowhead cone at +0.5 (base radius 0.04, height 0.10, 14 segs)
	_st_add_cylinder(st, 0.04, 0.0, 0.10, 14, Transform3D(b_pos, off_pos))
	# Negative arrowhead cone at -0.5 (exact TransformControls.js lines 905/910/915!)
	_st_add_cylinder(st, 0.04, 0.0, 0.10, 14, Transform3D(b_neg, off_neg))
	return st.commit()

func _build_scale_axis_mesh(axis_idx: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var b_pos: Basis
	var off_pos: Vector3
	var off_neg: Vector3
	if axis_idx == 0:
		b_pos = Basis(Vector3.BACK, -PI * 0.5)
		off_pos = Vector3(0.54, 0.0, 0.0)
		off_neg = Vector3(-0.54, 0.0, 0.0)
	elif axis_idx == 1:
		b_pos = Basis.IDENTITY
		off_pos = Vector3(0.0, 0.54, 0.0)
		off_neg = Vector3(0.0, -0.54, 0.0)
	else:
		b_pos = Basis(Vector3.RIGHT, PI * 0.5)
		off_pos = Vector3(0.0, 0.0, 0.54)
		off_neg = Vector3(0.0, 0.0, -0.54)
	_st_add_cylinder(st, 0.0085, 0.0085, 0.50, 8, Transform3D(b_pos, Vector3.ZERO))
	_st_add_box(st, Vector3(0.08, 0.08, 0.08), Transform3D(Basis.IDENTITY, off_pos))
	_st_add_box(st, Vector3(0.08, 0.08, 0.08), Transform3D(Basis.IDENTITY, off_neg))
	return st.commit()

func _build_plane_quad_mesh(center: Vector3, rot_b: Basis) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_st_add_box(st, Vector3(0.15, 0.15, 0.008), Transform3D(rot_b, center))
	return st.commit()

func _build_box_mesh(sz: Vector3, center: Vector3) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_st_add_box(st, sz, Transform3D(Basis.IDENTITY, center))
	return st.commit()

func _build_octahedron_mesh(r: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var px := Vector3(r, 0, 0); var nx := Vector3(-r, 0, 0)
	var py := Vector3(0, r, 0); var ny := Vector3(0, -r, 0)
	var pz := Vector3(0, 0, r); var nz := Vector3(0, 0, -r)
	var faces := [
		[py, pz, px], [py, px, nz], [py, nz, nx], [py, nx, pz],
		[ny, px, pz], [ny, nz, px], [ny, nx, nz], [ny, pz, nx],
	]
	for f in faces:
		st.add_vertex(f[0]); st.add_vertex(f[1]); st.add_vertex(f[2])
	return st.commit()

## Exact CircleGeometry(radius, arc) from TransformControls.js lines 879-886:
## Base centerline in YZ plane: (0, R*cos(u), R*sin(u)) for u in [0, arc*TAU], then rotated by bake_b!
func _build_torus_arc_mesh(radius: float, arc_turns: float, tube_r: float, tub_segs: int, bake_b: Basis) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	const RAD_SEGS := 8
	var max_u := arc_turns * TAU
	for i in tub_segs:
		var u0 := (float(i) / float(tub_segs)) * max_u
		var u1 := (float(i + 1) / float(tub_segs)) * max_u
		var c0 := Vector3(0.0, cos(u0), sin(u0))
		var c1 := Vector3(0.0, cos(u1), sin(u1))
		for j in RAD_SEGS:
			var v0 := (float(j) / float(RAD_SEGS)) * TAU
			var v1 := (float(j + 1) / float(RAD_SEGS)) * TAU
			var p00 := bake_b * (c0 * (radius + cos(v0) * tube_r) + Vector3(sin(v0) * tube_r, 0.0, 0.0))
			var p01 := bake_b * (c0 * (radius + cos(v1) * tube_r) + Vector3(sin(v1) * tube_r, 0.0, 0.0))
			var p10 := bake_b * (c1 * (radius + cos(v0) * tube_r) + Vector3(sin(v0) * tube_r, 0.0, 0.0))
			var p11 := bake_b * (c1 * (radius + cos(v1) * tube_r) + Vector3(sin(v1) * tube_r, 0.0, 0.0))
			st.add_vertex(p00); st.add_vertex(p10); st.add_vertex(p11)
			st.add_vertex(p00); st.add_vertex(p11); st.add_vertex(p01)
	return st.commit()

static func _st_add_cylinder(st: SurfaceTool, r_bot: float, r_top: float, height: float, segs: int, xf: Transform3D) -> void:
	var bot_c := xf * Vector3(0.0, 0.0, 0.0)
	var top_c := xf * Vector3(0.0, height, 0.0)
	for i in segs:
		var a0 := (float(i) / float(segs)) * TAU
		var a1 := (float(i + 1) / float(segs)) * TAU
		var c0 := cos(a0); var s0 := sin(a0)
		var c1 := cos(a1); var s1 := sin(a1)
		var b0 := xf * Vector3(c0 * r_bot, 0.0, s0 * r_bot)
		var b1 := xf * Vector3(c1 * r_bot, 0.0, s1 * r_bot)
		var t0 := xf * Vector3(c0 * r_top, height, s0 * r_top)
		var t1 := xf * Vector3(c1 * r_top, height, s1 * r_top)
		st.add_vertex(b0); st.add_vertex(b1); st.add_vertex(t1)
		if r_top > 1e-5:
			st.add_vertex(b0); st.add_vertex(t1); st.add_vertex(t0)
		if r_bot > 1e-5:
			st.add_vertex(bot_c); st.add_vertex(b1); st.add_vertex(b0)
		if r_top > 1e-5:
			st.add_vertex(top_c); st.add_vertex(t0); st.add_vertex(t1)

static func _st_add_box(st: SurfaceTool, sz: Vector3, xf: Transform3D) -> void:
	var hx := sz.x * 0.5; var hy := sz.y * 0.5; var hz := sz.z * 0.5
	var v := [
		xf * Vector3(-hx, -hy, -hz), xf * Vector3(hx, -hy, -hz),
		xf * Vector3(hx, hy, -hz),   xf * Vector3(-hx, hy, -hz),
		xf * Vector3(-hx, -hy, hz),  xf * Vector3(hx, -hy, hz),
		xf * Vector3(hx, hy, hz),    xf * Vector3(-hx, hy, hz),
	]
	var quads := [
		[4, 5, 6, 7], [1, 0, 3, 2],
		[0, 4, 7, 3], [5, 1, 2, 6],
		[3, 7, 6, 2], [0, 1, 5, 4],
	]
	for q in quads:
		st.add_vertex(v[q[0]]); st.add_vertex(v[q[1]]); st.add_vertex(v[q[2]])
		st.add_vertex(v[q[0]]); st.add_vertex(v[q[2]]); st.add_vertex(v[q[3]])
