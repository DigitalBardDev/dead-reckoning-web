extends RefCounted

const ThrusterCommand = preload("res://core/sim/thruster_command.gd")
const WindModel = preload("res://core/sim/wind_model.gd")
const LevelDefinitions = preload("res://core/sim/level_definitions.gd")
const Scoring = preload("res://core/sim/scoring.gd")
const SimState = preload("res://core/sim/simulation_state.gd")
const SimController = preload("res://core/sim/simulation_controller.gd")
const ScoreVerifier = preload("res://core/sim/score_verifier.gd")
const StarterTemplate = preload("res://core/sim/starter_template.gd")
const LanderScene = preload("res://scenes/lander/lander.tscn")

var _failures: Array[String] = []
var _tests_run: int = 0


func run_all() -> Dictionary:
	_failures.clear()
	_tests_run = 0

	_run_test("telemetry_coordinate_mapping_and_angle_wrap", _test_telemetry_coordinate_mapping_and_angle_wrap)
	_run_test("boundary_safe_vy_exact_and_epsilon", _test_boundary_safe_vy_exact_and_epsilon)
	_run_test("boundary_hull_damage_99_9_vs_100", _test_boundary_hull_damage_99_9_vs_100)
	_run_test("boundary_pad_footprint_inside_vs_straddle", _test_boundary_pad_footprint_inside_vs_straddle)
	_run_test("boundary_partial_fuel_scaling", _test_boundary_partial_fuel_scaling)
	_run_test("boundary_off_pad_bounce_cooldown", _test_boundary_off_pad_bounce_cooldown)
	_run_test("boundary_corridor_oob_and_timeout", _test_boundary_corridor_oob_and_timeout)
	_run_test("scoring_composite_formula_and_floor", _test_scoring_composite_formula_and_floor)
	_run_test("deterministic_seed_generation_and_dual_rng", _test_deterministic_seed_generation_and_dual_rng)
	_run_test("level_1_to_4_rules_and_safety_invariants", _test_level_1_to_4_rules_and_safety_invariants)
	_run_test("level_3_liftoff_safeguard_and_hazards", _test_level_3_liftoff_safeguard_and_hazards)
	_run_test("level_3_takeoff_obstacle_landing_flow", _test_level_3_takeoff_obstacle_landing_flow)
	_run_test("level_4_triple_gate_sensors_and_starter_verified", _test_level_4_triple_gate_sensors_and_starter_verified)
	_run_test("deterministic_xy_lidar_terrain_and_obstacles", _test_deterministic_xy_lidar_terrain_and_obstacles)
	_run_test("deterministic_dynamic_fuel_scaling_and_verifier_parity", _test_deterministic_dynamic_fuel_scaling_and_verifier_parity)
	_run_test("blind_autopilot_sensors_and_gate_navigation", _test_blind_autopilot_sensors_and_gate_navigation)
	_run_test("manual_shift_hold_limiter_behavior", _test_manual_shift_hold_limiter_behavior)
	_run_test("full_360_spin_in_flight_and_upright_landing", _test_full_360_spin_in_flight_and_upright_landing)
	_run_test("score_verification_verified_and_mismatch", _test_score_verification_verified_and_mismatch)
	_run_test("obstacle_low_bounce_never_ejects_subterranean", _test_obstacle_low_bounce_never_ejects_subterranean)
	_run_test("vm_fault_sequence_beyond_ring_capacity", _test_vm_fault_sequence_beyond_ring_capacity)
	_run_test("determinism_two_run_hash_check", _test_determinism_two_run_hash_check)
	_run_test("scene_lander_and_levels_integrity", _test_scene_lander_and_levels_integrity)

	return {
		"tests_run": _tests_run,
		"failures": _failures.duplicate(),
	}


func _run_test(name: String, fn_ref: Callable) -> void:
	_tests_run += 1
	var before: int = _failures.size()
	fn_ref.call()
	if _failures.size() == before:
		print("[TIER1][SIM] PASS: %s" % name)


func _assert_true(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)


func _assert_eq(actual: Variant, expected: Variant, msg: String) -> void:
	if actual != expected:
		_failures.append("%s: expected '%s', got '%s'" % [msg, str(expected), str(actual)])


func _assert_near(actual: float, expected: float, eps: float, msg: String) -> void:
	if absf(actual - expected) > eps:
		_failures.append("%s: expected %.6f (+/- %.6f), got %.6f" % [msg, expected, eps, actual])


func _test_telemetry_coordinate_mapping_and_angle_wrap() -> void:
	# Arrange
	var level: Dictionary = LevelDefinitions.get_level("calibration", 1001)
	var godot_pos := Vector2(20.0, -150.0)
	var godot_vel := Vector2(3.0, 7.0)
	var godot_rot: float = deg_to_rad(195.0)
	var godot_ang_vel: float = deg_to_rad(12.5)
	var wind_aero := Vector2(-500.0, 45.0)

	# Act
	var tel: Dictionary = SimState.build_telemetry(
		godot_pos,
		godot_vel,
		godot_rot,
		godot_ang_vel,
		82.5,
		4.0,
		wind_aero,
		132.0,
		240.0,
		260.0,
		level,
		42
	)

	# Assert
	_assert_near(tel["pos_x"], 20.0, 1e-6, "pos_x")
	_assert_near(tel["pos_y"], 150.0, 1e-6, "pos_y (+Y up)")
	_assert_near(tel["vx"], 3.0, 1e-6, "vx")
	_assert_near(tel["vy"], -7.0, 1e-6, "vy descending must be negative (+Y up)")
	_assert_near(tel["dy_to_pad"], float(level["pad_y"]) - 150.0, 1e-6, "dy_to_pad (+Y up)")
	_assert_near(tel["dx_to_pad"], float(level["pad_x"]) - 20.0, 1e-6, "dx_to_pad")
	_assert_near(tel["gravity"], -LevelDefinitions.GRAVITY_1G, 1e-6, "Level 1 gravity must be -1g (+Y up)")
	_assert_near(tel["wind_x"], -500.0, 1e-6, "wind_x")
	_assert_near(tel["wind_y"], 45.0, 1e-6, "wind_y (+Y up)")
	_assert_near(tel["angle"], -165.0, 1e-5, "angle 195 deg must wrap to -165 deg")
	_assert_near(tel["angular_vel"], 12.5, 1e-5, "angular_vel deg/s")
	_assert_near(tel["mass"], 1000.0, 1e-6, "mass constant")
	_assert_near(tel["max_thrust_up"], 18000.0, 1e-6, "max_thrust_up constant")
	_assert_near(tel["max_thrust_lat"], 4500.0, 1e-6, "max_thrust_lat constant")
	_assert_near(tel["max_ang_accel"], 90.0, 1e-6, "max_ang_accel constant")

	_assert_near(SimState.wrap_angle_deg(0.0), 0.0, 1e-6, "wrap 0")
	_assert_near(SimState.wrap_angle_deg(180.0), 180.0, 1e-6, "wrap +180")
	_assert_near(SimState.wrap_angle_deg(-180.0), -180.0, 1e-6, "wrap -180")
	_assert_near(SimState.wrap_angle_deg(-190.0), 170.0, 1e-6, "wrap -190 -> +170")
	_assert_near(SimState.wrap_angle_deg(360.0), 0.0, 1e-6, "wrap 360 -> 0")


func _test_boundary_safe_vy_exact_and_epsilon() -> void:
	# Arrange: Level 1 safe_vx=3.0, safe_vy=5.0, safe_angle=8.0
	var level: Dictionary = LevelDefinitions.get_level("calibration", 1001)
	var pad_x: float = float(level["pad_x"])
	var eps: float = 0.01

	# Act
	var exact_res: Dictionary = Scoring.evaluate_pad_touchdown(
		pad_x, 3.0, -5.0, 8.0, 80.0, SimState.INITIAL_FUEL, 0.0, 600, level, SimState.LANDER_HALF_WIDTH
	)
	var over_vy_res: Dictionary = Scoring.evaluate_pad_touchdown(
		pad_x, 3.0, -(5.0 + eps), 8.0, 80.0, SimState.INITIAL_FUEL, 0.0, 600, level, SimState.LANDER_HALF_WIDTH
	)
	var over_all_res: Dictionary = Scoring.evaluate_pad_touchdown(
		pad_x, 4.0, -7.0, 10.0, 80.0, SimState.INITIAL_FUEL, 0.0, 600, level, SimState.LANDER_HALF_WIDTH
	)

	# Assert
	_assert_eq(exact_res["status"], Scoring.STATUS_LANDED, "Exact safe tolerances must LAND")
	_assert_near(exact_res["touchdown_damage"], 0.0, 1e-9, "Exact safe tolerances must cause 0 damage")
	_assert_true(exact_res["clean_landing"], "Exact safe tolerances must be clean_landing")

	_assert_eq(over_vy_res["status"], Scoring.STATUS_LANDED, "safe_vy + eps must survive as rough landing")
	_assert_near(over_vy_res["touchdown_damage"], eps * 15.0, 1e-6, "safe_vy + eps damage = eps * 15")
	_assert_true(not over_vy_res["clean_landing"], "safe_vy + eps must not be clean_landing")

	_assert_near(over_all_res["touchdown_damage"], 50.0, 1e-6, "Combined excess damage formula")
	_assert_eq(over_all_res["status"], Scoring.STATUS_LANDED, "50.0 damage should still survive")


func _test_boundary_hull_damage_99_9_vs_100() -> void:
	# Arrange
	var level: Dictionary = LevelDefinitions.get_level("calibration", 1001)
	var pad_x: float = float(level["pad_x"])

	# Act
	var pad_99_9: Dictionary = Scoring.evaluate_pad_touchdown(
		pad_x, 0.0, -5.0, 0.0, 50.0, SimState.INITIAL_FUEL, 99.9, 600, level, SimState.LANDER_HALF_WIDTH
	)
	var pad_100_0: Dictionary = Scoring.evaluate_pad_touchdown(
		pad_x, 0.0, -5.0, 0.0, 50.0, SimState.INITIAL_FUEL, 100.0, 600, level, SimState.LANDER_HALF_WIDTH
	)
	var off_99_9: Dictionary = Scoring.evaluate_off_pad_contact(9.99, 0.0, 50, -100)
	var off_100_0: Dictionary = Scoring.evaluate_off_pad_contact(10.0, 0.0, 50, -100)

	# Assert
	_assert_eq(pad_99_9["status"], Scoring.STATUS_LANDED, "99.9% hull damage on pad must survive as LANDED")
	_assert_true(int(pad_99_9["score"]) >= 100, "Survived 99.9% rough landing must score >= 100")

	_assert_eq(pad_100_0["status"], Scoring.STATUS_DESTROYED, "100.0% hull damage on pad must be DESTROYED")
	_assert_eq(pad_100_0["score"], 0, "100.0% destroyed on pad must score 0")

	_assert_eq(off_99_9["status"], Scoring.STATUS_RUNNING, "99.9% off-pad hit must remain RUNNING")
	_assert_near(off_99_9["hull_damage"], 99.9, 1e-6, "Off-pad 9.99 speed * 10 = 99.9 damage")
	_assert_eq(off_100_0["status"], Scoring.STATUS_DESTROYED, "100.0% off-pad hit must be DESTROYED")
	_assert_eq(off_100_0["score"], 0, "100.0% destroyed off-pad must score 0")


