class_name EditorMenuBar
extends PanelContainer

## V1.9 -> V2.0 Top-Left Floating Menu Capsule + 2nd/3rd-Level Cascading Submenus:
## [ 文件 | 编辑 | 选择 | 渲染 | 高级选项 ]  |  [ 覆盖保存 ] [ 另存为 ]
## Houses ALL V1.9 menu entries + ALL post-V1.9 optimization switches/knobs inside `高级选项`:
##   - 性能与显示辅助 (边角框 / 无限网格)
##   - 帧率上限与垂直同步 (VSync: 关闭 / 开启 / 自适应 / 低延迟 + FPS 上限预设与自定义 + 屏幕刷新率检测)
##   - 渲染与性能内核 ▸ (3rd-level: SH0-3, Min Splat Size, 32-bit/16-bit Sort, Radial Sort,
##                       Sort Backend, Static Cache, Chunk Cull, Hi-Z Occlusion Cull, Stochastic OIT,
##                       Overdraw Heatmap, Emergency Safe Mode)
##   - 工具高级选项 ▸ (3rd-level: Footprint/整高斯选区, 3D语义无感/视角数/模型卡片, L2 补洞模型)
##   - 性能监控显示设置 ▸ (3rd-level: 右下角 Perf HUD 可勾字段 + 恢复默认)
##   - 视角与坐标高级工具 + 帮助与关于

signal action_triggered(action_name: String, payload: Variant)
signal frame_pacing_changed(vsync_mode: int, max_fps: int)
signal render_option_changed(key: String, value: Variant)
signal perf_fields_changed(fields: Dictionary)
signal tooltip_settings_changed()
signal theme_toggle_requested()
signal language_selected(lang_code: String)

var _i18n: I18nManager
var _prefs: EditorPrefs
var _popup_layer: Control
var _dismiss_catcher: Control

var _open_menu: String = ""
var _open_sub: String = ""
var _menu_btns: Dictionary = {} # key -> Button
var _menu_popups: Dictionary = {} # key -> PanelContainer
var _sub_popups: Dictionary = {} # sub_key -> PanelContainer
var _sub_triggers: Dictionary = {} # sub_key -> Button
var _btn_save_overwrite: Button
var _btn_save_as: Button

# Dynamic state widgets inside Advanced Menu
var _chk_bounds: CheckBox
var _chk_grid: CheckBox
var _fps_mode_adaptive_btn: Button
var _fps_mode_custom_btn: Button
var _fps_custom_row: HBoxContainer
var _fps_custom_field: DragFloatField
var _fps_hz_lbl: Label
var _sh_btns: Array[Button] = []
var _minsz_preset_btns: Dictionary = {}
var _minsz_field: DragFloatField
var _chk_32bit: CheckBox
var _chk_radial: CheckBox
var _backend_btns: Array[Button] = []
var _chk_static_cache: CheckBox
var _chk_chunk_cull: CheckBox
var _chk_hiz_cull: CheckBox
var _stoch_btns: Array[Button] = []
var _chk_overdraw: CheckBox
var _chk_footprint: CheckBox
var _chk_silent_3d: CheckBox
var _sem_view_btns: Dictionary = {}
var _ai_models_box: VBoxContainer
var _ai_models_payload: Dictionary = {}
var _perf_chks: Dictionary = {}
var _tip_region_chks: Dictionary = {}
var _tip_delay_btns: Dictionary = {}
var _tip_delay_field: DragFloatField
var _hist_cap_btns: Dictionary = {}
var _safe_mode_blocked_btns: Array[Button] = []
var _is_safe_mode: bool = false
var _downloading_model_id: String = ""
var _downloading_model_pct: int = 0
var _btn_undo_item: Button
var _btn_redo_item: Button

func setup(popup_layer: Control, i18n_mgr: I18nManager, prefs: EditorPrefs) -> void:
	_popup_layer = popup_layer
	_i18n = i18n_mgr
	_prefs = prefs
	_build_bar()
	_build_all_popups()
	sync_from_prefs()

func _t(key: String, fb: String) -> String:
	return _i18n.t(key, {}, fb) if _i18n != null else fb

func _is_zh() -> bool:
	return _i18n == null or _i18n.current_lang == "zh-CN"

func _build_bar() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	ThemeManager.style_pill_bar(self, 7, 4)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 3)
	add_child(row)

	var menus := [
		["file",     "editor.menu.file",     "文件"],
		["edit",     "editor.menu.edit",     "编辑"],
		["select",   "editor.menu.select",   "选择"],
		["render",   "editor.menu.render",   "渲染"],
		["advanced", "editor.menu.advanced", "高级选项"],
	]
	for m in menus:
		var key: String = m[0]
		var b := Button.new()
		b.text = _t(m[1], m[2])
		b.focus_mode = Control.FOCUS_NONE
		ThemeManager.style_ghost_btn(b, 7, 9, 4)
		b.pressed.connect(func(): toggle_menu(key))
		row.add_child(b)
		_menu_btns[key] = b

	var sep := VSeparator.new()
	sep.custom_minimum_size = Vector2(6, 18)
	row.add_child(sep)

	_btn_save_overwrite = Button.new()
	_btn_save_overwrite.text = _t("editor.menu.saveOverwriteShort", "覆盖保存")
	_btn_save_overwrite.focus_mode = Control.FOCUS_NONE
	ThemeManager.style_save_overwrite_pill(_btn_save_overwrite)
	_btn_save_overwrite.pressed.connect(func(): close_all(); action_triggered.emit("modal_save_overwrite", null))
	row.add_child(_btn_save_overwrite)

	_btn_save_as = Button.new()
	_btn_save_as.text = _t("editor.menu.saveAsShort", "另存为")
	_btn_save_as.focus_mode = Control.FOCUS_NONE
	ThemeManager.style_save_as_pill(_btn_save_as)
	_btn_save_as.pressed.connect(func(): close_all(); action_triggered.emit("modal_save_as", null))
	row.add_child(_btn_save_as)

