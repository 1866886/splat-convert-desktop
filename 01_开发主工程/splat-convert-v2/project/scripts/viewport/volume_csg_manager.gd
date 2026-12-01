class_name VolumeCsgManager
extends Node3D

## V2.0 Analytical RPN CSG Bounding Volume, Nested Group & Occlusion Plane Manager
## 1:1 parity with V1.9 volumes.js + csg.js + viewport.js:
## - Box (0), Ellipsoid (1), +Y-up Cylinder (2), Infinite Camera-Side Occlusion Plane (3/4)
## - Arbitrary recursive nested VolumeGroups with top-to-bottom ∪ / − / ∩ RPN compilation
## - Hierarchical world transforms (transforming a group moves/rotates/scales all nested descendants)
## - Exact per-item wireframes (enabled/unenabled/subtract/intersect/plane) + translucent plane fill
## - Exact analytical GPU ray-cast CSG shell (csg_volume_preview.gdshader)
## - Zero-shear 6-face camera-facing handles (±X/±Y/±Z) with dark hairline border, hover face highlight,
##   exact occlusion dimming, Shift symmetric stretch, and single-step Undo commit signal
## - Full recipe JSON export/import (supports both V2 int IDs and legacy V1.9 "vol_N"/"vgrp_N" IDs)

signal volumes_changed(record_undo: bool, label: String)
signal selection_changed(active_id: int)

const CSG_SHADER := preload("res://shaders/csg_volume_preview.gdshader")
const MAX_PRIMS := 24
const MAX_OPS := 48

# VolumeItem: {id, is_group:false, kind, name, group_id, bool_op, enabled, visible,
#              position, rotation_deg, scale, initial_position, initial_rotation_deg, initial_scale, primitiveCoordSystem}
# VolumeGroup: {id, is_group:true, name, parent_group_id, bool_op, enabled, visible, collapsed,
#               position, rotation_deg, scale, initial_position, initial_rotation_deg, initial_scale, child_ids:Array[int]}
var items: Array[Dictionary] = []
var groups: Array[Dictionary] = []
var top_level_order: Array[int] = []
var selected_id: int = -1
var selected_ids: Array[int] = []
var _next_id: int = 1
var _helpers_visible: bool = true

var _preview_mesh: MeshInstance3D
var _preview_mat: ShaderMaterial
var _wire_imm: ImmediateMesh
var _wire_inst: MeshInstance3D
var _wire_mat: StandardMaterial3D
var _plane_fill_imm: ImmediateMesh
var _plane_fill_inst: MeshInstance3D
var _plane_fill_mat: StandardMaterial3D
var _handles_imm: ImmediateMesh
var _handles_inst: MeshInstance3D
var _handles_mat: StandardMaterial3D

var _last_active_program: Dictionary = {}
var _last_3d_program: Dictionary = {}
var _hovered_handle_idx: int = -1
var _drag_handle_idx: int = -1 # 0..5 -> +X,-X,+Y,-Y,+Z,-Z
var _drag_start_world_xf: Transform3D
var _drag_start_pos: Vector3
var _drag_start_scale: Vector3
var _drag_start_mouse: Vector2
var _drag_axis_world: Vector3
var _drag_axis_screen: Vector2
var _drag_changed: bool = false

func _ready() -> void:
	_preview_mesh = MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	_preview_mesh.mesh = box
	_preview_mat = ShaderMaterial.new()
	_preview_mat.shader = CSG_SHADER
	_preview_mesh.material_override = _preview_mat
	_preview_mesh.visible = false
	_preview_mesh.extra_cull_margin = 16384.0
	add_child(_preview_mesh)

	_plane_fill_imm = ImmediateMesh.new()
	_plane_fill_inst = MeshInstance3D.new()
	_plane_fill_inst.mesh = _plane_fill_imm
	_plane_fill_mat = StandardMaterial3D.new()
	_plane_fill_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_plane_fill_mat.vertex_color_use_as_albedo = true
	_plane_fill_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_plane_fill_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_plane_fill_mat.no_depth_test = true
	_plane_fill_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_plane_fill_mat.render_priority = 80
	_plane_fill_inst.material_override = _plane_fill_mat
	add_child(_plane_fill_inst)

	_wire_imm = ImmediateMesh.new()
	_wire_inst = MeshInstance3D.new()
	_wire_inst.mesh = _wire_imm
	_wire_mat = StandardMaterial3D.new()
	_wire_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_wire_mat.vertex_color_use_as_albedo = true
	_wire_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_wire_mat.no_depth_test = true
	_wire_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_wire_mat.render_priority = 82
	_wire_inst.material_override = _wire_mat
	add_child(_wire_inst)

	_handles_imm = ImmediateMesh.new()
	_handles_inst = MeshInstance3D.new()
	_handles_inst.mesh = _handles_imm
	_handles_mat = StandardMaterial3D.new()
	_handles_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_handles_mat.vertex_color_use_as_albedo = true
	_handles_mat.no_depth_test = true
	_handles_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_handles_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_handles_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_handles_mat.render_priority = 86
	_handles_inst.material_override = _handles_mat
	add_child(_handles_inst)

# ---------------------------------------------------------------------------
# Node Lookup & Hierarchy Queries
# ---------------------------------------------------------------------------

func get_item(id: int) -> Dictionary:
	for it in items:
		if int(it["id"]) == id:
			return it
	return {}

func get_group(id: int) -> Dictionary:
	for g in groups:
		if int(g["id"]) == id:
			return g
	return {}

func get_node_by_id(id: int) -> Dictionary:
	var it := get_item(id)
	if not it.is_empty():
		return it
	return get_group(id)

func is_group_id(id: int) -> bool:
	return not get_group(id).is_empty()

func get_parent_group_id(node: Dictionary) -> int:
	if node.is_empty():
		return -1
	return int(node.get("parent_group_id", -1)) if bool(node.get("is_group", false)) else int(node.get("group_id", -1))

func get_top_level_group(id: int) -> Dictionary:
	var cur := get_node_by_id(id)
	if cur.is_empty():
		return {}
	var top_grp: Dictionary = cur if bool(cur.get("is_group", false)) else {}
	var guard := 0
	while not cur.is_empty() and guard < 16:
		guard += 1
		var pid := get_parent_group_id(cur)
		if pid < 0:
			break
		var p := get_group(pid)
		if p.is_empty():
			break
		top_grp = p
		cur = p
	return top_grp

func is_effectively_enabled(id: int) -> bool:
	var top_grp := get_top_level_group(id)
	if not top_grp.is_empty():
		return bool(top_grp.get("enabled", true))
	var node := get_node_by_id(id)
	return not node.is_empty() and bool(node.get("enabled", true))

func is_effectively_visible(id: int) -> bool:
	var cur := get_node_by_id(id)
	var guard := 0
	while not cur.is_empty() and guard < 16:
		guard += 1
		if not bool(cur.get("visible", true)):
			return false
		var pid := get_parent_group_id(cur)
		if pid < 0:
			break
		cur = get_group(pid)
	return true

func collect_descendant_ids(group_id: int, out: Array[int] = []) -> Array[int]:
	var grp := get_group(group_id)
	if grp.is_empty():
		return out
	var cids: Array = grp.get("child_ids", [])
	for raw_cid in cids:
		var cid := int(raw_cid)
		if not out.has(cid):
			out.append(cid)
		if is_group_id(cid):
			collect_descendant_ids(cid, out)
	return out

func collect_leaf_items(group_id: int, out: Array[Dictionary] = []) -> Array[Dictionary]:
	var grp := get_group(group_id)
	if grp.is_empty():
		return out
	for raw_cid in grp.get("child_ids", []):
		var cid := int(raw_cid)
		if is_group_id(cid):
			collect_leaf_items(cid, out)
		else:
			var it := get_item(cid)
			if not it.is_empty():
				out.append(it)
	return out

func is_descendant(ancestor_group_id: int, candidate_id: int) -> bool:
	if ancestor_group_id < 0 or candidate_id < 0:
		return false
	if ancestor_group_id == candidate_id:
		return true
	return collect_descendant_ids(ancestor_group_id).has(candidate_id)

func _ensure_top_level_order() -> void:
	var valid := {}
	for g in groups:
		if int(g.get("parent_group_id", -1)) < 0:
			valid[int(g["id"])] = true
	for it in items:
		if int(it.get("group_id", -1)) < 0:
			valid[int(it["id"])] = true
	var cleaned: Array[int] = []
	for id in top_level_order:
		if valid.has(id) and not cleaned.has(id):
			cleaned.append(id)
	for g in groups:
		var gid := int(g["id"])
		if int(g.get("parent_group_id", -1)) < 0 and not cleaned.has(gid):
			cleaned.append(gid)
	for it in items:
		var vid := int(it["id"])
		if int(it.get("group_id", -1)) < 0 and not cleaned.has(vid):
			cleaned.append(vid)
	top_level_order = cleaned

func get_top_level_nodes() -> Array[Dictionary]:
	_ensure_top_level_order()
	var res: Array[Dictionary] = []
	for id in top_level_order:
		var n := get_node_by_id(id)
		if not n.is_empty():
			res.append(n)
	return res

func get_selected_node() -> Dictionary:
	return get_node_by_id(selected_id)

func get_selected_volume() -> Dictionary:
	return get_item(selected_id)

func has_any_volumes() -> bool:
	return not items.is_empty() or not groups.is_empty()

# ---------------------------------------------------------------------------
# Hierarchical World & Local Transforms
# ---------------------------------------------------------------------------

func _node_local_transform(node: Dictionary) -> Transform3D:
	var b := Basis.from_euler(_deg_to_rad_v3(node.get("rotation_deg", Vector3.ZERO)))
	var sc: Vector3 = node.get("scale", Vector3.ONE)
	b = Basis(b.x * sc.x, b.y * sc.y, b.z * sc.z)
	return Transform3D(b, node.get("position", Vector3.ZERO))

