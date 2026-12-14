extends RefCounted

const CapabilityCatalog = preload("res://core/progression/capability_catalog.gd")
const SaveManagerV2 = preload("res://core/progression/save_manager_v2.gd")

var _failures: Array[String] = []
var _tests_run: int = 0


func run_all() -> Dictionary:
	_failures.clear()
	_tests_run = 0

	_run_test("capability_catalog_bitmask_and_vm_limits", _test_capability_catalog_bitmask_and_vm_limits)
	_run_test("save_manager_v2_roundtrip_hybrid_unlocks_and_level_progress", _test_save_manager_v2_roundtrip_hybrid_unlocks_and_level_progress)
	_run_test("save_manager_v2_json_export_import_string_and_file", _test_save_manager_v2_json_export_import_string_and_file)
	_run_test("save_manager_v2_v1_personal_bests_migration", _test_save_manager_v2_v1_personal_bests_migration)
	_run_test("save_manager_v2_idempotent_reward_claiming_and_corrupt_recovery", _test_save_manager_v2_idempotent_reward_claiming_and_corrupt_recovery)
	_run_test("save_manager_v2_handle_regex_level_locks_and_script_drafts", _test_save_manager_v2_handle_regex_level_locks_and_script_drafts)

	return {
		"tests_run": _tests_run,
		"failures": _failures.duplicate(),
	}


func _run_test(name: String, fn_ref: Callable) -> void:
	_tests_run += 1
	var before: int = _failures.size()
	var completed: Variant = fn_ref.call()
	if completed != true:
		_failures.append("%s aborted unexpectedly before completion" % name)
	if _failures.size() == before and completed == true:
		print("[TIER1][SAVE_V2] PASS: %s" % name)


func _assert_true(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)


func _assert_eq(actual: Variant, expected: Variant, msg: String) -> void:
	if actual != expected:
		_failures.append("%s: expected '%s', got '%s'" % [msg, str(expected), str(actual)])


func _remove_user_file(user_path: String) -> void:
	if FileAccess.file_exists(user_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(user_path))