func _build_all_popups() -> void:
	if _popup_layer == null:
		return
	if _dismiss_catcher != null:
		_dismiss_catcher.queue_free()
	for p in _menu_popups.values():
		if is_instance_valid(p): p.queue_free()
	for p in _sub_popups.values():
		if is_instance_valid(p): p.queue_free()
	_menu_popups.clear()
	_sub_popups.clear()
	_sub_triggers.clear()
	_open_menu = ""
	_open_sub = ""
	_fps_mode_adaptive_btn = null
	_fps_mode_custom_btn = null
	_fps_custom_row = null
	_sh_btns.clear()
	_minsz_preset_btns.clear()
	_backend_btns.clear()
	_stoch_btns.clear()
	_sem_view_btns.clear()
	_perf_chks.clear()
	_tip_region_chks.clear()
	_tip_delay_btns.clear()
	_hist_cap_btns.clear()
	_safe_mode_blocked_btns.clear()

	_dismiss_catcher = Control.new()
	_dismiss_catcher.set_anchors_preset(Control.PRESET_FULL_RECT)
	_dismiss_catcher.visible = false
	_dismiss_catcher.mouse_filter = Control.MOUSE_FILTER_STOP
	_dismiss_catcher.gui_input.connect(func(ev):
		if ev is InputEventMouseButton and ev.pressed:
			close_all()
	)
	_popup_layer.add_child(_dismiss_catcher)

	# 1. File menu
	var f_pop := _make_popup_panel(252)
	var f_vb := f_pop.get_child(0) as VBoxContainer
	_add_menu_action(f_vb, "打开高斯资产…" if _is_zh() else "Open Splat Asset…", "Ctrl+O", "open_asset")
	_add_menu_action(f_vb, "加载编辑配方 (.json)…" if _is_zh() else "Load Recipe (.json)…", "", "load_recipe")
	f_vb.add_child(HSeparator.new())
	_add_menu_action(f_vb, _t("editor.menu.saveOverwrite", "覆盖保存（无损工作流）"), "Ctrl+S", "modal_save_overwrite")
	_add_menu_action(f_vb, _t("editor.menu.saveAs", "另存为导出到文件夹…"), "Ctrl+Shift+S", "modal_save_as")
	f_vb.add_child(HSeparator.new())
	_add_menu_action(f_vb, _t("editor.menu.cancelClose", "返回工作台"), "Esc", "return_workstation")
	_menu_popups["file"] = f_pop

	# 2. Edit menu
	var e_pop := _make_popup_panel(244)
	var e_vb := e_pop.get_child(0) as VBoxContainer
	_btn_undo_item = _add_menu_action(e_vb, _t("editor.menu.undo", "↶ 撤回上一步"), "Ctrl+Z", "undo")
	_btn_redo_item = _add_menu_action(e_vb, _t("editor.menu.redo", "↷ 重做"), "Ctrl+Shift+Z", "redo")
	e_vb.add_child(HSeparator.new())
	_safe_mode_blocked_btns.append(_add_menu_action(e_vb, _t("editor.menu.autoAlign", "⊞ 自动对齐 (+Y 朝上)"), "A", "select_tool", "auto_align"))
	_safe_mode_blocked_btns.append(_add_menu_action(e_vb, _t("editor.menu.verticalAlign", "┃ 垂线摆正"), "U", "select_tool", "vertical_align"))
	_safe_mode_blocked_btns.append(_add_menu_action(e_vb, _t("editor.menu.groundAlign", "⊿ 平面摆正"), "L", "select_tool", "plane_align"))
	e_vb.add_child(HSeparator.new())
	_safe_mode_blocked_btns.append(_add_menu_action(e_vb, _t("editor.menu.scaleCalib", "📐 比例尺校准"), "Shift+T", "select_tool", "scale_cal"))
	_safe_mode_blocked_btns.append(_add_menu_action(e_vb, _t("editor.menu.smartMeasure", "📏 智能测量笔"), "T", "select_tool", "measure"))
	_menu_popups["edit"] = e_pop

	# 3. Select menu
	var s_pop := _make_popup_panel(252)
	var s_vb := s_pop.get_child(0) as VBoxContainer
	_add_menu_action(s_vb, _t("editor.menu.selAll", "全选"), "Ctrl+A", "select_all")
	_add_menu_action(s_vb, _t("editor.menu.selNone", "取消选择"), "Ctrl+D", "clear_selection")
	_add_menu_action(s_vb, _t("editor.menu.selInvert", "反选"), "Ctrl+I", "invert_selection")
	s_vb.add_child(HSeparator.new())
	_add_menu_action(s_vb, _t("editor.menu.selIsolate", "隔离显示（仅显示选中点）"), "Shift+I", "toggle_isolate")
	_add_menu_action(s_vb, _t("editor.menu.selHide", "临时隐藏选中点"), "H", "hide_selected")
	_add_menu_action(s_vb, _t("editor.menu.selShowAll", "全部显示"), "Alt+H", "unhide_all")
	s_vb.add_child(HSeparator.new())
	_add_menu_action(s_vb, _t("editor.menu.selSplit", "分割为独立对象"), "P", "split_selection_object")
	_add_menu_action(s_vb, _t("editor.menu.selDup", "复制为局部副本"), "Shift+D", "duplicate_selection_object")
	_add_menu_action(s_vb, _t("editor.menu.selDelete", "软删除选中点"), "Del", "soft_delete", null, true)
	_menu_popups["select"] = s_pop

	# 4. Render menu (clean V1.9 exact items; post-V1.9 kernel knobs live in Advanced!)
	var r_pop := _make_popup_panel(256)
	var r_vb := r_pop.get_child(0) as VBoxContainer
	_add_menu_action(r_vb, _t("editor.menu.exportView", "导出当前视图图片…"), "F12", "modal_export_image")
	r_vb.add_child(HSeparator.new())
	_add_menu_action(r_vb, _t("editor.menu.toggleGrid", "切换无限地面网格 (+Y 朝上)"), "G", "toggle_grid")
	_add_menu_action(r_vb, _t("editor.menu.toggleBounds", "切换模型边界边角框"), "B", "toggle_bounds_box")
	_add_menu_action(r_vb, _t("editor.menu.fitView", "聚焦居中主体"), "Space", "focus_center")
	_menu_popups["render"] = r_pop

	# 5. Advanced menu (wide floating panel with FPS/VSync + 3 cascading 3rd-level submenus!)
	var a_pop := _make_popup_panel(336)
	var a_vb := a_pop.get_child(0) as VBoxContainer

	_add_sec_title(a_vb, _t("editor.menu.secPerfDisplay", "性能与显示辅助"))
	_chk_bounds = _add_check_item(a_vb, _t("editor.menu.showBoundsTitle", "显示高斯模型边角框"), _t("editor.menu.showBoundsDesc", "在模型三维边界八角显示细框指示范围 (B)"))
	_chk_bounds.toggled.connect(func(on): action_triggered.emit("set_bounds_box", on))
	_chk_grid = _add_check_item(a_vb, _t("editor.menu.showGridTitle", "显示无限延伸地面网格"), _t("editor.menu.showGridDesc", "在 Y=0 平面显示抗锯齿无限地面参考网格 (G)"))
	_chk_grid.toggled.connect(func(on): action_triggered.emit("set_grid", on))

	a_vb.add_child(HSeparator.new())

	# Streamlined Frame Rate Section: Adaptive (Default) vs Custom FPS + Live Monitor Hz Badge
	var hz := _prefs.get_monitor_refresh_hz() if _prefs != null else 60
	var fp_head := HBoxContainer.new()
	var fp_title := Label.new()
	fp_title.text = "帧率设置" if _is_zh() else "Frame Rate"
	fp_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fp_title.add_theme_font_size_override("font_size", 10)
	fp_title.add_theme_color_override("font_color", Color(0.58, 0.64, 0.72, 0.82))
	_fps_hz_lbl = Label.new()
	_fps_hz_lbl.text = ("屏幕 %d Hz" if _is_zh() else "%d Hz Display") % hz
	_fps_hz_lbl.add_theme_font_size_override("font_size", 10)
	_fps_hz_lbl.add_theme_color_override("font_color", Color("#fb923c"))
	fp_head.add_child(fp_title)
	fp_head.add_child(_fps_hz_lbl)
	a_vb.add_child(fp_head)

	var mode_row := HBoxContainer.new()
	mode_row.add_theme_constant_override("separation", 6)

	_fps_mode_adaptive_btn = Button.new()
	_fps_mode_adaptive_btn.text = "自适应" if _is_zh() else "Adaptive"
	_fps_mode_adaptive_btn.tooltip_text = ("自动匹配当前屏幕刷新率（%d Hz），流畅无撕裂且降低 GPU 功耗" % hz) if _is_zh() else ("Automatically adapts to display refresh rate (%d Hz)" % hz)
	_fps_mode_adaptive_btn.toggle_mode = true
	_fps_mode_adaptive_btn.focus_mode = Control.FOCUS_NONE
	_fps_mode_adaptive_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_fps_mode_adaptive_btn.add_theme_font_size_override("font_size", 11)
	_fps_mode_adaptive_btn.pressed.connect(func():
		if _prefs != null:
			_prefs.fps_mode = "adaptive"
			_prefs.vsync_mode = DisplayServer.VSYNC_ADAPTIVE
			_prefs.max_fps = 0
			_prefs.apply_frame_pacing()
			_prefs.save_to_disk()
			_sync_frame_pacing_ui()
			if _menu_popups.has("advanced"):
				(_menu_popups["advanced"] as PanelContainer).call_deferred("reset_size")
			frame_pacing_changed.emit(_prefs.vsync_mode, _prefs.max_fps)
	)
	mode_row.add_child(_fps_mode_adaptive_btn)

	_fps_mode_custom_btn = Button.new()
	_fps_mode_custom_btn.text = "自定义帧率" if _is_zh() else "Custom FPS"
	_fps_mode_custom_btn.tooltip_text = "手动设定目标帧率上限（输入 0 表示不限制帧率）" if _is_zh() else "Set a custom target FPS cap (0 = unlimited)"
	_fps_mode_custom_btn.toggle_mode = true
	_fps_mode_custom_btn.focus_mode = Control.FOCUS_NONE
	_fps_mode_custom_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_fps_mode_custom_btn.add_theme_font_size_override("font_size", 11)
	_fps_mode_custom_btn.pressed.connect(func():
		if _prefs != null:
			_prefs.fps_mode = "custom"
			_prefs.vsync_mode = DisplayServer.VSYNC_DISABLED
			_prefs.max_fps = _prefs.custom_fps
			_prefs.apply_frame_pacing()
			_prefs.save_to_disk()
			_sync_frame_pacing_ui()
			if _menu_popups.has("advanced"):
				(_menu_popups["advanced"] as PanelContainer).call_deferred("reset_size")
			frame_pacing_changed.emit(_prefs.vsync_mode, _prefs.max_fps)
	)
	mode_row.add_child(_fps_mode_custom_btn)
	a_vb.add_child(mode_row)

	_fps_custom_row = HBoxContainer.new()
	_fps_custom_row.add_theme_constant_override("separation", 6)
	var cust_lbl := Label.new()
	cust_lbl.text = "目标帧率上限 (0=不限):" if _is_zh() else "Target FPS Cap (0=Unlimited):"
	cust_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cust_lbl.add_theme_font_size_override("font_size", 11)
	cust_lbl.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
	_fps_custom_field = DragFloatField.new()
	_fps_custom_field.setup("", 120.0, 0.0, 500.0, 1.0, 120.0, 0, " FPS")
	_fps_custom_field.custom_minimum_size = Vector2(92, 24)
	_fps_custom_field.value_committed.connect(func(v):
		if _prefs != null:
			var iv := clampi(int(round(v)), 0, 500)
			_prefs.fps_mode = "custom"
			_prefs.custom_fps = iv
			_prefs.vsync_mode = DisplayServer.VSYNC_DISABLED
			_prefs.max_fps = iv
			_prefs.apply_frame_pacing()
			_prefs.save_to_disk()
			_sync_frame_pacing_ui()
			frame_pacing_changed.emit(_prefs.vsync_mode, _prefs.max_fps)
	)
	_fps_custom_row.add_child(cust_lbl)
	_fps_custom_row.add_child(_fps_custom_field)
	a_vb.add_child(_fps_custom_row)

	a_vb.add_child(HSeparator.new())
	_add_sec_title(a_vb, "撤销历史步数上限" if _is_zh() else "Undo History Step Limit")
	var hcap_row := HBoxContainer.new()
	hcap_row.add_theme_constant_override("separation", 4)
	for hcap in [30, 50, 100, 200]:
		var hb_btn := Button.new()
		hb_btn.text = "%d 步" % hcap if _is_zh() else str(hcap)
		hb_btn.toggle_mode = true
		hb_btn.focus_mode = Control.FOCUS_NONE
		hb_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		hb_btn.add_theme_font_size_override("font_size", 11)
		hb_btn.tooltip_text = ("保留最近 %d 步可撤销操作（超出自动滚动覆盖）" % hcap) if _is_zh() else ("Keep up to %d undo steps" % hcap)
		var hv: int = hcap
		hb_btn.pressed.connect(func():
			if _prefs != null:
				_prefs.max_history_steps = hv
				_prefs.save_to_disk()
			_sync_history_cap_ui()
			render_option_changed.emit("max_history_steps", hv)
		)
		hcap_row.add_child(hb_btn)
		_hist_cap_btns[hcap] = hb_btn
	a_vb.add_child(hcap_row)

	a_vb.add_child(HSeparator.new())
	_add_sec_title(a_vb, _t("editor.menu.secToolMonitor", "渲染内核与工具三级设置"))

	# 3rd-level triggers
	_add_sub_trigger(a_vb, "render_kernel", "渲染与性能内核选项 (SH / 剔除 / 排序)" if _is_zh() else "Render & Performance Kernel (SH / Cull / Sort)")
	_add_sub_trigger(a_vb, "tool_adv", _t("editor.menu.toolAdvOptions", "工具高级选项"))
	_add_sub_trigger(a_vb, "perf_hud", _t("editor.menu.perfHudSettings", "性能监控显示设置"))
	_add_sub_trigger(a_vb, "tooltip_settings", _t("editor.menu.tooltipSettings", "提示讲解设置"))

	a_vb.add_child(HSeparator.new())
	_add_sec_title(a_vb, _t("editor.menu.secCamCoord", "视角与坐标高级工具"))
	_add_menu_action(a_vb, _t("editor.menu.toggleProj", "切换透视 / 正交相机"), "N", "toggle_ortho")
	_add_menu_action(a_vb, _t("editor.menu.toggleCamMode", "切换轨道 / 漫游摄像机"), "V", "toggle_camera_mode")
	_safe_mode_blocked_btns.append(_add_menu_action(a_vb, _t("editor.menu.opencvZup", "一键翻转 OpenCV (-Y) → +Y 朝上"), "", "opencv_flip"))

	a_vb.add_child(HSeparator.new())
	_add_sec_title(a_vb, _t("editor.menu.secHelpAbout", "帮助与关于"))
	_add_menu_action(a_vb, _t("editor.menu.showShortcuts", "快捷键一览表"), "", "modal_shortcuts")
	_add_menu_action(a_vb, _t("editor.menu.showCredits", "开源鸣谢与关于"), "", "modal_credits")

	_menu_popups["advanced"] = a_pop

	# Build the four 3rd-level cascading submenus
	_build_sub_render_kernel()
	_build_sub_tool_adv()
	_build_sub_perf_hud()
	_build_sub_tooltip_settings()
	set_safe_mode(_is_safe_mode)

