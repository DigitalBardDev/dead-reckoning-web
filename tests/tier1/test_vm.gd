extends RefCounted

const Compiler = preload("res://core/vm/compiler.gd")
const Vm = preload("res://core/vm/vm.gd")

var _failures: Array[String] = []
var _tests_run: int = 0


func run_all() -> Dictionary:
	_failures.clear()
	_tests_run = 0

	_run_test("valid_control_script_and_clamping", _test_valid_control_script_and_clamping)
	_run_test("whitelisted_math_builtins", _test_whitelisted_math_builtins)
	_run_test("short_circuit_logical_operators", _test_short_circuit_logical_operators)
	_run_test("persistent_state_across_ticks", _test_persistent_state_across_ticks)
	_run_test("debug_rate_limit_and_ring_buffer", _test_debug_rate_limit_and_ring_buffer)
	_run_test("syntax_and_semantic_errors_with_lines", _test_syntax_and_semantic_errors_with_lines)
	_run_test("compile_guard_max_source_bytes", _test_compile_guard_max_source_bytes)
	_run_test("compile_guard_max_persistent_vars", _test_compile_guard_max_persistent_vars)
	_run_test("compile_guard_max_ast_depth", _test_compile_guard_max_ast_depth)
	_run_test("compile_guard_max_instructions", _test_compile_guard_max_instructions)
	_run_test("runtime_guard_while_true_gas_cutoff", _test_runtime_guard_while_true_gas_cutoff)
	_run_test("runtime_guard_recursive_stack_overflow", _test_runtime_guard_recursive_stack_overflow)
	_run_test("runtime_valid_recursion_within_limit", _test_runtime_valid_recursion_within_limit)
	_run_test("atomic_rollback_div_by_zero", _test_atomic_rollback_div_by_zero)
	_run_test("atomic_rollback_sqrt_negative", _test_atomic_rollback_sqrt_negative)
	_run_test("atomic_rollback_inf_overflow_and_mod_zero", _test_atomic_rollback_inf_overflow_and_mod_zero)
	_run_test("atomic_rollback_runtime_type_error", _test_atomic_rollback_runtime_type_error)
	_run_test("determinism_across_instances", _test_determinism_across_instances)

	return {
		"tests_run": _tests_run,
		"failures": _failures.duplicate(),
	}


func _run_test(name: String, fn_ref: Callable) -> void:
	_tests_run += 1
	var before: int = _failures.size()
	fn_ref.call()
	if _failures.size() == before:
		print("[TIER1][VM] PASS: %s" % name)


func _assert_true(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)


func _assert_eq(actual: Variant, expected: Variant, msg: String) -> void:
	if actual != expected:
		_failures.append("%s: expected '%s', got '%s'" % [msg, str(expected), str(actual)])


func _assert_near(actual: float, expected: float, eps: float, msg: String) -> void:
	if absf(actual - expected) > eps:
		_failures.append("%s: expected %.6f (+/- %.6f), got %.6f" % [msg, expected, eps, actual])


func _assert_zero_thrust(thrust: Dictionary, msg: String) -> void:
	for k in ["up", "left", "right", "cw", "ccw"]:
		_assert_near(float(thrust.get(k, -1.0)), 0.0, 1e-9, "%s (%s)" % [msg, k])


