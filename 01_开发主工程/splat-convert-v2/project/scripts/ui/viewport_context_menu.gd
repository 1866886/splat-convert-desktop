class_name ViewportContextMenu
extends PanelContainer

## 100% V1.9 Smart Viewport Right-Click Floating Menu (ui/context-menu.js + 05-overlays-modals-safe.css):
## - Matches V1.9 visual design 1:1 (clean left-aligned labels, subtle section titles, crisp <kbd> badges):
##   1. Dynamic Accent-Highlighted "切回上次工具" (when last_tool != "") + "↶ 撤回上一步" + "↷ 重做"
##   2. "高频快捷": 切换显示模式 (Tab) / 专业调色面板 (C) / 聚焦居中主体 (Space) / 自动对齐 (+Y 朝上) (A)
##   3. "包裹体与遮挡平面": + 创建包裹盒 / 椭球 / 柱体 / 遮挡平面
##   4. "选区与对象": 隔离 / 隐藏 / 全部显示 / 分割 / 复制 / Danger Red 软删除 (live disabled states)
## - Frosted glass backdrop + smooth UiMotion.pop_down + smart viewport clamping

signal action_triggered(action_id: String, payload: Variant)

var _i18n: I18nManager
var _popup_layer: Control
var _vbox: VBoxContainer

const TOOL_META := {
	"browse":         {"ico": "◎", "key": "1",       "zh": "浏览",       "en": "Browse"},
	"box":            {"ico": "▭", "key": "2",       "zh": "框选",       "en": "Box Select"},
	"lasso":          {"ico": "∿", "key": "3",       "zh": "套索",       "en": "Lasso"},
	"ellipse":        {"ico": "⬭", "key": "4",       "zh": "椭圆",       "en": "Ellipse"},
	"polygon":        {"ico": "⬠", "key": "5",       "zh": "多边形",     "en": "Polygon"},
	"brush":          {"ico": "✎", "key": "6",       "zh": "画笔",       "en": "Brush"},
	"eyedropper":     {"ico": "💧", "key": "Y",       "zh": "吸管选择",   "en": "Eyedropper"},
	"opacity":        {"ico": "◐", "key": "O",       "zh": "透明度选择", "en": "Opacity Filter"},
	"size":           {"ico": "⤢", "key": "K",       "zh": "尺寸选择",   "en": "Size Filter"},
	"semantic":       {"ico": "✦", "key": "M",       "zh": "语义选择",   "en": "Semantic AI"},
	"floater":        {"ico": "◌", "key": "F",       "zh": "悬浮点选择", "en": "Floater Filter"},
	"connected":      {"ico": "◈", "key": "",        "zh": "3D 连通体",  "en": "3D Connected"},
	"inpaint":        {"ico": "❖", "key": "J",       "zh": "平面补洞",   "en": "Plane Inpaint"},
	"vertical_align": {"ico": "┃", "key": "U",       "zh": "垂线摆正",   "en": "Vertical Align"},
	"plane_align":    {"ico": "⊿", "key": "L",       "zh": "平面摆正",   "en": "Plane Align"},
	"scale_cal":      {"ico": "⚖", "key": "Shift+T", "zh": "比例尺校准", "en": "Scale Calib"},
	"measure":        {"ico": "✎", "key": "T",       "zh": "智能测量笔", "en": "Smart Measure"},
}

func setup(popup_layer: Control, i18n_mgr: I18nManager) -> void:
	_popup_layer = popup_layer
	_i18n = i18n_mgr
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(262, 0)
	ThemeManager.style_popup_panel(self, 6, 6)

	_vbox = VBoxContainer.new()
	_vbox.add_theme_constant_override("separation", 2)
	add_child(_vbox)
	_popup_layer.add_child(self)
	set_process_input(true)

func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		var mp := get_viewport().get_mouse_position()
		if not get_global_rect().has_point(mp):
			hide_menu()

func set_i18n(mgr: I18nManager) -> void:
	_i18n = mgr

func _t(key: String, fb: String) -> String:
	return _i18n.t(key, {}, fb) if _i18n != null else fb

func _is_zh() -> bool:
	return _i18n == null or _i18n.current_lang == "zh-CN"

func is_menu_open() -> bool:
	return visible

func hide_menu() -> void:
	visible = false

