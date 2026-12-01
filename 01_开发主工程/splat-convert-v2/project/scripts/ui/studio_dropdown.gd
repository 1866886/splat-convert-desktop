class_name StudioDropdown
extends Control

## Unified Apple/Linear-grade attached dropdown control:
## - Single clean outer pill/control surface (no cramped double-nested borders)
## - Zero default Godot white radio circles on the left
## - Optional `highlight_icon_ring`: wraps a crisp anti-aliased accent circle directly around the active mode indicator glyph
## - Seamless flush-attached dropdown popup: flattens joining corners (zero duplicate top rounded arc) & aligns flush with trigger left/width
## - Auto-flips upward when near the bottom edge of the viewport; supports scrollable long lists (e.g. LUT presets), Dark/Light themes, Esc & outside-click dismiss.

signal item_selected(index: int)

var highlight_icon_ring: bool = false
var pill_radius: int = 10
var control_font_size: int = 12
var row_height: int = 32
var icon_size: int = 15
var max_popup_height: int = 280
var use_pill_surface: bool = false # true for top-bar floating glass pills (e.g. Display Mode)
var is_dark: bool = true

var _items: Array[Dictionary] = [] # [{text, icon, id}]
var _selected: int = -1
var _disabled: bool = false
var _hovered: bool = false
var _popup_open: bool = false
var _opened_upward: bool = false

var _popup_layer: Control = null
var _backdrop: Control = null
var _popup_panel: PanelContainer = null

var _trigger_panel: PanelContainer
var _trigger_hb: HBoxContainer
var _trigger_icon_box: Control
var _trigger_icon_rect: TextureRect
var _trigger_lbl: Label
var _trigger_chev: TextureRect

var selected: int:
	get:
		return _selected
	set(v):
		select(v)

var disabled: bool:
	get:
		return _disabled
	set(v):
		_disabled = v
		if _disabled and _popup_open:
			close_popup()
		mouse_default_cursor_shape = Control.CURSOR_ARROW if _disabled else Control.CURSOR_POINTING_HAND
		_refresh_trigger_visual()

var item_count: int:
	get:
		return _items.size()

class _IconRingBadge extends Control:
	var active: bool = false
	var is_dark_theme: bool = true
	var icon_tex: Texture2D = null
	var icon_px: int = 14
	var _tex_rect: TextureRect

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		custom_minimum_size = Vector2(24, 24)
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_tex_rect = TextureRect.new()
		_tex_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_tex_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_tex_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		_tex_rect.set_anchors_preset(Control.PRESET_CENTER)
		add_child(_tex_rect)

	func setup(tex: Texture2D, px: int, is_active: bool, dark: bool) -> void:
		icon_tex = tex
		icon_px = px
		active = is_active
		is_dark_theme = dark
		_tex_rect.texture = tex
		var half := float(px) * 0.5
		_tex_rect.offset_left = -half
		_tex_rect.offset_top = -half
		_tex_rect.offset_right = half
		_tex_rect.offset_bottom = half
		queue_redraw()

	func _draw() -> void:
		if not active:
			return
		var c := size * 0.5
		var r := minf(size.x, size.y) * 0.5 - 1.8
		var fill_c := Color(0.976, 0.451, 0.086, 0.14) if is_dark_theme else Color(0.976, 0.451, 0.086, 0.12)
		# Delicate anti-aliased luminous ring framing directly around the orange mode glyph
		var ring_c := Color(0.96, 0.97, 0.99, 0.72) if is_dark_theme else Color(0.20, 0.25, 0.35, 0.72)
		draw_circle(c, r, fill_c)
		draw_arc(c, r, 0.0, TAU, 48, ring_c, 1.25, true)


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	focus_mode = Control.FOCUS_NONE

	_trigger_panel = PanelContainer.new()
	_trigger_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	_trigger_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_trigger_panel)

	_trigger_hb = HBoxContainer.new()
	_trigger_hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_trigger_hb.alignment = BoxContainer.ALIGNMENT_CENTER
	_trigger_hb.add_theme_constant_override("separation", 7)
	_trigger_panel.add_child(_trigger_hb)

	_trigger_icon_box = Control.new()
	_trigger_icon_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_trigger_icon_box.custom_minimum_size = Vector2(18, 18)
	_trigger_icon_box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_trigger_icon_box.visible = false
	_trigger_icon_rect = TextureRect.new()
	_trigger_icon_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_trigger_icon_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_trigger_icon_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_trigger_icon_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_trigger_icon_box.add_child(_trigger_icon_rect)
	_trigger_hb.add_child(_trigger_icon_box)

	_trigger_lbl = Label.new()
	_trigger_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_trigger_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_trigger_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_trigger_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_trigger_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_trigger_lbl.clip_text = true
	_trigger_hb.add_child(_trigger_lbl)

	_trigger_chev = TextureRect.new()
	_trigger_chev.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_trigger_chev.custom_minimum_size = Vector2(13, 13)
	_trigger_chev.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_trigger_chev.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_trigger_chev.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_trigger_hb.add_child(_trigger_chev)

