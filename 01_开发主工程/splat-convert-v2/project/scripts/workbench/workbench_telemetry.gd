class_name WorkbenchTelemetryBar
extends MarginContainer

## Row4_TelemetryBar (58px, 4 equal tiles: CPU / RAM / GPU / VRAM) +
## Non-focus-stealing TelemetryChartPopup (466x278, positioned upward above tile).
##
## Implements all finalized telemetry rules from design-tokens.json & component-spec.md:
## - 500ms live sampling fed by real SplatRDEngine.query_system_telemetry()
## - Mini sparklines (40-pt rolling window) NEVER lock; colored blue (idle) / orange (converting) per sample
## - Hover chart popup: locks origin at X = 0.12 (12%) once converting fills 88% of window,
##   uniformly compressing whole polyline [O..N-1] inside the plot area; on finish smoothly unlocks
##   over 650ms (easeOutCubic) back to rolling window, strictly clipped to plot rectangle.
## - Elapsed label bottom-right strictly concise seconds only (e.g. "30s").

const TELE_WIN_DEFAULT := 120 # Production 60s @ 0.5s; tests can lower via window_samples
const TELE_LOCK_X := 0.12
const MINI_SAMPLES := 40
const MAX_HISTORY := 4000

var window_samples: int = TELE_WIN_DEFAULT
var _theme: WorkbenchTheme
var _grid: GridContainer
var _tiles: Dictionary = {} # key -> {panel, icon, lbl, val, spark}
var _popup_layer: CanvasLayer
var _chart_pop: PanelContainer
var _chart_title: Label
var _chart_sub: Label
var _chart_legend_idle: Label
var _chart_legend_act: Label
var _chart_canvas: _TelePlotCanvas
var _kpi_cur: Label
var _kpi_peak: Label
var _kpi_avg: Label
var _kpi_cards: Array[PanelContainer] = []
var _kpi_title_lbls: Array[Label] = []

var _history: Array[Dictionary] = [] # {cpu, ram, gpu, vram, act}
var _ram_total_gb: float = 32.0
var _ram_used_gb: float = 12.0
var _vram_total_gb: float = 12.0
var _vram_used_gb: float = 2.4
var _gpu_name: String = "Vulkan GPU"
var _cpu_threads: int = 16

var _is_converting: bool = false
var _run_start_idx: int = -1
var _run_end_idx: int = -1
var _run_start_ms: int = 0
var _run_end_ms: int = 0
var _release_active: bool = false
var _release_from_o: float = 0.0
var _release_start_ms: int = 0
const RELEASE_DUR_MS := 650.0

var _hover_metric: String = ""
var _labels: Dictionary = {"mem": "内存", "vram": "显存"}


# ---- Custom mini sparkline canvas (40 pts, rolling, never locks) ----
class _MiniSpark extends Control:
	var metric_key: String = "cpu"
	var owner_bar: WorkbenchTelemetryBar

	func _init(k: String, bar: WorkbenchTelemetryBar) -> void:
		metric_key = k
		owner_bar = bar
		custom_minimum_size = Vector2(88, 26)
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		if owner_bar == null or owner_bar._theme == null:
			return
		var th := owner_bar._theme
		var hist := owner_bar._history
		var total := hist.size()
		if total < 2:
			return
		var n := mini(MINI_SAMPLES, total)
		var start_i := total - n
		var w := size.x
		var h := size.y
		var c_idle := th.c("chartIdle")
		var c_act := th.c("chartActive")
		for k in range(1, n):
			var a: Dictionary = hist[start_i + k - 1]
			var b: Dictionary = hist[start_i + k]
			var x0 := float(k - 1) / float(n - 1) * w
			var x1 := float(k) / float(n - 1) * w
			var y0 := h - (clampf(float(a[metric_key]), 0.0, 100.0) / 100.0) * (h - 4.0) - 2.0
			var y1 := h - (clampf(float(b[metric_key]), 0.0, 100.0) / 100.0) * (h - 4.0) - 2.0
			var col := c_act if bool(b["act"]) else c_idle
			var fill := col
			fill.a = 0.22
			draw_colored_polygon(PackedVector2Array([Vector2(x0, y0), Vector2(x1, y1), Vector2(x1, h), Vector2(x0, h)]), fill)
			draw_line(Vector2(x0, y0), Vector2(x1, y1), col, 1.6, true)


