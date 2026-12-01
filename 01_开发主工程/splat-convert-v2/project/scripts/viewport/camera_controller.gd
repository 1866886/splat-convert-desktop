class_name SplatCameraController
extends Node

## 1:1 Port of V1.9 ui/camera-controller.js (DualCameraController) + vendor/OrbitControls.js
## - Strict +Y-up Smooth Dual Camera Controller (ReSplat-grade quintic feel):
##   * Orbit mode: frame-rate-independent damped revolve (dampingFactor=0.14 @60Hz),
##     1:1 screen-space damped pan, silky exponential scroll-wheel zoom (exp(dy*0.00145),
##     blend 1 - exp(-15*dt)), Shift/Ctrl modifier swap (Orbit <-> Pan), drawing-tool RMB orbit.
##   * Fly mode: damped mouse look (sens=0.0036, blend 1 - exp(-24*dt)), screen-space pan,
##     smooth wheel forward/back impulse, inertia WASD/QE/Arrows (-14 accel / -10 decel,
##     Shift 2.8x / Alt 0.3x), roundNiceSpeed calibration from initial model span.
##   * Pose Transitions: quintic ease-out ((t-1)^5 + 1) SPHERICAL flight for Axis Sphere
##     snaps & Space fit-to-scene (with pole-safe up interpolation for +/-Y), and LINEAR
##     direction/distance-preserving glide for double-click focal point focus.

signal mode_changed(is_fly: bool)
signal ortho_changed(is_ortho: bool)
signal fly_speed_changed(speed: float, default_speed: float)
signal fly_speed_config_changed(cfg: Dictionary)
signal double_clicked_viewport(screen_pos: Vector2)
signal right_clicked_short(screen_pos: Vector2)

const MIN_POLAR_ANGLE := 0.002
const MAX_POLAR_ANGLE := PI - 0.002
const DAMPING_FACTOR_60HZ := 0.14
const FLY_LOOK_SENS := 0.0036
const FLY_PITCH_LIMIT := 1.55

var camera: Camera3D
var rd_engine: SplatRDEngine
var viewport_control: Control

# Orbit spherical & target state (+Y-up: yaw=theta from +Z around +Y, pitch=PI/2 - phi)
var target: Vector3 = Vector3.ZERO
var distance: float = 5.0
var yaw: float = 0.65
var pitch: float = 0.35
var camera_up: Vector3 = Vector3.UP
var scene_span: float = 4.0

# Orbit damping accumulators (exact OrbitControls.js sphericalDelta + panOffset)
var enable_damping: bool = true
var rotate_speed: float = 1.0
var pan_speed: float = 1.0
var _spherical_delta_theta: float = 0.0
var _spherical_delta_phi: float = 0.0
var _pan_offset: Vector3 = Vector3.ZERO

# Silky exponential wheel zoom targets (negative = settled/inactive)
var _zoom_target_dist: float = -1.0
var _zoom_target_ortho_size: float = -1.0
var _wheel_active_timer: float = 0.0

# Camera modes & Fly calibration (exact V1.9 DualCameraController fields)
var is_fly: bool = false
var is_ortho: bool = false
var drawing_tool_active: bool = false
var fly_min_speed: float = 0.08
var fly_default_speed: float = 0.85
var fly_max_speed: float = 4.5
var fly_step: float = 0.05
var fly_speed: float = 0.85
var calibrated_span: float = 4.0

# Fly smooth look & velocity state
var _fly_yaw: float = 0.0
var _fly_pitch: float = 0.0
var _fly_target_yaw: float = 0.0
var _fly_target_pitch: float = 0.0
var _fly_vel: Vector3 = Vector3.ZERO
var _fly_drag_btn: int = -1

# Quintic pose flight state ("spherical" | "linear")
var _pose_active: bool = false
var _pose_kind: String = "spherical"
var _pose_elapsed: float = 0.0
var _pose_duration: float = 0.30
var _pose_start_target: Vector3 = Vector3.ZERO
var _pose_end_target: Vector3 = Vector3.ZERO
var _pose_start_pos: Vector3 = Vector3.ZERO
var _pose_end_pos: Vector3 = Vector3.ZERO
var _pose_s_azim: float = 0.0
var _pose_d_azim: float = 0.0
var _pose_s_elev: float = 0.0
var _pose_e_elev: float = 0.0
var _pose_start_dist: float = 5.0
var _pose_end_dist: float = 5.0
var _pose_start_up: Vector3 = Vector3.UP
var _pose_end_up: Vector3 = Vector3.UP

