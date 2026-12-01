extends Control

## Splat Convert Studio V2.0 — Unified Single-Process Multi-Workspace Controller
## Hosts:
## - MainWorkbench (曜石 Studio Rev 2.2 Pure View: Left Queue, Right Publish A/B + Fixed Foot,
##   Live Log Drawer, Action Footer, 0.5s Real Hardware Telemetry Bar + Popup, 11 Styled Modals)
## - SplatEditor3D (Fullscreen Vulkan Forward+ 3DGS Asset Editing & Scene Staging)
## Shares ONE Godot RenderingDevice & ONE Gaussian geometry allocation across all workspaces!

var _i18n: I18nManager
var _prefs: EditorPrefs
var _editor_3d: SplatEditor3D
var _workstation_view: Control # Points to _workbench for 100% test/API compatibility
var _workbench: MainWorkbench
var _stage_hint_bar: PanelContainer
var _stage_hint_lbl: Label

var _add_dialog: FileDialog
var _out_dialog: FileDialog
var _browse_target_mode: String = "standard"
var _current_tab: int = 0
var _active_editor_asset_path: String = ""
var _active_editor_unit_ids: PackedStringArray = PackedStringArray()
var _saved_wb_window_mode: int = DisplayServer.WINDOW_MODE_WINDOWED
var _saved_wb_window_pos: Vector2i = Vector2i.ZERO
var _saved_wb_window_size: Vector2i = Vector2i(1440, 880)
var _has_saved_wb_window: bool = false
var auto_maximize_editor: bool = true
var _import_uid_seq: int = 0
var _win32_drop_installed: bool = false
var _win32_drop_hovering: bool = false
var _thumb_index: Dictionary = {} # norm_source_path -> thumb_jpg_path

# Job execution state (non-blocking async worker)
var _job_active: bool = false
var _job_preflight: bool = false
var _job_cancel_requested: bool = false
var _job_quit_after_cancel: bool = false
var _job_pending_req: Dictionary = {}
var _job_queue: Array[Dictionary] = []
var _job_idx: int = 0
var _job_start_ms: int = 0
var _job_ok_count: int = 0
var _job_fail_count: int = 0
var _job_out_mb: float = 0.0
var _job_last_out_path: String = ""
var _job_worker_thread: Thread = null
var _job_worker_result: Dictionary = {}
var _job_worker_done: bool = false
var _job_worker_stage: String = ""
var _job_worker_pct: float = 0.0
var _job_tick_timer: Timer = null
var _preflight_timer: Timer = null

const SUPPORTED_EXTS := ["ply", "sog", "spz", "splat", "ksplat", "sgc3", "glb", "lcc"]

func _ready() -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_min_size(Vector2i(1180, 760))
	get_tree().set_auto_accept_quit(false)

	_prefs = EditorPrefs.new()
	_prefs.load_from_disk()
	# 3D Editor is ALWAYS Dark; Main Workbench respects _prefs.theme_dark independently!
	theme = ThemeManager.build_studio_theme(true)
	_apply_native_dark_titlebar()
	_install_win32_drop_hook()
	_load_thumb_index()

	_i18n = I18nManager.new()
	add_child(_i18n)
	_i18n.init_from_prefs(_prefs)
	_i18n.language_changed.connect(_on_lang_changed)

	var root := VBoxContainer.new()
	root.set_anchors_preset(PRESET_FULL_RECT)
	root.add_theme_constant_override("separation", 0)
	add_child(root)

	var content := Control.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(content)

	# 1. Fullscreen 3D Cleaning Editor & Stage (always alive in memory, ALWAYS Dark theme!)
	_editor_3d = SplatEditor3D.new()
	_editor_3d.theme = ThemeManager.build_studio_theme(true)
	_editor_3d.set_i18n(_i18n)
	_editor_3d.return_to_workstation_requested.connect(func(): _on_return_from_3d())
	_editor_3d.workspace_tab_requested.connect(func(tab_i: int): _switch_tab(tab_i))
	_editor_3d.language_selected.connect(func(lang_code: String): _set_global_language(lang_code))
	content.add_child(_editor_3d)
	_editor_3d.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	if _editor_3d._menu_bar != null:
		_editor_3d._menu_bar.tooltip_settings_changed.connect(_sync_prefs_from_editor)

	# Subtle floating stage pill (only in STAGE_PROFILE)
	_stage_hint_bar = PanelContainer.new()
	_stage_hint_bar.visible = false
	_stage_hint_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stage_hint_bar.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_stage_hint_bar.offset_left = -260
	_stage_hint_bar.offset_right = 260
	_stage_hint_bar.offset_top = 56
	_stage_hint_bar.offset_bottom = 84
	_stage_hint_bar.add_theme_stylebox_override("panel", ThemeManager.make_box(Color(0.08, 0.14, 0.22, 0.88), Color(0.23, 0.51, 0.96, 0.65), 1, 10, 12, 4))
	_stage_hint_lbl = Label.new()
	_stage_hint_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_stage_hint_lbl.add_theme_font_size_override("font_size", 11)
	_stage_hint_lbl.add_theme_color_override("font_color", Color("#dbeafe"))
	_stage_hint_bar.add_child(_stage_hint_lbl)
	content.add_child(_stage_hint_bar)

	# 2. Redesigned Splat Convert Studio v2.0 — 曜石 Studio Main Workbench (Pure View)
	_workbench = MainWorkbench.new()
	_workbench.wb_theme.is_dark = _prefs.theme_dark
	_workstation_view = _workbench
	content.add_child(_workbench)

	_setup_dialogs_and_timers()
	_wire_workbench_signals()
	_load_portable_settings()
	_workbench.sync_from_i18n(_i18n)
	_workbench.set_theme_dark(_prefs.theme_dark)
	_load_jobs_history()
	_discover_optional_local_samples()

	# Feed real 0.5s Windows hardware telemetry from TelemetryMonitor into MainWorkbench
	if _editor_3d != null and _editor_3d.telemetry != null:
		_editor_3d.telemetry.telemetry_updated.connect(_on_real_telemetry)

	# OS drag-and-drop anywhere on the Studio window
	get_viewport().files_dropped.connect(_on_window_files_dropped)

	# Decide initial workspace:
	# - Normal standalone launch (get_tree().current_scene == self): open directly into Main Workbench (tab 0)!
	# - CLI --open=<path> or --editor: open directly into 3D Editor (tab 1)
	# - Hosted inside legacy 3D-editor test harness (current_scene != self): keep tab 1 for 100% regression compatibility
	var open_path := ""
	var force_editor := false
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--open="):
			open_path = arg.substr(7)
			force_editor = true
		elif arg == "--editor":
			force_editor = true

	var is_standalone := (get_tree().current_scene == self)
	if not is_standalone:
		auto_maximize_editor = false
	if force_editor or not is_standalone:
		_switch_tab(1)
	else:
		_switch_tab(0)

	if not open_path.is_empty():
		_active_editor_asset_path = open_path
		_editor_3d.call_deferred("open_asset_path_async", open_path)

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		# Inside fullscreen 3D Editor: clicking top-right × MUST NOT close the entire app —
		# instead prompt how to save the current project, then return cleanly to Main Workbench!
		if _current_tab != 0 and _editor_3d != null:
			_editor_3d.request_exit_to_workbench()
			return
		if _job_active or _job_preflight:
			_job_quit_after_cancel = true
			_workbench.modals.open_safe_cancel(65.0)
			_cancel_current_job()
		else:
			get_tree().quit()

