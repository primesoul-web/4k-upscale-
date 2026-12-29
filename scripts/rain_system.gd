class_name RainSystem
extends Node3D
## Camera-tracking falling rain streaks (System A) and ground-level road raindrop splashes (System D).
## Optimized for low fill-rate: 950 tapered streaks in a tight camera-front box and 200 splashes
## with proximity_fade disabled on small particles (zero depth-buffer copy overhead).

@export var track_builder_path: NodePath = NodePath("../TrackSystem")
@export var follow_smooth: float = 16.0
@export var rain_amount: int = 950
@export var splash_amount: int = 200

const RAIN_TEX: Texture2D = preload("res://assets/textures/rain_streak.png")
const SPLASH_TEX: Texture2D = preload("res://assets/textures/splash_droplet.png")

var rain_particles: GPUParticles3D
var splash_particles: GPUParticles3D
var _track_builder: TrackBuilder
var _active: bool = true
var _density_scale: float = 1.0
var _has_snapped: bool = false


func _ready() -> void:
	_track_builder = get_node_or_null(track_builder_path) as TrackBuilder
	_build_rain_emitter()
	_build_splash_emitter()
	set_active(_active)
	call_deferred("snap_to_camera")


func _build_rain_emitter() -> void:
	rain_particles = GPUParticles3D.new()
	rain_particles.name = "RainStreaks"
	rain_particles.amount = rain_amount
	rain_particles.lifetime = 0.80
	rain_particles.preprocess = 1.4
	rain_particles.fixed_fps = 30
	rain_particles.local_coords = false
	rain_particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	rain_particles.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	rain_particles.transform_align = GPUParticles3D.TRANSFORM_ALIGN_Z_BILLBOARD_Y_TO_VELOCITY
	rain_particles.visibility_aabb = AABB(Vector3(-42.0, -22.0, -64.0), Vector3(84.0, 48.0, 128.0))

	var ppm := ParticleProcessMaterial.new()
	ppm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	ppm.emission_box_extents = Vector3(14.5, 9.5, 19.0)
	ppm.direction = Vector3(0.16, -1.0, 0.08).normalized()
	ppm.spread = 3.0
	ppm.initial_velocity_min = 24.0
	ppm.initial_velocity_max = 31.0
	ppm.gravity = Vector3(1.8, -18.0, 0.6)
	ppm.scale_min = 0.85
	ppm.scale_max = 1.35
	ppm.color = Color(1.0, 1.0, 1.0, 1.0)
	rain_particles.process_material = ppm

	var mat := StandardMaterial3D.new()
	mat.resource_name = "RainStreakMat"
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
	mat.albedo_color = Color(0.92, 0.96, 1.0, 0.54)
	mat.albedo_texture = RAIN_TEX
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.25
	mat.metallic_specular = 0.35

	var quad := QuadMesh.new()
	quad.size = Vector2(0.075, 2.05)
	quad.material = mat
	rain_particles.draw_pass_1 = quad
	add_child(rain_particles)


