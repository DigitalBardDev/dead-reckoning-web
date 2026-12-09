extends SceneTree

const TestVm = preload("res://tests/tier1/test_vm.gd")
const TestSim = preload("res://tests/tier1/test_sim.gd")
const TestUi = preload("res://tests/tier1/test_ui.gd")
const TestSaveV2 = preload("res://tests/tier1/test_save_v2.gd")
const TestCapabilityGating = preload("res://tests/tier1/test_capability_gating.gd")
const TestProgressionEconomy = preload("res://tests/tier1/test_progression_economy.gd")
const TestCampaignV2Hazards = preload("res://tests/tier1/test_campaign_v2_hazards.gd")
const TestReplayGhost = preload("res://tests/tier1/test_replay_ghost.gd")
const TestSupabaseLeaderboard = preload("res://tests/tier1/test_supabase_leaderboard.gd")
const TestV2LiveWiring = preload("res://tests/tier1/test_v2_live_wiring.gd")

var _failures: Array[String] = []
var _ran: bool = false


func _process(_delta: float) -> bool:
	if _ran:
		return true
	_ran = true
	_run_all()
	if _failures.is_empty():
		print("[TIER1] PASS: All Tier 1 checks passed.")
		quit(0)
	else:
		for msg in _failures:
			push_error("[TIER1] FAIL: " + msg)
			printerr("[TIER1] FAIL: " + msg)
		printerr("[TIER1] %d check(s) failed." % _failures.size())
		quit(1)
	return true


func _run_all() -> void:
	_test_renderer_configuration()
	_test_physics_configuration()
	_test_input_actions()

	var vm_suite = TestVm.new()
	var vm_res: Dictionary = vm_suite.run_all()
	print("[TIER1] VM suite executed %d test(s)." % int(vm_res["tests_run"]))
	for err in vm_res["failures"]:
		_failures.append("[VM] " + str(err))

	var sim_suite = TestSim.new()
	var sim_res: Dictionary = sim_suite.run_all()
	print("[TIER1] Sim suite executed %d test(s)." % int(sim_res["tests_run"]))
	for err in sim_res["failures"]:
		_failures.append("[SIM] " + str(err))

	var ui_suite = TestUi.new()
	var ui_res: Dictionary = ui_suite.run_all(root)
	print("[TIER1] UI suite executed %d test(s)." % int(ui_res["tests_run"]))
	for err in ui_res["failures"]:
		_failures.append("[UI] " + str(err))

	var save_v2_suite = TestSaveV2.new()
	var save_v2_res: Dictionary = save_v2_suite.run_all()
	print("[TIER1] Save v2 suite executed %d test(s)." % int(save_v2_res["tests_run"]))
	for err in save_v2_res["failures"]:
		_failures.append("[SAVE_V2] " + str(err))

	var cap_gate_suite = TestCapabilityGating.new()
	var cap_gate_res: Dictionary = cap_gate_suite.run_all()
	print("[TIER1] Capability gating suite executed %d test(s)." % int(cap_gate_res["tests_run"]))
	for err in cap_gate_res["failures"]:
		_failures.append("[CAP_GATE] " + str(err))

	var econ_suite = TestProgressionEconomy.new()
	var econ_res: Dictionary = econ_suite.run_all()
	print("[TIER1] Progression economy suite executed %d test(s)." % int(econ_res["tests_run"]))
	for err in econ_res["failures"]:
		_failures.append("[ECON] " + str(err))

	var v2_lvl_suite = TestCampaignV2Hazards.new()
	var v2_lvl_res: Dictionary = v2_lvl_suite.run_all()
	print("[TIER1] v2 campaign & hazards suite executed %d test(s)." % int(v2_lvl_res["tests_run"]))
	for err in v2_lvl_res["failures"]:
		_failures.append("[V2_LVL] " + str(err))

	var ghost_suite = TestReplayGhost.new()
	var ghost_res: Dictionary = ghost_suite.run_all(root)
	print("[TIER1] Replay ghost suite executed %d test(s)." % int(ghost_res["tests_run"]))
	for err in ghost_res["failures"]:
		_failures.append("[GHOST] " + str(err))

	var supa_suite = TestSupabaseLeaderboard.new()
	var supa_res: Dictionary = supa_suite.run_all()
	print("[TIER1] Supabase leaderboard suite executed %d test(s)." % int(supa_res["tests_run"]))
	for err in supa_res["failures"]:
		_failures.append("[SUPA] " + str(err))

	var v2_live_suite = TestV2LiveWiring.new()
	var v2_live_res: Dictionary = v2_live_suite.run_all(root)
	print("[TIER1] v2 live wiring suite executed %d test(s)." % int(v2_live_res["tests_run"]))
	for err in v2_live_res["failures"]:
		_failures.append("[V2_LIVE] " + str(err))


func _assert_eq(actual: Variant, expected: Variant, label: String) -> void:
	if actual != expected:
		_failures.append("%s: expected '%s', got '%s'" % [label, str(expected), str(actual)])


func _assert_true(condition: bool, label: String) -> void:
	if not condition:
		_failures.append(label)


func _test_renderer_configuration() -> void:
	# Arrange & Act
	var rendering_method: String = ProjectSettings.get_setting("rendering/renderer/rendering_method", "")
	var mobile_method: String = ProjectSettings.get_setting("rendering/renderer/rendering_method.mobile", "")

	# Assert
	_assert_eq(rendering_method, "gl_compatibility", "rendering_method must be gl_compatibility")
	_assert_eq(mobile_method, "gl_compatibility", "rendering_method.mobile must be gl_compatibility")


func _test_physics_configuration() -> void:
	# Arrange & Act
	var ticks_per_sec: int = ProjectSettings.get_setting("physics/common/physics_ticks_per_second", 0)
	var interpolation: bool = ProjectSettings.get_setting("physics/common/physics_interpolation", false)

	# Assert
	_assert_eq(ticks_per_sec, 60, "physics_ticks_per_second must be 60")
	_assert_true(interpolation, "physics/common/physics_interpolation must be enabled")


func _test_input_actions() -> void:
	# Arrange
	var expected_actions: Dictionary = {
		"thrust_up": [KEY_W, KEY_UP],
		"thrust_down": [KEY_S, KEY_DOWN],
		"thrust_left": [KEY_A, KEY_LEFT],
		"thrust_right": [KEY_D, KEY_RIGHT],
		"rot_ccw": [KEY_Q],
		"rot_cw": [KEY_E],
		"fine_thrust": [KEY_SHIFT],
		"restart_run": [KEY_R],
	}

	# Act & Assert
	for action_name in expected_actions:
		_assert_true(InputMap.has_action(action_name), "InputMap missing action '%s'" % action_name)
		if not InputMap.has_action(action_name):
			continue
		var bound_keys: Array[int] = []
		for ev in InputMap.action_get_events(action_name):
			if ev is InputEventKey:
				var key_ev: InputEventKey = ev
				var code: int = key_ev.physical_keycode if key_ev.physical_keycode != KEY_NONE else key_ev.keycode
				bound_keys.append(code)
		for expected_key in expected_actions[action_name]:
			_assert_true(
				expected_key in bound_keys,
				"Action '%s' missing key binding %d" % [action_name, expected_key]
			)
