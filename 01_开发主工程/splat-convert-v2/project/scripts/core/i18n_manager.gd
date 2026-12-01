class_name I18nManager
extends Node

## Runtime multi-language i18n loader compatible with V1.9 locales/*.json (1,800+ keys)
## - zh-CN single source of truth & mandatory fallback
## - Auto-discovers res://locales/*.json AND external data/locales/*.json beside executable
## - First-launch OS system locale auto-detection + persistent preference support
## - Instant zero-restart hot switching + {var} interpolation

signal language_changed(lang_code: String)

const BUILTIN_LABELS := {
	"zh-CN": "简体中文",
	"en-US": "English",
	"ja-JP": "日本語",
	"ko-KR": "한국어",
	"de-DE": "Deutsch",
	"fr-FR": "Français",
	"es-ES": "Español",
}

const DEFAULT_ORDER := ["zh-CN", "en-US", "ja-JP", "ko-KR", "de-DE", "fr-FR", "es-ES"]

var current_lang: String = "zh-CN"
var _fallback_dict: Dictionary = {}
var _active_dict: Dictionary = {}
var _cache: Dictionary = {}
var _discovered_languages: Array[Dictionary] = []

func _ready() -> void:
	_discover_locales()
	_fallback_dict = _load_locale_file("zh-CN")
	_active_dict = _fallback_dict

func init_from_prefs(prefs: EditorPrefs) -> void:
	_discover_locales()
	if _fallback_dict.is_empty():
		_fallback_dict = _load_locale_file("zh-CN")
	var target := ""
	if prefs != null and prefs.language_user_set and not prefs.language.is_empty():
		target = prefs.language
	else:
		target = detect_system_locale()
		if prefs != null:
			prefs.language = target
			prefs.save_to_disk()
	if not set_language(target):
		set_language("zh-CN")

func detect_system_locale() -> String:
	var sys := OS.get_locale().replace("_", "-").to_lower()
	for entry in get_supported_languages():
		var code: String = String(entry["code"])
		if code.to_lower() == sys:
			return code
	var prefix := sys.split("-")[0]
	for entry in get_supported_languages():
		var code: String = String(entry["code"])
		if code.to_lower().begins_with(prefix + "-") or code.to_lower() == prefix:
			return code
	return "zh-CN"

func set_language(lang_code: String) -> bool:
	var loaded := _load_locale_file(lang_code)
	if loaded.is_empty():
		return false
	current_lang = lang_code
	_active_dict = loaded
	language_changed.emit(current_lang)
	return true

func get_supported_languages() -> Array[Dictionary]:
	if _discovered_languages.is_empty():
		_discover_locales()
	return _discovered_languages

func t(key: String, vars: Dictionary = {}, fallback_text: String = "") -> String:
	var val := _lookup(_active_dict, key)
	if val.is_empty():
		val = _lookup(_fallback_dict, key)
	if val.is_empty():
		val = fallback_text if not fallback_text.is_empty() else key
	if not vars.is_empty():
		for k in vars.keys():
			val = val.replace("{" + str(k) + "}", str(vars[k]))
	return val

func _discover_locales() -> void:
	var found := {}
	for code in DEFAULT_ORDER:
		if FileAccess.file_exists("res://locales/%s.json" % code):
			found[code] = BUILTIN_LABELS.get(code, code)
	for dir_path in _locale_search_dirs():
		var da := DirAccess.open(dir_path)
		if da == null:
			continue
		da.list_dir_begin()
		var fname := da.get_next()
		while not fname.is_empty():
			if not da.current_is_dir() and fname.ends_with(".json"):
				var code := fname.get_basename()
				if not found.has(code):
					var lbl := String(BUILTIN_LABELS.get(code, code))
					var parsed := _read_json_file(dir_path.path_join(fname))
					if parsed.has("_meta") and parsed["_meta"] is Dictionary:
						lbl = String(parsed["_meta"].get("nativeName", lbl))
					found[code] = lbl
			fname = da.get_next()
		da.list_dir_end()
	_discovered_languages.clear()
	for code in DEFAULT_ORDER:
		if found.has(code):
			_discovered_languages.append({"code": code, "label": String(found[code])})
	var extras: Array = []
	for code in found.keys():
		if not (code in DEFAULT_ORDER):
			extras.append(code)
	extras.sort()
	for code in extras:
		_discovered_languages.append({"code": String(code), "label": String(found[code])})

func _locale_search_dirs() -> PackedStringArray:
	var dirs := PackedStringArray()
	var exe_dir := OS.get_executable_path().get_base_dir()
	if not exe_dir.is_empty():
		dirs.append(exe_dir.path_join("data/locales"))
		dirs.append(exe_dir.get_base_dir().path_join("data/locales"))
		dirs.append(exe_dir.path_join("locales"))
	dirs.append("res://locales")
	return dirs

func _lookup(root: Dictionary, dotted_key: String) -> String:
	if root.is_empty():
		return ""
	var parts := dotted_key.split(".")
	var cur: Variant = root
	for p in parts:
		if cur is Dictionary and cur.has(p):
			cur = cur[p]
		else:
			return ""
	return str(cur) if (cur is String) else ""

func _load_locale_file(lang_code: String) -> Dictionary:
	if _cache.has(lang_code):
		return _cache[lang_code]
	for dir_path in _locale_search_dirs():
		var path := dir_path.path_join("%s.json" % lang_code)
		if FileAccess.file_exists(path):
			var parsed := _read_json_file(path)
			if not parsed.is_empty():
				_cache[lang_code] = parsed
				return parsed
	return {}

func _read_json_file(path: String) -> Dictionary:
	var txt := FileAccess.get_file_as_string(path)
	if txt.is_empty():
		return {}
	if txt.length() > 0 and txt.unicode_at(0) == 0xFEFF:
		txt = txt.substr(1)
	var parsed = JSON.parse_string(txt)
	return parsed if (parsed is Dictionary) else {}
