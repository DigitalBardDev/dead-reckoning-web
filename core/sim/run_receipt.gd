extends RefCounted

const LevelDefinitions = preload("res://core/sim/level_definitions.gd")
const CapabilityCatalog = preload("res://core/progression/capability_catalog.gd")

const RECEIPT_VERSION: String = "DR1"
const FIXED_HZ: float = 60.0
const MIN_SEED: int = 0
const MAX_SEED: int = 999999


static func format_receipt(summary: Dictionary, verification: Dictionary = {}) -> String:
	var level_id: String = str(summary.get("level_id", ""))
	var level_tier: String = str(summary.get("level_difficulty", ""))
	var seed_val: int = int(summary.get("seed", 0))
	var mode: String = str(summary.get("mode", "autopilot"))
	var default_mask: int = CapabilityCatalog.DEFAULT_MASK if LevelDefinitions.is_v2_level(level_id) else CapabilityCatalog.ALL_MASK
	var cap_mask: int = int(summary.get("capability_mask", default_mask))
	var cap_ids: Array[String] = CapabilityCatalog.decode_mask(cap_mask)
	var status: String = _normalize_receipt_status(str(summary.get("status", summary.get("display_status", "UNKNOWN"))))
	var ticks: int = int(summary.get("tick", 0))
	var elapsed_sec: float = float(ticks) / FIXED_HZ
	var fuel_rem: float = float(summary.get("fuel_remaining", summary.get("fuel", 0.0)))
	var init_fuel: float = float(summary.get("initial_fuel", 100.0))
	var hull_dmg: float = float(summary.get("hull_damage", 0.0))
	var score: int = int(summary.get("score", 0))
	var run_hash: String = str(summary.get("run_hash", summary.get("hash", "")))

	var ver_dict: Dictionary = verification if not verification.is_empty() else summary.get("verification", {})
	var verdict: String = str(ver_dict.get("verdict", "UNVERIFIED"))

	var lines: PackedStringArray = PackedStringArray([
		"DEAD RECKONING RUN RECEIPT [%s]" % RECEIPT_VERSION,
		"level_id: %s" % level_id,
	])
	if not level_tier.is_empty():
		lines.append("level_tier: %s" % level_tier)
	lines.append_array(PackedStringArray([
		"seed: %d" % seed_val,
		"mode: %s" % mode,
		"capability_mask: %d (%s)" % [cap_mask, ", ".join(cap_ids)],
		"status: %s" % status,
		"ticks: %d (%.2fs)" % [ticks, elapsed_sec],
		"fuel: %.4f / %.4f" % [fuel_rem, init_fuel],
		"hull_damage: %.4f%%" % hull_dmg,
		"score: %d / 1000" % score,
		"verification: %s" % verdict,
		"run_hash: %s" % run_hash,
	]))
	return "\n".join(lines)


static func format_verification_proof(verdict: Dictionary, summary: Dictionary = {}) -> String:
	if verdict.is_empty():
		return "Status: PENDING | Click 'Verify Score' to re-simulate at 60Hz and verify hash."

	var label: String = str(verdict.get("verdict", "PENDING"))
	var replayed: Dictionary = verdict.get("replayed", {})
	var reported: Dictionary = verdict.get("reported", {})
	var ticks: int = int(replayed.get("tick", reported.get("tick", summary.get("tick", 0))))
	var elapsed_sec: float = float(ticks) / FIXED_HZ
	var rep_status: String = str(replayed.get("status", reported.get("status", summary.get("status", ""))))
	var rep_score: int = int(replayed.get("score", reported.get("score", summary.get("score", 0))))

	if label == "VERIFIED":
		return "Status: VERIFIED | Re-verified %d ticks (%.2fs) | %s, score %d | Hash & telemetry match" % [
			ticks,
			elapsed_sec,
			rep_status,
			rep_score,
		]

	if label == "MISMATCH":
		var reasons: Array = verdict.get("reasons", [])
		var reason_strs: PackedStringArray = PackedStringArray()
		for r in reasons:
			reason_strs.append(str(r))
		var reason_text: String = "; ".join(reason_strs) if not reason_strs.is_empty() else "Replay did not match reported summary."
		if not replayed.is_empty():
			return "Status: MISMATCH | Replayed %d ticks (%s, score %d) | %s" % [
				ticks,
				rep_status,
				rep_score,
				reason_text,
			]
		return "Status: MISMATCH | %s" % reason_text

	return "Status: %s" % label


