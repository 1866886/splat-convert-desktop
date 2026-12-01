class_name WorkbenchModals
extends CanvasLayer

## Pure-view overlay layer hosting:
## - All 11 styled modals (Inspect, Preferences, UpdateCenter, JobsQueue, ResourceWarning,
##   OverwriteConfirm, FailureDiagnostic, Licenses [开源协议：待定], StarCelebration, NewProject, SafeCancel)
## - BeginnerTipPopup (352xauto, non-focus-stealing, 500ms configurable delay, 8-region toggles)
## - ToastPill (with optional clickable Undo button & cumulative remove counter)
## - Styled ContextMenuPopup (AssetRow, OutputButton, Language dropdown)
## - FullWindowDropOverlay

signal modal_closed(modal_type: String)
signal prefs_saved(prefs: Dictionary)
signal update_check_clicked(channel: String)
signal update_install_clicked(component_id: String)
signal engine_rollback_clicked()
signal job_resume_clicked(job_id: String)
signal resource_warning_decided(proceed: bool)
signal overwrite_decided(proceed: bool)
signal fail_open_logs_clicked()
signal fail_retry_clicked(unit_id: String)
signal deep_inspect_clicked(asset_id: String)
signal star_open_github_clicked(url: String)
signal new_project_submitted(name: String, member_ids: Array, open_3d: bool)

const TIPS := {
	"preset": ["三档快捷预设（与参数互斥）", "一键配置", "均衡 = splat-transform 官方默认（SH 迭代 10 · 色差目标 5 · WebP 引擎默认）；快速 / 高质在此基础上降低 / 提高编码投入。三档都保留 100% 点数，体积交给「保留点数 / 体积上限」。", "高质：SH 迭代 20 · 色差 3 · WebP 9，反光过渡更准，编码耗时约 2–3 倍。", "快速：SH 迭代 3 · 色差 8 · WebP 0 · 均匀抽稀，适合预览，体积略大。", "日常选「均衡」；编码线程默认取本机 CPU 线程的 80%。"],
	"format": ["导出格式", "核心设置", "决定输出文件能在什么软件/网页中打开以及最终体积。", "SOG / HTML 压缩率最高（缩小 10–20 倍）；SPZ 适合轻量跨平台存储。", "标准 PLY 体积最大但兼容性最广，适合导入编辑器继续精修。", "网页发布选 SOG，发给别人直接看选 HTML，留底编辑选 PLY。"],
	"keep": ["保留点数比例（抽稀减面）", "瘦身核心", "智能合并冗余高斯点缩小场景规模，让手机与网页流畅加载。", "100% 完整保留所有点，画质最原汁原味但体积和显存占用大。", "调低（如 45%–75%）显著瘦身提速，配合自适应抽稀可保护主体边缘。", "超过 200 万点的场景建议降到 50%–75% 并开启自适应抽稀。"],
	"adaptive": ["自适应抽稀（--decimate-adaptive）", "3.12 新增", "按局部视觉误差决定删点位置，避免均匀删点毁掉天空或细节。", "开启后对混合尺度场景（室外/天空+近景）画质明显更好。", "关闭（均匀抽稀）速度稍快且内存占用更低。", "保留点数低于 100% 时建议开启。"],
	"iterations": ["球谐压缩迭代（--sh-iterations）", "SOG 专属", "SH 调色板 K-Means 聚类的迭代次数，决定反光与视角变色细节的收敛程度。", "调高（15–25）反光过渡更细腻，但编码时间线性增加。", "调低（3–6）编码极快，适合快速预览。", "快速 3，均衡 10（官方默认），高质 20；超过 20 收益很小。"],
	"effort": ["WebP 打包强度（--webp-effort · -1 默认 / 0–9）", "SOG 专属", "SOG 用无损 WebP 存储属性纹理，此项只影响体积与耗时，不影响画质。", "9 体积最小、CPU 打包最慢。", "0 打包最快、体积略大；-1 = libwebp 无损默认（约等于 6）。", "快速 0，均衡默认，高质 9。"],
	"workers": ["编码线程数（--max-workers）", "性能", "同时用于 SOG 纹理编码的线程数，上限 = 本机检测到的 CPU 线程数。", "越多越快，但内存峰值同步升高（每线程约数百 MB）。", "调小更省内存；0 = 串行最稳。", "默认取 CPU 线程的 80%，给系统和其他程序留余量。"],
	"colorErr": ["SH 色差目标（--sh-color-error）", "SOG 专属", "球谐调色板允许引入的最大可见色差（8 位色阶），引擎据此自动决定调色板大小。", "调高（8–12）调色板更小、体积更小、编码更快，反光可能出现轻微色带。", "调低（2–3）反光更准，体积与耗时增加。", "官方默认 5；高质 3，快速 8。"],
	"sh": ["球谐阶数上限（SH Bands）", "体积优化", "控制随视角变化的光泽反光数据，高阶 SH 常占文件一半以上体积。", "默认关闭即跟随源文件原始 SH；开启并设 3 阶保留完整反光。", "降到 0 阶（仅基础色）或 1 阶，文件直接减半。", "日常留空跟随原始即可；仅在移动端极限控体积时手动开启。"],
	"floaters": ["去除空中飞点（--filter-floaters）", "批量预处理", "利用 GPU 体素化自动清除漂浮在空中的零散噪点与雾团。", "勾选后画面更干净且顺带缩小体积。", "不勾选则保留全部原始点云；已在 3D 清洗过的文件建议跳过。", "批量导入几十个未清洗扫描件时很有用。"],
	"estOutput": ["预估输出体积", "实时估算", "根据输入文件头读取的真实点数、目标格式、保留比例与球谐阶数实时推算。", "帮助你不用实际跑完就能预判最终体积与瘦身幅度。", "实际体积受场景纹理复杂度影响，结果仅供参考区间。", "拖动保留点数或切换预设即可即时观察体积变化。"],
	"engine": ["版本与更新中心", "统一更新", "软件本体、转换引擎与发布运行壳模板在同一页面检查与更新。", "线路自动测速：中文界面优先国内镜像，失败自动切换；全部 SHA 校验、原子替换。", "任何组件更新异常都可一键恢复内置版本。", "点击左上角版本号打开更新中心。"],
	"preview3d": ["资产编辑 / 场景编排（全屏 3D 视口）", "单窗直达", "点击全屏切入 Godot 4 + Vulkan 3DGS 工作区：「资产编辑」负责静态精修与可烘焙效果（导出 PLY/SOG 所见即所得），「场景编排」单向继承静态资产并配置动态光照/交互（导出 EXE/APK 呈现）。", "非破坏性配方自动回写工作台并点亮素材状态徽章。", "返回工作台后按渠道选择标准静态导出或独立封装 EXE/APK。", "选中素材后点击即可进入全屏 3D 创作。"],
	"advTargetCap": ["目标体积硬上限 (MB)", "自动达标", "为 SOG / HTML 输出设定体积红线，超标时自动拉高 WebP 强度并下调保留点数重试。", "严格控制线上发布包体大小，避免超出平台限制（最多 3 轮试算）。", "关闭仅按当前参数编码一次，速度最快。", "移动端分享可设 15–80 MB，桌面归档保持关闭。"],
	"advMinKeep": ["自动达标最低保留点数 %", "保底画质", "启用目标体积硬上限时，允许自动抽稀降到的最低保留比例。", "调高可防止过度压缩导致模型模糊。", "调低可赋予自动达标更大的瘦身空间。", "默认 20% 兼顾达标率与可辨认度。"],
	"advSogVer": ["SOG 封装版本 (v3 / v2)", "SOG 编码", "选择 SuperSplat SOG 容器协议版本。", "v3 采用改进的四元数与透明度量化，画质更稳且体积更小。", "v2 仅用于兼容极老版本网页播放器。", "无特殊兼容要求请保持默认 v3。"],
	"advSpzVer": ["SPZ 压缩版本 (v4 / v3)", "SPZ 编码", "选择 Niantic/Adobe SPZ 格式协议版本。", "v4 压缩效率更高并支持新版解码器。", "v3 兼容旧版 SPZ 生态插件。", "默认选择 v4。"],
	"advPlyLogit": ["PLY 兼容 Logit 透明度", "格式兼容", "导出标准 PLY 时按经典 3DGS Logit 空间存储 opacity 字段。", "开启后确保与传统 3DGS / SuperSplat / Blender 插件兼容。", "关闭按引擎默认方式输出。", "需要跨软件编辑时建议按需开启。"],
	"advHtmlUnbundled": ["分离式 HTML 输出", "网页部署", "将网页播放器脚本与高斯数据分离输出，而非打包进单个 HTML 文件。", "适合部署到静态网站服务器并利用浏览器缓存。", "关闭（单文件）更适合直接发微信/邮件离线打开。", "单发预览请保持关闭，网站部署可开启。"],
	"voxel": ["体素分辨率（Voxel Size）", "Voxel 专属", "导出游戏引擎碰撞体素时，每个小方块的边长（单位：米）。", "数值越大（0.1–0.2）网格越粗、体积小、速度快。", "数值越小（0.03–0.05）贴合家具墙面更精细，但更耗显存。", "室内用 0.05，室外大场景用 0.1。"],
	"opacity": ["体素透明度阈值", "Voxel 专属", "决定多实心的点云才会被算作碰撞障碍物。", "调高可过滤空气薄雾，避免角色撞上空气墙。", "调低保留更多细小半透明结构。", "默认 0.1 适用绝大多数场景。"],
}

