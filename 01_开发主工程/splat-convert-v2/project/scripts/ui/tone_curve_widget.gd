class_name ToneCurveWidget
extends VBoxContainer

## Splat Convert Studio V2.0 — Camera Raw / Lightroom Pro 4-Channel Interactive Tone Curve
## - 4 Channels: RGB (Master) / R / G / B with color-coded tabs & non-identity modified dots
## - Fritsch-Carlson Monotone Cubic Hermite Spline (zero overshoot/ringing, bit-identical to C++ & GLSL!)
## - Live Model Histogram Backdrop rendered subtly behind 4x4 grid + identity diagonal
## - Full Mouse Interaction:
##   * Left-click canvas to add control point (up to 16) and drag immediately
##   * Drag endpoints vertically (or clip horizontally); interior points clamped between neighbors
##   * Right-click or double-click interior point (or drag far off-canvas) to delete it
##   * Live floating coordinate badge ("输入 128 → 输出 162") while hovering/dragging
## - Quick Curve Presets: 线性 / 柔和对比 / 强对比 / 胶片褪色 + 重置通道 / 重置全部

signal curve_changed(curves_dict: Dictionary, packed_lut: Array, committed: bool)

const CHANNEL_DEFS := [
	{"id": "rgb", "label": "RGB", "col": Color("#f1f5f9"), "fill": Color(0.945, 0.961, 0.976, 0.14)},
	{"id": "r",   "label": "R",   "col": Color("#ef4444"), "fill": Color(0.937, 0.267, 0.267, 0.16)},
	{"id": "g",   "label": "G",   "col": Color("#22c55e"), "fill": Color(0.133, 0.773, 0.369, 0.16)},
	{"id": "b",   "label": "B",   "col": Color("#3b82f6"), "fill": Color(0.231, 0.510, 0.965, 0.16)},
]

const PRESETS := [
	{"id": "linear", "zh": "线性", "en": "Linear",   "pts": [[0.0, 0.0], [1.0, 1.0]]},
	{"id": "soft_s", "zh": "柔和", "en": "Soft S",   "pts": [[0.0, 0.0], [0.25, 0.20], [0.75, 0.80], [1.0, 1.0]]},
	{"id": "hard_s", "zh": "强对比", "en": "Strong", "pts": [[0.0, 0.0], [0.22, 0.13], [0.78, 0.88], [1.0, 1.0]]},
	{"id": "fade",   "zh": "褪色", "en": "Fade",     "pts": [[0.0, 0.08], [0.24, 0.22], [0.76, 0.79], [1.0, 0.95]]},
]

var _i18n: I18nManager
var curves: Dictionary = create_default_curves()
var active_channel: String = "rgb"
var _hist_data: Dictionary = {}

var _chan_btns: Dictionary = {} # ch_id -> Button
var _canvas: Control
var _coord_lbl: Label
var _drag_idx: int = -1
var _hover_idx: int = -1
var _tossed: bool = false
var _last_click_ms: int = 0
var _last_click_idx: int = -1
var _cached_samples: Dictionary = {} # ch_id -> PackedFloat32Array(256)

static func create_default_curves() -> Dictionary:
	return {
		"rgb": [[0.0, 0.0], [1.0, 1.0]],
		"r":   [[0.0, 0.0], [1.0, 1.0]],
		"g":   [[0.0, 0.0], [1.0, 1.0]],
		"b":   [[0.0, 0.0], [1.0, 1.0]],
	}

func _ready() -> void:
	add_theme_constant_override("separation", 5)
	_build_ui()
	_recompute_all_channels()

func set_i18n(mgr: I18nManager) -> void:
	_i18n = mgr

func _is_zh() -> bool:
	return _i18n == null or _i18n.current_lang == "zh-CN"

func update_histogram(hist: Dictionary) -> void:
	_hist_data = hist
	if _canvas != null:
		_canvas.queue_redraw()

func set_curves_no_signal(c_dict: Dictionary) -> void:
	var def := create_default_curves()
	for k in def.keys():
		if c_dict.has(k) and c_dict[k] is Array and (c_dict[k] as Array).size() >= 2:
			var arr: Array = []
			for pt in c_dict[k]:
				if pt is Array and (pt as Array).size() >= 2:
					arr.append([clampf(float(pt[0]), 0.0, 1.0), clampf(float(pt[1]), 0.0, 1.0)])
			if arr.size() >= 2:
				arr.sort_custom(func(a, b): return float(a[0]) < float(b[0]))
				def[k] = arr
	curves = def
	_recompute_all_channels()
	_refresh_channel_buttons()
	if _canvas != null:
		_canvas.queue_redraw()

