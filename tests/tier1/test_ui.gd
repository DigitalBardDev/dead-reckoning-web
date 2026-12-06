extends RefCounted

const MainUiScene = preload("res://scenes/ui/main_ui.tscn")
const StarterTemplate = preload("res://core/sim/starter_template.gd")
const LevelDefinitions = preload("res://core/sim/level_definitions.gd")
const SimState = preload("res://core/sim/simulation_state.gd")
const Scoring = preload("res://core/sim/scoring.gd")
const ScoreVerifier = preload("res://core/sim/score_verifier.gd")
const WebBridgeScript = preload("res://core/sim/web_bridge.gd")
const GameCameraScript = preload("res://scenes/ui/game_camera.gd")
const LevelBaseScript = preload("res://scenes/levels/level_base.gd")

var _failures: Array[String] = []
var _tests_run: int = 0


func run_all(tree_root: Window = null) -> Dictionary:
	_failures.clear()
	_tests_run = 0

	_run_test("main_scene_configured", _test_main_scene_configured)
	_run_test("starter_templates_land_all_levels_verified", _test_starter_templates_land_all_levels_verified)
	_run_test("level_3_starter_clears_both_gate_and_spire_verified", _test_level_3_starter_clears_both_gate_and_spire_verified)
	_run_test("camera_full_level_framing_editor_open_and_closed", func(): _test_camera_full_level_framing_editor_open_and_closed(tree_root))
	_run_test("offscreen_pad_arrow_visibility_and_clamping", _test_offscreen_pad_arrow_visibility_and_clamping)
	_run_test("debug_terminal_preserves_early_flight_logs", func(): _test_debug_terminal_preserves_early_flight_logs(tree_root))
	_run_test("web_bridge_qa_contract_and_negative_paths", _test_web_bridge_qa_contract_and_negative_paths)
	_run_test("main_ui_mounts_wires_qa_bridge_and_verifies_run", func(): _test_main_ui_mounts_wires_qa_bridge_and_verifies_run(tree_root))

	return {
		"tests_run": _tests_run,
		"failures": _failures.duplicate(),
	}


func _run_test(name: String, fn_ref: Callable) -> void:
	_tests_run += 1
	var before: int = _failures.size()
	fn_ref.call()
	if _failures.size() == before:
		print("[TIER1][UI] PASS: %s" % name)


func _assert_true(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)


func _assert_eq(actual: Variant, expected: Variant, msg: String) -> void:
	if actual != expected:
		_failures.append("%s: expected '%s', got '%s'" % [msg, str(expected), str(actual)])


func _test_main_scene_configured() -> void:
	# Arrange & Act
	var main_scene: String = ProjectSettings.get_setting("application/run/main_scene", "")

	# Assert
	_assert_eq(main_scene, "res://scenes/ui/main_ui.tscn", "application/run/main_scene must point to main_ui.tscn")


func _test_starter_templates_land_all_levels_verified() -> void:
	for level_id in LevelDefinitions.get_all_level_ids():
		# Arrange
		var default_seed: int = LevelDefinitions.get_default_seed(level_id)
		var tmpl: String = StarterTemplate.get_template_for_level(level_id)
		var runner = SimState.new()
		var start_res: Dictionary = runner.start(level_id, default_seed, tmpl)
		_assert_true(start_res["ok"], "%s starter template must compile and start cleanly" % level_id)

		# Act
		for _t in range(LevelDefinitions.MAX_TICKS + 1):
			if runner.status != Scoring.STATUS_RUNNING:
				break
			runner.step_with_script()
		var summary: Dictionary = runner.get_summary()
		var ver: Dictionary = ScoreVerifier.verify_run(runner.build_verification_record())

		# Assert
		_assert_eq(summary["status"], Scoring.STATUS_LANDED, "%s starter template must LAND on default seed %d" % [level_id, default_seed])
		_assert_true(float(summary["hull_damage"]) == 0.0, "%s starter template should achieve clean 0%% damage landing" % level_id)
		_assert_true(int(summary["score"]) >= 400, "%s starter template score >= 400" % level_id)
		_assert_true(runner.vm.get_fault_log().is_empty(), "%s starter template must run with zero VM faults" % level_id)
		if bool(runner.level.get("starts_on_launch_pad", false)):
			_assert_eq(summary["liftoff_state"], Scoring.LIFTOFF_CLEARED, "%s starter must clear liftoff before landing" % level_id)
		_assert_eq(ver["verdict"], ScoreVerifier.RESULT_VERIFIED, "%s starter template run must verify as VERIFIED" % level_id)


