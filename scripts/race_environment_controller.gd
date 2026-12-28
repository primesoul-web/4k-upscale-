class_name RaceEnvironmentController
extends Node3D
## Complete 10-layer environment & weather preset controller attached to MainRace.
## Supports first-class parity between Rain Mode (weather_rain=true) and Sunny Mode
## (weather_rain=false), including AgX tone mapping, locked exposure, HDR Bloom,
## volumetric clouds, PSSM + contact shadows, SDFGI/SSIL/SSAO, SSR + ReflectionProbes,
## GPU rain/spray particles, and a subtle corner vignette.
## Toggle anytime with [V] (works in both AI and Player modes), [W] (AI mode), or --rain=0/1.

signal environment_changed(state: Dictionary)

enum LightingPreset {
	BASELINE_FLAT = 0,
	PARTLY_CLOUDY_DRY = 1,
	OVERCAST_DRY = 2,
	RAIN_STORM = 3,
}

@export var lighting_preset: LightingPreset = LightingPreset.RAIN_STORM:
	set(value):
		lighting_preset = value
		_apply_if_ready()

@export_group("Weather & Clouds")
@export var weather_rain: bool = true:
	set(value):
		weather_rain = value
		layer_wet_asphalt = value
		layer_ssr = value
		lighting_preset = LightingPreset.RAIN_STORM if value else LightingPreset.PARTLY_CLOUDY_DRY
		_apply_if_ready()
		if is_node_ready():
			refresh_reflection_probes()

@export_range(0.0, 1.0, 0.01) var cloud_coverage: float = 0.46:
	set(value):
		cloud_coverage = value
		_apply_if_ready()

@export_range(0.1, 2.5, 0.01) var cloud_density: float = 0.85:
	set(value):
		cloud_density = value
		_apply_if_ready()

@export_range(0.0, 0.1, 0.001) var cloud_speed: float = 0.014:
	set(value):
		cloud_speed = value
		_apply_if_ready()

@export_range(0.0, 1.0, 0.01) var storm_darkness: float = 0.0:
	set(value):
		storm_darkness = value
		_apply_if_ready()

@export_group("Wet Asphalt & Puddles")
@export_range(0.0, 1.0, 0.01) var puddle_coverage: float = 0.54:
	set(value):
		puddle_coverage = value
		_apply_if_ready()

@export_range(0.02, 0.30, 0.005) var puddle_scale: float = 0.085:
	set(value):
		puddle_scale = value
		_apply_if_ready()

@export_range(0.0, 2.0, 0.05) var ripple_strength: float = 0.55:
	set(value):
		ripple_strength = value
		_apply_if_ready()

@export_range(0.0, 5.0, 0.1) var ripple_speed: float = 1.6:
	set(value):
		ripple_speed = value
		_apply_if_ready()

@export_group("Layer Flags")
@export var layer_wet_asphalt: bool = true:
	set(value):
		layer_wet_asphalt = value
		_apply_if_ready()

@export var layer_reflections: bool = true:
	set(value):
		layer_reflections = value
		_apply_if_ready()

@export var layer_ssr: bool = true:
	set(value):
		layer_ssr = value
		layer_reflections = value
		_apply_if_ready()

@export var layer_shadows: bool = true:
	set(value):
		layer_shadows = value
		_apply_if_ready()

@export var layer_gi: bool = true:
	set(value):
		layer_gi = value
		_apply_if_ready()

@export var layer_clouds_and_sky: bool = true:
	set(value):
		layer_clouds_and_sky = value
		_apply_if_ready()

@export var layer_particles: bool = true:
	set(value):
		layer_particles = value
		layer_particles_spray = value
		_apply_if_ready()

@export var layer_particles_spray: bool = true:
	set(value):
		layer_particles_spray = value
		_apply_if_ready()

@export var layer_car_lights: bool = true:
	set(value):
		layer_car_lights = value
		_apply_if_ready()