func _test_capability_catalog_bitmask_and_vm_limits() -> bool:
	# Arrange & Act
	var all_ids: Array[String] = CapabilityCatalog.get_all_ids()
	var seen_bits: Dictionary = {}
	for cid in all_ids:
		var bit: int = CapabilityCatalog.get_bit(cid)
		seen_bits[bit] = cid

	var starter_mask: int = CapabilityCatalog.DEFAULT_MASK
	var custom_mask: int = CapabilityCatalog.encode_mask([
		CapabilityCatalog.CAP_WIND_GRAV_PROBE,
		CapabilityCatalog.CAP_LIDAR_ARRAY,
	])
	var decoded: Array[String] = CapabilityCatalog.decode_mask(custom_mask)
	var after_add: int = CapabilityCatalog.add_capability(custom_mask, CapabilityCatalog.CAP_VM_TIER_2)
	var after_rem: int = CapabilityCatalog.remove_capability(after_add, CapabilityCatalog.CAP_LIDAR_ARRAY)
	var after_rem_starter: int = CapabilityCatalog.remove_capability(starter_mask, CapabilityCatalog.CAP_BASE_TELEMETRY)

	var lim_t1: Dictionary = CapabilityCatalog.get_vm_limits_for_mask(starter_mask)
	var lim_t2: Dictionary = CapabilityCatalog.get_vm_limits_for_mask(after_add)
	var lim_t3: Dictionary = CapabilityCatalog.get_vm_limits_for_mask(CapabilityCatalog.ALL_MASK)

	var tel_starter: PackedStringArray = CapabilityCatalog.get_allowed_telemetry_for_mask(starter_mask)
	var tel_custom: PackedStringArray = CapabilityCatalog.get_allowed_telemetry_for_mask(custom_mask)
	var math_starter: PackedStringArray = CapabilityCatalog.get_allowed_math_builtins_for_mask(starter_mask)
	var math_t3: PackedStringArray = CapabilityCatalog.get_allowed_math_builtins_for_mask(CapabilityCatalog.ALL_MASK)

	# Assert
	_assert_eq(all_ids.size(), 8, "Catalog must define all 8 v2 capabilities")
	_assert_eq(seen_bits.size(), 8, "All 8 capabilities must have distinct bit positions")
	_assert_eq(CapabilityCatalog.ALL_MASK, 255, "ALL_MASK must cover bits 0..7")
	_assert_eq(starter_mask, 1, "DEFAULT_MASK must be bit 0 (base_telemetry)")

	_assert_true(CapabilityCatalog.is_valid_mask(starter_mask), "Starter mask must be valid")
	_assert_true(CapabilityCatalog.is_valid_mask(CapabilityCatalog.ALL_MASK), "ALL_MASK must be valid")
	_assert_true(not CapabilityCatalog.is_valid_mask(0), "Mask without base_telemetry must be invalid")
	_assert_true(not CapabilityCatalog.is_valid_mask(-1), "Negative mask must be invalid")
	_assert_true(not CapabilityCatalog.is_valid_mask(1 << 10), "Mask with unknown high bits must be invalid")

	_assert_eq(decoded, [
		CapabilityCatalog.CAP_BASE_TELEMETRY,
		CapabilityCatalog.CAP_WIND_GRAV_PROBE,
		CapabilityCatalog.CAP_LIDAR_ARRAY,
	], "decode_mask must return canonical ordered capability IDs")
	_assert_true(CapabilityCatalog.has_capability(after_add, CapabilityCatalog.CAP_VM_TIER_2), "add_capability sets bit")
	_assert_true(not CapabilityCatalog.has_capability(after_rem, CapabilityCatalog.CAP_LIDAR_ARRAY), "remove_capability clears bit")
	_assert_eq(after_rem_starter, starter_mask, "remove_capability must never strip base_telemetry")

	_assert_eq(int(lim_t1["vm_tier"]), 1, "Starter mask must use VM tier 1")
	_assert_eq(int(lim_t2["vm_tier"]), 2, "vm_tier_2 bit must raise VM tier to 2")
	_assert_eq(int(lim_t3["vm_tier"]), 3, "vm_tier_3_math bit must raise VM tier to 3")
	_assert_true(int(lim_t1["gas_limit"]) < int(lim_t2["gas_limit"]) and int(lim_t2["gas_limit"]) < int(lim_t3["gas_limit"]), "Gas caps must strictly increase across VM tiers")

	_assert_true(not ("wind_x" in tel_starter), "wind_x must be locked without wind_grav_probe")
	_assert_true("wind_x" in tel_custom and "lidar_x" in tel_custom, "Equipped sensors must expose wind_x and lidar_x")
	_assert_true(not ("atan2" in math_starter) and ("atan2" in math_t3), "Trig math builtins must gate on vm_tier_3_math")
	_assert_eq(CapabilityCatalog.get_required_capability_for_telemetry("threat_dist"), CapabilityCatalog.CAP_THREAT_RADAR, "threat_dist maps to threat_radar")
	_assert_eq(CapabilityCatalog.get_required_capability_for_builtin("atan2"), CapabilityCatalog.CAP_VM_TIER_3_MATH, "atan2 maps to vm_tier_3_math")
	return true


