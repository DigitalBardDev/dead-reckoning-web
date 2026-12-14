extends RefCounted

const CapabilityCatalog = preload("res://core/progression/capability_catalog.gd")
const HazardSim = preload("res://core/sim/hazard_simulation.gd")
const MedalEvaluator = preload("res://core/progression/medal_evaluator.gd")
const ProgressionEconomy = preload("res://core/progression/progression_economy.gd")
const SaveManagerV2 = preload("res://core/progression/save_manager_v2.gd")
const LevelDefinitions = preload("res://core/sim/level_definitions.gd")
const SimState = preload("res://core/sim/simulation_state.gd")
const StarterTemplate = preload("res://core/sim/starter_template.gd")
const Scoring = preload("res://core/sim/scoring.gd")

var _failures: Array[String] = []
var _tests_run: int = 0


func run_all() -> Dictionary:
	_failures.clear()
	_tests_run = 0

	_run_test("medal_thresholds_manual_and_autopilot_boundaries", Callable(self, "_test_medal_thresholds_manual_and_autopilot_boundaries"))
	_run_test("secondary_objectives_two_per_level_both_modes", Callable(self, "_test_secondary_objectives_two_per_level_both_modes"))
	_run_test("blueprint_gates_level_and_medal_prerequisites", Callable(self, "_test_blueprint_gates_level_and_medal_prerequisites"))
	_run_test("hybrid_credit_spending_equip_and_persistence", Callable(self, "_test_hybrid_credit_spending_equip_and_persistence"))
	_run_test("idempotent_milestone_rewards_and_live_sim_settlement", Callable(self, "_test_idempotent_milestone_rewards_and_live_sim_settlement"))
	_run_test("directional_pad_touchdown_metrics_medal_and_breakdown_parity", Callable(self, "_test_directional_pad_touchdown_metrics_medal_and_breakdown_parity"))
	_run_test("scaled_medal_thresholds_and_silver_rough_landing_tolerance", Callable(self, "_test_scaled_medal_thresholds_and_silver_rough_landing_tolerance"))

	return {
		"tests_run": _tests_run,
		"failures": _failures.duplicate(),
	}


func _run_test(name: String, fn: Callable) -> void:
	_tests_run += 1
	var before: int = _failures.size()
	fn.call()
	if _failures.size() == before:
		print("[TIER1][ECON] PASS: " + name)
	else:
		printerr("[TIER1][ECON] FAIL: " + name)


func _assert_true(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)


func _assert_eq(actual: Variant, expected: Variant, msg: String) -> void:
	if actual != expected:
		_failures.append("%s: expected '%s', got '%s'" % [msg, str(expected), str(actual)])


func _assert_near(actual: float, expected: float, tol: float, msg: String) -> void:
	if absf(actual - expected) > tol:
		_failures.append("%s: expected %.4f +/- %.4f, got %.4f" % [msg, expected, tol, actual])


func _make_temp_paths(tag: String) -> Dictionary:
	var base: String = "user://test_econ_%s_%d" % [tag, Time.get_ticks_usec()]
	return {
		"save": base + "_save_v2.json",
		"v1": base + "_v1.json",
	}


func _cleanup_paths(paths: Array) -> void:
	for p in paths:
		var path_str: String = str(p)
		if FileAccess.file_exists(path_str):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path_str))


func _make_run_summary(
	level_id: String,
	mode: String,
	status: String,
	fuel_remaining: float,
	initial_fuel: float,
	hull_damage: float,
	tick: int,
	vx: float = 0.5,
	vy: float = -1.0,
	angle: float = 1.0,
	dx_to_pad: float = 4.0,
	avg_gas: float = 120.0
) -> Dictionary:
	return {
		"level_id": level_id,
		"mode": mode,
		"status": status,
		"fuel_remaining": fuel_remaining,
		"fuel": fuel_remaining,
		"initial_fuel": initial_fuel,
		"hull_damage": hull_damage,
		"tick": tick,
		"vx": vx,
		"vy": vy,
		"angle": angle,
		"dx_to_pad": dx_to_pad,
		"avg_gas_per_tick": avg_gas,
		"score": 850 if status == Scoring.STATUS_LANDED else 0,
	}


