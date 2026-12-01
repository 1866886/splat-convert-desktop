class_name WorkbenchAtoms
extends RefCounted

## Reusable pure-view atomic controls for Splat Convert Studio v2.0 Main Workbench.
## Every control supports hot-swappable Dark/Light theming, keyboard focus, and zero blur.

# ==============================================================================
# 1. WbBadge — Crisp pill badge (CJK-safe sans by default, mono strictly for numbers/ASCII)
# ==============================================================================
class WbBadge extends PanelContainer:
	var label: Label
	var icon_rect: TextureRect
	var kind: String = "mut"
	var mono: bool = false
	var mini: bool = false
	var _icon_name: String = ""
	var _theme: WorkbenchTheme

	func _init(txt: String = "", p_kind: String = "mut", p_mono: bool = false, p_mini: bool = false, p_icon: String = "") -> void:
		kind = p_kind
		mono = p_mono
		mini = p_mini
		_icon_name = p_icon
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		var hb := HBoxContainer.new()
		hb.add_theme_constant_override("separation", 4)
		hb.alignment = BoxContainer.ALIGNMENT_CENTER
		hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(hb)
		if not _icon_name.is_empty():
			icon_rect = TextureRect.new()
			icon_rect.custom_minimum_size = Vector2(12, 12)
			icon_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			icon_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
			hb.add_child(icon_rect)
		label = Label.new()
		label.text = txt
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hb.add_child(label)

	func set_badge(txt: String, p_kind: String = "", p_mono: int = -1) -> void:
		label.text = txt
		if not p_kind.is_empty():
			kind = p_kind
		if p_mono >= 0:
			mono = (p_mono == 1)
		if _theme != null:
			apply_theme(_theme)

	func apply_theme(th: WorkbenchTheme) -> void:
		_theme = th
		var px := 6 if mini else 8
		var py := 1 if mini else 2
		add_theme_stylebox_override("panel", th.style_badge(kind, px, py))
		var fg := th.badge_text_color(kind)
		label.add_theme_color_override("font_color", fg)
		label.add_theme_font_override("font", WorkbenchTheme.get_mono_font() if mono else WorkbenchTheme.get_sans_font())
		label.add_theme_font_size_override("font_size", 10 if mini else 11)
		if icon_rect != null and not _icon_name.is_empty():
			icon_rect.texture = WorkbenchTheme.get_svg_icon(_icon_name, 12, fg)


# ==============================================================================
# 2. WbDirtyDot — 6px amber dot indicating parameter differs from active preset
# ==============================================================================
class WbDirtyDot extends Control:
	var _theme: WorkbenchTheme
	func _init() -> void:
		custom_minimum_size = Vector2(10, 10)
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		visible = false

	func apply_theme(th: WorkbenchTheme) -> void:
		_theme = th
		queue_redraw()

	func _draw() -> void:
		if _theme == null:
			return
		var ctr := size * 0.5
		draw_circle(ctr, 4.5, _theme.c("warnSoft"))
		draw_circle(ctr, 3.0, _theme.c("warnBright"))


class WbCircleDot extends Control:
	var dot_color: Color = Color("#22C55E"):
		set(v):
			dot_color = v
			queue_redraw()
	var radius: float = 3.5

	func _init(p_size: float = 7.0, p_color: Color = Color("#22C55E")) -> void:
		radius = p_size * 0.5
		dot_color = p_color
		custom_minimum_size = Vector2(p_size, p_size)
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		draw_circle(size * 0.5, radius, dot_color)


# ==============================================================================
# 3. WbToggle — 34x19 pill switch with smooth sliding thumb & Space/Enter support
# ==============================================================================
class WbToggle extends Control:
	signal toggled(on: bool)

	var checked: bool = false
	var disabled: bool = false
	var _knob_t: float = 0.0
	var _hovered: bool = false
	var _theme: WorkbenchTheme
	var _tw: Tween

	func _init(p_checked: bool = false) -> void:
		checked = p_checked
		_knob_t = 1.0 if checked else 0.0
		custom_minimum_size = Vector2(34, 19)
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		focus_mode = Control.FOCUS_ALL
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		mouse_entered.connect(func(): _hovered = true; queue_redraw())
		mouse_exited.connect(func(): _hovered = false; queue_redraw())
		focus_entered.connect(queue_redraw)
		focus_exited.connect(queue_redraw)

	func set_checked_no_signal(v: bool, animate: bool = true) -> void:
		checked = v
		var target := 1.0 if checked else 0.0
		if animate and is_inside_tree():
			if _tw != null and _tw.is_valid():
				_tw.kill()
			_tw = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			_tw.tween_method(func(val: float): _knob_t = val; queue_redraw(), _knob_t, target, 0.14)
		else:
			_knob_t = target
			queue_redraw()

	func set_disabled_state(v: bool) -> void:
		disabled = v
		mouse_default_cursor_shape = Control.CURSOR_FORBIDDEN if disabled else Control.CURSOR_POINTING_HAND
		queue_redraw()

	func apply_theme(th: WorkbenchTheme) -> void:
		_theme = th
		queue_redraw()

	func _gui_input(event: InputEvent) -> void:
		if disabled:
			return
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
			accept_event()
			set_checked_no_signal(not checked, true)
			toggled.emit(checked)
		elif event is InputEventKey and event.pressed and not event.echo:
			if event.keycode == KEY_SPACE or event.keycode == KEY_ENTER:
				accept_event()
				set_checked_no_signal(not checked, true)
				toggled.emit(checked)

	func _draw() -> void:
		if _theme == null:
			return
		var w := size.x
		var h := size.y
		var r := h * 0.5
		var bg: Color
		if disabled:
			bg = _theme.c("borderStrong")
			bg.a = 0.45
		else:
			bg = _theme.c("borderStrong").lerp(_theme.c("accent"), _knob_t)
			if _hovered:
				bg = bg.lightened(0.06)
		var sb := StyleBoxFlat.new()
		sb.bg_color = bg
		sb.set_corner_radius_all(int(ceil(r)))
		sb.anti_aliasing = true
		if has_focus() and not disabled:
			sb.border_color = _theme.c("accentHover")
			sb.set_border_width_all(2)
		draw_style_box(sb, Rect2(Vector2.ZERO, size))
		var pad := 2.5
		var kr := (h - pad * 2.0) * 0.5
		var kx := lerpf(pad + kr, w - pad - kr, _knob_t)
		var kc := Color(1, 1, 1, 0.55 if disabled else 1.0)
		draw_circle(Vector2(kx, h * 0.5), kr, kc)


