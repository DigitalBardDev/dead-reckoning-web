extends RefCounted

const CapabilityCatalog = preload("res://core/progression/capability_catalog.gd")
const SaveManagerV2 = preload("res://core/progression/save_manager_v2.gd")
const ReplayGhost = preload("res://core/sim/replay_ghost.gd")
const ScoreVerifier = preload("res://core/sim/score_verifier.gd")
const Scoring = preload("res://core/sim/scoring.gd")
const SimState = preload("res://core/sim/simulation_state.gd")
const SimControllerScript = preload("res://core/sim/simulation_controller.gd")
const MainUiScene = preload("res://scenes/ui/main_ui.tscn")

const E01_AUTOPILOT: String = """
fn on_tick() {
	let target_vx = clamp(dx_to_pad * 0.14, -22.0, 22.0)
	let vx_err = target_vx - vx
	let right_cmd = clamp(vx_err * 0.15, 0.0, 1.0)
	let left_cmd = clamp(-vx_err * 0.15, 0.0, 1.0)
	let target_vy = -12.0
	if altitude < 180.0 {
		target_vy = -5.5
	}
	if altitude < 70.0 {
		target_vy = -2.2
	}
	let hover = (-gravity * mass) / max_thrust_up
	let up_cmd = clamp(hover + (target_vy - vy) * 0.18, 0.0, 1.0)
	let rot_err = -angle * 0.06 - angular_vel * 0.05
	let cw_cmd = clamp(rot_err, 0.0, 1.0)
	let ccw_cmd = clamp(-rot_err, 0.0, 1.0)
	set_thrust(up_cmd, left_cmd, right_cmd, cw_cmd, ccw_cmd)
}
"""

var _failures: Array[String] = []
var _tests_run: int = 0


func run_all(scene_root: Node = null) -> Dictionary:
	_failures.clear()
	_tests_run = 0

	_run_test("autopilot_pb_ghost_lockstep_parity_and_save_v2_roundtrip", Callable(self, "_test_autopilot_pb_ghost_lockstep_parity_and_save_v2_roundtrip"))
	_run_test("manual_pb_ghost_compact_codec_and_lockstep_parity", Callable(self, "_test_manual_pb_ghost_compact_codec_and_lockstep_parity"))
	_run_test("ghost_toggle_on_off_midflight_catchup_and_negative_inputs", Callable(self, "_test_ghost_toggle_on_off_midflight_catchup_and_negative_inputs"))
	if scene_root != null:
		_run_test("controller_and_ui_ghost_isolation_non_collision_and_toggle", func(): _test_controller_and_ui_ghost_isolation_non_collision_and_toggle(scene_root))

	return {
		"tests_run": _tests_run,
		"failures": _failures.duplicate(),
	}


func _run_test(name: String, fn: Callable) -> void:
	_tests_run += 1
	var before: int = _failures.size()
	fn.call()
	if _failures.size() == before:
		print("[TIER1][GHOST] PASS: " + name)
	else:
		printerr("[TIER1][GHOST] FAIL: " + name)


func _assert_true(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)


func _assert_eq(actual: Variant, expected: Variant, msg: String) -> void:
	if actual != expected:
		_failures.append("%s: expected '%s', got '%s'" % [msg, str(expected), str(actual)])


func _assert_near(actual: float, expected: float, tol: float, msg: String) -> void:
	if absf(actual - expected) > tol:
		_failures.append("%s: expected %.5f +/- %.5f, got %.5f" % [msg, expected, tol, actual])


func _cleanup_paths(paths: Array) -> void:
	for p in paths:
		var path_str: String = str(p)
		if FileAccess.file_exists(path_str):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path_str))


