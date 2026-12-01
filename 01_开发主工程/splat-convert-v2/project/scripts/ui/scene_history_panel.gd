class_name SceneHistoryPanel
extends ScrollContainer

## 100% V1.9 Visual & Behavioral Parity Right Floating Panel Stack (#right-panel, 310px):
## 1. Scene Manager Card (打组 / 解组 / + 包裹体; ◆ 主场景点云 w/ Solo/Eye/Trash/Inline-Rename;
##    localized Volume rows □ 包裹盒 / ◯ 包裹椭球 / ⌸ 包裹柱体 / ▭ 遮挡平面 w/ compact bool chip & ✓)
## 2. Precision Transform Card (+Y 朝上, inline Pivot Edit & Scale Lock SVG icons, colored X/Y/Z DragFloatField)
## 3. Inline ColorGradePanel Card (toggled via C or top-right Palette icon)
## 4. Collapsible Auto-Grouped History Card (#0 初始打开状态 w/ crisp orange-bordered active card!)

signal object_selected(obj_id: int)
signal objects_selection_changed(obj_ids: PackedInt32Array, primary_id: int)
signal object_selection_cleared()
signal object_visibility_toggled(obj_id: int, visible: bool)
signal object_solo_requested(obj_id: int)
signal object_renamed(obj_id: int, new_name: String)
signal object_deleted(obj_id: int)
signal objects_delete_requested(obj_ids: PackedInt32Array)
signal object_split_requested()
signal object_duplicate_requested()
signal object_merge_requested(obj_ids: PackedInt32Array)
signal object_group_requested(obj_ids: PackedInt32Array)
signal object_ungroup_requested(obj_ids: PackedInt32Array)
signal object_group_renamed(group_id: int, new_name: String)
signal object_group_visibility_toggled(group_id: int, visible: bool)
signal object_group_collapse_toggled(group_id: int, collapsed: bool)
signal object_group_deleted(group_id: int)
signal object_moved_to_group(obj_id: int, group_id: int)
signal object_reordered(obj_id: int, target_index: int)
signal object_ctrl_drag_duplicated(obj_ids: PackedInt32Array)

signal volume_add_requested(kind: String)
signal volume_selected(vol_id: int, multi: bool)
signal volume_toggled(vol_id: int)
signal volume_visibility_toggled(vol_id: int)
signal volume_bool_op_changed(vol_id: int, op: String)
signal volume_deleted(vol_id: int)
signal volume_group_requested(node_ids: Array[int])
signal volume_ungroup_requested(group_id: int)
signal volume_merge_requested(node_ids: Array[int])
signal volume_wrap_requested(group_id: int)
signal volume_duplicate_requested(node_id: int)
signal volume_renamed(node_id: int, new_name: String)
signal volume_collapse_toggled(group_id: int)
signal volume_move_requested(node_id: int, target_parent_gid: int, target_index: int)
signal volume_delete_multi_requested(node_ids: Array[int])

signal precision_transform_changed(xform: Transform3D, committed: bool)
signal pivot_edit_toggled(enabled: bool)
signal uniform_scale_toggled(enabled: bool)
signal transform_reset_requested(channel: String)
signal history_jump_requested(cursor: int)

var color_panel: ColorGradePanel
var _i18n: I18nManager
var _stack: VBoxContainer

var _obj_list: VBoxContainer
var _vol_list: VBoxContainer
var _hist_list: VBoxContainer
var _hist_expanded: bool = false
var _hist_expand_btn: Button
var _hist_count_lbl: Label
var _obj_scroll: ScrollContainer
var _vol_scroll: ScrollContainer
var _obj_expand_btn: Button
var _vol_expand_btn: Button
var _obj_expanded: bool = false
var _vol_expanded: bool = false
var _manual_open_groups: Dictionary = {}
var _manual_closed_groups: Dictionary = {}
var max_history_steps: int = 50
var _last_hist_items: Array = []
var _last_hist_cursor: int = 0
var _last_objects: Array = []
var _last_obj_groups: Array = []
var _selected_obj_group_id: int = -1
var _last_volumes: Array[Dictionary] = []
var _last_vol_mgr: VolumeCsgManager = null
var _last_vol_sel_id: int = -1
var _last_vol_sel_ids: Array[int] = []
var _vol_ctx_menu: PopupMenu
var _ctx_vol_id: int = -1
var _solo_obj_id: int = -1

var _tf_target_lbl: Label
var _pos_f: Array[DragFloatField] = []
var _rot_f: Array[DragFloatField] = []
var _scl_f: Array[DragFloatField] = []
var _last_scl_vec: Vector3 = Vector3.ONE
var _selected_obj_id: int = 0
var _selected_obj_ids: PackedInt32Array = PackedInt32Array([0])
var _pivot_btn: Button
var _scale_lock_btn: Button
var _syncing_xform: bool = false

var _add_vol_menu: PopupMenu
var _obj_ctx_menu: PopupMenu
var _obj_grp_ctx_menu: PopupMenu
var _ctx_obj_id: int = -1
var _ctx_obj_grp_id: int = -1

var _lbl_scene_title: Label
var _lbl_obj_head: Label
var _lbl_vol_head: Label
var _lbl_tf_title: Label
var _lbl_hist_title: Label
var _btn_grp: Button
var _btn_ungrp: Button
var _btn_add_vol: Button
var _btn_clr_sel: Button
var _lbl_pos: Label
var _lbl_rot: Label
var _lbl_scl: Label

func _ready() -> void:
	custom_minimum_size = Vector2(310, 0)
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	mouse_filter = Control.MOUSE_FILTER_PASS
	_build_ui()

func set_i18n(mgr: I18nManager) -> void:
	_i18n = mgr
	if color_panel != null: color_panel.set_i18n(mgr)
	refresh_i18n()

func _t(key: String, fb: String) -> String:
	return _i18n.t(key, {}, fb) if _i18n != null else fb

func _is_zh() -> bool:
	return _i18n == null or _i18n.current_lang == "zh-CN"

func set_transform_target_name(nm: String) -> void:
	if _tf_target_lbl != null: _tf_target_lbl.text = nm

func set_pivot_edit_active(active: bool) -> void:
	if _pivot_btn != null and is_instance_valid(_pivot_btn):
		_pivot_btn.set_pressed_no_signal(active)
		ThemeManager.style_ctx_btn(_pivot_btn, active, 5, 2, 2)

func set_solo_object_id(oid: int) -> void:
	_solo_obj_id = oid

func set_max_history_steps(n: int) -> void:
	max_history_steps = clampi(n, 10, 500)
	if _hist_count_lbl != null:
		_hist_count_lbl.text = "%d/%d" % [_last_hist_cursor, max_history_steps]

func _localized_obj_name(raw_name: String, oid: int) -> String:
	if oid == 0 and (raw_name == "Main Cloud" or raw_name.is_empty()):
		return "主场景点云" if _is_zh() else "Main Splat Cloud"
	return raw_name

func _localized_vol_label(it: Dictionary) -> String:
	var kind := String(it.get("kind", "box"))
	var raw_nm := String(it.get("name", ""))
	var vid := int(it.get("id", 1))
	var glyph := "□"
	var zh_kind := "包裹盒"
	match kind:
		"ellipsoid": glyph = "◯"; zh_kind = "包裹椭球"
		"cylinder":  glyph = "⌸"; zh_kind = "包裹柱体"
		"plane":     glyph = "▭"; zh_kind = "遮挡平面"
	if _is_zh() and (raw_nm.begins_with("Box ") or raw_nm.begins_with("Ellipsoid ") or raw_nm.begins_with("Cylinder ") or raw_nm.begins_with("Plane ") or raw_nm.is_empty()):
		return "%s %s #%d" % [glyph, zh_kind, vid]
	return "%s %s" % [glyph, raw_nm]

func _make_drag_preview_pill(txt: String, is_dup: bool = false) -> Control:
	var p := PanelContainer.new()
	var bd := ThemeManager.COL_ACCENT if is_dup else Color(1, 1, 1, 0.35)
	p.add_theme_stylebox_override("panel", ThemeManager.make_box(Color(0.11, 0.13, 0.16, 0.94), bd, 1, 6, 8, 4))
	var l := Label.new()
	l.text = (("+ 复制: " if _is_zh() else "+ Copy: ") + txt) if is_dup else txt
	l.add_theme_font_size_override("font_size", 11)
	l.add_theme_color_override("font_color", Color("#fed7aa") if is_dup else Color.WHITE)
	p.add_child(l)
	return p

func _update_obj_scroll_height(total_rows: int) -> void:
	if _obj_expand_btn != null:
		_obj_expand_btn.visible = (total_rows > 4)
		_obj_expand_btn.text = ("收起" if _is_zh() else "Collapse") if _obj_expanded else _t("editor.scene.expand", "展开")
	if _obj_scroll != null:
		var cap_h := 240.0 if _obj_expanded else 140.0
		_obj_scroll.custom_minimum_size = Vector2(0, clampf(maxf(1.0, float(total_rows)) * 34.0 + 4.0, 38.0, cap_h))

func _update_vol_scroll_height(total_rows: int) -> void:
	if _vol_expand_btn != null:
		_vol_expand_btn.visible = (total_rows > 4)
		_vol_expand_btn.text = ("收起" if _is_zh() else "Collapse") if _vol_expanded else _t("editor.scene.expand", "展开")
	if _vol_scroll != null:
		var cap_vh := 240.0 if _vol_expanded else 156.0
		_vol_scroll.custom_minimum_size = Vector2(0, clampf(maxf(1.0, float(total_rows)) * 34.0 + 6.0, 38.0, cap_vh))

