shader_type sky;
render_mode use_half_res_pass;

// Optimized atmospheric Rayleigh/Mie sky + hardware-texture volumetric clouds.
// - AT_CUBEMAP_PASS: skips cloud raymarching completely (fast analytical sky/storm radiance).
// - AT_HALF_RES_PASS: runs 1/4-pixel raymarched cloud slab OR 2-layer parallax fast-path (OpenGL3/PERFORMANCE).
// - Full-res pass: crisp Rayleigh/Mie sky + sun disc composited cleanly with HALF_RES_COLOR.

uniform sampler2D cloud_noise_tex : hint_default_white, filter_linear_mipmap, repeat_enable;

uniform float cloud_coverage : hint_range(0.0, 1.0) = 0.48;
uniform float cloud_density : hint_range(0.1, 2.5) = 0.85;
uniform float cloud_speed : hint_range(0.0, 0.1) = 0.014;
uniform float storm_darkness : hint_range(0.0, 1.0) = 0.0;
uniform bool fast_clouds = false;
uniform int cloud_steps : hint_range(4, 20) = 12;

uniform vec3 sky_top_dry : source_color = vec3(0.14, 0.38, 0.78);
uniform vec3 sky_horizon_dry : source_color = vec3(0.58, 0.75, 0.94);
uniform vec3 sky_top_storm : source_color = vec3(0.11, 0.14, 0.19);
uniform vec3 sky_horizon_storm : source_color = vec3(0.26, 0.30, 0.35);

uniform vec3 ground_top_color : source_color = vec3(0.28, 0.36, 0.25);
uniform vec3 ground_bottom_color : source_color = vec3(0.10, 0.16, 0.09);

const float CLOUD_BASE = 950.0;
const float CLOUD_TOP = 2150.0;
const int LIGHT_STEPS = 2;


float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}


float hg_phase(float cos_theta, float g) {
	float g2 = g * g;
	return (1.0 - g2) / (4.0 * 3.14159265 * pow(max(0.01, 1.0 + g2 - 2.0 * g * cos_theta), 1.5));
}


float sample_cloud_tex(vec3 world_pos, float t_offset, bool with_detail) {
	float h = clamp((world_pos.y - CLOUD_BASE) / (CLOUD_TOP - CLOUD_BASE), 0.0, 1.0);
	if (h <= 0.0 || h >= 1.0) {
		return 0.0;
	}

	// Height gradient: flatter cloud bases, rounded billowy tops.
	float h_shape = smoothstep(0.0, 0.14, h) * smoothstep(1.0, 0.34, h);
	vec2 uv_base = world_pos.xz * 0.00016 + vec2(t_offset * 0.24, t_offset * 0.10) + vec2(0.32, -0.18);
	// Vertical parallax shear fakes 3D depth across slab slices using 1 hardware-filtered tap.
	vec2 slice_shift = vec2(0.19, 0.11) * h;
	vec4 n0 = textureLod(cloud_noise_tex, uv_base + slice_shift, 0.0);

	float shape = n0.r * 0.64 + n0.g * 0.36;
	// Match visual coverage of the original procedural cumulus curve across dry & storm modes.
	float thresh = mix(0.70, 0.22, cloud_coverage);
	float d = smoothstep(thresh, thresh + 0.24, shape) * h_shape;
	if (d <= 0.002) {
		return 0.0;
	}

	if (with_detail) {
		vec4 n1 = textureLod(cloud_noise_tex, uv_base * 2.35 - slice_shift * 0.7 + vec2(0.0, t_offset * 0.05), 0.0);
		float erode = n1.b * 0.65 + n1.a * 0.35;
		d = max(0.0, d - (1.0 - erode) * 0.24 * (1.0 - h * 0.30));
	}
	return d * cloud_density;
}


vec3 eval_base_sky(vec3 dir, float cos_sun, float sun_vis) {
	float up_t = pow(clamp(dir.y, 0.0, 1.0), 0.55);
	vec3 top_col = mix(sky_top_dry, sky_top_storm, storm_darkness);
	vec3 hor_col = mix(sky_horizon_dry, sky_horizon_storm, storm_darkness);
	vec3 sky_col = mix(hor_col, top_col, up_t);

	float mie = pow(max(0.0, cos_sun), 10.0) * 0.26 + pow(max(0.0, cos_sun), 220.0) * 1.15;
	sky_col += vec3(1.0, 0.91, 0.76) * mie * sun_vis * smoothstep(-0.08, 0.10, dir.y);
	return sky_col;
}


vec4 eval_fast_parallax_clouds(vec3 dir, vec3 sun_dir, float cos_sun, float sun_vis, float horizon_mask) {
	float inv_y = 1.0 / max(dir.y, 0.10);
	float t_drift = TIME * cloud_speed;
	vec2 uv1 = dir.xz * inv_y * 0.22 + vec2(t_drift * 0.24, t_drift * 0.10) + vec2(0.32, -0.18);
	vec2 uv2 = dir.xz * inv_y * 0.41 + vec2(t_drift * 0.38, -t_drift * 0.14) + vec2(0.11, 0.47);
	vec2 sun_uv = sun_dir.xz * 0.055;

	vec4 c1 = texture(cloud_noise_tex, uv1);
	vec4 c2 = texture(cloud_noise_tex, uv2);
	float base = c1.r * 0.58 + c1.g * 0.24 + c2.a * 0.18;
	float thresh = mix(0.68, 0.22, cloud_coverage);
	float cov = smoothstep(thresh, thresh + 0.26, base);

	// Cheap directional offset sample for self-shadowed cloud undersides & bright sunlit tops.
	float toward_sun = texture(cloud_noise_tex, uv1 + sun_uv).r * 0.65 + c2.b * 0.35;
	float lit = clamp(0.45 + (base - toward_sun) * 2.4, 0.22, 1.0);

	float phase = mix(0.68, hg_phase(cos_sun, 0.55) * 3.2, 0.46) * sun_vis;
	vec3 sun_col = mix(vec3(1.05, 0.97, 0.86), vec3(0.50, 0.55, 0.62), storm_darkness);
	vec3 amb_col = mix(vec3(0.54, 0.66, 0.84), vec3(0.22, 0.26, 0.31), storm_darkness);
	vec3 scatter = amb_col * mix(0.46, 1.0, lit) + sun_col * lit * (0.70 + 0.52 * phase);

	float alpha = clamp(cov * mix(0.75, 0.96, storm_darkness) * clamp(cloud_density * 0.95, 0.4, 1.0), 0.0, 0.98) * horizon_mask;
	return vec4(scatter * alpha, alpha);
}