func _set_node_local_transform(node: Dictionary, xf: Transform3D) -> void:
	node["position"] = xf.origin
	var sc := Vector3(maxf(0.005, xf.basis.x.length()), maxf(0.005, xf.basis.y.length()), maxf(0.005, xf.basis.z.length()))
	var rot_b := Basis(xf.basis.x / sc.x, xf.basis.y / sc.y, xf.basis.z / sc.z).orthonormalized()
	var e := rot_b.get_euler()
	node["rotation_deg"] = Vector3(rad_to_deg(e.x), rad_to_deg(e.y), rad_to_deg(e.z))
	node["scale"] = sc

func get_node_world_transform(id: int) -> Transform3D:
	var node := get_node_by_id(id)
	if node.is_empty():
		return Transform3D.IDENTITY
	var local_xf := _node_local_transform(node)
	var pid := get_parent_group_id(node)
	if pid < 0:
		return local_xf
	return get_node_world_transform(pid) * local_xf

func set_node_world_transform(id: int, world_xf: Transform3D, record_undo: bool = false, label: String = "Transform Volume") -> void:
	var node := get_node_by_id(id)
	if node.is_empty():
		return
	var pid := get_parent_group_id(node)
	if pid < 0:
		_set_node_local_transform(node, world_xf)
	else:
		var parent_world := get_node_world_transform(pid)
		_set_node_local_transform(node, parent_world.affine_inverse() * world_xf)
	volumes_changed.emit(record_undo, label)

func reset_node_transform_channel(id: int, chan: String) -> void:
	var node := get_node_by_id(id)
	if node.is_empty():
		return
	if chan == "pos":
		node["position"] = node.get("initial_position", Vector3.ZERO)
	elif chan == "rot":
		node["rotation_deg"] = node.get("initial_rotation_deg", Vector3.ZERO)
	elif chan == "scl":
		node["scale"] = node.get("initial_scale", Vector3.ONE)
	volumes_changed.emit(true, "Reset Volume Transform")

# ---------------------------------------------------------------------------
# Selection Management
# ---------------------------------------------------------------------------

func select_node(id: int, multi: bool = false) -> void:
	if id < 0 or get_node_by_id(id).is_empty():
		selected_id = -1
		selected_ids.clear()
		selection_changed.emit(-1)
		return
	if multi:
		if selected_ids.has(id) and selected_ids.size() > 1:
			selected_ids.erase(id)
			if selected_id == id:
				selected_id = selected_ids[selected_ids.size() - 1]
		else:
			if not selected_ids.has(id):
				selected_ids.append(id)
			selected_id = id
	else:
		selected_ids = [id]
		selected_id = id
	selection_changed.emit(selected_id)

func clear_selection() -> void:
	if selected_id < 0 and selected_ids.is_empty():
		return
	selected_id = -1
	selected_ids.clear()
	selection_changed.emit(-1)

# ---------------------------------------------------------------------------
# Create / Remove / Toggle / Rename
# ---------------------------------------------------------------------------

func add_volume(kind: String, center: Vector3, span: float, bool_op: String = "union", custom_name: String = "") -> Dictionary:
	var r := maxf(0.2, span * 0.25)
	var sc := Vector3(maxf(0.5, r * 1.1), maxf(0.5, r * 1.1), maxf(0.5, r * 1.1)) if kind == "plane" else Vector3(r, r, r)
	var vid := _next_id
	_next_id += 1
	var nm := custom_name if not custom_name.is_empty() else ("%s %d" % [kind.capitalize(), vid])
	var item := {
		"id": vid,
		"is_group": false,
		"kind": kind, # "box" | "ellipsoid" | "cylinder" | "plane"
		"name": nm,
		"group_id": -1,
		"bool_op": bool_op,
		"enabled": true,
		"visible": true,
		"position": center,
		"rotation_deg": Vector3.ZERO,
		"scale": sc,
		"initial_position": center,
		"initial_rotation_deg": Vector3.ZERO,
		"initial_scale": sc,
		"primitiveCoordSystem": "y-up",
	}
	items.append(item)
	top_level_order.append(vid)
	selected_id = vid
	selected_ids = [vid]
	volumes_changed.emit(true, "Create %s" % kind.capitalize())
	selection_changed.emit(vid)
	return item

func _prune_empty_groups() -> void:
	var pruned := true
	while pruned:
		pruned = false
		for i in range(groups.size() - 1, -1, -1):
			var g := groups[i]
			var cids: Array = g.get("child_ids", [])
			if cids.is_empty():
				var gid := int(g["id"])
				var pid := int(g.get("parent_group_id", -1))
				if pid >= 0:
					var pg := get_group(pid)
					if not pg.is_empty():
						(pg["child_ids"] as Array).erase(gid)
				groups.remove_at(i)
				top_level_order.erase(gid)
				if selected_id == gid:
					selected_id = -1
				selected_ids.erase(gid)
				pruned = true
	_ensure_top_level_order()

func remove_volume(vol_id: int, emit_undo: bool = true) -> void:
	for i in range(items.size() - 1, -1, -1):
		if int(items[i]["id"]) == vol_id:
			var gid := int(items[i].get("group_id", -1))
			if gid >= 0:
				var g := get_group(gid)
				if not g.is_empty():
					(g["child_ids"] as Array).erase(vol_id)
			items.remove_at(i)
			top_level_order.erase(vol_id)
			if selected_id == vol_id:
				selected_id = -1
			selected_ids.erase(vol_id)
			_prune_empty_groups()
			if emit_undo:
				volumes_changed.emit(true, "Delete Volume")
				selection_changed.emit(selected_id)
			return

func remove_group(group_id: int, emit_undo: bool = true) -> void:
	var grp := get_group(group_id)
	if grp.is_empty():
		return
	var children_copy: Array = (grp.get("child_ids", []) as Array).duplicate()
	for raw_cid in children_copy:
		var cid := int(raw_cid)
		if is_group_id(cid):
			remove_group(cid, false)
		else:
			remove_volume(cid, false)
	var pid := int(grp.get("parent_group_id", -1))
	if pid >= 0:
		var pg := get_group(pid)
		if not pg.is_empty():
			(pg["child_ids"] as Array).erase(group_id)
	for i in range(groups.size() - 1, -1, -1):
		if int(groups[i]["id"]) == group_id:
			groups.remove_at(i)
			break
	top_level_order.erase(group_id)
	if selected_id == group_id:
		selected_id = -1
	selected_ids.erase(group_id)
	_prune_empty_groups()
	if emit_undo:
		volumes_changed.emit(true, "Delete Volume Group")
		selection_changed.emit(selected_id)

func remove_nodes(ids: Array[int]) -> void:
	if ids.is_empty():
		return
	for id in ids.duplicate():
		if is_group_id(id):
			remove_group(id, false)
		else:
			remove_volume(id, false)
	_prune_empty_groups()
	volumes_changed.emit(true, "Delete Volumes")
	selection_changed.emit(selected_id)

func toggle_node_enabled(id: int) -> void:
	var top_grp := get_top_level_group(id)
	if not top_grp.is_empty():
		top_grp["enabled"] = not bool(top_grp.get("enabled", true))
		volumes_changed.emit(true, "Toggle Volume Group")
		return
	var node := get_node_by_id(id)
	if not node.is_empty():
		node["enabled"] = not bool(node.get("enabled", true))
		volumes_changed.emit(true, "Toggle Volume")

func toggle_volume_enabled(vol_id: int) -> void:
	toggle_node_enabled(vol_id)

func toggle_node_visible(id: int) -> void:
	var node := get_node_by_id(id)
	if node.is_empty():
		return
	node["visible"] = not bool(node.get("visible", true))
	volumes_changed.emit(false, "Toggle Volume Visibility")

func toggle_volume_visible(vol_id: int) -> void:
	toggle_node_visible(vol_id)

func toggle_group_collapsed(group_id: int) -> void:
	var grp := get_group(group_id)
	if grp.is_empty():
		return
	grp["collapsed"] = not bool(grp.get("collapsed", false))
	volumes_changed.emit(false, "Collapse Group")

func set_node_bool_op(id: int, op: String) -> void:
	var node := get_node_by_id(id)
	if node.is_empty():
		return
	node["bool_op"] = op
	volumes_changed.emit(true, "CSG Op: %s" % op)

func set_volume_bool_op(vol_id: int, op: String) -> void:
	set_node_bool_op(vol_id, op)

func rename_node(id: int, new_name: String) -> void:
	var cleaned := new_name.strip_edges()
	if cleaned.is_empty():
		return
	var node := get_node_by_id(id)
	if node.is_empty():
		return
	node["name"] = cleaned
	volumes_changed.emit(true, "Rename Volume")

func set_helpers_visible(vis: bool) -> void:
	_helpers_visible = vis
	if _preview_mesh != null:
		_preview_mesh.visible = vis and bool(_last_3d_program.get("enabled", false))
	if _wire_inst != null:
		_wire_inst.visible = vis
	if _plane_fill_inst != null:
		_plane_fill_inst.visible = vis
	if _handles_inst != null:
		_handles_inst.visible = vis

func clear_all() -> void:
	items.clear()
	groups.clear()
	top_level_order.clear()
	selected_id = -1
	selected_ids.clear()
	volumes_changed.emit(false, "Clear Volumes")
	selection_changed.emit(-1)

# ---------------------------------------------------------------------------
# Nested Group Operations (1:1 V1.9 volumes.js)
# ---------------------------------------------------------------------------

