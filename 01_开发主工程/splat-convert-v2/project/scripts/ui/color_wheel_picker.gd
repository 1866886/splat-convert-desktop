class_name ColorWheelPicker
extends PanelContainer

## V1.9 Exact Reusable Upward-Opening ColorWheelPicker (matching v19_09_tool_inpaint_l0_wheel.png):
## - Header: "拾取颜色" + rounded preview swatch + "[🖊 取色器]" button
## - Smooth HiDPI ImageTexture 360-deg Hue Ring + Inscribed continuous SV Square (zero pixel grid!)
## - Single compact row: [#C4C4C4] + R 196  G 196  B 196
## - "最近使用的颜色" + 8 rounded color swatches persisted to disk
## - Anchors cleanly UPWARD above any bottom context-bar button inside _popup_layer!

signal color_changed(color: Color)
signal eyedropper_requested()

const WHEEL_SZ := 196
const RECENT_PATH := "user://splat_recent_colors.json"
const DEFAULT_RECENTS := [
	"#ffffff", "#cbd5e1", "#64748b", "#334155",
	"#f59e0b", "#ef4444", "#22c55e", "#38bdf8",
]

var current_color: Color = Color("#c4c4c4")
var _h: float = 0.56
var _s: float = 0.0
var _v: float = 0.77
var _recent: Array[Color] = []
var _i18n: I18nManager

var _title_lbl: Label
var _head_swatch: PanelContainer
var _eye_btn: Button
var _canvas: Control
var _ring_tex: ImageTexture
var _sv_tex: ImageTexture
var _sv_last_h: float = -1.0
var _hex_edit: LineEdit
var _r_field: DragFloatField
var _g_field: DragFloatField
var _b_field: DragFloatField
var _recent_lbl: Label
var _swatches_box: HBoxContainer
var _drag_part: String = ""

func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(236, 0)
	ThemeManager.style_popup_panel(self, 12, 11)
	_load_recent()
	_build_ring_texture()
	_build_ui()

func set_i18n(mgr: I18nManager) -> void:
	_i18n = mgr
	var zh := _is_zh()
	if _title_lbl != null: _title_lbl.text = "拾取颜色" if zh else "Pick Color"
	if _eye_btn != null: _eye_btn.text = "取色器" if zh else "Eyedropper"
	if _recent_lbl != null: _recent_lbl.text = "最近使用的颜色" if zh else "Recent Colors"

func _is_zh() -> bool:
	return _i18n == null or _i18n.current_lang == "zh-CN"

func open_above_anchor(col: Color, anchor: Control, popup_layer: Control) -> void:
	set_color_no_signal(col)
	visible = true
	reset_size()
	call_deferred("_position_above", anchor, popup_layer)

func _position_above(anchor: Control, popup_layer: Control) -> void:
	if not is_instance_valid(self) or popup_layer == null: return
	reset_size()
	var layer_sz := popup_layer.size
	var px := (layer_sz.x - size.x) * 0.5
	var py := maxf(14.0, layer_sz.y - size.y - 86.0)
	if anchor != null and is_instance_valid(anchor):
		var gp := anchor.global_position - popup_layer.global_position
		px = clampf(gp.x + anchor.size.x * 0.5 - size.x * 0.5, 14.0, maxf(14.0, layer_sz.x - size.x - 14.0))
		py = maxf(14.0, gp.y - size.y - 12.0)
	position = Vector2(px, py)
	UiMotion.slide_up(self, 0.15)

func close_picker() -> void:
	visible = false

func set_color_no_signal(col: Color) -> void:
	current_color = Color(col.r, col.g, col.b, 1.0)
	if col.s > 0.002:
		_h = col.h
	_s = col.s
	_v = col.v
	_sync_inputs()
	_ensure_sv_texture()
	if _canvas != null: _canvas.queue_redraw()

func push_recent_color(col: Color) -> void:
	var hx := col.to_html(false).to_lower()
	for i in range(_recent.size() - 1, -1, -1):
		if _recent[i].to_html(false).to_lower() == hx:
			_recent.remove_at(i)
	_recent.insert(0, Color(col.r, col.g, col.b, 1.0))
	if _recent.size() > 8:
		_recent.resize(8)
	_save_recent()
	_rebuild_swatches()