func _test_save_manager_v2_roundtrip_hybrid_unlocks_and_level_progress() -> bool:
	# Arrange: Isolated save file and nonexistent v1 path
	var save_path: String = "user://test_tier1_save_v2_roundtrip.json"
	var missing_v1: String = "user://test_tier1_save_v2_missing_v1.json"
	_remove_user_file(save_path)
	_remove_user_file(missing_v1)

	var mgr = SaveManagerV2.new(save_path, missing_v1)
	_assert_eq(mgr.get_credits(), 0, "Fresh save starts with 0 credits")
	_assert_eq(mgr.get_capability_mask(), CapabilityCatalog.DEFAULT_MASK, "Fresh save starts with starter mask")

	# Act 1: Hybrid blueprint + credit gate enforcement
	var buy_locked: Dictionary = mgr.purchase_capability(CapabilityCatalog.CAP_WIND_GRAV_PROBE)
	_assert_true(not bool(buy_locked["ok"]), "Cannot purchase capability while blueprint is locked")

	_assert_true(bool(mgr.unlock_blueprint(CapabilityCatalog.CAP_WIND_GRAV_PROBE)["ok"]), "Blueprint unlock succeeds")
	var buy_poor: Dictionary = mgr.purchase_capability(CapabilityCatalog.CAP_WIND_GRAV_PROBE)
	_assert_true(not bool(buy_poor["ok"]), "Cannot purchase capability with insufficient credits")

	mgr.claim_reward("E03:clear", 200)
	var buy_ok: Dictionary = mgr.purchase_capability(CapabilityCatalog.CAP_WIND_GRAV_PROBE)
	_assert_true(bool(buy_ok["ok"]), "Purchasing unlocked capability with enough credits must succeed")
	_assert_eq(mgr.get_credits(), 50, "Credits deducted by exact capability cost (200 - 150 = 50)")
	_assert_true(CapabilityCatalog.has_capability(mgr.get_capability_mask(), CapabilityCatalog.CAP_WIND_GRAV_PROBE), "Purchased capability is equipped in bitmask")

	# Unequip and re-equip checks
	_assert_true(not bool(mgr.set_capability_equipped(CapabilityCatalog.CAP_BASE_TELEMETRY, false)["ok"]), "Cannot unequip base_telemetry")
	_assert_true(bool(mgr.set_capability_equipped(CapabilityCatalog.CAP_WIND_GRAV_PROBE, false)["ok"]), "Can unequip purchased sensor")
	_assert_eq(mgr.get_capability_mask(), CapabilityCatalog.DEFAULT_MASK, "Unequipping sensor clears its bit")
	_assert_true(bool(mgr.set_capability_equipped(CapabilityCatalog.CAP_WIND_GRAV_PROBE, true)["ok"]), "Can re-equip purchased sensor")

	# Act 2: Handle & level progress (monotonic medals + secondary objectives + best replay)
	_assert_true(bool(mgr.set_player_handle("pilot_zero")["ok"]), "Valid player handle saves cleanly")
	mgr.record_level_progress("E01", "autopilot", SaveManagerV2.MEDAL_SILVER, ["zero_damage"], {
		"level_id": "E01", "mode": "autopilot", "seed": 1001, "score": 780, "tick": 1800, "verified": true, "run_hash": "hash_a",
	}, "fn on_tick() { set_thrust(0.2, 0.0, 0.0, 0.0, 0.0) }")
	# Attempt medal downgrade + worse replay -> must NOT downgrade
	mgr.record_level_progress("E01", "autopilot", SaveManagerV2.MEDAL_BRONZE, ["zero_damage", "fuel_50"], {
		"level_id": "E01", "mode": "autopilot", "seed": 1001, "score": 610, "tick": 2100, "verified": true, "run_hash": "hash_worse",
	})

	# Act 3: Reload into fresh SaveManagerV2 instance
	var reloaded = SaveManagerV2.new(save_path, missing_v1)
	var e01: Dictionary = reloaded.get_level_progress("E01")

	# Assert
	_assert_eq(reloaded.get_credits(), 50, "Reloaded credits match")
	_assert_eq(reloaded.get_player_handle(), "pilot_zero", "Reloaded player handle matches")
	_assert_eq(reloaded.get_capability_mask(), mgr.get_capability_mask(), "Reloaded capability_mask matches")
	_assert_eq(str(e01["best_medal"]["autopilot"]), SaveManagerV2.MEDAL_SILVER, "Medal must not downgrade from silver to bronze")
	_assert_eq(e01["secondary_completed"].size(), 2, "Secondary objectives merge idempotently without duplicates")
	_assert_eq(str(e01["best_replay"]["autopilot"]["run_hash"]), "hash_a", "Worse replay must not overwrite better verified replay")
	_assert_true(str(e01["saved_script"]).contains("set_thrust"), "Saved script persists across reload")

	_remove_user_file(save_path)
	return true


