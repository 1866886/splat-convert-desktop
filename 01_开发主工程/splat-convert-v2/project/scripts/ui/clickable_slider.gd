class_name ClickableSlider
extends HBoxContainer

## 100% V1.9 Precision Camera-Raw / Lightroom / Context-Bar Slider (06-animations-menus-color-pro.css L709-839):
## - Center-aligned thin 3px track with vertical center tick mark + bi-directional #f97316 orange fill
##   (or smooth custom color gradient e.g. Temp / Tint / Vibrance / Saturation!)
## - Crisp circular thumb (Lightroom silver-white #f1f5f9 w/ dark ring + orange focus halo on hover/drag,
##   or classic orange-dot white-ring style)
## - Double-click track resets to default value!
## - Click-to-edit right-aligned monospace readout:
##   * Turns warm amber (#fdba74) when modified from default!
##   * Shows leading '+' for positive symmetric values when `show_plus_sign = true`
##   * Typing inside inline LineEdit LIVE-APPLIES immediately; Enter/Blur commits; Esc reverts!

signal value_changed(val: float)
signal value_committed(val: float)

var value: float = 0.0
var min_val: float = 0.0
var max_val: float = 1.0
var step_val: float = 0.01
var default_val: float = 0.0
var display_scale: float = 1.0
var display_offset: float = 0.0
var decimals: int = 0
var suffix: String = ""
var gradient_colors: PackedColorArray = PackedColorArray()
var show_plus_sign: bool = false
var camera_raw_style: bool = false
var disabled: bool = false:
	set(v):
		disabled = v
		if _track != null: _track.queue_redraw()
		if _val_lbl != null: _val_lbl.modulate = Color(1, 1, 1, 0.42) if v else Color.WHITE

var _track: Control
var _val_lbl: Label
var _inline_edit: LineEdit
var _dragging: bool = false
var _hovered: bool = false
var _last_click_ms: int = 0
var _val_width: float = 42.0
var _display_override: String = ""
var _pre_edit_value: float = 0.0

func setup(init_v: float, mn: float, mx: float, st: float, def_v: float, p_decimals: int = 0, p_suffix: String = "", p_disp_scale: float = 1.0, p_disp_offset: float = 0.0, p_val_w: float = 40.0, p_grad: PackedColorArray = PackedColorArray(), p_show_plus: bool = false, p_cr_style: bool = false) -> void:
	min_val = mn
	max_val = mx
	step_val = maxf(1e-5, st)
	default_val = def_v
	decimals = p_decimals
	suffix = p_suffix
	display_scale = p_disp_scale
	display_offset = p_disp_offset
	_val_width = p_val_w
	gradient_colors = p_grad
	show_plus_sign = p_show_plus
	camera_raw_style = p_cr_style
	value = clampf(init_v, mn, mx)
	if is_node_ready():
		_refresh_text()
		if _track != null: _track.queue_redraw()

func set_value_no_signal(v: float) -> void:
	value = clampf(v, min_val, max_val)
	_refresh_text()
	if _track != null: _track.queue_redraw()

func reset_to_default() -> void:
	if disabled:
		return
	_set_from_value(default_val, true)

func set_display_override(txt: String) -> void:
	_display_override = txt
	if _val_lbl != null:
		_refresh_text()

func _ready() -> void:
	add_theme_constant_override("separation", 6)
	alignment = BoxContainer.ALIGNMENT_CENTER

	_track = Control.new()
	_track.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_track.custom_minimum_size = Vector2(76, 18)
	_track.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_track.draw.connect(_draw_track)
	_track.gui_input.connect(_on_track_input)
	_track.mouse_entered.connect(func(): _hovered = true; _track.queue_redraw())
	_track.mouse_exited.connect(func(): _hovered = false; _track.queue_redraw())
	add_child(_track)

	_val_lbl = Label.new()
	_val_lbl.custom_minimum_size = Vector2(_val_width, 18)
	_val_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_val_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_val_lbl.add_theme_font_size_override("font_size", 11)
	_val_lbl.add_theme_color_override("font_color", Color(0.796, 0.835, 0.882, 0.85))
	_val_lbl.mouse_filter = Control.MOUSE_FILTER_STOP
	_val_lbl.mouse_default_cursor_shape = Control.CURSOR_IBEAM
	_val_lbl.tooltip_text = "点击输入精确数值"
	_val_lbl.gui_input.connect(_on_val_label_input)
	add_child(_val_lbl)

	_inline_edit = LineEdit.new()
	_inline_edit.visible = false
	_inline_edit.custom_minimum_size = Vector2(maxf(_val_width + 4.0, 46.0), 19)
	_inline_edit.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_inline_edit.add_theme_font_size_override("font_size", 11)
	_inline_edit.add_theme_stylebox_override("normal", ThemeManager.make_box(Color("#0f1218"), ThemeManager.COL_ACCENT, 1, 4, 4, 1))
	_inline_edit.add_theme_stylebox_override("focus", ThemeManager.make_box(Color("#0f1218"), ThemeManager.COL_ACCENT, 1, 4, 4, 1))
	_inline_edit.text_changed.connect(_on_inline_live_changed)
	_inline_edit.text_submitted.connect(_commit_inline_edit)
	_inline_edit.focus_exited.connect(func(): if _inline_edit.visible: _commit_inline_edit(_inline_edit.text))
	_inline_edit.gui_input.connect(func(ev):
		if ev is InputEventKey and (ev as InputEventKey).pressed and (ev as InputEventKey).keycode == KEY_ESCAPE:
			_inline_edit.visible = false
			_val_lbl.visible = true
			_set_from_value(_pre_edit_value, false)
	)
	add_child(_inline_edit)
	set_process_input(true)
	_refresh_text()

