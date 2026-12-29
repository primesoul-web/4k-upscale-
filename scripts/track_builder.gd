@tool
class_name TrackBuilder
extends Node3D
## Generates a flat-shaded closed-loop circuit (road, curbs, shoulders, barriers,
## embankment skirts, and collision shapes) along the child Path3D's Curve3D.
## Also caches a uniform-distance spline lookup table for deterministic AI cars.

signal track_built(track_length: float)

@export var path_node: Path3D
@export var road_width: float = 12.0
@export var curb_width: float = 1.2
@export var curb_height: float = 0.05
@export var curb_stripe_length: float = 2.5
@export var shoulder_width: float = 1.9
@export var barrier_thickness: float = 0.6
@export var barrier_height: float = 0.90
@export var sample_step: float = 2.0
@export var embankment_bottom_y: float = -0.35

@export_group("Materials")
@export var asphalt_material: Material
@export var curb_red_material: Material
@export var curb_white_material: Material
@export var shoulder_material: Material
@export var barrier_material: Material

@export_group("Speed Profile")
@export var max_straight_speed: float = 52.0  # m/s (~187 km/h)
@export var min_corner_speed: float = 18.0    # m/s (~65 km/h)
@export var lateral_grip_accel: float = 14.0  # m/s^2
@export var max_braking_decel: float = 18.0   # m/s^2
@export var max_engine_accel: float = 11.0    # m/s^2

var track_length: float = 0.0
var _samples: Array[Dictionary] = []
var _generated_root: Node3D
var _is_built: bool = false


func _ready() -> void:
	build_track()


func is_built() -> bool:
	return _is_built and track_length > 0.0 and not _samples.is_empty()


func build_track() -> void:
	if path_node == null:
		path_node = get_node_or_null("TrackPath") as Path3D
	if path_node == null:
		push_error("TrackBuilder: Missing TrackPath (Path3D).")
		return

	if path_node.curve == null or path_node.curve.point_count < 4:
		path_node.curve = create_default_circuit_curve()

	_load_fallback_materials()

	var curve: Curve3D = path_node.curve
	curve.bake_interval = 0.5
	track_length = curve.get_baked_length()
	if track_length < 10.0:
		push_error("TrackBuilder: Track curve is too short.")
		return

	_build_sample_table(curve)
	_clear_generated_meshes()

	_generated_root = Node3D.new()
	_generated_root.name = "GeneratedTrack"
	add_child(_generated_root)

	_build_road_mesh_and_collision()
	_build_start_finish_strip()
	_build_curb_meshes_and_collision()
	_build_shoulder_and_embankment()
	_build_barrier_meshes_and_collision()

	_is_built = true
	track_built.emit(track_length)


static func create_default_circuit_curve() -> Curve3D:
	# Closed-loop ~2.05 km circuit with a dead-straight main straight along x=0 (-Z),
	# sweeping right Turn 1 climbing gently, ridge S-curves, descent, hairpin, and final sweeper.
	var pts: Array[Vector3] = [
		Vector3(0.0,   0.18,  140.0),
		Vector3(0.0,   0.18,    0.0),
		Vector3(0.0,   0.25, -220.0),
		Vector3(70.0,  2.40, -355.0),
		Vector3(220.0, 5.60, -395.0),
		Vector3(365.0, 8.80, -320.0),
		Vector3(395.0, 9.60, -175.0),
		Vector3(295.0, 8.20,  -70.0),
		Vector3(380.0, 5.40,   75.0),
		Vector3(390.0, 2.80,  245.0),
		Vector3(295.0, 1.10,  355.0),
		Vector3(145.0, 0.35,  335.0),
		Vector3(35.0,  0.20,  265.0),
	]
	var n: int = pts.size()
	var in_hs: Array[Vector3] = []
	var out_hs: Array[Vector3] = []
	in_hs.resize(n)
	out_hs.resize(n)
	for i in range(n):
		var pm: Vector3 = pts[(i - 1 + n) % n]
		var p1: Vector3 = pts[(i + 1) % n]
		out_hs[i] = (p1 - pm) / 6.0
		in_hs[i] = (pm - p1) / 6.0

	# Lock start/finish straight (0 -> 1 -> 2) strictly parallel to -Z at x = 0.
	in_hs[0] = Vector3(0.0, 0.0, 42.0)
	out_hs[0] = Vector3(0.0, 0.0, -45.0)
	in_hs[1] = Vector3(0.0, 0.0, 45.0)
	out_hs[1] = Vector3(0.0, 0.0, -65.0)
	in_hs[2] = Vector3(0.0, 0.0, 65.0)
	out_hs[2] = Vector3(0.0, 0.0, -60.0)

	var curve := Curve3D.new()
	curve.bake_interval = 0.5
	for i in range(n):
		curve.add_point(pts[i], in_hs[i], out_hs[i])
	# Close loop by repeating point 0 with identical tangents.
	curve.add_point(pts[0], in_hs[0], out_hs[0])
	return curve


