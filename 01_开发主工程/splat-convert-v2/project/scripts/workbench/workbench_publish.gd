class_name WorkbenchPublishPane
extends PanelContainer

## RightPane_Publish — Standard Format Export (Mode A) & Standalone EXE/APK Packaging (Mode B)
## with fixed PublishFoot (never scrolls, always visible even at 1180x760!).
##
## Implements all finalized decisions from HANDOFF.md & component-spec.md:
## - 3 compact icon-free presets (快速 / 均衡 / 高质) strictly mutually exclusive with params
## - 6px amber dirty dots + preset diff summary + 1-click restore link
## - 7 format chips (SOG / SPZ / PLY / 压缩 PLY / HTML / Voxel / CSV) with format-adaptive graying/swapping
## - Exposed 2x2 grid + concise thread hint ("本机检测到 N 个 CPU 线程")
## - Collapsible SH & Codec drawer ("限制球谐阶数上限", SH 0-4, SPZ max 3 warning)
## - Collapsible Batch Floaters drawer (header toggle, skip-cleaned warning, 3 scrub boxes)
## - Mode B: Windows .exe + Android .apk platform cards (min 1), App identity, feature chips
##   (locked 🔒 + [去编排] when un-staged), Mobile budget (LOD / APK SH / cap >= 42MB), Signing drawer
## - Fixed PublishFoot with live SizeEstimateCard (range, save%, bar, cap line, 3-tier feedback)

signal param_changed(key: String)
signal publish_mode_changed(mode: String)
signal browse_output_requested(mode: String)
signal enter_3d_stage_requested()
signal toast_requested(msg: String)
signal tip_hover_changed(tip_key: String, region: String, anchor: Control)

const FORMATS := [
	{"id": "sog", "name": "SOG", "suffix": ".sog", "desc": "SOG / SuperSplat 优化包", "bpp": 14.0, "sog": true, "voxel": false, "capMode": "loop"},
	{"id": "spz", "name": "SPZ", "suffix": ".spz", "desc": "SPZ / Niantic 压缩格式", "bpp": 18.0, "sog": false, "voxel": false, "capMode": "analytic"},
	{"id": "ply", "name": "PLY", "suffix": ".ply", "desc": "PLY / 标准无损格式", "bpp": 248.0, "sog": false, "voxel": false, "capMode": "analytic"},
	{"id": "cply", "name": "压缩 PLY", "suffix": ".compressed.ply", "desc": "压缩 PLY（量化位置与属性）", "bpp": 48.0, "sog": false, "voxel": false, "capMode": "analytic"},
	{"id": "html", "name": "HTML", "suffix": ".html", "desc": "HTML / 内嵌查看器", "bpp": 15.0, "sog": true, "voxel": false, "capMode": "loop"},
	{"id": "voxel", "name": "Voxel", "suffix": ".voxel.zip", "desc": "体素 ZIP / 碰撞数据", "bpp": 10.0, "sog": false, "voxel": true, "capMode": "none"},
	{"id": "csv", "name": "CSV", "suffix": ".csv", "desc": "CSV / 表格数据", "bpp": 180.0, "sog": false, "voxel": false, "capMode": "none"},
]

const PKG_FEATS := [
	["turntable", "转台", ""],
	["bird", "小鸟飞行", ""],
	["fp", "第一人称", "需碰撞网格"],
	["tp", "第三人称", "需碰撞网格"],
	["path", "轨迹漫游", "需编排轨迹"],
	["hotspot", "热点切景", "需编排热点"],
	["skybox", "天空球", ""],
]

const SH_REST := [0.0, 9.0, 24.0, 45.0, 72.0]

var cpu_threads: int = 16
var default_workers: int = 13
var presets: Dictionary = {}

# Reactive export/packaging parameter state
var publish_mode: String = "standard" # "standard" | "package"
var active_preset: Variant = "balanced" # "fast" | "balanced" | "hq" | null
var base_preset: String = "balanced"
var format_id: String = "sog"
var selected_formats: Array[String] = ["sog"]
var keep_pct: int = 100
var adaptive: bool = true
var size_cap: bool = false
var size_cap_mb: int = 80
var min_keep: int = 20
var max_attempts: int = 3
var iterations: int = 10
var color_err: int = 5
var effort: int = -1
var workers: int = 13
var voxel_mm: int = 50 # 0.05 m
var opacity_pct: int = 10 # 0.10
var sh_limit_enabled: bool = false
var sh_band: int = 1
var sog_ver: int = 3
var spz_ver: int = 4
var ply_logit: bool = false
var html_unbundled: bool = false
var floaters_enabled: bool = false
var floaters_skip_cleaned: bool = true
var floater_voxel: float = 0.050
var floater_opacity: float = 0.10
var floater_min_contrib: float = 0.004
var output_dir: String = ""

# Mode B state (BOTH Windows EXE and Android APK are OFF by default!)
var pkg_win: bool = false
var pkg_apk: bool = false
var pkg_title: String = "展览馆 · 数字孪生导览"
var pkg_cover: String = "启动封面：cover_1920x1080.png"
var pkg_lod: String = "mid"
var pkg_apk_sh: int = 1
var pkg_apk_cap_mb: int = 120
var pkg_features: Dictionary = {"turntable": true, "bird": true, "fp": true, "tp": false, "path": true, "hotspot": true, "skybox": true}
var sign_win: String = "none" # "none" | "cert" | "cloud"
var sign_apk: String = "debug" # "debug" | "release"
var pkg_output_dir: String = ""

# Per-project / per-asset locked export parameter binding
var bound_unit_id: String = ""
var _suppress_bind_commit: bool = false

var locked: bool = false
var _theme: WorkbenchTheme
var _queue_ref: WorkbenchQueuePane

# Target-binding strip + Top + Lock
var _bind_bar: PanelContainer
var _bind_ic: TextureRect
var _bind_lbl: Label
var _bind_badge: WorkbenchAtoms.WbBadge
var _mode_seg: WorkbenchAtoms.WbSegmented
var _lock_banner: PanelContainer
var _lock_ic: TextureRect
var _lock_lbl: Label

# Mode A widgets
var _std_scroll: ScrollContainer
var _std_body: VBoxContainer
var _preset_lbl: Label
var _preset_badge: WorkbenchAtoms.WbBadge
var _preset_seg: WorkbenchAtoms.WbSegmented
var _preset_diff_row: HFlowContainer
var _fmt_lbl: Label
var _fmt_desc_lbl: Label
var _fmt_chips_wrap: HFlowContainer
var _fmt_chips: Dictionary = {}

var _core_card: PanelContainer
var _sl_keep: WorkbenchAtoms.WbScrubSlider
var _tog_adaptive: WorkbenchAtoms.WbToggle
var _lbl_adaptive: Label
var _dot_adaptive: WorkbenchAtoms.WbDirtyDot
var _tog_cap: WorkbenchAtoms.WbToggle
var _lbl_cap: Label
var _dot_cap: WorkbenchAtoms.WbDirtyDot
var _box_cap_mb: WorkbenchAtoms.WbScrubBox
var _core_div: ColorRect
var _sog_dual: GridContainer
var _sl_iter: WorkbenchAtoms.WbScrubSlider
var _sl_color_err: WorkbenchAtoms.WbScrubSlider
var _voxel_dual: GridContainer
var _sl_voxel: WorkbenchAtoms.WbScrubSlider
var _sl_opacity: WorkbenchAtoms.WbScrubSlider
var _sl_effort: WorkbenchAtoms.WbScrubSlider
var _sl_workers: WorkbenchAtoms.WbScrubSlider
var _workers_hint_lbl: Label
var _fmt_hint_lbl: Label

var _drawer_sh: WorkbenchAtoms.WbCollapsibleDrawer
var _sh_badge: WorkbenchAtoms.WbBadge
var _tog_sh_limit: WorkbenchAtoms.WbToggle
var _sh_band_seg: WorkbenchAtoms.WbSegmented
var _box_min_keep: WorkbenchAtoms.WbScrubBox
var _box_max_try: WorkbenchAtoms.WbScrubBox
var _opt_sog_ver: OptionButton
var _opt_spz_ver: OptionButton
var _chk_ply_logit: CheckBox
var _chk_html_unbundled: CheckBox

var _drawer_floaters: WorkbenchAtoms.WbCollapsibleDrawer
var _tog_floaters: WorkbenchAtoms.WbToggle
var _floater_warn_box: PanelContainer
var _floater_warn_lbl: Label
var _chk_skip_cleaned: CheckBox
var _box_fl_voxel: WorkbenchAtoms.WbScrubBox
var _box_fl_opacity: WorkbenchAtoms.WbScrubBox
var _box_fl_contrib: WorkbenchAtoms.WbScrubBox

# Mode B widgets
var _pkg_scroll: ScrollContainer
var _pkg_body: VBoxContainer
var _plat_win_card: PanelContainer
var _plat_apk_card: PanelContainer
var _plat_win_chk: WorkbenchAtoms.WbTriCheck
var _plat_apk_chk: WorkbenchAtoms.WbTriCheck
var _plat_win_ic: TextureRect
var _plat_apk_ic: TextureRect
var _pkg_title_le: LineEdit
var _pkg_cover_le: LineEdit
var _pkg_feat_wrap: HFlowContainer
var _pkg_feat_badge: WorkbenchAtoms.WbBadge
var _lod_seg: WorkbenchAtoms.WbSegmented
var _apk_sh_seg: WorkbenchAtoms.WbSegmented
var _box_apk_cap: WorkbenchAtoms.WbScrubBox
var _apk_cap_warn: Label
var _drawer_sign: WorkbenchAtoms.WbCollapsibleDrawer
var _sign_badge: WorkbenchAtoms.WbBadge
var _sign_win_seg: WorkbenchAtoms.WbSegmented
var _sign_win_note: PanelContainer
var _sign_win_note_lbl: Label
var _sign_apk_seg: WorkbenchAtoms.WbSegmented
var _sign_apk_box: VBoxContainer
var _sign_apk_note: PanelContainer
var _sign_apk_note_lbl: Label

# Fixed PublishFoot (always visible, never scrolls!)
var _std_foot: PanelContainer
var _out_path_wrap: PanelContainer
var _out_path_ic: TextureRect
var _out_path_le: LineEdit
var _out_path_auto_lbl: Label
var _btn_browse_std: Button
var _est_card: PanelContainer
var _est_title_lbl: Label
var _est_scope_lbl: Label
var _est_saved_badge: WorkbenchAtoms.WbBadge
var _est_main_val: Label
var _est_orig_val: Label
var _est_bar_ctrl: _EstRatioBar
var _est_cap_fb_row: HFlowContainer

var _pkg_foot: PanelContainer
var _pkg_est_card: PanelContainer
var _pkg_exe_row: HBoxContainer
var _pkg_apk_row: HBoxContainer
var _pkg_exe_bar: _StackBar
var _pkg_apk_bar: _StackBar
var _pkg_exe_val: Label
var _pkg_apk_val: Label
var _pkg_path_wrap: PanelContainer
var _pkg_path_ic: TextureRect
var _pkg_path_le: LineEdit
var _btn_browse_pkg: Button

var _locale: Dictionary = {
	"modeStd": "标准格式导出", "modePkg": "独立封装 EXE / APK",
	"presetLabel": "画质预设", "formatLabel": "导出格式",
	"keepLabel": "保留点数", "adaptiveShort": "自适应抽稀",
	"iterLabel": "SH 聚类迭代", "colorErrLabel": "SH 色差目标",
	"effortLabel": "WebP 强度", "workersLabel": "编码线程数",
	"estLabel": "预估输出体积",
	"presetFast": "快速", "presetBalanced": "均衡", "presetHq": "高质",
}


class _EstRatioBar extends Control:
	var fill_pct: float = 12.0
	var show_cap: bool = false
	var cap_pct: float = 50.0
	var _theme: WorkbenchTheme

	func _init() -> void:
		custom_minimum_size = Vector2(60, 7)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		if _theme == null:
			return
		var bg := StyleBoxFlat.new()
		bg.bg_color = _theme.c("subCardBg")
		bg.set_corner_radius_all(4)
		draw_style_box(bg, Rect2(Vector2.ZERO, size))
		if fill_pct > 0.1:
			var fg := StyleBoxFlat.new()
			fg.bg_color = _theme.c("accentHover")
			fg.set_corner_radius_all(4)
			draw_style_box(fg, Rect2(0, 0, size.x * clampf(fill_pct / 100.0, 0.02, 1.0), size.y))
		if show_cap:
			var cx := size.x * clampf(cap_pct / 100.0, 0.03, 0.98)
			draw_rect(Rect2(cx - 1.0, 0, 2.0, size.y), _theme.c("danger"))


class _StackBar extends Control:
	var segs: Array[float] = [20.0, 66.0, 10.0]
	var _theme: WorkbenchTheme

	func _init() -> void:
		custom_minimum_size = Vector2(60, 9)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		if _theme == null:
			return
		var bg := StyleBoxFlat.new()
		bg.bg_color = _theme.c("cardBg")
		bg.set_corner_radius_all(5)
		draw_style_box(bg, Rect2(Vector2.ZERO, size))
		var cols := [_theme.c("stackShell"), _theme.c("accentHover"), _theme.c("stackRes")]
		var x := 0.0
		for i in mini(segs.size(), cols.size()):
			var w := size.x * clampf(segs[i] / 100.0, 0.0, 1.0)
			if w > 1.0:
				draw_rect(Rect2(x, 0, maxf(1.0, w - 1.0), size.y), cols[i])
			x += w


