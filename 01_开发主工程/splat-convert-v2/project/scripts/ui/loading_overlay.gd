class_name LoadingOverlay
extends Control

## 100% V1.9 Model Loading Progress Overlay (01-base-tokens-controls.css L140-245 + index.html L81-95):
## - Centered 392px Apple-dark card over subtle dark backdrop rgba(13,15,19,0.78)
## - Bold white title "正在加载高斯点云模型..."
## - 7px pill progress bar with #fb923c -> #f97316 -> #ea580c orange gradient & animated shimmer
## - Pulsing 6px orange status dot + live stage text + right-aligned bold orange percentage

var _card: PanelContainer
var _title_lbl: Label
var _bar_ctrl: Control
var _dot_ctrl: Control
var _stage_lbl: Label
var _pct_lbl: Label
var _eta_lbl: Label

var _progress: float = 0.0
var _display_progress: float = 0.0
var _is_error: bool = false
var _anim_t: float = 0.0
var _start_ms: int = 0
var _is_zh: bool = true

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	z_index = 90

	var bg := ColorRect.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.color = Color(0.051, 0.059, 0.075, 0.78)
	bg.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(bg)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)

	_card = PanelContainer.new()
	_card.custom_minimum_size = Vector2(392, 0)
	_card.mouse_filter = Control.MOUSE_FILTER_STOP
	var sb := ThemeManager.make_box(Color(0.102, 0.114, 0.137, 0.97), Color(1.0, 1.0, 1.0, 0.13), 1, 14, 24, 22, 12)
	sb.shadow_color = Color(0, 0, 0, 0.36)
	sb.shadow_offset = Vector2(0, 6)
	_card.add_theme_stylebox_override("panel", sb)
	center.add_child(_card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 13)
	_card.add_child(vb)

	_title_lbl = Label.new()
	_title_lbl.text = "正在加载高斯点云模型..."
	_title_lbl.add_theme_font_size_override("font_size", 15)
	_title_lbl.add_theme_color_override("font_color", Color("#f1f5f9"))
	vb.add_child(_title_lbl)

	_bar_ctrl = Control.new()
	_bar_ctrl.custom_minimum_size = Vector2(344, 8)
	_bar_ctrl.draw.connect(_draw_bar)
	vb.add_child(_bar_ctrl)

	var meta := HBoxContainer.new()
	meta.add_theme_constant_override("separation", 8)
	meta.alignment = BoxContainer.ALIGNMENT_CENTER

	_dot_ctrl = Control.new()
	_dot_ctrl.custom_minimum_size = Vector2(8, 14)
	_dot_ctrl.draw.connect(_draw_dot)
	meta.add_child(_dot_ctrl)

	_stage_lbl = Label.new()
	_stage_lbl.text = "正在解码高斯点云数据..."
	_stage_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stage_lbl.clip_text = true
	_stage_lbl.add_theme_font_size_override("font_size", 12)
	_stage_lbl.add_theme_color_override("font_color", Color("#94a3b8"))
	meta.add_child(_stage_lbl)

	_pct_lbl = Label.new()
	_pct_lbl.text = "0%"
	_pct_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_pct_lbl.custom_minimum_size = Vector2(44, 0)
	_pct_lbl.add_theme_font_size_override("font_size", 12)
	_pct_lbl.add_theme_color_override("font_color", ThemeManager.COL_ACCENT)
	meta.add_child(_pct_lbl)
	vb.add_child(meta)

	_eta_lbl = Label.new()
	_eta_lbl.visible = false
	_eta_lbl.add_theme_font_size_override("font_size", 11)
	_eta_lbl.add_theme_color_override("font_color", Color("#64748b"))
	vb.add_child(_eta_lbl)

	set_process(false)