func set_i18n(i18n: I18nManager) -> void:
	if _val_lbl != null and i18n != null:
		_val_lbl.tooltip_text = i18n.t("editor.common.clickToEditNumber", {}, "点击输入精确数值")

func _input(event: InputEvent) -> void:
	if _inline_edit == null or not _inline_edit.visible:
		return
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		var gp := (event as InputEventMouseButton).global_position
		if not _inline_edit.get_global_rect().has_point(gp):
			_commit_inline_edit(_inline_edit.text)

func _draw_track() -> void:
	var w := _track.size.x
	var h := _track.size.y
	if w < 12.0: return
	var pad := 6.0
	var tw := w - pad * 2.0
	var cy := h * 0.5
	var th := 3.0 if camera_raw_style else 3.5

	var span := maxf(1e-6, max_val - min_val)
	var frac := clampf((value - min_val) / span, 0.0, 1.0)
	var def_frac := clampf((default_val - min_val) / span, 0.0, 1.0)
	var tx := pad + frac * tw
	var dx := pad + def_frac * tw

	# 1. Track base (gradient or V1.9 subtle dark neutral bar)
	if gradient_colors.size() >= 2:
		var segs := 28
		for i in segs:
			var t0 := float(i) / float(segs)
			var t1 := float(i + 1) / float(segs)
			var tm := (t0 + t1) * 0.5
			var col := _sample_grad(tm)
			if disabled: col.a *= 0.35
			_track.draw_rect(Rect2(pad + t0 * tw, cy - th * 0.5, (t1 - t0) * tw + 0.6, th), col, true)
	else:
		var base_col := Color(1, 1, 1, 0.14 if not disabled else 0.07)
		_track.draw_rect(Rect2(pad, cy - th * 0.5, tw, th), base_col, true)
		# V1.9 bi-directional orange fill from default_val to current value!
		var fx0 := minf(tx, dx)
		var fw := absf(tx - dx)
		if fw > 0.5:
			var fill_bar := Color(0.976, 0.451, 0.086, 0.90 if not disabled else 0.35)
			_track.draw_rect(Rect2(fx0, cy - th * 0.5, fw, th), fill_bar, true)

	# 2. V1.9 vertical center tick mark (.cr-mid-tick) for interior default sliders!
	if def_frac > 0.04 and def_frac < 0.96:
		_track.draw_line(Vector2(dx, cy - 3.5), Vector2(dx, cy + 3.5), Color(1, 1, 1, 0.30 if not disabled else 0.12), 1.0)

	# 3. Thumb handle (V1.9 Lightroom silver-white thumb with dark border & orange hover ring, or crisp orange dot)
	if camera_raw_style:
		var r := 5.6 if (_dragging or _hovered) else 4.8
		if _dragging or _hovered:
			_track.draw_circle(Vector2(tx, cy), r + 1.8, ThemeManager.COL_ACCENT if not disabled else Color("#64748b"))
		else:
			_track.draw_circle(Vector2(tx, cy), r + 1.1, Color(1, 1, 1, 0.38 if not disabled else 0.18))
		_track.draw_circle(Vector2(tx, cy), r + 0.2, Color("#181b21"))
		_track.draw_circle(Vector2(tx, cy), r - 0.9, Color.WHITE if (_dragging or _hovered) else (Color("#f1f5f9") if not disabled else Color("#64748b")))
	else:
		var r := 6.0 if (_dragging or _hovered) else 5.2
		var fill_col := Color("#fb923c") if (_dragging or _hovered) else Color("#f97316")
		var ring_col := Color("#fff3ea")
		if disabled:
			fill_col = Color("#64748b")
			ring_col = Color(1, 1, 1, 0.45)
		_track.draw_circle(Vector2(tx, cy), r + 1.4, ring_col)
		_track.draw_circle(Vector2(tx, cy), r - 0.4, fill_col)