func reset_active_channel(emit_sig: bool = true) -> void:
	curves[active_channel] = [[0.0, 0.0], [1.0, 1.0]]
	_recompute_channel(active_channel)
	_refresh_channel_buttons()
	if _canvas != null: _canvas.queue_redraw()
	if emit_sig: _emit_curve(true)

func reset_all_channels(emit_sig: bool = true) -> void:
	curves = create_default_curves()
	_recompute_all_channels()
	_refresh_channel_buttons()
	if _canvas != null: _canvas.queue_redraw()
	if emit_sig: _emit_curve(true)

func apply_preset(preset_id: String, emit_sig: bool = true) -> void:
	for p in PRESETS:
		if String(p["id"]) == preset_id:
			var dup: Array = []
			for pt in p["pts"]:
				dup.append([float(pt[0]), float(pt[1])])
			curves[active_channel] = dup
			_recompute_channel(active_channel)
			_refresh_channel_buttons()
			if _canvas != null: _canvas.queue_redraw()
			if emit_sig: _emit_curve(true)
			return

func add_or_set_point(ch_id: String, x: float, y: float, emit_sig: bool = true) -> void:
	if not curves.has(ch_id):
		return
	var pts: Array = curves[ch_id]
	var cx := clampf(x, 0.0, 1.0)
	var cy := clampf(y, 0.0, 1.0)
	for i in pts.size():
		if absf(float(pts[i][0]) - cx) < 0.025:
			pts[i][1] = cy
			_recompute_channel(ch_id)
			_refresh_channel_buttons()
			if _canvas != null: _canvas.queue_redraw()
			if emit_sig: _emit_curve(true)
			return
	if pts.size() < 16:
		pts.append([cx, cy])
		pts.sort_custom(func(a, b): return float(a[0]) < float(b[0]))
	_recompute_channel(ch_id)
	_refresh_channel_buttons()
	if _canvas != null: _canvas.queue_redraw()
	if emit_sig: _emit_curve(true)

func is_channel_modified(ch_id: String) -> bool:
	var s: PackedFloat32Array = _cached_samples.get(ch_id, PackedFloat32Array())
	if s.size() != 256:
		return false
	for i in 256:
		if absf(s[i] - float(i) / 255.0) > 0.005:
			return true
	return false

func is_any_modified() -> bool:
	for d in CHANNEL_DEFS:
		if is_channel_modified(String(d["id"])):
			return true
	return false

func build_packed_lut_256() -> Array:
	var out: Array = []
	out.resize(256)
	var s_rgb: PackedFloat32Array = _cached_samples.get("rgb", PackedFloat32Array())
	var s_r: PackedFloat32Array = _cached_samples.get("r", PackedFloat32Array())
	var s_g: PackedFloat32Array = _cached_samples.get("g", PackedFloat32Array())
	var s_b: PackedFloat32Array = _cached_samples.get("b", PackedFloat32Array())
	for i in 256:
		var v0 := clampi(int(round((s_rgb[i] if s_rgb.size() == 256 else float(i) / 255.0) * 255.0)), 0, 255)
		var v1 := clampi(int(round((s_r[i] if s_r.size() == 256 else float(i) / 255.0) * 255.0)), 0, 255)
		var v2 := clampi(int(round((s_g[i] if s_g.size() == 256 else float(i) / 255.0) * 255.0)), 0, 255)
		var v3 := clampi(int(round((s_b[i] if s_b.size() == 256 else float(i) / 255.0) * 255.0)), 0, 255)
		out[i] = v0 | (v1 << 8) | (v2 << 16) | (v3 << 24)
	return out