const CAPABILITIES := [
	["--morton-order", "transform", "implemented", "莫顿码空间重排", "压缩格式自动启用，提升缓存命中与压缩率", []],
	["--filter-nan", "filter", "implemented", "清理无效点 (NaN/Inf)", "后台默认静默清理损坏点", []],
	["--filter-harmonics", "filter", "implemented", "球谐阶数上限 (0–4)", "裁剪高于指定阶数的球谐系数（默认跟随原始）", []],
	["--filter-floaters", "filter", "implemented", "GPU 去除空中飞点", "通过 GPU 体素化清除飘浮噪点", []],
	["--decimate", "decimate", "implemented", "均匀抽稀", "全局均匀合并简化点数", []],
	["--decimate-adaptive", "decimate", "implemented", "自适应误差抽稀", "按局部误差分配简化，保护天空与细节", []],
	["--sh-iterations", "sog", "implemented", "SH 聚类迭代次数", "球谐调色板 K-Means 迭代次数 (1..100)", [".sog", ".html"]],
	["--sh-color-error", "sog", "implemented", "SH 视觉色差目标", "按 8-bit 视觉色差自动确定最小调色板", [".sog", ".html"]],
	["--sh-palette-size", "sog", "implemented", "固定 SH 调色板大小", "显式指定调色板条目数 (0 为自动)", [".sog", ".html"]],
	["--sog-version", "sog", "implemented", "SOG 格式版本", "v3 支持 4 阶 SH 与 blind 数据；v2 兼容旧查看器", [".sog", ".html"]],
	["--webp-effort", "sog", "implemented", "WebP 无损打包强度", "无损 WebP 压缩耗时/体积权衡 (-1..9)", [".sog", ".html"]],
	["--unbundled", "html", "implemented", "分离式 HTML 输出", "将 CSS/JS/SOG 拆分为独立文件", [".html"]],
	["--spz-version", "spz", "implemented", "SPZ 格式版本", "指定输出的 Niantic SPZ 版本 (v3/v4)", [".spz"]],
	["--ply-logit-opacity", "ply", "implemented", "PLY Logit 透明度", "将抽稀后线性透明度钳制回标准 logit", [".ply"]],
	["--voxel-size", "voxel", "implemented", "体素分辨率 (m)", "碰撞体素方块边长 (0.005..2.0)", [".voxel.zip"]],
	["--voxel-opacity", "voxel", "implemented", "体素透明度阈值", "判定为实心障碍物的最小透明度", [".voxel.zip"]],
	["--gpu / --gpu-backend", "gpu", "implemented", "计算设备与后端", "自动 / Vulkan（推荐绕过 D3D12 异常）/ 纯 CPU", []],
	["--max-workers", "gpu", "implemented", "编码线程数", "并行编码线程数 (0=串行, 1..64)", []],
	["--info / --stats", "diagnostics", "implemented", "深层体检与统计", "输出完整结构元数据与每列直方图统计", []],
	[".mjs generator", "security", "not-supported-with-reason", "JS 程序化生成脚本", "安全门控：默认禁用未授权本地脚本执行，防止恶意代码", []],
	["Remote URL Input", "security", "not-supported-with-reason", "远程 URL 输入", "安全门控：默认严格离线模式，禁用未授权网络输入", []],
	["--camera-track / .webp", "render", "pending", "离线相机动画渲染", "将在后续渲染工作流迭代开放独立 UI", []],
]

var _theme: WorkbenchTheme
var current_modal: String = ""

# Modal Scrim + Box
var _scrim: ColorRect
var _center: CenterContainer
var _modal_box: PanelContainer
var _modal_vbox: VBoxContainer

# BeginnerTipPopup (non-focus)
var _tip_pop: PanelContainer
var _tip_title: Label
var _tip_tag: WorkbenchAtoms.WbBadge
var _tip_summary: Label
var _tip_card: PanelContainer
var _tip_up: Label
var _tip_down: Label
var _tip_rec: Label
var _tip_timer: Timer
var _pending_tip_key: String = ""
var _pending_tip_anchor: Control = null

# Toast Pill
var _toast_box: PanelContainer
var _toast_lbl: Label
var _toast_act_btn: Button
var _toast_timer: Timer
var _toast_cb: Callable

# Context Menu Popup
var _ctx_scrim: Control
var _ctx_panel: PanelContainer
var _ctx_vbox: VBoxContainer

# Full-Window Drop Overlay
class _DashedDropFrame extends Control:
	var fill_color: Color = Color(0.055, 0.184, 0.184, 0.92)
	var dash_color: Color = Color("#2DD4BF")
	var corner_radius: float = 18.0

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		size_flags_vertical = Control.SIZE_EXPAND_FILL

	func _draw() -> void:
		if size.x < 8.0 or size.y < 8.0:
			return
		var sb := StyleBoxFlat.new()
		sb.bg_color = fill_color
		sb.set_corner_radius_all(int(corner_radius))
		sb.corner_detail = 12
		sb.anti_aliasing = true
		draw_style_box(sb, Rect2(Vector2.ZERO, size))

		# Crisp dashed rounded-rectangle perimeter matching Fig 4 1:1
		var inset := 2.0
		var r := minf(corner_radius, minf(size.x, size.y) * 0.45)
		var x0 := inset
		var y0 := inset
		var x1 := size.x - inset
		var y1 := size.y - inset
		var pts := PackedVector2Array()
		var segs := 10
		# Top-left -> Top-right -> Bottom-right -> Bottom-left
		for i in range(segs + 1):
			var ang := PI + float(i) * (PI * 0.5) / float(segs)
			pts.append(Vector2(x0 + r + cos(ang) * r, y0 + r + sin(ang) * r))
		for i in range(segs + 1):
			var ang := -PI * 0.5 + float(i) * (PI * 0.5) / float(segs)
			pts.append(Vector2(x1 - r + cos(ang) * r, y0 + r + sin(ang) * r))
		for i in range(segs + 1):
			var ang := 0.0 + float(i) * (PI * 0.5) / float(segs)
			pts.append(Vector2(x1 - r + cos(ang) * r, y1 - r + sin(ang) * r))
		for i in range(segs + 1):
			var ang := PI * 0.5 + float(i) * (PI * 0.5) / float(segs)
			pts.append(Vector2(x0 + r + cos(ang) * r, y1 - r + sin(ang) * r))
		pts.append(pts[0])

		var dash_len := 10.0
		var gap_len := 7.0
		var period := dash_len + gap_len
		var dist_acc := 0.0
		for i in range(pts.size() - 1):
			var a := pts[i]
			var b := pts[i + 1]
			var seg_len := a.distance_to(b)
			if seg_len < 0.001:
				continue
			var dir := (b - a) / seg_len
			var pos := 0.0
			while pos < seg_len:
				var phase := fmod(dist_acc + pos, period)
				if phase < dash_len:
					var step := minf(dash_len - phase, seg_len - pos)
					draw_line(a + dir * pos, a + dir * (pos + step), dash_color, 2.0, true)
					pos += step
				else:
					var step := minf(period - phase, seg_len - pos)
					pos += step
			dist_acc += seg_len

var _drop_overlay: ColorRect
var _drop_box: _DashedDropFrame
var _drop_ic: TextureRect
var _drop_t1: Label
var _drop_t2: Label

# State references for dynamic modal updates
var _inspect_deep_pre: TextEdit = null
var _inspect_compat_card: Control = null
var _inspect_deep_btn: Button = null
var _upd_state: Dictionary = {
	"app": {"name": "Splat Convert Studio", "cur": "2.0.0", "latest": "", "st": "idle", "pct": 0.0, "size": "86 MB"},
	"eng": {"name": "转换引擎 · @playcanvas/splat-transform", "cur": "3.12.0", "bundled": "3.12.0", "latest": "", "st": "idle", "pct": 0.0, "size": "13 MB"},
	"tpl": {"name": "发布运行壳模板 · Windows EXE / Android APK", "cur": "2.0.0", "latest": "", "st": "idle", "pct": 0.0, "size": "70 MB"},
}
var _upd_auto: bool = true
var _upd_channel: String = "stable"
var _upd_last: String = ""
var _upd_logs: Array[String] = []
var _selected_job_id: String = ""

func _init() -> void:
	layer = 100

func _ready() -> void:
	_build_drop_overlay()
	_build_tip_popup()
	_build_ctx_menu()
	_build_modal_layer()
	_build_toast()
	if _theme != null:
		apply_theme(_theme)

func _build_drop_overlay() -> void:
	_drop_overlay = ColorRect.new()
	_drop_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_drop_overlay.visible = false
	_drop_overlay.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton and ev.pressed:
			hide_drop_overlay()
	)
	add_child(_drop_overlay)

	var m := MarginContainer.new()
	m.set_anchors_preset(Control.PRESET_FULL_RECT)
	m.add_theme_constant_override("margin_left", 28)
	m.add_theme_constant_override("margin_right", 28)
	m.add_theme_constant_override("margin_top", 28)
	m.add_theme_constant_override("margin_bottom", 28)
	m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_drop_overlay.add_child(m)

	_drop_box = _DashedDropFrame.new()
	m.add_child(_drop_box)

	var vb := VBoxContainer.new()
	vb.set_anchors_preset(Control.PRESET_FULL_RECT)
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", 10)
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_drop_box.add_child(vb)

	_drop_ic = TextureRect.new()
	_drop_ic.custom_minimum_size = Vector2(48, 48)
	_drop_ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_drop_ic.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	vb.add_child(_drop_ic)

	_drop_t1 = Label.new()
	_drop_t1.text = "松开鼠标，添加到「素材与工程」队列顶部"
	_drop_t1.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(_drop_t1)

	_drop_t2 = Label.new()
	_drop_t2.text = "支持 .ply · .sog · .spz · .splat · .ksplat · .glb · .lcc，支持重复导入为独立条目"
	_drop_t2.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(_drop_t2)

func _build_tip_popup() -> void:
	_tip_pop = PanelContainer.new()
	_tip_pop.visible = false
	_tip_pop.custom_minimum_size = Vector2(352, 0)
	_tip_pop.size = Vector2(352, 160)
	_tip_pop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_tip_pop)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 7)
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tip_pop.add_child(vb)

	var hd := HBoxContainer.new()
	hd.add_theme_constant_override("separation", 8)
	vb.add_child(hd)
	_tip_title = Label.new()
	_tip_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tip_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hd.add_child(_tip_title)
	_tip_tag = WorkbenchAtoms.WbBadge.new("", "acc", false, true)
	hd.add_child(_tip_tag)

	_tip_summary = Label.new()
	_tip_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(_tip_summary)

	_tip_card = PanelContainer.new()
	var cvb := VBoxContainer.new()
	cvb.add_theme_constant_override("separation", 4)
	_tip_card.add_child(cvb)
	_tip_up = Label.new()
	_tip_up.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	cvb.add_child(_tip_up)
	_tip_down = Label.new()
	_tip_down.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	cvb.add_child(_tip_down)
	vb.add_child(_tip_card)

	_tip_rec = Label.new()
	_tip_rec.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(_tip_rec)

	_tip_timer = Timer.new()
	_tip_timer.one_shot = true
	_tip_timer.timeout.connect(_show_pending_tip)
	add_child(_tip_timer)

func _build_ctx_menu() -> void:
	_ctx_scrim = Control.new()
	_ctx_scrim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_ctx_scrim.visible = false
	_ctx_scrim.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton and ev.pressed:
			close_ctx()
	)
	add_child(_ctx_scrim)

	_ctx_panel = PanelContainer.new()
	_ctx_panel.custom_minimum_size = Vector2(190, 0)
	_ctx_scrim.add_child(_ctx_panel)

	_ctx_vbox = VBoxContainer.new()
	_ctx_vbox.add_theme_constant_override("separation", 2)
	_ctx_panel.add_child(_ctx_vbox)

