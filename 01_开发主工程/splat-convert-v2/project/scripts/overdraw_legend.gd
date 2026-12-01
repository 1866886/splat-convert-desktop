class_name OverdrawLegendBar
extends Control
## Exact 12-stop logarithmic Overdraw Heatmap legend bar (1x..1024x)
## Ported from PlayCanvas SuperSplat `src/ui/overdraw-legend.ts` (MIT, Copyright PlayCanvas Ltd).

const STOPS: Array[Color] = [
	Color(0.0, 0.0, 0.0),
	Color(0.0, 0.0, 0.4),
	Color(0.0, 0.0, 1.0),
	Color(0.0, 0.5, 1.0),
	Color(0.0, 1.0, 1.0),
	Color(0.0, 1.0, 0.0),
	Color(0.5, 1.0, 0.0),
	Color(1.0, 1.0, 0.0),
	Color(1.0, 0.5, 0.0),
	Color(1.0, 0.0, 0.0),
	Color(1.0, 0.0, 1.0),
	Color(1.0, 1.0, 1.0),
]

const TICKS := [1, 4, 16, 64, 256, 1024]

func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(360, 42)
	visible = false

func _draw() -> void:
	var w := size.x
	var h := size.y
	if w < 40.0 or h < 20.0:
		return
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.06, 0.07, 0.10, 0.82), true)
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.32, 0.36, 0.44, 0.85), false, 1.0)

	var pad_x := 14.0
	var bar_y := 8.0
	var bar_h := 12.0
	var bar_w := w - pad_x * 2.0
	var segs := STOPS.size() - 1
	var seg_w := bar_w / float(segs)
	for i in range(segs):
		var x0 := pad_x + float(i) * seg_w
		var x1 := x0 + seg_w
		var pts := PackedVector2Array([
			Vector2(x0, bar_y), Vector2(x1, bar_y),
			Vector2(x1, bar_y + bar_h), Vector2(x0, bar_y + bar_h),
		])
		var cols := PackedColorArray([STOPS[i], STOPS[i + 1], STOPS[i + 1], STOPS[i]])
		draw_polygon(pts, cols)
	draw_rect(Rect2(pad_x, bar_y, bar_w, bar_h), Color(0.75, 0.80, 0.88, 0.65), false, 1.0)

	var font := ThemeDB.fallback_font
	var fsize := 11
	var denom := log(1025.0)
	for tk in TICKS:
		var t := clampf(log(float(tk) + 1.0) / denom, 0.0, 1.0)
		var x := pad_x + t * bar_w
		draw_line(Vector2(x, bar_y + bar_h), Vector2(x, bar_y + bar_h + 3.0), Color(0.88, 0.91, 0.96, 0.9), 1.0)
		var lbl := "%dx" % tk
		var tw := font.get_string_size(lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize).x
		var tx := clampf(x - tw * 0.5, 4.0, w - tw - 4.0)
		draw_string(font, Vector2(tx, bar_y + bar_h + 15.0), lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Color(0.92, 0.94, 0.98, 0.95))