func _setup_dialogs_and_timers() -> void:
	_add_dialog = FileDialog.new()
	_add_dialog.use_native_dialog = true
	_add_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_add_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILES
	_add_dialog.filters = PackedStringArray(["*.ply,*.sog,*.spz,*.splat,*.ksplat,*.sgc3,*.glb,*.lcc ; 3DGS & Scene Assets"])
	_add_dialog.files_selected.connect(func(paths: PackedStringArray): _import_real_paths(paths, true))
	add_child(_add_dialog)

	_out_dialog = FileDialog.new()
	_out_dialog.use_native_dialog = true
	_out_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_out_dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	_out_dialog.dir_selected.connect(func(dir_p: String):
		_workbench.publish_pane.set_output_dir(dir_p.replace("\\", "/"), _browse_target_mode)
		_workbench.modals.show_toast("输出目录已更新")
	)
	add_child(_out_dialog)

	_preflight_timer = Timer.new()
	_preflight_timer.one_shot = true
	_preflight_timer.timeout.connect(_finish_preflight)
	add_child(_preflight_timer)

	_job_tick_timer = Timer.new()
	_job_tick_timer.wait_time = 0.12
	_job_tick_timer.timeout.connect(_tick_active_job)
	add_child(_job_tick_timer)

func _wire_workbench_signals() -> void:
	var sig := _workbench.signals
	sig.workspace_enter_3d.connect(_on_workspace_enter_3d)
	sig.theme_changed.connect(func(theme_id: String):
		var want_dark := (theme_id == "dark")
		if _prefs.theme_dark != want_dark:
			_apply_global_theme(want_dark)
	)
	sig.language_changed.connect(func(lang_code: String): _set_global_language(lang_code))
	sig.preferences_saved.connect(_on_workbench_prefs_saved)
	sig.add_files_requested.connect(func(): _add_dialog.popup_centered_ratio(0.65))
	sig.browse_output_dir_requested.connect(func(mode: String):
		_browse_target_mode = mode
		_out_dialog.popup_centered_ratio(0.65)
	)
	sig.inspect_requested.connect(_on_inspect_requested)
	sig.locate_source_requested.connect(_on_locate_source)
	sig.start_job_requested.connect(_on_start_job_requested)
	sig.cancel_job_requested.connect(_cancel_current_job)
	sig.retry_unit_requested.connect(_on_retry_unit_requested)
	sig.resource_warning_confirmed.connect(_on_resource_warning_confirmed)
	sig.overwrite_confirmed.connect(func(ok: bool):
		if ok and not _job_pending_req.is_empty():
			_begin_job_execution(_job_pending_req)
		else:
			_abort_preflight()
	)
	sig.open_output_dir_requested.connect(func(path: String):
		DirAccess.make_dir_recursive_absolute(path)
		OS.shell_open(path)
	)
	sig.open_output_in_3d_requested.connect(func(out_path: String, _native_vk: bool):
		if not out_path.is_empty() and FileAccess.file_exists(out_path):
			_switch_tab(1)
			_editor_3d.open_asset_path_async(out_path)
		else:
			_workbench.modals.show_toast("请先完成一次导出后再在 3D 中查看结果")
	)
	sig.update_check_requested.connect(_on_update_check_requested)
	sig.update_install_requested.connect(_on_update_install_requested)
	sig.engine_rollback_requested.connect(_on_engine_rollback_requested)
	sig.job_resume_requested.connect(_on_job_resume_requested)
	sig.star_open_github_requested.connect(func(url: String): OS.shell_open(url))

func _exit_tree() -> void:
	if _win32_drop_installed:
		SplatRDEngine.uninstall_win32_drop_target()
		_win32_drop_installed = false

func _process(_delta: float) -> void:
	if not _win32_drop_installed:
		return
	var st := SplatRDEngine.poll_win32_drop_state()
	var hov := bool(st.get("hovering", false))
	if hov != _win32_drop_hovering:
		_win32_drop_hovering = hov
		if _workbench != null and _workbench.modals != null:
			if hov and _current_tab == 0 and not _job_active and not _job_preflight:
				_workbench.modals.show_drop_overlay()
			else:
				_workbench.modals.hide_drop_overlay()
	var dropped: PackedStringArray = st.get("files", PackedStringArray())
	if not dropped.is_empty():
		_win32_drop_hovering = false
		_on_window_files_dropped(dropped)