func _test_level_3_starter_clears_both_gate_and_spire_verified() -> void:
	# Arrange: Find one gate seed and one spire seed on Level 3
	var gate_seed: int = -1
	var spire_seed: int = -1
	for s in range(1, 50):
		var lvl: Dictionary = LevelDefinitions.get_level("takeoff_obstacle", s)
		var kind: String = str(lvl["obstacle_meta"]["kind"])
		if kind == "gate" and gate_seed < 0:
			gate_seed = s
		elif kind == "spire" and spire_seed < 0:
			spire_seed = s
		if gate_seed > 0 and spire_seed > 0:
			break
	_assert_true(gate_seed > 0 and spire_seed > 0, "Must find both gate and spire Level 3 seeds")

	for pair in [["gate", gate_seed], ["spire", spire_seed]]:
		var label: String = pair[0]
		var seed_val: int = pair[1]
		var runner = SimState.new()
		_assert_true(runner.start("takeoff_obstacle", seed_val, StarterTemplate.LEVEL_3_STARTER)["ok"], "L3 starter (%s) compiles" % label)
		for _t in range(LevelDefinitions.MAX_TICKS + 1):
			if runner.status != Scoring.STATUS_RUNNING:
				break
			runner.step_with_script()
		var summary: Dictionary = runner.get_summary()
		var ver: Dictionary = ScoreVerifier.verify_run(runner.build_verification_record())
		_assert_eq(summary["status"], Scoring.STATUS_LANDED, "LEVEL_3_STARTER must LAND on %s seed %d" % [label, seed_val])
		_assert_eq(summary["liftoff_state"], Scoring.LIFTOFF_CLEARED, "LEVEL_3_STARTER must clear liftoff on %s seed %d" % [label, seed_val])
		_assert_true(float(summary["hull_damage"]) == 0.0, "LEVEL_3_STARTER must clear %s obstacle with 0%% damage" % label)
		_assert_eq(ver["verdict"], ScoreVerifier.RESULT_VERIFIED, "LEVEL_3_STARTER %s run must be VERIFIED" % label)


func _test_camera_full_level_framing_editor_open_and_closed(tree_root: Window) -> void:
	# Arrange
	var ui: Control = MainUiScene.instantiate()
	_assert_true(ui != null, "MainUi must instantiate for camera framing test")
	if ui == null:
		return
	if tree_root != null:
		tree_root.add_child(ui)

	var ctrl: Node2D = ui.get_simulation_controller()
	var cam: Camera2D = ui.get_camera()

	# Act & Assert across Levels 1, 2, 3 with editor open vs closed
	for editor_open in [true, false]:
		ui.set_editor_open(editor_open)
		var vp_size: Vector2 = ui.get_unobstructed_viewport_size()
		if editor_open:
			_assert_true(vp_size.x < 1000.0, "Open editor must reduce unobstructed viewport width")
		else:
			_assert_true(vp_size.x >= 1000.0, "Closed editor must expand unobstructed viewport width")

		for level_id in LevelDefinitions.get_all_level_ids():
			var default_seed: int = LevelDefinitions.get_default_seed(level_id)
			ctrl.preview_level(level_id, default_seed, "autopilot")
			ui.reframe_level_for_viewport(vp_size)

			var cfg: Dictionary = ctrl.get_level_config()
			var visible_rect: Rect2 = GameCameraScript.compute_visible_world_rect(cam.global_position, cam.zoom.x, vp_size)
			var spawn_g: Vector2 = SimState.aero_to_godot_pos(cfg["spawn_pos"])
			var pad_g: Vector2 = SimState.aero_to_godot_pos(Vector2(float(cfg["pad_x"]), float(cfg["pad_y"])))

			_assert_true(
				visible_rect.has_point(spawn_g),
				"%s (editor_open=%s): craft spawn must be visible inside unobstructed viewport" % [level_id, str(editor_open)]
			)
			_assert_true(
				visible_rect.has_point(pad_g),
				"%s (editor_open=%s): target landing pad must be visible inside unobstructed viewport" % [level_id, str(editor_open)]
			)
			if bool(cfg["starts_on_launch_pad"]):
				var lp_g: Vector2 = SimState.aero_to_godot_pos(Vector2(float(cfg["launch_pad_x"]), float(cfg["launch_pad_y"])))
				_assert_true(
					visible_rect.has_point(lp_g),
					"%s (editor_open=%s): launch pad must be visible on start" % [level_id, str(editor_open)]
				)
			for obs in cfg["obstacles"]:
				var obs_g: Vector2 = SimState.aero_to_godot_pos(Vector2(float(obs["center_x"]), float(obs["center_y"])))
				_assert_true(
					visible_rect.has_point(obs_g),
					"%s (editor_open=%s): obstacle must be visible on start" % [level_id, str(editor_open)]
				)
			# Pad is on-screen during full-level framing, so off-screen pad arrow must be hidden
			_assert_true(
				not bool(ui.get_pad_indicator_state()["visible"]),
				"%s (editor_open=%s): pad arrow must hide when pad is on-screen" % [level_id, str(editor_open)]
			)

	if tree_root != null:
		tree_root.remove_child(ui)
	ui.free()


