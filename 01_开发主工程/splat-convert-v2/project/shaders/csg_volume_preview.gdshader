shader_type spatial;
render_mode unshaded, cull_front, depth_test_disabled, depth_draw_never, blend_mix;

// Exact Analytical Ray-Cast RPN CSG Volume Preview Shader (ported 1:1 from V1.9 csg.js)
// Supports Box (0), Ellipsoid (1), +Y-up Cylinder (2), up to 24 primitives & 48 RPN ops,
// Perspective & Orthographic cameras, camera-inside-solid, smooth curved normals, and Jacobian crease/seam glow.

const int MAX_PRIMS = 24;
const int MAX_OPS   = 48;
const int MAX_HITS  = 48;

uniform int  u_prim_count = 0;
uniform int  u_op_count = 0;
uniform int  u_prim_kind[24];
uniform mat4 u_inv_matrices[24];
uniform int  u_ops[48];

uniform vec3  u_cam_pos = vec3(0.0);
uniform vec3  u_cam_forward = vec3(0.0, 0.0, -1.0);
uniform float u_is_ortho = 0.0;
uniform float u_ortho_ray_offset = 100.0;

varying vec3 v_world_pos;

void vertex() {
	vec4 wp = MODEL_MATRIX * vec4(VERTEX, 1.0);
	v_world_pos = wp.xyz;
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * wp;
}

bool point_in_prim(int idx, vec3 wp) {
	vec3 p = (u_inv_matrices[idx] * vec4(wp, 1.0)).xyz;
	int kind = u_prim_kind[idx];
	if (kind == 0) {
		return abs(p.x) <= 1.0 && abs(p.y) <= 1.0 && abs(p.z) <= 1.0;
	} else if (kind == 1) {
		return dot(p, p) <= 1.0;
	} else {
		return (p.x * p.x + p.z * p.z) <= 1.0 && abs(p.y) <= 1.0;
	}
}

bool eval_csg(vec3 wp) {
	bool st[16];
	int sp = 0;
	for (int i = 0; i < MAX_OPS; i++) {
		if (i >= u_op_count) break;
		int packed = u_ops[i];
		int op = packed & 3;
		if (op == 0) {
			int pidx = packed >> 2;
			if (sp < 16) st[sp++] = point_in_prim(pidx, wp);
		} else if (sp >= 2) {
			bool b = st[--sp];
			bool a = st[--sp];
			if (op == 1) st[sp++] = a || b;
			else if (op == 2) st[sp++] = a && !b;
			else st[sp++] = a && b;
		}
	}
	return sp > 0 ? st[sp - 1] : false;
}

bool intersect_prim(int idx, vec3 ro, vec3 rd, out float out_t0, out float out_t1) {
	mat4 inv_m = u_inv_matrices[idx];
	vec3 lo = (inv_m * vec4(ro, 1.0)).xyz;
	vec3 ld = (inv_m * vec4(rd, 0.0)).xyz;
	int kind = u_prim_kind[idx];

	if (kind == 0) {
		vec3 safe_d = vec3(
			ld.x >= 0.0 ? max(ld.x, 1e-8) : min(ld.x, -1e-8),
			ld.y >= 0.0 ? max(ld.y, 1e-8) : min(ld.y, -1e-8),
			ld.z >= 0.0 ? max(ld.z, 1e-8) : min(ld.z, -1e-8)
		);
		vec3 inv_d = 1.0 / safe_d;
		vec3 ta = (-1.0 - lo) * inv_d;
		vec3 tb = ( 1.0 - lo) * inv_d;
		vec3 tmin_v = min(ta, tb);
		vec3 tmax_v = max(ta, tb);
		out_t0 = max(max(tmin_v.x, tmin_v.y), tmin_v.z);
		out_t1 = min(min(tmax_v.x, tmax_v.y), tmax_v.z);
		return out_t1 > max(out_t0, 0.0);
	}
	if (kind == 1) {
		float a = dot(ld, ld);
		if (a < 1e-12) return false;
		float b = dot(lo, ld);
		float c = dot(lo, lo) - 1.0;
		float disc = b * b - a * c;
		if (disc <= 0.0) return false;
		float sq = sqrt(disc);
		out_t0 = (-b - sq) / a;
		out_t1 = (-b + sq) / a;
		return out_t1 > max(out_t0, 0.0);
	}
	// Strict +Y-up Cylinder: x^2 + z^2 <= 1, |y| <= 1
	float a = ld.x * ld.x + ld.z * ld.z;
	float b = lo.x * ld.x + lo.z * ld.z;
	float c = lo.x * lo.x + lo.z * lo.z - 1.0;
	float tc0 = -1e20, tc1 = 1e20;
	if (a < 1e-10) {
		if (c > 0.0) return false;
	} else {
		float disc = b * b - a * c;
		if (disc <= 0.0) return false;
		float sq = sqrt(disc);
		tc0 = (-b - sq) / a;
		tc1 = (-b + sq) / a;
	}
	float ty0 = -1e20, ty1 = 1e20;
	if (abs(ld.y) < 1e-8) {
		if (abs(lo.y) > 1.0) return false;
	} else {
		float ya = (-1.0 - lo.y) / ld.y;
		float yb = ( 1.0 - lo.y) / ld.y;
		ty0 = min(ya, yb);
		ty1 = max(ya, yb);
	}
	out_t0 = max(tc0, ty0);
	out_t1 = min(tc1, ty1);
	return out_t1 > max(out_t0, 0.0);
}

