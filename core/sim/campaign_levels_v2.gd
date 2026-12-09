extends RefCounted

# Deterministic 25-level v2 campaign generator across 5 tiers:
# Easy (E01-E05), Medium (M01-M05), Hard (H01-H05), Extra Hard (XH01-XH05), Extreme (EX01-EX05).
# All layout variation uses an isolated per-run RandomNumberGenerator passed by caller.

const WindModel = preload("res://core/sim/wind_model.gd")
const HazardSim = preload("res://core/sim/hazard_simulation.gd")

const V2_LEVEL_ORDER: PackedStringArray = [
	"E01", "E02", "E03", "E04", "E05",
	"M01", "M02", "M03", "M04", "M05",
	"H01", "H02", "H03", "H04", "H05",
	"XH01", "XH02", "XH03", "XH04", "XH05",
	"EX01", "EX02", "EX03", "EX04", "EX05",
]

const V2_DEFAULT_SEEDS: Dictionary = {
	"E01": 101, "E02": 102, "E03": 103, "E04": 104, "E05": 105,
	"M01": 201, "M02": 202, "M03": 203, "M04": 204, "M05": 205,
	"H01": 301, "H02": 302, "H03": 303, "H04": 304, "H05": 305,
	"XH01": 401, "XH02": 402, "XH03": 403, "XH04": 404, "XH05": 405,
	"EX01": 501, "EX02": 502, "EX03": 503, "EX04": 504, "EX05": 505,
}

const GRAVITY_1G: float = 3.72
const MAX_TICKS: int = 7200
const LANDER_HALF_HEIGHT_REF: float = 18.0
const CORRIDOR_MIN_X: float = -900.0
const CORRIDOR_MAX_X: float = 900.0
const CORRIDOR_MIN_Y: float = -120.0
const CORRIDOR_MAX_Y: float = 840.0

const LEVEL_SPECS: Dictionary = {
	# Easy (E01-E05): elevated/offset spawn, gentle crosswinds (E03+), terrain ledges (E04-E05)
	"E01": {"num": 1, "tier": "easy", "name": "E01 — High Approach", "g": 1.0, "wind": WindModel.MODE_CALM, "pad_w": 168.0, "pad_angle": 0.0, "launch": false, "safe_vx": 3.2, "safe_vy": 5.2, "safe_ang": 9.0, "ridges": 0, "doors": 0, "obs": 0, "gz": "none", "turrets": 0},
	"E02": {"num": 2, "tier": "easy", "name": "E02 — Ridge Descent", "g": 1.0, "wind": WindModel.MODE_CALM, "pad_w": 158.0, "pad_angle": 0.0, "launch": false, "safe_vx": 3.0, "safe_vy": 5.0, "safe_ang": 8.5, "ridges": 1, "doors": 0, "obs": 0, "gz": "none", "turrets": 0},
	"E03": {"num": 3, "tier": "easy", "name": "E03 — Breeze Corridor", "g": 1.15, "wind": WindModel.MODE_STEADY, "pad_w": 152.0, "pad_angle": 0.0, "launch": false, "safe_vx": 2.9, "safe_vy": 4.8, "safe_ang": 8.5, "ridges": 1, "doors": 0, "obs": 0, "gz": "none", "turrets": 0},
	"E04": {"num": 4, "tier": "easy", "name": "E04 — Terraced Ledges", "g": 1.25, "wind": WindModel.MODE_STEADY, "pad_w": 146.0, "pad_angle": 0.0, "launch": false, "safe_vx": 2.8, "safe_vy": 4.7, "safe_ang": 8.0, "ridges": 2, "doors": 0, "obs": 0, "gz": "none", "turrets": 0},
	"E05": {"num": 5, "tier": "easy", "name": "E05 — Highland Finale", "g": 1.35, "wind": WindModel.MODE_STEADY, "pad_w": 140.0, "pad_angle": 0.0, "launch": false, "safe_vx": 2.7, "safe_vy": 4.6, "safe_ang": 8.0, "ridges": 3, "doors": 0, "obs": 0, "gz": "none", "turrets": 0},

	# Medium (M01-M05): smooth manual challenge & mid-tier scripting; M02 introduces a switch-activated gate
	"M01": {"num": 6, "tier": "medium", "name": "M01 — Shear Canyon", "g": 1.35, "wind": WindModel.MODE_STEADY, "pad_w": 142.0, "pad_angle": 0.0, "launch": false, "safe_vx": 2.8, "safe_vy": 4.7, "safe_ang": 9.0, "ridges": 2, "doors": 0, "door_mode": "timed", "obs": 1, "gz": "none", "turrets": 0},
	"M02": {"num": 7, "tier": "medium", "name": "M02 — Switch Gate I", "g": 1.40, "wind": WindModel.MODE_STEADY, "pad_w": 140.0, "pad_angle": 0.0, "launch": false, "safe_vx": 2.7, "safe_vy": 4.6, "safe_ang": 9.0, "ridges": 1, "doors": 1, "door_mode": "switch", "obs": 1, "gz": "none", "turrets": 0},
	"M03": {"num": 8, "tier": "medium", "name": "M03 — Launch & Shear", "g": 1.45, "wind": WindModel.MODE_LOCALIZED, "pad_w": 136.0, "pad_angle": 0.0, "launch": true, "safe_vx": 2.6, "safe_vy": 4.5, "safe_ang": 9.0, "ridges": 2, "doors": 0, "door_mode": "timed", "obs": 1, "gz": "none", "turrets": 0},
	"M04": {"num": 9, "tier": "medium", "name": "M04 — Canyon Gauntlet", "g": 1.55, "wind": WindModel.MODE_LOCALIZED, "pad_w": 132.0, "pad_angle": 0.0, "launch": true, "safe_vx": 2.5, "safe_vy": 4.4, "safe_ang": 9.0, "ridges": 2, "doors": 1, "door_mode": "timed", "obs": 2, "gz": "none", "turrets": 0},
	"M05": {"num": 10, "tier": "medium", "name": "M05 — Bastion Lock", "g": 1.65, "wind": WindModel.MODE_LOCALIZED, "pad_w": 128.0, "pad_angle": 0.0, "launch": true, "safe_vx": 2.4, "safe_vy": 4.3, "safe_ang": 9.0, "ridges": 2, "doors": 2, "door_mode": "timed", "obs": 2, "gz": "none", "turrets": 0},

	# Hard (H01-H05): directional landing pads (90 deg left wall, 270 deg right wall, 180 deg ceiling) + doors & wind
	# Wall-pad gravity (1.00g-1.15g) stays below the 4500 N (1.21g) lateral thruster ceiling so 90/270 deg hover & fine alignment remain controllable.
	"H01": {"num": 11, "tier": "hard", "name": "H01 — Left Wall Dock", "g": 1.00, "wind": WindModel.MODE_CALM, "pad_w": 136.0, "pad_angle": 90.0, "launch": false, "safe_vx": 3.0, "safe_vy": 4.5, "safe_ang": 12.0, "ridges": 1, "doors": 0, "obs": 0, "gz": "none", "turrets": 0},
	"H02": {"num": 12, "tier": "hard", "name": "H02 — Right Wall Dock", "g": 1.05, "wind": WindModel.MODE_STEADY, "pad_w": 132.0, "pad_angle": 270.0, "launch": false, "safe_vx": 2.9, "safe_vy": 4.4, "safe_ang": 12.0, "ridges": 1, "doors": 0, "obs": 1, "gz": "none", "turrets": 0},
	"H03": {"num": 13, "tier": "hard", "name": "H03 — Ceiling Hangar", "g": 1.20, "wind": WindModel.MODE_STEADY, "pad_w": 132.0, "pad_angle": 180.0, "launch": false, "safe_vx": 2.8, "safe_vy": 4.4, "safe_ang": 12.0, "ridges": 1, "doors": 0, "obs": 1, "gz": "none", "turrets": 0},
	"H04": {"num": 14, "tier": "hard", "name": "H04 — Timed Wall Lock", "g": 1.10, "wind": WindModel.MODE_LOCALIZED, "pad_w": 128.0, "pad_angle": 90.0, "launch": true, "safe_vx": 2.8, "safe_vy": 4.3, "safe_ang": 12.0, "ridges": 1, "doors": 1, "obs": 1, "gz": "none", "turrets": 0},
	"H05": {"num": 15, "tier": "hard", "name": "H05 — Inverted Bulkhead", "g": 1.15, "wind": WindModel.MODE_LOCALIZED, "pad_w": 126.0, "pad_angle": 270.0, "launch": true, "safe_vx": 2.7, "safe_vy": 4.2, "safe_ang": 12.0, "ridges": 2, "doors": 1, "obs": 1, "gz": "none", "turrets": 0},

	# Extra Hard (XH01-XH05): non-standard gravity zones (sideways, inverted, high-G) + tick-cadenced auto-turrets
	"XH01": {"num": 16, "tier": "extra_hard", "name": "XH01 — Sideways Well", "g": 1.40, "wind": WindModel.MODE_STEADY, "pad_w": 124.0, "pad_angle": 0.0, "launch": false, "safe_vx": 2.3, "safe_vy": 4.0, "safe_ang": 9.5, "ridges": 1, "doors": 0, "obs": 1, "gz": "sideways", "turrets": 0},
	"XH02": {"num": 17, "tier": "extra_hard", "name": "XH02 — Inverted Pocket", "g": 1.45, "wind": WindModel.MODE_LOCALIZED, "pad_w": 122.0, "pad_angle": 0.0, "launch": false, "safe_vx": 2.2, "safe_vy": 4.0, "safe_ang": 9.5, "ridges": 1, "doors": 0, "obs": 1, "gz": "inverted", "turrets": 0},
	"XH03": {"num": 18, "tier": "extra_hard", "name": "XH03 — Sentry Corridor", "g": 1.50, "wind": WindModel.MODE_LOCALIZED, "pad_w": 120.0, "pad_angle": 0.0, "launch": true, "safe_vx": 2.2, "safe_vy": 3.9, "safe_ang": 9.5, "ridges": 1, "doors": 0, "obs": 1, "gz": "none", "turrets": 1},
	"XH04": {"num": 19, "tier": "extra_hard", "name": "XH04 — High-G Battery", "g": 1.55, "wind": WindModel.MODE_LOCALIZED, "pad_w": 118.0, "pad_angle": 0.0, "launch": true, "safe_vx": 2.2, "safe_vy": 3.9, "safe_ang": 9.5, "ridges": 2, "doors": 1, "obs": 1, "gz": "high_g", "turrets": 1},
	"XH05": {"num": 20, "tier": "extra_hard", "name": "XH05 — Crossfire Dock", "g": 1.60, "wind": WindModel.MODE_LOCALIZED, "pad_w": 120.0, "pad_angle": 90.0, "launch": true, "safe_vx": 2.6, "safe_vy": 4.0, "safe_ang": 11.0, "ridges": 1, "doors": 1, "obs": 1, "gz": "dual_side_inv", "turrets": 2},

	# Extreme (EX01-EX05): combined directional pads, shifting gravity regions, timed blast doors, active turrets, 1.65g-1.95g gauntlet
	"EX01": {"num": 21, "tier": "extreme", "name": "EX01 — Iron Wall", "g": 1.65, "wind": WindModel.MODE_LOCALIZED, "pad_w": 122.0, "pad_angle": 90.0, "launch": true, "safe_vx": 2.7, "safe_vy": 4.1, "safe_ang": 11.0, "ridges": 1, "doors": 1, "obs": 1, "gz": "sideways", "turrets": 1},
	"EX02": {"num": 22, "tier": "extreme", "name": "EX02 — Inverted Siege", "g": 1.70, "wind": WindModel.MODE_LOCALIZED, "pad_w": 122.0, "pad_angle": 180.0, "launch": true, "safe_vx": 2.6, "safe_vy": 4.0, "safe_ang": 11.0, "ridges": 2, "doors": 2, "obs": 2, "gz": "inverted", "turrets": 2},
	"EX03": {"num": 23, "tier": "extreme", "name": "EX03 — Gravity Shear", "g": 1.75, "wind": WindModel.MODE_LOCALIZED, "pad_w": 120.0, "pad_angle": 270.0, "launch": true, "safe_vx": 2.6, "safe_vy": 4.0, "safe_ang": 11.0, "ridges": 2, "doors": 1, "obs": 2, "gz": "dual_high_side", "turrets": 2},
	"EX04": {"num": 24, "tier": "extreme", "name": "EX04 — Vault Breach", "g": 1.85, "wind": WindModel.MODE_LOCALIZED, "pad_w": 120.0, "pad_angle": 180.0, "launch": true, "safe_vx": 2.6, "safe_vy": 4.0, "safe_ang": 11.0, "ridges": 2, "doors": 2, "obs": 2, "gz": "dual_side_inv", "turrets": 2},
	"EX05": {"num": 25, "tier": "extreme", "name": "EX05 — Apex Reckoning", "g": 1.95, "wind": WindModel.MODE_LOCALIZED, "pad_w": 120.0, "pad_angle": 270.0, "launch": true, "safe_vx": 2.6, "safe_vy": 4.0, "safe_ang": 11.0, "ridges": 2, "doors": 2, "obs": 2, "gz": "triple", "turrets": 3},
}


