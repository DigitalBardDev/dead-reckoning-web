extends RefCounted

const MainUiScene = preload("res://scenes/ui/main_ui.tscn")
const StarterTemplate = preload("res://core/sim/starter_template.gd")
const LevelDefinitions = preload("res://core/sim/level_definitions.gd")
const WindModel = preload("res://core/sim/wind_model.gd")
const SimState = preload("res://core/sim/simulation_state.gd")
const Scoring = preload("res://core/sim/scoring.gd")
const ScoreVerifier = preload("res://core/sim/score_verifier.gd")
const WebBridgeScript = preload("res://core/sim/web_bridge.gd")
const RunReceipt = preload("res://core/sim/run_receipt.gd")
const PersonalBests = preload("res://core/sim/personal_bests.gd")
const GameCameraScript = preload("res://scenes/ui/game_camera.gd")
const MainUiScript = preload("res://scenes/ui/main_ui.gd")
const WindFieldOverlayScript = preload("res://scenes/ui/wind_field_overlay.gd")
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
	_run_test("gravity_indicator_and_wind_hud_formatting", func(): _test_gravity_indicator_and_wind_hud_formatting(tree_root))
	_run_test("wind_field_grid_overlay_across_levels", func(): _test_wind_field_grid_overlay_across_levels(tree_root))
	_run_test("debug_terminal_preserves_early_flight_logs", func(): _test_debug_terminal_preserves_early_flight_logs(tree_root))
	_run_test("web_bridge_qa_contract_and_negative_paths", _test_web_bridge_qa_contract_and_negative_paths)
	_run_test("run_receipt_formatting_parsing_and_negative_paths", _test_run_receipt_formatting_parsing_and_negative_paths)
	_run_test("receipt_dr1_rough_landing_v2_fuel_and_schema", _test_receipt_dr1_rough_landing_v2_fuel_and_schema)
	_run_test("personal_bests_save_load_ranking_and_corrupt_recovery", _test_personal_bests_save_load_ranking_and_corrupt_recovery)
	_run_test("main_ui_receipt_copy_inline_verify_load_and_pb", func(): _test_main_ui_receipt_copy_inline_verify_load_and_pb(tree_root))
	_run_test("main_ui_mounts_wires_qa_bridge_and_verifies_run", func(): _test_main_ui_mounts_wires_qa_bridge_and_verifies_run(tree_root))
	_run_test("pass1_hud_layout_drawers_and_readability", func(): _test_pass1_hud_layout_drawers_and_readability(tree_root))
	_run_test("pass2_bottom_bar_editor_ergonomics_and_modals", func(): _test_pass2_bottom_bar_editor_ergonomics_and_modals(tree_root))
	_run_test("pass3_procedural_starfield_and_hazard_visuals", func(): _test_pass3_procedural_starfield_and_hazard_visuals(tree_root))
	_run_test("step3_cave_turret_corridor_visuals_and_1152_layout", func(): _test_step3_cave_turret_corridor_visuals_and_1152_layout(tree_root))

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
	var tmp_save: String = "user://test_tier1_cam_framing_save_v2.json"
	_remove_user_file(tmp_save)
	var ui: Control = MainUiScene.instantiate()
	_assert_true(ui != null, "MainUi must instantiate for camera framing test")
	if ui == null:
		return
	ui.set_save_v2_path(tmp_save)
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
	_remove_user_file(tmp_save)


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


func _test_gravity_indicator_and_wind_hud_formatting(tree_root: Window) -> void:
	# Arrange & Act 1: Pure formatting checks across all 4 levels and wind directions
	var g_l1: String = MainUiScript.format_gravity_indicator(LevelDefinitions.get_level("calibration", 1001))
	var g_l2: String = MainUiScript.format_gravity_indicator(LevelDefinitions.get_level("crosswind", 2025))
	var g_l3: String = MainUiScript.format_gravity_indicator(LevelDefinitions.get_level("takeoff_obstacle", 3037))
	var g_l4: String = MainUiScript.format_gravity_indicator(LevelDefinitions.get_level("triple_gate", 4049))

	var w_calm: String = MainUiScript.format_wind_indicator(0.0, 0.0)
	var w_right: String = MainUiScript.format_wind_indicator(600.0, 0.0)
	var w_left: String = MainUiScript.format_wind_indicator(-600.0, 0.0)
	var w_up_right: String = MainUiScript.format_wind_indicator(500.0, 500.0)
	var w_down: String = MainUiScript.format_wind_indicator(0.0, -300.0)

	# Assert 1
	_assert_true(g_l1.contains("↓") and g_l1.contains("1.0g"), "L1 gravity indicator must show downward arrow and 1.0g (got %s)" % g_l1)
	_assert_true(g_l2.contains("↓") and g_l2.contains("3.0g"), "L2 gravity indicator must show downward arrow and 3.0g (got %s)" % g_l2)
	_assert_true(g_l3.contains("↓") and g_l3.contains("1.5g"), "L3 gravity indicator must show downward arrow and 1.5g (got %s)" % g_l3)
	_assert_true(g_l4.contains("↓") and g_l4.contains("1.5g"), "L4 gravity indicator must show downward arrow and 1.5g (got %s)" % g_l4)
	_assert_eq(w_calm, "WIND: CALM", "Zero wind formats as CALM")
	_assert_true(w_right.contains("→") and w_right.contains("600 N"), "Rightward wind formats with →")
	_assert_true(w_left.contains("←") and w_left.contains("600 N"), "Leftward wind formats with ←")
	_assert_true(w_up_right.contains("↗"), "Up-right wind formats with ↗")
	_assert_true(w_down.contains("↓") and w_down.contains("300 N"), "Downward wind formats with ↓")

	# Act 2: Mount MainUi and verify live HUD shows level gravity magnitude + direction immediately on load/switch
	var tmp_pb: String = "user://test_tier1_grav_hud_pb.json"
	_remove_user_file(tmp_pb)
	_remove_user_file(tmp_pb + ".save_v2.json")
	var ui: Control = MainUiScene.instantiate()
	_assert_true(ui != null, "MainUi must instantiate for gravity HUD check")
	if ui == null:
		return
	ui.set_personal_bests_path(tmp_pb)
	if tree_root != null:
		tree_root.add_child(ui)

	_assert_true(ui.get_hud_text().contains("GRAV: ↓ 1.0g"), "Initial Level 1 HUD must show GRAV: ↓ 1.0g")
	ui.load_receipt_or_seed_text("crosswind:2025")
	_assert_true(ui.get_hud_text().contains("GRAV: ↓ 3.0g"), "Level 2 HUD must show GRAV: ↓ 3.0g")
	ui.load_receipt_or_seed_text("triple_gate:4049")
	_assert_true(ui.get_hud_text().contains("GRAV: ↓ 1.5g"), "Level 4 HUD must show GRAV: ↓ 1.5g")

	if tree_root != null:
		tree_root.remove_child(ui)
	ui.free()
	_remove_user_file(tmp_pb)
	_remove_user_file(tmp_pb + ".save_v2.json")


