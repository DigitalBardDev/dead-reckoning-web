extends RefCounted

# Deterministic Personal Best replay ghost runner and compact manual-input codec.
# Executes a completely isolated SimState instance in lockstep with an active run
# without colliding with the active craft or mutating active simulation/VM state.

const CapabilityCatalog = preload("res://core/progression/capability_catalog.gd")
const LevelDefinitions = preload("res://core/sim/level_definitions.gd")
const Scoring = preload("res://core/sim/scoring.gd")
const SimState = preload("res://core/sim/simulation_state.gd")
const ThrusterCommand = preload("res://core/sim/thruster_command.gd")

const THRUSTER_KEYS: PackedStringArray = ["up", "down", "left", "right", "cw", "ccw"]

var _ghost_sim = SimState.new()
var _replay_record: Dictionary = {}
var _loaded: bool = false
var _enabled: bool = true
var _mode: String = "autopilot"
var _level_id: String = ""
var _seed: int = 0
var _capability_mask: int = CapabilityCatalog.ALL_MASK
var _script_source: String = ""
var _manual_transitions: Array[Dictionary] = []
var _transition_cursor: int = 0
var _current_manual_cmd: Dictionary = ThrusterCommand.zero()
var _last_thrust: Dictionary = ThrusterCommand.zero()


static func encode_manual_inputs(input_log: Array) -> Array[Dictionary]:
	var transitions: Array[Dictionary] = []
	var prev_cmd: Dictionary = {}
	for i in range(input_log.size()):
		var raw: Variant = input_log[i]
		if not (raw is Dictionary):
			continue
		var entry: Dictionary = raw
		var t: int = int(entry.get("tick", i))
		var cmd: Dictionary = ThrusterCommand.from_dict(entry)
		if prev_cmd.is_empty() or not _commands_equal(cmd, prev_cmd):
			transitions.append({
				"tick": t,
				"up": float(cmd["up"]),
				"down": float(cmd["down"]),
				"left": float(cmd["left"]),
				"right": float(cmd["right"]),
				"cw": float(cmd["cw"]),
				"ccw": float(cmd["ccw"]),
			})
			prev_cmd = cmd
	return transitions


