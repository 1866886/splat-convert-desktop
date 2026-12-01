class_name ColorGradePanel
extends PanelContainer

## 100% V1.9 Visual & Functional Parity + Pro Upgrade Camera Raw / Lightroom Color Panel:
## - Smooth Filled-Area Model-Only RGB + Luminance 5-Zone Interactive Histogram with floating zone badge ("曝光 +0.35 ◀ ▶")
## - Exact V1.9 Photoshop/Lightroom 3-Triangle Input Levels (gamma = 2^((0.5 - rel)*3.6), 0.25..4.0) + Dual-Thumb Output Levels
## - Compare Row with crisp <kbd> badges: 对比原图 [\], 分屏 [Shift+\], 一键重置
## - Subtle borderless section Eye icons + 0.45 muted body dim when section is toggled OFF!
## - Camera-Raw ClickableSliders: center tick, bi-directional #f97316 orange fill, amber modified readout,
##   leading '+' sign, double-click label or track resets, click-to-edit inline numeric input!
## - Pro Upgrade: Collapsible 4-Channel Interactive Tone Curve (RGB / R / G / B) with live histogram backdrop & GPU/CPU LUT parity!
## - Exact V1.9 White Balance (6 presets + Custom + WB Eyedropper with active highlight)
## - Exact V1.9 HSL Mixer: [吸色调节] TAT Eyedropper (live click-drag Hue/Sat/Lum on 3D scene!) + exact rgb2hsl +
##   recessed [吸色范围] card with active orange border highlight + auto-nearest 8-band underline tabs!
## - Collapsible 3D LUT presets (11 slots)

signal grade_changed(grade_dict: Dictionary, committed: bool)
signal wb_eyedropper_requested()
signal point_color_eyedropper_requested()
signal split_compare_toggled(enabled: bool)
signal raw_hold_changed(held: bool)
signal lut_selected(lut_path: String)

const HSL_BAND_DEFS := [
	{"id": "red",     "zh": "红",   "en": "R", "col": Color("#ef4444"), "center": 0.0 / 360.0},
	{"id": "orange",  "zh": "橙",   "en": "O", "col": Color("#f97316"), "center": 30.0 / 360.0},
	{"id": "yellow",  "zh": "黄",   "en": "Y", "col": Color("#eab308"), "center": 60.0 / 360.0},
	{"id": "green",   "zh": "绿",   "en": "G", "col": Color("#22c55e"), "center": 120.0 / 360.0},
	{"id": "aqua",    "zh": "青",   "en": "A", "col": Color("#06b6d4"), "center": 165.0 / 360.0},
	{"id": "blue",    "zh": "蓝",   "en": "B", "col": Color("#3b82f6"), "center": 220.0 / 360.0},
	{"id": "purple",  "zh": "紫",   "en": "P", "col": Color("#8b5cf6"), "center": 275.0 / 360.0},
	{"id": "magenta", "zh": "洋红", "en": "M", "col": Color("#ec4899"), "center": 315.0 / 360.0},
]

const WB_PRESETS := [
	{"id": "asis",        "zh": "原样",   "en": "As Shot",     "temp": 0.0,   "tint": 0.0},
	{"id": "daylight",    "zh": "日光",   "en": "Daylight",    "temp": 0.06,  "tint": 0.02},
	{"id": "cloudy",      "zh": "阴天",   "en": "Cloudy",      "temp": 0.16,  "tint": 0.04},
	{"id": "shade",       "zh": "阴影",   "en": "Shade",       "temp": 0.26,  "tint": 0.05},
	{"id": "tungsten",    "zh": "钨丝灯", "en": "Tungsten",    "temp": -0.26, "tint": -0.02},
	{"id": "fluorescent", "zh": "荧光灯", "en": "Fluorescent", "temp": -0.10, "tint": 0.16},
]

const HIST_ZONES := [
	{"id": "blacks",     "zh": "黑色色阶", "en": "Blacks",     "s": 0.00, "e": 0.16, "key": "blacks",     "min": -1.0, "max": 1.0, "sens": 1.4},
	{"id": "shadows",    "zh": "阴影",     "en": "Shadows",    "s": 0.16, "e": 0.38, "key": "shadows",    "min": -1.0, "max": 1.0, "sens": 1.4},
	{"id": "exposure",   "zh": "曝光",     "en": "Exposure",   "s": 0.38, "e": 0.64, "key": "exposure",   "min": -2.0, "max": 2.0, "sens": 2.2},
	{"id": "highlights", "zh": "高光",     "en": "Highlights", "s": 0.64, "e": 0.84, "key": "highlights", "min": -1.0, "max": 1.0, "sens": 1.4},
	{"id": "whites",     "zh": "白色色阶", "en": "Whites",     "s": 0.84, "e": 1.00, "key": "whites",     "min": -1.0, "max": 1.0, "sens": 1.4},
]

var _i18n: I18nManager
var grade: Dictionary = create_default_grade()
var _hist_data: Dictionary = {}
var _hist_ctrl: Control
var _hist_hover_zone: int = -1
var _hist_drag_zone: int = -1
var _hist_drag_start_x: float = 0.0
var _hist_drag_start_val: float = 0.0
var _hist_last_click_ms: int = 0

var _in_lvl_ctrl: Control
var _in_lvl_drag: int = -1
var _in_lvl_last_ms: int = 0
var _in_blk_lbl: Label
var _in_mid_lbl: Label
var _in_wht_lbl: Label

var _out_lvl_ctrl: Control
var _out_lvl_drag: int = -1
var _out_lvl_last_ms: int = 0
var _out_vals_lbl: Label

var _title_lbl: Label
var _scope_lbl: Label
var _sliders: Dictionary = {} # key -> ClickableSlider
var _eye_btns: Dictionary = {} # eye_key -> Button
var _section_bodies: Dictionary = {} # eye_key -> VBoxContainer
var _curve_widget: ToneCurveWidget
var _active_hsl_band: int = 0
var _tat_channel: int = 1 # 0=Hue, 1=Sat (V1.9 default), 2=Light
var _tat_btns: Array[Button] = []
var _hsl_band_btns: Array[Button] = []
var _hsl_h_slider: ClickableSlider
var _hsl_s_slider: ClickableSlider
var _hsl_l_slider: ClickableSlider
var _pc_card: PanelContainer
var _pc_swatch: PanelContainer
var _pc_vis_chk: CheckBox
var _pc_sliders: Dictionary = {}
var _wb_opt: StudioDropdown
var _wb_pick_btn: Button
var _tat_pick_btn: Button
var _lut_opt: StudioDropdown
var _lut_files: Array[String] = []
var _split_btn: Button
var _hold_btn: Button

