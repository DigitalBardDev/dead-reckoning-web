extends RefCounted

# Supabase leaderboard client supporting anonymous sign-in/session management,
# profile handle creation/lookup, verified leaderboard queries across 4 metrics,
# and pending run submissions (autopilot script_source or manual compact inputs).

const CapabilityCatalog = preload("res://core/progression/capability_catalog.gd")
const LevelDefinitions = preload("res://core/sim/level_definitions.gd")
const ReplayGhost = preload("res://core/sim/replay_ghost.gd")
const Scoring = preload("res://core/sim/scoring.gd")
const SupabaseConfig = preload("res://core/network/supabase_config.gd")
const SupabaseTransport = preload("res://core/network/supabase_transport.gd")

const DEFAULT_AUTH_PATH: String = "user://supabase_auth.json"
const AUTH_SCHEMA_VERSION: int = 1
const SESSION_REFRESH_MARGIN_SEC: int = 60

const METRIC_SCORE: String = "score"
const METRIC_FUEL_USED: String = "fuel_used"
const METRIC_AVG_GAS: String = "avg_gas_per_tick"
const METRIC_SCRIPT_LENGTH: String = "script_length"

const METRIC_ORDER_MAP: Dictionary = {
	METRIC_SCORE: "score.desc,ticks_elapsed.asc",
	METRIC_FUEL_USED: "fuel_used.asc,score.desc",
	METRIC_AVG_GAS: "avg_gas_per_tick.asc,score.desc",
	METRIC_SCRIPT_LENGTH: "script_length.asc,score.desc",
}

const VALID_MODES: PackedStringArray = ["manual", "autopilot"]
const MIN_HANDLE_LEN: int = 2
const MAX_HANDLE_LEN: int = 24
const MAX_LIMIT: int = 100

var _transport: RefCounted
var _env_override: Dictionary = {}
var _auth_path: String = DEFAULT_AUTH_PATH
var _persist_auth: bool = false
var _user_id: String = ""
var _access_token: String = ""
var _refresh_token: String = ""
var _expires_at: int = 0
var _handle: String = ""


func _init(
	p_transport: RefCounted = null,
	p_env_override: Dictionary = {},
	p_auth_path: String = "",
	p_persist_auth: bool = true
) -> void:
	_transport = p_transport if p_transport != null else SupabaseTransport.HttpTransport.new()
	_env_override = p_env_override.duplicate(true)
	if not p_auth_path.strip_edges().is_empty():
		_auth_path = p_auth_path.strip_edges()
		_persist_auth = p_persist_auth
	elif _transport is SupabaseTransport.MockTransport:
		_auth_path = DEFAULT_AUTH_PATH
		_persist_auth = false
	else:
		_auth_path = DEFAULT_AUTH_PATH
		_persist_auth = p_persist_auth
	if _persist_auth:
		load_persisted_session()


func is_async_transport() -> bool:
	return _transport != null and bool(_transport.is_async())


func set_auth_store_path(auth_path: String, persist: bool = true) -> void:
	_auth_path = auth_path.strip_edges() if not auth_path.strip_edges().is_empty() else DEFAULT_AUTH_PATH
	_persist_auth = persist
	if _persist_auth:
		load_persisted_session()


func get_auth_store_path() -> String:
	return _auth_path


func is_authenticated() -> bool:
	return not _user_id.is_empty() and not _access_token.is_empty()


func is_session_expired(margin_sec: int = SESSION_REFRESH_MARGIN_SEC) -> bool:
	if _expires_at <= 0:
		return false
	var now_sec: int = int(Time.get_unix_time_from_system())
	return now_sec >= (_expires_at - maxi(0, margin_sec))


func set_session(
	user_id: String,
	access_token: String,
	refresh_token: String = "",
	handle: String = "",
	expires_at: int = 0
) -> void:
	_user_id = user_id.strip_edges()
	_access_token = access_token.strip_edges()
	_refresh_token = refresh_token.strip_edges()
	_expires_at = maxi(0, expires_at)
	if not handle.strip_edges().is_empty():
		_handle = handle.strip_edges()
	if _persist_auth and is_authenticated():
		save_persisted_session()


