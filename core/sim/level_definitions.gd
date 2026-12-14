extends RefCounted

const WindModel = preload("res://core/sim/wind_model.gd")
const HazardSim = preload("res://core/sim/hazard_simulation.gd")
const CampaignLevelsV2 = preload("res://core/sim/campaign_levels_v2.gd")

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
const MAX_INITIAL_FUEL: float = 320.0
const MAX_INITIAL_FUEL_V2: float = 700.0
const CAVE_MIN_CLEARANCE: float = 150.0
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
	return CampaignLevelsV2.resolve_v2_level_id(level_id)


static func has_level(level_id: String) -> bool:
	return not resolve_level_id(level_id).is_empty()


static func is_v2_level(level_id: String) -> bool:
	return CampaignLevelsV2.is_v2_level_id(level_id)


static func get_all_level_ids() -> PackedStringArray:
	return LEVEL_ORDER


static func get_v2_level_ids() -> PackedStringArray:
	return CampaignLevelsV2.get_all_v2_level_ids()


static func get_default_seed(level_id: String) -> int:
	var canonical: String = resolve_level_id(level_id)
	if CampaignLevelsV2.is_v2_level_id(canonical):
		return CampaignLevelsV2.get_default_seed(canonical)
	return int(DEFAULT_SEEDS.get(canonical, 1001))


static func get_level(level_id: String, run_seed: int = -1) -> Dictionary:
	var canonical: String = resolve_level_id(level_id)
	if canonical.is_empty():
		return {}

	var effective_seed: int = get_default_seed(canonical) if run_seed < 0 else run_seed
	var layout_rng := RandomNumberGenerator.new()
	layout_rng.seed = WindModel.derive_stream_seed(canonical, effective_seed, "layout")

	var level: Dictionary = {}
	if CampaignLevelsV2.is_v2_level_id(canonical):
		level = CampaignLevelsV2.build_level(canonical, effective_seed, layout_rng)
	else:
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
			if bool(level.get("is_v2_campaign", false)):
				var max_cave_wall_top: float = -99999.0
				for obs in level.get("obstacles", []):
					if str(obs.get("gate_kind", "")) == "cave_wall":
						var wall_top: float = float(obs["center_y"]) + float(obs["height"]) * 0.5 + 36.0
						max_cave_wall_top = maxf(max_cave_wall_top, wall_top)
				if max_cave_wall_top > -90000.0:
					obstacle_climb = maxf(obstacle_climb, maxf(0.0, max_cave_wall_top - spawn_pos.y))
					obstacle_descent = maxf(obstacle_descent, maxf(0.0, max_cave_wall_top - pad_y))

	var hover_throttle: float = clampf((gravity * REF_MASS) / REF_MAX_THRUST_UP, 0.0, 1.0)
	var hover_burn_per_sec: float = hover_throttle * REF_BURN_UP

	var is_v2: bool = bool(level.get("is_v2_campaign", false))
	var max_flight_sec: float = 220.0 if is_v2 else 125.0
	var est_cruise_sec: float = dx / 22.0
	var est_climb_sec: float = (dy_climb + obstacle_climb) / 14.0
	var est_descent_sec: float = (dy_down + obstacle_descent) / 10.0
	var est_flight_sec: float = clampf(est_cruise_sec + est_climb_sec + est_descent_sec, 18.0, max_flight_sec)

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
	elif difficulty == "extra_hard":
		reserve_factor = 1.75
	elif difficulty == "extreme":
		reserve_factor = 1.75

	var hazard_fuel: float = 0.0
	if is_v2:
		var pad_angle: float = float(level.get("pad_angle_deg", 0.0))
		if not is_equal_approx(pad_angle, 0.0):
			hazard_fuel += 18.0
		hazard_fuel += float(level.get("timed_doors", []).size()) * 6.0
		hazard_fuel += float(level.get("gravity_zones", []).size()) * 10.0
		hazard_fuel += float(level.get("turrets", []).size()) * 5.0
		var cave_obs_count: int = 0
		for obs in level.get("obstacles", []):
			var okind: String = str(obs.get("gate_kind", "horizontal"))
			if okind == "cave_roof" or okind == "cave_wall":
				cave_obs_count += 1
		hazard_fuel += float(cave_obs_count) * 7.5

	var max_fuel_cap: float = MAX_INITIAL_FUEL_V2 if is_v2 else MAX_INITIAL_FUEL
	var raw_fuel: float = (vertical_fuel + lateral_fuel + wind_fuel + hazard_fuel) * reserve_factor
	return snappedf(clampf(raw_fuel, MIN_INITIAL_FUEL, max_fuel_cap), 0.5)


