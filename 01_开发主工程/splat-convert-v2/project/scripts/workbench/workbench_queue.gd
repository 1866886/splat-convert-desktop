class_name WorkbenchQueuePane
extends PanelContainer

## LeftPane_Queue — Assets & Multi-Model Projects Queue (Rev 2.2 Pure View).
## Implements:
## - Strict dual-state separation: 22x22 check+order square (conversion inclusion & 1/2/3 order)
##   vs Click / Ctrl+Click / Shift+Click active highlight (3D edit / context menu / Ctrl+G / Delete)
## - Neutral obsidian Multi-Model Project Group Card with single clip_contents=true continuous
##   height-tween slot (H_peek <-> H_body, 280ms/250ms, crossfade + slide, interruptible, zero jump)
## - Custom 320ms long-press drag-and-drop (NO Godot _get_drag_data): 110ms press -> 320ms opaque ghost
##   in top CanvasLayer (1.03x, -0.6deg) + dashed placeholder + 320ms FLIP dodge + 48px edge auto-scroll
##   + 220ms drop settle + restores pre-lift checked state when dropped back at top-level.

signal queue_mutated(label: String, kind: String) # emitted after user queue mutations (for Undo)
signal active_changed(active_ids: Array)
signal checked_changed()
signal add_asset_clicked()
signal new_project_clicked()
signal open_jobs_clicked()
signal enter_3d_requested(ids: Array)
signal inspect_clicked(asset_id: String)
signal row_context_requested(global_pos: Vector2, unit_id: String)
signal retry_unit_clicked(unit_id: String)
signal open_fail_diag_clicked()
signal locate_output_clicked(unit_id: String)
signal toast_requested(msg: String, action_lbl: String, action_cb: Callable)
signal tip_hover_changed(tip_key: String, region: String, anchor: Control)

var assets: Array[Dictionary] = []
var groups: Dictionary = {} # gid -> {id, name, open, sel, aligned, members: Array[String], job}
var order: Array[String] = [] # top-level unit IDs (asset id or group id)
var active_ids: Array[String] = []
var anchor_id: String = ""
var current_filter: String = "all"
var search_query: String = ""
var locked: bool = false

var _theme: WorkbenchTheme
var _title_lbl: Label
var _tally_badge: WorkbenchAtoms.WbBadge
var _search_wrap: PanelContainer
var _search_ic: TextureRect
var _search_le: LineEdit
var _btn_new_proj: Button
var _btn_add: Button

var _filter_bar: HFlowContainer
var _tri_check: WorkbenchAtoms.WbTriCheck
var _conv_all_lbl: Label
var _filter_chips: Dictionary = {}
var _bulk_box: HBoxContainer
var _bulk_lbl: Label
var _btn_clear_checks: Button
var _conv_hint_lbl: Label

var _scroll: ScrollContainer
var _list_vbox: VBoxContainer
var _drop_zone: PanelContainer
var _drop_ic: TextureRect
var _drop_lbl: Label
var _empty_box: PanelContainer
var _empty_ic: TextureRect
var _empty_title: Label
var _empty_sub: Label
var _empty_btn_add: Button
var _empty_btn_jobs: Button
var _empty_steps: Array[Label] = []

# Per-card live node registries (for FLIP, active repaint, pulse, inline job update)
var _row_nodes: Dictionary = {} # key -> Control (card or group wrapper)
var _row_headers: Dictionary = {} # row_id -> Control (clickable row area)
var _check_nodes: Dictionary = {} # unit_id -> WbCheckOrder
var _group_slots: Dictionary = {} # gid -> {wrap, slot, peek_wrap, body_wrap, toggle_lbl, chevron, tw}
var _job_containers: Dictionary = {} # unit_id -> Control

# Long-press custom drag-and-drop state (NO Godot _get_drag_data!)
var _ghost_layer: CanvasLayer
var _lp_active: bool = false
var _lp_id: String = ""
var _lp_row: Control = null
var _lp_start_pos: Vector2 = Vector2.ZERO
var _lp_cur_pos: Vector2 = Vector2.ZERO
var _lp_elapsed: float = 0.0
var _lp_pressed_fx: bool = false

var _dragging_id: String = ""
var _drag_is_group: bool = false
var _drag_ghost: Control = null
var _drag_off: Vector2 = Vector2.ZERO
var _drag_base_x: float = 0.0
var _drag_was_sel: bool = false
var _drag_last_slot_key: String = ""
var _drag_drop_into: String = ""
var _drag_before_snap: String = ""
var _suppress_next_click: bool = false
var _flip_tweens: Array[Tween] = []
var _flip_gen: int = 0
var _layout_y_offset: Dictionary = {} # row_id -> current FLIP visual dy offset

var _g_seq: int = 1
var _locale: Dictionary = {
	"queueTitle": "素材与工程",
	"newProject": "新建多模型工程",
	"addAsset": "添加素材",
	"dropHint": "拖入 PLY / SOG / SPZ / GLB 追加到顶部 · 单击选中 · Ctrl/Shift 多选 · 直接拖动排序或拖入工程 · 右键打组",
	"statusExportConfigured": "已设置导出参数",
}

static func _clear_children(parent: Node) -> void:
	if parent == null:
		return
	for ch in parent.get_children():
		parent.remove_child(ch)
		ch.queue_free()

static func fmt_size(mb: float) -> String:
	if mb >= 1024.0:
		return "%.2f GB" % (mb / 1024.0)
	if mb >= 10.0:
		return "%d MB" % int(round(mb))
	return "%.1f MB" % mb

func _init() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	custom_minimum_size = Vector2(520, 0)
	clip_contents = true

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 0)
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(root)

	# 1. QueueHeader
	var hd_m := MarginContainer.new()
	hd_m.add_theme_constant_override("margin_left", 14)
	hd_m.add_theme_constant_override("margin_right", 14)
	hd_m.add_theme_constant_override("margin_top", 12)
	hd_m.add_theme_constant_override("margin_bottom", 8)
	root.add_child(hd_m)

	var hd := HBoxContainer.new()
	hd.add_theme_constant_override("separation", 8)
	hd_m.add_child(hd)

	_title_lbl = Label.new()
	_title_lbl.text = "素材与工程"
	_title_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hd.add_child(_title_lbl)

	_tally_badge = WorkbenchAtoms.WbBadge.new("共 0 项 · 0 MB", "mut", false)
	hd.add_child(_tally_badge)

	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hd.add_child(sp)

	_search_wrap = PanelContainer.new()
	_search_wrap.custom_minimum_size = Vector2(168, 30)
	_search_wrap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var shb := HBoxContainer.new()
	shb.add_theme_constant_override("separation", 6)
	_search_wrap.add_child(shb)
	_search_ic = TextureRect.new()
	_search_ic.custom_minimum_size = Vector2(14, 14)
	_search_ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_search_ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	shb.add_child(_search_ic)
	_search_le = LineEdit.new()
	_search_le.placeholder_text = "搜索 / 过滤"
	_search_le.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search_le.flat = true
	_search_le.text_changed.connect(func(txt: String):
		search_query = txt.strip_edges().to_lower()
		render_queue(false)
	)
	shb.add_child(_search_le)
	hd.add_child(_search_wrap)

	_btn_new_proj = Button.new()
	_btn_new_proj.text = "新建多模型工程"
	_btn_new_proj.custom_minimum_size = Vector2(0, 30)
	_btn_new_proj.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_btn_new_proj.pressed.connect(func(): if not locked: new_project_clicked.emit())
	hd.add_child(_btn_new_proj)

	_btn_add = Button.new()
	_btn_add.text = "添加素材"
	_btn_add.custom_minimum_size = Vector2(0, 30)
	_btn_add.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_btn_add.pressed.connect(func(): if not locked: add_asset_clicked.emit())
	hd.add_child(_btn_add)

	# 2. Filter & Conversion Check Bar
	var fb_m := MarginContainer.new()
	fb_m.add_theme_constant_override("margin_left", 14)
	fb_m.add_theme_constant_override("margin_right", 14)
	fb_m.add_theme_constant_override("margin_top", 0)
	fb_m.add_theme_constant_override("margin_bottom", 8)
	root.add_child(fb_m)

	_filter_bar = HFlowContainer.new()
	_filter_bar.add_theme_constant_override("h_separation", 6)
	_filter_bar.add_theme_constant_override("v_separation", 5)
	_filter_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fb_m.add_child(_filter_bar)

	# 3. Scrollable Queue List
	_scroll = ScrollContainer.new()
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(_scroll)

	var list_m := MarginContainer.new()
	list_m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list_m.add_theme_constant_override("margin_left", 14)
	list_m.add_theme_constant_override("margin_right", 14)
	list_m.add_theme_constant_override("margin_top", 2)
	list_m.add_theme_constant_override("margin_bottom", 8)
	_scroll.add_child(list_m)

	_list_vbox = VBoxContainer.new()
	_list_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_vbox.add_theme_constant_override("separation", 8)
	list_m.add_child(_list_vbox)

	# 4. Empty State Onboarding Canvas (shown when queue is empty)
	var empty_m := MarginContainer.new()
	empty_m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	empty_m.size_flags_vertical = Control.SIZE_EXPAND_FILL
	empty_m.add_theme_constant_override("margin_left", 14)
	empty_m.add_theme_constant_override("margin_right", 14)
	empty_m.add_theme_constant_override("margin_top", 6)
	empty_m.add_theme_constant_override("margin_bottom", 14)
	empty_m.visible = false
	root.add_child(empty_m)

	_empty_box = PanelContainer.new()
	_empty_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_empty_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_empty_box.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_empty_box.gui_input.connect(func(ev: InputEvent):
		if not locked and ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_LEFT and ev.pressed:
			add_asset_clicked.emit()
	)
	empty_m.add_child(_empty_box)

	var evb := VBoxContainer.new()
	evb.alignment = BoxContainer.ALIGNMENT_CENTER
	evb.add_theme_constant_override("separation", 10)
	_empty_box.add_child(evb)

	_empty_ic = TextureRect.new()
	_empty_ic.custom_minimum_size = Vector2(44, 44)
	_empty_ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_empty_ic.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	evb.add_child(_empty_ic)

	_empty_title = Label.new()
	_empty_title.text = "拖拽 PLY / SOG / SPZ / GLB 文件到此处"
	_empty_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	evb.add_child(_empty_title)

	_empty_sub = Label.new()
	_empty_sub.text = "或点击添加文件 · 支持批量导入、拖放排序与多模型工程"
	_empty_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	evb.add_child(_empty_sub)

	var ebtns := HBoxContainer.new()
	ebtns.alignment = BoxContainer.ALIGNMENT_CENTER
	ebtns.add_theme_constant_override("separation", 8)
	evb.add_child(ebtns)

	_empty_btn_add = Button.new()
	_empty_btn_add.text = "＋ 添加素材"
	_empty_btn_add.custom_minimum_size = Vector2(116, 32)
	_empty_btn_add.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_empty_btn_add.pressed.connect(func(): if not locked: add_asset_clicked.emit())
	ebtns.add_child(_empty_btn_add)

	_empty_btn_jobs = Button.new()
	_empty_btn_jobs.text = "从任务队列恢复"
	_empty_btn_jobs.custom_minimum_size = Vector2(124, 32)
	_empty_btn_jobs.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_empty_btn_jobs.pressed.connect(func(): if not locked: open_jobs_clicked.emit())
	ebtns.add_child(_empty_btn_jobs)

	var steps_row := HBoxContainer.new()
	steps_row.alignment = BoxContainer.ALIGNMENT_CENTER
	steps_row.add_theme_constant_override("separation", 18)
	evb.add_child(steps_row)
	for st_txt in ["① 拖入素材", "② 勾选要转换的场景", "③ 右栏选预设后开始转换"]:
		var sl := Label.new()
		sl.text = st_txt
		steps_row.add_child(sl)
		_empty_steps.append(sl)

	# 5. Persistent Bottom DropZoneBar
	var dz_m := MarginContainer.new()
	dz_m.add_theme_constant_override("margin_left", 14)
	dz_m.add_theme_constant_override("margin_right", 14)
	dz_m.add_theme_constant_override("margin_top", 4)
	dz_m.add_theme_constant_override("margin_bottom", 12)
	root.add_child(dz_m)

	_drop_zone = PanelContainer.new()
	_drop_zone.custom_minimum_size = Vector2(0, 40)
	_drop_zone.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_drop_zone.gui_input.connect(func(ev: InputEvent):
		if not locked and ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_LEFT and ev.pressed:
			add_asset_clicked.emit()
	)
	dz_m.add_child(_drop_zone)

	var dz_hb := HBoxContainer.new()
	dz_hb.alignment = BoxContainer.ALIGNMENT_CENTER
	dz_hb.add_theme_constant_override("separation", 8)
	dz_hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_drop_zone.add_child(dz_hb)

	_drop_ic = TextureRect.new()
	_drop_ic.custom_minimum_size = Vector2(15, 15)
	_drop_ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_drop_ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_drop_ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dz_hb.add_child(_drop_ic)

	_drop_lbl = Label.new()
	_drop_lbl.text = _locale["dropHint"]
	_drop_lbl.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_drop_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dz_hb.add_child(_drop_lbl)