func _test_valid_control_script_and_clamping() -> void:
	# Arrange
	var src: String = """
# Simple hover and lateral trim controller
let integral = 0.0
let active = true

fn pd_term(err, rate, kp, kd) {
	return err * kp - rate * kd
}

fn on_tick() {
	if not active {
		set_thrust(0.0, 0.0, 0.0, 0.0, 0.0)
		return
	}
	let target_vy = -2.0
	let err = target_vy - vy
	integral = integral + err * dt
	let up_cmd = pd_term(err, 0.0, 0.5, 0.0) + integral

	let left_cmd = 0.0
	let right_cmd = 0.0
	if dx_to_pad > 5.0 and fuel > 0.0 {
		right_cmd = 1.5
	} elif dx_to_pad < -5.0 {
		left_cmd = -0.4
	} else {
		left_cmd = 0.25
	}

	let sum_loop = 0.0
	let i = 0.0
	while i < 4.0 {
		sum_loop = sum_loop + i
		i = i + 1.0
	}
	let cw_cmd = (sum_loop % 5.0) / 10.0
	let ccw_cmd = -(-0.2)
	set_thrust(up_cmd, left_cmd, right_cmd, cw_cmd, ccw_cmd)
}
"""
	var vm = Vm.new()

	# Act
	var compile_res: Dictionary = vm.load_source(src)
	var tick_res: Dictionary = vm.execute_tick({
		"vy": -4.0,
		"dx_to_pad": 12.0,
		"fuel": 50.0,
		"dt": 0.1,
	}, 0)

	# Assert
	_assert_true(compile_res["ok"], "Valid control script should compile cleanly")
	_assert_true(tick_res["ok"], "Valid control script should execute cleanly")
	_assert_eq(tick_res["fault"], null, "Valid control script should have no fault")
	# err = -2 - (-4) = 2.0; integral = 0.2; up_cmd = 2.0*0.5 + 0.2 = 1.2 -> clamped to 1.0
	_assert_near(tick_res["thrust"]["up"], 1.0, 1e-6, "up thrust should clamp to 1.0")
	_assert_near(tick_res["thrust"]["left"], 0.0, 1e-6, "left thrust should be 0.0")
	# right_cmd = 1.5 -> clamped to 1.0
	_assert_near(tick_res["thrust"]["right"], 1.0, 1e-6, "right thrust should clamp to 1.0")
	# sum_loop = 0+1+2+3 = 6; 6 % 5 = 1; 1 / 10 = 0.1
	_assert_near(tick_res["thrust"]["cw"], 0.1, 1e-6, "cw thrust should equal 0.1")
	_assert_near(tick_res["thrust"]["ccw"], 0.2, 1e-6, "ccw thrust should equal 0.2")

	# Test elif negative clamp branch
	var tick_res_2: Dictionary = vm.execute_tick({
		"vy": 0.0,
		"dx_to_pad": -10.0,
		"fuel": 50.0,
		"dt": 0.1,
	}, 1)
	_assert_true(tick_res_2["ok"], "Second tick should execute cleanly")
	_assert_near(tick_res_2["thrust"]["left"], 0.0, 1e-6, "Negative left thrust should clamp to 0.0")


func _test_whitelisted_math_builtins() -> void:
	# Arrange
	var src: String = """
let r_abs = 0.0
let r_min = 0.0
let r_max = 0.0
let r_clamp = 0.0
let r_sqrt = 0.0
let r_sin = 0.0
let r_cos = 0.0
let r_atan2 = 0.0
let r_sign_neg = 0.0
let r_sign_pos = 0.0
let r_deg = 0.0
let r_rad = 0.0

fn on_tick() {
	r_abs = abs(-7.5)
	r_min = min(3.0, -2.0)
	r_max = max(3.0, -2.0)
	r_clamp = clamp(15.0, 0.0, 10.0)
	r_sqrt = sqrt(9.0)
	r_sin = sin(deg_to_rad(90.0))
	r_cos = cos(deg_to_rad(180.0))
	r_atan2 = rad_to_deg(atan2(1.0, 1.0))
	r_sign_neg = sign(-42.0)
	r_sign_pos = sign(42.0)
	r_deg = rad_to_deg(deg_to_rad(45.0))
	r_rad = deg_to_rad(180.0)
}
"""
	var vm = Vm.new()

	# Act
	var compiled: Dictionary = vm.load_source(src)
	var tick_res: Dictionary = vm.execute_tick({}, 0)
	var vars: Dictionary = vm.get_persistent_vars()

	# Assert
	_assert_true(compiled["ok"], "Math builtins script should compile")
	_assert_true(tick_res["ok"], "Math builtins script should execute cleanly")
	_assert_near(vars["r_abs"], 7.5, 1e-6, "abs(-7.5)")
	_assert_near(vars["r_min"], -2.0, 1e-6, "min(3, -2)")
	_assert_near(vars["r_max"], 3.0, 1e-6, "max(3, -2)")
	_assert_near(vars["r_clamp"], 10.0, 1e-6, "clamp(15, 0, 10)")
	_assert_near(vars["r_sqrt"], 3.0, 1e-6, "sqrt(9)")
	_assert_near(vars["r_sin"], 1.0, 1e-6, "sin(90 deg)")
	_assert_near(vars["r_cos"], -1.0, 1e-6, "cos(180 deg)")
	_assert_near(vars["r_atan2"], 45.0, 1e-5, "atan2(1, 1) in deg")
	_assert_near(vars["r_sign_neg"], -1.0, 1e-6, "sign(-42)")
	_assert_near(vars["r_sign_pos"], 1.0, 1e-6, "sign(42)")
	_assert_near(vars["r_deg"], 45.0, 1e-5, "rad_to_deg(deg_to_rad(45))")
	_assert_near(vars["r_rad"], PI, 1e-6, "deg_to_rad(180)")