static func parse_receipt_or_seed(raw_text: String, fallback_level_id: String = "") -> Dictionary:
	var trimmed: String = raw_text.strip_edges()
	if trimmed.is_empty():
		return {"ok": false, "error": "Input is empty. Paste a run receipt or enter level_id:seed."}

	# 1. Bare integer seed (uses current/fallback level)
	if _is_non_negative_int(trimmed):
		var seed_only_res: Dictionary = _parse_seed_int(trimmed)
		if not seed_only_res["ok"]:
			return seed_only_res
		var resolved_fb: String = LevelDefinitions.resolve_level_id(fallback_level_id)
		if resolved_fb.is_empty():
			return {"ok": false, "error": "Seed '%s' requires a valid level_id." % trimmed}
		var fb_default_mask: int = CapabilityCatalog.DEFAULT_MASK if LevelDefinitions.is_v2_level(resolved_fb) else CapabilityCatalog.ALL_MASK
		return {
			"ok": true,
			"level_id": resolved_fb,
			"seed": int(seed_only_res["value"]),
			"mode": "",
			"capability_mask": fb_default_mask,
			"status": "",
			"run_hash": "",
			"source_kind": "seed",
		}

	# 2. Structured multi-line receipt or key:value / key=value tokens
	var parsed_level: String = ""
	var parsed_seed_str: String = ""
	var parsed_mode: String = ""
	var parsed_hash: String = ""
	var parsed_cap_mask_str: String = ""
	var parsed_status: String = ""
	var parsed_fuel_str: String = ""
	var saw_receipt_field: bool = false

	var normalized: String = trimmed.replace("\r\n", "\n").replace("\r", "\n")
	for raw_line in normalized.split("\n"):
		var line: String = raw_line.strip_edges()
		if line.is_empty():
			continue
		var upper_line: String = line.to_upper()
		if upper_line.begins_with("DEAD RECKONING") or upper_line.begins_with("AUTOPILOT.SCRIPT") or upper_line.contains("RUN RECEIPT"):
			if not line.contains("[%s]" % RECEIPT_VERSION):
				return {"ok": false, "error": "Invalid or unsupported receipt header (expected [%s])." % RECEIPT_VERSION}
			continue
		if line.contains("=") and not line.contains(":") and line.contains(" "):
			for tok in line.split(" ", false):
				if tok.contains("="):
					var parts: PackedStringArray = tok.split("=", true, 1)
					var tk: String = parts[0].strip_edges().to_lower()
					var tv: String = parts[1].strip_edges()
					match tk:
						"level_id", "level":
							parsed_level = tv
							saw_receipt_field = true
						"seed":
							parsed_seed_str = tv
							saw_receipt_field = true
						"mode":
							parsed_mode = tv.to_lower()
							saw_receipt_field = true
						"status":
							parsed_status = _normalize_receipt_status(tv)
							saw_receipt_field = true
						"run_hash", "hash":
							parsed_hash = tv
							saw_receipt_field = true
						"capability_mask":
							parsed_cap_mask_str = tv
							saw_receipt_field = true
			continue
		var kv: Dictionary = _split_key_value(line)
		if not kv.is_empty():
			var k: String = str(kv["key"]).to_lower()
			var v: String = str(kv["value"]).strip_edges()
			match k:
				"level_id", "level":
					parsed_level = v
					saw_receipt_field = true
				"seed":
					parsed_seed_str = v
					saw_receipt_field = true
				"mode":
					parsed_mode = v.to_lower()
					saw_receipt_field = true
				"status":
					parsed_status = _normalize_receipt_status(v)
					saw_receipt_field = true
				"fuel":
					parsed_fuel_str = v
					saw_receipt_field = true
				"run_hash", "hash":
					parsed_hash = v
					saw_receipt_field = true
				"capability_mask":
					parsed_cap_mask_str = v.split(" ", false)[0] if not v.is_empty() else ""
					saw_receipt_field = true

	if saw_receipt_field:
		var canonical: String = LevelDefinitions.resolve_level_id(parsed_level if not parsed_level.is_empty() else fallback_level_id)
		if canonical.is_empty():
			return {"ok": false, "error": "Unknown level_id '%s' in receipt." % parsed_level}
		var seed_res: Dictionary = _parse_seed_int(parsed_seed_str)
		if not seed_res["ok"]:
			return seed_res
		if not parsed_mode.is_empty() and parsed_mode != "manual" and parsed_mode != "autopilot":
			return {"ok": false, "error": "Unsupported mode '%s' in receipt." % parsed_mode}
		if not parsed_fuel_str.is_empty():
			var fuel_chk: Dictionary = _validate_receipt_fuel(parsed_fuel_str, canonical)
			if not bool(fuel_chk["ok"]):
				return fuel_chk
		var default_mask: int = CapabilityCatalog.DEFAULT_MASK if LevelDefinitions.is_v2_level(canonical) else CapabilityCatalog.ALL_MASK
		var parsed_cap_mask: int = default_mask
		if not parsed_cap_mask_str.is_empty():
			if not _is_non_negative_int(parsed_cap_mask_str) or parsed_cap_mask_str.length() > 7:
				return {"ok": false, "error": "Invalid capability_mask '%s' in receipt." % parsed_cap_mask_str}
			parsed_cap_mask = int(parsed_cap_mask_str)
			if not CapabilityCatalog.is_valid_mask(parsed_cap_mask):
				return {"ok": false, "error": "Out-of-range capability_mask %d in receipt." % parsed_cap_mask}
		return {
			"ok": true,
			"level_id": canonical,
			"seed": int(seed_res["value"]),
			"mode": parsed_mode,
			"capability_mask": parsed_cap_mask,
			"status": parsed_status,
			"run_hash": parsed_hash,
			"source_kind": "receipt",
		}

	# 3. Compact challenge pair: "triple_gate:4049", "triple_gate#4049", "triple_gate 4049", "triple_gate,4049"
	for sep in [":", "#", ",", " "]:
		if trimmed.contains(sep):
			var pieces: PackedStringArray = trimmed.split(sep, false)
			if pieces.size() == 2:
				var left_id: String = LevelDefinitions.resolve_level_id(pieces[0].strip_edges())
				var right_seed: String = pieces[1].strip_edges()
				if not left_id.is_empty() and _is_non_negative_int(right_seed):
					var pair_seed_res: Dictionary = _parse_seed_int(right_seed)
					if not pair_seed_res["ok"]:
						return pair_seed_res
					var pair_default_mask: int = CapabilityCatalog.DEFAULT_MASK if LevelDefinitions.is_v2_level(left_id) else CapabilityCatalog.ALL_MASK
					return {
						"ok": true,
						"level_id": left_id,
						"seed": int(pair_seed_res["value"]),
						"mode": "",
						"capability_mask": pair_default_mask,
						"status": "",
						"run_hash": "",
						"source_kind": "challenge",
					}

	return {"ok": false, "error": "Could not parse receipt or seed from '%s'." % trimmed.substr(0, 48)}


