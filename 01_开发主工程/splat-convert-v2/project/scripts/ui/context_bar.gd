class_name EditorContextBar
extends VBoxContainer

## 100% V1.9 Visual & Behavioral Parity Bottom-Center Dual-Stack Context Toolbar (#context-bar-stack)
## - Bar #1 (top): Active Tool Context Bar for ALL 15 tools (2-6, Y, O, K, M, F, J, U, L, Shift+T, T)
## - Bar #2 (bottom): Active CSG Volume / Occlusion Plane Bar (<Volume Name> | 替换 加选 减选 交集 | 坐标轴 W/E/R)
## - Upward Advanced Popovers (高级选项 ▴) for Y / K / F — never clipped!
## - Click-to-edit inline numeric slider readouts (Brush, Eyedropper, Semantic 2D Depth, Plane Inpaint Feather)
## - Plane Inpaint L0 Pure Color button & swatch pill open ColorWheelPicker cleanly UPWARD!

signal bool_op_changed(op: int)
signal visible_only_changed(on: bool)
signal footprint_toggled(on: bool)
signal brush_radius_changed(radius: float)
signal eyedropper_tol_changed(tol: float)
signal eyedropper_space_changed(hsv: bool)
signal opacity_filter_apply(mn: float, mx: float)
signal opacity_filter_preview(mn: float, mx: float)
signal size_filter_apply(mn: float, mx: float, metric: int)
signal size_filter_preview(mn: float, mx: float, metric: int)
signal size_metric_changed(metric: int)
signal floater_detect_apply(voxel_sz: float, max_n: int, max_op: float)
signal connected_radius_changed(radius: float)
signal semantic_mode_changed(mode_idx: int)
signal semantic_depth_changed(through: bool, depth_m: float, infinite: bool)
signal semantic_mask_preview_toggled(visible: bool)
signal semantic_run_requested(mode_idx: int)
signal semantic_clear_prompts()
signal semantic_refine_changed(mono_mode: bool, tol: float, color_tol: float, reach: float, fill_interior: bool, connected_only: bool, immediate: bool)
signal semantic_refine_reset_requested()
signal semantic_refine_closed()
signal inpaint_level_changed(level: int)
signal inpaint_feather_changed(feather: float)
signal inpaint_color_picker_requested(anchor: Control)
signal inpaint_download_l2_requested()
signal inpaint_open_models_dir_requested()
signal inpaint_run_requested()
signal sky_clean_analyze_requested()
signal sky_clean_params_changed(sky_str: float, spike_on: bool, spike_str: float, halo_str: float, horizon_str: float, hide_preview: bool)
signal sky_clean_backdrop_changed(mode: String)
signal sky_clean_apply_requested(as_selection_only: bool)
signal sky_clean_cancel_requested()
signal align_flip_requested()
signal align_undo_requested()
signal align_undo_point_requested()
signal align_reset_requested()
signal scale_reset_requested()
signal scale_repick_requested()
signal goto_measure_requested()
signal goto_scale_calib_requested()
signal measure_close_polygon_requested()
signal measure_undo_point_requested()
signal measure_cancel_base_pick_requested()
signal measure_clear_requested()
signal csg_select_requested(bool_op: int)
signal csg_gizmo_toggle_requested()

var _i18n: I18nManager
var _popup_layer: Control

var permanent_bool_op: int = 0
var temp_bool_op: int = -1
var explicit_immediate_op: int = -1
var last_activated_stack: String = "tool" # "tool" | "csg" — newer-activated bar stacks on top!
var visible_only: bool = false
var footprint_enabled: bool = false
var brush_radius: float = 24.0
var eyedropper_tol: float = 0.14
var eyedropper_color: Color = Color(0.55, 0.56, 0.58)
var eyedropper_has_picked: bool = false
var eyedropper_hsv: bool = false
var opacity_min: float = 0.0
var opacity_max: float = 0.15
var size_min: float = 0.0
var size_max: float = 0.5
var size_metric: int = 0
var floater_voxel: float = 0.12
var floater_max_n: int = 5
var floater_max_op: float = 0.95
var connected_radius: float = 0.15
var _opacity_hist_data: Dictionary = {}
var _size_hist_data: Dictionary = {}
var _opacity_hist_bar: FilterHistogramBar
var _size_hist_bar: FilterHistogramBar
var semantic_mode: int = 0 # 0=Auto, 1=2D, 2=3D
var semantic_resolved_mode: String = "3d" # "2d" | "3d"
var semantic_depth_through: bool = false
var semantic_depth_m: float = 0.8
var semantic_depth_inf: bool = false
var semantic_has_cached_box: bool = false
var semantic_mask_preview: bool = true
var semantic_prompt_count: int = 0
# Post-Semantic Selection Refinement Bar + Monochrome Closed-Shell Mode
var semantic_refine_ready: bool = false
var semantic_refine_mono: bool = false
var semantic_refine_tol: float = 0.0          # Standard mode: -1.0..+1.0 (contract < 0, expand > 0)
var semantic_refine_mono_tol: float = 0.16    # Monochrome mode: OKLab perceptual tolerance (0.04..0.45)
var semantic_refine_color_tol: float = 0.24   # Standard mode: OKLab color tolerance (0.05..0.55)
var semantic_refine_reach: float = 0.35       # Neighborhood search reach relative to object radius (0.05..1.50)
var semantic_refine_fill_interior: bool = true
var semantic_refine_connected_only: bool = true
var semantic_refine_dom_color: Color = Color(0.55, 0.56, 0.58)
var semantic_refine_count: int = 0
var semantic_refine_surface_count: int = 0
var semantic_refine_interior_count: int = 0
var semantic_refine_closed_shell: bool = false
var _sem_ref_stats_lbl: Label = null
var _sem_ref_swatch: PanelContainer = null
var _last_sem_refine_ready: bool = false
var inpaint_level: int = 2 # Spec 三.5: default L2 Smart LaMa (1-click download or temp switch L1 if missing!)
var inpaint_feather: float = 0.18
var inpaint_solid_color: Color = Color("#b4b4b4")
var inpaint_has_last_hole: bool = false
var inpaint_l2_installed: bool = false
var inpaint_l2_downloading: bool = false
var inpaint_l2_dl_pct: int = 0
var _inpaint_dl_btn: Button = null

# One-Click Sky Cleanup (M09b) real-time non-destructive controls
var sky_clean_ready: bool = false
var sky_clean_busy: bool = false
var sky_clean_is_aerial: bool = true
var sky_clean_sky_str: float = 0.55
var sky_clean_spike_on: bool = true
var sky_clean_spike_str: float = 0.72
var sky_clean_halo_str: float = 0.45
var sky_clean_horizon_str: float = 0.25
var sky_clean_hide_preview: bool = true
var sky_clean_backdrop: String = "default" # "default" | "night_blue" | "sunset" | "black" | "checker"
var sky_clean_matched_total: int = 0
var sky_clean_matched_sky: int = 0
var sky_clean_matched_spike: int = 0
var sky_clean_matched_halo: int = 0
var sky_clean_matched_horizon: int = 0
var sky_clean_ratio_pct: float = 0.0
var _sky_stats_lbl: Label = null
var _sky_backdrop_btns: Dictionary = {}

# Live dynamic state for Align / Measure / Scale / Volume bar
var align_point_count: int = 0
var align_completed: bool = false
var align_is_flipped: bool = false
var scale_factor: float = 1.0
var scale_calibrated: bool = false
var scale_unit: String = "m"
var scale_pick_count: int = 0
var measure_point_count: int = 0
var measure_closed: bool = false
var measure_sub_mode: String = "area"
var measure_picking_base_pts: bool = false
var measure_base_pick_count: int = 0
var active_volume_name: String = ""
var active_volume_kind: String = "box"
var gizmo_visible: bool = false

var _bool_btns: Array[Button] = []
var _brush_slider: ClickableSlider
var _inpaint_swatch_panel: PanelContainer
var _inpaint_hex_lbl: Label
var _inpaint_l0_btn: Button
var _inpaint_color_btn: Button
var _adv_popover: PanelContainer
var _adv_anchor_btn: Button
var _last_tool: String = "browse"
var _last_has_csg: bool = false
var _last_ai_status: String = ""

func _ready() -> void:
	add_theme_constant_override("separation", 8)
	alignment = BoxContainer.ALIGNMENT_END
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false

func setup(popup_layer: Control, i18n_mgr: I18nManager) -> void:
	_popup_layer = popup_layer
	_i18n = i18n_mgr

func set_i18n(mgr: I18nManager) -> void:
	_i18n = mgr
	rebuild_for_tool(_last_tool, _last_has_csg, _last_ai_status)

func _t(key: String, fb: String) -> String:
	return _i18n.t(key, {}, fb) if _i18n != null else fb

func _is_zh() -> bool:
	return _i18n == null or _i18n.current_lang == "zh-CN"

func get_effective_bool_op() -> int:
	return temp_bool_op if temp_bool_op >= 0 else permanent_bool_op

func consume_immediate_bool_op() -> int:
	if explicit_immediate_op >= 0:
		var v := explicit_immediate_op
		explicit_immediate_op = -1
		return v
	return get_effective_bool_op()

func update_download_progress(pct: int, label_text: String = "") -> void:
	inpaint_l2_dl_pct = clampi(pct, 0, 100)
	if _inpaint_dl_btn != null and is_instance_valid(_inpaint_dl_btn):
		_inpaint_dl_btn.text = label_text if not label_text.is_empty() else (("下载 LaMa 模型 %d%%…" if _is_zh() else "Downloading LaMa %d%%…") % inpaint_l2_dl_pct)
		_inpaint_dl_btn.disabled = inpaint_l2_downloading

func _fmt_sky_count(n: int) -> String:
	if _is_zh() and n >= 10000:
		return "%.1f万" % (float(n) / 10000.0)
	if n >= 1000000:
		return "%.2fM" % (float(n) / 1000000.0)
	if n >= 1000:
		return "%.1fK" % (float(n) / 1000.0)
	return str(n)

func update_sky_clean_stats(res: Dictionary) -> void:
	sky_clean_matched_total = int(res.get("matched_total", 0))
	sky_clean_matched_sky = int(res.get("matched_sky", 0))
	sky_clean_matched_spike = int(res.get("matched_spike", 0))
	sky_clean_matched_halo = int(res.get("matched_halo", 0))
	sky_clean_matched_horizon = int(res.get("matched_horizon", 0))
	sky_clean_ratio_pct = float(res.get("ratio_pct", 0.0))
	if _sky_stats_lbl != null and is_instance_valid(_sky_stats_lbl):
		_sky_stats_lbl.text = ("命中 %s (%.1f%%)" if _is_zh() else "Matched %s (%.1f%%)") % [_fmt_sky_count(sky_clean_matched_total), sky_clean_ratio_pct]
		_sky_stats_lbl.tooltip_text = (
			"天空与云层：%s 点\n冲天尖刺与雾球：%s 点\n楼顶白帽：%s 点\n地平线白边：%s 点" if _is_zh()
			else "Sky & Clouds: %s\nSpikes & Fog: %s\nRoof Halo: %s\nHorizon Skirt: %s"
		) % [
			_fmt_sky_count(sky_clean_matched_sky),
			_fmt_sky_count(sky_clean_matched_spike),
			_fmt_sky_count(sky_clean_matched_halo),
			_fmt_sky_count(sky_clean_matched_horizon),
		]