func create_group_from_ids(node_ids: Array[int], custom_name: String = "") -> Dictionary:
	# Reject planes & missing nodes
	var raw_nodes: Array[Dictionary] = []
	for id in node_ids:
		var n := get_node_by_id(id)
		if not n.is_empty() and (bool(n.get("is_group", false)) or String(n.get("kind", "")) != "plane"):
			raw_nodes.append(n)
	if raw_nodes.size() < 2:
		return {}

	# Filter out nodes whose ancestor is already in the selection
	var id_set := {}
	for n in raw_nodes:
		id_set[int(n["id"])] = true
	var members: Array[Dictionary] = []
	for n in raw_nodes:
		var pid := get_parent_group_id(n)
		var covered := false
		while pid >= 0:
			if id_set.has(pid):
				covered = true
				break
			var p := get_group(pid)
			pid = int(p.get("parent_group_id", -1)) if not p.is_empty() else -1
		if not covered:
			members.append(n)
	if members.size() < 2:
		return {}

	var shared_pid := get_parent_group_id(members[0])
	var all_same_parent := shared_pid >= 0
	for m in members:
		if get_parent_group_id(m) != shared_pid:
			all_same_parent = false
			break
	var parent_grp := get_group(shared_pid) if all_same_parent else {}

	# Snapshot exact world transforms & compute centroid
	var member_world := {}
	var center := Vector3.ZERO
	for m in members:
		var mid := int(m["id"])
		var wxf := get_node_world_transform(mid)
		member_world[mid] = wxf
		center += wxf.origin
	center /= float(members.size())

	# Detach members from old parents
	for m in members:
		var mid := int(m["id"])
		var old_pid := get_parent_group_id(m)
		if old_pid >= 0:
			var og := get_group(old_pid)
			if not og.is_empty():
				(og["child_ids"] as Array).erase(mid)
		else:
			top_level_order.erase(mid)

	var gid := _next_id
	_next_id += 1
	var gname := custom_name if not custom_name.is_empty() else ("Volume Group %d" % gid)
	var grp_pos := center
	if not parent_grp.is_empty():
		var p_inv := get_node_world_transform(int(parent_grp["id"])).affine_inverse()
		grp_pos = p_inv * center
	var grp := {
		"id": gid,
		"is_group": true,
		"name": gname,
		"parent_group_id": int(parent_grp["id"]) if not parent_grp.is_empty() else -1,
		"bool_op": "union",
		"enabled": true,
		"visible": true,
		"collapsed": not parent_grp.is_empty(), # Nested groups default collapsed (V1.9 #6)
		"position": grp_pos,
		"rotation_deg": Vector3.ZERO,
		"scale": Vector3.ONE,
		"initial_position": grp_pos,
		"initial_rotation_deg": Vector3.ZERO,
		"initial_scale": Vector3.ONE,
		"child_ids": [] as Array[int],
	}
	groups.append(grp)
	if not parent_grp.is_empty():
		(parent_grp["child_ids"] as Array).append(gid)
	else:
		top_level_order.insert(0, gid)

	var grp_world_inv := get_node_world_transform(gid).affine_inverse()
	for m in members:
		var mid := int(m["id"])
		if bool(m.get("is_group", false)):
			m["parent_group_id"] = gid
			m["collapsed"] = true
		else:
			m["group_id"] = gid
		_set_node_local_transform(m, grp_world_inv * (member_world[mid] as Transform3D))
		(grp["child_ids"] as Array).append(mid)

	_prune_empty_groups()
	selected_id = gid
	selected_ids = [gid]
	volumes_changed.emit(true, "Group Volumes")
	selection_changed.emit(gid)
	return grp

func ungroup(group_id: int) -> bool:
	var grp := get_group(group_id)
	if grp.is_empty():
		return false
	var pid := int(grp.get("parent_group_id", -1))
	var parent_grp := get_group(pid) if pid >= 0 else {}
	var insert_idx := (parent_grp["child_ids"] as Array).find(group_id) if not parent_grp.is_empty() else top_level_order.find(group_id)
	var children_copy: Array = (grp.get("child_ids", []) as Array).duplicate()

	var child_world := {}
	for raw_cid in children_copy:
		var cid := int(raw_cid)
		child_world[cid] = get_node_world_transform(cid)

	if not parent_grp.is_empty():
		(parent_grp["child_ids"] as Array).erase(group_id)
	else:
		top_level_order.erase(group_id)

	var p_inv := get_node_world_transform(pid).affine_inverse() if not parent_grp.is_empty() else Transform3D.IDENTITY
	for k in children_copy.size():
		var cid := int(children_copy[k])
		var ch := get_node_by_id(cid)
		if ch.is_empty():
			continue
		if not parent_grp.is_empty():
			if bool(ch.get("is_group", false)):
				ch["parent_group_id"] = pid
			else:
				ch["group_id"] = pid
			_set_node_local_transform(ch, p_inv * (child_world[cid] as Transform3D))
			var arr: Array = parent_grp["child_ids"]
			if insert_idx >= 0 and insert_idx + k <= arr.size():
				arr.insert(insert_idx + k, cid)
			else:
				arr.append(cid)
		else:
			if bool(ch.get("is_group", false)):
				ch["parent_group_id"] = -1
			else:
				ch["group_id"] = -1
			_set_node_local_transform(ch, child_world[cid] as Transform3D)
			if insert_idx >= 0 and insert_idx + k <= top_level_order.size():
				top_level_order.insert(insert_idx + k, cid)
			else:
				top_level_order.append(cid)

	for i in range(groups.size() - 1, -1, -1):
		if int(groups[i]["id"]) == group_id:
			groups.remove_at(i)
			break
	if selected_id == group_id:
		selected_id = -1
	selected_ids.erase(group_id)
	_ensure_top_level_order()
	volumes_changed.emit(true, "Ungroup Volumes")
	selection_changed.emit(selected_id)
	return true

func move_node(node_id: int, target_parent_group_id: int = -1, target_index: int = -1) -> bool:
	var node := get_node_by_id(node_id)
	if node.is_empty():
		return false
	if not bool(node.get("is_group", false)) and String(node.get("kind", "")) == "plane" and target_parent_group_id >= 0:
		return false
	if target_parent_group_id >= 0:
		if node_id == target_parent_group_id:
			return false
		if bool(node.get("is_group", false)) and is_descendant(node_id, target_parent_group_id):
			return false
		if get_group(target_parent_group_id).is_empty():
			return false

	var world_xf := get_node_world_transform(node_id)
	var old_pid := get_parent_group_id(node)
	var adj_idx := target_index

	if old_pid >= 0:
		var og := get_group(old_pid)
		if not og.is_empty():
			var oarr: Array = og["child_ids"]
			var oidx := oarr.find(node_id)
			if old_pid == target_parent_group_id and adj_idx > oidx and oidx >= 0:
				adj_idx -= 1
			oarr.erase(node_id)
	else:
		var oidx := top_level_order.find(node_id)
		if target_parent_group_id < 0 and adj_idx > oidx and oidx >= 0:
			adj_idx -= 1
		top_level_order.erase(node_id)

	if target_parent_group_id >= 0:
		var tg := get_group(target_parent_group_id)
		if bool(node.get("is_group", false)):
			node["parent_group_id"] = target_parent_group_id
			if old_pid != target_parent_group_id:
				node["collapsed"] = true
		else:
			node["group_id"] = target_parent_group_id
		var t_inv := get_node_world_transform(target_parent_group_id).affine_inverse()
		_set_node_local_transform(node, t_inv * world_xf)
		var tarr: Array = tg["child_ids"]
		if adj_idx >= 0 and adj_idx <= tarr.size():
			tarr.insert(adj_idx, node_id)
		else:
			tarr.append(node_id)
	else:
		if bool(node.get("is_group", false)):
			node["parent_group_id"] = -1
		else:
			node["group_id"] = -1
		_set_node_local_transform(node, world_xf)
		if adj_idx >= 0 and adj_idx <= top_level_order.size():
			top_level_order.insert(adj_idx, node_id)
		else:
			top_level_order.append(node_id)

	_prune_empty_groups()
	volumes_changed.emit(true, "Reorder Volumes")
	return true

func duplicate_node(node_id: int, target_parent_group_id: int = -1, target_index: int = -1) -> Dictionary:
	var src := get_node_by_id(node_id)
	if src.is_empty():
		return {}
	if not bool(src.get("is_group", false)) and String(src.get("kind", "")) == "plane" and target_parent_group_id >= 0:
		return {}
	if target_parent_group_id >= 0 and get_group(target_parent_group_id).is_empty():
		return {}

	var cloned := _clone_recursive(src, target_parent_group_id, target_index)
	_ensure_top_level_order()
	if not cloned.is_empty():
		var cid := int(cloned["id"])
		selected_id = cid
		selected_ids = [cid]
		volumes_changed.emit(true, "Duplicate Volume")
		selection_changed.emit(cid)
	return cloned

func _clone_recursive(src: Dictionary, parent_gid: int, insert_idx: int) -> Dictionary:
	var wxf := get_node_world_transform(int(src["id"]))
	var p_inv := get_node_world_transform(parent_gid).affine_inverse() if parent_gid >= 0 else Transform3D.IDENTITY
	var local_xf := p_inv * wxf
	var nid := _next_id
	_next_id += 1
	if not bool(src.get("is_group", false)):
		var copy := {
			"id": nid,
			"is_group": false,
			"kind": String(src["kind"]),
			"name": String(src["name"]) + " Copy",
			"group_id": parent_gid,
			"bool_op": String(src.get("bool_op", "union")),
			"enabled": bool(src.get("enabled", true)),
			"visible": bool(src.get("visible", true)),
			"position": Vector3.ZERO,
			"rotation_deg": Vector3.ZERO,
			"scale": Vector3.ONE,
			"initial_position": Vector3.ZERO,
			"initial_rotation_deg": Vector3.ZERO,
			"initial_scale": Vector3.ONE,
			"primitiveCoordSystem": "y-up",
		}
		_set_node_local_transform(copy, local_xf)
		copy["initial_position"] = copy["position"]
		copy["initial_rotation_deg"] = copy["rotation_deg"]
		copy["initial_scale"] = copy["scale"]
		items.append(copy)
		_attach_id_to_container(nid, parent_gid, insert_idx)
		return copy

	var gcopy := {
		"id": nid,
		"is_group": true,
		"name": String(src["name"]) + " Copy",
		"parent_group_id": parent_gid,
		"bool_op": String(src.get("bool_op", "union")),
		"enabled": bool(src.get("enabled", true)),
		"visible": bool(src.get("visible", true)),
		"collapsed": true if parent_gid >= 0 else bool(src.get("collapsed", false)),
		"position": Vector3.ZERO,
		"rotation_deg": Vector3.ZERO,
		"scale": Vector3.ONE,
		"initial_position": Vector3.ZERO,
		"initial_rotation_deg": Vector3.ZERO,
		"initial_scale": Vector3.ONE,
		"child_ids": [] as Array[int],
	}
	_set_node_local_transform(gcopy, local_xf)
	gcopy["initial_position"] = gcopy["position"]
	gcopy["initial_rotation_deg"] = gcopy["rotation_deg"]
	gcopy["initial_scale"] = gcopy["scale"]
	groups.append(gcopy)
	_attach_id_to_container(nid, parent_gid, insert_idx)
	for raw_cid in src.get("child_ids", []):
		var ch := get_node_by_id(int(raw_cid))
		if not ch.is_empty():
			_clone_recursive(ch, nid, -1)
	return gcopy

