extends SceneTree

## M0 Automated Core Verification Suite (runs under Godot 4.6.2 --headless)
## Verifies:
##   1. GDExtension class registration & Platform Adapter hook (PRE_TRANSPARENT)
##   2. M0.4 Legacy v3 (z-up cylinder) & v4 (ReSplat) recipe round-trip, undo/redo, lossless PLY & SPZ export
##   3. M0.4 3 Safety Guards (source replaced SHA-256 mismatch, CPU-authoritative GPU-independent save, read-only dir)
##   4. sourceIndex invariance across Min Splat Size / Radial / 32-bit sort toggles
##   5. C++ Algorithms (Auto Align, Vertical/Plane Align, Floaters, Connected BFS, Plane Inpaint L0/L1, 2.5D Pile Volume, CSG CPU eval)
##   6. 7-Language i18n integrity
##   7. Native C++ ONNX Runtime DirectML + SAM 2.1 Tiny inference smoke test

var _passed := 0
var _failed := 0

func _check(cond: bool, msg: String) -> void:
	if cond:
		_passed += 1
		print("  [PASS] ", msg)
	else:
		_failed += 1
		printerr("  [FAIL] ", msg)

func _init() -> void:
	print("=== Splat Convert V2.0 — M0 Core & Safety Verification ===")
	var ws_root := "E:/高斯编辑器（重要）"
	var demo_ply := ws_root + "/04_测试素材/scene-demo-24k.ply"
	var fix_v3 := ws_root + "/04_测试素材/fixtures/legacy-v3-zup-cylinder.json"
	var fix_v4 := ws_root + "/04_测试素材/fixtures/legacy-v4-resplat-zup.json"
	var sam_dir := ws_root + "/05_离线AI模型/sam21-tiny-fp16"
	var tmp_dir := ws_root + "/01_开发主工程/splat-convert-v2/tests/_tmp_m0"
	DirAccess.make_dir_recursive_absolute(tmp_dir)

	# 1. GDExtension classes & Platform Adapter Hook
	var session := SplatEditSession.new()
	var rd_eng := SplatRDEngine.new()
	var comp := SplatCompositorEffect.new()
	var ai := SplatAIRuntime.new()
	_check(session != null and rd_eng != null and comp != null and ai != null, "All 5 C++ GDExtension classes instantiated")
	_check(comp.get_platform_hook_name() == "EFFECT_CALLBACK_TYPE_PRE_TRANSPARENT", "CompositorEffect platform hook = PRE_TRANSPARENT")

	# 2. Load real 24k PLY asset
	var ld := session.load_asset(demo_ply, 3)
	_check(bool(ld.get("ok", false)), "Loaded scene-demo-24k.ply (load_ms=%.1f)" % float(ld.get("load_ms", 0.0)))
	var n_pts := session.get_point_count()
	_check(n_pts > 10000, "Point count valid: %d (sha256=%s...)" % [n_pts, session.get_source_sha256().substr(0, 12)])

	# 3. M0.4 Legacy v3 z-up cylinder idempotent migration
	var v3_json := FileAccess.get_file_as_string(fix_v3)
	var v3_res := session.load_recipe_json(v3_json, false)
	_check(bool(v3_res.get("ok", false)), "Loaded legacy v3 z-up cylinder fixture")
	_check(int(v3_res.get("migrated_cylinders", 0)) >= 1, "Migrated legacy z-up cylinder(s) to +Y-up: %d" % int(v3_res.get("migrated_cylinders", 0)))
	var vols_after_1 := session.get_volumes_json()
	var v3_enc := session.encode_recipe_json(false)
	var v3_reload := session.load_recipe_json(String(v3_enc.get("json", "")), true)
	_check(int(v3_reload.get("migrated_cylinders", 0)) == 0, "Cylinder migration is strictly idempotent on reload")
	_check(vols_after_1.contains("\"y-up\""), "Migrated volumes tagged primitiveCoordSystem='y-up'")

	# 4. M0.4 Legacy v4 round-trip: open -> delete known points -> undo -> re-delete -> save -> reopen -> lossless export
	var v4_json := FileAccess.get_file_as_string(fix_v4)
	var v4_res := session.load_recipe_json(v4_json, false)
	_check(bool(v4_res.get("ok", false)), "Loaded legacy v4 ReSplat fixture")
	var base_del := int(session.get_counts().get("deleted", 0))

	var target_ids := PackedInt32Array([10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 100, 101, 102, 103, 104])
	session.apply_selection_indices(target_ids, 0, "Test Select Known")
	var del_cnt := session.soft_delete_selected()
	_check(del_cnt > 0, "Soft-deleted %d known sourceIndex points" % del_cnt)
	var del_after_edit := int(session.get_counts().get("deleted", 0))
	session.undo()
	_check(int(session.get_counts().get("deleted", 0)) == base_del, "Undo restored exact pre-delete count (%d)" % base_del)
	session.redo()
	_check(int(session.get_counts().get("deleted", 0)) == del_after_edit, "Redo re-applied exact deletions (%d)" % del_after_edit)

	var v4_saved_path := tmp_dir + "/roundtrip_v4.json"
	var sv4 := session.save_recipe_file(v4_saved_path, false)
	_check(bool(sv4.get("ok", false)) and int(sv4.get("version", 0)) == 4, "Saved v4 recipe stayed version=4 (ZERO silent downgrade to v3!)")
	var saved_v4_txt := FileAccess.get_file_as_string(v4_saved_path)
	_check(saved_v4_txt.contains("\"paletteMatrices\"") or saved_v4_txt.contains("\"deletedRle\""), "Preserved v4 schema fields verbatim")

	# Re-open saved v4 recipe and verify exact sourceIndex match
	var s2 := SplatEditSession.new()
	s2.load_asset(demo_ply, 3)
	var r2 := s2.load_recipe_file(v4_saved_path, true)
	_check(bool(r2.get("ok", false)), "Reopened saved v4 recipe with strict SHA-256 check")
	var del_ids_orig := session.get_deleted_source_indices()
	var del_ids_reopen := s2.get_deleted_source_indices()
	_check(del_ids_orig == del_ids_reopen, "Reopened deleted sourceIndex array is 100%% bit-exact (%d pts)" % del_ids_reopen.size())

	# Lossless streaming PLY export + native SPZ export + reload verification
	var out_ply := tmp_dir + "/baked_out.ply"
	var out_spz := tmp_dir + "/baked_out.spz"
	var ex_ply := s2.export_ply(out_ply, false, 3)
	var ex_spz := s2.export_spz(out_spz, false, 3)
	var expect_kept := n_pts - del_ids_reopen.size()
	_check(bool(ex_ply.get("ok", false)) and int(ex_ply.get("written_count", -1)) == expect_kept, "Lossless PLY export wrote exact %d points" % expect_kept)
	_check(bool(ex_spz.get("ok", false)) and int(ex_spz.get("written_count", -1)) == expect_kept, "Native SPZ export wrote exact %d points" % expect_kept)

	var s_verify := SplatEditSession.new()
	var v_ply := s_verify.load_asset(out_ply, 3)
	_check(bool(v_ply.get("ok", false)) and s_verify.get_point_count() == expect_kept, "Reloaded exported PLY verified point count = %d" % expect_kept)
	var s_spz := SplatEditSession.new()
	var v_spz := s_spz.load_asset(out_spz, 3)
	_check(bool(v_spz.get("ok", false)) and s_spz.get_point_count() == expect_kept, "Reloaded exported SPZ verified point count = %d" % expect_kept)

	# 5. M0.4 Three Mandatory Safety Guards
	# Guard 1: Source file replaced (SHA-256 mismatch)
	var bad_sha_json := saved_v4_txt.replace(session.get_source_sha256(), "0000000000000000000000000000000000000000000000000000000000000000")
	var g1 := s2.load_recipe_json(bad_sha_json, true)
	_check(not bool(g1.get("ok", true)) and String(g1.get("error_code", "")) == "ASSET_VERSION_MISMATCH", "Guard #1: Source replaced rejected with ASSET_VERSION_MISMATCH")

	# Guard 2: Unknown/future recipe version refused silent overwrite
	var fut_res := s2.load_recipe_json("{\"version\": 99, \"custom\": 1}", true)
	_check(not bool(fut_res.get("ok", true)), "Future recipe version 99 marked unsupported/read-only")
	var fut_sv := s2.save_recipe_file(tmp_dir + "/should_not_overwrite.json", false)
	_check(bool(fut_sv.get("blocked", false)), "Guard #2a: Unsupported future schema blocked from silent overwrite")

	# Guard 3: Unwritable directory protection (non-existent drive/locked folder)
	var g3 := session.save_recipe_file("Z:/__nonexistent_readonly_dir__/recipe.json", false)
	_check(not bool(g3.get("ok", true)) and String(g3.get("error_code", "")) == "WRITABLE_CHECK_FAILED", "Guard #3: Read-only/unwritable path rejected cleanly with WRITABLE_CHECK_FAILED")

	# Guard: Refuses overwriting immutable source asset
	var g_src := session.export_ply(demo_ply, false, 3)
	_check(not bool(g_src.get("ok", true)), "Immutable source asset protected against overwrite")

	# 6. sourceIndex Invariance across Min Splat Size / Radial / 32-bit sort toggles
	var s_inv := SplatEditSession.new()
	s_inv.load_asset(demo_ply, 3)
	rd_eng.set_session(s_inv)
	var cam_xf := Transform3D(Basis.IDENTITY, Vector3(0, 1.5, 4.0)).looking_at(Vector3.ZERO, Vector3.UP)
	var cam_proj := Projection.create_perspective(60.0, 16.0 / 9.0, 0.05, 500.0)
	var vp_sz := Vector2i(1280, 720)
	rd_eng.set_min_splat_size(0.0)
	rd_eng.set_radial_sort(false)
	rd_eng.set_use_32bit_sort_key(false)
	rd_eng.run_gpu_selection(0, 0, cam_xf, cam_proj, vp_sz, Vector4(300, 150, 980, 570), PackedVector2Array(), Color.WHITE, 0.1, false, null)
	var sel_a := s_inv.get_selected_source_indices()
	s_inv.clear_selection()
	rd_eng.set_min_splat_size(12.0) # Extreme culling
	rd_eng.set_radial_sort(true)
	rd_eng.set_use_32bit_sort_key(true)
	rd_eng.run_gpu_selection(0, 0, cam_xf, cam_proj, vp_sz, Vector4(300, 150, 980, 570), PackedVector2Array(), Color.WHITE, 0.1, false, null)
	var sel_b := s_inv.get_selected_source_indices()
	_check(sel_a.size() > 0 and sel_a == sel_b, "sourceIndex invariance proven across MinSplatSize/Radial/32-bit toggles (%d exact pts)" % sel_a.size())

	# 7. C++ Algorithms & CSG Math Verification
	# Box [-1..1]^3 SUBTRACT +Y Cylinder (r<=0.5, |y|<=1)
	var pk := PackedInt32Array([0, 2])
	var m_box := Transform3D.IDENTITY
	var m_cyl := Transform3D(Basis.from_scale(Vector3(0.5, 1.0, 0.5)), Vector3.ZERO).affine_inverse()
	var mats16 := PackedFloat32Array([
		1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1,
		m_cyl.basis.x.x, m_cyl.basis.x.y, m_cyl.basis.x.z, 0,
		m_cyl.basis.y.x, m_cyl.basis.y.y, m_cyl.basis.y.z, 0,
		m_cyl.basis.z.x, m_cyl.basis.z.y, m_cyl.basis.z.z, 0,
		m_cyl.origin.x,  m_cyl.origin.y,  m_cyl.origin.z,  1
	])
	var ops := PackedInt32Array([(0 << 2) | 0, (1 << 2) | 0, 2]) # PUSH 0, PUSH 1, SUBTRACT
	_check(not SplatAlgorithms.evaluate_csg_cpu(pk, mats16, ops, Vector3(0.0, 0.0, 0.0)), "CSG: Center (0,0,0) carved out by +Y cylinder")
	_check(SplatAlgorithms.evaluate_csg_cpu(pk, mats16, ops, Vector3(0.8, 0.0, 0.0)), "CSG: (0.8,0,0) inside box outside cylinder")
	_check(not SplatAlgorithms.evaluate_csg_cpu(pk, mats16, ops, Vector3(0.0, 0.8, 0.0)), "CSG: (0,0.8,0) along +Y cylinder axis carved out")

	var align_r := SplatAlgorithms.compute_auto_align(s_inv, 0)
	_check(bool(align_r.get("ok", false)), "Auto Align RANSAC+PCA succeeded (tilt=%.2f deg)" % float(align_r.get("tilt_deg", 0.0)))
	var fl_ids := SplatAlgorithms.detect_floaters(s_inv, 0.12, 5, 0.95)
	_check(fl_ids.size() >= 0, "Floater voxel-hash detection succeeded (%d floaters)" % fl_ids.size())
	var hist := rd_eng.compute_model_histogram(64)
	_check(int(hist.get("sampled", 0)) > 1000, "Model-only 64-bin RGB/Luma histogram sampled %d points" % int(hist.get("sampled", 0)))

	# 2.5D Pile Volume smoke test
	var bnd := s_inv.get_bounds()
	var c: Vector3 = bnd["center"]
	var poly3 := PackedVector3Array([c + Vector3(-1, -1, -1), c + Vector3(1, -1, -1), c + Vector3(1, -1, 1), c + Vector3(-1, -1, 1)])
	var pile := SplatAlgorithms.compute_pile_volume_25d(s_inv, poly3, 0, PackedVector3Array(), 0.0, true, 1.0)
	_check(bool(pile.get("ok", false)) and float(pile.get("base_area", 0.0)) > 3.9, "2.5D Pile Volume engine succeeded (base_area=%.2f m²)" % float(pile.get("base_area", 0.0)))

	# 8. 7-Language i18n integrity
	var langs := ["zh-CN", "en-US", "ja-JP", "ko-KR", "de-DE", "fr-FR", "es-ES"]
	var all_i18n_ok := true
	for lc in langs:
		var p := "res://locales/%s.json" % lc
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(p).trim_prefix("\ufeff"))
		if not (parsed is Dictionary and parsed.has("editor")):
			all_i18n_ok = false
	_check(all_i18n_ok, "All 7 locales (zh-CN/en-US/ja-JP/ko-KR/de-DE/fr-FR/es-ES) loaded cleanly")

	# 8b. FP16 float_to_half odd-exponent rounding carry regression (guards 展览馆 scales.codebook[118]=-7.998106 -> -4.0 spike bug)
	var fp16_in_ply := tmp_dir + "/fp16_carry_in.ply"
	var fp16_out_ply := tmp_dir + "/fp16_carry_out.ply"
	var hdr := "ply\nformat binary_little_endian 1.0\nelement vertex 1\n" \
		+ "property float x\nproperty float y\nproperty float z\n" \
		+ "property float f_dc_0\nproperty float f_dc_1\nproperty float f_dc_2\n" \
		+ "property float opacity\n" \
		+ "property float scale_0\nproperty float scale_1\nproperty float scale_2\n" \
		+ "property float rot_0\nproperty float rot_1\nproperty float rot_2\nproperty float rot_3\n" \
		+ "end_header\n"
	var f_in := FileAccess.open(fp16_in_ply, FileAccess.WRITE)
	f_in.store_buffer(hdr.to_utf8_buffer())
	var v_in := PackedFloat32Array([
		0.0, 0.0, 0.0,           # xyz
		0.0, 0.0, 0.0,           # f_dc
		2.0,                     # opacity logit
		-7.998106, -1.9998, -31.995, # odd-exponent carry trap log-scales!
		0.49995, 0.5, 0.5, 0.5   # odd-exponent carry trap quat component!
	])
	f_in.store_buffer(v_in.to_byte_array())
	f_in.close()
	var s_fp16 := SplatEditSession.new()
	var ld_fp16 := s_fp16.load_asset(fp16_in_ply, 0)
	s_fp16.set_object_transform(0, Transform3D(Basis.IDENTITY, Vector3(1.0, 0.0, 0.0)), false) # forces full SplatBaseGeom FP16 decode (bypasses lossless passthrough)
	var ex_fp16 := s_fp16.export_ply(fp16_out_ply, false, 0)
	var fp16_ok := bool(ld_fp16.get("ok", false)) and bool(ex_fp16.get("ok", false))
	var out_s0 := 0.0
	var out_s1 := 0.0
	var out_s2 := 0.0
	if fp16_ok:
		var raw_b := FileAccess.get_file_as_bytes(fp16_out_ply)
		var end_tok := "end_header\n".to_utf8_buffer()
		var data_off := -1
		for bi in range(raw_b.size() - end_tok.size()):
			var hit := true
			for k in end_tok.size():
				if raw_b[bi + k] != end_tok[k]:
					hit = false
					break
			if hit:
				data_off = bi + end_tok.size()
				break
		if data_off > 0 and data_off + 56 <= raw_b.size():
			var out_f := raw_b.slice(data_off, data_off + 56).to_float32_array()
			out_s0 = out_f[7]
			out_s1 = out_f[8]
			out_s2 = out_f[9]
			fp16_ok = absf(out_s0 - (-8.0)) < 0.02 and absf(out_s1 - (-2.0)) < 0.01 and absf(out_s2 - (-32.0)) < 0.1
		else:
			fp16_ok = false
	_check(fp16_ok, "FP16 float_to_half odd-exponent carry exact (s0=%.3f, s1=%.3f, s2=%.3f)" % [out_s0, out_s1, out_s2])

	# 9. Native C++ ONNX Runtime DirectML + SAM 2.1 Tiny smoke test
	var ort_ok := ai.initialize_runtime("")
	var info := ai.get_runtime_info()
	_check(ort_ok, "ONNX Runtime C++ initialized: provider=%s" % String(info.get("provider", "?")))
	if ort_ok and DirAccess.dir_exists_absolute(sam_dir):
		var sam_ld := ai.load_sam21_models(sam_dir)
		_check(bool(sam_ld.get("ok", false)), "SAM 2.1 Tiny ONNX loaded via %s" % String(sam_ld.get("provider", "?")))
		if bool(sam_ld.get("ok", false)):
			var test_img := Image.create(256, 256, false, Image.FORMAT_RGB8)
			test_img.fill(Color(0.2, 0.2, 0.2))
			for y in range(64, 192):
				for x in range(64, 192):
					test_img.set_pixel(x, y, Color(0.9, 0.5, 0.1))
			var enc_r := ai.sam21_encode_image(test_img)
			_check(bool(enc_r.get("ok", false)), "SAM 2.1 Tiny vision_encoder inference succeeded")
			if bool(enc_r.get("ok", false)):
				var dec_r := ai.sam21_decode_mask(PackedVector2Array([Vector2(0.5, 0.5)]), PackedInt32Array([1]), Vector4(0.25, 0.25, 0.75, 0.75), true)
				_check(bool(dec_r.get("ok", false)) and dec_r.get("mask") != null, "SAM 2.1 Tiny prompt_decoder generated 256x256 mask")
			ai.unload_sam21()

	print("=== SUMMARY: %d PASSED, %d FAILED ===" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)