func _test_wind_field_grid_overlay_across_levels(tree_root: Window) -> void:
	# Arrange: Mount MainUi and inspect WindFieldOverlay across calm, steady, and localized wind levels
	var tmp_pb: String = "user://test_tier1_wind_overlay_pb.json"
	_remove_user_file(tmp_pb)
	_remove_user_file(tmp_pb + ".save_v2.json")
	var ui: Control = MainUiScene.instantiate()
	_assert_true(ui != null, "MainUi must instantiate for wind overlay check")
	if ui == null:
		return
	ui.set_personal_bests_path(tmp_pb)
	if tree_root != null:
		tree_root.add_child(ui)

	var overlay: Node2D = ui.get_wind_field_overlay()
	_assert_true(overlay != null, "MainUi must mount WindFieldOverlay inside viewport")
	if overlay == null:
		if tree_root != null:
			tree_root.remove_child(ui)
		ui.free()
		_remove_user_file(tmp_pb)
		_remove_user_file(tmp_pb + ".save_v2.json")
		return

	_assert_true(overlay.z_index < 0, "WindFieldOverlay must draw behind terrain, pads, obstacles, and lander")

	# Level 1 (calm): 0 active arrows, >= 20 calm grid cells strictly above ground
	var l1_cfg: Dictionary = ui.get_simulation_controller().get_level_config()
	_assert_eq(overlay.get_active_arrow_count(), 0, "Level 1 calm wind must draw 0 active wind arrows")
	_assert_true(overlay.get_calm_cell_count() >= 20, "Level 1 calm wind must populate grid calm markers")
	for cell in overlay.get_cells():
		var ground_y: float = SimState.sample_terrain_height_at(float(cell["aero_x"]), l1_cfg)
		_assert_true(float(cell["aero_y"]) > ground_y, "Wind grid cells must never appear below terrain")

	# Level 2 (steady crosswind): Active arrows spanning full horizontal & vertical corridor (not only landing pad)
	ui.load_receipt_or_seed_text("crosswind:2025")
	var l2_cells: Array[Dictionary] = overlay.get_cells()
	_assert_true(overlay.get_active_arrow_count() >= 20, "Level 2 steady crosswind must populate >= 20 active arrows")
	_assert_eq(overlay.get_calm_cell_count(), 0, "Level 2 steady crosswind must have 0 calm cells")
	var min_x: float = 1e9
	var max_x: float = -1e9
	var min_y: float = 1e9
	var max_y: float = -1e9
	for cell in l2_cells:
		min_x = minf(min_x, float(cell["aero_x"]))
		max_x = maxf(max_x, float(cell["aero_x"]))
		min_y = minf(min_y, float(cell["aero_y"]))
		max_y = maxf(max_y, float(cell["aero_y"]))
		_assert_true(float(cell["length"]) > 14.0 and float(cell["alpha"]) >= 0.22, "Active wind arrows must scale length and opacity")
	_assert_true((max_x - min_x) >= 900.0, "Wind field grid must span across flight corridor horizontally (span=%.1f)" % (max_x - min_x))
	_assert_true((max_y - min_y) >= 200.0, "Wind field grid must span multiple vertical altitude rows (span=%.1f)" % (max_y - min_y))

	# Level 4 (localized wind): Both active arrows inside wind zone AND calm cells outside, plus deterministic time update
	ui.load_receipt_or_seed_text("triple_gate:4049")
	var l4_t0_cells: Array[Dictionary] = overlay.get_cells()
	_assert_true(overlay.get_active_arrow_count() >= 6, "Level 4 localized wind zone must render active directional arrows")
	_assert_true(overlay.get_calm_cell_count() >= 20, "Level 4 outside localized wind zone must render calm cells")

	overlay.update_time(2.5, true)
	var l4_t25_cells: Array[Dictionary] = overlay.get_cells()
	var changed_vector: bool = false
	for i in range(mini(l4_t0_cells.size(), l4_t25_cells.size())):
		if not bool(l4_t0_cells[i]["is_calm"]):
			var v0: Vector2 = l4_t0_cells[i]["wind_aero"]
			var v1: Vector2 = l4_t25_cells[i]["wind_aero"]
			if v0.distance_to(v1) > 1.0:
				changed_vector = true
				break
	_assert_true(changed_vector, "Localized wind grid arrows must reflect time-varying gusts deterministically")

	# Repeatability check: re-sampling at t=0 yields identical grid output
	overlay.update_time(0.0, true)
	var l4_t0_repeat: Array[Dictionary] = overlay.get_cells()
	_assert_eq(l4_t0_cells.size(), l4_t0_repeat.size(), "Wind grid cell count must be deterministic")
	if not l4_t0_cells.is_empty():
		_assert_eq(l4_t0_cells[0]["wind_aero"], l4_t0_repeat[0]["wind_aero"], "Wind grid vectors must be deterministic")

	# Verify vertical/diagonal directional state, shear across vertical rows, and calm state on harder levels
	var diag_or_vert_seed: int = -1
	var calm_l4_seed: int = -1
	for s in range(1, 61):
		var clvl: Dictionary = LevelDefinitions.get_level("triple_gate", s)
		var cwm = WindModel.new()
		cwm.configure(clvl["wind_mode"], s, "triple_gate", clvl)
		var cst: String = cwm.get_direction_state()
		if diag_or_vert_seed < 0 and cst in [WindModel.DIR_UP, WindModel.DIR_DOWN, WindModel.DIR_UP_LEFT, WindModel.DIR_UP_RIGHT, WindModel.DIR_DOWN_LEFT, WindModel.DIR_DOWN_RIGHT]:
			diag_or_vert_seed = s
		if calm_l4_seed < 0 and cst == WindModel.DIR_CALM:
			calm_l4_seed = s
		if diag_or_vert_seed > 0 and calm_l4_seed > 0:
			break
	_assert_true(diag_or_vert_seed > 0 and calm_l4_seed > 0, "Must locate vertical/diagonal and calm Level 4 seeds")

	if diag_or_vert_seed > 0:
		ui.load_receipt_or_seed_text("triple_gate:%d" % diag_or_vert_seed)
		var found_vertical_angle: bool = false
		var found_shear_diff: bool = false
		var by_x: Dictionary = {}
		for cell in overlay.get_cells():
			if not bool(cell["is_calm"]):
				if absf(sin(float(cell["angle"]))) > 0.35:
					found_vertical_angle = true
				var xk: int = int(round(float(cell["aero_x"])))
				if not by_x.has(xk):
					by_x[xk] = cell["wind_aero"]
				elif Vector2(by_x[xk]).distance_to(Vector2(cell["wind_aero"])) > 10.0:
					found_shear_diff = true
		_assert_true(found_vertical_angle, "Vertical/diagonal wind state must render clearly angled/vertical arrows in grid")
		_assert_true(found_shear_diff, "Altitude shear must vary arrow vectors across vertical grid rows")

	if calm_l4_seed > 0:
		ui.load_receipt_or_seed_text("triple_gate:%d" % calm_l4_seed)
		_assert_eq(overlay.get_active_arrow_count(), 0, "Calm Level 4 seed must render 0 active wind arrows")
		_assert_true(overlay.get_calm_cell_count() >= 20, "Calm Level 4 seed must render calm grid cells")

	if tree_root != null:
		tree_root.remove_child(ui)
	ui.free()
	_remove_user_file(tmp_pb)
	_remove_user_file(tmp_pb + ".save_v2.json")


func _test_debug_terminal_preserves_early_flight_logs(tree_root: Window) -> void:
	# Arrange: Script emits 1 debug() entry every tick for 200 ticks (exceeding the legacy 64-line cap)
	var tmp_save: String = "user://test_tier1_dbg_logs_save_v2.json"
	_remove_user_file(tmp_save)
	var ui: Control = MainUiScene.instantiate()
	_assert_true(ui != null, "MainUi must instantiate for debug log retention test")
	if ui == null:
		return
	ui.set_save_v2_path(tmp_save)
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
	_assert_true(ui.load_receipt_or_seed_text("calibration:1001")["ok"], "Select calibration before loading debug retention script")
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
	_remove_user_file(tmp_save)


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
	var js_seed_zero: Variant = JSON.parse_string(bridge._js_on_start_run(["calibration", 0, "autopilot"]))
	_assert_true(js_seed_zero is Dictionary and bool(js_seed_zero["ok"]) and int(js_seed_zero["seed"]) == 0, "WebBridge JS start_run must preserve seed 0")
	var js_seed_default: Variant = JSON.parse_string(bridge._js_on_start_run(["calibration"]))
	_assert_true(js_seed_default is Dictionary and bool(js_seed_default["ok"]) and int(js_seed_default["seed"]) == -1, "WebBridge JS start_run must default omitted seed to -1")
	_assert_eq(bridge.qa_verify_score()["verdict"], ScoreVerifier.RESULT_VERIFIED, "Configured verify_score must return VERIFIED")
	var parsed: Variant = JSON.parse_string(bridge.qa_get_result_json())
	_assert_true(parsed is Dictionary, "qa_get_result_json must return valid JSON object")
	if parsed is Dictionary:
		_assert_eq(parsed["status"], "LANDED", "Parsed QA JSON status")
		_assert_eq(int(parsed["score"]), 912, "Parsed QA JSON score")


func _remove_user_file(user_path: String) -> void:
	if FileAccess.file_exists(user_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(user_path))