@export var layer_bloom: bool = true:
	set(value):
		layer_bloom = value
		layer_post_processing = value
		_apply_if_ready()

@export var layer_post_processing: bool = true:
	set(value):
		layer_post_processing = value
		_apply_if_ready()

@export_group("Scene References")
@export var sun_light_path: NodePath = NodePath("SunLight")
@export var world_env_path: NodePath = NodePath("WorldEnv")
@export var race_manager_path: NodePath = NodePath("RaceManager")
@export var reflection_probes_path: NodePath = NodePath("ReflectionProbes")
@export var rain_system_path: NodePath = NodePath("RainSystem")
@export var vignette_rect_path: NodePath = NodePath("LensFinishLayer/VignetteRect")

@export_group("Wet Materials")
@export var asphalt_material: ShaderMaterial = preload("res://materials/asphalt_normal.tres")
@export var curb_red_material: StandardMaterial3D = preload("res://materials/curb_red_pbr.tres")
@export var curb_white_material: StandardMaterial3D = preload("res://materials/curb_white_pbr.tres")
@export var shoulder_material: StandardMaterial3D = preload("res://materials/shoulder_pbr.tres")
@export var barrier_material: StandardMaterial3D = preload("res://materials/barrier_pbr.tres")
@export var terrain_material: StandardMaterial3D = preload("res://materials/terrain_pbr.tres")
@export var headlight_material: StandardMaterial3D = preload("res://materials/headlight_pbr.tres")
@export var taillight_material: StandardMaterial3D = preload("res://materials/taillight_pbr.tres")

# Ambient / SDFGI fill profiles
const AMBIENT_SKY_CONTRIB_BASE := 0.85
const AMBIENT_ENERGY_BASE := 0.52
const AMBIENT_SKY_CONTRIB_GI := 0.68
const AMBIENT_ENERGY_GI := 0.42
const AMBIENT_SKY_CONTRIB_RAIN_GI := 0.90
const AMBIENT_ENERGY_RAIN_GI := 0.94

# Directional SunLight profiles
const SUN_COLOR_DRY := Color(1.0, 0.96, 0.90, 1.0)
const SUN_ENERGY_DRY := 1.28
const SUN_SHADOW_BLUR_DRY := 1.2

const SUN_COLOR_RAIN := Color(0.78, 0.84, 0.94, 1.0)
const SUN_ENERGY_RAIN := 0.44
const SUN_SHADOW_BLUR_RAIN := 2.8

# AgX + HDR Bloom profiles
const EXPOSURE_DRY := 1.16
const EXPOSURE_RAIN := 1.21
const AGX_CONTRAST_DRY := 1.18
const AGX_CONTRAST_RAIN := 1.24

const GLOW_THRESHOLD_DRY := 1.55
const GLOW_INTENSITY_DRY := 0.28
const GLOW_STRENGTH_DRY := 0.85
const GLOW_BLOOM_DRY := 0.0

const GLOW_THRESHOLD_RAIN := 1.05
const GLOW_INTENSITY_RAIN := 0.60
const GLOW_STRENGTH_RAIN := 0.95
const GLOW_BLOOM_RAIN := 0.04

# Headlight / Taillight emissive profiles (pure racing crimson sRGB Color(1, 0, 0.09))
const TAILLIGHT_COLOR := Color(1.0, 0.0, 0.09, 1.0)
const HEADLIGHT_COLOR := Color(1.0, 0.96, 0.88, 1.0)
const TAILLIGHT_ENERGY_DRY := 1.25
const HEADLIGHT_ENERGY_DRY := 2.0
const TAILLIGHT_ENERGY_RAIN := 5.4
const HEADLIGHT_ENERGY_RAIN := 6.0

