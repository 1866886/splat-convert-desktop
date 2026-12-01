class_name MeasureVisual3D
extends Node3D

## 1:1 V1.9 + Upgraded 3D Smart Measurement & 2.5D Pile Volume Renderer
## Renders inside the 3D SubViewport alongside the Gaussian splats:
## - 3D active polyline / closed polygon contour (#ffffff / #38bdf8 area / #f97316 volume)
## - Interactive camera-scaled 3D vertex spheres (start yellow, normal red, snapped peach, hover yellow 1.38x)
## - 3D Reference Base Plane (triangulated translucent teal/cyan fill + perimeter outline + interactive teal octahedron handle)
## - 3D Pile Surface Heatmap & 2.5D Wireframe Mesh (Mode 1 subtle grid, Mode 2 thermal elevation overlay, Mode 3 crisp cyan wireframe)
## - 3D Peak Height Marker Pole (yellow rod from peak_base_pos -> peak_world_pos + interactive amber top sphere)
## - 3-Point Custom Base Pick markers, Scale Calibration 3D line & Pinned 3D measurements

var _active_root: Node3D
var _handles_root: Node3D
var _calib_root: Node3D
var _pinned_root: Node3D

# Interactive handles metadata: [{node: MeshInstance3D, kind: String, index: int, world_pos: Vector3, base_color: Color, scale_mult: float}]
var _handles: Array[Dictionary] = []
var hovered_handle_idx: int = -1

var _sphere_mesh: SphereMesh
var _octa_mesh: ArrayMesh

func _ready() -> void:
	name = "SmartMeasureRoot3D"
	_active_root = Node3D.new(); _active_root.name = "ActiveVisuals"; add_child(_active_root)
	_handles_root = Node3D.new(); _handles_root.name = "Handles"; add_child(_handles_root)
	_calib_root = Node3D.new(); _calib_root.name = "ScaleCalib"; add_child(_calib_root)
	_pinned_root = Node3D.new(); _pinned_root.name = "PinnedVisuals"; add_child(_pinned_root)

	_sphere_mesh = SphereMesh.new()
	_sphere_mesh.radius = 0.65
	_sphere_mesh.height = 1.30
	_sphere_mesh.radial_segments = 16
	_sphere_mesh.rings = 10

	_octa_mesh = _build_octahedron_mesh(0.95)

func rebuild_calib(calib_pts: PackedVector3Array) -> void:
	_clear_children(_calib_root)
	if calib_pts.size() >= 2:
		_add_line_strip(_calib_root, PackedVector3Array([calib_pts[0], calib_pts[1]]), Color("#38bdf8"), 0.96, 36)