# ---- Large hover chart canvas (12% origin lock + uniform compression + 650ms unlock + strict plot clip) ----
class _TelePlotCanvas extends Control:
	var owner_bar: WorkbenchTelemetryBar
	var metric_key: String = "cpu"
	var _plot_inner: _PlotClipRegion

	class _PlotClipRegion extends Control:
		var owner_bar: WorkbenchTelemetryBar
		var metric_key: String = "cpu"
		var view_data: Dictionary = {}

		func _init(bar: WorkbenchTelemetryBar) -> void:
			owner_bar = bar
			clip_contents = true
			mouse_filter = Control.MOUSE_FILTER_IGNORE

		func _draw() -> void:
			if owner_bar == null or owner_bar._theme == null or view_data.is_empty():
				return
			var th := owner_bar._theme
			var hist := owner_bar._history
			var pts: Array = view_data.get("pts", [])
			var cw := size.x
			var ch := size.y
			if pts.size() < 2 or cw <= 2.0 or ch <= 2.0:
				return
			var c_idle := th.c("chartIdle")
			var c_act := th.c("chartActive")
			var prev_x := float(pts[0]["x"]) * cw
			var prev_y := ch * (1.0 - clampf(float(hist[int(pts[0]["i"])][metric_key]), 0.0, 100.0) / 100.0)
			for k in range(1, pts.size()):
				var p: Dictionary = pts[k]
				var idx := int(p["i"])
				var cur_x := float(p["x"]) * cw
				var cur_y := ch * (1.0 - clampf(float(hist[idx][metric_key]), 0.0, 100.0) / 100.0)
				var col := c_act if bool(hist[idx]["act"]) else c_idle
				var fill := col
				fill.a = 0.19
				draw_colored_polygon(PackedVector2Array([
					Vector2(prev_x, prev_y), Vector2(cur_x, cur_y),
					Vector2(cur_x, ch), Vector2(prev_x, ch)
				]), fill)
				draw_line(Vector2(prev_x, prev_y), Vector2(cur_x, cur_y), col, 2.0, true)
				prev_x = cur_x
				prev_y = cur_y

			# Vertical dashed markers (Start / End) inside clipped plot rect
			var sx = view_data.get("start_x", null)
			if sx != null:
				_draw_vmark(float(sx) * cw, c_act, "开始压缩")
			var ex = view_data.get("end_x", null)
			if ex != null:
				_draw_vmark(float(ex) * cw, c_idle, "结束")

		func _draw_vmark(x_pos: float, col: Color, lbl: String) -> void:
			var y := 0.0
			while y < size.y:
				draw_line(Vector2(x_pos, y), Vector2(x_pos, minf(size.y, y + 4.5)), col, 1.4, true)
				y += 8.0
			var fnt := WorkbenchTheme.get_sans_font()
			var lx := minf(size.x - 56.0, x_pos + 5.0)
			draw_string(fnt, Vector2(maxf(2.0, lx), 13.0), lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, col)

	func _init(bar: WorkbenchTelemetryBar) -> void:
		owner_bar = bar
		custom_minimum_size = Vector2(438, 138)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		_plot_inner = _PlotClipRegion.new(bar)
		add_child(_plot_inner)

	func sync_view(k: String, vd: Dictionary) -> void:
		metric_key = k
		_plot_inner.metric_key = k
		_plot_inner.view_data = vd
		var p_l := 36.0
		var p_r := 10.0
		var p_t := 12.0
		var p_b := 18.0
		_plot_inner.position = Vector2(p_l, p_t)
		_plot_inner.size = Vector2(maxf(10.0, size.x - p_l - p_r), maxf(10.0, size.y - p_t - p_b))
		queue_redraw()
		_plot_inner.queue_redraw()

	func _draw() -> void:
		if owner_bar == null or owner_bar._theme == null:
			return
		var th := owner_bar._theme
		var sb := th.make_flat(th.c("subCardBg"), th.c("border"), WorkbenchTheme.R_CONTROL, 1)
		draw_style_box(sb, Rect2(Vector2.ZERO, size))
		var p_l := 36.0
		var p_r := size.x - 10.0
		var p_t := 12.0
		var p_b := size.y - 18.0
		var ch := p_b - p_t
		var mono := WorkbenchTheme.get_mono_font()
		for pct in [0, 50, 100]:
			var yy := p_t + ch * (1.0 - float(pct) / 100.0)
			draw_line(Vector2(p_l, yy), Vector2(p_r, yy), th.c("chartGrid"), 1.0, true)
			var txt := "%d%%" % pct
			var tsz := mono.get_string_size(txt, HORIZONTAL_ALIGNMENT_RIGHT, -1, 10)
			draw_string(mono, Vector2(p_l - 6.0 - tsz.x, yy + 3.5), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, th.c("muted"))

		# Concise elapsed seconds bottom-right ONLY (e.g. "30s")
		var vd := _plot_inner.view_data
		var live := bool(vd.get("live", false))
		var elapsed_str := ""
		var elapsed_col := th.c("muted")
		if live and owner_bar._run_start_ms > 0:
			var sec := maxi(0, int(round(float(Time.get_ticks_msec() - owner_bar._run_start_ms) / 1000.0)))
			elapsed_str = "%ds" % sec
			elapsed_col = th.c("chartActive")
		elif owner_bar._run_end_idx >= 0 and owner_bar._run_end_ms >= owner_bar._run_start_ms:
			var sec := maxi(0, int(round(float(owner_bar._run_end_ms - owner_bar._run_start_ms) / 1000.0)))
			elapsed_str = "%ds" % sec
			elapsed_col = th.c("muted")
		if not elapsed_str.is_empty():
			var esz := mono.get_string_size(elapsed_str, HORIZONTAL_ALIGNMENT_RIGHT, -1, 11)
			draw_string(mono, Vector2(p_r - esz.x, size.y - 4.0), elapsed_str, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, elapsed_col)


