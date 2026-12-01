class_name ThemeManager
extends RefCounted

## Generates unified Godot 4.6 Apple Continuous-Curvature Studio Theme matching ALL 7 V1.9 CSS files
## (01-base-tokens-controls.css .. 07-measure-i18n-widgets.css):
## - Stage #15171b, Frosted Glass Surface rgba(26, 29, 35, 0.84) + Vulkan Kawase backdrop blur
## - Radius hierarchy: Card 14px, Panel/Pill 12px, Control 8px, Tag/Badge 6px, Kbd 4px
## - Understated V1.9 Pro Dark button hierarchy: active toggles use subtle warm tint + 1px #f97316 outline
## - Lightroom-grade circular slider grabber + crisp thin track + arrowless 5px scrollbars

const COL_STAGE        := Color("#15171b")
const COL_SURFACE      := Color(0.102, 0.114, 0.137, 0.86) # rgba(26,29,35,0.86) frosted glass
const COL_SURFACE_POP  := Color(0.102, 0.114, 0.141, 0.92) # rgba(26,29,36,0.92) popup glass
const COL_SURFACE_SUB  := Color(0.071, 0.078, 0.098, 0.92) # rgba(18,20,25,0.92)
const COL_SURFACE_CTRL := Color(0.145, 0.165, 0.204, 0.88)
const COL_HOVER        := Color(0.196, 0.220, 0.267, 0.96)
const COL_BORDER       := Color(1.0, 1.0, 1.0, 0.085)
const COL_BORDER_HI    := Color(1.0, 1.0, 1.0, 0.145)
const COL_INK          := Color("#eef1f5")
const COL_MUTED        := Color("#98a2b3")
const COL_ACCENT       := Color("#f97316")
const COL_ACCENT_SOFT  := Color(0.976, 0.451, 0.086, 0.16)
const COL_ACCENT_GLOW  := Color(0.976, 0.451, 0.086, 0.28)
const COL_ACCENT_LINE  := Color(0.976, 0.451, 0.086, 0.82)
const COL_DANGER       := Color("#ef4444")
const COL_TEAL         := Color("#14b8a6")
const COL_BLUE         := Color("#3b82f6")
const COL_GREEN        := Color("#22c55e")
const COL_WARN         := Color("#f59e0b")

static var _glass_shader: Shader = null
static var _glass_mats: Dictionary = {}

static func get_glass_material(tier: String = "panel") -> ShaderMaterial:
	if _glass_mats.has(tier):
		return _glass_mats[tier]
	if _glass_shader == null:
		_glass_shader = load("res://shaders/ui_frosted_glass.gdshader") as Shader
	if _glass_shader == null:
		return null
	var mat := ShaderMaterial.new()
	mat.shader = _glass_shader
	match tier:
		"popup":
			mat.set_shader_parameter("blur_lod", 2.6)
			mat.set_shader_parameter("blur_radius_px", 2.8)
			mat.set_shader_parameter("tint_strength", 0.88)
			mat.set_shader_parameter("corner_radius_px", 12.0)
			mat.set_shader_parameter("border_color", COL_BORDER_HI)
			mat.set_shader_parameter("shadow_max_alpha", 0.24)
		"card":
			mat.set_shader_parameter("blur_lod", 2.4)
			mat.set_shader_parameter("blur_radius_px", 2.4)
			mat.set_shader_parameter("tint_strength", 0.84)
			mat.set_shader_parameter("corner_radius_px", 14.0)
			mat.set_shader_parameter("border_color", COL_BORDER)
			mat.set_shader_parameter("shadow_max_alpha", 0.22)
		"tooltip":
			mat.set_shader_parameter("blur_lod", 2.2)
			mat.set_shader_parameter("blur_radius_px", 2.2)
			mat.set_shader_parameter("tint_strength", 0.90)
			mat.set_shader_parameter("corner_radius_px", 8.0)
			mat.set_shader_parameter("border_color", Color(0.976, 0.451, 0.086, 0.52))
			mat.set_shader_parameter("shadow_max_alpha", 0.22)
		"modal_bg":
			mat.set_shader_parameter("blur_lod", 2.0)
			mat.set_shader_parameter("blur_radius_px", 2.2)
			mat.set_shader_parameter("tint_strength", 0.72)
			mat.set_shader_parameter("corner_radius_px", 0.0)
			mat.set_shader_parameter("border_color", Color(0, 0, 0, 0))
			mat.set_shader_parameter("shadow_max_alpha", 0.10)
		_:
			# Default "panel" (floating pill bars & context bars)
			mat.set_shader_parameter("blur_lod", 2.4)
			mat.set_shader_parameter("blur_radius_px", 2.4)
			mat.set_shader_parameter("tint_strength", 0.83)
			mat.set_shader_parameter("corner_radius_px", 12.0)
			mat.set_shader_parameter("border_color", COL_BORDER)
			mat.set_shader_parameter("shadow_max_alpha", 0.22)
	_glass_mats[tier] = mat
	return mat

