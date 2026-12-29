class_name ForestBuilder
extends Node3D
## Deterministic, spatially chunked MultiMeshInstance3D forest generator.
## Optimized for minimal draw calls, low shadow fill-rate, AND crisp foreground silhouettes:
##   - Trackside Hero band (<= 40 m from centerline): split into 12 compact spline segments
##     with tight AABBs so Godot's chunk-center visibility_range keeps every tree near the
##     camera in full alpha-scissor hero detail (0..135 m) while swapping distant segments
##     to crossed LOD impostors (129..750 m). Only trees <= 38 m cast shadows.
##   - Deep forest (> 40 m from centerline): 4x4 spatial chunks of wind-free, shadowless
##     LOD impostors (0..750 m) — zero wasted hero tris or shadow overdraw behind the treeline.

signal forest_built(total_instances: int, chunk_nodes: int)

@export var track_builder_path: NodePath = NodePath("../TrackSystem")
@export var target_tree_count: int = 23000
@export var forest_seed: int = 23042
@export var chunk_grid_dim: int = 4
@export var trackside_segments: int = 12
@export var min_tall_clearance: float = 18.5       # barrier outer @ 9.7 m + 8.8 m buffer
@export var min_understory_clearance: float = 14.2 # barrier outer @ 9.7 m + 4.5 m buffer
@export var shadow_clearance_radius: float = 38.0  # only trackside treeline casts shadows
@export var hero_band_radius: float = 40.0         # tight hero treeline band around circuit
@export var hero_lod_distance: float = 132.0       # hero 0..135 m, LOD 129..750 m
@export var hero_lod_margin: float = 3.0
@export var impostor_max_distance: float = 750.0
@export var hero_gi_mode: GeometryInstance3D.GIMode = GeometryInstance3D.GI_MODE_DISABLED

@export_group("Materials")
@export var bark_material: Material = preload("res://materials/tree_bark_mat.tres")
@export var foliage_material: Material = preload("res://materials/tree_foliage_mat.tres")
@export var bark_lod_material: Material = preload("res://materials/tree_bark_lod_mat.tres")
@export var foliage_lod_material: Material = preload("res://materials/tree_foliage_lod_mat.tres")

const VARIANT_DEFS: Array[Dictionary] = [
	{
		"name": "pine_tall",
		"hero_path": "res://assets/models/trees/tree_pine_tall.glb",
		"lod_path": "res://assets/models/trees/tree_pine_tall_lod.glb",
		"is_understory": false,
	},
	{
		"name": "spruce_mid",
		"hero_path": "res://assets/models/trees/tree_spruce_mid.glb",
		"lod_path": "res://assets/models/trees/tree_spruce_mid_lod.glb",
		"is_understory": false,
	},
	{
		"name": "broadleaf",
		"hero_path": "res://assets/models/trees/tree_broadleaf.glb",
		"lod_path": "res://assets/models/trees/tree_broadleaf_lod.glb",
		"is_understory": false,
	},
	{
		"name": "understory",
		"hero_path": "res://assets/models/trees/tree_understory.glb",
		"lod_path": "res://assets/models/trees/tree_understory_lod.glb",
		"is_understory": true,
	},
]

const GRID_CELL_SIZE := 20.0
const WORLD_MIN_X := -540.0
const WORLD_MAX_X := 940.0
const WORLD_MIN_Z := -840.0
const WORLD_MAX_Z := 820.0

var total_hero_instances: int = 0
var total_shadow_hero_instances: int = 0
var total_lod_instances: int = 0
var chunk_node_count: int = 0
var min_recorded_clearance: float = INF
var placed_positions_xz: PackedVector2Array = PackedVector2Array()
var _track_hash: Dictionary = {}
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	build_forest()