func _test_boundary_pad_footprint_inside_vs_straddle() -> void:
	# Arrange
	var level: Dictionary = LevelDefinitions.get_level("calibration", 1001)
	var pad_x: float = float(level["pad_x"])
	var max_ok: float = float(level["pad_width"]) * 0.5 - SimState.LANDER_HALF_WIDTH

	# Act
	var inside_pos: Dictionary = Scoring.evaluate_pad_touchdown(
		pad_x + max_ok, 0.0, -2.0, 0.0, 90.0, SimState.INITIAL_FUEL, 0.0, 300, level, SimState.LANDER_HALF_WIDTH
	)
	var inside_neg: Dictionary = Scoring.evaluate_pad_touchdown(
		pad_x - max_ok, 0.0, -2.0, 0.0, 90.0, SimState.INITIAL_FUEL, 0.0, 300, level, SimState.LANDER_HALF_WIDTH
	)
	var straddle_pos: Dictionary = Scoring.evaluate_pad_touchdown(
		pad_x + max_ok + 0.01, 0.0, -2.0, 0.0, 90.0, SimState.INITIAL_FUEL, 0.0, 300, level, SimState.LANDER_HALF_WIDTH
	)
	var straddle_neg: Dictionary = Scoring.evaluate_pad_touchdown(
		pad_x - (max_ok + 0.01), 0.0, -2.0, 0.0, 90.0, SimState.INITIAL_FUEL, 0.0, 300, level, SimState.LANDER_HALF_WIDTH
	)

	# Assert
	_assert_true(inside_pos["on_pad_valid"], "pad_x + max_ok must be inside pad footprint")
	_assert_eq(inside_pos["status"], Scoring.STATUS_LANDED, "Inside +edge must LAND")
	_assert_true(inside_neg["on_pad_valid"], "pad_x - max_ok must be inside pad footprint")
	_assert_eq(inside_neg["status"], Scoring.STATUS_LANDED, "Inside -edge must LAND")

	_assert_true(not straddle_pos["on_pad_valid"], "+0.01 beyond edge must count as pad-edge straddle")
	_assert_eq(straddle_pos["status"], Scoring.STATUS_RUNNING, "Straddling +edge must not freeze-land")
	_assert_true(not straddle_neg["on_pad_valid"], "-0.01 beyond edge must count as pad-edge straddle")
	_assert_eq(straddle_neg["status"], Scoring.STATUS_RUNNING, "Straddling -edge must not freeze-land")


func _test_boundary_partial_fuel_scaling() -> void:
	# Arrange
	var cmd: Dictionary = ThrusterCommand.create(1.0, 0.5, 0.0, 1.0, 0.0)
	var dt: float = SimState.FIXED_DT
	var full_burn: float = (2.5 * 1.0 + 0.6 * 0.5 + 0.3 * 1.0) * dt
	var partial_fuel: float = full_burn * 0.4

	# Act
	var res_full: Dictionary = ThrusterCommand.apply_fuel_burn(cmd, 10.0, dt)
	var res_partial: Dictionary = ThrusterCommand.apply_fuel_burn(cmd, partial_fuel, dt)
	var res_empty: Dictionary = ThrusterCommand.apply_fuel_burn(cmd, 0.0, dt)
	var manual_fine: Dictionary = ThrusterCommand.from_manual_inputs(true, false, true, false, true, true)

	# Assert
	_assert_near(res_full["scale"], 1.0, 1e-9, "Sufficient fuel gives scale 1.0")
	_assert_near(res_full["fuel_remaining"], 10.0 - full_burn, 1e-9, "Exact full fuel deduction")

	_assert_near(res_partial["scale"], 0.4, 1e-9, "Partial tick must scale by fuel / burn_needed (0.4)")
	_assert_near(res_partial["fuel_remaining"], 0.0, 1e-9, "Partial tick must clamp fuel to 0.0")
	_assert_near(res_partial["effective"]["up"], 0.4, 1e-9, "Partial scaled up throttle")
	_assert_near(res_partial["effective"]["left"], 0.2, 1e-9, "Partial scaled left throttle")
	_assert_near(res_partial["effective"]["cw"], 0.4, 1e-9, "Partial scaled cw throttle")

	_assert_near(res_empty["scale"], 0.0, 1e-9, "Zero fuel gives scale 0.0")
	_assert_near(res_empty["effective"]["up"], 0.0, 1e-9, "Zero fuel zeros up throttle")
	_assert_near(manual_fine["up"], 0.25, 1e-9, "Fine thrust modifier maps held key to 0.25")


func _test_boundary_off_pad_bounce_cooldown() -> void:
	# Arrange & Act
	var hit_1: Dictionary = Scoring.evaluate_off_pad_contact(2.0, 0.0, 100, -1000)
	var hit_debounced_start: Dictionary = Scoring.evaluate_off_pad_contact(5.0, hit_1["hull_damage"], 101, hit_1["last_hit_tick"])
	var hit_debounced_edge: Dictionary = Scoring.evaluate_off_pad_contact(5.0, hit_1["hull_damage"], 109, hit_1["last_hit_tick"])
	var hit_after_cooldown: Dictionary = Scoring.evaluate_off_pad_contact(3.0, hit_1["hull_damage"], 110, hit_1["last_hit_tick"])

	# Assert
	_assert_true(not hit_1["debounced"], "Initial off-pad hit must not debounce")
	_assert_near(hit_1["hull_damage"], 20.0, 1e-6, "First hit damage = 2.0 * 10 = 20.0")
	_assert_true(hit_debounced_start["debounced"], "Hit at +1 tick must debounce")
	_assert_near(hit_debounced_start["hull_damage"], 20.0, 1e-6, "Debounced hit must add 0 damage")
	_assert_true(hit_debounced_edge["debounced"], "Hit at +9 ticks must still debounce (< 10 ticks)")
	_assert_true(not hit_after_cooldown["debounced"], "Hit at +10 ticks must apply after cooldown")
	_assert_near(hit_after_cooldown["hull_damage"], 50.0, 1e-6, "Second hit adds 3.0 * 10 = 30.0 (total 50.0)")


func _test_boundary_corridor_oob_and_timeout() -> void:
	# Arrange
	var level: Dictionary = LevelDefinitions.get_level("calibration", 1001)
	var c: Dictionary = level["corridor"]

	# Act
	var ok_tick: Dictionary = Scoring.check_corridor_or_timeout(float(c["max_x"]), float(c["max_y"]), 7199, level)
	var timeout_tick: Dictionary = Scoring.check_corridor_or_timeout(0.0, 100.0, 7200, level)
	var oob_left: Dictionary = Scoring.check_corridor_or_timeout(float(c["min_x"]) - 0.01, 100.0, 50, level)
	var oob_right: Dictionary = Scoring.check_corridor_or_timeout(float(c["max_x"]) + 0.01, 100.0, 50, level)
	var oob_ceiling: Dictionary = Scoring.check_corridor_or_timeout(0.0, float(c["max_y"]) + 0.01, 50, level)
	var oob_floor: Dictionary = Scoring.check_corridor_or_timeout(0.0, float(c["min_y"]) - 0.01, 50, level)

	# Assert
	_assert_true(not ok_tick["aborted"], "Exact corridor boundary at tick 7199 must remain RUNNING")
	_assert_true(timeout_tick["aborted"], "tick == 7200 must abort")
	_assert_eq(timeout_tick["status"], Scoring.STATUS_ABORTED, "Timeout status must be ABORTED")
	_assert_eq(timeout_tick["score"], 0, "Timeout score must be 0")

	for pair in [["left", oob_left], ["right", oob_right], ["ceiling", oob_ceiling], ["floor", oob_floor]]:
		var label: String = pair[0]
		var res: Dictionary = pair[1]
		_assert_true(res["aborted"], "OOB %s must abort" % label)
		_assert_eq(res["status"], Scoring.STATUS_ABORTED, "OOB %s status must be ABORTED" % label)
		_assert_eq(res["score"], 0, "OOB %s score must be 0" % label)


func _test_scoring_composite_formula_and_floor() -> void:
	# Arrange & Act
	var perfect: int = Scoring.compute_composite_score(0.0, 160.0, 100.0, 100.0, 0, 0.0)
	var mid_run: int = Scoring.compute_composite_score(40.0, 160.0, 50.0, 100.0, 1800, 10.0)
	var rough_floor: int = Scoring.compute_composite_score(80.0, 160.0, 0.0, 100.0, 3600, 99.9)
	var destroyed: int = Scoring.compute_composite_score(0.0, 160.0, 100.0, 100.0, 0, 100.0)

	# Assert
	_assert_eq(perfect, 1000, "Perfect touchdown must score 1000")
	_assert_eq(mid_run, 470, "Composite score formula must match exact weights")
	_assert_eq(rough_floor, 100, "Survived rough landing must floor at 100 pts")
	_assert_eq(destroyed, 0, "Destroyed lander must score 0")