func show_loading(title_txt: String, stage_txt: String, pct: float = 0.0, zh: bool = true) -> void:
	_is_zh = zh
	_is_error = false
	_progress = clampf(pct, 0.0, 100.0)
	_display_progress = _progress
	_anim_t = 0.0
	_start_ms = Time.get_ticks_msec()
	_title_lbl.text = title_txt
	_stage_lbl.text = stage_txt
	_pct_lbl.text = "%d%%" % roundi(_display_progress)
	_pct_lbl.add_theme_color_override("font_color", ThemeManager.COL_ACCENT)
	_eta_lbl.visible = false
	visible = true
	modulate.a = 1.0
	set_process(true)
	_bar_ctrl.queue_redraw()
	_dot_ctrl.queue_redraw()

func update_progress(pct: float, stage_txt: String = "") -> void:
	_progress = clampf(pct, 0.0, 100.0)
	if not stage_txt.is_empty():
		_stage_lbl.text = stage_txt
	if _progress > _display_progress:
		_display_progress = _progress
	_pct_lbl.text = "%d%%" % roundi(_display_progress)
	var elapsed_s := float(Time.get_ticks_msec() - _start_ms) * 0.001
	if elapsed_s > 6.0 and _display_progress > 5.0 and _display_progress < 96.0:
		var rem_s := maxf(1.0, elapsed_s * (100.0 - _display_progress) / _display_progress)
		_eta_lbl.text = ("预计剩余约 %.0f 秒..." if _is_zh else "Est. remaining ~%.0fs...") % rem_s
		_eta_lbl.visible = true
	_bar_ctrl.queue_redraw()

func show_error(err_msg: String) -> void:
	_is_error = true
	_stage_lbl.text = err_msg
	_pct_lbl.add_theme_color_override("font_color", ThemeManager.COL_DANGER)
	_bar_ctrl.queue_redraw()
	_dot_ctrl.queue_redraw()

func hide_loading() -> void:
	visible = false
	set_process(false)

func _process(delta: float) -> void:
	if not visible:
		return
	_anim_t += delta
	if absf(_progress - _display_progress) > 0.15:
		_display_progress = lerpf(_display_progress, _progress, minf(1.0, delta * 9.0))
		_pct_lbl.text = "%d%%" % roundi(_display_progress)
	_bar_ctrl.queue_redraw()
	_dot_ctrl.queue_redraw()

