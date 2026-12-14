extends RefCounted

# Deterministic 25-level v2 campaign generator across 5 tiers:
# Easy (E01-E05), Medium (M01-M05), Hard (H01-H05), Extra Hard (XH01-XH05), Extreme (EX01-EX05).
# All layout intent lives in LEVEL_SPECS and general corridor-relative solvers (zero per-level_id branches).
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
	# Easy (E01-E05): tier-scaled corridors (2000-2300 px), launch pads from E02+, bold terrain & cave intro
	"E01": {"num": 1, "tier": "easy", "name": "E01 — High Approach", "corridor_min_x": -1000.0, "corridor_max_x": 1000.0, "corridor_max_y": 840.0, "max_ticks": 7200, "g": 1.00, "wind": WindModel.MODE_CALM, "pad_w": 168.0, "pad_angle": 0.0, "pad_backing": false, "launch": false, "spawn_profile": "high_approach", "terrain_style": "rolling", "terrain_amp": 95.0, "structure_archetype": "none", "safe_vx": 3.2, "safe_vy": 5.2, "safe_ang": 9.0, "ridges": 1, "doors": 0, "obs": 0, "gz": "none", "turrets": 0},
	"E02": {"num": 2, "tier": "easy", "name": "E02 — Canyon Launch", "corridor_min_x": -1025.0, "corridor_max_x": 1025.0, "corridor_max_y": 850.0, "max_ticks": 7500, "g": 1.05, "wind": WindModel.MODE_CALM, "pad_w": 158.0, "pad_angle": 0.0, "pad_backing": false, "launch": true, "spawn_profile": "launch_pad", "terrain_style": "canyon", "terrain_amp": 135.0, "structure_archetype": "none", "safe_vx": 3.0, "safe_vy": 5.0, "safe_ang": 8.5, "ridges": 2, "doors": 0, "obs": 0, "gz": "none", "turrets": 0},
	"E03": {"num": 3, "tier": "easy", "name": "E03 — Mesa Crosswind", "corridor_min_x": -1075.0, "corridor_max_x": 1075.0, "corridor_max_y": 860.0, "max_ticks": 7800, "g": 1.15, "wind": WindModel.MODE_STEADY, "pad_w": 152.0, "pad_angle": 0.0, "pad_backing": false, "launch": false, "spawn_profile": "aerial_drop", "terrain_style": "mesa", "terrain_amp": 145.0, "structure_archetype": "none", "safe_vx": 2.9, "safe_vy": 4.8, "safe_ang": 8.5, "ridges": 2, "doors": 0, "obs": 0, "gz": "none", "turrets": 0},
	"E04": {"num": 4, "tier": "easy", "name": "E04 — Overhang Pass", "corridor_min_x": -1100.0, "corridor_max_x": 1100.0, "corridor_max_y": 880.0, "max_ticks": 8100, "g": 1.25, "wind": WindModel.MODE_STEADY, "pad_w": 146.0, "pad_angle": 0.0, "pad_backing": false, "launch": true, "spawn_profile": "launch_pad", "terrain_style": "rolling", "terrain_amp": 140.0, "structure_archetype": "cave_overhang", "safe_vx": 2.8, "safe_vy": 4.7, "safe_ang": 8.0, "ridges": 2, "doors": 0, "obs": 0, "gz": "none", "turrets": 0},
	"E05": {"num": 5, "tier": "easy", "name": "E05 — Alpine Canyon", "corridor_min_x": -1150.0, "corridor_max_x": 1150.0, "corridor_max_y": 900.0, "max_ticks": 8400, "g": 1.35, "wind": WindModel.MODE_STEADY, "pad_w": 140.0, "pad_angle": 0.0, "pad_backing": false, "launch": true, "spawn_profile": "launch_pad", "terrain_style": "alpine", "terrain_amp": 165.0, "structure_archetype": "walled_canyon", "safe_vx": 2.7, "safe_vy": 4.6, "safe_ang": 8.0, "ridges": 3, "doors": 0, "obs": 0, "gz": "none", "turrets": 0},

	# Medium (M01-M05): 2300-2600 px corridors, all launch pads, switch/timed gates & enclosed caves
	"M01": {"num": 6, "tier": "medium", "name": "M01 — Shear Canyon", "corridor_min_x": -1150.0, "corridor_max_x": 1150.0, "corridor_max_y": 880.0, "max_ticks": 8400, "g": 1.35, "wind": WindModel.MODE_STEADY, "pad_w": 142.0, "pad_angle": 0.0, "pad_backing": false, "launch": true, "spawn_profile": "launch_pad", "terrain_style": "canyon", "terrain_amp": 155.0, "structure_archetype": "none", "safe_vx": 2.8, "safe_vy": 4.7, "safe_ang": 9.0, "ridges": 2, "doors": 0, "door_mode": "timed", "obs": 1, "gz": "none", "turrets": 0},
	"M02": {"num": 7, "tier": "medium", "name": "M02 — Switch Cavern", "corridor_min_x": -1175.0, "corridor_max_x": 1175.0, "corridor_max_y": 890.0, "max_ticks": 8600, "g": 1.40, "wind": WindModel.MODE_STEADY, "pad_w": 140.0, "pad_angle": 0.0, "pad_backing": false, "launch": true, "spawn_profile": "launch_pad", "terrain_style": "rolling", "terrain_amp": 145.0, "structure_archetype": "cave_overhang", "safe_vx": 2.7, "safe_vy": 4.6, "safe_ang": 9.0, "ridges": 2, "doors": 1, "door_mode": "switch", "obs": 1, "gz": "none", "turrets": 0},
	"M03": {"num": 8, "tier": "medium", "name": "M03 — Walled Shear", "corridor_min_x": -1225.0, "corridor_max_x": 1225.0, "corridor_max_y": 900.0, "max_ticks": 8800, "g": 1.45, "wind": WindModel.MODE_LOCALIZED, "pad_w": 136.0, "pad_angle": 0.0, "pad_backing": false, "launch": true, "spawn_profile": "launch_pad", "terrain_style": "mesa", "terrain_amp": 160.0, "structure_archetype": "walled_canyon", "safe_vx": 2.6, "safe_vy": 4.5, "safe_ang": 9.0, "ridges": 2, "doors": 0, "door_mode": "timed", "obs": 1, "gz": "none", "turrets": 0},
	"M04": {"num": 9, "tier": "medium", "name": "M04 — Canyon Gauntlet", "corridor_min_x": -1260.0, "corridor_max_x": 1260.0, "corridor_max_y": 920.0, "max_ticks": 9000, "g": 1.55, "wind": WindModel.MODE_LOCALIZED, "pad_w": 132.0, "pad_angle": 0.0, "pad_backing": false, "launch": true, "spawn_profile": "launch_pad", "terrain_style": "canyon", "terrain_amp": 165.0, "structure_archetype": "cave_overhang", "safe_vx": 2.5, "safe_vy": 4.4, "safe_ang": 9.0, "ridges": 3, "doors": 1, "door_mode": "timed", "obs": 2, "gate_fracs": [0.24, 0.76], "door_aperture_bonus": 24.0, "gz": "none", "turrets": 0},
	"M05": {"num": 10, "tier": "medium", "name": "M05 — Bastion Vault", "corridor_min_x": -1300.0, "corridor_max_x": 1300.0, "corridor_max_y": 940.0, "max_ticks": 9200, "g": 1.65, "wind": WindModel.MODE_LOCALIZED, "pad_w": 128.0, "pad_angle": 0.0, "pad_backing": false, "launch": true, "spawn_profile": "launch_pad", "terrain_style": "alpine", "terrain_amp": 170.0, "structure_archetype": "enclosed_vault", "safe_vx": 2.4, "safe_vy": 4.3, "safe_ang": 9.0, "ridges": 3, "doors": 2, "door_mode": "timed", "obs": 2, "gate_fracs": [0.22, 0.78], "door_aperture_bonus": 28.0, "gz": "none", "turrets": 0},

	# Hard (H01-H05): 2500-2800 px corridors, backed directional wall/ceiling pads, aerial intro on H01 then launch pads
	"H01": {"num": 11, "tier": "hard", "name": "H01 — Left Wall Dock", "corridor_min_x": -1250.0, "corridor_max_x": 1250.0, "corridor_max_y": 900.0, "max_ticks": 9000, "g": 1.00, "wind": WindModel.MODE_CALM, "pad_w": 136.0, "pad_angle": 90.0, "pad_backing": true, "launch": false, "spawn_profile": "aerial_drop", "terrain_style": "canyon", "terrain_amp": 140.0, "structure_archetype": "none", "safe_vx": 3.0, "safe_vy": 4.5, "safe_ang": 12.0, "ridges": 2, "doors": 0, "obs": 0, "gz": "none", "turrets": 0},
	"H02": {"num": 12, "tier": "hard", "name": "H02 — Right Wall Dock", "corridor_min_x": -1285.0, "corridor_max_x": 1285.0, "corridor_max_y": 915.0, "max_ticks": 9200, "g": 1.05, "wind": WindModel.MODE_STEADY, "pad_w": 132.0, "pad_angle": 270.0, "pad_backing": true, "launch": true, "spawn_profile": "launch_pad", "terrain_style": "mesa", "terrain_amp": 150.0, "structure_archetype": "walled_canyon", "safe_vx": 2.9, "safe_vy": 4.4, "safe_ang": 12.0, "ridges": 2, "doors": 0, "obs": 1, "gz": "none", "turrets": 0},
	"H03": {"num": 13, "tier": "hard", "name": "H03 — Ceiling Hangar", "corridor_min_x": -1325.0, "corridor_max_x": 1325.0, "corridor_max_y": 930.0, "max_ticks": 9400, "g": 1.20, "wind": WindModel.MODE_STEADY, "pad_w": 132.0, "pad_angle": 180.0, "pad_backing": true, "launch": true, "spawn_profile": "launch_pad", "terrain_style": "rolling", "terrain_amp": 155.0, "structure_archetype": "cave_overhang", "safe_vx": 2.8, "safe_vy": 4.4, "safe_ang": 12.0, "ridges": 2, "doors": 0, "obs": 1, "gz": "none", "turrets": 0},
	"H04": {"num": 14, "tier": "hard", "name": "H04 — Timed Wall Lock", "corridor_min_x": -1360.0, "corridor_max_x": 1360.0, "corridor_max_y": 945.0, "max_ticks": 9600, "g": 1.10, "wind": WindModel.MODE_LOCALIZED, "pad_w": 128.0, "pad_angle": 90.0, "pad_backing": true, "launch": true, "spawn_profile": "launch_pad", "terrain_style": "canyon", "terrain_amp": 160.0, "structure_archetype": "walled_canyon", "safe_vx": 2.8, "safe_vy": 4.3, "safe_ang": 12.0, "ridges": 2, "doors": 1, "obs": 1, "gz": "none", "turrets": 0},
	"H05": {"num": 15, "tier": "hard", "name": "H05 — Bulkhead Vault", "corridor_min_x": -1400.0, "corridor_max_x": 1400.0, "corridor_max_y": 960.0, "max_ticks": 9800, "g": 1.15, "wind": WindModel.MODE_LOCALIZED, "pad_w": 126.0, "pad_angle": 270.0, "pad_backing": true, "launch": true, "spawn_profile": "launch_pad", "terrain_style": "alpine", "terrain_amp": 165.0, "structure_archetype": "enclosed_vault", "safe_vx": 2.7, "safe_vy": 4.2, "safe_ang": 12.0, "ridges": 3, "doors": 1, "obs": 2, "gate_fracs": [0.25, 0.75], "gz": "none", "turrets": 0},

	# Extra Hard (XH01-XH05): 2700-3000 px corridors, gravity zones, turret intro at XH03, smooth step into XH04-XH05
	"XH01": {"num": 16, "tier": "extra_hard", "name": "XH01 — Sideways Well", "corridor_min_x": -1350.0, "corridor_max_x": 1350.0, "corridor_max_y": 940.0, "max_ticks": 9600, "g": 1.40, "wind": WindModel.MODE_STEADY, "pad_w": 124.0, "pad_angle": 0.0, "pad_backing": false, "launch": false, "spawn_profile": "aerial_drop", "terrain_style": "canyon", "terrain_amp": 160.0, "structure_archetype": "cave_overhang", "safe_vx": 2.3, "safe_vy": 4.0, "safe_ang": 9.5, "ridges": 2, "doors": 0, "obs": 1, "gz": "sideways", "turrets": 0},
	"XH02": {"num": 17, "tier": "extra_hard", "name": "XH02 — Inverted Pocket", "corridor_min_x": -1385.0, "corridor_max_x": 1385.0, "corridor_max_y": 955.0, "max_ticks": 9800, "g": 1.45, "wind": WindModel.MODE_LOCALIZED, "pad_w": 122.0, "pad_angle": 0.0, "pad_backing": false, "launch": true, "spawn_profile": "launch_pad", "terrain_style": "mesa", "terrain_amp": 165.0, "structure_archetype": "walled_canyon", "safe_vx": 2.2, "safe_vy": 4.0, "safe_ang": 9.5, "ridges": 2, "doors": 0, "obs": 1, "gz": "inverted", "turrets": 0},
	"XH03": {"num": 18, "tier": "extra_hard", "name": "XH03 — Sentry Corridor", "corridor_min_x": -1425.0, "corridor_max_x": 1425.0, "corridor_max_y": 970.0, "max_ticks": 10000, "g": 1.50, "wind": WindModel.MODE_LOCALIZED, "pad_w": 120.0, "pad_angle": 0.0, "pad_backing": false, "launch": true, "spawn_profile": "launch_pad", "terrain_style": "rolling", "terrain_amp": 165.0, "structure_archetype": "cave_overhang", "safe_vx": 2.2, "safe_vy": 3.9, "safe_ang": 9.5, "ridges": 2, "doors": 0, "obs": 1, "gz": "none", "turrets": 1},
	"XH04": {"num": 19, "tier": "extra_hard", "name": "XH04 — High-G Battery", "corridor_min_x": -1460.0, "corridor_max_x": 1460.0, "corridor_max_y": 985.0, "max_ticks": 10200, "g": 1.55, "wind": WindModel.MODE_LOCALIZED, "pad_w": 124.0, "pad_angle": 180.0, "pad_backing": true, "launch": true, "spawn_profile": "launch_pad", "terrain_style": "canyon", "terrain_amp": 170.0, "structure_archetype": "walled_canyon", "safe_vx": 2.5, "safe_vy": 4.1, "safe_ang": 11.0, "ridges": 3, "doors": 1, "obs": 1, "gz": "high_g", "turrets": 1},
	"XH05": {"num": 20, "tier": "extra_hard", "name": "XH05 — Crossfire Dock", "corridor_min_x": -1500.0, "corridor_max_x": 1500.0, "corridor_max_y": 1000.0, "max_ticks": 10400, "g": 1.60, "wind": WindModel.MODE_LOCALIZED, "pad_w": 122.0, "pad_angle": 90.0, "pad_backing": true, "launch": true, "spawn_profile": "launch_pad", "terrain_style": "alpine", "terrain_amp": 175.0, "structure_archetype": "enclosed_vault", "safe_vx": 2.6, "safe_vy": 4.0, "safe_ang": 11.0, "ridges": 3, "doors": 1, "obs": 1, "gz": "dual_side_inv", "turrets": 2},

	# Extreme (EX01-EX05): 2900-3300 px corridors, backed directional pads, multi-zone gravity, timed doors & turrets
	"EX01": {"num": 21, "tier": "extreme", "name": "EX01 — Iron Wall", "corridor_min_x": -1450.0, "corridor_max_x": 1450.0, "corridor_max_y": 980.0, "max_ticks": 10000, "g": 1.65, "wind": WindModel.MODE_LOCALIZED, "pad_w": 122.0, "pad_angle": 90.0, "pad_backing": true, "launch": true, "spawn_profile": "launch_pad", "terrain_style": "canyon", "terrain_amp": 170.0, "structure_archetype": "walled_canyon", "safe_vx": 2.7, "safe_vy": 4.1, "safe_ang": 11.0, "ridges": 2, "doors": 1, "obs": 1, "gz": "sideways", "turrets": 1},
	"EX02": {"num": 22, "tier": "extreme", "name": "EX02 — Inverted Siege", "corridor_min_x": -1500.0, "corridor_max_x": 1500.0, "corridor_max_y": 995.0, "max_ticks": 10200, "g": 1.70, "wind": WindModel.MODE_LOCALIZED, "pad_w": 122.0, "pad_angle": 180.0, "pad_backing": true, "launch": true, "spawn_profile": "launch_pad", "terrain_style": "mesa", "terrain_amp": 175.0, "structure_archetype": "cave_overhang", "safe_vx": 2.6, "safe_vy": 4.0, "safe_ang": 11.0, "ridges": 3, "doors": 2, "obs": 2, "gate_fracs": [0.25, 0.75], "gz": "inverted", "turrets": 2},
	"EX03": {"num": 23, "tier": "extreme", "name": "EX03 — Gravity Shear", "corridor_min_x": -1550.0, "corridor_max_x": 1550.0, "corridor_max_y": 1010.0, "max_ticks": 10400, "g": 1.75, "wind": WindModel.MODE_LOCALIZED, "pad_w": 120.0, "pad_angle": 270.0, "pad_backing": true, "launch": true, "spawn_profile": "launch_pad", "terrain_style": "canyon", "terrain_amp": 180.0, "structure_archetype": "walled_canyon", "safe_vx": 2.6, "safe_vy": 4.0, "safe_ang": 11.0, "ridges": 3, "doors": 1, "obs": 2, "gate_fracs": [0.26, 0.74], "gz": "dual_high_side", "turrets": 2},
	"EX04": {"num": 24, "tier": "extreme", "name": "EX04 — Vault Breach", "corridor_min_x": -1600.0, "corridor_max_x": 1600.0, "corridor_max_y": 1025.0, "max_ticks": 10600, "g": 1.85, "wind": WindModel.MODE_LOCALIZED, "pad_w": 120.0, "pad_angle": 180.0, "pad_backing": true, "launch": true, "spawn_profile": "launch_pad", "terrain_style": "alpine", "terrain_amp": 180.0, "structure_archetype": "enclosed_vault", "safe_vx": 2.6, "safe_vy": 4.0, "safe_ang": 11.0, "ridges": 3, "doors": 2, "obs": 2, "gate_fracs": [0.24, 0.76], "gz": "dual_side_inv", "turrets": 2},
	"EX05": {"num": 25, "tier": "extreme", "name": "EX05 — Apex Reckoning", "corridor_min_x": -1650.0, "corridor_max_x": 1650.0, "corridor_max_y": 1040.0, "max_ticks": 10800, "g": 1.95, "wind": WindModel.MODE_LOCALIZED, "pad_w": 120.0, "pad_angle": 270.0, "pad_backing": true, "launch": true, "spawn_profile": "launch_pad", "terrain_style": "alpine", "terrain_amp": 185.0, "structure_archetype": "enclosed_vault", "safe_vx": 2.6, "safe_vy": 4.0, "safe_ang": 11.0, "ridges": 3, "doors": 2, "obs": 2, "gate_fracs": [0.28, 0.72], "gz": "triple", "turrets": 3},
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


