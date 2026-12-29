class_name RaceManager
extends Node3D
## Spawns an 8-car grid and runs a deterministic fixed-timestep spline-following race.
## Supports repeatable replays via `race_seed` and an optional player override for Car 0.

signal race_reset(seed_value: int)
signal player_mode_changed(enabled: bool)

const LIVERY_COLORS: Array[Color] = [
	Color(0.84, 0.16, 0.16, 1.0), # 0: Crimson Red
	Color(0.14, 0.36, 0.85, 1.0), # 1: Cobalt Blue
	Color(0.92, 0.76, 0.12, 1.0), # 2: Racing Yellow
	Color(0.14, 0.68, 0.32, 1.0), # 3: Emerald Green
	Color(0.94, 0.44, 0.10, 1.0), # 4: Sunset Orange
	Color(0.8745, 0.8941, 0.9176, 1.0), # 5: Off-White (#DFE4EA)
	Color(0.12, 0.64, 0.68, 1.0), # 6: Slate Teal
	Color(0.52, 0.24, 0.78, 1.0), # 7: Royal Purple
]

@export var track_builder_path: NodePath = NodePath("../TrackSystem")
@export var car_scene: PackedScene = preload("res://scenes/car_base.tscn")
@export var car_count: int = 8
@export var race_seed: int = 42069
@export var player_controls_car_0: bool = false
@export var auto_start_race: bool = true

@export_group("Grid Layout")
@export var start_line_world_z: float = 0.0
@export var pole_distance_behind_line: float = 10.0
@export var row_spacing: float = 4.0
@export var lane_offset: float = 2.6

@export_group("Player Physics")
@export var player_max_speed: float = 54.0
@export var player_accel: float = 16.0
@export var player_brake: float = 24.0
@export var player_drag: float = 4.5
@export var player_steer_rate: float = 11.5

var track_builder: TrackBuilder
var cars: Array[CarController] = []
var car_states: Array[Dictionary] = []
var car_configs: Array[Dictionary] = []
var race_time: float = 0.0
var is_running: bool = true
var _start_line_s: float = 0.0
var _rng := RandomNumberGenerator.new()
var _spray_wetness: float = 1.0
var _particles_enabled: bool = true
var max_active_spray_lights: int = 3
var particle_density_scale: float = 1.0
var asphalt_fallback_material: ShaderMaterial = null
var _use_asphalt_fallback: bool = false
var _car_dist_sq: PackedFloat32Array = PackedFloat32Array()
var _car_rank_buf: PackedInt32Array = PackedInt32Array()
var _car_light_allowed: PackedByteArray = PackedByteArray()


func _ready() -> void:
	track_builder = get_node_or_null(track_builder_path) as TrackBuilder
	if track_builder == null:
		push_error("RaceManager: TrackBuilder node not found.")
		return
	if not track_builder.is_built():
		track_builder.build_track()

	_find_start_line_distance()
	_spawn_cars()
	reset_race()
	is_running = auto_start_race


func set_particles_context(wetness: float, enabled: bool) -> void:
	_spray_wetness = clampf(wetness, 0.0, 1.0)
	_particles_enabled = enabled
	var vp := get_viewport()
	var cam: Camera3D = vp.get_camera_3d() if vp != null else null
	var cam_pos: Vector3 = cam.global_position if cam != null else Vector3(2.2, 3.8, 49.0)
	for i in range(cars.size()):
		cars[i].set_particles_enabled(enabled)
	_refresh_closest_lights_and_spray(cam_pos)


func set_optimization_budget(max_lights: int, density_scale: float, disable_prox_fade: bool) -> void:
	max_active_spray_lights = max_lights
	particle_density_scale = clampf(density_scale, 0.25, 1.0)
	for car in cars:
		if car != null and car.has_method("set_compat_particle_mode"):
			car.call("set_compat_particle_mode", disable_prox_fade)
	var vp := get_viewport()
	var cam: Camera3D = vp.get_camera_3d() if vp != null else null
	var cam_pos: Vector3 = cam.global_position if cam != null else Vector3(2.2, 3.8, 49.0)
	_refresh_closest_lights_and_spray(cam_pos)


func set_asphalt_fallback(mat: ShaderMaterial, enabled: bool) -> void:
	asphalt_fallback_material = mat
	_use_asphalt_fallback = enabled
	if mat != null:
		mat.set_shader_parameter("compat_reflection_fallback", enabled)
		if not enabled:
			mat.set_shader_parameter("tail_glow_0", Vector4.ZERO)
			mat.set_shader_parameter("tail_glow_1", Vector4.ZERO)
			mat.set_shader_parameter("tail_glow_2", Vector4.ZERO)
			mat.set_shader_parameter("tail_glow_3", Vector4.ZERO)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("reset_race"):
		reset_race()
	elif event.is_action_pressed("toggle_player"):
		set_player_control(not player_controls_car_0)


