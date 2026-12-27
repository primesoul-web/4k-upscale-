class_name RaceEnvironmentController
extends Node3D
## Lightweight preset and visual-layer manager attached to MainRace.
## Future visual systems (wet shaders, clouds, reflections, shadows, spray particles,
## car lights, post-processing) can listen to `environment_changed` or inspect
## these flags without altering the deterministic race simulation.

signal environment_changed(state: Dictionary)

enum LightingPreset {
	BASELINE_FLAT = 0,
	OVERCAST_DRY = 1,
	RAIN_STORM = 2,
}

@export var lighting_preset: LightingPreset = LightingPreset.BASELINE_FLAT:
	set(value):
		lighting_preset = value
		_apply_if_ready()

@export_group("Weather")
@export var weather_rain: bool = false:
	set(value):
		weather_rain = value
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

@export var layer_shadows: bool = false:
	set(value):
		layer_shadows = value
		_apply_if_ready()

@export var layer_clouds_and_sky: bool = false:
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
		"layer_wet_asphalt": layer_wet_asphalt,
		"layer_reflections": layer_reflections,
		"layer_shadows": layer_shadows,
		"layer_clouds_and_sky": layer_clouds_and_sky,
		"layer_particles_spray": layer_particles_spray,
		"layer_car_lights": layer_car_lights,
		"layer_post_processing": layer_post_processing,
	}


func apply_environment_state() -> void:
	if _sun_light != null:
		_sun_light.shadow_enabled = layer_shadows

	if _world_env != null and _world_env.environment != null:
		var env: Environment = _world_env.environment
		# Always keep BG_SKY active so the cloudless ProceduralSkyMaterial supplies IBL radiance for PBR metals/clearcoat.
		if not layer_clouds_and_sky:
			env.background_mode = Environment.BG_SKY
			if env.sky == null:
				var sky := Sky.new()
				var psm := ProceduralSkyMaterial.new()
				psm.sky_top_color = Color(0.20, 0.46, 0.84, 1.0)
				psm.sky_horizon_color = Color(0.56, 0.74, 0.93, 1.0)
				psm.sky_curve = 0.14
				psm.ground_bottom_color = Color(0.14, 0.22, 0.12, 1.0)
				psm.ground_horizon_color = Color(0.38, 0.48, 0.36, 1.0)
				psm.ground_curve = 0.08
				sky.sky_material = psm
				env.sky = sky
			env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
			env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
		env.sdfgi_enabled = false
		env.ssao_enabled = false
		env.ssil_enabled = false
		env.ssr_enabled = layer_reflections
		env.volumetric_fog_enabled = false
		env.glow_enabled = layer_post_processing
		env.fog_enabled = false

	environment_changed.emit(get_state())
