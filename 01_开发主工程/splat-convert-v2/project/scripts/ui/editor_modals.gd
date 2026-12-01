class_name EditorModals
extends Control

## V1.9 -> V2.0 Apple Continuous-Curvature Dark Modal Suite:
## 1. Export Current View Image (F12): Presets (Current / 1080P / 2K / 4K), Custom W x H, Transparent PNG, Hide Helpers
## 2. Overwrite Save (Ctrl+S): Non-destructive workflow notice + scene object checklist -> Save Recipe JSON
## 3. Save As Export (Ctrl+Shift+S): Multi-object mode (Merged / Per-Object / Per-Group), Format (.ply / .spz / .json), Bake Grade
## 4. Shortcuts Cheat Sheet (快捷键一览表)
## 5. Open-Source Credits & About (Apache 2.0 + 创作者归属保证 100%)
## 6. Emergency Safe Mode Recovery Alert (telemetry snapshot)

signal export_image_confirmed(w: int, h: int, transparent_bg: bool, hide_helpers: bool)
signal overwrite_save_confirmed(selected_obj_ids: PackedInt32Array)
signal save_as_confirmed(mode: String, fmt: String, bake_grade: bool)
signal exit_workbench_choice(action: String) # "save_recipe" | "save_as" | "discard" | "cancel"

var _i18n: I18nManager
var _backdrop: ColorRect
var _center: CenterContainer
var _active_card: PanelContainer
var selected_export_sh_degree: int = 3

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false

	_backdrop = ColorRect.new()
	_backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	_backdrop.color = Color(0.035, 0.043, 0.059, 0.72)
	ThemeManager.apply_glass(_backdrop, "modal_bg")
	_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	_backdrop.gui_input.connect(func(ev):
		if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
			close_modal()
	)
	add_child(_backdrop)

	_center = CenterContainer.new()
	_center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_center)

func set_i18n(mgr: I18nManager) -> void:
	_i18n = mgr

func _t(key: String, fb: String) -> String:
	return _i18n.t(key, {}, fb) if _i18n != null else fb

func _is_zh() -> bool:
	return _i18n == null or _i18n.current_lang == "zh-CN"

func is_modal_open() -> bool:
	return visible

func close_modal() -> void:
	visible = false
	if _active_card != null and is_instance_valid(_active_card):
		_active_card.queue_free()
	_active_card = null

func _open_card(title_txt: String, width_px: int = 476) -> Dictionary:
	close_modal()
	visible = true

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(width_px, 0)
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	card.add_theme_stylebox_override("panel", ThemeManager.make_box(Color(0.110, 0.122, 0.149, 0.96), ThemeManager.COL_BORDER_HI, 1, 14, 0, 0, 22))
	_center.add_child(card)
	_active_card = card
	call_deferred("_animate_modal_in", card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 0)
	card.add_child(vb)

	# Modal Header
	var hdr_wrap := PanelContainer.new()
	hdr_wrap.add_theme_stylebox_override("panel", ThemeManager.make_box(Color(1, 1, 1, 0.025), ThemeManager.COL_BORDER, 0, 14, 16, 11))
	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 8)
	var dot := PanelContainer.new()
	dot.custom_minimum_size = Vector2(7, 7)
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	dot.add_theme_stylebox_override("panel", ThemeManager.make_box(ThemeManager.COL_ACCENT, Color.TRANSPARENT, 0, 4, 0, 0))
	var ttl := Label.new(); ttl.text = title_txt; ttl.size_flags_horizontal = Control.SIZE_EXPAND_FILL; ttl.add_theme_font_size_override("font_size", 13)
	var xbtn := Button.new(); xbtn.text = "✕"; xbtn.custom_minimum_size = Vector2(26, 26)
	ThemeManager.style_ghost_btn(xbtn, 6, 4, 2)
	xbtn.pressed.connect(close_modal)
	hdr.add_child(dot); hdr.add_child(ttl); hdr.add_child(xbtn)
	hdr_wrap.add_child(hdr)
	vb.add_child(hdr_wrap)
	vb.add_child(HSeparator.new())

	# Modal Body
	var body_pad := MarginContainer.new()
	body_pad.add_theme_constant_override("margin_left", 16)
	body_pad.add_theme_constant_override("margin_right", 16)
	body_pad.add_theme_constant_override("margin_top", 14)
	body_pad.add_theme_constant_override("margin_bottom", 14)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 10)
	body_pad.add_child(body)
	vb.add_child(body_pad)

	vb.add_child(HSeparator.new())

	# Modal Footer
	var foot_pad := MarginContainer.new()
	foot_pad.add_theme_constant_override("margin_left", 16)
	foot_pad.add_theme_constant_override("margin_right", 16)
	foot_pad.add_theme_constant_override("margin_top", 10)
	foot_pad.add_theme_constant_override("margin_bottom", 12)
	var foot := HBoxContainer.new()
	foot.alignment = BoxContainer.ALIGNMENT_END
	foot.add_theme_constant_override("separation", 8)
	foot_pad.add_child(foot)
	vb.add_child(foot_pad)

	return {"card": card, "body": body, "foot": foot}

