shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_never;

// Infinite +Y-up XZ (Y=0) Reference Grid with continuous Logarithmic Decade LOD
// (0.1m -> 1m -> 10m -> 100m -> 1000m), Nyquist anti-moiré fade, grazing fade, crimson +X & cobalt +Z axes.

uniform float u_fade_dist = 240.0;
uniform float u_grid_level = 0.0; // integer floor(log10(scale)) in [-1.0 .. 2.0]
uniform float u_grid_frac = 0.0;  // smooth [0..1] crossfade fraction to next decade
uniform vec3 u_cam_pos = vec3(0.0);

varying vec3 v_world_pos;

void vertex() {
	vec4 wp = MODEL_MATRIX * vec4(VERTEX, 1.0);
	v_world_pos = wp.xyz;
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * wp;
}

float grid_line(vec2 coord, float scale) {
	vec2 p = coord / max(scale, 1e-4);
	vec2 deriv = fwidth(p);
	vec2 g = abs(fract(p - 0.5) - 0.5) / max(deriv, vec2(1e-5));
	float line = min(g.x, g.y);
	float nyquist = 1.0 - smoothstep(0.32, 0.72, max(deriv.x, deriv.y));
	return (1.0 - min(line, 1.0)) * nyquist;
}

void fragment() {
	vec2 xz = v_world_pos.xz;
	vec3 to_pt = v_world_pos - u_cam_pos;
	float dist = length(to_pt);
	float fade_d = max(12.0, u_fade_dist);
	float dist_fade = 1.0 - smoothstep(fade_d * 0.22, fade_d, dist);
	if (dist_fade <= 0.002) discard;

	// Grazing-angle anti-shimmer fade near horizon
	float cos_ang = abs(to_pt.y) / max(dist, 1e-4);
	float graze_fade = smoothstep(0.015, 0.085, cos_ang);

	// 3 continuous decade scales (10^k, 10^(k+1), 10^(k+2)) spanning 0.1m .. 1000m
	float s0 = pow(10.0, u_grid_level);
	float s1 = s0 * 10.0;
	float s2 = s0 * 100.0;

	float w0 = (1.0 - u_grid_frac) * 0.15;
	float w1 = mix(0.24, 0.15, u_grid_frac);
	float w2 = mix(0.32, 0.28, u_grid_frac);

	float g0 = grid_line(xz, s0) * w0;
	float g1 = grid_line(xz, s1) * w1;
	float g2 = grid_line(xz, s2) * w2;
	float g_alpha = max(g0, max(g1, g2)) * graze_fade;

	vec3 col = vec3(0.46, 0.51, 0.59);
	// Crimson +X axis (z == 0) & Cobalt +Z axis (x == 0)
	float dz = abs(xz.y) / max(fwidth(xz.y), 1e-4);
	float dx = abs(xz.x) / max(fwidth(xz.x), 1e-4);
	float x_axis = (1.0 - smoothstep(0.75, 1.75, dz)) * graze_fade;
	float z_axis = (1.0 - smoothstep(0.75, 1.75, dx)) * graze_fade;

	if (x_axis > 0.04) {
		col = mix(col, vec3(0.92, 0.26, 0.28), x_axis);
		g_alpha = max(g_alpha, x_axis * 0.72);
	}
	if (z_axis > 0.04) {
		col = mix(col, vec3(0.24, 0.52, 0.96), z_axis);
		g_alpha = max(g_alpha, z_axis * 0.72);
	}

	float final_a = g_alpha * dist_fade;
	if (final_a < 0.008) discard;
	ALBEDO = col;
	ALPHA = final_a;
}