func _init() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	custom_minimum_size = Vector2(400, 0)
	clip_contents = true

	cpu_threads = maxi(2, OS.get_processor_count())
	default_workers = maxi(1, int(round(float(cpu_threads) * 0.8)))
	workers = default_workers
	presets = {
		"fast": {"name": "快速", "keep": 100, "adaptive": false, "iterations": 3, "colorErr": 8, "effort": 0, "workers": default_workers, "sizeCap": false, "shLimitEnabled": false},
		"balanced": {"name": "均衡", "keep": 100, "adaptive": true, "iterations": 10, "colorErr": 5, "effort": -1, "workers": default_workers, "sizeCap": false, "shLimitEnabled": false},
		"hq": {"name": "高质", "keep": 100, "adaptive": true, "iterations": 20, "colorErr": 3, "effort": 9, "workers": default_workers, "sizeCap": false, "shLimitEnabled": false},
	}

	var exe_path := OS.get_executable_path()
	var base_dir := ProjectSettings.globalize_path("res://..").simplify_path() if exe_path.get_file().to_lower().begins_with("godot") else exe_path.get_base_dir()
	output_dir = base_dir.path_join("data/exports").replace("\\", "/")
	pkg_output_dir = base_dir.path_join("data/releases").replace("\\", "/")

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 0)
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(root)

	# 0. Per-Project Locked Export Target Strip
	var bind_m := MarginContainer.new()
	bind_m.add_theme_constant_override("margin_left", 14)
	bind_m.add_theme_constant_override("margin_right", 14)
	bind_m.add_theme_constant_override("margin_top", 10)
	bind_m.add_theme_constant_override("margin_bottom", 0)
	root.add_child(bind_m)

	_bind_bar = PanelContainer.new()
	_bind_bar.custom_minimum_size = Vector2(0, 30)
	bind_m.add_child(_bind_bar)
	var bhb := HBoxContainer.new()
	bhb.add_theme_constant_override("separation", 7)
	_bind_bar.add_child(bhb)
	_bind_ic = TextureRect.new()
	_bind_ic.custom_minimum_size = Vector2(14, 14)
	_bind_ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_bind_ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bhb.add_child(_bind_ic)
	_bind_lbl = Label.new()
	_bind_lbl.text = "默认导出参数（选中左侧条目可单独配置）"
	_bind_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_bind_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	bhb.add_child(_bind_lbl)
	_bind_badge = WorkbenchAtoms.WbBadge.new("默认参数", "mut", false, true)
	bhb.add_child(_bind_badge)

	# 1. Mode Switch Bar
	var top_m := MarginContainer.new()
	top_m.add_theme_constant_override("margin_left", 14)
	top_m.add_theme_constant_override("margin_right", 14)
	top_m.add_theme_constant_override("margin_top", 8)
	top_m.add_theme_constant_override("margin_bottom", 0)
	root.add_child(top_m)

	_mode_seg = WorkbenchAtoms.WbSegmented.new(true)
	_mode_seg.set_items([
		{"id": "standard", "label": "标准格式导出"},
		{"id": "package", "label": "独立封装 EXE / APK"},
	])
	_mode_seg.set_active("standard")
	_mode_seg.selected.connect(func(id: Variant): set_publish_mode(String(id)))
	top_m.add_child(_mode_seg)

	# Lock Banner (shown during preflight / running)
	var lb_m := MarginContainer.new()
	lb_m.add_theme_constant_override("margin_left", 14)
	lb_m.add_theme_constant_override("margin_right", 14)
	lb_m.add_theme_constant_override("margin_top", 8)
	lb_m.visible = false
	root.add_child(lb_m)
	_lock_banner = PanelContainer.new()
	var lbhb := HBoxContainer.new()
	lbhb.add_theme_constant_override("separation", 8)
	_lock_banner.add_child(lbhb)
	_lock_ic = TextureRect.new()
	_lock_ic.custom_minimum_size = Vector2(14, 14)
	_lock_ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_lock_ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	lbhb.add_child(_lock_ic)
	_lock_lbl = Label.new()
	_lock_lbl.text = "任务运行中 · 导出配置已锁定，取消或完成后可再次修改"
	lbhb.add_child(_lock_lbl)
	lb_m.add_child(_lock_banner)

	# 2A. Scrollable Mode A Body
	_std_scroll = ScrollContainer.new()
	_std_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_std_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_std_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(_std_scroll)

	var sm := MarginContainer.new()
	sm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sm.add_theme_constant_override("margin_left", 14)
	sm.add_theme_constant_override("margin_right", 14)
	sm.add_theme_constant_override("margin_top", 10)
	sm.add_theme_constant_override("margin_bottom", 12)
	_std_scroll.add_child(sm)

	_std_body = VBoxContainer.new()
	_std_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_std_body.add_theme_constant_override("separation", 10)
	sm.add_child(_std_body)

	_build_mode_a_body()

	# 2B. Scrollable Mode B Body
	_pkg_scroll = ScrollContainer.new()
	_pkg_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pkg_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_pkg_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_pkg_scroll.visible = false
	root.add_child(_pkg_scroll)

	var pm := MarginContainer.new()
	pm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pm.add_theme_constant_override("margin_left", 14)
	pm.add_theme_constant_override("margin_right", 14)
	pm.add_theme_constant_override("margin_top", 10)
	pm.add_theme_constant_override("margin_bottom", 12)
	_pkg_scroll.add_child(pm)

	_pkg_body = VBoxContainer.new()
	_pkg_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pkg_body.add_theme_constant_override("separation", 10)
	pm.add_child(_pkg_body)

	_build_mode_b_body()

	# 3. Fixed PublishFoot (Mode A + Mode B) — NEVER scrolls!
	_build_publish_foot_std(root)
	_build_publish_foot_pkg(root)

func bind_queue(q: WorkbenchQueuePane) -> void:
	_queue_ref = q
	update_estimate()
	_update_floater_warn()
	_rebuild_pkg_features()

func _attach_tip(ctrl: Control, key: String, region: String = "output") -> void:
	ctrl.mouse_entered.connect(func(): tip_hover_changed.emit(key, region, ctrl))
	ctrl.mouse_exited.connect(func(): tip_hover_changed.emit("", region, ctrl))

