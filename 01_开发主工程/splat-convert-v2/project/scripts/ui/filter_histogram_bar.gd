class_name FilterHistogramBar
extends Control

## Tactile Dual-Handle 1D Distribution Histogram Range Slider for Opacity (O) and Size (K) filters.
## - Displays 48-bin normalized distribution with selected [sel_min..sel_max] highlighted in V1.9 orange (#f97316).
## - Supports 4 intuitive Lightroom-grade drag modes:
##     1. Drag Left Handle  -> adjusts ONLY sel_min smoothly (never wipes sel_max!)
##     2. Drag Right Handle -> adjusts ONLY sel_max smoothly (never wipes sel_min!)
##     3. Drag Inside Band  -> pans/slides the entire [sel_min..sel_max] window preserving its exact width
##     4. Click Outside Band -> snaps the nearest handle to click X & continues dragging that handle live
## - Double-click resets to [default_min, default_max].

signal range_changed(lo: float, hi: float)

enum DragMode { NONE, LEFT_HANDLE, RIGHT_HANDLE, PAN_BAND }

const PAD_X := 8.0
const PAD_Y := 4.0
const HANDLE_HIT_PX := 11.0

var bins: PackedFloat32Array = PackedFloat32Array()
var range_min: float = 0.0
var range_max: float = 1.0
var sel_min: float = 0.0
var sel_max: float = 0.15
var default_min: float = 0.0
var default_max: float = 0.15

var _drag_mode: int = DragMode.NONE
var _hover_zone: int = DragMode.NONE
var _pan_anchor_val: float = 0.0
var _pan_start_lo: float = 0.0
var _pan_start_hi: float = 0.15

func _ready() -> void:
	custom_minimum_size = Vector2(188, 34)
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_ARROW
	mouse_exited.connect(func():
		if _drag_mode == DragMode.NONE:
			_hover_zone = DragMode.NONE
			mouse_default_cursor_shape = Control.CURSOR_ARROW
			queue_redraw()
	)

func set_default_range(lo: float, hi: float) -> void:
	default_min = minf(lo, hi)
	default_max = maxf(lo, hi)

func set_histogram_data(data: Dictionary) -> void:
	if data.has("bins"):
		bins = data["bins"]
	range_min = float(data.get("range_min", 0.0))
	range_max = maxf(range_min + 1e-4, float(data.get("range_max", 1.0)))
	queue_redraw()

func set_selected_range(lo: float, hi: float) -> void:
	sel_min = minf(lo, hi)
	sel_max = maxf(lo, hi)
	queue_redraw()

func _x_to_val(x: float) -> float:
	var inner_w := maxf(1.0, size.x - PAD_X * 2.0)
	var t := clampf((x - PAD_X) / inner_w, 0.0, 1.0)
	return lerpf(range_min, range_max, t)

func _val_to_x(v: float) -> float:
	var inner_w := maxf(1.0, size.x - PAD_X * 2.0)
	var t := clampf((v - range_min) / maxf(1e-5, range_max - range_min), 0.0, 1.0)
	return PAD_X + t * inner_w

func _hit_test_zone(mx: float) -> int:
	var lo := minf(sel_min, sel_max)
	var hi := maxf(sel_min, sel_max)
	var x0 := _val_to_x(lo)
	var x1 := _val_to_x(hi)
	var d0 := absf(mx - x0)
	var d1 := absf(mx - x1)

	# When both handles are very close or overlapping, pick right handle when pointer is to the right, left when to the left
	if (x1 - x0) < 12.0:
		if d0 <= HANDLE_HIT_PX or d1 <= HANDLE_HIT_PX:
			return DragMode.RIGHT_HANDLE if mx >= (x0 + x1) * 0.5 else DragMode.LEFT_HANDLE
		return DragMode.NONE

	if d0 <= HANDLE_HIT_PX and d0 <= d1:
		return DragMode.LEFT_HANDLE
	if d1 <= HANDLE_HIT_PX:
		return DragMode.RIGHT_HANDLE
	if mx > x0 + 4.0 and mx < x1 - 4.0:
		return DragMode.PAN_BAND
	return DragMode.NONE