func _animate_modal_in(card: PanelContainer) -> void:
	if is_instance_valid(card):
		UiMotion.modal_in(_backdrop, card)

func _make_notice(txt: String, warn: bool = false, safe: bool = false) -> PanelContainer:
	var p := PanelContainer.new()
	var bg := Color(0.96, 0.62, 0.04, 0.12) if warn else (Color(0.08, 0.72, 0.65, 0.12) if safe else Color(0.23, 0.51, 0.96, 0.12))
	var bd := Color(0.96, 0.62, 0.04, 0.45) if warn else (Color(0.08, 0.72, 0.65, 0.45) if safe else Color(0.23, 0.51, 0.96, 0.45))
	p.add_theme_stylebox_override("panel", ThemeManager.make_box(bg, bd, 1, 8, 10, 8))
	var l := Label.new()
	l.text = txt
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", 11)
	l.add_theme_color_override("font_color", Color("#e2e8f0"))
	p.add_child(l)
	return p

# 1. Export Current View Image Modal (F12)
func open_export_image(cur_w: int, cur_h: int) -> void:
	var m := _open_card(_t("editor.modals.exportImgTitle", "导出当前视图图片"), 468)
	var body: VBoxContainer = m["body"]
	var foot: HBoxContainer = m["foot"]

	var w_field := DragFloatField.new(); w_field.setup(_t("editor.modals.widthPx", "宽度"), float(cur_w), 128, 7680, 16, float(cur_w), 0, " px")
	w_field.tooltip_text = "目标导出图像宽度（像素，支持最高 7680px 离屏超分渲染）" if _is_zh() else "Output PNG width in pixels (true offscreen render resolution)"
	var h_field := DragFloatField.new(); h_field.setup(_t("editor.modals.heightPx", "高度"), float(cur_h), 128, 4320, 16, float(cur_h), 0, " px")
	h_field.tooltip_text = "目标导出图像高度（像素，支持最高 4320px 离屏超分渲染）" if _is_zh() else "Output PNG height in pixels (true offscreen render resolution)"

	var chips := HBoxContainer.new(); chips.add_theme_constant_override("separation", 6)
	for pair in [[_t("editor.modals.resCurrent", "当前窗口"), cur_w, cur_h], ["1080P", 1920, 1080], ["2K QHD", 2560, 1440], ["4K UHD", 3840, 2160]]:
		var b := Button.new(); b.text = pair[0]; b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var pw: int = pair[1]; var ph: int = pair[2]
		b.tooltip_text = "%d × %d px" % [pw, ph]
		b.pressed.connect(func(): w_field.set_value_no_signal(float(pw)); h_field.set_value_no_signal(float(ph)))
		chips.add_child(b)
	body.add_child(chips)

	var wh := HBoxContainer.new(); wh.add_theme_constant_override("separation", 10)
	w_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	wh.add_child(w_field); wh.add_child(h_field)
	body.add_child(wh)

	var chk_tr := CheckBox.new(); chk_tr.text = _t("editor.modals.pngTransparent", "PNG 透明背景（无损直通 Alpha）")
	chk_tr.tooltip_text = "离屏输出真实直通 RGBA 透明通道 PNG，便于后期合成与排版" if _is_zh() else "Render straight unpremultiplied RGBA transparent PNG"
	var chk_hh := CheckBox.new(); chk_hh.text = _t("editor.modals.hideHelpers", "自动隐藏辅助元素（网格线、包裹体线框、选中高亮、坐标轴等）"); chk_hh.button_pressed = true
	chk_hh.tooltip_text = "导出纯净高斯画面，自动隐藏网格、边角框、包裹体、测量标杆与 3D 坐标轴" if _is_zh() else "Hide grid, bounds, volumes, gizmo and selection overlays during capture"
	body.add_child(chk_tr); body.add_child(chk_hh)

	var btn_cancel := Button.new(); btn_cancel.text = _t("common.cancel", "取消"); btn_cancel.pressed.connect(close_modal)
	var btn_ok := Button.new(); btn_ok.text = _t("editor.modals.confirmExportPng", "渲染并导出 PNG")
	ThemeManager.style_save_overwrite_pill(btn_ok)
	btn_ok.pressed.connect(func():
		var rw := int(w_field.value); var rh := int(h_field.value)
		var tr := chk_tr.button_pressed; var hh := chk_hh.button_pressed
		close_modal()
		export_image_confirmed.emit(rw, rh, tr, hh)
	)
	foot.add_child(btn_cancel); foot.add_child(btn_ok)

