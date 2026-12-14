extends RefCounted

# Deterministic Bronze/Silver/Gold medal and secondary objective evaluator
# supporting both manual and autopilot modes across all campaign tiers.

const Scoring = preload("res://core/sim/scoring.gd")

const MEDAL_NONE: String = "none"
const MEDAL_BRONZE: String = "bronze"
const MEDAL_SILVER: String = "silver"
const MEDAL_GOLD: String = "gold"

const MEDAL_RANK: Dictionary = {
	MEDAL_NONE: 0,
	MEDAL_BRONZE: 1,
	MEDAL_SILVER: 2,
	MEDAL_GOLD: 3,
}

const TIER_EASY: String = "easy"
const TIER_MEDIUM: String = "medium"
const TIER_HARD: String = "hard"
const TIER_EXTRA_HARD: String = "extra_hard"
const TIER_EXTREME: String = "extreme"

const DEFAULT_SAFE_VX: float = 3.0
const DEFAULT_SAFE_VY: float = 5.0
const DEFAULT_SAFE_ANGLE: float = 8.0
const DEFAULT_PAD_WIDTH: float = 140.0

const TIER_DEFAULT_MAX_TICKS: Dictionary = {
	TIER_EASY: 7200,
	TIER_MEDIUM: 8400,
	TIER_HARD: 9000,
	TIER_EXTRA_HARD: 9600,
	TIER_EXTREME: 10800,
}

const TIER_GOLD_TICK_RATIOS: Dictionary = {
	TIER_EASY: {"autopilot": 0.35, "manual": 0.42},
	TIER_MEDIUM: {"autopilot": 0.38, "manual": 0.45},
	TIER_HARD: {"autopilot": 0.40, "manual": 0.47},
	TIER_EXTRA_HARD: {"autopilot": 0.42, "manual": 0.50},
	TIER_EXTREME: {"autopilot": 0.45, "manual": 0.52},
}

const TIER_THRESHOLDS: Dictionary = {
	TIER_EASY: {
		"autopilot": {
			"silver_max_damage": 10.0,
			"silver_min_fuel_ratio": 0.30,
			"gold_max_damage": 0.0,
			"gold_min_fuel_ratio": 0.45,
			"gold_max_ticks": 2520,
			"gold_max_dx_ratio": 0.25,
			"gold_max_avg_gas": 260.0,
		},
		"manual": {
			"silver_max_damage": 10.0,
			"silver_min_fuel_ratio": 0.25,
			"gold_max_damage": 0.0,
			"gold_min_fuel_ratio": 0.38,
			"gold_max_ticks": 3024,
			"gold_max_dx_ratio": 0.30,
			"gold_max_avg_gas": -1.0,
		},
	},
	TIER_MEDIUM: {
		"autopilot": {
			"silver_max_damage": 5.0,
			"silver_min_fuel_ratio": 0.28,
			"gold_max_damage": 0.0,
			"gold_min_fuel_ratio": 0.40,
			"gold_max_ticks": 3192,
			"gold_max_dx_ratio": 0.25,
			"gold_max_avg_gas": 340.0,
		},
		"manual": {
			"silver_max_damage": 5.0,
			"silver_min_fuel_ratio": 0.22,
			"gold_max_damage": 0.0,
			"gold_min_fuel_ratio": 0.32,
			"gold_max_ticks": 3780,
			"gold_max_dx_ratio": 0.30,
			"gold_max_avg_gas": -1.0,
		},
	},
	TIER_HARD: {
		"autopilot": {
			"silver_max_damage": 0.0,
			"silver_min_fuel_ratio": 0.30,
			"gold_max_damage": 0.0,
			"gold_min_fuel_ratio": 0.45,
			"gold_max_ticks": 3600,
			"gold_max_dx_ratio": 0.25,
			"gold_max_avg_gas": 450.0,
		},
		"manual": {
			"silver_max_damage": 0.0,
			"silver_min_fuel_ratio": 0.22,
			"gold_max_damage": 0.0,
			"gold_min_fuel_ratio": 0.35,
			"gold_max_ticks": 4230,
			"gold_max_dx_ratio": 0.30,
			"gold_max_avg_gas": -1.0,
		},
	},
	TIER_EXTRA_HARD: {
		"autopilot": {
			"silver_max_damage": 0.0,
			"silver_min_fuel_ratio": 0.25,
			"gold_max_damage": 0.0,
			"gold_min_fuel_ratio": 0.40,
			"gold_max_ticks": 4032,
			"gold_max_dx_ratio": 0.22,
			"gold_max_avg_gas": 550.0,
		},
		"manual": {
			"silver_max_damage": 0.0,
			"silver_min_fuel_ratio": 0.18,
			"gold_max_damage": 0.0,
			"gold_min_fuel_ratio": 0.30,
			"gold_max_ticks": 4800,
			"gold_max_dx_ratio": 0.28,
			"gold_max_avg_gas": -1.0,
		},
	},
	TIER_EXTREME: {
		"autopilot": {
			"silver_max_damage": 0.0,
			"silver_min_fuel_ratio": 0.20,
			"gold_max_damage": 0.0,
			"gold_min_fuel_ratio": 0.35,
			"gold_max_ticks": 4860,
			"gold_max_dx_ratio": 0.20,
			"gold_max_avg_gas": 650.0,
		},
		"manual": {
			"silver_max_damage": 0.0,
			"silver_min_fuel_ratio": 0.15,
			"gold_max_damage": 0.0,
			"gold_min_fuel_ratio": 0.25,
			"gold_max_ticks": 5616,
			"gold_max_dx_ratio": 0.25,
			"gold_max_avg_gas": -1.0,
		},
	},
}