func _test_medal_thresholds_manual_and_autopilot_boundaries() -> void:
	# Arrange
	var level_cfg: Dictionary = {
		"level_id": "E01",
		"safe_vx": 3.0,
		"safe_vy": 5.0,
		"safe_angle": 8.0,
		"pad_width": 160.0,
	}

	# Act & Assert: Non-landed statuses always produce medal="none"
	for bad_status in [Scoring.STATUS_DESTROYED, Scoring.STATUS_ABORTED, Scoring.STATUS_RUNNING]:
		var bad_res: Dictionary = MedalEvaluator.evaluate_run(
			_make_run_summary("E01", "autopilot", bad_status, 90.0, 100.0, 0.0, 300),
			level_cfg
		)
		_assert_eq(str(bad_res["medal"]), MedalEvaluator.MEDAL_NONE, "Non-landed status '%s' must yield none" % bad_status)
		_assert_eq(bad_res["completed_secondary_ids"].size(), 0, "Non-landed status '%s' must complete 0 secondaries" % bad_status)

	# Bronze only (low fuel + rough damage)
	var bronze_auto: Dictionary = MedalEvaluator.evaluate_run(
		_make_run_summary("E01", "autopilot", Scoring.STATUS_LANDED, 25.0, 100.0, 18.0, 1600),
		level_cfg
	)
	_assert_eq(str(bronze_auto["medal"]), MedalEvaluator.MEDAL_BRONZE, "Rough low-fuel landing should earn Bronze")

	# Silver (meets fuel & safe limits, fails Gold via avg_gas in autopilot)
	var silver_gas_fail: Dictionary = MedalEvaluator.evaluate_run(
		_make_run_summary("E01", "autopilot", Scoring.STATUS_LANDED, 75.0, 100.0, 0.0, 600, 0.4, -1.0, 1.0, 5.0, 320.0),
		level_cfg
	)
	_assert_eq(str(silver_gas_fail["medal"]), MedalEvaluator.MEDAL_SILVER, "Exceeding autopilot Gold avg_gas cap must downgrade Gold to Silver")

	# Gold in autopilot (including wrapped 360 deg angle equivalent to 0 deg)
	var gold_auto: Dictionary = MedalEvaluator.evaluate_run(
		_make_run_summary("E01", "autopilot", Scoring.STATUS_LANDED, 65.0, 100.0, 0.0, 900, 0.5, -1.2, 360.0, 10.0, 180.0),
		level_cfg
	)
	_assert_eq(str(gold_auto["medal"]), MedalEvaluator.MEDAL_GOLD, "Clean efficient autopilot run with wrapped 360 deg angle should earn Gold")

	# Manual thresholds: 0.42 fuel and 2800 ticks earns Manual Gold even though autopilot requires 0.45 fuel and <=2520 ticks
	var manual_gold: Dictionary = MedalEvaluator.evaluate_run(
		_make_run_summary("E01", "manual", Scoring.STATUS_LANDED, 42.0, 100.0, 0.0, 2800, 0.5, -1.0, 2.0, 20.0, 0.0),
		level_cfg
	)
	_assert_eq(str(manual_gold["medal"]), MedalEvaluator.MEDAL_GOLD, "Manual run within manual Gold bounds should earn Gold")

	# Manual Silver vs Bronze boundary (0.26 fuel clean -> Silver; 0.22 fuel -> Bronze)
	var manual_silver: Dictionary = MedalEvaluator.evaluate_run(
		_make_run_summary("E01", "manual", Scoring.STATUS_LANDED, 26.0, 100.0, 5.0, 3200, 1.0, -2.0, 3.0, 25.0, 0.0),
		level_cfg
	)
	var manual_bronze: Dictionary = MedalEvaluator.evaluate_run(
		_make_run_summary("E01", "manual", Scoring.STATUS_LANDED, 22.0, 100.0, 5.0, 3200, 1.0, -2.0, 3.0, 25.0, 0.0),
		level_cfg
	)
	_assert_eq(str(manual_silver["medal"]), MedalEvaluator.MEDAL_SILVER, "Manual 26% fuel should earn Silver on E01")
	_assert_eq(str(manual_bronze["medal"]), MedalEvaluator.MEDAL_BRONZE, "Manual 22% fuel should earn Bronze on E01")


func _test_secondary_objectives_two_per_level_both_modes() -> void:
	# Arrange & Act: Verify every campaign level (E01..EX05) defines exactly 2 secondary objectives for both modes
	for lid in ProgressionEconomy.CAMPAIGN_LEVEL_ORDER:
		var auto_objs: Array[Dictionary] = MedalEvaluator.get_secondary_objectives(lid, "autopilot")
		var man_objs: Array[Dictionary] = MedalEvaluator.get_secondary_objectives(lid, "manual")
		_assert_eq(auto_objs.size(), 2, "%s autopilot must have exactly 2 secondary objectives" % lid)
		_assert_eq(man_objs.size(), 2, "%s manual must have exactly 2 secondary objectives" % lid)
		if auto_objs.size() == 2:
			_assert_true(str(auto_objs[0]["id"]) != str(auto_objs[1]["id"]), "%s autopilot objective IDs must be distinct" % lid)

	# Assert: Medium tier 'efficiency' objective checks gas in autopilot and ticks in manual (no free manual pass)
	var med_cfg: Dictionary = {"level_id": "M02", "safe_vx": 2.5, "safe_vy": 4.5, "safe_angle": 8.0, "pad_width": 130.0, "max_ticks": 8400}
	var man_slow: Dictionary = MedalEvaluator.evaluate_run(
		_make_run_summary("M02", "manual", Scoring.STATUS_LANDED, 60.0, 100.0, 0.0, 4200, 0.4, -1.0, 1.0, 5.0, 0.0),
		med_cfg
	)
	_assert_true("soft_touchdown" in man_slow["completed_secondary_ids"], "Slow clean manual M02 should complete soft_touchdown")
	_assert_true(not ("efficiency" in man_slow["completed_secondary_ids"]), "Slow manual M02 must NOT get a free pass on efficiency objective")

	var man_fast: Dictionary = MedalEvaluator.evaluate_run(
		_make_run_summary("M02", "manual", Scoring.STATUS_LANDED, 60.0, 100.0, 0.0, 3600, 0.4, -1.0, 1.0, 5.0, 0.0),
		med_cfg
	)
	_assert_eq(man_fast["completed_secondary_ids"].size(), 2, "Fast clean manual M02 should complete both secondary objectives")

	var auto_high_gas: Dictionary = MedalEvaluator.evaluate_run(
		_make_run_summary("M02", "autopilot", Scoring.STATUS_LANDED, 60.0, 100.0, 0.0, 900, 0.4, -1.0, 1.0, 5.0, 310.0),
		med_cfg
	)
	_assert_true(not ("efficiency" in auto_high_gas["completed_secondary_ids"]), "High-gas autopilot M02 must fail efficiency secondary objective")

	var auto_low_gas: Dictionary = MedalEvaluator.evaluate_run(
		_make_run_summary("M02", "autopilot", Scoring.STATUS_LANDED, 60.0, 100.0, 0.0, 900, 0.4, -1.0, 1.0, 5.0, 210.0),
		med_cfg
	)
	_assert_eq(auto_low_gas["completed_secondary_ids"].size(), 2, "Low-gas clean autopilot M02 should complete both secondary objectives")

	# Assert: Hard tier 'bullseye' objective checks dx ratio and 0 hull damage
	var hard_cfg: Dictionary = {"level_id": "H01", "safe_vx": 2.2, "safe_vy": 4.0, "safe_angle": 10.0, "pad_width": 110.0}
	var hard_off_center: Dictionary = MedalEvaluator.evaluate_run(
		_make_run_summary("H01", "autopilot", Scoring.STATUS_LANDED, 50.0, 100.0, 0.0, 1000, 0.5, -1.0, 1.0, 35.0, 200.0),
		hard_cfg
	)
	_assert_true(not ("bullseye" in hard_off_center["completed_secondary_ids"]), "Off-center H01 landing must fail bullseye")
	_assert_true("fuel_reserve" in hard_off_center["completed_secondary_ids"], "50% fuel H01 landing should pass fuel_reserve")