static func create_default_grade() -> Dictionary:
	return {
		"blackPoint": 0.0, "whitePoint": 1.0, "gamma": 1.0, "outBlack": 0.0, "outWhite": 1.0,
		"lightEnabled": true, "curveEnabled": true, "colorEnabled": true, "hslEnabled": true, "lutEnabled": true,
		"exposure": 0.0, "brightness": 0.0, "contrast": 1.0, "highlights": 0.0, "shadows": 0.0,
		"whites": 0.0, "blacks": 0.0, "transparency": 1.0,
		"curves": ToneCurveWidget.create_default_curves(),
		"wbPreset": "asis", "temperature": 0.0, "tintShift": 0.0, "vibrance": 0.0, "saturation": 1.0,
		"hslHue": [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
		"hslSat": [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
		"hslLight": [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
		"pointColor": {
			"enabled": false, "targetRgb": [0.46, 0.48, 0.52], "targetHsl": [0.0, 0.5, 0.5],
			"tolerance": 0.24, "colorRange": 0.52, "hue": 0.0, "sat": 0.0, "light": 0.0, "visualizeRange": false
		},
		"lutName": "", "lutIntensity": 1.0, "modified": false,
	}

## Exact V1.9 color-grade.js rgb2hsl (matches splat_preprocess.comp & splat_io.cpp bit-for-bit!)
static func rgb2hsl(r: float, g: float, b: float) -> Vector3:
	var maxc := maxf(r, maxf(g, b))
	var minc := minf(r, minf(g, b))
	var l := (maxc + minc) * 0.5
	var d := maxc - minc
	var h := 0.0
	var s := 0.0
	if d > 1e-6:
		s = (d / (maxc + minc)) if l < 0.5 else (d / (2.0 - maxc - minc))
		if maxc == r:
			h = (g - b) / d + (6.0 if g < b else 0.0)
		elif maxc == g:
			h = (b - r) / d + 2.0
		else:
			h = (r - g) / d + 4.0
		h *= 0.16666667
	return Vector3(h, s, l)

static func find_nearest_hsl_band(hue01: float) -> int:
	var best := 0
	var best_d := 1e9
	for i in HSL_BAND_DEFS.size():
		var d := absf(hue01 - float(HSL_BAND_DEFS[i]["center"]))
		d = minf(d, 1.0 - d)
		if d < best_d:
			best_d = d
			best = i
	return best

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	ThemeManager.style_card(self, 10, 9)
	_build_ui()

func set_i18n(mgr: I18nManager) -> void:
	_i18n = mgr
	_rebuild_all()

func _t(key: String, fb: String) -> String:
	return _i18n.t(key, {}, fb) if _i18n != null else fb

func _is_zh() -> bool:
	return _i18n == null or _i18n.current_lang == "zh-CN"

func set_scope_text(txt: String) -> void:
	if _scope_lbl != null: _scope_lbl.text = txt

func get_tat_channel_key() -> String:
	return "hue" if _tat_channel == 0 else ("sat" if _tat_channel == 1 else "light")

func get_tat_channel_label() -> String:
	if _is_zh():
		return "色相" if _tat_channel == 0 else ("饱和度" if _tat_channel == 1 else "明度")
	return "Hue" if _tat_channel == 0 else ("Sat" if _tat_channel == 1 else "Lum")

func get_curve_widget() -> ToneCurveWidget:
	return _curve_widget

func sync_pick_mode(mode: String) -> void:
	if _wb_pick_btn != null and is_instance_valid(_wb_pick_btn):
		ThemeManager.style_ctx_btn(_wb_pick_btn, mode == "wb", 6, 4, 2)
	if _tat_pick_btn != null and is_instance_valid(_tat_pick_btn):
		ThemeManager.style_ctx_btn(_tat_pick_btn, mode == "point_color", 7, 8, 3)

func sync_split_button(on: bool) -> void:
	if _split_btn != null:
		_split_btn.set_pressed_no_signal(on)
		ThemeManager.style_ctx_btn(_split_btn, on, 7, 6, 4)

func update_histogram(hist: Dictionary) -> void:
	_hist_data = hist
	if _hist_ctrl != null:
		_hist_ctrl.queue_redraw()
	if _curve_widget != null:
		_curve_widget.update_histogram(hist)

func apply_wb_from_rgb(col: Color) -> void:
	var mr := maxf(0.02, col.r)
	var mg := maxf(0.02, col.g)
	var mb := maxf(0.02, col.b)
	var temp := clampf((mb - mr) / maxf(0.04, mb + mr), -0.5, 0.5)
	var avg_rb := 0.5 * (mr * (1.0 + temp) + mb * (1.0 - temp))
	var denom := 0.45 * mg + 0.22 * avg_rb
	var ts := clampf((mg - avg_rb) / denom if denom > 1e-4 else 0.0, -0.5, 0.5)
	grade["temperature"] = temp
	grade["tintShift"] = ts
	grade["wbPreset"] = "custom"
	_sync_all_controls()
	_emit_grade(true)

func apply_point_color_target(col: Color, commit: bool = true) -> String:
	var hsl := rgb2hsl(col.r, col.g, col.b)
	var pc: Dictionary = grade["pointColor"]
	pc["enabled"] = true
	pc["targetRgb"] = [col.r, col.g, col.b]
	pc["targetHsl"] = [hsl.x, hsl.y, hsl.z]
	var b_idx := find_nearest_hsl_band(hsl.x)
	_select_hsl_band(b_idx)
	_sync_pc_visuals()
	_emit_grade(commit)
	return String(HSL_BAND_DEFS[b_idx]["zh" if _is_zh() else "en"])

func apply_tat_drag_value(chan_key: String, new_val: float, commit: bool = false) -> void:
	var pc: Dictionary = grade["pointColor"]
	pc["enabled"] = true
	if chan_key == "hue":
		pc["hue"] = clampf(new_val, -0.5, 0.5)
	elif chan_key == "sat":
		pc["sat"] = clampf(new_val, -1.0, 1.0)
	else:
		pc["light"] = clampf(new_val, -1.0, 1.0)
	_sync_all_controls()
	_emit_grade(commit)

func reset_all() -> void:
	grade = create_default_grade()
	if _curve_widget != null:
		_curve_widget.set_curves_no_signal(grade["curves"])
		grade["curveLut"] = _curve_widget.build_packed_lut_256()
	_sync_all_controls()
	lut_selected.emit("")
	_emit_grade(true)

func set_grade_from_dict(d: Dictionary, sync_only: bool = false) -> void:
	var def := create_default_grade()
	for k in def.keys():
		if d.has(k):
			def[k] = d[k]
	if d.has("curveLut"):
		def["curveLut"] = d["curveLut"]
	if d.has("lutPath"):
		def["lutPath"] = d["lutPath"]
	def["modified"] = bool(d.get("modified", not d.is_empty()))
	grade = def
	if _curve_widget != null:
		_curve_widget.set_curves_no_signal(grade.get("curves", ToneCurveWidget.create_default_curves()))
		grade["curveLut"] = _curve_widget.build_packed_lut_256()
	_sync_all_controls()
	if not sync_only:
		grade_changed.emit(grade.duplicate(true), false)

func _rebuild_all() -> void:
	for c in get_children():
		c.queue_free()
	_sliders.clear()
	_eye_btns.clear()
	_section_bodies.clear()
	_hsl_band_btns.clear()
	_tat_btns.clear()
	_pc_sliders.clear()
	_build_ui()
	_sync_all_controls()

func _build_ui() -> void:
	var root := VBoxContainer.new()
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_theme_constant_override("separation", 6)
	add_child(root)

	# Header: orange dot + 专业调色 + scope tag
	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 6)
	var dot := PanelContainer.new()
	dot.custom_minimum_size = Vector2(7, 7)
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	dot.add_theme_stylebox_override("panel", ThemeManager.make_box(ThemeManager.COL_ACCENT, Color.TRANSPARENT, 0, 2, 0, 0))
	_title_lbl = Label.new()
	_title_lbl.text = _t("editor.color.title", "专业调色")
	_title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_lbl.clip_text = true
	_title_lbl.add_theme_font_size_override("font_size", 12)
	_scope_lbl = Label.new()
	_scope_lbl.text = "当前部件 (1 物体)" if _is_zh() else "Active Object (1)"
	_scope_lbl.add_theme_font_size_override("font_size", 10)
	_scope_lbl.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
	hdr.add_child(dot); hdr.add_child(_title_lbl); hdr.add_child(_scope_lbl)
	root.add_child(hdr)

	# Interactive 5-Zone Filled-Area Model-Only GPU Histogram (matches V1.9!)
	_hist_ctrl = Control.new()
	_hist_ctrl.custom_minimum_size = Vector2(272, 68)
	_hist_ctrl.mouse_default_cursor_shape = Control.CURSOR_HSIZE
	_hist_ctrl.tooltip_text = _t("editor.tips.histogram.tip", "仅统计模型点云像素；在 5 个影调区左右拖拽实时调参，双击重置")
	_hist_ctrl.draw.connect(_draw_histogram)
	_hist_ctrl.gui_input.connect(_on_hist_input)
	_hist_ctrl.mouse_exited.connect(func(): _hist_hover_zone = -1; _hist_ctrl.queue_redraw())
	root.add_child(_hist_ctrl)

	# Compact Filled 3-Triangle Draggable Input Levels
	_in_lvl_ctrl = Control.new()
	_in_lvl_ctrl.custom_minimum_size = Vector2(272, 16)
	_in_lvl_ctrl.mouse_default_cursor_shape = Control.CURSOR_HSIZE
	_in_lvl_ctrl.tooltip_text = _t("editor.color.levelsInTitle", "拖动三角调节输入色阶（黑场 / 中间调伽马 / 白场），双击重置")
	_in_lvl_ctrl.draw.connect(_draw_input_levels)
	_in_lvl_ctrl.gui_input.connect(_on_input_levels_gui)
	root.add_child(_in_lvl_ctrl)

	var in_read := HBoxContainer.new()
	_in_blk_lbl = Label.new(); _in_blk_lbl.text = "0"; _in_blk_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_in_mid_lbl = Label.new(); _in_mid_lbl.text = "1.00"; _in_mid_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER; _in_mid_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_in_wht_lbl = Label.new(); _in_wht_lbl.text = "255"; _in_wht_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT; _in_wht_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for l in [_in_blk_lbl, _in_mid_lbl, _in_wht_lbl]:
		l.add_theme_font_size_override("font_size", 10)
		l.add_theme_color_override("font_color", Color(0.596, 0.635, 0.702, 0.80))
		in_read.add_child(l)
	root.add_child(in_read)

	# Dual-Thumb Gradient Output Levels Bar
	var out_row := HBoxContainer.new()
	out_row.add_theme_constant_override("separation", 6)
	var out_lbl := Label.new()
	out_lbl.text = _t("editor.color.outputLevels", "输出色阶")
	out_lbl.add_theme_font_size_override("font_size", 10)
	out_lbl.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
	_out_lvl_ctrl = Control.new()
	_out_lvl_ctrl.custom_minimum_size = Vector2(140, 16)
	_out_lvl_ctrl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_out_lvl_ctrl.mouse_default_cursor_shape = Control.CURSOR_HSIZE
	_out_lvl_ctrl.tooltip_text = _t("editor.color.levelsOutTitle", "拖动左右滑块调节输出色阶，双击重置")
	_out_lvl_ctrl.draw.connect(_draw_output_levels)
	_out_lvl_ctrl.gui_input.connect(_on_output_levels_gui)
	_out_vals_lbl = Label.new()
	_out_vals_lbl.text = "0-255"
	_out_vals_lbl.custom_minimum_size = Vector2(40, 0)
	_out_vals_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_out_vals_lbl.add_theme_font_size_override("font_size", 10)
	_out_vals_lbl.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
	out_row.add_child(out_lbl); out_row.add_child(_out_lvl_ctrl); out_row.add_child(_out_vals_lbl)
	root.add_child(out_row)

	# Compare Row: 对比原图 [\] | 分屏 [Shift+\] | 一键重置 (exact V1.9 <kbd> pills!)
	var cmp_row := HBoxContainer.new()
	cmp_row.add_theme_constant_override("separation", 4)
	_hold_btn = _make_kbd_btn(_t("editor.color.compareHold", "对比原图"), "\\", false)
	_hold_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hold_btn.button_down.connect(func():
		ThemeManager.style_ctx_btn(_hold_btn, true, 7, 6, 4)
		raw_hold_changed.emit(true)
	)
	_hold_btn.button_up.connect(func():
		ThemeManager.style_ctx_btn(_hold_btn, false, 7, 6, 4)
		raw_hold_changed.emit(false)
	)

	_split_btn = _make_kbd_btn(_t("editor.color.compareSplit", "分屏"), "Shift+\\", true)
	_split_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_split_btn.toggled.connect(func(on):
		ThemeManager.style_ctx_btn(_split_btn, on, 7, 6, 4)
		split_compare_toggled.emit(on)
	)

	var rst := Button.new()
	rst.text = _t("editor.color.resetAll", "一键重置")
	rst.focus_mode = Control.FOCUS_NONE
	rst.custom_minimum_size = Vector2(64, 26)
	rst.add_theme_font_size_override("font_size", 11)
	ThemeManager.style_ctx_btn(rst, false, 7, 7, 4)
	rst.pressed.connect(reset_all)

	cmp_row.add_child(_hold_btn); cmp_row.add_child(_split_btn); cmp_row.add_child(rst)
	root.add_child(cmp_row)

	# ---- Section 1: 亮 (Light) ----
	var sec_light := _add_collapsible_section(root, _t("editor.color.secLight", "亮"), "lightEnabled", true)
	_add_slider_row(sec_light, "曝光" if _is_zh() else "Exposure",   "exposure",     -2.0, 2.0, 0.01, 0.0, 2, "",  1.0,    0.0, PackedColorArray(), true)
	_add_slider_row(sec_light, "对比度" if _is_zh() else "Contrast",  "contrast",     0.2,  1.8, 0.008, 1.0, 0, "", 125.0, -125.0, PackedColorArray(), true)
	_add_slider_row(sec_light, "高光" if _is_zh() else "Highlights",  "highlights",   -1.0, 1.0, 0.01, 0.0, 0, "",  100.0,  0.0, PackedColorArray(), true)
	_add_slider_row(sec_light, "阴影" if _is_zh() else "Shadows",     "shadows",      -1.0, 1.0, 0.01, 0.0, 0, "",  100.0,  0.0, PackedColorArray(), true)
	_add_slider_row(sec_light, "白色" if _is_zh() else "Whites",      "whites",       -1.0, 1.0, 0.01, 0.0, 0, "",  100.0,  0.0, PackedColorArray(), true)
	_add_slider_row(sec_light, "黑色" if _is_zh() else "Blacks",      "blacks",       -1.0, 1.0, 0.01, 0.0, 0, "",  100.0,  0.0, PackedColorArray(), true)
	_add_slider_row(sec_light, "透明度" if _is_zh() else "Opacity",   "transparency", 0.0,  2.0, 0.01, 1.0, 0, "%", 100.0,  0.0, PackedColorArray(), false)

	# ---- Section 1b: 色调曲线 (Pro 4-Channel Interactive Monotone Cubic Spline) ----
	var sec_curve := _add_collapsible_section(root, "色调曲线" if _is_zh() else "Tone Curve", "curveEnabled", false)
	_curve_widget = ToneCurveWidget.new()
	_curve_widget.set_i18n(_i18n)
	_curve_widget.curve_changed.connect(func(c_dict: Dictionary, packed_lut: Array, committed: bool):
		grade["curves"] = c_dict
		grade["curveLut"] = packed_lut
		_emit_grade(committed)
	)
	sec_curve.add_child(_curve_widget)

	# ---- Section 2: 颜色 (Color & WB with exact gradient tracks!) ----
	var sec_color := _add_collapsible_section(root, _t("editor.color.secColor", "颜色"), "colorEnabled", true)
	var wb_row := HBoxContainer.new()
	wb_row.add_theme_constant_override("separation", 5)
	var wb_lbl := Label.new(); wb_lbl.text = _t("editor.color.whiteBalance", "白平衡"); wb_lbl.add_theme_font_size_override("font_size", 11); wb_lbl.add_theme_color_override("font_color", Color("#94a3b8")); wb_lbl.custom_minimum_size = Vector2(54, 0)
	_wb_opt = StudioDropdown.new()
	_wb_opt.pill_radius = 8
	_wb_opt.control_font_size = 11
	_wb_opt.row_height = 28
	_wb_opt.custom_minimum_size = Vector2(0, 26)
	_wb_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for p in WB_PRESETS: _wb_opt.add_item(p["zh"] if _is_zh() else p["en"])
	_wb_opt.add_item(_t("editor.color.wbCustom", "自定义") if _is_zh() else "Custom")
	_wb_opt.item_selected.connect(func(idx):
		if idx < WB_PRESETS.size():
			var p: Dictionary = WB_PRESETS[idx]
			grade["wbPreset"] = p["id"]
			grade["temperature"] = p["temp"]
			grade["tintShift"] = p["tint"]
			_sync_all_controls()
			_emit_grade(true)
		else:
			grade["wbPreset"] = "custom"
	)
	_wb_pick_btn = Button.new()
	_wb_pick_btn.icon = EditorIcons.get_icon("eyedropper", 14)
	_wb_pick_btn.tooltip_text = "白平衡吸管\n点击场景中性灰表面自动校准色温与色调" if _is_zh() else "WB Eyedropper\nClick neutral gray surface to neutralize Temp & Tint"
	_wb_pick_btn.custom_minimum_size = Vector2(26, 24)
	_wb_pick_btn.focus_mode = Control.FOCUS_NONE
	ThemeManager.style_ctx_btn(_wb_pick_btn, false, 6, 4, 2)
	_wb_pick_btn.pressed.connect(func(): wb_eyedropper_requested.emit())
	wb_row.add_child(wb_lbl); wb_row.add_child(_wb_opt); wb_row.add_child(_wb_pick_btn)
	sec_color.add_child(wb_row)

	var grad_temp := PackedColorArray([Color("#3b82f6"), Color("#717c8c"), Color("#f59e0b")])
	var grad_tint := PackedColorArray([Color("#22c55e"), Color("#717c8c"), Color("#ec4899")])
	var grad_vib  := PackedColorArray([Color("#4b5563"), Color("#64748b"), Color("#f97316")])
	var grad_sat  := PackedColorArray([Color("#4b5563"), Color("#64748b"), Color("#ef4444")])
	_add_slider_row(sec_color, "色温" if _is_zh() else "Temp",        "temperature", -0.5, 0.5, 0.005, 0.0, 0, "", 200.0,   0.0, grad_temp, true)
	_add_slider_row(sec_color, "色调" if _is_zh() else "Tint",        "tintShift",   -0.5, 0.5, 0.005, 0.0, 0, "", 200.0,   0.0, grad_tint, true)
	_add_slider_row(sec_color, "自然饱和度" if _is_zh() else "Vibrance", "vibrance",  -1.0, 1.0, 0.01,  0.0, 0, "", 100.0,   0.0, grad_vib,  true)
	_add_slider_row(sec_color, "饱和度" if _is_zh() else "Saturation", "saturation",  0.0,  2.0, 0.01,  1.0, 0, "", 100.0, -100.0, grad_sat,  true)

	# ---- Section 3: HSL 混色器 (EXACT V1.9!) ----
	var sec_hsl := _add_collapsible_section(root, _t("editor.color.secHsl", "HSL混色器"), "hslEnabled", false)

	# Row 1: [🖊 吸色调节] (left) | [色相 | 饱和 | 明度] (right)
	var tat_row := HBoxContainer.new(); tat_row.add_theme_constant_override("separation", 6)
	_tat_pick_btn = Button.new()
	_tat_pick_btn.icon = EditorIcons.get_icon("eyedropper", 13)
	_tat_pick_btn.text = "吸色调节" if _is_zh() else "TAT Pick"
	_tat_pick_btn.tooltip_text = "目标吸色调节 (Lightroom TAT)\n点击场景目标色并左右/上下拖拽实时调节色相、饱和度或明度" if _is_zh() else "Lightroom TAT Eyedropper\nClick & drag on scene to adjust picked color Hue/Sat/Lum"
	_tat_pick_btn.focus_mode = Control.FOCUS_NONE
	_tat_pick_btn.add_theme_font_size_override("font_size", 11)
	ThemeManager.style_ctx_btn(_tat_pick_btn, false, 7, 8, 3)
	_tat_pick_btn.pressed.connect(func(): point_color_eyedropper_requested.emit())
	tat_row.add_child(_tat_pick_btn)

	var tat_sp := Control.new(); tat_sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tat_row.add_child(tat_sp)

	var tat_seg := HBoxContainer.new(); tat_seg.add_theme_constant_override("separation", 3)
	var tat_names := ["色相", "饱和", "明度"] if _is_zh() else ["Hue", "Sat", "Lum"]
	for ti in 3:
		var tb := Button.new()
		tb.text = tat_names[ti]
		tb.focus_mode = Control.FOCUS_NONE
		tb.add_theme_font_size_override("font_size", 10)
		ThemeManager.style_micro_btn(tb, _tat_channel == ti)
		var ch_i: int = ti
		tb.pressed.connect(func():
			_tat_channel = ch_i
			for k in _tat_btns.size():
				ThemeManager.style_micro_btn(_tat_btns[k], k == _tat_channel)
		)
		tat_seg.add_child(tb)
		_tat_btns.append(tb)
	tat_row.add_child(tat_seg)
	sec_hsl.add_child(tat_row)

	# Recessed "吸色范围" Sub-Card (matching V1.9 .hsl-pc-box + .hsl-pc-box.active!)
	_pc_card = PanelContainer.new()
	_pc_card.add_theme_stylebox_override("panel", ThemeManager.make_box(Color(0.059, 0.071, 0.094, 0.65), ThemeManager.COL_BORDER, 1, 7, 7, 6))
	var pc_vb := VBoxContainer.new(); pc_vb.add_theme_constant_override("separation", 4)
	_pc_card.add_child(pc_vb)

	var pc_hdr := HBoxContainer.new(); pc_hdr.add_theme_constant_override("separation", 5)
	_pc_swatch = PanelContainer.new()
	_pc_swatch.custom_minimum_size = Vector2(16, 16)
	_pc_swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var pc_ttl := Label.new(); pc_ttl.text = "吸色范围" if _is_zh() else "Point Range"; pc_ttl.size_flags_horizontal = Control.SIZE_EXPAND_FILL; pc_ttl.add_theme_font_size_override("font_size", 10); pc_ttl.add_theme_color_override("font_color", Color("#cbd5e1"))
	_pc_vis_chk = CheckBox.new(); _pc_vis_chk.text = _t("editor.color.rangePreview", "范围预览"); _pc_vis_chk.focus_mode = Control.FOCUS_NONE; _pc_vis_chk.add_theme_font_size_override("font_size", 10)
	_pc_vis_chk.toggled.connect(func(on):
		grade["pointColor"]["visualizeRange"] = on
		if on: grade["pointColor"]["enabled"] = true
		_sync_pc_visuals()
		_emit_grade(false)
	)
	var pc_rst := Button.new(); pc_rst.text = "重置" if _is_zh() else "Reset"; pc_rst.focus_mode = Control.FOCUS_NONE; ThemeManager.style_micro_btn(pc_rst)
	pc_rst.pressed.connect(func():
		var pc: Dictionary = grade["pointColor"]
		pc["enabled"] = false; pc["tolerance"] = 0.24; pc["colorRange"] = 0.52; pc["hue"] = 0.0; pc["sat"] = 0.0; pc["light"] = 0.0; pc["visualizeRange"] = false
		_sync_all_controls()
		_emit_grade(true)
	)
	pc_hdr.add_child(_pc_swatch); pc_hdr.add_child(pc_ttl); pc_hdr.add_child(_pc_vis_chk); pc_hdr.add_child(pc_rst)
	pc_vb.add_child(pc_hdr)

	_pc_sliders["tolerance"]  = _add_custom_slider(pc_vb, "容差" if _is_zh() else "Tol",       0.04, 0.72, 0.007, 0.24, 0, "", 140.0, 0.0, false, func(v, c): grade["pointColor"]["tolerance"] = v; grade["pointColor"]["enabled"] = true; _sync_pc_visuals(); _emit_grade(c))
	_pc_sliders["colorRange"] = _add_custom_slider(pc_vb, "颜色范围" if _is_zh() else "Range",  0.05, 1.00, 0.01,  0.52, 0, "", 100.0, 0.0, false, func(v, c): grade["pointColor"]["colorRange"] = v; grade["pointColor"]["enabled"] = true; _sync_pc_visuals(); _emit_grade(c))
	_pc_sliders["hue"]        = _add_custom_slider(pc_vb, "吸色色相" if _is_zh() else "PC Hue", -0.5, 0.5,  0.005, 0.0,  0, "", 200.0, 0.0, true,  func(v, c): grade["pointColor"]["hue"] = v; grade["pointColor"]["enabled"] = true; _sync_pc_visuals(); _emit_grade(c))
	_pc_sliders["sat"]        = _add_custom_slider(pc_vb, "吸色饱和" if _is_zh() else "PC Sat", -1.0, 1.0,  0.01,  0.0,  0, "", 100.0, 0.0, true,  func(v, c): grade["pointColor"]["sat"] = v; grade["pointColor"]["enabled"] = true; _sync_pc_visuals(); _emit_grade(c))
	_pc_sliders["light"]      = _add_custom_slider(pc_vb, "吸色明度" if _is_zh() else "PC Lum", -1.0, 1.0,  0.01,  0.0,  0, "", 100.0, 0.0, true,  func(v, c): grade["pointColor"]["light"] = v; grade["pointColor"]["enabled"] = true; _sync_pc_visuals(); _emit_grade(c))
	sec_hsl.add_child(_pc_card)
	_sync_pc_visuals()

	# 8-Band Dark Underline Tabs (红 橙 黄 绿 青 蓝 紫 洋红 — EXACT V1.9!)
	var band_row := HBoxContainer.new()
	band_row.add_theme_constant_override("separation", 3)
	for i in HSL_BAND_DEFS.size():
		var bd_def: Dictionary = HSL_BAND_DEFS[i]
		var b := Button.new()
		b.text = bd_def["zh"] if _is_zh() else bd_def["en"]
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(26, 24)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", 10)
		var b_idx: int = i
		b.pressed.connect(func(): _select_hsl_band(b_idx))
		band_row.add_child(b)
		_hsl_band_btns.append(b)
	sec_hsl.add_child(band_row)
	_select_hsl_band(_active_hsl_band)

	_hsl_h_slider = _add_custom_slider(sec_hsl, "色相" if _is_zh() else "Hue", -0.5, 0.5, 0.005, 0.0, 0, "", 200.0, 0.0, true, func(v, c): grade["hslHue"][_active_hsl_band] = v; _emit_grade(c))
	_hsl_s_slider = _add_custom_slider(sec_hsl, "饱和度" if _is_zh() else "Sat", -1.0, 1.0, 0.01, 0.0, 0, "", 100.0, 0.0, true, func(v, c): grade["hslSat"][_active_hsl_band] = v; _emit_grade(c))
	_hsl_l_slider = _add_custom_slider(sec_hsl, "明度" if _is_zh() else "Lum", -1.0, 1.0, 0.01, 0.0, 0, "", 100.0, 0.0, true, func(v, c): grade["hslLight"][_active_hsl_band] = v; _emit_grade(c))

	# ---- Section 4: 3D LUT ----
	var sec_lut := _add_collapsible_section(root, "3D LUT", "lutEnabled", false)
	_lut_opt = StudioDropdown.new()
	_lut_opt.pill_radius = 8
	_lut_opt.control_font_size = 11
	_lut_opt.row_height = 28
	_lut_opt.custom_minimum_size = Vector2(0, 26)
	_lut_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_populate_luts()
	_lut_opt.item_selected.connect(func(idx):
		var fname := _lut_files[idx] if idx < _lut_files.size() else ""
		grade["lutName"] = fname
		var res_p := "" if fname.is_empty() or fname == "默认.png" else ("res://assets/luts/" + fname)
		# Keep recipe portable across machines: never persist absolute OS paths in grade["lutPath"]
		grade["lutPath"] = res_p
		lut_selected.emit(res_p)
		_emit_grade(true)
	)
	sec_lut.add_child(_lut_opt)
	_add_slider_row(sec_lut, _t("editor.color.lutIntensity", "强度"), "lutIntensity", 0.0, 1.0, 0.01, 1.0, 0, "%", 100.0, 0.0, PackedColorArray(), false)

func _make_kbd_btn(lbl_s: String, kbd_s: String, toggle: bool) -> Button:
	var b := Button.new()
	b.toggle_mode = toggle
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(72, 26)
	ThemeManager.style_ctx_btn(b, false, 7, 6, 4)
	var hb := HBoxContainer.new()
	hb.set_anchors_preset(Control.PRESET_FULL_RECT)
	hb.alignment = BoxContainer.ALIGNMENT_CENTER
	hb.add_theme_constant_override("separation", 4)
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var l := Label.new()
	l.text = lbl_s
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", 11)
	hb.add_child(l)
	hb.add_child(ThemeManager.make_kbd_badge(kbd_s))
	b.add_child(hb)
	return b

func _add_collapsible_section(parent: Control, title: String, eye_key: String, start_open: bool) -> VBoxContainer:
	var wrap := VBoxContainer.new()
	wrap.add_theme_constant_override("separation", 4)
	var sep := HSeparator.new()
	sep.custom_minimum_size = Vector2(0, 3)
	wrap.add_child(sep)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 4)
	body.visible = start_open
	var init_on := bool(grade.get(eye_key, true))
	body.modulate.a = 1.0 if init_on else 0.45
	_section_bodies[eye_key] = body

	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 4)
	var toggle_btn := Button.new()
	toggle_btn.text = ("▾ " if start_open else "▸ ") + title
	toggle_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	toggle_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	toggle_btn.focus_mode = Control.FOCUS_NONE
	toggle_btn.add_theme_font_size_override("font_size", 11)
	ThemeManager.style_ghost_btn(toggle_btn, 6, 4, 2)
	toggle_btn.pressed.connect(func():
		body.visible = not body.visible
		toggle_btn.text = ("▾ " if body.visible else "▸ ") + title
	)

	var eye := Button.new()
	eye.toggle_mode = true
	eye.focus_mode = Control.FOCUS_NONE
	eye.button_pressed = init_on
	eye.icon = EditorIcons.get_icon("show_all" if init_on else "hide", 14)
	eye.custom_minimum_size = Vector2(22, 20)
	ThemeManager.style_subtle_icon_btn(eye, 5)
	eye.modulate = Color.WHITE if init_on else Color(1, 1, 1, 0.36)
	eye.toggled.connect(func(on):
		grade[eye_key] = on
		eye.icon = EditorIcons.get_icon("show_all" if on else "hide", 14)
		eye.modulate = Color.WHITE if on else Color(1, 1, 1, 0.36)
		body.modulate.a = 1.0 if on else 0.45
		_emit_grade(true)
	)
	_eye_btns[eye_key] = eye

	h.add_child(toggle_btn)
	h.add_child(eye)
	wrap.add_child(h)
	wrap.add_child(body)
	parent.add_child(wrap)
	return body

