class_name CarController
extends Node3D
## Reusable race car controller wrapping an instanced Blender glTF 2.0 model (CarModel).
## Forward direction is -Z; origin sits at ground level centered between the four wheels.
## Re-exporting assets/models/race_car.glb preserves this script, anchors, and animation logic.

@export var model_root_path: NodePath = NodePath("CarModel")
@export var front_wheel_radius: float = 0.34
@export var rear_wheel_radius: float = 0.36
@export var max_steer_angle_deg: float = 28.0
@export var wheelbase: float = 2.86

@export_group("PBR Materials")
@export var car_paint_material: StandardMaterial3D = preload("res://materials/car_paint_pbr.tres")
@export var carbon_fiber_material: StandardMaterial3D = preload("res://materials/carbon_fiber_pbr.tres")
@export var alloy_rim_material: StandardMaterial3D = preload("res://materials/alloy_rim_pbr.tres")
@export var brake_disc_material: StandardMaterial3D = preload("res://materials/brake_disc_pbr.tres")
@export var brake_caliper_material: StandardMaterial3D = preload("res://materials/brake_caliper_pbr.tres")
@export var rubber_material: StandardMaterial3D = preload("res://materials/rubber_pbr.tres")
@export var glass_material: StandardMaterial3D = preload("res://materials/glass_pbr.tres")
@export var headlight_material: StandardMaterial3D = preload("res://materials/headlight_pbr.tres")
@export var taillight_material: StandardMaterial3D = preload("res://materials/taillight_pbr.tres")

# Anchor references exposed for future weather/lighting/spray layers.
@onready var wheel_spray_fl: Marker3D = $WheelSpray_FL
@onready var wheel_spray_fr: Marker3D = $WheelSpray_FR
@onready var wheel_spray_rl: Marker3D = $WheelSpray_RL
@onready var wheel_spray_rr: Marker3D = $WheelSpray_RR
@onready var headlight_l: Marker3D = $Headlight_L
@onready var headlight_r: Marker3D = $Headlight_R
@onready var taillight_l: Marker3D = $Taillight_L
@onready var taillight_r: Marker3D = $Taillight_R
@onready var rear_wing_mist: Marker3D = $RearWingMist
@onready var rear_spray_light: OmniLight3D = get_node_or_null("RearSprayLight") as OmniLight3D

var model_root: Node3D
var wheel_fl: MeshInstance3D
var wheel_fr: MeshInstance3D
var wheel_rl: MeshInstance3D
var wheel_rr: MeshInstance3D
var caliper_fl: MeshInstance3D
var caliper_fr: MeshInstance3D
var caliper_rl: MeshInstance3D
var caliper_rr: MeshInstance3D
var chassis: MeshInstance3D
var front_wing: MeshInstance3D
var rear_wing: MeshInstance3D
var floor_diffuser: MeshInstance3D
var cockpit_windshield: MeshInstance3D
var headlight_lens_l: MeshInstance3D
var headlight_lens_r: MeshInstance3D
var taillight_lens_l: MeshInstance3D
var taillight_lens_r: MeshInstance3D

const SPRAY_MIST_TEX: Texture2D = preload("res://assets/textures/spray_mist_soft.png")
const DROPLET_TEX: Texture2D = preload("res://assets/textures/splash_droplet.png")

var _front_spin_angle: float = 0.0
var _rear_spin_angle: float = 0.0
var _steer_angle_rad: float = 0.0
var _bound: bool = false
var _paint_material: StandardMaterial3D
var _is_metallic_livery: bool = true
var _rain_wetness: float = 0.0
var _particles_enabled: bool = true
var _spray_emitters: Array[Dictionary] = []
var _wake_emitter: GPUParticles3D
var _droplet_emitters: Array[GPUParticles3D] = []
var _spray_light_enabled: bool = false
var _spray_light_color: Color = Color(1.0, 0.02, 0.05, 1.0)
var _spray_light_idle_energy: float = 0.35
var _spray_light_max_energy: float = 1.55
var _spray_mats_prox: Array[StandardMaterial3D] = []
var _compat_no_prox_fade: bool = false


