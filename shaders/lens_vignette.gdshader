shader_type canvas_item;

// Subtle cinematic corner vignette behind the HUD (zero blur, zero chromatic aberration).
// Driven by RaceEnvironmentController and toggled cleanly with layer_bloom.

uniform float vignette_strength : hint_range(0.0, 1.0) = 0.24;
uniform float vignette_radius : hint_range(0.2, 1.2) = 0.56;
uniform float vignette_softness : hint_range(0.1, 1.0) = 0.62;
uniform vec4 vignette_color : source_color = vec4(0.03, 0.04, 0.06, 1.0);


void fragment() {
	vec2 centered = UV - vec2(0.5);
	// Slight aspect compensation so corners darken harmoniously at 16:9.
	centered.x *= 1.18;
	float dist = length(centered);
	float mask = smoothstep(vignette_radius, vignette_radius + vignette_softness, dist);
	COLOR = vec4(vignette_color.rgb, mask * vignette_strength);
}