func _populate_luts() -> void:
	_lut_opt.clear()
	_lut_files.clear()
	_lut_opt.add_item("默认 (无 3D LUT)" if _is_zh() else "Default (No 3D LUT)")
	_lut_files.append("")
	var manifest_p := "res://assets/luts/manifest.json"
	if FileAccess.file_exists(manifest_p):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(manifest_p))
		if parsed is Array:
			for entry in parsed:
				var f := str(entry.get("id", entry.get("file", entry))) if entry is Dictionary else str(entry)
				var lbl := str(entry.get("label", entry.get("name", f.get_basename()))) if entry is Dictionary else f.get_basename()
				if f == "默认.png": continue
				_lut_opt.add_item(lbl)
				_lut_files.append(f)

func _add_slider_row(parent: Control, lbl: String, key: String, mn: float, mx: float, st: float, def_v: float, dec: int, sfx: String, dscale: float, doff: float, grad: PackedColorArray = PackedColorArray(), show_plus: bool = false) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 5)
	var l := Label.new()
	l.text = lbl
	l.custom_minimum_size = Vector2(56, 0)
	l.add_theme_font_size_override("font_size", 11)
	l.add_theme_color_override("font_color", Color("#98a2b3"))
	l.mouse_filter = Control.MOUSE_FILTER_STOP
	l.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	l.tooltip_text = "双击重置为默认值" if _is_zh() else "Double-click to reset"
	row.add_child(l)
	var sl := ClickableSlider.new()
	sl.set_i18n(_i18n)
	sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sl.setup(float(grade.get(key, def_v)), mn, mx, st, def_v, dec, sfx, dscale, doff, 40.0, grad, show_plus, true)
	sl.value_changed.connect(func(v):
		grade[key] = v
		if key == "temperature" or key == "tintShift":
			grade["wbPreset"] = "custom"
			if _wb_opt != null: _wb_opt.selected = WB_PRESETS.size()
		_emit_grade(false)
	)
	sl.value_committed.connect(func(v):
		grade[key] = v
		if key == "temperature" or key == "tintShift":
			grade["wbPreset"] = "custom"
			if _wb_opt != null: _wb_opt.selected = WB_PRESETS.size()
		_emit_grade(true)
	)
	l.gui_input.connect(func(ev):
		if ev is InputEventMouseButton and (ev as InputEventMouseButton).double_click and (ev as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			sl.reset_to_default()
	)
	row.add_child(sl)
	parent.add_child(row)
	_sliders[key] = sl

func _add_custom_slider(parent: Control, lbl: String, mn: float, mx: float, st: float, def_v: float, dec: int, sfx: String, dscale: float, doff: float, show_plus: bool, cb: Callable) -> ClickableSlider:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 5)
	var l := Label.new()
	l.text = lbl
	l.custom_minimum_size = Vector2(52, 0)
	l.add_theme_font_size_override("font_size", 11)
	l.add_theme_color_override("font_color", Color("#98a2b3"))
	l.mouse_filter = Control.MOUSE_FILTER_STOP
	l.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	l.tooltip_text = "双击重置为默认值" if _is_zh() else "Double-click to reset"
	row.add_child(l)
	var sl := ClickableSlider.new()
	sl.set_i18n(_i18n)
	sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sl.setup(def_v, mn, mx, st, def_v, dec, sfx, dscale, doff, 36.0, PackedColorArray(), show_plus, true)
	sl.value_changed.connect(func(v): cb.call(v, false))
	sl.value_committed.connect(func(v): cb.call(v, true))
	l.gui_input.connect(func(ev):
		if ev is InputEventMouseButton and (ev as InputEventMouseButton).double_click and (ev as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			sl.reset_to_default()
	)
	row.add_child(sl)
	parent.add_child(row)
	return sl

func _sync_pc_visuals() -> void:
	var pc: Dictionary = grade["pointColor"]
	var en := bool(pc.get("enabled", false))
	var t_rgb: Array = pc.get("targetRgb", [0.46, 0.48, 0.52])
	var col := Color(float(t_rgb[0]), float(t_rgb[1]), float(t_rgb[2]))
	if _pc_swatch != null and is_instance_valid(_pc_swatch):
		_pc_swatch.add_theme_stylebox_override("panel", ThemeManager.make_box(col if en else Color(1, 1, 1, 0.08), Color(1, 1, 1, 0.72 if en else 0.30), 1, 4, 0, 0))
	if _pc_card != null and is_instance_valid(_pc_card):
		var bd := Color(0.976, 0.451, 0.086, 0.48) if en else ThemeManager.COL_BORDER
		_pc_card.add_theme_stylebox_override("panel", ThemeManager.make_box(Color(0.059, 0.071, 0.094, 0.65), bd, 1, 7, 7, 6))

func _select_hsl_band(idx: int) -> void:
	_active_hsl_band = clampi(idx, 0, HSL_BAND_DEFS.size() - 1)
	for i in _hsl_band_btns.size():
		var b := _hsl_band_btns[i]
		var col: Color = HSL_BAND_DEFS[i]["col"]
		var is_act := (i == _active_hsl_band)
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(1, 1, 1, 0.09) if is_act else Color(1, 1, 1, 0.035)
		sb.set_border_width_all(1)
		sb.border_color = Color(1, 1, 1, 0.85) if is_act else Color(1, 1, 1, 0.11)
		sb.set_corner_radius_all(5)
		sb.content_margin_left = 2; sb.content_margin_right = 2; sb.content_margin_top = 2; sb.content_margin_bottom = 4
		b.add_theme_stylebox_override("normal", sb)
		var hsb := sb.duplicate() as StyleBoxFlat
		hsb.bg_color = Color(1, 1, 1, 0.13)
		b.add_theme_stylebox_override("hover", hsb)
		b.add_theme_color_override("font_color", Color.WHITE if is_act else Color("#cbd5e1"))
		var bar := b.get_node_or_null("BandBar") as ColorRect
		if bar == null:
			bar = ColorRect.new()
			bar.name = "BandBar"
			bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
			bar.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
			bar.offset_top = -2.5
			bar.offset_left = 3
			bar.offset_right = -3
			b.add_child(bar)
		bar.color = col
	if _hsl_h_slider != null: _hsl_h_slider.set_value_no_signal(float(grade["hslHue"][_active_hsl_band]))
	if _hsl_s_slider != null: _hsl_s_slider.set_value_no_signal(float(grade["hslSat"][_active_hsl_band]))
	if _hsl_l_slider != null: _hsl_l_slider.set_value_no_signal(float(grade["hslLight"][_active_hsl_band]))

func _sync_all_controls() -> void:
	for k in _sliders.keys():
		(_sliders[k] as ClickableSlider).set_value_no_signal(float(grade.get(k, 0.0)))
	for ek in _eye_btns.keys():
		var eb: Button = _eye_btns[ek]
		var on := bool(grade.get(ek, true))
		eb.set_pressed_no_signal(on)
		eb.icon = EditorIcons.get_icon("show_all" if on else "hide", 14)
		eb.modulate = Color.WHITE if on else Color(1, 1, 1, 0.36)
		if _section_bodies.has(ek):
			(_section_bodies[ek] as Control).modulate.a = 1.0 if on else 0.45
	if _wb_opt != null:
		var wp_id := String(grade.get("wbPreset", "asis"))
		var found_i := WB_PRESETS.size() # Custom
		for i in WB_PRESETS.size():
			if String(WB_PRESETS[i]["id"]) == wp_id:
				found_i = i
				break
		_wb_opt.selected = found_i
	var pc: Dictionary = grade["pointColor"]
	for pk in _pc_sliders.keys():
		(_pc_sliders[pk] as ClickableSlider).set_value_no_signal(float(pc.get(pk, 0.0)))
	if _pc_vis_chk != null: _pc_vis_chk.set_pressed_no_signal(bool(pc.get("visualizeRange", false)))
	_sync_pc_visuals()
	if _in_blk_lbl != null: _in_blk_lbl.text = str(int(round(float(grade["blackPoint"]) * 255.0)))
	if _in_mid_lbl != null: _in_mid_lbl.text = "%.2f" % float(grade["gamma"])
	if _in_wht_lbl != null: _in_wht_lbl.text = str(int(round(float(grade["whitePoint"]) * 255.0)))
	if _out_vals_lbl != null: _out_vals_lbl.text = "%d-%d" % [int(round(float(grade["outBlack"]) * 255.0)), int(round(float(grade["outWhite"]) * 255.0))]
	if _in_lvl_ctrl != null: _in_lvl_ctrl.queue_redraw()
	if _out_lvl_ctrl != null: _out_lvl_ctrl.queue_redraw()
	if _lut_opt != null and not _lut_files.is_empty():
		var want_lut := String(grade.get("lutName", ""))
		var l_idx := _lut_files.find(want_lut)
		_lut_opt.selected = l_idx if l_idx >= 0 else 0
	_select_hsl_band(_active_hsl_band)

func _emit_grade(committed: bool) -> void:
	grade["modified"] = true
	grade_changed.emit(grade.duplicate(true), committed)

# ---- Custom Filled-Area 5-Zone RGB+Luminance Histogram (Exact V1.9 color-grade.js + color-panel.js!) ----
func _draw_histogram() -> void:
	var r := Rect2(Vector2.ZERO, _hist_ctrl.size)
	_hist_ctrl.draw_rect(r, Color("#101216"), true)

	var active_z := _hist_drag_zone if _hist_drag_zone >= 0 else _hist_hover_zone
	if active_z >= 0:
		var z: Dictionary = HIST_ZONES[active_z]
		var zr := Rect2(z["s"] * r.size.x, 0, (z["e"] - z["s"]) * r.size.x, r.size.y)
		_hist_ctrl.draw_rect(zr, Color(0.976, 0.451, 0.086, 0.14), true)
		_hist_ctrl.draw_rect(zr, Color(0.976, 0.451, 0.086, 0.42), false, 1.0)

	for i in range(1, HIST_ZONES.size()):
		var vx: float = float(HIST_ZONES[i]["s"]) * r.size.x
		_hist_ctrl.draw_line(Vector2(vx, 0), Vector2(vx, r.size.y), Color(1, 1, 1, 0.055), 1.0)

	var rh: PackedInt32Array = _hist_data.get("r", PackedInt32Array())
	var bins := rh.size()
	var max_bin := 1.0
	if bins > 2:
		var inner_max := 0
		for ch_k in ["r", "g", "b", "l"]:
			var a_chk: PackedInt32Array = _hist_data.get(ch_k, PackedInt32Array())
			for bi in range(1, mini(bins - 1, a_chk.size())):
				if a_chk[bi] > inner_max: inner_max = a_chk[bi]
		max_bin = maxf(1.0, float(inner_max if inner_max > 0 else int(_hist_data.get("max_bin", 1))))
	else:
		max_bin = maxf(1.0, float(_hist_data.get("max_bin", 1)))
	if bins > 1:
		var chs := [
			["l", Color(0.88, 0.91, 0.96, 0.16), Color(0.95, 0.96, 0.98, 0.72)],
			["r", Color(0.94, 0.27, 0.27, 0.26), Color(0.94, 0.27, 0.27, 0.88)],
			["g", Color(0.13, 0.77, 0.37, 0.26), Color(0.13, 0.77, 0.37, 0.88)],
			["b", Color(0.23, 0.51, 0.96, 0.26), Color(0.23, 0.51, 0.96, 0.88)],
		]
		var step_x := r.size.x / float(bins - 1)
		for ch in chs:
			var arr: PackedInt32Array = _hist_data.get(ch[0], PackedInt32Array())
			if arr.size() < bins: continue
			var top_pts := PackedVector2Array()
			for i in bins:
				var norm := clampf(float(arr[i]) / max_bin, 0.0, 1.0)
				top_pts.append(Vector2(float(i) * step_x, r.size.y - pow(norm, 0.72) * (r.size.y - 8.0)))
			for i in range(bins - 1):
				var p0 := top_pts[i]
				var p1 := top_pts[i + 1]
				if p0.y < r.size.y - 0.5 or p1.y < r.size.y - 0.5:
					_hist_ctrl.draw_colored_polygon(PackedVector2Array([p0, p1, Vector2(p1.x, r.size.y), Vector2(p0.x, r.size.y)]), ch[1])
			_hist_ctrl.draw_polyline(top_pts, ch[2], 1.2, true)

	# Clipping indicators (V1.9 exact 5x5 squares)
	if float(_hist_data.get("clipped_lo_ratio", 0.0)) > 0.03:
		_hist_ctrl.draw_rect(Rect2(3, 3, 5, 5), Color("#38bdf8"), true)
	if float(_hist_data.get("clipped_hi_ratio", 0.0)) > 0.03:
		_hist_ctrl.draw_rect(Rect2(r.size.x - 8, 3, 5, 5), Color("#ef4444"), true)

	# Exact V1.9 centered floating pill badge ("曝光 +0.35  ◀ ▶")!
	if active_z >= 0:
		var z: Dictionary = HIST_ZONES[active_z]
		var zlbl: String = z["zh"] if _is_zh() else z["en"]
		var v := float(grade.get(z["key"], 0.0))
		var v_str := (("%+.2f" % v) if z["key"] == "exposure" else ("%+d" % int(round(v * 100.0))))
		if absf(v) < 1e-4: v_str = "0.00" if z["key"] == "exposure" else "0"
		var badge_txt := "%s %s  ◀ ▶" % [zlbl, v_str]
		var font := ThemeDB.fallback_font
		var tsz := font.get_string_size(badge_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 10)
		var bw := tsz.x + 14.0
		var bh := 16.0
		var br := Rect2(Vector2((r.size.x - bw) * 0.5, 4.0), Vector2(bw, bh))
		_hist_ctrl.draw_style_box(ThemeManager.make_box(Color(0.059, 0.071, 0.094, 0.88), Color(0.976, 0.451, 0.086, 0.48), 1, 8, 0, 0), br)
		_hist_ctrl.draw_string(font, Vector2(br.position.x + 7.0, br.position.y + 11.5), badge_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color("#fed7aa"))

	_hist_ctrl.draw_rect(r, Color(1, 1, 1, 0.11), false, 1.0)

func _zone_at_x(x: float) -> int:
	var u := clampf(x / maxf(1.0, _hist_ctrl.size.x), 0.0, 0.999)
	for i in HIST_ZONES.size():
		if u >= float(HIST_ZONES[i]["s"]) and u < float(HIST_ZONES[i]["e"]):
			return i
	return 2

func _on_hist_input(ev: InputEvent) -> void:
	if ev is InputEventMouseMotion:
		var mm := ev as InputEventMouseMotion
		var hz := _zone_at_x(mm.position.x)
		if hz != _hist_hover_zone:
			_hist_hover_zone = hz
			_hist_ctrl.queue_redraw()
		if _hist_drag_zone >= 0:
			var z: Dictionary = HIST_ZONES[_hist_drag_zone]
			var dx: float = (mm.position.x - _hist_drag_start_x) / maxf(80.0, _hist_ctrl.size.x * 0.65)
			var nv := clampf(_hist_drag_start_val + dx * float(z["sens"]), float(z["min"]), float(z["max"]))
			grade[z["key"]] = snappedf(nv, 0.01)
			_sync_all_controls()
			_hist_ctrl.queue_redraw()
			_emit_grade(false)
	elif ev is InputEventMouseButton and (ev as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		var mb := ev as InputEventMouseButton
		if mb.pressed:
			var now := Time.get_ticks_msec()
			var hz := _zone_at_x(mb.position.x)
			if now - _hist_last_click_ms < 290:
				grade[HIST_ZONES[hz]["key"]] = 0.0
				_sync_all_controls()
				_hist_ctrl.queue_redraw()
				_emit_grade(true)
				_hist_drag_zone = -1
				_hist_last_click_ms = 0
				return
			_hist_last_click_ms = now
			_hist_drag_zone = hz
			_hist_drag_start_x = mb.position.x
			_hist_drag_start_val = float(grade.get(HIST_ZONES[hz]["key"], 0.0))
			_hist_ctrl.queue_redraw()
		else:
			if _hist_drag_zone >= 0:
				_hist_drag_zone = -1
				_hist_ctrl.queue_redraw()
				_emit_grade(true)

# ---- Exact V1.9 Photoshop/Lightroom 3-Triangle Input Levels (color-panel.js L441-581!) ----
func _mid_norm() -> float:
	var bp := clampf(float(grade["blackPoint"]), 0.0, 0.98)
	var wp := clampf(float(grade["whitePoint"]), bp + 0.02, 1.0)
	var g := clampf(float(grade["gamma"]), 0.25, 4.0)
	# Exact inverse of exp = (0.5 - rel) * 3.6 -> gamma = 2^exp
	var rel := clampf(0.5 - (log(g) / log(2.0)) / 3.6, 0.04, 0.96)
	return clampf(bp + rel * (wp - bp), bp + 0.01, wp - 0.01)

func _draw_input_levels() -> void:
	var w := _in_lvl_ctrl.size.x
	var h := _in_lvl_ctrl.size.y
	var pad := 5.0
	var tw := maxf(1.0, w - pad * 2.0)
	_in_lvl_ctrl.draw_line(Vector2(pad, 3.0), Vector2(w - pad, 3.0), Color(1, 1, 1, 0.14), 2.0)

	var bp := clampf(float(grade["blackPoint"]), 0.0, 0.98)
	var wp := clampf(float(grade["whitePoint"]), bp + 0.02, 1.0)
	var mp := _mid_norm()
	var cols := [Color("#3f4654"), Color("#cbd5e1"), Color("#ffffff")]
	var rims := [Color(1, 1, 1, 0.65), Color("#94a3b8"), Color("#e2e8f0")]
	var xs := [pad + bp * tw, pad + mp * tw, pad + wp * tw]
	for i in 3:
		var tx: float = xs[i]
		var is_act := (_in_lvl_drag == i)
		var tri := PackedVector2Array([Vector2(tx, 3.0), Vector2(tx - 5.2, h - 2.0), Vector2(tx + 5.2, h - 2.0)])
		_in_lvl_ctrl.draw_colored_polygon(tri, ThemeManager.COL_ACCENT if is_act else cols[i])
		var closed := PackedVector2Array([tri[0], tri[1], tri[2], tri[0]])
		_in_lvl_ctrl.draw_polyline(closed, Color.WHITE if is_act else rims[i], 1.1, true)

func _on_input_levels_gui(ev: InputEvent) -> void:
	var pad := 5.0
	var tw := maxf(1.0, _in_lvl_ctrl.size.x - pad * 2.0)
	if ev is InputEventMouseButton and (ev as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		var mb := ev as InputEventMouseButton
		if mb.pressed:
			var now := Time.get_ticks_msec()
			if now - _in_lvl_last_ms < 290:
				grade["blackPoint"] = 0.0; grade["gamma"] = 1.0; grade["whitePoint"] = 1.0
				_sync_all_controls(); _emit_grade(true)
				_in_lvl_drag = -1; _in_lvl_last_ms = 0
				return
			_in_lvl_last_ms = now
			var u := clampf((mb.position.x - pad) / tw, 0.0, 1.0)
			var d0 := absf(u - float(grade["blackPoint"]))
			var d1 := absf(u - _mid_norm())
			var d2 := absf(u - float(grade["whitePoint"]))
			_in_lvl_drag = 0 if (d0 <= d1 and d0 <= d2) else (1 if d1 <= d2 else 2)
			_in_lvl_ctrl.queue_redraw()
		else:
			if _in_lvl_drag >= 0:
				_in_lvl_drag = -1
				_in_lvl_ctrl.queue_redraw()
				_emit_grade(true)
	elif ev is InputEventMouseMotion and _in_lvl_drag >= 0:
		var u := clampf(((ev as InputEventMouseMotion).position.x - pad) / tw, 0.0, 1.0)
		var bp := float(grade["blackPoint"])
		var wp := float(grade["whitePoint"])
		if _in_lvl_drag == 0:
			grade["blackPoint"] = clampf(u, 0.0, maxf(0.0, wp - 0.02))
		elif _in_lvl_drag == 2:
			grade["whitePoint"] = clampf(u, minf(0.98, bp + 0.02), 1.0)
		else:
			var rel := clampf((u - bp) / maxf(0.02, wp - bp), 0.04, 0.96)
			# Exact V1.9 formula: moving mid triangle LEFT brightens (gamma > 1), RIGHT darkens (gamma < 1)!
			grade["gamma"] = clampf(pow(2.0, (0.5 - rel) * 3.6), 0.25, 4.0)
		_sync_all_controls()
		_emit_grade(false)

# ---- Dual-Thumb Gradient Output Levels ----
func _draw_output_levels() -> void:
	var w := _out_lvl_ctrl.size.x
	var h := _out_lvl_ctrl.size.y
	var pad := 6.0
	var tw := maxf(1.0, w - pad * 2.0)
	var cy := h * 0.5
	var segs := 24
	for i in segs:
		var t0 := float(i) / float(segs)
		var t1 := float(i + 1) / float(segs)
		var c := Color("#0b0d12").lerp(Color("#f1f5f9"), (t0 + t1) * 0.5)
		_out_lvl_ctrl.draw_rect(Rect2(pad + t0 * tw, cy - 2.5, (t1 - t0) * tw + 0.5, 5.0), c, true)
	var ob := float(grade["outBlack"])
	var ow := float(grade["outWhite"])
	_out_lvl_ctrl.draw_rect(Rect2(pad + ob * tw, cy - 2.5, maxf(1.0, (ow - ob) * tw), 5.0), Color(0.976, 0.451, 0.086, 0.60), false, 1.0)
	var x0 := pad + ob * tw
	var x1 := pad + ow * tw
	_out_lvl_ctrl.draw_circle(Vector2(x0, cy), 5.0, Color("#1e2430"))
	_out_lvl_ctrl.draw_arc(Vector2(x0, cy), 5.0, 0, TAU, 16, ThemeManager.COL_ACCENT if _out_lvl_drag == 0 else Color("#e2e8f0"), 1.5, true)
	_out_lvl_ctrl.draw_circle(Vector2(x1, cy), 5.0, Color.WHITE)
	_out_lvl_ctrl.draw_arc(Vector2(x1, cy), 5.0, 0, TAU, 16, ThemeManager.COL_ACCENT if _out_lvl_drag == 1 else Color("#94a3b8"), 1.5, true)

func _on_output_levels_gui(ev: InputEvent) -> void:
	var pad := 6.0
	var tw := maxf(1.0, _out_lvl_ctrl.size.x - pad * 2.0)
	if ev is InputEventMouseButton and (ev as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		var mb := ev as InputEventMouseButton
		if mb.pressed:
			var now := Time.get_ticks_msec()
			if now - _out_lvl_last_ms < 290:
				grade["outBlack"] = 0.0; grade["outWhite"] = 1.0
				_sync_all_controls(); _emit_grade(true)
				_out_lvl_drag = -1; _out_lvl_last_ms = 0
				return
			_out_lvl_last_ms = now
			var u := clampf((mb.position.x - pad) / tw, 0.0, 1.0)
			_out_lvl_drag = 0 if absf(u - float(grade["outBlack"])) <= absf(u - float(grade["outWhite"])) else 1
			_out_lvl_ctrl.queue_redraw()
		else:
			if _out_lvl_drag >= 0:
				_out_lvl_drag = -1
				_out_lvl_ctrl.queue_redraw()
				_emit_grade(true)
	elif ev is InputEventMouseMotion and _out_lvl_drag >= 0:
		var u := clampf(((ev as InputEventMouseMotion).position.x - pad) / tw, 0.0, 1.0)
		if _out_lvl_drag == 0:
			grade["outBlack"] = clampf(u, 0.0, maxf(0.0, float(grade["outWhite"]) - 0.01))
		else:
			grade["outWhite"] = clampf(u, minf(0.99, float(grade["outBlack"]) + 0.01), 1.0)
		_sync_all_controls()
		_emit_grade(false)