func _test_autopilot_pb_ghost_lockstep_parity_and_save_v2_roundtrip() -> void:
	# Arrange: Run E01 autopilot to LANDED and persist PB replay through SaveManagerV2
	var tag: String = "ghost_auto_%d" % Time.get_ticks_usec()
	var save_path: String = "user://%s_v2.json" % tag
	var v1_path: String = "user://%s_v1.json" % tag
	_cleanup_paths([save_path, v1_path])

	var orig_sim = SimState.new()
	_assert_true(bool(orig_sim.start("E01", 101, E01_AUTOPILOT, CapabilityCatalog.ALL_MASK)["ok"]), "E01 autopilot start")
	var checkpoints: Dictionary = {}
	var steps: int = 0
	while orig_sim.status == Scoring.STATUS_RUNNING and steps < 7200:
		if orig_sim.tick in [0, 60, 240, 600]:
			checkpoints[orig_sim.tick] = {
				"pos": SimState.godot_to_aero_pos(orig_sim.godot_pos),
				"rot": orig_sim.godot_rot,
				"fuel": orig_sim.fuel,
			}
		orig_sim.step_with_script()
		steps += 1
	_assert_eq(orig_sim.status, Scoring.STATUS_LANDED, "Original E01 run should land")
	var orig_summary: Dictionary = orig_sim.get_summary()

	var pb_record: Dictionary = ReplayGhost.build_replay_record(orig_sim, true)
	var save = SaveManagerV2.new(save_path, v1_path, true)
	save.record_level_progress("E01", "autopilot", SaveManagerV2.MEDAL_GOLD, [], pb_record, E01_AUTOPILOT, true)

	# Reload from disk into fresh SaveManagerV2 and load PB replay into ReplayGhost
	var reloaded = SaveManagerV2.new(save_path, v1_path, true)
	var stored_replay: Dictionary = reloaded.get_level_progress("E01")["best_replay"]["autopilot"]
	var ghost = ReplayGhost.new()
	var load_res: Dictionary = ghost.load_replay(stored_replay)
	_assert_true(bool(load_res["ok"]), "Ghost must load persisted PB autopilot replay: %s" % str(load_res.get("error", "")))

	# Act & Assert: Step ghost in lockstep and verify exact checkpoint & terminal parity
	for ck_tick in [0, 60, 240, 600]:
		if checkpoints.has(ck_tick):
			var pose: Dictionary = ghost.sync_to_tick(ck_tick)
			var expected_pos: Vector2 = checkpoints[ck_tick]["pos"]
			var actual_pos: Vector2 = pose["aero_pos"]
			_assert_near(actual_pos.x, expected_pos.x, 1e-5, "Ghost X parity at tick %d" % ck_tick)
			_assert_near(actual_pos.y, expected_pos.y, 1e-5, "Ghost Y parity at tick %d" % ck_tick)
			_assert_near(float(pose["godot_rot"]), float(checkpoints[ck_tick]["rot"]), 1e-5, "Ghost rot parity at tick %d" % ck_tick)
			_assert_near(float(pose["fuel"]), float(checkpoints[ck_tick]["fuel"]), 1e-5, "Ghost fuel parity at tick %d" % ck_tick)

	var final_pose: Dictionary = ghost.sync_to_tick(int(orig_summary["tick"]) + 10)
	_assert_eq(str(final_pose["status"]), Scoring.STATUS_LANDED, "Ghost final status must be LANDED")
	_assert_eq(int(final_pose["tick"]), int(orig_summary["tick"]), "Ghost final tick must match PB")
	_assert_eq(int(final_pose["score"]), int(orig_summary["score"]), "Ghost final score must match PB")
	_assert_eq(str(final_pose["run_hash"]), str(orig_summary["run_hash"]), "Ghost final run_hash must match PB bit-for-bit")

	_cleanup_paths([save_path, v1_path])


func _test_manual_pb_ghost_compact_codec_and_lockstep_parity() -> void:
	# Arrange: Run deterministic multi-phase manual flight on E01
	var manual_sim = SimState.new()
	_assert_true(bool(manual_sim.start("E01", 101, "")["ok"]), "Manual E01 start")
	for t in range(180):
		var cmd: Dictionary
		if t < 60:
			cmd = {"up": 0.25, "left": 0.0, "right": 1.0, "cw": 0.0, "ccw": 0.0}
		elif t < 120:
			cmd = {"up": 0.5, "left": 0.0, "right": 0.25, "cw": 0.25, "ccw": 0.0}
		else:
			cmd = {"up": 0.8, "left": 0.25, "right": 0.0, "cw": 0.0, "ccw": 0.25}
		if manual_sim.status == Scoring.STATUS_RUNNING:
			manual_sim.step_with_command(cmd)
	var manual_summary: Dictionary = manual_sim.get_summary()

	# Act: Encode compact transitions & check lossless decode
	var pb_manual: Dictionary = ReplayGhost.build_replay_record(manual_sim, false)
	var transitions: Array = pb_manual["manual_inputs"]
	_assert_eq(transitions.size(), 3, "3-phase 180-tick manual input log must compress to 3 transitions")
	var decoded: Array[Dictionary] = ReplayGhost.decode_manual_inputs(transitions, 180)
	_assert_eq(decoded.size(), 180, "Decoded manual input log must restore all 180 ticks")
	_assert_near(float(decoded[59]["right"]), 1.0, 1e-6, "Decoded tick 59 right thrust")
	_assert_near(float(decoded[60]["up"]), 0.5, 1e-6, "Decoded tick 60 up thrust")
	_assert_near(float(decoded[179]["ccw"]), 0.25, 1e-6, "Decoded tick 179 ccw thrust")

	# Replay manual PB record through ReplayGhost in lockstep
	var ghost = ReplayGhost.new()
	var load_res: Dictionary = ghost.load_replay(pb_manual)
	_assert_true(bool(load_res["ok"]), "Ghost must load compact manual PB replay")
	var end_pose: Dictionary = ghost.sync_to_tick(int(manual_summary["tick"]))

	# Assert
	_assert_eq(int(end_pose["tick"]), int(manual_summary["tick"]), "Manual ghost tick parity")
	_assert_eq(str(end_pose["run_hash"]), str(manual_summary["run_hash"]), "Manual ghost run_hash must match bit-for-bit")
	_assert_near((end_pose["aero_pos"] as Vector2).x, float(manual_summary["pos_x"]), 1e-5, "Manual ghost pos_x parity")
	_assert_near((end_pose["aero_pos"] as Vector2).y, float(manual_summary["pos_y"]), 1e-5, "Manual ghost pos_y parity")


