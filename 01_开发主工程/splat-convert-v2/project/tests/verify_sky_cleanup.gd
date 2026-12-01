extends Control

const ART_DIR := "C:/Users/186/.gemini/antigravity/brain/54239847-869d-4cc7-8872-356b311aa9d2"
const YAORAO_PATH := "E:/高斯编辑器（重要）/04_测试素材/真实场景/妖娆塞上.sog"
const MIKU_PATH := "E:/高斯编辑器（重要）/04_测试素材/真实场景/初音未来.sog"

var passed: int = 0
var failed: int = 0

func _chk(cond: bool, msg: String) -> void:
	if cond:
		passed += 1
		print("  [PASS] ", msg)
	else:
		failed += 1
		push_error("  [FAIL] " + msg)
		print("  [FAIL] ", msg)

func _wait_frames(n: int = 4) -> void:
	for _i in range(n):
		await get_tree().process_frame
		await RenderingServer.frame_post_draw

func _snap(name: String) -> void:
	await _wait_frames(4)
	var img := get_viewport().get_texture().get_image()
	if img != null and not img.is_empty():
		var p := ART_DIR + "/" + name
		img.save_png(p)
		print("  [SNAP] ", p, " (", img.get_width(), "x", img.get_height(), ")")

func _ready() -> void:
	DisplayServer.window_set_size(Vector2i(1600, 920))
	var main_sc := load("res://scenes/main_app.tscn") as PackedScene
	var app := main_sc.instantiate()
	add_child(app)
	await _wait_frames(8)
	var editor: SplatEditor3D = app._editor_3d

	print("=== VERIFY M09b: ONE-CLICK AERIAL SKY CLEANUP ===")

	# 1. Tool Rail & Safe Mode Contract
	var has_sky_in_smart := false
	for fg in EditorToolRail.FLYOUT_GROUPS:
		if String(fg.get("group", "")) == "smart":
			for it in fg["items"]:
				if String(it.get("id", "")) == "sky_clean":
					has_sky_in_smart = true
	_chk(has_sky_in_smart, "sky_clean registered inside left tool rail '智能 ▸' flyout")
	_chk("sky_clean" in ShortcutRouter.SAFE_MODE_BLOCKED_TOOLS, "sky_clean blocked in M12 Emergency Safe Mode")

	editor._tool_rail.toggle_flyout("smart")
	await _snap("sky_01_smart_flyout.png")
	editor._tool_rail.close_flyouts()

	editor.enter_safe_mode("verify safe mode", false)
	editor._select_tool("sky_clean")
	_chk(editor.active_tool != "sky_clean", "Safe Mode prevents activating sky_clean")
	editor.exit_safe_mode()

	# 2. Load Real 34.87M Aerial Scene (妖娆塞上.sog) & Auto-Align +Y-Up
	var load_res := editor.open_asset_path(YAORAO_PATH)
	_chk(bool(load_res.get("ok", false)), "Loaded 34.87M 妖娆塞上.sog successfully (%d pts)" % int(load_res.get("point_count", 0)))
	var align_res := editor._execute_auto_align(false)
	_chk(bool(align_res.get("ok", false)), "Auto-aligned 妖娆塞上.sog to +Y-up Y=0")
	await _wait_frames(5)

	# Compute core bounds via Stage 0 rig preview to position scenic camera looking at archway + sky + horizon!
	var rig_probe := SplatAlgorithms.plan_sky_cleanup_rig(editor.session, 12)
	var cc: Vector3 = rig_probe.get("core_center", Vector3.ZERO)
	var cr: float = float(rig_probe.get("core_radius", 20.0))
	var gy: float = float(rig_probe.get("ground_y", 0.0))
	var bh: float = float(rig_probe.get("bldg_height", 10.0))
	print("  [RIG] is_aerial=", rig_probe.get("is_aerial"), " core_r=", snappedf(cr, 0.01), " ground_y=", snappedf(gy, 0.01), " bldg_h=", snappedf(bh, 0.01), " extent_ratio=", snappedf(float(rig_probe.get("extent_ratio", 0.0)), 0.01), " sky_rgb=", rig_probe.get("sky_rgb"))
	_chk(bool(rig_probe.get("is_aerial", false)), "Stage 0 correctly classifies 妖娆塞上.sog as open aerial scene")

	# Scenic camera #1: Crystal-clear panoramic drone angle framing archway, trees, skyline & full open sky!
	var cam1_pos := cc + Vector3(cr * 0.50, bh * 1.45, cr * 0.58)
	var cam1_tgt := cc + Vector3(-cr * 0.30, bh * 0.45, -cr * 0.45)
	editor._camera.global_position = cam1_pos
	editor._camera.look_at(cam1_tgt, Vector3.UP)
	editor._cam_ctrl.target = cam1_tgt
	editor.rd_engine.invalidate_render_cache()
	await _snap("sky_02_yaorao_before.png")

	# Scenic camera #2: Alternate low-elevation wide vista looking past archway roof into opposite horizon!
	var cam2_pos := cc + Vector3(cr * 0.32, bh * 0.88, cr * 0.44)
	var cam2_tgt := cc + Vector3(-cr * 0.25, bh * 0.55, -cr * 0.40)
	editor._camera.global_position = cam2_pos
	editor._camera.look_at(cam2_tgt, Vector3.UP)
	editor._cam_ctrl.target = cam2_tgt
	editor.rd_engine.invalidate_render_cache()
	await _snap("sky_02b_yaorao_wide_before.png")

	# Return to cam1 & run full 5-stage One-Click Sky Cleanup!
	editor._camera.global_position = cam1_pos
	editor._camera.look_at(cam1_tgt, Vector3.UP)
	editor._cam_ctrl.target = cam1_tgt
	editor.rd_engine.invalidate_render_cache()
	await _wait_frames(3)

	var pre_hist_cursor := editor.session.get_history_cursor()
	editor._select_tool("sky_clean")
	# Wait for deferred auto-analysis to start and finish cleanly
	await _wait_frames(2)
	var guard_frames := 0
	while (editor._sky_clean_busy or not editor.session.has_sky_cleanup_cache()) and guard_frames < 1800:
		await get_tree().process_frame
		guard_frames += 1

	var info := editor.session.get_sky_cleanup_info()
	var m_tot := editor._context_bar.sky_clean_matched_total
	var m_sky := editor._context_bar.sky_clean_matched_sky
	var m_spk := editor._context_bar.sky_clean_matched_spike
	var m_hal := editor._context_bar.sky_clean_matched_halo
	var m_hor := editor._context_bar.sky_clean_matched_horizon
	var m_pct := editor._context_bar.sky_clean_ratio_pct
	print("  [SKY RESULT 34.87M] matched_total=", m_tot, " (", snappedf(m_pct, 0.01), "%) | sky=", m_sky, " spike=", m_spk, " halo=", m_hal, " horizon=", m_hor, " | views=", info.get("views_used"), " peel_rounds=", info.get("peel_rounds"), " cache_mb=", snappedf(float(info.get("cache_mb", 0.0)), 0.1))

	_chk(editor.session.has_sky_cleanup_cache(), "SkyCleanupCache built & active on 34.87M 妖娆塞上.sog")
	_chk(editor.session.has_sky_cleanup_preview(), "Live non-destructive sky preview active immediately after analysis")
	_chk(int(info.get("peel_rounds", 0)) >= 2, "Stage 2 multi-layer onion-peeling ran >= 2 rounds (%d)" % int(info.get("peel_rounds", 0)))
	_chk(m_tot > 50000 and m_pct < 75.0, "Matched realistic aerial sky volume (%d pts, %.2f%%) without nuking core scene" % [m_tot, m_pct])
	_chk(m_sky > 20000, "Zone 1 multi-layer sky & clouds detected (%d pts)" % m_sky)
	_chk(m_spk > 1000, "Zone 3 mid/far vertical spikes & pale fog blobs detected (%d pts)" % m_spk)
	_chk(editor.session.get_history_cursor() == pre_hist_cursor, "Analysis & live preview emit ZERO intermediate Undo steps")

	# 3. Live Slider Responsiveness & Monotonicity (all 4 channels!)
	var r_low := editor.apply_sky_cleanup_preview_now(0.20, true, 0.72, 0.45, 0.25, true)
	var r_mid := editor.apply_sky_cleanup_preview_now(0.55, true, 0.72, 0.45, 0.25, true)
	var r_hi  := editor.apply_sky_cleanup_preview_now(0.88, true, 0.72, 0.45, 0.25, true)
	print("  [SLIDER SKY] 20%%->%d, 55%%->%d (%.1fms), 88%%->%d" % [int(r_low["matched_total"]), int(r_mid["matched_total"]), float(r_mid["elapsed_ms"]), int(r_hi["matched_total"])])
	_chk(int(r_low["matched_total"]) <= int(r_mid["matched_total"]) and int(r_mid["matched_total"]) <= int(r_hi["matched_total"]), "Sky slider monotonically adjusts matched count")
	_chk(float(r_mid["elapsed_ms"]) < 260.0, "Live 34.87M preview update stays blazing fast (%.1f ms)" % float(r_mid["elapsed_ms"]))

	var r_nospk := editor.apply_sky_cleanup_preview_now(0.55, false, 0.72, 0.45, 0.25, true)
	_chk(int(r_nospk["matched_total"]) < int(r_mid["matched_total"]), "Toggling Spike/Fog switch ON catches additional vertical spikes/fog (+%d pts)" % (int(r_mid["matched_total"]) - int(r_nospk["matched_total"])))

	var r_hor_hi := editor.apply_sky_cleanup_preview_now(0.55, true, 0.72, 0.45, 0.85, true)
	_chk(int(r_hor_hi["matched_total"]) >= int(r_mid["matched_total"]), "Horizon tighten slider expands far white-edge cleanup (+%d pts)" % (int(r_hor_hi["matched_total"]) - int(r_mid["matched_total"])))

	# Restore defaults & capture high-contrast Sky-Inspection Backdrops!
	editor.apply_sky_cleanup_preview_now(0.55, true, 0.72, 0.45, 0.25, true)
	editor.set_sky_inspection_backdrop("night_blue")
	await _snap("sky_03_yaorao_night_blue.png")
	_chk(editor._world_env.environment.background_color.is_equal_approx(Color("#071530")), "Night-Blue inspection backdrop applied cleanly")

	# Wide panoramic horizon shot on Night Blue backdrop
	editor._camera.global_position = cam2_pos
	editor._camera.look_at(cam2_tgt, Vector3.UP)
	editor._cam_ctrl.target = cam2_tgt
	editor.rd_engine.invalidate_render_cache()
	await _snap("sky_03b_yaorao_wide_night_blue.png")

	# Back to cam1 -> Sunset & Checkerboard & Highlight mode
	editor._camera.global_position = cam1_pos
	editor._camera.look_at(cam1_tgt, Vector3.UP)
	editor._cam_ctrl.target = cam1_tgt
	editor.set_sky_inspection_backdrop("sunset")
	await _snap("sky_04_yaorao_sunset.png")
	_chk(editor._world_env.environment.background_mode == Environment.BG_SKY, "Sunset shader backdrop applied cleanly")

	editor.set_sky_inspection_backdrop("checker")
	await _snap("sky_05_yaorao_checker.png")

	editor.set_sky_inspection_backdrop("default")
	editor.apply_sky_cleanup_preview_now(0.55, true, 0.72, 0.45, 0.25, false)
	await _snap("sky_06_yaorao_highlight.png")

	# Restore hide preview before atomic Apply commit
	editor.apply_sky_cleanup_preview_now(0.55, true, 0.72, 0.45, 0.25, true)
	var expected_del := editor._context_bar.sky_clean_matched_total

	# 4. Atomic 1-Step Soft Delete Commit + Ctrl+Z Lossless Undo + Memory Free!
	var c_res := editor.commit_sky_cleanup_now(false)
	var cnts_after := editor.session.get_counts()
	_chk(bool(c_res.get("ok", false)) and int(c_res.get("changed", 0)) == expected_del, "Apply Clean commits exact matched splat count (%d)" % int(c_res.get("changed", 0)))
	_chk(editor.session.get_history_cursor() == pre_hist_cursor + 1, "Apply Clean records exactly 1 single atomic Undo step")
	_chk(int(cnts_after.get("deleted", 0)) == expected_del and int(cnts_after.get("hidden", 0)) == 0, "Deleted count matches & 0 orphaned hidden flags remain")
	_chk(not editor.session.has_sky_cleanup_cache(), "Temporary 139MB SkyCleanupCache freed immediately after Apply")
	_chk(editor._sky_backdrop_mode == "default", "Inspection backdrop automatically restored to default on Apply")

	editor.session.undo()
	var cnts_undo := editor.session.get_counts()
	_chk(int(cnts_undo.get("deleted", 0)) == 0, "Single Ctrl+Z restores 100% of soft-deleted sky splats cleanly")

	# 5. Non-Aerial Compact Object Safety Guard (初音未来.sog — MUST NOT nuke character!)
	var miku_load := editor.open_asset_path(MIKU_PATH)
	_chk(bool(miku_load.get("ok", false)), "Loaded 1.32M 初音未来.sog for compact-object guard check")
	await _wait_frames(4)
	var miku_hist0 := editor.session.get_history_cursor()
	editor._select_tool("sky_clean")
	await _wait_frames(2)
	guard_frames = 0
	while (editor._sky_clean_busy or not editor.session.has_sky_cleanup_cache()) and guard_frames < 900:
		await get_tree().process_frame
		guard_frames += 1
	var miku_info := editor.session.get_sky_cleanup_info()
	var miku_pct := editor._context_bar.sky_clean_ratio_pct
	print("  [MIKU GUARD] is_aerial=", miku_info.get("is_aerial"), " matched=", editor._context_bar.sky_clean_matched_total, " (", snappedf(miku_pct, 0.01), "%)")
	_chk(not bool(miku_info.get("is_aerial", true)), "Compact figurine 初音未来.sog correctly detected as non-aerial")
	_chk(miku_pct < 5.0, "Compact figurine subject protected (<5%% matched: %.2f%%)" % miku_pct)

	# Cancel cleans up cleanly with 0 Undo steps
	editor.cancel_sky_cleanup_now(true)
	var miku_cnts := editor.session.get_counts()
	_chk(editor.session.get_history_cursor() == miku_hist0, "Cancel leaves 0 Undo steps")
	_chk(int(miku_cnts.get("hidden", 0)) == 0 and int(miku_cnts.get("deleted", 0)) == 0 and not editor.session.has_sky_cleanup_cache(), "Cancel restores state & frees cache cleanly")

	print("=== VERIFY M09b SUMMARY: PASSED=", passed, " FAILED=", failed, " ===")
	get_tree().quit(0 if failed == 0 else 1)
