extends RefCounted

const WindModel = preload("res://core/sim/wind_model.gd")

const LEVEL_ORDER: PackedStringArray = [
	"calibration",
	"crosswind",
	"takeoff_obstacle",
	"triple_gate",
]

const LEVEL_ALIASES: Dictionary = {
	"easy": "calibration",
	"medium": "crosswind",
	"hard": "takeoff_obstacle",
	"turbulence": "takeoff_obstacle",
	"level_4": "triple_gate",
	"gauntlet": "triple_gate",
}

const DEFAULT_SEEDS: Dictionary = {
	"calibration": 1001,
	"crosswind": 2025,
	"takeoff_obstacle": 3037,
	"triple_gate": 4049,
}

# Configured 1g reference scaling aligned with the 18,000 N main thruster (mass 1,000 kg).
# Level 1 = 1g (3.72), Level 2 = 3g (11.16), Level 3 & 4 = 1.5g (5.58).
const GRAVITY_1G: float = 3.72
const MAX_TICKS: int = 7200
const LANDER_HALF_WIDTH_REF: float = 16.0
const LANDER_HALF_HEIGHT_REF: float = 18.0
const CORRIDOR_MIN_X: float = -800.0
const CORRIDOR_MAX_X: float = 800.0
const CORRIDOR_MIN_Y: float = -120.0
const CORRIDOR_MAX_Y: float = 700.0
const MIN_INITIAL_FUEL: float = 80.0
const MAX_INITIAL_FUEL: float = 260.0
const REF_MASS: float = 1000.0
const REF_MAX_THRUST_UP: float = 18000.0
const REF_MAX_THRUST_LAT: float = 4500.0
const REF_BURN_UP: float = 2.5
const REF_BURN_LAT: float = 0.6


static func resolve_level_id(level_id: String) -> String:
	if LEVEL_ORDER.has(level_id):
		return level_id
	if LEVEL_ALIASES.has(level_id):
		return str(LEVEL_ALIASES[level_id])
	return ""


static func has_level(level_id: String) -> bool:
	return not resolve_level_id(level_id).is_empty()


static func get_all_level_ids() -> PackedStringArray:
	return LEVEL_ORDER


static func get_default_seed(level_id: String) -> int:
	var canonical: String = resolve_level_id(level_id)
	return int(DEFAULT_SEEDS.get(canonical, 1001))


static func get_level(level_id: String, run_seed: int = -1) -> Dictionary:
	var canonical: String = resolve_level_id(level_id)
	if canonical.is_empty():
		return {}

	var effective_seed: int = get_default_seed(canonical) if run_seed < 0 else run_seed
	var layout_rng := RandomNumberGenerator.new()
	layout_rng.seed = WindModel.derive_stream_seed(canonical, effective_seed, "layout")

	var level: Dictionary = {}
	match canonical:
		"calibration":
			level = _build_level_1(effective_seed, layout_rng)
		"crosswind":
			level = _build_level_2(effective_seed, layout_rng)
		"takeoff_obstacle":
			level = _build_level_3(effective_seed, layout_rng)
		"triple_gate":
			level = _build_level_4(effective_seed, layout_rng)
		_:
			return {}

	level["initial_fuel"] = compute_initial_fuel(level)
	return level


