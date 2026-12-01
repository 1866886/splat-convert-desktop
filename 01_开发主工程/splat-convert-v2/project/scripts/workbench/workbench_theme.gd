class_name WorkbenchTheme
extends RefCounted

## Splat Convert Studio v2.0 — 曜石 Studio (Obsidian Dark & Alabaster Light) Design Token Engine.
## Strictly mirrors tokens/design-tokens.json:
## - ZERO large-area frosted-glass blur on Main Workbench panels (solid layered StyleBoxFlat + 1px borders)
## - Strict typography separation: CJK-safe sans UI font vs tabular monospace strictly for numbers/paths/CLI flags
## - Pure-white 24x24 linear SVGs rasterized cleanly at 2x HiDPI via Image.load_svg_from_string() and tinted dynamically

const DARK := {
	"bg": Color("#0D0F13"),
	"topBarBg": Color("#090B0E"),
	"panelBg": Color("#14171D"),
	"cardBg": Color("#191D25"),
	"subCardBg": Color("#12151B"),
	"inputBg": Color("#101318"),
	"logBg": Color("#0B0D11"),
	"modalScrim": Color(0.0, 0.0, 0.0, 0.66),
	"hoverBg": Color("#1F242E"),
	"pressedBg": Color("#161A22"),
	"disabledBg": Color("#12151A"),
	"border": Color("#222731"),
	"borderStrong": Color("#313846"),
	"borderHover": Color("#424C5E"),
	"divider": Color("#1D212A"),
	"ink": Color("#EEF1F6"),
	"text2": Color("#C2C9D6"),
	"muted": Color("#838D9F"),
	"disabledText": Color("#555E6E"),
	"accent": Color("#14B8A6"),
	"accentHover": Color("#2DD4BF"),
	"accentBright": Color("#5EEAD4"),
	"accentPressed": Color("#0D9488"),
	"accentSoft": Color("#12302F"),
	"accentSoftHover": Color("#173D3B"),
	"accentBorder": Color("#296B65"),
	"accentText": Color("#031F1C"),
	"stage": Color("#A78BFA"),
	"stageSoft": Color("#241C3A"),
	"stageBorder": Color("#4C3B7A"),
	"success": Color("#22C55E"),
	"successSoft": Color("#112E1E"),
	"successBorder": Color("#24663F"),
	"info": Color("#38BDF8"),
	"infoSoft": Color("#102738"),
	"infoBorder": Color("#255F82"),
	"warn": Color("#F59E0B"),
	"warnBright": Color("#FBBF24"),
	"warnSoft": Color("#332510"),
	"warnBorder": Color("#785317"),
	"danger": Color("#F87171"),
	"dangerSoft": Color("#3B1A1D"),
	"dangerBorder": Color("#7F2D33"),
	"chartIdle": Color("#38BDF8"),
	"chartActive": Color("#FB923C"),
	"chartGrid": Color("#252B36"),
	"shadowPop": Color(0.0, 0.0, 0.0, 0.55),
	"shadowMod": Color(0.0, 0.0, 0.0, 0.68),
	"stackShell": Color("#8B5CF6"),
	"stackRes": Color("#F472B6"),
}