static func _split_key_value(line: String) -> Dictionary:
	var colon_idx: int = line.find(":")
	var eq_idx: int = line.find("=")
	var split_idx: int = -1
	if colon_idx > 0 and (eq_idx < 0 or colon_idx < eq_idx):
		split_idx = colon_idx
	elif eq_idx > 0:
		split_idx = eq_idx
	if split_idx <= 0:
		return {}
	var key: String = line.substr(0, split_idx).strip_edges()
	if key.contains(" "):
		return {}
	var val: String = line.substr(split_idx + 1).strip_edges()
	return {"key": key, "value": val}


static func _normalize_receipt_status(raw_status: String) -> String:
	var s: String = raw_status.strip_edges().to_upper()
	if s == "ROUGH LANDING":
		return "LANDED"
	return s


static func _validate_receipt_fuel(fuel_text: String, canonical_level_id: String) -> Dictionary:
	var parts: PackedStringArray = fuel_text.split("/", false)
	if parts.size() != 2:
		return {"ok": false, "error": "Malformed fuel field '%s' in receipt." % fuel_text}
	var rem_s: String = parts[0].strip_edges()
	var init_s: String = parts[1].strip_edges()
	if not rem_s.is_valid_float() or not init_s.is_valid_float():
		return {"ok": false, "error": "Non-numeric fuel field '%s' in receipt." % fuel_text}
	var rem: float = float(rem_s)
	var init_f: float = float(init_s)
	var max_allowed: float = LevelDefinitions.MAX_INITIAL_FUEL_V2 if LevelDefinitions.is_v2_level(canonical_level_id) else LevelDefinitions.MAX_INITIAL_FUEL
	if not is_finite(rem) or not is_finite(init_f) or rem < 0.0 or init_f <= 0.0 or init_f > max_allowed + 1e-3 or rem > init_f + 1e-3:
		return {"ok": false, "error": "Fuel values %.4f / %.4f out of allowed range (max %.1f)." % [rem, init_f, max_allowed]}
	return {"ok": true, "fuel_remaining": rem, "initial_fuel": init_f}


static func _parse_seed_int(text: String) -> Dictionary:
	if not _is_non_negative_int(text):
		return {"ok": false, "error": "Missing or invalid numeric seed '%s'." % text}
	var trimmed_zeros: String = text.lstrip("0")
	if trimmed_zeros.is_empty():
		trimmed_zeros = "0"
	var max_digits: int = str(MAX_SEED).length()
	if trimmed_zeros.length() > max_digits:
		return {"ok": false, "error": "Seed '%s' exceeds allowed range [%d, %d]." % [text.substr(0, 24), MIN_SEED, MAX_SEED]}
	var seed_val: int = int(trimmed_zeros)
	if seed_val < MIN_SEED or seed_val > MAX_SEED:
		return {"ok": false, "error": "Seed %d is out of allowed range [%d, %d]." % [seed_val, MIN_SEED, MAX_SEED]}
	return {"ok": true, "value": seed_val}


static func _is_non_negative_int(text: String) -> bool:
	if text.is_empty():
		return false
	for i in range(text.length()):
		var c: int = text.unicode_at(i)
		if c < 48 or c > 57:
			return false
	return true