func _test_run_receipt_formatting_parsing_and_negative_paths() -> void:
	# Arrange
	var full_hash: String = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
	var summary: Dictionary = {
		"level_id": "triple_gate",
		"seed": 4049,
		"mode": "autopilot",
		"status": Scoring.STATUS_LANDED,
		"display_status": "LANDED",
		"tick": 3809,
		"fuel_remaining": 179.4,
		"initial_fuel": 252.0,
		"hull_damage": 0.0,
		"score": 650,
		"run_hash": full_hash,
	}
	var verified_dict: Dictionary = {
		"verdict": ScoreVerifier.RESULT_VERIFIED,
		"verified": true,
		"reasons": [],
		"reported": {"status": "LANDED", "score": 650, "tick": 3809, "run_hash": full_hash},
		"replayed": {"status": "LANDED", "score": 650, "tick": 3809, "run_hash": full_hash},
	}
	var mismatch_dict: Dictionary = {
		"verdict": ScoreVerifier.RESULT_MISMATCH,
		"verified": false,
		"reasons": ["Score mismatch: reported 999, replayed 650."],
		"reported": {"status": "LANDED", "score": 999, "tick": 3809, "run_hash": full_hash},
		"replayed": {"status": "LANDED", "score": 650, "tick": 3809, "run_hash": full_hash},
	}

	# Act
	var receipt: String = RunReceipt.format_receipt(summary, verified_dict)
	var parsed_receipt: Dictionary = RunReceipt.parse_receipt_or_seed(receipt, "calibration")
	var parsed_compact: Dictionary = RunReceipt.parse_receipt_or_seed("level_4:4049", "calibration")
	var parsed_seed_only: Dictionary = RunReceipt.parse_receipt_or_seed("2025", "crosswind")
	var parsed_kv: Dictionary = RunReceipt.parse_receipt_or_seed("level_id=takeoff_obstacle seed=3037 mode=manual", "calibration")
	var proof_ok: String = RunReceipt.format_verification_proof(verified_dict, summary)
	var proof_bad: String = RunReceipt.format_verification_proof(mismatch_dict, summary)
	var proof_pending: String = RunReceipt.format_verification_proof({}, summary)

	# Negative paths
	var bad_empty: Dictionary = RunReceipt.parse_receipt_or_seed("   ", "calibration")
	var bad_level: Dictionary = RunReceipt.parse_receipt_or_seed("unknown_level:123", "calibration")
	var bad_seed_oob: Dictionary = RunReceipt.parse_receipt_or_seed("triple_gate:9999999", "calibration")
	var bad_seed_alpha: Dictionary = RunReceipt.parse_receipt_or_seed("triple_gate:abc", "calibration")
	var bad_mode: Dictionary = RunReceipt.parse_receipt_or_seed("level_id=triple_gate seed=4049 mode=invalid", "calibration")
	var bad_overflow_bare: Dictionary = RunReceipt.parse_receipt_or_seed("18446744073709551617", "calibration")
	var bad_overflow_pair: Dictionary = RunReceipt.parse_receipt_or_seed("triple_gate:18446744073709551617", "calibration")
	var seed_zero_pair: Dictionary = RunReceipt.parse_receipt_or_seed("triple_gate:0", "calibration")

	# Assert
	_assert_true(receipt.contains("run_hash: " + full_hash), "Receipt must include full 64-char run_hash without truncation")
	_assert_true(receipt.contains("level_id: triple_gate"), "Receipt must include level_id")
	_assert_true(receipt.contains("seed: 4049"), "Receipt must include seed")
	_assert_true(receipt.contains("ticks: 3809"), "Receipt must include tick count")
	_assert_true(receipt.contains("fuel: 179.4000 / 252.0000"), "Receipt must include fuel remaining and initial fuel")
	_assert_true(receipt.contains("hull_damage: 0.0000%"), "Receipt must include hull damage")
	_assert_true(receipt.contains("score: 650 / 1000"), "Receipt must include score")
	_assert_true(receipt.contains("verification: VERIFIED"), "Receipt must include verification status")

	_assert_true(parsed_receipt["ok"], "Full receipt must round-trip parse cleanly")
	_assert_eq(parsed_receipt["level_id"], "triple_gate", "Parsed receipt level_id")
	_assert_eq(int(parsed_receipt["seed"]), 4049, "Parsed receipt seed")
	_assert_eq(parsed_receipt["mode"], "autopilot", "Parsed receipt mode")
	_assert_eq(parsed_receipt["run_hash"], full_hash, "Parsed receipt preserves full run_hash")

	_assert_true(parsed_compact["ok"], "Compact level:seed alias must parse cleanly")
	_assert_eq(parsed_compact["level_id"], "triple_gate", "Alias level_4 resolves to triple_gate")
	_assert_eq(int(parsed_compact["seed"]), 4049, "Compact seed parsed")

	_assert_true(parsed_seed_only["ok"], "Bare numeric seed must parse with fallback level")
	_assert_eq(parsed_seed_only["level_id"], "crosswind", "Bare seed uses fallback level")
	_assert_eq(int(parsed_seed_only["seed"]), 2025, "Bare seed value")

	_assert_true(parsed_kv["ok"], "Inline key=value receipt string must parse")
	_assert_eq(parsed_kv["level_id"], "takeoff_obstacle", "Inline level_id parsed")
	_assert_eq(int(parsed_kv["seed"]), 3037, "Inline seed parsed")
	_assert_eq(parsed_kv["mode"], "manual", "Inline mode parsed")

	_assert_true(proof_ok.contains("VERIFIED") and proof_ok.contains("3809 ticks"), "Inline proof must display VERIFIED and re-verified tick count")
	_assert_true(proof_bad.contains("MISMATCH") and proof_bad.contains("Score mismatch"), "Inline mismatch proof must display MISMATCH and reason")
	_assert_true(proof_pending.contains("PENDING"), "Empty verification dict must format as PENDING")

	_assert_true(not bad_empty["ok"], "Empty input must fail parse")
	_assert_true(not bad_level["ok"], "Unknown level must fail parse")
	_assert_true(not bad_seed_oob["ok"], "Out-of-range seed must fail parse")
	_assert_true(not bad_seed_alpha["ok"], "Non-numeric seed must fail parse")
	_assert_true(not bad_mode["ok"], "Unrecognized receipt mode must fail parse loudly")
	_assert_true(not bad_overflow_bare["ok"], "64-bit integer overflow bare seed must fail parse")
	_assert_true(not bad_overflow_pair["ok"], "64-bit integer overflow pair seed must fail parse")
	_assert_true(seed_zero_pair["ok"] and int(seed_zero_pair["seed"]) == 0, "Seed 0 must parse validly")