static func is_v2_level_id(raw_id: String) -> bool:
	return LEVEL_SPECS.has(raw_id.strip_edges().to_upper())


static func resolve_v2_level_id(raw_id: String) -> String:
	var upper: String = raw_id.strip_edges().to_upper()
	return upper if LEVEL_SPECS.has(upper) else ""


static func get_all_v2_level_ids() -> PackedStringArray:
	return V2_LEVEL_ORDER


static func get_default_seed(level_id: String) -> int:
	var canonical: String = resolve_v2_level_id(level_id)
	return int(V2_DEFAULT_SEEDS.get(canonical, 101))


static func build_level(level_id: String, run_seed: int, rng: RandomNumberGenerator) -> Dictionary:
	var canonical: String = resolve_v2_level_id(level_id)
	if canonical.is_empty():
		return {}

	var spec: Dictionary = LEVEL_SPECS[canonical]
	var pad_angle: float = float(spec["pad_angle"])
	var pad_width: float = float(spec["pad_w"])
	var starts_on_launch: bool = bool(spec["launch"])
	var gravity_g: float = float(spec["g"])
	var gravity: float = gravity_g * GRAVITY_1G
	var wind_mode: String = str(spec["wind"])
	var tier: String = str(spec["tier"])

	var pad_x: float = 0.0
	var pad_y: float = 0.0
	var spawn_pos := Vector2.ZERO
	var launch_pad_x: float = 0.0
	var launch_pad_y: float = 0.0
	var launch_pad_width: float = 128.0

	if is_equal_approx(pad_angle, 90.0):
		# Left-wall pad (normal +X): start on right side, fly left and align to +90 deg
		var left_wall_min_x: float = -545.0 if (tier == "hard" or canonical == "XH05" or tier == "extreme") else -620.0
		var left_wall_max_x: float = -475.0 if tier == "hard" else (-485.0 if canonical == "XH05" else (-495.0 if tier == "extreme" else -540.0))
		pad_x = snappedf(rng.randf_range(left_wall_min_x, left_wall_max_x), 1.0)
		pad_y = snappedf(rng.randf_range(260.0, 380.0), 1.0)
		if starts_on_launch:
			launch_pad_x = snappedf(rng.randf_range(440.0, 560.0), 1.0)
			launch_pad_y = snappedf(rng.randf_range(20.0, 75.0), 1.0)
			spawn_pos = Vector2(launch_pad_x, launch_pad_y + LANDER_HALF_HEIGHT_REF)
		else:
			spawn_pos = Vector2(
				snappedf(rng.randf_range(380.0, 560.0), 1.0),
				snappedf(rng.randf_range(440.0, 560.0), 1.0)
			)
	elif is_equal_approx(pad_angle, 270.0):
		# Right-wall pad (normal -X): start on left side, fly right and align to -90/270 deg
		var right_wall_min_x: float = 475.0 if tier == "hard" else (495.0 if tier == "extreme" else 540.0)
		var right_wall_max_x: float = 545.0 if tier == "hard" else (555.0 if tier == "extreme" else 620.0)
		pad_x = snappedf(rng.randf_range(right_wall_min_x, right_wall_max_x), 1.0)
		pad_y = snappedf(rng.randf_range(260.0, 380.0), 1.0)
		if starts_on_launch:
			launch_pad_x = snappedf(rng.randf_range(-560.0, -440.0), 1.0)
			launch_pad_y = snappedf(rng.randf_range(20.0, 75.0), 1.0)
			spawn_pos = Vector2(launch_pad_x, launch_pad_y + LANDER_HALF_HEIGHT_REF)
		else:
			spawn_pos = Vector2(
				snappedf(rng.randf_range(-560.0, -380.0), 1.0),
				snappedf(rng.randf_range(440.0, 560.0), 1.0)
			)
	elif is_equal_approx(pad_angle, 180.0):
		# Inverted ceiling pad (normal -Y): start left/right low, climb and invert to 180 deg
		pad_x = snappedf(rng.randf_range(260.0, 440.0), 1.0)
		pad_y = snappedf(rng.randf_range(640.0, 710.0), 1.0)
		if starts_on_launch:
			launch_pad_x = snappedf(rng.randf_range(-560.0, -420.0), 1.0)
			launch_pad_y = snappedf(rng.randf_range(20.0, 75.0), 1.0)
			spawn_pos = Vector2(launch_pad_x, launch_pad_y + LANDER_HALF_HEIGHT_REF)
		else:
			spawn_pos = Vector2(
				snappedf(rng.randf_range(-520.0, -360.0), 1.0),
				snappedf(rng.randf_range(260.0, 360.0), 1.0)
			)
	else:
		# Floor pad (0 deg)
		if starts_on_launch:
			launch_pad_x = snappedf(rng.randf_range(-580.0, -460.0), 1.0)
			launch_pad_y = snappedf(rng.randf_range(10.0, 70.0), 1.0)
			pad_x = snappedf(rng.randf_range(420.0, 560.0), 1.0)
			pad_y = snappedf(rng.randf_range(20.0, 120.0), 1.0)
			spawn_pos = Vector2(launch_pad_x, launch_pad_y + LANDER_HALF_HEIGHT_REF)
		elif canonical == "E01":
			# E01 starts higher and further off-axis than v1 Level 1 for meaningful manual flight & flare time
			var side: float = 1.0 if rng.randi_range(0, 1) == 1 else -1.0
			pad_x = snappedf(side * rng.randf_range(380.0, 480.0), 1.0)
			pad_y = snappedf(rng.randf_range(-10.0, 35.0), 1.0)
			var horiz_sep: float = rng.randf_range(860.0, 1020.0)
			var spawn_x: float = clampf(pad_x - side * horiz_sep, -740.0, 740.0)
			var spawn_y: float = clampf(pad_y + rng.randf_range(520.0, 610.0), 520.0, 720.0)
			spawn_pos = Vector2(snappedf(spawn_x, 1.0), snappedf(spawn_y, 1.0))
		else:
			var side: float = 1.0 if rng.randi_range(0, 1) == 1 else -1.0
			pad_x = snappedf(side * rng.randf_range(240.0, 440.0), 1.0)
			pad_y = snappedf(rng.randf_range(0.0, 95.0), 1.0)
			var horiz_sep: float = rng.randf_range(440.0, 600.0)
			var spawn_x: float = clampf(pad_x - side * horiz_sep, -700.0, 700.0)
			var spawn_y: float = clampf(pad_y + rng.randf_range(380.0, 490.0), 380.0, 720.0)
			spawn_pos = Vector2(snappedf(spawn_x, 1.0), snappedf(spawn_y, 1.0))

	var terrain_bundle: Dictionary = _build_terrain(
		pad_x, pad_y, pad_width, pad_angle,
		starts_on_launch, launch_pad_x, launch_pad_y, launch_pad_width,
		int(spec["ridges"]), rng
	)

	var mid_x: float = (spawn_pos.x + pad_x) * 0.5
	var span_x: float = pad_x - spawn_pos.x
	var obs_res: Dictionary = _build_obstacles_and_doors(
		canonical,
		tier,
		int(spec["obs"]),
		int(spec["doors"]),
		str(spec.get("door_mode", "timed")),
		spawn_pos,
		pad_x,
		pad_y,
		pad_width,
		pad_angle,
		starts_on_launch,
		launch_pad_x,
		launch_pad_width,
		rng
	)
	var gravity_zones: Array[Dictionary] = _build_gravity_zones(
		canonical,
		str(spec["gz"]),
		spawn_pos,
		pad_x,
		pad_y,
		pad_width,
		pad_angle,
		mid_x,
		span_x,
		obs_res["obstacles"],
		obs_res["timed_doors"],
		rng
	)
	var turrets: Array[Dictionary] = _build_turrets(
		canonical,
		int(spec["turrets"]),
		tier,
		spawn_pos,
		pad_x,
		pad_y,
		pad_angle,
		mid_x,
		span_x,
		obs_res["obstacles"],
		rng
	)

	var wind_zone: String = ""
	var wind_zone_center_x: float = pad_x
	var wind_zone_radius: float = 220.0
	if wind_mode == WindModel.MODE_LOCALIZED:
		wind_zone = "takeoff" if (starts_on_launch and rng.randi_range(0, 1) == 0) else "landing"
		wind_zone_center_x = launch_pad_x if (starts_on_launch and wind_zone == "takeoff") else pad_x
		wind_zone_radius = snappedf(rng.randf_range(200.0, 260.0), 1.0)

		var is_wall_pad_dir: bool = is_equal_approx(pad_angle, 90.0) or is_equal_approx(pad_angle, 270.0)
		if wind_zone == "landing":
			# Rule R1b: Shelter every landing pad (floor, wall, ceiling) so localized landing wind ends >= 85 px short of the pad face
			if is_wall_pad_dir:
				var pad_nx_dir: float = 1.0 if is_equal_approx(pad_angle, 90.0) else -1.0
				wind_zone_radius = minf(wind_zone_radius, 170.0 if tier == "hard" else 165.0)
				wind_zone_center_x = snappedf(pad_x + pad_nx_dir * (wind_zone_radius + 85.0), 1.0)
			else:
				var approach_from_left: bool = spawn_pos.x < pad_x
				wind_zone_radius = minf(wind_zone_radius, 155.0)
				if approach_from_left:
					wind_zone_center_x = snappedf((pad_x - pad_width * 0.5 - 85.0) - wind_zone_radius, 1.0)
				else:
					wind_zone_center_x = snappedf((pad_x + pad_width * 0.5 + 85.0) + wind_zone_radius, 1.0)
		elif wind_zone == "takeoff" and starts_on_launch:
			# Preserve clean calm staging space between takeoff wind and the first gate
			if tier == "hard" or tier == "extreme":
				wind_zone_radius = minf(wind_zone_radius, 200.0 if tier == "hard" else 195.0)
				var obs_list: Array = obs_res["obstacles"]
				if not obs_list.is_empty():
					var g_obs: Dictionary = obs_list[0]
					var g_cx: float = float(g_obs["center_x"])
					var g_hw: float = float(g_obs["width"]) * 0.5
					var gate_near_x: float = (g_cx - g_hw) if launch_pad_x < g_cx else (g_cx + g_hw)
					var min_calm_gap: float = 280.0 if tier == "hard" else 150.0
					var max_takeoff_r: float = clampf(absf(gate_near_x - launch_pad_x) - min_calm_gap, 135.0, 200.0)
					wind_zone_radius = minf(wind_zone_radius, snappedf(max_takeoff_r, 1.0))

		# Rule R3b: Prevent localized wind zones from stacking > 45 px onto gravity boxes inside corridors
		if not gravity_zones.is_empty():
			var wz_res: Dictionary = _separate_wind_and_gravity_zones(
				wind_zone,
				wind_zone_center_x,
				wind_zone_radius,
				gravity_zones,
				spawn_pos,
				pad_x,
				pad_width,
				pad_angle,
				obs_res["timed_doors"]
			)
			wind_zone_center_x = float(wz_res["wind_zone_center_x"])
			wind_zone_radius = float(wz_res["wind_zone_radius"])

	var level: Dictionary = {
		"level_id": canonical,
		"is_v2_campaign": true,
		"level_number": int(spec["num"]),
		"tier": tier,
		"difficulty": tier,
		"display_name": str(spec["name"]),
		"scene_path": "res://scenes/levels/level_1_calibration.tscn",
		"seed": run_seed,
		"gravity_g": gravity_g,
		"gravity": gravity,
		"wind_mode": wind_mode,
		"wind_zone": wind_zone,
		"wind_zone_center_x": wind_zone_center_x,
		"wind_zone_radius": wind_zone_radius,
		"starts_on_launch_pad": starts_on_launch,
		"launch_pad_x": launch_pad_x,
		"launch_pad_y": launch_pad_y,
		"launch_pad_width": launch_pad_width,
		"pad_x": pad_x,
		"pad_y": pad_y,
		"pad_width": pad_width,
		"pad_angle_deg": pad_angle,
		"safe_vx": float(spec["safe_vx"]),
		"safe_vy": float(spec["safe_vy"]),
		"safe_angle": float(spec["safe_ang"]),
		"spawn_pos": spawn_pos,
		"spawn_vel": Vector2(0.0, 0.0),
		"spawn_angle_deg": 0.0,
		"elevation_span": float(terrain_bundle["elevation_span"]),
		"corridor": {
			"min_x": CORRIDOR_MIN_X,
			"max_x": CORRIDOR_MAX_X,
			"min_y": CORRIDOR_MIN_Y,
			"max_y": CORRIDOR_MAX_Y,
		},
		"max_ticks": MAX_TICKS,
		"terrain_left": terrain_bundle["terrain_left"],
		"terrain_right": terrain_bundle["terrain_right"],
		"terrain_segments": terrain_bundle["terrain_segments"],
		"obstacles": obs_res["obstacles"],
		"obstacle_meta": obs_res["obstacle_meta"],
		"timed_doors": obs_res["timed_doors"],
		"gravity_zones": gravity_zones,
		"turrets": turrets,
		"gates": [],
	}
	if terrain_bundle.has("terrain_mid"):
		level["terrain_mid"] = terrain_bundle["terrain_mid"]
	return level


