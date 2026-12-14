extends RefCounted

const CapabilityCatalog = preload("res://core/progression/capability_catalog.gd")
const LevelDefinitions = preload("res://core/sim/level_definitions.gd")
const LeaderboardVerifier = preload("res://core/network/leaderboard_verifier.gd")
const ScoreVerifier = preload("res://core/sim/score_verifier.gd")
const Scoring = preload("res://core/sim/scoring.gd")
const SimState = preload("res://core/sim/simulation_state.gd")
const SupabaseConfig = preload("res://core/network/supabase_config.gd")
const SupabaseLeaderboardClient = preload("res://core/network/supabase_leaderboard_client.gd")
const SupabaseTransport = preload("res://core/network/supabase_transport.gd")
const MainUiScene = preload("res://scenes/ui/main_ui.tscn")
const MainUiScript = preload("res://scenes/ui/main_ui.gd")
const GravityFieldOverlayScript = preload("res://scenes/ui/gravity_field_overlay.gd")
const ReplayGhost = preload("res://core/sim/replay_ghost.gd")
const ProgressionEconomy = preload("res://core/progression/progression_economy.gd")
const PersonalBests = preload("res://core/sim/personal_bests.gd")
const StarterTemplate = preload("res://core/sim/starter_template.gd")

var _failures: Array[String] = []
var _tests_run: int = 0


func run_all(tree_root: Window = null) -> Dictionary:
	_failures.clear()
	_tests_run = 0

	if tree_root != null:
		_run_test("main_ui_starts_on_e01_and_loads_all_25_v2_levels_deterministically", func(): _test_main_ui_starts_on_e01_and_loads_all_25_v2_levels_deterministically(tree_root))
		_run_test("live_e01_base_starter_settles_medals_credits_and_pb_ghost", func(): _test_live_e01_base_starter_settles_medals_credits_and_pb_ghost(tree_root))
		_run_test("live_upgrades_save_json_and_supabase_leaderboard_wiring", func(): _test_live_upgrades_save_json_and_supabase_leaderboard_wiring(tree_root))
		_run_test("manual_ghost_after_v1_migration_modal_fit_and_thruster_independence", func(): _test_manual_ghost_after_v1_migration_modal_fit_and_thruster_independence(tree_root))
		_run_test("down_thruster_shift_launch_and_live_gravity_indicators", func(): _test_down_thruster_shift_launch_and_live_gravity_indicators(tree_root))
		_run_test("all_sensors_unlocked_and_autopilot_main_thruster_replays_and_back_to_back", func(): _test_all_sensors_unlocked_and_autopilot_main_thruster_replays_and_back_to_back(tree_root))
		_run_test("decoupled_playback_controls_directional_camera_and_qa_mask_gating", func(): _test_decoupled_playback_controls_directional_camera_and_qa_mask_gating(tree_root))
		_run_test("sandbox_lockdown_modal_exclusivity_hud_and_focus", func(): _test_sandbox_lockdown_modal_exclusivity_hud_and_focus(tree_root))
		_run_test("custom_script_preserved_across_level_switches_and_sandbox", func(): _test_custom_script_preserved_across_level_switches_and_sandbox(tree_root))

	return {
		"tests_run": _tests_run,
		"failures": _failures.duplicate(),
	}


func _run_test(name: String, fn: Callable) -> void:
	_tests_run += 1
	var before: int = _failures.size()
	fn.call()
	if _failures.size() == before:
		print("[TIER1][V2_LIVE] PASS: " + name)
	else:
		printerr("[TIER1][V2_LIVE] FAIL: " + name)


func _assert_true(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)


func _assert_eq(actual: Variant, expected: Variant, msg: String) -> void:
	if actual != expected:
		_failures.append("%s: expected '%s', got '%s'" % [msg, str(expected), str(actual)])


func _cleanup_paths(paths: Array) -> void:
	for p in paths:
		var path_str: String = str(p)
		if FileAccess.file_exists(path_str):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path_str))


func _test_main_ui_starts_on_e01_and_loads_all_25_v2_levels_deterministically(tree_root: Window) -> void:
	# Arrange: Mount MainUi with isolated save files
	var tag: String = "v2_live_25_%d" % Time.get_ticks_usec()
	var pb_path: String = "user://%s_pb.json" % tag
	var save_path: String = "user://%s_save.json" % tag
	var v1_path: String = "user://%s_v1.json" % tag
	_cleanup_paths([pb_path, pb_path + ".save_v2.json", save_path, v1_path])

	var ui: Control = MainUiScene.instantiate()
	tree_root.add_child(ui)
	ui.set_personal_bests_path(pb_path)
	ui.set_save_v2_path(save_path, v1_path)

	# Assert initial start is E01 with starter capability mask and production progression locks active
	_assert_eq(ui.get_current_level_id(), "E01", "Live game must start on v2 campaign level E01")
	_assert_eq(ui.get_save_manager_v2().get_capability_mask(), CapabilityCatalog.DEFAULT_MASK, "Fresh save starts with DEFAULT_MASK")
	_assert_true(not MainUiScript.UNLOCK_ALL_LEVELS_FOR_TESTING, "UNLOCK_ALL_LEVELS_FOR_TESTING must default to false")
	_assert_true(not MainUiScript.UNLOCK_ALL_SENSORS_FOR_TESTING, "UNLOCK_ALL_SENSORS_FOR_TESTING must default to false")
	_assert_true(not ui.select_v2_level("EX05"), "Locked level EX05 must be rejected before unlocking")
	_assert_true(not bool(ui.load_receipt_or_seed_text("EX05:505")["ok"]), "Loading receipt/seed for locked level EX05 must be rejected")

	# Toggle hidden in-memory sandbox unlock via Ctrl+Shift+U to test all 25 levels
	var sandbox_ev := InputEventKey.new()
	sandbox_ev.keycode = KEY_U
	sandbox_ev.ctrl_pressed = true
	sandbox_ev.shift_pressed = true
	sandbox_ev.pressed = true
	ui._unhandled_input(sandbox_ev)
	_assert_true(ui.is_sandbox_unlock_active(), "Ctrl+Shift+U must enable in-memory sandbox unlock mode")

	# Act & Assert: Select and load every one of the 25 v2 levels in MainUi and verify deterministic 30-tick replay
	var v2_ids: PackedStringArray = LevelDefinitions.get_v2_level_ids()
	_assert_eq(v2_ids.size(), 25, "v2 campaign must expose 25 levels")

	var ctrl: Node2D = ui.get_simulation_controller()
	for lid in v2_ids:
		_assert_true(ui.select_v2_level(lid), "MainUi must select v2 level %s" % lid)
		var cfg: Dictionary = ctrl.get_level_config()
		_assert_eq(str(cfg.get("level_id", "")), lid, "Active level config must match %s" % lid)

		# Deterministic 30-tick seed/tick parity across two isolated SimState instances (no per-level solver needed)
		var default_seed: int = LevelDefinitions.get_default_seed(lid)
		var s1 = SimState.new()
		var s2 = SimState.new()
		_assert_true(bool(s1.start(lid, default_seed, "")["ok"]), "%s s1 start" % lid)
		_assert_true(bool(s2.start(lid, default_seed, "")["ok"]), "%s s2 start" % lid)
		for _t in range(30):
			var cmd := {"up": 0.4, "left": 0.0, "right": 0.1, "cw": 0.0, "ccw": 0.0}
			if s1.status == Scoring.STATUS_RUNNING:
				s1.step_with_command(cmd)
			if s2.status == Scoring.STATUS_RUNNING:
				s2.step_with_command(cmd)
		_assert_eq(str(s1.get_summary()["run_hash"]), str(s2.get_summary()["run_hash"]), "%s 30-tick deterministic run_hash must match" % lid)

	tree_root.remove_child(ui)
	ui.free()
	_cleanup_paths([pb_path, pb_path + ".save_v2.json", save_path, v1_path])


