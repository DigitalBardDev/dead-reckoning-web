extends Camera2D

const MIN_ZOOM: float = 0.85
const MAX_ZOOM: float = 1.85
const ZOOM_START_ALTITUDE: float = 200.0
const FOLLOW_LERP: float = 6.0

var _target_pos: Vector2 = Vector2(0.0, -140.0)
var _target_zoom: float = 1.0


func _init() -> void:
	process_callback = Camera2D.CAMERA2D_PROCESS_PHYSICS


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	make_current()


func snap_to_targets(lander_pos_godot: Vector2, pad_pos_godot: Vector2, altitude: float) -> void:
	_update_desired(lander_pos_godot, pad_pos_godot, altitude)
	global_position = _target_pos
	zoom = Vector2(_target_zoom, _target_zoom)


func set_targets(lander_pos_godot: Vector2, pad_pos_godot: Vector2, altitude: float) -> void:
	_update_desired(lander_pos_godot, pad_pos_godot, altitude)


func _physics_process(delta: float) -> void:
	var t: float = clampf(delta * FOLLOW_LERP, 0.0, 1.0)
	global_position = global_position.lerp(_target_pos, t)
	var current_z: float = lerpf(zoom.x, _target_zoom, t)
	zoom = Vector2(current_z, current_z)


func _update_desired(lander_pos_godot: Vector2, pad_pos_godot: Vector2, altitude: float) -> void:
	var closeness: float = clampf(1.0 - (altitude / ZOOM_START_ALTITUDE), 0.0, 1.0)
	var pad_weight: float = lerpf(0.22, 0.45, closeness)
	_target_pos = lander_pos_godot.lerp(pad_pos_godot + Vector2(0.0, -30.0), pad_weight)
	_target_zoom = lerpf(MIN_ZOOM, MAX_ZOOM, closeness)