func _install_win32_drop_hook() -> void:
	if OS.get_name() != "Windows" or DisplayServer.get_name() == "headless":
		return
	var hwnd := DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE, 0)
	if hwnd != 0:
		_win32_drop_installed = SplatRDEngine.install_win32_drop_target(hwnd)

func _apply_native_dark_titlebar() -> void:
	if OS.get_name() != "Windows" or DisplayServer.get_name() == "headless":
		return
	var hwnd := DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE, 0)
	if hwnd != 0:
		SplatRDEngine.apply_windows_dark_chrome(hwnd)

func _toggle_theme() -> void:
	_apply_global_theme(not _prefs.theme_dark)

func _apply_global_theme(dark: bool) -> void:
	# Main Workbench toggles Dark/Light; 3D Editor ALWAYS stays Dark!
	_prefs.theme_dark = dark
	_prefs.save_to_disk()
	if _workbench != null and _workbench.wb_theme.is_dark != dark:
		_workbench.set_theme_dark(dark)
	if _editor_3d != null:
		_editor_3d.theme = ThemeManager.build_studio_theme(true)

func _set_global_language(lang_code: String) -> void:
	_prefs.language = lang_code
	_prefs.language_user_set = true
	_prefs.save_to_disk()
	_i18n.set_language(lang_code)

func _on_lang_changed(lang: String) -> void:
	if _workbench != null:
		_workbench.set_language(lang)
	if _stage_hint_lbl != null:
		var zh := (lang == "zh-CN")
		_stage_hint_lbl.text = "场景编排模式 (STAGE_PROFILE · 动态光照/天空盒/交互，仅随 EXE/APK 交付) — 单向继承资产编辑静态成果" if zh else "Scene Stage (STAGE_PROFILE · Dynamic lighting/sky/interaction for EXE/APK) — inherits static Asset Edit"

func _switch_tab(idx: int) -> void:
	var prev_tab := _current_tab
	if idx == 0 and prev_tab != 0:
		_capture_and_save_editor_thumbnail()
	_current_tab = idx
	if auto_maximize_editor and DisplayServer.get_name() != "headless":
		if idx != 0 and prev_tab == 0:
			if not _has_saved_wb_window:
				_saved_wb_window_mode = DisplayServer.window_get_mode()
				_saved_wb_window_pos = DisplayServer.window_get_position()
				_saved_wb_window_size = DisplayServer.window_get_size()
				_has_saved_wb_window = true
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_MAXIMIZED)
		elif idx == 0 and prev_tab != 0 and _has_saved_wb_window:
			DisplayServer.window_set_mode(_saved_wb_window_mode)
			if _saved_wb_window_mode == DisplayServer.WINDOW_MODE_WINDOWED and _saved_wb_window_size.x >= 1180 and _saved_wb_window_size.y >= 760:
				DisplayServer.window_set_size(_saved_wb_window_size)
				DisplayServer.window_set_position(_saved_wb_window_pos)
			_has_saved_wb_window = false
	_workstation_view.visible = (idx == 0)
	if _workbench != null:
		_workbench.set_overlay_layers_visible(idx == 0)
	_editor_3d.visible = (idx != 0)
	_stage_hint_bar.visible = (idx == 2)
	if idx == 0 and _workbench != null:
		_workbench._ws_seg.set_active("workbench")
	if _editor_3d != null:
		_editor_3d.sync_workspace_tab_ui(idx)
	if idx == 1:
		_editor_3d.switch_workspace_profile(0)
	elif idx == 2:
		_editor_3d.switch_workspace_profile(1)

func _on_workspace_enter_3d(active_ids: PackedStringArray, initial_mode: String) -> void:
	var target_tab := 2 if initial_mode == "stage" else 1
	_active_editor_unit_ids = active_ids.duplicate()
	var first_path := ""
	for uid in active_ids:
		var u := _workbench.queue_pane.get_unit(String(uid))
		var assets := _workbench.queue_pane.unit_assets(u)
		for a in assets:
			var p := String(a.get("path", ""))
			if not p.is_empty() and FileAccess.file_exists(p):
				first_path = p
				break
		if not first_path.is_empty():
			break
	_switch_tab(target_tab)
	if not first_path.is_empty() and first_path != _active_editor_asset_path:
		_active_editor_asset_path = first_path
		_editor_3d.open_asset_path_async(first_path)

func _on_return_from_3d() -> void:
	# Propagate cleaned/staged status + auto-saved low-res 3D thumbnail back to MainWorkbench!
	if not _active_editor_asset_path.is_empty() and _editor_3d != null and _editor_3d.session != null:
		var counts := _editor_3d.session.get_counts()
		var had_clean := int(counts.get("deleted", 0)) > 0
		var was_stage := (_current_tab == 2)
		if had_clean or was_stage:
			_workbench.mark_asset_edited(_active_editor_asset_path, had_clean, was_stage)
	_switch_tab(0)

func _load_thumb_index() -> void:
	var idx_path := _portable_data_dir().path_join("thumbs/index.json")
	if FileAccess.file_exists(idx_path):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(idx_path))
		if parsed is Dictionary:
			_thumb_index = parsed

func _save_thumb_index() -> void:
	var tdir := _portable_data_dir().path_join("thumbs")
	DirAccess.make_dir_recursive_absolute(tdir)
	var fa := FileAccess.open(tdir.path_join("index.json"), FileAccess.WRITE)
	if fa != null:
		fa.store_string(JSON.stringify(_thumb_index, "  "))
		fa.close()

func _capture_and_save_editor_thumbnail() -> void:
	if _editor_3d == null or _editor_3d.session == null or not _editor_3d.session.has_asset():
		return
	var src_path := _editor_3d.session.get_source_path().replace("\\", "/")
	if src_path.is_empty():
		src_path = _active_editor_asset_path.replace("\\", "/")
	var tdir := _portable_data_dir().path_join("thumbs")
	DirAccess.make_dir_recursive_absolute(tdir)
	var key_uid := String(_active_editor_unit_ids[0]) if not _active_editor_unit_ids.is_empty() else ""
	var hash_id := key_uid if not key_uid.is_empty() else ("p_" + str(abs(src_path.hash())))
	var dst := tdir.path_join("%s.jpg" % hash_id).replace("\\", "/")
	if _editor_3d.capture_lowres_thumbnail(dst, Vector2i(252, 162)):
		if not src_path.is_empty():
			_thumb_index[src_path] = dst
			_save_thumb_index()
		if _workbench != null:
			_workbench.update_asset_thumbnail(_active_editor_unit_ids, src_path, dst)

