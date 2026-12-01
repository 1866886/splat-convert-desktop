class_name UiMotion
extends RefCounted

## V1.9 -> V2.0 GPU-Composited Smooth UI Micro-Animations
## Exact cubic-out easing matching V1.9 06-animations-menus-color-pro.css:
## - uiPopDown (0.15s, -6px Y, scale 0.975 -> 1.0)
## - uiFlyoutIn (0.16s, -8px X, scale 0.975 -> 1.0)
## - uiSlideUp (0.17s, +8px Y, scale 0.98 -> 1.0)
## - uiModalIn (0.15s backdrop fade + 0.20s card +10px Y, scale 0.965 -> 1.0)
## - uiFadeIn (0.12s opacity fade)

static func _kill_active(ctrl: Control) -> void:
	if ctrl == null or not is_instance_valid(ctrl):
		return
	if ctrl.has_meta("_ui_motion_tween"):
		var prev = ctrl.get_meta("_ui_motion_tween")
		if prev is Tween and is_instance_valid(prev):
			(prev as Tween).kill()
		ctrl.remove_meta("_ui_motion_tween")

static func pop_down(ctrl: Control, duration: float = 0.15) -> void:
	if ctrl == null or not is_instance_valid(ctrl) or not ctrl.is_inside_tree():
		return
	_kill_active(ctrl)
	var in_container := ctrl.get_parent() is Container
	ctrl.pivot_offset = Vector2(0.0, 0.0)
	ctrl.modulate.a = 0.0
	ctrl.scale = Vector2(0.975, 0.975)
	var tw := ctrl.create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(ctrl, "modulate:a", 1.0, duration)
	tw.tween_property(ctrl, "scale", Vector2.ONE, duration)
	if not in_container:
		var target_y := ctrl.position.y
		ctrl.position.y = target_y - 6.0
		tw.tween_property(ctrl, "position:y", target_y, duration)
	ctrl.set_meta("_ui_motion_tween", tw)

static func flyout_in(ctrl: Control, duration: float = 0.16) -> void:
	if ctrl == null or not is_instance_valid(ctrl) or not ctrl.is_inside_tree():
		return
	_kill_active(ctrl)
	var target_x := ctrl.position.x
	ctrl.pivot_offset = Vector2(0.0, ctrl.size.y * 0.5)
	ctrl.modulate.a = 0.0
	ctrl.scale = Vector2(0.975, 0.975)
	ctrl.position.x = target_x - 8.0
	var tw := ctrl.create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(ctrl, "modulate:a", 1.0, duration)
	tw.tween_property(ctrl, "scale", Vector2.ONE, duration)
	tw.tween_property(ctrl, "position:x", target_x, duration)
	ctrl.set_meta("_ui_motion_tween", tw)

static func slide_up(ctrl: Control, duration: float = 0.17, use_offset_only: bool = false) -> void:
	if ctrl == null or not is_instance_valid(ctrl) or not ctrl.is_inside_tree():
		return
	_kill_active(ctrl)
	ctrl.pivot_offset = Vector2(ctrl.size.x * 0.5, ctrl.size.y)
	ctrl.modulate.a = 0.0
	ctrl.scale = Vector2(0.98, 0.98)
	var tw := ctrl.create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(ctrl, "modulate:a", 1.0, duration)
	tw.tween_property(ctrl, "scale", Vector2.ONE, duration)
	if not use_offset_only:
		var target_y := ctrl.position.y
		ctrl.position.y = target_y + 8.0
		tw.tween_property(ctrl, "position:y", target_y, duration)
	ctrl.set_meta("_ui_motion_tween", tw)

static func modal_in(backdrop: Control, card: Control) -> void:
	if backdrop != null and is_instance_valid(backdrop) and backdrop.is_inside_tree():
		_kill_active(backdrop)
		backdrop.modulate.a = 0.0
		var btw := backdrop.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		btw.tween_property(backdrop, "modulate:a", 1.0, 0.15)
		backdrop.set_meta("_ui_motion_tween", btw)
	if card != null and is_instance_valid(card) and card.is_inside_tree():
		_kill_active(card)
		card.modulate.a = 0.0
		card.scale = Vector2(0.965, 0.965)
		card.pivot_offset = card.size * 0.5
		var ctw := card.create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		ctw.tween_property(card, "modulate:a", 1.0, 0.20)
		ctw.tween_property(card, "scale", Vector2.ONE, 0.20)
		card.set_meta("_ui_motion_tween", ctw)

static func fade_in(ctrl: Control, duration: float = 0.12) -> void:
	if ctrl == null or not is_instance_valid(ctrl) or not ctrl.is_inside_tree():
		return
	_kill_active(ctrl)
	ctrl.modulate.a = 0.0
	var tw := ctrl.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(ctrl, "modulate:a", 1.0, duration)
	ctrl.set_meta("_ui_motion_tween", tw)