static func apply_glass(ctrl: CanvasItem, tier: String = "panel") -> void:
	if ctrl == null:
		return
	var mat := get_glass_material(tier)
	if mat != null:
		ctrl.material = mat

static func build_studio_theme(is_dark: bool = true) -> Theme:
	var theme := Theme.new()
	theme.default_font_size = 12

	var bg_panel := COL_SURFACE if is_dark else Color("#f4f6f9")
	var bg_pop := COL_SURFACE_POP if is_dark else Color("#ffffff")
	var bg_ctrl := Color(1, 1, 1, 0.052) if is_dark else Color("#ffffff")
	var bg_hover := Color(1, 1, 1, 0.115) if is_dark else Color("#e9eef6")
	var border_col := COL_BORDER if is_dark else Color(0, 0, 0, 0.12)
	var border_hi := COL_BORDER_HI if is_dark else Color(0, 0, 0, 0.20)
	var text_col := COL_INK if is_dark else Color("#181d27")
	var text_muted := COL_MUTED if is_dark else Color("#526072")

	# PanelContainer (floating cards / pill bars — radius 12px default)
	theme.set_stylebox("panel", "PanelContainer", make_box(bg_panel, border_col, 1, 12, 8, 6, 7))
	theme.set_stylebox("panel", "PopupPanel", make_box(bg_pop, border_hi, 1, 12, 8, 8, 10))

	# Standard Buttons (V1.9 sleek dark outline active style — radius 8px)
	theme.set_stylebox("normal", "Button", make_box(bg_ctrl, border_col, 1, 8, 9, 4))
	theme.set_stylebox("hover", "Button", make_box(bg_hover, border_hi, 1, 8, 9, 4))
	theme.set_stylebox("pressed", "Button", make_box(COL_ACCENT_SOFT, COL_ACCENT_LINE, 1, 8, 9, 4))
	theme.set_stylebox("focus", "Button", make_box(bg_ctrl, border_col, 1, 8, 9, 4))
	theme.set_stylebox("disabled", "Button", make_box(Color(1, 1, 1, 0.022), Color(1, 1, 1, 0.05), 1, 8, 9, 4))
	theme.set_color("font_color", "Button", text_col)
	theme.set_color("font_hover_color", "Button", Color.WHITE if is_dark else Color.BLACK)
	theme.set_color("font_pressed_color", "Button", Color("#fff7ed"))
	theme.set_color("font_focus_color", "Button", text_col)
	theme.set_color("font_disabled_color", "Button", Color(text_muted, 0.42))
	theme.set_color("icon_normal_color", "Button", Color(0.86, 0.90, 0.95, 0.88))
	theme.set_color("icon_hover_color", "Button", Color.WHITE)
	theme.set_color("icon_pressed_color", "Button", COL_ACCENT)
	theme.set_color("icon_disabled_color", "Button", Color(text_muted, 0.36))

	# CheckBox (exact V1.9 Apple-dark custom checkbox SVG icons)
	theme.set_icon("checked", "CheckBox", _make_checkbox_tex(true))
	theme.set_icon("unchecked", "CheckBox", _make_checkbox_tex(false))
	theme.set_icon("checked_disabled", "CheckBox", _make_checkbox_tex(true, true))
	theme.set_icon("unchecked_disabled", "CheckBox", _make_checkbox_tex(false, true))
	theme.set_stylebox("normal", "CheckBox", make_box(Color.TRANSPARENT, Color.TRANSPARENT, 0, 6, 4, 2))
	theme.set_stylebox("hover", "CheckBox", make_box(Color(1, 1, 1, 0.06), Color.TRANSPARENT, 0, 6, 4, 2))
	theme.set_stylebox("pressed", "CheckBox", make_box(Color.TRANSPARENT, Color.TRANSPARENT, 0, 6, 4, 2))
	theme.set_stylebox("hover_pressed", "CheckBox", make_box(Color(1, 1, 1, 0.06), Color.TRANSPARENT, 0, 6, 4, 2))
	theme.set_stylebox("focus", "CheckBox", make_box(Color.TRANSPARENT, Color.TRANSPARENT, 0, 6, 4, 2))
	theme.set_color("font_color", "CheckBox", Color("#cbd5e1"))
	theme.set_color("font_hover_color", "CheckBox", Color.WHITE)
	theme.set_color("font_pressed_color", "CheckBox", Color("#eef1f5"))
	theme.set_color("font_hover_pressed_color", "CheckBox", Color.WHITE)

	# Labels & LineEdits
	theme.set_color("font_color", "Label", text_col)
	theme.set_stylebox("normal", "LineEdit", make_box(Color("#101319") if is_dark else Color.WHITE, border_col, 1, 6, 7, 3))
	theme.set_stylebox("focus", "LineEdit", make_box(Color("#12161e") if is_dark else Color.WHITE, COL_ACCENT, 1, 6, 7, 3))
	theme.set_color("font_color", "LineEdit", text_col)
	theme.set_color("font_placeholder_color", "LineEdit", text_muted)
	theme.set_color("caret_color", "LineEdit", COL_ACCENT)
	theme.set_color("selection_color", "LineEdit", Color(COL_ACCENT, 0.36))

	# RichTextLabel
	theme.set_color("default_color", "RichTextLabel", text_col)

	# OptionButton / MenuButton / PopupMenu
	var opt_bg := Color("#161922") if is_dark else Color("#ffffff")
	var opt_hov := Color("#1f2430") if is_dark else Color("#eef2f6")
	var opt_bdr := Color(1, 1, 1, 0.13) if is_dark else Color(0, 0, 0, 0.16)
	var opt_bdr_hi := Color(1, 1, 1, 0.22) if is_dark else Color(0, 0, 0, 0.28)
	var txt_hi := Color.WHITE if is_dark else Color("#0f172a")
	theme.set_stylebox("normal", "OptionButton", make_box(opt_bg, opt_bdr, 1, 8, 9, 4))
	theme.set_stylebox("hover", "OptionButton", make_box(opt_hov, opt_bdr_hi, 1, 8, 9, 4))
	theme.set_stylebox("pressed", "OptionButton", make_box(opt_hov, Color(0.976, 0.451, 0.086, 0.65), 1, 8, 9, 4))
	theme.set_stylebox("focus", "OptionButton", make_box(opt_bg, opt_bdr, 1, 8, 9, 4))
	theme.set_color("font_color", "OptionButton", text_col)
	theme.set_color("font_hover_color", "OptionButton", txt_hi)
	theme.set_color("font_pressed_color", "OptionButton", txt_hi)

	theme.set_stylebox("normal", "MenuButton", make_box(Color.TRANSPARENT, Color.TRANSPARENT, 0, 7, 8, 4))
	theme.set_stylebox("hover", "MenuButton", make_box(Color(1, 1, 1, 0.085) if is_dark else Color(0, 0, 0, 0.06), Color.TRANSPARENT, 0, 7, 8, 4))
	theme.set_stylebox("pressed", "MenuButton", make_box(Color(1, 1, 1, 0.12) if is_dark else Color(0, 0, 0, 0.10), Color.TRANSPARENT, 0, 7, 8, 4))
	theme.set_color("font_color", "MenuButton", text_col)
	theme.set_color("font_hover_color", "MenuButton", txt_hi)

	var pop_bg := Color(0.110, 0.125, 0.157, 0.97) if is_dark else Color(0.985, 0.988, 0.996, 0.98)
	var pop_sb := make_box(pop_bg, opt_bdr, 1, 10, 5, 5, 10)
	pop_sb.corner_radius_top_left = 0
	pop_sb.corner_radius_top_right = 0
	theme.set_stylebox("panel", "PopupMenu", pop_sb)
	theme.set_stylebox("hover", "PopupMenu", make_box(Color(1, 1, 1, 0.085) if is_dark else Color(0, 0, 0, 0.06), Color.TRANSPARENT, 0, 7, 9, 5))
	theme.set_stylebox("separator", "PopupMenu", make_box(border_col, Color.TRANSPARENT, 0, 0, 0, 0))
	theme.set_icon("radio_checked", "PopupMenu", _make_popup_radio_tex(true))
	theme.set_icon("radio_unchecked", "PopupMenu", _make_popup_radio_tex(false))
	theme.set_icon("checked", "PopupMenu", _make_checkbox_tex(true))
	theme.set_icon("unchecked", "PopupMenu", _make_checkbox_tex(false))
	theme.set_color("font_color", "PopupMenu", Color("#dbe2ec") if is_dark else Color("#1e293b"))
	theme.set_color("font_hover_color", "PopupMenu", txt_hi)
	theme.set_color("font_accelerator_color", "PopupMenu", Color(text_muted, 0.78))
	theme.set_color("font_disabled_color", "PopupMenu", Color(text_muted, 0.42))

	# HSlider (EXACT V1.9 Lightroom look: ultra-thin neutral 4px track + crisp orange dot with white ring!)
	var grab_tex := _make_slider_grabber_tex(false)
	var grab_hi := _make_slider_grabber_tex(true)
	theme.set_icon("grabber", "HSlider", grab_tex)
	theme.set_icon("grabber_highlight", "HSlider", grab_hi)
	theme.set_icon("grabber_disabled", "HSlider", _make_slider_grabber_tex(false, true))
	theme.set_stylebox("slider", "HSlider", make_box(Color(1, 1, 1, 0.15), Color.TRANSPARENT, 0, 2, 0, 2))
	theme.set_stylebox("grabber_area", "HSlider", make_box(Color(0.976, 0.451, 0.086, 0.65), Color.TRANSPARENT, 0, 2, 0, 2))
	theme.set_stylebox("grabber_area_highlight", "HSlider", make_box(COL_ACCENT, Color.TRANSPARENT, 0, 2, 0, 2))

	# Ultra-thin arrowless scrollbars (V1.9 5px pill thumb)
	var sb_track := make_box(Color.TRANSPARENT, Color.TRANSPARENT, 0, 0, 0, 0)
	var sb_grab := make_box(Color(1, 1, 1, 0.16), Color.TRANSPARENT, 0, 4, 2, 2)
	var sb_grab_hi := make_box(Color(1, 1, 1, 0.34), Color.TRANSPARENT, 0, 4, 2, 2)
	for sb_type in ["VScrollBar", "HScrollBar"]:
		theme.set_stylebox("scroll", sb_type, sb_track)
		theme.set_stylebox("grabber", sb_type, sb_grab)
		theme.set_stylebox("grabber_highlight", sb_type, sb_grab_hi)
		theme.set_stylebox("grabber_pressed", sb_type, sb_grab_hi)

	# Separator
	var sep_box := StyleBoxLine.new()
	sep_box.color = border_col
	sep_box.thickness = 1
	theme.set_stylebox("separator", "HSeparator", sep_box)
	var vsep := StyleBoxLine.new()
	vsep.color = Color(1, 1, 1, 0.14)
	vsep.vertical = true
	vsep.thickness = 1
	theme.set_stylebox("separator", "VSeparator", vsep)

	# Native fallback TooltipPanel (rich tooltips handled by RichTooltipManager)
	theme.set_stylebox("panel", "TooltipPanel", make_box(Color("#171a20"), Color(0.976, 0.451, 0.086, 0.50), 1, 8, 11, 8, 9))
	theme.set_color("font_color", "TooltipLabel", Color("#e2e8f0"))

	# AcceptDialog / Window
	theme.set_stylebox("panel", "AcceptDialog", make_box(Color("#1c1f26"), border_hi, 1, 14, 14, 12, 10))
	theme.set_color("title_color", "Window", text_col)

	return theme