static func _build_terrain(
	pad_x: float,
	pad_y: float,
	pad_width: float,
	pad_angle: float,
	starts_on_launch: bool,
	lp_x: float,
	lp_y: float,
	lp_w: float,
	ridge_count: int,
	rng: RandomNumberGenerator
) -> Dictionary:
	var min_y_seen: float = 0.0
	var max_y_seen: float = 0.0
	var segments: Array = []
	var ridge_amp: float = 45.0 + float(ridge_count) * 32.0

	if not is_equal_approx(pad_angle, 0.0):
		# Wall or ceiling pad: continuous floor terrain well below elevated pads
		var floor_base: float = snappedf(rng.randf_range(-40.0, 20.0), 1.0)
		if starts_on_launch:
			var lp_l: float = lp_x - lp_w * 0.5
			var lp_r: float = lp_x + lp_w * 0.5
			var t_left := PackedVector2Array([
				Vector2(-960.0, 260.0),
				Vector2(lp_l - 60.0, lp_y + 40.0),
				Vector2(lp_l - 22.0, lp_y),
				Vector2(lp_l, lp_y),
			])
			var t_right := PackedVector2Array([
				Vector2(lp_r, lp_y),
				Vector2(lp_r + 24.0, lp_y),
				Vector2(lerpf(lp_r + 40.0, 880.0, 0.35), snappedf(floor_base + rng.randf_range(0.0, ridge_amp * 0.5), 1.0)),
				Vector2(lerpf(lp_r + 40.0, 880.0, 0.70), snappedf(floor_base + rng.randf_range(0.0, ridge_amp * 0.4), 1.0)),
				Vector2(960.0, 260.0),
			])
			segments = [t_left, t_right]
			return {
				"terrain_left": t_left,
				"terrain_right": t_right,
				"terrain_segments": segments,
				"elevation_span": ridge_amp,
			}

		var floor_poly := PackedVector2Array([
			Vector2(-960.0, 260.0),
			Vector2(-680.0, snappedf(floor_base + rng.randf_range(0.0, 40.0), 1.0)),
			Vector2(-240.0, snappedf(floor_base + rng.randf_range(10.0, ridge_amp * 0.6), 1.0)),
			Vector2(240.0, snappedf(floor_base + rng.randf_range(10.0, ridge_amp * 0.6), 1.0)),
			Vector2(680.0, snappedf(floor_base + rng.randf_range(0.0, 40.0), 1.0)),
			Vector2(960.0, 260.0),
		])
		return {
			"terrain_left": floor_poly,
			"terrain_right": PackedVector2Array(),
			"terrain_segments": [floor_poly],
			"elevation_span": ridge_amp,
		}

	var pad_l: float = pad_x - pad_width * 0.5
	var pad_r: float = pad_x + pad_width * 0.5

	if starts_on_launch:
		var lp_l: float = lp_x - lp_w * 0.5
		var lp_r: float = lp_x + lp_w * 0.5
		var t_left := PackedVector2Array([
			Vector2(-960.0, 320.0),
			Vector2(lp_l - 70.0, lp_y + 65.0),
			Vector2(lp_l - 24.0, lp_y),
			Vector2(lp_l, lp_y),
		])
		var mid_x1: float = lerpf(lp_r + 30.0, pad_l - 30.0, 0.35)
		var mid_x2: float = lerpf(lp_r + 30.0, pad_l - 30.0, 0.68)
		var mid_y1: float = snappedf(minf(lp_y, pad_y) + rng.randf_range(15.0, ridge_amp * 0.7), 1.0)
		var mid_y2: float = snappedf(minf(lp_y, pad_y) + rng.randf_range(-15.0, ridge_amp * 0.5), 1.0)
		var t_mid := PackedVector2Array([
			Vector2(lp_r, lp_y),
			Vector2(lp_r + 24.0, lp_y),
			Vector2(mid_x1, mid_y1),
			Vector2(mid_x2, mid_y2),
			Vector2(pad_l - 24.0, pad_y),
			Vector2(pad_l, pad_y),
		])
		var t_right := PackedVector2Array([
			Vector2(pad_r, pad_y),
			Vector2(pad_r + 24.0, pad_y),
			Vector2(minf(860.0, pad_r + 140.0), pad_y + 115.0),
			Vector2(960.0, 330.0),
		])
		min_y_seen = minf(lp_y, minf(pad_y, minf(mid_y1, mid_y2)))
		max_y_seen = maxf(lp_y, maxf(pad_y, maxf(mid_y1, mid_y2)))
		return {
			"terrain_left": t_left,
			"terrain_mid": t_mid,
			"terrain_right": t_right,
			"terrain_segments": [t_left, t_mid, t_right],
			"elevation_span": maxf(ridge_amp, max_y_seen - min_y_seen),
		}

	# Standard floor pad without launch pad
	var left_pts := PackedVector2Array()
	left_pts.append(Vector2(-960.0, 300.0))
	var left_span_start: float = -820.0
	var left_span_end: float = pad_l - 36.0
	var n_left: int = maxi(2, ridge_count + 2)
	for i in range(n_left):
		var frac: float = float(i) / float(n_left)
		var px: float = snappedf(lerpf(left_span_start, left_span_end, frac), 1.0)
		if px <= left_pts[left_pts.size() - 1].x + 12.0 or px >= pad_l - 28.0:
			continue
		var py: float = snappedf(pad_y + rng.randf_range(-20.0, ridge_amp), 1.0)
		min_y_seen = minf(min_y_seen, py)
		max_y_seen = maxf(max_y_seen, py)
		left_pts.append(Vector2(px, py))
	left_pts.append(Vector2(pad_l - 24.0, pad_y))
	left_pts.append(Vector2(pad_l, pad_y))

	var right_pts := PackedVector2Array()
	right_pts.append(Vector2(pad_r, pad_y))
	right_pts.append(Vector2(pad_r + 24.0, pad_y))
	var right_span_start: float = pad_r + 48.0
	var right_span_end: float = 820.0
	var n_right: int = maxi(2, ridge_count + 2)
	for i in range(n_right):
		var frac: float = float(i + 1) / float(n_right + 1)
		var px: float = snappedf(lerpf(right_span_start, right_span_end, frac), 1.0)
		if px <= right_pts[right_pts.size() - 1].x + 12.0 or px >= 920.0:
			continue
		var py: float = snappedf(pad_y + rng.randf_range(-20.0, ridge_amp), 1.0)
		min_y_seen = minf(min_y_seen, py)
		max_y_seen = maxf(max_y_seen, py)
		right_pts.append(Vector2(px, py))
	right_pts.append(Vector2(960.0, 300.0))

	return {
		"terrain_left": left_pts,
		"terrain_right": right_pts,
		"terrain_segments": [left_pts, right_pts],
		"elevation_span": maxf(40.0, max_y_seen - min_y_seen),
	}