func _update_cursor_for_zone(z: int) -> void:
	match z:
		DragMode.LEFT_HANDLE, DragMode.RIGHT_HANDLE:
			mouse_default_cursor_shape = Control.CURSOR_HSIZE
		DragMode.PAN_BAND:
			mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		_:
			mouse_default_cursor_shape = Control.CURSOR_ARROW

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				if mb.double_click:
					_drag_mode = DragMode.NONE
					sel_min = clampf(default_min, range_min, range_max)
					sel_max = clampf(default_max, range_min, range_max)
					range_changed.emit(sel_min, sel_max)
					queue_redraw()
					accept_event()
					return

				var lo := minf(sel_min, sel_max)
				var hi := maxf(sel_min, sel_max)
				sel_min = lo
				sel_max = hi
				var zone := _hit_test_zone(mb.position.x)
				if zone == DragMode.LEFT_HANDLE:
					_drag_mode = DragMode.LEFT_HANDLE
				elif zone == DragMode.RIGHT_HANDLE:
					_drag_mode = DragMode.RIGHT_HANDLE
				elif zone == DragMode.PAN_BAND:
					_drag_mode = DragMode.PAN_BAND
					_pan_anchor_val = _x_to_val(mb.position.x)
					_pan_start_lo = lo
					_pan_start_hi = hi
				else:
					# Clicking outside the active band snaps the nearer handle cleanly and drags it live!
					var click_val := _x_to_val(mb.position.x)
					if absf(click_val - lo) < absf(click_val - hi):
						_drag_mode = DragMode.LEFT_HANDLE
						sel_min = clampf(click_val, range_min, sel_max)
					else:
						_drag_mode = DragMode.RIGHT_HANDLE
						sel_max = clampf(click_val, sel_min, range_max)
					range_changed.emit(sel_min, sel_max)

				_hover_zone = _drag_mode
				_update_cursor_for_zone(_drag_mode)
				queue_redraw()
				accept_event()
			elif _drag_mode != DragMode.NONE:
				_drag_mode = DragMode.NONE
				_hover_zone = _hit_test_zone(mb.position.x)
				_update_cursor_for_zone(_hover_zone)
				queue_redraw()
				accept_event()
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _drag_mode == DragMode.NONE:
			var hz := _hit_test_zone(mm.position.x)
			if hz != _hover_zone:
				_hover_zone = hz
				_update_cursor_for_zone(hz)
				queue_redraw()
			return

		var cur_val := _x_to_val(mm.position.x)
		match _drag_mode:
			DragMode.LEFT_HANDLE:
				if cur_val > sel_max:
					# Seamless cross-over: swap to dragging right handle past old max
					sel_min = sel_max
					sel_max = clampf(cur_val, range_min, range_max)
					_drag_mode = DragMode.RIGHT_HANDLE
					_hover_zone = DragMode.RIGHT_HANDLE
				else:
					sel_min = clampf(cur_val, range_min, sel_max)
			DragMode.RIGHT_HANDLE:
				if cur_val < sel_min:
					# Seamless cross-over: swap to dragging left handle past old min
					sel_max = sel_min
					sel_min = clampf(cur_val, range_min, range_max)
					_drag_mode = DragMode.LEFT_HANDLE
					_hover_zone = DragMode.LEFT_HANDLE
				else:
					sel_max = clampf(cur_val, sel_min, range_max)
			DragMode.PAN_BAND:
				var span := _pan_start_hi - _pan_start_lo
				var dv := cur_val - _pan_anchor_val
				var nlo := clampf(_pan_start_lo + dv, range_min, maxf(range_min, range_max - span))
				sel_min = nlo
				sel_max = clampf(nlo + span, range_min, range_max)

		range_changed.emit(sel_min, sel_max)
		queue_redraw()
		accept_event()

