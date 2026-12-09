extends RefCounted

const Compiler = preload("res://core/vm/compiler.gd")
const DslVm = preload("res://core/vm/vm.gd")
const CapabilityCatalog = preload("res://core/progression/capability_catalog.gd")
const SimState = preload("res://core/sim/simulation_state.gd")
const Scoring = preload("res://core/sim/scoring.gd")
const ScoreVerifier = preload("res://core/sim/score_verifier.gd")
const RunReceipt = preload("res://core/sim/run_receipt.gd")
const StarterTemplate = preload("res://core/sim/starter_template.gd")

var _failures: Array[String] = []
var _tests_run: int = 0


func run_all() -> Dictionary:
	_failures.clear()
	_tests_run = 0

	_run_test("compile_gating_locked_sensors_and_unlock_pass", _test_compile_gating_locked_sensors_and_unlock_pass)
	_run_test("compile_gating_locked_math_builtins_and_unlock_pass", _test_compile_gating_locked_math_builtins_and_unlock_pass)
	_run_test("compile_gating_vm_instruction_tiers_1_2_3", _test_compile_gating_vm_instruction_tiers_1_2_3)
	_run_test("runtime_gating_vm_gas_tiers_1_2_3_and_atomic_rollback", _test_runtime_gating_vm_gas_tiers_1_2_3_and_atomic_rollback)
	_run_test("sim_score_verifier_and_receipt_capability_mask_parity", _test_sim_score_verifier_and_receipt_capability_mask_parity)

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
		print("[TIER1][CAP_GATE] PASS: %s" % name)


func _assert_true(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)


func _assert_eq(actual: Variant, expected: Variant, msg: String) -> void:
	if actual != expected:
		_failures.append("%s: expected '%s', got '%s'" % [msg, str(expected), str(actual)])


func _test_compile_gating_locked_sensors_and_unlock_pass() -> bool:
	# Arrange: One script per gated sensor family
	var sensor_cases: Array = [
		["wind_x", CapabilityCatalog.CAP_WIND_GRAV_PROBE],
		["grav_y", CapabilityCatalog.CAP_WIND_GRAV_PROBE],
		["lidar_x", CapabilityCatalog.CAP_LIDAR_ARRAY],
		["obstacle_gap_dy", CapabilityCatalog.CAP_LIDAR_ARRAY],
		["door_open", CapabilityCatalog.CAP_DOOR_CYCLE_SENSOR],
		["door_switch_dx", CapabilityCatalog.CAP_DOOR_CYCLE_SENSOR],
		["door_switch_dy", CapabilityCatalog.CAP_DOOR_CYCLE_SENSOR],
		["pad_nx", CapabilityCatalog.CAP_PAD_VECTOR_SENSOR],
		["threat_dist", CapabilityCatalog.CAP_THREAT_RADAR],
	]

	for entry in sensor_cases:
		var ident: String = entry[0]
		var req_cap: String = entry[1]
		var src: String = "fn on_tick() {\n\tlet v = %s\n\tset_thrust(clamp(v, 0.0, 1.0), 0.0, 0.0, 0.0, 0.0)\n}\n" % ident

		# Act 1: Compile with starter mask only -> must fail loudly with capability error
		var locked_res: Dictionary = Compiler.compile(src, CapabilityCatalog.DEFAULT_MASK)
		# Act 2: Compile with required capability bit enabled -> must succeed
		var unlocked_mask: int = CapabilityCatalog.add_capability(CapabilityCatalog.DEFAULT_MASK, req_cap)
		var unlocked_res: Dictionary = Compiler.compile(src, unlocked_mask)

		# Assert
		_assert_true(not bool(locked_res["ok"]), "Sensor '%s' must be rejected under DEFAULT_MASK" % ident)
		_assert_true(not locked_res["errors"].is_empty(), "Locked sensor '%s' must report compile error" % ident)
		if not locked_res["errors"].is_empty():
			var msg: String = str(locked_res["errors"][0]["message"])
			_assert_true(msg.contains(ident) and msg.contains(req_cap), "Error for '%s' must identify sensor and required capability '%s' (got '%s')" % [ident, req_cap, msg])
		_assert_true(bool(unlocked_res["ok"]), "Sensor '%s' must compile once '%s' is equipped" % [ident, req_cap])

	# Invalid masks rejected cleanly
	for bad_mask in [0, -1, 4096]:
		var res_bad: Dictionary = Compiler.compile("fn on_tick() {}", bad_mask)
		_assert_true(not bool(res_bad["ok"]), "Invalid capability_mask %d must be rejected" % bad_mask)
	return true