func _test_live_e01_base_starter_settles_medals_credits_and_pb_ghost(tree_root: Window) -> void:
	# Arrange
	var tag: String = "v2_live_e01_%d" % Time.get_ticks_usec()
	var pb_path: String = "user://%s_pb.json" % tag
	var save_path: String = "user://%s_save.json" % tag
	var v1_path: String = "user://%s_v1.json" % tag
	_cleanup_paths([pb_path, pb_path + ".save_v2.json", save_path, v1_path])

	var ui: Control = MainUiScene.instantiate()
	tree_root.add_child(ui)
	ui.set_personal_bests_path(pb_path)
	ui.set_save_v2_path(save_path, v1_path)

	var ctrl: Node2D = ui.get_simulation_controller()
	var save_v2 = ui.get_save_manager_v2()

	# Act 1: Launch preloaded V2_BASE_STARTER on E01 under starter capability_mask (DEFAULT_MASK = 1)
	ui.set_unlock_all_sensors_for_testing(false)
	var launch_res: Dictionary = ui._start_active_run()
	_assert_true(bool(launch_res["ok"]), "Preloaded V2_BASE_STARTER must compile under DEFAULT_MASK on E01: %s" % str(launch_res.get("errors", [])))
	_assert_eq(ctrl.get_capability_mask(), CapabilityCatalog.DEFAULT_MASK, "E01 live run must use active SaveManagerV2 capability_mask")

	var steps: int = 0
	while ctrl.is_running() and steps < 7200:
		ctrl.step_one_tick()
		steps += 1

	var first_summary: Dictionary = ctrl.get_run_summary()
	var first_settlement: Dictionary = ui.get_last_settlement()
	var modal_state: Dictionary = ui.get_summary_modal_state()
	var credits_after_first: int = save_v2.get_credits()

	# Assert 1: E01 landed, verified, awarded medal + credits, unlocked E02, and armed PB ghost
	_assert_eq(str(first_summary["status"]), Scoring.STATUS_LANDED, "V2_BASE_STARTER must LAND cleanly on E01")
	_assert_eq(str(first_summary.get("verification", {}).get("verdict", "")), ScoreVerifier.RESULT_VERIFIED, "E01 live run must verify VERIFIED")
	_assert_true(credits_after_first > 0, "First E01 clear must grant progression credits")
	_assert_true(bool(save_v2.get_level_progress("E02")["unlocked"]), "Clearing E01 must unlock E02")
	_assert_true(str(modal_state["v2_text"]).contains("Medal:"), "Summary modal must display evaluated v2 medal and objectives")
	_assert_true(ctrl.has_ghost_replay(), "Saved PB replay must auto-load into SimulationController ghost")
	_assert_true(int(first_settlement.get("credits_earned", 0)) == credits_after_first, "Settlement credits_earned matches SaveManagerV2")

	# Act 2: Re-run E01 with PB ghost ON -> bit-identical active run_hash and 0 duplicate credits
	ui.set_ghost_enabled(true)
	_assert_true(bool(ui._start_active_run()["ok"]), "Second E01 run with PB ghost ON must start")
	var ghost_vis: Node2D = ctrl.get_ghost_visual()
	_assert_true(ghost_vis != null and ghost_vis.visible, "PB ghost visual must be visible during E01 replay")

	var steps2: int = 0
	while ctrl.is_running() and steps2 < 7200:
		ctrl.step_one_tick()
		steps2 += 1

	var second_summary: Dictionary = ctrl.get_run_summary()
	var second_settlement: Dictionary = ui.get_last_settlement()

	# Assert 2
	_assert_eq(str(second_summary["run_hash"]), str(first_summary["run_hash"]), "Active run_hash with PB ghost ON must match first run bit-for-bit")
	_assert_eq(int(second_settlement.get("credits_earned", -1)), 0, "Replaying completed E01 milestones must grant 0 duplicate credits")
	_assert_eq(save_v2.get_credits(), credits_after_first, "Total credits must not double-pay on replay")

	# Toggle ghost OFF
	ui.set_ghost_enabled(false)
	_assert_true(not ghost_vis.visible, "Ghost visual must hide when toggled OFF")

	tree_root.remove_child(ui)
	ui.free()
	_cleanup_paths([pb_path, pb_path + ".save_v2.json", save_path, v1_path])


func _test_live_upgrades_save_json_and_supabase_leaderboard_wiring(tree_root: Window) -> void:
	# Arrange
	var tag: String = "v2_live_panels_%d" % Time.get_ticks_usec()
	var pb_path: String = "user://%s_pb.json" % tag
	var save_path: String = "user://%s_save.json" % tag
	var v1_path: String = "user://%s_v1.json" % tag
	var alt_save: String = "user://%s_alt.json" % tag
	_cleanup_paths([pb_path, pb_path + ".save_v2.json", save_path, v1_path, alt_save])

	var ui: Control = MainUiScene.instantiate()
	tree_root.add_child(ui)
	ui.set_personal_bests_path(pb_path)
	ui.set_save_v2_path(save_path, v1_path)

	var transport = SupabaseTransport.MockTransport.new()
	var lb_client = SupabaseLeaderboardClient.new(transport)
	ui.set_leaderboard_client(lb_client)
	var panels = ui.get_v2_panels()
	var save_v2 = ui.get_save_manager_v2()

	# Act 1: Upgrades shop enforces blueprint gate, then allows buy + equip toggle once unlocked
	panels.open_upgrades()
	var locked_buy: Dictionary = panels.buy_capability(CapabilityCatalog.CAP_WIND_GRAV_PROBE)
	_assert_true(not bool(locked_buy["ok"]), "Locked wind_grav_probe purchase must fail in live Upgrades panel")
	_assert_eq(str(locked_buy["reason_code"]), "BLUEPRINT_LOCKED", "Expected BLUEPRINT_LOCKED")

	save_v2.unlock_blueprint(CapabilityCatalog.CAP_WIND_GRAV_PROBE, false)
	save_v2.claim_reward("test_live_credits", 200, false)
	var bought: Dictionary = panels.buy_capability(CapabilityCatalog.CAP_WIND_GRAV_PROBE)
	_assert_true(bool(bought["ok"]), "Buying unlocked capability with sufficient credits must succeed")
	_assert_eq(save_v2.get_credits(), 50, "Credits should deduct 150 (200 -> 50)")
	_assert_true(CapabilityCatalog.has_capability(save_v2.get_capability_mask(), CapabilityCatalog.CAP_WIND_GRAV_PROBE), "Bought capability must be equipped in mask")

	var unequip: Dictionary = panels.toggle_equip_capability(CapabilityCatalog.CAP_WIND_GRAV_PROBE, false)
	_assert_true(bool(unequip["ok"]) and save_v2.get_capability_mask() == CapabilityCatalog.DEFAULT_MASK, "Unequipping probe returns mask to DEFAULT_MASK")
	var reequip: Dictionary = panels.toggle_equip_capability(CapabilityCatalog.CAP_WIND_GRAV_PROBE, true)
	_assert_true(bool(reequip["ok"]) and CapabilityCatalog.has_capability(save_v2.get_capability_mask(), CapabilityCatalog.CAP_WIND_GRAV_PROBE), "Re-equipping probe restores bit in mask")

	# Act 2: Save JSON Export / Import round-trip
	panels.open_save_json()
	var exported_json: String = panels.export_save_json_text()
	ui.set_save_v2_path(alt_save, v1_path)
	_assert_eq(ui.get_save_manager_v2().get_credits(), 0, "Fresh alt save should start at 0 credits")
	var imp_res: Dictionary = panels.import_save_json_text(exported_json)
	_assert_true(bool(imp_res["ok"]), "Importing exported save JSON must succeed")
	_assert_eq(ui.get_save_manager_v2().get_credits(), 50, "Imported save must restore 50 credits")
	_assert_true(ui.get_save_manager_v2().is_capability_purchased(CapabilityCatalog.CAP_WIND_GRAV_PROBE), "Imported save must restore purchased capabilities")

	# Act 3: Complete E01 run, submit to mock Supabase leaderboard, verify via LeaderboardVerifier, and fetch verified board
	var ctrl: Node2D = ui.get_simulation_controller()
	_assert_true(bool(ui._start_active_run()["ok"]), "Start E01 run for Supabase submit test")
	var steps: int = 0
	while ctrl.is_running() and steps < 7200:
		ctrl.step_one_tick()
		steps += 1
	_assert_eq(ctrl.get_status(), Scoring.STATUS_LANDED, "E01 run must land before leaderboard submit")

	panels.open_leaderboard()
	var sub_res: Dictionary = panels.submit_last_run("Live_Pilot")
	_assert_true(bool(sub_res["ok"]), "Live leaderboard submission must succeed via anonymous auth + profile upsert: %s" % str(sub_res.get("error", "")))

	var verifier = LeaderboardVerifier.new(transport, {
		"SUPABASE_URL": SupabaseConfig.DEFAULT_SUPABASE_URL,
		"SUPABASE_SERVICE_ROLE_KEY": SupabaseTransport.MockTransport.MOCK_SERVICE_ROLE_KEY,
	})
	var ver_batch: Dictionary = verifier.process_pending_runs(25, false)
	_assert_true(bool(ver_batch["ok"]) and int(ver_batch["verified_count"]) == 1, "Authoritative verifier must verify submitted E01 live run")

	var fetched: Dictionary = panels.fetch_leaderboard(SupabaseLeaderboardClient.METRIC_SCORE)
	_assert_true(bool(fetched["ok"]), "Fetching verified leaderboard must succeed")
	_assert_eq(fetched["runs"].size(), 1, "Verified leaderboard must return the newly verified E01 run")
	_assert_eq(str(fetched["runs"][0]["handle"]), "Live_Pilot", "Verified leaderboard entry handle must match")

	tree_root.remove_child(ui)
	ui.free()
	_cleanup_paths([pb_path, pb_path + ".save_v2.json", save_path, v1_path, alt_save])