func _test_short_circuit_logical_operators() -> void:
	# Arrange
	var src: String = """
let a = false
let b = false
fn on_tick() {
	let denom = 0.0
	a = (denom != 0.0) and ((10.0 / denom) > 1.0)
	b = (denom == 0.0) or ((10.0 / denom) > 1.0)
}
"""
	var vm = Vm.new()

	# Act
	var compiled: Dictionary = vm.load_source(src)
	var tick_res: Dictionary = vm.execute_tick({}, 0)
	var vars: Dictionary = vm.get_persistent_vars()

	# Assert
	_assert_true(compiled["ok"], "Short-circuit script should compile")
	_assert_true(tick_res["ok"], "Short-circuit should avoid div-by-zero in unevaluated branch")
	_assert_eq(vars["a"], false, "false and (...) should evaluate to false")
	_assert_eq(vars["b"], true, "true or (...) should evaluate to true")


func _test_persistent_state_across_ticks() -> void:
	# Arrange
	var src: String = """
let start_alt = altitude
let counter = 0.0
let flipped = false

fn on_tick() {
	counter = counter + 1.0
	flipped = not flipped
	set_thrust(clamp(counter / 10.0, 0.0, 1.0), 0.0, 0.0, 0.0, 0.0)
}
"""
	var vm = Vm.new()
	var compiled: Dictionary = vm.load_source(src)
	_assert_true(compiled["ok"], "Persistent state script should compile")

	# Act
	var r0: Dictionary = vm.execute_tick({"altitude": 120.0}, 0)
	var r1: Dictionary = vm.execute_tick({"altitude": 80.0}, 1)
	var r2: Dictionary = vm.execute_tick({"altitude": 40.0}, 2)
	var vars: Dictionary = vm.get_persistent_vars()

	# Assert
	_assert_true(r0["ok"] and r1["ok"] and r2["ok"], "All 3 ticks should succeed")
	_assert_near(vars["start_alt"], 120.0, 1e-6, "Top-level let should initialize once at tick 0")
	_assert_near(vars["counter"], 3.0, 1e-6, "Persistent counter should accumulate across ticks")
	_assert_eq(vars["flipped"], true, "Persistent bool should toggle 3 times (false -> true)")
	_assert_near(r2["thrust"]["up"], 0.3, 1e-6, "Tick 2 up thrust should reflect counter=3")

	# Reset must re-run tick-0 initialization cleanly
	vm.reset()
	var r_reset: Dictionary = vm.execute_tick({"altitude": 55.0}, 0)
	var vars_after_reset: Dictionary = vm.get_persistent_vars()
	_assert_true(r_reset["ok"], "Post-reset tick 0 should succeed")
	_assert_near(vars_after_reset["start_alt"], 55.0, 1e-6, "Reset should re-initialize start_alt")
	_assert_near(vars_after_reset["counter"], 1.0, 1e-6, "Reset should restart counter from 0")