func build_forest() -> void:
	var t0: int = Time.get_ticks_msec()
	var track: TrackBuilder = get_node_or_null(track_builder_path) as TrackBuilder
	if track == null:
		push_error("ForestBuilder: TrackBuilder node not found.")
		return
	if not track.is_built():
		track.build_track()

	_clear_existing()
	_build_track_spatial_hash(track)

	var hero_meshes: Array[Mesh] = []
	var lod_meshes: Array[Mesh] = []
	for def in VARIANT_DEFS:
		hero_meshes.append(_extract_styled_mesh(def["hero_path"], false))
		lod_meshes.append(_extract_styled_mesh(def["lod_path"], true))

	# Trackside segments: [seg_idx][variant_idx]
	var seg_buckets: Array = []
	seg_buckets.resize(trackside_segments)
	for seg in range(trackside_segments):
		var var_arr: Array = []
		var_arr.resize(VARIANT_DEFS.size())
		for v in range(VARIANT_DEFS.size()):
			var_arr[v] = {
				"shadow_xforms": [] as Array[Transform3D],
				"shadow_colors": [] as Array[Color],
				"noshadow_xforms": [] as Array[Transform3D],
				"noshadow_colors": [] as Array[Color],
			}
		seg_buckets[seg] = var_arr

	# Deep outer/infield chunks (4x4): [chunk_idx][variant_idx]
	var num_chunks: int = chunk_grid_dim * chunk_grid_dim
	var deep_buckets: Array = []
	deep_buckets.resize(num_chunks)
	for c in range(num_chunks):
		var var_arr: Array = []
		var_arr.resize(VARIANT_DEFS.size())
		for v in range(VARIANT_DEFS.size()):
			var_arr[v] = {
				"xforms": [] as Array[Transform3D],
				"colors": [] as Array[Color],
			}
		deep_buckets[c] = var_arr

	_rng.seed = forest_seed
	var track_len: float = track.get_track_length()

	var band_a_quota: int = int(round(target_tree_count * 0.35)) # 8,050
	var band_b_quota: int = int(round(target_tree_count * 0.28)) # 6,440

	var placed: int = 0
	min_recorded_clearance = INF
	placed_positions_xz = PackedVector2Array()

	# Band A: Trackside dense treeline wall
	var attempts := 0
	var a_placed := 0
	while a_placed < band_a_quota and attempts < band_a_quota * 20:
		attempts += 1
		var s: float = _rng.randf_range(0.0, track_len)
		var side: float = -1.0 if _rng.randf() < 0.5 else 1.0
		var is_front_edge: bool = _rng.randf() < 0.38
		var lat_dist: float
		var variant_idx: int
		if is_front_edge:
			lat_dist = _rng.randf_range(min_understory_clearance, 22.0)
			var vr: float = _rng.randf()
			if vr < 0.72:
				variant_idx = 3
			elif vr < 0.90:
				variant_idx = 1
			else:
				variant_idx = 2
		else:
			lat_dist = _rng.randf_range(21.0, 58.0)
			var vr2: float = _rng.randf()
			if vr2 < 0.40:
				variant_idx = 0
			elif vr2 < 0.70:
				variant_idx = 1
			elif vr2 < 0.93:
				variant_idx = 2
			else:
				variant_idx = 3

		var smp: Dictionary = track.sample_at_distance(s)
		var pos: Vector3 = (smp["pos"] as Vector3) + (smp["right"] as Vector3) * (side * lat_dist)
		var min_clr: float = min_understory_clearance if variant_idx == 3 else min_tall_clearance
		var res: Vector2 = _clearance_and_s_xz(pos.x, pos.z)
		if res.x < min_clr:
			continue
		if _try_add_instance(seg_buckets, deep_buckets, track_len, pos.x, pos.z, variant_idx, res.x, res.y):
			a_placed += 1
			placed += 1

	# Band B: Dense infield woodland
	attempts = 0
	var b_placed := 0
	while b_placed < band_b_quota and attempts < band_b_quota * 20:
		attempts += 1
		var x: float = _rng.randf_range(16.0, 376.0)
		var z: float = _rng.randf_range(-375.0, 338.0)
		var variant_idx: int = _pick_forest_variant(true)
		var min_clr: float = min_understory_clearance if variant_idx == 3 else min_tall_clearance
		var res: Vector2 = _clearance_and_s_xz(x, z)
		if res.x < min_clr:
			continue
		if _try_add_instance(seg_buckets, deep_buckets, track_len, x, z, variant_idx, res.x, res.y):
			b_placed += 1
			placed += 1

	# Band C: Outer horizon forest ring (tops up strictly to target_tree_count)
	attempts = 0
	while placed < target_tree_count and attempts < target_tree_count * 25:
		attempts += 1
		var near_ring: bool = _rng.randf() < 0.60
		var x: float = _rng.randf_range(-280.0, 680.0) if near_ring else _rng.randf_range(WORLD_MIN_X, WORLD_MAX_X)
		var z: float = _rng.randf_range(-600.0, 560.0) if near_ring else _rng.randf_range(WORLD_MIN_Z, WORLD_MAX_Z)
		var variant_idx: int = _pick_forest_variant(false)
		var min_clr: float = min_understory_clearance if variant_idx == 3 else min_tall_clearance
		var res: Vector2 = _clearance_and_s_xz(x, z)
		if res.x < min_clr:
			continue
		if _try_add_instance(seg_buckets, deep_buckets, track_len, x, z, variant_idx, res.x, res.y):
			placed += 1

	total_hero_instances = 0
	total_shadow_hero_instances = 0
	total_lod_instances = 0
	chunk_node_count = 0

	var hero_end: float = hero_lod_distance + hero_lod_margin # 135 m
	var lod_begin: float = maxf(0.0, hero_lod_distance - hero_lod_margin) # 129 m

	# 1. Trackside spline segments (tight AABBs -> crisp alpha-scissor heroes near camera!)
	for seg in range(trackside_segments):
		var seg_group: Node3D = null
		for v_idx in range(VARIANT_DEFS.size()):
			var entry: Dictionary = seg_buckets[seg][v_idx]
			var sh_xforms: Array[Transform3D] = entry["shadow_xforms"]
			var sh_colors: Array[Color] = entry["shadow_colors"]
			var ns_xforms: Array[Transform3D] = entry["noshadow_xforms"]
			var ns_colors: Array[Color] = entry["noshadow_colors"]
			var total_v: int = sh_xforms.size() + ns_xforms.size()
			if total_v == 0:
				continue

			if seg_group == null:
				seg_group = Node3D.new()
				seg_group.name = "TrackSeg_%d" % seg
				add_child(seg_group)

			var v_name: String = VARIANT_DEFS[v_idx]["name"]
			if not sh_xforms.is_empty():
				var sh_mmi := _create_multimesh_node(
					"%s_HeroShadow" % v_name,
					hero_meshes[v_idx],
					sh_xforms,
					sh_colors,
					0.0,
					hero_end,
					true,
					hero_gi_mode
				)
				seg_group.add_child(sh_mmi)
				total_hero_instances += sh_xforms.size()
				total_shadow_hero_instances += sh_xforms.size()
				chunk_node_count += 1

			if not ns_xforms.is_empty():
				var ns_mmi := _create_multimesh_node(
					"%s_Hero" % v_name,
					hero_meshes[v_idx],
					ns_xforms,
					ns_colors,
					0.0,
					hero_end,
					false,
					hero_gi_mode
				)
				seg_group.add_child(ns_mmi)
				total_hero_instances += ns_xforms.size()
				chunk_node_count += 1

			var all_xforms: Array[Transform3D] = []
			var all_colors: Array[Color] = []
			all_xforms.append_array(sh_xforms)
			all_xforms.append_array(ns_xforms)
			all_colors.append_array(sh_colors)
			all_colors.append_array(ns_colors)
			var lod_mmi := _create_multimesh_node(
				"%s_LOD" % v_name,
				lod_meshes[v_idx],
				all_xforms,
				all_colors,
				lod_begin,
				impostor_max_distance,
				false,
				GeometryInstance3D.GI_MODE_DISABLED
			)
			seg_group.add_child(lod_mmi)
			total_lod_instances += total_v
			chunk_node_count += 1

	# 2. Deep infield / outer forest (4x4 spatial chunks, wind-free shadowless impostors 0..750 m)
	for cz in range(chunk_grid_dim):
		for cx in range(chunk_grid_dim):
			var c_idx: int = cz * chunk_grid_dim + cx
			var chunk_group: Node3D = null
			for v_idx in range(VARIANT_DEFS.size()):
				var entry: Dictionary = deep_buckets[c_idx][v_idx]
				var xforms: Array[Transform3D] = entry["xforms"]
				var colors: Array[Color] = entry["colors"]
				if xforms.is_empty():
					continue

				if chunk_group == null:
					chunk_group = Node3D.new()
					chunk_group.name = "DeepChunk_%d_%d" % [cx, cz]
					add_child(chunk_group)

				var v_name: String = VARIANT_DEFS[v_idx]["name"]
				var lod_mmi := _create_multimesh_node(
					"%s_DeepLOD" % v_name,
					lod_meshes[v_idx],
					xforms,
					colors,
					0.0,
					impostor_max_distance,
					false,
					GeometryInstance3D.GI_MODE_DISABLED
				)
				chunk_group.add_child(lod_mmi)
				total_lod_instances += xforms.size()
				chunk_node_count += 1

	var elapsed_ms: int = Time.get_ticks_msec() - t0
	print("FOREST_BUILT total=%d hero=%d shadow_hero=%d lod=%d nodes=%d grid=%dx%d segs=%d min_clearance=%.2fm time_ms=%d" % [
		placed, total_hero_instances, total_shadow_hero_instances, total_lod_instances,
		chunk_node_count, chunk_grid_dim, chunk_grid_dim, trackside_segments, min_recorded_clearance, elapsed_ms
	])
	forest_built.emit(placed, chunk_node_count)