func _ready() -> void:
	_ghost_layer = CanvasLayer.new()
	_ghost_layer.layer = 92
	add_child(_ghost_layer)
	set_process(true)

# ==============================================================================
# Data Model Helpers
# ==============================================================================
func get_asset(id: String) -> Dictionary:
	for a in assets:
		if String(a["id"]) == id:
			return a
	return {}

func get_group(id: String) -> Dictionary:
	return groups.get(id, {})

func get_unit(id: String) -> Dictionary:
	if groups.has(id):
		return groups[id]
	return get_asset(id)

func is_group(u: Dictionary) -> bool:
	return u.has("members")

func unit_assets(u: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if u.is_empty():
		return out
	if is_group(u):
		for mid in u["members"]:
			var a := get_asset(String(mid))
			if not a.is_empty():
				out.append(a)
	else:
		out.append(u)
	return out

func top_units() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for uid in order:
		var u := get_unit(uid)
		if not u.is_empty():
			out.append(u)
	return out

func checked_units() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for u in top_units():
		if bool(u.get("sel", false)):
			out.append(u)
	return out

func unit_stats(u: Dictionary) -> Dictionary:
	var list := unit_assets(u)
	var pts := 0.0
	var mb := 0.0
	var max_sh := 0
	for a in list:
		pts += float(a.get("pts", 0.0))
		mb += float(a.get("mb", 0.0))
		max_sh = maxi(max_sh, int(a.get("sh", 0)))
	return {"pts": pts, "mb": mb, "sh": max_sh, "n": list.size()}

func first_checked_asset() -> Dictionary:
	var cu := checked_units()
	var u: Dictionary = cu[0] if not cu.is_empty() else (top_units()[0] if not top_units().is_empty() else {})
	var list := unit_assets(u)
	return list[0] if not list.is_empty() else {}

func visible_row_ids() -> Array[String]:
	var ids: Array[String] = []
	for u in top_units():
		var uid := String(u["id"])
		ids.append(uid)
		if is_group(u) and bool(u.get("open", false)) and _dragging_id != uid:
			for mid in u["members"]:
				ids.append(String(mid))
	return ids

func snapshot_json() -> String:
	return JSON.stringify({"assets": assets, "groups": groups, "order": order})

func restore_snapshot_json(snap: String) -> void:
	var parsed = JSON.parse_string(snap)
	if not (parsed is Dictionary):
		return
	assets.clear()
	for a in parsed.get("assets", []):
		if a is Dictionary:
			assets.append(a)
	groups = parsed.get("groups", {})
	order.clear()
	for oid in parsed.get("order", []):
		order.append(String(oid))
	var kept_active: Array[String] = []
	for aid in active_ids:
		if not get_unit(aid).is_empty():
			kept_active.append(aid)
	active_ids = kept_active
	render_queue(false)
	checked_changed.emit()

func set_locale(wb_dict: Dictionary) -> void:
	for k in wb_dict.keys():
		_locale[k] = String(wb_dict[k])
	_title_lbl.text = String(_locale.get("queueTitle", "素材与工程"))
	_btn_new_proj.text = String(_locale.get("newProject", "新建多模型工程"))
	_btn_add.text = String(_locale.get("addAsset", "添加素材"))
	_drop_lbl.text = String(_locale.get("dropHint", ""))

func set_locked(v: bool) -> void:
	locked = v
	_btn_new_proj.disabled = locked
	_btn_add.disabled = locked
	_drop_zone.modulate.a = 0.45 if locked else 1.0
	for uid in _check_nodes.keys():
		var chk: WorkbenchAtoms.WbCheckOrder = _check_nodes[uid]
		if is_instance_valid(chk):
			chk.disabled = locked
			chk.queue_redraw()
	if _tri_check != null and is_instance_valid(_tri_check):
		_tri_check.disabled = locked
	render_queue(false)

func get_cleaned_count() -> int:
	var n := 0
	for u in top_units():
		for a in unit_assets(u):
			if bool(a.get("cleaned", false)):
				n += 1
	return n

# ==============================================================================
# Dual-State Selection & Queue Operations
# ==============================================================================
func set_active(ids: Array) -> void:
	active_ids.clear()
	for id in ids:
		var s := String(id)
		if not (s in active_ids):
			active_ids.append(s)
	_repaint_active()
	active_changed.emit(active_ids)

func _repaint_active() -> void:
	if _theme == null:
		return
	for row_id in _row_headers.keys():
		var ctrl: Control = _row_headers[row_id]
		if not is_instance_valid(ctrl):
			continue
		var is_act := (String(row_id) in active_ids)
		var u := get_unit(String(row_id))
		var job_st := String((u.get("job", {}) if u.get("job") is Dictionary else {}).get("st", ""))
		if groups.has(row_id):
			var g: Dictionary = groups[row_id]
			var wrap: PanelContainer = _row_nodes.get(row_id)
			if wrap != null and is_instance_valid(wrap):
				wrap.add_theme_stylebox_override("panel", _theme.style_group_outer(is_act, bool(g.get("open", false)), _drag_drop_into == String(row_id)))
			if ctrl is PanelContainer:
				var hbg := _theme.c("accentSoft") if is_act else Color(0, 0, 0, 0)
				(ctrl as PanelContainer).add_theme_stylebox_override("panel", _theme.make_flat(hbg, Color(0, 0, 0, 0), 0, 0, 11, 9))
		else:
			var is_mem := not String(u.get("groupId", "")).is_empty()
			if ctrl is PanelContainer:
				(ctrl as PanelContainer).add_theme_stylebox_override("panel", _theme.style_asset_card(is_act, job_st, false, is_mem))

func toggle_select_all() -> void:
	if locked:
		return
	var units := top_units()
	var any_off := false
	for u in units:
		if not bool(u.get("sel", false)):
			any_off = true
			break
	for u in units:
		u["sel"] = any_off
	render_queue(false)
	checked_changed.emit()
	queue_mutated.emit("全选转换", "queue")

func clear_checks() -> void:
	if locked:
		return
	for u in top_units():
		u["sel"] = false
	render_queue(false)
	checked_changed.emit()
	queue_mutated.emit("清空勾选", "queue")

func toggle_unit_check(uid: String) -> void:
	if locked:
		return
	var u := get_unit(uid)
	if u.is_empty():
		return
	u["sel"] = not bool(u.get("sel", false))
	render_queue(false)
	checked_changed.emit()
	queue_mutated.emit("勾选转换", "queue")

func check_active(val: bool) -> void:
	if locked:
		return
	for u in top_units():
		if String(u["id"]) in active_ids:
			u["sel"] = val
	render_queue(false)
	checked_changed.emit()
	queue_mutated.emit("勾选转换", "queue")

func pulse_checks() -> void:
	for uid in _check_nodes.keys():
		var chk: WorkbenchAtoms.WbCheckOrder = _check_nodes[uid]
		if is_instance_valid(chk):
			chk.pulse()
	if _tri_check != null and is_instance_valid(_tri_check):
		_tri_check.pulse()
	if _conv_hint_lbl != null and is_instance_valid(_conv_hint_lbl) and _conv_hint_lbl.visible:
		var orig_x := _conv_hint_lbl.position.x
		var tw := create_tween()
		tw.tween_property(_conv_hint_lbl, "position:x", orig_x - 4.0, 0.06)
		tw.tween_property(_conv_hint_lbl, "position:x", orig_x + 4.0, 0.07)
		tw.tween_property(_conv_hint_lbl, "position:x", orig_x - 3.0, 0.07)
		tw.tween_property(_conv_hint_lbl, "position:x", orig_x + 2.0, 0.06)
		tw.tween_property(_conv_hint_lbl, "position:x", orig_x, 0.06)

func detach_asset(aid: String) -> void:
	var a := get_asset(aid)
	if not a.is_empty() and not String(a.get("groupId", "")).is_empty():
		var gid := String(a["groupId"])
		if groups.has(gid):
			var mems: Array = groups[gid]["members"]
			mems.erase(aid)
		a["groupId"] = ""
	else:
		order.erase(aid)

func cleanup_empty_groups() -> int:
	var removed := 0
	for gid in groups.keys().duplicate():
		var g: Dictionary = groups[gid]
		if (g["members"] as Array).is_empty():
			groups.erase(gid)
			order.erase(String(gid))
			removed += 1
	return removed

func make_group(member_ids: Array, p_name: String = "") -> Dictionary:
	var vis := visible_row_ids()
	var valid_ids: Array[String] = []
	for mid in member_ids:
		var s := String(mid)
		if not get_asset(s).is_empty() and not (s in valid_ids):
			valid_ids.append(s)
	valid_ids.sort_custom(func(a: String, b: String) -> bool: return vis.find(a) < vis.find(b))
	_g_seq += 1
	var gid := "g%d_%d" % [Time.get_ticks_msec(), _g_seq]
	var gname := p_name if not p_name.is_empty() else ("多模型工程_%02d" % _g_seq)
	var g := {
		"id": gid,
		"name": gname,
		"open": true,
		"sel": false,
		"aligned": false,
		"members": [],
	}
	groups[gid] = g
	if not valid_ids.is_empty():
		var first_a := get_asset(valid_ids[0])
		var anchor_top := String(first_a.get("groupId", ""))
		if anchor_top.is_empty():
			anchor_top = valid_ids[0]
		var pos := order.find(anchor_top)
		if pos < 0:
			order.append(gid)
		else:
			order.insert(pos, gid)
		for mid in valid_ids:
			detach_asset(mid)
			(g["members"] as Array).append(mid)
			var a := get_asset(mid)
			a["groupId"] = gid
			a["sel"] = false
	else:
		order.append(gid)
	cleanup_empty_groups()
	active_ids = [gid]
	render_queue(true)
	checked_changed.emit()
	return g

func group_active() -> Dictionary:
	if locked:
		return {}
	var ids: Array[String] = []
	for aid in active_ids:
		if not get_asset(aid).is_empty():
			ids.append(aid)
	if ids.size() < 2:
		toast_requested.emit("至少选中 2 个模型才能打组（Ctrl+单击多选）", "", Callable())
		return {}
	var g := make_group(ids)
	queue_mutated.emit("打组", "queue")
	toast_requested.emit("已打组为「%s」· 进入 3D 摆放位姿后合并导出" % String(g["name"]), "", Callable())
	return g

func dissolve_group(gid: String) -> void:
	if locked or not groups.has(gid):
		return
	var g: Dictionary = groups[gid]
	var gname := String(g["name"])
	var mems: Array = (g["members"] as Array).duplicate()
	var pos := order.find(gid)
	order.erase(gid)
	for i in mems.size():
		var mid := String(mems[i])
		var a := get_asset(mid)
		if not a.is_empty():
			a["groupId"] = ""
			a["sel"] = false
		if pos >= 0:
			order.insert(pos + i, mid)
		else:
			order.append(mid)
	groups.erase(gid)
	active_ids.clear()
	for mid in mems:
		active_ids.append(String(mid))
	render_queue(true)
	checked_changed.emit()
	queue_mutated.emit("解散工程", "queue")
	toast_requested.emit("已解散「%s」，%d 个模型回到列表" % [gname, mems.size()], "", Callable())

func ungroup_member(aid: String) -> void:
	if locked:
		return
	var a := get_asset(aid)
	if a.is_empty() or String(a.get("groupId", "")).is_empty():
		return
	var gid := String(a["groupId"])
	detach_asset(aid)
	var pos := order.find(gid)
	if pos >= 0:
		order.insert(pos + 1, aid)
	else:
		order.append(aid)
	active_ids = [aid]
	var removed := cleanup_empty_groups()
	render_queue(true)
	checked_changed.emit()
	queue_mutated.emit("移出工程", "queue")
	if removed > 0:
		toast_requested.emit("工程已无成员，已自动移除", "", Callable())

func move_to_group(aid: String, gid: String) -> void:
	if locked or not groups.has(gid):
		return
	var a := get_asset(aid)
	if a.is_empty():
		return
	detach_asset(aid)
	var g: Dictionary = groups[gid]
	(g["members"] as Array).append(aid)
	a["groupId"] = gid
	a["sel"] = false
	g["open"] = true
	active_ids = [aid]
	cleanup_empty_groups()
	render_queue(true)
	checked_changed.emit()
	queue_mutated.emit("加入工程", "queue")

func remove_units(ids: Array) -> int:
	if locked or ids.is_empty():
		return 0
	var count := 0
	for raw_id in ids:
		var uid := String(raw_id)
		if groups.has(uid):
			var g: Dictionary = groups[uid]
			for mid in (g["members"] as Array).duplicate():
				_erase_asset_by_id(String(mid))
				count += 1
			groups.erase(uid)
			order.erase(uid)
		elif not get_asset(uid).is_empty():
			detach_asset(uid)
			_erase_asset_by_id(uid)
			count += 1
	var kept: Array[String] = []
	for aid in active_ids:
		if not get_unit(aid).is_empty():
			kept.append(aid)
	active_ids = kept
	cleanup_empty_groups()
	render_queue(true)
	checked_changed.emit()
	if count > 0:
		queue_mutated.emit("移除素材", "queue-rm:%d" % count)
	return count

func _erase_asset_by_id(aid: String) -> void:
	for i in range(assets.size() - 1, -1, -1):
		if String(assets[i]["id"]) == aid:
			assets.remove_at(i)
			return

func add_asset_entry(entry: Dictionary, activate: bool = true, prepend: bool = false) -> String:
	var id := String(entry.get("id", "a%d_%d" % [Time.get_ticks_msec(), assets.size() + 1]))
	entry["id"] = id
	if not entry.has("sel"):
		entry["sel"] = false # Per spec: new imports are unchecked by default, auto-activated
	if not entry.has("groupId"):
		entry["groupId"] = ""
	if not entry.has("export_configured"):
		entry["export_configured"] = false
	if prepend:
		assets.insert(0, entry)
		order.insert(0, id)
	else:
		assets.append(entry)
		order.append(id)
	if activate:
		active_ids = [id]
	return id

func scroll_to_top() -> void:
	if _scroll != null and is_instance_valid(_scroll):
		_scroll.scroll_vertical = 0

func get_primary_active_unit() -> Dictionary:
	for aid in active_ids:
		var u := get_unit(aid)
		if u.is_empty():
			continue
		if not is_group(u) and not String(u.get("groupId", "")).is_empty():
			var pg := get_group(String(u["groupId"]))
			if not pg.is_empty():
				return pg
		return u
	return {}

# ==============================================================================
# Single Continuous Height-Tween Slot for ProjectGroupCard (H_peek <-> H_body)
# ==============================================================================
func toggle_group(gid: String, animate: bool = true) -> void:
	if not groups.has(gid):
		return
	var g: Dictionary = groups[gid]
	var to_open := not bool(g.get("open", false))
	g["open"] = to_open
	if not to_open:
		var mems: Array = g["members"]
		var hid := false
		for aid in active_ids:
			if aid in mems:
				hid = true
				break
		if hid:
			var next_act: Array[String] = []
			for aid in active_ids:
				if not (aid in mems):
					next_act.append(aid)
			if next_act.is_empty():
				next_act.append(gid)
			active_ids = next_act
			_repaint_active()

	if not _group_slots.has(gid) or not animate or not is_inside_tree():
		render_queue(false)
		return

	var info: Dictionary = _group_slots[gid]
	var slot: Control = info.get("slot")
	var peek_wrap: Control = info.get("peek_wrap")
	var body_wrap: Control = info.get("body_wrap")
	var toggle_lbl: Label = info.get("toggle_lbl")
	var chevron: TextureRect = info.get("chevron")
	if slot == null or not is_instance_valid(slot) or body_wrap == null:
		render_queue(false)
		return

	if info.has("tw") and info["tw"] != null and (info["tw"] as Tween).is_valid():
		(info["tw"] as Tween).kill()

	var cur_h := slot.size.y if slot.size.y > 0.5 else slot.custom_minimum_size.y
	if toggle_lbl != null:
		toggle_lbl.text = "收起" if to_open else "展开"

	# Measure exact target height cleanly (zero jump/bounce, zero anchor warnings!)
	body_wrap.visible = true
	var h_body := body_wrap.get_combined_minimum_size().y
	var h_peek := 0.0
	if peek_wrap != null:
		peek_wrap.visible = true
		h_peek = peek_wrap.get_combined_minimum_size().y
	var target_h := h_body if to_open else h_peek
	var dur := 0.28 if to_open else 0.25

	var tw := create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	info["tw"] = tw
	tw.tween_property(slot, "custom_minimum_size:y", target_h, dur).from(cur_h)
	if chevron != null:
		tw.tween_property(chevron, "rotation_degrees", 180.0 if to_open else 0.0, dur)
	if to_open:
		if peek_wrap != null:
			tw.tween_property(peek_wrap, "modulate:a", 0.0, 0.12)
			tw.tween_property(peek_wrap, "position:y", -4.0, 0.18)
		body_wrap.position.y = -6.0
		tw.tween_property(body_wrap, "modulate:a", 1.0, 0.22).set_delay(0.045)
		tw.tween_property(body_wrap, "position:y", 0.0, dur)
	else:
		tw.tween_property(body_wrap, "modulate:a", 0.0, 0.14)
		tw.tween_property(body_wrap, "position:y", -6.0, dur)
		if peek_wrap != null:
			peek_wrap.position.y = 4.0
			tw.tween_property(peek_wrap, "modulate:a", 1.0, 0.19).set_delay(0.07)
			tw.tween_property(peek_wrap, "position:y", 0.0, dur)
	tw.chain().tween_callback(func():
		if not is_instance_valid(slot):
			return
		body_wrap.visible = to_open
		body_wrap.position.y = 0.0
		body_wrap.modulate.a = 1.0 if to_open else 0.0
		if peek_wrap != null:
			peek_wrap.visible = not to_open
			peek_wrap.position.y = 0.0
			peek_wrap.modulate.a = 0.0 if to_open else 1.0
		slot.custom_minimum_size.y = target_h
		_repaint_active()
	)

func start_inline_rename_group(gid: String) -> void:
	if locked or not groups.has(gid) or not _group_slots.has(gid):
		return
	var info: Dictionary = _group_slots[gid]
	var name_lbl: Label = info.get("name_lbl")
	var name_edit: LineEdit = info.get("name_edit")
	if name_lbl == null or name_edit == null or not is_instance_valid(name_edit):
		return
	name_lbl.visible = false
	name_edit.visible = true
	name_edit.text = String(groups[gid]["name"])
	name_edit.grab_focus()
	name_edit.select_all()

# ==============================================================================
# Rendering Queue + FLIP Dodge Animation
# ==============================================================================
func _match_filter(a: Dictionary) -> bool:
	if not search_query.is_empty():
		var nm := String(a.get("name", "")).to_lower()
		var fm := String(a.get("fmt", "")).to_lower()
		if not nm.contains(search_query) and not fm.contains(search_query):
			return false
	match current_filter:
		"cleaned": return bool(a.get("cleaned", false))
		"staged": return bool(a.get("staged", false))
		"configured": return bool(a.get("export_configured", false))
		"raw": return not bool(a.get("cleaned", false)) and not bool(a.get("staged", false))
		"warn": return bool(a.get("warn", false))
		_: return true

func _kill_flip_tweens() -> void:
	for tw in _flip_tweens:
		if tw != null and tw.is_valid():
			tw.kill()
	_flip_tweens.clear()
	_layout_y_offset.clear()

func _capture_row_rects() -> Dictionary:
	var m := {}
	for k in _row_nodes.keys():
		var node: Control = _row_nodes[k]
		if is_instance_valid(node) and node.is_visible_in_tree():
			m[k] = node.get_global_rect().position
	return m

func _play_flip(prev_pos: Dictionary) -> void:
	if prev_pos.is_empty() or not is_inside_tree():
		return
	_flip_gen += 1
	var my_gen := _flip_gen
	_run_flip_after_layout(prev_pos, my_gen)

func _run_flip_after_layout(prev_pos: Dictionary, my_gen: int) -> void:
	# Wait 1 frame so VBoxContainer finishes laying out the synchronously-replaced children!
	# (Eliminates stale/unlaid-out coordinates, blank gaps, and overlapping cards!)
	await get_tree().process_frame
	if my_gen != _flip_gen or not is_inside_tree():
		return
	for k in _row_nodes.keys():
		var sk := String(k)
		if sk == _dragging_id or not (sk in order):
			continue
		var node: Control = _row_nodes[k]
		if not is_instance_valid(node) or not node.is_visible_in_tree():
			continue
		if not prev_pos.has(k):
			node.modulate.a = 0.0
			var tw_in := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			tw_in.tween_property(node, "modulate:a", 1.0, 0.20)
			_flip_tweens.append(tw_in)
			continue
		var old_p: Vector2 = prev_pos[k]
		var new_p := node.get_global_rect().position
		var dy := clampf(old_p.y - new_p.y, -420.0, 420.0)
		if absf(dy) > 1.5:
			var base_y := node.position.y
			node.position.y = base_y + dy
			_layout_y_offset[sk] = dy
			var tw := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			tw.tween_method(func(cur_dy: float):
				if is_instance_valid(node):
					node.position.y = base_y + cur_dy
					_layout_y_offset[sk] = cur_dy
			, dy, 0.0, 0.22)
			tw.tween_callback(func():
				_layout_y_offset.erase(sk)
				if is_instance_valid(node):
					node.position.y = base_y
			)
			_flip_tweens.append(tw)

func render_queue(use_flip: bool = false) -> void:
	if _theme == null:
		return
	var prev_pos := _capture_row_rects() if use_flip else {}
	_kill_flip_tweens()
	_flip_gen += 1

	var units := top_units()
	var all_assets: Array[Dictionary] = []
	var group_cnt := 0
	for u in units:
		if is_group(u):
			group_cnt += 1
		for a in unit_assets(u):
			all_assets.append(a)
	var total_mb := 0.0
	for a in all_assets:
		total_mb += float(a.get("mb", 0.0))
	var tally_txt := "共 %d 个模型" % all_assets.size()
	if group_cnt > 0:
		tally_txt += " · %d 个工程" % group_cnt
	tally_txt += " · %s" % fmt_size(total_mb)
	_tally_badge.set_badge(tally_txt, "mut", 0)

	_render_filter_bar(units, all_assets)

	var empty_wrap := _empty_box.get_parent() as Control
	var drop_wrap := _drop_zone.get_parent() as Control
	if units.is_empty():
		_scroll.visible = false
		drop_wrap.visible = false
		empty_wrap.visible = true
		return
	_scroll.visible = true
	drop_wrap.visible = true
	empty_wrap.visible = false

	# Build 1-based top-to-bottom conversion order map
	var order_map := {}
	var seq := 0
	for u in units:
		if bool(u.get("sel", false)):
			seq += 1
			order_map[String(u["id"])] = seq

	_clear_children(_list_vbox)
	_row_nodes.clear()
	_row_headers.clear()
	_check_nodes.clear()
	_group_slots.clear()
	_job_containers.clear()

	var shown: Array[Dictionary] = []
	for u in units:
		if is_group(u):
			var any_m := false
			for a in unit_assets(u):
				if _match_filter(a):
					any_m = true
					break
			var group_cfg_hit := (current_filter == "configured" and bool(u.get("export_configured", false)))
			var name_hit := (not search_query.is_empty()) and String(u.get("name", "")).to_lower().contains(search_query)
			if any_m or group_cfg_hit or name_hit or (search_query.is_empty() and current_filter == "all"):
				shown.append(u)
		else:
			if _match_filter(u):
				shown.append(u)

	if shown.is_empty():
		var empty_f := HBoxContainer.new()
		empty_f.alignment = BoxContainer.ALIGNMENT_CENTER
		empty_f.custom_minimum_size = Vector2(0, 72)
		var l := Label.new()
		l.text = "没有符合筛选条件的素材 · "
		l.add_theme_color_override("font_color", _theme.c("muted"))
		empty_f.add_child(l)
		var clr := Button.new()
		clr.text = "清除筛选"
		_theme.apply_button_style(clr, "link", true)
		clr.pressed.connect(func():
			current_filter = "all"
			search_query = ""
			_search_le.text = ""
			render_queue(false)
		)
		empty_f.add_child(clr)
		_list_vbox.add_child(empty_f)
		return

	for u in shown:
		var uid := String(u["id"])
		var card: Control = _build_group_card(u, order_map) if is_group(u) else _build_asset_card(u, order_map)
		card.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		if uid == _dragging_id:
			_apply_placeholder_style(card)
		_list_vbox.add_child(card)
		_row_nodes[uid] = card

	if use_flip:
		_play_flip(prev_pos)

func _render_filter_bar(units: Array[Dictionary], all_assets: Array[Dictionary]) -> void:
	_clear_children(_filter_bar)
	_filter_chips.clear()

	var c_all := all_assets.size()
	var c_clean := 0
	var c_stage := 0
	var c_cfg := 0
	var c_raw := 0
	var c_warn := 0
	for a in all_assets:
		var cl := bool(a.get("cleaned", false))
		var st := bool(a.get("staged", false))
		if cl: c_clean += 1
		if st: c_stage += 1
		if bool(a.get("export_configured", false)): c_cfg += 1
		if not cl and not st: c_raw += 1
		if bool(a.get("warn", false)): c_warn += 1
	for u in units:
		if is_group(u) and bool(u.get("export_configured", false)):
			c_cfg += 1

	var sel_cnt := 0
	for u in units:
		if bool(u.get("sel", false)):
			sel_cnt += 1
	var tri_st := "off" if sel_cnt == 0 else ("on" if sel_cnt == units.size() and not units.is_empty() else "part")

	var conv_box := HBoxContainer.new()
	conv_box.add_theme_constant_override("separation", 6)
	conv_box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	conv_box.tooltip_text = "勾选的素材 / 工程才会参与转换，按列表从上到下依次执行"
	_tri_check = WorkbenchAtoms.WbTriCheck.new()
	_tri_check.disabled = locked
	_tri_check.set_tri_state(tri_st)
	_tri_check.apply_theme(_theme)
	_tri_check.clicked.connect(toggle_select_all)
	conv_box.add_child(_tri_check)

	_conv_all_lbl = Label.new()
	_conv_all_lbl.text = "加入转换"
	_conv_all_lbl.add_theme_color_override("font_color", _theme.c("text2"))
	_conv_all_lbl.add_theme_font_override("font", WorkbenchTheme.get_sans_font())
	_conv_all_lbl.add_theme_font_size_override("font_size", 12)
	conv_box.add_child(_conv_all_lbl)

	var vsep := ColorRect.new()
	vsep.custom_minimum_size = Vector2(1, 16)
	vsep.color = _theme.c("divider")
	vsep.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	conv_box.add_child(vsep)
	_filter_bar.add_child(conv_box)

	var cfg_lbl := String(_locale.get("statusExportConfigured", "已设置导出参数"))
	var defs := [
		["all", "全部 %d" % c_all],
		["cleaned", "已编辑 %d" % c_clean],
		["staged", "已编排 %d" % c_stage],
		["configured", "%s %d" % [cfg_lbl, c_cfg]],
		["raw", "未编辑 %d" % c_raw],
		["warn", "体检告警 %d" % c_warn],
	]
	for d in defs:
		var fk: String = d[0]
		var fl: String = d[1]
		var btn := Button.new()
		btn.text = fl
		btn.custom_minimum_size = Vector2(0, 26)
		btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		_theme.apply_button_style(btn, "chip_active" if current_filter == fk else "chip", true)
		btn.pressed.connect(func():
			current_filter = fk
			render_queue(false)
		)
		_filter_bar.add_child(btn)
		_filter_chips[fk] = btn

	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sp.custom_minimum_size = Vector2(6, 1)
	_filter_bar.add_child(sp)

	if sel_cnt > 0:
		_bulk_box = HBoxContainer.new()
		_bulk_box.add_theme_constant_override("separation", 6)
		_bulk_lbl = Label.new()
		_bulk_lbl.text = "将从上到下转换 %d 项" % sel_cnt
		_bulk_lbl.add_theme_color_override("font_color", _theme.c("text2"))
		_bulk_lbl.add_theme_font_size_override("font_size", 12)
		_bulk_box.add_child(_bulk_lbl)
		_btn_clear_checks = Button.new()
		_btn_clear_checks.text = "清空勾选"
		_btn_clear_checks.disabled = locked
		_btn_clear_checks.custom_minimum_size = Vector2(0, 25)
		_btn_clear_checks.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		_theme.apply_button_style(_btn_clear_checks, "secondary", true)
		_btn_clear_checks.pressed.connect(clear_checks)
		_bulk_box.add_child(_btn_clear_checks)
		_filter_bar.add_child(_bulk_box)
		_conv_hint_lbl = null
	elif not units.is_empty():
		_conv_hint_lbl = Label.new()
		_conv_hint_lbl.text = "☐ 勾选左侧方框，选择要转换导出的场景"
		_conv_hint_lbl.add_theme_color_override("font_color", _theme.c("warnBright"))
		_conv_hint_lbl.add_theme_font_size_override("font_size", 12)
		_filter_bar.add_child(_conv_hint_lbl)

func _build_asset_card(a: Dictionary, order_map: Dictionary) -> PanelContainer:
	var aid := String(a["id"])
	var is_act := (aid in active_ids)
	var job: Dictionary = a.get("job", {}) if a.get("job") is Dictionary else {}
	var job_st := String(job.get("st", ""))

	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_theme_stylebox_override("panel", _theme.style_asset_card(is_act, job_st, false, false))
	card.set_meta("row_id", aid)
	card.set_meta("row_kind", "asset")
	_bind_row_input(card, aid, "asset")
	_row_headers[aid] = card

	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 12)
	hb.mouse_filter = Control.MOUSE_FILTER_PASS
	card.add_child(hb)

	var chk := WorkbenchAtoms.WbCheckOrder.new()
	chk.disabled = locked
	chk.set_state(bool(a.get("sel", false)), int(order_map.get(aid, 0)))
	chk.apply_theme(_theme)
	chk.toggled_check.connect(func(): toggle_unit_check(aid))
	hb.add_child(chk)
	_check_nodes[aid] = chk

	var thumb_box := PanelContainer.new()
	thumb_box.add_theme_stylebox_override("panel", _theme.make_flat(Color("#0B0E14"), _theme.c("borderStrong"), 8, 1, 0, 0))
	thumb_box.clip_contents = true
	thumb_box.custom_minimum_size = Vector2(84, 54)
	thumb_box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	thumb_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var thumb := TextureRect.new()
	thumb.texture = WorkbenchTheme.get_asset_thumb(a, 84, 54)
	thumb.custom_minimum_size = Vector2(84, 54)
	thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	thumb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	thumb_box.add_child(thumb)
	hb.add_child(thumb_box)

	var meta := VBoxContainer.new()
	meta.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	meta.add_theme_constant_override("separation", 3)
	meta.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(meta)

	var nm_row := HBoxContainer.new()
	nm_row.add_theme_constant_override("separation", 6)
	nm_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	meta.add_child(nm_row)

	var nm := Label.new()
	nm.text = String(a.get("name", ""))
	nm.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	nm.add_theme_color_override("font_color", _theme.c("ink"))
	nm.add_theme_font_size_override("font_size", 13)
	nm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	nm_row.add_child(nm)

	var fmt_b := WorkbenchAtoms.WbBadge.new(String(a.get("fmt", "PLY")), "mut", true, true)
	fmt_b.apply_theme(_theme)
	nm_row.add_child(fmt_b)

	var sub := Label.new()
	sub.text = "%.1fM 点 · SH%d · %s" % [float(a.get("pts", 0.0)), int(a.get("sh", 3)), fmt_size(float(a.get("mb", 0.0)))]
	sub.add_theme_color_override("font_color", _theme.c("muted"))
	sub.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
	sub.add_theme_font_size_override("font_size", 11)
	sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
	meta.add_child(sub)

	var foot_slot := HBoxContainer.new()
	foot_slot.add_theme_constant_override("separation", 5)
	foot_slot.mouse_filter = Control.MOUSE_FILTER_PASS
	meta.add_child(foot_slot)
	_job_containers[aid] = foot_slot
	if not job_st.is_empty():
		_populate_job_line(foot_slot, a)
	else:
		_populate_asset_badges(foot_slot, a)

	var acts := HBoxContainer.new()
	acts.add_theme_constant_override("separation", 9)
	acts.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hb.add_child(acts)

	var b_ins := Button.new()
	b_ins.text = "体检"
	b_ins.tooltip_text = "场景体检与体积拆解"
	b_ins.custom_minimum_size = Vector2(58, 30)
	b_ins.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_theme.apply_button_style(b_ins, "secondary", false)
	b_ins.pressed.connect(func(): inspect_clicked.emit(aid))
	acts.add_child(b_ins)

	var b_3d := Button.new()
	b_3d.text = "编辑 / 编排"
	b_3d.disabled = locked
	b_3d.custom_minimum_size = Vector2(126, 30)
	b_3d.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_theme.apply_button_style(b_3d, "soft", false)
	b_3d.pressed.connect(func(): if not locked: enter_3d_requested.emit([aid]))
	b_3d.mouse_entered.connect(func(): tip_hover_changed.emit("preview3d", "input", b_3d))
	b_3d.mouse_exited.connect(func(): tip_hover_changed.emit("", "input", b_3d))
	acts.add_child(b_3d)

	var b_rm := Button.new()
	b_rm.icon = WorkbenchTheme.get_svg_icon("close", 13, _theme.c("muted"))
	b_rm.tooltip_text = "从队列移除（不删除磁盘文件）"
	b_rm.disabled = locked
	b_rm.custom_minimum_size = Vector2(30, 30)
	b_rm.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_theme.apply_button_style(b_rm, "secondary", true, true)
	b_rm.pressed.connect(func(): if not locked: remove_units([aid]))
	acts.add_child(b_rm)

	return card

