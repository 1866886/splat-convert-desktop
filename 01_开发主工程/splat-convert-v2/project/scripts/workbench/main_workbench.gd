class_name MainWorkbench
extends Control

## Splat Convert Studio v2.0 — 曜石 Studio Main Workbench (Rev 2.2 Pure View).
## Strictly obeys HANDOFF.md, component-spec.md, design-tokens.json, and signals-contract.gd:
## - Row 0: 54px Global Top Bar (app-logo + Splat Convert Studio + unified v2.0 | 引擎 3.12.0 pill
##          | [工作台 | 资产编辑 / 场景编排] | Prefs + Theme + 7-Lang dropdown)
## - Row 1: Draggable HSplitContainer (LeftPane_Queue 61% [min 520] | RightPane_Publish 39% [min 400])
## - Row 2: Collapsible Live UTF-8 Log Drawer (collapsed by default, 132px open)
## - Row 3: 88px Progress + ETA + Action Footer (status line, 6px bar, left utilities, right primary)
## - Row 4: 58px Real-Time Hardware Telemetry Bar + Non-focus TelemetryChartPopup
## - Global 200-step Undo/Redo (Ctrl+Z / Ctrl+Shift+Z / Ctrl+Y) with 600ms param coalesce + cumulative remove Toast
## - Zero prototype debug dock (#devDock is strictly omitted in product build!)

var signals: MainWorkbenchSignals
var wb_theme: WorkbenchTheme
var queue_pane: WorkbenchQueuePane
var publish_pane: WorkbenchPublishPane
var telemetry_bar: WorkbenchTelemetryBar
var modals: WorkbenchModals

var current_lang: String = "zh-CN"
var i18n_ref: I18nManager = null
var running: bool = false
var preflight: bool = false
var logs_open: bool = false
var has_completed_once: bool = false
var last_result: String = ""
var last_output_path: String = ""

# Global user prefs mirrored to PreferencesDialog
var prefs_state: Dictionary = {
	"device": "auto",
	"autoNan": true,
	"autoMorton": true,
	"tipDelayMs": 500,
	"maxHistory": 50,
	"tipRegions": {"input": true, "output": true, "footer": true, "dialog": true, "edTool": true, "edScene": true, "edColor": true, "edModal": true},
}

# Jobs recovery history (fed by controller from data/jobs/)
var jobs_history: Array[Dictionary] = []

# TopBar controls
var _bg_rect: ColorRect
var _topbar: PanelContainer
var _brand_logo: TextureRect
var _brand_lbl1: Label
var _brand_lbl2: Label
var _ver_pill: Button
var _ver_app_lbl: Label
var _ver_sep: ColorRect
var _ver_eng_lbl: Label
var _ver_new_lbl: Label
var _ver_dot: WorkbenchAtoms.WbCircleDot
var _ws_seg: WorkbenchAtoms.WbSegmented
var _btn_prefs: Button
var _btn_theme: Button
var _btn_lang: Button

# Workspace split
var _split: HSplitContainer
var _split_initialized: bool = false

# Log Drawer (Row 2)
var _log_wrap: MarginContainer
var _log_drawer: PanelContainer
var _log_hd: PanelContainer
var _log_title: Label
var _btn_log_copy: Button
var _btn_log_clear: Button
var _btn_log_close: Button
var _log_text: RichTextLabel
var _log_tw: Tween

# Action Footer (Row 3)
var _footer: PanelContainer
var _status_dot: WorkbenchAtoms.WbCircleDot
var _status_lbl: Label
var _elapsed_prefix: Label
var _elapsed_val: Label
var _eta_prefix: Label
var _eta_val: Label
var _pct_lbl: Label
var _prog_bar: WorkbenchAtoms.WbProgressBar
var _btn_logs: Button
var _btn_jobs: Button
var _jobs_cnt_badge: WorkbenchAtoms.WbBadge
var _btn_licenses: Button
var _btn_open_out: Button
var _btn_cancel: Button
var _btn_start: Button

# Global Undo/Redo (200 entries, 600ms param coalesce, cumulative remove Toast)
var _undo_stack: Array[Dictionary] = []
var _redo_stack: Array[Dictionary] = []
var _param_gesture_key: String = ""
var _param_gesture_before: Dictionary = {}
var _param_gesture_timer: Timer
var _last_queue_snap: String = ""
var _rm_streak_count: int = 0
var _rm_streak_entries: int = 0
var _rm_streak_timer: Timer

const PARAM_LABELS := {
	"preset": "套用预设", "keep": "保留点数", "adaptive": "自适应抽稀",
	"sizeCap": "体积上限开关", "sizeCapMb": "体积上限", "minKeep": "最低保留",
	"maxAttempts": "试算轮次", "iterations": "SH 聚类迭代", "effort": "WebP 强度",
	"colorErr": "SH 色差目标", "workers": "编码线程数", "voxel": "体素边长",
	"opacity": "不透明度阈值", "shLimitEnabled": "球谐上限开关", "shBand": "球谐阶数",
	"format": "导出格式", "sogVer": "SOG 版本", "spzVer": "SPZ 版本",
	"plyLogit": "PLY Logit", "htmlUnbundled": "分离式 HTML", "floaters": "批量去飞点",
}

const LANG_OPTIONS := [
	["zh-CN", "简体中文"],
	["en-US", "English"],
	["ja-JP", "日本語"],
	["ko-KR", "한국어"],
	["de-DE", "Deutsch"],
	["fr-FR", "Français"],
	["es-ES", "Español"],
]

var _wb_locale: Dictionary = {
	"native": "简体中文", "wsWorkbench": "工作台", "wsEditor": "资产编辑 / 场景编排",
	"logsBtn": "运行日志", "jobsBtn": "任务队列", "licBtn": "开源许可",
	"openOut": "打开输出目录", "cancelBtn": "取消", "startBtn": "开始转换", "startPkg": "开始封装",
	"mem": "内存", "vram": "显存",
}

func _init() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	signals = MainWorkbenchSignals.new()
	signals.name = "MainWorkbenchSignals"
	wb_theme = WorkbenchTheme.new()

func _ready() -> void:
	add_child(signals)
	_build_shell()
	_setup_history_timers()
	_wire_internal_events()
	apply_theme(wb_theme.is_dark)
	_last_queue_snap = queue_pane.snapshot_json()
	_update_start_button_state()
	add_log("Splat Convert Studio v2.0 已启动 · 便携目录 data/ 校验通过 · 计算后端 Vulkan 就绪", wb_theme.c("accentBright"))
	resized.connect(_on_resized)
	call_deferred("_apply_initial_split_ratio")