func _init() -> void:
	custom_minimum_size = Vector2(0, 58)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("margin_left", 14)
	add_theme_constant_override("margin_right", 14)
	add_theme_constant_override("margin_top", 8)
	add_theme_constant_override("margin_bottom", 10)
	_cpu_threads = maxi(2, OS.get_processor_count())

	_grid = GridContainer.new()
	_grid.columns = 4
	_grid.add_theme_constant_override("h_separation", 10)
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_grid)

	var defs := [
		["cpu", "cpu", "CPU"],
		["ram", "memory", "内存"],
		["gpu", "gpu", "GPU"],
		["vram", "vram", "显存"],
	]
	for d in defs:
		var k: String = d[0]
		var ic: String = d[1]
		var lbl_txt: String = d[2]
		var tile := PanelContainer.new()
		tile.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tile.size_flags_vertical = Control.SIZE_EXPAND_FILL
		tile.mouse_filter = Control.MOUSE_FILTER_STOP
		var hb := HBoxContainer.new()
		hb.add_theme_constant_override("separation", 8)
		hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tile.add_child(hb)

		var ic_rect := TextureRect.new()
		ic_rect.custom_minimum_size = Vector2(15, 15)
		ic_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		ic_rect.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		ic_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hb.add_child(ic_rect)

		var lbl := Label.new()
		lbl.text = lbl_txt
		lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hb.add_child(lbl)

		var val_lbl := Label.new()
		val_lbl.text = "--"
		val_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		val_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hb.add_child(val_lbl)

		var sp := Control.new()
		sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sp.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hb.add_child(sp)

		var spark := _MiniSpark.new(k, self)
		hb.add_child(spark)

		tile.mouse_entered.connect(func(): show_chart_popup(k, tile))
		tile.mouse_exited.connect(func():
			if _hover_metric == k:
				hide_chart_popup()
		)
		_grid.add_child(tile)
		_tiles[k] = {"panel": tile, "icon": ic_rect, "icon_name": ic, "lbl": lbl, "val": val_lbl, "spark": spark, "hovered": false}

	# Seed clean initial rolling baseline so mini sparklines look alive on frame 1
	for i in 44:
		_history.append({
			"cpu": 10.0 + sin(float(i) * 0.25) * 2.5,
			"ram": 38.0 + sin(float(i) * 0.1) * 0.8,
			"gpu": 5.0 + cos(float(i) * 0.2) * 1.5,
			"vram": 18.0 + sin(float(i) * 0.12) * 0.6,
			"act": false,
		})