# 2. Overwrite Save Modal (Non-Destructive Recipe, Ctrl+S)
func open_overwrite_save(objects: Array) -> void:
	var m := _open_card(_t("editor.modals.overwriteTitle", "覆盖保存（无损非破坏性配方）"), 484)
	var body: VBoxContainer = m["body"]
	var foot: HBoxContainer = m["foot"]

	body.add_child(_make_notice(
		"无损编辑保护：将保存轻量非破坏性编辑配方 (.json)，绝不改写原始高斯源文件。已软删除点、场景物体变换、包裹体、调色与比例尺均完整保留。" if _is_zh()
		else "Non-destructive workflow: saves a lightweight recipe (.json) without touching the original source file."
	))

	var lbl := Label.new()
	lbl.text = _t("editor.modals.overwriteSelectLabel", "选择要包含的场景物体：")
	lbl.add_theme_font_size_override("font_size", 11)
	body.add_child(lbl)

	var chks: Array[Dictionary] = []
	var box := PanelContainer.new()
	box.add_theme_stylebox_override("panel", ThemeManager.make_box(ThemeManager.COL_SURFACE_SUB, ThemeManager.COL_BORDER, 1, 8, 8, 6))
	var lv := VBoxContainer.new(); lv.add_theme_constant_override("separation", 4)
	box.add_child(lv)
	for obj in objects:
		var cb := CheckBox.new()
		cb.text = "%s (%d pts)" % [String(obj.get("name", "Object")), int(obj.get("count", 0))]
		cb.button_pressed = bool(obj.get("visible", true))
		lv.add_child(cb)
		chks.append({"id": int(obj.get("id", 0)), "cb": cb})
	body.add_child(box)

	var btn_cancel := Button.new(); btn_cancel.text = _t("common.cancel", "取消"); btn_cancel.pressed.connect(close_modal)
	var btn_ok := Button.new(); btn_ok.text = _t("editor.modals.overwriteConfirm", "保存无损配方…")
	ThemeManager.style_primary_pill(btn_ok, false)
	btn_ok.pressed.connect(func():
		var ids := PackedInt32Array()
		for item in chks:
			if (item["cb"] as CheckBox).button_pressed: ids.append(int(item["id"]))
		close_modal()
		overwrite_save_confirmed.emit(ids)
	)
	foot.add_child(btn_cancel); foot.add_child(btn_ok)

