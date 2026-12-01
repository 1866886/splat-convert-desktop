class_name EditorToolRail
extends PanelContainer

## V1.9 -> V2.0 Floating Single-Column Left Tool Rail (68px wide, Apple Continuous Curvature)
## - Uniform 42px buttons with crisp 20px pure-white SVG icons + centered muted i18n labels + corner <kbd> keys
## - 4 collapsible right-expanding Flyout Submenus (Filter / Smart / Align / Measure)
##   whose parent button dynamically adopts the active child's icon, label, and shortcut badge!
## - Bottom unified coordinate toggles: Local Space (X) & Bounds Center (Z)

signal tool_selected(tool_id: String)
signal local_space_toggled()
signal bounds_center_toggled()

const PRIMARY_TOOLS := [
	{"id": "browse",  "icon": "browse",  "key": "1", "i18n": "editor.rail.orbit",   "fb": "浏览",   "tip": "editor.tips.orbit"},
	{"id": "lasso",   "icon": "lasso",   "key": "2", "i18n": "editor.rail.lasso",   "fb": "套索",   "tip": "editor.tips.lasso"},
	{"id": "brush",   "icon": "brush",   "key": "3", "i18n": "editor.rail.brush",   "fb": "画笔",   "tip": "editor.tips.brush"},
	{"id": "box",     "icon": "box",     "key": "4", "i18n": "editor.rail.rect",    "fb": "框选",   "tip": "editor.tips.rect"},
	{"id": "polygon", "icon": "polygon", "key": "5", "i18n": "editor.rail.poly",    "fb": "多边形", "tip": "editor.tips.poly"},
	{"id": "ellipse", "icon": "ellipse", "key": "6", "i18n": "editor.rail.ellipse", "fb": "椭圆",   "tip": "editor.tips.ellipse"},
]

const FLYOUT_GROUPS := [
	{
		"group": "filter", "icon": "filter", "i18n": "editor.rail.filter", "fb": "筛选",
		"head_i18n": "editor.rail.filterHead", "head_fb": "智能筛选选区",
		"items": [
			{"id": "eyedropper", "icon": "eyedropper", "key": "Y", "short_i18n": "editor.rail.eyedropper",  "short_fb": "吸管", "full_i18n": "editor.rail.eyedropperFull",  "full_fb": "吸管选择"},
			{"id": "opacity",    "icon": "opacity",    "key": "O", "short_i18n": "editor.rail.opacitySel",  "short_fb": "透明", "full_i18n": "editor.rail.opacitySelFull",  "full_fb": "透明度选择"},
			{"id": "size",       "icon": "size",       "key": "K", "short_i18n": "editor.rail.sizeSel",     "short_fb": "尺寸", "full_i18n": "editor.rail.sizeSelFull",     "full_fb": "尺寸选择"},
			{"id": "semantic",   "icon": "semantic",   "key": "M", "short_i18n": "editor.rail.semanticSel", "short_fb": "语义", "full_i18n": "editor.rail.semanticSelFull", "full_fb": "语义选择"},
			{"id": "floater",    "icon": "floater",    "key": "F", "short_i18n": "editor.rail.floaterSel",  "short_fb": "悬浮", "full_i18n": "editor.rail.floaterSelFull",  "full_fb": "悬浮点选择"},
			{"id": "connected",  "icon": "connected",  "key": "",  "short_i18n": "editor.rail.connectedSel","short_fb": "连通体","full_i18n": "editor.rail.connectedSelFull","full_fb": "3D 连通体"},
		],
	},
	{
		"group": "smart", "icon": "smart", "i18n": "editor.rail.smart", "fb": "智能",
		"head_i18n": "editor.rail.smartHead", "head_fb": "智能修复与清理",
		"items": [
			{"id": "inpaint",   "icon": "inpaint",   "key": "J", "short_i18n": "editor.rail.planeInpaint", "short_fb": "补洞",   "full_i18n": "editor.rail.planeInpaintFull", "full_fb": "平面补洞"},
			{"id": "sky_clean", "icon": "sky_clean", "key": "",  "short_i18n": "editor.rail.skyClean",     "short_fb": "清天空", "full_i18n": "editor.rail.skyCleanFull",     "full_fb": "一键清理天空"},
		],
	},
	{
		"group": "align", "icon": "align", "i18n": "editor.rail.align", "fb": "矫正",
		"head_i18n": "editor.rail.alignHead", "head_fb": "姿态矫正 (+Y)",
		"items": [
			{"id": "auto_align",     "icon": "auto_align",     "key": "A", "short_i18n": "editor.rail.autoAlign",     "short_fb": "自对齐", "full_i18n": "editor.rail.autoAlignFull",     "full_fb": "自动对齐"},
			{"id": "vertical_align", "icon": "vertical_align", "key": "U", "short_i18n": "editor.rail.verticalAlign", "short_fb": "垂线",   "full_i18n": "editor.rail.verticalAlignFull", "full_fb": "垂线摆正"},
			{"id": "plane_align",    "icon": "plane_align",    "key": "L", "short_i18n": "editor.rail.groundAlign",   "short_fb": "平面",   "full_i18n": "editor.rail.groundAlignFull",   "full_fb": "平面摆正"},
			{"id": "opencv_flip",    "icon": "opencv_flip",    "key": "",  "short_i18n": "editor.rail.opencvFlip",    "short_fb": "翻转",   "full_i18n": "editor.rail.opencvFlipFull",    "full_fb": "上下翻转 180°"},
		],
	},
	{
		"group": "measure", "icon": "measure", "i18n": "editor.rail.measure", "fb": "测量",
		"head_i18n": "editor.rail.measureHead", "head_fb": "空间测量",
		"items": [
			{"id": "scale_cal", "icon": "scale_cal", "key": "Shift+T", "short_i18n": "editor.rail.scaleCalib",   "short_fb": "比例尺", "full_i18n": "editor.rail.scaleCalibFull",   "full_fb": "比例尺校准"},
			{"id": "measure",   "icon": "measure",   "key": "T",       "short_i18n": "editor.rail.smartMeasure", "short_fb": "测量笔", "full_i18n": "editor.rail.smartMeasureFull", "full_fb": "智能测量笔"},
		],
	},
]

