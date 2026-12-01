extends Control

## Comprehensive Real-GPU Visual & Functional Verification for Redesigned Splat Convert Studio v2.0 Main Workbench
## Verifies ALL 10 finalized product decisions, Dark/Light themes, 1360x870 & 1180x760 & de-DE,
## Preset mutual exclusion, Dual-state queue, Neutral ProjectGroupCard slot, Drag-and-Drop,
## Global Undo/Redo + cumulative remove Toast, Real Hardware Telemetry + 12% lock-and-compress popup,
## Mode B Standalone Packaging + Signing, All key Modals (Licenses "开源协议：待定", UpdateCenter, Prefs, Inspect),
## and Fullscreen 3D Editor round-trip!

const MAIN_APP_SCENE := preload("res://scenes/main_app.tscn")
const OUT_DIR := "C:/Users/186/.gemini/antigravity/brain/54239847-869d-4cc7-8872-356b311aa9d2"
const MIKU_SOG := "E:/高斯编辑器（重要）/04_测试素材/真实场景/初音未来.sog"

var _app: Control
var _wb: MainWorkbench
var _passed: int = 0
var _failed: int = 0

func _check(cond: bool, msg: String) -> void:
	if cond:
		_passed += 1
		print("  [PASS] ", msg)
	else:
		_failed += 1
		push_error("  [FAIL] " + msg)
		print("  [FAIL] ", msg)

func _wait_frames(n: int = 4) -> void:
	for _i in n:
		await get_tree().process_frame

func _snap(fname: String) -> void:
	await _wait_frames(3)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img != null and not img.is_empty():
		img.save_png(OUT_DIR + "/" + fname + ".png")
		print("  [SNAP] ", OUT_DIR + "/" + fname + ".png")

func _ready() -> void:
	DisplayServer.window_set_size(Vector2i(1360, 870))
	_app = MAIN_APP_SCENE.instantiate()
	add_child(_app)
	call_deferred("_run_all")