func _test_offscreen_pad_arrow_visibility_and_clamping() -> void:
	# Arrange: Unobstructed viewport 700x600, camera zoomed on craft at (-450, -50), pad far right at (+450, -50)
	var vp := Vector2(700.0, 600.0)
	var pad_pos := Vector2(450.0, -50.0)

	# Act 1: Pad is off-screen to the right
	var off_right: Dictionary = GameCameraScript.compute_offscreen_pad_indicator(Vector2(-450.0, -50.0), 1.2, vp, pad_pos)
	# Act 2: Pad is off-screen to the upper-left
	var off_ul: Dictionary = GameCameraScript.compute_offscreen_pad_indicator(Vector2(1000.0, 500.0), 1.2, vp, pad_pos)
	# Act 3: Camera centers near pad -> pad is on-screen
	var on_screen: Dictionary = GameCameraScript.compute_offscreen_pad_indicator(Vector2(420.0, -60.0), 1.2, vp, pad_pos)

	# Assert
	_assert_true(off_right["visible"], "Arrow must be visible when landing pad is off-screen to the right")
	var pos_r: Vector2 = off_right["position"]
	_assert_true(pos_r.x >= 20.0 and pos_r.x <= vp.x - 20.0 and pos_r.y >= 20.0 and pos_r.y <= vp.y - 20.0, "Arrow must clamp inside unobstructed viewport")
	_assert_true(pos_r.x > vp.x * 0.8, "Rightward off-screen arrow must sit near right viewport edge")
	_assert_true(absf(float(off_right["rotation"])) < 0.05, "Rightward arrow must point right (~0 rad)")

	_assert_true(off_ul["visible"], "Arrow must be visible when pad is off-screen upper-left")
	var pos_ul: Vector2 = off_ul["position"]
	_assert_true(pos_ul.x >= 20.0 and pos_ul.x <= vp.x - 20.0 and pos_ul.y >= 20.0 and pos_ul.y <= vp.y - 20.0, "Upper-left arrow must clamp inside viewport")

	_assert_true(not on_screen["visible"], "Arrow must be hidden when landing pad is visible on-screen")


func _test_debug_terminal_preserves_early_flight_logs(tree_root: Window) -> void:
	# Arrange: Script emits 1 debug() entry every tick for 200 ticks (exceeding the legacy 64-line cap)
	var ui: Control = MainUiScene.instantiate()
	_assert_true(ui != null, "MainUi must instantiate for debug log retention test")
	if ui == null:
		return
	if tree_root != null:
		tree_root.add_child(ui)

	var debug_script: String = """
fn on_tick() {
	debug("flight_tick", tick)
	let hover_up = (-gravity * mass) / max_thrust_up
	set_thrust(hover_up, 0.0, 0.0, 0.0, 0.0)
}
"""
	var bridge = ui.get_web_bridge()
	var ctrl: Node2D = ui.get_simulation_controller()
	_assert_true(bridge.qa_load_script(debug_script)["ok"], "Debug retention script should compile")
	_assert_true(bridge.qa_start_run("calibration", 1001, "autopilot")["ok"], "Debug retention run should start")

	# Act: Step 200 ticks
	for _t in range(200):
		if not ctrl.is_running():
			break
		ctrl.step_one_tick()

	var lines: Array[String] = ui.get_console_lines()
	var joined: String = "\n".join(lines)

	# Assert: Early-flight debug output from tick 0 AND tick 199 are both retained in the expanded buffer
	_assert_true(lines.size() >= 200, "Expanded debug console must retain >= 200 lines (got %d)" % lines.size())
	_assert_true(joined.contains("[DBG T0 "), "Early-flight tick 0 debug() output must be preserved")
	_assert_true(joined.contains("[DBG T199 "), "Late-flight tick 199 debug() output must be present")
	_assert_true(ui.CONSOLE_RING_CAPACITY >= 512, "Console buffer capacity must be expanded well past 64")

	if tree_root != null:
		tree_root.remove_child(ui)
	ui.free()


