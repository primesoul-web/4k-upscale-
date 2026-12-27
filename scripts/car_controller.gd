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

var _front_spin_angle: float = 0.0
var _rear_spin_angle: float = 0.0
var _steer_angle_rad: float = 0.0
var _bound: bool = false
var _paint_material: StandardMaterial3D
var _is_metallic_livery: bool = true
var _rain_wetness: float = 0.0


func _ready() -> void:
	_bind_model_nodes()
	_apply_shared_pbr_materials()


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
		for s in range(mi.mesh.get_surface_count()):
			var src_mat: Material = mi.mesh.surface_get_material(s)
			if src_mat == null or src_mat.resource_name == "CarPaint":
				continue
			var replacement: Material = slot_map.get(src_mat.resource_name)
			if replacement != null:
				mi.set_surface_override_material(s, replacement)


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
		_paint_material.metallic = 0.88
		_paint_material.roughness = lerpf(0.28, 0.22, _rain_wetness)
		_paint_material.clearcoat_enabled = true
		_paint_material.clearcoat = 1.0
		_paint_material.clearcoat_roughness = lerpf(0.06, 0.03, _rain_wetness)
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