func refresh_objects(objects: Array, active_obj_id: int, explicit_sel_ids: PackedInt32Array = PackedInt32Array(), groups: Variant = null) -> void:
	_last_objects = objects
	if groups is Array:
		_last_obj_groups = groups
	_selected_obj_id = active_obj_id
	var valid_ids: Dictionary = {}
	var obj_by_id: Dictionary = {}
	for o in objects:
		var oid_i := int(o.get("id", 0))
		valid_ids[oid_i] = true
		obj_by_id[oid_i] = o
	if explicit_sel_ids.size() > 0:
		var cleaned := PackedInt32Array()
		for x in explicit_sel_ids:
			if valid_ids.has(x) and not cleaned.has(x):
				cleaned.append(x)
		_selected_obj_ids = cleaned
	elif active_obj_id < 0:
		_selected_obj_ids = PackedInt32Array()
	else:
		var cleaned := PackedInt32Array()
		for x in _selected_obj_ids:
			if valid_ids.has(x) and not cleaned.has(x):
				cleaned.append(x)
		if cleaned.is_empty() or not cleaned.has(active_obj_id):
			cleaned = PackedInt32Array([active_obj_id])
		_selected_obj_ids = cleaned

	for c in _obj_list.get_children():
		c.queue_free()

	var valid_gids: Dictionary = {}
	var grp_members: Dictionary = {}
	for g in _last_obj_groups:
		var gid := int(g.get("id", -1))
		if gid >= 0:
			valid_gids[gid] = g
			grp_members[gid] = []
	if not valid_gids.has(_selected_obj_group_id):
		_selected_obj_group_id = -1

	var ungrouped: Array = []
	for obj in objects:
		var gid := int(obj.get("group_id", -1))
		if gid >= 0 and valid_gids.has(gid):
			(grp_members[gid] as Array).append(obj)
		else:
			ungrouped.append(obj)

	var total_rows := 0

	# 1. Render Object Groups (Spec 三.3: crisp 13x13 SVG triangle, count, visibility, delete, inline rename, drag-drop target)
	for g in _last_obj_groups:
		var gid := int(g.get("id", -1))
		if gid < 0: continue
		total_rows += 1
		var members: Array = grp_members.get(gid, [])
		var gname := String(g.get("name", ("物体组 %d" if _is_zh() else "Group %d") % gid))
		var collapsed := bool(g.get("collapsed", false))
		var gvis := bool(g.get("visible", true))
		var g_sel := (_selected_obj_group_id == gid)
		var g_pts := 0
		for mo in members:
			g_pts += int(mo.get("count", 0))

		var gbox := PanelContainer.new()
		var gbg := Color(0.976, 0.451, 0.086, 0.11) if g_sel else Color(1, 1, 1, 0.03)
		var gbd := Color(0.976, 0.451, 0.086, 0.72) if g_sel else Color(1, 1, 1, 0.10)
		gbox.add_theme_stylebox_override("panel", ThemeManager.make_box(gbg, gbd, 1, 8, 5, 4))

		var gvb := VBoxContainer.new()
		gvb.add_theme_constant_override("separation", 3)
		gbox.add_child(gvb)

		var hrow := HBoxContainer.new()
		hrow.add_theme_constant_override("separation", 3)
		gvb.add_child(hrow)

		var col_btn := Button.new()
		col_btn.icon = EditorIcons.get_icon("chevron_right" if collapsed else "chevron_down", 13)
		col_btn.focus_mode = Control.FOCUS_NONE
		col_btn.custom_minimum_size = Vector2(20, 20)
		ThemeManager.style_subtle_icon_btn(col_btn, 4)
		col_btn.pressed.connect(func(): object_group_collapse_toggled.emit(gid, not collapsed))
		hrow.add_child(col_btn)

		var gbtn := Button.new()
		gbtn.text = "📁 %s (%d)" % [gname, members.size()]
		gbtn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		gbtn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		gbtn.clip_text = true
		gbtn.focus_mode = Control.FOCUS_NONE
		gbtn.add_theme_font_size_override("font_size", 11)
		ThemeManager.style_ghost_btn(gbtn, 4, 2, 2)
		gbtn.pressed.connect(func():
			_selected_obj_group_id = gid
			var mids := PackedInt32Array()
			for mo in members: mids.append(int(mo.get("id", 0)))
			if mids.size() > 0:
				_selected_obj_ids = mids
				objects_selection_changed.emit(mids.duplicate(), mids[0])
				object_selected.emit(mids[0])
		)
		gbtn.gui_input.connect(func(ev):
			if ev is InputEventMouseButton:
				if ev.double_click and ev.button_index == MOUSE_BUTTON_LEFT:
					_begin_inline_obj_group_rename(hrow, gbtn, gid, gname)
				elif ev.pressed and ev.button_index == MOUSE_BUTTON_RIGHT:
					_selected_obj_group_id = gid
					_open_obj_group_context_menu(gid)
		)
		# Allow dropping scene objects directly onto this group header!
		var can_drop_into_g := func(_pos: Vector2, data: Variant) -> bool:
			return data is Dictionary and String(data.get("kind", "")) == "obj"
		var drop_into_g := func(_pos: Vector2, data: Variant) -> void:
			var drag_oid := int(data.get("id", -1))
			if drag_oid >= 0:
				if bool(data.get("ctrl_dup", false)):
					object_ctrl_drag_duplicated.emit(PackedInt32Array([drag_oid]))
				else:
					object_moved_to_group.emit(drag_oid, gid)
		gbtn.set_drag_forwarding(func(_p): return null, can_drop_into_g, drop_into_g)
		gbox.set_drag_forwarding(func(_p): return null, can_drop_into_g, drop_into_g)
		hrow.add_child(gbtn)

		var gcnt := Label.new()
		gcnt.text = _fmt_count(g_pts)
		gcnt.add_theme_font_size_override("font_size", 10)
		gcnt.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
		hrow.add_child(gcnt)

		var gvis_btn := Button.new()
		gvis_btn.icon = EditorIcons.get_icon("show_all" if gvis else "hide", 13)
		gvis_btn.focus_mode = Control.FOCUS_NONE
		gvis_btn.tooltip_text = "切换整组显隐" if _is_zh() else "Toggle Group Visibility"
		gvis_btn.custom_minimum_size = Vector2(21, 21)
		gvis_btn.modulate = Color.WHITE if gvis else Color(1, 1, 1, 0.36)
		ThemeManager.style_subtle_icon_btn(gvis_btn, 4)
		gvis_btn.pressed.connect(func(): object_group_visibility_toggled.emit(gid, not gvis))
		hrow.add_child(gvis_btn)

		var gdel_btn := Button.new()
		gdel_btn.icon = EditorIcons.get_icon("trash", 13)
		gdel_btn.focus_mode = Control.FOCUS_NONE
		gdel_btn.tooltip_text = "删除分组（保留组内物体）" if _is_zh() else "Delete Group (Keep Objects)"
		gdel_btn.custom_minimum_size = Vector2(21, 21)
		ThemeManager.style_subtle_icon_btn(gdel_btn, 4)
		gdel_btn.pressed.connect(func(): object_group_deleted.emit(gid))
		hrow.add_child(gdel_btn)

		if not collapsed:
			var m_pad := MarginContainer.new()
			m_pad.add_theme_constant_override("margin_left", 10)
			var m_vb := VBoxContainer.new()
			m_vb.add_theme_constant_override("separation", 3)
			for mo in members:
				total_rows += 1
				m_vb.add_child(_build_object_row(mo, objects.size(), gid, objects.find(mo)))
			m_pad.add_child(m_vb)
			gvb.add_child(m_pad)

		_obj_list.add_child(gbox)

	# 2. Render Top-Level Ungrouped Objects
	for obj in ungrouped:
		total_rows += 1
		_obj_list.add_child(_build_object_row(obj, objects.size(), -1, objects.find(obj)))

	_update_obj_scroll_height(total_rows)