var _i18n: I18nManager
var _popup_layer: Control
var _open_flyout: String = ""
var _active_tool: String = "browse"
var _browse_explicitly_off: bool = false
var _is_safe_mode: bool = false

# UI refs
var _primary_btns: Dictionary = {} # tool_id -> {btn, ico, lbl, kbd}
var _flyout_triggers: Dictionary = {} # group -> {btn, ico, lbl, kbd, caret}
var _flyout_panels: Dictionary = {} # group -> PanelContainer
var _flyout_item_btns: Dictionary = {} # tool_id -> Button
var _flyout_heads: Dictionary = {} # group -> Label
var _local_btn: Dictionary = {}
var _center_btn: Dictionary = {}
var _dismiss_catcher: Control

func setup(popup_layer: Control, i18n_mgr: I18nManager) -> void:
	_popup_layer = popup_layer
	_i18n = i18n_mgr
	_build_ui()
	sync_active_tool("browse")

func _t(key: String, fb: String) -> String:
	return _i18n.t(key, {}, fb) if _i18n != null else fb

func _build_ui() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(68, 0)
	ThemeManager.style_pill_bar(self, 5, 5)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 2)
	add_child(vb)

	# 1. Primary 1-6 tools
	for td in PRIMARY_TOOLS:
		var cell := _make_rail_button(td["icon"], _t(td["i18n"], td["fb"]), td["key"], false)
		var btn: Button = cell["btn"]
		var tid: String = td["id"]
		btn.pressed.connect(func():
			close_flyouts()
			tool_selected.emit(tid)
		)
		vb.add_child(btn)
		_primary_btns[tid] = cell

	vb.add_child(_make_sep())

	# 2. Four collapsible flyout triggers (Filter / Smart / Align / Measure)
	for fg in FLYOUT_GROUPS:
		var grp: String = fg["group"]
		var cell := _make_rail_button(fg["icon"], _t(fg["i18n"], fg["fb"]), "", true)
		var btn: Button = cell["btn"]
		btn.pressed.connect(func(): toggle_flyout(grp))
		vb.add_child(btn)
		_flyout_triggers[grp] = cell

	vb.add_child(_make_sep())

	# 3. Bottom unified Local Space (X) & Bounds Center (Z) toggles
	_local_btn = _make_rail_button("local_space", _t("editor.rail.localSpace", "局部"), "X", false, true)
	(_local_btn["btn"] as Button).pressed.connect(func(): local_space_toggled.emit())
	vb.add_child(_local_btn["btn"])

	_center_btn = _make_rail_button("bounds_center", _t("editor.rail.boundsCenter", "中心"), "Z", false, true)
	(_center_btn["btn"] as Button).pressed.connect(func(): bounds_center_toggled.emit())
	vb.add_child(_center_btn["btn"])

	# Build floating flyout panels in popup_layer so they never clip!
	# Use lightweight _input hit-testing instead of a full-screen blocker so clicking another
	# left-rail flyout trigger switches flyouts in 1 instant click (matching V1.9!)
	if _popup_layer != null:
		for fg in FLYOUT_GROUPS:
			_build_flyout_panel(fg)
	set_process_input(true)

	refresh_i18n(_i18n)

