class_name AxisGizmoWidget
extends Control

## 1:1 Port of V1.9 ui/axis-gizmo.js (Restrained +Y-up 3D Navigation Axis Sphere Widget)
## - Logical size 96x96px, transparent background (ZERO idle dark circle, ZERO outer border ring!)
## - Smooth hover fade (_hover_blend 0..1) + subtle cursor-reactive parallax tilt (~4.3 deg max)
## - Hover-only 3D spherical wireframe (3 orthogonal great circles + 2 +-45 deg latitude rings)
##   with Gaussian cursor-proximity brightening (proxRadius=38, depthFade front=1.0 / back=0.32)
## - Restrained studio axis colors (#c96262 / #58a876 / #5a8cd1), hollow dark negative dots,
##   "X"/"Y"/"Z" labels only on positive dots, 15px hit test -> quintic spherical axis snap!

signal axis_clicked(dir_vec: Vector3)

const LOGICAL_SIZE := 96.0
const SPOKE_RADIUS := 30.0
const WIRE_RADIUS := 37.0 # r + 7
const HIT_RADIUS := 15.0
const PROX_RADIUS := 38.0

var camera: Camera3D

var _hovered: bool = false
var _hover_blend: float = 0.0
var _mouse_pos: Vector2 = Vector2(-999.0, -999.0)
var _hovered_axis_idx: int = -1
var _last_cam_quat: Quaternion = Quaternion.IDENTITY

var _axes: Array[Dictionary] = [
	{"v": Vector3(1, 0, 0),  "label": "X",  "color": Color("#c96262"),             "bright": Color("#e27878"), "pos": true},
	{"v": Vector3(0, 1, 0),  "label": "Y",  "color": Color("#58a876"),             "bright": Color("#6dc48c"), "pos": true},
	{"v": Vector3(0, 0, 1),  "label": "Z",  "color": Color("#5a8cd1"),             "bright": Color("#74a6eb"), "pos": true},
	{"v": Vector3(-1, 0, 0), "label": "-X", "color": Color(180.0/255.0, 92.0/255.0, 92.0/255.0, 0.55),  "bright": Color("#d47272"), "pos": false},
	{"v": Vector3(0, -1, 0), "label": "-Y", "color": Color(88.0/255.0, 168.0/255.0, 118.0/255.0, 0.55), "bright": Color("#6dc48c"), "pos": false},
	{"v": Vector3(0, 0, -1), "label": "-Z", "color": Color(90.0/255.0, 140.0/255.0, 209.0/255.0, 0.55), "bright": Color("#74a6eb"), "pos": false},
]

func _ready() -> void:
	custom_minimum_size = Vector2(LOGICAL_SIZE, LOGICAL_SIZE)
	size = Vector2(LOGICAL_SIZE, LOGICAL_SIZE)
	size_flags_horizontal = Control.SIZE_SHRINK_END
	size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	mouse_filter = Control.MOUSE_FILTER_STOP
	tooltip_text = "+Y 朝上坐标轴导航（点击各轴快速切换视角）"
	mouse_entered.connect(_on_mouse_entered)
	mouse_exited.connect(_on_mouse_exited)

func set_i18n(i18n: I18nManager) -> void:
	if i18n != null:
		tooltip_text = i18n.t("editor.viewport.axisGizmoTip", {}, "+Y 朝上坐标轴导航（点击各轴快速切换视角）")

func _on_mouse_entered() -> void:
	_update_pointer(get_local_mouse_position())
	queue_redraw()

func _on_mouse_exited() -> void:
	_hovered = false
	_hovered_axis_idx = -1
	_mouse_pos = Vector2(-999.0, -999.0)
	mouse_default_cursor_shape = Control.CURSOR_ARROW
	queue_redraw()

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		_update_pointer(event.position)
		queue_redraw()
		if _hovered:
			accept_event()
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
			_update_pointer(mb.position)
			if _hovered_axis_idx >= 0:
				var dir: Vector3 = _axes[_hovered_axis_idx]["v"]
				axis_clicked.emit(dir)
				accept_event()
			elif _hovered:
				accept_event()