static func compute_initial_fuel(level: Dictionary) -> float:
	var gravity: float = float(level.get("gravity", GRAVITY_1G))
	var spawn_pos: Vector2 = level.get("spawn_pos", Vector2.ZERO)
	var pad_x: float = float(level.get("pad_x", 0.0))
	var pad_y: float = float(level.get("pad_y", 0.0))
	var dx: float = absf(pad_x - spawn_pos.x)
	var dy_down: float = maxf(0.0, spawn_pos.y - pad_y)
	var dy_climb: float = maxf(0.0, pad_y - spawn_pos.y)

	var obstacle_climb: float = 0.0
	var obstacle_descent: float = 0.0
	var gates: Array = level.get("gates", [])
	if not gates.is_empty():
		var cur_y: float = spawn_pos.y
		for g in gates:
			var gy: float = float(g.get("target_y", cur_y))
			if gy > cur_y:
				obstacle_climb += (gy - cur_y)
			else:
				obstacle_descent += (cur_y - gy)
			cur_y = gy
		if cur_y > pad_y:
			obstacle_descent += (cur_y - pad_y)
		else:
			obstacle_climb += (pad_y - cur_y)
	else:
		var obs_meta: Dictionary = level.get("obstacle_meta", {})
		if not obs_meta.is_empty():
			var pass_y: float = float(obs_meta.get("target_pass_y", pad_y + 200.0))
			obstacle_climb = maxf(0.0, pass_y - spawn_pos.y)
			obstacle_descent = maxf(0.0, pass_y - pad_y)
		else:
			obstacle_climb = float(level.get("elevation_span", 0.0)) * 0.25

	var hover_throttle: float = clampf((gravity * REF_MASS) / REF_MAX_THRUST_UP, 0.0, 1.0)
	var hover_burn_per_sec: float = hover_throttle * REF_BURN_UP

	var est_cruise_sec: float = dx / 22.0
	var est_climb_sec: float = (dy_climb + obstacle_climb) / 14.0
	var est_descent_sec: float = (dy_down + obstacle_descent) / 10.0
	var est_flight_sec: float = clampf(est_cruise_sec + est_climb_sec + est_descent_sec, 18.0, 125.0)

	var vertical_fuel: float = est_flight_sec * hover_burn_per_sec + obstacle_climb * 0.045
	var lateral_fuel: float = (dx / 28.0) * REF_BURN_LAT

	# Account deterministically for the level's wind profile using the isolated wind RNG stream.
	var wind_fuel: float = 0.0
	var wind_mode: String = str(level.get("wind_mode", WindModel.MODE_CALM))
	if wind_mode != WindModel.MODE_CALM:
		var wm = WindModel.new()
		wm.configure(wind_mode, int(level.get("seed", 0)), str(level.get("level_id", "")), level)
		var prof: Dictionary = wm.get_profile_summary()
		if wind_mode == WindModel.MODE_STEADY:
			var steady_x: float = absf(float(prof["steady_wind_x"]))
			wind_fuel = est_flight_sec * (steady_x / REF_MAX_THRUST_LAT) * REF_BURN_LAT
		elif wind_mode == WindModel.MODE_LOCALIZED:
			var local_x: float = absf(float(prof["local_base_x"])) + float(prof["local_gust_amp_x"]) * 0.5 + absf(float(prof.get("local_shear_x", 0.0))) * 0.5
			var local_y: float = absf(float(prof["local_base_y"])) + float(prof["local_gust_amp_y"]) * 0.5 + absf(float(prof.get("local_shear_y", 0.0))) * 0.5
			var zone_r: float = float(level.get("wind_zone_radius", 200.0))
			var coverage: float = clampf((zone_r * 2.0) / maxf(200.0, dx), 0.35, 1.0)
			wind_fuel = (
				est_flight_sec * (local_x / REF_MAX_THRUST_LAT) * REF_BURN_LAT * coverage
				+ est_flight_sec * (local_y / REF_MAX_THRUST_UP) * REF_BURN_UP * coverage
			)

	var reserve_factor: float = 1.65
	var difficulty: String = str(level.get("difficulty", "easy"))
	if difficulty == "medium":
		reserve_factor = 1.70
	elif difficulty == "hard":
		reserve_factor = 1.80 if not gates.is_empty() else 1.75

	var raw_fuel: float = (vertical_fuel + lateral_fuel + wind_fuel) * reserve_factor
	return snappedf(clampf(raw_fuel, MIN_INITIAL_FUEL, MAX_INITIAL_FUEL), 0.5)


