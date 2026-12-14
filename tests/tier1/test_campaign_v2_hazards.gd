extends RefCounted

const CapabilityCatalog = preload("res://core/progression/capability_catalog.gd")
const HazardSim = preload("res://core/sim/hazard_simulation.gd")
const LevelBase = preload("res://scenes/levels/level_base.gd")
const LevelDefinitions = preload("res://core/sim/level_definitions.gd")
const ScoreVerifier = preload("res://core/sim/score_verifier.gd")
const Scoring = preload("res://core/sim/scoring.gd")
const SimState = preload("res://core/sim/simulation_state.gd")

var _failures: Array[String] = []
var _tests_run: int = 0


func run_all() -> Dictionary:
	_failures.clear()
	_tests_run = 0

	_run_test("all_25_levels_load_invariants_and_e01_high_offset_spawn", Callable(self, "_test_all_25_levels_load_invariants_and_e01_high_offset_spawn"))
	_run_test("timed_blast_doors_tick_determinism_collision_and_sensor", Callable(self, "_test_timed_blast_doors_tick_determinism_collision_and_sensor"))
	_run_test("global_door_pacing_and_m02_switch_trigger_gate", Callable(self, "_test_global_door_pacing_and_m02_switch_trigger_gate"))
	_run_test("medium_tier_layout_spacing_apertures_and_switch_tether", Callable(self, "_test_medium_tier_layout_spacing_apertures_and_switch_tether"))
	_run_test("hard_tier_wall_margins_wind_shelter_and_rotated_hover_authority", Callable(self, "_test_hard_tier_wall_margins_wind_shelter_and_rotated_hover_authority"))
	_run_test("extra_hard_tier_xh04_staging_and_xh05_wall_pad_clearance", Callable(self, "_test_extra_hard_tier_xh04_staging_and_xh05_wall_pad_clearance"))
	_run_test("extreme_tier_touchdown_clearance_multi_hazard_and_ex05_fuel", Callable(self, "_test_extreme_tier_touchdown_clearance_multi_hazard_and_ex05_fuel"))
	_run_test("threat_radar_collision_priority_and_turret_sector_scoping", Callable(self, "_test_threat_radar_collision_priority_and_turret_sector_scoping"))
	_run_test("door_switch_telemetry_threat_radar_and_edge_cases", Callable(self, "_test_door_switch_telemetry_threat_radar_and_edge_cases"))
	_run_test("all_25_levels_design_ruleset_negative_paths_and_replay_parity", Callable(self, "_test_all_25_levels_design_ruleset_negative_paths_and_replay_parity"))
	_run_test("gravity_zones_physics_and_wind_grav_probe_sensor", Callable(self, "_test_gravity_zones_physics_and_wind_grav_probe_sensor"))
	_run_test("directional_landing_pads_90_180_270_orientation_and_sensors", Callable(self, "_test_directional_landing_pads_90_180_270_orientation_and_sensors"))
	_run_test("auto_turrets_tick_cadence_threat_radar_and_damage", Callable(self, "_test_auto_turrets_tick_cadence_threat_radar_and_damage"))
	_run_test("slow_deterministic_turret_tracking", Callable(self, "_test_slow_deterministic_turret_tracking"))
	_run_test("v2_campaign_seed_tick_determinism_and_verifier_parity", Callable(self, "_test_v2_campaign_seed_tick_determinism_and_verifier_parity"))
	_run_test("cave_sensor_pad_docking_and_projectile_wall_block_order", Callable(self, "_test_cave_sensor_pad_docking_and_projectile_wall_block_order"))

	return {
		"tests_run": _tests_run,
		"failures": _failures.duplicate(),
	}


func _run_test(name: String, fn: Callable) -> void:
	_tests_run += 1
	var before: int = _failures.size()
	fn.call()
	if _failures.size() == before:
		print("[TIER1][V2_LVL] PASS: " + name)
	else:
		printerr("[TIER1][V2_LVL] FAIL: " + name)


func _assert_true(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)


func _assert_eq(actual: Variant, expected: Variant, msg: String) -> void:
	if actual != expected:
		_failures.append("%s: expected '%s', got '%s'" % [msg, str(expected), str(actual)])


func _assert_near(actual: float, expected: float, tol: float, msg: String) -> void:
	if absf(actual - expected) > tol:
		_failures.append("%s: expected %.4f +/- %.4f, got %.4f" % [msg, expected, tol, actual])


func _test_all_25_levels_load_invariants_and_e01_high_offset_spawn() -> void:
	# Arrange
	var ids: PackedStringArray = LevelDefinitions.get_v2_level_ids()
	_assert_eq(ids.size(), 25, "v2 campaign must define exactly 25 levels")

	var v1_l1: Dictionary = LevelDefinitions.get_level("calibration", 1001)
	var v1_dx: float = absf(float(v1_l1["pad_x"]) - (v1_l1["spawn_pos"] as Vector2).x)
	var v1_dy: float = (v1_l1["spawn_pos"] as Vector2).y - float(v1_l1["pad_y"])

	# Act & Assert: All 25 levels pass R1-R5 invariants across default and 9 randomized seeds
	var launch_count: int = 0
	var aerial_ids: Array[String] = []
	for lid in ids:
		_assert_true(LevelDefinitions.is_v2_level(lid), "%s should be recognized as v2 level" % lid)
		_assert_eq(LevelDefinitions.resolve_level_id(lid.to_lower()), lid, "Case-insensitive resolution for %s" % lid)
		for test_seed in [-1, 1, 2, 7, 13, 21, 42, 77, 99, 137]:
			var lvl: Dictionary = LevelDefinitions.get_level(lid, test_seed)
			var inv: Dictionary = LevelDefinitions.validate_level_invariants(lvl)
			_assert_true(bool(inv["ok"]), "%s seed=%d invariant failure: %s" % [lid, test_seed, str(inv["errors"])])
			var f_init: float = float(lvl.get("initial_fuel", 0.0))
			_assert_true(
				f_init >= LevelDefinitions.MIN_INITIAL_FUEL and f_init <= LevelDefinitions.MAX_INITIAL_FUEL_V2,
				"%s seed=%d initial_fuel=%.1f must stay in [%.1f..%.1f]" % [lid, test_seed, f_init, LevelDefinitions.MIN_INITIAL_FUEL, LevelDefinitions.MAX_INITIAL_FUEL_V2]
			)
		var def_lvl: Dictionary = LevelDefinitions.get_level(lid, -1)
		if bool(def_lvl.get("starts_on_launch_pad", false)):
			launch_count += 1
		else:
			aerial_ids.append(lid)
		var p_ang: float = float(def_lvl.get("pad_angle_deg", 0.0))
		if not is_equal_approx(p_ang, 0.0):
			var has_backing: bool = false
			for obs in def_lvl.get("obstacles", []):
				if str(obs.get("gate_kind", "")) == "pad_structure":
					has_backing = true
					break
			_assert_true(has_backing, "%s directional pad (%.0f deg) must include pad_structure backing" % [lid, p_ang])

	# Launch-pad majority contract: 21 launch pads, 4 deliberate aerial drops (E01, E03, H01, XH01)
	_assert_eq(launch_count, 21, "v2 campaign must use launch-pad starts on 21 of 25 levels")
	_assert_eq(aerial_ids, ["E01", "E03", "H01", "XH01"], "Only E01, E03, H01, and XH01 may use aerial drop starts")

	# E01 starts higher and further off-axis than v1 calibration; Easy horizontal spans grow E01 -> E05
	var e01: Dictionary = LevelDefinitions.get_level("E01", -1)
	var e01_dx: float = absf(float(e01["pad_x"]) - (e01["spawn_pos"] as Vector2).x)
	var e01_dy: float = (e01["spawn_pos"] as Vector2).y - float(e01["pad_y"])
	_assert_true(e01_dy > v1_dy + 100.0, "E01 spawn altitude delta (%.1f) must be substantially higher than v1 L1 (%.1f)" % [e01_dy, v1_dy])
	_assert_true(e01_dx > v1_dx + 80.0, "E01 spawn horizontal offset (%.1f) must be further off-axis than v1 L1 (%.1f)" % [e01_dx, v1_dx])
	var prev_easy_w: float = 0.0
	for easy_id in ["E01", "E02", "E03", "E04", "E05"]:
		var el: Dictionary = LevelDefinitions.get_level(easy_id, -1)
		var ec: Dictionary = el["corridor"]
		var ew: float = float(ec["max_x"]) - float(ec["min_x"])
		_assert_true(ew > prev_easy_w, "%s corridor width (%.0f) must grow beyond previous Easy level (%.0f)" % [easy_id, ew, prev_easy_w])
		prev_easy_w = ew
		if easy_id != "E01":
			var edx: float = absf(float(el["pad_x"]) - (el["spawn_pos"] as Vector2).x)
			_assert_true(edx > e01_dx, "%s horizontal run (%.0f) must exceed E01 (%.0f)" % [easy_id, edx, e01_dx])

	# Data-driven contract: zero hardcoded level_id/canonical equality branches in campaign_levels_v2.gd
	var gen_src: String = FileAccess.get_file_as_string("res://core/sim/campaign_levels_v2.gd")
	var re_hack := RegEx.new()
	re_hack.compile("(level_id|canonical)\\s*==")
	_assert_true(re_hack.search(gen_src) == null, "campaign_levels_v2.gd must contain zero hardcoded level_id/canonical branches")

	# Tier feature & cave archetype checks
	_assert_true(_has_obstacle_kind(LevelDefinitions.get_level("E04", -1), "cave_roof"), "E04 must generate cave_roof overhang")
	_assert_true(_has_obstacle_kind(LevelDefinitions.get_level("E05", -1), "cave_wall"), "E05 must generate cave_wall canyon baffle")
	_assert_true(LevelDefinitions.get_level("M02", 202)["timed_doors"].size() >= 1, "M02 must have switch blast door")
	_assert_true(_has_obstacle_kind(LevelDefinitions.get_level("M05", -1), "cave_roof") and _has_obstacle_kind(LevelDefinitions.get_level("M05", -1), "cave_wall"), "M05 enclosed_vault must generate both cave_roof and cave_wall")
	_assert_near(float(LevelDefinitions.get_level("H01", 301)["pad_angle_deg"]), 90.0, 1e-4, "H01 must use 90 deg left-wall pad")
	_assert_near(float(LevelDefinitions.get_level("H02", 302)["pad_angle_deg"]), 270.0, 1e-4, "H02 must use 270 deg right-wall pad")
	_assert_near(float(LevelDefinitions.get_level("H03", 303)["pad_angle_deg"]), 180.0, 1e-4, "H03 must use 180 deg ceiling pad")
	_assert_true(LevelDefinitions.get_level("XH01", 401)["gravity_zones"].size() >= 1, "XH01 must have gravity zone")
	_assert_true(LevelDefinitions.get_level("XH03", 403)["turrets"].size() >= 1, "XH03 must have auto-turret")
	var ex05: Dictionary = LevelDefinitions.get_level("EX05", 505)
	_assert_true(ex05["timed_doors"].size() >= 2 and ex05["gravity_zones"].size() >= 3 and ex05["turrets"].size() >= 3, "EX05 must combine doors, gravity zones, and turrets")