func _test_deterministic_seed_generation_and_dual_rng() -> void:
	# Arrange & Act
	var layout_seed: int = WindModel.derive_stream_seed("takeoff_obstacle", 3037, "layout")
	var wind_seed: int = WindModel.derive_stream_seed("takeoff_obstacle", 3037, "wind")
	var other_lvl_seed: int = WindModel.derive_stream_seed("crosswind", 3037, "layout")

	var l3_a: Dictionary = LevelDefinitions.get_level("takeoff_obstacle", 3037)
	var l3_b: Dictionary = LevelDefinitions.get_level("takeoff_obstacle", 3037)
	var l3_c: Dictionary = LevelDefinitions.get_level("takeoff_obstacle", 8888)
	var l1_a: Dictionary = LevelDefinitions.get_level("calibration", 1001)
	var l1_b: Dictionary = LevelDefinitions.get_level("calibration", 7777)

	# Assert
	_assert_true(layout_seed != wind_seed, "layout_rng and wind_rng streams must be strictly separate")
	_assert_true(layout_seed != other_lvl_seed, "Stream seeds must vary by level_id")
	_assert_eq(l3_a["pad_x"], l3_b["pad_x"], "Same (level_id, seed) must generate identical pad_x")
	_assert_eq(l3_a["obstacles"], l3_b["obstacles"], "Same (level_id, seed) must generate identical obstacles")
	_assert_eq(l3_a["wind_zone"], l3_b["wind_zone"], "Same (level_id, seed) must generate identical wind_zone")
	_assert_true(
		l3_a["pad_x"] != l3_c["pad_x"] or l3_a["launch_pad_x"] != l3_c["launch_pad_x"],
		"Custom seeds must vary generated level layout"
	)
	_assert_true(
		l1_a["pad_x"] != l1_b["pad_x"] or l1_a["terrain_left"] != l1_b["terrain_left"],
		"Level 1 custom seeds must vary terrain/pad layout"
	)
	_assert_eq(LevelDefinitions.get_default_seed("calibration"), 1001, "Curated default seed for Level 1")
	_assert_eq(LevelDefinitions.get_default_seed("crosswind"), 2025, "Curated default seed for Level 2")
	_assert_eq(LevelDefinitions.get_default_seed("takeoff_obstacle"), 3037, "Curated default seed for Level 3")
	_assert_eq(LevelDefinitions.get_default_seed("triple_gate"), 4049, "Curated default seed for Level 4")


func _test_level_1_to_4_rules_and_safety_invariants() -> void:
	# Arrange & Act
	_assert_eq(LevelDefinitions.get_all_level_ids().size(), 4, "Prototype must expose Levels 1 through 4")
	_assert_true(LevelDefinitions.get_level("level_5_out_of_scope", 1).is_empty(), "Unknown level_id rejected")

	# Validate invariants across 30 seeds per level + curated defaults
	var seen_takeoff_wind: bool = false
	var seen_landing_wind: bool = false
	var seen_gate: bool = false
	var seen_spire: bool = false
	var seen_l4_takeoff_wind: bool = false
	var seen_l4_landing_wind: bool = false

	for level_id in LevelDefinitions.get_all_level_ids():
		var default_lvl: Dictionary = LevelDefinitions.get_level(level_id)
		var def_check: Dictionary = LevelDefinitions.validate_level_invariants(default_lvl)
		_assert_true(def_check["ok"], "%s default seed invariants: %s" % [level_id, str(def_check["errors"])])

		for s in range(1, 31):
			var lvl: Dictionary = LevelDefinitions.get_level(level_id, s)
			var inv: Dictionary = LevelDefinitions.validate_level_invariants(lvl)
			_assert_true(inv["ok"], "%s seed %d invariants: %s" % [level_id, s, str(inv["errors"])])

			if level_id == "calibration":
				_assert_near(lvl["gravity_g"], 1.0, 1e-6, "L1 must be 1g")
				_assert_near(lvl["gravity"], LevelDefinitions.GRAVITY_1G, 1e-6, "L1 gravity == 1g")
				_assert_true(float(lvl["elevation_span"]) >= 90.0, "L1 must have pronounced elevation changes")
				var w1 = WindModel.new()
				w1.configure(lvl["wind_mode"], s, level_id, lvl)
				_assert_eq(w1.sample_wind(150.0, 3.0, 0.0), Vector2.ZERO, "L1 wind must always be zero")
			elif level_id == "crosswind":
				_assert_near(lvl["gravity_g"], 3.0, 1e-6, "L2 must be 3g")
				_assert_near(lvl["gravity"], 3.0 * LevelDefinitions.GRAVITY_1G, 1e-6, "L2 gravity == 3g")
				var w2 = WindModel.new()
				w2.configure(lvl["wind_mode"], s, level_id, lvl)
				var s_low: Vector2 = w2.sample_wind(0.0, 0.0, float(lvl["pad_x"]))
				var s_high: Vector2 = w2.sample_wind(250.0, 12.0, -200.0)
				_assert_eq(s_low, s_high, "L2 crosswind must be steady")
				_assert_true(absf(s_low.x) >= 450.0 and absf(s_low.x) <= 750.0, "L2 wind_x within [450, 750] N")
				_assert_near(s_low.y, 0.0, 1e-9, "L2 wind_y must be 0")
			elif level_id == "takeoff_obstacle":
				_assert_true(bool(lvl["starts_on_launch_pad"]), "L3 must start on launch pad")
				_assert_true(not lvl["obstacles"].is_empty(), "L3 must include mid-course obstacle")
				var wz: String = str(lvl["wind_zone"])
				_assert_true(wz == "takeoff" or wz == "landing", "L3 wind_zone must be takeoff or landing")
				if wz == "takeoff":
					seen_takeoff_wind = true
				else:
					seen_landing_wind = true
				var kind: String = str(lvl["obstacle_meta"]["kind"])
				if kind == "gate":
					seen_gate = true
				elif kind == "spire":
					seen_spire = true

				var w3 = WindModel.new()
				w3.configure(lvl["wind_mode"], s, level_id, lvl)
				var active_x: float = float(lvl["launch_pad_x"]) if wz == "takeoff" else float(lvl["pad_x"])
				var calm_x: float = float(lvl["pad_x"]) if wz == "takeoff" else float(lvl["launch_pad_x"])
				var strong_sample: Vector2 = w3.sample_wind(160.0, 0.0, active_x)
				var calm_sample: Vector2 = w3.sample_wind(160.0, 0.0, calm_x)
				var st3: String = w3.get_direction_state()
				_assert_true(st3 in WindModel.DIRECTION_STATES, "L3 wind direction state must be valid")
				if st3 == WindModel.DIR_CALM:
					_assert_eq(strong_sample, Vector2.ZERO, "L3 calm wind state must produce zero vector")
				else:
					_assert_true(strong_sample.length() >= 550.0, "L3 active localized wind must be strong at active pad zone (state=%s, mag=%.1f)" % [st3, strong_sample.length()])
					var low3: Vector2 = w3.sample_wind(20.0, 0.0, active_x)
					var high3: Vector2 = w3.sample_wind(340.0, 0.0, active_x)
					_assert_true(low3.distance_to(high3) > 10.0, "L3 active localized wind must exhibit altitude shear")
				_assert_eq(calm_sample, Vector2.ZERO, "L3 localized wind must be calm at the opposite pad")
			elif level_id == "triple_gate":
				_assert_true(bool(lvl["starts_on_launch_pad"]), "L4 must start on launch pad")
				_assert_true(lvl.has("gates") and lvl["gates"].size() == 3, "L4 must define exactly 3 gates")
				var v_count: int = 0
				var h_count: int = 0
				for gate in lvl["gates"]:
					if str(gate.get("kind", "")) == "vertical":
						v_count += 1
					elif str(gate.get("kind", "")) == "horizontal":
						h_count += 1
				_assert_eq(v_count, 1, "L4 must contain exactly 1 vertical gate")
				_assert_eq(h_count, 2, "L4 must contain exactly 2 horizontal gates")
				var wz4: String = str(lvl["wind_zone"])
				_assert_true(wz4 == "takeoff" or wz4 == "landing", "L4 wind_zone must be takeoff or landing")
				if wz4 == "takeoff":
					seen_l4_takeoff_wind = true
				else:
					seen_l4_landing_wind = true
				var w4 = WindModel.new()
				w4.configure(lvl["wind_mode"], s, level_id, lvl)
				var active_x4: float = float(lvl["launch_pad_x"]) if wz4 == "takeoff" else float(lvl["pad_x"])
				var calm_x4: float = float(lvl["pad_x"]) if wz4 == "takeoff" else float(lvl["launch_pad_x"])
				var strong4: Vector2 = w4.sample_wind(160.0, 0.0, active_x4)
				var calm4: Vector2 = w4.sample_wind(160.0, 0.0, calm_x4)
				var st4: String = w4.get_direction_state()
				_assert_true(st4 in WindModel.DIRECTION_STATES, "L4 wind direction state must be valid")
				if st4 == WindModel.DIR_CALM:
					_assert_eq(strong4, Vector2.ZERO, "L4 calm wind state must produce zero vector")
				else:
					_assert_true(strong4.length() >= 550.0, "L4 active localized wind must be strong at active pad zone (state=%s, mag=%.1f)" % [st4, strong4.length()])
					var low4: Vector2 = w4.sample_wind(20.0, 0.0, active_x4)
					var high4: Vector2 = w4.sample_wind(340.0, 0.0, active_x4)
					_assert_true(low4.distance_to(high4) > 10.0, "L4 active localized wind must exhibit altitude shear")
				_assert_eq(calm4, Vector2.ZERO, "L4 localized wind must be calm at opposite pad")
				_assert_true(
					float(lvl["initial_fuel"]) >= LevelDefinitions.MIN_INITIAL_FUEL and float(lvl["initial_fuel"]) <= LevelDefinitions.MAX_INITIAL_FUEL,
					"L4 dynamic initial_fuel must stay within configured bounds"
				)

	# Verify all 9 directional wind states occur across seeds 1..60 on both Levels 3 and 4
	for hard_id in ["takeoff_obstacle", "triple_gate"]:
		var seen_dirs: Dictionary = {}
		for s in range(1, 61):
			var hlvl: Dictionary = LevelDefinitions.get_level(hard_id, s)
			var hw = WindModel.new()
			hw.configure(hlvl["wind_mode"], s, hard_id, hlvl)
			seen_dirs[hw.get_direction_state()] = true
		_assert_eq(seen_dirs.size(), 9, "%s must generate all 9 directional wind states across seeds 1..60" % hard_id)

	_assert_true(seen_takeoff_wind and seen_landing_wind, "L3 seeds must generate both takeoff and landing localized wind zones")
	_assert_true(seen_gate and seen_spire, "L3 seeds must generate both gate and spire obstacle types")
	_assert_true(seen_l4_takeoff_wind and seen_l4_landing_wind, "L4 seeds must generate both takeoff and landing localized wind zones")


