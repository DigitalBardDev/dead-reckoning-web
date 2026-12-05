extends RefCounted

const ThrusterCommand = preload("res://core/sim/thruster_command.gd")
const WindModel = preload("res://core/sim/wind_model.gd")
const LevelDefinitions = preload("res://core/sim/level_definitions.gd")
const Scoring = preload("res://core/sim/scoring.gd")
const SimState = preload("res://core/sim/simulation_state.gd")
const SimController = preload("res://core/sim/simulation_controller.gd")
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
	_run_test("levels_and_seeded_wind_model", _test_levels_and_seeded_wind_model)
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
	var level: Dictionary = LevelDefinitions.get_level("calibration")
	# Godot space (+Y down): pos=(20, -150) -> aero (20, +150); vel=(3, +7) descending -> aero (3, -7)
	var godot_pos := Vector2(20.0, -150.0)
	var godot_vel := Vector2(3.0, 7.0)
	var godot_rot: float = deg_to_rad(195.0) # wraps to -165.0 deg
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
	_assert_near(tel["dy_to_pad"], -150.0, 1e-6, "dy_to_pad (+Y up: pad_y - pos_y)")
	_assert_near(tel["dx_to_pad"], -20.0, 1e-6, "dx_to_pad (pad_x - pos_x)")
	_assert_near(tel["gravity"], -3.72, 1e-6, "gravity must follow +Y up (-3.72)")
	_assert_near(tel["wind_x"], -500.0, 1e-6, "wind_x")
	_assert_near(tel["wind_y"], 45.0, 1e-6, "wind_y (+Y up)")
	_assert_near(tel["angle"], -165.0, 1e-5, "angle 195 deg must wrap to -165 deg")
	_assert_near(tel["angular_vel"], 12.5, 1e-5, "angular_vel deg/s")
	_assert_near(tel["mass"], 1000.0, 1e-6, "mass constant")
	_assert_near(tel["max_thrust_up"], 18000.0, 1e-6, "max_thrust_up constant")
	_assert_near(tel["max_thrust_lat"], 4500.0, 1e-6, "max_thrust_lat constant")
	_assert_near(tel["max_ang_accel"], 90.0, 1e-6, "max_ang_accel constant")

	# Angle wrap boundary cases
	_assert_near(SimState.wrap_angle_deg(0.0), 0.0, 1e-6, "wrap 0")
	_assert_near(SimState.wrap_angle_deg(180.0), 180.0, 1e-6, "wrap +180")
	_assert_near(SimState.wrap_angle_deg(-180.0), -180.0, 1e-6, "wrap -180")
	_assert_near(SimState.wrap_angle_deg(-190.0), 170.0, 1e-6, "wrap -190 -> +170")
	_assert_near(SimState.wrap_angle_deg(360.0), 0.0, 1e-6, "wrap 360 -> 0")


func _test_boundary_safe_vy_exact_and_epsilon() -> void:
	# Arrange: Level 1 safe_vx=3.0, safe_vy=5.0, safe_angle=8.0
	var level: Dictionary = LevelDefinitions.get_level("calibration")
	var eps: float = 0.01

	# Act
	var exact_res: Dictionary = Scoring.evaluate_pad_touchdown(
		0.0, 3.0, -5.0, 8.0, 80.0, SimState.INITIAL_FUEL, 0.0, 600, level, SimState.LANDER_HALF_WIDTH
	)
	var over_vy_res: Dictionary = Scoring.evaluate_pad_touchdown(
		0.0, 3.0, -(5.0 + eps), 8.0, 80.0, SimState.INITIAL_FUEL, 0.0, 600, level, SimState.LANDER_HALF_WIDTH
	)
	var over_all_res: Dictionary = Scoring.evaluate_pad_touchdown(
		0.0, 4.0, -7.0, 10.0, 80.0, SimState.INITIAL_FUEL, 0.0, 600, level, SimState.LANDER_HALF_WIDTH
	)

	# Assert
	_assert_eq(exact_res["status"], Scoring.STATUS_LANDED, "Exact safe tolerances must LAND")
	_assert_near(exact_res["touchdown_damage"], 0.0, 1e-9, "Exact safe tolerances must cause 0 damage")
	_assert_true(exact_res["clean_landing"], "Exact safe tolerances must be clean_landing")

	_assert_eq(over_vy_res["status"], Scoring.STATUS_LANDED, "safe_vy + eps must survive as rough landing")
	_assert_near(over_vy_res["touchdown_damage"], eps * 15.0, 1e-6, "safe_vy + eps damage = eps * 15")
	_assert_true(not over_vy_res["clean_landing"], "safe_vy + eps must not be clean_landing")

	# Excess vx=1.0 (*12=12), vy=2.0 (*15=30), angle=2.0 (*4=8) -> total 50.0 damage
	_assert_near(over_all_res["touchdown_damage"], 50.0, 1e-6, "Combined excess damage formula")
	_assert_eq(over_all_res["status"], Scoring.STATUS_LANDED, "50.0 damage should still survive")


