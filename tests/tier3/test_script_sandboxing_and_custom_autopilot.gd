extends RefCounted

const LevelDefinitions = preload("res://core/sim/level_definitions.gd")
const Scoring = preload("res://core/sim/scoring.gd")
const SimState = preload("res://core/sim/simulation_state.gd")
const SimController = preload("res://core/sim/simulation_controller.gd")
const ScoreVerifier = preload("res://core/sim/score_verifier.gd")
const StarterTemplate = preload("res://core/sim/starter_template.gd")
const ThrusterCommand = preload("res://core/sim/thruster_command.gd")
const SaveManagerV2 = preload("res://core/progression/save_manager_v2.gd")
const MainUiScene = preload("res://scenes/ui/main_ui.tscn")

# Independent blind-sensor autopilot for Level 4 (distinct from LEVEL_4_STARTER):
# Discovers the overhead vertical gate aperture edges via lidar_up scanning and dx_to_pad odometry,
# threads both horizontal gates via obstacle_dist / obstacle_gap_dy / obstacle_gap_height / lidar_x,
# and lands softly via dx_to_pad / dy_to_pad / lidar_down without touching vgate_* telemetry.
const CUSTOM_BLIND_LEVEL4_AUTOPILOT: String = """
let phase = 0.0
let ap_left_dx = 0.0
let ap_right_dx = 0.0
let ap_mid_dx = 0.0
let saw_open_sky = false

fn on_tick() {
	let target_vx = 0.0
	let target_vy = 0.0

	if phase == 0.0 {
		# Liftoff to safe scan hover below overhead shelf, then probe left lip via lidar_up
		target_vy = clamp((62.0 - lidar_down) * 0.45, -10.0, 22.0)
		if lidar_down >= 48.0 {
			target_vx = -16.0
			if lidar_up < 240.0 {
				ap_left_dx = dx_to_pad
				saw_open_sky = false
				phase = 1.0
			}
		}
	} elif phase == 1.0 {
		# Sweep right across vertical aperture until hitting right shelf lip via lidar_up
		target_vy = clamp((62.0 - lidar_down) * 0.45, -10.0, 22.0)
		target_vx = 16.0
		if lidar_up > 320.0 {
			saw_open_sky = true
		}
		if saw_open_sky and lidar_up < 240.0 {
			ap_right_dx = dx_to_pad
			ap_mid_dx = (ap_left_dx + ap_right_dx) * 0.5
			phase = 2.0
		}
	} elif phase == 2.0 {
		# Center precisely beneath vertical aperture and climb clear above shelves and baffle
		let err_x = dx_to_pad - ap_mid_dx
		target_vx = clamp(err_x * 0.50, -18.0, 18.0)
		if abs(err_x) < 12.0 {
			target_vy = 30.0
		} else {
			target_vy = clamp((65.0 - lidar_down) * 0.45, -8.0, 14.0)
		}
		if lidar_down > 245.0 and lidar_x > 220.0 {
			phase = 3.0
		}
	} elif phase == 3.0 {
		# Traverse both horizontal gates strictly using obstacle gap + lidar sensors
		if obstacle_dist >= 999.0 {
			phase = 4.0
		} else {
			target_vy = clamp(obstacle_gap_dy * 0.48, -24.0, 30.0)
			let gap_tol = min(26.0, obstacle_gap_height * 0.18)
			if abs(obstacle_gap_dy) < gap_tol and lidar_x > 58.0 {
				let cruise = 44.0
				if obstacle_dist < 90.0 {
					cruise = 32.0
				}
				target_vx = clamp(dx_to_pad * 0.36, -cruise, cruise)
			} elif obstacle_dist < 160.0 or lidar_x < 105.0 {
				target_vx = clamp(dx_to_pad * 0.04, -3.5, 3.5)
			} else {
				target_vx = clamp(dx_to_pad * 0.22, -22.0, 22.0)
			}
			if lidar_down < 38.0 {
				target_vy = max(target_vy, 14.0)
			}
			if lidar_up < 34.0 {
				target_vy = min(target_vy, -12.0)
			}
		}
	} else {
		# Final pad approach and soft landing using dx_to_pad, dy_to_pad, and lidar_down
		let abs_dx = abs(dx_to_pad)
		if abs_dx > 34.0 {
			target_vx = clamp(dx_to_pad * 0.22, -40.0, 40.0)
			target_vy = clamp((dy_to_pad + 85.0) * 0.26, -20.0, 15.0)
			if lidar_down < 50.0 {
				target_vy = max(target_vy, 12.0)
			}
		} else {
			target_vx = clamp(dx_to_pad * 0.30, -8.5, 8.5)
			if lidar_down > 75.0 {
				target_vy = -22.0
			} elif lidar_down > 24.0 {
				target_vy = -9.0
			} else {
				target_vy = -2.3
			}
		}
	}

	let hover_up = (-gravity * mass - wind_y) / max_thrust_up
	let up_cmd = clamp(hover_up + (target_vy - vy) * 0.30, 0.0, 1.0)
	let lat_accel = (target_vx - vx) * 2.15 - (wind_x / mass)
	let lat_cmd = (lat_accel * mass) / max_thrust_lat
	let right_cmd = clamp(lat_cmd, 0.0, 1.0)
	let left_cmd = clamp(-lat_cmd, 0.0, 1.0)
	let rot_cmd = (-angle * 0.10) - (angular_vel * 0.05)
	let cw_cmd = clamp(rot_cmd, 0.0, 1.0)
	let ccw_cmd = clamp(-rot_cmd, 0.0, 1.0)
	set_thrust(up_cmd, left_cmd, right_cmd, cw_cmd, ccw_cmd)
}
"""