func _build_object_row(obj: Dictionary, total_obj_count: int, parent_gid: int, flat_idx: int) -> PanelContainer:
	var oid := int(obj.get("id", 0))
	var nm := _localized_obj_name(String(obj.get("name", "")), oid)
	var is_sel := _selected_obj_ids.has(oid)
	var is_vis := bool(obj.get("visible", true))
	var is_solo := (_solo_obj_id == oid)

	var row_panel := PanelContainer.new()
	var bg := Color(0.976, 0.451, 0.086, 0.14) if is_sel else Color(1, 1, 1, 0.025)
	var bd := Color(0.976, 0.451, 0.086, 0.78) if is_sel else Color(1, 1, 1, 0.06)
	row_panel.add_theme_stylebox_override("panel", ThemeManager.make_box(bg, bd, 1, 7, 6, 3))

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	row_panel.add_child(row)

	var name_btn := Button.new()
	name_btn.text = ("◆ " if oid == 0 else "◇ ") + nm
	name_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	name_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_btn.clip_text = true
	name_btn.focus_mode = Control.FOCUS_NONE
	name_btn.add_theme_font_size_override("font_size", 11)
	name_btn.tooltip_text = "左键选中 · Ctrl 多选 · 双击重命名 · 拖拽排序/入组 · Ctrl+拖拽复制" if _is_zh() else "Click select · Ctrl multi · Double-click rename · Drag reorder/group · Ctrl+Drag duplicate"
	ThemeManager.style_ghost_btn(name_btn, 4, 2, 2)
	name_btn.pressed.connect(func():
		_selected_obj_group_id = -1
		if Input.is_key_pressed(KEY_CTRL):
			if _selected_obj_ids.has(oid) and _selected_obj_ids.size() > 1:
				var tmp := PackedInt32Array()
				for x in _selected_obj_ids:
					if x != oid: tmp.append(x)
				_selected_obj_ids = tmp
			elif not _selected_obj_ids.has(oid):
				_selected_obj_ids.append(oid)
		else:
			_selected_obj_ids = PackedInt32Array([oid])
		var primary := _selected_obj_ids[_selected_obj_ids.size() - 1] if _selected_obj_ids.size() > 0 else oid
		objects_selection_changed.emit(_selected_obj_ids.duplicate(), primary)
		object_selected.emit(primary)
	)
	name_btn.gui_input.connect(func(ev):
		if ev is InputEventMouseButton:
			if ev.double_click and ev.button_index == MOUSE_BUTTON_LEFT:
				_begin_inline_rename(row, name_btn, oid, nm)
			elif ev.pressed and ev.button_index == MOUSE_BUTTON_RIGHT:
				if not _selected_obj_ids.has(oid):
					_selected_obj_ids = PackedInt32Array([oid])
					objects_selection_changed.emit(_selected_obj_ids.duplicate(), oid)
					object_selected.emit(oid)
				_open_obj_context_menu(oid)
	)

	var get_drag := func(_pos: Vector2) -> Variant:
		var ctrl_dup := Input.is_key_pressed(KEY_CTRL)
		name_btn.set_drag_preview(_make_drag_preview_pill(nm, ctrl_dup))
		return {"kind": "obj", "id": oid, "group_id": parent_gid, "ctrl_dup": ctrl_dup}
	var can_drop := func(_pos: Vector2, data: Variant) -> bool:
		return data is Dictionary and String(data.get("kind", "")) == "obj" and (int(data.get("id", -1)) != oid or bool(data.get("ctrl_dup", false)))
	var do_drop := func(pos: Vector2, data: Variant) -> void:
		var drag_oid := int(data.get("id", -1))
		if drag_oid < 0: return
		if bool(data.get("ctrl_dup", false)):
			var dup_ids := _selected_obj_ids.duplicate() if _selected_obj_ids.has(drag_oid) else PackedInt32Array([drag_oid])
			object_ctrl_drag_duplicated.emit(dup_ids)
			return
		var src_gid := int(data.get("group_id", -1))
		if src_gid != parent_gid:
			object_moved_to_group.emit(drag_oid, parent_gid)
		var insert_i := flat_idx if pos.y < row_panel.size.y * 0.5 else (flat_idx + 1)
		object_reordered.emit(drag_oid, insert_i)
	name_btn.set_drag_forwarding(get_drag, can_drop, do_drop)
	row_panel.set_drag_forwarding(get_drag, can_drop, do_drop)
	row.add_child(name_btn)

	var cnt := Label.new()
	cnt.text = _fmt_count(int(obj.get("count", 0)))
	cnt.add_theme_font_size_override("font_size", 10)
	cnt.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
	row.add_child(cnt)

	var solo_btn := Button.new()
	solo_btn.icon = EditorIcons.get_icon("solo", 13)
	solo_btn.toggle_mode = true
	solo_btn.focus_mode = Control.FOCUS_NONE
	solo_btn.button_pressed = is_solo
	solo_btn.tooltip_text = "独显 Solo（再次点击还原先前显隐状态）" if _is_zh() else "Solo Object (Click again to restore)"
	solo_btn.custom_minimum_size = Vector2(21, 21)
	ThemeManager.style_ghost_btn(solo_btn, 4, 2, 2)
	solo_btn.pressed.connect(func():
		_solo_obj_id = -1 if _solo_obj_id == oid else oid
		object_solo_requested.emit(_solo_obj_id)
	)
	row.add_child(solo_btn)

	var vis_btn := Button.new()
	vis_btn.icon = EditorIcons.get_icon("show_all" if is_vis else "hide", 13)
	vis_btn.focus_mode = Control.FOCUS_NONE
	vis_btn.tooltip_text = "切换物体显隐" if _is_zh() else "Toggle Visibility"
	vis_btn.custom_minimum_size = Vector2(21, 21)
	vis_btn.modulate = Color.WHITE if is_vis else Color(1, 1, 1, 0.36)
	ThemeManager.style_subtle_icon_btn(vis_btn, 4)
	vis_btn.pressed.connect(func(): object_visibility_toggled.emit(oid, not is_vis))
	row.add_child(vis_btn)

	var del_btn := Button.new()
	del_btn.icon = EditorIcons.get_icon("trash", 13)
	del_btn.focus_mode = Control.FOCUS_NONE
	del_btn.disabled = (total_obj_count <= 1)
	del_btn.tooltip_text = "删除对象" if _is_zh() else "Delete Object"
	del_btn.custom_minimum_size = Vector2(21, 21)
	ThemeManager.style_subtle_icon_btn(del_btn, 4)
	del_btn.pressed.connect(func(): object_deleted.emit(oid))
	row.add_child(del_btn)
	return row_panel

func refresh_volumes(volumes: Array[Dictionary], sel_id: int, vol_mgr: VolumeCsgManager = null) -> void:
	_last_volumes = volumes
	_last_vol_mgr = vol_mgr
	_last_vol_sel_id = sel_id
	_last_vol_sel_ids = vol_mgr.selected_ids.duplicate() if vol_mgr != null else ([sel_id] if sel_id >= 0 else ([] as Array[int]))
	for c in _vol_list.get_children():
		c.queue_free()

	var top_nodes: Array[Dictionary] = vol_mgr.get_top_level_nodes() if vol_mgr != null else volumes
	if top_nodes.is_empty():
		var hint := Label.new()
		hint.text = "右键视口或点击上方「+ 包裹体」创建包裹盒/椭球/柱体/遮挡平面" if _is_zh() else "Right-click viewport or click '+ Volume' to create Box/Ellipsoid/Cylinder/Plane"
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		hint.custom_minimum_size = Vector2(266, 0)
		hint.add_theme_font_size_override("font_size", 10)
		hint.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
		_vol_list.add_child(hint)
		if _vol_expand_btn != null: _vol_expand_btn.visible = false
		if _vol_scroll != null: _vol_scroll.custom_minimum_size = Vector2(0, 38)
		return

	var row_count := [0]
	for i in top_nodes.size():
		_vol_list.add_child(_build_volume_tree_node(top_nodes[i], -1, i, 0, row_count))

	var total_rows := maxi(1, int(row_count[0]))
	_update_vol_scroll_height(total_rows)

func _vol_is_descendant(ancestor_id: int, maybe_child_id: int) -> bool:
	if ancestor_id == maybe_child_id:
		return true
	if _last_vol_mgr == null:
		return false
	var cur := _last_vol_mgr.get_node_by_id(maybe_child_id)
	var guard := 0
	while not cur.is_empty() and guard < 16:
		var pid := _last_vol_mgr.get_parent_group_id(cur)
		if pid == ancestor_id:
			return true
		if pid < 0:
			break
		cur = _last_vol_mgr.get_node_by_id(pid)
		guard += 1
	return false