func _test_debug_rate_limit_and_ring_buffer() -> void:
	# Arrange
	var src: String = """
let seq = 0.0
fn on_tick() {
	let i = 0.0
	while i < 12.0 {
		seq = seq + 1.0
		debug("seq", seq)
		i = i + 1.0
	}
}
"""
	var vm = Vm.new()
	var compiled: Dictionary = vm.load_source(src)
	_assert_true(compiled["ok"], "Debug script should compile")

	# Act: tick 0 emits 12 debug calls -> rate-limited to 8
	var r0: Dictionary = vm.execute_tick({}, 0)
	var log_after_t0: Array[Dictionary] = vm.get_debug_log()

	# Assert rate limit per tick
	_assert_true(r0["ok"], "Debug tick 0 should succeed")
	_assert_eq(log_after_t0.size(), 8, "Debug output must be rate-limited to 8 entries per tick")
	_assert_eq(log_after_t0[0]["label"], "seq", "Debug label should match")
	_assert_near(log_after_t0[0]["value"], 1.0, 1e-6, "First debug value should be 1.0")
	_assert_near(log_after_t0[7]["value"], 8.0, 1e-6, "Eighth debug value should be 8.0")

	# Act: run 9 more ticks (total 10 ticks * 8 = 80 entries -> ring buffer caps at 64)
	for t in range(1, 10):
		var rt: Dictionary = vm.execute_tick({}, t)
		_assert_true(rt["ok"], "Debug tick %d should succeed" % t)
	var log_after_10: Array[Dictionary] = vm.get_debug_log()

	# Assert 64-entry ring buffer drops oldest 16 entries (ticks 0 and 1)
	_assert_eq(log_after_10.size(), 64, "Debug ring buffer must cap at 64 entries")
	_assert_eq(log_after_10[0]["tick"], 2, "Oldest retained entry should be from tick 2")
	_assert_eq(log_after_10[63]["tick"], 9, "Newest retained entry should be from tick 9")

	# Negative compile checks for debug & string literals
	var bad_label: Dictionary = Compiler.compile("fn on_tick() { debug(1.0, 2.0) }")
	_assert_true(not bad_label["ok"], "debug() with non-string label must fail compile")
	var bad_str_var: Dictionary = Compiler.compile("let s = \"nope\"\nfn on_tick() {}")
	_assert_true(not bad_str_var["ok"], "String variable declaration must fail compile")


func _test_syntax_and_semantic_errors_with_lines() -> void:
	# Arrange & Act: syntax error on line 4
	var syn_src: String = "let a = 1.0\nfn on_tick() {\n\tlet b = 2.0\n\tlet c = *\n}\n"
	var syn_res: Dictionary = Compiler.compile(syn_src)

	# Assert
	_assert_true(not syn_res["ok"], "Syntax error script must fail compile")
	_assert_eq(syn_res["bytecode"], null, "Failed compile must return null bytecode")
	_assert_true(syn_res["errors"].size() >= 1, "Failed compile must report at least one error")
	if not syn_res["errors"].is_empty():
		_assert_eq(syn_res["errors"][0]["line"], 4, "Syntax error must report exact line 4")

	# Missing on_tick()
	var no_entry: Dictionary = Compiler.compile("let x = 1.0\nfn helper() { return x }")
	_assert_true(not no_entry["ok"], "Script without on_tick() must fail compile")

	# on_tick() with parameters
	var bad_entry: Dictionary = Compiler.compile("\n\nfn on_tick(x) { return x }")
	_assert_true(not bad_entry["ok"], "on_tick with parameters must fail compile")
	if not bad_entry["errors"].is_empty():
		_assert_eq(bad_entry["errors"][0]["line"], 3, "on_tick signature error must report line 3")

	# Unauthorized global / ambient authority
	var unauth: Dictionary = Compiler.compile("fn on_tick() {\n\tlet x = OS\n}")
	_assert_true(not unauth["ok"], "Unauthorized identifier 'OS' must fail compile")
	if not unauth["errors"].is_empty():
		_assert_eq(unauth["errors"][0]["line"], 2, "Unauthorized identifier must report line 2")

	var unauth_call: Dictionary = Compiler.compile("fn on_tick() {\n\tget_tree()\n}")
	_assert_true(not unauth_call["ok"], "Unauthorized call 'get_tree()' must fail compile")

	# Read-only telemetry mutation
	var mutate_tel: Dictionary = Compiler.compile("fn on_tick() {\n\tvy = 0.0\n}")
	_assert_true(not mutate_tel["ok"], "Assigning to read-only telemetry 'vy' must fail compile")
	if not mutate_tel["errors"].is_empty():
		_assert_eq(mutate_tel["errors"][0]["line"], 2, "Read-only telemetry mutation must report line 2")

	# Unexpected lexer character
	var bad_char: Dictionary = Compiler.compile("fn on_tick() {\n\tlet x = @1\n}")
	_assert_true(not bad_char["ok"], "Unexpected character '@' must fail compile")
	if not bad_char["errors"].is_empty():
		_assert_eq(bad_char["errors"][0]["line"], 2, "Unexpected character must report line 2")