func sync_sky_backdrop_buttons(mode: String) -> void:
	sky_clean_backdrop = mode
	for k in _sky_backdrop_btns.keys():
		var b: Button = _sky_backdrop_btns[k]
		if b != null and is_instance_valid(b):
			ThemeManager.style_ctx_btn(b, String(k) == mode, 7, 8, 4)

func update_semantic_refine_stats(res: Dictionary) -> void:
	var ids: PackedInt32Array = res.get("indices", PackedInt32Array())
	semantic_refine_count = ids.size() if not ids.is_empty() else int(res.get("total_count", semantic_refine_count))
	semantic_refine_surface_count = int(res.get("surface_count", semantic_refine_count))
	semantic_refine_interior_count = int(res.get("interior_count", 0))
	semantic_refine_closed_shell = bool(res.get("closed_shell_detected", false))
	var dc = res.get("dominant_color")
	if dc is Color:
		semantic_refine_dom_color = dc
	if _sem_ref_swatch != null and is_instance_valid(_sem_ref_swatch):
		_sem_ref_swatch.add_theme_stylebox_override("panel", ThemeManager.make_box(semantic_refine_dom_color, Color(1, 1, 1, 0.42), 1, 5, 0, 0))
		var hx := "#" + semantic_refine_dom_color.to_html(false).to_upper()
		_sem_ref_swatch.tooltip_text = (("自动提取主色 %s (R:%d G:%d B:%d)\n基于当前选区 OKLab 密度峰自动锁定主体颜色" if _is_zh() else "Auto Dominant Color %s (R:%d G:%d B:%d)") % [hx, int(semantic_refine_dom_color.r * 255), int(semantic_refine_dom_color.g * 255), int(semantic_refine_dom_color.b * 255)])
	if _sem_ref_stats_lbl != null and is_instance_valid(_sem_ref_stats_lbl):
		if semantic_refine_mono and semantic_refine_interior_count > 0:
			_sem_ref_stats_lbl.text = ("%s 点 (内+%s)" if _is_zh() else "%s pts (+%s in)") % [_fmt_sky_count(semantic_refine_count), _fmt_sky_count(semantic_refine_interior_count)]
			_sem_ref_stats_lbl.tooltip_text = ("表层主色：%s 点\n闭合内部自动填充：%s 点\n总计：%s 点" if _is_zh() else "Surface: %s\nEnclosed Interior: %s\nTotal: %s") % [_fmt_sky_count(semantic_refine_surface_count), _fmt_sky_count(semantic_refine_interior_count), _fmt_sky_count(semantic_refine_count)]
		else:
			_sem_ref_stats_lbl.text = ("%s 点" if _is_zh() else "%s pts") % _fmt_sky_count(semantic_refine_count)
			_sem_ref_stats_lbl.tooltip_text = ("当前微调后选区总点数：%d" if _is_zh() else "Current refined selection: %d splats") % semantic_refine_count

func set_temp_bool_op(op: int) -> void:
	temp_bool_op = op
	_update_bool_highlights()

func set_brush_radius_external(r: float) -> void:
	brush_radius = clampf(r, 6.0, 360.0)
	if _brush_slider != null:
		_brush_slider.set_value_no_signal(brush_radius)

func set_filter_histogram(kind: int, data: Dictionary) -> void:
	if kind == 0:
		_opacity_hist_data = data
		if _opacity_hist_bar != null and is_instance_valid(_opacity_hist_bar):
			_opacity_hist_bar.set_histogram_data(data)
			_opacity_hist_bar.set_selected_range(opacity_min, opacity_max)
	else:
		_size_hist_data = data
		if _size_hist_bar != null and is_instance_valid(_size_hist_bar):
			_size_hist_bar.set_histogram_data(data)
			_size_hist_bar.set_selected_range(size_min, size_max)

func set_inpaint_solid_color_external(col: Color) -> void:
	inpaint_solid_color = Color(col.r, col.g, col.b, 1.0)
	var hx := "#" + inpaint_solid_color.to_html(false).to_upper()
	if _inpaint_swatch_panel != null and is_instance_valid(_inpaint_swatch_panel):
		_inpaint_swatch_panel.add_theme_stylebox_override("panel", ThemeManager.make_box(inpaint_solid_color, Color(1, 1, 1, 0.30), 1, 4, 0, 0))
	if _inpaint_hex_lbl != null and is_instance_valid(_inpaint_hex_lbl):
		_inpaint_hex_lbl.text = hx

func get_inpaint_color_anchor() -> Control:
	if _inpaint_color_btn != null and is_instance_valid(_inpaint_color_btn):
		return _inpaint_color_btn
	if _inpaint_l0_btn != null and is_instance_valid(_inpaint_l0_btn):
		return _inpaint_l0_btn
	return self

func open_inpaint_color_wheel_for_test() -> void:
	inpaint_level = 0
	rebuild_for_tool(_last_tool, _last_has_csg, _last_ai_status)
	inpaint_color_picker_requested.emit(get_inpaint_color_anchor())

func close_adv_popover() -> void:
	if _adv_popover != null and is_instance_valid(_adv_popover):
		_adv_popover.queue_free()
	_adv_popover = null
	if _adv_anchor_btn != null and is_instance_valid(_adv_anchor_btn):
		ThemeManager.style_ctx_btn(_adv_anchor_btn, false, 8, 12, 6)
	_adv_anchor_btn = null

func rebuild_for_tool(tool_name: String, has_active_csg: bool = false, ai_status: String = "") -> void:
	var was_visible := visible
	var prev_tool_name := _last_tool
	var prev_csg := _last_has_csg
	var prev_sem_ref := _last_sem_refine_ready
	_last_tool = tool_name
	_last_has_csg = has_active_csg
	_last_ai_status = ai_status
	_last_sem_refine_ready = (tool_name == "semantic" and semantic_refine_ready)
	close_adv_popover()
	for c in get_children():
		c.queue_free()
	_bool_btns.clear()
	_brush_slider = null
	_opacity_hist_bar = null
	_size_hist_bar = null
	_inpaint_swatch_panel = null
	_inpaint_hex_lbl = null
	_inpaint_l0_btn = null
	_inpaint_color_btn = null
	_inpaint_dl_btn = null
	_sky_stats_lbl = null
	_sky_backdrop_btns.clear()
	_sem_ref_stats_lbl = null
	_sem_ref_swatch = null

	var has_tool_bar := (tool_name != "browse")
	if has_tool_bar and (prev_tool_name != tool_name):
		last_activated_stack = "tool"
	elif has_active_csg and not prev_csg:
		last_activated_stack = "csg"
	visible = has_tool_bar or has_active_csg
	if not visible:
		return

	var sem_refine_card: PanelContainer = null
	var sky_sliders_card: PanelContainer = null
	var tool_card: PanelContainer = null
	if has_tool_bar:
		if tool_name == "semantic" and semantic_refine_ready:
			sem_refine_card = _make_bar_card()
			var rrow := sem_refine_card.get_child(0) as HBoxContainer
			_populate_semantic_refine_row(rrow)
		if tool_name == "sky_clean" and sky_clean_ready:
			sky_sliders_card = _make_bar_card()
			var srow := sky_sliders_card.get_child(0) as HBoxContainer
			_populate_sky_sliders_row(srow)
		tool_card = _make_bar_card()
		var row := tool_card.get_child(0) as HBoxContainer
		_populate_tool_bar(row, tool_name, ai_status)

	var csg_card: PanelContainer = null
	if has_active_csg:
		csg_card = _make_bar_card()
		var crow := csg_card.get_child(0) as HBoxContainer
		var vtitle := active_volume_name if not active_volume_name.is_empty() else ("包裹体作用域" if _is_zh() else "CSG Volume")
		_add_bar_title(crow, vtitle)
		if active_volume_kind == "plane":
			var pl := Label.new()
			pl.text = "遮挡平面生效中：平面后方高斯点将被屏蔽（可在场景管理器切换启用）" if _is_zh() else "Occlusion plane active: hides splats behind plane"
			pl.add_theme_font_size_override("font_size", 11)
			pl.add_theme_color_override("font_color", Color("#cbd5e1"))
			crow.add_child(pl)
		else:
			_add_immediate_bool_group(crow, func(op_i): csg_select_requested.emit(op_i))
		var gbtn := Button.new()
		gbtn.focus_mode = Control.FOCUS_NONE
		gbtn.add_theme_font_size_override("font_size", 11)
		gbtn.tooltip_text = "开关当前包裹体 3D 变换坐标轴 (W 移动 / E 旋转 / R 缩放)" if _is_zh() else "Toggle 3D transform gizmo for active volume (W/E/R)"
		ThemeManager.style_ctx_btn(gbtn, gizmo_visible, 7, 9, 4)
		var ghb := HBoxContainer.new()
		ghb.set_anchors_preset(Control.PRESET_FULL_RECT)
		ghb.alignment = BoxContainer.ALIGNMENT_CENTER
		ghb.add_theme_constant_override("separation", 5)
		ghb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var gl := Label.new()
		gl.text = "坐标轴" if _is_zh() else "Gizmo"
		gl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		gl.add_theme_font_size_override("font_size", 12)
		ghb.add_child(gl)
		ghb.add_child(ThemeManager.make_kbd_badge("W/E/R"))
		gbtn.add_child(ghb)
		gbtn.custom_minimum_size = Vector2(96, 28)
		gbtn.pressed.connect(func(): csg_gizmo_toggle_requested.emit())
		crow.add_child(gbtn)

	# Spec 一.2 Dynamic Dual-Stack: newer-activated category stacks on TOP!
	var order: Array = [csg_card, sem_refine_card, sky_sliders_card, tool_card] if last_activated_stack == "csg" else [sem_refine_card, sky_sliders_card, tool_card, csg_card]
	for card_item in order:
		if card_item == null:
			continue
		add_child(card_item)
		if card_item == sem_refine_card and ((not prev_sem_ref) or (not was_visible) or (prev_tool_name != tool_name)):
			UiMotion.slide_up(card_item, 0.17, true)
		elif (card_item == tool_card or card_item == sky_sliders_card) and ((not was_visible) or (prev_tool_name != tool_name)):
			UiMotion.slide_up(card_item, 0.17, true)
		elif card_item == csg_card and ((not was_visible) or (not prev_csg)):
			UiMotion.slide_up(card_item, 0.17, true)

	_update_bool_highlights()