var _failures: Array[String] = []
var _tests_run: int = 0


func run_all(tree_root: Window = null) -> Dictionary:
	_failures.clear()
	_tests_run = 0

	_run_test("custom_blind_sensor_autopilot_clears_level4_verified", _test_custom_blind_sensor_autopilot_clears_level4_verified)
	_run_test("negative_naive_script_hits_gate_without_softlock", _test_negative_naive_script_hits_gate_without_softlock)
	_run_test("midflight_infinite_loop_gas_cutoff_does_not_freeze", _test_midflight_infinite_loop_gas_cutoff_does_not_freeze)
	_run_test("midflight_math_faults_atomic_rollback_and_safe_thrust", _test_midflight_math_faults_atomic_rollback_and_safe_thrust)
	_run_test("compile_guard_rejects_disallowed_calls_and_syntax_errors", _test_compile_guard_rejects_disallowed_calls_and_syntax_errors)
	_run_test("ui_console_ring_buffer_level4_logs_and_shift_limiter", func() -> bool: return _test_ui_console_ring_buffer_level4_logs_and_shift_limiter(tree_root))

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
		print("[TIER3][SCRIPT] PASS: %s" % name)


func _assert_true(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)


func _assert_eq(actual: Variant, expected: Variant, msg: String) -> void:
	if actual != expected:
		_failures.append("%s: expected '%s', got '%s'" % [msg, str(expected), str(actual)])


func _assert_near(actual: float, expected: float, eps: float, msg: String) -> void:
	if absf(actual - expected) > eps:
		_failures.append("%s: expected %.6f (+/- %.6f), got %.6f" % [msg, expected, eps, actual])


func _test_custom_blind_sensor_autopilot_clears_level4_verified() -> bool:
	# Arrange: Confirm script is distinct from LEVEL_4_STARTER and does not use vgate_* shortcuts
	_assert_true(CUSTOM_BLIND_LEVEL4_AUTOPILOT != StarterTemplate.LEVEL_4_STARTER, "Custom autopilot must be distinct from LEVEL_4_STARTER")
	_assert_true(not CUSTOM_BLIND_LEVEL4_AUTOPILOT.contains("vgate_"), "Custom blind-sensor autopilot must not use vgate_* shortcuts")

	# Act & Assert across both landing-wind (4049) and takeoff-wind (1) Level 4 seeds
	for seed_val in [4049, 1]:
		var runner = SimState.new()
		var start_res: Dictionary = runner.start("triple_gate", seed_val, CUSTOM_BLIND_LEVEL4_AUTOPILOT)
		_assert_true(start_res["ok"], "Custom blind autopilot must compile on seed %d: %s" % [seed_val, str(start_res)])
		if not start_res["ok"]:
			continue

		for _t in range(LevelDefinitions.MAX_TICKS + 1):
			if runner.status != Scoring.STATUS_RUNNING:
				break
			runner.step_with_script()

		var summary: Dictionary = runner.get_summary()
		var ver: Dictionary = ScoreVerifier.verify_run(runner.build_verification_record())

		_assert_eq(summary["liftoff_state"], Scoring.LIFTOFF_CLEARED, "Custom autopilot seed %d must clear liftoff" % seed_val)
		_assert_eq(summary["status"], Scoring.STATUS_LANDED, "Custom autopilot seed %d must LAND cleanly" % seed_val)
		_assert_near(float(summary["hull_damage"]), 0.0, 1e-6, "Custom autopilot seed %d must finish with 0%% hull damage" % seed_val)
		_assert_true(runner.vm.get_fault_log().is_empty(), "Custom autopilot seed %d must incur zero VM faults" % seed_val)
		_assert_eq(ver["verdict"], ScoreVerifier.RESULT_VERIFIED, "Custom autopilot seed %d must verify as VERIFIED" % seed_val)
	return true