func _test_manual_ghost_after_v1_migration_modal_fit_and_thruster_independence(tree_root: Window) -> void:
	# Arrange: Reproduce v1 migrated summary-only PB on E01 (seed 1001, high score, no manual_inputs)
	var tag: String = "v2_man_ghost_%d" % Time.get_ticks_usec()
	var pb_path: String = "user://%s_pb.json" % tag
	var save_path: String = "user://%s_save.json" % tag
	var v1_path: String = "user://%s_v1.json" % tag
	_cleanup_paths([pb_path, pb_path + ".save_v2.json", save_path, v1_path])

	var ui: Control = MainUiScene.instantiate()
	tree_root.add_child(ui)
	ui.set_personal_bests_path(pb_path)
	ui.set_save_v2_path(save_path, v1_path)

	var save_v2 = ui.get_save_manager_v2()
	save_v2.record_level_progress("E01", "manual", "silver", [], {
		"level_id": "E01",
		"legacy_level_id": "calibration",
		"mode": "manual",
		"seed": 1001,
		"score": 880,
		"verified": true,
	}, "", true)

	# Assert: Production default shows [LOCKED] on locked tiers (E02..EX05) and does NOT write legacy personal_bests.json
	ui._populate_levels_for_tier(0)
	_assert_true(not ui._level_select.get_item_text(0).contains("[LOCKED]"), "E01 must be unlocked by default")
	_assert_true(ui._level_select.get_item_text(1).contains("[LOCKED]"), "E02 must show [LOCKED] before E01 is cleared")
	_assert_true(ui._level_select.is_item_disabled(1), "Locked E02 dropdown item must be disabled")
	_assert_true(not FileAccess.file_exists(pb_path), "MainUi must not write redundant live personal_bests.json")

	# Switch to E01 seed 101 in Manual mode and simulate a genuine manual landing
	ui.select_v2_level("E01", 101)
	ui._mode_select.select(0)
	ui._on_mode_selected(0)
	var ctrl: Node2D = ui.get_simulation_controller()
	_assert_true(bool(ui._start_active_run()["ok"]), "Manual E01 run starts")
	var steps: int = 0
	while ctrl.is_running() and steps < 7200:
		var tel: Dictionary = ctrl._sim._sample_telemetry()
		var dx: float = float(tel["dx_to_pad"])
		var vx: float = float(tel["vx"])
		var vy: float = float(tel["vy"])
		var alt: float = float(tel["altitude"])
		var target_vx: float = clampf(dx * 0.14, -20.0, 20.0)
		var target_vy: float = -10.0 if alt >= 160.0 else (-4.5 if alt >= 55.0 else -1.8)
		var fine: bool = alt < 80.0 and absf(dx) < 35.0
		var sc: float = 0.25 if fine else 1.0
		ctrl._sim.step_with_command({
			"up": sc if vy < target_vy else 0.0,
			"left": sc if (vx - target_vx) > 1.2 else 0.0,
			"right": sc if (target_vx - vx) > 1.2 else 0.0,
			"cw": 0.0,
			"ccw": 0.0,
		})
		if ctrl._sim.status != Scoring.STATUS_RUNNING:
			ctrl._conclude_run()
			break
		steps += 1

	# Assert 1: Playable manual replay supersedes legacy v1 summary and arms PB ghost on seed 101
	_assert_eq(ctrl.get_status(), Scoring.STATUS_LANDED, "Manual E01 run should land")
	_assert_true(ctrl.has_ghost_replay(), "Playable manual PB replay must arm ghost even after v1 migration")

	# Assert 2: Summary modal fits strictly inside right pane anchors so bottom buttons cannot clip
	_assert_true(ui._summary_modal.visible, "Summary modal visible after manual landing")
	_assert_true(ui._summary_modal.anchor_top >= 0.0 and ui._summary_modal.anchor_bottom <= 1.0, "Summary modal vertical anchors stay inside viewport")
	_assert_true(ui._summary_modal.offset_bottom <= 0.0, "Summary modal must not overflow past bottom anchor")

	# Act 2: Start second manual run on E01 seed 101 -> ghost must be visible and move in lockstep
	ui.set_ghost_enabled(true)
	_assert_true(bool(ui._start_active_run()["ok"]), "Second manual E01 run starts")
	var ghost_vis: Node2D = ctrl.get_ghost_visual()
	_assert_true(ghost_vis != null and ghost_vis.visible, "Manual PB ghost must be visible on second manual run")
	var start_pos: Vector2 = ghost_vis.global_position
	for _i in range(180):
		ctrl.step_one_tick()
	var pose_180: Dictionary = ctrl.get_ghost_pose()
	_assert_eq(int(pose_180["tick"]), 180, "Manual PB ghost must advance in lockstep to tick 180")
	_assert_true(ghost_vis.global_position.distance_to(start_pos) > 15.0, "Manual PB ghost must visibly move along recorded manual trajectory")

	# Act 3: Autopilot independent thruster control vs Manual uniform 25% Shift limiter
	var mix_script_1: String = "fn on_tick() {\n\tset_thrust(0.25, 0.0, 1.0, 0.0, 0.0)\n}\n"
	var mix_script_2: String = "fn on_tick() {\n\tset_thrust(1.0, 0.25, 0.0, 0.0, 0.0)\n}\n"
	Input.action_press("fine_thrust")
	_assert_true(bool(ctrl.start_run("E01", 101, "autopilot", mix_script_1)["ok"]), "Autopilot mix 1 starts")
	ctrl.step_one_tick()
	var ap_cmd_1: Dictionary = ctrl.build_verification_record()["input_log"][0]
	_assert_true(is_equal_approx(float(ap_cmd_1["up"]), 0.25) and is_equal_approx(float(ap_cmd_1["right"]), 1.0), "Autopilot must support 25% main + 100% side independently even while Shift is held")

	_assert_true(bool(ctrl.start_run("E01", 101, "autopilot", mix_script_2)["ok"]), "Autopilot mix 2 starts")
	ctrl.step_one_tick()
	var ap_cmd_2: Dictionary = ctrl.build_verification_record()["input_log"][0]
	_assert_true(is_equal_approx(float(ap_cmd_2["up"]), 1.0) and is_equal_approx(float(ap_cmd_2["left"]), 0.25), "Autopilot must support 100% main + 25% side independently even while Shift is held")

	# Manual mode: Shift uniformly limits ALL pressed thrusters to 25% (cannot mix 25% + 100%)
	_assert_true(bool(ctrl.start_run("E01", 101, "manual", "")["ok"]), "Manual uniform limiter run starts")
	Input.action_press("thrust_up")
	Input.action_press("thrust_right")
	ctrl.step_one_tick()
	var man_shift_cmd: Dictionary = ctrl.build_verification_record()["input_log"][0]
	Input.action_release("fine_thrust")
	ctrl.step_one_tick()
	var man_full_cmd: Dictionary = ctrl.build_verification_record()["input_log"][1]
	Input.action_release("thrust_up")
	Input.action_release("thrust_right")

	_assert_true(is_equal_approx(float(man_shift_cmd["up"]), 0.25) and is_equal_approx(float(man_shift_cmd["right"]), 0.25), "Manual Shift must uniformly limit both main and side thrusters to 25%")
	_assert_true(is_equal_approx(float(man_full_cmd["up"]), 1.0) and is_equal_approx(float(man_full_cmd["right"]), 1.0), "Releasing Shift in Manual must restore both main and side thrusters to 100%")

	tree_root.remove_child(ui)
	ui.free()
	_cleanup_paths([pb_path, pb_path + ".save_v2.json", save_path, v1_path])


