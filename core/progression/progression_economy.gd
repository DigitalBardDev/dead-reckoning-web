extends RefCounted

# Hybrid unlock economy: campaign blueprint prerequisites, idempotent milestone
# Credit grants, and capability purchase/equip management backed by SaveManagerV2.

const CapabilityCatalog = preload("res://core/progression/capability_catalog.gd")
const MedalEvaluator = preload("res://core/progression/medal_evaluator.gd")
const SaveManagerV2 = preload("res://core/progression/save_manager_v2.gd")
const Scoring = preload("res://core/sim/scoring.gd")

const CAMPAIGN_LEVEL_ORDER: Array[String] = [
	"E01", "E02", "E03", "E04", "E05",
	"M01", "M02", "M03", "M04", "M05",
	"H01", "H02", "H03", "H04", "H05",
	"XH01", "XH02", "XH03", "XH04", "XH05",
	"EX01", "EX02", "EX03", "EX04", "EX05",
]

const TIER_CREDIT_REWARDS: Dictionary = {
	MedalEvaluator.TIER_EASY: {
		"clear": 40,
		"bronze": 20,
		"silver": 35,
		"gold": 55,
		"secondary": 25,
	},
	MedalEvaluator.TIER_MEDIUM: {
		"clear": 50,
		"bronze": 25,
		"silver": 45,
		"gold": 70,
		"secondary": 30,
	},
	MedalEvaluator.TIER_HARD: {
		"clear": 60,
		"bronze": 30,
		"silver": 55,
		"gold": 85,
		"secondary": 40,
	},
	MedalEvaluator.TIER_EXTRA_HARD: {
		"clear": 75,
		"bronze": 35,
		"silver": 65,
		"gold": 100,
		"secondary": 45,
	},
	MedalEvaluator.TIER_EXTREME: {
		"clear": 90,
		"bronze": 45,
		"silver": 80,
		"gold": 120,
		"secondary": 55,
	},
}

const BLUEPRINT_GATES: Dictionary = {
	CapabilityCatalog.CAP_BASE_TELEMETRY: {
		"always": true,
		"any_cleared": [],
		"min_silver_medals": 0,
		"min_gold_medals": 0,
	},
	CapabilityCatalog.CAP_WIND_GRAV_PROBE: {
		"always": false,
		"any_cleared": ["E03", "E05"],
		"min_silver_medals": 0,
		"min_gold_medals": 0,
	},
	CapabilityCatalog.CAP_VM_TIER_2: {
		"always": false,
		"any_cleared": ["E05"],
		"min_silver_medals": 3,
		"min_gold_medals": 0,
	},
	CapabilityCatalog.CAP_DOOR_CYCLE_SENSOR: {
		"always": false,
		"any_cleared": ["M02"],
		"min_silver_medals": 0,
		"min_gold_medals": 0,
	},
	CapabilityCatalog.CAP_LIDAR_ARRAY: {
		"always": false,
		"any_cleared": ["M04"],
		"min_silver_medals": 0,
		"min_gold_medals": 0,
	},
	CapabilityCatalog.CAP_PAD_VECTOR_SENSOR: {
		"always": false,
		"any_cleared": ["M05"],
		"min_silver_medals": 0,
		"min_gold_medals": 0,
	},
	CapabilityCatalog.CAP_VM_TIER_3_MATH: {
		"always": false,
		"any_cleared": ["H03"],
		"min_silver_medals": 0,
		"min_gold_medals": 2,
	},
	CapabilityCatalog.CAP_THREAT_RADAR: {
		"always": false,
		"any_cleared": ["H05"],
		"min_silver_medals": 0,
		"min_gold_medals": 0,
	},
}


static func get_next_campaign_level(level_id: String) -> String:
	var idx: int = CAMPAIGN_LEVEL_ORDER.find(level_id)
	if idx < 0 or idx + 1 >= CAMPAIGN_LEVEL_ORDER.size():
		return ""
	return CAMPAIGN_LEVEL_ORDER[idx + 1]


static func get_reward_schedule(level_id: String, level_config: Dictionary = {}) -> Dictionary:
	var tier: String = MedalEvaluator.get_level_tier(level_id, level_config)
	return Dictionary(TIER_CREDIT_REWARDS.get(tier, TIER_CREDIT_REWARDS[MedalEvaluator.TIER_EASY])).duplicate(true)


