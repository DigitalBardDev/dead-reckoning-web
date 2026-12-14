extends RefCounted

const LevelDefinitions = preload("res://core/sim/level_definitions.gd")
const Scoring = preload("res://core/sim/scoring.gd")
const SimState = preload("res://core/sim/simulation_state.gd")
const CapabilityCatalog = preload("res://core/progression/capability_catalog.gd")

const RESULT_VERIFIED: String = "VERIFIED"
const RESULT_MISMATCH: String = "MISMATCH"
const TELEMETRY_EPS: float = 1e-4


static func verify_run(report: Dictionary) -> Dictionary:
	var reasons: Array[String] = []
	if not (report is Dictionary) or report.is_empty():
		return _build_result(RESULT_MISMATCH, ["Run report is empty or malformed."], {}, {})

	var required_keys: PackedStringArray = ["level_id", "seed", "mode", "status", "score", "tick"]
	for key in required_keys:
		if not report.has(key):
			reasons.append("Missing required report field '%s'." % key)

	var reported_hash: String = ""
	if report.has("run_hash"):
		reported_hash = str(report["run_hash"])
	elif report.has("hash"):
		reported_hash = str(report["hash"])
	else:
		reasons.append("Missing required report field 'run_hash'.")

	if not reasons.is_empty():
		return _build_result(RESULT_MISMATCH, reasons, {}, {})

	var level_id: String = LevelDefinitions.resolve_level_id(str(report["level_id"]))
	if level_id.is_empty():
		reasons.append("Unknown level_id '%s'." % str(report["level_id"]))
		return _build_result(RESULT_MISMATCH, reasons, {}, {})

	var mode: String = str(report["mode"])
	if mode != "autopilot" and mode != "manual":
		reasons.append("Unsupported mode '%s' (expected 'autopilot' or 'manual')." % mode)
		return _build_result(RESULT_MISMATCH, reasons, {}, {})

	var seed_parsed: Dictionary = _parse_strict_int(report["seed"])
	if not seed_parsed["ok"]:
		reasons.append("Invalid non-integral 'seed' value.")
	var score_parsed: Dictionary = _parse_strict_int(report["score"])
	if not score_parsed["ok"]:
		reasons.append("Invalid non-integral 'score' value.")
	var tick_parsed: Dictionary = _parse_strict_int(report["tick"])
	if not tick_parsed["ok"]:
		reasons.append("Invalid non-integral 'tick' value.")
	if not reasons.is_empty():
		return _build_result(RESULT_MISMATCH, reasons, {}, {})

	var run_seed: int = int(seed_parsed["value"])
	if run_seed < 0:
		reasons.append("Invalid negative seed %d (seed must be >= 0)." % run_seed)
		return _build_result(RESULT_MISMATCH, reasons, {}, {})

	var reported_status: String = str(report["status"])
	if not _is_terminal_status(reported_status):
		reasons.append("Reported status '%s' is not a terminal run status." % reported_status)
		return _build_result(RESULT_MISMATCH, reasons, {}, {})

	var reported_score: int = int(score_parsed["value"])
	var reported_tick: int = int(tick_parsed["value"])

	var cap_mask: int = CapabilityCatalog.DEFAULT_MASK if LevelDefinitions.is_v2_level(level_id) else CapabilityCatalog.ALL_MASK
	if report.has("capability_mask"):
		var cap_parsed: Dictionary = _parse_strict_int(report["capability_mask"])
		if not cap_parsed["ok"]:
			reasons.append("Invalid non-integral 'capability_mask' value.")
			return _build_result(RESULT_MISMATCH, reasons, {}, {})
		cap_mask = int(cap_parsed["value"])
		if not CapabilityCatalog.is_valid_mask(cap_mask):
			reasons.append("Invalid capability_mask %d." % cap_mask)
			return _build_result(RESULT_MISMATCH, reasons, {}, {})

	var reported_summary: Dictionary = {
		"level_id": level_id,
		"capability_mask": cap_mask,
		"status": reported_status,
		"score": reported_score,
		"tick": reported_tick,
		"run_hash": reported_hash,
	}
	if report.has("hull_damage"):
		var hd_parsed: Dictionary = _parse_finite_float(report["hull_damage"])
		if hd_parsed["ok"]:
			reported_summary["hull_damage"] = float(hd_parsed["value"])

	var runner = SimState.new()
	var manual_log_size: int = -1

	if mode == "autopilot":
		var script_src: String = str(report.get("script", ""))
		if script_src.strip_edges().is_empty():
			reasons.append("Autopilot verification requires a non-empty 'script'.")
			return _build_result(RESULT_MISMATCH, reasons, reported_summary, {})
		var start_res: Dictionary = runner.start(level_id, run_seed, script_src, cap_mask)
		if not start_res["ok"]:
			var compile_errs: Array = start_res.get("errors", [])
			if not compile_errs.is_empty():
				reasons.append("Autopilot script rejected under capability_mask %d: %s" % [cap_mask, str(compile_errs[0].get("message", "compile error"))])
			else:
				reasons.append("Autopilot script failed to compile during verification.")
			return _build_result(RESULT_MISMATCH, reasons, reported_summary, {})
		var max_steps: int = int(runner.level.get("max_ticks", LevelDefinitions.MAX_TICKS)) + 1
		for _i in range(max_steps):
			if runner.status != Scoring.STATUS_RUNNING:
				break
			runner.step_with_script()
	else:
		var raw_log: Variant = report.get("input_log", null)
		if not (raw_log is Array):
			reasons.append("Manual verification requires an 'input_log' array.")
			return _build_result(RESULT_MISMATCH, reasons, reported_summary, {})
		var input_log: Array = raw_log
		var start_res: Dictionary = runner.start(level_id, run_seed, "", cap_mask)
		if not start_res["ok"]:
			reasons.append("Failed to initialize manual verification simulation.")
			return _build_result(RESULT_MISMATCH, reasons, reported_summary, {})
		var max_steps: int = int(runner.level.get("max_ticks", LevelDefinitions.MAX_TICKS))
		if input_log.size() > max_steps:
			reasons.append("Manual 'input_log' length %d exceeds maximum tick budget %d." % [input_log.size(), max_steps])
			return _build_result(RESULT_MISMATCH, reasons, reported_summary, {})
		manual_log_size = input_log.size()
		for entry in input_log:
			if runner.status != Scoring.STATUS_RUNNING:
				break
			if not (entry is Dictionary):
				reasons.append("Malformed entry in manual 'input_log'.")
				return _build_result(RESULT_MISMATCH, reasons, reported_summary, {})
			runner.step_with_command(entry)

	var replayed: Dictionary = runner.get_summary()
	var replayed_summary: Dictionary = {
		"level_id": str(replayed["level_id"]),
		"level_difficulty": str(replayed.get("level_difficulty", "")),
		"level_number": int(replayed.get("level_number", 0)),
		"capability_mask": int(replayed.get("capability_mask", cap_mask)),
		"vm_tier": int(replayed.get("vm_tier", 3)),
		"status": str(replayed["status"]),
		"score": int(replayed["score"]),
		"tick": int(replayed["tick"]),
		"run_hash": str(replayed["run_hash"]),
		"initial_fuel": float(replayed["initial_fuel"]),
		"fuel_remaining": float(replayed["fuel_remaining"]),
		"hull_damage": float(replayed["hull_damage"]),
		"avg_gas_per_tick": float(replayed.get("avg_gas_per_tick", 0.0)),
		"script_instructions": int(replayed.get("script_instructions", 0)),
	}

	if int(replayed["seed"]) != run_seed:
		reasons.append("Seed mismatch: reported %d, replayed %d." % [run_seed, int(replayed["seed"])])
	if int(replayed_summary["capability_mask"]) != cap_mask:
		reasons.append("Capability mask mismatch: reported %d, replayed %d." % [cap_mask, int(replayed_summary["capability_mask"])])
	if replayed_summary["status"] == Scoring.STATUS_RUNNING:
		reasons.append("Replayed simulation did not reach a terminal status (still RUNNING).")
	if manual_log_size >= 0 and manual_log_size != int(replayed["command_count"]):
		reasons.append("Manual 'input_log' length mismatch: provided %d, consumed %d." % [manual_log_size, int(replayed["command_count"])])
	if replayed_summary["status"] != reported_status:
		reasons.append("Status mismatch: reported '%s', replayed '%s'." % [reported_status, replayed_summary["status"]])
	if replayed_summary["score"] != reported_score:
		reasons.append("Score mismatch: reported %d, replayed %d." % [reported_score, replayed_summary["score"]])
	if replayed_summary["tick"] != reported_tick:
		reasons.append("Tick mismatch: reported %d, replayed %d." % [reported_tick, replayed_summary["tick"]])
	if replayed_summary["run_hash"] != reported_hash:
		reasons.append("Run hash mismatch: reported '%s', replayed '%s'." % [reported_hash, replayed_summary["run_hash"]])

	if report.has("fuel_remaining"):
		_check_optional_float(report["fuel_remaining"], replayed_summary["fuel_remaining"], "Fuel", reasons)
	elif report.has("fuel"):
		_check_optional_float(report["fuel"], replayed_summary["fuel_remaining"], "Fuel", reasons)
	if report.has("initial_fuel"):
		_check_optional_float(report["initial_fuel"], replayed_summary["initial_fuel"], "Initial fuel", reasons)
	if report.has("hull_damage"):
		_check_optional_float(report["hull_damage"], replayed_summary["hull_damage"], "Hull damage", reasons)

	var verdict: String = RESULT_VERIFIED if reasons.is_empty() else RESULT_MISMATCH
	return _build_result(verdict, reasons, reported_summary, replayed_summary)