func _populate_tool_bar(row: HBoxContainer, tool_name: String, ai_status: String) -> void:
	var title_map := {
		"box": _t("editor.rail.rect", "框选"),
		"lasso": _t("editor.rail.lasso", "套索"),
		"ellipse": _t("editor.rail.ellipse", "椭圆"),
		"polygon": _t("editor.rail.poly", "多边形"),
		"brush": _t("editor.rail.brush", "画笔"),
		"eyedropper": _t("editor.rail.eyedropperFull", "吸管选择"),
		"opacity": _t("editor.rail.opacitySelFull", "透明度选择"),
		"size": _t("editor.rail.sizeSelFull", "尺寸选择"),
		"floater": _t("editor.rail.floaterSelFull", "悬浮点选择"),
		"connected": _t("editor.rail.connectedSelFull", "3D 连通体"),
		"semantic": _t("editor.rail.semanticSelFull", "语义选择"),
		"inpaint": _t("editor.rail.planeInpaintFull", "平面补洞"),
		"sky_clean": _t("editor.rail.skyCleanFull", "一键清理天空"),
		"vertical_align": _t("editor.rail.verticalAlignFull", "垂线摆正"),
		"plane_align": _t("editor.rail.groundAlignFull", "平面摆正"),
		"scale_cal": _t("editor.rail.scaleCalibFull", "比例尺校准"),
		"measure": _t("editor.rail.smartMeasureFull", "智能测量笔"),
	}
	_add_bar_title(row, title_map.get(tool_name, tool_name))

	match tool_name:
		# 1. Basic Select (2-5): Title | [替换][加选][减选][交集] | □ 只选可见点  □ 整个高斯点
		"box", "lasso", "ellipse", "polygon":
			_add_bool_group(row)
			_add_basic_inline_checkboxes(row)

		# 2. Brush (6): Title | [替换][加选][减选][交集] | 半径 [——●——] 24px | □ 只选可见点  □ 整个高斯点
		"brush":
			_add_bool_group(row)
			var rl := Label.new(); rl.text = "半径" if _is_zh() else "Radius"
			rl.add_theme_font_size_override("font_size", 13); rl.add_theme_color_override("font_color", Color("#cbd5e1"))
			_brush_slider = ClickableSlider.new()
			_brush_slider.custom_minimum_size = Vector2(162, 26)
			_brush_slider.setup(brush_radius, 6.0, 360.0, 1.0, 24.0, 0, "px", 1.0, 0.0, 42.0)
			_brush_slider.value_changed.connect(func(v): brush_radius = v; brush_radius_changed.emit(v))
			row.add_child(rl); row.add_child(_brush_slider)
			_add_basic_inline_checkboxes(row)

		# 3. Eyedropper (Y): Title | [rounded swatch] 容差 [——●——] 14% | [替换..交集] | [高级选项 ▴]
		"eyedropper":
			var sw := PanelContainer.new()
			sw.custom_minimum_size = Vector2(20, 20)
			sw.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			sw.add_theme_stylebox_override("panel", ThemeManager.make_box(eyedropper_color, Color(1, 1, 1, 0.35), 1, 5, 0, 0))
			var hx := "#" + eyedropper_color.to_html(false).to_upper()
			sw.tooltip_text = (("已采样颜色 %s (R:%d G:%d B:%d)" if _is_zh() else "Sampled %s (R:%d G:%d B:%d)") % [hx, int(eyedropper_color.r * 255), int(eyedropper_color.g * 255), int(eyedropper_color.b * 255)]) if eyedropper_has_picked else ("点击视口任意高斯点采样目标颜色" if _is_zh() else "Click any splat to sample color")
			var tl := Label.new(); tl.text = "容差" if _is_zh() else "Tolerance"
			tl.add_theme_font_size_override("font_size", 13); tl.add_theme_color_override("font_color", Color("#cbd5e1"))
			var sl := ClickableSlider.new()
			sl.custom_minimum_size = Vector2(158, 26)
			sl.setup(eyedropper_tol, 0.02, 0.60, 0.01, 0.14, 0, "%", 100.0, 0.0, 38.0)
			sl.value_changed.connect(func(v): eyedropper_tol = v; eyedropper_tol_changed.emit(v))
			row.add_child(sw); row.add_child(tl); row.add_child(sl)
			_add_bool_group(row)
			_add_adv_trigger(row, func(pop_vb: VBoxContainer):
				var ml := Label.new(); ml.text = "颜色空间模式" if _is_zh() else "Color Space Mode"
				ml.add_theme_font_size_override("font_size", 11); ml.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
				var opt := StudioDropdown.new()
				opt.pill_radius = 8
				opt.control_font_size = 12
				opt.row_height = 30
				opt.custom_minimum_size = Vector2(214, 30)
				opt.set_popup_layer(_popup_layer)
				opt.add_item("RGB 欧氏容差" if _is_zh() else "RGB Euclidean Tolerance")
				opt.add_item("HSL 感知容差（抗明暗）" if _is_zh() else "HSL Perceptual Tolerance")
				opt.selected = 1 if eyedropper_hsv else 0
				opt.item_selected.connect(func(i): eyedropper_hsv = (i == 1); eyedropper_space_changed.emit(eyedropper_hsv))
				pop_vb.add_child(ml); pop_vb.add_child(opt)
			)

		# 4. Opacity (O): Title | [Histogram] 下限 [0]  上限 [0.15] | [替换][加选][减选][交集]
		"opacity":
			var hbar := FilterHistogramBar.new()
			hbar.set_default_range(0.0, 0.15)
			hbar.tooltip_text = "不透明度直方图滑块：拖动左右手柄调下限/上限，拖动橙色区间整体平移，双击重置" if _is_zh() else "Opacity range slider: drag left/right handles, drag orange band to pan, double-click to reset"
			if not _opacity_hist_data.is_empty():
				hbar.set_histogram_data(_opacity_hist_data)
			hbar.set_selected_range(opacity_min, opacity_max)
			_opacity_hist_bar = hbar
			var mn := _make_ctx_num("下限" if _is_zh() else "Min", opacity_min, 0.0, 1.0, 0.01, 0.0, 2, 68)
			mn.tooltip_text = "不透明度筛选下限 (0.00–1.00)，左右拖拽实时预览" if _is_zh() else "Opacity lower bound (0.00-1.00), drag for live preview"
			var mx := _make_ctx_num("上限" if _is_zh() else "Max", opacity_max, 0.0, 1.0, 0.01, 0.15, 2, 68)
			mx.tooltip_text = "不透明度筛选上限 (0.00–1.00)，左右拖拽实时预览" if _is_zh() else "Opacity upper bound (0.00-1.00), drag for live preview"
			mn.value_changed.connect(func(v): opacity_min = v; hbar.set_selected_range(opacity_min, opacity_max); opacity_filter_preview.emit(opacity_min, opacity_max))
			mx.value_changed.connect(func(v): opacity_max = v; hbar.set_selected_range(opacity_min, opacity_max); opacity_filter_preview.emit(opacity_min, opacity_max))
			hbar.range_changed.connect(func(lo, hi):
				opacity_min = snappedf(minf(lo, hi), 0.01)
				opacity_max = snappedf(maxf(lo, hi), 0.01)
				mn.set_value_no_signal(opacity_min)
				mx.set_value_no_signal(opacity_max)
				opacity_filter_preview.emit(opacity_min, opacity_max)
			)
			row.add_child(hbar); row.add_child(mn); row.add_child(mx)
			_add_immediate_bool_group(row, func(op_i): permanent_bool_op = op_i; explicit_immediate_op = op_i; opacity_filter_apply.emit(opacity_min, opacity_max))

		# 5. Size (K): Title | [Histogram] 最小 [0]  最大 [0.5] | [替换..交集] | [高级选项 ▴]
		"size":
			var hbar := FilterHistogramBar.new()
			hbar.set_default_range(0.0, 0.5)
			hbar.tooltip_text = "尺寸直方图滑块：拖动左右手柄调最小/最大，拖动橙色区间整体平移，双击重置" if _is_zh() else "Size range slider: drag left/right handles, drag orange band to pan, double-click to reset"
			if not _size_hist_data.is_empty():
				hbar.set_histogram_data(_size_hist_data)
			hbar.set_selected_range(size_min, size_max)
			_size_hist_bar = hbar
			var mn := _make_ctx_num("最小" if _is_zh() else "Min", size_min, 0.0, 50.0, 0.01, 0.0, 2, 68)
			mn.tooltip_text = "高斯球尺寸筛选下限，左右拖拽实时预览" if _is_zh() else "Gaussian size lower bound, drag for live preview"
			var mx := _make_ctx_num("最大" if _is_zh() else "Max", size_max, 0.0, 50.0, 0.02, 0.5, 2, 68)
			mx.tooltip_text = "高斯球尺寸筛选上限，左右拖拽实时预览" if _is_zh() else "Gaussian size upper bound, drag for live preview"
			mn.value_changed.connect(func(v): size_min = v; hbar.set_selected_range(size_min, size_max); size_filter_preview.emit(size_min, size_max, size_metric))
			mx.value_changed.connect(func(v): size_max = v; hbar.set_selected_range(size_min, size_max); size_filter_preview.emit(size_min, size_max, size_metric))
			hbar.range_changed.connect(func(lo, hi):
				size_min = snappedf(minf(lo, hi), 0.01)
				size_max = snappedf(maxf(lo, hi), 0.01)
				mn.set_value_no_signal(size_min)
				mx.set_value_no_signal(size_max)
				size_filter_preview.emit(size_min, size_max, size_metric)
			)
			row.add_child(hbar); row.add_child(mn); row.add_child(mx)
			_add_immediate_bool_group(row, func(op_i): permanent_bool_op = op_i; explicit_immediate_op = op_i; size_filter_apply.emit(size_min, size_max, size_metric))
			_add_adv_trigger(row, func(pop_vb: VBoxContainer):
				var ml := Label.new(); ml.text = "尺寸度量方式" if _is_zh() else "Size Metric"
				ml.add_theme_font_size_override("font_size", 11); ml.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
				var opt := StudioDropdown.new()
				opt.pill_radius = 8
				opt.control_font_size = 12
				opt.row_height = 30
				opt.custom_minimum_size = Vector2(214, 30)
				opt.set_popup_layer(_popup_layer)
				for s in (["最大主轴尺度", "三轴平均尺度", "长细比（细长毛刺）"] if _is_zh() else ["Max Principal Axis", "Mean Axis Scale", "Aspect Ratio (Spikes)"]):
					opt.add_item(s)
				opt.selected = size_metric
				opt.item_selected.connect(func(i): size_metric = i; size_metric_changed.emit(i))
				pop_vb.add_child(ml); pop_vb.add_child(opt)
			)

		# 6. Semantic (M): Title | [自动][2D][3D] | ([表面][穿透] + depth) | [蒙版预览] | <status> | [替换..交集] | [沿用上次框]
		"semantic":
			var modes := [["自动", "Auto"], ["2D", "2D"], ["3D", "3D"]]
			var tips := [
				"智能判别：平面区域用 2D，立体物体用 3D 多视角（切回 2D/3D 立即复用上次框重算）" if _is_zh() else "Auto-classify 2D coplanar vs 3D volumetric",
				"2D 单视角分割（支持 表面 / 穿透深度截断 / 无限穿透 实时滑块刷新）" if _is_zh() else "2D single-view mask with real-time surface/depth cutoff",
				"3D 多视角可见性雕刻 + 遮挡预筛绕行 + 锚点连通图去漏选" if _is_zh() else "3D multi-view visibility carving with occlusion rerouting",
			]
			for i in 3:
				var mb := Button.new()
				mb.text = modes[i][0] if _is_zh() else modes[i][1]
				mb.tooltip_text = tips[i]
				mb.focus_mode = Control.FOCUS_NONE
				mb.custom_minimum_size = Vector2(52, 32)
				mb.add_theme_font_size_override("font_size", 13)
				ThemeManager.style_ctx_btn(mb, semantic_mode == i, 8, 12, 6)
				var mi: int = i
				mb.pressed.connect(func():
					semantic_mode = mi
					semantic_mode_changed.emit(mi)
					rebuild_for_tool(_last_tool, _last_has_csg, _last_ai_status)
				)
				row.add_child(mb)

			# Conditional 2D Surface / Through depth controls (exact V1.9 viewport.js:4557!)
			var show_2d_depth := (semantic_mode == 1) or (semantic_mode == 0 and semantic_has_cached_box and semantic_resolved_mode == "2d")
			if show_2d_depth:
				var b_surf := Button.new(); b_surf.text = "表面" if _is_zh() else "Surface"; b_surf.focus_mode = Control.FOCUS_NONE; b_surf.add_theme_font_size_override("font_size", 12)
				ThemeManager.style_ctx_btn(b_surf, not semantic_depth_through, 7, 9, 5)
				b_surf.pressed.connect(func():
					semantic_depth_through = false
					semantic_depth_changed.emit(false, semantic_depth_m, semantic_depth_inf)
					rebuild_for_tool(_last_tool, _last_has_csg, _last_ai_status)
				)
				var b_thru := Button.new(); b_thru.text = "穿透" if _is_zh() else "Through"; b_thru.focus_mode = Control.FOCUS_NONE; b_thru.add_theme_font_size_override("font_size", 12)
				ThemeManager.style_ctx_btn(b_thru, semantic_depth_through, 7, 9, 5)
				b_thru.pressed.connect(func():
					semantic_depth_through = true
					semantic_depth_changed.emit(true, semantic_depth_m, semantic_depth_inf)
					rebuild_for_tool(_last_tool, _last_has_csg, _last_ai_status)
				)
				row.add_child(b_surf); row.add_child(b_thru)
				if semantic_depth_through:
					var dsl := ClickableSlider.new()
					dsl.custom_minimum_size = Vector2(104, 22)
					dsl.setup(semantic_depth_m, 0.05, 15.0, 0.05, 0.8, 2, "m", 1.0, 0.0, 38.0)
					dsl.disabled = semantic_depth_inf
					if semantic_depth_inf: dsl.set_display_override("∞")
					dsl.value_changed.connect(func(v): semantic_depth_m = v; semantic_depth_changed.emit(true, v, semantic_depth_inf))
					var inf_c := CheckBox.new(); inf_c.text = "无限" if _is_zh() else "∞"; inf_c.button_pressed = semantic_depth_inf; inf_c.add_theme_font_size_override("font_size", 11)
					inf_c.toggled.connect(func(on):
						semantic_depth_inf = on
						semantic_depth_changed.emit(true, semantic_depth_m, on)
						rebuild_for_tool(_last_tool, _last_has_csg, _last_ai_status)
					)
					row.add_child(dsl); row.add_child(inf_c)

			if semantic_has_cached_box:
				var mbtn := Button.new()
				mbtn.text = ("蒙版" if _is_zh() else "Mask")
				mbtn.tooltip_text = "切换实时 2D 语义 Mask 预览蒙版显示" if _is_zh() else "Toggle live 2D SAM mask overlay"
				mbtn.focus_mode = Control.FOCUS_NONE
				mbtn.add_theme_font_size_override("font_size", 11)
				ThemeManager.style_ctx_btn(mbtn, semantic_mask_preview, 7, 8, 4)
				mbtn.pressed.connect(func():
					semantic_mask_preview = not semantic_mask_preview
					semantic_mask_preview_toggled.emit(semantic_mask_preview)
					rebuild_for_tool(_last_tool, _last_has_csg, _last_ai_status)
				)
				row.add_child(mbtn)

			var st := Label.new()
			st.text = ai_status if not ai_status.is_empty() else ("SAM 2.1 Tiny · 待命" if _is_zh() else "SAM 2.1 Tiny · Standby")
			st.add_theme_font_size_override("font_size", 11)
			st.add_theme_color_override("font_color", Color("#fde68a"))
			row.add_child(st)
			_add_bool_group(row)
			if semantic_has_cached_box:
				var rb := Button.new(); rb.text = "沿用上次框" if _is_zh() else "Reuse Box"; rb.focus_mode = Control.FOCUS_NONE; rb.add_theme_font_size_override("font_size", 11)
				rb.tooltip_text = "沿用上次 Shift+框选区域立即按当前模式重新分割" if _is_zh() else "Re-run segmentation using the last Shift+drag box"
				ThemeManager.style_ctx_btn(rb, false, 7, 9, 4)
				rb.pressed.connect(func(): semantic_run_requested.emit(semantic_mode))
				row.add_child(rb)

		# 7. Floater (F): Title | 体素尺度 [0.12]  最大邻域数 [5] | [替换..交集] | [高级选项 ▴]
		"floater":
			var vx := _make_ctx_num("体素尺度" if _is_zh() else "Voxel Size", floater_voxel, 0.01, 5.0, 0.01, 0.12, 2, 62)
			vx.tooltip_text = "三维空间划分网格尺寸（越大检测范围越宽，越小仅捉紧邻噪点）" if _is_zh() else "3D voxel cell size for density estimation"
			vx.value_changed.connect(func(v): floater_voxel = v)
			var nb := _make_ctx_num("最大邻域数" if _is_zh() else "Max Neighbors", float(floater_max_n), 0.0, 50.0, 1.0, 5.0, 0, 50)
			nb.tooltip_text = "体素邻域内高斯点总数 ≤ 该值即判定为孤立浮空飞点" if _is_zh() else "Max neighbors in 3x3x3 voxel neighborhood to classify as floater"
			nb.value_changed.connect(func(v): floater_max_n = int(round(v)))
			row.add_child(vx); row.add_child(nb)
			_add_immediate_bool_group(row, func(op_i): permanent_bool_op = op_i; explicit_immediate_op = op_i; floater_detect_apply.emit(floater_voxel, floater_max_n, floater_max_op))
			_add_adv_trigger(row, func(pop_vb: VBoxContainer):
				var opf := _make_ctx_num("仅筛选透明度 ≤" if _is_zh() else "Max Opacity ≤", floater_max_op, 0.05, 1.0, 0.02, 0.95, 2, 66)
				opf.value_changed.connect(func(v): floater_max_op = v)
				pop_vb.add_child(opf)
			)

		# 7b. 3D Connected Body: Title | 连接半径 [——●——] 0.15m | [替换][加选][减选][交集]
		"connected":
			var rl := Label.new(); rl.text = "连接半径" if _is_zh() else "Link Radius"
			rl.add_theme_font_size_override("font_size", 13); rl.add_theme_color_override("font_color", Color("#cbd5e1"))
			var rsl := ClickableSlider.new()
			rsl.custom_minimum_size = Vector2(158, 26)
			rsl.setup(connected_radius, 0.02, 2.0, 0.01, 0.15, 2, "m", 1.0, 0.0, 44.0)
			rsl.value_changed.connect(func(v): connected_radius = v; connected_radius_changed.emit(v))
			row.add_child(rl); row.add_child(rsl)
			_add_bool_group(row)

		# 8. Plane Inpaint (J): Title | [L0 纯色][L1 极速几何][L2 智能修复] | ([swatch #C4C4C4]) | 边缘羽化 [——●——] 18%
		"inpaint":
			var lv_defs := [
				["L0 纯色", "L0 Pure Color", "按纯色色盘一键生成平整色块高斯补片（点击打开色环）"],
				["L1 极速几何", "L1 Geometric", "基于周围边界几何与颜色实时调和补洞（毫秒级）"],
				["L2 智能修复", "L2 Smart LaMa", "调用本地 LaMa AI 模型进行纹理级平面修补"],
			]
			for i in 3:
				var lb := Button.new()
				lb.text = lv_defs[i][0] if _is_zh() else lv_defs[i][1]
				lb.tooltip_text = lv_defs[i][2]
				lb.focus_mode = Control.FOCUS_NONE
				lb.add_theme_font_size_override("font_size", 12)
				ThemeManager.style_ctx_btn(lb, inpaint_level == i, 7, 10, 5)
				if i == 0: _inpaint_l0_btn = lb
				var li: int = i
				lb.pressed.connect(func():
					inpaint_level = li
					inpaint_level_changed.emit(li)
					rebuild_for_tool(_last_tool, _last_has_csg, _last_ai_status)
					if li == 0:
						inpaint_color_picker_requested.emit(get_inpaint_color_anchor())
				)
				row.add_child(lb)

			if inpaint_level == 0:
				var cbtn := Button.new()
				cbtn.focus_mode = Control.FOCUS_NONE
				cbtn.custom_minimum_size = Vector2(92, 28)
				ThemeManager.style_ctx_btn(cbtn, false, 7, 8, 4)
				var chb := HBoxContainer.new()
				chb.set_anchors_preset(Control.PRESET_FULL_RECT)
				chb.alignment = BoxContainer.ALIGNMENT_CENTER
				chb.add_theme_constant_override("separation", 6)
				chb.mouse_filter = Control.MOUSE_FILTER_IGNORE
				_inpaint_swatch_panel = PanelContainer.new()
				_inpaint_swatch_panel.custom_minimum_size = Vector2(14, 14)
				_inpaint_swatch_panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
				_inpaint_swatch_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
				_inpaint_swatch_panel.add_theme_stylebox_override("panel", ThemeManager.make_box(inpaint_solid_color, Color(1, 1, 1, 0.30), 1, 4, 0, 0))
				_inpaint_hex_lbl = Label.new()
				_inpaint_hex_lbl.text = "#" + inpaint_solid_color.to_html(false).to_upper()
				_inpaint_hex_lbl.add_theme_font_size_override("font_size", 11)
				_inpaint_hex_lbl.add_theme_color_override("font_color", Color("#e2e8f0"))
				_inpaint_hex_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
				chb.add_child(_inpaint_swatch_panel); chb.add_child(_inpaint_hex_lbl)
				cbtn.add_child(chb)
				cbtn.pressed.connect(func(): inpaint_color_picker_requested.emit(cbtn))
				_inpaint_color_btn = cbtn
				row.add_child(cbtn)

			var fl := Label.new(); fl.text = "边缘羽化" if _is_zh() else "Feather"
			fl.add_theme_font_size_override("font_size", 12); fl.add_theme_color_override("font_color", Color("#cbd5e1"))
			var fsl := ClickableSlider.new()
			fsl.custom_minimum_size = Vector2(132, 22)
			fsl.setup(inpaint_feather, 0.05, 0.45, 0.01, 0.18, 0, "%", 100.0, 0.0, 34.0)
			fsl.value_changed.connect(func(v): inpaint_feather = v; inpaint_feather_changed.emit(v))
			row.add_child(fl); row.add_child(fsl)

			# Spec 三.5 L2 LaMa ONNX missing-model: 1-click download OR temporary fallback to L1 + offline folder shortcut!
			if inpaint_level == 2 and not inpaint_l2_installed:
				var dl_btn := Button.new()
				dl_btn.focus_mode = Control.FOCUS_NONE
				dl_btn.add_theme_font_size_override("font_size", 11)
				if inpaint_l2_downloading:
					dl_btn.text = ("下载 LaMa 模型 %d%%…" if _is_zh() else "Downloading LaMa %d%%…") % inpaint_l2_dl_pct
					dl_btn.disabled = true
				else:
					dl_btn.text = "下载 LaMa 模型 (198MB)" if _is_zh() else "Download LaMa (198MB)"
				dl_btn.tooltip_text = "自动优选国内/国际镜像下载 lama_fp32.onnx 并做 SHA-256 校验" if _is_zh() else "Download lama_fp32.onnx with mirror failover & SHA-256 verification"
				ThemeManager.style_ctx_btn(dl_btn, true, 7, 9, 4)
				dl_btn.pressed.connect(func(): inpaint_download_l2_requested.emit())
				_inpaint_dl_btn = dl_btn
				row.add_child(dl_btn)

				var l1_btn := Button.new()
				l1_btn.text = "临时切换 L1" if _is_zh() else "Use L1 Now"
				l1_btn.tooltip_text = "暂不下载大模型，立即切换至毫秒级 L1 极速几何色彩调和补洞" if _is_zh() else "Temporarily switch to instant L1 geometric harmonic inpaint"
				l1_btn.focus_mode = Control.FOCUS_NONE
				l1_btn.add_theme_font_size_override("font_size", 11)
				ThemeManager.style_ctx_btn(l1_btn, false, 7, 8, 4)
				l1_btn.pressed.connect(func():
					inpaint_level = 1
					inpaint_level_changed.emit(1)
					rebuild_for_tool(_last_tool, _last_has_csg, _last_ai_status)
				)
				row.add_child(l1_btn)

				var dir_btn := Button.new()
				dir_btn.text = "模型目录" if _is_zh() else "Models Dir"
				dir_btn.tooltip_text = "打开离线模型文件夹（可手动放入 lama/lama_fp32.onnx）" if _is_zh() else "Open offline models directory to drop lama/lama_fp32.onnx"
				dir_btn.focus_mode = Control.FOCUS_NONE
				dir_btn.add_theme_font_size_override("font_size", 11)
				ThemeManager.style_ctx_btn(dir_btn, false, 7, 8, 4)
				dir_btn.pressed.connect(func(): inpaint_open_models_dir_requested.emit())
				row.add_child(dir_btn)
			elif inpaint_level == 2 and inpaint_l2_installed:
				var ok_lbl := Label.new()
				ok_lbl.text = "LaMa ONNX 就绪" if _is_zh() else "LaMa ONNX Ready"
				ok_lbl.add_theme_font_size_override("font_size", 11)
				ok_lbl.add_theme_color_override("font_color", Color("#6ee7b7"))
				row.add_child(ok_lbl)

			if inpaint_has_last_hole:
				var reuse := Button.new(); reuse.text = "沿用上次空洞" if _is_zh() else "Reuse Last Hole"; reuse.focus_mode = Control.FOCUS_NONE; reuse.add_theme_font_size_override("font_size", 11)
				ThemeManager.style_ctx_btn(reuse, false, 7, 9, 4)
				reuse.pressed.connect(func(): inpaint_run_requested.emit())
				row.add_child(reuse)

		# 8b. One-Click Aerial Sky Cleanup (M09b): Live Stats | Backdrop Switcher | Preview Mode | Actions
		"sky_clean":
			if not sky_clean_ready:
				var tip_s := Label.new()
				tip_s.text = ("正在执行多视角天空剥离与冲天尖刺分析…" if sky_clean_busy else "自动识别航拍多层天空、云团、楼顶白帽与中远景冲天尖刺（零破坏实时预览）") if _is_zh() else ("Analyzing multi-view sky, clouds & vertical spikes…" if sky_clean_busy else "Auto-detect multi-layer sky, clouds, roof halos & spikes")
				tip_s.add_theme_font_size_override("font_size", 12)
				tip_s.add_theme_color_override("font_color", Color("#cbd5e1"))
				row.add_child(tip_s)
				var run_b := Button.new()
				run_b.text = "开始分析" if _is_zh() else "Analyze Sky"
				run_b.disabled = sky_clean_busy
				run_b.focus_mode = Control.FOCUS_NONE
				run_b.add_theme_font_size_override("font_size", 12)
				ThemeManager.style_primary_pill(run_b, false)
				run_b.pressed.connect(func(): sky_clean_analyze_requested.emit())
				row.add_child(run_b)
				var c_b := Button.new()
				c_b.text = "取消" if _is_zh() else "Cancel"
				c_b.focus_mode = Control.FOCUS_NONE
				c_b.add_theme_font_size_override("font_size", 12)
				ThemeManager.style_ctx_btn(c_b, false, 7, 10, 5)
				c_b.pressed.connect(func(): sky_clean_cancel_requested.emit())
				row.add_child(c_b)
			else:
				_sky_stats_lbl = Label.new()
				_sky_stats_lbl.add_theme_font_size_override("font_size", 12)
				_sky_stats_lbl.add_theme_color_override("font_color", Color("#7dd3fc") if sky_clean_is_aerial else Color("#fde68a"))
				row.add_child(_sky_stats_lbl)
				update_sky_clean_stats({
					"matched_total": sky_clean_matched_total,
					"matched_sky": sky_clean_matched_sky,
					"matched_spike": sky_clean_matched_spike,
					"matched_halo": sky_clean_matched_halo,
					"matched_horizon": sky_clean_matched_horizon,
					"ratio_pct": sky_clean_ratio_pct,
				})

				var sep_bg := VSeparator.new(); sep_bg.custom_minimum_size = Vector2(4, 22); row.add_child(sep_bg)
				var bg_lbl := Label.new()
				bg_lbl.text = "检视底色" if _is_zh() else "Backdrop"
				bg_lbl.add_theme_font_size_override("font_size", 11)
				bg_lbl.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
				row.add_child(bg_lbl)

				var bg_defs := [
					["default",    "原背景", "Orig",   "恢复编辑器默认背景"],
					["night_blue", "深夜蓝", "Night",  "高反差深夜蓝底色：楼顶白帽与浅灰云残留一目了然"],
					["sunset",     "日落橙", "Sunset", "暖橙红渐变底色：冷蓝色天空与浅灰雾球原形毕露"],
					["black",      "纯黑",   "Black",  "纯黑底色：排查极低透明度薄雾丝"],
					["checker",    "棋盘格", "Check",  "透明感棋盘格底色：检验抠天边缘干净度"],
				]
				for bd in bg_defs:
					var bkey: String = bd[0]
					var bb := Button.new()
					bb.text = bd[1] if _is_zh() else bd[2]
					bb.tooltip_text = bd[3]
					bb.focus_mode = Control.FOCUS_NONE
					bb.add_theme_font_size_override("font_size", 11)
					ThemeManager.style_ctx_btn(bb, sky_clean_backdrop == bkey, 7, 8, 4)
					bb.pressed.connect(func():
						sync_sky_backdrop_buttons(bkey)
						sky_clean_backdrop_changed.emit(bkey)
					)
					_sky_backdrop_btns[bkey] = bb
					row.add_child(bb)

				var sep_act := VSeparator.new(); sep_act.custom_minimum_size = Vector2(4, 22); row.add_child(sep_act)

				var mode_b := Button.new()
				mode_b.text = ("隐藏预览" if sky_clean_hide_preview else "高亮预览") if _is_zh() else ("Hide Prev" if sky_clean_hide_preview else "Tint Prev")
				mode_b.tooltip_text = "切换预览方式：隐藏命中天空点（看净空效果） / 橙色高亮命中点（核对边界）" if _is_zh() else "Toggle preview: hide matched sky vs highlight matched sky"
				mode_b.focus_mode = Control.FOCUS_NONE
				mode_b.add_theme_font_size_override("font_size", 11)
				ThemeManager.style_ctx_btn(mode_b, not sky_clean_hide_preview, 7, 8, 4)
				mode_b.pressed.connect(func():
					sky_clean_hide_preview = not sky_clean_hide_preview
					sky_clean_params_changed.emit(sky_clean_sky_str, sky_clean_spike_on, sky_clean_spike_str, sky_clean_halo_str, sky_clean_horizon_str, sky_clean_hide_preview)
					rebuild_for_tool(_last_tool, _last_has_csg, _last_ai_status)
				)
				row.add_child(mode_b)

				var re_b := Button.new()
				re_b.text = "重分析" if _is_zh() else "Re-Analyze"
				re_b.tooltip_text = "重新运行多视角天空剥离与 3D 尖刺分析" if _is_zh() else "Re-run multi-view sky & spike analysis"
				re_b.focus_mode = Control.FOCUS_NONE
				re_b.add_theme_font_size_override("font_size", 11)
				ThemeManager.style_ctx_btn(re_b, false, 7, 8, 4)
				re_b.pressed.connect(func(): sky_clean_analyze_requested.emit())
				row.add_child(re_b)

				var sel_b := Button.new()
				sel_b.text = "转为选区" if _is_zh() else "To Select"
				sel_b.tooltip_text = "将识别到的天空点转为普通选区，方便用画笔/套索/语义进一步手动微调" if _is_zh() else "Convert matched sky into selection for manual brush/lasso refinement"
				sel_b.focus_mode = Control.FOCUS_NONE
				sel_b.add_theme_font_size_override("font_size", 11)
				ThemeManager.style_ctx_btn(sel_b, false, 7, 9, 4)
				sel_b.pressed.connect(func(): sky_clean_apply_requested.emit(true))
				row.add_child(sel_b)

				var app_b := Button.new()
				app_b.text = "应用清理" if _is_zh() else "Apply Clean"
				app_b.tooltip_text = "将所有命中天空、云团与尖刺点提交为 1 步原子软删除（Ctrl+Z 可一步还原）" if _is_zh() else "Soft-delete matched sky & spikes in 1 atomic Undo step"
				app_b.focus_mode = Control.FOCUS_NONE
				app_b.add_theme_font_size_override("font_size", 12)
				ThemeManager.style_primary_pill(app_b, false)
				app_b.pressed.connect(func(): sky_clean_apply_requested.emit(false))
				row.add_child(app_b)

				var can_b := Button.new()
				can_b.text = "取消" if _is_zh() else "Cancel"
				can_b.focus_mode = Control.FOCUS_NONE
				can_b.add_theme_font_size_override("font_size", 11)
				ThemeManager.style_ctx_btn(can_b, false, 7, 9, 4)
				can_b.pressed.connect(func(): sky_clean_cancel_requested.emit())
				row.add_child(can_b)

		# 9. Vertical Align (U) & Ground Align (L) — 1:1 V1.9 alignment-controller.js:211-344 + Backspace point-undo upgrade
		"vertical_align", "plane_align":
			var is_vert := (tool_name == "vertical_align")
			var tip := Label.new()
			if align_completed:
				if is_vert:
					tip.text = _t("editor.contextBar.verticalDone", "已完成垂线摆正 (+Y 朝上)") + (" · 已翻转 180°" if (align_is_flipped and _is_zh()) else (" · Flipped 180°" if align_is_flipped else ""))
				else:
					tip.text = _t("editor.contextBar.groundDone", "已完成平面摆正 (Y=0 · +Y 朝上)") + (" · 已翻转 180°" if (align_is_flipped and _is_zh()) else (" · Flipped 180°" if align_is_flipped else ""))
			elif is_vert:
				tip.text = _t("editor.contextBar.verticalStep0", "已选 0/2 点：请先点击竖直边下端（点完第 2 点自动平滑摆正）") if align_point_count == 0 else _t("editor.contextBar.verticalStep1", "已选 1/2 点：请再点击竖直边上端（点击后立即平滑摆正）")
			else:
				if align_point_count == 0:
					tip.text = _t("editor.contextBar.groundStep0", "已选 0/3 点：在要放平的面上点击第 1 点（点完第 3 点自动平滑摆平）")
				elif align_point_count == 1:
					tip.text = _t("editor.contextBar.groundStep1", "已选 1/3 点：在同一平面点击第 2 点")
				else:
					tip.text = _t("editor.contextBar.groundStep2", "已选 2/3 点：点击不共线的第 3 点立即平滑摆平")
			tip.add_theme_font_size_override("font_size", 12)
			tip.add_theme_color_override("font_color", Color("#cbd5e1"))
			row.add_child(tip)
			if align_completed:
				var flip_b := Button.new()
				flip_b.text = _t("editor.contextBar.flipVertical", "上下翻转")
				flip_b.focus_mode = Control.FOCUS_NONE
				ThemeManager.style_ctx_btn(flip_b, align_is_flipped, 7, 10, 5)
				flip_b.pressed.connect(func(): align_flip_requested.emit())
				var undo_b := Button.new()
				undo_b.text = _t("editor.contextBar.undoShort", "撤销")
				undo_b.focus_mode = Control.FOCUS_NONE
				ThemeManager.style_ctx_btn(undo_b, false, 7, 10, 5)
				undo_b.pressed.connect(func(): align_undo_requested.emit())
				var repick_done := Button.new()
				repick_done.text = _t("editor.contextBar.repick", "重新点选")
				repick_done.focus_mode = Control.FOCUS_NONE
				ThemeManager.style_primary_pill(repick_done, false)
				repick_done.pressed.connect(func(): align_reset_requested.emit())
				row.add_child(flip_b); row.add_child(undo_b); row.add_child(repick_done)
			else:
				if align_point_count > 0:
					var undo_pt := Button.new()
					undo_pt.text = _t("editor.contextBar.undoLastPt", "撤销上一点")
					undo_pt.focus_mode = Control.FOCUS_NONE
					ThemeManager.style_ctx_btn(undo_pt, false, 7, 10, 5)
					undo_pt.pressed.connect(func(): align_undo_point_requested.emit())
					row.add_child(undo_pt)
				var rst_b := Button.new()
				rst_b.text = _t("editor.contextBar.repick", "重新点选")
				rst_b.focus_mode = Control.FOCUS_NONE
				rst_b.disabled = (align_point_count == 0)
				ThemeManager.style_ctx_btn(rst_b, false, 7, 10, 5)
				rst_b.pressed.connect(func(): align_reset_requested.emit())
				row.add_child(rst_b)

		# 10. Scale Calibration (Shift+T) — 1:1 V1.9 alignment-controller.js:346-386!
		"scale_cal":
			var is_cal := scale_calibrated or absf(scale_factor - 1.0) > 1e-6
			var info := Label.new()
			var sc_prefix := ("已校准 1u=%.4fm (%s)" % [scale_factor, scale_unit]) if is_cal else ("默认 1:1 (%s)" % scale_unit)
			var step_str := "请点击已知长度第 1 点" if scale_pick_count == 0 else ("已选 1/2 点 · 请点击已知长度第 2 点" if scale_pick_count == 1 else "已选 2/2 点 · 请在卡片中输入实际长度")
			info.text = ("%s · %s" % [sc_prefix, step_str]) if _is_zh() else ("Scale %.4fx (%s) · Click 2 known points" % [scale_factor, scale_unit])
			info.add_theme_font_size_override("font_size", 12)
			info.add_theme_color_override("font_color", Color("#cbd5e1"))
			row.add_child(info)
			var rep := Button.new(); rep.text = "重新选点" if _is_zh() else "Repick"; rep.focus_mode = Control.FOCUS_NONE; ThemeManager.style_ctx_btn(rep, false, 7, 10, 5)
			rep.pressed.connect(func(): scale_repick_requested.emit())
			var rst := Button.new(); rst.text = "重置 1:1" if _is_zh() else "Reset 1:1"; rst.focus_mode = Control.FOCUS_NONE; rst.disabled = not is_cal; ThemeManager.style_ctx_btn(rst, false, 7, 10, 5)
			rst.pressed.connect(func(): scale_reset_requested.emit())
			var go_m := Button.new(); go_m.text = "前往测量笔 (T)" if _is_zh() else "Smart Measure (T)"; go_m.focus_mode = Control.FOCUS_NONE; ThemeManager.style_ctx_btn(go_m, false, 7, 10, 5)
			go_m.pressed.connect(func(): goto_measure_requested.emit())
			row.add_child(rep); row.add_child(rst); row.add_child(go_m)

		# 11. Smart Measure (T) — 1:1 V1.9 alignment-controller.js:388-453!
		"measure":
			var info := Label.new()
			if measure_picking_base_pts:
				info.text = ("3 点重定底面：已选 %d/3 个参考点（点击场景底面实体）" % measure_base_pick_count) if _is_zh() else ("3-Pt Base Pick: %d/3 points picked" % measure_base_pick_count)
			elif measure_closed:
				var m_lbl := "堆体模式" if measure_sub_mode == "volume" else "面积模式"
				info.text = ("%s (%d 点) · 可拖拽顶点/底面/最高点或点击「一键智能贴边」" % [m_lbl, measure_point_count]) if _is_zh() else ("Closed (%d pts) · Drag handles or Smart Snap" % measure_point_count)
			elif measure_point_count >= 3:
				info.text = ("已打 %d 点 · 双击起点或点击「闭合多边形」计算面积/堆体" % measure_point_count) if _is_zh() else ("%d pts · Double-click start or Close Polygon" % measure_point_count)
			elif measure_point_count == 2:
				info.text = "已打 2 点（两点测距）· 继续打点切换折线/多边形" if _is_zh() else "2 pts (Distance) · Click more for polyline/polygon"
			elif measure_point_count == 1:
				info.text = "已打 1 点 · 点击第 2 点输出距离/高差/坡度" if _is_zh() else "1 pt · Click 2nd point for distance/slope"
			else:
				info.text = "点击实体表面打点（2 点测距 · 3 点+折线 · 闭合测面积/堆体）" if _is_zh() else "Click surface points (2pt dist · 3+pt polyline · close for area/pile)"
			info.add_theme_font_size_override("font_size", 12)
			info.add_theme_color_override("font_color", Color("#cbd5e1"))
			row.add_child(info)
			if not measure_closed and not measure_picking_base_pts and measure_point_count >= 3:
				var cls := Button.new(); cls.text = "闭合多边形" if _is_zh() else "Close Polygon"; cls.focus_mode = Control.FOCUS_NONE; ThemeManager.style_primary_pill(cls, false)
				cls.pressed.connect(func(): measure_close_polygon_requested.emit())
				row.add_child(cls)
			if not measure_closed and not measure_picking_base_pts and measure_point_count > 0:
				var upt := Button.new(); upt.text = "撤销上一点" if _is_zh() else "Undo Point"; upt.focus_mode = Control.FOCUS_NONE; ThemeManager.style_ctx_btn(upt, false, 7, 10, 5)
				upt.pressed.connect(func(): measure_undo_point_requested.emit())
				row.add_child(upt)
			if measure_picking_base_pts:
				var cbp := Button.new(); cbp.text = "取消底面选点" if _is_zh() else "Cancel Base Pick"; cbp.focus_mode = Control.FOCUS_NONE; ThemeManager.style_ctx_btn(cbp, false, 7, 10, 5)
				cbp.pressed.connect(func(): measure_cancel_base_pick_requested.emit())
				row.add_child(cbp)
			var clr := Button.new(); clr.text = "重新测量" if _is_zh() else "Remeasure"; clr.focus_mode = Control.FOCUS_NONE; ThemeManager.style_ctx_btn(clr, false, 7, 10, 5)
			clr.pressed.connect(func(): measure_clear_requested.emit())
			var cal := Button.new()
			cal.text = (("比例尺 ×%.2f" % scale_factor) if (scale_calibrated or absf(scale_factor - 1.0) > 1e-6) else "比例尺校准") if _is_zh() else "Scale Calib"
			cal.focus_mode = Control.FOCUS_NONE; ThemeManager.style_ctx_btn(cal, false, 7, 10, 5)
			cal.pressed.connect(func(): goto_scale_calib_requested.emit())
			row.add_child(clr); row.add_child(cal)