func _load_fallback_materials() -> void:
	if asphalt_material == null:
		asphalt_material = load("res://materials/asphalt_normal.tres")
	if curb_red_material == null:
		curb_red_material = load("res://materials/curb_red_pbr.tres")
	if curb_white_material == null:
		curb_white_material = load("res://materials/curb_white_pbr.tres")
	if shoulder_material == null:
		shoulder_material = load("res://materials/shoulder_pbr.tres")
	if barrier_material == null:
		barrier_material = load("res://materials/barrier_pbr.tres")


func _clear_generated_meshes() -> void:
	var existing: Node = get_node_or_null("GeneratedTrack")
	if existing != null:
		remove_child(existing)
		existing.queue_free()


func _build_sample_table(curve: Curve3D) -> void:
	_samples.clear()
	var count: int = maxi(64, int(round(track_length / sample_step)))
	var step: float = track_length / float(count)

	# Pass 1: positions and frames.
	for i in range(count):
		var s: float = i * step
		var s_prev: float = fposmod(s - step, track_length)
		var s_next: float = fposmod(s + step, track_length)
		var pos: Vector3 = curve.sample_baked(s, true)
		var p_prev: Vector3 = curve.sample_baked(s_prev, true)
		var p_next: Vector3 = curve.sample_baked(s_next, true)
		var tangent: Vector3 = (p_next - p_prev).normalized()
		var right: Vector3 = tangent.cross(Vector3.UP).normalized()
		if right.length_squared() < 0.001:
			right = Vector3.RIGHT
		var up: Vector3 = right.cross(tangent).normalized()

		_samples.append({
			"s": s,
			"pos": pos,
			"tangent": tangent,
			"right": right,
			"up": up,
			"curvature": 0.0,       # signed (+ right turn, - left turn)
			"target_speed": max_straight_speed,
		})

	# Pass 2: signed horizontal curvature and corner-limited speed.
	for i in range(count):
		var t_prev: Vector3 = _samples[(i - 2 + count) % count]["tangent"]
		var t_next: Vector3 = _samples[(i + 2) % count]["tangent"]
		var tp_xz := Vector2(t_prev.x, t_prev.z).normalized()
		var tn_xz := Vector2(t_next.x, t_next.z).normalized()
		var cross_2d: float = tp_xz.x * tn_xz.y - tp_xz.y * tn_xz.x
		var dot_2d: float = clampf(tp_xz.dot(tn_xz), -1.0, 1.0)
		var angle_signed: float = atan2(cross_2d, dot_2d)
		var kappa: float = angle_signed / (4.0 * step)
		_samples[i]["curvature"] = kappa

		var abs_k: float = absf(kappa)
		var v_lim: float = max_straight_speed
		if abs_k > 0.0005:
			v_lim = sqrt(lateral_grip_accel / abs_k)
		_samples[i]["target_speed"] = clampf(v_lim, min_corner_speed, max_straight_speed)

	# Pass 3: backward braking propagation (run twice for loop wrap-around).
	for _pass in range(2):
		for i in range(count - 1, -1, -1):
			var v_next: float = _samples[(i + 1) % count]["target_speed"]
			var v_allow: float = sqrt(v_next * v_next + 2.0 * max_braking_decel * step)
			_samples[i]["target_speed"] = minf(_samples[i]["target_speed"], v_allow)

	# Pass 4: forward acceleration propagation (run twice for loop wrap-around).
	for _pass in range(2):
		for i in range(count):
			var v_prev: float = _samples[(i - 1 + count) % count]["target_speed"]
			var v_allow: float = sqrt(v_prev * v_prev + 2.0 * max_engine_accel * step)
			_samples[i]["target_speed"] = minf(_samples[i]["target_speed"], v_allow)