func _test_negative_naive_script_hits_gate_without_softlock() -> bool:
	# Arrange: Naive script ignores obstacle_gap_dy and lidar_x, flying blindly right toward dx_to_pad
	var naive_script: String = """
fn on_tick() {
	let target_vy = 18.0
	if lidar_down > 110.0 {
		target_vy = 0.0
	}
	let hover_up = (-gravity * mass - wind_y) / max_thrust_up
	let up_cmd = clamp(hover_up + (target_vy - vy) * 0.25, 0.0, 1.0)
	let lat_cmd = clamp((38.0 - vx) * 0.45, 0.0, 1.0)
	set_thrust(up_cmd, 0.0, lat_cmd, 0.0, 0.0)
}
"""

	# Act: Execute twice on seed 4049 with strict MAX_TICKS ceiling
	var run_a = SimState.new()
	var run_b = SimState.new()
	_assert_true(run_a.start("triple_gate", 4049, naive_script)["ok"], "Naive script compiles")
	_assert_true(run_b.start("triple_gate", 4049, naive_script)["ok"], "Naive script compiles on repeat")

	for _t in range(LevelDefinitions.MAX_TICKS + 1):
		if run_a.status != Scoring.STATUS_RUNNING:
			break
		run_a.step_with_script()
	for _t in range(LevelDefinitions.MAX_TICKS + 1):
		if run_b.status != Scoring.STATUS_RUNNING:
			break
		run_b.step_with_script()

	var sum_a: Dictionary = run_a.get_summary()
	var sum_b: Dictionary = run_b.get_summary()
	var ver: Dictionary = ScoreVerifier.verify_run(run_a.build_verification_record())

	# Assert: Collides/damages/terminates deterministically without landing or soft-locking
	_assert_true(sum_a["status"] != Scoring.STATUS_RUNNING, "Naive script must terminate within MAX_TICKS (no soft-lock)")
	_assert_true(sum_a["status"] != Scoring.STATUS_LANDED, "Naive script ignoring gates must not land on Level 4")
	_assert_true(
		float(sum_a["hull_damage"]) > 0.0 or sum_a["status"] == Scoring.STATUS_DESTROYED or sum_a["status"] == Scoring.STATUS_ABORTED,
		"Naive script must register gate collision damage, destruction, or abort"
	)
	_assert_eq(sum_a["run_hash"], sum_b["run_hash"], "Naive collision outcome must be deterministic across runs")
	_assert_eq(ver["verdict"], ScoreVerifier.RESULT_VERIFIED, "ScoreVerifier must deterministically verify failed/collided run")
	return true


func _test_midflight_infinite_loop_gas_cutoff_does_not_freeze() -> bool:
	# Arrange: Normal liftoff for 40 ticks, then runaway infinite loop mid-flight
	var loop_script: String = """
let safe_ticks = 0.0
fn on_tick() {
	if tick < 40.0 {
		safe_ticks = safe_ticks + 1.0
		set_thrust(0.75, 0.0, 0.0, 0.0, 0.0)
	} else {
		safe_ticks = 9999.0
		let spin = 0.0
		while true {
			spin = spin + 1.0
		}
		set_thrust(1.0, 0.0, 0.0, 0.0, 0.0)
	}
}
"""
	var runner = SimState.new()
	_assert_true(runner.start("triple_gate", 4049, loop_script)["ok"], "Mid-flight loop script must compile")

	# Act: Step 40 healthy ticks, then 30 fault-triggering ticks (strict ceiling = 70 ticks)
	for _t in range(40):
		runner.step_with_script()
	var faults_before: int = runner.vm.get_fault_log().size()
	var globals_before: Dictionary = runner.vm.get_persistent_vars()

	for _t in range(30):
		if runner.status != Scoring.STATUS_RUNNING:
			break
		runner.step_with_script()

	var faults_after: Array[Dictionary] = runner.vm.get_fault_log()
	var globals_after: Dictionary = runner.vm.get_persistent_vars()
	var last_thrust: Dictionary = runner.vm.get_last_thrust()

	# Assert
	_assert_eq(faults_before, 0, "Healthy liftoff ticks 0..39 must incur zero VM faults")
	_assert_near(float(globals_before.get("safe_ticks", 0.0)), 40.0, 1e-6, "Persistent safe_ticks must reach 40 before loop")
	_assert_true(faults_after.size() >= 1, "Infinite loop mid-flight must record GAS_LIMIT VM fault(s)")
	if not faults_after.is_empty():
		_assert_eq(str(faults_after[0]["code"]), "GAS_LIMIT", "Infinite loop fault code must be GAS_LIMIT")
	_assert_near(float(globals_after.get("safe_ticks", 0.0)), 40.0, 1e-6, "GAS_LIMIT fault must atomically roll back persistent state to 40.0")
	_assert_near(float(last_thrust["up"]), 0.0, 1e-9, "GAS_LIMIT fault must zero thrust output safely")
	_assert_true(runner.tick >= 41, "60Hz simulation loop must continue advancing past gas cutoff without freezing")
	return true


