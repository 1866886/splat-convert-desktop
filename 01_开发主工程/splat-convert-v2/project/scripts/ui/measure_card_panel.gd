class_name MeasureCardPanel
extends PanelContainer

## 100% V1.9 Visual & Feature Parity Draggable Smart Measurement & 2.5D Pile Volume Card
## Matches measure-card-ui.js + 07-measure-i18n-widgets.css line-for-line:
## - Header: Ruler SVG + "智能测量" | segmented [ m | cm | mm ] pills | [复制] [钉住] [清空]
## - 2-Point badge + calibration pill, Polyline badge + inline Close Polygon + per-segment list
## - Closed polygon 2-tab switch: [ 面积模式 ] [ 堆体模式 ] (solid orange active tab)
## - Dark recessed KPI Metric Tiles (orange-bordered hero tiles + 2x2 grid)
## - [ ✦ 一键智能贴边 / 再次智能贴边 ] cyan/teal pill + vertex count caption
## - Pile controls: 基准底面 (offset DragFloatField + 4 chips: 拟合底面/贴合最低点/水平面/3点重定),
##   最高点标杆 (恢复自动 link + noise filter checkbox),
##   堆体检查视图 (4 chips: 标准 / 半透明透视 / 高度热力图 / 网格对比)
## - Pinned measurements list (dynamic unit/scale conversion + per-item delete + clear all)
## - Dedicated Scale Calibration Card layout!

signal unit_changed(unit: String)
signal sub_mode_changed(sub_mode: String)
signal scale_calibrated(real_meters: float, unit: String)
signal scale_reset_requested()
signal scale_repick_requested()
signal scale_card_closed()
signal base_mode_requested(base_mode: int)
signal base_offset_changed(base_offset: float, commit_undo: bool)
signal noise_filter_toggled(enabled: bool)
signal reset_peak_requested()
signal viz_mode_changed(viz_mode: int)
signal viz_xray_opacity_changed(alpha: float)
signal smart_snap_requested()
signal close_polygon_requested()
signal clear_requested()
signal pin_requested()
signal pinned_item_removed(pin_id: int)
signal clear_all_pins_requested()

var _i18n: I18nManager
var current_unit: String = "m"
var sub_mode: String = "area" # "area" | "volume"
var scale_factor: float = 1.0
var scale_calibrated_flag: bool = false
var base_mode: int = 0 # 0=Fit, 1=Lowest, 2=Horizontal, 3=3Point
var picking_base_pts: bool = false
var base_offset: float = 0.0
var noise_filter: bool = true
var has_manual_peak: bool = false
var snapped: bool = false
var viz_mode: int = 0 # 0=Standard, 1=Translucent, 2=Heatmap, 3=GridCompare
var viz_xray_opacity: float = 0.30
var pinned_items: Array[Dictionary] = []

var _last_report: Dictionary = {}
var _last_report_text: String = ""
var _calib_raw_dist: float = 0.0
var _is_calib_mode: bool = false
var _copied_flash_until: int = 0

var _root_vb: VBoxContainer
var _dragging: bool = false
var _drag_offset: Vector2 = Vector2.ZERO

func _ready() -> void:
	custom_minimum_size = Vector2(312, 0)
	mouse_filter = Control.MOUSE_FILTER_STOP
	add_theme_stylebox_override("panel", ThemeManager.make_box(Color(0.086, 0.098, 0.122, 0.95), Color(1.0, 1.0, 1.0, 0.14), 1, 14, 10, 8, 18))
	visible = false
	_root_vb = VBoxContainer.new()
	_root_vb.add_theme_constant_override("separation", 8)
	add_child(_root_vb)

func set_i18n(mgr: I18nManager) -> void:
	_i18n = mgr
	if visible and _root_vb != null:
		if _is_calib_mode:
			_rebuild_calib_ui()
		else:
			_rebuild_measure_ui()

func _is_zh() -> bool:
	return _i18n == null or _i18n.current_lang == "zh-CN"

func set_sub_mode(m: String) -> void:
	var next := "volume" if m == "volume" else "area"
	if sub_mode == next:
		return
	sub_mode = next
	sub_mode_changed.emit(sub_mode)
	if visible and not _is_calib_mode:
		_rebuild_measure_ui()

func show_calibration_mode(raw_dist: float) -> void:
	_is_calib_mode = true
	_calib_raw_dist = raw_dist
	add_theme_stylebox_override("panel", ThemeManager.make_box(Color(0.086, 0.098, 0.122, 0.96), Color(0.22, 0.74, 0.97, 0.45), 1, 14, 10, 8, 18))
	visible = true
	_rebuild_calib_ui()
	size = Vector2(304, 0)
	call_deferred("reset_size")