func _test_down_thruster_shift_launch_and_live_gravity_indicators(tree_root: Window) -> void:
	# Arrange
	var tag: String = "v2_down_grav_%d" % Time.get_ticks_usec()
	var pb_path: String = "user://%s_pb.json" % tag
	var save_path: String = "user://%s_save.json" % tag
	var v1_path: String = "user://%s_v1.json" % tag
	_cleanup_paths([pb_path, pb_path + ".save_v2.json", save_path, v1_path])

	var ui: Control = MainUiScene.instantiate()
	tree_root.add_child(ui)
	ui.set_personal_bests_path(pb_path)
	ui.set_save_v2_path(save_path, v1_path)
	var ctrl: Node2D = ui.get_simulation_controller()

	# Act 1: Down thruster in VM (6-arg set_thrust under DEFAULT_MASK) + inverted gravity counter-thrust
	var down_script: String = """
fn on_tick() {
	let td = max_thrust_down
	set_thrust(0.0, 0.0, 0.0, 0.0, 0.0, clamp(td / 9000.0, 0.0, 1.0))
}
"""
	var sim_down = SimState.new()
	var sim_free = SimState.new()
	_assert_true(bool(sim_down.start("XH02", 402, down_script, CapabilityCatalog.DEFAULT_MASK)["ok"]), "6-arg set_thrust + max_thrust_down must compile under DEFAULT_MASK")
	_assert_true(bool(sim_free.start("XH02", 402, "")["ok"]), "XH02 baseline sim starts")
	var gz_inv: Dictionary = sim_down.level["gravity_zones"][0]
	var inv_center := Vector2((float(gz_inv["min_x"]) + float(gz_inv["max_x"])) * 0.5, (float(gz_inv["min_y"]) + float(gz_inv["max_y"])) * 0.5)
	sim_down.godot_pos = SimState.aero_to_godot_pos(inv_center)
	sim_free.godot_pos = SimState.aero_to_godot_pos(inv_center)
	sim_down.godot_vel = Vector2.ZERO
	sim_free.godot_vel = Vector2.ZERO
	sim_down.wind_model.configure("calm", 402, "XH02", {})
	sim_free.wind_model.configure("calm", 402, "XH02", {})

	for _i in range(30):
		sim_down.step_with_script()
		sim_free.step_with_command({"up": 0.0, "down": 0.0, "left": 0.0, "right": 0.0, "cw": 0.0, "ccw": 0.0})

	var vy_down: float = SimState.godot_to_aero_vel(sim_down.godot_vel).y
	var vy_free: float = SimState.godot_to_aero_vel(sim_free.godot_vel).y
	_assert_true(vy_free > 0.5, "Without down thruster, inverted pocket accelerates craft upward (vy=%.2f)" % vy_free)
	_assert_true(vy_down < -1.0, "With down thruster, craft overcomes inverted pocket and descends (vy=%.2f)" % vy_down)
	_assert_true(sim_down.fuel < sim_down.initial_fuel, "Down thruster must burn fuel proportionally")

	# Verify ReplayGhost manual codec preserves down thruster commands
	var raw_manual_log: Array[Dictionary] = [
		{"tick": 0, "up": 0.0, "down": 1.0, "left": 0.0, "right": 0.0, "cw": 0.0, "ccw": 0.0},
		{"tick": 1, "up": 0.0, "down": 0.25, "left": 0.0, "right": 0.0, "cw": 0.0, "ccw": 0.0},
	]
	var encoded_down: Array[Dictionary] = ReplayGhost.encode_manual_inputs(raw_manual_log)
	var decoded_down: Array[Dictionary] = ReplayGhost.decode_manual_inputs(encoded_down, 2)
	_assert_true(is_equal_approx(float(decoded_down[0]["down"]), 1.0) and is_equal_approx(float(decoded_down[1]["down"]), 0.25), "ReplayGhost manual codec must preserve down thruster throttles")

	# Verify manual thrust_down respects Shift 25% uniform limiter
	_assert_true(bool(ctrl.start_run("E01", 101, "manual", "")["ok"]), "Manual down thruster run starts")
	Input.action_press("thrust_down")
	Input.action_press("fine_thrust")
	ctrl.step_one_tick()
	var man_down_shift: Dictionary = ctrl.build_verification_record()["input_log"][0]
	Input.action_release("fine_thrust")
	ctrl.step_one_tick()
	var man_down_full: Dictionary = ctrl.build_verification_record()["input_log"][1]
	Input.action_release("thrust_down")
	_assert_true(is_equal_approx(float(man_down_shift["down"]), 0.25), "Manual Shift must limit down thruster to 25%")
	_assert_true(is_equal_approx(float(man_down_full["down"]), 1.0), "Manual down thruster without Shift must apply 100%")

	# Act 2: Shift-to-launch starts an idle run cleanly, but does NOT hijack typing in CodeEdit
	ui.select_v2_level("E01", 101)
	_assert_true(not ctrl.is_running(), "Level preview starts idle before Shift press")
	ui._code_edit.grab_focus()
	var shift_ev := InputEventKey.new()
	shift_ev.keycode = KEY_SHIFT
	shift_ev.physical_keycode = KEY_SHIFT
	shift_ev.pressed = true
	ui._unhandled_input(shift_ev)
	_assert_true(not ctrl.is_running(), "Pressing Shift while typing in CodeEdit must NOT launch run")

	ui._code_edit.release_focus()
	if ui.get_viewport() != null:
		ui.get_viewport().gui_release_focus()
	ui._unhandled_input(shift_ev)
	_assert_true(ctrl.is_running(), "Pressing Shift while idle and unfocused must launch the level")

	# Act 3: Live HUD gravity indicator & GravityFieldOverlay across all 3 gravity region colors on EX05
	ui.set_sandbox_unlock_active(true)
	_assert_true(ui.select_v2_level("EX05", 505), "EX05 selectable when sandbox unlock is active")
	var grav_overlay: Node2D = ui.get_gravity_field_overlay()
	_assert_true(grav_overlay != null, "MainUi must mount GravityFieldOverlay inside viewport")
	var ex05_cfg: Dictionary = ctrl.get_level_config()
	var g_cells: Array[Dictionary] = grav_overlay.get_cells()
	_assert_true(grav_overlay.get_active_arrow_count() >= 12, "EX05 with 3 gravity zones must render >= 12 gravity field arrows")

	var seen_kinds: Dictionary = {}
	for cell in g_cells:
		var k: String = str(cell["kind"])
		seen_kinds[k] = true
		var expected_col: Color = GravityFieldOverlayScript.get_zone_color(k, float(cell["alpha"]))
		_assert_true(Color(cell["color"]).is_equal_approx(expected_col), "Gravity overlay arrow color for '%s' must match region color" % k)
	_assert_true(seen_kinds.has("sideways") and seen_kinds.has("inverted") and seen_kinds.has("high_g"), "EX05 gravity overlay must cover all 3 gravity zone types")

	# Verify live HUD gravity readout & badge update inside each of the 3 zones on EX05
	for gz in ex05_cfg["gravity_zones"]:
		var z_kind: String = str(gz["kind"])
		var z_cx: float = (float(gz["min_x"]) + float(gz["max_x"])) * 0.5
		var z_cy: float = (float(gz["min_y"]) + float(gz["max_y"])) * 0.5
		ctrl._sim.godot_pos = SimState.aero_to_godot_pos(Vector2(z_cx, z_cy))
		var live_tel: Dictionary = ctrl._sim._sample_telemetry()
		ui._on_telemetry_updated(live_tel)
		var hud_str: String = ui.get_hud_text()
		var badge: Dictionary = ui.get_hud_gravity_badge_state()
		_assert_true(bool(badge["visible"]), "Live HUD gravity zone badge must be visible inside %s zone" % z_kind)
		_assert_true(Color(badge["color"]).is_equal_approx(GravityFieldOverlayScript.get_zone_color(z_kind, 1.0)), "HUD gravity badge color must match %s zone color" % z_kind)
		if z_kind == "inverted":
			_assert_true(hud_str.contains("GRAV: ↑"), "HUD gravity indicator must show upward arrow ↑ inside inverted pocket (got: %s)" % hud_str)
		elif z_kind == "high_g":
			_assert_true(hud_str.contains("GRAV: ↓") and not hud_str.contains("1.0g"), "HUD gravity indicator must show heightened downward pull inside high-G well (got: %s)" % hud_str)
		elif z_kind == "sideways":
			_assert_true(hud_str.contains("GRAV: ↘") or hud_str.contains("GRAV: ↙") or hud_str.contains("GRAV: →") or hud_str.contains("GRAV: ←"), "HUD gravity indicator must show angled/lateral pull inside sideways well (got: %s)" % hud_str)

	tree_root.remove_child(ui)
	ui.free()
	_cleanup_paths([pb_path, pb_path + ".save_v2.json", save_path, v1_path])