# ==============================================================================
# 4. WbCheckOrder — 22x22 combined check + 1-based conversion order square
# ==============================================================================
class WbCheckOrder extends Control:
	signal toggled_check()

	var checked: bool = false
	var order_num: int = 0
	var disabled: bool = false
	var _hovered: bool = false
	var _pressed: bool = false
	var _pulse_t: float = 0.0
	var _theme: WorkbenchTheme
	var _pulse_tw: Tween

	func _init() -> void:
		custom_minimum_size = Vector2(22, 22)
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		focus_mode = Control.FOCUS_ALL
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		mouse_entered.connect(func(): _hovered = true; queue_redraw())
		mouse_exited.connect(func(): _hovered = false; _pressed = false; queue_redraw())
		focus_entered.connect(queue_redraw)
		focus_exited.connect(queue_redraw)

	func set_state(p_checked: bool, p_order: int = 0) -> void:
		checked = p_checked
		order_num = p_order
		tooltip_text = ("已加入转换 · 第 %d 个执行（点击移出）" % order_num) if checked else "点击加入转换"
		queue_redraw()

	func pulse() -> void:
		if not is_inside_tree():
			return
		if _pulse_tw != null and _pulse_tw.is_valid():
			_pulse_tw.kill()
		_pulse_tw = create_tween()
		for _i in 2:
			_pulse_tw.tween_method(func(v: float): _pulse_t = v; queue_redraw(), 0.01, 1.0, 0.55).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		_pulse_tw.tween_callback(func(): _pulse_t = 0.0; queue_redraw())

	func apply_theme(th: WorkbenchTheme) -> void:
		_theme = th
		queue_redraw()

	func _gui_input(event: InputEvent) -> void:
		if disabled:
			return
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			accept_event()
			if event.pressed:
				_pressed = true
				queue_redraw()
			else:
				if _pressed:
					_pressed = false
					queue_redraw()
					toggled_check.emit()
		elif event is InputEventKey and event.pressed and not event.echo:
			if event.keycode == KEY_SPACE or event.keycode == KEY_ENTER:
				accept_event()
				toggled_check.emit()

	func _draw() -> void:
		if _theme == null:
			return
		var rect := Rect2(Vector2.ZERO, size)
		if _pressed:
			rect = rect.grow(-1.0)
		if _pulse_t > 0.001:
			var grow_px := _pulse_t * 7.0
			var pr := Rect2(Vector2.ZERO, size).grow(grow_px)
			var psb := StyleBoxFlat.new()
			psb.bg_color = Color(0, 0, 0, 0)
			var pc := _theme.c("accentHover")
			pc.a = (1.0 - _pulse_t) * 0.78
			psb.border_color = pc
			psb.set_border_width_all(2)
			psb.set_corner_radius_all(8)
			draw_style_box(psb, pr)
		var sb := StyleBoxFlat.new()
		sb.set_corner_radius_all(WorkbenchTheme.R_BADGE)
		sb.anti_aliasing = true
		if checked:
			sb.bg_color = _theme.c("accentHover") if _hovered else _theme.c("accent")
			sb.border_color = sb.bg_color
			sb.set_border_width_all(1)
		else:
			sb.bg_color = _theme.c("inputBg")
			sb.border_color = _theme.c("accentHover") if (_hovered or _pulse_t > 0.001 or has_focus()) else _theme.c("borderHover")
			sb.set_border_width_all(2)
		if disabled:
			sb.bg_color.a *= 0.45
			sb.border_color.a *= 0.45
		draw_style_box(sb, rect)
		if checked and order_num > 0:
			var fnt := WorkbenchTheme.get_mono_font()
			var txt := str(order_num)
			var fsz := 12
			var tsz := fnt.get_string_size(txt, HORIZONTAL_ALIGNMENT_CENTER, -1, fsz)
			var pos := Vector2((size.x - tsz.x) * 0.5, (size.y + fnt.get_ascent(fsz) - fnt.get_descent(fsz)) * 0.5)
			draw_string(fnt, pos, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fsz, _theme.c("accentText"))