func show_measurement_result(report: Dictionary) -> void:
	_is_calib_mode = false
	_last_report = report.duplicate(true)
	add_theme_stylebox_override("panel", ThemeManager.make_box(Color(0.086, 0.098, 0.122, 0.95), Color(1.0, 1.0, 1.0, 0.14), 1, 14, 10, 8, 18))
	visible = true
	_rebuild_measure_ui()
	size = Vector2(312, 0)
	call_deferred("reset_size")

func _clear_body() -> void:
	for c in _root_vb.get_children():
		_root_vb.remove_child(c)
		c.queue_free()

static func format_length_static(raw_len: float, factor: float, unit: String) -> String:
	var mul := 1.0 if unit == "m" else (100.0 if unit == "cm" else 1000.0)
	var dec := 3 if unit == "m" else (2 if unit == "cm" else 1)
	return "%.*f %s" % [dec, raw_len * factor * mul, unit]

static func format_area_static(raw_area: float, factor: float, unit: String) -> String:
	var mul := 1.0 if unit == "m" else (1e4 if unit == "cm" else 1e6)
	var dec := 3 if unit == "m" else (1 if unit == "cm" else 0)
	return "%.*f %s²" % [dec, raw_area * factor * factor * mul, unit]

static func format_volume_static(raw_vol: float, factor: float, unit: String) -> String:
	var mul := 1.0 if unit == "m" else (1e6 if unit == "cm" else 1e9)
	var dec := 3 if unit == "m" else (1 if unit == "cm" else 0)
	return "%.*f %s³" % [dec, raw_vol * factor * factor * factor * mul, unit]

func _fmt_len_meters(v_m: float) -> String:
	return format_length_static(v_m, 1.0, current_unit)

func _fmt_area_m2(v_m2: float) -> String:
	return format_area_static(v_m2, 1.0, current_unit)

func _fmt_vol_m3(v_m3: float) -> String:
	return format_volume_static(v_m3, 1.0, current_unit)

func _rebuild_calib_ui() -> void:
	_clear_body()
	var hdr := _make_drag_header("比例尺校准" if _is_zh() else "Scale Calibration")
	var xbtn := Button.new()
	xbtn.text = "✕"
	xbtn.focus_mode = Control.FOCUS_NONE
	ThemeManager.style_subtle_icon_btn(xbtn)
	xbtn.pressed.connect(func():
		visible = false
		scale_card_closed.emit()
	)
	hdr.add_child(xbtn)
	_root_vb.add_child(hdr)

	var mul := 1.0 if current_unit == "m" else (100.0 if current_unit == "cm" else 1000.0)
	var cur_scaled := _calib_raw_dist * scale_factor * mul
	var meta := Label.new()
	if scale_calibrated_flag:
		meta.text = ("虚拟间距 %.4f u · 当前换算 %.2f %s" % [_calib_raw_dist, cur_scaled, current_unit]) if _is_zh() else ("Virtual %.4f u · Current %.2f %s" % [_calib_raw_dist, cur_scaled, current_unit])
	else:
		meta.text = ("虚拟间距 %.4f u" % _calib_raw_dist) if _is_zh() else ("Virtual dist %.4f u" % _calib_raw_dist)
	meta.add_theme_font_size_override("font_size", 11)
	meta.add_theme_color_override("font_color", Color("#7dd3fc"))
	_root_vb.add_child(meta)

	var in_row := HBoxContainer.new()
	in_row.add_theme_constant_override("separation", 6)
	var df := DragFloatField.new()
	df.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	df.custom_minimum_size = Vector2(0, 32)
	var step_v := 0.05 if current_unit == "m" else (1.0 if current_unit == "cm" else 5.0)
	var dec_v := 3 if current_unit == "m" else (2 if current_unit == "cm" else 1)
	df.setup("真实" if _is_zh() else "Real", maxf(0.001, cur_scaled), 0.001, 100000.0, step_v, maxf(0.001, cur_scaled), dec_v)
	df.tooltip_text = "左右拖拽或点击输入两点间的真实物理长度" if _is_zh() else "Drag or click to enter real physical distance between the 2 points"
	var uopt := StudioDropdown.new()
	uopt.pill_radius = 8
	uopt.control_font_size = 12
	uopt.row_height = 28
	uopt.custom_minimum_size = Vector2(68, 32)
	for u in ["m", "cm", "mm"]:
		uopt.add_item(u)
	uopt.selected = maxi(0, ["m", "cm", "mm"].find(current_unit))
	in_row.add_child(df)
	in_row.add_child(uopt)
	_root_vb.add_child(in_row)

	var note := Label.new()
	note.text = "非破坏性校准：仅更新全局测量比例系数，不修改底层高斯球数据。" if _is_zh() else "Non-destructive: updates global scale factor only."
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.custom_minimum_size = Vector2(280, 0)
	note.add_theme_font_size_override("font_size", 10)
	note.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
	_root_vb.add_child(note)

	var act := HBoxContainer.new()
	act.add_theme_constant_override("separation", 6)
	act.alignment = BoxContainer.ALIGNMENT_END
	var rep := Button.new()
	rep.text = "重新选点" if _is_zh() else "Repick"
	rep.focus_mode = Control.FOCUS_NONE
	ThemeManager.style_ctx_btn(rep, false, 7, 10, 4)
	rep.pressed.connect(func(): scale_repick_requested.emit())
	var ok := Button.new()
	ok.text = "确认校准" if _is_zh() else "Confirm"
	ok.focus_mode = Control.FOCUS_NONE
	ThemeManager.style_primary_pill(ok, false)
	var do_ok := func():
		var v := df.value
		var u: String = ["m", "cm", "mm"][clampi(uopt.selected, 0, 2)]
		var meters := v if u == "m" else (v * 0.01 if u == "cm" else v * 0.001)
		if meters > 1e-6:
			current_unit = u
			scale_calibrated.emit(meters, u)
	ok.pressed.connect(do_ok)
	df.value_committed.connect(func(_v): do_ok.call())
	act.add_child(rep)
	act.add_child(ok)
	_root_vb.add_child(act)

