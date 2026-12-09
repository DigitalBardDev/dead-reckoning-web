extends RefCounted

const Lexer = preload("res://core/vm/lexer.gd")
const Parser = preload("res://core/vm/parser.gd")
const CapabilityCatalog = preload("res://core/progression/capability_catalog.gd")

const MAX_SOURCE_BYTES: int = 16384
const MAX_PERSISTENT_VARS: int = 64
const MAX_AST_DEPTH: int = 32
const MAX_INSTRUCTIONS: int = 2048
const MAX_LOCALS_PER_FN: int = 64
const MAX_ERRORS: int = 32

const TELEMETRY_NAMES: PackedStringArray = [
	"pos_x",
	"pos_y",
	"vx",
	"vy",
	"angle",
	"angular_vel",
	"fuel",
	"hull_damage",
	"pad_x",
	"pad_y",
	"pad_width",
	"dx_to_pad",
	"dy_to_pad",
	"gravity",
	"wind_x",
	"wind_y",
	"altitude",
	"clearance_left",
	"clearance_right",
	"lidar_x",
	"lidar_y",
	"lidar_down",
	"lidar_left",
	"lidar_right",
	"lidar_up",
	"obstacle_dist",
	"obstacle_gap_dy",
	"obstacle_gap_height",
	"obstacle_gap_y",
	"vgate_dist",
	"vgate_dx",
	"vgate_width",
	"mass",
	"max_thrust_up",
	"max_thrust_down",
	"max_thrust_lat",
	"max_ang_accel",
	"safe_vx",
	"safe_vy",
	"safe_angle",
	"dt",
	"tick",
	"grav_x",
	"grav_y",
	"door_open",
	"door_ticks_to_toggle",
	"door_dist",
	"door_phase",
	"door_period",
	"door_switch_dx",
	"door_switch_dy",
	"pad_nx",
	"pad_ny",
	"pad_angle",
	"threat_dist",
	"threat_dx",
	"threat_dy",
	"threat_vx",
	"threat_vy",
	"threat_tti",
]

enum BuiltinId {
	ABS,
	MIN,
	MAX,
	CLAMP,
	SQRT,
	SIN,
	COS,
	ATAN2,
	SIGN,
	DEG_TO_RAD,
	RAD_TO_DEG,
}

const MATH_BUILTINS: Dictionary = {
	"abs": {"id": BuiltinId.ABS, "arity": 1},
	"min": {"id": BuiltinId.MIN, "arity": 2},
	"max": {"id": BuiltinId.MAX, "arity": 2},
	"clamp": {"id": BuiltinId.CLAMP, "arity": 3},
	"sqrt": {"id": BuiltinId.SQRT, "arity": 1},
	"sin": {"id": BuiltinId.SIN, "arity": 1},
	"cos": {"id": BuiltinId.COS, "arity": 1},
	"atan2": {"id": BuiltinId.ATAN2, "arity": 2},
	"sign": {"id": BuiltinId.SIGN, "arity": 1},
	"deg_to_rad": {"id": BuiltinId.DEG_TO_RAD, "arity": 1},
	"rad_to_deg": {"id": BuiltinId.RAD_TO_DEG, "arity": 1},
}

const SPECIAL_BUILTINS: PackedStringArray = [
	"set_thrust",
	"debug",
]

enum OpCode {
	CONST,
	LOAD_GLOBAL,
	STORE_GLOBAL,
	LOAD_LOCAL,
	STORE_LOCAL,
	LOAD_TELEMETRY,
	POP,
	ADD,
	SUB,
	MUL,
	DIV,
	MOD,
	NEG,
	NOT,
	EQ,
	NEQ,
	LT,
	LTE,
	GT,
	GTE,
	JUMP,
	JUMP_IF_FALSE,
	JUMP_IF_FALSE_KEEP,
	JUMP_IF_TRUE_KEEP,
	ASSERT_BOOL,
	CALL,
	RETURN,
	CALL_BUILTIN,
	SET_THRUST,
	DEBUG,
	HALT,
}

