extends Control

## Automated Real-Vulkan Visual Catalog Capturer for V2.0 (1520x900)
## Mirrors EVERY screen & tool state from V1.9 capture_v19_catalog.py for 1:1 pixel visual audit!

const ASSET_PATH := "E:/高斯编辑器（重要）/04_测试素材/真实场景/初音未来.sog"
const DEFAULT_OUT := "C:/Users/186/.gemini/antigravity/brain/54239847-869d-4cc7-8872-356b311aa9d2/scratch/v20_catalog_before"

var _app: Control
var _ed: SplatEditor3D
var _out_dir: String = DEFAULT_OUT

func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			_out_dir = a.substr(6)
	DirAccess.make_dir_recursive_absolute(_out_dir)
	DisplayServer.window_set_size(Vector2i(1520, 900))
	var scene := load("res://scenes/main_app.tscn") as PackedScene
	_app = scene.instantiate()
	add_child(_app)
	await get_tree().process_frame
	await get_tree().process_frame
	_ed = _app.get("_editor_3d") as SplatEditor3D
	_run_catalog()

func _wait_frames(n: int = 5) -> void:
	for _i in n:
		await get_tree().process_frame

func _snap(fname: String) -> void:
	await _wait_frames(5)
	var img := get_viewport().get_texture().get_image()
	var path := _out_dir.path_join(fname)
	img.save_png(path)
	print("CAPTURED_V2: ", fname)

