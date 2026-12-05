extends RefCounted

const Compiler = preload("res://core/vm/compiler.gd")
const Op = Compiler.OpCode
const Builtin = Compiler.BuiltinId

const MAX_OPS_PER_TICK: int = 1000
const MAX_CALL_DEPTH: int = 16
const MAX_VALUE_STACK: int = 256
const MAX_DEBUG_PER_TICK: int = 8
const DEBUG_RING_CAPACITY: int = 64
const FAULT_RING_CAPACITY: int = 64

var _bytecode: Dictionary = {}
var _loaded: bool = false
var _initialized: bool = false

var _globals: Array = []
var _last_thrust: Dictionary = _zero_thrust()
var _debug_log: Array[Dictionary] = []
var _debug_seq: int = 0
var _fault_log: Array[Dictionary] = []
var _last_fault: Variant = null


func load_source(source: String) -> Dictionary:
	var compiled: Dictionary = Compiler.compile(source)
	if not compiled["ok"]:
		_loaded = false
		return compiled
	load_bytecode(compiled["bytecode"])
	return compiled


func load_bytecode(bytecode: Dictionary) -> bool:
	if not bytecode.has("ops") or not bytecode.has("functions") or not bytecode.has("on_tick_func_id"):
		_loaded = false
		return false
	_bytecode = bytecode
	_loaded = true
	reset()
	return true


func reset() -> void:
	_initialized = false
	_globals = []
	if _loaded:
		var global_count: int = _bytecode["global_names"].size()
		_globals.resize(global_count)
		for i in range(global_count):
			_globals[i] = 0.0
	_last_thrust = _zero_thrust()
	_debug_log.clear()
	_debug_seq = 0
	_fault_log.clear()
	_last_fault = null


func is_loaded() -> bool:
	return _loaded


func get_persistent_vars() -> Dictionary:
	var result: Dictionary = {}
	if not _loaded:
		return result
	var names: PackedStringArray = _bytecode["global_names"]
	for i in range(names.size()):
		result[names[i]] = _globals[i]
	return result


func get_last_thrust() -> Dictionary:
	return _last_thrust.duplicate()


func get_debug_log() -> Array[Dictionary]:
	return _debug_log.duplicate(true)


func get_fault_log() -> Array[Dictionary]:
	return _fault_log.duplicate(true)


func get_last_fault() -> Variant:
	return _last_fault.duplicate() if _last_fault is Dictionary else null


func execute_tick(telemetry: Dictionary = {}, tick: int = -1) -> Dictionary:
	if not _loaded:
		var no_prog_fault: Dictionary = {
			"tick": tick if tick >= 0 else 0,
			"line": 0,
			"code": "NO_PROGRAM",
			"message": "No compiled bytecode loaded in VM.",
		}
		_record_fault(no_prog_fault)
		_last_thrust = _zero_thrust()
		return {
			"ok": false,
			"thrust": _zero_thrust(),
			"ops_used": 0,
			"fault": no_prog_fault,
		}

	var current_tick: int = tick if tick >= 0 else int(telemetry.get("tick", 0))
	var telemetry_values: PackedFloat64Array = _build_telemetry_array(telemetry, current_tick)

	var ops_state: Dictionary = {"ops_used": 0, "debug_count": 0}
	_last_fault = null

	# Phase A: Initialize top-level persistent variables once on first tick.
	if not _initialized:
		var init_entry_ip: int = int(_bytecode["init_entry_ip"])
		if init_entry_ip >= 0:
			var staged_init_globals: Array = _globals.duplicate()
			var dummy_thrust: PackedFloat64Array = PackedFloat64Array([0.0, 0.0, 0.0, 0.0, 0.0])
			var init_res: Dictionary = _run_chunk(
				init_entry_ip,
				[],
				staged_init_globals,
				dummy_thrust,
				telemetry_values,
				current_tick,
				ops_state
			)
			if not init_res["ok"]:
				_record_fault(init_res["fault"])
				_last_thrust = _zero_thrust()
				return {
					"ok": false,
					"thrust": _zero_thrust(),
					"ops_used": ops_state["ops_used"],
					"fault": init_res["fault"],
				}
			_globals = staged_init_globals
		_initialized = true

	# Phase B: Execute on_tick() with atomic staging for persistent vars and thrust.
	var staged_globals: Array = _globals.duplicate()
	var staged_thrust: PackedFloat64Array = PackedFloat64Array([0.0, 0.0, 0.0, 0.0, 0.0])
	var on_tick_id: int = int(_bytecode["on_tick_func_id"])
	var on_tick_desc: Dictionary = _bytecode["functions"][on_tick_id]

	var initial_locals: Array = []
	initial_locals.resize(int(on_tick_desc["local_count"]))
	for i in range(initial_locals.size()):
		initial_locals[i] = 0.0

	var frames: Array[Dictionary] = [{
		"return_ip": -1,
		"locals": initial_locals,
	}]

	var tick_res: Dictionary = _run_chunk(
		int(on_tick_desc["entry_ip"]),
		frames,
		staged_globals,
		staged_thrust,
		telemetry_values,
		current_tick,
		ops_state
	)

	if not tick_res["ok"]:
		# Atomic rollback: discard staged_globals and zero all thrusters for this tick.
		_record_fault(tick_res["fault"])
		_last_thrust = _zero_thrust()
		return {
			"ok": false,
			"thrust": _zero_thrust(),
			"ops_used": ops_state["ops_used"],
			"fault": tick_res["fault"],
		}

	# Commit staged persistent variables and clamped thruster commands.
	_globals = staged_globals
	_last_thrust = {
		"up": staged_thrust[0],
		"left": staged_thrust[1],
		"right": staged_thrust[2],
		"cw": staged_thrust[3],
		"ccw": staged_thrust[4],
	}
	return {
		"ok": true,
		"thrust": _last_thrust.duplicate(),
		"ops_used": ops_state["ops_used"],
		"fault": null,
	}