static func get_level_tier(level_id: String, level_config: Dictionary = {}) -> String:
	var explicit: String = str(level_config.get("tier", level_config.get("difficulty", ""))).strip_edges().to_lower()
	if explicit in [TIER_EASY, TIER_MEDIUM, TIER_HARD, TIER_EXTRA_HARD, TIER_EXTREME]:
		return explicit

	var lid: String = level_id.strip_edges().to_upper()
	if lid.begins_with("EX"):
		return TIER_EXTREME
	if lid.begins_with("XH"):
		return TIER_EXTRA_HARD
	if lid.begins_with("H"):
		return TIER_HARD
	if lid.begins_with("M"):
		return TIER_MEDIUM
	if lid.begins_with("E"):
		return TIER_EASY

	match level_id.strip_edges().to_lower():
		"calibration":
			return TIER_EASY
		"crosswind":
			return TIER_MEDIUM
		"takeoff_obstacle", "triple_gate":
			return TIER_HARD
		_:
			return TIER_EASY


static func get_medal_thresholds(level_id: String, mode: String, level_config: Dictionary = {}) -> Dictionary:
	var clean_mode: String = _normalize_mode(mode)
	var tier: String = get_level_tier(level_id, level_config)
	var tier_table: Dictionary = TIER_THRESHOLDS.get(tier, TIER_THRESHOLDS[TIER_EASY])
	var thresholds: Dictionary = Dictionary(tier_table.get(clean_mode, tier_table["autopilot"])).duplicate(true)

	var default_max_ticks: int = int(TIER_DEFAULT_MAX_TICKS.get(tier, 7200))
	var max_ticks: int = maxi(1, int(level_config.get("max_ticks", default_max_ticks)))
	var ratio_map: Dictionary = TIER_GOLD_TICK_RATIOS.get(tier, TIER_GOLD_TICK_RATIOS[TIER_EASY])
	var tick_ratio: float = float(ratio_map.get(clean_mode, 0.40))
	thresholds["gold_max_ticks"] = int(round(float(max_ticks) * tick_ratio))

	var overrides_var: Variant = level_config.get("medal_thresholds", null)
	if overrides_var is Dictionary:
		var overrides: Dictionary = overrides_var
		if overrides.has(clean_mode) and overrides[clean_mode] is Dictionary:
			for k in overrides[clean_mode].keys():
				thresholds[k] = overrides[clean_mode][k]
		else:
			for k in overrides.keys():
				if k != "manual" and k != "autopilot":
					thresholds[k] = overrides[k]

	return thresholds


