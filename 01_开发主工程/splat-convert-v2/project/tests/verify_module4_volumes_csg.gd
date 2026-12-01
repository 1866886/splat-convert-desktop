extends Control

const MIKU_SOG := "E:/高斯编辑器（重要）/04_测试素材/真实场景/初音未来.sog"
const SHOT_DIR := "C:/Users/186/.gemini/antigravity/brain/54239847-869d-4cc7-8872-356b311aa9d2/"

var _app: Control
var _ed: SplatEditor3D
var _pass := 0
var _fail := 0

func _check(cond: bool, msg: String) -> void:
	if cond:
		_pass += 1
		print("[PASS] ", msg)
	else:
		_fail += 1
		printerr("[FAIL] ", msg)

func _wait_frames(n: int = 4) -> void:
	for i in n:
		await get_tree().process_frame

func _save_shot(name: String) -> void:
	await _wait_frames(5)
	var img := get_viewport().get_texture().get_image()
	if img != null and not img.is_empty():
		img.save_png(SHOT_DIR + name)
		print("[SHOT] ", SHOT_DIR + name)

func _ready() -> void:
	var main_sc := load("res://scenes/main_app.tscn") as PackedScene
	_app = main_sc.instantiate()
	add_child(_app)
	call_deferred("_run_all")

