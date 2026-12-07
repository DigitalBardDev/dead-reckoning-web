extends RefCounted

const MODE_CALM: String = "calm"
const MODE_STEADY: String = "steady"
const MODE_LOCALIZED: String = "localized"

const DIR_CALM: String = "calm"
const DIR_LEFT: String = "left"
const DIR_RIGHT: String = "right"
const DIR_UP: String = "up"
const DIR_DOWN: String = "down"
const DIR_UP_LEFT: String = "up_left"
const DIR_UP_RIGHT: String = "up_right"
const DIR_DOWN_LEFT: String = "down_left"
const DIR_DOWN_RIGHT: String = "down_right"

const DIRECTION_STATES: Array[String] = [
	DIR_LEFT,
	DIR_RIGHT,
	DIR_UP,
	DIR_DOWN,
	DIR_UP_LEFT,
	DIR_UP_RIGHT,
	DIR_DOWN_LEFT,
	DIR_DOWN_RIGHT,
	DIR_CALM,
]

const LEVEL2_MIN_WIND_X: float = 450.0
const LEVEL2_MAX_WIND_X: float = 750.0
const LOCAL_MIN_HORIZ_N: float = 780.0
const LOCAL_MAX_HORIZ_N: float = 1040.0
const LOCAL_MIN_VERT_N: float = 720.0
const LOCAL_MAX_VERT_N: float = 1120.0
const LOCAL_DIAG_MIN_HORIZ_N: float = 620.0
const LOCAL_DIAG_MAX_HORIZ_N: float = 880.0
const LOCAL_DIAG_MIN_VERT_N: float = 620.0
const LOCAL_DIAG_MAX_VERT_N: float = 960.0
const LOCAL_MAX_GUST_X: float = 140.0
const LOCAL_MAX_GUST_Y: float = 140.0
const LOCAL_CLAMP_X: float = 1150.0
const LOCAL_CLAMP_Y: float = 1450.0
const SHEAR_REF_ALT: float = 160.0
const SHEAR_HALF_SPAN: float = 200.0

var _mode: String = MODE_CALM
var _level_id: String = ""
var _seed: int = 0
var _steady_wind_x: float = 0.0

# Localized directional & shear wind parameters (aerospace +Y up, forces in Newtons)
var _direction_state: String = DIR_CALM
var _zone: String = ""
var _zone_center_x: float = 0.0
var _zone_radius: float = 200.0
var _local_base_x: float = 0.0
var _local_gust_amp_x: float = 0.0
var _local_gust_freq_x: float = 0.0
var _local_gust_phase_x: float = 0.0
var _local_shear_x: float = 0.0
var _local_base_y: float = 0.0
var _local_gust_amp_y: float = 0.0
var _local_gust_freq_y: float = 0.0
var _local_gust_phase_y: float = 0.0
var _local_shear_y: float = 0.0


static func derive_stream_seed(level_id: String, run_seed: int, stream_tag: String) -> int:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(("%s|%s|%d" % [stream_tag, level_id, run_seed]).to_utf8_buffer())
	var digest: PackedByteArray = ctx.finish()
	var acc: int = 0
	for i in range(7):
		acc = (acc << 8) | int(digest[i])
	return acc


func configure(
	wind_mode: String,
	run_seed: int,
	level_id: String = "",
	zone_config: Dictionary = {}
) -> void:
	_mode = wind_mode
	_level_id = level_id
	_seed = run_seed

	# Isolated per-run wind RNG derived from (level_id, seed), separate from layout RNG.
	var wind_rng := RandomNumberGenerator.new()
	wind_rng.seed = derive_stream_seed(_level_id, _seed, "wind")

	_steady_wind_x = 0.0
	_direction_state = DIR_CALM
	_zone = str(zone_config.get("wind_zone", ""))
	_zone_center_x = float(zone_config.get("wind_zone_center_x", 0.0))
	_zone_radius = maxf(1.0, float(zone_config.get("wind_zone_radius", 200.0)))
	_local_base_x = 0.0
	_local_gust_amp_x = 0.0
	_local_gust_freq_x = 0.0
	_local_gust_phase_x = 0.0
	_local_shear_x = 0.0
	_local_base_y = 0.0
	_local_gust_amp_y = 0.0
	_local_gust_freq_y = 0.0
	_local_gust_phase_y = 0.0
	_local_shear_y = 0.0

	match _mode:
		MODE_CALM:
			_direction_state = DIR_CALM
		MODE_STEADY:
			var dir_x: float = 1.0 if wind_rng.randi_range(0, 1) == 1 else -1.0
			_steady_wind_x = dir_x * wind_rng.randf_range(LEVEL2_MIN_WIND_X, LEVEL2_MAX_WIND_X)
			_direction_state = DIR_RIGHT if dir_x > 0.0 else DIR_LEFT
		MODE_LOCALIZED:
			var state_idx: int = wind_rng.randi_range(0, DIRECTION_STATES.size() - 1)
			_direction_state = DIRECTION_STATES[state_idx]
			if _direction_state == DIR_CALM:
				return

			var signs: Vector2i = _direction_signs(_direction_state)
			var is_diag: bool = signs.x != 0 and signs.y != 0

			if signs.x != 0:
				var min_hx: float = LOCAL_DIAG_MIN_HORIZ_N if is_diag else LOCAL_MIN_HORIZ_N
				var max_hx: float = LOCAL_DIAG_MAX_HORIZ_N if is_diag else LOCAL_MAX_HORIZ_N
				_local_base_x = float(signs.x) * wind_rng.randf_range(min_hx, max_hx)
				_local_gust_amp_x = wind_rng.randf_range(55.0, LOCAL_MAX_GUST_X)
				_local_gust_freq_x = wind_rng.randf_range(0.45, 0.95)
				_local_gust_phase_x = wind_rng.randf_range(0.0, TAU)
				_local_shear_x = float(signs.x) * wind_rng.randf_range(80.0, 160.0)
			else:
				_local_shear_x = wind_rng.randf_range(-130.0, 130.0)

			if signs.y != 0:
				var min_vy: float = LOCAL_DIAG_MIN_VERT_N if is_diag else LOCAL_MIN_VERT_N
				var max_vy: float = LOCAL_DIAG_MAX_VERT_N if is_diag else LOCAL_MAX_VERT_N
				_local_base_y = float(signs.y) * wind_rng.randf_range(min_vy, max_vy)
				_local_gust_amp_y = wind_rng.randf_range(50.0, LOCAL_MAX_GUST_Y)
				_local_gust_freq_y = wind_rng.randf_range(0.35, 0.80)
				_local_gust_phase_y = wind_rng.randf_range(0.0, TAU)
				_local_shear_y = float(signs.y) * wind_rng.randf_range(70.0, 150.0)
			else:
				_local_shear_y = wind_rng.randf_range(-120.0, 120.0)
		_:
			pass