func _build_ui() -> void:
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 9)
	add_child(vb)

	# Header: "拾取颜色" + rounded swatch + "[🖊 取色器]"
	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 6)
	_title_lbl = Label.new()
	_title_lbl.text = "拾取颜色" if _is_zh() else "Pick Color"
	_title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_lbl.add_theme_font_size_override("font_size", 12)
	hdr.add_child(_title_lbl)

	_head_swatch = PanelContainer.new()
	_head_swatch.custom_minimum_size = Vector2(22, 22)
	_head_swatch.add_theme_stylebox_override("panel", ThemeManager.make_box(current_color, Color(1, 1, 1, 0.35), 1, 5, 0, 0))
	hdr.add_child(_head_swatch)

	_eye_btn = Button.new()
	_eye_btn.text = "取色器" if _is_zh() else "Eyedropper"
	_eye_btn.icon = EditorIcons.get_icon("eyedropper", 13)
	_eye_btn.add_theme_font_size_override("font_size", 11)
	ThemeManager.style_ctx_btn(_eye_btn, false, 7, 8, 3)
	_eye_btn.pressed.connect(func():
		visible = false
		eyedropper_requested.emit()
	)
	hdr.add_child(_eye_btn)
	vb.add_child(hdr)

	# Smooth HiDPI Wheel + Inscribed SV Square Canvas
	var cwrap := CenterContainer.new()
	_canvas = Control.new()
	_canvas.custom_minimum_size = Vector2(WHEEL_SZ, WHEEL_SZ)
	_canvas.mouse_default_cursor_shape = Control.CURSOR_CROSS
	_canvas.draw.connect(_draw_wheel)
	_canvas.gui_input.connect(_on_wheel_input)
	cwrap.add_child(_canvas)
	vb.add_child(cwrap)

	# Compact single row: [#C4C4C4] + R + G + B
	var inp_row := HBoxContainer.new()
	inp_row.add_theme_constant_override("separation", 4)
	_hex_edit = LineEdit.new()
	_hex_edit.custom_minimum_size = Vector2(68, 24)
	_hex_edit.add_theme_font_size_override("font_size", 11)
	_hex_edit.text_submitted.connect(_on_hex_submitted)
	_hex_edit.focus_exited.connect(func(): _on_hex_submitted(_hex_edit.text))
	inp_row.add_child(_hex_edit)

	_r_field = DragFloatField.new(); _r_field.setup("R", 196, 0, 255, 1, 196, 0)
	_g_field = DragFloatField.new(); _g_field.setup("G", 196, 0, 255, 1, 196, 0)
	_b_field = DragFloatField.new(); _b_field.setup("B", 196, 0, 255, 1, 196, 0)
	for f in [_r_field, _g_field, _b_field]:
		f.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		f.custom_minimum_size = Vector2(46, 24)
		f.value_changed.connect(func(_x): _on_rgb_fields_changed())
		f.value_committed.connect(func(_x): push_recent_color(current_color))
		inp_row.add_child(f)
	vb.add_child(inp_row)

	# Recent colors label + 8 rounded swatches
	_recent_lbl = Label.new()
	_recent_lbl.text = "最近使用的颜色" if _is_zh() else "Recent Colors"
	_recent_lbl.add_theme_font_size_override("font_size", 10)
	_recent_lbl.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
	vb.add_child(_recent_lbl)

	_swatches_box = HBoxContainer.new()
	_swatches_box.add_theme_constant_override("separation", 5)
	vb.add_child(_swatches_box)

	_ensure_sv_texture()
	_rebuild_swatches()
	_sync_inputs()

