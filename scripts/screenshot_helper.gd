class_name ScreenshotHelper
extends Node
## Optional CLI screenshot hook for reproducible fixed-position progress captures.
## Locks the reference camera transform and deterministic race timestamp when active.
## Usage:
##   godot4 --path . -- --screenshot=/abs/path.png --frames=4 --race-time=0.0 --use-ref-cam=1

const REF_CAM_POS := Vector3(2.2, 3.8, 49.0)
const REF_CAM_TARGET := Vector3(0.5, 0.9, 6.0)
const REF_CAM_FOV := 58.0

var _screenshot_path: String = ""
var _frames_to_wait: int = 4
var _elapsed_frames: int = 0
var _race_time: float = 0.0
var _use_ref_cam: bool = true
var _active: bool = false


func _ready() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	for arg in args:
		if arg.begins_with("--screenshot="):
			_screenshot_path = arg.substr("--screenshot=".length())
			_active = true
		elif arg.begins_with("--frames="):
			_frames_to_wait = maxi(2, int(arg.substr("--frames=".length())))
		elif arg.begins_with("--race-time="):
			_race_time = maxf(0.0, float(arg.substr("--race-time=".length())))
		elif arg.begins_with("--use-ref-cam="):
			_use_ref_cam = arg.substr("--use-ref-cam=".length()) != "0"

	if _active:
		call_deferred("_prepare_deterministic_frame")


func _prepare_deterministic_frame() -> void:
	var race_mgr: Node = get_parent().get_node_or_null("RaceManager")
	if race_mgr != null and race_mgr.has_method("reset_race"):
		race_mgr.set("is_running", false)
		race_mgr.call("reset_race")
		if _race_time > 0.0:
			race_mgr.call("advance_deterministic", _race_time)

	var hud: CanvasLayer = get_parent().get_node_or_null("HUD") as CanvasLayer
	if hud != null and _race_time <= 0.0 and OS.get_cmdline_user_args().has("--hide-hud"):
		hud.visible = false

	if _use_ref_cam:
		var cam_rig: Node = get_parent().get_node_or_null("ChaseCameraRig")
		var ref_cam := get_parent().get_node_or_null("ReferenceCamera") as Camera3D
		if ref_cam != null:
			ref_cam.fov = REF_CAM_FOV
			ref_cam.look_at_from_position(REF_CAM_POS, REF_CAM_TARGET, Vector3.UP)
			ref_cam.make_current()
			if cam_rig != null:
				cam_rig.set("_use_static_cam", true)


func _process(_delta: float) -> void:
	if not _active:
		return
	_elapsed_frames += 1
	if _elapsed_frames == _frames_to_wait:
		await RenderingServer.frame_post_draw
		var img: Image = get_viewport().get_texture().get_image()
		if img != null and not _screenshot_path.is_empty():
			var dir_path: String = _screenshot_path.get_base_dir()
			if not dir_path.is_empty():
				DirAccess.make_dir_recursive_absolute(dir_path)
			var err: int = img.save_png(_screenshot_path)
			print("SCREENSHOT_SAVED path=%s size=%dx%d race_time=%.2f err=%d" % [_screenshot_path, img.get_width(), img.get_height(), _race_time, err])
		else:
			push_error("ScreenshotHelper: Failed to capture viewport image.")
		_active = false
		get_tree().quit(0)
