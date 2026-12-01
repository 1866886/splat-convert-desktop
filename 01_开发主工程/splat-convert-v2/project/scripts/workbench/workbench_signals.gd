class_name MainWorkbenchSignals
extends Node

## Formal Signal Contract between the Splat Convert Studio v2.0 Main Workbench View Layer
## and the C++ / Godot 4 Backend Controller (main_app.gd).
## Pure view layer emits these signals; outer controller executes real IO, 3D handoff, and engine work.

# ---- 1. Workspace Navigation & Global Preferences ----
signal workspace_enter_3d(active_ids: PackedStringArray, initial_mode: String) # "clean" | "stage" | "auto"
signal theme_changed(theme_id: String) # "dark" | "light"
signal language_changed(lang_code: String) # "zh-CN"|"en-US"|"ja-JP"|"ko-KR"|"de-DE"|"fr-FR"|"es-ES"
signal preferences_saved(prefs: Dictionary)

# ---- 2. Asset & Multi-Model Project Queue ----
signal files_dropped(paths: PackedStringArray)
signal add_files_requested()
signal assets_removed(unit_ids: PackedStringArray)
signal queue_order_changed(new_order: Array, groups: Dictionary)
signal project_created(project_id: String, name: String, member_ids: PackedStringArray, open_3d: bool)
signal project_dissolved(project_id: String)
signal project_renamed(project_id: String, new_name: String)
signal inspect_requested(asset_id: String, deep_stats: bool)
signal locate_source_requested(asset_id: String)

# ---- 3. Export / Packaging Execution Lifecycle ----
signal start_job_requested(request: Dictionary)
signal cancel_job_requested()
signal retry_unit_requested(unit_id: String)
signal resource_warning_confirmed(proceed: bool)
signal overwrite_confirmed(proceed: bool)
signal open_output_dir_requested(path: String)
signal browse_output_dir_requested(publish_mode: String)
signal open_output_in_3d_requested(output_path: String, native_vulkan: bool)

# ---- 4. Update Center, Jobs Recovery & Licenses ----
signal update_check_requested(channel: String)
signal update_install_requested(component_id: String) # "app" | "eng" | "tpl" | "all"
signal engine_rollback_requested()
signal job_resume_requested(job_id: String)
signal star_open_github_requested(url: String)
signal safe_close_confirmed()