static func clear_reward_key(level_id: String) -> String:
	return "clear:%s" % level_id.strip_edges()


static func medal_reward_key(level_id: String, medal: String) -> String:
	return "medal:%s:%s" % [level_id.strip_edges(), medal.strip_edges().to_lower()]


static func secondary_reward_key(level_id: String, objective_id: String) -> String:
	return "secondary:%s:%s" % [level_id.strip_edges(), objective_id.strip_edges()]


static func count_campaign_medals(save_manager: RefCounted) -> Dictionary:
	var levels: Dictionary = save_manager.get_all_level_progress()
	var cleared_count: int = 0
	var silver_or_better: int = 0
	var gold_count: int = 0
	var mode_counts: Dictionary = {
		"manual": {"bronze_or_better": 0, "silver_or_better": 0, "gold": 0},
		"autopilot": {"bronze_or_better": 0, "silver_or_better": 0, "gold": 0},
	}

	for lid in levels.keys():
		var entry: Dictionary = levels[lid]
		var bm: Dictionary = entry.get("best_medal", {})
		var best_rank: int = 0
		for mode_key in ["manual", "autopilot"]:
			var m_name: String = str(bm.get(mode_key, SaveManagerV2.MEDAL_NONE)).to_lower()
			var r: int = int(SaveManagerV2.MEDAL_RANK.get(m_name, 0))
			if r >= 1:
				mode_counts[mode_key]["bronze_or_better"] = int(mode_counts[mode_key]["bronze_or_better"]) + 1
			if r >= 2:
				mode_counts[mode_key]["silver_or_better"] = int(mode_counts[mode_key]["silver_or_better"]) + 1
			if r >= 3:
				mode_counts[mode_key]["gold"] = int(mode_counts[mode_key]["gold"]) + 1
			if r > best_rank:
				best_rank = r

		if best_rank >= 1:
			cleared_count += 1
		if best_rank >= 2:
			silver_or_better += 1
		if best_rank >= 3:
			gold_count += 1

	return {
		"cleared_count": cleared_count,
		"bronze_or_better": cleared_count,
		"silver_or_better": silver_or_better,
		"gold_count": gold_count,
		"by_mode": mode_counts,
	}


static func check_blueprint_gate(save_manager: RefCounted, cap_id: String) -> Dictionary:
	if not CapabilityCatalog.is_valid_id(cap_id):
		return {
			"valid": false,
			"capability_id": cap_id,
			"satisfied": false,
			"unlocked_in_save": false,
			"gate_description": "",
			"detail": "Unknown capability '%s'." % cap_id,
		}

	var cap_info: Dictionary = CapabilityCatalog.get_capability(cap_id)
	var gate_desc: String = str(cap_info.get("blueprint_gate", ""))
	var gate: Dictionary = BLUEPRINT_GATES.get(cap_id, {"always": false, "any_cleared": [], "min_silver_medals": 0, "min_gold_medals": 0})
	var unlocked_in_save: bool = save_manager.is_blueprint_unlocked(cap_id)

	if bool(gate.get("always", false)):
		return {
			"valid": true,
			"capability_id": cap_id,
			"satisfied": true,
			"unlocked_in_save": unlocked_in_save,
			"gate_description": gate_desc,
			"detail": "Starter capability.",
		}

	var any_cleared: Array = gate.get("any_cleared", [])
	for req_level in any_cleared:
		if save_manager.is_level_cleared(str(req_level)):
			return {
				"valid": true,
				"capability_id": cap_id,
				"satisfied": true,
				"unlocked_in_save": unlocked_in_save,
				"gate_description": gate_desc,
				"detail": "Satisfied by clearing %s." % str(req_level),
			}

	var counts: Dictionary = count_campaign_medals(save_manager)
	var min_silver: int = int(gate.get("min_silver_medals", 0))
	if min_silver > 0 and int(counts["silver_or_better"]) >= min_silver:
		return {
			"valid": true,
			"capability_id": cap_id,
			"satisfied": true,
			"unlocked_in_save": unlocked_in_save,
			"gate_description": gate_desc,
			"detail": "Satisfied by %d/%d Silver+ medals." % [int(counts["silver_or_better"]), min_silver],
		}

	var min_gold: int = int(gate.get("min_gold_medals", 0))
	if min_gold > 0 and int(counts["gold_count"]) >= min_gold:
		return {
			"valid": true,
			"capability_id": cap_id,
			"satisfied": true,
			"unlocked_in_save": unlocked_in_save,
			"gate_description": gate_desc,
			"detail": "Satisfied by %d/%d Gold medals." % [int(counts["gold_count"]), min_gold],
		}

	return {
		"valid": true,
		"capability_id": cap_id,
		"satisfied": false,
		"unlocked_in_save": unlocked_in_save,
		"gate_description": gate_desc,
		"detail": "Requires: %s." % gate_desc,
	}