func _build_telemetry_array(telemetry: Dictionary, current_tick: int) -> PackedFloat64Array:
	var names: PackedStringArray = _bytecode["telemetry_names"]
	var arr: PackedFloat64Array = PackedFloat64Array()
	arr.resize(names.size())
	for i in range(names.size()):
		var key: String = names[i]
		if telemetry.has(key):
			var raw: Variant = telemetry[key]
			var v: float = float(raw) if (typeof(raw) == TYPE_FLOAT or typeof(raw) == TYPE_INT) else 0.0
			arr[i] = 0.0 if (is_nan(v) or is_inf(v)) else v
		elif key == "tick":
			arr[i] = float(current_tick)
		else:
			arr[i] = 0.0
	return arr


func _run_chunk(
	start_ip: int,
	frames: Array[Dictionary],
	staged_globals: Array,
	staged_thrust: PackedFloat64Array,
	telemetry_values: PackedFloat64Array,
	current_tick: int,
	ops_state: Dictionary
) -> Dictionary:
	var ops: PackedInt32Array = _bytecode["ops"]
	var arg_a: PackedInt32Array = _bytecode["arg_a"]
	var arg_b: PackedInt32Array = _bytecode["arg_b"]
	var lines: PackedInt32Array = _bytecode["lines"]
	var consts: Array = _bytecode["consts"]
	var strings: PackedStringArray = _bytecode["strings"]
	var functions: Array = _bytecode["functions"]

	var stack: Array = []
	var ip: int = start_ip
	var ops_len: int = ops.size()

	while ip >= 0 and ip < ops_len:
		var line: int = lines[ip]
		var ops_used: int = int(ops_state["ops_used"]) + 1
		ops_state["ops_used"] = ops_used
		if ops_used > MAX_OPS_PER_TICK:
			return _make_fault_result(
				current_tick,
				line,
				"GAS_LIMIT",
				"Execution exceeded per-tick gas limit of %d ops." % MAX_OPS_PER_TICK
			)

		var op: int = ops[ip]
		var a: int = arg_a[ip]
		var b: int = arg_b[ip]
		ip += 1

		match op:
			Op.CONST:
				if stack.size() >= MAX_VALUE_STACK:
					return _make_fault_result(current_tick, line, "STACK_OVERFLOW", "Operand stack overflow.")
				stack.append(consts[a])

			Op.LOAD_GLOBAL:
				if stack.size() >= MAX_VALUE_STACK:
					return _make_fault_result(current_tick, line, "STACK_OVERFLOW", "Operand stack overflow.")
				stack.append(staged_globals[a])

			Op.STORE_GLOBAL:
				staged_globals[a] = stack.pop_back()

			Op.LOAD_LOCAL:
				if stack.size() >= MAX_VALUE_STACK:
					return _make_fault_result(current_tick, line, "STACK_OVERFLOW", "Operand stack overflow.")
				stack.append(frames[frames.size() - 1]["locals"][a])

			Op.STORE_LOCAL:
				frames[frames.size() - 1]["locals"][a] = stack.pop_back()

			Op.LOAD_TELEMETRY:
				if stack.size() >= MAX_VALUE_STACK:
					return _make_fault_result(current_tick, line, "STACK_OVERFLOW", "Operand stack overflow.")
				stack.append(telemetry_values[a])

			Op.POP:
				stack.pop_back()

			Op.ADD, Op.SUB, Op.MUL, Op.DIV, Op.MOD:
				var rhs: Variant = stack.pop_back()
				var lhs: Variant = stack.pop_back()
				if typeof(lhs) != TYPE_FLOAT or typeof(rhs) != TYPE_FLOAT:
					return _make_fault_result(current_tick, line, "TYPE_ERROR", "Arithmetic operator requires float operands.")
				var lf: float = lhs
				var rf: float = rhs
				var res: float = 0.0
				match op:
					Op.ADD:
						res = lf + rf
					Op.SUB:
						res = lf - rf
					Op.MUL:
						res = lf * rf
					Op.DIV:
						if rf == 0.0:
							return _make_fault_result(current_tick, line, "DIV_BY_ZERO", "Division by zero.")
						res = lf / rf
					Op.MOD:
						if rf == 0.0:
							return _make_fault_result(current_tick, line, "DIV_BY_ZERO", "Modulo by zero.")
						res = fmod(lf, rf)
				if is_nan(res) or is_inf(res):
					return _make_fault_result(current_tick, line, "NAN_INF", "Arithmetic operation produced NaN or Inf.")
				stack.append(res)

			Op.NEG:
				var val: Variant = stack.pop_back()
				if typeof(val) != TYPE_FLOAT:
					return _make_fault_result(current_tick, line, "TYPE_ERROR", "Unary '-' requires a float operand.")
				stack.append(-float(val))

			Op.NOT:
				var val: Variant = stack.pop_back()
				if typeof(val) != TYPE_BOOL:
					return _make_fault_result(current_tick, line, "TYPE_ERROR", "Unary 'not' requires a bool operand.")
				stack.append(not bool(val))

			Op.EQ, Op.NEQ:
				var rhs: Variant = stack.pop_back()
				var lhs: Variant = stack.pop_back()
				if typeof(lhs) != typeof(rhs):
					return _make_fault_result(current_tick, line, "TYPE_ERROR", "Equality comparison requires operands of matching type.")
				var is_equal: bool = (lhs == rhs)
				stack.append(is_equal if op == Op.EQ else (not is_equal))

			Op.LT, Op.LTE, Op.GT, Op.GTE:
				var rhs: Variant = stack.pop_back()
				var lhs: Variant = stack.pop_back()
				if typeof(lhs) != TYPE_FLOAT or typeof(rhs) != TYPE_FLOAT:
					return _make_fault_result(current_tick, line, "TYPE_ERROR", "Ordering comparison requires float operands.")
				var lf: float = lhs
				var rf: float = rhs
				match op:
					Op.LT:
						stack.append(lf < rf)
					Op.LTE:
						stack.append(lf <= rf)
					Op.GT:
						stack.append(lf > rf)
					Op.GTE:
						stack.append(lf >= rf)

			Op.JUMP:
				ip = a

			Op.JUMP_IF_FALSE:
				var cond: Variant = stack.pop_back()
				if typeof(cond) != TYPE_BOOL:
					return _make_fault_result(current_tick, line, "TYPE_ERROR", "Condition must evaluate to bool.")
				if not bool(cond):
					ip = a

			Op.JUMP_IF_FALSE_KEEP:
				var cond: Variant = stack[stack.size() - 1]
				if typeof(cond) != TYPE_BOOL:
					return _make_fault_result(current_tick, line, "TYPE_ERROR", "Logical 'and' requires bool operands.")
				if not bool(cond):
					ip = a
				else:
					stack.pop_back()

			Op.JUMP_IF_TRUE_KEEP:
				var cond: Variant = stack[stack.size() - 1]
				if typeof(cond) != TYPE_BOOL:
					return _make_fault_result(current_tick, line, "TYPE_ERROR", "Logical 'or' requires bool operands.")
				if bool(cond):
					ip = a
				else:
					stack.pop_back()

			Op.ASSERT_BOOL:
				var top: Variant = stack[stack.size() - 1]
				if typeof(top) != TYPE_BOOL:
					return _make_fault_result(current_tick, line, "TYPE_ERROR", "Logical operator requires bool operands.")

			Op.CALL:
				if frames.size() >= MAX_CALL_DEPTH:
					return _make_fault_result(
						current_tick,
						line,
						"STACK_OVERFLOW",
						"Call stack exceeded maximum depth of %d." % MAX_CALL_DEPTH
					)
				var fn_desc: Dictionary = functions[a]
				var local_count: int = int(fn_desc["local_count"])
				var new_locals: Array = []
				new_locals.resize(local_count)
				for idx in range(local_count):
					new_locals[idx] = 0.0
				for arg_idx in range(b - 1, -1, -1):
					new_locals[arg_idx] = stack.pop_back()
				frames.append({
					"return_ip": ip,
					"locals": new_locals,
				})
				ip = int(fn_desc["entry_ip"])

			Op.RETURN:
				var ret_val: Variant = stack.pop_back()
				var finished_frame: Dictionary = frames.pop_back()
				var return_ip: int = int(finished_frame["return_ip"])
				if return_ip < 0:
					return {"ok": true, "fault": null}
				if stack.size() >= MAX_VALUE_STACK:
					return _make_fault_result(current_tick, line, "STACK_OVERFLOW", "Operand stack overflow.")
				stack.append(ret_val)
				ip = return_ip

			Op.CALL_BUILTIN:
				var args: PackedFloat64Array = PackedFloat64Array()
				args.resize(b)
				for arg_idx in range(b - 1, -1, -1):
					var raw_arg: Variant = stack.pop_back()
					if typeof(raw_arg) != TYPE_FLOAT:
						return _make_fault_result(current_tick, line, "TYPE_ERROR", "Math function requires float arguments.")
					args[arg_idx] = float(raw_arg)

				var math_res: float = _eval_math_builtin(a, args)
				if is_nan(math_res) or is_inf(math_res):
					return _make_fault_result(current_tick, line, "NAN_INF", "Math function produced NaN or Inf.")
				stack.append(math_res)

			Op.SET_THRUST:
				var raw_ccw: Variant = stack.pop_back()
				var raw_cw: Variant = stack.pop_back()
				var raw_right: Variant = stack.pop_back()
				var raw_left: Variant = stack.pop_back()
				var raw_up: Variant = stack.pop_back()
				var vals: Array = [raw_up, raw_left, raw_right, raw_cw, raw_ccw]
				for idx in range(5):
					var v: Variant = vals[idx]
					if typeof(v) != TYPE_FLOAT:
						return _make_fault_result(current_tick, line, "TYPE_ERROR", "'set_thrust' requires 5 float arguments.")
					var fv: float = v
					if is_nan(fv) or is_inf(fv):
						return _make_fault_result(current_tick, line, "NAN_INF", "'set_thrust' received NaN or Inf.")
					staged_thrust[idx] = clampf(fv, 0.0, 1.0)
				stack.append(0.0)

			Op.DEBUG:
				var debug_val: Variant = stack.pop_back()
				if typeof(debug_val) != TYPE_FLOAT and typeof(debug_val) != TYPE_BOOL:
					return _make_fault_result(current_tick, line, "TYPE_ERROR", "'debug' requires a scalar float or bool value.")
				if typeof(debug_val) == TYPE_FLOAT and (is_nan(float(debug_val)) or is_inf(float(debug_val))):
					return _make_fault_result(current_tick, line, "NAN_INF", "'debug' received NaN or Inf.")
				var dbg_count: int = int(ops_state["debug_count"])
				if dbg_count < MAX_DEBUG_PER_TICK:
					ops_state["debug_count"] = dbg_count + 1
					_push_debug({
						"tick": current_tick,
						"line": line,
						"label": strings[a],
						"value": debug_val,
					})
				stack.append(0.0)

			Op.HALT:
				return {"ok": true, "fault": null}

			_:
				return _make_fault_result(current_tick, line, "INVALID_OPCODE", "Unknown bytecode opcode %d." % op)

	return {"ok": true, "fault": null}


