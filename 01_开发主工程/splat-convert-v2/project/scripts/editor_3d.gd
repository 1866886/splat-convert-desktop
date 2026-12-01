class_name SplatEditor3D
extends Control

## Splat Convert Studio V2.0 — Complete V1.9 3D Cleaning Editor on Native Vulkan Forward+/Mobile RD
## Full-Viewport Apple Continuous-Curvature Floating HUD (100% V1.9 Layout & Tool Parity):
## - Top-Left Floating Menu Capsule: 文件 / 编辑 / 选择 / 渲染 / 高级选项 + 覆盖保存 / 另存为
##   (ALL post-V1.9 optimization switches + FPS Cap & VSync live cleanly inside 高级选项!)
## - Top-Center-Right Floating SVG Graphic Icon Cluster + 3-Mode Dropdown + Orbit/Fly + Fly Speed + W/E/R + 96x96 Axis Sphere
## - Left Floating 68px SVG Tool Rail with 4 Collapsible Flyouts (筛选/智能/矫正/测量) + 局部(X)/中心(Z)
## - Right Floating 310px Scrollable Card Stack: Scene Manager + Precision Transform + Inline Color Raw Pro + Auto-Grouped History
## - Bottom-Center Dual-Stack Context Bar + Upward Advanced Popovers + Bottom-Left Guide + Bottom-Right Configurable Perf HUD
## - Dedicated 30px Full-Width Bottom Status Bar (+Y 朝上 | Status | Total / Selected / Deleted)

signal status_message(msg: String)
signal return_to_workstation_requested()
signal workspace_tab_requested(tab_idx: int)
signal theme_toggle_requested()
signal language_selected(lang_code: String)
signal post_load_outlier_scan_finished(result: Dictionary)
signal post_load_ground_align_finished(result: Dictionary)

var i18n: I18nManager
var prefs: EditorPrefs
var session: SplatEditSession
var rd_engine: SplatRDEngine
var ai_runtime: SplatAIRuntime
var compositor_effect: SplatCompositorEffect
var telemetry: TelemetryMonitor
var shortcuts: ShortcutRouter

# 3D World nodes
var _sub_vp_container: SubViewportContainer
var _sub_vp: SubViewport
var _world_root: Node3D
var _world_env: WorldEnvironment
var _camera: Camera3D
var _cam_ctrl: SplatCameraController
var _gizmo: SplatTransformGizmo
var _surface_cursor: SurfaceRingCursor
var _measure_vis: MeasureVisual3D
var _vol_mgr: VolumeCsgManager
var _grid_mesh: MeshInstance3D
var _bounds_imm: ImmediateMesh
var _bounds_inst: MeshInstance3D
var _outlier_imm: ImmediateMesh
var _outlier_inst: MeshInstance3D
var _sun_light: DirectionalLight3D

# Floating HUD Layers & V1.9 Modules
var _popup_layer: Control
var _overlay: SelectionOverlay
var _menu_bar: EditorMenuBar
var _ws_mode_pill: PanelContainer
var _btn_ws_clean: Button
var _btn_ws_stage: Button
var _tool_rail: EditorToolRail
var _scene_history_panel: SceneHistoryPanel
var _color_panel: ColorGradePanel
var _measure_card: MeasureCardPanel
var _context_bar: EditorContextBar
var _color_wheel: ColorWheelPicker
var _modals: EditorModals
const _OverdrawLegendCls := preload("res://scripts/overdraw_legend.gd")
var _overdraw_legend: Control

# Top-Right Graphic Cluster controls
var _btn_color_top: Button
var _btn_iso: Button
var _btn_hide_top: Button
var _btn_showall_top: Button
var _btn_bounds_top: Button
var _btn_grid_top: Button
var _btn_export_img_top: Button
var _display_opt: StudioDropdown
var _btn_cam_orbit: Button
var _btn_cam_fly: Button
var _fly_speed_box: PanelContainer
var _fly_speed_slider: ClickableSlider
var _fly_speed_lbl: Label
var _gizmo_btns: Dictionary = {}
var _axis_gizmo: AxisGizmoWidget

# Banners & Status Bar
var _safe_banner: PanelContainer
var _safe_banner_lbl: Label
var _safe_banner_exit_btn: Button
var _compat_banner: PanelContainer
var _compat_lbl: Label
var _compat_ok_btn: Button
var _tilt_banner: PanelContainer
var _tilt_title_lbl: Label
var _tilt_desc_lbl: Label
var _tilt_ok_btn: Button
var _tilt_no_btn: Button
var _last_tilt_detection: Dictionary = {}
var _tilt_candidate_xf: Transform3D
var _outlier_banner: PanelContainer
var _outlier_title_lbl: Label
var _outlier_desc_lbl: Label
var _outlier_clean_btn: Button
var _outlier_select_btn: Button
var _outlier_skip_btn: Button
var _last_outlier_detection: Dictionary = {}
var _outlier_scan_thread: Thread = null
var _outlier_scan_active: bool = false
var _outlier_scan_run_id: int = 0
var _outlier_scan_for_id: int = 0
var _pending_post_outlier_align: bool = false
var _perf_wrap: PanelContainer
var _perf_hud_lbl: Label
var _guide_wrap: PanelContainer
var _guide_lbl: Label
var _coord_badge_lbl: Label
var _status_lbl: Label
var _stat_total_lbl: Label
var _stat_selected_wrap: HBoxContainer
var _stat_selected_lbl: Label
var _stat_deleted_lbl: Label

var _vp_ctx_menu: ViewportContextMenu
var _rich_tooltip: RichTooltipManager
var _loading_overlay: LoadingOverlay
var _load_thread: Thread = null
var _load_in_progress: bool = false
var _load_target_path: String = ""
var _load_start_ms: int = 0
var _file_dialog: FileDialog
var _file_dialog_mode: String = ""
var _return_to_workbench_after_save: bool = false
var _pending_export_img: Dictionary = {}
var _pending_save_as: Dictionary = {}
var _pending_overwrite_ids: PackedInt32Array = PackedInt32Array()
var _drag_meta_snaps: Dictionary = {} # "color"|"volume"|"transform"|"measure" -> pre-drag session.snapshot_meta_json()
var _multi_drag_start_xforms: Dictionary = {} # obj_id -> Transform3D at drag start
var _solo_saved_vis: Dictionary = {} # obj_id -> bool saved right before Solo
var _filter_preview_base_cursor: int = -1
var _measure_xray_alpha: float = 0.30

# Editor state
var active_tool: String = "browse"
var prev_tool: String = "browse"
var active_obj_id: int = 0
var selected_obj_ids: PackedInt32Array = PackedInt32Array([0])
var is_safe_mode: bool = false
var current_profile: int = 0 # 0=EDIT, 1=STAGE, 2=SAFE
var show_bounds_box: bool = true
var show_grid: bool = true
var isolate_selected_on: bool = false
var color_pick_mode: String = "" # "" | "wb" | "point_color" | "inpaint_solid"
var _hsl_drag_ctx: Dictionary = {} # Lightroom TAT click-and-drag session
var inpaint_solid_color: Color = Color("#b4b4b4")
var last_semantic_box: Rect2 = Rect2()
var last_inpaint_box: Rect2 = Rect2()
# Cached Semantic Segmentation primary view & 2D/3D context (1:1 V1.9 semantic-engine.js)
var _semantic_ctx: Dictionary = {} # {box_norm, box_px, mask, confidence, pick_ids, pick_w, pick_h, cam_xform, cam_proj, vp_size, auto_decision, prototype, predicted_iou, area_ratio, frame_key}
var _semantic_resolved_mode: String = "3d"
var _semantic_depth_base_cursor: int = -1
var _semantic_busy: bool = false
var _semantic_cancel_requested: bool = false
var _semantic_run_id: int = 0
var _semantic_refine_base_ids: PackedInt32Array = PackedInt32Array()
var _semantic_refine_base_cursor: int = -1
var _semantic_refine_pending: Dictionary = {}
var _semantic_refine_timer: float = 0.0
var _preferred_sam_model_id: String = "sam21-tiny-fp16"
var _ai_models_cache: Dictionary = {}
# Translucent Operation Overlay (#semantic-op-overlay) — unified async progress, timeout warning & Esc failsafe
var _semantic_op_overlay: Control
var _semantic_op_card: PanelContainer
var _semantic_op_spinner: Control
var _semantic_op_mode_lbl: Label
var _semantic_op_stage_lbl: Label
var _semantic_op_note_lbl: Label
var _semantic_op_bar: Control
var _semantic_op_cancel_btn: Button
var _semantic_op_spin_angle: float = 0.0
var _semantic_op_progress: float = -1.0 # <0 = indeterminate shimmer, 0..1 = determinate progress
var _semantic_op_warn_mode: bool = false
var _semantic_busy_start_ms: int = 0

# Unified Non-Blocking Background Heavy-Tool Runner (Floater / Connected / Filter Histogram / Smart Snap / Auto Align)
var _tool_job_id: int = 0
var _tool_job_active: bool = false
var _tool_job_thread: Thread = null
var _tool_job_orphaned: Array[Thread] = []
var _tool_job_title: String = ""
var _tool_job_stage: String = ""
var _tool_job_start_ms: int = 0
var _tool_job_last_prog: float = -1.0
var _tool_job_last_prog_ms: int = 0
var _tool_job_show_delay_ms: int = 220
var _tool_job_overlay_shown: bool = false
var _tool_job_timed_out: bool = false
var _tool_job_on_done: Callable = Callable()

# Debounced Zero-Churn Live Preview Queue for Size (K) & Opacity (O) GPU Selection
var _filter_preview_pending: Dictionary = {} # {kind: "opacity"|"size", mn, mx, met}
var _filter_preview_timer: float = 0.0

# One-Click Aerial Sky Cleanup (M09b) non-destructive workflow & high-contrast sky-inspection backdrop
var _sky_clean_busy: bool = false
var _sky_clean_cancel: bool = false
var _sky_clean_run_id: int = 0
var _sky_backdrop_mode: String = "default"
var _sky_saved_env: Dictionary = {}
var _sky_sunset_sky: Sky = null
var _sky_checker_sky: Sky = null
var _sky_preview_pending: Dictionary = {}
var _sky_preview_timer: float = 0.0
# Generalized Multi-Mirror AI Model Downloader (SAM 2.1 Tiny / MobileSAM / SAM 2.1 Small / LaMa L2) with SHA-256 verification
var _lama_http: HTTPRequest
var _lama_dl_mirrors: Array[String] = []
var _lama_dl_idx: int = 0
var _lama_dl_dst: String = ""
var _lama_dl_part: String = ""
var _lama_dl_active: bool = false
var _ai_dl_model_id: String = ""
var _ai_dl_files: Array = [] # Array of {rel_url, dst, sha256, min_bytes}
var _ai_dl_file_idx: int = 0
var _ai_dl_approx_bytes: float = 198.0 * 1024.0 * 1024.0
var align_pts: PackedVector3Array = PackedVector3Array()
var align_flipped: bool = false
var _align_applied_state: Dictionary = {} # {tool, pivot, obj_id, pre_cursor, applied_cursor, base_xf, flipped_xf, flipped}
# Smooth Quintic Ease-Out Transform Animation (1:1 V1.9 alignment-controller.js:135-170)
var _xf_anim_active: bool = false
var _xf_anim_obj_id: int = 0
var _xf_anim_elapsed: float = 0.0
var _xf_anim_duration: float = 0.34
var _xf_anim_start_pos: Vector3 = Vector3.ZERO
var _xf_anim_start_quat: Quaternion = Quaternion.IDENTITY
var _xf_anim_start_scale: Vector3 = Vector3.ONE
var _xf_anim_end_pos: Vector3 = Vector3.ZERO
var _xf_anim_end_quat: Quaternion = Quaternion.IDENTITY
var _xf_anim_end_scale: Vector3 = Vector3.ONE
var _xf_anim_target_xf: Transform3D = Transform3D.IDENTITY
var _xf_anim_fit_after: bool = false
var measure_pts: PackedVector3Array = PackedVector3Array()
var measure_closed: bool = false
var measure_snapped: bool = false
var measure_scale_factor: float = 1.0
var measure_scale_calibrated: bool = false
var scale_calib_pts: PackedVector3Array = PackedVector3Array()
var measure_base_mode: int = 0
var measure_base_offset: float = 0.0
var measure_custom_base_pts: PackedVector3Array = PackedVector3Array()
var measure_picking_base_pts: bool = false
var measure_noise_filter: bool = true
var measure_has_manual_peak: bool = false
var measure_manual_peak_world: Vector3 = Vector3.ZERO
var measure_viz_mode: int = 0
var measure_metrics: Dictionary = {}
var _measure_drag: Dictionary = {} # {kind: "vertex"|"basePlane"|"peak", ...}
var _measure_hover_has_hit: bool = false
var _measure_hover_pos: Vector3 = Vector3.ZERO
var _measure_hover_snap_start: bool = false
var _pinned_measures: Array[Dictionary] = []
var _next_pin_id: int = 1
var _last_synced_scale_json: String = ""
var _last_synced_measure_json: String = ""
var _eyedropper_base_cursor: int = -1
var _eyedropper_last_op: int = 0
var _hover_pick_last_ms: int = 0
var _last_measure_click_ms: int = 0
var _click_pick_down_pos: Vector2 = Vector2(-1.0, -1.0)
var _click_pick_active: bool = false
var _raw_grade_backup: Dictionary = {}
var _holding_raw: bool = false
var _hist_refresh_accum: float = 0.0

func _ready() -> void:
	set_anchors_preset(PRESET_FULL_RECT)
	prefs = EditorPrefs.new()
	prefs.load_from_disk()
	prefs.apply_frame_pacing()
	show_bounds_box = prefs.show_bounds
	show_grid = prefs.show_grid
	if not prefs.active_semantic_model.is_empty():
		_preferred_sam_model_id = prefs.active_semantic_model

	session = SplatEditSession.new()
	session.set_max_history_steps(prefs.max_history_steps)
	rd_engine = SplatRDEngine.new()
	rd_engine.set_session(session)
	rd_engine.set_as_active_instance(true)
	_apply_prefs_to_rd_engine()

	ai_runtime = SplatAIRuntime.new()

	telemetry = TelemetryMonitor.new()
	telemetry.rd_engine = rd_engine
	telemetry.session = session
	add_child(telemetry)
	telemetry.telemetry_updated.connect(_on_telemetry_updated)
	telemetry.hang_detected.connect(func(ms): enter_safe_mode("Watchdog detected %.0f ms stall -> Safe Mode activated" % ms, true))

	shortcuts = ShortcutRouter.new()
	add_child(shortcuts)
	shortcuts.action_triggered.connect(_on_shortcut_action)
	shortcuts.temp_bool_op_changed.connect(func(op): if _context_bar != null: _context_bar.set_temp_bool_op(op))
	shortcuts.raw_preview_held.connect(_on_raw_preview_held)

	# 3D Editor is ALWAYS Dark theme (decoupled from Main Workbench Light/Dark toggle)
	theme = ThemeManager.build_studio_theme(true)
	_build_ui_layout()
	_setup_3d_world()
	_connect_signals()
	if _scene_history_panel != null:
		_scene_history_panel.set_max_history_steps(prefs.max_history_steps)
	if _rich_tooltip != null:
		_rich_tooltip.apply_prefs(prefs)
	_refresh_ai_models_status()
	# Spec 三.5: Plane Inpaint always defaults to L2 (when missing, context bar offers 1-click download or temp switch L1)
	_context_bar.inpaint_level = 2
	_sync_display_toggles()
	_select_tool("browse")

func set_i18n(mgr: I18nManager) -> void:
	i18n = mgr
	if i18n != null:
		if not i18n.language_changed.is_connected(_on_language_changed):
			i18n.language_changed.connect(_on_language_changed)
		if is_node_ready():
			_refresh_all_i18n()

func _t(key: String, fb: String) -> String:
	return i18n.t(key, {}, fb) if i18n != null else fb

func _is_zh() -> bool:
	return i18n == null or i18n.current_lang == "zh-CN"

func _apply_prefs_to_rd_engine() -> void:
	if rd_engine == null or prefs == null: return
	rd_engine.set_active_sh_degree(prefs.sh_degree)
	rd_engine.set_min_splat_size(prefs.min_splat_size)
	rd_engine.set_use_32bit_sort_key(prefs.use_32bit_key)
	rd_engine.set_radial_sort(prefs.radial_sort)
	rd_engine.set_sort_backend(prefs.sort_backend)
	rd_engine.set_static_cache_enabled(prefs.static_cache)
	rd_engine.set_chunk_cull_enabled(prefs.chunk_cull)
	rd_engine.set_hiz_occlusion_enabled(prefs.hiz_cull)
	rd_engine.set_stochastic_alpha_mode(prefs.stochastic_mode)
	rd_engine.set_selection_footprint_scale(prefs.footprint_scale)

func apply_frame_pacing(vsync_mode: int, max_fps: int) -> void:
	if prefs == null: return
	prefs.vsync_mode = clampi(vsync_mode, 0, 3)
	prefs.max_fps = clampi(max_fps, 0, 500)
	if prefs.vsync_mode == DisplayServer.VSYNC_ADAPTIVE and prefs.max_fps == 0:
		prefs.fps_mode = "adaptive"
	else:
		prefs.fps_mode = "custom"
		prefs.custom_fps = prefs.max_fps
	prefs.apply_frame_pacing()
	prefs.save_to_disk()
	if _menu_bar != null:
		_menu_bar.sync_from_prefs(rd_engine.get_display_mode())
	_on_frame_pacing_changed(prefs.vsync_mode, prefs.max_fps)

func switch_workspace_profile(profile_idx: int) -> void:
	current_profile = profile_idx
	if is_safe_mode and profile_idx != 2:
		exit_safe_mode()
	rd_engine.set_render_profile(profile_idx)
	if _world_env != null and _world_env.environment != null:
		var env := _world_env.environment
		if profile_idx == 1:
			env.background_mode = Environment.BG_SKY
			if env.sky == null:
				var sk := Sky.new(); sk.sky_material = ProceduralSkyMaterial.new(); env.sky = sk
			env.tonemap_mode = Environment.TONE_MAPPER_ACES
			if _sun_light != null: _sun_light.visible = true
		else:
			env.background_mode = Environment.BG_COLOR
			env.background_color = Color("#15171b")
			env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
			if _sun_light != null: _sun_light.visible = false
	var pname: String = ["EDIT_PROFILE", "STAGE_PROFILE", "SAFE_PROFILE"][profile_idx]
	_set_status(("渲染模式已切换 -> %s（单份高斯显存零拷贝共享）" if _is_zh() else "Render profile -> %s (single shared Gaussian VRAM)") % pname)

func open_asset_path(path: String) -> Dictionary:
	if telemetry != null: telemetry.suspend_watchdog(true)
	_set_status(("正在加载 %s …" if _is_zh() else "Loading %s …") % path.get_file())
	var res := session.load_asset(path, 3)
	if not bool(res.get("ok", false)):
		if telemetry != null: telemetry.suspend_watchdog(false)
		_set_status(("加载失败: " if _is_zh() else "Load failed: ") + String(res.get("error", "unknown")))
		return res
	_finalize_loaded_asset(path, res)
	return res

func open_asset_path_async(path: String) -> void:
	if _load_in_progress or path.is_empty():
		return
	_load_in_progress = true
	_load_target_path = path
	_load_start_ms = Time.get_ticks_msec()
	if telemetry != null:
		telemetry.suspend_watchdog(true)
	if _loading_overlay != null:
		_loading_overlay.show_loading(
			"正在加载高斯点云模型..." if _is_zh() else "Loading Gaussian Splat Model...",
			"正在读取并解码高斯点云数据..." if _is_zh() else "Decoding Gaussian splat data...",
			10.0,
			_is_zh()
		)
	# Yield 1 frame so the LoadingOverlay is visible on screen immediately before starting worker thread!
	await get_tree().process_frame
	_load_thread = Thread.new()
	var err := _load_thread.start(Callable(self, "_worker_load_asset").bind(path))
	if err != OK:
		_load_thread = null
		var res := session.load_asset(path, 3)
		_on_async_load_done(path, res)

func _worker_load_asset(path: String) -> Dictionary:
	return session.load_asset(path, 3)

func _on_async_load_done(path: String, res: Dictionary) -> void:
	_load_in_progress = false
	if not bool(res.get("ok", false)):
		if telemetry != null: telemetry.suspend_watchdog(false)
		var emsg := ("加载失败: " if _is_zh() else "Load failed: ") + String(res.get("error", "unknown"))
		_set_status(emsg)
		if _loading_overlay != null:
			_loading_overlay.show_error(emsg)
			await get_tree().create_timer(1.6).timeout
			_loading_overlay.hide_loading()
		return
	if _loading_overlay != null:
		_loading_overlay.update_progress(92.0, "正在上传 GPU 显存与初始化视口..." if _is_zh() else "Uploading to GPU & initializing viewport...")
	await get_tree().process_frame
	_finalize_loaded_asset(path, res)
	if _loading_overlay != null:
		_loading_overlay.update_progress(100.0, "加载完成" if _is_zh() else "Done")
		await get_tree().create_timer(0.14).timeout
		_loading_overlay.hide_loading()

func _finalize_loaded_asset(path: String, res: Dictionary) -> void:
	active_obj_id = 0
	selected_obj_ids = PackedInt32Array([0])
	_solo_saved_vis.clear()
	_drag_meta_snaps.clear()
	_filter_preview_base_cursor = -1
	_reset_sky_cleanup_ui_state(true)
	if _scene_history_panel != null:
		_scene_history_panel.set_solo_object_id(-1)
	cancel_transform_anim(false)
	_reset_align_state(true)
	_last_tilt_detection = {}
	_tilt_banner.visible = false
	_clear_outlier_detection_ui()
	_outlier_scan_run_id += 1
	_pending_post_outlier_align = false
	if _overlay != null:
		_overlay.clear_semantic_mask_preview()
	var b := session.get_bounds()
	_cam_ctrl.focus_bounds(b["min"], b["max"], false)
	_gizmo.sync_target(session.get_object_transform(0), b["center"])
	_vol_mgr.clear_all()
	if _color_panel != null:
		_color_panel.set_grade_from_dict(ColorGradePanel.create_default_grade(), true)
	rd_engine.clear_lut()
	rd_engine.set_color_grade_dict(ColorGradePanel.create_default_grade())
	rd_engine.set_grade_target_objects(selected_obj_ids)
	_pinned_measures.clear()
	_overlay.pinned_measures.clear()
	if _measure_card != null:
		_measure_card.pinned_items.clear()
	scale_calib_pts.clear()
	measure_scale_factor = 1.0
	measure_scale_calibrated = false
	if _measure_card != null:
		_measure_card.scale_factor = 1.0
		_measure_card.scale_calibrated_flag = false
	_clear_measurement()
	if _measure_vis != null:
		_measure_vis.rebuild_calib(scale_calib_pts)
		_measure_vis.rebuild_pinned(_pinned_measures)
	_compat_banner.visible = false
	_refresh_all_panels()
	_update_bounds_visual()
	_set_status(("已加载 %s  |  %d 点  |  SH%d  |  %.0f ms" if _is_zh() else "Loaded %s | %d pts | SH%d | %.0f ms") % [
		path.get_file(), int(res.get("point_count", 0)), int(res.get("sh_degree", 0)), float(res.get("load_ms", 0.0))
	])
	var has_sidecar_recipe := FileAccess.file_exists(path + ".recipe.json") or FileAccess.file_exists(path.get_basename() + ".recipe.json")
	if int(res.get("point_count", 0)) >= 5000 and not is_safe_mode and not has_sidecar_recipe:
		# Strict workflow order:
		# 1. FIRST run conservative automatic outlier detection (DBSCAN + Core-Envelope + ROR/SOR)
		# 2. If outliers exist: auto-pullback camera + red 3D boxes + red highlight mask + prompt user
		# 3. ONLY AFTER outlier detection & user choice completes -> run Ground Alignment check on the cleaned cloud!
		_pending_post_outlier_align = (int(res.get("point_count", 0)) >= 10000)
		_begin_post_load_outlier_scan()
	if telemetry != null:
		telemetry.suspend_watchdog(false)
		telemetry.notify_asset_loaded(6000)

func enter_safe_mode(reason: String = "", show_modal: bool = false) -> void:
	is_safe_mode = true
	shortcuts.is_safe_mode = true
	rd_engine.set_render_profile(2)
	rd_engine.set_display_mode(1)
	ai_runtime.unload_sam21()
	ai_runtime.unload_lama()
	ai_runtime.unload_sky_seg()
	_reset_sky_cleanup_ui_state(true)
	_color_panel.visible = false
	if _btn_color_top != null:
		_btn_color_top.set_pressed_no_signal(false)
		_btn_color_top.disabled = true
		_btn_color_top.modulate = Color(1, 1, 1, 0.38)
	_measure_card.visible = false
	_overdraw_legend.visible = false
	_tilt_banner.visible = false
	_clear_outlier_detection_ui()
	_pending_post_outlier_align = false
	_safe_banner.visible = true
	_display_opt.disabled = true
	_display_opt.selected = 1
	_tool_rail.set_safe_mode(true)
	if _menu_bar != null:
		_menu_bar.set_safe_mode(true)
	_select_tool("browse")
	_set_status(reason if not reason.is_empty() else "性能应急保护模式（硬件中心点 + SH0）已启用")
	if show_modal and _modals != null:
		_modals.open_safe_mode_alert(reason, telemetry.last_snapshot if telemetry != null else {})

func exit_safe_mode() -> void:
	is_safe_mode = false
	shortcuts.is_safe_mode = false
	rd_engine.set_render_profile(current_profile if current_profile != 2 else 0)
	rd_engine.set_display_mode(0)
	rd_engine.set_active_sh_degree(prefs.sh_degree if prefs != null else 3)
	if _btn_color_top != null:
		_btn_color_top.disabled = false
		_btn_color_top.modulate = Color.WHITE
	_safe_banner.visible = false
	_display_opt.disabled = false
	_display_opt.selected = 0
	_tool_rail.set_safe_mode(false)
	if _menu_bar != null:
		_menu_bar.set_safe_mode(false)
	_set_status("已退出性能安全模式 -> 恢复完整 SH3 泼溅渲染" if _is_zh() else "Exited Safe Mode -> restored full SH3 Splat mode")

func _process(delta: float) -> void:
	if _load_in_progress and _load_thread != null:
		if not _load_thread.is_alive():
			var res: Dictionary = _load_thread.wait_to_finish()
			_load_thread = null
			_on_async_load_done(_load_target_path, res)
		elif _loading_overlay != null:
			var elapsed_s := float(Time.get_ticks_msec() - _load_start_ms) * 0.001
			# Smooth asymptotic progress 10% -> 84% while C++ worker decodes .sog/.ply/.spz
			var pct := 10.0 + 74.0 * (1.0 - exp(-elapsed_s * 0.85))
			var stg := ("正在解码高斯点云数据..." if _is_zh() else "Decoding Gaussian splat data...") if elapsed_s > 0.25 else ("正在读取模型文件..." if _is_zh() else "Reading model file...")
			_loading_overlay.update_progress(pct, stg)
	if _outlier_scan_active and _outlier_scan_thread != null:
		if not _outlier_scan_thread.is_alive():
			var od: Dictionary = _outlier_scan_thread.wait_to_finish()
			_outlier_scan_thread = null
			_outlier_scan_active = false
			if _outlier_scan_for_id == _outlier_scan_run_id:
				_on_post_load_outlier_scan_done(od)
	if _xf_anim_active:
		_step_transform_anim(delta)
	if _camera != null:
		_gizmo.update_visual(_camera)
		_vol_mgr.sync_to_gpu(rd_engine, _camera)
		if _measure_vis != null:
			_measure_vis.update_per_frame(_camera)
		if rd_engine != null:
			var ref_d := maxf(absf(_camera.global_position.y), _cam_ctrl.distance if _cam_ctrl != null else _camera.global_position.length())
			if _camera.projection == Camera3D.PROJECTION_ORTHOGONAL:
				ref_d = maxf(ref_d, _camera.size * 0.8)
			rd_engine.set_grid_ref_distance(ref_d)
		if _grid_mesh != null:
			# Keep legacy Godot PlaneMesh hidden (GPU pre-splat analytical grid renders cleanly inside composite_to_scene.comp!)
			_grid_mesh.visible = false
			_grid_mesh.global_position = Vector3(_camera.global_position.x, 0.0, _camera.global_position.z)
			var sm := _grid_mesh.material_override as ShaderMaterial
			if sm != null:
				var cam_h := (_camera.size * 0.6) if _camera.projection == Camera3D.PROJECTION_ORTHOGONAL else maxf(0.15, maxf(absf(_camera.global_position.y), (_cam_ctrl.distance if _cam_ctrl != null else 0.0) * 0.55))
				var log_h := clampf(log(cam_h) / log(10.0) - 0.65, -2.0, 5.0)
				var g_lvl := floorf(log_h)
				sm.set_shader_parameter("u_cam_pos", _camera.global_position)
				sm.set_shader_parameter("u_grid_level", g_lvl)
				sm.set_shader_parameter("u_grid_frac", log_h - g_lvl)
				sm.set_shader_parameter("u_fade_dist", clampf(cam_h * 24.0, 40.0, 500000.0))
		if _overlay != null:
			_overlay.invalidate_semantic_mask_if_camera_moved()
			_overlay.queue_redraw()
	if _semantic_op_overlay != null and _semantic_op_overlay.visible:
		_semantic_op_spin_angle += delta * 6.0
		if _semantic_op_spinner != null:
			_semantic_op_spinner.queue_redraw()
		if _semantic_op_bar != null:
			_semantic_op_bar.queue_redraw()
	_tick_async_tool_jobs(delta)
	_tick_debounced_filter_preview(delta)
	_tick_debounced_sky_preview(delta)
	_tick_debounced_semantic_refine(delta)
	if _lama_dl_active and _lama_http != null:
		var bs := _lama_http.get_body_size()
		var dl := _lama_http.get_downloaded_bytes()
		var total_est := float(bs) if bs > 0 else maxf(1.0, _ai_dl_approx_bytes)
		var f_cnt := maxi(1, _ai_dl_files.size())
		var f_prog := clampf(float(dl) / maxf(1.0, total_est), 0.0, 0.99)
		var pct := clampi(int(round(((float(_ai_dl_file_idx) + f_prog) / float(f_cnt)) * 99.0)), 1, 99)
		if pct != _context_bar.inpaint_l2_dl_pct:
			_context_bar.inpaint_l2_dl_pct = pct
			if _ai_dl_model_id == "lama-fp32":
				_context_bar.update_download_progress(pct)
			if _menu_bar != null:
				_menu_bar.set_ai_model_download_state(_ai_dl_model_id, pct)
	if _color_panel != null and _color_panel.visible and session.has_asset():
		_hist_refresh_accum += delta
		if _hist_refresh_accum >= 0.4:
			_hist_refresh_accum = 0.0
			_color_panel.update_histogram(rd_engine.compute_model_histogram(64))

func _setup_3d_world() -> void:
	_world_root = Node3D.new()
	_sub_vp.add_child(_world_root)

	_world_env = WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("#15171b")
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	_world_env.environment = env

	var comp := Compositor.new()
	compositor_effect = SplatCompositorEffect.new()
	comp.compositor_effects = [compositor_effect]
	_world_env.compositor = comp
	_world_root.add_child(_world_env)

	_camera = Camera3D.new()
	_camera.fov = 50.0
	_camera.near = 0.04
	_camera.far = 5000.0
	_camera.current = true
	_world_root.add_child(_camera)

	_sun_light = DirectionalLight3D.new()
	_sun_light.rotation_degrees = Vector3(-48, 35, 0)
	_sun_light.visible = false
	_world_root.add_child(_sun_light)

	_cam_ctrl = SplatCameraController.new()
	_world_root.add_child(_cam_ctrl)
	_cam_ctrl.setup(_camera, rd_engine, _sub_vp_container)
	_overlay.camera = _camera
	if _axis_gizmo != null:
		_axis_gizmo.camera = _camera

	# Legacy Godot grid placeholder kept hidden; active Infinite XZ Grid (Y=0) renders analytically
	# inside SplatRDEngine's pre-splat Vulkan composite pass so Gaussians naturally occlude the floor!
	_grid_mesh = MeshInstance3D.new()
	var pm := PlaneMesh.new(); pm.size = Vector2(2000, 2000)
	_grid_mesh.mesh = pm
	var gmat := ShaderMaterial.new()
	gmat.shader = preload("res://shaders/infinite_grid.gdshader")
	_grid_mesh.material_override = gmat
	_grid_mesh.extra_cull_margin = 16384.0
	_grid_mesh.visible = false
	_world_root.add_child(_grid_mesh)
	if rd_engine != null:
		rd_engine.set_grid_visible(show_grid)

	# 8-Corner +Y-up Full-Extent White Bounds Box (1:1 V1.9 ModelCornerBounds #e2e8f0)
	# OPAQUE depth write lets splat.frag & splat_centers.frag naturally occlude rear brackets behind foreground splats!
	_bounds_imm = ImmediateMesh.new()
	_bounds_inst = MeshInstance3D.new()
	_bounds_inst.mesh = _bounds_imm
	var bmat := StandardMaterial3D.new()
	bmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bmat.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
	bmat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY
	bmat.albedo_color = Color(0.886, 0.910, 0.941, 1.0)
	_bounds_inst.material_override = bmat
	_bounds_inst.visible = show_bounds_box
	_world_root.add_child(_bounds_inst)

	# 3D Red Wireframe Bounding Boxes for Post-Load Automatic Outlier Detection
	_outlier_imm = ImmediateMesh.new()
	_outlier_inst = MeshInstance3D.new()
	_outlier_inst.mesh = _outlier_imm
	var omat := StandardMaterial3D.new()
	omat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	omat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	omat.no_depth_test = true
	omat.albedo_color = Color(0.96, 0.25, 0.25, 0.94)
	_outlier_inst.material_override = omat
	_outlier_inst.visible = false
	_world_root.add_child(_outlier_inst)

	_gizmo = SplatTransformGizmo.new()
	_world_root.add_child(_gizmo)

	_surface_cursor = SurfaceRingCursor.new()
	_world_root.add_child(_surface_cursor)

	_measure_vis = MeasureVisual3D.new()
	_world_root.add_child(_measure_vis)

	_vol_mgr = VolumeCsgManager.new()
	_world_root.add_child(_vol_mgr)

func _build_ui_layout() -> void:
	var outer := VBoxContainer.new()
	outer.set_anchors_preset(PRESET_FULL_RECT)
	outer.add_theme_constant_override("separation", 0)
	add_child(outer)

	# =========================================================================
	# MAIN FULL-VIEWPORT 3D STAGE (100% Canvas + Floating Apple-Squircle HUD)
	# =========================================================================
	var vp_stage := Control.new()
	vp_stage.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vp_stage.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vp_stage.clip_contents = true
	outer.add_child(vp_stage)

	# Layer 0: Full-bleed 3D SubViewport
	_sub_vp_container = SubViewportContainer.new()
	_sub_vp_container.set_anchors_preset(PRESET_FULL_RECT)
	_sub_vp_container.stretch = true
	_sub_vp_container.gui_input.connect(_on_viewport_gui_input)
	_sub_vp_container.mouse_entered.connect(func():
		if _overlay != null:
			_overlay.mouse_inside = true
			_overlay.queue_redraw()
		_sync_brush_cursor_shape()
	)
	_sub_vp_container.mouse_exited.connect(func():
		if _overlay != null:
			_overlay.mouse_inside = false
			_overlay.queue_redraw()
		if _sub_vp_container != null:
			_sub_vp_container.mouse_default_cursor_shape = Control.CURSOR_ARROW
	)
	# Register 1x1 transparent cursor on CURSOR_HELP for V1.9 #canvas.brush-cursor-hide parity (zero impact on UI buttons)
	var blank_img := Image.create(2, 2, false, Image.FORMAT_RGBA8)
	blank_img.fill(Color(0, 0, 0, 0))
	Input.set_custom_mouse_cursor(ImageTexture.create_from_image(blank_img), Input.CURSOR_HELP, Vector2.ZERO)
	vp_stage.add_child(_sub_vp_container)

	_sub_vp = SubViewport.new()
	_sub_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_sub_vp.msaa_3d = Viewport.MSAA_DISABLED
	_sub_vp_container.add_child(_sub_vp)

	# Layer 1: 2D HiDPI Selection / Split / Measure / 3D Axis Sphere Overlay
	_overlay = SelectionOverlay.new()
	_overlay.set_anchors_preset(PRESET_FULL_RECT)
	vp_stage.add_child(_overlay)

	# GPU Backdrop Copy 1: captures live 3D Gaussian viewport + 2D overlay for HUD frosted glass
	var bbc_hud := BackBufferCopy.new()
	bbc_hud.copy_mode = BackBufferCopy.COPY_MODE_VIEWPORT
	vp_stage.add_child(bbc_hud)

	# Layer 2: Floating HUD Layer (strictly MOUSE_FILTER_IGNORE on empty areas!)
	var hud_layer := Control.new()
	hud_layer.set_anchors_preset(PRESET_FULL_RECT)
	hud_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vp_stage.add_child(hud_layer)

	# GPU Backdrop Copy 2: captures HUD too so popups / menus / tooltips blur HUD cards underneath
	var bbc_pop := BackBufferCopy.new()
	bbc_pop.copy_mode = BackBufferCopy.COPY_MODE_VIEWPORT
	vp_stage.add_child(bbc_pop)

	# Layer 3: Top-Z Popup Layer for dropdowns, 3rd-level menus, flyouts & upward popovers
	_popup_layer = Control.new()
	_popup_layer.name = "_popup_layer"
	_popup_layer.set_anchors_preset(PRESET_FULL_RECT)
	_popup_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vp_stage.add_child(_popup_layer)

	# Layer 4: Dark Apple-Squircle Modals Layer
	_modals = EditorModals.new()
	_modals.set_i18n(i18n)
	vp_stage.add_child(_modals)

	# Layer 4b: Subtle Translucent Operation Overlay (1:1 V1.9 #semantic-op-overlay)
	_build_semantic_op_overlay(vp_stage)

	# Layer 4c: V1.9 Model Loading Progress Overlay (#loading-overlay)
	_loading_overlay = LoadingOverlay.new()
	vp_stage.add_child(_loading_overlay)

	# ---- 2a. TOP-LEFT Floating Menu Pill + Compact Mode Switcher [ 资产编辑 | 场景编排 ] ----
	var top_left_row := HBoxContainer.new()
	top_left_row.set_anchors_preset(PRESET_TOP_LEFT)
	top_left_row.offset_left = 12
	top_left_row.offset_top = 12
	top_left_row.add_theme_constant_override("separation", 8)
	top_left_row.alignment = BoxContainer.ALIGNMENT_CENTER
	top_left_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud_layer.add_child(top_left_row)

	_menu_bar = EditorMenuBar.new()
	top_left_row.add_child(_menu_bar)
	_menu_bar.setup(_popup_layer, i18n, prefs)

	# Sleek matching frosted capsule right beside top-left menu capsule (replaces deleted top ws_bar!)
	_ws_mode_pill = PanelContainer.new()
	_ws_mode_pill.mouse_filter = Control.MOUSE_FILTER_STOP
	_ws_mode_pill.set_meta("tooltip_region", "topbar")
	ThemeManager.style_pill_bar(_ws_mode_pill, 4, 4)
	var ws_pill_hb := HBoxContainer.new()
	ws_pill_hb.add_theme_constant_override("separation", 3)
	ws_pill_hb.alignment = BoxContainer.ALIGNMENT_CENTER
	_ws_mode_pill.add_child(ws_pill_hb)

	_btn_ws_clean = Button.new()
	_btn_ws_clean.text = "资产编辑" if _is_zh() else "Asset Edit"
	_btn_ws_clean.tooltip_text = "资产编辑页（静态 3DGS 编辑与可烘焙调色，直接导出 PLY/SOG 等通用静态文件）" if _is_zh() else "Asset Edit (Static 3DGS editing & bakeable look, exports PLY/SOG)"
	_btn_ws_clean.toggle_mode = true
	_btn_ws_clean.focus_mode = Control.FOCUS_NONE
	_btn_ws_clean.add_theme_font_size_override("font_size", 12)
	_btn_ws_clean.pressed.connect(func(): workspace_tab_requested.emit(1))
	ws_pill_hb.add_child(_btn_ws_clean)

	_btn_ws_stage = Button.new()
	_btn_ws_stage.text = "场景编排" if _is_zh() else "Scene Stage"
	_btn_ws_stage.tooltip_text = "场景编排页（单向继承静态资产，配置动态光照/交互，导出独立 EXE/APK 包）" if _is_zh() else "Scene Stage (Inherits static asset; dynamic lighting & interaction for EXE/APK)"
	_btn_ws_stage.toggle_mode = true
	_btn_ws_stage.focus_mode = Control.FOCUS_NONE
	_btn_ws_stage.add_theme_font_size_override("font_size", 12)
	_btn_ws_stage.pressed.connect(func(): workspace_tab_requested.emit(2))
	ws_pill_hb.add_child(_btn_ws_stage)
	top_left_row.add_child(_ws_mode_pill)
	sync_workspace_tab_ui(1)

	# ---- 2b. LEFT Floating Single-Column SVG Tool Rail (#left-rail) ----
	_tool_rail = EditorToolRail.new()
	_tool_rail.set_anchors_preset(PRESET_TOP_LEFT)
	_tool_rail.offset_left = 12
	_tool_rail.offset_top = 58
	hud_layer.add_child(_tool_rail)
	_tool_rail.setup(_popup_layer, i18n)

	# ---- 2c. TOP-CENTER-RIGHT Floating SVG Graphic Toolbar (#top-right-tools, left of 310px right panel!) ----
	var top_right := VBoxContainer.new()
	top_right.set_anchors_preset(PRESET_TOP_RIGHT)
	top_right.offset_right = -338
	top_right.offset_left = -1024
	top_right.offset_top = 12
	top_right.add_theme_constant_override("separation", 7)
	top_right.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud_layer.add_child(top_right)

	var tr_row1 := HBoxContainer.new()
	tr_row1.alignment = BoxContainer.ALIGNMENT_END
	tr_row1.add_theme_constant_override("separation", 7)
	tr_row1.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_right.add_child(tr_row1)

	# Palette square icon button (C)
	var pal_wrap := PanelContainer.new()
	pal_wrap.mouse_filter = Control.MOUSE_FILTER_STOP
	ThemeManager.style_pill_bar(pal_wrap, 3, 3)
	_btn_color_top = _make_icon_btn("palette", 18, true, _t("editor.topBar.colorPanel", "专业调色 (C)"))
	_btn_color_top.toggled.connect(func(on):
		if is_safe_mode:
			_btn_color_top.set_pressed_no_signal(false)
			return
		_set_color_panel_visible(on)
	)
	pal_wrap.add_child(_btn_color_top)
	tr_row1.add_child(pal_wrap)

	# Visibility Cluster: Isolate / Hide / Show All
	var vis_bar := _make_seg_icon_bar()
	var vis_hb := vis_bar.get_child(0) as HBoxContainer
	_btn_iso = _make_icon_btn("isolate", 17, true, _t("editor.topBar.isolate", "隔离显示 (Shift+I)"))
	_btn_iso.toggled.connect(func(on): isolate_selected_on = on; rd_engine.set_isolate_selected(on))
	_btn_hide_top = _make_icon_btn("hide", 17, false, _t("editor.topBar.hide", "临时隐藏 (H)"))
	_btn_hide_top.pressed.connect(func(): _on_shortcut_action("hide_selected", null))
	_btn_showall_top = _make_icon_btn("show_all", 17, false, _t("editor.topBar.showAll", "全部显示 (Alt+H)"))
	_btn_showall_top.pressed.connect(func(): _on_shortcut_action("unhide_all", null))
	vis_hb.add_child(_btn_iso); vis_hb.add_child(_btn_hide_top); vis_hb.add_child(_btn_showall_top)
	tr_row1.add_child(vis_bar)

	# Viewport Helpers Cluster: Bounds Box / Infinite Grid / Snapshot F12
	var hlp_bar := _make_seg_icon_bar()
	var hlp_hb := hlp_bar.get_child(0) as HBoxContainer
	_btn_bounds_top = _make_icon_btn("bounds", 17, true, _t("editor.topBar.bounds", "模型边角框 (B)"))
	_btn_bounds_top.button_pressed = show_bounds_box
	_btn_bounds_top.toggled.connect(func(on): _set_bounds_visible(on))
	_btn_grid_top = _make_icon_btn("grid", 17, true, _t("editor.topBar.grid", "无限地面网格 (G)"))
	_btn_grid_top.button_pressed = show_grid
	_btn_grid_top.toggled.connect(func(on): _set_grid_visible(on))
	_btn_export_img_top = _make_icon_btn("camera_snap", 17, false, _t("editor.topBar.exportImg", "导出当前视图图片 (F12)"))
	_btn_export_img_top.pressed.connect(func(): _open_export_image_modal())
	hlp_hb.add_child(_btn_bounds_top); hlp_hb.add_child(_btn_grid_top); hlp_hb.add_child(_btn_export_img_top)
	tr_row1.add_child(hlp_bar)

	# Display Mode Attached Pill Dropdown (single clean frosted pill, zero double border,
	# zero left radio circle — selection ring wraps directly around the active mode indicator glyph!)
	_display_opt = StudioDropdown.new()
	_display_opt.use_pill_surface = true
	_display_opt.highlight_icon_ring = true
	_display_opt.pill_radius = 12
	_display_opt.control_font_size = 13
	_display_opt.icon_size = 14
	_display_opt.row_height = 34
	_display_opt.custom_minimum_size = Vector2(128, 34)
	_display_opt.set_popup_layer(_popup_layer)
	_populate_display_mode_dropdown()
	_display_opt.item_selected.connect(func(i):
		if not is_safe_mode:
			rd_engine.set_display_mode(i)
			_overdraw_legend.visible = false
			if _menu_bar != null: _menu_bar.sync_from_prefs(i)
	)
	tr_row1.add_child(_display_opt)

	# Dual Camera Mode Segmented Icon Switch (Orbit / Fly)
	var cam_bar := _make_seg_icon_bar()
	var cam_hb := cam_bar.get_child(0) as HBoxContainer
	_btn_cam_orbit = _make_icon_btn("cam_orbit", 18, true, _t("editor.topBar.camOrbit", "轨道相机 (V)"))
	_btn_cam_orbit.button_pressed = true
	_btn_cam_orbit.pressed.connect(func(): if _cam_ctrl.is_fly: _cam_ctrl.toggle_camera_mode())
	_btn_cam_fly = _make_icon_btn("cam_fly", 18, true, _t("editor.topBar.camFly", "漫游相机 (V)"))
	_btn_cam_fly.pressed.connect(func(): if not _cam_ctrl.is_fly: _cam_ctrl.toggle_camera_mode())
	cam_hb.add_child(_btn_cam_orbit); cam_hb.add_child(_btn_cam_fly)
	tr_row1.add_child(cam_bar)

	# Row 2 beneath Row 1: Conditional Fly Speed Bar + W / E / R Gizmo Icon Cluster
	var tr_row2 := HBoxContainer.new()
	tr_row2.alignment = BoxContainer.ALIGNMENT_END
	tr_row2.add_theme_constant_override("separation", 7)
	tr_row2.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_right.add_child(tr_row2)

	_fly_speed_box = PanelContainer.new()
	_fly_speed_box.visible = false
	_fly_speed_box.mouse_filter = Control.MOUSE_FILTER_STOP
	ThemeManager.style_pill_bar(_fly_speed_box, 10, 4)
	var fs_hb := HBoxContainer.new(); fs_hb.add_theme_constant_override("separation", 6)
	var fs_ico := TextureRect.new(); fs_ico.texture = EditorIcons.get_icon("fly_speed", 14); fs_ico.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED; fs_ico.modulate = ThemeManager.COL_ACCENT
	_fly_speed_lbl = Label.new(); _fly_speed_lbl.text = _t("editor.topBar.flySpeed", "速度"); _fly_speed_lbl.add_theme_font_size_override("font_size", 11); _fly_speed_lbl.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
	_fly_speed_slider = ClickableSlider.new()
	_fly_speed_slider.set_i18n(i18n)
	_fly_speed_slider.custom_minimum_size = Vector2(168, 20)
	_fly_speed_slider.setup(0.85, 0.08, 4.5, 0.05, 0.85, 2, " m/s", 1.0, 0.0, 56.0)
	_fly_speed_slider.tooltip_text = "漫游飞行速度（点击数值直接输入，双击轨道重置默认，支持滚轮微调）" if _is_zh() else "Fly speed (click readout to type, double-click track to reset, mouse wheel adjusts)"
	_fly_speed_slider.value_changed.connect(func(v): _cam_ctrl.set_fly_speed(v))
	fs_hb.add_child(fs_ico); fs_hb.add_child(_fly_speed_lbl); fs_hb.add_child(_fly_speed_slider)
	_fly_speed_box.add_child(fs_hb)
	tr_row2.add_child(_fly_speed_box)

	var giz_bar := _make_seg_icon_bar()
	var giz_hb := giz_bar.get_child(0) as HBoxContainer
	for pair in [["gizmo_translate", "translate", "移动 (W)"], ["gizmo_rotate", "rotate", "旋转 (E)"], ["gizmo_scale", "scale", "缩放 (R)"]]:
		var gb := _make_icon_btn(pair[0], 17, true, pair[2])
		var gmode: String = pair[1]
		gb.pressed.connect(func(): _on_shortcut_action("gizmo_mode", gmode))
		giz_hb.add_child(gb)
		_gizmo_btns[gmode] = gb
	tr_row2.add_child(giz_bar)

	# Row 3 beneath W / E / R cluster: Dedicated 96x96 Transparent 3D Axis Sphere (V1.9 #axis-gizmo 1:1!)
	_axis_gizmo = AxisGizmoWidget.new()
	top_right.add_child(_axis_gizmo)

	# ---- 2d. TOP-CENTER Stacked Non-Blocking Banners + Overdraw Legend ----
	var banner_stack := VBoxContainer.new()
	banner_stack.set_anchors_preset(PRESET_CENTER_TOP)
	banner_stack.offset_left = -310
	banner_stack.offset_right = 210
	banner_stack.offset_top = 56
	banner_stack.add_theme_constant_override("separation", 6)
	banner_stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud_layer.add_child(banner_stack)

	_overdraw_legend = _OverdrawLegendCls.new()
	_overdraw_legend.custom_minimum_size = Vector2(360, 42)
	_overdraw_legend.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	banner_stack.add_child(_overdraw_legend)

	_compat_banner = PanelContainer.new(); _compat_banner.visible = false; _compat_banner.mouse_filter = Control.MOUSE_FILTER_STOP
	_compat_banner.add_theme_stylebox_override("panel", ThemeManager.make_box(Color(0.20, 0.14, 0.06, 0.94), Color("#f59e0b"), 1, 10, 12, 7, 10))
	var cb_row := HBoxContainer.new(); cb_row.add_theme_constant_override("separation", 8)
	_compat_lbl = Label.new(); _compat_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL; _compat_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_compat_ok_btn = Button.new(); _compat_ok_btn.text = _t("editor.banners.gotIt", "知道了"); ThemeManager.style_micro_btn(_compat_ok_btn)
	_compat_ok_btn.pressed.connect(func(): _compat_banner.visible = false)
	cb_row.add_child(_compat_lbl); cb_row.add_child(_compat_ok_btn); _compat_banner.add_child(cb_row)
	banner_stack.add_child(_compat_banner)

	_safe_banner = PanelContainer.new(); _safe_banner.visible = false; _safe_banner.mouse_filter = Control.MOUSE_FILTER_STOP
	_safe_banner.add_theme_stylebox_override("panel", ThemeManager.make_box(Color(0.24, 0.10, 0.08, 0.95), Color("#ef4444"), 1, 10, 12, 7, 10))
	var sb_row := HBoxContainer.new(); sb_row.add_theme_constant_override("separation", 10)
	_safe_banner_lbl = Label.new()
	_safe_banner_lbl.text = _t("editor.banners.safeModeText", "性能应急保护已启用：已切换至「硬件中心点 + SH0」并冻结高耗能工具，保留基础选区、软删与保存功能。")
	_safe_banner_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_safe_banner_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_safe_banner_lbl.add_theme_font_size_override("font_size", 11)
	_safe_banner_exit_btn = Button.new(); _safe_banner_exit_btn.text = _t("editor.banners.exitSafeMode", "恢复完整模式")
	ThemeManager.style_primary_pill(_safe_banner_exit_btn, false)
	_safe_banner_exit_btn.pressed.connect(exit_safe_mode)
	sb_row.add_child(_safe_banner_lbl); sb_row.add_child(_safe_banner_exit_btn); _safe_banner.add_child(sb_row)
	banner_stack.add_child(_safe_banner)

	# ---- 2e. BOTTOM-CENTER Conditional Auto-Align Tilted Scene Banner (1:1 V1.9 .auto-align-prompt) ----
	_tilt_banner = PanelContainer.new(); _tilt_banner.visible = false; _tilt_banner.mouse_filter = Control.MOUSE_FILTER_STOP
	_tilt_banner.set_anchors_preset(PRESET_CENTER_BOTTOM)
	_tilt_banner.offset_left = -330; _tilt_banner.offset_right = 230
	_tilt_banner.offset_top = -158; _tilt_banner.offset_bottom = -88
	_tilt_banner.add_theme_stylebox_override("panel", ThemeManager.make_box(Color(0.086, 0.102, 0.133, 0.95), Color(0.976, 0.451, 0.086, 0.48), 1, 14, 14, 10, 20))
	var tb_row := HBoxContainer.new(); tb_row.add_theme_constant_override("separation", 14); tb_row.alignment = BoxContainer.ALIGNMENT_CENTER
	var tb_body := VBoxContainer.new(); tb_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL; tb_body.add_theme_constant_override("separation", 2)
	_tilt_title_lbl = Label.new()
	_tilt_title_lbl.add_theme_font_size_override("font_size", 12)
	_tilt_title_lbl.add_theme_color_override("font_color", Color("#fed7aa"))
	_tilt_desc_lbl = Label.new()
	_tilt_desc_lbl.add_theme_font_size_override("font_size", 11)
	_tilt_desc_lbl.add_theme_color_override("font_color", Color(0.886, 0.910, 0.941, 0.86))
	_tilt_desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tb_body.add_child(_tilt_title_lbl); tb_body.add_child(_tilt_desc_lbl)
	var tb_actions := HBoxContainer.new(); tb_actions.add_theme_constant_override("separation", 6); tb_actions.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_tilt_ok_btn = Button.new(); _tilt_ok_btn.focus_mode = Control.FOCUS_NONE
	ThemeManager.style_primary_pill(_tilt_ok_btn, false)
	_tilt_ok_btn.pressed.connect(func():
		_tilt_banner.visible = false
		if not is_safe_mode:
			_execute_auto_align(true)
	)
	_tilt_no_btn = Button.new(); _tilt_no_btn.focus_mode = Control.FOCUS_NONE
	ThemeManager.style_ctx_btn(_tilt_no_btn, false, 7, 10, 5)
	_tilt_no_btn.pressed.connect(func(): _tilt_banner.visible = false)
	tb_actions.add_child(_tilt_ok_btn); tb_actions.add_child(_tilt_no_btn)
	tb_row.add_child(tb_body); tb_row.add_child(tb_actions)
	_tilt_banner.add_child(tb_row)
	_update_tilt_banner_text()
	hud_layer.add_child(_tilt_banner)

	# ---- 2e-2. BOTTOM-CENTER Post-Load Automatic Outlier Detection Prompt Banner ----
	_outlier_banner = PanelContainer.new(); _outlier_banner.visible = false; _outlier_banner.mouse_filter = Control.MOUSE_FILTER_STOP
	_outlier_banner.set_anchors_preset(PRESET_CENTER_BOTTOM)
	_outlier_banner.offset_left = -380; _outlier_banner.offset_right = 300
	_outlier_banner.offset_top = -170; _outlier_banner.offset_bottom = -88
	_outlier_banner.add_theme_stylebox_override("panel", ThemeManager.make_box(Color(0.118, 0.063, 0.071, 0.96), Color(0.937, 0.267, 0.267, 0.76), 1, 14, 15, 11, 22))
	var ob_row := HBoxContainer.new(); ob_row.add_theme_constant_override("separation", 14); ob_row.alignment = BoxContainer.ALIGNMENT_CENTER
	var ob_body := VBoxContainer.new(); ob_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL; ob_body.add_theme_constant_override("separation", 3)
	_outlier_title_lbl = Label.new()
	_outlier_title_lbl.add_theme_font_size_override("font_size", 13)
	_outlier_title_lbl.add_theme_color_override("font_color", Color("#fecaca"))
	_outlier_desc_lbl = Label.new()
	_outlier_desc_lbl.add_theme_font_size_override("font_size", 11)
	_outlier_desc_lbl.add_theme_color_override("font_color", Color(0.94, 0.95, 0.97, 0.88))
	_outlier_desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	ob_body.add_child(_outlier_title_lbl); ob_body.add_child(_outlier_desc_lbl)
	var ob_actions := HBoxContainer.new(); ob_actions.add_theme_constant_override("separation", 7); ob_actions.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_outlier_clean_btn = Button.new(); _outlier_clean_btn.focus_mode = Control.FOCUS_NONE
	_outlier_clean_btn.custom_minimum_size = Vector2(0, 30)
	_outlier_clean_btn.add_theme_stylebox_override("normal", ThemeManager.make_box(Color("#dc2626"), Color("#f87171"), 1, 8, 12, 5))
	_outlier_clean_btn.add_theme_stylebox_override("hover", ThemeManager.make_box(Color("#ef4444"), Color("#fca5a5"), 1, 8, 12, 5))
	_outlier_clean_btn.add_theme_stylebox_override("pressed", ThemeManager.make_box(Color("#b91c1c"), Color("#f87171"), 1, 8, 12, 5))
	_outlier_clean_btn.add_theme_color_override("font_color", Color("#ffffff"))
	_outlier_clean_btn.add_theme_font_size_override("font_size", 12)
	_outlier_clean_btn.pressed.connect(_accept_outlier_cleanup)
	_outlier_select_btn = Button.new(); _outlier_select_btn.focus_mode = Control.FOCUS_NONE
	ThemeManager.style_ctx_btn(_outlier_select_btn, false, 7, 10, 5)
	_outlier_select_btn.pressed.connect(_select_detected_outliers_manual)
	_outlier_skip_btn = Button.new(); _outlier_skip_btn.focus_mode = Control.FOCUS_NONE
	ThemeManager.style_ctx_btn(_outlier_skip_btn, false, 7, 10, 5)
	_outlier_skip_btn.pressed.connect(_dismiss_outlier_prompt)
	ob_actions.add_child(_outlier_clean_btn); ob_actions.add_child(_outlier_select_btn); ob_actions.add_child(_outlier_skip_btn)
	ob_row.add_child(ob_body); ob_row.add_child(ob_actions)
	_outlier_banner.add_child(ob_row)
	_update_outlier_banner_text()
	hud_layer.add_child(_outlier_banner)

	# ---- 2f. Floating Draggable Smart Measurement Card (right of left rail) ----
	_measure_card = MeasureCardPanel.new()
	_measure_card.set_i18n(i18n)
	_measure_card.position = Vector2(92, 62)
	hud_layer.add_child(_measure_card)

	# ---- 2g. Floating Right Panel Stack (#right-panel, 310px cards + soft shadow margin) ----
	_scene_history_panel = SceneHistoryPanel.new()
	_scene_history_panel.set_anchors_preset(PRESET_RIGHT_WIDE)
	_scene_history_panel.offset_left = -330
	_scene_history_panel.offset_right = -6
	_scene_history_panel.offset_top = 10
	_scene_history_panel.offset_bottom = -40
	hud_layer.add_child(_scene_history_panel)
	_scene_history_panel.set_i18n(i18n)
	_color_panel = _scene_history_panel.color_panel

	# ---- 2h. BOTTOM-CENTER Dual-Stack Context Toolbar (#context-bar-stack, elevated & enlarged) ----
	_context_bar = EditorContextBar.new()
	_context_bar.set_anchors_preset(PRESET_CENTER_BOTTOM)
	_context_bar.offset_left = -520
	_context_bar.offset_right = 360
	_context_bar.offset_top = -316
	_context_bar.offset_bottom = -88
	hud_layer.add_child(_context_bar)
	_context_bar.setup(_popup_layer, i18n)
	_context_bar.footprint_enabled = (prefs.footprint_scale > 0.01)

	# ---- 2i. BOTTOM-LEFT Ambient Tool Guide & BOTTOM-RIGHT Configurable Perf HUD ----
	_guide_wrap = PanelContainer.new()
	_guide_wrap.set_anchors_preset(PRESET_BOTTOM_LEFT)
	_guide_wrap.grow_horizontal = Control.GROW_DIRECTION_END
	_guide_wrap.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_guide_wrap.offset_left = 14; _guide_wrap.offset_bottom = -8; _guide_wrap.offset_top = -64; _guide_wrap.offset_right = 380
	_guide_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ThemeManager.style_ambient_pill(_guide_wrap)
	_guide_lbl = Label.new()
	_guide_lbl.custom_minimum_size = Vector2(340, 0)
	_guide_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_guide_lbl.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_guide_lbl.add_theme_font_size_override("font_size", 10)
	_guide_lbl.add_theme_color_override("font_color", Color(0.84, 0.88, 0.93, 0.72))
	_guide_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_guide_wrap.add_child(_guide_lbl)
	hud_layer.add_child(_guide_wrap)

	_perf_wrap = PanelContainer.new()
	_perf_wrap.visible = false
	_perf_wrap.set_anchors_preset(PRESET_BOTTOM_RIGHT)
	_perf_wrap.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_perf_wrap.offset_right = -12; _perf_wrap.offset_bottom = -10; _perf_wrap.offset_top = -34; _perf_wrap.offset_left = -12
	_perf_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ThemeManager.style_ambient_pill(_perf_wrap)
	_perf_hud_lbl = Label.new()
	_perf_hud_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_perf_hud_lbl.add_theme_font_size_override("font_size", 10)
	_perf_hud_lbl.add_theme_color_override("font_color", Color(0.73, 0.78, 0.84, 0.68))
	_perf_hud_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_perf_wrap.add_child(_perf_hud_lbl)
	hud_layer.add_child(_perf_wrap)

	# =========================================================================
	# DEDICATED FULL-WIDTH 30px BOTTOM STATUS BAR (#status-bar)
	# =========================================================================
	var status_bar := PanelContainer.new()
	status_bar.custom_minimum_size = Vector2(0, 30)
	status_bar.add_theme_stylebox_override("panel", ThemeManager.make_box(Color("#101216"), ThemeManager.COL_BORDER, 1, 0, 14, 3))
	var st_row := HBoxContainer.new(); st_row.add_theme_constant_override("separation", 14)
	status_bar.add_child(st_row)

	var coord_pill := PanelContainer.new()
	coord_pill.add_theme_stylebox_override("panel", ThemeManager.make_box(Color(0.23, 0.51, 0.96, 0.20), Color(0.23, 0.51, 0.96, 0.55), 1, 4, 6, 1))
	_coord_badge_lbl = Label.new()
	_coord_badge_lbl.text = _t("editor.statusBar.coordBadge", "+Y 朝上")
	_coord_badge_lbl.add_theme_font_size_override("font_size", 10)
	_coord_badge_lbl.add_theme_color_override("font_color", Color("#93c5fd"))
	coord_pill.add_child(_coord_badge_lbl)
	st_row.add_child(coord_pill)

	_status_lbl = Label.new()
	_status_lbl.text = _t("editor.statusBar.ready", "就绪")
	_status_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status_lbl.clip_text = true
	_status_lbl.add_theme_font_size_override("font_size", 11)
	_status_lbl.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
	st_row.add_child(_status_lbl)

	var stats_right := HBoxContainer.new(); stats_right.add_theme_constant_override("separation", 14)
	_stat_total_lbl = Label.new(); _stat_total_lbl.add_theme_font_size_override("font_size", 11); _stat_total_lbl.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
	_stat_selected_wrap = HBoxContainer.new(); _stat_selected_wrap.visible = false
	_stat_selected_lbl = Label.new(); _stat_selected_lbl.add_theme_font_size_override("font_size", 11); _stat_selected_lbl.add_theme_color_override("font_color", Color("#fdba74"))
	_stat_selected_wrap.add_child(_stat_selected_lbl)
	_stat_deleted_lbl = Label.new(); _stat_deleted_lbl.add_theme_font_size_override("font_size", 11); _stat_deleted_lbl.add_theme_color_override("font_color", ThemeManager.COL_MUTED)
	stats_right.add_child(_stat_total_lbl); stats_right.add_child(_stat_selected_wrap); stats_right.add_child(_stat_deleted_lbl)
	st_row.add_child(stats_right)
	outer.add_child(status_bar)

	# Popups (ColorWheelPicker, Smart Right-Click ContextMenu & RichTooltipManager live in _popup_layer!)
	_color_wheel = ColorWheelPicker.new()
	_popup_layer.add_child(_color_wheel)
	_color_wheel.set_i18n(i18n)

	_vp_ctx_menu = ViewportContextMenu.new()
	_vp_ctx_menu.setup(_popup_layer, i18n)
	_vp_ctx_menu.action_triggered.connect(_on_vp_ctx_action)

	_rich_tooltip = RichTooltipManager.new()
	_rich_tooltip.setup(_popup_layer)

	_file_dialog = FileDialog.new()
	_file_dialog.use_native_dialog = true
	_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_file_dialog.file_selected.connect(_on_file_dialog_selected)
	_file_dialog.dir_selected.connect(_on_file_dialog_dir_selected)
	_file_dialog.canceled.connect(func(): _return_to_workbench_after_save = false)
	add_child(_file_dialog)

func _make_seg_icon_bar() -> PanelContainer:
	var p := PanelContainer.new()
	p.mouse_filter = Control.MOUSE_FILTER_STOP
	ThemeManager.style_pill_bar(p, 3, 3)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 2)
	p.add_child(hb)
	return p

func _make_icon_btn(icon_name: String, px: int, toggle: bool, tip: String) -> Button:
	var b := Button.new()
	b.icon = EditorIcons.get_icon(icon_name, px)
	b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.toggle_mode = toggle
	b.focus_mode = Control.FOCUS_NONE
	b.tooltip_text = tip
	b.custom_minimum_size = Vector2(30, 28)
	ThemeManager.style_ghost_btn(b, 7, 4, 4)
	return b

func _populate_display_mode_dropdown() -> void:
	if _display_opt == null: return
	var cur := _display_opt.selected if _display_opt.item_count > 0 else 0
	_display_opt.clear()
	_display_opt.add_icon_item(EditorIcons.get_icon("display_splat", 14), _t("editor.displayModes.splat", "泼溅模式"))
	_display_opt.add_icon_item(EditorIcons.get_icon("display_centers", 14), _t("editor.displayModes.centers", "中心模式"))
	_display_opt.add_icon_item(EditorIcons.get_icon("display_rings", 14), _t("editor.displayModes.rings", "环模式"))
	_display_opt.selected = clampi(cur, 0, 2)

func _ensure_drag_meta_snap(slot: String) -> void:
	if session != null and not _drag_meta_snaps.has(slot):
		_drag_meta_snaps[slot] = session.snapshot_meta_json()

func _commit_drag_meta_snap(slot: String, label: String, group_tag: String = "") -> bool:
	if session == null or not _drag_meta_snaps.has(slot):
		return false
	var snap: String = String(_drag_meta_snaps[slot])
	_drag_meta_snaps.erase(slot)
	return session.commit_meta_snapshot(snap, label, group_tag)

func _sync_surviving_object_selection() -> void:
	if session == null:
		return
	var objs := session.get_objects()
	var valid: Dictionary = {}
	for o in objs:
		valid[int(o.get("id", 0))] = true
	var cleaned := PackedInt32Array()
	for x in selected_obj_ids:
		if valid.has(x) and not cleaned.has(x):
			cleaned.append(x)
	if cleaned.is_empty() and not objs.is_empty():
		var fallback_id := int(objs[0].get("id", 0))
		cleaned.append(fallback_id)
		active_obj_id = fallback_id
	elif not valid.has(active_obj_id):
		active_obj_id = cleaned[0] if not cleaned.is_empty() else 0
	selected_obj_ids = cleaned
	if rd_engine != null:
		rd_engine.set_grade_target_objects(selected_obj_ids)

func _connect_signals() -> void:
	# MenuBar signals
	_menu_bar.action_triggered.connect(_on_shortcut_action)
	_menu_bar.frame_pacing_changed.connect(_on_frame_pacing_changed)
	_menu_bar.render_option_changed.connect(_on_render_option_changed)
	_menu_bar.perf_fields_changed.connect(func(_f):
		if telemetry != null and not telemetry.last_snapshot.is_empty():
			_on_telemetry_updated(telemetry.last_snapshot)
	)
	_menu_bar.tooltip_settings_changed.connect(func():
		if _rich_tooltip != null and prefs != null:
			_rich_tooltip.apply_prefs(prefs)
	)

	# Left Tool Rail signals
	_tool_rail.tool_selected.connect(func(tid):
		if tid == "browse":
			_on_shortcut_action("tool_browse_toggle", null)
		else:
			_on_shortcut_action("select_tool", tid)
	)
	_tool_rail.local_space_toggled.connect(func(): _on_shortcut_action("toggle_coord_space", null))
	_tool_rail.bounds_center_toggled.connect(func(): _on_shortcut_action("toggle_bounds_center", null))

	# Modals signals
	_modals.export_image_confirmed.connect(func(w, h, tr, hh):
		_pending_export_img = {"w": w, "h": h, "transparent": tr, "hide_helpers": hh}
		_open_file_dialog("export_screenshot", FileDialog.FILE_MODE_SAVE_FILE, ["*.png ; PNG Image"])
	)
	_modals.overwrite_save_confirmed.connect(func(ids: PackedInt32Array):
		_pending_overwrite_ids = ids.duplicate()
		_open_file_dialog("save_recipe", FileDialog.FILE_MODE_SAVE_FILE, ["*.json ; Recipe JSON"])
	)
	_modals.save_as_confirmed.connect(func(mode, fmt, bake):
		var sh_deg := _modals.selected_export_sh_degree if _modals != null else rd_engine.get_active_sh_degree()
		_pending_save_as = {"mode": mode, "fmt": fmt, "bake": bake, "sh_degree": sh_deg}
		if mode == "per-object" or mode == "per-group":
			_open_file_dialog("export_batch_dir", FileDialog.FILE_MODE_OPEN_DIR, PackedStringArray())
		elif fmt == ".spz":
			_open_file_dialog("export_spz", FileDialog.FILE_MODE_SAVE_FILE, ["*.spz ; Niantic SPZ"])
		elif fmt == ".json":
			_pending_overwrite_ids = PackedInt32Array()
			_open_file_dialog("save_recipe", FileDialog.FILE_MODE_SAVE_FILE, ["*.json ; Recipe JSON"])
		else:
			_open_file_dialog("export_ply", FileDialog.FILE_MODE_SAVE_FILE, ["*.ply ; Lossless 3DGS PLY"])
	)
	_modals.exit_workbench_choice.connect(_on_exit_workbench_choice)

	# Overlay, Axis Sphere & Camera signals
	_axis_gizmo.axis_clicked.connect(func(d): _cam_ctrl.snap_to_axis_view(d))
	_overlay.axis_sphere_clicked.connect(func(d): _cam_ctrl.snap_to_axis_view(d))
	_overlay.split_x_dragged.connect(func(nx): rd_engine.set_split_compare(true, nx))

	_cam_ctrl.mode_changed.connect(func(fly):
		shortcuts.is_fly_mode = fly
		_btn_cam_orbit.set_pressed_no_signal(not fly)
		_btn_cam_fly.set_pressed_no_signal(fly)
		var was_vis := _fly_speed_box.visible
		_fly_speed_box.visible = fly
		if fly and not was_vis:
			UiMotion.pop_down(_fly_speed_box, 0.14)
	)
	_cam_ctrl.fly_speed_config_changed.connect(func(cfg: Dictionary):
		var mn := float(cfg.get("min", 0.08))
		var mx := float(cfg.get("max", 4.5))
		var st := float(cfg.get("step", 0.05))
		var v := float(cfg.get("value", 0.85))
		var def_v := float(cfg.get("default", v))
		_fly_speed_slider.setup(v, mn, mx, st, def_v, 2, " m/s", 1.0, 0.0, 56.0)
	)
	_cam_ctrl.fly_speed_changed.connect(func(spd, _def):
		_fly_speed_slider.set_value_no_signal(spd)
	)
	_cam_ctrl.double_clicked_viewport.connect(_on_double_click_viewport)
	_cam_ctrl.right_clicked_short.connect(_on_right_click_short)

	_gizmo.dragging_changed.connect(func(drag: bool):
		rd_engine.set_camera_dragging(drag)
		if drag:
			_multi_drag_start_xforms.clear()
			if _vol_mgr == null or _vol_mgr.selected_id < 0:
				_ensure_drag_meta_snap("transform")
				var tids := selected_obj_ids if selected_obj_ids.size() > 0 else PackedInt32Array([active_obj_id])
				for oid in tids:
					_multi_drag_start_xforms[oid] = session.get_object_transform(oid)
		else:
			_multi_drag_start_xforms.clear()
			_update_bounds_visual(false)
			rd_engine.invalidate_render_cache()
	)
	_gizmo.transform_changed.connect(func(xf, committed):
		if _vol_mgr != null and _vol_mgr.selected_id >= 0:
			_vol_mgr.set_node_world_transform(_vol_mgr.selected_id, xf, committed, "Transform Volume")
			_scene_history_panel.sync_transform_fields(xf)
			rd_engine.invalidate_render_cache()
			if committed: _refresh_history()
			return
		var tids := selected_obj_ids if selected_obj_ids.size() > 0 else PackedInt32Array([active_obj_id])
		if not committed:
			_ensure_drag_meta_snap("transform")
		if tids.size() > 1:
			var delta_xf: Transform3D = xf * _gizmo.get_drag_start_xform().affine_inverse()
			var batch_xfs: Array = []
			for oid in tids:
				var sxf: Transform3D = _multi_drag_start_xforms.get(oid, session.get_object_transform(oid))
				batch_xfs.append(delta_xf * sxf)
			session.set_objects_transforms_batch(tids, batch_xfs, false, "")
			if committed:
				if not _commit_drag_meta_snap("transform", "变换物体组" if _is_zh() else "Transform Objects", "transform"):
					session.set_objects_transforms_batch(tids, batch_xfs, true, "Transform Objects")
		else:
			session.set_object_transform(active_obj_id, xf, false)
			if committed:
				if not _commit_drag_meta_snap("transform", "变换物体" if _is_zh() else "Transform", "transform"):
					session.set_object_transform(active_obj_id, _gizmo.get_drag_start_xform(), false)
					session.set_object_transform(active_obj_id, xf, true)
		rd_engine.invalidate_pick_cache()
		_scene_history_panel.sync_transform_fields(xf)
		_update_bounds_visual(not committed)
		if committed: _refresh_history()
	)
	_gizmo.ctrl_duplicate_requested.connect(func():
		if _vol_mgr != null and _vol_mgr.selected_id >= 0:
			var cur_n := _vol_mgr.get_node_by_id(_vol_mgr.selected_id)
			var pgid := _vol_mgr.get_parent_group_id(cur_n)
			_vol_mgr.duplicate_node(_vol_mgr.selected_id, pgid, -1)
			return
		# Atomic Ctrl+Drag object duplicate: preserves transforms & extra splats, NEVER clobbers point selection!
		var tids := selected_obj_ids if selected_obj_ids.size() > 0 else PackedInt32Array([active_obj_id])
		var new_ids: PackedInt32Array = session.duplicate_objects(tids, "Ctrl+拖拽复制" if _is_zh() else "Duplicate")
		if new_ids.size() > 0:
			selected_obj_ids = new_ids
			active_obj_id = new_ids[0]
			_drag_meta_snaps.erase("transform")
			_ensure_drag_meta_snap("transform")
			_multi_drag_start_xforms.clear()
			for oid in new_ids:
				_multi_drag_start_xforms[oid] = session.get_object_transform(oid)
			var pxf := session.get_object_transform(active_obj_id)
			_gizmo.sync_target(pxf, _gizmo.pivot_world)
			rd_engine.set_grade_target_objects(selected_obj_ids)
			_refresh_all_panels()
			_update_bounds_visual(true)
			_set_status(("已复制 %d 个物体并拖拽移动" if _is_zh() else "Duplicated %d object(s)") % new_ids.size())
	)

	_vol_mgr.volumes_changed.connect(func(record_undo: bool, label: String):
		var lbl := label if not label.is_empty() else "Volumes"
		var vj := _vol_mgr.export_json()
		if not record_undo:
			_ensure_drag_meta_snap("volume")
			session.set_volumes_json(vj, false, "")
		else:
			if _drag_meta_snaps.has("volume"):
				session.set_volumes_json(vj, false, "")
				_commit_drag_meta_snap("volume", lbl, "volume")
			else:
				session.set_volumes_json(vj, true, lbl)
		_scene_history_panel.refresh_volumes(_vol_mgr.items, _vol_mgr.selected_id, _vol_mgr)
		if _vol_mgr.selected_id >= 0:
			var vxf := _vol_mgr.get_node_world_transform(_vol_mgr.selected_id)
			_scene_history_panel.sync_transform_fields(vxf)
			_gizmo.sync_target(vxf, vxf.origin)
		_sync_context_bar_and_rebuild()
		if record_undo: _refresh_history()
		rd_engine.invalidate_render_cache()
	)
	_vol_mgr.selection_changed.connect(func(vid: int):
		_scene_history_panel.refresh_volumes(_vol_mgr.items, vid, _vol_mgr)
		_sync_gizmo_and_transform_for_active_target(false)
		_sync_context_bar_and_rebuild()
		rd_engine.invalidate_render_cache()
	)

	# SceneHistoryPanel signals
	var shp := _scene_history_panel
	shp.objects_selection_changed.connect(func(sel_ids: PackedInt32Array, primary_oid: int):
		selected_obj_ids = sel_ids.duplicate()
		active_obj_id = primary_oid
		if _vol_mgr != null:
			_vol_mgr.clear_selection()
		rd_engine.set_grade_target_objects(selected_obj_ids)
		_gizmo.sync_target(session.get_object_transform(primary_oid), _get_active_world_bounds_center())
		shp.sync_transform_fields(session.get_object_transform(primary_oid))
		shp.refresh_objects(session.get_objects(), active_obj_id, selected_obj_ids, session.get_object_groups())
		if selected_obj_ids.size() > 1:
			shp.set_transform_target_name(("已选 %d 个物体" if _is_zh() else "%d Objects") % selected_obj_ids.size())
		else:
			for o in session.get_objects():
				if int(o.get("id", -1)) == primary_oid:
					shp.set_transform_target_name(String(o.get("name", "主场景")))
					break
		_refresh_counts_and_history()
		_update_bounds_visual()
	)
	shp.object_selection_cleared.connect(func():
		selected_obj_ids = PackedInt32Array()
		active_obj_id = 0
		rd_engine.set_grade_target_objects(PackedInt32Array())
		shp.refresh_objects(session.get_objects(), -1, PackedInt32Array(), session.get_object_groups())
		shp.set_transform_target_name(_t("editor.scene.allObjectsShort", "全部物体") if _is_zh() else "All Objects")
		_refresh_counts_and_history()
		_update_bounds_visual()
	)
	shp.object_visibility_toggled.connect(func(oid, vis):
		_solo_saved_vis.clear()
		shp.set_solo_object_id(-1)
		session.set_object_visible(oid, vis)
		_refresh_all_panels()
		_update_bounds_visual()
	)
	shp.object_solo_requested.connect(func(solo_oid):
		var objs := session.get_objects()
		var ids := PackedInt32Array()
		var vis_arr: Array = []
		if solo_oid >= 0:
			if _solo_saved_vis.is_empty():
				for o in objs:
					_solo_saved_vis[int(o.get("id", 0))] = bool(o.get("visible", true))
			for o in objs:
				var oid := int(o.get("id", 0))
				ids.append(oid)
				vis_arr.append(oid == solo_oid)
			session.set_objects_visible_batch(ids, vis_arr, "独显物体" if _is_zh() else "Solo Object")
		else:
			for o in objs:
				var oid := int(o.get("id", 0))
				ids.append(oid)
				vis_arr.append(bool(_solo_saved_vis.get(oid, true)))
			_solo_saved_vis.clear()
			session.set_objects_visible_batch(ids, vis_arr, "退出独显" if _is_zh() else "Exit Solo")
		_refresh_all_panels()
		_update_bounds_visual()
	)
	shp.object_renamed.connect(func(oid, nm):
		session.rename_object(oid, nm)
		_refresh_all_panels()
	)
	shp.object_deleted.connect(func(oid):
		if session.delete_object(oid):
			_sync_surviving_object_selection()
			_refresh_all_panels()
			_update_bounds_visual()
	)
	shp.objects_delete_requested.connect(func(ids: PackedInt32Array):
		if session.delete_objects_batch(ids):
			_sync_surviving_object_selection()
			_refresh_all_panels()
			_update_bounds_visual()
	)
	shp.object_split_requested.connect(func(): _on_shortcut_action("split_selection_object", null))
	shp.object_duplicate_requested.connect(func(): _on_shortcut_action("duplicate_selection_object", null))
	shp.object_merge_requested.connect(func(ids):
		if session.merge_objects(ids, "Merged"):
			active_obj_id = ids[0]
			selected_obj_ids = PackedInt32Array([active_obj_id])
			rd_engine.set_grade_target_objects(selected_obj_ids)
			_refresh_all_panels()
			_update_bounds_visual()
	)
	shp.object_group_requested.connect(func(ids: PackedInt32Array):
		if ids.size() >= 1:
			var gid: int = session.create_object_group(ids, "物体组" if _is_zh() else "Object Group")
			if gid >= 0:
				_refresh_all_panels()
				_set_status(("已将 %d 个物体打组" if _is_zh() else "Grouped %d objects") % ids.size())
	)
	shp.object_ungroup_requested.connect(func(ids: PackedInt32Array):
		var grps := session.get_object_groups()
		var target_gids: Array[int] = []
		for g in grps:
			var gid := int(g.get("id", -1))
			if ids.size() == 1 and ids[0] == gid:
				target_gids.append(gid)
		if target_gids.is_empty():
			for o in session.get_objects():
				var oid := int(o.get("id", 0))
				var ogid := int(o.get("group_id", -1))
				if ogid >= 0 and ids.has(oid) and not target_gids.has(ogid):
					target_gids.append(ogid)
		for gid in target_gids:
			session.ungroup_object_group(gid)
		if not target_gids.is_empty():
			_refresh_all_panels()
			_set_status("已解组物体分组" if _is_zh() else "Ungrouped object group")
	)
	shp.object_group_renamed.connect(func(gid: int, nm: String):
		session.rename_object_group(gid, nm)
		_refresh_all_panels()
	)
	shp.object_group_visibility_toggled.connect(func(gid: int, vis: bool):
		session.set_object_group_visible(gid, vis)
		_refresh_all_panels()
		_update_bounds_visual()
	)
	shp.object_group_collapse_toggled.connect(func(gid: int, col: bool):
		session.set_object_group_collapsed(gid, col)
		_refresh_all_panels()
	)
	shp.object_group_deleted.connect(func(gid: int):
		session.delete_object_group(gid)
		_refresh_all_panels()
	)
	shp.object_moved_to_group.connect(func(oid: int, gid: int):
		session.move_object_to_group(oid, gid)
		_refresh_all_panels()
	)
	shp.object_reordered.connect(func(oid: int, tidx: int):
		session.reorder_object(oid, tidx)
		_refresh_all_panels()
	)
	shp.object_ctrl_drag_duplicated.connect(func(ids: PackedInt32Array):
		var new_ids: PackedInt32Array = session.duplicate_objects(ids, "复制物体" if _is_zh() else "Duplicate Object")
		if new_ids.size() > 0:
			selected_obj_ids = new_ids
			active_obj_id = new_ids[0]
			rd_engine.set_grade_target_objects(selected_obj_ids)
			_refresh_all_panels()
			_update_bounds_visual()
	)
	shp.volume_add_requested.connect(func(kind):
		var b := session.get_bounds()
		_vol_mgr.add_volume(kind, b["center"], float(b["span"]), "union")
	)
	shp.volume_selected.connect(func(vid, multi): _vol_mgr.select_node(vid, multi))
	shp.volume_toggled.connect(func(vid): _vol_mgr.toggle_node_enabled(vid))
	shp.volume_visibility_toggled.connect(func(vid): _vol_mgr.toggle_node_visible(vid))
	shp.volume_bool_op_changed.connect(func(vid, op): _vol_mgr.set_node_bool_op(vid, op))
	shp.volume_deleted.connect(func(vid):
		if _vol_mgr.is_group_id(vid): _vol_mgr.remove_group(vid)
		else: _vol_mgr.remove_volume(vid)
	)
	shp.volume_group_requested.connect(func(ids):
		var grp := _vol_mgr.create_group_from_ids(ids)
		if not grp.is_empty():
			_set_status(("已创建包裹体分组：%s (%d 项)" if _is_zh() else "Grouped %d volumes into %s") % [String(grp["name"]), (grp["child_ids"] as Array).size()])
	)
	shp.volume_ungroup_requested.connect(func(gid):
		if _vol_mgr.ungroup(gid):
			_set_status("已解组包裹体分组" if _is_zh() else "Ungrouped volume group")
	)
	shp.volume_merge_requested.connect(func(ids):
		var grp := _vol_mgr.merge_nodes_into_union_group(ids)
		if not grp.is_empty():
			_set_status(("已合并为相加组：%s" if _is_zh() else "Merged into %s") % String(grp["name"]))
	)
	shp.volume_wrap_requested.connect(func(gid):
		var outer := _vol_mgr.wrap_group_in_new_parent(gid)
		if not outer.is_empty():
			_set_status(("已套入外层嵌套组：%s" if _is_zh() else "Wrapped in %s") % String(outer["name"]))
	)
	shp.volume_duplicate_requested.connect(func(nid):
		var n := _vol_mgr.get_node_by_id(nid)
		_vol_mgr.duplicate_node(nid, _vol_mgr.get_parent_group_id(n), -1)
	)
	shp.volume_renamed.connect(func(nid, nm): _vol_mgr.rename_node(nid, nm))
	shp.volume_collapse_toggled.connect(func(gid): _vol_mgr.toggle_group_collapsed(gid))
	shp.volume_move_requested.connect(func(nid, tpid, tidx): _vol_mgr.move_node(nid, tpid, tidx))
	shp.volume_delete_multi_requested.connect(func(ids): _vol_mgr.remove_nodes(ids))
	shp.precision_transform_changed.connect(func(xf, committed):
		if _vol_mgr != null and _vol_mgr.selected_id >= 0:
			_vol_mgr.set_node_world_transform(_vol_mgr.selected_id, xf, committed, "Transform Volume")
			_gizmo.sync_target(xf, xf.origin)
			rd_engine.invalidate_render_cache()
			if committed: _refresh_history()
			return
		# When Pivot Edit Mode is active, Position fields move ONLY the Gizmo pivot origin!
		if _gizmo.pivot_edit_mode:
			_gizmo.set_pivot(xf.origin)
			rd_engine.invalidate_render_cache()
			return
		if not committed:
			_ensure_drag_meta_snap("transform")
		var tids := selected_obj_ids if selected_obj_ids.size() > 0 else PackedInt32Array([active_obj_id])
		if tids.size() > 1:
			var cur_p := session.get_object_transform(active_obj_id)
			var delta_xf: Transform3D = xf * cur_p.affine_inverse()
			var batch_xfs: Array = []
			for oid in tids:
				batch_xfs.append(delta_xf * session.get_object_transform(oid))
			session.set_objects_transforms_batch(tids, batch_xfs, false, "")
			if committed:
				if not _commit_drag_meta_snap("transform", "数值变换物体组" if _is_zh() else "Transform Objects", "transform"):
					session.set_objects_transforms_batch(tids, batch_xfs, true, "Transform Objects")
		else:
			if committed and not _drag_meta_snaps.has("transform"):
				session.set_object_transform(active_obj_id, xf, true, "数值变换" if _is_zh() else "Transform")
			else:
				session.set_object_transform(active_obj_id, xf, false)
				if committed:
					_commit_drag_meta_snap("transform", "数值变换" if _is_zh() else "Transform", "transform")
		rd_engine.invalidate_pick_cache()
		_gizmo.sync_target(xf, _get_active_world_bounds_center())
		_update_bounds_visual(not committed)
		if committed: _refresh_history()
	)
	shp.pivot_edit_toggled.connect(func(on):
		if on:
			if active_tool != "browse":
				_select_tool("browse")
			if _vol_mgr != null and _vol_mgr.selected_id >= 0:
				_vol_mgr.clear_selection()
			_tool_rail.set_browse_explicitly_off(false)
			_gizmo.show_mode("translate")
		_gizmo.set_pivot_edit_mode(on)
		shp.set_pivot_edit_active(on)
		_tool_rail.sync_space_toggles(_gizmo.local_space, _gizmo.bounds_center_mode)
		for k in _gizmo_btns.keys(): _gizmo_btns[k].set_pressed_no_signal(_gizmo.visible and _gizmo.mode == k)
		rd_engine.invalidate_render_cache()
	)
	shp.uniform_scale_toggled.connect(func(on): _gizmo.uniform_scale_lock = on)
	shp.transform_reset_requested.connect(func(chan):
		if _vol_mgr != null and _vol_mgr.selected_id >= 0:
			_vol_mgr.reset_node_transform_channel(_vol_mgr.selected_id, chan)
			var vxf := _vol_mgr.get_node_world_transform(_vol_mgr.selected_id)
			_gizmo.sync_target(vxf, vxf.origin)
			_scene_history_panel.sync_transform_fields(vxf)
			rd_engine.invalidate_render_cache()
			return
		var tids := selected_obj_ids if selected_obj_ids.size() > 0 else PackedInt32Array([active_obj_id])
		var batch_xfs: Array = []
		for oid in tids:
			var xf := session.get_object_transform(oid)
			if chan == "pos": xf.origin = Vector3.ZERO
			elif chan == "rot":
				var s := Vector3(xf.basis.x.length(), xf.basis.y.length(), xf.basis.z.length())
				xf.basis = Basis.from_scale(s)
			elif chan == "scl": xf.basis = xf.basis.orthonormalized()
			batch_xfs.append(xf)
		session.set_objects_transforms_batch(tids, batch_xfs, true, "重置变换" if _is_zh() else "Reset Transform")
		rd_engine.invalidate_pick_cache()
		_gizmo.sync_target(session.get_object_transform(active_obj_id), _get_active_world_bounds_center())
		_refresh_all_panels()
		_update_bounds_visual()
	)
	shp.history_jump_requested.connect(func(cur):
		cancel_transform_anim(false)
		_align_applied_state = {}
		_context_bar.align_completed = false
		_context_bar.align_is_flipped = false
		_drag_meta_snaps.clear()
		_solo_saved_vis.clear()
		shp.set_solo_object_id(-1)
		session.jump_to_history(cur)
		_sync_surviving_object_selection()
		_vol_mgr.import_json(session.get_volumes_json(), false)
		_sync_measure_after_history()
		_sync_color_grade_after_history()
		_refresh_all_panels()
		_update_bounds_visual()
		_sync_context_bar_and_rebuild()
		rd_engine.invalidate_render_cache()
	)

	# ColorGradePanel signals (Bulletproof 1-Step Undo across all continuous drags + Scoped Grading!)
	_color_panel.grade_changed.connect(func(g, committed):
		var g_store: Dictionary = g.duplicate(true)
		var cnts := session.get_counts()
		g_store["selectionOnly"] = int(cnts.get("selected", 0)) > 0
		var tid_arr: Array = []
		for x in selected_obj_ids: tid_arr.append(x)
		g_store["targetObjectIds"] = tid_arr
		rd_engine.set_grade_target_objects(selected_obj_ids)
		rd_engine.set_color_grade_dict(g_store)
		var g_json := JSON.stringify(g_store)
		if not committed:
			_ensure_drag_meta_snap("color")
			session.set_color_grade_json(g_json, false, "")
		else:
			if _drag_meta_snaps.has("color"):
				session.set_color_grade_json(g_json, false, "")
				_commit_drag_meta_snap("color", "专业调色" if _is_zh() else "Color Grade", "color")
			else:
				session.set_color_grade_json(g_json, true, "专业调色" if _is_zh() else "Color Grade")
			_refresh_history()
	)
	_color_panel.wb_eyedropper_requested.connect(func():
		_set_color_pick_mode("" if color_pick_mode == "wb" else "wb")
	)
	_color_panel.point_color_eyedropper_requested.connect(func():
		_set_color_pick_mode("" if color_pick_mode == "point_color" else "point_color")
	)
	_color_panel.split_compare_toggled.connect(func(on):
		_overlay.split_enabled = on
		_color_panel.sync_split_button(on)
		rd_engine.set_split_compare(on, _overlay.split_x_norm)
	)
	_color_panel.raw_hold_changed.connect(_on_raw_preview_held)
	_color_panel.lut_selected.connect(func(path):
		if path.is_empty(): rd_engine.clear_lut()
		else: rd_engine.load_lut_png(ProjectSettings.globalize_path(path))
	)

	# ContextBar signals
	_context_bar.brush_radius_changed.connect(func(r):
		_overlay.brush_radius = r
		_overlay.queue_redraw()
	)
	_context_bar.visible_only_changed.connect(func(on):
		_set_status(("只选可见点 -> 开启（R32UI 表面遮挡）" if on else "只选可见点 -> 关闭（穿透选择）") if _is_zh() else ("Visible-Only -> ON" if on else "Visible-Only -> OFF"))
	)
	_context_bar.footprint_toggled.connect(func(on):
		var sc := 1.4832 if on else 0.0
		prefs.footprint_scale = sc; prefs.save_to_disk()
		rd_engine.set_selection_footprint_scale(sc)
		_menu_bar.sync_from_prefs(rd_engine.get_display_mode())
	)
	_context_bar.eyedropper_tol_changed.connect(func(_tol):
		if _context_bar.eyedropper_has_picked:
			_apply_eyedropper_selection(_eyedropper_last_op, true)
	)
	_context_bar.eyedropper_space_changed.connect(func(_hsv):
		if _context_bar.eyedropper_has_picked:
			_apply_eyedropper_selection(_eyedropper_last_op, true)
	)
	_context_bar.bool_op_changed.connect(func(op_i):
		if active_tool == "eyedropper" and _context_bar.eyedropper_has_picked:
			_eyedropper_last_op = op_i
			_apply_eyedropper_selection(op_i, true)
	)
	_context_bar.opacity_filter_preview.connect(func(mn, mx):
		if not session.has_asset(): return
		_queue_filter_preview("opacity", mn, mx, 0)
	)
	_context_bar.opacity_filter_apply.connect(func(mn, mx):
		_filter_preview_pending.clear()
		_filter_preview_timer = 0.0
		var eff_op := _context_bar.consume_immediate_bool_op()
		_execute_filter_apply("opacity", mn, mx, 0, eff_op)
	)
	_context_bar.size_filter_preview.connect(func(mn, mx, met):
		if not session.has_asset(): return
		_queue_filter_preview("size", mn, mx, met)
	)
	_context_bar.size_filter_apply.connect(func(mn, mx, met):
		_filter_preview_pending.clear()
		_filter_preview_timer = 0.0
		var eff_op := _context_bar.consume_immediate_bool_op()
		_execute_filter_apply("size", mn, mx, met, eff_op)
	)
	_context_bar.size_metric_changed.connect(func(_met):
		_refresh_filter_histogram("size")
	)
	_context_bar.floater_detect_apply.connect(func(vx, nb, op):
		if not session.has_asset(): return
		var eff_op := _context_bar.consume_immediate_bool_op()
		var csg_d := rd_engine.get_csg_program_dict()
		_run_floater_detect_async(vx, nb, op, csg_d, eff_op)
	)
	_context_bar.semantic_mode_changed.connect(func(mode_i: int):
		if not _semantic_ctx.is_empty() and (mode_i == 1 or mode_i == 2):
			_run_sam21_interactive_async(true, _context_bar.get_effective_bool_op(), mode_i)
	)
	_context_bar.semantic_depth_changed.connect(func(_through: bool, _depth_m: float, _inf: bool):
		_reapply_cached_semantic_2d_depth()
	)
	_context_bar.semantic_mask_preview_toggled.connect(func(vis: bool):
		_overlay.semantic_mask_visible = vis
		_overlay.queue_redraw()
	)
	_context_bar.semantic_run_requested.connect(func(mode_i: int):
		_run_sam21_interactive_async(not _semantic_ctx.is_empty(), _context_bar.get_effective_bool_op(), mode_i)
	)
	_context_bar.semantic_refine_changed.connect(_on_semantic_refine_changed)
	_context_bar.semantic_refine_reset_requested.connect(_on_semantic_refine_reset)
	_context_bar.semantic_refine_closed.connect(_on_semantic_refine_closed)
	_context_bar.inpaint_color_picker_requested.connect(func(anchor: Control):
		if _color_wheel.visible:
			_color_wheel.close_picker()
		else:
			_color_wheel.open_above_anchor(inpaint_solid_color, anchor, _popup_layer)
	)
	_context_bar.inpaint_level_changed.connect(func(li: int):
		if li != 0 and _color_wheel != null:
			_color_wheel.close_picker()
		if li == 2:
			_refresh_ai_models_status()
	)
	_context_bar.inpaint_download_l2_requested.connect(func(): _start_download_ai_model("lama-fp32"))
	_context_bar.inpaint_open_models_dir_requested.connect(_open_offline_models_dir)
	_context_bar.inpaint_run_requested.connect(func(): _run_plane_inpaint())
	_context_bar.sky_clean_analyze_requested.connect(func(): _run_sky_cleanup_analysis_async())
	_context_bar.sky_clean_params_changed.connect(_queue_sky_cleanup_preview)
	_context_bar.sky_clean_backdrop_changed.connect(set_sky_inspection_backdrop)
	_context_bar.sky_clean_apply_requested.connect(func(as_sel: bool): commit_sky_cleanup_now(as_sel))
	_context_bar.sky_clean_cancel_requested.connect(func(): cancel_sky_cleanup_now(true))
	_context_bar.align_flip_requested.connect(_flip_last_aligned_180)
	_context_bar.align_undo_requested.connect(func():
		cancel_transform_anim(false)
		_on_shortcut_action("undo", null)
		_reset_align_state(true)
		_sync_context_bar_and_rebuild()
	)
	_context_bar.align_undo_point_requested.connect(_undo_last_align_point)
	_context_bar.align_reset_requested.connect(func():
		_reset_align_state(true)
		_sync_context_bar_and_rebuild()
	)
	_context_bar.scale_reset_requested.connect(func(): reset_scale_calibration(true))
	_context_bar.scale_repick_requested.connect(_repick_scale_calib)
	_context_bar.goto_measure_requested.connect(func(): _select_tool("measure"))
	_context_bar.goto_scale_calib_requested.connect(func(): _select_tool("scale_cal"))
	_context_bar.measure_close_polygon_requested.connect(_close_measure_polygon)
	_context_bar.measure_undo_point_requested.connect(_undo_last_measure_point)
	_context_bar.measure_cancel_base_pick_requested.connect(_cancel_measure_base_pick)
	_context_bar.measure_clear_requested.connect(_clear_measurement)
	_context_bar.csg_select_requested.connect(func(op):
		var target_prog := _vol_mgr.compile_single_or_group_program(_vol_mgr.selected_id, _camera.global_position) if (_vol_mgr != null and _vol_mgr.selected_id >= 0) else {}
		if bool(target_prog.get("enabled", false)):
			rd_engine.set_csg_program(target_prog["prim_kinds"], target_prog["inv_mats16"], target_prog["ops"], true, false)
		rd_engine.run_gpu_selection(4, op, _camera.global_transform, _camera.get_camera_projection(), _sub_vp.size, Vector4.ZERO, PackedVector2Array(), Color.WHITE, 0.0, false, null)
		# Immediately restore global active CSG scope (1:1 V1.9 executeVolumeSelection contract!)
		_vol_mgr.sync_to_gpu(rd_engine, _camera)
		_refresh_counts_and_history()
		var cnts := session.get_counts()
		_set_status(("包裹体布尔选区：当前选中 %d 点" if _is_zh() else "Volume CSG Select: %d selected") % int(cnts.get("selected", 0)))
	)
	_context_bar.csg_gizmo_toggle_requested.connect(func():
		if _gizmo.visible:
			_gizmo.hide_gizmo()
		else:
			_sync_gizmo_and_transform_for_active_target(true)
		for k in _gizmo_btns.keys(): _gizmo_btns[k].set_pressed_no_signal(_gizmo.visible and _gizmo.mode == k)
		_sync_context_bar_and_rebuild()
		rd_engine.invalidate_render_cache()
	)
	_color_wheel.color_changed.connect(func(c):
		inpaint_solid_color = c
		_context_bar.set_inpaint_solid_color_external(c)
	)
	_color_wheel.eyedropper_requested.connect(func():
		_set_color_pick_mode("inpaint_solid")
	)

	# MeasureCard signals (1:1 V1.9 measure-manager.js + measure-card-ui.js)
	_measure_card.unit_changed.connect(func(_u):
		_sync_measure_scale_to_session(false, "")
		_recompute_measurement()
	)
	_measure_card.sub_mode_changed.connect(func(sm):
		_context_bar.measure_sub_mode = sm
		if sm != "volume":
			measure_viz_mode = 0
			_measure_card.viz_mode = 0
			measure_picking_base_pts = false
			_measure_card.picking_base_pts = false
		_sync_measure_gpu_viz()
		_rebuild_measure_visuals()
		_sync_context_bar_and_rebuild()
	)
	_measure_card.scale_calibrated.connect(func(real_m, unit_s):
		if apply_scale_calibration(real_m, unit_s, true):
			_select_tool("measure")
	)
	_measure_card.scale_reset_requested.connect(func(): reset_scale_calibration(true))
	_measure_card.scale_repick_requested.connect(_repick_scale_calib)
	_measure_card.scale_card_closed.connect(func(): _sync_context_bar_and_rebuild())
	_measure_card.base_mode_requested.connect(_set_measure_base_mode)
	_measure_card.base_offset_changed.connect(func(off, commit_undo):
		set_measure_base_offset_direct(off, commit_undo)
	)
	_measure_card.noise_filter_toggled.connect(func(nf):
		_set_measure_noise_filter(nf)
	)
	_measure_card.reset_peak_requested.connect(reset_measure_manual_peak)
	_measure_card.viz_mode_changed.connect(set_measure_viz_mode)
	_measure_card.viz_xray_opacity_changed.connect(func(alpha: float):
		_measure_xray_alpha = clampf(alpha, 0.05, 0.85)
		_sync_measure_gpu_viz()
	)
	_measure_card.smart_snap_requested.connect(func(): run_smart_snap())
	_measure_card.close_polygon_requested.connect(_close_measure_polygon)
	_measure_card.clear_requested.connect(_clear_measurement)
	_measure_card.pin_requested.connect(func(): pin_current_measurement())
	_measure_card.pinned_item_removed.connect(_remove_pinned_measure)
	_measure_card.clear_all_pins_requested.connect(_clear_all_pinned_measures)

func _on_frame_pacing_changed(vsync_mode: int, max_fps: int) -> void:
	var vs_names := ["关闭", "垂直同步", "自适应 VSync", "低延迟 Mailbox"] if _is_zh() else ["Off", "VSync", "Adaptive", "Mailbox"]
	var cap_s := ("不限" if _is_zh() else "Unlimited") if max_fps <= 0 else ("%d FPS" % max_fps)
	_set_status(("帧率策略已更新 -> VSync: %s | 上限: %s" if _is_zh() else "Frame pacing -> VSync: %s | Cap: %s") % [vs_names[clampi(vsync_mode, 0, 3)], cap_s])

func _on_render_option_changed(key: String, value: Variant) -> void:
	match key:
		"sh_degree":
			rd_engine.set_active_sh_degree(int(value))
			_set_status("球谐预览阶数 -> SH%d" % int(value))
		"min_splat_size":
			rd_engine.set_min_splat_size(float(value))
			_set_status("微点平滑剔除阈值 -> %.2f px" % float(value))
		"use_32bit_key":
			rd_engine.set_use_32bit_sort_key(bool(value))
			_set_status("深度排序键 -> " + ("32-bit 精确浮点 (零闪烁)" if bool(value) else "16-bit 对数键 (极速)"))
		"radial_sort":
			rd_engine.set_radial_sort(bool(value))
			_set_status("径向排序 -> " + ("开启" if bool(value) else "关闭"))
		"sort_backend":
			rd_engine.set_sort_backend(int(value))
			_set_status("GPU 排序后端 -> " + rd_engine.get_sort_backend_name())
		"static_cache":
			rd_engine.set_static_cache_enabled(bool(value))
			_set_status("静态帧脏缓存 -> " + ("开启" if bool(value) else "关闭"))
		"chunk_cull":
			rd_engine.set_chunk_cull_enabled(bool(value))
			_set_status("256 点分块粗剔除 -> " + ("开启" if bool(value) else "关闭"))
		"hiz_cull":
			rd_engine.set_hiz_occlusion_enabled(bool(value))
			_set_status("Hi-Z 时序遮挡剔除 -> " + ("开启 (室内/高密度加速)" if bool(value) else "关闭"))
		"stochastic_mode":
			rd_engine.set_stochastic_alpha_mode(int(value))
			_set_status("随机透明加速 (OIT) -> " + (["关闭 (精确排序)", "拖动自动", "始终开启"][clampi(int(value), 0, 2)]))
		"overdraw":
			if not is_safe_mode:
				var nm := 3 if bool(value) else _display_opt.selected
				rd_engine.set_display_mode(nm)
				_overdraw_legend.visible = (nm == 3)
				_set_status("过绘制热力图 (Overdraw) -> " + ("开启 (1x..1024x 对数色带)" if nm == 3 else "关闭"))
		"footprint_scale":
			var sc := 1.4832 if float(value) > 0.01 else 0.0
			rd_engine.set_selection_footprint_scale(sc)
			_context_bar.footprint_enabled = (sc > 0.01)
			_set_status("包含整高斯 / Footprint 选区 -> " + ("开启 (√2.2 环轮廓同步)" if sc > 0.01 else "关闭 (中心点精确)"))
		"max_history_steps":
			var n_cap := clampi(int(value), 10, 500)
			session.set_max_history_steps(n_cap)
			if _scene_history_panel != null:
				_scene_history_panel.set_max_history_steps(n_cap)
			_refresh_history()
			_set_status(("撤销历史上限 -> %d 步" if _is_zh() else "Undo history limit -> %d steps") % n_cap)

func _set_bounds_visible(on: bool) -> void:
	show_bounds_box = on
	if prefs != null: prefs.show_bounds = on; prefs.save_to_disk()
	if _bounds_inst != null: _bounds_inst.visible = on
	if _btn_bounds_top != null: _btn_bounds_top.set_pressed_no_signal(on)
	if _menu_bar != null: _menu_bar.sync_from_prefs(rd_engine.get_display_mode())
	rd_engine.invalidate_render_cache()

func _set_grid_visible(on: bool) -> void:
	show_grid = on
	if prefs != null: prefs.show_grid = on; prefs.save_to_disk()
	if rd_engine != null: rd_engine.set_grid_visible(on)
	if _grid_mesh != null: _grid_mesh.visible = false
	if _btn_grid_top != null: _btn_grid_top.set_pressed_no_signal(on)
	if _menu_bar != null: _menu_bar.sync_from_prefs(rd_engine.get_display_mode())
	rd_engine.invalidate_render_cache()

func _sync_display_toggles() -> void:
	if _btn_bounds_top != null: _btn_bounds_top.set_pressed_no_signal(show_bounds_box)
	if _btn_grid_top != null: _btn_grid_top.set_pressed_no_signal(show_grid)
	if _menu_bar != null: _menu_bar.sync_from_prefs(rd_engine.get_display_mode())

func _on_viewport_gui_input(event: InputEvent) -> void:
	if _overlay.try_handle_overlay_input(event):
		return
	# Capture-phase 3D measurement handle drag (vertex / base plane / peak pole) BEFORE OrbitControls!
	if _handle_measure_3d_handle_input(event):
		return
	if _vol_mgr.handle_gui_input(event, _camera):
		rd_engine.invalidate_render_cache()
		return
	if active_tool == "browse" and _gizmo.handle_gui_input(event, _camera):
		rd_engine.invalidate_render_cache()
		return
	# Short left-click in Browse mode picks visible bounding volume OR 3D Gaussian object (empty space clears selection!)
	if active_tool == "browse" and color_pick_mode.is_empty() and event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		var mb := event as InputEventMouseButton
		if mb.pressed and not mb.double_click:
			_click_pick_down_pos = mb.position
			_click_pick_active = true
		elif not mb.pressed and _click_pick_active:
			_click_pick_active = false
			if mb.position.distance_to(_click_pick_down_pos) < 5.0:
				var hit_vid := _vol_mgr.pick_volume_at_screen(mb.position, _camera) if _vol_mgr.has_any_volumes() else -1
				if hit_vid >= 0:
					_vol_mgr.select_node(hit_vid, mb.ctrl_pressed)
				elif session.has_asset():
					var pk_obj := rd_engine.pick_splat_at_pixel(Vector2i(mb.position), _camera.global_transform, _camera.get_camera_projection(), _sub_vp.size)
					if bool(pk_obj.get("hit", false)):
						var pi := session.get_point_info(int(pk_obj.get("source_index", -1)))
						var hit_oid := int(pi.get("object_id", 0))
						if _vol_mgr != null and _vol_mgr.selected_id >= 0:
							_vol_mgr.clear_selection()
						if mb.ctrl_pressed:
							if selected_obj_ids.has(hit_oid) and selected_obj_ids.size() > 1:
								var tmp := PackedInt32Array()
								for x in selected_obj_ids:
									if x != hit_oid: tmp.append(x)
								selected_obj_ids = tmp
							elif not selected_obj_ids.has(hit_oid):
								selected_obj_ids.append(hit_oid)
							active_obj_id = selected_obj_ids[selected_obj_ids.size() - 1]
						else:
							selected_obj_ids = PackedInt32Array([hit_oid])
							active_obj_id = hit_oid
						rd_engine.set_grade_target_objects(selected_obj_ids)
						_gizmo.sync_target(session.get_object_transform(active_obj_id), _get_active_world_bounds_center())
						_refresh_all_panels()
						_update_bounds_visual()
					else:
						# Clicked empty viewport space -> deselect objects & volumes (8-corner box wraps all visible objects!)
						if _vol_mgr != null and _vol_mgr.selected_id >= 0:
							_vol_mgr.clear_selection()
						selected_obj_ids = PackedInt32Array()
						active_obj_id = 0
						rd_engine.set_grade_target_objects(PackedInt32Array())
						_scene_history_panel.refresh_objects(session.get_objects(), -1, PackedInt32Array(), session.get_object_groups())
						_scene_history_panel.set_transform_target_name(_t("editor.scene.allObjectsShort", "全部物体") if _is_zh() else "All Objects")
						_refresh_counts_and_history()
						_update_bounds_visual()

	# Live 3D surface-aligned ring cursor & brush-ring suppression while orbiting/dragging
	if event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _overlay != null:
			var suppress := ((mm.button_mask & (MOUSE_BUTTON_MASK_RIGHT | MOUSE_BUTTON_MASK_MIDDLE)) != 0) or _gizmo.is_dragging() or not color_pick_mode.is_empty()
			if _overlay.suppress_brush_ring != suppress:
				_overlay.suppress_brush_ring = suppress
				_sync_brush_cursor_shape()
				_overlay.queue_redraw()
		if _surface_cursor != null:
			var want_surface_cursor := session.has_asset() and (active_tool in ["measure", "scale_cal", "vertical_align", "plane_align"]) and not _cam_ctrl.is_animating() and not _gizmo.is_dragging() and not _xf_anim_active and _measure_drag.is_empty() and (mm.button_mask == 0)
			if want_surface_cursor and active_tool in ["measure", "scale_cal"]:
				_handle_measure_hover(mm.position)
			elif want_surface_cursor:
				var pk := rd_engine.pick_surface_at_pixel(Vector2i(mm.position), _camera.global_transform, _camera.get_camera_projection(), _sub_vp.size, true)
				if bool(pk.get("hit", false)):
					var hit_pos: Vector3 = pk["position"]
					_surface_cursor.update_hit(hit_pos, pk.get("normal", Vector3.UP), _camera, false)
					if active_tool in ["vertical_align", "plane_align"]:
						_update_align_hover_preview(true, hit_pos)
				else:
					_surface_cursor.hide_cursor()
					if active_tool in ["vertical_align", "plane_align"]:
						_update_align_hover_preview(false, Vector3.ZERO)
			else:
				_surface_cursor.hide_cursor()
				if _overlay != null:
					if _overlay.has_guide_hover_point:
						_overlay.has_guide_hover_point = false
						_overlay.guide_angle_badge = ""
						_overlay.queue_redraw()
					if _overlay.measure_rubber_band_active:
						_overlay.measure_rubber_band_active = false
						_overlay.queue_redraw()
		# Live hover swatch / target hint pill for Eyedropper (Y), 3D Connected Body, and Color Pro Pick Modes
		if _overlay != null and session.has_asset() and _hsl_drag_ctx.is_empty() and (not color_pick_mode.is_empty() or active_tool in ["eyedropper", "connected"]) and (mm.button_mask == 0) and not _gizmo.is_dragging():
			var now_ms := Time.get_ticks_msec()
			if now_ms - _hover_pick_last_ms >= 32:
				_hover_pick_last_ms = now_ms
				var pk := rd_engine.pick_splat_at_pixel(Vector2i(mm.position), _camera.global_transform, _camera.get_camera_projection(), _sub_vp.size)
				if bool(pk.get("hit", false)):
					var col: Color = pk["color"]
					var hx := "#" + col.to_html(false).to_upper()
					if color_pick_mode == "wb":
						_overlay.cursor_hint_swatch = col
						_overlay.has_cursor_hint_swatch = true
						_overlay.cursor_hint_warn = false
						_overlay.cursor_hint_text = ("%s · 点击校准白平衡" if _is_zh() else "%s · Click to set White Balance") % hx
					elif color_pick_mode == "point_color":
						_overlay.cursor_hint_swatch = col
						_overlay.has_cursor_hint_swatch = true
						_overlay.cursor_hint_warn = false
						var ch_lbl := _color_panel.get_tat_channel_label()
						_overlay.cursor_hint_text = ("%s · 点击并拖拽调整 [%s] (Esc 退出)" if _is_zh() else "%s · Click & drag [%s] (Esc exit)") % [hx, ch_lbl]
					elif color_pick_mode == "inpaint_solid":
						_overlay.cursor_hint_swatch = col
						_overlay.has_cursor_hint_swatch = true
						_overlay.cursor_hint_warn = false
						_overlay.cursor_hint_text = ("%s · 点击拾取补洞颜色" if _is_zh() else "%s · Click to pick inpaint color") % hx
					elif active_tool == "eyedropper":
						_overlay.cursor_hint_swatch = col
						_overlay.has_cursor_hint_swatch = true
						_overlay.cursor_hint_warn = false
						_overlay.cursor_hint_text = ("%s · 点击采样" if _is_zh() else "%s · Click to sample") % hx
					else:
						_overlay.has_cursor_hint_swatch = false
						_overlay.cursor_hint_warn = false
						_overlay.cursor_hint_text = ("点击拾取 3D 连通体 (%.2fm)" if _is_zh() else "Click to select 3D component (%.2fm)") % _context_bar.connected_radius
				else:
					_overlay.has_cursor_hint_swatch = false
					_overlay.cursor_hint_warn = true
					_overlay.cursor_hint_text = "未命中有效场景" if _is_zh() else "No scene hit"
				_overlay.queue_redraw()

	# Lightroom HSL Targeted Adjustment Tool (TAT) active click-and-drag session
	if not _hsl_drag_ctx.is_empty():
		if event is InputEventMouseMotion:
			var mm := event as InputEventMouseMotion
			var sp: Vector2 = _hsl_drag_ctx["start_pos"]
			var dx := mm.position.x - sp.x
			var dy := sp.y - mm.position.y
			var delta_px := dx if absf(dx) >= absf(dy) else dy
			var chan: String = _hsl_drag_ctx["chan"]
			var scale_div := 260.0 if chan == "hue" else 200.0
			var new_val := float(_hsl_drag_ctx["start_val"]) + delta_px / scale_div
			if chan == "hue":
				new_val = clampf(new_val, -0.5, 0.5)
			else:
				new_val = clampf(new_val, -1.0, 1.0)
			_hsl_drag_ctx["cur_val"] = new_val
			_color_panel.apply_tat_drag_value(chan, new_val, false)
			if _overlay != null:
				_overlay.cursor_hint_swatch = _hsl_drag_ctx["rgb"]
				_overlay.has_cursor_hint_swatch = true
				_overlay.cursor_hint_warn = false
				var disp_s := ("%+.0f°" % (new_val * 180.0)) if chan == "hue" else ("%+.0f" % (new_val * 100.0))
				_overlay.cursor_hint_text = "%s · %s %s" % [String(_hsl_drag_ctx["band_label"]), String(_hsl_drag_ctx["chan_label"]), disp_s]
				_overlay.queue_redraw()
			return
		elif event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT and not (event as InputEventMouseButton).pressed:
			var chan: String = _hsl_drag_ctx["chan"]
			var cur_val := float(_hsl_drag_ctx["cur_val"])
			_color_panel.apply_tat_drag_value(chan, cur_val, true)
			_hsl_drag_ctx.clear()
			if color_pick_mode == "point_color" and _overlay != null:
				_overlay.cursor_hint_text = ("点击并拖拽调整目标色 [%s] (Esc 退出)" if _is_zh() else "Click & drag target color [%s] (Esc exit)") % _color_panel.get_tat_channel_label()
				_overlay.queue_redraw()
			return

	if not color_pick_mode.is_empty() and event is InputEventMouseButton and (event as InputEventMouseButton).pressed and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		var mb := event as InputEventMouseButton
		var pick := rd_engine.pick_splat_at_pixel(Vector2i(mb.position), _camera.global_transform, _camera.get_camera_projection(), _sub_vp.size)
		if bool(pick.get("hit", false)):
			var col: Color = pick["color"]
			if color_pick_mode == "wb":
				_color_panel.apply_wb_from_rgb(col)
				_set_color_pick_mode("")
			elif color_pick_mode == "point_color":
				# Spec 三.8: Sample TAT target color in pre-HSL graded space so it matches what user sees after Light/Curve/Color!
				var graded_col: Color = rd_engine.evaluate_pre_hsl_grade(col)
				var band_lbl := _color_panel.apply_point_color_target(graded_col, false)
				var chan := _color_panel.get_tat_channel_key()
				var chan_lbl := _color_panel.get_tat_channel_label()
				var pc: Dictionary = _color_panel.grade.get("pointColor", {})
				var sv := float(pc.get(chan, 0.0))
				_hsl_drag_ctx = {
					"start_pos": mb.position,
					"chan": chan,
					"chan_label": chan_lbl,
					"band_label": band_lbl,
					"rgb": graded_col,
					"start_val": sv,
					"cur_val": sv,
				}
				if _overlay != null:
					_overlay.cursor_hint_swatch = graded_col
					_overlay.has_cursor_hint_swatch = true
					_overlay.cursor_hint_warn = false
					_overlay.cursor_hint_text = ("%s · 拖拽调节%s" if _is_zh() else "%s · Drag to adjust %s") % [band_lbl, chan_lbl]
					_overlay.queue_redraw()
			elif color_pick_mode == "inpaint_solid":
				inpaint_solid_color = col
				_color_wheel.set_color_no_signal(col)
				_color_wheel.push_recent_color(col)
				_context_bar.set_inpaint_solid_color_external(col)
				_set_color_pick_mode("")
		elif color_pick_mode != "point_color":
			_set_color_pick_mode("")
		return

	if _handle_active_tool_input(event):
		return

	_cam_ctrl.handle_viewport_gui_input(event)

func _handle_active_tool_input(event: InputEvent) -> bool:
	if not session.has_asset():
		return false

	if active_tool in ["box", "lasso", "ellipse", "brush"]:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				_overlay.is_dragging_shape = true
				_overlay.drag_start = event.position
				_overlay.drag_end = event.position
				_overlay.lasso_points = PackedVector2Array([event.position])
				_overlay.brush_points = PackedVector2Array([event.position])
				_overlay.queue_redraw()
				return true
			elif _overlay.is_dragging_shape:
				_overlay.is_dragging_shape = false
				_commit_2d_selection()
				_overlay.brush_points.clear()
				_overlay.lasso_points.clear()
				_overlay.queue_redraw()
				return true
		elif event is InputEventMouseMotion and _overlay.is_dragging_shape:
			_overlay.drag_end = event.position
			if active_tool == "lasso":
				if _overlay.lasso_points.is_empty() or _overlay.lasso_points[_overlay.lasso_points.size() - 1].distance_to(event.position) >= 4.0:
					_overlay.lasso_points.append(event.position)
			elif active_tool == "brush":
				if _overlay.brush_points.is_empty() or _overlay.brush_points[_overlay.brush_points.size() - 1].distance_to(event.position) >= 3.5:
					_overlay.brush_points.append(event.position)
			_overlay.queue_redraw()
			return true

	if active_tool == "polygon" and event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var pts := _overlay.polygon_points
		if event.double_click:
			# Remove duplicate vertex added by the first click of the double-click if nearly identical
			if pts.size() >= 4 and pts[pts.size() - 1].distance_to(pts[pts.size() - 2]) < 3.0:
				pts.remove_at(pts.size() - 1)
				_overlay.polygon_points = pts
			if pts.size() >= 3:
				_commit_polygon_selection()
			return true
		if pts.size() >= 3 and event.position.distance_to(pts[0]) <= 13.0:
			_commit_polygon_selection()
		else:
			pts.append(event.position)
			_overlay.polygon_points = pts
			_overlay.queue_redraw()
		return true

	# Click-pick tools (eyedropper / connected / vertical_align / plane_align / measure / scale_cal):
	# Exact V1.9 contract — left-drag STILL orbits camera smoothly, while short left-click (<5px) picks surface!
	if active_tool in ["eyedropper", "connected", "vertical_align", "plane_align", "measure", "scale_cal"] and event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		var mb := event as InputEventMouseButton
		if mb.pressed:
			# In Measure mode, double-clicking the start vertex closes the polygon immediately! (1:1 V1.9 rc12 #3.2)
			if active_tool == "measure" and not measure_closed and not measure_picking_base_pts and measure_pts.size() >= 3:
				if not _camera.is_position_behind(measure_pts[0]):
					var sp0 := _camera.unproject_position(measure_pts[0])
					var now := Time.get_ticks_msec()
					if (mb.double_click or (now - _last_measure_click_ms) < 350) and mb.position.distance_to(sp0) <= 14.0:
						_last_measure_click_ms = 0
						_click_pick_active = false
						_measure_drag.clear()
						_close_measure_polygon()
						return true
					_last_measure_click_ms = now
			_click_pick_down_pos = mb.position
			_click_pick_active = true
			return false # Let camera controller begin orbit if user drags!
		elif _click_pick_active:
			_click_pick_active = false
			if mb.position.distance_to(_click_pick_down_pos) < 5.0:
				_execute_click_pick_tool(mb.position)
			return false

	if active_tool in ["semantic", "inpaint"]:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			var mb_ai := event as InputEventMouseButton
			var trigger_box: bool = (active_tool == "semantic" and mb_ai.shift_pressed) or (active_tool == "inpaint" and (mb_ai.shift_pressed or mb_ai.ctrl_pressed or mb_ai.meta_pressed))
			if mb_ai.pressed and trigger_box:
				_overlay.is_dragging_shape = true
				_overlay.drag_start = event.position
				_overlay.drag_end = event.position
				return true
			elif not event.pressed and _overlay.is_dragging_shape:
				_overlay.is_dragging_shape = false
				var rect := Rect2(_overlay.drag_start, _overlay.drag_end - _overlay.drag_start).abs()
				_overlay.queue_redraw()
				if rect.size.x >= 8.0 and rect.size.y >= 8.0:
					if active_tool == "semantic":
						_overlay.semantic_pos_pts.clear()
						_overlay.semantic_neg_pts.clear()
						_context_bar.semantic_prompt_count = 0
						last_semantic_box = rect
						var ptr_op := _context_bar.get_effective_bool_op()
						if event.ctrl_pressed or event.meta_pressed:
							ptr_op = 1
						elif event.alt_pressed:
							ptr_op = 2
						_run_sam21_interactive_async(false, ptr_op)
					else:
						last_inpaint_box = rect
						_run_plane_inpaint()
				else:
					_set_status("框选区域过小（需 ≥ 8×8 像素）" if _is_zh() else "Drag box must be at least 8x8 px")
				return true
		elif event is InputEventMouseMotion and _overlay.is_dragging_shape:
			_overlay.drag_end = event.position
			_overlay.queue_redraw()
			return true

	return false

func _apply_eyedropper_selection(op: int, is_live_adjust: bool) -> void:
	if not session.has_asset() or not _context_bar.eyedropper_has_picked:
		return
	if is_live_adjust:
		if _eyedropper_base_cursor >= 0 and session.get_history_cursor() == _eyedropper_base_cursor + 1:
			session.jump_to_history(_eyedropper_base_cursor)
	else:
		_eyedropper_base_cursor = session.get_history_cursor()
		_eyedropper_last_op = op
	var space_flag := 1.0 if _context_bar.eyedropper_hsv else 0.0
	rd_engine.run_gpu_selection(
		5,
		op,
		_camera.global_transform,
		_camera.get_camera_projection(),
		_sub_vp.size,
		Vector4(space_flag, 0.0, 0.0, 0.0),
		PackedVector2Array(),
		_context_bar.eyedropper_color,
		_context_bar.eyedropper_tol,
		false,
		null
	)
	_refresh_counts_and_history()
	var cnts := session.get_counts()
	var sp_lbl := "HSL" if _context_bar.eyedropper_hsv else "RGB"
	_set_status(("吸管选区 (%s · 容差 %d%%)：当前选中 %d 点" if _is_zh() else "Eyedropper (%s · tol %d%%): %d selected") % [sp_lbl, int(round(_context_bar.eyedropper_tol * 100.0)), int(cnts.get("selected", 0))])

func _queue_filter_preview(kind: String, mn: float, mx: float, met: int) -> void:
	_filter_preview_pending = {"kind": kind, "mn": mn, "mx": mx, "met": met}
	var pts := session.get_point_count() if session.has_asset() else 0
	# Short debounce prevents stacking 60 overlapping 35M-splat GPU dispatches during fast drags
	_filter_preview_timer = 0.095 if pts >= 3000000 else 0.035

func _tick_debounced_filter_preview(delta: float) -> void:
	if _filter_preview_pending.is_empty():
		return
	_filter_preview_timer -= delta
	if _filter_preview_timer > 0.0:
		return
	var req := _filter_preview_pending.duplicate()
	_filter_preview_pending.clear()
	_filter_preview_timer = 0.0
	if not session.has_asset() or _tool_job_active:
		return
	if not session.has_selection_preview():
		session.begin_selection_preview()
	var op := _context_bar.permanent_bool_op
	if op != 0:
		session.restore_selection_preview(true)
	var mode_i := 6 if String(req["kind"]) == "opacity" else 7
	var shape := Vector4(float(req["mn"]), float(req["mx"]), float(req["met"]) if mode_i == 7 else 0.0, 0.0)
	# record_history=false -> GPU computes directly in-place on buf_state_ (~4ms) + 16-thread 64-bit unpack (~15ms), ZERO 139MB upload / ZERO 418MB delta churn!
	var res := rd_engine.run_gpu_selection(mode_i, op, _camera.global_transform, _camera.get_camera_projection(), _sub_vp.size, shape, PackedVector2Array(), Color.WHITE, 0.0, false, null, false)
	_refresh_counts_and_history()
	var cnts := session.get_counts()
	var gpu_tag := (" · GPU %.0fms" % float(res.get("elapsed_ms", 0.0))) if bool(res.get("used_gpu", false)) else ""
	if mode_i == 6:
		_set_status(("不透明度预览 [%.2f ~ %.2f]：选中 %d 点%s（按 Esc 取消）" if _is_zh() else "Opacity preview [%.2f..%.2f]: %d pts%s") % [minf(float(req["mn"]), float(req["mx"])), maxf(float(req["mn"]), float(req["mx"])), int(cnts.get("selected", 0)), gpu_tag])
	else:
		_set_status(("尺寸预览 [%.2f ~ %.2f]：选中 %d 点%s（按 Esc 取消）" if _is_zh() else "Size preview [%.2f..%.2f]: %d pts%s") % [minf(float(req["mn"]), float(req["mx"])), maxf(float(req["mn"]), float(req["mx"])), int(cnts.get("selected", 0)), gpu_tag])

func _execute_filter_apply(kind: String, mn: float, mx: float, met: int, eff_op: int) -> void:
	if not session.has_asset():
		return
	var mode_i := 6 if kind == "opacity" else 7
	var shape := Vector4(mn, mx, float(met) if mode_i == 7 else 0.0, 0.0)
	var lbl := "Opacity Filter" if mode_i == 6 else "Size Filter"
	var res: Dictionary
	if session.has_selection_preview():
		if eff_op != 0:
			session.restore_selection_preview(true)
		res = rd_engine.run_gpu_selection(mode_i, eff_op, _camera.global_transform, _camera.get_camera_projection(), _sub_vp.size, shape, PackedVector2Array(), Color.WHITE, 0.0, false, null, false)
		session.commit_selection_preview(lbl)
	else:
		res = rd_engine.run_gpu_selection(mode_i, eff_op, _camera.global_transform, _camera.get_camera_projection(), _sub_vp.size, shape, PackedVector2Array(), Color.WHITE, 0.0, false, null, true)
	_refresh_counts_and_history()
	var cnts := session.get_counts()
	var gpu_tag := (" · GPU %.0fms" % float(res.get("elapsed_ms", 0.0))) if bool(res.get("used_gpu", false)) else ""
	if mode_i == 6:
		_set_status(("不透明度筛选 [%.2f ~ %.2f]：当前选中 %d 点%s" if _is_zh() else "Opacity [%.2f..%.2f]: %d selected%s") % [minf(mn, mx), maxf(mn, mx), int(cnts.get("selected", 0)), gpu_tag])
	else:
		_set_status(("尺寸筛选 [%.2f ~ %.2f]：当前选中 %d 点%s" if _is_zh() else "Size [%.2f..%.2f]: %d selected%s") % [minf(mn, mx), maxf(mn, mx), int(cnts.get("selected", 0)), gpu_tag])

func _run_floater_detect_async(vx: float, nb: int, op: float, csg_d: Dictionary, eff_op: int) -> void:
	var t0 := Time.get_ticks_msec()
	var title := "悬浮点检测（多线程）" if _is_zh() else "Floater Detection (Multi-Threaded)"
	var stg := "正在分片量化三维体素网格…" if _is_zh() else "Building sharded voxel grid…"
	_start_async_tool_job(
		title,
		stg,
		func() -> Variant:
			return SplatAlgorithms.detect_floaters(session, vx, nb, op, csg_d),
		func(res: Variant) -> void:
			var ids: PackedInt32Array = res if res is PackedInt32Array else PackedInt32Array()
			session.apply_selection_indices(ids, eff_op, "Floater Detect")
			_refresh_counts_and_history()
			var dt_ms := Time.get_ticks_msec() - t0
			_set_status(("检测到 %d 个悬浮噪点（%.2fs）" if _is_zh() else "Detected %d floaters (%.2fs)") % [ids.size(), float(dt_ms) * 0.001])
	)

func _run_connected_component_async(seed_idx: int, rad: float, csg_d: Dictionary, bool_op: int) -> void:
	var t0 := Time.get_ticks_msec()
	var title := "3D 连通体提取（多线程）" if _is_zh() else "3D Connected Component (Multi-Threaded)"
	var stg := "正在构建多线程 CSR 空间索引…" if _is_zh() else "Building parallel CSR voxel grid…"
	_start_async_tool_job(
		title,
		stg,
		func() -> Variant:
			return SplatAlgorithms.select_connected_component(session, seed_idx, rad, csg_d),
		func(res: Variant) -> void:
			var ids: PackedInt32Array = res if res is PackedInt32Array else PackedInt32Array()
			session.apply_selection_indices(ids, bool_op, "Connected Body")
			_refresh_counts_and_history()
			var dt_ms := Time.get_ticks_msec() - t0
			_set_status(("已选中 3D 连通体：%d 个高斯点 (半径 %.2fm · %.2fs)" if _is_zh() else "3D Connected Body: %d splats (r=%.2fm · %.2fs)") % [ids.size(), rad, float(dt_ms) * 0.001])
	)

func _refresh_filter_histogram(tool_name: String) -> void:
	if _context_bar == null or not session.has_asset():
		return
	var kind_i := 0 if tool_name == "opacity" else (1 if tool_name == "size" else -1)
	if kind_i < 0:
		return
	var met_i := 0 if kind_i == 0 else _context_bar.size_metric
	if session.get_point_count() < 2000000:
		var h := SplatAlgorithms.compute_filter_histogram(session, kind_i, met_i, 48)
		_context_bar.set_filter_histogram(kind_i, h)
		return
	var title := ("统计透明度分布" if kind_i == 0 else "统计尺寸分布") if _is_zh() else ("Opacity Histogram" if kind_i == 0 else "Size Histogram")
	_start_async_tool_job(
		title,
		"正在多线程采样点云分布…" if _is_zh() else "Sampling point distribution…",
		func() -> Variant:
			return SplatAlgorithms.compute_filter_histogram(session, kind_i, met_i, 48),
		func(res: Variant) -> void:
			if res is Dictionary and _context_bar != null:
				_context_bar.set_filter_histogram(kind_i, res as Dictionary),
		0.18
	)

func _execute_click_pick_tool(pos: Vector2) -> void:
	if active_tool in ["eyedropper", "connected"]:
		var pick := rd_engine.pick_splat_at_pixel(Vector2i(pos), _camera.global_transform, _camera.get_camera_projection(), _sub_vp.size)
		if bool(pick.get("hit", false)):
			if active_tool == "eyedropper":
				_context_bar.eyedropper_color = pick["color"]
				_context_bar.eyedropper_has_picked = true
				_apply_eyedropper_selection(_context_bar.get_effective_bool_op(), false)
				_sync_context_bar_and_rebuild()
			else:
				var rad := _context_bar.connected_radius
				var csg_d := rd_engine.get_csg_program_dict()
				_run_connected_component_async(int(pick["source_index"]), rad, csg_d, _context_bar.get_effective_bool_op())
		else:
			_set_status("未命中有效场景点" if _is_zh() else "No valid splat hit")
		return

	if active_tool in ["vertical_align", "plane_align"]:
		var pick := rd_engine.pick_surface_at_pixel(Vector2i(pos), _camera.global_transform, _camera.get_camera_projection(), _sub_vp.size, true)
		if not bool(pick.get("hit", false)):
			if _overlay != null:
				_overlay.has_cursor_hint_swatch = false
				_overlay.cursor_hint_warn = true
				_overlay.cursor_hint_text = _t("editor.status.noSceneHit", "未命中有效场景")
				_overlay.queue_redraw()
			return
		var need := 2 if active_tool == "vertical_align" else 3
		if not _align_applied_state.is_empty() or align_pts.size() >= need:
			_reset_align_state(true)
		align_pts.append(pick["position"])
		_overlay.guide_points_3d = align_pts
		_overlay.guide_mode = "vertical" if active_tool == "vertical_align" else "plane"
		_overlay.guide_applied = false
		if align_pts.size() >= need:
			_apply_alignment_points()
		else:
			_update_align_hover_preview(true, pick["position"])
			_sync_context_bar_and_rebuild()
		return

	if active_tool == "scale_cal":
		var pick := rd_engine.pick_surface_at_pixel(Vector2i(pos), _camera.global_transform, _camera.get_camera_projection(), _sub_vp.size, true)
		if not bool(pick.get("hit", false)):
			if _overlay != null:
				_overlay.cursor_hint_warn = true
				_overlay.cursor_hint_text = "未命中实体表面，换个位置" if _is_zh() else "No solid surface hit"
				_overlay.queue_redraw()
			return
		if scale_calib_pts.size() >= 2:
			scale_calib_pts.clear()
		scale_calib_pts.append(pick["position"])
		_recompute_measurement()
		return

	if active_tool == "measure":
		# Sub-mode: 3-point reference base plane picking! (1:1 V1.9 measure-manager.js:1098-1121)
		if measure_picking_base_pts:
			var pick := rd_engine.pick_surface_at_pixel(Vector2i(pos), _camera.global_transform, _camera.get_camera_projection(), _sub_vp.size, true)
			if not bool(pick.get("hit", false)):
				if _overlay != null:
					_overlay.cursor_hint_warn = true
					_overlay.cursor_hint_text = "未命中实体表面，换个位置" if _is_zh() else "No solid surface hit"
					_overlay.queue_redraw()
				return
			measure_custom_base_pts.append(pick["position"])
			if measure_custom_base_pts.size() >= 3:
				measure_picking_base_pts = false
				measure_base_mode = 3
				measure_base_offset = 0.0
				_recompute_measurement()
				_commit_measure_undo_state("3点重定基准底面" if _is_zh() else "3-Point Base Plane")
				_set_status("已根据 3 个实体参考点重新拟合基准底面" if _is_zh() else "Refitted reference base plane from 3 points")
			else:
				_rebuild_measure_visuals()
				_sync_context_bar_and_rebuild()
				_set_status(("已选第 %d/3 个底面参考点" if _is_zh() else "Picked base point %d/3") % measure_custom_base_pts.size())
			return

		# Already closed -> clicks on empty surface do NOT destroy polygon (1:1 V1.9 measure-manager.js:1124)
		if measure_closed:
			return

		# rc12 #3.2: Single-clicking start vertex when >= 3 pts is reserved for dragging vertex #0 (never duplicates!)
		if measure_pts.size() >= 3 and not _camera.is_position_behind(measure_pts[0]):
			if pos.distance_to(_camera.unproject_position(measure_pts[0])) <= 14.0:
				return

		var pick := rd_engine.pick_surface_at_pixel(Vector2i(pos), _camera.global_transform, _camera.get_camera_projection(), _sub_vp.size, true)
		if not bool(pick.get("hit", false)):
			if _overlay != null:
				_overlay.cursor_hint_warn = true
				_overlay.cursor_hint_text = "未命中实体表面，换个位置" if _is_zh() else "No solid surface hit"
				_overlay.queue_redraw()
			return
		measure_pts.append(pick["position"])
		_sync_measure_state_non_undo()
		_recompute_measurement()

func _commit_2d_selection() -> void:
	var op := _context_bar.get_effective_bool_op()
	var rect := Rect2(_overlay.drag_start, _overlay.drag_end - _overlay.drag_start).abs()
	if active_tool == "box":
		if rect.size.x < 2.0 and rect.size.y < 2.0:
			return
		rd_engine.run_gpu_selection(0, op, _camera.global_transform, _camera.get_camera_projection(), _sub_vp.size, Vector4(rect.position.x, rect.position.y, rect.end.x, rect.end.y), PackedVector2Array(), Color.WHITE, 0.0, _context_bar.visible_only, null)
	elif active_tool == "ellipse":
		if rect.size.x < 2.0 and rect.size.y < 2.0:
			return
		var c := rect.get_center()
		rd_engine.run_gpu_selection(1, op, _camera.global_transform, _camera.get_camera_projection(), _sub_vp.size, Vector4(c.x, c.y, maxf(2.0, rect.size.x * 0.5), maxf(2.0, rect.size.y * 0.5)), PackedVector2Array(), Color.WHITE, 0.0, _context_bar.visible_only, null)
	elif active_tool == "lasso" and _overlay.lasso_points.size() >= 3:
		var bb := _poly_bounds(_overlay.lasso_points)
		rd_engine.run_gpu_selection(2, op, _camera.global_transform, _camera.get_camera_projection(), _sub_vp.size, bb, _overlay.lasso_points, Color.WHITE, 0.0, _context_bar.visible_only, null)
	elif active_tool == "brush" and _overlay.brush_points.size() >= 1:
		_commit_brush_stroke(_overlay.brush_points, op)
		return
	_refresh_counts_and_history()

func _commit_polygon_selection() -> void:
	if _overlay.polygon_points.size() < 3: return
	var bb := _poly_bounds(_overlay.polygon_points)
	rd_engine.run_gpu_selection(2, _context_bar.get_effective_bool_op(), _camera.global_transform, _camera.get_camera_projection(), _sub_vp.size, bb, _overlay.polygon_points, Color.WHITE, 0.0, _context_bar.visible_only, null)
	_overlay.polygon_points.clear()
	_overlay.queue_redraw()
	_refresh_counts_and_history()

func _commit_brush_stroke(stroke_pts: PackedVector2Array, op: int) -> void:
	if stroke_pts.is_empty():
		return
	# Single-stroke continuous capsule selection (1 GPU dispatch -> 1 single Undo step, full Replace/Add/Sub/Intersect!)
	var bb := _poly_bounds(stroke_pts)
	rd_engine.run_gpu_selection(3, op, _camera.global_transform, _camera.get_camera_projection(), _sub_vp.size, bb, stroke_pts, Color.WHITE, _context_bar.brush_radius, _context_bar.visible_only, null)
	_refresh_counts_and_history()

func _sync_brush_cursor_shape() -> void:
	if _sub_vp_container == null:
		return
	var hide_os_cursor := (active_tool == "brush") and (_overlay != null and _overlay.mouse_inside and not _overlay.suppress_brush_ring) and color_pick_mode.is_empty()
	_sub_vp_container.mouse_default_cursor_shape = Control.CURSOR_HELP if hide_os_cursor else Control.CURSOR_ARROW

func _build_semantic_op_overlay(parent: Control) -> void:
	_semantic_op_overlay = ColorRect.new()
	_semantic_op_overlay.set_anchors_preset(PRESET_FULL_RECT)
	_semantic_op_overlay.color = Color(0.031, 0.039, 0.063, 0.26)
	_semantic_op_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_semantic_op_overlay.visible = false
	parent.add_child(_semantic_op_overlay)

	_semantic_op_card = PanelContainer.new()
	_semantic_op_card.custom_minimum_size = Vector2(440, 86)
	_semantic_op_card.add_theme_stylebox_override("panel", ThemeManager.make_box(Color(0.078, 0.090, 0.118, 0.94), Color(1.0, 1.0, 1.0, 0.16), 1, 14, 18, 14, 16))
	_semantic_op_card.set_anchors_preset(PRESET_CENTER)
	_semantic_op_card.offset_left = -226
	_semantic_op_card.offset_right = 226
	_semantic_op_card.offset_top = -46
	_semantic_op_card.offset_bottom = 46
	_semantic_op_overlay.add_child(_semantic_op_card)

	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 14)
	hb.alignment = BoxContainer.ALIGNMENT_CENTER
	_semantic_op_card.add_child(hb)

	_semantic_op_spinner = Control.new()
	_semantic_op_spinner.custom_minimum_size = Vector2(34, 34)
	_semantic_op_spinner.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_semantic_op_spinner.draw.connect(func():
		var c := Vector2(17.0, 17.0)
		var a := _semantic_op_spin_angle
		var col_a := Color("#f59e0b") if _semantic_op_warn_mode else Color("#f97316")
		var col_b := Color("#fde047") if _semantic_op_warn_mode else Color("#fb923c")
		_semantic_op_spinner.draw_arc(c, 15.0, a, a + PI * 1.15, 28, col_a, 2.5, true)
		_semantic_op_spinner.draw_arc(c, 15.0, a + PI * 1.15, a + TAU, 16, Color(col_a.r, col_a.g, col_a.b, 0.22), 2.5, true)
		var b := -a * 0.72
		_semantic_op_spinner.draw_arc(c, 9.0, b, b + PI * 1.1, 24, col_b, 2.2, true)
		_semantic_op_spinner.draw_arc(c, 9.0, b + PI * 1.1, b + TAU, 14, Color(col_b.r, col_b.g, col_b.b, 0.22), 2.2, true)
	)
	hb.add_child(_semantic_op_spinner)

	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 5)
	hb.add_child(body)

	_semantic_op_mode_lbl = Label.new()
	_semantic_op_mode_lbl.text = "正在执行工具计算…"
	_semantic_op_mode_lbl.add_theme_font_size_override("font_size", 13)
	_semantic_op_mode_lbl.add_theme_color_override("font_color", Color("#f8fafc"))
	body.add_child(_semantic_op_mode_lbl)

	_semantic_op_bar = Control.new()
	_semantic_op_bar.custom_minimum_size = Vector2(220, 6)
	_semantic_op_bar.draw.connect(_draw_op_progress_bar)
	body.add_child(_semantic_op_bar)

	_semantic_op_stage_lbl = Label.new()
	_semantic_op_stage_lbl.text = "准备中…"
	_semantic_op_stage_lbl.add_theme_font_size_override("font_size", 11)
	_semantic_op_stage_lbl.add_theme_color_override("font_color", Color(0.82, 0.86, 0.92, 0.92))
	body.add_child(_semantic_op_stage_lbl)

	_semantic_op_note_lbl = Label.new()
	_semantic_op_note_lbl.visible = false
	_semantic_op_note_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_semantic_op_note_lbl.add_theme_font_size_override("font_size", 10)
	_semantic_op_note_lbl.add_theme_color_override("font_color", Color("#fbbf24"))
	body.add_child(_semantic_op_note_lbl)

	_semantic_op_cancel_btn = Button.new()
	_semantic_op_cancel_btn.text = "取消 Esc" if _is_zh() else "Cancel Esc"
	_semantic_op_cancel_btn.focus_mode = Control.FOCUS_NONE
	_semantic_op_cancel_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_semantic_op_cancel_btn.add_theme_font_size_override("font_size", 11)
	ThemeManager.style_ctx_btn(_semantic_op_cancel_btn, false, 7, 10, 5)
	_semantic_op_cancel_btn.pressed.connect(_cancel_active_tool_jobs)
	hb.add_child(_semantic_op_cancel_btn)

func _draw_op_progress_bar() -> void:
	if _semantic_op_bar == null:
		return
	var w := _semantic_op_bar.size.x
	var h := _semantic_op_bar.size.y
	if w <= 2.0 or h <= 1.0:
		return
	var r := h * 0.5
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1.0, 1.0, 1.0, 0.09)
	sb.set_corner_radius_all(int(ceil(r)))
	_semantic_op_bar.draw_style_box(sb, Rect2(0, 0, w, h))

	var t := _semantic_op_spin_angle * 0.22
	var c0 := Color("#d97706") if _semantic_op_warn_mode else Color("#ea580c")
	var c1 := Color("#fbbf24") if _semantic_op_warn_mode else Color("#fb923c")
	if _semantic_op_progress >= 0.0:
		var fw := maxf(h, w * clampf(_semantic_op_progress, 0.02, 1.0))
		var cr := minf(r, fw * 0.5)
		var sw := clampf(fw * 0.48, 32.0, 96.0)
		var sc := -sw * 0.5 + fmod(t * 0.9, 1.45) * (fw + sw)
		var steps := maxi(6, int(ceil(fw / 2.0)))
		var dx := fw / float(steps)
		for i in steps:
			var x0 := float(i) * dx
			var xm := x0 + dx * 0.5
			var hh := r
			if xm < cr:
				hh = sqrt(maxf(0.0, cr * cr - (cr - xm) * (cr - xm)))
			elif xm > fw - cr:
				hh = sqrt(maxf(0.0, cr * cr - (xm - (fw - cr)) * (xm - (fw - cr))))
			if hh <= 0.15: continue
			var col := c0.lerp(c1, clampf(xm / maxf(fw, 1.0), 0.0, 1.0))
			var rel := (xm - sc) / maxf(sw * 0.5, 1.0)
			if absf(rel) < 1.0:
				var bell := cos(rel * PI * 0.5)
				bell = bell * bell
				col = col.lerp(Color(1.0, 0.97, 0.90), bell * 0.55)
			_semantic_op_bar.draw_rect(Rect2(x0, r - hh, dx + 0.5, hh * 2.0), col, true)
	else:
		# Smooth feathered indeterminate wave (never a stiff rectangle!)
		var wave_w := w * 0.42
		var cx := -wave_w * 0.5 + fmod(t * 0.85, 1.0) * (w + wave_w)
		var steps := maxi(16, int(ceil(w / 2.5)))
		var dx := w / float(steps)
		for i in steps:
			var x0 := float(i) * dx
			var xm := x0 + dx * 0.5
			var rel := (xm - cx) / maxf(wave_w * 0.5, 1.0)
			if absf(rel) >= 1.0: continue
			var bell := cos(rel * PI * 0.5)
			bell = bell * bell
			var col := c0.lerp(c1, 0.5 + 0.5 * rel)
			col.a = bell * 0.92
			_semantic_op_bar.draw_rect(Rect2(x0, 0.5, dx + 0.5, h - 1.0), col, true)

func _set_op_overlay_warn_style(warn: bool) -> void:
	if _semantic_op_warn_mode == warn:
		return
	_semantic_op_warn_mode = warn
	if _semantic_op_card != null:
		var bd := Color(0.961, 0.620, 0.043, 0.68) if warn else Color(1.0, 1.0, 1.0, 0.16)
		_semantic_op_card.add_theme_stylebox_override("panel", ThemeManager.make_box(Color(0.078, 0.090, 0.118, 0.95), bd, 1, 14, 18, 14, 16))
	if _semantic_op_mode_lbl != null:
		_semantic_op_mode_lbl.add_theme_color_override("font_color", Color("#fde68a") if warn else Color("#f8fafc"))
	if _semantic_op_cancel_btn != null:
		ThemeManager.style_ctx_btn(_semantic_op_cancel_btn, warn, 7, 10, 5)

func show_semantic_op_overlay(vis: bool, mode_lbl: String = "", stage_lbl: String = "", note_lbl: String = "", visible_orbit_mode: bool = false, progress_01: float = -1.0, warn_mode: bool = false) -> void:
	if _semantic_op_overlay == null:
		return
	if vis and not _semantic_op_overlay.visible:
		_semantic_busy_start_ms = Time.get_ticks_msec()
	_semantic_op_overlay.visible = vis
	if not vis:
		_semantic_op_progress = -1.0
		_set_op_overlay_warn_style(false)
		return
	_semantic_op_progress = progress_01
	_set_op_overlay_warn_style(warn_mode)
	_semantic_op_mode_lbl.text = mode_lbl
	_semantic_op_stage_lbl.text = stage_lbl
	var final_note := note_lbl
	if final_note.is_empty():
		final_note = "按 Esc 或点击右侧按钮可随时取消当前工具计算" if _is_zh() else "Press Esc or Cancel anytime to abort safely"
	_semantic_op_note_lbl.text = final_note
	_semantic_op_note_lbl.visible = not final_note.is_empty()
	if visible_orbit_mode:
		(_semantic_op_overlay as ColorRect).color = Color(0.031, 0.039, 0.063, 0.10)
		_semantic_op_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_semantic_op_card.set_anchors_preset(PRESET_CENTER_TOP)
		_semantic_op_card.offset_left = -226
		_semantic_op_card.offset_right = 226
		_semantic_op_card.offset_top = 64
		_semantic_op_card.offset_bottom = 162
	else:
		(_semantic_op_overlay as ColorRect).color = Color(0.031, 0.039, 0.063, 0.26)
		_semantic_op_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
		_semantic_op_card.set_anchors_preset(PRESET_CENTER)
		_semantic_op_card.offset_left = -226
		_semantic_op_card.offset_right = 226
		_semantic_op_card.offset_top = -50
		_semantic_op_card.offset_bottom = 50
	if _semantic_op_bar != null:
		_semantic_op_bar.queue_redraw()

func _start_async_tool_job(title: String, initial_stage: String, worker_fn: Callable, on_done: Callable, show_delay_sec: float = 0.22) -> void:
	if _tool_job_active:
		_cancel_active_tool_jobs(true)
	SplatAlgorithms.reset_task_state()
	_tool_job_id += 1
	_tool_job_active = true
	_tool_job_title = title
	_tool_job_stage = initial_stage
	_tool_job_start_ms = Time.get_ticks_msec()
	_tool_job_last_prog = 0.0
	_tool_job_last_prog_ms = _tool_job_start_ms
	_tool_job_show_delay_ms = int(round(maxf(0.0, show_delay_sec) * 1000.0))
	_tool_job_overlay_shown = false
	_tool_job_timed_out = false
	_tool_job_on_done = on_done
	_tool_job_thread = Thread.new()
	var err := _tool_job_thread.start(worker_fn)
	if err != OK:
		_tool_job_active = false
		_tool_job_thread = null
		var sync_res: Variant = worker_fn.call()
		if on_done.is_valid():
			on_done.call(sync_res)

func _tick_async_tool_jobs(_delta: float) -> void:
	# Reap any canceled orphaned worker threads non-blockingly once C++ cancel check returns
	var keep_orphans: Array[Thread] = []
	for th in _tool_job_orphaned:
		if th != null:
			if th.is_alive():
				keep_orphans.append(th)
			else:
				th.wait_to_finish()
	_tool_job_orphaned = keep_orphans

	# Monitor long-running AI semantic/inpaint overlay for timeout/stall Esc reminder
	if _semantic_busy and _semantic_op_overlay != null and _semantic_op_overlay.visible and not _tool_job_active:
		var ai_sec := float(Time.get_ticks_msec() - _semantic_busy_start_ms) * 0.001
		if ai_sec >= 12.0 and not _semantic_op_warn_mode:
			_set_op_overlay_warn_style(true)
			_semantic_op_note_lbl.text = ("⚠ 推理耗时较长 (%.0fs)，可随时按 Esc 取消并恢复操作" if _is_zh() else "⚠ Taking longer than expected (%.0fs) — press Esc to cancel anytime") % ai_sec
			_semantic_op_note_lbl.visible = true

	if not _tool_job_active or _tool_job_thread == null:
		return

	if not _tool_job_thread.is_alive():
		var res: Variant = _tool_job_thread.wait_to_finish()
		var cb := _tool_job_on_done
		_tool_job_thread = null
		_tool_job_active = false
		_tool_job_on_done = Callable()
		if _tool_job_overlay_shown:
			_tool_job_overlay_shown = false
			show_semantic_op_overlay(false)
		if not SplatAlgorithms.is_cancel_requested() and cb.is_valid():
			cb.call(res)
		return

	var now_ms := Time.get_ticks_msec()
	var elapsed_ms := now_ms - _tool_job_start_ms
	var elapsed_s := float(elapsed_ms) * 0.001
	var tp := SplatAlgorithms.get_task_progress()
	var prog := clampf(float(tp.get("progress", 0.0)), 0.0, 1.0)
	var stg_s := String(tp.get("stage", ""))
	if not stg_s.is_empty():
		_tool_job_stage = stg_s
	if absf(prog - _tool_job_last_prog) > 0.004:
		_tool_job_last_prog = prog
		_tool_job_last_prog_ms = now_ms

	var stall_s := float(now_ms - _tool_job_last_prog_ms) * 0.001
	var is_slow := (elapsed_s >= 8.0) or (elapsed_s >= 4.5 and stall_s >= 4.5)
	if elapsed_ms >= _tool_job_show_delay_ms:
		_tool_job_overlay_shown = true
		var pct_i := int(round(prog * 100.0))
		var stg_line := "%s  (%d%% · %.1fs)" % [_tool_job_stage, pct_i, elapsed_s]
		var note_s := ""
		if is_slow:
			_tool_job_timed_out = true
			note_s = ("⚠ 计算耗时较长 / 疑似卡顿 (%.0fs)，可按 Esc 立即取消恢复界面" if _is_zh() else "⚠ Taking too long / possibly stalled (%.0fs) — press Esc to cancel safely") % elapsed_s
		else:
			note_s = "后台多线程加速计算中，可随时按 Esc 取消" if _is_zh() else "Running on background threads — press Esc anytime to cancel"
		show_semantic_op_overlay(true, _tool_job_title, stg_line, note_s, false, prog if prog > 0.01 else -1.0, is_slow)

func _cancel_active_tool_jobs(silent: bool = false) -> bool:
	var did_cancel := false
	if _sky_clean_busy:
		_sky_clean_cancel = true
		_sky_clean_run_id += 1
		SplatAlgorithms.request_cancel()
		did_cancel = true
	if _semantic_busy or (_semantic_op_overlay != null and _semantic_op_overlay.visible):
		_semantic_cancel_requested = true
		did_cancel = true
	if _tool_job_active:
		SplatAlgorithms.request_cancel()
		_tool_job_id += 1
		if _tool_job_thread != null:
			if _tool_job_thread.is_alive():
				_tool_job_orphaned.append(_tool_job_thread)
			else:
				_tool_job_thread.wait_to_finish()
			_tool_job_thread = null
		_tool_job_active = false
		_tool_job_overlay_shown = false
		_tool_job_on_done = Callable()
		did_cancel = true
	if did_cancel:
		show_semantic_op_overlay(false)
		if not silent:
			_set_status("已按 Esc 取消当前工具调用，页面状态已安全恢复" if _is_zh() else "Tool canceled via Esc — workspace recovered safely")
	return did_cancel

func is_async_tool_running() -> bool:
	return _tool_job_active or _semantic_busy or _sky_clean_busy

func _refresh_ai_models_status() -> void:
	if ai_runtime == null:
		return
	_ai_models_cache = ai_runtime.discover_models()
	var info := ai_runtime.get_runtime_info()
	_ai_models_cache["provider"] = String(info.get("provider", "DirectML GPU"))
	_ai_models_cache["active_sam_id"] = _preferred_sam_model_id
	if _context_bar != null:
		_context_bar.inpaint_l2_installed = bool(_ai_models_cache.get("lama_ready", false))
		_context_bar.inpaint_l2_downloading = _lama_dl_active
	if _menu_bar != null:
		_menu_bar.set_ai_models_status(_ai_models_cache)

func _open_offline_models_dir() -> void:
	var mdir := ai_runtime.get_primary_models_dir()
	DirAccess.make_dir_recursive_absolute(mdir)
	DirAccess.make_dir_recursive_absolute(mdir.path_join("lama"))
	OS.shell_open(mdir)
	_set_status(("已打开离线模型目录: %s（放入 lama/lama_fp32.onnx 即自动识别）" if _is_zh() else "Opened models dir: %s") % mdir)

func _start_download_lama_l2() -> void:
	_start_download_ai_model("lama-fp32")

func _cancel_ai_download() -> void:
	if not _lama_dl_active:
		return
	if _lama_http != null:
		_lama_http.cancel_request()
	if not _lama_dl_part.is_empty() and FileAccess.file_exists(_lama_dl_part):
		DirAccess.remove_absolute(_lama_dl_part)
	_lama_dl_active = false
	_ai_dl_model_id = ""
	if _context_bar != null:
		_context_bar.inpaint_l2_downloading = false
		_sync_context_bar_and_rebuild()
	if _menu_bar != null:
		_menu_bar.set_ai_model_download_state("", 0)
	_set_status("已取消模型下载并清理临时文件" if _is_zh() else "Canceled model download & cleaned partial file")

func _start_download_ai_model(model_id: String) -> void:
	if _lama_dl_active:
		return
	var mdir := ai_runtime.get_primary_models_dir()
	var specs := {
		"lama-fp32": {
			"subdir": "lama",
			"approx_mb": 198.0,
			"files": [
				{"rel": "Carve/LaMa-ONNX/resolve/main/lama_fp32.onnx", "name": "lama_fp32.onnx", "min_bytes": 10 * 1024 * 1024, "sha256": ""},
			],
		},
		"sam21-tiny-fp16": {
			"subdir": "sam21-tiny-fp16",
			"approx_mb": 74.0,
			"files": [
				{"rel": "onnx-community/sam2.1-hiera-tiny-ONNX/resolve/main/onnx/vision_encoder_fp16.onnx", "name": "vision_encoder_fp16.onnx", "min_bytes": 5 * 1024 * 1024, "sha256": ""},
				{"rel": "onnx-community/sam2.1-hiera-tiny-ONNX/resolve/main/onnx/prompt_encoder_mask_decoder_fp16.onnx", "name": "prompt_encoder_mask_decoder_fp16.onnx", "min_bytes": 1 * 1024 * 1024, "sha256": ""},
			],
		},
		"sam21-small-fp16": {
			"subdir": "sam21-small-fp16",
			"approx_mb": 91.0,
			"files": [
				{"rel": "onnx-community/sam2.1-hiera-small-ONNX/resolve/main/onnx/vision_encoder_fp16.onnx", "name": "vision_encoder_fp16.onnx", "min_bytes": 5 * 1024 * 1024, "sha256": ""},
				{"rel": "onnx-community/sam2.1-hiera-small-ONNX/resolve/main/onnx/prompt_encoder_mask_decoder_fp16.onnx", "name": "prompt_encoder_mask_decoder_fp16.onnx", "min_bytes": 1 * 1024 * 1024, "sha256": ""},
			],
		},
		"mobilesam": {
			"subdir": "mobilesam",
			"approx_mb": 40.0,
			"files": [
				{"rel": "Acly/MobileSAM/resolve/main/mobile_sam_image_encoder.onnx", "name": "mobile_sam_image_encoder.onnx", "min_bytes": 5 * 1024 * 1024, "sha256": ""},
				{"rel": "Acly/MobileSAM/resolve/main/sam_mask_decoder_single.onnx", "name": "sam_mask_decoder_single.onnx", "min_bytes": 1 * 1024 * 1024, "sha256": ""},
			],
		},
	}
	if not specs.has(model_id):
		return
	var sp: Dictionary = specs[model_id]
	var dst_dir := mdir.path_join(String(sp["subdir"]))
	DirAccess.make_dir_recursive_absolute(dst_dir)
	_ai_dl_model_id = model_id
	_ai_dl_approx_bytes = float(sp["approx_mb"]) * 1024.0 * 1024.0
	_ai_dl_files = []
	for fitem in sp["files"]:
		var d: Dictionary = fitem
		_ai_dl_files.append({
			"rel": String(d["rel"]),
			"dst": dst_dir.path_join(String(d["name"])),
			"min_bytes": int(d["min_bytes"]),
			"sha256": String(d["sha256"]),
		})
	_ai_dl_file_idx = 0
	_lama_dl_active = true
	if _context_bar != null and model_id == "lama-fp32":
		_context_bar.inpaint_l2_downloading = true
		_context_bar.inpaint_l2_dl_pct = 1
		_sync_context_bar_and_rebuild()
	if _menu_bar != null:
		_menu_bar.set_ai_model_download_state(model_id, 1)
	if _lama_http == null:
		_lama_http = HTTPRequest.new()
		_lama_http.use_threads = true
		_lama_http.timeout = 45.0
		_lama_http.request_completed.connect(_on_lama_download_completed)
		add_child(_lama_http)
	_begin_next_ai_download_file()

func _begin_next_ai_download_file() -> void:
	if _ai_dl_file_idx >= _ai_dl_files.size():
		var done_id := _ai_dl_model_id
		_lama_dl_active = false
		_ai_dl_model_id = ""
		_refresh_ai_models_status()
		if _menu_bar != null:
			_menu_bar.set_ai_model_download_state("", 0)
		if _context_bar != null and done_id == "lama-fp32":
			_context_bar.inpaint_l2_downloading = false
			_context_bar.inpaint_l2_installed = true
			_sync_context_bar_and_rebuild()
		_set_status(("AI 模型 [%s] 下载并通过 SHA-256 完整性校验！" if _is_zh() else "AI model [%s] downloaded & SHA-256 verified!") % done_id)
		return
	var entry: Dictionary = _ai_dl_files[_ai_dl_file_idx]
	_lama_dl_dst = String(entry["dst"])
	_lama_dl_part = _lama_dl_dst + ".part"
	var rel := String(entry["rel"])
	if _is_zh():
		_lama_dl_mirrors = ["https://hf-mirror.com/" + rel, "https://huggingface.co/" + rel]
	else:
		_lama_dl_mirrors = ["https://huggingface.co/" + rel, "https://hf-mirror.com/" + rel]
	_lama_dl_idx = 0
	_launch_lama_mirror_download()

func _launch_lama_mirror_download() -> void:
	if _lama_dl_idx >= _lama_dl_mirrors.size():
		var fail_id := _ai_dl_model_id
		_lama_dl_active = false
		_ai_dl_model_id = ""
		if _context_bar != null:
			_context_bar.inpaint_l2_downloading = false
			_sync_context_bar_and_rebuild()
		if _menu_bar != null:
			_menu_bar.set_ai_model_download_state("", 0)
		_set_status(("模型 [%s] 下载失败（请检查网络或手动放入离线模型目录）" if _is_zh() else "Model [%s] download failed across all mirrors") % fail_id)
		return
	var url := _lama_dl_mirrors[_lama_dl_idx]
	_lama_http.download_file = _lama_dl_part
	var err := _lama_http.request(url, ["User-Agent: SplatConvertStudio/2.0.0"])
	if err != OK:
		_lama_dl_idx += 1
		_launch_lama_mirror_download()
		return
	_set_status(("正在从镜像 #%d 下载 [%s] (%d/%d)…" if _is_zh() else "Downloading [%s] (%d/%d) from mirror #%d…") % [_lama_dl_idx + 1, _ai_dl_model_id, _ai_dl_file_idx + 1, _ai_dl_files.size()])

static func _compute_file_sha256_hex(file_path: String) -> String:
	var f := FileAccess.open(file_path, FileAccess.READ)
	if f == null:
		return ""
	var hc := HashingContext.new()
	if hc.start(HashingContext.HASH_SHA256) != OK:
		f.close()
		return ""
	while not f.eof_reached():
		var chunk := f.get_buffer(262144)
		if chunk.size() > 0:
			hc.update(chunk)
	f.close()
	return hc.finish().hex_encode().to_lower()

func _on_lama_download_completed(result: int, response_code: int, _headers: PackedStringArray, _body: PackedByteArray) -> void:
	if not _lama_dl_active:
		if not _lama_dl_part.is_empty() and FileAccess.file_exists(_lama_dl_part):
			DirAccess.remove_absolute(_lama_dl_part)
		return
	var entry: Dictionary = _ai_dl_files[_ai_dl_file_idx] if _ai_dl_file_idx < _ai_dl_files.size() else {}
	var min_bytes := int(entry.get("min_bytes", 1024 * 1024))
	var expected_sha := String(entry.get("sha256", "")).strip_edges().to_lower()
	if result == HTTPRequest.RESULT_SUCCESS and response_code >= 200 and response_code < 400 and FileAccess.file_exists(_lama_dl_part):
		var f := FileAccess.open(_lama_dl_part, FileAccess.READ)
		var sz := f.get_length() if f != null else 0
		if f != null: f.close()
		if sz >= min_bytes:
			var got_sha := _compute_file_sha256_hex(_lama_dl_part)
			var sha_ok := (not got_sha.is_empty()) and (expected_sha.is_empty() or got_sha == expected_sha)
			if sha_ok:
				if FileAccess.file_exists(_lama_dl_dst):
					DirAccess.remove_absolute(_lama_dl_dst)
				DirAccess.rename_absolute(_lama_dl_part, _lama_dl_dst)
				_ai_dl_file_idx += 1
				_begin_next_ai_download_file()
				return
			_set_status("下载文件 SHA-256 校验失败，已清理损坏临时文件并尝试备用镜像…" if _is_zh() else "SHA-256 mismatch; cleaned corrupted file, retrying mirror…")
	if FileAccess.file_exists(_lama_dl_part):
		DirAccess.remove_absolute(_lama_dl_part)
	_lama_dl_idx += 1
	_launch_lama_mirror_download()

func _compute_semantic_capture_sizes() -> Dictionary:
	var vp_w := maxi(128, _sub_vp.size.x)
	var vp_h := maxi(128, _sub_vp.size.y)
	var cap_scale := minf(1.0, 768.0 / float(maxi(vp_w, vp_h)))
	var cap_w := maxi(256, int(round(float(vp_w) * cap_scale)))
	var cap_h := maxi(256, int(round(float(vp_h) * cap_scale)))
	var pick_scale := minf(1.0, 512.0 / float(maxi(vp_w, vp_h)))
	var pw := maxi(128, int(round(float(vp_w) * pick_scale)))
	var ph := maxi(128, int(round(float(vp_h) * pick_scale)))
	return {"cap": Vector2i(cap_w, cap_h), "pick": Vector2i(pw, ph)}

func _decode_sam_on_image(img: Image, box_n: Vector4, pts: PackedVector2Array, lbls: PackedInt32Array, out_w: int, out_h: int, frame_key: String, ref_area_ratio: float = 0.0) -> Dictionary:
	var info := ai_runtime.get_runtime_info()
	if bool(info.get("sam_loaded", false)):
		var enc := ai_runtime.sam21_encode_image(img, frame_key)
		if bool(enc.get("ok", false)):
			var has_box := (box_n.z - box_n.x) > 0.004 and (box_n.w - box_n.y) > 0.004
			return ai_runtime.sam21_decode_mask(pts, lbls, box_n, has_box, out_w, out_h, ref_area_ratio)
	return ai_runtime.segment_box_fallback(img, box_n, out_w, out_h)

func _build_semantic_mode_badge(resolved_mode: String, valid_views: int, iou: float) -> String:
	if resolved_mode == "2d":
		var depth_s := "表面" if not _context_bar.semantic_depth_through else ("无限穿透" if _context_bar.semantic_depth_inf else ("穿透 %.2fm" % _context_bar.semantic_depth_m))
		if not _is_zh():
			depth_s = "Surface" if not _context_bar.semantic_depth_through else ("Through ∞" if _context_bar.semantic_depth_inf else ("Through %.2fm" % _context_bar.semantic_depth_m))
		return "2D · %s · IoU %.2f" % [depth_s, iou]
	return ("3D · %d视角 · IoU %.2f" if _is_zh() else "3D · %d views · IoU %.2f") % [valid_views, iou]

func _run_sam21_segmentation(reuse_cached_box: bool = false, op_override: int = -1, mode_override: int = -1) -> Dictionary:
	if not session.has_asset() or _semantic_busy:
		return {"ok": false}
	_semantic_busy = true
	_semantic_cancel_requested = false
	if telemetry != null: telemetry.suspend_watchdog(true)

	var eff_op := op_override if op_override >= 0 else _context_bar.get_effective_bool_op()
	var mode_setting := mode_override if mode_override >= 0 else _context_bar.semantic_mode # 0=Auto, 1=2D, 2=3D

	# Auto-discover & load offline SAM 2.1 / MobileSAM (zero hardcoded paths!)
	var info := ai_runtime.get_runtime_info()
	if not bool(info.get("sam_loaded", false)):
		ai_runtime.load_sam21_auto(_preferred_sam_model_id)
		info = ai_runtime.get_runtime_info()
		_refresh_ai_models_status()

	var using_dml := bool(info.get("using_directml", false))
	var sam_loaded := bool(info.get("sam_loaded", false))
	var provider_lbl := String(info.get("provider", "Fallback")) if sam_loaded else ("离线颜色兜底" if _is_zh() else "Color Fallback")
	var cpu_note := ""
	if sam_loaded and not using_dml:
		cpu_note = "当前为 CPU 推理模式，速度较慢（建议启用 DirectML GPU）" if _is_zh() else "Running on CPU fallback (slower than DirectML GPU)"
	elif not sam_loaded:
		cpu_note = "未检测到离线 SAM 2.1 ONNX，已启用边缘色度兜底引擎" if _is_zh() else "Offline SAM 2.1 ONNX not found; using built-in color fallback"

	var vp_sz := Vector2(maxf(1.0, float(_sub_vp.size.x)), maxf(1.0, float(_sub_vp.size.y)))
	var has_pts := (_overlay.semantic_pos_pts.size() + _overlay.semantic_neg_pts.size()) > 0
	var pts := PackedVector2Array()
	var lbls := PackedInt32Array()
	for p in _overlay.semantic_pos_pts:
		pts.append(Vector2(clampf(p.x / vp_sz.x, 0.0, 1.0), clampf(p.y / vp_sz.y, 0.0, 1.0)))
		lbls.append(1)
	for p in _overlay.semantic_neg_pts:
		pts.append(Vector2(clampf(p.x / vp_sz.x, 0.0, 1.0), clampf(p.y / vp_sz.y, 0.0, 1.0)))
		lbls.append(0)

	var ctx := _semantic_ctx
	var need_new_capture := (not reuse_cached_box) or ctx.is_empty()
	var need_redecode := need_new_capture or has_pts

	if need_new_capture:
		var has_box := last_semantic_box.size.x >= 4.0 and last_semantic_box.size.y >= 4.0
		if not has_box and not has_pts:
			_semantic_busy = false
			if telemetry != null: telemetry.suspend_watchdog(false)
			_set_status("请按住 Shift + 鼠标左键拖拽框选要分割的物体" if _is_zh() else "Shift+Left Drag a box to segment.")
			return {"ok": false}
		var box_n := Vector4(
			clampf(last_semantic_box.position.x / vp_sz.x, 0.0, 1.0),
			clampf(last_semantic_box.position.y / vp_sz.y, 0.0, 1.0),
			clampf(last_semantic_box.end.x / vp_sz.x, 0.0, 1.0),
			clampf(last_semantic_box.end.y / vp_sz.y, 0.0, 1.0))
		var sizes := _compute_semantic_capture_sizes()
		var cap_sz: Vector2i = sizes["cap"]
		var pick_sz: Vector2i = sizes["pick"]

		# Clean offscreen Vulkan RD capture (NO selection tint, NO grid, NO gizmo!) + R32UI pick buffer!
		var off := rd_engine.render_offscreen_view(_camera.global_transform, _camera.get_camera_projection(), cap_sz, pick_sz, true, 0.05)
		var cap_img: Image = off.get("image")
		if cap_img == null or cap_img.is_empty():
			cap_img = _sub_vp.get_texture().get_image()
		if cap_img == null or cap_img.is_empty():
			_semantic_busy = false
			if telemetry != null: telemetry.suspend_watchdog(false)
			return {"ok": false}

		var fkey := "primary:%d" % Time.get_ticks_usec()
		var pred := _decode_sam_on_image(cap_img, box_n, pts, lbls, pick_sz.x, pick_sz.y, fkey, 0.0)
		if not bool(pred.get("ok", false)) or pred.get("mask") == null:
			_semantic_busy = false
			if telemetry != null: telemetry.suspend_watchdog(false)
			_set_status("语义分割解码失败: " + String(pred.get("error", "")))
			return {"ok": false}

		var mask_img: Image = pred["mask"]
		var pick_ids: PackedByteArray = off.get("pick_ids", PackedByteArray())
		var pw := int(off.get("pick_w", pick_sz.x))
		var ph := int(off.get("pick_h", pick_sz.y))
		var auto_dec := SplatAlgorithms.classify_semantic_dimension(session, _camera.global_transform, mask_img, pick_ids, pw, ph)

		ctx = {
			"box_norm": box_n,
			"box_px": last_semantic_box,
			"image": cap_img,
			"frame_key": fkey,
			"mask": mask_img,
			"confidence": pred.get("confidence"),
			"predicted_iou": float(pred.get("predicted_iou", 0.8)),
			"object_score": float(pred.get("object_score", 0.95)),
			"prototype": pred.get("prototype", PackedFloat32Array()),
			"area_ratio": float(pred.get("mask_area_ratio", 0.05)),
			"pick_ids": pick_ids,
			"pick_w": pw,
			"pick_h": ph,
			"cap_sz": cap_sz,
			"cam_xform": _camera.global_transform,
			"cam_proj": _camera.get_camera_projection(),
			"is_ortho": (_camera.projection == Camera3D.PROJECTION_ORTHOGONAL),
			"auto_decision": auto_dec,
		}
		_semantic_ctx = ctx
	elif need_redecode:
		# Instant interactive point refinement reusing cached SAM encoder embeddings (<15ms!)
		var pred := _decode_sam_on_image(ctx["image"], ctx["box_norm"], pts, lbls, int(ctx["pick_w"]), int(ctx["pick_h"]), String(ctx["frame_key"]), 0.0)
		if bool(pred.get("ok", false)) and pred.get("mask") != null:
			ctx["mask"] = pred["mask"]
			ctx["confidence"] = pred.get("confidence")
			ctx["predicted_iou"] = float(pred.get("predicted_iou", 0.8))
			ctx["object_score"] = float(pred.get("object_score", 0.95))
			ctx["prototype"] = pred.get("prototype", PackedFloat32Array())
			ctx["area_ratio"] = float(pred.get("mask_area_ratio", 0.05))
			ctx["auto_decision"] = SplatAlgorithms.classify_semantic_dimension(session, ctx["cam_xform"], ctx["mask"], ctx["pick_ids"], int(ctx["pick_w"]), int(ctx["pick_h"]))
			_semantic_ctx = ctx

	# Resolve effective mode (Auto -> 2D or 3D; Manual 2D / 3D)
	var auto_mode := String(Dictionary(ctx.get("auto_decision", {})).get("mode", "3d"))
	var resolved_mode := auto_mode if mode_setting == 0 else ("2d" if mode_setting == 1 else "3d")
	if bool(ctx.get("is_ortho", false)):
		resolved_mode = "2d"
	_semantic_resolved_mode = resolved_mode
	_context_bar.semantic_resolved_mode = resolved_mode

	var csg_dict := rd_engine.get_csg_program_dict()

	# ---- 2D Semantic Selection (Surface / Finite Through / Infinite Through) ----
	if resolved_mode == "2d":
		var depth_mode_i := 1 if _context_bar.semantic_depth_through else 0
		var hit_ids := SplatAlgorithms.resolve_semantic_2d_selection(
			session, ctx["cam_xform"], ctx["cam_proj"], ctx["mask"],
			ctx["pick_ids"], int(ctx["pick_w"]), int(ctx["pick_h"]),
			depth_mode_i, _context_bar.semantic_depth_m, _context_bar.semantic_depth_inf, csg_dict)
		_semantic_depth_base_cursor = session.get_history_cursor()
		var changed := session.apply_selection_indices(hit_ids, eff_op, "Semantic 2D")
		_refresh_counts_and_history()
		rd_engine.invalidate_render_cache()

		var badge := _build_semantic_mode_badge("2d", 1, float(ctx.get("predicted_iou", 0.8)))
		_overlay.semantic_mask_visible = _context_bar.semantic_mask_preview
		_overlay.set_semantic_mask_preview(ctx["mask"], ctx["box_px"], badge, ctx["cam_xform"], true)
		_semantic_busy = false
		if telemetry != null: telemetry.suspend_watchdog(false)
		_activate_semantic_refine_bar()
		_sync_context_bar_and_rebuild()
		var depth_desc := "表面" if depth_mode_i == 0 else ("无限穿透" if _context_bar.semantic_depth_inf else ("穿透 %.2fm" % _context_bar.semantic_depth_m))
		_set_status(("语义分割 [2D·%s] (%s) 命中 %d 点（可实时拖动深度滑块微调）" if _is_zh() else "Semantic [2D·%s] (%s) matched %d splats") % [depth_desc, provider_lbl, hit_ids.size()])
		return {"ok": true, "resolved_mode": "2d", "hit_count": hit_ids.size(), "changed": changed, "valid_views": 1, "skipped_views": 0, "auto_decision": ctx["auto_decision"], "provider": provider_lbl}

	# ---- 3D Multi-View Semantic Selection (Stage 1 Occlusion Pre-Screen + Stage 2 Offscreen/Visible SAM + Stage 3 Carving & Graph BFS) ----
	var view_cnt := prefs.semantic_views_3d if prefs != null else 6
	var silent_3d := prefs.semantic_silent_3d if prefs != null else true
	var plan := SplatAlgorithms.plan_semantic_3d_views(
		session, ctx["cam_xform"], ctx["cam_proj"], ctx["mask"],
		ctx["pick_ids"], int(ctx["pick_w"]), int(ctx["pick_h"]), view_cnt)

	if not bool(plan.get("ok", false)):
		# Safe fallback to 2D surface if primary mask had zero surface hits
		var fb_ids := SplatAlgorithms.resolve_semantic_2d_selection(
			session, ctx["cam_xform"], ctx["cam_proj"], ctx["mask"],
			ctx["pick_ids"], int(ctx["pick_w"]), int(ctx["pick_h"]), 0, 0.8, false, csg_dict)
		session.apply_selection_indices(fb_ids, eff_op, "Semantic 3D Fallback")
		_refresh_counts_and_history()
		_overlay.set_semantic_mask_preview(ctx["mask"], ctx["box_px"], _build_semantic_mode_badge("2d", 1, float(ctx.get("predicted_iou", 0.8))), ctx["cam_xform"], true)
		_semantic_busy = false
		if telemetry != null: telemetry.suspend_watchdog(false)
		_activate_semantic_refine_bar()
		_sync_context_bar_and_rebuild()
		return {"ok": true, "resolved_mode": "3d", "hit_count": fb_ids.size(), "valid_views": 1, "skipped_views": 0}

	if not silent_3d:
		# Launch visible orbit stepping coroutine (lets user watch camera visit each valid view & Esc to cancel!)
		_run_sam21_visible_3d_async(ctx, plan, eff_op, csg_dict, provider_lbl, cpu_note)
		return {"ok": true, "resolved_mode": "3d", "async_visible": true}

	# Silent Offscreen 3D Multi-View (default — zero main camera movement, completes in ~0.25s on Vulkan + DirectML!)
	var planned_views: Array = plan.get("planned_views", [])
	var skipped_views: int = int(plan.get("skipped_views", 0))
	var is_floating: bool = bool(plan.get("is_floating", false))
	var underside_views: int = int(plan.get("underside_views", 0))
	var ref_proto: PackedFloat32Array = ctx.get("prototype", PackedFloat32Array())
	var prim_area: float = float(plan.get("primary_area_ratio", 0.05))
	var cap_sz: Vector2i = ctx["cap_sz"]
	var pick_sz := Vector2i(int(ctx["pick_w"]), int(ctx["pick_h"]))
	var v_proj: Projection = ctx["cam_proj"]
	# Include primary camera observation first so volumetric fusion evaluates primary silhouette containment on interior splats!
	var observations: Array = [{
		"is_primary": true,
		"cam_xform": ctx["cam_xform"],
		"cam_proj": v_proj,
		"mask": ctx["mask"],
		"pick_ids": ctx["pick_ids"],
		"pick_w": int(ctx["pick_w"]),
		"pick_h": int(ctx["pick_h"]),
		"weight": 1.6,
	}]

	for vi in planned_views.size():
		if _semantic_cancel_requested:
			break
		var vd: Dictionary = planned_views[vi]
		var vpos: Vector3 = vd["pos"]
		var vtgt: Vector3 = vd["target"]
		var is_under: bool = bool(vd.get("is_underside", false))
		var vxf := Transform3D().looking_at(vtgt - vpos, Vector3.UP)
		vxf.origin = vpos

		var voff := rd_engine.render_offscreen_view(vxf, v_proj, cap_sz, pick_sz, true, 0.05)
		var vimg: Image = voff.get("image")
		if vimg == null or vimg.is_empty():
			skipped_views += 1
			continue

		var vpts: PackedVector2Array = vd.get("visible_points", PackedVector2Array())
		var vlbls := PackedInt32Array()
		for _k in vpts.size(): vlbls.append(1)
		var vpred := _decode_sam_on_image(vimg, vd["projected_box"], vpts, vlbls, pick_sz.x, pick_sz.y, "v3d:%d:%d" % [vi, Time.get_ticks_usec()], prim_area)
		if not bool(vpred.get("ok", false)) or vpred.get("mask") == null:
			skipped_views += 1
			continue

		var vproto: PackedFloat32Array = vpred.get("prototype", PackedFloat32Array())
		var sim := SplatAIRuntime.cosine_similarity(ref_proto, vproto) if (not ref_proto.is_empty() and ref_proto.size() == vproto.size()) else 0.85
		var viou := float(vpred.get("predicted_iou", 0.0))
		var vobj := float(vpred.get("object_score", 0.95))
		var varea := float(vpred.get("mask_area_ratio", 0.0))
		var min_sim := 0.36 if is_under else 0.44
		var min_area := maxf(0.0005, prim_area * (0.08 if is_under else 0.12))
		var quality_ok := (
			viou >= 0.24 and
			vobj >= 0.30 and
			sim >= min_sim and
			varea >= min_area and
			varea <= minf(0.78, maxf(0.28, prim_area * 4.8))
		)
		if not quality_ok:
			skipped_views += 1
			continue

		observations.append({
			"is_primary": false,
			"cam_xform": vxf,
			"cam_proj": v_proj,
			"mask": vpred["mask"],
			"pick_ids": voff.get("pick_ids", PackedByteArray()),
			"pick_w": int(voff.get("pick_w", pick_sz.x)),
			"pick_h": int(voff.get("pick_h", pick_sz.y)),
			"weight": clampf(viou * (0.5 + 0.5 * sim), 0.5, 1.5),
		})

	var final_ids := SplatAlgorithms.fuse_semantic_3d_views(
		session, plan["primary_visible"], plan["primary_bg"],
		plan["anchor_center"], float(plan["obj_radius"]), observations, csg_dict, is_floating)
	var valid_views := observations.size()
	var changed := session.apply_selection_indices(final_ids, eff_op, "Semantic 3D (%dv)" % valid_views)
	_refresh_counts_and_history()
	rd_engine.invalidate_render_cache()

	var badge3d := _build_semantic_mode_badge("3d", valid_views, float(ctx.get("predicted_iou", 0.8)))
	if is_floating:
		badge3d = ("球形·" if _is_zh() else "Spherical·") + badge3d
	_overlay.semantic_mask_visible = _context_bar.semantic_mask_preview
	_overlay.set_semantic_mask_preview(ctx["mask"], ctx["box_px"], badge3d, ctx["cam_xform"], true)
	_semantic_busy = false
	if telemetry != null: telemetry.suspend_watchdog(false)
	_activate_semantic_refine_bar()
	_sync_context_bar_and_rebuild()

	var sphere_tag := ("·球形环绕" if _is_zh() else "·Spherical") if is_floating else ""
	var skip_txt := (("（跳过 %d 个遮挡视角）" if _is_zh() else " (skipped %d occluded)") % skipped_views) if skipped_views > 0 else ""
	_set_status(("语义分割 [3D%s·%d视角] (%s) 命中 %d 点%s" if _is_zh() else "Semantic [3D%s·%dv] (%s) matched %d splats%s") % [sphere_tag, valid_views, provider_lbl, final_ids.size(), skip_txt])
	return {
		"ok": true,
		"resolved_mode": "3d",
		"hit_count": final_ids.size(),
		"changed": changed,
		"valid_views": valid_views,
		"skipped_views": skipped_views,
		"is_floating": is_floating,
		"underside_views": underside_views,
		"under_support_coverage": float(plan.get("under_support_coverage", 1.0)),
		"auto_decision": ctx["auto_decision"],
		"provider": provider_lbl,
	}

## Interactive async wrapper for UI-triggered Semantic Segmentation (2D + Silent 3D + Visible 3D):
## Shows translucent spinner scrim + mode/stage/CPU-fallback warning + live Esc/Cancel between views!
func _run_sam21_interactive_async(reuse_cached_box: bool = false, op_override: int = -1, mode_override: int = -1) -> void:
	if not session.has_asset() or _semantic_busy:
		return
	# CRITICAL FIX (Item #6A): ALWAYS reset stale cancel flag from previous Esc or tool-leave BEFORE awaiting frame!
	_semantic_cancel_requested = false
	_semantic_run_id += 1
	var my_run_id := _semantic_run_id
	var info := ai_runtime.get_runtime_info()
	var cpu_note := ""
	if bool(info.get("sam_loaded", false)) and not bool(info.get("using_directml", false)):
		cpu_note = "当前为 CPU 推理模式，速度较慢（建议启用 DirectML GPU）" if _is_zh() else "Running on CPU fallback (slower than DirectML GPU)"
	var mode_setting := mode_override if mode_override >= 0 else _context_bar.semantic_mode
	var m_title := ("AI 语义分割 · 自动判别 2D/3D" if mode_setting == 0 else ("AI 语义分割 · 2D 单视角" if mode_setting == 1 else "AI 语义分割 · 3D 多视角")) if _is_zh() else "AI Semantic Segmentation"
	show_semantic_op_overlay(true, m_title, "正在编码视口并解析目标轮廓…" if _is_zh() else "Encoding viewport & decoding mask…", cpu_note, false)
	await get_tree().process_frame
	if _semantic_cancel_requested or my_run_id != _semantic_run_id:
		if my_run_id == _semantic_run_id:
			show_semantic_op_overlay(false)
		return
	var res := _run_sam21_segmentation(reuse_cached_box, op_override, mode_override)
	if my_run_id == _semantic_run_id and not bool(res.get("async_visible", false)):
		show_semantic_op_overlay(false)

func _run_sam21_visible_3d_async(ctx: Dictionary, plan: Dictionary, eff_op: int, csg_dict: Dictionary, provider_lbl: String, cpu_note: String) -> void:
	var my_run_id := _semantic_run_id
	var orig_xf := _camera.global_transform
	var orig_tgt := _cam_ctrl.target
	var planned_views: Array = plan.get("planned_views", [])
	var skipped_views: int = int(plan.get("skipped_views", 0))
	var is_floating: bool = bool(plan.get("is_floating", false))
	var ref_proto: PackedFloat32Array = ctx.get("prototype", PackedFloat32Array())
	var prim_area: float = float(plan.get("primary_area_ratio", 0.05))
	var cap_sz: Vector2i = ctx["cap_sz"]
	var pick_sz := Vector2i(int(ctx["pick_w"]), int(ctx["pick_h"]))
	var v_proj: Projection = ctx["cam_proj"]
	var observations: Array = [{
		"is_primary": true,
		"cam_xform": ctx["cam_xform"],
		"cam_proj": v_proj,
		"mask": ctx["mask"],
		"pick_ids": ctx["pick_ids"],
		"pick_w": int(ctx["pick_w"]),
		"pick_h": int(ctx["pick_h"]),
		"weight": 1.6,
	}]
	var mode_title := ("3D 球形环绕语义分割（悬空目标）" if is_floating else "3D 多视角语义分割（可见环绕）") if _is_zh() else ("3D Spherical Semantic (Floating)" if is_floating else "3D Multi-View Semantic (Visible Orbit)")

	show_semantic_op_overlay(true, mode_title, "正在初始化环绕视角…" if _is_zh() else "Preparing views…", cpu_note, true)
	for vi in planned_views.size():
		if _semantic_cancel_requested or my_run_id != _semantic_run_id:
			break
		var vd: Dictionary = planned_views[vi]
		var is_under: bool = bool(vd.get("is_underside", false))
		var under_s := ("（底部仰视）" if _is_zh() else " (Underside)") if is_under else ""
		show_semantic_op_overlay(true, mode_title, (("正在识别视角 %d / %d%s…" if _is_zh() else "Inferring view %d / %d%s…") % [vi + 2, planned_views.size() + 1, under_s]), cpu_note, true)
		var vpos: Vector3 = vd["pos"]
		var vtgt: Vector3 = vd["target"]
		# Smooth camera pose glide instead of harsh teleportation!
		_cam_ctrl.animate_to_pose(vpos, vtgt, Vector3.UP, 0.16)
		var wait_frames := 0
		while _cam_ctrl.is_animating() and wait_frames < 24 and not _semantic_cancel_requested and my_run_id == _semantic_run_id:
			await get_tree().process_frame
			wait_frames += 1
		if _semantic_cancel_requested or my_run_id != _semantic_run_id:
			break
		_camera.global_position = vpos
		_camera.look_at(vtgt, Vector3.UP)
		_cam_ctrl.target = vtgt
		rd_engine.invalidate_render_cache()
		await get_tree().process_frame
		if _semantic_cancel_requested or my_run_id != _semantic_run_id:
			break

		var vxf := _camera.global_transform
		var voff := rd_engine.render_offscreen_view(vxf, v_proj, cap_sz, pick_sz, true, 0.05)
		var vimg: Image = voff.get("image")
		if vimg == null or vimg.is_empty():
			skipped_views += 1
			continue
		var vpts: PackedVector2Array = vd.get("visible_points", PackedVector2Array())
		var vlbls := PackedInt32Array()
		for _k in vpts.size(): vlbls.append(1)
		var vpred := _decode_sam_on_image(vimg, vd["projected_box"], vpts, vlbls, pick_sz.x, pick_sz.y, "v3dv:%d:%d" % [vi, Time.get_ticks_usec()], prim_area)
		if not bool(vpred.get("ok", false)) or vpred.get("mask") == null:
			skipped_views += 1
			continue
		var vproto: PackedFloat32Array = vpred.get("prototype", PackedFloat32Array())
		var sim := SplatAIRuntime.cosine_similarity(ref_proto, vproto) if (not ref_proto.is_empty() and ref_proto.size() == vproto.size()) else 0.85
		var viou := float(vpred.get("predicted_iou", 0.0))
		var vobj := float(vpred.get("object_score", 0.95))
		var varea := float(vpred.get("mask_area_ratio", 0.0))
		var min_sim := 0.36 if is_under else 0.44
		var min_area := maxf(0.0005, prim_area * (0.08 if is_under else 0.12))
		if viou >= 0.24 and vobj >= 0.30 and sim >= min_sim and varea >= min_area and varea <= minf(0.78, maxf(0.28, prim_area * 4.8)):
			observations.append({
				"is_primary": false,
				"cam_xform": vxf, "cam_proj": v_proj, "mask": vpred["mask"],
				"pick_ids": voff.get("pick_ids", PackedByteArray()),
				"pick_w": int(voff.get("pick_w", pick_sz.x)), "pick_h": int(voff.get("pick_h", pick_sz.y)),
				"weight": clampf(viou * (0.5 + 0.5 * sim), 0.5, 1.5),
			})
		else:
			skipped_views += 1

	# Always restore main camera cleanly (stop any residual orbit animation first so pose lock stays bit-exact)
	_cam_ctrl.snap_immediate()
	_camera.global_transform = orig_xf
	_cam_ctrl.target = orig_tgt
	rd_engine.invalidate_render_cache()
	if my_run_id == _semantic_run_id:
		show_semantic_op_overlay(false)

	if not _semantic_cancel_requested and my_run_id == _semantic_run_id:
		var final_ids := SplatAlgorithms.fuse_semantic_3d_views(
			session, plan["primary_visible"], plan["primary_bg"],
			plan["anchor_center"], float(plan["obj_radius"]), observations, csg_dict, is_floating)
		var valid_views := observations.size()
		session.apply_selection_indices(final_ids, eff_op, "Semantic 3D (%dv)" % valid_views)
		_refresh_counts_and_history()
		_overlay.semantic_mask_visible = _context_bar.semantic_mask_preview
		var badge3d := _build_semantic_mode_badge("3d", valid_views, float(ctx.get("predicted_iou", 0.8)))
		if is_floating:
			badge3d = ("球形·" if _is_zh() else "Spherical·") + badge3d
		_overlay.set_semantic_mask_preview(ctx["mask"], ctx["box_px"], badge3d, ctx["cam_xform"], true)
		var sphere_tag := ("·球形环绕" if _is_zh() else "·Spherical") if is_floating else ""
		_set_status(("语义分割 [3D%s·%d视角] (%s) 命中 %d 点" if _is_zh() else "Semantic [3D%s·%dv] (%s) matched %d splats") % [sphere_tag, valid_views, provider_lbl, final_ids.size()])
		_activate_semantic_refine_bar()

	if my_run_id == _semantic_run_id:
		_semantic_busy = false
		_semantic_cancel_requested = false
		if telemetry != null: telemetry.suspend_watchdog(false)
		_sync_context_bar_and_rebuild()

func _reapply_cached_semantic_2d_depth() -> Dictionary:
	if _semantic_ctx.is_empty() or _semantic_resolved_mode != "2d":
		return {"ok": false}
	# Roll back previous live depth step so dragging the slider collapses into 1 clean Undo step!
	if _semantic_depth_base_cursor >= 0 and session.get_history_cursor() == _semantic_depth_base_cursor + 1:
		session.jump_to_history(_semantic_depth_base_cursor)
	else:
		_semantic_depth_base_cursor = session.get_history_cursor()

	var depth_mode_i := 1 if _context_bar.semantic_depth_through else 0
	var csg_dict := rd_engine.get_csg_program_dict()
	var hit_ids := SplatAlgorithms.resolve_semantic_2d_selection(
		session, _semantic_ctx["cam_xform"], _semantic_ctx["cam_proj"], _semantic_ctx["mask"],
		_semantic_ctx["pick_ids"], int(_semantic_ctx["pick_w"]), int(_semantic_ctx["pick_h"]),
		depth_mode_i, _context_bar.semantic_depth_m, _context_bar.semantic_depth_inf, csg_dict)
	var depth_lbl := "Surface" if depth_mode_i == 0 else ("Inf" if _context_bar.semantic_depth_inf else ("%.2fm" % _context_bar.semantic_depth_m))
	var changed := session.apply_selection_indices(hit_ids, _context_bar.get_effective_bool_op(), "Semantic 2D (%s)" % depth_lbl)
	_refresh_counts_and_history()
	rd_engine.invalidate_render_cache()
	_overlay.set_semantic_mask_preview(_semantic_ctx["mask"], _semantic_ctx["box_px"], _build_semantic_mode_badge("2d", 1, float(_semantic_ctx.get("predicted_iou", 0.8))), _semantic_ctx["cam_xform"], true)
	_overlay.invalidate_semantic_mask_if_camera_moved()
	_set_status(("2D 深度实时刷新 [%s]：命中 %d 点" if _is_zh() else "2D Depth Live [%s]: %d splats") % [depth_lbl, hit_ids.size()])
	_activate_semantic_refine_bar()
	_sync_context_bar_and_rebuild()
	return {"ok": true, "hit_count": hit_ids.size(), "changed": changed}

# ==============================================================================
# Post-Semantic Selection Refinement Bar + Monochrome Closed-Shell Mode
# ==============================================================================
func get_display_dropdown() -> StudioDropdown:
	return _display_opt

func get_context_bar() -> EditorContextBar:
	return _context_bar

func _clear_semantic_refine_state() -> void:
	_semantic_refine_base_ids = PackedInt32Array()
	_semantic_refine_base_cursor = -1
	_semantic_refine_pending.clear()
	_semantic_refine_timer = 0.0
	if _context_bar != null:
		_context_bar.semantic_refine_ready = false
		_context_bar.semantic_refine_mono = false
		_context_bar.semantic_refine_tol = 0.0
		_context_bar.semantic_refine_interior_count = 0
		_context_bar.semantic_refine_closed_shell = false

func _activate_semantic_refine_bar() -> void:
	if session == null or not session.has_asset() or _context_bar == null:
		return
	var cur_ids := session.get_selected_source_indices()
	if cur_ids.is_empty():
		_clear_semantic_refine_state()
		return
	_semantic_refine_base_ids = cur_ids
	_semantic_refine_base_cursor = session.get_history_cursor()
	_semantic_refine_pending.clear()
	_semantic_refine_timer = 0.0

	_context_bar.semantic_refine_ready = true
	_context_bar.semantic_refine_mono = false
	_context_bar.semantic_refine_tol = 0.0
	_context_bar.semantic_refine_count = cur_ids.size()
	_context_bar.semantic_refine_surface_count = cur_ids.size()
	_context_bar.semantic_refine_interior_count = 0
	_context_bar.semantic_refine_closed_shell = false

	# Instant dominant color pre-extraction (<1ms since tol=0 skips scene scan)
	var probe := SplatAlgorithms.refine_semantic_selection(
		session, _semantic_refine_base_ids, false, 0.0, 0.24, 0.05, false, false, {}
	)
	if bool(probe.get("ok", false)):
		var dc = probe.get("dominant_color")
		if dc is Color:
			_context_bar.semantic_refine_dom_color = dc

func _on_semantic_refine_changed(mono_mode: bool, tol: float, color_tol: float, reach: float, fill_interior: bool, connected_only: bool, immediate: bool) -> void:
	_semantic_refine_pending = {
		"mono": mono_mode,
		"tol": tol,
		"color_tol": color_tol,
		"reach": reach,
		"fill_interior": fill_interior,
		"connected_only": connected_only,
	}
	if immediate:
		_semantic_refine_timer = 0.0
		_apply_semantic_refine_now()
	else:
		_semantic_refine_timer = 0.065

func _tick_debounced_semantic_refine(delta: float) -> void:
	if _semantic_refine_pending.is_empty():
		return
	if _semantic_refine_timer > 0.0:
		_semantic_refine_timer -= delta
		return
	_apply_semantic_refine_now()

func _apply_semantic_refine_now() -> Dictionary:
	var params := _semantic_refine_pending.duplicate()
	_semantic_refine_pending.clear()
	_semantic_refine_timer = 0.0
	if session == null or not session.has_asset() or _semantic_refine_base_ids.is_empty():
		return {"ok": false}
	if params.is_empty():
		params = {
			"mono": _context_bar.semantic_refine_mono,
			"tol": _context_bar.semantic_refine_mono_tol if _context_bar.semantic_refine_mono else _context_bar.semantic_refine_tol,
			"color_tol": _context_bar.semantic_refine_color_tol,
			"reach": _context_bar.semantic_refine_reach,
			"fill_interior": _context_bar.semantic_refine_fill_interior,
			"connected_only": _context_bar.semantic_refine_connected_only,
		}

	var mono := bool(params.get("mono", false))
	var tol := float(params.get("tol", 0.0))
	var color_tol := float(params.get("color_tol", 0.24))
	var reach := float(params.get("reach", 0.35))
	var fill_int := bool(params.get("fill_interior", true))
	var conn_only := bool(params.get("connected_only", true))
	var csg_dict := rd_engine.get_csg_program_dict()

	SplatAlgorithms.reset_task_state()
	var res := SplatAlgorithms.refine_semantic_selection(
		session, _semantic_refine_base_ids, mono, tol, color_tol, reach, fill_int, conn_only, csg_dict
	)
	if not bool(res.get("ok", false)):
		return res

	# Coalesce continuous refinement adjustments into 1 clean Undo step
	if _semantic_refine_base_cursor >= 0 and session.get_history_cursor() == _semantic_refine_base_cursor + 1:
		session.jump_to_history(_semantic_refine_base_cursor)
	else:
		_semantic_refine_base_cursor = session.get_history_cursor()

	var hit_ids: PackedInt32Array = res.get("indices", PackedInt32Array())
	var hist_lbl := ("单色物体微调" if mono else "语义选区微调") if _is_zh() else ("Monochrome Refine" if mono else "Semantic Refine")
	session.apply_selection_indices(hit_ids, 0, hist_lbl)
	_context_bar.update_semantic_refine_stats(res)
	_refresh_counts_and_history()
	rd_engine.invalidate_render_cache()

	var surf_n := int(res.get("surface_count", hit_ids.size()))
	var intr_n := int(res.get("interior_count", 0))
	var ms := float(res.get("elapsed_ms", 0.0))
	if mono:
		if intr_n > 0:
			_set_status(("单色物体模式：表层 %d 点 + 闭合内部 %d 点 = 共 %d 点 (%.1fms)" if _is_zh() else "Monochrome: %d surface + %d interior = %d splats (%.1fms)") % [surf_n, intr_n, hit_ids.size(), ms])
		else:
			_set_status(("单色物体模式：主色邻域匹配 %d 点 (%.1fms)" if _is_zh() else "Monochrome: %d matched splats (%.1fms)") % [hit_ids.size(), ms])
	else:
		_set_status(("语义选区微调 [容差 %+.0f%%]：当前 %d 点 (%.1fms)" if _is_zh() else "Semantic Refine [tol %+.0f%%]: %d splats (%.1fms)") % [tol * 100.0, hit_ids.size(), ms])
	return res

func _on_semantic_refine_reset() -> void:
	if session == null or not session.has_asset() or _semantic_refine_base_ids.is_empty():
		return
	_semantic_refine_pending.clear()
	_semantic_refine_timer = 0.0
	if _semantic_refine_base_cursor >= 0 and session.get_history_cursor() == _semantic_refine_base_cursor + 1:
		session.jump_to_history(_semantic_refine_base_cursor)
	else:
		session.apply_selection_indices(_semantic_refine_base_ids, 0, "重置语义选区" if _is_zh() else "Reset Semantic Refine")
	_context_bar.semantic_refine_mono = false
	_context_bar.semantic_refine_tol = 0.0
	_context_bar.semantic_refine_mono_tol = 0.16
	_context_bar.semantic_refine_color_tol = 0.24
	_context_bar.semantic_refine_reach = 0.35
	_context_bar.semantic_refine_fill_interior = true
	_context_bar.semantic_refine_connected_only = true
	_context_bar.semantic_refine_count = _semantic_refine_base_ids.size()
	_context_bar.semantic_refine_surface_count = _semantic_refine_base_ids.size()
	_context_bar.semantic_refine_interior_count = 0
	_context_bar.semantic_refine_closed_shell = false
	_refresh_counts_and_history()
	rd_engine.invalidate_render_cache()
	_sync_context_bar_and_rebuild()
	_set_status("已恢复本次语义分割的初始选区" if _is_zh() else "Restored base semantic selection")

func _on_semantic_refine_closed() -> void:
	_semantic_refine_pending.clear()
	_semantic_refine_timer = 0.0
	if _context_bar != null:
		_context_bar.semantic_refine_ready = false
	_sync_context_bar_and_rebuild()

func _run_plane_inpaint(level_override: int = -1) -> Dictionary:
	if not session.has_asset():
		return {"ok": false}
	if last_inpaint_box.size.x < 4.0 or last_inpaint_box.size.y < 4.0:
		_set_status("请按住 Shift + 左键拖拽框选缺口区域" if _is_zh() else "Shift+Left Drag a box around the hole to inpaint.")
		return {"ok": false}
	if session.get_objects().size() >= 64:
		_set_status("场景对象已达上限 (64)，请先合并部分补片" if _is_zh() else "Max scene objects (64) reached")
		return {"ok": false}

	if telemetry != null: telemetry.suspend_watchdog(true)
	var eff_level := level_override if level_override >= 0 else _context_bar.inpaint_level
	var vp_sz := Vector2(maxf(1.0, float(_sub_vp.size.x)), maxf(1.0, float(_sub_vp.size.y)))
	var box_n := Vector4(
		clampf(last_inpaint_box.position.x / vp_sz.x, 0.0, 1.0),
		clampf(last_inpaint_box.position.y / vp_sz.y, 0.0, 1.0),
		clampf(last_inpaint_box.end.x / vp_sz.x, 0.0, 1.0),
		clampf(last_inpaint_box.end.y / vp_sz.y, 0.0, 1.0))

	# 1. Exact V1.9 R32UI collar sampling + 140-iter RANSAC plane fit + ray-plane unproject + 512x512 Ortho camera!
	var pick_scale := minf(1.0, 512.0 / maxf(vp_sz.x, vp_sz.y))
	var pw := maxi(128, int(round(vp_sz.x * pick_scale)))
	var ph := maxi(128, int(round(vp_sz.y * pick_scale)))
	var off := rd_engine.render_offscreen_view(_camera.global_transform, _camera.get_camera_projection(), Vector2i(0, 0), Vector2i(pw, ph), true, 0.06)
	var fit := SplatAlgorithms.fit_inpaint_plane_from_pick(
		session, _camera.global_transform, _camera.get_camera_projection(),
		box_n, off.get("pick_ids", PackedByteArray()), int(off.get("pick_w", pw)), int(off.get("pick_h", ph)))

	if not bool(fit.get("ok", false)):
		if telemetry != null: telemetry.suspend_watchdog(false)
		_set_status(("平面补洞失败: " if _is_zh() else "Plane Inpaint failed: ") + String(fit.get("error", "")))
		return fit

	_overlay.set_inpaint_plane_preview(fit.get("quad_world", PackedVector3Array()), fit["origin"], fit["normal"])

	# 2. If L2 (LaMa ONNX), capture clean 512x512 top-down orthographic view perpendicular to fitted plane!
	var lama_repaired: Image = null
	var lama_provider := ""
	if eff_level == 2:
		var l_res := ai_runtime.load_lama_auto()
		if not bool(l_res.get("ok", false)):
			_refresh_ai_models_status()
			_sync_context_bar_and_rebuild()
			if telemetry != null: telemetry.suspend_watchdog(false)
			var mdir := String(l_res.get("models_root", ai_runtime.get_primary_models_dir()))
			_set_status(("未检测到本地 LaMa L2 模型 (lama_fp32.onnx)，请点击底部【下载 L2 模型】或放入 %s/lama/" if _is_zh() else "LaMa L2 model missing; click Download L2 or place lama_fp32.onnx in %s/lama/") % mdir)
			return {"ok": false, "need_download_l2": true, "models_root": mdir}
		lama_provider = String(l_res.get("provider", "DirectML"))
		var ortho_off := rd_engine.render_offscreen_view(
			fit["ortho_xform"], fit["ortho_proj"],
			Vector2i(512, 512), Vector2i(0, 0), true, 0.0, Color(0.0, 0.0, 0.0, 1.0))
		var ortho_img: Image = ortho_off.get("image")
		if ortho_img == null or ortho_img.is_empty():
			if telemetry != null: telemetry.suspend_watchdog(false)
			_set_status("L2 正交视角离线渲染失败" if _is_zh() else "L2 orthographic capture failed")
			return {"ok": false}
		var inp_out := ai_runtime.lama_inpaint(ortho_img, fit["lama_mask"])
		if not bool(inp_out.get("ok", false)) or inp_out.get("image") == null:
			if telemetry != null: telemetry.suspend_watchdog(false)
			_set_status("LaMa L2 推理失败: " + String(inp_out.get("error", "")))
			return {"ok": false, "error": String(inp_out.get("error", ""))}
		lama_repaired = inp_out["image"]

	# 3. Synthesize oriented anisotropic planar Gaussians & append as non-destructive Scene Object (1:1 V1.9!)
	var next_num := session.get_objects().size()
	var obj_name := ("补洞补片 L%d #%d" if _is_zh() else "Inpaint Patch L%d #%d") % [eff_level, next_num]
	var res := SplatAlgorithms.generate_plane_inpaint_v2(
		session, fit, eff_level, inpaint_solid_color, lama_repaired, _context_bar.inpaint_feather, obj_name)

	if telemetry != null: telemetry.suspend_watchdog(false)
	if bool(res.get("ok", false)):
		_refresh_all_panels()
		_update_bounds_visual()
		_sync_context_bar_and_rebuild()
		rd_engine.invalidate_render_cache()
		var extra_tag := (" · " + lama_provider) if not lama_provider.is_empty() else ""
		_set_status(("平面补洞 L%d%s 已生成 %d 个贴面高斯点（独立图层：%s，可随时 Ctrl+Z 撤回）" if _is_zh() else "Plane Inpaint L%d%s created %d splats (%s)") % [eff_level, extra_tag, int(res.get("added_count", 0)), obj_name])
	else:
		_set_status(("平面补洞失败: " if _is_zh() else "Plane Inpaint failed: ") + String(res.get("error", "")))
	return res

# =============================================================================
# M09b: One-Click Aerial 3DGS Sky Cleanup (Multi-Layer Peeling + Spikes + Halo + Horizon)
# =============================================================================

func _make_sky_shader_backdrop(shader_code: String) -> Sky:
	var sh := Shader.new()
	sh.code = shader_code
	var mat := ShaderMaterial.new()
	mat.shader = sh
	var sk := Sky.new()
	sk.sky_material = mat
	return sk

func set_sky_inspection_backdrop(mode: String) -> void:
	if _world_env == null or _world_env.environment == null:
		return
	var env := _world_env.environment
	if mode == "default":
		_restore_sky_inspection_backdrop()
		return
	if _sky_saved_env.is_empty():
		_sky_saved_env = {
			"bg_mode": env.background_mode,
			"bg_color": env.background_color,
			"sky": env.sky,
		}
	_sky_backdrop_mode = mode
	match mode:
		"night_blue":
			env.background_mode = Environment.BG_COLOR
			env.background_color = Color("#071530")
		"black":
			env.background_mode = Environment.BG_COLOR
			env.background_color = Color("#000000")
		"sunset":
			if _sky_sunset_sky == null:
				_sky_sunset_sky = _make_sky_shader_backdrop("""
shader_type sky;
void sky() {
	float h = clamp(EYEDIR.y * 0.5 + 0.5, 0.0, 1.0);
	vec3 nadir = vec3(0.14, 0.05, 0.08);
	vec3 horiz = vec3(0.95, 0.36, 0.14);
	vec3 mid   = vec3(0.68, 0.16, 0.24);
	vec3 zen   = vec3(0.16, 0.07, 0.24);
	vec3 col = mix(nadir, horiz, smoothstep(0.32, 0.50, h));
	col = mix(col, mid, smoothstep(0.50, 0.68, h));
	col = mix(col, zen, smoothstep(0.68, 0.96, h));
	COLOR = col;
}
""")
			env.background_mode = Environment.BG_SKY
			env.sky = _sky_sunset_sky
		"checker":
			if _sky_checker_sky == null:
				_sky_checker_sky = _make_sky_shader_backdrop("""
shader_type sky;
void sky() {
	vec2 cell = floor(FRAGCOORD.xy / 18.0);
	float chk = mod(cell.x + cell.y, 2.0);
	COLOR = mix(vec3(0.08, 0.09, 0.11), vec3(0.17, 0.19, 0.23), chk);
}
""")
			env.background_mode = Environment.BG_SKY
			env.sky = _sky_checker_sky
		_:
			_restore_sky_inspection_backdrop()
			return
	if _context_bar != null:
		_context_bar.sync_sky_backdrop_buttons(_sky_backdrop_mode)
	rd_engine.invalidate_render_cache()

func _restore_sky_inspection_backdrop() -> void:
	_sky_backdrop_mode = "default"
	if _world_env != null and _world_env.environment != null and not _sky_saved_env.is_empty():
		var env := _world_env.environment
		env.background_mode = int(_sky_saved_env.get("bg_mode", Environment.BG_COLOR))
		env.background_color = Color(_sky_saved_env.get("bg_color", Color("#15171b")))
		env.sky = _sky_saved_env.get("sky", null)
	_sky_saved_env.clear()
	if _context_bar != null:
		_context_bar.sync_sky_backdrop_buttons("default")
	if rd_engine != null:
		rd_engine.invalidate_render_cache()

func _reset_sky_cleanup_ui_state(free_session_cache: bool) -> void:
	_sky_clean_cancel = true
	_sky_clean_run_id += 1
	_sky_clean_busy = false
	_sky_preview_pending.clear()
	_sky_preview_timer = 0.0
	_restore_sky_inspection_backdrop()
	if session != null:
		session.cancel_sky_cleanup(free_session_cache)
	if _context_bar != null:
		_context_bar.sky_clean_ready = false
		_context_bar.sky_clean_busy = false
		_context_bar.sky_clean_backdrop = "default"
		_context_bar.sky_clean_matched_total = 0

func _await_sky_worker(worker_fn: Callable, my_run_id: int, title: String, base_stage: String, prog_lo: float, prog_hi: float) -> Variant:
	SplatAlgorithms.reset_task_state()
	var th := Thread.new()
	var err := th.start(worker_fn)
	if err != OK:
		return worker_fn.call()
	while th.is_alive():
		if _sky_clean_cancel or my_run_id != _sky_clean_run_id:
			SplatAlgorithms.request_cancel()
			_tool_job_orphaned.append(th)
			return {"ok": false, "canceled": true}
		var tp := SplatAlgorithms.get_task_progress()
		var sub_p := clampf(float(tp.get("progress", 0.0)), 0.0, 1.0)
		var stg_s := String(tp.get("stage", ""))
		var p_eff := lerpf(prog_lo, prog_hi, sub_p)
		show_semantic_op_overlay(true, title, stg_s if not stg_s.is_empty() else base_stage, "", false, p_eff, false)
		await get_tree().process_frame
	return th.wait_to_finish()

func _run_sky_cleanup_analysis_async() -> Dictionary:
	if not session.has_asset():
		_set_status("请先加载 3DGS 模型后再使用一键清理天空" if _is_zh() else "Load a 3DGS asset first")
		return {"ok": false}
	if _sky_clean_busy:
		return {"ok": false, "busy": true}

	# Clear any prior uncommitted sky preview cleanly before re-analyzing
	if session.has_sky_cleanup_preview():
		session.cancel_sky_cleanup(true)
	_sky_preview_pending.clear()
	_sky_preview_timer = 0.0

	_sky_clean_run_id += 1
	var my_run_id := _sky_clean_run_id
	_sky_clean_busy = true
	_sky_clean_cancel = false
	if _context_bar != null:
		_context_bar.sky_clean_busy = true
		_context_bar.sky_clean_ready = false
		_sync_context_bar_and_rebuild()
	if telemetry != null:
		telemetry.suspend_watchdog(true)

	var t0 := Time.get_ticks_msec()
	var title := "一键清理天空（航拍五阶段引擎）" if _is_zh() else "One-Click Aerial Sky Cleanup"
	show_semantic_op_overlay(true, title, "Stage 0 · 估计核心场景尺度与天空壳层…" if _is_zh() else "Stage 0 · Estimating core scene & sky dome…", "", false, 0.04, false)
	await get_tree().process_frame

	# Optional Apache-2.0/MIT sky_seg.onnx auto-discovery (0 MB required; accelerates if user installed one)
	var use_onnx := false
	var sk_load := ai_runtime.load_sky_seg_auto()
	if bool(sk_load.get("ok", false)):
		use_onnx = true

	# Stage 0: Core Scene Density-Locked Estimation & Complementary Virtual Camera Rig
	var plan_v: Variant = await _await_sky_worker(
		func() -> Variant: return SplatAlgorithms.plan_sky_cleanup_rig(session, 12),
		my_run_id, title,
		"Stage 0 · 构建互补虚拟相机阵列…" if _is_zh() else "Stage 0 · Planning virtual camera rig…",
		0.04, 0.14
	)
	var plan: Dictionary = plan_v if plan_v is Dictionary else {}
	if _sky_clean_cancel or my_run_id != _sky_clean_run_id or not bool(plan.get("ok", false)):
		_finish_sky_analysis_abort(my_run_id, String(plan.get("error", "")))
		return {"ok": false, "canceled": _sky_clean_cancel}

	var views: Array = plan.get("views", [])
	var is_aerial := bool(plan.get("is_aerial", true))
	var prev_sh := rd_engine.get_active_sh_degree()
	# Temporarily switch to SH0 for rapid offscreen sky renders (restored cleanly below!)
	if prev_sh > 0:
		rd_engine.set_active_sh_degree(0)

	var cap_sz := Vector2i(384, 384)
	var peel_rounds_done := 0
	var aborted := false

	# Stage 1 (Round 0) + Stage 2 (Round 1..2 Onion-Peeling with Sky-Color Backfill!)
	var max_rounds := 3 if is_aerial else 1
	for round_i in range(max_rounds):
		if _sky_clean_cancel or my_run_id != _sky_clean_run_id:
			aborted = true
			break
		var r_views: Array = views if round_i == 0 else []
		if round_i > 0:
			# Round 2 & 3 focus on upward low-altitude + zenith + half perimeter views for crisp multi-layer peeling
			for vi in range(views.size()):
				var vd: Dictionary = views[vi]
				var kind_s := String(vd.get("kind", ""))
				if kind_s == "low_upward" or kind_s == "zenith" or (vi % 2 == 0):
					r_views.append(vd)
			if r_views.is_empty():
				r_views = views

		var r_prog_base := 0.15 + float(round_i) * 0.21
		var r_prog_cap_end := r_prog_base + 0.13
		var captures: Array = []
		for vi in range(r_views.size()):
			if _sky_clean_cancel or my_run_id != _sky_clean_run_id:
				aborted = true
				break
			var vd: Dictionary = r_views[vi]
			var prog_v := lerpf(r_prog_base, r_prog_cap_end, float(vi) / float(maxi(1, r_views.size())))
			var r_lbl := ("Stage 1 · 初始多视角天空扫描 (%d/%d)" if round_i == 0 else "Stage 2 · 第 %d 轮洋葱剥离重渲染 (%d/%d)") if _is_zh() else ("Stage 1 · Initial multi-view scan (%d/%d)" if round_i == 0 else "Stage 2 · Onion-peeling round %d (%d/%d)")
			var stg_txt := (r_lbl % [vi + 1, r_views.size()]) if round_i == 0 else (r_lbl % [round_i + 1, vi + 1, r_views.size()])
			show_semantic_op_overlay(true, title, stg_txt, "", false, prog_v, false)
			var off := rd_engine.render_offscreen_view(
				vd["xform"], vd["proj"], cap_sz, cap_sz, true, 0.04, Color(0.0, 0.0, 0.0, 0.0))
			if bool(off.get("ok", false)) and off.get("image") != null:
				var cdict := {
					"xform": vd["xform"],
					"proj": vd["proj"],
					"fov_deg": float(vd.get("fov_deg", 68.0)),
					"weight": float(vd.get("weight", 1.0)),
					"image": off["image"],
					"pick_ids": off.get("pick_ids", PackedByteArray()),
					"pick_w": int(off.get("pick_w", cap_sz.x)),
					"pick_h": int(off.get("pick_h", cap_sz.y)),
				}
				if use_onnx:
					var opred := ai_runtime.run_sky_seg(off["image"], cap_sz.x, cap_sz.y)
					if bool(opred.get("ok", false)) and opred.get("prob_img") != null:
						cdict["onnx_prob"] = opred["prob_img"]
				captures.append(cdict)
			if (vi % 2) == 1:
				await get_tree().process_frame

		if aborted or captures.is_empty():
			break

		var r_idx_local := round_i
		var r_res_v: Variant = await _await_sky_worker(
			func() -> Variant: return SplatAlgorithms.process_sky_cleanup_round(session, plan, captures, r_idx_local),
			my_run_id, title,
			("Stage %d · 正在融合多视角天空投票…" % (1 if round_i == 0 else 2)) if _is_zh() else "Fusing multi-view sky votes…",
			r_prog_cap_end, r_prog_base + 0.20
		)
		var r_res: Dictionary = r_res_v if r_res_v is Dictionary else {}
		if _sky_clean_cancel or my_run_id != _sky_clean_run_id or not bool(r_res.get("ok", false)):
			aborted = true
			break
		peel_rounds_done = round_i + 1
		var peel_ids: PackedInt32Array = r_res.get("peel_indices", PackedInt32Array())
		var peel_ratio := float(r_res.get("peel_ratio", 0.0))
		if round_i + 1 < max_rounds and peel_ids.size() >= 1500 and (round_i == 0 or peel_ratio >= 0.0005):
			session.set_sky_peel_mask(peel_ids)
		else:
			break

	# Always restore temporary peel mask & SH degree cleanly!
	session.clear_sky_peel_mask()
	if prev_sh > 0:
		rd_engine.set_active_sh_degree(prev_sh)
	rd_engine.invalidate_render_cache()

	if aborted or _sky_clean_cancel or my_run_id != _sky_clean_run_id:
		_finish_sky_analysis_abort(my_run_id, "")
		return {"ok": false, "canceled": true}

	# Stage 3 & Stage 4: World Vertical Spikes + Fog Blobs + Rooftop White Halo + Far Horizon Scores
	var fin_v: Variant = await _await_sky_worker(
		func() -> Variant: return SplatAlgorithms.finalize_sky_cleanup_scores(session, plan),
		my_run_id, title,
		"Stage 3 & 4 · 计算 3D 冲天尖刺、雾球与楼顶白帽评分…" if _is_zh() else "Stage 3 & 4 · Scoring 3D spikes, roof halos & horizon…",
		0.76, 0.98
	)
	var fin: Dictionary = fin_v if fin_v is Dictionary else {}
	if _sky_clean_cancel or my_run_id != _sky_clean_run_id or not bool(fin.get("ok", false)):
		_finish_sky_analysis_abort(my_run_id, String(fin.get("error", "")))
		return {"ok": false, "canceled": _sky_clean_cancel}

	# Begin live 60 FPS non-destructive preview!
	session.begin_sky_cleanup_preview()
	var prev_res := apply_sky_cleanup_preview_now()
	var total_ms := Time.get_ticks_msec() - t0

	_sky_clean_busy = false
	show_semantic_op_overlay(false)
	if telemetry != null:
		telemetry.suspend_watchdog(false)

	if _context_bar != null:
		_context_bar.sky_clean_busy = false
		_context_bar.sky_clean_ready = true
		_context_bar.sky_clean_is_aerial = is_aerial
		_context_bar.update_sky_clean_stats(prev_res)
		_sync_context_bar_and_rebuild()

	var matched_tot := int(prev_res.get("matched_total", 0))
	var matched_spk := int(prev_res.get("matched_spike", 0))
	var pct := float(prev_res.get("ratio_pct", 0.0))
	if not is_aerial and matched_tot < 500:
		_set_status(("天空分析完成 (%.2fs)：当前模型为紧凑单体场景，未检测到显著航拍天空壳层（主体已自动保护）" if _is_zh() else "Sky scan done (%.2fs): compact object detected — subject protected") % [float(total_ms) * 0.001])
	else:
		_set_status(("一键清理天空预览就绪 (%.2fs · %d轮剥离)：命中 %s 点 (%.1f%% · 含尖刺/雾球 %s 点)，拖动滑块或切换暗色背景检视，满意后点击「应用清理」" if _is_zh() else "Sky cleanup ready (%.2fs · %d rounds): %s pts (%.1f%% · spikes %s)") % [
			float(total_ms) * 0.001, peel_rounds_done, _fmt_commas(matched_tot), pct, _fmt_commas(matched_spk)
		])

	var out := prev_res.duplicate(true)
	out["analyze_ms"] = total_ms
	out["is_aerial"] = is_aerial
	out["peel_rounds"] = peel_rounds_done
	out["used_onnx"] = use_onnx
	return out

func _finish_sky_analysis_abort(my_run_id: int, err_msg: String) -> void:
	if my_run_id == _sky_clean_run_id:
		_sky_clean_busy = false
		show_semantic_op_overlay(false)
		if telemetry != null:
			telemetry.suspend_watchdog(false)
		if session != null:
			session.clear_sky_peel_mask()
			session.cancel_sky_cleanup(true)
		if _context_bar != null:
			_context_bar.sky_clean_busy = false
			_context_bar.sky_clean_ready = false
			_sync_context_bar_and_rebuild()
		if not err_msg.is_empty():
			_set_status(("天空分析失败: " if _is_zh() else "Sky analysis failed: ") + err_msg)

func _queue_sky_cleanup_preview(sky_str: float, spike_on: bool, spike_str: float, halo_str: float, horizon_str: float, hide_prev: bool) -> void:
	_sky_preview_pending = {
		"sky": sky_str, "spike_on": spike_on, "spike": spike_str,
		"halo": halo_str, "horizon": horizon_str, "hide": hide_prev,
	}
	var pts := session.get_point_count() if session.has_asset() else 0
	_sky_preview_timer = 0.030 if pts >= 3000000 else 0.012

func _tick_debounced_sky_preview(delta: float) -> void:
	if _sky_preview_pending.is_empty():
		return
	_sky_preview_timer -= delta
	if _sky_preview_timer > 0.0:
		return
	var req := _sky_preview_pending.duplicate()
	_sky_preview_pending.clear()
	_sky_preview_timer = 0.0
	if not session.has_asset() or not session.has_sky_cleanup_cache() or _sky_clean_busy:
		return
	apply_sky_cleanup_preview_now(
		float(req["sky"]), bool(req["spike_on"]), float(req["spike"]),
		float(req["halo"]), float(req["horizon"]), bool(req["hide"])
	)

func apply_sky_cleanup_preview_now(
	sky_str: float = -1.0,
	spike_on_override: Variant = null,
	spike_str: float = -1.0,
	halo_str: float = -1.0,
	horizon_str: float = -1.0,
	hide_prev_override: Variant = null) -> Dictionary:

	if not session.has_asset() or not session.has_sky_cleanup_cache():
		return {"ok": false}
	var s_sky := sky_str if sky_str >= 0.0 else _context_bar.sky_clean_sky_str
	var s_sp_on := bool(spike_on_override) if spike_on_override != null else _context_bar.sky_clean_spike_on
	var s_spk := spike_str if spike_str >= 0.0 else _context_bar.sky_clean_spike_str
	var s_hal := halo_str if halo_str >= 0.0 else _context_bar.sky_clean_halo_str
	var s_hor := horizon_str if horizon_str >= 0.0 else _context_bar.sky_clean_horizon_str
	var s_hid := bool(hide_prev_override) if hide_prev_override != null else _context_bar.sky_clean_hide_preview
	_context_bar.sky_clean_sky_str = s_sky
	_context_bar.sky_clean_spike_on = s_sp_on
	_context_bar.sky_clean_spike_str = s_spk
	_context_bar.sky_clean_halo_str = s_hal
	_context_bar.sky_clean_horizon_str = s_hor
	_context_bar.sky_clean_hide_preview = s_hid

	var res := session.update_sky_cleanup_preview(s_sky, s_sp_on, s_spk, s_hal, s_hor, s_hid)
	if bool(res.get("ok", false)):
		_context_bar.update_sky_clean_stats(res)
		_refresh_counts_and_history()
		rd_engine.invalidate_render_cache()
	return res

func commit_sky_cleanup_now(as_selection_only: bool = false) -> Dictionary:
	_sky_preview_pending.clear()
	_sky_preview_timer = 0.0
	if not session.has_asset() or not session.has_sky_cleanup_preview():
		return {"ok": false, "changed": 0}
	var lbl := ("天空识别选区" if as_selection_only else "一键清理天空") if _is_zh() else ("Sky Selection" if as_selection_only else "One-Click Sky Cleanup")
	var res := session.commit_sky_cleanup(as_selection_only, lbl)
	_restore_sky_inspection_backdrop()
	ai_runtime.unload_sky_seg()
	if _context_bar != null:
		_context_bar.sky_clean_ready = false
		_context_bar.sky_clean_busy = false
	_refresh_all_panels()
	_update_bounds_visual()
	rd_engine.invalidate_render_cache()
	var ch := int(res.get("changed", 0))
	if as_selection_only:
		_set_status(("已将 %s 个天空点转为选区（可用画笔/套索/语义继续微调，Ctrl+Z 一步撤销）" if _is_zh() else "Converted %s sky splats to selection") % _fmt_commas(ch))
	else:
		_set_status(("一键清理天空已提交：软删除 %s 个天空/尖刺点（单步原子历史，按 Ctrl+Z 可一步还原）" if _is_zh() else "Sky cleanup applied: soft-deleted %s splats (1 Undo step)") % _fmt_commas(ch))
	if active_tool == "sky_clean":
		_select_tool("browse")
	return res

func cancel_sky_cleanup_now(exit_to_browse: bool = true) -> void:
	_reset_sky_cleanup_ui_state(true)
	ai_runtime.unload_sky_seg()
	_refresh_counts_and_history()
	_update_bounds_visual()
	rd_engine.invalidate_render_cache()
	_set_status("已取消天空清理预览，场景与背景已无损恢复" if _is_zh() else "Canceled sky cleanup preview — scene & backdrop restored")
	if exit_to_browse and active_tool == "sky_clean":
		_select_tool("browse")

func _begin_post_load_outlier_scan() -> void:
	if session == null or not session.has_asset():
		return
	_outlier_scan_run_id += 1
	var rid := _outlier_scan_run_id
	if _outlier_scan_thread != null:
		if _outlier_scan_thread.is_started():
			_outlier_scan_thread.wait_to_finish()
		_outlier_scan_thread = null
	_outlier_scan_for_id = rid
	_outlier_scan_active = true
	SplatAlgorithms.reset_task_state()
	_outlier_scan_thread = Thread.new()
	var err := _outlier_scan_thread.start(Callable(self, "_worker_detect_outliers"))
	if err != OK:
		_outlier_scan_thread = null
		_outlier_scan_active = false
		var od := SplatAlgorithms.detect_scene_outliers(session, 0)
		if rid == _outlier_scan_run_id:
			_on_post_load_outlier_scan_done(od)

func _worker_detect_outliers() -> Dictionary:
	return SplatAlgorithms.detect_scene_outliers(session, 0)

func _on_post_load_outlier_scan_done(od: Dictionary) -> void:
	_last_outlier_detection = od
	if not session.has_asset() or is_safe_mode:
		_pending_post_outlier_align = false
		post_load_outlier_scan_finished.emit(od)
		return
	if bool(od.get("has_outliers", false)):
		var clusters: Array = od.get("clusters", [])
		_rebuild_outlier_3d_boxes(od)
		if _overlay != null:
			_overlay.set_outlier_overlay(clusters, _is_zh())
		_focus_outlier_overview(od)
		_update_outlier_banner_text()
		if _outlier_banner != null:
			_outlier_banner.visible = true
		if _tilt_banner != null:
			_tilt_banner.visible = false
		var ocnt := int(od.get("outlier_count", 0))
		var ccnt := int(od.get("cluster_count", clusters.size()))
		_set_status(("检测到 %s 个悬浮/极远离群点（%d 处独立簇），已自动拉远视角并以红框蒙板标出" if _is_zh() else "Detected %s detached outliers (%d cluster(s)) — pulled back camera & highlighted in red") % [_fmt_commas(ocnt), ccnt])
		post_load_outlier_scan_finished.emit(od)
	else:
		_clear_outlier_detection_ui()
		post_load_outlier_scan_finished.emit(od)
		_run_post_load_ground_align_check()

func _rebuild_outlier_3d_boxes(od: Dictionary) -> void:
	if _outlier_imm == null or _outlier_inst == null:
		return
	_outlier_imm.clear_surfaces()
	var clusters: Array = od.get("clusters", [])
	if clusters.is_empty():
		_outlier_inst.visible = false
		return
	var clean_diag := maxf(0.2, float(od.get("clean_diag", 4.0)))
	var min_half := maxf(0.05, clean_diag * 0.018)
	_outlier_imm.surface_begin(Mesh.PRIMITIVE_LINES)
	for cl in clusters:
		var bmin: Vector3 = cl.get("min", Vector3.ZERO)
		var bmax: Vector3 = cl.get("max", Vector3.ZERO)
		var ctr := (bmin + bmax) * 0.5
		var half := ((bmax - bmin) * 0.5).max(Vector3(min_half, min_half, min_half))
		var p0 := ctr - half
		var p1 := ctr + half
		var c000 := Vector3(p0.x, p0.y, p0.z)
		var c100 := Vector3(p1.x, p0.y, p0.z)
		var c010 := Vector3(p0.x, p1.y, p0.z)
		var c110 := Vector3(p1.x, p1.y, p0.z)
		var c001 := Vector3(p0.x, p0.y, p1.z)
		var c101 := Vector3(p1.x, p0.y, p1.z)
		var c011 := Vector3(p0.x, p1.y, p1.z)
		var c111 := Vector3(p1.x, p1.y, p1.z)
		# 12 full edges of the red 3D bounding box
		for edge in [
			[c000, c100], [c010, c110], [c001, c101], [c011, c111],
			[c000, c010], [c100, c110], [c001, c011], [c101, c111],
			[c000, c001], [c100, c101], [c010, c011], [c110, c111],
		]:
			_outlier_imm.surface_add_vertex(edge[0])
			_outlier_imm.surface_add_vertex(edge[1])
	_outlier_imm.surface_end()
	_outlier_inst.visible = true

func _focus_outlier_overview(od: Dictionary) -> void:
	if _cam_ctrl == null or _camera == null:
		return
	var fmin: Vector3 = od.get("camera_focus_min", od.get("clean_min", Vector3(-1, -1, -1)))
	var fmax: Vector3 = od.get("camera_focus_max", od.get("clean_max", Vector3(1, 1, 1)))
	var c := (fmin + fmax) * 0.5
	var fspan := maxf(0.4, fmin.distance_to(fmax))
	var exact_diag := maxf(fspan, float(od.get("exact_diag", fspan)))
	_camera.near = clampf(fspan * 0.0005, 0.005, 0.5)
	_camera.far = maxf(4000.0, exact_diag * 20.0)

	# Choose viewing direction perpendicular to the principal spread of [main body + outliers]
	# so both main body and outlier clusters sit cleanly separated on screen!
	var odir: Vector3 = od.get("outlier_dir", Vector3(0, 1, 0))
	if odir.length_squared() < 1e-4:
		odir = Vector3(0, 1, 0)
	else:
		odir = odir.normalized()
	var fext := (fmax - fmin).abs()
	var vertical_dominant := fext.y > maxf(fext.x, fext.z) * 0.65
	var elev := 0.13 if vertical_dominant else 0.28
	var horiz := Vector3(odir.x, 0.0, odir.z)
	var view_side: Vector3
	if horiz.length() > 0.20:
		var perp := Vector3(-horiz.z, 0.0, horiz.x).normalized()
		view_side = (perp * sqrt(1.0 - elev * elev) + Vector3(0.0, elev, 0.0)).normalized()
	else:
		view_side = Vector3(0.84, elev, 0.52).normalized()
	var dist := fspan * (1.38 if vertical_dominant else 1.32)
	var end_pos := c + view_side * dist
	_cam_ctrl.set_scene_scale(fspan)
	_cam_ctrl.animate_to_pose(end_pos, c, Vector3.UP, 0.45)

func _update_outlier_banner_text() -> void:
	if _outlier_title_lbl == null or _outlier_desc_lbl == null:
		return
	var ocnt := int(_last_outlier_detection.get("outlier_count", 0))
	var ccnt := int(_last_outlier_detection.get("cluster_count", 0))
	var infl := float(_last_outlier_detection.get("diag_inflation", 1.0))
	if _is_zh():
		_outlier_title_lbl.text = "检测到悬浮 / 极远离群点（共 %s 点 · %d 处独立簇）" % [_fmt_commas(ocnt), maxi(1, ccnt)]
		_outlier_desc_lbl.text = "离群点使场景包围盒膨胀约 %.1f×；已自动拉远视角并以红框与高亮蒙板标出，建议一键清理后再执行地面矫正（支持 Ctrl+Z 一步撤回）。" % infl
		if _outlier_clean_btn != null: _outlier_clean_btn.text = "一键清理离群点"
		if _outlier_select_btn != null: _outlier_select_btn.text = "转为选区检视"
		if _outlier_skip_btn != null: _outlier_skip_btn.text = "保留并跳过"
	else:
		_outlier_title_lbl.text = "Detached Outliers Detected (%s pts · %d cluster(s))" % [_fmt_commas(ocnt), maxi(1, ccnt)]
		_outlier_desc_lbl.text = "Outliers inflate bounds by %.1fx. Camera pulled back with red boxes & masks; clean them before ground alignment (1-step Ctrl+Z undo)." % infl
		if _outlier_clean_btn != null: _outlier_clean_btn.text = "Clean Outliers"
		if _outlier_select_btn != null: _outlier_select_btn.text = "Select to Inspect"
		if _outlier_skip_btn != null: _outlier_skip_btn.text = "Keep & Skip"

func _clear_outlier_detection_ui() -> void:
	if _outlier_banner != null:
		_outlier_banner.visible = false
	if _outlier_imm != null:
		_outlier_imm.clear_surfaces()
	if _outlier_inst != null:
		_outlier_inst.visible = false
	if _overlay != null:
		_overlay.clear_outlier_overlay()

func _accept_outlier_cleanup() -> void:
	if not session.has_asset():
		_clear_outlier_detection_ui()
		return
	var ids: PackedInt32Array = _last_outlier_detection.get("indices", PackedInt32Array())
	var clean_min: Vector3 = _last_outlier_detection.get("clean_min", session.get_bounds()["min"])
	var clean_max: Vector3 = _last_outlier_detection.get("clean_max", session.get_bounds()["max"])
	_clear_outlier_detection_ui()
	var del_n := 0
	if ids.size() > 0:
		del_n = session.soft_delete_indices(ids, "清理离群点" if _is_zh() else "Clean Outliers")
	_refresh_all_panels()
	_update_bounds_visual()
	rd_engine.invalidate_render_cache()
	_cam_ctrl.focus_bounds(clean_min, clean_max, true)
	_set_status(("已一键清理 %s 个离群点（支持 Ctrl+Z 一步撤回）" if _is_zh() else "Cleaned %s outlier splats (1-step Ctrl+Z undo)") % _fmt_commas(del_n))
	_run_post_load_ground_align_check()

func _select_detected_outliers_manual() -> void:
	if not session.has_asset():
		_clear_outlier_detection_ui()
		return
	var ids: PackedInt32Array = _last_outlier_detection.get("indices", PackedInt32Array())
	_clear_outlier_detection_ui()
	if ids.size() > 0:
		session.apply_selection_indices(ids, 0, "选中离群点" if _is_zh() else "Select Outliers")
		_refresh_counts_and_history()
		rd_engine.invalidate_render_cache()
		_set_status(("已将 %s 个离群点转为选区，可手动检视或按 Delete 软删除" if _is_zh() else "Selected %s outliers for manual inspection (press Delete to remove)") % _fmt_commas(ids.size()))
	_run_post_load_ground_align_check()

func _dismiss_outlier_prompt() -> void:
	var clean_min: Vector3 = _last_outlier_detection.get("clean_min", session.get_bounds()["min"])
	var clean_max: Vector3 = _last_outlier_detection.get("clean_max", session.get_bounds()["max"])
	_clear_outlier_detection_ui()
	if session.has_asset():
		_cam_ctrl.focus_bounds(clean_min, clean_max, true)
	_set_status("已保留离群点，继续执行地面姿态检测" if _is_zh() else "Kept outliers; checking ground alignment")
	_run_post_load_ground_align_check()

func _run_post_load_ground_align_check() -> void:
	if not _pending_post_outlier_align:
		return
	_pending_post_outlier_align = false
	if session == null or not session.has_asset() or is_safe_mode or session.get_point_count() < 10000:
		post_load_ground_align_finished.emit({"ok": false, "should_prompt": false})
		return
	var tilt := SplatAlgorithms.detect_tilted_scene(session, 0)
	_last_tilt_detection = tilt
	if bool(tilt.get("should_prompt", false)):
		if tilt.has("transform"):
			_tilt_candidate_xf = tilt["transform"]
		_update_tilt_banner_text()
		_tilt_banner.visible = not (_context_bar != null and _context_bar.visible)
	post_load_ground_align_finished.emit(tilt)

func _update_tilt_banner_text() -> void:
	if _tilt_title_lbl == null or _tilt_desc_lbl == null:
		return
	var tilt_val := float(_last_tilt_detection.get("tilt_deg", 0.0))
	var is_upside_down := (tilt_val >= 150.0)
	if is_upside_down:
		_tilt_title_lbl.text = "检测到上下倒置实拍场景" if _is_zh() else "Upside-Down Scene Detected"
		var deg_s := "%.1f" % tilt_val
		_tilt_desc_lbl.text = (
			"检测到该实拍场景当前上下倒置（倾角约 %s°），是否一键自动翻转并摆正地面至 +Y 朝上？矫正后支持 Ctrl+Z 一步撤回。" % deg_s
			if _is_zh()
			else "Scene appears upside-down (~%s°). Auto-flip and level ground to +Y up? (1-step Ctrl+Z undo)" % deg_s
		)
	else:
		_tilt_title_lbl.text = _t("editor.banners.autoAlignTitle", "检测到倾斜实拍场景")
		if _last_tilt_detection.has("tilt_deg"):
			var deg_s := "%.1f" % tilt_val
			_tilt_desc_lbl.text = _t("editor.banners.autoAlignDescDeg", "检测到该实拍场景地面倾斜约 %s°，是否一键自动摆正地面？矫正后如不满意可随时按 Ctrl+Z 一键撤回。" % deg_s).replace("{deg}", deg_s)
		else:
			_tilt_desc_lbl.text = _t("editor.banners.autoAlignDescDefault", "地面倾斜明显，是否执行一键自动摆正？矫正后如不满意可随时按 Ctrl+Z 一键撤回。")
	if _tilt_ok_btn != null:
		_tilt_ok_btn.text = _t("editor.banners.autoAlignAccept", "自动矫正")
	if _tilt_no_btn != null:
		_tilt_no_btn.text = _t("editor.banners.autoAlignDismiss", "暂不需要")

func is_transform_animating() -> bool:
	return _xf_anim_active

func cancel_transform_anim(snap_to_end: bool = false) -> void:
	if not _xf_anim_active:
		return
	_xf_anim_active = false
	if snap_to_end and session.has_asset():
		session.set_object_transform(_xf_anim_obj_id, _xf_anim_target_xf, false)
		_gizmo.sync_target(_xf_anim_target_xf, _get_active_world_bounds_center())
		_refresh_all_panels()
		_update_bounds_visual()
		if _xf_anim_fit_after:
			_focus_active_object_bounds(true)
		rd_engine.invalidate_render_cache()

func finish_transform_anim_now() -> void:
	cancel_transform_anim(true)

func _focus_active_object_bounds(animated: bool = true) -> void:
	if not session.has_asset():
		return
	var b := session.get_bounds()
	var xf := session.get_object_transform(active_obj_id)
	var bmin: Vector3 = b["min"]
	var bmax: Vector3 = b["max"]
	var wmin := Vector3(INF, INF, INF)
	var wmax := Vector3(-INF, -INF, -INF)
	for ix in 2:
		for iy in 2:
			for iz in 2:
				var c := xf * Vector3(bmin.x if ix == 0 else bmax.x, bmin.y if iy == 0 else bmax.y, bmin.z if iz == 0 else bmax.z)
				wmin = wmin.min(c)
				wmax = wmax.max(c)
	_cam_ctrl.focus_bounds(wmin, wmax, animated, false)

func _animate_object_transform(obj_id: int, target_xf: Transform3D, label: String, duration_sec: float = 0.34, fit_after: bool = false, coalesce_from_cursor: int = -1) -> void:
	if not session.has_asset():
		return
	# Capture current visual pose before committing history so flip / rapid re-align animates seamlessly without jump!
	var visual_start := session.get_object_transform(obj_id)
	if _xf_anim_active:
		_xf_anim_active = false
		# Snap committed state only if not coalescing from an earlier cursor
		if coalesce_from_cursor < 0:
			session.set_object_transform(_xf_anim_obj_id, _xf_anim_target_xf, false)
	if coalesce_from_cursor >= 0:
		session.jump_to_history(coalesce_from_cursor)
	# Record 1 clean atomic history entry (before -> target_xf)
	session.set_object_transform(obj_id, target_xf, true, label)
	if duration_sec <= 0.02:
		_gizmo.sync_target(target_xf, _get_active_world_bounds_center())
		_refresh_all_panels()
		_update_bounds_visual()
		if fit_after:
			_focus_active_object_bounds(false)
		rd_engine.invalidate_render_cache()
		return

	# Start visual Quintic Ease-Out interpolation from visual_start -> target_xf (no extra history steps!)
	session.set_object_transform(obj_id, visual_start, false)
	_xf_anim_active = true
	_xf_anim_obj_id = obj_id
	_xf_anim_elapsed = 0.0
	_xf_anim_duration = maxf(0.12, duration_sec)
	_xf_anim_start_pos = visual_start.origin
	_xf_anim_start_quat = visual_start.basis.orthonormalized().get_rotation_quaternion().normalized()
	_xf_anim_start_scale = visual_start.basis.get_scale()
	_xf_anim_end_pos = target_xf.origin
	_xf_anim_end_quat = target_xf.basis.orthonormalized().get_rotation_quaternion().normalized()
	_xf_anim_end_scale = target_xf.basis.get_scale()
	if _xf_anim_start_quat.dot(_xf_anim_end_quat) < 0.0:
		_xf_anim_end_quat = -_xf_anim_end_quat
	_xf_anim_target_xf = target_xf
	_xf_anim_fit_after = fit_after
	_refresh_all_panels()
	rd_engine.invalidate_render_cache()

func _step_transform_anim(delta: float) -> void:
	if not _xf_anim_active:
		return
	_xf_anim_elapsed += maxf(0.0, delta)
	var raw_t := clampf(_xf_anim_elapsed / maxf(0.001, _xf_anim_duration), 0.0, 1.0)
	if raw_t >= 1.0:
		_xf_anim_active = false
		session.set_object_transform(_xf_anim_obj_id, _xf_anim_target_xf, false)
		_gizmo.sync_target(_xf_anim_target_xf, _get_active_world_bounds_center())
		_scene_history_panel.sync_transform_fields(_xf_anim_target_xf)
		_update_bounds_visual()
		if _xf_anim_fit_after:
			_focus_active_object_bounds(true)
		rd_engine.invalidate_render_cache()
		return
	# Exact V1.9 alignment-controller.js:143-144 Quintic Ease-Out: 1 + (t - 1)^5
	var u := raw_t - 1.0
	var ease := 1.0 + u * u * u * u * u
	var pos := _xf_anim_start_pos.lerp(_xf_anim_end_pos, ease)
	var q := _xf_anim_start_quat.slerp(_xf_anim_end_quat, ease).normalized()
	var sc := _xf_anim_start_scale.lerp(_xf_anim_end_scale, ease)
	var interp := Transform3D(Basis(q).scaled(sc), pos)
	session.set_object_transform(_xf_anim_obj_id, interp, false)
	_scene_history_panel.sync_transform_fields(interp)
	_update_bounds_visual(true)
	rd_engine.invalidate_render_cache()

func _reset_align_state(clear_applied: bool = true) -> void:
	align_pts.clear()
	align_flipped = false
	if clear_applied:
		_align_applied_state = {}
	if _context_bar != null:
		if clear_applied:
			_context_bar.align_completed = false
			_context_bar.align_is_flipped = false
		_context_bar.align_point_count = 0
	if _overlay != null:
		_overlay.guide_points_3d = align_pts
		_overlay.guide_applied = not _align_applied_state.is_empty()
		_overlay.has_guide_hover_point = false
		_overlay.guide_angle_badge = ""
		_overlay.queue_redraw()

func _undo_last_align_point() -> void:
	if align_pts.size() > 0:
		align_pts.remove_at(align_pts.size() - 1)
		if _overlay != null:
			_overlay.guide_points_3d = align_pts
			_overlay.guide_angle_badge = ""
			_overlay.queue_redraw()
		_sync_context_bar_and_rebuild()
		_set_status("已撤销上一个摆正参考点" if _is_zh() else "Undid last alignment reference point")

func _update_align_hover_preview(hit_ok: bool, hit_pos: Vector3) -> void:
	if _overlay == null:
		return
	var is_vert := (active_tool == "vertical_align")
	_overlay.guide_mode = "vertical" if is_vert else "plane"
	_overlay.guide_applied = not _align_applied_state.is_empty()
	_overlay.has_cursor_hint_swatch = false
	if hit_ok:
		_overlay.guide_hover_point_3d = hit_pos
		_overlay.has_guide_hover_point = true
		_overlay.cursor_hint_warn = false
		var badge := ""
		if is_vert:
			var step := 1 if not _align_applied_state.is_empty() else mini(2, align_pts.size() + 1)
			_overlay.cursor_hint_text = _t("editor.align.hoverVertPt1", "点击竖直边下端 (1/2)") if step == 1 else _t("editor.align.hoverVertPt2", "点击竖直边上端 (2/2)")
			if _align_applied_state.is_empty() and align_pts.size() == 1:
				var d := hit_pos - align_pts[0]
				if d.length() > 1e-3:
					var tilt := rad_to_deg(acos(clampf(absf(d.normalized().y), 0.0, 1.0)))
					badge = ("偏离竖直 %.1f°" if _is_zh() else "Tilt %.1f°") % tilt
		else:
			var step := 1 if not _align_applied_state.is_empty() else mini(3, align_pts.size() + 1)
			_overlay.cursor_hint_text = _t("editor.align.hoverGroundPt", "点在要放平的面上 (%d/3)" % step).replace("{step}", str(step))
			if _align_applied_state.is_empty() and align_pts.size() == 2:
				var cross := (align_pts[1] - align_pts[0]).cross(hit_pos - align_pts[0])
				if cross.length_squared() > 1e-8:
					var nrm := cross.normalized()
					var tilt := rad_to_deg(acos(clampf(absf(nrm.y), 0.0, 1.0)))
					badge = ("平面倾角 %.1f°" if _is_zh() else "Plane %.1f°") % tilt
		_overlay.guide_angle_badge = badge
	else:
		_overlay.has_guide_hover_point = false
		_overlay.guide_angle_badge = ""
		_overlay.cursor_hint_warn = true
		_overlay.cursor_hint_text = _t("editor.status.noSceneHit", "未命中有效场景")
	_overlay.queue_redraw()

func _execute_auto_align(animated: bool = true) -> Dictionary:
	if not session.has_asset():
		return {"ok": false}
	cancel_transform_anim(true)
	_tilt_banner.visible = false
	var ar := SplatAlgorithms.compute_auto_align(session, active_obj_id)
	if bool(ar.get("ok", false)):
		var lbl := _t("editor.history.autoAlign", "自动对齐 (+Y 朝上)")
		_animate_object_transform(active_obj_id, ar["transform"], lbl, 0.36 if animated else 0.0, true)
		var detail := _t("editor.status.autoAlignWall", "已对齐墙面至 X/Z 轴") if bool(ar.get("wall_detected", false)) else _t("editor.status.autoAlignCentered", "已居中至原点上方")
		_set_status(_t("editor.status.autoAlignDone", "自动对齐完成：地面已落至 Y=0（+Y 朝上），%s（按 Ctrl+Z 一步撤销）" % detail).replace("{detail}", detail))
	else:
		var err_s := String(ar.get("error", "unknown"))
		_set_status(_t("editor.status.autoAlignFailed", "自动对齐失败：%s" % err_s).replace("{error}", err_s))
	return ar

func _execute_opencv_flip(animated: bool = true) -> void:
	if not session.has_asset():
		return
	cancel_transform_anim(true)
	_tilt_banner.visible = false
	var cur := session.get_object_transform(active_obj_id)
	var xf := SplatAlgorithms.compute_opencv_yup_flip(session, cur)
	var lbl := _t("editor.history.opencvZup", "OpenCV (-Y) 转 +Y 朝上")
	_animate_object_transform(active_obj_id, xf, lbl, 0.34 if animated else 0.0, true)
	_set_status(_t("editor.status.opencvZupDone", "已将模型从 OpenCV (-Y) 翻转至 +Y 朝上（按 Ctrl+Z 可撤销）"))

func _apply_alignment_points() -> void:
	if not session.has_asset():
		return
	cancel_transform_anim(true)
	var cur := session.get_object_transform(active_obj_id)
	var nxt := cur
	var pivot := Vector3.ZERO
	var lbl := ""
	var done_msg := ""

	if active_tool == "vertical_align" and align_pts.size() >= 2:
		var p0 := align_pts[0]
		var p1 := align_pts[1]
		if p0.distance_squared_to(p1) < 1e-8:
			_reset_align_state(true)
			_sync_context_bar_and_rebuild()
			_set_status(_t("editor.align.errCoincident", "两点重合，请在竖直边不同高度重新点选"))
			return
		nxt = SplatAlgorithms.compute_vertical_align(cur, p0, p1, false)
		pivot = p0
		lbl = _t("editor.history.verticalAlign", "垂线摆正 (+Y 朝上)")
		done_msg = _t("editor.status.verticalAlignDone", "已完成垂线摆正（+Y 朝上），可在下方点击「上下翻转 / 撤销 / 重新点选」")
	elif active_tool == "plane_align" and align_pts.size() >= 3:
		var p0 := align_pts[0]
		var p1 := align_pts[1]
		var p2 := align_pts[2]
		if (p1 - p0).cross(p2 - p0).length_squared() < 1e-10:
			_reset_align_state(true)
			_sync_context_bar_and_rebuild()
			_set_status(_t("editor.align.errCollinear", "三点共线，无法确定平面，请重新点选"))
			return
		nxt = SplatAlgorithms.compute_plane_align(session, cur, p0, p1, p2, false)
		var delta := nxt * cur.affine_inverse()
		pivot = delta * ((p0 + p1 + p2) / 3.0)
		lbl = _t("editor.history.groundAlign", "平面摆正 (+Y 朝上)")
		done_msg = _t("editor.status.groundAlignDone", "已完成平面摆正（Y=0 · +Y 朝上），可在下方点击「上下翻转 / 撤销 / 重新点选」")
	else:
		return

	var pre_cursor := session.get_history_cursor()
	var flipped_xf := SplatAlgorithms.compute_flip_180_around_pivot(nxt, pivot)
	# Clear live guides immediately on commit (1:1 V1.9 viewport.js:6234-6236, 6275-6277)
	align_pts.clear()
	align_flipped = false
	if _overlay != null:
		_overlay.guide_points_3d = align_pts
		_overlay.has_guide_hover_point = false
		_overlay.guide_applied = true
		_overlay.guide_angle_badge = ""
		_overlay.cursor_hint_text = ""
		_overlay.cursor_hint_warn = false
		_overlay.queue_redraw()
	_animate_object_transform(active_obj_id, nxt, lbl, 0.34, false)
	_align_applied_state = {
		"tool": active_tool,
		"pivot": pivot,
		"obj_id": active_obj_id,
		"pre_cursor": pre_cursor,
		"applied_cursor": session.get_history_cursor(),
		"base_xf": nxt,
		"flipped_xf": flipped_xf,
		"flipped": false,
	}
	_context_bar.align_completed = true
	_context_bar.align_is_flipped = false
	_sync_context_bar_and_rebuild()
	_set_status(done_msg)

func _flip_last_aligned_180() -> void:
	if not session.has_asset():
		return
	var st := _align_applied_state
	if not st.is_empty():
		var obj_id := int(st.get("obj_id", active_obj_id))
		var next_flipped := not bool(st.get("flipped", false))
		var target_xf: Transform3D = st["flipped_xf"] if next_flipped else st["base_xf"]
		var is_vert := String(st.get("tool", "")) == "vertical_align"
		var lbl := ""
		if next_flipped:
			lbl = _t("editor.history.verticalFlip", "垂线摆正 · 上下翻转 (180°)") if is_vert else _t("editor.history.groundFlip", "平面摆正 · 上下翻转 (180°)")
		else:
			lbl = _t("editor.history.verticalAlign", "垂线摆正 (+Y 朝上)") if is_vert else _t("editor.history.groundAlign", "平面摆正 (+Y 朝上)")
		# Single-step undo coalescing: if no other edit happened since alignment, coalesce flip into the alignment step!
		var can_coalesce := (session.get_history_cursor() == int(st.get("applied_cursor", -999)))
		var pre_cur := int(st.get("pre_cursor", -1)) if can_coalesce else -1
		_animate_object_transform(obj_id, target_xf, lbl, 0.34, false, pre_cur)
		st["flipped"] = next_flipped
		st["applied_cursor"] = session.get_history_cursor()
		align_flipped = next_flipped
		_context_bar.align_is_flipped = next_flipped
		_sync_context_bar_and_rebuild()
		_set_status(("已上下翻转 180°（按 Ctrl+Z 可一步撤回至摆正前）" if next_flipped else "已恢复原始摆正朝向") if _is_zh() else ("Flipped 180° (Ctrl+Z reverts to pre-align)" if next_flipped else "Restored initial aligned orientation"))
	else:
		# Fallback: rigid 180-deg flip around current bounds center (V1.9 alignment-controller.js:203)
		cancel_transform_anim(true)
		var cur := session.get_object_transform(active_obj_id)
		var pivot := _get_active_world_bounds_center()
		var target_xf := SplatAlgorithms.compute_flip_180_around_pivot(cur, pivot)
		_animate_object_transform(active_obj_id, target_xf, _t("editor.history.flip180", "上下翻转 (180°)"), 0.34, false)
		_set_status("已上下翻转 180°" if _is_zh() else "Flipped 180°")

# =============================================================================
# Module 6: Smart Measurement, 2.5D Pile Volume, Smart Edge Snap & Scale Calib
# 1:1 V1.9 measure-manager.js + geometry-engine.js + Vulkan GPU Heap Views
# =============================================================================

func _fmt_measure_len(raw_len: float) -> String:
	var u := _measure_card.current_unit if _measure_card != null else "m"
	return MeasureCardPanel.format_length_static(raw_len, measure_scale_factor, u)

func _fmt_measure_area(raw_area: float) -> String:
	var u := _measure_card.current_unit if _measure_card != null else "m"
	return MeasureCardPanel.format_area_static(raw_area, measure_scale_factor, u)

func _fmt_measure_vol(raw_vol: float) -> String:
	var u := _measure_card.current_unit if _measure_card != null else "m"
	return MeasureCardPanel.format_volume_static(raw_vol, measure_scale_factor, u)

func _recompute_measurement() -> void:
	if _overlay != null:
		_overlay.measure_labels.clear()
		_overlay.guide_closed = measure_closed
		_overlay.scale_calib_points_3d = scale_calib_pts
		if active_tool in ["measure", "scale_cal"]:
			_overlay.guide_points_3d = measure_pts
			_overlay.guide_mode = active_tool

	if _measure_card != null:
		_measure_card.scale_factor = measure_scale_factor
		_measure_card.scale_calibrated_flag = measure_scale_calibrated
		_measure_card.base_mode = measure_base_mode
		_measure_card.picking_base_pts = measure_picking_base_pts
		_measure_card.base_offset = measure_base_offset
		_measure_card.noise_filter = measure_noise_filter
		_measure_card.has_manual_peak = measure_has_manual_peak
		_measure_card.snapped = measure_snapped
		_measure_card.viz_mode = measure_viz_mode
		_measure_card.pinned_items = _pinned_measures

	_refresh_pinned_overlay_badges()

	if active_tool == "scale_cal":
		if _measure_vis != null:
			_measure_vis.rebuild_calib(scale_calib_pts)
		if scale_calib_pts.size() >= 2:
			var raw_d := scale_calib_pts[0].distance_to(scale_calib_pts[1])
			if _overlay != null:
				_overlay.measure_labels.append({
					"pos3d": (scale_calib_pts[0] + scale_calib_pts[1]) * 0.5,
					"text": ("虚拟 %.3f u" % raw_d) if _is_zh() else ("Virtual %.3f u" % raw_d),
					"border": Color(0.22, 0.74, 0.97, 0.72),
					"fg": Color("#bae6fd"),
				})
			if _measure_card != null:
				_measure_card.show_calibration_mode(raw_d)
		else:
			if _measure_card != null:
				_measure_card.visible = false
		_sync_measure_gpu_viz()
		_sync_context_bar_and_rebuild()
		if _overlay != null:
			_overlay.invalidate_semantic_mask_if_camera_moved()
			_overlay.queue_redraw()
		return

	var n := measure_pts.size()
	measure_metrics = {}
	if n == 2 and not measure_closed:
		var a := measure_pts[0]
		var b := measure_pts[1]
		var raw_dist := a.distance_to(b)
		var raw_hz := Vector2(a.x, a.z).distance_to(Vector2(b.x, b.z))
		var raw_dy := b.y - a.y
		var slope := rad_to_deg(atan2(absf(raw_dy), maxf(1e-6, raw_hz)))
		measure_metrics = {
			"ok": true,
			"mode": "two_point",
			"point_count": n,
			"raw_straight": raw_dist,
			"distance": raw_dist * measure_scale_factor,
			"horizontal": raw_hz * measure_scale_factor,
			"delta_y": raw_dy * measure_scale_factor,
			"slope_deg": slope,
		}
		if _overlay != null:
			_overlay.measure_labels.append({"pos3d": (a + b) * 0.5, "text": _fmt_measure_len(raw_dist)})
		if _measure_card != null and active_tool == "measure":
			_measure_card.show_measurement_result(measure_metrics)
	elif n >= 3 and not measure_closed:
		var raw_total := 0.0
		var segs_scaled := PackedFloat32Array()
		for i in range(n - 1):
			var raw_seg := measure_pts[i].distance_to(measure_pts[i + 1])
			raw_total += raw_seg
			segs_scaled.append(raw_seg * measure_scale_factor)
			if _overlay != null:
				_overlay.measure_labels.append({"pos3d": (measure_pts[i] + measure_pts[i + 1]) * 0.5, "text": _fmt_measure_len(raw_seg)})
		measure_metrics = {
			"ok": true,
			"mode": "polyline",
			"point_count": n,
			"raw_total": raw_total,
			"length": raw_total * measure_scale_factor,
			"segments": segs_scaled,
		}
		if _measure_card != null and active_tool == "measure":
			_measure_card.show_measurement_result(measure_metrics)
	elif n >= 3 and measure_closed:
		var pile := SplatAlgorithms.compute_pile_volume_25d(
			session,
			measure_pts,
			measure_base_mode,
			measure_custom_base_pts,
			measure_base_offset,
			measure_noise_filter,
			measure_scale_factor,
			measure_has_manual_peak,
			measure_manual_peak_world
		)
		pile["mode"] = "pile"
		pile["point_count"] = n
		measure_metrics = pile
		var sub_m := _measure_card.sub_mode if _measure_card != null else "area"
		if sub_m == "volume" and bool(pile.get("ok", false)) and pile.has("peak_world_pos") and _overlay != null:
			var mh_raw := float(pile.get("max_height_raw", 0.0))
			_overlay.measure_labels.append({
				"pos3d": pile["peak_world_pos"],
				"y_off": -18.0,
				"text": ("▲ 最大高 %s" % _fmt_measure_len(mh_raw)) if _is_zh() else ("▲ Max H %s" % _fmt_measure_len(mh_raw)),
				"bg": Color(0.149, 0.094, 0.031, 0.92),
				"border": Color(0.980, 0.800, 0.082, 0.78),
				"fg": Color("#fef08a"),
			})
		if _measure_card != null and active_tool == "measure":
			_measure_card.show_measurement_result(pile)
	else:
		if _measure_card != null:
			_measure_card.visible = (active_tool == "measure" and not _pinned_measures.is_empty())
			if _measure_card.visible:
				_measure_card.show_measurement_result({"mode": "empty", "point_count": 0})

	_sync_measure_gpu_viz()
	_rebuild_measure_visuals()
	_sync_context_bar_and_rebuild()
	if _overlay != null:
		_overlay.queue_redraw()

func _rebuild_measure_visuals() -> void:
	if _measure_vis == null:
		return
	var sub_m := _measure_card.sub_mode if _measure_card != null else "area"
	_measure_vis.rebuild_calib(scale_calib_pts if active_tool == "scale_cal" else PackedVector3Array())
	_measure_vis.rebuild_active(
		measure_pts,
		measure_closed,
		sub_m,
		measure_viz_mode,
		measure_metrics,
		measure_picking_base_pts,
		measure_custom_base_pts,
		_camera
	)
	_measure_vis.rebuild_pinned(_pinned_measures)

func _sync_measure_gpu_viz() -> void:
	if rd_engine == null:
		return
	var sub_m := _measure_card.sub_mode if _measure_card != null else "area"
	if active_tool == "measure" and measure_closed and sub_m == "volume" and measure_viz_mode > 0 and bool(measure_metrics.get("ok", false)):
		var origin: Vector3 = measure_metrics.get("base_origin", Vector3.ZERO)
		var normal: Vector3 = measure_metrics.get("base_normal", Vector3.UP)
		var axis_u: Vector3 = measure_metrics.get("base_u", Vector3.RIGHT)
		var axis_v: Vector3 = measure_metrics.get("base_v", Vector3.BACK)
		var poly_uv: PackedVector2Array = measure_metrics.get("poly_uv", PackedVector2Array())
		var bounds_uv: Vector4 = measure_metrics.get("poly_bounds_uv", Vector4.ZERO)
		var max_h_raw: float = maxf(0.05, float(measure_metrics.get("max_height_raw", 1.0)))
		rd_engine.set_measure_viz(measure_viz_mode, origin, normal, axis_u, axis_v, poly_uv, bounds_uv, max_h_raw, _measure_xray_alpha, 0.06)
	else:
		rd_engine.clear_measure_viz()
	rd_engine.invalidate_render_cache()

func _close_measure_polygon() -> void:
	if measure_closed or measure_pts.size() < 3:
		return
	measure_closed = true
	measure_snapped = false
	measure_base_mode = 0
	measure_base_offset = 0.0
	measure_has_manual_peak = false
	measure_viz_mode = 0
	measure_picking_base_pts = false
	_measure_hover_snap_start = false
	if _measure_card != null:
		_measure_card.sub_mode = "area"
		_measure_card.viz_mode = 0
	if _overlay != null:
		_overlay.measure_rubber_band_active = false
		_overlay.measure_hover_snap_start = false
	_sync_measure_state_non_undo()
	_recompute_measurement()
	_set_status("已闭合多边形：可在悬浮面板切换「面积模式 / 堆体模式」或点击「一键智能贴边」" if _is_zh() else "Polygon closed: switch Area/Pile mode or Smart Snap")

func _clear_measurement() -> void:
	measure_pts.clear()
	measure_closed = false
	measure_snapped = false
	measure_base_mode = 0
	measure_base_offset = 0.0
	measure_custom_base_pts.clear()
	measure_picking_base_pts = false
	measure_has_manual_peak = false
	measure_manual_peak_world = Vector3.ZERO
	measure_viz_mode = 0
	measure_metrics = {}
	_measure_drag.clear()
	_measure_hover_has_hit = false
	_measure_hover_snap_start = false
	if _measure_card != null:
		_measure_card.sub_mode = "area"
		_measure_card.viz_mode = 0
		_measure_card.snapped = false
		_measure_card.has_manual_peak = false
		_measure_card.picking_base_pts = false
	if _overlay != null:
		_overlay.guide_points_3d = measure_pts
		_overlay.measure_labels.clear()
		_overlay.guide_closed = false
		_overlay.measure_rubber_band_active = false
		_overlay.measure_hover_snap_start = false
	if rd_engine != null:
		rd_engine.clear_measure_viz()
	_sync_measure_state_non_undo()
	_recompute_measurement()

func _repick_scale_calib() -> void:
	scale_calib_pts.clear()
	if _measure_card != null:
		_measure_card.visible = false
	if _overlay != null:
		_overlay.measure_rubber_band_active = false
	_recompute_measurement()

func apply_scale_calibration(real_meters: float, unit: String = "m", push_history: bool = true) -> bool:
	if scale_calib_pts.size() < 2:
		return false
	var raw_d := scale_calib_pts[0].distance_to(scale_calib_pts[1])
	if raw_d < 1e-6:
		_set_status("两点间距过小，无法校准比例尺" if _is_zh() else "Points too close to calibrate")
		return false
	if real_meters <= 1e-6:
		_set_status("请输入大于 0 的真实长度" if _is_zh() else "Invalid real-world length")
		return false
	measure_scale_factor = real_meters / raw_d
	measure_scale_calibrated = true
	if _measure_card != null:
		_measure_card.current_unit = unit
		_measure_card.scale_factor = measure_scale_factor
		_measure_card.scale_calibrated_flag = true
		_measure_card.visible = false
	var u_mul := 1.0 if unit == "m" else (100.0 if unit == "cm" else 1000.0)
	var lbl := ("比例尺校准 (%.2f %s)" % [real_meters * u_mul, unit]) if _is_zh() else ("Scale Calibration (%.2f %s)" % [real_meters * u_mul, unit])
	_sync_measure_scale_to_session(push_history, lbl)
	scale_calib_pts.clear()
	_recompute_measurement()
	_refresh_counts_and_history()
	_set_status(("比例尺已非破坏性校准（1 虚拟单位 = %.4f m，所有测量已自动换算）" % measure_scale_factor) if _is_zh() else ("Scale calibrated: 1u = %.4f m" % measure_scale_factor))
	return true

func reset_scale_calibration(push_history: bool = true) -> void:
	if not measure_scale_calibrated and absf(measure_scale_factor - 1.0) < 1e-6:
		_set_status("当前已是默认 1:1 比例尺" if _is_zh() else "Already at default 1:1 scale")
		return
	measure_scale_factor = 1.0
	measure_scale_calibrated = false
	if _measure_card != null:
		_measure_card.scale_factor = 1.0
		_measure_card.scale_calibrated_flag = false
	_sync_measure_scale_to_session(push_history, "重置比例尺 (1:1)" if _is_zh() else "Reset Scale (1:1)")
	_recompute_measurement()
	_refresh_counts_and_history()
	_set_status("已重置全局测量比例尺为默认 1:1" if _is_zh() else "Reset global measurement scale to 1:1")

func run_smart_snap(target_vertex_count: int = 36) -> bool:
	if not session.has_asset() or not measure_closed or measure_pts.size() < 3:
		return false
	_sync_measure_state_non_undo()
	var snapped_pts := SplatAlgorithms.smart_snap_polygon_to_edges(session, measure_pts, target_vertex_count)
	if snapped_pts.size() < 3:
		return false
	measure_pts = snapped_pts
	measure_snapped = true
	measure_has_manual_peak = false
	_recompute_measurement()
	_commit_measure_undo_state("智能贴边拟合" if _is_zh() else "Smart Edge Snap")
	_set_status(("智能贴边完成（已重采样拟合 %d 个边缘点，按 Ctrl+Z 可一键撤回）" % measure_pts.size()) if _is_zh() else ("Smart snap applied (%d vertices, Ctrl+Z to undo)" % measure_pts.size()))
	return true

func _set_measure_base_mode(mode: int) -> void:
	if not measure_closed:
		return
	if mode == 3:
		measure_picking_base_pts = true
		measure_custom_base_pts.clear()
		if _measure_card != null:
			_measure_card.picking_base_pts = true
			_measure_card.show_measurement_result(measure_metrics)
		_rebuild_measure_visuals()
		_sync_context_bar_and_rebuild()
		_set_status("3 点重定底面：请在场景底面实体上依次点击 3 个参考点（按 Esc 取消）" if _is_zh() else "3-Point Base: click 3 reference points on ground (Esc cancels)")
		return
	_sync_measure_state_non_undo()
	measure_picking_base_pts = false
	measure_base_mode = clampi(mode, 0, 2)
	measure_base_offset = 0.0
	_recompute_measurement()
	var labels := ["拟合基准底面", "底面贴合最低点", "水平基准底面"] if _is_zh() else ["Fit Base Plane", "Lowest Point Base", "Horizontal Base"]
	var lbl: String = labels[measure_base_mode]
	_commit_measure_undo_state(lbl)
	_set_status(("基准底面已切换为「%s」" % lbl) if _is_zh() else ("Base plane: %s" % lbl))

func set_measure_base_offset_direct(offset: float, push_history: bool = true) -> void:
	if not measure_closed:
		return
	var lbl := "调整基准底面高度" if _is_zh() else "Adjust Base Plane Height"
	if not push_history:
		_ensure_drag_meta_snap("measure")
		measure_base_offset = offset
		_sync_measure_state_non_undo()
		_recompute_measurement()
		return
	if _drag_meta_snaps.has("measure"):
		measure_base_offset = offset
		_sync_measure_state_non_undo()
		_recompute_measurement()
		_commit_drag_meta_snap("measure", lbl, "measure")
		_refresh_counts_and_history()
	else:
		_sync_measure_state_non_undo()
		measure_base_offset = offset
		_recompute_measurement()
		_commit_measure_undo_state(lbl)

func set_measure_three_point_base_direct(p0: Vector3, p1: Vector3, p2: Vector3) -> bool:
	if not measure_closed:
		return false
	_sync_measure_state_non_undo()
	measure_custom_base_pts = PackedVector3Array([p0, p1, p2])
	measure_picking_base_pts = false
	measure_base_mode = 3
	measure_base_offset = 0.0
	_recompute_measurement()
	_commit_measure_undo_state("3点重定基准底面" if _is_zh() else "3-Point Base Plane")
	return true

func _set_measure_noise_filter(enabled: bool) -> void:
	if measure_noise_filter == enabled:
		return
	_sync_measure_state_non_undo()
	measure_noise_filter = enabled
	measure_has_manual_peak = false
	_recompute_measurement()
	var lbl := ("开启过滤浮空噪点" if enabled else "关闭过滤浮空噪点") if _is_zh() else ("Noise Filter On" if enabled else "Noise Filter Off")
	_commit_measure_undo_state(lbl)

func set_measure_manual_peak_direct(pos: Vector3) -> bool:
	if not measure_closed:
		return false
	_sync_measure_state_non_undo()
	measure_has_manual_peak = true
	measure_manual_peak_world = pos
	_recompute_measurement()
	_commit_measure_undo_state("手动修正最高点" if _is_zh() else "Manual Peak Override")
	return true

func reset_measure_manual_peak() -> void:
	if not measure_has_manual_peak:
		return
	_sync_measure_state_non_undo()
	measure_has_manual_peak = false
	_recompute_measurement()
	_commit_measure_undo_state("恢复自动最高点" if _is_zh() else "Reset Auto Peak")

func set_measure_viz_mode(mode: int) -> void:
	var sub_m := _measure_card.sub_mode if _measure_card != null else "area"
	var m := clampi(mode, 0, 3) if (measure_closed and sub_m == "volume") else 0
	if measure_viz_mode == m:
		return
	measure_viz_mode = m
	if _measure_card != null:
		_measure_card.viz_mode = m
		if _measure_card.visible and active_tool == "measure":
			_measure_card.show_measurement_result(measure_metrics)
	_sync_measure_gpu_viz()
	_rebuild_measure_visuals()

func _cancel_measure_base_pick() -> void:
	if not measure_picking_base_pts:
		return
	measure_picking_base_pts = false
	measure_custom_base_pts.clear()
	_recompute_measurement()
	_set_status("已取消 3 点重定底面" if _is_zh() else "Canceled 3-point base picking")

func _undo_last_measure_point() -> bool:
	if active_tool == "scale_cal" and scale_calib_pts.size() > 0:
		scale_calib_pts.remove_at(scale_calib_pts.size() - 1)
		_recompute_measurement()
		_set_status(("已撤销比例尺起点，请重新点击第 1 点" if scale_calib_pts.is_empty() else "已撤销第 2 点，请重新点击第 2 点") if _is_zh() else "Undid scale calibration point")
		return true
	if active_tool == "measure":
		if measure_picking_base_pts and measure_custom_base_pts.size() > 0:
			measure_custom_base_pts.remove_at(measure_custom_base_pts.size() - 1)
			_rebuild_measure_visuals()
			_sync_context_bar_and_rebuild()
			_set_status(("已撤销底面参考点（当前 %d/3）" % measure_custom_base_pts.size()) if _is_zh() else ("Undid base point (%d/3)" % measure_custom_base_pts.size()))
			return true
		if not measure_closed and measure_pts.size() > 0:
			measure_pts.remove_at(measure_pts.size() - 1)
			_sync_measure_state_non_undo()
			_recompute_measurement()
			_set_status(("已撤销所有测点" if measure_pts.is_empty() else ("已撤销上一个测点（剩余 %d 点）" % measure_pts.size())) if _is_zh() else ("Undid measurement point (%d left)" % measure_pts.size()))
			return true
	return false

func pin_current_measurement() -> Dictionary:
	if measure_pts.size() < 2:
		return {}
	var pid := _next_pin_id
	_next_pin_id += 1
	var sub_m := _measure_card.sub_mode if _measure_card != null else "area"
	var kind := ("volume" if sub_m == "volume" else "area") if measure_closed else ("distance" if measure_pts.size() == 2 else "polyline")
	var kind_names := {
		"distance": "测距" if _is_zh() else "Dist",
		"polyline": "折线" if _is_zh() else "Poly",
		"area": "面积" if _is_zh() else "Area",
		"volume": "堆体" if _is_zh() else "Pile",
	}
	var centroid := Vector3.ZERO
	for p in measure_pts:
		centroid += p
	centroid /= float(measure_pts.size())
	var raw_primary := 0.0
	var raw_max_h := 0.0
	var s := maxf(1e-6, measure_scale_factor)
	if kind == "distance":
		raw_primary = float(measure_metrics.get("raw_straight", measure_pts[0].distance_to(measure_pts[1])))
	elif kind == "polyline":
		raw_primary = float(measure_metrics.get("raw_total", 0.0))
	elif kind == "area":
		raw_primary = float(measure_metrics.get("base_area", 0.0)) / (s * s)
	else:
		raw_primary = float(measure_metrics.get("volume", 0.0)) / (s * s * s)
		raw_max_h = float(measure_metrics.get("max_height_raw", 0.0))

	var item := {
		"id": pid,
		"name": "%s #%d" % [String(kind_names[kind]), pid],
		"kind": kind,
		"points": PackedVector3Array(measure_pts),
		"closed": measure_closed,
		"centroid": centroid,
		"raw_primary": raw_primary,
		"raw_max_h": raw_max_h,
	}
	if kind == "volume" and measure_metrics.has("peak_world_pos") and measure_metrics.has("peak_base_pos"):
		item["peak_world_pos"] = measure_metrics["peak_world_pos"]
		item["peak_base_pos"] = measure_metrics["peak_base_pos"]
	_pinned_measures.append(item)
	_clear_measurement()
	_set_status(("已钉住「%s」，可继续开展下一次测量" % String(item["name"])) if _is_zh() else ("Pinned %s" % String(item["name"])))
	return item

func _remove_pinned_measure(pin_id: int) -> void:
	for i in _pinned_measures.size():
		if int(_pinned_measures[i].get("id", -1)) == pin_id:
			_pinned_measures.remove_at(i)
			break
	_recompute_measurement()

func _clear_all_pinned_measures() -> void:
	_pinned_measures.clear()
	_recompute_measurement()

func _refresh_pinned_overlay_badges() -> void:
	if _overlay == null:
		return
	_overlay.pinned_measures.clear()
	for it in _pinned_measures:
		var kind := String(it.get("kind", "distance"))
		var lp: Vector3 = it.get("peak_world_pos", it.get("centroid", Vector3.ZERO)) if kind == "volume" else it.get("centroid", Vector3.ZERO)
		var lbl := ""
		if kind == "distance":
			lbl = "📌 %s" % _fmt_measure_len(float(it.get("raw_primary", 0.0)))
		elif kind == "polyline":
			lbl = ("📌 总长 %s" if _is_zh() else "📌 Total %s") % _fmt_measure_len(float(it.get("raw_primary", 0.0)))
		elif kind == "area":
			lbl = ("📌 面积 %s" if _is_zh() else "📌 Area %s") % _fmt_measure_area(float(it.get("raw_primary", 0.0)))
		else:
			lbl = ("📌 体积 %s · 高 %s" if _is_zh() else "📌 Vol %s · H %s") % [_fmt_measure_vol(float(it.get("raw_primary", 0.0))), _fmt_measure_len(float(it.get("raw_max_h", 0.0)))]
		_overlay.pinned_measures.append({
			"points": it.get("points", PackedVector3Array()),
			"closed": bool(it.get("closed", false)),
			"label_pos": lp,
			"text": lbl,
		})

# 1:1 V1.9 geometry-engine.js applySoftVertexDrag (Gaussian rubber-band deformation for dense snapped polygons >10 verts)
func _apply_soft_vertex_drag(orig_pts: PackedVector3Array, drag_idx: int, delta_world: Vector3, closed: bool) -> PackedVector3Array:
	var n := orig_pts.size()
	var out := PackedVector3Array(orig_pts)
	if drag_idx < 0 or drag_idx >= n:
		return out
	if n <= 10 or not closed:
		out[drag_idx] = orig_pts[drag_idx] + delta_world
		return out
	var radius_idx := maxi(2, int(round(float(n) * 0.16)))
	var sigma := float(radius_idx) * 0.52
	for i in n:
		var d_idx := absi(i - drag_idx)
		d_idx = mini(d_idx, n - d_idx)
		if d_idx > radius_idx:
			continue
		var w := exp(-float(d_idx * d_idx) / (2.0 * sigma * sigma))
		out[i] = orig_pts[i] + delta_world * w
	return out

func drag_measure_vertex_direct(idx: int, delta_world: Vector3) -> bool:
	if idx < 0 or idx >= measure_pts.size():
		return false
	_sync_measure_state_non_undo()
	measure_pts = _apply_soft_vertex_drag(measure_pts, idx, delta_world, measure_closed)
	_recompute_measurement()
	_commit_measure_undo_state("拖拽测量边界点" if _is_zh() else "Drag Measurement Vertex")
	return true

func _ray_plane_hit(screen_pos: Vector2, plane_point: Vector3, plane_normal: Vector3) -> Variant:
	if _camera == null:
		return null
	var ro := _camera.project_ray_origin(screen_pos)
	var rd := _camera.project_ray_normal(screen_pos)
	var denom := rd.dot(plane_normal)
	if absf(denom) < 1e-6:
		return null
	var t := (plane_point - ro).dot(plane_normal) / denom
	if t < 0.0:
		return null
	return ro + rd * t

func _handle_measure_3d_handle_input(event: InputEvent) -> bool:
	if active_tool != "measure" or measure_picking_base_pts or _measure_vis == null or _camera == null:
		return false

	if not _measure_drag.is_empty():
		if event is InputEventMouseMotion:
			var mm := event as InputEventMouseMotion
			var hit = _ray_plane_hit(mm.position, _measure_drag["plane_pt"], _measure_drag["plane_nrm"])
			if hit is Vector3:
				var delta: Vector3 = hit - Vector3(_measure_drag["start_hit"])
				var kind := String(_measure_drag["kind"])
				if kind == "vertex":
					measure_pts = _apply_soft_vertex_drag(_measure_drag["start_pts"], int(_measure_drag["index"]), delta, measure_closed)
					_recompute_measurement()
					var soft_note := ("（软选弹性变形）" if _is_zh() else " (soft deform)") if (measure_pts.size() > 10 and measure_closed) else ""
					_overlay.cursor_hint_warn = false
					_overlay.cursor_hint_text = (("拖拽调整边界点%s" if _is_zh() else "Drag vertex%s") % soft_note)
					_overlay.queue_redraw()
				elif kind == "basePlane":
					var d_h: float = delta.dot(Vector3(_measure_drag["normal"]))
					measure_base_offset = float(_measure_drag["start_offset"]) + d_h
					_recompute_measurement()
					var sign_s := "+" if measure_base_offset >= 0.0 else ""
					_overlay.cursor_hint_warn = false
					_overlay.cursor_hint_text = (("基准底面偏移 %s%s" if _is_zh() else "Base offset %s%s") % [sign_s, _fmt_measure_len(measure_base_offset)])
					_overlay.queue_redraw()
				elif kind == "peak":
					measure_has_manual_peak = true
					measure_manual_peak_world = Vector3(_measure_drag["start_peak"]) + delta
					_recompute_measurement()
					_overlay.cursor_hint_warn = false
					_overlay.cursor_hint_text = (("最高点高度 %s" if _is_zh() else "Peak height %s") % _fmt_measure_len(float(measure_metrics.get("max_height_raw", 0.0))))
					_overlay.queue_redraw()
			return true
		elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
			var drag := _measure_drag
			_measure_drag = {}
			if _overlay != null:
				_overlay.cursor_hint_text = ""
				_overlay.queue_redraw()
			var kind := String(drag["kind"])
			if kind == "vertex":
				var idx: int = int(drag["index"])
				var sp_arr: PackedVector3Array = drag["start_pts"]
				if idx >= 0 and idx < sp_arr.size() and idx < measure_pts.size() and sp_arr[idx].distance_to(measure_pts[idx]) > 1e-4:
					_commit_measure_undo_state("拖拽测量边界点" if _is_zh() else "Drag Measurement Vertex")
			elif kind == "basePlane":
				if absf(measure_base_offset - float(drag["start_offset"])) > 1e-4:
					_commit_measure_undo_state("调整基准底面高度" if _is_zh() else "Adjust Base Plane Height")
			elif kind == "peak":
				if measure_has_manual_peak and measure_manual_peak_world.distance_to(Vector3(drag["start_peak"])) > 1e-4:
					_commit_measure_undo_state("手动修正最高点" if _is_zh() else "Manual Peak Override")
			return true
		return false

	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		var mb := event as InputEventMouseButton
		# Allow double-click on start vertex to close polygon cleanly instead of starting a drag
		if not measure_closed and measure_pts.size() >= 3 and not _camera.is_position_behind(measure_pts[0]):
			var now := Time.get_ticks_msec()
			if (mb.double_click or (now - _last_measure_click_ms) < 350) and mb.position.distance_to(_camera.unproject_position(measure_pts[0])) <= 14.0:
				return false
		var h_idx := _measure_vis.hit_test_handle(mb.position, _camera)
		if h_idx < 0:
			return false
		var info := _measure_vis.get_handle_info(h_idx)
		if info.is_empty():
			return false
		var kind := String(info["kind"])
		var view_dir := -_camera.global_transform.basis.z.normalized()
		_sync_measure_state_non_undo()

		if kind == "vertex":
			var idx: int = int(info["index"])
			var anchor: Vector3 = measure_pts[idx]
			var nrm := -view_dir
			if measure_closed and bool(measure_metrics.get("ok", false)) and not mb.shift_pressed:
				var bp_n: Vector3 = measure_metrics.get("base_normal", Vector3.UP)
				if absf(bp_n.dot(view_dir)) >= 0.25:
					nrm = bp_n
			var sh = _ray_plane_hit(mb.position, anchor, nrm)
			_measure_drag = {
				"kind": "vertex",
				"index": idx,
				"plane_pt": anchor,
				"plane_nrm": nrm,
				"start_hit": sh if sh is Vector3 else anchor,
				"start_pts": PackedVector3Array(measure_pts),
			}
			if _surface_cursor != null:
				_surface_cursor.hide_cursor()
			_last_measure_click_ms = Time.get_ticks_msec()
			return true

		if kind == "basePlane" and bool(measure_metrics.get("ok", false)):
			var bp_n: Vector3 = measure_metrics.get("base_normal", Vector3.UP)
			var anchor: Vector3 = info["world_pos"]
			var side := bp_n.cross(view_dir)
			var pn := side.cross(bp_n).normalized() if side.length_squared() > 1e-5 else -view_dir
			var sh = _ray_plane_hit(mb.position, anchor, pn)
			_measure_drag = {
				"kind": "basePlane",
				"normal": bp_n,
				"plane_pt": anchor,
				"plane_nrm": pn,
				"start_hit": sh if sh is Vector3 else anchor,
				"start_offset": measure_base_offset,
			}
			if _surface_cursor != null:
				_surface_cursor.hide_cursor()
			return true

		if kind == "peak" and bool(measure_metrics.get("ok", false)):
			var anchor: Vector3 = measure_metrics.get("peak_world_pos", info["world_pos"])
			var pn := -view_dir
			var sh = _ray_plane_hit(mb.position, anchor, pn)
			_measure_drag = {
				"kind": "peak",
				"plane_pt": anchor,
				"plane_nrm": pn,
				"start_hit": sh if sh is Vector3 else anchor,
				"start_peak": anchor,
			}
			if _surface_cursor != null:
				_surface_cursor.hide_cursor()
			return true

	return false

func _handle_measure_hover(mouse_pos: Vector2) -> void:
	if _overlay == null or _camera == null:
		return

	# 1. Check 3D handle hover first when in smartMeasure (and not picking 3-pt base)
	if active_tool == "measure" and not measure_picking_base_pts and _measure_vis != null and _measure_vis.get_handle_count() > 0:
		var h_idx := _measure_vis.hit_test_handle(mouse_pos, _camera)
		if h_idx >= 0:
			_measure_vis.set_hovered_handle(h_idx)
			var info := _measure_vis.get_handle_info(h_idx)
			if _surface_cursor != null:
				_surface_cursor.hide_cursor()
			_measure_hover_has_hit = false
			var kind := String(info.get("kind", "vertex"))
			var is_closable_start := (kind == "vertex" and int(info.get("index", -1)) == 0 and not measure_closed and measure_pts.size() >= 3)
			_measure_hover_snap_start = is_closable_start
			_overlay.measure_hover_snap_start = is_closable_start
			_overlay.measure_rubber_band_active = false
			var tip := ""
			if kind == "basePlane":
				tip = "按住上下拖拽调整基准底面高度" if _is_zh() else "Drag vertically to adjust base plane height"
			elif kind == "peak":
				tip = "按住拖拽修正堆体最高点" if _is_zh() else "Drag to override pile peak height"
			elif is_closable_start:
				tip = "按住拖拽调整测点位置\n双击即闭合当前多边形" if _is_zh() else "Drag to refine vertex\nDouble-click to close polygon"
			elif measure_pts.size() > 10 and measure_closed:
				tip = "按住拖拽边界（自动软选平滑调整）" if _is_zh() else "Drag boundary (soft elastic deformation)"
			else:
				tip = "按住拖拽调整测点位置" if _is_zh() else "Drag to refine vertex position"
			_overlay.cursor_hint_warn = false
			_overlay.cursor_hint_text = tip
			_overlay.queue_redraw()
			return
		elif _measure_vis.hovered_handle_idx >= 0:
			_measure_vis.set_hovered_handle(-1)

	# 2. If closed (and not picking 3-pt base), no more surface picking cursor needed!
	if active_tool == "measure" and measure_closed and not measure_picking_base_pts:
		if _surface_cursor != null:
			_surface_cursor.hide_cursor()
		_measure_hover_has_hit = false
		_measure_hover_snap_start = false
		_overlay.measure_hover_snap_start = false
		_overlay.measure_rubber_band_active = false
		_overlay.cursor_hint_text = ""
		_overlay.queue_redraw()
		return

	# 3. Hovering near start vertex when >= 3 open points
	if active_tool == "measure" and not measure_closed and not measure_picking_base_pts and measure_pts.size() >= 3 and not _camera.is_position_behind(measure_pts[0]):
		var sp0 := _camera.unproject_position(measure_pts[0])
		if mouse_pos.distance_to(sp0) <= 14.0:
			_measure_hover_snap_start = true
			_measure_hover_has_hit = true
			_measure_hover_pos = measure_pts[0]
			var to_cam := (_camera.global_position - measure_pts[0]).normalized()
			if _surface_cursor != null:
				_surface_cursor.update_hit(measure_pts[0], to_cam, _camera, true)
			_overlay.measure_hover_snap_start = true
			_overlay.measure_rubber_band_active = true
			_overlay.measure_rubber_band_from = measure_pts[measure_pts.size() - 1]
			_overlay.measure_rubber_band_to = measure_pts[0]
			_overlay.measure_rubber_band_color = Color("#facc15")
			_overlay.measure_rubber_band_label = _fmt_measure_len(measure_pts[measure_pts.size() - 1].distance_to(measure_pts[0]))
			_overlay.cursor_hint_warn = false
			_overlay.cursor_hint_text = "按住拖拽调整测点位置\n双击即闭合当前多边形" if _is_zh() else "Drag to refine vertex\nDouble-click to close polygon"
			_overlay.queue_redraw()
			return
	_measure_hover_snap_start = false
	_overlay.measure_hover_snap_start = false

	# 4. Anti-floater GPU solid surface pick + normal-aligned circular ring cursor + live rubber-band!
	var pk := rd_engine.pick_surface_at_pixel(Vector2i(mouse_pos), _camera.global_transform, _camera.get_camera_projection(), _sub_vp.size, true)
	if bool(pk.get("hit", false)):
		var hit_pos: Vector3 = pk["position"]
		_measure_hover_has_hit = true
		_measure_hover_pos = hit_pos
		if _surface_cursor != null:
			_surface_cursor.update_hit(hit_pos, pk.get("normal", Vector3.UP), _camera, false)
		var msg := ""
		if active_tool == "scale_cal":
			var step := 1 if scale_calib_pts.size() >= 2 else (scale_calib_pts.size() + 1)
			msg = ("点击已知长度的起点 (1/2)" if step == 1 else "点击已知长度的终点 (2/2)") if _is_zh() else ("Pick known-length point (%d/2)" % step)
			_overlay.measure_rubber_band_active = (scale_calib_pts.size() == 1)
			if _overlay.measure_rubber_band_active:
				_overlay.measure_rubber_band_from = scale_calib_pts[0]
				_overlay.measure_rubber_band_to = hit_pos
				_overlay.measure_rubber_band_color = Color("#38bdf8")
				_overlay.measure_rubber_band_label = ""
		elif measure_picking_base_pts:
			msg = ("点击底面参考点 (%d/3)" % (measure_custom_base_pts.size() + 1)) if _is_zh() else ("Pick base point (%d/3)" % (measure_custom_base_pts.size() + 1))
			_overlay.measure_rubber_band_active = false
		else:
			if measure_pts.is_empty():
				msg = "点击实体表面拾取第 1 点（自动过滤浮空噪点）" if _is_zh() else "Click solid surface for point 1"
				_overlay.measure_rubber_band_active = false
			else:
				if measure_pts.size() == 1:
					msg = "点击第 2 点（输出直线/水平距离 · 高差 · 坡度）" if _is_zh() else "Click point 2 (distance · ΔH · slope)"
				else:
					msg = ("继续点击折线（已 %d 点）· 双击起点或下方闭合" % measure_pts.size()) if _is_zh() else ("Continue polyline (%d pts) · Dbl-click start to close" % measure_pts.size())
				var last_p := measure_pts[measure_pts.size() - 1]
				_overlay.measure_rubber_band_active = true
				_overlay.measure_rubber_band_from = last_p
				_overlay.measure_rubber_band_to = hit_pos
				_overlay.measure_rubber_band_color = Color.WHITE
				_overlay.measure_rubber_band_label = _fmt_measure_len(last_p.distance_to(hit_pos))
		_overlay.cursor_hint_warn = false
		_overlay.cursor_hint_text = msg
	else:
		_measure_hover_has_hit = false
		if _surface_cursor != null:
			_surface_cursor.hide_cursor()
		_overlay.measure_rubber_band_active = false
		_overlay.cursor_hint_warn = true
		_overlay.cursor_hint_text = "未命中实体表面，换个位置" if _is_zh() else "No solid surface hit"
	_overlay.queue_redraw()

func _vec3_array_to_json(arr: PackedVector3Array) -> Array:
	var out: Array = []
	for p in arr:
		out.append([p.x, p.y, p.z])
	return out

func _json_to_vec3_array(arr: Variant) -> PackedVector3Array:
	var out := PackedVector3Array()
	if arr is Array:
		for item in arr:
			if item is Array and item.size() >= 3:
				out.append(Vector3(float(item[0]), float(item[1]), float(item[2])))
	return out

func capture_measure_snapshot_json() -> String:
	var d := {
		"points": _vec3_array_to_json(measure_pts),
		"closed": measure_closed,
		"sub_mode": _measure_card.sub_mode if _measure_card != null else "area",
		"snapped": measure_snapped,
		"base_mode": measure_base_mode,
		"base_offset": measure_base_offset,
		"custom_base_pts": _vec3_array_to_json(measure_custom_base_pts),
		"noise_filter": measure_noise_filter,
		"has_manual_peak": measure_has_manual_peak,
		"manual_peak": [measure_manual_peak_world.x, measure_manual_peak_world.y, measure_manual_peak_world.z],
		"viz_mode": measure_viz_mode,
	}
	return JSON.stringify(d)

func restore_measure_snapshot_json(json_str: String) -> void:
	if json_str.is_empty():
		return
	var parsed = JSON.parse_string(json_str)
	if not (parsed is Dictionary):
		return
	var d: Dictionary = parsed
	measure_pts = _json_to_vec3_array(d.get("points", []))
	measure_closed = bool(d.get("closed", false))
	var sm := String(d.get("sub_mode", "area"))
	if _measure_card != null:
		_measure_card.sub_mode = sm
	measure_snapped = bool(d.get("snapped", false))
	measure_base_mode = int(d.get("base_mode", 0))
	measure_base_offset = float(d.get("base_offset", 0.0))
	measure_custom_base_pts = _json_to_vec3_array(d.get("custom_base_pts", []))
	measure_picking_base_pts = false
	measure_noise_filter = bool(d.get("noise_filter", true))
	measure_has_manual_peak = bool(d.get("has_manual_peak", false))
	var mp = d.get("manual_peak", [0.0, 0.0, 0.0])
	if mp is Array and mp.size() >= 3:
		measure_manual_peak_world = Vector3(float(mp[0]), float(mp[1]), float(mp[2]))
	measure_viz_mode = int(d.get("viz_mode", 0)) if (measure_closed and sm == "volume") else 0
	_last_synced_measure_json = json_str
	_recompute_measurement()

func _sync_measure_state_non_undo() -> void:
	var j := capture_measure_snapshot_json()
	_last_synced_measure_json = j
	if session != null:
		session.set_measure_state_json(j, false, "")

func _commit_measure_undo_state(label: String) -> void:
	var j := capture_measure_snapshot_json()
	_last_synced_measure_json = j
	if session != null:
		session.set_measure_state_json(j, true, label)
		_refresh_counts_and_history()

func _sync_measure_scale_to_session(record_undo: bool, label: String) -> void:
	var u := _measure_card.current_unit if _measure_card != null else "m"
	var j := JSON.stringify({"factor": measure_scale_factor, "unit": u, "calibrated": measure_scale_calibrated})
	_last_synced_scale_json = j
	if session != null:
		session.set_measure_scale_json(j, record_undo, label)

func restore_scale_from_session_json() -> void:
	if session == null:
		return
	var j := session.get_measure_scale_json()
	_last_synced_scale_json = j
	if j.is_empty() or j == "{}":
		measure_scale_factor = 1.0
		measure_scale_calibrated = false
		if _measure_card != null:
			_measure_card.scale_factor = 1.0
			_measure_card.scale_calibrated_flag = false
		return
	var parsed = JSON.parse_string(j)
	if parsed is Dictionary:
		var f := float(parsed.get("factor", 1.0))
		if is_finite(f) and f > 1e-6 and f < 1e7:
			measure_scale_factor = f
		else:
			measure_scale_factor = 1.0
		measure_scale_calibrated = bool(parsed.get("calibrated", absf(measure_scale_factor - 1.0) > 1e-6))
		var u := String(parsed.get("unit", "m"))
		if not (u in ["m", "cm", "mm"]):
			u = "m"
		if _measure_card != null:
			_measure_card.current_unit = u
			_measure_card.scale_factor = measure_scale_factor
			_measure_card.scale_calibrated_flag = measure_scale_calibrated

func _sync_measure_after_history() -> void:
	if session == null:
		return
	var cur_scale_j := session.get_measure_scale_json()
	var cur_state_j := session.get_measure_state_json()
	var changed := false
	if cur_scale_j != _last_synced_scale_json:
		restore_scale_from_session_json()
		changed = true
	if cur_state_j != _last_synced_measure_json and not cur_state_j.is_empty():
		restore_measure_snapshot_json(cur_state_j)
		changed = true
	elif changed:
		_recompute_measurement()

func _select_tool(t: String) -> void:
	if is_safe_mode and t in ShortcutRouter.SAFE_MODE_BLOCKED_TOOLS:
		_set_status(("性能安全模式已冻结工具: %s（退出安全模式后恢复）" if _is_zh() else "Frozen in Safe Mode: %s") % t)
		return
	if t == "color_panel":
		_set_color_panel_visible(not _color_panel.visible)
		return
	if not color_pick_mode.is_empty():
		_set_color_pick_mode("")
	if t == "auto_align":
		_execute_auto_align(true)
		return
	if t == "opencv_flip":
		_execute_opencv_flip(true)
		return

	if active_tool != t:
		prev_tool = active_tool
		# Commit any active zero-churn Opacity/Size filter preview cleanly into 1 Undo step when switching away
		if active_tool in ["opacity", "size"] and session.has_selection_preview():
			_filter_preview_pending.clear()
			_filter_preview_timer = 0.0
			session.commit_selection_preview("Opacity Filter" if active_tool == "opacity" else "Size Filter")
			_refresh_counts_and_history()
	if active_tool == "semantic" and t != "semantic":
		_semantic_cancel_requested = true
		_semantic_run_id += 1
		_semantic_busy = false
		show_semantic_op_overlay(false)
		var was_loaded := bool(ai_runtime.get_runtime_info().get("sam_loaded", false))
		ai_runtime.unload_sam21()
		_semantic_ctx.clear()
		_semantic_depth_base_cursor = -1
		_clear_semantic_refine_state()
		if _overlay != null:
			_overlay.semantic_pos_pts.clear()
			_overlay.semantic_neg_pts.clear()
			_overlay.clear_semantic_mask_preview()
		if was_loaded:
			_set_status("已离开语义工具，本地 SAM 显存已释放" if _is_zh() else "Left Semantic tool; SAM VRAM freed")
	elif t == "semantic":
		# Always enter Semantic tool with clean cancel/busy flags so 2nd/3rd/Nth invocations never stall!
		_semantic_cancel_requested = false
		_semantic_busy = false
	if active_tool == "inpaint" and t != "inpaint":
		var was_lama := bool(ai_runtime.get_runtime_info().get("lama_loaded", false))
		ai_runtime.unload_lama()
		if _overlay != null:
			_overlay.clear_inpaint_plane_preview()
		if was_lama:
			_set_status("已离开平面补洞，LaMa 显存已释放" if _is_zh() else "Left Plane Inpaint; LaMa VRAM freed")
	if active_tool == "sky_clean" and t != "sky_clean":
		_reset_sky_cleanup_ui_state(true)
		ai_runtime.unload_sky_seg()
		_refresh_counts_and_history()
		_update_bounds_visual()
	if active_tool in ["measure", "scale_cal"] and not (t in ["measure", "scale_cal"]):
		measure_picking_base_pts = false
		_measure_drag.clear()
		if measure_viz_mode != 0:
			measure_viz_mode = 0
			if _measure_card != null:
				_measure_card.viz_mode = 0
		rd_engine.clear_measure_viz()
		_measure_card.visible = false
		if _overlay != null:
			_overlay.measure_rubber_band_active = false
			_overlay.measure_hover_snap_start = false
	if active_tool == "scale_cal" and t != "scale_cal":
		scale_calib_pts.clear()
		if _measure_vis != null:
			_measure_vis.rebuild_calib(scale_calib_pts)

	active_tool = t
	shortcuts.active_tool = t
	shortcuts.is_measure_picking = (t in ["measure", "scale_cal"])
	_overlay.active_tool = t
	_overlay.is_dragging_shape = false
	_overlay.lasso_points.clear()
	_overlay.polygon_points.clear()
	_overlay.brush_points.clear()
	_overlay.suppress_brush_ring = false
	_overlay.cursor_hint_text = _get_cursor_hint(t)
	_overlay.has_cursor_hint_swatch = false
	_overlay.cursor_hint_warn = false
	_overlay.queue_redraw()
	_sync_brush_cursor_shape()
	_cam_ctrl.drawing_tool_active = (t in ["box", "lasso", "ellipse", "polygon", "brush"])
	_cam_ctrl.block_double_click = (t in ["polygon", "measure", "scale_cal", "vertical_align", "plane_align"])
	_click_pick_active = false
	if _surface_cursor != null and not (t in ["measure", "scale_cal", "vertical_align", "plane_align"]):
		_surface_cursor.hide_cursor()
	if t != "browse":
		_gizmo.hide_gizmo()
		if _gizmo.pivot_edit_mode:
			_gizmo.set_pivot_edit_mode(false)
			if _scene_history_panel != null:
				_scene_history_panel.set_pivot_edit_active(false)
		for k in _gizmo_btns.keys():
			_gizmo_btns[k].set_pressed_no_signal(false)
	else:
		_gizmo.visible = (_gizmo.mode != "none")
		for k in _gizmo_btns.keys():
			_gizmo_btns[k].set_pressed_no_signal(_gizmo.visible and _gizmo.mode == k)
	rd_engine.invalidate_render_cache()

	_tool_rail.set_browse_explicitly_off(false)
	_tool_rail.sync_active_tool(t)

	if _color_wheel != null:
		_color_wheel.close_picker()
	if t in ["box", "lasso", "ellipse", "polygon", "brush", "eyedropper", "semantic", "connected"]:
		_context_bar.permanent_bool_op = 0
	if t != "eyedropper":
		_eyedropper_base_cursor = -1
	if t in ["opacity", "size"]:
		_refresh_filter_histogram(t)
	if t == "semantic":
		_refresh_ai_models_status()
		if bool(_ai_models_cache.get("sam_ready", false)) and not bool(ai_runtime.get_runtime_info().get("sam_loaded", false)):
			ai_runtime.load_sam21_auto(_preferred_sam_model_id)
			_refresh_ai_models_status()
	if t == "inpaint":
		_refresh_ai_models_status()
	if t == "sky_clean":
		_sky_clean_cancel = false
		if session.has_asset() and not session.has_sky_cleanup_cache() and not _sky_clean_busy:
			call_deferred("_run_sky_cleanup_analysis_async")
	if t in ["vertical_align", "plane_align"]:
		_reset_align_state(true)
		_overlay.guide_mode = "vertical" if t == "vertical_align" else "plane"
	else:
		_align_applied_state = {}
		if active_tool in ["vertical_align", "plane_align"] or _overlay.guide_mode in ["vertical", "plane"]:
			align_pts.clear()
			_overlay.guide_points_3d = align_pts
			_overlay.has_guide_hover_point = false
			_overlay.guide_applied = false
			_overlay.guide_angle_badge = ""
			if not (t in ["measure", "scale_cal"]):
				_overlay.guide_mode = ""
	if t in ["measure", "scale_cal"]:
		_recompute_measurement()
	else:
		_sync_context_bar_and_rebuild()
	_guide_lbl.text = _get_tool_guide(t)

func _sync_context_bar_and_rebuild() -> void:
	if _context_bar == null: return
	_context_bar.align_point_count = align_pts.size()
	_context_bar.scale_factor = measure_scale_factor
	_context_bar.scale_calibrated = measure_scale_calibrated
	_context_bar.scale_unit = _measure_card.current_unit if _measure_card != null else "m"
	_context_bar.scale_pick_count = scale_calib_pts.size() if active_tool == "scale_cal" else 0
	_context_bar.measure_point_count = measure_pts.size() if active_tool == "measure" else 0
	_context_bar.measure_closed = measure_closed
	_context_bar.measure_sub_mode = _measure_card.sub_mode if _measure_card != null else "area"
	_context_bar.measure_picking_base_pts = measure_picking_base_pts
	_context_bar.measure_base_pick_count = measure_custom_base_pts.size()
	_context_bar.semantic_has_cached_box = (not _semantic_ctx.is_empty()) or (last_semantic_box.size.x > 4.0 and last_semantic_box.size.y > 4.0)
	_context_bar.semantic_resolved_mode = _semantic_resolved_mode
	_context_bar.semantic_prompt_count = (_overlay.semantic_pos_pts.size() + _overlay.semantic_neg_pts.size()) if _overlay != null else 0
	_context_bar.inpaint_has_last_hole = (last_inpaint_box.size.x > 4.0 and last_inpaint_box.size.y > 4.0)
	_context_bar.inpaint_l2_installed = bool(_ai_models_cache.get("lama_ready", false))
	_context_bar.inpaint_l2_downloading = _lama_dl_active
	_context_bar.gizmo_visible = (_gizmo != null and _gizmo.visible)

	var has_vol := (_vol_mgr != null and _vol_mgr.has_enabled_or_selected_volumes())
	if has_vol:
		var sel_n := _vol_mgr.get_selected_node()
		if sel_n.is_empty():
			var top_ns := _vol_mgr.get_top_level_nodes()
			if not top_ns.is_empty():
				sel_n = top_ns[top_ns.size() - 1]
		if not sel_n.is_empty():
			if bool(sel_n.get("is_group", false)):
				_context_bar.active_volume_kind = "group"
				_context_bar.active_volume_name = "📦 " + String(sel_n.get("name", "Volume Group"))
			else:
				var k := String(sel_n.get("kind", "box"))
				var vid := int(sel_n.get("id", 1))
				var zh_k := "包裹盒"
				match k:
					"ellipsoid": zh_k = "包裹椭球"
					"cylinder": zh_k = "包裹柱体"
					"plane": zh_k = "遮挡平面"
				_context_bar.active_volume_kind = k
				var raw_nm := String(sel_n.get("name", ""))
				if _is_zh() and (raw_nm.begins_with("Box ") or raw_nm.begins_with("Ellipsoid ") or raw_nm.begins_with("Cylinder ") or raw_nm.begins_with("Plane ") or raw_nm.is_empty()):
					_context_bar.active_volume_name = "%s #%d" % [zh_k, vid]
				else:
					_context_bar.active_volume_name = raw_nm
	_context_bar.rebuild_for_tool(active_tool, has_vol, _get_ai_status())
	# NEVER let auto-align tilt banner collide with bottom context bar or upward popovers!
	if _tilt_banner != null and _context_bar.visible:
		_tilt_banner.visible = false

func _sync_gizmo_and_transform_for_active_target(force_show_gizmo: bool) -> void:
	if _vol_mgr != null and _vol_mgr.selected_id >= 0:
		var node := _vol_mgr.get_selected_node()
		if not node.is_empty():
			var vxf := _vol_mgr.get_node_world_transform(_vol_mgr.selected_id)
			_gizmo.sync_target(vxf, vxf.origin)
			_scene_history_panel.sync_transform_fields(vxf)
			_scene_history_panel.set_transform_target_name(String(node.get("name", "Volume")))
			var is_grp := bool(node.get("is_group", false))
			var is_plane := (not is_grp and String(node.get("kind", "")) == "plane")
			# Exact V1.9 viewport.js:3281 — auto-show Gizmo for VolumeGroup or Occlusion Plane!
			if force_show_gizmo or is_grp or is_plane:
				if active_tool != "browse":
					_select_tool("browse")
				_gizmo.show_mode("translate" if _gizmo.mode == "none" else _gizmo.mode)
			for k in _gizmo_btns.keys(): _gizmo_btns[k].set_pressed_no_signal(_gizmo.visible and _gizmo.mode == k)
			return
	var oxf := session.get_object_transform(active_obj_id)
	_gizmo.sync_target(oxf, _get_active_world_bounds_center())
	_scene_history_panel.sync_transform_fields(oxf)
	if selected_obj_ids.size() > 1:
		_scene_history_panel.set_transform_target_name(("已选 %d 个物体" if _is_zh() else "%d Objects") % selected_obj_ids.size())
	elif selected_obj_ids.is_empty():
		_scene_history_panel.set_transform_target_name(_t("editor.scene.allObjectsShort", "全部物体") if _is_zh() else "All Objects")
	else:
		var obj_nm := "主场景点云" if _is_zh() else "Main Splat Cloud"
		for o in session.get_objects():
			if int(o.get("id", -1)) == active_obj_id:
				var raw_n := String(o.get("name", ""))
				obj_nm = ("主场景点云" if _is_zh() else "Main Splat Cloud") if (active_obj_id == 0 and (raw_n == "Main Cloud" or raw_n.is_empty())) else raw_n
				break
		_scene_history_panel.set_transform_target_name(obj_nm)
	if force_show_gizmo:
		if active_tool != "browse":
			_select_tool("browse")
		_gizmo.show_mode("translate" if _gizmo.mode == "none" else _gizmo.mode)
	for k in _gizmo_btns.keys(): _gizmo_btns[k].set_pressed_no_signal(_gizmo.visible and _gizmo.mode == k)

func _on_shortcut_action(act: String, payload: Variant) -> void:
	match act:
		"escape_waterfall": _run_escape_waterfall()
		"tool_browse_toggle":
			if active_tool == "browse":
				var turn_off := _gizmo.visible or not _tool_rail._browse_explicitly_off
				if turn_off:
					_gizmo.hide_gizmo()
					if _gizmo.pivot_edit_mode:
						_gizmo.set_pivot_edit_mode(false)
						if _scene_history_panel != null: _scene_history_panel.set_pivot_edit_active(false)
					for k in _gizmo_btns.keys(): _gizmo_btns[k].set_pressed_no_signal(false)
					_tool_rail.set_browse_explicitly_off(true)
				else:
					_tool_rail.set_browse_explicitly_off(false)
				rd_engine.invalidate_render_cache()
			else:
				_select_tool("browse")
		"select_tool": _select_tool(String(payload))
		"tool_floater": _select_tool("floater")
		"tool_connected": _select_tool("connected")
		"toggle_footprint_sel":
			var nxt_on := prefs.footprint_scale <= 0.01
			prefs.footprint_scale = 1.4832 if nxt_on else 0.0
			prefs.save_to_disk()
			_on_render_option_changed("footprint_scale", prefs.footprint_scale)
		"gizmo_mode":
			var req_mode := String(payload)
			if req_mode == "none":
				_gizmo.hide_gizmo()
				if _gizmo.pivot_edit_mode:
					_gizmo.set_pivot_edit_mode(false)
					if _scene_history_panel != null: _scene_history_panel.set_pivot_edit_active(false)
			else:
				# Spec 三.2: Only toggle OFF if ALREADY in browse with gizmo visible in the SAME mode!
				var already_same := (active_tool == "browse" and _gizmo.visible and _gizmo.mode == req_mode)
				if already_same:
					_gizmo.hide_gizmo()
					if _gizmo.pivot_edit_mode:
						_gizmo.set_pivot_edit_mode(false)
						if _scene_history_panel != null: _scene_history_panel.set_pivot_edit_active(false)
				else:
					if active_tool != "browse":
						_select_tool("browse")
					_tool_rail.set_browse_explicitly_off(false)
					if req_mode != "translate" and _gizmo.pivot_edit_mode:
						_gizmo.set_pivot_edit_mode(false)
						if _scene_history_panel != null: _scene_history_panel.set_pivot_edit_active(false)
					_gizmo.show_mode(req_mode)
					if _vol_mgr != null and _vol_mgr.selected_id >= 0:
						var vxf := _vol_mgr.get_node_world_transform(_vol_mgr.selected_id)
						_gizmo.sync_target(vxf, vxf.origin)
					else:
						if _gizmo.bounds_center_mode:
							_gizmo.sync_target(session.get_object_transform(active_obj_id), _get_active_world_bounds_center())
						elif _gizmo.pivot_world.length_squared() < 1e-8:
							_gizmo.pivot_world = _cam_ctrl.target
						_gizmo.sync_target(session.get_object_transform(active_obj_id), _get_active_world_bounds_center())
			rd_engine.invalidate_render_cache()
			for k in _gizmo_btns.keys(): _gizmo_btns[k].set_pressed_no_signal(_gizmo.visible and _gizmo.mode == k)
			_sync_context_bar_and_rebuild()
		"toggle_coord_space":
			_gizmo.local_space = not _gizmo.local_space
			_tool_rail.sync_space_toggles(_gizmo.local_space, _gizmo.bounds_center_mode)
			rd_engine.invalidate_render_cache()
			_set_status("坐标空间 -> " + ("局部坐标系" if _gizmo.local_space else "世界坐标系"))
		"toggle_bounds_center":
			var next_bc := not _gizmo.bounds_center_mode
			var wc := _get_active_world_bounds_center()
			_gizmo.set_bounds_center_enabled(next_bc, wc, false)
			if _scene_history_panel != null:
				_scene_history_panel.set_pivot_edit_active(_gizmo.pivot_edit_mode)
			if next_bc:
				_gizmo.sync_target(session.get_object_transform(active_obj_id), wc)
				if not _gizmo.visible:
					_select_tool("browse")
					_gizmo.show_mode("translate" if _gizmo.mode == "none" else _gizmo.mode)
			for k in _gizmo_btns.keys(): _gizmo_btns[k].set_pressed_no_signal(_gizmo.visible and _gizmo.mode == k)
			_tool_rail.sync_space_toggles(_gizmo.local_space, _gizmo.bounds_center_mode)
			rd_engine.invalidate_render_cache()
			_set_status("轴心边界中心锁定 -> " + ("开启" if _gizmo.bounds_center_mode else "关闭"))
		"undo":
			cancel_transform_anim(false)
			var u := session.undo()
			if bool(u.get("ok", false)):
				_align_applied_state = {}
				_context_bar.align_completed = false
				_context_bar.align_is_flipped = false
				_drag_meta_snaps.clear()
				_solo_saved_vis.clear()
				if _scene_history_panel != null: _scene_history_panel.set_solo_object_id(-1)
				_sync_surviving_object_selection()
				_vol_mgr.import_json(session.get_volumes_json(), false)
				_sync_measure_after_history()
				_sync_color_grade_after_history()
				_refresh_all_panels(); _update_bounds_visual(); _sync_context_bar_and_rebuild()
				rd_engine.invalidate_render_cache()
				_set_status("已撤回: " + String(u.get("label", "")))
		"redo":
			cancel_transform_anim(false)
			var r := session.redo()
			if bool(r.get("ok", false)):
				_align_applied_state = {}
				_context_bar.align_completed = false
				_context_bar.align_is_flipped = false
				_drag_meta_snaps.clear()
				_solo_saved_vis.clear()
				if _scene_history_panel != null: _scene_history_panel.set_solo_object_id(-1)
				_sync_surviving_object_selection()
				_vol_mgr.import_json(session.get_volumes_json(), false)
				_sync_measure_after_history()
				_sync_color_grade_after_history()
				_refresh_all_panels(); _update_bounds_visual(); _sync_context_bar_and_rebuild()
				rd_engine.invalidate_render_cache()
				_set_status("已重做: " + String(r.get("label", "")))
		"group_objects":
			if _vol_mgr != null and _vol_mgr.selected_ids.size() >= 2:
				var vg := _vol_mgr.create_group_from_ids(_vol_mgr.selected_ids.duplicate())
				if not vg.is_empty():
					_set_status(("已创建包裹体分组：%s" if _is_zh() else "Grouped volumes into %s") % String(vg["name"]))
			elif selected_obj_ids.size() >= 1:
				var gid: int = session.create_object_group(selected_obj_ids, "物体组" if _is_zh() else "Object Group")
				if gid >= 0:
					_refresh_all_panels()
					_set_status(("已将 %d 个物体打组" if _is_zh() else "Grouped %d objects") % selected_obj_ids.size())
		"ungroup_objects":
			if _vol_mgr != null and _vol_mgr.selected_id >= 0 and _vol_mgr.is_group_id(_vol_mgr.selected_id):
				if _vol_mgr.ungroup(_vol_mgr.selected_id):
					_set_status("已解组包裹体分组" if _is_zh() else "Ungrouped volume group")
			else:
				var target_gids: Array[int] = []
				for o in session.get_objects():
					var oid := int(o.get("id", 0))
					var ogid := int(o.get("group_id", -1))
					if ogid >= 0 and selected_obj_ids.has(oid) and not target_gids.has(ogid):
						target_gids.append(ogid)
				for gid in target_gids:
					session.ungroup_object_group(gid)
				if not target_gids.is_empty():
					_refresh_all_panels()
					_set_status("已解组物体分组" if _is_zh() else "Ungrouped object group")
		"select_all": session.select_all(); _refresh_counts_and_history()
		"clear_selection": session.clear_selection(); _refresh_counts_and_history()
		"invert_selection": session.invert_selection(); _refresh_counts_and_history()
		"soft_delete":
			_record_selection_screen_box_as_last_hole()
			var c := session.soft_delete_selected()
			_refresh_counts_and_history(); _update_bounds_visual()
			_set_status(("已软删除 %d 个点（无损，可随时 Ctrl+Z 撤回）" if _is_zh() else "Soft-deleted %d points") % c)
		"select_sam_model":
			_preferred_sam_model_id = String(payload)
			if prefs != null:
				prefs.active_semantic_model = _preferred_sam_model_id
				prefs.save_to_disk()
			if active_tool == "semantic":
				ai_runtime.load_sam21_auto(_preferred_sam_model_id)
			_refresh_ai_models_status()
			_sync_context_bar_and_rebuild()
			_set_status(("已切换语义模型 -> %s" if _is_zh() else "Semantic model -> %s") % _preferred_sam_model_id)
		"download_lama_l2":
			_start_download_ai_model("lama-fp32")
		"download_ai_model":
			_start_download_ai_model(String(payload))
		"cancel_ai_download":
			_cancel_ai_download()
		"open_models_dir":
			_open_offline_models_dir()
		"hide_selected": session.hide_selected(); _refresh_counts_and_history(); _update_bounds_visual()
		"unhide_all": session.unhide_all(); _refresh_counts_and_history(); _update_bounds_visual()
		"toggle_isolate":
			isolate_selected_on = not isolate_selected_on
			rd_engine.set_isolate_selected(isolate_selected_on)
			if _btn_iso != null: _btn_iso.set_pressed_no_signal(isolate_selected_on)
		"safe_mode_blocked":
			_set_status("安全模式已冻结高级工具: " + String(payload))
		"split_selection_object":
			var nid := session.create_object_from_selection("Split %d" % session.get_objects().size(), false)
			if nid >= 0:
				active_obj_id = nid
				selected_obj_ids = PackedInt32Array([nid])
				rd_engine.set_grade_target_objects(selected_obj_ids)
				_refresh_all_panels()
				_update_bounds_visual()
		"duplicate_selection_object":
			var nid := session.create_object_from_selection("Duplicate %d" % session.get_objects().size(), true)
			if nid >= 0:
				active_obj_id = nid
				selected_obj_ids = PackedInt32Array([nid])
				rd_engine.set_grade_target_objects(selected_obj_ids)
				_refresh_all_panels()
				_update_bounds_visual()
		"opencv_flip":
			if not is_safe_mode:
				_execute_opencv_flip(true)
		"align_undo_point":
			_undo_last_align_point()
		"toggle_grid": _set_grid_visible(not show_grid)
		"set_grid": _set_grid_visible(bool(payload))
		"toggle_bounds_box": _set_bounds_visible(not show_bounds_box)
		"set_bounds_box": _set_bounds_visible(bool(payload))
		"toggle_camera_mode": _cam_ctrl.toggle_camera_mode()
		"toggle_ortho": _cam_ctrl.toggle_ortho()
		"focus_center":
			var eb := session.compute_exact_world_bounds(selected_obj_ids)
			if bool(eb.get("valid", false)):
				_cam_ctrl.focus_bounds(eb["min"], eb["max"], true, false)
			else:
				var b := session.get_bounds()
				var xf0 := session.get_object_transform(active_obj_id)
				var wmin := xf0 * Vector3(b["min"])
				var wmax := xf0 * Vector3(b["max"])
				_cam_ctrl.focus_bounds(wmin.min(wmax), wmin.max(wmax), true, false)
		"cycle_display_mode":
			var nm := (rd_engine.get_display_mode() + 1) % 3
			rd_engine.set_display_mode(nm); _display_opt.selected = nm
			_overdraw_legend.visible = false
			_menu_bar.sync_from_prefs(nm)
		"toggle_overdraw":
			var on := rd_engine.get_display_mode() != 3
			_on_render_option_changed("overdraw", on)
			_menu_bar.sync_from_prefs(rd_engine.get_display_mode())
		"brush_radius_delta":
			if active_tool == "brush":
				_context_bar.set_brush_radius_external(_context_bar.brush_radius + float(payload))
				_overlay.brush_radius = _context_bar.brush_radius
				_overlay.queue_redraw()
		"polygon_undo_vertex":
			if active_tool == "polygon" and _overlay.polygon_points.size() > 0:
				_overlay.polygon_points.remove_at(_overlay.polygon_points.size() - 1)
				_overlay.queue_redraw()
			else:
				_on_shortcut_action("soft_delete", null)
		"toggle_split_compare":
			var on := not _overlay.split_enabled
			_overlay.split_enabled = on; rd_engine.set_split_compare(on, _overlay.split_x_norm)
			_color_panel.sync_split_button(on)
		"confirm_close_polygon":
			if active_tool == "measure": _close_measure_polygon()
			elif active_tool == "polygon": _commit_polygon_selection()
		"measure_undo_point":
			_undo_last_measure_point()
		"toggle_radial":
			prefs.radial_sort = not prefs.radial_sort; prefs.save_to_disk(); _on_render_option_changed("radial_sort", prefs.radial_sort)
		"toggle_32bit_key":
			prefs.use_32bit_key = not prefs.use_32bit_key; prefs.save_to_disk(); _on_render_option_changed("use_32bit_key", prefs.use_32bit_key)
		"toggle_hiz_cull":
			prefs.hiz_cull = not prefs.hiz_cull; prefs.save_to_disk(); _on_render_option_changed("hiz_cull", prefs.hiz_cull)
		"enter_safe": enter_safe_mode("用户手动启用紧急性能安全模式" if _is_zh() else "User activated Emergency Safe Mode", false)
		"open_asset": _open_file_dialog("open_asset", FileDialog.FILE_MODE_OPEN_FILE, ["*.ply,*.sog,*.spz,*.splat,*.sgc3 ; 3DGS Assets"])
		"load_recipe": _open_file_dialog("load_recipe", FileDialog.FILE_MODE_OPEN_FILE, ["*.json ; Recipe JSON"])
		"save_recipe", "modal_save_overwrite": _modals.open_overwrite_save(session.get_objects())
		"save_as", "modal_save_as": _modals.open_save_as(rd_engine.get_active_sh_degree())
		"export_ply": _open_file_dialog("export_ply", FileDialog.FILE_MODE_SAVE_FILE, ["*.ply ; Lossless 3DGS PLY"])
		"export_spz": _open_file_dialog("export_spz", FileDialog.FILE_MODE_SAVE_FILE, ["*.spz ; Niantic SPZ"])
		"export_screenshot", "modal_export_image": _open_export_image_modal()
		"modal_shortcuts": _modals.open_shortcuts()
		"modal_credits": _modals.open_credits()
		"return_workstation": request_exit_to_workbench()

func request_exit_to_workbench() -> void:
	if _modals == null:
		return_to_workstation_requested.emit()
		return
	var has_a := session != null and session.has_asset()
	var aname := session.get_source_path().get_file() if has_a else ""
	var cnts := session.get_counts() if has_a else {}
	var hsteps := session.get_history_cursor() if has_a else 0
	var has_unsaved := has_a and (hsteps > 0 or int(cnts.get("deleted", 0)) > 0 or not session.get_object_transform(0).is_equal_approx(Transform3D.IDENTITY))
	_modals.open_exit_to_workbench_modal(has_a, aname, cnts, hsteps, has_unsaved)

func _on_exit_workbench_choice(action: String) -> void:
	match action:
		"save_recipe":
			if session == null or not session.has_asset():
				return_to_workstation_requested.emit()
				return
			_return_to_workbench_after_save = true
			_pending_overwrite_ids = PackedInt32Array()
			var src_p := session.get_source_path()
			if not src_p.is_empty():
				_file_dialog.current_dir = src_p.get_base_dir()
				_file_dialog.current_file = src_p.get_file().get_basename() + ".recipe.json"
			_open_file_dialog("save_recipe", FileDialog.FILE_MODE_SAVE_FILE, ["*.json ; Recipe JSON"])
		"save_as":
			if session == null or not session.has_asset():
				return_to_workstation_requested.emit()
				return
			_return_to_workbench_after_save = true
			_modals.open_save_as(rd_engine.get_active_sh_degree())
		"discard":
			_return_to_workbench_after_save = false
			_clear_outlier_detection_ui()
			if _tilt_banner != null:
				_tilt_banner.visible = false
			return_to_workstation_requested.emit()
		_:
			_return_to_workbench_after_save = false

func _open_export_image_modal() -> void:
	var sz := _sub_vp.size if _sub_vp != null else Vector2i(1920, 1080)
	_modals.open_export_image(maxi(128, sz.x), maxi(128, sz.y))

func _record_selection_screen_box_as_last_hole() -> void:
	if not session.has_asset() or _camera == null or _sub_vp == null:
		return
	var sel := session.get_selected_source_indices()
	if sel.size() < 4:
		return
	var step := maxi(1, sel.size() / 400)
	var min_p := Vector2(1e20, 1e20)
	var max_p := Vector2(-1e20, -1e20)
	var valid_n := 0
	var xf := session.get_object_transform(active_obj_id)
	for i in range(0, sel.size(), step):
		var pi := session.get_point_info(sel[i])
		var wp: Vector3 = xf * Vector3(pi.get("position", Vector3.ZERO))
		if _camera.is_position_behind(wp):
			continue
		var sp := _camera.unproject_position(wp)
		min_p.x = minf(min_p.x, sp.x); min_p.y = minf(min_p.y, sp.y)
		max_p.x = maxf(max_p.x, sp.x); max_p.y = maxf(max_p.y, sp.y)
		valid_n += 1
	if valid_n >= 4:
		var vp_r := Rect2(Vector2.ZERO, Vector2(_sub_vp.size))
		var r := Rect2(min_p, max_p - min_p).intersection(vp_r)
		if r.size.x >= 8.0 and r.size.y >= 8.0:
			last_inpaint_box = r

func _run_escape_waterfall() -> void:
	# Exact 9-level V1.9 Escape priority waterfall (+ #0 universal async tool/progress/stall cancel failsafe!)
	if _cancel_active_tool_jobs(false):
		return
	if active_tool == "sky_clean" and session != null and (session.has_sky_cleanup_preview() or session.has_sky_cleanup_cache()):
		cancel_sky_cleanup_now(true)
		return
	if session != null and session.has_selection_preview():
		_filter_preview_pending.clear()
		_filter_preview_timer = 0.0
		session.cancel_selection_preview()
		_refresh_counts_and_history()
		_set_status("已按 Esc 撤销未提交的筛选预览" if _is_zh() else "Canceled uncommitted filter preview via Esc")
		return
	if _vp_ctx_menu != null and _vp_ctx_menu.is_menu_open(): _vp_ctx_menu.hide_menu(); return
	if _color_wheel.visible: _color_wheel.close_picker(); return
	if _menu_bar.has_open_menu(): _menu_bar.close_all(); return
	if _tool_rail.has_open_flyout(): _tool_rail.close_flyouts(); return
	if _modals.is_modal_open(): _modals.close_modal(); return
	if not color_pick_mode.is_empty(): _set_color_pick_mode(""); return
	if active_tool == "measure" and measure_picking_base_pts:
		_cancel_measure_base_pick(); return
	if active_tool == "measure" and measure_viz_mode != 0:
		set_measure_viz_mode(0)
		_set_status("已退出堆体临时视图，恢复标准视图" if _is_zh() else "Exited heap inspection view -> Standard")
		return
	if active_tool == "scale_cal" and (_measure_card.visible or not scale_calib_pts.is_empty()):
		_repick_scale_calib(); return
	if active_tool in ["measure", "scale_cal"]:
		_select_tool("browse"); return
	if _outlier_banner != null and _outlier_banner.visible: _dismiss_outlier_prompt(); return
	if _tilt_banner.visible: _tilt_banner.visible = false; return
	if active_tool in ["vertical_align", "plane_align"] and align_pts.size() > 0:
		_reset_align_state(false); _sync_context_bar_and_rebuild(); return
	if _overlay.polygon_points.size() > 0: _overlay.polygon_points.clear(); return
	if active_tool != "browse": _select_tool("browse"); return
	if _gizmo.visible:
		_gizmo.hide_gizmo()
		for k in _gizmo_btns.keys(): _gizmo_btns[k].set_pressed_no_signal(false)
		rd_engine.invalidate_render_cache()
		return

func _on_raw_preview_held(held: bool) -> void:
	if held and not _holding_raw:
		_holding_raw = true
		_raw_grade_backup = _color_panel.grade.duplicate(true)
		rd_engine.set_color_grade_dict({"modified": false})
	elif not held and _holding_raw:
		_holding_raw = false
		rd_engine.set_color_grade_dict(_raw_grade_backup)

func _get_active_world_bounds_center() -> Vector3:
	if not session.has_asset():
		return Vector3.ZERO
	var eb: Dictionary = session.compute_exact_world_bounds(selected_obj_ids)
	if bool(eb.get("valid", false)):
		return Vector3(eb["center"])
	var b := session.get_bounds()
	return session.get_object_transform(active_obj_id) * Vector3(b["center"])

func _on_double_click_viewport(pos: Vector2) -> void:
	if not session.has_asset():
		return
	# Never interrupt multi-point tools (Polygon / Measure / Scale Calib / Vertical / Plane Align)!
	if active_tool in ["polygon", "measure", "scale_cal", "vertical_align", "plane_align"]:
		return
	var wp := Vector3.ZERO
	var hit_ok := false
	var pk := rd_engine.pick_surface_at_pixel(Vector2i(pos), _camera.global_transform, _camera.get_camera_projection(), _sub_vp.size, true)
	if bool(pk.get("hit", false)):
		wp = pk["position"]
		hit_ok = true
	else:
		# Exact V1.9 pickWorldPointAtCursor fallback: intersect XZ ground plane Y = 0
		var ro := _camera.project_ray_origin(pos)
		var rd := _camera.project_ray_normal(pos)
		if absf(rd.y) > 1e-6:
			var t := -ro.y / rd.y
			if t > 0.0 and t < 1e5:
				wp = ro + rd * t
				hit_ok = true
	if not hit_ok:
		return

	# Exact V1.9 dblclick contract: release volume lock, exit pivot edit, activate Browse(1), disable Bounds Center, smooth target glide, summon Gizmo!
	if _vol_mgr != null and _vol_mgr.selected_id >= 0:
		_vol_mgr.clear_selection()
	if _gizmo.pivot_edit_mode:
		_gizmo.set_pivot_edit_mode(false)
		if _scene_history_panel != null:
			_scene_history_panel.set_pivot_edit_active(false)
	if active_tool != "browse":
		_select_tool("browse")
	_tool_rail.set_browse_explicitly_off(false)
	if _gizmo.bounds_center_mode:
		_gizmo.set_bounds_center_enabled(false, wp, true)
	var was_hidden := not _gizmo.visible
	_cam_ctrl.animate_target_to(wp, 0.26)
	_gizmo.set_pivot(wp)
	_gizmo.sync_target(session.get_object_transform(active_obj_id), wp)
	var next_mode := "translate" if (was_hidden or _gizmo.mode == "none") else _gizmo.mode
	_gizmo.show_mode(next_mode)
	for k in _gizmo_btns.keys(): _gizmo_btns[k].set_pressed_no_signal(k == next_mode)
	_tool_rail.sync_space_toggles(_gizmo.local_space, _gizmo.bounds_center_mode)
	rd_engine.invalidate_render_cache()
	_set_status(("坐标原点已设为 (%.2f, %.2f, %.2f)" if _is_zh() else "Pivot set to (%.2f, %.2f, %.2f)") % [wp.x, wp.y, wp.z])

func _set_color_panel_visible(on: bool) -> void:
	if _color_panel == null:
		return
	var was_vis := _color_panel.visible
	_color_panel.visible = on
	if _btn_color_top != null:
		_btn_color_top.set_pressed_no_signal(on)
	if on:
		if not was_vis:
			UiMotion.pop_down(_color_panel, 0.16)
		if session.has_asset():
			_color_panel.update_histogram(rd_engine.compute_model_histogram(64))
	else:
		if color_pick_mode in ["wb", "point_color"]:
			_set_color_pick_mode("")

func _set_color_pick_mode(mode: String) -> void:
	color_pick_mode = mode
	_hsl_drag_ctx.clear()
	if _color_panel != null:
		_color_panel.sync_pick_mode(mode)
	if _overlay != null:
		if mode == "wb":
			_overlay.cursor_hint_text = "点击中性灰表面校准白平衡 (Esc 退出)" if _is_zh() else "Click neutral gray for White Balance (Esc exit)"
		elif mode == "point_color":
			_overlay.cursor_hint_text = ("点击目标色并拖拽调节 [%s] (Esc 退出)" if _is_zh() else "Click & drag target color [%s] (Esc exit)") % _color_panel.get_tat_channel_label()
		elif mode == "inpaint_solid":
			_overlay.cursor_hint_text = "点击场景表面吸取补洞纯色 (Esc 退出)" if _is_zh() else "Click scene to pick solid fill color (Esc exit)"
		else:
			_overlay.cursor_hint_text = _get_cursor_hint(active_tool)
			_overlay.has_cursor_hint_swatch = false
			_overlay.cursor_hint_warn = false
		_overlay.queue_redraw()
	_sync_brush_cursor_shape()

func _sync_lut_texture_from_grade(g: Dictionary) -> void:
	if rd_engine == null:
		return
	var lut_name := String(g.get("lutName", "")).strip_edges()
	var lut_path := String(g.get("lutPath", "")).strip_edges()
	if not lut_name.is_empty() and lut_name != "默认.png":
		var res_p := "res://assets/luts/" + lut_name
		if ResourceLoader.exists(res_p) or FileAccess.file_exists(res_p):
			rd_engine.load_lut_png(res_p)
			return
		var abs_p := ProjectSettings.globalize_path(res_p)
		if FileAccess.file_exists(abs_p):
			rd_engine.load_lut_png(abs_p)
			return
	if not lut_path.is_empty():
		if (lut_path.begins_with("res://") and ResourceLoader.exists(lut_path)) or FileAccess.file_exists(lut_path):
			rd_engine.load_lut_png(lut_path)
			return
		var gp := ProjectSettings.globalize_path(lut_path) if lut_path.begins_with("res://") else lut_path
		if FileAccess.file_exists(gp):
			rd_engine.load_lut_png(gp)
			return
	rd_engine.clear_lut()

func _sync_color_grade_after_history() -> void:
	if _color_panel == null or session == null:
		return
	var cg_json := session.get_color_grade_json()
	var parsed = JSON.parse_string(cg_json) if not cg_json.is_empty() else null
	if parsed is Dictionary and not (parsed as Dictionary).is_empty():
		_color_panel.set_grade_from_dict(parsed as Dictionary, true)
	else:
		_color_panel.set_grade_from_dict(ColorGradePanel.create_default_grade(), true)
	_sync_lut_texture_from_grade(_color_panel.grade)
	rd_engine.set_grade_target_objects(selected_obj_ids)
	rd_engine.set_color_grade_dict(_color_panel.grade)
	if _color_panel.visible and session.has_asset():
		_color_panel.update_histogram(rd_engine.compute_model_histogram(64))

func _on_right_click_short(_pos: Vector2) -> void:
	if _vp_ctx_menu == null or _popup_layer == null:
		return
	var can_undo: bool = session.can_undo() if session != null else false
	var can_redo: bool = session.can_redo() if session != null else false
	var cnts: Dictionary = session.get_counts() if session != null else {}
	var has_sel: bool = int(cnts.get("selected", 0)) > 0
	var recall_t: String = prev_tool if (not prev_tool.is_empty() and prev_tool != active_tool) else ""
	var local_pos: Vector2 = get_viewport().get_mouse_position() - _popup_layer.global_position
	_vp_ctx_menu.show_at(local_pos, {
		"last_tool": recall_t,
		"can_undo": can_undo,
		"can_redo": can_redo,
		"has_selection": has_sel,
		"is_safe_mode": is_safe_mode,
	})

func _on_vp_ctx_action(act_id: String, payload: Variant) -> void:
	match act_id:
		"recall_tool": _select_tool(String(payload))
		"undo": _on_shortcut_action("undo", null)
		"redo": _on_shortcut_action("redo", null)
		"cycle_mode": _on_shortcut_action("cycle_display_mode", null)
		"toggle_color": _set_color_panel_visible(not _color_panel.visible)
		"fit_view": _on_shortcut_action("focus_center", null)
		"auto_align": _execute_auto_align(true)
		"vol_box": _vol_mgr.add_volume("box", session.get_bounds()["center"], float(session.get_bounds()["span"]))
		"vol_ellipsoid": _vol_mgr.add_volume("ellipsoid", session.get_bounds()["center"], float(session.get_bounds()["span"]))
		"vol_cylinder": _vol_mgr.add_volume("cylinder", session.get_bounds()["center"], float(session.get_bounds()["span"]))
		"vol_plane": _vol_mgr.add_volume("plane", session.get_bounds()["center"], float(session.get_bounds()["span"]))
		"isolate": _on_shortcut_action("toggle_isolate", null)
		"hide": _on_shortcut_action("hide_selected", null)
		"show_all": _on_shortcut_action("unhide_all", null)
		"split": _on_shortcut_action("split_selection_object", null)
		"dup": _on_shortcut_action("duplicate_selection_object", null)
		"delete": _on_shortcut_action("soft_delete", null)

func _open_file_dialog(mode: String, fmode: FileDialog.FileMode, filters: PackedStringArray) -> void:
	_file_dialog_mode = mode
	_file_dialog.file_mode = fmode
	_file_dialog.filters = filters
	_file_dialog.popup_centered_ratio(0.65)

func _on_file_dialog_selected(path: String) -> void:
	if telemetry != null: telemetry.suspend_watchdog(true)
	match _file_dialog_mode:
		"open_asset": open_asset_path_async(path)
		"load_recipe":
			var r := session.load_recipe_file(path, true)
			if bool(r.get("ok", false)):
				if _tilt_banner != null:
					_tilt_banner.visible = false
				_sync_surviving_object_selection()
				_vol_mgr.import_json(session.get_volumes_json(), false)
				restore_scale_from_session_json()
				_sync_color_grade_after_history()
				_refresh_all_panels()
				_update_bounds_visual()
				_sync_context_bar_and_rebuild()
				rd_engine.invalidate_render_cache()
				_set_status("已加载配方 v%d (已删=%d, 迁移圆柱=%d)" % [int(r.get("compatibility", {}).get("version", 3)), int(r.get("applied_deleted", 0)), int(r.get("migrated_cylinders", 0))])
			else:
				_compat_lbl.text = "配方安全守卫拦截: " + String(r.get("error", r.get("error_code", "err")))
				_compat_banner.visible = true
				_set_status(_compat_lbl.text)
		"save_recipe":
			var s := session.save_recipe_file(path, false, _pending_overwrite_ids)
			_pending_overwrite_ids = PackedInt32Array()
			var ok_s := bool(s.get("ok", false))
			_set_status(("已保存无损配方 v%d -> %s" % [int(s.get("version", 3)), path.get_file()]) if ok_s else ("保存被拦截: " + String(s.get("error", ""))))
			if ok_s and _return_to_workbench_after_save:
				_return_to_workbench_after_save = false
				if telemetry != null: telemetry.suspend_watchdog(false)
				return_to_workstation_requested.emit()
				return
		"export_ply":
			var bake := bool(_pending_save_as.get("bake", true))
			var sh_deg := int(_pending_save_as.get("sh_degree", rd_engine.get_active_sh_degree()))
			var ex := session.export_ply(path, bake, sh_deg)
			var ok_p := bool(ex.get("ok", false))
			_set_status(("已导出 %d 点 PLY (SH%d) -> %s" % [int(ex.get("written_count", 0)), sh_deg, path.get_file()]) if ok_p else ("导出错误: " + String(ex.get("error", ""))))
			if ok_p and _return_to_workbench_after_save:
				_return_to_workbench_after_save = false
				if telemetry != null: telemetry.suspend_watchdog(false)
				return_to_workstation_requested.emit()
				return
		"export_spz":
			var bake := bool(_pending_save_as.get("bake", true))
			var sh_deg := int(_pending_save_as.get("sh_degree", rd_engine.get_active_sh_degree()))
			var ex := session.export_spz(path, bake, sh_deg)
			var ok_z := bool(ex.get("ok", false))
			_set_status(("已导出 %d 点 SPZ (SH%d) -> %s" % [int(ex.get("written_count", 0)), sh_deg, path.get_file()]) if ok_z else ("导出错误: " + String(ex.get("error", ""))))
			if ok_z and _return_to_workbench_after_save:
				_return_to_workbench_after_save = false
				if telemetry != null: telemetry.suspend_watchdog(false)
				return_to_workstation_requested.emit()
				return
		"export_screenshot":
			_export_clean_screenshot(path)
	if telemetry != null: telemetry.suspend_watchdog(false)

func _sanitize_export_stem(raw: String, fallback: String) -> String:
	var s := raw.strip_edges()
	for ch in ["\\", "/", ":", "*", "?", "\"", "<", ">", "|"]:
		s = s.replace(ch, "_")
	return s if not s.is_empty() else fallback

func _on_file_dialog_dir_selected(dir_path: String) -> void:
	if _file_dialog_mode != "export_batch_dir" or not session.has_asset():
		return
	if telemetry != null: telemetry.suspend_watchdog(true)
	var mode := String(_pending_save_as.get("mode", "per-object"))
	var fmt := String(_pending_save_as.get("fmt", ".ply"))
	var bake := bool(_pending_save_as.get("bake", true))
	var sh_deg := int(_pending_save_as.get("sh_degree", rd_engine.get_active_sh_degree()))
	var exported_files := 0
	var total_pts := 0
	var jobs: Array = [] # Array of {stem, ids: PackedInt32Array}

	var objs := session.get_objects()
	if mode == "per-group":
		var grps := session.get_object_groups()
		var used_oids: Dictionary = {}
		for g in grps:
			var gid := int(g.get("id", -1))
			var g_ids := PackedInt32Array()
			for o in objs:
				if int(o.get("group_id", -1)) == gid and bool(o.get("visible", true)):
					var oid := int(o.get("id", 0))
					g_ids.append(oid)
					used_oids[oid] = true
			if g_ids.size() > 0:
				jobs.append({"stem": _sanitize_export_stem(String(g.get("name", "Group_%d" % gid)), "Group_%d" % gid), "ids": g_ids})
		for o in objs:
			var oid := int(o.get("id", 0))
			if not used_oids.has(oid) and bool(o.get("visible", true)):
				jobs.append({"stem": _sanitize_export_stem(String(o.get("name", "Object_%d" % oid)), "Object_%d" % oid), "ids": PackedInt32Array([oid])})
	else:
		for o in objs:
			if bool(o.get("visible", true)):
				var oid := int(o.get("id", 0))
				jobs.append({"stem": _sanitize_export_stem(String(o.get("name", "Object_%d" % oid)), "Object_%d" % oid), "ids": PackedInt32Array([oid])})

	for j in jobs:
		var out_p := dir_path.path_join(String(j["stem"]) + fmt)
		var filter_ids: PackedInt32Array = j["ids"]
		var res := {}
		if fmt == ".spz":
			res = session.export_spz(out_p, bake, sh_deg, filter_ids)
		elif fmt == ".json":
			res = session.save_recipe_file(out_p, false, filter_ids)
		else:
			res = session.export_ply(out_p, bake, sh_deg, filter_ids)
		if bool(res.get("ok", false)):
			exported_files += 1
			total_pts += int(res.get("written_count", 0))

	if telemetry != null: telemetry.suspend_watchdog(false)
	_set_status(("批量导出完成：共输出 %d 个 %s 文件（总计 %d 点）-> %s" if _is_zh() else "Batch export done: %d %s file(s) (%d pts) -> %s") % [exported_files, fmt, total_pts, dir_path])
	if exported_files > 0 and _return_to_workbench_after_save:
		_return_to_workbench_after_save = false
		return_to_workstation_requested.emit()

func _export_clean_screenshot(path: String) -> void:
	var hide_h := bool(_pending_export_img.get("hide_helpers", true))
	var transparent_bg := bool(_pending_export_img.get("transparent", false))
	var cur_sz := _sub_vp.size if _sub_vp != null else Vector2i(1920, 1080)
	var tw := clampi(int(_pending_export_img.get("w", cur_sz.x)), 128, 7680)
	var th := clampi(int(_pending_export_img.get("h", cur_sz.y)), 128, 4320)

	# True target-resolution GPU offscreen render (supports straight unpremultiplied transparent RGBA PNG!)
	if hide_h or transparent_bg:
		var clear_c := Color(0.082, 0.090, 0.106, 0.0 if transparent_bg else 1.0)
		var off := rd_engine.render_offscreen_view(
			_camera.global_transform,
			_camera.get_camera_projection(),
			Vector2i(tw, th),
			Vector2i(0, 0),
			hide_h,
			0.0,
			clear_c
		)
		var oimg: Image = off.get("image")
		if oimg != null and not oimg.is_empty():
			oimg.save_png(path)
			var tag := ("透明背景 " if transparent_bg else "") if _is_zh() else ("Transparent " if transparent_bg else "")
			_set_status(("已离屏导出%s高清视图 (%dx%d) -> %s" if _is_zh() else "Exported %sHD PNG (%dx%d) -> %s") % [tag, oimg.get_width(), oimg.get_height(), path.get_file()])
			return

	# Helpers visible + opaque background: temporarily render SubViewport at native requested resolution!
	var prev_stretch := _sub_vp_container.stretch
	var prev_sz := _sub_vp.size
	if tw != prev_sz.x or th != prev_sz.y:
		_sub_vp_container.stretch = false
		_sub_vp.size = Vector2i(tw, th)
	rd_engine.invalidate_render_cache()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := _sub_vp.get_texture().get_image()
	if not prev_stretch or _sub_vp.size != prev_sz:
		_sub_vp_container.stretch = prev_stretch
		_sub_vp.size = prev_sz
		rd_engine.invalidate_render_cache()
	if img != null and not img.is_empty():
		img.save_png(path)
		_set_status(("已导出高清视图 (%dx%d) -> %s" if _is_zh() else "Saved HD view (%dx%d) -> %s") % [img.get_width(), img.get_height(), path.get_file()])

func capture_lowres_thumbnail(dest_path: String, thumb_size: Vector2i = Vector2i(252, 162)) -> bool:
	if dest_path.is_empty() or session == null or not session.has_asset():
		return false
	var img: Image = null
	if rd_engine != null and _camera != null:
		var clear_c := Color(0.067, 0.082, 0.110, 1.0)
		var off := rd_engine.render_offscreen_view(
			_camera.global_transform,
			_camera.get_camera_projection(),
			thumb_size,
			Vector2i(0, 0),
			true,
			0.0,
			clear_c
		)
		var oimg = off.get("image")
		if oimg is Image and not (oimg as Image).is_empty():
			img = oimg as Image
	if (img == null or img.is_empty()) and _sub_vp != null:
		var tex := _sub_vp.get_texture()
		if tex != null:
			var vimg := tex.get_image()
			if vimg != null and not vimg.is_empty():
				vimg.resize(thumb_size.x, thumb_size.y, Image.INTERPOLATE_LANCZOS)
				img = vimg
	if img == null or img.is_empty():
		return false
	DirAccess.make_dir_recursive_absolute(dest_path.get_base_dir())
	var err := img.save_jpg(dest_path, 0.82) if dest_path.to_lower().ends_with(".jpg") else img.save_png(dest_path)
	return err == OK

func _refresh_all_panels() -> void:
	_scene_history_panel.refresh_objects(session.get_objects(), active_obj_id, selected_obj_ids, session.get_object_groups())
	_scene_history_panel.refresh_volumes(_vol_mgr.items, _vol_mgr.selected_id, _vol_mgr)
	if _vol_mgr != null and _vol_mgr.selected_id >= 0:
		var vxf := _vol_mgr.get_node_world_transform(_vol_mgr.selected_id)
		_scene_history_panel.sync_transform_fields(vxf)
		_gizmo.sync_target(vxf, vxf.origin)
	else:
		_scene_history_panel.sync_transform_fields(session.get_object_transform(active_obj_id))
	_refresh_counts_and_history()

func _refresh_counts_and_history() -> void:
	var c := session.get_counts()
	var total := int(c.get("total", 0))
	var sel := int(c.get("selected", 0))
	var del := int(c.get("deleted", 0))
	var rstats := rd_engine.get_render_stats() if rd_engine != null else {}
	var vis := int(rstats.get("visible_points", maxi(0, total - del)))
	if vis > 0 and vis < total:
		_stat_total_lbl.text = "%s  %s (%s %s)" % [_t("editor.statusBar.totalPoints", "场景总点数"), _fmt_commas(total), "渲染" if _is_zh() else "Rendered", _fmt_commas(vis)]
	else:
		_stat_total_lbl.text = "%s  %s" % [_t("editor.statusBar.totalPoints", "场景总点数"), _fmt_commas(total)]
	_stat_selected_wrap.visible = (sel > 0)
	_stat_selected_lbl.text = "%s  %s" % [_t("editor.statusBar.selectedPoints", "已选择点数"), _fmt_commas(sel)]
	_stat_deleted_lbl.text = "%s  %s" % [_t("editor.statusBar.deletedPoints", "已删除点数"), _fmt_commas(del)]
	if _color_panel != null:
		var scope_n := selected_obj_ids.size() if selected_obj_ids.size() > 0 else session.get_objects().size()
		_color_panel.set_scope_text(("当前选区 (%s 点)" % _fmt_commas(sel) if _is_zh() else "Selection (%s)" % _fmt_commas(sel)) if sel > 0 else (("当前部件 (%d 物体)" % scope_n) if _is_zh() else ("Active (%d obj)" % scope_n)))
	_refresh_history()

func _refresh_history() -> void:
	_scene_history_panel.refresh_history(session.get_history_list(), session.get_history_cursor())
	if _menu_bar != null:
		_menu_bar.sync_undo_redo_state(session.can_undo(), session.can_redo())

func _update_bounds_visual(fast_drag: bool = false) -> void:
	rd_engine.invalidate_render_cache()
	_bounds_imm.clear_surfaces()
	if not session.has_asset() or not show_bounds_box: return
	# Tier-2A: O(K) cached local bounds transform during drag (0ms!) vs exact full-extent AABB on release!
	var eb: Dictionary = session.compute_fast_world_bounds(selected_obj_ids) if fast_drag else session.compute_exact_world_bounds(selected_obj_ids)
	if not bool(eb.get("valid", false)):
		return
	var wmn: Vector3 = eb["min"]
	var wmx: Vector3 = eb["max"]
	var span_v: Vector3 = wmx - wmn
	if span_v.x <= 1e-6 and span_v.y <= 1e-6 and span_v.z <= 1e-6:
		return
	var L := span_v * 0.16
	_bounds_imm.surface_begin(Mesh.PRIMITIVE_LINES)
	for sx in [0, 1]:
		for sy in [0, 1]:
			for sz in [0, 1]:
				var c := Vector3(wmx.x if sx else wmn.x, wmx.y if sy else wmn.y, wmx.z if sz else wmn.z)
				var dx := (-L.x if sx else L.x); var dy := (-L.y if sy else L.y); var dz := (-L.z if sz else L.z)
				_bounds_imm.surface_add_vertex(c); _bounds_imm.surface_add_vertex(c + Vector3(dx, 0, 0))
				_bounds_imm.surface_add_vertex(c); _bounds_imm.surface_add_vertex(c + Vector3(0, dy, 0))
				_bounds_imm.surface_add_vertex(c); _bounds_imm.surface_add_vertex(c + Vector3(0, 0, dz))
	_bounds_imm.surface_end()

func _on_telemetry_updated(snap: Dictionary) -> void:
	var txt := TelemetryMonitor.format_perf_hud(snap, prefs.perf_fields if prefs != null else EditorPrefs.DEFAULT_PERF_FIELDS, i18n)
	_perf_wrap.visible = not txt.is_empty()
	_perf_hud_lbl.text = txt

func _on_language_changed(lang: String) -> void:
	if prefs != null:
		prefs.language = lang
		prefs.language_user_set = true
	_refresh_all_i18n()
	_set_status(("界面语言已切换 -> %s" if lang == "zh-CN" else "Language -> %s") % lang)

func sync_workspace_tab_ui(tab_idx: int) -> void:
	var is_stage := (tab_idx == 2)
	if _btn_ws_clean != null:
		_btn_ws_clean.set_pressed_no_signal(not is_stage)
		ThemeManager.style_ctx_btn(_btn_ws_clean, not is_stage, 7, 12, 4)
	if _btn_ws_stage != null:
		_btn_ws_stage.set_pressed_no_signal(is_stage)
		ThemeManager.style_ctx_btn(_btn_ws_stage, is_stage, 7, 12, 4)

func _refresh_all_i18n() -> void:
	if _menu_bar != null: _menu_bar.refresh_i18n(i18n)
	if _btn_ws_clean != null:
		_btn_ws_clean.text = "资产编辑" if _is_zh() else "Asset Edit"
		_btn_ws_clean.tooltip_text = "资产编辑页（静态 3DGS 编辑与可烘焙调色，直接导出 PLY/SOG 等通用静态文件）" if _is_zh() else "Asset Edit (Static 3DGS editing & bakeable look, exports PLY/SOG)"
	if _btn_ws_stage != null:
		_btn_ws_stage.text = "场景编排" if _is_zh() else "Scene Stage"
		_btn_ws_stage.tooltip_text = "场景编排页（单向继承静态资产，配置动态光照/交互，导出独立 EXE/APK 包）" if _is_zh() else "Scene Stage (Inherits static asset; dynamic lighting & interaction for EXE/APK)"
	if _tool_rail != null: _tool_rail.refresh_i18n(i18n)
	if _scene_history_panel != null: _scene_history_panel.set_i18n(i18n)
	if _context_bar != null: _context_bar.set_i18n(i18n)
	if _measure_card != null: _measure_card.set_i18n(i18n)
	if _modals != null: _modals.set_i18n(i18n)
	if _vp_ctx_menu != null: _vp_ctx_menu.set_i18n(i18n)
	if _color_wheel != null: _color_wheel.set_i18n(i18n)
	if _axis_gizmo != null: _axis_gizmo.set_i18n(i18n)
	if _fly_speed_slider != null: _fly_speed_slider.set_i18n(i18n)
	if _fly_speed_lbl != null: _fly_speed_lbl.text = _t("editor.topBar.flySpeed", "速度")
	if _btn_color_top != null: _btn_color_top.tooltip_text = _t("editor.topBar.colorPanel", "专业调色 (C)")
	if _btn_iso != null: _btn_iso.tooltip_text = _t("editor.topBar.isolate", "隔离显示 (Shift+I)")
	if _btn_hide_top != null: _btn_hide_top.tooltip_text = _t("editor.topBar.hide", "临时隐藏 (H)")
	if _btn_showall_top != null: _btn_showall_top.tooltip_text = _t("editor.topBar.showAll", "全部显示 (Alt+H)")
	if _btn_bounds_top != null: _btn_bounds_top.tooltip_text = _t("editor.topBar.bounds", "模型边角框 (B)")
	if _btn_grid_top != null: _btn_grid_top.tooltip_text = _t("editor.topBar.grid", "无限地面网格 (G)")
	if _btn_export_img_top != null: _btn_export_img_top.tooltip_text = _t("editor.topBar.exportImg", "导出当前视图图片 (F12)")
	if _btn_cam_orbit != null: _btn_cam_orbit.tooltip_text = _t("editor.topBar.camOrbit", "轨道相机 (V)")
	if _btn_cam_fly != null: _btn_cam_fly.tooltip_text = _t("editor.topBar.camFly", "漫游相机 (V)")
	if _safe_banner_lbl != null: _safe_banner_lbl.text = _t("editor.banners.safeModeText", "性能应急保护已启用：已切换至「硬件中心点 + SH0」并冻结高耗能工具，保留基础选区、软删与保存功能。")
	if _safe_banner_exit_btn != null: _safe_banner_exit_btn.text = _t("editor.banners.exitSafeMode", "恢复完整模式")
	if _compat_ok_btn != null: _compat_ok_btn.text = _t("editor.banners.gotIt", "知道了")
	_populate_display_mode_dropdown()
	if _coord_badge_lbl != null: _coord_badge_lbl.text = _t("editor.statusBar.coordBadge", "+Y 朝上")
	_update_tilt_banner_text()
	_update_outlier_banner_text()
	if _overlay != null: _overlay.split_handle_text = _t("editor.banners.splitHandle", "原图 ◀ ▶ 调色")
	if _guide_lbl != null: _guide_lbl.text = _get_tool_guide(active_tool)
	_refresh_counts_and_history()

func _set_status(msg: String) -> void:
	if _status_lbl != null: _status_lbl.text = msg
	status_message.emit(msg)

func _get_ai_status() -> String:
	var info := ai_runtime.get_runtime_info()
	if bool(info.get("sam_loaded", false)):
		var short_m := String(info.get("sam_model_id", "sam21-tiny-fp16"))
		var m_lbl := "SAM 2.1 Tiny" if short_m == "sam21-tiny-fp16" else ("MobileSAM" if short_m == "mobilesam" else "SAM 2.1 Small")
		var prov := "DirectML" if bool(info.get("using_directml", false)) else "CPU"
		return "%s · %s" % [m_lbl, prov]
	if bool(_ai_models_cache.get("sam_ready", false)):
		return "SAM 2.1 · 离线就绪" if _is_zh() else "SAM 2.1 · Ready"
	return "离线色度兜底" if _is_zh() else "Color Fallback"

func _get_cursor_hint(t: String) -> String:
	match t:
		"vertical_align": return "点击底→顶 2 点对齐 +Y" if _is_zh() else "Click 2 pts (bottom->top)"
		"plane_align": return "点击 3 点对齐地面 Y=0" if _is_zh() else "Click 3 plane points"
		"measure": return "点击表面测量 (双击起点闭合)" if _is_zh() else "Click surface (dblclick start to close)"
		"scale_cal": return "点击已知长度两端点" if _is_zh() else "Pick 2 known-distance points"
		_: return ""

func _get_tool_guide(t: String) -> String:
	if _is_zh():
		match t:
			"browse": return "【浏览模式】左键旋转、右键/中键平移、滚轮缩放；双击视口任意高斯点设置旋转中心并弹出 3D 坐标轴（W/E/R 切换）；右键弹出包裹体与快捷菜单。"
			"box": return "【框选】左键拖拽绘制矩形选区（默认替换 · Ctrl 临时加选 · Alt 临时减选 · Ctrl+Alt 交集）；右键拖动旋转视角，中键平移，滚轮缩放。"
			"lasso": return "【套索】左键拖拽绘制自由套索选区（默认替换 · Ctrl 临时加选 · Alt 临时减选）；右键旋转视角，Del 软删除选中点。"
			"ellipse": return "【椭圆】左键拖拽绘制椭圆选区（默认替换 · Ctrl 临时加选 · Alt 临时减选）；右键旋转视角，滚轮缩放。"
			"polygon": return "【多边形】左键依次点击绘制多边形顶点，双击或点击起点/按 Enter 闭合选区，Esc 清空顶点。"
			"brush": return "【画笔选择】按住左键涂抹选择（默认替换 · Ctrl 临时加选 · Alt 临时减选）；按 [ / ] 键或拖动下方滑块调节画笔半径（最大 360px）。"
			"eyedropper": return "【吸管选择】左键点击模型采样目标色并立即按容差选中相近颜色高斯点（默认替换 · Ctrl 临时加选 · Alt 临时减选）；按 1 可临时切换浏览视角。"
			"opacity": return "【透明度选择】调整下方透明度区间，点击 替换/加选/减选/交集 确认；左键可自由旋转视角检查。"
			"size": return "【尺寸选择】按高斯最大轴、平均尺度或长细比筛选超大针状/过小噪点，点击下方布尔按钮确认。"
			"semantic": return "【语义框选】按住 Shift + 鼠标左键拖拽框选物品范围（直接左键自由旋转视角；默认替换 · Ctrl 临时加选 · Alt 临时减选）；支持底部切换 自动/2D/3D 与 2D 穿透深度调节；再按 M 可取消工具。"
			"floater": return "【悬浮点选择】基于三维体素邻域密度检测空中孤立飞点，在下方调整体素尺度与邻域阈值后点击应用。"
			"connected": return "【3D 连通体】左键点击模型任意部位，沿三维空间体素邻域自动洪泛选中整个相连主体（支持下方调节连接半径与布尔运算）。"
			"inpaint": return "【平面补洞】按住 Shift + 鼠标左键拖拽框选空洞范围（直接左键自由旋转视角）；支持 L0 纯色补洞、L1 极速几何与 L2 智能修复；再按 J 可取消工具。"
			"sky_clean": return "【一键清理天空】自动多视角剥离多层天空、云团、楼顶白帽与中远景冲天尖刺/雾球；拖动下方滑块实时预览，切换深夜蓝/日落橙/纯黑/棋盘格底色检视残留，确认后点击「应用清理」（单步原子撤销，Esc 随时取消）。"
			"vertical_align": return "【垂线摆正 (+Y 朝上)】依次点击真实竖直边的下端与上端，点完第 2 点立即平滑摆正至 +Y；支持下方「上下翻转 / 撤销 / 重新点选」。"
			"plane_align": return "【平面摆正 (+Y 朝上)】在要放平的面上依次点击 3 个不共线的点，点完第 3 点立即平滑摆平至 Y=0；支持下方「上下翻转 / 撤销 / 重新点选」。"
			"scale_cal": return "【比例尺校准】在真实模型表面点击 2 个已知距离的点，输入实际长度与单位（m/cm/mm）即可非破坏性校准全局测量比例；不修改底层高斯点。"
			"measure": return "【智能测量笔】左键点选实面测距/折线（≥3 点双击起点或点击底部按钮闭合测面积/堆体）；Backspace 撤销上一测点，再按 T 退出。"
			_: return "按 Esc 退回浏览模式 (1)"
	match t:
		"browse": return "[Browse] Left: Orbit · Right/Mid: Pan · Wheel: Zoom · DblClick: Focus + Gizmo (W/E/R) · Right-Click: Quick Menu"
		"box", "ellipse", "lasso": return "[Selection] Left Drag: Select (Replace · Ctrl +Add · Alt -Sub) · Right Drag: Orbit · Del: Soft Delete"
		"polygon": return "[Polygon] Click: Add Vertex · DblClick / Start / Enter: Close · Esc: Clear"
		"brush": return "[Brush] Left Drag: Paint Select (Ctrl +Add · Alt -Sub) · [ / ]: Radius (6..360px)"
		"eyedropper": return "[Eyedropper] Left Click: Sample color & select matching splats within tolerance (Ctrl +Add · Alt -Sub)"
		"opacity": return "[Opacity Filter] Set Min/Max opacity below and click Replace / Add / Subtract / Intersect"
		"size": return "[Size Filter] Filter oversized spikes or tiny noise by Max / Mean / Aspect Ratio metric"
		"semantic": return "[Semantic] Shift+Left Drag: Box target (Left Drag: free orbit) · Switch Auto / 2D / 3D & 2D depth below"
		"floater": return "[Floater] Detect isolated floating splats by 3D voxel density and neighbor count"
		"connected": return "[3D Connected Body] Left Click any splat to flood-fill the entire spatially connected 3D body"
		"inpaint": return "[Plane Inpaint] Shift+Left Drag: Box hole (Left Drag: free orbit) · L0 Solid / L1 Geometric / L2 LaMa"
		"sky_clean": return "[One-Click Sky Cleanup] Multi-view onion-peeling sky, clouds, roof halos & mid/far vertical spikes · Switch backdrop colors to inspect & Apply (1 atomic Undo step)"
		"vertical_align": return "[Vertical Align] Click bottom then top of a vertical edge to align +Y-up"
		"plane_align": return "[Ground Align] Click 3 non-collinear points on a horizontal surface to level to Y=0"
		"scale_cal": return "[Scale Calibration] Click 2 known points and enter real-world length (m/cm/mm) non-destructively"
		"measure": return "[Smart Measure] Click surface points (2pt dist / 3+pt polyline / dblclick start to close area & 2.5D pile)"
		_: return "Press Esc to return to Browse (1)"

func _exit_tree() -> void:
	Input.set_custom_mouse_cursor(null, Input.CURSOR_HELP)
	SplatAlgorithms.request_cancel()
	if _tool_job_thread != null:
		_tool_job_thread.wait_to_finish()
		_tool_job_thread = null
	for th in _tool_job_orphaned:
		if th != null:
			th.wait_to_finish()
	_tool_job_orphaned.clear()
	if _load_thread != null:
		_load_thread.wait_to_finish()
		_load_thread = null
	if _outlier_scan_thread != null:
		if _outlier_scan_thread.is_started():
			_outlier_scan_thread.wait_to_finish()
		_outlier_scan_thread = null

func _poly_bounds(pts: PackedVector2Array) -> Vector4:
	var mnx := INF; var mny := INF; var mxx := -INF; var mxy := -INF
	for p in pts:
		mnx = minf(mnx, p.x); mny = minf(mny, p.y); mxx = maxf(mxx, p.x); mxy = maxf(mxy, p.y)
	return Vector4(mnx, mny, mxx, mxy)

func _fmt_commas(n: int) -> String:
	var s := str(abs(n))
	var out := ""
	var cnt := 0
	for i in range(s.length() - 1, -1, -1):
		if cnt > 0 and cnt % 3 == 0:
			out = "," + out
		out = s[i] + out
		cnt += 1
	return ("-" + out) if n < 0 else out