func _build_mode_a_body() -> void:
	# Compact 3-Preset Bar (NO icons, strictly mutually exclusive with params)
	var p_sec := VBoxContainer.new()
	p_sec.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	p_sec.add_theme_constant_override("separation", 5)
	_std_body.add_child(p_sec)
	_attach_tip(p_sec, "preset")

	var p_hd := HBoxContainer.new()
	p_sec.add_child(p_hd)
	_preset_lbl = Label.new()
	_preset_lbl.text = "画质预设"
	p_hd.add_child(_preset_lbl)
	var sp1 := Control.new()
	sp1.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p_hd.add_child(sp1)
	_preset_badge = WorkbenchAtoms.WbBadge.new("预设：均衡", "acc", false)
	p_hd.add_child(_preset_badge)

	_preset_seg = WorkbenchAtoms.WbSegmented.new(true)
	_preset_seg.set_items([
		{"id": "fast", "label": "快速"},
		{"id": "balanced", "label": "均衡"},
		{"id": "hq", "label": "高质"},
	])
	_preset_seg.set_active("balanced")
	_preset_seg.selected.connect(func(id: Variant): apply_preset(String(id)))
	p_sec.add_child(_preset_seg)

	_preset_diff_row = HFlowContainer.new()
	_preset_diff_row.add_theme_constant_override("h_separation", 5)
	_preset_diff_row.add_theme_constant_override("v_separation", 2)
	p_sec.add_child(_preset_diff_row)

	# 7 Format Chips
	var f_sec := VBoxContainer.new()
	f_sec.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	f_sec.add_theme_constant_override("separation", 5)
	_std_body.add_child(f_sec)
	_attach_tip(f_sec, "format")

	var f_hd := HBoxContainer.new()
	f_sec.add_child(f_hd)
	_fmt_lbl = Label.new()
	_fmt_lbl.text = "导出格式"
	f_hd.add_child(_fmt_lbl)
	var sp2 := Control.new()
	sp2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	f_hd.add_child(sp2)
	_fmt_desc_lbl = Label.new()
	_fmt_desc_lbl.text = "SOG / SuperSplat 优化包"
	f_hd.add_child(_fmt_desc_lbl)

	_fmt_chips_wrap = HFlowContainer.new()
	_fmt_chips_wrap.add_theme_constant_override("h_separation", 5)
	_fmt_chips_wrap.add_theme_constant_override("v_separation", 5)
	f_sec.add_child(_fmt_chips_wrap)
	for f in FORMATS:
		var fid := String(f["id"])
		var btn := Button.new()
		btn.text = String(f["name"])
		btn.custom_minimum_size = Vector2(0, 26)
		btn.tooltip_text = "%s（点击可多选叠加，导出时依次生成）" % String(f["desc"])
		btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		btn.pressed.connect(func(): toggle_format(fid))
		_fmt_chips_wrap.add_child(btn)
		_fmt_chips[fid] = btn

	# Core Exposed Parameters Subcard
	_core_card = PanelContainer.new()
	_core_card.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_std_body.add_child(_core_card)
	var cvb := VBoxContainer.new()
	cvb.add_theme_constant_override("separation", 9)
	_core_card.add_child(cvb)

	# Keep Points Ratio
	_sl_keep = WorkbenchAtoms.WbScrubSlider.new("保留点数", 1.0, 100.0, 100.0, 1.0, func(v: float) -> String: return "%d%%" % int(round(v)))
	_sl_keep.value_changed.connect(func(v: float): _on_param_mut("keep", int(round(v))))
	_attach_tip(_sl_keep, "keep")
	cvb.add_child(_sl_keep)

	# Adaptive Decimation + Hard Size Cap row
	var cap_row := HFlowContainer.new()
	cap_row.add_theme_constant_override("h_separation", 10)
	cap_row.add_theme_constant_override("v_separation", 6)
	cvb.add_child(cap_row)

	var ad_box := HBoxContainer.new()
	ad_box.add_theme_constant_override("separation", 6)
	_attach_tip(ad_box, "adaptive")
	_tog_adaptive = WorkbenchAtoms.WbToggle.new(true)
	_tog_adaptive.toggled.connect(func(on: bool): _on_param_mut("adaptive", on))
	ad_box.add_child(_tog_adaptive)
	_lbl_adaptive = Label.new()
	_lbl_adaptive.text = "自适应抽稀"
	ad_box.add_child(_lbl_adaptive)
	_dot_adaptive = WorkbenchAtoms.WbDirtyDot.new()
	ad_box.add_child(_dot_adaptive)
	cap_row.add_child(ad_box)

	var sp_cap := Control.new()
	sp_cap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sp_cap.custom_minimum_size = Vector2(8, 1)
	cap_row.add_child(sp_cap)

	var sc_box := HBoxContainer.new()
	sc_box.add_theme_constant_override("separation", 6)
	_attach_tip(sc_box, "advTargetCap")
	_tog_cap = WorkbenchAtoms.WbToggle.new(false)
	_tog_cap.toggled.connect(func(on: bool): _on_toggle_size_cap(on))
	sc_box.add_child(_tog_cap)
	_lbl_cap = Label.new()
	_lbl_cap.text = "体积上限"
	sc_box.add_child(_lbl_cap)
	_dot_cap = WorkbenchAtoms.WbDirtyDot.new()
	sc_box.add_child(_dot_cap)
	_box_cap_mb = WorkbenchAtoms.WbScrubBox.new(80.0, 5.0, 10240.0, 1.0, 0, "MB", 46)
	_box_cap_mb.set_dim_off(true)
	_box_cap_mb.value_changed.connect(func(v: float):
		size_cap_mb = clampi(int(round(v)), 5, 10240)
		if not size_cap:
			size_cap = true
		active_preset = null
		sync_controls()
		_commit_to_bound_unit("sizeCapMb")
		param_changed.emit("sizeCapMb")
	)
	sc_box.add_child(_box_cap_mb)
	cap_row.add_child(sc_box)

	_core_div = ColorRect.new()
	_core_div.custom_minimum_size = Vector2(0, 1)
	cvb.add_child(_core_div)

	# Row 1: SH Iterations | SH Color Error (swaps to Voxel Size | Opacity when format == voxel)
	_sog_dual = GridContainer.new()
	_sog_dual.columns = 2
	_sog_dual.add_theme_constant_override("h_separation", 12)
	cvb.add_child(_sog_dual)

	_sl_iter = WorkbenchAtoms.WbScrubSlider.new("SH 聚类迭代", 1.0, 100.0, 10.0, 1.0, func(v: float) -> String: return str(int(round(v))))
	_sl_iter.value_changed.connect(func(v: float): _on_param_mut("iterations", int(round(v))))
	_attach_tip(_sl_iter, "iterations")
	_sog_dual.add_child(_sl_iter)

	_sl_color_err = WorkbenchAtoms.WbScrubSlider.new("SH 色差目标", 1.0, 20.0, 5.0, 1.0, func(v: float) -> String: return str(int(round(v))))
	_sl_color_err.value_changed.connect(func(v: float): _on_param_mut("colorErr", int(round(v))))
	_attach_tip(_sl_color_err, "colorErr")
	_sog_dual.add_child(_sl_color_err)

	_voxel_dual = GridContainer.new()
	_voxel_dual.columns = 2
	_voxel_dual.add_theme_constant_override("h_separation", 12)
	_voxel_dual.visible = false
	cvb.add_child(_voxel_dual)

	_sl_voxel = WorkbenchAtoms.WbScrubSlider.new("体素边长", 5.0, 500.0, 50.0, 1.0, func(v: float) -> String: return "%.2f m" % (v / 1000.0))
	_sl_voxel.allow_inline_edit = false
	_sl_voxel.value_changed.connect(func(v: float): _on_param_mut("voxel", int(round(v))))
	_attach_tip(_sl_voxel, "voxel")
	_voxel_dual.add_child(_sl_voxel)

	_sl_opacity = WorkbenchAtoms.WbScrubSlider.new("不透明度阈值", 0.0, 100.0, 10.0, 1.0, func(v: float) -> String: return "%.2f" % (v / 100.0))
	_sl_opacity.allow_inline_edit = false
	_sl_opacity.value_changed.connect(func(v: float): _on_param_mut("opacity", int(round(v))))
	_attach_tip(_sl_opacity, "opacity")
	_voxel_dual.add_child(_sl_opacity)

	# Row 2: WebP Effort | Encoding Workers
	var row2 := GridContainer.new()
	row2.columns = 2
	row2.add_theme_constant_override("h_separation", 12)
	cvb.add_child(row2)

	_sl_effort = WorkbenchAtoms.WbScrubSlider.new("WebP 强度", -1.0, 9.0, -1.0, 1.0, func(v: float) -> String: return "默认" if int(round(v)) < 0 else str(int(round(v))))
	_sl_effort.value_changed.connect(func(v: float): _on_param_mut("effort", int(round(v))))
	_attach_tip(_sl_effort, "effort")
	row2.add_child(_sl_effort)

	_sl_workers = WorkbenchAtoms.WbScrubSlider.new("编码线程数", 0.0, float(cpu_threads), float(default_workers), 1.0, func(v: float) -> String:
		var n := int(round(v))
		return "串行" if n == 0 else ("%d 线程" % n)
	)
	_sl_workers.value_changed.connect(func(v: float): _on_param_mut("workers", int(round(v))))
	_attach_tip(_sl_workers, "workers")
	row2.add_child(_sl_workers)

	# Concise thread hint ONLY (Decision #3)
	_workers_hint_lbl = Label.new()
	_workers_hint_lbl.text = "本机检测到 %d 个 CPU 线程" % cpu_threads
	_workers_hint_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	cvb.add_child(_workers_hint_lbl)

	_fmt_hint_lbl = Label.new()
	_fmt_hint_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_fmt_hint_lbl.visible = false
	cvb.add_child(_fmt_hint_lbl)

	# Drawer 1: SH Limit & Codec Tuning (collapsed by default)
	_drawer_sh = WorkbenchAtoms.WbCollapsibleDrawer.new("球谐阶数上限与编码细调")
	_sh_badge = WorkbenchAtoms.WbBadge.new("SH: 跟随原始 · SOG v3", "mut", false)
	_drawer_sh.right_slot.add_child(_sh_badge)
	_std_body.add_child(_drawer_sh)

	var sh_row := HBoxContainer.new()
	_attach_tip(sh_row, "sh")
	var sh_lbl := Label.new()
	sh_lbl.text = "限制球谐阶数上限" # Concise copy ONLY (Decision #3)
	sh_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sh_row.add_child(sh_lbl)
	_tog_sh_limit = WorkbenchAtoms.WbToggle.new(false)
	_tog_sh_limit.toggled.connect(func(on: bool):
		_on_param_mut("shLimitEnabled", on)
		_drawer_sh.call_deferred("refresh_open_height")
	)
	sh_row.add_child(_tog_sh_limit)
	_drawer_sh.body_box.add_child(sh_row)

	_sh_band_seg = WorkbenchAtoms.WbSegmented.new(true)
	_sh_band_seg.set_items([
		{"id": 0, "label": "SH 0", "tip": "仅基础色"},
		{"id": 1, "label": "SH 1"},
		{"id": 2, "label": "SH 2"},
		{"id": 3, "label": "SH 3"},
		{"id": 4, "label": "SH 4", "tip": "SOG v3 / PLY 支持；SPZ 最高 3 阶"},
	])
	_sh_band_seg.set_active(1)
	_sh_band_seg.visible = false
	_sh_band_seg.selected.connect(func(id: Variant): _on_param_mut("shBand", int(id)))
	_drawer_sh.body_box.add_child(_sh_band_seg)

	var sh_div := ColorRect.new()
	sh_div.custom_minimum_size = Vector2(0, 1)
	sh_div.name = "ShDiv"
	_drawer_sh.body_box.add_child(sh_div)

	var cap_grid := GridContainer.new()
	cap_grid.columns = 2
	cap_grid.add_theme_constant_override("h_separation", 10)
	_drawer_sh.body_box.add_child(cap_grid)

	var mk_hb := HBoxContainer.new()
	_attach_tip(mk_hb, "advMinKeep")
	var mk_l := Label.new()
	mk_l.text = "上限最低保留"
	mk_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mk_hb.add_child(mk_l)
	_box_min_keep = WorkbenchAtoms.WbScrubBox.new(20.0, 5.0, 95.0, 1.0, 0, "%", 38)
	_box_min_keep.value_changed.connect(func(v: float):
		min_keep = clampi(int(round(v)), 5, 95)
		sync_controls()
		_commit_to_bound_unit("minKeep")
		param_changed.emit("minKeep")
	)
	mk_hb.add_child(_box_min_keep)
	cap_grid.add_child(mk_hb)

	var mt_hb := HBoxContainer.new()
	var mt_l := Label.new()
	mt_l.text = "最多试算轮次"
	mt_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mt_hb.add_child(mt_l)
	_box_max_try = WorkbenchAtoms.WbScrubBox.new(3.0, 1.0, 6.0, 1.0, 0, "次", 32)
	_box_max_try.value_changed.connect(func(v: float):
		max_attempts = clampi(int(round(v)), 1, 6)
		sync_controls()
		_commit_to_bound_unit("maxAttempts")
		param_changed.emit("maxAttempts")
	)
	mt_hb.add_child(_box_max_try)
	cap_grid.add_child(mt_hb)

	var ver_grid := GridContainer.new()
	ver_grid.columns = 2
	ver_grid.add_theme_constant_override("h_separation", 10)
	_drawer_sh.body_box.add_child(ver_grid)

	var sv_hb := HBoxContainer.new()
	_attach_tip(sv_hb, "advSogVer")
	var sv_l := Label.new()
	sv_l.text = "SOG 版本"
	sv_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sv_hb.add_child(sv_l)
	_opt_sog_ver = OptionButton.new()
	_opt_sog_ver.add_item("v3 (推荐)", 3)
	_opt_sog_ver.add_item("v2 (旧版)", 2)
	_opt_sog_ver.item_selected.connect(func(idx: int):
		sog_ver = _opt_sog_ver.get_item_id(idx)
		sync_controls()
		_commit_to_bound_unit("sogVer")
		param_changed.emit("sogVer")
	)
	sv_hb.add_child(_opt_sog_ver)
	ver_grid.add_child(sv_hb)

	var pv_hb := HBoxContainer.new()
	_attach_tip(pv_hb, "advSpzVer")
	var pv_l := Label.new()
	pv_l.text = "SPZ 版本"
	pv_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pv_hb.add_child(pv_l)
	_opt_spz_ver = OptionButton.new()
	_opt_spz_ver.add_item("v4 (默认)", 4)
	_opt_spz_ver.add_item("v3", 3)
	_opt_spz_ver.item_selected.connect(func(idx: int):
		spz_ver = _opt_spz_ver.get_item_id(idx)
		_commit_to_bound_unit("spzVer")
		param_changed.emit("spzVer")
	)
	pv_hb.add_child(_opt_spz_ver)
	ver_grid.add_child(pv_hb)

	var flags_row := HFlowContainer.new()
	flags_row.add_theme_constant_override("h_separation", 12)
	_drawer_sh.body_box.add_child(flags_row)

	_chk_ply_logit = CheckBox.new()
	_chk_ply_logit.text = "PLY Logit 透明度"
	_chk_ply_logit.toggled.connect(func(v: bool): ply_logit = v; _commit_to_bound_unit("plyLogit"); param_changed.emit("plyLogit"))
	_attach_tip(_chk_ply_logit, "advPlyLogit")
	flags_row.add_child(_chk_ply_logit)

	_chk_html_unbundled = CheckBox.new()
	_chk_html_unbundled.text = "分离式 HTML (--unbundled)"
	_chk_html_unbundled.toggled.connect(func(v: bool): html_unbundled = v; _commit_to_bound_unit("htmlUnbundled"); param_changed.emit("htmlUnbundled"))
	_attach_tip(_chk_html_unbundled, "advHtmlUnbundled")
	flags_row.add_child(_chk_html_unbundled)

	# Drawer 2: Batch Pre-clean Floaters
	_drawer_floaters = WorkbenchAtoms.WbCollapsibleDrawer.new("批量预处理 · 自动去飞点")
	_tog_floaters = WorkbenchAtoms.WbToggle.new(false)
	_attach_tip(_tog_floaters, "floaters")
	_tog_floaters.toggled.connect(func(on: bool):
		floaters_enabled = on
		if floaters_enabled:
			_drawer_floaters.set_open(true, true)
		_commit_to_bound_unit("floaters")
		param_changed.emit("floaters")
	)
	_drawer_floaters.right_slot.add_child(_tog_floaters)
	_std_body.add_child(_drawer_floaters)

	_floater_warn_box = PanelContainer.new()
	var fwhb := HBoxContainer.new()
	fwhb.add_theme_constant_override("separation", 8)
	_floater_warn_box.add_child(fwhb)
	_floater_warn_lbl = Label.new()
	_floater_warn_lbl.text = "队列中有 0 项已完成资产编辑，建议自动跳过以免重复过滤。"
	_floater_warn_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_floater_warn_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fwhb.add_child(_floater_warn_lbl)
	_chk_skip_cleaned = CheckBox.new()
	_chk_skip_cleaned.text = "跳过已编辑"
	_chk_skip_cleaned.button_pressed = true
	_chk_skip_cleaned.toggled.connect(func(v: bool): floaters_skip_cleaned = v)
	fwhb.add_child(_chk_skip_cleaned)
	_drawer_floaters.body_box.add_child(_floater_warn_box)

	var fl_grid := GridContainer.new()
	fl_grid.columns = 3
	fl_grid.add_theme_constant_override("h_separation", 8)
	_drawer_floaters.body_box.add_child(fl_grid)

	var fl_defs := [
		["体素大小", 0.050, 0.005, 1.0, 0.005, 3],
		["透明度", 0.10, 0.0, 1.0, 0.01, 2],
		["最小贡献", 0.004, 0.001, 0.1, 0.001, 3],
	]
	for idx in 3:
		var d: Array = fl_defs[idx]
		var col := VBoxContainer.new()
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		col.add_theme_constant_override("separation", 4)
		var l := Label.new()
		l.text = String(d[0])
		l.add_theme_font_size_override("font_size", 11)
		col.add_child(l)
		var sb := WorkbenchAtoms.WbScrubBox.new(float(d[1]), float(d[2]), float(d[3]), float(d[4]), int(d[5]), "", 52)
		sb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if idx == 0:
			_box_fl_voxel = sb
			sb.value_changed.connect(func(v: float): floater_voxel = v)
		elif idx == 1:
			_box_fl_opacity = sb
			sb.value_changed.connect(func(v: float): floater_opacity = v)
		else:
			_box_fl_contrib = sb
			sb.value_changed.connect(func(v: float): floater_min_contrib = v)
		col.add_child(sb)
		fl_grid.add_child(col)

