class_name ScreenshotHelper
extends Node
## Optional CLI screenshot hook for reproducible fixed-position progress captures.
## Usage:
##   godot4 --path . -- --screenshot=/abs/path.png --frames=20 --race-time=0.0 --use-ref-cam=1
##   godot4 --path . -- --screenshot=/abs/path.png --frames=20 --race-time=2.0 --use-ref-cam=0 --chase-close=1
##   Optional custom camera override: --cam-pos=x,y,z --cam-target=x,y,z --cam-fov=50
## During t>0 captures, steps simulation live with speed_scale matched to dt so GPUParticles3D
## rooster-tail plumes trail behind moving cars, then freezes speed_scale=0.0 for GI/SSR warm-up.

const REF_CAM_POS := Vector3(2.2, 3.8, 49.0)
const REF_CAM_TARGET := Vector3(0.5, 0.9, 6.0)
const REF_CAM_FOV := 58.0
const LIVE_ROLL_DURATION := 1.50 # seconds simulated live via rendered frames prior to _race_time
const LIVE_ROLL_DT := 0.05       # 3 deterministic 1/60s ticks per rendered frame

var _screenshot_path: String = ""
var _frames_to_wait: int = 20
var _warmup_elapsed: int = 0
var _race_time: float = 0.0
var _use_ref_cam: bool = true
var _chase_close: bool = false
var _custom_pos: Vector3 = Vector3.ZERO
var _custom_target: Vector3 = Vector3.ZERO
var _custom_fov: float = 58.0
var _has_custom_cam: bool = false
var _hero_gi_override: String = ""
var _active: bool = false
var _rolling_live: bool = false
var _particles_frozen: bool = false
var _saved_speed_scales: Dictionary = {}
var _pre_freeze_frames: int = 0
var _last_delta: float = 0.0


func _ready() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	for arg in args:
		if arg.begins_with("--screenshot="):
			_screenshot_path = arg.substr("--screenshot=".length())
			_active = true
		elif arg.begins_with("--frames=") or arg.begins_with("--warmup-frames="):
			var eq: int = arg.find("=")
			_frames_to_wait = maxi(2, int(arg.substr(eq + 1)))
		elif arg.begins_with("--race-time="):
			_race_time = maxf(0.0, float(arg.substr("--race-time=".length())))
		elif arg.begins_with("--use-ref-cam="):
			_use_ref_cam = arg.substr("--use-ref-cam=".length()) != "0"
		elif arg.begins_with("--chase-close="):
			_chase_close = arg.substr("--chase-close=".length()) == "1"
		elif arg.begins_with("--cam-pos="):
			_custom_pos = _parse_vec3(arg.substr("--cam-pos=".length()))
			_has_custom_cam = true
		elif arg.begins_with("--cam-target="):
			_custom_target = _parse_vec3(arg.substr("--cam-target=".length()))
		elif arg.begins_with("--cam-fov="):
			_custom_fov = float(arg.substr("--cam-fov=".length()))
		elif arg.begins_with("--hero-gi-mode="):
			_hero_gi_override = arg.substr("--hero-gi-mode=".length()).to_lower()

	if _active:
		call_deferred("_prepare_deterministic_frame")


func _parse_vec3(csv: String) -> Vector3:
	var parts: PackedStringArray = csv.split(",")
	if parts.size() != 3:
		return Vector3.ZERO
	return Vector3(float(parts[0]), float(parts[1]), float(parts[2]))


func _apply_camera_pose() -> void:
	var cam_rig: Node = get_parent().get_node_or_null("ChaseCameraRig")
	var ref_cam := get_parent().get_node_or_null("ReferenceCamera") as Camera3D
	if _has_custom_cam and ref_cam != null:
		ref_cam.fov = _custom_fov
		ref_cam.look_at_from_position(_custom_pos, _custom_target, Vector3.UP)
		ref_cam.make_current()
		if cam_rig != null:
			cam_rig.set("_use_static_cam", true)
	elif _use_ref_cam and ref_cam != null:
		ref_cam.fov = REF_CAM_FOV
		ref_cam.look_at_from_position(REF_CAM_POS, REF_CAM_TARGET, Vector3.UP)
		ref_cam.make_current()
		if cam_rig != null:
			cam_rig.set("_use_static_cam", true)
	elif _chase_close and cam_rig != null:
		cam_rig.set("chase_distance", 7.8)
		cam_rig.set("chase_height", 2.05)
		cam_rig.set("lateral_bias", 2.2)
		cam_rig.set("look_ahead_distance", 16.0)
		cam_rig.set("look_height", 0.58)
		var chase_cam := cam_rig.get_node_or_null("ChaseCamera") as Camera3D
		if chase_cam != null:
			chase_cam.fov = 52.0
			chase_cam.make_current()
		cam_rig.set("_use_static_cam", false)
		cam_rig.call("snap_to_target")
	elif cam_rig != null:
		cam_rig.set("_use_static_cam", false)
		cam_rig.call("snap_to_target")

	var rain_sys: Node = get_parent().get_node_or_null("RainSystem")
	if rain_sys != null and rain_sys.has_method("snap_to_camera"):
		rain_sys.call("snap_to_camera")