func _ready() -> void:
	mouse_entered.connect(func():
		_hovered = true
		_refresh_trigger_visual()
	)
	mouse_exited.connect(func():
		_hovered = false
		_refresh_trigger_visual()
	)
	_detect_theme_polarity()
	_refresh_trigger_visual()

func _exit_tree() -> void:
	close_popup()

func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED:
		_detect_theme_polarity()
		_refresh_trigger_visual()
	elif what == NOTIFICATION_VISIBILITY_CHANGED:
		if not is_visible_in_tree() and _popup_open:
			close_popup()

func set_popup_layer(layer: Control) -> void:
	_popup_layer = layer

func set_dark_theme(dark: bool) -> void:
	is_dark = dark
	_refresh_trigger_visual()
	if _popup_open:
		_rebuild_popup_contents()

func clear() -> void:
	_items.clear()
	_selected = -1
	_refresh_trigger_visual()

func add_item(label: String, id: int = -1) -> void:
	var eff_id := id if id >= 0 else _items.size()
	_items.append({"text": label, "icon": null, "id": eff_id})
	if _selected < 0:
		_selected = 0
	_refresh_trigger_visual()

func add_icon_item(icon: Texture2D, label: String, id: int = -1) -> void:
	var eff_id := id if id >= 0 else _items.size()
	_items.append({"text": label, "icon": icon, "id": eff_id})
	if _selected < 0:
		_selected = 0
	_refresh_trigger_visual()

func select(idx: int) -> void:
	if _items.is_empty():
		_selected = -1
	else:
		_selected = clampi(idx, 0, _items.size() - 1)
	_refresh_trigger_visual()

func get_item_text(idx: int) -> String:
	if idx >= 0 and idx < _items.size():
		return String(_items[idx].get("text", ""))
	return ""

func get_item_id(idx: int) -> int:
	if idx >= 0 and idx < _items.size():
		return int(_items[idx].get("id", idx))
	return -1

func is_popup_open() -> bool:
	return _popup_open

func _detect_theme_polarity() -> void:
	if use_pill_surface:
		# Floating 3D viewport HUD pill clusters always stay in sleek dark frosted glass to match sibling HUD pills
		is_dark = true
		return
	var fc: Color = get_theme_color("font_color", "Label")
	is_dark = fc.get_luminance() > 0.45

func _gui_input(event: InputEvent) -> void:
	if _disabled or _items.is_empty():
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
			accept_event()
			if _popup_open:
				close_popup()
			else:
				open_popup()

func _input(event: InputEvent) -> void:
	if not _popup_open:
		return
	if event is InputEventKey:
		var ke := event as InputEventKey
		if ke.pressed and not ke.echo:
			if ke.keycode == KEY_ESCAPE:
				close_popup()
				get_viewport().set_input_as_handled()
			elif ke.keycode == KEY_DOWN and _items.size() > 0:
				var nxt := (_selected + 1) % _items.size()
				_pick_item(nxt, false)
				get_viewport().set_input_as_handled()
			elif ke.keycode == KEY_UP and _items.size() > 0:
				var prv := (_selected - 1 + _items.size()) % _items.size()
				_pick_item(prv, false)
				get_viewport().set_input_as_handled()
			elif ke.keycode == KEY_ENTER or ke.keycode == KEY_KP_ENTER:
				close_popup()
				get_viewport().set_input_as_handled()

func _resolve_overlay_host() -> Control:
	if _popup_layer != null and is_instance_valid(_popup_layer):
		return _popup_layer
	var cur: Node = get_parent()
	var top_ctrl: Control = null
	while cur != null:
		if cur is Control:
			var c := cur as Control
			var pl := c.get_node_or_null("_popup_layer")
			if pl != null and pl is Control:
				return pl as Control
			top_ctrl = c
		elif cur is CanvasLayer:
			for ch in cur.get_children():
				if ch is Control:
					top_ctrl = ch as Control
			break
		cur = cur.get_parent()
	return top_ctrl