func _populate_sky_sliders_row(row: HBoxContainer) -> void:
	var emit_now := func():
		sky_clean_params_changed.emit(
			sky_clean_sky_str, sky_clean_spike_on, sky_clean_spike_str,
			sky_clean_halo_str, sky_clean_horizon_str, sky_clean_hide_preview
		)

	# Slider 1: Multi-Layer Sky & Clouds
	var l1 := Label.new(); l1.text = "天空/云层" if _is_zh() else "Sky/Clouds"
	l1.add_theme_font_size_override("font_size", 12); l1.add_theme_color_override("font_color", Color("#cbd5e1"))
	var s1 := ClickableSlider.new(); s1.custom_minimum_size = Vector2(124, 24)
	s1.tooltip_text = "多视角剥离天空与高空独立云团的灵敏度（向右拉清理更彻底）" if _is_zh() else "Multi-view sky & cloud stripping strength"
	s1.setup(sky_clean_sky_str, 0.0, 1.0, 0.01, 0.55, 0, "%", 100.0, 0.0, 34.0)
	s1.value_changed.connect(func(v): sky_clean_sky_str = v; emit_now.call())
	row.add_child(l1); row.add_child(s1)

	# Switch + Slider 2: Mid/Far Vertical Spikes & Giant Pale Fog Blobs (Default Aggressive ON!)
	var cb_spk := CheckBox.new()
	cb_spk.text = "尖刺/雾球" if _is_zh() else "Spikes/Fog"
	cb_spk.button_pressed = sky_clean_spike_on
	cb_spk.focus_mode = Control.FOCUS_NONE
	cb_spk.add_theme_font_size_override("font_size", 12)
	cb_spk.tooltip_text = "默认开启（偏激进）：专杀中远景竖直冲天尖刺与巨型浅灰白雾球，利用世界垂直方差 σ_y 精准放行平坦地面" if _is_zh() else "Aggressive default: remove mid/far vertical spikes & pale fog blobs while preserving flat ground"
	var s2 := ClickableSlider.new(); s2.custom_minimum_size = Vector2(118, 24)
	s2.tooltip_text = "冲天尖刺与巨型雾球清理强度（默认 72% 偏激进）" if _is_zh() else "Vertical spike & fog blob strength (default 72% aggressive)"
	s2.setup(sky_clean_spike_str, 0.0, 1.0, 0.01, 0.72, 0, "%", 100.0, 0.0, 34.0)
	s2.modulate.a = 1.0 if sky_clean_spike_on else 0.42
	cb_spk.toggled.connect(func(on):
		sky_clean_spike_on = on
		s2.modulate.a = 1.0 if on else 0.42
		emit_now.call()
	)
	s2.value_changed.connect(func(v):
		sky_clean_spike_str = v
		if not sky_clean_spike_on and v > 0.01:
			sky_clean_spike_on = true
			cb_spk.set_pressed_no_signal(true)
			s2.modulate.a = 1.0
		emit_now.call()
	)
	row.add_child(cb_spk); row.add_child(s2)

	# Slider 3: Building Rooftop White Halo Cap
	var l3 := Label.new(); l3.text = "楼顶白帽" if _is_zh() else "Roof Halo"
	l3.add_theme_font_size_override("font_size", 12); l3.add_theme_color_override("font_color", Color("#cbd5e1"))
	var s3 := ClickableSlider.new(); s3.custom_minimum_size = Vector2(116, 24)
	s3.tooltip_text = "收紧中远景楼顶边缘半透明白色盖帽，保护实心屋檐" if _is_zh() else "Tighten white translucent halos along building rooflines"
	s3.setup(sky_clean_halo_str, 0.0, 1.0, 0.01, 0.45, 0, "%", 100.0, 0.0, 34.0)
	s3.value_changed.connect(func(v): sky_clean_halo_str = v; emit_now.call())
	row.add_child(l3); row.add_child(s3)

	# Slider 4: Far Horizon White Skirt (Default Conservative!)
	var l4 := Label.new(); l4.text = "地平线白边" if _is_zh() else "Horizon"
	l4.add_theme_font_size_override("font_size", 12); l4.add_theme_color_override("font_color", Color("#cbd5e1"))
	var s4 := ClickableSlider.new(); s4.custom_minimum_size = Vector2(116, 24)
	s4.tooltip_text = "收紧远景地平线天海粘连巨型白片（默认 25% 保守，保护远山轮廓）" if _is_zh() else "Tighten far horizon white sky-ground skirt (default 25% conservative)"
	s4.setup(sky_clean_horizon_str, 0.0, 1.0, 0.01, 0.25, 0, "%", 100.0, 0.0, 34.0)
	s4.value_changed.connect(func(v): sky_clean_horizon_str = v; emit_now.call())
	row.add_child(l4); row.add_child(s4)