func _test_save_manager_v2_json_export_import_string_and_file() -> bool:
	# Arrange
	var src_path: String = "user://test_tier1_save_v2_src.json"
	var dst_path: String = "user://test_tier1_save_v2_dst.json"
	var export_file: String = "user://test_tier1_save_v2_export.json"
	var missing_v1: String = "user://test_tier1_save_v2_no_v1.json"
	for p in [src_path, dst_path, export_file, missing_v1]:
		_remove_user_file(p)

	var src = SaveManagerV2.new(src_path, missing_v1)
	src.set_player_handle("ace_pilot")
	src.claim_reward("E01:clear", 120)
	src.claim_reward("E02:medal:gold", 250)
	src.unlock_blueprint(CapabilityCatalog.CAP_WIND_GRAV_PROBE)
	src.purchase_capability(CapabilityCatalog.CAP_WIND_GRAV_PROBE)
	src.record_level_progress("E02", "manual", SaveManagerV2.MEDAL_GOLD, ["soft_touchdown"])

	# Act 1: Export string + export file, import into fresh destination SaveManagerV2
	var exported_str: String = src.export_save_json()
	var exp_file_res: Dictionary = src.export_save_to_file(export_file)
	var dst = SaveManagerV2.new(dst_path, missing_v1)
	var imp_str_res: Dictionary = dst.import_save_json(exported_str, true)
	var dst_from_file = SaveManagerV2.new(dst_path, missing_v1, false)
	var imp_file_res: Dictionary = dst_from_file.import_save_from_file(export_file, true)

	# Act 2: Negative import paths must fail loudly and preserve existing state
	var credits_before_bad: int = dst.get_credits()
	var bad_json: Dictionary = dst.import_save_json("{broken json!!")
	var bad_schema: Dictionary = dst.import_save_json(JSON.stringify({"schema_version": 99, "credits": 0}))
	var bad_neg_credits: Dictionary = dst.import_save_json(JSON.stringify({
		"schema_version": 2, "credits": -50, "claimed_rewards": {},
		"unlocked_blueprints": ["base_telemetry"], "purchased_capabilities": ["base_telemetry"],
		"equipped_capabilities": ["base_telemetry"], "levels": {},
	}))
	var bad_mask: Dictionary = dst.import_save_json(JSON.stringify({
		"schema_version": 2, "credits": 10, "claimed_rewards": {},
		"unlocked_blueprints": ["base_telemetry"], "purchased_capabilities": ["base_telemetry"],
		"equipped_capabilities": ["base_telemetry"], "capability_mask": 4096, "levels": {},
	}))
	var bad_missing_file: Dictionary = dst.import_save_from_file("user://nonexistent_save_import_file.json")

	# Assert
	_assert_true(bool(exp_file_res["ok"]), "export_save_to_file must succeed")
	_assert_true(bool(imp_str_res["ok"]), "import_save_json must succeed on exported payload")
	_assert_true(bool(imp_file_res["ok"]), "import_save_from_file must succeed on exported file")
	_assert_eq(dst.get_credits(), src.get_credits(), "Imported string save credits match")
	_assert_eq(dst.get_player_handle(), "ace_pilot", "Imported string save handle matches")
	_assert_eq(dst.get_capability_mask(), src.get_capability_mask(), "Imported string save capability_mask matches")
	_assert_eq(dst_from_file.get_level_progress("E02")["best_medal"]["manual"], SaveManagerV2.MEDAL_GOLD, "Imported file level medal matches")

	_assert_true(not bool(bad_json["ok"]), "Malformed JSON import must fail")
	_assert_true(not bool(bad_schema["ok"]), "Unsupported schema_version import must fail")
	_assert_true(not bool(bad_neg_credits["ok"]), "Negative credits import must fail")
	_assert_true(not bool(bad_mask["ok"]), "Invalid capability_mask import must fail")
	_assert_true(not bool(bad_missing_file["ok"]), "Nonexistent import file must fail")
	_assert_eq(dst.get_credits(), credits_before_bad, "Failed imports must never mutate in-memory save state")

	for p in [src_path, dst_path, export_file]:
		_remove_user_file(p)
	return true