func open_popup() -> void:
	if _disabled or _items.is_empty():
		return
	if _popup_open:
		close_popup()
		return
	var host := _resolve_overlay_host()
	if host == null:
		return

	_detect_theme_polarity()
	_popup_open = true

	var rect := get_global_rect()
	var vp_sz := get_viewport_rect().size
	var content_h := _items.size() * row_height + 14
	var pop_h := mini(content_h, max_popup_height)
	var space_below := vp_sz.y - (rect.position.y + rect.size.y) - 10.0
	var space_above := rect.position.y - 10.0
	_opened_upward = (space_below < float(pop_h)) and (space_above > space_below)

	_backdrop = Control.new()
	_backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	_backdrop.z_index = 220
	_backdrop.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton:
			var mb := ev as InputEventMouseButton
			if mb.pressed:
				close_popup()
	)
	host.add_child(_backdrop)

	_popup_panel = PanelContainer.new()
	_popup_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_popup_panel.z_index = 221
	_backdrop.add_child(_popup_panel)

	_rebuild_popup_contents()

	var pop_w := maxf(rect.size.x, _compute_min_popup_width())
	var px := rect.position.x
	if px + pop_w > vp_sz.x - 8.0:
		px = maxf(8.0, rect.position.x + rect.size.x - pop_w)
	var py := (rect.position.y - float(pop_h) + 1.0) if _opened_upward else (rect.position.y + rect.size.y - 1.0)

	# Localize inside backdrop
	var local_pos := px_to_backdrop(Vector2(px, py))
	_popup_panel.position = local_pos
	_popup_panel.size = Vector2(pop_w, float(pop_h))
	_popup_panel.custom_minimum_size = Vector2(pop_w, 0.0)

	_refresh_trigger_visual()

func px_to_backdrop(global_pt: Vector2) -> Vector2:
	if _backdrop == null or not is_instance_valid(_backdrop):
		return global_pt
	return global_pt - _backdrop.global_position

func close_popup() -> void:
	_popup_open = false
	_opened_upward = false
	if _backdrop != null and is_instance_valid(_backdrop):
		_backdrop.queue_free()
	_backdrop = null
	_popup_panel = null
	_refresh_trigger_visual()

func _compute_min_popup_width() -> float:
	var font := get_theme_default_font()
	var max_w := size.x
	var extra := (46.0 if highlight_icon_ring else 38.0)
	for it in _items:
		var txt := String(it.get("text", ""))
		var tw := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, control_font_size).x if font != null else float(txt.length() * 8)
		max_w = maxf(max_w, tw + extra)
	return ceilf(max_w)

func _make_attached_style(bg: Color, bdr: Color, r_tl: int, r_tr: int, r_bl: int, r_br: int, bw_top: int, bw_bottom: int, pad_l: int, pad_r: int, pad_t: int, pad_b: int, shadow_sz: int = 0) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = bdr
	sb.border_width_left = 1
	sb.border_width_right = 1
	sb.border_width_top = bw_top
	sb.border_width_bottom = bw_bottom
	sb.border_blend = false
	sb.corner_radius_top_left = r_tl
	sb.corner_radius_top_right = r_tr
	sb.corner_radius_bottom_left = r_bl
	sb.corner_radius_bottom_right = r_br
	sb.corner_detail = 16
	sb.anti_aliasing = true
	sb.anti_aliasing_size = 0.45
	sb.content_margin_left = pad_l
	sb.content_margin_right = pad_r
	sb.content_margin_top = pad_t
	sb.content_margin_bottom = pad_b
	if shadow_sz > 0:
		sb.shadow_color = Color(0, 0, 0, 0.34 if is_dark else 0.16)
		sb.shadow_size = shadow_sz
		sb.shadow_offset = Vector2(0, -5 if _opened_upward else 6)
	return sb