func _build_sub_render_kernel() -> void:
	var pop := _make_popup_panel(336)
	var vb := pop.get_child(0) as VBoxContainer

	_add_sec_title(vb, "实时球谐阶数 (SH0–SH3)" if _is_zh() else "Spherical Harmonics Degree (SH0-SH3)")
	var sh_row := HBoxContainer.new()
	sh_row.add_theme_constant_override("separation", 4)
	for deg in 4:
		var b := Button.new()
		b.text = "SH%d" % deg
		b.toggle_mode = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var d_val: int = deg
		b.pressed.connect(func():
			if _prefs != null: _prefs.sh_degree = d_val; _prefs.save_to_disk()
			_sync_render_kernel_ui()
			render_option_changed.emit("sh_degree", d_val)
		)
		sh_row.add_child(b)
		_sh_btns.append(b)
	vb.add_child(sh_row)

	vb.add_child(HSeparator.new())
	_add_sec_title(vb, "微点平滑剔除阈值 (Min Splat Size)" if _is_zh() else "Min Splat Size Smooth Fade (px)")
	var ms_row := HBoxContainer.new()
	ms_row.add_theme_constant_override("separation", 4)
	for pair in [[0.0, "0px 全量" if _is_zh() else "0px All"], [0.8, "0.8px 默认" if _is_zh() else "0.8px Def"], [2.0, "2.0px 极速" if _is_zh() else "2.0px Fast"]]:
		var b := Button.new()
		b.text = pair[1]
		b.toggle_mode = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", 11)
		var v_px: float = pair[0]
		b.pressed.connect(func():
			if _prefs != null: _prefs.min_splat_size = v_px; _prefs.save_to_disk()
			_sync_render_kernel_ui()
			render_option_changed.emit("min_splat_size", v_px)
		)
		ms_row.add_child(b)
		_minsz_preset_btns[v_px] = b
	vb.add_child(ms_row)

	_minsz_field = DragFloatField.new()
	_minsz_field.setup("精确" if _is_zh() else "Fine", 0.8, 0.0, 6.0, 0.05, 0.8, 2, " px")
	_minsz_field.value_changed.connect(func(v):
		if _prefs != null: _prefs.min_splat_size = v
		render_option_changed.emit("min_splat_size", v)
	)
	_minsz_field.value_committed.connect(func(v):
		if _prefs != null: _prefs.min_splat_size = v; _prefs.save_to_disk()
		_sync_render_kernel_ui()
	)
	vb.add_child(_minsz_field)

	vb.add_child(HSeparator.new())
	_add_sec_title(vb, "深度排序与 GPU 后端" if _is_zh() else "Depth Sorting & GPU Backend")
	_chk_32bit = _add_check_item(vb, "32-bit 精确浮点深度排序 (零闪烁默认)" if _is_zh() else "32-bit Exact Float Sort Key (Zero-Flicker)", "关闭后切为 16-bit 对数键 (2-pass)" if _is_zh() else "Off = 16-bit log depth (2-pass)")
	_chk_32bit.toggled.connect(func(on):
		if _prefs != null: _prefs.use_32bit_key = on; _prefs.save_to_disk()
		render_option_changed.emit("use_32bit_key", on)
	)
	_chk_radial = _add_check_item(vb, "径向欧氏距离排序 (Radial Sort)" if _is_zh() else "Radial Euclidean Depth Sort", "消除转动视角时的前后遮挡跳变" if _is_zh() else "Prevents view-rotation pop transitions")
	_chk_radial.toggled.connect(func(on):
		if _prefs != null: _prefs.radial_sort = on; _prefs.save_to_disk()
		render_option_changed.emit("radial_sort", on)
	)

	var bk_row := HBoxContainer.new()
	bk_row.add_theme_constant_override("separation", 4)
	for pair in [[0, "自动" if _is_zh() else "Auto"], [2, "Ballot"], [1, "Mask"]]:
		var b := Button.new()
		b.text = pair[1]
		b.toggle_mode = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", 11)
		var bk: int = pair[0]
		b.pressed.connect(func():
			if _prefs != null: _prefs.sort_backend = bk; _prefs.save_to_disk()
			_sync_render_kernel_ui()
			render_option_changed.emit("sort_backend", bk)
		)
		bk_row.add_child(b)
		_backend_btns.append(b)
	vb.add_child(bk_row)

	vb.add_child(HSeparator.new())
	_add_sec_title(vb, "剔除、遮挡与加速管线" if _is_zh() else "Culling, Occlusion & Cache Acceleration")
	_chk_static_cache = _add_check_item(vb, "静态帧两级脏缓存 (静止零排序)" if _is_zh() else "Static Frame Dirty Cache (Tier 1a)", "相机与编辑静止时跳过预处理与排序，极大降低功耗" if _is_zh() else "Skips preprocess/sort/draw when static")
	_chk_static_cache.toggled.connect(func(on):
		if _prefs != null: _prefs.static_cache = on; _prefs.save_to_disk()
		render_option_changed.emit("static_cache", on)
	)
	_chk_chunk_cull = _add_check_item(vb, "256 点分块粗视锥剔除 (Chunk Cull)" if _is_zh() else "256-Splat Coarse Chunk Cull", "视锥外点云块直接整块跳过" if _is_zh() else "Skips off-frustum 256-splat chunks")
	_chk_chunk_cull.toggled.connect(func(on):
		if _prefs != null: _prefs.chunk_cull = on; _prefs.save_to_disk()
		render_option_changed.emit("chunk_cull", on)
	)
	_chk_hiz_cull = _add_check_item(vb, "Hi-Z 时序遮挡剔除 (室内/高密度加速)" if _is_zh() else "Hi-Z Temporal Occlusion Cull (Indoor/Dense)", "剔除墙后不可见高斯，高遮挡场景最高提速 +84%" if _is_zh() else "Culls occluded back-wall splats (+84% indoor)")
	_chk_hiz_cull.toggled.connect(func(on):
		if _prefs != null: _prefs.hiz_cull = on; _prefs.save_to_disk()
		render_option_changed.emit("hiz_cull", on)
	)

	var st_lbl := Label.new()
	st_lbl.text = "随机透明加速 (Stochastic OIT):" if _is_zh() else "Stochastic OIT Mode:"
	st_lbl.add_theme_font_size_override("font_size", 11)
	st_lbl.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
	vb.add_child(st_lbl)
	var st_row := HBoxContainer.new()
	st_row.add_theme_constant_override("separation", 4)
	for pair in [[0, "关闭(精确)" if _is_zh() else "Off"], [1, "拖动自动" if _is_zh() else "Auto"], [2, "始终" if _is_zh() else "Always"]]:
		var b := Button.new()
		b.text = pair[1]
		b.toggle_mode = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", 11)
		var sm: int = pair[0]
		b.pressed.connect(func():
			if _prefs != null: _prefs.stochastic_mode = sm; _prefs.save_to_disk()
			_sync_render_kernel_ui()
			render_option_changed.emit("stochastic_mode", sm)
		)
		st_row.add_child(b)
		_stoch_btns.append(b)
	vb.add_child(st_row)

	vb.add_child(HSeparator.new())
	_add_sec_title(vb, "诊断视图与应急安全模式" if _is_zh() else "Diagnostics & Emergency Safe Mode")
	_chk_overdraw = _add_check_item(vb, "过绘制热力图 (Overdraw 1x–1024x)" if _is_zh() else "GPU Overdraw Heatmap (1x-1024x)", "免排序实时查看高斯叠加过绘制热点" if _is_zh() else "Inspect real-time Gaussian overdraw density")
	_chk_overdraw.toggled.connect(func(on):
		render_option_changed.emit("overdraw", on)
	)
	_add_menu_action(vb, "⚠ 进入紧急性能安全模式 (硬件中心点+SH0)" if _is_zh() else "⚠ Enter Emergency Safe Mode (POINT_LIST+SH0)", "", "enter_safe", null, true)

	_sub_popups["render_kernel"] = pop