const LIGHT := {
	"bg": Color("#F1F4F8"),
	"topBarBg": Color("#E8EDF4"),
	"panelBg": Color("#FFFFFF"),
	"cardBg": Color("#F8FAFC"),
	"subCardBg": Color("#F1F5F9"),
	"inputBg": Color("#FFFFFF"),
	"logBg": Color("#F8FAFC"),
	"modalScrim": Color(0.0588, 0.0902, 0.1647, 0.42),
	"hoverBg": Color("#EEF2F7"),
	"pressedBg": Color("#E2E8F0"),
	"disabledBg": Color("#F1F5F9"),
	"border": Color("#DCE3EE"),
	"borderStrong": Color("#C2CDDC"),
	"borderHover": Color("#94A3B8"),
	"divider": Color("#E5EAF2"),
	"ink": Color("#0F172A"),
	"text2": Color("#475569"),
	"muted": Color("#64748B"),
	"disabledText": Color("#94A3B8"),
	"accent": Color("#0D9488"),
	"accentHover": Color("#0F766E"),
	"accentBright": Color("#0F766E"),
	"accentPressed": Color("#115E59"),
	"accentSoft": Color("#E6F6F4"),
	"accentSoftHover": Color("#D2EFEA"),
	"accentBorder": Color("#8ED4CC"),
	"accentText": Color("#FFFFFF"),
	"stage": Color("#7C3AED"),
	"stageSoft": Color("#F3EEFF"),
	"stageBorder": Color("#C4B5FD"),
	"success": Color("#16A34A"),
	"successSoft": Color("#ECFDF3"),
	"successBorder": Color("#86EFAC"),
	"info": Color("#0284C7"),
	"infoSoft": Color("#E0F2FE"),
	"infoBorder": Color("#7DD3FC"),
	"warn": Color("#D97706"),
	"warnBright": Color("#B45309"),
	"warnSoft": Color("#FEF3C7"),
	"warnBorder": Color("#FCD34D"),
	"danger": Color("#DC2626"),
	"dangerSoft": Color("#FEE2E2"),
	"dangerBorder": Color("#FCA5A5"),
	"chartIdle": Color("#0284C7"),
	"chartActive": Color("#EA580C"),
	"chartGrid": Color("#E2E8F0"),
	"shadowPop": Color(0.0588, 0.0902, 0.1647, 0.15),
	"shadowMod": Color(0.0588, 0.0902, 0.1647, 0.22),
	"stackShell": Color("#8B5CF6"),
	"stackRes": Color("#EC4899"),
}

const R_PANEL := 14
const R_CARD := 12
const R_DRAWER := 10
const R_MEMBER := 9
const R_CONTROL := 8
const R_SMALL := 7
const R_BADGE := 6
const R_CHECK := 4
const R_PILL := 999

var is_dark: bool = true
static var _svg_cache: Dictionary = {}
static var _svg_bundle: Dictionary = {}
static var _svg_bundle_loaded: bool = false
static var _thumb_cache: Dictionary = {}
static var _sans_font: SystemFont = null
static var _mono_font: SystemFont = null

func c(key: String) -> Color:
	var pal: Dictionary = DARK if is_dark else LIGHT
	return pal.get(key, Color.MAGENTA)

static func get_sans_font() -> Font:
	if _sans_font == null:
		_sans_font = SystemFont.new()
		_sans_font.font_names = PackedStringArray([
			"Segoe UI", "Microsoft YaHei UI", "PingFang SC", "Noto Sans CJK SC", "sans-serif"
		])
		_sans_font.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_AUTO
		_sans_font.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
	return _sans_font

static func get_mono_font() -> Font:
	if _mono_font == null:
		_mono_font = SystemFont.new()
		_mono_font.font_names = PackedStringArray([
			"Cascadia Mono", "Consolas", "JetBrains Mono", "monospace"
		])
		_mono_font.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_AUTO
		_mono_font.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
	return _mono_font