func _test_midflight_math_faults_atomic_rollback_and_safe_thrust() -> bool:
	# Arrange: Level 4 scripts triggering div-by-zero, sqrt(-1.0), and runtime type error mid-flight on tick 25
	var fault_cases: Array = [
		[
			"div_by_zero",
			"DIV_BY_ZERO",
			"""
let counter = 0.0
fn on_tick() {
	if tick == 25.0 {
		counter = 777.0
		let boom = 1.0 / 0.0
		set_thrust(1.0, 0.0, 0.0, 0.0, 0.0)
	} else {
		counter = counter + 1.0
		set_thrust(0.65, 0.0, 0.0, 0.0, 0.0)
	}
}
"""
		],
		[
			"sqrt_negative",
			"NAN_INF",
			"""
let counter = 0.0
fn on_tick() {
	if tick == 25.0 {
		counter = 888.0
		let bad = sqrt(-1.0)
		set_thrust(1.0, 0.0, 0.0, 0.0, 0.0)
	} else {
		counter = counter + 1.0
		set_thrust(0.65, 0.0, 0.0, 0.0, 0.0)
	}
}
"""
		],
		[
			"runtime_type_error",
			"TYPE_ERROR",
			"""
let counter = 0.0
fn on_tick() {
	if tick == 25.0 {
		counter = 999.0
		let bad = true + 1.0
		set_thrust(1.0, 0.0, 0.0, 0.0, 0.0)
	} else {
		counter = counter + 1.0
		set_thrust(0.65, 0.0, 0.0, 0.0, 0.0)
	}
}
"""
		],
	]

	for entry in fault_cases:
		var label: String = entry[0]
		var expected_code: String = entry[1]
		var src: String = entry[2]

		var runner = SimState.new()
		_assert_true(runner.start("triple_gate", 4049, src)["ok"], "%s script must compile" % label)

		# Act 1: Step ticks 0..24 cleanly
		for _t in range(25):
			runner.step_with_script()
		_assert_eq(runner.vm.get_fault_log().size(), 0, "%s must have 0 faults before tick 25" % label)
		_assert_near(float(runner.vm.get_persistent_vars().get("counter", 0.0)), 25.0, 1e-6, "%s counter == 25 before fault" % label)

		# Act 2: Step fault tick 25 -> must roll back counter to 25 and zero thrust
		runner.step_with_script()
		var faults_at_25: Array[Dictionary] = runner.vm.get_fault_log()
		var counter_at_25: float = float(runner.vm.get_persistent_vars().get("counter", -1.0))
		var thrust_at_25: Dictionary = runner.vm.get_last_thrust()

		# Act 3: Step recovery tick 26 -> normal execution resumes with counter == 26
		runner.step_with_script()
		var counter_at_26: float = float(runner.vm.get_persistent_vars().get("counter", -1.0))
		var thrust_at_26: Dictionary = runner.vm.get_last_thrust()

		# Assert
		_assert_eq(faults_at_25.size(), 1, "%s must log exactly 1 fault on tick 25" % label)
		if not faults_at_25.is_empty():
			_assert_eq(str(faults_at_25[0]["code"]), expected_code, "%s fault code mismatch" % label)
		_assert_near(counter_at_25, 25.0, 1e-6, "%s must atomically roll back persistent counter on fault tick" % label)
		_assert_near(float(thrust_at_25["up"]), 0.0, 1e-9, "%s must zero upward thrust on fault tick" % label)
		_assert_near(counter_at_26, 26.0, 1e-6, "%s must recover cleanly on subsequent tick 26" % label)
		_assert_near(float(thrust_at_26["up"]), 0.65, 1e-6, "%s must resume valid thrust on subsequent tick 26" % label)
	return true


