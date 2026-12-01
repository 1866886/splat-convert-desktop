class_name ShortcutRouter
extends Node

## Complete V1.9 -> V2.0 Shortcut Router with:
## - Global text-input focus guard
## - Fly-mode WASD+QE capture priority
## - Backspace measure-mode anti-delete protection
## - Ctrl/Alt temporary boolean modifier sync + focus-loss anti-stick
## - Tool self-key toggle-off debounce
## - Exact 9-level Escape priority waterfall

signal action_triggered(action_name: String, payload: Variant)
signal temp_bool_op_changed(temp_op: int) # -1=none, 1=add, 2=subtract, 3=intersect
signal raw_preview_held(held: bool)

var is_fly_mode: bool = false
var is_measure_picking: bool = false
var is_safe_mode: bool = false
var active_tool: String = "browse"

const SAFE_MODE_BLOCKED_TOOLS := [
	"eyedropper", "opacity", "size", "semantic", "floater", "connected",
	"inpaint", "sky_clean", "auto_align", "vertical_align", "plane_align", "opencv_flip", "measure", "scale_cal", "color_panel"
]

var _last_temp_op: int = -1

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		if _last_temp_op != -1:
			_last_temp_op = -1
			temp_bool_op_changed.emit(-1)
		raw_preview_held.emit(false)