func _build_volume_tree_node(node: Dictionary, parent_gid: int, idx_in_parent: int, depth: int, row_count: Array) -> Control:
	row_count[0] = int(row_count[0]) + 1
	var nid := int(node["id"])
	var is_grp := bool(node.get("is_group", false))
	var is_sel := (_last_vol_sel_id == nid) or _last_vol_sel_ids.has(nid)
	var eff_en := _last_vol_mgr.is_effectively_enabled(nid) if _last_vol_mgr != null else bool(node.get("enabled", true))
	var own_en := bool(node.get("enabled", true))
	var is_vis := bool(node.get("visible", true))

	if is_grp:
		var gbox := PanelContainer.new()
		var gbg := Color(0.29, 0.87, 0.50, 0.05) if eff_en else Color(1, 1, 1, 0.02)
		var gbd := Color(0.29, 0.87, 0.50, 0.42) if eff_en else Color(1, 1, 1, 0.10)
		if is_sel:
			gbd = Color(0.976, 0.451, 0.086, 0.82)
		gbox.add_theme_stylebox_override("panel", ThemeManager.make_box(gbg, gbd, 1, 8, 5, 4))

		var gvb := VBoxContainer.new()
		gvb.add_theme_constant_override("separation", 3)
		gbox.add_child(gvb)

		var head_row := HBoxContainer.new()
		head_row.add_theme_constant_override("separation", 3)
		gvb.add_child(head_row)

		var collapsed := bool(node.get("collapsed", false))
		var col_btn := Button.new()
		col_btn.icon = EditorIcons.get_icon("chevron_right" if collapsed else "chevron_down", 13)
		col_btn.focus_mode = Control.FOCUS_NONE
		col_btn.custom_minimum_size = Vector2(20, 20)
		ThemeManager.style_subtle_icon_btn(col_btn, 4)
		col_btn.pressed.connect(func(): volume_collapse_toggled.emit(nid))
		head_row.add_child(col_btn)

		# Bool-op chip on BOTH top-level (index > 0) AND nested groups (index > 0)!
		if idx_in_parent > 0:
			head_row.add_child(_make_vol_bool_chip(nid, String(node.get("bool_op", "union"))))

		var cids: Array = node.get("child_ids", [])
		var gname := String(node.get("name", "Volume Group"))
		var name_btn := Button.new()
		name_btn.text = "📦 %s (%d)" % [gname, cids.size()]
		name_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		name_btn.clip_text = true
		name_btn.focus_mode = Control.FOCUS_NONE
		name_btn.add_theme_font_size_override("font_size", 11)
		name_btn.tooltip_text = "左键选中 · Ctrl 多选 · 双击重命名 · 拖拽调整顺序或将包裹体拖入组内" if _is_zh() else "Click select · Drag reorder or drop volumes inside"
		ThemeManager.style_ghost_btn(name_btn, 4, 2, 2)
		name_btn.pressed.connect(func(): volume_selected.emit(nid, Input.is_key_pressed(KEY_CTRL)))
		name_btn.gui_input.connect(func(ev):
			if ev is InputEventMouseButton:
				if ev.double_click and ev.button_index == MOUSE_BUTTON_LEFT:
					_begin_inline_vol_rename(head_row, name_btn, nid, gname)
				elif ev.pressed and ev.button_index == MOUSE_BUTTON_RIGHT:
					if not _last_vol_sel_ids.has(nid):
						volume_selected.emit(nid, false)
					_open_vol_context_menu(nid)
		)
		var g_get_drag := func(_pos: Vector2) -> Variant:
			var ctrl_dup := Input.is_key_pressed(KEY_CTRL)
			name_btn.set_drag_preview(_make_drag_preview_pill(gname, ctrl_dup))
			return {"kind": "vol", "id": nid, "parent_gid": parent_gid, "ctrl_dup": ctrl_dup}
		var g_can_drop := func(_pos: Vector2, data: Variant) -> bool:
			if not (data is Dictionary and String(data.get("kind", "")) == "vol"): return false
			var drag_id := int(data.get("id", -1))
			return drag_id >= 0 and not _vol_is_descendant(drag_id, nid)
		var g_do_drop := func(pos: Vector2, data: Variant) -> void:
			var drag_id := int(data.get("id", -1))
			if drag_id < 0: return
			if bool(data.get("ctrl_dup", false)):
				volume_duplicate_requested.emit(drag_id)
				return
			# Top 25% of group header reorders before this group; middle/bottom drops INSIDE this group!
			if pos.y < name_btn.size.y * 0.25:
				volume_move_requested.emit(drag_id, parent_gid, idx_in_parent)
			else:
				volume_move_requested.emit(drag_id, nid, cids.size())
		name_btn.set_drag_forwarding(g_get_drag, g_can_drop, g_do_drop)
		gbox.set_drag_forwarding(g_get_drag, g_can_drop, g_do_drop)
		head_row.add_child(name_btn)

		# Independent Enable toggle on ALL groups (nested enable auto-enables ancestors!)
		head_row.add_child(_make_vol_enable_btn(nid, own_en and eff_en))
		head_row.add_child(_make_vol_vis_btn(nid, is_vis))
		head_row.add_child(_make_vol_del_btn(nid))

		if not collapsed and _last_vol_mgr != null:
			var ch_vb := VBoxContainer.new()
			ch_vb.add_theme_constant_override("separation", 2)
			var margin := MarginContainer.new()
			margin.add_theme_constant_override("margin_left", 10)
			margin.add_child(ch_vb)
			for ci in cids.size():
				var cid := int(cids[ci])
				var ch := _last_vol_mgr.get_node_by_id(cid)
				if ch.is_empty():
					continue
				if ci > 0 and String(ch.get("kind", "box")) != "plane":
					var bo := String(ch.get("bool_op", "union"))
					var arrow := Label.new()
					var sym := "− 挖去" if bo == "subtract" else ("∩ 交叠" if bo == "intersect" else "∪ 相加")
					if not _is_zh():
						sym = "− Sub" if bo == "subtract" else ("∩ Int" if bo == "intersect" else "∪ Add")
					arrow.text = "↓ %s" % sym
					arrow.add_theme_font_size_override("font_size", 9)
					arrow.add_theme_color_override("font_color", Color("#f87171") if bo == "subtract" else (Color("#fbbf24") if bo == "intersect" else Color("#4ade80")))
					ch_vb.add_child(arrow)
				ch_vb.add_child(_build_volume_tree_node(ch, nid, ci, depth + 1, row_count))
			gvb.add_child(margin)
		return gbox

	# Leaf VolumeItem row
	var row_panel := PanelContainer.new()
	var bg := Color(0.976, 0.451, 0.086, 0.14) if is_sel else (Color(0.29, 0.87, 0.50, 0.06) if eff_en else Color(1, 1, 1, 0.025))
	var bd := Color(0.976, 0.451, 0.086, 0.78) if is_sel else (Color(0.29, 0.87, 0.50, 0.35) if eff_en else Color(1, 1, 1, 0.07))
	row_panel.add_theme_stylebox_override("panel", ThemeManager.make_box(bg, bd, 1, 7, 6, 3))

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 3)
	row_panel.add_child(row)

	# Bool-op chip on BOTH top-level (index > 0) AND nested volumes (index > 0), excluding occlusion planes!
	if idx_in_parent > 0 and String(node.get("kind", "box")) != "plane":
		row.add_child(_make_vol_bool_chip(nid, String(node.get("bool_op", "union"))))

	var raw_nm := String(node.get("name", ""))
	var sel_btn := Button.new()
	sel_btn.text = _localized_vol_label(node)
	sel_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sel_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	sel_btn.clip_text = true
	sel_btn.focus_mode = Control.FOCUS_NONE
	sel_btn.add_theme_font_size_override("font_size", 11)
	sel_btn.tooltip_text = "左键选中 · Ctrl 多选 · 双击重命名 · 拖拽调整布尔顺序或进出分组" if _is_zh() else "Click select · Drag to reorder CSG evaluation or move between groups"
	ThemeManager.style_ghost_btn(sel_btn, 4, 2, 2)
	sel_btn.pressed.connect(func(): volume_selected.emit(nid, Input.is_key_pressed(KEY_CTRL)))
	sel_btn.gui_input.connect(func(ev):
		if ev is InputEventMouseButton:
			if ev.double_click and ev.button_index == MOUSE_BUTTON_LEFT:
				_begin_inline_vol_rename(row, sel_btn, nid, raw_nm)
			elif ev.pressed and ev.button_index == MOUSE_BUTTON_RIGHT:
				if not _last_vol_sel_ids.has(nid):
					volume_selected.emit(nid, false)
				_open_vol_context_menu(nid)
	)
	var v_get_drag := func(_pos: Vector2) -> Variant:
		var ctrl_dup := Input.is_key_pressed(KEY_CTRL)
		sel_btn.set_drag_preview(_make_drag_preview_pill(sel_btn.text, ctrl_dup))
		return {"kind": "vol", "id": nid, "parent_gid": parent_gid, "ctrl_dup": ctrl_dup}
	var v_can_drop := func(_pos: Vector2, data: Variant) -> bool:
		if not (data is Dictionary and String(data.get("kind", "")) == "vol"): return false
		var drag_id := int(data.get("id", -1))
		return drag_id >= 0 and (drag_id != nid or bool(data.get("ctrl_dup", false))) and not _vol_is_descendant(drag_id, nid)
	var v_do_drop := func(pos: Vector2, data: Variant) -> void:
		var drag_id := int(data.get("id", -1))
		if drag_id < 0: return
		if bool(data.get("ctrl_dup", false)):
			volume_duplicate_requested.emit(drag_id)
			return
		var insert_i := idx_in_parent if pos.y < row_panel.size.y * 0.5 else (idx_in_parent + 1)
		volume_move_requested.emit(drag_id, parent_gid, insert_i)
	sel_btn.set_drag_forwarding(v_get_drag, v_can_drop, v_do_drop)
	row_panel.set_drag_forwarding(v_get_drag, v_can_drop, v_do_drop)
	row.add_child(sel_btn)

	# Spec 三.4: Independent Enable toggle on ALL volumes (nested children auto-enable ancestor groups!)
	row.add_child(_make_vol_enable_btn(nid, own_en and eff_en))
	row.add_child(_make_vol_vis_btn(nid, is_vis))
	row.add_child(_make_vol_del_btn(nid))
	return row_panel

func _make_vol_bool_chip(nid: int, bo: String) -> Button:
	var sym := "−" if bo == "subtract" else ("∩" if bo == "intersect" else "∪")
	var next_bo := "subtract" if bo == "union" else ("intersect" if bo == "subtract" else "union")
	var op_btn := Button.new()
	op_btn.text = sym
	op_btn.focus_mode = Control.FOCUS_NONE
	op_btn.custom_minimum_size = Vector2(20, 20)
	op_btn.tooltip_text = "点击切换布尔运算（∪ 相加 / − 挖去 / ∩ 交叠）" if _is_zh() else "Click to cycle CSG boolean (∪ Add / − Subtract / ∩ Intersect)"
	ThemeManager.style_micro_btn(op_btn)
	op_btn.add_theme_color_override("font_color", Color("#f87171") if bo == "subtract" else (Color("#fbbf24") if bo == "intersect" else Color("#4ade80")))
	op_btn.pressed.connect(func(): volume_bool_op_changed.emit(nid, next_bo))
	return op_btn

