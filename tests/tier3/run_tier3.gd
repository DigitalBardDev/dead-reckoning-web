extends SceneTree

const TestLevel4Determinism = preload("res://tests/tier3/test_level4_determinism.gd")
const TestScriptSandboxing = preload("res://tests/tier3/test_script_sandboxing_and_custom_autopilot.gd")

var _failures: Array[String] = []
var _total_tests: int = 0
var _ran: bool = false


func _process(_delta: float) -> bool:
	if _ran:
		return true
	_ran = true
	_run_all()
	if _total_tests == 0:
		_failures.append("No Tier 3 tests were executed.")
	if _failures.is_empty():
		print("[TIER3] PASS: All %d Tier 3 checks passed." % _total_tests)
		quit(0)
	else:
		for msg in _failures:
			push_error("[TIER3] FAIL: " + msg)
			printerr("[TIER3] FAIL: " + msg)
		printerr("[TIER3] %d check(s) failed out of %d test(s)." % [_failures.size(), _total_tests])
		quit(1)
	return true


func _run_all() -> void:
	var l4_suite = TestLevel4Determinism.new()
	var l4_res: Dictionary = l4_suite.run_all()
	var l4_count: int = int(l4_res["tests_run"])
	_total_tests += l4_count
	print("[TIER3] Level 4 determinism suite executed %d test(s)." % l4_count)
	for err in l4_res["failures"]:
		_failures.append("[L4_DET] " + str(err))

	var script_suite = TestScriptSandboxing.new()
	var script_res: Dictionary = script_suite.run_all(root)
	var script_count: int = int(script_res["tests_run"])
	_total_tests += script_count
	print("[TIER3] Script sandboxing & custom autopilot suite executed %d test(s)." % script_count)
	for err in script_res["failures"]:
		_failures.append("[SCRIPT] " + str(err))
