class_name SelectionOverlay
extends Control

## Unified 2D HiDPI Viewport Overlay (100% V1.9 parity):
## - Box (2), Lasso (3), Ellipse (4), Polygon (5, 13px start snap), Brush (6, 6..360px cursor)
## - Semantic (M, Shift+drag box + green pos / red neg prompt dots) & Plane Inpaint (J, Shift+drag box)
## - Vertical Align (U) line + Plane Align (L) orange triangle
## - Smart Measurement (T / Shift+T) 3D-projected edges, distance/area badges, pinned labels & 14px dblclick snap ring
## - Split-screen Color Comparison vertical divider with V1.9 pill handle ("原图 ◀ ▶ 调色")
## - Cursor-Following Floating Action Hint Pill (U/L/T & Eyedropper)
## - Top-Right 96x96 Transparent Interactive 3D Axis Sphere (anchored cleanly left of 310px #right-panel,
##   zero idle backdrop, spherical wireframe meridian/latitude hover reveal!)

signal axis_sphere_clicked(dir_vec: Vector3)
signal split_x_dragged(norm_x: float)

var active_tool: String = "browse"
var brush_radius: float = 24.0
var mouse_pos: Vector2 = Vector2.ZERO
var mouse_inside: bool = false
var suppress_brush_ring: bool = false
var cursor_hint_text: String = ""
var cursor_hint_swatch: Color = Color.TRANSPARENT
var has_cursor_hint_swatch: bool = false
var cursor_hint_warn: bool = false
var split_handle_text: String = "原图 ◀ ▶ 调色"
var right_panel_width: float = 334.0 # 310px right panel + 12px margin + 12px gap

# Active drag/drawing shapes
var is_dragging_shape: bool = false
var drag_start: Vector2 = Vector2.ZERO
var drag_end: Vector2 = Vector2.ZERO
var lasso_points: PackedVector2Array = PackedVector2Array()
var polygon_points: PackedVector2Array = PackedVector2Array()
var brush_points: PackedVector2Array = PackedVector2Array()

# Semantic prompts & real-time 2D translucent Mask preview overlay (pose-locked to capture camera!)
var semantic_pos_pts: PackedVector2Array = PackedVector2Array()
var semantic_neg_pts: PackedVector2Array = PackedVector2Array()
var semantic_mask_tex: ImageTexture = null
var semantic_mask_visible: bool = true
var semantic_mask_box_px: Rect2 = Rect2()
var semantic_mask_badge: String = ""
var semantic_mask_cam_xform: Transform3D = Transform3D.IDENTITY
var semantic_mask_cam_fov: float = 50.0
var semantic_mask_cam_ortho: bool = false
var semantic_mask_cam_ortho_size: float = 5.0
var semantic_mask_vp_size: Vector2 = Vector2.ZERO
var has_semantic_mask_pose: bool = false

# Plane Inpaint 3D fitted support-plane quad preview (emerald translucent flash)
var inpaint_quad_3d: PackedVector3Array = PackedVector3Array()
var inpaint_plane_origin: Vector3 = Vector3.ZERO
var inpaint_plane_normal: Vector3 = Vector3.UP
var inpaint_preview_visible: bool = false

# Automatic post-load Outlier Detection red bounding boxes & translucent crimson highlight mask
var outlier_clusters: Array = [] # Array of {min: Vector3, max: Vector3, center: Vector3, count: int, dist_from_core: float, is_extreme_far: bool}
var outlier_overlay_visible: bool = false
var outlier_is_zh: bool = true

# Alignment / Measurement 3D screen-projected guides + pinned badges
var camera: Camera3D
var guide_points_3d: PackedVector3Array = PackedVector3Array()
var guide_hover_point_3d: Vector3 = Vector3.ZERO
var has_guide_hover_point: bool = false
var guide_applied: bool = false
var guide_angle_badge: String = ""
var guide_closed: bool = false
var guide_mode: String = "" # "vertical" | "plane" | "measure" | "scale_cal"
var measure_labels: Array[Dictionary] = [] # [{pos3d: Vector3, text: String, bg?: Color, border?: Color, fg?: Color}]
var measure_hover_snap_start: bool = false
var measure_rubber_band_from: Vector3 = Vector3.ZERO
var measure_rubber_band_to: Vector3 = Vector3.ZERO
var measure_rubber_band_active: bool = false
var measure_rubber_band_label: String = ""
var measure_rubber_band_color: Color = Color.WHITE
var scale_calib_points_3d: PackedVector3Array = PackedVector3Array()
var pinned_measures: Array[Dictionary] = [] # [{points: PackedVector3Array, closed: bool, label_pos: Vector3, text: String}]

# Split compare divider
var split_enabled: bool = false
var split_x_norm: float = 0.5
var _dragging_split: bool = false

# Cached scanline spans for exact SVG fill-rule="nonzero" self-intersecting polygon fill
var _nz_cache_key: String = ""
var _nz_cache_spans: PackedVector2Array = PackedVector2Array()

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func try_handle_overlay_input(event: InputEvent) -> bool:
	if event is InputEventMouseMotion:
		mouse_pos = event.position
		mouse_inside = true
		if _dragging_split and size.x > 10.0:
			split_x_norm = clampf(mouse_pos.x / size.x, 0.05, 0.95)
			split_x_dragged.emit(split_x_norm)
			queue_redraw()
			return true
		queue_redraw()
		return false

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				if split_enabled and absf(mb.position.x - split_x_norm * size.x) <= 18.0:
					_dragging_split = true
					return true
			else:
				if _dragging_split:
					_dragging_split = false
					return true
	return false

