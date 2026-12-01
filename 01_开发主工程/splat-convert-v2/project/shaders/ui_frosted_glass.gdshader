shader_type canvas_item;

// Splat Convert Studio V2.0 — Real-Time Vulkan Frosted Glass + Analytical SDF 1px Hairline Border
// Why analytical SDF? Godot's StyleBoxFlat 1px translucent border tessellation double-blends on
// 45-degree rounded corner arcs. Computing exact Euclidean sdRoundedBox() in fragment space gives
// a 100% mathematically uniform 1.0px border around every corner (matching CSS/Skia/CoreAnimation),
// subpixel-perfect AA corners, and silky Gaussian drop shadows!

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear_mipmap;
uniform float blur_lod : hint_range(0.0, 5.0) = 2.4;
uniform float blur_radius_px : hint_range(0.0, 8.0) = 2.4;
uniform float tint_strength : hint_range(0.0, 1.0) = 0.84;
uniform float corner_radius_px : hint_range(0.0, 32.0) = 12.0;
uniform vec4 border_color : source_color = vec4(1.0, 1.0, 1.0, 0.095);
uniform float shadow_max_alpha : hint_range(0.05, 0.6) = 0.22;

float sd_rounded_box(vec2 p, vec2 half_sz, float r) {
	vec2 q = abs(p) - (half_sz - vec2(r));
	return length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - r;
}

void fragment() {
	vec4 orig = COLOR;
	float max_c = max(orig.r, max(orig.g, orig.b));

	// 1. Drop-shadow geometry (pure black, low alpha) -> smooth Gaussian-like soft falloff
	if (max_c < 0.025 && orig.a < 0.45) {
		float t = clamp(orig.a / max(0.01, shadow_max_alpha), 0.0, 1.0);
		float soft = t * t * (3.0 - 2.0 * t);
		COLOR = vec4(0.0, 0.0, 0.0, soft * shadow_max_alpha);
	}
	// 2. Panel interior fill (StyleBoxFlat bw=0) -> frosted glass + exact 1.0px analytical SDF border!
	else {
		// Reconstruct exact panel pixel dimensions from screen-space UV derivatives
		float px_w = 1.0 / max(length(vec2(dFdx(UV.x), dFdy(UV.x))), 1e-5);
		float px_h = 1.0 / max(length(vec2(dFdx(UV.y), dFdy(UV.y))), 1e-5);
		vec2 half_sz = vec2(px_w, px_h) * 0.5;
		vec2 p = (UV - vec2(0.5)) * vec2(px_w, px_h);
		float r = min(corner_radius_px, min(half_sz.x, half_sz.y));
		float sdf = sd_rounded_box(p, half_sz, r);

		// Subpixel-perfect rounded-rect outer alpha (strictly uniform on all angles!)
		float shape_a = 1.0 - smoothstep(-0.55, 0.45, sdf);
		// Exact 1.0px uniform hairline border strictly inside the outer edge
		float border_a = smoothstep(-1.45, -0.55, sdf) * shape_a;

		vec2 px = SCREEN_PIXEL_SIZE * blur_radius_px;
		vec3 s = textureLod(screen_texture, SCREEN_UV, blur_lod).rgb * 0.24;
		s += textureLod(screen_texture, SCREEN_UV + vec2( px.x,  px.y), blur_lod).rgb * 0.11;
		s += textureLod(screen_texture, SCREEN_UV + vec2(-px.x,  px.y), blur_lod).rgb * 0.11;
		s += textureLod(screen_texture, SCREEN_UV + vec2( px.x, -px.y), blur_lod).rgb * 0.11;
		s += textureLod(screen_texture, SCREEN_UV + vec2(-px.x, -px.y), blur_lod).rgb * 0.11;
		s += textureLod(screen_texture, SCREEN_UV + vec2( px.x * 1.6, 0.0), blur_lod).rgb * 0.08;
		s += textureLod(screen_texture, SCREEN_UV + vec2(-px.x * 1.6, 0.0), blur_lod).rgb * 0.08;
		s += textureLod(screen_texture, SCREEN_UV + vec2(0.0,  px.y * 1.6), blur_lod).rgb * 0.08;
		s += textureLod(screen_texture, SCREEN_UV + vec2(0.0, -px.y * 1.6), blur_lod).rgb * 0.08;

		vec3 glass_rgb = mix(s, orig.rgb, tint_strength);
		vec3 final_rgb = mix(glass_rgb, border_color.rgb, border_a * border_color.a);
		COLOR = vec4(final_rgb, shape_a);
	}
}