func _build_mode_b_body() -> void:
	# 1. Target Platforms (Windows .exe + Android .apk)
	var plat_sec := VBoxContainer.new()
	plat_sec.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	plat_sec.add_theme_constant_override("separation", 6)
	_pkg_body.add_child(plat_sec)

	var p_hd := HBoxContainer.new()
	plat_sec.add_child(p_hd)
	var p_lbl := Label.new()
	p_lbl.text = "目标封装平台"
	p_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p_hd.add_child(p_lbl)
	var tpl_b := WorkbenchAtoms.WbBadge.new("运行壳模板已就绪 2/2", "ok")
	tpl_b.name = "TplReadyBadge"
	p_hd.add_child(tpl_b)

	var p_grid := GridContainer.new()
	p_grid.columns = 2
	p_grid.add_theme_constant_override("h_separation", 8)
	plat_sec.add_child(p_grid)

	_plat_win_card = _make_platform_card("win", "Windows .exe", "单文件 · 模板 + .pck")
	_plat_apk_card = _make_platform_card("apk", "Android .apk", "自动 LOD 控显存")
	p_grid.add_child(_plat_win_card)
	p_grid.add_child(_plat_apk_card)

	# 2. App Identity Card
	var id_card := PanelContainer.new()
	id_card.name = "PkgIdCard"
	id_card.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_pkg_body.add_child(id_card)
	var id_hb := HBoxContainer.new()
	id_hb.add_theme_constant_override("separation", 10)
	id_card.add_child(id_hb)

	var ic_btn := Button.new()
	ic_btn.text = "图标"
	ic_btn.custom_minimum_size = Vector2(54, 54)
	ic_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	ic_btn.pressed.connect(func(): toast_requested.emit("选择应用图标 PNG / ICO（256×256）"))
	ic_btn.name = "PkgIconBtn"
	id_hb.add_child(ic_btn)

	var id_vb := VBoxContainer.new()
	id_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	id_vb.add_theme_constant_override("separation", 6)
	id_hb.add_child(id_vb)

	_pkg_title_le = LineEdit.new()
	_pkg_title_le.text = pkg_title
	_pkg_title_le.placeholder_text = "应用标题"
	_pkg_title_le.text_changed.connect(func(t: String): pkg_title = t; _commit_to_bound_unit("pkgTitle"))
	id_vb.add_child(_pkg_title_le)

	var cov_row := HBoxContainer.new()
	cov_row.add_theme_constant_override("separation", 6)
	id_vb.add_child(cov_row)
	_pkg_cover_le = LineEdit.new()
	_pkg_cover_le.text = pkg_cover
	_pkg_cover_le.editable = false
	_pkg_cover_le.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cov_row.add_child(_pkg_cover_le)
	var cov_btn := Button.new()
	cov_btn.text = "更换"
	cov_btn.name = "PkgCoverBtn"
	cov_btn.custom_minimum_size = Vector2(0, 26)
	cov_btn.pressed.connect(func(): toast_requested.emit("选择启动封面图（1920×1080 PNG）"))
	cov_row.add_child(cov_btn)

	# 3. Interactive Feature Chips
	var feat_sec := VBoxContainer.new()
	feat_sec.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	feat_sec.add_theme_constant_override("separation", 6)
	_pkg_body.add_child(feat_sec)
	var f_hd := HBoxContainer.new()
	feat_sec.add_child(f_hd)
	var f_l := Label.new()
	f_l.text = "交互功能开关"
	f_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	f_hd.add_child(f_l)
	_pkg_feat_badge = WorkbenchAtoms.WbBadge.new("同步自场景编排", "stg")
	f_hd.add_child(_pkg_feat_badge)
	_pkg_feat_wrap = HFlowContainer.new()
	_pkg_feat_wrap.add_theme_constant_override("h_separation", 6)
	_pkg_feat_wrap.add_theme_constant_override("v_separation", 6)
	feat_sec.add_child(_pkg_feat_wrap)

	# 4. Mobile Budget Card
	var bud_card := PanelContainer.new()
	bud_card.name = "PkgBudCard"
	bud_card.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_pkg_body.add_child(bud_card)
	var bvb := VBoxContainer.new()
	bvb.add_theme_constant_override("separation", 9)
	bud_card.add_child(bvb)

	var bg2 := GridContainer.new()
	bg2.columns = 2
	bg2.add_theme_constant_override("h_separation", 10)
	bvb.add_child(bg2)

	var lod_col := VBoxContainer.new()
	lod_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lod_col.add_theme_constant_override("separation", 4)
	var lod_l := Label.new()
	lod_l.text = "移动端 LOD 档位"
	lod_col.add_child(lod_l)
	_lod_seg = WorkbenchAtoms.WbSegmented.new(true)
	_lod_seg.set_items([{"id": "high", "label": "高"}, {"id": "mid", "label": "中"}, {"id": "low", "label": "低"}])
	_lod_seg.set_active("mid")
	_lod_seg.selected.connect(func(id: Variant): pkg_lod = String(id); _lod_seg.set_active(pkg_lod); _update_pkg_size(); _commit_to_bound_unit("pkgLod"))
	lod_col.add_child(_lod_seg)
	bg2.add_child(lod_col)

	var ash_col := VBoxContainer.new()
	ash_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ash_col.add_theme_constant_override("separation", 4)
	var ash_l := Label.new()
	ash_l.text = "APK 球谐上限"
	ash_col.add_child(ash_l)
	_apk_sh_seg = WorkbenchAtoms.WbSegmented.new(true)
	_apk_sh_seg.set_items([{"id": -1, "label": "原样"}, {"id": 1, "label": "SH1"}, {"id": 0, "label": "SH0"}])
	_apk_sh_seg.set_active(1)
	_apk_sh_seg.selected.connect(func(id: Variant): pkg_apk_sh = int(id); _apk_sh_seg.set_active(pkg_apk_sh); _update_pkg_size(); _commit_to_bound_unit("pkgApkSh"))
	ash_col.add_child(_apk_sh_seg)
	bg2.add_child(ash_col)

	var cap_hb := HBoxContainer.new()
	var cl := Label.new()
	cl.text = "APK 包体硬上限（需高于 32MB 运行壳）"
	cl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cap_hb.add_child(cl)
	_box_apk_cap = WorkbenchAtoms.WbScrubBox.new(120.0, 20.0, 4096.0, 1.0, 0, "MB", 46)
	_box_apk_cap.value_changed.connect(func(v: float): pkg_apk_cap_mb = int(round(v)); _update_pkg_size(); _commit_to_bound_unit("pkgApkCap"))
	cap_hb.add_child(_box_apk_cap)
	bvb.add_child(cap_hb)

	_apk_cap_warn = Label.new()
	_apk_cap_warn.text = "上限不得低于运行壳 + 10 MB（最低 42 MB）"
	_apk_cap_warn.visible = false
	bvb.add_child(_apk_cap_warn)

	# 5. Signing & Install Trust Drawer
	_drawer_sign = WorkbenchAtoms.WbCollapsibleDrawer.new("签名与安装信任")
	_sign_badge = WorkbenchAtoms.WbBadge.new("EXE 未签名 · APK 调试签名", "warn")
	_drawer_sign.right_slot.add_child(_sign_badge)
	_pkg_body.add_child(_drawer_sign)

	var sw_l := Label.new()
	sw_l.text = "Windows .exe 代码签名"
	_drawer_sign.body_box.add_child(sw_l)
	_sign_win_seg = WorkbenchAtoms.WbSegmented.new(true)
	_sign_win_seg.set_items([{"id": "none", "label": "不签名"}, {"id": "cert", "label": "证书 / 硬件令牌"}, {"id": "cloud", "label": "云签名服务"}])
	_sign_win_seg.set_active("none")
	_sign_win_seg.selected.connect(func(id: Variant): sign_win = String(id); _sign_win_seg.set_active(sign_win); _refresh_signing_ui(); _commit_to_bound_unit("signWin"))
	_drawer_sign.body_box.add_child(_sign_win_seg)

	_sign_win_note = PanelContainer.new()
	_sign_win_note_lbl = Label.new()
	_sign_win_note_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_sign_win_note.add_child(_sign_win_note_lbl)
	_drawer_sign.body_box.add_child(_sign_win_note)

	var sa_l := Label.new()
	sa_l.text = "Android .apk 签名"
	_drawer_sign.body_box.add_child(sa_l)
	_sign_apk_seg = WorkbenchAtoms.WbSegmented.new(true)
	_sign_apk_seg.set_items([{"id": "debug", "label": "调试签名（仅自测）"}, {"id": "release", "label": "发布密钥库"}])
	_sign_apk_seg.set_active("debug")
	_sign_apk_seg.selected.connect(func(id: Variant):
		sign_apk = String(id)
		_sign_apk_seg.set_active(sign_apk)
		_refresh_signing_ui()
		_commit_to_bound_unit("signApk")
		_drawer_sign.call_deferred("refresh_open_height")
	)
	_drawer_sign.body_box.add_child(_sign_apk_seg)

	_sign_apk_box = VBoxContainer.new()
	_sign_apk_box.add_theme_constant_override("separation", 6)
	_sign_apk_box.visible = false
	_drawer_sign.body_box.add_child(_sign_apk_box)

	var ks_row := HBoxContainer.new()
	ks_row.add_theme_constant_override("separation", 6)
	var ks_le := LineEdit.new()
	ks_le.text = "data/keys/studio-release.jks"
	ks_le.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ks_le.name = "KeystoreLe"
	ks_row.add_child(ks_le)
	var ks_new := Button.new()
	ks_new.text = "新建密钥库"
	ks_new.name = "KsNewBtn"
	ks_new.pressed.connect(func(): toast_requested.emit("已准备生成 RSA-4096 密钥库（有效期 30 年）"))
	ks_row.add_child(ks_new)
	var ks_imp := Button.new()
	ks_imp.text = "导入"
	ks_imp.name = "KsImpBtn"
	ks_imp.pressed.connect(func(): toast_requested.emit("选择已有 .jks / .keystore 文件"))
	ks_row.add_child(ks_imp)
	_sign_apk_box.add_child(ks_row)

	var al_row := HBoxContainer.new()
	al_row.add_theme_constant_override("separation", 6)
	var al_l := Label.new()
	al_l.text = "别名"
	al_row.add_child(al_l)
	var al_le := LineEdit.new()
	al_le.text = "studio"
	al_le.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	al_le.name = "AliasLe"
	al_row.add_child(al_le)
	var sdk_b := WorkbenchAtoms.WbBadge.new("v2 + v3 签名 · targetSdk 36", "mut")
	sdk_b.name = "SdkBadge"
	al_row.add_child(sdk_b)
	_sign_apk_box.add_child(al_row)

	_sign_apk_note = PanelContainer.new()
	_sign_apk_note_lbl = Label.new()
	_sign_apk_note_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_sign_apk_note.add_child(_sign_apk_note_lbl)
	_drawer_sign.body_box.add_child(_sign_apk_note)

func _make_platform_card(plat_id: String, title: String, sub: String) -> PanelContainer:
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	card.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_LEFT and ev.pressed:
			_toggle_platform(plat_id)
	)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 9)
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(hb)

	var ic := TextureRect.new()
	ic.custom_minimum_size = Vector2(18, 18)
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(ic)

	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_theme_constant_override("separation", 1)
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var t := Label.new()
	t.text = title
	t.name = "Title"
	vb.add_child(t)
	var s := Label.new()
	s.text = sub
	s.name = "Sub"
	vb.add_child(s)
	hb.add_child(vb)

	var chk := WorkbenchAtoms.WbTriCheck.new()
	chk.set_tri_state("off")
	chk.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(chk)

	if plat_id == "win":
		_plat_win_ic = ic
		_plat_win_chk = chk
	else:
		_plat_apk_ic = ic
		_plat_apk_chk = chk
	return card

func _build_publish_foot_std(root: VBoxContainer) -> void:
	_std_foot = PanelContainer.new()
	_std_foot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_child(_std_foot)
	var fvb := VBoxContainer.new()
	fvb.add_theme_constant_override("separation", 8)
	_std_foot.add_child(fvb)

	_out_path_wrap = PanelContainer.new()
	_out_path_wrap.custom_minimum_size = Vector2(0, 30)
	fvb.add_child(_out_path_wrap)
	var phb := HBoxContainer.new()
	phb.add_theme_constant_override("separation", 6)
	_out_path_wrap.add_child(phb)
	_out_path_ic = TextureRect.new()
	_out_path_ic.custom_minimum_size = Vector2(15, 15)
	_out_path_ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_out_path_ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	phb.add_child(_out_path_ic)
	_out_path_le = LineEdit.new()
	_out_path_le.text = output_dir
	_out_path_le.flat = true
	_out_path_le.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_out_path_le.text_changed.connect(func(t: String): output_dir = t; _commit_to_bound_unit("outputDir"))
	phb.add_child(_out_path_le)
	_out_path_auto_lbl = Label.new()
	_out_path_auto_lbl.text = "同名自动加序号"
	phb.add_child(_out_path_auto_lbl)
	_btn_browse_std = Button.new()
	_btn_browse_std.text = "浏览"
	_btn_browse_std.custom_minimum_size = Vector2(0, 22)
	_btn_browse_std.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_btn_browse_std.pressed.connect(func(): browse_output_requested.emit("standard"))
	phb.add_child(_btn_browse_std)

	_est_card = PanelContainer.new()
	_attach_tip(_est_card, "estOutput")
	fvb.add_child(_est_card)
	var evb := VBoxContainer.new()
	evb.add_theme_constant_override("separation", 5)
	_est_card.add_child(evb)

	var er1 := HBoxContainer.new()
	er1.add_theme_constant_override("separation", 6)
	evb.add_child(er1)
	_est_title_lbl = Label.new()
	_est_title_lbl.text = "预估输出体积"
	er1.add_child(_est_title_lbl)
	_est_scope_lbl = Label.new()
	_est_scope_lbl.text = "· 未勾选"
	_est_scope_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	er1.add_child(_est_scope_lbl)
	_est_saved_badge = WorkbenchAtoms.WbBadge.new("--", "acc", true)
	er1.add_child(_est_saved_badge)

	var er2 := HBoxContainer.new()
	evb.add_child(er2)
	_est_main_val = Label.new()
	_est_main_val.text = "--"
	_est_main_val.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	er2.add_child(_est_main_val)
	_est_orig_val = Label.new()
	_est_orig_val.text = "添加文件后自动预估"
	_est_orig_val.size_flags_vertical = Control.SIZE_SHRINK_END
	er2.add_child(_est_orig_val)

	_est_bar_ctrl = _EstRatioBar.new()
	evb.add_child(_est_bar_ctrl)

	_est_cap_fb_row = HFlowContainer.new()
	_est_cap_fb_row.visible = false
	_est_cap_fb_row.add_theme_constant_override("h_separation", 4)
	evb.add_child(_est_cap_fb_row)