func _input(event: InputEvent) -> void:
	if _open_flyout.is_empty():
		return
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		var mp := get_viewport().get_mouse_position()
		if get_global_rect().has_point(mp):
			return
		var p: PanelContainer = _flyout_panels.get(_open_flyout, null)
		if p != null and p.visible and p.get_global_rect().has_point(mp):
			return
		close_flyouts()

func _build_flyout_panel(fg: Dictionary) -> void:
	var grp: String = fg["group"]
	var panel := PanelContainer.new()
	panel.visible = false
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.custom_minimum_size = Vector2(210, 0)
	ThemeManager.style_popup_panel(panel, 6, 6)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 2)
	panel.add_child(vb)

	var head := Label.new()
	head.text = _t(fg["head_i18n"], fg["head_fb"])
	head.add_theme_font_size_override("font_size", 10)
	head.add_theme_color_override("font_color", Color(0.58, 0.64, 0.72, 0.85))
	vb.add_child(head)
	_flyout_heads[grp] = head

	var sep := HSeparator.new()
	vb.add_child(sep)

	for it in fg["items"]:
		var tid: String = it["id"]
		var item_btn := Button.new()
		item_btn.toggle_mode = false
		item_btn.focus_mode = Control.FOCUS_NONE
		item_btn.custom_minimum_size = Vector2(198, 32)
		ThemeManager.style_ghost_btn(item_btn, 7, 8, 4)

		var row := HBoxContainer.new()
		row.set_anchors_preset(Control.PRESET_FULL_RECT)
		row.offset_left = 8; row.offset_right = -8
		row.add_theme_constant_override("separation", 8)
		row.alignment = BoxContainer.ALIGNMENT_CENTER
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		item_btn.add_child(row)

		var ico := TextureRect.new()
		ico.texture = EditorIcons.get_icon(it["icon"], 15)
		ico.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
		ico.custom_minimum_size = Vector2(16, 16)
		ico.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(ico)

		var lbl := Label.new()
		lbl.name = "ItemLabel"
		lbl.text = _t(it["full_i18n"], it["full_fb"])
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.add_theme_font_size_override("font_size", 12)
		lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(lbl)

		if not String(it["key"]).is_empty():
			row.add_child(ThemeManager.make_kbd_badge(it["key"]))

		item_btn.pressed.connect(func():
			close_flyouts()
			tool_selected.emit(tid)
		)
		vb.add_child(item_btn)
		_flyout_item_btns[tid] = item_btn

	_popup_layer.add_child(panel)
	_flyout_panels[grp] = panel