# ==============================================================================
# 5. WbTriCheck — 16x16 tri-state checkbox (off / part / on) for "加入转换" header
# ==============================================================================
class WbTriCheck extends Control:
	signal clicked()

	var state: String = "off" # "off" | "part" | "on"
	var disabled: bool = false
	var _hovered: bool = false
	var _pulse_t: float = 0.0
	var _theme: WorkbenchTheme
	var _pulse_tw: Tween

	func _init() -> void:
		custom_minimum_size = Vector2(16, 16)
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		focus_mode = Control.FOCUS_ALL
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		mouse_entered.connect(func(): _hovered = true; queue_redraw())
		mouse_exited.connect(func(): _hovered = false; queue_redraw())

	func set_tri_state(st: String) -> void:
		state = st
		queue_redraw()

	func pulse() -> void:
		if not is_inside_tree():
			return
		if _pulse_tw != null and _pulse_tw.is_valid():
			_pulse_tw.kill()
		_pulse_tw = create_tween()
		for _i in 2:
			_pulse_tw.tween_method(func(v: float): _pulse_t = v; queue_redraw(), 0.01, 1.0, 0.55).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		_pulse_tw.tween_callback(func(): _pulse_t = 0.0; queue_redraw())

	func apply_theme(th: WorkbenchTheme) -> void:
		_theme = th
		queue_redraw()

	func _gui_input(event: InputEvent) -> void:
		if disabled:
			return
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
			accept_event()
			clicked.emit()
		elif event is InputEventKey and event.pressed and not event.echo:
			if event.keycode == KEY_SPACE or event.keycode == KEY_ENTER:
				accept_event()
				clicked.emit()

	func _draw() -> void:
		if _theme == null:
			return
		if _pulse_t > 0.001:
			var pr := Rect2(Vector2.ZERO, size).grow(_pulse_t * 6.0)
			var psb := StyleBoxFlat.new()
			psb.bg_color = Color(0, 0, 0, 0)
			var pc := _theme.c("accentHover")
			pc.a = (1.0 - _pulse_t) * 0.78
			psb.border_color = pc
			psb.set_border_width_all(2)
			psb.set_corner_radius_all(6)
			draw_style_box(psb, pr)
		var sb := StyleBoxFlat.new()
		sb.set_corner_radius_all(5)
		sb.anti_aliasing = true
		if state == "on":
			sb.bg_color = _theme.c("accent")
			sb.border_color = _theme.c("accent")
			sb.set_border_width_all(1)
		elif state == "part":
			sb.bg_color = _theme.c("accentSoft")
			sb.border_color = _theme.c("accent")
			sb.set_border_width_all(1)
		else:
			sb.bg_color = _theme.c("inputBg")
			sb.border_color = _theme.c("accentHover") if (_hovered or _pulse_t > 0.001) else _theme.c("borderHover")
			sb.set_border_width_all(2)
		draw_style_box(sb, Rect2(Vector2.ZERO, size))
		if state == "on":
			var tc := _theme.c("accentText")
			draw_polyline(PackedVector2Array([Vector2(3.5, 8.2), Vector2(6.6, 11.4), Vector2(12.6, 4.8)]), tc, 2.0, true)
		elif state == "part":
			var tc := _theme.c("accentBright")
			draw_line(Vector2(4.0, 8.0), Vector2(12.0, 8.0), tc, 2.0, true)


# ==============================================================================
# 6. WbSegmented — Pill segmented control (equal width or auto)
# ==============================================================================
class WbSegmented extends PanelContainer:
	signal selected(id: Variant)

	var full_width: bool = true
	var active_id: Variant = null
	var item_gap: int = 2
	var container_pad_x: int = 3
	var container_pad_y: int = 3
	var container_radius: int = WorkbenchTheme.R_CONTROL
	var _hbox: HBoxContainer
	var _items: Array[Dictionary] = [] # {id, btn, icon, hero, min_w, min_h, font_size, icon_size, pad_x, pad_y}
	var _theme: WorkbenchTheme
	var _disabled: bool = false

	func _init(p_full_width: bool = true) -> void:
		full_width = p_full_width
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		if full_width:
			size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_hbox = HBoxContainer.new()
		_hbox.add_theme_constant_override("separation", item_gap)
		add_child(_hbox)

	func set_items(defs: Array) -> void:
		_hbox.add_theme_constant_override("separation", item_gap)
		for ch in _hbox.get_children():
			ch.queue_free()
		_items.clear()
		for d in defs:
			var btn := Button.new()
			btn.text = String(d.get("label", ""))
			var min_w := int(d.get("min_w", 0))
			var min_h := int(d.get("min_h", 28))
			btn.custom_minimum_size = Vector2(min_w, min_h)
			btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			btn.tooltip_text = String(d.get("tip", ""))
			btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
			if full_width:
				btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			var id_val: Variant = d.get("id")
			var icon_name := String(d.get("icon", ""))
			btn.pressed.connect(func():
				if _disabled:
					return
				selected.emit(id_val)
			)
			_hbox.add_child(btn)
			_items.append({
				"id": id_val,
				"btn": btn,
				"icon": icon_name,
				"hero": bool(d.get("hero", false)),
				"font_size": int(d.get("font_size", 12)),
				"icon_size": int(d.get("icon_size", 15)),
				"pad_x": int(d.get("pad_x", 10)),
				"pad_y": int(d.get("pad_y", 3)),
				"radius": int(d.get("radius", WorkbenchTheme.R_BADGE)),
			})
		if _theme != null:
			apply_theme(_theme)

	func set_active(p_id: Variant) -> void:
		active_id = p_id
		if _theme != null:
			_refresh_styles()

	func set_item_label(p_id: Variant, txt: String) -> void:
		for it in _items:
			if it["id"] == p_id:
				(it["btn"] as Button).text = txt
				break

	func set_disabled_all(v: bool) -> void:
		_disabled = v
		for it in _items:
			(it["btn"] as Button).disabled = v
		if _theme != null:
			_refresh_styles()

	func get_button(p_id: Variant) -> Button:
		for it in _items:
			if it["id"] == p_id:
				return it["btn"] as Button
		return null

	func apply_theme(th: WorkbenchTheme) -> void:
		_theme = th
		_hbox.add_theme_constant_override("separation", item_gap)
		add_theme_stylebox_override("panel", th.make_flat(th.c("subCardBg"), th.c("border"), container_radius, 1, container_pad_x, container_pad_y))
		_refresh_styles()

	func _refresh_styles() -> void:
		if _theme == null:
			return
		for it in _items:
			var btn: Button = it["btn"]
			var is_on: bool = (active_id != null and it["id"] == active_id)
			var is_hero: bool = bool(it.get("hero", false))
			var fsz: int = int(it.get("font_size", 12))
			var icsz: int = int(it.get("icon_size", 15))
			var px: int = int(it.get("pad_x", 10))
			var py: int = int(it.get("pad_y", 3))
			var sb_n: StyleBoxFlat
			var sb_h: StyleBoxFlat
			var sb_p: StyleBoxFlat
			var fg: Color
			var fg_hover: Color
			var ic_col: Color
			var item_rad: int = int(it.get("radius", WorkbenchTheme.R_BADGE))
			if is_on:
				sb_n = _theme.make_flat(_theme.c("accentSoft"), _theme.c("accentBorder"), item_rad, 1, px, py)
				sb_h = _theme.make_flat(_theme.c("accentSoftHover"), _theme.c("accentBorder"), item_rad, 1, px, py)
				sb_p = sb_h
				fg = _theme.c("accentBright")
				fg_hover = fg
				ic_col = fg
			else:
				# Calm inactive tab styling — NEVER glow or mimic active state when not on this page!
				sb_n = _theme.make_flat(Color(0, 0, 0, 0), Color(0, 0, 0, 0), item_rad, 0, px, py)
				sb_h = _theme.make_flat(_theme.c("hoverBg"), _theme.c("borderStrong") if is_hero else Color(0, 0, 0, 0), item_rad, 1 if is_hero else 0, px, py)
				sb_p = _theme.make_flat(_theme.c("pressedBg"), _theme.c("borderStrong") if is_hero else Color(0, 0, 0, 0), item_rad, 1 if is_hero else 0, px, py)
				fg = _theme.c("text2") if is_hero else _theme.c("muted")
				fg_hover = _theme.c("ink")
				ic_col = fg
			btn.add_theme_constant_override("h_separation", 7)
			var sb_f := sb_h.duplicate() as StyleBoxFlat
			sb_f.border_color = _theme.c("accentHover")
			sb_f.set_border_width_all(1)
			btn.add_theme_stylebox_override("normal", sb_n)
			btn.add_theme_stylebox_override("hover", sb_h)
			btn.add_theme_stylebox_override("pressed", sb_p)
			btn.add_theme_stylebox_override("disabled", sb_n)
			btn.add_theme_stylebox_override("focus", sb_f)
			btn.add_theme_color_override("font_color", fg)
			btn.add_theme_color_override("font_hover_color", fg_hover)
			btn.add_theme_color_override("font_pressed_color", fg_hover)
			btn.add_theme_color_override("font_disabled_color", _theme.c("disabledText"))
			btn.add_theme_font_override("font", WorkbenchTheme.get_sans_font())
			btn.add_theme_font_size_override("font_size", fsz)
			var ic: String = String(it["icon"])
			if not ic.is_empty():
				btn.icon = WorkbenchTheme.get_svg_icon(ic, icsz, ic_col if not _disabled else _theme.c("disabledText"))