func set_player_control(enabled: bool) -> void:
	player_controls_car_0 = enabled
	player_mode_changed.emit(player_controls_car_0)


func _find_start_line_distance() -> void:
	var length: float = track_builder.get_track_length()
	var best_d: float = INF
	var best_s: float = 0.0
	var s: float = 0.0
	while s < length:
		var smp: Dictionary = track_builder.sample_at_distance(s)
		var pos: Vector3 = smp["pos"]
		var d: float = pos.distance_squared_to(Vector3(0.0, 0.18, start_line_world_z))
		if d < best_d:
			best_d = d
			best_s = s
		s += 1.0
	_start_line_s = best_s


func _spawn_cars() -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	cars.clear()

	for i in range(car_count):
		var car := car_scene.instantiate() as CarController
		car.name = "Car_%02d" % i
		add_child(car)
		var is_solid_gloss: bool = i in [0, 2, 5] # Red, Yellow, White as solid gloss clearcoat
		car.set_livery_color(LIVERY_COLORS[i % LIVERY_COLORS.size()], not is_solid_gloss)
		cars.append(car)


func _build_deterministic_configs() -> void:
	car_configs.clear()
	_rng.seed = race_seed
	for i in range(car_count):
		var side: float = -1.0 if (i % 2 == 0) else 1.0
		var cfg := {
			"index": i,
			"grid_s_offset": -(pole_distance_behind_line + float(i) * row_spacing),
			"grid_lat": side * lane_offset,
			"base_line_offset": side * _rng.randf_range(0.6, 2.2),
			"apex_bias": _rng.randf_range(2.2, 3.8),
			"speed_scale": _rng.randf_range(0.93, 1.04),
			"brake_scale": _rng.randf_range(0.92, 1.08),
			"accel_scale": _rng.randf_range(0.92, 1.06),
			"weave_amp": _rng.randf_range(0.2, 0.75),
			"weave_freq": _rng.randf_range(0.25, 0.55),
			"weave_phase": _rng.randf_range(0.0, TAU),
			"launch_delay": _rng.randf_range(0.0, 0.22),
		}
		car_configs.append(cfg)


const TAIL_GLOW_NAMES := ["tail_glow_0", "tail_glow_1", "tail_glow_2", "tail_glow_3"]

func reset_race() -> void:
	if track_builder == null or not track_builder.is_built():
		return
	_build_deterministic_configs()
	car_states.clear()
	race_time = 0.0
	var track_len: float = track_builder.get_track_length()

	for i in range(cars.size()):
		var cfg: Dictionary = car_configs[i]
		var start_s: float = fposmod(_start_line_s + float(cfg["grid_s_offset"]), track_len)
		var state := {
			"s": start_s,
			"distance_total": float(cfg["grid_s_offset"]),
			"lap": 0,
			"lat": float(cfg["grid_lat"]),
			"lat_vel": 0.0,
			"speed": 0.0,
			"heading_offset": 0.0,
			"steer_angle": 0.0,
		}
		car_states.append(state)
		cars[i].reset_visuals()
		_apply_car_transform(i)

	var vp := get_viewport()
	var cam: Camera3D = vp.get_camera_3d() if vp != null else null
	var cam_pos: Vector3 = cam.global_position if cam != null else Vector3(2.2, 3.8, 49.0)
	_refresh_closest_lights_and_spray(cam_pos)
	race_reset.emit(race_seed)


func advance_deterministic(seconds: float, step_dt: float = 1.0 / 60.0) -> void:
	var steps: int = int(round(seconds / step_dt))
	for _i in range(steps):
		step_simulation(step_dt)


func _physics_process(delta: float) -> void:
	if not is_running or track_builder == null or not track_builder.is_built():
		return
	step_simulation(delta)