func _build_ring_texture() -> void:
	var img := Image.create(WHEEL_SZ, WHEEL_SZ, false, Image.FORMAT_RGBA8)
	var cx := float(WHEEL_SZ) * 0.5
	var r_out := float(WHEEL_SZ) * 0.48
	var r_in := float(WHEEL_SZ) * 0.35
	for y in WHEEL_SZ:
		for x in WHEEL_SZ:
			var dx := float(x) + 0.5 - cx
			var dy := float(y) + 0.5 - cx
			var d := sqrt(dx * dx + dy * dy)
			if d >= r_in - 1.2 and d <= r_out + 1.2:
				var a_out := clampf(r_out + 0.6 - d, 0.0, 1.0)
				var a_in := clampf(d - (r_in - 0.6), 0.0, 1.0)
				var alpha := minf(a_out, a_in)
				var h := fposmod(atan2(dy, dx) / TAU + 0.25, 1.0)
				var col := Color.from_hsv(h, 1.0, 1.0, alpha)
				img.set_pixel(x, y, col)
			else:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
	_ring_tex = ImageTexture.create_from_image(img)

func _ensure_sv_texture() -> void:
	if absf(_sv_last_h - _h) < 0.001 and _sv_tex != null:
		return
	_sv_last_h = _h
	var sz := 96
	var img := Image.create(sz, sz, false, Image.FORMAT_RGBA8)
	for y in sz:
		var v := 1.0 - float(y) / float(sz - 1)
		for x in sz:
			var s := float(x) / float(sz - 1)
			img.set_pixel(x, y, Color.from_hsv(_h, s, v, 1.0))
	if _sv_tex == null:
		_sv_tex = ImageTexture.create_from_image(img)
	else:
		_sv_tex.update(img)

func _get_sq_rect() -> Rect2:
	var c := Vector2(WHEEL_SZ * 0.5, WHEEL_SZ * 0.5)
	var r_in := WHEEL_SZ * 0.35
	var half_sq := r_in * 0.68
	return Rect2(c - Vector2(half_sq, half_sq), Vector2(half_sq * 2.0, half_sq * 2.0))

func _draw_wheel() -> void:
	var c := Vector2(WHEEL_SZ * 0.5, WHEEL_SZ * 0.5)
	var r_out := WHEEL_SZ * 0.48
	var r_in := WHEEL_SZ * 0.35
	if _ring_tex != null:
		_canvas.draw_texture_rect(_ring_tex, Rect2(0, 0, WHEEL_SZ, WHEEL_SZ), false)

	var sq_rect := _get_sq_rect()
	_ensure_sv_texture()
	if _sv_tex != null:
		_canvas.draw_texture_rect(_sv_tex, sq_rect, false)
	_canvas.draw_rect(sq_rect, Color(1, 1, 1, 0.28), false, 1.0)

	# Hue ring marker
	var ha := (_h - 0.25) * TAU
	var hp := c + Vector2(cos(ha), sin(ha)) * ((r_in + r_out) * 0.5)
	_canvas.draw_arc(hp, 6.2, 0.0, TAU, 20, Color(0, 0, 0, 0.65), 2.5, true)
	_canvas.draw_arc(hp, 5.2, 0.0, TAU, 20, Color.WHITE, 2.0, true)

	# SV marker
	var svp := sq_rect.position + Vector2(_s * sq_rect.size.x, (1.0 - _v) * sq_rect.size.y)
	_canvas.draw_arc(svp, 6.2, 0.0, TAU, 20, Color(0, 0, 0, 0.72), 2.5, true)
	_canvas.draw_arc(svp, 5.2, 0.0, TAU, 20, Color.WHITE, 1.8, true)

func _on_wheel_input(event: InputEvent) -> void:
	var c := Vector2(WHEEL_SZ * 0.5, WHEEL_SZ * 0.5)
	var r_in := WHEEL_SZ * 0.35
	var sq_rect := _get_sq_rect()
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				var d := mb.position.distance_to(c)
				if d >= r_in * 0.94:
					_drag_part = "ring"
				elif sq_rect.has_point(mb.position):
					_drag_part = "sv"
				_update_from_wheel_pos(mb.position, c, sq_rect)
			else:
				if not _drag_part.is_empty():
					push_recent_color(current_color)
				_drag_part = ""
	elif event is InputEventMouseMotion and not _drag_part.is_empty():
		_update_from_wheel_pos(event.position, c, sq_rect)