void sky() {
	vec3 dir = normalize(EYEDIR);
	vec3 sun_dir = normalize(LIGHT0_DIRECTION);
	float cos_sun = dot(dir, sun_dir);
	float sun_vis = 1.0 - storm_darkness * 0.88;

	if (AT_CUBEMAP_PASS) {
		// Fast analytical radiance cubemap (no raymarching) for identical ambient/clearcoat reflections.
		if (dir.y < 0.0) {
			vec3 hor_col = mix(sky_horizon_dry, sky_horizon_storm, storm_darkness);
			float g_t = pow(clamp(-dir.y, 0.0, 1.0), 0.45);
			vec3 g_col = mix(ground_top_color, ground_bottom_color, g_t);
			COLOR = mix(hor_col * 0.72, g_col, smoothstep(0.0, 0.22, -dir.y));
		} else {
			vec3 sky_col = eval_base_sky(dir, cos_sun, sun_vis);
			float overcast_lift = smoothstep(0.02, 0.40, dir.y) * cloud_coverage * (1.0 - storm_darkness * 0.65);
			vec3 cloud_radiance = mix(vec3(0.82, 0.87, 0.94), vec3(0.24, 0.28, 0.34), storm_darkness);
			COLOR = mix(sky_col, cloud_radiance, clamp(overcast_lift * 0.52 + storm_darkness * 0.55, 0.0, 0.82));
		}
	} else if (AT_HALF_RES_PASS) {
		float horizon_mask = smoothstep(0.015, 0.19, dir.y);
		if (dir.y <= 0.0 || horizon_mask <= 0.002 || cloud_coverage <= 0.01) {
			COLOR = vec3(0.0);
			ALPHA = 0.0;
		} else if (fast_clouds) {
			vec4 fc = eval_fast_parallax_clouds(dir, sun_dir, cos_sun, sun_vis, horizon_mask);
			COLOR = fc.rgb;
			ALPHA = fc.a;
		} else {
			int steps = clamp(cloud_steps, 4, 20);
			float inv_y = 1.0 / max(dir.y, 0.08);
			float t_near = CLOUD_BASE * inv_y;
			float t_far = min(CLOUD_TOP * inv_y, t_near + 5200.0);
			float step_len = (t_far - t_near) / float(steps);
			float jitter = hash12(SKY_COORDS * 512.0);
			float t = t_near + step_len * jitter;

			float t_drift = TIME * cloud_speed;
			float transmittance = 1.0;
			vec3 light_energy = vec3(0.0);

			float phase = mix(0.65, hg_phase(cos_sun, 0.58) * 3.8, 0.48) * sun_vis;
			vec3 sun_col = mix(vec3(1.05, 0.97, 0.86), vec3(0.50, 0.55, 0.62), storm_darkness);
			vec3 amb_col = mix(vec3(0.54, 0.66, 0.84), vec3(0.20, 0.24, 0.29), storm_darkness);

			for (int i = 0; i < 20; i++) {
				if (i >= steps) {
					break;
				}
				vec3 pos = dir * t;
				float d = sample_cloud_tex(pos, t_drift, true);
				if (d > 0.003) {
					float light_tau = 0.0;
					for (int j = 0; j < LIGHT_STEPS; j++) {
						vec3 lp = pos + sun_dir * (240.0 * float(j + 1));
						light_tau += sample_cloud_tex(lp, t_drift, false) * 0.72;
					}
					float direct_lit = exp(-light_tau * 1.80);
					float h_norm = clamp((pos.y - CLOUD_BASE) / (CLOUD_TOP - CLOUD_BASE), 0.0, 1.0);
					float amb_lit = mix(0.38, 1.0, h_norm);

					vec3 scatter = amb_col * amb_lit + sun_col * direct_lit * (0.76 + 0.56 * phase);
					float alpha = 1.0 - exp(-d * step_len * 0.00185);
					light_energy += transmittance * scatter * alpha;
					transmittance *= (1.0 - alpha);
					if (transmittance < 0.04) {
						break;
					}
				}
				t += step_len;
			}

			float total_alpha = clamp((1.0 - transmittance) * horizon_mask, 0.0, 1.0);
			COLOR = light_energy * horizon_mask;
			ALPHA = total_alpha;
		}
	} else {
		if (dir.y < 0.0) {
			vec3 hor_col = mix(sky_horizon_dry, sky_horizon_storm, storm_darkness);
			float g_t = pow(clamp(-dir.y, 0.0, 1.0), 0.45);
			vec3 g_col = mix(ground_top_color, ground_bottom_color, g_t);
			COLOR = mix(hor_col * 0.72, g_col, smoothstep(0.0, 0.22, -dir.y));
		} else {
			vec3 sky_col = eval_base_sky(dir, cos_sun, sun_vis);
			COLOR = sky_col * (1.0 - HALF_RES_COLOR.a) + HALF_RES_COLOR.rgb;
		}
	}
}