func clear_session(delete_persisted: bool = false) -> void:
	_user_id = ""
	_access_token = ""
	_refresh_token = ""
	_expires_at = 0
	_handle = ""
	if delete_persisted and not _auth_path.is_empty() and FileAccess.file_exists(_auth_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(_auth_path))


func get_session() -> Dictionary:
	return {
		"authenticated": is_authenticated(),
		"user_id": _user_id,
		"access_token": _access_token,
		"refresh_token": _refresh_token,
		"expires_at": _expires_at,
		"handle": _handle,
	}


func load_persisted_session() -> bool:
	if _auth_path.is_empty() or not FileAccess.file_exists(_auth_path):
		return false
	var f: FileAccess = FileAccess.open(_auth_path, FileAccess.READ)
	if f == null:
		return false
	var raw: String = f.get_as_text()
	f.close()
	var json := JSON.new()
	if json.parse(raw) != OK or not (json.data is Dictionary):
		return false
	var d: Dictionary = json.data
	var uid: String = str(d.get("user_id", "")).strip_edges()
	var access: String = str(d.get("access_token", "")).strip_edges()
	var refresh: String = str(d.get("refresh_token", "")).strip_edges()
	if uid.is_empty() and refresh.is_empty():
		return false
	_user_id = uid
	_access_token = access
	_refresh_token = refresh
	_expires_at = maxi(0, int(d.get("expires_at", 0)))
	_handle = str(d.get("handle", "")).strip_edges()
	return true


func save_persisted_session() -> bool:
	if not _persist_auth or _auth_path.is_empty():
		return false
	var payload: Dictionary = {
		"schema_version": AUTH_SCHEMA_VERSION,
		"user_id": _user_id,
		"access_token": _access_token,
		"refresh_token": _refresh_token,
		"expires_at": _expires_at,
		"handle": _handle,
	}
	var f: FileAccess = FileAccess.open(_auth_path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(payload, "\t") + "\n")
	f.close()
	return true


static func _extract_expires_at(data: Dictionary) -> int:
	var raw_exp: Variant = data.get("expires_at", null)
	if typeof(raw_exp) in [TYPE_INT, TYPE_FLOAT] and int(raw_exp) > 0:
		return int(raw_exp)
	var raw_in: Variant = data.get("expires_in", null)
	if typeof(raw_in) in [TYPE_INT, TYPE_FLOAT] and int(raw_in) > 0:
		return int(Time.get_unix_time_from_system()) + int(raw_in)
	return int(Time.get_unix_time_from_system()) + 3600


static func validate_handle(raw_handle: String) -> Dictionary:
	var cleaned: String = raw_handle.strip_edges()
	if cleaned.length() < MIN_HANDLE_LEN or cleaned.length() > MAX_HANDLE_LEN:
		return {
			"ok": false,
			"error": "Handle must be between %d and %d characters." % [MIN_HANDLE_LEN, MAX_HANDLE_LEN],
		}
	var regex := RegEx.new()
	regex.compile("^[A-Za-z0-9_-]+$")
	if regex.search(cleaned) == null:
		return {
			"ok": false,
			"error": "Handle may only contain letters, digits, underscores, and hyphens.",
		}
	return {"ok": true, "handle": cleaned}


func _apply_anon_signup_response(resp: Dictionary) -> Dictionary:
	if not bool(resp.get("ok", false)):
		return {"ok": false, "status_code": int(resp.get("status_code", 0)), "error": str(resp.get("error", "Anonymous sign-in failed."))}

	var data: Variant = resp.get("json", null)
	if not (data is Dictionary):
		return {"ok": false, "status_code": int(resp.get("status_code", 0)), "error": "Malformed auth response payload."}

	var access: String = str(data.get("access_token", "")).strip_edges()
	var refresh: String = str(data.get("refresh_token", "")).strip_edges()
	var user_var: Variant = data.get("user", {})
	var uid: String = str(user_var.get("id", "")).strip_edges() if (user_var is Dictionary) else ""
	if access.is_empty() or uid.is_empty():
		return {"ok": false, "status_code": int(resp.get("status_code", 0)), "error": "Auth response missing user id or access_token."}

	_user_id = uid
	_access_token = access
	_refresh_token = refresh
	_expires_at = _extract_expires_at(data)
	save_persisted_session()
	return {
		"ok": true,
		"user_id": _user_id,
		"access_token": _access_token,
		"refresh_token": _refresh_token,
		"expires_at": _expires_at,
	}