func _test_blueprint_gates_level_and_medal_prerequisites() -> void:
	# Arrange
	var paths: Dictionary = _make_temp_paths("bp_gates")
	_cleanup_paths([paths["save"], paths["v1"]])
	var save = SaveManagerV2.new(paths["save"], paths["v1"], true)

	# Grant plenty of credits to confirm blueprint gate still blocks purchase before milestone
	save.claim_reward("test_seed_grant", 3000, false)

	# Act & Assert: Before clearing E03, wind_grav_probe purchase is blocked with BLUEPRINT_LOCKED
	var blocked_probe: Dictionary = ProgressionEconomy.purchase_capability(save, CapabilityCatalog.CAP_WIND_GRAV_PROBE, false)
	_assert_true(not bool(blocked_probe["ok"]), "wind_grav_probe purchase must fail before clearing E03")
	_assert_eq(str(blocked_probe["reason_code"]), "BLUEPRINT_LOCKED", "Expected BLUEPRINT_LOCKED reason_code")
	_assert_eq(save.get_credits(), 3000, "Failed blueprint-locked purchase must not deduct credits")

	# Clear E01, E02, E03 with Silver medals -> unlocks wind_grav_probe (via E03 clear) AND vm_tier_2 (via 3 Silver medals)
	var easy_cfg: Dictionary = {"safe_vx": 3.0, "safe_vy": 5.0, "safe_angle": 8.0, "pad_width": 160.0}
	ProgressionEconomy.process_completed_run(
		save,
		_make_run_summary("E01", "autopilot", Scoring.STATUS_LANDED, 36.0, 100.0, 0.0, 2900, 0.5, -1.0, 1.0, 5.0, 180.0),
		easy_cfg, {}, "", false
	)
	ProgressionEconomy.process_completed_run(
		save,
		_make_run_summary("E02", "manual", Scoring.STATUS_LANDED, 30.0, 100.0, 0.0, 3400, 0.5, -1.0, 1.0, 5.0, 0.0),
		easy_cfg, {}, "", false
	)
	var e03_settle: Dictionary = ProgressionEconomy.process_completed_run(
		save,
		_make_run_summary("E03", "autopilot", Scoring.STATUS_LANDED, 36.0, 100.0, 0.0, 2900, 0.5, -1.0, 1.0, 5.0, 180.0),
		easy_cfg, {}, "", false
	)
	_assert_true(CapabilityCatalog.CAP_WIND_GRAV_PROBE in e03_settle["newly_unlocked_blueprints"], "Clearing E03 must unlock wind_grav_probe blueprint")
	_assert_true(CapabilityCatalog.CAP_VM_TIER_2 in e03_settle["newly_unlocked_blueprints"], "Earning 3 Silver medals must unlock vm_tier_2 blueprint")
	_assert_true("E04" in e03_settle["unlocked_levels"], "Clearing E03 must unlock next level E04")

	# Earn 2 Gold medals (on E01 and E02) -> unlocks vm_tier_3_math via alternate 2-Gold gate without clearing H03
	ProgressionEconomy.process_completed_run(
		save,
		_make_run_summary("E01", "autopilot", Scoring.STATUS_LANDED, 70.0, 100.0, 0.0, 800, 0.3, -1.0, 0.5, 4.0, 150.0),
		easy_cfg, {}, "", false
	)
	var gold2_settle: Dictionary = ProgressionEconomy.process_completed_run(
		save,
		_make_run_summary("E02", "manual", Scoring.STATUS_LANDED, 60.0, 100.0, 0.0, 1000, 0.3, -1.0, 0.5, 4.0, 0.0),
		easy_cfg, {}, "", false
	)
	_assert_true(CapabilityCatalog.CAP_VM_TIER_3_MATH in gold2_settle["newly_unlocked_blueprints"], "Earning 2 Gold medals must unlock vm_tier_3_math blueprint")

	# Level-specific gates: M02 -> door_cycle_sensor, M04 -> lidar_array, M05 -> pad_vector_sensor (+ unlocks H01), H05 -> threat_radar
	var med_cfg: Dictionary = {"safe_vx": 2.5, "safe_vy": 4.5, "safe_angle": 8.0, "pad_width": 130.0}
	var m02_res: Dictionary = ProgressionEconomy.process_completed_run(
		save, _make_run_summary("M02", "autopilot", Scoring.STATUS_LANDED, 15.0, 100.0, 20.0, 2000), med_cfg, {}, "", false
	)
	_assert_true(CapabilityCatalog.CAP_DOOR_CYCLE_SENSOR in m02_res["newly_unlocked_blueprints"], "Clearing M02 must unlock door_cycle_sensor")

	var m04_res: Dictionary = ProgressionEconomy.process_completed_run(
		save, _make_run_summary("M04", "autopilot", Scoring.STATUS_LANDED, 15.0, 100.0, 20.0, 2000), med_cfg, {}, "", false
	)
	_assert_true(CapabilityCatalog.CAP_LIDAR_ARRAY in m04_res["newly_unlocked_blueprints"], "Clearing M04 must unlock lidar_array")

	var m05_res: Dictionary = ProgressionEconomy.process_completed_run(
		save, _make_run_summary("M05", "autopilot", Scoring.STATUS_LANDED, 15.0, 100.0, 20.0, 2000), med_cfg, {}, "", false
	)
	_assert_true(CapabilityCatalog.CAP_PAD_VECTOR_SENSOR in m05_res["newly_unlocked_blueprints"], "Clearing M05 must unlock pad_vector_sensor")
	_assert_true("H01" in m05_res["unlocked_levels"], "Clearing M05 must unlock H01")

	var h05_res: Dictionary = ProgressionEconomy.process_completed_run(
		save, _make_run_summary("H05", "autopilot", Scoring.STATUS_LANDED, 15.0, 100.0, 20.0, 2000), med_cfg, {}, "", false
	)
	_assert_true(CapabilityCatalog.CAP_THREAT_RADAR in h05_res["newly_unlocked_blueprints"], "Clearing H05 must unlock threat_radar")

	_cleanup_paths([paths["save"], paths["v1"]])