var _errors: Array[Dictionary] = []
var _ops: PackedInt32Array = PackedInt32Array()
var _arg_a: PackedInt32Array = PackedInt32Array()
var _arg_b: PackedInt32Array = PackedInt32Array()
var _lines: PackedInt32Array = PackedInt32Array()
var _consts: Array = []
var _const_index: Dictionary = {}
var _strings: PackedStringArray = PackedStringArray()
var _string_index: Dictionary = {}

var _telemetry_slots: Dictionary = {}
var _global_slots: Dictionary = {}
var _global_names: PackedStringArray = PackedStringArray()
var _initialized_globals: Dictionary = {}
var _in_init_phase: bool = false

var _func_table: Dictionary = {}
var _functions: Array[Dictionary] = []

var _scopes: Array[Dictionary] = []
var _next_local_slot: int = 0
var _max_local_slot: int = 0
var _instruction_limit_hit: bool = false
var _capability_mask: int = CapabilityCatalog.ALL_MASK
var _vm_tier: int = 3
var _gas_limit: int = CapabilityCatalog.VM_TIER_3_GAS
var _max_instructions: int = MAX_INSTRUCTIONS
var _allowed_telemetry: Dictionary = {}
var _allowed_math: Dictionary = {}


static func compile(source: String, capability_mask: int = CapabilityCatalog.ALL_MASK) -> Dictionary:
	if not CapabilityCatalog.is_valid_mask(capability_mask):
		return {
			"ok": false,
			"errors": [{
				"line": 1,
				"message": "Invalid capability_mask %d." % capability_mask,
			}],
			"bytecode": null,
		}

	var byte_size: int = source.to_utf8_buffer().size()
	if byte_size > MAX_SOURCE_BYTES:
		return {
			"ok": false,
			"errors": [{
				"line": 1,
				"message": "Source exceeds maximum size of %d bytes (got %d bytes)." % [MAX_SOURCE_BYTES, byte_size],
			}],
			"bytecode": null,
		}

	var lex_res: Dictionary = Lexer.tokenize(source)
	if not lex_res["ok"]:
		return {
			"ok": false,
			"errors": lex_res["errors"],
			"bytecode": null,
		}

	var parse_res: Dictionary = Parser.parse(lex_res["tokens"])
	if not parse_res["ok"]:
		return {
			"ok": false,
			"errors": parse_res["errors"],
			"bytecode": null,
		}

	var compiler := new()
	return compiler._compile_program(parse_res["ast"], capability_mask)


