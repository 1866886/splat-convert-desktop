class_name SurfaceRingCursor
extends Node3D

## 1:1 Port of V1.9 measure/surface-picker.js SurfaceRingCursor
## 3D surface-aligned circular ring cursor lying tangent to the hovered Gaussian surface normal:
## - Orange translucent halo ring (r = 0.55..1.18, 40 segs, #f97316 / #facc15 snap highlight, opacity 0.36)
## - Crisp white main ring (r = 0.74..1.00, 40 segs, #ffffff, opacity 0.94)
## - Red center dot (r = 0.24, 20 segs, #ef4444 / #facc15 snap highlight, opacity 0.95)
## - Subtle normal needle along +Z (0..1.5, #fdba74, opacity 0.80)

var _halo_mesh: MeshInstance3D
var _ring_mesh: MeshInstance3D
var _dot_mesh: MeshInstance3D
var _norm_mesh: MeshInstance3D

var _halo_mat: StandardMaterial3D
var _ring_mat: StandardMaterial3D
var _dot_mat: StandardMaterial3D
var _norm_mat: StandardMaterial3D

func _ready() -> void:
	name = "MeasureSurfaceCursor"
	visible = false

	_halo_mat = _make_mat(Color("#f97316"), 0.36, 41)
	_halo_mesh = MeshInstance3D.new()
	_halo_mesh.mesh = _build_ring_mesh(0.55, 1.18, 40)
	_halo_mesh.material_override = _halo_mat
	add_child(_halo_mesh)

	_ring_mat = _make_mat(Color("#ffffff"), 0.94, 42)
	_ring_mesh = MeshInstance3D.new()
	_ring_mesh.mesh = _build_ring_mesh(0.74, 1.00, 40)
	_ring_mesh.material_override = _ring_mat
	add_child(_ring_mesh)

	_dot_mat = _make_mat(Color("#ef4444"), 0.95, 43)
	_dot_mesh = MeshInstance3D.new()
	_dot_mesh.mesh = _build_disc_mesh(0.24, 20)
	_dot_mesh.material_override = _dot_mat
	add_child(_dot_mesh)

	_norm_mat = _make_mat(Color("#fdba74"), 0.80, 42)
	var imm := ImmediateMesh.new()
	imm.surface_begin(Mesh.PRIMITIVE_LINES)
	imm.surface_add_vertex(Vector3.ZERO)
	imm.surface_add_vertex(Vector3(0.0, 0.0, 1.5))
	imm.surface_end()
	_norm_mesh = MeshInstance3D.new()
	_norm_mesh.mesh = imm
	_norm_mesh.material_override = _norm_mat
	add_child(_norm_mesh)

func update_hit(world_pos: Vector3, surface_normal: Vector3, camera: Camera3D, snap_highlight: bool = false) -> void:
	if camera == null:
		visible = false
		return
	visible = true
	global_position = world_pos

	var nrm := surface_normal.normalized() if surface_normal.length_squared() > 1e-8 else Vector3(0.0, 0.0, 1.0)
	var q: Quaternion
	if nrm.z < -0.9999:
		q = Quaternion(Vector3.RIGHT, PI)
	else:
		q = Quaternion(Vector3(0.0, 0.0, 1.0), nrm)
	global_transform.basis = Basis(q)

	var dist := maxf(0.15, camera.global_position.distance_to(world_pos))
	var sc := maxf(0.015, camera.size * 0.014) if camera.projection == Camera3D.PROJECTION_ORTHOGONAL else (dist * 0.022)
	scale = Vector3.ONE * (sc * (1.32 if snap_highlight else 1.0))

	var halo_col := Color("#facc15") if snap_highlight else Color("#f97316")
	var dot_col := Color("#facc15") if snap_highlight else Color("#ef4444")
	_halo_mat.albedo_color = Color(halo_col.r, halo_col.g, halo_col.b, 0.36)
	_dot_mat.albedo_color = Color(dot_col.r, dot_col.g, dot_col.b, 0.95)

func hide_cursor() -> void:
	visible = false

func _make_mat(col: Color, alpha: float, priority: int) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.no_depth_test = true
	m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	m.albedo_color = Color(col.r, col.g, col.b, alpha)
	m.render_priority = priority
	return m

func _build_ring_mesh(r_in: float, r_out: float, segs: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in segs:
		var a0 := float(i) / float(segs) * TAU
		var a1 := float(i + 1) / float(segs) * TAU
		var c0 := cos(a0); var s0 := sin(a0)
		var c1 := cos(a1); var s1 := sin(a1)
		var p00 := Vector3(c0 * r_in, s0 * r_in, 0.0)
		var p01 := Vector3(c0 * r_out, s0 * r_out, 0.0)
		var p10 := Vector3(c1 * r_in, s1 * r_in, 0.0)
		var p11 := Vector3(c1 * r_out, s1 * r_out, 0.0)
		st.add_vertex(p00); st.add_vertex(p01); st.add_vertex(p11)
		st.add_vertex(p00); st.add_vertex(p11); st.add_vertex(p10)
	return st.commit()

func _build_disc_mesh(radius: float, segs: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in segs:
		var a0 := float(i) / float(segs) * TAU
		var a1 := float(i + 1) / float(segs) * TAU
		st.add_vertex(Vector3.ZERO)
		st.add_vertex(Vector3(cos(a0) * radius, sin(a0) * radius, 0.0))
		st.add_vertex(Vector3(cos(a1) * radius, sin(a1) * radius, 0.0))
	return st.commit()