func _build_shell() -> void:
	_bg_rect = ColorRect.new()
	_bg_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_bg_rect)

	var main_vb := VBoxContainer.new()
	main_vb.set_anchors_preset(Control.PRESET_FULL_RECT)
	main_vb.add_theme_constant_override("separation", 0)
	add_child(main_vb)

	# ---- Row 0: 62px Global Top Bar ----
	_topbar = PanelContainer.new()
	_topbar.custom_minimum_size = Vector2(0, 62)
	_topbar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	main_vb.add_child(_topbar)

	var tb_m := MarginContainer.new()
	tb_m.add_theme_constant_override("margin_left", 14)
	tb_m.add_theme_constant_override("margin_right", 14)
	_topbar.add_child(tb_m)

	var tb := HBoxContainer.new()
	tb.add_theme_constant_override("separation", 12)
	tb_m.add_child(tb)

	# Brand left
	var brand := HBoxContainer.new()
	brand.add_theme_constant_override("separation", 9)
	brand.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tb.add_child(brand)

	_brand_logo = TextureRect.new()
	_brand_logo.custom_minimum_size = Vector2(28, 28)
	_brand_logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_brand_logo.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	brand.add_child(_brand_logo)

	var bnames := HBoxContainer.new()
	bnames.add_theme_constant_override("separation", 4)
	bnames.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	brand.add_child(bnames)
	_brand_lbl1 = Label.new()
	_brand_lbl1.text = "Splat Convert"
	bnames.add_child(_brand_lbl1)
	_brand_lbl2 = Label.new()
	_brand_lbl2.text = "Studio"
	bnames.add_child(_brand_lbl2)

	# Unified Version Pill: v2.0 | 引擎 3.12.0 ●
	_ver_pill = Button.new()
	_ver_pill.custom_minimum_size = Vector2(154, 28)
	_ver_pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_ver_pill.tooltip_text = "版本与更新中心"
	_ver_pill.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_ver_pill.pressed.connect(func(): if not running: modals.open_update_center())
	var vhb := HBoxContainer.new()
	vhb.set_anchors_preset(Control.PRESET_FULL_RECT)
	vhb.alignment = BoxContainer.ALIGNMENT_CENTER
	vhb.add_theme_constant_override("separation", 7)
	vhb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ver_pill.add_child(vhb)
	_ver_app_lbl = Label.new()
	_ver_app_lbl.text = "v2.0"
	_ver_app_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vhb.add_child(_ver_app_lbl)
	_ver_sep = ColorRect.new()
	_ver_sep.custom_minimum_size = Vector2(1, 12)
	_ver_sep.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_ver_sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vhb.add_child(_ver_sep)
	_ver_eng_lbl = Label.new()
	_ver_eng_lbl.text = "引擎 3.12.0"
	_ver_eng_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vhb.add_child(_ver_eng_lbl)
	_ver_new_lbl = Label.new()
	_ver_new_lbl.text = "有更新"
	_ver_new_lbl.visible = false
	_ver_new_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vhb.add_child(_ver_new_lbl)
	_ver_dot = WorkbenchAtoms.WbCircleDot.new(7.0, Color("#22C55E"))
	vhb.add_child(_ver_dot)
	brand.add_child(_ver_pill)

	# Center Workspace Switcher
	var sp_l := Control.new()
	sp_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tb.add_child(sp_l)

	_ws_seg = WorkbenchAtoms.WbSegmented.new(false)
	_ws_seg.item_gap = 8
	_ws_seg.container_pad_x = 6
	_ws_seg.container_pad_y = 5
	_ws_seg.container_radius = 12
	_ws_seg.set_items([
		{"id": "workbench", "label": "工作台", "icon": "workbench", "min_w": 112, "min_h": 38, "font_size": 13, "icon_size": 16, "pad_x": 18, "pad_y": 6, "radius": 8},
		{"id": "editor3d", "label": "资产编辑 / 场景编排", "icon": "cube-3d", "hero": false, "min_w": 212, "min_h": 38, "font_size": 13, "icon_size": 16, "pad_x": 22, "pad_y": 6, "radius": 8, "tip": "全屏进入 3D 资产编辑（静态烘焙）与场景编排（动态交互）工作区"},
	])
	_ws_seg.set_active("workbench")
	_ws_seg.selected.connect(func(id: Variant):
		if String(id) == "editor3d":
			_trigger_enter_3d(queue_pane.active_ids.duplicate(), "auto")
		else:
			_ws_seg.set_active("workbench")
	)
	tb.add_child(_ws_seg)

	var sp_r := Control.new()
	sp_r.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tb.add_child(sp_r)

	# Right Utility Controls: Prefs + Theme + 7-Lang Dropdown
	var util := HBoxContainer.new()
	util.add_theme_constant_override("separation", 7)
	util.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tb.add_child(util)

	_btn_prefs = Button.new()
	_btn_prefs.custom_minimum_size = Vector2(32, 32)
	_btn_prefs.tooltip_text = "偏好设置与能力清单"
	_btn_prefs.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_btn_prefs.pressed.connect(func(): modals.open_preferences(prefs_state, String(publish_pane.get_current_format()["suffix"])))
	util.add_child(_btn_prefs)

	_btn_theme = Button.new()
	_btn_theme.custom_minimum_size = Vector2(32, 32)
	_btn_theme.tooltip_text = "切换深/浅色主题"
	_btn_theme.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_btn_theme.pressed.connect(func():
		set_theme_dark(not wb_theme.is_dark)
		signals.theme_changed.emit("dark" if wb_theme.is_dark else "light")
	)
	util.add_child(_btn_theme)

	_btn_lang = Button.new()
	_btn_lang.text = "简体中文"
	_btn_lang.custom_minimum_size = Vector2(0, 32)
	_btn_lang.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_btn_lang.pressed.connect(_open_lang_menu)
	util.add_child(_btn_lang)

	# ---- Row 1: Two-Column HSplitContainer (61:39) ----
	var ws_m := MarginContainer.new()
	ws_m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ws_m.size_flags_vertical = Control.SIZE_EXPAND_FILL
	ws_m.add_theme_constant_override("margin_left", 14)
	ws_m.add_theme_constant_override("margin_right", 14)
	ws_m.add_theme_constant_override("margin_top", 10)
	ws_m.add_theme_constant_override("margin_bottom", 8)
	main_vb.add_child(ws_m)

	_split = HSplitContainer.new()
	_split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	ws_m.add_child(_split)

	queue_pane = WorkbenchQueuePane.new()
	_split.add_child(queue_pane)

	publish_pane = WorkbenchPublishPane.new()
	_split.add_child(publish_pane)
	publish_pane.bind_queue(queue_pane)

	# ---- Row 2: Collapsible Live UTF-8 Log Drawer ----
	_log_wrap = MarginContainer.new()
	_log_wrap.add_theme_constant_override("margin_left", 14)
	_log_wrap.add_theme_constant_override("margin_right", 14)
	_log_wrap.add_theme_constant_override("margin_bottom", 0)
	_log_wrap.clip_contents = true
	_log_wrap.custom_minimum_size = Vector2(0, 0)
	_log_wrap.visible = false
	main_vb.add_child(_log_wrap)

	_log_drawer = PanelContainer.new()
	_log_drawer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_log_drawer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_log_wrap.add_child(_log_drawer)
	var lvb := VBoxContainer.new()
	lvb.add_theme_constant_override("separation", 0)
	_log_drawer.add_child(lvb)

	_log_hd = PanelContainer.new()
	_log_hd.custom_minimum_size = Vector2(0, 30)
	lvb.add_child(_log_hd)
	var lhhb := HBoxContainer.new()
	lhhb.add_theme_constant_override("separation", 6)
	_log_hd.add_child(lhhb)
	_log_title = Label.new()
	_log_title.text = "运行日志 · UTF-8 · 实时流"
	_log_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_log_title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	lhhb.add_child(_log_title)

	_btn_log_copy = Button.new()
	_btn_log_copy.text = "复制"
	_btn_log_copy.custom_minimum_size = Vector2(0, 22)
	_btn_log_copy.pressed.connect(func():
		DisplayServer.clipboard_set(_log_text.get_parsed_text())
		modals.show_toast("已复制运行日志")
	)
	lhhb.add_child(_btn_log_copy)

	_btn_log_clear = Button.new()
	_btn_log_clear.text = "清空"
	_btn_log_clear.custom_minimum_size = Vector2(0, 22)
	_btn_log_clear.pressed.connect(func(): _log_text.clear())
	lhhb.add_child(_btn_log_clear)

	_btn_log_close = Button.new()
	_btn_log_close.text = "收起"
	_btn_log_close.custom_minimum_size = Vector2(0, 22)
	_btn_log_close.pressed.connect(func(): set_logs_open(false))
	lhhb.add_child(_btn_log_close)

	_log_text = RichTextLabel.new()
	_log_text.bbcode_enabled = true
	_log_text.scroll_following = true
	_log_text.selection_enabled = true
	_log_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_log_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	lvb.add_child(_log_text)

	# ---- Row 3: 88px Progress + ETA + Action Footer ----
	var ft_m := MarginContainer.new()
	ft_m.add_theme_constant_override("margin_left", 14)
	ft_m.add_theme_constant_override("margin_right", 14)
	main_vb.add_child(ft_m)

	_footer = PanelContainer.new()
	_footer.custom_minimum_size = Vector2(0, 88)
	_footer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ft_m.add_child(_footer)

	var fvb := VBoxContainer.new()
	fvb.add_theme_constant_override("separation", 6)
	_footer.add_child(fvb)

	# Status line
	var st_row := HBoxContainer.new()
	st_row.add_theme_constant_override("separation", 8)
	fvb.add_child(st_row)

	_status_dot = WorkbenchAtoms.WbCircleDot.new(7.0, Color("#22C55E"))
	st_row.add_child(_status_dot)

	_status_lbl = Label.new()
	_status_lbl.text = "就绪 · 请先添加或勾选要转换的场景"
	_status_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	st_row.add_child(_status_lbl)

	_elapsed_prefix = Label.new()
	_elapsed_prefix.text = "已用时"
	st_row.add_child(_elapsed_prefix)
	_elapsed_val = Label.new()
	_elapsed_val.text = "00:00"
	st_row.add_child(_elapsed_val)

	_eta_prefix = Label.new()
	_eta_prefix.text = "预计剩余"
	st_row.add_child(_eta_prefix)
	_eta_val = Label.new()
	_eta_val.text = "--:--"
	st_row.add_child(_eta_val)

	_pct_lbl = Label.new()
	_pct_lbl.text = "0%"
	_pct_lbl.custom_minimum_size = Vector2(40, 0)
	_pct_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	st_row.add_child(_pct_lbl)

	# 6px Progress bar
	_prog_bar = WorkbenchAtoms.WbProgressBar.new(6.0)
	fvb.add_child(_prog_bar)

	# Action Buttons Row
	var act_row := HBoxContainer.new()
	act_row.add_theme_constant_override("separation", 8)
	fvb.add_child(act_row)

	_btn_logs = Button.new()
	_btn_logs.text = "运行日志"
	_btn_logs.custom_minimum_size = Vector2(0, 28)
	_btn_logs.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_btn_logs.pressed.connect(func(): set_logs_open(not logs_open))
	act_row.add_child(_btn_logs)

	_btn_jobs = Button.new()
	_btn_jobs.text = "任务队列"
	_btn_jobs.custom_minimum_size = Vector2(0, 28)
	_btn_jobs.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_btn_jobs.pressed.connect(func(): modals.open_jobs_queue(jobs_history))
	act_row.add_child(_btn_jobs)

	_jobs_cnt_badge = WorkbenchAtoms.WbBadge.new("0", "mut", true, true)
	act_row.add_child(_jobs_cnt_badge)

	_btn_licenses = Button.new()
	_btn_licenses.text = "开源许可"
	_btn_licenses.custom_minimum_size = Vector2(0, 28)
	_btn_licenses.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_btn_licenses.pressed.connect(func(): modals.open_licenses())
	act_row.add_child(_btn_licenses)

	var act_sp := Control.new()
	act_sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	act_row.add_child(act_sp)

	_btn_open_out = Button.new()
	_btn_open_out.text = "打开输出目录"
	_btn_open_out.custom_minimum_size = Vector2(0, 28)
	_btn_open_out.visible = false
	_btn_open_out.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_btn_open_out.pressed.connect(func():
		var dir := publish_pane.pkg_output_dir if publish_pane.publish_mode == "package" else publish_pane.output_dir
		signals.open_output_dir_requested.emit(dir)
		modals.show_toast("已在资源管理器中定位输出目录")
	)
	_btn_open_out.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_RIGHT and ev.pressed:
			accept_event()
			modals.open_ctx(ev.global_position, [
				{"lbl": "3D · 编辑导出结果…", "cb": func(): signals.open_output_in_3d_requested.emit(last_output_path, false)},
				{"lbl": "原生 Vulkan 视口（实验旁路）…", "cb": func(): signals.open_output_in_3d_requested.emit(last_output_path, true)},
			])
	)
	act_row.add_child(_btn_open_out)

	_btn_cancel = Button.new()
	_btn_cancel.text = "取消"
	_btn_cancel.disabled = true
	_btn_cancel.custom_minimum_size = Vector2(0, 28)
	_btn_cancel.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_btn_cancel.pressed.connect(func(): if running: signals.cancel_job_requested.emit())
	act_row.add_child(_btn_cancel)

	_btn_start = Button.new()
	_btn_start.text = "开始转换"
	_btn_start.custom_minimum_size = Vector2(114, 34)
	_btn_start.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_btn_start.pressed.connect(_on_start_clicked)
	act_row.add_child(_btn_start)

	# ---- Row 4: 58px Real-Time Telemetry Bar ----
	telemetry_bar = WorkbenchTelemetryBar.new()
	main_vb.add_child(telemetry_bar)

	# ---- Overlay Modals / Tips / Toasts / Context Menus ----
	modals = WorkbenchModals.new()
	add_child(modals)