func _run_all() -> void:
	await _wait_frames(6)
	_ed = _app._editor_3d
	_check(_ed != null, "Editor3D initialized")
	if _ed == null:
		get_tree().quit(1)
		return

	_ed.open_asset_path(MIKU_SOG)
	await _wait_frames(8)
	var b := _ed.session.get_bounds()
	var center: Vector3 = b["center"]
	var span: float = float(b["span"])
	_check(int(_ed.session.get_counts().get("total", 0)) > 1000000, "Loaded 1.32M Miku asset")

	var vm: VolumeCsgManager = _ed._vol_mgr
	var rd: SplatRDEngine = _ed.rd_engine
	var cam: Camera3D = _ed._camera

	# 1. Create Box, Ellipsoid, Cylinder
	var v_box := vm.add_volume("box", center, span * 0.85, "union", "MainBox")
	var v_ell := vm.add_volume("ellipsoid", center + Vector3(span * 0.12, 0.0, 0.0), span * 0.55, "subtract", "CutEllipsoid")
	var v_cyl := vm.add_volume("cylinder", center + Vector3(-span * 0.14, 0.0, 0.0), span * 0.45, "union", "AddCylinder")
	_check(vm.items.size() == 3, "Created 3 volumes (Box, Ellipsoid, Cylinder)")
	_check(vm.top_level_order.size() == 3, "top_level_order tracks 3 loose volumes")

	# 2. Group Box & Ellipsoid -> Subtract boolean group
	var grp1 := vm.create_group_from_ids([int(v_box["id"]), int(v_ell["id"])], "CutGroup")
	_check(not grp1.is_empty(), "Created VolumeGroup CutGroup")
	_check(vm.groups.size() == 1 and (grp1["child_ids"] as Array).size() == 2, "Group holds 2 children")
	vm.set_node_bool_op(int(v_ell["id"]), "subtract")

	# 3. Nested Group: group CutGroup + AddCylinder
	var grp2 := vm.create_group_from_ids([int(grp1["id"]), int(v_cyl["id"])], "OuterNestedGroup")
	_check(not grp2.is_empty(), "Created nested OuterNestedGroup")
	_check(vm.groups.size() == 2, "2 nested groups exist")
	_check(int(vm.get_group(int(grp1["id"]))["parent_group_id"]) == int(grp2["id"]), "CutGroup parent is OuterNestedGroup")
	_check(bool(vm.get_group(int(grp1["id"]))["collapsed"]), "Nested sub-group defaults collapsed (V1.9 #6)")

	# 4. Hierarchical World Transform propagation: translate OuterNestedGroup and verify child world pos moves
	var box_pos_before := vm.get_node_world_transform(int(v_box["id"])).origin
	var g2_xf := vm.get_node_world_transform(int(grp2["id"]))
	g2_xf.origin += Vector3(0.05, 0.02, 0.0)
	vm.set_node_world_transform(int(grp2["id"]), g2_xf, true, "Move Outer Group")
	var box_pos_after := vm.get_node_world_transform(int(v_box["id"])).origin
	_check(box_pos_after.distance_to(box_pos_before + Vector3(0.05, 0.02, 0.0)) < 1e-4, "Group transform propagates to nested leaf world transform")

	# 5. Undo/Redo of volume transform via SplatEditSession
	var hist_before := _ed.session.get_history_cursor()
	_ed._on_shortcut_action("undo", null)
	await _wait_frames(3)
	var box_pos_undone := vm.get_node_world_transform(int(v_box["id"])).origin
	_check(box_pos_undone.distance_to(box_pos_before) < 1e-3, "Ctrl+Z Undo restores nested group transform cleanly")
	_ed._on_shortcut_action("redo", null)
	await _wait_frames(3)
	_check(_ed.session.get_history_cursor() == hist_before, "Ctrl+Y Redo restores cursor")

	# 6. Expand nested groups so Scene Manager UI shows tree + flow arrows, capture screenshot #1
	vm.toggle_group_collapsed(int(grp2["id"])) # ensure expanded
	if bool(vm.get_group(int(grp2["id"]))["collapsed"]):
		vm.toggle_group_collapsed(int(grp2["id"]))
	if bool(vm.get_group(int(grp1["id"]))["collapsed"]):
		vm.toggle_group_collapsed(int(grp1["id"]))
	vm.select_node(int(v_box["id"]), false)
	await _wait_frames(6)
	await _save_shot("m4_csg_nested_group.png")

	# 7. GPU CSG Selection (Bar #2 Replace) on nested group vs standalone box:
	#    Verify Box-Ellipsoid selects strictly FEWER points than Box alone!
	vm.select_node(int(v_box["id"]), false)
	_ed._context_bar.csg_select_requested.emit(0)
	await _wait_frames(3)
	var cnt_box_only := int(_ed.session.get_counts().get("selected", 0))

	vm.select_node(int(grp1["id"]), false)
	_ed._context_bar.csg_select_requested.emit(0)
	await _wait_frames(3)
	var cnt_box_sub_ell := int(_ed.session.get_counts().get("selected", 0))

	vm.select_node(int(grp2["id"]), false)
	_ed._context_bar.csg_select_requested.emit(0)
	await _wait_frames(3)
	var cnt_nested_union := int(_ed.session.get_counts().get("selected", 0))

	_check(cnt_box_only > 1000, "Box-only CSG select hits >1000 splats (%d)" % cnt_box_only)
	_check(cnt_box_sub_ell > 0 and cnt_box_sub_ell < cnt_box_only, "Box - Ellipsoid selects strictly fewer splats (%d < %d)" % [cnt_box_sub_ell, cnt_box_only])
	_check(cnt_nested_union >= cnt_box_sub_ell, "Nested (Box - Ellipsoid) U Cylinder >= Box - Ellipsoid (%d >= %d)" % [cnt_nested_union, cnt_box_sub_ell])
	await _wait_frames(4)
	await _save_shot("m4_csg_selection_bar2.png")

	# 8. CPU vs GPU parity sanity on compiled program
	var prog := vm.compile_single_or_group_program(int(grp1["id"]), cam.global_position)
	_check(bool(prog.get("enabled", false)) and (prog["prim_kinds"] as PackedInt32Array).size() == 2, "Compiled CutGroup RPN program has 2 prims")
	var ell_center := vm.get_node_world_transform(int(v_ell["id"])).origin
	_check(not VolumeCsgManager.evaluate_program_cpu(prog, ell_center), "CPU RPN evaluator excludes subtracted ellipsoid center")

	# 9. Occlusion Plane (kind 3 / 4): add plane at center, verify Gizmo auto-attaches, Bar #2 shows plane mode,
	#    and 2D Box Select across whole viewport is constrained to camera-side half-space!
	vm.toggle_node_enabled(int(grp2["id"])) # disable 3D group so ONLY plane constrains scope
	var v_plane := vm.add_volume("plane", center, span * 0.75, "union", "ClipPlane")
	await _wait_frames(6)
	_check(_ed._gizmo.visible, "Selecting Occlusion Plane auto-attaches & shows 3D Gizmo")
	_check(_ed._context_bar.active_volume_kind == "plane", "Context Bar #2 switches to Occlusion Plane status")
	await _save_shot("m4_occlusion_plane_gizmo.png")

	var active_p := vm.compile_active_program(cam.global_position, true)
	var pk_arr: PackedInt32Array = active_p["prim_kinds"]
	_check(pk_arr.size() == 1 and (pk_arr[0] == 3 or pk_arr[0] == 4), "Active scope compiles Occlusion Plane as kind 3/4 (got %s)" % str(pk_arr))

	# Full-screen 2D box select with plane active -> must select strictly fewer than total splats (only camera half-space!)
	_ed.session.clear_selection()
	var vp_sz := _ed._sub_vp.size
	rd.run_gpu_selection(0, 0, cam.global_transform, cam.get_camera_projection(), vp_sz, Vector4(0, 0, vp_sz.x, vp_sz.y), PackedVector2Array(), Color.WHITE, 0.0, false, null)
	var cnt_plane_scoped := int(_ed.session.get_counts().get("selected", 0))
	var total_pts := int(_ed.session.get_counts().get("total", 0))
	_check(cnt_plane_scoped > 1000 and cnt_plane_scoped < total_pts * 0.92, "Occlusion Plane constrains 2D selection to camera-side half-space (%d / %d)" % [cnt_plane_scoped, total_pts])

	# 10. Recipe JSON round-trip (nested groups + plane + legacy V1.9 string IDs)
	var snap_json := vm.export_json()
	vm.clear_all()
	_check(vm.items.is_empty() and vm.groups.is_empty(), "clear_all empties items and groups")
	vm.import_json(snap_json)
	_check(vm.items.size() == 4 and vm.groups.size() == 2, "Recipe JSON round-trip restores 4 items & 2 nested groups")

	var legacy_v19_json := '{"primitiveCoordSystem":"y-up","topLevelOrder":["vgrp_1"],"groups":[{"id":"vgrp_1","name":"LegacyGroup","parentGroupId":null,"boolOp":"union","enabled":true,"visible":true,"collapsed":false,"position":[0,0,0],"rotation":[0,0,0],"scale":[1,1,1],"childIds":["vol_1","vol_2"]}],"items":[{"id":"vol_1","kind":"box","name":"LegacyBox","groupId":"vgrp_1","boolOp":"union","enabled":true,"visible":true,"position":[0,0,0],"rotation":[0,0,0],"scale":[1,1,1]},{"id":"vol_2","kind":"ellipsoid","name":"LegacyEll","groupId":"vgrp_1","boolOp":"subtract","enabled":true,"visible":true,"position":[0.2,0,0],"rotation":[0,0,0],"scale":[0.5,0.5,0.5]}]}'
	vm.import_json(legacy_v19_json)
	_check(vm.items.size() == 2 and vm.groups.size() == 1 and (vm.groups[0]["child_ids"] as Array).size() == 2, "Legacy V1.9 string-ID recipe (vol_1/vgrp_1) imports cleanly")

	# 11. Merge & Ungroup operations
	var m_grp := vm.merge_nodes_into_union_group([int(vm.groups[0]["id"])], "FlatUnion")
	_check(not m_grp.is_empty() and vm.groups.size() == 1, "merge_nodes_into_union_group flattens into 1 union group")
	_check(vm.ungroup(int(m_grp["id"])) and vm.groups.is_empty() and vm.items.size() == 2, "ungroup restores 2 loose items")

	print("========================================")
	print("MODULE 4 VOLUMES & CSG VERIFY: %d PASSED, %d FAILED" % [_pass, _fail])
	print("========================================")
	get_tree().quit(0 if _fail == 0 else 1)