func _apply_rail_btn_style(btn: Button, state: String) -> void:
	match state:
		"active":
			var sb_act := ThemeManager.make_box(Color(0.976, 0.451, 0.086, 0.92), Color("#fb923c"), 1, 8, 2, 2)
			var sb_hov := ThemeManager.make_box(Color(0.985, 0.510, 0.145, 0.96), Color("#fdba74"), 1, 8, 2, 2)
			btn.add_theme_stylebox_override("normal", sb_act)
			btn.add_theme_stylebox_override("hover", sb_hov)
			btn.add_theme_stylebox_override("pressed", sb_act)
			btn.add_theme_stylebox_override("focus", sb_act)
		"open":
			var sb_op := ThemeManager.make_box(Color(1, 1, 1, 0.12), Color(1, 1, 1, 0.18), 1, 8, 2, 2)
			var sb_op_h := ThemeManager.make_box(Color(1, 1, 1, 0.15), Color(1, 1, 1, 0.22), 1, 8, 2, 2)
			btn.add_theme_stylebox_override("normal", sb_op)
			btn.add_theme_stylebox_override("hover", sb_op_h)
			btn.add_theme_stylebox_override("pressed", sb_op)
			btn.add_theme_stylebox_override("focus", sb_op)
		"toggle_on":
			var sb_tg := ThemeManager.make_box(ThemeManager.COL_ACCENT_SOFT, ThemeManager.COL_ACCENT_LINE, 1, 8, 2, 2)
			var sb_tg_h := ThemeManager.make_box(Color(0.976, 0.451, 0.086, 0.24), Color("#fb923c"), 1, 8, 2, 2)
			btn.add_theme_stylebox_override("normal", sb_tg)
			btn.add_theme_stylebox_override("hover", sb_tg_h)
			btn.add_theme_stylebox_override("pressed", sb_tg)
			btn.add_theme_stylebox_override("focus", sb_tg)
		_:
			var sb_id := ThemeManager.make_box(Color.TRANSPARENT, Color.TRANSPARENT, 0, 8, 2, 2)
			var sb_ih := ThemeManager.make_box(Color(1, 1, 1, 0.085), Color.TRANSPARENT, 0, 8, 2, 2)
			var sb_ip := ThemeManager.make_box(Color(1, 1, 1, 0.13), Color.TRANSPARENT, 0, 8, 2, 2)
			btn.add_theme_stylebox_override("normal", sb_id)
			btn.add_theme_stylebox_override("hover", sb_ih)
			btn.add_theme_stylebox_override("pressed", sb_ip)
			btn.add_theme_stylebox_override("focus", sb_id)

func _make_rail_button(icon_name: String, label_txt: String, key_txt: String, has_caret: bool, _is_toggle_style: bool = false) -> Dictionary:
	var btn := Button.new()
	btn.custom_minimum_size = Vector2(58, 42)
	btn.toggle_mode = false
	btn.focus_mode = Control.FOCUS_NONE
	btn.mouse_filter = Control.MOUSE_FILTER_STOP
	_apply_rail_btn_style(btn, "idle")

	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_FULL_RECT)
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 1)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(box)

	var ico := TextureRect.new()
	ico.texture = EditorIcons.get_icon(icon_name, 19)
	ico.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	ico.custom_minimum_size = Vector2(20, 20)
	ico.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ico.modulate = Color(0.86, 0.90, 0.95, 0.90)
	box.add_child(ico)

	var lbl := Label.new()
	lbl.text = label_txt
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.add_theme_font_size_override("font_size", 10)
	lbl.add_theme_color_override("font_color", Color(0.65, 0.70, 0.77, 0.78))
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lbl.clip_text = true
	box.add_child(lbl)

	var kbd := Label.new()
	kbd.text = key_txt
	kbd.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	kbd.offset_left = -54
	kbd.offset_right = -3
	kbd.offset_top = 1
	kbd.offset_bottom = 12
	kbd.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	kbd.add_theme_font_size_override("font_size", 7 if key_txt.length() > 2 else 8)
	kbd.add_theme_color_override("font_color", Color(0.62, 0.68, 0.76, 0.52))
	kbd.mouse_filter = Control.MOUSE_FILTER_IGNORE
	kbd.visible = not key_txt.is_empty()
	btn.add_child(kbd)

	var caret: Label = null
	if has_caret:
		caret = Label.new()
		caret.text = "▸"
		caret.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
		caret.offset_left = -12
		caret.offset_right = -3
		caret.offset_top = -13
		caret.offset_bottom = -1
		caret.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		caret.add_theme_font_size_override("font_size", 9)
		caret.add_theme_color_override("font_color", Color(0.76, 0.82, 0.90, 0.78))
		caret.mouse_filter = Control.MOUSE_FILTER_IGNORE
		btn.add_child(caret)

	return {"btn": btn, "box": box, "ico": ico, "lbl": lbl, "kbd": kbd, "caret": caret}