static func _get_door_cycle_for_tier(tier: String, door_idx: int) -> Dictionary:
	# Global hover-friendly timed-door cadence scaled by campaign tier.
	# Medium gives 4.5-5.0s open windows for manual reading/commitment; Hard acts as the
	# autopilot inflection point (3.4-3.75s); Extra Hard (2.75-3.0s) and Extreme (2.25-2.5s)
	# test scripted anticipation while remaining physically clearable manually.
	match tier:
		"easy", "medium":
			return {
				"period": maxi(420, 480 - door_idx * 30),
				"open_dur": maxi(255, 300 - door_idx * 30),
			}
		"hard":
			return {
				"period": maxi(360, 420 - door_idx * 30),
				"open_dur": maxi(195, 225 - door_idx * 20),
			}
		"extra_hard":
			return {
				"period": maxi(330, 360 - door_idx * 25),
				"open_dur": maxi(185, 205 - door_idx * 15),
			}
		_:
			return {
				"period": maxi(300, 330 - door_idx * 20),
				"open_dur": maxi(165, 185 - door_idx * 15),
			}


static func _get_gap_height_range_for_tier(tier: String) -> Vector2:
	match tier:
		"easy", "medium":
			return Vector2(195.0, 225.0)
		"hard":
			return Vector2(175.0, 205.0)
		"extra_hard":
			return Vector2(165.0, 190.0)
		_:
			return Vector2(155.0, 180.0)