func sign_in_anonymously() -> Dictionary:
	var url: String = SupabaseConfig.auth_signup_url(_env_override)
	var headers: PackedStringArray = SupabaseConfig.build_client_headers("", PackedStringArray(), _env_override)
	var resp: Dictionary = _transport.request("POST", url, headers, "{}")
	return _apply_anon_signup_response(resp)


func sign_in_anonymously_async() -> Dictionary:
	var url: String = SupabaseConfig.auth_signup_url(_env_override)
	var headers: PackedStringArray = SupabaseConfig.build_client_headers("", PackedStringArray(), _env_override)
	var resp: Dictionary = await _transport.request_async("POST", url, headers, "{}")
	return _apply_anon_signup_response(resp)


func _apply_refresh_response(resp: Dictionary) -> Dictionary:
	if not bool(resp.get("ok", false)):
		return {"ok": false, "status_code": int(resp.get("status_code", 0)), "error": str(resp.get("error", "Session refresh failed."))}

	var data: Variant = resp.get("json", null)
	if not (data is Dictionary):
		return {"ok": false, "error": "Malformed refresh response payload."}

	var access: String = str(data.get("access_token", "")).strip_edges()
	var refresh: String = str(data.get("refresh_token", "")).strip_edges()
	var user_var: Variant = data.get("user", {})
	var uid: String = str(user_var.get("id", _user_id)).strip_edges() if (user_var is Dictionary) else _user_id
	if access.is_empty():
		return {"ok": false, "error": "Refresh response missing access_token."}

	_user_id = uid
	_access_token = access
	if not refresh.is_empty():
		_refresh_token = refresh
	_expires_at = _extract_expires_at(data)
	save_persisted_session()
	return {
		"ok": true,
		"user_id": _user_id,
		"access_token": _access_token,
		"refresh_token": _refresh_token,
		"expires_at": _expires_at,
	}


func refresh_session() -> Dictionary:
	if _refresh_token.is_empty():
		return {"ok": false, "error": "No refresh token available."}
	var url: String = SupabaseConfig.auth_token_refresh_url(_env_override)
	var headers: PackedStringArray = SupabaseConfig.build_client_headers("", PackedStringArray(), _env_override)
	var body: String = JSON.stringify({"refresh_token": _refresh_token})
	var resp: Dictionary = _transport.request("POST", url, headers, body)
	return _apply_refresh_response(resp)


func refresh_session_async() -> Dictionary:
	if _refresh_token.is_empty():
		return {"ok": false, "error": "No refresh token available."}
	var url: String = SupabaseConfig.auth_token_refresh_url(_env_override)
	var headers: PackedStringArray = SupabaseConfig.build_client_headers("", PackedStringArray(), _env_override)
	var body: String = JSON.stringify({"refresh_token": _refresh_token})
	var resp: Dictionary = await _transport.request_async("POST", url, headers, body)
	return _apply_refresh_response(resp)


func ensure_session(force_refresh: bool = false) -> Dictionary:
	if not is_authenticated() and _refresh_token.is_empty() and _persist_auth:
		load_persisted_session()
	if not _refresh_token.is_empty() and (force_refresh or not is_authenticated() or is_session_expired()):
		var ref_res: Dictionary = refresh_session()
		if bool(ref_res.get("ok", false)):
			ref_res["refreshed"] = true
			return ref_res
	if is_authenticated() and not is_session_expired():
		return {
			"ok": true,
			"user_id": _user_id,
			"access_token": _access_token,
			"refresh_token": _refresh_token,
			"expires_at": _expires_at,
			"refreshed": false,
		}
	return sign_in_anonymously()