func _make_vol_enable_btn(nid: int, is_en: bool) -> Button:
	var en_btn := Button.new()
	en_btn.text = "✓" if is_en else "○"
	en_btn.focus_mode = Control.FOCUS_NONE
	en_btn.custom_minimum_size = Vector2(21, 21)
	en_btn.add_theme_font_size_override("font_size", 11)
	en_btn.add_theme_color_override("font_color", Color("#fbbf24") if is_en else ThemeManager.COL_MUTED)
	ThemeManager.style_subtle_icon_btn(en_btn, 4)
	en_btn.tooltip_text = "启用/禁用包裹体范围染色与选区作用域" if _is_zh() else "Enable/Disable Volume Scope"
	en_btn.pressed.connect(func(): volume_toggled.emit(nid))
	return en_btn

func _make_vol_vis_btn(nid: int, is_vis: bool) -> Button:
	var vis_btn := Button.new()
	vis_btn.icon = EditorIcons.get_icon("show_all" if is_vis else "hide", 13)
	vis_btn.focus_mode = Control.FOCUS_NONE
	vis_btn.custom_minimum_size = Vector2(21, 21)
	vis_btn.modulate = Color.WHITE if is_vis else Color(1, 1, 1, 0.36)
	ThemeManager.style_subtle_icon_btn(vis_btn, 4)
	vis_btn.pressed.connect(func(): volume_visibility_toggled.emit(nid))
	return vis_btn

func _make_vol_del_btn(nid: int) -> Button:
	var rm_btn := Button.new()
	rm_btn.icon = EditorIcons.get_icon("trash", 13)
	rm_btn.focus_mode = Control.FOCUS_NONE
	rm_btn.custom_minimum_size = Vector2(21, 21)
	ThemeManager.style_subtle_icon_btn(rm_btn, 4)
	rm_btn.pressed.connect(func(): volume_deleted.emit(nid))
	return rm_btn

func _begin_inline_vol_rename(row: HBoxContainer, btn: Button, nid: int, old_name: String) -> void:
	var le := LineEdit.new()
	le.text = old_name
	le.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var idx := btn.get_index()
	btn.visible = false
	row.add_child(le)
	row.move_child(le, idx)
	le.grab_focus()
	le.select_all()
	var committed := [false]
	var commit := func(txt: String):
		if committed[0]: return
		committed[0] = true
		var cleaned := txt.strip_edges()
		if not cleaned.is_empty() and cleaned != old_name:
			volume_renamed.emit(nid, cleaned)
		if is_instance_valid(le): le.queue_free()
		if is_instance_valid(btn): btn.visible = true
	le.text_submitted.connect(commit)
	le.focus_exited.connect(func(): if is_instance_valid(le): commit.call(le.text))

func _begin_inline_obj_group_rename(row: HBoxContainer, btn: Button, gid: int, old_name: String) -> void:
	var le := LineEdit.new()
	le.text = old_name
	le.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var idx := btn.get_index()
	btn.visible = false
	row.add_child(le)
	row.move_child(le, idx)
	le.grab_focus()
	le.select_all()
	var committed := [false]
	var commit := func(txt: String):
		if committed[0]: return
		committed[0] = true
		var cleaned := txt.strip_edges()
		if not cleaned.is_empty() and cleaned != old_name:
			object_group_renamed.emit(gid, cleaned)
		if is_instance_valid(le): le.queue_free()
		if is_instance_valid(btn): btn.visible = true
	le.text_submitted.connect(commit)
	le.focus_exited.connect(func(): if is_instance_valid(le): commit.call(le.text))

func _open_obj_group_context_menu(gid: int) -> void:
	_ctx_obj_grp_id = gid
	if _obj_grp_ctx_menu == null: return
	_obj_grp_ctx_menu.clear()
	_obj_grp_ctx_menu.add_item("解组（移出成员）" if _is_zh() else "Ungroup", 1)
	_obj_grp_ctx_menu.add_separator()
	_obj_grp_ctx_menu.add_item("删除分组" if _is_zh() else "Delete Group", 2)
	_obj_grp_ctx_menu.position = Vector2i(get_viewport().get_mouse_position())
	_obj_grp_ctx_menu.popup()

func _open_vol_context_menu(nid: int) -> void:
	_ctx_vol_id = nid
	if _vol_ctx_menu == null or _last_vol_mgr == null:
		return
	_vol_ctx_menu.clear()
	if _last_vol_sel_ids.size() >= 2 and _last_vol_sel_ids.has(nid):
		_vol_ctx_menu.add_item("合并为相加组" if _is_zh() else "Merge to Add Group", 1)
		_vol_ctx_menu.add_item("打组 (Ctrl+G)" if _is_zh() else "Group (Ctrl+G)", 2)
		_vol_ctx_menu.add_separator()
		_vol_ctx_menu.add_item("删除选中项" if _is_zh() else "Delete Selected", 3)
	else:
		var node := _last_vol_mgr.get_node_by_id(nid)
		var is_grp := bool(node.get("is_group", false))
		var pid := _last_vol_mgr.get_parent_group_id(node)
		if is_grp:
			var is_outermost_nested := pid < 0
			if is_outermost_nested:
				var has_sub := false
				for rc in node.get("child_ids", []):
					if _last_vol_mgr.is_group_id(int(rc)):
						has_sub = true; break
				is_outermost_nested = has_sub
			if not is_outermost_nested:
				_vol_ctx_menu.add_item("套入新外层组" if _is_zh() else "Wrap in Parent Group", 4)
			_vol_ctx_menu.add_item("解组" if _is_zh() else "Ungroup", 5)
			_vol_ctx_menu.add_separator()
		if pid >= 0:
			_vol_ctx_menu.add_item("移出分组" if _is_zh() else "Move Out of Group", 8)
		_vol_ctx_menu.add_item("复制" if _is_zh() else "Duplicate", 9)
		_vol_ctx_menu.add_separator()
		_vol_ctx_menu.add_item("删除" if _is_zh() else "Delete", 10)
	_vol_ctx_menu.position = Vector2i(get_viewport().get_mouse_position())
	_vol_ctx_menu.popup()

func sync_transform_fields(xf: Transform3D) -> void:
	_syncing_xform = true
	var pos := xf.origin
	var rot_deg := xf.basis.orthonormalized().get_euler() * (180.0 / PI)
	var scl := Vector3(xf.basis.x.length(), xf.basis.y.length(), xf.basis.z.length())
	_last_scl_vec = Vector3(maxf(0.001, scl.x), maxf(0.001, scl.y), maxf(0.001, scl.z))
	for i in 3:
		_pos_f[i].set_value_no_signal(pos[i])
		_rot_f[i].set_value_no_signal(rot_deg[i])
		_scl_f[i].set_value_no_signal(scl[i])
	_syncing_xform = false

func refresh_history(items: Array, cursor: int) -> void:
	_last_hist_items = items
	_last_hist_cursor = cursor
	if _hist_count_lbl != null:
		_hist_count_lbl.text = "%d/%d" % [cursor, max_history_steps]
	for c in _hist_list.get_children():
		c.queue_free()

	var rev := items.duplicate()
	rev.reverse()
	var blocks: Array[Dictionary] = []
	var idx := 0
	while idx < rev.size():
		var tag := String(rev[idx].get("group_tag", ""))
		var run_end := idx + 1
		while run_end < rev.size() and String(rev[run_end].get("group_tag", "")) == tag and not tag.is_empty():
			run_end += 1
		var run_len := run_end - idx
		if run_len >= 3:
			var sub := rev.slice(idx, run_end)
			var contains_cur := false
			for s in sub:
				if int(s.get("index", -1)) == cursor:
					contains_cur = true
					break
			blocks.append({"is_group": true, "tag": tag, "items": sub, "contains_cur": contains_cur})
		else:
			for k in range(idx, run_end):
				var s_it: Dictionary = rev[k]
				blocks.append({"is_group": false, "item": s_it, "contains_cur": int(s_it.get("index", -1)) == cursor})
		idx = run_end

	var shown := blocks
	if not _hist_expanded and blocks.size() > 3:
		var cur_bi := 0
		for bi in blocks.size():
			if bool(blocks[bi].get("contains_cur", false)):
				cur_bi = bi
				break
		var start_bi := clampi(cur_bi - 1, 0, maxi(0, blocks.size() - 3))
		shown = blocks.slice(start_bi, mini(blocks.size(), start_bi + 3))

	for b in shown:
		if bool(b["is_group"]):
			var sub: Array = b["items"]
			var gid := "%s_%d" % [String(b["tag"]), int(sub[0].get("index", 0))]
			var is_open := false
			if bool(b["contains_cur"]):
				is_open = not bool(_manual_closed_groups.get(gid, false))
			else:
				is_open = bool(_manual_open_groups.get(gid, false))
			var gbtn := Button.new()
			gbtn.alignment = HORIZONTAL_ALIGNMENT_LEFT
			gbtn.focus_mode = Control.FOCUS_NONE
			gbtn.add_theme_font_size_override("font_size", 11)
			ThemeManager.style_ghost_btn(gbtn, 6, 7, 3)
			gbtn.text = "%s %s (%d)" % ["▾" if is_open else "▸", String(sub[0].get("label", b["tag"])), sub.size()]
			var c_cur: bool = bool(b["contains_cur"])
			gbtn.pressed.connect(func():
				if c_cur:
					_manual_closed_groups[gid] = is_open
				else:
					_manual_open_groups[gid] = not is_open
				refresh_history(items, cursor)
			)
			_hist_list.add_child(gbtn)
			if is_open:
				for s in sub:
					_add_history_step_row(int(s.get("index", 0)), String(s.get("label", "Edit")), bool(s.get("is_current", false)), bool(s.get("is_future", false)), true)
		else:
			var s: Dictionary = b["item"]
			_add_history_step_row(int(s.get("index", 0)), String(s.get("label", "Edit")), bool(s.get("is_current", false)), bool(s.get("is_future", false)), false)

	_add_history_step_row(0, "初始打开状态" if _is_zh() else "Initial State", cursor == 0, false, false)