func _sample_grad(t: float) -> Color:
	var n := gradient_colors.size()
	if n == 0: return Color(1, 1, 1, 0.2)
	if n == 1: return gradient_colors[0]
	var pos := clampf(t, 0.0, 1.0) * float(n - 1)
	var idx := mini(int(floor(pos)), n - 2)
	return gradient_colors[idx].lerp(gradient_colors[idx + 1], pos - float(idx))

func _on_track_input(ev: InputEvent) -> void:
	if disabled: return
	if ev is InputEventMouseButton and (ev as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		var mb := ev as InputEventMouseButton
		if mb.pressed:
			var now := Time.get_ticks_msec()
			if now - _last_click_ms < 290:
				_last_click_ms = 0
				_set_from_value(default_val, true)
				return
			_last_click_ms = now
			_dragging = true
			_update_from_x(mb.position.x)
		else:
			if _dragging:
				_dragging = false
				_track.queue_redraw()
				value_committed.emit(value)
	elif ev is InputEventMouseMotion and _dragging:
		_update_from_x((ev as InputEventMouseMotion).position.x)

func _update_from_x(x: float) -> void:
	var pad := 6.0
	var tw := maxf(1.0, _track.size.x - pad * 2.0)
	var frac := clampf((x - pad) / tw, 0.0, 1.0)
	var raw := min_val + frac * (max_val - min_val)
	var snapped := snappedf(raw, step_val)
	_set_from_value(snapped, false)

func _set_from_value(v: float, commit: bool) -> void:
	var nv := clampf(v, min_val, max_val)
	var changed := absf(nv - value) > 1e-6
	value = nv
	_refresh_text()
	_track.queue_redraw()
	if changed or commit:
		value_changed.emit(value)
	if commit:
		value_committed.emit(value)

func _on_val_label_input(ev: InputEvent) -> void:
	if disabled: return
	if ev is InputEventMouseButton and (ev as InputEventMouseButton).pressed and (ev as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		_pre_edit_value = value
		var disp := value * display_scale + display_offset
		_inline_edit.text = ("%.*f" % [decimals, disp])
		_val_lbl.visible = false
		_inline_edit.visible = true
		_inline_edit.grab_focus()
		_inline_edit.select_all()

func _on_inline_live_changed(txt: String) -> void:
	var cleaned := txt.strip_edges().replace("%", "").replace("px", "").replace("m", "")
	if cleaned.is_valid_float():
		var disp := cleaned.to_float()
		var internal := clampf((disp - display_offset) / maxf(1e-6, display_scale), min_val, max_val)
		if absf(internal - value) > 1e-6:
			value = internal
			_track.queue_redraw()
			value_changed.emit(value)

func _commit_inline_edit(txt: String) -> void:
	_inline_edit.visible = false
	_val_lbl.visible = true
	var cleaned := txt.strip_edges().replace("%", "").replace("px", "").replace("m", "")
	if cleaned.is_valid_float():
		var disp := cleaned.to_float()
		var internal := (disp - display_offset) / maxf(1e-6, display_scale)
		_set_from_value(internal, true)
	else:
		_refresh_text()

func _refresh_text() -> void:
	if _val_lbl == null: return
	if not _display_override.is_empty():
		_val_lbl.text = _display_override
		_val_lbl.add_theme_color_override("font_color", Color("#fdba74"))
		return
	var disp := value * display_scale + display_offset
	var is_mod := absf(value - default_val) > maxf(step_val * 0.4, 1e-4)
	_val_lbl.add_theme_color_override("font_color", Color("#fdba74") if is_mod else Color(0.796, 0.835, 0.882, 0.85))
	var plus := "+" if (show_plus_sign and disp > (0.004 if decimals > 0 else 0.4)) else ""
	if decimals <= 0:
		_val_lbl.text = "%s%d%s" % [plus, int(round(disp)), suffix]
	else:
		_val_lbl.text = "%s%.*f%s" % [plus, decimals, disp, suffix]