func _test_compile_guard_rejects_disallowed_calls_and_syntax_errors() -> bool:
	# Arrange: Disallowed external/OS/non-whitelisted calls and syntax errors
	var bad_scripts: Array = [
		["disallowed_eval", "fn on_tick() {\n\tlet x = eval(1.0)\n}"],
		["disallowed_randf", "fn on_tick() {\n\tlet r = randf()\n\tset_thrust(r, 0.0, 0.0, 0.0, 0.0)\n}"],
		["disallowed_os_call", "fn on_tick() {\n\tos_execute(\"ls\")\n}"],
		["missing_on_tick", "fn helper(a) {\n\treturn a + 1.0\n}"],
		["syntax_error", "fn on_tick() {\n\tlet broken = (1.0 + * 2.0)\n}"],
	]

	var ctrl: Node2D = SimController.new()
	for pair in bad_scripts:
		var label: String = pair[0]
		var src: String = pair[1]

		# Act
		var res: Dictionary = ctrl.start_run("triple_gate", 4049, SimController.MODE_AUTOPILOT, src)

		# Assert: Clean rejection before launch
		_assert_true(not bool(res.get("ok", true)), "Compile guard must reject '%s'" % label)
		_assert_true(res.has("errors") and not res["errors"].is_empty(), "Rejected '%s' must report compile error details" % label)
		_assert_true(not ctrl.is_running(), "SimulationController must remain inactive after rejecting '%s'" % label)
	ctrl.free()
	return true