static func _sample_terrain_y(x: float, level: Dictionary) -> float:
	var pad_x: float = float(level.get("pad_x", 0.0))
	var pad_y: float = float(level.get("pad_y", 0.0))
	var pad_w: float = float(level.get("pad_width", 120.0))
	if is_equal_approx(float(level.get("pad_angle_deg", 0.0)), 0.0):
		if x >= pad_x - pad_w * 0.5 and x <= pad_x + pad_w * 0.5:
			return pad_y
	if bool(level.get("starts_on_launch_pad", false)):
		var lp_x: float = float(level.get("launch_pad_x", 0.0))
		var lp_y: float = float(level.get("launch_pad_y", 0.0))
		var lp_w: float = float(level.get("launch_pad_width", 0.0))
		if x >= lp_x - lp_w * 0.5 and x <= lp_x + lp_w * 0.5:
			return lp_y
	var segments: Array = level.get("terrain_segments", [])
	for seg in segments:
		var poly: PackedVector2Array = seg
		if poly.size() < 2:
			continue
		if x < poly[0].x or x > poly[poly.size() - 1].x:
			continue
		for i in range(poly.size() - 1):
			var a: Vector2 = poly[i]
			var b: Vector2 = poly[i + 1]
			if x >= a.x and x <= b.x:
				var span: float = b.x - a.x
				if absf(span) < 1e-6:
					return a.y
				return lerpf(a.y, b.y, (x - a.x) / span)
	var corridor: Dictionary = level.get("corridor", {})
	return float(corridor.get("min_y", CORRIDOR_MIN_Y))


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
	var pad_angle: float = float(level.get("pad_angle_deg", 0.0))
	var is_wall_pad: bool = is_equal_approx(pad_angle, 90.0) or is_equal_approx(pad_angle, 270.0)
	var is_ceiling_pad: bool = is_equal_approx(pad_angle, 180.0)
	var pad_left: float = (pad_x - 24.0) if is_wall_pad else (pad_x - pad_width * 0.5)
	var pad_right: float = (pad_x + 24.0) if is_wall_pad else (pad_x + pad_width * 0.5)

	if not (is_equal_approx(pad_angle, 0.0) or is_equal_approx(pad_angle, 90.0) or is_equal_approx(pad_angle, 180.0) or is_equal_approx(pad_angle, 270.0)):
		errors.append("Unsupported pad_angle_deg %.1f (expected 0, 90, 180, or 270)." % pad_angle)
	if pad_width < (LANDER_HALF_WIDTH_REF * 2.0 + 60.0):
		errors.append("Landing pad width %.1f is below minimum safe margin." % pad_width)
	if pad_left < min_x + 100.0 or pad_right > max_x - 100.0:
		errors.append("Landing pad [%.1f, %.1f] violates corridor horizontal margin." % [pad_left, pad_right])
	if is_ceiling_pad:
		if pad_y < min_y + 120.0 or pad_y > max_y - 80.0:
			errors.append("Ceiling pad elevation %.1f violates vertical margin." % pad_y)
	elif is_wall_pad:
		if (pad_y - pad_width * 0.5) < min_y + 80.0 or (pad_y + pad_width * 0.5) > max_y - 80.0:
			errors.append("Wall pad vertical span around %.1f violates corridor margin." % pad_y)
	else:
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
		if is_wall_pad or is_ceiling_pad:
			if absf(pad_x - lp_x) < (lp_w * 0.5 + 180.0):
				errors.append("Launch pad and directional target pad are too close.")
		elif lp_right >= pad_left - 180.0:
			errors.append("Launch pad and target pad are too close.")

	# Verify obstacles do not intersect pads and preserve a navigable corridor.
	var obstacles: Array = level.get("obstacles", [])
	var has_gate_or_spire_obs: bool = false
	for obs in obstacles:
		var ox: float = float(obs["center_x"])
		var oy: float = float(obs["center_y"])
		var ow: float = float(obs["width"])
		var oh: float = float(obs["height"])
		var obs_l: float = ox - ow * 0.5
		var obs_r: float = ox + ow * 0.5
		var obs_b: float = oy - oh * 0.5
		var obs_t: float = oy + oh * 0.5
		var obs_kind: String = str(obs.get("gate_kind", "horizontal"))

		if obs_b >= obs_t or obs_l >= obs_r:
			errors.append("Obstacle '%s' has non-positive dimensions." % str(obs["id"]))

		if obs_kind == "pad_structure":
			# Structural backing block behind directional wall/ceiling pads:
			# must sit strictly behind the pad face (never protruding onto +pad_normal).
			if is_equal_approx(pad_angle, 90.0):
				if obs_r > pad_x - 2.0:
					errors.append("Pad structure '%s' protrudes into 90 deg left-wall pad docking lane." % str(obs["id"]))
			elif is_equal_approx(pad_angle, 270.0):
				if obs_l < pad_x + 2.0:
					errors.append("Pad structure '%s' protrudes into 270 deg right-wall pad docking lane." % str(obs["id"]))
			elif is_equal_approx(pad_angle, 180.0):
				if obs_b < pad_y + 2.0:
					errors.append("Pad structure '%s' protrudes into 180 deg ceiling pad docking lane." % str(obs["id"]))
			else:
				errors.append("Pad structure '%s' is only allowed behind directional (90/180/270 deg) pads." % str(obs["id"]))
		elif obs_kind == "cave_roof":
			# Overhead cave ceiling slab: allowed to span horizontally when preserving vertical pad/launch clearance.
			if obs_r > pad_left - 60.0 and obs_l < pad_right + 60.0:
				var pad_top_ref: float = (pad_y + pad_width * 0.5) if is_wall_pad else pad_y
				if is_ceiling_pad:
					if obs_b < pad_y - 2.0:
						errors.append("Cave roof '%s' blocks ceiling pad approach." % str(obs["id"]))
				elif obs_b < pad_top_ref + CAVE_MIN_CLEARANCE:
					errors.append("Cave roof '%s' encroaches vertically on landing pad clearance." % str(obs["id"]))
			if bool(level.get("starts_on_launch_pad", false)):
				var lp_l_cr: float = float(level["launch_pad_x"]) - float(level["launch_pad_width"]) * 0.5
				var lp_r_cr: float = float(level["launch_pad_x"]) + float(level["launch_pad_width"]) * 0.5
				var lp_y_cr: float = float(level["launch_pad_y"])
				if obs_r > lp_l_cr - 60.0 and obs_l < lp_r_cr + 60.0 and obs_b < lp_y_cr + CAVE_MIN_CLEARANCE:
					errors.append("Cave roof '%s' encroaches vertically on launch pad clearance." % str(obs["id"]))
		else:
			if obs_kind == "horizontal" or obs_kind == "vertical":
				has_gate_or_spire_obs = true
			if obs_r > pad_left - 60.0 and obs_l < pad_right + 60.0:
				errors.append("Obstacle '%s' encroaches on landing pad clearance." % str(obs["id"]))
			if bool(level.get("starts_on_launch_pad", false)):
				var lp_l: float = float(level["launch_pad_x"]) - float(level["launch_pad_width"]) * 0.5
				var lp_r: float = float(level["launch_pad_x"]) + float(level["launch_pad_width"]) * 0.5
				var lp_y_ref: float = float(level["launch_pad_y"])
				var is_overhead_vgate: bool = obs_kind == "vertical" and obs_b >= (lp_y_ref + 100.0)
				if not is_overhead_vgate and obs_r > lp_l - 60.0 and obs_l < lp_r + 60.0:
					errors.append("Obstacle '%s' encroaches on launch pad clearance." % str(obs["id"]))

	if has_gate_or_spire_obs:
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

	var timed_doors: Array = level.get("timed_doors", [])
	for d in timed_doors:
		if float(d.get("width", 0.0)) <= 0.0 or float(d.get("height", 0.0)) <= 0.0:
			errors.append("Timed door '%s' has non-positive dimensions." % str(d.get("id", "")))
		var d_mode: String = str(d.get("mode", "timed"))
		if d_mode == "switch":
			var tx: float = float(d.get("trigger_x", 0.0))
			var ty: float = float(d.get("trigger_y", 0.0))
			var tr: float = float(d.get("trigger_radius", 0.0))
			if tr < 24.0:
				errors.append("Switch door '%s' trigger_radius %.1f is below 24.0 minimum." % [str(d.get("id", "")), tr])
			if tx <= min_x + 30.0 or tx >= max_x - 30.0 or ty <= min_y + 30.0 or ty >= max_y - 30.0:
				errors.append("Switch door '%s' trigger (%.1f, %.1f) is outside corridor bounds." % [str(d.get("id", "")), tx, ty])
		else:
			var period: int = int(d.get("period_ticks", 0))
			var open_dur: int = int(d.get("open_duration_ticks", 0))
			if period < 30 or open_dur < 20 or open_dur >= period:
				errors.append("Timed door '%s' has invalid cycle timing (%d / %d)." % [str(d.get("id", "")), open_dur, period])

	var gravity_zones: Array = level.get("gravity_zones", [])
	for gz in gravity_zones:
		var gz_min_x: float = float(gz.get("min_x", 0.0))
		var gz_max_x: float = float(gz.get("max_x", 0.0))
		var gz_min_y: float = float(gz.get("min_y", 0.0))
		var gz_max_y: float = float(gz.get("max_y", 0.0))
		if gz_max_x <= gz_min_x or gz_max_y <= gz_min_y:
			errors.append("Gravity zone '%s' has invalid bounds." % str(gz.get("id", "")))
		if absf(float(gz.get("gx", 0.0))) > 12.0 or absf(float(gz.get("gy", 0.0))) > 16.0:
			errors.append("Gravity zone '%s' exceeds controllable acceleration cap." % str(gz.get("id", "")))

	var turrets: Array = level.get("turrets", [])
	for t in turrets:
		var t_pos := Vector2(float(t.get("pos_x", 0.0)), float(t.get("pos_y", 0.0)))
		var dir_len: float = Vector2(float(t.get("dir_x", 0.0)), float(t.get("dir_y", 0.0))).length()
		if dir_len < 1e-4:
			errors.append("Turret '%s' has zero firing direction." % str(t.get("id", "")))
		if int(t.get("interval_ticks", 0)) < 30 or float(t.get("projectile_speed", 0.0)) <= 0.0:
			errors.append("Turret '%s' has invalid cadence or projectile speed." % str(t.get("id", "")))
		if t_pos.distance_to(spawn) < 60.0:
			errors.append("Turret '%s' is too close to spawn position." % str(t.get("id", "")))
		for obs in obstacles:
			var ox: float = float(obs["center_x"])
			var oy: float = float(obs["center_y"])
			var ohw: float = float(obs["width"]) * 0.5 + 8.0
			var ohh: float = float(obs["height"]) * 0.5 + 8.0
			if absf(t_pos.x - ox) <= ohw and absf(t_pos.y - oy) <= ohh:
				errors.append("Turret '%s' overlaps obstacle '%s'." % [str(t.get("id", "")), str(obs.get("id", ""))])

	var is_v2_lvl: bool = bool(level.get("is_v2_campaign", false))
	var fuel_cap: float = MAX_INITIAL_FUEL_V2 if is_v2_lvl else MAX_INITIAL_FUEL
	var init_fuel: float = float(level.get("initial_fuel", 0.0))
	if init_fuel < MIN_INITIAL_FUEL or init_fuel > fuel_cap:
		errors.append("Initial fuel %.1f is outside allowed range [%.1f, %.1f]." % [init_fuel, MIN_INITIAL_FUEL, fuel_cap])

	if is_v2_lvl:
		_validate_campaign_design_rules(level, errors)

	return {
		"ok": errors.is_empty(),
		"errors": errors,
	}