func _unhandled_key_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var kev := event as InputEventKey

	# Always sync Ctrl/Alt temporary boolean modifier highlight (anti-stick)
	_sync_bool_modifiers(kev)

	# Respect focused text inputs (except Escape) BEFORE handling Backslash or tool keys!
	var focused := get_viewport().gui_get_focus_owner()
	if (focused is LineEdit or focused is TextEdit or focused is SpinBox) and kev.keycode != KEY_ESCAPE:
		return

	# Backslash hold = instant raw ungraded preview (blocked in Safe Mode)
	if kev.keycode == KEY_BACKSLASH and not kev.shift_pressed and not kev.ctrl_pressed:
		if not is_safe_mode:
			raw_preview_held.emit(kev.pressed)
		get_viewport().set_input_as_handled()
		return

	if not kev.pressed:
		return

	# Match V1.9 `if (e.repeat) return;`: ignore OS key-repeat echo on all tool/toggle bindings
	# (only allow key-repeat on [ / ] brush radius stepping!)
	if kev.echo and not (kev.keycode in [KEY_BRACKETLEFT, KEY_BRACKETRIGHT]):
		return

	# Escape 9-level priority waterfall
	if kev.keycode == KEY_ESCAPE:
		action_triggered.emit("escape_waterfall", null)
		get_viewport().set_input_as_handled()
		return

	# Fly-mode priority: let CameraController consume WASD + QE + Arrow keys
	if is_fly_mode and not kev.ctrl_pressed and not kev.alt_pressed:
		if kev.keycode in [KEY_W, KEY_A, KEY_S, KEY_D, KEY_Q, KEY_E, KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT]:
			return

	# Modifier combos
	if kev.ctrl_pressed:
		if kev.shift_pressed:
			match kev.keycode:
				KEY_Z: _emit("redo")
				KEY_S: _emit("save_as")
				KEY_G: _emit("ungroup_objects")
				_: return
		else:
			match kev.keycode:
				KEY_Z: _emit("undo")
				KEY_Y: _emit("redo")
				KEY_A: _emit("select_all")
				KEY_D: _emit("clear_selection")
				KEY_I: _emit("invert_selection")
				KEY_S: _emit("save_recipe")
				KEY_G: _emit("group_objects")
				KEY_O: _emit("open_asset")
				_: return
		get_viewport().set_input_as_handled()
		return

	if kev.alt_pressed and not kev.shift_pressed:
		if kev.keycode == KEY_H:
			_emit("unhide_all")
			get_viewport().set_input_as_handled()
		return

	if kev.shift_pressed:
		match kev.keycode:
			KEY_I: _emit("toggle_isolate")
			KEY_D: _emit("duplicate_selection_object")
			KEY_T: _emit_tool("scale_cal")
			KEY_BACKSLASH:
				if is_safe_mode:
					action_triggered.emit("safe_mode_blocked", "color_panel")
				else:
					_emit("toggle_split_compare")
			_: return
		get_viewport().set_input_as_handled()
		return

	# Special keys
	match kev.keycode:
		KEY_BACKSPACE:
			if is_measure_picking:
				_emit("measure_undo_point")
			elif active_tool == "polygon":
				_emit("polygon_undo_vertex")
			elif active_tool in ["vertical_align", "plane_align"]:
				_emit("align_undo_point")
			else:
				_emit("soft_delete")
			get_viewport().set_input_as_handled()
			return
		KEY_DELETE:
			_emit("soft_delete")
			get_viewport().set_input_as_handled()
			return
		KEY_ENTER, KEY_KP_ENTER:
			_emit("confirm_close_polygon")
			get_viewport().set_input_as_handled()
			return
		KEY_SPACE:
			_emit("focus_center")
			get_viewport().set_input_as_handled()
			return
		KEY_TAB:
			if not is_safe_mode:
				_emit("cycle_display_mode")
			get_viewport().set_input_as_handled()
			return
		KEY_BRACKETLEFT:
			_emit("brush_radius_delta", -8.0)
			get_viewport().set_input_as_handled()
			return
		KEY_BRACKETRIGHT:
			_emit("brush_radius_delta", 8.0)
			get_viewport().set_input_as_handled()
			return
		KEY_F12:
			_emit("export_screenshot")
			get_viewport().set_input_as_handled()
			return

	# Single-key tool & viewport bindings (1 浏览 · 2 套索 · 3 画笔 · 4 框选 · 5 多边形 · 6 椭圆)
	match kev.keycode:
		KEY_1: _emit("tool_browse_toggle")
		KEY_2: _emit_tool("lasso")
		KEY_3: _emit_tool("brush")
		KEY_4: _emit_tool("box")
		KEY_5: _emit_tool("polygon")
		KEY_6: _emit_tool("ellipse")
		KEY_Y: _emit_tool("eyedropper")
		KEY_O: _emit_tool("opacity")
		KEY_K: _emit_tool("size")
		KEY_M: _emit_tool("semantic")
		KEY_F: _emit_tool("floater")
		KEY_J: _emit_tool("inpaint")
		KEY_A: _emit_tool("auto_align")
		KEY_U: _emit_tool("vertical_align")
		KEY_L: _emit_tool("plane_align")
		KEY_T: _emit_tool("measure")
		KEY_W: _emit("gizmo_mode", "translate")
		KEY_E: _emit("gizmo_mode", "rotate")
		KEY_R: _emit("gizmo_mode", "scale")
		KEY_X: _emit("toggle_coord_space")
		KEY_Z: _emit("toggle_bounds_center")
		KEY_C: _emit_tool("color_panel")
		KEY_H: _emit("hide_selected")
		KEY_P: _emit("split_selection_object")
		KEY_G: _emit("toggle_grid")
		KEY_B: _emit("toggle_bounds_box")
		KEY_V: _emit("toggle_camera_mode")
		KEY_N: _emit("toggle_ortho")
		_: return
	get_viewport().set_input_as_handled()

func _emit(act: String, payload: Variant = null) -> void:
	action_triggered.emit(act, payload)

func _emit_tool(tool_name: String) -> void:
	if is_safe_mode and tool_name in SAFE_MODE_BLOCKED_TOOLS:
		action_triggered.emit("safe_mode_blocked", tool_name)
		return
	# Universal self-key debounce (except auto_align): pressing active tool's own key cancels back to browse(1)
	if tool_name != "auto_align" and tool_name != "color_panel" and active_tool == tool_name:
		action_triggered.emit("select_tool", "browse")
	else:
		action_triggered.emit("select_tool", tool_name)

func _sync_bool_modifiers(_kev: InputEventKey) -> void:
	var ctrl := Input.is_key_pressed(KEY_CTRL)
	var alt := Input.is_key_pressed(KEY_ALT)
	var op := -1
	if ctrl and alt:
		op = 3 # intersect
	elif ctrl:
		op = 1 # add
	elif alt:
		op = 2 # subtract
	if op != _last_temp_op:
		_last_temp_op = op
		temp_bool_op_changed.emit(op)