func _test_compile_guard_max_source_bytes() -> void:
	# Arrange: exact boundary 16,384 vs 16,385 bytes
	var base: String = "fn on_tick() {}\n"
	var pad_exact: String = "# " + "a".repeat(Compiler.MAX_SOURCE_BYTES - base.length() - 2)
	var src_exact: String = base + pad_exact
	var src_over: String = src_exact + "b"

	# Act
	var ok_res: Dictionary = Compiler.compile(src_exact)
	var fail_res: Dictionary = Compiler.compile(src_over)

	# Assert
	_assert_eq(src_exact.to_utf8_buffer().size(), 16384, "Boundary test source must be exactly 16,384 bytes")
	_assert_true(ok_res["ok"], "16,384-byte source should pass size guard")
	_assert_true(not fail_res["ok"], "16,385-byte source must be rejected")
	_assert_eq(fail_res["bytecode"], null, "Oversized source must return null bytecode")


func _test_compile_guard_max_persistent_vars() -> void:
	# Arrange: 64 persistent vars passes, 65 fails
	var lines_64: PackedStringArray = PackedStringArray()
	for i in range(64):
		lines_64.append("let v%d = 0.0" % i)
	lines_64.append("fn on_tick() {}")
	var src_64: String = "\n".join(lines_64)

	var lines_65: PackedStringArray = PackedStringArray()
	for i in range(65):
		lines_65.append("let v%d = 0.0" % i)
	lines_65.append("fn on_tick() {}")
	var src_65: String = "\n".join(lines_65)

	# Act
	var res_64: Dictionary = Compiler.compile(src_64)
	var res_65: Dictionary = Compiler.compile(src_65)

	# Assert
	_assert_true(res_64["ok"], "64 persistent variables should compile")
	_assert_true(not res_65["ok"], "65 persistent variables must be rejected")
	if not res_65["errors"].is_empty():
		_assert_eq(res_65["errors"][0]["line"], 65, "65th persistent var error should report line 65")


func _test_compile_guard_max_ast_depth() -> void:
	# Arrange: deep parentheses (>32) and deep nested if blocks (>32)
	var deep_parens: String = "fn on_tick() {\n\tlet x = " + "(".repeat(40) + "1.0" + ")".repeat(40) + "\n}"
	var deep_ifs: String = "fn on_tick() {\n" + "if true { ".repeat(35) + "let x = 1.0 " + "}".repeat(35) + "\n}"

	# Act
	var paren_res: Dictionary = Compiler.compile(deep_parens)
	var if_res: Dictionary = Compiler.compile(deep_ifs)

	# Assert
	_assert_true(not paren_res["ok"], "Parenthesis nesting > 32 must be rejected")
	_assert_true(not if_res["ok"], "Nested if blocks > 32 must be rejected")
	_assert_eq(paren_res["bytecode"], null, "AST depth failure must return null bytecode")


func _test_compile_guard_max_instructions() -> void:
	# Arrange: generate > 2,048 instructions within < 16 KB source
	# Each "a=a+1;" is 6 bytes and emits 4 instructions (LOAD_GLOBAL, CONST, ADD, STORE_GLOBAL) -> 600 reps = 2,400 ops (~3.6 KB)
	var body_stmts: String = "a=a+1;".repeat(600)
	var src: String = "let a = 0.0\nfn on_tick() {\n" + body_stmts + "\n}"

	# Act
	var res: Dictionary = Compiler.compile(src)

	# Assert
	_assert_true(src.to_utf8_buffer().size() <= Compiler.MAX_SOURCE_BYTES, "Test source must stay under 16KB to test instruction cap")
	_assert_true(not res["ok"], "Bytecode exceeding 2,048 instructions must be rejected")
	_assert_eq(res["bytecode"], null, "Instruction cap failure must return null bytecode")