func _draw_bar() -> void:
	var w := _bar_ctrl.size.x
	var h := _bar_ctrl.size.y
	if w <= 2.0 or h <= 1.0:
		return
	var r := h * 0.5
	# Track pill with subtle inner rim
	var sb_track := StyleBoxFlat.new()
	sb_track.bg_color = Color(1.0, 1.0, 1.0, 0.085)
	sb_track.set_corner_radius_all(int(ceil(r)))
	sb_track.corner_detail = 10
	_bar_ctrl.draw_style_box(sb_track, Rect2(0, 0, w, h))

	# Fill pill: continuous capsule-clipped warm-orange gradient + silky feathered shimmer wave + leading glow
	var frac := clampf(_display_progress / 100.0, 0.0, 1.0)
	var fw := maxf(h, w * frac) if frac > 0.005 else 0.0
	if fw > 0.5:
		var cr := minf(r, fw * 0.5)
		var c0 := Color("#dc2626") if _is_error else Color("#ea580c")
		var c1 := Color("#ef4444") if _is_error else Color("#f97316")
		var c2 := Color("#f87171") if _is_error else Color("#fb923c")
		var c_tip := Color("#fca5a5") if _is_error else Color("#fed7aa")

		# Animated dual-lobe smooth shimmer parameters (travels smoothly across filled bar with soft pause)
		var sweep_cycle := fmod(_anim_t * 0.72, 1.55)
		var sweep_w := clampf(fw * 0.44, 42.0, 132.0)
		var sweep_center := -sweep_w * 0.55 + sweep_cycle * (fw + sweep_w * 1.1)
		var tip_glow_w := minf(22.0, fw * 0.25)
		var tip_pulse := 0.72 + 0.28 * sin(_anim_t * 4.2)

		# Subtle outer warm bloom beneath the leading tip
		if not _is_error and fw > 6.0:
			var tip_c := Vector2(fw - cr, r)
			_bar_ctrl.draw_circle(tip_c, r + 3.0, Color(0.984, 0.573, 0.235, 0.12 * tip_pulse))
			_bar_ctrl.draw_circle(tip_c, r + 1.5, Color(0.996, 0.843, 0.667, 0.16 * tip_pulse))

		# Smooth 1.5px vertical-slice capsule rasterizer: zero seams at rounded caps & silky feathered shimmer!
		var step_x := 1.5
		var steps := maxi(6, int(ceil(fw / step_x)))
		var dx_step := fw / float(steps)
		for i in steps:
			var x0 := float(i) * dx_step
			var xm := x0 + dx_step * 0.5
			var u := clampf(xm / maxf(fw, 1.0), 0.0, 1.0)

			# Exact capsule half-height at xm
			var half_h := r
			if xm < cr:
				var dx_cap := cr - xm
				half_h = sqrt(maxf(0.0, cr * cr - dx_cap * dx_cap))
			elif xm > fw - cr:
				var dx_cap := xm - (fw - cr)
				half_h = sqrt(maxf(0.0, cr * cr - dx_cap * dx_cap))
			if half_h <= 0.15:
				continue

			# Base multi-stop gradient (#ea580c -> #f97316 -> #fb923c)
			var base_col := c0.lerp(c1, clampf(u * 1.45, 0.0, 1.0)).lerp(c2, clampf((u - 0.45) / 0.55, 0.0, 1.0))

			# Smooth leading-edge warmth highlight
			if not _is_error and tip_glow_w > 1.0:
				var d_tip := maxf(0.0, fw - xm)
				if d_tip < tip_glow_w:
					var tu := 1.0 - (d_tip / tip_glow_w)
					base_col = base_col.lerp(c_tip, tu * tu * 0.36 * tip_pulse)

			# Silky Gaussian/raised-cosine feathered shimmer wave (ZERO hard rectangle edges!)
			if not _is_error and fw > 16.0:
				var rel := (xm - sweep_center) / maxf(sweep_w * 0.5, 1.0)
				if absf(rel) < 1.0:
					var bell := cos(rel * PI * 0.5)
					bell = bell * bell # C1-smooth raised cosine
					var core := bell * bell * bell # bright silk core
					var shimmer_col := Color(1.0, 0.965, 0.90, 1.0)
					var mix_k := clampf(bell * 0.24 + core * 0.46, 0.0, 0.72)
					base_col = base_col.lerp(shimmer_col, mix_k)

			var slice_y := r - half_h
			var slice_h := half_h * 2.0
			_bar_ctrl.draw_rect(Rect2(x0, slice_y, dx_step + 0.55, slice_h), base_col, true)
			# Subtle top specular sheen for Apple-glass depth
			if half_h > 1.6:
				_bar_ctrl.draw_rect(Rect2(x0, slice_y + 0.4, dx_step + 0.55, minf(2.0, half_h * 0.55)), Color(1.0, 1.0, 1.0, 0.14), true)

func _draw_dot() -> void:
	var c := Vector2(_dot_ctrl.size.x * 0.5, _dot_ctrl.size.y * 0.5)
	var col := ThemeManager.COL_DANGER if _is_error else ThemeManager.COL_ACCENT
	var pulse := 1.0 if _is_error else (0.58 + 0.42 * (0.5 + 0.5 * sin(_anim_t * TAU / 1.4)))
	_dot_ctrl.draw_circle(c, 4.4, Color(col.r, col.g, col.b, 0.14 * pulse))
	_dot_ctrl.draw_circle(c, 3.2, Color(col.r, col.g, col.b, 0.28 * pulse))
	_dot_ctrl.draw_circle(c, 2.5, Color(col.r, col.g, col.b, pulse))