# Pointer & interaction tracking
var _orbit_state: int = 0 # 0=NONE, 1=ROTATE, 2=PAN
var _orbit_btn: int = -1
var _rmb_press_pos: Vector2 = Vector2.ZERO
var _rmb_moved: float = 0.0
var _last_click_ms: int = 0
var _last_click_pos: Vector2 = Vector2.ZERO
var _interacting: bool = false

static func quintic_ease_out(t: float) -> float:
	var u := clampf(t, 0.0, 1.0) - 1.0
	return u * u * u * u * u + 1.0

static func normalize_angle_delta(delta: float) -> float:
	var d := fmod(delta, TAU)
	if d > PI:
		d -= TAU
	elif d < -PI:
		d += TAU
	return d

static func round_nice_speed(v: float) -> float:
	if not is_finite(v) or v <= 0.0:
		return 0.1
	var exp_val := floorf(log(v) / log(10.0))
	var base := pow(10.0, exp_val)
	var mant := v / base
	var snapped := maxf(1.0, roundf(mant * 2.0) * 0.5)
	var raw := snapped * base
	# 3 significant digits matching V1.9 toPrecision(3)
	var scale := pow(10.0, 2.0 - exp_val)
	return roundf(raw * scale) / scale

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_orbit_state = 0
		_orbit_btn = -1
		_fly_drag_btn = -1
		_fly_vel = Vector3.ZERO
		_set_interacting(false)

func setup(p_cam: Camera3D, p_engine: SplatRDEngine, p_vp_ctrl: Control) -> void:
	camera = p_cam
	rd_engine = p_engine
	viewport_control = p_vp_ctrl
	if camera != null:
		camera.fov = 50.0
	_apply_orbit_transform()

func set_scene_scale(span: float) -> void:
	scene_span = clampf(span if is_finite(span) and span > 0.0 else 4.0, 0.15, 2000.0)

func calibrate_fly_speed_from_span(span: float) -> Dictionary:
	var s := maxf(0.15, span if is_finite(span) and span > 0.0 else 4.0)
	calibrated_span = s
	var def_spd := round_nice_speed(maxf(0.05, s * 0.18))
	var max_spd := round_nice_speed(maxf(def_spd * 5.0, s * 1.0))
	var step_v := round_nice_speed(maxf(0.005, max_spd / 100.0))
	var raw_min := maxf(step_v, minf(def_spd * 0.1, def_spd * 0.25))
	var min_spd := snappedf(maxf(1.0, roundf(raw_min / step_v)) * step_v, 0.0001)
	fly_min_speed = min_spd
	fly_default_speed = def_spd
	fly_max_speed = max_spd
	fly_step = step_v
	fly_speed = def_spd
	var cfg := get_fly_speed_config()
	fly_speed_changed.emit(fly_speed, fly_default_speed)
	fly_speed_config_changed.emit(cfg)
	return cfg

func get_fly_speed_config() -> Dictionary:
	return {
		"min": fly_min_speed,
		"max": fly_max_speed,
		"step": fly_step,
		"default_speed": fly_default_speed,
		"value": fly_speed,
		"span": calibrated_span,
	}

static func format_fly_speed_mps(v: float) -> String:
	if v >= 100.0:
		return "%d m/s" % roundi(v)
	if v >= 10.0:
		return "%.1f m/s" % v
	return "%.2f m/s" % v

func is_animating() -> bool:
	return _pose_active or _zoom_target_dist > 0.0 or _zoom_target_ortho_size > 0.0 \
		or _fly_vel.length_squared() > 1e-8 \
		or absf(_spherical_delta_theta) > 1e-6 or absf(_spherical_delta_phi) > 1e-6 \
		or _pan_offset.length_squared() > 1e-10 or _interacting

func cancel_animation() -> void:
	_pose_active = false
	_zoom_target_dist = -1.0
	_zoom_target_ortho_size = -1.0

func snap_immediate() -> void:
	cancel_animation()
	_spherical_delta_theta = 0.0
	_spherical_delta_phi = 0.0
	_pan_offset = Vector3.ZERO
	_fly_vel = Vector3.ZERO
	_set_interacting(false)