static func validate_level_invariants(level: Dictionary) -> Dictionary:
	var errors: Array[String] = []
	if level.is_empty():
		return {"ok": false, "errors": ["Level dictionary is empty."]}

	var corridor: Dictionary = level.get("corridor", {})
	var min_x: float = float(corridor.get("min_x", 0.0))
	var max_x: float = float(corridor.get("max_x", 0.0))
	var min_y: float = float(corridor.get("min_y", 0.0))
	var max_y: float = float(corridor.get("max_y", 0.0))
	if max_x <= min_x or max_y <= min_y:
		errors.append("Invalid corridor bounds.")

	var pad_x: float = float(level.get("pad_x", 0.0))
	var pad_y: float = float(level.get("pad_y", 0.0))
	var pad_width: float = float(level.get("pad_width", 0.0))
	var pad_left: float = pad_x - pad_width * 0.5
	var pad_right: float = pad_x + pad_width * 0.5

	if pad_width < (LANDER_HALF_WIDTH_REF * 2.0 + 60.0):
		errors.append("Landing pad width %.1f is below minimum safe margin." % pad_width)
	if pad_left < min_x + 100.0 or pad_right > max_x - 100.0:
		errors.append("Landing pad [%.1f, %.1f] violates corridor horizontal margin." % [pad_left, pad_right])
	if pad_y < min_y + 40.0 or pad_y > max_y - 220.0:
		errors.append("Landing pad elevation %.1f violates vertical margin." % pad_y)

	var spawn: Vector2 = level.get("spawn_pos", Vector2.ZERO)
	if spawn.x <= min_x + 40.0 or spawn.x >= max_x - 40.0 or spawn.y <= min_y + 10.0 or spawn.y >= max_y - 40.0:
		errors.append("Spawn position %s is outside safe corridor bounds." % str(spawn))

	# Verify terrain chains are strictly left-to-right monotonic and flush at pad shoulders.
	var terrain_segments: Array = level.get("terrain_segments", [])
	if terrain_segments.is_empty():
		errors.append("Level must define terrain_segments.")
	for seg_idx in range(terrain_segments.size()):
		var poly: PackedVector2Array = terrain_segments[seg_idx]
		if poly.size() < 2:
			errors.append("Terrain segment %d has fewer than 2 points." % seg_idx)
			continue
		for i in range(poly.size() - 1):
			if poly[i + 1].x <= poly[i].x:
				errors.append("Terrain segment %d is not strictly monotonic in X at index %d." % [seg_idx, i])
				break

	# Verify launch pad invariants when present (Level 3).
	if bool(level.get("starts_on_launch_pad", false)):
		var lp_x: float = float(level.get("launch_pad_x", 0.0))
		var lp_y: float = float(level.get("launch_pad_y", 0.0))
		var lp_w: float = float(level.get("launch_pad_width", 0.0))
		if lp_w < (LANDER_HALF_WIDTH_REF * 2.0 + 60.0):
			errors.append("Launch pad width %.1f is too narrow." % lp_w)
		if absf(spawn.x - lp_x) > 1.0 or absf((spawn.y - LANDER_HALF_HEIGHT_REF) - lp_y) > 1.0:
			errors.append("Launch-pad spawn must place lander feet flush on launch pad.")
		var lp_right: float = lp_x + lp_w * 0.5
		if lp_right >= pad_left - 180.0:
			errors.append("Launch pad and target pad are too close.")

	# Verify obstacles do not intersect pads and preserve a navigable corridor.
	var obstacles: Array = level.get("obstacles", [])
	for obs in obstacles:
		var ox: float = float(obs["center_x"])
		var oy: float = float(obs["center_y"])
		var ow: float = float(obs["width"])
		var oh: float = float(obs["height"])
		var obs_l: float = ox - ow * 0.5
		var obs_r: float = ox + ow * 0.5
		var obs_b: float = oy - oh * 0.5
		var obs_t: float = oy + oh * 0.5
		if obs_r > pad_left - 60.0 and obs_l < pad_right + 60.0:
			errors.append("Obstacle '%s' encroaches on landing pad clearance." % str(obs["id"]))
		if bool(level.get("starts_on_launch_pad", false)):
			var lp_l: float = float(level["launch_pad_x"]) - float(level["launch_pad_width"]) * 0.5
			var lp_r: float = float(level["launch_pad_x"]) + float(level["launch_pad_width"]) * 0.5
			var lp_y_ref: float = float(level["launch_pad_y"])
			var is_overhead_vgate: bool = str(obs.get("gate_kind", "horizontal")) == "vertical" and obs_b >= (lp_y_ref + 100.0)
			if not is_overhead_vgate and obs_r > lp_l - 60.0 and obs_l < lp_r + 60.0:
				errors.append("Obstacle '%s' encroaches on launch pad clearance." % str(obs["id"]))
		if obs_b >= obs_t or obs_l >= obs_r:
			errors.append("Obstacle '%s' has non-positive dimensions." % str(obs["id"]))

	if not obstacles.is_empty():
		var meta: Dictionary = level.get("obstacle_meta", {})
		var c_min_y: float = float(meta.get("corridor_min_y", 0.0))
		var c_max_y: float = float(meta.get("corridor_max_y", 0.0))
		if (c_max_y - c_min_y) < 130.0:
			errors.append("Obstacle navigable vertical corridor %.1f is below 130.0 minimum." % (c_max_y - c_min_y))
		if c_max_y > max_y - 20.0:
			errors.append("Obstacle navigable corridor exceeds corridor ceiling.")

	var gates: Array = level.get("gates", [])
	var v_gate_count: int = 0
	var h_gate_count: int = 0
	for g in gates:
		var g_kind: String = str(g.get("kind", g.get("type", "")))
		if g_kind == "vertical":
			v_gate_count += 1
			var ap_w: float = float(g.get("aperture_width", 0.0))
			var ap_l: float = float(g.get("aperture_left", 0.0))
			var ap_r: float = float(g.get("aperture_right", 0.0))
			var shelf_b: float = float(g.get("shelf_bottom_y", 0.0))
			var shelf_t: float = float(g.get("shelf_top_y", 0.0))
			if ap_w < 100.0 or absf((ap_r - ap_l) - ap_w) > 1e-3:
				errors.append("Vertical gate aperture width %.1f is invalid or below 100.0 minimum." % ap_w)
			if shelf_t <= shelf_b:
				errors.append("Vertical gate shelf vertical bounds are invalid.")
			if not g.has("aperture_x"):
				errors.append("Vertical gate missing aperture_x metadata.")
		elif g_kind == "horizontal":
			h_gate_count += 1
			var gh: float = float(g.get("gap_height", 0.0))
			var gb: float = float(g.get("gap_bottom", 0.0))
			var gt: float = float(g.get("gap_top", 0.0))
			if gh < 130.0 or absf((gt - gb) - gh) > 1e-3:
				errors.append("Horizontal gate '%s' gap height %.1f is invalid or below 130.0 minimum." % [str(g.get("id", "")), gh])
			if gt > max_y - 20.0 or gb < min_y + 20.0:
				errors.append("Horizontal gate '%s' opening violates corridor vertical margins." % str(g.get("id", "")))
		else:
			errors.append("Unknown gate kind '%s'." % g_kind)
	if str(level.get("level_id", "")) == "triple_gate":
		if gates.size() != 3 or v_gate_count != 1 or h_gate_count != 2:
			errors.append("Level 4 must define exactly 1 vertical gate and 2 horizontal gates.")

	var init_fuel: float = float(level.get("initial_fuel", 0.0))
	if init_fuel < MIN_INITIAL_FUEL or init_fuel > MAX_INITIAL_FUEL:
		errors.append("Initial fuel %.1f is outside allowed range [%.1f, %.1f]." % [init_fuel, MIN_INITIAL_FUEL, MAX_INITIAL_FUEL])

	return {
		"ok": errors.is_empty(),
		"errors": errors,
	}