func _build_group_card(g: Dictionary, order_map: Dictionary) -> PanelContainer:
	var gid := String(g["id"])
	var is_act := (gid in active_ids)
	var is_open := bool(g.get("open", false)) and _dragging_id != gid
	var mems := unit_assets(g)
	var st := unit_stats(g)
	var job: Dictionary = g.get("job", {}) if g.get("job") is Dictionary else {}
	var job_st := String(job.get("st", ""))

	# Neutral obsidian outer card (NO purple bg, NO purple border, NO tree-lines!)
	var outer := PanelContainer.new()
	outer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	outer.clip_contents = true
	outer.add_theme_stylebox_override("panel", _theme.style_group_outer(is_act, is_open, _drag_drop_into == gid))

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 0)
	outer.add_child(vb)

	# Group Header Row
	var hd := PanelContainer.new()
	hd.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var hbg := _theme.c("accentSoft") if is_act else Color(0, 0, 0, 0)
	hd.add_theme_stylebox_override("panel", _theme.make_flat(hbg, Color(0, 0, 0, 0), 0, 0, 11, 9))
	hd.set_meta("row_id", gid)
	hd.set_meta("row_kind", "group")
	_bind_row_input(hd, gid, "group")
	_row_headers[gid] = hd
	vb.add_child(hd)

	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 12)
	hb.mouse_filter = Control.MOUSE_FILTER_PASS
	hd.add_child(hb)

	var chk := WorkbenchAtoms.WbCheckOrder.new()
	chk.disabled = locked
	chk.set_state(bool(g.get("sel", false)), int(order_map.get(gid, 0)))
	chk.apply_theme(_theme)
	chk.toggled_check.connect(func(): toggle_unit_check(gid))
	hb.add_child(chk)
	_check_nodes[gid] = chk

	# Stacked thumbnails (up to 3) + count badge
	var stack := Control.new()
	stack.custom_minimum_size = Vector2(84, 54)
	stack.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var show_n := mini(3, mems.size())
	for i in range(show_n - 1, -1, -1):
		var ma: Dictionary = mems[i]
		var tb := PanelContainer.new()
		tb.add_theme_stylebox_override("panel", _theme.make_flat(Color("#0B0E14"), _theme.c("borderStrong"), 7, 1, 0, 0))
		tb.clip_contents = true
		tb.position = Vector2(float(i) * 10.0, 7.0 - float(i) * 3.5)
		tb.custom_minimum_size = Vector2(64, 40)
		tb.size = Vector2(64, 40)
		tb.modulate.a = 1.0 - float(i) * 0.15
		tb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var tr := TextureRect.new()
		tr.texture = WorkbenchTheme.get_asset_thumb(ma, 64, 40)
		tr.set_anchors_preset(Control.PRESET_FULL_RECT)
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tb.add_child(tr)
		stack.add_child(tb)
	var cnt_b := WorkbenchAtoms.WbBadge.new(str(int(st["n"])), "mut", true, true)
	cnt_b.position = Vector2(64, 34)
	cnt_b.apply_theme(_theme)
	stack.add_child(cnt_b)
	hb.add_child(stack)

	var meta := VBoxContainer.new()
	meta.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	meta.add_theme_constant_override("separation", 3)
	meta.mouse_filter = Control.MOUSE_FILTER_PASS
	hb.add_child(meta)

	var nm_row := HBoxContainer.new()
	nm_row.add_theme_constant_override("separation", 6)
	meta.add_child(nm_row)

	var name_lbl := Label.new()
	name_lbl.text = String(g.get("name", ""))
	name_lbl.tooltip_text = "双击重命名"
	name_lbl.add_theme_color_override("font_color", _theme.c("ink"))
	name_lbl.add_theme_font_size_override("font_size", 13)
	name_lbl.mouse_filter = Control.MOUSE_FILTER_PASS
	name_lbl.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_LEFT and ev.double_click:
			accept_event()
			start_inline_rename_group(gid)
	)
	nm_row.add_child(name_lbl)

	var name_edit := LineEdit.new()
	name_edit.visible = false
	name_edit.custom_minimum_size = Vector2(180, 24)
	_theme.apply_line_edit_style(name_edit, false, true)
	var commit_rename := func(save: bool):
		if not name_edit.visible:
			return
		name_edit.visible = false
		name_lbl.visible = true
		var nv := name_edit.text.strip_edges().substr(0, 40)
		if save and not nv.is_empty() and groups.has(gid) and nv != String(groups[gid]["name"]):
			groups[gid]["name"] = nv
			name_lbl.text = nv
			queue_mutated.emit("重命名工程", "queue")
	name_edit.text_submitted.connect(func(_s: String): commit_rename.call(true))
	name_edit.focus_exited.connect(func(): commit_rename.call(true))
	name_edit.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventKey and ev.pressed and ev.keycode == KEY_ESCAPE:
			accept_event()
			commit_rename.call(false)
	)
	nm_row.add_child(name_edit)

	var tag_b := WorkbenchAtoms.WbBadge.new("多模型工程", "mut", false, true, "layers")
	tag_b.apply_theme(_theme)
	nm_row.add_child(tag_b)

	var sub := Label.new()
	sub.text = "%d 个模型 · %.1fM 点 · 最高 SH%d · %s" % [int(st["n"]), float(st["pts"]), int(st["sh"]), fmt_size(float(st["mb"]))]
	sub.add_theme_color_override("font_color", _theme.c("muted"))
	sub.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
	sub.add_theme_font_size_override("font_size", 11)
	sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
	meta.add_child(sub)

	var foot_slot := HBoxContainer.new()
	foot_slot.add_theme_constant_override("separation", 5)
	meta.add_child(foot_slot)
	_job_containers[gid] = foot_slot
	if not job_st.is_empty():
		_populate_job_line(foot_slot, g)
	else:
		_populate_group_badges(foot_slot, g)

	var acts := HBoxContainer.new()
	acts.add_theme_constant_override("separation", 9)
	acts.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hb.add_child(acts)

	var b_3d := Button.new()
	b_3d.text = "编辑 / 编排"
	b_3d.disabled = locked
	b_3d.custom_minimum_size = Vector2(126, 30)
	b_3d.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_theme.apply_button_style(b_3d, "soft", false)
	b_3d.pressed.connect(func(): if not locked: enter_3d_requested.emit([gid]))
	acts.add_child(b_3d)

	var b_tog := Button.new()
	b_tog.custom_minimum_size = Vector2(68, 30)
	b_tog.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_theme.apply_button_style(b_tog, "secondary", true)
	var thb := HBoxContainer.new()
	thb.set_anchors_preset(Control.PRESET_FULL_RECT)
	thb.alignment = BoxContainer.ALIGNMENT_CENTER
	thb.add_theme_constant_override("separation", 3)
	thb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b_tog.add_child(thb)
	var tlbl := Label.new()
	tlbl.text = "收起" if is_open else "展开"
	tlbl.add_theme_color_override("font_color", _theme.c("text2"))
	tlbl.add_theme_font_size_override("font_size", 12)
	tlbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	thb.add_child(tlbl)
	var chev := TextureRect.new()
	chev.texture = WorkbenchTheme.get_svg_icon("chevron-down", 13, _theme.c("text2"))
	chev.custom_minimum_size = Vector2(13, 13)
	chev.pivot_offset = Vector2(6.5, 6.5)
	chev.rotation_degrees = 180.0 if is_open else 0.0
	chev.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	chev.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	chev.mouse_filter = Control.MOUSE_FILTER_IGNORE
	thb.add_child(chev)
	b_tog.pressed.connect(func(): toggle_group(gid, true))
	acts.add_child(b_tog)

	var b_dis := Button.new()
	b_dis.icon = WorkbenchTheme.get_svg_icon("ungroup", 14, _theme.c("muted"))
	b_dis.tooltip_text = "解散工程（成员回到列表）"
	b_dis.disabled = locked
	b_dis.custom_minimum_size = Vector2(28, 28)
	b_dis.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_theme.apply_button_style(b_dis, "secondary", true, true)
	b_dis.pressed.connect(func(): if not locked: dissolve_group(gid))
	acts.add_child(b_dis)

	# Single continuous height-animated slot (H_peek <-> H_body)
	if _dragging_id != gid:
		var slot := Control.new()
		slot.clip_contents = true
		slot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		vb.add_child(slot)

		# Peek layer (collapsed 1-line summary)
		var peek_wrap: MarginContainer = null
		if not mems.is_empty():
			peek_wrap = MarginContainer.new()
			peek_wrap.set_anchors_preset(Control.PRESET_TOP_WIDE)
			peek_wrap.add_theme_constant_override("margin_left", 44)
			peek_wrap.add_theme_constant_override("margin_right", 12)
			peek_wrap.add_theme_constant_override("margin_top", 0)
			peek_wrap.add_theme_constant_override("margin_bottom", 10)
			var peek_btn := PanelContainer.new()
			peek_btn.add_theme_stylebox_override("panel", _theme.make_flat(_theme.c("subCardBg"), Color(0, 0, 0, 0), WorkbenchTheme.R_CONTROL, 0, 10, 6))
			peek_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
			peek_btn.tooltip_text = "展开查看成员"
			peek_btn.gui_input.connect(func(ev: InputEvent):
				if ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_LEFT and ev.pressed:
					accept_event()
					toggle_group(gid, true)
			)
			var pnames := PackedStringArray()
			for ma in mems:
				pnames.append(String(ma.get("name", "")))
			var plbl := Label.new()
			plbl.text = "　·　".join(pnames)
			plbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			plbl.add_theme_color_override("font_color", _theme.c("muted"))
			plbl.add_theme_font_size_override("font_size", 11)
			plbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
			peek_btn.add_child(plbl)
			peek_wrap.add_child(peek_btn)
			peek_wrap.visible = not is_open
			slot.add_child(peek_wrap)

		# Expanded member list layer
		var body_wrap := VBoxContainer.new()
		body_wrap.set_anchors_preset(Control.PRESET_TOP_WIDE)
		body_wrap.add_theme_constant_override("separation", 0)
		var div := ColorRect.new()
		div.custom_minimum_size = Vector2(0, 1)
		div.color = _theme.c("divider")
		body_wrap.add_child(div)

		var bm := MarginContainer.new()
		bm.add_theme_constant_override("margin_left", 44)
		bm.add_theme_constant_override("margin_right", 12)
		bm.add_theme_constant_override("margin_top", 7)
		bm.add_theme_constant_override("margin_bottom", 9)
		body_wrap.add_child(bm)

		var mvb := VBoxContainer.new()
		mvb.add_theme_constant_override("separation", 5)
		bm.add_child(mvb)
		if mems.is_empty():
			var emp := PanelContainer.new()
			emp.add_theme_stylebox_override("panel", _theme.make_flat(Color(0, 0, 0, 0), _theme.c("borderStrong"), 9, 1, 10, 10))
			var el := Label.new()
			el.text = "拖入素材到此工程"
			el.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			el.add_theme_color_override("font_color", _theme.c("muted"))
			el.add_theme_font_size_override("font_size", 12)
			emp.add_child(el)
			mvb.add_child(emp)
		else:
			for ma in mems:
				var mc := _build_member_row(ma, gid)
				if String(ma["id"]) == _dragging_id:
					_apply_placeholder_style(mc)
				mvb.add_child(mc)
				_row_nodes[String(ma["id"])] = mc
		body_wrap.visible = is_open
		slot.add_child(body_wrap)

		var init_h := body_wrap.get_combined_minimum_size().y if is_open else (peek_wrap.get_combined_minimum_size().y if peek_wrap != null else 0.0)
		slot.custom_minimum_size.y = init_h
		_group_slots[gid] = {
			"wrap": outer, "slot": slot, "peek_wrap": peek_wrap, "body_wrap": body_wrap,
			"toggle_lbl": tlbl, "chevron": chev, "name_lbl": name_lbl, "name_edit": name_edit, "tw": null,
		}

	return outer