func _ready() -> void:
	_bind_model_nodes()
	_apply_shared_pbr_materials()
	_setup_particle_emitters()


func _bind_model_nodes() -> void:
	if _bound and model_root != null:
		return
	model_root = get_node_or_null(model_root_path) as Node3D
	if model_root == null:
		push_error("CarController: Missing CarModel instance.")
		return

	chassis = model_root.get_node_or_null("Chassis") as MeshInstance3D
	front_wing = model_root.get_node_or_null("FrontWing") as MeshInstance3D
	rear_wing = model_root.get_node_or_null("RearWing") as MeshInstance3D
	floor_diffuser = model_root.get_node_or_null("FloorDiffuser") as MeshInstance3D
	cockpit_windshield = model_root.get_node_or_null("CockpitWindshield") as MeshInstance3D
	headlight_lens_l = model_root.get_node_or_null("HeadlightLens_L") as MeshInstance3D
	headlight_lens_r = model_root.get_node_or_null("HeadlightLens_R") as MeshInstance3D
	taillight_lens_l = model_root.get_node_or_null("TaillightLens_L") as MeshInstance3D
	taillight_lens_r = model_root.get_node_or_null("TaillightLens_R") as MeshInstance3D

	wheel_fl = model_root.get_node_or_null("Wheel_FL") as MeshInstance3D
	wheel_fr = model_root.get_node_or_null("Wheel_FR") as MeshInstance3D
	wheel_rl = model_root.get_node_or_null("Wheel_RL") as MeshInstance3D
	wheel_rr = model_root.get_node_or_null("Wheel_RR") as MeshInstance3D

	caliper_fl = model_root.get_node_or_null("BrakeCaliper_FL") as MeshInstance3D
	caliper_fr = model_root.get_node_or_null("BrakeCaliper_FR") as MeshInstance3D
	caliper_rl = model_root.get_node_or_null("BrakeCaliper_RL") as MeshInstance3D
	caliper_rr = model_root.get_node_or_null("BrakeCaliper_RR") as MeshInstance3D

	# YXZ order steers around local Y first, then rolls cleanly around local X axle without gimbal lock.
	for w in [wheel_fl, wheel_fr, wheel_rl, wheel_rr]:
		if w != null:
			w.rotation_order = EULER_ORDER_YXZ
	for c in [caliper_fl, caliper_fr, caliper_rl, caliper_rr]:
		if c != null:
			c.rotation_order = EULER_ORDER_YXZ

	_bound = true


func _get_pbr_slot_map() -> Dictionary:
	return {
		"CarbonFiber": carbon_fiber_material,
		"AlloyRim": alloy_rim_material,
		"BrakeDisc": brake_disc_material,
		"BrakeCaliper": brake_caliper_material,
		"Rubber": rubber_material,
		"Glass": glass_material,
		"Headlight": headlight_material,
		"Taillight": taillight_material,
	}


func _apply_shared_pbr_materials() -> void:
	if model_root == null:
		return
	var slot_map: Dictionary = _get_pbr_slot_map()
	for child in model_root.get_children():
		if not (child is MeshInstance3D) or child.mesh == null:
			continue
		var mi := child as MeshInstance3D
		mi.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
		if (
			mi.name.begins_with("HeadlightLens")
			or mi.name.begins_with("TaillightLens")
			or mi.name.begins_with("BrakeCaliper")
			or mi.name == "CockpitWindshield"
		):
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		for s in range(mi.mesh.get_surface_count()):
			var src_mat: Material = mi.mesh.surface_get_material(s)
			if src_mat == null or src_mat.resource_name == "CarPaint":
				continue
			var replacement: Material = slot_map.get(src_mat.resource_name)
			if replacement != null:
				mi.set_surface_override_material(s, replacement)


