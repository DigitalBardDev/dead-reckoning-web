extends RefCounted

const LevelDefinitions = preload("res://core/sim/level_definitions.gd")
const Scoring = preload("res://core/sim/scoring.gd")

const DEFAULT_STORE_PATH: String = "user://personal_bests.json"
const SCHEMA_VERSION: int = 1
const FIXED_HZ: float = 60.0

var store_path: String = DEFAULT_STORE_PATH
var _data: Dictionary = _empty_store()
var _last_load_recovered: bool = false


func _init(p_store_path: String = DEFAULT_STORE_PATH) -> void:
	store_path = p_store_path if not p_store_path.is_empty() else DEFAULT_STORE_PATH
	load_store()


static func _empty_store() -> Dictionary:
	return {
		"schema_version": SCHEMA_VERSION,
		"by_level_mode": {},
		"by_seed": {},
	}


static func make_level_mode_key(level_id: String, mode: String) -> String:
	var canonical: String = LevelDefinitions.resolve_level_id(level_id)
	var clean_id: String = canonical if not canonical.is_empty() else level_id.strip_edges().to_lower()
	return "%s|%s" % [clean_id, mode.strip_edges().to_lower()]


static func make_seed_key(level_id: String, mode: String, seed_val: int) -> String:
	return "%s|%d" % [make_level_mode_key(level_id, mode), seed_val]


func was_recovered_from_corrupt_file() -> bool:
	return _last_load_recovered


func load_store() -> Dictionary:
	_last_load_recovered = false
	_data = _empty_store()

	if not FileAccess.file_exists(store_path):
		return {"ok": true, "missing": true, "recovered": false}

	var f: FileAccess = FileAccess.open(store_path, FileAccess.READ)
	if f == null:
		_last_load_recovered = true
		return {"ok": false, "missing": false, "recovered": true, "error": "Unable to open personal bests store."}

	var raw: String = f.get_as_text()
	f.close()

	var json := JSON.new()
	var parse_err: Error = json.parse(raw)
	if parse_err != OK or not (json.data is Dictionary):
		_last_load_recovered = true
		_data = _empty_store()
		return {"ok": false, "missing": false, "recovered": true, "error": "Invalid JSON in personal bests store."}

	var parsed_dict: Dictionary = json.data
	if int(parsed_dict.get("schema_version", -1)) != SCHEMA_VERSION:
		_last_load_recovered = true
		_data = _empty_store()
		return {"ok": false, "missing": false, "recovered": true, "error": "Unsupported personal bests schema version."}

	var raw_lm: Variant = parsed_dict.get("by_level_mode", null)
	var raw_seed: Variant = parsed_dict.get("by_seed", null)
	if not (raw_lm is Dictionary) or not (raw_seed is Dictionary):
		_last_load_recovered = true
		_data = _empty_store()
		return {"ok": false, "missing": false, "recovered": true, "error": "Malformed personal bests sections."}

	var clean_lm: Dictionary = {}
	for k in raw_lm.keys():
		var entry: Dictionary = _sanitize_entry(raw_lm[k])
		if not entry.is_empty():
			clean_lm[str(k)] = entry
		else:
			_last_load_recovered = true

	var clean_seed: Dictionary = {}
	for k in raw_seed.keys():
		var entry: Dictionary = _sanitize_entry(raw_seed[k])
		if not entry.is_empty():
			clean_seed[str(k)] = entry
		else:
			_last_load_recovered = true

	_data = {
		"schema_version": SCHEMA_VERSION,
		"by_level_mode": clean_lm,
		"by_seed": clean_seed,
	}
	return {"ok": not _last_load_recovered, "missing": false, "recovered": _last_load_recovered}


func save_store() -> bool:
	var f: FileAccess = FileAccess.open(store_path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(_data, "\t") + "\n")
	f.close()
	return true