func _update_pointer(local_pos: Vector2) -> void:
	var c := Vector2(LOGICAL_SIZE * 0.5, LOGICAL_SIZE * 0.5)
	var inside_circle := local_pos.distance_to(c) <= (LOGICAL_SIZE * 0.5)
	_hovered = inside_circle
	if inside_circle:
		_mouse_pos = local_pos
		_hovered_axis_idx = _hit_test_axis(local_pos) if camera != null else -1
	else:
		_mouse_pos = Vector2(-999.0, -999.0)
		_hovered_axis_idx = -1
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if _hovered_axis_idx >= 0 else Control.CURSOR_ARROW

func _hit_test_axis(local_pos: Vector2) -> int:
	if camera == null:
		return -1
	var c := Vector2(LOGICAL_SIZE * 0.5, LOGICAL_SIZE * 0.5)
	var inv_q := camera.global_transform.basis.orthonormalized().get_rotation_quaternion().inverse()
	var best := -1
	var best_d := HIT_RADIUS
	for i in _axes.size():
		var p: Vector3 = inv_q * Vector3(_axes[i]["v"])
		var ax := c.x + p.x * SPOKE_RADIUS
		var ay := c.y - p.y * SPOKE_RADIUS
		var d := local_pos.distance_to(Vector2(ax, ay))
		if d < best_d:
			best_d = d
			best = i
	return best

func _process(delta: float) -> void:
	var dirty := false
	var target := 1.0 if _hovered else 0.0
	var diff := target - _hover_blend
	if absf(diff) >= 0.005:
		if absf(diff) < 0.015:
			_hover_blend = target
		else:
			var step_k := 1.0 - pow(1.0 - 0.22, clampf(delta, 0.001, 0.05) * 60.0)
			_hover_blend += diff * step_k
		dirty = true
	if camera != null:
		var q := camera.global_transform.basis.orthonormalized().get_rotation_quaternion()
		if absf(q.dot(_last_cam_quat)) < 0.999999:
			_last_cam_quat = q
			dirty = true
	if dirty:
		queue_redraw()

func _draw_proximity_wire_arc(cx: float, cy: float, radius: float, inv_q: Quaternion, kind: int, steps: int, base_alpha: float) -> void:
	var mx := _mouse_pos.x
	var my := _mouse_pos.y
	var inv_2sigma2 := 1.0 / (2.0 * PROX_RADIUS * PROX_RADIUS * 0.45)
	var lat_r := cos(PI * 0.25)
	var lat_y := sin(PI * 0.25)

	# Single continuous 1px hardware-AA hairline polyline (width = -1.0 -> ZERO blurry quad bloat, ZERO joint dots!)
	var pts := PackedVector2Array()
	var cols := PackedColorArray()
	pts.resize(steps + 1)
	cols.resize(steps + 1)

	for i in range(steps + 1):
		var t := (float(i) / float(steps)) * TAU
		var ct := cos(t)
		var st := sin(t)
		var v: Vector3
		match kind:
			0: v = Vector3(ct, 0.0, st)                      # XZ equator
			1: v = Vector3(ct, st, 0.0)                      # XY meridian
			2: v = Vector3(0.0, ct, st)                      # YZ meridian
			3: v = Vector3(ct * lat_r, lat_y, st * lat_r)    # +45 deg latitude
			_: v = Vector3(ct * lat_r, -lat_y, st * lat_r)   # -45 deg latitude
		var pv := inv_q * v
		var sx := cx + pv.x * radius
		var sy := cy - pv.y * radius
		var sz := pv.z

		var d_m2 := (sx - mx) * (sx - mx) + (sy - my) * (sy - my)
		var prox := exp(-d_m2 * inv_2sigma2)
		# Razor-thin AA hairline (0.5px core + Godot AA feather = exact 1.0px visual hairline matching V1.9!)
		var depth_fade := 0.92 if sz >= 0.0 else 0.28
		var alpha := minf(0.46, _hover_blend * depth_fade * (base_alpha * 0.26 + base_alpha * 1.18 * prox))
		pts[i] = Vector2(sx, sy)
		cols[i] = Color(214.0 / 255.0, 224.0 / 255.0, 240.0 / 255.0, alpha)

	draw_polyline_colors(pts, cols, 0.50, true)