# Shadowless RearSprayLight OmniLight3D profile (ramps 0.35 parked -> 1.55 at speed in Rain Mode)
const REAR_SPRAY_LIGHT_COLOR := Color(1.0, 0.02, 0.05, 1.0)
const REAR_SPRAY_LIGHT_ENERGY_IDLE := 0.35
const REAR_SPRAY_LIGHT_ENERGY_RAIN := 1.55
const REAR_SPRAY_LIGHT_ENERGY_DRY := 0.0

# Vignette profile (zero blur / zero chromatic aberration)
const VIGNETTE_STRENGTH_DRY := 0.04
const VIGNETTE_STRENGTH_RAIN := 0.11

var _sun_light: DirectionalLight3D
var _world_env: WorldEnvironment
var _race_manager: Node
var _probes_root: Node
var _rain_system: Node
var _vignette_rect: ColorRect
var _applying: bool = false
var _is_compat_renderer: bool = false


func _ready() -> void:
	_is_compat_renderer = RenderingServer.get_current_rendering_method() == "gl_compatibility"
	_sun_light = get_node_or_null(sun_light_path) as DirectionalLight3D
	_world_env = get_node_or_null(world_env_path) as WorldEnvironment
	_race_manager = get_node_or_null(race_manager_path)
	_probes_root = get_node_or_null(reflection_probes_path)
	_rain_system = get_node_or_null(rain_system_path)
	_vignette_rect = get_node_or_null(vignette_rect_path) as ColorRect
	# Allow CLI flag --rain=0|1 to override scene default deterministically at startup.
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--rain="):
			var flag: String = arg.substr("--rain=".length())
			weather_rain = (flag != "0" and flag.to_lower() != "false")
	apply_environment_state()
	call_deferred("_sync_car_wetness")
	call_deferred("refresh_reflection_probes")


func is_compatibility_renderer() -> bool:
	return _is_compat_renderer


func toggle_fullscreen() -> void:
	var mode: int = DisplayServer.window_get_mode()
	if mode == DisplayServer.WINDOW_MODE_FULLSCREEN or mode == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	else:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_ESCAPE:
			get_tree().quit(0)
		elif event.physical_keycode == KEY_F11:
			toggle_fullscreen()
		elif (event.physical_keycode == KEY_ENTER or event.physical_keycode == KEY_KP_ENTER) and event.alt_pressed:
			toggle_fullscreen()
		elif event.physical_keycode == KEY_V:
			# Universal Sunny <-> Rain toggle active in both AI Pack and Player driving modes.
			weather_rain = not weather_rain
		elif event.physical_keycode == KEY_W:
			# Avoid fighting player WASD throttle when Car 0 is player-controlled.
			var is_player_driving: bool = (
				_race_manager != null and bool(_race_manager.get("player_controls_car_0"))
			)
			if not is_player_driving:
				weather_rain = not weather_rain


func _apply_if_ready() -> void:
	if is_node_ready() and not _applying:
		apply_environment_state()


func set_weather_rain(enabled: bool) -> void:
	weather_rain = enabled


func get_state() -> Dictionary:
	return {
		"lighting_preset": lighting_preset,
		"weather_rain": weather_rain,
		"cloud_coverage": cloud_coverage,
		"cloud_density": cloud_density,
		"cloud_speed": cloud_speed,
		"storm_darkness": storm_darkness,
		"layer_wet_asphalt": layer_wet_asphalt,
		"layer_reflections": layer_reflections,
		"layer_ssr": layer_ssr,
		"layer_shadows": layer_shadows,
		"layer_gi": layer_gi,
		"layer_clouds_and_sky": layer_clouds_and_sky,
		"layer_particles": layer_particles,
		"layer_particles_spray": layer_particles_spray,
		"layer_car_lights": layer_car_lights,
		"layer_bloom": layer_bloom,
		"layer_post_processing": layer_post_processing,
	}


func get_sky_shader_material() -> ShaderMaterial:
	if _world_env == null or _world_env.environment == null or _world_env.environment.sky == null:
		return null
	return _world_env.environment.sky.sky_material as ShaderMaterial


