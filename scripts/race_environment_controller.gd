class_name RaceEnvironmentController
extends Node3D
## Lightweight preset and visual-layer manager attached to MainRace.
## Future visual systems (wet shaders, clouds, reflections, shadows, spray particles,
## car lights, post-processing) listen to `environment_changed` or inspect these
## flags without altering the deterministic race simulation.

signal environment_changed(state: Dictionary)

enum LightingPreset {
	BASELINE_FLAT = 0,
	PARTLY_CLOUDY_DRY = 1,
	OVERCAST_DRY = 2,
	RAIN_STORM = 3,
}

@export var lighting_preset: LightingPreset = LightingPreset.PARTLY_CLOUDY_DRY:
	set(value):
		lighting_preset = value
		_apply_if_ready()

@export_group("Weather & Clouds")
@export var weather_rain: bool = false:
	set(value):
		weather_rain = value
		_apply_if_ready()

@export_range(0.0, 1.0, 0.01) var cloud_coverage: float = 0.48:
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

@export_group("Layer Flags")
@export var layer_wet_asphalt: bool = false:
	set(value):
		layer_wet_asphalt = value
		_apply_if_ready()

@export var layer_reflections: bool = false:
	set(value):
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

@export var layer_particles_spray: bool = false:
	set(value):
		layer_particles_spray = value
		_apply_if_ready()

@export var layer_car_lights: bool = false:
	set(value):
		layer_car_lights = value
		_apply_if_ready()

@export var layer_post_processing: bool = false:
	set(value):
		layer_post_processing = value
		_apply_if_ready()

@export_group("Scene References")
@export var sun_light_path: NodePath = NodePath("SunLight")
@export var world_env_path: NodePath = NodePath("WorldEnv")

const AMBIENT_SKY_CONTRIB_BASE := 0.85
const AMBIENT_ENERGY_BASE := 0.52
const AMBIENT_SKY_CONTRIB_GI := 0.65
const AMBIENT_ENERGY_GI := 0.32

var _sun_light: DirectionalLight3D
var _world_env: WorldEnvironment


func _ready() -> void:
	_sun_light = get_node_or_null(sun_light_path) as DirectionalLight3D
	_world_env = get_node_or_null(world_env_path) as WorldEnvironment
	apply_environment_state()


func _apply_if_ready() -> void:
	if is_node_ready():
		apply_environment_state()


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
		"layer_shadows": layer_shadows,
		"layer_gi": layer_gi,
		"layer_clouds_and_sky": layer_clouds_and_sky,
		"layer_particles_spray": layer_particles_spray,
		"layer_car_lights": layer_car_lights,
		"layer_post_processing": layer_post_processing,
	}


func get_sky_shader_material() -> ShaderMaterial:
	if _world_env == null or _world_env.environment == null or _world_env.environment.sky == null:
		return null
	return _world_env.environment.sky.sky_material as ShaderMaterial


func apply_environment_state() -> void:
	if _sun_light != null:
		_sun_light.shadow_enabled = layer_shadows
		_sun_light.shadow_contact_shadows_allow = layer_shadows

	if _world_env != null and _world_env.environment != null:
		var env: Environment = _world_env.environment
		env.background_mode = Environment.BG_SKY
		env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
		env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY

		var sky_mat: ShaderMaterial = get_sky_shader_material()
		if sky_mat != null:
			sky_mat.set_shader_parameter("cloud_coverage", cloud_coverage if layer_clouds_and_sky else 0.0)
			sky_mat.set_shader_parameter("cloud_density", cloud_density)
			sky_mat.set_shader_parameter("cloud_speed", cloud_speed)
			sky_mat.set_shader_parameter("storm_darkness", storm_darkness)

		env.sdfgi_enabled = layer_gi
		env.ssil_enabled = layer_gi
		env.ssao_enabled = layer_gi
		env.ambient_light_sky_contribution = AMBIENT_SKY_CONTRIB_GI if layer_gi else AMBIENT_SKY_CONTRIB_BASE
		env.ambient_light_energy = AMBIENT_ENERGY_GI if layer_gi else AMBIENT_ENERGY_BASE

		env.ssr_enabled = layer_reflections
		env.volumetric_fog_enabled = false
		env.glow_enabled = layer_post_processing

		# Subtle aerial-perspective depth fog matching sky horizon.
		env.fog_enabled = true
		env.fog_light_color = Color(0.60, 0.74, 0.90).lerp(Color(0.28, 0.32, 0.37), storm_darkness)
		env.fog_density = lerpf(0.0014, 0.0024, storm_darkness)
		env.fog_aerial_perspective = 0.55
		env.fog_sun_scatter = 0.30 * (1.0 - storm_darkness * 0.8)
		env.fog_sky_affect = 0.0

	environment_changed.emit(get_state())