static func get_svg_icon(icon_name: String, size_px: int = 16, tint: Color = Color.WHITE) -> ImageTexture:
	var is_logo := (icon_name == "app-logo")
	var tint_key := "logo" if is_logo else tint.to_html(true)
	var cache_key := "%s_%d_%s" % [icon_name, size_px, tint_key]
	if _svg_cache.has(cache_key):
		return _svg_cache[cache_key]
	var path := "res://assets/icons/workbench/%s.svg" % icon_name
	var svg_text := ""
	if FileAccess.file_exists(path):
		svg_text = FileAccess.get_file_as_string(path)
	if svg_text.is_empty():
		if not _svg_bundle_loaded:
			_svg_bundle_loaded = true
			const BUNDLE_PATH := "res://assets/icons/workbench/icons_bundle.json"
			if FileAccess.file_exists(BUNDLE_PATH):
				var parsed = JSON.parse_string(FileAccess.get_file_as_string(BUNDLE_PATH))
				if parsed is Dictionary:
					_svg_bundle = parsed
		svg_text = String(_svg_bundle.get(icon_name, ""))
	if svg_text.is_empty():
		var img_fb := Image.create(size_px, size_px, false, Image.FORMAT_RGBA8)
		img_fb.fill(Color(0, 0, 0, 0))
		return ImageTexture.create_from_image(img_fb)
	if not is_logo:
		var hex := "#" + tint.to_html(false)
		svg_text = svg_text.replace("#FFFFFF", hex).replace("#ffffff", hex).replace("currentColor", hex)
	var base_vb := 32.0 if is_logo else 24.0
	var scale := float(size_px) * 2.0 / base_vb
	var img := Image.new()
	var err := img.load_svg_from_string(svg_text, scale)
	if err != OK:
		img = Image.create(size_px, size_px, false, Image.FORMAT_RGBA8)
		img.fill(Color(0, 0, 0, 0))
	else:
		img.resize(size_px, size_px, Image.INTERPOLATE_LANCZOS)
	var tex := ImageTexture.create_from_image(img)
	_svg_cache[cache_key] = tex
	return tex

static func make_splat_thumb(cache_id: String, seed_val: int, shape: String, pal: Array, w: int = 84, h: int = 54) -> ImageTexture:
	var k := "%s_%dx%d" % [cache_id, w, h]
	if _thumb_cache.has(k):
		return _thumb_cache[k]
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var bg_top := Color("#18202C")
	var bg_bot := Color("#0B0E14")
	for y in h:
		var t := float(y) / maxf(1.0, float(h - 1))
		var row_c := bg_top.lerp(bg_bot, t)
		for x in w:
			img.set_pixel(x, y, row_c)
	var rng := RandomNumberGenerator.new()
	rng.seed = maxi(1, seed_val * 16807)
	var cols: Array[Color] = []
	for p in pal:
		if p is Color:
			cols.append(p)
		elif p is String:
			var parts := String(p).split(",")
			if parts.size() >= 3:
				cols.append(Color(float(parts[0]) / 255.0, float(parts[1]) / 255.0, float(parts[2]) / 255.0, 1.0))
	if cols.is_empty():
		cols = [Color("#2DD4BF"), Color("#FBBF24"), Color("#60A5FA")]
	for i in 220:
		var u := rng.randf()
		var v := rng.randf()
		var px := 0.0
		var py := 0.0
		if shape == "tower":
			px = float(w) * 0.5 + (u - 0.5) * float(w) * 0.24 * (1.2 - v)
			py = float(h) * 0.92 - v * float(h) * 0.80
		elif shape == "block":
			px = float(w) * 0.14 + u * float(w) * 0.72
			py = float(h) * 0.86 - pow(v, 1.35) * float(h) * 0.56 - (v * float(h) * 0.14 if absf(u - 0.5) < 0.16 else 0.0)
		elif shape == "scape":
			px = u * float(w)
			py = float(h) * 0.90 - v * float(h) * (0.25 + 0.45 * absf(sin(u * 9.0 + float(seed_val))))
		else:
			var ang := u * TAU
			var dist := pow(v, 0.7)
			px = float(w) * 0.5 + cos(ang) * dist * float(w) * 0.36
			py = float(h) * 0.58 + sin(ang) * dist * float(h) * 0.28
		var rad := int(round(1.0 + pow(rng.randf(), 2.8) * float(w) * 0.055))
		var col := cols[rng.randi() % cols.size()]
		var al := 0.22 + rng.randf() * 0.32
		var cx := int(round(px))
		var cy := int(round(py))
		for dy in range(-rad, rad + 1):
			var yy := cy + dy
			if yy < 0 or yy >= h:
				continue
			for dx in range(-rad, rad + 1):
				var xx := cx + dx
				if xx < 0 or xx >= w:
					continue
				var d2 := float(dx * dx + dy * dy) / maxf(1.0, float(rad * rad))
				if d2 >= 1.0:
					continue
				var falloff := (1.0 - d2) * al
				var prev := img.get_pixel(xx, yy)
				var nc := Color(
					minf(1.0, prev.r + col.r * falloff),
					minf(1.0, prev.g + col.g * falloff),
					minf(1.0, prev.b + col.b * falloff),
					1.0
				)
				img.set_pixel(xx, yy, nc)
	var tex := ImageTexture.create_from_image(img)
	_thumb_cache[k] = tex
	return tex