func ensure_session_async(force_refresh: bool = false) -> Dictionary:
	if not is_authenticated() and _refresh_token.is_empty() and _persist_auth:
		load_persisted_session()
	if not _refresh_token.is_empty() and (force_refresh or not is_authenticated() or is_session_expired()):
		var ref_res: Dictionary = await refresh_session_async()
		if bool(ref_res.get("ok", false)):
			ref_res["refreshed"] = true
			return ref_res
	if is_authenticated() and not is_session_expired():
		return {
			"ok": true,
			"user_id": _user_id,
			"access_token": _access_token,
			"refresh_token": _refresh_token,
			"expires_at": _expires_at,
			"refreshed": false,
		}
	return await sign_in_anonymously_async()


func _apply_get_profile_response(resp: Dictionary) -> Dictionary:
	if not bool(resp.get("ok", false)):
		return {"ok": false, "status_code": int(resp.get("status_code", 0)), "error": str(resp.get("error", "Profile lookup failed."))}

	var rows: Variant = resp.get("json", [])
	if not (rows is Array):
		return {"ok": false, "error": "Unexpected profiles response format."}
	if rows.is_empty():
		return {"ok": true, "found": false, "profile": {}}

	var profile: Dictionary = Dictionary(rows[0]).duplicate(true)
	if str(profile.get("id", "")) == _user_id:
		_handle = str(profile.get("handle", _handle))
		save_persisted_session()
	return {"ok": true, "found": true, "profile": profile}


func get_profile(user_id: String = "") -> Dictionary:
	var target_uid: String = user_id.strip_edges() if not user_id.strip_edges().is_empty() else _user_id
	if target_uid.is_empty():
		return {"ok": false, "error": "User ID is required for profile lookup."}
	var query: String = "select=id,handle,created_at&id=eq.%s&limit=1" % target_uid.uri_encode()
	var url: String = SupabaseConfig.rest_table_url(SupabaseConfig.TABLE_PROFILES, query, _env_override)
	var headers: PackedStringArray = SupabaseConfig.build_client_headers(_access_token, PackedStringArray(), _env_override)
	var resp: Dictionary = _transport.request("GET", url, headers, "")
	return _apply_get_profile_response(resp)


func get_profile_async(user_id: String = "") -> Dictionary:
	var target_uid: String = user_id.strip_edges() if not user_id.strip_edges().is_empty() else _user_id
	if target_uid.is_empty():
		return {"ok": false, "error": "User ID is required for profile lookup."}
	var query: String = "select=id,handle,created_at&id=eq.%s&limit=1" % target_uid.uri_encode()
	var url: String = SupabaseConfig.rest_table_url(SupabaseConfig.TABLE_PROFILES, query, _env_override)
	var headers: PackedStringArray = SupabaseConfig.build_client_headers(_access_token, PackedStringArray(), _env_override)
	var resp: Dictionary = await _transport.request_async("GET", url, headers, "")
	return _apply_get_profile_response(resp)


func _apply_upsert_profile_response(resp: Dictionary, cleaned_handle: String) -> Dictionary:
	if not bool(resp.get("ok", false)):
		return {"ok": false, "status_code": int(resp.get("status_code", 0)), "error": str(resp.get("error", "Profile upsert failed."))}

	_handle = cleaned_handle
	save_persisted_session()
	var rows: Variant = resp.get("json", [])
	var profile: Dictionary = Dictionary(rows[0]).duplicate(true) if (rows is Array and not rows.is_empty()) else {"id": _user_id, "handle": cleaned_handle}
	return {"ok": true, "profile": profile}


func upsert_profile(raw_handle: String) -> Dictionary:
	if not is_authenticated():
		return {"ok": false, "error": "Must be signed in before creating or updating a profile."}
	var valid: Dictionary = validate_handle(raw_handle)
	if not bool(valid["ok"]):
		return valid
	var cleaned_handle: String = str(valid["handle"])

	var url: String = SupabaseConfig.rest_table_url(SupabaseConfig.TABLE_PROFILES, "on_conflict=id", _env_override)
	var extra := PackedStringArray(["Prefer: resolution=merge-duplicates,return=representation"])
	var headers: PackedStringArray = SupabaseConfig.build_client_headers(_access_token, extra, _env_override)
	var body: String = JSON.stringify({"id": _user_id, "handle": cleaned_handle})
	var resp: Dictionary = _transport.request("POST", url, headers, body)
	return _apply_upsert_profile_response(resp, cleaned_handle)