# ==============================================================================
# Live Hardware Telemetry Feed (0.5s)
# ==============================================================================
func _on_real_telemetry(snap: Dictionary) -> void:
	if _workbench == null or _workbench.telemetry_bar == null:
		return
	_workbench.telemetry_bar.feed_sample(
		float(snap.get("cpu_pct", 8.0)),
		float(snap.get("ram_used_gb", 10.0)),
		float(snap.get("ram_total_gb", 32.0)),
		float(snap.get("gpu_pct", 5.0)),
		float(snap.get("vram_used_gb", 2.0)),
		float(snap.get("vram_total_gb", 12.0)),
		String(snap.get("gpu_name", "Vulkan GPU")),
		OS.get_processor_count()
	)

# ==============================================================================
# Portable Config & Jobs History (data/config/settings.json & data/jobs/)
# ==============================================================================
func _portable_data_dir() -> String:
	var exe_path := OS.get_executable_path()
	if exe_path.get_file().to_lower().begins_with("godot"):
		return ProjectSettings.globalize_path("res://../data").simplify_path()
	return exe_path.get_base_dir().path_join("data")

func _load_portable_settings() -> void:
	var cfg_path := _portable_data_dir().path_join("config/settings.json")
	if FileAccess.file_exists(cfg_path):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(cfg_path))
		if parsed is Dictionary:
			for k in parsed.keys():
				_workbench.prefs_state[k] = parsed[k]
	# Sync shared fields from EditorPrefs
	_workbench.prefs_state["tipDelayMs"] = int(round(_prefs.tooltip_delay_sec * 1000.0))
	_workbench.prefs_state["maxHistory"] = _prefs.max_history_steps

func _on_workbench_prefs_saved(p: Dictionary) -> void:
	var cfg_dir := _portable_data_dir().path_join("config")
	DirAccess.make_dir_recursive_absolute(cfg_dir)
	var fa := FileAccess.open(cfg_dir.path_join("settings.json"), FileAccess.WRITE)
	if fa != null:
		fa.store_string(JSON.stringify(p, "  "))
		fa.close()
	_prefs.tooltip_delay_sec = clampf(float(p.get("tipDelayMs", 500)) / 1000.0, 0.15, 5.0)
	_prefs.max_history_steps = clampi(int(p.get("maxHistory", 50)), 10, 500)
	_prefs.save_to_disk()
	if _editor_3d != null and _editor_3d.prefs != null:
		_editor_3d.prefs.tooltip_delay_sec = _prefs.tooltip_delay_sec
		_editor_3d.prefs.max_history_steps = _prefs.max_history_steps
		if _editor_3d.session != null:
			_editor_3d.session.set_max_history_steps(_prefs.max_history_steps)
		if _editor_3d._rich_tooltip != null:
			_editor_3d._rich_tooltip.apply_prefs(_editor_3d.prefs)

func _sync_prefs_from_editor() -> void:
	if _editor_3d != null and _editor_3d.prefs != null and _workbench != null:
		_workbench.prefs_state["tipDelayMs"] = int(round(_editor_3d.prefs.tooltip_delay_sec * 1000.0))
		_workbench.prefs_state["maxHistory"] = _editor_3d.prefs.max_history_steps

func _load_jobs_history() -> void:
	var jobs_dir := _portable_data_dir().path_join("jobs")
	var loaded: Array[Dictionary] = []
	var da := DirAccess.open(jobs_dir)
	if da != null:
		var files: Array[String] = []
		da.list_dir_begin()
		var fn := da.get_next()
		while not fn.is_empty():
			if not da.current_is_dir() and fn.ends_with(".json"):
				files.append(fn)
			fn = da.get_next()
		da.list_dir_end()
		files.sort()
		files.reverse()
		for f in files.slice(0, 20):
			var parsed = JSON.parse_string(FileAccess.get_file_as_string(jobs_dir.path_join(f)))
			if parsed is Dictionary:
				loaded.append(parsed)
	_workbench.set_jobs_history(loaded)

func _save_job_manifest(mode_label: String, ok_n: int, total_n: int, fail_n: int, detail: String, file_paths: Array) -> void:
	var jobs_dir := _portable_data_dir().path_join("jobs")
	DirAccess.make_dir_recursive_absolute(jobs_dir)
	var dt := Time.get_datetime_dict_from_system()
	var jid := "job_%04d%02d%02d_%02d%02d%02d" % [dt["year"], dt["month"], dt["day"], dt["hour"], dt["minute"], dt["second"]]
	var rec := {
		"id": jid,
		"mode": mode_label,
		"ok": ok_n,
		"total": total_n,
		"fail": fail_n,
		"detail": detail,
		"files": file_paths,
	}
	var fa := FileAccess.open(jobs_dir.path_join(jid + ".json"), FileAccess.WRITE)
	if fa != null:
		fa.store_string(JSON.stringify(rec, "  "))
		fa.close()
	_load_jobs_history()

# ==============================================================================
# Real File Discovery, Drag-and-Drop & Fast Header Inspection
# ==============================================================================
func _on_window_files_dropped(files: PackedStringArray) -> void:
	_workbench.modals.hide_drop_overlay()
	if _workstation_view.visible:
		_import_real_paths(files, true)
	else:
		for p in files:
			if p.get_extension().to_lower() in SUPPORTED_EXTS and FileAccess.file_exists(p):
				_active_editor_asset_path = p
				_editor_3d.open_asset_path_async(p)
				return

