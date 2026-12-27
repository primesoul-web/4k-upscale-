shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Layered dry-asphalt PBR shader with distance-faded fine aggregate normal
// and macro tarmac undulations/tire grooves (structured cleanly for future rain/puddles).

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D roughness_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D fine_normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D macro_normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;

uniform float fine_normal_strength : hint_range(0.0, 3.0) = 0.95;
uniform float macro_normal_strength : hint_range(0.0, 3.0) = 0.85;
uniform float fine_uv_scale = 9.0;
uniform float macro_uv_scale = 1.0;
uniform float normal_fade_start = 6.0;
uniform float normal_fade_end = 55.0;
uniform float specular_amount : hint_range(0.0, 1.0) = 0.35;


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


void fragment() {
	vec3 albedo = texture(albedo_tex, UV).rgb;
	float rough = texture(roughness_tex, UV).r;

	// In Godot spatial shaders, VERTEX in fragment() is view-space position => camera distance in meters.
	float cam_dist = length(VERTEX);
	float fine_fade = 1.0 - smoothstep(normal_fade_start, max(normal_fade_start + 0.01, normal_fade_end), cam_dist);

	vec3 n_macro = unpack_normal_scaled(texture(macro_normal_tex, UV * vec2(1.0, macro_uv_scale)).rgb, macro_normal_strength);
	vec3 n_fine = unpack_normal_scaled(texture(fine_normal_tex, UV * fine_uv_scale).rgb, fine_normal_strength * fine_fade);
	vec3 n_combined = blend_rnm(n_macro, n_fine);

	ALBEDO = albedo;
	ROUGHNESS = rough;
	METALLIC = 0.0;
	SPECULAR = specular_amount;
	NORMAL_MAP = n_combined * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 1.0;
}