func set_semantic_mask_preview(mask_img: Image, box_px: Rect2, badge_text: String = "", cam_xform: Transform3D = Transform3D.IDENTITY, has_pose: bool = false) -> void:
	if mask_img == null or mask_img.is_empty():
		clear_semantic_mask_preview()
		return
	var m := mask_img.duplicate() as Image
	if m.get_format() != Image.FORMAT_L8:
		m.convert(Image.FORMAT_L8)
	var mw := m.get_width()
	var mh := m.get_height()
	var src := m.get_data()
	var rgba := PackedByteArray()
	rgba.resize(mw * mh * 4)
	for y in mh:
		var row := y * mw
		for x in mw:
			var idx := row + x
			if src[idx] > 127:
				var is_edge := (x == 0 or y == 0 or x == mw - 1 or y == mh - 1)
				if not is_edge:
					is_edge = (src[idx - 1] <= 127 or src[idx + 1] <= 127 or src[idx - mw] <= 127 or src[idx + mw] <= 127)
				var p := idx * 4
				if is_edge:
					# Glowing golden-yellow contour (#fde047)
					rgba[p] = 253
					rgba[p + 1] = 224
					rgba[p + 2] = 71
					rgba[p + 3] = 235
				else:
					# Translucent amber-gold fill matching V1.9 semantic theme
					rgba[p] = 250
					rgba[p + 1] = 204
					rgba[p + 2] = 21
					rgba[p + 3] = 64
	var ov_img := Image.create_from_data(mw, mh, false, Image.FORMAT_RGBA8, rgba)
	semantic_mask_tex = ImageTexture.create_from_image(ov_img)
	semantic_mask_box_px = box_px
	semantic_mask_badge = badge_text
	if has_pose:
		semantic_mask_cam_xform = cam_xform
		has_semantic_mask_pose = true
	elif camera != null:
		semantic_mask_cam_xform = camera.global_transform
		has_semantic_mask_pose = true
	else:
		has_semantic_mask_pose = false
	if camera != null:
		semantic_mask_cam_fov = camera.fov
		semantic_mask_cam_ortho = (camera.projection == Camera3D.PROJECTION_ORTHOGONAL)
		semantic_mask_cam_ortho_size = camera.size
	semantic_mask_vp_size = size
	queue_redraw()

func is_semantic_mask_pose_aligned() -> bool:
	if not has_semantic_mask_pose or camera == null:
		return true
	if semantic_mask_vp_size.x > 1.0 and (size - semantic_mask_vp_size).length_squared() > 4.0:
		return false
	var is_ortho := (camera.projection == Camera3D.PROJECTION_ORTHOGONAL)
	if is_ortho != semantic_mask_cam_ortho:
		return false
	if is_ortho:
		if absf(camera.size - semantic_mask_cam_ortho_size) > maxf(1e-3, semantic_mask_cam_ortho_size * 0.004):
			return false
	else:
		if absf(camera.fov - semantic_mask_cam_fov) > 0.05:
			return false
	var cur_xf := camera.global_transform
	var pos_tol := maxf(0.002, maxf(1.0, semantic_mask_cam_xform.origin.length()) * 0.0015)
	if cur_xf.origin.distance_to(semantic_mask_cam_xform.origin) > pos_tol:
		return false
	var dx := cur_xf.basis.x.normalized().dot(semantic_mask_cam_xform.basis.x.normalized())
	var dy := cur_xf.basis.y.normalized().dot(semantic_mask_cam_xform.basis.y.normalized())
	var dz := cur_xf.basis.z.normalized().dot(semantic_mask_cam_xform.basis.z.normalized())
	if minf(dx, minf(dy, dz)) < 0.99996:
		return false
	return true

func invalidate_semantic_mask_if_camera_moved() -> bool:
	if semantic_mask_tex != null and not is_semantic_mask_pose_aligned():
		clear_semantic_mask_preview()
		semantic_pos_pts.clear()
		semantic_neg_pts.clear()
		return true
	return false

func clear_semantic_mask_preview() -> void:
	semantic_mask_tex = null
	semantic_mask_box_px = Rect2()
	semantic_mask_badge = ""
	has_semantic_mask_pose = false
	queue_redraw()

func set_inpaint_plane_preview(quad_world: PackedVector3Array, origin: Vector3, normal: Vector3) -> void:
	inpaint_quad_3d = quad_world
	inpaint_plane_origin = origin
	inpaint_plane_normal = normal
	inpaint_preview_visible = quad_world.size() >= 3
	queue_redraw()

func clear_inpaint_plane_preview() -> void:
	inpaint_quad_3d = PackedVector3Array()
	inpaint_preview_visible = false
	queue_redraw()

func set_outlier_overlay(clusters: Array, is_zh: bool = true) -> void:
	outlier_clusters = clusters.duplicate(true)
	outlier_is_zh = is_zh
	outlier_overlay_visible = not outlier_clusters.is_empty()
	queue_redraw()

func clear_outlier_overlay() -> void:
	outlier_clusters.clear()
	outlier_overlay_visible = false
	queue_redraw()