func upsert_profile_async(raw_handle: String) -> Dictionary:
	if not is_authenticated():
		return {"ok": false, "error": "Must be signed in before creating or updating a profile."}
	var valid: Dictionary = validate_handle(raw_handle)
	if not bool(valid["ok"]):
		return valid
	var cleaned_handle: String = str(valid["handle"])

	var url: String = SupabaseConfig.rest_table_url(SupabaseConfig.TABLE_PROFILES, "on_conflict=id", _env_override)
	var extra := PackedStringArray(["Prefer: resolution=merge-duplicates,return=representation"])
	var headers: PackedStringArray = SupabaseConfig.build_client_headers(_access_token, extra, _env_override)
	var body: String = JSON.stringify({"id": _user_id, "handle": cleaned_handle})
	var resp: Dictionary = await _transport.request_async("POST", url, headers, body)
	return _apply_upsert_profile_response(resp, cleaned_handle)


func _prepare_fetch_top_runs(level_id: String, mode: String, metric: String, limit: int) -> Dictionary:
	var canonical_id: String = LevelDefinitions.resolve_level_id(level_id)
	if canonical_id.is_empty():
		return {"ok": false, "error": "Unknown level_id '%s'." % level_id, "runs": []}

	var clean_mode: String = mode.strip_edges().to_lower()
	if not VALID_MODES.has(clean_mode):
		return {"ok": false, "error": "Unsupported mode '%s'." % mode, "runs": []}

	var clean_metric: String = metric.strip_edges().to_lower()
	if not METRIC_ORDER_MAP.has(clean_metric):
		return {"ok": false, "error": "Unsupported leaderboard metric '%s'." % metric, "runs": []}

	var clamped_limit: int = clampi(limit, 1, MAX_LIMIT)
	var select_cols: String = "id,user_id,handle,level_id,mode,seed,capability_mask,run_hash,score,fuel_used,avg_gas_per_tick,script_length,ticks_elapsed,verified,verification_status,created_at"
	var query: String = "select=%s&level_id=eq.%s&mode=eq.%s&verified=eq.true&verification_status=eq.verified&order=%s&limit=%d" % [
		select_cols,
		canonical_id.uri_encode(),
		clean_mode.uri_encode(),
		str(METRIC_ORDER_MAP[clean_metric]),
		clamped_limit,
	]
	return {
		"ok": true,
		"canonical_id": canonical_id,
		"clean_mode": clean_mode,
		"clean_metric": clean_metric,
		"url": SupabaseConfig.rest_table_url(SupabaseConfig.TABLE_LEADERBOARD_RUNS, query, _env_override),
		"headers": SupabaseConfig.build_client_headers(_access_token, PackedStringArray(), _env_override),
	}


func _apply_fetch_top_runs_response(resp: Dictionary, prep: Dictionary) -> Dictionary:
	if not bool(resp.get("ok", false)):
		return {"ok": false, "status_code": int(resp.get("status_code", 0)), "error": str(resp.get("error", "Leaderboard query failed.")), "runs": []}

	var rows: Variant = resp.get("json", [])
	if not (rows is Array):
		return {"ok": false, "error": "Malformed leaderboard query response.", "runs": []}

	var clean_runs: Array[Dictionary] = []
	for item in rows:
		if item is Dictionary:
			clean_runs.append(Dictionary(item).duplicate(true))

	return {
		"ok": true,
		"level_id": str(prep["canonical_id"]),
		"mode": str(prep["clean_mode"]),
		"metric": str(prep["clean_metric"]),
		"runs": clean_runs,
	}