func _update_from_wheel_pos(pos: Vector2, c: Vector2, sq_rect: Rect2) -> void:
	if _drag_part == "ring":
		var ang := atan2(pos.y - c.y, pos.x - c.x)
		_h = fposmod(ang / TAU + 0.25, 1.0)
		_ensure_sv_texture()
	elif _drag_part == "sv":
		_s = clampf((pos.x - sq_rect.position.x) / sq_rect.size.x, 0.0, 1.0)
		_v = clampf(1.0 - (pos.y - sq_rect.position.y) / sq_rect.size.y, 0.0, 1.0)
	current_color = Color.from_hsv(_h, _s, _v, 1.0)
	_sync_inputs()
	_canvas.queue_redraw()
	color_changed.emit(current_color)

func _on_rgb_fields_changed() -> void:
	current_color = Color(_r_field.value / 255.0, _g_field.value / 255.0, _b_field.value / 255.0, 1.0)
	if current_color.s > 0.002: _h = current_color.h
	_s = current_color.s; _v = current_color.v
	_ensure_sv_texture()
	if _hex_edit != null: _hex_edit.text = "#" + current_color.to_html(false).to_upper()
	_update_head_swatch()
	_canvas.queue_redraw()
	color_changed.emit(current_color)

func _on_hex_submitted(txt: String) -> void:
	var s := txt.strip_edges()
	if not s.begins_with("#"): s = "#" + s
	if Color.html_is_valid(s):
		set_color_no_signal(Color(s))
		push_recent_color(current_color)
		color_changed.emit(current_color)

func _update_head_swatch() -> void:
	if _head_swatch != null:
		_head_swatch.add_theme_stylebox_override("panel", ThemeManager.make_box(current_color, Color(1, 1, 1, 0.35), 1, 5, 0, 0))

func _sync_inputs() -> void:
	if _hex_edit != null: _hex_edit.text = "#" + current_color.to_html(false).to_upper()
	if _r_field != null: _r_field.set_value_no_signal(round(current_color.r * 255.0))
	if _g_field != null: _g_field.set_value_no_signal(round(current_color.g * 255.0))
	if _b_field != null: _b_field.set_value_no_signal(round(current_color.b * 255.0))
	_update_head_swatch()

func _rebuild_swatches() -> void:
	if _swatches_box == null: return
	for c in _swatches_box.get_children(): c.queue_free()
	for col in _recent:
		var sw := Button.new()
		sw.custom_minimum_size = Vector2(21, 21)
		sw.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sw.focus_mode = Control.FOCUS_NONE
		sw.tooltip_text = "#" + col.to_html(false).to_upper()
		sw.add_theme_stylebox_override("normal", ThemeManager.make_box(col, Color(1, 1, 1, 0.22), 1, 4, 0, 0))
		sw.add_theme_stylebox_override("hover", ThemeManager.make_box(col, Color.WHITE, 1, 4, 0, 0))
		sw.add_theme_stylebox_override("pressed", ThemeManager.make_box(col, ThemeManager.COL_ACCENT, 2, 4, 0, 0))
		var cc: Color = col
		sw.pressed.connect(func():
			set_color_no_signal(cc)
			color_changed.emit(cc)
		)
		_swatches_box.add_child(sw)

func _load_recent() -> void:
	_recent.clear()
	if FileAccess.file_exists(RECENT_PATH):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(RECENT_PATH))
		if parsed is Array:
			for h in parsed:
				if Color.html_is_valid(str(h)): _recent.append(Color(str(h)))
	for dh in DEFAULT_RECENTS:
		if _recent.size() >= 8: break
		var c := Color(dh)
		var dup := false
		for ex in _recent:
			if ex.to_html(false) == c.to_html(false): dup = true; break
		if not dup: _recent.append(c)

func _save_recent() -> void:
	var arr := []
	for c in _recent: arr.append("#" + c.to_html(false).to_upper())
	var fa := FileAccess.open(RECENT_PATH, FileAccess.WRITE)
	if fa != null:
		fa.store_string(JSON.stringify(arr))
		fa.close()
