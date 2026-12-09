extends RefCounted

const Compiler = preload("res://core/vm/compiler.gd")
const CapabilityCatalog = preload("res://core/progression/capability_catalog.gd")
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

# Cached bytecode arrays for fast per-tick dispatch
var _ops: PackedInt32Array = PackedInt32Array()
var _arg_a: PackedInt32Array = PackedInt32Array()
var _arg_b: PackedInt32Array = PackedInt32Array()
var _lines: PackedInt32Array = PackedInt32Array()
var _consts: Array = []
var _strings: PackedStringArray = PackedStringArray()
var _functions: Array = []
var _telemetry_names: PackedStringArray = PackedStringArray()
var _telemetry_buf: PackedFloat64Array = PackedFloat64Array()
var _init_entry_ip: int = -1
var _on_tick_entry_ip: int = 0
var _on_tick_local_count: int = 0

var _globals: Array = []
var _last_thrust: Dictionary = _zero_thrust()
var _debug_log: Array[Dictionary] = []
var _debug_seq: int = 0
var _fault_log: Array[Dictionary] = []
var _fault_seq: int = 0
var _last_fault: Variant = null
var _capability_mask: int = CapabilityCatalog.ALL_MASK
var _vm_tier: int = 3
var _active_gas_limit: int = MAX_OPS_PER_TICK
var _allowed_telemetry_slot: PackedByteArray = PackedByteArray()
var _allowed_builtin_id: PackedByteArray = PackedByteArray()
var _total_ops_used: int = 0
var _ticks_executed: int = 0


func load_source(source: String, capability_mask: int = CapabilityCatalog.ALL_MASK) -> Dictionary:
	var compiled: Dictionary = Compiler.compile(source, capability_mask)
	if not compiled["ok"]:
		_loaded = false
		return compiled
	if not load_bytecode(compiled["bytecode"], capability_mask):
		return {
			"ok": false,
			"errors": [{"line": 1, "message": "Failed to load compiled bytecode for capability_mask %d." % capability_mask}],
			"bytecode": null,
		}
	return compiled


func load_bytecode(bytecode: Dictionary, expected_capability_mask: int = -1) -> bool:
	if not bytecode.has("ops") or not bytecode.has("functions") or not bytecode.has("on_tick_func_id"):
		_loaded = false
		return false
	var mask: int = int(bytecode.get("capability_mask", CapabilityCatalog.ALL_MASK))
	if not CapabilityCatalog.is_valid_mask(mask):
		_loaded = false
		return false
	if expected_capability_mask >= 0 and mask != expected_capability_mask:
		_loaded = false
		return false
	_bytecode = bytecode
	_ops = bytecode["ops"]
	_arg_a = bytecode["arg_a"]
	_arg_b = bytecode["arg_b"]
	_lines = bytecode["lines"]
	_consts = bytecode["consts"]
	_strings = bytecode["strings"]
	_functions = bytecode["functions"]
	_telemetry_names = bytecode["telemetry_names"]
	_telemetry_buf.resize(_telemetry_names.size())
	_init_entry_ip = int(bytecode["init_entry_ip"])
	var on_tick_desc: Dictionary = _functions[int(bytecode["on_tick_func_id"])]
	_on_tick_entry_ip = int(on_tick_desc["entry_ip"])
	_on_tick_local_count = int(on_tick_desc["local_count"])
	_capability_mask = mask
	var limits: Dictionary = CapabilityCatalog.get_vm_limits_for_mask(_capability_mask)
	_vm_tier = int(limits["vm_tier"])
	_active_gas_limit = mini(MAX_OPS_PER_TICK, int(limits["gas_limit"]))
	_rebuild_capability_tables()
	_loaded = true
	reset()
	return true