float prim_local_sdf(int kind, vec3 p) {
	if (kind == 0) {
		vec3 ap = abs(p);
		return max(max(ap.x, ap.y), ap.z) - 1.0;
	} else if (kind == 1) {
		return length(p) - 1.0;
	} else {
		return max(length(p.xz) - 1.0, abs(p.y) - 1.0);
	}
}

float compute_prim_crease_px(int idx, vec3 wp, vec3 dwp_x, vec3 dwp_y) {
	int kind = u_prim_kind[idx];
	if (kind == 1) return 1e6;
	mat4 inv_m = u_inv_matrices[idx];
	vec3 p = (inv_m * vec4(wp, 1.0)).xyz;
	mat3 m3 = mat3(inv_m);
	float dp = max(1e-5, max(length(m3 * dwp_x), length(m3 * dwp_y)));
	if (kind == 0) {
		vec3 ap = abs(p);
		float s2 = max(min(ap.x, ap.y), min(max(ap.x, ap.y), ap.z));
		return abs(1.0 - s2) / dp;
	}
	float d_rim = max(abs(1.0 - abs(p.y)), abs(1.0 - length(p.xz)));
	return d_rim / dp;
}

vec3 compute_world_normal(int idx, vec3 wp, vec3 rd) {
	mat4 inv_m = u_inv_matrices[idx];
	vec3 p = (inv_m * vec4(wp, 1.0)).xyz;
	int kind = u_prim_kind[idx];
	vec3 ln;
	if (kind == 0) {
		vec3 ap = abs(p);
		if (ap.x >= ap.y && ap.x >= ap.z) ln = vec3(p.x >= 0.0 ? 1.0 : -1.0, 0.0, 0.0);
		else if (ap.y >= ap.x && ap.y >= ap.z) ln = vec3(0.0, p.y >= 0.0 ? 1.0 : -1.0, 0.0);
		else ln = vec3(0.0, 0.0, p.z >= 0.0 ? 1.0 : -1.0);
	} else if (kind == 1) {
		ln = p;
	} else {
		float r = length(p.xz);
		if (abs(1.0 - abs(p.y)) < abs(1.0 - r)) ln = vec3(0.0, p.y >= 0.0 ? 1.0 : -1.0, 0.0);
		else ln = vec3(p.x, 0.0, p.z);
	}
	vec3 wn = vec3(dot(inv_m[0].xyz, ln), dot(inv_m[1].xyz, ln), dot(inv_m[2].xyz, ln));
	float wl = length(wn);
	wn = wl > 1e-8 ? (wn / wl) : -rd;
	if (dot(wn, rd) > 0.0) wn = -wn;
	return wn;
}