func _build_modal_layer() -> void:
	_scrim = ColorRect.new()
	_scrim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_scrim.visible = false
	_scrim.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_LEFT and ev.pressed:
			if current_modal != "safeClose":
				close_modal()
	)
	add_child(_scrim)

	_center = CenterContainer.new()
	_center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_center.mouse_filter = Control.MOUSE_FILTER_PASS
	_scrim.add_child(_center)

	_modal_box = PanelContainer.new()
	_modal_box.custom_minimum_size = Vector2(560, 0)
	_modal_box.clip_contents = true
	_modal_box.mouse_filter = Control.MOUSE_FILTER_STOP
	_center.add_child(_modal_box)

	_modal_vbox = VBoxContainer.new()
	_modal_vbox.add_theme_constant_override("separation", 0)
	_modal_box.add_child(_modal_vbox)

func _build_toast() -> void:
	_toast_box = PanelContainer.new()
	_toast_box.visible = false
	_toast_box.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_toast_box)

	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 8)
	_toast_box.add_child(hb)

	_toast_lbl = Label.new()
	hb.add_child(_toast_lbl)

	_toast_act_btn = Button.new()
	_toast_act_btn.visible = false
	_toast_act_btn.custom_minimum_size = Vector2(0, 22)
	_toast_act_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_toast_act_btn.pressed.connect(func():
		_toast_box.visible = false
		if _toast_cb.is_valid():
			_toast_cb.call()
	)
	hb.add_child(_toast_act_btn)

	_toast_timer = Timer.new()
	_toast_timer.one_shot = true
	_toast_timer.timeout.connect(func(): _toast_box.visible = false)
	add_child(_toast_timer)

# ==============================================================================
# Toast, BeginnerTip, ContextMenu, DropOverlay Public API
# ==============================================================================
func show_toast(msg: String, action_lbl: String = "", action_cb: Callable = Callable()) -> void:
	_toast_lbl.text = msg
	_toast_cb = action_cb
	if not action_lbl.is_empty():
		_toast_act_btn.text = action_lbl
		_toast_act_btn.visible = true
	else:
		_toast_act_btn.visible = false
	_toast_box.visible = true
	_toast_box.reset_size()
	var vp := get_viewport().get_visible_rect().size
	_toast_box.position = Vector2((vp.x - _toast_box.size.x) * 0.5, 64.0)
	_toast_timer.start(5.2 if not action_lbl.is_empty() else 2.6)

func schedule_tip(tip_key: String, region: String, anchor: Control, delay_ms: int, regions_enabled: Dictionary) -> void:
	_tip_timer.stop()
	if tip_key.is_empty() or anchor == null or not TIPS.has(tip_key) or not bool(regions_enabled.get(region, true)):
		_tip_pop.visible = false
		_pending_tip_key = ""
		_pending_tip_anchor = null
		return
	_pending_tip_key = tip_key
	_pending_tip_anchor = anchor
	_tip_timer.start(maxf(0.15, float(delay_ms) / 1000.0))

func hide_tip() -> void:
	_tip_timer.stop()
	_tip_pop.visible = false

func _show_pending_tip() -> void:
	if _pending_tip_key.is_empty() or _pending_tip_anchor == null or not is_instance_valid(_pending_tip_anchor) or not _pending_tip_anchor.is_visible_in_tree():
		return
	var d: Array = TIPS[_pending_tip_key]
	_tip_title.text = String(d[0])
	_tip_tag.set_badge(String(d[1]), "acc", 0)
	_tip_summary.text = String(d[2])
	_tip_up.text = "调大/开启：%s" % String(d[3])
	_tip_down.text = "调小/关闭：%s" % String(d[4])
	_tip_rec.text = "新手建议：%s" % String(d[5])
	_tip_pop.visible = true
	_tip_pop.size = Vector2(352, 0)
	_tip_pop.reset_size()
	var vp := get_viewport().get_visible_rect().size
	var r := _pending_tip_anchor.get_global_rect()
	var ph := _tip_pop.size.y
	var px := clampf(r.position.x, 10.0, maxf(10.0, vp.x - 362.0))
	var py := (maxf(10.0, r.position.y - ph - 8.0)) if (r.end.y + 8.0 + ph > vp.y - 10.0) else (r.end.y + 8.0)
	_tip_pop.position = Vector2(px, py)

func open_ctx(global_pos: Vector2, items: Array) -> void:
	for ch in _ctx_vbox.get_children():
		_ctx_vbox.remove_child(ch)
		ch.queue_free()
	for it in items:
		if it is String and String(it) == "---":
			var sep := ColorRect.new()
			sep.custom_minimum_size = Vector2(0, 1)
			sep.color = _theme.c("divider")
			_ctx_vbox.add_child(sep)
			continue
		var d: Dictionary = it
		var btn := Button.new()
		btn.custom_minimum_size = Vector2(180, 29)
		btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		var is_dng := bool(d.get("dng", false))
		var is_acc := bool(d.get("acc", false))
		var sb_n := _theme.make_flat(Color(0, 0, 0, 0), Color(0, 0, 0, 0), WorkbenchTheme.R_BADGE, 0, 10, 5)
		var sb_h := _theme.make_flat(_theme.c("dangerSoft" if is_dng else "hoverBg"), Color(0, 0, 0, 0), WorkbenchTheme.R_BADGE, 0, 10, 5)
		btn.add_theme_stylebox_override("normal", sb_n)
		btn.add_theme_stylebox_override("hover", sb_h)
		btn.add_theme_stylebox_override("pressed", sb_h)
		btn.add_theme_stylebox_override("focus", sb_h)

		var hb := HBoxContainer.new()
		hb.set_anchors_preset(Control.PRESET_FULL_RECT)
		hb.offset_left = 10
		hb.offset_right = -10
		hb.add_theme_constant_override("separation", 12)
		hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		btn.add_child(hb)
		var lbl := Label.new()
		lbl.text = String(d.get("lbl", ""))
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		lbl.add_theme_color_override("font_color", _theme.c("danger") if is_dng else (_theme.c("accentBright") if is_acc else _theme.c("ink")))
		lbl.add_theme_font_size_override("font_size", 12)
		lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hb.add_child(lbl)
		var sub_txt := String(d.get("sub", ""))
		if not sub_txt.is_empty():
			var sl := Label.new()
			sl.text = sub_txt
			sl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			sl.add_theme_color_override("font_color", _theme.c("muted"))
			sl.add_theme_font_size_override("font_size", 11)
			sl.mouse_filter = Control.MOUSE_FILTER_IGNORE
			hb.add_child(sl)

		var cb: Callable = d.get("cb", Callable())
		btn.pressed.connect(func():
			close_ctx()
			if cb.is_valid():
				cb.call()
		)
		_ctx_vbox.add_child(btn)

	_ctx_scrim.visible = true
	_ctx_panel.reset_size()
	var vp := get_viewport().get_visible_rect().size
	var px := clampf(global_pos.x, 8.0, maxf(8.0, vp.x - _ctx_panel.size.x - 8.0))
	var py := clampf(global_pos.y, 8.0, maxf(8.0, vp.y - _ctx_panel.size.y - 8.0))
	_ctx_panel.position = Vector2(px, py)

func close_ctx() -> void:
	_ctx_scrim.visible = false

func show_drop_overlay() -> void:
	_drop_overlay.visible = true

func hide_drop_overlay() -> void:
	_drop_overlay.visible = false

func is_modal_open() -> bool:
	return _scrim != null and _scrim.visible

func close_modal() -> void:
	if not is_modal_open():
		return
	var prev := current_modal
	_scrim.visible = false
	current_modal = ""
	modal_closed.emit(prev)

# ==============================================================================
# Modal Scaffolding Helpers
# ==============================================================================
func _begin_modal(modal_type: String, width_px: int, banner_kind: String, icon_name: String, title_txt: String, sub_txt: String, show_close: bool = true) -> Dictionary:
	current_modal = modal_type
	_scrim.visible = true
	for ch in _modal_vbox.get_children():
		_modal_vbox.remove_child(ch)
		ch.queue_free()
	_modal_box.custom_minimum_size = Vector2(width_px, 0)
	_modal_box.size = Vector2(width_px, 0)

	# Banner
	var banner := PanelContainer.new()
	banner.add_theme_stylebox_override("panel", _theme.style_modal_banner(banner_kind))
	_modal_vbox.add_child(banner)
	var bhb := HBoxContainer.new()
	bhb.add_theme_constant_override("separation", 12)
	banner.add_child(bhb)

	var ic_col := _theme.c("accentBright")
	if banner_kind == "warn": ic_col = _theme.c("warnBright")
	elif banner_kind == "err": ic_col = _theme.c("danger")
	var ic := TextureRect.new()
	ic.texture = WorkbenchTheme.get_svg_icon(icon_name, 20, ic_col)
	ic.custom_minimum_size = Vector2(20, 20)
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bhb.add_child(ic)

	var bvb := VBoxContainer.new()
	bvb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bvb.add_theme_constant_override("separation", 2)
	bhb.add_child(bvb)
	var tl := Label.new()
	tl.text = title_txt
	tl.add_theme_color_override("font_color", ic_col if banner_kind in ["warn", "err"] else _theme.c("ink"))
	tl.add_theme_font_size_override("font_size", 15)
	bvb.add_child(tl)
	var sl := Label.new()
	sl.text = sub_txt
	sl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sl.add_theme_color_override("font_color", _theme.c("text2"))
	sl.add_theme_font_size_override("font_size", 12)
	bvb.add_child(sl)

	if show_close:
		var cls := Button.new()
		cls.icon = WorkbenchTheme.get_svg_icon("close", 14, _theme.c("muted"))
		cls.custom_minimum_size = Vector2(28, 28)
		cls.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		cls.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		_theme.apply_button_style(cls, "secondary", true, true)
		cls.pressed.connect(close_modal)
		bhb.add_child(cls)

	# Scrollable body
	var body_sc := ScrollContainer.new()
	body_sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body_sc.custom_minimum_size = Vector2(width_px, 0)
	body_sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_modal_vbox.add_child(body_sc)

	var bm := MarginContainer.new()
	bm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bm.add_theme_constant_override("margin_left", 18)
	bm.add_theme_constant_override("margin_right", 18)
	bm.add_theme_constant_override("margin_top", 14)
	bm.add_theme_constant_override("margin_bottom", 14)
	body_sc.add_child(bm)

	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 11)
	bm.add_child(body)

	# Footer
	var foot := PanelContainer.new()
	foot.add_theme_stylebox_override("panel", _theme.style_modal_foot())
	_modal_vbox.add_child(foot)
	var fhb := HBoxContainer.new()
	fhb.alignment = BoxContainer.ALIGNMENT_END
	fhb.add_theme_constant_override("separation", 8)
	foot.add_child(fhb)

	return {"body": body, "body_sc": body_sc, "foot": fhb, "title_lbl": tl, "sub_lbl": sl}

