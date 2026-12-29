shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

// Alpha-scissor instanced foliage card shader with per-instance COLOR.rgb tint,
// height-weighted wind sway keyed by MODEL_MATRIX[3].xyz, and soft backlight.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_disable;

uniform float alpha_scissor : hint_range(0.0, 1.0) = 0.44;
uniform float roughness_amount : hint_range(0.0, 1.0) = 0.82;
uniform float specular_amount : hint_range(0.0, 1.0) = 0.16;
uniform float backlight_strength : hint_range(0.0, 1.0) = 0.18;
uniform float normal_strength : hint_range(0.0, 2.0) = 0.65;
uniform float wind_speed = 1.15;
uniform float wind_strength = 0.16;
uniform bool enable_wind = true;


void vertex() {
	if (enable_wind) {
		vec3 inst_pos = MODEL_MATRIX[3].xyz;
		float phase = inst_pos.x * 0.13 + inst_pos.z * 0.17;
		float h_mask = clamp(VERTEX.y / 12.0, 0.0, 1.0);
		h_mask = h_mask * h_mask;

		float gust = sin(TIME * wind_speed + phase) * 0.65
			+ sin(TIME * wind_speed * 2.1 + phase * 1.9 + VERTEX.x * 0.45) * 0.35;
		VERTEX.x += gust * wind_strength * h_mask;
		VERTEX.z += cos(TIME * wind_speed * 0.82 + phase * 1.3) * wind_strength * 0.55 * h_mask;
	}
}


void fragment() {
	vec4 tex = texture(albedo_tex, UV);
	ALBEDO = tex.rgb * COLOR.rgb;
	ALPHA = tex.a;
	ALPHA_SCISSOR_THRESHOLD = alpha_scissor;
	METALLIC = 0.0;
	SPECULAR = specular_amount;
	ROUGHNESS = roughness_amount;
	BACKLIGHT = ALBEDO * backlight_strength;
	NORMAL_MAP = texture(normal_tex, UV).rgb;
	NORMAL_MAP_DEPTH = normal_strength;
}