func step_simulation(delta: float) -> void:
	race_time += delta
	var track_len: float = track_builder.get_track_length()
	var max_lat: float = track_builder.get_max_lateral_offset(1.05)

	var ai_max_lat: float = (track_builder.road_width * 0.5) - 1.12

	# Process cars in race order so leaders hold their racing line and trailing cars cleanly avoid clipping.
	var order: Array[int] = []
	for idx in range(cars.size()):
		order.append(idx)
	order.sort_custom(func(a: int, b: int) -> bool:
		var da: float = float(car_states[a]["distance_total"])
		var db: float = float(car_states[b]["distance_total"])
		if absf(da - db) > 0.001:
			return da > db
		return a < b
	)

	for rank in range(order.size()):
		var i: int = order[rank]
		var cfg: Dictionary = car_configs[i]
		var st: Dictionary = car_states[i]
		var smp: Dictionary = track_builder.sample_at_distance(st["s"])
		var speed: float = st["speed"]
		var lat: float = st["lat"]
		var lat_vel: float = st["lat_vel"]
		var steer_angle: float = 0.0

		if i == 0 and player_controls_car_0:
			var throttle: float = Input.get_axis("move_back", "move_forward")
			var steer_in: float = Input.get_axis("steer_right", "steer_left") # +1 left, -1 right
			if throttle > 0.01:
				speed += player_accel * throttle * delta
			elif throttle < -0.01:
				if speed > 1.0:
					speed += player_brake * throttle * delta
				else:
					speed += player_accel * 0.4 * throttle * delta
			else:
				speed = move_toward(speed, 0.0, player_drag * delta)
			speed = clampf(speed, -10.0, player_max_speed)

			var target_lat_vel: float = -steer_in * player_steer_rate * clampf(absf(speed) / 14.0, 0.25, 1.0)
			lat_vel = lerpf(lat_vel, target_lat_vel, clampf(8.0 * delta, 0.0, 1.0))
			lat += lat_vel * delta
			if absf(lat) > max_lat:
				lat = clampf(lat, -max_lat, max_lat)
				lat_vel *= -0.2

			steer_angle = steer_in * deg_to_rad(22.0)
		else:
			if race_time >= float(cfg["launch_delay"]):
				var look_ahead: float = clampf(speed * 0.55 + 8.0, 10.0, 42.0)
				var smp_ahead: Dictionary = track_builder.sample_at_distance(float(st["s"]) + look_ahead)
				var target_v: float = minf(float(smp["target_speed"]), float(smp_ahead["target_speed"]) * float(cfg["brake_scale"])) * float(cfg["speed_scale"])
				target_v = clampf(target_v, 14.0, track_builder.max_straight_speed * 1.08)

				# Racing line: hug inside apex proportional to upcoming curvature + subtle deterministic weave.
				var kappa_ahead: float = smp_ahead["curvature"]
				var apex_shift: float = clampf(kappa_ahead * 260.0, -1.0, 1.0) * float(cfg["apex_bias"])
				var weave: float = sin(race_time * float(cfg["weave_freq"]) + float(cfg["weave_phase"])) * float(cfg["weave_amp"])
				var desired_lat: float = clampf(float(cfg["base_line_offset"]) + apex_shift + weave, -ai_max_lat, ai_max_lat)

				# Deterministic proximity check against cars ahead in the pack.
				for ahead_rank in range(rank):
					var j: int = order[ahead_rank]
					var st_j: Dictionary = car_states[j]
					var gap: float = float(st_j["distance_total"]) - float(st["distance_total"])
					if gap > 0.0 and gap < 7.8:
						var lat_j: float = st_j["lat"]
						var lat_diff: float = lat - lat_j
						if absf(lat_diff) < 2.8:
							# Pass on whichever side offers more room inside the curbs.
							var left_opt: float = lat_j - 3.0
							var right_opt: float = lat_j + 3.0
							var can_left: bool = left_opt >= -ai_max_lat
							var can_right: bool = right_opt <= ai_max_lat
							if can_left and can_right:
								desired_lat = left_opt if lat_diff <= 0.0 else right_opt
							elif can_left:
								desired_lat = left_opt
							elif can_right:
								desired_lat = right_opt
							if gap < 5.8 and absf(lat_diff) < 2.35:
								target_v = minf(target_v, float(st_j["speed"]) * 0.94)

				if speed < target_v:
					speed = minf(target_v, speed + track_builder.max_engine_accel * float(cfg["accel_scale"]) * delta)
				else:
					speed = maxf(target_v, speed - track_builder.max_braking_decel * float(cfg["brake_scale"]) * delta)

				var lat_err: float = desired_lat - lat
				lat_vel = clampf(lat_err * 2.4, -5.5, 5.5)
				lat = clampf(lat + lat_vel * delta, -ai_max_lat, ai_max_lat)

				# Front wheel steer angle from path curvature + lateral correction.
				var curvature_now: float = smp["curvature"]
				var ackermann_steer: float = -atan(curvature_now * cars[i].wheelbase)
				var corr_steer: float = clampf(-lat_vel * 0.045, -0.22, 0.22)
				steer_angle = clampf(ackermann_steer + corr_steer, -deg_to_rad(28.0), deg_to_rad(28.0))
			else:
				speed = 0.0
				lat_vel = 0.0
				steer_angle = 0.0

		var ds: float = speed * delta
		var new_total: float = float(st["distance_total"]) + ds
		st["s"] = fposmod(float(st["s"]) + ds, track_len)
		st["distance_total"] = new_total
		st["lap"] = int(maxf(0.0, floor(new_total / track_len)))
		st["lat"] = lat
		st["lat_vel"] = lat_vel
		st["speed"] = speed
		st["heading_offset"] = clampf(-lat_vel / maxf(absf(speed), 12.0), -0.25, 0.25)
		st["steer_angle"] = steer_angle

		cars[i].update_wheels(speed, steer_angle, delta)
		_apply_car_transform(i)

	var vp := get_viewport()
	var cam: Camera3D = vp.get_camera_3d() if vp != null else null
	var cam_pos: Vector3 = cam.global_position if cam != null else Vector3(2.2, 3.8, 49.0)
	_refresh_closest_lights_and_spray(cam_pos)


