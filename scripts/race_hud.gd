extends CanvasLayer
## Minimal corner readout showing simulation state, seed, and hotkeys. Toggle with H.

@export var race_manager_path: NodePath = NodePath("../RaceManager")
@export var camera_rig_path: NodePath = NodePath("../ChaseCameraRig")
@export var env_ctrl_path: NodePath = NodePath("..")

@onready var status_label: Label = $Panel/Margin/StatusLabel

var _race_manager: RaceManager
var _camera_rig: RaceCameraRig
var _env_ctrl: RaceEnvironmentController


func _ready() -> void:
	_race_manager = get_node_or_null(race_manager_path) as RaceManager
	_camera_rig = get_node_or_null(camera_rig_path) as RaceCameraRig
	_env_ctrl = get_node_or_null(env_ctrl_path) as RaceEnvironmentController
	_update_text()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_H:
			visible = not visible


func _process(_delta: float) -> void:
	if visible:
		_update_text()


func _update_text() -> void:
	if status_label == null:
		return
	var t: float = _race_manager.race_time if _race_manager != null else 0.0
	var seed_val: int = _race_manager.race_seed if _race_manager != null else 0
	var mode_str: String = "PLAYER (Car 0)" if (_race_manager != null and _race_manager.player_controls_car_0) else "AI PACK (8 Cars)"
	var cam_str: String = "GRID" if (_camera_rig != null and _camera_rig.is_static_camera_active()) else "CHASE"
	var wx_str: String = "SUNNY GI (23K TREES)"
	if _env_ctrl != null:
		if _env_ctrl.weather_rain:
			if _env_ctrl.layer_bloom:
				wx_str = "RAIN BLOOM (23K TREES)"
			elif _env_ctrl.layer_particles:
				wx_str = "RAIN PARTICLES (23K TREES)"
			elif _env_ctrl.layer_ssr:
				wx_str = "RAIN SSR (23K TREES)"
			else:
				wx_str = "RAIN (23K TREES)"
		else:
			if _env_ctrl.layer_bloom:
				wx_str = "SUNNY BLOOM (23K TREES)"
			else:
				wx_str = "SUNNY GI (23K TREES)"
	var compat_tag: String = " [OpenGL3]" if (_env_ctrl != null and _env_ctrl.has_method("is_compatibility_renderer") and bool(_env_ctrl.call("is_compatibility_renderer"))) else ""
	status_label.text = "t=%.2fs | Seed %d | %s | Cam: %s | %s%s\n[R] Replay  [P] Player/AI  [C] Camera  [V] Sunny/Rain  [H] HUD  [F11] Fullscreen  [Esc] Quit" % [t, seed_val, mode_str, cam_str, wx_str, compat_tag]