func _build_sub_tool_adv() -> void:
	var pop := _make_popup_panel(324)
	var vb := pop.get_child(0) as VBoxContainer

	_add_sec_title(vb, "选区高级选项" if _is_zh() else "Selection Advanced Options")
	_chk_footprint = _add_check_item(vb, "包含整高斯 / Footprint 投影半径选区" if _is_zh() else "Footprint-Aware 2D Selection (1.5x)", "开启后 2D 框选/椭圆/套索/画笔按高斯屏幕投影椭圆覆盖判定" if _is_zh() else "Matches splats whose 2D ellipse overlaps the selection")
	_chk_footprint.toggled.connect(func(on):
		var sc := 1.5 if on else 0.0
		if _prefs != null: _prefs.footprint_scale = sc; _prefs.save_to_disk()
		render_option_changed.emit("footprint_scale", sc)
	)

	vb.add_child(HSeparator.new())
	_add_sec_title(vb, _t("editor.menu.secSemantic3dAdv", "3D 语义分割高级选项"))
	_chk_silent_3d = _add_check_item(vb, _t("editor.menu.silent3dTitle", "3D 语义无感选择"), _t("editor.menu.silent3dDesc", "后台离屏截图识别，不抢占主视口画面"))
	_chk_silent_3d.toggled.connect(func(on):
		if _prefs != null: _prefs.semantic_silent_3d = on; _prefs.save_to_disk()
	)

	var vl := Label.new()
	vl.text = _t("editor.menu.semanticViewsLabel", "3D 语义采样视角数")
	vl.add_theme_font_size_override("font_size", 11)
	vl.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
	vb.add_child(vl)
	var vrow := HBoxContainer.new()
	vrow.add_theme_constant_override("separation", 4)
	for pair in [[4, _t("editor.menu.viewsFast4", "极速 4")], [6, _t("editor.menu.viewsBal6", "均衡 6")], [8, _t("editor.menu.viewsFine8", "精细 8")], [12, _t("editor.menu.viewsUltra12", "极致 12")]]:
		var b := Button.new()
		b.text = pair[1]
		b.toggle_mode = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", 11)
		var vc: int = pair[0]
		b.pressed.connect(func():
			if _prefs != null: _prefs.semantic_views_3d = vc; _prefs.save_to_disk()
			_sync_tool_adv_ui()
		)
		vrow.add_child(b)
		_sem_view_btns[vc] = b
	vb.add_child(vrow)

	vb.add_child(HSeparator.new())
	_add_sec_title(vb, _t("editor.menu.semanticModelsLabel", "本地离线 AI 模型 (DirectML GPU)"))
	_ai_models_box = VBoxContainer.new()
	_ai_models_box.add_theme_constant_override("separation", 5)
	vb.add_child(_ai_models_box)
	_rebuild_ai_model_cards()

	var open_m := Button.new()
	open_m.text = "打开离线模型文件夹…" if _is_zh() else "Open Offline Models Folder…"
	open_m.focus_mode = Control.FOCUS_NONE
	open_m.add_theme_font_size_override("font_size", 11)
	ThemeManager.style_ctx_btn(open_m, false, 6, 8, 4)
	open_m.pressed.connect(func(): close_all(); action_triggered.emit("open_models_dir", null))
	vb.add_child(open_m)

	_sub_popups["tool_adv"] = pop