func _add_history_step_row(step_idx: int, label_s: String, is_cur: bool, is_fut: bool, indented: bool) -> void:
	var btn := Button.new()
	btn.focus_mode = Control.FOCUS_NONE
	btn.custom_minimum_size = Vector2(0, 26)
	if is_cur:
		btn.add_theme_stylebox_override("normal", ThemeManager.make_box(Color(0.976, 0.451, 0.086, 0.12), Color(0.976, 0.451, 0.086, 0.72), 1, 6, 8, 3))
		btn.add_theme_stylebox_override("hover", ThemeManager.make_box(Color(0.976, 0.451, 0.086, 0.18), ThemeManager.COL_ACCENT, 1, 6, 8, 3))
	else:
		btn.add_theme_stylebox_override("normal", ThemeManager.make_box(Color.TRANSPARENT, Color.TRANSPARENT, 0, 6, 8, 3))
		btn.add_theme_stylebox_override("hover", ThemeManager.make_box(Color(1, 1, 1, 0.07), Color.TRANSPARENT, 0, 6, 8, 3))
	if is_fut:
		btn.modulate = Color(1, 1, 1, 0.42)

	var hb := HBoxContainer.new()
	hb.set_anchors_preset(Control.PRESET_FULL_RECT)
	hb.add_theme_constant_override("separation", 6)
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if indented:
		var ind := Control.new(); ind.custom_minimum_size = Vector2(12, 0); ind.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hb.add_child(ind)
	var num_l := Label.new()
	num_l.text = "#%d" % step_idx
	num_l.custom_minimum_size = Vector2(24, 0)
	num_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	num_l.add_theme_font_size_override("font_size", 10)
	num_l.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
	var txt_l := Label.new()
	txt_l.text = label_s
	txt_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	txt_l.clip_text = true
	txt_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	txt_l.add_theme_font_size_override("font_size", 11)
	txt_l.add_theme_color_override("font_color", Color.WHITE if is_cur else Color("#cbd5e1"))
	hb.add_child(num_l); hb.add_child(txt_l)
	btn.add_child(hb)
	btn.pressed.connect(func(): history_jump_requested.emit(step_idx))
	_hist_list.add_child(btn)

func _begin_inline_rename(row: HBoxContainer, btn: Button, oid: int, old_name: String) -> void:
	var le := LineEdit.new()
	le.text = old_name
	le.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.visible = false
	row.add_child(le)
	row.move_child(le, 0)
	le.grab_focus()
	le.select_all()
	var committed := [false]
	var commit := func(txt: String):
		if committed[0]: return
		committed[0] = true
		var cleaned := txt.strip_edges()
		if not cleaned.is_empty() and cleaned != old_name:
			object_renamed.emit(oid, cleaned)
		if is_instance_valid(le): le.queue_free()
		if is_instance_valid(btn): btn.visible = true
	le.text_submitted.connect(commit)
	le.focus_exited.connect(func(): if is_instance_valid(le): commit.call(le.text))

func _open_obj_context_menu(oid: int) -> void:
	_ctx_obj_id = oid
	_obj_ctx_menu.clear()
	# Spec 三.3: Multi-select right-click menu is concise (合并 / 打组 / 删除)!
	if _selected_obj_ids.size() >= 2:
		_obj_ctx_menu.add_item("合并选中对象" if _is_zh() else "Merge Selected Objects", 1)
		_obj_ctx_menu.add_item("打组 (Ctrl+G)" if _is_zh() else "Group (Ctrl+G)", 2)
		if _last_objects.size() > _selected_obj_ids.size():
			_obj_ctx_menu.add_separator()
			_obj_ctx_menu.add_item(("删除选中的 %d 个对象" if _is_zh() else "Delete %d Selected Objects") % _selected_obj_ids.size(), 6)
	else:
		_obj_ctx_menu.add_item("从选区分割为新对象 (P)" if _is_zh() else "Split Selection (P)", 3)
		_obj_ctx_menu.add_item("复制选区为局部副本 (Shift+D)" if _is_zh() else "Duplicate Selection (Shift+D)", 4)
		if _last_objects.size() > 1:
			_obj_ctx_menu.add_separator()
			_obj_ctx_menu.add_item("删除对象" if _is_zh() else "Delete Object", 5)
	_obj_ctx_menu.position = Vector2i(get_viewport().get_mouse_position())
	_obj_ctx_menu.popup()

func _make_card_header(title_txt: String) -> Dictionary:
	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 6)
	var dot := PanelContainer.new()
	dot.custom_minimum_size = Vector2(7, 7)
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	dot.add_theme_stylebox_override("panel", ThemeManager.make_box(ThemeManager.COL_ACCENT, Color.TRANSPARENT, 0, 2, 0, 0))
	var lbl := Label.new()
	lbl.text = title_txt
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.add_theme_font_size_override("font_size", 12)
	hdr.add_child(dot)
	hdr.add_child(lbl)
	return {"row": hdr, "label": lbl}