func get_track_length() -> float:
	return track_length


func get_sample_count() -> int:
	return _samples.size()


func sample_at_distance(s_raw: float) -> Dictionary:
	if _samples.is_empty():
		return {
			"s": 0.0,
			"pos": Vector3.ZERO,
			"tangent": Vector3.FORWARD,
			"right": Vector3.RIGHT,
			"up": Vector3.UP,
			"curvature": 0.0,
			"target_speed": max_straight_speed,
		}
	var s: float = fposmod(s_raw, track_length)
	var count: int = _samples.size()
	var step: float = track_length / float(count)
	var f_idx: float = s / step
	var i0: int = int(floor(f_idx)) % count
	var i1: int = (i0 + 1) % count
	var t: float = f_idx - floor(f_idx)
	var a: Dictionary = _samples[i0]
	var b: Dictionary = _samples[i1]

	var tangent: Vector3 = (a["tangent"] as Vector3).lerp(b["tangent"] as Vector3, t).normalized()
	var right: Vector3 = tangent.cross(Vector3.UP).normalized()
	var up: Vector3 = right.cross(tangent).normalized()

	return {
		"s": s,
		"pos": (a["pos"] as Vector3).lerp(b["pos"] as Vector3, t),
		"tangent": tangent,
		"right": right,
		"up": up,
		"curvature": lerpf(a["curvature"], b["curvature"], t),
		"target_speed": lerpf(a["target_speed"], b["target_speed"], t),
	}


func get_world_transform_on_track(s: float, lateral_offset: float, height_offset: float = 0.0) -> Transform3D:
	var smp: Dictionary = sample_at_distance(s)
	var pos: Vector3 = (smp["pos"] as Vector3) + (smp["right"] as Vector3) * lateral_offset + (smp["up"] as Vector3) * height_offset
	var tangent: Vector3 = smp["tangent"]
	var up: Vector3 = smp["up"]
	# Car forward is -Z, so basis Z points opposite tangent (-tangent).
	var basis_z: Vector3 = -tangent.normalized()
	var basis_x: Vector3 = up.cross(basis_z).normalized()
	var basis_y: Vector3 = basis_z.cross(basis_x).normalized()
	return Transform3D(Basis(basis_x, basis_y, basis_z), pos)


func get_max_lateral_offset(half_car_width: float = 1.05) -> float:
	return (road_width * 0.5) + curb_width + shoulder_width - half_car_width


func _add_quad(
	st: SurfaceTool,
	a: Vector3,
	b: Vector3,
	c: Vector3,
	d: Vector3,
	uv_a: Vector2,
	uv_b: Vector2,
	uv_c: Vector2,
	uv_d: Vector2,
	normal: Vector3
) -> void:
	# Ensure Godot/Vulkan CW front-face winding matches the requested outward normal.
	var geo_n: Vector3 = (c - a).cross(b - a)
	if geo_n.dot(normal) < 0.0:
		st.set_normal(normal)
		st.set_uv(uv_a)
		st.add_vertex(a)
		st.set_normal(normal)
		st.set_uv(uv_d)
		st.add_vertex(d)
		st.set_normal(normal)
		st.set_uv(uv_c)
		st.add_vertex(c)

		st.set_normal(normal)
		st.set_uv(uv_a)
		st.add_vertex(a)
		st.set_normal(normal)
		st.set_uv(uv_c)
		st.add_vertex(c)
		st.set_normal(normal)
		st.set_uv(uv_b)
		st.add_vertex(b)
	else:
		st.set_normal(normal)
		st.set_uv(uv_a)
		st.add_vertex(a)
		st.set_normal(normal)
		st.set_uv(uv_b)
		st.add_vertex(b)
		st.set_normal(normal)
		st.set_uv(uv_c)
		st.add_vertex(c)

		st.set_normal(normal)
		st.set_uv(uv_a)
		st.add_vertex(a)
		st.set_normal(normal)
		st.set_uv(uv_c)
		st.add_vertex(c)
		st.set_normal(normal)
		st.set_uv(uv_d)
		st.add_vertex(d)