func _test_level_3_liftoff_safeguard_and_hazards() -> void:
	# Arrange: Level 3 starts with feet flush on launch pad
	var runner = SimState.new()
	_assert_true(runner.start("takeoff_obstacle", 3037)["ok"], "Level 3 should start cleanly")
	_assert_eq(runner.liftoff_state, Scoring.LIFTOFF_ON_LAUNCH_PAD, "Level 3 must begin in ON_LAUNCH_PAD phase")

	# Act 1: Sit on launch pad with zero thrust for 30 ticks (tick 0..29)
	for _t in range(30):
		runner.step_with_command(ThrusterCommand.zero())

	# Assert 1: Zero false LANDED, zero false off-pad bounce/impact damage!
	_assert_eq(runner.status, Scoring.STATUS_RUNNING, "Resting on launch pad must NEVER falsely trigger LANDED")
	_assert_eq(runner.liftoff_state, Scoring.LIFTOFF_ON_LAUNCH_PAD, "Without thrust, liftoff_state remains ON_LAUNCH_PAD")
	_assert_near(runner.hull_damage, 0.0, 1e-9, "Launch pad contact prior to liftoff must inflict 0 damage")

	# Act 2: Apply vertical thrust to lift off and clear launch pad
	for _t in range(180):
		if runner.liftoff_state == Scoring.LIFTOFF_CLEARED:
			break
		runner.step_with_command(ThrusterCommand.create(0.85, 0.0, 0.0, 0.0, 0.0))

	# Assert 2: Lander lifts off cleanly with zero launch-contact damage
	_assert_eq(runner.liftoff_state, Scoring.LIFTOFF_CLEARED, "Upward thrust must transition liftoff_state to CLEARED")
	_assert_eq(runner.status, Scoring.STATUS_RUNNING, "Clean liftoff remains RUNNING")
	_assert_near(runner.hull_damage, 0.0, 1e-9, "Clean liftoff separation must incur 0 damage")

	# Act 3: Verify real obstacle hazard still triggers damage/destruction
	var hazard_runner = SimState.new()
	_assert_true(hazard_runner.start("takeoff_obstacle", 3037)["ok"], "Obstacle hazard runner start")
	var obs: Dictionary = hazard_runner.level["obstacles"][0]
	# Position lander 0.1 units left of obstacle moving fast (20 u/s -> +0.333 u in 1 tick) into it
	var approach_aero := Vector2(float(obs["center_x"]) - float(obs["width"]) * 0.5 - SimState.LANDER_HALF_WIDTH - 0.1, float(obs["center_y"]))
	hazard_runner.godot_pos = SimState.aero_to_godot_pos(approach_aero)
	hazard_runner.godot_vel = Vector2(20.0, 0.0)
	hazard_runner.step_with_command(ThrusterCommand.zero())

	# Assert 3: High-speed obstacle impact destroys lander even if liftoff_state wasn't cleared
	_assert_eq(hazard_runner.status, Scoring.STATUS_DESTROYED, "High-speed obstacle collision must DESTROY lander")
	_assert_eq(hazard_runner.score, 0, "Obstacle crash must score 0")


func _test_level_3_takeoff_obstacle_landing_flow() -> void:
	# Arrange: Find one seed with takeoff wind and one seed with landing wind
	var takeoff_seed: int = -1
	var landing_seed: int = -1
	for s in range(1, 50):
		var lvl: Dictionary = LevelDefinitions.get_level("takeoff_obstacle", s)
		if lvl["wind_zone"] == "takeoff" and takeoff_seed < 0:
			takeoff_seed = s
		elif lvl["wind_zone"] == "landing" and landing_seed < 0:
			landing_seed = s
		if takeoff_seed > 0 and landing_seed > 0:
			break

	_assert_true(takeoff_seed > 0 and landing_seed > 0, "Must find both takeoff and landing wind seeds")

	for test_seed in [takeoff_seed, landing_seed]:
		var lvl: Dictionary = LevelDefinitions.get_level("takeoff_obstacle", test_seed)
		var pass_y: float = float(lvl["obstacle_meta"]["target_pass_y"])
		var obs_x: float = float(lvl["obstacle_meta"]["x"])

		# Build a clean 3-phase DSL autopilot: takeoff climb -> obstacle pass -> pad descent
		var l3_script: String = """
fn on_tick() {
	let target_y = %.1f
	let obs_x = %.1f
	let abs_dx = abs(dx_to_pad)

	let target_vy = -2.0
	let target_vx = 0.0

	if pos_x < obs_x + 55.0 {
		# Phase 1 & 2: Climb to obstacle corridor height and traverse past/through obstacle
		let y_err = target_y - pos_y
		target_vy = clamp(y_err * 0.35, -14.0, 22.0)
		if abs(y_err) < 40.0 {
			target_vx = 24.0
		} else {
			target_vx = 4.0
		}
	} else {
		# Phase 3: Align over target pad and descend safely
		let max_v = 22.0
		if abs_dx < 40.0 {
			max_v = 8.0
		}
		target_vx = clamp(dx_to_pad * 0.28, -max_v, max_v)
		if abs_dx > 28.0 {
			target_vy = clamp((pad_y + 90.0 - pos_y) * 0.25, -10.0, 12.0)
		} elif altitude > 60.0 {
			target_vy = -14.0
		} elif altitude > 18.0 {
			target_vy = -5.0
		} else {
			target_vy = -2.0
		}
	}

	let hover_up = (-gravity * mass - wind_y) / max_thrust_up
	let up_cmd = clamp(hover_up + (target_vy - vy) * 0.22, 0.0, 1.0)

	let lat_accel = (target_vx - vx) * 1.8 - (wind_x / mass)
	let lat_norm = (lat_accel * mass) / max_thrust_lat
	let right_cmd = clamp(lat_norm, 0.0, 1.0)
	let left_cmd = clamp(-lat_norm, 0.0, 1.0)

	let rot_cmd = (-angle * 0.10) - (angular_vel * 0.05)
	let cw_cmd = clamp(rot_cmd, 0.0, 1.0)
	let ccw_cmd = clamp(-rot_cmd, 0.0, 1.0)

	set_thrust(up_cmd, left_cmd, right_cmd, cw_cmd, ccw_cmd)
}
""" % [pass_y, obs_x]

		var runner = SimState.new()
		_assert_true(runner.start("takeoff_obstacle", test_seed, l3_script)["ok"], "L3 autopilot start seed %d" % test_seed)
		for _t in range(4500):
			if runner.status != Scoring.STATUS_RUNNING:
				break
			runner.step_with_script()
		var summary: Dictionary = runner.get_summary()
		_assert_eq(summary["liftoff_state"], Scoring.LIFTOFF_CLEARED, "L3 seed %d must clear liftoff" % test_seed)
		_assert_eq(summary["status"], Scoring.STATUS_LANDED, "L3 seed %d (%s wind) must LAND cleanly" % [test_seed, lvl["wind_zone"]])
		_assert_true(int(summary["score"]) >= 100, "L3 seed %d landed score >= 100" % test_seed)


func _test_level_4_triple_gate_sensors_and_starter_verified() -> void:
	# Arrange: Check vertical-gate metadata and sensor geometry on default seed 4049
	var lvl_def: Dictionary = LevelDefinitions.get_level("triple_gate", 4049)
	var gates: Array = lvl_def.get("gates", [])
	_assert_eq(gates.size(), 3, "Level 4 default seed must expose 3 gates")
	if gates.size() < 3:
		return
	var vgate: Dictionary = gates[0]
	var ap_x: float = float(vgate.get("aperture_x", vgate.get("center_x", 0.0)))
	var shelf_top_y: float = float(vgate.get("shelf_top_y", float(vgate.get("y", 0.0)) + 17.0))
	var below_pos := Vector2(float(lvl_def["launch_pad_x"]), float(lvl_def["launch_pad_y"]) + SimState.LANDER_HALF_HEIGHT)
	var above_pos := Vector2(ap_x, shelf_top_y + 40.0)
	var sensor_below: Dictionary = SimState.sample_vgate_sensor_aero(below_pos, lvl_def)
	var sensor_above: Dictionary = SimState.sample_vgate_sensor_aero(above_pos, lvl_def)

	_assert_eq(str(vgate.get("kind", "")), "vertical", "First gate metadata kind must be vertical")
	_assert_true(vgate.has("aperture_x") and vgate.has("aperture_width") and vgate.has("shelf_top_y"), "Vertical gate metadata must include aperture_x, aperture_width, and shelf_top_y")
	_assert_true(float(sensor_below["vgate_dist"]) < 999.0, "vgate_dist must detect overhead vertical gate from launch pad")
	_assert_true(float(sensor_below["vgate_width"]) >= 100.0, "vgate_width must report valid aperture width")
	_assert_near(float(sensor_above["vgate_dist"]), 1000.0, 1e-6, "vgate_dist must report 1000.0 once cleared above shelf")

	# Pick default seed (landing wind) plus first custom takeoff-wind seed
	var takeoff_seed: int = -1
	for s in range(1, 31):
		var cand: Dictionary = LevelDefinitions.get_level("triple_gate", s)
		if str(cand.get("wind_zone", "")) == "takeoff":
			takeoff_seed = s
			break
	_assert_true(takeoff_seed > 0, "Must find a Level 4 seed with takeoff localized wind")
	if takeoff_seed <= 0:
		return

	# Act & Assert: LEVEL_4_STARTER must complete cleanly with 0% hull damage and VERIFIED parity
	for test_seed in [4049, takeoff_seed]:
		var runner = SimState.new()
		var start_res: Dictionary = runner.start("triple_gate", test_seed, StarterTemplate.LEVEL_4_STARTER)
		_assert_true(start_res["ok"], "L4 starter compiles on seed %d" % test_seed)
		for _t in range(LevelDefinitions.MAX_TICKS + 1):
			if runner.status != Scoring.STATUS_RUNNING:
				break
			runner.step_with_script()
		var summary: Dictionary = runner.get_summary()
		var ver: Dictionary = ScoreVerifier.verify_run(runner.build_verification_record())
		_assert_eq(summary["liftoff_state"], Scoring.LIFTOFF_CLEARED, "L4 seed %d must clear liftoff" % test_seed)
		_assert_eq(summary["status"], Scoring.STATUS_LANDED, "L4 seed %d must LAND cleanly" % test_seed)
		_assert_near(float(summary["hull_damage"]), 0.0, 1e-6, "L4 seed %d starter must finish with 0%% hull damage" % test_seed)
		_assert_true(int(summary["score"]) >= 500, "L4 seed %d landed score >= 500" % test_seed)
		_assert_true(runner.vm.get_fault_log().is_empty(), "L4 seed %d starter must incur zero VM faults" % test_seed)
		_assert_eq(ver["verdict"], ScoreVerifier.RESULT_VERIFIED, "L4 seed %d starter must verify as VERIFIED" % test_seed)