func fetch_top_runs(
	level_id: String,
	mode: String,
	metric: String = METRIC_SCORE,
	limit: int = 25
) -> Dictionary:
	var prep: Dictionary = _prepare_fetch_top_runs(level_id, mode, metric, limit)
	if not bool(prep["ok"]):
		return prep
	var resp: Dictionary = _transport.request("GET", str(prep["url"]), prep["headers"], "")
	return _apply_fetch_top_runs_response(resp, prep)


func fetch_top_runs_async(
	level_id: String,
	mode: String,
	metric: String = METRIC_SCORE,
	limit: int = 25
) -> Dictionary:
	var prep: Dictionary = _prepare_fetch_top_runs(level_id, mode, metric, limit)
	if not bool(prep["ok"]):
		return prep
	var resp: Dictionary = await _transport.request_async("GET", str(prep["url"]), prep["headers"], "")
	return _apply_fetch_top_runs_response(resp, prep)


static func build_submission_payload(
	sim_summary: Dictionary,
	replay_record: Dictionary,
	handle: String,
	user_id: String
) -> Dictionary:
	if bool(sim_summary.get("is_sandbox", false)) or bool(replay_record.get("is_sandbox", false)):
		return {
			"ok": false,
			"error": "Sandbox runs are unranked and cannot be submitted to the leaderboard.",
		}
	var run_status: String = str(sim_summary.get("status", "")).strip_edges().to_upper()
	if run_status != Scoring.STATUS_LANDED:
		return {
			"ok": false,
			"error": "Only LANDED runs may be submitted to the leaderboard (got '%s')." % (run_status if not run_status.is_empty() else "UNKNOWN"),
		}

	var canonical_id: String = LevelDefinitions.resolve_level_id(str(sim_summary.get("level_id", replay_record.get("level_id", ""))))
	if canonical_id.is_empty():
		return {"ok": false, "error": "Cannot build submission: unknown level_id."}

	var clean_mode: String = str(sim_summary.get("mode", replay_record.get("mode", ""))).strip_edges().to_lower()
	if not VALID_MODES.has(clean_mode):
		return {"ok": false, "error": "Cannot build submission: unsupported mode '%s'." % clean_mode}

	var handle_check: Dictionary = validate_handle(handle)
	if not bool(handle_check["ok"]):
		return handle_check

	var clean_uid: String = user_id.strip_edges()
	if clean_uid.is_empty():
		return {"ok": false, "error": "Cannot build submission: missing user_id."}

	var run_seed: int = int(sim_summary.get("seed", replay_record.get("seed", -1)))
	if run_seed < 0:
		return {"ok": false, "error": "Cannot build submission: invalid negative seed."}

	var default_mask: int = CapabilityCatalog.DEFAULT_MASK if LevelDefinitions.is_v2_level(canonical_id) else CapabilityCatalog.ALL_MASK
	var cap_mask: int = int(sim_summary.get("capability_mask", replay_record.get("capability_mask", default_mask)))
	if not CapabilityCatalog.is_valid_mask(cap_mask):
		return {"ok": false, "error": "Cannot build submission: invalid capability_mask %d." % cap_mask}

	var run_hash: String = str(sim_summary.get("run_hash", sim_summary.get("hash", ""))).strip_edges()
	if run_hash.length() != 64:
		return {"ok": false, "error": "Cannot build submission: invalid run_hash."}

	var initial_fuel: float = float(sim_summary.get("initial_fuel", 100.0))
	var fuel_rem: float = float(sim_summary.get("fuel_remaining", sim_summary.get("fuel", 0.0)))
	var fuel_used: float = maxf(0.0, snappedf(initial_fuel - fuel_rem, 0.0001))
	var avg_gas: float = maxf(0.0, snappedf(float(sim_summary.get("avg_gas_per_tick", 0.0)), 0.0001))
	var script_len: int = maxi(0, int(sim_summary.get("script_instructions", 0))) if clean_mode == "autopilot" else 0
	var ticks_elapsed: int = maxi(0, int(sim_summary.get("tick", 0)))
	var score: int = clampi(int(sim_summary.get("score", 0)), 0, 1000)

	var payload: Dictionary = {
		"user_id": clean_uid,
		"handle": str(handle_check["handle"]),
		"level_id": canonical_id,
		"mode": clean_mode,
		"seed": run_seed,
		"capability_mask": cap_mask,
		"run_hash": run_hash,
		"score": score,
		"fuel_used": fuel_used,
		"avg_gas_per_tick": avg_gas,
		"script_length": script_len,
		"ticks_elapsed": ticks_elapsed,
		"verified": false,
		"verification_status": "pending",
	}

	if clean_mode == "autopilot":
		var script_src: String = str(replay_record.get("script_source", replay_record.get("script", "")))
		if script_src.strip_edges().is_empty():
			return {"ok": false, "error": "Autopilot submission requires non-empty script_source."}
		payload["script_source"] = script_src
		payload["manual_inputs"] = null
	else:
		var transitions: Array = []
		if replay_record.has("manual_inputs") and replay_record["manual_inputs"] is Array:
			transitions = replay_record["manual_inputs"]
		elif replay_record.has("input_log") and replay_record["input_log"] is Array:
			transitions = ReplayGhost.encode_manual_inputs(replay_record["input_log"])
		else:
			return {"ok": false, "error": "Manual submission requires manual_inputs or input_log array."}
		payload["script_source"] = null
		payload["manual_inputs"] = transitions

	return {"ok": true, "payload": payload}