static func _build_obstacles_and_doors(
	level_id: String,
	tier: String,
	obs_count: int,
	door_count: int,
	door_mode: String,
	spawn_pos: Vector2,
	pad_x: float,
	_pad_y: float,
	pad_width: float,
	pad_angle: float,
	starts_on_launch: bool,
	lp_x: float,
	lp_w: float,
	rng: RandomNumberGenerator
) -> Dictionary:
	var obstacles: Array[Dictionary] = []
	var timed_doors: Array[Dictionary] = []
	var obstacle_meta: Dictionary = {}

	var lo_x: float = minf(spawn_pos.x, pad_x)
	var hi_x: float = maxf(spawn_pos.x, pad_x)
	var safe_lo: float = lo_x + 150.0
	var safe_hi: float = hi_x - 150.0

	if starts_on_launch:
		var lp_r: float = lp_x + lp_w * 0.5 + 90.0
		var lp_l: float = lp_x - lp_w * 0.5 - 90.0
		if lp_x < pad_x:
			safe_lo = maxf(safe_lo, lp_r)
		else:
			safe_hi = minf(safe_hi, lp_l)

	if is_equal_approx(pad_angle, 0.0) or is_equal_approx(pad_angle, 180.0):
		var pad_l_margin: float = pad_x - pad_width * 0.5 - 90.0
		var pad_r_margin: float = pad_x + pad_width * 0.5 + 90.0
		if spawn_pos.x < pad_x:
			safe_hi = minf(safe_hi, pad_l_margin)
		else:
			safe_lo = maxf(safe_lo, pad_r_margin)
	elif is_equal_approx(pad_angle, 90.0):
		safe_lo = maxf(safe_lo, pad_x + 110.0)
	elif is_equal_approx(pad_angle, 270.0):
		safe_hi = minf(safe_hi, pad_x - 110.0)

	if safe_hi <= safe_lo + 40.0:
		safe_lo = -120.0
		safe_hi = 120.0

	var best_corridor_min_y: float = 9999.0
	var best_corridor_max_y: float = -9999.0
	var first_obs_x: float = (safe_lo + safe_hi) * 0.5

	var prev_gate_x: float = -99999.0
	for i in range(obs_count):
		var frac: float = float(i + 1) / float(obs_count + 1)
		if obs_count == 2:
			if level_id == "M04":
				frac = 0.21 if i == 0 else 0.79
			elif level_id == "M05":
				frac = 0.18 if i == 0 else 0.82
			elif level_id == "EX02":
				frac = 0.25 if i == 0 else 0.75
			elif level_id == "EX04":
				frac = 0.19 if i == 0 else 0.81
			elif level_id == "EX05":
				frac = 0.29 if i == 0 else 0.71
		var ox: float = snappedf(lerpf(safe_lo, safe_hi, frac) + rng.randf_range(-24.0, 24.0), 1.0)
		ox = clampf(ox, safe_lo + 20.0, safe_hi - 20.0)
		if i == 1 and obs_count == 2 and (ox - prev_gate_x) < 235.0:
			# Rule R2b: Enforce >= 235 px center-to-center staging pocket between sequential gates
			var needed: float = 235.0 - (ox - prev_gate_x)
			var push_right: float = minf(needed, (safe_hi - 20.0) - ox)
			ox = snappedf(ox + push_right, 1.0)
			var rem_need: float = needed - push_right
			if rem_need > 0.0 and obstacles.size() >= 2:
				var new_prev: float = snappedf(maxf(safe_lo + 20.0, prev_gate_x - rem_need), 1.0)
				obstacles[0]["center_x"] = new_prev
				obstacles[1]["center_x"] = new_prev
				if not timed_doors.is_empty():
					timed_doors[0]["center_x"] = new_prev
				first_obs_x = new_prev
				prev_gate_x = new_prev
		if i == 0:
			first_obs_x = ox
		prev_gate_x = ox
		var ow: float = snappedf(rng.randf_range(34.0, 46.0), 1.0)
		var gap_range: Vector2 = _get_gap_height_range_for_tier(tier)
		var gap_h: float = snappedf(rng.randf_range(gap_range.x, gap_range.y), 1.0)
		var gap_bot: float = snappedf(rng.randf_range(205.0, 330.0), 1.0)
		var aperture_bonus: float = 0.0
		if i < door_count:
			if level_id == "M04":
				aperture_bonus = 24.0
			elif level_id == "M05":
				aperture_bonus = 28.0
		if aperture_bonus > 0.0:
			gap_bot = maxf(180.0, snappedf(gap_bot - aperture_bonus * 0.5, 1.0))
			gap_h = gap_h + aperture_bonus
		var gap_top: float = minf(CORRIDOR_MAX_Y - 60.0, gap_bot + gap_h)
		gap_h = gap_top - gap_bot

		# Lower pillar + upper lintel creating a clean horizontal gate aperture
		var lower_base: float = CORRIDOR_MIN_Y
		var lower_h: float = maxf(40.0, gap_bot - lower_base)
		var upper_h: float = maxf(40.0, CORRIDOR_MAX_Y - gap_top)
		obstacles.append({
			"id": "%s_obs_%d_lower" % [level_id.to_lower(), i + 1],
			"gate_kind": "horizontal",
			"center_x": ox,
			"center_y": lower_base + lower_h * 0.5,
			"width": ow,
			"height": lower_h,
		})
		obstacles.append({
			"id": "%s_obs_%d_upper" % [level_id.to_lower(), i + 1],
			"gate_kind": "horizontal",
			"center_x": ox,
			"center_y": gap_top + upper_h * 0.5,
			"width": ow,
			"height": upper_h,
		})
		best_corridor_min_y = minf(best_corridor_min_y, gap_bot)
		best_corridor_max_y = maxf(best_corridor_max_y, gap_top)

		# Attach a switch-activated or timed blast door inside the aperture when requested
		if i < door_count:
			var door_cy: float = (gap_bot + gap_top) * 0.5
			if door_mode == "switch":
				var approach_sign: float = -1.0 if spawn_pos.x < ox else 1.0
				var max_spawn_clear_offset: float = maxf(130.0, absf(spawn_pos.x - ox) - 85.0)
				var switch_offset: float = minf(165.0, max_spawn_clear_offset)
				var trig_x: float = clampf(
					snappedf(ox + approach_sign * switch_offset, 1.0),
					CORRIDOR_MIN_X + 90.0,
					CORRIDOR_MAX_X - 90.0
				)
				var trig_y: float = clampf(snappedf(door_cy + 18.0, 1.0), 140.0, CORRIDOR_MAX_Y - 120.0)
				timed_doors.append({
					"id": "%s_door_%d" % [level_id.to_lower(), i + 1],
					"mode": "switch",
					"center_x": ox,
					"center_y": door_cy,
					"width": maxf(24.0, ow - 6.0),
					"height": gap_h,
					"trigger_x": trig_x,
					"trigger_y": trig_y,
					"trigger_radius": 54.0,
					"latch_ticks": 0,
					"period_ticks": 0,
					"open_start_tick": 0,
					"open_duration_ticks": 0,
					"phase_offset_ticks": 0,
				})
			else:
				var cycle: Dictionary = _get_door_cycle_for_tier(tier, i)
				var period: int = int(cycle["period"])
				var open_dur: int = int(cycle["open_dur"])
				var phase_off: int = rng.randi_range(0, period - 1)
				timed_doors.append({
					"id": "%s_door_%d" % [level_id.to_lower(), i + 1],
					"mode": "timed",
					"center_x": ox,
					"center_y": door_cy,
					"width": maxf(24.0, ow - 6.0),
					"height": gap_h,
					"period_ticks": period,
					"open_start_tick": 0,
					"open_duration_ticks": open_dur,
					"phase_offset_ticks": phase_off,
				})

	# If more doors than obstacle gates, add standalone timed door panels
	for d_idx in range(obs_count, door_count):
		var frac: float = float(d_idx + 1) / float(door_count + 1)
		var dx: float = snappedf(lerpf(safe_lo, safe_hi, frac), 1.0)
		var cycle: Dictionary = _get_door_cycle_for_tier(tier, d_idx)
		var period: int = int(cycle["period"])
		var open_dur: int = int(cycle["open_dur"])
		var phase_off: int = rng.randi_range(0, period - 1)
		timed_doors.append({
			"id": "%s_door_%d" % [level_id.to_lower(), d_idx + 1],
			"mode": "timed",
			"center_x": dx,
			"center_y": snappedf(rng.randf_range(280.0, 420.0), 1.0),
			"width": 28.0,
			"height": 180.0,
			"period_ticks": period,
			"open_start_tick": 0,
			"open_duration_ticks": open_dur,
			"phase_offset_ticks": phase_off,
		})

	if not obstacles.is_empty():
		obstacle_meta = {
			"kind": "v2_gate",
			"x": first_obs_x,
			"width": 40.0,
			"corridor_min_y": best_corridor_min_y,
			"corridor_max_y": best_corridor_max_y,
			"target_pass_y": (best_corridor_min_y + best_corridor_max_y) * 0.5,
		}

	return {
		"obstacles": obstacles,
		"obstacle_meta": obstacle_meta,
		"timed_doors": timed_doors,
	}


