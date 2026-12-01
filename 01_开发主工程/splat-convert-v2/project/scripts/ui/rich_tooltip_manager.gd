class_name RichTooltipManager
extends PanelContainer

## 100% V1.9 Global Delayed Rich Tooltip System (tooltip.js + 05-overlays-modals-safe.css):
## - Unified hover delay (default 450ms) with smooth 120ms fade-in
## - Apple-dark frosted glass card (#171a20, 1px rgba(249,115,22,0.5) rim, 8px radius, soft shadow)
## - Structured header: bold white Title + orange-tinted <kbd> shortcut badge + multi-line muted body
## - Automatically upgrades ANY Control with `tooltip_text` (or explicit `register_tip`) AND
##   always opens UPWARD above bottom tool context bars (EditorContextBar / ColorWheelPicker)!

const DEFAULT_DELAY_SEC := 0.50

var delay_sec: float = DEFAULT_DELAY_SEC
var enabled: bool = true
var region_enabled: Dictionary = {
	"topbar": true,
	"tool_rail": true,
	"scene_panel": true,
	"transform_panel": true,
	"color_panel": true,
	"context_bar": true,
	"modals": true,
	"workstation": true,
}

func apply_prefs(prefs: EditorPrefs) -> void:
	if prefs == null:
		return
	delay_sec = clampf(prefs.tooltip_delay_sec, 0.15, 2.0)
	for k in region_enabled.keys():
		if prefs.tooltip_regions.has(k):
			region_enabled[k] = bool(prefs.tooltip_regions[k])

func _detect_region(target: Control) -> String:
	var cur: Node = target
	while cur != null:
		if cur is Control and (cur as Control).has_meta("tooltip_region"):
			return String((cur as Control).get_meta("tooltip_region"))
		if cur is EditorToolRail: return "tool_rail"
		if cur is EditorContextBar or cur is ColorWheelPicker: return "context_bar"
		if cur is ColorGradePanel or cur is ToneCurveWidget: return "color_panel"
		if cur is EditorModals: return "modals"
		if cur is EditorMenuBar: return "topbar"
		if cur is DragFloatField:
			var p: Node = cur.get_parent()
			while p != null:
				if p is SceneHistoryPanel: return "transform_panel"
				p = p.get_parent()
		if cur is SceneHistoryPanel: return "scene_panel"
		cur = cur.get_parent()
	return "topbar"

var _popup_layer: Control
var _head_row: HBoxContainer
var _title_lbl: Label
var _key_wrap: Control
var _body_lbl: Label
var _hovered_ctrl: Control = null
var _hover_elapsed: float = 0.0
var _shown_for: Control = null
var _suppress_cache: Dictionary = {} # Control -> original tooltip_text (cleared on leave)

func setup(popup_layer: Control) -> void:
	_popup_layer = popup_layer
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	z_index = 100
	var sb := ThemeManager.make_box(Color(0.086, 0.098, 0.122, 0.97), Color(0.976, 0.451, 0.086, 0.52), 1, 8, 11, 8, 9)
	sb.shadow_color = Color(0, 0, 0, 0.30)
	sb.shadow_offset = Vector2(0, 4)
	add_theme_stylebox_override("panel", sb)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 4)
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(vb)

	_head_row = HBoxContainer.new()
	_head_row.add_theme_constant_override("separation", 8)
	_head_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title_lbl = Label.new()
	_title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_lbl.add_theme_font_size_override("font_size", 12)
	_title_lbl.add_theme_color_override("font_color", Color.WHITE)
	_title_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_head_row.add_child(_title_lbl)

	_key_wrap = HBoxContainer.new()
	_key_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_head_row.add_child(_key_wrap)
	vb.add_child(_head_row)

	_body_lbl = Label.new()
	_body_lbl.custom_minimum_size = Vector2(0, 0)
	_body_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body_lbl.add_theme_font_size_override("font_size", 11)
	_body_lbl.add_theme_color_override("font_color", Color("#cbd5e1"))
	_body_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(_body_lbl)

	_popup_layer.add_child(self)
	set_process(true)
	set_process_input(true)

static func register_tip(ctrl: Control, title: String, body: String = "", key: String = "", placement: String = "") -> void:
	if ctrl == null:
		return
	ctrl.set_meta("rich_tip_title", title)
	ctrl.set_meta("rich_tip_body", body)
	ctrl.set_meta("rich_tip_key", key)
	if not placement.is_empty():
		ctrl.set_meta("rich_tip_placement", placement)
	ctrl.tooltip_text = ""

func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		hide_tooltip()
	elif event is InputEventKey and (event as InputEventKey).pressed:
		hide_tooltip()

func _process(delta: float) -> void:
	if not enabled or _popup_layer == null or not is_inside_tree():
		hide_tooltip()
		return
	# Never pop up tooltips while any mouse button is held (e.g. dragging range sliders or scrubbing values!)
	if Input.get_mouse_button_mask() != 0:
		_hover_elapsed = 0.0
		if visible:
			hide_tooltip()
		return
	var vp := get_viewport()
	if vp == null:
		return
	var raw_ctrl := vp.gui_get_hovered_control()
	var target := _find_tip_target(raw_ctrl)
	if target != _hovered_ctrl:
		_restore_suppressed_native(_hovered_ctrl)
		_hovered_ctrl = target
		_hover_elapsed = 0.0
		if _shown_for != target:
			hide_tooltip()
		if target != null and not target.tooltip_text.is_empty():
			# Suppress Godot's native yellow/plain tooltip while we handle it richly
			_suppress_cache[target] = target.tooltip_text
			target.set_meta("_rich_raw_tip", target.tooltip_text)
			target.tooltip_text = ""
	if _hovered_ctrl != null and _shown_for != _hovered_ctrl:
		_hover_elapsed += delta
		if _hover_elapsed >= delay_sec:
			show_for_control(_hovered_ctrl)

