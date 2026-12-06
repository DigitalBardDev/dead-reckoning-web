extends SceneTree

# Computes the exact headless baseline for Level 1 (default seed 1001) and verifies Level 3 (default seed 3037)
# and Level 4 (default seed 4049) using the same SimulationController + StarterTemplate + ScoreVerifier as the Web build.
# Writes JSON to res://build/headless_baseline.json for Tier 3 Playwright parity verification.

const LevelDefinitions = preload("res://core/sim/level_definitions.gd")
const SimControllerScript = preload("res://core/sim/simulation_controller.gd")
const StarterTemplate = preload("res://core/sim/starter_template.gd")
const Scoring = preload("res://core/sim/scoring.gd")
const ScoreVerifier = preload("res://core/sim/score_verifier.gd")

const OUTPUT_PATH: String = "res://build/headless_baseline.json"

var _ran: bool = false


func _process(_delta: float) -> bool:
	if _ran:
		return true
	_ran = true

	var l1_seed: int = LevelDefinitions.get_default_seed("calibration")
	var l1_summary: Dictionary = _run_controller_baseline("calibration", l1_seed, StarterTemplate.LEVEL_1_STARTER)
	if l1_summary.is_empty():
		quit(1)
		return true

	var l3_seed: int = LevelDefinitions.get_default_seed("takeoff_obstacle")
	var l3_summary: Dictionary = _run_controller_baseline("takeoff_obstacle", l3_seed, StarterTemplate.LEVEL_3_STARTER)
	if l3_summary.is_empty():
		quit(1)
		return true

	if str(l3_summary["liftoff_state"]) != Scoring.LIFTOFF_CLEARED:
		printerr("[BASELINE] FAIL: Level 3 baseline did not reach LIFTOFF_CLEARED.")
		quit(1)
		return true

	var l4_seed: int = LevelDefinitions.get_default_seed("triple_gate")
	var l4_summary: Dictionary = _run_controller_baseline("triple_gate", l4_seed, StarterTemplate.LEVEL_4_STARTER)
	if l4_summary.is_empty():
		quit(1)
		return true

	if str(l4_summary["liftoff_state"]) != Scoring.LIFTOFF_CLEARED:
		printerr("[BASELINE] FAIL: Level 4 baseline did not reach LIFTOFF_CLEARED.")
		quit(1)
		return true
	if float(l4_summary["hull_damage"]) > 0.0:
		printerr("[BASELINE] FAIL: Level 4 baseline hull_damage=%.2f exceeded 0.0" % float(l4_summary["hull_damage"]))
		quit(1)
		return true

	var payload: Dictionary = {
		"level_id": "calibration",
		"seed": l1_seed,
		"mode": "autopilot",
		"script": StarterTemplate.LEVEL_1_STARTER,
		"status": str(l1_summary["status"]),
		"display_status": str(l1_summary["display_status"]),
		"liftoff_state": str(l1_summary["liftoff_state"]),
		"tick": int(l1_summary["tick"]),
		"score": int(l1_summary["score"]),
		"fuel": float(l1_summary["fuel"]),
		"hull_damage": float(l1_summary["hull_damage"]),
		"hash": str(l1_summary["run_hash"]),
		"run_hash": str(l1_summary["run_hash"]),
		"verification_verdict": str(l1_summary["verification"]["verdict"]),
		"level3_baseline": {
			"level_id": "takeoff_obstacle",
			"seed": l3_seed,
			"mode": "autopilot",
			"script": StarterTemplate.LEVEL_3_STARTER,
			"status": str(l3_summary["status"]),
			"display_status": str(l3_summary["display_status"]),
			"liftoff_state": str(l3_summary["liftoff_state"]),
			"wind_zone": str(l3_summary["wind_zone"]),
			"tick": int(l3_summary["tick"]),
			"score": int(l3_summary["score"]),
			"run_hash": str(l3_summary["run_hash"]),
			"verification_verdict": str(l3_summary["verification"]["verdict"]),
		},
		"level4_baseline": {
			"level_id": "triple_gate",
			"seed": l4_seed,
			"mode": "autopilot",
			"script": StarterTemplate.LEVEL_4_STARTER,
			"status": str(l4_summary["status"]),
			"display_status": str(l4_summary["display_status"]),
			"liftoff_state": str(l4_summary["liftoff_state"]),
			"wind_zone": str(l4_summary["wind_zone"]),
			"tick": int(l4_summary["tick"]),
			"score": int(l4_summary["score"]),
			"hull_damage": float(l4_summary["hull_damage"]),
			"run_hash": str(l4_summary["run_hash"]),
			"verification_verdict": str(l4_summary["verification"]["verdict"]),
		},
	}

	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://build"))
	var f: FileAccess = FileAccess.open(OUTPUT_PATH, FileAccess.WRITE)
	if f == null:
		printerr("[BASELINE] FAIL: Could not open %s for writing." % OUTPUT_PATH)
		quit(1)
		return true
	f.store_string(JSON.stringify(payload, "\t") + "\n")
	f.close()

	print("[BASELINE] PASS L1: level=%s seed=%d status=%s tick=%d score=%d verify=%s hash=%s" % [
		payload["level_id"],
		payload["seed"],
		payload["status"],
		payload["tick"],
		payload["score"],
		payload["verification_verdict"],
		payload["run_hash"],
	])
	print("[BASELINE] PASS L3: level=%s seed=%d status=%s liftoff=%s wind_zone=%s tick=%d score=%d verify=%s" % [
		payload["level3_baseline"]["level_id"],
		payload["level3_baseline"]["seed"],
		payload["level3_baseline"]["status"],
		payload["level3_baseline"]["liftoff_state"],
		payload["level3_baseline"]["wind_zone"],
		payload["level3_baseline"]["tick"],
		payload["level3_baseline"]["score"],
		payload["level3_baseline"]["verification_verdict"],
	])
	print("[BASELINE] PASS L4: level=%s seed=%d status=%s liftoff=%s wind_zone=%s tick=%d dmg=%.2f score=%d verify=%s" % [
		payload["level4_baseline"]["level_id"],
		payload["level4_baseline"]["seed"],
		payload["level4_baseline"]["status"],
		payload["level4_baseline"]["liftoff_state"],
		payload["level4_baseline"]["wind_zone"],
		payload["level4_baseline"]["tick"],
		payload["level4_baseline"]["hull_damage"],
		payload["level4_baseline"]["score"],
		payload["level4_baseline"]["verification_verdict"],
	])
	quit(0)
	return true