func rebuild_active(
	points: PackedVector3Array,
	closed: bool,
	sub_mode: String,
	viz_mode: int,
	metrics: Dictionary,
	picking_base_pts: bool,
	custom_base_pts: PackedVector3Array,
	camera: Camera3D
) -> void:
	_clear_children(_active_root)
	_clear_children(_handles_root)
	_handles.clear()
	hovered_handle_idx = -1

	if points.is_empty():
		return

	# 1. Active 3D Polyline / Closed Polygon Contour (1:1 V1.9 measure-manager.js:1327-1339)
	if points.size() >= 2:
		var line_pts := PackedVector3Array(points)
		if closed:
			line_pts.append(points[0])
		var col := Color("#ffffff")
		if closed:
			col = Color("#f97316") if sub_mode == "volume" else Color("#38bdf8")
		_add_line_strip(_active_root, line_pts, col, 0.96, 35)

	# 2. Interactive 3D Vertex Spheres (always draggable when smartMeasure active!)
	var dense := closed and points.size() > 10
	for i in points.size():
		var is_start := (i == 0)
		var base_col := Color("#facc15") if (is_start and not closed) else (Color("#fdba74") if dense else Color("#ef4444"))
		var s_mult := 0.62 if dense else (1.15 if (is_start and not closed) else 0.92)
		_add_handle(_sphere_mesh, points[i], "vertex", i, base_col, s_mult, 40)

	# 3. Closed Area / Heap 3D Visuals
	if closed and bool(metrics.get("ok", false)):
		var bp_origin: Vector3 = metrics.get("base_origin", Vector3.ZERO)
		var bp_u: Vector3 = metrics.get("base_u", Vector3.RIGHT)
		var bp_v: Vector3 = metrics.get("base_v", Vector3.BACK)
		var poly_uv: PackedVector2Array = metrics.get("poly_uv", PackedVector2Array())
		var base_b3d: PackedVector3Array = metrics.get("base_boundary_3d", PackedVector3Array())

		# 3a. Reference Base Plane Translucent Fill & Outline
		if poly_uv.size() >= 3:
			var fill_col := Color("#14b8a6") if sub_mode == "volume" else Color("#38bdf8")
			var show_through := (sub_mode == "volume" and (viz_mode == 1 or viz_mode == 3))
			var fill_alpha := 0.14
			if sub_mode == "volume":
				if viz_mode == 2:
					fill_alpha = 0.08
				elif show_through:
					fill_alpha = 0.28
				else:
					fill_alpha = 0.18
			if fill_alpha > 0.01:
				var tri_idx := Geometry2D.triangulate_polygon(poly_uv)
				if tri_idx.size() >= 3:
					var st := SurfaceTool.new()
					st.begin(Mesh.PRIMITIVE_TRIANGLES)
					for k in range(0, tri_idx.size(), 3):
						var uv0 := poly_uv[tri_idx[k]]
						var uv1 := poly_uv[tri_idx[k + 1]]
						var uv2 := poly_uv[tri_idx[k + 2]]
						st.add_vertex(bp_origin + bp_u * uv0.x + bp_v * uv0.y)
						st.add_vertex(bp_origin + bp_u * uv1.x + bp_v * uv1.y)
						st.add_vertex(bp_origin + bp_u * uv2.x + bp_v * uv2.y)
					var mi := MeshInstance3D.new()
					mi.mesh = st.commit()
					mi.material_override = _make_mat(fill_col, fill_alpha, 25 if show_through else 22, true)
					_active_root.add_child(mi)

		if base_b3d.size() >= 3:
			var b_pts := PackedVector3Array(base_b3d)
			b_pts.append(base_b3d[0])
			var b_col := Color("#2dd4bf") if sub_mode == "volume" else Color("#7dd3fc")
			_add_line_strip(_active_root, b_pts, b_col, 0.92, 34)

		# 3b. Heap Mode Only: 2.5D Thermal Surface / Wireframe Grid + Base Handle + Peak Pole & Handle
		if sub_mode == "volume":
			var grid_lines: PackedVector3Array = metrics.get("grid_line_positions", PackedVector3Array())
			var grid_tris: PackedVector3Array = metrics.get("grid_tri_positions", PackedVector3Array())
			var grid_tri_h: PackedFloat32Array = metrics.get("grid_tri_heights", PackedFloat32Array())

			# Upgrade: In Heatmap Mode (2), render subtle elevation-colored 3D thermal surface + crisp grid contour!
			if viz_mode == 2 and grid_tris.size() >= 3 and grid_tri_h.size() == grid_tris.size():
				var st_hm := SurfaceTool.new()
				st_hm.begin(Mesh.PRIMITIVE_TRIANGLES)
				for i in grid_tris.size():
					var hc := _heatmap_color(grid_tri_h[i])
					st_hm.set_color(Color(hc.r, hc.g, hc.b, 0.42))
					st_hm.add_vertex(grid_tris[i])
				var hm_mi := MeshInstance3D.new()
				hm_mi.mesh = st_hm.commit()
				var hm_mat := _make_mat(Color.WHITE, 1.0, 29, true)
				hm_mat.vertex_color_use_as_albedo = true
				hm_mi.material_override = hm_mat
				_active_root.add_child(hm_mi)

			# 2.5D Surface Grid Wireframe (prominent cyan in Grid Compare 3, subtle slate in Translucent 1 & Heatmap 2)
			if grid_lines.size() >= 2 and (viz_mode == 3 or viz_mode == 1 or viz_mode == 2):
				var imm := ImmediateMesh.new()
				imm.surface_begin(Mesh.PRIMITIVE_LINES)
				for i in range(0, grid_lines.size() - 1, 2):
					imm.surface_add_vertex(grid_lines[i])
					imm.surface_add_vertex(grid_lines[i + 1])
				imm.surface_end()
				var g_col := Color("#38bdf8") if viz_mode == 3 else (Color("#f8fafc") if viz_mode == 2 else Color("#94a3b8"))
				var g_alpha := 0.92 if viz_mode == 3 else (0.28 if viz_mode == 2 else 0.42)
				var g_mi := MeshInstance3D.new()
				g_mi.mesh = imm
				g_mi.material_override = _make_mat(g_col, g_alpha, 32, true)
				_active_root.add_child(g_mi)

			# Interactive Base Plane Height Handle (teal octahedron at base centroid)
			_add_handle(_octa_mesh, bp_origin, "basePlane", -1, Color("#2dd4bf"), 1.25, 41)

			# Peak Vertical Pole (peak_base_pos -> peak_world_pos) + Draggable Amber Top Sphere
			var pk_top: Vector3 = metrics.get("peak_world_pos", bp_origin)
			var pk_base: Vector3 = metrics.get("peak_base_pos", bp_origin)
			_add_line_strip(_active_root, PackedVector3Array([pk_base, pk_top]), Color("#facc15"), 0.98, 39)
			# Small crisp base anchor dot on base plane directly beneath peak
			var foot_mi := MeshInstance3D.new()
			foot_mi.mesh = _sphere_mesh
			foot_mi.position = pk_base
			foot_mi.material_override = _make_mat(Color("#2dd4bf"), 0.92, 39, true)
			foot_mi.set_meta("auto_scale_mult", 0.48)
			_active_root.add_child(foot_mi)

			_add_handle(_sphere_mesh, pk_top, "peak", -1, Color("#f59e0b"), 1.20, 42)

		# 3c. Show 3-point custom base pick markers when active
		if picking_base_pts and custom_base_pts.size() > 0:
			for pt in custom_base_pts:
				var dot := MeshInstance3D.new()
				dot.mesh = _sphere_mesh
				dot.position = pt
				dot.material_override = _make_mat(Color("#2dd4bf"), 0.98, 43, true)
				dot.set_meta("auto_scale_mult", 0.85)
				_active_root.add_child(dot)
			if custom_base_pts.size() >= 2:
				var c_pts := PackedVector3Array(custom_base_pts)
				if custom_base_pts.size() >= 3:
					c_pts.append(custom_base_pts[0])
				_add_line_strip(_active_root, c_pts, Color("#2dd4bf"), 0.92, 38)

	update_per_frame(camera)

