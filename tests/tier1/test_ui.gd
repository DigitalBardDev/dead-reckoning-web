extends RefCounted

const MainUiScene = preload("res://scenes/ui/main_ui.tscn")
const StarterTemplate = preload("res://core/sim/starter_template.gd")
const SimState = preload("res://core/sim/simulation_state.gd")
const Scoring = preload("res://core/sim/scoring.gd")
const WebBridgeScript = preload("res://core/sim/web_bridge.gd")

var _failures: Array[String] = []
var _tests_run: int = 0


func run_all(tree_root: Window = null) -> Dictionary:
	_failures.clear()
	_tests_run = 0

	_run_test("main_scene_configured", _test_main_scene_configured)
	_run_test("starter_template_lands_level_1", _test_starter_template_lands_level_1)
	_run_test("web_bridge_qa_contract_and_negative_paths", _test_web_bridge_qa_contract_and_negative_paths)
	_run_test("main_ui_mounts_and_wires_qa_bridge", func(): _test_main_ui_mounts_and_wires_qa_bridge(tree_root))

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


func _test_starter_template_lands_level_1() -> void:
	# Arrange
	var runner = SimState.new()
	var start_res: Dictionary = runner.start("calibration", 1001, StarterTemplate.LEVEL_1_STARTER)
	_assert_true(start_res["ok"], "Level 1 starter template must compile and start cleanly")

	# Act
	for _t in range(4000):
		if runner.status != Scoring.STATUS_RUNNING:
			break
		runner.step_with_script()
	var summary: Dictionary = runner.get_summary()

	# Assert
	_assert_eq(summary["status"], Scoring.STATUS_LANDED, "Starter template must LAND on Level 1")
	_assert_true(float(summary["hull_damage"]) == 0.0, "Starter template should achieve a clean 0% damage landing")
	_assert_true(int(summary["score"]) >= 600, "Starter template should achieve a solid score (>= 600)")
	_assert_true(runner.vm.get_fault_log().is_empty(), "Starter template must run with zero VM faults")


func _test_web_bridge_qa_contract_and_negative_paths() -> void:
	# Arrange
	var bridge = WebBridgeScript.new()

	# Act & Assert: unconfigured negative paths fail loudly
	_assert_true(not bridge.qa_is_ready(), "Bridge must report not ready before set_ready(true)")
	var bad_load: Dictionary = bridge.qa_load_script("fn on_tick() {}")
	_assert_true(not bad_load["ok"], "Unconfigured load_script must return ok=false")
	var bad_start: Dictionary = bridge.qa_start_run("calibration", 1, "autopilot")
	_assert_true(not bad_start["ok"], "Unconfigured start_run must return ok=false")

	# Configured happy path
	bridge.configure_qa_handlers(
		func(src: String) -> Dictionary: return {"ok": not src.is_empty(), "errors": []},
		func(lvl: String, s: int, m: String) -> Dictionary: return {"ok": true, "level_id": lvl, "seed": s, "mode": m},
		func() -> Dictionary: return {"status": "LANDED", "score": 912, "seed": 42}
	)
	bridge.set_ready(true)

	_assert_true(bridge.qa_is_ready(), "Bridge must report ready after set_ready(true)")
	_assert_true(bridge.qa_load_script("fn on_tick() {}")["ok"], "Configured load_script must return ok=true")
	_assert_true(bridge.qa_start_run("calibration", 42, "autopilot")["ok"], "Configured start_run must return ok=true")
	var parsed: Variant = JSON.parse_string(bridge.qa_get_result_json())
	_assert_true(parsed is Dictionary, "qa_get_result_json must return valid JSON object")
	if parsed is Dictionary:
		_assert_eq(parsed["status"], "LANDED", "Parsed QA JSON status")
		_assert_eq(int(parsed["score"]), 912, "Parsed QA JSON score")


func _test_main_ui_mounts_and_wires_qa_bridge(tree_root: Window) -> void:
	# Arrange & Act
	var ui: Control = MainUiScene.instantiate()
	_assert_true(ui != null, "MainUi scene must instantiate")
	if ui == null:
		return

	if tree_root != null:
		tree_root.add_child(ui)

	var bridge = ui.get_web_bridge()

	# Assert
	_assert_true(bridge.qa_is_ready(), "Mounted MainUi must mark QA bridge ready")
	_assert_true(ui.get_code_text().contains("fn on_tick()"), "MainUi must preload Level 1 starter template")

	# Test QA load_script valid and invalid paths
	var valid_res: Dictionary = bridge.qa_load_script(StarterTemplate.LEVEL_1_STARTER)
	_assert_true(valid_res["ok"], "QA load_script should accept starter template")

	var invalid_res: Dictionary = bridge.qa_load_script("fn on_tick() {\n\tlet bad = +\n}")
	_assert_true(not invalid_res["ok"], "QA load_script must reject invalid syntax")
	_assert_true(invalid_res["errors"].size() >= 1, "QA load_script must report syntax error")

	# Reload valid script and test QA start_run + get_result JSON
	bridge.qa_load_script(StarterTemplate.LEVEL_1_STARTER)
	var bad_lvl_res: Dictionary = bridge.qa_start_run("nonexistent_level", 1, "autopilot")
	_assert_true(not bad_lvl_res["ok"], "QA start_run must reject unknown level_id")

	var start_res: Dictionary = bridge.qa_start_run("calibration", 1001, "autopilot")
	_assert_true(start_res["ok"], "QA start_run must start valid calibration run")

	var json_str: String = bridge.qa_get_result_json()
	var parsed: Variant = JSON.parse_string(json_str)
	_assert_true(parsed is Dictionary, "MainUi QA get_result must produce valid JSON")
	if parsed is Dictionary:
		_assert_eq(parsed["ready"], true, "QA result JSON ready flag")
		_assert_eq(parsed["level_id"], "calibration", "QA result JSON level_id")
		_assert_eq(int(parsed["seed"]), 1001, "QA result JSON seed")
		_assert_true(parsed.has("score_breakdown"), "QA result JSON must include score_breakdown")

	# Teardown cleanly with zero leaks
	if tree_root != null:
		tree_root.remove_child(ui)
	ui.free()
