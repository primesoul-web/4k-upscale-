shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Layered asphalt PBR shader with distance-faded fine aggregate normal,
// macro tarmac undulations/tire grooves, world-XZ procedural puddle mask,
// porous wet darkening, mirror roughness, and concentric raindrop ripples.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D roughness_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D fine_normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D macro_normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;

uniform float fine_normal_strength : hint_range(0.0, 3.0) = 1.15;
uniform float macro_normal_strength : hint_range(0.0, 3.0) = 0.82;
uniform float fine_uv_scale = 7.5;
uniform float macro_uv_scale = 1.0;
uniform float normal_fade_start = 6.0;
uniform float normal_fade_end = 55.0;
uniform float specular_amount : hint_range(0.0, 1.0) = 0.35;

// Step 8: Rain & Puddle uniforms driven by RaceEnvironmentController.
uniform float track_wetness : hint_range(0.0, 1.0) = 1.0;
uniform float puddle_coverage : hint_range(0.0, 1.0) = 0.54;
uniform float puddle_scale = 0.085;
uniform float ripple_strength : hint_range(0.0, 2.0) = 0.65;
uniform float ripple_speed : hint_range(0.0, 5.0) = 1.6;

// Lightweight analytical wet reflection fallback when running without Forward+ SSR (OpenGL3 / PERFORMANCE).
uniform bool compat_reflection_fallback = false;
uniform vec3 fallback_sky_zenith : source_color = vec3(0.18, 0.22, 0.28);
uniform vec3 fallback_sky_horizon : source_color = vec3(0.32, 0.37, 0.44);
uniform vec4 tail_glow_0 = vec4(0.0);
uniform vec4 tail_glow_1 = vec4(0.0);
uniform vec4 tail_glow_2 = vec4(0.0);
uniform vec4 tail_glow_3 = vec4(0.0);

varying vec3 world_pos;


void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}


vec3 unpack_normal_scaled(vec3 sample_rgb, float strength) {
	vec3 n = sample_rgb * 2.0 - 1.0;
	n.xy *= strength;
	return normalize(n);
}


vec3 blend_rnm(vec3 n_base, vec3 n_detail) {
	vec3 t = n_base + vec3(0.0, 0.0, 1.0);
	vec3 u = n_detail * vec3(-1.0, -1.0, 1.0);
	return normalize(t * dot(t, u) - u * t.z);
}


float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}


vec2 hash22(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx + p3.yz) * p3.zy);
}


float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash12(i + vec2(0.0, 0.0));
	float b = hash12(i + vec2(1.0, 0.0));
	float c = hash12(i + vec2(0.0, 1.0));
	float d = hash12(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}


float puddle_fbm(vec2 p) {
	float v = 0.0;
	float a = 0.52;
	mat2 rot = mat2(vec2(0.80, -0.60), vec2(0.60, 0.80));
	for (int i = 0; i < 4; i++) {
		v += value_noise(p) * a;
		p = rot * p * 2.08 + vec2(11.3, 7.1);
		a *= 0.48;
	}
	return v;
}


vec2 ripple_layer(vec2 xz, float scale, float t_anim, float seed_shift) {
	vec2 uv = xz * scale;
	vec2 cell = floor(uv);
	vec2 local = fract(uv);
	vec2 grad = vec2(0.0);

	// 3x3 neighborhood allows expanding rings to cross cell borders seamlessly.
	for (int dy = -1; dy <= 1; dy++) {
		for (int dx = -1; dx <= 1; dx++) {
			vec2 nb = cell + vec2(float(dx), float(dy));
			vec2 rnd = hash22(nb + seed_shift);
			vec2 drop_center = vec2(float(dx), float(dy)) + mix(vec2(0.22), vec2(0.78), rnd);
			float phase = fract(t_anim * (0.42 + rnd.x * 0.25) + rnd.y * 6.28318);
			vec2 diff = local - drop_center;
			float dist = length(diff);
			float ring_r = phase * 0.85;
			float band = 1.0 - smoothstep(0.0, 0.16, abs(dist - ring_r));
			float fade = (1.0 - phase) * (1.0 - phase);
			float wave = cos((dist - ring_r) * 48.0) * sin((dist - ring_r) * 12.0 + 1.57);
			float env = band * fade * smoothstep(0.015, 0.075, dist);
			grad += (diff / max(dist, 0.001)) * wave * env;
		}
	}
	return grad;
}