func _finalize_modal_height(body_sc: ScrollContainer, max_h: float = 520.0) -> void:
	call_deferred("_fit_modal_deferred", body_sc, max_h)

func _fit_modal_deferred(body_sc: ScrollContainer, max_h: float) -> void:
	if not is_instance_valid(body_sc):
		return
	var child := body_sc.get_child(0) as Control
	if child != null:
		var h := minf(max_h, child.get_combined_minimum_size().y + 4.0)
		body_sc.custom_minimum_size.y = h

func _make_subcard(pad_x: int = 12, pad_y: int = 10) -> Dictionary:
	var pc := PanelContainer.new()
	pc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pc.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	pc.add_theme_stylebox_override("panel", _theme.style_subcard(pad_x, pad_y))
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 7)
	pc.add_child(vb)
	return {"card": pc, "vb": vb}

# ==============================================================================
# All 11 Styled Modals
# ==============================================================================

# 1. InspectDialog
func open_inspect(asset: Dictionary, extra_info: Dictionary = {}) -> void:
	var nm := String(asset.get("name", "未命名"))
	var fmt := String(asset.get("fmt", "PLY"))
	var pts_m := float(asset.get("pts", 0.0))
	var pts_i := int(extra_info.get("point_count", int(round(pts_m * 1e6))))
	var sh := int(extra_info.get("sh_degree", int(asset.get("sh", 3))))
	var mb := float(asset.get("mb", 0.0))
	var fp := String(extra_info.get("sha256", "9f84c2a1b7e04d6c")).substr(0, 16)
	var m := _begin_modal("inspect", 740, "acc", "inspect",
		"场景体检与体积拆解 — %s" % nm,
		"%s (v3)  |  %s 点  |  SH %d 阶  |  %s · Antialiased" % [fmt, _fmt_int(pts_i), sh, WorkbenchQueuePane.fmt_size(mb)])
	var body: VBoxContainer = m["body"]

	var fp_sc := _make_subcard(12, 8)
	var fp_l := Label.new()
	fp_l.text = "指纹 (SHA-256): %s  ·  坐标体系: +Y 朝上" % fp
	fp_l.add_theme_color_override("font_color", _theme.c("text2"))
	fp_l.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
	fp_l.add_theme_font_size_override("font_size", 12)
	fp_sc["vb"].add_child(fp_l)
	body.add_child(fp_sc["card"])

	var br_sc := _make_subcard()
	var br_t := Label.new()
	br_t.text = "体积结构拆解"
	br_t.add_theme_font_size_override("font_size", 13)
	br_sc["vb"].add_child(br_t)
	if fmt == "SOG":
		var rows := [
			["SHN (高阶球谐)", 46.0, mb * 0.46],
			["MEANS (空间位置)", 24.0, mb * 0.24],
			["QUATS (旋转四元数)", 13.0, mb * 0.13],
			["SH0 (基础颜色)", 10.0, mb * 0.10],
			["SCALES (缩放尺度)", 7.0, mb * 0.07],
		]
		for r in rows:
			var hb := HBoxContainer.new()
			hb.add_theme_constant_override("separation", 10)
			var k := Label.new()
			k.text = String(r[0])
			k.custom_minimum_size = Vector2(150, 0)
			k.add_theme_font_size_override("font_size", 12)
			hb.add_child(k)
			var bar := WorkbenchAtoms.WbProgressBar.new(7.0)
			bar.apply_theme(_theme)
			bar.set_progress(float(r[1]))
			hb.add_child(bar)
			var v := Label.new()
			v.text = "%s (%.1f%%)" % [WorkbenchQueuePane.fmt_size(float(r[2])), float(r[1])]
			v.custom_minimum_size = Vector2(128, 0)
			v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			v.add_theme_color_override("font_color", _theme.c("text2"))
			v.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
			v.add_theme_font_size_override("font_size", 11)
			hb.add_child(v)
			br_sc["vb"].add_child(hb)
	else:
		var bpp := (mb * 1048576.0) / maxf(1.0, float(pts_i))
		var ns := Label.new()
		ns.text = "非 SOG 容器：总文件大小 %s，平均每点 %.1f B" % [WorkbenchQueuePane.fmt_size(mb), bpp]
		ns.add_theme_color_override("font_color", _theme.c("text2"))
		ns.add_theme_font_size_override("font_size", 12)
		br_sc["vb"].add_child(ns)
	body.add_child(br_sc["card"])

	var cp_sc := _make_subcard()
	_inspect_compat_card = cp_sc["card"]
	var cp_t := Label.new()
	cp_t.text = "目标格式兼容性差异"
	cp_t.add_theme_font_size_override("font_size", 13)
	cp_sc["vb"].add_child(cp_t)
	var compats := [
		["SOG", "preserved", "ok", "SH 0–4 / 2DGS", "SOG v3 支持 0–4 阶球谐压缩，meta.json 保留 2dgs 标记与 blind 纹理通道"],
		["SPZ", "transformed", "warn", "SH / 2DGS", "完整支持 0–3 阶球谐；SPZ 格式头不支持 2DGS 标记与自定义 blind 属性"],
		["PLY", "preserved", "acc", "全属性", "标准 PLY 完整无损保留全部属性；旧查看器需开启 --ply-logit-opacity 钳制"],
		["压缩 PLY", "transformed", "warn", "量化压缩", "位置与属性量化压缩以缩小体积"],
		["VOXEL", "dropped", "err", "颜色与球谐", "体素格式仅保留空间占用与碰撞结构，不含颜色与球谐"],
	]
	for c_row in compats:
		var hb := HBoxContainer.new()
		hb.add_theme_constant_override("separation", 8)
		var fl := Label.new()
		fl.text = String(c_row[0])
		fl.custom_minimum_size = Vector2(72, 0)
		fl.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
		fl.add_theme_font_size_override("font_size", 12)
		hb.add_child(fl)
		var b := WorkbenchAtoms.WbBadge.new("[%s]" % String(c_row[1]), String(c_row[2]), true, true)
		b.custom_minimum_size = Vector2(96, 0)
		b.apply_theme(_theme)
		hb.add_child(b)
		var d := Label.new()
		d.text = "%s — %s" % [String(c_row[3]), String(c_row[4])]
		d.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		d.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		d.add_theme_color_override("font_color", _theme.c("text2"))
		d.add_theme_font_size_override("font_size", 12)
		hb.add_child(d)
		cp_sc["vb"].add_child(hb)
	body.add_child(cp_sc["card"])

	_inspect_deep_pre = TextEdit.new()
	_inspect_deep_pre.visible = false
	_inspect_deep_pre.editable = false
	_inspect_deep_pre.custom_minimum_size = Vector2(0, 165)
	_inspect_deep_pre.add_theme_stylebox_override("normal", _theme.make_flat(_theme.c("logBg"), _theme.c("border"), 10, 1, 10, 8))
	_inspect_deep_pre.add_theme_color_override("font_color", _theme.c("text2"))
	_inspect_deep_pre.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
	_inspect_deep_pre.add_theme_font_size_override("font_size", 11)
	_inspect_deep_pre.text = String(extra_info.get("deep_text",
		"splat-transform --stats \"%s\"\ntotal_splats : %s\nnan_invalid  : 0 (clean)\nsh_degree    : %d\nfile_size    : %s\nbounds_min   : %s\nbounds_max   : %s" % [
			nm, _fmt_int(pts_i), sh, WorkbenchQueuePane.fmt_size(mb),
			str(extra_info.get("bounds_min", "[-14.82, -0.14, -18.40]")),
			str(extra_info.get("bounds_max", "[ 15.10,  9.64,  17.95]"))
		]))
	body.add_child(_inspect_deep_pre)

	_inspect_deep_btn = Button.new()
	_inspect_deep_btn.text = "深度引擎体检 (--stats)"
	_theme.apply_button_style(_inspect_deep_btn, "secondary", false)
	var aid := String(asset.get("id", ""))
	_inspect_deep_btn.pressed.connect(func():
		if _inspect_compat_card != null:
			_inspect_compat_card.visible = false
		_inspect_deep_pre.visible = true
		_inspect_deep_btn.text = "深度体检已完成 ✓"
		_inspect_deep_btn.disabled = true
		deep_inspect_clicked.emit(aid)
	)
	(m["foot"] as HBoxContainer).add_child(_inspect_deep_btn)

	var ok := Button.new()
	ok.text = "关闭"
	_theme.apply_button_style(ok, "primary", false)
	ok.pressed.connect(close_modal)
	(m["foot"] as HBoxContainer).add_child(ok)
	_finalize_modal_height(m["body_sc"], 520.0)

func set_inspect_deep_result(stats_text: String) -> void:
	if _inspect_deep_pre != null and is_instance_valid(_inspect_deep_pre):
		_inspect_deep_pre.text = stats_text