func _rebuild_measure_ui() -> void:
	_clear_body()
	var mode := String(_last_report.get("mode", "empty"))
	var pt_cnt := int(_last_report.get("point_count", 0))
	var can_act := (pt_cnt >= 2 or mode in ["two_point", "polyline", "pile"])

	# ---- Header: Ruler icon + 智能测量 | [m][cm][mm] | [复制] [钉住] [清空] ----
	var hdr := _make_drag_header("智能测量" if _is_zh() else "Smart Measure")

	var u_box := PanelContainer.new()
	u_box.add_theme_stylebox_override("panel", ThemeManager.make_box(Color("#11141b"), ThemeManager.COL_BORDER, 1, 6, 2, 2))
	var u_hb := HBoxContainer.new()
	u_hb.add_theme_constant_override("separation", 2)
	u_box.add_child(u_hb)
	for uu in ["m", "cm", "mm"]:
		var ub := Button.new()
		ub.text = uu
		ub.focus_mode = Control.FOCUS_NONE
		ub.add_theme_font_size_override("font_size", 10)
		var is_u: bool = (current_unit == String(uu))
		if is_u:
			ub.add_theme_stylebox_override("normal", ThemeManager.make_box(ThemeManager.COL_ACCENT, ThemeManager.COL_ACCENT, 0, 4, 6, 1))
			ub.add_theme_stylebox_override("hover", ThemeManager.make_box(ThemeManager.COL_ACCENT, ThemeManager.COL_ACCENT, 0, 4, 6, 1))
			ub.add_theme_color_override("font_color", Color.WHITE)
		else:
			ub.add_theme_stylebox_override("normal", ThemeManager.make_box(Color.TRANSPARENT, Color.TRANSPARENT, 0, 4, 5, 1))
			ub.add_theme_stylebox_override("hover", ThemeManager.make_box(Color(1, 1, 1, 0.08), Color.TRANSPARENT, 0, 4, 5, 1))
			ub.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
		var u_val: String = uu
		ub.pressed.connect(func():
			if current_unit != u_val:
				current_unit = u_val
				unit_changed.emit(u_val)
				_rebuild_measure_ui()
		)
		u_hb.add_child(ub)
	hdr.add_child(u_box)

	if can_act:
		var cp := Button.new()
		var flashed := Time.get_ticks_msec() < _copied_flash_until
		cp.text = ("已复制" if _is_zh() else "Copied") if flashed else ("复制" if _is_zh() else "Copy")
		cp.focus_mode = Control.FOCUS_NONE
		ThemeManager.style_micro_btn(cp)
		cp.pressed.connect(func():
			if not _last_report_text.is_empty():
				DisplayServer.clipboard_set(_last_report_text)
				_copied_flash_until = Time.get_ticks_msec() + 1400
				_rebuild_measure_ui()
		)
		var pin := Button.new()
		pin.text = "钉住" if _is_zh() else "Pin"
		pin.focus_mode = Control.FOCUS_NONE
		ThemeManager.style_ctx_btn(pin, true, 5, 6, 2)
		pin.add_theme_font_size_override("font_size", 10)
		pin.pressed.connect(func(): pin_requested.emit())
		hdr.add_child(cp)
		hdr.add_child(pin)

	if pt_cnt > 0:
		var clr := Button.new()
		clr.text = "清空" if _is_zh() else "Clear"
		clr.focus_mode = Control.FOCUS_NONE
		ThemeManager.style_micro_btn(clr)
		clr.pressed.connect(func(): clear_requested.emit())
		hdr.add_child(clr)
	_root_vb.add_child(hdr)

	var lines := PackedStringArray()
	if scale_calibrated_flag:
		lines.append("[比例尺已校准: 1u = %.4f m · 单位 %s]" % [scale_factor, current_unit])

	# ---- Body by Measurement Mode ----
	if mode == "two_point":
		var d := float(_last_report.get("distance", 0.0))
		var hz := float(_last_report.get("horizontal", 0.0))
		var dh := float(_last_report.get("delta_y", 0.0))
		var slp := float(_last_report.get("slope_deg", 0.0))
		var spct_str := ("%.1f%%" % (tan(deg_to_rad(slp)) * 100.0)) if hz > 1e-5 else "∞"
		var dh_str := ("+" if dh >= 0.0 else "") + _fmt_len_meters(dh)
		lines.append("直线距离: %s" % _fmt_len_meters(d))
		lines.append("水平距离: %s" % _fmt_len_meters(hz))
		lines.append("垂直高差 (ΔH): %s" % dh_str)
		lines.append("坡度: %.1f° (%s)" % [slp, spct_str])

		var tag_row := HBoxContainer.new()
		tag_row.add_theme_constant_override("separation", 6)
		tag_row.add_child(_make_badge("两点测距" if _is_zh() else "2-Point Distance", Color(0.23, 0.51, 0.96, 0.18), Color(0.23, 0.51, 0.96, 0.42), Color("#93c5fd")))
		var sp := Control.new(); sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL; tag_row.add_child(sp)
		if scale_calibrated_flag:
			tag_row.add_child(_make_badge(("已校准 ×%.3f" % scale_factor) if _is_zh() else ("Calib ×%.3f" % scale_factor), Color(0.055, 0.647, 0.914, 0.16), Color(0.22, 0.74, 0.97, 0.40), Color("#7dd3fc")))
		_root_vb.add_child(tag_row)

		var grid := _make_kv_grid()
		grid.add_child(_make_kv_tile("直线距离" if _is_zh() else "Straight Distance", _fmt_len_meters(d), true))
		grid.add_child(_make_kv_tile("水平距离" if _is_zh() else "Horizontal", _fmt_len_meters(hz), false))
		grid.add_child(_make_kv_tile("垂直高差 ΔH" if _is_zh() else "Height ΔH", dh_str, false))
		grid.add_child(_make_kv_tile("坡度" if _is_zh() else "Slope", "%.1f° (%s)" % [slp, spct_str], false))
		_root_vb.add_child(grid)

	elif mode == "polyline":
		var tl := float(_last_report.get("length", 0.0))
		var segs: PackedFloat32Array = _last_report.get("segments", PackedFloat32Array())
		lines.append("折线总长 (%d 段): %s" % [maxi(0, pt_cnt - 1), _fmt_len_meters(tl)])
		for i in segs.size():
			lines.append("  第 %d 段: %s" % [i + 1, _fmt_len_meters(segs[i])])

		var tag_row := HBoxContainer.new()
		tag_row.add_theme_constant_override("separation", 6)
		tag_row.add_child(_make_badge(("折线测量 · %d 点" % pt_cnt) if _is_zh() else ("Polyline · %d pts" % pt_cnt), Color(0.23, 0.51, 0.96, 0.18), Color(0.23, 0.51, 0.96, 0.42), Color("#93c5fd")))
		var sp := Control.new(); sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL; tag_row.add_child(sp)
		var cls := Button.new()
		cls.text = "闭合多边形" if _is_zh() else "Close Polygon"
		cls.focus_mode = Control.FOCUS_NONE
		ThemeManager.style_primary_pill(cls, false)
		cls.add_theme_font_size_override("font_size", 11)
		cls.pressed.connect(func(): close_polygon_requested.emit())
		tag_row.add_child(cls)
		_root_vb.add_child(tag_row)

		_root_vb.add_child(_make_kv_tile("折线总长度" if _is_zh() else "Total Length", _fmt_len_meters(tl), true, 14))

		if segs.size() > 0:
			var sc := ScrollContainer.new()
			sc.custom_minimum_size = Vector2(0, minf(110.0, float(segs.size()) * 24.0 + 4.0))
			sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
			var svb := VBoxContainer.new()
			svb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			svb.add_theme_constant_override("separation", 3)
			for i in segs.size():
				var row_p := PanelContainer.new()
				row_p.add_theme_stylebox_override("panel", ThemeManager.make_box(Color(1, 1, 1, 0.03), Color.TRANSPARENT, 0, 5, 7, 3))
				var rhb := HBoxContainer.new()
				var rl := Label.new()
				rl.text = ("第 %d 段" % (i + 1)) if _is_zh() else ("Seg %d" % (i + 1))
				rl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				rl.add_theme_font_size_override("font_size", 11)
				rl.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
				var rv := Label.new()
				rv.text = _fmt_len_meters(segs[i])
				rv.add_theme_font_size_override("font_size", 11)
				rv.add_theme_color_override("font_color", Color("#e2e8f0"))
				rhb.add_child(rl)
				rhb.add_child(rv)
				row_p.add_child(rhb)
				svb.add_child(row_p)
			sc.add_child(svb)
			_root_vb.add_child(sc)

	elif mode == "pile":
		# Big 2-column segmented mode tabs: [ 面积模式 ] [ 堆体模式 ]
		var tab_panel := PanelContainer.new()
		tab_panel.add_theme_stylebox_override("panel", ThemeManager.make_box(Color("#11141b"), ThemeManager.COL_BORDER, 1, 9, 3, 3))
		var tab_hb := HBoxContainer.new()
		tab_hb.add_theme_constant_override("separation", 4)
		tab_panel.add_child(tab_hb)
		for pair in [["area", "面积模式" if _is_zh() else "Area Mode"], ["volume", "堆体模式" if _is_zh() else "Pile Mode"]]:
			var tb := Button.new()
			tb.text = pair[1]
			tb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			tb.custom_minimum_size = Vector2(0, 28)
			tb.focus_mode = Control.FOCUS_NONE
			tb.add_theme_font_size_override("font_size", 12)
			var is_t: bool = (sub_mode == String(pair[0]))
			if is_t:
				ThemeManager.style_primary_pill(tb, false)
			else:
				tb.add_theme_stylebox_override("normal", ThemeManager.make_box(Color.TRANSPARENT, Color.TRANSPARENT, 0, 7, 8, 4))
				tb.add_theme_stylebox_override("hover", ThemeManager.make_box(Color(1, 1, 1, 0.06), Color.TRANSPARENT, 0, 7, 8, 4))
				tb.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
			var mode_s: String = pair[0]
			tb.pressed.connect(func(): set_sub_mode(mode_s))
			tab_hb.add_child(tb)
		_root_vb.add_child(tab_panel)

		var vol := float(_last_report.get("volume", 0.0))
		var b_area := float(_last_report.get("base_area", 0.0))
		var s_area := float(_last_report.get("surface_area", b_area))
		var f_area := float(_last_report.get("fitted_area", b_area))
		var perim := float(_last_report.get("perimeter", 0.0))
		var max_h := float(_last_report.get("max_height", 0.0))
		var mean_h := float(_last_report.get("mean_height", 0.0))

		if sub_mode == "area":
			lines.append("【面积测量结果】")
			lines.append("水平投影面积: %s" % _fmt_area_m2(b_area))
			lines.append("表面展开面积: %s" % _fmt_area_m2(s_area))
			lines.append("拟合平面面积: %s" % _fmt_area_m2(f_area))
			lines.append("闭合周长: %s" % _fmt_len_meters(perim))
			var grid := _make_kv_grid()
			grid.add_child(_make_kv_tile("水平投影面积" if _is_zh() else "Projected Area", _fmt_area_m2(b_area), true))
			grid.add_child(_make_kv_tile("表面展开面积" if _is_zh() else "Surface Area", _fmt_area_m2(s_area), true))
			grid.add_child(_make_kv_tile("拟合平面面积" if _is_zh() else "Fitted Plane Area", _fmt_area_m2(f_area), false))
			grid.add_child(_make_kv_tile("闭合周长" if _is_zh() else "Perimeter", _fmt_len_meters(perim), false))
			_root_vb.add_child(grid)
			_add_smart_snap_row(pt_cnt)
		else:
			lines.append("【堆体测量结果】")
			lines.append("估算体积: %s" % _fmt_vol_m3(vol))
			lines.append("最大高度: %s" % _fmt_len_meters(max_h))
			lines.append("平均高度: %s" % _fmt_len_meters(mean_h))
			lines.append("底面投影面积: %s" % _fmt_area_m2(b_area))
			lines.append("闭合周长: %s" % _fmt_len_meters(perim))
			# Hero Full-Width Volume Tile
			_root_vb.add_child(_make_kv_tile("估算堆体体积" if _is_zh() else "Estimated Pile Volume", _fmt_vol_m3(vol), true, 15))
			var grid := _make_kv_grid()
			var max_h_lbl := ("最大高度 (手动)" if has_manual_peak else "最大高度") if _is_zh() else ("Max H (Manual)" if has_manual_peak else "Max Height")
			grid.add_child(_make_kv_tile(max_h_lbl, _fmt_len_meters(max_h), false))
			grid.add_child(_make_kv_tile("平均高度" if _is_zh() else "Mean Height", _fmt_len_meters(mean_h), false))
			grid.add_child(_make_kv_tile("底面投影面积" if _is_zh() else "Base Area", _fmt_area_m2(b_area), false))
			grid.add_child(_make_kv_tile("闭合周长" if _is_zh() else "Perimeter", _fmt_len_meters(perim), false))
			_root_vb.add_child(grid)
			_add_smart_snap_row(pt_cnt)

			# Section 1: 基准底面 + 偏移 + 4-Column Chip Row (1:1 V1.9!)
			_root_vb.add_child(HSeparator.new())
			var b_hdr := HBoxContainer.new()
			var b_lbl := Label.new()
			b_lbl.text = "基准底面（拖拽青色菱形升降）" if _is_zh() else "Base Plane (Drag teal diamond)"
			b_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			b_lbl.add_theme_font_size_override("font_size", 10)
			b_lbl.add_theme_color_override("font_color", Color("#cbd5e1"))
			var off_f := DragFloatField.new()
			var u_mul := 1.0 if current_unit == "m" else (100.0 if current_unit == "cm" else 1000.0)
			var disp_off := base_offset * scale_factor * u_mul
			var dec := 3 if current_unit == "m" else (2 if current_unit == "cm" else 1)
			off_f.setup("偏移" if _is_zh() else "Off", disp_off, -50.0 * u_mul, 50.0 * u_mul, 0.01 * u_mul, 0.0, dec, " " + current_unit)
			off_f.custom_minimum_size = Vector2(98, 20)
			off_f.value_changed.connect(func(v):
				base_offset = float(v) / maxf(1e-6, scale_factor * u_mul)
				base_offset_changed.emit(base_offset, false)
			)
			off_f.value_committed.connect(func(v):
				base_offset = float(v) / maxf(1e-6, scale_factor * u_mul)
				base_offset_changed.emit(base_offset, true)
			)
			b_hdr.add_child(b_lbl)
			b_hdr.add_child(off_f)
			_root_vb.add_child(b_hdr)

			var b_grid := GridContainer.new()
			b_grid.columns = 4
			b_grid.add_theme_constant_override("h_separation", 4)
			b_grid.add_theme_constant_override("v_separation", 4)
			var b_names := ["拟合底面", "贴合最低点", "水平面", "3点重定"] if _is_zh() else ["Fit", "Lowest", "Horiz", "3-Pt"]
			for i in 4:
				var cb := Button.new()
				cb.text = b_names[i]
				cb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				cb.focus_mode = Control.FOCUS_NONE
				cb.add_theme_font_size_override("font_size", 10)
				var is_act := (i == 3 and picking_base_pts) or (not picking_base_pts and base_mode == i)
				ThemeManager.style_ctx_btn(cb, is_act, 6, 4, 4)
				var bi: int = i
				cb.pressed.connect(func(): base_mode_requested.emit(bi))
				b_grid.add_child(cb)
			_root_vb.add_child(b_grid)

			# Section 2: 最高点标杆 + 恢复自动 link + 过滤浮空噪点 checkbox
			_root_vb.add_child(HSeparator.new())
			var p_hdr := HBoxContainer.new()
			var p_lbl := Label.new()
			p_lbl.text = "最高点标杆（拖拽顶部黄球修正）" if _is_zh() else "Peak Pole (Drag top yellow sphere)"
			p_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			p_lbl.add_theme_font_size_override("font_size", 10)
			p_lbl.add_theme_color_override("font_color", Color("#cbd5e1"))
			p_hdr.add_child(p_lbl)
			if has_manual_peak:
				var rpk := Button.new()
				rpk.text = "恢复自动" if _is_zh() else "Reset Auto"
				rpk.focus_mode = Control.FOCUS_NONE
				rpk.add_theme_font_size_override("font_size", 10)
				rpk.add_theme_color_override("font_color", Color("#fdba74"))
				rpk.add_theme_stylebox_override("normal", ThemeManager.make_box(Color.TRANSPARENT, Color.TRANSPARENT, 0, 4, 5, 1))
				rpk.add_theme_stylebox_override("hover", ThemeManager.make_box(Color(0.976, 0.451, 0.086, 0.16), Color.TRANSPARENT, 0, 4, 5, 1))
				rpk.pressed.connect(func(): reset_peak_requested.emit())
				p_hdr.add_child(rpk)
			_root_vb.add_child(p_hdr)

			var nchk := CheckBox.new()
			nchk.text = "过滤浮空噪点（忽略稀疏半透明飞点）" if _is_zh() else "Filter sparse semi-transparent floaters"
			nchk.button_pressed = noise_filter
			nchk.focus_mode = Control.FOCUS_NONE
			nchk.add_theme_font_size_override("font_size", 11)
			nchk.toggled.connect(func(on):
				noise_filter = on
				noise_filter_toggled.emit(on)
			)
			_root_vb.add_child(nchk)

			# Section 3: 堆体检查视图 + 4-Column Chip Row (1:1 V1.9!)
			_root_vb.add_child(HSeparator.new())
			var v_lbl := Label.new()
			v_lbl.text = "堆体检查视图（Esc 恢复标准）" if _is_zh() else "Pile Inspection View (Esc resets)"
			v_lbl.add_theme_font_size_override("font_size", 10)
			v_lbl.add_theme_color_override("font_color", Color("#cbd5e1"))
			_root_vb.add_child(v_lbl)
			var v_grid := GridContainer.new()
			v_grid.columns = 4
			v_grid.add_theme_constant_override("h_separation", 4)
			v_grid.add_theme_constant_override("v_separation", 4)
			var v_names := ["标准", "半透明透视", "高度热力图", "网格对比"] if _is_zh() else ["Std", "X-Ray", "Heatmap", "Grid"]
			var v_tips := [
				"标准实体显示",
				"半透明 X 光透视堆体内部底面",
				"按距基准底面高度渲染蓝→红热力图",
				"淡化内部点云并高亮 2.5D 表面网格与基准底面，核验贴合度",
			]
			for i in 4:
				var vb := Button.new()
				vb.text = v_names[i]
				vb.tooltip_text = v_tips[i]
				vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				vb.focus_mode = Control.FOCUS_NONE
				vb.add_theme_font_size_override("font_size", 10)
				ThemeManager.style_ctx_btn(vb, viz_mode == i, 6, 3, 4)
				var vi: int = i
				vb.pressed.connect(func():
					viz_mode = vi
					viz_mode_changed.emit(vi)
					_rebuild_measure_ui()
				)
				v_grid.add_child(vb)
			_root_vb.add_child(v_grid)
			if viz_mode == 1:
				var xr_row := HBoxContainer.new()
				xr_row.add_theme_constant_override("separation", 6)
				var xr_lbl := Label.new()
				xr_lbl.text = "透视透明度" if _is_zh() else "X-Ray Alpha"
				xr_lbl.add_theme_font_size_override("font_size", 10)
				xr_lbl.add_theme_color_override("font_color", Color("#94a3b8"))
				var xr_sl := ClickableSlider.new()
				xr_sl.set_i18n(_i18n)
				xr_sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				xr_sl.setup(viz_xray_opacity, 0.05, 0.85, 0.01, 0.30, 0, "%", 100.0, 0.0, 36.0)
				xr_sl.tooltip_text = "调节半透明 X 光视图下的点云透明度（Esc 恢复标准视图）" if _is_zh() else "Adjust translucent X-Ray opacity (Esc restores standard view)"
				xr_sl.value_changed.connect(func(v):
					viz_xray_opacity = v
					viz_xray_opacity_changed.emit(v)
				)
				xr_row.add_child(xr_lbl)
				xr_row.add_child(xr_sl)
				_root_vb.add_child(xr_row)
	else:
		var emp := Label.new()
		emp.text = "点击实体表面继续打点测量；已钉住结果保留在下方。" if _is_zh() else "Click surface points to measure; pinned results stay below."
		emp.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		emp.custom_minimum_size = Vector2(284, 0)
		emp.add_theme_font_size_override("font_size", 11)
		emp.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
		_root_vb.add_child(emp)

	# Pinned items box (exact V1.9 purple rows + dynamic scale/unit conversion!)
	if not pinned_items.is_empty():
		_root_vb.add_child(HSeparator.new())
		var ph := HBoxContainer.new()
		var pl := Label.new()
		pl.text = ("已钉住测量 (%d)" % pinned_items.size()) if _is_zh() else ("Pinned (%d)" % pinned_items.size())
		pl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		pl.add_theme_font_size_override("font_size", 10)
		pl.add_theme_color_override("font_color", Color("#cbd5e1"))
		var pclr := Button.new()
		pclr.text = "全部清除" if _is_zh() else "Clear All"
		pclr.focus_mode = Control.FOCUS_NONE
		pclr.add_theme_font_size_override("font_size", 10)
		pclr.add_theme_color_override("font_color", Color("#fdba74"))
		pclr.add_theme_stylebox_override("normal", ThemeManager.make_box(Color.TRANSPARENT, Color.TRANSPARENT, 0, 4, 5, 1))
		pclr.add_theme_stylebox_override("hover", ThemeManager.make_box(Color(0.976, 0.451, 0.086, 0.15), Color.TRANSPARENT, 0, 4, 5, 1))
		pclr.pressed.connect(func(): clear_all_pins_requested.emit())
		ph.add_child(pl)
		ph.add_child(pclr)
		_root_vb.add_child(ph)

		for it in pinned_items:
			var row_box := PanelContainer.new()
			row_box.add_theme_stylebox_override("panel", ThemeManager.make_box(Color(0.655, 0.545, 0.980, 0.10), Color(0.655, 0.545, 0.980, 0.28), 1, 6, 7, 4))
			var pr := HBoxContainer.new()
			pr.add_theme_constant_override("separation", 6)
			var nm := Label.new()
			nm.text = "📌 " + String(it.get("name", "M"))
			nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			nm.clip_text = true
			nm.add_theme_font_size_override("font_size", 11)
			nm.add_theme_color_override("font_color", Color("#e9d5ff"))
			var vl := Label.new()
			vl.text = format_pinned_value(it, scale_factor, current_unit)
			vl.add_theme_font_size_override("font_size", 11)
			vl.add_theme_color_override("font_color", Color("#f8fafc"))
			var xb := Button.new()
			xb.text = "✕"
			xb.focus_mode = Control.FOCUS_NONE
			ThemeManager.style_subtle_icon_btn(xb)
			var pid: int = int(it.get("id", -1))
			xb.pressed.connect(func(): pinned_item_removed.emit(pid))
			pr.add_child(nm)
			pr.add_child(vl)
			pr.add_child(xb)
			row_box.add_child(pr)
			_root_vb.add_child(row_box)

	_last_report_text = "\n".join(lines)