static func _get_corridor_from_spec(spec: Dictionary) -> Dictionary:
	var min_x: float = float(spec.get("corridor_min_x", CORRIDOR_MIN_X))
	var max_x: float = float(spec.get("corridor_max_x", CORRIDOR_MAX_X))
	var min_y: float = float(spec.get("corridor_min_y", CORRIDOR_MIN_Y))
	var max_y: float = float(spec.get("corridor_max_y", CORRIDOR_MAX_Y))
	return {
		"min_x": min_x,
		"max_x": maxf(min_x + 800.0, max_x),
		"min_y": min_y,
		"max_y": maxf(min_y + 500.0, max_y),
	}


static func build_level(level_id: String, run_seed: int, rng: RandomNumberGenerator) -> Dictionary:
	var canonical: String = resolve_v2_level_id(level_id)
	if canonical.is_empty():
		return {}

	var spec: Dictionary = LEVEL_SPECS[canonical]
	var corridor: Dictionary = _get_corridor_from_spec(spec)
	var c_min_x: float = float(corridor["min_x"])
	var c_max_x: float = float(corridor["max_x"])
	var c_min_y: float = float(corridor["min_y"])
	var c_max_y: float = float(corridor["max_y"])
	var c_span_x: float = c_max_x - c_min_x

	var pad_angle: float = float(spec["pad_angle"])
	var pad_width: float = float(spec["pad_w"])
	var starts_on_launch: bool = bool(spec["launch"])
	var gravity_g: float = float(spec["g"])
	var gravity: float = gravity_g * GRAVITY_1G
	var wind_mode: String = str(spec["wind"])
	var tier: String = str(spec["tier"])
	var spawn_profile: String = str(spec.get("spawn_profile", "standard"))
	var wall_inward: float = maxf(280.0, float(spec.get("wall_inward_margin", 355.0)))

	var pad_x: float = 0.0
	var pad_y: float = 0.0
	var spawn_pos := Vector2.ZERO
	var launch_pad_x: float = 0.0
	var launch_pad_y: float = 0.0
	var launch_pad_width: float = 128.0

	if is_equal_approx(pad_angle, 90.0):
		# Left-wall pad (normal +X): start on right side, fly left and align to +90 deg
		var left_wall_min_x: float = c_min_x + wall_inward
		var left_wall_max_x: float = minf(c_min_x + wall_inward + 70.0, -180.0)
		pad_x = snappedf(rng.randf_range(left_wall_min_x, maxf(left_wall_min_x, left_wall_max_x)), 1.0)
		pad_y = snappedf(rng.randf_range(maxf(c_min_y + 390.0, 270.0), minf(c_max_y - 420.0, 440.0)), 1.0)
		if starts_on_launch:
			launch_pad_x = snappedf(rng.randf_range(c_max_x - 420.0, c_max_x - 300.0), 1.0)
			launch_pad_y = snappedf(rng.randf_range(25.0, 85.0), 1.0)
			spawn_pos = Vector2(launch_pad_x, launch_pad_y + LANDER_HALF_HEIGHT_REF)
		else:
			spawn_pos = Vector2(
				snappedf(rng.randf_range(c_max_x - 460.0, c_max_x - 300.0), 1.0),
				snappedf(rng.randf_range(460.0, minf(c_max_y - 220.0, 580.0)), 1.0)
			)
	elif is_equal_approx(pad_angle, 270.0):
		# Right-wall pad (normal -X): start on left side, fly right and align to -90/270 deg
		var right_wall_max_x: float = c_max_x - wall_inward
		var right_wall_min_x: float = maxf(c_max_x - wall_inward - 70.0, 180.0)
		pad_x = snappedf(rng.randf_range(minf(right_wall_min_x, right_wall_max_x), right_wall_max_x), 1.0)
		pad_y = snappedf(rng.randf_range(maxf(c_min_y + 390.0, 270.0), minf(c_max_y - 420.0, 440.0)), 1.0)
		if starts_on_launch:
			launch_pad_x = snappedf(rng.randf_range(c_min_x + 300.0, c_min_x + 420.0), 1.0)
			launch_pad_y = snappedf(rng.randf_range(25.0, 85.0), 1.0)
			spawn_pos = Vector2(launch_pad_x, launch_pad_y + LANDER_HALF_HEIGHT_REF)
		else:
			spawn_pos = Vector2(
				snappedf(rng.randf_range(c_min_x + 300.0, c_min_x + 460.0), 1.0),
				snappedf(rng.randf_range(460.0, minf(c_max_y - 220.0, 580.0)), 1.0)
			)
	elif is_equal_approx(pad_angle, 180.0):
		# Inverted ceiling pad (normal -Y): start left low, climb and invert to 180 deg
		pad_x = snappedf(rng.randf_range(c_max_x - 520.0, c_max_x - 320.0), 1.0)
		pad_y = snappedf(rng.randf_range(c_max_y - 210.0, c_max_y - 140.0), 1.0)
		if starts_on_launch:
			launch_pad_x = snappedf(rng.randf_range(c_min_x + 300.0, c_min_x + 420.0), 1.0)
			launch_pad_y = snappedf(rng.randf_range(25.0, 85.0), 1.0)
			spawn_pos = Vector2(launch_pad_x, launch_pad_y + LANDER_HALF_HEIGHT_REF)
		else:
			spawn_pos = Vector2(
				snappedf(rng.randf_range(c_min_x + 340.0, c_min_x + 480.0), 1.0),
				snappedf(rng.randf_range(280.0, 380.0), 1.0)
			)
	else:
		# Floor pad (0 deg)
		if starts_on_launch:
			launch_pad_x = snappedf(rng.randf_range(c_min_x + 280.0, c_min_x + 400.0), 1.0)
			launch_pad_y = snappedf(rng.randf_range(20.0, 90.0), 1.0)
			pad_x = snappedf(rng.randf_range(c_max_x - 440.0, c_max_x - 280.0), 1.0)
			pad_y = snappedf(rng.randf_range(25.0, 140.0), 1.0)
			spawn_pos = Vector2(launch_pad_x, launch_pad_y + LANDER_HALF_HEIGHT_REF)
		elif spawn_profile == "high_approach":
			# Elevated, wide off-axis aerial drop for meaningful manual flight & flare time
			var side: float = 1.0 if rng.randi_range(0, 1) == 1 else -1.0
			pad_x = snappedf(side * rng.randf_range(c_span_x * 0.22, c_span_x * 0.28), 1.0)
			pad_y = snappedf(rng.randf_range(-10.0, 35.0), 1.0)
			var horiz_sep: float = rng.randf_range(c_span_x * 0.46, c_span_x * 0.54)
			var spawn_x: float = clampf(pad_x - side * horiz_sep, c_min_x + 180.0, c_max_x - 180.0)
			var spawn_y: float = clampf(pad_y + rng.randf_range(520.0, 610.0), 520.0, c_max_y - 120.0)
			spawn_pos = Vector2(snappedf(spawn_x, 1.0), snappedf(spawn_y, 1.0))
		else:
			# Deliberate aerial drop spanning most of the corridor
			var side: float = 1.0 if rng.randi_range(0, 1) == 1 else -1.0
			pad_x = snappedf(side * rng.randf_range(c_span_x * 0.26, c_span_x * 0.33), 1.0)
			pad_y = snappedf(rng.randf_range(10.0, 105.0), 1.0)
			var horiz_sep: float = rng.randf_range(c_span_x * 0.56, c_span_x * 0.64)
			var spawn_x: float = clampf(pad_x - side * horiz_sep, c_min_x + 220.0, c_max_x - 220.0)
			var spawn_y: float = clampf(pad_y + rng.randf_range(420.0, 520.0), 420.0, c_max_y - 140.0)
			spawn_pos = Vector2(snappedf(spawn_x, 1.0), snappedf(spawn_y, 1.0))

	var terrain_bundle: Dictionary = _build_terrain(
		corridor,
		pad_x, pad_y, pad_width, pad_angle,
		starts_on_launch, launch_pad_x, launch_pad_y, launch_pad_width,
		int(spec["ridges"]),
		str(spec.get("terrain_style", "rolling")),
		float(spec.get("terrain_amp", -1.0)),
		rng
	)

	var mid_x: float = (spawn_pos.x + pad_x) * 0.5
	var span_x: float = pad_x - spawn_pos.x
	var obs_res: Dictionary = _build_obstacles_and_doors(
		canonical,
		spec,
		corridor,
		terrain_bundle["terrain_segments"],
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

	var struct_obs: Array[Dictionary] = _build_structural_archetype(
		canonical,
		spec,
		corridor,
		terrain_bundle["terrain_segments"],
		spawn_pos,
		pad_x,
		pad_y,
		pad_width,
		pad_angle,
		starts_on_launch,
		launch_pad_x,
		launch_pad_y,
		launch_pad_width,
		obs_res["obstacles"],
		obs_res["timed_doors"],
		rng
	)
	var all_obstacles: Array[Dictionary] = []
	for o in obs_res["obstacles"]:
		all_obstacles.append(o)
	for s_obs in struct_obs:
		all_obstacles.append(s_obs)

	var gravity_zones: Array[Dictionary] = _build_gravity_zones(
		str(spec["gz"]),
		corridor,
		spawn_pos,
		pad_x,
		pad_y,
		pad_width,
		pad_angle,
		mid_x,
		span_x,
		all_obstacles,
		obs_res["timed_doors"],
		rng
	)
	var turrets: Array[Dictionary] = _build_turrets(
		int(spec["turrets"]),
		tier,
		corridor,
		terrain_bundle["terrain_segments"],
		spawn_pos,
		pad_x,
		pad_y,
		pad_angle,
		all_obstacles,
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
			# Preserve clean calm staging space between takeoff wind and the nearest horizontal gate
			var h_gates: Array[Dictionary] = _extract_horizontal_gates(all_obstacles)
			if not h_gates.is_empty():
				wind_zone_radius = minf(wind_zone_radius, 200.0 if tier == "hard" else 195.0)
				var nearest_gate_dist: float = INF
				for g in h_gates:
					var g_cx: float = float(g["center_x"])
					var g_hw: float = float(g["half_width"])
					var gate_near_x: float = (g_cx - g_hw) if launch_pad_x < g_cx else (g_cx + g_hw)
					nearest_gate_dist = minf(nearest_gate_dist, absf(gate_near_x - launch_pad_x))
				var min_calm_gap: float = 280.0 if tier == "hard" else 150.0
				var max_takeoff_r: float = clampf(nearest_gate_dist - min_calm_gap, 135.0, 200.0)
				wind_zone_radius = minf(wind_zone_radius, snappedf(max_takeoff_r, 1.0))

		# Rule R3b: Prevent localized wind zones from stacking > 45 px onto gravity boxes inside corridors
		if not gravity_zones.is_empty():
			var wz_res: Dictionary = _separate_wind_and_gravity_zones(
				wind_zone,
				wind_zone_center_x,
				wind_zone_radius,
				gravity_zones,
				corridor,
				spawn_pos,
				pad_x,
				pad_width,
				pad_angle,
				obs_res["timed_doors"]
			)
			wind_zone_center_x = float(wz_res["wind_zone_center_x"])
			wind_zone_radius = float(wz_res["wind_zone_radius"])

	var default_ticks: int = MAX_TICKS
	if c_span_x > 2200.0:
		default_ticks = maxi(MAX_TICKS, int(round(float(MAX_TICKS) * (c_span_x / 1800.0))))
	var level_max_ticks: int = int(spec.get("max_ticks", default_ticks))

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
		"corridor": corridor,
		"max_ticks": level_max_ticks,
		"terrain_left": terrain_bundle["terrain_left"],
		"terrain_right": terrain_bundle["terrain_right"],
		"terrain_segments": terrain_bundle["terrain_segments"],
		"obstacles": all_obstacles,
		"obstacle_meta": obs_res["obstacle_meta"],
		"timed_doors": obs_res["timed_doors"],
		"gravity_zones": gravity_zones,
		"turrets": turrets,
		"gates": [],
	}
	if terrain_bundle.has("terrain_mid"):
		level["terrain_mid"] = terrain_bundle["terrain_mid"]
	return level


static func _extract_horizontal_gates(obstacles: Array) -> Array[Dictionary]:
	var horiz: Array[Dictionary] = []
	for obs in obstacles:
		if str(obs.get("gate_kind", "horizontal")) == "horizontal":
			horiz.append(obs)
	var gates: Array[Dictionary] = []
	for i in range(0, horiz.size(), 2):
		if i + 1 >= horiz.size():
			break
		var a: Dictionary = horiz[i]
		var b: Dictionary = horiz[i + 1]
		var lower: Dictionary = a if float(a["center_y"]) <= float(b["center_y"]) else b
		var upper: Dictionary = b if float(a["center_y"]) <= float(b["center_y"]) else a
		gates.append({
			"center_x": float(lower["center_x"]),
			"half_width": float(lower["width"]) * 0.5,
			"gap_bot": float(lower["center_y"]) + float(lower["height"]) * 0.5,
			"gap_top": float(upper["center_y"]) - float(upper["height"]) * 0.5,
		})
	gates.sort_custom(func(x: Dictionary, y: Dictionary) -> bool:
		return float(x["center_x"]) < float(y["center_x"])
	)
	return gates


static func _sample_segments_y(x: float, segments: Array, fallback_y: float) -> float:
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
	return fallback_y


static func _compute_terrain_point_y(
	base_y: float,
	ridge_amp: float,
	style: String,
	idx: int,
	count: int,
	rng: RandomNumberGenerator
) -> float:
	match style:
		"flat":
			return snappedf(base_y + rng.randf_range(-10.0, ridge_amp * 0.25), 1.0)
		"canyon":
			var edge_factor: float = absf((float(idx) / float(maxi(1, count - 1))) * 2.0 - 1.0)
			return snappedf(base_y + edge_factor * ridge_amp * 0.85 + rng.randf_range(-20.0, 25.0), 1.0)
		"mesa":
			var high_step: bool = (idx % 2 == 0)
			var step_h: float = ridge_amp * (0.85 if high_step else 0.15)
			return snappedf(base_y + step_h + rng.randf_range(-12.0, 12.0), 1.0)
		"alpine":
			var peak: float = ridge_amp * 1.25 if (idx % 2 == 0) else ridge_amp * 0.25
			return snappedf(base_y + peak + rng.randf_range(-18.0, 28.0), 1.0)
		_:
			return snappedf(base_y + rng.randf_range(-20.0, ridge_amp), 1.0)


static func _build_terrain(
	corridor: Dictionary,
	pad_x: float,
	pad_y: float,
	pad_width: float,
	pad_angle: float,
	starts_on_launch: bool,
	lp_x: float,
	lp_y: float,
	lp_w: float,
	ridge_count: int,
	terrain_style: String,
	terrain_amp_override: float,
	rng: RandomNumberGenerator
) -> Dictionary:
	var c_min_x: float = float(corridor["min_x"])
	var c_max_x: float = float(corridor["max_x"])
	var c_min_y: float = float(corridor["min_y"])
	var c_max_y: float = float(corridor["max_y"])
	var outer_l: float = c_min_x - 60.0
	var outer_r: float = c_max_x + 60.0
	var min_y_seen: float = 0.0
	var max_y_seen: float = 0.0
	var segments: Array = []
	var ridge_amp: float = terrain_amp_override if terrain_amp_override > 0.0 else (45.0 + float(ridge_count) * 32.0)
	var terr_floor_min: float = c_min_y + 20.0
	var terr_peak_cap: float = minf(c_max_y - 360.0, 290.0)
	var is_wall_pad: bool = is_equal_approx(pad_angle, 90.0) or is_equal_approx(pad_angle, 270.0)
	var wall_pad_floor_cap: float = (pad_y - pad_width * 0.5 - 90.0) if is_wall_pad else terr_peak_cap

	if not is_equal_approx(pad_angle, 0.0):
		# Wall or ceiling pad: high-relief floor terrain kept safely below elevated pads
		var floor_base: float = snappedf(rng.randf_range(-35.0, 25.0), 1.0)
		var dir_peak_cap: float = minf(terr_peak_cap, wall_pad_floor_cap if is_wall_pad else 240.0)
		if starts_on_launch:
			var lp_l: float = lp_x - lp_w * 0.5
			var lp_r: float = lp_x + lp_w * 0.5

			var t_left := PackedVector2Array()
			t_left.append(Vector2(outer_l, minf(240.0, dir_peak_cap + 60.0)))
			var left_span: float = (lp_l - 36.0) - (c_min_x + 40.0)
			if left_span > 180.0:
				var n_l: int = maxi(2, int(left_span / 240.0) + ridge_count)
				for idx in range(n_l):
					var f_l: float = float(idx + 1) / float(n_l + 1)
					var lx: float = snappedf(lerpf(c_min_x + 40.0, lp_l - 36.0, f_l), 1.0)
					if lx <= t_left[t_left.size() - 1].x + 12.0 or lx >= lp_l - 28.0:
						continue
					var ly_raw: float = _compute_terrain_point_y(floor_base, ridge_amp * 0.65, terrain_style, idx, n_l, rng)
					var ly: float = clampf(ly_raw, terr_floor_min, dir_peak_cap)
					if is_wall_pad and absf(lx - pad_x) < 120.0:
						ly = minf(ly, wall_pad_floor_cap)
					min_y_seen = minf(min_y_seen, ly)
					max_y_seen = maxf(max_y_seen, ly)
					t_left.append(Vector2(lx, ly))
			else:
				t_left.append(Vector2(lp_l - 60.0, clampf(lp_y + 40.0, terr_floor_min, dir_peak_cap)))
			t_left.append(Vector2(lp_l - 22.0, lp_y))
			t_left.append(Vector2(lp_l, lp_y))

			var t_right := PackedVector2Array()
			t_right.append(Vector2(lp_r, lp_y))
			t_right.append(Vector2(lp_r + 24.0, lp_y))
			var right_span: float = (c_max_x - 40.0) - (lp_r + 36.0)
			if right_span > 180.0:
				var n_r: int = maxi(2, int(right_span / 240.0) + ridge_count)
				for idx in range(n_r):
					var f_r: float = float(idx + 1) / float(n_r + 1)
					var rx: float = snappedf(lerpf(lp_r + 36.0, c_max_x - 40.0, f_r), 1.0)
					if rx <= t_right[t_right.size() - 1].x + 12.0 or rx >= outer_r - 32.0:
						continue
					var ry_raw: float = _compute_terrain_point_y(floor_base, ridge_amp * 0.65, terrain_style, idx, n_r, rng)
					var ry: float = clampf(ry_raw, terr_floor_min, dir_peak_cap)
					if is_wall_pad and absf(rx - pad_x) < 120.0:
						ry = minf(ry, wall_pad_floor_cap)
					min_y_seen = minf(min_y_seen, ry)
					max_y_seen = maxf(max_y_seen, ry)
					t_right.append(Vector2(rx, ry))
			t_right.append(Vector2(outer_r, minf(240.0, dir_peak_cap + 60.0)))

			segments = [t_left, t_right]
			return {
				"terrain_left": t_left,
				"terrain_right": t_right,
				"terrain_segments": segments,
				"elevation_span": maxf(ridge_amp, max_y_seen - min_y_seen),
			}

		var floor_poly := PackedVector2Array()
		floor_poly.append(Vector2(outer_l, minf(240.0, dir_peak_cap + 60.0)))
		var n_fl: int = maxi(5, ridge_count * 2 + 3)
		for idx in range(n_fl):
			var f_fl: float = float(idx + 1) / float(n_fl + 1)
			var fx: float = snappedf(lerpf(c_min_x + 40.0, c_max_x - 40.0, f_fl), 1.0)
			var fy_raw: float = _compute_terrain_point_y(floor_base, ridge_amp * 0.65, terrain_style, idx, n_fl, rng)
			var fy: float = clampf(fy_raw, terr_floor_min, dir_peak_cap)
			if is_wall_pad and absf(fx - pad_x) < 120.0:
				fy = minf(fy, wall_pad_floor_cap)
			min_y_seen = minf(min_y_seen, fy)
			max_y_seen = maxf(max_y_seen, fy)
			floor_poly.append(Vector2(fx, fy))
		floor_poly.append(Vector2(outer_r, minf(240.0, dir_peak_cap + 60.0)))
		return {
			"terrain_left": floor_poly,
			"terrain_right": PackedVector2Array(),
			"terrain_segments": [floor_poly],
			"elevation_span": maxf(ridge_amp, max_y_seen - min_y_seen),
		}

	var pad_l: float = pad_x - pad_width * 0.5
	var pad_r: float = pad_x + pad_width * 0.5

	if starts_on_launch:
		var lp_l: float = lp_x - lp_w * 0.5
		var lp_r: float = lp_x + lp_w * 0.5
		var t_left := PackedVector2Array([
			Vector2(outer_l, 300.0),
			Vector2(lp_l - 70.0, clampf(lp_y + 65.0, terr_floor_min, terr_peak_cap)),
			Vector2(lp_l - 24.0, lp_y),
			Vector2(lp_l, lp_y),
		])
		var n_mid: int = maxi(4, ridge_count * 2 + 2)
		var t_mid := PackedVector2Array()
		t_mid.append(Vector2(lp_r, lp_y))
		t_mid.append(Vector2(lp_r + 24.0, lp_y))
		var mid_base: float = minf(lp_y, pad_y)
		min_y_seen = mid_base
		max_y_seen = maxf(lp_y, pad_y)
		for m_idx in range(n_mid):
			var frac: float = float(m_idx + 1) / float(n_mid + 1)
			var mx: float = snappedf(lerpf(lp_r + 32.0, pad_l - 32.0, frac), 1.0)
			if mx <= t_mid[t_mid.size() - 1].x + 12.0 or mx >= pad_l - 28.0:
				continue
			var my: float = clampf(_compute_terrain_point_y(mid_base, ridge_amp * 0.85, terrain_style, m_idx, n_mid, rng), terr_floor_min, terr_peak_cap)
			min_y_seen = minf(min_y_seen, my)
			max_y_seen = maxf(max_y_seen, my)
			t_mid.append(Vector2(mx, my))
		t_mid.append(Vector2(pad_l - 24.0, pad_y))
		t_mid.append(Vector2(pad_l, pad_y))

		var t_right := PackedVector2Array([
			Vector2(pad_r, pad_y),
			Vector2(pad_r + 24.0, pad_y),
			Vector2(minf(c_max_x - 40.0, pad_r + 140.0), clampf(pad_y + 115.0, terr_floor_min, terr_peak_cap)),
			Vector2(outer_r, 310.0),
		])
		return {
			"terrain_left": t_left,
			"terrain_mid": t_mid,
			"terrain_right": t_right,
			"terrain_segments": [t_left, t_mid, t_right],
			"elevation_span": maxf(ridge_amp, max_y_seen - min_y_seen),
		}

	# Standard floor pad without launch pad
	var left_pts := PackedVector2Array()
	left_pts.append(Vector2(outer_l, 300.0))
	var left_span_start: float = c_min_x + 80.0
	var left_span_end: float = pad_l - 36.0
	var n_left: int = maxi(4, ridge_count * 2 + 2)
	for i in range(n_left):
		var frac: float = float(i) / float(n_left)
		var px: float = snappedf(lerpf(left_span_start, left_span_end, frac), 1.0)
		if px <= left_pts[left_pts.size() - 1].x + 12.0 or px >= pad_l - 28.0:
			continue
		var py: float = clampf(_compute_terrain_point_y(pad_y, ridge_amp, terrain_style, i, n_left, rng), terr_floor_min, terr_peak_cap)
		min_y_seen = minf(min_y_seen, py)
		max_y_seen = maxf(max_y_seen, py)
		left_pts.append(Vector2(px, py))
	left_pts.append(Vector2(pad_l - 24.0, pad_y))
	left_pts.append(Vector2(pad_l, pad_y))

	var right_pts := PackedVector2Array()
	right_pts.append(Vector2(pad_r, pad_y))
	right_pts.append(Vector2(pad_r + 24.0, pad_y))
	var right_span_start: float = pad_r + 48.0
	var right_span_end: float = c_max_x - 80.0
	var n_right: int = maxi(4, ridge_count * 2 + 2)
	for i in range(n_right):
		var frac: float = float(i + 1) / float(n_right + 1)
		var px: float = snappedf(lerpf(right_span_start, right_span_end, frac), 1.0)
		if px <= right_pts[right_pts.size() - 1].x + 12.0 or px >= outer_r - 40.0:
			continue
		var py: float = clampf(_compute_terrain_point_y(pad_y, ridge_amp, terrain_style, i, n_right, rng), terr_floor_min, terr_peak_cap)
		min_y_seen = minf(min_y_seen, py)
		max_y_seen = maxf(max_y_seen, py)
		right_pts.append(Vector2(px, py))
	right_pts.append(Vector2(outer_r, 300.0))

	return {
		"terrain_left": left_pts,
		"terrain_right": right_pts,
		"terrain_segments": [left_pts, right_pts],
		"elevation_span": maxf(40.0, max_y_seen - min_y_seen),
	}


static func _get_door_cycle_for_tier(tier: String, door_idx: int) -> Dictionary:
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
	spec: Dictionary,
	corridor: Dictionary,
	terrain_segments: Array,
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
	var c_min_x: float = float(corridor["min_x"])
	var c_max_x: float = float(corridor["max_x"])
	var c_min_y: float = float(corridor["min_y"])
	var c_max_y: float = float(corridor["max_y"])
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
		var mid_c: float = (c_min_x + c_max_x) * 0.5
		safe_lo = mid_c - 120.0
		safe_hi = mid_c + 120.0

	var spec_fracs: Array = spec.get("gate_fracs", [])
	var door_aperture_bonus: float = float(spec.get("door_aperture_bonus", 0.0))

	# General gate-X solver across any obs_count >= 1 enforcing R2b (>= 235 px sequential spacing)
	var gate_xs: Array[float] = []
	for i in range(obs_count):
		var frac: float = float(i + 1) / float(obs_count + 1)
		if i < spec_fracs.size():
			frac = clampf(float(spec_fracs[i]), 0.12, 0.88)
		elif obs_count >= 2:
			frac = lerpf(0.24, 0.76, float(i) / float(obs_count - 1))
		var ox: float = snappedf(lerpf(safe_lo, safe_hi, frac) + rng.randf_range(-24.0, 24.0), 1.0)
		ox = clampf(ox, safe_lo + 20.0, safe_hi - 20.0)
		gate_xs.append(ox)

	gate_xs.sort()
	if gate_xs.size() >= 2:
		var min_sep: float = 235.0
		for _pass in range(3):
			for k in range(gate_xs.size() - 1):
				var cur_sep: float = gate_xs[k + 1] - gate_xs[k]
				if cur_sep < min_sep:
					var needed: float = min_sep - cur_sep
					var push_r: float = minf(needed, (safe_hi - 20.0) - gate_xs[k + 1])
					gate_xs[k + 1] = snappedf(gate_xs[k + 1] + push_r, 1.0)
					var rem: float = needed - push_r
					if rem > 0.0:
						gate_xs[k] = snappedf(maxf(safe_lo + 20.0, gate_xs[k] - rem), 1.0)

	var best_corridor_min_y: float = 9999.0
	var best_corridor_max_y: float = -9999.0
	var first_obs_x: float = gate_xs[0] if not gate_xs.is_empty() else (safe_lo + safe_hi) * 0.5

	for i in range(obs_count):
		var ox: float = gate_xs[i]
		var ow: float = snappedf(rng.randf_range(34.0, 46.0), 1.0)
		var gap_range: Vector2 = _get_gap_height_range_for_tier(tier)
		var gap_h: float = snappedf(rng.randf_range(gap_range.x, gap_range.y), 1.0)
		var terr_at_ox: float = maxf(
			_sample_segments_y(ox, terrain_segments, c_min_y),
			maxf(
				_sample_segments_y(ox - ow * 0.5, terrain_segments, c_min_y),
				_sample_segments_y(ox + ow * 0.5, terrain_segments, c_min_y)
			)
		)
		var gap_bot_min: float = maxf(210.0, terr_at_ox + 34.0)
		var gap_bot_max: float = maxf(gap_bot_min + 20.0, minf(c_max_y - gap_h - 140.0, 380.0))
		var gap_bot: float = snappedf(rng.randf_range(gap_bot_min, gap_bot_max), 1.0)
		if i < door_count and door_aperture_bonus > 0.0:
			gap_bot = maxf(gap_bot_min, snappedf(gap_bot - door_aperture_bonus * 0.5, 1.0))
			gap_h = gap_h + door_aperture_bonus
		var gap_top: float = minf(c_max_y - 90.0, gap_bot + gap_h)
		gap_h = gap_top - gap_bot

		var lower_base: float = c_min_y
		var lower_h: float = maxf(40.0, gap_bot - lower_base)
		var upper_h: float = maxf(40.0, c_max_y - gap_top)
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

		if i < door_count:
			var door_cy: float = (gap_bot + gap_top) * 0.5
			if door_mode == "switch":
				var approach_sign: float = -1.0 if spawn_pos.x < ox else 1.0
				var max_spawn_clear_offset: float = maxf(130.0, absf(spawn_pos.x - ox) - 85.0)
				var switch_offset: float = minf(165.0, max_spawn_clear_offset)
				var trig_x: float = clampf(
					snappedf(ox + approach_sign * switch_offset, 1.0),
					c_min_x + 90.0,
					c_max_x - 90.0
				)
				var trig_terr_y: float = _sample_segments_y(trig_x, terrain_segments, c_min_y)
				var trig_y: float = clampf(snappedf(maxf(door_cy + 18.0, trig_terr_y + 85.0), 1.0), 160.0, c_max_y - 170.0)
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


static func _build_structural_archetype(
	level_id: String,
	spec: Dictionary,
	corridor: Dictionary,
	terrain_segments: Array,
	spawn_pos: Vector2,
	pad_x: float,
	pad_y: float,
	pad_width: float,
	pad_angle: float,
	starts_on_launch: bool,
	lp_x: float,
	lp_y: float,
	lp_w: float,
	existing_obstacles: Array,
	timed_doors: Array,
	rng: RandomNumberGenerator
) -> Array[Dictionary]:
	var struct_obs: Array[Dictionary] = []
	var c_min_x: float = float(corridor["min_x"])
	var c_max_x: float = float(corridor["max_x"])
	var c_min_y: float = float(corridor["min_y"])
	var c_max_y: float = float(corridor["max_y"])
	var archetype: String = str(spec.get("structure_archetype", "none"))
	var pad_backing: bool = bool(spec.get("pad_backing", false))

	# Structural backing block strictly behind directional wall/ceiling pads (-pad_normal side)
	if pad_backing and not is_equal_approx(pad_angle, 0.0):
		var back_depth: float = 48.0
		if is_equal_approx(pad_angle, 90.0):
			var back_r: float = pad_x - 2.0
			var back_l: float = maxf(c_min_x + 12.0, back_r - back_depth)
			var back_h: float = pad_width + 56.0
			if back_r - back_l >= 16.0:
				struct_obs.append({
					"id": "%s_pad_backing" % level_id.to_lower(),
					"gate_kind": "pad_structure",
					"center_x": snappedf((back_l + back_r) * 0.5, 1.0),
					"center_y": snappedf(pad_y, 1.0),
					"width": snappedf(back_r - back_l, 1.0),
					"height": snappedf(back_h, 1.0),
				})
		elif is_equal_approx(pad_angle, 270.0):
			var back_l: float = pad_x + 2.0
			var back_r: float = minf(c_max_x - 12.0, back_l + back_depth)
			var back_h: float = pad_width + 56.0
			if back_r - back_l >= 16.0:
				struct_obs.append({
					"id": "%s_pad_backing" % level_id.to_lower(),
					"gate_kind": "pad_structure",
					"center_x": snappedf((back_l + back_r) * 0.5, 1.0),
					"center_y": snappedf(pad_y, 1.0),
					"width": snappedf(back_r - back_l, 1.0),
					"height": snappedf(back_h, 1.0),
				})
		elif is_equal_approx(pad_angle, 180.0):
			var back_b: float = pad_y + 2.0
			var back_t: float = minf(c_max_y - 4.0, back_b + back_depth)
			var back_w: float = pad_width + 56.0
			if back_t - back_b >= 16.0:
				struct_obs.append({
					"id": "%s_pad_backing" % level_id.to_lower(),
					"gate_kind": "pad_structure",
					"center_x": snappedf(pad_x, 1.0),
					"center_y": snappedf((back_b + back_t) * 0.5, 1.0),
					"width": snappedf(back_w, 1.0),
					"height": snappedf(back_t - back_b, 1.0),
				})

	if archetype == "none":
		return struct_obs

	var lo_span: float = minf(spawn_pos.x, pad_x)
	var hi_span: float = maxf(spawn_pos.x, pad_x)
	var h_gates: Array[Dictionary] = _extract_horizontal_gates(existing_obstacles)
	var placed_roof_l: float = 0.0
	var placed_roof_r: float = 0.0
	var placed_roof_bot: float = c_max_y
	var has_placed_roof: bool = false

	# Cave roof overhang slab for cave_overhang or enclosed_vault archetypes
	if archetype == "cave_overhang" or archetype == "enclosed_vault":
		var roof_l: float = snappedf(lo_span + 190.0, 1.0)
		var roof_r: float = snappedf(hi_span - 190.0, 1.0)
		if starts_on_launch:
			if lp_x < pad_x:
				roof_l = maxf(roof_l, lp_x + lp_w * 0.5 + 100.0)
			else:
				roof_r = minf(roof_r, lp_x - lp_w * 0.5 - 100.0)
		if is_equal_approx(pad_angle, 180.0):
			if spawn_pos.x < pad_x:
				roof_r = minf(roof_r, pad_x - pad_width * 0.5 - 100.0)
			else:
				roof_l = maxf(roof_l, pad_x + pad_width * 0.5 + 100.0)
		elif is_equal_approx(pad_angle, 90.0):
			roof_l = maxf(roof_l, pad_x + 120.0)
		elif is_equal_approx(pad_angle, 270.0):
			roof_r = minf(roof_r, pad_x - 120.0)
		else:
			if spawn_pos.x < pad_x:
				roof_r = minf(roof_r, pad_x - pad_width * 0.5 - 95.0)
			else:
				roof_l = maxf(roof_l, pad_x + pad_width * 0.5 + 95.0)

		if roof_r - roof_l >= 180.0:
			var roof_cx: float = (roof_l + roof_r) * 0.5
			var max_terr_y: float = c_min_y
			var sample_steps: int = maxi(8, int(ceil((roof_r - roof_l) / 40.0)))
			for si in range(sample_steps + 1):
				var sx: float = lerpf(roof_l, roof_r, float(si) / float(sample_steps))
				max_terr_y = maxf(max_terr_y, _sample_segments_y(sx, terrain_segments, c_min_y))
			var min_roof_bot: float = max_terr_y + 205.0
			for g in h_gates:
				if float(g["center_x"]) >= roof_l - 40.0 and float(g["center_x"]) <= roof_r + 40.0:
					min_roof_bot = maxf(min_roof_bot, float(g["gap_top"]) + 16.0)
			for d in timed_doors:
				if str(d.get("mode", "timed")) == "switch":
					var tx: float = float(d.get("trigger_x", 0.0))
					var ty: float = float(d.get("trigger_y", 0.0))
					var tr: float = float(d.get("trigger_radius", 54.0))
					if tx + tr >= roof_l - 20.0 and tx - tr <= roof_r + 20.0:
						min_roof_bot = maxf(min_roof_bot, ty + tr + 40.0)
			var desired_bot: float = snappedf(maxf(min_roof_bot, c_max_y - rng.randf_range(125.0, 175.0)), 1.0)
			desired_bot = minf(desired_bot, c_max_y - 44.0)
			var roof_h: float = c_max_y - desired_bot
			if roof_h >= 40.0 and desired_bot - max_terr_y >= 175.0:
				placed_roof_l = roof_l
				placed_roof_r = roof_r
				placed_roof_bot = desired_bot
				has_placed_roof = true
				struct_obs.append({
					"id": "%s_cave_roof" % level_id.to_lower(),
					"gate_kind": "cave_roof",
					"center_x": snappedf(roof_cx, 1.0),
					"center_y": snappedf(desired_bot + roof_h * 0.5, 1.0),
					"width": snappedf(roof_r - roof_l, 1.0),
					"height": snappedf(roof_h, 1.0),
				})

	# Interior canyon wall / baffle for walled_canyon or enclosed_vault archetypes
	if archetype == "walled_canyon" or archetype == "enclosed_vault":
		var wall_w: float = 42.0
		var pad_l_chk: float = (pad_x - 24.0) if (is_equal_approx(pad_angle, 90.0) or is_equal_approx(pad_angle, 270.0)) else (pad_x - pad_width * 0.5)
		var pad_r_chk: float = (pad_x + 24.0) if (is_equal_approx(pad_angle, 90.0) or is_equal_approx(pad_angle, 270.0)) else (pad_x + pad_width * 0.5)
		var scan_lo: float = maxf(c_min_x + 160.0, lo_span + 170.0)
		var scan_hi: float = minf(c_max_x - 160.0, hi_span - 170.0)
		var ideal_x: float = snappedf(lerpf(scan_lo, scan_hi, 0.5) + rng.randf_range(-60.0, 60.0), 1.0)
		var best_wall_x: float = ideal_x
		var best_wall_dist: float = INF
		var wall_found: bool = false
		var w_samples: int = maxi(10, int(ceil((scan_hi - scan_lo) / 28.0)))
		for wi in range(w_samples + 1):
			var cand_x: float = snappedf(lerpf(scan_lo, scan_hi, float(wi) / float(w_samples)), 1.0)
			if cand_x + wall_w * 0.5 > pad_l_chk - 110.0 and cand_x - wall_w * 0.5 < pad_r_chk + 110.0:
				continue
			if starts_on_launch and cand_x + wall_w * 0.5 > lp_x - lp_w * 0.5 - 110.0 and cand_x - wall_w * 0.5 < lp_x + lp_w * 0.5 + 110.0:
				continue
			if absf(cand_x - spawn_pos.x) < 140.0:
				continue
			var ok_cand: bool = true
			for g in h_gates:
				if absf(cand_x - float(g["center_x"])) < float(g["half_width"]) + wall_w + 115.0:
					ok_cand = false
					break
			if not ok_cand:
				continue
			for d in timed_doors:
				if str(d.get("mode", "timed")) == "switch":
					if absf(cand_x - float(d.get("trigger_x", 0.0))) < float(d.get("trigger_radius", 54.0)) + wall_w + 60.0:
						ok_cand = false
						break
			if not ok_cand:
				continue
			var dist_ideal: float = absf(cand_x - ideal_x)
			if dist_ideal < best_wall_dist:
				best_wall_dist = dist_ideal
				best_wall_x = cand_x
				wall_found = true

		if wall_found:
			var terr_y: float = _sample_segments_y(best_wall_x, terrain_segments, c_min_y)
			var ceiling_ref: float = c_max_y
			if has_placed_roof and best_wall_x + wall_w * 0.5 >= placed_roof_l - 20.0 and best_wall_x - wall_w * 0.5 <= placed_roof_r + 20.0:
				ceiling_ref = placed_roof_bot
			var max_top: float = minf(c_max_y - 210.0, ceiling_ref - 190.0)
			var wall_top: float = snappedf(minf(max_top, maxf(terr_y + 130.0, terr_y + rng.randf_range(160.0, 230.0))), 1.0)
			var wall_h: float = wall_top - c_min_y
			if wall_h >= 80.0 and (c_max_y - wall_top) >= 180.0 and (ceiling_ref - wall_top) >= 175.0:
				struct_obs.append({
					"id": "%s_cave_wall" % level_id.to_lower(),
					"gate_kind": "cave_wall",
					"center_x": snappedf(best_wall_x, 1.0),
					"center_y": snappedf(c_min_y + wall_h * 0.5, 1.0),
					"width": wall_w,
					"height": snappedf(wall_h, 1.0),
				})

	return struct_obs


static func _build_gravity_zones(
	kind: String,
	corridor: Dictionary,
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

	var c_min_x: float = float(corridor["min_x"])
	var c_max_x: float = float(corridor["max_x"])
	var c_max_y: float = float(corridor["max_y"])
	var side_sign: float = 1.0 if rng.randi_range(0, 1) == 1 else -1.0
	var h_gates: Array[Dictionary] = _extract_horizontal_gates(obstacles)

	# Compute corridor-relative safe flight span excluding landing pad anti-slide pocket (R1c)
	var span_lo: float = maxf(c_min_x + 80.0, minf(spawn_pos.x, pad_x) + 80.0)
	var span_hi: float = minf(c_max_x - 80.0, maxf(spawn_pos.x, pad_x) - 80.0)
	if is_equal_approx(pad_angle, 90.0):
		span_lo = maxf(span_lo, pad_x + 205.0)
	elif is_equal_approx(pad_angle, 270.0):
		span_hi = minf(span_hi, pad_x - 205.0)
	elif is_equal_approx(pad_angle, 180.0):
		if spawn_pos.x < pad_x:
			span_hi = minf(span_hi, pad_x - pad_width * 0.5 - 70.0)
		else:
			span_lo = maxf(span_lo, pad_x + pad_width * 0.5 + 70.0)
	else:
		if spawn_pos.x < pad_x:
			span_hi = minf(span_hi, pad_x - pad_width * 0.5 - 85.0)
		else:
			span_lo = maxf(span_lo, pad_x + pad_width * 0.5 + 85.0)

	if span_hi <= span_lo + 140.0:
		var mid_c: float = (c_min_x + c_max_x) * 0.5
		span_lo = mid_c - 180.0
		span_hi = mid_c + 180.0

	var zone_specs: Array[Dictionary] = []
	match kind:
		"sideways":
			zone_specs.append({"id": "gz_sideways", "kind": "sideways", "min_y": 140.0, "max_y": minf(c_max_y - 220.0, 540.0), "gx": snappedf(side_sign * rng.randf_range(3.2, 4.4), 0.1), "gy": 0.0})
		"inverted":
			zone_specs.append({"id": "gz_inverted", "kind": "inverted", "min_y": 180.0, "max_y": minf(c_max_y - 220.0, 540.0), "gx": 0.0, "gy": snappedf(rng.randf_range(8.4, 10.2), 0.1)})
		"high_g":
			zone_specs.append({"id": "gz_high_g", "kind": "high_g", "min_y": 100.0, "max_y": minf(c_max_y - 240.0, 520.0), "gx": 0.0, "gy": snappedf(-rng.randf_range(3.5, 4.8), 0.1)})
		"dual_side_inv":
			zone_specs.append({"id": "gz_sideways", "kind": "sideways", "min_y": 160.0, "max_y": minf(c_max_y - 240.0, 520.0), "gx": snappedf(side_sign * 3.8, 0.1), "gy": 0.0})
			zone_specs.append({"id": "gz_inverted", "kind": "inverted", "min_y": 220.0, "max_y": minf(c_max_y - 180.0, 580.0), "gx": 0.0, "gy": 9.2})
		"dual_high_side":
			zone_specs.append({"id": "gz_high_g", "kind": "high_g", "min_y": 140.0, "max_y": minf(c_max_y - 240.0, 520.0), "gx": 0.0, "gy": -4.2})
			zone_specs.append({"id": "gz_sideways", "kind": "sideways", "min_y": 180.0, "max_y": minf(c_max_y - 200.0, 560.0), "gx": snappedf(side_sign * 4.0, 0.1), "gy": 0.0})
		"triple":
			zone_specs.append({"id": "gz_high_g", "kind": "high_g", "min_y": 140.0, "max_y": minf(c_max_y - 260.0, 500.0), "gx": 0.0, "gy": -4.0})
			zone_specs.append({"id": "gz_inverted", "kind": "inverted", "min_y": 240.0, "max_y": minf(c_max_y - 180.0, 600.0), "gx": 0.0, "gy": 9.8})
			zone_specs.append({"id": "gz_sideways", "kind": "sideways", "min_y": 160.0, "max_y": minf(c_max_y - 220.0, 540.0), "gx": snappedf(side_sign * 4.2, 0.1), "gy": 0.0})

	var n_zones: int = zone_specs.size()
	if n_zones == 1:
		var z0: Dictionary = zone_specs[0]
		var z_kind: String = str(z0["kind"])
		var half_w: float = 140.0
		var target_cx: float = clampf(mid_x + rng.randf_range(-40.0, 40.0), span_lo + half_w, span_hi - half_w)
		# If a timed door exists and zone is high_g/sideways, favor the exit side of the first gate to keep staging clear (R3a)
		if (z_kind == "high_g" or z_kind == "sideways") and not timed_doors.is_empty() and not h_gates.is_empty():
			var d0_x: float = float(h_gates[0]["center_x"])
			var app_left: bool = spawn_pos.x < d0_x
			var exit_min: float = (d0_x - 16.0) if app_left else (span_lo)
			var exit_max: float = (span_hi) if app_left else (d0_x + 16.0)
			if exit_max - exit_min >= 120.0:
				var w_fit: float = minf(260.0, exit_max - exit_min)
				z0["min_x"] = snappedf(exit_min if app_left else (exit_max - w_fit), 1.0)
				z0["max_x"] = snappedf(float(z0["min_x"]) + w_fit, 1.0)
			else:
				z0["min_x"] = snappedf(maxf(span_lo, target_cx - half_w), 1.0)
				z0["max_x"] = snappedf(minf(span_hi, target_cx + half_w), 1.0)
		else:
			z0["min_x"] = snappedf(maxf(span_lo, target_cx - half_w), 1.0)
			z0["max_x"] = snappedf(minf(span_hi, target_cx + half_w), 1.0)
		if float(z0["max_x"]) <= float(z0["min_x"]) + 80.0:
			z0["max_x"] = snappedf(float(z0["min_x"]) + 120.0, 1.0)
		zones.append(z0)
	else:
		# Segment 2+ gravity zones evenly across [span_lo, span_hi] with >= 36 px inter-zone buffer
		var gap_buf: float = 36.0
		var usable_w: float = maxf(float(n_zones) * 90.0, (span_hi - span_lo) - gap_buf * float(n_zones - 1))
		var slot_w: float = minf(240.0, usable_w / float(n_zones))
		var total_w: float = slot_w * float(n_zones) + gap_buf * float(n_zones - 1)
		var start_x: float = (span_lo + span_hi - total_w) * 0.5
		for idx in range(n_zones):
			var zs: Dictionary = zone_specs[idx]
			var bx0: float = snappedf(start_x + float(idx) * (slot_w + gap_buf), 1.0)
			var bx1: float = snappedf(bx0 + slot_w, 1.0)
			zs["min_x"] = bx0
			zs["max_x"] = bx1
			zones.append(zs)

	_sanitize_gravity_zones(zones, corridor, spawn_pos, pad_x, pad_width, pad_angle, timed_doors)
	return zones


static func _enforce_gz_pad_clearance(
	gz: Dictionary,
	corridor: Dictionary,
	spawn_pos: Vector2,
	pad_x: float,
	pad_width: float,
	pad_angle: float
) -> void:
	var c_min_x: float = float(corridor["min_x"])
	var c_max_x: float = float(corridor["max_x"])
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
			else:
				gmin = pad_hi
				gmax = maxf(gmax, gmin + min_w)
	gmin = clampf(gmin, c_min_x + 40.0, c_max_x - 100.0)
	gmax = clampf(maxf(gmin + 60.0, gmax), gmin + 60.0, c_max_x - 40.0)
	gz["min_x"] = snappedf(gmin, 1.0)
	gz["max_x"] = snappedf(gmax, 1.0)


static func _sanitize_gravity_zones(
	zones: Array[Dictionary],
	corridor: Dictionary,
	spawn_pos: Vector2,
	pad_x: float,
	pad_width: float,
	pad_angle: float,
	timed_doors: Array
) -> void:
	var c_min_x: float = float(corridor["min_x"])
	var c_max_x: float = float(corridor["max_x"])

	# Rule R1c: Keep every gravity zone clear of the landing pad's final stabilization pocket
	for gz in zones:
		_enforce_gz_pad_clearance(gz, corridor, spawn_pos, pad_x, pad_width, pad_angle)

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
				gz["min_x"] = snappedf(maxf(c_min_x + 40.0, gmin), 1.0)
				gz["max_x"] = snappedf(minf(c_max_x - 40.0, maxf(float(gz["min_x"]) + 60.0, gmax)), 1.0)
				_enforce_gz_pad_clearance(gz, corridor, spawn_pos, pad_x, pad_width, pad_angle)

	# Rule R3b: Keep multiple gravity zones disjoint with >= 24 px separation
	if zones.size() >= 2:
		zones.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return float(a["min_x"]) < float(b["min_x"])
		)
		for _p in range(2):
			for i in range(zones.size() - 1):
				var a: Dictionary = zones[i]
				var b: Dictionary = zones[i + 1]
				if float(b["min_x"]) < float(a["max_x"]) + 24.0:
					var split_x: float = (float(a["max_x"]) + float(b["min_x"])) * 0.5
					a["max_x"] = snappedf(maxf(float(a["min_x"]) + 60.0, split_x - 12.0), 1.0)
					b["min_x"] = snappedf(maxf(float(a["max_x"]) + 24.0, minf(float(b["max_x"]) - 60.0, split_x + 12.0)), 1.0)
					if float(b["max_x"]) < float(b["min_x"]) + 60.0:
						b["max_x"] = snappedf(minf(c_max_x - 40.0, float(b["min_x"]) + 60.0), 1.0)
		for gz in zones:
			_enforce_gz_pad_clearance(gz, corridor, spawn_pos, pad_x, pad_width, pad_angle)


static func _separate_wind_and_gravity_zones(
	wind_zone: String,
	wz_cx: float,
	wz_r: float,
	gravity_zones: Array[Dictionary],
	corridor: Dictionary,
	spawn_pos: Vector2,
	pad_x: float,
	pad_width: float,
	pad_angle: float,
	timed_doors: Array
) -> Dictionary:
	var c_min_x: float = float(corridor["min_x"])
	var c_max_x: float = float(corridor["max_x"])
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
						gz["max_x"] = snappedf(minf(c_max_x - 40.0, float(gz["min_x"]) + 70.0), 1.0)
			else:
				var target_r: float = snappedf(out_cx - (gmax - max_ov_allowed), 1.0)
				if target_r >= 90.0:
					out_r = minf(out_r, target_r)
				else:
					out_r = minf(out_r, 110.0)
					gz["max_x"] = snappedf(out_cx - out_r + max_ov_allowed, 1.0)
					if float(gz["min_x"]) > float(gz["max_x"]) - 70.0:
						gz["min_x"] = snappedf(maxf(c_min_x + 40.0, float(gz["max_x"]) - 70.0), 1.0)
		_sanitize_gravity_zones(gravity_zones, corridor, spawn_pos, pad_x, pad_width, pad_angle, timed_doors)
		return {"wind_zone_center_x": out_cx, "wind_zone_radius": maxf(70.0, out_r)}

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

	var has_overlap: bool = false
	for gz in gravity_zones:
		var ov: float = minf(float(gz["max_x"]), out_cx + out_r) - maxf(float(gz["min_x"]), out_cx - out_r)
		if ov > max_ov_allowed:
			has_overlap = true
			break

	if has_overlap:
		if approach_from_left:
			var rightmost_gz_max: float = -99999.0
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
					g_ref["min_x"] = snappedf(maxf(c_min_x + 40.0, new_min), 1.0)
					g_ref["max_x"] = snappedf(maxf(float(g_ref["min_x"]) + 65.0, new_max), 1.0)
					rightmost_gz_max = float(g_ref["max_x"])
				var lo_w: float = rightmost_gz_max - 36.0
				var hi_w: float = pad_bound
				out_r = snappedf(clampf((hi_w - lo_w) * 0.5, 60.0, 155.0), 1.0)
				out_cx = snappedf(hi_w - out_r, 1.0)
		else:
			var leftmost_gz_min: float = 99999.0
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
					g_ref["max_x"] = snappedf(minf(c_max_x - 40.0, new_max), 1.0)
					g_ref["min_x"] = snappedf(minf(float(g_ref["max_x"]) - 65.0, new_min), 1.0)
					leftmost_gz_min = float(g_ref["min_x"])
				var lo_w: float = pad_bound
				var hi_w: float = leftmost_gz_min + 36.0
				out_r = snappedf(clampf((hi_w - lo_w) * 0.5, 60.0, 155.0), 1.0)
				out_cx = snappedf(lo_w + out_r, 1.0)
		_sanitize_gravity_zones(gravity_zones, corridor, spawn_pos, pad_x, pad_width, pad_angle, timed_doors)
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

	return {"wind_zone_center_x": out_cx, "wind_zone_radius": out_r}


static func _turret_pos_valid(
	tx: float,
	ty: float,
	from_ceiling: bool,
	dock_pt: Vector2,
	cone_half_deg: float,
	corridor: Dictionary,
	terrain_segments: Array,
	spawn_pos: Vector2,
	pad_x: float,
	pad_y: float,
	pad_angle: float,
	h_gates: Array[Dictionary],
	all_obstacles: Array,
	placed_turrets: Array[Dictionary]
) -> bool:
	var c_min_x: float = float(corridor["min_x"])
	var c_max_x: float = float(corridor["max_x"])
	var c_min_y: float = float(corridor["min_y"])
	var c_max_y: float = float(corridor["max_y"])
	if tx <= c_min_x + 70.0 or tx >= c_max_x - 70.0 or ty <= c_min_y + 30.0 or ty >= c_max_y - 30.0:
		return false
	if Vector2(tx, ty).distance_to(spawn_pos) < 160.0:
		return false
	if is_equal_approx(pad_angle, 90.0) and tx < pad_x + 185.0:
		return false
	if is_equal_approx(pad_angle, 270.0) and tx > pad_x - 185.0:
		return false
	if Vector2(tx, ty).distance_to(Vector2(pad_x, pad_y)) < 180.0:
		return false
	# Rule R4b: Reject candidates whose firing cone intersects the pad docking point within projectile travel reach
	var d_dock: float = Vector2(tx, ty).distance_to(dock_pt)
	if d_dock <= 520.0:
		var to_d: Vector2 = dock_pt - Vector2(tx, ty)
		var ang_d: float = atan2(to_d.y, to_d.x)
		var ref_a: float = -PI * 0.5 if from_ceiling else PI * 0.5
		if absf(wrapf(ang_d - ref_a, -PI, PI)) <= deg_to_rad(cone_half_deg + 8.0):
			return false
	var terr_span_y: float = maxf(
		_sample_segments_y(tx, terrain_segments, c_min_y),
		maxf(
			_sample_segments_y(tx - 32.0, terrain_segments, c_min_y),
			_sample_segments_y(tx + 32.0, terrain_segments, c_min_y)
		)
	)
	if ty < terr_span_y + 20.0:
		return false
	for g in h_gates:
		if absf(tx - float(g["center_x"])) < (float(g["half_width"]) + 74.0):
			return false
	for pt in placed_turrets:
		if absf(tx - float(pt["pos_x"])) < 152.0:
			return false
	for obs in all_obstacles:
		var ox: float = float(obs["center_x"])
		var oy: float = float(obs["center_y"])
		var ohw: float = float(obs["width"]) * 0.5 + 16.0
		var ohh: float = float(obs["height"]) * 0.5 + 16.0
		if absf(tx - ox) <= ohw and absf(ty - oy) <= ohh:
			return false
	return true


static func _build_turrets(
	turret_count: int,
	tier: String,
	corridor: Dictionary,
	terrain_segments: Array,
	spawn_pos: Vector2,
	pad_x: float,
	pad_y: float,
	pad_angle: float,
	obstacles: Array,
	rng: RandomNumberGenerator
) -> Array[Dictionary]:
	var turrets: Array[Dictionary] = []
	if turret_count <= 0:
		return turrets

	var c_min_x: float = float(corridor["min_x"])
	var c_max_x: float = float(corridor["max_x"])
	var c_min_y: float = float(corridor["min_y"])
	var c_max_y: float = float(corridor["max_y"])
	var h_gates: Array[Dictionary] = _extract_horizontal_gates(obstacles)

	var lo_x: float = maxf(c_min_x + 120.0, minf(spawn_pos.x, pad_x) + 170.0)
	var hi_x: float = minf(c_max_x - 120.0, maxf(spawn_pos.x, pad_x) - 170.0)
	if is_equal_approx(pad_angle, 90.0):
		lo_x = maxf(lo_x, pad_x + 210.0)
	elif is_equal_approx(pad_angle, 270.0):
		hi_x = minf(hi_x, pad_x - 210.0)
	if hi_x <= lo_x + 120.0:
		lo_x = c_min_x + 140.0
		hi_x = c_max_x - 140.0

	var pad_normal: Vector2 = HazardSim.get_pad_normal(pad_angle)
	var dock_pt := Vector2(pad_x, pad_y) + pad_normal * 36.0
	var ceil_ty: float = c_max_y - 76.0
	var cone_half_deg: float = 48.0

	# Collect open horizontal bays across primary [lo_x, hi_x] and full corridor fallback
	var primary_bays: Array[Vector2] = _collect_turret_bays(lo_x, hi_x, h_gates)
	var full_bays: Array[Vector2] = _collect_turret_bays(c_min_x + 100.0, c_max_x - 100.0, h_gates)

	for i in range(turret_count):
		var frac: float = float(i + 1) / float(turret_count + 1)
		var ideal_tx: float = snappedf(lerpf(lo_x, hi_x, frac), 1.0)
		var pref_ceiling: bool = (i % 2 == 0)
		var from_ceiling: bool = pref_ceiling
		var chosen_tx: float = ideal_tx
		var chosen_ty: float = _resolve_turret_mount_y(ideal_tx, pref_ceiling, ceil_ty, c_min_y, terrain_segments, obstacles)
		var found: bool = false

		# Search order: (1) primary bays preferred mount, (2) primary bays alternate mount,
		# (3) full corridor bays preferred mount, (4) full corridor bays alternate mount.
		var search_passes: Array[Dictionary] = [
			{"bays": primary_bays, "ceil": pref_ceiling},
			{"bays": primary_bays, "ceil": not pref_ceiling},
			{"bays": full_bays, "ceil": pref_ceiling},
			{"bays": full_bays, "ceil": not pref_ceiling},
		]
		for sp in search_passes:
			if found:
				break
			var try_ceil: bool = bool(sp["ceil"])
			var best_dist: float = INF
			for bay in sp["bays"]:
				var b_lo: float = bay.x
				var b_hi: float = bay.y
				if b_hi < b_lo:
					continue
				var samples: int = maxi(4, int(ceil((b_hi - b_lo) / 16.0)) + 1)
				for s_idx in range(samples):
					var cand_x: float = snappedf(lerpf(b_lo, b_hi, float(s_idx) / float(maxi(1, samples - 1))), 1.0)
					var cand_y: float = _resolve_turret_mount_y(cand_x, try_ceil, ceil_ty, c_min_y, terrain_segments, obstacles)
					if _turret_pos_valid(cand_x, cand_y, try_ceil, dock_pt, cone_half_deg, corridor, terrain_segments, spawn_pos, pad_x, pad_y, pad_angle, h_gates, obstacles, turrets):
						var d_ideal: float = absf(cand_x - ideal_tx)
						if d_ideal < best_dist:
							best_dist = d_ideal
							chosen_tx = cand_x
							chosen_ty = cand_y
							from_ceiling = try_ceil
							found = true

		if not found:
			chosen_ty = _resolve_turret_mount_y(chosen_tx, from_ceiling, ceil_ty, c_min_y, terrain_segments, obstacles)

		var dir_x: float = snappedf(rng.randf_range(-0.22, 0.22), 0.05)
		var dir_y: float = -1.0 if from_ceiling else 1.0
		var dir := Vector2(dir_x, dir_y).normalized()
		var interval: int = maxi(120, 150 - i * 10)
		var delay: int = 35 + i * 25 + rng.randi_range(0, 20)
		var turn_rate_deg_s: float = 15.0 if tier == "extreme" else 12.0
		var engage_range: float = 460.0

		turrets.append({
			"id": "turret_%d" % (i + 1),
			"pos_x": chosen_tx,
			"pos_y": chosen_ty,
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


static func _collect_turret_bays(lo_x: float, hi_x: float, h_gates: Array[Dictionary]) -> Array[Vector2]:
	var bays: Array[Vector2] = []
	var cur_lo: float = lo_x
	for g in h_gates:
		var g_block_lo: float = float(g["center_x"]) - float(g["half_width"]) - 76.0
		var g_block_hi: float = float(g["center_x"]) + float(g["half_width"]) + 76.0
		if g_block_lo > cur_lo:
			bays.append(Vector2(cur_lo, minf(hi_x, g_block_lo)))
		cur_lo = maxf(cur_lo, g_block_hi)
	if cur_lo < hi_x:
		bays.append(Vector2(cur_lo, hi_x))
	return bays


static func _resolve_turret_mount_y(
	tx: float,
	from_ceiling: bool,
	ceil_ty: float,
	c_min_y: float,
	terrain_segments: Array,
	obstacles: Array
) -> float:
	if from_ceiling:
		var y_out: float = ceil_ty
		for obs in obstacles:
			if str(obs.get("gate_kind", "")) == "cave_roof":
				var ox: float = float(obs["center_x"])
				var ohw: float = float(obs["width"]) * 0.5 + 32.0
				if absf(tx - ox) <= ohw:
					var roof_bot: float = float(obs["center_y"]) - float(obs["height"]) * 0.5
					y_out = minf(y_out, snappedf(roof_bot - 26.0, 1.0))
		return y_out
	var terr_y: float = maxf(
		_sample_segments_y(tx, terrain_segments, c_min_y),
		maxf(
			_sample_segments_y(tx - 32.0, terrain_segments, c_min_y),
			_sample_segments_y(tx + 32.0, terrain_segments, c_min_y)
		)
	)
	return snappedf(maxf(c_min_y + 32.0, terr_y + 28.0), 1.0)