func _make_alpha_ramp(peak_alpha: float, peak_t: float, mid_t: float, mid_alpha: float, crimson_start: bool = false) -> GradientTexture1D:
	var grad := Gradient.new()
	var start_rgb := Color(1.0, 0.68, 0.70, 0.0) if crimson_start else Color(1.0, 1.0, 1.0, 0.0)
	var peak_rgb := Color(1.0, 0.74, 0.76, peak_alpha) if crimson_start else Color(1.0, 1.0, 1.0, peak_alpha)
	grad.set_color(0, start_rgb)
	grad.add_point(peak_t, peak_rgb)
	grad.add_point(mid_t, Color(0.95, 0.97, 1.0, mid_alpha))
	grad.set_color(grad.get_point_count() - 1, Color(0.90, 0.93, 0.98, 0.0))
	var gtex := GradientTexture1D.new()
	gtex.gradient = grad
	return gtex


func _make_scale_curve(start_s: float, mid_s: float, end_s: float) -> CurveTexture:
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, start_s))
	curve.add_point(Vector2(0.35, mid_s))
	curve.add_point(Vector2(1.0, end_s))
	var ctex := CurveTexture.new()
	ctex.curve = curve
	return ctex


func _make_soft_spray_material(tint: Color, prox_dist: float, tex: Texture2D, use_prox: bool = true) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.billboard_keep_scale = true
	mat.proximity_fade_enabled = use_prox and not _compat_no_prox_fade
	mat.proximity_fade_distance = prox_dist
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
	mat.albedo_color = tint
	mat.albedo_texture = tex
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.92
	mat.metallic_specular = 0.05
	mat.backlight_enabled = true
	mat.backlight = Color(0.92, 0.90, 0.94, 1.0)
	if use_prox:
		_spray_mats_prox.append(mat)
	return mat


func set_compat_particle_mode(disable_prox_fade: bool) -> void:
	_compat_no_prox_fade = disable_prox_fade
	for mat in _spray_mats_prox:
		if mat != null:
			mat.proximity_fade_enabled = not disable_prox_fade