func _build_publish_foot_pkg(root: VBoxContainer) -> void:
	_pkg_foot = PanelContainer.new()
	_pkg_foot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pkg_foot.visible = false
	root.add_child(_pkg_foot)
	var fvb := VBoxContainer.new()
	fvb.add_theme_constant_override("separation", 8)
	_pkg_foot.add_child(fvb)

	_pkg_est_card = PanelContainer.new()
	fvb.add_child(_pkg_est_card)
	var evb := VBoxContainer.new()
	evb.add_theme_constant_override("separation", 6)
	_pkg_est_card.add_child(evb)

	var pkg_off_lbl := Label.new()
	pkg_off_lbl.name = "PkgOffHint"
	pkg_off_lbl.text = "当前未启用封装目标（点击上方开启 Windows .exe 或 Android .apk）"
	pkg_off_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	pkg_off_lbl.visible = true
	evb.add_child(pkg_off_lbl)

	var hd := HBoxContainer.new()
	evb.add_child(hd)
	var tl := Label.new()
	tl.text = "成品包体积预估"
	tl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tl.name = "PkgEstTitle"
	hd.add_child(tl)
	for pair in [["● 运行壳", "stackShell"], ["● 高斯数据", "accentHover"], ["● 资源", "stackRes"]]:
		var ll := Label.new()
		ll.text = String(pair[0])
		ll.set_meta("leg_tok", String(pair[1]))
		ll.add_theme_font_size_override("font_size", 11)
		hd.add_child(ll)

	_pkg_exe_row = HBoxContainer.new()
	_pkg_exe_row.add_theme_constant_override("separation", 8)
	var ex_l := Label.new()
	ex_l.text = "EXE"
	ex_l.custom_minimum_size = Vector2(36, 0)
	ex_l.name = "MonoLbl"
	_pkg_exe_row.add_child(ex_l)
	_pkg_exe_bar = _StackBar.new()
	_pkg_exe_bar.segs = [20.0, 66.0, 10.0]
	_pkg_exe_row.add_child(_pkg_exe_bar)
	_pkg_exe_val = Label.new()
	_pkg_exe_val.text = "198 MB"
	_pkg_exe_val.custom_minimum_size = Vector2(60, 0)
	_pkg_exe_val.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_pkg_exe_row.add_child(_pkg_exe_val)
	evb.add_child(_pkg_exe_row)

	_pkg_apk_row = HBoxContainer.new()
	_pkg_apk_row.add_theme_constant_override("separation", 8)
	var ap_l := Label.new()
	ap_l.text = "APK"
	ap_l.custom_minimum_size = Vector2(36, 0)
	ap_l.name = "MonoLbl"
	_pkg_apk_row.add_child(ap_l)
	_pkg_apk_bar = _StackBar.new()
	_pkg_apk_bar.segs = [33.0, 45.0, 9.0]
	_pkg_apk_row.add_child(_pkg_apk_bar)
	_pkg_apk_val = Label.new()
	_pkg_apk_val.text = "94 MB"
	_pkg_apk_val.custom_minimum_size = Vector2(60, 0)
	_pkg_apk_val.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_pkg_apk_row.add_child(_pkg_apk_val)
	evb.add_child(_pkg_apk_row)

	_pkg_path_wrap = PanelContainer.new()
	_pkg_path_wrap.custom_minimum_size = Vector2(0, 30)
	fvb.add_child(_pkg_path_wrap)
	var phb := HBoxContainer.new()
	phb.add_theme_constant_override("separation", 6)
	_pkg_path_wrap.add_child(phb)
	_pkg_path_ic = TextureRect.new()
	_pkg_path_ic.custom_minimum_size = Vector2(15, 15)
	_pkg_path_ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_pkg_path_ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	phb.add_child(_pkg_path_ic)
	_pkg_path_le = LineEdit.new()
	_pkg_path_le.text = pkg_output_dir
	_pkg_path_le.flat = true
	_pkg_path_le.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pkg_path_le.text_changed.connect(func(t: String): pkg_output_dir = t; _commit_to_bound_unit("pkgOutputDir"))
	phb.add_child(_pkg_path_le)
	_btn_browse_pkg = Button.new()
	_btn_browse_pkg.text = "浏览"
	_btn_browse_pkg.custom_minimum_size = Vector2(0, 22)
	_btn_browse_pkg.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_btn_browse_pkg.pressed.connect(func(): browse_output_requested.emit("package"))
	phb.add_child(_btn_browse_pkg)

# ==============================================================================
# Logic: Per-Project Binding, Multi-Format, Presets, Size Estimate, Snapshot/Restore
# ==============================================================================
static func _clear_children(parent: Node) -> void:
	if parent == null:
		return
	for ch in parent.get_children():
		parent.remove_child(ch)
		ch.queue_free()

func get_format_def(fid: String) -> Dictionary:
	for f in FORMATS:
		if String(f["id"]) == fid:
			return f
	return FORMATS[0]

func get_current_format() -> Dictionary:
	return get_format_def(format_id)

func get_selected_formats() -> Array[String]:
	if selected_formats.is_empty():
		selected_formats = [format_id if not format_id.is_empty() else "sog"]
	return selected_formats.duplicate()

func default_export_config() -> Dictionary:
	return {
		"publish_mode": "standard",
		"active_preset": "balanced", "base_preset": "balanced",
		"format_id": "sog", "selected_formats": ["sog"],
		"keep_pct": 100, "adaptive": true, "size_cap": false, "size_cap_mb": 80,
		"min_keep": 20, "max_attempts": 3, "iterations": 10,
		"color_err": 5, "effort": -1, "workers": default_workers, "voxel_mm": 50,
		"opacity_pct": 10, "sh_limit_enabled": false, "sh_band": 1,
		"sog_ver": 3, "spz_ver": 4, "ply_logit": false, "html_unbundled": false,
		"floaters_enabled": false, "floaters_skip_cleaned": true,
		"floater_voxel": 0.050, "floater_opacity": 0.10, "floater_min_contrib": 0.004,
		"output_dir": output_dir,
		"pkg_win": false, "pkg_apk": false,
		"pkg_title": "展览馆 · 数字孪生导览", "pkg_cover": "启动封面：cover_1920x1080.png",
		"pkg_lod": "mid", "pkg_apk_sh": 1, "pkg_apk_cap_mb": 120,
		"pkg_features": {"turntable": true, "bird": true, "fp": true, "tp": false, "path": true, "hotspot": true, "skybox": true},
		"sign_win": "none", "sign_apk": "debug", "pkg_output_dir": pkg_output_dir,
	}

func bind_active_unit(u: Dictionary) -> void:
	_suppress_bind_commit = true
	if u.is_empty():
		bound_unit_id = ""
		_refresh_bind_header({}, false)
		_suppress_bind_commit = false
		return
	bound_unit_id = String(u.get("id", ""))
	var has_cfg := (u.has("export_config") and u["export_config"] is Dictionary and not (u["export_config"] as Dictionary).is_empty())
	var cfg: Dictionary = (u["export_config"] as Dictionary) if has_cfg else default_export_config()
	if not has_cfg:
		cfg["pkg_title"] = String(u.get("name", "")).get_basename()
	restore_param_snapshot(cfg, true)
	_refresh_bind_header(u, bool(u.get("export_configured", false)))
	_suppress_bind_commit = false

func _refresh_bind_header(u: Dictionary, configured: bool) -> void:
	if _bind_lbl == null or _bind_badge == null:
		return
	if u.is_empty():
		_bind_lbl.text = "默认导出参数（选中左侧条目可单独配置）"
		_bind_badge.set_badge("默认参数", "mut", 0)
	else:
		var nm := String(u.get("name", ""))
		_bind_lbl.text = "当前参数锁定：%s" % nm
		_bind_badge.set_badge("已设置导出参数" if configured else "默认参数", "info" if configured else "mut", 0)

func _commit_to_bound_unit(_key: String) -> void:
	if _suppress_bind_commit or _queue_ref == null or bound_unit_id.is_empty():
		return
	var u := _queue_ref.get_unit(bound_unit_id)
	if u.is_empty():
		return
	u["export_config"] = param_snapshot()
	u["export_configured"] = true
	_refresh_bind_header(u, true)
	_queue_ref.refresh_unit_badges(bound_unit_id)
	update_estimate()

func get_unit_export_config(u: Dictionary) -> Dictionary:
	if u.has("export_config") and u["export_config"] is Dictionary and not (u["export_config"] as Dictionary).is_empty():
		return u["export_config"] as Dictionary
	return param_snapshot()

func set_publish_mode(m: String, from_bind: bool = false) -> void:
	if locked and not from_bind:
		return
	publish_mode = m
	_mode_seg.set_active(m)
	_std_scroll.visible = (m == "standard")
	_std_foot.visible = (m == "standard")
	_pkg_scroll.visible = (m == "package")
	_pkg_foot.visible = (m == "package")
	if m == "package":
		_rebuild_pkg_features()
		_refresh_platform_cards()
		_update_pkg_size()
	if not from_bind and not _suppress_bind_commit and _queue_ref != null and not bound_unit_id.is_empty():
		var u := _queue_ref.get_unit(bound_unit_id)
		if not u.is_empty() and bool(u.get("export_configured", false)):
			u["export_config"] = param_snapshot()
	publish_mode_changed.emit(m)

func apply_preset(pid: String) -> void:
	if locked or not presets.has(pid):
		return
	var p: Dictionary = presets[pid]
	active_preset = pid
	base_preset = pid
	keep_pct = int(p["keep"])
	adaptive = bool(p["adaptive"])
	iterations = int(p["iterations"])
	color_err = int(p["colorErr"])
	effort = int(p["effort"])
	workers = int(p["workers"])
	size_cap = bool(p["sizeCap"])
	sh_limit_enabled = bool(p["shLimitEnabled"])
	sync_controls()
	_commit_to_bound_unit("preset")
	param_changed.emit("preset")

func _on_param_mut(key: String, val: Variant) -> void:
	if locked:
		return
	match key:
		"keep": keep_pct = int(val)
		"adaptive": adaptive = bool(val)
		"iterations": iterations = int(val)
		"colorErr": color_err = int(val)
		"effort": effort = int(val)
		"workers": workers = int(val)
		"voxel": voxel_mm = int(val)
		"opacity": opacity_pct = int(val)
		"shLimitEnabled": sh_limit_enabled = bool(val)
		"shBand": sh_band = int(val)
	active_preset = null # Strict mutual exclusion!
	sync_controls()
	_commit_to_bound_unit(key)
	param_changed.emit(key)

func _on_toggle_size_cap(on: bool) -> void:
	var any_cap := false
	for fid in get_selected_formats():
		if String(get_format_def(fid)["capMode"]) != "none":
			any_cap = true
			break
	if not any_cap:
		_tog_cap.set_checked_no_signal(false, false)
		toast_requested.emit("当前所选格式不支持按点数抽稀控制体积上限")
		return
	size_cap = on
	active_preset = null
	sync_controls()
	_commit_to_bound_unit("sizeCap")
	param_changed.emit("sizeCap")

func toggle_format(fid: String) -> void:
	if locked:
		return
	if fid in selected_formats:
		if selected_formats.size() <= 1:
			toast_requested.emit("至少保留 1 种导出格式")
			return
		selected_formats.erase(fid)
		format_id = selected_formats[selected_formats.size() - 1]
	else:
		selected_formats.append(fid)
		format_id = fid
	var any_cap := false
	for sf in selected_formats:
		if String(get_format_def(sf)["capMode"]) != "none":
			any_cap = true
			break
	if not any_cap:
		size_cap = false
	sync_controls()
	_commit_to_bound_unit("format")
	param_changed.emit("format")

func set_format(fid: String) -> void:
	if locked:
		return
	selected_formats = [fid]
	format_id = fid
	if String(get_current_format()["capMode"]) == "none":
		size_cap = false
	sync_controls()
	_commit_to_bound_unit("format")
	param_changed.emit("format")

func _toggle_platform(plat_id: String) -> void:
	if locked:
		return
	if plat_id == "win":
		pkg_win = not pkg_win
	else:
		pkg_apk = not pkg_apk
	_refresh_platform_cards()
	_update_pkg_size()
	_commit_to_bound_unit("pkgPlatform")
	param_changed.emit("pkgPlatform")

func set_locked(v: bool) -> void:
	locked = v
	(_lock_banner.get_parent() as Control).visible = locked
	_mode_seg.set_disabled_all(locked)
	_std_body.modulate.a = 0.5 if locked else 1.0
	_pkg_body.modulate.a = 0.5 if locked else 1.0
	_out_path_wrap.modulate.a = 0.5 if locked else 1.0
	_pkg_path_wrap.modulate.a = 0.5 if locked else 1.0
	_btn_browse_std.disabled = locked
	_btn_browse_pkg.disabled = locked
	_out_path_le.editable = not locked
	_pkg_path_le.editable = not locked