# 2. PreferencesDialog (with 8-region tooltip switches & searchable 3.12.0 capability manifest)
func open_preferences(prefs: Dictionary, current_suffix: String = ".sog") -> void:
	var work := prefs.duplicate(true)
	if not work.has("tipRegions") or not (work["tipRegions"] is Dictionary):
		work["tipRegions"] = {"input": true, "output": true, "footer": true, "dialog": true, "edTool": true, "edScene": true, "edColor": true, "edModal": true}

	var m := _begin_modal("prefs", 860, "default", "settings",
		"偏好设置、全局提示配置与 3.12.0 全量能力清单",
		"所有配置严格便携保存至程序同级 data/config/settings.json（不写注册表）")
	var body: VBoxContainer = m["body"]

	var top_grid := GridContainer.new()
	top_grid.columns = 2
	top_grid.add_theme_constant_override("h_separation", 10)
	body.add_child(top_grid)

	# Left card: Compute device & background defaults
	var c1 := _make_subcard()
	var t1 := Label.new()
	t1.text = "计算设备与后台静默策略"
	t1.add_theme_font_size_override("font_size", 12)
	c1["vb"].add_child(t1)
	var dev_row := HBoxContainer.new()
	var dev_l := Label.new()
	dev_l.text = "计算设备"
	dev_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dev_l.add_theme_color_override("font_color", _theme.c("text2"))
	dev_row.add_child(dev_l)
	var dev_seg := WorkbenchAtoms.WbSegmented.new(false)
	dev_seg.set_items([{"id": "auto", "label": "自动显卡"}, {"id": "vulkan", "label": "Vulkan"}, {"id": "cpu", "label": "纯 CPU"}])
	dev_seg.set_active(String(work.get("device", "auto")))
	dev_seg.apply_theme(_theme)
	dev_seg.selected.connect(func(id: Variant): work["device"] = String(id); dev_seg.set_active(String(id)))
	dev_row.add_child(dev_seg)
	c1["vb"].add_child(dev_row)

	var nan_row := HBoxContainer.new()
	var nan_l := Label.new()
	nan_l.text = "后台自动清理无效点 (NaN / Inf)"
	nan_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nan_row.add_child(nan_l)
	var nan_tog := WorkbenchAtoms.WbToggle.new(bool(work.get("autoNan", true)))
	nan_tog.apply_theme(_theme)
	nan_tog.toggled.connect(func(v: bool): work["autoNan"] = v)
	nan_row.add_child(nan_tog)
	c1["vb"].add_child(nan_row)

	var mor_row := HBoxContainer.new()
	var mor_l := Label.new()
	mor_l.text = "压缩格式自动莫顿码空间重排"
	mor_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mor_row.add_child(mor_l)
	var mor_tog := WorkbenchAtoms.WbToggle.new(bool(work.get("autoMorton", true)))
	mor_tog.apply_theme(_theme)
	mor_tog.toggled.connect(func(v: bool): work["autoMorton"] = v)
	mor_row.add_child(mor_tog)
	c1["vb"].add_child(mor_row)
	top_grid.add_child(c1["card"])

	# Right card: Global Tooltip Delay & 3D History Stack
	var c2 := _make_subcard()
	var t2 := Label.new()
	t2.text = "全局悬停讲解与 3D 历史栈"
	t2.add_theme_font_size_override("font_size", 12)
	c2["vb"].add_child(t2)

	var dl_row := HBoxContainer.new()
	var dl_l := Label.new()
	dl_l.text = "全局提示悬停延时 (ms)"
	dl_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dl_row.add_child(dl_l)
	var dl_box := WorkbenchAtoms.WbScrubBox.new(float(work.get("tipDelayMs", 500)), 150.0, 5000.0, 10.0, 0, "ms", 48)
	dl_box.apply_theme(_theme)
	dl_box.value_changed.connect(func(v: float): work["tipDelayMs"] = int(round(v)))
	dl_row.add_child(dl_box)
	c2["vb"].add_child(dl_row)

	var hi_row := HBoxContainer.new()
	var hi_l := Label.new()
	hi_l.text = "三维编辑历史步数上限"
	hi_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hi_row.add_child(hi_l)
	var hi_box := WorkbenchAtoms.WbScrubBox.new(float(work.get("maxHistory", 50)), 10.0, 300.0, 1.0, 0, "步", 48)
	hi_box.apply_theme(_theme)
	hi_box.value_changed.connect(func(v: float): work["maxHistory"] = int(round(v)))
	hi_row.add_child(hi_box)
	c2["vb"].add_child(hi_row)

	var hint := Label.new()
	hint.text = "自动保存至便携设置，主界面、弹窗与 3D 视口同步生效"
	hint.add_theme_color_override("font_color", _theme.c("muted"))
	hint.add_theme_font_size_override("font_size", 11)
	c2["vb"].add_child(hint)
	top_grid.add_child(c2["card"])

	# 8-Region Veteran Tooltip Switches
	var c3 := _make_subcard()
	var t3 := Label.new()
	t3.text = "老手分区域提示开关（8 区域独立防打扰）"
	t3.add_theme_font_size_override("font_size", 12)
	c3["vb"].add_child(t3)

	var main_reg := HFlowContainer.new()
	main_reg.add_theme_constant_override("h_separation", 12)
	var mr_l := Label.new()
	mr_l.text = "主端："
	mr_l.add_theme_color_override("font_color", _theme.c("muted"))
	main_reg.add_child(mr_l)
	for pair in [["input", "输入与队列区"], ["output", "发布设置区"], ["footer", "底栏与状态区"], ["dialog", "外部弹窗页面"]]:
		var cb := CheckBox.new()
		cb.text = String(pair[1])
		cb.button_pressed = bool(work["tipRegions"].get(String(pair[0]), true))
		var rk := String(pair[0])
		cb.toggled.connect(func(v: bool): work["tipRegions"][rk] = v)
		main_reg.add_child(cb)
	c3["vb"].add_child(main_reg)

	var ed_reg := HFlowContainer.new()
	ed_reg.add_theme_constant_override("h_separation", 12)
	var er_l := Label.new()
	er_l.text = "三维："
	er_l.add_theme_color_override("font_color", _theme.c("muted"))
	ed_reg.add_child(er_l)
	for pair in [["edTool", "工具栏与底部上下文"], ["edScene", "场景管理与变换"], ["edColor", "调色与直方图"], ["edModal", "导出与保存弹窗"]]:
		var cb := CheckBox.new()
		cb.text = String(pair[1])
		cb.button_pressed = bool(work["tipRegions"].get(String(pair[0]), true))
		var rk := String(pair[0])
		cb.toggled.connect(func(v: bool): work["tipRegions"][rk] = v)
		ed_reg.add_child(cb)
	c3["vb"].add_child(ed_reg)
	body.add_child(c3["card"])

	# Searchable 3.12.0 Capability Manifest
	var c4 := _make_subcard()
	var cap_hd := HBoxContainer.new()
	var cap_t := Label.new()
	cap_t.text = "底层能力清单（@playcanvas/splat-transform 3.12.0）"
	cap_t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cap_t.add_theme_font_size_override("font_size", 12)
	cap_hd.add_child(cap_t)
	var cap_search := LineEdit.new()
	cap_search.placeholder_text = "搜索 CLI 标志或中文说明…"
	cap_search.custom_minimum_size = Vector2(260, 28)
	_theme.apply_line_edit_style(cap_search, false, true)
	cap_hd.add_child(cap_search)
	c4["vb"].add_child(cap_hd)

	var cap_panel := PanelContainer.new()
	cap_panel.add_theme_stylebox_override("panel", _theme.make_flat(_theme.c("logBg"), _theme.c("border"), 8, 1, 8, 6))
	var cap_sc := ScrollContainer.new()
	cap_sc.custom_minimum_size = Vector2(0, 155)
	cap_sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	cap_panel.add_child(cap_sc)
	var cap_vb := VBoxContainer.new()
	cap_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cap_vb.add_theme_constant_override("separation", 4)
	cap_sc.add_child(cap_vb)
	c4["vb"].add_child(cap_panel)
	body.add_child(c4["card"])

	var render_caps := func(kw: String):
		for ch in cap_vb.get_children():
			ch.queue_free()
		var q := kw.strip_edges().to_lower()
		for item in CAPABILITIES:
			var joined := ("%s %s %s %s %s" % [item[0], item[1], item[2], item[3], item[4]]).to_lower()
			if not q.is_empty() and not joined.contains(q):
				continue
			var fmts: Array = item[5]
			var applicable := fmts.is_empty() or (current_suffix in fmts)
			var st := String(item[2])
			var bkind := "acc" if st == "implemented" else ("warn" if st == "pending" else "err")
			var row := HBoxContainer.new()
			row.add_theme_constant_override("separation", 8)
			var fl := Label.new()
			fl.text = String(item[0])
			fl.custom_minimum_size = Vector2(168, 0)
			fl.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
			fl.add_theme_font_size_override("font_size", 11)
			row.add_child(fl)
			var b := WorkbenchAtoms.WbBadge.new(st + ("" if applicable else " · 不适用"), bkind, true, true)
			b.custom_minimum_size = Vector2(138, 0)
			b.apply_theme(_theme)
			row.add_child(b)
			var dl := Label.new()
			dl.text = "%s — %s" % [String(item[3]), String(item[4])]
			dl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			dl.add_theme_color_override("font_color", _theme.c("text2"))
			dl.add_theme_font_size_override("font_size", 11)
			row.add_child(dl)
			cap_vb.add_child(row)

	render_caps.call("")
	cap_search.text_changed.connect(render_caps)

	var btn_c := Button.new()
	btn_c.text = "取消"
	_theme.apply_button_style(btn_c, "secondary", false)
	btn_c.pressed.connect(close_modal)
	(m["foot"] as HBoxContainer).add_child(btn_c)

	var btn_ok := Button.new()
	btn_ok.text = "确定"
	_theme.apply_button_style(btn_ok, "primary", false)
	btn_ok.pressed.connect(func():
		close_modal()
		prefs_saved.emit(work)
		show_toast("偏好设置已保存至 data/config/settings.json")
	)
	(m["foot"] as HBoxContainer).add_child(btn_ok)
	_finalize_modal_height(m["body_sc"], 560.0)