func _setup_particle_emitters() -> void:
	if not _spray_emitters.is_empty():
		return

	# Optimized counts (~45% fewer) with ~25% larger quads & tuned alpha for identical density at half overdraw.
	var rear_mat: StandardMaterial3D = _make_soft_spray_material(Color(0.68, 0.72, 0.77, 0.56), 0.78, SPRAY_MIST_TEX, true)
	var front_mat: StandardMaterial3D = _make_soft_spray_material(Color(0.69, 0.73, 0.78, 0.48), 0.68, SPRAY_MIST_TEX, true)
	var wake_mat: StandardMaterial3D = _make_soft_spray_material(Color(0.64, 0.69, 0.75, 0.43), 0.85, SPRAY_MIST_TEX, true)
	var drop_mat: StandardMaterial3D = _make_soft_spray_material(Color(0.76, 0.81, 0.88, 0.52), 0.35, DROPLET_TEX, false)

	var rear_quad := QuadMesh.new()
	rear_quad.size = Vector2(1.94, 1.94)
	rear_quad.material = rear_mat

	var front_quad := QuadMesh.new()
	front_quad.size = Vector2(1.19, 1.19)
	front_quad.material = front_mat

	var wake_quad := QuadMesh.new()
	wake_quad.size = Vector2(2.44, 2.19)
	wake_quad.material = wake_mat

	var drop_quad := QuadMesh.new()
	drop_quad.size = Vector2(0.28, 0.28)
	drop_quad.material = drop_mat

	var wheel_specs := [
		{"anchor": wheel_spray_fl, "name": "SprayEmitter_FL", "is_rear": false, "side": -1.0},
		{"anchor": wheel_spray_fr, "name": "SprayEmitter_FR", "is_rear": false, "side": 1.0},
		{"anchor": wheel_spray_rl, "name": "SprayEmitter_RL", "is_rear": true, "side": -1.0},
		{"anchor": wheel_spray_rr, "name": "SprayEmitter_RR", "is_rear": true, "side": 1.0},
	]
	for spec in wheel_specs:
		var anchor: Marker3D = spec["anchor"]
		if anchor == null:
			continue
		var is_rear: bool = spec["is_rear"]
		var side: float = spec["side"]
		var gp := GPUParticles3D.new()
		gp.name = spec["name"]
		gp.amount = 44 if is_rear else 21
		gp.lifetime = 0.76 if is_rear else 0.48
		gp.fixed_fps = 30
		gp.local_coords = false
		gp.emitting = false
		gp.amount_ratio = 0.0
		gp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		gp.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		gp.visibility_aabb = AABB(Vector3(-8.0, -2.0, -6.0), Vector3(16.0, 10.0, 42.0))

		var ppm := ParticleProcessMaterial.new()
		ppm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
		ppm.emission_box_extents = Vector3(0.24, 0.14, 0.28) if is_rear else Vector3(0.18, 0.10, 0.22)
		ppm.direction = Vector3(side * (0.14 if is_rear else 0.28), 0.34 if is_rear else 0.20, 1.0).normalized()
		ppm.spread = 17.0 if is_rear else 14.0
		ppm.initial_velocity_min = 2.0
		ppm.initial_velocity_max = 4.5
		ppm.gravity = Vector3(0.0, -2.2, 0.0)
		ppm.damping_min = 0.8
		ppm.damping_max = 1.6
		ppm.angle_min = -180.0
		ppm.angle_max = 180.0
		ppm.scale_curve = _make_scale_curve(0.42, 1.15, 1.95) if is_rear else _make_scale_curve(0.32, 0.78, 1.25)
		ppm.color_ramp = _make_alpha_ramp(0.88, 0.14, 0.56, 0.52, is_rear) if is_rear else _make_alpha_ramp(0.75, 0.16, 0.55, 0.36, false)
		ppm.turbulence_enabled = true
		ppm.turbulence_noise_strength = 0.65 if is_rear else 0.40
		ppm.turbulence_noise_scale = 2.4
		gp.process_material = ppm
		gp.draw_pass_1 = rear_quad if is_rear else front_quad
		anchor.add_child(gp)
		_spray_emitters.append({"node": gp, "ppm": ppm, "is_rear": is_rear})

		# System D (Part 2): Rear tire arc droplets (no proximity fade depth reads).
		if is_rear:
			var dp := GPUParticles3D.new()
			dp.name = "WheelDroplets_%s" % ("RL" if side < 0.0 else "RR")
			dp.amount = 23
			dp.lifetime = 0.44
			dp.fixed_fps = 30
			dp.local_coords = false
			dp.emitting = false
			dp.amount_ratio = 0.0
			dp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			dp.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
			dp.visibility_aabb = AABB(Vector3(-6.0, -2.0, -4.0), Vector3(12.0, 8.0, 26.0))

			var dppm := ParticleProcessMaterial.new()
			dppm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
			dppm.emission_box_extents = Vector3(0.20, 0.08, 0.22)
			dppm.direction = Vector3(side * 0.12, 0.68, 0.72).normalized()
			dppm.spread = 22.0
			dppm.initial_velocity_min = 3.0
			dppm.initial_velocity_max = 6.2
			dppm.gravity = Vector3(0.0, -11.0, 0.0)
			dppm.angle_min = -180.0
			dppm.angle_max = 180.0
			dppm.scale_min = 0.48
			dppm.scale_max = 1.00
			dppm.color_ramp = _make_alpha_ramp(0.92, 0.10, 0.60, 0.60, false)
			dp.process_material = dppm
			dp.draw_pass_1 = drop_quad
			anchor.add_child(dp)
			_droplet_emitters.append(dp)

	# System C: Rear wing vortex wake & hanging dirty-air mist (subtle crimson start tint for distant cars).
	if rear_wing_mist != null:
		_wake_emitter = GPUParticles3D.new()
		_wake_emitter.name = "WakeMistEmitter"
		_wake_emitter.amount = 31
		_wake_emitter.lifetime = 1.35
		_wake_emitter.fixed_fps = 30
		_wake_emitter.local_coords = false
		_wake_emitter.emitting = false
		_wake_emitter.amount_ratio = 0.0
		_wake_emitter.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_wake_emitter.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		_wake_emitter.visibility_aabb = AABB(Vector3(-12.0, -3.0, -6.0), Vector3(24.0, 14.0, 56.0))

		var wppm := ParticleProcessMaterial.new()
		wppm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
		wppm.emission_box_extents = Vector3(0.95, 0.28, 0.25)
		wppm.direction = Vector3(0.0, 0.24, 1.0).normalized()
		wppm.spread = 24.0
		wppm.initial_velocity_min = 1.6
		wppm.initial_velocity_max = 3.8
		wppm.gravity = Vector3(0.0, 0.15, 0.0)
		wppm.damping_min = 1.1
		wppm.damping_max = 2.2
		wppm.scale_curve = _make_scale_curve(0.65, 1.75, 2.85)
		wppm.color_ramp = _make_alpha_ramp(0.76, 0.18, 0.55, 0.45, true)
		wppm.turbulence_enabled = true
		wppm.turbulence_noise_strength = 1.15
		wppm.turbulence_noise_scale = 1.6
		_wake_emitter.process_material = wppm
		_wake_emitter.draw_pass_1 = wake_quad
		rear_wing_mist.add_child(_wake_emitter)