func _build_sub_perf_hud() -> void:
	var pop := _make_popup_panel(268)
	var vb := pop.get_child(0) as VBoxContainer

	_add_sec_title(vb, _t("editor.menu.secPerfFields", "右下角参数显示项（全量 GB 单位）"))
	var defs := [
		["fps",          "实时帧率 (FPS)" if _is_zh() else "Live FPS"],
		["frameMs",      "单帧耗时 (ms)" if _is_zh() else "Frame Time (ms)"],
		["gpuPct",       "GPU 利用率 (%)" if _is_zh() else "GPU Utilization (%)"],
		["vram",         "专用显存占用 (VRAM GB)" if _is_zh() else "Dedicated VRAM (GB)"],
		["gpuShared",    "共享 GPU 内存 (GB)" if _is_zh() else "Shared GPU Memory (GB)"],
		["gpuTempPower", "GPU 温度 / 功耗 (°C · W)" if _is_zh() else "GPU Temp / Power (°C · W)"],
		["gpuName",      "显卡型号" if _is_zh() else "GPU Adapter Name"],
		["vramDetail",   "高斯显存分项 (几何/SH/排序)" if _is_zh() else "Gaussian VRAM Breakdown"],
		["cpuPct",       "CPU 利用率 (%)" if _is_zh() else "CPU Utilization (%)"],
		["ram",          "系统内存占用 (RAM GB)" if _is_zh() else "System RAM (GB)"],
		["commitRam",    "系统提交内存 (Commit GB)" if _is_zh() else "Committed Memory (GB)"],
		["appRam",       "本应用常驻内存 (GB)" if _is_zh() else "App Memory (GB)"],
		["renderMode",   "渲染内核状态 (SH/排序/Hi-Z)" if _is_zh() else "Kernel Tag (SH/Sort/Hi-Z)"],
		["scenePoints",  "可见点数与显示模式" if _is_zh() else "Visible Points & Mode"],
	]
	for d in defs:
		var fid: String = d[0]
		var chk := CheckBox.new()
		chk.text = d[1]
		chk.add_theme_font_size_override("font_size", 11)
		chk.toggled.connect(func(on):
			if _prefs != null:
				_prefs.perf_fields[fid] = on
				_prefs.save_to_disk()
				perf_fields_changed.emit(_prefs.perf_fields)
		)
		vb.add_child(chk)
		_perf_chks[fid] = chk

	vb.add_child(HSeparator.new())
	var rst := Button.new()
	rst.text = _t("editor.perfHud.resetDefaults", "恢复默认显示项")
	rst.add_theme_font_size_override("font_size", 11)
	rst.pressed.connect(func():
		if _prefs != null:
			_prefs.reset_perf_fields()
			_sync_perf_fields_ui()
			perf_fields_changed.emit(_prefs.perf_fields)
	)
	vb.add_child(rst)

	_sub_popups["perf_hud"] = pop