func _test_receipt_dr1_rough_landing_v2_fuel_and_schema() -> void:
	# Arrange: v2 EX05 rough landing with 700.0 fuel cap and omitted capability_mask
	var full_hash: String = "fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210"
	var summary: Dictionary = {
		"level_id": "EX05",
		"seed": 505,
		"mode": "autopilot",
		"status": Scoring.STATUS_LANDED,
		"display_status": "ROUGH LANDING",
		"tick": 2400,
		"fuel_remaining": 312.3456,
		"initial_fuel": 700.0,
		"hull_damage": 4.25,
		"score": 710,
		"run_hash": full_hash,
	}
	var receipt: String = RunReceipt.format_receipt(summary, {"verdict": ScoreVerifier.RESULT_VERIFIED})

	# Assert 1: Canonical status LANDED (never ROUGH LANDING), 4-decimal precision, and v2 DEFAULT_MASK=1
	_assert_true(receipt.contains("status: LANDED"), "Receipt must emit canonical status LANDED for rough landings")
	_assert_true(not receipt.contains("status: ROUGH LANDING"), "Receipt must not emit display_status ROUGH LANDING")
	_assert_true(receipt.contains("fuel: 312.3456 / 700.0000"), "Receipt must format fuel with 4 decimals and support 700.0 v2 cap")
	_assert_true(receipt.contains("hull_damage: 4.2500%"), "Receipt must format hull_damage with 4 decimals")
	_assert_true(receipt.contains("capability_mask: 1 "), "v2 receipt with omitted capability_mask must default to DEFAULT_MASK (1)")

	# Assert 2: Round-trip parse validates [DR1], normalizes ROUGH LANDING, accepts 700.0 fuel, rejects >700.0 and bad version
	var parsed: Dictionary = RunReceipt.parse_receipt_or_seed(receipt, "E01")
	_assert_true(bool(parsed["ok"]), "v2 EX05 receipt with 700.0 fuel must round-trip parse cleanly")
	_assert_eq(str(parsed.get("status", "")), "LANDED", "Parsed receipt status must be LANDED")
	_assert_eq(int(parsed.get("capability_mask", -1)), 1, "Parsed v2 receipt capability_mask must be 1")

	var rough_raw: String = receipt.replace("status: LANDED", "status: ROUGH LANDING")
	var parsed_rough: Dictionary = RunReceipt.parse_receipt_or_seed(rough_raw, "E01")
	_assert_true(bool(parsed_rough["ok"]) and str(parsed_rough.get("status", "")) == "LANDED", "Parser must normalize ROUGH LANDING to LANDED")

	var bad_ver: Dictionary = RunReceipt.parse_receipt_or_seed(receipt.replace("[DR1]", "[DR9]"), "E01")
	_assert_true(not bool(bad_ver["ok"]), "Parser must reject unsupported receipt version header [DR9]")

	var over_fuel: Dictionary = RunReceipt.parse_receipt_or_seed(receipt.replace("312.3456 / 700.0000", "312.3456 / 701.0000"), "E01")
	_assert_true(not bool(over_fuel["ok"]), "Parser must reject v2 initial_fuel exceeding MAX_INITIAL_FUEL_V2 (700.0)")

	# Assert 3: Consistent schema including capability_mask across seed and challenge parse branches
	var seed_v2: Dictionary = RunReceipt.parse_receipt_or_seed("101", "E01")
	var chal_v2: Dictionary = RunReceipt.parse_receipt_or_seed("E01:101", "E01")
	var chal_v1: Dictionary = RunReceipt.parse_receipt_or_seed("triple_gate:4049", "E01")
	_assert_true(seed_v2.has("capability_mask") and int(seed_v2["capability_mask"]) == 1, "v2 seed parse branch must include DEFAULT_MASK")
	_assert_true(chal_v2.has("capability_mask") and int(chal_v2["capability_mask"]) == 1, "v2 challenge parse branch must include DEFAULT_MASK")
	_assert_true(chal_v1.has("capability_mask") and int(chal_v1["capability_mask"]) == 255, "v1 challenge parse branch must preserve ALL_MASK")


func _test_personal_bests_save_load_ranking_and_corrupt_recovery() -> void:
	# Arrange: Isolated temp file under user://
	var tmp_path: String = "user://test_tier1_personal_bests_isolated.json"
	_remove_user_file(tmp_path)

	# Act 1: Missing file -> clean empty default store
	var store_empty = PersonalBests.new(tmp_path)
	_assert_true(not store_empty.was_recovered_from_corrupt_file(), "Missing PB file must not flag corruption")
	_assert_true(store_empty.get_level_mode_best("triple_gate", "autopilot").is_empty(), "Missing PB file returns empty best")

	# Act 2: Non-landed run must NOT be recorded
	var crashed: Dictionary = store_empty.record_run({
		"level_id": "triple_gate", "mode": "autopilot", "seed": 4049,
		"status": Scoring.STATUS_DESTROYED, "score": 0, "tick": 500,
		"fuel_remaining": 100.0, "initial_fuel": 252.0, "hull_damage": 100.0, "run_hash": "dead",
	})
	_assert_true(not bool(crashed["recorded"]), "DESTROYED run must not record as personal best")

	# Act 3: Record landed run, verify ranking & persistence across fresh reload
	var base_run: Dictionary = {
		"level_id": "triple_gate", "mode": "autopilot", "seed": 4049,
		"status": Scoring.STATUS_LANDED, "score": 650, "tick": 3809,
		"fuel_remaining": 179.4, "initial_fuel": 252.0, "hull_damage": 0.0, "run_hash": "aaaa",
	}
	var r1: Dictionary = store_empty.record_run(base_run, {"verdict": "VERIFIED"})
	var worse_run: Dictionary = base_run.duplicate()
	worse_run["score"] = 610
	var r_worse: Dictionary = store_empty.record_run(worse_run, {"verdict": "VERIFIED"})
	var faster_tie: Dictionary = base_run.duplicate()
	faster_tie["tick"] = 3500
	faster_tie["run_hash"] = "bbbb"
	var r_tie: Dictionary = store_empty.record_run(faster_tie, {"verdict": "VERIFIED"})

	var mismatch_high: Dictionary = base_run.duplicate()
	mismatch_high["score"] = 999
	var r_mismatch: Dictionary = store_empty.record_run(mismatch_high, {"verdict": "MISMATCH"})

	var unverified_high: Dictionary = base_run.duplicate()
	unverified_high["score"] = 990
	var r_unverified: Dictionary = store_empty.record_run(unverified_high, {"verdict": "UNVERIFIED"})

	var store_reloaded = PersonalBests.new(tmp_path)
	var loaded_lm: Dictionary = store_reloaded.get_level_mode_best("triple_gate", "autopilot")
	var loaded_seed: Dictionary = store_reloaded.get_seed_best("triple_gate", "autopilot", 4049)

	_assert_true(bool(r1["is_new_level_best"]) and bool(r1["is_new_seed_best"]), "Initial landed run must set level and seed PB")
	_assert_true(not bool(r_worse["recorded"]), "Lower score must not overwrite PB")
	_assert_true(bool(r_tie["is_new_level_best"]), "Equal score with fewer ticks must beat existing PB")
	_assert_true(not bool(r_mismatch["recorded"]), "MISMATCH run must never be recorded as PB")
	_assert_true(not bool(r_unverified["recorded"]), "UNVERIFIED higher-score run must never overwrite VERIFIED PB")
	_assert_eq(int(loaded_lm.get("best_score", -1)), 650, "Reloaded PB score must persist")
	_assert_eq(int(loaded_lm.get("fewest_ticks", -1)), 3500, "Reloaded PB fewest_ticks must persist")
	_assert_eq(str(loaded_seed.get("run_hash", "")), "bbbb", "Reloaded seed PB run_hash must persist")
	_assert_true(bool(loaded_lm.get("verified", false)), "Reloaded PB verified status must persist")

	# Act 4: Corrupt JSON recovery
	var f_bad: FileAccess = FileAccess.open(tmp_path, FileAccess.WRITE)
	f_bad.store_string("{corrupt json !!!")
	f_bad.close()
	var store_corrupt = PersonalBests.new(tmp_path)
	_assert_true(store_corrupt.was_recovered_from_corrupt_file(), "Invalid JSON must trigger safe recovery")
	_assert_true(store_corrupt.get_level_mode_best("triple_gate", "autopilot").is_empty(), "Corrupt JSON must yield safe empty PB store")

	# Act 5: Schema mismatch recovery
	var f_schema: FileAccess = FileAccess.open(tmp_path, FileAccess.WRITE)
	f_schema.store_string(JSON.stringify({"schema_version": 999, "by_level_mode": {}, "by_seed": {}}))
	f_schema.close()
	var store_schema = PersonalBests.new(tmp_path)
	_assert_true(store_schema.was_recovered_from_corrupt_file(), "Unsupported schema version must recover safely")

	# Teardown
	_remove_user_file(tmp_path)