static func _build_gravity_zones(
	level_id: String,
	kind: String,
	spawn_pos: Vector2,
	pad_x: float,
	_pad_y: float,
	pad_width: float,
	pad_angle: float,
	mid_x: float,
	_span_x: float,
	obstacles: Array,
	timed_doors: Array,
	rng: RandomNumberGenerator
) -> Array[Dictionary]:
	var zones: Array[Dictionary] = []
	if kind == "none":
		return zones

	var side_sign: float = 1.0 if rng.randi_range(0, 1) == 1 else -1.0
	var cx: float = clampf(mid_x + rng.randf_range(-60.0, 60.0), -340.0, 340.0)
	var has_gate: bool = not obstacles.is_empty()
	var gate_x: float = float(obstacles[0]["center_x"]) if has_gate else mid_x
	var gate_hw: float = float(obstacles[0]["width"]) * 0.5 if has_gate else 20.0
	var has_gate2: bool = obstacles.size() >= 4
	var gate2_x: float = float(obstacles[2]["center_x"]) if has_gate2 else gate_x
	var gate2_hw: float = float(obstacles[2]["width"]) * 0.5 if has_gate2 else 20.0

	match kind:
		"sideways":
			var s_min_x: float = snappedf(cx - 140.0, 1.0)
			var s_max_x: float = snappedf(cx + 140.0, 1.0)
			if level_id == "EX01":
				# Keep >= 220 px calm stabilization clearance ahead of EX01's 90 deg left wall pad
				s_min_x = snappedf(maxf(s_min_x, pad_x + 220.0), 1.0)
				s_max_x = snappedf(maxf(s_max_x, s_min_x + 180.0), 1.0)
			zones.append({
				"id": "gz_sideways",
				"kind": "sideways",
				"min_x": s_min_x,
				"max_x": s_max_x,
				"min_y": 140.0,
				"max_y": 540.0,
				"gx": snappedf(side_sign * rng.randf_range(3.2, 4.4), 0.1),
				"gy": 0.0,
			})
		"inverted":
			var i_min_x: float = snappedf(cx - 140.0, 1.0)
			var i_max_x: float = snappedf(cx + 140.0, 1.0)
			if level_id == "EX02":
				# Keep >= 120 px clear approach left of EX02's 180 deg ceiling pad
				var ceil_guard_x: float = snappedf(pad_x - 180.0, 1.0)
				i_max_x = minf(i_max_x, ceil_guard_x)
				if i_max_x <= i_min_x + 120.0:
					i_min_x = i_max_x - 180.0
			zones.append({
				"id": "gz_inverted",
				"kind": "inverted",
				"min_x": i_min_x,
				"max_x": i_max_x,
				"min_y": 180.0,
				"max_y": 540.0,
				"gx": 0.0,
				"gy": snappedf(rng.randf_range(8.4, 10.2), 0.1),
			})
		"high_g":
			var high_min_x: float = snappedf(cx - 150.0, 1.0)
			var high_max_x: float = snappedf(cx + 150.0, 1.0)
			if level_id == "XH04" and has_gate:
				# Overlap the timed gate and exit corridor while keeping the pre-gate staging pocket in normal gravity
				high_min_x = snappedf(gate_x - 24.0, 1.0)
				high_max_x = snappedf(minf(pad_x - 150.0, high_min_x + 300.0), 1.0)
				if high_max_x <= high_min_x + 120.0:
					high_max_x = high_min_x + 220.0
			zones.append({
				"id": "gz_high_g",
				"kind": "high_g",
				"min_x": high_min_x,
				"max_x": high_max_x,
				"min_y": 100.0,
				"max_y": 520.0,
				"gx": 0.0,
				"gy": snappedf(-rng.randf_range(3.5, 4.8), 0.1),
			})
		"dual_side_inv":
			var side_min_x: float = -340.0
			var side_max_x: float = -60.0
			var inv_min_x: float = 60.0
			var inv_max_x: float = 340.0
			if level_id == "XH05":
				# Preserve a >= 255 px calm stabilization pocket in front of the left wall pad and clean pre-gate clearance
				side_min_x = snappedf(maxf(-250.0, pad_x + 255.0), 1.0)
				side_max_x = snappedf(minf(side_min_x + 210.0, gate_x - gate_hw - 20.0), 1.0)
				if side_max_x <= side_min_x + 110.0:
					side_max_x = side_min_x + 150.0
				inv_min_x = snappedf(maxf(96.0, gate_x + gate_hw + 55.0), 1.0)
				inv_max_x = snappedf(minf(330.0, spawn_pos.x - 160.0), 1.0)
				if inv_max_x <= inv_min_x + 110.0:
					inv_max_x = inv_min_x + 150.0
			elif level_id == "EX04" and has_gate2:
				# Keep Gate 2 staging pocket calm and end inverted gravity >= 65 px before the 180 deg ceiling pad footprint
				side_max_x = snappedf(minf(-110.0, gate2_x - gate2_hw - 70.0), 1.0)
				side_min_x = snappedf(maxf(-380.0, side_max_x - 210.0), 1.0)
				inv_min_x = snappedf(maxf(25.0, gate2_x + gate2_hw + 28.0), 1.0)
				inv_max_x = snappedf(minf(240.0, pad_x - 125.0), 1.0)
				if inv_max_x <= inv_min_x + 90.0:
					inv_min_x = snappedf(inv_max_x - 110.0, 1.0)
			zones.append({
				"id": "gz_sideways",
				"kind": "sideways",
				"min_x": side_min_x,
				"max_x": side_max_x,
				"min_y": 160.0,
				"max_y": 520.0,
				"gx": snappedf(side_sign * 3.8, 0.1),
				"gy": 0.0,
			})
			zones.append({
				"id": "gz_inverted",
				"kind": "inverted",
				"min_x": inv_min_x,
				"max_x": inv_max_x,
				"min_y": 220.0,
				"max_y": 580.0,
				"gx": 0.0,
				"gy": 9.2,
			})
		"dual_high_side":
			var d_high_min_x: float = -340.0
			var d_high_max_x: float = -60.0
			var d_side_min_x: float = 60.0
			var d_side_max_x: float = 340.0
			if level_id == "EX03" and has_gate:
				# End high-G >= 75 px before Gate 1 staging pocket and keep >= 220 px calm clearance before 270 deg right wall pad
				d_high_max_x = snappedf(minf(-130.0, gate_x - gate_hw - 75.0), 1.0)
				d_high_min_x = snappedf(maxf(-380.0, d_high_max_x - 200.0), 1.0)
				d_side_max_x = snappedf(minf(330.0, pad_x - 220.0), 1.0)
				d_side_min_x = snappedf(maxf(gate_x + gate_hw + 55.0, d_side_max_x - 220.0), 1.0)
				if d_side_max_x <= d_side_min_x + 110.0:
					d_side_min_x = snappedf(d_side_max_x - 150.0, 1.0)
			zones.append({
				"id": "gz_high_g",
				"kind": "high_g",
				"min_x": d_high_min_x,
				"max_x": d_high_max_x,
				"min_y": 140.0,
				"max_y": 520.0,
				"gx": 0.0,
				"gy": -4.2,
			})
			zones.append({
				"id": "gz_sideways",
				"kind": "sideways",
				"min_x": d_side_min_x,
				"max_x": d_side_max_x,
				"min_y": 180.0,
				"max_y": 560.0,
				"gx": snappedf(side_sign * 4.0, 0.1),
				"gy": 0.0,
			})
		"triple":
			var t_high_min_x: float = -380.0
			var t_high_max_x: float = -140.0
			var t_inv_min_x: float = -110.0
			var t_inv_max_x: float = 110.0
			var t_side_min_x: float = 140.0
			var t_side_max_x: float = 380.0
			if level_id == "EX05" and has_gate2:
				# Segment the 3 gravity boxes between launch, Gate 1, Gate 2, and a >= 190 px calm wall-pad bay
				t_high_max_x = snappedf(minf(-165.0, gate_x - gate_hw - 65.0), 1.0)
				t_high_min_x = snappedf(maxf(-375.0, t_high_max_x - 165.0), 1.0)
				t_inv_min_x = snappedf(gate_x + gate_hw + 24.0, 1.0)
				t_inv_max_x = snappedf(gate2_x - gate2_hw - 65.0, 1.0)
				if t_inv_max_x <= t_inv_min_x + 90.0:
					var inv_mid: float = (gate_x + gate2_x) * 0.5
					t_inv_min_x = snappedf(inv_mid - 60.0, 1.0)
					t_inv_max_x = snappedf(inv_mid + 60.0, 1.0)
				t_side_max_x = snappedf(minf(340.0, pad_x - 190.0), 1.0)
				t_side_min_x = snappedf(maxf(gate2_x + gate2_hw + 22.0, t_side_max_x - 140.0), 1.0)
				if t_side_max_x <= t_side_min_x + 80.0:
					t_side_min_x = snappedf(t_side_max_x - 105.0, 1.0)
			zones.append({
				"id": "gz_high_g",
				"kind": "high_g",
				"min_x": t_high_min_x,
				"max_x": t_high_max_x,
				"min_y": 140.0,
				"max_y": 500.0,
				"gx": 0.0,
				"gy": -4.0,
			})
			zones.append({
				"id": "gz_inverted",
				"kind": "inverted",
				"min_x": t_inv_min_x,
				"max_x": t_inv_max_x,
				"min_y": 240.0,
				"max_y": 600.0,
				"gx": 0.0,
				"gy": 9.8,
			})
			zones.append({
				"id": "gz_sideways",
				"kind": "sideways",
				"min_x": t_side_min_x,
				"max_x": t_side_max_x,
				"min_y": 160.0,
				"max_y": 540.0,
				"gx": snappedf(side_sign * 4.2, 0.1),
				"gy": 0.0,
			})
	_sanitize_gravity_zones(zones, spawn_pos, pad_x, pad_width, pad_angle, timed_doors)
	return zones


static func _enforce_gz_pad_clearance(
	gz: Dictionary,
	spawn_pos: Vector2,
	pad_x: float,
	pad_width: float,
	pad_angle: float
) -> void:
	var gmin: float = float(gz["min_x"])
	var gmax: float = float(gz["max_x"])
	var min_w: float = 96.0
	if is_equal_approx(pad_angle, 90.0):
		var guard_x: float = snappedf(pad_x + 185.0, 1.0)
		if gmin < guard_x:
			gmin = guard_x
			gmax = maxf(gmax, gmin + min_w)
	elif is_equal_approx(pad_angle, 270.0):
		var guard_x: float = snappedf(pad_x - 185.0, 1.0)
		if gmax > guard_x:
			gmax = guard_x
			gmin = minf(gmin, gmax - min_w)
	else:
		var margin: float = 62.0 if is_equal_approx(pad_angle, 180.0) else 78.0
		var pad_lo: float = snappedf(pad_x - pad_width * 0.5 - margin, 1.0)
		var pad_hi: float = snappedf(pad_x + pad_width * 0.5 + margin, 1.0)
		if gmax > pad_lo and gmin < pad_hi:
			if spawn_pos.x < pad_x:
				gmax = pad_lo
				gmin = minf(gmin, gmax - min_w)
				if gmin < CORRIDOR_MIN_X + 60.0:
					gmin = CORRIDOR_MIN_X + 60.0
			else:
				gmin = pad_hi
				gmax = maxf(gmax, gmin + min_w)
				if gmax > CORRIDOR_MAX_X - 60.0:
					gmax = CORRIDOR_MAX_X - 60.0
	gz["min_x"] = snappedf(gmin, 1.0)
	gz["max_x"] = snappedf(maxf(gmin + 60.0, gmax), 1.0)