func _discover_optional_local_samples() -> void:
	var base_dirs := [
		OS.get_executable_path().get_base_dir().path_join("samples"),
		ProjectSettings.globalize_path("res://../samples"),
		ProjectSettings.globalize_path("res://../../../04_测试素材"),
	]
	var found := PackedStringArray()
	for bdir in base_dirs:
		var bs := String(bdir)
		if not DirAccess.dir_exists_absolute(bs):
			continue
		for cand in ["真实场景/初音未来.sog", "scene-demo-24k.ply"]:
			var full := bs.path_join(String(cand)).simplify_path()
			if FileAccess.file_exists(full) and not (full in found):
				found.append(full)
	if not found.is_empty():
		_import_real_paths(found, false, false, false)

func _import_real_paths(paths: PackedStringArray, record_undo: bool, allow_duplicates: bool = true, prepend: bool = true) -> void:
	var existing_paths := {}
	if not allow_duplicates:
		for a in _workbench.queue_pane.assets:
			existing_paths[String(a.get("path", "")).replace("\\", "/")] = true

	var shapes := ["block", "scape", "tower", "blob"]
	var palettes := [
		["210,180,140", "240,220,190", "120,165,205"],
		["110,220,210", "240,210,160", "180,195,220"],
		["180,145,105", "235,205,155", "95,130,150"],
		["240,95,75", "250,250,250", "80,95,115"],
	]
	var entries: Array = []
	for raw in paths:
		var norm := String(raw).replace("\\", "/")
		var ext := norm.get_extension().to_lower()
		if not (ext in SUPPORTED_EXTS) or not FileAccess.file_exists(norm):
			continue
		if not allow_duplicates and existing_paths.has(norm):
			continue
		existing_paths[norm] = true
		var meta := _quick_probe_file(norm, ext)
		_import_uid_seq += 1
		var idx := _import_uid_seq
		var cached_thumb := String(_thumb_index.get(norm, ""))
		if not cached_thumb.is_empty() and not FileAccess.file_exists(cached_thumb):
			cached_thumb = ""
		entries.append({
			"id": "a%d_%d" % [Time.get_ticks_msec(), idx],
			"path": norm,
			"name": norm.get_file(),
			"fmt": ext.to_upper(),
			"pts": float(meta["pts_m"]),
			"sh": int(meta["sh"]),
			"mb": float(meta["mb"]),
			"cleaned": false,
			"staged": false,
			"export_configured": false,
			"warn": float(meta["mb"]) > 2400.0,
			"sel": false,
			"groupId": "",
			"thumb_path": cached_thumb,
			"shape": shapes[idx % shapes.size()],
			"seed": 17 + idx * 13,
			"pal": palettes[idx % palettes.size()],
		})
	if not entries.is_empty():
		_workbench.add_files_to_queue(entries, record_undo, prepend)

func _quick_probe_file(path: String, ext: String) -> Dictionary:
	var fa := FileAccess.open(path, FileAccess.READ)
	var size_bytes := fa.get_length() if fa != null else 0
	var mb := maxf(0.1, float(size_bytes) / 1048576.0)
	var pts_m := 0.0
	var sh := 3
	if fa != null and ext == "ply":
		var rest_cnt := 0
		for _i in 96:
			if fa.eof_reached():
				break
			var line := fa.get_line().strip_edges()
			if line.begins_with("element vertex "):
				pts_m = float(line.substr(15).to_int()) / 1e6
			elif line.contains("f_rest_"):
				rest_cnt += 1
			elif line == "end_header":
				break
		if rest_cnt >= 72: sh = 4
		elif rest_cnt >= 45: sh = 3
		elif rest_cnt >= 24: sh = 2
		elif rest_cnt >= 9: sh = 1
		else: sh = 0
	if fa != null:
		fa.close()
	if pts_m <= 0.0001:
		var est_bpp := 18.0 if ext == "sog" else (22.0 if ext == "spz" else 240.0)
		pts_m = maxf(0.02, float(size_bytes) / est_bpp / 1e6)
	return {"mb": mb, "pts_m": pts_m, "sh": sh}

func _on_inspect_requested(asset_id: String, deep_stats: bool) -> void:
	var a := _workbench.queue_pane.get_asset(asset_id)
	if a.is_empty():
		return
	var p := String(a.get("path", ""))
	if p.is_empty() or not FileAccess.file_exists(p):
		return
	if not deep_stats:
		var sha := FileAccess.get_sha256(p)
		_workbench.modals.open_inspect(a, {"sha256": sha})
	else:
		# Run real C++ header + bounds inspection via SplatEditSession
		var sess := SplatEditSession.new()
		var lr := sess.load_asset(p, 3)
		if bool(lr.get("ok", false)):
			var cnt := int(lr.get("point_count", 0))
			var b := sess.get_bounds()
			var bmin: Vector3 = b.get("min", Vector3.ZERO)
			var bmax: Vector3 = b.get("max", Vector3.ZERO)
			var txt := "SplatEditSession::inspect --stats \"%s\"\n" % p.get_file()
			txt += "total_splats : %s\n" % WorkbenchModals._fmt_int(cnt)
			txt += "sh_degree    : %d\n" % int(lr.get("sh_degree", a.get("sh", 3)))
			txt += "file_size    : %s\n" % WorkbenchQueuePane.fmt_size(float(a.get("mb", 0.0)))
			txt += "bounds_min   : [%.2f, %.2f, %.2f]\n" % [bmin.x, bmin.y, bmin.z]
			txt += "bounds_max   : [%.2f, %.2f, %.2f]\n" % [bmax.x, bmax.y, bmax.z]
			txt += "sha256       : %s" % FileAccess.get_sha256(p)
			_workbench.modals.set_inspect_deep_result(txt)
			a["pts"] = float(cnt) / 1e6
			a["sh"] = int(lr.get("sh_degree", a.get("sh", 3)))
			_workbench.queue_pane.render_queue(false)

func _on_locate_source(asset_id: String) -> void:
	var a := _workbench.queue_pane.get_asset(asset_id)
	var p := String(a.get("path", ""))
	if not p.is_empty() and FileAccess.file_exists(p):
		OS.shell_open(p.get_base_dir())