func _build_member_row(a: Dictionary, gid: String) -> PanelContainer:
	var aid := String(a["id"])
	var is_act := (aid in active_ids)
	var row := PanelContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.custom_minimum_size = Vector2(0, 42)
	row.add_theme_stylebox_override("panel", _theme.style_asset_card(is_act, "", false, true))
	row.set_meta("row_id", aid)
	row.set_meta("row_kind", "member")
	row.set_meta("parent_gid", gid)
	_bind_row_input(row, aid, "member")
	_row_headers[aid] = row

	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 9)
	hb.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(hb)

	var tb := PanelContainer.new()
	tb.add_theme_stylebox_override("panel", _theme.make_flat(Color("#0B0E14"), _theme.c("borderStrong"), 6, 1, 0, 0))
	tb.clip_contents = true
	tb.custom_minimum_size = Vector2(46, 29)
	tb.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var tr := TextureRect.new()
	tr.texture = WorkbenchTheme.get_asset_thumb(a, 46, 29)
	tr.custom_minimum_size = Vector2(46, 29)
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tb.add_child(tr)
	hb.add_child(tb)

	var nm := Label.new()
	nm.text = String(a.get("name", ""))
	nm.add_theme_color_override("font_color", _theme.c("ink"))
	nm.add_theme_font_size_override("font_size", 12)
	nm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(nm)

	var fb := WorkbenchAtoms.WbBadge.new(String(a.get("fmt", "PLY")), "mut", true, true)
	fb.apply_theme(_theme)
	hb.add_child(fb)

	var mm := Label.new()
	mm.text = "%.1fM · SH%d · %s" % [float(a.get("pts", 0.0)), int(a.get("sh", 3)), fmt_size(float(a.get("mb", 0.0)))]
	mm.add_theme_color_override("font_color", _theme.c("muted"))
	mm.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
	mm.add_theme_font_size_override("font_size", 11)
	mm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(mm)

	if bool(a.get("cleaned", false)):
		var cb := WorkbenchAtoms.WbBadge.new("已编辑", "acc", false, true)
		cb.apply_theme(_theme)
		hb.add_child(cb)
	if bool(a.get("warn", false)):
		var wb := WorkbenchAtoms.WbBadge.new("显存预警", "warn", false, true)
		wb.apply_theme(_theme)
		hb.add_child(wb)

	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(sp)

	var acts := HBoxContainer.new()
	acts.add_theme_constant_override("separation", 5)
	acts.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hb.add_child(acts)

	var bi := Button.new()
	bi.text = "体检"
	bi.custom_minimum_size = Vector2(0, 25)
	bi.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_theme.apply_button_style(bi, "secondary", true)
	bi.pressed.connect(func(): inspect_clicked.emit(aid))
	acts.add_child(bi)

	var bo := Button.new()
	bo.text = "移出"
	bo.tooltip_text = "移出工程，回到列表"
	bo.disabled = locked
	bo.custom_minimum_size = Vector2(0, 25)
	bo.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_theme.apply_button_style(bo, "secondary", true)
	bo.pressed.connect(func(): if not locked: ungroup_member(aid))
	acts.add_child(bo)

	return row