func _test_hybrid_credit_spending_equip_and_persistence() -> void:
	# Arrange
	var paths: Dictionary = _make_temp_paths("shop")
	_cleanup_paths([paths["save"], paths["v1"]])
	var save = SaveManagerV2.new(paths["save"], paths["v1"], true)
	var easy_cfg: Dictionary = {"safe_vx": 3.0, "safe_vy": 5.0, "safe_angle": 8.0, "pad_width": 160.0}

	# Clear E03 Bronze -> grants 40 (clear) + 20 (bronze) = 60 credits and unlocks wind_grav_probe blueprint (cost 150)
	ProgressionEconomy.process_completed_run(
		save,
		_make_run_summary("E03", "manual", Scoring.STATUS_LANDED, 15.0, 100.0, 25.0, 2200),
		easy_cfg, {}, "", true
	)
	_assert_eq(save.get_credits(), 60, "E03 Bronze should grant 60 credits")
	_assert_true(save.is_blueprint_unlocked(CapabilityCatalog.CAP_WIND_GRAV_PROBE), "E03 clear should unlock wind_grav_probe blueprint")

	# Act & Assert: Purchase fails with INSUFFICIENT_CREDITS when credits (60) < cost (150)
	var poor_buy: Dictionary = ProgressionEconomy.purchase_capability(save, CapabilityCatalog.CAP_WIND_GRAV_PROBE, true)
	_assert_true(not bool(poor_buy["ok"]), "Purchase with insufficient credits must fail")
	_assert_eq(str(poor_buy["reason_code"]), "INSUFFICIENT_CREDITS", "Expected INSUFFICIENT_CREDITS")
	_assert_eq(save.get_credits(), 60, "Failed purchase must not change credits")

	# Earn enough credits via E01 & E02 Bronze clears (+60 +60 = 180 total)
	ProgressionEconomy.process_completed_run(
		save, _make_run_summary("E01", "manual", Scoring.STATUS_LANDED, 15.0, 100.0, 25.0, 2200), easy_cfg, {}, "", true
	)
	ProgressionEconomy.process_completed_run(
		save, _make_run_summary("E02", "manual", Scoring.STATUS_LANDED, 15.0, 100.0, 25.0, 2200), easy_cfg, {}, "", true
	)
	_assert_eq(save.get_credits(), 180, "Three Easy Bronze clears should total 180 credits")

	# Purchase wind_grav_probe (cost 150 -> 30 credits left, auto-equipped)
	var buy_ok: Dictionary = ProgressionEconomy.purchase_capability(save, CapabilityCatalog.CAP_WIND_GRAV_PROBE, true)
	_assert_true(bool(buy_ok["ok"]), "Purchase with blueprint + sufficient credits should succeed")
	_assert_eq(int(buy_ok["credits"]), 30, "Credits should be 180 - 150 = 30")
	_assert_true(CapabilityCatalog.has_capability(int(buy_ok["capability_mask"]), CapabilityCatalog.CAP_WIND_GRAV_PROBE), "Purchased capability should be active in mask")

	# Duplicate purchase rejected without deducting credits
	var dup_buy: Dictionary = ProgressionEconomy.purchase_capability(save, CapabilityCatalog.CAP_WIND_GRAV_PROBE, true)
	_assert_true(not bool(dup_buy["ok"]), "Duplicate purchase must fail")
	_assert_eq(str(dup_buy["reason_code"]), "ALREADY_PURCHASED", "Expected ALREADY_PURCHASED")
	_assert_eq(save.get_credits(), 30, "Duplicate purchase must not deduct credits")

	# Equip/unequip checks
	var unequip_base: Dictionary = ProgressionEconomy.set_capability_equipped(save, CapabilityCatalog.CAP_BASE_TELEMETRY, false, true)
	_assert_true(not bool(unequip_base["ok"]), "Starter base_telemetry must not be unequipable")
	_assert_eq(str(unequip_base["reason_code"]), "STARTER_REQUIRED", "Expected STARTER_REQUIRED")

	var equip_unowned: Dictionary = ProgressionEconomy.set_capability_equipped(save, CapabilityCatalog.CAP_LIDAR_ARRAY, true, true)
	_assert_true(not bool(equip_unowned["ok"]), "Unpurchased capability must not be equipable")
	_assert_eq(str(equip_unowned["reason_code"]), "NOT_PURCHASED", "Expected NOT_PURCHASED")

	var unequip_probe: Dictionary = ProgressionEconomy.set_capability_equipped(save, CapabilityCatalog.CAP_WIND_GRAV_PROBE, false, true)
	_assert_true(bool(unequip_probe["ok"]), "Purchased capability should unequip cleanly")
	_assert_eq(int(unequip_probe["capability_mask"]), CapabilityCatalog.DEFAULT_MASK, "Unequipping probe should leave DEFAULT_MASK")

	var reequip_probe: Dictionary = ProgressionEconomy.set_capability_equipped(save, CapabilityCatalog.CAP_WIND_GRAV_PROBE, true, true)
	_assert_true(bool(reequip_probe["ok"]), "Purchased capability should re-equip cleanly")

	# Persistence round-trip check
	var reloaded = SaveManagerV2.new(paths["save"], paths["v1"], true)
	_assert_eq(reloaded.get_credits(), 30, "Reloaded credits should persist at 30")
	_assert_eq(reloaded.get_capability_mask(), int(reequip_probe["capability_mask"]), "Reloaded capability_mask should persist")
	_assert_true(reloaded.is_capability_purchased(CapabilityCatalog.CAP_WIND_GRAV_PROBE), "Reloaded purchased state should persist")

	_cleanup_paths([paths["save"], paths["v1"]])