func _test_ghost_toggle_on_off_midflight_catchup_and_negative_inputs() -> void:
	# Arrange: Negative input validation
	var ghost = ReplayGhost.new()
	_assert_true(not bool(ghost.load_replay({})["ok"]), "Empty replay must be rejected")
	_assert_true(not bool(ghost.load_replay({"level_id": "BAD_ID", "mode": "autopilot", "seed": 1, "script_source": E01_AUTOPILOT})["ok"]), "Unknown level must be rejected")
	_assert_true(not bool(ghost.load_replay({"level_id": "E01", "mode": "autopilot", "seed": -5, "script_source": E01_AUTOPILOT})["ok"]), "Negative seed must be rejected")
	_assert_true(not bool(ghost.load_replay({"level_id": "E01", "mode": "autopilot", "seed": 101, "script_source": ""})["ok"]), "Empty autopilot script must be rejected")
	_assert_true(not bool(ghost.load_replay({"level_id": "E01", "mode": "manual", "seed": 101})["ok"]), "Manual replay without input stream must be rejected")
	_assert_true(not bool(ghost.load_replay({"level_id": "E01", "mode": "autopilot", "seed": 101, "capability_mask": 0, "script_source": E01_AUTOPILOT})["ok"]), "Invalid capability_mask must be rejected")

	# Valid reference ghost vs toggled ghost
	var ref_ghost = ReplayGhost.new()
	var tog_ghost = ReplayGhost.new()
	var rec: Dictionary = {
		"level_id": "E01",
		"mode": "autopilot",
		"seed": 101,
		"capability_mask": CapabilityCatalog.ALL_MASK,
		"script_source": E01_AUTOPILOT,
	}
	_assert_true(bool(ref_ghost.load_replay(rec)["ok"]), "Reference ghost load")
	_assert_true(bool(tog_ghost.load_replay(rec)["ok"]), "Toggle ghost load")

	# Act: Toggle OFF at tick 40, advance active tick to 200, toggle BACK ON at tick 200
	tog_ghost.sync_to_tick(40)
	tog_ghost.set_enabled(false)
	var hidden_pose: Dictionary = tog_ghost.sync_to_tick(200)
	_assert_true(not bool(hidden_pose["visible"]), "Disabled ghost must report visible=false")
	_assert_eq(int(hidden_pose["tick"]), 40, "Disabled ghost must not advance ticks while off")

	tog_ghost.set_enabled(true)
	var caught_up_pose: Dictionary = tog_ghost.sync_to_tick(200)
	var ref_pose_200: Dictionary = ref_ghost.sync_to_tick(200)

	# Assert: Mid-flight re-enable catches up bit-identically to reference ghost at tick 200
	_assert_true(bool(caught_up_pose["visible"]), "Re-enabled ghost must report visible=true")
	_assert_eq(int(caught_up_pose["tick"]), 200, "Caught-up ghost must be at tick 200")
	_assert_eq(str(caught_up_pose["run_hash"]), str(ref_pose_200["run_hash"]), "Re-enabled ghost run_hash at tick 200 must match uninterrupted reference")


