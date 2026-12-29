shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Tree trunk bark shader with subtle matching height-weighted wind sway pinned at Y=0.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;

uniform float roughness_amount : hint_range(0.0, 1.0) = 0.92;
uniform float specular_amount : hint_range(0.0, 1.0) = 0.12;
uniform float normal_strength : hint_range(0.0, 2.0) = 0.85;
uniform float uv_scale = 2.0;
uniform float wind_speed = 1.15;
uniform float wind_strength = 0.06;
uniform bool enable_wind = true;


void vertex() {
	if (enable_wind) {
		vec3 inst_pos = MODEL_MATRIX[3].xyz;
		float phase = inst_pos.x * 0.13 + inst_pos.z * 0.17;
		float h_mask = clamp(VERTEX.y / 12.0, 0.0, 1.0);
		h_mask = h_mask * h_mask;

		float gust = sin(TIME * wind_speed + phase) * 0.65;
		VERTEX.x += gust * wind_strength * h_mask;
		VERTEX.z += cos(TIME * wind_speed * 0.82 + phase * 1.3) * wind_strength * 0.55 * h_mask;
	}
}


void fragment() {
	vec2 uv_tiled = UV * uv_scale;
	ALBEDO = texture(albedo_tex, uv_tiled).rgb;
	METALLIC = 0.0;
	SPECULAR = specular_amount;
	ROUGHNESS = roughness_amount;
	NORMAL_MAP = texture(normal_tex, uv_tiled).rgb;
	NORMAL_MAP_DEPTH = normal_strength;
}
