extends RefCounted

# Authoritative headless leaderboard replay verifier.
# Reads SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY from environment variables,
# fetches 'pending' rows from leaderboard_runs, replays each run deterministically
# through ScoreVerifier, and updates verified / verification_status ('verified' | 'rejected').

const CapabilityCatalog = preload("res://core/progression/capability_catalog.gd")
const LevelDefinitions = preload("res://core/sim/level_definitions.gd")
const ReplayGhost = preload("res://core/sim/replay_ghost.gd")
const ScoreVerifier = preload("res://core/sim/score_verifier.gd")
const Scoring = preload("res://core/sim/scoring.gd")
const SupabaseConfig = preload("res://core/network/supabase_config.gd")
const SupabaseTransport = preload("res://core/network/supabase_transport.gd")

const METRIC_EPS: float = 1e-2

var _transport: RefCounted
var _env_override: Dictionary = {}


func _init(p_transport: RefCounted = null, p_env_override: Dictionary = {}) -> void:
	_transport = p_transport if p_transport != null else SupabaseTransport.HttpTransport.new()
	_env_override = p_env_override.duplicate(true)


static func verify_row_locally(row: Dictionary) -> Dictionary:
	var reasons: Array[String] = []
	if not (row is Dictionary) or row.is_empty():
		return {"verified": false, "verification_status": "rejected", "reasons": ["Empty leaderboard row."], "replayed": {}}

	var canonical_id: String = LevelDefinitions.resolve_level_id(str(row.get("level_id", "")))
	if canonical_id.is_empty():
		reasons.append("Unknown level_id '%s'." % str(row.get("level_id", "")))
		return {"verified": false, "verification_status": "rejected", "reasons": reasons, "replayed": {}}

	var run_mode: String = str(row.get("mode", "")).strip_edges().to_lower()
	if run_mode != "manual" and run_mode != "autopilot":
		reasons.append("Unsupported mode '%s'." % run_mode)
		return {"verified": false, "verification_status": "rejected", "reasons": reasons, "replayed": {}}

	var run_seed: int = int(row.get("seed", -1))
	var default_mask: int = CapabilityCatalog.DEFAULT_MASK if LevelDefinitions.is_v2_level(canonical_id) else CapabilityCatalog.ALL_MASK
	var raw_cap: Variant = row.get("capability_mask", null)
	var cap_mask: int = default_mask if raw_cap == null else int(raw_cap)
	var reported_score: int = int(row.get("score", -1))
	var reported_ticks: int = int(row.get("ticks_elapsed", -1))
	var reported_hash: String = str(row.get("run_hash", "")).strip_edges()
	var reported_fuel_used: float = float(row.get("fuel_used", -1.0))
	var reported_avg_gas: float = float(row.get("avg_gas_per_tick", -1.0))
	var reported_script_len: int = int(row.get("script_length", -1))

	if run_seed < 0:
		reasons.append("Invalid negative seed %d." % run_seed)
	if not CapabilityCatalog.is_valid_mask(cap_mask):
		reasons.append("Invalid capability_mask %d." % cap_mask)
	if reported_ticks < 0:
		reasons.append("Invalid negative ticks_elapsed %d." % reported_ticks)
	if reported_hash.length() != 64:
		reasons.append("Invalid run_hash length.")
	if not reasons.is_empty():
		return {"verified": false, "verification_status": "rejected", "reasons": reasons, "replayed": {}}

	var report: Dictionary = {
		"level_id": canonical_id,
		"seed": run_seed,
		"mode": run_mode,
		"capability_mask": cap_mask,
		"status": Scoring.STATUS_LANDED,
		"score": reported_score,
		"tick": reported_ticks,
		"run_hash": reported_hash,
	}

	if run_mode == "autopilot":
		var script_src: String = str(row.get("script_source", ""))
		if script_src.strip_edges().is_empty():
			reasons.append("Missing script_source for autopilot run.")
			return {"verified": false, "verification_status": "rejected", "reasons": reasons, "replayed": {}}
		report["script"] = script_src
	else:
		var raw_inputs: Variant = row.get("manual_inputs", null)
		if not (raw_inputs is Array):
			reasons.append("Missing manual_inputs array for manual run.")
			return {"verified": false, "verification_status": "rejected", "reasons": reasons, "replayed": {}}
		# Manual runs land on the tick after the last input tick (command_count == ticks_elapsed + 1 or ticks_elapsed).
		# Decode transition stream cleanly to match exact step count: try ticks_elapsed + 1 (touchdown step) and fallback to ticks_elapsed if exact.
		var transitions: Array = raw_inputs
		var decoded_touchdown: Array[Dictionary] = ReplayGhost.decode_manual_inputs(transitions, reported_ticks + 1)
		report["input_log"] = decoded_touchdown

	var sv: Dictionary = ScoreVerifier.verify_run(report)
	if not bool(sv.get("verified", false)) and run_mode == "manual" and reported_ticks > 0:
		# Fallback when a manual run terminated without an extra final tick beyond recorded log length.
		var alt_report: Dictionary = report.duplicate(true)
		alt_report["input_log"] = ReplayGhost.decode_manual_inputs(row["manual_inputs"], reported_ticks)
		var alt_sv: Dictionary = ScoreVerifier.verify_run(alt_report)
		if bool(alt_sv.get("verified", false)):
			sv = alt_sv

	var replayed: Dictionary = sv.get("replayed", {})
	if not bool(sv.get("verified", false)):
		for r in sv.get("reasons", []):
			reasons.append(str(r))
		return {"verified": false, "verification_status": "rejected", "reasons": reasons, "replayed": replayed}

	if str(replayed.get("status", "")) != Scoring.STATUS_LANDED:
		reasons.append("Only LANDED runs qualify for verified leaderboards (got '%s')." % str(replayed.get("status", "")))

	var replayed_fuel_used: float = maxf(0.0, float(replayed.get("initial_fuel", 0.0)) - float(replayed.get("fuel_remaining", 0.0)))
	if not is_finite(reported_fuel_used) or absf(replayed_fuel_used - reported_fuel_used) > METRIC_EPS:
		reasons.append("fuel_used mismatch: reported %.4f, replayed %.4f." % [reported_fuel_used, replayed_fuel_used])

	var replayed_avg_gas: float = float(replayed.get("avg_gas_per_tick", 0.0))
	if not is_finite(reported_avg_gas) or absf(replayed_avg_gas - reported_avg_gas) > METRIC_EPS:
		reasons.append("avg_gas_per_tick mismatch: reported %.4f, replayed %.4f." % [reported_avg_gas, replayed_avg_gas])

	var expected_script_len: int = int(replayed.get("script_instructions", 0)) if run_mode == "autopilot" else 0
	if reported_script_len != expected_script_len:
		reasons.append("script_length mismatch: reported %d, replayed %d." % [reported_script_len, expected_script_len])

	var is_ok: bool = reasons.is_empty()
	return {
		"verified": is_ok,
		"verification_status": "verified" if is_ok else "rejected",
		"reasons": reasons,
		"replayed": replayed,
	}