func _test_deterministic_xy_lidar_terrain_and_obstacles() -> void:
	# Arrange: Find a Level 3 gate seed so we test horizontal obstacle, downward terrain, and overhead pylon lidars
	var gate_seed: int = -1
	for s in range(1, 50):
		var cand: Dictionary = LevelDefinitions.get_level("takeoff_obstacle", s)
		if str(cand["obstacle_meta"]["kind"]) == "gate":
			gate_seed = s
			break
	_assert_true(gate_seed > 0, "Must locate a Level 3 gate seed for lidar test")
	if gate_seed <= 0:
		return

	var level: Dictionary = LevelDefinitions.get_level("takeoff_obstacle", gate_seed)
	var lower_obs: Dictionary = level["obstacles"][0]
	var upper_obs: Dictionary = level["obstacles"][1]
	var obs_left_face: float = float(lower_obs["center_x"]) - float(lower_obs["width"]) * 0.5
	var lower_top: float = float(lower_obs["center_y"]) + float(lower_obs["height"]) * 0.5
	var upper_bottom: float = float(upper_obs["center_y"]) - float(upper_obs["height"]) * 0.5

	# Position 1: Directly left of lower pylon by exactly 80.0 units from right hull edge
	var pos_in_front := Vector2(obs_left_face - SimState.LANDER_HALF_WIDTH - 80.0, float(lower_obs["center_y"]))
	var lidar_front_a: Dictionary = SimState.sample_axis_lidar_aero(pos_in_front, float(level["pad_x"]) - pos_in_front.x, level)
	var lidar_front_b: Dictionary = SimState.sample_axis_lidar_aero(pos_in_front, float(level["pad_x"]) - pos_in_front.x, level)

	# Position 2: Centered inside the gate gap between lower_top and upper_bottom
	var mid_gap_y: float = (lower_top + upper_bottom) * 0.5
	var pos_in_gap := Vector2(float(lower_obs["center_x"]), mid_gap_y)
	var lidar_gap: Dictionary = SimState.sample_axis_lidar_aero(pos_in_gap, float(level["pad_x"]) - pos_in_gap.x, level)

	# Position 3: Verify DSL script can read all 5 lidar telemetry identifiers cleanly
	var lidar_dsl: String = """
let rx = 0.0
let ry = 0.0
let rl = 0.0
let rr = 0.0
let ru = 0.0
fn on_tick() {
	rx = lidar_x
	ry = lidar_y
	rl = lidar_left
	rr = lidar_right
	ru = lidar_up
	set_thrust(0.0, 0.0, 0.0, 0.0, 0.0)
}
"""
	var runner = SimState.new()
	_assert_true(runner.start("takeoff_obstacle", gate_seed, lidar_dsl)["ok"], "Lidar DSL script must compile and start cleanly")
	runner.godot_pos = SimState.aero_to_godot_pos(pos_in_front)
	runner.step_with_script()
	var vm_vars: Dictionary = runner.vm.get_persistent_vars()

	# Assert
	_assert_eq(lidar_front_a, lidar_front_b, "Axis lidar sampling must be 100% deterministic")
	_assert_near(float(lidar_front_a["lidar_right"]), 80.0, 1e-3, "lidar_right must match exact 80.0 distance to obstacle face")
	_assert_near(float(lidar_front_a["lidar_x"]), 80.0, 1e-3, "lidar_x forward toward pad must match lidar_right (80.0)")
	_assert_near(float(vm_vars["rx"]), 80.0, 1e-3, "VM telemetry lidar_x must equal 80.0")
	_assert_near(float(vm_vars["rr"]), 80.0, 1e-3, "VM telemetry lidar_right must equal 80.0")
	_assert_true(float(vm_vars["ry"]) >= 0.0 and float(vm_vars["ry"]) <= SimState.LIDAR_MAX_RANGE, "lidar_y clamped to [0, 1000]")
	_assert_true(float(vm_vars["rl"]) >= 0.0 and float(vm_vars["rl"]) <= SimState.LIDAR_MAX_RANGE, "lidar_left clamped to [0, 1000]")
	_assert_true(float(vm_vars["ru"]) >= 0.0 and float(vm_vars["ru"]) <= SimState.LIDAR_MAX_RANGE, "lidar_up clamped to [0, 1000]")

	var expected_down_gap: float = (mid_gap_y - SimState.LANDER_HALF_HEIGHT) - lower_top
	var expected_up_gap: float = upper_bottom - (mid_gap_y + SimState.LANDER_HALF_HEIGHT)
	_assert_near(float(lidar_gap["lidar_y"]), expected_down_gap, 1e-3, "lidar_y inside gate gap matches distance to lower pylon")
	_assert_near(float(lidar_gap["lidar_up"]), expected_up_gap, 1e-3, "lidar_up inside gate gap matches distance to upper pylon")


func _test_deterministic_dynamic_fuel_scaling_and_verifier_parity() -> void:
	# Arrange & Act
	var l1_a: Dictionary = LevelDefinitions.get_level("calibration", 1001)
	var l1_b: Dictionary = LevelDefinitions.get_level("calibration", 1001)
	var l2_def: Dictionary = LevelDefinitions.get_level("crosswind", 2025)
	var l3_def: Dictionary = LevelDefinitions.get_level("takeoff_obstacle", 3037)

	# Assert determinism & physics-informed scaling across levels
	_assert_eq(l1_a["initial_fuel"], l1_b["initial_fuel"], "Same (level_id, seed) must produce identical initial_fuel")
	_assert_true(float(l1_a["initial_fuel"]) >= LevelDefinitions.MIN_INITIAL_FUEL, "L1 initial_fuel >= MIN")
	_assert_true(float(l2_def["initial_fuel"]) > float(l1_a["initial_fuel"]), "L2 (3g + crosswind) must scale higher initial_fuel than L1 (1g calm)")
	_assert_true(float(l3_def["initial_fuel"]) > float(l1_a["initial_fuel"]), "L3 (takeoff + obstacle + localized wind) must scale higher initial_fuel than L1")

	# Verify fuel varies deterministically across different seeds on Level 2 & Level 3
	var seen_l2_fuels: Dictionary = {}
	for s in range(1, 21):
		var lvl: Dictionary = LevelDefinitions.get_level("crosswind", s)
		seen_l2_fuels[lvl["initial_fuel"]] = true
	_assert_true(seen_l2_fuels.size() >= 3, "Dynamic fuel should vary across seed-generated layouts/winds")

	# Verify SimState initializes fuel from level["initial_fuel"] and ScoreVerifier returns VERIFIED on L2 (3g)
	var runner = SimState.new()
	_assert_true(runner.start("crosswind", 2025, StarterTemplate.LEVEL_2_STARTER)["ok"], "L2 dynamic fuel run start")
	_assert_near(runner.initial_fuel, float(l2_def["initial_fuel"]), 1e-9, "SimState initial_fuel matches level config")
	_assert_near(runner.fuel, float(l2_def["initial_fuel"]), 1e-9, "SimState starting fuel matches initial_fuel")

	for _t in range(LevelDefinitions.MAX_TICKS + 1):
		if runner.status != Scoring.STATUS_RUNNING:
			break
		runner.step_with_script()

	var rec: Dictionary = runner.build_verification_record()
	var ver: Dictionary = ScoreVerifier.verify_run(rec)
	_assert_eq(rec["status"], Scoring.STATUS_LANDED, "L2 starter must LAND with dynamic fuel")
	_assert_near(float(rec["initial_fuel"]), float(l2_def["initial_fuel"]), 1e-9, "Verification record carries dynamic initial_fuel")
	_assert_eq(ver["verdict"], ScoreVerifier.RESULT_VERIFIED, "Dynamic-fuel run must verify as VERIFIED")


func _test_blind_autopilot_sensors_and_gate_navigation() -> void:
	# Arrange: Find a Level 3 gate seed and verify sensor readings on both Level 1 (open) and Level 3 (gate)
	var l1: Dictionary = LevelDefinitions.get_level("calibration", 1001)
	var l1_obs: Dictionary = SimState.sample_obstacle_sensor_aero(l1["spawn_pos"], float(l1["pad_x"]) - float(l1["spawn_pos"].x), l1)
	_assert_near(float(l1_obs["obstacle_dist"]), SimState.LIDAR_MAX_RANGE, 1e-6, "L1 with no obstacles reports obstacle_dist=1000")
	_assert_near(float(l1_obs["obstacle_gap_height"]), SimState.LIDAR_MAX_RANGE, 1e-6, "L1 reports wide-open obstacle_gap_height=1000")

	var gate_seed: int = -1
	for s in range(1, 50):
		var cand: Dictionary = LevelDefinitions.get_level("takeoff_obstacle", s)
		if str(cand["obstacle_meta"]["kind"]) == "gate":
			gate_seed = s
			break
	_assert_true(gate_seed > 0, "Must locate a Level 3 gate seed")
	if gate_seed <= 0:
		return

	var gate_lvl: Dictionary = LevelDefinitions.get_level("takeoff_obstacle", gate_seed)
	var lower_obs: Dictionary = gate_lvl["obstacles"][0]
	var upper_obs: Dictionary = gate_lvl["obstacles"][1]
	var expected_gap_lo: float = float(lower_obs["center_y"]) + float(lower_obs["height"]) * 0.5
	var expected_gap_hi: float = float(upper_obs["center_y"]) - float(upper_obs["height"]) * 0.5
	var expected_gap_mid: float = (expected_gap_lo + expected_gap_hi) * 0.5

	# Act 1: Sample telemetry at launch pad (facing right toward gate and target pad)
	var runner = SimState.new()
	_assert_true(runner.start("takeoff_obstacle", gate_seed, StarterTemplate.LEVEL_3_STARTER)["ok"], "Blind autopilot start on gate seed")
	var tel0: Dictionary = runner._sample_telemetry()

	# Assert 1: Blind sensor fields match exact geometry
	var expected_lidar_y: float = float(tel0["lidar_up"]) if float(tel0["dy_to_pad"]) > 0.0 else float(tel0["lidar_down"])
	_assert_near(float(tel0["lidar_y"]), expected_lidar_y, 1e-9, "lidar_y must align with lidar_up when dy_to_pad > 0 else lidar_down")
	_assert_near(float(tel0["dy_to_pad"]), float(gate_lvl["pad_y"]) - float(tel0["pos_y"]), 1e-6, "dy_to_pad signed vertical delta")
	_assert_true(float(tel0["obstacle_dist"]) > 0.0 and float(tel0["obstacle_dist"]) < 900.0, "Gate obstacle must be detected ahead from launch pad")
	_assert_near(float(tel0["obstacle_gap_height"]), expected_gap_hi - expected_gap_lo, 1e-3, "obstacle_gap_height matches gate vertical gap")
	_assert_near(float(tel0["obstacle_gap_y"]), expected_gap_mid, 1e-3, "obstacle_gap_y matches gate gap center")
	_assert_near(float(tel0["obstacle_gap_dy"]), expected_gap_mid - float(tel0["pos_y"]), 1e-3, "obstacle_gap_dy signed delta to gap center")

	# Act 2: Fly completely blind using LEVEL_3_STARTER (only sensors, zero hardcoded coordinates)
	for _t in range(LevelDefinitions.MAX_TICKS + 1):
		if runner.status != Scoring.STATUS_RUNNING:
			break
		runner.step_with_script()
	var summary: Dictionary = runner.get_summary()
	var ver: Dictionary = ScoreVerifier.verify_run(runner.build_verification_record())

	# Assert 2: Blind autopilot clears liftoff, threads the gate with 0% damage, lands, and verifies as VERIFIED
	_assert_eq(summary["liftoff_state"], Scoring.LIFTOFF_CLEARED, "Blind autopilot must clear liftoff")
	_assert_eq(summary["status"], Scoring.STATUS_LANDED, "Blind autopilot must LAND on gate seed %d" % gate_seed)
	_assert_near(float(summary["hull_damage"]), 0.0, 1e-9, "Blind autopilot must thread gate with 0% hull damage")
	_assert_eq(ver["verdict"], ScoreVerifier.RESULT_VERIFIED, "Blind autopilot run must verify as VERIFIED")