func _ready() -> void:
	_build_chart_popup()
	set_process(true)

func _build_chart_popup() -> void:
	if _popup_layer != null:
		return
	_popup_layer = CanvasLayer.new()
	_popup_layer.layer = 95
	add_child(_popup_layer)

	_chart_pop = PanelContainer.new()
	_chart_pop.visible = false
	_chart_pop.custom_minimum_size = Vector2(466, 278)
	_chart_pop.size = Vector2(466, 278)
	_chart_pop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_popup_layer.add_child(_chart_pop)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_chart_pop.add_child(vb)

	# Header + single-line legend
	var hd := HBoxContainer.new()
	hd.add_theme_constant_override("separation", 10)
	hd.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(hd)

	var hd_l := VBoxContainer.new()
	hd_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hd_l.add_theme_constant_override("separation", 1)
	hd.add_child(hd_l)

	_chart_title = Label.new()
	_chart_title.text = "CPU 占用历史曲线"
	hd_l.add_child(_chart_title)

	_chart_sub = Label.new()
	_chart_sub.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	hd_l.add_child(_chart_sub)

	var leg := HBoxContainer.new()
	leg.add_theme_constant_override("separation", 10)
	leg.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	hd.add_child(leg)

	_chart_legend_idle = Label.new()
	_chart_legend_idle.text = "━ 空闲期"
	leg.add_child(_chart_legend_idle)

	_chart_legend_act = Label.new()
	_chart_legend_act.text = "━ 压缩中"
	leg.add_child(_chart_legend_act)

	_chart_canvas = _TelePlotCanvas.new(self)
	vb.add_child(_chart_canvas)

	# Bottom 3 KPI cards
	var kpi_grid := GridContainer.new()
	kpi_grid.columns = 3
	kpi_grid.add_theme_constant_override("h_separation", 8)
	vb.add_child(kpi_grid)

	var kpi_titles := ["当前值", "压缩期峰值", "空闲均值"]
	_kpi_cards.clear()
	_kpi_title_lbls.clear()
	for i in 3:
		var kc := PanelContainer.new()
		kc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var kv := VBoxContainer.new()
		kv.add_theme_constant_override("separation", 2)
		kc.add_child(kv)
		var tl := Label.new()
		tl.text = kpi_titles[i]
		tl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		kv.add_child(tl)
		var vl := Label.new()
		vl.text = "--"
		vl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		kv.add_child(vl)
		kpi_grid.add_child(kc)
		_kpi_cards.append(kc)
		_kpi_title_lbls.append(tl)
		if i == 0:
			_kpi_cur = vl
		elif i == 1:
			_kpi_peak = vl
		else:
			_kpi_avg = vl

	if _theme != null:
		apply_theme(_theme)

func _process(_delta: float) -> void:
	if _release_active:
		var elapsed := float(Time.get_ticks_msec() - _release_start_ms)
		if elapsed >= RELEASE_DUR_MS:
			_release_active = false
		if not _hover_metric.is_empty():
			_refresh_chart_popup()

func set_locale_labels(mem_lbl: String, vram_lbl: String) -> void:
	_labels["mem"] = mem_lbl
	_labels["vram"] = vram_lbl
	if _tiles.has("ram"):
		(_tiles["ram"]["lbl"] as Label).text = mem_lbl
	if _tiles.has("vram"):
		(_tiles["vram"]["lbl"] as Label).text = vram_lbl

func mark_run_start() -> void:
	_is_converting = true
	_run_start_idx = _history.size()
	_run_end_idx = -1
	_run_start_ms = Time.get_ticks_msec()
	_run_end_ms = 0
	_release_active = false

func mark_run_end() -> void:
	_is_converting = false
	if _run_start_idx < 0 or _run_end_idx >= 0:
		return
	var n := _history.size()
	var idle_keep := _idle_keep()
	var lock_at := window_samples - idle_keep
	if n - _run_start_idx > lock_at:
		_release_active = true
		_release_from_o = float(maxi(0, _run_start_idx - idle_keep))
		_release_start_ms = Time.get_ticks_msec()
	_run_end_idx = n
	_run_end_ms = Time.get_ticks_msec()
	if not _hover_metric.is_empty():
		_refresh_chart_popup()