func show_at(pos: Vector2, state: Dictionary) -> void:
	if _popup_layer == null:
		return
	_rebuild(state)
	_popup_layer.move_child(self, _popup_layer.get_child_count() - 1)
	visible = true
	custom_minimum_size = Vector2(262.0, 0.0)
	size = Vector2(262.0, 0.0)
	reset_size()
	var msz := get_combined_minimum_size()
	msz.x = maxf(262.0, msz.x)
	size = msz
	var layer_sz := _popup_layer.size
	var x := clampf(pos.x, 8.0, maxf(8.0, layer_sz.x - msz.x - 8.0))
	var y := clampf(pos.y, 8.0, maxf(8.0, layer_sz.y - msz.y - 8.0))
	position = Vector2(round(x), round(y))
	UiMotion.pop_down(self, 0.14)

func _rebuild(state: Dictionary) -> void:
	# Detach old children synchronously before queue_free so get_combined_minimum_size()
	# NEVER double-counts old + new rows on the 2nd+ open!
	for c in _vbox.get_children():
		_vbox.remove_child(c)
		c.queue_free()

	var last_tool := String(state.get("last_tool", ""))
	var can_undo := bool(state.get("can_undo", false))
	var can_redo := bool(state.get("can_redo", false))
	var has_sel := bool(state.get("has_selection", false))
	var is_safe := bool(state.get("is_safe_mode", false))

	# 1. Dynamic Accent-Highlighted Last-Used Tool + Undo / Redo (exact V1.9 Image 3!)
	if not last_tool.is_empty():
		var meta: Dictionary = TOOL_META.get(last_tool, {"ico": "◎", "key": "", "zh": last_tool, "en": last_tool})
		var ico_s: String = String(meta.get("ico", ""))
		var t_lbl: String = String(meta["zh"] if _is_zh() else meta["en"])
		var fb_recall := ("↺ 切回上次工具：%s %s" if _is_zh() else "↺ Recall Last Tool: %s %s") % [ico_s, t_lbl]
		var recall_txt := _i18n.t("editor.contextMenu.recallTool", {"ico": ico_s, "label": t_lbl, "tool": t_lbl}, fb_recall) if _i18n != null else fb_recall
		var recall_disabled := is_safe and (last_tool in ShortcutRouter.SAFE_MODE_BLOCKED_TOOLS)
		_add_item(recall_txt, String(meta.get("key", "")), "recall_tool", last_tool, recall_disabled, false, not recall_disabled)

	_add_item("↶ " + _t("editor.contextMenu.undo", "撤回上一步" if _is_zh() else "Undo"), "Ctrl+Z", "undo", null, not can_undo)
	_add_item("↷ " + _t("editor.contextMenu.redo", "重做" if _is_zh() else "Redo"), "Ctrl+Shift+Z", "redo", null, not can_redo)
	_add_sep()

	# 2. High-Frequency Studio Actions (exact V1.9 Image 3 copy!)
	_add_section(_t("editor.contextMenu.secQuick", "高频快捷"))
	_add_item(_t("editor.contextMenu.cycleMode", "切换显示模式 (彩点/泼溅/环绕)"), "Tab", "cycle_mode", null, is_safe)
	_add_item(_t("editor.contextMenu.colorPanel", "专业调色面板"), "C", "toggle_color", null, is_safe)
	_add_item(_t("editor.contextMenu.fitView", "聚焦居中主体"), "Space", "fit_view", null, false)
	_add_item(_t("editor.contextMenu.autoAlign", "自动对齐 (+Y 朝上)"), "A", "auto_align", null, is_safe)
	_add_sep()

	# 3. Bounding Volumes & Infinite Occlusion Plane
	_add_section(_t("editor.contextMenu.secVolumes", "包裹体与遮挡平面"))
	_add_item(_t("editor.contextMenu.volBox", "+ 创建包裹盒（立方体）"), "", "vol_box")
	_add_item(_t("editor.contextMenu.volEllipsoid", "+ 创建包裹椭球"), "", "vol_ellipsoid")
	_add_item(_t("editor.contextMenu.volCylinder", "+ 创建包裹柱体（+Y 轴向）"), "", "vol_cylinder")
	_add_item(_t("editor.contextMenu.volPlane", "+ 创建遮挡平面（无限大）"), "", "vol_plane")
	_add_sep()

	# 4. Selection & Object Actions (live disabled when no selection + crimson danger Delete!)
	_add_section(_t("editor.contextMenu.secSelection", "选区与对象"))
	_add_item(_t("editor.contextMenu.isolate", "隔离显示选中点"), "Shift+I", "isolate", null, not has_sel)
	_add_item(_t("editor.contextMenu.hide", "临时隐藏选中点"), "H", "hide", null, not has_sel)
	_add_item(_t("editor.contextMenu.showAll", "全部显示"), "Alt+H", "show_all", null, false)
	_add_item(_t("editor.contextMenu.split", "分割为独立对象"), "P", "split", null, not has_sel)
	_add_item(_t("editor.contextMenu.dup", "复制为局部副本"), "Shift+D", "dup", null, not has_sel)
	_add_item(_t("editor.contextMenu.delete", "软删除选中点"), "Del", "delete", null, not has_sel, true)