static func evaluate_blueprint_unlocks(save_manager: RefCounted, persist: bool = true) -> Array[String]:
	var newly_unlocked: Array[String] = []
	for cid in CapabilityCatalog.CAPABILITY_ORDER:
		if save_manager.is_blueprint_unlocked(cid):
			continue
		var check: Dictionary = check_blueprint_gate(save_manager, cid)
		if bool(check["satisfied"]):
			var res: Dictionary = save_manager.unlock_blueprint(cid, false)
			if bool(res.get("unlocked", false)):
				newly_unlocked.append(cid)

	if persist and not newly_unlocked.is_empty():
		save_manager.save_to_disk()
	return newly_unlocked


static func get_capability_shop_status(save_manager: RefCounted, cap_id: String) -> Dictionary:
	if not CapabilityCatalog.is_valid_id(cap_id):
		return {
			"ok": false,
			"capability_id": cap_id,
			"reason_code": "UNKNOWN_CAPABILITY",
			"reason": "Unknown capability '%s'." % cap_id,
		}

	var cap_info: Dictionary = CapabilityCatalog.get_capability(cap_id)
	var gate_check: Dictionary = check_blueprint_gate(save_manager, cap_id)
	var bp_unlocked: bool = save_manager.is_blueprint_unlocked(cap_id) or bool(gate_check["satisfied"])
	var purchased: bool = save_manager.is_capability_purchased(cap_id)
	var equipped: bool = save_manager.is_capability_equipped(cap_id)
	var cost: int = int(cap_info["cost"])
	var credits: int = save_manager.get_credits()

	var can_purchase: bool = false
	var reason_code: String = "AVAILABLE"
	var reason: String = ""
	if purchased:
		reason_code = "ALREADY_PURCHASED"
		reason = "Already purchased."
	elif not bp_unlocked:
		reason_code = "BLUEPRINT_LOCKED"
		reason = "Blueprint locked (%s)." % str(cap_info["blueprint_gate"])
	elif credits < cost:
		reason_code = "INSUFFICIENT_CREDITS"
		reason = "Requires %d Credits (have %d)." % [cost, credits]
	else:
		can_purchase = true

	return {
		"ok": true,
		"capability_id": cap_id,
		"display_name": str(cap_info["display_name"]),
		"category": str(cap_info["category"]),
		"cost": cost,
		"credits": credits,
		"blueprint_gate": str(cap_info["blueprint_gate"]),
		"blueprint_satisfied": bool(gate_check["satisfied"]),
		"blueprint_unlocked": bp_unlocked,
		"purchased": purchased,
		"equipped": equipped,
		"can_purchase": can_purchase,
		"reason_code": reason_code,
		"reason": reason,
	}