func set_particles_enabled(enabled: bool) -> void:
	_particles_enabled = enabled
	if not enabled:
		reset_particles()


func update_spray(forward_speed: float, wetness: float, cam_pos: Vector3, is_light_allowed: bool = true, density_scale: float = 1.0) -> void:
	var spd: float = absf(forward_speed)
	if rear_spray_light != null:
		if _spray_light_enabled and is_light_allowed:
			var speed_light_t: float = clampf((spd - 1.0) / 15.0, 0.0, 1.0)
			rear_spray_light.light_color = _spray_light_color
			rear_spray_light.light_energy = lerpf(_spray_light_idle_energy, _spray_light_max_energy, speed_light_t)
			rear_spray_light.visible = rear_spray_light.light_energy > 0.001
			rear_spray_light.shadow_enabled = false
		else:
			rear_spray_light.light_energy = 0.0
			rear_spray_light.visible = false
	if _spray_emitters.is_empty():
		return
	var eff_wet: float = clampf(wetness, 0.0, 1.0) if _particles_enabled else 0.0
	var speed_t: float = clampf((spd - 2.0) / 22.0, 0.0, 1.0)
	var cam_dist: float = global_position.distance_to(cam_pos)
	# Aggressive distance taper: full density < 28 m, fading to 0 beyond 65 m.
	var dist_scale: float = clampf(1.0 - (cam_dist - 28.0) / 37.0, 0.0, 1.0)
	if eff_wet <= 0.01 or speed_t <= 0.001 or dist_scale <= 0.001:
		for entry in _spray_emitters:
			var gp := entry["node"] as GPUParticles3D
			gp.emitting = false
			gp.amount_ratio = 0.0
		for dp in _droplet_emitters:
			dp.emitting = false
			dp.amount_ratio = 0.0
		if _wake_emitter != null:
			_wake_emitter.emitting = false
			_wake_emitter.amount_ratio = 0.0
		return

	var eff_scale: float = dist_scale * clampf(density_scale, 0.25, 1.0)
	var spray_ratio: float = clampf(pow(speed_t, 0.85) * eff_wet * eff_scale, 0.0, 1.0)
	var wake_ratio: float = clampf(pow(speed_t, 0.90) * eff_wet * eff_scale, 0.0, 1.0)

	for entry in _spray_emitters:
		var gp := entry["node"] as GPUParticles3D
		var ppm := entry["ppm"] as ParticleProcessMaterial
		var is_rear: bool = entry["is_rear"]
		gp.emitting = true
		gp.amount_ratio = spray_ratio
		var v_base: float = lerpf(1.4, 7.2 if is_rear else 4.5, speed_t)
		ppm.initial_velocity_min = v_base * 0.58
		ppm.initial_velocity_max = v_base * 1.15
		ppm.scale_min = lerpf(0.60, 1.05 if is_rear else 0.85, speed_t)
		ppm.scale_max = lerpf(0.90, 1.50 if is_rear else 1.20, speed_t)

	for dp in _droplet_emitters:
		dp.emitting = true
		dp.amount_ratio = spray_ratio
		var dppm := dp.process_material as ParticleProcessMaterial
		if dppm != null:
			var dv: float = lerpf(2.2, 7.4, speed_t)
			dppm.initial_velocity_min = dv * 0.62
			dppm.initial_velocity_max = dv * 1.15

	if _wake_emitter != null:
		_wake_emitter.emitting = true
		_wake_emitter.amount_ratio = wake_ratio
		var wppm := _wake_emitter.process_material as ParticleProcessMaterial
		if wppm != null:
			wppm.initial_velocity_min = lerpf(1.0, 3.2, speed_t)
			wppm.initial_velocity_max = lerpf(2.2, 5.4, speed_t)