# 3. Save As Export Modal (Ctrl+Shift+S)
func open_save_as(sh_degree: int) -> void:
	var m := _open_card(_t("editor.modals.saveAsTitle", "另存为（直接导出到指定文件）"), 490)
	var body: VBoxContainer = m["body"]
	var foot: HBoxContainer = m["foot"]

	var ml := Label.new(); ml.text = _t("editor.modals.saveAsModeLabel", "多物体导出模式（已自动剔除软删除点）："); ml.add_theme_font_size_override("font_size", 11)
	body.add_child(ml)
	var mode_opt := StudioDropdown.new()
	mode_opt.pill_radius = 8
	mode_opt.control_font_size = 12
	mode_opt.row_height = 30
	mode_opt.custom_minimum_size = Vector2(0, 32)
	mode_opt.set_popup_layer(self)
	mode_opt.tooltip_text = "选择将所有物体合并为单个文件，或按场景物体/分组批量分别导出" if _is_zh() else "Export merged into one file, or split per object / per group"
	for s in ([_t("editor.modals.saveAsMerged", "全部合并导出（输出单个文件）"), _t("editor.modals.saveAsPerObject", "按物体分开导出"), _t("editor.modals.saveAsPerGroup", "按组导出")]):
		mode_opt.add_item(s)
	body.add_child(mode_opt)

	var fl := Label.new(); fl.text = _t("editor.modals.saveAsFormatLabel", "目标编码格式："); fl.add_theme_font_size_override("font_size", 11)
	body.add_child(fl)
	var fmt_opt := StudioDropdown.new()
	fmt_opt.pill_radius = 8
	fmt_opt.control_font_size = 12
	fmt_opt.row_height = 30
	fmt_opt.custom_minimum_size = Vector2(0, 32)
	fmt_opt.set_popup_layer(self)
	var fmts := [".ply", ".spz", ".json"]
	fmt_opt.add_item(_t("editor.modals.fmtPly", "标准 PLY（无损保留球谐属性）"))
	fmt_opt.add_item(_t("editor.modals.fmtSpz", "SPZ（Niantic 轻量跨平台压缩）"))
	fmt_opt.add_item("非破坏性编辑配方 (.json)" if _is_zh() else "Non-Destructive Recipe (.json)")
	fmt_opt.tooltip_text = "选择导出格式：PLY 通用无损，SPZ 高压缩比，JSON 为轻量非破坏性配方" if _is_zh() else "Choose output format (.ply, .spz, or lightweight .json recipe)"
	body.add_child(fmt_opt)

	var sh_row := HBoxContainer.new()
	sh_row.add_theme_constant_override("separation", 8)
	var sh_lbl := Label.new()
	sh_lbl.text = "导出球谐阶数 (SH):" if _is_zh() else "Export SH Degree:"
	sh_lbl.add_theme_font_size_override("font_size", 11)
	sh_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sh_opt := StudioDropdown.new()
	sh_opt.pill_radius = 8
	sh_opt.control_font_size = 12
	sh_opt.row_height = 30
	sh_opt.custom_minimum_size = Vector2(220, 30)
	sh_opt.set_popup_layer(self)
	sh_opt.tooltip_text = "降低球谐阶数可显著减小导出体积；SH0 仅保留基础漫反射颜色，SH3 保留完整高光反射" if _is_zh() else "Cap exported SH degree (SH0 = smallest diffuse-only, SH3 = full view-dependent sheen)"
	sh_opt.add_item("SH 0 (仅基础漫反射 · 体积最小)" if _is_zh() else "SH 0 (Diffuse only · Smallest)")
	sh_opt.add_item("SH 1 (轻度视角高光)" if _is_zh() else "SH 1 (Light view sheen)")
	sh_opt.add_item("SH 2 (均衡反射)" if _is_zh() else "SH 2 (Balanced reflections)")
	sh_opt.add_item("SH 3 (完整高光 · 最高保真)" if _is_zh() else "SH 3 (Full specular fidelity)")
	sh_opt.selected = clampi(sh_degree, 0, 3)
	sh_row.add_child(sh_lbl)
	sh_row.add_child(sh_opt)
	body.add_child(sh_row)

	var chk_grade := CheckBox.new()
	chk_grade.text = "烘焙当前专业调色与 3D LUT 至导出点云" if _is_zh() else "Bake live Camera Raw color grading & 3D LUT"
	chk_grade.tooltip_text = "将实时调色面板的曝光、色阶、曲线、HSL 与 3D LUT 永久烘焙写入导出的高斯颜色中" if _is_zh() else "Permanently bake active Color Grade & 3D LUT into exported Gaussian colors"
	chk_grade.button_pressed = true
	body.add_child(chk_grade)

	body.add_child(_make_notice(
		"防丢失容错保护：采用原子临时文件写入并严格保护原始源文件不被覆盖。导出成品版权 100% 归创作者所有。" if _is_zh()
		else "Atomic safe write protects the original source asset. 100% creator ownership guaranteed.",
		false, true
	))

	var btn_cancel := Button.new(); btn_cancel.text = _t("common.close", "关闭"); btn_cancel.pressed.connect(close_modal)
	var btn_ok := Button.new(); btn_ok.text = _t("editor.modals.saveAsConfirm", "选择路径并导出…")
	ThemeManager.style_primary_pill(btn_ok, true)
	btn_ok.pressed.connect(func():
		var modes := ["merged", "per-object", "per-group"]
		var sel_mode: String = modes[mode_opt.selected]
		var sel_fmt: String = fmts[fmt_opt.selected]
		var bake := chk_grade.button_pressed
		selected_export_sh_degree = clampi(sh_opt.selected, 0, 3)
		close_modal()
		save_as_confirmed.emit(sel_mode, sel_fmt, bake)
	)
	foot.add_child(btn_cancel); foot.add_child(btn_ok)