func feed_sample(cpu_pct: float, ram_used_gb: float, ram_total_gb: float, gpu_pct: float, vram_used_gb: float, vram_total_gb: float, gpu_name: String = "", cpu_threads: int = 0) -> void:
	if cpu_threads > 0:
		_cpu_threads = cpu_threads
	if not gpu_name.is_empty():
		_gpu_name = gpu_name
	if ram_total_gb > 0.1:
		_ram_total_gb = ram_total_gb
		_ram_used_gb = clampf(ram_used_gb, 0.0, ram_total_gb)
	if vram_total_gb > 0.1:
		_vram_total_gb = vram_total_gb
		_vram_used_gb = clampf(vram_used_gb, 0.0, vram_total_gb)

	var ram_pct := (_ram_used_gb / maxf(0.1, _ram_total_gb)) * 100.0
	var vram_pct := (_vram_used_gb / maxf(0.1, _vram_total_gb)) * 100.0
	var c_val := clampf(cpu_pct if cpu_pct >= 0.0 else 8.0, 0.0, 100.0)
	var g_val := clampf(gpu_pct if gpu_pct >= 0.0 else 4.0, 0.0, 100.0)

	_history.append({
		"cpu": c_val,
		"ram": clampf(ram_pct, 0.0, 100.0),
		"gpu": g_val,
		"vram": clampf(vram_pct, 0.0, 100.0),
		"act": _is_converting,
	})
	if _history.size() > MAX_HISTORY:
		_history.remove_at(0)
		if _run_start_idx >= 0:
			_run_start_idx = maxi(0, _run_start_idx - 1)
		if _run_end_idx >= 0:
			_run_end_idx = maxi(0, _run_end_idx - 1)
		if _release_active:
			_release_from_o = maxf(0.0, _release_from_o - 1.0)

	_refresh_tiles()
	if not _hover_metric.is_empty():
		_refresh_chart_popup()

func _idle_keep() -> int:
	return maxi(2, int(round(float(window_samples - 1) * TELE_LOCK_X)))

func compute_chart_view() -> Dictionary:
	var n := _history.size()
	var w := window_samples
	var idle_keep := _idle_keep()
	var lock_at := w - idle_keep
	var live := _is_converting and _run_start_idx >= 0 and _run_end_idx < 0
	if live and (n - _run_start_idx) > lock_at:
		var o := maxi(0, _run_start_idx - idle_keep)
		var span := float(maxi(1, n - 1 - o))
		var pts: Array = []
		var step := maxi(1, int(ceil(float(n - o) / 700.0)))
		var idx := o
		while idx < n:
			pts.append({"i": idx, "x": float(idx - o) / span})
			idx += step
		if pts.is_empty() or int(pts[pts.size() - 1]["i"]) != n - 1:
			pts.append({"i": n - 1, "x": 1.0})
		return {
			"pts": pts,
			"start_x": float(_run_start_idx - o) / span,
			"end_x": null,
			"locked": true,
			"live": true,
		}
	var s := float(n - w)
	if _release_active:
		var raw := clampf(float(Time.get_ticks_msec() - _release_start_ms) / RELEASE_DUR_MS, 0.0, 1.0)
		var e := 1.0 - pow(1.0 - raw, 3.0) # easeOutCubic
		s = _release_from_o + (s - _release_from_o) * e
		if raw >= 1.0:
			_release_active = false
	var span := maxf(1.0, float(n - 1) - s)
	var i0 := maxi(0, int(floor(s)))
	var step := maxi(1, int(ceil(float(n - i0) / 700.0)))
	var pts: Array = []
	var idx := i0
	while idx < n:
		pts.append({"i": idx, "x": (float(idx) - s) / span})
		idx += step
	if not pts.is_empty() and int(pts[pts.size() - 1]["i"]) != n - 1:
		pts.append({"i": n - 1, "x": 1.0})
	var sx: Variant = null
	if _run_start_idx >= 0 and float(_run_start_idx) >= s and _run_start_idx < n:
		sx = (float(_run_start_idx) - s) / span
	var ex: Variant = null
	if _run_end_idx >= 0 and float(_run_end_idx) >= s and _run_end_idx < n:
		ex = (float(_run_end_idx) - s) / span
	return {
		"pts": pts,
		"start_x": sx,
		"end_x": ex,
		"locked": false,
		"live": live,
	}