func _compile_program(ast: Dictionary, capability_mask: int = CapabilityCatalog.ALL_MASK) -> Dictionary:
	_reset_state(capability_mask)

	var global_decls: Array = ast["globals"]
	var fn_decls: Array = ast["functions"]

	# Pass 1a: Register persistent global variables.
	for decl in global_decls:
		var name: String = decl["name"]
		var line: int = decl["line"]
		if _is_reserved_identifier(name):
			_add_error(line, "Persistent variable '%s' conflicts with a built-in or telemetry identifier." % name)
			continue
		if _global_slots.has(name):
			_add_error(line, "Duplicate persistent variable declaration '%s'." % name)
			continue
		if _global_names.size() >= MAX_PERSISTENT_VARS:
			_add_error(line, "Persistent variable count exceeds maximum limit of %d." % MAX_PERSISTENT_VARS)
			continue
		var slot: int = _global_names.size()
		_global_slots[name] = slot
		_global_names.append(name)

	# Pass 1b: Register function signatures.
	var on_tick_func_id: int = -1
	for fn_decl in fn_decls:
		var fn_name: String = fn_decl["name"]
		var line: int = fn_decl["line"]
		var params: Array = fn_decl["params"]

		if _is_reserved_identifier(fn_name):
			_add_error(line, "Function '%s' conflicts with a built-in or telemetry identifier." % fn_name)
			continue
		if _global_slots.has(fn_name):
			_add_error(line, "Function '%s' conflicts with persistent variable '%s'." % [fn_name, fn_name])
			continue
		if _func_table.has(fn_name):
			_add_error(line, "Duplicate function declaration '%s'." % fn_name)
			continue

		var seen_params: Dictionary = {}
		for param_name in params:
			if _is_reserved_identifier(param_name):
				_add_error(line, "Parameter '%s' in '%s' conflicts with a built-in or telemetry identifier." % [param_name, fn_name])
			elif seen_params.has(param_name):
				_add_error(line, "Duplicate parameter '%s' in function '%s'." % [param_name, fn_name])
			else:
				seen_params[param_name] = true

		var fn_id: int = _functions.size()
		var desc: Dictionary = {
			"id": fn_id,
			"name": fn_name,
			"entry_ip": -1,
			"param_count": params.size(),
			"local_count": params.size(),
			"line": line,
		}
		_func_table[fn_name] = desc
		_functions.append(desc)

		if fn_name == "on_tick":
			if params.size() != 0:
				_add_error(line, "Entry point 'on_tick' must take 0 parameters (got %d)." % params.size())
			on_tick_func_id = fn_id

	if on_tick_func_id == -1:
		_add_error(1, "Missing required entry point 'fn on_tick()'.")

	if not _errors.is_empty():
		return {"ok": false, "errors": _errors, "bytecode": null}

	# Pass 2a: Compile top-level persistent variable initializer chunk (__init__).
	var init_entry_ip: int = -1
	if not global_decls.is_empty():
		init_entry_ip = _ops.size()
		_in_init_phase = true
		_initialized_globals.clear()
		var last_line: int = 1
		for decl in global_decls:
			var name: String = decl["name"]
			var line: int = decl["line"]
			last_line = line
			_compile_expr(decl["value"])
			_emit(OpCode.STORE_GLOBAL, _global_slots[name], 0, line)
			_initialized_globals[name] = true
		_emit(OpCode.HALT, 0, 0, last_line)
		_in_init_phase = false

	# Pass 2b: Compile each function body.
	for fn_decl in fn_decls:
		var fn_name: String = fn_decl["name"]
		var desc: Dictionary = _func_table[fn_name]
		desc["entry_ip"] = _ops.size()

		_scopes = [{}]
		_next_local_slot = 0
		_max_local_slot = 0
		for param_name in fn_decl["params"]:
			_declare_local(param_name, fn_decl["line"])

		_compile_block_contents(fn_decl["body"])

		# Implicit return 0.0 at end of function.
		var zero_idx: int = _add_const(0.0)
		_emit(OpCode.CONST, zero_idx, 0, fn_decl["line"])
		_emit(OpCode.RETURN, 0, 0, fn_decl["line"])

		desc["local_count"] = _max_local_slot
		_scopes.clear()

	if not _errors.is_empty():
		return {"ok": false, "errors": _errors, "bytecode": null}

	var bytecode: Dictionary = {
		"ops": _ops,
		"arg_a": _arg_a,
		"arg_b": _arg_b,
		"lines": _lines,
		"consts": _consts,
		"strings": _strings,
		"global_names": _global_names,
		"telemetry_names": TELEMETRY_NAMES,
		"functions": _functions,
		"init_entry_ip": init_entry_ip,
		"on_tick_func_id": on_tick_func_id,
		"capability_mask": _capability_mask,
		"vm_tier": _vm_tier,
		"gas_limit": _gas_limit,
		"max_instructions": _max_instructions,
	}
	return {
		"ok": true,
		"errors": [],
		"bytecode": bytecode,
	}


func _reset_state(capability_mask: int = CapabilityCatalog.ALL_MASK) -> void:
	_errors = []
	_ops = PackedInt32Array()
	_arg_a = PackedInt32Array()
	_arg_b = PackedInt32Array()
	_lines = PackedInt32Array()
	_consts = []
	_const_index = {}
	_strings = PackedStringArray()
	_string_index = {}
	_telemetry_slots = {}
	for i in range(TELEMETRY_NAMES.size()):
		_telemetry_slots[TELEMETRY_NAMES[i]] = i
	_global_slots = {}
	_global_names = PackedStringArray()
	_initialized_globals = {}
	_in_init_phase = false
	_func_table = {}
	_functions = []
	_scopes = []
	_next_local_slot = 0
	_max_local_slot = 0
	_instruction_limit_hit = false
	_capability_mask = capability_mask
	var limits: Dictionary = CapabilityCatalog.get_vm_limits_for_mask(_capability_mask)
	_vm_tier = int(limits["vm_tier"])
	_gas_limit = int(limits["gas_limit"])
	_max_instructions = mini(MAX_INSTRUCTIONS, int(limits["max_instructions"]))
	_allowed_telemetry = {}
	for tel_name in CapabilityCatalog.get_allowed_telemetry_for_mask(_capability_mask):
		_allowed_telemetry[tel_name] = true
	_allowed_math = {}
	for fn_name in CapabilityCatalog.get_allowed_math_builtins_for_mask(_capability_mask):
		_allowed_math[fn_name] = true


