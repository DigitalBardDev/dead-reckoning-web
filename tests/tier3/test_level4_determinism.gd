extends RefCounted

const LevelDefinitions = preload("res://core/sim/level_definitions.gd")
const Scoring = preload("res://core/sim/scoring.gd")
const SimState = preload("res://core/sim/simulation_state.gd")
const ScoreVerifier = preload("res://core/sim/score_verifier.gd")
const StarterTemplate = preload("res://core/sim/starter_template.gd")

const INVARIANT_SEEDS: Array[int] = [4049, 1, 2, 3, 4, 5, 7, 11, 13, 17, 22, 24, 31, 42, 77, 108]
const DETERMINISM_SEEDS: Array[int] = [4049, 1, 11, 22, 24, 7, 13]

var _failures: Array[String] = []
var _tests_run: int = 0


func run_all() -> Dictionary:
	_failures.clear()
	_tests_run = 0

	_run_test("level4_multi_seed_invariants_and_dynamic_fuel_scaling", _test_level4_multi_seed_invariants_and_dynamic_fuel_scaling)
	_run_test("level4_multi_seed_repeated_run_determinism_and_verifier", _test_level4_multi_seed_repeated_run_determinism_and_verifier)
	_run_test("level4_score_verifier_tamper_detection", _test_level4_score_verifier_tamper_detection)

	return {
		"tests_run": _tests_run,
		"failures": _failures.duplicate(),
	}


func _run_test(name: String, fn_ref: Callable) -> void:
	_tests_run += 1
	var before: int = _failures.size()
	var completed: Variant = fn_ref.call()
	if completed != true:
		_failures.append("%s aborted unexpectedly before completion" % name)
	if _failures.size() == before and completed == true:
		print("[TIER3][L4_DET] PASS: %s" % name)


func _assert_true(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)


func _assert_eq(actual: Variant, expected: Variant, msg: String) -> void:
	if actual != expected:
		_failures.append("%s: expected '%s', got '%s'" % [msg, str(expected), str(actual)])


func _assert_near(actual: float, expected: float, eps: float, msg: String) -> void:
	if absf(actual - expected) > eps:
		_failures.append("%s: expected %.6f (+/- %.6f), got %.6f" % [msg, expected, eps, actual])


func _run_level4_once(seed_val: int, script_src: String) -> Dictionary:
	var runner = SimState.new()
	var start_res: Dictionary = runner.start("triple_gate", seed_val, script_src)
	if not start_res["ok"]:
		return {"ok": false, "start_res": start_res}

	var max_steps: int = int(runner.level.get("max_ticks", LevelDefinitions.MAX_TICKS)) + 1
	for _t in range(max_steps):
		if runner.status != Scoring.STATUS_RUNNING:
			break
		runner.step_with_script()

	return {
		"ok": true,
		"summary": runner.get_summary(),
		"record": runner.build_verification_record(),
		"faults": runner.vm.get_fault_log(),
	}


func _test_level4_multi_seed_invariants_and_dynamic_fuel_scaling() -> bool:
	# Arrange
	var seen_takeoff_wind: bool = false
	var seen_landing_wind: bool = false
	var fuel_values: Dictionary = {}

	# Act & Assert
	for seed_val in INVARIANT_SEEDS:
		var lvl_a: Dictionary = LevelDefinitions.get_level("triple_gate", seed_val)
		var lvl_b: Dictionary = LevelDefinitions.get_level("triple_gate", seed_val)
		var inv: Dictionary = LevelDefinitions.validate_level_invariants(lvl_a)

		_assert_true(inv["ok"], "Seed %d invariants failed: %s" % [seed_val, str(inv["errors"])])
		_assert_eq(lvl_a["gates"].size(), 3, "Seed %d must generate exactly 3 gates" % seed_val)
		_assert_eq(lvl_a["obstacles"], lvl_b["obstacles"], "Seed %d obstacle layout must be deterministic" % seed_val)

		var fuel_a: float = float(lvl_a["initial_fuel"])
		var fuel_b: float = float(lvl_b["initial_fuel"])
		var fuel_recomputed: float = LevelDefinitions.compute_initial_fuel(lvl_a)
		_assert_near(fuel_a, fuel_b, 1e-9, "Seed %d initial_fuel must be repeatable" % seed_val)
		_assert_near(fuel_a, fuel_recomputed, 1e-9, "Seed %d initial_fuel must match compute_initial_fuel" % seed_val)
		_assert_true(
			fuel_a >= LevelDefinitions.MIN_INITIAL_FUEL and fuel_a <= LevelDefinitions.MAX_INITIAL_FUEL,
			"Seed %d initial_fuel %.1f outside allowed bounds" % [seed_val, fuel_a]
		)
		fuel_values[fuel_a] = true

		var wz: String = str(lvl_a.get("wind_zone", ""))
		_assert_true(wz == "takeoff" or wz == "landing", "Seed %d wind_zone must be takeoff or landing" % seed_val)
		if wz == "takeoff":
			seen_takeoff_wind = true
		elif wz == "landing":
			seen_landing_wind = true

	_assert_true(seen_takeoff_wind and seen_landing_wind, "Invariant seed matrix must cover both takeoff and landing wind zones")
	_assert_true(fuel_values.size() >= 3, "Dynamic fuel scaling must vary across diverse Level 4 seeds")
	return true