func _refresh_tiles() -> void:
	if _history.is_empty() or _theme == null:
		return
	var s: Dictionary = _history[_history.size() - 1]
	var defs := {
		"cpu": {"val": "%d%%" % int(round(float(s["cpu"]))), "warn": float(s["cpu"]) > 85.0, "danger": false},
		"ram": {"val": "%.1f / %.0f GB" % [_ram_used_gb, _ram_total_gb], "warn": float(s["ram"]) > 75.0, "danger": float(s["ram"]) > 90.0},
		"gpu": {"val": "%d%%" % int(round(float(s["gpu"]))), "warn": float(s["gpu"]) > 90.0, "danger": false},
		"vram": {"val": "%.1f / %.0f GB" % [_vram_used_gb, _vram_total_gb], "warn": float(s["vram"]) > 75.0, "danger": float(s["vram"]) > 88.0},
	}
	for k in defs.keys():
		var info: Dictionary = defs[k]
		var t: Dictionary = _tiles[k]
		var panel: PanelContainer = t["panel"]
		var val_lbl: Label = t["val"]
		var spark: _MiniSpark = t["spark"]
		val_lbl.text = String(info["val"])
		var is_danger := bool(info["danger"])
		var is_warn := (not is_danger) and bool(info["warn"])
		var bg := _theme.c("dangerSoft") if is_danger else (_theme.c("cardBg") if _hover_metric == k else _theme.c("panelBg"))
		var bdr := _theme.c("dangerBorder") if is_danger else (_theme.c("warnBorder") if is_warn else (_theme.c("accentBorder") if _hover_metric == k else _theme.c("border")))
		panel.add_theme_stylebox_override("panel", _theme.make_flat(bg, bdr, WorkbenchTheme.R_CONTROL, 1, 12, 4))
		var fg := _theme.c("danger") if is_danger else (_theme.c("warnBright") if is_warn else _theme.c("ink"))
		val_lbl.add_theme_color_override("font_color", fg)
		spark.queue_redraw()

func show_chart_popup(metric_key: String, anchor: Control = null) -> void:
	_hover_metric = metric_key
	if _chart_pop == null:
		_build_chart_popup()
	_refresh_tiles()
	var anc := anchor if anchor != null else (_tiles[metric_key]["panel"] as Control)
	var gr := anc.get_global_rect()
	var vp := get_viewport_rect().size
	var px := clampf(gr.position.x + gr.size.x * 0.5 - 233.0, 10.0, maxf(10.0, vp.x - 476.0))
	var py := maxf(10.0, gr.position.y - 286.0)
	_chart_pop.position = Vector2(px, py)
	_chart_pop.visible = true
	_refresh_chart_popup()

func hide_chart_popup() -> void:
	_hover_metric = ""
	if _chart_pop != null:
		_chart_pop.visible = false
	_refresh_tiles()

func is_chart_popup_visible() -> bool:
	return _chart_pop != null and _chart_pop.visible

func _refresh_chart_popup() -> void:
	if _chart_pop == null or not _chart_pop.visible or _hover_metric.is_empty() or _history.is_empty():
		return
	var k := _hover_metric
	var titles := {
		"cpu": "CPU 占用历史曲线",
		"ram": "系统内存占用历史曲线",
		"gpu": "GPU 计算引擎历史曲线",
		"vram": "专用显存（VRAM）历史曲线",
	}
	var avail_ram := maxf(0.0, _ram_total_gb - _ram_used_gb)
	var hw := {
		"cpu": "本机 %d 线程" % _cpu_threads,
		"ram": "%.1f GB · 当前可用 %.1f GB" % [_ram_total_gb, avail_ram],
		"gpu": _gpu_name,
		"vram": "%s · %.1f GB" % [_gpu_name, _vram_total_gb],
	}
	var vd := compute_chart_view()
	var mode_str := "0.5s 高频采样 · 滚动窗口"
	if bool(vd["live"]):
		mode_str = "压缩中 · X 轴随时长整体压缩" if bool(vd["locked"]) else "压缩中 · 0.5s 采样"
	elif _run_end_idx >= 0:
		mode_str = "已结束 · 曲线恢复滚动"
	_chart_title.text = String(titles.get(k, k))
	_chart_sub.text = "%s · %s" % [String(hw.get(k, "")), mode_str]

	var n := _history.size()
	var cur := float(_history[n - 1][k])
	var run_end := _run_end_idx if _run_end_idx >= 0 else n
	var peak := -1.0
	if _run_start_idx >= 0 and _run_start_idx < run_end:
		for i in range(_run_start_idx, mini(run_end, n)):
			peak = maxf(peak, float(_history[i][k]))
	var idle_sum := 0.0
	var idle_cnt := 0
	for p in vd["pts"]:
		var sample: Dictionary = _history[int(p["i"])]
		if not bool(sample["act"]):
			idle_sum += float(sample[k])
			idle_cnt += 1
	var avg := (idle_sum / float(idle_cnt)) if idle_cnt > 0 else cur

	_kpi_cur.text = _fmt_metric_val(k, cur)
	_kpi_peak.text = "--" if peak < 0.0 else _fmt_metric_val(k, peak)
	_kpi_avg.text = "%d%%" % int(round(avg))
	_chart_canvas.sync_view(k, vd)