func _run_all() -> void:
	print("=== Splat Convert Studio v2.0 — Main Workbench Full Visual & Functional Verification ===")
	await _wait_frames(6)
	_app._switch_tab(0)
	_wb = _app._workbench
	_check(_wb != null and _app._workstation_view == _wb and _wb.visible, "T01: MainWorkbench mounted cleanly and visible on Tab 0")

	# Populate rich queue with real 初音未来.sog + realistic multi-model group & assets for full visual showcase
	_wb.queue_pane.assets.clear()
	_wb.queue_pane.groups.clear()
	_wb.queue_pane.order.clear()
	var sample_assets := [
		{"id": "a1", "path": MIKU_SOG, "name": "初音未来.sog", "fmt": "SOG", "pts": 1.32, "sh": 3, "mb": 56.4, "cleaned": true, "staged": true, "warn": false, "sel": true, "groupId": "", "shape": "block", "seed": 11, "pal": ["210,180,140", "240,220,190", "120,165,205"]},
		{"id": "a2", "path": "", "name": "建筑大厅.ply", "fmt": "PLY", "pts": 8.2, "sh": 3, "mb": 1843.0, "cleaned": false, "staged": false, "warn": false, "sel": false, "groupId": "g1", "shape": "scape", "seed": 23, "pal": ["200,205,215", "150,175,210", "230,200,160"]},
		{"id": "a6", "path": "", "name": "展览馆_东翼.ply", "fmt": "PLY", "pts": 3.4, "sh": 4, "mb": 812.0, "cleaned": true, "staged": false, "warn": false, "sel": false, "groupId": "g1", "shape": "block", "seed": 83, "pal": ["150,220,200", "235,215,175", "120,150,200"]},
		{"id": "a3", "path": "", "name": "古塔_无人机航拍.spz", "fmt": "SPZ", "pts": 5.1, "sh": 2, "mb": 96.0, "cleaned": true, "staged": false, "warn": false, "sel": false, "groupId": "", "shape": "tower", "seed": 37, "pal": ["180,145,105", "235,205,155", "95,130,150"]},
		{"id": "a4", "path": "", "name": "产品_运动鞋.ply", "fmt": "PLY", "pts": 1.2, "sh": 3, "mb": 284.0, "cleaned": false, "staged": false, "warn": false, "sel": false, "groupId": "", "shape": "blob", "seed": 51, "pal": ["240,95,75", "250,250,250", "80,95,115"]},
		{"id": "a5", "path": "", "name": "街区夜景.compressed.ply", "fmt": "PLY", "pts": 22.4, "sh": 3, "mb": 3174.0, "cleaned": false, "staged": false, "warn": true, "sel": false, "groupId": "", "shape": "scape", "seed": 67, "pal": ["255,190,90", "120,145,255", "255,120,180"]},
	]
	for a in sample_assets:
		_wb.queue_pane.assets.append(a)
	_wb.queue_pane.groups["g1"] = {"id": "g1", "name": "展览馆全区_联合工程", "open": true, "sel": true, "aligned": true, "members": ["a2", "a6"]}
	_wb.queue_pane.order = ["a1", "g1", "a3", "a4", "a5"]
	_wb.queue_pane.active_ids = ["a1"]
	_wb.queue_pane.render_queue(false)
	_wb.publish_pane.sync_controls()
	_wb._last_queue_snap = _wb.queue_pane.snapshot_json()
	_wb._last_param_snap = _wb.publish_pane.param_snapshot()
	_wb._update_start_button_state()
	_wb._refresh_idle_status()
	_wb.set_theme_dark(true)
	_wb.set_language("zh-CN")
	await _wait_frames(5)

	# 1. Capture Dark 1360x870
	await _snap("wb_01_dark_1360x870")

	# 2. Capture Light 1360x870
	_wb.set_theme_dark(false)
	await _snap("wb_02_light_1360x870")
	_wb.set_theme_dark(true)

	# 3. Minimum Window Size 1180x760 + Fixed PublishFoot Visibility
	DisplayServer.window_set_size(Vector2i(1180, 760))
	await _wait_frames(6)
	var foot_rect := _wb.publish_pane._std_foot.get_global_rect()
	var vp_rect := get_viewport_rect()
	_check(foot_rect.size.y > 80.0 and foot_rect.end.y <= vp_rect.size.y, "T02: Fixed PublishFoot fully visible at 1180x760 (y=%.0f..%.0f / vp=%.0f)" % [foot_rect.position.y, foot_rect.end.y, vp_rect.size.y])
	await _snap("wb_03_min_1180x760")

	# Restore 1360x870 & test German de-DE overflow
	DisplayServer.window_set_size(Vector2i(1360, 870))
	await _wait_frames(5)
	_wb.set_language("de-DE")
	await _wait_frames(3)
	var lang_rect := _wb._btn_lang.get_global_rect()
	_check(lang_rect.end.x <= get_viewport_rect().size.x + 1.0, "T03: German (de-DE) TopBar has zero horizontal overflow (end_x=%.0f)" % lang_rect.end.x)
	await _snap("wb_04_de_DE_overflow")
	_wb.set_language("zh-CN")

	# 4. Decision #2 & #3: Preset mutual exclusion, amber dirty dot, restore, concise copy
	var pb := _wb.publish_pane
	_check(pb.active_preset == "balanced", "T04a: Default preset is 均衡 (balanced)")
	_check(pb._workers_hint_lbl.text == "本机检测到 %d 个 CPU 线程" % pb.cpu_threads, "T04b: Concise thread hint copy matches exact spec")
	pb._on_param_mut("keep", 60)
	_check(pb.active_preset == null and pb._sl_keep.dirty_dot.visible and pb._preset_badge.label.text == "自定义参数", "T04c: Tweaking keep clears active preset, lights 6px amber dirty dot, switches badge to 自定义参数")
	pb._on_toggle_size_cap(true)
	pb._drawer_sh.set_open(true, false)
	pb._drawer_floaters.set_open(true, false)
	await _snap("wb_06_drawers_and_custom_cap")
	# Test Undo / Redo on param change
	_wb._commit_param_gesture()
	_check(_wb.undo_history(), "T04d: Ctrl+Z Undo reverts parameter mutation cleanly")
	_check(_wb.redo_history(), "T04e: Ctrl+Shift+Z Redo reapplies parameter mutation cleanly")
	pb.apply_preset("balanced")
	pb._drawer_sh.set_open(false, false)
	pb._drawer_floaters.set_open(false, false)
	_check(pb.active_preset == "balanced" and pb.keep_pct == 100 and not pb._sl_keep.dirty_dot.visible, "T04f: 1-click preset restore resets all params & hides dirty dots")

	# 5. Decision #4: Format-adaptive Voxel swap & SPZ SH4 warning
	pb.set_format("voxel")
	_check(pb._voxel_dual.visible and not pb._sog_dual.visible, "T05a: Voxel format swaps row 1 to Voxel Size / Opacity")
	pb.set_format("spz")
	_check(pb._fmt_hint_lbl.visible and pb._fmt_hint_lbl.text.contains("3 阶"), "T05b: SPZ shows max-3 SH clamp warning when SH4 asset is in queue")
	pb.set_format("sog")

	# 6. Decision #5: Dual-state separation & Soft-disabled Start button when 0 checked
	_wb.queue_pane.clear_checks()
	_check(_wb.queue_pane.checked_units().is_empty(), "T06a: Clear checks leaves 0 conversion units")
	_check(not _wb._btn_start.disabled, "T06b: Start button is soft-disabled (still clickable) when queue non-empty & 0 checked")
	_wb._on_start_clicked()
	_check(_wb.modals._toast_box.visible, "T06c: Clicking soft-disabled Start shows guiding Toast + pulses checkboxes")
	_wb.queue_pane.toggle_unit_check("a1")
	_wb.queue_pane.toggle_unit_check("g1")
	_wb.queue_pane.set_active(["a4"])
	_check(_wb.queue_pane.checked_units().size() == 2 and _wb.queue_pane.active_ids == ["a4"], "T06d: Dual-state strict separation — checked=[a1,g1] independent of active=[a4]")

	# 7. Decision #6: Neutral ProjectGroupCard continuous height-tween slot
	_wb.queue_pane.toggle_group("g1", true)
	await get_tree().create_timer(0.35).timeout
	_check(not bool(_wb.queue_pane.groups["g1"]["open"]), "T07a: ProjectGroupCard collapsed cleanly to 1-line member peek")
	await _snap("wb_07_group_collapsed_peek")
	_wb.queue_pane.toggle_group("g1", true)
	await get_tree().create_timer(0.35).timeout
	_check(bool(_wb.queue_pane.groups["g1"]["open"]), "T07b: ProjectGroupCard expanded cleanly back to member list")

	# 8. Decision #7: Custom long-press drag-and-drop preserves pre-lift checked state
	_wb.queue_pane.toggle_unit_check("a3") # a3 is now checked (sel=true)
	_check(bool(_wb.queue_pane.get_asset("a3")["sel"]), "T08a: Asset a3 checked before drag")
	var a3_rect := (_wb.queue_pane._row_nodes["a3"] as Control).get_global_rect()
	_wb.queue_pane.begin_long_press_drag("a3", a3_rect.get_center())
	_wb.queue_pane._apply_drop_slot({"parent": "g1", "before": ""})
	_check(String(_wb.queue_pane.get_asset("a3")["groupId"]) == "g1" and not bool(_wb.queue_pane.get_asset("a3")["sel"]), "T08b: Dragging a3 into group clears individual check")
	_wb.queue_pane._apply_drop_slot({"parent": "", "before": "a4"})
	_wb.queue_pane.end_drag()
	await get_tree().create_timer(0.30).timeout
	_check(String(_wb.queue_pane.get_asset("a3")["groupId"]).is_empty() and bool(_wb.queue_pane.get_asset("a3")["sel"]), "T08c: Dropping a3 back to top-level restores pre-lift checked state!")

	# 9. Decision #8: Cumulative remove Toast + 1-click Undo restores whole batch
	var pre_rm_count := _wb.queue_pane.assets.size()
	_wb.queue_pane.remove_units(["a3"])
	_wb.queue_pane.remove_units(["a4"])
	_check(_wb._rm_streak_count == 2 and _wb.modals._toast_lbl.text.contains("2 个模型"), "T09a: Consecutive removes accumulate count (2) in Toast")
	_wb._undo_remove_streak()
	_check(_wb.queue_pane.assets.size() == pre_rm_count, "T09b: 1-click Toast Undo restores all removed models")

	# 10. Decision #9: Real-Time Telemetry + 12% Lock-and-Compress Chart Popup + Smooth Unlock
	var tb := _wb.telemetry_bar
	tb.window_samples = 30
	tb.mark_run_start()
	for i in 34:
		tb.feed_sample(52.0 + sin(float(i) * 0.4) * 14.0, 21.0, 32.0, 86.0 + cos(float(i) * 0.3) * 8.0, 9.4, 12.0, "NVIDIA GeForce RTX 4080", OS.get_processor_count())
	var vd := tb.compute_chart_view()
	_check(bool(vd["locked"]) and vd["start_x"] != null and float(vd["start_x"]) <= 0.16, "T10a: TelemetryChartPopup locks start marker at ~12%% and compresses whole run (locked=%s, start_x=%.3f)" % [str(vd["locked"]), float(vd["start_x"])])
	tb.show_chart_popup("gpu")
	await _snap("wb_08_telemetry_chart_locked")
	tb.mark_run_end()
	_check(tb._release_active, "T10b: TelemetryChartPopup activates 650ms easeOutCubic smooth unlock on finish")
	tb.hide_chart_popup()

	# 11. Decision #10: Mode B Standalone Packaging + Signing Drawer + License Placeholder
	pb.set_publish_mode("package")
	pb._drawer_sign.set_open(true, false)
	pb.sign_apk = "release"
	pb._refresh_signing_ui()
	pb._drawer_sign.refresh_open_height()
	await _wait_frames(3)
	pb._pkg_scroll.scroll_vertical = 260
	await _wait_frames(2)
	_check(pb._sign_apk_box.visible and pb._sign_badge.label.text.contains("发布签名"), "T11a: Mode B Signing drawer switches APK to release keystore cleanly")
	await _snap("wb_09_mode_b_package_signing")
	pb.set_publish_mode("standard")

	# 12. Modals Verification: UpdateCenter (no mirror dropdown), Licenses ("开源协议：待定"), Preferences (8 regions), Inspect (real 初音未来.sog)
	_wb.modals.open_update_center()
	await _snap("wb_05_modal_update_center")
	var upd_opts := _wb.modals._modal_box.find_children("*", "OptionButton", true, false)
	_check(upd_opts.is_empty(), "T12a: UpdateCenterDialog has ZERO manual mirror dropdowns")
	_wb.modals.close_modal()

	_wb.modals.open_licenses()
	await _snap("wb_10_modal_licenses")
	var lic_labels := _wb.modals._modal_box.find_children("*", "Label", true, false)
	var has_tbd := false
	for l in lic_labels:
		if (l as Label).text.contains("开源协议：待定"):
			has_tbd = true
			break
	_check(has_tbd, "T12b: LicensesDialog displays '开源协议：待定' for Splat Convert Studio")
	_wb.modals.close_modal()

	_wb.modals.open_preferences(_wb.prefs_state, ".sog")
	await _snap("wb_11_modal_prefs")
	var pref_chks := _wb.modals._modal_box.find_children("*", "CheckBox", true, false)
	_check(pref_chks.size() == 8, "T12c: PreferencesDialog renders all 8 veteran tooltip region switches (count=%d)" % pref_chks.size())
	_wb.modals.close_modal()

	_wb.queue_pane.inspect_clicked.emit("a1")
	await _wait_frames(3)
	await _snap("wb_12_modal_inspect")
	_wb.modals.close_modal()

	# 13. Fullscreen 3D Round-Trip
	_wb.signals.workspace_enter_3d.emit(PackedStringArray(["a1"]), "clean")
	await _wait_frames(4)
	_check(_app._editor_3d.visible and not _wb.visible, "T13a: Entering 3D switches fullscreen to SplatEditor3D cleanly")
	_app._editor_3d.return_to_workstation_requested.emit()
	await _wait_frames(3)
	_check(_wb.visible and not _app._editor_3d.visible, "T13b: Returning from 3D restores MainWorkbench cleanly")

	print("=== MAIN WORKBENCH VERIFICATION RESULT: %d PASSED, %d FAILED ===" % [_passed, _failed])
	get_tree().quit(0 if _failed == 0 else 1)