# ==============================================================================
# 7. WbScrubBox — Horizontal drag-to-scrub numeric box (<3px click-to-type, Shift 0.1x, Alt 10x)
# ==============================================================================
class WbScrubBox extends PanelContainer:
	signal value_changed(new_val: float)

	var min_val: float = 0.0
	var max_val: float = 100.0
	var step_val: float = 1.0
	var decimals: int = 0
	var value: float = 0.0
	var suffix: String = ""
	var disabled: bool = false
	var dim_off: bool = false

	var _le: LineEdit
	var _suf_lbl: Label
	var _theme: WorkbenchTheme
	var _pressing: bool = false
	var _scrubbing: bool = false
	var _start_x: float = 0.0
	var _start_val: float = 0.0
	var _editing: bool = false

	func _init(p_val: float = 0.0, p_min: float = 0.0, p_max: float = 100.0, p_step: float = 1.0, p_dec: int = 0, p_suffix: String = "", p_width: int = 48) -> void:
		value = p_val
		min_val = p_min
		max_val = p_max
		step_val = p_step
		decimals = p_dec
		suffix = p_suffix
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		mouse_default_cursor_shape = Control.CURSOR_HSIZE
		tooltip_text = "按住左右拖动调节，点击键入 (Shift 精调 / Alt 粗调)"

		var hb := HBoxContainer.new()
		hb.add_theme_constant_override("separation", 4)
		hb.mouse_filter = Control.MOUSE_FILTER_PASS
		add_child(hb)

		_le = LineEdit.new()
		_le.custom_minimum_size = Vector2(p_width, 22)
		_le.alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_le.editable = false
		_le.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_le.flat = true
		_le.text_submitted.connect(func(_t: String): _commit_edit())
		_le.focus_exited.connect(func(): if _editing: _commit_edit())
		hb.add_child(_le)

		if not suffix.is_empty():
			_suf_lbl = Label.new()
			_suf_lbl.text = suffix
			_suf_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
			hb.add_child(_suf_lbl)

		_sync_text()

	func set_value_no_signal(v: float) -> void:
		value = clampf(v, min_val, max_val)
		if not _editing:
			_sync_text()

	func set_dim_off(v: bool) -> void:
		dim_off = v
		if _theme != null:
			apply_theme(_theme)

	func set_disabled_state(v: bool) -> void:
		disabled = v
		mouse_default_cursor_shape = Control.CURSOR_FORBIDDEN if disabled else Control.CURSOR_HSIZE
		if _theme != null:
			apply_theme(_theme)

	func _sync_text() -> void:
		if decimals <= 0:
			_le.text = str(int(round(value)))
		else:
			_le.text = ("%.*f" % [decimals, value])

	func _enter_edit() -> void:
		_editing = true
		_le.editable = true
		_le.mouse_filter = Control.MOUSE_FILTER_STOP
		_le.grab_focus()
		_le.select_all()

	func _commit_edit() -> void:
		if not _editing:
			return
		_editing = false
		_le.editable = false
		_le.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var txt := _le.text.strip_edges()
		if txt.is_valid_float():
			var nv := clampf(float(txt), min_val, max_val)
			if decimals <= 0:
				nv = round(nv)
			value = nv
			_sync_text()
			value_changed.emit(value)
		else:
			_sync_text()

	func _gui_input(event: InputEvent) -> void:
		if disabled or _editing:
			return
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				accept_event()
				_pressing = true
				_scrubbing = false
				_start_x = event.global_position.x
				_start_val = value
			else:
				if _pressing:
					accept_event()
					var was_scrub := _scrubbing
					_pressing = false
					_scrubbing = false
					if _theme != null:
						apply_theme(_theme)
					if not was_scrub:
						_enter_edit()
		elif event is InputEventMouseMotion and _pressing:
			var mm := event as InputEventMouseMotion
			var dx: float = mm.global_position.x - _start_x
			if not _scrubbing and absf(dx) < 3.0:
				return
			if not _scrubbing:
				_scrubbing = true
				if _theme != null:
					apply_theme(_theme)
			accept_event()
			var span := (max_val - min_val) / maxf(0.0001, step_val)
			var base_px := 1.5 if span > 300.0 else (4.0 if span > 60.0 else 8.0)
			var mult := 0.1 if mm.shift_pressed else (10.0 if mm.alt_pressed else 1.0)
			var steps: float = round(dx / maxf(0.15, base_px / mult))
			var nv := clampf(_start_val + steps * step_val, min_val, max_val)
			if decimals <= 0:
				nv = round(nv)
			else:
				var p10 := pow(10.0, float(decimals))
				nv = round(nv * p10) / p10
			if not is_equal_approx(nv, value):
				value = nv
				_sync_text()
				value_changed.emit(value)

	func apply_theme(th: WorkbenchTheme) -> void:
		_theme = th
		var bdr := th.c("accent") if _scrubbing else th.c("borderStrong")
		var bg := th.c("accentSoft") if _scrubbing else th.c("inputBg")
		add_theme_stylebox_override("panel", th.make_flat(bg, bdr, WorkbenchTheme.R_BADGE, 1, 7, 2))
		var empty_sb := StyleBoxEmpty.new()
		_le.add_theme_stylebox_override("normal", empty_sb)
		_le.add_theme_stylebox_override("focus", empty_sb)
		_le.add_theme_stylebox_override("read_only", empty_sb)
		var fg := th.c("muted") if (dim_off or disabled) else th.c("accentBright")
		_le.add_theme_color_override("font_color", fg)
		_le.add_theme_color_override("font_uneditable_color", fg)
		_le.add_theme_color_override("caret_color", th.c("accentBright"))
		_le.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
		_le.add_theme_font_size_override("font_size", 12)
		if _suf_lbl != null:
			_suf_lbl.add_theme_color_override("font_color", th.c("muted"))
			_suf_lbl.add_theme_font_override("font", WorkbenchTheme.get_sans_font())
			_suf_lbl.add_theme_font_size_override("font_size", 11)
		modulate.a = 0.45 if (dim_off or disabled) else 1.0


