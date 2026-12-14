extends RefCounted

const CapabilityCatalog = preload("res://core/progression/capability_catalog.gd")
const LevelDefinitions = preload("res://core/sim/level_definitions.gd")

const DEFAULT_SAVE_PATH: String = "user://save_v2.json"
const DEFAULT_V1_PATH: String = "user://personal_bests.json"
const SCHEMA_VERSION: int = 2
const V1_SCHEMA_VERSION: int = 1
const INITIAL_LEVEL_ID: String = "E01"
const V1_MIGRATION_CREDITS_PER_LEVEL: int = 50
const MIN_HANDLE_LEN: int = 2
const MAX_HANDLE_LEN: int = 24
const HANDLE_REGEX_PATTERN: String = "^[A-Za-z0-9_-]{2,24}$"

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

const V1_TO_V2_LEVEL_MAP: Dictionary = {
	"calibration": "E01",
	"crosswind": "E02",
	"takeoff_obstacle": "E03",
	"triple_gate": "E04",
}

var save_path: String = DEFAULT_SAVE_PATH
var v1_path: String = DEFAULT_V1_PATH
var _data: Dictionary = _create_default_state()
var _last_load_recovered: bool = false
var _last_migrated_count: int = 0


func _init(
	p_save_path: String = DEFAULT_SAVE_PATH,
	p_v1_path: String = DEFAULT_V1_PATH,
	p_auto_load: bool = true
) -> void:
	save_path = p_save_path if not p_save_path.is_empty() else DEFAULT_SAVE_PATH
	v1_path = p_v1_path if not p_v1_path.is_empty() else DEFAULT_V1_PATH
	if p_auto_load:
		load_save()


static func _create_default_state() -> Dictionary:
	return {
		"schema_version": SCHEMA_VERSION,
		"credits": 0,
		"player_handle": "",
		"claimed_rewards": {},
		"unlocked_blueprints": [CapabilityCatalog.CAP_BASE_TELEMETRY],
		"purchased_capabilities": [CapabilityCatalog.CAP_BASE_TELEMETRY],
		"equipped_capabilities": [CapabilityCatalog.CAP_BASE_TELEMETRY],
		"capability_mask": CapabilityCatalog.DEFAULT_MASK,
		"levels": {
			INITIAL_LEVEL_ID: _create_default_level_entry(true),
		},
		"legacy_v1_records": {},
		"migrated_from_v1": false,
	}


static func _create_default_level_entry(unlocked: bool = false) -> Dictionary:
	return {
		"unlocked": unlocked,
		"best_medal": {
			"manual": MEDAL_NONE,
			"autopilot": MEDAL_NONE,
		},
		"secondary_completed": [],
		"saved_script": "",
		"best_replay": {
			"manual": {},
			"autopilot": {},
		},
		"best_replay_by_seed": {
			"manual": {},
			"autopilot": {},
		},
	}


func was_recovered_from_corrupt_file() -> bool:
	return _last_load_recovered


func get_last_migrated_count() -> int:
	return _last_migrated_count


func get_state_snapshot() -> Dictionary:
	return _data.duplicate(true)


func get_credits() -> int:
	return int(_data.get("credits", 0))


func get_player_handle() -> String:
	return str(_data.get("player_handle", ""))


static func validate_player_handle(raw_handle: String) -> Dictionary:
	var cleaned: String = raw_handle.strip_edges()
	var regex := RegEx.new()
	regex.compile(HANDLE_REGEX_PATTERN)
	if regex.search(cleaned) == null:
		return {
			"ok": false,
			"error": "Player handle must match %s (%d-%d letters, digits, '_' or '-')." % [HANDLE_REGEX_PATTERN, MIN_HANDLE_LEN, MAX_HANDLE_LEN],
		}
	return {"ok": true, "player_handle": cleaned}


func set_player_handle(raw_handle: String, persist: bool = true) -> Dictionary:
	var check: Dictionary = validate_player_handle(raw_handle)
	if not bool(check["ok"]):
		return check
	var cleaned: String = str(check["player_handle"])
	_data["player_handle"] = cleaned
	if persist:
		save_to_disk()
	return {"ok": true, "player_handle": cleaned}


func get_capability_mask() -> int:
	return int(_data.get("capability_mask", CapabilityCatalog.DEFAULT_MASK))


