shader_type sky;

// Atmospheric Rayleigh/Mie sky + raymarched 3D volumetric cumulus cloud layer.
// Exposed uniforms are driven by RaceEnvironmentController (dry sunny -> rain storm).

uniform float cloud_coverage : hint_range(0.0, 1.0) = 0.48;
uniform float cloud_density : hint_range(0.1, 2.5) = 0.85;
uniform float cloud_speed : hint_range(0.0, 0.1) = 0.014;
uniform float storm_darkness : hint_range(0.0, 1.0) = 0.0;

uniform vec3 sky_top_dry : source_color = vec3(0.14, 0.38, 0.78);
uniform vec3 sky_horizon_dry : source_color = vec3(0.58, 0.75, 0.94);
uniform vec3 sky_top_storm : source_color = vec3(0.11, 0.14, 0.19);
uniform vec3 sky_horizon_storm : source_color = vec3(0.26, 0.30, 0.35);

uniform vec3 ground_top_color : source_color = vec3(0.28, 0.36, 0.25);
uniform vec3 ground_bottom_color : source_color = vec3(0.10, 0.16, 0.09);

const float CLOUD_BASE = 950.0;
const float CLOUD_TOP = 2150.0;
const int PRIMARY_STEPS = 18;
const int LIGHT_STEPS = 3;


float hash13(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}


float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}


float noise3d(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);

	float n000 = hash13(i + vec3(0.0, 0.0, 0.0));
	float n100 = hash13(i + vec3(1.0, 0.0, 0.0));
	float n010 = hash13(i + vec3(0.0, 1.0, 0.0));
	float n110 = hash13(i + vec3(1.0, 1.0, 0.0));
	float n001 = hash13(i + vec3(0.0, 0.0, 1.0));
	float n101 = hash13(i + vec3(1.0, 0.0, 1.0));
	float n011 = hash13(i + vec3(0.0, 1.0, 1.0));
	float n111 = hash13(i + vec3(1.0, 1.0, 1.0));

	return mix(
		mix(mix(n000, n100, f.x), mix(n010, n110, f.x), f.y),
		mix(mix(n001, n101, f.x), mix(n011, n111, f.x), f.y),
		f.z
	);
}


float fbm_billow(vec3 p) {
	// Layered billowy cumulus shaping combining Perlin-like value FBM + inverted cellular puffs.
	float v = 0.0;
	float a = 0.55;
	for (int i = 0; i < 3; i++) {
		float n = noise3d(p);
		float billow = mix(n, 1.0 - abs(n * 2.0 - 1.0), 0.35);
		v += billow * a;
		p = p * 2.07 + vec3(13.1, 7.7, 5.3);
		a *= 0.48;
	}
	return v;
}


float sample_cloud_density(vec3 world_pos, float t_offset, bool with_detail) {
	float h = clamp((world_pos.y - CLOUD_BASE) / (CLOUD_TOP - CLOUD_BASE), 0.0, 1.0);
	if (h <= 0.0 || h >= 1.0) {
		return 0.0;
	}

	// Height gradient: flatter cloud bases, rounded billowy tops.
	float h_shape = smoothstep(0.0, 0.14, h) * smoothstep(1.0, 0.36, h);
	vec3 p = world_pos * 0.00052 + vec3(t_offset, 0.0, t_offset * 0.42);
	// Static aesthetic offset so our fixed GRID frame shows dramatic sculpted cumulus right ahead.
	p += vec3(1.85, 0.35, -0.65);

	float base = fbm_billow(p);
	float thresh = mix(0.75, 0.24, cloud_coverage);
	float d = smoothstep(thresh, thresh + 0.22, base) * h_shape;
	if (d <= 0.002) {
		return 0.0;
	}

	if (with_detail) {
		float erode = noise3d(p * 4.1 + vec3(0.0, t_offset * 0.25, 0.0));
		d = max(0.0, d - (1.0 - erode) * 0.22 * (1.0 - h * 0.30));
	}
	return d * cloud_density;
}


float hg_phase(float cos_theta, float g) {
	float g2 = g * g;
	return (1.0 - g2) / (4.0 * 3.14159265 * pow(max(0.01, 1.0 + g2 - 2.0 * g * cos_theta), 1.5));
}