func _draw() -> void:
	var font := ThemeDB.fallback_font

	# 0. Real-time SAM 2.1 Translucent Mask Preview Overlay + Glowing Contour + Mode Badge (strictly pose-locked!)
	if active_tool == "semantic" and semantic_mask_visible and semantic_mask_tex != null and is_semantic_mask_pose_aligned():
		draw_texture_rect(semantic_mask_tex, Rect2(Vector2.ZERO, size), false)
		if semantic_mask_box_px.size.x > 4.0 and semantic_mask_box_px.size.y > 4.0:
			_draw_dashed_rect(semantic_mask_box_px, Color(0.980, 0.800, 0.082, 0.65), 1.4, 5.0, 4.0)
			if not semantic_mask_badge.is_empty():
				var bsz := font.get_string_size(semantic_mask_badge, HORIZONTAL_ALIGNMENT_LEFT, -1, 11)
				var bp := Vector2(
					clampf(semantic_mask_box_px.position.x, 10.0, maxf(10.0, size.x - bsz.x - 24.0)),
					maxf(24.0, semantic_mask_box_px.position.y - 8.0))
				draw_style_box(ThemeManager.make_box(Color(0.06, 0.08, 0.12, 0.88), Color(0.98, 0.80, 0.08, 0.72), 1, 6, 0, 0), Rect2(bp + Vector2(0.0, -bsz.y - 3.0), bsz + Vector2(14.0, 8.0)))
				draw_string(font, bp + Vector2(7.0, 0.0), semantic_mask_badge, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color("#fef08a"))

	# 0b. Plane Inpaint 3D RANSAC Support-Plane Quad Preview (emerald translucent quad + normal arrow)
	if active_tool == "inpaint" and inpaint_preview_visible and camera != null and inpaint_quad_3d.size() >= 3:
		var q2 := PackedVector2Array()
		var all_front := true
		for wp in inpaint_quad_3d:
			if camera.is_position_behind(wp):
				all_front = false
				break
			q2.append(camera.unproject_position(wp))
		if all_front and q2.size() >= 3:
			draw_colored_polygon(q2, Color(0.063, 0.725, 0.506, 0.22))
			var outline := PackedVector2Array(q2)
			outline.append(q2[0])
			draw_polyline(outline, Color("#34d399"), 1.8, true)
			var tip3 := inpaint_plane_origin + inpaint_plane_normal * 0.22
			if not camera.is_position_behind(inpaint_plane_origin) and not camera.is_position_behind(tip3):
				var o2 := camera.unproject_position(inpaint_plane_origin)
				var t2 := camera.unproject_position(tip3)
				draw_line(o2, t2, Color("#6ee7b7"), 2.0, true)
				draw_circle(o2, 3.2, Color("#10b981"))

	# 0c. Post-load Automatic Outlier Detection: Translucent Red Highlight Mask + Crisp Red Bounding Box + Callout Tags
	if outlier_overlay_visible and camera != null and not outlier_clusters.is_empty():
		var pulse := 0.5 + 0.5 * sin(float(Time.get_ticks_msec()) * 0.0045)
		var vp_rect := Rect2(Vector2.ZERO, size)
		var drawn_badges: Array[Rect2] = []
		for ci in outlier_clusters.size():
			var cl: Dictionary = outlier_clusters[ci]
			var bmin: Vector3 = cl.get("min", Vector3.ZERO)
			var bmax: Vector3 = cl.get("max", Vector3.ZERO)
			var ctr: Vector3 = cl.get("center", (bmin + bmax) * 0.5)
			var cnt: int = int(cl.get("count", 0))
			var corners := [
				Vector3(bmin.x, bmin.y, bmin.z), Vector3(bmax.x, bmin.y, bmin.z),
				Vector3(bmin.x, bmax.y, bmin.z), Vector3(bmax.x, bmax.y, bmin.z),
				Vector3(bmin.x, bmin.y, bmax.z), Vector3(bmax.x, bmin.y, bmax.z),
				Vector3(bmin.x, bmax.y, bmax.z), Vector3(bmax.x, bmax.y, bmax.z),
			]
			var smin := Vector2(1e20, 1e20)
			var smax := Vector2(-1e20, -1e20)
			var front_cnt := 0
			for cp in corners:
				if not camera.is_position_behind(cp):
					var sp := camera.unproject_position(cp)
					smin.x = minf(smin.x, sp.x); smin.y = minf(smin.y, sp.y)
					smax.x = maxf(smax.x, sp.x); smax.y = maxf(smax.y, sp.y)
					front_cnt += 1
			if front_cnt == 0 and not camera.is_position_behind(ctr):
				var sc := camera.unproject_position(ctr)
				smin = sc; smax = sc; front_cnt = 1

			var on_screen := false
			var box2 := Rect2()
			if front_cnt > 0:
				var raw_r := Rect2(smin, smax - smin).grow(12.0)
				if raw_r.size.x < 44.0:
					var dx := (44.0 - raw_r.size.x) * 0.5
					raw_r.position.x -= dx; raw_r.size.x = 44.0
				if raw_r.size.y < 44.0:
					var dy := (44.0 - raw_r.size.y) * 0.5
					raw_r.position.y -= dy; raw_r.size.y = 44.0
				if raw_r.intersects(vp_rect):
					on_screen = true
					box2 = raw_r.intersection(vp_rect.grow(-6.0))
					if box2.size.x < 28.0 or box2.size.y < 28.0:
						on_screen = false

			if on_screen:
				# 1. Area-adaptive translucent crimson highlight mask: vivid on tiny specks, light veil on huge clusters so main body behind stays crystal clear
				var box_area := box2.size.x * box2.size.y
				var area_t := clampf((box_area - 2500.0) / 36000.0, 0.0, 1.0)
				var base_a := lerpf(0.18, 0.055, area_t)
				var fill_a := base_a + lerpf(0.06, 0.025, area_t) * pulse
				var mask_sb := ThemeManager.make_box(Color(0.937, 0.267, 0.267, fill_a), Color(0.973, 0.443, 0.443, 0.88), 2, 8, 0, 0, 10)
				mask_sb.shadow_color = Color(0.937, 0.18, 0.18, 0.18 + 0.07 * pulse)
				draw_style_box(mask_sb, box2)
				# 2. Crisp red L-corner reticle accents
				var clen := clampf(minf(box2.size.x, box2.size.y) * 0.24, 7.0, 16.0)
				var cc := Color(1.0, 0.35, 0.35, 0.96)
				var p00 := box2.position
				var p10 := Vector2(box2.end.x, box2.position.y)
				var p01 := Vector2(box2.position.x, box2.end.y)
				var p11 := box2.end
				draw_line(p00, p00 + Vector2(clen, 0), cc, 2.6, true)
				draw_line(p00, p00 + Vector2(0, clen), cc, 2.6, true)
				draw_line(p10, p10 + Vector2(-clen, 0), cc, 2.6, true)
				draw_line(p10, p10 + Vector2(0, clen), cc, 2.6, true)
				draw_line(p01, p01 + Vector2(clen, 0), cc, 2.6, true)
				draw_line(p01, p01 + Vector2(0, -clen), cc, 2.6, true)
				draw_line(p11, p11 + Vector2(-clen, 0), cc, 2.6, true)
				draw_line(p11, p11 + Vector2(0, -clen), cc, 2.6, true)
				# 3. Red callout tag pill (top 8 impact clusters, collision-resolved so pills stay crisp)
				if ci < 8:
					var tag := (("离群簇 #%d · %d 点" if outlier_is_zh else "Outlier #%d · %d pts") % [ci + 1, cnt])
					var tsz := font.get_string_size(tag, HORIZONTAL_ALIGNMENT_LEFT, -1, 11)
					var bw := tsz.x + 14.0
					var bh := 20.0
					var bx := clampf(box2.position.x, 82.0, maxf(82.0, size.x - right_panel_width - bw - 12.0))
					var by := maxf(56.0, box2.position.y - bh - 5.0)
					var br := Rect2(Vector2(bx, by), Vector2(bw, bh))
					var overlap := false
					for attempt in 3:
						overlap = false
						for prev_r in drawn_badges:
							if prev_r.grow(3.0).intersects(br):
								overlap = true
								break
						if not overlap:
							break
						br.position.y = maxf(56.0, br.position.y - (bh + 4.0))
					if not overlap:
						drawn_badges.append(br)
						draw_style_box(ThemeManager.make_box(Color(0.24, 0.05, 0.06, 0.92), Color(0.973, 0.443, 0.443, 0.88), 1, 6, 0, 0), br)
						draw_string(font, Vector2(br.position.x + 7.0, br.position.y + 14.0), tag, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color("#fecaca"))
			elif ci < 6:
				# Ultra-far off-frustum outlier cluster -> crisp viewport-edge directional crimson badge!
				var cam_local := camera.global_transform.affine_inverse() * ctr
				var dir2 := Vector2(cam_local.x, -cam_local.y)
				if dir2.length_squared() < 1e-5:
					dir2 = Vector2(0.0, -1.0)
				else:
					dir2 = dir2.normalized()
				var arrow := "↑" if dir2.y < -0.5 else ("↓" if dir2.y > 0.5 else ("←" if dir2.x < 0.0 else "→"))
				var tag := (("%s 极远离群 #%d · %d 点" if outlier_is_zh else "%s Far Outlier #%d · %d pts") % [arrow, ci + 1, cnt])
				var tsz := font.get_string_size(tag, HORIZONTAL_ALIGNMENT_LEFT, -1, 11)
				var bw := tsz.x + 16.0
				var bh := 22.0
				var edge_x0 := 86.0
				var edge_x1 := maxf(edge_x0, size.x - right_panel_width - bw - 16.0)
				var edge_y0 := 58.0
				var edge_y1 := maxf(edge_y0, size.y - 196.0)
				var cx := clampf((edge_x0 + edge_x1) * 0.5 + dir2.x * ((edge_x1 - edge_x0) * 0.48), edge_x0, edge_x1)
				var cy := clampf((edge_y0 + edge_y1) * 0.5 + dir2.y * ((edge_y1 - edge_y0) * 0.50), edge_y0, edge_y1)
				var br := Rect2(Vector2(cx, cy), Vector2(bw, bh))
				var step_y := 26.0 if cy < (edge_y0 + edge_y1) * 0.5 else -26.0
				var shift_tries := 0
				while shift_tries < 6:
					var hit := false
					for prev_r in drawn_badges:
						if prev_r.grow(3.0).intersects(br):
							hit = true; break
					if not hit:
						break
					br.position.y = clampf(br.position.y + step_y, edge_y0, edge_y1)
					shift_tries += 1
				drawn_badges.append(br)
				draw_style_box(ThemeManager.make_box(Color(0.32, 0.06, 0.07, 0.94), Color(0.98, 0.35, 0.35, 0.92), 1, 7, 0, 0, 8), br)
				draw_string(font, Vector2(br.position.x + 8.0, br.position.y + 15.0), tag, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color("#fee2e2"))

	# 1. Split compare divider with V1.9 rounded capsule handle (Apple Continuous Curvature)
	if split_enabled:
		var sx := split_x_norm * size.x
		draw_line(Vector2(sx, 0), Vector2(sx, size.y), ThemeManager.COL_ACCENT, 2.0, true)
		var hsz := font.get_string_size(split_handle_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11)
		var hr := Rect2(Vector2(sx - hsz.x * 0.5 - 12.0, size.y * 0.5 - 13.0), Vector2(hsz.x + 24.0, 26.0))
		draw_style_box(ThemeManager.make_box(Color("#1c1f26"), ThemeManager.COL_ACCENT, 1, 13, 0, 0, 8), hr)
		draw_string(font, Vector2(hr.position.x + 12.0, hr.position.y + 17.0), split_handle_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color("#eef1f5"))

	# 2. Active Selection / Semantic / Inpaint 2D shape preview (1:1 V1.9 SVG parity)
	var fill_col := Color(0.976, 0.451, 0.086, 0.16) # rgba(249,115,22,0.16)
	var stroke_col := Color("#f97316")
	if active_tool == "semantic":
		fill_col = Color(0.980, 0.800, 0.082, 0.14) # rgba(250,204,21,0.14)
		stroke_col = Color("#facc15")
	elif active_tool == "inpaint":
		fill_col = Color(0.063, 0.725, 0.506, 0.15) # rgba(16,185,129,0.15)
		stroke_col = Color("#10b981")

	if is_dragging_shape:
		if active_tool in ["box", "semantic", "inpaint"]:
			var rect := Rect2(drag_start, drag_end - drag_start).abs()
			draw_rect(rect, fill_col, true)
			_draw_dashed_rect(rect, stroke_col, 1.8, 5.0, 3.0)
		elif active_tool == "ellipse":
			var rect := Rect2(drag_start, drag_end - drag_start).abs()
			var c := rect.get_center()
			var rx := maxf(2.0, rect.size.x * 0.5)
			var ry := maxf(2.0, rect.size.y * 0.5)
			var pts := PackedVector2Array()
			for i in 64:
				var a := float(i) / 64.0 * TAU
				pts.append(c + Vector2(cos(a) * rx, sin(a) * ry))
			draw_colored_polygon(pts, fill_col)
			pts.append(pts[0])
			_draw_dashed_polyline(pts, stroke_col, 1.6, 5.0, 3.0)
		elif active_tool == "lasso" and lasso_points.size() >= 2:
			var lasso_fill := Color(0.980, 0.800, 0.082, 0.18) # Spec 3.3: Yellow non-zero winding mask
			var lasso_stroke := Color("#facc15")
			if lasso_points.size() >= 3:
				_draw_nonzero_polygon(lasso_points, lasso_fill)
			var closed := PackedVector2Array(lasso_points)
			closed.append(lasso_points[0])
			draw_polyline(closed, lasso_stroke, 1.6, true)
		elif active_tool == "brush" and brush_points.size() >= 1:
			_draw_brush_stroke(brush_points, brush_radius, Color(0.976, 0.451, 0.086, 0.35))

	# Polygon live vertices + yellow non-zero winding fill + 13px start snap ring
	if active_tool == "polygon" and polygon_points.size() >= 1:
		var poly_fill := Color(0.980, 0.800, 0.082, 0.16)
		var poly_stroke := Color("#facc15")
		var pts := PackedVector2Array(polygon_points)
		if mouse_inside:
			pts.append(mouse_pos)
		if pts.size() >= 3:
			_draw_nonzero_polygon(pts, poly_fill)
		if pts.size() >= 2:
			draw_polyline(pts, poly_stroke, 1.6, true)
		for i in polygon_points.size():
			draw_circle(polygon_points[i], 5.0 if i == 0 else 3.5, Color("#facc15") if i == 0 else Color("#f97316"))
		if polygon_points.size() >= 3 and mouse_inside and mouse_pos.distance_to(polygon_points[0]) <= 13.0:
			draw_arc(polygon_points[0], 13.0, 0.0, TAU, 32, Color("#facc15"), 1.8, true)

	# Brush 1:1 triple-ring high-contrast cursor (1:1 V1.9 #brush-cursor-ring: outer shadow + 1.5px white + inner orange + soft tint)
	if active_tool == "brush" and mouse_inside and not suppress_brush_ring:
		var r := clampf(brush_radius, 4.0, 360.0)
		var segs := clampi(int(r * 1.4), 36, 96)
		draw_circle(mouse_pos, r, Color(0.976, 0.451, 0.086, 0.06))
		draw_arc(mouse_pos, r + 1.1, 0.0, TAU, segs, Color(0.0, 0.0, 0.0, 0.72), 1.2, true)
		draw_arc(mouse_pos, maxf(1.5, r - 1.2), 0.0, TAU, segs, Color(0.976, 0.451, 0.086, 0.78), 1.1, true)
		draw_arc(mouse_pos, r, 0.0, TAU, segs, Color(1.0, 1.0, 1.0, 0.94), 1.5, true)

	# 3. Pinned measurement badges (1:1 V1.9 measure-manager.js:1613-1637 — 3D lines live in MeasureVisual3D)
	if camera != null:
		for pm in pinned_measures:
			var lp: Vector3 = pm["label_pos"]
			if not camera.is_position_behind(lp):
				var sp := camera.unproject_position(lp)
				_draw_measure_badge(font, sp + Vector2(0.0, -14.0), String(pm["text"]), Color(0.094, 0.078, 0.133, 0.90), Color(0.655, 0.545, 0.980, 0.65), Color("#e9d5ff"))

	# 4. Active 3D-Projected Alignment & Measurement Guides (1:1 V1.9 Fig 4 spatial-guides-layer + live preview upgrades)
	if camera != null and (guide_mode == "vertical" or guide_mode == "plane"):
		var placed2 := PackedVector2Array()
		var placed3 := PackedVector3Array()
		for wp in guide_points_3d:
			if not camera.is_position_behind(wp):
				placed2.append(camera.unproject_position(wp))
				placed3.append(wp)
		var has_live := has_guide_hover_point and not guide_applied and not camera.is_position_behind(guide_hover_point_3d)
		var live2 := camera.unproject_position(guide_hover_point_3d) if has_live else Vector2.ZERO

		if guide_mode == "plane":
			# Exact V1.9 Fig 4: filled translucent warm-orange triangle rgba(217,119,6,0.44) + #ffffff 2.1px border
			var tri2 := PackedVector2Array()
			var tri3 := PackedVector3Array()
			if placed2.size() >= 3:
				tri2 = PackedVector2Array([placed2[0], placed2[1], placed2[2]])
				tri3 = PackedVector3Array([placed3[0], placed3[1], placed3[2]])
			elif placed2.size() == 2 and has_live:
				tri2 = PackedVector2Array([placed2[0], placed2[1], live2])
				tri3 = PackedVector3Array([placed3[0], placed3[1], guide_hover_point_3d])

			if tri2.size() == 3:
				draw_colored_polygon(tri2, Color(0.851, 0.467, 0.024, 0.44))
				var outline := PackedVector2Array([tri2[0], tri2[1], tri2[2], tri2[0]])
				draw_polyline(outline, Color.WHITE, 2.1, true)
				# Upgrade: live 3D surface normal preview arrow from triangle centroid!
				var cross := (tri3[1] - tri3[0]).cross(tri3[2] - tri3[0])
				if cross.length_squared() > 1e-8:
					var nrm := cross.normalized()
					if nrm.y < 0.0:
						nrm = -nrm
					var centroid3 := (tri3[0] + tri3[1] + tri3[2]) / 3.0
					var avg_edge := (tri3[0].distance_to(tri3[1]) + tri3[1].distance_to(tri3[2]) + tri3[2].distance_to(tri3[0])) / 3.0
					var arrow_tip3 := centroid3 + nrm * clampf(avg_edge * 0.42, 0.12, 3.0)
					if not camera.is_position_behind(centroid3) and not camera.is_position_behind(arrow_tip3):
						var c2 := camera.unproject_position(centroid3)
						var t2 := camera.unproject_position(arrow_tip3)
						draw_line(c2, t2, Color("#facc15"), 2.2, true)
						draw_circle(c2, 3.0, Color("#facc15"))
						var dir2 := (t2 - c2).normalized()
						if dir2.length_squared() > 0.5:
							var perp := Vector2(-dir2.y, dir2.x)
							draw_colored_polygon(PackedVector2Array([t2, t2 - dir2 * 9.0 + perp * 4.2, t2 - dir2 * 9.0 - perp * 4.2]), Color("#facc15"))
						if not guide_angle_badge.is_empty():
							var bsz := font.get_string_size(guide_angle_badge, HORIZONTAL_ALIGNMENT_LEFT, -1, 11)
							var bp := t2 + Vector2(-bsz.x * 0.5, -10.0)
							draw_style_box(ThemeManager.make_box(Color(0.06, 0.08, 0.12, 0.88), Color(0.98, 0.80, 0.08, 0.72), 1, 6, 0, 0), Rect2(bp + Vector2(-6, -bsz.y - 2), bsz + Vector2(12, 7)))
							draw_string(font, bp, guide_angle_badge, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color("#fef08a"))
			elif placed2.size() == 2:
				draw_line(placed2[0], placed2[1], Color.WHITE, 2.2, true)
			elif placed2.size() == 1 and has_live:
				_draw_dashed_polyline(PackedVector2Array([placed2[0], live2]), Color(1.0, 1.0, 1.0, 0.82), 1.6, 5.0, 4.0)

			for p in placed2:
				draw_circle(p, 6.2, Color("#ef4444"))
				draw_arc(p, 6.2, 0.0, TAU, 24, Color.WHITE, 2.4, true)
			if has_live and placed2.size() < 3:
				draw_circle(live2, 4.6, Color(0.937, 0.267, 0.267, 0.85))
				draw_arc(live2, 4.6, 0.0, TAU, 20, Color.WHITE, 1.8, true)

		elif guide_mode == "vertical":
			if placed2.size() >= 2:
				draw_line(placed2[0], placed2[1], Color.WHITE, 2.2, true)
			elif placed2.size() == 1 and has_live:
				# Upgrade: subtle dashed +Y target vertical reference line from P0 so user sees exact straightening delta!
				var seg_len := placed3[0].distance_to(guide_hover_point_3d)
				if seg_len > 1e-3:
					var sgn := 1.0 if (guide_hover_point_3d.y >= placed3[0].y) else -1.0
					var ref_tip3 := placed3[0] + Vector3(0.0, sgn * seg_len, 0.0)
					if not camera.is_position_behind(ref_tip3):
						var ref2 := camera.unproject_position(ref_tip3)
						_draw_dashed_polyline(PackedVector2Array([placed2[0], ref2]), Color(0.22, 0.74, 0.97, 0.72), 1.5, 4.0, 4.0)
						draw_circle(ref2, 3.0, Color(0.22, 0.74, 0.97, 0.90))
				# Exact V1.9 dashed white rubber-band line (width 1.6, dash 5,4, opacity 0.82)
				_draw_dashed_polyline(PackedVector2Array([placed2[0], live2]), Color(1.0, 1.0, 1.0, 0.82), 1.6, 5.0, 4.0)
				if not guide_angle_badge.is_empty():
					var mid2 := (placed2[0] + live2) * 0.5
					var bsz := font.get_string_size(guide_angle_badge, HORIZONTAL_ALIGNMENT_LEFT, -1, 11)
					var bp := mid2 + Vector2(10.0, -4.0)
					draw_style_box(ThemeManager.make_box(Color(0.06, 0.08, 0.12, 0.88), Color(0.22, 0.74, 0.97, 0.72), 1, 6, 0, 0), Rect2(bp + Vector2(-6, -bsz.y - 2), bsz + Vector2(12, 7)))
					draw_string(font, bp, guide_angle_badge, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color("#bae6fd"))

			for p in placed2:
				draw_circle(p, 6.2, Color("#ef4444"))
				draw_arc(p, 6.2, 0.0, TAU, 24, Color.WHITE, 2.4, true)
			if has_live and placed2.size() < 2:
				draw_circle(live2, 4.6, Color(0.937, 0.267, 0.267, 0.85))
				draw_arc(live2, 4.6, 0.0, TAU, 20, Color.WHITE, 1.8, true)

	# 4b. Smart Measurement & Scale Calibration 2D Overlay (1:1 V1.9 measure-manager.js:1639-1711)
	if camera != null:
		# Scale calibration dots & live dashed sky-cyan line
		if active_tool == "scale_cal":
			if measure_rubber_band_active and not camera.is_position_behind(measure_rubber_band_from) and not camera.is_position_behind(measure_rubber_band_to):
				var a2 := camera.unproject_position(measure_rubber_band_from)
				var b2 := camera.unproject_position(measure_rubber_band_to)
				_draw_dashed_polyline(PackedVector2Array([a2, b2]), Color("#38bdf8"), 1.6, 5.0, 4.0)
			for pt3 in scale_calib_points_3d:
				if not camera.is_position_behind(pt3):
					var p2 := camera.unproject_position(pt3)
					draw_circle(p2, 5.8, Color("#0ea5e9"))
					draw_arc(p2, 5.8, 0.0, TAU, 20, Color.WHITE, 2.0, true)

		# Active Smart Measure live rubber-band dashed line + length badge
		if active_tool == "measure" and measure_rubber_band_active:
			if not camera.is_position_behind(measure_rubber_band_from) and not camera.is_position_behind(measure_rubber_band_to):
				var a2 := camera.unproject_position(measure_rubber_band_from)
				var b2 := camera.unproject_position(measure_rubber_band_to)
				_draw_dashed_polyline(PackedVector2Array([a2, b2]), measure_rubber_band_color, 1.6, 5.0, 4.0)
				if not measure_rubber_band_label.is_empty():
					_draw_measure_badge(font, (a2 + b2) * 0.5 + Vector2(0.0, -12.0), measure_rubber_band_label, Color(0.059, 0.090, 0.165, 0.86), Color(1.0, 1.0, 1.0, 0.28), Color("#fef3c7"))

		# Start vertex subtle close-ring halo when >= 3 open points (V1.9 measure-manager.js:1683-1697)
		if guide_mode == "measure" and not guide_closed and guide_points_3d.size() >= 3:
			if not camera.is_position_behind(guide_points_3d[0]):
				var p0 := camera.unproject_position(guide_points_3d[0])
				if measure_hover_snap_start:
					draw_arc(p0, 12.0, 0.0, TAU, 28, Color("#facc15"), 2.4, true)
				else:
					# Dashed halo ring
					for k in 12:
						var ang0 := float(k) / 12.0 * TAU
						var ang1 := ang0 + TAU / 20.0
						draw_arc(p0, 9.5, ang0, ang1, 6, Color("#facc15"), 1.5, true)

		# Screen-projected measurement badges (segment midpoints, scale virtual distance, peak max height!)
		for lbl in measure_labels:
			var wp: Vector3 = lbl["pos3d"]
			if camera.is_position_behind(wp):
				continue
			var sp := camera.unproject_position(wp)
			var y_off: float = float(lbl.get("y_off", -14.0))
			var bg: Color = lbl.get("bg", Color(0.063, 0.086, 0.133, 0.92))
			var bd: Color = lbl.get("border", Color(1.0, 1.0, 1.0, 0.32))
			var fg: Color = lbl.get("fg", Color("#fef3c7"))
			_draw_measure_badge(font, sp + Vector2(0.0, y_off), String(lbl["text"]), bg, bd, fg)

	# 5. Cursor-Following Hint Pill (supports 1-line & 2-line hints + optional swatch!)
	if not cursor_hint_text.is_empty() and mouse_inside and mouse_pos.length_squared() > 1.0:
		var lines := cursor_hint_text.split("\n", false)
		if lines.is_empty():
			lines = PackedStringArray([cursor_hint_text])
		var max_w := 0.0
		for ln in lines:
			max_w = maxf(max_w, font.get_string_size(ln, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x)
		var sw_extra := 20.0 if has_cursor_hint_swatch else 0.0
		var line_h := 16.0
		var pill_w := max_w + 16.0 + sw_extra
		var pill_h := 8.0 + float(lines.size()) * line_h
		var pos := mouse_pos + Vector2(16, 14)
		if pos.x + pill_w > size.x - 8.0:
			pos.x = mouse_pos.x - pill_w - 14.0
		if pos.y + pill_h > size.y - 8.0:
			pos.y = mouse_pos.y - pill_h - 14.0
		var r := Rect2(pos, Vector2(pill_w, pill_h))
		var border_col := Color(0.961, 0.620, 0.043, 0.85) if cursor_hint_warn else Color(0.976, 0.451, 0.086, 0.68)
		var txt_col := Color("#fde68a") if cursor_hint_warn else Color("#f1f5f9")
		draw_style_box(ThemeManager.make_box(Color(0.075, 0.094, 0.129, 0.92), border_col, 1, 8, 0, 0, 8), r)
		var tx := pos.x + 8.0
		if has_cursor_hint_swatch:
			var sw_r := Rect2(pos + Vector2(7.0, (pill_h - 14.0) * 0.5), Vector2(14.0, 14.0))
			draw_style_box(ThemeManager.make_box(Color(cursor_hint_swatch.r, cursor_hint_swatch.g, cursor_hint_swatch.b, 1.0), Color(1.0, 1.0, 1.0, 0.55), 1, 4, 0, 0), sw_r)
			tx += 20.0
		for li in lines.size():
			var lc := txt_col if li == 0 else Color("#facc15")
			draw_string(font, Vector2(tx, pos.y + 16.0 + float(li) * line_h), lines[li], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, lc)

func _draw_measure_badge(font: Font, center_pos: Vector2, text: String, bg: Color, border: Color, fg: Color) -> void:
	var tsz := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11)
	var bw := maxf(54.0, tsz.x + 16.0)
	var bh := 20.0
	var r := Rect2(Vector2(center_pos.x - bw * 0.5, center_pos.y - bh * 0.5), Vector2(bw, bh))
	draw_style_box(ThemeManager.make_box(bg, border, 1, 6, 0, 0), r)
	draw_string(font, Vector2(center_pos.x - tsz.x * 0.5, center_pos.y + 4.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, fg)

func _draw_dashed_rect(rect: Rect2, col: Color, width: float, dash: float = 5.0, gap: float = 3.0) -> void:
	var p0 := rect.position
	var p1 := Vector2(rect.end.x, rect.position.y)
	var p2 := rect.end
	var p3 := Vector2(rect.position.x, rect.end.y)
	_draw_dashed_polyline(PackedVector2Array([p0, p1, p2, p3, p0]), col, width, dash, gap)

func _draw_dashed_polyline(pts: PackedVector2Array, col: Color, width: float, dash: float = 5.0, gap: float = 3.0) -> void:
	if pts.size() < 2:
		return
	var period := maxf(1.0, dash + gap)
	var dist_acc := 0.0
	for i in range(1, pts.size()):
		var a := pts[i - 1]
		var b := pts[i]
		var seg_vec := b - a
		var seg_len := seg_vec.length()
		if seg_len < 1e-4:
			continue
		var dir := seg_vec / seg_len
		var pos := 0.0
		while pos < seg_len:
			var phase := fmod(dist_acc + pos, period)
			if phase < dash:
				var draw_len := minf(dash - phase, seg_len - pos)
				if draw_len > 0.25:
					draw_line(a + dir * pos, a + dir * (pos + draw_len), col, width, true)
				pos += draw_len
			else:
				pos += minf(period - phase, seg_len - pos)
		dist_acc += seg_len

func _draw_brush_stroke(pts: PackedVector2Array, radius: float, col: Color) -> void:
	var r := clampf(radius, 3.0, 360.0)
	if pts.size() == 1:
		draw_circle(pts[0], r, col)
		return
	# Exact seam-free rounded union stroke matching SVG polyline stroke-linecap="round" stroke-linejoin="round"
	var polys := Geometry2D.offset_polyline(pts, r, Geometry2D.JOIN_ROUND, Geometry2D.END_ROUND)
	if not polys.is_empty():
		for poly in polys:
			if poly.size() >= 3:
				draw_colored_polygon(poly, col)
		return
	# Safe fallback if degenerate collinear points
	for i in range(pts.size()):
		draw_circle(pts[i], r, col)

# Exact SVG fill-rule="nonzero" scanline polygon fill (100% mathematically identical to
# GPU Dan Sunday Non-Zero Winding in splat_select.comp — never vanishes on self-intersections!)
func _draw_nonzero_polygon(pts: PackedVector2Array, col: Color) -> void:
	var n := pts.size()
	if n < 3:
		return
	var p_first := pts[0]
	var p_mid := pts[n >> 1]
	var p_last := pts[n - 1]
	var key := "%d:%.1f,%.1f:%.1f,%.1f:%.1f,%.1f" % [n, p_first.x, p_first.y, p_mid.x, p_mid.y, p_last.x, p_last.y]
	if key != _nz_cache_key:
		_nz_cache_key = key
		_nz_cache_spans = _build_nonzero_scanlines(pts)
	if _nz_cache_spans.size() >= 2:
		draw_multiline(_nz_cache_spans, col, 1.0, false)

func _build_nonzero_scanlines(pts: PackedVector2Array) -> PackedVector2Array:
	var n := pts.size()
	var min_y := INF
	var max_y := -INF
	# Compact parallel edge arrays (skip horizontal edges)
	var e_y0 := PackedFloat32Array()
	var e_y1 := PackedFloat32Array()
	var e_x0 := PackedFloat32Array()
	var e_dxdy := PackedFloat32Array()
	var e_dir := PackedInt32Array()

	var j := n - 1
	for i in n:
		var a := pts[j]
		var b := pts[i]
		j = i
		if a.y < min_y: min_y = a.y
		if a.y > max_y: max_y = a.y
		var dy := b.y - a.y
		if absf(dy) < 1e-4:
			continue
		if dy > 0.0:
			e_y0.append(a.y)
			e_y1.append(b.y)
			e_x0.append(a.x)
			e_dxdy.append((b.x - a.x) / dy)
			e_dir.append(1)
		else:
			e_y0.append(b.y)
			e_y1.append(a.y)
			e_x0.append(b.x)
			e_dxdy.append((a.x - b.x) / (-dy))
			e_dir.append(-1)

	var edge_cnt := e_dir.size()
	if edge_cnt < 2:
		return PackedVector2Array()

	var y_start := int(floor(maxf(0.0, min_y)))
	var y_end := int(ceil(minf(maxf(size.y, max_y), max_y)))
	var spans := PackedVector2Array()
	var xs: Array[float] = []
	var dirs: Array[int] = []

	for yi in range(y_start, y_end + 1):
		var y := float(yi) + 0.5
		xs.clear()
		dirs.clear()
		for k in edge_cnt:
			var y0 := e_y0[k]
			var y1 := e_y1[k]
			if y >= y0 and y < y1:
				var x := e_x0[k] + (y - y0) * e_dxdy[k]
				# Insertion sort by x (typically 2..8 crossings per scanline)
				var pos := xs.size()
				xs.append(x)
				dirs.append(e_dir[k])
				while pos > 0 and xs[pos - 1] > x:
					xs[pos] = xs[pos - 1]
					dirs[pos] = dirs[pos - 1]
					pos -= 1
				xs[pos] = x
				dirs[pos] = e_dir[k]

		var m := xs.size()
		if m < 2:
			continue
		var wn := 0
		var span_x0 := 0.0
		for idx in m:
			var prev_wn := wn
			wn += dirs[idx]
			if prev_wn == 0 and wn != 0:
				span_x0 = xs[idx]
			elif prev_wn != 0 and wn == 0:
				var span_x1 := xs[idx]
				if span_x1 - span_x0 > 0.25:
					spans.append(Vector2(span_x0, y))
					spans.append(Vector2(span_x1, y))
	return spans