static func make_box(bg: Color, border: Color, bw: int = 1, radius: int = 8, pad_x: int = 8, pad_y: int = 4, shadow_sz: int = 0) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(bw)
	sb.border_blend = false
	sb.set_corner_radius_all(radius)
	sb.corner_detail = 16
	sb.anti_aliasing = true
	# Half-pixel AA on 1px borders prevents Godot StyleBoxFlat from double-brightening 45-degree corner arcs!
	sb.anti_aliasing_size = 0.45 if bw > 0 else 0.75
	sb.content_margin_left = pad_x
	sb.content_margin_right = pad_x
	sb.content_margin_top = pad_y
	sb.content_margin_bottom = pad_y
	if shadow_sz > 0:
		sb.shadow_color = Color(0, 0, 0, 0.24)
		sb.shadow_size = shadow_sz
		sb.shadow_offset = Vector2(0, 3)
	return sb

static func style_pill_bar(panel: PanelContainer, pad_x: int = 6, pad_y: int = 4) -> void:
	# bw=0 on StyleBoxFlat: the 1.0px uniform hairline border is rendered analytically by ui_frosted_glass.gdshader!
	panel.add_theme_stylebox_override("panel", make_box(COL_SURFACE, Color.TRANSPARENT, 0, 12, pad_x, pad_y, 7))
	apply_glass(panel, "panel")