func _test_compile_gating_locked_math_builtins_and_unlock_pass() -> bool:
	# Arrange
	var starter_math_src: String = """
fn on_tick() {
	let v = clamp(abs(min(max(sign(dx_to_pad), -1.0), 1.0)), 0.0, 1.0)
	set_thrust(v, 0.0, 0.0, 0.0, 0.0)
}
"""
	var trig_math_src: String = """
fn on_tick() {
	let v = clamp(sqrt(abs(sin(0.5) + cos(0.5) + atan2(1.0, 1.0))), 0.0, 1.0)
	set_thrust(v, 0.0, 0.0, 0.0, 0.0)
}
"""

	# Act
	var starter_ok: Dictionary = Compiler.compile(starter_math_src, CapabilityCatalog.DEFAULT_MASK)
	var trig_locked: Dictionary = Compiler.compile(trig_math_src, CapabilityCatalog.DEFAULT_MASK)
	var tier3_mask: int = CapabilityCatalog.add_capability(CapabilityCatalog.DEFAULT_MASK, CapabilityCatalog.CAP_VM_TIER_3_MATH)
	var trig_unlocked: Dictionary = Compiler.compile(trig_math_src, tier3_mask)

	# Assert
	_assert_true(bool(starter_ok["ok"]), "Starter math builtins (abs/min/max/clamp/sign) must compile under DEFAULT_MASK")
	_assert_true(not bool(trig_locked["ok"]), "Advanced math builtins (sqrt/sin/cos/atan2) must be rejected without vm_tier_3_math")
	if not trig_locked["errors"].is_empty():
		var msg: String = str(trig_locked["errors"][0]["message"])
		_assert_true(msg.contains(CapabilityCatalog.CAP_VM_TIER_3_MATH), "Locked math error must name vm_tier_3_math (got '%s')" % msg)
	_assert_true(bool(trig_unlocked["ok"]), "Advanced math builtins must compile once vm_tier_3_math is equipped")
	return true


func _make_script_with_n_adds(add_count: int) -> String:
	var lines: PackedStringArray = PackedStringArray(["fn on_tick() {", "\tlet acc = 0.0"])
	for _i in range(add_count):
		lines.append("\tacc = acc + 1.0")
	lines.append("\tset_thrust(0.0, 0.0, 0.0, 0.0, 0.0)")
	lines.append("}")
	return "\n".join(lines) + "\n"