static func _is_terminal_status(st: String) -> bool:
	return st == Scoring.STATUS_LANDED or st == Scoring.STATUS_DESTROYED or st == Scoring.STATUS_ABORTED


static func _parse_strict_int(raw: Variant) -> Dictionary:
	var t: int = typeof(raw)
	if t == TYPE_INT:
		return {"ok": true, "value": int(raw)}
	if t == TYPE_FLOAT:
		var f: float = raw
		if is_finite(f) and floor(f) == f:
			return {"ok": true, "value": int(f)}
	return {"ok": false}


static func _parse_finite_float(raw: Variant) -> Dictionary:
	var t: int = typeof(raw)
	if t == TYPE_FLOAT or t == TYPE_INT:
		var f: float = float(raw)
		if is_finite(f):
			return {"ok": true, "value": f}
	return {"ok": false}


static func _check_optional_float(raw: Variant, expected: float, label: String, reasons: Array[String]) -> void:
	var parsed: Dictionary = _parse_finite_float(raw)
	if not parsed["ok"]:
		reasons.append("%s mismatch: non-finite or non-numeric reported value." % label)
		return
	var val: float = float(parsed["value"])
	if absf(expected - val) > TELEMETRY_EPS:
		reasons.append("%s mismatch: reported %.4f, replayed %.4f." % [label, val, expected])


static func _build_result(
	verdict: String,
	reasons: Array[String],
	reported: Dictionary,
	replayed: Dictionary
) -> Dictionary:
	return {
		"verdict": verdict,
		"verified": verdict == RESULT_VERIFIED,
		"reasons": reasons,
		"reported": reported,
		"replayed": replayed,
	}
