extends RefCounted

const MODE_CALM: String = "calm"
const MODE_STEADY: String = "steady"
const MODE_TURBULENCE: String = "turbulence"

const LEVEL2_MIN_WIND_X: float = 450.0
const LEVEL2_MAX_WIND_X: float = 750.0
const LEVEL3_MAX_WIND_X: float = 950.0
const LEVEL3_MAX_WIND_Y: float = 220.0

var _mode: String = MODE_CALM
var _seed: int = 0
var _steady_wind_x: float = 0.0

# Turbulence profile parameters (aerospace +Y up, forces in Newtons)
var _band_low_x: float = 0.0
var _band_mid_x: float = 0.0
var _band_high_x: float = 0.0
var _gust_amp_x: float = 0.0
var _gust_freq_x: float = 0.0
var _gust_phase_x: float = 0.0
var _base_wind_y: float = 0.0
var _gust_amp_y: float = 0.0
var _gust_freq_y: float = 0.0
var _gust_phase_y: float = 0.0


func configure(wind_mode: String, run_seed: int) -> void:
	_mode = wind_mode
	_seed = run_seed

	# Isolated per-run RNG: never uses global randf()/randi().
	var rng := RandomNumberGenerator.new()
	rng.seed = _seed

	_steady_wind_x = 0.0
	_band_low_x = 0.0
	_band_mid_x = 0.0
	_band_high_x = 0.0
	_gust_amp_x = 0.0
	_gust_freq_x = 0.0
	_gust_phase_x = 0.0
	_base_wind_y = 0.0
	_gust_amp_y = 0.0
	_gust_freq_y = 0.0
	_gust_phase_y = 0.0

	match _mode:
		MODE_CALM:
			pass
		MODE_STEADY:
			var dir_x: float = 1.0 if rng.randi_range(0, 1) == 1 else -1.0
			_steady_wind_x = dir_x * rng.randf_range(LEVEL2_MIN_WIND_X, LEVEL2_MAX_WIND_X)
		MODE_TURBULENCE:
			var sign_low: float = 1.0 if rng.randi_range(0, 1) == 1 else -1.0
			var sign_mid: float = -sign_low if rng.randi_range(0, 2) > 0 else sign_low
			var sign_high: float = 1.0 if rng.randi_range(0, 1) == 1 else -1.0

			_band_low_x = sign_low * rng.randf_range(200.0, 550.0)
			_band_mid_x = sign_mid * rng.randf_range(350.0, 650.0)
			_band_high_x = sign_high * rng.randf_range(250.0, 600.0)

			_gust_amp_x = rng.randf_range(150.0, 300.0)
			_gust_freq_x = rng.randf_range(0.35, 0.85)
			_gust_phase_x = rng.randf_range(0.0, TAU)

			_base_wind_y = rng.randf_range(-120.0, 120.0)
			_gust_amp_y = rng.randf_range(40.0, 100.0)
			_gust_freq_y = rng.randf_range(0.25, 0.65)
			_gust_phase_y = rng.randf_range(0.0, TAU)
		_:
			pass


# Returns wind force vector in aerospace (+Y up) Newtons: Vector2(wind_x, wind_y).
func sample_wind(altitude: float, time_sec: float) -> Vector2:
	match _mode:
		MODE_CALM:
			return Vector2.ZERO
		MODE_STEADY:
			return Vector2(_steady_wind_x, 0.0)
		MODE_TURBULENCE:
			var alt: float = maxf(0.0, altitude)
			var base_x: float = _sample_shear_band(alt)
			var gust_x: float = _gust_amp_x * sin(time_sec * _gust_freq_x + _gust_phase_x)
			var wx: float = clampf(base_x + gust_x, -LEVEL3_MAX_WIND_X, LEVEL3_MAX_WIND_X)
			var wy: float = clampf(
				_base_wind_y + _gust_amp_y * sin(time_sec * _gust_freq_y + _gust_phase_y),
				-LEVEL3_MAX_WIND_Y,
				LEVEL3_MAX_WIND_Y
			)
			return Vector2(wx, wy)
		_:
			return Vector2.ZERO


func get_profile_summary() -> Dictionary:
	return {
		"mode": _mode,
		"seed": _seed,
		"steady_wind_x": _steady_wind_x,
		"band_low_x": _band_low_x,
		"band_mid_x": _band_mid_x,
		"band_high_x": _band_high_x,
		"gust_amp_x": _gust_amp_x,
		"base_wind_y": _base_wind_y,
		"gust_amp_y": _gust_amp_y,
	}


func _sample_shear_band(alt: float) -> float:
	if alt <= 120.0:
		return _band_low_x
	if alt < 200.0:
		var t_low: float = (alt - 120.0) / 80.0
		return lerpf(_band_low_x, _band_mid_x, t_low)
	if alt <= 320.0:
		return _band_mid_x
	if alt < 400.0:
		var t_high: float = (alt - 320.0) / 80.0
		return lerpf(_band_mid_x, _band_high_x, t_high)
	return _band_high_x