static var _file_thumb_cache: Dictionary = {}

static func invalidate_thumb_cache(thumb_path: String = "") -> void:
	if thumb_path.is_empty():
		_file_thumb_cache.clear()
		return
	var norm := thumb_path.replace("\\", "/")
	for k in _file_thumb_cache.keys().duplicate():
		if String(k).begins_with(norm + "|"):
			_file_thumb_cache.erase(k)

static func get_asset_thumb(a: Dictionary, w: int = 84, h: int = 54) -> ImageTexture:
	var tp := String(a.get("thumb_path", "")).replace("\\", "/")
	if not tp.is_empty() and FileAccess.file_exists(tp):
		var mtime := FileAccess.get_modified_time(tp)
		var ck := "%s|%d|%dx%d" % [tp, mtime, w, h]
		if _file_thumb_cache.has(ck):
			return _file_thumb_cache[ck]
		var img := Image.new()
		if img.load(tp) == OK and not img.is_empty():
			if img.get_width() > w * 3 or img.get_height() > h * 3:
				img.resize(w * 2, h * 2, Image.INTERPOLATE_LANCZOS)
			var tex := ImageTexture.create_from_image(img)
			_file_thumb_cache[ck] = tex
			return tex
	return make_splat_thumb(String(a.get("id", "a")), int(a.get("seed", 17)), String(a.get("shape", "block")), a.get("pal", []), w, h)

func make_flat(bg: Color, border: Color = Color(0, 0, 0, 0), radius: int = R_CONTROL, bw: int = 1, pad_x: int = 0, pad_y: int = 0) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	if border.a > 0.001 and bw > 0:
		sb.set_border_width_all(bw)
	else:
		sb.set_border_width_all(0)
	sb.set_corner_radius_all(radius)
	sb.corner_detail = 8
	sb.anti_aliasing = true
	sb.anti_aliasing_size = 1.0
	if pad_x > 0 or pad_y > 0:
		sb.content_margin_left = pad_x
		sb.content_margin_right = pad_x
		sb.content_margin_top = pad_y
		sb.content_margin_bottom = pad_y
	return sb

func style_topbar() -> StyleBoxFlat:
	var sb := make_flat(c("topBarBg"), Color(0, 0, 0, 0), 0, 0)
	sb.border_width_bottom = 1
	sb.border_color = c("border")
	return sb

func style_panel_primary(pad_x: int = 0, pad_y: int = 0) -> StyleBoxFlat:
	return make_flat(c("panelBg"), c("border"), R_PANEL, 1, pad_x, pad_y)

func style_subcard(pad_x: int = 12, pad_y: int = 11) -> StyleBoxFlat:
	return make_flat(c("subCardBg"), c("border"), R_CARD, 1, pad_x, pad_y)

func style_drawer_box() -> StyleBoxFlat:
	return make_flat(c("subCardBg"), c("border"), R_DRAWER, 1, 0, 0)

