extends RefCounted

const MainUiScene = preload("res://scenes/ui/main_ui.tscn")
const StarterTemplate = preload("res://core/sim/starter_template.gd")
const LevelDefinitions = preload("res://core/sim/level_definitions.gd")
const SimState = preload("res://core/sim/simulation_state.gd")
const Scoring = preload("res://core/sim/scoring.gd")
const ScoreVerifier = preload("res://core/sim/score_verifier.gd")
const WebBridgeScript = preload("res://core/sim/web_bridge.gd")

var _failures: Array[String] = []
var _tests_run: int = 0


func run_all(tree_root: Window = null) -> Dictionary:
	_failures.clear()
	_tests_run = 0

	_run_test("main_scene_configured", _test_main_scene_configured)
	_run_test("starter_templates_land_all_3_levels_verified", _test_starter_templates_land_all_3_levels_verified)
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


func _test_starter_templates_land_all_3_levels_verified() -> void:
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
		if level_id == "takeoff_obstacle":
			_assert_eq(summary["liftoff_state"], Scoring.LIFTOFF_CLEARED, "Level 3 starter must clear liftoff before landing")
		_assert_eq(ver["verdict"], ScoreVerifier.RESULT_VERIFIED, "%s starter template run must verify as VERIFIED" % level_id)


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