func _clear_existing() -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()


func _build_track_spatial_hash(track: TrackBuilder) -> void:
	_track_hash.clear()
	var length: float = track.get_track_length()
	var s: float = 0.0
	while s < length:
		var pos: Vector3 = track.sample_at_distance(s)["pos"]
		var cell := Vector2i(int(floor(pos.x / GRID_CELL_SIZE)), int(floor(pos.z / GRID_CELL_SIZE)))
		if not _track_hash.has(cell):
			_track_hash[cell] = [] as Array[Vector3]
		(_track_hash[cell] as Array[Vector3]).append(Vector3(pos.x, pos.z, s))
		s += 1.0


func _clearance_and_s_xz(x: float, z: float) -> Vector2:
	var cx: int = int(floor(x / GRID_CELL_SIZE))
	var cz: int = int(floor(z / GRID_CELL_SIZE))
	var p := Vector2(x, z)
	var min_d2: float = 1e12
	var best_s: float = 0.0
	for dz in range(-2, 3):
		for dx in range(-2, 3):
			var key := Vector2i(cx + dx, cz + dz)
			if not _track_hash.has(key):
				continue
			var pts: Array[Vector3] = _track_hash[key]
			for tp in pts:
				var d2: float = p.distance_squared_to(Vector2(tp.x, tp.y))
				if d2 < min_d2:
					min_d2 = d2
					best_s = tp.z
	return Vector2(sqrt(min_d2) if min_d2 < 1e11 else 999.0, best_s)