func _build_sub_tooltip_settings() -> void:
	var pop := _make_popup_panel(286)
	var vb := pop.get_child(0) as VBoxContainer

	_add_sec_title(vb, "全局悬浮提示延迟 (默认 500ms)" if _is_zh() else "Global Tooltip Hover Delay (Default 500ms)")
	var d_row := HBoxContainer.new()
	d_row.add_theme_constant_override("separation", 4)
	for pair in [[0.30, "300ms"], [0.50, "500ms"], [0.80, "800ms"]]:
		var b := Button.new()
		b.text = pair[1]
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", 11)
		var dv: float = pair[0]
		b.pressed.connect(func():
			if _prefs != null:
				_prefs.tooltip_delay_sec = dv
				_prefs.save_to_disk()
			_sync_tooltip_settings_ui()
			tooltip_settings_changed.emit()
		)
		d_row.add_child(b)
		_tip_delay_btns[dv] = b
	vb.add_child(d_row)

	_tip_delay_field = DragFloatField.new()
	_tip_delay_field.setup("自定义延迟" if _is_zh() else "Delay", 0.50, 0.15, 2.0, 0.05, 0.50, 2, " s")
	_tip_delay_field.value_committed.connect(func(v):
		if _prefs != null:
			_prefs.tooltip_delay_sec = clampf(v, 0.15, 2.0)
			_prefs.save_to_disk()
		_sync_tooltip_settings_ui()
		tooltip_settings_changed.emit()
	)
	vb.add_child(_tip_delay_field)

	vb.add_child(HSeparator.new())
	_add_sec_title(vb, "熟手分区提示开关 (按区域隐藏)" if _is_zh() else "Per-Region Tooltip Toggles (Veteran Mode)")
	var r_defs := [
		["topbar",          "顶部菜单与快捷图标栏" if _is_zh() else "Top Menu & Icon Bar"],
		["tool_rail",       "左侧工具栏与二级菜单" if _is_zh() else "Left Tool Rail & Flyouts"],
		["context_bar",     "底部工具动态选项条" if _is_zh() else "Bottom Context Toolbars"],
		["scene_panel",     "右侧场景管理器与包裹体" if _is_zh() else "Scene Manager & Volumes"],
		["transform_panel", "变换数值栏 (位置/旋转/缩放)" if _is_zh() else "Transform Panel Fields"],
		["color_panel",     "专业调色面板与曲线" if _is_zh() else "Color Grading Panel"],
		["modals",          "弹窗与导出配置项" if _is_zh() else "Modals & Export Dialogs"],
		["workstation",     "工作台批量处理与卡片" if _is_zh() else "Workstation & Batch Cards"],
	]
	for rd in r_defs:
		var rk: String = rd[0]
		var chk := CheckBox.new()
		chk.text = rd[1]
		chk.add_theme_font_size_override("font_size", 11)
		chk.toggled.connect(func(on):
			if _prefs != null:
				_prefs.tooltip_regions[rk] = on
				_prefs.save_to_disk()
				tooltip_settings_changed.emit()
		)
		vb.add_child(chk)
		_tip_region_chks[rk] = chk

	vb.add_child(HSeparator.new())
	var act_row := HBoxContainer.new()
	act_row.add_theme_constant_override("separation", 6)
	var all_on := Button.new(); all_on.text = "全部开启" if _is_zh() else "Enable All"; all_on.size_flags_horizontal = Control.SIZE_EXPAND_FILL; all_on.add_theme_font_size_override("font_size", 11)
	all_on.pressed.connect(func():
		if _prefs != null:
			for k in _prefs.tooltip_regions.keys(): _prefs.tooltip_regions[k] = true
			_prefs.save_to_disk()
			_sync_tooltip_settings_ui()
			tooltip_settings_changed.emit()
	)
	var all_off := Button.new(); all_off.text = "熟手全关" if _is_zh() else "Veteran Mute All"; all_off.size_flags_horizontal = Control.SIZE_EXPAND_FILL; all_off.add_theme_font_size_override("font_size", 11)
	all_off.pressed.connect(func():
		if _prefs != null:
			for k in _prefs.tooltip_regions.keys(): _prefs.tooltip_regions[k] = false
			_prefs.save_to_disk()
			_sync_tooltip_settings_ui()
			tooltip_settings_changed.emit()
	)
	act_row.add_child(all_on); act_row.add_child(all_off)
	vb.add_child(act_row)

	_sub_popups["tooltip_settings"] = pop

func _make_popup_panel(min_w: int) -> PanelContainer:
	var p := PanelContainer.new()
	p.visible = false
	p.mouse_filter = Control.MOUSE_FILTER_STOP
	p.custom_minimum_size = Vector2(min_w, 0)
	ThemeManager.style_popup_panel(p, 8, 6)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 2)
	p.add_child(vb)
	_popup_layer.add_child(p)
	return p

func _add_sec_title(vb: VBoxContainer, title: String) -> void:
	var l := Label.new()
	l.text = title
	l.add_theme_font_size_override("font_size", 10)
	l.add_theme_color_override("font_color", Color(0.58, 0.64, 0.72, 0.80))
	vb.add_child(l)

func _add_menu_action(vb: VBoxContainer, label_s: String, kbd_s: String, act: String, payload: Variant = null, danger: bool = false) -> Button:
	var btn := Button.new()
	btn.custom_minimum_size = Vector2(0, 27)
	btn.focus_mode = Control.FOCUS_NONE
	ThemeManager.style_ghost_btn(btn, 6, 8, 4)

	var hb := HBoxContainer.new()
	hb.set_anchors_preset(Control.PRESET_FULL_RECT)
	hb.offset_left = 8; hb.offset_right = -8
	hb.alignment = BoxContainer.ALIGNMENT_CENTER
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(hb)

	var l := Label.new()
	l.text = label_s
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.add_theme_font_size_override("font_size", 12)
	l.add_theme_color_override("font_color", Color("#fca5a5") if danger else ThemeManager.COL_INK)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(l)

	if not kbd_s.is_empty():
		hb.add_child(ThemeManager.make_kbd_badge(kbd_s))

	btn.pressed.connect(func():
		close_all()
		action_triggered.emit(act, payload)
	)
	vb.add_child(btn)
	return btn

func _add_check_item(vb: VBoxContainer, title: String, desc: String) -> CheckBox:
	var wrap := VBoxContainer.new()
	wrap.add_theme_constant_override("separation", 0)
	var chk := CheckBox.new()
	chk.text = title
	chk.add_theme_font_size_override("font_size", 12)
	wrap.add_child(chk)
	if not desc.is_empty():
		var dl := Label.new()
		dl.text = "      " + desc
		dl.add_theme_font_size_override("font_size", 10)
		dl.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
		dl.custom_minimum_size = Vector2(296, 0)
		dl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		wrap.add_child(dl)
	vb.add_child(wrap)
	return chk

func _add_sub_trigger(vb: VBoxContainer, sub_key: String, label_s: String) -> void:
	var btn := Button.new()
	btn.custom_minimum_size = Vector2(0, 28)
	btn.focus_mode = Control.FOCUS_NONE
	ThemeManager.style_ghost_btn(btn, 6, 8, 4)

	var hb := HBoxContainer.new()
	hb.set_anchors_preset(Control.PRESET_FULL_RECT)
	hb.offset_left = 8; hb.offset_right = -8
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(hb)

	var l := Label.new()
	l.text = label_s
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.add_theme_font_size_override("font_size", 12)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(l)

	var arr := Label.new()
	arr.text = "▸"
	arr.add_theme_color_override("font_color", ThemeManager.COL_ACCENT)
	arr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(arr)

	btn.mouse_entered.connect(func(): open_submenu(sub_key))
	btn.pressed.connect(func(): open_submenu("" if _open_sub == sub_key else sub_key))
	vb.add_child(btn)
	_sub_triggers[sub_key] = btn

func set_ai_models_status(payload: Dictionary) -> void:
	_ai_models_payload = payload
	_rebuild_ai_model_cards()

func set_ai_model_download_state(model_id: String, pct: int) -> void:
	_downloading_model_id = model_id
	_downloading_model_pct = pct
	_rebuild_ai_model_cards()