static func purchase_capability(save_manager: RefCounted, cap_id: String, persist: bool = true) -> Dictionary:
	if not CapabilityCatalog.is_valid_id(cap_id):
		return {
			"ok": false,
			"reason_code": "UNKNOWN_CAPABILITY",
			"error": "Unknown capability '%s'." % cap_id,
			"credits": save_manager.get_credits(),
			"capability_mask": save_manager.get_capability_mask(),
		}

	evaluate_blueprint_unlocks(save_manager, false)

	if save_manager.is_capability_purchased(cap_id):
		return {
			"ok": false,
			"reason_code": "ALREADY_PURCHASED",
			"already_purchased": true,
			"error": "Capability '%s' is already purchased." % cap_id,
			"credits": save_manager.get_credits(),
			"capability_mask": save_manager.get_capability_mask(),
		}

	if not save_manager.is_blueprint_unlocked(cap_id):
		var gate_check: Dictionary = check_blueprint_gate(save_manager, cap_id)
		return {
			"ok": false,
			"reason_code": "BLUEPRINT_LOCKED",
			"error": "Blueprint for '%s' is locked (%s)." % [cap_id, str(gate_check["gate_description"])],
			"gate_description": str(gate_check["gate_description"]),
			"credits": save_manager.get_credits(),
			"capability_mask": save_manager.get_capability_mask(),
		}

	var cost: int = CapabilityCatalog.get_cost(cap_id)
	var credits: int = save_manager.get_credits()
	if credits < cost:
		return {
			"ok": false,
			"reason_code": "INSUFFICIENT_CREDITS",
			"error": "Insufficient credits (%d < %d) for '%s'." % [credits, cost, cap_id],
			"cost": cost,
			"credits": credits,
			"capability_mask": save_manager.get_capability_mask(),
		}

	var res: Dictionary = save_manager.purchase_capability(cap_id, persist)
	if not bool(res.get("ok", false)):
		return {
			"ok": false,
			"reason_code": "PURCHASE_FAILED",
			"error": str(res.get("error", "Purchase failed.")),
			"credits": save_manager.get_credits(),
			"capability_mask": save_manager.get_capability_mask(),
		}

	return {
		"ok": true,
		"reason_code": "OK",
		"capability_id": cap_id,
		"cost": int(res["cost"]),
		"credits": int(res["credits"]),
		"capability_mask": int(res["capability_mask"]),
	}


static func set_capability_equipped(
	save_manager: RefCounted,
	cap_id: String,
	equipped_flag: bool,
	persist: bool = true
) -> Dictionary:
	if not CapabilityCatalog.is_valid_id(cap_id):
		return {
			"ok": false,
			"reason_code": "UNKNOWN_CAPABILITY",
			"error": "Unknown capability '%s'." % cap_id,
			"capability_mask": save_manager.get_capability_mask(),
		}
	if cap_id == CapabilityCatalog.CAP_BASE_TELEMETRY and not equipped_flag:
		return {
			"ok": false,
			"reason_code": "STARTER_REQUIRED",
			"error": "Starter capability 'base_telemetry' cannot be unequipped.",
			"capability_mask": save_manager.get_capability_mask(),
		}
	if equipped_flag and not save_manager.is_capability_purchased(cap_id):
		return {
			"ok": false,
			"reason_code": "NOT_PURCHASED",
			"error": "Capability '%s' must be purchased before equipping." % cap_id,
			"capability_mask": save_manager.get_capability_mask(),
		}

	var res: Dictionary = save_manager.set_capability_equipped(cap_id, equipped_flag, persist)
	if not bool(res.get("ok", false)):
		return {
			"ok": false,
			"reason_code": "EQUIP_FAILED",
			"error": str(res.get("error", "Equip update failed.")),
			"capability_mask": save_manager.get_capability_mask(),
		}
	return {
		"ok": true,
		"reason_code": "OK",
		"capability_id": cap_id,
		"equipped": equipped_flag,
		"capability_mask": int(res["capability_mask"]),
	}