func focus_bounds(bmin: Vector3, bmax: Vector3, animate: bool = true, calibrate_fly: bool = true) -> void:
	var c := (bmin + bmax) * 0.5
	var span := maxf(0.2, bmin.distance_to(bmax))
	set_scene_scale(span)
	if calibrate_fly:
		calibrate_fly_speed_from_span(span)
	if camera != null:
		camera.near = clampf(span * 0.0005, 0.005, 0.2)
		camera.far = maxf(2500.0, span * 350.0)

	# Exact V1.9 fitCameraToCloud hero angle: (+0.85, +0.65, +1.1) * span
	var end_pos := Vector3(c.x + span * 0.85, c.y + span * 0.65, c.z + span * 1.1)
	if animate and camera != null:
		animate_to_pose(end_pos, c, Vector3.UP, 0.34)
	else:
		snap_immediate()
		target = c
		camera_up = Vector3.UP
		var off := end_pos - c
		distance = maxf(0.05, off.length())
		if camera != null:
			camera.global_position = end_pos
			_safe_look_at(camera, end_pos, target, Vector3.UP)
			_sync_angles_from_camera()
			_sync_ortho_size_from_distance()
		if rd_engine != null:
			rd_engine.invalidate_render_cache()

## Smoothly orbit/glide camera to a new world (position, target, up) using V1.9 quintic spherical flight.
func animate_to_pose(end_pos: Vector3, end_target: Vector3, end_up: Vector3 = Vector3.UP, duration_sec: float = 0.30) -> void:
	if camera == null:
		return
	_zoom_target_dist = -1.0
	_zoom_target_ortho_size = -1.0
	_spherical_delta_theta = 0.0
	_spherical_delta_phi = 0.0
	_pan_offset = Vector3.ZERO

	var start_target := target
	var start_offset := camera.global_position - start_target
	var end_offset := end_pos - end_target
	var start_dist := maxf(0.02, start_offset.length())
	var end_dist := maxf(0.02, end_offset.length())

	var s_azim := atan2(start_offset.x, start_offset.z)
	var s_elev := asin(clampf(start_offset.y / start_dist, -0.9995, 0.9995))
	var e_azim := atan2(end_offset.x, end_offset.z)
	var e_elev := asin(clampf(end_offset.y / end_dist, -0.9995, 0.9995))

	_pose_kind = "spherical"
	_pose_elapsed = 0.0
	_pose_duration = maxf(0.08, duration_sec)
	_pose_start_target = start_target
	_pose_end_target = end_target
	_pose_s_azim = s_azim
	_pose_d_azim = normalize_angle_delta(e_azim - s_azim)
	_pose_s_elev = s_elev
	_pose_e_elev = e_elev
	_pose_start_dist = start_dist
	_pose_end_dist = end_dist
	_pose_start_up = camera.global_transform.basis.y.normalized()
	_pose_end_up = end_up.normalized() if end_up.length_squared() > 1e-6 else Vector3.UP
	_pose_active = true
	_set_interacting(true)

## Smoothly glide camera focal target to new_target while preserving viewing direction & distance
## (exact V1.9 camera-controller.js animateTargetTo — used for double-click focus!)
func animate_target_to(new_target: Vector3, duration_sec: float = 0.26) -> void:
	if camera == null:
		return
	var offset := camera.global_position - target
	_zoom_target_dist = -1.0
	_zoom_target_ortho_size = -1.0
	_spherical_delta_theta = 0.0
	_spherical_delta_phi = 0.0
	_pan_offset = Vector3.ZERO

	_pose_kind = "linear"
	_pose_elapsed = 0.0
	_pose_duration = maxf(0.08, duration_sec)
	_pose_start_target = target
	_pose_end_target = new_target
	_pose_start_pos = camera.global_position
	_pose_end_pos = new_target + offset
	_pose_start_up = camera.global_transform.basis.y.normalized()
	_pose_end_up = _pose_start_up
	_pose_active = true
	_set_interacting(true)

func focus_point(world_pt: Vector3) -> void:
	animate_target_to(world_pt, 0.26)

## Smoothly snap camera onto a cardinal axis direction (+X, -X, +Y, -Y, +Z, -Z) around current target.
func snap_to_axis_view(dir_vec: Vector3, duration_sec: float = 0.28) -> void:
	if camera == null:
		return
	var d := dir_vec.normalized()
	var dist := maxf(0.5, camera.global_position.distance_to(target))
	var end_pos := target + d * dist
	var end_up := Vector3(0.0, 0.0, -1.0 if d.y > 0.0 else 1.0) if absf(d.y) > 0.9 else Vector3.UP
	animate_to_pose(end_pos, target, end_up, duration_sec)