func _get_all_gpu_particles() -> Array[GPUParticles3D]:
	var out: Array[GPUParticles3D] = []
	for n in get_parent().find_children("*", "GPUParticles3D", true, false):
		out.append(n as GPUParticles3D)
	return out


func _set_particles_speed_scale(val: float) -> void:
	for p in _get_all_gpu_particles():
		p.speed_scale = val


func _freeze_particles() -> void:
	if _particles_frozen:
		return
	_saved_speed_scales.clear()
	for p in _get_all_gpu_particles():
		_saved_speed_scales[p] = p.speed_scale
		p.speed_scale = 0.0
	_particles_frozen = true


func _restore_particles() -> void:
	if not _particles_frozen:
		return
	for p in _get_all_gpu_particles():
		if _saved_speed_scales.has(p):
			p.speed_scale = float(_saved_speed_scales[p])
		else:
			p.speed_scale = 1.0
	_particles_frozen = false


func _prepare_deterministic_frame() -> void:
	var forest: Node = get_parent().get_node_or_null("ForestSystem")
	if forest != null and not _hero_gi_override.is_empty():
		var target_mode: int = GeometryInstance3D.GI_MODE_STATIC if _hero_gi_override == "static" else GeometryInstance3D.GI_MODE_DYNAMIC
		forest.call("set_hero_gi_mode", target_mode)

	var race_mgr: Node = get_parent().get_node_or_null("RaceManager")
	if race_mgr != null and race_mgr.has_method("reset_race"):
		race_mgr.set("is_running", false)
		race_mgr.call("reset_race")
		if _race_time > 0.0:
			var pre_roll: float = maxf(0.0, _race_time - LIVE_ROLL_DURATION)
			if pre_roll > 0.0:
				race_mgr.call("advance_deterministic", pre_roll)
			_rolling_live = true
			_set_particles_speed_scale(1.0)
		else:
			_rolling_live = false
			_pre_freeze_frames = 2 # Allow preprocess to materialize rain/splashes before freezing.

	var hud: CanvasLayer = get_parent().get_node_or_null("HUD") as CanvasLayer
	if hud != null and OS.get_cmdline_user_args().has("--hide-hud"):
		hud.visible = false

	_apply_camera_pose()


func _process(delta: float) -> void:
	_last_delta = delta
	if not _active:
		return

	var race_mgr: Node = get_parent().get_node_or_null("RaceManager")
	if _rolling_live and race_mgr != null:
		var t_now: float = float(race_mgr.get("race_time"))
		var rem: float = _race_time - t_now
		if rem > 0.0005:
			var step_t: float = minf(rem, LIVE_ROLL_DT)
			# Lock GPU particle simulation speed strictly to simulated race step dt regardless of llvmpipe FPS.
			_set_particles_speed_scale(clampf(step_t / maxf(delta, 0.001), 0.05, 4.0))
			race_mgr.call("advance_deterministic", step_t)
			_apply_camera_pose()
			return
		else:
			_rolling_live = false
			_freeze_particles()
			_apply_camera_pose()
			_warmup_elapsed = 0
			return

	if _pre_freeze_frames > 0:
		_pre_freeze_frames -= 1
		if _pre_freeze_frames == 0:
			_freeze_particles()
		return

	_warmup_elapsed += 1
	if _warmup_elapsed == _frames_to_wait:
		await RenderingServer.frame_post_draw
		var img: Image = get_viewport().get_texture().get_image()
		if img != null and not _screenshot_path.is_empty():
			var dir_path: String = _screenshot_path.get_base_dir()
			if not dir_path.is_empty():
				DirAccess.make_dir_recursive_absolute(dir_path)
			var err: int = img.save_png(_screenshot_path)
			var draw_calls: int = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
			var primitives: int = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)
			var objects: int = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME)
			var frame_ms: float = _last_delta * 1000.0
			print("SCREENSHOT_SAVED path=%s size=%dx%d race_time=%.2f draw_calls=%d prims=%d objs=%d frame_ms=%.1f err=%d" % [
				_screenshot_path, img.get_width(), img.get_height(), _race_time, draw_calls, primitives, objects, frame_ms, err
			])
		else:
			push_error("ScreenshotHelper: Failed to capture viewport image.")
		_restore_particles()
		_active = false
		get_tree().quit(0)