static func style_card(panel: PanelContainer, pad_x: int = 10, pad_y: int = 9) -> void:
	panel.add_theme_stylebox_override("panel", make_box(COL_SURFACE, Color.TRANSPARENT, 0, 14, pad_x, pad_y, 6))
	apply_glass(panel, "card")

static func style_popup_panel(panel: PanelContainer, pad_x: int = 8, pad_y: int = 6) -> void:
	panel.add_theme_stylebox_override("panel", make_box(COL_SURFACE_POP, Color.TRANSPARENT, 0, 12, pad_x, pad_y, 10))
	apply_glass(panel, "popup")

static func style_ghost_btn(btn: Button, radius: int = 8, pad_x: int = 6, pad_y: int = 4) -> void:
	btn.add_theme_stylebox_override("normal", make_box(Color.TRANSPARENT, Color.TRANSPARENT, 0, radius, pad_x, pad_y))
	btn.add_theme_stylebox_override("hover", make_box(Color(1, 1, 1, 0.085), Color.TRANSPARENT, 0, radius, pad_x, pad_y))
	btn.add_theme_stylebox_override("pressed", make_box(COL_ACCENT_SOFT, COL_ACCENT_LINE, 1, radius, pad_x, pad_y))
	btn.add_theme_stylebox_override("focus", make_box(Color.TRANSPARENT, Color.TRANSPARENT, 0, radius, pad_x, pad_y))
	btn.add_theme_stylebox_override("disabled", make_box(Color.TRANSPARENT, Color.TRANSPARENT, 0, radius, pad_x, pad_y))
	btn.add_theme_color_override("icon_pressed_color", COL_ACCENT)
	btn.add_theme_color_override("font_pressed_color", Color("#fdba74"))