func _test_idempotent_milestone_rewards_and_live_sim_settlement() -> void:
	# Arrange
	var paths: Dictionary = _make_temp_paths("idempotent")
	_cleanup_paths([paths["save"], paths["v1"]])
	var save = SaveManagerV2.new(paths["save"], paths["v1"], true)
	var easy_cfg: Dictionary = {"safe_vx": 3.0, "safe_vy": 5.0, "safe_angle": 8.0, "pad_width": 160.0}

	# 1) First Bronze clear on E01 (manual): 40 (clear) + 20 (bronze) = 60
	var run1: Dictionary = ProgressionEconomy.process_completed_run(
		save,
		_make_run_summary("E01", "manual", Scoring.STATUS_LANDED, 18.0, 100.0, 20.0, 1900),
		easy_cfg, {}, "", false
	)
	_assert_eq(int(run1["credits_earned"]), 60, "First E01 Bronze clear should grant 60 credits")

	# 2) Replay E01 Bronze in autopilot: 0 duplicate credits, while autopilot best_medal updates to bronze
	var run2: Dictionary = ProgressionEconomy.process_completed_run(
		save,
		_make_run_summary("E01", "autopilot", Scoring.STATUS_LANDED, 18.0, 100.0, 20.0, 1900),
		easy_cfg, {}, "", false
	)
	_assert_eq(int(run2["credits_earned"]), 0, "Replaying already-claimed Bronze milestone must grant 0 credits")
	_assert_eq(run2["skipped_already_claimed"].size(), 2, "Replay should report clear and bronze as already claimed")
	_assert_eq(str(save.get_level_progress("E01")["best_medal"]["autopilot"]), SaveManagerV2.MEDAL_BRONZE, "Autopilot medal should still record Bronze")

	# 3) Upgrade E01 to Silver + soft_touchdown (fails fuel_reserve): grants ONLY Silver (35) + soft_touchdown (25) = 60
	var run3: Dictionary = ProgressionEconomy.process_completed_run(
		save,
		_make_run_summary("E01", "autopilot", Scoring.STATUS_LANDED, 36.0, 100.0, 0.0, 2700, 0.4, -1.0, 1.0, 5.0, 180.0),
		easy_cfg, {}, "", false
	)
	_assert_eq(str(run3["medal"]), MedalEvaluator.MEDAL_SILVER, "Run3 should earn Silver")
	_assert_eq(int(run3["credits_earned"]), 60, "Upgrading to Silver + 1 secondary should grant exactly 35 + 25 = 60")

	# 4) Upgrade E01 to Gold + both secondaries: grants ONLY Gold (55) + fuel_reserve (25) = 80 (total 200)
	var run4: Dictionary = ProgressionEconomy.process_completed_run(
		save,
		_make_run_summary("E01", "autopilot", Scoring.STATUS_LANDED, 70.0, 100.0, 0.0, 800, 0.3, -1.0, 0.5, 4.0, 150.0),
		easy_cfg, {}, "", false
	)
	_assert_eq(str(run4["medal"]), MedalEvaluator.MEDAL_GOLD, "Run4 should earn Gold")
	_assert_eq(int(run4["credits_earned"]), 80, "Upgrading to Gold + 2nd secondary should grant exactly 55 + 25 = 80")
	_assert_eq(save.get_credits(), 200, "Total E01 milestone credits should equal 200")

	# 5) Replay Gold + both secondaries again -> strictly 0 credits
	var run5: Dictionary = ProgressionEconomy.process_completed_run(
		save,
		_make_run_summary("E01", "autopilot", Scoring.STATUS_LANDED, 80.0, 100.0, 0.0, 700, 0.2, -0.8, 0.2, 2.0, 120.0),
		easy_cfg, {}, "", false
	)
	_assert_eq(int(run5["credits_earned"]), 0, "Replaying maxed E01 must grant 0 credits")
	_assert_eq(save.get_credits(), 200, "Credits must remain unchanged at 200 on replay")

	# 6) Live 60Hz headless simulation run -> process_completed_run integration + idempotent replay
	var sim = SimState.new()
	var lvl: Dictionary = LevelDefinitions.get_level("calibration", 1001)
	var start_res: Dictionary = sim.start("calibration", 1001, StarterTemplate.LEVEL_1_STARTER)
	_assert_true(bool(start_res["ok"]), "Calibration starter should compile and start")
	var steps: int = 0
	while sim.status == Scoring.STATUS_RUNNING and steps < 7200:
		sim.step_with_script()
		steps += 1
	_assert_eq(sim.status, Scoring.STATUS_LANDED, "Calibration starter should land cleanly")

	var live_summary: Dictionary = sim.get_summary()
	var live_first: Dictionary = ProgressionEconomy.process_completed_run(save, live_summary, lvl, sim.build_verification_record(), StarterTemplate.LEVEL_1_STARTER, false)
	_assert_true(bool(live_first["ok"]), "Live sim settlement should succeed")
	_assert_true(int(live_first["credits_earned"]) > 0, "First live calibration clear should grant credits")
	_assert_true(int(MedalEvaluator.MEDAL_RANK.get(str(live_first["medal"]), 0)) >= 1, "Live calibration clear should award at least Bronze")

	var credits_after_first: int = save.get_credits()
	var live_replay: Dictionary = ProgressionEconomy.process_completed_run(save, live_summary, lvl, sim.build_verification_record(), StarterTemplate.LEVEL_1_STARTER, false)
	_assert_eq(int(live_replay["credits_earned"]), 0, "Re-settling identical live run must grant 0 credits")
	_assert_eq(save.get_credits(), credits_after_first, "Credits must not double-pay on re-settling identical live run")

	_cleanup_paths([paths["save"], paths["v1"]])