func _attach_id_to_container(nid: int, parent_gid: int, insert_idx: int) -> void:
	if parent_gid >= 0:
		var pg := get_group(parent_gid)
		var arr: Array = pg["child_ids"]
		if insert_idx >= 0 and insert_idx <= arr.size():
			arr.insert(insert_idx, nid)
		else:
			arr.append(nid)
	else:
		if insert_idx >= 0 and insert_idx <= top_level_order.size():
			top_level_order.insert(insert_idx, nid)
		else:
			top_level_order.append(nid)

func wrap_group_in_new_parent(group_id: int) -> Dictionary:
	var grp := get_group(group_id)
	if grp.is_empty():
		return {}
	# Reject if already an outermost nested group (V1.9 rc11 #3.3)
	if int(grp.get("parent_group_id", -1)) < 0:
		for raw_cid in grp.get("child_ids", []):
			if is_group_id(int(raw_cid)):
				return {}
	var old_pid := int(grp.get("parent_group_id", -1))
	var old_parent := get_group(old_pid) if old_pid >= 0 else {}
	var old_idx := (old_parent["child_ids"] as Array).find(group_id) if not old_parent.is_empty() else top_level_order.find(group_id)
	var grp_world := get_node_world_transform(group_id)

	if not old_parent.is_empty():
		(old_parent["child_ids"] as Array).erase(group_id)
	else:
		top_level_order.erase(group_id)

	var oid := _next_id
	_next_id += 1
	var outer_pos := grp_world.origin
	if not old_parent.is_empty():
		outer_pos = get_node_world_transform(old_pid).affine_inverse() * grp_world.origin
	var outer := {
		"id": oid,
		"is_group": true,
		"name": "Volume Group %d" % oid,
		"parent_group_id": old_pid,
		"bool_op": "union",
		"enabled": bool(grp.get("enabled", true)),
		"visible": bool(grp.get("visible", true)),
		"collapsed": old_pid >= 0,
		"position": outer_pos,
		"rotation_deg": Vector3.ZERO,
		"scale": Vector3.ONE,
		"initial_position": outer_pos,
		"initial_rotation_deg": Vector3.ZERO,
		"initial_scale": Vector3.ONE,
		"child_ids": [group_id] as Array[int],
	}
	groups.append(outer)
	_attach_id_to_container(oid, old_pid, old_idx)
	grp["parent_group_id"] = oid
	grp["collapsed"] = true
	_set_node_local_transform(grp, get_node_world_transform(oid).affine_inverse() * grp_world)
	_ensure_top_level_order()
	selected_id = oid
	selected_ids = [oid]
	volumes_changed.emit(true, "Wrap Volume Group")
	selection_changed.emit(oid)
	return outer

func merge_nodes_into_union_group(node_ids: Array[int], custom_name: String = "") -> Dictionary:
	var leaves: Array[Dictionary] = []
	var seen := {}
	for id in node_ids:
		var n := get_node_by_id(id)
		if n.is_empty():
			continue
		if bool(n.get("is_group", false)):
			for lf in collect_leaf_items(id):
				var lid := int(lf["id"])
				if String(lf.get("kind", "")) != "plane" and not seen.has(lid):
					seen[lid] = true
					leaves.append(lf)
		elif String(n.get("kind", "")) != "plane" and not seen.has(id):
			seen[id] = true
			leaves.append(n)
	if leaves.size() < 2:
		return {}

	var leaf_world := {}
	var center := Vector3.ZERO
	for lf in leaves:
		var lid := int(lf["id"])
		var wxf := get_node_world_transform(lid)
		leaf_world[lid] = wxf
		center += wxf.origin
	center /= float(leaves.size())

	for lf in leaves:
		var lid := int(lf["id"])
		var old_gid := int(lf.get("group_id", -1))
		if old_gid >= 0:
			var og := get_group(old_gid)
			if not og.is_empty():
				(og["child_ids"] as Array).erase(lid)
		else:
			top_level_order.erase(lid)

	var mid := _next_id
	_next_id += 1
	var merged := {
		"id": mid,
		"is_group": true,
		"name": custom_name if not custom_name.is_empty() else ("Merged Group %d" % mid),
		"parent_group_id": -1,
		"bool_op": "union",
		"enabled": true,
		"visible": true,
		"collapsed": true,
		"position": center,
		"rotation_deg": Vector3.ZERO,
		"scale": Vector3.ONE,
		"initial_position": center,
		"initial_rotation_deg": Vector3.ZERO,
		"initial_scale": Vector3.ONE,
		"child_ids": [] as Array[int],
	}
	groups.append(merged)
	top_level_order.insert(0, mid)

	var m_inv := get_node_world_transform(mid).affine_inverse()
	for lf in leaves:
		var lid := int(lf["id"])
		lf["group_id"] = mid
		lf["bool_op"] = "union"
		_set_node_local_transform(lf, m_inv * (leaf_world[lid] as Transform3D))
		(merged["child_ids"] as Array).append(lid)

	_prune_empty_groups()
	selected_id = mid
	selected_ids = [mid]
	volumes_changed.emit(true, "Merge Volumes")
	selection_changed.emit(mid)
	return merged

# ---------------------------------------------------------------------------
# RPN CSG Compilation (Active Scope, 3D Preview, Single/Group Target) + CPU Eval
# ---------------------------------------------------------------------------

func _emit_rpn_node(node: Dictionary, kinds: PackedInt32Array, inv_flat: PackedFloat32Array, inv_xforms: Array[Transform3D], ops: PackedInt32Array, aabb: Array) -> bool:
	if node.is_empty():
		return false
	if not bool(node.get("is_group", false)):
		var ks := String(node.get("kind", "box"))
		if ks == "plane":
			return false
		if kinds.size() >= MAX_PRIMS or ops.size() >= MAX_OPS:
			return false
		var xf := get_node_world_transform(int(node["id"]))
		if absf(xf.basis.determinant()) < 1e-12:
			return false
		var inv := xf.affine_inverse()
		var idx := kinds.size()
		var kcode := 1 if ks == "ellipsoid" else (2 if ks == "cylinder" else 0)
		kinds.append(kcode)
		inv_xforms.append(inv)
		_append_mat16(inv_flat, inv)
		for sx in [-1.0, 1.0]:
			for sy in [-1.0, 1.0]:
				for sz in [-1.0, 1.0]:
					var wp := xf * Vector3(sx, sy, sz)
					aabb[0] = (aabb[0] as Vector3).min(wp)
					aabb[1] = (aabb[1] as Vector3).max(wp)
		ops.append((idx << 2) | 0)
		return true

	var emitted := false
	for raw_cid in node.get("child_ids", []):
		var ch := get_node_by_id(int(raw_cid))
		if ch.is_empty():
			continue
		if not _emit_rpn_node(ch, kinds, inv_flat, inv_xforms, ops, aabb):
			continue
		if not emitted:
			emitted = true
		elif ops.size() < MAX_OPS:
			var bo := String(ch.get("bool_op", "union"))
			var opcode := 2 if bo == "subtract" else (3 if bo == "intersect" else 1)
			ops.append(opcode)
	return emitted

func has_enabled_or_selected_volumes() -> bool:
	if selected_id >= 0:
		return true
	for g in groups:
		if int(g.get("parent_group_id", -1)) < 0 and bool(g.get("enabled", false)):
			return true
	for it in items:
		if int(it.get("group_id", -1)) < 0 and bool(it.get("enabled", false)):
			return true
	return false