func _test_save_manager_v2_v1_personal_bests_migration() -> bool:
	# Arrange: Create a realistic legacy v1 personal_bests.json with valid + MISMATCH entries
	var save_path: String = "user://test_tier1_save_v2_mig.json"
	var v1_path: String = "user://test_tier1_legacy_v1_pb.json"
	_remove_user_file(save_path)
	_remove_user_file(v1_path)

	var v1_payload: Dictionary = {
		"schema_version": 1,
		"by_level_mode": {
			"calibration|autopilot": {
				"level_id": "calibration", "mode": "autopilot", "seed": 1001,
				"best_score": 698, "fewest_ticks": 2478, "fuel_remaining": 57.22,
				"initial_fuel": 100.0, "hull_damage": 0.0, "verified": true, "verdict": "VERIFIED",
				"run_hash": "legacy_hash_l1",
			},
			"crosswind|manual": {
				"level_id": "crosswind", "mode": "manual", "seed": 2025,
				"best_score": 520, "fewest_ticks": 1900, "fuel_remaining": 40.0,
				"initial_fuel": 120.0, "hull_damage": 8.5, "verified": true, "verdict": "VERIFIED",
				"run_hash": "legacy_hash_l2",
			},
			"triple_gate|autopilot": {
				"level_id": "triple_gate", "mode": "autopilot", "seed": 4049,
				"best_score": 999, "fewest_ticks": 1000, "fuel_remaining": 200.0,
				"initial_fuel": 252.0, "hull_damage": 0.0, "verified": false, "verdict": "MISMATCH",
				"run_hash": "bad_mismatch_hash",
			},
		},
		"by_seed": {},
	}
	var f: FileAccess = FileAccess.open(v1_path, FileAccess.WRITE)
	f.store_string(JSON.stringify(v1_payload, "\t") + "\n")
	f.close()

	# Act: First load triggers automatic v1 -> v2 migration; second explicit migration must be idempotent
	var mgr = SaveManagerV2.new(save_path, v1_path)
	var credits_after_first: int = mgr.get_credits()
	var second_mig: Dictionary = mgr.migrate_from_v1_file(v1_path, true)
	var reloaded = SaveManagerV2.new(save_path, v1_path)

	# Assert
	_assert_eq(mgr.get_last_migrated_count(), 2, "Must migrate exactly 2 valid v1 records and skip MISMATCH")
	_assert_eq(credits_after_first, 2 * SaveManagerV2.V1_MIGRATION_CREDITS_PER_LEVEL, "Must grant deterministic one-time migration credits per migrated level")
	_assert_eq(int(second_mig["credits_granted"]), 0, "Re-running v1 migration must grant 0 duplicate credits")
	_assert_eq(mgr.get_credits(), credits_after_first, "Total credits must remain idempotent after repeat migration")

	var e01: Dictionary = reloaded.get_level_progress("E01")
	var e02: Dictionary = reloaded.get_level_progress("E02")
	var e04: Dictionary = reloaded.get_level_progress("E04")
	_assert_true(bool(e01["unlocked"]) and bool(e02["unlocked"]), "Migrated v1 levels must unlock E01 and E02")
	_assert_true(reloaded.is_level_unlocked("E03"), "Migrating cleared E02 must unlock successor E03 in V2_LEVEL_ORDER")
	_assert_eq(str(e01["best_medal"]["autopilot"]), SaveManagerV2.MEDAL_SILVER, "Clean >= 650 v1 run migrates as silver")
	_assert_eq(str(e02["best_medal"]["manual"]), SaveManagerV2.MEDAL_BRONZE, "Damaged < 650 v1 run migrates as bronze")
	_assert_eq(str(e01["best_replay"]["autopilot"]["run_hash"]), "legacy_hash_l1", "Migrated v1 replay hash preserved")
	_assert_true(not bool(e04["unlocked"]), "Skipped MISMATCH v1 entry must not unlock E04")
	# Case-insensitive canonical level_id lookup parity
	_assert_true(reloaded.is_level_unlocked("e03"), "Lowercase level_id lookup must resolve canonically to E03")
	_assert_eq(reloaded.get_highest_medal_for_level("e01"), SaveManagerV2.MEDAL_SILVER, "Lowercase e01 medal lookup must match E01")
	reloaded.save_script_draft("e02", "fn on_tick() {}", false)
	_assert_eq(reloaded.get_saved_script("E02"), "fn on_tick() {}", "Lowercase save_script_draft must store under canonical E02 key")

	_remove_user_file(save_path)
	_remove_user_file(v1_path)
	return true