func style_est_card(is_pkg: bool = false) -> StyleBoxFlat:
	if is_pkg:
		return make_flat(c("subCardBg"), c("borderStrong"), R_CARD, 1, 12, 9)
	return make_flat(c("accentSoft"), c("accentBorder"), R_CARD, 1, 12, 9)

func style_log_drawer() -> StyleBoxFlat:
	return make_flat(c("logBg"), c("border"), R_CARD, 1, 0, 0)

func style_popup_float(pad_x: int = 12, pad_y: int = 12) -> StyleBoxFlat:
	var sb := make_flat(c("panelBg"), c("borderStrong"), R_CARD, 1, pad_x, pad_y)
	sb.shadow_color = c("shadowPop")
	sb.shadow_size = 16
	sb.shadow_offset = Vector2(0, 8)
	return sb

func style_modal_box() -> StyleBoxFlat:
	var sb := make_flat(c("panelBg"), c("borderStrong"), R_PANEL, 1, 0, 0)
	sb.shadow_color = c("shadowMod")
	sb.shadow_size = 24
	sb.shadow_offset = Vector2(0, 12)
	return sb

func style_modal_banner(kind: String = "default") -> StyleBoxFlat:
	var bg := c("panelBg")
	var bdr := c("divider")
	match kind:
		"acc":
			bg = c("accentSoft")
			bdr = c("accentBorder")
		"warn":
			bg = c("warnSoft")
			bdr = c("warnBorder")
		"err":
			bg = c("dangerSoft")
			bdr = c("dangerBorder")
	var sb := make_flat(bg, Color(0, 0, 0, 0), 0, 0, 18, 14)
	sb.corner_radius_top_left = R_PANEL
	sb.corner_radius_top_right = R_PANEL
	sb.border_width_bottom = 1
	sb.border_color = bdr
	return sb

func style_modal_foot() -> StyleBoxFlat:
	var sb := make_flat(c("topBarBg"), Color(0, 0, 0, 0), 0, 0, 18, 11)
	sb.corner_radius_bottom_left = R_PANEL
	sb.corner_radius_bottom_right = R_PANEL
	sb.border_width_top = 1
	sb.border_color = c("divider")
	return sb

func style_badge(kind: String = "mut", pad_x: int = 8, pad_y: int = 2) -> StyleBoxFlat:
	match kind:
		"acc": return make_flat(c("accentSoft"), c("accentBorder"), R_BADGE, 1, pad_x, pad_y)
		"stg": return make_flat(c("stageSoft"), c("stageBorder"), R_BADGE, 1, pad_x, pad_y)
		"info": return make_flat(c("infoSoft"), c("infoBorder"), R_BADGE, 1, pad_x, pad_y)
		"warn": return make_flat(c("warnSoft"), c("warnBorder"), R_BADGE, 1, pad_x, pad_y)
		"err": return make_flat(c("dangerSoft"), c("dangerBorder"), R_BADGE, 1, pad_x, pad_y)
		"ok": return make_flat(c("successSoft"), c("successBorder"), R_BADGE, 1, pad_x, pad_y)
		_: return make_flat(c("subCardBg"), c("border"), R_BADGE, 1, pad_x, pad_y)

func badge_text_color(kind: String = "mut") -> Color:
	match kind:
		"acc": return c("accentBright")
		"stg": return c("stage")
		"info": return c("info")
		"warn": return c("warnBright")
		"err": return c("danger")
		"ok": return c("success")
		_: return c("muted")