func _test_runtime_guard_while_true_gas_cutoff() -> void:
	# Arrange
	var src: String = """
let runs = 0.0
fn on_tick() {
	runs = runs + 1.0
	set_thrust(1.0, 0.5, 0.5, 0.2, 0.2)
	if tick >= 1.0 {
		while true {
			runs = runs + 1.0
		}
	}
}
"""
	var vm = Vm.new()
	_assert_true(vm.load_source(src)["ok"], "Gas test script should compile")

	# Act: tick 0 commits runs = 1.0; tick 1 hits infinite loop
	var r0: Dictionary = vm.execute_tick({}, 0)
	var r1: Dictionary = vm.execute_tick({}, 1)
	var vars_after_fault: Dictionary = vm.get_persistent_vars()

	# Assert
	_assert_true(r0["ok"], "Tick 0 should succeed")
	_assert_near(r0["thrust"]["up"], 1.0, 1e-6, "Tick 0 thrust should commit")
	_assert_true(not r1["ok"], "Tick 1 infinite loop must fault")
	_assert_eq(r1["fault"]["code"], "GAS_LIMIT", "Infinite loop must report GAS_LIMIT")
	_assert_eq(r1["fault"]["tick"], 1, "Fault must record tick 1")
	_assert_true(r1["fault"]["line"] >= 7 and r1["fault"]["line"] <= 9, "Fault line must point inside while loop")
	_assert_zero_thrust(r1["thrust"], "Gas cutoff must zero all thrusters")
	_assert_near(vars_after_fault["runs"], 1.0, 1e-6, "Gas cutoff must roll back staged persistent writes")


func _test_runtime_guard_recursive_stack_overflow() -> void:
	# Arrange
	var src: String = """
let counter = 5.0
fn recurse(n) {
	return recurse(n + 1.0)
}
fn on_tick() {
	counter = 999.0
	set_thrust(0.9, 0.0, 0.0, 0.0, 0.0)
	let x = recurse(0.0)
}
"""
	var vm = Vm.new()
	_assert_true(vm.load_source(src)["ok"], "Recursive script should compile")

	# Act
	var r0: Dictionary = vm.execute_tick({}, 0)
	var vars: Dictionary = vm.get_persistent_vars()

	# Assert
	_assert_true(not r0["ok"], "Unbounded recursion must fault")
	_assert_eq(r0["fault"]["code"], "STACK_OVERFLOW", "Unbounded recursion must report STACK_OVERFLOW")
	_assert_eq(r0["fault"]["tick"], 0, "Fault must record tick 0")
	_assert_eq(r0["fault"]["line"], 4, "Stack overflow must report recursive call line 4")
	_assert_zero_thrust(r0["thrust"], "Stack overflow must zero all thrusters")
	_assert_near(vars["counter"], 5.0, 1e-6, "Stack overflow must roll back counter to initialized 5.0")


func _test_runtime_valid_recursion_within_limit() -> void:
	# Arrange: depth 11 (on_tick + 10 frames) is well within MAX_CALL_DEPTH=16
	var src: String = """
let total = 0.0
fn sum_to(n) {
	if n <= 0.0 {
		return 0.0
	}
	return n + sum_to(n - 1.0)
}
fn on_tick() {
	total = sum_to(10.0)
}
"""
	var vm = Vm.new()
	_assert_true(vm.load_source(src)["ok"], "Bounded recursion script should compile")

	# Act
	var r0: Dictionary = vm.execute_tick({}, 0)
	var vars: Dictionary = vm.get_persistent_vars()

	# Assert
	_assert_true(r0["ok"], "Bounded recursion within depth 16 should succeed")
	_assert_near(vars["total"], 55.0, 1e-6, "sum_to(10) should equal 55.0")