func _draw() -> void:
	var rect := Rect2(Vector2.ZERO, size)
	var bg_col := Color(0.062, 0.076, 0.106, 0.94)
	var bd_col := Color(0.976, 0.451, 0.086, 0.44) if _drag_mode != DragMode.NONE else Color(1.0, 1.0, 1.0, 0.14)
	draw_style_box(ThemeManager.make_box(bg_col, bd_col, 1, 7, 0, 0), rect)

	var inner_w := maxf(2.0, size.x - PAD_X * 2.0)
	var inner_h := maxf(2.0, size.y - PAD_Y * 2.0)

	var lo := minf(sel_min, sel_max)
	var hi := maxf(sel_min, sel_max)
	var x0 := _val_to_x(lo)
	var x1 := _val_to_x(hi)

	# Translucent warm orange range backdrop (+ slightly brighter when hovering/panning the band)
	if x1 > x0 + 0.5:
		var band_alpha := 0.24 if (_drag_mode == DragMode.PAN_BAND or _hover_zone == DragMode.PAN_BAND) else 0.16
		draw_rect(Rect2(x0, PAD_Y, x1 - x0, inner_h), Color(0.976, 0.451, 0.086, band_alpha), true)
		draw_line(Vector2(x0, PAD_Y + 0.5), Vector2(x1, PAD_Y + 0.5), Color(0.984, 0.573, 0.235, 0.55), 1.0, true)
		draw_line(Vector2(x0, PAD_Y + inner_h - 0.5), Vector2(x1, PAD_Y + inner_h - 0.5), Color(0.984, 0.573, 0.235, 0.55), 1.0, true)

	# Draw histogram bars
	var nb := bins.size()
	if nb > 0:
		var bw := inner_w / float(nb)
		var bar_w := maxf(1.2, bw - 0.7)
		var span := maxf(1e-5, range_max - range_min)
		for i in nb:
			var h_norm := clampf(bins[i], 0.0, 1.0)
			if h_norm <= 0.001:
				continue
			var bin_mid := range_min + (float(i) + 0.5) / float(nb) * span
			var in_sel := (bin_mid >= lo and bin_mid <= hi)
			var col := Color(0.976, 0.451, 0.086, 0.94) if in_sel else Color(0.58, 0.64, 0.72, 0.34)
			var bh := maxf(2.0, h_norm * (inner_h - 2.0))
			var bx := PAD_X + float(i) * bw
			draw_rect(Rect2(bx, PAD_Y + inner_h - bh, bar_w, bh), col, true)

	# Crisp vertical rails + tactile draggable pill thumbs on both handles
	_draw_handle(x0, _drag_mode == DragMode.LEFT_HANDLE or _hover_zone == DragMode.LEFT_HANDLE)
	_draw_handle(x1, _drag_mode == DragMode.RIGHT_HANDLE or _hover_zone == DragMode.RIGHT_HANDLE)

func _draw_handle(x: float, active: bool) -> void:
	var rail_col := Color("#fff7ed") if active else Color(0.984, 0.573, 0.235, 0.94)
	draw_line(Vector2(x, PAD_Y), Vector2(x, size.y - PAD_Y), rail_col, 2.0 if active else 1.5, true)
	var gw := 7.0 if active else 6.0
	var gh := minf(size.y - 8.0, 18.0 if active else 16.0)
	var gy := (size.y - gh) * 0.5
	var g_bg := Color("#fb923c") if active else Color("#f97316")
	var g_bd := Color("#fff7ed") if active else Color(1.0, 0.94, 0.88, 0.72)
	var sb := ThemeManager.make_box(g_bg, g_bd, 1, 3, 0, 0)
	draw_style_box(sb, Rect2(x - gw * 0.5, gy, gw, gh))
	# Micro center grip notch
	draw_line(Vector2(x, gy + 4.0), Vector2(x, gy + gh - 4.0), Color(0.08, 0.05, 0.02, 0.55), 1.0, true)