func rebuild_pinned(pinned_items: Array[Dictionary]) -> void:
	_clear_children(_pinned_root)
	for item in pinned_items:
		var pts: PackedVector3Array = item.get("points", PackedVector3Array())
		if pts.size() < 2:
			continue
		var line_pts := PackedVector3Array(pts)
		if bool(item.get("closed", false)):
			line_pts.append(pts[0])
		var kind := String(item.get("kind", "distance"))
		var col := Color("#fb923c") if kind == "volume" else (Color("#38bdf8") if kind == "area" else Color("#a78bfa"))
		_add_line_strip(_pinned_root, line_pts, col, 0.86, 29)
		if kind == "volume" and item.has("peak_base_pos") and item.has("peak_world_pos"):
			_add_line_strip(_pinned_root, PackedVector3Array([item["peak_base_pos"], item["peak_world_pos"]]), Color("#fde047"), 0.88, 30)

func update_per_frame(camera: Camera3D) -> void:
	if camera == null:
		return
	for i in _handles.size():
		var h: Dictionary = _handles[i]
		var node := h["node"] as MeshInstance3D
		if node == null or not is_instance_valid(node):
			continue
		var wp: Vector3 = h["world_pos"]
		var sc := _handle_world_scale(wp, camera) * float(h["scale_mult"]) * (1.38 if i == hovered_handle_idx else 1.0)
		node.scale = Vector3.ONE * sc
	for c in _active_root.get_children():
		if c is MeshInstance3D and c.has_meta("auto_scale_mult"):
			var sc := _handle_world_scale(c.position, camera) * float(c.get_meta("auto_scale_mult"))
			c.scale = Vector3.ONE * sc

func set_hovered_handle(idx: int) -> void:
	if hovered_handle_idx == idx:
		return
	hovered_handle_idx = idx
	for i in _handles.size():
		var h: Dictionary = _handles[i]
		var node := h["node"] as MeshInstance3D
		if node == null or not is_instance_valid(node):
			continue
		var mat := node.material_override as StandardMaterial3D
		if mat != null:
			var c: Color = Color("#facc15") if i == hovered_handle_idx else Color(h["base_color"])
			mat.albedo_color = Color(c.r, c.g, c.b, 0.98)