# 3. Unified UpdateCenterDialog (NO manual mirror dropdown! Decision #1)
func open_update_center() -> void:
	var m := _begin_modal("update", 720, "acc", "refresh",
		"版本与更新中心",
		"软件、转换引擎与发布模板统一检查与更新 · 线路自动测速（中文界面优先国内镜像，失败自动切换）")
	var body: VBoxContainer = m["body"]

	var avail_cnt := 0
	for k in ["app", "eng", "tpl"]:
		var u: Dictionary = _upd_state[k]
		if String(u["st"]) == "available":
			avail_cnt += 1
		var sc := _make_subcard(12, 10)
		var hb := HBoxContainer.new()
		hb.add_theme_constant_override("separation", 10)
		sc["vb"].add_child(hb)

		var ic_name := "workbench" if k == "app" else ("engine" if k == "eng" else "cube-3d")
		var ic := TextureRect.new()
		ic.texture = WorkbenchTheme.get_svg_icon(ic_name, 22, _theme.c("accentBright"))
		ic.custom_minimum_size = Vector2(24, 24)
		ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		hb.add_child(ic)

		var mid := VBoxContainer.new()
		mid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mid.add_theme_constant_override("separation", 2)
		var nl := Label.new()
		nl.text = String(u["name"])
		nl.add_theme_font_size_override("font_size", 13)
		mid.add_child(nl)
		var sub_txt := ""
		if k == "app":
			sub_txt = "当前 v%s · 便携版 · 程序与 data/ 配置分离，更新不影响素材与设置" % String(u["cur"])
		elif k == "eng":
			var tag := "（内置版）" if String(u["cur"]) == String(u["bundled"]) else "（在线更新版）"
			sub_txt = "当前 v%s%s · 内置 v%s · 衷心感谢 PlayCanvas 原作者" % [String(u["cur"]), tag, String(u["bundled"])]
		else:
			sub_txt = "Windows x64 .exe 38.4 MB · Android ARM64 .apk 31.8 MB · 当前 v%s" % String(u["cur"])
		var sl := Label.new()
		sl.text = sub_txt
		sl.add_theme_color_override("font_color", _theme.c("muted"))
		sl.add_theme_font_size_override("font_size", 11)
		mid.add_child(sl)
		hb.add_child(mid)

		var right := HBoxContainer.new()
		right.add_theme_constant_override("separation", 6)
		right.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var st := String(u["st"])
		if st == "idle":
			var b := WorkbenchAtoms.WbBadge.new("未检查", "mut")
			b.apply_theme(_theme)
			right.add_child(b)
		elif st == "checking":
			var b := WorkbenchAtoms.WbBadge.new("正在检查…", "mut")
			b.apply_theme(_theme)
			right.add_child(b)
		elif st == "uptodate":
			var b := WorkbenchAtoms.WbBadge.new("已是最新", "ok")
			b.apply_theme(_theme)
			right.add_child(b)
		elif st == "available":
			var b := WorkbenchAtoms.WbBadge.new("可更新 → v%s" % String(u["latest"]), "warn")
			b.apply_theme(_theme)
			right.add_child(b)
			var bu := Button.new()
			bu.text = "更新 · %s" % String(u["size"])
			_theme.apply_button_style(bu, "primary", true)
			var ck: String = String(k)
			bu.pressed.connect(func(): update_install_clicked.emit(ck))
			right.add_child(bu)
		elif st == "downloading":
			var b := WorkbenchAtoms.WbBadge.new("下载并校验 %d%%" % int(round(float(u["pct"]))), "acc", true)
			b.apply_theme(_theme)
			right.add_child(b)
		elif st == "ready":
			var b := WorkbenchAtoms.WbBadge.new(("v%s 已就绪 · 重启后生效" % String(u["latest"])) if k == "app" else ("已切换至 v%s" % String(u["cur"])), "acc" if k == "app" else "ok")
			b.apply_theme(_theme)
			right.add_child(b)
		if k == "eng" and String(u["cur"]) != String(u["bundled"]):
			var rb := Button.new()
			rb.text = "恢复内置 v%s" % String(u["bundled"])
			_theme.apply_button_style(rb, "secondary", true)
			rb.pressed.connect(func(): engine_rollback_clicked.emit())
			right.add_child(rb)
		hb.add_child(right)

		if st == "downloading":
			var pbar := WorkbenchAtoms.WbProgressBar.new(5.0)
			pbar.apply_theme(_theme)
			pbar.set_progress(float(u["pct"]))
			sc["vb"].add_child(pbar)
		body.add_child(sc["card"])

	# Channel bar (NO manual mirror dropdown!)
	var ch_sc := _make_subcard(12, 8)
	var ch_hb := HBoxContainer.new()
	ch_hb.add_theme_constant_override("separation", 12)
	var chk_auto := CheckBox.new()
	chk_auto.text = "启动时自动检查"
	chk_auto.button_pressed = _upd_auto
	chk_auto.toggled.connect(func(v: bool): _upd_auto = v)
	ch_hb.add_child(chk_auto)
	var chl := Label.new()
	chl.text = "更新通道"
	chl.add_theme_color_override("font_color", _theme.c("muted"))
	ch_hb.add_child(chl)
	var ch_seg := WorkbenchAtoms.WbSegmented.new(false)
	ch_seg.set_items([{"id": "stable", "label": "稳定版"}, {"id": "beta", "label": "测试版"}])
	ch_seg.set_active(_upd_channel)
	ch_seg.apply_theme(_theme)
	ch_seg.selected.connect(func(id: Variant): _upd_channel = String(id); open_update_center())
	ch_hb.add_child(ch_seg)
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ch_hb.add_child(sp)
	var last_l := Label.new()
	last_l.text = ("上次检查 " + _upd_last) if not _upd_last.is_empty() else "尚未检查"
	last_l.add_theme_color_override("font_color", _theme.c("muted"))
	last_l.add_theme_font_size_override("font_size", 11)
	ch_hb.add_child(last_l)
	ch_sc["vb"].add_child(ch_hb)
	body.add_child(ch_sc["card"])

	var log_box := PanelContainer.new()
	log_box.add_theme_stylebox_override("panel", _theme.make_flat(_theme.c("logBg"), _theme.c("border"), 8, 1, 10, 7))
	var log_l := Label.new()
	log_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	log_l.add_theme_color_override("font_color", _theme.c("text2"))
	log_l.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
	log_l.add_theme_font_size_override("font_size", 11)
	if _upd_logs.is_empty():
		log_l.text = "[就绪] 所有组件保存在程序同级 data/ 目录；更新 = 临时目录下载 + SHA 校验 + 原子替换，失败自动回滚。"
	else:
		log_l.text = "\n".join(_upd_logs.slice(maxi(0, _upd_logs.size() - 5)))
	log_box.add_child(log_l)
	body.add_child(log_box)

	var foot: HBoxContainer = m["foot"]
	var fn := Label.new()
	fn.text = "下载期间可继续使用；软件本体在下次启动时替换"
	fn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fn.add_theme_color_override("font_color", _theme.c("muted"))
	fn.add_theme_font_size_override("font_size", 12)
	foot.add_child(fn)

	var b_cls := Button.new()
	b_cls.text = "关闭"
	_theme.apply_button_style(b_cls, "secondary", false)
	b_cls.pressed.connect(close_modal)
	foot.add_child(b_cls)

	var b_chk := Button.new()
	b_chk.text = "全部检查"
	_theme.apply_button_style(b_chk, "secondary", false)
	b_chk.pressed.connect(func(): update_check_clicked.emit(_upd_channel))
	foot.add_child(b_chk)

	var b_all := Button.new()
	b_all.text = "全部更新" + ((" (%d)" % avail_cnt) if avail_cnt > 0 else "")
	b_all.disabled = (avail_cnt == 0)
	_theme.apply_button_style(b_all, "primary", false)
	b_all.pressed.connect(func(): update_install_clicked.emit("all"))
	foot.add_child(b_all)
	_finalize_modal_height(m["body_sc"], 520.0)

func update_center_state(new_state: Dictionary, log_line: String = "", last_time: String = "") -> void:
	for k in new_state.keys():
		if _upd_state.has(k) and new_state[k] is Dictionary:
			for subk in (new_state[k] as Dictionary).keys():
				_upd_state[k][subk] = new_state[k][subk]
	if not log_line.is_empty():
		_upd_logs.append(log_line)
	if not last_time.is_empty():
		_upd_last = last_time
	if current_modal == "update" and is_modal_open():
		open_update_center()

# 4. JobsQueueDialog
func open_jobs_queue(jobs_list: Array) -> void:
	var m := _begin_modal("jobs", 660, "default", "layers",
		"可恢复任务清单 (data/jobs)",
		"批量任务中断后可一键载入未完成项继续执行，不修改历史磁盘文件")
	var body: VBoxContainer = m["body"]

	var items: Array = jobs_list
	if items.is_empty():
		var empty_l := Label.new()
		empty_l.text = "暂无已保存的任务清单（执行转换后自动记录在 data/jobs/ 中）"
		empty_l.add_theme_color_override("font_color", _theme.c("muted"))
		body.add_child(empty_l)
		_selected_job_id = ""
	else:
		_selected_job_id = String(items[0].get("id", ""))
		var cards: Array[PanelContainer] = []
		for i in items.size():
			var j: Dictionary = items[i]
			var jid := String(j.get("id", ""))
			var card := PanelContainer.new()
			card.add_theme_stylebox_override("panel", _theme.style_asset_card(i == 0, "", false, false))
			card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
			cards.append(card)
			card.gui_input.connect(func(ev: InputEvent):
				if ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_LEFT and ev.pressed:
					_selected_job_id = jid
					for idx in cards.size():
						cards[idx].add_theme_stylebox_override("panel", _theme.style_asset_card(idx == i, "", false, false))
			)
			var vb := VBoxContainer.new()
			vb.add_theme_constant_override("separation", 4)
			card.add_child(vb)
			var r1 := HBoxContainer.new()
			r1.add_theme_constant_override("separation", 8)
			var idl := Label.new()
			idl.text = jid
			idl.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
			idl.add_theme_font_size_override("font_size", 12)
			r1.add_child(idl)
			var bm := WorkbenchAtoms.WbBadge.new(String(j.get("mode", "批量导出")), "mut")
			bm.apply_theme(_theme)
			r1.add_child(bm)
			var fail_n := int(j.get("fail", 0))
			var st_txt := "完成 %d/%d" % [int(j.get("ok", 0)), int(j.get("total", 0))]
			if fail_n > 0:
				st_txt += " (失败/中断 %d)" % fail_n
			var bs := WorkbenchAtoms.WbBadge.new(st_txt, "warn" if fail_n > 0 else "ok")
			bs.apply_theme(_theme)
			r1.add_child(bs)
			vb.add_child(r1)
			var dl := Label.new()
			dl.text = String(j.get("detail", ""))
			dl.add_theme_color_override("font_color", _theme.c("text2"))
			dl.add_theme_font_size_override("font_size", 12)
			vb.add_child(dl)
			body.add_child(card)

	var foot: HBoxContainer = m["foot"]
	var bc := Button.new()
	bc.text = "关闭"
	_theme.apply_button_style(bc, "secondary", false)
	bc.pressed.connect(close_modal)
	foot.add_child(bc)

	var br := Button.new()
	br.text = "恢复 / 重试失败项"
	br.disabled = _selected_job_id.is_empty()
	_theme.apply_button_style(br, "primary", false)
	br.pressed.connect(func():
		var chosen := _selected_job_id
		close_modal()
		job_resume_clicked.emit(chosen)
	)
	foot.add_child(br)
	_finalize_modal_height(m["body_sc"], 420.0)

# 5. ResourceWarningDialog (3-KPI cards)
func open_resource_warning(info: Dictionary = {}) -> void:
	var m := _begin_modal("warn", 620, "warn", "alert",
		"当前可用资源可能不足",
		"检测到本次任务可能超出当前可用内存或显存，请确认后再继续")
	var body: VBoxContainer = m["body"]

	var kgrid := GridContainer.new()
	kgrid.columns = 3
	kgrid.add_theme_constant_override("h_separation", 8)
	body.add_child(kgrid)
	var kpis := [
		["预计内存需求", String(info.get("need_ram", "18.4 – 24.6 GB")), _theme.c("danger")],
		["当前可用内存", String(info.get("avail_ram", "14.2 GB")), _theme.c("accentBright")],
		["显卡可用显存", String(info.get("avail_vram", "2.6 GB")), _theme.c("ink")],
	]
	for k in kpis:
		var kc := PanelContainer.new()
		kc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		kc.add_theme_stylebox_override("panel", _theme.make_flat(_theme.c("cardBg"), _theme.c("border"), 10, 1, 12, 10))
		var kv := VBoxContainer.new()
		kv.add_theme_constant_override("separation", 4)
		var l1 := Label.new()
		l1.text = String(k[0])
		l1.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l1.add_theme_color_override("font_color", _theme.c("muted"))
		l1.add_theme_font_size_override("font_size", 11)
		kv.add_child(l1)
		var l2 := Label.new()
		l2.text = String(k[1])
		l2.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l2.add_theme_color_override("font_color", k[2])
		l2.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
		l2.add_theme_font_size_override("font_size", 16)
		kv.add_child(l2)
		kc.add_child(kv)
		kgrid.add_child(kc)

	var adv := _make_subcard()
	for txt in [
		"筛选前点数上限：%s · 基础数据数组：%s" % [String(info.get("pts_upper", "22,400,000 点")), String(info.get("base_mem", "约 5.6 GB"))],
		"估算不等于峰值保证；筛选后的点数可能更少，其他程序也会改变可用资源。",
		"• 降低球谐阶数、保留点数或编码线程；关闭占内存程序，并检查系统分页文件。",
		"• SOG / HTML 可切换处理器模式或降低球谐阶数。体素输出需要兼容显卡。",
	]:
		var l := Label.new()
		l.text = txt
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.add_theme_color_override("font_color", _theme.c("text2"))
		l.add_theme_font_size_override("font_size", 12)
		adv["vb"].add_child(l)
	body.add_child(adv["card"])

	var foot: HBoxContainer = m["foot"]
	var b_adj := Button.new()
	b_adj.text = "返回调整"
	_theme.apply_button_style(b_adj, "secondary", false)
	b_adj.pressed.connect(func(): close_modal(); resource_warning_decided.emit(false))
	foot.add_child(b_adj)

	var b_go := Button.new()
	b_go.text = "仍然转换"
	_theme.apply_button_style(b_go, "primary", false)
	b_go.pressed.connect(func(): close_modal(); resource_warning_decided.emit(true))
	foot.add_child(b_go)
	_finalize_modal_height(m["body_sc"], 380.0)