func _populate_semantic_refine_row(row: HBoxContainer) -> void:
	_add_bar_title(row, _t("editor.semanticRefine.title", "选区微调"))

	var emit_refine := func(immediate: bool):
		var eff_tol := semantic_refine_mono_tol if semantic_refine_mono else semantic_refine_tol
		semantic_refine_changed.emit(
			semantic_refine_mono, eff_tol, semantic_refine_color_tol,
			semantic_refine_reach, semantic_refine_fill_interior,
			semantic_refine_connected_only, immediate
		)

	# Segmented Mode Toggle: [常规微调] | [单色物体]
	var b_std := Button.new()
	b_std.text = _t("editor.semanticRefine.modeStd", "常规微调")
	b_std.tooltip_text = "按容差扩展或收紧当前语义选区边界，修正多色物体边缘溢色或漏选" if _is_zh() else "Expand or tighten semantic selection boundary using multi-color OKLab tolerance"
	b_std.focus_mode = Control.FOCUS_NONE
	b_std.add_theme_font_size_override("font_size", 12)
	ThemeManager.style_ctx_btn(b_std, not semantic_refine_mono, 7, 10, 5)
	b_std.pressed.connect(func():
		if semantic_refine_mono:
			semantic_refine_mono = false
			rebuild_for_tool(_last_tool, _last_has_csg, _last_ai_status)
			emit_refine.call(true)
	)

	var b_mono := Button.new()
	b_mono.text = _t("editor.semanticRefine.modeMono", "单色物体")
	b_mono.tooltip_text = "单色物体模式：自动提取选区主色，在邻域仅选中主色及相近色高斯点；若构成闭合外表面，自动连同内部高斯点一并选中" if _is_zh() else "Monochrome Object Mode: extract dominant color from selection, grow matching surface in neighborhood, and include all Gaussians enclosed inside closed shells"
	b_mono.focus_mode = Control.FOCUS_NONE
	b_mono.add_theme_font_size_override("font_size", 12)
	ThemeManager.style_ctx_btn(b_mono, semantic_refine_mono, 7, 10, 5)
	b_mono.pressed.connect(func():
		if not semantic_refine_mono:
			semantic_refine_mono = true
			rebuild_for_tool(_last_tool, _last_has_csg, _last_ai_status)
			emit_refine.call(true)
	)
	row.add_child(b_std)
	row.add_child(b_mono)

	var sep1 := VSeparator.new(); sep1.custom_minimum_size = Vector2(4, 22); row.add_child(sep1)

	if semantic_refine_mono:
		# Dominant Color Swatch Pill (auto-extracted from base semantic selection via OKLab density peak)
		var sw := PanelContainer.new()
		sw.custom_minimum_size = Vector2(20, 20)
		sw.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		sw.add_theme_stylebox_override("panel", ThemeManager.make_box(semantic_refine_dom_color, Color(1, 1, 1, 0.42), 1, 5, 0, 0))
		var hx := "#" + semantic_refine_dom_color.to_html(false).to_upper()
		sw.tooltip_text = (("自动提取主色 %s (R:%d G:%d B:%d)\n基于当前选区 OKLab 密度峰自动锁定主体颜色" if _is_zh() else "Auto Dominant Color %s (R:%d G:%d B:%d)") % [hx, int(semantic_refine_dom_color.r * 255), int(semantic_refine_dom_color.g * 255), int(semantic_refine_dom_color.b * 255)])
		_sem_ref_swatch = sw
		row.add_child(sw)

		# Monochrome OKLab Color Tolerance Slider
		var l_ct := Label.new(); l_ct.text = _t("editor.semanticRefine.colorTol", "色彩容差")
		l_ct.add_theme_font_size_override("font_size", 12); l_ct.add_theme_color_override("font_color", Color("#cbd5e1"))
		var s_ct := ClickableSlider.new(); s_ct.custom_minimum_size = Vector2(126, 24)
		s_ct.tooltip_text = "OKLab 感知色差容差（抗阴影/高光明暗变化，严控色相偏移）" if _is_zh() else "Perceptual OKLab color tolerance (lighting-tolerant, hue-strict)"
		s_ct.setup(semantic_refine_mono_tol, 0.04, 0.45, 0.01, 0.16, 0, "%", 100.0, 0.0, 36.0)
		s_ct.value_changed.connect(func(v): semantic_refine_mono_tol = v; emit_refine.call(false))
		row.add_child(l_ct); row.add_child(s_ct)

		# Spatial Neighborhood Reach Slider
		var l_sr := Label.new(); l_sr.text = _t("editor.semanticRefine.searchReach", "搜索范围")
		l_sr.add_theme_font_size_override("font_size", 12); l_sr.add_theme_color_override("font_color", Color("#cbd5e1"))
		var s_sr := ClickableSlider.new(); s_sr.custom_minimum_size = Vector2(118, 24)
		s_sr.tooltip_text = "在原有语义选区附近进行三维连通生长的最大空间范围（相对目标半径倍率）" if _is_zh() else "Neighborhood spatial search reach relative to object radius"
		s_sr.setup(semantic_refine_reach, 0.05, 1.50, 0.05, 0.35, 0, "%", 100.0, 0.0, 38.0)
		s_sr.value_changed.connect(func(v): semantic_refine_reach = v; emit_refine.call(false))
		row.add_child(l_sr); row.add_child(s_sr)

		# Closed-Shell Interior Inclusion Toggle
		var cb_fill := CheckBox.new()
		cb_fill.text = _t("editor.semanticRefine.fillInterior", "闭合内部填充")
		cb_fill.button_pressed = semantic_refine_fill_interior
		cb_fill.focus_mode = Control.FOCUS_NONE
		cb_fill.add_theme_font_size_override("font_size", 12)
		cb_fill.tooltip_text = "当主色及相似色高斯点构成空间闭合外表面时，自动将内部所有高斯点（无论内部颜色）一并选中" if _is_zh() else "When dominant-color surface forms a closed 3D shell, include all interior Gaussians regardless of color"
		cb_fill.toggled.connect(func(on):
			semantic_refine_fill_interior = on
			emit_refine.call(true)
		)
		row.add_child(cb_fill)
	else:
		# Standard Mode: Edge Tolerance (Contract < 0 | Expand > 0)
		var l_t := Label.new(); l_t.text = _t("editor.semanticRefine.edgeTol", "边缘容差")
		l_t.add_theme_font_size_override("font_size", 12); l_t.add_theme_color_override("font_color", Color("#cbd5e1"))
		var s_t := ClickableSlider.new(); s_t.custom_minimum_size = Vector2(132, 24)
		s_t.tooltip_text = "负值收紧边缘剔除溢色毛边，正值向邻域扩展补全漏选边缘（双击归零）" if _is_zh() else "Negative contracts & trims boundary bleed; positive expands into matching neighbors"
		s_t.setup(semantic_refine_tol, -1.0, 1.0, 0.02, 0.0, 0, "%", 100.0, 0.0, 42.0)
		s_t.value_changed.connect(func(v): semantic_refine_tol = v; emit_refine.call(false))
		row.add_child(l_t); row.add_child(s_t)

		# Multi-color OKLab Tolerance
		var l_c := Label.new(); l_c.text = _t("editor.semanticRefine.colorTol", "色彩容差")
		l_c.add_theme_font_size_override("font_size", 12); l_c.add_theme_color_override("font_color", Color("#cbd5e1"))
		var s_c := ClickableSlider.new(); s_c.custom_minimum_size = Vector2(114, 24)
		s_c.tooltip_text = "扩展/收缩时与当前语义主体多色调色板的 OKLab 颜色匹配容差" if _is_zh() else "OKLab color similarity tolerance against the semantic object palette"
		s_c.setup(semantic_refine_color_tol, 0.05, 0.55, 0.01, 0.24, 0, "%", 100.0, 0.0, 36.0)
		s_c.value_changed.connect(func(v): semantic_refine_color_tol = v; emit_refine.call(false))
		row.add_child(l_c); row.add_child(s_c)

		# Spatial Reach
		var l_r := Label.new(); l_r.text = _t("editor.semanticRefine.reach", "邻域范围")
		l_r.add_theme_font_size_override("font_size", 12); l_r.add_theme_color_override("font_color", Color("#cbd5e1"))
		var s_r := ClickableSlider.new(); s_r.custom_minimum_size = Vector2(108, 24)
		s_r.tooltip_text = "正向扩展时最大空间生长范围（相对当前选中物体半径）" if _is_zh() else "Max spatial reach when expanding selection"
		s_r.setup(semantic_refine_reach, 0.05, 1.50, 0.05, 0.35, 0, "%", 100.0, 0.0, 38.0)
		s_r.value_changed.connect(func(v): semantic_refine_reach = v; emit_refine.call(false))
		row.add_child(l_r); row.add_child(s_r)

		# Connected-component cleanup checkbox
		var cb_conn := CheckBox.new()
		cb_conn.text = _t("editor.semanticRefine.connectedOnly", "连通净化")
		cb_conn.button_pressed = semantic_refine_connected_only
		cb_conn.focus_mode = Control.FOCUS_NONE
		cb_conn.add_theme_font_size_override("font_size", 12)
		cb_conn.tooltip_text = "自动剔除与主体不连通的孤立零散飞点" if _is_zh() else "Strip disconnected stray fragments outside main semantic body"
		cb_conn.toggled.connect(func(on):
			semantic_refine_connected_only = on
			emit_refine.call(true)
		)
		row.add_child(cb_conn)

	var sep2 := VSeparator.new(); sep2.custom_minimum_size = Vector2(4, 22); row.add_child(sep2)

	# Live Count Badge
	var st_lbl := Label.new()
	if semantic_refine_mono and semantic_refine_interior_count > 0:
		st_lbl.text = ("%s 点 (内+%s)" if _is_zh() else "%s pts (+%s in)") % [_fmt_sky_count(semantic_refine_count), _fmt_sky_count(semantic_refine_interior_count)]
	else:
		st_lbl.text = ("%s 点" if _is_zh() else "%s pts") % _fmt_sky_count(semantic_refine_count)
	st_lbl.add_theme_font_size_override("font_size", 11)
	st_lbl.add_theme_color_override("font_color", Color("#fde68a"))
	_sem_ref_stats_lbl = st_lbl
	row.add_child(st_lbl)

	# Reset & Close buttons
	var rst_b := Button.new()
	rst_b.text = _t("editor.semanticRefine.reset", "重置")
	rst_b.tooltip_text = "恢复到本次语义分割刚完成时的原始选区" if _is_zh() else "Restore original selection right after semantic segmentation"
	rst_b.focus_mode = Control.FOCUS_NONE
	rst_b.add_theme_font_size_override("font_size", 11)
	ThemeManager.style_ctx_btn(rst_b, false, 7, 9, 4)
	rst_b.pressed.connect(func(): semantic_refine_reset_requested.emit())
	row.add_child(rst_b)

	var cls_b := Button.new()
	cls_b.text = "×"
	cls_b.tooltip_text = "收起选区微调栏（保留当前选区）" if _is_zh() else "Close refinement bar (keep current selection)"
	cls_b.focus_mode = Control.FOCUS_NONE
	cls_b.custom_minimum_size = Vector2(26, 26)
	cls_b.add_theme_font_size_override("font_size", 13)
	ThemeManager.style_ghost_btn(cls_b, 6, 4, 2)
	cls_b.pressed.connect(func(): semantic_refine_closed.emit())
	row.add_child(cls_b)