func set_output_dir(path: String, mode: String) -> void:
	if mode == "package":
		pkg_output_dir = path
		_pkg_path_le.text = path
		_commit_to_bound_unit("pkgOutputDir")
	else:
		output_dir = path
		_out_path_le.text = path
		_commit_to_bound_unit("outputDir")

func param_snapshot() -> Dictionary:
	return {
		"publish_mode": publish_mode,
		"active_preset": active_preset, "base_preset": base_preset,
		"format_id": format_id, "selected_formats": get_selected_formats(),
		"keep_pct": keep_pct, "adaptive": adaptive, "size_cap": size_cap, "size_cap_mb": size_cap_mb,
		"min_keep": min_keep, "max_attempts": max_attempts, "iterations": iterations,
		"color_err": color_err, "effort": effort, "workers": workers, "voxel_mm": voxel_mm,
		"opacity_pct": opacity_pct, "sh_limit_enabled": sh_limit_enabled, "sh_band": sh_band,
		"sog_ver": sog_ver, "spz_ver": spz_ver, "ply_logit": ply_logit, "html_unbundled": html_unbundled,
		"floaters_enabled": floaters_enabled, "floaters_skip_cleaned": floaters_skip_cleaned,
		"floater_voxel": floater_voxel, "floater_opacity": floater_opacity, "floater_min_contrib": floater_min_contrib,
		"output_dir": output_dir,
		"pkg_win": pkg_win, "pkg_apk": pkg_apk,
		"pkg_title": pkg_title, "pkg_cover": pkg_cover,
		"pkg_lod": pkg_lod, "pkg_apk_sh": pkg_apk_sh, "pkg_apk_cap_mb": pkg_apk_cap_mb,
		"pkg_features": pkg_features.duplicate(true),
		"sign_win": sign_win, "sign_apk": sign_apk, "pkg_output_dir": pkg_output_dir,
	}

func restore_param_snapshot(s: Dictionary, sync_mode: bool = false) -> void:
	active_preset = s.get("active_preset", "balanced")
	base_preset = String(s.get("base_preset", "balanced"))
	var raw_fmts = s.get("selected_formats", null)
	selected_formats.clear()
	if raw_fmts is Array and not (raw_fmts as Array).is_empty():
		for rf in raw_fmts:
			var sf := String(rf)
			if not sf.is_empty() and not (sf in selected_formats):
				selected_formats.append(sf)
	if selected_formats.is_empty():
		selected_formats = [String(s.get("format_id", "sog"))]
	format_id = String(s.get("format_id", selected_formats[0]))
	if not (format_id in selected_formats):
		format_id = selected_formats[0]
	keep_pct = int(s.get("keep_pct", 100))
	adaptive = bool(s.get("adaptive", true))
	size_cap = bool(s.get("size_cap", false))
	size_cap_mb = int(s.get("size_cap_mb", 80))
	min_keep = int(s.get("min_keep", 20))
	max_attempts = int(s.get("max_attempts", 3))
	iterations = int(s.get("iterations", 10))
	color_err = int(s.get("color_err", 5))
	effort = int(s.get("effort", -1))
	workers = int(s.get("workers", default_workers))
	voxel_mm = int(s.get("voxel_mm", 50))
	opacity_pct = int(s.get("opacity_pct", 10))
	sh_limit_enabled = bool(s.get("sh_limit_enabled", false))
	sh_band = int(s.get("sh_band", 1))
	sog_ver = int(s.get("sog_ver", 3))
	spz_ver = int(s.get("spz_ver", 4))
	ply_logit = bool(s.get("ply_logit", false))
	html_unbundled = bool(s.get("html_unbundled", false))
	floaters_enabled = bool(s.get("floaters_enabled", false))
	floaters_skip_cleaned = bool(s.get("floaters_skip_cleaned", true))
	floater_voxel = float(s.get("floater_voxel", 0.050))
	floater_opacity = float(s.get("floater_opacity", 0.10))
	floater_min_contrib = float(s.get("floater_min_contrib", 0.004))
	if s.has("output_dir") and not String(s["output_dir"]).is_empty():
		output_dir = String(s["output_dir"])
		if _out_path_le != null:
			_out_path_le.text = output_dir
	pkg_win = bool(s.get("pkg_win", false))
	pkg_apk = bool(s.get("pkg_apk", false))
	pkg_title = String(s.get("pkg_title", pkg_title))
	if _pkg_title_le != null:
		_pkg_title_le.text = pkg_title
	pkg_lod = String(s.get("pkg_lod", "mid"))
	pkg_apk_sh = int(s.get("pkg_apk_sh", 1))
	pkg_apk_cap_mb = int(s.get("pkg_apk_cap_mb", 120))
	if s.has("pkg_features") and s["pkg_features"] is Dictionary:
		pkg_features = (s["pkg_features"] as Dictionary).duplicate(true)
	sign_win = String(s.get("sign_win", "none"))
	sign_apk = String(s.get("sign_apk", "debug"))
	if s.has("pkg_output_dir") and not String(s["pkg_output_dir"]).is_empty():
		pkg_output_dir = String(s["pkg_output_dir"])
		if _pkg_path_le != null:
			_pkg_path_le.text = pkg_output_dir
	if _lod_seg != null: _lod_seg.set_active(pkg_lod)
	if _apk_sh_seg != null: _apk_sh_seg.set_active(pkg_apk_sh)
	if _box_apk_cap != null: _box_apk_cap.set_value_no_signal(float(pkg_apk_cap_mb))
	if _sign_win_seg != null: _sign_win_seg.set_active(sign_win)
	if _sign_apk_seg != null: _sign_apk_seg.set_active(sign_apk)
	if sync_mode and s.has("publish_mode"):
		set_publish_mode(String(s["publish_mode"]), true)
	_refresh_platform_cards()
	_refresh_signing_ui()
	_rebuild_pkg_features()
	_update_pkg_size()
	sync_controls()

func sync_controls() -> void:
	if _theme == null:
		return
	var fmts := get_selected_formats()
	var any_sog := false
	var any_vox := false
	var any_cap := false
	var fmt_names := PackedStringArray()
	for fid in fmts:
		var fd := get_format_def(fid)
		if bool(fd["sog"]): any_sog = true
		if bool(fd["voxel"]): any_vox = true
		if String(fd["capMode"]) != "none": any_cap = true
		fmt_names.append(String(fd["name"]))
	var only_vox := (fmts.size() == 1 and fmts[0] == "voxel")
	var cap_disabled := not any_cap

	# Preset bar & dirty indicators
	_preset_seg.set_active(active_preset)
	_render_preset_diff()

	# Multi-select Format chips
	if fmts.size() == 1:
		_fmt_desc_lbl.text = String(get_format_def(fmts[0])["desc"])
	else:
		_fmt_desc_lbl.text = "已选 %d 种：%s（依次导出）" % [fmts.size(), " + ".join(fmt_names)]
	for fid in _fmt_chips.keys():
		_theme.apply_button_style(_fmt_chips[fid], "chip_active" if (String(fid) in fmts) else "chip", true)

	# Sliders & toggles
	_sl_keep.set_value_no_signal(float(keep_pct))
	_sl_keep.cap_hint_lbl.visible = size_cap and not cap_disabled
	_sl_keep.cap_hint_lbl.text = "起点 %d%% · 超标下探 ≥%d%%" % [keep_pct, min_keep]
	_tog_adaptive.set_checked_no_signal(adaptive, false)
	_tog_cap.set_disabled_state(cap_disabled)
	_tog_cap.set_checked_no_signal(size_cap and not cap_disabled, false)
	_box_cap_mb.set_disabled_state(cap_disabled)
	_box_cap_mb.set_dim_off((not size_cap) or cap_disabled)
	_box_cap_mb.set_value_no_signal(float(size_cap_mb))

	_sog_dual.visible = not only_vox
	_voxel_dual.visible = any_vox
	_sl_iter.set_disabled_state(not any_sog)
	_sl_color_err.set_disabled_state(not any_sog)
	_sl_effort.set_disabled_state(not any_sog)
	_sl_workers.set_disabled_state(only_vox)
	_sl_iter.set_value_no_signal(float(iterations))
	_sl_color_err.set_value_no_signal(float(color_err))
	_sl_effort.set_value_no_signal(float(effort))
	_sl_workers.set_value_no_signal(float(workers))
	_sl_voxel.set_value_no_signal(float(voxel_mm))
	_sl_opacity.set_value_no_signal(float(opacity_pct))
	_workers_hint_lbl.text = "本机检测到 %d 个 CPU 线程" % cpu_threads

	# Format applicability / SPZ SH4 warning note
	var hint := ""
	if not any_sog and not any_vox:
		hint = "提示：SH 聚类迭代与 WebP 强度仅 SOG / HTML 格式适用，当前 %s 自动跳过。" % " / ".join(fmt_names)
	elif any_vox:
		hint = "提示：体素高级填充/行走雕刻已迁至「资产编辑 / 场景编排」3D 视口内可视化配置。"
	if ("spz" in fmts) and _queue_ref != null and (not sh_limit_enabled or sh_band > 3):
		var sh4_names: PackedStringArray = []
		for u in _queue_ref.top_units():
			for a in _queue_ref.unit_assets(u):
				if int(a.get("sh", 0)) > 3:
					sh4_names.append(String(a.get("name", "")))
		if not sh4_names.is_empty():
			hint = "提示：SPZ 最高支持 3 阶球谐，含 4 阶的素材（如 %s）将自动裁剪到 3 阶。" % sh4_names[0]
	_fmt_hint_lbl.visible = not hint.is_empty()
	_fmt_hint_lbl.text = hint

	# SH & Codec drawer
	_tog_sh_limit.set_checked_no_signal(sh_limit_enabled, false)
	_sh_band_seg.visible = sh_limit_enabled
	_sh_band_seg.set_active(sh_band)
	_box_min_keep.set_value_no_signal(float(min_keep))
	_box_max_try.set_value_no_signal(float(max_attempts))
	_opt_sog_ver.select(0 if sog_ver == 3 else 1)
	_opt_spz_ver.select(0 if spz_ver == 4 else 1)
	_chk_ply_logit.set_pressed_no_signal(ply_logit)
	_chk_html_unbundled.set_pressed_no_signal(html_unbundled)
	_tog_floaters.set_checked_no_signal(floaters_enabled, false)

	var sh_txt := ("SH ≤ %d" % sh_band) if sh_limit_enabled else "SH: 跟随原始"
	_sh_badge.set_badge("%s · SOG v%d" % [sh_txt, sog_ver], "acc" if sh_limit_enabled else "mut", 0)
	_update_floater_warn()
	update_estimate()

func _render_preset_diff() -> void:
	_clear_children(_preset_diff_row)
	var base: Dictionary = presets.get(base_preset, presets["balanced"])
	var pname_map := {"fast": _locale["presetFast"], "balanced": _locale["presetBalanced"], "hq": _locale["presetHq"]}
	var bname := String(pname_map.get(base_preset, "均衡"))

	var checks := [
		["keep", "保留点数", "%d%%" % int(base["keep"]), "%d%%" % keep_pct, int(base["keep"]) != keep_pct, _sl_keep.dirty_dot],
		["adaptive", "自适应抽稀", "开" if bool(base["adaptive"]) else "关", "开" if adaptive else "关", bool(base["adaptive"]) != adaptive, _dot_adaptive],
		["sizeCap", "体积上限", "开" if bool(base["sizeCap"]) else "关", "开" if size_cap else "关", bool(base["sizeCap"]) != size_cap, _dot_cap],
		["iterations", "SH 迭代", str(int(base["iterations"])), str(iterations), int(base["iterations"]) != iterations, _sl_iter.dirty_dot],
		["colorErr", "SH 色差", str(int(base["colorErr"])), str(color_err), int(base["colorErr"]) != color_err, _sl_color_err.dirty_dot],
		["effort", "WebP", "默认" if int(base["effort"]) < 0 else str(int(base["effort"])), "默认" if effort < 0 else str(effort), int(base["effort"]) != effort, _sl_effort.dirty_dot],
		["workers", "线程", str(int(base["workers"])), "串行" if workers == 0 else str(workers), int(base["workers"]) != workers, _sl_workers.dirty_dot],
		["shLimit", "SH 上限", "跟随原始", "开" if sh_limit_enabled else "跟随原始", bool(base["shLimitEnabled"]) != sh_limit_enabled, null],
	]

	var diffs: Array = []
	for item in checks:
		var is_chg := bool(item[4])
		if item[5] != null:
			(item[5] as Control).visible = (active_preset == null and is_chg)
		if is_chg:
			diffs.append(item)

	if active_preset != null:
		_preset_badge.set_badge("预设：%s" % bname, "acc", 0)
		var eff_s := "默认" if int(base["effort"]) < 0 else str(int(base["effort"]))
		var lbl := Label.new()
		lbl.text = "保留 %d%% · %s抽稀 · SH 迭代 %d · 色差 %d · WebP %s · %d 线程 · SH 跟随原始" % [
			int(base["keep"]), "自适应" if bool(base["adaptive"]) else "均匀",
			int(base["iterations"]), int(base["colorErr"]), eff_s, int(base["workers"])
		]
		lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.add_theme_color_override("font_color", _theme.c("muted"))
		lbl.add_theme_font_size_override("font_size", 11)
		_preset_diff_row.add_child(lbl)
	else:
		_preset_badge.set_badge("自定义参数", "warn", 0)
		if diffs.is_empty():
			var l := Label.new()
			l.text = "参数与「%s」一致" % bname
			l.add_theme_color_override("font_color", _theme.c("muted"))
			l.add_theme_font_size_override("font_size", 11)
			_preset_diff_row.add_child(l)
		else:
			var l0 := Label.new()
			l0.text = "相对「%s」已改 %d 项：" % [bname, diffs.size()]
			l0.add_theme_color_override("font_color", _theme.c("muted"))
			l0.add_theme_font_size_override("font_size", 11)
			_preset_diff_row.add_child(l0)
			for i in mini(3, diffs.size()):
				var d: Array = diffs[i]
				var lc := Label.new()
				lc.text = "%s %s→%s" % [String(d[1]), String(d[2]), String(d[3])]
				lc.add_theme_color_override("font_color", _theme.c("warnBright"))
				lc.add_theme_font_size_override("font_size", 11)
				_preset_diff_row.add_child(lc)
		var sp := Control.new()
		sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_preset_diff_row.add_child(sp)
		var rst := Button.new()
		rst.text = "恢复「%s」" % bname
		_theme.apply_button_style(rst, "link", true)
		rst.pressed.connect(func(): apply_preset(base_preset))
		_preset_diff_row.add_child(rst)