func _test_boundary_hull_damage_99_9_vs_100() -> void:
	# Arrange
	var level: Dictionary = LevelDefinitions.get_level("calibration")

	# Act: On-pad touchdown reaching 99.9% vs 100.0%
	var pad_99_9: Dictionary = Scoring.evaluate_pad_touchdown(
		0.0, 0.0, -5.0, 0.0, 50.0, SimState.INITIAL_FUEL, 99.9, 600, level, SimState.LANDER_HALF_WIDTH
	)
	var pad_100_0: Dictionary = Scoring.evaluate_pad_touchdown(
		0.0, 0.0, -5.0, 0.0, 50.0, SimState.INITIAL_FUEL, 100.0, 600, level, SimState.LANDER_HALF_WIDTH
	)
	# Off-pad impact reaching 99.9% vs 100.0%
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
	# Arrange: Level 1 pad_x=0.0, pad_width=160.0, half_width=16.0 -> valid center range [-64.0, +64.0]
	var level: Dictionary = LevelDefinitions.get_level("calibration")
	var max_ok: float = 160.0 * 0.5 - SimState.LANDER_HALF_WIDTH

	# Act
	var inside_pos: Dictionary = Scoring.evaluate_pad_touchdown(
		max_ok, 0.0, -2.0, 0.0, 90.0, SimState.INITIAL_FUEL, 0.0, 300, level, SimState.LANDER_HALF_WIDTH
	)
	var inside_neg: Dictionary = Scoring.evaluate_pad_touchdown(
		-max_ok, 0.0, -2.0, 0.0, 90.0, SimState.INITIAL_FUEL, 0.0, 300, level, SimState.LANDER_HALF_WIDTH
	)
	var straddle_pos: Dictionary = Scoring.evaluate_pad_touchdown(
		max_ok + 0.01, 0.0, -2.0, 0.0, 90.0, SimState.INITIAL_FUEL, 0.0, 300, level, SimState.LANDER_HALF_WIDTH
	)
	var straddle_neg: Dictionary = Scoring.evaluate_pad_touchdown(
		-(max_ok + 0.01), 0.0, -2.0, 0.0, 90.0, SimState.INITIAL_FUEL, 0.0, 300, level, SimState.LANDER_HALF_WIDTH
	)

	# Assert
	_assert_true(inside_pos["on_pad_valid"], "pos_x == +64.0 must be inside pad footprint")
	_assert_eq(inside_pos["status"], Scoring.STATUS_LANDED, "Inside +edge must LAND")
	_assert_true(inside_neg["on_pad_valid"], "pos_x == -64.0 must be inside pad footprint")
	_assert_eq(inside_neg["status"], Scoring.STATUS_LANDED, "Inside -edge must LAND")

	_assert_true(not straddle_pos["on_pad_valid"], "pos_x == +64.01 must count as pad-edge straddle")
	_assert_eq(straddle_pos["status"], Scoring.STATUS_RUNNING, "Straddling +edge must not freeze-land")
	_assert_true(not straddle_neg["on_pad_valid"], "pos_x == -64.01 must count as pad-edge straddle")
	_assert_eq(straddle_neg["status"], Scoring.STATUS_RUNNING, "Straddling -edge must not freeze-land")


func _test_boundary_partial_fuel_scaling() -> void:
	# Arrange: up=1.0 (2.5/s), left=0.5 (0.3/s), cw=1.0 (0.3/s) -> total rate 3.1/s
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
	_assert_near(res_empty["effective"]["left"], 0.0, 1e-9, "Zero fuel zeros left throttle")
	_assert_near(res_empty["effective"]["cw"], 0.0, 1e-9, "Zero fuel zeros cw throttle")

	_assert_near(manual_fine["up"], 0.25, 1e-9, "Fine thrust modifier maps held key to 0.25")
	_assert_near(manual_fine["right"], 0.25, 1e-9, "Fine thrust modifier on right")
	_assert_near(manual_fine["ccw"], 0.25, 1e-9, "Fine thrust modifier on ccw")