func _make_sep() -> HSeparator:
	var s := HSeparator.new()
	s.custom_minimum_size = Vector2(0, 5)
	return s

func toggle_flyout(group_name: String) -> void:
	if _open_flyout == group_name:
		close_flyouts()
		return
	close_flyouts()
	if not _flyout_panels.has(group_name):
		return
	_open_flyout = group_name
	if _dismiss_catcher != null:
		_dismiss_catcher.visible = true
	var trig_btn: Button = _flyout_triggers[group_name]["btn"]
	var panel: PanelContainer = _flyout_panels[group_name]
	var gp := trig_btn.global_position - _popup_layer.global_position
	panel.position = Vector2(gp.x + trig_btn.size.x + 12.0, maxf(10.0, gp.y - 6.0))
	panel.visible = true
	panel.reset_size()
	UiMotion.flyout_in(panel, 0.16)
	sync_active_tool(_active_tool)

func close_flyouts() -> void:
	var was_open := not _open_flyout.is_empty()
	_open_flyout = ""
	if _dismiss_catcher != null:
		_dismiss_catcher.visible = false
	for p in _flyout_panels.values():
		(p as PanelContainer).visible = false
	if was_open:
		sync_active_tool(_active_tool)

func has_open_flyout() -> bool:
	return not _open_flyout.is_empty()

func set_browse_explicitly_off(off: bool) -> void:
	_browse_explicitly_off = off
	sync_active_tool(_active_tool)

func sync_active_tool(tool_id: String) -> void:
	if tool_id != "browse":
		_browse_explicitly_off = false
	_active_tool = tool_id
	# Spec 一.2 / V1.9 exact dual-highlight: ALL orbit-capable tools keep 浏览 (1) highlighted simultaneously!
	var orbit_compat := tool_id in [
		"eyedropper", "opacity", "size", "semantic", "floater", "connected",
		"inpaint", "sky_clean", "vertical_align", "plane_align", "measure", "scale_cal"
	]
	for tid in _primary_btns.keys():
		var cell: Dictionary = _primary_btns[tid]
		var on: bool = ((tid == tool_id) and not (tid == "browse" and _browse_explicitly_off)) or (tid == "browse" and orbit_compat)
		_apply_rail_btn_style(cell["btn"] as Button, "active" if on else "idle")
		(cell["lbl"] as Label).add_theme_color_override("font_color", Color.WHITE if on else Color(0.65, 0.70, 0.77, 0.78))
		(cell["ico"] as TextureRect).modulate = Color.WHITE if on else Color(0.86, 0.90, 0.95, 0.90)
		(cell["kbd"] as Label).add_theme_color_override("font_color", Color(1, 1, 1, 0.88) if on else Color(0.62, 0.68, 0.76, 0.52))

	for fg in FLYOUT_GROUPS:
		var grp: String = fg["group"]
		var cell: Dictionary = _flyout_triggers[grp]
		var active_item: Dictionary = {}
		for it in fg["items"]:
			var tid: String = it["id"]
			var is_match: bool = (tid == tool_id)
			if _flyout_item_btns.has(tid):
				var ib := _flyout_item_btns[tid] as Button
				if is_match:
					ib.add_theme_stylebox_override("normal", ThemeManager.make_box(ThemeManager.COL_ACCENT_SOFT, ThemeManager.COL_ACCENT_LINE, 1, 7, 8, 4))
					ib.add_theme_stylebox_override("hover", ThemeManager.make_box(Color(0.976, 0.451, 0.086, 0.24), Color("#fb923c"), 1, 7, 8, 4))
				else:
					ThemeManager.style_ghost_btn(ib, 7, 8, 4)
			if is_match:
				active_item = it
		var grp_active := not active_item.is_empty()
		var grp_open := (_open_flyout == grp)
		var btn := cell["btn"] as Button
		var box := cell["box"] as VBoxContainer
		var kbd_lbl := cell["kbd"] as Label
		if grp_active:
			_apply_rail_btn_style(btn, "active")
			(cell["ico"] as TextureRect).texture = EditorIcons.get_icon(active_item["icon"], 19)
			(cell["ico"] as TextureRect).modulate = Color.WHITE
			(cell["lbl"] as Label).text = _t(active_item["short_i18n"], active_item["short_fb"])
			(cell["lbl"] as Label).add_theme_color_override("font_color", Color.WHITE)
			var k_txt: String = String(active_item["key"])
			kbd_lbl.text = k_txt
			kbd_lbl.visible = not k_txt.is_empty()
			kbd_lbl.add_theme_font_size_override("font_size", 7 if k_txt.length() > 2 else 8)
			kbd_lbl.add_theme_color_override("font_color", Color(1, 1, 1, 0.90))
			# Give long keys like Shift+T clean top breathing room so they never touch the icon!
			box.offset_top = 6.0 if k_txt.length() > 2 else 0.0
			if cell["caret"] != null: (cell["caret"] as Label).visible = false
		else:
			_apply_rail_btn_style(btn, "open" if grp_open else "idle")
			(cell["ico"] as TextureRect).texture = EditorIcons.get_icon(fg["icon"], 19)
			(cell["ico"] as TextureRect).modulate = Color.WHITE if grp_open else Color(0.86, 0.90, 0.95, 0.90)
			(cell["lbl"] as Label).text = _t(fg["i18n"], fg["fb"])
			(cell["lbl"] as Label).add_theme_color_override("font_color", Color.WHITE if grp_open else Color(0.65, 0.70, 0.77, 0.78))
			kbd_lbl.visible = false
			box.offset_top = 0.0
			if cell["caret"] != null: (cell["caret"] as Label).visible = true