func compile_active_program(cam_pos: Vector3 = Vector3.ZERO, include_planes: bool = true) -> Dictionary:
	var kinds := PackedInt32Array()
	var inv_flat := PackedFloat32Array()
	var inv_xforms: Array[Transform3D] = []
	var ops := PackedInt32Array()
	var aabb := [Vector3(INF, INF, INF), Vector3(-INF, -INF, -INF)]

	# 1. Evaluate ALL enabled top-level 3D VolumeGroups & loose 3D volumes strictly in top_level_order
	#    applying top-to-bottom group/volume boolean ops (相加/union, 挖去/subtract, 交叠/intersect)!
	var ordered_ids: Array[int] = top_level_order.duplicate()
	var has_3d := false
	for nid in ordered_ids:
		var node := get_node_by_id(nid)
		if node.is_empty() or not bool(node.get("enabled", true)):
			continue
		if not bool(node.get("is_group", false)) and String(node.get("kind", "box")) == "plane":
			continue
		if _emit_rpn_node(node, kinds, inv_flat, inv_xforms, ops, aabb):
			if has_3d and ops.size() < MAX_OPS:
				var bo := String(node.get("bool_op", "union"))
				var opcode := 2 if bo == "subtract" else (3 if bo == "intersect" else 1)
				ops.append(opcode)
			has_3d = true

	# 2. Intersect with all enabled loose occlusion planes (camera-facing side: kind 3=+Z, kind 4=-Z)
	var has_plane := false
	if include_planes:
		for it in items:
			if not bool(it.get("enabled", true)) or int(it.get("group_id", -1)) >= 0:
				continue
			if String(it.get("kind", "")) != "plane":
				continue
			if kinds.size() >= MAX_PRIMS or ops.size() >= MAX_OPS:
				break
			var xf := get_node_world_transform(int(it["id"]))
			if absf(xf.basis.determinant()) < 1e-12:
				continue
			var inv := xf.affine_inverse()
			var cz := (inv * cam_pos).z
			var kcode := 3 if cz >= 0.0 else 4
			var idx := kinds.size()
			kinds.append(kcode)
			inv_xforms.append(inv)
			_append_mat16(inv_flat, inv)
			ops.append((idx << 2) | 0)
			if (has_3d or has_plane) and ops.size() < MAX_OPS:
				ops.append(3) # OP_INTERSECT
			has_plane = true

	var prog := {
		"enabled": kinds.size() > 0 and ops.size() > 0,
		"has_3d": has_3d,
		"has_plane": has_plane,
		"prim_kinds": kinds,
		"inv_mats16": inv_flat,
		"inv_xforms": inv_xforms,
		"ops": ops,
		"aabb_min": aabb[0],
		"aabb_max": aabb[1],
	}
	if include_planes:
		_last_active_program = prog
	else:
		_last_3d_program = prog
	return prog

func compile_single_or_group_program(node_id: int, cam_pos: Vector3 = Vector3.ZERO, include_active_planes: bool = true) -> Dictionary:
	var node := get_node_by_id(node_id)
	if node.is_empty():
		return {"enabled": false}
	var kinds := PackedInt32Array()
	var inv_flat := PackedFloat32Array()
	var inv_xforms: Array[Transform3D] = []
	var ops := PackedInt32Array()
	var aabb := [Vector3(INF, INF, INF), Vector3(-INF, -INF, -INF)]
	var is_self_plane := (not bool(node.get("is_group", false))) and String(node.get("kind", "")) == "plane"
	if is_self_plane:
		var xf := get_node_world_transform(node_id)
		var inv := xf.affine_inverse()
		var kcode := 3 if (inv * cam_pos).z >= 0.0 else 4
		kinds.append(kcode)
		inv_xforms.append(inv)
		_append_mat16(inv_flat, inv)
		ops.append(0)
	else:
		_emit_rpn_node(node, kinds, inv_flat, inv_xforms, ops, aabb)

	# Spec 3.6: Active occlusion planes ALWAYS intersect with active 3D volumes
	if include_active_planes and not is_self_plane and kinds.size() > 0:
		for it in items:
			if not bool(it.get("enabled", true)) or int(it.get("group_id", -1)) >= 0:
				continue
			if String(it.get("kind", "")) != "plane" or int(it["id"]) == node_id:
				continue
			if kinds.size() >= MAX_PRIMS or ops.size() >= MAX_OPS:
				break
			var pxf := get_node_world_transform(int(it["id"]))
			if absf(pxf.basis.determinant()) < 1e-12:
				continue
			var pinv := pxf.affine_inverse()
			var pk := 3 if (pinv * cam_pos).z >= 0.0 else 4
			var pidx := kinds.size()
			kinds.append(pk)
			inv_xforms.append(pinv)
			_append_mat16(inv_flat, pinv)
			ops.append((pidx << 2) | 0)
			if ops.size() < MAX_OPS:
				ops.append(3) # OP_INTERSECT

	return {
		"enabled": kinds.size() > 0 and ops.size() > 0,
		"prim_kinds": kinds,
		"inv_mats16": inv_flat,
		"inv_xforms": inv_xforms,
		"ops": ops,
		"aabb_min": aabb[0],
		"aabb_max": aabb[1],
	}

static func evaluate_program_cpu(prog: Dictionary, wp: Vector3) -> bool:
	if not bool(prog.get("enabled", false)):
		return false
	var kinds: PackedInt32Array = prog["prim_kinds"]
	var invs: Array[Transform3D] = prog["inv_xforms"]
	var ops: PackedInt32Array = prog["ops"]
	var st: Array[bool] = []
	for i in ops.size():
		var pk := int(ops[i])
		var op := pk & 3
		if op == 0:
			var idx := pk >> 2
			var p: Vector3 = invs[idx] * wp
			var k := int(kinds[idx])
			var hit := false
			if k == 0:
				hit = absf(p.x) <= 1.0 and absf(p.y) <= 1.0 and absf(p.z) <= 1.0
			elif k == 1:
				hit = p.length_squared() <= 1.0
			elif k == 2:
				hit = (p.x * p.x + p.z * p.z) <= 1.0 and absf(p.y) <= 1.0
			elif k == 3:
				hit = p.z >= 0.0
			elif k == 4:
				hit = p.z <= 0.0
			st.append(hit)
		elif st.size() >= 2:
			var b: bool = st.pop_back()
			var a: bool = st.pop_back()
			if op == 1: st.append(a or b)
			elif op == 2: st.append(a and not b)
			else: st.append(a and b)
	return st[st.size() - 1] if not st.is_empty() else false

# ---------------------------------------------------------------------------
# GPU Sync + 3D Wireframes + Occlusion Plane Fill + CSG Preview + 2D Handles
# ---------------------------------------------------------------------------

func sync_to_gpu(rd_engine: SplatRDEngine, cam: Camera3D) -> void:
	var cam_pos := cam.global_position if cam != null else Vector3.ZERO
	var active_prog := compile_active_program(cam_pos, true)
	var active := bool(active_prog["enabled"])
	if rd_engine != null:
		rd_engine.set_csg_program(active_prog["prim_kinds"], active_prog["inv_mats16"], active_prog["ops"], active, false)
		rd_engine.set_csg_tint_enabled(active)

	# 3D-only preview shell (without planes) for analytical ray-cast CSG shader
	var prog3d := compile_active_program(cam_pos, false)
	var show_3d := _helpers_visible and bool(prog3d["enabled"])
	if not show_3d:
		_preview_mesh.visible = false
	else:
		var kinds_arr: Array[int] = []
		var mats_arr: Array[Transform3D] = []
		var ops_arr: Array[int] = []
		var pk: PackedInt32Array = prog3d["prim_kinds"]
		var ix: Array[Transform3D] = prog3d["inv_xforms"]
		var op_a: PackedInt32Array = prog3d["ops"]
		for i in MAX_PRIMS:
			kinds_arr.append(pk[i] if i < pk.size() else 0)
			mats_arr.append(ix[i] if i < ix.size() else Transform3D.IDENTITY)
		for i in MAX_OPS:
			ops_arr.append(op_a[i] if i < op_a.size() else 0)
		_preview_mat.set_shader_parameter("u_prim_count", pk.size())
		_preview_mat.set_shader_parameter("u_op_count", op_a.size())
		_preview_mat.set_shader_parameter("u_prim_kind", kinds_arr)
		_preview_mat.set_shader_parameter("u_inv_matrices", mats_arr)
		_preview_mat.set_shader_parameter("u_ops", ops_arr)

		var bmin: Vector3 = prog3d["aabb_min"]
		var bmax: Vector3 = prog3d["aabb_max"]
		var c := (bmin + bmax) * 0.5
		var sz := bmax - bmin
		var pad := maxf(0.08, sz.length() * 0.06)
		_preview_mesh.global_position = c
		_preview_mesh.scale = Vector3(maxf(0.05, sz.x + pad * 2.0), maxf(0.05, sz.y + pad * 2.0), maxf(0.05, sz.z + pad * 2.0))
		_preview_mesh.visible = true

		if cam != null:
			_preview_mat.set_shader_parameter("u_cam_pos", cam.global_position)
			_preview_mat.set_shader_parameter("u_cam_forward", -cam.global_transform.basis.z)
			var ortho := cam.projection == Camera3D.PROJECTION_ORTHOGONAL
			_preview_mat.set_shader_parameter("u_is_ortho", 1.0 if ortho else 0.0)
			_preview_mat.set_shader_parameter("u_ortho_ray_offset", maxf(20.0, cam.global_position.distance_to(c) + sz.length() * 2.5))

	if _helpers_visible and cam != null:
		_draw_all_wireframes_and_planes()
		_draw_zero_shear_handles(cam)
	else:
		_wire_imm.clear_surfaces()
		_plane_fill_imm.clear_surfaces()
		_handles_imm.clear_surfaces()

func _is_item_selected(item_id: int) -> bool:
	if selected_id == item_id or selected_ids.has(item_id):
		return true
	if selected_id >= 0 and is_group_id(selected_id):
		if collect_descendant_ids(selected_id).has(item_id):
			return true
	for sid in selected_ids:
		if is_group_id(sid) and collect_descendant_ids(sid).has(item_id):
			return true
	return false

func _item_effective_bool_tint(it: Dictionary) -> String:
	var walk := it
	var guard := 0
	while not walk.is_empty() and guard < 16:
		guard += 1
		var pid := get_parent_group_id(walk)
		if pid < 0:
			break
		var pg := get_group(pid)
		if pg.is_empty():
			break
		var cids: Array = pg.get("child_ids", [])
		if not cids.is_empty() and int(cids[0]) != int(walk["id"]):
			var bo := String(walk.get("bool_op", "union"))
			if bo == "subtract":
				return "subtract"
			if bo == "intersect":
				return "intersect"
		walk = pg
	return "union"