static func process_completed_run(
	save_manager: RefCounted,
	run_summary: Dictionary,
	level_config: Dictionary = {},
	replay_record: Dictionary = {},
	script_source: String = "",
	persist: bool = true
) -> Dictionary:
	if bool(run_summary.get("is_sandbox", false)) or bool(replay_record.get("is_sandbox", false)):
		return {
			"ok": false,
			"sandbox_blocked": true,
			"error": "Sandbox runs are unranked and cannot award progression.",
			"credits_earned": 0,
			"credits_total": save_manager.get_credits() if save_manager != null else 0,
			"unlocked_levels": [],
			"newly_unlocked_blueprints": [],
		}
	var level_id: String = str(run_summary.get("level_id", level_config.get("level_id", ""))).strip_edges()
	var mode: String = str(run_summary.get("mode", "autopilot")).strip_edges().to_lower()
	if level_id.is_empty():
		return {"ok": false, "error": "Run summary is missing level_id."}
	if mode != "manual" and mode != "autopilot":
		return {"ok": false, "error": "Unsupported run mode '%s'." % mode}

	var evaluation: Dictionary = MedalEvaluator.evaluate_run(run_summary, level_config)
	var status: String = str(evaluation["status"])
	if status != Scoring.STATUS_LANDED:
		return {
			"ok": true,
			"level_id": level_id,
			"mode": mode,
			"status": status,
			"medal": MedalEvaluator.MEDAL_NONE,
			"medal_upgraded": false,
			"best_medal": str(save_manager.get_level_progress(level_id)["best_medal"].get(mode, SaveManagerV2.MEDAL_NONE)),
			"secondary_objectives": evaluation["secondary_objectives"],
			"completed_secondary_ids": [],
			"newly_completed_secondary_ids": [],
			"credits_earned": 0,
			"credits_total": save_manager.get_credits(),
			"claimed_this_run": [],
			"skipped_already_claimed": [],
			"unlocked_levels": [],
			"newly_unlocked_blueprints": [],
			"medal_evaluation": evaluation,
		}

	var medal: String = str(evaluation["medal"])
	var medal_rank: int = int(evaluation["medal_rank"])
	var completed_secondaries: Array[String] = evaluation["completed_secondary_ids"]

	var prog_res: Dictionary = save_manager.record_level_progress(
		level_id,
		mode,
		medal,
		completed_secondaries,
		replay_record,
		script_source,
		false
	)
	if not bool(prog_res.get("ok", false)):
		return {"ok": false, "error": str(prog_res.get("error", "Failed to record level progress."))}

	var schedule: Dictionary = get_reward_schedule(level_id, level_config)
	var claimed_this_run: Array[Dictionary] = []
	var skipped_already_claimed: Array[String] = []
	var credits_earned: int = 0

	var reward_candidates: Array[Dictionary] = [
		{"key": clear_reward_key(level_id), "amount": int(schedule["clear"])},
	]
	if medal_rank >= 1:
		reward_candidates.append({"key": medal_reward_key(level_id, MedalEvaluator.MEDAL_BRONZE), "amount": int(schedule["bronze"])})
	if medal_rank >= 2:
		reward_candidates.append({"key": medal_reward_key(level_id, MedalEvaluator.MEDAL_SILVER), "amount": int(schedule["silver"])})
	if medal_rank >= 3:
		reward_candidates.append({"key": medal_reward_key(level_id, MedalEvaluator.MEDAL_GOLD), "amount": int(schedule["gold"])})
	for sid in completed_secondaries:
		reward_candidates.append({"key": secondary_reward_key(level_id, sid), "amount": int(schedule["secondary"])})

	for candidate in reward_candidates:
		var r_key: String = str(candidate["key"])
		var r_amount: int = int(candidate["amount"])
		var grant: Dictionary = save_manager.claim_reward(r_key, r_amount, false)
		if bool(grant.get("granted", false)):
			var added: int = int(grant.get("credits_added", 0))
			credits_earned += added
			claimed_this_run.append({"key": r_key, "amount": added})
		elif bool(grant.get("already_claimed", false)):
			skipped_already_claimed.append(r_key)

	var unlocked_levels: Array[String] = []
	var next_level: String = get_next_campaign_level(level_id)
	if not next_level.is_empty():
		var prev_next: Dictionary = save_manager.get_level_progress(next_level)
		if not bool(prev_next.get("unlocked", false)):
			save_manager.unlock_level(next_level, false)
			unlocked_levels.append(next_level)

	var newly_unlocked_bps: Array[String] = evaluate_blueprint_unlocks(save_manager, false)

	if persist:
		save_manager.save_to_disk()

	return {
		"ok": true,
		"level_id": level_id,
		"mode": mode,
		"status": status,
		"medal": medal,
		"medal_upgraded": bool(prog_res.get("medal_upgraded", false)),
		"best_medal": str(prog_res.get("best_medal", medal)),
		"secondary_objectives": evaluation["secondary_objectives"],
		"completed_secondary_ids": completed_secondaries,
		"newly_completed_secondary_ids": prog_res.get("new_secondaries", []),
		"credits_earned": credits_earned,
		"credits_total": save_manager.get_credits(),
		"claimed_this_run": claimed_this_run,
		"skipped_already_claimed": skipped_already_claimed,
		"unlocked_levels": unlocked_levels,
		"newly_unlocked_blueprints": newly_unlocked_bps,
		"medal_evaluation": evaluation,
	}