func _sh_ratio_cfg(src_sh: int, cfg_sh_limit: bool, cfg_sh_band: int) -> float:
	if not cfg_sh_limit:
		return 1.0
	var b := mini(cfg_sh_band, clampi(src_sh, 0, 4))
	var s := clampi(src_sh, 0, 4)
	return (14.0 + SH_REST[b]) / (14.0 + SH_REST[s])

func estimate_unit_format_mb(u: Dictionary, fid: String, cfg: Dictionary, override_keep: int = -1) -> float:
	var f := get_format_def(fid)
	var is_sog := bool(f["sog"])
	var c_eff := int(cfg.get("effort", effort))
	var c_err := int(cfg.get("color_err", color_err))
	var c_keep := int(cfg.get("keep_pct", keep_pct)) if override_keep < 0 else override_keep
	var c_sh_lim := bool(cfg.get("sh_limit_enabled", sh_limit_enabled))
	var c_sh_b := int(cfg.get("sh_band", sh_band))
	var eff := 6.0 if c_eff < 0 else float(c_eff)
	var eff_mul := (1.06 - eff * 0.012) if is_sog else 1.0
	var err_mul := (1.0 + (5.0 - float(c_err)) * 0.012) if is_sog else 1.0
	var k_pct := float(c_keep) / 100.0
	var sum := 0.0
	for a in _queue_ref.unit_assets(u):
		var pts := float(a.get("pts", 0.0))
		var sh := int(a.get("sh", 3))
		sum += maxf(0.2, pts * k_pct * float(f["bpp"]) * _sh_ratio_cfg(sh, c_sh_lim, c_sh_b) * eff_mul * err_mul * 0.96)
	return sum

func estimate_unit_mb(u: Dictionary, override_keep: int = -1) -> float:
	var cfg := get_unit_export_config(u)
	var raw_fmts = cfg.get("selected_formats", get_selected_formats())
	var fmts: Array[String] = []
	if raw_fmts is Array:
		for rf in raw_fmts:
			fmts.append(String(rf))
	if fmts.is_empty():
		fmts = [String(cfg.get("format_id", format_id))]
	var sum := 0.0
	for fid in fmts:
		sum += estimate_unit_format_mb(u, fid, cfg, override_keep)
	return sum

func update_estimate() -> void:
	if _theme == null:
		return
	var units: Array[Dictionary] = _queue_ref.checked_units() if _queue_ref != null else []
	var top_cnt := _queue_ref.top_units().size() if _queue_ref != null else 0
	var total_out_files := 0
	for u in units:
		var cfg := get_unit_export_config(u)
		var rf = cfg.get("selected_formats", get_selected_formats())
		total_out_files += maxi(1, (rf as Array).size() if rf is Array else 1)
	if units.is_empty():
		_est_scope_lbl.text = "· 未勾选"
	elif total_out_files > units.size():
		_est_scope_lbl.text = "· 已勾选 %d 项 · 共 %d 个文件" % [units.size(), total_out_files]
	else:
		_est_scope_lbl.text = "· 已勾选 %d 项" % units.size()
	_clear_children(_est_cap_fb_row)
	if units.is_empty():
		_est_main_val.text = "--"
		_est_orig_val.text = "勾选场景后预估" if top_cnt > 0 else "添加文件后自动预估"
		_est_saved_badge.set_badge("--", "mut", 1)
		_est_bar_ctrl.fill_pct = 0.0
		_est_bar_ctrl.show_cap = false
		_est_bar_ctrl.queue_redraw()
		_est_cap_fb_row.visible = false
		return

	var orig_mb := 0.0
	var mid_mb := 0.0
	for u in units:
		orig_mb += float(_queue_ref.unit_stats(u)["mb"])
		mid_mb += estimate_unit_mb(u)
	var saved_pct := int(round((1.0 - mid_mb / maxf(1.0, orig_mb)) * 100.0))
	_est_main_val.text = "≈ %s – %s" % [WorkbenchQueuePane.fmt_size(mid_mb * 0.86), WorkbenchQueuePane.fmt_size(mid_mb * 1.12)]
	_est_orig_val.text = "原始 %s" % WorkbenchQueuePane.fmt_size(orig_mb)
	_est_saved_badge.set_badge(("−%d%%" % saved_pct) if saved_pct > 0 else ("+%d%%" % absi(saved_pct)), "acc" if saved_pct >= 0 else "warn", 1)
	_est_bar_ctrl.fill_pct = clampf((mid_mb / maxf(1.0, orig_mb)) * 100.0, 3.0, 100.0)

	var f := get_current_format()
	if size_cap and String(f["capMode"]) != "none":
		var cap := float(size_cap_mb)
		var over: Array[Dictionary] = []
		var hopeless: Array[Dictionary] = []
		for u in units:
			if estimate_unit_mb(u) > cap:
				over.append(u)
				if estimate_unit_mb(u, min_keep) > cap:
					hopeless.append(u)
		_est_bar_ctrl.show_cap = true
		_est_bar_ctrl.cap_pct = clampf((cap * float(units.size()) / maxf(1.0, orig_mb)) * 100.0, 3.0, 98.0)
		_est_cap_fb_row.visible = true
		var fb := Label.new()
		fb.add_theme_font_size_override("font_size", 11)
		if over.is_empty():
			fb.text = "✓ %d 项均预计 ≤ %d MB/文件，1 轮即可达标" % [units.size(), size_cap_mb]
			fb.add_theme_color_override("font_color", _theme.c("accentBright"))
			_est_cap_fb_row.add_child(fb)
		elif hopeless.is_empty():
			fb.text = "⚡ %d/%d 项超出 %d MB/文件：将自动提 WebP 至 9 并下探保留点数（≥%d%%，最多 %d 轮）" % [over.size(), units.size(), size_cap_mb, min_keep, max_attempts]
			fb.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			fb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			fb.add_theme_color_override("font_color", _theme.c("warnBright"))
			_est_cap_fb_row.add_child(fb)
		else:
			fb.text = "⚠ %d 项下探至 %d%% 仍超限（如 %s）· " % [hopeless.size(), min_keep, String(hopeless[0].get("name", ""))]
			fb.add_theme_color_override("font_color", _theme.c("danger"))
			_est_cap_fb_row.add_child(fb)
			var act := Button.new()
			act.text = "开启球谐上限"
			_theme.apply_button_style(act, "link", true)
			act.add_theme_color_override("font_color", _theme.c("danger"))
			act.pressed.connect(func():
				_drawer_sh.set_open(true, true)
				_on_param_mut("shLimitEnabled", true)
			)
			_est_cap_fb_row.add_child(act)
	else:
		_est_bar_ctrl.show_cap = false
		_est_cap_fb_row.visible = false
	_est_bar_ctrl.queue_redraw()

func _update_floater_warn() -> void:
	if _queue_ref == null:
		return
	var n := _queue_ref.get_cleaned_count()
	_floater_warn_box.visible = (n > 0)
	if n > 0:
		_floater_warn_lbl.text = "队列中有 %d 项已完成资产编辑，建议自动跳过以免重复过滤。" % n

func _rebuild_pkg_features() -> void:
	if _theme == null:
		return
	_clear_children(_pkg_feat_wrap)
	var src: Dictionary = _queue_ref.first_checked_asset() if _queue_ref != null else {}
	var staged := bool(src.get("staged", false))
	var src_name := String(src.get("name", "主场景")).get_basename()
	_pkg_feat_badge.set_badge("同步自「%s」场景编排" % src_name, "stg" if staged else "mut")

	for item in PKG_FEATS:
		var fk: String = item[0]
		var fn: String = item[1]
		var need: String = item[2]
		var blocked := (not need.is_empty()) and (not staged)
		var btn := Button.new()
		btn.text = fn + (" 🔒" if blocked else "")
		btn.custom_minimum_size = Vector2(0, 26)
		btn.tooltip_text = ("%s：请先在「场景编排」中配置" % need) if blocked else "点击切换"
		btn.mouse_default_cursor_shape = Control.CURSOR_FORBIDDEN if blocked else Control.CURSOR_POINTING_HAND
		var is_on := bool(pkg_features.get(fk, false)) and not blocked
		_theme.apply_button_style(btn, "chip_active" if is_on else "chip", true)
		if blocked:
			btn.modulate.a = 0.48
		btn.pressed.connect(func():
			if blocked:
				toast_requested.emit("%s%s，请先进入「资产编辑 / 场景编排」配置" % [fn, need])
			else:
				pkg_features[fk] = not bool(pkg_features.get(fk, false))
				_rebuild_pkg_features()
				_commit_to_bound_unit("pkgFeatures")
		)
		_pkg_feat_wrap.add_child(btn)

	if not staged:
		var wrow := HBoxContainer.new()
		wrow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		wrow.add_theme_constant_override("separation", 4)
		var wl := Label.new()
		wl.text = "当前素材未做场景编排，部分动态交互功能不可用 · "
		wl.add_theme_color_override("font_color", _theme.c("warnBright"))
		wl.add_theme_font_size_override("font_size", 11)
		wrow.add_child(wl)
		var go := Button.new()
		go.text = "去编排"
		_theme.apply_button_style(go, "link", true)
		go.pressed.connect(func(): enter_3d_stage_requested.emit())
		wrow.add_child(go)
		_pkg_feat_wrap.add_child(wrow)

func _refresh_platform_cards() -> void:
	if _theme == null:
		return
	var style_on := _theme.make_flat(_theme.c("accentSoft"), _theme.c("accentBorder"), WorkbenchTheme.R_DRAWER, 1, 11, 10)
	var style_off := _theme.make_flat(_theme.c("subCardBg"), _theme.c("borderStrong"), WorkbenchTheme.R_DRAWER, 1, 11, 10)
	_plat_win_card.add_theme_stylebox_override("panel", style_on if pkg_win else style_off)
	_plat_apk_card.add_theme_stylebox_override("panel", style_on if pkg_apk else style_off)
	_plat_win_chk.set_tri_state("on" if pkg_win else "off")
	_plat_apk_chk.set_tri_state("on" if pkg_apk else "off")
	_plat_win_ic.texture = WorkbenchTheme.get_svg_icon("windows", 18, _theme.c("accentBright") if pkg_win else _theme.c("muted"))
	_plat_apk_ic.texture = WorkbenchTheme.get_svg_icon("android", 18, _theme.c("accentBright") if pkg_apk else _theme.c("muted"))

func _update_pkg_size() -> void:
	if _theme == null:
		return
	_apk_cap_warn.visible = (pkg_apk_cap_mb < 42)
	var lod_mul := 1.35 if pkg_lod == "high" else (0.65 if pkg_lod == "low" else 1.0)
	var sh_mul := 1.30 if pkg_apk_sh < 0 else (1.0 if pkg_apk_sh == 1 else 0.72)
	var apk_mb := int(round(32.0 + 54.0 * lod_mul * sh_mul + 8.0))
	_pkg_apk_val.text = "%d MB" % apk_mb
	_pkg_apk_val.add_theme_color_override("font_color", _theme.c("danger") if apk_mb > pkg_apk_cap_mb else _theme.c("ink"))
	_pkg_apk_bar.segs = [33.0, clampf((float(apk_mb) - 40.0) / 1.4, 15.0, 62.0), 9.0]
	_pkg_apk_bar.queue_redraw()
	_pkg_exe_row.modulate.a = 1.0 if pkg_win else 0.25
	_pkg_apk_row.modulate.a = 1.0 if pkg_apk else 0.25
	var off_hint := _pkg_est_card.find_child("PkgOffHint", true, false) as Label
	if off_hint != null:
		off_hint.visible = (not pkg_win and not pkg_apk)
		off_hint.add_theme_color_override("font_color", _theme.c("warnBright"))
		off_hint.add_theme_font_size_override("font_size", 11)