func _run_catalog() -> void:
	_ed.open_asset_path(ASSET_PATH)
	await _wait_frames(15)

	# 01. Main default idle
	await _snap("v20_01_main_idle.png")

	# 02. Rect (2)
	_ed._select_tool("box")
	await _snap("v20_02_tool_rect.png")

	# 03. Brush (6)
	_ed._select_tool("brush")
	await _snap("v20_03_tool_brush.png")

	# 04. Eyedropper (Y) + Adv popover
	_ed._select_tool("eyedropper")
	await _wait_frames(2)
	_click_ctx_adv()
	await _snap("v20_04_tool_eyedropper_adv.png")

	# 05. Opacity (O)
	_ed._select_tool("opacity")
	await _snap("v20_05_tool_opacity.png")

	# 06. Size (K) + Adv popover
	_ed._select_tool("size")
	await _wait_frames(2)
	_click_ctx_adv()
	await _snap("v20_06_tool_size_adv.png")

	# 07. Semantic (M) + Semantic 2D Depth mode
	_ed._select_tool("semantic")
	await _snap("v20_07a_tool_semantic_auto.png")
	_ed._context_bar.semantic_mode = 1
	_ed._context_bar.semantic_depth_through = true
	_ed._sync_context_bar_and_rebuild()
	await _snap("v20_07b_tool_semantic_2d_depth.png")
	_ed._context_bar.semantic_mode = 0
	_ed._context_bar.semantic_depth_through = false

	# 08. Floater (F) + Adv popover
	_ed._select_tool("floater")
	await _wait_frames(2)
	_click_ctx_adv()
	await _snap("v20_08_tool_floater_adv.png")

	# 09. Plane Inpaint (J) + Color Wheel open
	_ed._select_tool("inpaint")
	await _wait_frames(2)
	if _ed._context_bar.has_method("open_inpaint_color_wheel_for_test"):
		_ed._context_bar.open_inpaint_color_wheel_for_test()
	else:
		_ed._context_bar.inpaint_color_picker_requested.emit()
	await _snap("v20_09_tool_inpaint_wheel.png")
	if _ed._color_wheel != null:
		_ed._color_wheel.hide()
	if _ed._context_bar.has_method("close_color_wheel"):
		_ed._context_bar.close_color_wheel()

	# 10. Vertical Align (U)
	_ed._select_tool("vertical_align")
	await _snap("v20_10_tool_vertical_align.png")

	# 11. Scale Calib (Shift+T)
	_ed._select_tool("scale_cal")
	await _snap("v20_11_tool_scale_calib.png")

	# 12. Smart Measure (T) with closed polygon (Area Mode + Pile Mode!)
	_ed._select_tool("measure")
	_ed.measure_pts = PackedVector3Array([
		Vector3(-0.6, 0.0, -0.6), Vector3(0.6, 0.0, -0.6),
		Vector3(0.6, 0.0, 0.6), Vector3(-0.6, 0.0, 0.6)
	])
	_ed.measure_closed = true
	_ed._measure_card.set_sub_mode("area")
	_ed._recompute_measurement()
	await _snap("v20_12a_measure_area.png")
	_ed._measure_card.set_sub_mode("volume")
	_ed._recompute_measurement()
	await _snap("v20_12b_measure_pile.png")

	# 13. Color Panel top + Split Divider
	_ed.measure_pts.clear()
	_ed.measure_closed = false
	_ed._measure_card.visible = false
	_ed._select_tool("browse")
	_ed._btn_color_top.button_pressed = true
	_ed._color_panel.visible = true
	_ed._color_panel.update_histogram(_ed.rd_engine.compute_model_histogram(64))
	_ed._color_panel.split_compare_toggled.emit(true)
	await _snap("v20_13_color_panel_top.png")

	# 14. Color Panel scrolled to HSL + LUT
	_expand_all_color_sections()
	await _wait_frames(3)
	_ed._scene_history_panel.scroll_vertical = 9999
	await _snap("v20_14_color_panel_bottom_hsl_lut.png")

	# 15. CSG Volumes + Dual-Stack Context Bar
	_ed._color_panel.split_compare_toggled.emit(false)
	_ed._btn_color_top.button_pressed = false
	_ed._color_panel.visible = false
	_ed._scene_history_panel.scroll_vertical = 0
	_ed._vol_mgr.add_volume("box", Vector3(0, 0.4, 0), 0.7)
	_ed._vol_mgr.add_volume("cylinder", Vector3(0.3, 0.5, 0.2), 0.7)
	_ed._refresh_all_panels()
	_ed._select_tool("box")
	await _snap("v20_15_csg_dual_stack.png")

	# 16. Advanced Menu + Render Kernel 3rd-level + Left Flyout + Fly Speed
	_ed._select_tool("browse")
	_ed._cam_ctrl.toggle_camera_mode()
	_ed._tool_rail.toggle_flyout("filter")
	_ed._menu_bar.toggle_menu("advanced")
	await _wait_frames(2)
	_ed._menu_bar.open_submenu("render_kernel")
	await _snap("v20_16_adv_render_kernel_fly.png")

	# 17. Advanced Menu -> Tool Adv 3rd-level
	_ed._menu_bar.open_submenu("tool_adv")
	await _snap("v20_17_adv_tool_adv.png")

	# 18. Advanced Menu -> Perf HUD 3rd-level
	_ed._menu_bar.open_submenu("perf_hud")
	await _snap("v20_18_adv_perf_hud.png")

	# 19. Export Image Modal
	_ed._menu_bar.close_all()
	_ed._tool_rail.close_flyouts()
	_ed._open_export_image_modal()
	await _snap("v20_19_modal_export_img.png")

	# 20. Shortcuts Modal
	_ed._modals.close_modal()
	_ed._modals.open_shortcuts()
	await _snap("v20_20_modal_shortcuts.png")

	print("ALL_V2_CATALOG_DONE")
	get_tree().quit(0)

func _click_ctx_adv() -> void:
	for b in _find_buttons(_ed._context_bar):
		if "高级" in b.text or "Adv" in b.text:
			b.emit_signal("pressed")
			return

func _expand_all_color_sections() -> void:
	for b in _find_buttons(_ed._color_panel):
		if b.text.begins_with("▸"):
			b.emit_signal("pressed")

func _find_buttons(node: Node) -> Array[Button]:
	var res: Array[Button] = []
	for c in node.get_children():
		if c is Button:
			res.append(c)
		res.append_array(_find_buttons(c))
	return res
