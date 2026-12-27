class_name RaceCameraRig
extends Node3D
## Low chase/broadcast Camera3D rig anchored behind the racing pack (or Car 0 in player mode).
## Frames nearby cars alongside the road, curbs, barriers, and upcoming track ahead.

@export var race_manager_path: NodePath = NodePath("../RaceManager")
@export var track_builder_path: NodePath = NodePath("../TrackSystem")
@export var reference_camera_path: NodePath = NodePath("../ReferenceCamera")
@export var chase_distance: float = 17.5
@export var chase_height: float = 3.6
@export var lateral_bias: float = 1.9
@export var look_ahead_distance: float = 34.0
@export var look_height: float = 0.9
@export var follow_smooth: float = 7.5
@export var look_smooth: float = 10.0

@onready var chase_camera: Camera3D = $ChaseCamera

var _race_manager: RaceManager
var _track_builder: TrackBuilder
var _reference_camera: Camera3D
var _use_static_cam: bool = false
var _smoothed_look_target: Vector3 = Vector3.ZERO
var _has_snapped: bool = false


func _ready() -> void:
	_race_manager = get_node_or_null(race_manager_path) as RaceManager
	_track_builder = get_node_or_null(track_builder_path) as TrackBuilder
	_reference_camera = get_node_or_null(reference_camera_path) as Camera3D

	if _race_manager != null:
		_race_manager.race_reset.connect(_on_race_reset)

	call_deferred("snap_to_target")


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_C:
			toggle_camera_mode()


func toggle_camera_mode() -> void:
	_use_static_cam = not _use_static_cam
	if _use_static_cam and _reference_camera != null:
		_reference_camera.make_current()
	elif chase_camera != null:
		chase_camera.make_current()


func is_static_camera_active() -> bool:
	return _use_static_cam


func _on_race_reset(_seed_value: int) -> void:
	snap_to_target()


func _compute_desired_pose() -> Dictionary:
	if _race_manager == null or _track_builder == null or not _track_builder.is_built():
		return {
			"pos": Vector3(2.2, 3.8, 49.0),
			"target": Vector3(0.5, 0.9, 6.0),
		}

	var ref: Dictionary = {}
	if _race_manager.player_controls_car_0 and not _race_manager.car_states.is_empty():
		var st0: Dictionary = _race_manager.car_states[0]
		ref = {"s": st0["s"], "lat": float(st0["lat"]) * 0.5}
	else:
		ref = _race_manager.get_pack_reference_state()

	var s_anchor: float = ref["s"]
	var lat_anchor: float = ref["lat"]

	var cam_smp: Dictionary = _track_builder.sample_at_distance(s_anchor - chase_distance)
	var look_smp: Dictionary = _track_builder.sample_at_distance(s_anchor + look_ahead_distance)

	var cam_lat: float = clampf(lat_anchor + (0.0 if _race_manager.player_controls_car_0 else lateral_bias), -5.0, 5.0)
	var cam_pos: Vector3 = (cam_smp["pos"] as Vector3) + (cam_smp["right"] as Vector3) * cam_lat + (cam_smp["up"] as Vector3) * chase_height
	var look_target: Vector3 = (look_smp["pos"] as Vector3) + (look_smp["right"] as Vector3) * (lat_anchor * 0.4) + (look_smp["up"] as Vector3) * look_height

	return {
		"pos": cam_pos,
		"target": look_target,
	}


func snap_to_target() -> void:
	var pose: Dictionary = _compute_desired_pose()
	global_position = pose["pos"]
	_smoothed_look_target = pose["target"]
	if chase_camera != null:
		chase_camera.look_at(_smoothed_look_target, Vector3.UP)
	_has_snapped = true


func _process(delta: float) -> void:
	if _use_static_cam or chase_camera == null:
		return
	if not _has_snapped:
		snap_to_target()
		return

	var pose: Dictionary = _compute_desired_pose()
	var t_pos: float = clampf(follow_smooth * delta, 0.0, 1.0)
	var t_look: float = clampf(look_smooth * delta, 0.0, 1.0)
	global_position = global_position.lerp(pose["pos"], t_pos)
	_smoothed_look_target = _smoothed_look_target.lerp(pose["target"], t_look)
	chase_camera.look_at(_smoothed_look_target, Vector3.UP)