func _draw() -> void:
	if camera == null:
		return
	var cx := LOGICAL_SIZE * 0.5
	var cy := LOGICAL_SIZE * 0.5
	var inv_q := camera.global_transform.basis.orthonormalized().get_rotation_quaternion().inverse()

	# Subtle cursor-reactive parallax tilt (max ~4.3 deg) when hovering over the sphere
	if _hover_blend > 0.01 and _mouse_pos.x > -100.0:
		var nx := clampf((_mouse_pos.x - cx) / (LOGICAL_SIZE * 0.5), -1.0, 1.0)
		var ny := clampf((_mouse_pos.y - cy) / (LOGICAL_SIZE * 0.5), -1.0, 1.0)
		var tilt_q := Quaternion.from_euler(Vector3(ny * 0.075 * _hover_blend, nx * 0.075 * _hover_blend, 0.0))
		inv_q = tilt_q * inv_q

	# 1. Hover-only 3D Spherical Structural Wireframe (ZERO dark background circle, crisp 1px hairlines!)
	if _hover_blend > 0.015:
		_draw_proximity_wire_arc(cx, cy, WIRE_RADIUS, inv_q, 0, 72, 0.34)
		_draw_proximity_wire_arc(cx, cy, WIRE_RADIUS, inv_q, 1, 72, 0.30)
		_draw_proximity_wire_arc(cx, cy, WIRE_RADIUS, inv_q, 2, 72, 0.30)
		_draw_proximity_wire_arc(cx, cy, WIRE_RADIUS, inv_q, 3, 64, 0.22)
		_draw_proximity_wire_arc(cx, cy, WIRE_RADIUS, inv_q, 4, 64, 0.22)

	# 2. Depth-sorted +Y-up Axis Spokes & Endpoints
	var items: Array[Dictionary] = []
	for idx in _axes.size():
		var a: Dictionary = _axes[idx]
		var p := inv_q * Vector3(a["v"])
		items.append({
			"idx": idx,
			"a": a,
			"x": cx + p.x * SPOKE_RADIUS,
			"y": cy - p.y * SPOKE_RADIUS,
			"z": p.z,
		})
	items.sort_custom(func(lhs, rhs): return float(lhs["z"]) < float(rhs["z"]))

	var font := ThemeDB.fallback_font
	for item in items:
		var idx: int = int(item["idx"])
		var a: Dictionary = item["a"]
		var ax: float = float(item["x"])
		var ay: float = float(item["y"])
		var is_pos: bool = bool(a["pos"])
		var is_focus: bool = (idx == _hovered_axis_idx)
		var base_col: Color = a["bright"] if is_focus else a["color"]

		if is_pos:
			var line_alpha := (0.68 + 0.28 * _hover_blend) * base_col.a
			var lw := 1.45 if is_focus else 1.05
			draw_line(Vector2(cx, cy), Vector2(ax, ay), Color(base_col.r, base_col.g, base_col.b, line_alpha), lw, true)

		var dot_global_alpha := (0.82 + 0.18 * _hover_blend) if is_pos else (0.45 + 0.40 * _hover_blend)
		var dot_r := (9.5 if is_focus else 8.2) if is_pos else (6.4 if is_focus else 4.8)
		var fill_col := Color(base_col.r, base_col.g, base_col.b, base_col.a * dot_global_alpha) if is_pos \
			else Color(22.0 / 255.0, 25.0 / 255.0, 31.0 / 255.0, 0.55 * dot_global_alpha)
		draw_circle(Vector2(ax, ay), dot_r, fill_col, true, -1.0, true)

		if (not is_pos) or is_focus:
			var border_col := Color(1.0, 1.0, 1.0, dot_global_alpha) if is_focus \
				else Color(base_col.r, base_col.g, base_col.b, base_col.a * dot_global_alpha)
			var bw := 0.78 if is_focus else 0.58
			draw_arc(Vector2(ax, ay), dot_r, 0.0, TAU, 36, border_col, bw, true)

		if is_pos:
			var lbl := String(a["label"])
			var fsize := 10
			var tsz := font.get_string_size(lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize)
			var ascent := font.get_ascent(fsize)
			var descent := font.get_descent(fsize)
			var tx := ax - tsz.x * 0.5
			var ty := ay + (ascent - descent) * 0.5
			draw_string(font, Vector2(tx, ty), lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Color(0.973, 0.980, 0.988, 0.94))
