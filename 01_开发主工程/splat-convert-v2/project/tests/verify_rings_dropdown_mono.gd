extends Control

## Real-GPU RTX 4080 Verification & Visual Inspection Suite for:
## 1. SuperSplat-style Rings Display Mode (full Gaussian body + subtle boundary ring + visible-only GPU bitset) + FPS/ms benchmark
## 2. Beautified Mode Switcher & Unified Attached StudioDropdown (Dark & Light, zero left white radio circle, icon-ring highlight, flat-top seamless alignment)
## 3. Post-Semantic-Selection Refinement Bar (above bottom tool bar) + Monochrome Object Selection Mode with Closed-Shell 3D Interior Inclusion

const ART_DIR := "C:/Users/186/.gemini/antigravity/brain/54239847-869d-4cc7-8872-356b311aa9d2"
const SCRATCH_DIR := "C:/Users/186/.gemini/antigravity/brain/54239847-869d-4cc7-8872-356b311aa9d2/scratch"
const MIKU_SOG := "E:/高斯编辑器（重要）/04_测试素材/真实场景/初音未来.sog"

var _pass_cnt: int = 0
var _fail_cnt: int = 0

func _chk(cond: bool, msg: String) -> void:
	if cond:
		_pass_cnt += 1
		print("  [PASS] ", msg)
	else:
		_fail_cnt += 1
		push_error("  [FAIL] " + msg)
		print("  [FAIL] ", msg)

func _wait_frames(n: int = 4) -> void:
	for _i in range(n):
		await get_tree().process_frame
		await RenderingServer.frame_post_draw

func _snap(name: String, crop: Rect2i = Rect2i()) -> void:
	await _wait_frames(4)
	var img := get_viewport().get_texture().get_image()
	if img == null or img.is_empty():
		return
	var out_img := img
	if crop.size.x > 0 and crop.size.y > 0:
		var rx := clampi(crop.position.x, 0, img.get_width() - 1)
		var ry := clampi(crop.position.y, 0, img.get_height() - 1)
		var rw := clampi(crop.size.x, 1, img.get_width() - rx)
		var rh := clampi(crop.size.y, 1, img.get_height() - ry)
		out_img = img.get_region(Rect2i(rx, ry, rw, rh))
	var p := ART_DIR + "/" + name
	out_img.save_png(p)
	print("  [SNAP] ", p, " (", out_img.get_width(), "x", out_img.get_height(), ")")

func _write_binary_ply(path: String, pts: Array[Dictionary]) -> bool:
	# Standard 3DGS little-endian binary PLY (SH0 DC + opacity + log scales + quat)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	var hdr := "ply\nformat binary_little_endian 1.0\nelement vertex %d\n" % pts.size()
	for prop in ["x","y","z","f_dc_0","f_dc_1","f_dc_2","opacity","scale_0","scale_1","scale_2","rot_0","rot_1","rot_2","rot_3"]:
		hdr += "property float %s\n" % prop
	hdr += "end_header\n"
	f.store_buffer(hdr.to_utf8_buffer())
	const SH_C0 := 0.28209479177387814
	for d in pts:
		var p: Vector3 = d["pos"]
		var c: Color = d["col"]
		var op: float = float(d.get("op", 0.92))
		var sc: float = float(d.get("scale", 0.045))
		var logit_op := log(clampf(op, 0.002, 0.998) / (1.0 - clampf(op, 0.002, 0.998)))
		var ls := log(maxf(0.001, sc))
		f.store_float(p.x); f.store_float(p.y); f.store_float(p.z)
		f.store_float((c.r - 0.5) / SH_C0)
		f.store_float((c.g - 0.5) / SH_C0)
		f.store_float((c.b - 0.5) / SH_C0)
		f.store_float(logit_op)
		f.store_float(ls); f.store_float(ls); f.store_float(ls)
		f.store_float(1.0); f.store_float(0.0); f.store_float(0.0); f.store_float(0.0)
	f.close()
	return true