static func format_pinned_value(it: Dictionary, factor: float, unit: String) -> String:
	var kind := String(it.get("kind", "distance"))
	var raw_val := float(it.get("raw_primary", 0.0))
	if kind == "area":
		return format_area_static(raw_val, factor, unit)
	if kind == "volume":
		return format_volume_static(raw_val, factor, unit)
	return format_length_static(raw_val, factor, unit)

func _add_smart_snap_row(pt_cnt: int) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var snap_b := Button.new()
	snap_b.text = ("✦ 再次智能贴边" if snapped else "✦ 一键智能贴边") if _is_zh() else ("✦ Re-Snap Edge" if snapped else "✦ Smart Snap Edge")
	snap_b.focus_mode = Control.FOCUS_NONE
	snap_b.add_theme_font_size_override("font_size", 11)
	if snapped:
		snap_b.add_theme_stylebox_override("normal", ThemeManager.make_box(Color(0.078, 0.722, 0.651, 0.20), Color(0.176, 0.831, 0.749, 0.52), 1, 7, 10, 5))
		snap_b.add_theme_stylebox_override("hover", ThemeManager.make_box(Color(0.078, 0.722, 0.651, 0.32), Color(0.176, 0.831, 0.749, 0.72), 1, 7, 10, 5))
		snap_b.add_theme_color_override("font_color", Color("#99f6e4"))
	else:
		ThemeManager.style_cyan_pill(snap_b)
	snap_b.pressed.connect(func(): smart_snap_requested.emit())
	var cap := Label.new()
	cap.text = ("%d 顶点 · 可拖拽微调 · Ctrl+Z 撤回" % pt_cnt) if _is_zh() else ("%d pts · Drag to refine · Ctrl+Z" % pt_cnt)
	cap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cap.clip_text = true
	cap.add_theme_font_size_override("font_size", 10)
	cap.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
	row.add_child(snap_b)
	row.add_child(cap)
	_root_vb.add_child(row)