func _test_atomic_rollback_div_by_zero() -> void:
	# Arrange
	var src: String = """
let saved = 10.0
fn on_tick() {
	if tick == 0.0 {
		saved = 42.0
		set_thrust(0.75, 0.1, 0.2, 0.3, 0.4)
		return
	}
	if tick == 1.0 {
		saved = 999.0
		set_thrust(1.0, 1.0, 1.0, 1.0, 1.0)
		let boom = 1.0 / 0.0
		return
	}
	saved = saved + 1.0
	set_thrust(0.5, 0.0, 0.0, 0.0, 0.0)
}
"""
	var vm = Vm.new()
	_assert_true(vm.load_source(src)["ok"], "Div-by-zero test script should compile")

	# Act
	var r0: Dictionary = vm.execute_tick({}, 0)
	var r1: Dictionary = vm.execute_tick({}, 1)
	var vars_after_r1: Dictionary = vm.get_persistent_vars()
	var r2: Dictionary = vm.execute_tick({}, 2)
	var vars_after_r2: Dictionary = vm.get_persistent_vars()

	# Assert
	_assert_true(r0["ok"], "Tick 0 should succeed")
	_assert_true(not r1["ok"], "Tick 1 div-by-zero must fault")
	_assert_eq(r1["fault"]["code"], "DIV_BY_ZERO", "Fault code must be DIV_BY_ZERO")
	_assert_eq(r1["fault"]["tick"], 1, "Fault tick must be 1")
	_assert_eq(r1["fault"]["line"], 12, "Fault line must be exact line 12 (1.0 / 0.0)")
	_assert_zero_thrust(r1["thrust"], "Div-by-zero must zero all thrusters")
	_assert_near(vars_after_r1["saved"], 42.0, 1e-6, "Div-by-zero must discard staged saved=999.0 and keep 42.0")
	# Next tick recovers cleanly from untouched persistent state
	_assert_true(r2["ok"], "Tick 2 after fault must continue cleanly")
	_assert_near(vars_after_r2["saved"], 43.0, 1e-6, "Tick 2 must increment rolled-back value 42.0 -> 43.0")
	_assert_near(r2["thrust"]["up"], 0.5, 1e-6, "Tick 2 thrust should resume normally")


func _test_atomic_rollback_sqrt_negative() -> void:
	# Arrange
	var src: String = """
let state = 7.0
fn on_tick() {
	state = 123.0
	set_thrust(0.8, 0.4, 0.2, 0.1, 0.9)
	let bad = sqrt(-1.0)
}
"""
	var vm = Vm.new()
	_assert_true(vm.load_source(src)["ok"], "sqrt(-1.0) test script should compile")

	# Act
	var r0: Dictionary = vm.execute_tick({}, 0)
	var vars: Dictionary = vm.get_persistent_vars()

	# Assert
	_assert_true(not r0["ok"], "sqrt(-1.0) must fault")
	_assert_eq(r0["fault"]["code"], "NAN_INF", "sqrt(-1.0) must report NAN_INF")
	_assert_eq(r0["fault"]["tick"], 0, "Fault tick must be 0")
	_assert_eq(r0["fault"]["line"], 6, "sqrt(-1.0) must report exact line 6")
	_assert_zero_thrust(r0["thrust"], "sqrt(-1.0) fault must zero all thrusters")
	_assert_near(vars["state"], 7.0, 1e-6, "sqrt(-1.0) fault must roll back state to initialized 7.0")


func _test_atomic_rollback_inf_overflow_and_mod_zero() -> void:
	# Arrange
	var inf_src: String = """
let val = 3.0
fn on_tick() {
	val = 88.0
	set_thrust(1.0, 0.0, 0.0, 0.0, 0.0)
	let huge = 1e308 * 10.0
}
"""
	var mod_src: String = """
let val = 4.0
fn on_tick() {
	val = 77.0
	set_thrust(1.0, 0.0, 0.0, 0.0, 0.0)
	let bad = 5.0 % 0.0
}
"""
	var vm_inf = Vm.new()
	var vm_mod = Vm.new()
	_assert_true(vm_inf.load_source(inf_src)["ok"], "Inf overflow script should compile")
	_assert_true(vm_mod.load_source(mod_src)["ok"], "Mod-by-zero script should compile")

	# Act
	var r_inf: Dictionary = vm_inf.execute_tick({}, 0)
	var r_mod: Dictionary = vm_mod.execute_tick({}, 0)

	# Assert
	_assert_true(not r_inf["ok"], "Float overflow to Inf must fault")
	_assert_eq(r_inf["fault"]["code"], "NAN_INF", "Overflow fault code must be NAN_INF")
	_assert_zero_thrust(r_inf["thrust"], "Overflow fault must zero thrusters")
	_assert_near(vm_inf.get_persistent_vars()["val"], 3.0, 1e-6, "Overflow fault must roll back val")

	_assert_true(not r_mod["ok"], "Modulo by zero must fault")
	_assert_eq(r_mod["fault"]["code"], "DIV_BY_ZERO", "Mod-by-zero fault code must be DIV_BY_ZERO")
	_assert_zero_thrust(r_mod["thrust"], "Mod-by-zero fault must zero thrusters")
	_assert_near(vm_mod.get_persistent_vars()["val"], 4.0, 1e-6, "Mod-by-zero fault must roll back val")