func set_camera_mode(fly_on: bool) -> void:
	if fly_on == is_fly:
		return
	is_fly = fly_on
	cancel_animation()
	_spherical_delta_theta = 0.0
	_spherical_delta_phi = 0.0
	_pan_offset = Vector3.ZERO
	_fly_vel = Vector3.ZERO
	_fly_drag_btn = -1
	_orbit_state = 0
	_orbit_btn = -1
	if camera != null:
		if is_fly:
			_sync_fly_angles_from_camera()
		else:
			camera_up = Vector3.UP
			var fwd := -camera.global_transform.basis.z
			var dist := maxf(0.5, camera.global_position.distance_to(target))
			target = camera.global_position + fwd * dist
			distance = dist
			_sync_angles_from_camera()
	_set_interacting(false)
	mode_changed.emit(is_fly)

func toggle_camera_mode() -> void:
	set_camera_mode(not is_fly)

func toggle_ortho() -> void:
	is_ortho = not is_ortho
	_zoom_target_dist = -1.0
	_zoom_target_ortho_size = -1.0
	if camera != null:
		if is_ortho:
			camera.projection = Camera3D.PROJECTION_ORTHOGONAL
			_sync_ortho_size_from_distance()
		else:
			# Preserve apparent scale when returning from Ortho -> Perspective!
			var half_tan := maxf(1e-4, tan(deg_to_rad(camera.fov) * 0.5))
			distance = clampf(camera.size / (2.0 * half_tan), maxf(0.01, scene_span * 0.002), maxf(200.0, scene_span * 60.0))
			camera.projection = Camera3D.PROJECTION_PERSPECTIVE
			_apply_orbit_transform()
	ortho_changed.emit(is_ortho)

func set_fly_speed(v: float) -> void:
	if not is_finite(v):
		return
	fly_speed = clampf(v, fly_min_speed, fly_max_speed)
	fly_speed_changed.emit(fly_speed, fly_default_speed)

func reset_fly_speed() -> void:
	set_fly_speed(fly_default_speed)