func _setup_history_timers() -> void:
	_param_gesture_timer = Timer.new()
	_param_gesture_timer.one_shot = true
	_param_gesture_timer.timeout.connect(_commit_param_gesture)
	add_child(_param_gesture_timer)

	_rm_streak_timer = Timer.new()
	_rm_streak_timer.one_shot = true
	_rm_streak_timer.timeout.connect(func(): _rm_streak_count = 0; _rm_streak_entries = 0)
	add_child(_rm_streak_timer)

func _wire_internal_events() -> void:
	# Tip hover wiring
	_ver_pill.mouse_entered.connect(func(): _on_tip_hover("engine", "output", _ver_pill))
	_ver_pill.mouse_exited.connect(func(): _on_tip_hover("", "output", _ver_pill))
	var b3d := _ws_seg.get_button("editor3d")
	if b3d != null:
		b3d.mouse_entered.connect(func(): _on_tip_hover("preview3d", "input", b3d))
		b3d.mouse_exited.connect(func(): _on_tip_hover("", "input", b3d))
	queue_pane.tip_hover_changed.connect(_on_tip_hover)
	publish_pane.tip_hover_changed.connect(_on_tip_hover)

	# Queue events
	queue_pane.add_asset_clicked.connect(func(): signals.add_files_requested.emit())
	queue_pane.new_project_clicked.connect(func():
		var cands: Array[Dictionary] = []
		for u in queue_pane.top_units():
			if not queue_pane.is_group(u):
				cands.append(u)
		var pre: Array[String] = []
		for aid in queue_pane.active_ids:
			var a := queue_pane.get_asset(aid)
			if not a.is_empty() and String(a.get("groupId", "")).is_empty():
				pre.append(aid)
		modals.open_new_project(cands, pre, "多模型工程_%02d" % (queue_pane._g_seq + 1))
	)
	queue_pane.open_jobs_clicked.connect(func(): modals.open_jobs_queue(jobs_history))
	queue_pane.enter_3d_requested.connect(func(ids: Array): _trigger_enter_3d(ids, "auto"))
	queue_pane.inspect_clicked.connect(func(aid: String):
		var a := queue_pane.get_asset(aid)
		if a.is_empty():
			var g := queue_pane.get_group(aid)
			if not g.is_empty() and not (g["members"] as Array).is_empty():
				a = queue_pane.get_asset(String(g["members"][0]))
		if not a.is_empty():
			modals.open_inspect(a)
			signals.inspect_requested.emit(String(a["id"]), false)
	)
	queue_pane.row_context_requested.connect(_open_row_context_menu)
	queue_pane.retry_unit_clicked.connect(func(uid: String): signals.retry_unit_requested.emit(uid))
	queue_pane.open_fail_diag_clicked.connect(func():
		var failed: Array = []
		for u in queue_pane.top_units():
			if u.get("job") is Dictionary and String(u["job"].get("st", "")) == "fail":
				failed.append(u)
		modals.open_failure_diagnostic(failed, 2)
	)
	queue_pane.locate_output_clicked.connect(func(uid: String):
		var dir := publish_pane.pkg_output_dir if publish_pane.publish_mode == "package" else publish_pane.output_dir
		signals.open_output_dir_requested.emit(dir)
		modals.show_toast("已在资源管理器中定位：%s" % String(queue_pane.get_unit(uid).get("name", "")))
	)
	queue_pane.toast_requested.connect(func(msg: String, act: String, cb: Callable): modals.show_toast(msg, act, cb))
	queue_pane.active_changed.connect(_on_queue_active_changed)
	queue_pane.checked_changed.connect(func():
		publish_pane.update_estimate()
		publish_pane._update_floater_warn()
		if publish_pane.publish_mode == "package":
			publish_pane._rebuild_pkg_features()
		_update_start_button_state()
		_refresh_idle_status()
	)
	queue_pane.queue_mutated.connect(_on_queue_mutated)

	# Publish events
	publish_pane.param_changed.connect(_on_publish_param_changed)
	publish_pane.publish_mode_changed.connect(func(_m: String):
		_update_start_button_state()
		_refresh_idle_status()
	)
	publish_pane.browse_output_requested.connect(func(mode: String): signals.browse_output_dir_requested.emit(mode))
	publish_pane.enter_3d_stage_requested.connect(func(): _trigger_enter_3d(queue_pane.active_ids.duplicate(), "stage"))
	publish_pane.toast_requested.connect(func(msg: String): modals.show_toast(msg))

	# Modals events
	modals.prefs_saved.connect(func(p: Dictionary):
		prefs_state = p.duplicate(true)
		signals.preferences_saved.emit(prefs_state)
	)
	modals.update_check_clicked.connect(func(ch: String): signals.update_check_requested.emit(ch))
	modals.update_install_clicked.connect(func(cid: String): signals.update_install_requested.emit(cid))
	modals.engine_rollback_clicked.connect(func(): signals.engine_rollback_requested.emit())
	modals.job_resume_clicked.connect(func(jid: String): signals.job_resume_requested.emit(jid))
	modals.resource_warning_decided.connect(func(ok: bool): signals.resource_warning_confirmed.emit(ok))
	modals.overwrite_decided.connect(func(ok: bool): signals.overwrite_confirmed.emit(ok))
	modals.fail_open_logs_clicked.connect(func(): set_logs_open(true))
	modals.fail_retry_clicked.connect(func(uid: String): signals.retry_unit_requested.emit(uid))
	modals.deep_inspect_clicked.connect(func(aid: String): signals.inspect_requested.emit(aid, true))
	modals.star_open_github_clicked.connect(func(url: String): signals.star_open_github_requested.emit(url))
	modals.new_project_submitted.connect(_on_new_project_submitted)