func _run_controller_baseline(level_id: String, seed_val: int, script_src: String) -> Dictionary:
	var ctrl: Node2D = SimControllerScript.new()
	root.add_child(ctrl)
	var start_res: Dictionary = ctrl.start_run(level_id, seed_val, SimControllerScript.MODE_AUTOPILOT, script_src)
	if not start_res["ok"]:
		printerr("[BASELINE] FAIL: Failed to start %s seed %d: %s" % [level_id, seed_val, str(start_res)])
		root.remove_child(ctrl)
		ctrl.free()
		return {}

	for _t in range(LevelDefinitions.MAX_TICKS + 1):
		if not ctrl.is_running():
			break
		ctrl.step_one_tick()

	var summary: Dictionary = ctrl.get_run_summary()
	var ver: Dictionary = ctrl.get_last_verification()
	root.remove_child(ctrl)
	ctrl.free()

	if str(summary.get("status", "")) != Scoring.STATUS_LANDED:
		printerr("[BASELINE] FAIL: %s seed %d expected LANDED, got %s" % [level_id, seed_val, str(summary.get("status", ""))])
		return {}
	if str(ver.get("verdict", "")) != ScoreVerifier.RESULT_VERIFIED:
		printerr("[BASELINE] FAIL: %s seed %d verification expected VERIFIED, got %s (%s)" % [
			level_id,
			seed_val,
			str(ver.get("verdict", "")),
			str(ver.get("reasons", [])),
		])
		return {}

	return summary