func _refresh_signing_ui() -> void:
	if _theme == null:
		return
	var w_notes := {
		"none": ["warn", "未签名：首次运行会弹出「Windows 已保护你的电脑」，用户需点「更多信息 → 仍要运行」。适合内部分发。"],
		"cert": ["ok", "OV / EV 代码签名证书（硬件令牌或 CA 云签名）：弹窗会显示发布者名称；新证书需积累下载信誉，初期仍可能提示一段时间。"],
		"cloud": ["ok", "云签名服务（如 Azure Artifact Signing）：无需 USB 令牌，可接入自动打包；需先通过身份验证。"],
	}
	var a_notes := {
		"debug": ["warn", "调试签名：每台电脑生成的密钥不同，装过的手机无法覆盖升级，且安装时风险提示更多；只适合自测。"],
		"release": ["ok", "发布密钥库：同一密钥签名的新版本可直接覆盖升级；签名方案 v2 + v3，targetSdk 36。请务必备份密钥库与密码。"],
	}
	var wn: Array = w_notes.get(sign_win, w_notes["none"])
	var an: Array = a_notes.get(sign_apk, a_notes["debug"])
	var w_ok := (String(wn[0]) == "ok")
	var a_ok := (String(an[0]) == "ok")
	_sign_win_note.add_theme_stylebox_override("panel", _theme.make_flat(_theme.c("successSoft" if w_ok else "warnSoft"), _theme.c("successBorder" if w_ok else "warnBorder"), WorkbenchTheme.R_CONTROL, 1, 9, 7))
	_sign_win_note_lbl.text = String(wn[1])
	_sign_win_note_lbl.add_theme_color_override("font_color", _theme.c("success" if w_ok else "warnBright"))
	_sign_win_note_lbl.add_theme_font_size_override("font_size", 11)

	_sign_apk_note.add_theme_stylebox_override("panel", _theme.make_flat(_theme.c("successSoft" if a_ok else "warnSoft"), _theme.c("successBorder" if a_ok else "warnBorder"), WorkbenchTheme.R_CONTROL, 1, 9, 7))
	_sign_apk_note_lbl.text = String(an[1])
	_sign_apk_note_lbl.add_theme_color_override("font_color", _theme.c("success" if a_ok else "warnBright"))
	_sign_apk_note_lbl.add_theme_font_size_override("font_size", 11)

	_sign_apk_box.visible = (sign_apk == "release")
	var is_bad := (sign_win == "none" or sign_apk == "debug")
	_sign_badge.set_badge("EXE %s · APK %s" % ["未签名" if sign_win == "none" else "已配置签名", "调试签名" if sign_apk == "debug" else "发布签名"], "warn" if is_bad else "ok", 0)

func set_locale(wb_dict: Dictionary) -> void:
	for k in wb_dict.keys():
		_locale[k] = String(wb_dict[k])
	_mode_seg.set_item_label("standard", _locale["modeStd"])
	_mode_seg.set_item_label("package", _locale["modePkg"])
	_preset_lbl.text = _locale["presetLabel"]
	_preset_seg.set_item_label("fast", _locale["presetFast"])
	_preset_seg.set_item_label("balanced", _locale["presetBalanced"])
	_preset_seg.set_item_label("hq", _locale["presetHq"])
	_fmt_lbl.text = _locale["formatLabel"]
	_sl_keep.title_lbl.text = _locale["keepLabel"]
	_lbl_adaptive.text = _locale["adaptiveShort"]
	_sl_iter.title_lbl.text = _locale["iterLabel"]
	_sl_color_err.title_lbl.text = _locale["colorErrLabel"]
	_sl_effort.title_lbl.text = _locale["effortLabel"]
	_sl_workers.title_lbl.text = _locale["workersLabel"]
	_est_title_lbl.text = _locale["estLabel"]
	sync_controls()

func apply_theme(th: WorkbenchTheme) -> void:
	_theme = th
	add_theme_stylebox_override("panel", th.style_panel_primary(0, 0))
	_bind_bar.add_theme_stylebox_override("panel", th.make_flat(th.c("subCardBg"), th.c("border"), WorkbenchTheme.R_CONTROL, 1, 10, 4))
	_bind_ic.texture = WorkbenchTheme.get_svg_icon("lock", 13, th.c("accentBright"))
	_bind_lbl.add_theme_color_override("font_color", th.c("text2"))
	_bind_lbl.add_theme_font_size_override("font_size", 11)
	_bind_badge.apply_theme(th)
	_mode_seg.apply_theme(th)
	_lock_banner.add_theme_stylebox_override("panel", th.make_flat(th.c("subCardBg"), th.c("borderStrong"), WorkbenchTheme.R_CONTROL, 1, 10, 7))
	_lock_ic.texture = WorkbenchTheme.get_svg_icon("lock", 14, th.c("text2"))
	_lock_lbl.add_theme_color_override("font_color", th.c("text2"))
	_lock_lbl.add_theme_font_size_override("font_size", 12)

	# Mode A
	_preset_lbl.add_theme_color_override("font_color", th.c("muted"))
	_preset_lbl.add_theme_font_size_override("font_size", 12)
	_preset_badge.apply_theme(th)
	_preset_seg.apply_theme(th)
	_fmt_lbl.add_theme_color_override("font_color", th.c("muted"))
	_fmt_lbl.add_theme_font_size_override("font_size", 12)
	_fmt_desc_lbl.add_theme_color_override("font_color", th.c("text2"))
	_fmt_desc_lbl.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
	_fmt_desc_lbl.add_theme_font_size_override("font_size", 11)

	_core_card.add_theme_stylebox_override("panel", th.style_subcard(12, 11))
	for sl in [_sl_keep, _sl_iter, _sl_color_err, _sl_voxel, _sl_opacity, _sl_effort, _sl_workers]:
		sl.apply_theme(th)
	_tog_adaptive.apply_theme(th)
	_lbl_adaptive.add_theme_color_override("font_color", th.c("ink"))
	_lbl_adaptive.add_theme_font_size_override("font_size", 12)
	_dot_adaptive.apply_theme(th)
	_tog_cap.apply_theme(th)
	_lbl_cap.add_theme_color_override("font_color", th.c("text2"))
	_lbl_cap.add_theme_font_size_override("font_size", 12)
	_dot_cap.apply_theme(th)
	_box_cap_mb.apply_theme(th)
	_core_div.color = th.c("divider")
	_workers_hint_lbl.add_theme_color_override("font_color", th.c("muted"))
	_workers_hint_lbl.add_theme_font_size_override("font_size", 11)
	_fmt_hint_lbl.add_theme_color_override("font_color", th.c("muted"))
	_fmt_hint_lbl.add_theme_font_size_override("font_size", 11)

	_drawer_sh.apply_theme(th)
	_sh_badge.apply_theme(th)
	_tog_sh_limit.apply_theme(th)
	_sh_band_seg.apply_theme(th)
	var sh_div := _drawer_sh.body_box.get_node_or_null("ShDiv") as ColorRect
	if sh_div != null:
		sh_div.color = th.c("divider")
	_box_min_keep.apply_theme(th)
	_box_max_try.apply_theme(th)
	th.apply_option_style(_opt_sog_ver)
	th.apply_option_style(_opt_spz_ver)

	_drawer_floaters.apply_theme(th)
	_tog_floaters.apply_theme(th)
	_floater_warn_box.add_theme_stylebox_override("panel", th.make_flat(th.c("warnSoft"), th.c("warnBorder"), WorkbenchTheme.R_CONTROL, 1, 10, 8))
	_floater_warn_lbl.add_theme_color_override("font_color", th.c("warnBright"))
	_floater_warn_lbl.add_theme_font_size_override("font_size", 12)
	_box_fl_voxel.apply_theme(th)
	_box_fl_opacity.apply_theme(th)
	_box_fl_contrib.apply_theme(th)

	# Mode B
	var id_card := _pkg_body.get_node_or_null("PkgIdCard") as PanelContainer
	if id_card != null:
		id_card.add_theme_stylebox_override("panel", th.style_subcard(12, 10))
		var ib := id_card.find_child("PkgIconBtn", true, false) as Button
		if ib != null:
			th.apply_button_style(ib, "primary", true)
		var cb := id_card.find_child("PkgCoverBtn", true, false) as Button
		if cb != null:
			th.apply_button_style(cb, "secondary", true)
	var bud_card := _pkg_body.get_node_or_null("PkgBudCard") as PanelContainer
	if bud_card != null:
		bud_card.add_theme_stylebox_override("panel", th.style_subcard(12, 10))
	var tpl_b := _pkg_body.find_child("TplReadyBadge", true, false) as WorkbenchAtoms.WbBadge
	if tpl_b != null:
		tpl_b.apply_theme(th)
	th.apply_line_edit_style(_pkg_title_le, false, true)
	th.apply_line_edit_style(_pkg_cover_le, false, true)
	_plat_win_chk.apply_theme(th)
	_plat_apk_chk.apply_theme(th)
	_refresh_platform_cards()
	_pkg_feat_badge.apply_theme(th)
	_lod_seg.apply_theme(th)
	_apk_sh_seg.apply_theme(th)
	_box_apk_cap.apply_theme(th)
	_apk_cap_warn.add_theme_color_override("font_color", th.c("danger"))
	_apk_cap_warn.add_theme_font_size_override("font_size", 11)
	_drawer_sign.apply_theme(th)
	_sign_badge.apply_theme(th)
	_sign_win_seg.apply_theme(th)
	_sign_apk_seg.apply_theme(th)
	var ks_le := _sign_apk_box.find_child("KeystoreLe", true, false) as LineEdit
	if ks_le != null: th.apply_line_edit_style(ks_le, true, true)
	var al_le := _sign_apk_box.find_child("AliasLe", true, false) as LineEdit
	if al_le != null: th.apply_line_edit_style(al_le, false, true)
	var kn := _sign_apk_box.find_child("KsNewBtn", true, false) as Button
	if kn != null: th.apply_button_style(kn, "secondary", true)
	var ki := _sign_apk_box.find_child("KsImpBtn", true, false) as Button
	if ki != null: th.apply_button_style(ki, "secondary", true)
	var sb_sdk := _sign_apk_box.find_child("SdkBadge", true, false) as WorkbenchAtoms.WbBadge
	if sb_sdk != null: sb_sdk.apply_theme(th)
	_refresh_signing_ui()

	# Fixed PublishFoot (Mode A & Mode B)
	var foot_sb := th.make_flat(th.c("panelBg"), Color(0, 0, 0, 0), 0, 0, 14, 11)
	foot_sb.border_width_top = 1
	foot_sb.border_color = th.c("divider")
	_std_foot.add_theme_stylebox_override("panel", foot_sb)
	_pkg_foot.add_theme_stylebox_override("panel", foot_sb.duplicate())

	var empty_sb := StyleBoxEmpty.new()
	for wrap in [_out_path_wrap, _pkg_path_wrap]:
		wrap.add_theme_stylebox_override("panel", th.make_flat(th.c("inputBg"), th.c("borderStrong"), WorkbenchTheme.R_CONTROL, 1, 9, 2))
	_out_path_ic.texture = WorkbenchTheme.get_svg_icon("folder", 15, th.c("muted"))
	_pkg_path_ic.texture = WorkbenchTheme.get_svg_icon("folder", 15, th.c("muted"))
	for le in [_out_path_le, _pkg_path_le]:
		le.add_theme_stylebox_override("normal", empty_sb)
		le.add_theme_stylebox_override("focus", empty_sb)
		le.add_theme_color_override("font_color", th.c("ink"))
		le.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
		le.add_theme_font_size_override("font_size", 12)
	_out_path_auto_lbl.add_theme_color_override("font_color", th.c("muted"))
	_out_path_auto_lbl.add_theme_font_size_override("font_size", 11)
	th.apply_button_style(_btn_browse_std, "secondary", true)
	th.apply_button_style(_btn_browse_pkg, "secondary", true)

	_est_card.add_theme_stylebox_override("panel", th.style_est_card(false))
	_est_title_lbl.add_theme_color_override("font_color", th.c("text2"))
	_est_title_lbl.add_theme_font_size_override("font_size", 12)
	_est_scope_lbl.add_theme_color_override("font_color", th.c("muted"))
	_est_scope_lbl.add_theme_font_size_override("font_size", 12)
	_est_saved_badge.apply_theme(th)
	_est_main_val.add_theme_color_override("font_color", th.c("ink"))
	_est_main_val.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
	_est_main_val.add_theme_font_size_override("font_size", 19)
	_est_orig_val.add_theme_color_override("font_color", th.c("muted"))
	_est_orig_val.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
	_est_orig_val.add_theme_font_size_override("font_size", 12)
	_est_bar_ctrl._theme = th
	_est_bar_ctrl.queue_redraw()

	_pkg_est_card.add_theme_stylebox_override("panel", th.style_est_card(true))
	_pkg_exe_bar._theme = th
	_pkg_apk_bar._theme = th
	_pkg_exe_val.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
	_pkg_apk_val.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
	for n in _pkg_est_card.find_children("*", "Label", true, false):
		var lb := n as Label
		if lb.has_meta("leg_tok"):
			lb.add_theme_color_override("font_color", th.c(String(lb.get_meta("leg_tok"))))
		elif lb.name == "MonoLbl":
			lb.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
			lb.add_theme_color_override("font_color", th.c("ink"))

	sync_controls()
	_rebuild_pkg_features()
	_update_pkg_size()