func _test_manual_shift_hold_limiter_behavior() -> void:
	# Arrange & Act: Hold SHIFT -> 25% limiter; release SHIFT -> immediate 100% restore
	var held: Dictionary = ThrusterCommand.from_manual_inputs(true, true, false, true, false, true)
	var released: Dictionary = ThrusterCommand.from_manual_inputs(true, true, false, true, false, false)

	# Assert
	_assert_near(float(held["up"]), 0.25, 1e-9, "Holding SHIFT limits up thrust to 25%")
	_assert_near(float(held["left"]), 0.25, 1e-9, "Holding SHIFT limits left thrust to 25%")
	_assert_near(float(held["cw"]), 0.25, 1e-9, "Holding SHIFT limits cw thrust to 25%")
	_assert_near(float(held["right"]), 0.0, 1e-9, "Unpressed thruster stays 0.0 while holding SHIFT")

	_assert_near(float(released["up"]), 1.0, 1e-9, "Releasing SHIFT immediately restores 100% up thrust")
	_assert_near(float(released["left"]), 1.0, 1e-9, "Releasing SHIFT immediately restores 100% left thrust")
	_assert_near(float(released["cw"]), 1.0, 1e-9, "Releasing SHIFT immediately restores 100% cw thrust")


func _test_full_360_spin_in_flight_and_upright_landing() -> void:
	# Arrange & Act 1: Direct Scoring angle-wrapping unit boundary checks
	var dmg_pos_360: float = Scoring.compute_touchdown_damage(0.0, -2.0, 360.0, 3.0, 5.0, 8.0)
	var dmg_neg_360: float = Scoring.compute_touchdown_damage(0.0, -2.0, -360.0, 3.0, 5.0, 8.0)
	var dmg_720: float = Scoring.compute_touchdown_damage(0.0, -2.0, 720.0, 3.0, 5.0, 8.0)
	var dmg_365: float = Scoring.compute_touchdown_damage(0.0, -2.0, 365.0, 3.0, 5.0, 8.0)
	var dmg_375: float = Scoring.compute_touchdown_damage(0.0, -2.0, 375.0, 3.0, 5.0, 8.0)

	# Assert 1: 360/-360/720/365 deg wrap within safe_angle (8 deg) -> 0 damage; 375 -> 15 deg -> (15-8)*4 = 28 damage
	_assert_near(dmg_pos_360, 0.0, 1e-9, "+360 deg touchdown must incur 0 angle damage")
	_assert_near(dmg_neg_360, 0.0, 1e-9, "-360 deg touchdown must incur 0 angle damage")
	_assert_near(dmg_720, 0.0, 1e-9, "+720 deg touchdown must incur 0 angle damage")
	_assert_near(dmg_365, 0.0, 1e-9, "+365 deg (= +5 deg) touchdown within safe_angle must incur 0 damage")
	_assert_near(dmg_375, 28.0, 1e-6, "+375 deg (= +15 deg) touchdown must incur (15-8)*4 = 28 damage")

	# Arrange & Act 2: Complete a full 360 deg spin in free flight then land upright on Level 1 pad
	var runner = SimState.new()
	_assert_true(runner.start("calibration", 1001)["ok"], "360 spin flight start")
	var pad_x: float = float(runner.level["pad_x"])
	var pad_y: float = float(runner.level["pad_y"])
	# Start hovering cleanly over pad center at height 160 so we can spin 360 deg and touch down upright
	runner.godot_pos = SimState.aero_to_godot_pos(Vector2(pad_x, pad_y + 160.0))
	runner.godot_vel = Vector2.ZERO
	runner.godot_rot = 0.0
	runner.godot_ang_vel = 0.0

	# Spin CW at 90 deg/s^2 for 120 ticks (2s -> 180 deg, ang_vel = 180 deg/s), then brake CCW for 120 ticks (2s -> 360 deg, ang_vel = 0)!
	for t in range(240):
		var cw_val: float = 1.0 if t < 120 else 0.0
		var ccw_val: float = 1.0 if t >= 120 else 0.0
		# Keep lander centered vertically above pad during spin (only apply tiny hover when upright)
		var up_val: float = 0.35 if absf(SimState.godot_rot_to_aero_angle_deg(runner.godot_rot)) < 30.0 else 0.0
		runner.step_with_command(ThrusterCommand.create(up_val, 0.0, 0.0, cw_val, ccw_val))

	var rot_after_spin_deg: float = rad_to_deg(runner.godot_rot)
	var damage_after_spin: float = runner.hull_damage

	# Gently descend upright at -3.5 u/s (< safe_vy=5.0) to touch down on pad while raw godot_rot stays near +360 deg (TAU)
	for _t in range(3000):
		if runner.status != Scoring.STATUS_RUNNING:
			break
		var tel: Dictionary = runner._sample_telemetry()
		var hover_up: float = (-float(tel["gravity"]) * SimState.MASS) / SimState.MAX_THRUST_UP
		var up_cmd: float = clampf(hover_up + (-3.5 - float(tel["vy"])) * 0.28, 0.0, 1.0)
		var lat_norm: float = ((clampf(float(tel["dx_to_pad"]) * 0.3, -6.0, 6.0) - float(tel["vx"])) * 1.5 * SimState.MASS) / SimState.MAX_THRUST_LAT
		var rot_cmd: float = (-float(tel["angle"]) * 0.12) - (float(tel["angular_vel"]) * 0.06)
		runner.step_with_command(ThrusterCommand.create(
			up_cmd,
			clampf(-lat_norm, 0.0, 1.0),
			clampf(lat_norm, 0.0, 1.0),
			clampf(rot_cmd, 0.0, 1.0),
			clampf(-rot_cmd, 0.0, 1.0)
		))

	# Assert 2: Full 360 deg spin completed with 0 flight damage AND clean 0-damage upright landing!
	_assert_true(rot_after_spin_deg >= 355.0, "Lander must have rotated through a full 360 deg spin (got %.1f deg)" % rot_after_spin_deg)
	_assert_near(damage_after_spin, 0.0, 1e-9, "Rotating 360 deg in free flight must deal 0 hull damage")
	_assert_eq(runner.status, Scoring.STATUS_LANDED, "Upright landing after 360 deg spin must succeed as LANDED")
	_assert_near(runner.hull_damage, 0.0, 1e-9, "Landing upright at ~360 deg must incur 0 angle-excess hull damage")