func _add_basic_inline_checkboxes(row: HBoxContainer) -> void:
	var c1 := CheckBox.new()
	c1.text = _t("editor.contextBar.onlyVisible", "只选可见点")
	c1.button_pressed = visible_only
	c1.focus_mode = Control.FOCUS_NONE
	c1.add_theme_font_size_override("font_size", 13)
	c1.tooltip_text = "基于深度缓冲仅选中当前视角正面可见的高斯点，跳过遮挡背面" if _is_zh() else "Select only front-visible Gaussians (skip occluded)"
	c1.toggled.connect(func(on): visible_only = on; visible_only_changed.emit(on))

	var c2 := CheckBox.new()
	c2.text = _t("editor.contextBar.wholeGaussian", "整个高斯点")
	c2.button_pressed = footprint_enabled
	c2.focus_mode = Control.FOCUS_NONE
	c2.add_theme_font_size_override("font_size", 13)
	c2.tooltip_text = "按椭球投影覆盖范围选区（只要可见面积接触选区即命中，清理飞边更彻底）" if _is_zh() else "Hit if projected Gaussian footprint touches selection"
	c2.toggled.connect(func(on): footprint_enabled = on; footprint_toggled.emit(on))

	row.add_child(c1)
	row.add_child(c2)

func _make_ctx_num(lbl: String, init_v: float, mn: float, mx: float, st: float, def_v: float, dec: int, field_w: float) -> DragFloatField:
	var f := DragFloatField.new()
	f.setup(lbl, init_v, mn, mx, st, def_v, dec)
	f.custom_minimum_size = Vector2(field_w + lbl.length() * 13.0 + 22.0, 32)
	return f