func _test_compile_gating_vm_instruction_tiers_1_2_3() -> bool:
	# Arrange: Each "acc = acc + 1.0" emits 4 ops (LOAD_LOCAL, CONST, ADD, STORE_LOCAL)
	# 145 adds -> ~590 ops (> Tier 1 512, <= Tier 2 1024)
	# 280 adds -> ~1130 ops (> Tier 2 1024, <= Tier 3 2048)
	var mid_script: String = _make_script_with_n_adds(145)
	var large_script: String = _make_script_with_n_adds(280)

	var mask_t1: int = CapabilityCatalog.DEFAULT_MASK
	var mask_t2: int = CapabilityCatalog.add_capability(mask_t1, CapabilityCatalog.CAP_VM_TIER_2)
	var mask_t3: int = CapabilityCatalog.add_capability(mask_t1, CapabilityCatalog.CAP_VM_TIER_3_MATH)

	# Act & Assert: Tier 1 rejects mid_script, Tier 2 accepts it
	var mid_t1: Dictionary = Compiler.compile(mid_script, mask_t1)
	var mid_t2: Dictionary = Compiler.compile(mid_script, mask_t2)
	_assert_true(not bool(mid_t1["ok"]), "590-op script must fail VM Tier 1 (512 instruction cap)")
	if not mid_t1["errors"].is_empty():
		_assert_true(str(mid_t1["errors"][0]["message"]).contains("512"), "Tier 1 cap error must report 512 instructions")
	_assert_true(bool(mid_t2["ok"]), "590-op script must compile under VM Tier 2 (1024 instruction cap)")

	# Act & Assert: Tier 2 rejects large_script, Tier 3 accepts it
	var large_t2: Dictionary = Compiler.compile(large_script, mask_t2)
	var large_t3: Dictionary = Compiler.compile(large_script, mask_t3)
	_assert_true(not bool(large_t2["ok"]), "1130-op script must fail VM Tier 2 (1024 instruction cap)")
	if not large_t2["errors"].is_empty():
		_assert_true(str(large_t2["errors"][0]["message"]).contains("1024"), "Tier 2 cap error must report 1024 instructions")
	_assert_true(bool(large_t3["ok"]), "1130-op script must compile under VM Tier 3 (2048 instruction cap)")
	return true