func _is_reserved_identifier(name: String) -> bool:
	return _telemetry_slots.has(name) or MATH_BUILTINS.has(name) or SPECIAL_BUILTINS.has(name)


func _compile_block(block_node: Dictionary) -> void:
	_scopes.append({})
	var saved_slot: int = _next_local_slot
	_compile_block_contents(block_node)
	_next_local_slot = saved_slot
	_scopes.pop_back()


func _compile_block_contents(block_node: Dictionary) -> void:
	for stmt in block_node["stmts"]:
		if _instruction_limit_hit or _errors.size() >= MAX_ERRORS:
			return
		_compile_stmt(stmt)


func _compile_stmt(stmt: Dictionary) -> void:
	var kind: String = stmt["kind"]
	var line: int = stmt["line"]
	match kind:
		"let_stmt":
			var name: String = stmt["name"]
			if _is_reserved_identifier(name):
				_add_error(line, "Local variable '%s' conflicts with a built-in or telemetry identifier." % name)
				return
			if _func_table.has(name):
				_add_error(line, "Local variable '%s' conflicts with function '%s'." % [name, name])
				return
			if _scopes[_scopes.size() - 1].has(name):
				_add_error(line, "Variable '%s' is already declared in this scope." % name)
				return
			_compile_expr(stmt["value"])
			var slot: int = _declare_local(name, line)
			if slot >= 0:
				_emit(OpCode.STORE_LOCAL, slot, 0, line)

		"assign_stmt":
			var target: String = stmt["name"]
			if _telemetry_slots.has(target):
				_add_error(line, "Cannot assign to read-only telemetry variable '%s'." % target)
				return
			if MATH_BUILTINS.has(target) or SPECIAL_BUILTINS.has(target) or _func_table.has(target):
				_add_error(line, "Cannot assign to function '%s'." % target)
				return
			var local_slot: int = _resolve_local(target)
			if local_slot >= 0:
				_compile_expr(stmt["value"])
				_emit(OpCode.STORE_LOCAL, local_slot, 0, line)
			elif _global_slots.has(target):
				_compile_expr(stmt["value"])
				_emit(OpCode.STORE_GLOBAL, _global_slots[target], 0, line)
			else:
				_add_error(line, "Undefined variable '%s'." % target)

		"if_stmt":
			var end_jumps: Array[int] = []
			for branch in stmt["branches"]:
				_compile_expr(branch["cond"])
				var jump_false_idx: int = _emit(OpCode.JUMP_IF_FALSE, -1, 0, branch["line"])
				_compile_block(branch["body"])
				var jump_end_idx: int = _emit(OpCode.JUMP, -1, 0, branch["line"])
				end_jumps.append(jump_end_idx)
				_patch_jump(jump_false_idx, _ops.size())

			var else_body: Dictionary = stmt["else_body"]
			if not else_body.is_empty():
				_compile_block(else_body)

			var after_if_ip: int = _ops.size()
			for j in end_jumps:
				_patch_jump(j, after_if_ip)

		"while_stmt":
			var loop_start_ip: int = _ops.size()
			_compile_expr(stmt["cond"])
			var exit_jump_idx: int = _emit(OpCode.JUMP_IF_FALSE, -1, 0, line)
			_compile_block(stmt["body"])
			_emit(OpCode.JUMP, loop_start_ip, 0, line)
			_patch_jump(exit_jump_idx, _ops.size())

		"return_stmt":
			var val_expr: Dictionary = stmt["value"]
			if val_expr.is_empty():
				var zero_idx: int = _add_const(0.0)
				_emit(OpCode.CONST, zero_idx, 0, line)
			else:
				_compile_expr(val_expr)
			_emit(OpCode.RETURN, 0, 0, line)

		"expr_stmt":
			_compile_expr(stmt["expr"])
			_emit(OpCode.POP, 0, 0, line)

		_:
			_add_error(line, "Unsupported statement kind '%s'." % kind)