static func _sanitize_gravity_zones(
	zones: Array[Dictionary],
	spawn_pos: Vector2,
	pad_x: float,
	pad_width: float,
	pad_angle: float,
	timed_doors: Array
) -> void:
	# Rule R1c: Keep every gravity zone clear of the landing pad's final stabilization pocket
	for gz in zones:
		_enforce_gz_pad_clearance(gz, spawn_pos, pad_x, pad_width, pad_angle)

	# Rule R3a: Keep high_g and sideways gravity boxes clear of timed-door pre-gate staging pockets
	for d in timed_doors:
		if str(d.get("mode", "timed")) != "timed":
			continue
		var dcx: float = float(d["center_x"])
		var dhw: float = float(d["width"]) * 0.5 + 3.0
		var app_left: bool = spawn_pos.x < dcx
		var near_face: float = (dcx - dhw) if app_left else (dcx + dhw)
		var p_lo: float = (near_face - 102.0) if app_left else (near_face + 32.0)
		var p_hi: float = (near_face - 32.0) if app_left else (near_face + 102.0)
		for gz in zones:
			var gkind: String = str(gz["kind"])
			if gkind != "high_g" and gkind != "sideways":
				continue
			var gmin: float = float(gz["min_x"])
			var gmax: float = float(gz["max_x"])
			var ov: float = minf(gmax, p_hi) - maxf(gmin, p_lo)
			if ov > 10.0:
				var gmid: float = (gmin + gmax) * 0.5
				var pmid: float = (p_lo + p_hi) * 0.5
				if gmid <= pmid:
					gmax = snappedf(p_lo + 4.0, 1.0)
					gmin = minf(gmin, gmax - 96.0)
				else:
					gmin = snappedf(p_hi - 4.0, 1.0)
					gmax = maxf(gmax, gmin + 96.0)
				gz["min_x"] = snappedf(maxf(CORRIDOR_MIN_X + 60.0, gmin), 1.0)
				gz["max_x"] = snappedf(minf(CORRIDOR_MAX_X - 60.0, maxf(float(gz["min_x"]) + 60.0, gmax)), 1.0)
				_enforce_gz_pad_clearance(gz, spawn_pos, pad_x, pad_width, pad_angle)

	# Rule R3b: Keep multiple gravity zones disjoint with >= 24 px separation
	if zones.size() >= 2:
		for i in range(zones.size() - 1):
			var a: Dictionary = zones[i]
			var b: Dictionary = zones[i + 1]
			if float(a["min_x"]) > float(b["min_x"]):
				continue
			if float(b["min_x"]) < float(a["max_x"]) + 24.0:
				var split_x: float = (float(a["max_x"]) + float(b["min_x"])) * 0.5
				a["max_x"] = snappedf(maxf(float(a["min_x"]) + 60.0, split_x - 12.0), 1.0)
				b["min_x"] = snappedf(minf(float(b["max_x"]) - 60.0, split_x + 12.0), 1.0)


static func _separate_wind_and_gravity_zones(
	wind_zone: String,
	wz_cx: float,
	wz_r: float,
	gravity_zones: Array[Dictionary],
	spawn_pos: Vector2,
	pad_x: float,
	pad_width: float,
	pad_angle: float,
	timed_doors: Array
) -> Dictionary:
	var out_cx: float = wz_cx
	var out_r: float = wz_r
	var max_ov_allowed: float = 42.0

	if wind_zone == "takeoff":
		var left_launch: bool = spawn_pos.x < pad_x
		for gz in gravity_zones:
			var gmin: float = float(gz["min_x"])
			var gmax: float = float(gz["max_x"])
			var ov: float = minf(gmax, out_cx + out_r) - maxf(gmin, out_cx - out_r)
			if ov <= max_ov_allowed:
				continue
			if left_launch:
				var target_r: float = snappedf((gmin + max_ov_allowed) - out_cx, 1.0)
				if target_r >= 90.0:
					out_r = minf(out_r, target_r)
				else:
					out_r = minf(out_r, 110.0)
					gz["min_x"] = snappedf(out_cx + out_r - max_ov_allowed, 1.0)
					if float(gz["max_x"]) < float(gz["min_x"]) + 70.0:
						gz["max_x"] = snappedf(float(gz["min_x"]) + 70.0, 1.0)
			else:
				var target_r: float = snappedf(out_cx - (gmax - max_ov_allowed), 1.0)
				if target_r >= 90.0:
					out_r = minf(out_r, target_r)
				else:
					out_r = minf(out_r, 110.0)
					gz["max_x"] = snappedf(out_cx - out_r + max_ov_allowed, 1.0)
					if float(gz["min_x"]) > float(gz["max_x"]) - 70.0:
						gz["min_x"] = snappedf(float(gz["max_x"]) - 70.0, 1.0)
		_sanitize_gravity_zones(gravity_zones, spawn_pos, pad_x, pad_width, pad_angle, timed_doors)
		return {"wind_zone_center_x": out_cx, "wind_zone_radius": maxf(70.0, out_r)}

	# Landing wind zone: stay >= 85 px short of pad AND <= 42 px overlap with every gravity zone
	var is_wall: bool = is_equal_approx(pad_angle, 90.0) or is_equal_approx(pad_angle, 270.0)
	var approach_from_left: bool = spawn_pos.x < pad_x
	var pad_bound: float = 0.0
	if is_equal_approx(pad_angle, 90.0):
		pad_bound = pad_x + 85.0
		approach_from_left = false
	elif is_equal_approx(pad_angle, 270.0):
		pad_bound = pad_x - 85.0
		approach_from_left = true
	else:
		pad_bound = (pad_x - pad_width * 0.5 - 85.0) if approach_from_left else (pad_x + pad_width * 0.5 + 85.0)

	# Compute the nearest gravity-zone boundary facing the landing pad
	var has_overlap: bool = false
	for gz in gravity_zones:
		var ov: float = minf(float(gz["max_x"]), out_cx + out_r) - maxf(float(gz["min_x"]), out_cx - out_r)
		if ov > max_ov_allowed:
			has_overlap = true
			break

	if has_overlap:
		if approach_from_left:
			var rightmost_gz_max: float = -9999.0
			var rightmost_idx: int = -1
			for idx in range(gravity_zones.size()):
				var gmax: float = float(gravity_zones[idx]["max_x"])
				if gmax <= pad_bound + 40.0 and gmax > rightmost_gz_max:
					rightmost_gz_max = gmax
					rightmost_idx = idx
			if rightmost_idx >= 0:
				var gap_avail: float = pad_bound - rightmost_gz_max
				if gap_avail < 120.0:
					var shift_amt: float = minf(120.0 - gap_avail, 120.0)
					var g_ref: Dictionary = gravity_zones[rightmost_idx]
					var new_max: float = snappedf(float(g_ref["max_x"]) - shift_amt, 1.0)
					var new_min: float = minf(float(g_ref["min_x"]), new_max - 90.0)
					g_ref["min_x"] = snappedf(maxf(CORRIDOR_MIN_X + 60.0, new_min), 1.0)
					g_ref["max_x"] = snappedf(maxf(float(g_ref["min_x"]) + 65.0, new_max), 1.0)
					rightmost_gz_max = float(g_ref["max_x"])
				var lo_w: float = rightmost_gz_max - 36.0
				var hi_w: float = pad_bound
				out_r = snappedf(clampf((hi_w - lo_w) * 0.5, 60.0, 155.0), 1.0)
				out_cx = snappedf(hi_w - out_r, 1.0)
		else:
			var leftmost_gz_min: float = 9999.0
			var leftmost_idx: int = -1
			for idx in range(gravity_zones.size()):
				var gmin: float = float(gravity_zones[idx]["min_x"])
				if gmin >= pad_bound - 40.0 and gmin < leftmost_gz_min:
					leftmost_gz_min = gmin
					leftmost_idx = idx
			if leftmost_idx >= 0:
				var gap_avail: float = leftmost_gz_min - pad_bound
				if gap_avail < 120.0:
					var shift_amt: float = minf(120.0 - gap_avail, 120.0)
					var g_ref: Dictionary = gravity_zones[leftmost_idx]
					var new_min: float = snappedf(float(g_ref["min_x"]) + shift_amt, 1.0)
					var new_max: float = maxf(float(g_ref["max_x"]), new_min + 90.0)
					g_ref["max_x"] = snappedf(minf(CORRIDOR_MAX_X - 60.0, new_max), 1.0)
					g_ref["min_x"] = snappedf(minf(float(g_ref["max_x"]) - 65.0, new_min), 1.0)
					leftmost_gz_min = float(g_ref["min_x"])
				var lo_w: float = pad_bound
				var hi_w: float = leftmost_gz_min + 36.0
				out_r = snappedf(clampf((hi_w - lo_w) * 0.5, 60.0, 155.0), 1.0)
				out_cx = snappedf(lo_w + out_r, 1.0)
		_sanitize_gravity_zones(gravity_zones, spawn_pos, pad_x, pad_width, pad_angle, timed_doors)
		# Final tight clamp on wind radius against every gravity zone in case sanitization shifted a box back
		for gz in gravity_zones:
			var ov_final: float = minf(float(gz["max_x"]), out_cx + out_r) - maxf(float(gz["min_x"]), out_cx - out_r)
			if ov_final > max_ov_allowed:
				if approach_from_left:
					var lo_trim: float = float(gz["max_x"]) - 36.0
					out_r = snappedf(maxf(45.0, (pad_bound - lo_trim) * 0.5), 1.0)
					out_cx = snappedf(pad_bound - out_r, 1.0)
				else:
					var hi_trim: float = float(gz["min_x"]) + 36.0
					out_r = snappedf(maxf(45.0, (hi_trim - pad_bound) * 0.5), 1.0)
					out_cx = snappedf(pad_bound + out_r, 1.0)
		# Silence unused warning when is_wall already used above
		if is_wall and out_r < 45.0:
			out_r = 45.0

	return {"wind_zone_center_x": out_cx, "wind_zone_radius": out_r}