func hit_test_handle(screen_pos: Vector2, camera: Camera3D) -> int:
	if camera == null or _handles.is_empty():
		return -1
	var best_idx := -1
	var best_score := 1e9
	for i in _handles.size():
		var h: Dictionary = _handles[i]
		var wp: Vector3 = h["world_pos"]
		if camera.is_position_behind(wp):
			continue
		var sp := camera.unproject_position(wp)
		var kind := String(h["kind"])
		var rad := 16.0 if kind != "vertex" else (10.0 if float(h["scale_mult"]) < 0.7 else 14.0)
		var d2 := sp.distance_to(screen_pos)
		if d2 <= rad:
			# Prefer base/peak handles slightly and closer-to-cursor hits
			var pri := 0.0 if kind != "vertex" else 2.0
			var score := d2 + pri
			if score < best_score:
				best_score = score
				best_idx = i
	return best_idx

func get_handle_info(idx: int) -> Dictionary:
	if idx < 0 or idx >= _handles.size():
		return {}
	return _handles[idx]

func get_handle_count() -> int:
	return _handles.size()

func _handle_world_scale(wp: Vector3, camera: Camera3D) -> float:
	if camera.projection == Camera3D.PROJECTION_ORTHOGONAL:
		return maxf(0.01, camera.size * 0.011)
	var dist := maxf(0.15, camera.global_position.distance_to(wp))
	return dist * 0.014

func _add_handle(mesh: Mesh, wp: Vector3, kind: String, index: int, base_color: Color, scale_mult: float, priority: int) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = wp
	mi.material_override = _make_mat(base_color, 0.96, priority, true)
	_handles_root.add_child(mi)
	_handles.append({
		"node": mi,
		"kind": kind,
		"index": index,
		"world_pos": wp,
		"base_color": base_color,
		"scale_mult": scale_mult,
	})

func _add_line_strip(parent: Node3D, pts: PackedVector3Array, col: Color, alpha: float, priority: int) -> void:
	if pts.size() < 2:
		return
	var imm := ImmediateMesh.new()
	imm.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
	for p in pts:
		imm.surface_add_vertex(p)
	imm.surface_end()
	var mi := MeshInstance3D.new()
	mi.mesh = imm
	mi.material_override = _make_mat(col, alpha, priority, true)
	parent.add_child(mi)

func _make_mat(col: Color, alpha: float, priority: int, no_depth: bool) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.no_depth_test = no_depth
	m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	m.albedo_color = Color(col.r, col.g, col.b, alpha)
	m.render_priority = priority
	return m

func _heatmap_color(t: float) -> Color:
	var x := clampf(t, 0.0, 1.0)
	var c0 := Color(0.11, 0.34, 0.96)
	var c1 := Color(0.06, 0.78, 0.92)
	var c2 := Color(0.20, 0.86, 0.36)
	var c3 := Color(0.98, 0.82, 0.14)
	var c4 := Color(0.96, 0.18, 0.16)
	if x < 0.25: return c0.lerp(c1, x * 4.0)
	if x < 0.50: return c1.lerp(c2, (x - 0.25) * 4.0)
	if x < 0.75: return c2.lerp(c3, (x - 0.50) * 4.0)
	return c3.lerp(c4, (x - 0.75) * 4.0)

func _build_octahedron_mesh(r: float) -> ArrayMesh:
	var top := Vector3(0, r, 0)
	var bot := Vector3(0, -r, 0)
	var e0 := Vector3(r, 0, 0)
	var e1 := Vector3(0, 0, r)
	var e2 := Vector3(-r, 0, 0)
	var e3 := Vector3(0, 0, -r)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var tris := [
		top, e0, e1,  top, e1, e2,  top, e2, e3,  top, e3, e0,
		bot, e1, e0,  bot, e2, e1,  bot, e3, e2,  bot, e0, e3,
	]
	for v in tris:
		st.add_vertex(v)
	return st.commit()

func _clear_children(n: Node) -> void:
	for c in n.get_children():
		n.remove_child(c)
		c.queue_free()