# ==============================================================================
# 8. WbScrubSlider — Sleek custom-drawn range slider + dirty dot + scrub/click-to-edit readout
# ==============================================================================
class _RangeTrack extends Control:
	signal dragged(val: float)
	var min_v: float = 0.0
	var max_v: float = 100.0
	var step_v: float = 1.0
	var cur_v: float = 50.0
	var disabled: bool = false
	var _theme: WorkbenchTheme
	var _dragging: bool = false
	var _hovered: bool = false

	func _init() -> void:
		custom_minimum_size = Vector2(60, 18)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		mouse_entered.connect(func(): _hovered = true; queue_redraw())
		mouse_exited.connect(func(): _hovered = false; queue_redraw())

	func _val_from_x(lx: float) -> float:
		var pad := 8.0
		var usable := maxf(1.0, size.x - pad * 2.0)
		var pct := clampf((lx - pad) / usable, 0.0, 1.0)
		var raw := min_v + pct * (max_v - min_v)
		if step_v > 0.0:
			raw = round((raw - min_v) / step_v) * step_v + min_v
		return clampf(raw, min_v, max_v)

	func _gui_input(event: InputEvent) -> void:
		if disabled:
			return
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			accept_event()
			if event.pressed:
				_dragging = true
				var nv := _val_from_x(event.position.x)
				if not is_equal_approx(nv, cur_v):
					cur_v = nv
					queue_redraw()
					dragged.emit(cur_v)
			else:
				_dragging = false
				queue_redraw()
		elif event is InputEventMouseMotion and _dragging:
			accept_event()
			var nv := _val_from_x(event.position.x)
			if not is_equal_approx(nv, cur_v):
				cur_v = nv
				queue_redraw()
				dragged.emit(cur_v)

	func _draw() -> void:
		if _theme == null:
			return
		var pad := 8.0
		var usable := maxf(1.0, size.x - pad * 2.0)
		var pct := clampf((cur_v - min_v) / maxf(0.0001, max_v - min_v), 0.0, 1.0)
		var cy := size.y * 0.5
		var track_h := 5.0
		var tx0 := pad
		var tx1 := size.x - pad
		var fill_x := tx0 + usable * pct
		var al := 0.38 if disabled else 1.0

		var bg_c := _theme.c("borderStrong")
		bg_c.a *= al
		var sb_bg := StyleBoxFlat.new()
		sb_bg.bg_color = bg_c
		sb_bg.set_corner_radius_all(3)
		draw_style_box(sb_bg, Rect2(tx0, cy - track_h * 0.5, usable, track_h))

		if pct > 0.002:
			var f_c := _theme.c("accentHover")
			f_c.a *= al
			var sb_f := StyleBoxFlat.new()
			sb_f.bg_color = f_c
			sb_f.set_corner_radius_all(3)
			draw_style_box(sb_f, Rect2(tx0, cy - track_h * 0.5, maxf(4.0, fill_x - tx0), track_h))

		var r_thumb := 7.6 if (_hovered or _dragging) and not disabled else 7.0
		var ring_c := _theme.c("accentBorder")
		ring_c.a *= al
		var pan_c := _theme.c("panelBg")
		pan_c.a *= al
		var th_c := _theme.c("accentHover")
		th_c.a *= al
		draw_circle(Vector2(fill_x, cy), r_thumb + 2.0, ring_c)
		draw_circle(Vector2(fill_x, cy), r_thumb, pan_c)
		draw_circle(Vector2(fill_x, cy), r_thumb - 2.0, th_c)