func _test_runtime_gating_vm_gas_tiers_1_2_3_and_atomic_rollback() -> bool:
	# Arrange: Loop script parameterized by iteration count (~9 ops/iter)
	# 55 iters -> ~505 ops (> Tier 1 400, <= Tier 2 700)
	# 90 iters -> ~820 ops (> Tier 2 700, <= Tier 3 1000)
	var make_loop := func(iters: int) -> String:
		return """
let committed = 10.0
fn on_tick() {
	committed = 999.0
	let i = 0.0
	while i < %d.0 {
		i = i + 1.0
	}
	set_thrust(0.5, 0.0, 0.0, 0.0, 0.0)
}
""" % iters

	var mask_t1: int = CapabilityCatalog.DEFAULT_MASK
	var mask_t2: int = CapabilityCatalog.add_capability(mask_t1, CapabilityCatalog.CAP_VM_TIER_2)
	var mask_t3: int = CapabilityCatalog.add_capability(mask_t1, CapabilityCatalog.CAP_VM_TIER_3_MATH)

	# Act 1: 55-iter loop under Tier 1 (faults + rolls back) vs Tier 2 (succeeds)
	var vm_t1 = DslVm.new()
	_assert_true(bool(vm_t1.load_source(make_loop.call(55), mask_t1)["ok"]), "55-iter loop compiles under Tier 1")
	var r_t1: Dictionary = vm_t1.execute_tick({}, 0)
	_assert_true(not bool(r_t1["ok"]), "505-op tick must exceed VM Tier 1 gas cap (400)")
	_assert_eq(str(r_t1["fault"]["code"]), "GAS_LIMIT", "Tier 1 gas overrun fault code must be GAS_LIMIT")
	_assert_eq(float(vm_t1.get_persistent_vars()["committed"]), 10.0, "Tier 1 GAS_LIMIT must roll back persistent var atomically")
	_assert_eq(float(r_t1["thrust"]["up"]), 0.0, "Tier 1 GAS_LIMIT must zero thrust")

	var vm_t2_ok = DslVm.new()
	_assert_true(bool(vm_t2_ok.load_source(make_loop.call(55), mask_t2)["ok"]), "55-iter loop compiles under Tier 2")
	var r_t2_ok: Dictionary = vm_t2_ok.execute_tick({}, 0)
	_assert_true(bool(r_t2_ok["ok"]), "505-op tick must succeed under VM Tier 2 gas cap (700)")
	_assert_eq(float(vm_t2_ok.get_persistent_vars()["committed"]), 999.0, "Tier 2 valid tick commits persistent state")
	_assert_eq(float(r_t2_ok["thrust"]["up"]), 0.5, "Tier 2 valid tick applies thrust")

	# Act 2: 90-iter loop under Tier 2 (faults) vs Tier 3 (succeeds)
	var vm_t2_fail = DslVm.new()
	_assert_true(bool(vm_t2_fail.load_source(make_loop.call(90), mask_t2)["ok"]), "90-iter loop compiles under Tier 2")
	var r_t2_fail: Dictionary = vm_t2_fail.execute_tick({}, 0)
	_assert_true(not bool(r_t2_fail["ok"]) and str(r_t2_fail["fault"]["code"]) == "GAS_LIMIT", "820-op tick must fail Tier 2 gas cap (700)")

	var vm_t3_ok = DslVm.new()
	_assert_true(bool(vm_t3_ok.load_source(make_loop.call(90), mask_t3)["ok"]), "90-iter loop compiles under Tier 3")
	var r_t3_ok: Dictionary = vm_t3_ok.execute_tick({}, 0)
	_assert_true(bool(r_t3_ok["ok"]), "820-op tick must succeed under VM Tier 3 gas cap (1000)")

	# Act 3: Defense-in-depth runtime check on tampered bytecode with locked sensor slot
	var wind_bc_res: Dictionary = Compiler.compile("fn on_tick() {\n\tlet w = wind_x\n\tset_thrust(0.4, 0.0, 0.0, 0.0, 0.0)\n}\n", CapabilityCatalog.ALL_MASK)
	_assert_true(bool(wind_bc_res["ok"]), "Wind script compiles under ALL_MASK")
	var tampered_bc: Dictionary = wind_bc_res["bytecode"].duplicate(true)
	var vm_mismatch = DslVm.new()
	_assert_true(not vm_mismatch.load_bytecode(tampered_bc, mask_t1), "load_bytecode must reject mismatched expected_capability_mask")
	tampered_bc["capability_mask"] = mask_t1
	var vm_tampered = DslVm.new()
	_assert_true(vm_tampered.load_bytecode(tampered_bc, mask_t1), "Tampered bytecode loads into VM for defense-in-depth test")
	var r_tampered: Dictionary = vm_tampered.execute_tick({"wind_x": 500.0}, 0)
	_assert_true(not bool(r_tampered["ok"]) and str(r_tampered["fault"]["code"]) == "CAPABILITY_LOCKED", "VM runtime must block locked sensor LOAD_TELEMETRY with CAPABILITY_LOCKED")
	_assert_eq(float(r_tampered["thrust"]["up"]), 0.0, "CAPABILITY_LOCKED runtime fault must zero thrust")
	return true