# Level 1 (Easy): 1g gravity, 0 wind, pronounced elevation-change side-scrolling terrain, clear pad.
static func _build_level_1(run_seed: int, rng: RandomNumberGenerator) -> Dictionary:
	var pad_width: float = snappedf(rng.randf_range(150.0, 175.0), 1.0)
	var pad_x: float = snappedf(rng.randf_range(220.0, 420.0), 1.0)
	var pad_y: float = snappedf(rng.randf_range(0.0, 55.0), 1.0)
	var pad_left: float = pad_x - pad_width * 0.5
	var pad_right: float = pad_x + pad_width * 0.5

	var spawn_x: float = snappedf(rng.randf_range(-460.0, -340.0), 1.0)
	var spawn_y: float = snappedf(rng.randf_range(340.0, 400.0), 1.0)

	# Build side-scrolling terrain with pronounced hills, ridge peaks, and valleys between spawn and pad.
	var shoulder_left: float = pad_left - 35.0
	var shoulder_right: float = pad_right + 35.0
	var ridge_1_y: float = snappedf(rng.randf_range(160.0, 225.0), 1.0)
	var valley_y: float = snappedf(rng.randf_range(15.0, 60.0), 1.0)
	var ridge_2_y: float = snappedf(rng.randf_range(145.0, 210.0), 1.0)
	var start_shelf_y: float = snappedf(rng.randf_range(80.0, 145.0), 1.0)
	var right_wall_mid_y: float = snappedf(rng.randf_range(120.0, 200.0), 1.0)

	var span_start: float = spawn_x + 40.0
	var span_end: float = shoulder_left - 30.0
	var x1: float = snappedf(lerpf(span_start, span_end, 0.25), 1.0)
	var x2: float = snappedf(lerpf(span_start, span_end, 0.52), 1.0)
	var x3: float = snappedf(lerpf(span_start, span_end, 0.78), 1.0)

	var terrain_left := PackedVector2Array([
		Vector2(-840.0, 320.0),
		Vector2(-620.0, 210.0),
		Vector2(spawn_x - 30.0, start_shelf_y),
		Vector2(x1, ridge_1_y),
		Vector2(x2, valley_y),
		Vector2(x3, ridge_2_y),
		Vector2(shoulder_left, pad_y),
		Vector2(pad_left, pad_y),
	])
	var terrain_right := PackedVector2Array([
		Vector2(pad_right, pad_y),
		Vector2(shoulder_right, pad_y),
		Vector2(minf(720.0, shoulder_right + 160.0), right_wall_mid_y),
		Vector2(840.0, 310.0),
	])

	var elev_span: float = maxf(ridge_1_y, ridge_2_y) - minf(valley_y, pad_y)
	return {
		"level_id": "calibration",
		"level_number": 1,
		"difficulty": "easy",
		"display_name": "Level 1 — Easy (1g Elevation)",
		"scene_path": "res://scenes/levels/level_1_calibration.tscn",
		"seed": run_seed,
		"gravity_g": 1.0,
		"gravity": GRAVITY_1G,
		"wind_mode": WindModel.MODE_CALM,
		"wind_zone": "none",
		"wind_zone_center_x": 0.0,
		"wind_zone_radius": 0.0,
		"starts_on_launch_pad": false,
		"launch_pad_x": 0.0,
		"launch_pad_y": 0.0,
		"launch_pad_width": 0.0,
		"pad_x": pad_x,
		"pad_y": pad_y,
		"pad_width": pad_width,
		"safe_vx": 3.0,
		"safe_vy": 5.0,
		"safe_angle": 8.0,
		"spawn_pos": Vector2(spawn_x, spawn_y),
		"spawn_vel": Vector2(0.0, 0.0),
		"spawn_angle_deg": 0.0,
		"elevation_span": elev_span,
		"corridor": {
			"min_x": CORRIDOR_MIN_X,
			"max_x": CORRIDOR_MAX_X,
			"min_y": CORRIDOR_MIN_Y,
			"max_y": CORRIDOR_MAX_Y,
		},
		"max_ticks": MAX_TICKS,
		"terrain_left": terrain_left,
		"terrain_right": terrain_right,
		"terrain_segments": [terrain_left, terrain_right],
		"obstacles": [],
		"obstacle_meta": {},
	}