func reset_particles() -> void:
	for entry in _spray_emitters:
		var gp := entry["node"] as GPUParticles3D
		gp.restart()
		gp.emitting = false
		gp.amount_ratio = 0.0
	for dp in _droplet_emitters:
		dp.restart()
		dp.emitting = false
		dp.amount_ratio = 0.0
	if _wake_emitter != null:
		_wake_emitter.restart()
		_wake_emitter.emitting = false
		_wake_emitter.amount_ratio = 0.0


func set_livery_color(color: Color, is_metallic: bool = true) -> void:
	_bind_model_nodes()
	if model_root == null:
		return

	_apply_shared_pbr_materials()
	_is_metallic_livery = is_metallic

	# Duplicate the PBR CarPaint resource so metallic/roughness/clearcoat/flake normals stay intact.
	_paint_material = car_paint_material.duplicate() as StandardMaterial3D
	_paint_material.resource_name = "CarPaint"
	_paint_material.albedo_color = color
	_apply_paint_finish()

	for child in model_root.get_children():
		if not (child is MeshInstance3D) or child.mesh == null:
			continue
		var mi := child as MeshInstance3D
		for s in range(mi.mesh.get_surface_count()):
			var src_mat: Material = mi.mesh.surface_get_material(s)
			if src_mat != null and src_mat.resource_name == "CarPaint":
				mi.set_surface_override_material(s, _paint_material)


func _apply_paint_finish() -> void:
	if _paint_material == null:
		return
	if _is_metallic_livery:
		_paint_material.metallic = 0.42
		_paint_material.roughness = lerpf(0.30, 0.25, _rain_wetness)
		_paint_material.clearcoat_enabled = true
		_paint_material.clearcoat = 1.0
		_paint_material.clearcoat_roughness = lerpf(0.05, 0.03, _rain_wetness)
		_paint_material.normal_enabled = true
		_paint_material.normal_scale = 0.16
	else:
		# Solid gloss race livery (e.g., Ferrari Red, Modena Yellow, Championship White).
		_paint_material.metallic = 0.0
		_paint_material.roughness = lerpf(0.22, 0.16, _rain_wetness)
		_paint_material.clearcoat_enabled = true
		_paint_material.clearcoat = 1.0
		_paint_material.clearcoat_roughness = lerpf(0.05, 0.025, _rain_wetness)
		_paint_material.normal_enabled = false


func set_rain_wetness(wetness: float) -> void:
	_rain_wetness = clampf(wetness, 0.0, 1.0)
	_apply_paint_finish()