## Subtle borderless icon button (for Color section Eye toggles — NO orange square box when active!)
static func style_subtle_icon_btn(btn: Button, radius: int = 5) -> void:
	btn.add_theme_stylebox_override("normal", make_box(Color.TRANSPARENT, Color.TRANSPARENT, 0, radius, 2, 2))
	btn.add_theme_stylebox_override("hover", make_box(Color(1, 1, 1, 0.095), Color.TRANSPARENT, 0, radius, 2, 2))
	btn.add_theme_stylebox_override("pressed", make_box(Color.TRANSPARENT, Color.TRANSPARENT, 0, radius, 2, 2))
	btn.add_theme_stylebox_override("focus", make_box(Color.TRANSPARENT, Color.TRANSPARENT, 0, radius, 2, 2))
	btn.add_theme_color_override("icon_normal_color", Color(0.76, 0.81, 0.88, 0.78))
	btn.add_theme_color_override("icon_hover_color", Color.WHITE)
	btn.add_theme_color_override("icon_pressed_color", Color(0.86, 0.90, 0.95, 0.90))

## V1.9 exact Top-Left "覆盖保存" pill (01-base-tokens-controls.css L620-641)
static func style_save_overwrite_pill(btn: Button) -> void:
	btn.add_theme_stylebox_override("normal", make_box(Color(0.078, 0.722, 0.651, 0.14), Color(0.176, 0.831, 0.749, 0.34), 1, 8, 11, 5))
	btn.add_theme_stylebox_override("hover", make_box(Color(0.078, 0.722, 0.651, 0.26), Color(0.176, 0.831, 0.749, 0.56), 1, 8, 11, 5))
	btn.add_theme_stylebox_override("pressed", make_box(Color(0.078, 0.722, 0.651, 0.36), Color("#2dd4bf"), 1, 8, 11, 5))
	btn.add_theme_stylebox_override("focus", make_box(Color(0.078, 0.722, 0.651, 0.14), Color(0.176, 0.831, 0.749, 0.34), 1, 8, 11, 5))
	btn.add_theme_color_override("font_color", Color("#c8f5ee"))
	btn.add_theme_color_override("font_hover_color", Color.WHITE)