void fragment() {
	vec3 dry_albedo = texture(albedo_tex, UV).rgb;
	float dry_rough = texture(roughness_tex, UV).r;

	// In Godot spatial shaders, VERTEX in fragment() is view-space position => camera distance in meters.
	float cam_dist = length(VERTEX);
	float fine_fade = 1.0 - smoothstep(normal_fade_start, max(normal_fade_start + 0.01, normal_fade_end), cam_dist);

	vec3 n_macro = unpack_normal_scaled(texture(macro_normal_tex, UV * vec2(1.0, macro_uv_scale)).rgb, macro_normal_strength);
	vec3 n_fine = unpack_normal_scaled(texture(fine_normal_tex, UV * fine_uv_scale).rgb, fine_normal_strength * fine_fade);
	vec3 n_asphalt = blend_rnm(n_macro, n_fine);

	// World-XZ multi-octave puddle mask elongated along the road travel direction.
	vec2 p_uv = world_pos.xz * vec2(puddle_scale * 1.15, puddle_scale * 0.52);
	float n_puddle = puddle_fbm(p_uv + vec2(3.7, -1.9));

	// Slight pooling bias in longitudinal wheel-track ruts (UV.x around 0.28 and 0.72) and subtle center sheen.
	float rut_l = exp(-pow((UV.x - 0.30) * 6.5, 2.0));
	float rut_r = exp(-pow((UV.x - 0.70) * 6.5, 2.0));
	float rut_c = exp(-pow((UV.x - 0.50) * 4.5, 2.0)) * 0.55;
	float edge_drain = smoothstep(0.02, 0.14, UV.x) * smoothstep(0.98, 0.86, UV.x);
	float puddle_field = (n_puddle + (rut_l + rut_r) * 0.12 + rut_c * 0.08) * mix(0.72, 1.0, edge_drain);

	float thresh = mix(0.76, 0.38, puddle_coverage);
	float raw_puddle = smoothstep(thresh, thresh + 0.10, puddle_field);
	float wetness = clamp(track_wetness, 0.0, 1.0);
	float puddle_mask = raw_puddle * smoothstep(0.05, 0.75, wetness);

	// Porous asphalt darkening: ~29% on damp tarmac, ~39% inside standing puddles (dark slate, not black coal).
	vec3 damp_albedo = dry_albedo * mix(1.0, 0.71, wetness);
	vec3 puddle_albedo = dry_albedo * mix(1.0, 0.61, wetness) * vec3(0.95, 0.98, 1.04);
	vec3 albedo = mix(damp_albedo, puddle_albedo, puddle_mask);

	// Mirror roughness: ~0.25 satin damp margins, ~0.032 glassy standing puddles for crisp puddle edge sheen.
	float damp_rough = mix(dry_rough, 0.25, wetness);
	float rough = mix(damp_rough, 0.032, puddle_mask);
	float spec = mix(specular_amount, 0.68, wetness);

	// Flatten aggregate normals inside puddles, preserving damp stone grit outside them.
	float normal_keep = mix(mix(1.0, 0.68, wetness), 0.05, puddle_mask);
	vec3 n_final = normalize(vec3(n_asphalt.xy * normal_keep, n_asphalt.z));

	// Concentric raindrop ripples inside puddles (non-zero phase offset ensures rings show at t=0.00s).
	if (puddle_mask > 0.01 && ripple_strength > 0.001) {
		float ripple_fade = 1.0 - smoothstep(10.0, 56.0, cam_dist);
		if (ripple_fade > 0.005) {
			float t_anim = TIME * ripple_speed + 3.71;
			vec2 r1 = ripple_layer(world_pos.xz, 1.15, t_anim, 1.7);
			vec2 r2 = ripple_layer(world_pos.xz, 1.72, t_anim * 1.12 + 1.4, 29.3);
			vec2 ripple_xy = (r1 * 0.60 + r2 * 0.42) * ripple_strength * puddle_mask * ripple_fade;
			n_final = normalize(vec3(n_final.xy + ripple_xy, n_final.z));
		}
	}

	ALBEDO = albedo;
	ROUGHNESS = rough;
	METALLIC = 0.0;
	SPECULAR = spec;
	NORMAL_MAP = n_final * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 1.0;

	if (compat_reflection_fallback && wetness > 0.05) {
		// Cheap analytical Fresnel sky reflection + stretched crimson taillight sheen for OpenGL3/No-SSR.
		float ndv = max(dot(normalize(NORMAL), normalize(VIEW)), 0.0);
		float fres = mix(0.06, 0.85, pow(1.0 - ndv, 3.6));
		vec3 refl_view = reflect(-normalize(VIEW), normalize(NORMAL));
		vec3 refl_world = normalize((INV_VIEW_MATRIX * vec4(refl_view, 0.0)).xyz + vec3(n_final.x * 0.14, 0.0, n_final.y * 0.14));
		vec3 sky_refl = mix(fallback_sky_horizon, fallback_sky_zenith, clamp(refl_world.y * 1.4, 0.0, 1.0));
		float puddle_sheen = mix(0.22, 1.0, puddle_mask) * wetness;
		vec3 em = sky_refl * fres * puddle_sheen * 0.85;

		vec4 tg[4];
		tg[0] = tail_glow_0;
		tg[1] = tail_glow_1;
		tg[2] = tail_glow_2;
		tg[3] = tail_glow_3;
		float red_sum = 0.0;
		for (int i = 0; i < 4; i++) {
			if (tg[i].w > 0.001) {
				vec2 d = world_pos.xz - tg[i].xz;
				// Stretch reflection behind the rear bumper along the track straight.
				float z_off = d.y;
				if (z_off > -0.4 && z_off < 11.5) {
					float rx = d.x / (0.95 + max(0.0, z_off) * 0.09);
					float rz = (z_off - 1.4) / 3.6;
					red_sum += exp(-(rx * rx * 1.8 + rz * rz * 0.95)) * tg[i].w;
				}
			}
		}
		em += vec3(1.0, 0.04, 0.08) * red_sum * 0.65 * mix(0.28, 0.95, puddle_mask) * (0.45 + 0.55 * fres) * wetness;
		EMISSION = em;
	}
}