func _test_directional_pad_touchdown_metrics_medal_and_breakdown_parity() -> void:
	# Arrange: Live SimulationState -> MedalEvaluator & score-breakdown parity across 0, 90, 180, and -90 deg pads
	var pad_cases: Array[Dictionary] = [
		{"id": "E01", "seed": 101, "expected_pad_angle": 0.0, "rel_angle": 1.5, "t_off": 8.0, "v_tan": 0.6, "v_norm": -1.4},
		{"id": "H01", "seed": 301, "expected_pad_angle": 90.0, "rel_angle": -2.0, "t_off": 10.0, "v_tan": 0.5, "v_norm": -1.5},
		{"id": "H03", "seed": 303, "expected_pad_angle": 180.0, "rel_angle": 2.5, "t_off": -9.0, "v_tan": -0.4, "v_norm": -1.6},
		{"id": "H02", "seed": 302, "expected_pad_angle": -90.0, "rel_angle": 1.8, "t_off": 12.0, "v_tan": -0.7, "v_norm": -1.5},
	]

	for c in pad_cases:
		var lid: String = str(c["id"])
		var sim = SimState.new()
		_assert_true(bool(sim.start(lid, int(c["seed"]), "")["ok"]), "%s should start" % lid)
		sim.wind_model.configure("calm", int(c["seed"]), lid, {})

		# Verify pad_angle telemetry is wrapped in (-180.0, 180.0] (270 -> -90)
		var tel: Dictionary = sim._sample_telemetry()
		_assert_near(float(tel["pad_angle"]), float(c["expected_pad_angle"]), 1e-4, "%s telemetry pad_angle must be wrapped in (-180, 180]" % lid)

		var pad_angle_deg: float = HazardSim.get_pad_angle_deg(sim.level)
		var normal: Vector2 = HazardSim.get_pad_normal(pad_angle_deg)
		var tangent: Vector2 = HazardSim.get_pad_tangent(pad_angle_deg)
		var pad_center := Vector2(float(sim.level["pad_x"]), float(sim.level["pad_y"]))
		var target_t_off: float = float(c["t_off"])
		var target_v_tan: float = float(c["v_tan"])
		var target_v_norm: float = float(c["v_norm"])
		var target_rel_ang: float = float(c["rel_angle"])

		# Place craft just outside contact depth moving gently into pad normal so 1 fixed step triggers STATUS_LANDED
		var start_aero_pos: Vector2 = pad_center + normal * (SimState.LANDER_HALF_HEIGHT + 0.01) + tangent * target_t_off
		var start_aero_vel: Vector2 = tangent * target_v_tan + normal * target_v_norm
		sim.godot_pos = SimState.aero_to_godot_pos(start_aero_pos)
		sim.godot_vel = Vector2(start_aero_vel.x, -start_aero_vel.y)
		sim.godot_rot = deg_to_rad(pad_angle_deg + target_rel_ang)
		sim.godot_ang_vel = 0.0
		sim.tick = 120
		sim.fuel = sim.initial_fuel * 0.80

		# Act: Step one 60 Hz physics tick to touch down cleanly
		var st: String = sim.step_with_command({"up": 0.0, "down": 0.0, "left": 0.0, "right": 0.0, "cw": 0.0, "ccw": 0.0})
		_assert_eq(st, Scoring.STATUS_LANDED, "%s aligned touchdown must reach STATUS_LANDED" % lid)

		var summary: Dictionary = sim.get_summary()
		# Assert 1: Post-touchdown velocities are zeroed in summary, while pre-zeroed touchdown metrics are preserved
		_assert_near(float(summary["vx"]), 0.0, 1e-6, "%s post-landing vx must be zeroed" % lid)
		_assert_near(float(summary["vy"]), 0.0, 1e-6, "%s post-landing vy must be zeroed" % lid)
		_assert_true(absf(float(summary["touchdown_v_normal"])) >= 1.0, "%s touchdown_v_normal must preserve pre-zeroed normal impact speed" % lid)
		_assert_near(float(summary["touchdown_rel_angle"]), target_rel_ang, 1e-3, "%s touchdown_rel_angle must match wrapped relative angle" % lid)
		_assert_near(float(summary["pad_tangent_offset"]), target_t_off, 0.25, "%s pad_tangent_offset must capture true tangent offset" % lid)

		# Assert 2: Score breakdown using pad_tangent_offset matches authoritative sim.score bit-for-bit
		var bd: Dictionary = Scoring.compute_score_breakdown(
			float(summary["pad_tangent_offset"]),
			float(sim.level["pad_width"]),
			float(summary["fuel"]),
			float(summary["initial_fuel"]),
			int(summary["tick"]),
			float(summary["hull_damage"]),
			Scoring.get_time_bonus_horizon(sim.level)
		)
		_assert_eq(int(bd["final_score"]), int(summary["score"]), "%s score breakdown final_score must match authoritative score" % lid)

		# Assert 3: MedalEvaluator awards GOLD and passes bullseye/soft_touchdown on directional pads
		var eval_res: Dictionary = MedalEvaluator.evaluate_run(summary, sim.level)
		_assert_eq(str(eval_res["medal"]), MedalEvaluator.MEDAL_GOLD, "%s clean aligned touchdown must earn GOLD (reasons=%s)" % [lid, str(eval_res["checks"])])
		if lid == "E01":
			_assert_true("soft_touchdown" in eval_res["completed_secondary_ids"], "E01 clean landing must earn soft_touchdown")
		else:
			_assert_true("bullseye" in eval_res["completed_secondary_ids"], "%s centered directional landing must earn bullseye" % lid)

	# Negative path: Hard-speed touchdown with 0 hull damage (at 90% of safe_vy) must FAIL soft_touchdown (proving post-zeroed vy=0 is NOT used)
	var sim_hard = SimState.new()
	_assert_true(bool(sim_hard.start("E01", 101, "")["ok"]), "E01 hard-speed test start")
	sim_hard.wind_model.configure("calm", 101, "E01", {})
	var e01_pad_x: float = float(sim_hard.level["pad_x"])
	var e01_pad_y: float = float(sim_hard.level["pad_y"])
	var e01_safe_vy: float = float(sim_hard.level["safe_vy"])
	sim_hard.godot_pos = SimState.aero_to_godot_pos(Vector2(e01_pad_x, e01_pad_y + SimState.LANDER_HALF_HEIGHT + 0.01))
	sim_hard.godot_vel = Vector2(0.0, e01_safe_vy * 0.90) # Godot +Y down => aero vy = -0.90 * safe_vy (exceeds 75% soft_touchdown limit)
	sim_hard.godot_rot = 0.0
	sim_hard.godot_ang_vel = 0.0
	sim_hard.tick = 100
	sim_hard.fuel = sim_hard.initial_fuel * 0.80
	var hard_st: String = sim_hard.step_with_command({"up": 0.0, "down": 0.0, "left": 0.0, "right": 0.0, "cw": 0.0, "ccw": 0.0})
	_assert_eq(hard_st, Scoring.STATUS_LANDED, "E01 90% safe_vy touchdown should land with 0 damage")
	var hard_sum: Dictionary = sim_hard.get_summary()
	_assert_near(float(hard_sum["hull_damage"]), 0.0, 1e-6, "E01 90% safe_vy touchdown must deal 0 hull damage")
	var hard_eval: Dictionary = MedalEvaluator.evaluate_run(hard_sum, sim_hard.level)
	_assert_true(not ("soft_touchdown" in hard_eval["completed_secondary_ids"]), "E01 90% safe_vy touchdown must NOT pass 75% soft_touchdown despite post-zeroed vy=0")

	# Negative path: Off-center wall-pad touchdown (> 20% pad_width along tangent Y) must FAIL bullseye
	var sim_off = SimState.new()
	_assert_true(bool(sim_off.start("H01", 301, "")["ok"]), "H01 off-center test start")
	sim_off.wind_model.configure("calm", 301, "H01", {})
	var h01_pad_w: float = float(sim_off.level["pad_width"])
	var h01_n: Vector2 = HazardSim.get_pad_normal(90.0)
	var h01_t: Vector2 = HazardSim.get_pad_tangent(90.0)
	var h01_c := Vector2(float(sim_off.level["pad_x"]), float(sim_off.level["pad_y"]))
	var big_t_off: float = h01_pad_w * 0.30 # Inside footprint (< 0.5*w - 16) but exceeds 20% bullseye cap
	sim_off.godot_pos = SimState.aero_to_godot_pos(h01_c + h01_n * (SimState.LANDER_HALF_HEIGHT + 0.01) + h01_t * big_t_off)
	var off_vel: Vector2 = -h01_n * 1.5
	sim_off.godot_vel = Vector2(off_vel.x, -off_vel.y)
	sim_off.godot_rot = deg_to_rad(90.0)
	sim_off.godot_ang_vel = 0.0
	sim_off.tick = 100
	sim_off.fuel = sim_off.initial_fuel * 0.80
	var off_st: String = sim_off.step_with_command({"up": 0.0, "down": 0.0, "left": 0.0, "right": 0.0, "cw": 0.0, "ccw": 0.0})
	_assert_eq(off_st, Scoring.STATUS_LANDED, "H01 off-center wall touchdown should land")
	var off_sum: Dictionary = sim_off.get_summary()
	var off_eval: Dictionary = MedalEvaluator.evaluate_run(off_sum, sim_off.level)
	_assert_true(not ("bullseye" in off_eval["completed_secondary_ids"]), "H01 30% tangent-offset wall landing must FAIL 20% bullseye")