# 6. OverwriteConfirmDialog
func open_overwrite_confirm(target_path: String) -> void:
	var m := _begin_modal("overwrite", 540, "warn", "alert",
		"输出文件", "转换成功后覆盖已有文件？")
	var body: VBoxContainer = m["body"]
	var sc := _make_subcard()
	var l1 := Label.new()
	l1.text = "目标路径已存在同名文件（默认拒绝静默覆盖，防止误损成品）："
	l1.add_theme_color_override("font_color", _theme.c("text2"))
	l1.add_theme_font_size_override("font_size", 12)
	sc["vb"].add_child(l1)
	var pbox := PanelContainer.new()
	pbox.add_theme_stylebox_override("panel", _theme.make_flat(_theme.c("inputBg"), _theme.c("borderStrong"), 8, 1, 10, 8))
	var pl := Label.new()
	pl.text = target_path
	pl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	pl.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
	pl.add_theme_font_size_override("font_size", 12)
	pbox.add_child(pl)
	sc["vb"].add_child(pbox)
	body.add_child(sc["card"])

	var foot: HBoxContainer = m["foot"]
	var bc := Button.new()
	bc.text = "取消"
	_theme.apply_button_style(bc, "secondary", false)
	bc.pressed.connect(func(): close_modal(); overwrite_decided.emit(false))
	foot.add_child(bc)
	var bg := Button.new()
	bg.text = "仍然转换"
	_theme.apply_button_style(bg, "primary", false)
	bg.pressed.connect(func(): close_modal(); overwrite_decided.emit(true))
	foot.add_child(bg)
	_finalize_modal_height(m["body_sc"], 260.0)

# 7. FailureDiagnosticDialog
func open_failure_diagnostic(failed_units: Array = [], initial_idx: int = 0) -> void:
	var errs := [
		["体积上限未达标", "未能达到目标体积硬上限（上限 80.0 MB，最低实测 114.2 MB，超出 34.2 MB；已遵守 20% 质量下限且未替换旧文件）。\n\n建议：展开右侧「球谐阶数上限与编码细调」，将 SH 降为 1 阶或 0 阶，或适当放宽体积上限。"],
		["无法分配所需内存", "引擎申请数据数组失败。可能与可用内存、提交额度或运行时分配限制有关。\n\n建议：降低球谐阶数、保留点数或编码线程；关闭占内存程序，并检查系统分页文件。"],
		["显卡资源不足或设备不可用", "GPU 计算后端初始化失败或显存溢出。\n\n建议：在偏好设置中将计算设备切换为 Vulkan（兼容后端）或纯 CPU 模式重试。"],
		["磁盘空间不足", "输出目录所在磁盘可用空间不足以写入临时中间体。\n\n建议：检查输出盘和便携目录 data/tmp 所在盘，释放空间后重试。"],
	]
	var sel_idx := clampi(initial_idx, 0, errs.size() - 1)
	var m := _begin_modal("fail", 620, "err", "alert",
		String(errs[sel_idx][0]),
		"转换未能完成，以下是自动定位的原因与建议排查方案")
	var body: VBoxContainer = m["body"]
	var title_lbl: Label = m["title_lbl"]

	if not failed_units.is_empty():
		var fsc := _make_subcard(12, 8)
		var fhb := HBoxContainer.new()
		fhb.add_theme_constant_override("separation", 8)
		var fb := WorkbenchAtoms.WbBadge.new("失败 %d 项" % failed_units.size(), "err")
		fb.apply_theme(_theme)
		fhb.add_child(fb)
		var names := PackedStringArray()
		for u in failed_units:
			names.append(String(u.get("name", "")))
		var nl := Label.new()
		nl.text = "、".join(names)
		nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		nl.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
		fhb.add_child(nl)
		var rest := Label.new()
		rest.text = "其余已成功项不受影响"
		rest.add_theme_color_override("font_color", _theme.c("muted"))
		rest.add_theme_font_size_override("font_size", 11)
		fhb.add_child(rest)
		fsc["vb"].add_child(fhb)
		body.add_child(fsc["card"])

	var chips_row := HFlowContainer.new()
	chips_row.add_theme_constant_override("h_separation", 6)
	chips_row.add_theme_constant_override("v_separation", 6)
	body.add_child(chips_row)

	var detail_sc := _make_subcard()
	var detail_lbl := Label.new()
	detail_lbl.text = String(errs[sel_idx][1])
	detail_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	detail_lbl.add_theme_font_size_override("font_size", 12)
	detail_sc["vb"].add_child(detail_lbl)
	body.add_child(detail_sc["card"])

	var chip_btns: Array[Button] = []
	for i in errs.size():
		var b := Button.new()
		b.text = String(errs[i][0])
		b.custom_minimum_size = Vector2(0, 26)
		_theme.apply_button_style(b, "chip_active" if i == sel_idx else "chip", true)
		var ci := i
		b.pressed.connect(func():
			title_lbl.text = String(errs[ci][0])
			detail_lbl.text = String(errs[ci][1])
			for k in chip_btns.size():
				_theme.apply_button_style(chip_btns[k], "chip_active" if k == ci else "chip", true)
		)
		chips_row.add_child(b)
		chip_btns.append(b)

	var foot: HBoxContainer = m["foot"]
	var b_copy := Button.new()
	b_copy.text = "复制诊断信息"
	_theme.apply_button_style(b_copy, "secondary", false)
	b_copy.pressed.connect(func():
		DisplayServer.clipboard_set(title_lbl.text + "\n" + detail_lbl.text)
		b_copy.text = "已复制 ✓"
		show_toast("已复制结构化诊断报告")
	)
	foot.add_child(b_copy)

	var b_log := Button.new()
	b_log.text = "查看日志"
	_theme.apply_button_style(b_log, "secondary", false)
	b_log.pressed.connect(func(): close_modal(); fail_open_logs_clicked.emit())
	foot.add_child(b_log)

	if not failed_units.is_empty():
		var first_id := String(failed_units[0].get("id", ""))
		var b_rt := Button.new()
		b_rt.text = "仅重试失败项"
		_theme.apply_button_style(b_rt, "secondary", false)
		b_rt.pressed.connect(func(): close_modal(); fail_retry_clicked.emit(first_id))
		foot.add_child(b_rt)

	var b_ok := Button.new()
	b_ok.text = "返回调整"
	_theme.apply_button_style(b_ok, "primary", false)
	b_ok.pressed.connect(close_modal)
	foot.add_child(b_ok)
	_finalize_modal_height(m["body_sc"], 380.0)

# 8. LicensesDialog (MUST display "开源协议：待定" for Splat Convert Studio — Decision #10!)
func open_licenses() -> void:
	var m := _begin_modal("licenses", 660, "acc", "license",
		"开源许可", "核心开源项目致谢与第三方组件许可摘要")
	var body: VBoxContainer = m["body"]

	var c1 := _make_subcard()
	for entry in [
		["核心项目与致谢", _theme.c("ink"), 13],
		["本软件是 @playcanvas/splat-transform 的非官方本地桌面界面，底层压缩与转换能力由上游开源引擎提供，衷心感谢 PlayCanvas 原作者及社区贡献者！", _theme.c("text2"), 12],
		["★ PlayCanvas Splat Transform (MIT) · github.com/playcanvas/splat-transform", _theme.c("accentBright"), 12],
		["★ Splat Convert Studio（开源协议：待定） · Godot 4 (MIT) + C++ Vulkan 3DGS", _theme.c("text2"), 12],
	]:
		var l := Label.new()
		l.text = String(entry[0])
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.add_theme_color_override("font_color", entry[1])
		l.add_theme_font_size_override("font_size", int(entry[2]))
		c1["vb"].add_child(l)
	body.add_child(c1["card"])

	var c2 := _make_subcard()
	var t2 := Label.new()
	t2.text = "内置第三方开源组件"
	t2.add_theme_font_size_override("font_size", 13)
	c2["vb"].add_child(t2)
	var deps := Label.new()
	deps.text = "• Godot Engine 4.x [MIT]\n• PlayCanvas Engine & Splat Transform 3.12.0 [MIT]\n• ReSplat Editor (环绕式模式/调色/选区/SAM2 方案借鉴) [CC BY 4.0]\n• SuperSplat (3DGS 编辑器范式与球谐旋转) [MIT]\n• Spirula Studio (六面包裹体控点与自动对齐参考) [GPL-3.0]\n• Meta SAM 2 [Apache-2.0] · @adobe/spz [MIT] · Lucide [ISC]"
	deps.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	deps.add_theme_color_override("font_color", _theme.c("text2"))
	deps.add_theme_font_size_override("font_size", 12)
	c2["vb"].add_child(deps)
	body.add_child(c2["card"])

	var raw_box := TextEdit.new()
	raw_box.visible = false
	raw_box.editable = false
	raw_box.custom_minimum_size = Vector2(0, 140)
	raw_box.add_theme_stylebox_override("normal", _theme.make_flat(_theme.c("logBg"), _theme.c("border"), 8, 1, 10, 8))
	raw_box.add_theme_color_override("font_color", _theme.c("muted"))
	raw_box.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
	raw_box.add_theme_font_size_override("font_size", 11)
	raw_box.text = "MIT License — PlayCanvas Ltd. / Godot Engine Contributors\nPermission is hereby granted, free of charge, to any person obtaining a copy of this software...\n\nSplat Convert Studio — 开源协议待定（发布前补充）"
	body.add_child(raw_box)

	var foot: HBoxContainer = m["foot"]
	var b_raw := Button.new()
	b_raw.text = "查看完整第三方许可原文"
	_theme.apply_button_style(b_raw, "secondary", false)
	b_raw.pressed.connect(func():
		raw_box.visible = not raw_box.visible
		b_raw.text = "收起许可原文" if raw_box.visible else "查看完整第三方许可原文"
		_finalize_modal_height(m["body_sc"], 520.0)
	)
	foot.add_child(b_raw)

	var b_cls := Button.new()
	b_cls.text = "关闭"
	_theme.apply_button_style(b_cls, "primary", false)
	b_cls.pressed.connect(close_modal)
	foot.add_child(b_cls)
	_finalize_modal_height(m["body_sc"], 440.0)