## V1.9 exact Top-Left "另存为" pill (01-base-tokens-controls.css L642-658)
static func style_save_as_pill(btn: Button) -> void:
	btn.add_theme_stylebox_override("normal", make_box(Color(1, 1, 1, 0.055), Color(1, 1, 1, 0.13), 1, 8, 10, 5))
	btn.add_theme_stylebox_override("hover", make_box(Color(0.976, 0.451, 0.086, 0.16), Color(0.976, 0.451, 0.086, 0.42), 1, 8, 10, 5))
	btn.add_theme_stylebox_override("pressed", make_box(Color(0.976, 0.451, 0.086, 0.24), COL_ACCENT, 1, 8, 10, 5))
	btn.add_theme_stylebox_override("focus", make_box(Color(1, 1, 1, 0.055), Color(1, 1, 1, 0.13), 1, 8, 10, 5))
	btn.add_theme_color_override("font_color", Color("#dbe3ee"))
	btn.add_theme_color_override("font_hover_color", Color.WHITE)

## V1.9 Context Bar / Segmented Chip button (subtle dark idle, crisp orange-outline active, optional temp override glow!)
static func style_ctx_btn(btn: Button, active: bool = false, radius: int = 8, pad_x: int = 10, pad_y: int = 5, temp_override: bool = false) -> void:
	if temp_override:
		var tsb := make_box(Color(0.976, 0.451, 0.086, 0.22), Color("#fb923c"), 2, radius, pad_x, pad_y)
		tsb.shadow_color = Color(0.976, 0.451, 0.086, 0.30)
		tsb.shadow_size = 8
		tsb.shadow_offset = Vector2.ZERO
		btn.add_theme_stylebox_override("normal", tsb)
		btn.add_theme_stylebox_override("hover", tsb)
		btn.add_theme_stylebox_override("pressed", tsb)
		btn.add_theme_color_override("font_color", Color("#fff7ed"))
		btn.add_theme_color_override("font_hover_color", Color.WHITE)
		return
	if active:
		btn.add_theme_stylebox_override("normal", make_box(COL_ACCENT_SOFT, COL_ACCENT, 1, radius, pad_x, pad_y))
		btn.add_theme_stylebox_override("hover", make_box(Color(0.976, 0.451, 0.086, 0.24), Color("#fb923c"), 1, radius, pad_x, pad_y))
		btn.add_theme_stylebox_override("pressed", make_box(COL_ACCENT_SOFT, COL_ACCENT, 1, radius, pad_x, pad_y))
		btn.add_theme_color_override("font_color", Color("#fff7ed"))
		btn.add_theme_color_override("font_hover_color", Color.WHITE)
		btn.add_theme_color_override("icon_normal_color", Color("#fdba74"))
	else:
		btn.add_theme_stylebox_override("normal", make_box(Color(1, 1, 1, 0.05), Color(1, 1, 1, 0.10), 1, radius, pad_x, pad_y))
		btn.add_theme_stylebox_override("hover", make_box(Color(1, 1, 1, 0.105), Color(1, 1, 1, 0.19), 1, radius, pad_x, pad_y))
		btn.add_theme_stylebox_override("pressed", make_box(COL_ACCENT_SOFT, COL_ACCENT, 1, radius, pad_x, pad_y))
		btn.add_theme_color_override("font_color", Color("#dbe3ee"))
		btn.add_theme_color_override("font_hover_color", Color.WHITE)
		btn.add_theme_color_override("icon_normal_color", Color(0.84, 0.89, 0.95, 0.86))