# Level 2 (Medium): 3g gravity, steady crosswind breeze, seed-varied terrain and pad placement.
static func _build_level_2(run_seed: int, rng: RandomNumberGenerator) -> Dictionary:
	var pad_width: float = snappedf(rng.randf_range(120.0, 140.0), 1.0)
	var pad_x: float = snappedf(rng.randf_range(-160.0, 300.0), 1.0)
	var pad_y: float = snappedf(rng.randf_range(0.0, 65.0), 1.0)
	var pad_left: float = pad_x - pad_width * 0.5
	var pad_right: float = pad_x + pad_width * 0.5

	var offset_sign: float = -1.0 if pad_x >= 40.0 else 1.0
	var horiz_offset: float = snappedf(rng.randf_range(150.0, 250.0), 1.0)
	var spawn_x: float = clampf(pad_x + offset_sign * horiz_offset, -480.0, 480.0)
	var spawn_y: float = snappedf(pad_y + rng.randf_range(280.0, 340.0), 1.0)

	var shoulder_left: float = pad_left - 32.0
	var shoulder_right: float = pad_right + 32.0
	var left_hill_y: float = snappedf(pad_y + rng.randf_range(55.0, 130.0), 1.0)
	var left_far_y: float = snappedf(pad_y + rng.randf_range(150.0, 230.0), 1.0)
	var right_hill_y: float = snappedf(pad_y + rng.randf_range(55.0, 130.0), 1.0)
	var right_far_y: float = snappedf(pad_y + rng.randf_range(150.0, 230.0), 1.0)

	var lx1: float = snappedf(lerpf(-840.0, shoulder_left, 0.38), 1.0)
	var lx2: float = snappedf(lerpf(-840.0, shoulder_left, 0.72), 1.0)
	var rx1: float = snappedf(lerpf(shoulder_right, 840.0, 0.28), 1.0)
	var rx2: float = snappedf(lerpf(shoulder_right, 840.0, 0.62), 1.0)

	var terrain_left := PackedVector2Array([
		Vector2(-840.0, 330.0),
		Vector2(lx1, left_far_y),
		Vector2(lx2, left_hill_y),
		Vector2(shoulder_left, pad_y),
		Vector2(pad_left, pad_y),
	])
	var terrain_right := PackedVector2Array([
		Vector2(pad_right, pad_y),
		Vector2(shoulder_right, pad_y),
		Vector2(rx1, right_hill_y),
		Vector2(rx2, right_far_y),
		Vector2(840.0, 330.0),
	])

	return {
		"level_id": "crosswind",
		"level_number": 2,
		"difficulty": "medium",
		"display_name": "Level 2 — Medium (3g Crosswind)",
		"scene_path": "res://scenes/levels/level_2_crosswind.tscn",
		"seed": run_seed,
		"gravity_g": 3.0,
		"gravity": 3.0 * GRAVITY_1G,
		"wind_mode": WindModel.MODE_STEADY,
		"wind_zone": "global",
		"wind_zone_center_x": 0.0,
		"wind_zone_radius": 0.0,
		"starts_on_launch_pad": false,
		"launch_pad_x": 0.0,
		"launch_pad_y": 0.0,
		"launch_pad_width": 0.0,
		"pad_x": pad_x,
		"pad_y": pad_y,
		"pad_width": pad_width,
		"safe_vx": 2.5,
		"safe_vy": 4.5,
		"safe_angle": 10.0,
		"spawn_pos": Vector2(spawn_x, spawn_y),
		"spawn_vel": Vector2(0.0, 0.0),
		"spawn_angle_deg": 0.0,
		"elevation_span": maxf(left_far_y, right_far_y) - pad_y,
		"corridor": {
			"min_x": CORRIDOR_MIN_X,
			"max_x": CORRIDOR_MAX_X,
			"min_y": CORRIDOR_MIN_Y,
			"max_y": CORRIDOR_MAX_Y,
		},
		"max_ticks": MAX_TICKS,
		"terrain_left": terrain_left,
		"terrain_right": terrain_right,
		"terrain_segments": [terrain_left, terrain_right],
		"obstacles": [],
		"obstacle_meta": {},
	}