func handle_viewport_gui_input(event: InputEvent) -> bool:
	if camera == null:
		return false

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton

		# 1. Silky exponential scroll-wheel zoom (Orbit) & velocity impulse (Fly)
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			if not mb.pressed:
				return true
			_pose_active = false
			_wheel_active_timer = 0.18
			var sign_y := -1.0 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0
			var dy := clampf(sign_y * 100.0 * maxf(0.15, mb.factor), -280.0, 280.0)
			if is_fly:
				var fwd := -camera.global_transform.basis.z
				var impulse := (-dy / 120.0) * fly_speed * 0.9 * (2.4 if mb.shift_pressed else 1.0)
				_fly_vel += fwd * impulse
			else:
				var zoom_factor := exp(dy * 0.00145)
				if is_ortho:
					var base_sz := _zoom_target_ortho_size if _zoom_target_ortho_size > 0.0 else camera.size
					var min_sz := maxf(0.01, scene_span * 0.002)
					var max_sz := maxf(400.0, scene_span * 120.0)
					_zoom_target_ortho_size = clampf(base_sz * zoom_factor, min_sz, max_sz)
				else:
					var base_d := _zoom_target_dist if _zoom_target_dist > 0.0 else distance
					var min_d := maxf(0.01, scene_span * 0.002)
					var max_d := maxf(200.0, scene_span * 60.0)
					_zoom_target_dist = clampf(base_d * zoom_factor, min_d, max_d)
			_set_interacting(true)
			return true

		# 2. Fly Mode Pointer Buttons
		if is_fly:
			if mb.button_index == MOUSE_BUTTON_LEFT:
				if mb.pressed:
					if not drawing_tool_active and _check_double_click(mb):
						return true
					if not drawing_tool_active:
						cancel_animation()
						_fly_drag_btn = MOUSE_BUTTON_LEFT
						_sync_fly_angles_from_camera()
						_set_interacting(true)
						return true
				elif _fly_drag_btn == MOUSE_BUTTON_LEFT:
					_fly_drag_btn = -1
					return false
			elif mb.button_index == MOUSE_BUTTON_RIGHT:
				if mb.pressed:
					_rmb_press_pos = mb.position
					_rmb_moved = 0.0
					cancel_animation()
					_fly_drag_btn = MOUSE_BUTTON_RIGHT
					_set_interacting(true)
					return true
				else:
					var rmb_tol := 8.0 * maxf(1.0, DisplayServer.screen_get_scale())
					var was_short := _rmb_moved <= rmb_tol
					if _fly_drag_btn == MOUSE_BUTTON_RIGHT:
						_fly_drag_btn = -1
					if was_short:
						right_clicked_short.emit(mb.position)
					return true
			elif mb.button_index == MOUSE_BUTTON_MIDDLE:
				if mb.pressed:
					cancel_animation()
					_fly_drag_btn = MOUSE_BUTTON_MIDDLE
					_set_interacting(true)
					return true
				elif _fly_drag_btn == MOUSE_BUTTON_MIDDLE:
					_fly_drag_btn = -1
					return true
			return false

		# 3. Orbit Mode Pointer Buttons (exact V1.9 OrbitControls + updateOrbitMouseMapping!)
		var mod_swap := mb.shift_pressed or mb.ctrl_pressed or mb.meta_pressed
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				if not drawing_tool_active and _check_double_click(mb):
					return true
				if not drawing_tool_active:
					cancel_animation()
					camera_up = Vector3.UP
					_orbit_btn = MOUSE_BUTTON_LEFT
					_orbit_state = 2 if mod_swap else 1 # Shift/Ctrl+LMB = Pan; LMB = Orbit!
					_set_interacting(true)
					return true
			else:
				if _orbit_btn == MOUSE_BUTTON_LEFT:
					_orbit_btn = -1
					_orbit_state = 0
				return false

		if mb.button_index == MOUSE_BUTTON_RIGHT:
			if mb.pressed:
				_rmb_press_pos = mb.position
				_rmb_moved = 0.0
				cancel_animation()
				camera_up = Vector3.UP
				_orbit_btn = MOUSE_BUTTON_RIGHT
				if drawing_tool_active:
					_orbit_state = 2 if mod_swap else 1 # Drawing tool: RMB = Orbit, Shift/Ctrl+RMB = Pan
				else:
					_orbit_state = 1 if mod_swap else 2 # Browse/Pick: RMB = Pan, Shift/Ctrl+RMB = Orbit
				_set_interacting(true)
				return true
			else:
				var rmb_tol := 8.0 * maxf(1.0, DisplayServer.screen_get_scale())
				var was_short := _rmb_moved <= rmb_tol
				if _orbit_btn == MOUSE_BUTTON_RIGHT:
					_orbit_btn = -1
					_orbit_state = 0
				if was_short:
					right_clicked_short.emit(mb.position)
				return true

		if mb.button_index == MOUSE_BUTTON_MIDDLE:
			if mb.pressed:
				cancel_animation()
				camera_up = Vector3.UP
				_orbit_btn = MOUSE_BUTTON_MIDDLE
				_orbit_state = 2 # Pan
				_set_interacting(true)
				return true
			else:
				if _orbit_btn == MOUSE_BUTTON_MIDDLE:
					_orbit_btn = -1
					_orbit_state = 0
				return true

	if event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _orbit_btn == MOUSE_BUTTON_RIGHT or _fly_drag_btn == MOUSE_BUTTON_RIGHT:
			_rmb_moved += mm.relative.length()

		if is_fly and _fly_drag_btn >= 0:
			var dx := mm.relative.x
			var dy := mm.relative.y
			if absf(dx) < 0.01 and absf(dy) < 0.01:
				return true
			if _fly_drag_btn == MOUSE_BUTTON_LEFT:
				_fly_target_yaw -= dx * FLY_LOOK_SENS
				_fly_target_pitch = clampf(_fly_target_pitch - dy * FLY_LOOK_SENS, -FLY_PITCH_LIMIT, FLY_PITCH_LIMIT)
			else:
				var right := camera.global_transform.basis.x.normalized()
				var up := camera.global_transform.basis.y.normalized()
				var pan_scale := fly_speed * 0.004
				var delta_p := (-right * dx + up * dy) * pan_scale
				camera.global_position += delta_p
				target += delta_p
			_set_interacting(true)
			return true

		if not is_fly and _orbit_state != 0:
			var vp_sz := viewport_control.size if viewport_control != null else Vector2(1280.0, 720.0)
			var vw := maxf(1.0, vp_sz.x)
			var vh := maxf(1.0, vp_sz.y)
			if _orbit_state == 1:
				# Exact OrbitControls.js handleMouseMoveRotate: 2*PI*delta / clientHeight
				_spherical_delta_theta -= TAU * mm.relative.x * rotate_speed / vh
				_spherical_delta_phi -= TAU * mm.relative.y * rotate_speed / vh
				_set_interacting(true)
				return true
			elif _orbit_state == 2:
				# Exact OrbitControls.js handleMouseMovePan (1:1 screen-space cursor lock!)
				var right := camera.global_transform.basis.x.normalized()
				var up := camera.global_transform.basis.y.normalized()
				if is_ortho:
					var ortho_h := camera.size
					var ortho_w := ortho_h * (vw / vh)
					_pan_offset += (-right * (mm.relative.x * pan_speed * ortho_w / vw)) + (up * (mm.relative.y * pan_speed * ortho_h / vh))
				else:
					var target_dist := distance * tan(deg_to_rad(camera.fov * 0.5))
					_pan_offset += (-right * (2.0 * mm.relative.x * pan_speed * target_dist / vh)) + (up * (2.0 * mm.relative.y * pan_speed * target_dist / vh))
				_set_interacting(true)
				return true

	return false