func _make_badge(txt: String, bg: Color, bd: Color, fg: Color) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", ThemeManager.make_box(bg, bd, 1, 5, 7, 2))
	var l := Label.new()
	l.text = txt
	l.add_theme_font_size_override("font_size", 10)
	l.add_theme_color_override("font_color", fg)
	p.add_child(l)
	return p

func _make_kv_grid() -> GridContainer:
	var g := GridContainer.new()
	g.columns = 2
	g.add_theme_constant_override("h_separation", 6)
	g.add_theme_constant_override("v_separation", 6)
	return g

func _make_kv_tile(label_s: String, val_s: String, highlight: bool, val_font_sz: int = 13) -> PanelContainer:
	var p := PanelContainer.new()
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var bg := Color(0.976, 0.451, 0.086, 0.11) if highlight else Color(0.067, 0.078, 0.102, 0.88)
	var bd := Color(0.976, 0.451, 0.086, 0.38) if highlight else Color(1, 1, 1, 0.08)
	p.add_theme_stylebox_override("panel", ThemeManager.make_box(bg, bd, 1, 7, 8, 6))
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 2)
	var l := Label.new()
	l.text = label_s
	l.add_theme_font_size_override("font_size", 10)
	l.add_theme_color_override("font_color", Color("#94a3b8"))
	var v := Label.new()
	v.text = val_s
	v.add_theme_font_size_override("font_size", val_font_sz)
	v.add_theme_color_override("font_color", Color("#fed7aa") if highlight else Color("#f8fafc"))
	vb.add_child(l)
	vb.add_child(v)
	p.add_child(vb)
	return p

func _make_drag_header(title_s: String) -> HBoxContainer:
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 5)
	top.mouse_filter = Control.MOUSE_FILTER_STOP
	top.mouse_default_cursor_shape = Control.CURSOR_MOVE
	top.gui_input.connect(_on_header_drag)
	var ico := TextureRect.new()
	ico.texture = EditorIcons.get_icon("measure", 14)
	ico.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	ico.modulate = Color("#fdba74")
	ico.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ttl := Label.new()
	ttl.text = title_s
	ttl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ttl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ttl.add_theme_font_size_override("font_size", 12)
	top.add_child(ico)
	top.add_child(ttl)
	return top

func _on_header_drag(ev: InputEvent) -> void:
	if ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_LEFT:
		_dragging = ev.pressed
		if _dragging:
			_drag_offset = get_global_mouse_position() - global_position
	elif ev is InputEventMouseMotion and _dragging:
		var p := get_parent() as Control
		var np := get_global_mouse_position() - _drag_offset
		if p != null:
			var loc := np - p.global_position
			position = Vector2(clampf(loc.x, 8.0, maxf(8.0, p.size.x - size.x - 8.0)), clampf(loc.y, 8.0, maxf(8.0, p.size.y - size.y - 8.0)))