func _palette() -> Dictionary:
	if is_dark:
		return {
			"bg_idle": Color(0.102, 0.114, 0.141, 0.90) if use_pill_surface else Color("#161a23"),
			"bg_hover": Color(0.137, 0.157, 0.196, 0.95) if use_pill_surface else Color("#1e2432"),
			"bg_open": Color(0.114, 0.129, 0.165, 0.98),
			"bdr_idle": Color(1.0, 1.0, 1.0, 0.115) if use_pill_surface else Color(1.0, 1.0, 1.0, 0.13),
			"bdr_hover": Color(1.0, 1.0, 1.0, 0.22),
			"bdr_open": Color(1.0, 1.0, 1.0, 0.20),
			"divider": Color(1.0, 1.0, 1.0, 0.08),
			"ink": Color("#eef1f5"),
			"ink_active": Color("#fff7ed"),
			"ink_muted": Color("#98a2b3"),
			"row_hover": Color(1.0, 1.0, 1.0, 0.08),
			"row_active": Color(0.976, 0.451, 0.086, 0.12),
			"row_active_hover": Color(0.976, 0.451, 0.086, 0.18),
		}
	return {
		"bg_idle": Color(0.975, 0.980, 0.992, 0.95) if use_pill_surface else Color("#ffffff"),
		"bg_hover": Color("#edf2f8"),
		"bg_open": Color("#ffffff"),
		"bdr_idle": Color(0.0, 0.0, 0.0, 0.14),
		"bdr_hover": Color(0.0, 0.0, 0.0, 0.24),
		"bdr_open": Color(0.0, 0.0, 0.0, 0.22),
		"divider": Color(0.0, 0.0, 0.0, 0.08),
		"ink": Color("#181d27"),
		"ink_active": Color("#c2410c"),
		"ink_muted": Color("#64748b"),
		"row_hover": Color(0.0, 0.0, 0.0, 0.055),
		"row_active": Color(0.976, 0.451, 0.086, 0.11),
		"row_active_hover": Color(0.976, 0.451, 0.086, 0.16),
	}

func _refresh_trigger_visual() -> void:
	if _trigger_panel == null:
		return
	var pal := _palette()
	var r := pill_radius
	var bg: Color = pal["bg_open"] if _popup_open else (pal["bg_hover"] if (_hovered and not _disabled) else pal["bg_idle"])
	var bdr: Color = pal["bdr_open"] if _popup_open else (pal["bdr_hover"] if (_hovered and not _disabled) else pal["bdr_idle"])
	if _disabled:
		bg.a *= 0.65

	var r_tl := r
	var r_tr := r
	var r_bl := r
	var r_br := r
	var bw_t := 1
	var bw_b := 1
	if _popup_open:
		if _opened_upward:
			r_tl = 0; r_tr = 0; bw_t = 0
		else:
			r_bl = 0; r_br = 0; bw_b = 0

	var pad_l := 12 if use_pill_surface else 10
	var pad_r := 10 if use_pill_surface else 8
	var pad_v := 5 if use_pill_surface else 4
	_trigger_panel.add_theme_stylebox_override("panel", _make_attached_style(bg, bdr, r_tl, r_tr, r_bl, r_br, bw_t, bw_b, pad_l, pad_r, pad_v, pad_v, 6 if (use_pill_surface and not _popup_open) else 0))

	if _selected >= 0 and _selected < _items.size():
		var it: Dictionary = _items[_selected]
		_trigger_lbl.text = String(it.get("text", ""))
		var ico: Texture2D = it.get("icon")
		_trigger_icon_box.visible = (ico != null)
		if ico != null:
			_trigger_icon_rect.texture = ico
			var box_sz := 22 if highlight_icon_ring else (icon_size + 2)
			_trigger_icon_box.custom_minimum_size = Vector2(box_sz, box_sz)
			var inset := maxf(0.0, (float(box_sz) - float(icon_size)) * 0.5)
			_trigger_icon_rect.offset_left = inset
			_trigger_icon_rect.offset_top = inset
			_trigger_icon_rect.offset_right = -inset
			_trigger_icon_rect.offset_bottom = -inset
	else:
		_trigger_lbl.text = ""
		_trigger_icon_box.visible = false

	_trigger_lbl.add_theme_font_size_override("font_size", control_font_size)
	var txt_c: Color = pal["ink_muted"] if _disabled else (pal["ink_active"] if (_popup_open and highlight_icon_ring) else pal["ink"])
	_trigger_lbl.add_theme_color_override("font_color", txt_c)

	var chev_name := "chevron_up" if (_popup_open != _opened_upward) else "chevron_down"
	_trigger_chev.texture = EditorIcons.get_icon(chev_name, 13)
	_trigger_chev.modulate = Color(pal["ink_muted"], 0.45 if _disabled else (0.95 if _popup_open else 0.78))