func _rebuild_capability_tables() -> void:
	var allowed_tel_set: Dictionary = {}
	for tname in CapabilityCatalog.get_allowed_telemetry_for_mask(_capability_mask):
		allowed_tel_set[tname] = true
	_allowed_telemetry_slot.resize(_telemetry_names.size())
	for i in range(_telemetry_names.size()):
		_allowed_telemetry_slot[i] = 1 if allowed_tel_set.has(_telemetry_names[i]) else 0

	var allowed_math_set: Dictionary = {}
	for mname in CapabilityCatalog.get_allowed_math_builtins_for_mask(_capability_mask):
		allowed_math_set[mname] = true
	_allowed_builtin_id.resize(Compiler.MATH_BUILTINS.size() + 2)
	for i in range(_allowed_builtin_id.size()):
		_allowed_builtin_id[i] = 0
	for mname in Compiler.MATH_BUILTINS.keys():
		var bid: int = int(Compiler.MATH_BUILTINS[mname]["id"])
		if bid >= 0 and bid < _allowed_builtin_id.size() and allowed_math_set.has(mname):
			_allowed_builtin_id[bid] = 1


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
	_fault_seq = 0
	_last_fault = null
	_total_ops_used = 0
	_ticks_executed = 0


func is_loaded() -> bool:
	return _loaded


func get_capability_mask() -> int:
	return _capability_mask


func get_gas_limit() -> int:
	return _active_gas_limit


func get_vm_tier() -> int:
	return _vm_tier


func get_instruction_count() -> int:
	return _ops.size()


func get_avg_gas_per_tick() -> float:
	if _ticks_executed <= 0:
		return 0.0
	return float(_total_ops_used) / float(_ticks_executed)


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