func _sync_car_wetness() -> void:
	if _race_manager == null:
		return
	var cars_var: Variant = _race_manager.get("cars")
	if not (cars_var is Array):
		return
	var wet_val: float = 1.0 if weather_rain else 0.0
	var particles_active: bool = weather_rain and layer_particles
	var spray_light_on: bool = weather_rain and layer_bloom and layer_car_lights
	for car in cars_var:
		if car != null and car.has_method("set_rain_wetness"):
			car.call("set_rain_wetness", wet_val)
		if car != null and car.has_method("set_rear_spray_light"):
			car.call(
				"set_rear_spray_light",
				REAR_SPRAY_LIGHT_ENERGY_IDLE if spray_light_on else REAR_SPRAY_LIGHT_ENERGY_DRY,
				REAR_SPRAY_LIGHT_ENERGY_RAIN if spray_light_on else REAR_SPRAY_LIGHT_ENERGY_DRY,
				REAR_SPRAY_LIGHT_COLOR,
				spray_light_on
			)
	if _race_manager.has_method("set_particles_context"):
		_race_manager.call("set_particles_context", wet_val, particles_active)


func refresh_reflection_probes() -> void:
	if _probes_root == null or _is_compat_renderer:
		return
	for child in _probes_root.get_children():
		if child is ReflectionProbe:
			var p := child as ReflectionProbe
			p.update_mode = ReflectionProbe.UPDATE_ONCE
			# Toggling visibility forces Godot 4 Forward+ to re-capture UPDATE_ONCE probes cleanly.
			p.visible = false
			p.visible = true