static func get_secondary_objectives(level_id: String, mode: String, level_config: Dictionary = {}) -> Array[Dictionary]:
	var clean_mode: String = _normalize_mode(mode)
	var explicit_var: Variant = level_config.get("secondary_objectives", null)
	if explicit_var is Array and explicit_var.size() == 2:
		var custom_out: Array[Dictionary] = []
		for item in explicit_var:
			if item is Dictionary:
				custom_out.append(Dictionary(item).duplicate(true))
		if custom_out.size() == 2:
			return custom_out

	var tier: String = get_level_tier(level_id, level_config)
	var manual_thresholds: Dictionary = get_medal_thresholds(level_id, "manual", level_config)
	var manual_gold_ticks: int = int(manual_thresholds.get("gold_max_ticks", 3000))
	var manual_obj_ticks: int = maxi(manual_gold_ticks, int(round(float(manual_gold_ticks) * 1.05)))
	match tier:
		TIER_EASY:
			var fuel_target: float = 0.42 if clean_mode == "autopilot" else 0.35
			return [
				{
					"id": "soft_touchdown",
					"type": "soft_touchdown",
					"title": "Soft Touchdown",
					"description": "Zero hull damage and touchdown velocity/angle <= 75% of safe tolerances.",
					"params": {"tolerance_scale": 0.75},
				},
				{
					"id": "fuel_reserve",
					"type": "fuel_reserve",
					"title": "Fuel Reserve",
					"description": "Land with at least %d%% fuel remaining." % int(round(fuel_target * 100.0)),
					"params": {"min_fuel_ratio": fuel_target},
				},
			]
		TIER_MEDIUM:
			return [
				{
					"id": "soft_touchdown",
					"type": "soft_touchdown",
					"title": "Soft Touchdown",
					"description": "Zero hull damage and touchdown velocity/angle <= 75% of safe tolerances.",
					"params": {"tolerance_scale": 0.75},
				},
				{
					"id": "efficiency",
					"type": "efficiency",
					"title": "Lean Flight",
					"description": "Autopilot: <= 260 avg gas/tick; Manual: clear within %d ticks." % manual_obj_ticks,
					"params": {"max_avg_gas": 260.0, "manual_max_ticks": manual_obj_ticks},
				},
			]
		TIER_HARD:
			var hard_fuel: float = 0.40 if clean_mode == "autopilot" else 0.30
			return [
				{
					"id": "bullseye",
					"type": "bullseye",
					"title": "Pad Bullseye",
					"description": "Zero hull damage and touch down within 20% of pad width from center.",
					"params": {"max_dx_ratio": 0.20},
				},
				{
					"id": "fuel_reserve",
					"type": "fuel_reserve",
					"title": "Fuel Reserve",
					"description": "Land with at least %d%% fuel remaining." % int(round(hard_fuel * 100.0)),
					"params": {"min_fuel_ratio": hard_fuel},
				},
			]
		TIER_EXTRA_HARD:
			return [
				{
					"id": "bullseye",
					"type": "bullseye",
					"title": "Pad Bullseye",
					"description": "Zero hull damage and touch down within 18% of pad width from center.",
					"params": {"max_dx_ratio": 0.18},
				},
				{
					"id": "efficiency",
					"type": "efficiency",
					"title": "Tight Compute",
					"description": "Autopilot: <= 420 avg gas/tick; Manual: clear within %d ticks." % manual_obj_ticks,
					"params": {"max_avg_gas": 420.0, "manual_max_ticks": manual_obj_ticks},
				},
			]
		TIER_EXTREME:
			return [
				{
					"id": "soft_touchdown",
					"type": "soft_touchdown",
					"title": "Precision Touchdown",
					"description": "Zero hull damage and touchdown velocity/angle <= 70% of safe tolerances.",
					"params": {"tolerance_scale": 0.70},
				},
				{
					"id": "efficiency",
					"type": "efficiency",
					"title": "Extreme Efficiency",
					"description": "Autopilot: <= 520 avg gas/tick; Manual: clear within %d ticks." % manual_obj_ticks,
					"params": {"max_avg_gas": 520.0, "manual_max_ticks": manual_obj_ticks},
				},
			]
		_:
			return [
				{
					"id": "soft_touchdown",
					"type": "soft_touchdown",
					"title": "Soft Touchdown",
					"description": "Zero hull damage and touchdown velocity/angle <= 75% of safe tolerances.",
					"params": {"tolerance_scale": 0.75},
				},
				{
					"id": "fuel_reserve",
					"type": "fuel_reserve",
					"title": "Fuel Reserve",
					"description": "Land with at least 45% fuel remaining.",
					"params": {"min_fuel_ratio": 0.45},
				},
			]