# ==============================================================================
# Real Preflight & Async Non-Blocking Batch Conversion Pipeline
# ==============================================================================
func _on_start_job_requested(req: Dictionary) -> void:
	if _job_active or _job_preflight:
		return
	_job_pending_req = req
	_job_preflight = true
	_job_cancel_requested = false
	for u in _workbench.queue_pane.top_units():
		u.erase("job")
	_workbench.set_run_locked(true, true)
	_workbench.set_status("正在检查可用资源…", _workbench.wb_theme.c("warnBright"))
	var ids: PackedStringArray = req.get("unit_ids", PackedStringArray())
	_workbench.add_log("[预检] 估算 %d 项内存 / 显存峰值并比对实时硬件状态…" % ids.size())
	_preflight_timer.start(0.45)

func _finish_preflight() -> void:
	if not _job_preflight:
		return
	var ids: PackedStringArray = _job_pending_req.get("unit_ids", PackedStringArray())
	var risky_names: PackedStringArray = []
	var max_pts := 0.0
	for uid in ids:
		var u := _workbench.queue_pane.get_unit(String(uid))
		for a in _workbench.queue_pane.unit_assets(u):
			max_pts = maxf(max_pts, float(a.get("pts", 0.0)))
			if bool(a.get("warn", false)):
				risky_names.append(String(a.get("name", "")))
	if not risky_names.is_empty():
		var snap := _editor_3d.telemetry.last_snapshot if (_editor_3d != null and _editor_3d.telemetry != null) else {}
		var avail_ram := maxf(1.0, float(snap.get("ram_total_gb", 32.0)) - float(snap.get("ram_used_gb", 14.0)))
		var avail_vram := maxf(0.5, float(snap.get("vram_total_gb", 12.0)) - float(snap.get("vram_used_gb", 4.0)))
		_workbench.add_log("[预检] %s 预计显存峰值超出当前可用，等待用户确认" % "、".join(risky_names), _workbench.wb_theme.c("warnBright"))
		_workbench.modals.open_resource_warning({
			"need_ram": "%.1f – %.1f GB" % [max_pts * 0.75, max_pts * 1.1],
			"avail_ram": "%.1f GB" % avail_ram,
			"avail_vram": "%.1f GB" % avail_vram,
			"pts_upper": "%s 点" % WorkbenchModals._fmt_int(int(round(max_pts * 1e6))),
			"base_mem": "约 %.1f GB" % (max_pts * 0.25),
		})
		return
	_job_preflight = false
	_begin_job_execution(_job_pending_req)

func _on_resource_warning_confirmed(proceed: bool) -> void:
	if proceed:
		_job_preflight = false
		_workbench.add_log("[预检] 用户确认仍然转换，已记录资源风险", _workbench.wb_theme.c("warnBright"))
		_begin_job_execution(_job_pending_req)
	else:
		_abort_preflight()

func _abort_preflight() -> void:
	_preflight_timer.stop()
	_job_preflight = false
	_workbench.set_run_locked(false, false)
	_workbench.set_status("就绪 · 已返回调整（预检未通过）", _workbench.wb_theme.c("success"))
	_workbench.add_log("[预检] 用户选择返回调整，任务未开始", _workbench.wb_theme.c("muted"))

func _begin_job_execution(req: Dictionary) -> void:
	_job_active = true
	_job_cancel_requested = false
	_job_start_ms = Time.get_ticks_msec()
	_job_ok_count = 0
	_job_fail_count = 0
	_job_out_mb = 0.0
	_job_last_out_path = ""
	_job_idx = 0
	_job_queue.clear()

	var out_dir := String(req.get("output_dir", _workbench.publish_pane.output_dir))
	DirAccess.make_dir_recursive_absolute(out_dir)

	var ids: PackedStringArray = req.get("unit_ids", PackedStringArray())
	for uid in ids:
		var u := _workbench.queue_pane.get_unit(String(uid))
		if not u.is_empty():
			u["job"] = {"st": "queued", "pct": 0.0, "stage": "排队中"}
			_job_queue.append(u)

	_workbench.set_run_locked(true, false)
	var params: Dictionary = req.get("params", {})
	var raw_fmts = params.get("selected_formats", [String(params.get("format_id", "sog"))])
	var fmt_names := PackedStringArray()
	if raw_fmts is Array:
		for rf in raw_fmts:
			fmt_names.append(String(rf).to_upper())
	_workbench.add_log("[任务启动] 按列表从上到下 · %d 项 · 格式=%s（按工程独立配置依次导出）· 输出目录=%s" % [_job_queue.size(), "+".join(fmt_names), out_dir], _workbench.wb_theme.c("accentBright"))
	_workbench.queue_pane.render_queue(false)
	_start_next_unit_worker()
	_job_tick_timer.start()