static func decode_manual_inputs(transitions: Array, total_ticks: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if total_ticks <= 0:
		return out
	var sorted: Array[Dictionary] = _sanitize_transitions(transitions)
	var cursor: int = 0
	var cur_cmd: Dictionary = ThrusterCommand.zero()
	for t in range(total_ticks):
		while cursor < sorted.size() and int(sorted[cursor]["tick"]) <= t:
			cur_cmd = ThrusterCommand.from_dict(sorted[cursor])
			cursor += 1
		out.append({
			"tick": t,
			"up": float(cur_cmd["up"]),
			"down": float(cur_cmd["down"]),
			"left": float(cur_cmd["left"]),
			"right": float(cur_cmd["right"]),
			"cw": float(cur_cmd["cw"]),
			"ccw": float(cur_cmd["ccw"]),
		})
	return out


static func build_replay_record(sim_state: RefCounted, verified: bool = false) -> Dictionary:
	var summary: Dictionary = sim_state.get_summary()
	var exported: Dictionary = sim_state.recorder.export_replay()
	var run_mode: String = str(summary.get("mode", "manual")).strip_edges().to_lower()
	var record: Dictionary = {
		"level_id": str(summary.get("level_id", "")),
		"mode": run_mode,
		"seed": int(summary.get("seed", 0)),
		"capability_mask": int(summary.get("capability_mask", CapabilityCatalog.ALL_MASK)),
		"status": str(summary.get("status", "")),
		"score": int(summary.get("score", 0)),
		"tick": int(summary.get("tick", 0)),
		"fuel_remaining": float(summary.get("fuel_remaining", 0.0)),
		"initial_fuel": float(summary.get("initial_fuel", SimState.INITIAL_FUEL)),
		"hull_damage": float(summary.get("hull_damage", 0.0)),
		"run_hash": str(summary.get("run_hash", "")),
		"verified": verified,
	}
	if run_mode == "autopilot":
		record["script_source"] = str(exported.get("script", ""))
	else:
		var raw_log: Array = exported.get("input_log", [])
		record["manual_inputs"] = encode_manual_inputs(raw_log)
		record["manual_tick_count"] = raw_log.size()
	return record


func is_loaded() -> bool:
	return _loaded


func is_enabled() -> bool:
	return _enabled


func set_enabled(flag: bool) -> void:
	_enabled = flag


func get_loaded_level_id() -> String:
	return _level_id


func get_loaded_seed() -> int:
	return _seed


func get_loaded_mode() -> String:
	return _mode


func get_loaded_capability_mask() -> int:
	return _capability_mask


func matches_run(level_id: String, run_seed: int, mode: String) -> bool:
	if not _loaded:
		return false
	var canonical: String = LevelDefinitions.resolve_level_id(level_id)
	return canonical == _level_id and run_seed == _seed and mode.strip_edges().to_lower() == _mode


func clear() -> void:
	_loaded = false
	_replay_record = {}
	_level_id = ""
	_seed = 0
	_mode = "autopilot"
	_capability_mask = CapabilityCatalog.ALL_MASK
	_script_source = ""
	_manual_transitions.clear()
	_transition_cursor = 0
	_current_manual_cmd = ThrusterCommand.zero()
	_last_thrust = ThrusterCommand.zero()


func load_replay(replay_record: Dictionary) -> Dictionary:
	clear()
	if not (replay_record is Dictionary) or replay_record.is_empty():
		return {"ok": false, "error": "Replay record is empty."}

	var raw_lid: String = str(replay_record.get("level_id", "")).strip_edges()
	var canonical_id: String = LevelDefinitions.resolve_level_id(raw_lid)
	if canonical_id.is_empty():
		return {"ok": false, "error": "Unknown level_id '%s' in replay record." % raw_lid}

	var run_mode: String = str(replay_record.get("mode", "")).strip_edges().to_lower()
	if run_mode != "manual" and run_mode != "autopilot":
		return {"ok": false, "error": "Unsupported replay mode '%s'." % run_mode}

	var run_seed: int = int(replay_record.get("seed", -1))
	if run_seed < 0:
		return {"ok": false, "error": "Invalid negative seed %d in replay record." % run_seed}

	var cap_mask: int = int(replay_record.get("capability_mask", CapabilityCatalog.ALL_MASK))
	if not CapabilityCatalog.is_valid_mask(cap_mask):
		return {"ok": false, "error": "Invalid capability_mask %d in replay record." % cap_mask}

	var script_src: String = ""
	var transitions: Array[Dictionary] = []
	if run_mode == "autopilot":
		script_src = str(replay_record.get("script_source", replay_record.get("script", "")))
		if script_src.strip_edges().is_empty():
			return {"ok": false, "error": "Autopilot replay requires non-empty script_source."}
	else:
		if replay_record.has("manual_inputs") and replay_record["manual_inputs"] is Array:
			transitions = _sanitize_transitions(replay_record["manual_inputs"])
		elif replay_record.has("input_log") and replay_record["input_log"] is Array:
			transitions = encode_manual_inputs(replay_record["input_log"])
		else:
			return {"ok": false, "error": "Manual replay requires manual_inputs or input_log array."}

	_replay_record = replay_record.duplicate(true)
	_level_id = canonical_id
	_seed = run_seed
	_mode = run_mode
	_capability_mask = cap_mask
	_script_source = script_src
	_manual_transitions = transitions

	var start_res: Dictionary = _start_ghost_sim()
	if not bool(start_res.get("ok", false)):
		clear()
		return start_res

	_loaded = true
	return {
		"ok": true,
		"level_id": _level_id,
		"seed": _seed,
		"mode": _mode,
		"capability_mask": _capability_mask,
	}


func reset() -> Dictionary:
	if not _loaded:
		return {"ok": false, "error": "No ghost replay loaded."}
	return _start_ghost_sim()


func step_one_tick() -> Dictionary:
	if not _loaded or not _enabled:
		return get_pose()
	if _ghost_sim.status != Scoring.STATUS_RUNNING:
		_last_thrust = ThrusterCommand.zero()
		return get_pose()

	if _mode == "autopilot":
		_ghost_sim.step_with_script()
		_last_thrust = _ghost_sim.vm.get_last_thrust() if _ghost_sim.fuel > 0.0 and _ghost_sim.status == Scoring.STATUS_RUNNING else ThrusterCommand.zero()
	else:
		var cur_tick: int = _ghost_sim.tick
		while _transition_cursor < _manual_transitions.size() and int(_manual_transitions[_transition_cursor]["tick"]) <= cur_tick:
			_current_manual_cmd = ThrusterCommand.from_dict(_manual_transitions[_transition_cursor])
			_transition_cursor += 1
		_ghost_sim.step_with_command(_current_manual_cmd)
		_last_thrust = _current_manual_cmd if _ghost_sim.fuel > 0.0 and _ghost_sim.status == Scoring.STATUS_RUNNING else ThrusterCommand.zero()

	return get_pose()


func sync_to_tick(target_tick: int) -> Dictionary:
	if not _loaded or not _enabled:
		return get_pose()

	var clamped_target: int = maxi(0, target_tick)
	if clamped_target < _ghost_sim.tick:
		_start_ghost_sim()

	var max_steps: int = int(_ghost_sim.level.get("max_ticks", LevelDefinitions.MAX_TICKS)) + 1
	var steps_taken: int = 0
	while _ghost_sim.status == Scoring.STATUS_RUNNING and _ghost_sim.tick < clamped_target and steps_taken < max_steps:
		step_one_tick()
		steps_taken += 1

	return get_pose()


func get_pose() -> Dictionary:
	if not _loaded:
		return {
			"loaded": false,
			"enabled": _enabled,
			"visible": false,
			"tick": 0,
			"status": "",
			"aero_pos": Vector2.ZERO,
			"godot_pos": Vector2.ZERO,
			"godot_rot": 0.0,
			"angle_deg": 0.0,
			"vx": 0.0,
			"vy": 0.0,
			"fuel": 0.0,
			"hull_damage": 0.0,
			"score": 0,
			"run_hash": "",
			"thrust": ThrusterCommand.zero(),
		}

	var summary: Dictionary = _ghost_sim.get_summary()
	return {
		"loaded": true,
		"enabled": _enabled,
		"visible": _enabled,
		"tick": _ghost_sim.tick,
		"status": _ghost_sim.status,
		"aero_pos": SimState.godot_to_aero_pos(_ghost_sim.godot_pos),
		"godot_pos": _ghost_sim.godot_pos,
		"godot_rot": _ghost_sim.godot_rot,
		"angle_deg": float(summary["angle"]),
		"vx": float(summary["vx"]),
		"vy": float(summary["vy"]),
		"fuel": _ghost_sim.fuel,
		"hull_damage": _ghost_sim.hull_damage,
		"score": _ghost_sim.score,
		"run_hash": str(summary["run_hash"]),
		"thrust": _last_thrust.duplicate(),
	}


func get_summary() -> Dictionary:
	if not _loaded:
		return {}
	return _ghost_sim.get_summary()


func _start_ghost_sim() -> Dictionary:
	_transition_cursor = 0
	_current_manual_cmd = ThrusterCommand.zero()
	_last_thrust = ThrusterCommand.zero()
	var script_for_sim: String = _script_source if _mode == "autopilot" else ""
	return _ghost_sim.start(_level_id, _seed, script_for_sim, _capability_mask)


static func _commands_equal(a: Dictionary, b: Dictionary) -> bool:
	for k in THRUSTER_KEYS:
		if not is_equal_approx(float(a.get(k, 0.0)), float(b.get(k, 0.0))):
			return false
	return true


static func _sanitize_transitions(raw_list: Array) -> Array[Dictionary]:
	var clean: Array[Dictionary] = []
	for item in raw_list:
		if not (item is Dictionary):
			continue
		var entry: Dictionary = item
		var t: int = maxi(0, int(entry.get("tick", 0)))
		var cmd: Dictionary = ThrusterCommand.from_dict(entry)
		clean.append({
			"tick": t,
			"up": float(cmd["up"]),
			"down": float(cmd["down"]),
			"left": float(cmd["left"]),
			"right": float(cmd["right"]),
			"cw": float(cmd["cw"]),
			"ccw": float(cmd["ccw"]),
		})
	clean.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["tick"]) < int(b["tick"]))
	return clean