var block_double_click: bool = false

func _check_double_click(mb: InputEventMouseButton) -> bool:
	if block_double_click:
		return false
	var now := Time.get_ticks_msec()
	var tol := 8.0 * maxf(1.0, DisplayServer.screen_get_scale())
	if mb.double_click or ((now - _last_click_ms) < 320 and mb.position.distance_to(_last_click_pos) < tol):
		_last_click_ms = 0
		double_clicked_viewport.emit(mb.position)
		return true
	_last_click_ms = now
	_last_click_pos = mb.position
	return false

func _process(delta: float) -> void:
	if camera == null:
		return
	var dt := clampf(delta, 0.0005, 0.05)

	if _wheel_active_timer > 0.0:
		_wheel_active_timer = maxf(0.0, _wheel_active_timer - dt)

	var active_now := (_orbit_state != 0) or (_fly_drag_btn >= 0) or (_wheel_active_timer > 0.0)

	# 1. Quintic Pose Flight Animation (Axis Sphere / Double-Click Focus / Space Fit Camera)
	if _pose_active:
		_pose_elapsed = minf(_pose_duration, _pose_elapsed + dt)
		var k := quintic_ease_out(_pose_elapsed / _pose_duration)
		var cur_up := _pose_start_up.lerp(_pose_end_up, k)
		if cur_up.length_squared() < 1e-6:
			cur_up = Vector3.UP
		else:
			cur_up = cur_up.normalized()
		camera_up = cur_up

		if _pose_kind == "spherical":
			var t_now := _pose_start_target.lerp(_pose_end_target, k)
			var az := _pose_s_azim + _pose_d_azim * k
			var el := lerpf(_pose_s_elev, _pose_e_elev, k)
			var dist := lerpf(_pose_start_dist, _pose_end_dist, k)
			var ce := cos(el)
			var pos := Vector3(
				t_now.x + sin(az) * ce * dist,
				t_now.y + sin(el) * dist,
				t_now.z + cos(az) * ce * dist,
			)
			target = t_now
			distance = dist
			camera.global_position = pos
			_safe_look_at(camera, pos, target, cur_up)
		else:
			target = _pose_start_target.lerp(_pose_end_target, k)
			var pos := _pose_start_pos.lerp(_pose_end_pos, k)
			distance = maxf(0.02, pos.distance_to(target))
			camera.global_position = pos
			_safe_look_at(camera, pos, target, cur_up)

		_sync_angles_from_camera()
		_sync_fly_angles_from_camera()
		if is_ortho:
			_sync_ortho_size_from_distance()

		active_now = true
		if _pose_elapsed >= _pose_duration:
			_pose_active = false
			_sync_fly_angles_from_camera()
			if rd_engine != null:
				rd_engine.invalidate_render_cache()
	elif not is_fly:
		# 2. Orbit Mode: Smooth Exponential Scroll-Wheel Zoom (exact V1.9 blend 1 - exp(-15*dt))
		var zoom_blend := 1.0 - exp(-15.0 * dt)
		var orbit_changed := false
		if not is_ortho and _zoom_target_dist > 0.0:
			var diff := _zoom_target_dist - distance
			if absf(diff) <= maxf(1e-4, distance * 0.0008):
				distance = _zoom_target_dist
				_zoom_target_dist = -1.0
			else:
				distance += diff * zoom_blend
				active_now = true
			orbit_changed = true
		elif is_ortho and _zoom_target_ortho_size > 0.0:
			var diff := _zoom_target_ortho_size - camera.size
			if absf(diff) <= maxf(1e-4, camera.size * 0.001):
				camera.size = _zoom_target_ortho_size
				_zoom_target_ortho_size = -1.0
			else:
				camera.size += diff * zoom_blend
				active_now = true
			# Keep orbit distance coupled to ortho frustum height so switching Ortho <-> Persp stays seamless
			var half_tan := maxf(1e-4, tan(deg_to_rad(camera.fov) * 0.5))
			distance = clampf(camera.size / (2.0 * half_tan), maxf(0.01, scene_span * 0.002), maxf(200.0, scene_span * 60.0))
			orbit_changed = true

		# 3. OrbitControls Frame-Rate-Independent Damping Tick (exact V1.9 dampingFactor = 0.14 @60Hz)
		var has_delta := absf(_spherical_delta_theta) > 1e-6 or absf(_spherical_delta_phi) > 1e-6 or _pan_offset.length_squared() > 1e-10
		if has_delta:
			var damp := (1.0 - pow(1.0 - DAMPING_FACTOR_60HZ, dt * 60.0)) if enable_damping else 1.0
			var phi := (PI * 0.5) - pitch
			yaw += _spherical_delta_theta * damp
			phi = clampf(phi + _spherical_delta_phi * damp, MIN_POLAR_ANGLE, MAX_POLAR_ANGLE)
			pitch = (PI * 0.5) - phi
			target += _pan_offset * damp

			if enable_damping:
				var keep := 1.0 - damp
				_spherical_delta_theta *= keep
				_spherical_delta_phi *= keep
				_pan_offset *= keep
				if absf(_spherical_delta_theta) < 1e-6:
					_spherical_delta_theta = 0.0
				if absf(_spherical_delta_phi) < 1e-6:
					_spherical_delta_phi = 0.0
				if _pan_offset.length_squared() < 1e-10:
					_pan_offset = Vector3.ZERO
			else:
				_spherical_delta_theta = 0.0
				_spherical_delta_phi = 0.0
				_pan_offset = Vector3.ZERO

			orbit_changed = true
			if absf(_spherical_delta_theta) > 1e-6 or absf(_spherical_delta_phi) > 1e-6 or _pan_offset.length_squared() > 1e-10:
				active_now = true

		if orbit_changed:
			_apply_orbit_transform()
	else:
		# 4. Fly Mode: Smooth Look Damping (blend 1 - exp(-24*dt)) + Smooth WASD/QE Velocity Inertia
		var look_blend := 1.0 - exp(-24.0 * dt)
		var dyaw := normalize_angle_delta(_fly_target_yaw - _fly_yaw)
		var dpitch := _fly_target_pitch - _fly_pitch
		if absf(dyaw) > 1e-5 or absf(dpitch) > 1e-5:
			_fly_yaw += dyaw * look_blend
			_fly_pitch += dpitch * look_blend
			_apply_fly_yaw_pitch_to_camera()
			active_now = true

		# Respect focused text inputs so typing doesn't fly the camera!
		var vp := get_viewport()
		var focused := vp.gui_get_focus_owner() if vp != null else null
		var typing := (focused is LineEdit or focused is TextEdit or focused is SpinBox)
		var desired := Vector3.ZERO
		var keys_held := false
		if not typing and not Input.is_key_pressed(KEY_CTRL) and not Input.is_key_pressed(KEY_META):
			var fwd := (-camera.global_transform.basis.z).normalized()
			var right := fwd.cross(Vector3.UP)
			if right.length_squared() < 1e-6:
				right = Vector3.RIGHT
			else:
				right = right.normalized()

			if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
				desired += fwd; keys_held = true
			if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
				desired -= fwd; keys_held = true
			if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
				desired += right; keys_held = true
			if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
				desired -= right; keys_held = true
			if Input.is_key_pressed(KEY_E):
				desired.y += 1.0; keys_held = true
			if Input.is_key_pressed(KEY_Q):
				desired.y -= 1.0; keys_held = true

			if desired.length_squared() > 1e-6:
				var boost := 2.8 if Input.is_key_pressed(KEY_SHIFT) else (0.3 if Input.is_key_pressed(KEY_ALT) else 1.0)
				desired = desired.normalized() * (fly_speed * boost)

		var vel_blend := 1.0 - exp((-14.0 if keys_held else -10.0) * dt)
		_fly_vel = _fly_vel.lerp(desired, vel_blend)
		var stop_sq := maxf(1e-7, fly_speed * fly_speed * 1e-6)
		if _fly_vel.length_squared() > stop_sq:
			var step := _fly_vel * dt
			camera.global_position += step
			target += step
			active_now = true
		else:
			_fly_vel = Vector3.ZERO
		if keys_held:
			active_now = true

	_set_interacting(active_now)