func _draw_all_wireframes_and_planes() -> void:
	_wire_imm.clear_surfaces()
	_plane_fill_imm.clear_surfaces()
	if items.is_empty():
		return

	var has_wires := false
	var has_planes := false

	for it in items:
		var vid := int(it["id"])
		if not is_effectively_visible(vid):
			continue
		var kind := String(it.get("kind", "box"))
		var xf := get_node_world_transform(vid)
		var is_sel := _is_item_selected(vid)
		var eff_en := is_effectively_enabled(vid)

		var col: Color
		if not eff_en:
			col = Color("#fb923c") if is_sel else Color("#7c8696")
			col.a = 0.92 if is_sel else 0.48
		elif kind == "plane":
			col = Color("#60a5fa") if is_sel else Color("#3b82f6")
			col.a = 0.88 if is_sel else 0.64
		else:
			var tint := _item_effective_bool_tint(it)
			if tint == "subtract":
				col = Color("#fca5a5") if is_sel else Color("#f87171")
			elif tint == "intersect":
				col = Color("#fde047") if is_sel else Color("#fbbf24")
			else:
				col = Color("#86efac") if is_sel else Color("#4ade80")
			col.a = 0.88 if is_sel else 0.62

		if not has_wires:
			_wire_imm.surface_begin(Mesh.PRIMITIVE_LINES)
			has_wires = true

		if kind == "box":
			_emit_box_wire(xf, col)
		elif kind == "ellipsoid":
			_emit_ellipsoid_wire(xf, col)
		elif kind == "cylinder":
			_emit_cylinder_wire(xf, col)
		elif kind == "plane":
			_emit_plane_wire(xf, col)
			if eff_en or is_sel:
				if not has_planes:
					_plane_fill_imm.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
					has_planes = true
				var fcol := Color("#3b82f6")
				fcol.a = (0.14 if is_sel else 0.08) if eff_en else 0.04
				var q0 := xf * Vector3(-2, -2, 0)
				var q1 := xf * Vector3(2, -2, 0)
				var q2 := xf * Vector3(2, 2, 0)
				var q3 := xf * Vector3(-2, 2, 0)
				for v in [q0, q1, q2, q0, q2, q3]:
					_plane_fill_imm.surface_set_color(fcol)
					_plane_fill_imm.surface_add_vertex(v)

	# Hover face highlight for selected volume handle (exact V1.9 _createBoxHoverHighlight / _createRingHoverHighlight)
	var sel_item := get_selected_volume()
	var hi_idx := _drag_handle_idx if _drag_handle_idx >= 0 else _hovered_handle_idx
	if not sel_item.is_empty() and hi_idx >= 0 and String(sel_item.get("kind", "")) != "plane" and is_effectively_visible(int(sel_item["id"])):
		var xf := get_node_world_transform(int(sel_item["id"]))
		var hcol := Color("#facc15", 0.24)
		var bcol := Color("#facc15", 0.95)
		if not has_planes:
			_plane_fill_imm.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
			has_planes = true
		if not has_wires:
			_wire_imm.surface_begin(Mesh.PRIMITIVE_LINES)
			has_wires = true
		var quad := _face_quad_local(hi_idx, 1.0 if String(sel_item["kind"]) == "box" else 0.42)
		var p0 := xf * quad[0]; var p1 := xf * quad[1]; var p2 := xf * quad[2]; var p3 := xf * quad[3]
		for v in [p0, p1, p2, p0, p2, p3]:
			_plane_fill_imm.surface_set_color(hcol)
			_plane_fill_imm.surface_add_vertex(v)
		for seg in [[p0, p1], [p1, p2], [p2, p3], [p3, p0]]:
			_wire_imm.surface_set_color(bcol); _wire_imm.surface_add_vertex(seg[0])
			_wire_imm.surface_set_color(bcol); _wire_imm.surface_add_vertex(seg[1])

	if has_wires:
		_wire_imm.surface_end()
	if has_planes:
		_plane_fill_imm.surface_end()

func _face_quad_local(h: int, r: float) -> Array[Vector3]:
	var d := 1.0 if (h % 2 == 0) else -1.0
	var ax := h / 2
	if ax == 0:
		return [Vector3(d, -r, -r), Vector3(d, r, -r), Vector3(d, r, r), Vector3(d, -r, r)]
	elif ax == 1:
		return [Vector3(-r, d, -r), Vector3(r, d, -r), Vector3(r, d, r), Vector3(-r, d, r)]
	else:
		return [Vector3(-r, -r, d), Vector3(r, -r, d), Vector3(r, r, d), Vector3(-r, r, d)]

func _add_line(a: Vector3, b: Vector3, c: Color) -> void:
	_wire_imm.surface_set_color(c); _wire_imm.surface_add_vertex(a)
	_wire_imm.surface_set_color(c); _wire_imm.surface_add_vertex(b)

func _emit_box_wire(xf: Transform3D, c: Color) -> void:
	var pts: Array[Vector3] = []
	for z in [-1.0, 1.0]:
		for y in [-1.0, 1.0]:
			for x in [-1.0, 1.0]:
				pts.append(xf * Vector3(x, y, z))
	var edges := [[0,1],[2,3],[4,5],[6,7],[0,2],[1,3],[4,6],[5,7],[0,4],[1,5],[2,6],[3,7]]
	for e in edges:
		_add_line(pts[e[0]], pts[e[1]], c)

func _emit_ellipsoid_wire(xf: Transform3D, c: Color) -> void:
	const SEG := 48
	for ring in 3:
		for i in SEG:
			var a0 := TAU * float(i) / float(SEG)
			var a1 := TAU * float(i + 1) / float(SEG)
			var p0: Vector3; var p1: Vector3
			if ring == 0:
				p0 = Vector3(cos(a0), sin(a0), 0.0); p1 = Vector3(cos(a1), sin(a1), 0.0)
			elif ring == 1:
				p0 = Vector3(cos(a0), 0.0, sin(a0)); p1 = Vector3(cos(a1), 0.0, sin(a1))
			else:
				p0 = Vector3(0.0, cos(a0), sin(a0)); p1 = Vector3(0.0, cos(a1), sin(a1))
			_add_line(xf * p0, xf * p1, c)

func _emit_cylinder_wire(xf: Transform3D, c: Color) -> void:
	const SEG := 36
	for y in [-1.0, 1.0]:
		for i in SEG:
			var a0 := TAU * float(i) / float(SEG)
			var a1 := TAU * float(i + 1) / float(SEG)
			_add_line(xf * Vector3(cos(a0), y, sin(a0)), xf * Vector3(cos(a1), y, sin(a1)), c)
	for v in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
		_add_line(xf * Vector3(v.x, -1.0, v.y), xf * Vector3(v.x, 1.0, v.y), c)

func _emit_plane_wire(xf: Transform3D, c: Color) -> void:
	var c0 := xf * Vector3(-2, -2, 0)
	var c1 := xf * Vector3(2, -2, 0)
	var c2 := xf * Vector3(2, 2, 0)
	var c3 := xf * Vector3(-2, 2, 0)
	_add_line(c0, c1, c); _add_line(c1, c2, c); _add_line(c2, c3, c); _add_line(c3, c0, c)
	_add_line(xf * Vector3(-2, 0, 0), xf * Vector3(2, 0, 0), c)
	_add_line(xf * Vector3(0, -2, 0), xf * Vector3(0, 2, 0), c)
	# Subtle normal arrow (+Z)
	_add_line(xf * Vector3(0, 0, 0), xf * Vector3(0, 0, 0.7), c)

# ---------------------------------------------------------------------------
# Zero-Shear 2D Camera-Facing Face Handles + Hover + Drag + Viewport Pick
# ---------------------------------------------------------------------------

func _ray_occluded_by_volume_item(ro: Vector3, rd: Vector3, max_t: float, it: Dictionary) -> bool:
	var kind := String(it.get("kind", "box"))
	if kind == "plane":
		return false
	var xf := get_node_world_transform(int(it["id"]))
	if absf(xf.basis.determinant()) < 1e-12:
		return false
	var inv := xf.affine_inverse()
	var lro: Vector3 = inv * ro
	var lrd: Vector3 = inv.basis * rd
	var eps_t := max_t * 0.985
	if kind == "box":
		var tmin := -INF
		var tmax := INF
		for a in 3:
			var d := lrd[a]
			var o := lro[a]
			if absf(d) < 1e-7:
				if absf(o) > 1.0: return false
			else:
				var t0 := (-1.0 - o) / d
				var t1 := (1.0 - o) / d
				if t0 > t1:
					var tmp := t0; t0 = t1; t1 = tmp
				tmin = maxf(tmin, t0)
				tmax = minf(tmax, t1)
				if tmin > tmax: return false
		return tmax > 1e-4 and tmin < eps_t and (tmin > 1e-4 or tmax < eps_t)
	elif kind == "ellipsoid":
		var a := lrd.dot(lrd)
		if a < 1e-9: return false
		var b := 2.0 * lro.dot(lrd)
		var c := lro.dot(lro) - 1.0
		var disc := b * b - 4.0 * a * c
		if disc <= 0.0: return false
		var sq := sqrt(disc)
		var t0 := (-b - sq) / (2.0 * a)
		var t1 := (-b + sq) / (2.0 * a)
		return t1 > 1e-4 and t0 < eps_t and (t0 > 1e-4 or t1 < eps_t)
	elif kind == "cylinder":
		# Infinite XZ unit cylinder clipped by |y| <= 1
		var a := lrd.x * lrd.x + lrd.z * lrd.z
		var tmin := -INF
		var tmax := INF
		if a < 1e-9:
			if (lro.x * lro.x + lro.z * lro.z) > 1.0: return false
		else:
			var b := 2.0 * (lro.x * lrd.x + lro.z * lrd.z)
			var c := lro.x * lro.x + lro.z * lro.z - 1.0
			var disc := b * b - 4.0 * a * c
			if disc <= 0.0: return false
			var sq := sqrt(disc)
			tmin = (-b - sq) / (2.0 * a)
			tmax = (-b + sq) / (2.0 * a)
		if absf(lrd.y) < 1e-7:
			if absf(lro.y) > 1.0: return false
		else:
			var ty0 := (-1.0 - lro.y) / lrd.y
			var ty1 := (1.0 - lro.y) / lrd.y
			if ty0 > ty1:
				var tmp := ty0; ty0 = ty1; ty1 = tmp
			tmin = maxf(tmin, ty0)
			tmax = minf(tmax, ty1)
		if tmin > tmax: return false
		return tmax > 1e-4 and tmin < eps_t and (tmin > 1e-4 or tmax < eps_t)
	return false