func _build_ui() -> void:
	# Row 1: 4 Channel tabs (RGB / R / G / B) + Reset channel button
	var top_row := HBoxContainer.new()
	top_row.add_theme_constant_override("separation", 4)
	for cd in CHANNEL_DEFS:
		var cid: String = cd["id"]
		var b := Button.new()
		b.text = String(cd["label"])
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(36, 22)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", 10)
		b.pressed.connect(func():
			active_channel = cid
			_drag_idx = -1
			_hover_idx = -1
			_refresh_channel_buttons()
			if _canvas != null: _canvas.queue_redraw()
		)
		top_row.add_child(b)
		_chan_btns[cid] = b

	var rst_ch := Button.new()
	rst_ch.text = "重置" if _is_zh() else "Reset"
	rst_ch.tooltip_text = "重置当前通道曲线（Shift+点击重置全部 4 通道）" if _is_zh() else "Reset active channel (Shift+Click resets all)"
	rst_ch.focus_mode = Control.FOCUS_NONE
	ThemeManager.style_micro_btn(rst_ch)
	rst_ch.pressed.connect(func():
		if Input.is_key_pressed(KEY_SHIFT):
			reset_all_channels(true)
		else:
			reset_active_channel(true)
	)
	top_row.add_child(rst_ch)
	add_child(top_row)

	# Row 2: Interactive 152px-tall Tone Curve Canvas
	_canvas = Control.new()
	_canvas.custom_minimum_size = Vector2(268, 152)
	_canvas.mouse_default_cursor_shape = Control.CURSOR_CROSS
	_canvas.tooltip_text = "左键点击添加或拖动控制点；右键/双击内部点删除" if _is_zh() else "Left-click to add/drag point; right-click or double-click interior point to delete"
	_canvas.draw.connect(_draw_curve)
	_canvas.gui_input.connect(_on_canvas_gui_input)
	_canvas.mouse_exited.connect(func():
		if _drag_idx < 0:
			_hover_idx = -1
			_update_coord_label(-1, Vector2.ZERO)
			_canvas.queue_redraw()
	)
	add_child(_canvas)

	# Row 3: Preset chips + Live coordinate readout
	var bot_row := HBoxContainer.new()
	bot_row.add_theme_constant_override("separation", 3)
	for p in PRESETS:
		var pid: String = p["id"]
		var pb := Button.new()
		pb.text = String(p["zh"] if _is_zh() else p["en"])
		pb.focus_mode = Control.FOCUS_NONE
		ThemeManager.style_micro_btn(pb)
		pb.pressed.connect(func(): apply_preset(pid, true))
		bot_row.add_child(pb)

	var sp := Control.new(); sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bot_row.add_child(sp)

	_coord_lbl = Label.new()
	_coord_lbl.text = "0 → 0"
	_coord_lbl.add_theme_font_size_override("font_size", 10)
	_coord_lbl.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
	_coord_lbl.visible = false
	bot_row.add_child(_coord_lbl)
	add_child(bot_row)

	_refresh_channel_buttons()

func _refresh_channel_buttons() -> void:
	for cd in CHANNEL_DEFS:
		var cid: String = cd["id"]
		if not _chan_btns.has(cid):
			continue
		var b: Button = _chan_btns[cid]
		var col: Color = cd["col"]
		var is_act := (cid == active_channel)
		var is_mod := is_channel_modified(cid)
		b.text = String(cd["label"]) + (" •" if is_mod else "")
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(col.r, col.g, col.b, 0.20) if is_act else Color(1, 1, 1, 0.04)
		sb.set_border_width_all(1)
		sb.border_color = col if is_act else Color(1, 1, 1, 0.11)
		sb.set_corner_radius_all(5)
		sb.content_margin_left = 4; sb.content_margin_right = 4; sb.content_margin_top = 2; sb.content_margin_bottom = 2
		b.add_theme_stylebox_override("normal", sb)
		var hsb := sb.duplicate() as StyleBoxFlat
		hsb.bg_color = Color(col.r, col.g, col.b, 0.28)
		b.add_theme_stylebox_override("hover", hsb)
		b.add_theme_color_override("font_color", Color.WHITE if is_act else Color(col.r, col.g, col.b, 0.85))

func _recompute_all_channels() -> void:
	for cd in CHANNEL_DEFS:
		_recompute_channel(String(cd["id"]))

func _recompute_channel(ch_id: String) -> void:
	var pts: Array = curves.get(ch_id, [[0.0, 0.0], [1.0, 1.0]])
	_cached_samples[ch_id] = eval_monotone_cubic_256(pts)