func _build_closed_shell_test_ply(path: String) -> Dictionary:
	# Synthetic 3DGS ground-truth scene:
	# - Red monochrome closed sphere shell (radius=1.0, shaded dark-to-bright red, with a deliberate 1-voxel scan pinhole at +Y pole!)
	# - 600 colorful interior Gaussians (blue/green/yellow, radius < 0.72) strictly INSIDE the red shell
	# - 300 green wall Gaussians right next to the red sphere (x in [1.06, 1.45])
	# - 300 disconnected red cube Gaussians separated by an air gap (x in [2.35, 2.95])
	var pts: Array[Dictionary] = []
	var shell_front_ids := PackedInt32Array()
	var shell_all_ids := PackedInt32Array()
	var interior_ids := PackedInt32Array()
	var green_wall_ids := PackedInt32Array()
	var ext_red_ids := PackedInt32Array()

	var rng := RandomNumberGenerator.new()
	rng.seed = 20261201

	# 1. Red monochrome closed shell (Fibonacci sphere, 2600 splats, realistic directional shading, small pole pinhole!)
	var n_shell := 2600
	var golden := PI * (3.0 - sqrt(5.0))
	for i in n_shell:
		var y := 1.0 - (float(i) / float(n_shell - 1)) * 2.0
		var r_xz := sqrt(maxf(0.0, 1.0 - y * y))
		var theta := golden * float(i)
		var pos := Vector3(cos(theta) * r_xz, y, sin(theta) * r_xz)
		# Deliberate small scan pinhole near top pole (tests 1-voxel morphological pinhole seal!)
		if pos.y > 0.985 and absf(pos.x) < 0.10 and absf(pos.z) < 0.10:
			continue
		var shade := clampf(0.55 + 0.42 * pos.dot(Vector3(0.4, 0.7, 0.55).normalized()), 0.28, 1.0)
		var col := Color(
			clampf(0.86 * shade + (0.08 if shade > 0.85 else 0.0), 0.18, 0.98),
			clampf(0.11 * shade + (0.05 if shade > 0.90 else 0.0), 0.03, 0.24),
			clampf(0.10 * shade + (0.04 if shade > 0.90 else 0.0), 0.02, 0.22),
			1.0
		)
		var idx := pts.size()
		pts.append({"pos": pos, "col": col, "op": 0.94, "scale": 0.055})
		shell_all_ids.append(idx)
		if pos.z > 0.05: # Front half only as partial SAM seed!
			shell_front_ids.append(idx)

	# 2. 600 non-red interior Gaussians (blue, emerald green, bright yellow) inside radius <= 0.70
	for _i in 600:
		var dir := Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0))
		if dir.length_squared() < 1e-4:
			dir = Vector3(0.1, 0.2, 0.3)
		var pos := dir.normalized() * pow(rng.randf(), 0.333) * 0.70
		var pick := _i % 3
		var col := Color(0.12, 0.32, 0.92) if pick == 0 else (Color(0.14, 0.82, 0.28) if pick == 1 else Color(0.95, 0.88, 0.16))
		var idx := pts.size()
		pts.append({"pos": pos, "col": col, "op": 0.92, "scale": 0.04})
		interior_ids.append(idx)

	# 3. Adjacent green wall touching +X side of sphere (x in [1.04, 1.45])
	for _i in 320:
		var pos := Vector3(rng.randf_range(1.04, 1.45), rng.randf_range(-0.8, 0.8), rng.randf_range(-0.8, 0.8))
		var col := Color(rng.randf_range(0.10, 0.20), rng.randf_range(0.68, 0.86), rng.randf_range(0.16, 0.28))
		var idx := pts.size()
		pts.append({"pos": pos, "col": col, "op": 0.92, "scale": 0.045})
		green_wall_ids.append(idx)

	# 4. Disconnected red distractor cube across air gap (x in [2.35, 2.95])
	for _i in 300:
		var pos := Vector3(rng.randf_range(2.35, 2.95), rng.randf_range(-0.35, 0.35), rng.randf_range(-0.35, 0.35))
		var col := Color(0.84, 0.11, 0.10)
		var idx := pts.size()
		pts.append({"pos": pos, "col": col, "op": 0.92, "scale": 0.045})
		ext_red_ids.append(idx)

	var ok := _write_binary_ply(path, pts)
	return {
		"ok": ok,
		"shell_front_ids": shell_front_ids,
		"shell_all_ids": shell_all_ids,
		"interior_ids": interior_ids,
		"green_wall_ids": green_wall_ids,
		"ext_red_ids": ext_red_ids,
	}