func _test_score_verification_verified_and_mismatch() -> void:
	# Arrange & Act 1: Autopilot run -> VERIFIED
	var auto_runner = SimState.new()
	_assert_true(auto_runner.start("calibration", 1001, StarterTemplate.LEVEL_1_STARTER)["ok"], "Auto verify start")
	for _t in range(4500):
		if auto_runner.status != Scoring.STATUS_RUNNING:
			break
		auto_runner.step_with_script()
	var auto_record: Dictionary = auto_runner.build_verification_record()
	var auto_verdict: Dictionary = ScoreVerifier.verify_run(auto_record)

	# Assert 1: Genuine autopilot run is VERIFIED
	_assert_eq(auto_record["status"], Scoring.STATUS_LANDED, "Level 1 starter autopilot must LAND for verification test")
	_assert_eq(auto_verdict["verdict"], ScoreVerifier.RESULT_VERIFIED, "Authentic autopilot run must be VERIFIED")
	_assert_true(auto_verdict["verified"], "Authentic autopilot verified bool must be true")
	_assert_true(auto_verdict["reasons"].is_empty(), "VERIFIED run must have empty mismatch reasons")

	# Arrange & Act 2: Manual input_log run to terminal completion -> VERIFIED
	var manual_runner = SimState.new()
	_assert_true(manual_runner.start("crosswind", 2025)["ok"], "Manual verify start")
	for _t in range(LevelDefinitions.MAX_TICKS + 1):
		if manual_runner.status != Scoring.STATUS_RUNNING:
			break
		manual_runner.step_with_command(ThrusterCommand.create(0.3, 0.0, 0.2, 0.0, 0.0))
	var manual_record: Dictionary = manual_runner.build_verification_record()
	var manual_verdict: Dictionary = ScoreVerifier.verify_run(manual_record)

	# Assert 2: Authentic terminal manual input_log replay is VERIFIED
	_assert_true(manual_record["status"] != Scoring.STATUS_RUNNING, "Manual verification test run must reach terminal status")
	_assert_eq(manual_verdict["verdict"], ScoreVerifier.RESULT_VERIFIED, "Authentic manual input_log run must be VERIFIED")
	_assert_true(manual_verdict["verified"], "Authentic manual verified bool must be true")

	# Arrange & Act 2b: Manual OOB (ABORTED) and Manual Timeout (7200 ticks, ABORTED) -> VERIFIED
	var oob_runner = SimState.new()
	_assert_true(oob_runner.start("calibration", 1001)["ok"], "Manual OOB start")
	for _t in range(LevelDefinitions.MAX_TICKS + 1):
		if oob_runner.status != Scoring.STATUS_RUNNING:
			break
		oob_runner.step_with_command(ThrusterCommand.create(1.0, 1.0, 0.0, 0.0, 0.0))
	var oob_record: Dictionary = oob_runner.build_verification_record()
	var oob_verdict: Dictionary = ScoreVerifier.verify_run(oob_record)
	_assert_eq(oob_record["status"], Scoring.STATUS_ABORTED, "Manual OOB flight must terminate as ABORTED")
	_assert_eq(oob_verdict["verdict"], ScoreVerifier.RESULT_VERIFIED, "Manual OOB run must verify as VERIFIED")

	var timeout_runner = SimState.new()
	_assert_true(timeout_runner.start("takeoff_obstacle", 3037)["ok"], "Manual timeout start")
	for _t in range(LevelDefinitions.MAX_TICKS + 1):
		if timeout_runner.status != Scoring.STATUS_RUNNING:
			break
		timeout_runner.step_with_command(ThrusterCommand.zero())
	var timeout_record: Dictionary = timeout_runner.build_verification_record()
	var timeout_verdict: Dictionary = ScoreVerifier.verify_run(timeout_record)
	_assert_eq(timeout_record["status"], Scoring.STATUS_ABORTED, "Manual 7200-tick idle run must abort on timeout")
	_assert_eq(int(timeout_record["tick"]), LevelDefinitions.MAX_TICKS, "Manual timeout must terminate exactly at MAX_TICKS")
	_assert_eq(timeout_verdict["verdict"], ScoreVerifier.RESULT_VERIFIED, "Manual timeout run must verify as VERIFIED")

	# Arrange & Act 2c: Autopilot post-limit VM guard (must not invoke VM at tick >= MAX_TICKS)
	var post_limit_script: String = """
let calls = 0.0
fn on_tick() {
	calls = calls + 1.0
	if tick >= 7200.0 {
		let boom = 1.0 / 0.0
	}
	set_thrust(0.0, 0.0, 0.0, 0.0, 0.0)
}
"""
	var limit_runner = SimState.new()
	_assert_true(limit_runner.start("takeoff_obstacle", 3037, post_limit_script)["ok"], "Post-limit VM guard start")
	for _t in range(LevelDefinitions.MAX_TICKS + 5):
		limit_runner.step_with_script()
	_assert_eq(limit_runner.status, Scoring.STATUS_ABORTED, "Idle autopilot must abort at MAX_TICKS")
	_assert_eq(limit_runner.vm.get_total_fault_count(), 0, "VM must not execute on post-timeout tick >= 7200")
	_assert_near(float(limit_runner.vm.get_persistent_vars().get("calls", 0.0)), float(LevelDefinitions.MAX_TICKS), 1e-6, "VM must execute exactly MAX_TICKS times")

	# Act & Assert 3: Tampered & malformed fields must produce MISMATCH
	var tampered_auto_score: Dictionary = auto_record.duplicate(true)
	tampered_auto_score["score"] = int(auto_record["score"]) + 1
	_assert_eq(ScoreVerifier.verify_run(tampered_auto_score)["verdict"], ScoreVerifier.RESULT_MISMATCH, "Tampered autopilot score -> MISMATCH")

	var tampered_tick: Dictionary = manual_record.duplicate(true)
	tampered_tick["tick"] = int(manual_record["tick"]) + 1
	_assert_eq(ScoreVerifier.verify_run(tampered_tick)["verdict"], ScoreVerifier.RESULT_MISMATCH, "Tampered tick -> MISMATCH")

	var tampered_status: Dictionary = manual_record.duplicate(true)
	tampered_status["status"] = Scoring.STATUS_LANDED
	_assert_eq(ScoreVerifier.verify_run(tampered_status)["verdict"], ScoreVerifier.RESULT_MISMATCH, "Tampered status -> MISMATCH")

	var tampered_hash: Dictionary = manual_record.duplicate(true)
	tampered_hash["run_hash"] = "0000000000000000000000000000000000000000000000000000000000000000"
	_assert_eq(ScoreVerifier.verify_run(tampered_hash)["verdict"], ScoreVerifier.RESULT_MISMATCH, "Tampered run_hash -> MISMATCH")

	var tampered_seed: Dictionary = manual_record.duplicate(true)
	tampered_seed["seed"] = 9999
	_assert_eq(ScoreVerifier.verify_run(tampered_seed)["verdict"], ScoreVerifier.RESULT_MISMATCH, "Mismatched seed -> MISMATCH")

	# Hardened boundary checks: RUNNING status, negative seed alias, tampered hull_damage, NaN fuel, non-numeric ints, padded log
	var incomplete_runner = SimState.new()
	incomplete_runner.start("calibration", 1001)
	for _t in range(10):
		incomplete_runner.step_with_command(ThrusterCommand.zero())
	var running_rec: Dictionary = incomplete_runner.build_verification_record()
	_assert_eq(ScoreVerifier.verify_run(running_rec)["verdict"], ScoreVerifier.RESULT_MISMATCH, "Incomplete STATUS_RUNNING record -> MISMATCH")

	var neg_seed_rec: Dictionary = auto_record.duplicate(true)
	neg_seed_rec["seed"] = -1
	_assert_eq(ScoreVerifier.verify_run(neg_seed_rec)["verdict"], ScoreVerifier.RESULT_MISMATCH, "Negative seed=-1 alias -> MISMATCH")

	var tampered_hull: Dictionary = manual_record.duplicate(true)
	tampered_hull["hull_damage"] = float(manual_record["hull_damage"]) + 5.0
	_assert_eq(ScoreVerifier.verify_run(tampered_hull)["verdict"], ScoreVerifier.RESULT_MISMATCH, "Tampered hull_damage -> MISMATCH")

	var nan_fuel_rec: Dictionary = manual_record.duplicate(true)
	nan_fuel_rec["fuel_remaining"] = NAN
	_assert_eq(ScoreVerifier.verify_run(nan_fuel_rec)["verdict"], ScoreVerifier.RESULT_MISMATCH, "NaN fuel_remaining -> MISMATCH")

	var string_score_rec: Dictionary = auto_record.duplicate(true)
	string_score_rec["score"] = "abc"
	_assert_eq(ScoreVerifier.verify_run(string_score_rec)["verdict"], ScoreVerifier.RESULT_MISMATCH, "Non-numeric string score -> MISMATCH")

	var padded_log_rec: Dictionary = manual_record.duplicate(true)
	var padded_log: Array = padded_log_rec["input_log"].duplicate(true)
	padded_log.append(ThrusterCommand.zero())
	padded_log_rec["input_log"] = padded_log
	_assert_eq(ScoreVerifier.verify_run(padded_log_rec)["verdict"], ScoreVerifier.RESULT_MISMATCH, "Padded trailing manual input_log -> MISMATCH")

	# Negative contract checks: missing script, missing input_log, unknown level
	var missing_script: Dictionary = auto_record.duplicate(true)
	missing_script["script"] = ""
	_assert_eq(ScoreVerifier.verify_run(missing_script)["verdict"], ScoreVerifier.RESULT_MISMATCH, "Missing autopilot script -> MISMATCH")

	var missing_log: Dictionary = manual_record.duplicate(true)
	missing_log.erase("input_log")
	_assert_eq(ScoreVerifier.verify_run(missing_log)["verdict"], ScoreVerifier.RESULT_MISMATCH, "Missing manual input_log -> MISMATCH")

	var bad_level: Dictionary = auto_record.duplicate(true)
	bad_level["level_id"] = "nonexistent"
	_assert_eq(ScoreVerifier.verify_run(bad_level)["verdict"], ScoreVerifier.RESULT_MISMATCH, "Unknown level_id -> MISMATCH")


func _test_obstacle_low_bounce_never_ejects_subterranean() -> void:
	# Arrange: Graze lower corner of ground-anchored hgate1_lower on Level 4 at survivable speed with pen_y < pen_x
	var runner = SimState.new()
	_assert_true(runner.start("triple_gate", 4049)["ok"], "Level 4 start for low-obstacle bounce test")
	var lower_obs: Dictionary = {}
	for obs in runner.level["obstacles"]:
		if str(obs.get("id", "")) == "hgate1_lower":
			lower_obs = obs
			break
	_assert_true(not lower_obs.is_empty(), "Level 4 must contain hgate1_lower")
	if lower_obs.is_empty():
		return

	var obs_cx: float = float(lower_obs["center_x"])
	var obs_cy: float = float(lower_obs["center_y"])
	var obs_hw: float = float(lower_obs["width"]) * 0.5
	var obs_hh: float = float(lower_obs["height"]) * 0.5
	var obs_bottom: float = obs_cy - obs_hh
	var ground_y: float = SimState.sample_terrain_height_at(obs_cx, runner.level)

	# Place lander near lower-left corner below obstacle center so pen_y (2.0) < pen_x (10.0)
	var test_aero_x: float = obs_cx - obs_hw - SimState.LANDER_HALF_WIDTH + 10.0
	var test_aero_y: float = obs_bottom - SimState.LANDER_HALF_HEIGHT + 2.0
	# Keep starting feet slightly above ground while overlapping obstacle base
	test_aero_y = maxf(test_aero_y, ground_y + SimState.LANDER_HALF_HEIGHT + 1.0)
	runner.godot_pos = SimState.aero_to_godot_pos(Vector2(test_aero_x, test_aero_y))
	runner.godot_vel = Vector2(2.0, 0.0)
	runner.liftoff_state = Scoring.LIFTOFF_CLEARED

	# Act: Step one tick so obstacle collision resolves
	runner.step_with_command(ThrusterCommand.create(0.32, 0.0, 0.0, 0.0, 0.0))
	var post_aero: Vector2 = SimState.godot_to_aero_pos(runner.godot_pos)
	var post_ground: float = SimState.sample_terrain_height_at(post_aero.x, runner.level)
	var post_tel: Dictionary = runner._sample_telemetry()

	# Assert: Lander feet stay at or above terrain (never pushed subterranean) and altitude stays valid
	_assert_true(
		(post_aero.y - SimState.LANDER_HALF_HEIGHT) >= (post_ground - 1e-3),
		"Low obstacle bounce must never push lander feet underground (foot_y=%.2f, ground=%.2f)" % [post_aero.y - SimState.LANDER_HALF_HEIGHT, post_ground]
	)
	_assert_true(float(post_tel["altitude"]) < 1000.0, "Post-bounce altitude raycast must remain valid above terrain")