class _ReadoutScrub extends PanelContainer:
	signal scrubbed(new_val: float)
	signal clicked_edit()

	var label: Label
	var min_v: float = 0.0
	var max_v: float = 100.0
	var step_v: float = 1.0
	var cur_v: float = 0.0
	var disabled: bool = false
	var _theme: WorkbenchTheme
	var _pressing: bool = false
	var _scrubbing: bool = false
	var _hovered: bool = false
	var _sx: float = 0.0
	var _sv: float = 0.0

	func _init() -> void:
		mouse_default_cursor_shape = Control.CURSOR_HSIZE
		tooltip_text = "左右拖动微调 · 点击直接输入 (Shift 精调 / Alt 粗调)"
		label = Label.new()
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(label)
		mouse_entered.connect(func(): _hovered = true; _refresh())
		mouse_exited.connect(func(): _hovered = false; _refresh())

	func apply_theme(th: WorkbenchTheme) -> void:
		_theme = th
		_refresh()

	func _refresh() -> void:
		if _theme == null:
			return
		var bg := _theme.c("accentSoft") if _scrubbing else (_theme.c("hoverBg") if _hovered and not disabled else Color(0, 0, 0, 0))
		var bdr := _theme.c("accent") if _scrubbing else (_theme.c("borderStrong") if _hovered and not disabled else Color(0, 0, 0, 0))
		add_theme_stylebox_override("panel", _theme.make_flat(bg, bdr, 5, 1 if bdr.a > 0.01 else 0, 6, 1))
		label.add_theme_color_override("font_color", _theme.c("muted") if disabled else _theme.c("accentBright"))
		label.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
		label.add_theme_font_size_override("font_size", 12)

	func _gui_input(event: InputEvent) -> void:
		if disabled:
			return
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				accept_event()
				_pressing = true
				_scrubbing = false
				_sx = event.global_position.x
				_sv = cur_v
			else:
				if _pressing:
					accept_event()
					var was_s := _scrubbing
					_pressing = false
					_scrubbing = false
					_refresh()
					if not was_s:
						clicked_edit.emit()
		elif event is InputEventMouseMotion and _pressing:
			var mm := event as InputEventMouseMotion
			var dx: float = mm.global_position.x - _sx
			if not _scrubbing and absf(dx) < 3.0:
				return
			if not _scrubbing:
				_scrubbing = true
				_refresh()
			accept_event()
			var span := (max_v - min_v) / maxf(0.0001, step_v)
			var base_px := 1.5 if span > 300.0 else (4.0 if span > 60.0 else 8.0)
			var mult := 0.1 if mm.shift_pressed else (10.0 if mm.alt_pressed else 1.0)
			var nv := clampf(_sv + round(dx / maxf(0.15, base_px / mult)) * step_v, min_v, max_v)
			if not is_equal_approx(nv, cur_v):
				cur_v = nv
				scrubbed.emit(cur_v)