func _pick_forest_variant(is_infield: bool) -> int:
	var r: float = _rng.randf()
	if is_infield:
		if r < 0.34:
			return 0
		elif r < 0.64:
			return 1
		elif r < 0.86:
			return 2
		return 3
	else:
		if r < 0.36:
			return 0
		elif r < 0.68:
			return 1
		elif r < 0.88:
			return 2
		return 3


func _try_add_instance(
	seg_buckets: Array,
	deep_buckets: Array,
	track_len: float,
	x: float,
	z: float,
	variant_idx: int,
	d_clr: float,
	nearest_s: float
) -> bool:
	var pos := Vector3(x, -0.06, z)
	var yaw: float = _rng.randf_range(0.0, TAU)
	var tilt_x: float = deg_to_rad(_rng.randf_range(-3.0, 3.0))
	var tilt_z: float = deg_to_rad(_rng.randf_range(-3.0, 3.0))
	var h_scale: float = _rng.randf_range(0.75, 1.40)
	var w_scale: float = h_scale * _rng.randf_range(0.86, 1.14)

	var basis := Basis.from_euler(Vector3(tilt_x, yaw, tilt_z)).scaled(Vector3(w_scale, h_scale, w_scale))
	var tint: Color = _pick_botanical_tint(variant_idx)

	if d_clr <= hero_band_radius:
		var seg_idx: int = clampi(int(floor((nearest_s / maxf(track_len, 1.0)) * float(trackside_segments))), 0, trackside_segments - 1)
		var sentry: Dictionary = seg_buckets[seg_idx][variant_idx]
		if d_clr <= shadow_clearance_radius:
			(sentry["shadow_xforms"] as Array[Transform3D]).append(Transform3D(basis, pos))
			(sentry["shadow_colors"] as Array[Color]).append(tint)
		else:
			(sentry["noshadow_xforms"] as Array[Transform3D]).append(Transform3D(basis, pos))
			(sentry["noshadow_colors"] as Array[Color]).append(tint)
	else:
		var nx: float = clampf((x - WORLD_MIN_X) / (WORLD_MAX_X - WORLD_MIN_X), 0.0, 0.9999)
		var nz: float = clampf((z - WORLD_MIN_Z) / (WORLD_MAX_Z - WORLD_MIN_Z), 0.0, 0.9999)
		var cx: int = int(floor(nx * float(chunk_grid_dim)))
		var cz: int = int(floor(nz * float(chunk_grid_dim)))
		var c_idx: int = cz * chunk_grid_dim + cx
		var dentry: Dictionary = deep_buckets[c_idx][variant_idx]
		(dentry["xforms"] as Array[Transform3D]).append(Transform3D(basis, pos))
		(dentry["colors"] as Array[Color]).append(tint)

	placed_positions_xz.append(Vector2(x, z))
	if d_clr < min_recorded_clearance:
		min_recorded_clearance = d_clr
	return true