func _eval_math_builtin(builtin_id: int, args: PackedFloat64Array) -> float:
	match builtin_id:
		Builtin.ABS:
			return absf(args[0])
		Builtin.MIN:
			return minf(args[0], args[1])
		Builtin.MAX:
			return maxf(args[0], args[1])
		Builtin.CLAMP:
			return clampf(args[0], args[1], args[2])
		Builtin.SQRT:
			return sqrt(args[0])
		Builtin.SIN:
			return sin(args[0])
		Builtin.COS:
			return cos(args[0])
		Builtin.ATAN2:
			return atan2(args[0], args[1])
		Builtin.SIGN:
			return signf(args[0])
		Builtin.DEG_TO_RAD:
			return deg_to_rad(args[0])
		Builtin.RAD_TO_DEG:
			return rad_to_deg(args[0])
		_:
			return NAN


func _push_debug(entry: Dictionary) -> void:
	_debug_seq += 1
	entry["seq"] = _debug_seq
	_debug_log.append(entry)
	while _debug_log.size() > DEBUG_RING_CAPACITY:
		_debug_log.pop_front()


func _record_fault(fault: Dictionary) -> void:
	_last_fault = fault.duplicate()
	_fault_log.append(fault.duplicate())
	while _fault_log.size() > FAULT_RING_CAPACITY:
		_fault_log.pop_front()


static func _make_fault_result(tick: int, line: int, code: String, message: String) -> Dictionary:
	return {
		"ok": false,
		"fault": {
			"tick": tick,
			"line": line,
			"code": code,
			"message": message,
		},
	}


static func _zero_thrust() -> Dictionary:
	return {"up": 0.0, "left": 0.0, "right": 0.0, "cw": 0.0, "ccw": 0.0}