# 9. StarCelebrationDialog
func open_star_celebration(summary_sub: String = "你的 3D 高斯场景已成功处理并保存到本地。") -> void:
	var m := _begin_modal("star", 560, "acc", "star",
		"首次转换大功告成！", summary_sub)
	var body: VBoxContainer = m["body"]
	var sc := _make_subcard()
	for txt in [
		"Splat Convert Studio 是免费开源的本地桌面工具；核心 3D 高斯压缩、格式转换与清洗能力由 PlayCanvas 开源引擎 @playcanvas/splat-transform 提供。",
		"衷心感谢 PlayCanvas 原作者及社区贡献者的杰出工作！如果本工具帮到了你，欢迎分别为本桌面端项目与上游引擎项目点亮 Star 支持开源（本提示仅出现一次）。",
	]:
		var l := Label.new()
		l.text = txt
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.add_theme_color_override("font_color", _theme.c("text2"))
		l.add_theme_font_size_override("font_size", 12)
		sc["vb"].add_child(l)
	var link_box := PanelContainer.new()
	link_box.add_theme_stylebox_override("panel", _theme.make_flat(_theme.c("cardBg"), _theme.c("border"), 7, 1, 10, 7))
	var ll := Label.new()
	ll.text = "上游压缩引擎项目：https://github.com/playcanvas/splat-transform"
	ll.add_theme_color_override("font_color", _theme.c("accentBright"))
	ll.add_theme_font_size_override("font_size", 12)
	link_box.add_child(ll)
	sc["vb"].add_child(link_box)
	body.add_child(sc["card"])

	var foot: HBoxContainer = m["foot"]
	var b_lat := Button.new()
	b_lat.text = "下次再说"
	_theme.apply_button_style(b_lat, "secondary", false)
	b_lat.pressed.connect(close_modal)
	foot.add_child(b_lat)
	var b_go := Button.new()
	b_go.text = "★ 去 GitHub 点 Star 支持"
	_theme.apply_button_style(b_go, "primary", false)
	b_go.pressed.connect(func():
		close_modal()
		star_open_github_clicked.emit("https://github.com/playcanvas/splat-transform")
		show_toast("已打开 GitHub 项目主页")
	)
	foot.add_child(b_go)
	_finalize_modal_height(m["body_sc"], 340.0)

# 10. NewProjectDialog
func open_new_project(candidates: Array, preselected_ids: Array, default_name: String) -> void:
	var m := _begin_modal("newProject", 560, "acc", "folder-plus",
		"新建多模型工程",
		"把多个扫描模型放进同一工程，在 3D 视口摆好位姿后合并导出为 1 个文件")
	var body: VBoxContainer = m["body"]

	var nl := Label.new()
	nl.text = "工程名称"
	nl.add_theme_color_override("font_color", _theme.c("muted"))
	nl.add_theme_font_size_override("font_size", 12)
	body.add_child(nl)
	var name_le := LineEdit.new()
	name_le.text = default_name
	_theme.apply_line_edit_style(name_le, false, false)
	body.add_child(name_le)

	var sc := _make_subcard()
	var cl := Label.new()
	cl.text = "选择要放进工程的模型（默认带入当前高亮项）"
	cl.add_theme_font_size_override("font_size", 12)
	sc["vb"].add_child(cl)

	var checks: Array[Dictionary] = []
	if candidates.is_empty():
		var emp := Label.new()
		emp.text = "列表中没有可加入的独立模型，可先创建空工程，再长按拖入素材。"
		emp.add_theme_color_override("font_color", _theme.c("muted"))
		emp.add_theme_font_size_override("font_size", 12)
		sc["vb"].add_child(emp)
	else:
		var chosen := preselected_ids.duplicate()
		if chosen.is_empty():
			for i in mini(2, candidates.size()):
				chosen.append(String(candidates[i]["id"]))
		for a in candidates:
			var aid := String(a["id"])
			var row := HBoxContainer.new()
			var cb := CheckBox.new()
			cb.text = String(a.get("name", ""))
			cb.button_pressed = (aid in chosen)
			cb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row.add_child(cb)
			var info := Label.new()
			info.text = "%.1fM 点 · %s" % [float(a.get("pts", 0.0)), WorkbenchQueuePane.fmt_size(float(a.get("mb", 0.0)))]
			info.add_theme_color_override("font_color", _theme.c("muted"))
			info.add_theme_font_override("font", WorkbenchTheme.get_mono_font())
			info.add_theme_font_size_override("font_size", 11)
			row.add_child(info)
			sc["vb"].add_child(row)
			checks.append({"id": aid, "cb": cb})
	body.add_child(sc["card"])

	var open_3d_cb := CheckBox.new()
	open_3d_cb.text = "创建后直接全屏进入「资产编辑 / 场景编排」对齐位姿"
	body.add_child(open_3d_cb)

	var tip := Label.new()
	tip.text = "也可以：在列表中 Ctrl+单击多选后右键「打组」，或长按素材拖进工程 / 拖出工程。"
	tip.add_theme_color_override("font_color", _theme.c("muted"))
	tip.add_theme_font_size_override("font_size", 11)
	body.add_child(tip)

	var foot: HBoxContainer = m["foot"]
	var bc := Button.new()
	bc.text = "取消"
	_theme.apply_button_style(bc, "secondary", false)
	bc.pressed.connect(close_modal)
	foot.add_child(bc)

	var b_ok := Button.new()
	b_ok.text = "创建并展开"
	_theme.apply_button_style(b_ok, "primary", false)
	b_ok.pressed.connect(func():
		var picked: Array[String] = []
		for item in checks:
			if (item["cb"] as CheckBox).button_pressed:
				picked.append(String(item["id"]))
		var pname := name_le.text.strip_edges()
		var go3d := open_3d_cb.button_pressed
		close_modal()
		new_project_submitted.emit(pname, picked, go3d)
	)
	foot.add_child(b_ok)
	_finalize_modal_height(m["body_sc"], 440.0)

# 11. SafeCancelDialog (Window close guard during running job)
func open_safe_cancel(pct: float = 65.0) -> void:
	var m := _begin_modal("safeClose", 440, "warn", "alert",
		"任务运行中 · 安全关闭保护",
		"为避免损坏输出文件，正在等待引擎安全中止并清理临时目录…", false)
	var body: VBoxContainer = m["body"]
	var pbar := WorkbenchAtoms.WbProgressBar.new(6.0)
	pbar.apply_theme(_theme)
	pbar.set_progress(pct)
	body.add_child(pbar)
	var note := Label.new()
	note.text = "已完成安全取消信号下发，临时目录 data/tmp 清理完毕后窗口将自动关闭。"
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.add_theme_color_override("font_color", _theme.c("muted"))
	note.add_theme_font_size_override("font_size", 12)
	body.add_child(note)

	var b := Button.new()
	b.text = "继续在后台等待"
	_theme.apply_button_style(b, "secondary", false)
	b.pressed.connect(close_modal)
	(m["foot"] as HBoxContainer).add_child(b)
	_finalize_modal_height(m["body_sc"], 200.0)

static func _fmt_int(v: int) -> String:
	var s := str(v)
	var out := ""
	var n := s.length()
	for i in n:
		if i > 0 and (n - i) % 3 == 0:
			out += ","
		out += s[i]
	return out

func apply_theme(th: WorkbenchTheme) -> void:
	_theme = th
	if _scrim == null:
		return
	_scrim.color = th.c("modalScrim")
	_modal_box.add_theme_stylebox_override("panel", th.style_modal_box())

	_tip_pop.add_theme_stylebox_override("panel", th.style_popup_float(14, 12))
	_tip_title.add_theme_color_override("font_color", th.c("ink"))
	_tip_title.add_theme_font_size_override("font_size", 13)
	_tip_tag.apply_theme(th)
	_tip_summary.add_theme_color_override("font_color", th.c("text2"))
	_tip_summary.add_theme_font_size_override("font_size", 12)
	_tip_card.add_theme_stylebox_override("panel", th.make_flat(th.c("subCardBg"), th.c("border"), 8, 1, 9, 7))
	_tip_up.add_theme_color_override("font_color", th.c("text2"))
	_tip_up.add_theme_font_size_override("font_size", 12)
	_tip_down.add_theme_color_override("font_color", th.c("text2"))
	_tip_down.add_theme_font_size_override("font_size", 12)
	_tip_rec.add_theme_color_override("font_color", th.c("accentBright"))
	_tip_rec.add_theme_font_size_override("font_size", 12)

	_ctx_panel.add_theme_stylebox_override("panel", th.style_popup_float(5, 5))

	var t_sb := th.make_flat(th.c("cardBg"), th.c("accentBorder"), WorkbenchTheme.R_PILL, 1, 16, 8)
	t_sb.shadow_color = th.c("shadowPop")
	t_sb.shadow_size = 14
	t_sb.shadow_offset = Vector2(0, 6)
	_toast_box.add_theme_stylebox_override("panel", t_sb)
	_toast_lbl.add_theme_color_override("font_color", th.c("accentBright"))
	_toast_lbl.add_theme_font_size_override("font_size", 12)
	th.apply_button_style(_toast_act_btn, "soft", true)

	_drop_overlay.color = Color(0.035, 0.043, 0.055, 0.72) if th.is_dark else Color(0.945, 0.957, 0.973, 0.82)
	_drop_box.fill_color = Color(0.055, 0.184, 0.184, 0.92) if th.is_dark else Color(0.902, 0.965, 0.957, 0.94)
	_drop_box.dash_color = th.c("accentHover")
	_drop_box.queue_redraw()
	_drop_ic.texture = WorkbenchTheme.get_svg_icon("upload-drop", 48, th.c("accentBright"))
	_drop_t1.add_theme_color_override("font_color", th.c("ink"))
	_drop_t1.add_theme_font_size_override("font_size", 17)
	_drop_t2.add_theme_color_override("font_color", th.c("text2"))
	_drop_t2.add_theme_font_size_override("font_size", 12)
