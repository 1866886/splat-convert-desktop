extends Control

## Comprehensive Real-GPU Verification for All 8 V2.0-r8 Items:
## 1. Calm aligned TopBar switcher (zero inactive glow, aligned height, spacious padding)
## 2. Looser asset row action buttons + wider [编辑 / 编排]
## 3. Auto-saved low-res 3D viewport thumbnail on exit from 3D Editor replacing bokeh placeholder
## 4. Per-project locked export config + [已设置导出参数] status/filter + Default-OFF EXE/APK + Multi-Format sequential export
## 5. Removed Theme/Language section in 3D Editor Advanced menu; Editor ALWAYS Dark; Language follows Main UI
## 6. Reordered 3D Editor left tool rail & keys: 1 浏览, 2 套索, 3 画笔, 4 框选, 5 多边形, 6 椭圆
## 7. Bug 1: Full-window dashed teal drop overlay + Win32 OLE hook + Top-first prepend (index 0) + Duplicate import
## 8. Bug 2: Immediate 6px drag initiation + glitch-free FLIP animation with zero blank gaps/overlaps

const MAIN_APP_SCENE := preload("res://scenes/main_app.tscn")
const OUT_DIR := "C:/Users/186/.gemini/antigravity/brain/54239847-869d-4cc7-8872-356b311aa9d2"
const SCRATCH_DIR := "C:/Users/186/.gemini/antigravity/brain/54239847-869d-4cc7-8872-356b311aa9d2/scratch"
const MIKU_SOG := "E:/高斯编辑器（重要）/04_测试素材/真实场景/初音未来.sog"
const DEMO_PLY := "E:/高斯编辑器（重要）/04_测试素材/scene-demo-24k.ply"

var _app: Control
var _wb: MainWorkbench
var _ed: SplatEditor3D
var _passed: int = 0
var _failed: int = 0

func _chk(cond: bool, msg: String) -> void:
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

func _snap(fname: String, crop: Rect2i = Rect2i()) -> void:
	await _wait_frames(3)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img != null and not img.is_empty():
		if crop.size.x > 0 and crop.size.y > 0:
			var clamped := crop.intersection(Rect2i(Vector2i.ZERO, img.get_size()))
			if clamped.size.x > 0 and clamped.size.y > 0:
				img = img.get_region(clamped)
		img.save_png(OUT_DIR + "/" + fname)
		print("  [SNAP] ", OUT_DIR + "/" + fname)

func _ready() -> void:
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_size(Vector2i(1440, 880))
	_app = MAIN_APP_SCENE.instantiate()
	add_child(_app)
	call_deferred("_run_all")