## Solid primary CTA pill (used sparingly: Modal primary button, Measure active tab, Auto-align CTA)
static func style_primary_pill(btn: Button, accent_teal: bool = false) -> void:
	if accent_teal:
		style_save_overwrite_pill(btn)
		return
	btn.add_theme_stylebox_override("normal", make_box(COL_ACCENT, Color("#fb923c"), 1, 8, 11, 4))
	btn.add_theme_stylebox_override("hover", make_box(Color("#fb923c"), Color("#fdba74"), 1, 8, 11, 4))
	btn.add_theme_stylebox_override("pressed", make_box(COL_ACCENT.darkened(0.12), Color("#fb923c"), 1, 8, 11, 4))
	btn.add_theme_color_override("font_color", Color.WHITE)
	btn.add_theme_color_override("font_hover_color", Color.WHITE)

static func style_cyan_pill(btn: Button) -> void:
	btn.add_theme_stylebox_override("normal", make_box(Color(0.055, 0.647, 0.914, 0.15), Color(0.220, 0.741, 0.973, 0.48), 1, 7, 10, 4))
	btn.add_theme_stylebox_override("hover", make_box(Color(0.055, 0.647, 0.914, 0.26), Color(0.220, 0.741, 0.973, 0.78), 1, 7, 10, 4))
	btn.add_theme_stylebox_override("pressed", make_box(Color(0.055, 0.647, 0.914, 0.34), Color("#38bdf8"), 1, 7, 10, 4))
	btn.add_theme_color_override("font_color", Color("#bae6fd"))
	btn.add_theme_color_override("font_hover_color", Color.WHITE)

static func style_micro_btn(btn: Button, active: bool = false) -> void:
	btn.add_theme_font_size_override("font_size", 10)
	if active:
		btn.add_theme_stylebox_override("normal", make_box(COL_ACCENT_SOFT, Color(0.976, 0.451, 0.086, 0.65), 1, 5, 6, 2))
		btn.add_theme_stylebox_override("hover", make_box(Color(0.976, 0.451, 0.086, 0.24), COL_ACCENT, 1, 5, 6, 2))
		btn.add_theme_color_override("font_color", Color.WHITE)
	else:
		btn.add_theme_stylebox_override("normal", make_box(Color(1, 1, 1, 0.05), Color(1, 1, 1, 0.10), 1, 5, 6, 2))
		btn.add_theme_stylebox_override("hover", make_box(Color(1, 1, 1, 0.12), Color(1, 1, 1, 0.18), 1, 5, 6, 2))
		btn.add_theme_color_override("font_color", Color(0.796, 0.835, 0.882, 0.85))
	btn.add_theme_stylebox_override("pressed", make_box(COL_ACCENT_SOFT, COL_ACCENT_LINE, 1, 5, 6, 2))
	btn.add_theme_stylebox_override("focus", make_box(Color(1, 1, 1, 0.05), Color(1, 1, 1, 0.10), 1, 5, 6, 2))