func set_rear_spray_light(idle_energy: float, max_energy: float, color: Color, enabled: bool) -> void:
	_spray_light_idle_energy = idle_energy
	_spray_light_max_energy = max_energy
	_spray_light_color = color
	_spray_light_enabled = enabled
	if rear_spray_light == null:
		return
	rear_spray_light.light_color = color
	rear_spray_light.light_energy = idle_energy if enabled else 0.0
	rear_spray_light.visible = enabled and idle_energy > 0.001
	rear_spray_light.shadow_enabled = false


func update_wheels(forward_speed: float, steer_angle_rad: float, delta: float) -> void:
	if not _bound:
		_bind_model_nodes()

	var max_rad: float = deg_to_rad(max_steer_angle_deg)
	_steer_angle_rad = clampf(steer_angle_rad, -max_rad, max_rad)
	# Forward motion along -Z rolls wheel top (+Y) toward -Z => negative X rotation.
	_front_spin_angle = fposmod(_front_spin_angle - (forward_speed / maxf(front_wheel_radius, 0.05)) * delta, TAU)
	_rear_spin_angle = fposmod(_rear_spin_angle - (forward_speed / maxf(rear_wheel_radius, 0.05)) * delta, TAU)

	if wheel_fl != null:
		wheel_fl.rotation.y = _steer_angle_rad
		wheel_fl.rotation.x = _front_spin_angle
	if wheel_fr != null:
		wheel_fr.rotation.y = _steer_angle_rad
		wheel_fr.rotation.x = _front_spin_angle
	if wheel_rl != null:
		wheel_rl.rotation.x = _rear_spin_angle
	if wheel_rr != null:
		wheel_rr.rotation.x = _rear_spin_angle

	# Front brake calipers steer around the exact axle center without spinning.
	if caliper_fl != null:
		caliper_fl.rotation.y = _steer_angle_rad
	if caliper_fr != null:
		caliper_fr.rotation.y = _steer_angle_rad


func reset_visuals() -> void:
	_front_spin_angle = 0.0
	_rear_spin_angle = 0.0
	_steer_angle_rad = 0.0
	update_wheels(0.0, 0.0, 0.0)
	reset_particles()
	if rear_spray_light != null:
		rear_spray_light.light_color = _spray_light_color
		rear_spray_light.light_energy = _spray_light_idle_energy if _spray_light_enabled else 0.0
		rear_spray_light.visible = _spray_light_enabled and _spray_light_idle_energy > 0.001


func get_wheel_spin_angle() -> float:
	return _front_spin_angle


func get_steer_angle_rad() -> float:
	return _steer_angle_rad


func get_anchor_nodes() -> Dictionary:
	return {
		"WheelSpray_FL": wheel_spray_fl,
		"WheelSpray_FR": wheel_spray_fr,
		"WheelSpray_RL": wheel_spray_rl,
		"WheelSpray_RR": wheel_spray_rr,
		"Headlight_L": headlight_l,
		"Headlight_R": headlight_r,
		"Taillight_L": taillight_l,
		"Taillight_R": taillight_r,
		"RearWingMist": rear_wing_mist,
	}


func get_model_parts() -> Dictionary:
	_bind_model_nodes()
	return {
		"Chassis": chassis,
		"FrontWing": front_wing,
		"RearWing": rear_wing,
		"FloorDiffuser": floor_diffuser,
		"CockpitWindshield": cockpit_windshield,
		"HeadlightLens_L": headlight_lens_l,
		"HeadlightLens_R": headlight_lens_r,
		"TaillightLens_L": taillight_lens_l,
		"TaillightLens_R": taillight_lens_r,
		"Wheel_FL": wheel_fl,
		"Wheel_FR": wheel_fr,
		"Wheel_RL": wheel_rl,
		"Wheel_RR": wheel_rr,
		"BrakeCaliper_FL": caliper_fl,
		"BrakeCaliper_FR": caliper_fr,
		"BrakeCaliper_RL": caliper_rl,
		"BrakeCaliper_RR": caliper_rr,
	}