static func evaluate_run(run_summary: Dictionary, level_config: Dictionary = {}) -> Dictionary:
	var level_id: String = str(run_summary.get("level_id", level_config.get("level_id", ""))).strip_edges()
	var mode: String = _normalize_mode(str(run_summary.get("mode", "autopilot")))
	var status: String = str(run_summary.get("status", Scoring.STATUS_RUNNING)).strip_edges().to_upper()
	var tier: String = get_level_tier(level_id, level_config)
	var thresholds: Dictionary = get_medal_thresholds(level_id, mode, level_config)
	var obj_specs: Array[Dictionary] = get_secondary_objectives(level_id, mode, level_config)

	var initial_fuel: float = maxf(1e-6, float(run_summary.get("initial_fuel", level_config.get("initial_fuel", 100.0))))
	var fuel_remaining: float = clampf(float(run_summary.get("fuel_remaining", run_summary.get("fuel", 0.0))), 0.0, initial_fuel)
	var fuel_ratio: float = clampf(fuel_remaining / initial_fuel, 0.0, 1.0)
	var hull_damage: float = maxf(0.0, float(run_summary.get("hull_damage", 0.0)))
	var tick: int = maxi(0, int(run_summary.get("tick", 0)))
	var td_v_tangent: float = float(run_summary.get("touchdown_v_tangent", run_summary.get("vx", 0.0)))
	var td_v_normal: float = float(run_summary.get("touchdown_v_normal", run_summary.get("vy", 0.0)))
	var td_rel_angle: float = 0.0
	if run_summary.has("touchdown_rel_angle"):
		td_rel_angle = Scoring.wrap_angle_deg(float(run_summary["touchdown_rel_angle"]))
	else:
		var pad_ang_ref: float = float(level_config.get("pad_angle_deg", run_summary.get("pad_angle", 0.0)))
		td_rel_angle = Scoring.wrap_angle_deg(float(run_summary.get("angle", 0.0)) - pad_ang_ref)
	if is_equal_approx(td_rel_angle, -180.0):
		td_rel_angle = 180.0
	var abs_vx: float = absf(td_v_tangent)
	var abs_vy: float = absf(td_v_normal)
	var abs_angle: float = absf(td_rel_angle)
	var avg_gas: float = maxf(0.0, float(run_summary.get("avg_gas_per_tick", 0.0)))

	var safe_vx: float = float(level_config.get("safe_vx", run_summary.get("safe_vx", DEFAULT_SAFE_VX)))
	var safe_vy: float = float(level_config.get("safe_vy", run_summary.get("safe_vy", DEFAULT_SAFE_VY)))
	var safe_angle: float = float(level_config.get("safe_angle", run_summary.get("safe_angle", DEFAULT_SAFE_ANGLE)))
	var pad_width: float = maxf(1e-6, float(level_config.get("pad_width", run_summary.get("pad_width", DEFAULT_PAD_WIDTH))))

	var pad_tan_offset: float = 0.0
	var abs_dx: float = 0.0
	if run_summary.has("pad_tangent_offset"):
		pad_tan_offset = float(run_summary["pad_tangent_offset"])
		abs_dx = absf(pad_tan_offset)
	elif run_summary.has("dx_to_pad"):
		pad_tan_offset = -float(run_summary["dx_to_pad"])
		abs_dx = absf(float(run_summary["dx_to_pad"]))
	elif level_config.has("pad_x") and run_summary.has("pos_x"):
		pad_tan_offset = float(run_summary["pos_x"]) - float(level_config["pad_x"])
		abs_dx = absf(pad_tan_offset)
	var dx_ratio: float = abs_dx / pad_width

	var metrics: Dictionary = {
		"fuel_ratio": fuel_ratio,
		"hull_damage": hull_damage,
		"tick": tick,
		"touchdown_v_tangent": td_v_tangent,
		"touchdown_v_normal": td_v_normal,
		"touchdown_rel_angle": td_rel_angle,
		"pad_tangent_offset": pad_tan_offset,
		"abs_vx": abs_vx,
		"abs_vy": abs_vy,
		"abs_angle": abs_angle,
		"abs_dx_to_pad": abs_dx,
		"dx_ratio": dx_ratio,
		"avg_gas_per_tick": avg_gas,
		"safe_vx": safe_vx,
		"safe_vy": safe_vy,
		"safe_angle": safe_angle,
		"pad_width": pad_width,
	}

	var landed: bool = (status == Scoring.STATUS_LANDED)
	var bronze_ok: bool = landed
	var silver_reasons: Array[String] = []
	var gold_reasons: Array[String] = []

	if not landed:
		silver_reasons.append("Run status is '%s' (requires LANDED)." % status)
		gold_reasons.append("Run status is '%s' (requires LANDED)." % status)
	else:
		# Silver evaluation
		var silver_max_dmg: float = float(thresholds.get("silver_max_damage", 10.0))
		var silver_min_fuel: float = float(thresholds.get("silver_min_fuel_ratio", 0.30))
		if hull_damage > silver_max_dmg + 1e-6:
			silver_reasons.append("Hull damage %.2f exceeds Silver cap %.2f." % [hull_damage, silver_max_dmg])
		if fuel_ratio + 1e-6 < silver_min_fuel:
			silver_reasons.append("Fuel ratio %.3f below Silver target %.3f." % [fuel_ratio, silver_min_fuel])
		if silver_max_dmg <= 0.0:
			if abs_vx > safe_vx + 1e-6:
				silver_reasons.append("|vx| %.2f exceeds safe_vx %.2f." % [abs_vx, safe_vx])
			if abs_vy > safe_vy + 1e-6:
				silver_reasons.append("|vy| %.2f exceeds safe_vy %.2f." % [abs_vy, safe_vy])
			if abs_angle > safe_angle + 1e-6:
				silver_reasons.append("|angle| %.2f exceeds safe_angle %.2f." % [abs_angle, safe_angle])

		# Gold evaluation
		var gold_max_dmg: float = float(thresholds.get("gold_max_damage", 0.0))
		var gold_min_fuel: float = float(thresholds.get("gold_min_fuel_ratio", 0.50))
		var gold_max_ticks: int = int(thresholds.get("gold_max_ticks", 1500))
		var gold_max_dx_ratio: float = float(thresholds.get("gold_max_dx_ratio", 0.25))
		var gold_max_avg_gas: float = float(thresholds.get("gold_max_avg_gas", -1.0))

		if hull_damage > gold_max_dmg + 1e-6:
			gold_reasons.append("Hull damage %.2f exceeds Gold cap %.2f." % [hull_damage, gold_max_dmg])
		if fuel_ratio + 1e-6 < gold_min_fuel:
			gold_reasons.append("Fuel ratio %.3f below Gold target %.3f." % [fuel_ratio, gold_min_fuel])
		if tick > gold_max_ticks:
			gold_reasons.append("Tick %d exceeds Gold limit %d." % [tick, gold_max_ticks])
		if abs_vx > safe_vx + 1e-6 or abs_vy > safe_vy + 1e-6 or abs_angle > safe_angle + 1e-6:
			gold_reasons.append("Touchdown speed/tilt exceeded safe limits.")
		if dx_ratio > gold_max_dx_ratio + 1e-6:
			gold_reasons.append("Pad offset ratio %.3f exceeds Gold cap %.3f." % [dx_ratio, gold_max_dx_ratio])
		if mode == "autopilot" and gold_max_avg_gas >= 0.0 and avg_gas > gold_max_avg_gas + 1e-6:
			gold_reasons.append("Avg gas %.2f exceeds Gold cap %.2f." % [avg_gas, gold_max_avg_gas])

	var silver_ok: bool = landed and silver_reasons.is_empty()
	var gold_ok: bool = silver_ok and gold_reasons.is_empty()

	var medal: String = MEDAL_NONE
	if gold_ok:
		medal = MEDAL_GOLD
	elif silver_ok:
		medal = MEDAL_SILVER
	elif bronze_ok:
		medal = MEDAL_BRONZE

	var secondary_results: Array[Dictionary] = []
	var completed_ids: Array[String] = []
	for spec in obj_specs:
		var eval_obj: Dictionary = _evaluate_secondary(spec, landed, mode, metrics)
		secondary_results.append(eval_obj)
		if bool(eval_obj["completed"]):
			completed_ids.append(str(eval_obj["id"]))

	return {
		"level_id": level_id,
		"tier": tier,
		"mode": mode,
		"status": status,
		"medal": medal,
		"medal_rank": int(MEDAL_RANK[medal]),
		"metrics": metrics,
		"thresholds": thresholds,
		"checks": {
			"bronze_ok": bronze_ok,
			"silver_ok": silver_ok,
			"gold_ok": gold_ok,
			"silver_reasons": silver_reasons,
			"gold_reasons": gold_reasons,
		},
		"secondary_objectives": secondary_results,
		"completed_secondary_ids": completed_ids,
	}