func _test_all_sensors_unlocked_and_autopilot_main_thruster_replays_and_back_to_back(tree_root: Window) -> void:
	# Arrange
	var tag: String = "v2_sensors_ap_%d" % Time.get_ticks_usec()
	var pb_path: String = "user://%s_pb.json" % tag
	var save_path: String = "user://%s_save.json" % tag
	var v1_path: String = "user://%s_v1.json" % tag
	_cleanup_paths([pb_path, pb_path + ".save_v2.json", save_path, v1_path])

	var ui: Control = MainUiScene.instantiate()
	tree_root.add_child(ui)
	ui.set_personal_bests_path(pb_path)
	ui.set_save_v2_path(save_path, v1_path)
	var ctrl: Node2D = ui.get_simulation_controller()

	# Assert 1: Production default locks sensors to DEFAULT_MASK; sandbox unlock enables ALL_MASK and blocks submissions/receipts
	_assert_true(not ui.is_unlock_all_sensors_for_testing(), "All sensors testing flag must be disabled by default")
	_assert_eq(ui.get_active_capability_mask("E01"), CapabilityCatalog.DEFAULT_MASK, "Active capability mask must default to SaveManagerV2 DEFAULT_MASK")

	# Verify per-level script draft auto-save, restore, and Reset to Starter Template
	var custom_draft: String = "fn on_tick() {\n\tset_thrust(0.42, 0.0, 0.0, 0.0, 0.0)\n}\n"
	ui._code_edit.text = custom_draft
	ui._on_code_edit_text_changed()
	_assert_eq(ui.get_save_manager_v2().get_saved_script("E01"), custom_draft, "Editing code must auto-save per-level script draft")
	ui.reset_script_to_starter_template()
	_assert_eq(ui.get_save_manager_v2().get_saved_script("E01"), "", "Reset to Starter Template must clear saved draft")

	# Toggle sandbox unlock ON via Ctrl+Shift+U
	var sb_ev := InputEventKey.new()
	sb_ev.keycode = KEY_U
	sb_ev.ctrl_pressed = true
	sb_ev.shift_pressed = true
	sb_ev.pressed = true
	ui._unhandled_input(sb_ev)
	_assert_true(ui.is_sandbox_unlock_active(), "Ctrl+Shift+U must activate sandbox unlock")
	_assert_eq(ui.get_active_capability_mask("E01"), CapabilityCatalog.ALL_MASK, "Sandbox unlock must grant ALL_MASK")

	# Verify sandbox unlock blocks leaderboard submission and verified receipt export
	var transport = SupabaseTransport.MockTransport.new()
	ui.set_leaderboard_client(SupabaseLeaderboardClient.new(transport))
	var blocked_receipt: String = ui.copy_last_run_receipt()
	_assert_eq(blocked_receipt, "", "Sandbox unlock must block verified receipt export")
	var blocked_sub: Dictionary = ui.get_v2_panels().submit_last_run("Sandbox_Tester")
	_assert_true(not bool(blocked_sub["ok"]), "Sandbox unlock must block leaderboard submissions")

	# Act 1: Run a script using EVERY sensor family & trig math across replays and back-to-back levels
	var all_sensor_script: String = """
let ticks_seen = 0.0
fn on_tick() {
	ticks_seen = ticks_seen + 1.0
	let sensor_mix = (wind_x - wind_x) + (wind_y - wind_y) + (grav_x - grav_x) + (door_open - door_open) + (door_period - door_period) + (lidar_down - lidar_down) + (obstacle_gap_dy - obstacle_gap_dy) + (pad_nx - pad_nx) + (pad_ny - pad_ny) + (threat_dist - threat_dist)
	let trig_check = sin(0.0) + cos(0.0) - 1.0 + sqrt(4.0) - 2.0 + atan2(0.0, 1.0)
	let hover = (-grav_y * mass - wind_y) / max_thrust_up
	let up_cmd = clamp(hover + (5.0 - vy) * 0.25 + sensor_mix + trig_check, 0.0, 1.0)
	set_thrust(up_cmd, 0.0, 0.0, 0.0, 0.0)
}
"""

	# Run E01 -> Replay E01 -> M03 (launch pad) -> H01 (wall pad) -> EX05 (all hazards) -> Replay EX05
	var sequence: Array[String] = ["E01", "E01", "M03", "H01", "EX05", "EX05"]
	var last_e01_hash: String = ""
	for idx in range(sequence.size()):
		var lid: String = sequence[idx]
		if idx == 0 or sequence[idx] != sequence[idx - 1]:
			ui.select_v2_level(lid)
		ui.set_code_text(all_sensor_script)
		var launch_res: Dictionary = ui._start_active_run()
		_assert_true(bool(launch_res["ok"]), "All-sensor script must launch cleanly on %s (step %d): %s" % [lid, idx, str(launch_res.get("errors", []))])
		_assert_eq(ctrl.get_capability_mask(), CapabilityCatalog.ALL_MASK, "%s step %d must run with ALL_MASK" % [lid, idx])
		for _t in range(25):
			if not ctrl.is_running():
				break
			ctrl.step_one_tick()
		var last_th: Dictionary = ctrl._sim.vm.get_last_thrust()
		var lander: RigidBody2D = ctrl.get_lander()
		var plume_up: Polygon2D = lander.get_node("Visuals/PlumeUp") if lander != null else null
		_assert_true(float(last_th.get("up", 0.0)) > 0.15, "%s step %d must engage main thruster (up=%.3f)" % [lid, idx, float(last_th.get("up", 0.0))])
		_assert_true(plume_up != null and plume_up.visible, "%s step %d must show active main thruster plume" % [lid, idx])
		_assert_eq(ctrl._sim.vm.get_total_fault_count(), 0, "%s step %d must run with zero VM faults" % [lid, idx])
		if lid == "E01":
			var cur_hash: String = str(ctrl.get_run_summary()["run_hash"])
			if last_e01_hash.is_empty():
				last_e01_hash = cur_hash
			else:
				_assert_eq(cur_hash, last_e01_hash, "Replay of E01 with same script must match run_hash bit-for-bit")

	# Act 2: Preloaded V2_BASE_STARTER must engage main thruster and lift off cleanly on launch-pad levels (M03, H04, EX01)
	for lp_lid in ["M03", "H04", "EX01"]:
		ui.select_v2_level(lp_lid)
		ui._on_load_template_pressed()
		_assert_true(bool(ui._start_active_run()["ok"]), "V2_BASE_STARTER must launch on launch-pad level %s" % lp_lid)
		for _t in range(20):
			if not ctrl.is_running():
				break
			ctrl.step_one_tick()
		var th_lp: Dictionary = ctrl._sim.vm.get_last_thrust()
		var alt_lp: float = float(ctrl.get_last_telemetry().get("altitude", 0.0))
		_assert_true(float(th_lp.get("up", 0.0)) > 0.5, "V2_BASE_STARTER must engage main thruster on launch-pad level %s (up=%.3f)" % [lp_lid, float(th_lp.get("up", 0.0))])
		_assert_true(alt_lp > 0.5, "V2_BASE_STARTER must lift off launch pad on %s (alt=%.2f)" % [lp_lid, alt_lp])

	# Act 3: Runtime VM fault surfaces HUD fault badge and clears cleanly on next run
	ui.select_v2_level("E01")
	ui.set_code_text("fn on_tick() {\n\tlet boom = 1.0 / 0.0\n\tset_thrust(1.0, 0.0, 0.0, 0.0, 0.0)\n}\n")
	_assert_true(bool(ui._start_active_run()["ok"]), "Faulting script compiles and starts")
	ctrl.step_one_tick()
	_assert_true(ui._hud_fault_badge != null and ui._hud_fault_badge.visible and ui._hud_fault_badge.text.contains("DIV_BY_ZERO"), "Runtime VM fault must display HUD fault badge")
	ui.set_code_text(all_sensor_script)
	_assert_true(bool(ui._start_active_run()["ok"]), "Valid script starts after fault")
	_assert_true(not ui._hud_fault_badge.visible, "HUD fault badge must clear on clean relaunch")

	# Act 4: Toggle sandbox unlock OFF -> falls back to E01, restores DEFAULT_MASK, and non-LANDED submit is rejected
	ui._unhandled_input(sb_ev)
	_assert_true(not ui.is_sandbox_unlock_active(), "Second Ctrl+Shift+U must disable sandbox unlock")
	_assert_eq(ui.get_active_capability_mask("E01"), CapabilityCatalog.DEFAULT_MASK, "Disabling sandbox unlock restores DEFAULT_MASK")

	# Crash on E01 -> submit_last_run() must reject DESTROYED run
	ui.set_code_text("fn on_tick() {\n\tset_thrust(0.0, 0.0, 0.0, 0.0, 0.0)\n}\n")
	_assert_true(bool(ui._start_active_run()["ok"]), "Crash run starts on E01")
	var crash_steps: int = 0
	while ctrl.is_running() and crash_steps < 7200:
		ctrl.step_one_tick()
		crash_steps += 1
	_assert_eq(ctrl.get_status(), Scoring.STATUS_DESTROYED, "Unpowered E01 drop must end DESTROYED")
	var bad_sub: Dictionary = ui.get_v2_panels().submit_last_run("Crash_Pilot")
	_assert_true(not bool(bad_sub["ok"]), "V2PanelsController.submit_last_run() must reject non-LANDED runs")

	tree_root.remove_child(ui)
	ui.free()
	_cleanup_paths([pb_path, pb_path + ".save_v2.json", save_path, v1_path])


