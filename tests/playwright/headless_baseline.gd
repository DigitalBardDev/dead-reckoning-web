extends SceneTree

# Computes the exact headless Godot PhysicsServer2D baseline for Level 1 (seed=1001)
# using the same SimulationController + RigidBody2D Lander + StarterTemplate as the Web build.
# Writes JSON to res://build/headless_baseline.json for Tier 3 Playwright parity verification.

const SimControllerScript = preload("res://core/sim/simulation_controller.gd")
const StarterTemplate = preload("res://core/sim/starter_template.gd")
const Scoring = preload("res://core/sim/scoring.gd")

const TARGET_LEVEL: String = "calibration"
const TARGET_SEED: int = 1001
const MAX_WAIT_FRAMES: int = 7500
const OUTPUT_PATH: String = "res://build/headless_baseline.json"

var _started: bool = false
var _finished: bool = false
var _sim_ctrl: Node2D = null
var _summary: Dictionary = {}
var _frames: int = 0


func _process(_delta: float) -> bool:
	if not _started:
		_started = true
		Engine.max_physics_steps_per_frame = 32
		Engine.time_scale = 8.0

		_sim_ctrl = SimControllerScript.new()
		root.add_child(_sim_ctrl)
		_sim_ctrl.run_finished.connect(_on_run_finished)
		var res: Dictionary = _sim_ctrl.start_run(
			TARGET_LEVEL,
			TARGET_SEED,
			SimControllerScript.MODE_AUTOPILOT,
			StarterTemplate.LEVEL_1_STARTER
		)
		if not res["ok"]:
			printerr("[BASELINE] FAIL: Failed to start Level 1 run: %s" % str(res))
			quit(1)
			return true
		return false

	_frames += 1
	if _finished:
		return _write_and_exit()

	if _frames > MAX_WAIT_FRAMES:
		printerr("[BASELINE] FAIL: Timed out waiting for Level 1 headless physics run to finish.")
		_cleanup()
		quit(1)
		return true

	return false


func _on_run_finished(summary: Dictionary) -> void:
	_summary = summary.duplicate(true)
	_finished = true


func _write_and_exit() -> bool:
	_cleanup()
	if str(_summary.get("status", "")) != Scoring.STATUS_LANDED:
		printerr("[BASELINE] FAIL: Expected LANDED, got %s" % str(_summary.get("status", "")))
		quit(1)
		return true

	var payload: Dictionary = {
		"level_id": TARGET_LEVEL,
		"seed": TARGET_SEED,
		"mode": "autopilot",
		"script": StarterTemplate.LEVEL_1_STARTER,
		"status": str(_summary["status"]),
		"display_status": str(_summary["display_status"]),
		"tick": int(_summary["tick"]),
		"score": int(_summary["score"]),
		"fuel": float(_summary["fuel"]),
		"hull_damage": float(_summary["hull_damage"]),
		"hash": str(_summary["hash"]),
	}

	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://build"))
	var f: FileAccess = FileAccess.open(OUTPUT_PATH, FileAccess.WRITE)
	if f == null:
		printerr("[BASELINE] FAIL: Could not open %s for writing." % OUTPUT_PATH)
		quit(1)
		return true
	f.store_string(JSON.stringify(payload, "\t") + "\n")
	f.close()

	print("[BASELINE] PASS: level=%s seed=%d status=%s tick=%d score=%d hash=%s" % [
		payload["level_id"],
		payload["seed"],
		payload["status"],
		payload["tick"],
		payload["score"],
		payload["hash"],
	])
	quit(0)
	return true


func _cleanup() -> void:
	Engine.time_scale = 1.0
	if _sim_ctrl != null:
		root.remove_child(_sim_ctrl)
		_sim_ctrl.free()
		_sim_ctrl = null
