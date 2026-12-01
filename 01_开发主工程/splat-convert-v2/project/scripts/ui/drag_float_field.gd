class_name DragFloatField
extends PanelContainer

## V1.9 -> V2.0 Global Numeric Drag-Scrub + Click-to-Input + Double-Click-Reset Widget
## Styled as an Apple-dark rounded capsule with optional colored X/Y/Z axis badge.
## - Horizontal mouse drag scrubs value (Shift = 0.1x fine, Alt = 10x coarse)
## - Click (<3px drag) focuses inline LineEdit (Enter commits, Esc reverts)
## - Double-click resets to default_value
## - Emits value_changed (live) and value_committed (single-step Undo on release!)

signal value_changed(val: float)
signal value_committed(val: float)

var label_text: String = ""
var label_color: Color = Color("#98a2b3")
var value: float = 0.0
var default_value: float = 0.0
var min_value: float = -10000.0
var max_value: float = 10000.0
var step: float = 0.01
var decimals: int = 2
var suffix: String = ""

var _lbl: Label
var _edit: LineEdit
var _dragging: bool = false
var _moved: bool = false
var _start_x: float = 0.0
var _start_val: float = 0.0
var _pre_focus_val: float = 0.0
var _escaped_edit: bool = false
var _last_click_ms: int = 0

func setup(p_label: String, p_val: float, p_min: float, p_max: float, p_step: float = 0.01, p_def: float = 0.0, p_dec: int = 2, p_suffix: String = "", p_lbl_color: Color = Color(-1, 0, 0, 0)) -> void:
	label_text = p_label
	value = p_val
	min_value = p_min
	max_value = p_max
	step = p_step
	default_value = p_def
	decimals = p_dec
	suffix = p_suffix
	if p_lbl_color.r >= 0.0:
		label_color = p_lbl_color
	elif p_label == "X":
		label_color = Color(0.729, 0.471, 0.471, 0.78) # V1.9 Attention Tier 4 restrained X
	elif p_label == "Y":
		label_color = Color(0.447, 0.651, 0.518, 0.78) # V1.9 Attention Tier 4 restrained Y
	elif p_label == "Z":
		label_color = Color(0.455, 0.580, 0.729, 0.78) # V1.9 Attention Tier 4 restrained Z
	else:
		label_color = Color("#98a2b3")
	_build()

func _build() -> void:
	for c in get_children():
		c.queue_free()
	var idle_box := ThemeManager.make_box(Color(0.071, 0.078, 0.098, 0.92), ThemeManager.COL_BORDER, 1, 6, 4, 1)
	var focus_box := ThemeManager.make_box(Color("#181c24"), Color(0.976, 0.451, 0.086, 0.72), 1, 6, 4, 1)
	add_theme_stylebox_override("panel", idle_box)
	custom_minimum_size = Vector2(54, 24)

	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 3)
	add_child(hb)

	if not label_text.is_empty():
		_lbl = Label.new()
		_lbl.text = label_text
		_lbl.add_theme_font_size_override("font_size", 10)
		_lbl.add_theme_color_override("font_color", label_color)
		_lbl.mouse_filter = Control.MOUSE_FILTER_STOP
		_lbl.mouse_default_cursor_shape = Control.CURSOR_HSIZE
		_lbl.gui_input.connect(_on_scrub_input)
		hb.add_child(_lbl)

	_edit = LineEdit.new()
	_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_edit.custom_minimum_size = Vector2(36, 20)
	_edit.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_edit.add_theme_font_size_override("font_size", 11)
	_edit.add_theme_stylebox_override("normal", ThemeManager.make_box(Color.TRANSPARENT, Color.TRANSPARENT, 0, 0, 2, 1))
	_edit.add_theme_stylebox_override("focus", ThemeManager.make_box(Color.TRANSPARENT, Color.TRANSPARENT, 0, 0, 2, 1))
	_edit.mouse_default_cursor_shape = Control.CURSOR_HSIZE
	_edit.gui_input.connect(_on_scrub_input)
	_edit.text_submitted.connect(_on_text_submitted)
	_edit.focus_entered.connect(func():
		_pre_focus_val = value
		_escaped_edit = false
		add_theme_stylebox_override("panel", focus_box)
		if _lbl != null:
			var hi := Color("#d68585") if label_text == "X" else (Color("#7ec296") if label_text == "Y" else (Color("#82b0e0") if label_text == "Z" else Color.WHITE))
			_lbl.add_theme_color_override("font_color", hi)
	)
	_edit.focus_exited.connect(func():
		add_theme_stylebox_override("panel", idle_box)
		if _lbl != null: _lbl.add_theme_color_override("font_color", label_color)
		if _escaped_edit:
			_escaped_edit = false
			set_value_no_signal(_pre_focus_val)
		else:
			_commit_text(_edit.text)
	)
	hb.add_child(_edit)
	set_value_no_signal(value)

func set_value_no_signal(v: float) -> void:
	value = clampf(v, min_value, max_value)
	if _edit != null and not _edit.has_focus():
		var fmt := "%." + str(decimals) + "f"
		_edit.text = (fmt % value) + suffix

func _on_scrub_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var kev := event as InputEventKey
		if kev.pressed and kev.keycode == KEY_ESCAPE and _edit != null and _edit.has_focus():
			_escaped_edit = true
			value = _pre_focus_val
			_edit.release_focus()
			set_value_no_signal(_pre_focus_val)
			accept_event()
			return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				if _edit != null and _edit.has_focus():
					return # Let normal text cursor placement / selection work while actively typing
				var now := Time.get_ticks_msec()
				if (now - _last_click_ms) < 280:
					_last_click_ms = 0
					var changed_rst := absf(value - default_value) > 1e-6
					value = default_value
					set_value_no_signal(value)
					if changed_rst:
						value_changed.emit(value)
						value_committed.emit(value)
					accept_event()
					return
				_last_click_ms = now
				_dragging = true
				_moved = false
				_start_x = mb.global_position.x
				_start_val = value
				accept_event()
			elif _dragging:
				_dragging = false
				if _moved:
					value_committed.emit(value)
					accept_event()
				else:
					_edit.grab_focus()
					_edit.select_all()
					accept_event()

	elif event is InputEventMouseMotion and _dragging:
		var dx: float = event.global_position.x - _start_x
		if absf(dx) >= 3.0:
			_moved = true
			var mult := 0.1 if Input.is_key_pressed(KEY_SHIFT) else (10.0 if Input.is_key_pressed(KEY_ALT) else 1.0)
			var next_v := clampf(_start_val + dx * step * mult, min_value, max_value)
			if absf(next_v - value) > 1e-6:
				value = next_v
				var fmt := "%." + str(decimals) + "f"
				_edit.text = (fmt % value) + suffix
				value_changed.emit(value)
			accept_event()

func _on_text_submitted(txt: String) -> void:
	_commit_text(txt)
	_edit.release_focus()

func _commit_text(txt: String) -> void:
	var cleaned := txt.replace(suffix, "").strip_edges()
	if cleaned.is_valid_float():
		var nv := clampf(cleaned.to_float(), min_value, max_value)
		var did_change := absf(nv - _pre_focus_val) > 1e-6 or absf(nv - value) > 1e-6
		value = nv
		if did_change:
			_pre_focus_val = nv
			value_changed.emit(value)
			value_committed.emit(value)
	set_value_no_signal(value)
