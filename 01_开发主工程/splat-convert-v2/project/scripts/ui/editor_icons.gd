class_name EditorIcons
extends RefCounted

## Crisp 2x-HiDPI Pure-White Monochrome SVG Icon Library matching V1.9 windows/editor/index.html & tool-rail.js.
## Every icon is rasterized once on demand via Godot's native ThorVG SVG engine and cached,
## allowing real-time tinting via Button theme icon_normal_color / icon_hover_color / icon_pressed_color.

static var _cache: Dictionary = {}

const SVG_BODIES := {
	# Top-right graphic icon cluster (V1.9 index.html L233-297)
	"palette": '<circle cx="13.5" cy="6.5" r="1.1" fill="#ffffff" stroke="none"/><circle cx="17.5" cy="10.5" r="1.1" fill="#ffffff" stroke="none"/><circle cx="8.5" cy="7.5" r="1.1" fill="#ffffff" stroke="none"/><circle cx="6.5" cy="12.5" r="1.1" fill="#ffffff" stroke="none"/><path d="M12 2C6.5 2 2 6.5 2 12s4.5 10 10 10c.93 0 1.65-.75 1.65-1.69 0-.43-.18-.83-.44-1.12-.29-.29-.44-.65-.44-1.12a1.64 1.64 0 0 1 1.67-1.67h2c3.05 0 5.56-2.5 5.56-5.55C22 6.01 17.52 2 12 2Z"/>',
	"isolate": '<circle cx="12" cy="12" r="3"/><path d="M3 7V5a2 2 0 0 1 2-2h2"/><path d="M17 3h2a2 2 0 0 1 2 2v2"/><path d="M21 17v2a2 2 0 0 1-2 2h-2"/><path d="M7 21H5a2 2 0 0 1-2-2v-2"/>',
	"hide": '<path d="M10.73 5.08A10.43 10.43 0 0 1 12 5c7 0 10 7 10 7a13.16 13.16 0 0 1-1.67 2.68"/><path d="M6.61 6.61A13.53 13.53 0 0 0 2 12s3 7 10 7a9.74 9.74 0 0 0 5.39-1.61"/><line x1="2" y1="2" x2="22" y2="22"/>',
	"show_all": '<path d="M2 12s3-7 10-7 10 7 10 7-3 7-10 7-10-7-10-7Z"/><circle cx="12" cy="12" r="3"/>',
	"bounds": '<path d="M4 8V6a2 2 0 0 1 2-2h2"/><path d="M16 4h2a2 2 0 0 1 2 2v2"/><path d="M20 16v2a2 2 0 0 1-2 2h-2"/><path d="M8 20H6a2 2 0 0 1-2-2v-2"/><path d="M10 4h4" stroke-dasharray="2 2.5"/><path d="M10 20h4" stroke-dasharray="2 2.5"/><path d="M4 10v4" stroke-dasharray="2 2.5"/><path d="M20 10v4" stroke-dasharray="2 2.5"/>',
	"grid": '<rect x="3" y="3" width="18" height="18" rx="2"/><path d="M3 9h18"/><path d="M3 15h18"/><path d="M9 3v18"/><path d="M15 3v18"/>',
	"camera_snap": '<path d="M14.5 4h-5L7 7H4a2 2 0 0 0-2 2v9a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2V9a2 2 0 0 0-2-2h-3l-2.5-3Z"/><circle cx="12" cy="13" r="3"/>',
	"cam_orbit": '<circle cx="12" cy="12" r="2.2"/><ellipse cx="12" cy="12" rx="9" ry="4.2" transform="rotate(-32 12 12)"/><ellipse cx="12" cy="12" rx="9" ry="4.2" transform="rotate(32 12 12)"/>',
	"cam_fly": '<circle cx="6.5" cy="6.5" r="2.3"/><circle cx="17.5" cy="6.5" r="2.3"/><circle cx="6.5" cy="17.5" r="2.3"/><circle cx="17.5" cy="17.5" r="2.3"/><path d="M8.3 8.3 12 12m3.7-3.7L12 12m0 0-3.7 3.7M12 12l3.7 3.7"/><rect x="10.2" y="10.2" width="3.6" height="3.6" rx="1" fill="#ffffff" stroke="none"/>',
	"fly_speed": '<path d="m12 14 4-4"/><path d="M3.34 19a10 10 0 1 1 17.32 0"/>',
	"gizmo_translate": '<path d="M12 3v18"/><path d="M3 12h18"/><path d="m9 6 3-3 3 3"/><path d="m9 18 3 3 3-3"/><path d="m6 9-3 3 3 3"/><path d="m18 9 3 3-3 3"/>',
	"gizmo_rotate": '<path d="M21 12a9 9 0 1 1-2.64-6.36"/><path d="M21 3v6h-6"/>',
	"gizmo_scale": '<rect x="3" y="11" width="10" height="10" rx="1.5"/><path d="M13 11 20 4"/><path d="M15 4h5v5"/><path d="M10 4H5a2 2 0 0 0-2 2v2" stroke-dasharray="2 2"/>',

	# Left single-column tool rail (V1.9 index.html L304-399 & tool-rail.js)
	"browse": '<circle cx="12" cy="12" r="8"/><circle cx="12" cy="12" r="2.6"/><path d="M12 2.5v2.2M12 19.3v2.2M2.5 12h2.2M19.3 12h2.2"/>',
	"box": '<rect x="3.5" y="5" width="17" height="14" rx="2"/>',
	"lasso": '<path d="M7 15.5c-2.8-1.4-4-3.8-3.2-6.4.9-2.8 4.4-4.8 8.6-4.6 4.4.2 7.8 2.6 7.8 5.6 0 3.1-3.3 5.7-7.8 5.9-1.7.1-3.3-.2-4.6-.7"/><circle cx="7.4" cy="15.8" r="1.8"/><path d="M6.8 17.6c-.4 1.2-1.4 2.2-2.6 2.7"/>',
	"ellipse": '<ellipse cx="12" cy="12" rx="8.8" ry="6"/>',
	"polygon": '<polygon points="12 3.5 20 9.4 17 19.2 7 19.2 4 9.4"/>',
	"brush": '<path d="M18.4 4.6a2.1 2.1 0 0 1 3 3L11 18l-4.2 1.2L8 15 18.4 4.6Z"/><path d="M15.2 7.8 18.2 10.8"/>',
	"filter": '<path d="M12 3.2 14.3 9.7 20.8 12 14.3 14.3 12 20.8 9.7 14.3 3.2 12 9.7 9.7 12 3.2Z"/>',
	"eyedropper": '<path d="m18.5 3.5 2 2a1.8 1.8 0 0 1 0 2.6l-2.3 2.3-4.6-4.6 2.3-2.3a1.8 1.8 0 0 1 2.6 0Z"/><path d="m14.8 7.2-8.4 8.4a2.2 2.2 0 0 0-.6 1.2L5 20l3.2-.8c.4-.1.9-.3 1.2-.6l8.4-8.4"/>',
	"opacity": '<circle cx="12" cy="12" r="8"/><path d="M12 4a8 8 0 0 1 0 16Z" fill="#ffffff" stroke="none"/>',
	"size": '<path d="M15 4h5v5M9 20H4v-5M20 4l-6.5 6.5M4 20l6.5-6.5"/>',
	"semantic": '<path d="M12 3.2 14.3 9.7 20.8 12 14.3 14.3 12 20.8 9.7 14.3 3.2 12 9.7 9.7 12 3.2Z"/>',
	"floater": '<circle cx="12" cy="12" r="7.5" stroke-dasharray="3 3"/><circle cx="12" cy="12" r="2"/>',
	"connected": '<circle cx="6.5" cy="7.5" r="2.6"/><circle cx="17.5" cy="7.5" r="2.6"/><circle cx="12" cy="17.5" r="2.6"/><path d="M8.8 8.7 15.2 8.7M7.8 9.8 10.7 15.2M16.2 9.8 13.3 15.2"/>',
	"smart": '<rect x="6.5" y="6.5" width="11" height="11" rx="2" transform="rotate(45 12 12)"/><circle cx="12" cy="12" r="2.2"/>',
	"inpaint": '<rect x="6.5" y="6.5" width="11" height="11" rx="2" transform="rotate(45 12 12)"/><path d="M12 9.2v5.6M9.2 12h5.6"/>',
	"align": '<rect x="4" y="4" width="16" height="16" rx="2"/><path d="M12 4v16M4 12h16"/>',
	"auto_align": '<rect x="4" y="4" width="16" height="16" rx="2"/><path d="M12 4v16M4 12h16"/>',
	"vertical_align": '<path d="M12 3.5v17M8.5 7 12 3.5 15.5 7M8.5 17 12 20.5 15.5 17"/>',
	"plane_align": '<path d="M3.5 18.5h17"/><polygon points="7 15 12 6 17 15"/>',
	"opencv_flip": '<path d="M4 12h16" stroke-dasharray="2.5 2.5"/><path d="M12 3.5v6M9 6.5 12 3.5 15 6.5"/><path d="M12 20.5v-6M9 17.5 12 20.5 15 17.5"/>',
	"measure": '<path d="M4.5 16.5 16.5 4.5l3 3-12 12-3-3Z"/><path d="m11 10 1.8 1.8M8.3 12.7l1.8 1.8M13.7 7.3l1.8 1.8"/>',
	"scale_cal": '<path d="M4 17h16M6 17v-4M10 17v-2.5M14 17v-4M18 17v-2.5"/><path d="M7 9l5-4 5 4"/><path d="M12 5v7"/>',
	"local_space": '<circle cx="12" cy="12" r="8.5"/><polygon points="16.2 7.8 14 14 7.8 16.2 10 10 16.2 7.8"/>',
	"bounds_center": '<path d="M4.5 8.5V6a1.5 1.5 0 0 1 1.5-1.5h2.5M15.5 4.5H18A1.5 1.5 0 0 1 19.5 6v2.5M19.5 15.5V18a1.5 1.5 0 0 1-1.5 1.5h-2.5M8.5 19.5H6A1.5 1.5 0 0 1 4.5 18v-2.5"/><circle cx="12" cy="12" r="2.2"/><path d="M12 7.5v2.3M12 14.2v2.3M7.5 12h2.3M14.2 12h2.3"/>',

	# Right panel & Transform & Color Panel icons
	"pivot_edit": '<circle cx="12" cy="12" r="3"/><line x1="12" y1="2" x2="12" y2="6"/><line x1="12" y1="18" x2="12" y2="22"/><line x1="2" y1="12" x2="6" y2="12"/><line x1="18" y1="12" x2="22" y2="12"/>',
	"scale_lock": '<rect x="5" y="11" width="14" height="10" rx="2"/><path d="M8 11V7a4 4 0 0 1 8 0v4"/>',
	"scale_unlock": '<rect x="5" y="11" width="14" height="10" rx="2"/><path d="M8 11V7a4 4 0 0 1 7.4-2.1"/>',
	"trash": '<path d="M3 6h18"/><path d="M8 6V4a1 1 0 0 1 1-1h6a1 1 0 0 1 1 1v2"/><path d="M19 6l-1 14a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2L5 6"/>',
	"solo": '<circle cx="12" cy="12" r="7.5"/><circle cx="12" cy="12" r="2.6" fill="#ffffff" stroke="none"/>',
	"reset": '<path d="M3 12a9 9 0 1 0 3-6.7L3 8"/><path d="M3 3v5h5"/>',
	"chevron_down": '<path d="m6 9 6 6 6-6"/>',
	"chevron_up": '<path d="m6 15 6-6 6 6"/>',
	"chevron_right": '<path d="m9 6 6 6-6 6"/>',
	"check_sm": '<path d="M5 12.5 9.5 17 19 7.5"/>',
	"globe": '<circle cx="12" cy="12" r="9"/><path d="M3 12h18"/><path d="M12 3a13 13 0 0 1 0 18"/><path d="M12 3a13 13 0 0 0 0 18"/>',
	"curve": '<path d="M3 19C8 19 8 5 14 5c3 0 4 4 7 4"/><circle cx="8" cy="14" r="1.6" fill="#ffffff" stroke="none"/><circle cx="15" cy="6.5" r="1.6" fill="#ffffff" stroke="none"/>',
	"undo": '<path d="M3 7v6h6"/><path d="M21 17a9 9 0 0 0-9-9 9 9 0 0 0-6 2.3L3 13"/>',
	"redo": '<path d="M21 7v6h-6"/><path d="M3 17a9 9 0 0 1 9-9 9 9 0 0 1 6 2.3l3 2.7"/>',
	"fit_view": '<path d="M4 9V5a1 1 0 0 1 1-1h4"/><path d="M15 4h4a1 1 0 0 1 1 1v4"/><path d="M20 15v4a1 1 0 0 1-1 1h-4"/><path d="M9 20H5a1 1 0 0 1-1-1v-4"/><circle cx="12" cy="12" r="2.2"/>',
	"display_splat": '<circle cx="12" cy="12" r="7.2" stroke="#f97316" stroke-width="2.2"/>',
	"display_centers": '<circle cx="12" cy="12" r="4.5" fill="#f97316" stroke="none"/>',
	"display_rings": '<circle cx="12" cy="12" r="7.8" stroke="#f97316" stroke-width="1.7" stroke-dasharray="3.2 2.4"/><circle cx="12" cy="12" r="2.6" fill="#f97316" stroke="none"/>',
	"vol_box": '<path d="M12 3 20 7.5v9L12 21l-8-4.5v-9L12 3Z"/><path d="M12 12 20 7.5M12 12v9M12 12 4 7.5"/>',
	"vol_ellipsoid": '<circle cx="12" cy="12" r="8.5"/><ellipse cx="12" cy="12" rx="8.5" ry="3.6"/><ellipse cx="12" cy="12" rx="3.6" ry="8.5"/>',
	"vol_cylinder": '<ellipse cx="12" cy="6" rx="7" ry="2.8"/><path d="M5 6v12c0 1.55 3.13 2.8 7 2.8s7-1.25 7-2.8V6"/>',
	"vol_plane": '<polygon points="4 16 9 8 20 8 15 16"/>',
	"sky_clean": '<path d="M6.4 17.5h10.8a3.6 3.6 0 0 0 .45-7.17A5.1 5.1 0 0 0 7.75 9.1a3.7 3.7 0 0 0-1.35 8.4Z"/><path d="M18.8 3.2l.65 1.65 1.65.65-1.65.65-.65 1.65-.65-1.65-1.65-.65 1.65-.65z"/><path d="M4.2 20.2l3.2-3.2"/>',
}

static func get_icon(icon_name: String, px_size: int = 18) -> ImageTexture:
	var key := "%s_%d" % [icon_name, px_size]
	if _cache.has(key):
		return _cache[key]
	var body: String = SVG_BODIES.get(icon_name, SVG_BODIES["browse"])
	var svg := '<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 24 24" fill="none" stroke="#ffffff" stroke-width="1.85" stroke-linecap="round" stroke-linejoin="round">%s</svg>' % [px_size, px_size, body]
	var img := Image.new()
	var err := img.load_svg_from_string(svg, 1.0)
	if err != OK or img.is_empty():
		img = Image.create(px_size, px_size, false, Image.FORMAT_RGBA8)
	var tex := ImageTexture.create_from_image(img)
	_cache[key] = tex
	return tex