func _is_handle_occluded_by_any_volume(cam_pos: Vector3, wp: Vector3) -> bool:
	var seg := wp - cam_pos
	var max_t := seg.length()
	if max_t < 1e-4:
		return false
	var rd := seg / max_t
	for it in items:
		if not is_effectively_visible(int(it["id"])):
			continue
		if _ray_occluded_by_volume_item(cam_pos, rd, max_t, it):
			return true
	return false

func _draw_zero_shear_handles(cam: Camera3D) -> void:
	_handles_imm.clear_surfaces()
	var sel := get_selected_volume()
	if sel.is_empty() or String(sel.get("kind", "")) == "plane" or not is_effectively_visible(int(sel["id"])):
		return
	var cols := [Color("#ef4444"), Color("#ef4444"), Color("#22c55e"), Color("#22c55e"), Color("#3b82f6"), Color("#3b82f6")]
	var right := cam.global_transform.basis.x
	var up := cam.global_transform.basis.y
	var fwd := -cam.global_transform.basis.z
	_handles_imm.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	for h in 6:
		var wp := _face_handle_pos(sel, h)
		var dist := maxf(0.2, cam.global_position.distance_to(wp))
		var is_hi := (_drag_handle_idx == h or _hovered_handle_idx == h)
		var sz := dist * 0.0135 * (1.35 if is_hi else 1.0)
		var occluded := _is_handle_occluded_by_any_volume(cam.global_position, wp)
		var col: Color = cols[h]
		var border_col := Color("#0b0d12", 0.94)
		if is_hi:
			col = Color("#facc15", 1.0)
			border_col.a = 0.96
		elif occluded:
			col = col.lerp(Color("#464e5c"), 0.48)
			col.a = 0.34
			border_col.a = 0.24
		# Dark hairline border behind square (1.18x, exact V1.9 _createFaceHandles!)
		var bsz := sz * 1.18
		var bp := wp + fwd * 0.002
		var b0 := bp - right * bsz - up * bsz
		var b1 := bp + right * bsz - up * bsz
		var b2 := bp + right * bsz + up * bsz
		var b3 := bp - right * bsz + up * bsz
		for v in [b0, b1, b2, b0, b2, b3]:
			_handles_imm.surface_set_color(border_col)
			_handles_imm.surface_add_vertex(v)
		var c0 := wp - right * sz - up * sz
		var c1 := wp + right * sz - up * sz
		var c2 := wp + right * sz + up * sz
		var c3 := wp - right * sz + up * sz
		for v in [c0, c1, c2, c0, c2, c3]:
			_handles_imm.surface_set_color(col)
			_handles_imm.surface_add_vertex(v)
	_handles_imm.surface_end()

func handle_gui_input(event: InputEvent, cam: Camera3D) -> bool:
	if cam == null or not _helpers_visible:
		return false
	var sel := get_selected_volume()
	if sel.is_empty() or String(sel.get("kind", "")) == "plane":
		_hovered_handle_idx = -1
		return false

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				var h := _pick_face_handle(sel, mb.position, cam)
				if h >= 0:
					_drag_handle_idx = h
					_drag_changed = false
					_drag_start_world_xf = get_node_world_transform(int(sel["id"]))
					_drag_start_pos = _drag_start_world_xf.origin
					_drag_start_scale = Vector3(
						maxf(0.01, _drag_start_world_xf.basis.x.length()),
						maxf(0.01, _drag_start_world_xf.basis.y.length()),
						maxf(0.01, _drag_start_world_xf.basis.z.length())
					)
					_drag_start_mouse = mb.position
					var dirs := [
						_drag_start_world_xf.basis.x.normalized(), -_drag_start_world_xf.basis.x.normalized(),
						_drag_start_world_xf.basis.y.normalized(), -_drag_start_world_xf.basis.y.normalized(),
						_drag_start_world_xf.basis.z.normalized(), -_drag_start_world_xf.basis.z.normalized(),
					]
					_drag_axis_world = dirs[h]
					var wp := _face_handle_pos(sel, h)
					_drag_axis_screen = (cam.unproject_position(wp + _drag_axis_world) - cam.unproject_position(wp)).normalized()
					return true
			elif _drag_handle_idx >= 0:
				_drag_handle_idx = -1
				if _drag_changed:
					volumes_changed.emit(true, "Resize Volume Handle")
				_drag_changed = false
				return true

	if event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _drag_handle_idx >= 0:
			var dist := maxf(0.2, cam.global_position.distance_to(_drag_start_pos))
			var wpp := dist * 0.0022
			var delta := (mm.position - _drag_start_mouse).dot(_drag_axis_screen) * wpp
			var axis_i := _drag_handle_idx / 2
			var ns := _drag_start_scale
			var npos := _drag_start_pos
			if Input.is_key_pressed(KEY_SHIFT):
				ns[axis_i] = maxf(0.03, _drag_start_scale[axis_i] + delta)
			else:
				var half_delta := delta * 0.5
				ns[axis_i] = maxf(0.03, _drag_start_scale[axis_i] + half_delta)
				var actual_delta := ns[axis_i] - _drag_start_scale[axis_i]
				npos = _drag_start_pos + _drag_axis_world * actual_delta
			var rot_b := Basis(
				_drag_start_world_xf.basis.x.normalized() * ns.x,
				_drag_start_world_xf.basis.y.normalized() * ns.y,
				_drag_start_world_xf.basis.z.normalized() * ns.z
			)
			_drag_changed = true
			set_node_world_transform(int(sel["id"]), Transform3D(rot_b, npos), false)
			return true
		else:
			var nh := _pick_face_handle(sel, mm.position, cam)
			if nh != _hovered_handle_idx:
				_hovered_handle_idx = nh

	return false

func pick_volume_at_screen(mouse_pos: Vector2, cam: Camera3D) -> int:
	if cam == null or not _helpers_visible or items.is_empty():
		return -1
	var ro := cam.project_ray_origin(mouse_pos)
	var rd := cam.project_ray_normal(mouse_pos)
	var best_id := -1
	var best_t := INF
	for it in items:
		var vid := int(it["id"])
		if not is_effectively_visible(vid):
			continue
		var xf := get_node_world_transform(vid)
		if absf(xf.basis.determinant()) < 1e-12:
			continue
		var inv := xf.affine_inverse()
		var lo := inv * ro
		var ld := inv.basis * rd
		var kind := String(it.get("kind", "box"))
		var hit_t := _ray_hit_unit_local(kind, lo, ld)
		if hit_t > 0.0 and hit_t < best_t:
			best_t = hit_t
			best_id = vid
	return best_id

func _ray_hit_unit_local(kind: String, lo: Vector3, ld: Vector3) -> float:
	if kind == "plane":
		if absf(ld.z) < 1e-6:
			return -1.0
		var t := -lo.z / ld.z
		if t <= 0.0:
			return -1.0
		var p := lo + ld * t
		return t if (absf(p.x) <= 2.0 and absf(p.y) <= 2.0) else -1.0
	if kind == "box":
		var inv_d := Vector3(
			1.0 / (ld.x if absf(ld.x) > 1e-8 else 1e-8),
			1.0 / (ld.y if absf(ld.y) > 1e-8 else 1e-8),
			1.0 / (ld.z if absf(ld.z) > 1e-8 else 1e-8)
		)
		var ta := (Vector3(-1, -1, -1) - lo) * inv_d
		var tb := (Vector3(1, 1, 1) - lo) * inv_d
		var t0 := maxf(maxf(minf(ta.x, tb.x), minf(ta.y, tb.y)), minf(ta.z, tb.z))
		var t1 := minf(minf(maxf(ta.x, tb.x), maxf(ta.y, tb.y)), maxf(ta.z, tb.z))
		return maxf(t0, 0.001) if (t1 > maxf(t0, 0.0)) else -1.0
	if kind == "ellipsoid":
		var a := ld.length_squared()
		if a < 1e-10: return -1.0
		var b := lo.dot(ld)
		var c := lo.length_squared() - 1.0
		var disc := b * b - a * c
		if disc <= 0.0: return -1.0
		var sq := sqrt(disc)
		var t0 := (-b - sq) / a
		var t1 := (-b + sq) / a
		return maxf(t0, 0.001) if (t1 > maxf(t0, 0.0)) else -1.0
	# Cylinder (+Y-up)
	var a := ld.x * ld.x + ld.z * ld.z
	var b := lo.x * ld.x + lo.z * ld.z
	var c := lo.x * lo.x + lo.z * lo.z - 1.0
	var tc0 := -1e18; var tc1 := 1e18
	if a < 1e-10:
		if c > 0.0: return -1.0
	else:
		var disc := b * b - a * c
		if disc <= 0.0: return -1.0
		var sq := sqrt(disc)
		tc0 = (-b - sq) / a; tc1 = (-b + sq) / a
	var ty0 := -1e18; var ty1 := 1e18
	if absf(ld.y) < 1e-8:
		if absf(lo.y) > 1.0: return -1.0
	else:
		var ya := (-1.0 - lo.y) / ld.y; var yb := (1.0 - lo.y) / ld.y
		ty0 = minf(ya, yb); ty1 = maxf(ya, yb)
	var t0 := maxf(tc0, ty0); var t1 := minf(tc1, ty1)
	return maxf(t0, 0.001) if (t1 > maxf(t0, 0.0)) else -1.0