func _test_main_ui_receipt_copy_inline_verify_load_and_pb(tree_root: Window) -> void:
	# Arrange: Mount MainUi with isolated PB file
	var tmp_pb: String = "user://test_tier1_main_ui_pb.json"
	_remove_user_file(tmp_pb)
	_remove_user_file(tmp_pb + ".save_v2.json")

	var ui: Control = MainUiScene.instantiate()
	_assert_true(ui != null, "MainUi must instantiate for receipt and PB test")
	if ui == null:
		return
	if tree_root != null:
		tree_root.add_child(ui)
	ui.set_personal_bests_path(tmp_pb)

	var bridge = ui.get_web_bridge()
	var ctrl: Node2D = ui.get_simulation_controller()
	_assert_true(ui.load_receipt_or_seed_text("calibration:1001")["ok"], "Select calibration before loading L1 starter")
	_assert_true(bridge.qa_load_script(StarterTemplate.LEVEL_1_STARTER)["ok"], "L1 starter compiles")
	_assert_true(bridge.qa_start_run("calibration", 1001, "autopilot")["ok"], "L1 run starts")

	# Act 1: Run Level 1 to LANDED
	for _t in range(LevelDefinitions.MAX_TICKS + 1):
		if not ctrl.is_running():
			break
		ctrl.step_one_tick()

	var summary: Dictionary = ctrl.get_run_summary()
	var expected_hash: String = str(summary["run_hash"])
	var expected_ticks: int = int(summary["tick"])
	var modal_after_finish: Dictionary = ui.get_summary_modal_state()

	# Act 2: Trigger inline Verify Score and Copy Receipt
	var inline_ver: Dictionary = ui.verify_last_run_inline()
	var copied_receipt: String = ui.copy_last_run_receipt()
	var modal_after_copy: Dictionary = ui.get_summary_modal_state()

	# Act 3: Load shared challenge receipt & invalid receipt
	var load_l4: Dictionary = ui.load_receipt_or_seed_text("triple_gate:4049")
	var cfg_after_l4: Dictionary = ctrl.get_level_config()
	var load_roundtrip: Dictionary = ui.load_receipt_or_seed_text(copied_receipt)
	var cfg_after_rt: Dictionary = ctrl.get_level_config()
	var load_invalid: Dictionary = ui.load_receipt_or_seed_text("invalid_level:abc")

	# Assert
	_assert_true(bool(modal_after_finish["visible"]), "Summary modal must appear on run finish")
	_assert_eq(str(modal_after_finish["full_hash"]), expected_hash, "Summary modal must display full 64-char run_hash without truncation")
	_assert_eq(expected_hash.length(), 64, "SHA-256 run_hash must be 64 hex chars")
	_assert_eq(str(inline_ver["verdict"]), ScoreVerifier.RESULT_VERIFIED, "Inline Verify Score must return VERIFIED")
	_assert_true(
		str(modal_after_copy["verify_details"]).contains("VERIFIED") and str(modal_after_copy["verify_details"]).contains("%d ticks" % expected_ticks),
		"Inline verification details must display VERIFIED and exact re-verified tick count inside modal"
	)
	_assert_eq(str(modal_after_copy["feedback_text"]), "Receipt copied to clipboard", "Copy Receipt must show inline clipboard feedback")
	_assert_true(copied_receipt.contains("run_hash: " + expected_hash), "Copied receipt must contain full run_hash")
	_assert_true(copied_receipt.contains("verification: VERIFIED"), "Copied receipt must contain verification status")
	_assert_true(str(modal_after_finish["pb_text"]).contains("NEW LEVEL PERSONAL BEST"), "First landed run must report new personal best in modal")
	_assert_true(str(modal_after_copy["pb_text"]).contains("NEW LEVEL PERSONAL BEST"), "Clicking Verify Score must preserve NEW LEVEL PERSONAL BEST banner")
	_assert_true(ui.get_personal_best_label_text().contains("VERIFIED"), "Left-pane PB label must surface verified personal best")

	_assert_true(load_l4["ok"], "Loading 'triple_gate:4049' must succeed")
	_assert_eq(str(cfg_after_l4["level_id"]), "triple_gate", "Loading challenge switches level to triple_gate")
	_assert_eq(int(cfg_after_l4["seed"]), 4049, "Loading challenge sets seed to 4049")
	_assert_true(not bool(ui.get_summary_modal_state()["visible"]), "Loading a receipt/seed must hide stale summary modal")
	_assert_eq(bridge.qa_verify_score()["verdict"], ScoreVerifier.RESULT_MISMATCH, "Verifying after loading preview must return MISMATCH")
	_assert_true(load_roundtrip["ok"], "Loading full copied receipt must succeed")
	_assert_eq(str(cfg_after_rt["level_id"]), "calibration", "Loading full receipt restores calibration level")
	_assert_eq(int(cfg_after_rt["seed"]), 1001, "Loading full receipt restores seed 1001")
	_assert_true(not load_invalid["ok"], "Malformed receipt input must be rejected cleanly")

	# Verify focused text input suppresses manual keyboard thrust
	_assert_true(bridge.qa_start_run("calibration", 1001, "manual")["ok"], "Manual run starts for focus guard test")
	var code_edit_node: Control = ui._code_edit
	code_edit_node.grab_focus()
	Input.action_press("thrust_up")
	ctrl.step_one_tick()
	var focused_cmd: Dictionary = ctrl.build_verification_record()["input_log"][0]
	code_edit_node.release_focus()
	ctrl.step_one_tick()
	var unfocused_cmd: Dictionary = ctrl.build_verification_record()["input_log"][1]
	Input.action_release("thrust_up")
	_assert_true(float(focused_cmd["up"]) == 0.0, "Focused CodeEdit must suppress manual thrust_up key polling")
	_assert_true(float(unfocused_cmd["up"]) == 1.0, "Unfocused manual flight must restore full thrust_up polling")

	# Teardown
	if tree_root != null:
		tree_root.remove_child(ui)
	ui.free()
	_remove_user_file(tmp_pb)
	_remove_user_file(tmp_pb + ".save_v2.json")


func _test_main_ui_mounts_wires_qa_bridge_and_verifies_run(tree_root: Window) -> void:
	# Arrange & Act
	var tmp_pb: String = "user://test_tier1_qa_bridge_pb.json"
	_remove_user_file(tmp_pb)
	_remove_user_file(tmp_pb + ".save_v2.json")
	var ui: Control = MainUiScene.instantiate()
	_assert_true(ui != null, "MainUi scene must instantiate")
	if ui == null:
		return

	if tree_root != null:
		tree_root.add_child(ui)
	ui.set_personal_bests_path(tmp_pb)

	var bridge = ui.get_web_bridge()
	var ctrl: Node2D = ui.get_simulation_controller()

	# Assert initial UI + QA readiness
	_assert_true(bridge.qa_is_ready(), "Mounted MainUi must mark QA bridge ready")
	_assert_true(ui.get_code_text().contains("fn on_tick()"), "MainUi must preload starter template")

	# Test QA load_script invalid & valid paths
	var invalid_res: Dictionary = bridge.qa_load_script("fn on_tick() {\n\tlet bad = +\n}")
	_assert_true(not invalid_res["ok"], "QA load_script must reject invalid syntax")
	_assert_true(invalid_res["errors"].size() >= 1, "QA load_script must report syntax error")

	_assert_true(ui.load_receipt_or_seed_text("takeoff_obstacle:3037")["ok"], "Select takeoff_obstacle before loading L3 starter")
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
	_remove_user_file(tmp_pb)
	_remove_user_file(tmp_pb + ".save_v2.json")