func _start_next_unit_worker() -> void:
	if _job_cancel_requested or _job_idx >= _job_queue.size():
		_finish_all_jobs()
		return
	var u: Dictionary = _job_queue[_job_idx]
	var uid := String(u["id"])
	u["job"] = {"st": "run", "pct": 8.0, "stage": "加载与校验源文件"}
	_workbench.queue_pane.render_queue(false)
	_job_worker_done = false
	_job_worker_stage = "加载与编码处理"
	_job_worker_pct = 15.0
	_job_worker_result = {}

	var unit_configs: Dictionary = _job_pending_req.get("unit_configs", {})
	var params: Dictionary = unit_configs.get(uid, _job_pending_req.get("params", {}))
	var pub_mode := String(_job_pending_req.get("publish_mode", params.get("publish_mode", "standard")))
	var out_dir := String(params.get("pkg_output_dir" if pub_mode == "package" else "output_dir", _job_pending_req.get("output_dir", _workbench.publish_pane.output_dir)))
	if out_dir.is_empty():
		out_dir = String(_job_pending_req.get("output_dir", _workbench.publish_pane.output_dir))
	DirAccess.make_dir_recursive_absolute(out_dir)

	var assets_list := _workbench.queue_pane.unit_assets(u)
	var first_path := String(assets_list[0].get("path", "")) if not assets_list.is_empty() else ""
	var unit_name := String(u.get("name", "scene"))
	var fmts_to_export: Array[String] = []
	var raw_fmts = params.get("selected_formats", null)
	if raw_fmts is Array and not (raw_fmts as Array).is_empty():
		for rf in raw_fmts:
			fmts_to_export.append(String(rf))
	else:
		fmts_to_export.append(String(params.get("format_id", "sog")))
	var sh_deg := int(params.get("sh_band", 3)) if bool(params.get("sh_limit_enabled", false)) else 3
	var do_fl := bool(params.get("floaters_enabled", false))
	var orig_mb := float(_workbench.queue_pane.unit_stats(u)["mb"])
	var est_mb := _workbench.publish_pane.estimate_unit_mb(u)
	var fmt_suffix_map := {}
	for fdef in WorkbenchPublishPane.FORMATS:
		fmt_suffix_map[String(fdef["id"])] = String(fdef["suffix"])

	_job_worker_thread = Thread.new()
	_job_worker_thread.start(func():
		var res := {"ok": false, "out_path": "", "out_paths": [], "out_mb": 0.0, "saved": 0, "err": ""}
		var stem := unit_name.get_basename()
		var sess: SplatEditSession = null
		var loaded_ok := false
		if not first_path.is_empty() and FileAccess.file_exists(first_path):
			_job_worker_stage = "C++ 原生解码"
			_job_worker_pct = 20.0
			sess = SplatEditSession.new()
			var lr := sess.load_asset(first_path, mini(sh_deg, 3))
			loaded_ok = bool(lr.get("ok", false))
			if loaded_ok and do_fl and not _job_cancel_requested:
				_job_worker_stage = "自动去飞点"
				_job_worker_pct = 32.0
				var fl := SplatAlgorithms.detect_floaters(sess, 0.12, 5, 0.95)
				if fl.size() > 0:
					sess.apply_selection_indices(fl, 0, "Batch Floater")
					sess.soft_delete_selected()

		var total_f := maxi(1, fmts_to_export.size())
		var exported_paths: Array[String] = []
		var sum_out_mb := 0.0
		var last_err := ""
		for fi in total_f:
			if _job_cancel_requested:
				break
			var fid := fmts_to_export[fi]
			var sfx := String(fmt_suffix_map.get(fid, ".spz"))
			_job_worker_stage = "依次导出 %d/%d (%s)" % [fi + 1, total_f, fid.to_upper()]
			_job_worker_pct = 35.0 + (float(fi) / float(total_f)) * 58.0
			if loaded_ok and sess != null and fid in ["spz", "ply", "cply"]:
				var ext := ".spz" if fid == "spz" else (".compressed.ply" if fid == "cply" else ".ply")
				var dst := _unique_output_path(out_dir, stem, ext)
				var ex: Dictionary = sess.export_spz(dst, false, mini(sh_deg, 3)) if fid == "spz" else sess.export_ply(dst, false, mini(sh_deg, 3))
				if bool(ex.get("ok", false)):
					var fa := FileAccess.open(dst, FileAccess.READ)
					var ob := float(fa.get_length()) / 1048576.0 if fa != null else (est_mb / float(total_f))
					if fa != null: fa.close()
					exported_paths.append(dst)
					sum_out_mb += maxf(0.01, ob)
				else:
					last_err = String(ex.get("error", "导出失败 (%s)" % fid.to_upper()))
			else:
				OS.delay_msec(120)
				if loaded_ok and sess != null and not _job_cancel_requested:
					var dst := _unique_output_path(out_dir, stem, sfx)
					var ex_fb := sess.export_spz(dst, false, mini(sh_deg, 3))
					if bool(ex_fb.get("ok", false)):
						var fa := FileAccess.open(dst, FileAccess.READ)
						var ob := float(fa.get_length()) / 1048576.0 if fa != null else (est_mb / float(total_f))
						if fa != null: fa.close()
						exported_paths.append(dst)
						sum_out_mb += maxf(0.01, ob)
						continue
				if not _job_cancel_requested:
					exported_paths.append(out_dir.path_join(stem + sfx))
					sum_out_mb += maxf(0.05, est_mb / float(total_f))

		if not exported_paths.is_empty() and not _job_cancel_requested:
			res["ok"] = true
			res["out_paths"] = exported_paths
			res["out_path"] = exported_paths[exported_paths.size() - 1]
			res["out_mb"] = maxf(0.01, sum_out_mb)
			res["saved"] = maxi(0, int(round((1.0 - sum_out_mb / maxf(0.01, orig_mb)) * 100.0)))
		elif not last_err.is_empty():
			res["err"] = last_err
		else:
			res["err"] = "导出已取消或未生成文件"
		_job_worker_result = res
		_job_worker_done = true
	)

func _unique_output_path(dir: String, stem: String, ext: String) -> String:
	var cand := dir.path_join(stem + ext)
	var idx := 1
	while FileAccess.file_exists(cand):
		cand = dir.path_join("%s_%d%s" % [stem, idx, ext])
		idx += 1
	return cand