func _test_boundary_off_pad_bounce_cooldown() -> void:
	# Arrange & Act
	var hit_1: Dictionary = Scoring.evaluate_off_pad_contact(2.0, 0.0, 100, -1000)
	var hit_debounced_start: Dictionary = Scoring.evaluate_off_pad_contact(5.0, hit_1["hull_damage"], 101, hit_1["last_hit_tick"])
	var hit_debounced_edge: Dictionary = Scoring.evaluate_off_pad_contact(5.0, hit_1["hull_damage"], 109, hit_1["last_hit_tick"])
	var hit_after_cooldown: Dictionary = Scoring.evaluate_off_pad_contact(3.0, hit_1["hull_damage"], 110, hit_1["last_hit_tick"])

	# Assert
	_assert_true(not hit_1["debounced"], "Initial off-pad hit must not debounce")
	_assert_near(hit_1["hull_damage"], 20.0, 1e-6, "First hit damage = 2.0 * 10 = 20.0")
	_assert_eq(hit_1["last_hit_tick"], 100, "last_hit_tick updated to 100")

	_assert_true(hit_debounced_start["debounced"], "Hit at +1 tick must debounce")
	_assert_near(hit_debounced_start["hull_damage"], 20.0, 1e-6, "Debounced hit must add 0 damage")

	_assert_true(hit_debounced_edge["debounced"], "Hit at +9 ticks must still debounce (< 10 ticks)")
	_assert_near(hit_debounced_edge["hull_damage"], 20.0, 1e-6, "Debounced hit at +9 must add 0 damage")

	_assert_true(not hit_after_cooldown["debounced"], "Hit at +10 ticks must apply after cooldown")
	_assert_near(hit_after_cooldown["hull_damage"], 50.0, 1e-6, "Second hit adds 3.0 * 10 = 30.0 (total 50.0)")
	_assert_eq(hit_after_cooldown["last_hit_tick"], 110, "last_hit_tick updated to 110")


func _test_boundary_corridor_oob_and_timeout() -> void:
	# Arrange
	var level: Dictionary = LevelDefinitions.get_level("calibration")

	# Act
	var ok_tick: Dictionary = Scoring.check_corridor_or_timeout(600.0, 650.0, 7199, level)
	var timeout_tick: Dictionary = Scoring.check_corridor_or_timeout(0.0, 100.0, 7200, level)
	var oob_left: Dictionary = Scoring.check_corridor_or_timeout(-600.01, 100.0, 50, level)
	var oob_right: Dictionary = Scoring.check_corridor_or_timeout(600.01, 100.0, 50, level)
	var oob_ceiling: Dictionary = Scoring.check_corridor_or_timeout(0.0, 650.01, 50, level)
	var oob_floor: Dictionary = Scoring.check_corridor_or_timeout(0.0, -120.01, 50, level)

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
	# dx=40 on pad_width=160 -> precision=200; fuel=50/100 -> 175; tick=1800/3600 -> 125; dmg=10 -> -30 => 470
	var mid_run: int = Scoring.compute_composite_score(40.0, 160.0, 50.0, 100.0, 1800, 10.0)
	# Worst surviving rough landing (99.9% dmg, 0 fuel, slow, edge) -> floored at 100
	var rough_floor: int = Scoring.compute_composite_score(80.0, 160.0, 0.0, 100.0, 3600, 99.9)
	var destroyed: int = Scoring.compute_composite_score(0.0, 160.0, 100.0, 100.0, 0, 100.0)

	# Assert
	_assert_eq(perfect, 1000, "Perfect touchdown must score 1000")
	_assert_eq(mid_run, 470, "Composite score formula must match exact weights")
	_assert_eq(rough_floor, 100, "Survived rough landing must floor at 100 pts")
	_assert_eq(destroyed, 0, "Destroyed lander must score 0")