func _test_level4_multi_seed_repeated_run_determinism_and_verifier() -> bool:
	# Arrange
	var seen_takeoff: bool = false
	var seen_landing: bool = false

	# Act & Assert: Repeated runs on every seed must match across run_hash, score, fuel, hull_damage, and tick
	for seed_val in DETERMINISM_SEEDS:
		var run_a: Dictionary = _run_level4_once(seed_val, StarterTemplate.LEVEL_4_STARTER)
		var run_b: Dictionary = _run_level4_once(seed_val, StarterTemplate.LEVEL_4_STARTER)
		_assert_true(run_a["ok"] and run_b["ok"], "Seed %d starter autopilot must start cleanly" % seed_val)
		if not (run_a["ok"] and run_b["ok"]):
			continue

		var sum_a: Dictionary = run_a["summary"]
		var sum_b: Dictionary = run_b["summary"]
		var ver: Dictionary = ScoreVerifier.verify_run(run_a["record"])

		var wz: String = str(sum_a["wind_zone"])
		if wz == "takeoff":
			seen_takeoff = true
		elif wz == "landing":
			seen_landing = true

		_assert_eq(sum_a["status"], Scoring.STATUS_LANDED, "Seed %d (%s wind) must LAND" % [seed_val, wz])
		_assert_eq(sum_a["liftoff_state"], Scoring.LIFTOFF_CLEARED, "Seed %d must clear liftoff" % seed_val)
		_assert_near(float(sum_a["hull_damage"]), 0.0, 1e-6, "Seed %d must achieve 0%% hull damage" % seed_val)
		_assert_true(run_a["faults"].is_empty(), "Seed %d must incur zero VM faults" % seed_val)

		_assert_eq(sum_a["run_hash"], sum_b["run_hash"], "Seed %d repeated run_hash must match identically" % seed_val)
		_assert_eq(sum_a["score"], sum_b["score"], "Seed %d repeated score must match identically" % seed_val)
		_assert_eq(sum_a["tick"], sum_b["tick"], "Seed %d repeated tick must match identically" % seed_val)
		_assert_near(float(sum_a["fuel_remaining"]), float(sum_b["fuel_remaining"]), 1e-9, "Seed %d repeated fuel_remaining must match" % seed_val)
		_assert_near(float(sum_a["hull_damage"]), float(sum_b["hull_damage"]), 1e-9, "Seed %d repeated hull_damage must match" % seed_val)
		_assert_near(float(sum_a["initial_fuel"]), float(sum_b["initial_fuel"]), 1e-9, "Seed %d repeated initial_fuel must match" % seed_val)

		_assert_eq(ver["verdict"], ScoreVerifier.RESULT_VERIFIED, "Seed %d ScoreVerifier must return VERIFIED" % seed_val)
		_assert_true(bool(ver["verified"]), "Seed %d ScoreVerifier verified flag must be true" % seed_val)
		_assert_true(ver["reasons"].is_empty(), "Seed %d ScoreVerifier must have zero mismatch reasons" % seed_val)

	_assert_true(seen_takeoff and seen_landing, "Determinism seed matrix must verify both takeoff and landing wind zones")
	return true


func _test_level4_score_verifier_tamper_detection() -> bool:
	# Arrange: Produce an authentic verified Level 4 record
	var base_run: Dictionary = _run_level4_once(4049, StarterTemplate.LEVEL_4_STARTER)
	_assert_true(base_run["ok"], "Baseline Level 4 run must start cleanly")
	if not base_run["ok"]:
		return true

	var valid_record: Dictionary = base_run["record"]
	var valid_ver: Dictionary = ScoreVerifier.verify_run(valid_record)
	_assert_eq(valid_ver["verdict"], ScoreVerifier.RESULT_VERIFIED, "Untampered Level 4 record must verify as VERIFIED")

	# Act: Build tampered payloads for score, tick, fuel_remaining, initial_fuel, status, run_hash, and seed
	var bad_score: Dictionary = valid_record.duplicate(true)
	bad_score["score"] = int(valid_record["score"]) + 1

	var bad_tick: Dictionary = valid_record.duplicate(true)
	bad_tick["tick"] = int(valid_record["tick"]) - 1

	var bad_fuel: Dictionary = valid_record.duplicate(true)
	bad_fuel["fuel_remaining"] = float(valid_record["fuel_remaining"]) + 5.0

	var bad_init_fuel: Dictionary = valid_record.duplicate(true)
	bad_init_fuel["initial_fuel"] = float(valid_record["initial_fuel"]) + 10.0

	var bad_status: Dictionary = valid_record.duplicate(true)
	bad_status["status"] = Scoring.STATUS_DESTROYED

	var bad_hash: Dictionary = valid_record.duplicate(true)
	var orig_hash: String = str(valid_record["run_hash"])
	bad_hash["run_hash"] = orig_hash.substr(0, orig_hash.length() - 1) + ("0" if orig_hash.ends_with("f") else "f")

	var bad_seed: Dictionary = valid_record.duplicate(true)
	bad_seed["seed"] = int(valid_record["seed"]) + 1

	# Assert: Every tampered payload must be rejected as MISMATCH with non-empty reasons
	var cases: Array = [
		["altered score", bad_score],
		["altered tick", bad_tick],
		["altered fuel_remaining", bad_fuel],
		["altered initial_fuel", bad_init_fuel],
		["altered status", bad_status],
		["altered run_hash", bad_hash],
		["altered seed", bad_seed],
	]
	for pair in cases:
		var label: String = pair[0]
		var payload: Dictionary = pair[1]
		var res: Dictionary = ScoreVerifier.verify_run(payload)
		_assert_eq(res["verdict"], ScoreVerifier.RESULT_MISMATCH, "Tampered payload (%s) must return MISMATCH" % label)
		_assert_true(not bool(res["verified"]), "Tampered payload (%s) verified flag must be false" % label)
		_assert_true(not res["reasons"].is_empty(), "Tampered payload (%s) must emit mismatch reason(s)" % label)
	return true