static func eval_monotone_cubic_256(raw_pts: Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(256)
	if raw_pts.size() < 2:
		for i in 256: out[i] = float(i) / 255.0
		return out
	var pts: Array = raw_pts.duplicate(true)
	pts.sort_custom(func(a, b): return float(a[0]) < float(b[0]))
	var n := pts.size()
	var dx := PackedFloat32Array(); dx.resize(n - 1)
	var d := PackedFloat32Array(); d.resize(n - 1)
	var m := PackedFloat32Array(); m.resize(n)
	for i in range(n - 1):
		dx[i] = maxf(1e-5, float(pts[i + 1][0]) - float(pts[i][0]))
		d[i] = (float(pts[i + 1][1]) - float(pts[i][1])) / dx[i]
	m[0] = d[0]
	m[n - 1] = d[n - 2]
	for i in range(1, n - 1):
		if d[i - 1] * d[i] <= 0.0:
			m[i] = 0.0
		else:
			m[i] = 0.5 * (d[i - 1] + d[i])
	for i in range(n - 1):
		if absf(d[i]) < 1e-6:
			m[i] = 0.0
			m[i + 1] = 0.0
		else:
			var a := m[i] / d[i]
			var b := m[i + 1] / d[i]
			var h := sqrt(a * a + b * b)
			if h > 3.0:
				var tau := 3.0 / h
				m[i] = tau * a * d[i]
				m[i + 1] = tau * b * d[i]
	var seg := 0
	for i in 256:
		var x := float(i) / 255.0
		var y := x
		if x <= float(pts[0][0]):
			y = float(pts[0][1])
		elif x >= float(pts[n - 1][0]):
			y = float(pts[n - 1][1])
		else:
			while seg + 1 < n - 1 and x > float(pts[seg + 1][0]):
				seg += 1
			var h := dx[seg]
			var t := clampf((x - float(pts[seg][0])) / h, 0.0, 1.0)
			var t2 := t * t
			var t3 := t2 * t
			var h00 := 2.0 * t3 - 3.0 * t2 + 1.0
			var h10 := t3 - 2.0 * t2 + t
			var h01 := -2.0 * t3 + 3.0 * t2
			var h11 := t3 - t2
			y = h00 * float(pts[seg][1]) + h10 * h * m[seg] + h01 * float(pts[seg + 1][1]) + h11 * h * m[seg + 1]
		out[i] = clampf(y, 0.0, 1.0)
	return out

func _norm_to_px(p: Vector2) -> Vector2:
	var pad := 7.0
	var inner := Vector2(maxf(1.0, _canvas.size.x - pad * 2.0), maxf(1.0, _canvas.size.y - pad * 2.0))
	return Vector2(pad + p.x * inner.x, pad + (1.0 - p.y) * inner.y)

func _px_to_norm(px: Vector2) -> Vector2:
	var pad := 7.0
	var inner := Vector2(maxf(1.0, _canvas.size.x - pad * 2.0), maxf(1.0, _canvas.size.y - pad * 2.0))
	return Vector2(clampf((px.x - pad) / inner.x, 0.0, 1.0), clampf(1.0 - (px.y - pad) / inner.y, 0.0, 1.0))

func _get_chan_def(ch_id: String) -> Dictionary:
	for d in CHANNEL_DEFS:
		if String(d["id"]) == ch_id:
			return d
	return CHANNEL_DEFS[0]

func _draw_curve() -> void:
	var sz := _canvas.size
	var r := Rect2(Vector2.ZERO, sz)
	_canvas.draw_rect(r, Color("#0d1016"), true)

	var pad := 7.0
	var ir := Rect2(Vector2(pad, pad), Vector2(maxf(1.0, sz.x - pad * 2.0), maxf(1.0, sz.y - pad * 2.0)))

	# 1. Subtle model histogram backdrop for active channel
	var h_key := "l" if active_channel == "rgb" else active_channel
	var arr: PackedInt32Array = _hist_data.get(h_key, PackedInt32Array())
	var bins := arr.size()
	if bins > 2:
		var inner_max := 1
		for bi in range(1, bins - 1):
			if arr[bi] > inner_max: inner_max = arr[bi]
		var step_x := ir.size.x / float(bins - 1)
		var fill_c: Color = _get_chan_def(active_channel)["fill"]
		var top_pts := PackedVector2Array()
		for bi in bins:
			var nrm := clampf(float(arr[bi]) / float(inner_max), 0.0, 1.0)
			top_pts.append(Vector2(ir.position.x + float(bi) * step_x, ir.end.y - pow(nrm, 0.72) * (ir.size.y - 6.0)))
		for bi in range(bins - 1):
			var p0 := top_pts[bi]; var p1 := top_pts[bi + 1]
			if p0.y < ir.end.y - 0.5 or p1.y < ir.end.y - 0.5:
				_canvas.draw_colored_polygon(PackedVector2Array([p0, p1, Vector2(p1.x, ir.end.y), Vector2(p0.x, ir.end.y)]), fill_c)

	# 2. 4x4 grid + identity diagonal reference
	for g in range(1, 4):
		var t := float(g) / 4.0
		var gx := ir.position.x + t * ir.size.x
		var gy := ir.position.y + t * ir.size.y
		_canvas.draw_line(Vector2(gx, ir.position.y), Vector2(gx, ir.end.y), Color(1, 1, 1, 0.07), 1.0)
		_canvas.draw_line(Vector2(ir.position.x, gy), Vector2(ir.end.x, gy), Color(1, 1, 1, 0.07), 1.0)
	_canvas.draw_line(Vector2(ir.position.x, ir.end.y), Vector2(ir.end.x, ir.position.y), Color(1, 1, 1, 0.14), 1.0, true)

	# 3. Inactive modified channel curves faintly behind active curve
	for cd in CHANNEL_DEFS:
		var cid: String = cd["id"]
		if cid == active_channel or not is_channel_modified(cid):
			continue
		var s: PackedFloat32Array = _cached_samples.get(cid, PackedFloat32Array())
		if s.size() == 256:
			var c_pts := PackedVector2Array()
			for i in range(0, 256, 4):
				c_pts.append(_norm_to_px(Vector2(float(i) / 255.0, s[i])))
			c_pts.append(_norm_to_px(Vector2(1.0, s[255])))
			var cc: Color = cd["col"]
			_canvas.draw_polyline(c_pts, Color(cc.r, cc.g, cc.b, 0.36), 1.2, true)

	# 4. Active channel spline curve
	var act_def := _get_chan_def(active_channel)
	var act_col: Color = act_def["col"]
	var act_s: PackedFloat32Array = _cached_samples.get(active_channel, PackedFloat32Array())
	if act_s.size() == 256:
		var line_pts := PackedVector2Array()
		for i in range(0, 256, 2):
			line_pts.append(_norm_to_px(Vector2(float(i) / 255.0, act_s[i])))
		line_pts.append(_norm_to_px(Vector2(1.0, act_s[255])))
		_canvas.draw_polyline(line_pts, Color(act_col.r, act_col.g, act_col.b, 0.30), 4.0, true)
		_canvas.draw_polyline(line_pts, act_col, 1.85, true)

	# 5. Interactive Control Points
	var pts: Array = curves.get(active_channel, [[0.0, 0.0], [1.0, 1.0]])
	for i in pts.size():
		if _tossed and i == _drag_idx:
			continue
		var p_px := _norm_to_px(Vector2(float(pts[i][0]), float(pts[i][1])))
		var is_hi := (i == _drag_idx or i == _hover_idx)
		var rad := 5.2 if is_hi else 4.0
		_canvas.draw_circle(p_px, rad + 1.4, Color(0, 0, 0, 0.78))
		_canvas.draw_circle(p_px, rad, ThemeManager.COL_ACCENT if is_hi else act_col)
		_canvas.draw_circle(p_px, maxf(1.5, rad - 1.6), Color.WHITE if is_hi else Color("#14171e"))

	# Outer border
	_canvas.draw_rect(r, Color(1, 1, 1, 0.12), false, 1.0)

func _find_hit_point(px: Vector2, hit_r: float = 10.0) -> int:
	var pts: Array = curves.get(active_channel, [])
	var best_i := -1
	var best_d := hit_r
	for i in pts.size():
		var d := px.distance_to(_norm_to_px(Vector2(float(pts[i][0]), float(pts[i][1]))))
		if d <= best_d:
			best_d = d
			best_i = i
	return best_i

func _update_coord_label(idx: int, norm_p: Vector2) -> void:
	if _coord_lbl == null:
		return
	if idx < 0:
		_coord_lbl.visible = false
		return
	_coord_lbl.visible = true
	_coord_lbl.text = "%d → %d" % [int(round(norm_p.x * 255.0)), int(round(norm_p.y * 255.0))]

func _on_canvas_gui_input(ev: InputEvent) -> void:
	var pts: Array = curves.get(active_channel, [[0.0, 0.0], [1.0, 1.0]])
	if ev is InputEventMouseButton:
		var mb := ev as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			var hi := _find_hit_point(mb.position, 12.0)
			if hi > 0 and hi < pts.size() - 1:
				pts.remove_at(hi)
				_recompute_channel(active_channel)
				_refresh_channel_buttons()
				_canvas.queue_redraw()
				_emit_curve(true)
			return
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				var hi := _find_hit_point(mb.position, 11.0)
				var now := Time.get_ticks_msec()
				if hi >= 0 and hi == _last_click_idx and (now - _last_click_ms) < 290:
					# Double-click deletes interior point or resets endpoint
					_last_click_ms = 0
					if hi > 0 and hi < pts.size() - 1:
						pts.remove_at(hi)
					elif hi == 0:
						pts[0] = [0.0, 0.0]
					elif hi == pts.size() - 1:
						pts[hi] = [1.0, 1.0]
					_drag_idx = -1
					_recompute_channel(active_channel)
					_refresh_channel_buttons()
					_canvas.queue_redraw()
					_emit_curve(true)
					return
				_last_click_ms = now
				_last_click_idx = hi
				if hi >= 0:
					_drag_idx = hi
					_tossed = false
					_update_coord_label(hi, Vector2(float(pts[hi][0]), float(pts[hi][1])))
				elif pts.size() < 16:
					var np := _px_to_norm(mb.position)
					pts.append([np.x, np.y])
					pts.sort_custom(func(a, b): return float(a[0]) < float(b[0]))
					_drag_idx = _find_hit_point(mb.position, 18.0)
					_tossed = false
					_recompute_channel(active_channel)
					_refresh_channel_buttons()
					_update_coord_label(_drag_idx, np)
					_emit_curve(false)
				_canvas.queue_redraw()
			else:
				if _drag_idx >= 0:
					if _tossed and _drag_idx > 0 and _drag_idx < pts.size() - 1:
						pts.remove_at(_drag_idx)
					_drag_idx = -1
					_tossed = false
					_recompute_channel(active_channel)
					_refresh_channel_buttons()
					_canvas.queue_redraw()
					_emit_curve(true)
	elif ev is InputEventMouseMotion:
		var mm := ev as InputEventMouseMotion
		if _drag_idx >= 0 and _drag_idx < pts.size():
			var is_interior := (_drag_idx > 0 and _drag_idx < pts.size() - 1)
			# Tossing an interior point vertically far outside canvas deletes it smoothly
			if is_interior and (mm.position.y < -28.0 or mm.position.y > _canvas.size.y + 28.0):
				_tossed = true
				var tmp := pts.duplicate(true)
				tmp.remove_at(_drag_idx)
				_cached_samples[active_channel] = eval_monotone_cubic_256(tmp)
				_canvas.queue_redraw()
				_emit_curve(false)
				return
			_tossed = false
			var np := _px_to_norm(mm.position)
			var min_x := 0.0 if _drag_idx == 0 else (float(pts[_drag_idx - 1][0]) + 0.025)
			var max_x := 1.0 if _drag_idx == pts.size() - 1 else (float(pts[_drag_idx + 1][0]) - 0.025)
			if _drag_idx == 0:
				pts[0][0] = clampf(np.x, 0.0, maxf(0.0, max_x - 0.02))
				pts[0][1] = np.y
			elif _drag_idx == pts.size() - 1:
				pts[_drag_idx][0] = clampf(np.x, minf(1.0, min_x + 0.02), 1.0)
				pts[_drag_idx][1] = np.y
			else:
				pts[_drag_idx][0] = clampf(np.x, min_x, max_x)
				pts[_drag_idx][1] = np.y
			_recompute_channel(active_channel)
			_refresh_channel_buttons()
			_update_coord_label(_drag_idx, Vector2(float(pts[_drag_idx][0]), float(pts[_drag_idx][1])))
			_canvas.queue_redraw()
			_emit_curve(false)
		else:
			var hi := _find_hit_point(mm.position, 11.0)
			if hi != _hover_idx:
				_hover_idx = hi
				if hi >= 0 and hi < pts.size():
					_update_coord_label(hi, Vector2(float(pts[hi][0]), float(pts[hi][1])))
				else:
					_update_coord_label(-1, Vector2.ZERO)
				_canvas.queue_redraw()

func _emit_curve(committed: bool) -> void:
	curve_changed.emit(curves.duplicate(true), build_packed_lut_256(), committed)