func _pick_face_handle(sel: Dictionary, mouse_pos: Vector2, cam: Camera3D) -> int:
	var best := -1
	var best_d := 14.0
	for h in 6:
		var wp := _face_handle_pos(sel, h)
		if cam.is_position_behind(wp):
			continue
		var d := mouse_pos.distance_to(cam.unproject_position(wp))
		if d < best_d:
			best_d = d
			best = h
	return best

func _face_handle_pos(sel: Dictionary, h: int) -> Vector3:
	var xf := get_node_world_transform(int(sel["id"]))
	var locals := [Vector3.RIGHT, Vector3.LEFT, Vector3.UP, Vector3.DOWN, Vector3.BACK, Vector3.FORWARD]
	return xf * locals[h]

# ---------------------------------------------------------------------------
# Recipe JSON Export / Import (v1-v4 Compatible, Handles String & Int IDs)
# ---------------------------------------------------------------------------

func export_json() -> String:
	_ensure_top_level_order()
	var items_out := []
	for it in items:
		var p: Vector3 = it["position"]
		var r: Vector3 = _deg_to_rad_v3(it["rotation_deg"])
		var s: Vector3 = it["scale"]
		var ip: Vector3 = it.get("initial_position", p)
		var ir: Vector3 = _deg_to_rad_v3(it.get("initial_rotation_deg", it["rotation_deg"]))
		var isc: Vector3 = it.get("initial_scale", s)
		items_out.append({
			"id": int(it["id"]),
			"kind": String(it["kind"]),
			"name": String(it["name"]),
			"groupId": int(it.get("group_id", -1)),
			"boolOp": String(it.get("bool_op", "union")),
			"enabled": bool(it.get("enabled", true)),
			"visible": bool(it.get("visible", true)),
			"position": [p.x, p.y, p.z],
			"rotation": [r.x, r.y, r.z],
			"scale": [s.x, s.y, s.z],
			"initialPosition": [ip.x, ip.y, ip.z],
			"initialRotation": [ir.x, ir.y, ir.z],
			"initialScale": [isc.x, isc.y, isc.z],
			"primitiveCoordSystem": "y-up",
		})
	var groups_out := []
	for g in groups:
		var p: Vector3 = g["position"]
		var r: Vector3 = _deg_to_rad_v3(g["rotation_deg"])
		var s: Vector3 = g["scale"]
		var ip: Vector3 = g.get("initial_position", p)
		var ir: Vector3 = _deg_to_rad_v3(g.get("initial_rotation_deg", g["rotation_deg"]))
		var isc: Vector3 = g.get("initial_scale", s)
		groups_out.append({
			"id": int(g["id"]),
			"name": String(g["name"]),
			"parentGroupId": int(g.get("parent_group_id", -1)),
			"boolOp": String(g.get("bool_op", "union")),
			"enabled": bool(g.get("enabled", true)),
			"visible": bool(g.get("visible", true)),
			"collapsed": bool(g.get("collapsed", false)),
			"position": [p.x, p.y, p.z],
			"rotation": [r.x, r.y, r.z],
			"scale": [s.x, s.y, s.z],
			"initialPosition": [ip.x, ip.y, ip.z],
			"initialRotation": [ir.x, ir.y, ir.z],
			"initialScale": [isc.x, isc.y, isc.z],
			"childIds": g.get("child_ids", []).duplicate(),
		})
	return JSON.stringify({
		"primitiveCoordSystem": "y-up",
		"topLevelOrder": top_level_order.duplicate(),
		"groups": groups_out,
		"items": items_out,
	})

func _parse_any_id(raw: Variant, id_map: Dictionary) -> int:
	if raw == null:
		return -1
	if raw is int or raw is float:
		var iv := int(raw)
		return iv
	var s := String(raw).strip_edges()
	if s.is_empty() or s == "null" or s == "-1":
		return -1
	if id_map.has(s):
		return int(id_map[s])
	if s.is_valid_int():
		var iv := int(s)
		id_map[s] = iv
		return iv
	# Legacy V1.9 string IDs like "vol_1" / "vgrp_2"
	var assigned := _next_id
	_next_id += 1
	id_map[s] = assigned
	return assigned

func import_json(json_str: String, emit_signal: bool = true) -> void:
	var parsed = JSON.parse_string(json_str)
	if not (parsed is Dictionary):
		return
	items.clear()
	groups.clear()
	top_level_order.clear()
	var id_map := {}

	for raw_g in parsed.get("groups", []):
		if not (raw_g is Dictionary): continue
		var gid := _parse_any_id(raw_g.get("id", null), id_map)
		if gid < 0:
			gid = _next_id; _next_id += 1
		_next_id = maxi(_next_id, gid + 1)
		var p := _arr_to_v3(raw_g.get("position", [0, 0, 0]), Vector3.ZERO)
		var r := _arr_rad_to_deg_v3(raw_g.get("rotation", [0, 0, 0]))
		var s := _arr_to_v3(raw_g.get("scale", [1, 1, 1]), Vector3.ONE)
		groups.append({
			"id": gid,
			"is_group": true,
			"name": String(raw_g.get("name", "Volume Group")),
			"parent_group_id": -1,
			"bool_op": String(raw_g.get("boolOp", "union")),
			"enabled": bool(raw_g.get("enabled", true)),
			"visible": bool(raw_g.get("visible", true)),
			"collapsed": bool(raw_g.get("collapsed", false)),
			"position": p,
			"rotation_deg": r,
			"scale": s,
			"initial_position": _arr_to_v3(raw_g.get("initialPosition", [p.x, p.y, p.z]), p),
			"initial_rotation_deg": _arr_rad_to_deg_v3(raw_g.get("initialRotation", [deg_to_rad(r.x), deg_to_rad(r.y), deg_to_rad(r.z)])),
			"initial_scale": _arr_to_v3(raw_g.get("initialScale", [s.x, s.y, s.z]), s),
			"child_ids": [] as Array[int],
			"_raw_parent": raw_g.get("parentGroupId", null),
			"_raw_children": raw_g.get("childIds", []),
		})

	for raw_v in parsed.get("items", []):
		if not (raw_v is Dictionary): continue
		var vid := _parse_any_id(raw_v.get("id", null), id_map)
		if vid < 0:
			vid = _next_id; _next_id += 1
		_next_id = maxi(_next_id, vid + 1)
		var p := _arr_to_v3(raw_v.get("position", [0, 0, 0]), Vector3.ZERO)
		var r := _arr_rad_to_deg_v3(raw_v.get("rotation", [0, 0, 0]))
		var s := _arr_to_v3(raw_v.get("scale", [1, 1, 1]), Vector3.ONE)
		var gid := _parse_any_id(raw_v.get("groupId", null), id_map)
		if gid >= 0 and get_group(gid).is_empty():
			gid = -1
		items.append({
			"id": vid,
			"is_group": false,
			"kind": String(raw_v.get("kind", "box")),
			"name": String(raw_v.get("name", "Volume")),
			"group_id": gid,
			"bool_op": String(raw_v.get("boolOp", "union")),
			"enabled": bool(raw_v.get("enabled", true)),
			"visible": bool(raw_v.get("visible", true)),
			"position": p,
			"rotation_deg": r,
			"scale": s,
			"initial_position": _arr_to_v3(raw_v.get("initialPosition", [p.x, p.y, p.z]), p),
			"initial_rotation_deg": _arr_rad_to_deg_v3(raw_v.get("initialRotation", [deg_to_rad(r.x), deg_to_rad(r.y), deg_to_rad(r.z)])),
			"initial_scale": _arr_to_v3(raw_v.get("initialScale", [s.x, s.y, s.z]), s),
			"primitiveCoordSystem": "y-up",
		})

	# Resolve group parent links & exact child order
	for g in groups:
		var pgid := _parse_any_id(g.get("_raw_parent", null), id_map)
		if pgid >= 0 and pgid != int(g["id"]) and not get_group(pgid).is_empty():
			g["parent_group_id"] = pgid
		var cids: Array[int] = []
		for rc in g.get("_raw_children", []):
			var cid := _parse_any_id(rc, id_map)
			if cid >= 0 and not get_node_by_id(cid).is_empty() and not cids.has(cid):
				cids.append(cid)
		g["child_ids"] = cids
		g.erase("_raw_parent")
		g.erase("_raw_children")

	for rt in parsed.get("topLevelOrder", []):
		var tid := _parse_any_id(rt, id_map)
		if tid >= 0 and not get_node_by_id(tid).is_empty() and not top_level_order.has(tid):
			top_level_order.append(tid)

	_ensure_top_level_order()
	if selected_id >= 0 and get_node_by_id(selected_id).is_empty():
		selected_id = -1
	selected_ids = selected_ids.filter(func(id): return not get_node_by_id(id).is_empty())
	if emit_signal:
		volumes_changed.emit(false, "")
		selection_changed.emit(selected_id)

func _arr_to_v3(arr: Variant, fb: Vector3) -> Vector3:
	if arr is Array and arr.size() >= 3:
		return Vector3(float(arr[0]), float(arr[1]), float(arr[2]))
	return fb

func _arr_rad_to_deg_v3(arr: Variant) -> Vector3:
	if arr is Array and arr.size() >= 3:
		return Vector3(rad_to_deg(float(arr[0])), rad_to_deg(float(arr[1])), rad_to_deg(float(arr[2])))
	return Vector3.ZERO

func _deg_to_rad_v3(v: Vector3) -> Vector3:
	return Vector3(deg_to_rad(v.x), deg_to_rad(v.y), deg_to_rad(v.z))

func _append_mat16(arr: PackedFloat32Array, xf: Transform3D) -> void:
	var c0 := xf.basis.x
	var c1 := xf.basis.y
	var c2 := xf.basis.z
	var o := xf.origin
	arr.append_array(PackedFloat32Array([
		c0.x, c0.y, c0.z, 0.0,
		c1.x, c1.y, c1.z, 0.0,
		c2.x, c2.y, c2.z, 0.0,
		o.x,  o.y,  o.z,  1.0
	]))