func _build_ui() -> void:
	# Small outer breathing margin so soft card shadows never get hard-clipped by ScrollContainer!
	var pad_wrap := MarginContainer.new()
	pad_wrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pad_wrap.add_theme_constant_override("margin_left", 4)
	pad_wrap.add_theme_constant_override("margin_right", 6)
	pad_wrap.add_theme_constant_override("margin_top", 2)
	pad_wrap.add_theme_constant_override("margin_bottom", 10)
	pad_wrap.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(pad_wrap)

	_stack = VBoxContainer.new()
	_stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stack.add_theme_constant_override("separation", 9)
	_stack.mouse_filter = Control.MOUSE_FILTER_PASS
	pad_wrap.add_child(_stack)

	# ---- CARD 1: Scene Manager ----
	var sc_panel := PanelContainer.new()
	sc_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	ThemeManager.style_card(sc_panel, 10, 9)
	var sc_vb := VBoxContainer.new()
	sc_vb.add_theme_constant_override("separation", 5)
	sc_panel.add_child(sc_vb)

	var sc_h := _make_card_header(_t("editor.scene.title", "场景管理器"))
	_lbl_scene_title = sc_h["label"]
	var sc_hdr: HBoxContainer = sc_h["row"]
	_btn_grp = Button.new(); _btn_grp.text = _t("editor.scene.groupBtn", "打组"); _btn_grp.focus_mode = Control.FOCUS_NONE; ThemeManager.style_micro_btn(_btn_grp)
	_btn_grp.pressed.connect(func():
		if _last_vol_sel_ids.size() >= 2:
			volume_group_requested.emit(_last_vol_sel_ids.duplicate())
		else:
			object_group_requested.emit(_selected_obj_ids)
	)
	_btn_ungrp = Button.new(); _btn_ungrp.text = _t("editor.scene.ungroupBtn", "解组"); _btn_ungrp.focus_mode = Control.FOCUS_NONE; ThemeManager.style_micro_btn(_btn_ungrp)
	_btn_ungrp.pressed.connect(func():
		if _last_vol_mgr != null and _last_vol_sel_id >= 0 and _last_vol_mgr.is_group_id(_last_vol_sel_id):
			volume_ungroup_requested.emit(_last_vol_sel_id)
		elif _selected_obj_group_id >= 0:
			object_ungroup_requested.emit(PackedInt32Array([_selected_obj_group_id]))
		else:
			object_ungroup_requested.emit(_selected_obj_ids)
	)
	_btn_add_vol = Button.new(); _btn_add_vol.text = _t("editor.scene.addVolBtn", "+ 包裹体"); _btn_add_vol.focus_mode = Control.FOCUS_NONE
	_btn_add_vol.add_theme_font_size_override("font_size", 10)
	ThemeManager.style_ctx_btn(_btn_add_vol, true, 6, 7, 2)
	_btn_add_vol.pressed.connect(func():
		var gp := _btn_add_vol.global_position
		_add_vol_menu.position = Vector2i(int(gp.x) - 110, int(gp.y + _btn_add_vol.size.y) + 4)
		_add_vol_menu.popup()
	)
	sc_hdr.add_child(_btn_grp); sc_hdr.add_child(_btn_ungrp); sc_hdr.add_child(_btn_add_vol)
	sc_vb.add_child(sc_hdr)

	var obj_sh := HBoxContainer.new()
	_lbl_obj_head = Label.new()
	_lbl_obj_head.text = _t("editor.scene.objectsHead", "场景物体（Ctrl 多选 · 双击重命名）")
	_lbl_obj_head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_lbl_obj_head.clip_text = true
	_lbl_obj_head.add_theme_font_size_override("font_size", 10)
	_lbl_obj_head.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
	_btn_clr_sel = Button.new(); _btn_clr_sel.text = _t("editor.scene.clearSel", "清除选择"); _btn_clr_sel.focus_mode = Control.FOCUS_NONE; ThemeManager.style_micro_btn(_btn_clr_sel)
	_btn_clr_sel.pressed.connect(func():
		_selected_obj_ids = PackedInt32Array()
		object_selection_cleared.emit()
	)
	_obj_expand_btn = Button.new(); _obj_expand_btn.text = _t("editor.scene.expand", "展开"); _obj_expand_btn.visible = false; _obj_expand_btn.focus_mode = Control.FOCUS_NONE; ThemeManager.style_micro_btn(_obj_expand_btn)
	_obj_expand_btn.pressed.connect(func():
		_obj_expanded = not _obj_expanded
		_update_obj_scroll_height(_last_objects.size() + _last_obj_groups.size())
	)
	obj_sh.add_child(_lbl_obj_head); obj_sh.add_child(_btn_clr_sel); obj_sh.add_child(_obj_expand_btn)
	sc_vb.add_child(obj_sh)

	var obj_box := PanelContainer.new()
	obj_box.add_theme_stylebox_override("panel", ThemeManager.make_box(ThemeManager.COL_SURFACE_SUB, ThemeManager.COL_BORDER, 1, 8, 3, 3))
	_obj_scroll = ScrollContainer.new()
	_obj_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_obj_scroll.custom_minimum_size = Vector2(0, 42)
	_obj_list = VBoxContainer.new(); _obj_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL; _obj_list.add_theme_constant_override("separation", 3)
	# Root drop target: drag an object out of a group onto the container background!
	var obj_root_can := func(_p: Vector2, data: Variant) -> bool:
		return data is Dictionary and String(data.get("kind", "")) == "obj"
	var obj_root_drop := func(_p: Vector2, data: Variant) -> void:
		var did := int(data.get("id", -1))
		if did >= 0:
			if bool(data.get("ctrl_dup", false)):
				object_ctrl_drag_duplicated.emit(PackedInt32Array([did]))
			else:
				object_moved_to_group.emit(did, -1)
	_obj_list.set_drag_forwarding(func(_p): return null, obj_root_can, obj_root_drop)
	_obj_scroll.set_drag_forwarding(func(_p): return null, obj_root_can, obj_root_drop)
	_obj_scroll.add_child(_obj_list)
	obj_box.add_child(_obj_scroll)
	sc_vb.add_child(obj_box)

	var vol_sh := HBoxContainer.new()
	_lbl_vol_head = Label.new()
	_lbl_vol_head.text = _t("editor.scene.volumesHead", "包裹体与遮挡平面（拖拽排序 · 组内布尔）")
	_lbl_vol_head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_lbl_vol_head.clip_text = true
	_lbl_vol_head.add_theme_font_size_override("font_size", 10)
	_lbl_vol_head.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
	_vol_expand_btn = Button.new(); _vol_expand_btn.text = _t("editor.scene.expand", "展开"); _vol_expand_btn.visible = false; _vol_expand_btn.focus_mode = Control.FOCUS_NONE; ThemeManager.style_micro_btn(_vol_expand_btn)
	_vol_expand_btn.pressed.connect(func():
		_vol_expanded = not _vol_expanded
		_update_vol_scroll_height(maxi(1, _last_volumes.size()))
	)
	vol_sh.add_child(_lbl_vol_head); vol_sh.add_child(_vol_expand_btn)
	sc_vb.add_child(vol_sh)

	var vol_box := PanelContainer.new()
	vol_box.add_theme_stylebox_override("panel", ThemeManager.make_box(ThemeManager.COL_SURFACE_SUB, ThemeManager.COL_BORDER, 1, 8, 5, 5))
	_vol_scroll = ScrollContainer.new()
	_vol_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_vol_scroll.custom_minimum_size = Vector2(0, 38)
	_vol_list = VBoxContainer.new(); _vol_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL; _vol_list.add_theme_constant_override("separation", 3)
	var vol_root_can := func(_p: Vector2, data: Variant) -> bool:
		return data is Dictionary and String(data.get("kind", "")) == "vol"
	var vol_root_drop := func(_p: Vector2, data: Variant) -> void:
		var did := int(data.get("id", -1))
		if did >= 0 and _last_vol_mgr != null:
			if bool(data.get("ctrl_dup", false)):
				volume_duplicate_requested.emit(did)
			else:
				volume_move_requested.emit(did, -1, _last_vol_mgr.top_level_order.size())
	_vol_list.set_drag_forwarding(func(_p): return null, vol_root_can, vol_root_drop)
	_vol_scroll.set_drag_forwarding(func(_p): return null, vol_root_can, vol_root_drop)
	_vol_scroll.add_child(_vol_list)
	vol_box.add_child(_vol_scroll)
	sc_vb.add_child(vol_box)
	_stack.add_child(sc_panel)

	# ---- CARD 2: Precision Transform (+Y-up) ----
	var tf_panel := PanelContainer.new()
	tf_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	ThemeManager.style_card(tf_panel, 10, 9)
	var tf_vb := VBoxContainer.new()
	tf_vb.add_theme_constant_override("separation", 5)
	tf_panel.add_child(tf_vb)

	var tf_h := _make_card_header(_t("editor.transform.title", "变换 (+Y 朝上)"))
	_lbl_tf_title = tf_h["label"]
	_tf_target_lbl = Label.new()
	_tf_target_lbl.text = "主场景点云" if _is_zh() else "Main Splat Cloud"
	_tf_target_lbl.add_theme_font_size_override("font_size", 10)
	_tf_target_lbl.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
	(tf_h["row"] as HBoxContainer).add_child(_tf_target_lbl)
	tf_vb.add_child(tf_h["row"])

	_pivot_btn = Button.new()
	_pivot_btn.icon = EditorIcons.get_icon("pivot_edit", 13)
	_pivot_btn.toggle_mode = true
	_pivot_btn.focus_mode = Control.FOCUS_NONE
	_pivot_btn.custom_minimum_size = Vector2(20, 20)
	_pivot_btn.tooltip_text = _t("editor.transform.pivotEditAria", "编辑坐标原点（只移动旋转/缩放轴心，不改变点云位置）")
	ThemeManager.style_ctx_btn(_pivot_btn, false, 5, 2, 2)
	_pivot_btn.toggled.connect(func(on):
		ThemeManager.style_ctx_btn(_pivot_btn, on, 5, 2, 2)
		pivot_edit_toggled.emit(on)
	)

	_scale_lock_btn = Button.new()
	_scale_lock_btn.icon = EditorIcons.get_icon("scale_unlock", 13)
	_scale_lock_btn.toggle_mode = true
	_scale_lock_btn.focus_mode = Control.FOCUS_NONE
	_scale_lock_btn.custom_minimum_size = Vector2(20, 20)
	_scale_lock_btn.tooltip_text = _t("editor.transform.scaleLockAria", "锁定等比例缩放（拖拽或输入任意轴自动等比同步 X/Y/Z）")
	ThemeManager.style_ctx_btn(_scale_lock_btn, false, 5, 2, 2)
	_scale_lock_btn.toggled.connect(func(on):
		_scale_lock_btn.icon = EditorIcons.get_icon("scale_lock" if on else "scale_unlock", 13)
		ThemeManager.style_ctx_btn(_scale_lock_btn, on, 5, 2, 2)
		uniform_scale_toggled.emit(on)
	)

	var pos_res := _add_vec3_row(tf_vb, _t("editor.transform.position", "位置"), 0.0, 0.02, "pos", _pivot_btn)
	_lbl_pos = pos_res["label"]; _pos_f = pos_res["fields"]
	var rot_res := _add_vec3_row(tf_vb, _t("editor.transform.rotation", "旋转"), 0.0, 0.5, "rot", null)
	_lbl_rot = rot_res["label"]; _rot_f = rot_res["fields"]
	var scl_res := _add_vec3_row(tf_vb, _t("editor.transform.scale", "缩放"), 1.0, 0.01, "scl", _scale_lock_btn)
	_lbl_scl = scl_res["label"]; _scl_f = scl_res["fields"]
	_stack.add_child(tf_panel)

	# ---- CARD 3: Inline Camera Raw Color Pro ----
	color_panel = ColorGradePanel.new()
	color_panel.visible = false
	_stack.add_child(color_panel)

	# ---- CARD 4: Collapsible Auto-Grouped History ----
	var h_panel := PanelContainer.new()
	h_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	ThemeManager.style_card(h_panel, 10, 9)
	var h_vb := VBoxContainer.new(); h_vb.add_theme_constant_override("separation", 5)
	h_panel.add_child(h_vb)

	var h_h := _make_card_header(_t("editor.history.title", "历史操作"))
	_lbl_hist_title = h_h["label"]
	_hist_count_lbl = Label.new()
	_hist_count_lbl.text = "0/50"
	_hist_count_lbl.add_theme_font_size_override("font_size", 10)
	_hist_count_lbl.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
	_hist_expand_btn = Button.new(); _hist_expand_btn.text = _t("editor.scene.expand", "展开"); _hist_expand_btn.focus_mode = Control.FOCUS_NONE; ThemeManager.style_micro_btn(_hist_expand_btn)
	_hist_expand_btn.pressed.connect(func():
		_hist_expanded = not _hist_expanded
		_hist_expand_btn.text = ("收起" if _is_zh() else "Collapse") if _hist_expanded else _t("editor.scene.expand", "展开")
		refresh_history(_last_hist_items, _last_hist_cursor)
	)
	(h_h["row"] as HBoxContainer).add_child(_hist_count_lbl)
	(h_h["row"] as HBoxContainer).add_child(_hist_expand_btn)
	h_vb.add_child(h_h["row"])

	var h_box := PanelContainer.new()
	h_box.add_theme_stylebox_override("panel", ThemeManager.make_box(ThemeManager.COL_SURFACE_SUB, ThemeManager.COL_BORDER, 1, 8, 4, 4))
	_hist_list = VBoxContainer.new(); _hist_list.add_theme_constant_override("separation", 2)
	h_box.add_child(_hist_list)
	h_vb.add_child(h_box)
	_stack.add_child(h_panel)

	_add_vol_menu = PopupMenu.new()
	_add_vol_menu.id_pressed.connect(func(id):
		var kinds := ["box", "ellipsoid", "cylinder", "plane"]
		if id >= 0 and id < kinds.size(): volume_add_requested.emit(kinds[id])
	)
	add_child(_add_vol_menu)
	_populate_add_vol_menu()

	_obj_ctx_menu = PopupMenu.new()
	_obj_ctx_menu.id_pressed.connect(func(id):
		match id:
			1: if _selected_obj_ids.size() >= 2: object_merge_requested.emit(_selected_obj_ids.duplicate())
			2: object_group_requested.emit(_selected_obj_ids.duplicate())
			3: object_split_requested.emit()
			4: object_duplicate_requested.emit()
			5: if _ctx_obj_id >= 0: object_deleted.emit(_ctx_obj_id)
			6: if _selected_obj_ids.size() >= 1: objects_delete_requested.emit(_selected_obj_ids.duplicate())
	)
	add_child(_obj_ctx_menu)

	_obj_grp_ctx_menu = PopupMenu.new()
	_obj_grp_ctx_menu.id_pressed.connect(func(id):
		if _ctx_obj_grp_id < 0: return
		match id:
			1: object_ungroup_requested.emit(PackedInt32Array([_ctx_obj_grp_id]))
			2: object_group_deleted.emit(_ctx_obj_grp_id)
	)
	add_child(_obj_grp_ctx_menu)

	_vol_ctx_menu = PopupMenu.new()
	_vol_ctx_menu.id_pressed.connect(func(id):
		if _last_vol_mgr == null: return
		match id:
			1: volume_merge_requested.emit(_last_vol_sel_ids.duplicate())
			2: volume_group_requested.emit(_last_vol_sel_ids.duplicate())
			3: volume_delete_multi_requested.emit(_last_vol_sel_ids.duplicate())
			4: volume_wrap_requested.emit(_ctx_vol_id)
			5: volume_ungroup_requested.emit(_ctx_vol_id)
			6, 7:
				var node := _last_vol_mgr.get_node_by_id(_ctx_vol_id)
				var pid := _last_vol_mgr.get_parent_group_id(node)
				var arr: Array = _last_vol_mgr.get_group(pid)["child_ids"] if pid >= 0 else _last_vol_mgr.top_level_order
				var cur_i := arr.find(_ctx_vol_id)
				if cur_i >= 0:
					var target_i := maxi(0, cur_i - 1) if id == 6 else mini(arr.size(), cur_i + 2)
					volume_move_requested.emit(_ctx_vol_id, pid, target_i)
			8:
				volume_move_requested.emit(_ctx_vol_id, -1, _last_vol_mgr.top_level_order.size())
			9:
				volume_duplicate_requested.emit(_ctx_vol_id)
			10:
				volume_deleted.emit(_ctx_vol_id)
	)
	add_child(_vol_ctx_menu)