func _populate_group_badges(box: HBoxContainer, g: Dictionary) -> void:
	_clear_children(box)
	var b_al := WorkbenchAtoms.WbBadge.new("位姿已对齐" if bool(g.get("aligned", false)) else "位姿未对齐", "acc" if bool(g.get("aligned", false)) else "warn")
	b_al.apply_theme(_theme)
	box.add_child(b_al)
	if bool(g.get("export_configured", false)):
		var b_cfg := WorkbenchAtoms.WbBadge.new(String(_locale.get("statusExportConfigured", "已设置导出参数")), "info")
		b_cfg.apply_theme(_theme)
		box.add_child(b_cfg)
	var b_mg := WorkbenchAtoms.WbBadge.new("合并导出 1 个文件", "mut")
	b_mg.apply_theme(_theme)
	box.add_child(b_mg)

func _populate_asset_badges(box: HBoxContainer, a: Dictionary) -> void:
	_clear_children(box)
	var any_edit := false
	if bool(a.get("cleaned", false)):
		var b := WorkbenchAtoms.WbBadge.new("已编辑", "acc")
		b.apply_theme(_theme)
		box.add_child(b)
		any_edit = true
	if bool(a.get("staged", false)):
		var b := WorkbenchAtoms.WbBadge.new("已编排展示", "stg")
		b.apply_theme(_theme)
		box.add_child(b)
		any_edit = true
	if bool(a.get("warn", false)):
		var b := WorkbenchAtoms.WbBadge.new("体检：显存预警", "warn")
		b.apply_theme(_theme)
		box.add_child(b)
		any_edit = true
	if not any_edit:
		var b := WorkbenchAtoms.WbBadge.new("未编辑", "mut")
		b.apply_theme(_theme)
		box.add_child(b)
	if bool(a.get("export_configured", false)):
		var b_cfg := WorkbenchAtoms.WbBadge.new(String(_locale.get("statusExportConfigured", "已设置导出参数")), "info")
		b_cfg.apply_theme(_theme)
		box.add_child(b_cfg)