class WbScrubSlider extends VBoxContainer:
	signal value_changed(new_val: float)

	var title_lbl: Label
	var dirty_dot: WbDirtyDot
	var cap_hint_lbl: Label
	var readout: _ReadoutScrub
	var inline_edit: LineEdit
	var track: _RangeTrack
	var formatter: Callable
	var allow_inline_edit: bool = true
	var _theme: WorkbenchTheme

	func _init(p_title: String, p_min: float, p_max: float, p_val: float, p_step: float = 1.0, p_fmt: Callable = Callable()) -> void:
		add_theme_constant_override("separation", 4)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		formatter = p_fmt

		var top := HBoxContainer.new()
		top.add_theme_constant_override("separation", 4)
		add_child(top)

		title_lbl = Label.new()
		title_lbl.text = p_title
		top.add_child(title_lbl)

		dirty_dot = WbDirtyDot.new()
		top.add_child(dirty_dot)

		var sp := Control.new()
		sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sp.mouse_filter = Control.MOUSE_FILTER_IGNORE
		top.add_child(sp)

		cap_hint_lbl = Label.new()
		cap_hint_lbl.visible = false
		top.add_child(cap_hint_lbl)

		readout = _ReadoutScrub.new()
		readout.min_v = p_min
		readout.max_v = p_max
		readout.step_v = p_step
		readout.cur_v = p_val
		readout.scrubbed.connect(func(v: float):
			set_value_no_signal(v)
			value_changed.emit(v)
		)
		readout.clicked_edit.connect(_start_inline_edit)
		top.add_child(readout)

		inline_edit = LineEdit.new()
		inline_edit.visible = false
		inline_edit.custom_minimum_size = Vector2(62, 22)
		inline_edit.alignment = HORIZONTAL_ALIGNMENT_RIGHT
		inline_edit.text_submitted.connect(func(_s: String): _commit_inline_edit())
		inline_edit.focus_exited.connect(_commit_inline_edit)
		top.add_child(inline_edit)

		track = _RangeTrack.new()
		track.min_v = p_min
		track.max_v = p_max
		track.step_v = p_step
		track.cur_v = p_val
		track.dragged.connect(func(v: float):
			set_value_no_signal(v)
			value_changed.emit(v)
		)
		add_child(track)
		_refresh_readout_text()

	func set_range_bounds(p_min: float, p_max: float) -> void:
		track.min_v = p_min
		track.max_v = p_max
		readout.min_v = p_min
		readout.max_v = p_max
		track.cur_v = clampf(track.cur_v, p_min, p_max)
		readout.cur_v = track.cur_v
		track.queue_redraw()
		_refresh_readout_text()

	func set_value_no_signal(v: float) -> void:
		var cv := clampf(v, track.min_v, track.max_v)
		track.cur_v = cv
		readout.cur_v = cv
		track.queue_redraw()
		_refresh_readout_text()

	func get_value() -> float:
		return track.cur_v

	func set_dirty(is_dirty: bool) -> void:
		dirty_dot.visible = is_dirty

	func set_disabled_state(v: bool) -> void:
		track.disabled = v
		readout.disabled = v
		track.mouse_default_cursor_shape = Control.CURSOR_FORBIDDEN if v else Control.CURSOR_POINTING_HAND
		readout.mouse_default_cursor_shape = Control.CURSOR_FORBIDDEN if v else Control.CURSOR_HSIZE
		track.queue_redraw()
		readout._refresh()
		modulate.a = 0.42 if v else 1.0

	func _refresh_readout_text() -> void:
		if formatter.is_valid():
			readout.label.text = String(formatter.call(track.cur_v))
		else:
			readout.label.text = str(int(round(track.cur_v)))

	func _start_inline_edit() -> void:
		if not allow_inline_edit or track.disabled:
			return
		readout.visible = false
		inline_edit.visible = true
		inline_edit.text = str(int(round(track.cur_v)))
		inline_edit.grab_focus()
		inline_edit.select_all()

	func _commit_inline_edit() -> void:
		if not inline_edit.visible:
			return
		var txt := inline_edit.text.strip_edges()
		inline_edit.visible = false
		readout.visible = true
		if txt.is_valid_float():
			var nv := clampf(float(txt), track.min_v, track.max_v)
			if track.step_v >= 1.0:
				nv = round(nv)
			set_value_no_signal(nv)
			value_changed.emit(nv)

	func apply_theme(th: WorkbenchTheme) -> void:
		_theme = th
		title_lbl.add_theme_color_override("font_color", th.c("ink"))
		title_lbl.add_theme_font_override("font", WorkbenchTheme.get_sans_font())
		title_lbl.add_theme_font_size_override("font_size", 12)
		cap_hint_lbl.add_theme_color_override("font_color", th.c("warnBright"))
		cap_hint_lbl.add_theme_font_override("font", WorkbenchTheme.get_sans_font())
		cap_hint_lbl.add_theme_font_size_override("font_size", 11)
		dirty_dot.apply_theme(th)
		readout.apply_theme(th)
		th.apply_line_edit_style(inline_edit, true, true)
		track._theme = th
		track.queue_redraw()