func _test_save_manager_v2_idempotent_reward_claiming_and_corrupt_recovery() -> bool:
	# Arrange
	var save_path: String = "user://test_tier1_save_v2_rewards.json"
	var missing_v1: String = "user://test_tier1_save_v2_rewards_v1.json"
	_remove_user_file(save_path)
	_remove_user_file(missing_v1)

	var mgr = SaveManagerV2.new(save_path, missing_v1)

	# Act 1: Idempotent reward claiming + negative reward inputs
	var g1: Dictionary = mgr.claim_reward("E01:clear", 100)
	var g1_dup: Dictionary = mgr.claim_reward("E01:clear", 100)
	var g2: Dictionary = mgr.claim_reward("E01:medal:bronze", 50)
	var g3: Dictionary = mgr.claim_reward("E01:sec:zero_damage", 75)
	var g3_dup: Dictionary = mgr.claim_reward("E01:sec:zero_damage", 999)
	var g_empty: Dictionary = mgr.claim_reward("   ", 50)
	var g_zero: Dictionary = mgr.claim_reward("E01:bad", 0)
	var g_neg: Dictionary = mgr.claim_reward("E01:bad_neg", -25)

	# Assert 1
	_assert_true(bool(g1["granted"]) and int(g1["credits_added"]) == 100, "First reward claim must grant credits")
	_assert_true(not bool(g1_dup["granted"]) and bool(g1_dup["already_claimed"]) and int(g1_dup["credits_added"]) == 0, "Duplicate reward claim must be idempotent")
	_assert_true(bool(g2["granted"]) and bool(g3["granted"]), "Distinct milestone reward keys must grant independently")
	_assert_true(not bool(g3_dup["granted"]) and bool(g3_dup["already_claimed"]), "Secondary objective reward key must not double-pay")
	_assert_true(not bool(g_empty["granted"]) and not bool(g_zero["granted"]) and not bool(g_neg["granted"]), "Invalid reward key or non-positive amount must be rejected")
	_assert_eq(mgr.get_credits(), 225, "Total credits must equal exact sum of unique claimed grants (100 + 50 + 75)")
	_assert_true(mgr.is_reward_claimed("E01:clear") and mgr.is_reward_claimed("E01:sec:zero_damage"), "Claimed keys tracked")

	# Act 2: Corrupt save_v2.json recovery
	var f: FileAccess = FileAccess.open(save_path, FileAccess.WRITE)
	f.store_string("{corrupt save_v2 payload!!!")
	f.close()
	var recovered = SaveManagerV2.new(save_path, missing_v1)

	# Assert 2
	_assert_true(recovered.was_recovered_from_corrupt_file(), "Corrupt save_v2.json must trigger safe recovery")
	_assert_eq(recovered.get_credits(), 0, "Recovered save must reset cleanly to 0 credits")
	_assert_eq(recovered.get_capability_mask(), CapabilityCatalog.DEFAULT_MASK, "Recovered save must restore starter capability mask")

	_remove_user_file(save_path)
	return true