func refresh_unit_badges(uid: String) -> void:
	var u := get_unit(uid)
	if u.is_empty():
		return
	var units := top_units()
	var all_assets: Array[Dictionary] = []
	for tu in units:
		for a in unit_assets(tu):
			all_assets.append(a)
	_render_filter_bar(units, all_assets)
	if _job_containers.has(uid):
		var box: HBoxContainer = _job_containers[uid]
		if is_instance_valid(box):
			var j: Dictionary = u.get("job", {}) if u.get("job") is Dictionary else {}
			if String(j.get("st", "")).is_empty():
				if is_group(u):
					_populate_group_badges(box, u)
				else:
					_populate_asset_badges(box, u)

func _populate_job_line(box: HBoxContainer, u: Dictionary) -> void:
	_clear_children(box)
	var j: Dictionary = u.get("job", {}) if u.get("job") is Dictionary else {}
	var st := String(j.get("st", ""))
	var uid := String(u["id"])
	if st == "queued":
		var l := Label.new()
		l.text = "● 排队中 · 等待前序任务"
		l.add_theme_color_override("font_color", _theme.c("muted"))
		l.add_theme_font_size_override("font_size", 11)
		box.add_child(l)
	elif st == "run":
		var l := Label.new()
		l.text = "● %s" % String(j.get("stage", "准备中"))
		l.add_theme_color_override("font_color", _theme.c("accentBright"))
		l.add_theme_font_size_override("font_size", 11)
		box.add_child(l)
		var bar := WorkbenchAtoms.WbProgressBar.new(4.0)
		bar.custom_minimum_size = Vector2(120, 4)
		bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		bar.apply_theme(_theme)
		bar.set_progress(float(j.get("pct", 0.0)))
		box.add_child(bar)
		var pl := Label.new()
		pl.text = "%d%%" % int(round(float(j.get("pct", 0.0))))
		pl.add_theme_color_override("font_color", _theme.c("text2"))
		pl.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
		pl.add_theme_font_size_override("font_size", 11)
		box.add_child(pl)
	elif st == "done":
		var l := Label.new()
		l.text = "● 已导出  %s · −%d%%" % [fmt_size(float(j.get("out", 0.0))), int(j.get("saved", 0))]
		l.add_theme_color_override("font_color", _theme.c("success"))
		l.add_theme_font_size_override("font_size", 11)
		box.add_child(l)
		var lk := Button.new()
		lk.text = "定位文件"
		_theme.apply_button_style(lk, "link", true)
		lk.pressed.connect(func(): locate_output_clicked.emit(uid))
		box.add_child(lk)
	elif st == "fail":
		var l := Label.new()
		l.text = "● 失败 · %s" % String(j.get("err", "执行出错"))
		l.add_theme_color_override("font_color", _theme.c("danger"))
		l.add_theme_font_size_override("font_size", 11)
		box.add_child(l)
		var bd := Button.new()
		bd.text = "查看诊断"
		_theme.apply_button_style(bd, "link", true)
		bd.add_theme_color_override("font_color", _theme.c("danger"))
		bd.pressed.connect(func(): open_fail_diag_clicked.emit())
		box.add_child(bd)
		var br := Button.new()
		br.text = "单独重试"
		_theme.apply_button_style(br, "link", true)
		br.pressed.connect(func(): retry_unit_clicked.emit(uid))
		box.add_child(br)
	elif st == "skip":
		var l := Label.new()
		l.text = "● 已跳过 · 任务被取消"
		l.add_theme_color_override("font_color", _theme.c("warnBright"))
		l.add_theme_font_size_override("font_size", 11)
		box.add_child(l)