func _compile_expr(expr: Dictionary) -> void:
	if _instruction_limit_hit or _errors.size() >= MAX_ERRORS:
		return

	var kind: String = expr["kind"]
	var line: int = expr["line"]

	match kind:
		"literal_float":
			var idx: int = _add_const(float(expr["value"]))
			_emit(OpCode.CONST, idx, 0, line)

		"literal_bool":
			var idx: int = _add_const(bool(expr["value"]))
			_emit(OpCode.CONST, idx, 0, line)

		"literal_string":
			_add_error(line, "String literals are only allowed as the first argument to debug(label, value).")

		"ident":
			var name: String = expr["name"]
			var local_slot: int = _resolve_local(name)
			if local_slot >= 0:
				_emit(OpCode.LOAD_LOCAL, local_slot, 0, line)
			elif _global_slots.has(name):
				if _in_init_phase and not _initialized_globals.has(name):
					_add_error(line, "Persistent variable '%s' referenced before its initialization." % name)
					return
				_emit(OpCode.LOAD_GLOBAL, _global_slots[name], 0, line)
			elif _telemetry_slots.has(name):
				if not _allowed_telemetry.has(name):
					var req_cap: String = CapabilityCatalog.get_required_capability_for_telemetry(name)
					_add_error(line, "Locked sensor '%s': requires capability '%s'." % [name, req_cap])
					return
				_emit(OpCode.LOAD_TELEMETRY, _telemetry_slots[name], 0, line)
			else:
				_add_error(line, "Undefined identifier '%s'." % name)

		"unary":
			_compile_expr(expr["operand"])
			if expr["op"] == "-":
				_emit(OpCode.NEG, 0, 0, line)
			elif expr["op"] == "not":
				_emit(OpCode.NOT, 0, 0, line)
			else:
				_add_error(line, "Unknown unary operator '%s'." % str(expr["op"]))

		"binary":
			var op: String = expr["op"]
			if op == "and":
				_compile_expr(expr["left"])
				var short_idx: int = _emit(OpCode.JUMP_IF_FALSE_KEEP, -1, 0, line)
				_compile_expr(expr["right"])
				_emit(OpCode.ASSERT_BOOL, 0, 0, line)
				_patch_jump(short_idx, _ops.size())
				return
			if op == "or":
				_compile_expr(expr["left"])
				var short_idx: int = _emit(OpCode.JUMP_IF_TRUE_KEEP, -1, 0, line)
				_compile_expr(expr["right"])
				_emit(OpCode.ASSERT_BOOL, 0, 0, line)
				_patch_jump(short_idx, _ops.size())
				return

			_compile_expr(expr["left"])
			_compile_expr(expr["right"])
			match op:
				"+":
					_emit(OpCode.ADD, 0, 0, line)
				"-":
					_emit(OpCode.SUB, 0, 0, line)
				"*":
					_emit(OpCode.MUL, 0, 0, line)
				"/":
					_emit(OpCode.DIV, 0, 0, line)
				"%":
					_emit(OpCode.MOD, 0, 0, line)
				"==":
					_emit(OpCode.EQ, 0, 0, line)
				"!=":
					_emit(OpCode.NEQ, 0, 0, line)
				"<":
					_emit(OpCode.LT, 0, 0, line)
				"<=":
					_emit(OpCode.LTE, 0, 0, line)
				">":
					_emit(OpCode.GT, 0, 0, line)
				">=":
					_emit(OpCode.GTE, 0, 0, line)
				_:
					_add_error(line, "Unknown binary operator '%s'." % op)

		"call":
			_compile_call(expr)

		_:
			_add_error(line, "Unsupported expression kind '%s'." % kind)