func _test_vm_fault_sequence_beyond_ring_capacity() -> void:
	# Arrange: Script faults on line 3 for ticks 0..69 and on line 5 for ticks 70..79 (80 total faults > 64 cap)
	var multi_fault_script: String = """fn on_tick() {
	if tick < 70.0 {
		let a = 1.0 / 0.0
	} else {
		let b = sqrt(-1.0)
	}
	set_thrust(0.0, 0.0, 0.0, 0.0, 0.0)
}
"""
	var ctrl: Node2D = SimController.new()
	# Verify unstarted preview returns MISMATCH on verify_last_run()
	_assert_true(ctrl.preview_level("calibration", 1001, SimController.MODE_AUTOPILOT)["ok"], "Preview succeeds")
	_assert_eq(ctrl.verify_last_run()["verdict"], ScoreVerifier.RESULT_MISMATCH, "verify_last_run on unstarted preview must return MISMATCH")

	var emitted_faults: Array[Dictionary] = []
	ctrl.vm_fault_recorded.connect(func(f: Dictionary): emitted_faults.append(f))
	_assert_true(ctrl.start_run("takeoff_obstacle", 3037, SimController.MODE_AUTOPILOT, multi_fault_script)["ok"], "Fault script starts cleanly")

	# Act: Step 80 ticks
	for _t in range(80):
		ctrl.step_one_tick()

	var summary: Dictionary = ctrl.get_run_summary()
	var fault_log: Array[Dictionary] = ctrl.get_fault_log()

	# Assert: Signal emitted for all 80 faults, ring buffer bounded at 64, fault_count reports 80, latest line is 5
	_assert_eq(emitted_faults.size(), 80, "vm_fault_recorded must continue emitting past 64-entry ring cap")
	_assert_eq(fault_log.size(), 64, "VM fault ring buffer must stay bounded at 64 entries")
	_assert_eq(int(summary["fault_count"]), 80, "Summary fault_count must report total fault count (80)")
	if not emitted_faults.is_empty():
		var last_emitted: Dictionary = emitted_faults[emitted_faults.size() - 1]
		_assert_eq(int(last_emitted["seq"]), 80, "Monotonic fault seq must reach 80")
		_assert_eq(int(last_emitted["line"]), 5, "Latest emitted fault line after tick 70 must update to line 5")
		_assert_eq(str(last_emitted["code"]), "NAN_INF", "Latest emitted fault code must update to NAN_INF")
	ctrl.free()


func _test_determinism_two_run_hash_check() -> void:
	# Arrange: closed-loop autopilot on Level 2 (3g crosswind, seed 2025)
	var autopilot_src: String = """
fn on_tick() {
	let target_vy = -2.2
	if altitude > 60.0 {
		target_vy = -14.0
	} elif altitude > 18.0 {
		target_vy = -5.0
	}
	let hover_up = (-gravity * mass - wind_y) / max_thrust_up
	let up_cmd = clamp(hover_up + (target_vy - vy) * 0.22, 0.0, 1.0)

	let target_vx = clamp(dx_to_pad * 0.25, -18.0, 18.0)
	let lat_accel = (target_vx - vx) * 1.6 - (wind_x / mass)
	let lat_norm = lat_accel * mass / max_thrust_lat
	let right_cmd = clamp(lat_norm, 0.0, 1.0)
	let left_cmd = clamp(-lat_norm, 0.0, 1.0)

	let ang_cmd = (-angle * 0.08) - (angular_vel * 0.04)
	let cw_cmd = clamp(ang_cmd, 0.0, 1.0)
	let ccw_cmd = clamp(-ang_cmd, 0.0, 1.0)

	set_thrust(up_cmd, left_cmd, right_cmd, cw_cmd, ccw_cmd)
}
"""
	# Act
	var run_a = SimState.new()
	var run_b = SimState.new()
	_assert_true(run_a.start("crosswind", 2025, autopilot_src)["ok"], "Run A start")
	_assert_true(run_b.start("crosswind", 2025, autopilot_src)["ok"], "Run B start")

	for _i in range(4000):
		if run_a.status == Scoring.STATUS_RUNNING:
			run_a.step_with_script()
		if run_b.status == Scoring.STATUS_RUNNING:
			run_b.step_with_script()
		if run_a.status != Scoring.STATUS_RUNNING and run_b.status != Scoring.STATUS_RUNNING:
			break

	var sum_a: Dictionary = run_a.get_summary()
	var sum_b: Dictionary = run_b.get_summary()

	var replay_data: Dictionary = run_a.recorder.export_replay()
	var run_replay = SimState.new()
	_assert_true(run_replay.start("crosswind", 2025)["ok"], "Replay run start")
	for entry in replay_data["input_log"]:
		if run_replay.status != Scoring.STATUS_RUNNING:
			break
		run_replay.step_with_command(entry)
	var sum_replay: Dictionary = run_replay.get_summary()

	# Assert
	_assert_eq(sum_a["status"], Scoring.STATUS_LANDED, "Reference PD autopilot should land on Level 2 (3g) seed 2025")
	_assert_true(int(sum_a["score"]) >= 100, "Landed autopilot score must be >= 100")
	_assert_eq(sum_a["tick"], sum_b["tick"], "2-run determinism tick parity")
	_assert_eq(sum_a["score"], sum_b["score"], "2-run determinism score parity")
	_assert_eq(sum_a["run_hash"], sum_b["run_hash"], "2-run determinism SHA-256 run_hash parity")
	_assert_eq(sum_replay["run_hash"], sum_a["run_hash"], "Unified ThrusterCommand replay must reproduce exact run_hash")


func _test_scene_lander_and_levels_integrity() -> void:
	# Arrange & Act: instantiate Lander scene
	var lander: RigidBody2D = LanderScene.instantiate()
	_assert_true(lander != null, "Lander scene must instantiate")
	if lander != null:
		_assert_near(lander.mass, 1000.0, 1e-6, "Lander RigidBody2D mass == 1000.0")
		_assert_near(lander.inertia, 1000.0, 1e-6, "Lander RigidBody2D inertia == 1000.0")
		_assert_near(lander.gravity_scale, 0.0, 1e-6, "Lander gravity_scale == 0.0")
		_assert_eq(lander.continuous_cd, RigidBody2D.CCD_MODE_CAST_SHAPE, "Lander CCD must be enabled")
		_assert_eq(lander.linear_damp_mode, RigidBody2D.DAMP_MODE_REPLACE, "Lander linear_damp_mode REPLACE")
		_assert_near(lander.linear_damp, 0.0, 1e-6, "Lander linear_damp == 0.0")
		_assert_eq(lander.angular_damp_mode, RigidBody2D.DAMP_MODE_REPLACE, "Lander angular_damp_mode REPLACE")
		_assert_near(lander.angular_damp, 0.0, 1e-6, "Lander angular_damp == 0.0")
		_assert_true(lander.contact_monitor, "Lander contact_monitor must be enabled")

		var ray_alt: RayCast2D = lander.get_node("SensorRig/RayAltitude")
		var ray_l: RayCast2D = lander.get_node("SensorRig/RayClearanceLeft")
		var ray_r: RayCast2D = lander.get_node("SensorRig/RayClearanceRight")
		_assert_near(ray_alt.target_position.length(), 2000.0, 1e-3, "RayAltitude max range 2000")
		_assert_near(ray_l.target_position.length(), 2000.0, 1e-2, "RayClearanceLeft max range 2000")
		_assert_near(ray_r.target_position.length(), 2000.0, 1e-2, "RayClearanceRight max range 2000")
		lander.free()

	# Verify all level scenes instantiate with seed-driven geometry
	for level_id in LevelDefinitions.get_all_level_ids():
		var seed_val: int = LevelDefinitions.get_default_seed(level_id)
		var cfg: Dictionary = LevelDefinitions.get_level(level_id, seed_val)
		var packed: PackedScene = load(str(cfg["scene_path"]))
		_assert_true(packed != null, "Level scene must load: %s" % str(cfg["scene_path"]))
		if packed != null:
			var lvl_node: Node2D = packed.instantiate()
			lvl_node.configure_level(level_id, seed_val)
			lvl_node.build_geometry()
			var pad: StaticBody2D = lvl_node.get_node_or_null("LandingPad")
			var t_left: StaticBody2D = lvl_node.get_node_or_null("TerrainLeft")
			var t_right: StaticBody2D = lvl_node.get_node_or_null("TerrainRight")
			_assert_true(pad != null and pad.is_in_group("landing_pad"), "%s LandingPad exists in group" % level_id)
			_assert_true(t_left != null and t_left.is_in_group("terrain"), "%s TerrainLeft exists in group" % level_id)
			_assert_true(t_right != null and t_right.is_in_group("terrain"), "%s TerrainRight exists in group" % level_id)
			if pad != null:
				var col: CollisionShape2D = pad.get_child(0)
				var rect: RectangleShape2D = col.shape
				_assert_near(rect.size.x, float(cfg["pad_width"]), 1e-6, "%s LandingPad width matches seed config" % level_id)
			if bool(cfg["starts_on_launch_pad"]):
				var launch_pad: StaticBody2D = lvl_node.get_node_or_null("LaunchPad")
				_assert_true(launch_pad != null and launch_pad.is_in_group("launch_pad"), "%s LaunchPad exists in group" % level_id)
				var found_obstacle: bool = false
				for child in lvl_node.get_children():
					if child.is_in_group("obstacle"):
						found_obstacle = true
						break
				_assert_true(found_obstacle, "%s scene must mount obstacle colliders" % level_id)
			lvl_node.free()

	# Verify SimulationController mounts Level 3 with explicit liftoff safeguard state
	var ctrl: Node2D = SimController.new()
	var start_res: Dictionary = ctrl.start_run("takeoff_obstacle", 3037, SimController.MODE_MANUAL)
	_assert_true(start_res["ok"], "SimulationController.start_run L3 should succeed")
	_assert_eq(ctrl.get_status(), Scoring.STATUS_RUNNING, "Controller initial status RUNNING")
	_assert_eq(ctrl.get_liftoff_state(), Scoring.LIFTOFF_ON_LAUNCH_PAD, "Controller L3 starts in ON_LAUNCH_PAD")
	_assert_true(ctrl.get_lander() != null, "Controller should mount Lander scene")
	ctrl.free()