# Level 3 (Hard): Takeoff from launch pad, climb, maneuver past/through obstacle, land on target pad,
# with strong wind localized near either the takeoff pad or the landing pad (seed-determined).
static func _build_level_3(run_seed: int, rng: RandomNumberGenerator) -> Dictionary:
	var launch_pad_width: float = 120.0
	var launch_pad_x: float = snappedf(rng.randf_range(-500.0, -400.0), 1.0)
	var launch_pad_y: float = snappedf(rng.randf_range(0.0, 45.0), 1.0)
	var lp_left: float = launch_pad_x - launch_pad_width * 0.5
	var lp_right: float = launch_pad_x + launch_pad_width * 0.5

	var pad_width: float = snappedf(rng.randf_range(108.0, 126.0), 1.0)
	var pad_x: float = snappedf(rng.randf_range(380.0, 490.0), 1.0)
	var pad_y: float = snappedf(launch_pad_y + rng.randf_range(40.0, 105.0), 1.0)
	var pad_left: float = pad_x - pad_width * 0.5
	var pad_right: float = pad_x + pad_width * 0.5

	# Localized strong wind near either takeoff pad or landing pad (chosen by layout RNG).
	var wind_zone: String = "takeoff" if rng.randi_range(0, 1) == 0 else "landing"
	var wind_zone_center_x: float = launch_pad_x if wind_zone == "takeoff" else pad_x
	var wind_zone_radius: float = snappedf(rng.randf_range(190.0, 240.0), 1.0)

	# Mid-course obstacle (either gate to fly through or spire to climb over).
	var obs_x: float = snappedf(lerpf(lp_right + 120.0, pad_left - 120.0, rng.randf_range(0.35, 0.65)), 1.0)
	var obs_kind: String = "gate" if rng.randi_range(0, 1) == 0 else "spire"
	var obs_width: float = snappedf(rng.randf_range(48.0, 68.0), 1.0)

	var mid_ground_y: float = snappedf(minf(launch_pad_y, pad_y) + rng.randf_range(15.0, 55.0), 1.0)
	var obstacles: Array[Dictionary] = []
	var corridor_min_y: float = 0.0
	var corridor_max_y: float = 0.0
	var target_pass_y: float = 0.0

	if obs_kind == "gate":
		var gap_bottom_y: float = snappedf(maxf(launch_pad_y, pad_y) + rng.randf_range(105.0, 150.0), 1.0)
		var gap_height: float = snappedf(rng.randf_range(185.0, 215.0), 1.0)
		var gap_top_y: float = gap_bottom_y + gap_height
		var upper_top_y: float = minf(CORRIDOR_MAX_Y - 30.0, gap_top_y + 180.0)

		var lower_h: float = gap_bottom_y - mid_ground_y
		var upper_h: float = upper_top_y - gap_top_y
		obstacles.append({
			"id": "gate_lower",
			"center_x": obs_x,
			"center_y": mid_ground_y + lower_h * 0.5,
			"width": obs_width,
			"height": lower_h,
		})
		obstacles.append({
			"id": "gate_upper",
			"center_x": obs_x,
			"center_y": gap_top_y + upper_h * 0.5,
			"width": obs_width,
			"height": upper_h,
		})
		corridor_min_y = gap_bottom_y
		corridor_max_y = gap_top_y
		target_pass_y = gap_bottom_y + gap_height * 0.5
	else:
		var spire_top_y: float = snappedf(maxf(launch_pad_y, pad_y) + rng.randf_range(165.0, 210.0), 1.0)
		var spire_h: float = spire_top_y - mid_ground_y
		obstacles.append({
			"id": "spire_tower",
			"center_x": obs_x,
			"center_y": mid_ground_y + spire_h * 0.5,
			"width": obs_width,
			"height": spire_h,
		})
		corridor_min_y = spire_top_y
		corridor_max_y = CORRIDOR_MAX_Y - 40.0
		target_pass_y = spire_top_y + 70.0

	var terrain_left := PackedVector2Array([
		Vector2(-840.0, 320.0),
		Vector2(lp_left - 90.0, launch_pad_y + 70.0),
		Vector2(lp_left - 28.0, launch_pad_y),
		Vector2(lp_left, launch_pad_y),
	])
	var terrain_mid := PackedVector2Array([
		Vector2(lp_right, launch_pad_y),
		Vector2(lp_right + 30.0, launch_pad_y),
		Vector2(obs_x - obs_width, mid_ground_y),
		Vector2(obs_x + obs_width, mid_ground_y),
		Vector2(pad_left - 30.0, pad_y),
		Vector2(pad_left, pad_y),
	])
	var terrain_right := PackedVector2Array([
		Vector2(pad_right, pad_y),
		Vector2(pad_right + 32.0, pad_y),
		Vector2(minf(740.0, pad_right + 160.0), pad_y + 135.0),
		Vector2(840.0, 340.0),
	])

	# Lander rests directly on the launch pad at tick 0.
	var spawn_pos := Vector2(launch_pad_x, launch_pad_y + LANDER_HALF_HEIGHT_REF)

	return {
		"level_id": "takeoff_obstacle",
		"level_number": 3,
		"difficulty": "hard",
		"display_name": "Level 3 — Hard (Takeoff & Obstacle)",
		"scene_path": "res://scenes/levels/level_3_takeoff_obstacle.tscn",
		"seed": run_seed,
		"gravity_g": 1.5,
		"gravity": 1.5 * GRAVITY_1G,
		"wind_mode": WindModel.MODE_LOCALIZED,
		"wind_zone": wind_zone,
		"wind_zone_center_x": wind_zone_center_x,
		"wind_zone_radius": wind_zone_radius,
		"starts_on_launch_pad": true,
		"launch_pad_x": launch_pad_x,
		"launch_pad_y": launch_pad_y,
		"launch_pad_width": launch_pad_width,
		"pad_x": pad_x,
		"pad_y": pad_y,
		"pad_width": pad_width,
		"safe_vx": 2.2,
		"safe_vy": 4.0,
		"safe_angle": 10.0,
		"spawn_pos": spawn_pos,
		"spawn_vel": Vector2(0.0, 0.0),
		"spawn_angle_deg": 0.0,
		"elevation_span": (corridor_max_y - launch_pad_y),
		"corridor": {
			"min_x": CORRIDOR_MIN_X,
			"max_x": CORRIDOR_MAX_X,
			"min_y": CORRIDOR_MIN_Y,
			"max_y": CORRIDOR_MAX_Y,
		},
		"max_ticks": MAX_TICKS,
		"terrain_left": terrain_left,
		"terrain_mid": terrain_mid,
		"terrain_right": terrain_right,
		"terrain_segments": [terrain_left, terrain_mid, terrain_right],
		"obstacles": obstacles,
		"obstacle_meta": {
			"kind": obs_kind,
			"x": obs_x,
			"width": obs_width,
			"corridor_min_y": corridor_min_y,
			"corridor_max_y": corridor_max_y,
			"target_pass_y": target_pass_y,
		},
	}