func _refresh_closest_lights_and_spray(cam_pos: Vector3) -> void:
	var n: int = cars.size()
	if n == 0:
		return
	if _car_dist_sq.size() != n:
		_car_dist_sq.resize(n)
		_car_rank_buf.resize(n)
		_car_light_allowed.resize(n)
	for i in range(n):
		_car_dist_sq[i] = cars[i].global_position.distance_squared_to(cam_pos)
		_car_rank_buf[i] = i
		_car_light_allowed[i] = 0
	# Tiny insertion sort on 8 cars: zero heap allocations per frame.
	for a in range(1, n):
		var key_idx: int = _car_rank_buf[a]
		var key_d: float = _car_dist_sq[key_idx]
		var b: int = a - 1
		while b >= 0 and _car_dist_sq[_car_rank_buf[b]] > key_d:
			_car_rank_buf[b + 1] = _car_rank_buf[b]
			b -= 1
		_car_rank_buf[b + 1] = key_idx

	var allow_n: int = mini(n, maxi(0, max_active_spray_lights))
	for k in range(allow_n):
		_car_light_allowed[_car_rank_buf[k]] = 1

	var eff_wet: float = _spray_wetness if _particles_enabled else 0.0
	for i in range(n):
		var spd: float = float(car_states[i]["speed"]) if i < car_states.size() else 0.0
		cars[i].update_spray(spd, eff_wet, cam_pos, _car_light_allowed[i] == 1, particle_density_scale)

	if _use_asphalt_fallback and asphalt_fallback_material != null:
		for k in range(4):
			if k < n:
				var ci: int = _car_rank_buf[k]
				var p: Vector3 = cars[ci].rear_wing_mist.global_position if cars[ci].rear_wing_mist != null else cars[ci].global_position
				asphalt_fallback_material.set_shader_parameter(TAIL_GLOW_NAMES[k], Vector4(p.x, p.y, p.z, 1.0))
			else:
				asphalt_fallback_material.set_shader_parameter(TAIL_GLOW_NAMES[k], Vector4.ZERO)


func _apply_car_transform(i: int) -> void:
	var st: Dictionary = car_states[i]
	var abs_lat: float = absf(float(st["lat"]))
	var hw: float = track_builder.road_width * 0.5
	var h_off: float = 0.0
	if abs_lat + 1.05 > hw and abs_lat - 1.05 < hw + track_builder.curb_width:
		h_off = track_builder.curb_height * clampf((abs_lat + 1.05 - hw) / 0.25, 0.0, 1.0)
	var xform: Transform3D = track_builder.get_world_transform_on_track(st["s"], st["lat"], h_off)
	var heading_off: float = st["heading_offset"]
	if absf(heading_off) > 0.0001:
		xform.basis = xform.basis.rotated(xform.basis.y, heading_off)
	cars[i].global_transform = xform


func get_pack_center() -> Vector3:
	if cars.is_empty():
		return Vector3.ZERO
	var sum := Vector3.ZERO
	for car in cars:
		sum += car.global_position
	return sum / float(cars.size())


func get_pack_reference_state() -> Dictionary:
	# Anchor behind the rear-most car among the leading cluster so the camera frames nearby cars and track ahead.
	if car_states.is_empty():
		return {"s": _start_line_s, "lat": 0.0}
	var order: Array[int] = []
	for i in range(car_states.size()):
		order.append(i)
	order.sort_custom(func(a: int, b: int) -> bool:
		return float(car_states[a]["distance_total"]) > float(car_states[b]["distance_total"])
	)
	var focus_idx: int = order[mini(order.size() - 1, 5)] # 6th car keeps cars ahead AND around camera
	return {
		"s": car_states[focus_idx]["s"],
		"lat": float(car_states[focus_idx]["lat"]) * 0.35,
	}


func get_car_summary(idx: int) -> Dictionary:
	if idx < 0 or idx >= car_states.size():
		return {}
	return {
		"index": idx,
		"pos": cars[idx].global_position,
		"s": car_states[idx]["s"],
		"distance_total": car_states[idx]["distance_total"],
		"speed": car_states[idx]["speed"],
		"lat": car_states[idx]["lat"],
		"lap": car_states[idx]["lap"],
		"steer_angle": car_states[idx]["steer_angle"],
		"wheel_spin": cars[idx].get_wheel_spin_angle(),
	}