func _test_save_manager_v2_handle_regex_level_locks_and_script_drafts() -> bool:
	# Arrange
	var save_path: String = "user://test_tier1_save_v2_step3.json"
	var missing_v1: String = "user://test_tier1_save_v2_step3_v1.json"
	_remove_user_file(save_path)
	_remove_user_file(missing_v1)

	var mgr = SaveManagerV2.new(save_path, missing_v1)

	# Act & Assert 1: Unified handle regex validation (^[A-Za-z0-9_-]{2,24}$)
	_assert_true(not bool(mgr.set_player_handle("A")["ok"]), "1-char handle must be rejected")
	_assert_true(not bool(mgr.set_player_handle("Bad Handle")["ok"]), "Handle with spaces must be rejected")
	_assert_true(not bool(mgr.set_player_handle("Bad!Name")["ok"]), "Handle with punctuation must be rejected")
	_assert_true(not bool(mgr.set_player_handle("A".repeat(25))["ok"]), "25-char handle must be rejected")
	var valid_h: Dictionary = mgr.set_player_handle("Pilot_01-X")
	_assert_true(bool(valid_h["ok"]) and mgr.get_player_handle() == "Pilot_01-X", "Valid regex handle must persist")

	# Act & Assert 2: Progression locks (E01 unlocked, E02..EX05 locked until unlocked)
	_assert_true(mgr.is_level_unlocked("E01"), "E01 must start unlocked")
	_assert_true(not mgr.is_level_unlocked("E02"), "E02 must start locked")
	_assert_true(not mgr.is_level_unlocked("EX05"), "EX05 must start locked")
	_assert_true(mgr.is_level_unlocked("calibration"), "Legacy v1 levels remain accessible")
	mgr.unlock_level("E02", true)
	_assert_true(mgr.is_level_unlocked("E02"), "E02 must report unlocked after unlock_level()")

	# Act & Assert 3: Per-level script draft save/restore/clear without unlocking locked levels
	var draft_src: String = "fn on_tick() {\n\tset_thrust(0.5, 0.0, 0.0, 0.0, 0.0)\n}\n"
	_assert_true(bool(mgr.save_script_draft("E01", draft_src, true)["ok"]), "save_script_draft must succeed on E01")
	_assert_true(bool(mgr.save_script_draft("M01", draft_src, true)["ok"]), "save_script_draft on locked level must not unlock it")
	_assert_true(not mgr.is_level_unlocked("M01"), "Saving a draft must never unlock a locked level")

	var reloaded = SaveManagerV2.new(save_path, missing_v1)
	_assert_eq(reloaded.get_saved_script("E01"), draft_src, "Reloaded SaveManagerV2 must restore saved E01 script draft")
	_assert_true(bool(reloaded.clear_saved_script("E01", true)["ok"]), "clear_saved_script must succeed")
	_assert_eq(reloaded.get_saved_script("E01"), "", "Cleared script draft must return empty string")

	# Act & Assert 4: export_json_string() must never contain Supabase auth token fields
	var exported: String = reloaded.export_json_string()
	_assert_true(not exported.contains("access_token") and not exported.contains("refresh_token"), "SaveManagerV2.export_json_string() must exclude Supabase auth tokens")

	_remove_user_file(save_path)
	return true