static func _evaluate_secondary(
	spec: Dictionary,
	landed: bool,
	mode: String,
	metrics: Dictionary
) -> Dictionary:
	var obj_id: String = str(spec.get("id", ""))
	var obj_type: String = str(spec.get("type", obj_id))
	var title: String = str(spec.get("title", obj_id))
	var description: String = str(spec.get("description", ""))
	var params: Dictionary = spec.get("params", {})

	if not landed:
		return {
			"id": obj_id,
			"type": obj_type,
			"title": title,
			"description": description,
			"completed": false,
			"reason": "Requires safe LANDED completion.",
		}

	var passed: bool = false
	var reason: String = ""

	match obj_type:
		"soft_touchdown":
			var scale: float = clampf(float(params.get("tolerance_scale", 0.75)), 0.1, 1.0)
			var dmg_ok: bool = float(metrics["hull_damage"]) <= 1e-6
			var vx_ok: bool = float(metrics["abs_vx"]) <= float(metrics["safe_vx"]) * scale + 1e-6
			var vy_ok: bool = float(metrics["abs_vy"]) <= float(metrics["safe_vy"]) * scale + 1e-6
			var ang_ok: bool = float(metrics["abs_angle"]) <= float(metrics["safe_angle"]) * scale + 1e-6
			passed = dmg_ok and vx_ok and vy_ok and ang_ok
			if not passed:
				reason = "Requires 0 hull damage and touchdown within %d%% of safe speed/angle limits." % int(round(scale * 100.0))
		"fuel_reserve":
			var min_ratio: float = clampf(float(params.get("min_fuel_ratio", 0.45)), 0.0, 1.0)
			passed = float(metrics["fuel_ratio"]) + 1e-6 >= min_ratio
			if not passed:
				reason = "Fuel ratio %.3f below required %.3f." % [float(metrics["fuel_ratio"]), min_ratio]
		"speed_clear":
			var max_ticks: int = int(params.get("max_ticks", 1500))
			passed = int(metrics["tick"]) <= max_ticks
			if not passed:
				reason = "Tick %d exceeded limit %d." % [int(metrics["tick"]), max_ticks]
		"bullseye":
			var max_dx_ratio: float = clampf(float(params.get("max_dx_ratio", 0.20)), 0.01, 0.5)
			var dmg_ok: bool = float(metrics["hull_damage"]) <= 1e-6
			var pos_ok: bool = float(metrics["dx_ratio"]) <= max_dx_ratio + 1e-6
			passed = dmg_ok and pos_ok
			if not passed:
				reason = "Requires 0 hull damage and pad offset ratio <= %.2f (got %.3f)." % [max_dx_ratio, float(metrics["dx_ratio"])]
		"efficiency":
			if mode == "autopilot":
				var max_gas: float = float(params.get("max_avg_gas", 300.0))
				var has_ticks: bool = int(metrics["tick"]) > 0
				passed = has_ticks and float(metrics["avg_gas_per_tick"]) <= max_gas + 1e-6
				if not passed:
					reason = "Avg gas/tick %.2f exceeded limit %.2f." % [float(metrics["avg_gas_per_tick"]), max_gas]
			else:
				var manual_ticks: int = int(params.get("manual_max_ticks", 1500))
				passed = int(metrics["tick"]) > 0 and int(metrics["tick"]) <= manual_ticks
				if not passed:
					reason = "Manual tick count %d exceeded limit %d." % [int(metrics["tick"]), manual_ticks]
		_:
			passed = false
			reason = "Unknown objective type '%s'." % obj_type

	return {
		"id": obj_id,
		"type": obj_type,
		"title": title,
		"description": description,
		"completed": passed,
		"reason": reason,
	}


static func _normalize_mode(mode: String) -> String:
	var m: String = mode.strip_edges().to_lower()
	return "manual" if m == "manual" else "autopilot"