func _model_tradeoff_tip(mid: String) -> String:
	match mid:
		"sam21-tiny-fp16":
			return "SAM 2.1 Tiny (FP16 · 推荐均衡)\n体积 ~74 MB · 显存占用低 · 边缘细腻度与推理速度最佳平衡，适合绝大多数桌面显卡。" if _is_zh() else "SAM 2.1 Tiny FP16 (~74MB): Best speed/accuracy balance for desktop GPUs."
		"mobilesam":
			return "MobileSAM (轻量化极速)\n体积 ~40 MB · 推理速度最快 · 显存占用极低，适合集成显卡或批量快速粗分；复杂细碎边缘精度略低于 SAM 2.1。" if _is_zh() else "MobileSAM (~40MB): Fastest & lowest VRAM for iGPUs; slightly coarser edges."
		"sam21-small-fp16":
			return "SAM 2.1 Small (FP16 · 高精度)\n体积 ~91 MB · 复杂遮挡、发丝与细长枝干边缘精度最高，显存开销与推理耗时略高于 Tiny。" if _is_zh() else "SAM 2.1 Small FP16 (~91MB): Highest boundary accuracy on complex occlusions."
		"lama-fp32":
			return "LaMa FP32 (L2 平面智能补洞)\n体积 ~198 MB · 纹理级大模型修补，自动还原瓷砖/木纹/墙面自然纹理；未安装时可一键下载或临时降级 L1 几何补洞。" if _is_zh() else "LaMa FP32 (~198MB): Neural texture-grade L2 plane inpainting model."
	return ""

func _rebuild_ai_model_cards() -> void:
	if _ai_models_box == null or not is_instance_valid(_ai_models_box):
		return
	for c in _ai_models_box.get_children():
		c.queue_free()
	var models: Array = _ai_models_payload.get("models", [])
	var active_sam: String = String(_ai_models_payload.get("active_sam_id", _ai_models_payload.get("sam_id", "sam21-tiny-fp16")))
	var provider_s: String = String(_ai_models_payload.get("provider", "DirectML GPU"))
	if models.is_empty():
		_add_model_card(_ai_models_box, "SAM 2.1 Hiera Tiny FP16", "74 MB · " + provider_s, "待检" if _is_zh() else "Checking", false, false, "", "", "sam21-tiny-fp16", _model_tradeoff_tip("sam21-tiny-fp16"))
		_add_model_card(_ai_models_box, "LaMa FP32 (平面补洞 L2)", "198 MB · " + provider_s, "待检" if _is_zh() else "Checking", false, false, "", "", "lama-fp32", _model_tradeoff_tip("lama-fp32"))
		return
	for item in models:
		var m: Dictionary = item
		var mid: String = String(m.get("id", ""))
		var cat: String = String(m.get("category", ""))
		var dname: String = String(m.get("display_name", mid))
		var installed: bool = bool(m.get("installed", false))
		var mb: int = int(m.get("approx_size_mb", 0))
		var is_active := (cat == "semantic" and mid == active_sam and installed)
		var is_dl := (not _downloading_model_id.is_empty() and _downloading_model_id == mid)
		var badge := ""
		if is_dl:
			badge = ("下载中 %d%%" if _is_zh() else "Downloading %d%%") % _downloading_model_pct
		elif installed:
			badge = ("使用中" if _is_zh() else "Active") if is_active else ("已就绪" if _is_zh() else "Ready")
		else:
			badge = ("未安装 (%dMB)" if _is_zh() else "Missing (%dMB)") % mb
		var meta := "%d MB · %s" % [mb, provider_s]
		var action_lbl := ""
		var action_name := ""
		if is_dl:
			action_lbl = "取消" if _is_zh() else "Cancel"
			action_name = "cancel_ai_download"
		elif installed and cat == "semantic" and not is_active:
			action_lbl = "切换使用" if _is_zh() else "Use"
			action_name = "select_sam_model"
		elif not installed:
			# Spec 三.5: Single unified "下载" button for EVERY uninstalled model (mirror failover + SHA-256)
			action_lbl = "下载" if _is_zh() else "Download"
			action_name = "download_ai_model"
		_add_model_card(_ai_models_box, dname, meta, badge, installed, is_active, action_lbl, action_name, mid, _model_tradeoff_tip(mid))

func _add_model_card(vb: VBoxContainer, title: String, meta: String, badge_s: String, ready: bool, active: bool = false, action_lbl: String = "", action_name: String = "", model_id: String = "", tip_s: String = "") -> void:
	var card := PanelContainer.new()
	var bg := Color(0.21, 0.14, 0.09, 0.56) if active else (Color(0.11, 0.17, 0.15, 0.72) if ready else Color(0.13, 0.15, 0.19, 0.88))
	var bd := Color(0.976, 0.451, 0.086, 0.65) if active else (Color(0.063, 0.725, 0.506, 0.45) if ready else ThemeManager.COL_BORDER)
	card.add_theme_stylebox_override("panel", ThemeManager.make_box(bg, bd, 1, 8, 8, 6))
	if not tip_s.is_empty():
		card.tooltip_text = tip_s
	var cv := VBoxContainer.new()
	cv.add_theme_constant_override("separation", 3)
	card.add_child(cv)
	var top := HBoxContainer.new()
	var nl := Label.new(); nl.text = title; nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL; nl.add_theme_font_size_override("font_size", 11)
	var bl := Label.new(); bl.text = badge_s; bl.add_theme_font_size_override("font_size", 10)
	bl.add_theme_color_override("font_color", Color("#6ee7b7") if ready else ThemeManager.COL_MUTED)
	top.add_child(nl); top.add_child(bl)
	var bot := HBoxContainer.new()
	var ml := Label.new(); ml.text = meta; ml.size_flags_horizontal = Control.SIZE_EXPAND_FILL; ml.add_theme_font_size_override("font_size", 10); ml.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
	bot.add_child(ml)
	if not action_lbl.is_empty():
		var ab := Button.new()
		ab.text = action_lbl
		ab.focus_mode = Control.FOCUS_NONE
		ab.add_theme_font_size_override("font_size", 10)
		ThemeManager.style_ctx_btn(ab, action_name == "download_ai_model", 5, 7, 2)
		var an := action_name
		var mid := model_id
		ab.pressed.connect(func():
			if an != "cancel_ai_download":
				close_all()
			action_triggered.emit(an, mid)
		)
		bot.add_child(ab)
	cv.add_child(top); cv.add_child(bot)
	vb.add_child(card)

func toggle_menu(key: String) -> void:
	if _open_menu == key:
		close_all()
		return
	close_all()
	if not _menu_popups.has(key):
		return
	_open_menu = key
	if _dismiss_catcher != null:
		_dismiss_catcher.visible = true
	var trig: Button = _menu_btns[key]
	var pop: PanelContainer = _menu_popups[key]
	var gp := trig.global_position - _popup_layer.global_position
	pop.visible = true
	pop.reset_size()
	var target_y := gp.y + trig.size.y + 8.0
	var max_y := maxf(target_y, _popup_layer.size.y - pop.get_combined_minimum_size().y - 16.0)
	pop.position = Vector2(maxf(8.0, gp.x), minf(target_y, max_y))
	pop.call_deferred("reset_size")
	UiMotion.pop_down(pop, 0.15)
	sync_from_prefs()

func open_submenu(sub_key: String) -> void:
	_open_sub = sub_key
	for k in _sub_popups.keys():
		var p: PanelContainer = _sub_popups[k]
		p.visible = (k == sub_key)
		if k == sub_key and _menu_popups.has("advanced"):
			var adv: PanelContainer = _menu_popups["advanced"]
			var trig: Button = _sub_triggers[k]
			var y_pos := trig.global_position.y - _popup_layer.global_position.y - 8.0
			var x_pos := adv.position.x + adv.size.x + 8.0
			p.reset_size()
			var max_y := maxf(10.0, _popup_layer.size.y - p.get_combined_minimum_size().y - 16.0)
			p.position = Vector2(x_pos, clampf(y_pos, 10.0, max_y))
			p.call_deferred("reset_size")
			UiMotion.flyout_in(p, 0.15)