func style_asset_card(active: bool, job_st: String = "", hovered: bool = false, is_member: bool = false) -> StyleBoxFlat:
	var rad := R_MEMBER if is_member else R_CARD
	var px := 8 if is_member else 11
	var py := 5 if is_member else 9
	var bg := c("subCardBg") if is_member else c("cardBg")
	var bdr := Color(0, 0, 0, 0) if is_member else c("border")
	if hovered:
		bg = c("hoverBg")
		bdr = c("border") if is_member else c("borderStrong")
	if active:
		bg = c("accentSoftHover") if hovered else c("accentSoft")
		bdr = c("accentHover")
	var sb := make_flat(bg, bdr, rad, 1 if bdr.a > 0.01 else 0, px, py)
	if job_st == "run":
		sb.border_color = c("accent")
		sb.set_border_width_all(1)
		sb.border_width_left = 3
	elif job_st == "fail":
		sb.border_color = c("dangerBorder")
		sb.set_border_width_all(1)
		sb.border_width_left = 3
	elif job_st == "done":
		sb.border_width_left = 3
		sb.border_color = c("success")
	return sb

func style_group_outer(active: bool, open: bool, drop_into: bool) -> StyleBoxFlat:
	var bdr := c("border")
	var bw := 1
	if open:
		bdr = c("borderStrong")
	if active:
		bdr = c("accentHover")
	if drop_into:
		bdr = c("accentHover")
		bw = 2
	return make_flat(c("cardBg"), bdr, R_CARD, bw, 0, 0)