## V1.9 subtle rounded <kbd> badge (4px radius, optional warm accent style for rich tooltips)
static func make_kbd_badge(key_text: String, accent: bool = false) -> PanelContainer:
	var p := PanelContainer.new()
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if accent:
		p.add_theme_stylebox_override("panel", make_box(Color(0.976, 0.451, 0.086, 0.24), Color(0.976, 0.451, 0.086, 0.55), 1, 4, 5, 1))
	else:
		p.add_theme_stylebox_override("panel", make_box(Color(1, 1, 1, 0.075), Color(1, 1, 1, 0.12), 1, 4, 5, 1))
	var l := Label.new()
	l.text = key_text
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", 9)
	l.add_theme_color_override("font_color", Color("#fed7aa") if accent else Color(0.796, 0.835, 0.882, 0.85))
	p.add_child(l)
	return p

static func style_ambient_pill(panel: PanelContainer) -> void:
	# V1.9 exact bottom-left guide & bottom-right perf HUD (05-overlays-modals-safe.css L96-129)
	panel.add_theme_stylebox_override("panel", make_box(Color(0.063, 0.071, 0.086, 0.44), Color(1, 1, 1, 0.05), 1, 8, 9, 4))

static func _make_checkbox_tex(checked: bool, disabled: bool = false) -> ImageTexture:
	var alpha := "0.45" if disabled else "1.0"
	var svg := ""
	if checked:
		svg = '<svg xmlns="http://www.w3.org/2000/svg" width="15" height="15" viewBox="0 0 16 16" opacity="%s"><rect x="1" y="1" width="14" height="14" rx="4.2" fill="#f97316" stroke="#fb923c" stroke-width="1"/><path d="M3.8 8.3 6.7 11.1 12.1 5.0" fill="none" stroke="#ffffff" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"/></svg>' % alpha
	else:
		svg = '<svg xmlns="http://www.w3.org/2000/svg" width="15" height="15" viewBox="0 0 16 16" opacity="%s"><rect x="1" y="1" width="14" height="14" rx="4.2" fill="#14171e" stroke="#64748b" stroke-width="1.3"/></svg>' % alpha
	var img := Image.new()
	img.load_svg_from_string(svg, 1.0)
	return ImageTexture.create_from_image(img)

static func _make_slider_grabber_tex(highlight: bool, disabled: bool = false) -> ImageTexture:
	var fill := "#fb923c" if highlight else "#f97316"
	var ring := "#fff3ea"
	var alpha := "0.45" if disabled else "1.0"
	var svg := '<svg xmlns="http://www.w3.org/2000/svg" width="14" height="14" viewBox="0 0 14 14" opacity="%s"><circle cx="7" cy="7" r="5.3" fill="%s" stroke="%s" stroke-width="1.7"/></svg>' % [alpha, fill, ring]
	var img := Image.new()
	img.load_svg_from_string(svg, 1.0)
	return ImageTexture.create_from_image(img)

static func _make_popup_radio_tex(checked: bool) -> ImageTexture:
	var svg := '<svg xmlns="http://www.w3.org/2000/svg" width="12" height="12" viewBox="0 0 16 16"></svg>'
	if checked:
		svg = '<svg xmlns="http://www.w3.org/2000/svg" width="12" height="12" viewBox="0 0 16 16"><path d="M3.2 8.4 6.5 11.6 12.8 4.6" fill="none" stroke="#f97316" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"/></svg>'
	var img := Image.new()
	img.load_svg_from_string(svg, 1.0)
	return ImageTexture.create_from_image(img)