func _build_open_sheet_test_ply(path: String) -> Dictionary:
	# Negative control: Open flat red sheet at z=0 with blue points right behind it (z in [-0.5, -0.15]).
	# Must NOT trigger false closed-shell interior fill!
	var pts: Array[Dictionary] = []
	var sheet_ids := PackedInt32Array()
	var behind_ids := PackedInt32Array()
	for iy in 24:
		for ix in 24:
			var pos := Vector3((float(ix) / 23.0 - 0.5) * 1.6, (float(iy) / 23.0 - 0.5) * 1.6, 0.0)
			sheet_ids.append(pts.size())
			pts.append({"pos": pos, "col": Color(0.85, 0.12, 0.12), "op": 0.94, "scale": 0.04})
	for iy in 10:
		for ix in 10:
			var pos := Vector3((float(ix) / 9.0 - 0.5) * 0.9, (float(iy) / 9.0 - 0.5) * 0.9, -0.35)
			behind_ids.append(pts.size())
			pts.append({"pos": pos, "col": Color(0.12, 0.25, 0.92), "op": 0.94, "scale": 0.04})
	return {"ok": _write_binary_ply(path, pts), "sheet_ids": sheet_ids, "behind_ids": behind_ids}

func _measure_orbit_avg_ms(ed: SplatEditor3D, frames: int = 24) -> float:
	var orig_xf := ed._camera.global_transform
	var tgt := ed._cam_ctrl.target
	var offset := orig_xf.origin - tgt
	var total_us := 0
	for i in frames:
		var ang := float(i) * 0.045
		var rot := offset.rotated(Vector3.UP, ang)
		ed._camera.global_position = tgt + rot
		ed._camera.look_at(tgt, Vector3.UP)
		ed.rd_engine.invalidate_render_cache()
		var t0 := Time.get_ticks_usec()
		await get_tree().process_frame
		await RenderingServer.frame_post_draw
		total_us += (Time.get_ticks_usec() - t0)
	ed._camera.global_transform = orig_xf
	ed.rd_engine.invalidate_render_cache()
	await _wait_frames(3)
	return (float(total_us) / float(frames)) / 1000.0