func apply_button_style(btn: Button, kind: String = "secondary", small: bool = false, icon_only: bool = false) -> void:
	var rad := R_SMALL if small else R_CONTROL
	var px := 0 if icon_only else (10 if small else 12)
	var py := 0 if icon_only else (4 if small else 6)
	var sb_n: StyleBoxFlat
	var sb_h: StyleBoxFlat
	var sb_p: StyleBoxFlat
	var sb_d: StyleBoxFlat
	var fg := c("ink")
	var fg_h := c("ink")
	var fg_d := c("disabledText")
	match kind:
		"primary":
			sb_n = make_flat(c("accent"), c("accent"), rad, 1, px, py)
			sb_h = make_flat(c("accentHover"), c("accentHover"), rad, 1, px, py)
			sb_p = make_flat(c("accentPressed"), c("accentPressed"), rad, 1, px, py)
			sb_d = make_flat(c("disabledBg"), c("border"), rad, 1, px, py)
			fg = c("accentText")
			fg_h = c("accentText")
		"primary_soft_disabled":
			sb_n = make_flat(c("disabledBg"), c("borderStrong"), rad, 1, px, py)
			sb_h = make_flat(c("hoverBg"), c("warnBorder"), rad, 1, px, py)
			sb_p = make_flat(c("pressedBg"), c("warnBorder"), rad, 1, px, py)
			sb_d = make_flat(c("disabledBg"), c("border"), rad, 1, px, py)
			fg = c("disabledText")
			fg_h = c("text2")
		"soft":
			sb_n = make_flat(c("accentSoft"), c("accentBorder"), rad, 1, px, py)
			sb_h = make_flat(c("accentSoftHover"), c("accent"), rad, 1, px, py)
			sb_p = make_flat(c("accentSoft"), c("accentHover"), rad, 1, px, py)
			sb_d = make_flat(c("disabledBg"), c("border"), rad, 1, px, py)
			fg = c("accentBright")
			fg_h = c("accentBright")
		"danger":
			sb_n = make_flat(c("dangerSoft"), c("dangerBorder"), rad, 1, px, py)
			sb_h = make_flat(c("danger"), c("danger"), rad, 1, px, py)
			sb_p = make_flat(c("danger"), c("danger"), rad, 1, px, py)
			sb_d = make_flat(c("disabledBg"), c("border"), rad, 1, px, py)
			fg = c("danger")
			fg_h = Color.WHITE
		"chip":
			rad = R_BADGE
			px = 10
			py = 3
			sb_n = make_flat(c("cardBg"), c("borderStrong"), rad, 1, px, py)
			sb_h = make_flat(c("hoverBg"), c("borderHover"), rad, 1, px, py)
			sb_p = make_flat(c("pressedBg"), c("borderHover"), rad, 1, px, py)
			sb_d = make_flat(c("disabledBg"), c("border"), rad, 1, px, py)
			fg = c("text2")
			fg_h = c("ink")
		"chip_active":
			rad = R_BADGE
			px = 10
			py = 3
			sb_n = make_flat(c("accentSoft"), c("accentBorder"), rad, 1, px, py)
			sb_h = make_flat(c("accentSoftHover"), c("accent"), rad, 1, px, py)
			sb_p = make_flat(c("accentSoft"), c("accentHover"), rad, 1, px, py)
			sb_d = make_flat(c("disabledBg"), c("border"), rad, 1, px, py)
			fg = c("accentBright")
			fg_h = c("accentBright")
		"ver_pill":
			rad = R_PILL
			px = 11
			py = 4
			sb_n = make_flat(c("subCardBg"), c("borderStrong"), rad, 1, px, py)
			sb_h = make_flat(c("hoverBg"), c("accentBorder"), rad, 1, px, py)
			sb_p = make_flat(c("pressedBg"), c("accent"), rad, 1, px, py)
			sb_d = make_flat(c("disabledBg"), c("border"), rad, 1, px, py)
			fg = c("text2")
			fg_h = c("ink")
		"ghost":
			sb_n = make_flat(Color(0, 0, 0, 0), Color(0, 0, 0, 0), R_BADGE, 0, px, py)
			sb_h = make_flat(c("hoverBg"), Color(0, 0, 0, 0), R_BADGE, 0, px, py)
			sb_p = make_flat(c("pressedBg"), Color(0, 0, 0, 0), R_BADGE, 0, px, py)
			sb_d = make_flat(Color(0, 0, 0, 0), Color(0, 0, 0, 0), R_BADGE, 0, px, py)
			fg = c("ink")
			fg_h = c("ink")
		"link":
			sb_n = make_flat(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 4, 0, 2, 1)
			sb_h = make_flat(c("accentSoft"), Color(0, 0, 0, 0), 4, 0, 2, 1)
			sb_p = make_flat(c("accentSoftHover"), Color(0, 0, 0, 0), 4, 0, 2, 1)
			sb_d = make_flat(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 4, 0, 2, 1)
			fg = c("accentBright")
			fg_h = c("accentHover")
		_: # secondary
			sb_n = make_flat(c("cardBg"), c("borderStrong"), rad, 1, px, py)
			sb_h = make_flat(c("hoverBg"), c("accentBorder"), rad, 1, px, py)
			sb_p = make_flat(c("pressedBg"), c("accentBorder"), rad, 1, px, py)
			sb_d = make_flat(c("disabledBg"), c("border"), rad, 1, px, py)
			fg = c("ink")
			fg_h = c("ink")

	var sb_f := sb_h.duplicate() as StyleBoxFlat
	sb_f.border_color = c("accent")
	sb_f.set_border_width_all(2)
	btn.add_theme_stylebox_override("normal", sb_n)
	btn.add_theme_stylebox_override("hover", sb_h)
	btn.add_theme_stylebox_override("pressed", sb_p)
	btn.add_theme_stylebox_override("disabled", sb_d)
	btn.add_theme_stylebox_override("focus", sb_f)
	btn.add_theme_color_override("font_color", fg)
	btn.add_theme_color_override("font_hover_color", fg_h)
	btn.add_theme_color_override("font_pressed_color", fg_h)
	btn.add_theme_color_override("font_focus_color", fg)
	btn.add_theme_color_override("font_disabled_color", fg_d)
	btn.add_theme_font_override("font", get_sans_font())
	btn.add_theme_font_size_override("font_size", 12 if (small or kind.begins_with("chip")) else 13)
	btn.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER if icon_only else HORIZONTAL_ALIGNMENT_LEFT
	btn.focus_mode = Control.FOCUS_ALL