func _create_mesh_instance(mesh_name: String, mesh: Mesh, material: Material = null, add_collision: bool = false, collision_name: String = "") -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = mesh_name
	mi.mesh = mesh
	mi.gi_mode = GeometryInstance3D.GI_MODE_STATIC
	if mesh_name in ["RoadMesh", "StartFinishLine", "CurbsRedMesh", "CurbsWhiteMesh"]:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if material != null:
		mi.material_override = material
	_generated_root.add_child(mi)

	if add_collision:
		var body := StaticBody3D.new()
		body.name = collision_name if not collision_name.is_empty() else (mesh_name + "Body")
		var shape_node := CollisionShape3D.new()
		shape_node.name = "CollisionShape3D"
		shape_node.shape = mesh.create_trimesh_shape()
		body.add_child(shape_node)
		_generated_root.add_child(body)
	return mi


func _build_road_mesh_and_collision() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var hw: float = road_width * 0.5
	var count: int = _samples.size()
	for i in range(count):
		var a_s: Dictionary = _samples[i]
		var b_s: Dictionary = _samples[(i + 1) % count]
		var p0: Vector3 = a_s["pos"]
		var r0: Vector3 = a_s["right"]
		var u0: Vector3 = a_s["up"]
		var s0: float = a_s["s"]

		var p1: Vector3 = b_s["pos"]
		var r1: Vector3 = b_s["right"]
		var u1: Vector3 = b_s["up"]
		var s1: float = s0 + (track_length / float(count))

		var l0: Vector3 = p0 - r0 * hw
		var rr0: Vector3 = p0 + r0 * hw
		var l1: Vector3 = p1 - r1 * hw
		var rr1: Vector3 = p1 + r1 * hw
		var avg_up: Vector3 = (u0 + u1).normalized()

		_add_quad(
			st, l0, l1, rr1, rr0,
			Vector2(0.0, s0 / road_width),
			Vector2(0.0, s1 / road_width),
			Vector2(1.0, s1 / road_width),
			Vector2(1.0, s0 / road_width),
			avg_up
		)

	st.generate_tangents()
	var mesh: ArrayMesh = st.commit()
	_create_mesh_instance("RoadMesh", mesh, asphalt_material, true, "RoadStaticBody")


func _build_start_finish_strip() -> void:
	# Place white start/finish line across world Z = 0 on the main straight.
	# Find the sample distance closest to (0, 0.18, 0).
	var sf_s: float = 0.0
	var best_d: float = INF
	for smp in _samples:
		var d: float = (smp["pos"] as Vector3).distance_squared_to(Vector3(0.0, 0.18, 0.0))
		if d < best_d:
			best_d = d
			sf_s = smp["s"]

	var a_s: Dictionary = sample_at_distance(sf_s - 0.55)
	var b_s: Dictionary = sample_at_distance(sf_s + 0.55)
	var hw: float = road_width * 0.5
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var l0: Vector3 = a_s["pos"] - a_s["right"] * hw + a_s["up"] * 0.015
	var rr0: Vector3 = a_s["pos"] + a_s["right"] * hw + a_s["up"] * 0.015
	var l1: Vector3 = b_s["pos"] - b_s["right"] * hw + b_s["up"] * 0.015
	var rr1: Vector3 = b_s["pos"] + b_s["right"] * hw + b_s["up"] * 0.015
	var avg_up: Vector3 = ((a_s["up"] as Vector3) + (b_s["up"] as Vector3)).normalized()
	_add_quad(
		st, l0, l1, rr1, rr0,
		Vector2(0, 0), Vector2(0, 1), Vector2(1, 1), Vector2(1, 0),
		avg_up
	)
	st.generate_tangents()
	_create_mesh_instance("StartFinishLine", st.commit(), curb_white_material, false)