func _on_queue_active_changed(_ids: Array) -> void:
	_commit_param_gesture()
	var u := queue_pane.get_primary_active_unit()
	publish_pane.bind_active_unit(u)
	_last_param_snap = publish_pane.param_snapshot()
	_update_start_button_state()
	_refresh_idle_status()

func _on_tip_hover(key: String, region: String, anchor: Control) -> void:
	if modals != null:
		modals.schedule_tip(key, region, anchor, int(prefs_state.get("tipDelayMs", 500)), prefs_state.get("tipRegions", {}))

func _on_resized() -> void:
	if _split != null and _split_initialized:
		var total_w := _split.size.x
		if total_w > 930.0:
			_split.split_offset = clampi(_split.split_offset, 0, int(total_w - 400.0))

func _apply_initial_split_ratio() -> void:
	if _split == null or _split.size.x < 940.0:
		return
	var target_left := int(round(_split.size.x * 0.61))
	_split.split_offset = target_left - int(queue_pane.custom_minimum_size.x)
	_split_initialized = true

# ==============================================================================
# Global Undo / Redo (200 entries, 600ms param coalesce, cumulative remove Toast)
# ==============================================================================
func _on_publish_param_changed(key: String) -> void:
	if _param_gesture_key != key:
		_commit_param_gesture()
		_param_gesture_key = key
		# Capture previous snapshot cleanly from cached baseline
		_param_gesture_before = _last_param_snap.duplicate(true)
	_param_gesture_timer.start(0.60)
	_last_param_snap = publish_pane.param_snapshot()

var _last_param_snap: Dictionary = {}

func _commit_param_gesture() -> void:
	if _param_gesture_key.is_empty():
		return
	_param_gesture_timer.stop()
	var after := publish_pane.param_snapshot()
	var before := _param_gesture_before
	var k := _param_gesture_key
	_param_gesture_key = ""
	if JSON.stringify(after) != JSON.stringify(before):
		_push_history({"kind": "param", "label": String(PARAM_LABELS.get(k, "参数调整")), "before": before, "after": after})

func _on_queue_mutated(label: String, kind: String) -> void:
	_commit_param_gesture()
	var after_snap := queue_pane.snapshot_json()
	var before_snap := _last_queue_snap
	_last_queue_snap = after_snap
	if after_snap == before_snap:
		return
	var is_rm := kind.begins_with("queue-rm:")
	_push_history({"kind": "queue-rm" if is_rm else "queue", "label": label, "before": before_snap, "after": after_snap})
	signals.queue_order_changed.emit(queue_pane.order.duplicate(), queue_pane.groups.duplicate(true))
	if is_rm:
		var rm_cnt := int(kind.split(":")[1])
		_rm_streak_count += rm_cnt
		_rm_streak_entries += 1
		_rm_streak_timer.start(5.2)
		modals.show_toast("已从队列移除 %d 个模型（不会删除磁盘文件）" % _rm_streak_count, "撤销", Callable(self, "_undo_remove_streak"))