func _make_bar_card() -> PanelContainer:
	var p := PanelContainer.new()
	p.mouse_filter = Control.MOUSE_FILTER_STOP
	p.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	p.custom_minimum_size = Vector2(0, 50)
	# Zero inner border when glass shader renders uniform crisp 1px edge + soft compact shadow!
	p.add_theme_stylebox_override("panel", ThemeManager.make_box(Color(0.098, 0.110, 0.133, 0.88), Color.TRANSPARENT, 0, 14, 18, 9, 8))
	ThemeManager.apply_glass(p, "panel")
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	p.add_child(row)
	return p

func _add_bar_title(row: HBoxContainer, title: String) -> void:
	var l := Label.new()
	l.text = title
	l.add_theme_font_size_override("font_size", 13)
	l.add_theme_color_override("font_color", Color("#fdba74"))
	row.add_child(l)
	var sep := VSeparator.new()
	sep.custom_minimum_size = Vector2(4, 22)
	row.add_child(sep)

func _add_bool_group(row: HBoxContainer) -> void:
	var labels := [
		_t("editor.boolOps.replace", "替换"),
		_t("editor.boolOps.add", "加选"),
		_t("editor.boolOps.subtract", "减选"),
		_t("editor.boolOps.intersect", "交集"),
	]
	var tips := [
		"替换当前选区（默认）" if _is_zh() else "Replace selection (default)",
		"追加到当前选区（按住 Ctrl 临时加选）" if _is_zh() else "Add to selection (hold Ctrl)",
		"从当前选区减去（按住 Alt 临时减选）" if _is_zh() else "Subtract from selection (hold Alt)",
		"仅保留与当前选区的交集（Ctrl+Alt）" if _is_zh() else "Intersect with selection (Ctrl+Alt)",
	]
	for i in 4:
		var b := Button.new()
		b.text = labels[i]
		b.tooltip_text = tips[i]
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(54, 32)
		b.add_theme_font_size_override("font_size", 13)
		ThemeManager.style_ctx_btn(b, false, 8, 12, 6)
		var op_i: int = i
		b.pressed.connect(func():
			permanent_bool_op = op_i
			_update_bool_highlights()
			bool_op_changed.emit(op_i)
		)
		row.add_child(b)
		_bool_btns.append(b)