func apply_line_edit_style(le: LineEdit, mono: bool = false, compact: bool = false) -> void:
	var py := 3 if compact else 5
	var sb_n := make_flat(c("inputBg"), c("borderStrong"), R_BADGE if compact else R_CONTROL, 1, 9, py)
	var sb_f := make_flat(c("inputBg"), c("accent"), R_BADGE if compact else R_CONTROL, 1, 9, py)
	var sb_ro := make_flat(c("inputBg"), c("border"), R_BADGE if compact else R_CONTROL, 1, 9, py)
	le.add_theme_stylebox_override("normal", sb_n)
	le.add_theme_stylebox_override("focus", sb_f)
	le.add_theme_stylebox_override("read_only", sb_ro)
	le.add_theme_color_override("font_color", c("ink"))
	le.add_theme_color_override("font_placeholder_color", c("muted"))
	le.add_theme_color_override("font_uneditable_color", c("muted"))
	le.add_theme_color_override("caret_color", c("accentBright"))
	le.add_theme_color_override("selection_color", c("accentSoftHover"))
	le.add_theme_font_override("font", get_mono_font() if mono else get_sans_font())
	le.add_theme_font_size_override("font_size", 12 if compact else 13)

func apply_option_style(opt: OptionButton) -> void:
	apply_button_style(opt, "secondary", true, false)
	var pm := opt.get_popup()
	if pm != null:
		var psb := style_popup_float(5, 5)
		psb.corner_radius_top_left = 0
		psb.corner_radius_top_right = 0
		pm.add_theme_stylebox_override("panel", psb)
		pm.add_theme_stylebox_override("hover", make_flat(c("hoverBg"), Color(0, 0, 0, 0), R_BADGE, 0, 8, 5))
		pm.add_theme_icon_override("radio_checked", ThemeManager._make_popup_radio_tex(true))
		pm.add_theme_icon_override("radio_unchecked", ThemeManager._make_popup_radio_tex(false))
		pm.add_theme_color_override("font_color", c("ink"))
		pm.add_theme_color_override("font_hover_color", c("ink"))
		pm.add_theme_font_override("font", get_sans_font())
		pm.add_theme_font_size_override("font_size", 12)

func build_root_theme() -> Theme:
	var t := Theme.new()
	t.default_font = get_sans_font()
	t.default_font_size = 13
	t.set_color("font_color", "Label", c("ink"))
	t.set_color("font_color", "CheckBox", c("ink"))
	t.set_color("font_hover_color", "CheckBox", c("ink"))
	t.set_color("font_pressed_color", "CheckBox", c("ink"))
	t.set_color("font_hover_pressed_color", "CheckBox", c("ink"))
	t.set_color("font_disabled_color", "CheckBox", c("disabledText"))
	t.set_font_size("font_size", "CheckBox", 12)
	# Clean slim scrollbars matching prototype
	var sb_track := make_flat(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0, 0)
	sb_track.content_margin_left = 2
	sb_track.content_margin_right = 2
	var sb_grab := make_flat(c("borderStrong"), Color(0, 0, 0, 0), 4, 0)
	var sb_grab_h := make_flat(c("borderHover"), Color(0, 0, 0, 0), 4, 0)
	t.set_stylebox("scroll", "VScrollBar", sb_track)
	t.set_stylebox("grabber", "VScrollBar", sb_grab)
	t.set_stylebox("grabber_highlight", "VScrollBar", sb_grab_h)
	t.set_stylebox("grabber_pressed", "VScrollBar", sb_grab_h)
	t.set_stylebox("scroll", "HScrollBar", sb_track)
	t.set_stylebox("grabber", "HScrollBar", sb_grab)
	t.set_stylebox("grabber_highlight", "HScrollBar", sb_grab_h)
	t.set_stylebox("grabber_pressed", "HScrollBar", sb_grab_h)
	# HSplitContainer sleek grabber bar
	var sp_bg := make_flat(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0, 0)
	t.set_stylebox("split_bar_background", "HSplitContainer", sp_bg)
	t.set_constant("separation", "HSplitContainer", 10)
	return t