func _test_pass1_hud_layout_drawers_and_readability(tree_root: Window) -> void:
	# Arrange
	var tmp_save: String = "user://test_tier1_pass1_layout_save_v2.json"
	_remove_user_file(tmp_save)
	var ui: Control = MainUiScene.instantiate()
	_assert_true(ui != null, "MainUi must instantiate for Pass 1 layout test")
	if ui == null:
		return
	ui.set_save_v2_path(tmp_save)
	if tree_root != null:
		tree_root.add_child(ui)

	var hud: Control = ui.get_flight_hud()
	var ctrl: Node2D = ui.get_simulation_controller()
	_assert_true(hud != null, "MainUi must mount FlightHud inside flight viewport")
	if hud == null:
		if tree_root != null:
			tree_root.remove_child(ui)
		ui.free()
		_remove_user_file(tmp_save)
		return

	# Act 1: Collapse editor drawer and verify mission/level/mode/panel controls stay accessible
	ui.set_editor_open(false)
	var editor_closed_accessible: bool = (
		ui._tier_select.is_visible_in_tree()
		and ui._level_select.is_visible_in_tree()
		and ui._mode_select.is_visible_in_tree()
		and ui._seed_spin.is_visible_in_tree()
		and ui._upgrades_btn.is_visible_in_tree()
		and ui._leaderboard_btn.is_visible_in_tree()
		and ui._save_json_btn.is_visible_in_tree()
		and ui._pb_label.is_visible_in_tree()
		and ui._v2_status_label.is_visible_in_tree()
	)
	ui.set_editor_open(true)

	# Act 2: Toggle collapsible console drawer while logging to buffer
	ui._push_console("[TEST] Pass1 console retention check")
	ui.set_console_open(false)
	var console_closed_state: bool = not ui.is_console_open()
	var lines_while_closed: Array[String] = ui.get_console_lines()
	ui.set_console_open(true)
	var console_reopened_state: bool = ui.is_console_open()

	# Act 3: Verify sandbox badge and attitude dial on directional wall-pad level (H01)
	var sandbox_hidden_default: bool = not ui._sandbox_badge.visible
	ui.set_sandbox_unlock_active(true)
	var sandbox_visible_when_active: bool = ui._sandbox_badge.visible
	_assert_true(ui.select_v2_level("H01"), "H01 selectable under sandbox unlock")
	var metrics: Dictionary = hud.get_layout_metrics()

	# Check manual hint pill visibility tracks mode cleanly
	ui._mode_select.select(0)
	ui._on_mode_selected(0)
	var manual_hint_shown: bool = bool(hud.get_layout_metrics()["manual_hint_visible"])
	ui._mode_select.select(1)
	ui._on_mode_selected(1)
	var manual_hint_hidden: bool = not bool(hud.get_layout_metrics()["manual_hint_visible"])

	# Inspect lander orientation visuals & landing pad approach cue
	var lander: RigidBody2D = ctrl.get_lander()
	var has_craft_orientation_cues: bool = (
		lander != null
		and lander.get_node_or_null("Visuals/NoseBeacon") != null
		and lander.get_node_or_null("Visuals/CockpitVisor") != null
		and lander.get_node_or_null("Visuals/HullOutline") != null
	)
	var level_node: Node2D = ctrl._level_node
	var pad_node: Node = level_node.get_node_or_null("LandingPad") if level_node != null else null
	var has_pad_approach_cues: bool = (
		pad_node != null
		and pad_node.get_node_or_null("ApproachLane") != null
		and pad_node.get_node_or_null("ApproachChevron") != null
	)

	# Assert
	_assert_true(editor_closed_accessible, "Level, mode, seed, panel buttons, PB, and v2 status must remain accessible when Editor drawer is closed")
	_assert_true(console_closed_state and console_reopened_state, "Console drawer must collapse and expand cleanly")
	_assert_true("\n".join(lines_while_closed).contains("Pass1 console retention check"), "Collapsing console must retain buffered logs")
	_assert_true(sandbox_hidden_default and sandbox_visible_when_active, "Sandbox badge must reflect sandbox unlock state")
	_assert_eq(int(metrics["mouse_filter"]), Control.MOUSE_FILTER_IGNORE, "FlightHud root must remain mouse-transparent")
	_assert_eq(int(metrics["top_left_mouse_filter"]), Control.MOUSE_FILTER_IGNORE, "Top-left HUD card must remain mouse-transparent")
	_assert_eq(int(metrics["top_right_mouse_filter"]), Control.MOUSE_FILTER_IGNORE, "Top-right HUD cluster must remain mouse-transparent")
	_assert_true(absf(float(metrics["attitude_dial_pad_deg"])) > 45.0, "Attitude dial must track wall-pad orientation on H01")
	_assert_true(is_equal_approx(float(metrics["fuel_bar_value"]), 100.0), "Fuel gauge must start at 100% on level preview")
	_assert_true(is_equal_approx(float(metrics["hull_bar_value"]), 100.0), "Hull integrity gauge must start at 100% on level preview")
	_assert_true(manual_hint_shown and manual_hint_hidden, "Manual controls hint pill must toggle cleanly with Manual/Autopilot mode")
	_assert_true(has_craft_orientation_cues, "Lander visuals must expose NoseBeacon, CockpitVisor, and HullOutline")
	_assert_true(has_pad_approach_cues, "LandingPad must expose ApproachLane and ApproachChevron directional cues")

	# Teardown
	if tree_root != null:
		tree_root.remove_child(ui)
	ui.free()
	_remove_user_file(tmp_save)


func _test_pass2_bottom_bar_editor_ergonomics_and_modals(tree_root: Window) -> void:
	# Arrange
	var tmp_save: String = "user://test_tier1_pass2_ux_save_v2.json"
	_remove_user_file(tmp_save)
	var ui: Control = MainUiScene.instantiate()
	_assert_true(ui != null, "MainUi must instantiate for Pass 2 UX test")
	if ui == null:
		return
	ui.set_save_v2_path(tmp_save)
	if tree_root != null:
		tree_root.add_child(ui)

	# Act 1: Bottom status bar overrun & tooltip sync
	var pb_overrun: int = ui._pb_label.text_overrun_behavior
	var pb_tooltip_matches: bool = ui._pb_label.tooltip_text == ui._pb_label.text
	var v2_tooltip_matches: bool = ui._v2_status_label.tooltip_text == ui._v2_status_label.text

	# Act 2: Editor horizontal scroll default + Wrap toggle + cursor label + inline diagnostic + collapsed console error badge
	var wrap_default_off: bool = not ui.is_code_wrap_enabled()
	ui.set_code_wrap_enabled(true)
	var wrap_toggled_on: bool = ui.is_code_wrap_enabled()
	ui.set_code_wrap_enabled(false)
	var wrap_toggled_off: bool = not ui.is_code_wrap_enabled()
	var cursor_text: String = ui.get_editor_cursor_text()

	ui.set_console_open(false)
	var bridge = ui.get_web_bridge()
	var bad_compile: Dictionary = bridge.qa_load_script("fn on_tick() {\n\tlet bad = +\n}")
	var diag_on_err: String = ui.get_editor_diagnostic_text()
	var collapsed_badge_text: String = ui._console_toggle_btn.text
	ui.set_console_open(true)
	var reopened_badge_text: String = ui._console_toggle_btn.text
	var ok_compile: Dictionary = bridge.qa_load_script("fn on_tick() {\n\tset_thrust(0.2, 0.0, 0.0, 0.0, 0.0)\n}\n")
	var diag_on_ok: String = ui.get_editor_diagnostic_text()

	# Act 3: Upgrades, Save JSON, Leaderboard, and Summary modal hierarchy & bounds
	var panels = ui.get_v2_panels()
	panels.open_upgrades()
	var upg_state: Dictionary = panels.get_panel_layout_state()
	panels.open_save_json()
	var save_state: Dictionary = panels.get_panel_layout_state()
	panels.open_leaderboard()
	var lb_state: Dictionary = panels.get_panel_layout_state()
	panels.close_all()
	var summary_width: float = ui._summary_modal.offset_right - ui._summary_modal.offset_left

	# Assert
	_assert_eq(pb_overrun, TextServer.OVERRUN_TRIM_ELLIPSIS, "Bottom PB label must use ellipsis overrun instead of hard character clipping")
	_assert_true(pb_tooltip_matches, "Bottom PB label tooltip must mirror full PB text")
	_assert_true(v2_tooltip_matches, "Bottom v2 status label tooltip must mirror full status text")
	_assert_true(wrap_default_off and wrap_toggled_on and wrap_toggled_off, "Code editor must default to horizontal scroll and toggle soft wrap cleanly")
	_assert_true(cursor_text.contains("Ln ") and cursor_text.contains("Col "), "Editor status bar must display cursor line/column")
	_assert_true(not bool(bad_compile["ok"]), "Malformed script must fail compile")
	_assert_true(diag_on_err.contains("L2:"), "Editor diagnostic strip must surface compile error line inline")
	_assert_true(collapsed_badge_text.contains("!"), "Collapsed console toggle must badge unread compile/fault errors")
	_assert_true(not reopened_badge_text.contains("!"), "Opening console must clear unread error badge")
	_assert_true(bool(ok_compile["ok"]) and diag_on_ok == "Compiled OK", "Clean compile must reset editor diagnostic strip")
	_assert_true(bool(upg_state["upgrades_visible"]) and int(upg_state["upgrades_card_count"]) == 8, "Upgrades modal must render all 8 capability cards")
	_assert_true(float(upg_state["upgrades_width"]) >= 400.0 and float(upg_state["upgrades_width"]) <= 620.0, "Upgrades modal width must stay responsively bounded")
	_assert_true(bool(save_state["save_visible"]) and bool(lb_state["leaderboard_visible"]), "Save JSON and Leaderboard modals must open cleanly")
	_assert_true(not panels.is_any_panel_open(), "close_all() must close all v2 modal panels")
	_assert_true(summary_width >= 360.0 and summary_width <= 560.0, "Run summary modal width must clamp cleanly inside playfield")
	_assert_true(ui._summary_modal.anchor_top >= 0.0 and ui._summary_modal.anchor_bottom <= 1.0 and ui._summary_modal.offset_bottom <= 0.0, "Run summary modal vertical anchors stay strictly inside playfield")

	# Teardown
	if tree_root != null:
		tree_root.remove_child(ui)
	ui.free()
	_remove_user_file(tmp_save)