func apply_environment_state() -> void:
	if _applying:
		return
	_applying = true

	var eff_coverage: float = 0.91 if weather_rain else cloud_coverage
	var eff_density: float = 1.12 if weather_rain else cloud_density
	var eff_speed: float = 0.022 if weather_rain else cloud_speed
	var eff_darkness: float = 0.76 if weather_rain else storm_darkness
	var wet: float = 1.0 if (weather_rain and layer_wet_asphalt) else 0.0
	var particles_active: bool = weather_rain and layer_particles

	if _sun_light != null:
		_sun_light.shadow_enabled = layer_shadows
		if not _is_compat_renderer:
			_sun_light.shadow_contact_shadows_allow = layer_shadows
		_sun_light.light_color = SUN_COLOR_RAIN if weather_rain else SUN_COLOR_DRY
		_sun_light.light_energy = SUN_ENERGY_RAIN if weather_rain else SUN_ENERGY_DRY
		_sun_light.shadow_blur = SUN_SHADOW_BLUR_RAIN if weather_rain else SUN_SHADOW_BLUR_DRY

	if _rain_system != null and _rain_system.has_method("set_active"):
		_rain_system.call("set_active", particles_active)

	if _world_env != null and _world_env.environment != null:
		var env: Environment = _world_env.environment
		env.background_mode = Environment.BG_SKY
		env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
		env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY

		var sky_mat: ShaderMaterial = get_sky_shader_material()
		if sky_mat != null:
			sky_mat.set_shader_parameter("cloud_coverage", eff_coverage if layer_clouds_and_sky else 0.0)
			sky_mat.set_shader_parameter("cloud_density", eff_density)
			sky_mat.set_shader_parameter("cloud_speed", eff_speed)
			sky_mat.set_shader_parameter("storm_darkness", eff_darkness)

		# AgX tone mapping with locked manual exposure (auto_exposure_enabled = false).
		env.tonemap_mode = Environment.TONE_MAPPER_AGX
		env.tonemap_exposure = EXPOSURE_RAIN if weather_rain else EXPOSURE_DRY
		env.tonemap_agx_contrast = AGX_CONTRAST_RAIN if weather_rain else AGX_CONTRAST_DRY
		if _world_env.camera_attributes is CameraAttributesPractical and not _is_compat_renderer:
			var ca := _world_env.camera_attributes as CameraAttributesPractical
			ca.auto_exposure_enabled = false
			ca.exposure_multiplier = 1.0

		if _is_compat_renderer:
			# OpenGL3 Compatibility fallback: disable Forward+-only GI/SSR/contact effects cleanly.
			env.sdfgi_enabled = false
			env.ssil_enabled = false
			env.ssao_enabled = false
			env.ssr_enabled = false
			env.volumetric_fog_enabled = false
			env.ambient_light_sky_contribution = 0.85 if weather_rain else 0.72
			env.ambient_light_energy = 0.96 if weather_rain else 0.54
			if _probes_root != null:
				_probes_root.visible = false
		else:
			# Global Illumination (SDFGI + SSIL + Multi-Bounce SSAO)
			env.sdfgi_enabled = layer_gi
			env.ssil_enabled = layer_gi
			env.ssao_enabled = layer_gi
			if layer_gi:
				env.ambient_light_sky_contribution = AMBIENT_SKY_CONTRIB_RAIN_GI if weather_rain else AMBIENT_SKY_CONTRIB_GI
				env.ambient_light_energy = AMBIENT_ENERGY_RAIN_GI if weather_rain else AMBIENT_ENERGY_GI
				env.sdfgi_energy = 1.38 if weather_rain else 1.12
			else:
				env.ambient_light_sky_contribution = AMBIENT_SKY_CONTRIB_BASE
				env.ambient_light_energy = AMBIENT_ENERGY_BASE

			# Screen Space Reflections (active in Rain Mode, clean matte tarmac in Sunny Mode)
			env.ssr_enabled = weather_rain and layer_ssr
			env.ssr_max_steps = 128
			env.ssr_fade_in = 0.12
			env.ssr_fade_out = 1.6
			env.ssr_depth_tolerance = 0.25
			env.volumetric_fog_enabled = false

		# Physically grounded HDR Glow / Bloom (wider damp-air halo in Rain Mode, tight crisp glint in Sunny Mode)
		env.glow_enabled = layer_bloom
		env.glow_normalized = true
		env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
		if weather_rain:
			env.set("glow_levels/1", 0.20)
			env.set("glow_levels/2", 0.75)
			env.set("glow_levels/3", 0.70)
			env.set("glow_levels/4", 0.42)
			env.set("glow_levels/5", 0.16)
		else:
			env.set("glow_levels/1", 0.20)
			env.set("glow_levels/2", 0.80)
			env.set("glow_levels/3", 0.45)
			env.set("glow_levels/4", 0.14)
			env.set("glow_levels/5", 0.0)
		env.set("glow_levels/6", 0.0)
		env.set("glow_levels/7", 0.0)
		env.glow_hdr_scale = 2.0
		env.glow_hdr_threshold = GLOW_THRESHOLD_RAIN if weather_rain else GLOW_THRESHOLD_DRY
		env.glow_intensity = GLOW_INTENSITY_RAIN if weather_rain else GLOW_INTENSITY_DRY
		env.glow_strength = GLOW_STRENGTH_RAIN if weather_rain else GLOW_STRENGTH_DRY
		env.glow_bloom = GLOW_BLOOM_RAIN if weather_rain else GLOW_BLOOM_DRY

		# Atmospheric depth fog (volumetric fog stays OFF)
		env.fog_enabled = true
		if weather_rain:
			env.fog_light_color = Color(0.36, 0.41, 0.47, 1.0)
			env.fog_density = 0.0034
			env.fog_sun_scatter = 0.06
		else:
			env.fog_light_color = Color(0.60, 0.74, 0.90, 1.0).lerp(Color(0.28, 0.32, 0.37, 1.0), eff_darkness)
			env.fog_density = lerpf(0.0014, 0.0024, eff_darkness)
			env.fog_sun_scatter = 0.30 * (1.0 - eff_darkness * 0.8)
		env.fog_aerial_perspective = 0.55
		env.fog_sky_affect = 0.0

	# Subtle corner vignette toggled cleanly with layer_bloom.
	if _vignette_rect != null:
		_vignette_rect.visible = layer_bloom
		var vmat := _vignette_rect.material as ShaderMaterial
		if vmat != null:
			vmat.set_shader_parameter("vignette_strength", VIGNETTE_STRENGTH_RAIN if weather_rain else VIGNETTE_STRENGTH_DRY)

	# Drive wet asphalt shader uniforms.
	if asphalt_material != null:
		asphalt_material.set_shader_parameter("track_wetness", wet)
		asphalt_material.set_shader_parameter("puddle_coverage", puddle_coverage)
		asphalt_material.set_shader_parameter("puddle_scale", puddle_scale)
		asphalt_material.set_shader_parameter("ripple_strength", ripple_strength)
		asphalt_material.set_shader_parameter("ripple_speed", ripple_speed)

	# Dampen surrounding track surfaces & tune HDR car lights for AgX bloom.
	if curb_red_material != null:
		curb_red_material.albedo_color = Color(0.54, 0.09, 0.08, 1.0) if weather_rain else Color(0.76, 0.14, 0.12, 1.0)
		curb_red_material.roughness = 0.38 if weather_rain else 1.0
		curb_red_material.metallic_specular = 0.56 if weather_rain else 0.38
		curb_red_material.clearcoat_enabled = weather_rain
		curb_red_material.clearcoat = 0.65 if weather_rain else 0.0
		curb_red_material.clearcoat_roughness = 0.08
	if curb_white_material != null:
		curb_white_material.albedo_color = Color(0.64, 0.65, 0.66, 1.0) if weather_rain else Color(0.86, 0.85, 0.82, 1.0)
		curb_white_material.roughness = 0.38 if weather_rain else 1.0
		curb_white_material.metallic_specular = 0.56 if weather_rain else 0.38
		curb_white_material.clearcoat_enabled = weather_rain
		curb_white_material.clearcoat = 0.65 if weather_rain else 0.0
		curb_white_material.clearcoat_roughness = 0.08
	if shoulder_material != null:
		shoulder_material.albedo_color = Color(0.38, 0.40, 0.42, 1.0) if weather_rain else Color(0.68, 0.70, 0.68, 1.0)
		shoulder_material.roughness = 0.35 if weather_rain else 1.0
		shoulder_material.metallic_specular = 0.48 if weather_rain else 0.18
	if barrier_material != null:
		barrier_material.albedo_color = Color(0.58, 0.60, 0.63, 1.0) if weather_rain else Color(1.0, 1.0, 1.0, 1.0)
		barrier_material.roughness = 0.45 if weather_rain else 1.0
		barrier_material.metallic_specular = 0.42 if weather_rain else 0.18
	if terrain_material != null:
		terrain_material.albedo_color = Color(0.66, 0.70, 0.68, 1.0) if weather_rain else Color(1.0, 1.0, 1.0, 1.0)
		terrain_material.roughness = 0.62 if weather_rain else 0.92
		terrain_material.metallic_specular = 0.30 if weather_rain else 0.15
	if headlight_material != null:
		headlight_material.emission = HEADLIGHT_COLOR
		headlight_material.emission_energy_multiplier = (HEADLIGHT_ENERGY_RAIN if weather_rain else HEADLIGHT_ENERGY_DRY) if layer_car_lights else 0.0
	if taillight_material != null:
		taillight_material.emission = TAILLIGHT_COLOR
		taillight_material.emission_energy_multiplier = (TAILLIGHT_ENERGY_RAIN if weather_rain else TAILLIGHT_ENERGY_DRY) if layer_car_lights else 0.0

	_sync_car_wetness()
	_applying = false
	environment_changed.emit(get_state())