func _push_history(entry: Dictionary) -> void:
	_undo_stack.append(entry)
	if _undo_stack.size() > 200:
		_undo_stack.remove_at(0)
	_redo_stack.clear()
	if String(entry.get("kind", "")) != "queue-rm" and _rm_streak_entries > 0:
		_rm_streak_timer.stop()
		_rm_streak_count = 0
		_rm_streak_entries = 0

func _undo_remove_streak() -> void:
	if _rm_streak_entries <= 0:
		return
	var k := _rm_streak_entries
	var c := _rm_streak_count
	_rm_streak_timer.stop()
	_rm_streak_count = 0
	_rm_streak_entries = 0
	for _i in k:
		undo_history(true)
	modals.show_toast("已恢复 %d 个模型 · Ctrl+Shift+Z 可重做" % c)

func undo_history(silent: bool = false) -> bool:
	if running or preflight:
		if not silent:
			modals.show_toast("任务运行中，配置已锁定")
		return false
	_commit_param_gesture()
	if _undo_stack.is_empty():
		if not silent:
			modals.show_toast("没有可撤销的操作")
		return false
	var e: Dictionary = _undo_stack.pop_back()
	_apply_history_entry(e, "before")
	_redo_stack.append(e)
	if not silent:
		_rm_streak_timer.stop()
		_rm_streak_count = 0
		_rm_streak_entries = 0
		modals.show_toast("已撤销：%s　·　Ctrl+Shift+Z 重做" % String(e["label"]))
	return true

func redo_history() -> bool:
	if running or preflight:
		modals.show_toast("任务运行中，配置已锁定")
		return false
	_commit_param_gesture()
	if _redo_stack.is_empty():
		modals.show_toast("没有可重做的操作")
		return false
	var e: Dictionary = _redo_stack.pop_back()
	_apply_history_entry(e, "after")
	_undo_stack.append(e)
	modals.show_toast("已重做：%s" % String(e["label"]))
	return true

func _apply_history_entry(e: Dictionary, which: String) -> void:
	if String(e["kind"]) == "param":
		var snap: Dictionary = e[which]
		publish_pane.restore_param_snapshot(snap)
		publish_pane._commit_to_bound_unit("history")
		_last_param_snap = publish_pane.param_snapshot()
	else:
		var snap_str := String(e[which])
		queue_pane.restore_snapshot_json(snap_str)
		_last_queue_snap = queue_pane.snapshot_json()
		publish_pane.bind_active_unit(queue_pane.get_primary_active_unit())

func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if event is InputEventMouseButton and event.pressed:
		modals.hide_tip()
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var focus_owner := get_viewport().gui_get_focus_owner()
	var in_text := (focus_owner is LineEdit) or (focus_owner is TextEdit)

	if event.keycode == KEY_ESCAPE:
		if modals.is_modal_open():
			if modals.current_modal != "safeClose":
				modals.close_modal()
			accept_event()
			return
		modals.close_ctx()
		modals.hide_drop_overlay()
		if not queue_pane.active_ids.is_empty():
			queue_pane.set_active([])
		return

	if in_text or modals.is_modal_open():
		return

	var ctrl: bool = event.ctrl_pressed or event.meta_pressed
	if ctrl and event.keycode == KEY_Z:
		accept_event()
		if event.shift_pressed:
			redo_history()
		else:
			undo_history()
	elif ctrl and event.keycode == KEY_Y:
		accept_event()
		redo_history()
	elif not running and ctrl and event.keycode == KEY_G:
		accept_event()
		queue_pane.group_active()
	elif not running and ctrl and event.keycode == KEY_A:
		accept_event()
		queue_pane.set_active(queue_pane.visible_row_ids())
	elif not running and (event.keycode == KEY_DELETE or event.keycode == KEY_BACKSPACE) and not queue_pane.active_ids.is_empty():
		accept_event()
		queue_pane.remove_units(queue_pane.active_ids.duplicate())

# ==============================================================================
# Context Menus, TopBar Actions, 3D Handoff, Execution Lifecycle
# ==============================================================================
func _open_lang_menu() -> void:
	var gr := _btn_lang.get_global_rect()
	var items: Array = []
	for pair in LANG_OPTIONS:
		var code: String = pair[0]
		var native: String = pair[1]
		items.append({
			"lbl": native,
			"sub": "✓" if code == current_lang else code,
			"cb": func():
				set_language(code)
				signals.language_changed.emit(code)
		})
	modals.open_ctx(Vector2(gr.position.x, gr.end.y + 6.0), items)

func _open_row_context_menu(global_pos: Vector2, _uid: String) -> void:
	var units: Array[Dictionary] = []
	var asset_units: Array[Dictionary] = []
	for id in queue_pane.active_ids:
		var u := queue_pane.get_unit(id)
		if not u.is_empty():
			units.append(u)
			if not queue_pane.is_group(u):
				asset_units.append(u)
	if units.is_empty():
		return
	var items: Array = []
	if units.size() > 1:
		items.append({"lbl": "进入资产编辑 / 场景编排（%d 项）" % units.size(), "cb": func(): _trigger_enter_3d(queue_pane.active_ids.duplicate(), "auto")})
		if asset_units.size() >= 2:
			items.append({"lbl": "打组为多模型工程（%d 个模型）" % asset_units.size(), "sub": "Ctrl+G", "acc": true, "cb": func(): queue_pane.group_active()})
		items.append("---")
		items.append({"lbl": "加入转换", "cb": func(): queue_pane.check_active(true)})
		items.append({"lbl": "移出转换", "cb": func(): queue_pane.check_active(false)})
		items.append("---")
		items.append({"lbl": "从队列移除（%d 项）" % units.size(), "sub": "Delete", "dng": true, "cb": func(): queue_pane.remove_units(queue_pane.active_ids.duplicate())})
	else:
		var u: Dictionary = units[0]
		var uid := String(u["id"])
		if queue_pane.is_group(u):
			items.append({"lbl": "进入 3D 编排（整个工程）", "sub": "双击", "cb": func(): _trigger_enter_3d([uid], "auto")})
			items.append({"lbl": "折叠工程" if bool(u.get("open", false)) else "展开工程", "cb": func(): queue_pane.toggle_group(uid, true)})
			items.append({"lbl": "重命名", "sub": "双击名称", "cb": func(): queue_pane.start_inline_rename_group(uid)})
			items.append("---")
			items.append({"lbl": "移出转换" if bool(u.get("sel", false)) else "加入转换", "cb": func(): queue_pane.toggle_unit_check(uid)})
			items.append({"lbl": "场景体检（首个成员）", "cb": func(): queue_pane.inspect_clicked.emit(uid)})
			items.append("---")
			items.append({"lbl": "解散工程（成员回到列表）", "cb": func(): queue_pane.dissolve_group(uid)})
			items.append({"lbl": "移除工程及其成员", "sub": "Delete", "dng": true, "cb": func(): queue_pane.remove_units([uid])})
		else:
			items.append({"lbl": "场景体检与体积拆解", "cb": func(): queue_pane.inspect_clicked.emit(uid)})
			items.append({"lbl": "进入资产编辑 / 场景编排", "sub": "双击", "cb": func(): _trigger_enter_3d([uid], "auto")})
			if not String(u.get("groupId", "")).is_empty():
				items.append({"lbl": "移出工程", "cb": func(): queue_pane.ungroup_member(uid)})
			else:
				items.append({"lbl": "移出转换" if bool(u.get("sel", false)) else "加入转换", "cb": func(): queue_pane.toggle_unit_check(uid)})
				for gid in queue_pane.groups.keys():
					var gname := String(queue_pane.groups[gid]["name"])
					var tgid := String(gid)
					items.append({"lbl": "加入工程「%s」" % gname, "cb": func(): queue_pane.move_to_group(uid, tgid)})
			items.append("---")
			items.append({"lbl": "在文件夹中定位", "cb": func(): signals.locate_source_requested.emit(uid); modals.show_toast("已定位源文件")})
			items.append({"lbl": "复制完整路径", "cb": func():
				DisplayServer.clipboard_set(String(u.get("path", u.get("name", ""))))
				modals.show_toast("已复制路径")
			})
			items.append("---")
			items.append({"lbl": "从队列移除", "sub": "Delete", "dng": true, "cb": func(): queue_pane.remove_units([uid])})
	modals.open_ctx(global_pos, items)