func _test_pass3_procedural_starfield_and_hazard_visuals(tree_root: Window) -> void:
	# Arrange
	var tmp_save: String = "user://test_tier1_pass3_visuals_save_v2.json"
	_remove_user_file(tmp_save)
	var ui: Control = MainUiScene.instantiate()
	_assert_true(ui != null, "MainUi must instantiate for Pass 3 procedural visuals test")
	if ui == null:
		return
	ui.set_save_v2_path(tmp_save)
	if tree_root != null:
		tree_root.add_child(ui)

	var stars: Node2D = ui.get_starfield_backdrop()
	var wind_ov: Node2D = ui.get_wind_field_overlay()
	var grav_ov: Node2D = ui.get_gravity_field_overlay()
	var ctrl: Node2D = ui.get_simulation_controller()
	_assert_true(stars != null, "MainUi must mount StarfieldBackdrop inside viewport")
	if stars == null:
		if tree_root != null:
			tree_root.remove_child(ui)
		ui.free()
		_remove_user_file(tmp_save)
		return

	# Act 1: Deterministic per-seed starfield & multi-layer parallax
	stars.set_camera_state(Vector2.ZERO, 1.0, Vector2(800.0, 560.0))
	stars.configure_seed("E01", 101)
	var sum_a1: Dictionary = stars.get_layer_summary()
	stars.configure_seed("E01", 202)
	var sum_b: Dictionary = stars.get_layer_summary()
	stars.configure_seed("E01", 101)
	var sum_a2: Dictionary = stars.get_layer_summary()

	var far_before: Vector2 = stars.compute_layer_star_world_pos(0, 0)
	var near_before: Vector2 = stars.compute_layer_star_world_pos(2, 0)
	stars.set_camera_state(Vector2(200.0, -100.0), 1.0, Vector2(800.0, 560.0))
	var far_after: Vector2 = stars.compute_layer_star_world_pos(0, 0)
	var near_after: Vector2 = stars.compute_layer_star_world_pos(2, 0)
	var far_screen_delta: float = absf((far_after.x - 200.0) - far_before.x)
	var near_screen_delta: float = absf((near_after.x - 200.0) - near_before.x)

	# Act 2: Inspect dense all-hazard EX05 procedural visuals (obstacles, doors, gravity, wind, turrets)
	ui.set_sandbox_unlock_active(true)
	_assert_true(ui.select_v2_level("EX05", 505), "EX05 selectable under sandbox unlock for Pass 3 check")
	var ex05_node: Node2D = ctrl._level_node
	var has_wind_col: bool = ex05_node != null and ex05_node.get_node_or_null("WindZoneOverlay") != null
	var obs_panel_count: int = 0
	var door_vis_count: int = 0
	var turret_vis_count: int = 0
	if ex05_node != null:
		for child in ex05_node.get_children():
			if child.name.begins_with("Obstacle_") and child.get_node_or_null("ObstaclePanelVisual") != null:
				obs_panel_count += 1
			elif child.name.begins_with("TimedDoor_") and child.get_node_or_null("BlastDoorVisual") != null:
				door_vis_count += 1
			elif child.name.begins_with("Turret_") and child.get_node_or_null("TurretEmplacementVisual") != null:
				turret_vis_count += 1

	# Check turret telegraph charge rises right before a firing tick
	var max_telegraph_charge: float = 0.0
	if ex05_node != null and not ex05_node._turret_visuals.is_empty():
		var t0_entry: Dictionary = ex05_node._turret_visuals[0]
		var fire_tick: int = int(t0_entry["initial_delay_ticks"])
		var empty_projs: Array[Dictionary] = []
		var empty_turrets: Array[Dictionary] = []
		ex05_node.update_hazards(maxi(0, fire_tick - 2), empty_projs, {}, empty_turrets)
		var t0_vis = t0_entry["turret_vis"]
		if t0_vis != null:
			max_telegraph_charge = float(t0_vis.charge_ratio)

	# Act 3: Inspect M02 switch beacon + tether
	_assert_true(ui.select_v2_level("M02", 202), "M02 selectable under sandbox unlock for switch beacon check")
	var m02_node: Node2D = ctrl._level_node
	var sw_root: Node = m02_node.get_node_or_null("SwitchTrigger_m02_door_1") if m02_node != null else null
	var has_switch_beacon: bool = (
		sw_root != null
		and sw_root.get_node_or_null("SwitchBeaconVisual") != null
		and sw_root.get_node_or_null("SwitchTether_m02_door_1") != null
	)

	# Assert
	_assert_true(stars.z_index < wind_ov.z_index, "StarfieldBackdrop must draw behind wind and gravity overlays")
	_assert_eq(int(sum_a1["stream_seed"]), int(sum_a2["stream_seed"]), "Starfield stream seed must be deterministic for identical (level_id, seed)")
	_assert_eq(sum_a1["first_star_pos"], sum_a2["first_star_pos"], "Starfield positions must be deterministic for identical (level_id, seed)")
	_assert_true(int(sum_a1["stream_seed"]) != int(sum_b["stream_seed"]), "Different seeds must yield distinct starfield streams")
	_assert_true(not str(sum_a1.get("palette_name", "")).is_empty(), "Procedural sky backdrop must pick a deterministic palette")
	_assert_true(int(sum_a1.get("sky_band_count", 0)) >= 12, "Procedural sky backdrop must render smooth opaque horizon bands")
	_assert_true(int(sum_a1.get("nebula_count", 0)) >= 4 and int(sum_a1.get("ridge_points", 0)) >= 16, "Procedural sky backdrop must generate nebula ribbons and horizon ridge")
	_assert_true(wind_ov.is_static_display() and not wind_ov.draws_calm_grid(), "WindFieldOverlay must render static indicators and hide calm background grid dots")
	_assert_true(grav_ov != null and grav_ov.is_static_display(), "GravityFieldOverlay must render static directional indicators")
	var expected_m02_bounds: Rect2 = LevelBaseScript.compute_framing_bounds(ctrl.get_level_config())
	_assert_true(Rect2(stars.get_layer_summary()["level_bounds"]).is_equal_approx(expected_m02_bounds), "Sky backdrop bounds must align cleanly with active level framing bounds")
	_assert_true(near_screen_delta > far_screen_delta + 10.0, "Near parallax layer must shift more on screen than far layer")
	_assert_true(has_wind_col, "EX05 must mount procedural WindZoneOverlay")
	_assert_true(obs_panel_count >= 2, "EX05 obstacles must mount ObstaclePanelVisual")
	_assert_true(door_vis_count >= 1, "EX05 timed doors must mount BlastDoorVisual")
	_assert_true(turret_vis_count >= 1, "EX05 turrets must mount TurretEmplacementVisual")
	_assert_true(max_telegraph_charge > 0.7, "TurretEmplacementVisual must telegraph firing charge before firing tick (got %.2f)" % max_telegraph_charge)
	_assert_true(has_switch_beacon, "M02 SwitchTrigger must mount SwitchBeaconVisual and SwitchTether")

	# Teardown
	if tree_root != null:
		tree_root.remove_child(ui)
	ui.free()
	_remove_user_file(tmp_save)