void fragment() {
	if (u_prim_count <= 0 || u_op_count <= 0) discard;
	vec3 ro;
	vec3 rd;
	if (u_is_ortho > 0.5) {
		rd = normalize(u_cam_forward);
		ro = v_world_pos - rd * u_ortho_ray_offset;
	} else {
		ro = u_cam_pos;
		vec3 diff = v_world_pos - u_cam_pos;
		float dl = length(diff);
		rd = dl > 1e-7 ? (diff / dl) : normalize(u_cam_forward);
	}

	float hit_t[48];
	int hit_p[48];
	int hit_cnt = 0;

	for (int i = 0; i < MAX_PRIMS; i++) {
		if (i >= u_prim_count) break;
		float t0, t1;
		if (intersect_prim(i, ro, rd, t0, t1)) {
			float a = max(0.0, t0);
			if (t1 > a + 1e-6 && hit_cnt + 2 <= MAX_HITS) {
				// Insertion sort t0
				int pos = hit_cnt;
				for (int j = hit_cnt; j > 0; j--) {
					if (hit_t[j - 1] > a) { hit_t[j] = hit_t[j - 1]; hit_p[j] = hit_p[j - 1]; pos = j - 1; }
					else break;
				}
				hit_t[pos] = a; hit_p[pos] = i; hit_cnt++;
				// Insertion sort t1
				pos = hit_cnt;
				for (int j = hit_cnt; j > 0; j--) {
					if (hit_t[j - 1] > t1) { hit_t[j] = hit_t[j - 1]; hit_p[j] = hit_p[j - 1]; pos = j - 1; }
					else break;
				}
				hit_t[pos] = t1; hit_p[pos] = i; hit_cnt++;
			}
		}
	}

	bool found_front = false;
	bool started_inside = false;
	bool prev_in = false;
	float front_t = 0.0;
	int front_prim = -1;
	float last_exit_t = 0.0;
	int last_exit_prim = -1;

	for (int k = 0; k < MAX_HITS - 1; k++) {
		if (k >= hit_cnt - 1) break;
		float ta = hit_t[k];
		float tb = hit_t[k + 1];
		float eps = max(1e-5, ta * 1e-4);
		if (tb - ta <= eps) continue;
		float tmid = 0.5 * (ta + tb);
		bool seg_in = eval_csg(ro + rd * tmid);
		if (!found_front) {
			if (!prev_in && seg_in) {
				if (ta <= 1e-4) started_inside = true;
				else { found_front = true; front_t = ta; front_prim = hit_p[k]; }
			} else if (started_inside && prev_in && !seg_in) {
				found_front = true; front_t = ta; front_prim = hit_p[k];
			}
		}
		if (seg_in) { last_exit_t = tb; last_exit_prim = hit_p[k + 1]; }
		prev_in = seg_in;
	}
	if (started_inside && !found_front && prev_in && last_exit_prim >= 0) {
		found_front = true; front_t = last_exit_t; front_prim = last_exit_prim;
	}

	vec3 front_n = vec3(0.0, 1.0, 0.0);
	vec3 hit_wp = v_world_pos;
	if (found_front && front_prim >= 0) {
		hit_wp = ro + rd * front_t;
		front_n = compute_world_normal(front_prim, hit_wp, rd);
	}

	float hit_f = found_front ? 1.0 : 0.0;
	float sil_fw = clamp(fwidth(hit_f), 0.0, 1.0);
	vec3 dwp_x = dFdx(hit_wp);
	vec3 dwp_y = dFdy(hit_wp);
	float px_world = max(1e-5, max(length(dwp_x), length(dwp_y)));
	float crease_px = (found_front && front_prim >= 0) ? compute_prim_crease_px(front_prim, hit_wp, dwp_x, dwp_y) : 1e6;

	float min_seam_px = 1e6;
	if (found_front && front_prim >= 0) {
		for (int j = 0; j < MAX_PRIMS; j++) {
			if (j >= u_prim_count) break;
			if (j == front_prim) continue;
			mat4 inv_j = u_inv_matrices[j];
			vec3 q = (inv_j * vec4(hit_wp, 1.0)).xyz;
			mat3 mj = mat3(inv_j);
			float dq = max(1e-5, max(length(mj * dwp_x), length(mj * dwp_y)));
			float dpx = abs(prim_local_sdf(u_prim_kind[j], q)) / dq;
			min_seam_px = min(min_seam_px, dpx);
		}
	}

	if (!found_front) discard;

	float ndotv = clamp(abs(dot(front_n, -rd)), 0.0, 1.0);
	vec3 fill_col = mix(vec3(0.84, 0.58, 0.28), vec3(0.72, 0.46, 0.20), ndotv * 0.58);
	float fill_a = mix(0.145, 0.085, ndotv * 0.68);
	if (started_inside) fill_a *= 0.72;

	float is_curved = (front_prim >= 0 && u_prim_kind[front_prim] != 0) ? 1.0 : 0.0;
	float curved_sil = is_curved * (1.0 - smoothstep(0.03, 0.16, ndotv));
	float seam_core = 1.0 - smoothstep(0.60, 1.80, min_seam_px);
	float crease_core = 1.0 - smoothstep(0.60, 1.75, crease_px);
	float edge_core = clamp(max(max(curved_sil * 0.85, sil_fw * 0.65), max(seam_core, crease_core * 0.88)), 0.0, 1.0);

	float seam_glow = pow(1.0 - smoothstep(0.5, 38.0, min_seam_px), 1.45);
	float crease_glow = pow(1.0 - smoothstep(0.5, 34.0, crease_px), 1.45);
	float curved_glow = is_curved * pow(1.0 - smoothstep(0.04, 0.68, ndotv), 1.55);
	float edge_glow = clamp(max(curved_glow * 0.72, max(seam_glow, crease_glow * 0.90)), 0.0, 1.0);

	vec3 col_glow = mix(fill_col, vec3(0.96, 0.74, 0.34), edge_glow * 0.62);
	float a_glow = mix(fill_a, 0.34, edge_glow * 0.82);

	ALBEDO = mix(col_glow, vec3(0.95, 0.82, 0.46), edge_core * 0.54);
	ALPHA = max(a_glow, edge_core * 0.56);
}