func _populate_add_vol_menu() -> void:
	if _add_vol_menu == null: return
	_add_vol_menu.clear()
	_add_vol_menu.add_item(_t("editor.contextMenu.volBox", "+ 创建包裹盒（立方体）"), 0)
	_add_vol_menu.add_item(_t("editor.contextMenu.volEllipsoid", "+ 创建包裹椭球"), 1)
	_add_vol_menu.add_item(_t("editor.contextMenu.volCylinder", "+ 创建包裹柱体（+Y 轴向）"), 2)
	_add_vol_menu.add_item(_t("editor.contextMenu.volPlane", "+ 创建遮挡平面（无限大）"), 3)

func _add_vec3_row(parent: VBoxContainer, tag: String, def_v: float, step_v: float, chan: String, inline_btn: Button) -> Dictionary:
	var row := HBoxContainer.new(); row.add_theme_constant_override("separation", 4)
	var lbl_wrap := HBoxContainer.new()
	lbl_wrap.custom_minimum_size = Vector2(52, 0)
	lbl_wrap.add_theme_constant_override("separation", 2)
	var l := Label.new(); l.text = tag; l.add_theme_font_size_override("font_size", 11); l.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
	lbl_wrap.add_child(l)
	if inline_btn != null:
		lbl_wrap.add_child(inline_btn)
	row.add_child(lbl_wrap)

	var arr: Array[DragFloatField] = []
	var axes := ["X", "Y", "Z"]
	for ax_i in 3:
		var f := DragFloatField.new()
		f.setup(axes[ax_i], def_v, -10000.0, 10000.0, step_v, def_v, 2)
		f.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var c_chan := chan
		var c_axi := ax_i
		f.value_changed.connect(func(_v): _emit_precision_xform(false, c_chan, c_axi))
		f.value_committed.connect(func(_v): _emit_precision_xform(true, c_chan, c_axi))
		row.add_child(f)
		arr.append(f)

	var rst := Button.new(); rst.text = "↺"; rst.custom_minimum_size = Vector2(21, 21); rst.focus_mode = Control.FOCUS_NONE
	rst.add_theme_font_size_override("font_size", 12)
	ThemeManager.style_subtle_icon_btn(rst, 5)
	rst.tooltip_text = "重置" if _is_zh() else "Reset"
	rst.pressed.connect(func(): transform_reset_requested.emit(chan))
	row.add_child(rst)
	parent.add_child(row)
	return {"label": l, "fields": arr}

func _emit_precision_xform(committed: bool, changed_chan: String = "", changed_axis: int = -1) -> void:
	if _syncing_xform: return
	if changed_chan == "scl" and changed_axis >= 0 and _scale_lock_btn != null and _scale_lock_btn.button_pressed:
		var old_v := maxf(0.001, _last_scl_vec[changed_axis])
		var new_v := maxf(0.001, _scl_f[changed_axis].value)
		var ratio := new_v / old_v
		_syncing_xform = true
		for i in 3:
			if i != changed_axis:
				_scl_f[i].set_value_no_signal(clampf(_last_scl_vec[i] * ratio, 0.001, 10000.0))
		_syncing_xform = false
	var p := Vector3(_pos_f[0].value, _pos_f[1].value, _pos_f[2].value)
	var r := Vector3(deg_to_rad(_rot_f[0].value), deg_to_rad(_rot_f[1].value), deg_to_rad(_rot_f[2].value))
	var s := Vector3(maxf(0.001, _scl_f[0].value), maxf(0.001, _scl_f[1].value), maxf(0.001, _scl_f[2].value))
	_last_scl_vec = s
	var b := Basis.from_euler(r)
	b = Basis(b.x * s.x, b.y * s.y, b.z * s.z)
	precision_transform_changed.emit(Transform3D(b, p), committed)

func refresh_i18n() -> void:
	if _lbl_scene_title != null: _lbl_scene_title.text = _t("editor.scene.title", "场景管理器")
	if _btn_grp != null: _btn_grp.text = _t("editor.scene.groupBtn", "打组")
	if _btn_ungrp != null: _btn_ungrp.text = _t("editor.scene.ungroupBtn", "解组")
	if _btn_add_vol != null: _btn_add_vol.text = _t("editor.scene.addVolBtn", "+ 包裹体")
	if _lbl_obj_head != null: _lbl_obj_head.text = _t("editor.scene.objectsHead", "场景物体（Ctrl 多选 · 双击重命名）")
	if _btn_clr_sel != null: _btn_clr_sel.text = _t("editor.scene.clearSel", "清除选择")
	if _lbl_vol_head != null: _lbl_vol_head.text = _t("editor.scene.volumesHead", "包裹体与遮挡平面（拖拽排序 · 组内布尔）")
	if _lbl_tf_title != null: _lbl_tf_title.text = _t("editor.transform.title", "变换 (+Y 朝上)")
	if _lbl_pos != null: _lbl_pos.text = _t("editor.transform.position", "位置")
	if _lbl_rot != null: _lbl_rot.text = _t("editor.transform.rotation", "旋转")
	if _lbl_scl != null: _lbl_scl.text = _t("editor.transform.scale", "缩放")
	if _lbl_hist_title != null: _lbl_hist_title.text = _t("editor.history.title", "历史操作")
	if _tf_target_lbl != null: _tf_target_lbl.text = "主场景点云" if _is_zh() else "Main Splat Cloud"
	if _hist_expand_btn != null: _hist_expand_btn.text = ("收起" if _is_zh() else "Collapse") if _hist_expanded else _t("editor.scene.expand", "展开")
	_populate_add_vol_menu()
	refresh_objects(_last_objects, _selected_obj_id)
	refresh_volumes(_last_volumes, _last_vol_sel_id, _last_vol_mgr)
	refresh_history(_last_hist_items, _last_hist_cursor)

func _fmt_count(n: int) -> String:
	if n >= 1000000: return "%.2fM" % (float(n) / 1e6)
	if n >= 1000: return "%.1fk" % (float(n) / 1e3)
	return str(n)