func _restore_suppressed_native(ctrl: Control) -> void:
	if ctrl != null and _suppress_cache.has(ctrl):
		if is_instance_valid(ctrl):
			ctrl.tooltip_text = String(_suppress_cache[ctrl])
		_suppress_cache.erase(ctrl)

func _find_tip_target(node: Control) -> Control:
	var cur: Node = node
	while cur != null:
		if cur is Control:
			var c := cur as Control
			if c.has_meta("rich_tip_title") or c.has_meta("_rich_raw_tip") or not c.tooltip_text.is_empty():
				return c
		cur = cur.get_parent()
	return null

func show_for_control(target: Control) -> void:
	if target == null or not is_instance_valid(target) or _popup_layer == null:
		return
	var reg := _detect_region(target)
	if region_enabled.has(reg) and not bool(region_enabled[reg]):
		return
	var parsed := _extract_tip_data(target)
	var title_s: String = parsed["title"]
	var body_s: String = parsed["body"]
	var key_s: String = parsed["key"]
	if title_s.is_empty() and body_s.is_empty():
		return
	_shown_for = target
	_populate_content(title_s, body_s, key_s)
	_popup_layer.move_child(self, _popup_layer.get_child_count() - 1)
	visible = true
	reset_size()

	var force_top := _should_force_top(target)
	var tr := target.get_global_rect()
	var layer_origin := _popup_layer.global_position
	var r := Rect2(tr.position - layer_origin, tr.size)
	var tsz := get_combined_minimum_size()
	var lsz := _popup_layer.size

	var x := r.position.x + r.size.x * 0.5 - tsz.x * 0.5
	var y: float
	if force_top:
		y = r.position.y - tsz.y - 8.0
		if y < 10.0:
			y = r.end.y + 8.0
	else:
		y = r.end.y + 8.0
		if y + tsz.y > lsz.y - 10.0:
			y = r.position.y - tsz.y - 8.0

	x = clampf(x, 10.0, maxf(10.0, lsz.x - tsz.x - 10.0))
	y = clampf(y, 10.0, maxf(10.0, lsz.y - tsz.y - 10.0))
	position = Vector2(round(x), round(y))
	UiMotion.fade_in(self, 0.12)

func hide_tooltip() -> void:
	_shown_for = null
	visible = false

func _should_force_top(target: Control) -> bool:
	if String(target.get_meta("rich_tip_placement", "")) == "top":
		return true
	var cur: Node = target
	while cur != null:
		if cur is EditorContextBar or cur is ColorWheelPicker:
			return true
		cur = cur.get_parent()
	return false

func _extract_tip_data(target: Control) -> Dictionary:
	if target.has_meta("rich_tip_title"):
		return {
			"title": String(target.get_meta("rich_tip_title", "")),
			"body": String(target.get_meta("rich_tip_body", "")),
			"key": String(target.get_meta("rich_tip_key", "")),
		}
	var raw := String(target.get_meta("_rich_raw_tip", target.tooltip_text)).strip_edges()
	if raw.is_empty():
		return {"title": "", "body": "", "key": ""}
	var lines := raw.split("\n", false)
	var first := lines[0].strip_edges()
	var rest := "\n".join(lines.slice(1)).strip_edges() if lines.size() > 1 else ""
	var key_s := ""
	# Parse trailing shortcut like "框选 (2)" or "隔离显示 (Shift+I)"
	var lpar := first.rfind("(")
	var rpar := first.rfind(")")
	if lpar > 0 and rpar == first.length() - 1 and (rpar - lpar) <= 18:
		var inner := first.substr(lpar + 1, rpar - lpar - 1).strip_edges()
		if not inner.is_empty() and not inner.contains("，") and not inner.contains("。"):
			key_s = inner
			first = first.substr(0, lpar).strip_edges()
	if rest.is_empty() and key_s.is_empty():
		return {"title": "", "body": first, "key": ""}
	return {"title": first, "body": rest, "key": key_s}

func _populate_content(title_s: String, body_s: String, key_s: String) -> void:
	for c in _key_wrap.get_children():
		c.queue_free()
	var has_head := not title_s.is_empty() or not key_s.is_empty()
	_head_row.visible = has_head
	_title_lbl.text = title_s
	_title_lbl.visible = not title_s.is_empty()
	if not key_s.is_empty():
		_key_wrap.add_child(ThemeManager.make_kbd_badge(key_s, true))
	_body_lbl.visible = not body_s.is_empty()
	_body_lbl.text = body_s
	# Short single-line body: disable autowrap so Godot does not collapse width to 1 char!
	# Long / multi-line body: enable smart word wrap capped cleanly at V1.9 ~260px width.
	var needs_wrap := body_s.length() > 24 or body_s.contains("\n")
	if needs_wrap:
		_body_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_body_lbl.custom_minimum_size = Vector2(256.0, 0.0)
	else:
		_body_lbl.autowrap_mode = TextServer.AUTOWRAP_OFF
		_body_lbl.custom_minimum_size = Vector2(0.0, 0.0)