func get_unlocked_blueprints() -> Array[String]:
	return _to_string_array(_data.get("unlocked_blueprints", []))


func get_purchased_capabilities() -> Array[String]:
	return _to_string_array(_data.get("purchased_capabilities", []))


func get_equipped_capabilities() -> Array[String]:
	return _to_string_array(_data.get("equipped_capabilities", []))


func is_blueprint_unlocked(cap_id: String) -> bool:
	return cap_id in _data.get("unlocked_blueprints", [])


func is_capability_purchased(cap_id: String) -> bool:
	return cap_id in _data.get("purchased_capabilities", [])


func is_capability_equipped(cap_id: String) -> bool:
	return cap_id in _data.get("equipped_capabilities", [])


static func _canonical_level_id(level_id: String) -> String:
	var cleaned: String = level_id.strip_edges()
	if cleaned.is_empty():
		return ""
	var resolved: String = LevelDefinitions.resolve_level_id(cleaned)
	return resolved if not resolved.is_empty() else cleaned


func get_all_level_progress() -> Dictionary:
	return Dictionary(_data.get("levels", {})).duplicate(true)


func get_highest_medal_for_level(level_id: String) -> String:
	var lid: String = _canonical_level_id(level_id)
	var levels: Dictionary = _data.get("levels", {})
	if not levels.has(lid):
		return MEDAL_NONE
	var bm: Dictionary = levels[lid].get("best_medal", {})
	var manual_m: String = str(bm.get("manual", MEDAL_NONE))
	var auto_m: String = str(bm.get("autopilot", MEDAL_NONE))
	if int(MEDAL_RANK.get(auto_m, 0)) >= int(MEDAL_RANK.get(manual_m, 0)):
		return auto_m
	return manual_m


func is_level_cleared(level_id: String) -> bool:
	return int(MEDAL_RANK.get(get_highest_medal_for_level(level_id), 0)) >= int(MEDAL_RANK[MEDAL_BRONZE])


func is_reward_claimed(reward_key: String) -> bool:
	var claimed: Dictionary = _data.get("claimed_rewards", {})
	return claimed.has(reward_key)


func get_claimed_rewards() -> Dictionary:
	return Dictionary(_data.get("claimed_rewards", {})).duplicate(true)


func load_save() -> Dictionary:
	_last_load_recovered = false
	_last_migrated_count = 0
	_data = _create_default_state()

	if not FileAccess.file_exists(save_path):
		if FileAccess.file_exists(v1_path):
			var mig: Dictionary = migrate_from_v1_file(v1_path, true)
			return {
				"ok": bool(mig.get("ok", true)),
				"missing": true,
				"migrated": bool(mig.get("migrated", false)),
				"migrated_records": int(mig.get("migrated_records", 0)),
				"recovered": false,
			}
		return {"ok": true, "missing": true, "migrated": false, "migrated_records": 0, "recovered": false}

	var f: FileAccess = FileAccess.open(save_path, FileAccess.READ)
	if f == null:
		_last_load_recovered = true
		return {"ok": false, "missing": false, "migrated": false, "recovered": true, "error": "Unable to open save_v2.json."}

	var raw: String = f.get_as_text()
	f.close()

	var parsed: Dictionary = _parse_and_validate_save_json(raw)
	if not parsed["ok"]:
		_last_load_recovered = true
		_data = _create_default_state()
		return {
			"ok": false,
			"missing": false,
			"migrated": false,
			"recovered": true,
			"error": str(parsed.get("error", "Malformed save_v2.json.")),
		}

	_data = parsed["data"]
	return {"ok": true, "missing": false, "migrated": false, "recovered": false}