func _build_splash_emitter() -> void:
	splash_particles = GPUParticles3D.new()
	splash_particles.name = "RoadSplashes"
	splash_particles.amount = splash_amount
	splash_particles.lifetime = 0.34
	splash_particles.preprocess = 1.0
	splash_particles.fixed_fps = 30
	splash_particles.local_coords = false
	splash_particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	splash_particles.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	splash_particles.visibility_aabb = AABB(Vector3(-32.0, -4.0, -56.0), Vector3(64.0, 12.0, 112.0))

	var ppm := ParticleProcessMaterial.new()
	ppm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	ppm.emission_box_extents = Vector3(6.4, 0.02, 20.0)
	ppm.direction = Vector3(0.0, 1.0, 0.0)
	ppm.spread = 32.0
	ppm.initial_velocity_min = 0.65
	ppm.initial_velocity_max = 1.45
	ppm.gravity = Vector3(0.0, -4.8, 0.0)
	ppm.angle_min = -180.0
	ppm.angle_max = 180.0
	ppm.scale_min = 0.60
	ppm.scale_max = 1.35

	var grad := Gradient.new()
	grad.set_color(0, Color(0.84, 0.89, 0.96, 0.0))
	grad.add_point(0.18, Color(0.84, 0.89, 0.96, 0.85))
	grad.add_point(0.70, Color(0.78, 0.83, 0.90, 0.42))
	grad.set_color(grad.get_point_count() - 1, Color(0.74, 0.79, 0.86, 0.0))
	var gtex := GradientTexture1D.new()
	gtex.gradient = grad
	ppm.color_ramp = gtex
	splash_particles.process_material = ppm

	var mat := StandardMaterial3D.new()
	mat.resource_name = "RoadSplashMat"
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.billboard_keep_scale = true
	# Disabled on tiny splash particles to skip unnecessary depth-buffer reads.
	mat.proximity_fade_enabled = false
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
	mat.albedo_color = Color(0.78, 0.83, 0.90, 0.40)
	mat.albedo_texture = SPLASH_TEX
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.45

	var quad := QuadMesh.new()
	quad.size = Vector2(0.22, 0.22)
	quad.material = mat
	splash_particles.draw_pass_1 = quad
	add_child(splash_particles)


func set_density_scale(scale: float) -> void:
	_density_scale = clampf(scale, 0.2, 1.0)
	set_active(_active)


func set_active(enabled: bool) -> void:
	_active = enabled
	if rain_particles != null:
		rain_particles.emitting = enabled
		rain_particles.visible = enabled
		rain_particles.amount_ratio = _density_scale if enabled else 0.0
	if splash_particles != null:
		splash_particles.emitting = enabled
		splash_particles.visible = enabled
		splash_particles.amount_ratio = _density_scale if enabled else 0.0


func _compute_target_poses() -> Dictionary:
	var vp := get_viewport()
	var cam: Camera3D = vp.get_camera_3d() if vp != null else null
	if cam == null:
		return {
			"rain_pos": Vector3(0.0, 12.0, 20.0),
			"splash_pos": Vector3(0.0, 0.22, 22.0),
		}
	var fwd: Vector3 = -cam.global_transform.basis.z
	var fwd_xz := Vector3(fwd.x, 0.0, fwd.z)
	if fwd_xz.length_squared() < 0.001:
		fwd_xz = Vector3.FORWARD
	else:
		fwd_xz = fwd_xz.normalized()

	var rain_pos: Vector3 = cam.global_position + fwd_xz * 14.0 + Vector3(0.0, 6.8, 0.0)
	var splash_xz: Vector3 = cam.global_position + fwd_xz * 20.0
	var road_y: float = 0.18
	if _track_builder != null and _track_builder.is_built():
		var cam_p: Vector3 = splash_xz
		if absf(cam_p.x) > 18.0:
			road_y = maxf(0.18, cam.global_position.y - 2.0)
	var splash_pos := Vector3(splash_xz.x, road_y + 0.04, splash_xz.z)
	return {
		"rain_pos": rain_pos,
		"splash_pos": splash_pos,
	}


func snap_to_camera() -> void:
	var poses: Dictionary = _compute_target_poses()
	if rain_particles != null:
		rain_particles.global_position = poses["rain_pos"]
	if splash_particles != null:
		splash_particles.global_position = poses["splash_pos"]
	_has_snapped = true


func _process(delta: float) -> void:
	if not _active:
		return
	if not _has_snapped:
		snap_to_camera()
		return
	var poses: Dictionary = _compute_target_poses()
	var t: float = clampf(follow_smooth * delta, 0.0, 1.0)
	if rain_particles != null:
		rain_particles.global_position = rain_particles.global_position.lerp(poses["rain_pos"], t)
	if splash_particles != null:
		splash_particles.global_position = splash_particles.global_position.lerp(poses["splash_pos"], t)