func _test_web_bridge_qa_contract_and_negative_paths() -> void:
	# Arrange
	var bridge = WebBridgeScript.new()

	# Act & Assert: unconfigured negative paths fail loudly
	_assert_true(not bridge.qa_is_ready(), "Bridge must report not ready before set_ready(true)")
	_assert_true(not bridge.qa_load_script("fn on_tick() {}")["ok"], "Unconfigured load_script must fail")
	_assert_true(not bridge.qa_start_run("calibration", 1, "autopilot")["ok"], "Unconfigured start_run must fail")
	_assert_eq(bridge.qa_verify_score()["verdict"], ScoreVerifier.RESULT_MISMATCH, "Unconfigured verify_score must return MISMATCH")

	# Configured happy path
	bridge.configure_qa_handlers(
		func(src: String) -> Dictionary: return {"ok": not src.is_empty(), "errors": []},
		func(lvl: String, s: int, m: String) -> Dictionary: return {"ok": true, "level_id": lvl, "seed": s, "mode": m},
		func() -> Dictionary: return {"status": "LANDED", "score": 912, "seed": 42},
		func() -> Dictionary: return {"verdict": "VERIFIED", "verified": true, "reasons": []}
	)
	bridge.set_ready(true)

	_assert_true(bridge.qa_is_ready(), "Bridge must report ready after set_ready(true)")
	_assert_true(bridge.qa_load_script("fn on_tick() {}")["ok"], "Configured load_script must succeed")
	_assert_true(bridge.qa_start_run("calibration", 42, "autopilot")["ok"], "Configured start_run must succeed")
	_assert_eq(bridge.qa_verify_score()["verdict"], ScoreVerifier.RESULT_VERIFIED, "Configured verify_score must return VERIFIED")
	var parsed: Variant = JSON.parse_string(bridge.qa_get_result_json())
	_assert_true(parsed is Dictionary, "qa_get_result_json must return valid JSON object")
	if parsed is Dictionary:
		_assert_eq(parsed["status"], "LANDED", "Parsed QA JSON status")
		_assert_eq(int(parsed["score"]), 912, "Parsed QA JSON score")


func _test_main_ui_mounts_wires_qa_bridge_and_verifies_run(tree_root: Window) -> void:
	# Arrange & Act
	var ui: Control = MainUiScene.instantiate()
	_assert_true(ui != null, "MainUi scene must instantiate")
	if ui == null:
		return

	if tree_root != null:
		tree_root.add_child(ui)

	var bridge = ui.get_web_bridge()
	var ctrl: Node2D = ui.get_simulation_controller()

	# Assert initial UI + QA readiness
	_assert_true(bridge.qa_is_ready(), "Mounted MainUi must mark QA bridge ready")
	_assert_true(ui.get_code_text().contains("fn on_tick()"), "MainUi must preload starter template")

	# Test QA load_script invalid & valid paths
	var invalid_res: Dictionary = bridge.qa_load_script("fn on_tick() {\n\tlet bad = +\n}")
	_assert_true(not invalid_res["ok"], "QA load_script must reject invalid syntax")
	_assert_true(invalid_res["errors"].size() >= 1, "QA load_script must report syntax error")

	var valid_res: Dictionary = bridge.qa_load_script(StarterTemplate.LEVEL_3_STARTER)
	_assert_true(valid_res["ok"], "QA load_script should accept Level 3 starter template")

	var bad_lvl_res: Dictionary = bridge.qa_start_run("nonexistent_level", 1, "autopilot")
	_assert_true(not bad_lvl_res["ok"], "QA start_run must reject unknown level_id")

	# Start and step a real Level 3 run via SimulationController to completion and verify score
	var start_res: Dictionary = bridge.qa_start_run("takeoff_obstacle", 3037, "autopilot")
	_assert_true(start_res["ok"], "QA start_run must start Level 3 run")
	_assert_eq(ctrl.get_liftoff_state(), Scoring.LIFTOFF_ON_LAUNCH_PAD, "Level 3 run starts on launch pad")

	for _t in range(LevelDefinitions.MAX_TICKS + 1):
		if not ctrl.is_running():
			break
		ctrl.step_one_tick()

	var parsed: Variant = JSON.parse_string(bridge.qa_get_result_json())
	var verify_res: Dictionary = bridge.qa_verify_score()

	_assert_true(parsed is Dictionary, "MainUi QA get_result must produce valid JSON")
	if parsed is Dictionary:
		_assert_eq(parsed["ready"], true, "QA result JSON ready flag")
		_assert_eq(parsed["level_id"], "takeoff_obstacle", "QA result JSON level_id")
		_assert_eq(int(parsed["seed"]), 3037, "QA result JSON seed")
		_assert_eq(parsed["status"], Scoring.STATUS_LANDED, "Level 3 UI autopilot run must LAND")
		_assert_eq(parsed["liftoff_state"], Scoring.LIFTOFF_CLEARED, "Level 3 UI run must clear liftoff")
		_assert_true(parsed.has("score_breakdown"), "QA result JSON must include score_breakdown")
		_assert_eq(str(parsed.get("verification", {}).get("verdict", "")), ScoreVerifier.RESULT_VERIFIED, "Embedded verification verdict must be VERIFIED")

	_assert_eq(verify_res["verdict"], ScoreVerifier.RESULT_VERIFIED, "QA verify_score() must return VERIFIED")

	# Teardown cleanly with zero leaks
	if tree_root != null:
		tree_root.remove_child(ui)
	ui.free()
