extends CanvasLayer
## Minimal corner readout showing live FPS, frame time, renderer, quality preset,
## simulation state, seed, and hotkeys. Toggle with [H].

@export var race_manager_path: NodePath = NodePath("../RaceManager")
@export var camera_rig_path: NodePath = NodePath("../ChaseCameraRig")
@export var env_ctrl_path: NodePath = NodePath("..")

@onready var status_label: Label = $Panel/Margin/StatusLabel

var _race_manager: RaceManager
var _camera_rig: RaceCameraRig
var _env_ctrl: RaceEnvironmentController
var _smoothed_ms: float = 16.6


func _ready() -> void:
	_race_manager = get_node_or_null(race_manager_path) as RaceManager
	_camera_rig = get_node_or_null(camera_rig_path) as RaceCameraRig
	_env_ctrl = get_node_or_null(env_ctrl_path) as RaceEnvironmentController
	_update_text()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_H:
			visible = not visible


func _process(delta: float) -> void:
	_smoothed_ms = lerpf(_smoothed_ms, maxf(0.1, delta * 1000.0), 0.12)
	if visible:
		_update_text()


func _update_text() -> void:
	if status_label == null:
		return
	var fps: int = Engine.get_frames_per_second()
	var rend_str: String = "Vulkan"
	var qual_str: String = "HIGH"
	var wx_str: String = "SUNNY GI (23K)"
	if _env_ctrl != null:
		rend_str = _env_ctrl.get_renderer_label()
		qual_str = _env_ctrl.get_quality_label()
		if _env_ctrl.weather_rain:
			if _env_ctrl.layer_bloom:
				wx_str = "RAIN BLOOM"
			elif _env_ctrl.layer_particles:
				wx_str = "RAIN PARTICLES"
			elif _env_ctrl.layer_ssr:
				wx_str = "RAIN SSR"
			else:
				wx_str = "RAIN"
		else:
			wx_str = "SUNNY BLOOM" if _env_ctrl.layer_bloom else "SUNNY GI"
	var t: float = _race_manager.race_time if _race_manager != null else 0.0
	var seed_val: int = _race_manager.race_seed if _race_manager != null else 0
	var mode_str: String = "PLAYER" if (_race_manager != null and _race_manager.player_controls_car_0) else "AI PACK"
	var cam_str: String = "GRID" if (_camera_rig != null and _camera_rig.is_static_camera_active()) else "CHASE"
	status_label.text = "%d FPS (%.1f ms) | %s | %s | t=%.2fs | %s | %s | %s (Seed %d)\n[R] Replay  [P] Player/AI  [C] Camera  [V] Sunny/Rain  [Q] Quality  [H] HUD  [F11] Full  [Esc] Quit" % [
		fps, _smoothed_ms, rend_str, qual_str, t, mode_str, cam_str, wx_str, seed_val
	]