func _has_obstacle_kind(lvl: Dictionary, target_kind: String) -> bool:
	for obs in lvl.get("obstacles", []):
		if str(obs.get("gate_kind", "horizontal")) == target_kind:
			return true
	return false


func _get_horizontal_gate_pillars(lvl: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for obs in lvl.get("obstacles", []):
		if str(obs.get("gate_kind", "horizontal")) == "horizontal":
			out.append(obs)
	return out


func _test_timed_blast_doors_tick_determinism_collision_and_sensor() -> void:
	# Arrange
	var door: Dictionary = {
		"id": "test_door",
		"center_x": 0.0,
		"center_y": 300.0,
		"width": 28.0,
		"height": 180.0,
		"period_ticks": 120,
		"open_start_tick": 0,
		"open_duration_ticks": 60,
		"phase_offset_ticks": 0,
	}

	# Act & Assert: Pure tick cycle timing
	var t0: Dictionary = HazardSim.evaluate_door_at_tick(door, 0)
	var t59: Dictionary = HazardSim.evaluate_door_at_tick(door, 59)
	var t60: Dictionary = HazardSim.evaluate_door_at_tick(door, 60)
	var t119: Dictionary = HazardSim.evaluate_door_at_tick(door, 119)
	var t120: Dictionary = HazardSim.evaluate_door_at_tick(door, 120)
	_assert_true(bool(t0["is_open"]), "Door must be open at tick 0")
	_assert_eq(int(t0["ticks_to_toggle"]), 60, "Ticks to close at tick 0 should be 60")
	_assert_true(bool(t59["is_open"]) and int(t59["ticks_to_toggle"]) == 1, "Tick 59 should be open with 1 tick until close")
	_assert_true(not bool(t60["is_open"]) and int(t60["ticks_to_toggle"]) == 60, "Tick 60 should be closed with 60 ticks until open")
	_assert_true(not bool(t119["is_open"]) and int(t119["ticks_to_toggle"]) == 1, "Tick 119 should be closed with 1 tick until open")
	_assert_true(bool(t120["is_open"]), "Tick 120 should wrap cleanly back to open")

	# Sensor & raycast behavior in SimState on M04 (timed blast door)
	var sim = SimState.new()
	var sres: Dictionary = sim.start("M04", 204, "")
	_assert_true(bool(sres["ok"]), "M04 should start cleanly")
	var m04_door: Dictionary = sim.level["timed_doors"][0]
	var door_cx: float = float(m04_door["center_x"])
	var door_cy: float = float(m04_door["center_y"])

	# Position lander 80 units left of door aperture looking right
	sim.godot_pos = SimState.aero_to_godot_pos(Vector2(door_cx - 80.0, door_cy))
	sim.godot_vel = Vector2.ZERO
	var period: int = int(m04_door["period_ticks"])
	var found_open: bool = false
	var found_closed: bool = false
	var lidar_when_open: float = 0.0
	var lidar_when_closed: float = 1000.0
	for t in range(period):
		sim.tick = t
		var tel: Dictionary = sim._sample_telemetry()
		if float(tel["door_open"]) > 0.5 and not found_open:
			found_open = true
			lidar_when_open = float(tel["lidar_right"])
			_assert_near(float(tel["door_period"]), float(period), 1e-4, "door_period telemetry must report active door period")
		elif float(tel["door_open"]) < 0.5 and not found_closed:
			found_closed = true
			lidar_when_closed = float(tel["lidar_right"])
		if found_open and found_closed:
			break
	_assert_true(found_open and found_closed, "M04 timed door must cycle between open and closed states")
	_assert_true(lidar_when_closed < 80.0, "Closed timed door must block lidar_right (got %.1f)" % lidar_when_closed)
	_assert_true(lidar_when_open > lidar_when_closed + 40.0, "Open timed door must clear lidar_right (open=%.1f vs closed=%.1f)" % [lidar_when_open, lidar_when_closed])


func _test_global_door_pacing_and_m02_switch_trigger_gate() -> void:
	# Arrange & Assert 1: M02 uses a switch-activated gate that starts closed and latches open on trigger contact
	var sim = SimState.new()
	_assert_true(bool(sim.start("M02", 202, "")["ok"]), "M02 should start cleanly")
	var sw_door: Dictionary = sim.level["timed_doors"][0]
	_assert_eq(str(sw_door.get("mode", "")), "switch", "M02 early gate must be switch-activated")

	var door_cx: float = float(sw_door["center_x"])
	var door_cy: float = float(sw_door["center_y"])
	var trig_x: float = float(sw_door["trigger_x"])
	var trig_y: float = float(sw_door["trigger_y"])

	# Position craft in front of gate (away from trigger) -> door is closed and blocks lidar
	var look_dir: float = -1.0 if trig_x < door_cx else 1.0
	sim.godot_pos = SimState.aero_to_godot_pos(Vector2(door_cx + look_dir * 70.0, door_cy))
	sim.godot_vel = Vector2.ZERO
	var tel_before: Dictionary = sim._sample_telemetry()
	var lidar_key: String = "lidar_right" if look_dir < 0.0 else "lidar_left"
	_assert_near(float(tel_before["door_open"]), 0.0, 1e-4, "M02 switch door starts closed before trigger")
	_assert_true(float(tel_before[lidar_key]) < 75.0, "Closed M02 switch door must block lidar toward gate")

	# Fly into the switch trigger zone -> door deterministically latches open
	sim.godot_pos = SimState.aero_to_godot_pos(Vector2(trig_x, trig_y))
	sim.godot_vel = Vector2.ZERO
	sim.step_with_command({"up": 0.0, "down": 0.0, "left": 0.0, "right": 0.0, "cw": 0.0, "ccw": 0.0})
	sim.godot_pos = SimState.aero_to_godot_pos(Vector2(door_cx + look_dir * 70.0, door_cy))
	var tel_after: Dictionary = sim._sample_telemetry()
	_assert_near(float(tel_after["door_open"]), 1.0, 1e-4, "M02 switch door must latch open after entering trigger zone")
	_assert_true(float(tel_after[lidar_key]) > float(tel_before[lidar_key]) + 40.0, "Opened M02 switch door must clear lidar path")

	# Assert 2: Global timed-door open windows scale generously by tier (Medium > Hard > Extra Hard > Extreme >= 130t)
	var min_open_by_tier: Dictionary = {
		"medium": 255,
		"hard": 195,
		"extra_hard": 155,
		"extreme": 130,
	}
	for lid in LevelDefinitions.get_v2_level_ids():
		var lvl: Dictionary = LevelDefinitions.get_level(lid, -1)
		var tier: String = str(lvl.get("tier", ""))
		for d in lvl.get("timed_doors", []):
			if str(d.get("mode", "timed")) != "timed":
				continue
			var open_dur: int = int(d["open_duration_ticks"])
			var req_min: int = int(min_open_by_tier.get(tier, 130))
			_assert_true(open_dur >= req_min, "%s (%s) timed door open_duration_ticks=%d must be >= %d" % [lid, tier, open_dur, req_min])


func _test_gravity_zones_physics_and_wind_grav_probe_sensor() -> void:
	# Arrange: Sideways gravity zone on XH01
	var sim_side = SimState.new()
	_assert_true(bool(sim_side.start("XH01", 401, "")["ok"]), "XH01 should start")
	var gz_side: Dictionary = sim_side.level["gravity_zones"][0]
	var z_cx: float = (float(gz_side["min_x"]) + float(gz_side["max_x"])) * 0.5
	var z_cy: float = (float(gz_side["min_y"]) + float(gz_side["max_y"])) * 0.5
	var expected_gx: float = float(gz_side["gx"])
	sim_side.godot_pos = SimState.aero_to_godot_pos(Vector2(z_cx, z_cy))
	sim_side.godot_vel = Vector2.ZERO
	sim_side.wind_model.configure("calm", 401, "XH01", {})

	# Act
	var tel_in: Dictionary = sim_side._sample_telemetry()
	for _i in range(30):
		sim_side.step_with_command({"up": 0.0, "left": 0.0, "right": 0.0, "cw": 0.0, "ccw": 0.0})
	var vel_after: Vector2 = SimState.godot_to_aero_vel(sim_side.godot_vel)

	# Assert
	_assert_near(float(tel_in["grav_x"]), expected_gx, 1e-4, "grav_x telemetry must report sideways gravity zone")
	_assert_true(signf(vel_after.x) == signf(expected_gx) and absf(vel_after.x) > 1.0, "Sideways gravity zone must accelerate vx in zone direction (vx=%.2f, gx=%.2f)" % [vel_after.x, expected_gx])

	# Arrange: Inverted gravity pocket on XH02
	var sim_inv = SimState.new()
	_assert_true(bool(sim_inv.start("XH02", 402, "")["ok"]), "XH02 should start")
	var gz_inv: Dictionary = sim_inv.level["gravity_zones"][0]
	var inv_cx: float = (float(gz_inv["min_x"]) + float(gz_inv["max_x"])) * 0.5
	var inv_cy: float = (float(gz_inv["min_y"]) + float(gz_inv["max_y"])) * 0.5
	sim_inv.godot_pos = SimState.aero_to_godot_pos(Vector2(inv_cx, inv_cy))
	sim_inv.godot_vel = Vector2.ZERO
	sim_inv.wind_model.configure("calm", 402, "XH02", {})

	# Act
	var tel_inv: Dictionary = sim_inv._sample_telemetry()
	for _i in range(20):
		sim_inv.step_with_command({"up": 0.0, "left": 0.0, "right": 0.0, "cw": 0.0, "ccw": 0.0})
	var inv_vel: Vector2 = SimState.godot_to_aero_vel(sim_inv.godot_vel)

	# Assert
	_assert_true(float(tel_inv["grav_y"]) > 0.0, "Inverted gravity pocket must yield positive upward grav_y (got %.2f)" % float(tel_inv["grav_y"]))
	_assert_true(inv_vel.y > 0.5, "Inverted gravity pocket must accelerate craft upward with zero thrust (vy=%.2f)" % inv_vel.y)


func _test_directional_landing_pads_90_180_270_orientation_and_sensors() -> void:
	# Test 90 deg (H01 left wall), 270 deg (H02 right wall), and 180 deg (H03 ceiling)
	var cases: Array[Dictionary] = [
		{"id": "H01", "seed": 301, "angle": 90.0, "tel_angle": 90.0, "nx": 1.0, "ny": 0.0},
		{"id": "H02", "seed": 302, "angle": 270.0, "tel_angle": -90.0, "nx": -1.0, "ny": 0.0},
		{"id": "H03", "seed": 303, "angle": 180.0, "tel_angle": 180.0, "nx": 0.0, "ny": -1.0},
	]

	for c in cases:
		var sim = SimState.new()
		_assert_true(bool(sim.start(str(c["id"]), int(c["seed"]), "")["ok"]), "%s should start" % str(c["id"]))
		var tel: Dictionary = sim._sample_telemetry()
		_assert_near(float(tel["pad_angle"]), float(c["tel_angle"]), 1e-4, "%s wrapped pad_angle telemetry in (-180, 180]" % str(c["id"]))
		_assert_near(float(tel["pad_nx"]), float(c["nx"]), 1e-4, "%s pad_nx telemetry" % str(c["id"]))
		_assert_near(float(tel["pad_ny"]), float(c["ny"]), 1e-4, "%s pad_ny telemetry" % str(c["id"]))

		# Aligned gentle approach into pad normal -> clean LANDED with 0 hull damage
		var normal := Vector2(float(c["nx"]), float(c["ny"]))
		var pad_center := Vector2(float(sim.level["pad_x"]), float(sim.level["pad_y"]))
		var approach_pos: Vector2 = pad_center + normal * (SimState.LANDER_HALF_HEIGHT + 0.2)
		var approach_vel: Vector2 = -normal * 1.5
		var aligned_res: Dictionary = HazardSim.evaluate_directional_pad_contact(
			pad_center + normal * (SimState.LANDER_HALF_HEIGHT - 0.1),
			approach_vel,
			float(c["angle"]),
			sim.fuel,
			sim.initial_fuel,
			0.0,
			120,
			-1000,
			Scoring.LIFTOFF_NOT_REQUIRED,
			sim.level,
			SimState.LANDER_HALF_WIDTH,
			SimState.LANDER_HALF_HEIGHT
		)
		_assert_true(bool(aligned_res["contact"]) and bool(aligned_res["terminal"]), "%s aligned touchdown must terminate" % str(c["id"]))
		_assert_eq(str(aligned_res["status"]), Scoring.STATUS_LANDED, "%s aligned touchdown must be LANDED" % str(c["id"]))
		_assert_near(float(aligned_res["hull_damage"]), 0.0, 1e-6, "%s aligned gentle touchdown must have 0 damage" % str(c["id"]))
		_assert_true(int(aligned_res["score"]) >= 100, "%s aligned landing must score >= 100" % str(c["id"]))

		# Misaligned upright (0 deg) touchdown onto wall/ceiling pad -> heavy angle damage -> DESTROYED
		var bad_res: Dictionary = HazardSim.evaluate_directional_pad_contact(
			pad_center + normal * (SimState.LANDER_HALF_HEIGHT - 0.1),
			approach_vel,
			0.0,
			sim.fuel,
			sim.initial_fuel,
			0.0,
			120,
			-1000,
			Scoring.LIFTOFF_NOT_REQUIRED,
			sim.level,
			SimState.LANDER_HALF_WIDTH,
			SimState.LANDER_HALF_HEIGHT
		)
		_assert_true(float(bad_res["hull_damage"]) >= 100.0, "%s upright 0 deg contact must suffer lethal orientation damage (got %.1f)" % [str(c["id"]), float(bad_res["hull_damage"])])
		_assert_eq(str(bad_res["status"]), Scoring.STATUS_DESTROYED, "%s upright 0 deg contact must be DESTROYED" % str(c["id"]))
		_assert_true(approach_pos.length() >= 0.0, "approach_pos valid")


func _test_auto_turrets_tick_cadence_threat_radar_and_damage() -> void:
	# Arrange: XH03 has an active deterministic turret
	var sim = SimState.new()
	_assert_true(bool(sim.start("XH03", 403, "")["ok"]), "XH03 should start")
	var turret: Dictionary = sim.level["turrets"][0]
	var delay: int = int(turret["initial_delay_ticks"])
	var t_pos := Vector2(float(turret["pos_x"]), float(turret["pos_y"]))
	var t_dir := Vector2(float(turret["dir_x"]), float(turret["dir_y"])).normalized()

	# Place lander along firing line 90 units downstream of turret
	var target_pos: Vector2 = t_pos + t_dir * 90.0
	sim.liftoff_state = Scoring.LIFTOFF_CLEARED
	sim.godot_pos = SimState.aero_to_godot_pos(target_pos)
	sim.godot_vel = Vector2.ZERO

	# Step with hover thrust until turret fires and projectile approaches & hits lander
	var saw_threat: bool = false
	var saw_hit: bool = false
	var min_tti: float = 99.0
	var max_steps: int = delay + 90
	for _i in range(max_steps):
		# Hold lander stationary on firing line to isolate deterministic turret & radar behavior
		sim.godot_pos = SimState.aero_to_godot_pos(target_pos)
		sim.godot_vel = Vector2.ZERO
		var tel: Dictionary = sim._sample_telemetry()
		if float(tel["threat_dist"]) < 500.0 and float(tel["threat_tti"]) < 5.0:
			saw_threat = true
			min_tti = minf(min_tti, float(tel["threat_tti"]))
		sim.step_with_command({"up": 0.0, "left": 0.0, "right": 0.0, "cw": 0.0, "ccw": 0.0})
		if sim.hull_damage > 0.0:
			saw_hit = true
			break

	# Assert
	_assert_true(saw_threat, "Threat radar must detect approaching turret projectile before impact")
	_assert_true(min_tti < 1.0, "Threat radar threat_tti must decrease below 1.0s as projectile nears hull (min_tti=%.3f)" % min_tti)
	_assert_true(saw_hit, "Turret projectile must deterministically impact lander and deal hull damage")
	_assert_near(sim.hull_damage, float(turret["projectile_damage"]), 1e-4, "Single turret hit must deal exact projectile_damage")


func _test_slow_deterministic_turret_tracking() -> void:
	# Arrange: Place craft off-axis from XH03 turret initial aim and step 60 ticks (1.0s)
	var sim_a = SimState.new()
	var sim_b = SimState.new()
	_assert_true(bool(sim_a.start("XH03", 403, "")["ok"]), "XH03 sim_a start")
	_assert_true(bool(sim_b.start("XH03", 403, "")["ok"]), "XH03 sim_b start")

	var turret: Dictionary = sim_a.level["turrets"][0]
	var t_pos := Vector2(float(turret["pos_x"]), float(turret["pos_y"]))
	var init_angle: float = float(sim_a.turret_states[0]["angle_rad"])
	var turn_rate_deg_s: float = float(turret.get("turn_rate_deg_s", 12.0))
	var is_ceil_mount: bool = str(turret.get("mount", "ceiling")) == "ceiling"
	var off_axis_pos := Vector2(t_pos.x + 180.0, t_pos.y + (-220.0 if is_ceil_mount else 220.0))

	# Act: Hold craft off-axis for 60 ticks and verify slow, bounded, deterministic tracking
	var prev_angle: float = init_angle
	var max_tick_delta_deg: float = 0.0
	for _i in range(60):
		sim_a.godot_pos = SimState.aero_to_godot_pos(off_axis_pos)
		sim_a.godot_vel = Vector2.ZERO
		sim_b.godot_pos = SimState.aero_to_godot_pos(off_axis_pos)
		sim_b.godot_vel = Vector2.ZERO
		sim_a.step_with_command({"up": 0.0, "down": 0.0, "left": 0.0, "right": 0.0, "cw": 0.0, "ccw": 0.0})
		sim_b.step_with_command({"up": 0.0, "down": 0.0, "left": 0.0, "right": 0.0, "cw": 0.0, "ccw": 0.0})
		var cur_angle: float = float(sim_a.turret_states[0]["angle_rad"])
		var step_deg: float = rad_to_deg(absf(wrapf(cur_angle - prev_angle, -PI, PI)))
		max_tick_delta_deg = maxf(max_tick_delta_deg, step_deg)
		prev_angle = cur_angle

	var final_angle_a: float = float(sim_a.turret_states[0]["angle_rad"])
	var final_angle_b: float = float(sim_b.turret_states[0]["angle_rad"])
	var desired_angle: float = atan2(off_axis_pos.y - t_pos.y, off_axis_pos.x - t_pos.x)
	var err_before: float = absf(wrapf(desired_angle - init_angle, -PI, PI))
	var err_after: float = absf(wrapf(desired_angle - final_angle_a, -PI, PI))

	# Assert
	_assert_true(err_after < err_before - deg_to_rad(5.0), "Turret must slowly turn toward off-axis craft over 1.0s")
	_assert_true(max_tick_delta_deg <= (turn_rate_deg_s / 60.0) + 0.02, "Turret turn rate per tick (%.3f deg) must stay bounded by slow cap" % max_tick_delta_deg)
	_assert_near(final_angle_a, final_angle_b, 1e-6, "Slow turret tracking must be bit-deterministic across runs")


func _test_v2_campaign_seed_tick_determinism_and_verifier_parity() -> void:
	# Arrange: Deterministic probe script reading all v2 sensor families
	var probe_script: String = """
let seen = 0.0
fn on_tick() {
	let g = grav_x + grav_y
	let d = door_open + door_ticks_to_toggle + door_dist + door_phase
	let p = pad_nx + pad_ny + pad_angle
	let t = threat_dist + threat_dx + threat_dy + threat_vx + threat_vy + threat_tti
	seen = seen + 0.001 + (g - g) + (d - d) + (p - p) + (t - t)
	let hover = clamp((-gravity * mass) / max_thrust_up, 0.0, 1.0)
	let up_cmd = clamp(hover - vy * 0.05, 0.0, 1.0)
	set_thrust(up_cmd, 0.0, 0.0, 0.0, 0.0)
}
"""
	# Act & Assert: Identical state & hash across repeated runs on all 5 tiers
	for pair in [["E01", 101], ["M02", 202], ["H01", 301], ["XH03", 403], ["EX05", 505]]:
		var lid: String = str(pair[0])
		var run_seed: int = int(pair[1])
		var s1 = SimState.new()
		var s2 = SimState.new()
		_assert_true(bool(s1.start(lid, run_seed, probe_script, CapabilityCatalog.ALL_MASK)["ok"]), "%s s1 start" % lid)
		_assert_true(bool(s2.start(lid, run_seed, probe_script, CapabilityCatalog.ALL_MASK)["ok"]), "%s s2 start" % lid)
		for _step in range(180):
			if s1.status == Scoring.STATUS_RUNNING:
				s1.step_with_script()
			if s2.status == Scoring.STATUS_RUNNING:
				s2.step_with_script()
		var sum1: Dictionary = s1.get_summary()
		var sum2: Dictionary = s2.get_summary()
		_assert_eq(str(sum1["run_hash"]), str(sum2["run_hash"]), "%s repeated run hash must be identical" % lid)
		_assert_eq(s1.active_projectiles.size(), s2.active_projectiles.size(), "%s active projectile count must match" % lid)

	# Full terminal run + ScoreVerifier VERIFIED parity on E01
	var e01_script: String = """
fn on_tick() {
	let target_vx = clamp(dx_to_pad * 0.14, -22.0, 22.0)
	let vx_err = target_vx - vx
	let right_cmd = clamp(vx_err * 0.15, 0.0, 1.0)
	let left_cmd = clamp(-vx_err * 0.15, 0.0, 1.0)
	let target_vy = -12.0
	if altitude < 180.0 {
		target_vy = -5.5
	}
	if altitude < 70.0 {
		target_vy = -2.2
	}
	let hover = (-gravity * mass) / max_thrust_up
	let up_cmd = clamp(hover + (target_vy - vy) * 0.18, 0.0, 1.0)
	let rot_err = -angle * 0.06 - angular_vel * 0.05
	let cw_cmd = clamp(rot_err, 0.0, 1.0)
	let ccw_cmd = clamp(-rot_err, 0.0, 1.0)
	set_thrust(up_cmd, left_cmd, right_cmd, cw_cmd, ccw_cmd)
}
"""
	var e01_sim = SimState.new()
	_assert_true(bool(e01_sim.start("E01", 101, e01_script, CapabilityCatalog.ALL_MASK)["ok"]), "E01 autopilot should compile")
	var steps: int = 0
	while e01_sim.status == Scoring.STATUS_RUNNING and steps < 7200:
		e01_sim.step_with_script()
		steps += 1
	_assert_eq(e01_sim.status, Scoring.STATUS_LANDED, "E01 autopilot should land cleanly on E01")
	var ver: Dictionary = ScoreVerifier.verify_run(e01_sim.build_verification_record())
	_assert_eq(str(ver["verdict"]), ScoreVerifier.RESULT_VERIFIED, "ScoreVerifier must return VERIFIED for E01: %s" % str(ver["reasons"]))


func _test_medium_tier_layout_spacing_apertures_and_switch_tether() -> void:
	# Arrange & Assert 1: M01 and M03 launch-pad layouts pass invariants with expected corridors and gates
	var m01: Dictionary = LevelDefinitions.get_level("M01", 201)
	var m03: Dictionary = LevelDefinitions.get_level("M03", 203)
	_assert_true(bool(LevelDefinitions.validate_level_invariants(m01)["ok"]), "M01 default seed invariants must pass")
	_assert_true(bool(LevelDefinitions.validate_level_invariants(m03)["ok"]), "M03 default seed invariants must pass")
	_assert_true(bool(m01.get("starts_on_launch_pad", false)), "M01 must start on a launch pad")
	_assert_true(bool(m03.get("starts_on_launch_pad", false)), "M03 must start on a launch pad")
	_assert_eq(_get_horizontal_gate_pillars(m01).size(), 2, "M01 must generate 1 horizontal gate (2 pillars)")
	_assert_eq(_get_horizontal_gate_pillars(m03).size(), 2, "M03 must generate 1 horizontal gate (2 pillars)")
	_assert_true(_has_obstacle_kind(m03, "cave_wall"), "M03 walled_canyon must generate cave_wall")

	# Arrange & Assert 2: M02 switch standoff gives tailwind braking space and dashed tether renders cleanly
	var m02: Dictionary = LevelDefinitions.get_level("M02", 202)
	_assert_true(_has_obstacle_kind(m02, "cave_roof"), "M02 cave_overhang must generate cave_roof")
	var m02_door: Dictionary = m02["timed_doors"][0]
	var m02_dx_gate: float = absf(float(m02_door["trigger_x"]) - float(m02_door["center_x"]))
	var m02_dx_spawn: float = absf(float(m02_door["trigger_x"]) - (m02["spawn_pos"] as Vector2).x)
	_assert_true(m02_dx_gate >= 160.0, "M02 switch must sit >= 160 px ahead of gate for tailwind braking (got %.1f)" % m02_dx_gate)
	_assert_true(m02_dx_spawn >= 80.0, "M02 switch must stay clear of spawn position (got %.1f)" % m02_dx_spawn)

	var lvl_node := LevelBase.new()
	lvl_node.configure_level("M02", 202)
	lvl_node.build_geometry()
	var sw_root: Node = lvl_node.get_node_or_null("SwitchTrigger_m02_door_1")
	_assert_true(sw_root != null, "M02 LevelBase must mount SwitchTrigger_m02_door_1")
	var sw_tether: Node = sw_root.get_node_or_null("SwitchTether_m02_door_1") if sw_root != null else null
	_assert_true(sw_tether != null, "M02 SwitchTrigger must mount high-contrast dashed SwitchTether_m02_door_1")
	if sw_tether != null:
		var closed_col: Color = sw_tether.get("line_color")
		_assert_true(closed_col.a >= 0.90 and closed_col.r >= 0.95 and closed_col.g >= 0.85, "Closed switch tether must use high-contrast yellow")
		lvl_node.update_hazards(10, [], {"m02_door_1": 5}, [])
		var open_col: Color = sw_tether.get("line_color")
		_assert_true(open_col.a >= 0.90 and open_col.g >= 0.90 and open_col.r < 0.5, "Opened switch tether must transition to bright green")
	lvl_node.free()

	# Arrange & Assert 3: M04 & M05 widened gate spacing and timed-gate apertures across seeds
	for seed_val in [204, 1, 7, 42]:
		var m04: Dictionary = LevelDefinitions.get_level("M04", seed_val)
		_assert_true(bool(LevelDefinitions.validate_level_invariants(m04)["ok"]), "M04 seed=%d invariants must pass" % seed_val)
		var m04_hp: Array[Dictionary] = _get_horizontal_gate_pillars(m04)
		var g1_x: float = float(m04_hp[0]["center_x"])
		var g2_x: float = float(m04_hp[2]["center_x"])
		var spacing: float = absf(g2_x - g1_x)
		var door_h: float = float(m04["timed_doors"][0]["height"])
		_assert_true(spacing >= 320.0, "M04 seed=%d gate spacing %.1f must provide comfortable staging runway (>= 320)" % [seed_val, spacing])
		_assert_true(door_h >= 219.0, "M04 seed=%d timed gate aperture %.1f must be widened (>= 219)" % [seed_val, door_h])

	for seed_val in [205, 1, 7, 42]:
		var m05: Dictionary = LevelDefinitions.get_level("M05", seed_val)
		_assert_true(bool(LevelDefinitions.validate_level_invariants(m05)["ok"]), "M05 seed=%d invariants must pass" % seed_val)
		var m05_hp: Array[Dictionary] = _get_horizontal_gate_pillars(m05)
		var g1_x: float = float(m05_hp[0]["center_x"])
		var g2_x: float = float(m05_hp[2]["center_x"])
		var spacing: float = absf(g2_x - g1_x)
		var door1_h: float = float(m05["timed_doors"][0]["height"])
		var door2_h: float = float(m05["timed_doors"][1]["height"])
		_assert_true(spacing >= 340.0, "M05 seed=%d gate spacing %.1f must create safe hover/staging pocket (>= 340)" % [seed_val, spacing])
		_assert_true(door1_h >= 223.0 and door2_h >= 223.0, "M05 seed=%d both timed gate apertures (%.1f, %.1f) must be widened (>= 223)" % [seed_val, door1_h, door2_h])

	# Assert 4: Deterministic replay verification parity on M02, M04, and M05
	for pair in [["M02", 202], ["M04", 204], ["M05", 205]]:
		var lid: String = str(pair[0])
		var s_val: int = int(pair[1])
		var sim = SimState.new()
		_assert_true(bool(sim.start(lid, s_val, "")["ok"]), "%s manual start" % lid)
		_step_manual_to_terminal(sim)
		var v_res: Dictionary = ScoreVerifier.verify_run(sim.build_verification_record())
		_assert_eq(str(v_res["verdict"]), ScoreVerifier.RESULT_VERIFIED, "%s replay verification must return VERIFIED: %s" % [lid, str(v_res["reasons"])])


func _test_hard_tier_wall_margins_wind_shelter_and_rotated_hover_authority() -> void:
	# Arrange & Assert 1: Wall-mounted pads (H01, H02, H04, H05) sit inward relative to corridor bounds with backing & framing margin
	for lid in ["H01", "H02", "H04", "H05"]:
		for seed_val in [-1, 1, 7, 42]:
			var lvl: Dictionary = LevelDefinitions.get_level(lid, seed_val)
			_assert_true(bool(LevelDefinitions.validate_level_invariants(lvl)["ok"]), "%s seed=%d invariants must pass" % [lid, seed_val])
			_assert_true(_has_obstacle_kind(lvl, "pad_structure"), "%s seed=%d wall pad must have pad_structure backing" % [lid, seed_val])
			var corr: Dictionary = lvl["corridor"]
			var c_min_x: float = float(corr["min_x"])
			var c_max_x: float = float(corr["max_x"])
			var pad_x: float = float(lvl["pad_x"])
			var pad_ang: float = float(lvl["pad_angle_deg"])
			if is_equal_approx(pad_ang, 90.0):
				_assert_true(pad_x >= c_min_x + 260.0 and pad_x <= c_min_x + 480.0, "%s seed=%d left wall pad_x=%.1f must sit within corridor-relative margin" % [lid, seed_val, pad_x])
			else:
				_assert_true(pad_x <= c_max_x - 260.0 and pad_x >= c_max_x - 480.0, "%s seed=%d right wall pad_x=%.1f must sit within corridor-relative margin" % [lid, seed_val, pad_x])
			var bounds: Rect2 = LevelBase.compute_framing_bounds(lvl)
			if pad_x < 0.0:
				_assert_true(bounds.position.x <= pad_x - 100.0, "%s framing left bound must keep >= 100 px visual margin past left wall pad" % lid)
			else:
				_assert_true(bounds.end.x >= pad_x + 100.0, "%s framing right bound must keep >= 100 px visual margin past right wall pad" % lid)

	# Assert 2: H04 landing wind zone stays active in approach corridor but ends cleanly before the wall pad face
	var sim_h04 = SimState.new()
	_assert_true(bool(sim_h04.start("H04", 304, "")["ok"]), "H04 should start cleanly")
	var h04_pad_x: float = float(sim_h04.level["pad_x"])
	var h04_pad_y: float = float(sim_h04.level["pad_y"])
	var h04_wz_cx: float = float(sim_h04.level["wind_zone_center_x"])
	var h04_wz_r: float = float(sim_h04.level["wind_zone_radius"])
	var h04_w_pad: Vector2 = sim_h04.wind_model.sample_wind(h04_pad_y, 0.0, h04_pad_x)
	var h04_w_approach: Vector2 = sim_h04.wind_model.sample_wind(h04_pad_y, 0.0, h04_wz_cx)
	_assert_near(h04_w_pad.length(), 0.0, 1e-4, "H04 wind at wall pad face must be 0.0 N (sheltered final docking)")
	_assert_true((h04_wz_cx - h04_wz_r) >= (h04_pad_x + 80.0), "H04 landing wind zone must end >= 80 px short of wall pad face")
	_assert_true(h04_w_approach.length() > 500.0, "H04 approach wind corridor must remain active away from pad")

	# Assert 3: H05 takeoff wind leaves >= 275 px calm staging corridor before the first horizontal gate
	for seed_val in [305, 1, 7, 42]:
		var lvl_h05: Dictionary = LevelDefinitions.get_level("H05", seed_val)
		if str(lvl_h05.get("wind_zone", "")) == "takeoff":
			var lp_x: float = float(lvl_h05["launch_pad_x"])
			var wz_r: float = float(lvl_h05["wind_zone_radius"])
			var h05_hp: Array[Dictionary] = _get_horizontal_gate_pillars(lvl_h05)
			var g_obs: Dictionary = h05_hp[0]
			var gate_near_x: float = float(g_obs["center_x"]) - float(g_obs["width"]) * 0.5
			var calm_staging: float = gate_near_x - (lp_x + wz_r)
			_assert_true(calm_staging >= 275.0, "H05 seed=%d calm staging pocket before timed gate (%.1f px) must be >= 275 px" % [seed_val, calm_staging])

	# Assert 4: Rotated hover/climb authority at 90 deg (H01/H04), 270 deg (H02/H05), and 180 deg (H03)
	var hover_cases: Array[Dictionary] = [
		{"id": "H01", "seed": 301, "angle_deg": 90.0, "cmd": {"up": 0.0, "down": 0.0, "left": 1.0, "right": 0.0, "cw": 0.0, "ccw": 0.0}},
		{"id": "H02", "seed": 302, "angle_deg": 270.0, "cmd": {"up": 0.0, "down": 0.0, "left": 0.0, "right": 1.0, "cw": 0.0, "ccw": 0.0}},
		{"id": "H03", "seed": 303, "angle_deg": 180.0, "cmd": {"up": 0.0, "down": 1.0, "left": 0.0, "right": 0.0, "cw": 0.0, "ccw": 0.0}},
		{"id": "H04", "seed": 304, "angle_deg": 90.0, "cmd": {"up": 0.0, "down": 0.0, "left": 1.0, "right": 0.0, "cw": 0.0, "ccw": 0.0}},
		{"id": "H05", "seed": 305, "angle_deg": 270.0, "cmd": {"up": 0.0, "down": 0.0, "left": 0.0, "right": 1.0, "cw": 0.0, "ccw": 0.0}},
	]
	for hc in hover_cases:
		var sim_h = SimState.new()
		_assert_true(bool(sim_h.start(str(hc["id"]), int(hc["seed"]), "")["ok"]), "%s hover start" % str(hc["id"]))
		sim_h.wind_model.configure("calm", int(hc["seed"]), str(hc["id"]), {})
		sim_h.godot_pos = SimState.aero_to_godot_pos(Vector2(0.0, 350.0))
		sim_h.godot_vel = Vector2.ZERO
		sim_h.godot_rot = deg_to_rad(float(hc["angle_deg"]))
		sim_h.godot_ang_vel = 0.0
		for _step in range(30):
			sim_h.step_with_command(hc["cmd"])
		var vy_after: float = SimState.godot_to_aero_vel(sim_h.godot_vel).y
		_assert_true(vy_after > 0.05, "%s at %.0f deg must achieve positive upward climb (vy=%.3f)" % [str(hc["id"]), float(hc["angle_deg"]), vy_after])

	# Assert 5: Deterministic replay verification on H01-H05
	for pair in [["H01", 301], ["H02", 302], ["H03", 303], ["H04", 304], ["H05", 305]]:
		var sim_v = SimState.new()
		_assert_true(bool(sim_v.start(str(pair[0]), int(pair[1]), "")["ok"]), "%s verifier start" % str(pair[0]))
		_step_manual_to_terminal(sim_v)
		var ver_h: Dictionary = ScoreVerifier.verify_run(sim_v.build_verification_record())
		_assert_eq(str(ver_h["verdict"]), ScoreVerifier.RESULT_VERIFIED, "%s replay verification must return VERIFIED: %s" % [str(pair[0]), str(ver_h["reasons"])])


func _test_extra_hard_tier_xh04_staging_and_xh05_wall_pad_clearance() -> void:
	# Assert 1: XH01-XH03 pass invariants with their structural archetypes and R4c turret standoff
	var xh01: Dictionary = LevelDefinitions.get_level("XH01", 401)
	var xh02: Dictionary = LevelDefinitions.get_level("XH02", 402)
	var xh03: Dictionary = LevelDefinitions.get_level("XH03", 403)
	_assert_true(bool(LevelDefinitions.validate_level_invariants(xh01)["ok"]), "XH01 invariants must pass")
	_assert_true(bool(LevelDefinitions.validate_level_invariants(xh02)["ok"]), "XH02 invariants must pass")
	_assert_true(bool(LevelDefinitions.validate_level_invariants(xh03)["ok"]), "XH03 invariants must pass")
	_assert_true(_has_obstacle_kind(xh01, "cave_roof"), "XH01 must generate cave_roof")
	_assert_true(_has_obstacle_kind(xh02, "cave_wall"), "XH02 must generate cave_wall")
	_assert_true(_has_obstacle_kind(xh03, "cave_roof"), "XH03 must generate cave_roof")
	var xh03_g0: Dictionary = _get_horizontal_gate_pillars(xh03)[0]
	var xh03_t_clr: float = absf(float(xh03["turrets"][0]["pos_x"]) - float(xh03_g0["center_x"])) - float(xh03_g0["width"]) * 0.5
	_assert_true(xh03_t_clr >= 65.0, "XH03 turret 1 must clear Gate 1 edge by >= 65 px (got %.1f)" % xh03_t_clr)

	# Assert 2: XH04 (backed 180 deg ceiling pad + high_g + timed door + turret) keeps pre-gate staging & turret standoff across seeds
	for seed_val in [404, 1, 7, 42]:
		var xh04: Dictionary = LevelDefinitions.get_level("XH04", seed_val)
		_assert_true(bool(LevelDefinitions.validate_level_invariants(xh04)["ok"]), "XH04 seed=%d invariants must pass" % seed_val)
		_assert_near(float(xh04["pad_angle_deg"]), 180.0, 1e-4, "XH04 seed=%d must use 180 deg ceiling pad" % seed_val)
		_assert_true(_has_obstacle_kind(xh04, "pad_structure"), "XH04 seed=%d ceiling pad must have pad_structure backing" % seed_val)
		var g0: Dictionary = _get_horizontal_gate_pillars(xh04)[0]
		var gate_x: float = float(g0["center_x"])
		var gate_hw: float = float(g0["width"]) * 0.5
		var gz: Dictionary = xh04["gravity_zones"][0]
		var t0: Dictionary = xh04["turrets"][0]
		_assert_true(float(gz["min_x"]) >= gate_x - 30.0, "XH04 seed=%d high_g min_x=%.1f must stay out of pre-gate staging pocket (gate_x=%.1f)" % [seed_val, float(gz["min_x"]), gate_x])
		_assert_true(absf(float(t0["pos_x"]) - gate_x) >= gate_hw + 65.0, "XH04 seed=%d turret_1 must respect R4c gate standoff" % seed_val)

	# Assert 3: XH05 (backed 90 deg left wall pad + dual_side_inv + 2 turrets + enclosed_vault) keeps R1a/R1c/R4c margins across seeds
	for seed_val in [405, 1, 7, 42]:
		var xh05: Dictionary = LevelDefinitions.get_level("XH05", seed_val)
		_assert_true(bool(LevelDefinitions.validate_level_invariants(xh05)["ok"]), "XH05 seed=%d invariants must pass" % seed_val)
		_assert_true(_has_obstacle_kind(xh05, "pad_structure"), "XH05 seed=%d wall pad must have pad_structure backing" % seed_val)
		_assert_true(_has_obstacle_kind(xh05, "cave_roof") and _has_obstacle_kind(xh05, "cave_wall"), "XH05 seed=%d enclosed_vault must generate cave_roof and cave_wall" % seed_val)
		var corr: Dictionary = xh05["corridor"]
		var pad_x: float = float(xh05["pad_x"])
		_assert_true(pad_x >= float(corr["min_x"]) + 260.0, "XH05 seed=%d left wall pad_x=%.1f must respect corridor-relative R1a margin" % [seed_val, pad_x])
		var g0: Dictionary = _get_horizontal_gate_pillars(xh05)[0]
		var gate_x: float = float(g0["center_x"])
		var gate_hw: float = float(g0["width"]) * 0.5
		for gz in xh05["gravity_zones"]:
			_assert_true(float(gz["min_x"]) - pad_x >= 185.0, "XH05 seed=%d gz '%s' must keep >= 185 px clearance from left wall pad" % [seed_val, str(gz["id"])])
		var t1: Dictionary = xh05["turrets"][0]
		var t2: Dictionary = xh05["turrets"][1]
		_assert_true(absf(float(t1["pos_x"]) - float(t2["pos_x"])) >= 140.0, "XH05 seed=%d turrets must stay >= 140 px apart" % seed_val)
		_assert_true(absf(float(t1["pos_x"]) - gate_x) >= gate_hw + 65.0 and absf(float(t2["pos_x"]) - gate_x) >= gate_hw + 65.0, "XH05 seed=%d both turrets must clear timed gate mouth" % seed_val)
		var door: Dictionary = xh05["timed_doors"][0]
		_assert_true(int(door["open_duration_ticks"]) >= 165, "XH05 timed gate open window must stay fair (>= 165 ticks)")

	# Assert 4: Deterministic replay verification on XH01-XH05
	for pair in [["XH01", 401], ["XH02", 402], ["XH03", 403], ["XH04", 404], ["XH05", 405]]:
		var sim_v = SimState.new()
		_assert_true(bool(sim_v.start(str(pair[0]), int(pair[1]), "")["ok"]), "%s verifier start" % str(pair[0]))
		_step_manual_to_terminal(sim_v)
		var ver_xh: Dictionary = ScoreVerifier.verify_run(sim_v.build_verification_record())
		_assert_eq(str(ver_xh["verdict"]), ScoreVerifier.RESULT_VERIFIED, "%s replay verification must return VERIFIED: %s" % [str(pair[0]), str(ver_xh["reasons"])])


func _test_extreme_tier_touchdown_clearance_multi_hazard_and_ex05_fuel() -> void:
	# Assert 1: All EX01-EX05 pass invariants, shelter landing-zone wind, include pad backing, and keep corridor-relative clearance
	for lid in ["EX01", "EX02", "EX03", "EX04", "EX05"]:
		for seed_val in [-1, 1, 7, 42]:
			var sim = SimState.new()
			_assert_true(bool(sim.start(lid, seed_val, "")["ok"]), "%s seed=%d start" % [lid, seed_val])
			var lvl: Dictionary = sim.level
			_assert_true(bool(LevelDefinitions.validate_level_invariants(lvl)["ok"]), "%s seed=%d invariants" % [lid, seed_val])
			_assert_true(_has_obstacle_kind(lvl, "pad_structure"), "%s seed=%d directional pad must include pad_structure backing" % [lid, seed_val])
			var corr: Dictionary = lvl["corridor"]
			var c_min_x: float = float(corr["min_x"])
			var c_max_x: float = float(corr["max_x"])
			var pad_x: float = float(lvl["pad_x"])
			var pad_y: float = float(lvl["pad_y"])
			var pad_w: float = float(lvl["pad_width"])
			var pad_ang: float = float(lvl["pad_angle_deg"])
			if is_equal_approx(pad_ang, 90.0):
				_assert_true(pad_x >= c_min_x + 260.0 and pad_x <= c_min_x + 480.0, "%s seed=%d left wall pad_x=%.1f must sit within corridor-relative margin" % [lid, seed_val, pad_x])
			elif is_equal_approx(pad_ang, 270.0):
				_assert_true(pad_x <= c_max_x - 260.0 and pad_x >= c_max_x - 480.0, "%s seed=%d right wall pad_x=%.1f must sit within corridor-relative margin" % [lid, seed_val, pad_x])
			if str(lvl.get("wind_zone", "")) == "landing":
				var w_pad: Vector2 = sim.wind_model.sample_wind(pad_y, 0.0, pad_x)
				_assert_near(w_pad.length(), 0.0, 1e-4, "%s seed=%d landing wind must be 0.0 N on pad face" % [lid, seed_val])
			for gz in lvl["gravity_zones"]:
				if is_equal_approx(pad_ang, 90.0):
					_assert_true(float(gz["min_x"]) >= pad_x + 185.0, "%s seed=%d gz '%s' must keep >= 185 px clearance from left wall pad" % [lid, seed_val, str(gz["id"])])
				elif is_equal_approx(pad_ang, 270.0):
					_assert_true(float(gz["max_x"]) <= pad_x - 185.0, "%s seed=%d gz '%s' must keep >= 185 px clearance from right wall pad" % [lid, seed_val, str(gz["id"])])
				elif is_equal_approx(pad_ang, 180.0):
					_assert_true(float(gz["max_x"]) <= pad_x - pad_w * 0.5 - 55.0, "%s seed=%d gz '%s' must end >= 55 px left of ceiling pad footprint" % [lid, seed_val, str(gz["id"])])

	# Assert 2: EX02-EX05 turrets stay cleanly separated (zero stacked crossfire) across multiple seeds
	for lid in ["EX02", "EX03", "EX04", "EX05"]:
		for sv in [-1, 1, 7, 42]:
			var lvl: Dictionary = LevelDefinitions.get_level(lid, sv)
			var turrets: Array = lvl["turrets"]
			for i in range(turrets.size()):
				for j in range(i + 1, turrets.size()):
					var sep_x: float = absf(float(turrets[i]["pos_x"]) - float(turrets[j]["pos_x"]))
					_assert_true(sep_x >= 140.0, "%s seed=%d turrets %d and %d must stay >= 140 px apart horizontally (got %.1f)" % [lid, sv, i + 1, j + 1, sep_x])

	# Assert 3: EX05 fuel budget within v2 headroom & Extreme inverted/upright thruster authority
	var ex05_lvl: Dictionary = LevelDefinitions.get_level("EX05", 505)
	_assert_true(float(ex05_lvl["initial_fuel"]) >= 300.0 and float(ex05_lvl["initial_fuel"]) <= LevelDefinitions.MAX_INITIAL_FUEL_V2, "EX05 fuel (%.1f) must be >= 300.0 and <= MAX_INITIAL_FUEL_V2" % float(ex05_lvl["initial_fuel"]))

	# Inverted 180 deg down-thruster climb authority on EX02 (1.70g) and EX04 (1.85g)
	for pair in [["EX02", 502], ["EX04", 504]]:
		var sim_inv = SimState.new()
		_assert_true(bool(sim_inv.start(str(pair[0]), int(pair[1]), "")["ok"]), "%s inverted start" % str(pair[0]))
		sim_inv.wind_model.configure("calm", int(pair[1]), str(pair[0]), {})
		sim_inv.godot_pos = SimState.aero_to_godot_pos(Vector2(0.0, 350.0))
		sim_inv.godot_vel = Vector2.ZERO
		sim_inv.godot_rot = deg_to_rad(180.0)
		sim_inv.godot_ang_vel = 0.0
		for _s in range(30):
			sim_inv.step_with_command({"up": 0.0, "down": 1.0, "left": 0.0, "right": 0.0, "cw": 0.0, "ccw": 0.0})
		var vy_inv: float = SimState.godot_to_aero_vel(sim_inv.godot_vel).y
		_assert_true(vy_inv > 0.5, "%s inverted down-thruster must climb cleanly under %.2fg (vy=%.2f)" % [str(pair[0]), float(sim_inv.level["gravity_g"]), vy_inv])

	# Assert 4: Deterministic replay verification on EX01-EX05
	for pair in [["EX01", 501], ["EX02", 502], ["EX03", 503], ["EX04", 504], ["EX05", 505]]:
		var sim_v = SimState.new()
		_assert_true(bool(sim_v.start(str(pair[0]), int(pair[1]), "")["ok"]), "%s verifier start" % str(pair[0]))
		_step_manual_to_terminal(sim_v)
		var ver_ex: Dictionary = ScoreVerifier.verify_run(sim_v.build_verification_record())
		_assert_eq(str(ver_ex["verdict"]), ScoreVerifier.RESULT_VERIFIED, "%s replay verification must return VERIFIED: %s" % [str(pair[0]), str(ver_ex["reasons"])])


func _test_threat_radar_collision_priority_and_turret_sector_scoping() -> void:
	# Arrange 1: Harmless wide-passing projectile with shorter TTI vs. direct collision-course projectile with longer TTI
	var craft_pos := Vector2(0.0, 300.0)
	var craft_vel := Vector2.ZERO
	var projectiles: Array[Dictionary] = [
		{
			"turret_id": "harmless_wide",
			"x": 240.0,
			"y": 340.0,
			"vx": 0.0,
			"vy": -160.0,
			"radius": 6.0,
			"damage": 25.0,
		},
		{
			"turret_id": "direct_hit",
			"x": 0.0,
			"y": 444.0,
			"vx": 0.0,
			"vy": -160.0,
			"radius": 6.0,
			"damage": 25.0,
		},
	]

	# Act 1
	var radar: Dictionary = HazardSim.sample_threat_radar(craft_pos, craft_vel, projectiles, 1000.0)

	# Assert 1: Radar must report the direct-hit shot (dx=0, dy=144, tti=0.90), NOT the harmless shot (dx=240, tti=0.25)
	_assert_near(float(radar["threat_dx"]), 0.0, 1e-4, "Threat radar must prioritize collision-course shot over closer-TTI harmless shot")
	_assert_near(float(radar["threat_dy"]), 144.0, 1e-4, "Threat radar must report direct-hit threat_dy")
	_assert_near(float(radar["threat_tti"]), 0.9, 1e-3, "Threat radar must report exact direct-hit threat_tti")

	# Arrange 2: Turret holds fire when craft is outside its 460 px local engagement radius (e.g. on EX05 right wall pad)
	var sim = SimState.new()
	_assert_true(bool(sim.start("EX05", 505, "")["ok"]), "EX05 should start")
	var pad_pos := Vector2(float(sim.level["pad_x"]) - 36.0, float(sim.level["pad_y"]))
	sim.liftoff_state = Scoring.LIFTOFF_CLEARED
	for _s in range(180):
		sim.godot_pos = SimState.aero_to_godot_pos(pad_pos)
		sim.godot_vel = Vector2.ZERO
		sim.step_with_command({"up": 0.0, "down": 0.0, "left": 0.0, "right": 0.0, "cw": 0.0, "ccw": 0.0})
	_assert_eq(sim.active_projectiles.size(), 0, "EX05 turrets must not snipe craft parked outside local engagement radius at the wall pad")

	# Assert 3: EX02 uses 2 proper horizontal obstacle gates (4 pillars) plus backing/cave structures for its 2 timed doors
	var ex02: Dictionary = LevelDefinitions.get_level("EX02", 502)
	var ex02_hp: Array[Dictionary] = _get_horizontal_gate_pillars(ex02)
	_assert_eq(ex02_hp.size(), 4, "EX02 must build 2 full horizontal obstacle gates (4 pillars) for its 2 timed doors")
	_assert_true(_has_obstacle_kind(ex02, "pad_structure"), "EX02 ceiling pad must include pad_structure backing")
	_assert_true(_has_obstacle_kind(ex02, "cave_roof"), "EX02 cave_overhang must include cave_roof")
	_assert_eq(ex02["timed_doors"].size(), 2, "EX02 must have 2 timed doors")
	_assert_near(float(ex02["timed_doors"][0]["center_x"]), float(ex02_hp[0]["center_x"]), 1e-4, "EX02 door 1 must align with Gate 1")
	_assert_near(float(ex02["timed_doors"][1]["center_x"]), float(ex02_hp[2]["center_x"]), 1e-4, "EX02 door 2 must align with Gate 2")
	for d in ex02["timed_doors"]:
		_assert_true(int(d["open_duration_ticks"]) >= 165, "Extreme timed doors must stay open >= 165 ticks (got %d)" % int(d["open_duration_ticks"]))
	var xh04: Dictionary = LevelDefinitions.get_level("XH04", 404)
	_assert_true(int(xh04["timed_doors"][0]["open_duration_ticks"]) >= 185, "Extra Hard timed doors must stay open >= 185 ticks (got %d)" % int(xh04["timed_doors"][0]["open_duration_ticks"]))


func _test_all_25_levels_design_ruleset_negative_paths_and_replay_parity() -> void:
	# Positive path: All 25 levels x 5 seeds pass formal R1-R5 invariants
	var all_ids: PackedStringArray = LevelDefinitions.get_v2_level_ids()
	_assert_eq(all_ids.size(), 25, "Campaign must contain exactly 25 levels")
	for lid in all_ids:
		for sv in [-1, 1, 7, 42, 99]:
			var lvl: Dictionary = LevelDefinitions.get_level(lid, sv)
			var inv: Dictionary = LevelDefinitions.validate_level_invariants(lvl)
			_assert_true(bool(inv["ok"]), "%s seed=%d failed R1-R5 invariants: %s" % [lid, sv, str(inv["errors"])])

	# Negative path: Validator must actively reject synthetic violations of R1c, R2a, R2d, R4c
	var bad_gz: Dictionary = LevelDefinitions.get_level("EX01", 501).duplicate(true)
	bad_gz["gravity_zones"][0]["min_x"] = float(bad_gz["pad_x"]) + 20.0
	var bad_gz_inv: Dictionary = LevelDefinitions.validate_level_invariants(bad_gz)
	_assert_true(not bool(bad_gz_inv["ok"]), "Validator must reject gravity zone encroaching on wall pad (R1c)")

	var bad_door: Dictionary = LevelDefinitions.get_level("M04", 204).duplicate(true)
	bad_door["timed_doors"][0]["center_x"] = float(bad_door["timed_doors"][0]["center_x"]) + 60.0
	var bad_door_inv: Dictionary = LevelDefinitions.validate_level_invariants(bad_door)
	_assert_true(not bool(bad_door_inv["ok"]), "Validator must reject orphan floating door (R2a)")

	var bad_cross: Dictionary = LevelDefinitions.get_level("EX04", 504).duplicate(true)
	bad_cross["turrets"][1]["pos_x"] = float(bad_cross["turrets"][0]["pos_x"]) + 10.0
	var bad_cross_inv: Dictionary = LevelDefinitions.validate_level_invariants(bad_cross)
	_assert_true(not bool(bad_cross_inv["ok"]), "Validator must reject stacked turret crossfire (R4c)")

	var bad_cave: Dictionary = LevelDefinitions.get_level("E04", 104).duplicate(true)
	for obs in bad_cave["obstacles"]:
		if str(obs.get("gate_kind", "")) == "cave_roof":
			obs["center_y"] = 180.0
			obs["height"] = 300.0
	var bad_cave_inv: Dictionary = LevelDefinitions.validate_level_invariants(bad_cave)
	_assert_true(not bool(bad_cave_inv["ok"]), "Validator must reject low cave_roof violating R2d navigable clearance")

	var bad_backing: Dictionary = LevelDefinitions.get_level("H01", 301).duplicate(true)
	for obs in bad_backing["obstacles"]:
		if str(obs.get("gate_kind", "")) == "pad_structure":
			obs["center_x"] = float(bad_backing["pad_x"]) + 30.0
	var bad_backing_inv: Dictionary = LevelDefinitions.validate_level_invariants(bad_backing)
	_assert_true(not bool(bad_backing_inv["ok"]), "Validator must reject pad_structure protruding into docking lane (R1a/R2d)")

	# Determinism & ScoreVerifier VERIFIED parity across all 25 levels (active liftoff/flight to terminal status)
	for lid in all_ids:
		var s_a = SimState.new()
		var s_b = SimState.new()
		_assert_true(bool(s_a.start(lid, -1, "")["ok"]), "%s s_a start" % lid)
		_assert_true(bool(s_b.start(lid, -1, "")["ok"]), "%s s_b start" % lid)
		var max_steps: int = int(s_a.level.get("max_ticks", 7200)) + 1
		var guard: int = 0
		while s_a.status == Scoring.STATUS_RUNNING and guard < max_steps:
			var cmd: Dictionary = _sample_replay_probe_cmd(s_a, guard)
			s_a.step_with_command(cmd)
			s_b.step_with_command(cmd)
			guard += 1
		var sum_a: Dictionary = s_a.get_summary()
		var sum_b: Dictionary = s_b.get_summary()
		_assert_eq(str(sum_a["run_hash"]), str(sum_b["run_hash"]), "%s 2-run determinism hash must match" % lid)
		var ver: Dictionary = ScoreVerifier.verify_run(s_a.build_verification_record())
		_assert_eq(str(ver["verdict"]), ScoreVerifier.RESULT_VERIFIED, "%s ScoreVerifier must return VERIFIED: %s" % [lid, str(ver["reasons"])])


func _sample_replay_probe_cmd(sim: RefCounted, step_idx: int) -> Dictionary:
	# Liftoff + aggressive tilt/dive probe so launch-pad levels exercise real flight & terminate quickly
	if bool(sim.level.get("starts_on_launch_pad", false)):
		if step_idx < 35:
			return {"up": 1.0, "down": 0.0, "left": 0.0, "right": 1.0, "cw": 1.0, "ccw": 0.0}
		if step_idx < 140:
			return {"up": 1.0, "down": 0.0, "left": 0.0, "right": 0.0, "cw": 0.0, "ccw": 0.0}
	return {"up": 0.0, "down": 0.0, "left": 0.0, "right": 0.0, "cw": 0.0, "ccw": 0.0}


func _step_manual_to_terminal(sim: RefCounted) -> void:
	var max_steps: int = int(sim.level.get("max_ticks", 7200)) + 1
	var guard: int = 0
	while sim.status == Scoring.STATUS_RUNNING and guard < max_steps:
		sim.step_with_command(_sample_replay_probe_cmd(sim, guard))
		guard += 1


func _test_door_switch_telemetry_threat_radar_and_edge_cases() -> void:
	# 1. Post-door open sentinel (after passing past the last door on M04)
	var m04: Dictionary = LevelDefinitions.get_level("M04", 204)
	var m04_doors: Array = m04.get("timed_doors", [])
	_assert_true(not m04_doors.is_empty(), "M04 must contain a timed door")
	var last_door_x: float = float(m04_doors[0]["center_x"])
	for d in m04_doors:
		last_door_x = maxf(last_door_x, float(d["center_x"]))
	var past_pos := Vector2(last_door_x + 90.0, 260.0)
	var dx_to_pad_m04: float = float(m04["pad_x"]) - past_pos.x
	var past_door_res: Dictionary = HazardSim.sample_door_sensor(past_pos, dx_to_pad_m04, m04, 0, 1000.0, {})
	_assert_near(float(past_door_res["door_open"]), 1.0, 1e-6, "Past-last-door sensor must return open sentinel (door_open=1.0)")
	_assert_near(float(past_door_res["door_dist"]), 1000.0, 1e-6, "Past-last-door sensor must return max_range door_dist")
	_assert_near(float(past_door_res["door_ticks_to_toggle"]), 0.0, 1e-6, "Past-last-door sensor must return door_ticks_to_toggle=0.0")
	_assert_near(float(past_door_res["door_switch_dx"]), 0.0, 1e-6, "Past-last-door sensor must return door_switch_dx=0.0")
	_assert_near(float(past_door_res["door_switch_dy"]), 0.0, 1e-6, "Past-last-door sensor must return door_switch_dy=0.0")

	# 2. Switch-mode door telemetry on M02 (door_switch_dx/dy + 9999.0 while un-triggered closed)
	var sim_m02 = SimState.new()
	_assert_true(bool(sim_m02.start("M02", 202, "")["ok"]), "M02 should start")
	var sw_door: Dictionary = sim_m02.level["timed_doors"][0]
	var tel_untrig: Dictionary = sim_m02._sample_telemetry()
	var exp_sw_dx: float = float(sw_door["trigger_x"]) - float(tel_untrig["pos_x"])
	var exp_sw_dy: float = float(sw_door["trigger_y"]) - float(tel_untrig["pos_y"])
	_assert_near(float(tel_untrig["door_open"]), 0.0, 1e-6, "M02 switch door starts closed")
	_assert_near(float(tel_untrig["door_ticks_to_toggle"]), 9999.0, 1e-6, "Un-triggered closed switch door must report door_ticks_to_toggle=9999.0")
	_assert_near(float(tel_untrig["door_switch_dx"]), exp_sw_dx, 1e-4, "door_switch_dx must equal trigger_x - pos_x")
	_assert_near(float(tel_untrig["door_switch_dy"]), exp_sw_dy, 1e-4, "door_switch_dy must equal trigger_y - pos_y")

	# Trigger switch and verify door opens with door_ticks_to_toggle == 0.0
	var sw_pos := Vector2(float(sw_door["trigger_x"]), float(sw_door["trigger_y"]))
	sim_m02.godot_pos = SimState.aero_to_godot_pos(sw_pos)
	sim_m02.godot_vel = Vector2.ZERO
	sim_m02.step_with_command({"up": 0.0, "down": 0.0, "left": 0.0, "right": 0.0, "cw": 0.0, "ccw": 0.0})
	var tel_trig: Dictionary = sim_m02._sample_telemetry()
	_assert_near(float(tel_trig["door_open"]), 1.0, 1e-6, "Triggered M02 switch door must report door_open=1.0")
	_assert_near(float(tel_trig["door_ticks_to_toggle"]), 0.0, 1e-6, "Triggered M02 switch door must report door_ticks_to_toggle=0.0")

	# 3. Threat radar out-of-range skip (no coordinate/velocity leak) + miss_dist < 65.0 prioritization
	var craft_pos := Vector2(0.0, 300.0)
	var craft_vel := Vector2.ZERO
	var far_only: Array[Dictionary] = [
		{"x": 1500.0, "y": 300.0, "vx": -180.0, "vy": 0.0, "radius": 6.0, "damage": 25.0},
	]
	var far_radar: Dictionary = HazardSim.sample_threat_radar(craft_pos, craft_vel, far_only, 1000.0)
	_assert_near(float(far_radar["threat_dist"]), 1000.0, 1e-6, "Out-of-range projectile must return max_range threat_dist")
	_assert_near(float(far_radar["threat_dx"]), 0.0, 1e-6, "Out-of-range projectile must not leak threat_dx")
	_assert_near(float(far_radar["threat_dy"]), 0.0, 1e-6, "Out-of-range projectile must not leak threat_dy")
	_assert_near(float(far_radar["threat_vx"]), 0.0, 1e-6, "Out-of-range projectile must not leak threat_vx")
	_assert_near(float(far_radar["threat_vy"]), 0.0, 1e-6, "Out-of-range projectile must not leak threat_vy")

	# Harmless shot (miss_dist = 80.0 >= 65.0, dist = 100, tti = 0.25) vs threatening shot (miss_dist = 40.0 < 65.0, dist ~ 302.7, tti = 1.5)
	var mixed_projs: Array[Dictionary] = [
		{"x": 60.0, "y": 380.0, "vx": -240.0, "vy": 0.0, "radius": 6.0, "damage": 25.0},
		{"x": 300.0, "y": 340.0, "vx": -200.0, "vy": 0.0, "radius": 6.0, "damage": 25.0},
	]
	var prio_radar: Dictionary = HazardSim.sample_threat_radar(craft_pos, craft_vel, mixed_projs, 1000.0)
	_assert_near(float(prio_radar["threat_dx"]), 300.0, 1e-4, "Radar must prioritize miss_dist < 65.0 shot over closer-TTI harmless shot")
	_assert_near(float(prio_radar["threat_dy"]), 40.0, 1e-4, "Radar must report threatening shot threat_dy")

	# 4. Obstacle-bounce tick still advances active_projectiles
	var sim_bounce = SimState.new()
	_assert_true(bool(sim_bounce.start("XH03", 403, "")["ok"]), "XH03 should start for bounce-tick projectile test")
	sim_bounce.liftoff_state = Scoring.LIFTOFF_CLEARED
	var obs: Dictionary = sim_bounce.level["obstacles"][0]
	var obs_left: float = float(obs["center_x"]) - float(obs["width"]) * 0.5
	var obs_mid_y: float = float(obs["center_y"])
	# Place lander overlapping obstacle left edge with non-lethal rightward velocity to force an obstacle bounce tick
	sim_bounce.godot_pos = SimState.aero_to_godot_pos(Vector2(obs_left - SimState.LANDER_HALF_WIDTH + 2.0, obs_mid_y))
	sim_bounce.godot_vel = Vector2(5.0, 0.0)
	var bounce_projs: Array[Dictionary] = [
		{"x": 100.0, "y": 420.0, "vx": 120.0, "vy": 0.0, "radius": 6.0, "damage": 25.0, "age_ticks": 0, "max_lifetime_ticks": 100},
	]
	sim_bounce.active_projectiles = bounce_projs
	var prev_proj_x: float = float(sim_bounce.active_projectiles[0]["x"])
	sim_bounce.step_with_command({"up": 0.0, "down": 0.0, "left": 0.0, "right": 0.0, "cw": 0.0, "ccw": 0.0})
	_assert_eq(sim_bounce.status, Scoring.STATUS_RUNNING, "Non-lethal obstacle bounce must keep simulation running")
	_assert_eq(sim_bounce.last_off_pad_hit_tick, 0, "Step must have taken obstacle-bounce path and recorded last_off_pad_hit_tick=0")
	_assert_true(sim_bounce.hull_damage > 0.0 and sim_bounce.hull_damage < 100.0, "Obstacle bounce must record non-lethal impact hull damage")
	_assert_eq(sim_bounce.active_projectiles.size(), 1, "Projectile should remain active after bounce tick")
	if not sim_bounce.active_projectiles.is_empty():
		_assert_near(float(sim_bounce.active_projectiles[0]["x"]), prev_proj_x + 2.0, 1e-3, "Projectile must still advance by vx*dt on obstacle-bounce ticks")

	# 5. Projectile despawns when hitting terrain height
	var sim_terr = SimState.new()
	_assert_true(bool(sim_terr.start("XH03", 403, "")["ok"]), "XH03 should start for terrain projectile despawn test")
	var sample_x: float = 0.0
	var terr_h: float = SimState.sample_terrain_height_at(sample_x, sim_terr.level)
	var terr_projs: Array[Dictionary] = [
		{"x": sample_x, "y": terr_h + 7.0, "vx": 0.0, "vy": -180.0, "radius": 6.0, "damage": 25.0, "age_ticks": 0, "max_lifetime_ticks": 100},
	]
	sim_terr.active_projectiles = terr_projs
	var empty_closed_doors: Array[Dictionary] = []
	var res_terr: Dictionary = HazardSim.step_turrets_and_projectiles(
		sim_terr.active_projectiles,
		sim_terr.level,
		0,
		1.0 / 60.0,
		Vector2(0.0, 500.0),
		SimState.LANDER_HALF_WIDTH,
		SimState.LANDER_HALF_HEIGHT,
		empty_closed_doors,
		sim_terr.turret_states
	)
	_assert_eq(res_terr["projectiles"].size(), 0, "Projectile must despawn when impacting terrain height")

	# 6. lidar_left / lidar_right clamp to corridor bounds & lidar_y aligns with pad direction
	var sim_h03 = SimState.new()
	_assert_true(bool(sim_h03.start("H03", 303, "")["ok"]), "H03 should start for corridor lidar and lidar_y test")
	var corr: Dictionary = sim_h03.level["corridor"]
	var min_x: float = float(corr["min_x"])
	var max_x: float = float(corr["max_x"])
	# Place craft near left corridor wall with pad above craft (H03 has ceiling pad)
	var near_left := Vector2(min_x + 35.0, 220.0)
	sim_h03.godot_pos = SimState.aero_to_godot_pos(near_left)
	var tel_left: Dictionary = sim_h03._sample_telemetry()
	_assert_true(float(tel_left["lidar_left"]) <= 35.0 + 1e-4, "lidar_left must clamp to corridor min_x (got %.3f)" % float(tel_left["lidar_left"]))
	_assert_true(float(tel_left["dy_to_pad"]) > 0.0, "H03 ceiling pad must be above craft at y=220")
	_assert_near(float(tel_left["lidar_y"]), float(tel_left["lidar_up"]), 1e-6, "lidar_y must equal lidar_up when dy_to_pad > 0")

	# Place craft near right corridor wall and above pad
	var near_right := Vector2(max_x - 42.0, float(sim_h03.level["pad_y"]) + 40.0)
	sim_h03.godot_pos = SimState.aero_to_godot_pos(near_right)
	var tel_right: Dictionary = sim_h03._sample_telemetry()
	_assert_true(float(tel_right["lidar_right"]) <= 42.0 + 1e-4, "lidar_right must clamp to corridor max_x (got %.3f)" % float(tel_right["lidar_right"]))
	_assert_true(float(tel_right["dy_to_pad"]) < 0.0, "Pad must be below craft when craft is above pad_y")
	_assert_near(float(tel_right["lidar_y"]), float(tel_right["lidar_down"]), 1e-6, "lidar_y must equal lidar_down when dy_to_pad <= 0")


func _test_cave_sensor_pad_docking_and_projectile_wall_block_order() -> void:
	# 1. sample_obstacle_sensor_aero ignores cave_roof & pad_structure and clamps cave_wall gap to overlapping cave_roof
	var synth_level: Dictionary = {
		"pad_x": 600.0,
		"pad_y": 100.0,
		"pad_width": 120.0,
		"corridor": {"min_x": -800.0, "max_x": 800.0, "min_y": -100.0, "max_y": 900.0},
		"terrain_segments": [PackedVector2Array([Vector2(-800.0, 0.0), Vector2(800.0, 0.0)])],
		"obstacles": [
			{"id": "roof_1", "center_x": 150.0, "center_y": 700.0, "width": 700.0, "height": 400.0, "gate_kind": "cave_roof"},
			{"id": "pad_back", "center_x": 620.0, "center_y": 100.0, "width": 40.0, "height": 200.0, "gate_kind": "pad_structure"},
		],
	}
	var sensor_clear: Dictionary = SimState.sample_obstacle_sensor_aero(Vector2(0.0, 250.0), 600.0, synth_level)
	_assert_near(float(sensor_clear["obstacle_dist"]), 1000.0, 1e-4, "cave_roof and pad_structure alone must not trigger obstacle_dist")

	# Add a cave_wall underneath the cave_roof (wall top = 220, roof bottom = 500 => gap = [220, 500], height = 280, center = 360)
	var wall_level: Dictionary = synth_level.duplicate(true)
	wall_level["obstacles"].append(
		{"id": "wall_1", "center_x": 200.0, "center_y": 110.0, "width": 80.0, "height": 220.0, "gate_kind": "cave_wall"}
	)
	var sensor_wall: Dictionary = SimState.sample_obstacle_sensor_aero(Vector2(0.0, 250.0), 600.0, wall_level)
	_assert_near(float(sensor_wall["obstacle_dist"]), 144.0, 1e-3, "cave_wall ahead must report hull-to-front-face distance (200 - 40 - 16)")
	_assert_near(float(sensor_wall["obstacle_gap_height"]), 280.0, 1e-3, "cave_wall gap ceiling must clamp to overlapping cave_roof bottom (500 - 220)")
	_assert_near(float(sensor_wall["obstacle_gap_dy"]), 110.0, 1e-3, "cave_wall gap_dy must target mid-gap 360 from craft y=250")

	# 2. Directional 180-deg ceiling & 90/270-deg wall pad docking succeeds even with pad_structure flush behind the pad
	for pair in [["H03", 303], ["H01", 301], ["H02", 302]]:
		var lid: String = str(pair[0])
		var s_val: int = int(pair[1])
		var sim = SimState.new()
		_assert_true(bool(sim.start(lid, s_val, "")["ok"]), "%s start for pad_structure docking test" % lid)
		sim.wind_model.configure("calm", s_val, lid, {})
		sim.liftoff_state = Scoring.LIFTOFF_CLEARED
		var p_ang: float = float(sim.level.get("pad_angle_deg", 0.0))
		var p_n: Vector2 = HazardSim.get_pad_normal(p_ang)
		var p_c := Vector2(float(sim.level["pad_x"]), float(sim.level["pad_y"]))
		var half_n: float = SimState.LANDER_HALF_HEIGHT if is_equal_approx(p_ang, 180.0) else SimState.LANDER_HALF_WIDTH
		# Place craft slightly embedded into contact band (even past the 2px margin) moving gently into pad face
		sim.godot_pos = SimState.aero_to_godot_pos(p_c + p_n * (half_n - 1.5))
		var approach_vel: Vector2 = -p_n * 1.2
		sim.godot_vel = Vector2(approach_vel.x, -approach_vel.y)
		sim.godot_rot = deg_to_rad(Scoring.wrap_angle_deg(p_ang))
		sim.godot_ang_vel = 0.0
		sim.tick = 120
		sim.fuel = sim.initial_fuel * 0.80
		var st: String = sim.step_with_command({"up": 0.0, "down": 0.0, "left": 0.0, "right": 0.0, "cw": 0.0, "ccw": 0.0})
		_assert_eq(st, Scoring.STATUS_LANDED, "%s directional pad docking must not be stolen by pad_structure" % lid)
		_assert_near(sim.hull_damage, 0.0, 1e-5, "%s gentle directional docking must take 0 damage" % lid)

	# 3. Turret projectile colliding with obstacle, closed door, or terrain on the same tick as lander AABB must despawn without dealing damage
	var block_level: Dictionary = {
		"corridor": {"min_x": -800.0, "max_x": 800.0, "min_y": -100.0, "max_y": 900.0},
		"terrain_segments": [[Vector2(-800.0, 50.0), Vector2(800.0, 50.0)]],
		"obstacles": [
			{"id": "shield_wall", "center_x": 100.0, "center_y": 200.0, "width": 40.0, "height": 200.0, "gate_kind": "cave_wall"},
		],
		"turrets": [],
		"timed_doors": [],
	}
	var empty_turrets: Array[Dictionary] = []
	var empty_doors: Array[Dictionary] = []
	var shot_into_wall: Array[Dictionary] = [
		{"x": 115.0, "y": 200.0, "vx": 0.0, "vy": 0.0, "radius": 6.0, "damage": 25.0, "age_ticks": 0, "max_lifetime_ticks": 100},
	]
	var wall_res: Dictionary = HazardSim.step_turrets_and_projectiles(
		shot_into_wall, block_level, 0, 1.0 / 60.0,
		Vector2(130.0, 200.0), SimState.LANDER_HALF_WIDTH, SimState.LANDER_HALF_HEIGHT, empty_doors, empty_turrets
	)
	_assert_near(float(wall_res["damage_dealt"]), 0.0, 1e-6, "Shot blocked by obstacle must deal 0 damage even when overlapping lander")
	_assert_eq(wall_res["projectiles"].size(), 0, "Shot blocked by obstacle must despawn")

	var closed_doors: Array[Dictionary] = [
		{"id": "d1", "center_x": 300.0, "center_y": 200.0, "width": 24.0, "height": 180.0},
	]
	var shot_into_door: Array[Dictionary] = [
		{"x": 308.0, "y": 200.0, "vx": 0.0, "vy": 0.0, "radius": 6.0, "damage": 25.0, "age_ticks": 0, "max_lifetime_ticks": 100},
	]
	var door_res: Dictionary = HazardSim.step_turrets_and_projectiles(
		shot_into_door, block_level, 0, 1.0 / 60.0,
		Vector2(322.0, 200.0), SimState.LANDER_HALF_WIDTH, SimState.LANDER_HALF_HEIGHT, closed_doors, empty_turrets
	)
	_assert_near(float(door_res["damage_dealt"]), 0.0, 1e-6, "Shot blocked by closed door must deal 0 damage even when overlapping lander")
	_assert_eq(door_res["projectiles"].size(), 0, "Shot blocked by closed door must despawn")

	var shot_into_terrain: Array[Dictionary] = [
		{"x": 450.0, "y": 54.0, "vx": 0.0, "vy": 0.0, "radius": 6.0, "damage": 25.0, "age_ticks": 0, "max_lifetime_ticks": 100},
	]
	var terr_res: Dictionary = HazardSim.step_turrets_and_projectiles(
		shot_into_terrain, block_level, 0, 1.0 / 60.0,
		Vector2(450.0, 68.0), SimState.LANDER_HALF_WIDTH, SimState.LANDER_HALF_HEIGHT, empty_doors, empty_turrets
	)
	_assert_near(float(terr_res["damage_dealt"]), 0.0, 1e-6, "Shot blocked by terrain must deal 0 damage even when overlapping lander")
	_assert_eq(terr_res["projectiles"].size(), 0, "Shot blocked by terrain must despawn")