func get_total_fault_count() -> int:
	return _fault_seq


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
		if _init_entry_ip >= 0:
			var staged_init_globals: Array = _globals.duplicate()
			var dummy_thrust: PackedFloat64Array = PackedFloat64Array([0.0, 0.0, 0.0, 0.0, 0.0, 0.0])
			var init_res: Dictionary = _run_chunk(
				_init_entry_ip,
				[],
				staged_init_globals,
				dummy_thrust,
				telemetry_values,
				current_tick,
				ops_state
			)
			if not init_res["ok"]:
				_total_ops_used += int(ops_state["ops_used"])
				_ticks_executed += 1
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
	var staged_thrust: PackedFloat64Array = PackedFloat64Array([0.0, 0.0, 0.0, 0.0, 0.0, 0.0])

	var initial_locals: Array = []
	initial_locals.resize(_on_tick_local_count)
	for i in range(_on_tick_local_count):
		initial_locals[i] = 0.0

	var frames: Array[Dictionary] = [{
		"return_ip": -1,
		"locals": initial_locals,
	}]

	var tick_res: Dictionary = _run_chunk(
		_on_tick_entry_ip,
		frames,
		staged_globals,
		staged_thrust,
		telemetry_values,
		current_tick,
		ops_state
	)

	if not tick_res["ok"]:
		# Atomic rollback: discard staged_globals and zero all thrusters for this tick.
		_total_ops_used += int(ops_state["ops_used"])
		_ticks_executed += 1
		_record_fault(tick_res["fault"])
		_last_thrust = _zero_thrust()
		return {
			"ok": false,
			"thrust": _zero_thrust(),
			"ops_used": ops_state["ops_used"],
			"fault": tick_res["fault"],
		}

	# Commit staged persistent variables and clamped thruster commands.
	_total_ops_used += int(ops_state["ops_used"])
	_ticks_executed += 1
	_globals = staged_globals
	_last_thrust = {
		"up": staged_thrust[0],
		"down": staged_thrust[5],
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
	var n: int = _telemetry_names.size()
	for i in range(n):
		var key: String = _telemetry_names[i]
		if telemetry.has(key):
			var raw: Variant = telemetry[key]
			var v: float = float(raw) if (typeof(raw) == TYPE_FLOAT or typeof(raw) == TYPE_INT) else 0.0
			_telemetry_buf[i] = 0.0 if (is_nan(v) or is_inf(v)) else v
		elif key == "tick":
			_telemetry_buf[i] = float(current_tick)
		else:
			_telemetry_buf[i] = 0.0
	return _telemetry_buf


func _run_chunk(
	start_ip: int,
	frames: Array[Dictionary],
	staged_globals: Array,
	staged_thrust: PackedFloat64Array,
	telemetry_values: PackedFloat64Array,
	current_tick: int,
	ops_state: Dictionary
) -> Dictionary:
	var ops: PackedInt32Array = _ops
	var arg_a: PackedInt32Array = _arg_a
	var arg_b: PackedInt32Array = _arg_b
	var lines: PackedInt32Array = _lines
	var consts: Array = _consts
	var strings: PackedStringArray = _strings
	var functions: Array = _functions

	var stack: Array = []
	var ip: int = start_ip
	var ops_len: int = ops.size()
	var ops_used: int = int(ops_state["ops_used"])
	var cur_locals: Array = frames[frames.size() - 1]["locals"] if not frames.is_empty() else []

	while ip >= 0 and ip < ops_len:
		ops_used += 1
		if ops_used > _active_gas_limit:
			ops_state["ops_used"] = ops_used
			return _make_fault_result(
				current_tick,
				lines[ip],
				"GAS_LIMIT",
				"Execution exceeded per-tick gas limit of %d ops (VM Tier %d)." % [_active_gas_limit, _vm_tier]
			)

		var op: int = ops[ip]
		var a: int = arg_a[ip]
		var cur_ip: int = ip
		ip += 1

		match op:
			Op.CONST:
				if stack.size() >= MAX_VALUE_STACK:
					ops_state["ops_used"] = ops_used
					return _make_fault_result(current_tick, lines[cur_ip], "STACK_OVERFLOW", "Operand stack overflow.")
				stack.append(consts[a])

			Op.LOAD_GLOBAL:
				if stack.size() >= MAX_VALUE_STACK:
					ops_state["ops_used"] = ops_used
					return _make_fault_result(current_tick, lines[cur_ip], "STACK_OVERFLOW", "Operand stack overflow.")
				stack.append(staged_globals[a])

			Op.STORE_GLOBAL:
				staged_globals[a] = stack.pop_back()

			Op.LOAD_LOCAL:
				if stack.size() >= MAX_VALUE_STACK:
					ops_state["ops_used"] = ops_used
					return _make_fault_result(current_tick, lines[cur_ip], "STACK_OVERFLOW", "Operand stack overflow.")
				stack.append(cur_locals[a])

			Op.STORE_LOCAL:
				cur_locals[a] = stack.pop_back()

			Op.LOAD_TELEMETRY:
				if a < 0 or a >= _allowed_telemetry_slot.size() or _allowed_telemetry_slot[a] == 0:
					ops_state["ops_used"] = ops_used
					var locked_name: String = _telemetry_names[a] if (a >= 0 and a < _telemetry_names.size()) else str(a)
					var req_cap: String = CapabilityCatalog.get_required_capability_for_telemetry(locked_name)
					return _make_fault_result(
						current_tick,
						lines[cur_ip],
						"CAPABILITY_LOCKED",
						"Locked sensor '%s': requires capability '%s'." % [locked_name, req_cap]
					)
				if stack.size() >= MAX_VALUE_STACK:
					ops_state["ops_used"] = ops_used
					return _make_fault_result(current_tick, lines[cur_ip], "STACK_OVERFLOW", "Operand stack overflow.")
				stack.append(telemetry_values[a])

			Op.POP:
				stack.pop_back()

			Op.ADD, Op.SUB, Op.MUL, Op.DIV, Op.MOD:
				var rhs: Variant = stack.pop_back()
				var lhs: Variant = stack.pop_back()
				if typeof(lhs) != TYPE_FLOAT or typeof(rhs) != TYPE_FLOAT:
					ops_state["ops_used"] = ops_used
					return _make_fault_result(current_tick, lines[cur_ip], "TYPE_ERROR", "Arithmetic operator requires float operands.")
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
							ops_state["ops_used"] = ops_used
							return _make_fault_result(current_tick, lines[cur_ip], "DIV_BY_ZERO", "Division by zero.")
						res = lf / rf
					Op.MOD:
						if rf == 0.0:
							ops_state["ops_used"] = ops_used
							return _make_fault_result(current_tick, lines[cur_ip], "DIV_BY_ZERO", "Modulo by zero.")
						res = fmod(lf, rf)
				if is_nan(res) or is_inf(res):
					ops_state["ops_used"] = ops_used
					return _make_fault_result(current_tick, lines[cur_ip], "NAN_INF", "Arithmetic operation produced NaN or Inf.")
				stack.append(res)

			Op.NEG:
				var val: Variant = stack.pop_back()
				if typeof(val) != TYPE_FLOAT:
					ops_state["ops_used"] = ops_used
					return _make_fault_result(current_tick, lines[cur_ip], "TYPE_ERROR", "Unary '-' requires a float operand.")
				stack.append(-float(val))

			Op.NOT:
				var val: Variant = stack.pop_back()
				if typeof(val) != TYPE_BOOL:
					ops_state["ops_used"] = ops_used
					return _make_fault_result(current_tick, lines[cur_ip], "TYPE_ERROR", "Unary 'not' requires a bool operand.")
				stack.append(not bool(val))

			Op.EQ, Op.NEQ:
				var rhs: Variant = stack.pop_back()
				var lhs: Variant = stack.pop_back()
				if typeof(lhs) != typeof(rhs):
					ops_state["ops_used"] = ops_used
					return _make_fault_result(current_tick, lines[cur_ip], "TYPE_ERROR", "Equality comparison requires operands of matching type.")
				var is_equal: bool = (lhs == rhs)
				stack.append(is_equal if op == Op.EQ else (not is_equal))

			Op.LT, Op.LTE, Op.GT, Op.GTE:
				var rhs: Variant = stack.pop_back()
				var lhs: Variant = stack.pop_back()
				if typeof(lhs) != TYPE_FLOAT or typeof(rhs) != TYPE_FLOAT:
					ops_state["ops_used"] = ops_used
					return _make_fault_result(current_tick, lines[cur_ip], "TYPE_ERROR", "Ordering comparison requires float operands.")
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
					ops_state["ops_used"] = ops_used
					return _make_fault_result(current_tick, lines[cur_ip], "TYPE_ERROR", "Condition must evaluate to bool.")
				if not bool(cond):
					ip = a

			Op.JUMP_IF_FALSE_KEEP:
				var cond: Variant = stack[stack.size() - 1]
				if typeof(cond) != TYPE_BOOL:
					ops_state["ops_used"] = ops_used
					return _make_fault_result(current_tick, lines[cur_ip], "TYPE_ERROR", "Logical 'and' requires bool operands.")
				if not bool(cond):
					ip = a
				else:
					stack.pop_back()

			Op.JUMP_IF_TRUE_KEEP:
				var cond: Variant = stack[stack.size() - 1]
				if typeof(cond) != TYPE_BOOL:
					ops_state["ops_used"] = ops_used
					return _make_fault_result(current_tick, lines[cur_ip], "TYPE_ERROR", "Logical 'or' requires bool operands.")
				if bool(cond):
					ip = a
				else:
					stack.pop_back()

			Op.ASSERT_BOOL:
				var top: Variant = stack[stack.size() - 1]
				if typeof(top) != TYPE_BOOL:
					ops_state["ops_used"] = ops_used
					return _make_fault_result(current_tick, lines[cur_ip], "TYPE_ERROR", "Logical operator requires bool operands.")

			Op.CALL:
				if frames.size() >= MAX_CALL_DEPTH:
					ops_state["ops_used"] = ops_used
					return _make_fault_result(
						current_tick,
						lines[cur_ip],
						"STACK_OVERFLOW",
						"Call stack exceeded maximum depth of %d." % MAX_CALL_DEPTH
					)
				var b: int = arg_b[cur_ip]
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
				cur_locals = new_locals
				ip = int(fn_desc["entry_ip"])

			Op.RETURN:
				var ret_val: Variant = stack.pop_back()
				var finished_frame: Dictionary = frames.pop_back()
				var return_ip: int = int(finished_frame["return_ip"])
				if return_ip < 0:
					ops_state["ops_used"] = ops_used
					return {"ok": true, "fault": null}
				if stack.size() >= MAX_VALUE_STACK:
					ops_state["ops_used"] = ops_used
					return _make_fault_result(current_tick, lines[cur_ip], "STACK_OVERFLOW", "Operand stack overflow.")
				cur_locals = frames[frames.size() - 1]["locals"] if not frames.is_empty() else []
				stack.append(ret_val)
				ip = return_ip

			Op.CALL_BUILTIN:
				if a < 0 or a >= _allowed_builtin_id.size() or _allowed_builtin_id[a] == 0:
					ops_state["ops_used"] = ops_used
					return _make_fault_result(
						current_tick,
						lines[cur_ip],
						"CAPABILITY_LOCKED",
						"Locked math builtin (id=%d): requires capability '%s'." % [a, CapabilityCatalog.CAP_VM_TIER_3_MATH]
					)
				var b: int = arg_b[cur_ip]
				var args: PackedFloat64Array = PackedFloat64Array()
				args.resize(b)
				for arg_idx in range(b - 1, -1, -1):
					var raw_arg: Variant = stack.pop_back()
					if typeof(raw_arg) != TYPE_FLOAT:
						ops_state["ops_used"] = ops_used
						return _make_fault_result(current_tick, lines[cur_ip], "TYPE_ERROR", "Math function requires float arguments.")
					args[arg_idx] = float(raw_arg)

				var math_res: float = _eval_math_builtin(a, args)
				if is_nan(math_res) or is_inf(math_res):
					ops_state["ops_used"] = ops_used
					return _make_fault_result(current_tick, lines[cur_ip], "NAN_INF", "Math function produced NaN or Inf.")
				stack.append(math_res)

			Op.SET_THRUST:
				var arg_count: int = arg_b[cur_ip]
				var raw_down: Variant = 0.0
				if arg_count == 6:
					raw_down = stack.pop_back()
				var raw_ccw: Variant = stack.pop_back()
				var raw_cw: Variant = stack.pop_back()
				var raw_right: Variant = stack.pop_back()
				var raw_left: Variant = stack.pop_back()
				var raw_up: Variant = stack.pop_back()
				var vals: Array = [raw_up, raw_left, raw_right, raw_cw, raw_ccw, raw_down]
				var check_count: int = 6 if arg_count == 6 else 5
				for idx in range(check_count):
					var v: Variant = vals[idx]
					if typeof(v) != TYPE_FLOAT:
						ops_state["ops_used"] = ops_used
						return _make_fault_result(current_tick, lines[cur_ip], "TYPE_ERROR", "'set_thrust' requires float arguments.")
					var fv: float = v
					if is_nan(fv) or is_inf(fv):
						ops_state["ops_used"] = ops_used
						return _make_fault_result(current_tick, lines[cur_ip], "NAN_INF", "'set_thrust' received NaN or Inf.")
					staged_thrust[idx] = clampf(fv, 0.0, 1.0)
				if arg_count != 6:
					staged_thrust[5] = 0.0
				stack.append(0.0)

			Op.DEBUG:
				var debug_val: Variant = stack.pop_back()
				if typeof(debug_val) != TYPE_FLOAT and typeof(debug_val) != TYPE_BOOL:
					ops_state["ops_used"] = ops_used
					return _make_fault_result(current_tick, lines[cur_ip], "TYPE_ERROR", "'debug' requires a scalar float or bool value.")
				if typeof(debug_val) == TYPE_FLOAT and (is_nan(float(debug_val)) or is_inf(float(debug_val))):
					ops_state["ops_used"] = ops_used
					return _make_fault_result(current_tick, lines[cur_ip], "NAN_INF", "'debug' received NaN or Inf.")
				var dbg_count: int = int(ops_state["debug_count"])
				if dbg_count < MAX_DEBUG_PER_TICK:
					ops_state["debug_count"] = dbg_count + 1
					_push_debug({
						"tick": current_tick,
						"line": lines[cur_ip],
						"label": strings[a],
						"value": debug_val,
					})
				stack.append(0.0)

			Op.HALT:
				ops_state["ops_used"] = ops_used
				return {"ok": true, "fault": null}

			_:
				ops_state["ops_used"] = ops_used
				return _make_fault_result(current_tick, lines[cur_ip], "INVALID_OPCODE", "Unknown bytecode opcode %d." % op)

	ops_state["ops_used"] = ops_used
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
	_fault_seq += 1
	var stamped: Dictionary = fault.duplicate()
	stamped["seq"] = _fault_seq
	_last_fault = stamped.duplicate()
	_fault_log.append(stamped)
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
	return {"up": 0.0, "down": 0.0, "left": 0.0, "right": 0.0, "cw": 0.0, "ccw": 0.0}