func _on_new_project_submitted(pname: String, member_ids: Array, open_3d: bool) -> void:
	var g := queue_pane.make_group(member_ids, pname)
	_on_queue_mutated("新建工程", "queue")
	signals.project_created.emit(String(g["id"]), String(g["name"]), PackedStringArray(member_ids), open_3d)
	if open_3d and not member_ids.is_empty():
		_trigger_enter_3d([String(g["id"])], "auto")
	else:
		modals.show_toast("已创建「%s」并展开 · 可长按素材拖入 / 拖出" % String(g["name"]))

func _trigger_enter_3d(ids: Array, initial_mode: String) -> void:
	if running:
		return
	var target_ids := PackedStringArray()
	for id in ids:
		target_ids.append(String(id))
	if target_ids.is_empty():
		if not queue_pane.top_units().is_empty():
			var first_id := String(queue_pane.top_units()[0]["id"])
			queue_pane.set_active([first_id])
			target_ids.append(first_id)
		else:
			# Allow entering empty 3D editor cleanly too
			signals.workspace_enter_3d.emit(PackedStringArray(), initial_mode)
			return
	else:
		queue_pane.set_active(ids)
	signals.workspace_enter_3d.emit(target_ids, initial_mode)

func _on_start_clicked() -> void:
	if running or preflight:
		return
	var units := queue_pane.checked_units()
	if units.is_empty():
		modals.show_toast("请先勾选要转换导出的场景（左侧方框）· 转换将按列表从上到下执行")
		queue_pane.pulse_checks()
		set_status("未选择 · 请勾选左侧方框选择要转换的场景", wb_theme.c("warn"))
		return
	var ordered_ids := PackedStringArray()
	var unit_configs := {}
	var any_pkg_platform := false
	for u in units:
		var uid := String(u["id"])
		ordered_ids.append(uid)
		var ucfg := publish_pane.get_unit_export_config(u).duplicate(true)
		unit_configs[uid] = ucfg
		if bool(ucfg.get("pkg_win", false)) or bool(ucfg.get("pkg_apk", false)):
			any_pkg_platform = true
	if publish_pane.publish_mode == "package" and not any_pkg_platform:
		modals.show_toast("请先在右侧「独立封装 EXE / APK」中开启至少一个目标平台（默认均关闭）")
		set_status("未启用封装目标 · 请先开启 Windows .exe 或 Android .apk", wb_theme.c("warn"))
		return
	var req := {
		"publish_mode": publish_pane.publish_mode,
		"unit_ids": ordered_ids,
		"unit_configs": unit_configs,
		"params": publish_pane.param_snapshot(),
		"output_dir": publish_pane.pkg_output_dir if publish_pane.publish_mode == "package" else publish_pane.output_dir,
		"prefs": prefs_state.duplicate(true),
		"pkg": {
			"win": publish_pane.pkg_win, "apk": publish_pane.pkg_apk,
			"title": publish_pane.pkg_title, "lod": publish_pane.pkg_lod,
			"apk_sh": publish_pane.pkg_apk_sh, "apk_cap_mb": publish_pane.pkg_apk_cap_mb,
			"features": publish_pane.pkg_features.duplicate(true),
			"sign_win": publish_pane.sign_win, "sign_apk": publish_pane.sign_apk,
		},
	}
	signals.start_job_requested.emit(req)

# ==============================================================================
# Public Controller API (called by main_app.gd)
# ==============================================================================
func set_logs_open(open: bool) -> void:
	logs_open = open
	if _log_tw != null and _log_tw.is_valid():
		_log_tw.kill()
	if open:
		_log_wrap.visible = true
		_log_wrap.add_theme_constant_override("margin_bottom", 8)
		_log_tw = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_log_tw.tween_property(_log_wrap, "custom_minimum_size:y", 132.0, 0.18)
	else:
		_log_tw = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_log_tw.tween_property(_log_wrap, "custom_minimum_size:y", 0.0, 0.16)
		_log_tw.tween_callback(func():
			_log_wrap.visible = false
			_log_wrap.add_theme_constant_override("margin_bottom", 0)
		)

func add_log(line: String, col: Color = Color(0, 0, 0, 0)) -> void:
	if _log_text == null:
		return
	var t := Time.get_time_string_from_system()
	var mut_hex := "#" + wb_theme.c("muted").to_html(false)
	var txt_col := col if col.a > 0.01 else wb_theme.c("text2")
	var col_hex := "#" + txt_col.to_html(false)
	_log_text.append_text("[color=%s][%s][/color] [color=%s]%s[/color]\n" % [mut_hex, t, col_hex, line])

func set_status(txt: String, dot_col: Color) -> void:
	_status_lbl.text = txt
	_status_dot.dot_color = dot_col

func set_run_locked(is_locked: bool, is_preflight: bool = false) -> void:
	running = is_locked and not is_preflight
	preflight = is_preflight
	queue_pane.set_locked(is_locked)
	publish_pane.set_locked(is_locked)
	_btn_cancel.disabled = not running
	if running:
		_btn_open_out.visible = false
		telemetry_bar.mark_run_start()
	elif not is_locked:
		telemetry_bar.mark_run_end()
	var b3d := _ws_seg.get_button("editor3d")
	if b3d != null:
		b3d.disabled = is_locked
	_btn_lang.disabled = is_locked
	_ver_pill.disabled = is_locked
	_update_start_button_state()

func update_progress(pct: float, elapsed_sec: float, eta_text: String, status_msg: String) -> void:
	_prog_bar.set_progress(pct)
	_pct_lbl.text = "%d%%" % int(round(pct))
	_elapsed_val.text = _fmt_clock(elapsed_sec)
	_eta_val.text = eta_text
	set_status(status_msg, wb_theme.c("accentHover"))