func _pick_botanical_tint(variant_idx: int) -> Color:
	var r: float = _rng.randf()
	var br: float = _rng.randf_range(0.84, 1.12)
	if variant_idx == 0 or variant_idx == 1:
		if r < 0.55:
			return Color(0.68 * br, 0.86 * br, 0.72 * br, 1.0)
		elif r < 0.88:
			return Color(0.82 * br, 0.94 * br, 0.76 * br, 1.0)
		return Color(0.95 * br, 0.92 * br, 0.72 * br, 1.0)
	else:
		if r < 0.45:
			return Color(0.86 * br, 1.00 * br, 0.78 * br, 1.0)
		elif r < 0.82:
			return Color(1.04 * br, 1.02 * br, 0.74 * br, 1.0)
		return Color(1.18 * br, 0.92 * br, 0.64 * br, 1.0)


func _extract_styled_mesh(glb_path: String, is_lod: bool) -> Mesh:
	var ps: PackedScene = load(glb_path)
	if ps == null:
		push_error("ForestBuilder: Failed to load %s" % glb_path)
		return null
	var root: Node = ps.instantiate()
	var found: MeshInstance3D = _find_first_mesh(root)
	var mesh_copy: Mesh = null
	var use_bark: Material = bark_lod_material if is_lod else bark_material
	var use_foliage: Material = foliage_lod_material if is_lod else foliage_material
	if found != null and found.mesh != null:
		mesh_copy = found.mesh.duplicate() as Mesh
		for s in range(mesh_copy.get_surface_count()):
			var src_mat: Material = mesh_copy.surface_get_material(s)
			if src_mat != null and src_mat.resource_name == "TreeBark":
				mesh_copy.surface_set_material(s, use_bark)
			elif src_mat != null and src_mat.resource_name == "TreeFoliage":
				mesh_copy.surface_set_material(s, use_foliage)
			elif s == 0:
				mesh_copy.surface_set_material(s, use_bark)
			else:
				mesh_copy.surface_set_material(s, use_foliage)
	root.queue_free()
	return mesh_copy


func _find_first_mesh(node: Node) -> MeshInstance3D:
	if node is MeshInstance3D:
		return node as MeshInstance3D
	for c in node.get_children():
		var m: MeshInstance3D = _find_first_mesh(c)
		if m != null:
			return m
	return null


func set_hero_gi_mode(mode: GeometryInstance3D.GIMode) -> void:
	hero_gi_mode = mode
	for chunk in get_children():
		for child in chunk.get_children():
			if child is MultiMeshInstance3D and (child.name.ends_with("_Hero") or child.name.ends_with("_HeroShadow")):
				(child as MultiMeshInstance3D).gi_mode = mode


func _create_multimesh_node(
	node_name: String,
	mesh: Mesh,
	xforms: Array[Transform3D],
	colors: Array[Color],
	range_begin: float,
	range_end: float,
	cast_shadows: bool,
	gi_mode_val: GeometryInstance3D.GIMode
) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = xforms.size()

	var min_b := Vector3(INF, INF, INF)
	var max_b := Vector3(-INF, -INF, -INF)
	for i in range(xforms.size()):
		mm.set_instance_transform(i, xforms[i])
		mm.set_instance_color(i, colors[i])
		var p: Vector3 = xforms[i].origin
		min_b.x = minf(min_b.x, p.x - 6.0)
		min_b.y = minf(min_b.y, p.y - 1.0)
		min_b.z = minf(min_b.z, p.z - 6.0)
		max_b.x = maxf(max_b.x, p.x + 6.0)
		max_b.y = maxf(max_b.y, p.y + 24.0)
		max_b.z = maxf(max_b.z, p.z + 6.0)

	mm.custom_aabb = AABB(min_b, max_b - min_b)

	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	mmi.visibility_range_begin = range_begin
	mmi.visibility_range_end = range_end
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
	mmi.cast_shadow = (
		GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		if cast_shadows
		else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	)
	mmi.gi_mode = gi_mode_val
	return mmi