func refresh_unit_job_line(uid: String) -> void:
	if not _job_containers.has(uid):
		return
	var box: HBoxContainer = _job_containers[uid]
	if not is_instance_valid(box):
		return
	var u := get_unit(uid)
	if not u.is_empty():
		_populate_job_line(box, u)

func _apply_placeholder_style(card: Control) -> void:
	if card is PanelContainer:
		var ph_bg := Color(0.078, 0.722, 0.651, 0.08) if _theme.is_dark else Color(0.051, 0.580, 0.533, 0.08)
		(card as PanelContainer).add_theme_stylebox_override("panel", _theme.make_flat(ph_bg, _theme.c("accentHover"), WorkbenchTheme.R_CARD, 2, 11, 9))
	for ch in card.get_children():
		if ch is CanvasItem:
			(ch as CanvasItem).modulate.a = 0.0

# ==============================================================================
# Custom 320ms Long-Press Drag-and-Drop + Click/Ctrl/Shift/Right-Click Binding
# ==============================================================================
func _bind_row_input(row: Control, uid: String, kind: String) -> void:
	row.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton:
			if ev.button_index == MOUSE_BUTTON_RIGHT and ev.pressed:
				accept_event()
				if not (uid in active_ids):
					active_ids = [uid]
					anchor_id = uid
					_repaint_active()
					active_changed.emit(active_ids)
				row_context_requested.emit(ev.global_position, uid)
				return
			if ev.button_index == MOUSE_BUTTON_LEFT:
				if ev.double_click:
					accept_event()
					_cancel_lp()
					if kind == "group":
						toggle_group(uid, true)
					elif not locked:
						enter_3d_requested.emit([uid])
					return
				if ev.pressed:
					if not locked:
						_lp_active = true
						_lp_id = uid
						_lp_row = row
						_lp_start_pos = ev.global_position
						_lp_cur_pos = ev.global_position
						_lp_elapsed = 0.0
						_lp_pressed_fx = false
				else:
					if _dragging_id.is_empty():
						_cancel_lp()
						if _suppress_next_click:
							_suppress_next_click = false
							return
						_handle_row_click(uid, ev.ctrl_pressed or ev.meta_pressed, ev.shift_pressed)
	)

func _handle_row_click(uid: String, ctrl: bool, shift: bool) -> void:
	if ctrl:
		if uid in active_ids:
			active_ids.erase(uid)
		else:
			active_ids.append(uid)
		anchor_id = uid
	elif shift and not anchor_id.is_empty():
		var vis := visible_row_ids()
		var a := vis.find(anchor_id)
		var b := vis.find(uid)
		if a >= 0 and b >= 0:
			active_ids.clear()
			for i in range(mini(a, b), maxi(a, b) + 1):
				active_ids.append(vis[i])
	else:
		active_ids = [uid]
		anchor_id = uid
	_repaint_active()
	active_changed.emit(active_ids)

func _cancel_lp() -> void:
	if _lp_active and _lp_row != null and is_instance_valid(_lp_row):
		_lp_row.scale = Vector2.ONE
	_lp_active = false
	_lp_id = ""
	_lp_row = null
	_lp_elapsed = 0.0
	_lp_pressed_fx = false

func _process(delta: float) -> void:
	if _lp_active and _dragging_id.is_empty():
		_lp_elapsed += delta
		if not _lp_pressed_fx and _lp_elapsed >= 0.09:
			_lp_pressed_fx = true
			if _lp_row != null and is_instance_valid(_lp_row):
				_lp_row.pivot_offset = _lp_row.size * 0.5
				var tw := create_tween()
				tw.tween_property(_lp_row, "scale", Vector2(0.992, 0.992), 0.08)
		if _lp_elapsed >= 0.26:
			begin_long_press_drag(_lp_id, _lp_cur_pos)
	elif not _dragging_id.is_empty():
		_tick_drag_auto_scroll(delta)

func _input(event: InputEvent) -> void:
	if not _dragging_id.is_empty():
		if event is InputEventMouseMotion:
			_move_drag(event.global_position)
		elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
			end_drag()
		return
	if _lp_active:
		if event is InputEventMouseMotion:
			_lp_cur_pos = event.global_position
			# Desktop standard: moving >= 6px while holding left mouse immediately initiates drag!
			if _lp_cur_pos.distance_to(_lp_start_pos) >= 6.0:
				begin_long_press_drag(_lp_id, _lp_cur_pos)
		elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
			_cancel_lp()

func begin_long_press_drag(uid: String, pointer_pos: Vector2) -> void:
	if locked or not _dragging_id.is_empty():
		return
	var u := get_unit(uid)
	if u.is_empty():
		_cancel_lp()
		return
	var src_node: Control = _row_nodes.get(uid)
	if src_node == null or not is_instance_valid(src_node):
		_cancel_lp()
		return
	var grab_pt := _lp_start_pos if (_lp_active and _lp_id == uid) else pointer_pos
	_cancel_lp()

	_dragging_id = uid
	_drag_is_group = is_group(u)
	_drag_was_sel = bool(u.get("sel", false))
	_drag_before_snap = snapshot_json()
	_drag_last_slot_key = ""
	_drag_drop_into = ""
	_suppress_next_click = true

	var gr := _settled_global_rect(src_node)
	_drag_base_x = gr.position.x
	_drag_off = Vector2(clampf(grab_pt.x - gr.position.x, 12.0, maxf(16.0, gr.size.x - 12.0)), clampf(grab_pt.y - gr.position.y, 10.0, 56.0))

	# Build opaque (alpha=1.0) floating ghost card in top CanvasLayer
	_drag_ghost = _build_drag_ghost(u, gr.size.x)
	_drag_ghost.position = Vector2(_drag_base_x, pointer_pos.y - _drag_off.y)
	_drag_ghost.pivot_offset = Vector2(gr.size.x * 0.5, 34.0)
	_ghost_layer.add_child(_drag_ghost)
	var tw := create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(_drag_ghost, "scale", Vector2(1.02, 1.02), 0.14)
	tw.tween_property(_drag_ghost, "rotation_degrees", -0.4, 0.14)

	if not (uid in active_ids):
		active_ids = [uid]
		active_changed.emit(active_ids)
	render_queue(false)
	_move_drag(pointer_pos)

func _build_drag_ghost(u: Dictionary, width_px: float) -> PanelContainer:
	var g := PanelContainer.new()
	g.custom_minimum_size = Vector2(width_px, 64)
	g.size = Vector2(width_px, 68)
	g.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := _theme.make_flat(_theme.c("panelBg") if is_group(u) else _theme.c("cardBg"), _theme.c("accentHover"), WorkbenchTheme.R_CARD, 2, 12, 10)
	sb.shadow_color = Color(0, 0, 0, 0.55)
	sb.shadow_size = 24
	sb.shadow_offset = Vector2(0, 14)
	g.add_theme_stylebox_override("panel", sb)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 10)
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	g.add_child(hb)
	var first_a := unit_assets(u)[0] if not unit_assets(u).is_empty() else u
	var tr := TextureRect.new()
	tr.texture = WorkbenchTheme.get_asset_thumb(first_a, 72, 46)
	tr.custom_minimum_size = Vector2(72, 46)
	tr.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(tr)
	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(vb)
	var nm := Label.new()
	nm.text = String(u.get("name", ""))
	nm.add_theme_color_override("font_color", _theme.c("ink"))
	nm.add_theme_font_size_override("font_size", 13)
	vb.add_child(nm)
	var st := unit_stats(u)
	var sub := Label.new()
	sub.text = ("%d 个模型 · " % int(st["n"]) if is_group(u) else "") + "%.1fM 点 · %s" % [float(st["pts"]), fmt_size(float(st["mb"]))]
	sub.add_theme_color_override("font_color", _theme.c("accentBright"))
	sub.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
	sub.add_theme_font_size_override("font_size", 11)
	vb.add_child(sub)
	return g