func finish_job_ui(ok_count: int, fail_count: int, total_out_mb: float, out_path: String = "", canceled: bool = false) -> void:
	set_run_locked(false, false)
	last_output_path = out_path
	_btn_open_out.visible = (ok_count > 0)
	if canceled:
		last_result = "canceled"
		set_status("已取消 · 已完成 %d 项，未完成项未写出任何文件" % ok_count, wb_theme.c("warn"))
		_eta_val.text = "已取消"
	elif fail_count > 0:
		last_result = "partial"
		_prog_bar.set_progress(100.0)
		_pct_lbl.text = "100%"
		set_status("部分完成 · %d 项成功，%d 项失败（可单独重试）" % [ok_count, fail_count], wb_theme.c("danger"))
		_eta_val.text = "已结束"
		if not logs_open:
			set_logs_open(true)
	else:
		last_result = "done"
		_prog_bar.set_progress(100.0)
		_pct_lbl.text = "100%"
		set_status("已完成 · %d 个文件校验通过 · 共 %s" % [ok_count, WorkbenchQueuePane.fmt_size(total_out_mb)], wb_theme.c("success"))
		_eta_val.text = "已完成"
		if not has_completed_once and ok_count > 0:
			has_completed_once = true
			modals.open_star_celebration("输出文件已保存 · 共 %d 项 (%s)" % [ok_count, WorkbenchQueuePane.fmt_size(total_out_mb)])
	queue_pane.render_queue(false)
	_update_start_button_state()

func set_jobs_history(items: Array) -> void:
	jobs_history.clear()
	for it in items:
		if it is Dictionary:
			jobs_history.append(it)
	_jobs_cnt_badge.set_badge(str(jobs_history.size()), "mut", 1)

func update_version_pill(eng_ver: String, has_update: bool, app_ready: bool = false) -> void:
	_ver_eng_lbl.text = "引擎 " + eng_ver
	_ver_new_lbl.visible = has_update
	_ver_dot.dot_color = wb_theme.c("warn") if has_update else (wb_theme.c("accentHover") if app_ready else wb_theme.c("success"))

func add_files_to_queue(entries: Array, record_undo: bool = true, prepend: bool = true) -> void:
	var added_ids: Array[String] = []
	if prepend:
		# Insert in reverse so [e0, e1, ...] appear in original order at the very TOP (indices 0, 1, ...)
		for i in range(entries.size() - 1, -1, -1):
			var e = entries[i]
			if e is Dictionary:
				added_ids.insert(0, queue_pane.add_asset_entry(e, false, true))
	else:
		for e in entries:
			if e is Dictionary:
				added_ids.append(queue_pane.add_asset_entry(e, false, false))
	if added_ids.is_empty():
		return
	queue_pane.active_ids = added_ids
	queue_pane.render_queue(false)
	if prepend:
		queue_pane.scroll_to_top()
	publish_pane.bind_active_unit(queue_pane.get_primary_active_unit())
	_last_param_snap = publish_pane.param_snapshot()
	publish_pane.update_estimate()
	publish_pane._update_floater_warn()
	_update_start_button_state()
	_refresh_idle_status()
	if record_undo:
		_on_queue_mutated("添加素材", "queue")
		modals.show_toast("已添加到列表顶部（%d 项）· 勾选左侧方框后才会参与转换" % added_ids.size())
	else:
		_last_queue_snap = queue_pane.snapshot_json()

func update_asset_thumbnail(target_unit_ids: PackedStringArray, asset_path: String, thumb_path: String) -> void:
	if thumb_path.is_empty():
		return
	var norm_p := asset_path.replace("\\", "/")
	var matched := false
	for uid in target_unit_ids:
		var u := queue_pane.get_unit(String(uid))
		for a in queue_pane.unit_assets(u):
			if norm_p.is_empty() or String(a.get("path", "")).replace("\\", "/") == norm_p:
				a["thumb_path"] = thumb_path
				matched = true
	if not matched and not norm_p.is_empty():
		for a in queue_pane.assets:
			if String(a.get("path", "")).replace("\\", "/") == norm_p:
				a["thumb_path"] = thumb_path
				matched = true
	if matched:
		WorkbenchTheme.invalidate_thumb_cache(thumb_path)
		queue_pane.render_queue(false)

func mark_asset_edited(asset_path: String, cleaned_flag: bool, staged_flag: bool) -> void:
	var changed := false
	for a in queue_pane.assets:
		if String(a.get("path", "")).replace("\\", "/") == asset_path.replace("\\", "/"):
			if cleaned_flag:
				a["cleaned"] = true
			if staged_flag:
				a["staged"] = true
			changed = true
	if changed:
		queue_pane.render_queue(false)
		publish_pane._update_floater_warn()
		if publish_pane.publish_mode == "package":
			publish_pane._rebuild_pkg_features()

func sync_from_i18n(i18n: I18nManager) -> void:
	i18n_ref = i18n
	if i18n != null:
		set_language(i18n.current_lang)

func set_language(lang_code: String) -> void:
	current_lang = lang_code
	var wb: Dictionary = {}
	if i18n_ref != null:
		if i18n_ref.current_lang != lang_code:
			i18n_ref.set_language(lang_code)
		for k in ["native", "wsWorkbench", "wsEditor", "queueTitle", "newProject", "addAsset", "dropHint", "statusExportConfigured", "modeStd", "modePkg", "presetLabel", "formatLabel", "keepLabel", "adaptiveShort", "iterLabel", "colorErrLabel", "effortLabel", "workersLabel", "estLabel", "logsBtn", "jobsBtn", "licBtn", "openOut", "cancelBtn", "startBtn", "startPkg", "mem", "vram", "presetFast", "presetBalanced", "presetHq"]:
			var v := i18n_ref.t("app.workbench." + k, {}, "")
			if not v.is_empty() and v != ("app.workbench." + k):
				wb[k] = v
	if not wb.is_empty():
		for k in wb.keys():
			_wb_locale[k] = String(wb[k])
	_btn_lang.text = String(_wb_locale.get("native", lang_code))
	_ws_seg.set_item_label("workbench", String(_wb_locale.get("wsWorkbench", "工作台")))
	_ws_seg.set_item_label("editor3d", String(_wb_locale.get("wsEditor", "资产编辑 / 场景编排")))
	_btn_logs.text = String(_wb_locale.get("logsBtn", "运行日志"))
	_btn_jobs.text = String(_wb_locale.get("jobsBtn", "任务队列"))
	_btn_licenses.text = String(_wb_locale.get("licBtn", "开源许可"))
	_btn_open_out.text = String(_wb_locale.get("openOut", "打开输出目录"))
	_btn_cancel.text = String(_wb_locale.get("cancelBtn", "取消"))
	queue_pane.set_locale(_wb_locale)
	publish_pane.set_locale(_wb_locale)
	telemetry_bar.set_locale_labels(String(_wb_locale.get("mem", "内存")), String(_wb_locale.get("vram", "显存")))
	_update_start_button_state()

func set_theme_dark(dark: bool) -> void:
	apply_theme(dark)

func set_overlay_layers_visible(v: bool) -> void:
	if modals != null:
		modals.visible = v
	if telemetry_bar != null and telemetry_bar._popup_layer != null:
		telemetry_bar._popup_layer.visible = v
	if queue_pane != null and queue_pane._ghost_layer != null:
		queue_pane._ghost_layer.visible = v