func _test_controller_and_ui_ghost_isolation_non_collision_and_toggle(scene_root: Node) -> void:
	# Arrange: Mount SimulationController & run baseline WITHOUT ghost
	var ctrl: Node2D = SimControllerScript.new()
	scene_root.add_child(ctrl)

	_assert_true(bool(ctrl.start_run("E01", 101, SimControllerScript.MODE_AUTOPILOT, E01_AUTOPILOT)["ok"]), "Controller baseline E01 start")
	var steps: int = 0
	while ctrl.is_running() and steps < 7200:
		ctrl.step_one_tick()
		steps += 1
	var baseline_summary: Dictionary = ctrl.get_run_summary()
	_assert_eq(str(baseline_summary["status"]), Scoring.STATUS_LANDED, "Controller baseline E01 must land")
	var pb_rec: Dictionary = ctrl.build_pb_replay_record(true)

	# Act: Load identical PB ghost into SimulationController so ghost overlaps active craft on every tick
	var load_res: Dictionary = ctrl.set_ghost_replay(pb_rec)
	_assert_true(bool(load_res["ok"]), "Controller set_ghost_replay must succeed")
	ctrl.set_ghost_enabled(true)

	_assert_true(bool(ctrl.start_run("E01", 101, SimControllerScript.MODE_AUTOPILOT, E01_AUTOPILOT)["ok"]), "Controller E01 start with ghost enabled")
	var ghost_vis: Node2D = ctrl.get_ghost_visual()
	_assert_true(ghost_vis != null, "Ghost visual node must be mounted")
	_assert_true(not (ghost_vis is CollisionObject2D), "Ghost visual must NOT be a CollisionObject2D/PhysicsBody2D")
	_assert_true(ghost_vis.visible, "Ghost visual must be visible when enabled and matching active run")

	var steps_with_ghost: int = 0
	var checked_overlap: bool = false
	while ctrl.is_running() and steps_with_ghost < 7200:
		ctrl.step_one_tick()
		steps_with_ghost += 1
		if steps_with_ghost == 120:
			var g_pose: Dictionary = ctrl.get_ghost_pose()
			var lander_node: RigidBody2D = ctrl.get_lander()
			_assert_near(ghost_vis.global_position.x, lander_node.global_position.x, 1e-4, "Ghost visual X matches active craft at tick 120")
			_assert_near(ghost_vis.global_position.y, lander_node.global_position.y, 1e-4, "Ghost visual Y matches active craft at tick 120")
			_assert_eq(int(g_pose["tick"]), ctrl.get_tick(), "Ghost tick stays in exact lockstep at tick 120")
			checked_overlap = true

	var with_ghost_summary: Dictionary = ctrl.get_run_summary()
	var ver: Dictionary = ScoreVerifier.verify_run(ctrl.build_verification_record())

	# Assert: Active run is 100% unperturbed by overlapping ghost
	_assert_true(checked_overlap, "Overlap parity check must have executed")
	_assert_eq(str(with_ghost_summary["run_hash"]), str(baseline_summary["run_hash"]), "Active run_hash with ghost ON must be bit-identical to baseline without ghost")
	_assert_eq(int(with_ghost_summary["score"]), int(baseline_summary["score"]), "Active score with ghost ON must match baseline")
	_assert_eq(int(with_ghost_summary["tick"]), int(baseline_summary["tick"]), "Active tick with ghost ON must match baseline")
	_assert_near(float(with_ghost_summary["hull_damage"]), float(baseline_summary["hull_damage"]), 1e-6, "Ghost overlap must deal zero collision damage")
	_assert_eq(str(ver["verdict"]), ScoreVerifier.RESULT_VERIFIED, "ScoreVerifier must remain VERIFIED with ghost active")

	# Toggle ghost OFF -> visual hides immediately; switch to different level -> mismatched ghost hides
	ctrl.set_ghost_enabled(false)
	_assert_true(not ghost_vis.visible, "Ghost visual must hide immediately when toggled OFF")
	ctrl.set_ghost_enabled(true)
	ctrl.preview_level("E02", 102, SimControllerScript.MODE_AUTOPILOT)
	var mismatched_vis: Node2D = ctrl.get_ghost_visual()
	_assert_true(mismatched_vis != null and not mismatched_vis.visible, "Ghost for E01 must stay hidden when previewing E02")

	ctrl.queue_free()

	# Verify MainUi ghost toggle control wires cleanly to SimulationController
	var tmp_save: String = "user://test_tier1_ghost_ui_save_v2.json"
	if FileAccess.file_exists(tmp_save):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_save))
	var ui = MainUiScene.instantiate()
	ui.set_save_v2_path(tmp_save)
	scene_root.add_child(ui)
	_assert_true(ui.is_ghost_enabled(), "MainUi ghost should default to enabled")
	ui.set_ghost_enabled(false)
	_assert_true(not ui.is_ghost_enabled(), "MainUi ghost toggle OFF should propagate to SimulationController")
	ui.set_ghost_enabled(true)
	_assert_true(ui.is_ghost_enabled(), "MainUi ghost toggle ON should propagate to SimulationController")
	scene_root.remove_child(ui)
	ui.free()
	if FileAccess.file_exists(tmp_save):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_save))