func _test_decoupled_playback_controls_directional_camera_and_qa_mask_gating(tree_root: Window) -> void:
	# Arrange: Inject save path BEFORE add_child() to verify deferred default save loading
	var tag: String = "v2_step4_%d" % Time.get_ticks_usec()
	var save_path: String = "user://%s_save.json" % tag
	var v1_path: String = "user://%s_v1.json" % tag
	_cleanup_paths([save_path, v1_path])

	var ui: Control = MainUiScene.instantiate()
	ui.set_save_v2_path(save_path, v1_path)
	tree_root.add_child(ui)
	var ctrl: Node2D = ui.get_simulation_controller()
	var cam: Camera2D = ui.get_camera()
	var bridge = ui.get_web_bridge()

	# Act & Assert 1: QA load_script enforces active capability_mask (rejects locked wind_x under DEFAULT_MASK on E01)
	var locked_qa: Dictionary = bridge.qa_load_script("fn on_tick() {\n\tlet w = wind_x\n\tset_thrust(clamp(w, 0.0, 1.0), 0.0, 0.0, 0.0, 0.0)\n}\n")
	_assert_true(not bool(locked_qa["ok"]), "MainUi._qa_load_script() must enforce active capability_mask and reject locked wind_x on E01")

	# Act & Assert 2: Decoupled sim_speed (1x/2x/4x) and is_paused keep Engine.time_scale=1.0 and SceneTree.paused=false
	ui.reset_script_to_starter_template()
	_assert_true(bool(ui._start_active_run()["ok"]), "Start E01 run for playback control test")
	ui._set_sim_speed(4.0)
	_assert_true(is_equal_approx(Engine.time_scale, 1.0), "Setting 4x sim speed must keep Engine.time_scale == 1.0")
	_assert_eq(ctrl.get_sim_speed_steps(), 4, "SimulationController must step 4 ticks per _physics_process at 4x")
	var tick_before: int = ctrl.get_tick()
	ctrl._physics_process(1.0 / 60.0)
	_assert_eq(ctrl.get_tick(), tick_before + 4, "4x _physics_process must advance exactly 4 deterministic ticks")

	ui._set_paused(true)
	_assert_true(not tree_root.get_tree().paused, "Pausing simulation must keep SceneTree.paused == false")
	_assert_true(ctrl.is_paused(), "SimulationController must track paused state internally")
	var tick_paused: int = ctrl.get_tick()
	ctrl._physics_process(1.0 / 60.0)
	_assert_eq(ctrl.get_tick(), tick_paused, "Paused SimulationController must advance 0 ticks on _physics_process")
	ui._set_paused(false)
	ui._set_sim_speed(1.0)

	# Act & Assert 3: GameCamera Euclidean docking zoom + directional pad_normal framing (floor, wall, ceiling)
	var vp := Vector2(820.0, 600.0)
	var pad_pos := Vector2(200.0, -300.0)
	# Ceiling pad (pad_normal_aero = (0, -1)) approached from below with high floor altitude (altitude = 300)
	cam.snap_to_targets(pad_pos + Vector2(0.0, 40.0), pad_pos, 300.0, vp, Vector2(0.0, -1.0))
	var ceil_zoom: float = cam.zoom.x
	var ceil_pos: Vector2 = cam.global_position
	# Far away from pad -> base zoom
	cam.snap_to_targets(pad_pos + Vector2(0.0, 400.0), pad_pos, 300.0, vp, Vector2(0.0, -1.0))
	var far_zoom: float = cam.zoom.x
	_assert_true(ceil_zoom > far_zoom + 0.3, "Camera must zoom in on Euclidean distance to ceiling pad regardless of floor altitude (near=%.2f far=%.2f)" % [ceil_zoom, far_zoom])
	_assert_true(ceil_pos.y > pad_pos.y, "Ceiling pad framing offset must sit below pad (+Y Godot) along outward normal")

	# Left wall pad (pad_normal_aero = (1, 0)) -> offset sits to the right (+X Godot) of the wall pad
	cam.snap_to_targets(pad_pos + Vector2(20.0, 0.0), pad_pos, 250.0, vp, Vector2(1.0, 0.0))
	_assert_true(cam.global_position.x > pad_pos.x, "Left wall pad framing offset must sit in front of wall (+X Godot)")

	tree_root.remove_child(ui)
	ui.free()
	_cleanup_paths([save_path, v1_path])