func _fmt_metric_val(k: String, pct: float) -> String:
	if k == "ram":
		return "%.1f GB (%d%%)" % [_ram_total_gb * (pct / 100.0), int(round(pct))]
	if k == "vram":
		return "%.1f GB (%d%%)" % [_vram_total_gb * (pct / 100.0), int(round(pct))]
	return "%d%%" % int(round(pct))

func apply_theme(th: WorkbenchTheme) -> void:
	_theme = th
	for k in _tiles.keys():
		var t: Dictionary = _tiles[k]
		(t["icon"] as TextureRect).texture = WorkbenchTheme.get_svg_icon(String(t["icon_name"]), 15, th.c("muted"))
		var lbl: Label = t["lbl"]
		lbl.add_theme_color_override("font_color", th.c("muted"))
		lbl.add_theme_font_override("font", WorkbenchTheme.get_sans_font())
		lbl.add_theme_font_size_override("font_size", 12)
		var val: Label = t["val"]
		val.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
		val.add_theme_font_size_override("font_size", 12)
	_refresh_tiles()
	if _chart_pop != null:
		_chart_pop.add_theme_stylebox_override("panel", th.style_popup_float(14, 12))
		_chart_title.add_theme_color_override("font_color", th.c("ink"))
		_chart_title.add_theme_font_override("font", WorkbenchTheme.get_sans_font())
		_chart_title.add_theme_font_size_override("font_size", 13)
		_chart_sub.add_theme_color_override("font_color", th.c("muted"))
		_chart_sub.add_theme_font_override("font", WorkbenchTheme.get_sans_font())
		_chart_sub.add_theme_font_size_override("font_size", 11)
		_chart_legend_idle.add_theme_color_override("font_color", th.c("chartIdle"))
		_chart_legend_idle.add_theme_font_override("font", WorkbenchTheme.get_sans_font())
		_chart_legend_idle.add_theme_font_size_override("font_size", 11)
		_chart_legend_act.add_theme_color_override("font_color", th.c("chartActive"))
		_chart_legend_act.add_theme_font_override("font", WorkbenchTheme.get_sans_font())
		_chart_legend_act.add_theme_font_size_override("font_size", 11)
		for i in _kpi_cards.size():
			_kpi_cards[i].add_theme_stylebox_override("panel", th.make_flat(th.c("cardBg"), th.c("border"), WorkbenchTheme.R_DRAWER, 1, 8, 6))
			_kpi_title_lbls[i].add_theme_color_override("font_color", th.c("muted"))
			_kpi_title_lbls[i].add_theme_font_override("font", WorkbenchTheme.get_sans_font())
			_kpi_title_lbls[i].add_theme_font_size_override("font_size", 11)
		_kpi_cur.add_theme_color_override("font_color", th.c("ink"))
		_kpi_peak.add_theme_color_override("font_color", th.c("chartActive"))
		_kpi_avg.add_theme_color_override("font_color", th.c("chartIdle"))
		for vl in [_kpi_cur, _kpi_peak, _kpi_avg]:
			vl.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
			vl.add_theme_font_size_override("font_size", 12)
		if _chart_pop.visible:
			_refresh_chart_popup()