func sync_space_toggles(local_on: bool, center_on: bool) -> void:
	if _local_btn.has("btn"):
		_apply_rail_btn_style(_local_btn["btn"] as Button, "toggle_on" if local_on else "idle")
		(_local_btn["lbl"] as Label).add_theme_color_override("font_color", Color("#fed7aa") if local_on else Color(0.65, 0.70, 0.77, 0.78))
		(_local_btn["ico"] as TextureRect).modulate = ThemeManager.COL_ACCENT if local_on else Color(0.86, 0.90, 0.95, 0.90)
	if _center_btn.has("btn"):
		_apply_rail_btn_style(_center_btn["btn"] as Button, "toggle_on" if center_on else "idle")
		(_center_btn["lbl"] as Label).add_theme_color_override("font_color", Color("#fed7aa") if center_on else Color(0.65, 0.70, 0.77, 0.78))
		(_center_btn["ico"] as TextureRect).modulate = ThemeManager.COL_ACCENT if center_on else Color(0.86, 0.90, 0.95, 0.90)

func set_safe_mode(enabled: bool) -> void:
	_is_safe_mode = enabled
	for grp in ["filter", "smart", "align", "measure"]:
		if _flyout_triggers.has(grp):
			var btn: Button = _flyout_triggers[grp]["btn"]
			btn.disabled = enabled
			btn.modulate = Color(1, 1, 1, 0.38) if enabled else Color.WHITE
	if enabled:
		close_flyouts()