func save_to_disk() -> bool:
	var f: FileAccess = FileAccess.open(save_path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(export_save_json())
	f.close()
	return true


func export_save_json() -> String:
	return JSON.stringify(_data, "\t") + "\n"


func export_json_string() -> String:
	return export_save_json()


func export_save_to_file(export_path: String) -> Dictionary:
	if export_path.strip_edges().is_empty():
		return {"ok": false, "error": "Export path is empty."}
	var f: FileAccess = FileAccess.open(export_path, FileAccess.WRITE)
	if f == null:
		return {"ok": false, "error": "Unable to open export path '%s' for writing." % export_path}
	f.store_string(export_save_json())
	f.close()
	return {"ok": true, "path": export_path}


func import_save_json(raw_json: String, persist: bool = true) -> Dictionary:
	var parsed: Dictionary = _parse_and_validate_save_json(raw_json)
	if not parsed["ok"]:
		return {"ok": false, "error": str(parsed.get("error", "Invalid save JSON."))}

	_data = parsed["data"]
	var saved: bool = true
	if persist:
		saved = save_to_disk()
	return {"ok": saved, "saved": saved, "schema_version": SCHEMA_VERSION}


func import_save_from_file(import_path: String, persist: bool = true) -> Dictionary:
	if import_path.strip_edges().is_empty() or not FileAccess.file_exists(import_path):
		return {"ok": false, "error": "Import file not found: '%s'." % import_path}
	var f: FileAccess = FileAccess.open(import_path, FileAccess.READ)
	if f == null:
		return {"ok": false, "error": "Unable to read import file '%s'." % import_path}
	var raw: String = f.get_as_text()
	f.close()
	return import_save_json(raw, persist)


func migrate_from_v1_file(legacy_path: String = "", persist: bool = true) -> Dictionary:
	var target_path: String = legacy_path if not legacy_path.is_empty() else v1_path
	if not FileAccess.file_exists(target_path):
		return {"ok": true, "migrated": false, "migrated_records": 0, "credits_granted": 0}

	var f: FileAccess = FileAccess.open(target_path, FileAccess.READ)
	if f == null:
		return {"ok": false, "migrated": false, "migrated_records": 0, "credits_granted": 0, "error": "Unable to open v1 personal bests file."}
	var raw: String = f.get_as_text()
	f.close()

	var json := JSON.new()
	if json.parse(raw) != OK or not (json.data is Dictionary):
		return {"ok": false, "migrated": false, "migrated_records": 0, "credits_granted": 0, "error": "Invalid JSON in v1 personal bests file."}

	return migrate_from_v1_dict(json.data, persist)


func migrate_from_v1_dict(v1_dict: Dictionary, persist: bool = true) -> Dictionary:
	if int(v1_dict.get("schema_version", -1)) != V1_SCHEMA_VERSION:
		return {"ok": false, "migrated": false, "migrated_records": 0, "credits_granted": 0, "error": "Unsupported v1 schema version."}

	var by_lm: Variant = v1_dict.get("by_level_mode", null)
	if not (by_lm is Dictionary):
		return {"ok": false, "migrated": false, "migrated_records": 0, "credits_granted": 0, "error": "Malformed v1 by_level_mode section."}

	var migrated_count: int = 0
	var credits_granted: int = 0
	var legacy_store: Dictionary = _data["legacy_v1_records"]

	for raw_key in by_lm.keys():
		var entry_var: Variant = by_lm[raw_key]
		if not (entry_var is Dictionary):
			continue
		var entry: Dictionary = entry_var
		var legacy_level_id: String = str(entry.get("level_id", "")).strip_edges().to_lower()
		var mode: String = str(entry.get("mode", "")).strip_edges().to_lower()
		var verdict: String = str(entry.get("verdict", "")).to_upper()
		if mode != "manual" and mode != "autopilot":
			continue
		if verdict == "MISMATCH":
			continue
		if not V1_TO_V2_LEVEL_MAP.has(legacy_level_id):
			continue

		var score: int = int(entry.get("best_score", 0))
		var ticks: int = int(entry.get("fewest_ticks", 0))
		if score <= 0 or ticks < 0:
			continue

		var v2_level_id: String = str(V1_TO_V2_LEVEL_MAP[legacy_level_id])
		var hull_dmg: float = float(entry.get("hull_damage", 0.0))
		var migrated_medal: String = MEDAL_SILVER if (score >= 650 and hull_dmg <= 0.0) else MEDAL_BRONZE

		var replay_summary: Dictionary = {
			"level_id": v2_level_id,
			"legacy_level_id": legacy_level_id,
			"mode": mode,
			"seed": int(entry.get("seed", 0)),
			"score": score,
			"fewest_ticks": ticks,
			"fuel_remaining": snappedf(float(entry.get("fuel_remaining", 0.0)), 0.01),
			"initial_fuel": snappedf(float(entry.get("initial_fuel", 100.0)), 0.01),
			"hull_damage": snappedf(hull_dmg, 0.01),
			"verified": bool(entry.get("verified", false)),
			"verdict": verdict if not verdict.is_empty() else ("VERIFIED" if bool(entry.get("verified", false)) else "UNVERIFIED"),
			"run_hash": str(entry.get("run_hash", "")),
			"capability_mask": CapabilityCatalog.DEFAULT_MASK,
		}

		unlock_level(v2_level_id, false)
		record_level_progress(v2_level_id, mode, migrated_medal, [], replay_summary, "", false)
		var v2_order: PackedStringArray = LevelDefinitions.get_v2_level_ids()
		var idx: int = v2_order.find(v2_level_id)
		if idx >= 0 and idx + 1 < v2_order.size():
			unlock_level(str(v2_order[idx + 1]), false)
		legacy_store[str(raw_key)] = replay_summary.duplicate(true)

		var reward_key: String = "v1_migration:%s" % legacy_level_id
		var grant: Dictionary = claim_reward(reward_key, V1_MIGRATION_CREDITS_PER_LEVEL, false)
		credits_granted += int(grant.get("credits_added", 0))
		migrated_count += 1

	if migrated_count > 0:
		_data["migrated_from_v1"] = true
	_last_migrated_count = migrated_count

	if persist and (migrated_count > 0 or not FileAccess.file_exists(save_path)):
		save_to_disk()

	return {
		"ok": true,
		"migrated": migrated_count > 0,
		"migrated_records": migrated_count,
		"credits_granted": credits_granted,
	}


func claim_reward(reward_key: String, credit_amount: int, persist: bool = true) -> Dictionary:
	var clean_key: String = reward_key.strip_edges()
	if clean_key.is_empty() or credit_amount <= 0:
		return {
			"granted": false,
			"already_claimed": false,
			"credits_added": 0,
			"credits": get_credits(),
			"error": "Reward key must be non-empty and credit_amount must be > 0.",
		}

	var claimed: Dictionary = _data["claimed_rewards"]
	if claimed.has(clean_key):
		return {
			"granted": false,
			"already_claimed": true,
			"credits_added": 0,
			"credits": get_credits(),
		}

	claimed[clean_key] = credit_amount
	_data["credits"] = int(_data["credits"]) + credit_amount
	if persist:
		save_to_disk()
	return {
		"granted": true,
		"already_claimed": false,
		"credits_added": credit_amount,
		"credits": get_credits(),
	}


func unlock_blueprint(cap_id: String, persist: bool = true) -> Dictionary:
	if not CapabilityCatalog.is_valid_id(cap_id):
		return {"ok": false, "unlocked": false, "error": "Unknown capability '%s'." % cap_id}
	var bps: Array = _data["unlocked_blueprints"]
	var newly_unlocked: bool = false
	if not (cap_id in bps):
		bps.append(cap_id)
		newly_unlocked = true
		if persist:
			save_to_disk()
	return {"ok": true, "unlocked": newly_unlocked, "capability_id": cap_id}


func purchase_capability(cap_id: String, persist: bool = true) -> Dictionary:
	if not CapabilityCatalog.is_valid_id(cap_id):
		return {"ok": false, "error": "Unknown capability '%s'." % cap_id}
	var bps: Array = _data["unlocked_blueprints"]
	if not (cap_id in bps):
		return {"ok": false, "error": "Blueprint for '%s' is locked." % cap_id}
	var purchased: Array = _data["purchased_capabilities"]
	if cap_id in purchased:
		return {"ok": false, "already_purchased": true, "error": "Capability '%s' is already purchased." % cap_id}

	var cost: int = CapabilityCatalog.get_cost(cap_id)
	var cur_credits: int = get_credits()
	if cur_credits < cost:
		return {"ok": false, "error": "Insufficient credits (%d < %d) for '%s'." % [cur_credits, cost, cap_id]}

	_data["credits"] = cur_credits - cost
	purchased.append(cap_id)
	var equipped: Array = _data["equipped_capabilities"]
	if not (cap_id in equipped):
		equipped.append(cap_id)
	_sync_capability_mask()
	if persist:
		save_to_disk()
	return {
		"ok": true,
		"capability_id": cap_id,
		"cost": cost,
		"credits": get_credits(),
		"capability_mask": get_capability_mask(),
	}


func set_capability_equipped(cap_id: String, equipped_flag: bool, persist: bool = true) -> Dictionary:
	if not CapabilityCatalog.is_valid_id(cap_id):
		return {"ok": false, "error": "Unknown capability '%s'." % cap_id}
	if cap_id == CapabilityCatalog.CAP_BASE_TELEMETRY and not equipped_flag:
		return {"ok": false, "error": "Starter capability 'base_telemetry' cannot be unequipped."}
	var purchased: Array = _data["purchased_capabilities"]
	if equipped_flag and not (cap_id in purchased):
		return {"ok": false, "error": "Capability '%s' must be purchased before equipping." % cap_id}

	var equipped: Array = _data["equipped_capabilities"]
	if equipped_flag:
		if not (cap_id in equipped):
			equipped.append(cap_id)
	else:
		equipped.erase(cap_id)
	_sync_capability_mask()
	if persist:
		save_to_disk()
	return {
		"ok": true,
		"capability_id": cap_id,
		"equipped": equipped_flag,
		"capability_mask": get_capability_mask(),
	}


func unlock_level(level_id: String, persist: bool = true) -> Dictionary:
	var lid: String = _canonical_level_id(level_id)
	if lid.is_empty():
		return {"ok": false, "error": "Level ID cannot be empty."}
	var levels: Dictionary = _data["levels"]
	if not levels.has(lid):
		levels[lid] = _create_default_level_entry(true)
	else:
		levels[lid]["unlocked"] = true
	if persist:
		save_to_disk()
	return {"ok": true, "level_id": lid}


func is_level_unlocked(level_id: String) -> bool:
	var lid: String = _canonical_level_id(level_id)
	if lid.is_empty():
		return false
	if not LevelDefinitions.is_v2_level(lid):
		return true
	if lid == INITIAL_LEVEL_ID:
		return true
	var levels: Dictionary = _data.get("levels", {})
	if not levels.has(lid):
		return false
	return bool(levels[lid].get("unlocked", false))


func get_saved_script(level_id: String) -> String:
	var lid: String = _canonical_level_id(level_id)
	if lid.is_empty():
		return ""
	var levels: Dictionary = _data.get("levels", {})
	if not levels.has(lid):
		return ""
	return str(levels[lid].get("saved_script", ""))


func save_script_draft(level_id: String, script_source: String, persist: bool = true) -> Dictionary:
	var lid: String = _canonical_level_id(level_id)
	if lid.is_empty():
		return {"ok": false, "error": "Level ID cannot be empty."}
	var levels: Dictionary = _data["levels"]
	if not levels.has(lid):
		levels[lid] = _create_default_level_entry(lid == INITIAL_LEVEL_ID)
	levels[lid]["saved_script"] = script_source
	if persist:
		save_to_disk()
	return {"ok": true, "level_id": lid}


func clear_saved_script(level_id: String, persist: bool = true) -> Dictionary:
	return save_script_draft(level_id, "", persist)


func format_best_summary(level_id: String, mode: String, run_seed: int = -1) -> String:
	var clean_mode: String = mode.strip_edges().to_lower()
	var mode_label: String = "Manual" if clean_mode == "manual" else "Autopilot"
	var prog: Dictionary = get_level_progress(level_id)
	var best_map: Dictionary = prog.get("best_replay", {})
	var lm: Dictionary = best_map.get(clean_mode, {}) if (best_map is Dictionary) else {}
	if lm.is_empty() or int(lm.get("score", lm.get("best_score", 0))) <= 0:
		return "PB (%s): None yet" % mode_label
	var best_score: int = int(lm.get("score", lm.get("best_score", 0)))
	var ticks: int = int(lm.get("tick", lm.get("fewest_ticks", 0)))
	var sec: float = float(ticks) / 60.0
	var fuel_rem: float = float(lm.get("fuel_remaining", 0.0))
	var hull_dmg: float = float(lm.get("hull_damage", 0.0))
	var ver_tag: String = "VERIFIED" if bool(lm.get("verified", false)) else "UNVERIFIED"
	var text: String = "PB (%s): %d pts | %.2fs (%dt) | Fuel %.1f | Dmg %.1f%% | %s" % [
		mode_label,
		best_score,
		sec,
		ticks,
		fuel_rem,
		hull_dmg,
		ver_tag,
	]
	if run_seed >= 0:
		var seed_rec: Dictionary = get_best_replay_for_seed(level_id, clean_mode, run_seed)
		if not seed_rec.is_empty() and int(seed_rec.get("score", seed_rec.get("best_score", 0))) > 0:
			text += "  [Seed %d: %d pts]" % [run_seed, int(seed_rec.get("score", seed_rec.get("best_score", 0)))]
	return text


func get_level_progress(level_id: String) -> Dictionary:
	var lid: String = _canonical_level_id(level_id)
	var levels: Dictionary = _data.get("levels", {})
	if not levels.has(lid):
		return _create_default_level_entry(lid == INITIAL_LEVEL_ID)
	return Dictionary(levels[lid]).duplicate(true)


func record_level_progress(
	level_id: String,
	mode: String,
	medal: String,
	secondary_ids: Array = [],
	replay_record: Dictionary = {},
	script_source: String = "",
	persist: bool = true
) -> Dictionary:
	var lid: String = _canonical_level_id(level_id)
	var clean_mode: String = mode.strip_edges().to_lower()
	var clean_medal: String = medal.strip_edges().to_lower()
	if lid.is_empty():
		return {"ok": false, "error": "Level ID cannot be empty."}
	if clean_mode != "manual" and clean_mode != "autopilot":
		return {"ok": false, "error": "Unsupported mode '%s'." % mode}
	if not MEDAL_RANK.has(clean_medal):
		return {"ok": false, "error": "Unknown medal '%s'." % medal}

	var levels: Dictionary = _data["levels"]
	if not levels.has(lid):
		levels[lid] = _create_default_level_entry(true)
	var entry: Dictionary = levels[lid]
	entry["unlocked"] = true

	var best_medals: Dictionary = entry["best_medal"]
	var prev_medal: String = str(best_medals.get(clean_mode, MEDAL_NONE))
	var medal_upgraded: bool = int(MEDAL_RANK[clean_medal]) > int(MEDAL_RANK.get(prev_medal, 0))
	if medal_upgraded:
		best_medals[clean_mode] = clean_medal

	var sec_list: Array = entry["secondary_completed"]
	var new_secondaries: Array[String] = []
	for raw_sec in secondary_ids:
		var sid: String = str(raw_sec).strip_edges()
		if not sid.is_empty() and not (sid in sec_list):
			sec_list.append(sid)
			new_secondaries.append(sid)

	if not script_source.is_empty():
		entry["saved_script"] = script_source

	var replay_updated: bool = false
	if not replay_record.is_empty():
		var replays: Dictionary = entry["best_replay"]
		var existing: Dictionary = replays.get(clean_mode, {})
		if existing.is_empty() or _is_better_replay(replay_record, existing):
			replays[clean_mode] = replay_record.duplicate(true)
			replay_updated = true

		if is_playable_replay(replay_record) and replay_record.has("seed"):
			if not entry.has("best_replay_by_seed") or not (entry["best_replay_by_seed"] is Dictionary):
				entry["best_replay_by_seed"] = {"manual": {}, "autopilot": {}}
			var by_seed_all: Dictionary = entry["best_replay_by_seed"]
			if not by_seed_all.has(clean_mode) or not (by_seed_all[clean_mode] is Dictionary):
				by_seed_all[clean_mode] = {}
			var mode_seeds: Dictionary = by_seed_all[clean_mode]
			var seed_key: String = str(int(replay_record["seed"]))
			var existing_seed: Dictionary = mode_seeds.get(seed_key, {})
			if existing_seed.is_empty() or _is_better_replay(replay_record, existing_seed):
				mode_seeds[seed_key] = replay_record.duplicate(true)
				replay_updated = true

	if persist:
		save_to_disk()

	return {
		"ok": true,
		"level_id": lid,
		"mode": clean_mode,
		"medal_upgraded": medal_upgraded,
		"best_medal": str(best_medals[clean_mode]),
		"new_secondaries": new_secondaries,
		"replay_updated": replay_updated,
	}


func get_best_replay_for_seed(level_id: String, mode: String, run_seed: int) -> Dictionary:
	var clean_mode: String = mode.strip_edges().to_lower()
	if clean_mode != "manual" and clean_mode != "autopilot":
		return {}
	var prog: Dictionary = get_level_progress(level_id)
	var by_seed_var: Variant = prog.get("best_replay_by_seed", {})
	if by_seed_var is Dictionary:
		var mode_map: Variant = by_seed_var.get(clean_mode, {})
		if mode_map is Dictionary:
			var seed_rec: Variant = mode_map.get(str(run_seed), {})
			if seed_rec is Dictionary and is_playable_replay(seed_rec):
				return Dictionary(seed_rec).duplicate(true)
	var best_var: Variant = prog.get("best_replay", {})
	if best_var is Dictionary:
		var top_rec: Variant = best_var.get(clean_mode, {})
		if top_rec is Dictionary and is_playable_replay(top_rec) and int(top_rec.get("seed", -1)) == run_seed:
			return Dictionary(top_rec).duplicate(true)
	return {}


func _sync_capability_mask() -> void:
	_data["equipped_capabilities"] = CapabilityCatalog.decode_mask(
		CapabilityCatalog.encode_mask(_data.get("equipped_capabilities", []), true)
	)
	_data["capability_mask"] = CapabilityCatalog.encode_mask(_data["equipped_capabilities"], true)


static func is_playable_replay(rec: Dictionary) -> bool:
	if rec.is_empty():
		return false
	var m: String = str(rec.get("mode", "")).strip_edges().to_lower()
	if m == "autopilot":
		return not str(rec.get("script_source", rec.get("script", ""))).strip_edges().is_empty()
	if m == "manual":
		return (rec.get("manual_inputs", null) is Array) or (rec.get("input_log", null) is Array)
	return false


static func _is_better_replay(candidate: Dictionary, existing: Dictionary) -> bool:
	var cand_playable: bool = is_playable_replay(candidate)
	var cur_playable: bool = is_playable_replay(existing)
	if cand_playable and not cur_playable:
		return true
	if cur_playable and not cand_playable:
		return false
	var cand_ver: bool = bool(candidate.get("verified", false))
	var cur_ver: bool = bool(existing.get("verified", false))
	if cur_ver and not cand_ver:
		return false
	if cand_ver and not cur_ver:
		return true
	var cand_score: int = int(candidate.get("score", candidate.get("best_score", 0)))
	var cur_score: int = int(existing.get("score", existing.get("best_score", 0)))
	if cand_score != cur_score:
		return cand_score > cur_score
	var cand_ticks: int = int(candidate.get("tick", candidate.get("fewest_ticks", 999999)))
	var cur_ticks: int = int(existing.get("tick", existing.get("fewest_ticks", 999999)))
	return cand_ticks < cur_ticks


static func _parse_and_validate_save_json(raw_json: String) -> Dictionary:
	if raw_json.strip_edges().is_empty():
		return {"ok": false, "error": "Save JSON is empty."}

	var json := JSON.new()
	if json.parse(raw_json) != OK or not (json.data is Dictionary):
		return {"ok": false, "error": "Invalid JSON syntax in save payload."}

	var root: Dictionary = json.data
	if int(root.get("schema_version", -1)) != SCHEMA_VERSION:
		return {"ok": false, "error": "Unsupported save schema_version (expected %d)." % SCHEMA_VERSION}

	var raw_credits: Variant = root.get("credits", null)
	if not (typeof(raw_credits) in [TYPE_INT, TYPE_FLOAT]) or not is_finite(float(raw_credits)) or floor(float(raw_credits)) != float(raw_credits) or int(raw_credits) < 0:
		return {"ok": false, "error": "Invalid credits value in save payload."}

	var raw_claimed: Variant = root.get("claimed_rewards", null)
	var raw_bps: Variant = root.get("unlocked_blueprints", null)
	var raw_purchased: Variant = root.get("purchased_capabilities", null)
	var raw_equipped: Variant = root.get("equipped_capabilities", null)
	var raw_levels: Variant = root.get("levels", null)
	if not (raw_claimed is Dictionary) or not (raw_bps is Array) or not (raw_purchased is Array) or not (raw_equipped is Array) or not (raw_levels is Dictionary):
		return {"ok": false, "error": "Missing or malformed required save_v2 sections."}

	var clean_claimed: Dictionary = {}
	for k in raw_claimed.keys():
		var ck: String = str(k).strip_edges()
		var v: Variant = raw_claimed[k]
		if ck.is_empty() or not (typeof(v) in [TYPE_INT, TYPE_FLOAT]) or int(v) <= 0:
			return {"ok": false, "error": "Malformed claimed_rewards entry '%s'." % ck}
		clean_claimed[ck] = int(v)

	var bp_mask: int = CapabilityCatalog.encode_mask(raw_bps, true)
	var purchased_mask: int = CapabilityCatalog.encode_mask(raw_purchased, true) & bp_mask
	var equipped_mask: int = CapabilityCatalog.encode_mask(raw_equipped, true) & purchased_mask
	if root.has("capability_mask"):
		var raw_mask: Variant = root["capability_mask"]
		if not (typeof(raw_mask) in [TYPE_INT, TYPE_FLOAT]) or not CapabilityCatalog.is_valid_mask(int(raw_mask)):
			return {"ok": false, "error": "Invalid capability_mask in save payload."}

	var clean_levels: Dictionary = {}
	for lid_key in raw_levels.keys():
		var lid: String = _canonical_level_id(str(lid_key))
		var lv_var: Variant = raw_levels[lid_key]
		if lid.is_empty() or not (lv_var is Dictionary):
			return {"ok": false, "error": "Malformed level entry '%s'." % lid}
		var lv: Dictionary = lv_var
		var entry: Dictionary = _create_default_level_entry(bool(lv.get("unlocked", false)))
		var bm_var: Variant = lv.get("best_medal", {})
		if bm_var is Dictionary:
			for m_key in ["manual", "autopilot"]:
				var m_val: String = str(bm_var.get(m_key, MEDAL_NONE)).to_lower()
				if MEDAL_RANK.has(m_val):
					entry["best_medal"][m_key] = m_val
		var sec_var: Variant = lv.get("secondary_completed", [])
		if sec_var is Array:
			for sid in sec_var:
				var s_clean: String = str(sid).strip_edges()
				if not s_clean.is_empty() and not (s_clean in entry["secondary_completed"]):
					entry["secondary_completed"].append(s_clean)
		entry["saved_script"] = str(lv.get("saved_script", ""))
		var br_var: Variant = lv.get("best_replay", {})
		if br_var is Dictionary:
			for m_key in ["manual", "autopilot"]:
				var rep_var: Variant = br_var.get(m_key, {})
				if rep_var is Dictionary:
					entry["best_replay"][m_key] = rep_var.duplicate(true)
		var brs_var: Variant = lv.get("best_replay_by_seed", {})
		if brs_var is Dictionary:
			for m_key in ["manual", "autopilot"]:
				var seed_map_var: Variant = brs_var.get(m_key, {})
				if seed_map_var is Dictionary:
					for sk in seed_map_var.keys():
						var s_rep: Variant = seed_map_var[sk]
						if s_rep is Dictionary:
							entry["best_replay_by_seed"][m_key][str(sk)] = s_rep.duplicate(true)
		clean_levels[lid] = entry

	if not clean_levels.has(INITIAL_LEVEL_ID):
		clean_levels[INITIAL_LEVEL_ID] = _create_default_level_entry(true)
	else:
		clean_levels[INITIAL_LEVEL_ID]["unlocked"] = true

	var clean_legacy: Dictionary = {}
	var legacy_var: Variant = root.get("legacy_v1_records", {})
	if legacy_var is Dictionary:
		clean_legacy = legacy_var.duplicate(true)

	var handle: String = str(root.get("player_handle", "")).strip_edges().substr(0, MAX_HANDLE_LEN)

	return {
		"ok": true,
		"data": {
			"schema_version": SCHEMA_VERSION,
			"credits": int(raw_credits),
			"player_handle": handle,
			"claimed_rewards": clean_claimed,
			"unlocked_blueprints": CapabilityCatalog.decode_mask(bp_mask),
			"purchased_capabilities": CapabilityCatalog.decode_mask(purchased_mask),
			"equipped_capabilities": CapabilityCatalog.decode_mask(equipped_mask),
			"capability_mask": equipped_mask,
			"levels": clean_levels,
			"legacy_v1_records": clean_legacy,
			"migrated_from_v1": bool(root.get("migrated_from_v1", false)),
		},
	}


static func _to_string_array(raw: Variant) -> Array[String]:
	var out: Array[String] = []
	if raw is Array:
		for item in raw:
			out.append(str(item))
	return out