func record_run(summary: Dictionary, verification: Dictionary = {}) -> Dictionary:
	if bool(summary.get("is_sandbox", false)):
		return {
			"recorded": false,
			"sandbox_blocked": true,
			"is_new_level_best": false,
			"is_new_seed_best": false,
		}
	var status: String = str(summary.get("status", ""))
	if status != Scoring.STATUS_LANDED:
		return {
			"recorded": false,
			"is_new_level_best": false,
			"is_new_seed_best": false,
		}

	var canonical_id: String = LevelDefinitions.resolve_level_id(str(summary.get("level_id", "")))
	if canonical_id.is_empty():
		return {
			"recorded": false,
			"is_new_level_best": false,
			"is_new_seed_best": false,
		}

	var mode: String = str(summary.get("mode", "autopilot")).to_lower()
	if mode != "manual" and mode != "autopilot":
		return {
			"recorded": false,
			"is_new_level_best": false,
			"is_new_seed_best": false,
		}

	var seed_val: int = int(summary.get("seed", 0))
	var ver_dict: Dictionary = verification if not verification.is_empty() else summary.get("verification", {})
	var verdict: String = str(ver_dict.get("verdict", "UNVERIFIED")).to_upper()
	if verdict == "MISMATCH":
		return {
			"recorded": false,
			"is_new_level_best": false,
			"is_new_seed_best": false,
		}
	var ticks: int = int(summary.get("tick", 0))
	var candidate: Dictionary = {
		"level_id": canonical_id,
		"mode": mode,
		"seed": seed_val,
		"best_score": int(summary.get("score", 0)),
		"fewest_ticks": ticks,
		"fastest_sec": snappedf(float(ticks) / FIXED_HZ, 0.01),
		"fuel_remaining": snappedf(float(summary.get("fuel_remaining", summary.get("fuel", 0.0))), 0.01),
		"initial_fuel": snappedf(float(summary.get("initial_fuel", 100.0)), 0.01),
		"hull_damage": snappedf(float(summary.get("hull_damage", 0.0)), 0.01),
		"verified": verdict == "VERIFIED",
		"verdict": verdict,
		"run_hash": str(summary.get("run_hash", summary.get("hash", ""))),
	}

	var lm_key: String = make_level_mode_key(canonical_id, mode)
	var seed_key: String = make_seed_key(canonical_id, mode, seed_val)
	var by_lm: Dictionary = _data["by_level_mode"]
	var by_seed: Dictionary = _data["by_seed"]

	var is_new_lm: bool = not by_lm.has(lm_key) or _is_better_entry(candidate, by_lm[lm_key])
	var is_new_seed: bool = not by_seed.has(seed_key) or _is_better_entry(candidate, by_seed[seed_key])

	if is_new_lm:
		by_lm[lm_key] = candidate.duplicate(true)
	if is_new_seed:
		by_seed[seed_key] = candidate.duplicate(true)

	var saved: bool = true
	if is_new_lm or is_new_seed:
		saved = save_store()

	return {
		"recorded": is_new_lm or is_new_seed,
		"saved": saved,
		"is_new_level_best": is_new_lm,
		"is_new_seed_best": is_new_seed,
		"level_best": get_level_mode_best(canonical_id, mode),
		"seed_best": get_seed_best(canonical_id, mode, seed_val),
	}


func get_level_mode_best(level_id: String, mode: String) -> Dictionary:
	var key: String = make_level_mode_key(level_id, mode)
	var by_lm: Dictionary = _data.get("by_level_mode", {})
	if not by_lm.has(key):
		return {}
	return by_lm[key].duplicate(true)


func get_seed_best(level_id: String, mode: String, seed_val: int) -> Dictionary:
	var key: String = make_seed_key(level_id, mode, seed_val)
	var by_seed: Dictionary = _data.get("by_seed", {})
	if not by_seed.has(key):
		return {}
	return by_seed[key].duplicate(true)


