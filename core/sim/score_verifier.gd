extends RefCounted

const LevelDefinitions = preload("res://core/sim/level_definitions.gd")
const Scoring = preload("res://core/sim/scoring.gd")
const SimState = preload("res://core/sim/simulation_state.gd")

const RESULT_VERIFIED: String = "VERIFIED"
const RESULT_MISMATCH: String = "MISMATCH"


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

	var run_seed: int = int(report["seed"])
	var reported_status: String = str(report["status"])
	var reported_score: int = int(report["score"])
	var reported_tick: int = int(report["tick"])

	var reported_summary: Dictionary = {
		"status": reported_status,
		"score": reported_score,
		"tick": reported_tick,
		"run_hash": reported_hash,
	}

	var runner = SimState.new()

	if mode == "autopilot":
		var script_src: String = str(report.get("script", ""))
		if script_src.strip_edges().is_empty():
			reasons.append("Autopilot verification requires a non-empty 'script'.")
			return _build_result(RESULT_MISMATCH, reasons, reported_summary, {})
		var start_res: Dictionary = runner.start(level_id, run_seed, script_src)
		if not start_res["ok"]:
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
		var start_res: Dictionary = runner.start(level_id, run_seed, "")
		if not start_res["ok"]:
			reasons.append("Failed to initialize manual verification simulation.")
			return _build_result(RESULT_MISMATCH, reasons, reported_summary, {})
		for entry in input_log:
			if runner.status != Scoring.STATUS_RUNNING:
				break
			if not (entry is Dictionary):
				reasons.append("Malformed entry in manual 'input_log'.")
				return _build_result(RESULT_MISMATCH, reasons, reported_summary, {})
			runner.step_with_command(entry)

	var replayed: Dictionary = runner.get_summary()
	var replayed_summary: Dictionary = {
		"status": str(replayed["status"]),
		"score": int(replayed["score"]),
		"tick": int(replayed["tick"]),
		"run_hash": str(replayed["run_hash"]),
		"initial_fuel": float(replayed["initial_fuel"]),
		"fuel_remaining": float(replayed["fuel_remaining"]),
		"hull_damage": float(replayed["hull_damage"]),
	}

	if replayed_summary["status"] != reported_status:
		reasons.append("Status mismatch: reported '%s', replayed '%s'." % [reported_status, replayed_summary["status"]])
	if replayed_summary["score"] != reported_score:
		reasons.append("Score mismatch: reported %d, replayed %d." % [reported_score, replayed_summary["score"]])
	if replayed_summary["tick"] != reported_tick:
		reasons.append("Tick mismatch: reported %d, replayed %d." % [reported_tick, replayed_summary["tick"]])
	if replayed_summary["run_hash"] != reported_hash:
		reasons.append("Run hash mismatch: reported '%s', replayed '%s'." % [reported_hash, replayed_summary["run_hash"]])
	if report.has("fuel_remaining"):
		var reported_fuel: float = float(report["fuel_remaining"])
		if absf(replayed_summary["fuel_remaining"] - reported_fuel) > 1e-4:
			reasons.append("Fuel mismatch: reported %.4f, replayed %.4f." % [reported_fuel, replayed_summary["fuel_remaining"]])
	elif report.has("fuel"):
		var reported_fuel_alt: float = float(report["fuel"])
		if absf(replayed_summary["fuel_remaining"] - reported_fuel_alt) > 1e-4:
			reasons.append("Fuel mismatch: reported %.4f, replayed %.4f." % [reported_fuel_alt, replayed_summary["fuel_remaining"]])
	if report.has("initial_fuel"):
		var reported_init_fuel: float = float(report["initial_fuel"])
		if absf(replayed_summary["initial_fuel"] - reported_init_fuel) > 1e-4:
			reasons.append("Initial fuel mismatch: reported %.4f, replayed %.4f." % [reported_init_fuel, replayed_summary["initial_fuel"]])

	var verdict: String = RESULT_VERIFIED if reasons.is_empty() else RESULT_MISMATCH
	return _build_result(verdict, reasons, reported_summary, replayed_summary)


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