func process_pending_runs(limit: int = 50, dry_run: bool = false) -> Dictionary:
	var svc_key: String = SupabaseConfig.get_service_role_key(_env_override)
	var base_url: String = SupabaseConfig.get_supabase_url(_env_override)
	if base_url.is_empty():
		return {"ok": false, "error": "Missing SUPABASE_URL.", "processed": 0, "verified_count": 0, "rejected_count": 0, "results": []}
	if svc_key.is_empty():
		return {"ok": false, "error": "Missing SUPABASE_SERVICE_ROLE_KEY environment variable.", "processed": 0, "verified_count": 0, "rejected_count": 0, "results": []}

	var clamped_limit: int = clampi(limit, 1, 200)
	var query: String = "select=*&verification_status=eq.pending&order=created_at.asc&limit=%d" % clamped_limit
	var fetch_url: String = SupabaseConfig.rest_table_url(SupabaseConfig.TABLE_LEADERBOARD_RUNS, query, _env_override)
	var headers: PackedStringArray = SupabaseConfig.build_service_role_headers(PackedStringArray(), _env_override)
	var fetch_resp: Dictionary = _transport.request("GET", fetch_url, headers, "")
	if not bool(fetch_resp.get("ok", false)):
		return {
			"ok": false,
			"error": "Failed to fetch pending leaderboard runs: %s" % str(fetch_resp.get("error", "")),
			"processed": 0,
			"verified_count": 0,
			"rejected_count": 0,
			"results": [],
		}

	var rows: Variant = fetch_resp.get("json", [])
	if not (rows is Array):
		return {"ok": false, "error": "Malformed pending runs response.", "processed": 0, "verified_count": 0, "rejected_count": 0, "results": []}

	var verified_count: int = 0
	var rejected_count: int = 0
	var results: Array[Dictionary] = []
	var errors: Array[String] = []

	for item in rows:
		if not (item is Dictionary):
			continue
		var row: Dictionary = item
		var row_id: String = str(row.get("id", "")).strip_edges()
		if row_id.is_empty():
			errors.append("Encountered pending row with empty id.")
			continue

		var verdict: Dictionary = verify_row_locally(row)
		var is_ver: bool = bool(verdict["verified"])
		var status_str: String = str(verdict["verification_status"])
		var notes: Variant = null if is_ver else "; ".join(PackedStringArray(verdict["reasons"]))

		if not dry_run:
			var patch_url: String = SupabaseConfig.rest_table_url(
				SupabaseConfig.TABLE_LEADERBOARD_RUNS,
				"id=eq.%s" % row_id.uri_encode(),
				_env_override
			)
			var patch_headers: PackedStringArray = SupabaseConfig.build_service_role_headers(
				PackedStringArray(["Prefer: return=representation"]),
				_env_override
			)
			var patch_body: String = JSON.stringify({
				"verified": is_ver,
				"verification_status": status_str,
				"verification_notes": notes,
			})
			var patch_resp: Dictionary = _transport.request("PATCH", patch_url, patch_headers, patch_body)
			if not bool(patch_resp.get("ok", false)):
				errors.append("Failed to update run '%s': %s" % [row_id, str(patch_resp.get("error", ""))])
				continue

		if is_ver:
			verified_count += 1
		else:
			rejected_count += 1

		results.append({
			"id": row_id,
			"level_id": str(row.get("level_id", "")),
			"mode": str(row.get("mode", "")),
			"verified": is_ver,
			"verification_status": status_str,
			"reasons": verdict["reasons"],
		})

	return {
		"ok": errors.is_empty(),
		"processed": verified_count + rejected_count,
		"verified_count": verified_count,
		"rejected_count": rejected_count,
		"results": results,
		"errors": errors,
		"error": "; ".join(PackedStringArray(errors)) if not errors.is_empty() else "",
	}