# 4. Shortcuts Cheat Sheet Modal
func open_shortcuts() -> void:
	var m := _open_card(_t("editor.shortcuts.title", "快捷键一览表"), 640)
	var body: VBoxContainer = m["body"]
	var foot: HBoxContainer = m["foot"]

	var rows := [
		[_t("editor.shortcuts.gizmo", "移动 / 旋转 / 缩放轴"), "W / E / R"],
		[_t("editor.shortcuts.spaceBounds", "局部世界空间 / 边界中心"), "X / Z"],
		[_t("editor.shortcuts.undoRedo", "撤回 / 重做"), "Ctrl+Z / Ctrl+Shift+Z"],
		[_t("editor.shortcuts.softDelete", "软删除选中点"), "Delete / Backspace"],
		[_t("editor.shortcuts.boolMods", "临时加选 / 减选 / 交集"), "Ctrl / Alt / Ctrl+Alt"],
		[_t("editor.shortcuts.basicTools", "浏览 / 套索 / 画笔 / 框选 / 多边形 / 椭圆"), "1 / 2 / 3 / 4 / 5 / 6"],
		[_t("editor.shortcuts.brushRadius", "画笔半径缩小 / 放大"), "[ / ]"],
		[_t("editor.shortcuts.filterTools", "吸管 / 透明 / 尺寸 / 语义 / 悬浮"), "Y / O / K / M / F"],
		[_t("editor.shortcuts.alignTools", "自对齐 / 垂线 / 平面摆正"), "A / U / L"],
		[_t("editor.shortcuts.measureTools", "智能测量笔 / 比例尺校准"), "T / Shift+T"],
		[_t("editor.shortcuts.ctrlDragTools", "语义分割 / 平面补洞框选"), "Shift + 左键拖拽"],
		[_t("editor.shortcuts.displayMode", "循环切换显示模式"), "Tab"],
		[_t("editor.shortcuts.cameraMode", "切换轨道 / 漫游相机"), "V (WASD+QE)"],
		[_t("editor.shortcuts.colorPanel", "开关专业调色面板"), "C"],
		[_t("editor.shortcuts.compareColor", "按住看原图 / 分屏对比"), "\\ / Shift+\\"],
		[_t("editor.shortcuts.visibility", "隔离 / 隐藏 / 全部显示"), "Shift+I / H / Alt+H"],
		[_t("editor.shortcuts.selOps", "全选 / 取消 / 反选"), "Ctrl+A / Ctrl+D / Ctrl+I"],
		[_t("editor.shortcuts.splitDup", "分割独立对象 / 复制副本"), "P / Shift+D"],
		[_t("editor.shortcuts.viewHelpers", "网格 / 边角框 / 透视正交 / 对焦"), "G / B / N / Space"],
		[_t("editor.shortcuts.exportView", "导出当前视图高清图片"), "F12"],
		[_t("editor.shortcuts.saveOps", "覆盖保存 / 另存为导出"), "Ctrl+S / Ctrl+Shift+S"],
		["平面补洞 / 9级退出取消", "J / Esc"],
	]
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 18)
	grid.add_theme_constant_override("v_separation", 6)
	for r in rows:
		var cell := HBoxContainer.new()
		cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var l := Label.new(); l.text = r[0]; l.size_flags_horizontal = Control.SIZE_EXPAND_FILL; l.add_theme_font_size_override("font_size", 11)
		var kp := PanelContainer.new()
		kp.add_theme_stylebox_override("panel", ThemeManager.make_box(Color(1, 1, 1, 0.08), Color(1, 1, 1, 0.14), 1, 4, 6, 1))
		var kl := Label.new(); kl.text = r[1]; kl.add_theme_font_size_override("font_size", 10); kl.add_theme_color_override("font_color", Color("#fdba74"))
		kp.add_child(kl)
		cell.add_child(l); cell.add_child(kp)
		grid.add_child(cell)
	body.add_child(grid)

	var ok := Button.new(); ok.text = _t("editor.banners.gotIt", "知道了"); ThemeManager.style_save_overwrite_pill(ok); ok.pressed.connect(close_modal)
	foot.add_child(ok)