func _test_scaled_medal_thresholds_and_silver_rough_landing_tolerance() -> void:
	# 1. gold_max_ticks scales from level_config.max_ticks & secondary manual_max_ticks >= manual gold_max_ticks across all 25 levels
	for lid in ProgressionEconomy.CAMPAIGN_LEVEL_ORDER:
		var lvl: Dictionary = LevelDefinitions.get_level(lid, -1)
		var auto_th: Dictionary = MedalEvaluator.get_medal_thresholds(lid, "autopilot", lvl)
		var man_th: Dictionary = MedalEvaluator.get_medal_thresholds(lid, "manual", lvl)
		var max_ticks: int = int(lvl.get("max_ticks", 7200))
		_assert_true(int(auto_th["gold_max_ticks"]) >= int(floor(float(max_ticks) * 0.34)), "%s autopilot gold_max_ticks must scale with max_ticks" % lid)
		_assert_true(int(man_th["gold_max_ticks"]) > int(auto_th["gold_max_ticks"]), "%s manual gold_max_ticks must exceed autopilot gold_max_ticks" % lid)
		var man_objs: Array[Dictionary] = MedalEvaluator.get_secondary_objectives(lid, "manual", lvl)
		for obj in man_objs:
			if str(obj.get("type", "")) == "efficiency":
				var obj_ticks: int = int(obj["params"].get("manual_max_ticks", 0))
				_assert_true(obj_ticks >= int(man_th["gold_max_ticks"]), "%s efficiency manual_max_ticks (%d) must be >= manual gold_max_ticks (%d)" % [lid, obj_ticks, int(man_th["gold_max_ticks"])])

	# 2. Silver rough-landing tolerance: on Easy (silver_max_damage=10.0), slightly exceeding safe_vy with hull_damage<=10 earns Silver (not Bronze) and still blocks Gold
	var e01_cfg: Dictionary = LevelDefinitions.get_level("E01", 101)
	var rough_easy: Dictionary = MedalEvaluator.evaluate_run(
		_make_run_summary("E01", "manual", Scoring.STATUS_LANDED, 60.0, 100.0, 4.5, 1800, 0.5, -5.3, 1.0, 5.0, 0.0),
		e01_cfg
	)
	_assert_eq(str(rough_easy["medal"]), MedalEvaluator.MEDAL_SILVER, "Easy rough landing with 4.5 damage (<=10) and |vy|=5.3 should earn Silver")

	# On Hard (silver_max_damage=0.0), exceeding safe_vy must still block Silver -> Bronze
	var h01_cfg: Dictionary = LevelDefinitions.get_level("H01", 301)
	var rough_hard: Dictionary = MedalEvaluator.evaluate_run(
		_make_run_summary("H01", "manual", Scoring.STATUS_LANDED, 60.0, 100.0, 0.0, 1800, 0.5, -float(h01_cfg["safe_vy"]) - 0.5, 1.0, 5.0, 0.0),
		h01_cfg
	)
	_assert_eq(str(rough_hard["medal"]), MedalEvaluator.MEDAL_BRONZE, "Hard landing exceeding safe_vy must still block Silver")

	# 3. v2 time bonus horizon scales with max_ticks * 0.5 while v1 stays fixed at 3600
	var ex05_cfg: Dictionary = LevelDefinitions.get_level("EX05", 505)
	var l1_cfg: Dictionary = LevelDefinitions.get_level("calibration", 1001)
	_assert_near(Scoring.get_time_bonus_horizon(l1_cfg), 3600.0, 1e-6, "v1 time bonus horizon must stay fixed at 3600")
	_assert_near(Scoring.get_time_bonus_horizon(ex05_cfg), maxf(3600.0, float(ex05_cfg["max_ticks"]) * 0.5), 1e-6, "v2 time bonus horizon must scale to max(3600, max_ticks * 0.5)")