func refresh_i18n(i18n_mgr: I18nManager) -> void:
	_i18n = i18n_mgr
	for td in PRIMARY_TOOLS:
		var tid: String = td["id"]
		if _primary_btns.has(tid):
			var cell: Dictionary = _primary_btns[tid]
			var lbl_s := _t(td["i18n"], td["fb"])
			(cell["lbl"] as Label).text = lbl_s
			var tip_title := _t(td["tip"] + ".title", lbl_s)
			var tip_body := _t(td["tip"] + ".tip", "")
			(cell["btn"] as Button).tooltip_text = "%s (%s)\n%s" % [tip_title, td["key"], tip_body] if not tip_body.is_empty() else "%s (%s)" % [lbl_s, td["key"]]
	for fg in FLYOUT_GROUPS:
		var grp: String = fg["group"]
		if _flyout_heads.has(grp):
			(_flyout_heads[grp] as Label).text = _t(fg["head_i18n"], fg["head_fb"])
		if _flyout_triggers.has(grp):
			(_flyout_triggers[grp]["btn"] as Button).tooltip_text = _t(fg["head_i18n"], fg["head_fb"])
		for it in fg["items"]:
			var tid: String = it["id"]
			if _flyout_item_btns.has(tid):
				var ib := _flyout_item_btns[tid] as Button
				var full_s := _t(it["full_i18n"], it["full_fb"])
				var lb := ib.find_child("ItemLabel", true, false) as Label
				if lb != null:
					lb.text = full_s
				var k_str := String(it["key"])
				var tip_body := _flyout_item_tip(tid)
				var head_line := ("%s (%s)" % [full_s, k_str]) if not k_str.is_empty() else full_s
				ib.tooltip_text = ("%s\n%s" % [head_line, tip_body]) if not tip_body.is_empty() else head_line
	if _local_btn.has("lbl"):
		(_local_btn["lbl"] as Label).text = _t("editor.rail.localSpace", "局部")
		(_local_btn["btn"] as Button).tooltip_text = _t("editor.tips.localSpace.title", "局部坐标系 (X)") + "\n" + _t("editor.tips.localSpace.tip", "")
	if _center_btn.has("lbl"):
		(_center_btn["lbl"] as Label).text = _t("editor.rail.boundsCenter", "中心")
		(_center_btn["btn"] as Button).tooltip_text = _t("editor.tips.boundsCenter.title", "边界中心 (Z)") + "\n" + _t("editor.tips.boundsCenter.tip", "")
	sync_active_tool(_active_tool)

func _flyout_item_tip(tid: String) -> String:
	var key_map := {
		"eyedropper": ["editor.tips.eyedropper.tip", "点击场景像素按 RGB/HSL 颜色容差批量选中相似颜色点云"],
		"opacity": ["editor.tips.opacitySel.tip", "按不透明度直方图区间筛选半透明雾气、飞边或低透明度噪点"],
		"size": ["editor.tips.sizeSel.tip", "按世界空间尺度或长细比筛选超大片状/细长毛刺高斯球"],
		"semantic": ["editor.tips.semanticSel.tip", "Shift+左键框选目标，本地 SAM 2.1 AI 自动识别 2D/3D 完整物体"],
		"floater": ["editor.tips.floaterSel.tip", "三维体素空间密度检测，一键选中空中的孤立悬浮噪点"],
		"connected": ["editor.tips.connectedSel.tip", "点击任意点云自动沿 3D 空间邻域泛洪选中整个独立连通物体"],
		"inpaint": ["editor.tips.planeInpaint.tip", "Shift+左键圈选破损空洞，自动拟合平面并支持 L0/L1/L2 (LaMa) 智能补洞"],
		"sky_clean": ["editor.tips.skyClean.tip", "航拍 3DGS 一键清理天空：多视角洋葱剥离多层天空与云团、净化中远景冲天尖刺与楼顶白帽，支持暗色背景实时检视与一步撤销"],
		"auto_align": ["editor.tips.autoAlign.tip", "自动分析主轴与水平地平线，一键将倾斜场景摆正为 +Y 朝上"],
		"vertical_align": ["editor.tips.verticalAlign.tip", "依次点击竖直结构下端与上端 2 点，立即平滑对齐至垂直 +Y 轴"],
		"plane_align": ["editor.tips.groundAlign.tip", "在地面或桌面依次点击 3 点，自动摆平并贴合至 Y=0 基准面"],
		"opencv_flip": ["editor.tips.opencvFlip.tip", "将 OpenCV (-Y 朝上) 坐标系点云一键上下翻转 180°"],
		"scale_cal": ["editor.tips.scaleCalib.tip", "点击已知真实长度的两点，非破坏性校准全局物理比例尺 (m/cm/mm)"],
		"measure": ["editor.tips.smartMeasure.tip", "打点即测：2 点测距/坡度，3 点+折线，闭合测面积与 2.5D 堆体体积"],
	}
	if key_map.has(tid):
		var pair: Array = key_map[tid]
		return _t(pair[0], pair[1])
	return ""