func _build_curb_meshes_and_collision() -> void:
	var st_red := SurfaceTool.new()
	var st_white := SurfaceTool.new()
	var st_col := SurfaceTool.new()
	st_red.begin(Mesh.PRIMITIVE_TRIANGLES)
	st_white.begin(Mesh.PRIMITIVE_TRIANGLES)
	st_col.begin(Mesh.PRIMITIVE_TRIANGLES)

	var hw: float = road_width * 0.5
	var count: int = _samples.size()
	var seg_len: float = track_length / float(count)

	for i in range(count):
		var a_s: Dictionary = _samples[i]
		var b_s: Dictionary = _samples[(i + 1) % count]
		var s0: float = a_s["s"]
		var s1: float = s0 + seg_len
		var is_red: bool = (int(floor(s0 / curb_stripe_length)) % 2) == 0
		var st_color: SurfaceTool = st_red if is_red else st_white

		for side in [-1.0, 1.0]:
			var inner_off: float = side * hw
			var outer_off: float = side * (hw + curb_width)
			var up_a: Vector3 = a_s["up"]
			var up_b: Vector3 = b_s["up"]
			var r_a: Vector3 = a_s["right"]
			var r_b: Vector3 = b_s["right"]

			var i0: Vector3 = a_s["pos"] + r_a * inner_off + up_a * curb_height
			var o0: Vector3 = a_s["pos"] + r_a * outer_off + up_a * curb_height
			var i1: Vector3 = b_s["pos"] + r_b * inner_off + up_b * curb_height
			var o1: Vector3 = b_s["pos"] + r_b * outer_off + up_b * curb_height

			var i0_b: Vector3 = a_s["pos"] + r_a * inner_off
			var i1_b: Vector3 = b_s["pos"] + r_b * inner_off

			var avg_up: Vector3 = (up_a + up_b).normalized()
			var lip_n: Vector3 = (-side * (r_a + r_b)).normalized()

			# Top face
			for target in [st_color, st_col]:
				if side < 0.0:
					_add_quad(
						target, o0, o1, i1, i0,
						Vector2(0.0, s0 / curb_stripe_length),
						Vector2(0.0, s1 / curb_stripe_length),
						Vector2(1.0, s1 / curb_stripe_length),
						Vector2(1.0, s0 / curb_stripe_length),
						avg_up
					)
					_add_quad(
						target, i0_b, i1_b, i1, i0,
						Vector2(0.0, 0.0), Vector2(1.0, 0.0), Vector2(1.0, 1.0), Vector2(0.0, 1.0),
						lip_n
					)
				else:
					_add_quad(
						target, i0, i1, o1, o0,
						Vector2(0.0, s0 / curb_stripe_length),
						Vector2(0.0, s1 / curb_stripe_length),
						Vector2(1.0, s1 / curb_stripe_length),
						Vector2(1.0, s0 / curb_stripe_length),
						avg_up
					)
					_add_quad(
						target, i0, i1, i1_b, i0_b,
						Vector2(0.0, 0.0), Vector2(1.0, 0.0), Vector2(1.0, 1.0), Vector2(0.0, 1.0),
						lip_n
					)

	st_red.generate_tangents()
	st_white.generate_tangents()
	_create_mesh_instance("CurbsRedMesh", st_red.commit(), curb_red_material, false)
	_create_mesh_instance("CurbsWhiteMesh", st_white.commit(), curb_white_material, false)

	var col_mesh: ArrayMesh = st_col.commit()
	var body := StaticBody3D.new()
	body.name = "CurbsStaticBody"
	var shape_node := CollisionShape3D.new()
	shape_node.shape = col_mesh.create_trimesh_shape()
	body.add_child(shape_node)
	_generated_root.add_child(body)