func _test_atomic_rollback_runtime_type_error() -> void:
	# Arrange
	var src: String = """
let keep = 9.0
fn on_tick() {
	keep = 55.0
	set_thrust(0.6, 0.0, 0.0, 0.0, 0.0)
	let nope = 1.0 + true
}
"""
	var vm = Vm.new()
	_assert_true(vm.load_source(src)["ok"], "Runtime type error test script should compile")

	# Act
	var r0: Dictionary = vm.execute_tick({}, 0)

	# Assert
	_assert_true(not r0["ok"], "Adding float and bool must fault at runtime")
	_assert_eq(r0["fault"]["code"], "TYPE_ERROR", "Fault code must be TYPE_ERROR")
	_assert_eq(r0["fault"]["line"], 6, "Type error must report exact line 6")
	_assert_zero_thrust(r0["thrust"], "Type error must zero all thrusters")
	_assert_near(vm.get_persistent_vars()["keep"], 9.0, 1e-6, "Type error must roll back persistent var")


func _test_determinism_across_instances() -> void:
	# Arrange
	var src: String = """
let accum = 0.0
fn on_tick() {
	accum = accum + sin(tick * 0.1) + cos(vy * 0.05)
	let up = clamp(0.5 - vy * 0.05 + accum * 0.01, 0.0, 1.0)
	debug("accum", accum)
	set_thrust(up, 0.0, 0.0, 0.0, 0.0)
}
"""
	var vm_a = Vm.new()
	var vm_b = Vm.new()
	_assert_true(vm_a.load_source(src)["ok"] and vm_b.load_source(src)["ok"], "Determinism script should compile")

	# Act & Assert across 20 ticks
	for t in range(20):
		var tel: Dictionary = {"vy": -5.0 + float(t) * 0.2, "tick": float(t)}
		var ra: Dictionary = vm_a.execute_tick(tel, t)
		var rb: Dictionary = vm_b.execute_tick(tel, t)
		_assert_eq(ra["ok"], rb["ok"], "Determinism ok parity at tick %d" % t)
		_assert_eq(ra["ops_used"], rb["ops_used"], "Determinism ops_used parity at tick %d" % t)
		_assert_eq(ra["thrust"], rb["thrust"], "Determinism thrust parity at tick %d" % t)

	_assert_eq(vm_a.get_persistent_vars(), vm_b.get_persistent_vars(), "Determinism persistent vars parity")
	_assert_eq(vm_a.get_debug_log(), vm_b.get_debug_log(), "Determinism debug log parity")

	# Phase A tick-0 fault must still account ops_used and ticks_executed for avg_gas_per_tick
	var vm_init_fault = Vm.new()
	_assert_true(vm_init_fault.load_source("let bad = 1.0 / 0.0\nfn on_tick() {}\n")["ok"], "Phase A fault script compiles")
	var init_fault_res: Dictionary = vm_init_fault.execute_tick({}, 0)
	_assert_true(not bool(init_fault_res["ok"]), "Phase A div-by-zero must fault on tick 0")
	_assert_true(int(init_fault_res["ops_used"]) > 0, "Phase A fault must report ops_used > 0")
	_assert_true(vm_init_fault.get_avg_gas_per_tick() > 0.0, "Phase A tick-0 fault must be counted in get_avg_gas_per_tick()")
