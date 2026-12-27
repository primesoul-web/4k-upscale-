class_name CarController
extends Node3D
## Reusable flat-shaded racing car visual controller.
## Forward direction is -Z; origin sits at ground level centered between the 4 wheels.

@export var wheel_radius: float = 0.35
@export var max_steer_angle_deg: float = 28.0
@export var wheelbase: float = 2.84

@onready var chassis_mesh: MeshInstance3D = $Chassis
@onready var wheel_fl_pivot: Node3D = $Wheel_FL
@onready var wheel_fr_pivot: Node3D = $Wheel_FR
@onready var wheel_fl_spin: Node3D = $Wheel_FL/WheelSpin_FL
@onready var wheel_fr_spin: Node3D = $Wheel_FR/WheelSpin_FR
@onready var wheel_rl_spin: Node3D = $Wheel_RL/WheelSpin_RL
@onready var wheel_rr_spin: Node3D = $Wheel_RR/WheelSpin_RR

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

var _wheel_spin_angle: float = 0.0
var _steer_angle_rad: float = 0.0


func set_livery_color(color: Color) -> void:
	if chassis_mesh == null:
		chassis_mesh = get_node_or_null("Chassis") as MeshInstance3D
	if chassis_mesh == null:
		return
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 1.0
	mat.metallic = 0.0
	mat.metallic_specular = 0.0
	chassis_mesh.material_override = mat


func update_wheels(forward_speed: float, steer_angle_rad: float, delta: float) -> void:
	var max_rad: float = deg_to_rad(max_steer_angle_deg)
	_steer_angle_rad = clampf(steer_angle_rad, -max_rad, max_rad)
	# Forward motion along -Z rolls the wheel top (+Y) toward -Z => negative X rotation.
	_wheel_spin_angle = fposmod(_wheel_spin_angle - (forward_speed / maxf(wheel_radius, 0.05)) * delta, TAU)

	if wheel_fl_pivot != null:
		wheel_fl_pivot.rotation.y = _steer_angle_rad
	if wheel_fr_pivot != null:
		wheel_fr_pivot.rotation.y = _steer_angle_rad
	if wheel_fl_spin != null:
		wheel_fl_spin.rotation.x = _wheel_spin_angle
	if wheel_fr_spin != null:
		wheel_fr_spin.rotation.x = _wheel_spin_angle
	if wheel_rl_spin != null:
		wheel_rl_spin.rotation.x = _wheel_spin_angle
	if wheel_rr_spin != null:
		wheel_rr_spin.rotation.x = _wheel_spin_angle


func reset_visuals() -> void:
	_wheel_spin_angle = 0.0
	_steer_angle_rad = 0.0
	update_wheels(0.0, 0.0, 0.0)


func get_wheel_spin_angle() -> float:
	return _wheel_spin_angle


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