func _test_ui_console_ring_buffer_level4_logs_and_shift_limiter(tree_root: Window) -> bool:
	# Arrange: Mount MainUi into SceneTree with isolated personal-bests file
	var tmp_pb: String = "user://test_tier3_level4_pb.json"
	if FileAccess.file_exists(tmp_pb):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_pb))
	if FileAccess.file_exists(tmp_pb + ".save_v2.json"):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_pb + ".save_v2.json"))
	var ui: Control = MainUiScene.instantiate()
	_assert_true(ui != null, "MainUi scene must instantiate for Tier 3 UI check")
	if ui == null:
		return true
	ui.set_personal_bests_path(tmp_pb)
	if tree_root != null:
		tree_root.add_child(ui)

	var bridge = ui.get_web_bridge()
	var ctrl: Node2D = ui.get_simulation_controller()

	# Instrument LEVEL_4_STARTER with periodic debug() telemetry (tick 0 and every 20 ticks)
	var instrumented_l4: String = StarterTemplate.LEVEL_4_STARTER.replace(
		"let abs_dx = abs(dx_to_pad)",
		"let abs_dx = abs(dx_to_pad)\n\tif tick % 20.0 == 0.0 {\n\t\tdebug(\"l4_tick\", tick)\n\t}"
	)

	# Act 1: Run full multi-thousand-tick Level 4 flight through MainUi + SimulationController
	_assert_true(ui.load_receipt_or_seed_text("triple_gate:4049")["ok"], "Select triple_gate before loading instrumented Level 4 script")
	var load_res: Dictionary = bridge.qa_load_script(instrumented_l4)
	_assert_true(load_res["ok"], "Instrumented Level 4 script must compile in MainUi")
	var start_res: Dictionary = bridge.qa_start_run("triple_gate", 4049, "autopilot")
	_assert_true(start_res["ok"], "Instrumented Level 4 run must start via MainUi")

	for _t in range(LevelDefinitions.MAX_TICKS + 1):
		if not ctrl.is_running():
			break
		ctrl.step_one_tick()

	var summary: Dictionary = ctrl.get_run_summary()
	var ver: Dictionary = bridge.qa_verify_score()
	var console_lines: Array[String] = ui.get_console_lines()
	var joined: String = "\n".join(console_lines)

	# Assert 1: Full Level 4 run landed, verified, and preserved early + late debug() logs in 1024-line ring buffer
	_assert_eq(ui.CONSOLE_RING_CAPACITY, 1024, "MainUi console ring buffer capacity must be 1024")
	_assert_eq(summary["status"], Scoring.STATUS_LANDED, "Instrumented Level 4 run must LAND")
	_assert_true(int(summary["tick"]) >= 2500, "Level 4 flight must span multi-thousand ticks")
	_assert_eq(ver["verdict"], ScoreVerifier.RESULT_VERIFIED, "Instrumented Level 4 run must verify as VERIFIED")
	_assert_true(console_lines.size() >= 150 and console_lines.size() <= 1024, "Console buffer must retain >= 150 lines without exceeding 1024")
	_assert_true(joined.contains("[DBG T0 "), "Early-flight tick 0 debug() entry must be retained after full Level 4 run")
	_assert_true(joined.contains("[DBG T2000 "), "Mid/late-flight tick 2000 debug() entry must be retained")

	# Verify full hash, copyable receipt, inline verification proof, and persisted Level 4 PB
	var copied_receipt: String = ui.copy_last_run_receipt()
	var modal_state: Dictionary = ui.get_summary_modal_state()
	var expected_hash: String = str(summary["run_hash"])
	_assert_eq(str(modal_state["full_hash"]), expected_hash, "Level 4 modal must display full 64-char run_hash")
	_assert_true(copied_receipt.contains("run_hash: " + expected_hash), "Level 4 copied receipt must include full run_hash")
	_assert_true(
		str(modal_state["verify_details"]).contains("VERIFIED") and str(modal_state["verify_details"]).contains("%d ticks" % int(summary["tick"])),
		"Level 4 inline verification proof must display VERIFIED and tick count"
	)
	_assert_eq(str(modal_state["feedback_text"]), "Receipt copied to clipboard", "Level 4 Copy Receipt must show clipboard confirmation")

	var reloaded_save = SaveManagerV2.new(tmp_pb + ".save_v2.json", tmp_pb + ".v1_none.json", true)
	var saved_l4_pb: Dictionary = reloaded_save.get_best_replay_for_seed("triple_gate", "autopilot", 4049)
	_assert_eq(int(saved_l4_pb.get("score", -1)), int(summary["score"]), "Persisted Level 4 seed PB score must match verified run")
	_assert_eq(str(saved_l4_pb.get("run_hash", "")), expected_hash, "Persisted Level 4 seed PB run_hash must match verified run")
	_assert_true(bool(saved_l4_pb.get("verified", false)), "Persisted Level 4 seed PB must record verified=true")

	# Act 2: Verify SHIFT hold-to-limit 25% manual thrust behavior on Level 4 via SimulationController
	var manual_start: Dictionary = bridge.qa_start_run("triple_gate", 4049, "manual")
	_assert_true(manual_start["ok"], "Manual Level 4 run must start cleanly")

	# Ensure deterministic teardown of injected Input states
	Input.action_press("thrust_up")
	Input.action_release("fine_thrust")
	ctrl.step_one_tick()
	var full_entry: Dictionary = ctrl.build_verification_record()["input_log"][0]

	Input.action_press("fine_thrust")
	var limiter_active_held: bool = ctrl.is_fine_thrust_limiter_active()
	ctrl.step_one_tick()
	var limited_entry: Dictionary = ctrl.build_verification_record()["input_log"][1]

	Input.action_release("fine_thrust")
	var limiter_active_released: bool = ctrl.is_fine_thrust_limiter_active()
	ctrl.step_one_tick()
	var restored_entry: Dictionary = ctrl.build_verification_record()["input_log"][2]

	Input.action_release("thrust_up")
	Input.action_release("fine_thrust")

	# Assert 2: SHIFT held caps manual thrust to 25%; releasing immediately restores 100%
	_assert_true(limiter_active_held, "Holding fine_thrust (SHIFT) must activate 25% limiter")
	_assert_true(not limiter_active_released, "Releasing fine_thrust (SHIFT) must deactivate limiter immediately")
	_assert_near(float(full_entry["up"]), 1.0, 1e-9, "Unlimited manual thrust_up must record 1.0")
	_assert_near(float(limited_entry["up"]), ThrusterCommand.FINE_THRUST_SCALE, 1e-9, "SHIFT-held manual thrust_up must cap to 0.25")
	_assert_near(float(restored_entry["up"]), 1.0, 1e-9, "Releasing SHIFT must restore manual thrust_up to 1.0 immediately")

	if tree_root != null:
		tree_root.remove_child(ui)
	ui.free()
	if FileAccess.file_exists(tmp_pb):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_pb))
	if FileAccess.file_exists(tmp_pb + ".save_v2.json"):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_pb + ".save_v2.json"))
	return true