# ==============================================================================
# 9. WbCollapsibleDrawer — Smooth 260ms height-tween drawer with SIZE_SHRINK_BEGIN
# ==============================================================================
class WbCollapsibleDrawer extends PanelContainer:
	signal toggled(open: bool)

	var is_open: bool = false
	var header_btn: Button
	var chevron_rect: TextureRect
	var title_lbl: Label
	var right_slot: HBoxContainer
	var body_clip: PanelContainer
	var body_box: VBoxContainer
	var _body_outer: VBoxContainer
	var _divider: ColorRect
	var _theme: WorkbenchTheme
	var _tw: Tween

	func _init(p_title: String = "") -> void:
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		size_flags_vertical = Control.SIZE_SHRINK_BEGIN # Critical: never squash in ScrollContainer!
		var root := VBoxContainer.new()
		root.add_theme_constant_override("separation", 0)
		add_child(root)

		var hd_wrap := Control.new()
		hd_wrap.custom_minimum_size = Vector2(0, 36)
		hd_wrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		root.add_child(hd_wrap)

		header_btn = Button.new()
		header_btn.set_anchors_preset(Control.PRESET_FULL_RECT)
		header_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		header_btn.pressed.connect(func(): set_open(not is_open, true))
		hd_wrap.add_child(header_btn)

		var hd_row := HBoxContainer.new()
		hd_row.set_anchors_preset(Control.PRESET_FULL_RECT)
		hd_row.offset_left = 11
		hd_row.offset_right = -11
		hd_row.add_theme_constant_override("separation", 6)
		hd_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hd_wrap.add_child(hd_row)

		chevron_rect = TextureRect.new()
		chevron_rect.custom_minimum_size = Vector2(15, 15)
		chevron_rect.pivot_offset = Vector2(7.5, 7.5)
		chevron_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		chevron_rect.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		chevron_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hd_row.add_child(chevron_rect)

		title_lbl = Label.new()
		title_lbl.text = p_title
		title_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		title_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hd_row.add_child(title_lbl)

		var sp := Control.new()
		sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sp.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hd_row.add_child(sp)

		right_slot = HBoxContainer.new()
		right_slot.add_theme_constant_override("separation", 6)
		right_slot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		right_slot.mouse_filter = Control.MOUSE_FILTER_PASS
		hd_row.add_child(right_slot)

		body_clip = PanelContainer.new()
		body_clip.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
		body_clip.clip_contents = true
		body_clip.custom_minimum_size = Vector2(0, 0)
		body_clip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		body_clip.visible = false
		root.add_child(body_clip)

		_body_outer = VBoxContainer.new()
		_body_outer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_body_outer.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		_body_outer.add_theme_constant_override("separation", 0)
		body_clip.add_child(_body_outer)

		_divider = ColorRect.new()
		_divider.custom_minimum_size = Vector2(0, 1)
		_body_outer.add_child(_divider)

		var margin := MarginContainer.new()
		margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		margin.add_theme_constant_override("margin_left", 11)
		margin.add_theme_constant_override("margin_right", 11)
		margin.add_theme_constant_override("margin_top", 10)
		margin.add_theme_constant_override("margin_bottom", 11)
		_body_outer.add_child(margin)

		body_box = VBoxContainer.new()
		body_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		body_box.add_theme_constant_override("separation", 9)
		margin.add_child(body_box)

	func set_open(open: bool, animate: bool = true) -> void:
		if is_open == open and (not animate or body_clip.visible == open):
			return
		is_open = open
		toggled.emit(is_open)
		if not animate or not is_inside_tree():
			if _tw != null and _tw.is_valid():
				_tw.kill()
			body_clip.visible = is_open
			chevron_rect.rotation_degrees = 90.0 if is_open else 0.0
			body_clip.custom_minimum_size.y = 0.0
			body_clip.modulate.a = 1.0 if is_open else 0.0
			return

		if _tw != null and _tw.is_valid():
			_tw.kill()
		body_clip.visible = true
		var cur_h := body_clip.size.y if body_clip.size.y > 0.5 else body_clip.custom_minimum_size.y
		var target_h := _body_outer.get_combined_minimum_size().y + 2.0 if is_open else 0.0
		_tw = create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_tw.tween_property(body_clip, "custom_minimum_size:y", target_h, 0.26).from(cur_h)
		_tw.tween_property(body_clip, "modulate:a", 1.0 if is_open else 0.0, 0.20)
		_tw.tween_property(chevron_rect, "rotation_degrees", 90.0 if is_open else 0.0, 0.24)
		_tw.chain().tween_callback(func():
			if not is_open:
				body_clip.visible = false
				body_clip.custom_minimum_size.y = 0.0
			else:
				body_clip.custom_minimum_size.y = 0.0 # Let Container auto-size cleanly to wrapped children!
				_scroll_parent_to_reveal()
		)

	func refresh_open_height() -> void:
		if is_open and body_clip.visible:
			body_clip.custom_minimum_size.y = 0.0

	func _scroll_parent_to_reveal() -> void:
		var p := get_parent()
		while p != null:
			if p is ScrollContainer:
				var sc := p as ScrollContainer
				var need := int(position.y + size.y - sc.size.y + 12.0)
				if need > sc.scroll_vertical:
					var tw := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
					tw.tween_property(sc, "scroll_vertical", need, 0.22)
				return
			p = p.get_parent()

	func apply_theme(th: WorkbenchTheme) -> void:
		_theme = th
		add_theme_stylebox_override("panel", th.style_drawer_box())
		var sb_n := th.make_flat(Color(0, 0, 0, 0), Color(0, 0, 0, 0), WorkbenchTheme.R_DRAWER, 0)
		var sb_h := th.make_flat(th.c("hoverBg"), Color(0, 0, 0, 0), WorkbenchTheme.R_DRAWER, 0)
		header_btn.add_theme_stylebox_override("normal", sb_n)
		header_btn.add_theme_stylebox_override("hover", sb_h)
		header_btn.add_theme_stylebox_override("pressed", sb_h)
		header_btn.add_theme_stylebox_override("focus", sb_h)
		title_lbl.add_theme_color_override("font_color", th.c("ink"))
		title_lbl.add_theme_font_override("font", WorkbenchTheme.get_sans_font())
		title_lbl.add_theme_font_size_override("font_size", 12)
		chevron_rect.texture = WorkbenchTheme.get_svg_icon("chevron-right", 15, th.c("ink"))
		_divider.color = th.c("divider")


# ==============================================================================
# 10. WbProgressBar — Crisp gradient progress bar (for Footer, SafeCancel, Mini Job)
# ==============================================================================
class WbProgressBar extends Control:
	var progress: float = 0.0 # 0..100
	var bar_height: float = 6.0
	var _theme: WorkbenchTheme

	func _init(p_height: float = 6.0) -> void:
		bar_height = p_height
		custom_minimum_size = Vector2(40, bar_height)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func set_progress(pct: float) -> void:
		progress = clampf(pct, 0.0, 100.0)
		queue_redraw()

	func apply_theme(th: WorkbenchTheme) -> void:
		_theme = th
		queue_redraw()

	func _draw() -> void:
		if _theme == null:
			return
		var rad := int(ceil(bar_height * 0.5))
		var sb_bg := StyleBoxFlat.new()
		sb_bg.bg_color = _theme.c("border")
		sb_bg.set_corner_radius_all(rad)
		draw_style_box(sb_bg, Rect2(Vector2.ZERO, size))
		if progress > 0.1:
			var fw := maxf(bar_height, size.x * (progress / 100.0))
			var sb_f := StyleBoxFlat.new()
			sb_f.bg_color = _theme.c("accent")
			sb_f.set_corner_radius_all(rad)
			draw_style_box(sb_f, Rect2(0, 0, fw, size.y))
			# Bright highlight tip on the right third
			if fw > 16.0:
				var hi_w := fw * 0.35
				var sb_hi := StyleBoxFlat.new()
				var hi_c := _theme.c("accentHover")
				hi_c.a = 0.65
				sb_hi.bg_color = hi_c
				sb_hi.set_corner_radius_all(rad)
				draw_style_box(sb_hi, Rect2(fw - hi_w, 0, hi_w, size.y))