# Level 4 (Hard): 3-gate gauntlet — 1 vertical gate above launch pad + 2 horizontal gates + target pad.
static func _build_level_4(run_seed: int, rng: RandomNumberGenerator) -> Dictionary:
	var min_x: float = -900.0
	var max_x: float = 900.0
	var min_y: float = -120.0
	var max_y: float = 760.0

	var launch_pad_width: float = 120.0
	var launch_pad_x: float = snappedf(rng.randf_range(-670.0, -590.0), 1.0)
	var launch_pad_y: float = snappedf(rng.randf_range(10.0, 45.0), 1.0)
	var lp_left: float = launch_pad_x - launch_pad_width * 0.5
	var lp_right: float = launch_pad_x + launch_pad_width * 0.5

	var pad_width: float = snappedf(rng.randf_range(110.0, 128.0), 1.0)
	var pad_x: float = snappedf(rng.randf_range(540.0, 650.0), 1.0)
	var pad_y: float = snappedf(rng.randf_range(20.0, 75.0), 1.0)
	var pad_left: float = pad_x - pad_width * 0.5
	var pad_right: float = pad_x + pad_width * 0.5

	var mid_ground_y: float = snappedf(minf(launch_pad_y, pad_y) + rng.randf_range(5.0, 30.0), 1.0)

	# Gate 1: Vertical gate (horizontal shelves forming an overhead vertical aperture).
	var vg_y: float = snappedf(launch_pad_y + rng.randf_range(165.0, 210.0), 1.0)
	var vg_thickness: float = 34.0
	var vg_aperture_w: float = snappedf(rng.randf_range(116.0, 144.0), 1.0)
	var vg_center_x: float = snappedf(launch_pad_x + rng.randf_range(-20.0, 35.0), 1.0)
	var vg_ap_left: float = vg_center_x - vg_aperture_w * 0.5
	var vg_ap_right: float = vg_center_x + vg_aperture_w * 0.5

	var vg_left_outer: float = maxf(min_x + 30.0, launch_pad_x - 210.0)
	var vg_left_w: float = maxf(40.0, vg_ap_left - vg_left_outer)
	var vg_right_outer: float = maxf(lp_right + 100.0, vg_ap_right + 95.0)
	var vg_right_w: float = maxf(40.0, vg_right_outer - vg_ap_right)

	# Vertical baffle connecting right shelf down to ground so craft must climb through the vertical gate.
	var baffle_w: float = 32.0
	var baffle_x: float = vg_right_outer - baffle_w * 0.5
	var baffle_top: float = vg_y - vg_thickness * 0.5
	var baffle_h: float = maxf(40.0, baffle_top - mid_ground_y)

	# Gate 2: First horizontal gate (elevated opening after clearing the vertical gate).
	var hg1_x: float = snappedf(lerpf(vg_right_outer + 150.0, pad_left - 340.0, rng.randf_range(0.25, 0.55)), 1.0)
	var hg1_w: float = snappedf(rng.randf_range(44.0, 56.0), 1.0)
	var hg1_gap_h: float = snappedf(rng.randf_range(165.0, 195.0), 1.0)
	var hg1_bot: float = snappedf(vg_y + rng.randf_range(75.0, 130.0), 1.0)
	var hg1_top: float = hg1_bot + hg1_gap_h
	var hg1_ceil_top: float = max_y - 20.0
	var hg1_lower_h: float = maxf(40.0, hg1_bot - mid_ground_y)
	var hg1_upper_h: float = maxf(40.0, hg1_ceil_top - hg1_top)

	# Gate 3: Second horizontal gate (shifted lower toward pad approach for S-curve traversal).
	var hg2_x: float = snappedf(lerpf(hg1_x + 220.0, pad_left - 135.0, rng.randf_range(0.42, 0.68)), 1.0)
	var hg2_w: float = snappedf(rng.randf_range(44.0, 56.0), 1.0)
	var hg2_gap_h: float = snappedf(rng.randf_range(165.0, 195.0), 1.0)
	var hg2_bot: float = snappedf(clampf(hg1_bot - rng.randf_range(75.0, 135.0), pad_y + 90.0, hg1_bot - 50.0), 1.0)
	var hg2_top: float = hg2_bot + hg2_gap_h
	var hg2_lower_h: float = maxf(40.0, hg2_bot - mid_ground_y)
	var hg2_upper_h: float = maxf(40.0, hg1_ceil_top - hg2_top)

	var obstacles: Array[Dictionary] = [
		{
			"id": "vgate_left",
			"gate_kind": "vertical",
			"center_x": vg_left_outer + vg_left_w * 0.5,
			"center_y": vg_y,
			"width": vg_left_w,
			"height": vg_thickness,
		},
		{
			"id": "vgate_right",
			"gate_kind": "vertical",
			"center_x": vg_ap_right + vg_right_w * 0.5,
			"center_y": vg_y,
			"width": vg_right_w,
			"height": vg_thickness,
		},
		{
			"id": "vgate_baffle",
			"gate_kind": "vertical_wall",
			"center_x": baffle_x,
			"center_y": mid_ground_y + baffle_h * 0.5,
			"width": baffle_w,
			"height": baffle_h,
		},
		{
			"id": "hgate1_lower",
			"gate_kind": "horizontal",
			"center_x": hg1_x,
			"center_y": mid_ground_y + hg1_lower_h * 0.5,
			"width": hg1_w,
			"height": hg1_lower_h,
		},
		{
			"id": "hgate1_upper",
			"gate_kind": "horizontal",
			"center_x": hg1_x,
			"center_y": hg1_top + hg1_upper_h * 0.5,
			"width": hg1_w,
			"height": hg1_upper_h,
		},
		{
			"id": "hgate2_lower",
			"gate_kind": "horizontal",
			"center_x": hg2_x,
			"center_y": mid_ground_y + hg2_lower_h * 0.5,
			"width": hg2_w,
			"height": hg2_lower_h,
		},
		{
			"id": "hgate2_upper",
			"gate_kind": "horizontal",
			"center_x": hg2_x,
			"center_y": hg2_top + hg2_upper_h * 0.5,
			"width": hg2_w,
			"height": hg2_upper_h,
		},
	]

	var wind_zone: String = "takeoff" if rng.randi_range(0, 1) == 0 else "landing"
	var wind_zone_center_x: float = launch_pad_x if wind_zone == "takeoff" else pad_x
	var wind_zone_radius: float = snappedf(rng.randf_range(190.0, 240.0), 1.0)

	var terrain_left := PackedVector2Array([
		Vector2(-940.0, 340.0),
		Vector2(lp_left - 80.0, launch_pad_y + 75.0),
		Vector2(lp_left - 26.0, launch_pad_y),
		Vector2(lp_left, launch_pad_y),
	])
	var terrain_mid := PackedVector2Array([
		Vector2(lp_right, launch_pad_y),
		Vector2(lp_right + 28.0, launch_pad_y),
		Vector2(baffle_x - baffle_w, mid_ground_y),
		Vector2(hg1_x, mid_ground_y),
		Vector2(hg2_x, mid_ground_y),
		Vector2(pad_left - 30.0, pad_y),
		Vector2(pad_left, pad_y),
	])
	var terrain_right := PackedVector2Array([
		Vector2(pad_right, pad_y),
		Vector2(pad_right + 30.0, pad_y),
		Vector2(minf(830.0, pad_right + 140.0), pad_y + 135.0),
		Vector2(940.0, 350.0),
	])

	var spawn_pos := Vector2(launch_pad_x, launch_pad_y + LANDER_HALF_HEIGHT_REF)
	var gates: Array[Dictionary] = [
		{
			"id": "vertical_gate",
			"kind": "vertical",
			"type": "vertical",
			"center_x": vg_center_x,
			"aperture_x": vg_center_x,
			"aperture_left": vg_ap_left,
			"aperture_right": vg_ap_right,
			"aperture_width": vg_aperture_w,
			"y": vg_y,
			"shelf_bottom_y": vg_y - vg_thickness * 0.5,
			"shelf_top_y": vg_y + vg_thickness * 0.5,
			"thickness": vg_thickness,
			"target_y": vg_y + vg_thickness * 0.5 + 55.0,
		},
		{
			"id": "horizontal_gate_1",
			"kind": "horizontal",
			"type": "horizontal",
			"x": hg1_x,
			"center_x": hg1_x,
			"width": hg1_w,
			"gap_bottom": hg1_bot,
			"gap_top": hg1_top,
			"gap_height": hg1_gap_h,
			"target_y": (hg1_bot + hg1_top) * 0.5,
		},
		{
			"id": "horizontal_gate_2",
			"kind": "horizontal",
			"type": "horizontal",
			"x": hg2_x,
			"center_x": hg2_x,
			"width": hg2_w,
			"gap_bottom": hg2_bot,
			"gap_top": hg2_top,
			"gap_height": hg2_gap_h,
			"target_y": (hg2_bot + hg2_top) * 0.5,
		},
	]

	return {
		"level_id": "triple_gate",
		"level_number": 4,
		"difficulty": "hard",
		"display_name": "Level 4 — Hard (Triple Gate)",
		"scene_path": "res://scenes/levels/level_4_triple_gate.tscn",
		"seed": run_seed,
		"gravity_g": 1.5,
		"gravity": 1.5 * GRAVITY_1G,
		"wind_mode": WindModel.MODE_LOCALIZED,
		"wind_zone": wind_zone,
		"wind_zone_center_x": wind_zone_center_x,
		"wind_zone_radius": wind_zone_radius,
		"starts_on_launch_pad": true,
		"launch_pad_x": launch_pad_x,
		"launch_pad_y": launch_pad_y,
		"launch_pad_width": launch_pad_width,
		"pad_x": pad_x,
		"pad_y": pad_y,
		"pad_width": pad_width,
		"safe_vx": 2.2,
		"safe_vy": 4.0,
		"safe_angle": 10.0,
		"spawn_pos": spawn_pos,
		"spawn_vel": Vector2(0.0, 0.0),
		"spawn_angle_deg": 0.0,
		"elevation_span": (hg1_top - launch_pad_y),
		"corridor": {
			"min_x": min_x,
			"max_x": max_x,
			"min_y": min_y,
			"max_y": max_y,
		},
		"max_ticks": MAX_TICKS,
		"terrain_left": terrain_left,
		"terrain_mid": terrain_mid,
		"terrain_right": terrain_right,
		"terrain_segments": [terrain_left, terrain_mid, terrain_right],
		"obstacles": obstacles,
		"gates": gates,
		"obstacle_meta": {
			"kind": "triple_gate",
			"x": hg1_x,
			"width": hg1_w,
			"corridor_min_y": minf(hg1_bot, hg2_bot),
			"corridor_max_y": maxf(hg1_top, hg2_top),
			"target_pass_y": (hg1_bot + hg1_top) * 0.5,
		},
	}