func _test_sim_score_verifier_and_receipt_capability_mask_parity() -> bool:
	# Arrange: Base-telemetry-only autopilot for Level 1 (uses zero wind/lidar/trig sensors)
	var starter_only_script: String = """
fn on_tick() {
	let abs_dx = abs(dx_to_pad)
	let target_vy = -2.6
	if abs_dx > 40.0 {
		if altitude < 90.0 {
			target_vy = 14.0
		} elif altitude > 190.0 {
			target_vy = -12.0
		} else {
			target_vy = 0.0
		}
	} elif altitude > 75.0 {
		target_vy = -22.0
	} elif altitude > 22.0 {
		target_vy = -8.5
	}
	let up_cmd = clamp(0.2067 + (target_vy - vy) * 0.22, 0.0, 1.0)
	let max_vx = 34.0
	if abs_dx < 60.0 {
		max_vx = 12.0
	}
	let target_vx = clamp(dx_to_pad * 0.28, -max_vx, max_vx)
	let lat_cmd = ((target_vx - vx) * 1.65 * mass) / max_thrust_lat
	let rot_cmd = (-angle * 0.08) - (angular_vel * 0.04)
	set_thrust(up_cmd, clamp(-lat_cmd, 0.0, 1.0), clamp(lat_cmd, 0.0, 1.0), clamp(rot_cmd, 0.0, 1.0), clamp(-rot_cmd, 0.0, 1.0))
}
"""

	# Act 1: Run starter-only script under DEFAULT_MASK (1) and verify via ScoreVerifier + RunReceipt
	var runner = SimState.new()
	var start_ok: Dictionary = runner.start("calibration", 1001, starter_only_script, CapabilityCatalog.DEFAULT_MASK)
	_assert_true(bool(start_ok["ok"]), "Starter-only autopilot must compile and start under DEFAULT_MASK")
	for _t in range(4500):
		if runner.status != Scoring.STATUS_RUNNING:
			break
		runner.step_with_script()

	var summary: Dictionary = runner.get_summary()
	var record: Dictionary = runner.build_verification_record()
	var ver: Dictionary = ScoreVerifier.verify_run(record)

	# Assert 1: Lands cleanly, verifies with capability_mask=1 and level metadata
	_assert_eq(str(summary["status"]), Scoring.STATUS_LANDED, "Starter-only script must LAND on Level 1")
	_assert_eq(int(summary["capability_mask"]), CapabilityCatalog.DEFAULT_MASK, "Summary records active capability_mask")
	_assert_eq(int(summary["vm_tier"]), 1, "Summary records VM tier 1")
	_assert_eq(str(summary["level_difficulty"]), "easy", "Summary includes level difficulty metadata")
	_assert_eq(str(ver["verdict"]), ScoreVerifier.RESULT_VERIFIED, "Restricted capability_mask run verifies as VERIFIED")
	_assert_eq(int(ver["replayed"]["capability_mask"]), CapabilityCatalog.DEFAULT_MASK, "Verifier output includes replayed capability_mask")

	# Act 2: Tamper capability_mask in verification record -> MISMATCH
	var tampered_mask: Dictionary = record.duplicate(true)
	tampered_mask["capability_mask"] = CapabilityCatalog.ALL_MASK
	_assert_eq(str(ScoreVerifier.verify_run(tampered_mask)["verdict"]), ScoreVerifier.RESULT_MISMATCH, "Altered capability_mask must produce MISMATCH")

	var invalid_mask_rec: Dictionary = record.duplicate(true)
	invalid_mask_rec["capability_mask"] = 9999
	_assert_eq(str(ScoreVerifier.verify_run(invalid_mask_rec)["verdict"]), ScoreVerifier.RESULT_MISMATCH, "Invalid capability_mask must produce MISMATCH")

	# Act 3: LEVEL_1_STARTER uses wind_x/clearance_left -> rejected under DEFAULT_MASK
	var blocked_starter = SimState.new()
	var blocked_res: Dictionary = blocked_starter.start("calibration", 1001, StarterTemplate.LEVEL_1_STARTER, CapabilityCatalog.DEFAULT_MASK)
	_assert_true(not bool(blocked_res["ok"]), "LEVEL_1_STARTER (uses wind/clearance sensors) must be blocked under DEFAULT_MASK")

	# Act 4: RunReceipt includes capability_mask + level_tier and round-trips cleanly
	var receipt: String = RunReceipt.format_receipt(summary, ver)
	var parsed: Dictionary = RunReceipt.parse_receipt_or_seed(receipt, "calibration")
	var bad_cap_receipt: Dictionary = RunReceipt.parse_receipt_or_seed("level_id=calibration seed=1001 capability_mask=9999", "calibration")
	_assert_true(receipt.contains("capability_mask: 1 (base_telemetry)"), "Receipt must display capability_mask and decoded capability list")
	_assert_true(receipt.contains("level_tier: easy"), "Receipt must include level_tier metadata")
	_assert_true(bool(parsed["ok"]) and int(parsed["capability_mask"]) == CapabilityCatalog.DEFAULT_MASK, "Receipt parser must round-trip capability_mask")
	_assert_true(not bool(bad_cap_receipt["ok"]), "Receipt parser must reject out-of-range capability_mask")
	return true