func _build_shoulder_and_embankment() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var hw: float = road_width * 0.5
	var curb_outer: float = hw + curb_width
	var barrier_outer: float = curb_outer + shoulder_width + barrier_thickness
	var count: int = _samples.size()
	var seg_len: float = track_length / float(count)

	for i in range(count):
		var a_s: Dictionary = _samples[i]
		var b_s: Dictionary = _samples[(i + 1) % count]
		var s0: float = a_s["s"]
		var s1: float = s0 + seg_len
		var r_a: Vector3 = a_s["right"]
		var r_b: Vector3 = b_s["right"]
		var up_a: Vector3 = a_s["up"]
		var up_b: Vector3 = b_s["up"]
		var avg_up: Vector3 = (up_a + up_b).normalized()

		for side in [-1.0, 1.0]:
			var s_in_0: Vector3 = a_s["pos"] + r_a * (side * curb_outer)
			var s_out_0: Vector3 = a_s["pos"] + r_a * (side * barrier_outer)
			var s_in_1: Vector3 = b_s["pos"] + r_b * (side * curb_outer)
			var s_out_1: Vector3 = b_s["pos"] + r_b * (side * barrier_outer)

			_add_quad(
				st, s_in_0, s_in_1, s_out_1, s_out_0,
				Vector2(0.0, s0 * 0.2), Vector2(0.0, s1 * 0.2),
				Vector2(1.0, s1 * 0.2), Vector2(1.0, s0 * 0.2),
				avg_up
			)

			# Outer skirt drops down past ground level to prevent floating gaps on elevated bends.
			var skirt_bot_0 := Vector3(s_out_0.x, embankment_bottom_y, s_out_0.z)
			var skirt_bot_1 := Vector3(s_out_1.x, embankment_bottom_y, s_out_1.z)
			var out_n: Vector3 = (side * (r_a + r_b)).normalized()
			_add_quad(
				st, skirt_bot_0, s_out_0, s_out_1, skirt_bot_1,
				Vector2(s0 * 0.2, 0.0), Vector2(s0 * 0.2, 1.0),
				Vector2(s1 * 0.2, 1.0), Vector2(s1 * 0.2, 0.0),
				out_n
			)

	st.generate_tangents()
	_create_mesh_instance("ShoulderAndEmbankmentMesh", st.commit(), shoulder_material, true, "ShoulderStaticBody")


func _build_barrier_meshes_and_collision() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var inner_dist: float = (road_width * 0.5) + curb_width + shoulder_width
	var outer_dist: float = inner_dist + barrier_thickness
	var count: int = _samples.size()
	var seg_len: float = track_length / float(count)

	for i in range(count):
		var a_s: Dictionary = _samples[i]
		var b_s: Dictionary = _samples[(i + 1) % count]
		var s0: float = a_s["s"]
		var s1: float = s0 + seg_len
		var r_a: Vector3 = a_s["right"]
		var r_b: Vector3 = b_s["right"]
		var up_a: Vector3 = a_s["up"]
		var up_b: Vector3 = b_s["up"]
		var avg_up: Vector3 = (up_a + up_b).normalized()

		for side in [-1.0, 1.0]:
			var ib0: Vector3 = a_s["pos"] + r_a * (side * inner_dist)
			var it0: Vector3 = ib0 + up_a * barrier_height
			var ob0: Vector3 = a_s["pos"] + r_a * (side * outer_dist)
			var ot0: Vector3 = ob0 + up_a * barrier_height

			var ib1: Vector3 = b_s["pos"] + r_b * (side * inner_dist)
			var it1: Vector3 = ib1 + up_b * barrier_height
			var ob1: Vector3 = b_s["pos"] + r_b * (side * outer_dist)
			var ot1: Vector3 = ob1 + up_b * barrier_height

			var in_n: Vector3 = (-side * (r_a + r_b)).normalized()
			var out_n: Vector3 = (side * (r_a + r_b)).normalized()

			# Inner wall
			_add_quad(
				st, ib0, it0, it1, ib1,
				Vector2(s0 * 0.25, 0.0), Vector2(s0 * 0.25, 1.0),
				Vector2(s1 * 0.25, 1.0), Vector2(s1 * 0.25, 0.0),
				in_n
			)
			# Top cap
			_add_quad(
				st, it0, ot0, ot1, it1,
				Vector2(s0 * 0.25, 0.0), Vector2(s0 * 0.25, 0.3),
				Vector2(s1 * 0.25, 0.3), Vector2(s1 * 0.25, 0.0),
				avg_up
			)
			# Outer wall
			_add_quad(
				st, ob0, ot0, ot1, ob1,
				Vector2(s0 * 0.25, 0.0), Vector2(s0 * 0.25, 1.0),
				Vector2(s1 * 0.25, 1.0), Vector2(s1 * 0.25, 0.0),
				out_n
			)

	st.generate_tangents()
	_create_mesh_instance("BarriersMesh", st.commit(), barrier_material, true, "BarriersStaticBody")