static func _direction_signs(state_name: String) -> Vector2i:
	match state_name:
		DIR_LEFT:
			return Vector2i(-1, 0)
		DIR_RIGHT:
			return Vector2i(1, 0)
		DIR_UP:
			return Vector2i(0, 1)
		DIR_DOWN:
			return Vector2i(0, -1)
		DIR_UP_LEFT:
			return Vector2i(-1, 1)
		DIR_UP_RIGHT:
			return Vector2i(1, 1)
		DIR_DOWN_LEFT:
			return Vector2i(-1, -1)
		DIR_DOWN_RIGHT:
			return Vector2i(1, -1)
		_:
			return Vector2i(0, 0)


# Returns wind force vector in aerospace (+Y up) Newtons: Vector2(wind_x, wind_y).
func sample_wind(altitude: float, time_sec: float, pos_x: float = 0.0) -> Vector2:
	match _mode:
		MODE_CALM:
			return Vector2.ZERO
		MODE_STEADY:
			return Vector2(_steady_wind_x, 0.0)
		MODE_LOCALIZED:
			if _direction_state == DIR_CALM:
				return Vector2.ZERO
			var factor: float = get_zone_strength_at(pos_x)
			if factor <= 0.0:
				return Vector2.ZERO
			var alt_norm: float = clampf((altitude - SHEAR_REF_ALT) / SHEAR_HALF_SPAN, -1.0, 1.0)
			var gust_x: float = _local_gust_amp_x * sin(time_sec * _local_gust_freq_x + _local_gust_phase_x)
			var wx: float = clampf((_local_base_x + gust_x + _local_shear_x * alt_norm) * factor, -LOCAL_CLAMP_X, LOCAL_CLAMP_X)
			var gust_y: float = _local_gust_amp_y * sin(time_sec * _local_gust_freq_y + _local_gust_phase_y)
			var wy: float = clampf((_local_base_y + gust_y + _local_shear_y * alt_norm) * factor, -LOCAL_CLAMP_Y, LOCAL_CLAMP_Y)
			return Vector2(wx, wy)
		_:
			return Vector2.ZERO


func get_zone_strength_at(pos_x: float) -> float:
	if _mode != MODE_LOCALIZED:
		return 1.0 if _mode == MODE_STEADY else 0.0
	if _direction_state == DIR_CALM:
		return 0.0
	var dist: float = absf(pos_x - _zone_center_x)
	if dist >= _zone_radius:
		return 0.0
	var core: float = _zone_radius * 0.6
	if dist <= core:
		return 1.0
	return clampf(1.0 - (dist - core) / (_zone_radius - core), 0.0, 1.0)


func get_direction_state() -> String:
	return _direction_state


func get_profile_summary() -> Dictionary:
	return {
		"mode": _mode,
		"direction_state": _direction_state,
		"level_id": _level_id,
		"seed": _seed,
		"steady_wind_x": _steady_wind_x,
		"wind_zone": _zone,
		"wind_zone_center_x": _zone_center_x,
		"wind_zone_radius": _zone_radius,
		"local_base_x": _local_base_x,
		"local_gust_amp_x": _local_gust_amp_x,
		"local_shear_x": _local_shear_x,
		"local_base_y": _local_base_y,
		"local_gust_amp_y": _local_gust_amp_y,
		"local_shear_y": _local_shear_y,
	}