func _test_sandbox_lockdown_modal_exclusivity_hud_and_focus(tree_root: Window) -> void:
	# Arrange
	var tag: String = "v2_batch2_%d" % Time.get_ticks_usec()
	var save_path: String = "user://%s_save.json" % tag
	var v1_path: String = "user://%s_v1.json" % tag
	var pb_path: String = "user://%s_pb.json" % tag
	_cleanup_paths([save_path, v1_path, pb_path])

	var ui: Control = MainUiScene.instantiate()
	ui.set_save_v2_path(save_path, v1_path)
	tree_root.add_child(ui)
	var ctrl: Node2D = ui.get_simulation_controller()
	var transport = SupabaseTransport.MockTransport.new()
	ui.set_leaderboard_client(SupabaseLeaderboardClient.new(transport))

	# Act & Assert 1: HUD overlap fixes (EdgeWarningBanner offset_top >= 70.0, HudFaultBadge autowrap & bounded width <= 300)
	var hud: Control = ui.get_flight_hud()
	var edge_banner: Control = hud.find_child("EdgeWarningBanner", true, false) as Control
	var fault_badge: Label = hud.find_child("HudFaultBadge", true, false) as Label
	_assert_true(edge_banner != null and edge_banner.offset_top >= 70.0, "EdgeWarningBanner offset_top must be >= 70.0 to avoid overlapping top HUD cards")
	_assert_true(fault_badge != null and fault_badge.autowrap_mode == TextServer.AUTOWRAP_WORD_SMART, "HudFaultBadge must enable AUTOWRAP_WORD_SMART")
	_assert_true(fault_badge != null and fault_badge.custom_minimum_size.x > 0.0 and fault_badge.custom_minimum_size.x <= 300.0, "HudFaultBadge width must be bounded <= 300 px")

	# Act & Assert 2: Sandbox run -> LANDED blocks SaveManagerV2 progression, receipts, and leaderboard even after post-run Ctrl+Shift+U off
	ui.set_sandbox_unlock_active(true)
	ui.select_v2_level("E01", 101)
	ui._mode_select.select(1)
	ui._on_mode_selected(1)
	ui.set_code_text(StarterTemplate.V2_BASE_STARTER)
	_assert_true(bool(ui._start_active_run()["ok"]), "Sandbox E01 autopilot run must start")
	var steps: int = 0
	while ctrl.is_running() and steps < 7200:
		ctrl.step_one_tick()
		steps += 1
	_assert_eq(ctrl.get_status(), Scoring.STATUS_LANDED, "Sandbox E01 starter should land cleanly")
	_assert_true(bool(ui._last_summary.get("is_sandbox", false)), "Completed sandbox summary must be stamped is_sandbox=true")
	_assert_true(ui.get_summary_modal_state()["v2_text"].contains("SANDBOX RUN"), "Summary modal must clearly label SANDBOX RUN")
	_assert_eq(ui.get_save_manager_v2().get_credits(), 0, "Sandbox landing must award 0 credits")
	_assert_true(not ui.get_save_manager_v2().is_level_unlocked("E02"), "Sandbox landing must not unlock E02")
	_assert_eq(ui.get_save_manager_v2().get_highest_medal_for_level("E01"), "none", "Sandbox landing must not record E01 medal")
	_assert_eq(ui.copy_last_run_receipt(), "", "Sandbox run must block receipt export")
	_assert_true(not bool(ui.get_v2_panels().submit_last_run("Pilot_One")["ok"]), "Sandbox run must block leaderboard submission")

	# Toggle sandbox OFF post-run -> _preview_current_selection resets summary & blocks exploit
	ui.set_sandbox_unlock_active(false)
	_assert_true(not ui._summary_modal.visible, "Disabling sandbox post-run must dismiss summary and reset preview")
	_assert_true(ui._last_summary.is_empty(), "Disabling sandbox post-run must clear sandbox _last_summary")
	_assert_true(not bool(ui.get_v2_panels().submit_last_run("Pilot_One")["ok"]), "Post-toggle-off submit must still be blocked")

	# Defense-in-depth in core/ modules for is_sandbox=true
	var fake_sb_summary: Dictionary = {
		"level_id": "E01", "seed": 101, "mode": "autopilot", "status": Scoring.STATUS_LANDED,
		"score": 900, "tick": 600, "fuel_remaining": 80.0, "initial_fuel": 100.0, "hull_damage": 0.0,
		"run_hash": "a".repeat(64), "is_sandbox": true,
	}
	var econ_blk: Dictionary = ProgressionEconomy.process_completed_run(ui.get_save_manager_v2(), fake_sb_summary, {}, {}, "", false)
	_assert_true(not bool(econ_blk["ok"]) and bool(econ_blk.get("sandbox_blocked", false)), "ProgressionEconomy must reject is_sandbox=true")
	var pb_store = PersonalBests.new(pb_path)
	var pb_blk: Dictionary = pb_store.record_run(fake_sb_summary, {"verdict": "VERIFIED"})
	_assert_true(not bool(pb_blk["recorded"]) and bool(pb_blk.get("sandbox_blocked", false)), "PersonalBests must reject is_sandbox=true")
	var lb_blk: Dictionary = SupabaseLeaderboardClient.build_submission_payload(fake_sb_summary, {"script_source": "fn on_tick() {}"}, "Pilot_One", "uid-1")
	_assert_true(not bool(lb_blk["ok"]), "SupabaseLeaderboardClient must reject is_sandbox=true")

	# v2 missing capability_mask defaults to DEFAULT_MASK (1), rejecting locked wind_x
	var locked_script: String = "fn on_tick() {\n\tlet w = wind_x\n\tset_thrust(clamp(w, 0.0, 1.0), 0.0, 0.0, 0.0, 0.0)\n}\n"
	var sv_missing_mask: Dictionary = ScoreVerifier.verify_run({
		"level_id": "E01", "seed": 101, "mode": "autopilot", "status": Scoring.STATUS_LANDED,
		"score": 500, "tick": 100, "run_hash": "b".repeat(64), "script": locked_script,
	})
	_assert_eq(str(sv_missing_mask["verdict"]), ScoreVerifier.RESULT_MISMATCH, "ScoreVerifier must default missing v2 capability_mask to DEFAULT_MASK and reject wind_x")
	var lv_missing_mask: Dictionary = LeaderboardVerifier.verify_row_locally({
		"level_id": "E01", "seed": 101, "mode": "autopilot", "score": 500, "ticks_elapsed": 100,
		"run_hash": "b".repeat(64), "fuel_used": 10.0, "avg_gas_per_tick": 10.0, "script_length": 5,
		"script_source": locked_script,
	})
	_assert_true(not bool(lv_missing_mask["verified"]), "LeaderboardVerifier must default missing v2 capability_mask to DEFAULT_MASK and reject wind_x")

	# Act & Assert 3: Mutually exclusive modals + R reset & Ctrl+Shift+U blocked while modal is open
	ui._mode_select.select(0)
	ui._on_mode_selected(0)
	ui.get_v2_panels().open_upgrades()
	_assert_true(ui.get_v2_panels().is_any_panel_open(), "Upgrades modal opens cleanly")
	var sb_ev := InputEventKey.new()
	sb_ev.keycode = KEY_U
	sb_ev.ctrl_pressed = true
	sb_ev.shift_pressed = true
	sb_ev.pressed = true
	ui._unhandled_input(sb_ev)
	_assert_true(not ui.is_sandbox_unlock_active(), "Ctrl+Shift+U must be blocked while a modal is open")
	var r_ev := InputEventAction.new()
	r_ev.action = "restart_run"
	r_ev.pressed = true
	ui._unhandled_input(r_ev)
	_assert_true(ui.get_v2_panels().is_any_panel_open(), "Pressing R while a modal is open must NOT reset/close the modal")

	# Opening summary closes v2 panels; opening Leaderboard hides summary modal
	ui._on_run_finished(ctrl.get_run_summary())
	_assert_true(ui._summary_modal.visible and not ui.get_v2_panels().is_any_panel_open(), "_on_run_finished must close v2 panels before showing summary modal")
	ui._leaderboard_btn.pressed.emit()
	_assert_true(not ui._summary_modal.visible and ui.get_v2_panels().is_any_panel_open(), "Opening Leaderboard must hide summary modal")
	ui.get_v2_panels().close_all()

	# Act & Assert 4: SpinBox inner LineEdit treated as text focus; unpausing Manual releases text focus
	ui._seed_spin.get_line_edit().grab_focus()
	_assert_true(ui._is_text_focus_active(), "SpinBox focus must be treated as active text focus")
	ui._code_edit.grab_focus()
	_assert_true(ui._is_text_focus_active(), "CodeEdit focus must be active before unpause")
	ui._set_paused(true)
	ui._set_paused(false)
	_assert_true(not ui._is_text_focus_active(), "Unpausing Manual run must release GUI text focus so thrusters respond")

	tree_root.remove_child(ui)
	ui.free()
	_cleanup_paths([save_path, v1_path, pb_path])