static func _validate_campaign_design_rules(level: Dictionary, errors: Array[String]) -> void:
	var corridor: Dictionary = level.get("corridor", {})
	var c_min_x: float = float(corridor.get("min_x", CORRIDOR_MIN_X))
	var c_max_x: float = float(corridor.get("max_x", CORRIDOR_MAX_X))
	var c_min_y: float = float(corridor.get("min_y", CORRIDOR_MIN_Y))
	var c_max_y: float = float(corridor.get("max_y", CORRIDOR_MAX_Y))
	var pad_x: float = float(level.get("pad_x", 0.0))
	var pad_y: float = float(level.get("pad_y", 0.0))
	var pad_w: float = float(level.get("pad_width", 0.0))
	var pad_ang: float = float(level.get("pad_angle_deg", 0.0))
	var is_wall: bool = is_equal_approx(pad_ang, 90.0) or is_equal_approx(pad_ang, 270.0)
	var is_ceil: bool = is_equal_approx(pad_ang, 180.0)
	var spawn: Vector2 = level.get("spawn_pos", Vector2.ZERO)
	var g_n: float = float(level.get("gravity", GRAVITY_1G)) * REF_MASS
	var wz_mode: String = str(level.get("wind_mode", WindModel.MODE_CALM))
	var wz_type: String = str(level.get("wind_zone", ""))
	var wz_cx: float = float(level.get("wind_zone_center_x", 0.0))
	var wz_r: float = float(level.get("wind_zone_radius", 0.0))
	var obstacles: Array = level.get("obstacles", [])
	var timed_doors: Array = level.get("timed_doors", [])
	var gravity_zones: Array = level.get("gravity_zones", [])
	var turrets: Array = level.get("turrets", [])

	# R1: Pad approach & anti-slide pocket (corridor-relative margins)
	if is_equal_approx(pad_ang, 90.0) and pad_x < c_min_x + 260.0:
		errors.append("R1a: Left wall pad X %.1f violates corridor inward margin (min %.1f)." % [pad_x, c_min_x + 260.0])
	elif is_equal_approx(pad_ang, 270.0) and pad_x > c_max_x - 260.0:
		errors.append("R1a: Right wall pad X %.1f violates corridor inward margin (max %.1f)." % [pad_x, c_max_x - 260.0])
	if wz_mode == WindModel.MODE_LOCALIZED and wz_type == "landing":
		var wm = WindModel.new()
		wm.configure(wz_mode, int(level.get("seed", 0)), str(level.get("level_id", "")), level)
		var w_pad: Vector2 = wm.sample_wind(pad_y, 0.0, pad_x)
		if w_pad.length() > 1.0:
			errors.append("R1b: Localized landing wind (%.0f N) encroaches on pad face." % w_pad.length())
	for gz in gravity_zones:
		var gmin: float = float(gz.get("min_x", 0.0))
		var gmax: float = float(gz.get("max_x", 0.0))
		if gmin < c_min_x or gmax > c_max_x:
			errors.append("R3b: Gravity zone '%s' exceeds corridor X bounds [%.1f, %.1f]." % [str(gz.get("id", "")), c_min_x, c_max_x])
		if is_equal_approx(pad_ang, 90.0) and gmin < pad_x + 180.0:
			errors.append("R1c: Gravity zone '%s' encroaches on 90 deg wall pad clearance." % str(gz.get("id", "")))
		elif is_equal_approx(pad_ang, 270.0) and gmax > pad_x - 180.0:
			errors.append("R1c: Gravity zone '%s' encroaches on 270 deg wall pad clearance." % str(gz.get("id", "")))
		elif is_ceil and (gmax > pad_x - pad_w * 0.5 - 55.0) and (gmin < pad_x + pad_w * 0.5 + 55.0):
			errors.append("R1c: Gravity zone '%s' encroaches on 180 deg ceiling pad approach." % str(gz.get("id", "")))
		elif (not is_wall) and (not is_ceil) and (gmax > pad_x - pad_w * 0.5 - 70.0) and (gmin < pad_x + pad_w * 0.5 + 70.0):
			errors.append("R1c: Gravity zone '%s' encroaches on floor pad approach." % str(gz.get("id", "")))

	# R2: Gate staging, open-window margin & cave/structural clearance
	# Filter pairwise horizontal-gate checks strictly to gate_kind == "horizontal".
	var horiz_obs: Array[Dictionary] = []
	for obs in obstacles:
		var okind: String = str(obs.get("gate_kind", "horizontal"))
		if okind == "horizontal":
			horiz_obs.append(obs)
		elif okind == "cave_roof":
			var cx: float = float(obs["center_x"])
			var cy: float = float(obs["center_y"])
			var hw: float = float(obs["width"]) * 0.5
			var hh: float = float(obs["height"]) * 0.5
			var obs_b: float = cy - hh
			var obs_t: float = cy + hh
			if obs_t > c_max_y + 1.0:
				errors.append("R2d: Cave roof '%s' top %.1f exceeds corridor ceiling %.1f." % [str(obs.get("id", "")), obs_t, c_max_y])
			var max_terr: float = maxf(
				_sample_terrain_y(cx - hw, level),
				maxf(_sample_terrain_y(cx, level), _sample_terrain_y(cx + hw, level))
			)
			if (obs_b - max_terr) < CAVE_MIN_CLEARANCE:
				errors.append("R2d: Cave roof '%s' vertical clearance %.1f above terrain is below %.1f minimum." % [str(obs.get("id", "")), obs_b - max_terr, CAVE_MIN_CLEARANCE])
		elif okind == "cave_wall":
			var cx: float = float(obs["center_x"])
			var cy: float = float(obs["center_y"])
			var hh: float = float(obs["height"]) * 0.5
			var obs_b: float = cy - hh
			var obs_t: float = cy + hh
			var terr_y: float = _sample_terrain_y(cx, level)
			var clear_above: float = c_max_y - obs_t
			var clear_below: float = obs_b - terr_y
			if maxf(clear_above, clear_below) < CAVE_MIN_CLEARANCE:
				errors.append("R2d: Cave wall '%s' blocks vertical passage (above=%.1f, below=%.1f < %.1f)." % [str(obs.get("id", "")), clear_above, clear_below, CAVE_MIN_CLEARANCE])

	var gate_xs: Array[float] = []
	var gate_hws: Array[float] = []
	if horiz_obs.size() % 2 != 0:
		errors.append("R2a: Horizontal gate obstacles must form complete lower/upper pairs (got %d)." % horiz_obs.size())
	for i in range(0, horiz_obs.size(), 2):
		if i + 1 >= horiz_obs.size():
			break
		var a: Dictionary = horiz_obs[i]
		var b: Dictionary = horiz_obs[i + 1]
		var lower: Dictionary = a if float(a["center_y"]) <= float(b["center_y"]) else b
		var upper: Dictionary = b if float(a["center_y"]) <= float(b["center_y"]) else a
		var gx: float = float(lower["center_x"])
		var ghw: float = float(lower["width"]) * 0.5
		var gb: float = float(lower["center_y"]) + float(lower["height"]) * 0.5
		var gt: float = float(upper["center_y"]) - float(upper["height"]) * 0.5
		gate_xs.append(gx)
		gate_hws.append(ghw)
		if (gt - gb) < 155.0:
			errors.append("R2c: Gate %d vertical aperture %.1f is below 155.0 minimum." % [i / 2 + 1, gt - gb])
		if absf(gx - spawn.x) < 140.0:
			errors.append("R2b: Gate %d is too close to spawn (%.1f < 140.0)." % [i / 2 + 1, absf(gx - spawn.x)])

	# Generalize sequential gate spacing check across any >= 2 sorted horizontal gates.
	if gate_xs.size() >= 2:
		var sorted_gxs: Array[float] = gate_xs.duplicate()
		sorted_gxs.sort()
		for k in range(sorted_gxs.size() - 1):
			var gap_x: float = sorted_gxs[k + 1] - sorted_gxs[k]
			if gap_x < 220.0:
				errors.append("R2b: Sequential gates %d and %d are too close (%.1f < 220.0)." % [k + 1, k + 2, gap_x])

	for d in timed_doors:
		var dx: float = float(d.get("center_x", 0.0))
		var matched: bool = false
		for gx in gate_xs:
			if absf(dx - gx) <= 2.0:
				matched = true
				break
		if not matched:
			errors.append("R2a: Door '%s' has no matching horizontal obstacle gate." % str(d.get("id", "")))
		if str(d.get("mode", "timed")) == "timed":
			var per: int = int(d.get("period_ticks", 0))
			var op: int = int(d.get("open_duration_ticks", 0))
			if op < 165 or (per > 0 and float(op) / float(per) < 0.50):
				errors.append("R2c: Timed door '%s' window (%d/%d) is below minimum." % [str(d.get("id", "")), op, per])
		else:
			var tdx: float = absf(float(d.get("trigger_x", dx)) - dx)
			var tsp: float = absf(float(d.get("trigger_x", dx)) - spawn.x)
			if tdx < 130.0 or tsp < 70.0:
				errors.append("R2c: Switch door '%s' trigger violates standoff margins." % str(d.get("id", "")))

	# R3: Corridor & multi-force separation
	for i in range(gravity_zones.size()):
		for j in range(i + 1, gravity_zones.size()):
			var a_min: float = float(gravity_zones[i]["min_x"])
			var a_max: float = float(gravity_zones[i]["max_x"])
			var b_min: float = float(gravity_zones[j]["min_x"])
			var b_max: float = float(gravity_zones[j]["max_x"])
			if a_max + 20.0 > b_min and b_max + 20.0 > a_min:
				errors.append("R3b: Gravity zones '%s' and '%s' overlap or lack 20 px separation." % [str(gravity_zones[i]["id"]), str(gravity_zones[j]["id"])])
	for d in timed_doors:
		if str(d.get("mode", "timed")) != "timed":
			continue
		var dcx: float = float(d["center_x"])
		var dhw: float = float(d["width"]) * 0.5 + 3.0
		var app_left: bool = spawn.x < dcx
		var near_face: float = (dcx - dhw) if app_left else (dcx + dhw)
		var p_lo: float = (near_face - 100.0) if app_left else (near_face + 35.0)
		var p_hi: float = (near_face - 35.0) if app_left else (near_face + 100.0)
		for gz in gravity_zones:
			var gkind: String = str(gz.get("kind", ""))
			if gkind != "high_g" and gkind != "sideways":
				continue
			var ov: float = minf(float(gz["max_x"]), p_hi) - maxf(float(gz["min_x"]), p_lo)
			if ov > 15.0:
				errors.append("R3a: Gravity zone '%s' intrudes %.0f px into pre-gate staging of '%s'." % [str(gz["id"]), ov, str(d["id"])])
	if wz_mode == WindModel.MODE_LOCALIZED and not gravity_zones.is_empty():
		var wm_chk = WindModel.new()
		wm_chk.configure(wz_mode, int(level.get("seed", 0)), str(level.get("level_id", "")), level)
		if wm_chk.get_direction_state() != WindModel.DIR_CALM:
			for gz in gravity_zones:
				var ov_w: float = minf(float(gz["max_x"]), wz_cx + wz_r) - maxf(float(gz["min_x"]), wz_cx - wz_r)
				if ov_w > 60.0:
					errors.append("R3b: Localized wind stacks %.0f px onto gravity zone '%s'." % [ov_w, str(gz["id"])])

	# R4: Turret sightline fairness
	var dock_pt: Vector2 = Vector2(pad_x, pad_y) + HazardSim.get_pad_normal(pad_ang) * 36.0
	for i in range(turrets.size()):
		var t: Dictionary = turrets[i]
		var tx: float = float(t["pos_x"])
		var ty: float = float(t["pos_y"])
		var er: float = float(t.get("engage_range", 9999.0))
		var cone: float = float(t.get("cone_half_deg", 81.0))
		if tx <= c_min_x + 20.0 or tx >= c_max_x - 20.0 or ty <= c_min_y + 10.0 or ty >= c_max_y - 10.0:
			errors.append("R4a: Turret '%s' at (%.1f, %.1f) is outside safe corridor bounds." % [str(t.get("id", "")), tx, ty])
		if er > 480.0 or cone > 52.0 or int(t.get("interval_ticks", 0)) < 120 or float(t.get("projectile_damage", 99.0)) > 30.0:
			errors.append("R4a: Turret '%s' violates local-sector cadence/range/damage bounds." % str(t.get("id", "")))
		var d_dock: float = Vector2(tx, ty).distance_to(dock_pt)
		if d_dock <= er:
			var to_d: Vector2 = dock_pt - Vector2(tx, ty)
			var ref_a: float = -PI * 0.5 if str(t.get("mount", "")) == "ceiling" else PI * 0.5
			if absf(wrapf(atan2(to_d.y, to_d.x) - ref_a, -PI, PI)) <= deg_to_rad(cone + 4.0):
				errors.append("R4b: Turret '%s' covers landing pad docking point." % str(t.get("id", "")))
		for g_idx in range(gate_xs.size()):
			if absf(tx - gate_xs[g_idx]) < (gate_hws[g_idx] + 65.0):
				errors.append("R4c: Turret '%s' sits too close to gate %d." % [str(t.get("id", "")), g_idx + 1])
		for j in range(i + 1, turrets.size()):
			if absf(tx - float(turrets[j]["pos_x"])) < 140.0:
				errors.append("R4c: Turrets '%s' and '%s' create stacked crossfire." % [str(t.get("id", "")), str(turrets[j].get("id", ""))])

	# R5: Gravity & thruster authority margins
	if g_n > REF_MAX_THRUST_UP * 0.45:
		errors.append("R5a: Ambient gravity %.0f N exceeds 45%% of main thruster authority." % g_n)
	if is_ceil and g_n > 9000.0 * 0.80:
		errors.append("R5a: Ceiling-pad gravity %.0f N exceeds 80%% of down-thruster authority." % g_n)
	if is_wall and g_n > REF_MAX_THRUST_LAT:
		if float(level.get("safe_vx", 0.0)) < 2.5 or float(level.get("safe_vy", 0.0)) < 3.8 or float(level.get("safe_angle", 0.0)) < 10.0 or pad_w < 118.0:
			errors.append("R5a: High-G wall pad lacks ballistic-flare landing tolerances or pad width.")
	for gz in gravity_zones:
		if str(gz.get("kind", "")) == "high_g":
			var tot_g: float = (float(level.get("gravity", GRAVITY_1G)) + absf(float(gz.get("gy", 0.0)))) * REF_MASS
			if tot_g > REF_MAX_THRUST_UP * 0.72:
				errors.append("R5a: Combined high_g force %.0f N exceeds 72%% of main thruster." % tot_g)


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