func apply_theme(dark: bool) -> void:
	wb_theme.is_dark = dark
	theme = wb_theme.build_root_theme()
	_bg_rect.color = wb_theme.c("bg")

	# Row 0 TopBar
	_topbar.add_theme_stylebox_override("panel", wb_theme.style_topbar())
	_brand_logo.texture = WorkbenchTheme.get_svg_icon("app-logo", 28)
	_brand_lbl1.add_theme_color_override("font_color", wb_theme.c("ink"))
	_brand_lbl1.add_theme_font_size_override("font_size", 15)
	_brand_lbl2.add_theme_color_override("font_color", wb_theme.c("accentBright"))
	_brand_lbl2.add_theme_font_size_override("font_size", 15)

	wb_theme.apply_button_style(_ver_pill, "ver_pill", true)
	_ver_app_lbl.add_theme_color_override("font_color", wb_theme.c("ink"))
	_ver_app_lbl.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
	_ver_app_lbl.add_theme_font_size_override("font_size", 12)
	_ver_sep.color = wb_theme.c("borderStrong")
	_ver_eng_lbl.add_theme_color_override("font_color", wb_theme.c("text2"))
	_ver_eng_lbl.add_theme_font_size_override("font_size", 12)
	_ver_new_lbl.add_theme_color_override("font_color", wb_theme.c("warnBright"))
	_ver_new_lbl.add_theme_font_size_override("font_size", 11)
	_ver_dot.dot_color = wb_theme.c("success")

	_ws_seg.apply_theme(wb_theme)
	wb_theme.apply_button_style(_btn_prefs, "secondary", false, true)
	_btn_prefs.icon = WorkbenchTheme.get_svg_icon("settings", 15, wb_theme.c("ink"))
	wb_theme.apply_button_style(_btn_theme, "secondary", false, true)
	_btn_theme.icon = WorkbenchTheme.get_svg_icon("moon" if dark else "sun", 15, wb_theme.c("ink"))
	wb_theme.apply_button_style(_btn_lang, "secondary", true)
	_btn_lang.icon = WorkbenchTheme.get_svg_icon("globe", 15, wb_theme.c("ink"))

	# Row 1 Split panes
	queue_pane.apply_theme(wb_theme)
	publish_pane.apply_theme(wb_theme)
	_last_param_snap = publish_pane.param_snapshot()

	# Row 2 Log drawer
	_log_drawer.add_theme_stylebox_override("panel", wb_theme.style_log_drawer())
	var lhd_sb := wb_theme.make_flat(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0, 0, 12, 3)
	lhd_sb.border_width_bottom = 1
	lhd_sb.border_color = wb_theme.c("divider")
	_log_hd.add_theme_stylebox_override("panel", lhd_sb)
	_log_title.add_theme_color_override("font_color", wb_theme.c("muted"))
	_log_title.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
	_log_title.add_theme_font_size_override("font_size", 11)
	wb_theme.apply_button_style(_btn_log_copy, "secondary", true)
	wb_theme.apply_button_style(_btn_log_clear, "secondary", true)
	wb_theme.apply_button_style(_btn_log_close, "secondary", true)
	_log_text.add_theme_font_override("normal_font", WorkbenchTheme.get_mono_font())
	_log_text.add_theme_font_size_override("normal_font_size", 11)

	# Row 3 Footer
	_footer.add_theme_stylebox_override("panel", wb_theme.style_panel_primary(14, 9))
	_status_lbl.add_theme_color_override("font_color", wb_theme.c("ink"))
	_status_lbl.add_theme_font_size_override("font_size", 12)
	for p in [_elapsed_prefix, _eta_prefix]:
		p.add_theme_color_override("font_color", wb_theme.c("muted"))
		p.add_theme_font_size_override("font_size", 12)
	_elapsed_val.add_theme_color_override("font_color", wb_theme.c("ink"))
	_elapsed_val.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
	_elapsed_val.add_theme_font_size_override("font_size", 12)
	_eta_val.add_theme_color_override("font_color", wb_theme.c("accentBright"))
	_eta_val.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
	_eta_val.add_theme_font_size_override("font_size", 12)
	_pct_lbl.add_theme_color_override("font_color", wb_theme.c("accentBright"))
	_pct_lbl.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
	_pct_lbl.add_theme_font_size_override("font_size", 14)
	_prog_bar.apply_theme(wb_theme)

	wb_theme.apply_button_style(_btn_logs, "secondary", true)
	_btn_logs.icon = WorkbenchTheme.get_svg_icon("logs", 14, wb_theme.c("ink"))
	wb_theme.apply_button_style(_btn_jobs, "secondary", true)
	_btn_jobs.icon = WorkbenchTheme.get_svg_icon("layers", 14, wb_theme.c("ink"))
	_jobs_cnt_badge.apply_theme(wb_theme)
	wb_theme.apply_button_style(_btn_licenses, "secondary", true)
	_btn_licenses.icon = WorkbenchTheme.get_svg_icon("license", 14, wb_theme.c("ink"))
	wb_theme.apply_button_style(_btn_open_out, "secondary", true)
	_btn_open_out.icon = WorkbenchTheme.get_svg_icon("folder", 14, wb_theme.c("ink"))
	wb_theme.apply_button_style(_btn_cancel, "danger", true)
	_btn_cancel.icon = WorkbenchTheme.get_svg_icon("stop", 14, wb_theme.c("danger"))

	# Row 4 Telemetry & Modals
	telemetry_bar.apply_theme(wb_theme)
	modals.apply_theme(wb_theme)
	_update_start_button_state()
	_refresh_idle_status()

func _update_start_button_state() -> void:
	if _btn_start == null or wb_theme == null:
		return
	var is_pkg := (publish_pane.publish_mode == "package")
	if running or preflight:
		_btn_start.text = "封装中…" if is_pkg else "转换中…"
		_btn_start.disabled = true
		wb_theme.apply_button_style(_btn_start, "primary", false)
		_btn_start.icon = WorkbenchTheme.get_svg_icon("play", 15, wb_theme.c("disabledText"))
		return
	_btn_start.text = String(_wb_locale.get("startPkg", "开始封装")) if is_pkg else String(_wb_locale.get("startBtn", "开始转换"))
	var top_empty := queue_pane.top_units().is_empty()
	var none_checked := queue_pane.checked_units().is_empty()
	_btn_start.disabled = top_empty
	# Soft-disabled when queue has items but 0 checked: STILL CLICKABLE -> Toast + pulse checkboxes!
	if none_checked and not top_empty:
		wb_theme.apply_button_style(_btn_start, "primary_soft_disabled", false)
		_btn_start.icon = WorkbenchTheme.get_svg_icon("play", 15, wb_theme.c("disabledText"))
		_btn_start.tooltip_text = "请先勾选左侧方框，选择要转换的场景"
	else:
		wb_theme.apply_button_style(_btn_start, "primary", false)
		_btn_start.icon = WorkbenchTheme.get_svg_icon("play", 15, wb_theme.c("accentText"))
		_btn_start.tooltip_text = "按列表从上到下依次转换已勾选项"

func _refresh_idle_status() -> void:
	if running or preflight or not last_result.is_empty():
		return
	if queue_pane.top_units().is_empty():
		set_status("就绪 · 请先添加素材", wb_theme.c("muted"))
		return
	var c := queue_pane.checked_units().size()
	if c > 0:
		var verb := "导出" if publish_pane.publish_mode == "standard" else "封装"
		set_status("就绪 · 已勾选 %d 项，将按列表从上到下%s" % [c, verb], wb_theme.c("success"))
	else:
		set_status("未选择 · 请勾选左侧方框选择要转换的场景", wb_theme.c("muted"))

static func _fmt_clock(sec: float) -> String:
	var s := maxi(0, int(round(sec)))
	return "%02d:%02d" % [s / 60, s % 60]