func _test_custom_script_preserved_across_level_switches_and_sandbox(tree_root: Window) -> void:
	# Arrange
	var tag: String = "v2_script_persist_%d" % Time.get_ticks_usec()
	var save_path: String = "user://%s_save.json" % tag
	var v1_path: String = "user://%s_v1.json" % tag
	_cleanup_paths([save_path, v1_path])

	# Verify StarterTemplate.is_starter_template() matches built-in starters and rejects custom/empty scripts
	_assert_true(StarterTemplate.is_starter_template(StarterTemplate.V2_BASE_STARTER), "is_starter_template must match V2_BASE_STARTER")
	_assert_true(StarterTemplate.is_starter_template(StarterTemplate.LEVEL_1_STARTER), "is_starter_template must match LEVEL_1_STARTER")
	_assert_true(StarterTemplate.is_starter_template(StarterTemplate.LEVEL_4_STARTER), "is_starter_template must match LEVEL_4_STARTER")
	_assert_true(not StarterTemplate.is_starter_template(""), "is_starter_template must return false for empty text")
	_assert_true(not StarterTemplate.is_starter_template("fn on_tick() { set_thrust(0.5, 0.0, 0.0, 0.0, 0.0) }"), "is_starter_template must return false for custom script")

	var ui: Control = MainUiScene.instantiate()
	ui.set_save_v2_path(save_path, v1_path)
	tree_root.add_child(ui)

	# Unlock E02 in normal mode and store an older E02 draft to prove switching preserves active custom code
	ui.get_save_manager_v2().unlock_level("E02", true)
	ui.get_save_manager_v2().save_script_draft("E02", "fn on_tick() {\n\t# stale E02 draft\n\tset_thrust(0.1, 0.0, 0.0, 0.0, 0.0)\n}\n", true)

	# Act 1: Write custom script on E01 -> switch to E02 (normal mode)
	var custom_script: String = "# Universal Pilot v1\nfn on_tick() {\n\tset_thrust(0.42, 0.0, 0.0, 0.0, 0.0)\n}\n"
	ui._code_edit.text = custom_script
	ui._on_code_edit_text_changed()
	_assert_true(ui.select_v2_level("E02"), "Switching to unlocked E02 must succeed")
	_assert_eq(ui.get_code_text(), custom_script, "Switching from E01 to E02 must preserve custom script verbatim")
	_assert_eq(ui.get_save_manager_v2().get_saved_script("E02"), custom_script, "Active custom script must persist to unlocked E02 draft in normal mode")

	# Act 2: Enable Sandbox and switch to locked EX05 -> custom script preserved verbatim without leaking EX05 draft to save_v2
	ui.set_sandbox_unlock_active(true)
	_assert_true(ui.select_v2_level("EX05"), "Switching to EX05 in Sandbox mode must succeed")
	_assert_eq(ui.get_code_text(), custom_script, "Switching to EX05 in Sandbox must preserve custom script verbatim")
	_assert_eq(ui.get_save_manager_v2().get_saved_script("EX05"), "", "Sandbox switch to locked EX05 must not write draft to save_v2")

	# Act 3: Clicking Starter explicitly resets editor to the current level's starter template
	ui._on_load_template_pressed()
	_assert_eq(ui.get_code_text(), StarterTemplate.get_template_for_level("EX05"), "Starter button must explicitly reset editor to current level starter template")

	# Act 4: Reloading MainUi from disk in normal mode restores persisted custom script on E01
	tree_root.remove_child(ui)
	ui.free()
	var ui_reloaded: Control = MainUiScene.instantiate()
	ui_reloaded.set_save_v2_path(save_path, v1_path)
	tree_root.add_child(ui_reloaded)
	_assert_eq(ui_reloaded.get_code_text(), custom_script, "Reloading MainUi in normal mode must restore persisted custom script")

	tree_root.remove_child(ui_reloaded)
	ui_reloaded.free()
	_cleanup_paths([save_path, v1_path])