func _add_immediate_bool_group(row: HBoxContainer, cb: Callable) -> void:
	var labels := [
		_t("editor.boolOps.replace", "替换"),
		_t("editor.boolOps.add", "加选"),
		_t("editor.boolOps.subtract", "减选"),
		_t("editor.boolOps.intersect", "交集"),
	]
	var tips := [
		"立即按当前条件替换选区" if _is_zh() else "Immediately replace selection",
		"立即将命中点追加至当前选区" if _is_zh() else "Immediately add matches to selection",
		"立即从当前选区减去命中点" if _is_zh() else "Immediately subtract matches from selection",
		"立即仅保留与当前选区的交集" if _is_zh() else "Immediately intersect with selection",
	]
	for i in 4:
		var b := Button.new()
		b.text = labels[i]
		b.tooltip_text = tips[i]
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(54, 32)
		b.add_theme_font_size_override("font_size", 13)
		ThemeManager.style_ctx_btn(b, false, 8, 12, 6)
		var op_i: int = i
		b.pressed.connect(func(): cb.call(op_i))
		row.add_child(b)

func _add_adv_trigger(row: HBoxContainer, build_fn: Callable) -> void:
	var b := Button.new()
	b.text = _t("editor.contextBar.advancedUp", "高级选项 ▴")
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(92, 32)
	b.add_theme_font_size_override("font_size", 13)
	ThemeManager.style_ctx_btn(b, false, 8, 12, 6)
	b.pressed.connect(func():
		if _adv_popover != null and is_instance_valid(_adv_popover):
			close_adv_popover()
			return
		if _popup_layer == null: return
		_adv_anchor_btn = b
		ThemeManager.style_ctx_btn(b, true, 7, 10, 5)
		_adv_popover = PanelContainer.new()
		_adv_popover.mouse_filter = Control.MOUSE_FILTER_STOP
		_adv_popover.custom_minimum_size = Vector2(236, 0)
		ThemeManager.style_popup_panel(_adv_popover, 13, 11)
		var vb := VBoxContainer.new(); vb.add_theme_constant_override("separation", 7)
		_adv_popover.add_child(vb)
		build_fn.call(vb)
		_popup_layer.add_child(_adv_popover)
		_adv_popover.reset_size()
		call_deferred("_reposition_adv_popover")
	)
	row.add_child(b)

func _reposition_adv_popover() -> void:
	if _adv_popover == null or not is_instance_valid(_adv_popover) or _adv_anchor_btn == null or not is_instance_valid(_adv_anchor_btn) or _popup_layer == null:
		return
	_adv_popover.reset_size()
	var gp := _adv_anchor_btn.global_position - _popup_layer.global_position
	var px := clampf(gp.x + _adv_anchor_btn.size.x - _adv_popover.size.x, 12.0, maxf(12.0, _popup_layer.size.x - _adv_popover.size.x - 12.0))
	var py := maxf(12.0, gp.y - _adv_popover.size.y - 12.0)
	_adv_popover.position = Vector2(px, py)
	UiMotion.slide_up(_adv_popover, 0.15)

func _update_bool_highlights() -> void:
	var eff := get_effective_bool_op()
	for i in _bool_btns.size():
		if is_instance_valid(_bool_btns[i]):
			var is_on := (i == eff)
			var is_temp := is_on and temp_bool_op >= 0 and temp_bool_op != permanent_bool_op
			_bool_btns[i].set_pressed_no_signal(is_on)
			ThemeManager.style_ctx_btn(_bool_btns[i], is_on, 8, 12, 6)
			if is_temp:
				# Exact V1.9 .mini-btn.temp-override visual highlight (warm orange outer glow)
				var sb := ThemeManager.make_box(Color(0.976, 0.451, 0.086, 0.28), Color("#fb923c"), 2, 8, 12, 6, 10)
				_bool_btns[i].add_theme_stylebox_override("normal", sb)
				_bool_btns[i].add_theme_stylebox_override("pressed", sb)
				_bool_btns[i].add_theme_stylebox_override("hover", sb)