func _add_section(txt: String) -> void:
	var l := Label.new()
	l.text = txt
	l.add_theme_font_size_override("font_size", 10)
	l.add_theme_color_override("font_color", Color(0.580, 0.639, 0.722, 0.72))
	var m := MarginContainer.new()
	m.add_theme_constant_override("margin_left", 10)
	m.add_theme_constant_override("margin_top", 3)
	m.add_theme_constant_override("margin_bottom", 2)
	m.add_child(l)
	_vbox.add_child(m)

func _add_sep() -> void:
	var s := HSeparator.new()
	s.custom_minimum_size = Vector2(0, 7)
	_vbox.add_child(s)

func _add_item(label_s: String, kbd_s: String, act_id: String, payload: Variant = null, is_disabled: bool = false, is_danger: bool = false, is_accent: bool = false) -> void:
	var btn := Button.new()
	btn.custom_minimum_size = Vector2(248, 28)
	btn.focus_mode = Control.FOCUS_NONE
	btn.disabled = is_disabled
	if is_accent:
		btn.add_theme_stylebox_override("normal", ThemeManager.make_box(Color(0.976, 0.451, 0.086, 0.14), Color(0.976, 0.451, 0.086, 0.35), 1, 7, 10, 4))
		btn.add_theme_stylebox_override("hover", ThemeManager.make_box(Color(0.976, 0.451, 0.086, 0.24), Color(0.976, 0.451, 0.086, 0.65), 1, 7, 10, 4))
		btn.add_theme_stylebox_override("pressed", ThemeManager.make_box(Color(0.976, 0.451, 0.086, 0.30), ThemeManager.COL_ACCENT, 1, 7, 10, 4))
	elif is_danger:
		btn.add_theme_stylebox_override("normal", ThemeManager.make_box(Color.TRANSPARENT, Color.TRANSPARENT, 0, 7, 10, 4))
		btn.add_theme_stylebox_override("hover", ThemeManager.make_box(Color(0.937, 0.267, 0.267, 0.16), Color.TRANSPARENT, 0, 7, 10, 4))
		btn.add_theme_stylebox_override("pressed", ThemeManager.make_box(Color(0.937, 0.267, 0.267, 0.24), Color.TRANSPARENT, 0, 7, 10, 4))
		btn.add_theme_stylebox_override("disabled", ThemeManager.make_box(Color.TRANSPARENT, Color.TRANSPARENT, 0, 7, 10, 4))
	else:
		ThemeManager.style_ghost_btn(btn, 7, 10, 4)

	var hb := HBoxContainer.new()
	hb.set_anchors_preset(Control.PRESET_FULL_RECT)
	hb.offset_left = 10; hb.offset_right = -8
	hb.add_theme_constant_override("separation", 8)
	hb.alignment = BoxContainer.ALIGNMENT_CENTER
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(hb)

	var lbl := Label.new()
	lbl.text = label_s
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.clip_text = true
	lbl.add_theme_font_size_override("font_size", 12)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if is_danger:
		lbl.add_theme_color_override("font_color", Color(0.95, 0.46, 0.46, 0.42) if is_disabled else Color("#fca5a5"))
	elif is_disabled:
		lbl.add_theme_color_override("font_color", Color(0.596, 0.635, 0.702, 0.40))
	elif is_accent:
		lbl.add_theme_color_override("font_color", Color("#fed7aa"))
	else:
		lbl.add_theme_color_override("font_color", ThemeManager.COL_INK)
	hb.add_child(lbl)

	if not kbd_s.is_empty():
		var kb := ThemeManager.make_kbd_badge(kbd_s, is_accent)
		if is_disabled:
			kb.modulate.a = 0.44
		hb.add_child(kb)

	btn.pressed.connect(func():
		hide_menu()
		action_triggered.emit(act_id, payload)
	)
	_vbox.add_child(btn)