func format_best_summary(level_id: String, mode: String, seed_val: int) -> String:
	var mode_tag: String = "Manual" if mode.to_lower() == "manual" else "Autopilot"
	var lm_best: Dictionary = get_level_mode_best(level_id, mode)
	if lm_best.is_empty():
		return "Personal Best (%s): None recorded yet" % mode_tag

	var badge: String = "VERIFIED" if bool(lm_best.get("verified", false)) else str(lm_best.get("verdict", "UNVERIFIED"))
	var base: String = "PB (%s): %d pts | %.2fs (%dt) | Fuel %.1f | Dmg %.1f%% | %s" % [
		mode_tag,
		int(lm_best["best_score"]),
		float(lm_best["fastest_sec"]),
		int(lm_best["fewest_ticks"]),
		float(lm_best["fuel_remaining"]),
		float(lm_best["hull_damage"]),
		badge,
	]
	var seed_best: Dictionary = get_seed_best(level_id, mode, seed_val)
	if not seed_best.is_empty():
		base += "  [Seed %d: %d pts]" % [seed_val, int(seed_best["best_score"])]
	return base


static func _is_better_entry(candidate: Dictionary, existing: Dictionary) -> bool:
	var cand_ver: bool = bool(candidate.get("verified", false))
	var cur_ver: bool = bool(existing.get("verified", false))
	if cur_ver and not cand_ver:
		return false
	if cand_ver and not cur_ver:
		return true

	var cand_score: int = int(candidate.get("best_score", 0))
	var cur_score: int = int(existing.get("best_score", 0))
	if cand_score != cur_score:
		return cand_score > cur_score

	var cand_ticks: int = int(candidate.get("fewest_ticks", 999999))
	var cur_ticks: int = int(existing.get("fewest_ticks", 999999))
	if cand_ticks != cur_ticks:
		return cand_ticks < cur_ticks

	var cand_fuel: float = float(candidate.get("fuel_remaining", 0.0))
	var cur_fuel: float = float(existing.get("fuel_remaining", 0.0))
	if absf(cand_fuel - cur_fuel) > 1e-4:
		return cand_fuel > cur_fuel

	return false


static func _sanitize_entry(raw: Variant) -> Dictionary:
	if not (raw is Dictionary):
		return {}
	var d: Dictionary = raw
	var req_keys: PackedStringArray = [
		"level_id",
		"mode",
		"seed",
		"best_score",
		"fewest_ticks",
		"fuel_remaining",
		"hull_damage",
	]
	for k in req_keys:
		if not d.has(k):
			return {}
	var canonical: String = LevelDefinitions.resolve_level_id(str(d["level_id"]))
	if canonical.is_empty():
		return {}
	var mode: String = str(d["mode"]).to_lower()
	if mode != "manual" and mode != "autopilot":
		return {}
	var ticks: int = int(d["fewest_ticks"])
	if ticks < 0:
		return {}
	var raw_verdict: String = str(d.get("verdict", "")).to_upper()
	if raw_verdict == "MISMATCH":
		return {}
	var verified: bool = bool(d.get("verified", false))
	var final_verdict: String = raw_verdict if not raw_verdict.is_empty() else ("VERIFIED" if verified else "UNVERIFIED")
	if final_verdict == "VERIFIED":
		verified = true
	return {
		"level_id": canonical,
		"mode": mode,
		"seed": int(d["seed"]),
		"best_score": int(d["best_score"]),
		"fewest_ticks": ticks,
		"fastest_sec": snappedf(float(d.get("fastest_sec", float(ticks) / FIXED_HZ)), 0.01),
		"fuel_remaining": snappedf(float(d["fuel_remaining"]), 0.01),
		"initial_fuel": snappedf(float(d.get("initial_fuel", 100.0)), 0.01),
		"hull_damage": snappedf(float(d["hull_damage"]), 0.01),
		"verified": verified,
		"verdict": final_verdict,
		"run_hash": str(d.get("run_hash", "")),
	}