func _prepare_submit_pending_run(run_payload: Dictionary) -> Dictionary:
	if not is_authenticated():
		return {"ok": false, "error": "Must be signed in before submitting a leaderboard run."}

	var payload: Dictionary = run_payload.duplicate(true)
	var clean_mode: String = str(payload.get("mode", "")).strip_edges().to_lower()
	if not VALID_MODES.has(clean_mode):
		return {"ok": false, "error": "Unsupported mode '%s'." % str(payload.get("mode", ""))}
	if clean_mode == "autopilot" and str(payload.get("script_source", "")).strip_edges().is_empty():
		return {"ok": false, "error": "Autopilot submission requires non-empty script_source."}
	if clean_mode == "manual" and not (payload.get("manual_inputs", null) is Array):
		return {"ok": false, "error": "Manual submission requires manual_inputs array."}

	# Client-side hygiene: always force pending & unverified and bind active user_id
	payload["user_id"] = _user_id
	if str(payload.get("handle", "")).strip_edges().is_empty() and not _handle.is_empty():
		payload["handle"] = _handle
	payload["verified"] = false
	payload["verification_status"] = "pending"

	var url: String = SupabaseConfig.rest_table_url(SupabaseConfig.TABLE_LEADERBOARD_RUNS, "", _env_override)
	var extra := PackedStringArray(["Prefer: return=representation"])
	var headers: PackedStringArray = SupabaseConfig.build_client_headers(_access_token, extra, _env_override)
	return {
		"ok": true,
		"url": url,
		"headers": headers,
		"payload": payload,
	}


func _apply_submit_pending_run_response(resp: Dictionary, payload: Dictionary) -> Dictionary:
	if not bool(resp.get("ok", false)):
		return {"ok": false, "status_code": int(resp.get("status_code", 0)), "error": str(resp.get("error", "Run submission failed."))}

	var rows: Variant = resp.get("json", [])
	var created: Dictionary = Dictionary(rows[0]).duplicate(true) if (rows is Array and not rows.is_empty()) else payload
	return {"ok": true, "run": created}


func submit_pending_run(run_payload: Dictionary) -> Dictionary:
	var prep: Dictionary = _prepare_submit_pending_run(run_payload)
	if not bool(prep["ok"]):
		return prep
	var resp: Dictionary = _transport.request("POST", str(prep["url"]), prep["headers"], JSON.stringify(prep["payload"]))
	return _apply_submit_pending_run_response(resp, prep["payload"])


func submit_pending_run_async(run_payload: Dictionary) -> Dictionary:
	var prep: Dictionary = _prepare_submit_pending_run(run_payload)
	if not bool(prep["ok"]):
		return prep
	var resp: Dictionary = await _transport.request_async("POST", str(prep["url"]), prep["headers"], JSON.stringify(prep["payload"]))
	return _apply_submit_pending_run_response(resp, prep["payload"])