static func _build_turrets(
	level_id: String,
	turret_count: int,
	tier: String,
	spawn_pos: Vector2,
	pad_x: float,
	pad_y: float,
	pad_angle: float,
	_mid_x: float,
	_span_x: float,
	obstacles: Array,
	rng: RandomNumberGenerator
) -> Array[Dictionary]:
	var turrets: Array[Dictionary] = []
	if turret_count <= 0:
		return turrets

	var lo_x: float = clampf(minf(spawn_pos.x, pad_x) + 170.0, -460.0, 140.0)
	var hi_x: float = clampf(maxf(spawn_pos.x, pad_x) - 170.0, -140.0, 460.0)
	if hi_x <= lo_x + 60.0:
		lo_x = -280.0
		hi_x = 280.0

	var pad_normal: Vector2 = HazardSim.get_pad_normal(pad_angle)
	var dock_pt := Vector2(pad_x, pad_y) + pad_normal * 36.0

	for i in range(turret_count):
		var frac: float = float(i + 1) / float(turret_count + 1)
		var base_tx: float = snappedf(lerpf(lo_x, hi_x, frac), 1.0)
		var from_ceiling: bool = (i % 2 == 0)
		var ty: float = 760.0 if from_ceiling else 65.0

		# Ensure turret muzzle is outside all obstacle pillars/lintels with >= 72 px gate clearance (Rule R4c).
		var tx: float = base_tx
		if level_id == "XH04" and not obstacles.is_empty():
			var g0: Dictionary = obstacles[0]
			var g_exit_x: float = float(g0["center_x"]) + float(g0["width"]) * 0.5 + 95.0
			tx = clampf(snappedf(maxf(base_tx, g_exit_x), 1.0), lo_x, hi_x)
		else:
			for shift_idx in range(12):
				var blocked: bool = false
				for obs in obstacles:
					var ox: float = float(obs["center_x"])
					var ohw: float = float(obs["width"]) * 0.5 + 72.0
					if absf(tx - ox) <= ohw:
						blocked = true
						break
				if not blocked:
					break
				var step_mag: float = 76.0 * float(floori(float(shift_idx) * 0.5) + 1)
				var step_dir: float = 1.0 if (shift_idx % 2 == 0) else -1.0
				tx = clampf(base_tx + step_dir * step_mag, lo_x, hi_x)
		if level_id == "XH05" and not obstacles.is_empty():
			var g_xh05: Dictionary = obstacles[0]
			var g_cx: float = float(g_xh05["center_x"])
			var g_hw: float = float(g_xh05["width"]) * 0.5
			if i == 0:
				tx = clampf(snappedf(tx, 1.0), pad_x + 260.0, g_cx - g_hw - 80.0)
			else:
				tx = clampf(snappedf(maxf(tx, g_cx + g_hw + 90.0), 1.0), g_cx + g_hw + 90.0, hi_x)
		elif level_id == "EX02" and obstacles.size() >= 4:
			var g1_cx: float = float(obstacles[0]["center_x"])
			var g1_hw: float = float(obstacles[0]["width"]) * 0.5
			var g2_cx: float = float(obstacles[2]["center_x"])
			var g2_hw: float = float(obstacles[2]["width"]) * 0.5
			if i == 0:
				tx = clampf(snappedf((g1_cx + g2_cx) * 0.5, 1.0), g1_cx + g1_hw + 72.0, g2_cx - g2_hw - 72.0)
			else:
				tx = clampf(snappedf(g2_cx + g2_hw + 85.0, 1.0), g2_cx + g2_hw + 75.0, pad_x - 130.0)
		elif level_id == "EX03" and obstacles.size() >= 4:
			var g1_cx: float = float(obstacles[0]["center_x"])
			var g1_hw: float = float(obstacles[0]["width"]) * 0.5
			var g2_cx: float = float(obstacles[2]["center_x"])
			var g2_hw: float = float(obstacles[2]["width"]) * 0.5
			if i == 0:
				tx = clampf(snappedf((g1_cx + g2_cx) * 0.5 - 20.0, 1.0), g1_cx + g1_hw + 75.0, g2_cx - g2_hw - 75.0)
			else:
				tx = clampf(snappedf(g2_cx + g2_hw + 85.0, 1.0), g2_cx + g2_hw + 75.0, pad_x - 190.0)
		elif level_id == "EX04" and obstacles.size() >= 4:
			var g1_cx: float = float(obstacles[0]["center_x"])
			var g1_hw: float = float(obstacles[0]["width"]) * 0.5
			var g2_cx: float = float(obstacles[2]["center_x"])
			var g2_hw: float = float(obstacles[2]["width"]) * 0.5
			if i == 0:
				tx = clampf(snappedf((g1_cx + g2_cx) * 0.5, 1.0), g1_cx + g1_hw + 72.0, g2_cx - g2_hw - 72.0)
			else:
				tx = clampf(snappedf(g2_cx + g2_hw + 90.0, 1.0), g2_cx + g2_hw + 75.0, pad_x - 120.0)
		elif level_id == "EX05" and obstacles.size() >= 4:
			var g1_cx: float = float(obstacles[0]["center_x"])
			var g1_hw: float = float(obstacles[0]["width"]) * 0.5
			var g2_cx: float = float(obstacles[2]["center_x"])
			var g2_hw: float = float(obstacles[2]["width"]) * 0.5
			if i == 0:
				tx = clampf(snappedf(g1_cx - g1_hw - 125.0, 1.0), lo_x, g1_cx - g1_hw - 95.0)
			elif i == 1:
				tx = clampf(snappedf((g1_cx + g2_cx) * 0.5, 1.0), g1_cx + g1_hw + 75.0, g2_cx - g2_hw - 75.0)
			else:
				tx = clampf(snappedf(g2_cx + g2_hw + 80.0, 1.0), g2_cx + g2_hw + 75.0, pad_x - 200.0)

		var dir_x: float = snappedf(rng.randf_range(-0.22, 0.22), 0.05)
		var dir_y: float = -1.0 if from_ceiling else 1.0
		var dir := Vector2(dir_x, dir_y).normalized()
		var interval: int = maxi(120, 150 - i * 10)
		var delay: int = 35 + i * 25 + rng.randi_range(0, 20)
		var turn_rate_deg_s: float = 15.0 if tier == "extreme" else 12.0
		var engage_range: float = 460.0
		var cone_half_deg: float = 48.0

		# Rule R4b: Ensure no turret covers the landing pad docking point inside both engage_range and cone
		var d_dock: float = Vector2(tx, ty).distance_to(dock_pt)
		if d_dock <= engage_range:
			var to_d: Vector2 = dock_pt - Vector2(tx, ty)
			var ang_d: float = atan2(to_d.y, to_d.x)
			var ref_a: float = -PI * 0.5 if from_ceiling else PI * 0.5
			if absf(wrapf(ang_d - ref_a, -PI, PI)) <= deg_to_rad(cone_half_deg + 6.0):
				engage_range = clampf(floorf(d_dock - 24.0), 220.0, 460.0)

		turrets.append({
			"id": "turret_%d" % (i + 1),
			"pos_x": tx,
			"pos_y": ty,
			"dir_x": snappedf(dir.x, 0.0001),
			"dir_y": snappedf(dir.y, 0.0001),
			"mount": "ceiling" if from_ceiling else "floor",
			"turn_rate_deg_s": turn_rate_deg_s,
			"engage_range": engage_range,
			"cone_half_deg": cone_half_deg,
			"projectile_speed": snappedf(rng.randf_range(135.0, 170.0), 1.0),
			"interval_ticks": interval,
			"initial_delay_ticks": delay,
			"projectile_radius": 6.0,
			"projectile_damage": 25.0,
			"max_lifetime_ticks": 300,
		})
	return turrets