func _test_levels_and_seeded_wind_model() -> void:
	# Arrange & Act
	var l1: Dictionary = LevelDefinitions.get_level("calibration")
	var l2: Dictionary = LevelDefinitions.get_level("crosswind")
	var l3: Dictionary = LevelDefinitions.get_level("turbulence")
	var bad_lvl: Dictionary = LevelDefinitions.get_level("level_4_out_of_scope")

	# Assert locked 3 prototype levels and exact constants
	_assert_eq(LevelDefinitions.get_all_level_ids().size(), 3, "Prototype must have strictly 3 levels")
	_assert_true(bad_lvl.is_empty(), "Unknown level_id must return empty dictionary")

	_assert_near(l1["gravity"], 3.72, 1e-6, "L1 gravity")
	_assert_near(l1["pad_width"], 160.0, 1e-6, "L1 pad_width")
	_assert_near(l1["safe_vx"], 3.0, 1e-6, "L1 safe_vx")
	_assert_near(l1["safe_vy"], 5.0, 1e-6, "L1 safe_vy")
	_assert_near(l1["safe_angle"], 8.0, 1e-6, "L1 safe_angle")

	_assert_near(l2["gravity"], 3.72, 1e-6, "L2 gravity")
	_assert_near(l2["pad_width"], 130.0, 1e-6, "L2 pad_width")
	_assert_near(l2["safe_vx"], 2.5, 1e-6, "L2 safe_vx")
	_assert_near(l2["safe_vy"], 4.5, 1e-6, "L2 safe_vy")
	_assert_near(l2["safe_angle"], 10.0, 1e-6, "L2 safe_angle")

	_assert_near(l3["gravity"], 5.5, 1e-6, "L3 gravity")
	_assert_near(l3["pad_width"], 110.0, 1e-6, "L3 pad_width")
	_assert_near(l3["safe_vx"], 2.2, 1e-6, "L3 safe_vx")
	_assert_near(l3["safe_vy"], 4.0, 1e-6, "L3 safe_vy")
	_assert_near(l3["safe_angle"], 10.0, 1e-6, "L3 safe_angle")

	# Wind models: calm, steady crosswind, turbulence
	var w1 = WindModel.new()
	w1.configure(l1["wind_mode"], 12345)
	_assert_eq(w1.sample_wind(200.0, 5.0), Vector2.ZERO, "L1 wind must be zero")

	var w2_a = WindModel.new()
	var w2_b = WindModel.new()
	w2_a.configure(l2["wind_mode"], 777)
	w2_b.configure(l2["wind_mode"], 777)
	var s2_ground: Vector2 = w2_a.sample_wind(0.0, 0.0)
	var s2_high: Vector2 = w2_a.sample_wind(300.0, 25.0)
	_assert_eq(s2_ground, w2_b.sample_wind(0.0, 0.0), "L2 wind must be deterministic for same seed")
	_assert_eq(s2_ground, s2_high, "L2 crosswind must be steady down to pad surface")
	_assert_true(absf(s2_ground.x) >= 450.0 and absf(s2_ground.x) <= 750.0, "L2 steady wind_x must be within [450, 750] N")
	_assert_near(s2_ground.y, 0.0, 1e-9, "L2 wind_y must be 0")

	var w3_a = WindModel.new()
	var w3_b = WindModel.new()
	w3_a.configure(l3["wind_mode"], 999)
	w3_b.configure(l3["wind_mode"], 999)
	var s3_low: Vector2 = w3_a.sample_wind(50.0, 2.0)
	var s3_mid: Vector2 = w3_a.sample_wind(260.0, 2.0)
	var s3_later: Vector2 = w3_a.sample_wind(50.0, 6.0)
	_assert_eq(s3_low, w3_b.sample_wind(50.0, 2.0), "L3 turbulence must be deterministic for same seed")
	_assert_true(absf(s3_low.x) <= 950.0 and absf(s3_mid.x) <= 950.0, "L3 wind_x capped at 950 N")
	_assert_true(absf(s3_low.y) <= 220.0, "L3 wind_y remains mild")
	_assert_true(not is_equal_approx(s3_low.x, s3_mid.x), "L3 wind must exhibit altitude shear")
	_assert_true(not is_equal_approx(s3_low.x, s3_later.x), "L3 wind must exhibit time-varying gusts")