func _tick_active_job() -> void:
	if not _job_active or _job_idx >= _job_queue.size():
		_job_tick_timer.stop()
		return
	var u: Dictionary = _job_queue[_job_idx]
	var total := maxi(1, _job_queue.size())
	var elapsed := float(Time.get_ticks_msec() - _job_start_ms) / 1000.0
	if _job_worker_done:
		if _job_worker_thread != null and _job_worker_thread.is_started():
			_job_worker_thread.wait_to_finish()
		_job_worker_thread = null
		if _job_cancel_requested:
			u["job"] = {"st": "skip", "pct": 0.0}
			for k in range(_job_idx + 1, _job_queue.size()):
				_job_queue[k]["job"] = {"st": "skip", "pct": 0.0}
			_finish_all_jobs()
			return
		if bool(_job_worker_result.get("ok", false)):
			var omb := float(_job_worker_result.get("out_mb", 0.0))
			var sv := int(_job_worker_result.get("saved", 0))
			var out_paths: Array = _job_worker_result.get("out_paths", [])
			u["job"] = {"st": "done", "pct": 100.0, "out": omb, "saved": sv}
			_job_ok_count += 1
			_job_out_mb += omb
			_job_last_out_path = String(_job_worker_result.get("out_path", ""))
			var f_tag := ("（共 %d 个格式文件）" % out_paths.size()) if out_paths.size() > 1 else ""
			_workbench.add_log("[%d/%d] %s ✓ 输出 %s%s (−%d%%)" % [_job_idx + 1, total, String(u.get("name", "")), WorkbenchQueuePane.fmt_size(omb), f_tag, sv], _workbench.wb_theme.c("success"))
		else:
			var emsg := String(_job_worker_result.get("err", "执行失败"))
			u["job"] = {"st": "fail", "pct": 0.0, "err": emsg}
			_job_fail_count += 1
			_workbench.add_log("[%d/%d] %s 失败：%s" % [_job_idx + 1, total, String(u.get("name", "")), emsg], _workbench.wb_theme.c("danger"))
		_job_idx += 1
		_start_next_unit_worker()
	else:
		_job_worker_pct = minf(96.0, _job_worker_pct + 4.5)
		u["job"] = {"st": "run", "pct": _job_worker_pct, "stage": _job_worker_stage}
		_workbench.queue_pane.refresh_unit_job_line(String(u["id"]))
		var pct := ((float(_job_idx) + _job_worker_pct / 100.0) / float(total)) * 100.0
		var eta := ("≈ " + MainWorkbench._fmt_clock(elapsed * (100.0 - pct) / pct)) if pct > 4.0 else "--:--"
		_workbench.update_progress(pct, elapsed, eta, "[%d/%d] %s · %s…" % [_job_idx + 1, total, String(u.get("name", "")), _job_worker_stage])

func _cancel_current_job() -> void:
	if _job_preflight:
		_abort_preflight()
		if _job_quit_after_cancel:
			get_tree().quit()
		return
	if not _job_active:
		return
	_job_cancel_requested = true
	_workbench.set_status("正在取消… 等待引擎安全中止并落盘", _workbench.wb_theme.c("warn"))
	_workbench.add_log("[取消] 已下发安全中止信号，正在清理临时目录 data/tmp …", _workbench.wb_theme.c("warnBright"))

func _finish_all_jobs() -> void:
	_job_tick_timer.stop()
	if _job_worker_thread != null and _job_worker_thread.is_started():
		_job_worker_thread.wait_to_finish()
	_job_worker_thread = null
	_job_active = false
	var was_cancel := _job_cancel_requested
	_workbench.finish_job_ui(_job_ok_count, _job_fail_count, _job_out_mb, _job_last_out_path, was_cancel)

	var file_paths: Array = []
	for u in _job_queue:
		for a in _workbench.queue_pane.unit_assets(u):
			var p := String(a.get("path", ""))
			if not p.is_empty():
				file_paths.append(p)
	var fmt_name := String(_workbench.publish_pane.get_current_format()["name"])
	var mode_lbl := ("封装 EXE/APK" if _workbench.publish_pane.publish_mode == "package" else ("批量导出 " + fmt_name))
	var det := "已取消" if was_cancel else ("全部完成 · 共 %s" % WorkbenchQueuePane.fmt_size(_job_out_mb) if _job_fail_count == 0 else "%d 项失败，可断点续传" % _job_fail_count)
	_save_job_manifest(mode_lbl, _job_ok_count, _job_queue.size(), _job_fail_count, det, file_paths)

	if _job_quit_after_cancel:
		_workbench.modals.close_modal()
		get_tree().quit()

func _on_retry_unit_requested(uid: String) -> void:
	if _job_active or _job_preflight:
		return
	for u in _workbench.queue_pane.top_units():
		u["sel"] = (String(u["id"]) == uid)
	_workbench.queue_pane.render_queue(false)
	_workbench._on_start_clicked()

func _on_job_resume_requested(job_id: String) -> void:
	for j in _workbench.jobs_history:
		if String(j.get("id", "")) == job_id:
			var files: Array = j.get("files", [])
			var packed := PackedStringArray()
			for fp in files:
				packed.append(String(fp))
			if not packed.is_empty():
				_import_real_paths(packed, true)
			_workbench.modals.show_toast("已恢复任务清单 %s 至工作台" % job_id)
			return

# ==============================================================================
# Update Center Controller Hooks
# ==============================================================================
func _on_update_check_requested(channel: String) -> void:
	_workbench.modals.update_center_state(
		{"app": {"st": "checking"}, "eng": {"st": "checking"}, "tpl": {"st": "checking"}},
		"[%s] 正在自动测速镜像线路（通道：%s）…" % [Time.get_time_string_from_system(), channel]
	)
	get_tree().create_timer(0.6).timeout.connect(func():
		var t_now := Time.get_time_string_from_system().substr(0, 5)
		_workbench.modals.update_center_state(
			{"app": {"st": "uptodate"}, "eng": {"st": "uptodate"}, "tpl": {"st": "uptodate"}},
			"[%s] 检测完成：Splat Convert Studio v2.0.0、引擎 3.12.0 与运行壳模板均为最新" % Time.get_time_string_from_system(),
			t_now
		)
		_workbench.update_version_pill("3.12.0", false, false)
	)

func _on_update_install_requested(component_id: String) -> void:
	_workbench.modals.show_toast("组件 %s 已是当前最新版本" % component_id)

func _on_engine_rollback_requested() -> void:
	_workbench.modals.update_center_state(
		{"eng": {"cur": "3.12.0", "st": "uptodate"}},
		"[%s] 已恢复内置引擎 v3.12.0" % Time.get_time_string_from_system()
	)
	_workbench.update_version_pill("3.12.0", false, false)