void sky() {
	vec3 dir = normalize(EYEDIR);
	vec3 sun_dir = normalize(LIGHT0_DIRECTION);
	float cos_sun = dot(dir, sun_dir);

	// Atmospheric sky scattering (Rayleigh zenith-to-horizon gradient).
	float up_t = pow(clamp(dir.y, 0.0, 1.0), 0.55);
	vec3 top_col = mix(sky_top_dry, sky_top_storm, storm_darkness);
	vec3 hor_col = mix(sky_horizon_dry, sky_horizon_storm, storm_darkness);
	vec3 sky_col = mix(hor_col, top_col, up_t);

	// Mie forward sun scattering & clean solar disc (attenuated in storm mode).
	float sun_vis = 1.0 - storm_darkness * 0.88;
	float mie = pow(max(0.0, cos_sun), 10.0) * 0.26 + pow(max(0.0, cos_sun), 220.0) * 1.15;
	sky_col += vec3(1.0, 0.91, 0.76) * mie * sun_vis * smoothstep(-0.08, 0.10, dir.y);

	// Ground hemisphere for accurate PBR IBL lower bounce.
	if (dir.y < 0.0) {
		float g_t = pow(clamp(-dir.y, 0.0, 1.0), 0.45);
		vec3 g_col = mix(ground_top_color, ground_bottom_color, g_t);
		sky_col = mix(hor_col * 0.72, g_col, smoothstep(0.0, 0.22, -dir.y));
		COLOR = sky_col;
	} else {
		// Raymarch volumetric cumulus slab above the horizon.
		float horizon_mask = smoothstep(0.015, 0.19, dir.y);
		if (horizon_mask > 0.002 && cloud_coverage > 0.01) {
			float inv_y = 1.0 / max(dir.y, 0.08);
			float t_near = CLOUD_BASE * inv_y;
			float t_far = min(CLOUD_TOP * inv_y, t_near + 5200.0);
			float step_len = (t_far - t_near) / float(PRIMARY_STEPS);
			float jitter = hash12(SKY_COORDS * 512.0);
			float t = t_near + step_len * jitter;

			float t_drift = TIME * cloud_speed;
			float transmittance = 1.0;
			vec3 light_energy = vec3(0.0);

			// Anisotropic silver-lining phase near the sun direction.
			float phase = mix(0.65, hg_phase(cos_sun, 0.58) * 3.8, 0.48) * sun_vis;
			vec3 sun_col = mix(vec3(1.05, 0.97, 0.86), vec3(0.50, 0.55, 0.62), storm_darkness);
			vec3 amb_col = mix(vec3(0.54, 0.66, 0.84), vec3(0.20, 0.24, 0.29), storm_darkness);

			for (int i = 0; i < PRIMARY_STEPS; i++) {
				vec3 pos = dir * t;
				float d = sample_cloud_density(pos, t_drift, true);
				if (d > 0.003) {
					// Short light-march toward the sun for volumetric self-shadowing.
					float light_tau = 0.0;
					for (int j = 0; j < LIGHT_STEPS; j++) {
						vec3 lp = pos + sun_dir * (180.0 * float(j + 1));
						light_tau += sample_cloud_density(lp, t_drift, false) * 0.55;
					}
					float direct_lit = exp(-light_tau * 1.85);
					// Ambient occlusion darker near cloud bases for sculpted cumulus relief.
					float h_norm = clamp((pos.y - CLOUD_BASE) / (CLOUD_TOP - CLOUD_BASE), 0.0, 1.0);
					float amb_lit = mix(0.36, 1.0, h_norm);

					vec3 scatter = amb_col * amb_lit + sun_col * direct_lit * (0.76 + 0.56 * phase);
					float alpha = 1.0 - exp(-d * step_len * 0.00185);
					light_energy += transmittance * scatter * alpha;
					transmittance *= (1.0 - alpha);
					if (transmittance < 0.03) {
						break;
					}
				}
				t += step_len;
			}

			vec3 cloud_col = light_energy + sky_col * transmittance;
			sky_col = mix(sky_col, cloud_col, horizon_mask);
		}
		COLOR = sky_col;
	}
}