# 5. Open-Source Credits & About Modal
func open_credits() -> void:
	var m := _open_card(_t("editor.credits.title", "开源鸣谢与关于 · Splat Convert Studio V2.0"), 600)
	var body: VBoxContainer = m["body"]
	var foot: HBoxContainer = m["foot"]

	body.add_child(_make_notice(
		"创作者归属保证（Apache License 2.0）：\n你用本软件编辑、压缩或封装导出的任何 .ply / .sog / .spz / .exe / .apk 成品，其版权与商业分发权 100% 归你所有，本软件不主张任何权利，无需开源你的业务资产。" if _is_zh()
		else "Creator Ownership Guarantee (Apache 2.0): All assets you edit or export remain 100% yours with full commercial rights.",
		false, true
	))

	var credits := [
		["Godot Engine 4.6 & godot-cpp (MIT)", "原生跨平台 Vulkan Forward+ / Mobile 渲染底座与 GDExtension C++20 桥接"],
		["PocketSplat (MIT · Artem Shamsuarov)", "直接移植 Vulkan Compute Ballot/Mask 双后端 GPU 基数排序、256 点分块粗剔除、定向椭圆片元与外接单三角形光栅化"],
		["SuperSplat / PlayCanvas Engine (MIT)", "GPU 仅选可见散射、Overdraw 过绘制热力图、Hi-Z 时序遮挡剔除与 SOG v2 色卡格式规范"],
		["ReSplat Editor (CC BY 4.0 · Re祁)", "非破坏性编辑器交互美学、轮廓环模式与 v4 配方兼容规范"],
		["ONNX Runtime DirectML (MIT) · Meta SAM 2 (Apache-2.0) · LaMa", "本地跨显卡 GPU AI 语义分割与平面智能补洞推理"],
		["Lucide Icons (ISC)", "单色矢量图标视觉设计语言"],
	]
	for c in credits:
		var card := PanelContainer.new()
		card.add_theme_stylebox_override("panel", ThemeManager.make_box(ThemeManager.COL_SURFACE_SUB, ThemeManager.COL_BORDER, 1, 8, 10, 7))
		var cv := VBoxContainer.new(); cv.add_theme_constant_override("separation", 2)
		var t1 := Label.new(); t1.text = c[0]; t1.add_theme_font_size_override("font_size", 11); t1.add_theme_color_override("font_color", Color("#fdba74"))
		var t2 := Label.new(); t2.text = c[1]; t2.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; t2.add_theme_font_size_override("font_size", 10); t2.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
		cv.add_child(t1); cv.add_child(t2)
		card.add_child(cv)
		body.add_child(card)

	var ok := Button.new(); ok.text = _t("editor.banners.gotIt", "知道了"); ThemeManager.style_save_overwrite_pill(ok); ok.pressed.connect(close_modal)
	foot.add_child(ok)

# 6. Emergency Safe Mode Recovery Modal
func open_safe_mode_alert(reason: String, snap: Dictionary) -> void:
	var m := _open_card(_t("editor.modals.crashTitle", "性能不足自动节能保护"), 480)
	var body: VBoxContainer = m["body"]
	var foot: HBoxContainer = m["foot"]

	body.add_child(_make_notice(
		"检测到渲染负载过高或显存压力，已自动切换至「硬件中心点 + SH0」节能安全模式。\n已临时冻结智能筛选、专业调色及高耗能显示模式，仅保留基础选区、软删、包裹体与保存功能；您的全部历史记录已完整保留。" if _is_zh()
		else "High render load detected. Switched to hardware POINT_LIST + SH0 Safe Mode. Basic selection, delete, undo, and save remain active.",
		true
	))
	var pre := Label.new()
	pre.text = "Reason: %s\nFPS: %.1f | Frame: %.1f ms | VRAM: %.0f MB | Visible: %d" % [
		reason, float(snap.get("fps", 0.0)), float(snap.get("frame_ms", 0.0)),
		float(snap.get("vram_gaussian_mb", 0.0)), int(snap.get("visible_points", 0))
	]
	pre.add_theme_font_size_override("font_size", 10)
	pre.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
	body.add_child(pre)

	var ok := Button.new(); ok.text = _t("editor.modals.crashContinue", "以中心模式继续编辑"); ThemeManager.style_primary_pill(ok, false); ok.pressed.connect(close_modal)
	foot.add_child(ok)