func _set_interacting(next: bool) -> void:
	if next == _interacting:
		return
	_interacting = next
	if rd_engine != null:
		rd_engine.set_camera_dragging(next)

func _orbit_direction(p_yaw: float, p_pitch: float) -> Vector3:
	return Vector3(
		cos(p_pitch) * sin(p_yaw),
		sin(p_pitch),
		cos(p_pitch) * cos(p_yaw),
	).normalized()

func _safe_look_at(cam: Camera3D, pos: Vector3, tgt: Vector3, up_hint: Vector3) -> void:
	var z_axis := pos - tgt
	if z_axis.length_squared() < 1e-10:
		return
	z_axis = z_axis.normalized()
	var up_v := up_hint.normalized() if up_hint.length_squared() > 1e-6 else Vector3.UP
	var x_axis := up_v.cross(z_axis)
	if x_axis.length_squared() < 1e-6:
		# Fallback orthogonal reference when looking straight along up_v
		var alt := Vector3(0.0, 0.0, -1.0) if absf(z_axis.y) > 0.9 else Vector3.UP
		x_axis = alt.cross(z_axis)
	x_axis = x_axis.normalized()
	var y_axis := z_axis.cross(x_axis).normalized()
	cam.global_transform = Transform3D(Basis(x_axis, y_axis, z_axis), pos)

