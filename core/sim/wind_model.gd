extends RefCounted

const MODE_CALM: String = "calm"
const MODE_STEADY: String = "steady"
const MODE_LOCALIZED: String = "localized"

const LEVEL2_MIN_WIND_X: float = 450.0
const LEVEL2_MAX_WIND_X: float = 750.0
const LEVEL3_MIN_WIND_X: float = 800.0
const LEVEL3_MAX_WIND_X: float = 1050.0
const LEVEL3_MAX_GUST_X: float = 140.0
const LEVEL3_MAX_WIND_Y: float = 160.0

var _mode: String = MODE_CALM
var _level_id: String = ""
var _seed: int = 0
var _steady_wind_x: float = 0.0

# Level 3 localized wind parameters (aerospace +Y up, forces in Newtons)
var _zone: String = ""
var _zone_center_x: float = 0.0
var _zone_radius: float = 200.0
var _local_base_x: float = 0.0
var _local_gust_amp_x: float = 0.0
var _local_gust_freq_x: float = 0.0
var _local_gust_phase_x: float = 0.0
var _local_base_y: float = 0.0
var _local_gust_amp_y: float = 0.0
var _local_gust_freq_y: float = 0.0
var _local_gust_phase_y: float = 0.0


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
	_zone = str(zone_config.get("wind_zone", ""))
	_zone_center_x = float(zone_config.get("wind_zone_center_x", 0.0))
	_zone_radius = maxf(1.0, float(zone_config.get("wind_zone_radius", 200.0)))
	_local_base_x = 0.0
	_local_gust_amp_x = 0.0
	_local_gust_freq_x = 0.0
	_local_gust_phase_x = 0.0
	_local_base_y = 0.0
	_local_gust_amp_y = 0.0
	_local_gust_freq_y = 0.0
	_local_gust_phase_y = 0.0

	match _mode:
		MODE_CALM:
			pass
		MODE_STEADY:
			var dir_x: float = 1.0 if wind_rng.randi_range(0, 1) == 1 else -1.0
			_steady_wind_x = dir_x * wind_rng.randf_range(LEVEL2_MIN_WIND_X, LEVEL2_MAX_WIND_X)
		MODE_LOCALIZED:
			var dir_l3: float = 1.0 if wind_rng.randi_range(0, 1) == 1 else -1.0
			_local_base_x = dir_l3 * wind_rng.randf_range(LEVEL3_MIN_WIND_X, LEVEL3_MAX_WIND_X)
			_local_gust_amp_x = wind_rng.randf_range(60.0, LEVEL3_MAX_GUST_X)
			_local_gust_freq_x = wind_rng.randf_range(0.45, 0.95)
			_local_gust_phase_x = wind_rng.randf_range(0.0, TAU)
			_local_base_y = wind_rng.randf_range(-80.0, 80.0)
			_local_gust_amp_y = wind_rng.randf_range(30.0, 75.0)
			_local_gust_freq_y = wind_rng.randf_range(0.30, 0.70)
			_local_gust_phase_y = wind_rng.randf_range(0.0, TAU)
		_:
			pass


# Returns wind force vector in aerospace (+Y up) Newtons: Vector2(wind_x, wind_y).
func sample_wind(_altitude: float, time_sec: float, pos_x: float = 0.0) -> Vector2:
	match _mode:
		MODE_CALM:
			return Vector2.ZERO
		MODE_STEADY:
			return Vector2(_steady_wind_x, 0.0)
		MODE_LOCALIZED:
			var factor: float = get_zone_strength_at(pos_x)
			if factor <= 0.0:
				return Vector2.ZERO
			var gust_x: float = _local_gust_amp_x * sin(time_sec * _local_gust_freq_x + _local_gust_phase_x)
			var wx: float = clampf((_local_base_x + gust_x) * factor, -1150.0, 1150.0)
			var gust_y: float = _local_gust_amp_y * sin(time_sec * _local_gust_freq_y + _local_gust_phase_y)
			var wy: float = clampf((_local_base_y + gust_y) * factor, -LEVEL3_MAX_WIND_Y, LEVEL3_MAX_WIND_Y)
			return Vector2(wx, wy)
		_:
			return Vector2.ZERO


func get_zone_strength_at(pos_x: float) -> float:
	if _mode != MODE_LOCALIZED:
		return 1.0 if _mode == MODE_STEADY else 0.0
	var dist: float = absf(pos_x - _zone_center_x)
	if dist >= _zone_radius:
		return 0.0
	var core: float = _zone_radius * 0.6
	if dist <= core:
		return 1.0
	return clampf(1.0 - (dist - core) / (_zone_radius - core), 0.0, 1.0)


func get_profile_summary() -> Dictionary:
	return {
		"mode": _mode,
		"level_id": _level_id,
		"seed": _seed,
		"steady_wind_x": _steady_wind_x,
		"wind_zone": _zone,
		"wind_zone_center_x": _zone_center_x,
		"wind_zone_radius": _zone_radius,
		"local_base_x": _local_base_x,
		"local_gust_amp_x": _local_gust_amp_x,
		"local_base_y": _local_base_y,
		"local_gust_amp_y": _local_gust_amp_y,
	}