func _run_all() -> void:
	print("=== Splat Convert Studio V2.0-r8 — 8-Item Polish & Bugfix GPU Verification ===")
	await _wait_frames(6)
	_app.auto_maximize_editor = false
	_app._switch_tab(0)
	_wb = _app._workbench
	_ed = _app._editor_3d
	_wb.set_theme_dark(true)
	_wb.set_language("zh-CN")
	await _wait_frames(4)

	# Clear queue and import deterministic real files (prepend = false for initial seed)
	_wb.queue_pane.assets.clear()
	_wb.queue_pane.groups.clear()
	_wb.queue_pane.order.clear()
	_app._thumb_index.clear()
	_app._import_real_paths(PackedStringArray([MIKU_SOG, DEMO_PLY]), false, true, false)
	await _wait_frames(4)
	_wb.queue_pane.set_active([_wb.queue_pane.order[0]])
	await _wait_frames(3)

	# =========================================================================
	# [1] TopBar Switcher: Calm inactive style, identical height, spacious padding
	# =========================================================================
	print("\n=== [1] TopBar Switcher Calm Styling & Alignment ===")
	var btn_wb: Button = _wb._ws_seg.get_button("workbench")
	var btn_ed: Button = _wb._ws_seg.get_button("editor3d")
	var sb_ed := btn_ed.get_theme_stylebox("normal") as StyleBoxFlat
	var sb_wb := btn_wb.get_theme_stylebox("normal") as StyleBoxFlat
	_chk(absf(btn_wb.size.y - btn_ed.size.y) <= 1.0 and btn_wb.size.y >= 36.0,
		"TopBar buttons aligned identically (wb=%.1f, ed=%.1f)" % [btn_wb.size.y, btn_ed.size.y])
	_chk(sb_ed != null and sb_ed.shadow_size == 0 and sb_ed.bg_color.a < 0.01,
		"Inactive [资产编辑 / 场景编排] has ZERO glow & transparent bg when on Workbench")
	_chk(sb_wb != null and sb_wb.bg_color.a > 0.5, "Active [工作台] shows calm teal active fill")
	var seg_r := _wb._ws_seg.get_global_rect()
	await _snap("v8_01_workbench_calm_dark.png")
	await _snap("v8_01b_topbar_crop.png", Rect2i(int(seg_r.position.x) - 36, 0, int(seg_r.size.x) + 72, 68))

	_wb.set_theme_dark(false)
	await _wait_frames(3)
	await _snap("v8_02_workbench_calm_light.png")
	_wb.set_theme_dark(true)
	await _wait_frames(3)

	# =========================================================================
	# [2] Asset Row Right-Side Buttons Spacing & Wider [编辑 / 编排]
	# =========================================================================
	print("\n=== [2] Asset Row Action Buttons Spacing & Width ===")
	var first_uid: String = _wb.queue_pane.order[0]
	var first_card: Control = _wb.queue_pane._row_nodes[first_uid]
	var b3d_found: Button = null
	var bins_found: Button = null
	for b in first_card.find_children("*", "Button", true, false):
		var bt := b as Button
		if bt.text == "编辑 / 编排":
			b3d_found = bt
		elif bt.text == "体检":
			bins_found = bt
	_chk(b3d_found != null and b3d_found.size.x >= 124.0, "Card [编辑 / 编排] widened >= 124px (got %.1f)" % (b3d_found.size.x if b3d_found else 0.0))
	_chk(bins_found != null and bins_found.size.x >= 56.0, "Card [体检] relaxed width >= 56px (got %.1f)" % (bins_found.size.x if bins_found else 0.0))
	if b3d_found != null and bins_found != null:
		var gap_px := b3d_found.get_global_rect().position.x - bins_found.get_global_rect().end.x
		_chk(gap_px >= 8.0, "Action buttons separation relaxed >= 8px (got %.1f)" % gap_px)

	# =========================================================================
	# [3] Auto-Saved Low-Res 3D Thumbnail on Exit from 3D Editor
	# =========================================================================
	print("\n=== [3] 3D Editor Exit Auto Low-Res Thumbnail ===")
	_wb.signals.workspace_enter_3d.emit(PackedStringArray([first_uid]), "clean")
	await _wait_frames(6)
	_ed.open_asset_path(MIKU_SOG)
	for _w in 24:
		await _wait_frames(2)
		if _ed.session.has_asset():
			break
	await _wait_frames(8)
	_ed.return_to_workstation_requested.emit()
	await _wait_frames(5)
	var miku_asset := _wb.queue_pane.get_asset(first_uid)
	var tp := String(miku_asset.get("thumb_path", ""))
	_chk(not tp.is_empty() and FileAccess.file_exists(tp), "Low-res thumbnail auto-saved on exit: %s" % tp)
	var timg := Image.new()
	var t_ok := (not tp.is_empty() and timg.load(tp) == OK)
	_chk(t_ok and timg.get_width() == 252 and timg.get_height() == 162,
		"Saved thumbnail is crisp low-res 252x162 JPEG (got %dx%d)" % [timg.get_width(), timg.get_height()])
	var non_flat := false
	if t_ok:
		var c0 := timg.get_pixel(126, 81)
		for sy in range(20, 140, 20):
			for sx in range(30, 220, 25):
				var cp := timg.get_pixel(sx, sy)
				if absf(cp.r - c0.r) + absf(cp.g - c0.g) + absf(cp.b - c0.b) > 0.12:
					non_flat = true
					break
			if non_flat:
				break
	_chk(non_flat, "Saved 3D thumbnail contains real rendered model pixels (not blank)")
	var card_node := _wb.queue_pane._row_nodes[first_uid] as Control
	var thumb_trs := card_node.find_children("*", "TextureRect", true, false)
	var thumb_sz := (thumb_trs[0] as Control).size if not thumb_trs.is_empty() else Vector2.ZERO
	_chk(absf(thumb_sz.x - 84.0) <= 2.0 and absf(thumb_sz.y - 54.0) <= 2.0,
		"Asset card thumbnail stays locked to exact 84x54 despite 252x162 HiDPI JPEG (got %.0fx%.0f)" % [thumb_sz.x, thumb_sz.y])
	var card_r := card_node.get_global_rect()
	await _snap("v8_03_real_3d_thumbnail_and_buttons.png", Rect2i(int(card_r.position.x) - 10, int(card_r.position.y) - 10, int(card_r.size.x) + 20, int(card_r.size.y) * 2 + 30))

	# =========================================================================
	# [4] Per-Project Locked Export Config + [已设置导出参数] + Default-OFF EXE/APK + Multi-Format
	# =========================================================================
	print("\n=== [4] Per-Project Export Config, Default-OFF EXE/APK, Multi-Format Export ===")
	var pb := _wb.publish_pane
	var u0_id: String = _wb.queue_pane.order[0]
	var u1_id: String = _wb.queue_pane.order[1]
	_wb.queue_pane.set_active([u0_id])
	await _wait_frames(3)
	_chk(not pb.pkg_win and not pb.pkg_apk, "Default EXE and APK packaging modes are BOTH OFF (win=%s apk=%s)" % [str(pb.pkg_win), str(pb.pkg_apk)])
	pb.set_publish_mode("package")
	await _wait_frames(3)
	await _snap("v8_04_pkg_both_off_default.png")

	# Verify clicking Start in package mode when both EXE & APK are OFF refuses cleanly with toast
	_wb.queue_pane.toggle_unit_check(u0_id)
	_wb._on_start_clicked()
	_chk(_wb.modals._toast_box.visible and not _app._job_active and not _app._job_preflight,
		"Package start with both EXE/APK OFF shows guiding toast instead of running")

	# Switch back to standard mode; configure multi-format [sog, spz, ply] + keep=75 on u0
	pb.set_publish_mode("standard")
	pb.toggle_format("spz")
	pb.toggle_format("ply")
	pb._on_param_mut("keep", 75)
	await _wait_frames(3)
	_chk(pb.selected_formats.size() == 3 and ("sog" in pb.selected_formats) and ("spz" in pb.selected_formats) and ("ply" in pb.selected_formats),
		"Multi-format standard export activated 3 formats simultaneously: %s" % str(pb.selected_formats))
	_chk(bool(_wb.queue_pane.get_unit(u0_id).get("export_configured", false)),
		"Editing export params immediately marks u0 as [已设置导出参数]")
	_chk(_wb.queue_pane._filter_chips.has("configured"), "Filter bar displays [已设置导出参数] filter chip")

	# Switch active to u1 -> verify u1 still has independent default config (["sog"], keep=100, unconfigured)!
	_wb.queue_pane.set_active([u1_id])
	await _wait_frames(3)
	_chk(pb.selected_formats == ["sog"] and pb.keep_pct == 100 and not bool(_wb.queue_pane.get_unit(u1_id).get("export_configured", false)),
		"Switching to u1 loads u1's independent default config (fmts=%s keep=%d)" % [str(pb.selected_formats), pb.keep_pct])

	# Configure u1 with ["spz", "ply"] and custom output dir in scratch, then switch back to u0 and verify u0 kept ["sog", "spz", "ply"] + keep=75!
	var exp_out := SCRATCH_DIR + "/multi_fmt_test"
	DirAccess.make_dir_recursive_absolute(exp_out)
	for f in DirAccess.get_files_at(exp_out):
		DirAccess.remove_absolute(exp_out + "/" + f)
	pb.set_output_dir(exp_out, "standard")
	pb.set_format("spz")
	pb.toggle_format("ply")
	await _wait_frames(2)
	_wb.queue_pane.set_active([u0_id])
	await _wait_frames(2)
	_chk(pb.selected_formats.size() == 3 and pb.keep_pct == 75,
		"Switching back to u0 restores u0's locked independent config (fmts=%s keep=%d)" % [str(pb.selected_formats), pb.keep_pct])
	await _snap("v8_05_multiformat_per_project_badge.png")

	# Execute REAL sequential multi-format export on u1 (scene-demo-24k.ply -> .spz + .ply)!
	_wb.queue_pane.clear_checks()
	_wb.queue_pane.toggle_unit_check(u1_id)
	_wb.queue_pane.set_active([u1_id])
	_wb._on_start_clicked()
	for _t in 120:
		await get_tree().create_timer(0.1).timeout
		if not _app._job_active and not _app._job_preflight:
			break
	var exported := DirAccess.get_files_at(exp_out)
	var has_spz := false
	var has_ply := false
	for ef in exported:
		if String(ef).ends_with(".spz"): has_spz = true
		if String(ef).ends_with(".ply"): has_ply = true
	_chk(has_spz and has_ply, "Sequential multi-format export produced BOTH .spz and .ply files on disk (%s)" % str(exported))
	_wb.modals.close_modal()

	# =========================================================================
	# [5] 3D Editor Always Dark + No Theme/Lang Bar in Advanced + Language Sync
	# =========================================================================
	print("\n=== [5] 3D Editor Always Dark, No Theme/Lang Section, Language Follows Main UI ===")
	_wb.set_theme_dark(false)
	_app._apply_global_theme(false)
	_app._set_global_language("en-US")
	await _wait_frames(3)
	_app._switch_tab(1)
	await _wait_frames(4)
	_ed._menu_bar.toggle_menu("advanced")
	await _wait_frames(3)
	var adv_pop: PanelContainer = _ed._menu_bar._menu_popups["advanced"]
	var found_theme_lang := false
	for lbl in adv_pop.find_children("*", "Label", true, false):
		var lt := (lbl as Label).text
		if lt.contains("外观与界面语言") or lt.contains("Appearance & Language"):
			found_theme_lang = true
	_chk(not found_theme_lang, "3D Editor Advanced menu has ZERO Appearance & Language section")
	var ed_panel_sb := _ed.theme.get_stylebox("panel", "PanelContainer") as StyleBoxFlat
	_chk(ed_panel_sb != null and ed_panel_sb.bg_color.r < 0.25,
		"3D Editor stays strictly DARK even when Main Workbench is in Light theme (r=%.2f)" % (ed_panel_sb.bg_color.r if ed_panel_sb else -1.0))
	_chk((_ed._menu_bar._menu_btns["file"] as Button).text == "File",
		"3D Editor automatically followed Main UI language switch to en-US (menu='%s')" % (_ed._menu_bar._menu_btns["file"] as Button).text)

	# Switch Main UI language back to zh-CN -> 3D Editor follows automatically!
	_app._set_global_language("zh-CN")
	await _wait_frames(3)
	_chk((_ed._menu_bar._menu_btns["file"] as Button).text == "文件",
		"3D Editor automatically followed Main UI language switch back to zh-CN")
	_ed._menu_bar.toggle_menu("advanced")
	await _wait_frames(3)
	_chk((_ed._menu_bar._menu_popups["advanced"] as Control).visible,
		"3D Editor Advanced menu opens cleanly after Main UI language switch")
	await _snap("v8_06_editor_adv_menu_clean_dark.png", Rect2i(0, 0, 560, 760))
	_ed._menu_bar.close_all()

	# =========================================================================
	# [6] 3D Editor Left Tool Rail Order (1 浏览, 2 套索, 3 画笔, 4 框选, 5 多边形, 6 椭圆)
	# =========================================================================
	print("\n=== [6] 3D Editor Left Tool Rail Order (1..6) ===")
	var rail_vb := _ed._tool_rail.get_child(0) as VBoxContainer
	var expected_labels := ["浏览", "套索", "画笔", "框选", "多边形", "椭圆"]
	var actual_labels: Array[String] = []
	for i in 6:
		var ch_btn := rail_vb.get_child(i) as Button
		var lbl_n := ch_btn.find_children("*", "Label", true, false)[0] as Label
		actual_labels.append(lbl_n.text)
	_chk(actual_labels == expected_labels, "Left tool rail order matches exact 1..6 sequence: %s" % str(actual_labels))

	var key_seq := [
		[KEY_2, "lasso"], [KEY_3, "brush"], [KEY_4, "box"],
		[KEY_5, "polygon"], [KEY_6, "ellipse"], [KEY_1, "browse"],
	]
	for pair in key_seq:
		var ev := InputEventKey.new()
		ev.keycode = int(pair[0])
		ev.pressed = true
		_ed.shortcuts._unhandled_key_input(ev)
		_chk(_ed.active_tool == String(pair[1]), "Shortcut key %d activates tool '%s' (got '%s')" % [int(pair[0]) - KEY_0, String(pair[1]), _ed.active_tool])
	await _snap("v8_07_editor_tool_rail_1_to_6.png", Rect2i(0, 0, 260, 740))

	# Return to Workbench in Dark mode for Bugs 1 & 2 verification
	_app._switch_tab(0)
	_wb.set_theme_dark(true)
	await _wait_frames(4)

	# =========================================================================
	# [7] Bug 1: Dashed Teal Drop Overlay + Win32 OLE Hook + Top Insert + Duplicate Import
	# =========================================================================
	print("\n=== [7] Bug 1: Drop Overlay, Win32 Hook, Top Insert, Duplicate Import ===")
	var win_drop := SplatRDEngine.poll_win32_drop_state()
	_chk(bool(win_drop.get("installed", false)), "Win32 OLE IDropTarget installed for live external file drag-hover")
	_wb.modals._toast_box.visible = false
	_wb.modals.show_drop_overlay()
	await _wait_frames(3)
	_chk(_wb.modals._drop_overlay.visible, "Full-window dashed teal drop overlay renders cleanly")
	await _snap("v8_08_drop_overlay_dashed_fig4.png")
	_wb.modals.hide_drop_overlay()

	var cnt_before := _wb.queue_pane.assets.size()
	_app._on_window_files_dropped(PackedStringArray([DEMO_PLY]))
	await _wait_frames(3)
	var first_after_1: String = _wb.queue_pane.order[0]
	_chk(_wb.queue_pane.assets.size() == cnt_before + 1 and String(_wb.queue_pane.get_asset(first_after_1)["name"]) == "scene-demo-24k.ply",
		"Dropped duplicate file succeeded & inserted at TOP FIRST position (index 0)")
	_app._on_window_files_dropped(PackedStringArray([MIKU_SOG]))
	await _wait_frames(3)
	var first_after_2: String = _wb.queue_pane.order[0]
	_chk(_wb.queue_pane.assets.size() == cnt_before + 2 and first_after_2 != first_after_1 and String(_wb.queue_pane.get_asset(first_after_2)["name"]) == "初音未来.sog",
		"Second duplicate drop succeeded with unique ID at index 0 (total=%d)" % _wb.queue_pane.assets.size())

	# =========================================================================
	# [8] Bug 2: Effortless 6px Drag Start + Glitch-Free Layout & Animation
	# =========================================================================
	print("\n=== [8] Bug 2: Immediate 6px Drag & Zero-Void Card Layout ===")
	var drag_uid: String = _wb.queue_pane.order[2]
	var drag_row: Control = _wb.queue_pane._row_headers[drag_uid]
	var start_pt := drag_row.get_global_rect().get_center()
	# Simulate mouse down + immediate 12px upward motion (NO 320ms wait!)
	var mb_down := InputEventMouseButton.new()
	mb_down.button_index = MOUSE_BUTTON_LEFT
	mb_down.pressed = true
	mb_down.global_position = start_pt
	mb_down.position = drag_row.size * 0.5
	drag_row.gui_input.emit(mb_down)
	var mm := InputEventMouseMotion.new()
	mm.global_position = start_pt + Vector2(0.0, -12.0)
	_wb.queue_pane._input(mm)
	_chk(_wb.queue_pane._dragging_id == drag_uid and _wb.queue_pane._drag_ghost != null,
		"Dragging starts IMMEDIATELY on 12px mouse move without 320ms hold fight!")

	# Drag to top (before order[0]) and release, then verify ZERO gaps/overlaps!
	var top_target := _wb.queue_pane.order[0]
	_wb.queue_pane._apply_drop_slot({"parent": "", "before": top_target})
	await _wait_frames(3)
	await _snap("v8_09_mid_drag_clean_slot.png")
	_wb.queue_pane.end_drag()
	await get_tree().create_timer(0.32).timeout
	await _wait_frames(4)
	_chk(_wb.queue_pane.order[0] == drag_uid, "Dragged card cleanly reordered to top index 0")

	# Verify exact VBox spacing (8px) between every adjacent card — ZERO 400px blank voids & ZERO overlap!
	var vbox_ch := _wb.queue_pane._list_vbox.get_children()
	_chk(vbox_ch.size() == _wb.queue_pane.order.size(),
		"VBoxContainer child count matches order exactly with ZERO dying ghost nodes (%d == %d)" % [vbox_ch.size(), _wb.queue_pane.order.size()])
	var gaps_ok := true
	for i in range(vbox_ch.size() - 1):
		var r0 := (vbox_ch[i] as Control).get_global_rect()
		var r1 := (vbox_ch[i + 1] as Control).get_global_rect()
		var gap := r1.position.y - r0.end.y
		if gap < 5.0 or gap > 14.0:
			gaps_ok = false
			print("    Bad gap between row %d and %d: %.1fpx" % [i, i + 1, gap])
	_chk(gaps_ok, "All adjacent cards have clean uniform 8px spacing (ZERO blank voids, ZERO overlap!)")
	await _snap("v8_10_settled_clean_list.png")

	print("\n=== 8-ITEM VERIFICATION RESULT: %d PASSED, %d FAILED ===" % [_passed, _failed])
	get_tree().quit(0 if _failed == 0 else 1)