func _apply_orbit_transform() -> void:
	if camera == null:
		return
	var offset := _orbit_direction(yaw, pitch) * maxf(0.01, distance)
	var pos := target + offset
	_safe_look_at(camera, pos, target, camera_up)
	# Dynamically expand far plane for huge scenes / far zoom so distant splats & bounds never clip
	var want_far := maxf(5000.0, maxf(distance, scene_span) * 60.0)
	if camera.far < want_far:
		camera.far = want_far
	if is_ortho and _zoom_target_ortho_size < 0.0:
		_sync_ortho_size_from_distance()

func _sync_ortho_size_from_distance() -> void:
	if camera == null:
		return
	camera.size = maxf(0.02, 2.0 * maxf(0.05, distance) * tan(deg_to_rad(camera.fov) * 0.5))

func _sync_angles_from_camera() -> void:
	if camera == null:
		return
	var off := camera.global_position - target
	var d := off.length()
	if d > 1e-5:
		var dir := off / d
		pitch = clampf(asin(clampf(dir.y, -0.99999, 0.99999)), -(PI * 0.5 - MIN_POLAR_ANGLE), PI * 0.5 - MIN_POLAR_ANGLE)
		yaw = atan2(dir.x, dir.z)

func _sync_fly_angles_from_camera() -> void:
	if camera == null:
		return
	var dir := (-camera.global_transform.basis.z).normalized()
	_fly_pitch = asin(clampf(dir.y, -0.999, 0.999))
	_fly_yaw = atan2(-dir.x, -dir.z)
	_fly_target_pitch = _fly_pitch
	_fly_target_yaw = _fly_yaw

func _apply_fly_yaw_pitch_to_camera() -> void:
	if camera == null:
		return
	var cp := cos(_fly_pitch)
	var dir := Vector3(-sin(_fly_yaw) * cp, sin(_fly_pitch), -cos(_fly_yaw) * cp)
	var dist := maxf(0.5, camera.global_position.distance_to(target))
	target = camera.global_position + dir * dist
	_safe_look_at(camera, camera.global_position, target, Vector3.UP)