func _move_drag(pointer_pos: Vector2) -> void:
	if _drag_ghost == null or not is_instance_valid(_drag_ghost):
		return
	var target_x := _drag_base_x + ((pointer_pos.x - _drag_off.x) - _drag_base_x) * 0.30
	_drag_ghost.position = Vector2(target_x, pointer_pos.y - _drag_off.y)
	_lp_cur_pos = pointer_pos
	var slot := _compute_drop_slot(pointer_pos.y)
	if slot.is_empty():
		return
	var skey := JSON.stringify(slot)
	if skey == _drag_last_slot_key:
		return
	_drag_last_slot_key = skey
	_apply_drop_slot(slot)

func _tick_drag_auto_scroll(delta: float) -> void:
	var sb := _scroll.get_global_rect()
	var edge := 48.0
	var cy := _lp_cur_pos.y
	var vel := 0.0
	if cy < sb.position.y + edge:
		vel = -((sb.position.y + edge - cy) / edge) * 520.0
	elif cy > sb.end.y - edge:
		vel = ((cy - (sb.end.y - edge)) / edge) * 520.0
	if absf(vel) > 1.0:
		_scroll.scroll_vertical = maxi(0, _scroll.scroll_vertical + int(round(vel * delta)))
		var slot := _compute_drop_slot(cy)
		if not slot.is_empty():
			var skey := JSON.stringify(slot)
			if skey != _drag_last_slot_key:
				_drag_last_slot_key = skey
				_apply_drop_slot(slot)

func _next_top(uid: String) -> String:
	var filtered: Array[String] = []
	for x in order:
		if x != _dragging_id:
			filtered.append(x)
	var i := filtered.find(uid)
	return filtered[i + 1] if (i >= 0 and i < filtered.size() - 1) else ""

func _next_member(gid: String, aid: String) -> String:
	if not groups.has(gid):
		return ""
	var filtered: Array[String] = []
	for m in groups[gid]["members"]:
		var s := String(m)
		if s != _dragging_id:
			filtered.append(s)
	var i := filtered.find(aid)
	return filtered[i + 1] if (i >= 0 and i < filtered.size() - 1) else ""

func _settled_global_rect(r: Control) -> Rect2:
	var gr := r.get_global_rect()
	var rid := String(r.get_meta("row_id", ""))
	if _layout_y_offset.has(rid):
		gr.position.y -= float(_layout_y_offset[rid])
	return gr

func _compute_drop_slot(cy: float) -> Dictionary:
	var rows: Array[Control] = []
	for rid in _row_headers.keys():
		if String(rid) == _dragging_id:
			continue
		var r: Control = _row_headers[rid]
		if is_instance_valid(r) and r.is_visible_in_tree():
			rows.append(r)
	if rows.is_empty():
		return {}
	rows.sort_custom(func(a: Control, b: Control) -> bool: return _settled_global_rect(a).position.y < _settled_global_rect(b).position.y)
	var hit: Control = null
	var ratio := 0.0
	for r in rows:
		var gr := _settled_global_rect(r)
		if cy >= gr.position.y and cy <= gr.end.y:
			hit = r
			ratio = (cy - gr.position.y) / maxf(1.0, gr.size.y)
			break
	if hit == null:
		var ph: Control = _row_nodes.get(_dragging_id)
		if ph != null and is_instance_valid(ph):
			var pr := ph.get_global_rect()
			if cy >= pr.position.y and cy <= pr.end.y:
				return {}
		var first_r := _settled_global_rect(rows[0])
		var last_r := _settled_global_rect(rows[rows.size() - 1])
		if cy < first_r.position.y:
			var fk := String(rows[0].get_meta("row_kind", "asset"))
			var top_id := String(rows[0].get_meta("parent_gid", "")) if fk == "member" else String(rows[0].get_meta("row_id", ""))
			return {"parent": "", "before": top_id}
		if cy > last_r.end.y:
			return {"parent": "", "before": ""}
		return {}

	var rid := String(hit.get_meta("row_id", ""))
	var kind := String(hit.get_meta("row_kind", "asset"))
	if kind == "asset":
		return {"parent": "", "before": rid} if ratio < 0.5 else {"parent": "", "before": _next_top(rid)}
	if kind == "group":
		if _drag_is_group:
			return {"parent": "", "before": rid} if ratio < 0.5 else {"parent": "", "before": _next_top(rid)}
		var g: Dictionary = groups[rid]
		if ratio < 0.28:
			return {"parent": "", "before": rid}
		if ratio > 0.72 and not bool(g.get("open", false)):
			return {"parent": "", "before": _next_top(rid)}
		if ratio > 0.72 and bool(g.get("open", false)):
			var first_m := ""
			for m in g["members"]:
				if String(m) != _dragging_id:
					first_m = String(m)
					break
			return {"parent": rid, "before": first_m}
		return {"parent": rid, "before": ""}
	if kind == "member":
		var gid := String(hit.get_meta("parent_gid", ""))
		if _drag_is_group:
			return {"parent": "", "before": _next_top(gid)}
		return {"parent": gid, "before": rid} if ratio < 0.5 else {"parent": gid, "before": _next_member(gid, rid)}
	return {}

func _apply_drop_slot(slot: Dictionary) -> void:
	var uid := _dragging_id
	var parent_gid := String(slot.get("parent", ""))
	var before_id := String(slot.get("before", ""))
	if _drag_is_group and not parent_gid.is_empty():
		return
	detach_asset(uid)
	if not parent_gid.is_empty() and groups.has(parent_gid):
		var g: Dictionary = groups[parent_gid]
		var mems: Array = g["members"]
		var idx := mems.find(before_id) if not before_id.is_empty() else -1
		if idx < 0:
			mems.append(uid)
		else:
			mems.insert(idx, uid)
		var a := get_asset(uid)
		a["groupId"] = parent_gid
		a["sel"] = false
		g["open"] = true
	else:
		var idx := order.find(before_id) if not before_id.is_empty() else -1
		if idx < 0:
			order.append(uid)
		else:
			order.insert(idx, uid)
		var u := get_unit(uid)
		if not u.is_empty():
			u["sel"] = _drag_was_sel # Restore pre-lift checked state when returned to top-level!
	_drag_drop_into = parent_gid
	render_queue(true)

func end_drag() -> void:
	if _dragging_id.is_empty():
		return
	var finished_id := _dragging_id
	var ghost := _drag_ghost
	var was_sel := _drag_was_sel
	var before_snap := _drag_before_snap
	_dragging_id = ""
	_drag_ghost = null
	_drag_drop_into = ""

	var finalize := func():
		if ghost != null and is_instance_valid(ghost):
			ghost.queue_free()
		var removed := cleanup_empty_groups()
		var a := get_asset(finished_id)
		var u := get_unit(finished_id)
		if not u.is_empty() and (a.is_empty() or String(a.get("groupId", "")).is_empty()):
			u["sel"] = was_sel
		render_queue(false)
		checked_changed.emit()
		if snapshot_json() != before_snap:
			queue_mutated.emit("拖动排序", "queue")
		if removed > 0:
			toast_requested.emit("空工程已自动移除", "", Callable())
		call_deferred("_clear_suppress_click")

	var ph: Control = _row_nodes.get(finished_id)
	if ghost != null and is_instance_valid(ghost) and ph != null and is_instance_valid(ph):
		var target_pos := ph.get_global_rect().position
		var tw := create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		tw.tween_property(ghost, "position", target_pos, 0.22)
		tw.tween_property(ghost, "scale", Vector2.ONE, 0.22)
		tw.tween_property(ghost, "rotation_degrees", 0.0, 0.22)
		tw.chain().tween_callback(finalize)
	else:
		finalize.call()

func _clear_suppress_click() -> void:
	_suppress_next_click = false

func apply_theme(th: WorkbenchTheme) -> void:
	_theme = th
	add_theme_stylebox_override("panel", th.style_panel_primary(0, 0))
	_title_lbl.add_theme_color_override("font_color", th.c("ink"))
	_title_lbl.add_theme_font_size_override("font_size", 14)
	_tally_badge.apply_theme(th)
	_search_wrap.add_theme_stylebox_override("panel", th.make_flat(th.c("inputBg"), th.c("borderStrong"), WorkbenchTheme.R_CONTROL, 1, 9, 2))
	_search_ic.texture = WorkbenchTheme.get_svg_icon("search", 14, th.c("muted"))
	var empty_sb := StyleBoxEmpty.new()
	_search_le.add_theme_stylebox_override("normal", empty_sb)
	_search_le.add_theme_stylebox_override("focus", empty_sb)
	_search_le.add_theme_color_override("font_color", th.c("ink"))
	_search_le.add_theme_color_override("font_placeholder_color", th.c("muted"))
	_search_le.add_theme_font_size_override("font_size", 12)
	th.apply_button_style(_btn_new_proj, "secondary", true)
	th.apply_button_style(_btn_add, "primary", true)
	_btn_add.icon = WorkbenchTheme.get_svg_icon("plus", 14, th.c("accentText"))

	_drop_zone.add_theme_stylebox_override("panel", th.make_flat(Color(0, 0, 0, 0), th.c("borderStrong"), WorkbenchTheme.R_CARD, 1, 14, 9))
	_drop_ic.texture = WorkbenchTheme.get_svg_icon("upload-drop", 15, th.c("muted"))
	_drop_lbl.add_theme_color_override("font_color", th.c("muted"))
	_drop_lbl.add_theme_font_size_override("font_size", 12)

	_empty_box.add_theme_stylebox_override("panel", th.make_flat(Color(0, 0, 0, 0), th.c("borderStrong"), WorkbenchTheme.R_PANEL, 1, 24, 24))
	_empty_ic.texture = WorkbenchTheme.get_svg_icon("upload-drop", 42, th.c("accentBright"))
	_empty_title.add_theme_color_override("font_color", th.c("ink"))
	_empty_title.add_theme_font_size_override("font_size", 15)
	_empty_sub.add_theme_color_override("font_color", th.c("muted"))
	_empty_sub.add_theme_font_size_override("font_size", 12)
	th.apply_button_style(_empty_btn_add, "primary", false)
	th.apply_button_style(_empty_btn_jobs, "secondary", false)
	for sl in _empty_steps:
		sl.add_theme_color_override("font_color", th.c("muted"))
		sl.add_theme_font_size_override("font_size", 11)

	render_queue(false)