func _compile_call(expr: Dictionary) -> void:
	var callee: String = expr["callee"]
	var args: Array = expr["args"]
	var line: int = expr["line"]

	if callee == "set_thrust":
		if _in_init_phase:
			_add_error(line, "'set_thrust' cannot be called in a top-level variable initializer.")
			return
		if args.size() != 5 and args.size() != 6:
			_add_error(line, "'set_thrust' expects 5 or 6 arguments (got %d)." % args.size())
			return
		for arg in args:
			_compile_expr(arg)
		_emit(OpCode.SET_THRUST, 0, args.size(), line)
		return

	if callee == "debug":
		if args.size() != 2:
			_add_error(line, "'debug' expects exactly 2 arguments (got %d)." % args.size())
			return
		var label_arg: Dictionary = args[0]
		if label_arg["kind"] != "literal_string":
			_add_error(line, "First argument to 'debug' must be a string literal.")
			return
		var str_idx: int = _add_string(str(label_arg["value"]))
		_compile_expr(args[1])
		_emit(OpCode.DEBUG, str_idx, 0, line)
		return

	if MATH_BUILTINS.has(callee):
		if not _allowed_math.has(callee):
			var req_cap: String = CapabilityCatalog.get_required_capability_for_builtin(callee)
			_add_error(line, "Locked math function '%s': requires capability '%s'." % [callee, req_cap])
			return
		var info: Dictionary = MATH_BUILTINS[callee]
		var expected_arity: int = info["arity"]
		if args.size() != expected_arity:
			_add_error(line, "Math function '%s' expects %d argument(s) (got %d)." % [callee, expected_arity, args.size()])
			return
		for arg in args:
			_compile_expr(arg)
		_emit(OpCode.CALL_BUILTIN, info["id"], expected_arity, line)
		return

	if _func_table.has(callee):
		var desc: Dictionary = _func_table[callee]
		var expected_params: int = desc["param_count"]
		if args.size() != expected_params:
			_add_error(line, "Function '%s' expects %d argument(s) (got %d)." % [callee, expected_params, args.size()])
			return
		for arg in args:
			_compile_expr(arg)
		_emit(OpCode.CALL, desc["id"], expected_params, line)
		return

	_add_error(line, "Call to undefined or unauthorized function '%s'." % callee)


func _declare_local(name: String, line: int) -> int:
	if _next_local_slot >= MAX_LOCALS_PER_FN:
		_add_error(line, "Local variable count exceeds maximum limit of %d per function." % MAX_LOCALS_PER_FN)
		return -1
	var slot: int = _next_local_slot
	_next_local_slot += 1
	if _next_local_slot > _max_local_slot:
		_max_local_slot = _next_local_slot
	_scopes[_scopes.size() - 1][name] = slot
	return slot


func _resolve_local(name: String) -> int:
	for i in range(_scopes.size() - 1, -1, -1):
		if _scopes[i].has(name):
			return int(_scopes[i][name])
	return -1


func _add_const(value: Variant) -> int:
	var key: String = ("b:" + str(value)) if typeof(value) == TYPE_BOOL else ("f:" + var_to_str(value))
	if _const_index.has(key):
		return int(_const_index[key])
	var idx: int = _consts.size()
	_consts.append(value)
	_const_index[key] = idx
	return idx


func _add_string(value: String) -> int:
	if _string_index.has(value):
		return int(_string_index[value])
	var idx: int = _strings.size()
	_strings.append(value)
	_string_index[value] = idx
	return idx


func _emit(op: int, a: int, b: int, line: int) -> int:
	if _ops.size() >= _max_instructions:
		if not _instruction_limit_hit:
			_instruction_limit_hit = true
			_add_error(line, "Bytecode exceeds VM Tier %d limit of %d instructions." % [_vm_tier, _max_instructions])
		return -1
	var idx: int = _ops.size()
	_ops.append(op)
	_arg_a.append(a)
	_arg_b.append(b)
	_lines.append(line)
	return idx


func _patch_jump(instr_idx: int, target_ip: int) -> void:
	if instr_idx >= 0 and instr_idx < _arg_a.size():
		_arg_a[instr_idx] = target_ip


func _add_error(line: int, message: String) -> void:
	if _errors.size() < MAX_ERRORS:
		_errors.append({"line": line, "message": message})