func _ready() -> void:
	DisplayServer.window_set_size(Vector2i(1600, 920))
	var main_sc := load("res://scenes/main_app.tscn") as PackedScene
	var app := main_sc.instantiate()
	add_child(app)
	await _wait_frames(8)

	# Switch into 3D Editor tab & ensure Dark theme
	app._apply_global_theme(true)
	app._switch_tab(1)
	await _wait_frames(6)
	var ed: SplatEditor3D = app._editor_3d

	print("=== VERIFY 3 NEW FEATURES: SUPERSPLAT RINGS + DROPDOWN UI + SEMANTIC REFINE / MONOCHROME ===")

	# ------------------------------------------------------------------
	# PART 1: SuperSplat-Style Rings Mode + Real RTX 4080 Benchmark
	# ------------------------------------------------------------------
	var lr := ed.open_asset_path(MIKU_SOG)
	_chk(bool(lr.get("ok", false)), "Loaded 初音未来.sog (%d pts)" % ed.session.get_point_count())
	await _wait_frames(6)

	var bnds := ed.session.get_bounds()
	var ctr := Vector3(bnds["center"])
	var bsz := Vector3(bnds["max"]) - Vector3(bnds["min"])
	var rad := maxf(0.5, bsz.length() * 0.5)

	# Splat Mode vs Rings Mode uncapped RTX 4080 GPU orbit benchmark (VSync OFF for true GPU frame time!)
	ed.apply_frame_pacing(DisplayServer.VSYNC_DISABLED, 0)
	await _wait_frames(3)
	ed.rd_engine.set_display_mode(0)
	ed.get_display_dropdown().selected = 0
	await _wait_frames(4)
	var splat_ms := await _measure_orbit_avg_ms(ed, 30)
	var splat_img := get_viewport().get_texture().get_image()

	# Switch to new SuperSplat-style Rings Mode
	ed.rd_engine.set_display_mode(2)
	ed.get_display_dropdown().selected = 2
	ed.rd_engine.invalidate_render_cache()
	await _wait_frames(5)
	var rings_ms := await _measure_orbit_avg_ms(ed, 30)
	var rings_img := get_viewport().get_texture().get_image()
	ed.apply_frame_pacing(DisplayServer.VSYNC_ADAPTIVE, 0)

	print("  [GPU BENCH RTX 4080 on 1.32M Miku] Splat=%.2f ms (%.1f FPS) | Rings=%.2f ms (%.1f FPS) | delta=+%.2f ms" % [
		splat_ms, 1000.0 / maxf(0.1, splat_ms), rings_ms, 1000.0 / maxf(0.1, rings_ms), rings_ms - splat_ms
	])

	# Verify Rings Mode preserves solid Gaussian fill (compare pixel brightness/color similarity in center of Miku)
	var diff_sum := 0.0
	var non_bg_rings := 0
	var sample_n := 0
	for sy in range(220, 700, 8):
		for sx in range(520, 1080, 8):
			var c0 := splat_img.get_pixel(sx, sy)
			var c1 := rings_img.get_pixel(sx, sy)
			var l0 := c0.r * 0.299 + c0.g * 0.587 + c0.b * 0.114
			var l1 := c1.r * 0.299 + c1.g * 0.587 + c1.b * 0.114
			if l0 > 0.18:
				sample_n += 1
				if l1 > 0.15:
					non_bg_rings += 1
				diff_sum += absf(c0.r - c1.r) + absf(c0.g - c1.g) + absf(c0.b - c1.b)
	var fill_keep_ratio := float(non_bg_rings) / float(maxi(1, sample_n))
	var mean_diff := diff_sum / float(maxi(1, sample_n))
	print("  [RINGS FILL PARITY] solid_fill_retention=%.1f%%, mean_rgb_delta=%.4f (sample_n=%d)" % [fill_keep_ratio * 100.0, mean_diff, sample_n])
	_chk(fill_keep_ratio > 0.90, "Item1a: Rings mode preserves full solid Gaussian fill (retention=%.1f%% > 90%%)" % (fill_keep_ratio * 100.0))
	_chk(mean_diff > 0.002 and mean_diff < 0.45, "Item1b: Rings mode overlays subtle visible contour without washing out fill (delta=%.4f)" % mean_diff)

	await _snap("v3_01_rings_miku_full.png")

	# Close-up of Miku hair/head (matching superspl_frame_closeup.png!)
	var head_tgt := ctr + Vector3(0.0, bsz.y * 0.22, 0.0)
	ed._camera.global_position = head_tgt + Vector3(rad * 0.24, rad * 0.04, rad * 0.34)
	ed._camera.look_at(head_tgt, Vector3.UP)
	ed._cam_ctrl.target = head_tgt
	ed.rd_engine.invalidate_render_cache()
	await _snap("v3_02_rings_miku_closeup.png")

	# Close-up of Miku base underside (matching superspl_frame_base.png!)
	var base_tgt := ctr + Vector3(0.0, -bsz.y * 0.26, 0.0)
	ed._camera.global_position = base_tgt + Vector3(rad * 0.32, -rad * 0.22, rad * 0.44)
	ed._camera.look_at(base_tgt, Vector3.UP)
	ed._cam_ctrl.target = base_tgt
	ed.rd_engine.invalidate_render_cache()
	await _snap("v3_03_rings_miku_base.png")

	# Reset camera to full Miku front view
	ed._camera.global_position = ctr + Vector3(0.0, bsz.y * 0.08, rad * 2.15)
	ed._camera.look_at(ctr, Vector3.UP)
	ed._cam_ctrl.target = ctr
	ed.rd_engine.invalidate_render_cache()
	await _wait_frames(4)

	# ------------------------------------------------------------------
	# PART 2: Beautified Display Mode Switcher & Attached Dropdown UI
	# ------------------------------------------------------------------
	var dd := ed.get_display_dropdown()
	_chk(dd != null and dd is StudioDropdown, "Item2a: Display mode control upgraded to StudioDropdown")
	var trig_r := dd.get_global_rect()
	_chk(trig_r.size.x >= 120.0 and absf(trig_r.size.y - 34.0) <= 2.0,
		"Item2b: Mode pill has generous width & matches adjacent icon bar height (%.0fx%.0f)" % [trig_r.size.x, trig_r.size.y])

	dd.open_popup()
	await _wait_frames(4)
	_chk(dd.is_popup_open() and dd._popup_panel != null, "Item2c: Attached dropdown opens cleanly inside _popup_layer")
	var pop_r := dd._popup_panel.get_global_rect()
	_chk(absf(pop_r.position.x - trig_r.position.x) <= 1.5 and absf(pop_r.size.x - trig_r.size.x) <= 1.5,
		"Item2d: Dropdown aligns 100%% flush with trigger left & width (trig_x=%.1f pop_x=%.1f, trig_w=%.1f pop_w=%.1f)" % [trig_r.position.x, pop_r.position.x, trig_r.size.x, pop_r.size.x])
	_chk(absf(pop_r.position.y - (trig_r.position.y + trig_r.size.y - 1.0)) <= 2.0,
		"Item2e: Dropdown connects seamlessly flush below trigger (trig_bot=%.1f pop_top=%.1f)" % [trig_r.end.y, pop_r.position.y])

	# Crop tightly around the top-right cluster (hlp_bar + Mode dropdown + cam_bar) so we can inspect every pixel!
	var crop_dd := Rect2i(int(trig_r.position.x) - 110, 0, 340, 220)
	await _snap("v3_04_dropdown_open_dark_crop.png", crop_dd)
	await _snap("v3_04b_dropdown_open_dark_full.png")

	# Test Light theme dropdown visual too!
	dd.close_popup()
	app._apply_global_theme(false)
	await _wait_frames(3)
	dd.open_popup()
	await _wait_frames(4)
	await _snap("v3_05_dropdown_open_light_crop.png", crop_dd)
	dd.close_popup()
	app._apply_global_theme(true)
	ed.rd_engine.set_display_mode(0)
	dd.selected = 0
	await _wait_frames(4)

	# ------------------------------------------------------------------
	# PART 3A: Post-Semantic-Selection Refinement Bar UI on Real Miku
	# ------------------------------------------------------------------
	ed._select_tool("semantic")
	ed.get_context_bar().semantic_mode = 0
	ed.prefs.semantic_silent_3d = true
	ed.prefs.semantic_views_3d = 6
	var vp_sz := Vector2(ed._sub_vp.size)
	# Box around Miku's turquoise hair/head
	ed.last_semantic_box = Rect2(vp_sz.x * 0.36, vp_sz.y * 0.14, vp_sz.x * 0.28, vp_sz.y * 0.36)
	var sem_res := ed._run_sam21_segmentation(false, 0, 0)
	print("  [MIKU SEMANTIC] res=", sem_res)
	await _wait_frames(5)
	var cbar := ed.get_context_bar()
	_chk(bool(sem_res.get("ok", false)) and int(sem_res.get("hit_count", 0)) > 1000,
		"Item3a: Semantic segmentation on Miku succeeded (%d pts)" % int(sem_res.get("hit_count", 0)))
	_chk(cbar.semantic_refine_ready and cbar.get_child_count() >= 2,
		"Item3b: Semantic refinement bar popped up ABOVE existing bottom semantic toolbar (cards=%d)" % cbar.get_child_count())
	var card_top := cbar.get_child(0) as Control
	var card_bot := cbar.get_child(1) as Control
	_chk(card_top.get_global_rect().end.y <= card_bot.get_global_rect().position.y + 1.0,
		"Item3c: Refinement bar sits strictly ABOVE tool bar (top_end_y=%.1f <= bot_y=%.1f)" % [card_top.get_global_rect().end.y, card_bot.get_global_rect().position.y])
	await _snap("v3_06_semantic_refine_std.png")

	# Test Standard Tolerance Expand (+35%) & Contract (-35%)
	var base_sel_cnt := int(ed.session.get_counts().get("selected", 0))
	cbar.semantic_refine_tol = 0.35
	ed._on_semantic_refine_changed(false, 0.35, 0.24, 0.35, true, true, true)
	var exp_cnt := int(ed.session.get_counts().get("selected", 0))
	cbar.semantic_refine_tol = -0.35
	ed._on_semantic_refine_changed(false, -0.35, 0.24, 0.35, true, true, true)
	var con_cnt := int(ed.session.get_counts().get("selected", 0))
	print("  [STANDARD REFINE] base=%d | expand(+35%%)=%d | contract(-35%%)=%d" % [base_sel_cnt, exp_cnt, con_cnt])
	_chk(exp_cnt >= base_sel_cnt and con_cnt < base_sel_cnt,
		"Item3d: Standard refinement expands (+35%% -> %d) and contracts (-35%% -> %d) smoothly around base (%d)" % [exp_cnt, con_cnt, base_sel_cnt])

	# Switch to Monochrome Object Mode on Miku (should lock onto cyan/turquoise hair color!)
	cbar.semantic_refine_mono = true
	ed._sync_context_bar_and_rebuild()
	var miku_mono := ed._apply_semantic_refine_now()
	var miku_dom: Color = miku_mono.get("dominant_color", Color.BLACK)
	print("  [MIKU MONOCHROME] dom=%s surface=%d interior=%d total=%d ms=%.1f" % [
		"#" + miku_dom.to_html(false).to_upper(),
		int(miku_mono.get("surface_count", 0)),
		int(miku_mono.get("interior_count", 0)),
		int(ed.session.get_counts().get("selected", 0)),
		float(miku_mono.get("elapsed_ms", 0.0))
	])
	_chk(bool(miku_mono.get("ok", false)) and int(ed.session.get_counts().get("selected", 0)) > 1000,
		"Item3e: Monochrome Object mode ran cleanly on real 1.32M Miku (dom=#%s, %.1fms)" % [miku_dom.to_html(false).to_upper(), float(miku_mono.get("elapsed_ms", 0.0))])
	await _wait_frames(5)
	await _snap("v3_07_semantic_refine_mono.png")

	# Test Reset button restores exact base selection
	ed._on_semantic_refine_reset()
	var rst_cnt := int(ed.session.get_counts().get("selected", 0))
	_chk(rst_cnt == base_sel_cnt, "Item3f: Reset restores exact original semantic selection (%d == %d)" % [rst_cnt, base_sel_cnt])

	# ------------------------------------------------------------------
	# PART 3B: Synthetic Ground-Truth Closed-Shell Monochrome Verification!
	# ------------------------------------------------------------------
	DirAccess.make_dir_recursive_absolute(SCRATCH_DIR)
	var shell_ply := SCRATCH_DIR + "/verify_closed_shell.ply"
	var gt := _build_closed_shell_test_ply(shell_ply)
	_chk(bool(gt["ok"]), "Generated synthetic closed-shell ground-truth PLY")

	var syn_sess := SplatEditSession.new()
	var slr := syn_sess.load_asset(shell_ply, 0)
	_chk(bool(slr.get("ok", false)), "Loaded synthetic closed-shell PLY (%d pts)" % syn_sess.get_point_count())

	# Simulate imperfect partial semantic selection: ONLY front half of red sphere + 60 accidental green wall bleed points!
	var noisy_seed := PackedInt32Array()
	for id in gt["shell_front_ids"]:
		noisy_seed.append(id)
	var gw_ids: PackedInt32Array = gt["green_wall_ids"]
	for k in mini(60, gw_ids.size()):
		noisy_seed.append(gw_ids[k])

	# Run Monochrome Mode WITH Closed-Shell Interior Inclusion ON
	var r_closed := SplatAlgorithms.refine_semantic_selection(syn_sess, noisy_seed, true, 0.18, 0.24, 1.30, true, true, {})
	var dom_c: Color = r_closed.get("dominant_color", Color.BLACK)
	var sel_set := {}
	for id in r_closed.get("indices", PackedInt32Array()):
		sel_set[int(id)] = true

	var hit_shell := 0
	for id in gt["shell_all_ids"]:
		if sel_set.has(int(id)): hit_shell += 1
	var hit_interior := 0
	for id in gt["interior_ids"]:
		if sel_set.has(int(id)): hit_interior += 1
	var hit_green := 0
	for id in gt["green_wall_ids"]:
		if sel_set.has(int(id)): hit_green += 1
	var hit_ext_red := 0
	for id in gt["ext_red_ids"]:
		if sel_set.has(int(id)): hit_ext_red += 1

	var shell_recall := float(hit_shell) / float(gt["shell_all_ids"].size())
	var intr_recall := float(hit_interior) / float(gt["interior_ids"].size())
	print("  [CLOSED-SHELL GT] dom=#%s shell=%.1f%% (%d/%d) interior=%.1f%% (%d/%d) green_bleed=%d ext_red_leak=%d closed=%s %.2fms" % [
		dom_c.to_html(false).to_upper(),
		shell_recall * 100.0, hit_shell, gt["shell_all_ids"].size(),
		intr_recall * 100.0, hit_interior, gt["interior_ids"].size(),
		hit_green, hit_ext_red, str(r_closed.get("closed_shell_detected", false)),
		float(r_closed.get("elapsed_ms", 0.0))
	])
	_chk(dom_c.r > 0.55 and dom_c.g < 0.25 and dom_c.b < 0.25, "Item3g: Auto dominant color locks onto RED despite 60 green bleed pts (#%s)" % dom_c.to_html(false).to_upper())
	_chk(shell_recall >= 0.96, "Item3h: Neighborhood region growing recovers full shaded red shell including unseeded back (%.1f%% >= 96%%)" % (shell_recall * 100.0))
	_chk(bool(r_closed.get("closed_shell_detected", false)) and intr_recall >= 0.95,
		"Item3i: Closed-shell 3D interior fill selects >=95%% of non-red interior Gaussians even with scan pinhole (%.1f%%)" % (intr_recall * 100.0))
	_chk(hit_green == 0, "Item3j: Adjacent green wall & initial green bleed completely rejected (0/%d)" % gt["green_wall_ids"].size())
	_chk(hit_ext_red == 0, "Item3k: Disconnected external red cube across air gap NOT falsely grabbed (0/%d)" % gt["ext_red_ids"].size())

	# Compare with Closed-Shell Interior Inclusion OFF -> interior must drop to ~0!
	var r_nofill := SplatAlgorithms.refine_semantic_selection(syn_sess, noisy_seed, true, 0.18, 0.24, 1.30, false, true, {})
	var nofill_set := {}
	for id in r_nofill.get("indices", PackedInt32Array()):
		nofill_set[int(id)] = true
	var nofill_intr := 0
	for id in gt["interior_ids"]:
		if nofill_set.has(int(id)): nofill_intr += 1
	_chk(nofill_intr == 0, "Item3l: Disabling Fill Interior selects 0 non-red interior points (%d)" % nofill_intr)

	# Negative Control: Open flat red sheet with blue points behind it -> must NOT falsely detect closed shell!
	var open_ply := SCRATCH_DIR + "/verify_open_sheet.ply"
	var ogt := _build_open_sheet_test_ply(open_ply)
	var open_sess := SplatEditSession.new()
	open_sess.load_asset(open_ply, 0)
	var r_open := SplatAlgorithms.refine_semantic_selection(open_sess, ogt["sheet_ids"], true, 0.18, 0.24, 0.50, true, true, {})
	_chk(not bool(r_open.get("closed_shell_detected", true)) and int(r_open.get("interior_count", -1)) == 0,
		"Item3m: Open flat red sheet does NOT trigger false closed-shell fill (closed=%s, interior=%d)" % [str(r_open.get("closed_shell_detected")), int(r_open.get("interior_count", -1))])

	print("=== VERIFY 3 FEATURES SUMMARY: %d PASSED, %d FAILED ===" % [_pass_cnt, _fail_cnt])
	get_tree().quit(0 if _fail_cnt == 0 else 1)