func close_all() -> void:
	_open_menu = ""
	_open_sub = ""
	if _dismiss_catcher != null:
		_dismiss_catcher.visible = false
	for p in _menu_popups.values():
		(p as PanelContainer).visible = false
	for p in _sub_popups.values():
		(p as PanelContainer).visible = false

func has_open_menu() -> bool:
	return not _open_menu.is_empty()

func set_safe_mode(enabled: bool) -> void:
	_is_safe_mode = enabled
	for b in _safe_mode_blocked_btns:
		if is_instance_valid(b):
			b.disabled = enabled
			b.modulate = Color(1, 1, 1, 0.38) if enabled else Color.WHITE
	if _chk_overdraw != null and is_instance_valid(_chk_overdraw):
		_chk_overdraw.disabled = enabled
		_chk_overdraw.modulate = Color(1, 1, 1, 0.38) if enabled else Color.WHITE

func sync_from_prefs(display_mode: int = 0) -> void:
	if _prefs == null:
		return
	if _chk_bounds != null: _chk_bounds.set_pressed_no_signal(_prefs.show_bounds)
	if _chk_grid != null: _chk_grid.set_pressed_no_signal(_prefs.show_grid)
	if _chk_overdraw != null: _chk_overdraw.set_pressed_no_signal(display_mode == 3)
	_sync_frame_pacing_ui()
	_sync_render_kernel_ui()
	_sync_tool_adv_ui()
	_sync_perf_fields_ui()
	_sync_history_cap_ui()
	_sync_tooltip_settings_ui()

func sync_undo_redo_state(can_undo: bool, can_redo: bool) -> void:
	if _btn_undo_item != null: _btn_undo_item.disabled = not can_undo
	if _btn_redo_item != null: _btn_redo_item.disabled = not can_redo

func _sync_frame_pacing_ui() -> void:
	if _prefs == null: return
	var is_custom: bool = (_prefs.fps_mode == "custom")
	if _fps_hz_lbl != null:
		var hz := _prefs.get_monitor_refresh_hz()
		_fps_hz_lbl.text = ("屏幕 %d Hz" if _is_zh() else "%d Hz Display") % hz
	if _fps_mode_adaptive_btn != null:
		_fps_mode_adaptive_btn.set_pressed_no_signal(not is_custom)
		ThemeManager.style_ctx_btn(_fps_mode_adaptive_btn, not is_custom, 6, 8, 5)
	if _fps_mode_custom_btn != null:
		_fps_mode_custom_btn.set_pressed_no_signal(is_custom)
		ThemeManager.style_ctx_btn(_fps_mode_custom_btn, is_custom, 6, 8, 5)
	if _fps_custom_row != null:
		_fps_custom_row.visible = is_custom
	if _fps_custom_field != null:
		_fps_custom_field.set_value_no_signal(float(_prefs.max_fps if is_custom else _prefs.custom_fps))

func _sync_render_kernel_ui() -> void:
	if _prefs == null: return
	for i in _sh_btns.size():
		var on: bool = (_prefs.sh_degree == i)
		_sh_btns[i].set_pressed_no_signal(on)
		ThemeManager.style_ctx_btn(_sh_btns[i], on, 6, 6, 4)
	for v_px in _minsz_preset_btns.keys():
		var mb: Button = _minsz_preset_btns[v_px]
		var on: bool = (absf(_prefs.min_splat_size - float(v_px)) < 0.05)
		mb.set_pressed_no_signal(on)
		ThemeManager.style_ctx_btn(mb, on, 6, 6, 4)
	if _minsz_field != null: _minsz_field.set_value_no_signal(_prefs.min_splat_size)
	if _chk_32bit != null: _chk_32bit.set_pressed_no_signal(_prefs.use_32bit_key)
	if _chk_radial != null: _chk_radial.set_pressed_no_signal(_prefs.radial_sort)
	var bks := [0, 2, 1]
	for i in mini(_backend_btns.size(), bks.size()):
		var on: bool = (_prefs.sort_backend == bks[i])
		_backend_btns[i].set_pressed_no_signal(on)
		ThemeManager.style_ctx_btn(_backend_btns[i], on, 6, 6, 4)
	if _chk_static_cache != null: _chk_static_cache.set_pressed_no_signal(_prefs.static_cache)
	if _chk_chunk_cull != null: _chk_chunk_cull.set_pressed_no_signal(_prefs.chunk_cull)
	if _chk_hiz_cull != null: _chk_hiz_cull.set_pressed_no_signal(_prefs.hiz_cull)
	for i in _stoch_btns.size():
		var on: bool = (_prefs.stochastic_mode == i)
		_stoch_btns[i].set_pressed_no_signal(on)
		ThemeManager.style_ctx_btn(_stoch_btns[i], on, 6, 6, 4)

func _sync_tool_adv_ui() -> void:
	if _prefs == null: return
	if _chk_footprint != null: _chk_footprint.set_pressed_no_signal(_prefs.footprint_scale > 0.01)
	if _chk_silent_3d != null: _chk_silent_3d.set_pressed_no_signal(_prefs.semantic_silent_3d)
	for vc in _sem_view_btns.keys():
		var vb: Button = _sem_view_btns[vc]
		var on: bool = (_prefs.semantic_views_3d == int(vc))
		vb.set_pressed_no_signal(on)
		ThemeManager.style_ctx_btn(vb, on, 6, 6, 4)

func _sync_perf_fields_ui() -> void:
	if _prefs == null: return
	for fid in _perf_chks.keys():
		(_perf_chks[fid] as CheckBox).set_pressed_no_signal(bool(_prefs.perf_fields.get(fid, false)))

func _sync_history_cap_ui() -> void:
	if _prefs == null: return
	for hcap in _hist_cap_btns.keys():
		var hb: Button = _hist_cap_btns[hcap]
		var on: bool = (_prefs.max_history_steps == int(hcap))
		hb.set_pressed_no_signal(on)
		ThemeManager.style_ctx_btn(hb, on, 6, 4, 3)

func _sync_tooltip_settings_ui() -> void:
	if _prefs == null: return
	for dv in _tip_delay_btns.keys():
		var db: Button = _tip_delay_btns[dv]
		var on: bool = absf(_prefs.tooltip_delay_sec - float(dv)) < 0.02
		db.set_pressed_no_signal(on)
		ThemeManager.style_ctx_btn(db, on, 6, 5, 3)
	if _tip_delay_field != null:
		_tip_delay_field.set_value_no_signal(_prefs.tooltip_delay_sec)
	for rk in _tip_region_chks.keys():
		(_tip_region_chks[rk] as CheckBox).set_pressed_no_signal(bool(_prefs.tooltip_regions.get(rk, true)))

func refresh_i18n(i18n_mgr: I18nManager) -> void:
	_i18n = i18n_mgr
	var lbls := {
		"file": _t("editor.menu.file", "文件"),
		"edit": _t("editor.menu.edit", "编辑"),
		"select": _t("editor.menu.select", "选择"),
		"render": _t("editor.menu.render", "渲染"),
		"advanced": _t("editor.menu.advanced", "高级选项"),
	}
	for k in lbls.keys():
		if _menu_btns.has(k): (_menu_btns[k] as Button).text = lbls[k]
	if _btn_save_overwrite != null: _btn_save_overwrite.text = _t("editor.menu.saveOverwriteShort", "覆盖保存")
	if _btn_save_as != null: _btn_save_as.text = _t("editor.menu.saveAsShort", "另存为")
	_build_all_popups()
	sync_from_prefs()