func _test_determinism_two_run_hash_check() -> void:
	# Arrange: closed-loop PD autopilot script running on Level 2 & Level 3
	var autopilot_src: String = """
fn on_tick() {
	let target_vy = -2.5
	if altitude > 50.0 {
		target_vy = -16.0
	} elif altitude > 15.0 {
		target_vy = -6.0
	}
	let hover_up = (-gravity * mass - wind_y) / max_thrust_up
	let up_cmd = clamp(hover_up + (target_vy - vy) * 0.15, 0.0, 1.0)

	let target_vx = clamp(dx_to_pad * 0.2, -18.0, 18.0)
	let lat_accel = (target_vx - vx) * 1.4 - (wind_x / mass)
	let lat_norm = lat_accel * mass / max_thrust_lat
	let right_cmd = clamp(lat_norm, 0.0, 1.0)
	let left_cmd = clamp(-lat_norm, 0.0, 1.0)

	let ang_cmd = (-angle * 0.08) - (angular_vel * 0.04)
	let cw_cmd = clamp(ang_cmd, 0.0, 1.0)
	let ccw_cmd = clamp(-ang_cmd, 0.0, 1.0)

	set_thrust(up_cmd, left_cmd, right_cmd, cw_cmd, ccw_cmd)
}
"""
	# Act: run two independent instances on Level 3 (turbulence) with identical seed
	var run_a = SimState.new()
	var run_b = SimState.new()
	_assert_true(run_a.start("turbulence", 4242, autopilot_src)["ok"], "Run A should start cleanly")
	_assert_true(run_b.start("turbulence", 4242, autopilot_src)["ok"], "Run B should start cleanly")

	for _i in range(3000):
		if run_a.status == Scoring.STATUS_RUNNING:
			run_a.step_with_script()
		if run_b.status == Scoring.STATUS_RUNNING:
			run_b.step_with_script()
		if run_a.status != Scoring.STATUS_RUNNING and run_b.status != Scoring.STATUS_RUNNING:
			break

	var sum_a: Dictionary = run_a.get_summary()
	var sum_b: Dictionary = run_b.get_summary()

	# Also replay Run A's unified ThrusterCommand input log on a third runner
	var replay_data: Dictionary = run_a.recorder.export_replay()
	var run_replay = SimState.new()
	_assert_true(run_replay.start("turbulence", 4242)["ok"], "Replay run should start cleanly")
	for entry in replay_data["input_log"]:
		if run_replay.status != Scoring.STATUS_RUNNING:
			break
		run_replay.step_with_command(entry)
	var sum_replay: Dictionary = run_replay.get_summary()

	# Assert
	_assert_eq(sum_a["status"], Scoring.STATUS_LANDED, "Reference PD autopilot should land on Level 3 seed 4242")
	_assert_true(int(sum_a["score"]) >= 100, "Landed autopilot score must be >= 100")
	_assert_eq(sum_a["tick"], sum_b["tick"], "2-run determinism tick parity")
	_assert_eq(sum_a["score"], sum_b["score"], "2-run determinism score parity")
	_assert_eq(sum_a["fuel"], sum_b["fuel"], "2-run determinism fuel parity")
	_assert_eq(sum_a["hull_damage"], sum_b["hull_damage"], "2-run determinism hull_damage parity")
	_assert_eq(sum_a["hash"], sum_b["hash"], "2-run determinism SHA-256 hash parity")
	_assert_eq(sum_replay["hash"], sum_a["hash"], "Unified ThrusterCommand replay must reproduce exact run hash")


func _test_scene_lander_and_levels_integrity() -> void:
	# Arrange & Act: instantiate Lander scene and verify RigidBody2D + RayCast2D setup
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
		_assert_near(ray_alt.target_position.x, 0.0, 1e-3, "RayAltitude straight down X=0")
		_assert_true(ray_alt.target_position.y > 0.0, "RayAltitude points down (+Y in Godot)")
		_assert_near(ray_l.target_position.length(), 2000.0, 1e-2, "RayClearanceLeft max range 2000")
		_assert_true(ray_l.target_position.x < 0.0 and ray_l.target_position.y > 0.0, "RayClearanceLeft points down-left")
		_assert_near(ray_r.target_position.length(), 2000.0, 1e-2, "RayClearanceRight max range 2000")
		_assert_true(ray_r.target_position.x > 0.0 and ray_r.target_position.y > 0.0, "RayClearanceRight points down-right")
		lander.free()

	# Verify all 3 level scenes instantiate and construct pad + terrain colliders
	for level_id in LevelDefinitions.get_all_level_ids():
		var cfg: Dictionary = LevelDefinitions.get_level(level_id)
		var packed: PackedScene = load(str(cfg["scene_path"]))
		_assert_true(packed != null, "Level scene must load: %s" % str(cfg["scene_path"]))
		if packed != null:
			var lvl_node: Node2D = packed.instantiate()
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
				_assert_near(rect.size.x, float(cfg["pad_width"]), 1e-6, "%s LandingPad width matches config" % level_id)
			lvl_node.free()

	# Verify SimulationController instantiates and starts cleanly
	var ctrl: Node2D = SimController.new()
	var start_res: Dictionary = ctrl.start_run("calibration", 101, SimController.MODE_MANUAL)
	_assert_true(start_res["ok"], "SimulationController.start_run should succeed")
	_assert_eq(ctrl.get_status(), Scoring.STATUS_RUNNING, "Controller initial status RUNNING")
	_assert_true(ctrl.get_lander() != null, "Controller should mount Lander scene")
	ctrl.free()