func _rebuild_popup_contents() -> void:
	if _popup_panel == null or not is_instance_valid(_popup_panel):
		return
	for ch in _popup_panel.get_children():
		ch.queue_free()

	var pal := _palette()
	var r := pill_radius
	var sb: StyleBoxFlat
	if _opened_upward:
		sb = _make_attached_style(pal["bg_open"], pal["bdr_open"], r, r, 0, 0, 1, 0, 5, 5, 5, 5, 14)
	else:
		sb = _make_attached_style(pal["bg_open"], pal["bdr_open"], 0, 0, r, r, 0, 1, 5, 5, 5, 5, 14)
	_popup_panel.add_theme_stylebox_override("panel", sb)

	var outer_vb := VBoxContainer.new()
	outer_vb.add_theme_constant_override("separation", 4)
	_popup_panel.add_child(outer_vb)

	var sep_wrap := MarginContainer.new()
	sep_wrap.add_theme_constant_override("margin_left", 6)
	sep_wrap.add_theme_constant_override("margin_right", 6)
	var sep := ColorRect.new()
	sep.color = pal["divider"]
	sep.custom_minimum_size = Vector2(0, 1)
	sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sep_wrap.add_child(sep)

	if not _opened_upward:
		outer_vb.add_child(sep_wrap)

	var list_host: Control
	var items_vb := VBoxContainer.new()
	items_vb.add_theme_constant_override("separation", 2)
	items_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	if _items.size() * row_height + 14 > max_popup_height:
		var sc := ScrollContainer.new()
		sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
		sc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		sc.add_child(items_vb)
		list_host = sc
	else:
		list_host = items_vb
	outer_vb.add_child(list_host)

	if _opened_upward:
		outer_vb.add_child(sep_wrap)

	for i in _items.size():
		var it: Dictionary = _items[i]
		var is_cur := (i == _selected)
		var row_btn := Button.new()
		row_btn.focus_mode = Control.FOCUS_NONE
		row_btn.flat = false
		row_btn.custom_minimum_size = Vector2(0, row_height)
		row_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND

		var bg_norm: Color = pal["row_active"] if is_cur else Color.TRANSPARENT
		var bg_hov: Color = pal["row_active_hover"] if is_cur else pal["row_hover"]
		row_btn.add_theme_stylebox_override("normal", ThemeManager.make_box(bg_norm, Color.TRANSPARENT, 0, 7, 0, 0))
		row_btn.add_theme_stylebox_override("hover", ThemeManager.make_box(bg_hov, Color.TRANSPARENT, 0, 7, 0, 0))
		row_btn.add_theme_stylebox_override("pressed", ThemeManager.make_box(pal["row_active_hover"], Color.TRANSPARENT, 0, 7, 0, 0))
		row_btn.add_theme_stylebox_override("focus", ThemeManager.make_box(bg_norm, Color.TRANSPARENT, 0, 7, 0, 0))

		var rhb := HBoxContainer.new()
		rhb.set_anchors_preset(Control.PRESET_FULL_RECT)
		rhb.offset_left = 6
		rhb.offset_right = -8
		rhb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rhb.add_theme_constant_override("separation", 6)
		row_btn.add_child(rhb)

		var ico: Texture2D = it.get("icon")
		if ico != null:
			var badge := _IconRingBadge.new()
			badge.setup(ico, icon_size, is_cur and highlight_icon_ring, is_dark)
			rhb.add_child(badge)

		var lbl := Label.new()
		lbl.text = String(it.get("text", ""))
		lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		lbl.add_theme_font_size_override("font_size", control_font_size)
		lbl.add_theme_color_override("font_color", pal["ink_active"] if is_cur else pal["ink"])
		rhb.add_child(lbl)

		if not highlight_icon_ring:
			var chk := TextureRect.new()
			chk.mouse_filter = Control.MOUSE_FILTER_IGNORE
			chk.custom_minimum_size = Vector2(13, 13)
			chk.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			chk.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			chk.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			if is_cur:
				chk.texture = EditorIcons.get_icon("check_sm", 13)
				chk.modulate = ThemeManager.COL_ACCENT
			rhb.add_child(chk)

		var idx_cap: int = i
		row_btn.pressed.connect(func(): _pick_item(idx_cap, true))
		items_vb.add_child(row_btn)

func _pick_item(idx: int, close_after: bool) -> void:
	var changed := (idx != _selected)
	_selected = clampi(idx, 0, _items.size() - 1)
	if close_after:
		close_popup()
	else:
		_refresh_trigger_visual()
		_rebuild_popup_contents()
	if changed:
		item_selected.emit(_selected)