# 7. Exit 3D Editor -> Save Project & Return to Main Workbench Modal
func open_exit_to_workbench_modal(has_asset: bool, asset_name: String, counts: Dictionary, history_steps: int, has_unsaved: bool) -> void:
	var title := ("退出编辑 · 保存当前工程" if has_asset else "返回主工作台") if _is_zh() else ("Save Project & Return to Workbench" if has_asset else "Return to Main Workbench")
	var m := _open_card(title, 540 if has_asset else 440)
	var body: VBoxContainer = m["body"]
	var foot: HBoxContainer = m["foot"]

	if has_asset:
		var total_n := int(counts.get("total", 0))
		var del_n := int(counts.get("deleted", 0))
		var act_n := maxi(0, total_n - del_n)
		var state_note := (
			"当前工程「%s」共有 %d 个有效高斯点（已软删 %d 点，历史步数 %d）。\n退出全屏 3D 编辑后将返回主工作台界面，不会关闭整个软件；请选择如何保存当前工程：" % [asset_name, act_n, del_n, history_steps]
			if _is_zh()
			else "Project \"%s\" has %d active splats (%d deleted, %d history steps).\nClosing 3D Editor returns to the Main Workbench without terminating the app. Choose how to save:" % [asset_name, act_n, del_n, history_steps]
		)
		body.add_child(_make_notice(state_note, has_unsaved, not has_unsaved))

		var tip := Label.new()
		tip.text = (
			"· 覆盖保存配方：输出轻量非破坏性 .recipe.json（不改写原文件），保存后自动返回工作台。\n· 另存为 / 导出：将清洗与调色结果导出为 PLY / SPZ / JSON，完成后自动返回工作台。"
			if _is_zh()
			else "· Save Recipe: writes a lightweight non-destructive .recipe.json then returns to Workbench.\n· Save As / Export: exports PLY / SPZ / JSON then returns to Workbench."
		)
		tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		tip.add_theme_font_size_override("font_size", 11)
		tip.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
		body.add_child(tip)

		var btn_cancel := Button.new()
		btn_cancel.text = _t("common.cancel", "取消")
		btn_cancel.pressed.connect(func():
			close_modal()
			exit_workbench_choice.emit("cancel")
		)

		var btn_discard := Button.new()
		btn_discard.text = "不保存直接返回" if _is_zh() else "Discard & Return"
		ThemeManager.style_ctx_btn(btn_discard, false, 7, 11, 5)
		btn_discard.pressed.connect(func():
			close_modal()
			exit_workbench_choice.emit("discard")
		)

		var btn_save_as := Button.new()
		btn_save_as.text = "另存为 / 导出" if _is_zh() else "Save As / Export"
		ThemeManager.style_primary_pill(btn_save_as, false)
		btn_save_as.pressed.connect(func():
			close_modal()
			exit_workbench_choice.emit("save_as")
		)

		var btn_save_recipe := Button.new()
		btn_save_recipe.text = "保存配方并返回" if _is_zh() else "Save Recipe & Return"
		ThemeManager.style_save_overwrite_pill(btn_save_recipe)
		btn_save_recipe.pressed.connect(func():
			close_modal()
			exit_workbench_choice.emit("save_recipe")
		)

		foot.add_child(btn_cancel)
		foot.add_child(btn_discard)
		foot.add_child(btn_save_as)
		foot.add_child(btn_save_recipe)
	else:
		body.add_child(_make_notice(
			"当前 3D 编辑器尚未加载模型。确认退出全屏编辑并返回主工作台界面吗？（如需彻底关闭软件，请在主工作台点击右上角关闭按钮）" if _is_zh()
			else "No asset is loaded. Exit fullscreen 3D Editor and return to Main Workbench?",
			false, true
		))
		var btn_cancel := Button.new()
		btn_cancel.text = _t("common.cancel", "取消")
		btn_cancel.pressed.connect(func():
			close_modal()
			exit_workbench_choice.emit("cancel")
		)
		var btn_ret := Button.new()
		btn_ret.text = "返回主工作台" if _is_zh() else "Return to Workbench"
		ThemeManager.style_save_overwrite_pill(btn_ret)
		btn_ret.pressed.connect(func():
			close_modal()
			exit_workbench_choice.emit("discard")
		)
		foot.add_child(btn_cancel)
		foot.add_child(btn_ret)