func _test_step3_cave_turret_corridor_visuals_and_1152_layout(tree_root: Window) -> void:
	# Arrange
	var tmp_save: String = "user://test_tier1_step3_visuals_layout_save_v2.json"
	_remove_user_file(tmp_save)
	var ui: Control = MainUiScene.instantiate()
	_assert_true(ui != null, "MainUi must instantiate for Step 3 test")
	if ui == null:
		return
	ui.set_save_v2_path(tmp_save)
	if tree_root != null:
		tree_root.add_child(ui)

	var ctrl: Node2D = ui.get_simulation_controller()
	var hud: Control = ui.get_flight_hud()

	# Act 1: Inspect EX05 structural visuals, turret engagement zones, wind column height, and corridor rails
	ui.set_sandbox_unlock_active(true)
	_assert_true(ui.select_v2_level("EX05", 505), "EX05 must select cleanly under sandbox unlock")
	var ex05_cfg: Dictionary = ctrl.get_level_config()
	var ex05_corr: Dictionary = ex05_cfg["corridor"]
	var ex05_node: Node2D = ctrl._level_node

	var seen_kinds: Dictionary = {}
	var turret_zone_count: int = 0
	var turret_zone_range_ok: bool = true
	var turret_zone_z_ok: bool = true
	if ex05_node != null:
		for child in ex05_node.get_children():
			if child.name.begins_with("Obstacle_"):
				var pv = child.get_node_or_null("ObstaclePanelVisual")
				if pv != null:
					seen_kinds[str(pv.gate_kind)] = true
			elif child.name.begins_with("Turret_"):
				var zv = child.get_node_or_null("TurretZoneVisual")
				var ev = child.get_node_or_null("TurretEmplacementVisual")
				if zv != null and ev != null:
					turret_zone_count += 1
					if absf(float(zv.engage_range) - float(ev.engage_range)) > 1e-4 or float(zv.engage_range) < 200.0:
						turret_zone_range_ok = false
					if zv.z_as_relative or zv.z_index >= 0:
						turret_zone_z_ok = false

	var wind_overlay = ex05_node.get_node_or_null("WindZoneOverlay") if ex05_node != null else null
	var bounds_overlay = ex05_node.get_node_or_null("CorridorBoundsOverlay") if ex05_node != null else null
	var framing: Rect2 = LevelBaseScript.compute_framing_bounds(ex05_cfg)

	# Assert 1: Visual differentiation, turret engagement range & z-order, wind column height, corridor bounds
	_assert_true(seen_kinds.has("horizontal"), "EX05 must render horizontal gate pillars")
	_assert_true(seen_kinds.has("cave_roof"), "EX05 must render cave_roof rock overhang")
	_assert_true(seen_kinds.has("cave_wall"), "EX05 must render cave_wall cavern baffle")
	_assert_true(seen_kinds.has("pad_structure"), "EX05 must render pad_structure directional pad backing")
	_assert_true(turret_zone_count >= 3, "EX05 must mount full-range TurretZoneVisual on all 3 turrets (got %d)" % turret_zone_count)
	_assert_true(turret_zone_range_ok, "TurretZoneVisual engage_range must match turret config (>= 200 px)")
	_assert_true(turret_zone_z_ok, "TurretZoneVisual must render behind lander/projectiles (z_as_relative=false, z_index < 0)")
	_assert_true(wind_overlay != null, "EX05 must mount WindZoneOverlay")
	if wind_overlay != null:
		_assert_true(absf(float(wind_overlay.top_y) - (-float(ex05_corr["max_y"]))) <= 1e-4, "WindZoneOverlay top_y must match -corridor.max_y")
	_assert_true(bounds_overlay != null, "Level must mount CorridorBoundsOverlay")
	if bounds_overlay != null:
		_assert_true(absf(float(bounds_overlay.max_y) - float(ex05_corr["max_y"])) <= 1e-4, "CorridorBoundsOverlay max_y must match corridor.max_y")
	_assert_true(framing.position.y <= -float(ex05_corr["max_y"]), "Framing bounds must include corridor ceiling rail in pre-launch overview")

	# Act 2: HUD proximity edge warning during active flight vs. preview/reset
	var safe_tel: Dictionary = {"pos_x": 0.0, "pos_y": 300.0, "altitude": 250.0, "vx": 0.0, "vy": 0.0, "angle": 0.0, "fuel": 200.0, "hull_damage": 0.0, "tick": 10}
	var ceil_tel: Dictionary = safe_tel.duplicate()
	ceil_tel["pos_y"] = float(ex05_corr["max_y"]) - 45.0
	var left_tel: Dictionary = safe_tel.duplicate()
	left_tel["pos_x"] = float(ex05_corr["min_x"]) + 50.0
	var right_tel: Dictionary = safe_tel.duplicate()
	right_tel["pos_x"] = float(ex05_corr["max_x"]) - 40.0

	hud.update_telemetry(ceil_tel, ex05_cfg, "MANUAL", 300.0, "GRAV: ↓ 1.9g", "WIND: CALM", "CLEARED", "", false)
	var warn_idle: Dictionary = hud.get_edge_warning_state()
	hud.update_telemetry(ceil_tel, ex05_cfg, "MANUAL", 300.0, "GRAV: ↓ 1.9g", "WIND: CALM", "CLEARED", "", true)
	var warn_ceil: Dictionary = hud.get_edge_warning_state()
	hud.update_telemetry(left_tel, ex05_cfg, "MANUAL", 300.0, "GRAV: ↓ 1.9g", "WIND: CALM", "CLEARED", "", true)
	var warn_left: Dictionary = hud.get_edge_warning_state()
	hud.update_telemetry(right_tel, ex05_cfg, "MANUAL", 300.0, "GRAV: ↓ 1.9g", "WIND: CALM", "CLEARED", "", true)
	var warn_right: Dictionary = hud.get_edge_warning_state()
	hud.update_telemetry(safe_tel, ex05_cfg, "MANUAL", 300.0, "GRAV: ↓ 1.9g", "WIND: CALM", "CLEARED", "", true)
	var warn_safe: Dictionary = hud.get_edge_warning_state()

	_assert_true(not bool(warn_idle["visible"]), "Edge warning must stay hidden outside active flight")
	_assert_true(bool(warn_ceil["visible"]) and str(warn_ceil["text"]).contains("CEILING LIMIT"), "Ceiling proximity must display CEILING LIMIT warning")
	_assert_true(bool(warn_left["visible"]) and str(warn_left["text"]).contains("LEFT CORRIDOR EDGE"), "Left wall proximity must display LEFT CORRIDOR EDGE warning")
	_assert_true(bool(warn_right["visible"]) and str(warn_right["text"]).contains("RIGHT CORRIDOR EDGE"), "Right wall proximity must display RIGHT CORRIDOR EDGE warning")
	_assert_true(not bool(warn_safe["visible"]), "Returning inside safe corridor margin must clear edge warning")

	# Act 3: Verify zero right-edge clipping at 1152x648 across all 4 states (Normal/SANDBOX x Editor collapsed/expanded)
	var top_bar_panel: Control = ui.find_child("TopCommandBar", true, false) as Control
	var util_bar_panel: Control = ui.find_child("MissionUtilityBar", true, false) as Control
	var status_bar_panel: Control = ui.find_child("MissionStatusBar", true, false) as Control
	_assert_true(top_bar_panel != null and util_bar_panel != null and status_bar_panel != null, "All 3 chrome bars must exist")
	if top_bar_panel != null and util_bar_panel != null and status_bar_panel != null:
		for sb_mode in [false, true]:
			ui.set_sandbox_unlock_active(sb_mode)
			if sb_mode:
				ui.select_v2_level("EX05", 505)
			for ed_open in [false, true]:
				ui.set_editor_open(ed_open)
				var tag: String = "sandbox=%s editor=%s" % [str(sb_mode), str(ed_open)]
				var top_min_w: float = top_bar_panel.get_combined_minimum_size().x
				var util_min_w: float = util_bar_panel.get_combined_minimum_size().x
				var status_min_w: float = status_bar_panel.get_combined_minimum_size().x
				_assert_true(top_min_w <= 1152.0, "TopCommandBar min width %.1f must fit <= 1152 (%s)" % [top_min_w, tag])
				_assert_true(util_min_w <= 1152.0, "MissionUtilityBar min width %.1f must fit <= 1152 (%s)" % [util_min_w, tag])
				_assert_true(status_min_w <= 1152.0, "MissionStatusBar min width %.1f must fit <= 1152 (%s)" % [status_min_w, tag])

	# Teardown
	if tree_root != null:
		tree_root.remove_child(ui)
	ui.free()
	_remove_user_file(tmp_save)
