extends RefCounted

const CapabilityCatalog = preload("res://core/progression/capability_catalog.gd")
const LeaderboardVerifier = preload("res://core/network/leaderboard_verifier.gd")
const ReplayGhost = preload("res://core/sim/replay_ghost.gd")
const Scoring = preload("res://core/sim/scoring.gd")
const SimState = preload("res://core/sim/simulation_state.gd")
const SupabaseConfig = preload("res://core/network/supabase_config.gd")
const SupabaseLeaderboardClient = preload("res://core/network/supabase_leaderboard_client.gd")
const SupabaseTransport = preload("res://core/network/supabase_transport.gd")

const E01_AUTOPILOT: String = """
fn on_tick() {
	let target_vx = clamp(dx_to_pad * 0.14, -22.0, 22.0)
	let vx_err = target_vx - vx
	let right_cmd = clamp(vx_err * 0.15, 0.0, 1.0)
	let left_cmd = clamp(-vx_err * 0.15, 0.0, 1.0)
	let target_vy = -12.0
	if altitude < 180.0 {
		target_vy = -5.5
	}
	if altitude < 70.0 {
		target_vy = -2.2
	}
	let hover = (-gravity * mass) / max_thrust_up
	let up_cmd = clamp(hover + (target_vy - vy) * 0.18, 0.0, 1.0)
	let rot_err = -angle * 0.06 - angular_vel * 0.05
	let cw_cmd = clamp(rot_err, 0.0, 1.0)
	let ccw_cmd = clamp(-rot_err, 0.0, 1.0)
	set_thrust(up_cmd, left_cmd, right_cmd, cw_cmd, ccw_cmd)
}
"""

var _failures: Array[String] = []
var _tests_run: int = 0


func run_all() -> Dictionary:
	_failures.clear()
	_tests_run = 0

	_run_test("supabase_config_defaults_env_overrides_and_schema_sql_contract", Callable(self, "_test_supabase_config_defaults_env_overrides_and_schema_sql_contract"))
	_run_test("anonymous_signin_session_refresh_and_profile_crud_negative_paths", Callable(self, "_test_anonymous_signin_session_refresh_and_profile_crud_negative_paths"))
	_run_test("pending_run_submission_autopilot_manual_and_rls_isolation", Callable(self, "_test_pending_run_submission_autopilot_manual_and_rls_isolation"))
	_run_test("headless_verifier_verifies_legit_runs_and_rejects_tampered_payloads", Callable(self, "_test_headless_verifier_verifies_legit_runs_and_rejects_tampered_payloads"))
	_run_test("fetch_top_runs_partitioned_by_level_mode_and_four_ranked_metrics", Callable(self, "_test_fetch_top_runs_partitioned_by_level_mode_and_four_ranked_metrics"))
	_run_test("persistent_auth_refresh_avoids_409_and_non_landed_submission_rejected", Callable(self, "_test_persistent_auth_refresh_avoids_409_and_non_landed_submission_rejected"))

	return {
		"tests_run": _tests_run,
		"failures": _failures.duplicate(),
	}


func _run_test(name: String, fn: Callable) -> void:
	_tests_run += 1
	var before: int = _failures.size()
	fn.call()
	if _failures.size() == before:
		print("[TIER1][SUPA] PASS: " + name)
	else:
		printerr("[TIER1][SUPA] FAIL: " + name)


func _assert_true(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)


func _assert_eq(actual: Variant, expected: Variant, msg: String) -> void:
	if actual != expected:
		_failures.append("%s: expected '%s', got '%s'" % [msg, str(expected), str(actual)])


func _run_autopilot_e01() -> Dictionary:
	var sim = SimState.new()
	var sres: Dictionary = sim.start("E01", 101, E01_AUTOPILOT, CapabilityCatalog.ALL_MASK)
	_assert_true(bool(sres["ok"]), "E01 autopilot start for leaderboard test")
	var steps: int = 0
	while sim.status == Scoring.STATUS_RUNNING and steps < 7200:
		sim.step_with_script()
		steps += 1
	_assert_eq(sim.status, Scoring.STATUS_LANDED, "E01 autopilot run must land")
	return {
		"summary": sim.get_summary(),
		"replay": ReplayGhost.build_replay_record(sim, false),
	}


func _run_manual_landing_e01() -> Dictionary:
	# Generate a genuine deterministic manual landing by capturing discrete manual-like
	# inputs that guide the lander cleanly onto E01's pad, then replaying those exact commands
	# in a pure manual SimState run.
	var pilot = SimState.new()
	_assert_true(bool(pilot.start("E01", 101, "")["ok"]), "Manual E01 run start")
	var steps: int = 0
	while pilot.status == Scoring.STATUS_RUNNING and steps < 7200:
		var tel: Dictionary = pilot._sample_telemetry()
		var dx: float = float(tel["dx_to_pad"])
		var vx: float = float(tel["vx"])
		var vy: float = float(tel["vy"])
		var alt: float = float(tel["altitude"])
		var target_vx: float = clampf(dx * 0.14, -20.0, 20.0)
		var target_vy: float = -10.0 if alt >= 160.0 else (-4.5 if alt >= 55.0 else -1.8)
		var up_on: bool = vy < target_vy
		var right_on: bool = (target_vx - vx) > 1.2
		var left_on: bool = (vx - target_vx) > 1.2
		var fine: bool = alt < 80.0 and absf(dx) < 35.0
		var scale: float = 0.25 if fine else 1.0
		pilot.step_with_command({
			"up": scale if up_on else 0.0,
			"left": scale if left_on else 0.0,
			"right": scale if right_on else 0.0,
			"cw": 0.0,
			"ccw": 0.0,
		})
		steps += 1
	_assert_eq(pilot.status, Scoring.STATUS_LANDED, "Manual E01 run must land cleanly")
	return {
		"summary": pilot.get_summary(),
		"replay": ReplayGhost.build_replay_record(pilot, false),
	}


func _test_supabase_config_defaults_env_overrides_and_schema_sql_contract() -> void:
	# Arrange & Act: Default public config values and env override precedence
	var default_url: String = SupabaseConfig.get_supabase_url({"SUPABASE_URL": ""})
	var default_pub: String = SupabaseConfig.get_publishable_key({"SUPABASE_PUBLISHABLE_KEY": ""})
	var override_url: String = SupabaseConfig.get_supabase_url({"SUPABASE_URL": "https://override.supabase.co/"})
	var override_pub: String = SupabaseConfig.get_publishable_key({"SUPABASE_PUBLISHABLE_KEY": "sb_publishable_custom"})
	var override_anon: String = SupabaseConfig.get_publishable_key({"SUPABASE_ANON_KEY": "sb_anon_custom"})
	var empty_svc: String = SupabaseConfig.get_service_role_key({"SUPABASE_SERVICE_ROLE_KEY": ""})
	var env_svc: String = SupabaseConfig.get_service_role_key({"SUPABASE_SERVICE_ROLE_KEY": "svc_from_env"})

	# Assert
	_assert_eq(default_url, "https://xhvedmqpxvdkodxiptvc.supabase.co", "Default Supabase URL must match project URL")
	_assert_eq(default_pub, "sb_publishable_60Ju_YC-3Ti9i9V6hEUbVg_BkYQuVqY", "Default publishable key must match configured key")
	_assert_eq(override_url, "https://override.supabase.co", "SUPABASE_URL override must strip trailing slash")
	_assert_eq(override_pub, "sb_publishable_custom", "SUPABASE_PUBLISHABLE_KEY override must take precedence")
	_assert_eq(override_anon, "sb_anon_custom", "SUPABASE_ANON_KEY override must be supported")
	_assert_eq(empty_svc, "", "Service role key must default to empty string when unset")
	_assert_eq(env_svc, "svc_from_env", "Service role key must read from env override")

	# Verify canonical schema SQL file exists and declares tables + RLS policies
	var schema_path: String = "res://supabase/schema.sql"
	_assert_true(FileAccess.file_exists(schema_path), "supabase/schema.sql must exist in repo")
	var f: FileAccess = FileAccess.open(schema_path, FileAccess.READ)
	var sql: String = f.get_as_text() if f != null else ""
	if f != null:
		f.close()
	for expected_token in [
		"create table if not exists public.profiles",
		"create table if not exists public.leaderboard_runs",
		"alter table public.profiles enable row level security",
		"alter table public.leaderboard_runs enable row level security",
		"verification_status",
		"capability_mask",
		"script_source",
		"manual_inputs",
		"enforce_pending_leaderboard_run",
	]:
		_assert_true(sql.contains(expected_token), "schema.sql missing expected definition: %s" % expected_token)


func _test_anonymous_signin_session_refresh_and_profile_crud_negative_paths() -> void:
	# Arrange
	var transport = SupabaseTransport.MockTransport.new()
	var client = SupabaseLeaderboardClient.new(transport)

	# Negative: unauthenticated profile upsert rejected client-side
	var unauth_profile: Dictionary = client.upsert_profile("pilot_one")
	_assert_true(not bool(unauth_profile["ok"]), "Unauthenticated profile upsert must fail")

	# Act: Anonymous sign-in + session refresh
	var auth_res: Dictionary = client.sign_in_anonymously()
	_assert_true(bool(auth_res["ok"]), "Anonymous sign-in must succeed")
	_assert_true(client.is_authenticated(), "Client must be authenticated after anonymous sign-in")
	var uid_1: String = str(auth_res["user_id"])
	var token_1: String = str(auth_res["access_token"])

	var ref_res: Dictionary = client.refresh_session()
	_assert_true(bool(ref_res["ok"]), "Session refresh must succeed")
	_assert_eq(str(ref_res["user_id"]), uid_1, "Refreshed session must preserve user_id")
	_assert_true(str(ref_res["access_token"]) != token_1, "Refreshed access token must rotate")

	# Negative handle checks
	_assert_true(not bool(client.upsert_profile("a")["ok"]), "Too-short handle must fail validation")
	_assert_true(not bool(client.upsert_profile("bad handle!")["ok"]), "Invalid handle characters must fail validation")

	# Valid profile creation & lookup
	var create_prof: Dictionary = client.upsert_profile("Ace_Pilot-01")
	_assert_true(bool(create_prof["ok"]), "Valid profile upsert must succeed")
	var lookup: Dictionary = client.get_profile()
	_assert_true(bool(lookup["ok"]) and bool(lookup["found"]), "Profile lookup must find created profile")
	_assert_eq(str(lookup["profile"]["handle"]), "Ace_Pilot-01", "Profile handle must round-trip")

	# Duplicate handle collision from a second anonymous user -> 409 conflict
	var client2 = SupabaseLeaderboardClient.new(transport)
	_assert_true(bool(client2.sign_in_anonymously()["ok"]), "Second anonymous user sign-in")
	var dup_prof: Dictionary = client2.upsert_profile("Ace_Pilot-01")
	_assert_true(not bool(dup_prof["ok"]), "Duplicate handle must be rejected")
	_assert_eq(int(dup_prof["status_code"]), 409, "Duplicate handle should return HTTP 409")

	# Transport failure handling
	transport.force_network_error = "offline simulated"
	var offline_res: Dictionary = client2.fetch_top_runs("E01", "autopilot", "score")
	_assert_true(not bool(offline_res["ok"]), "Network error must fail loudly with ok=false")
	transport.force_network_error = ""


func _test_pending_run_submission_autopilot_manual_and_rls_isolation() -> void:
	# Arrange
	var transport = SupabaseTransport.MockTransport.new()
	var client = SupabaseLeaderboardClient.new(transport)
	_assert_true(bool(client.sign_in_anonymously()["ok"]), "Sign-in for submission test")
	_assert_true(bool(client.upsert_profile("Pilot_Sub")["ok"]), "Create profile for submission test")
	var uid: String = str(client.get_session()["user_id"])

	var auto_run: Dictionary = _run_autopilot_e01()
	var man_run: Dictionary = _run_manual_landing_e01()

	# Act: Build & submit both autopilot and manual runs (attempting to spoof verified=true!)
	var auto_built: Dictionary = SupabaseLeaderboardClient.build_submission_payload(auto_run["summary"], auto_run["replay"], "Pilot_Sub", uid)
	_assert_true(bool(auto_built["ok"]), "Build autopilot submission payload")
	var spoofed_auto: Dictionary = auto_built["payload"]
	spoofed_auto["verified"] = true
	spoofed_auto["verification_status"] = "verified"
	var auto_sub: Dictionary = client.submit_pending_run(spoofed_auto)
	_assert_true(bool(auto_sub["ok"]), "Submit autopilot pending run")

	var man_built: Dictionary = SupabaseLeaderboardClient.build_submission_payload(man_run["summary"], man_run["replay"], "Pilot_Sub", uid)
	_assert_true(bool(man_built["ok"]), "Build manual submission payload")
	var man_sub: Dictionary = client.submit_pending_run(man_built["payload"])
	_assert_true(bool(man_sub["ok"]), "Submit manual pending run")

	# Assert: Both runs are forced to verified=false, verification_status='pending'
	_assert_true(not bool(auto_sub["run"]["verified"]), "Client cannot self-certify autopilot run")
	_assert_eq(str(auto_sub["run"]["verification_status"]), "pending", "Autopilot submission must start pending")
	_assert_true(not bool(man_sub["run"]["verified"]), "Client cannot self-certify manual run")
	_assert_eq(str(man_sub["run"]["verification_status"]), "pending", "Manual submission must start pending")
	_assert_true(man_sub["run"]["manual_inputs"] is Array and man_sub["run"]["manual_inputs"].size() > 0, "Manual run must persist compact manual_inputs")

	# Public verified query from another anonymous viewer must NOT expose pending runs
	var viewer = SupabaseLeaderboardClient.new(transport)
	var public_auto: Dictionary = viewer.fetch_top_runs("E01", "autopilot", "score")
	var public_man: Dictionary = viewer.fetch_top_runs("E01", "manual", "score")
	_assert_true(bool(public_auto["ok"]) and public_auto["runs"].is_empty(), "Pending autopilot runs must not appear on verified leaderboard")
	_assert_true(bool(public_man["ok"]) and public_man["runs"].is_empty(), "Pending manual runs must not appear on verified leaderboard")

	# Negative submission checks
	var missing_script: Dictionary = client.submit_pending_run({"level_id": "E01", "mode": "autopilot", "script_source": ""})
	_assert_true(not bool(missing_script["ok"]), "Autopilot submission with empty script_source must fail")
	var missing_inputs: Dictionary = client.submit_pending_run({"level_id": "E01", "mode": "manual"})
	_assert_true(not bool(missing_inputs["ok"]), "Manual submission without manual_inputs must fail")


func _test_headless_verifier_verifies_legit_runs_and_rejects_tampered_payloads() -> void:
	# Arrange
	var transport = SupabaseTransport.MockTransport.new()
	var client = SupabaseLeaderboardClient.new(transport)
	_assert_true(bool(client.sign_in_anonymously()["ok"]), "Sign-in for verifier test")
	_assert_true(bool(client.upsert_profile("Verifier_Pilot")["ok"]), "Profile for verifier test")
	var uid: String = str(client.get_session()["user_id"])

	var auto_run: Dictionary = _run_autopilot_e01()
	var man_run: Dictionary = _run_manual_landing_e01()

	# 1) Legit autopilot run
	var p1: Dictionary = SupabaseLeaderboardClient.build_submission_payload(auto_run["summary"], auto_run["replay"], "Verifier_Pilot", uid)["payload"]
	var r1: Dictionary = client.submit_pending_run(p1)["run"]

	# 2) Legit manual run
	var p2: Dictionary = SupabaseLeaderboardClient.build_submission_payload(man_run["summary"], man_run["replay"], "Verifier_Pilot", uid)["payload"]
	var r2: Dictionary = client.submit_pending_run(p2)["run"]

	# 3) Tampered score run
	var p3: Dictionary = p1.duplicate(true)
	p3["score"] = mini(1000, int(p1["score"]) + 50)
	var r3: Dictionary = client.submit_pending_run(p3)["run"]

	# 4) Tampered fuel_used run
	var p4: Dictionary = p1.duplicate(true)
	p4["fuel_used"] = maxf(0.0, float(p1["fuel_used"]) - 15.0)
	var r4: Dictionary = client.submit_pending_run(p4)["run"]

	# 5) Tampered script_length run
	var p5: Dictionary = p1.duplicate(true)
	p5["script_length"] = int(p1["script_length"]) + 7
	var r5: Dictionary = client.submit_pending_run(p5)["run"]

	# Negative: Verifier fails loudly when SUPABASE_SERVICE_ROLE_KEY is missing
	var missing_key_verifier = LeaderboardVerifier.new(transport, {"SUPABASE_SERVICE_ROLE_KEY": ""})
	var missing_res: Dictionary = missing_key_verifier.process_pending_runs(50, false)
	_assert_true(not bool(missing_res["ok"]), "Verifier must fail loudly when SUPABASE_SERVICE_ROLE_KEY is empty")

	# Act: Run authoritative headless verifier with service_role key
	var env := {
		"SUPABASE_URL": SupabaseConfig.DEFAULT_SUPABASE_URL,
		"SUPABASE_SERVICE_ROLE_KEY": SupabaseTransport.MockTransport.MOCK_SERVICE_ROLE_KEY,
	}
	var verifier = LeaderboardVerifier.new(transport, env)
	var proc_res: Dictionary = verifier.process_pending_runs(50, false)

	# Assert
	_assert_true(bool(proc_res["ok"]), "Verifier batch run must succeed: %s" % str(proc_res.get("error", "")))
	_assert_eq(int(proc_res["processed"]), 5, "Verifier must process all 5 pending runs")
	_assert_eq(int(proc_res["verified_count"]), 2, "Exactly 2 legit runs (autopilot + manual) must be verified")
	_assert_eq(int(proc_res["rejected_count"]), 3, "Exactly 3 tampered runs must be rejected")

	var status_by_id: Dictionary = {}
	for item in proc_res["results"]:
		status_by_id[str(item["id"])] = str(item["verification_status"])
	_assert_eq(str(status_by_id.get(str(r1["id"]), "")), "verified", "Legit autopilot run must be verified")
	_assert_eq(str(status_by_id.get(str(r2["id"]), "")), "verified", "Legit manual run must be verified")
	_assert_eq(str(status_by_id.get(str(r3["id"]), "")), "rejected", "Tampered score run must be rejected")
	_assert_eq(str(status_by_id.get(str(r4["id"]), "")), "rejected", "Tampered fuel_used run must be rejected")
	_assert_eq(str(status_by_id.get(str(r5["id"]), "")), "rejected", "Tampered script_length run must be rejected")

	# Public verified leaderboard now returns ONLY the 1 verified autopilot run and 1 verified manual run
	var viewer = SupabaseLeaderboardClient.new(transport)
	var board_auto: Dictionary = viewer.fetch_top_runs("E01", "autopilot", "score")
	var board_man: Dictionary = viewer.fetch_top_runs("E01", "manual", "score")
	_assert_eq(board_auto["runs"].size(), 1, "Verified autopilot board must contain exactly 1 verified run")
	_assert_eq(board_man["runs"].size(), 1, "Verified manual board must contain exactly 1 verified run")


func _test_fetch_top_runs_partitioned_by_level_mode_and_four_ranked_metrics() -> void:
	# Arrange: Seed verified rows across E01 autopilot, E01 manual, and E02 autopilot
	var transport = SupabaseTransport.MockTransport.new()
	var svc_headers: PackedStringArray = SupabaseConfig.build_service_role_headers(
		PackedStringArray(),
		{"SUPABASE_SERVICE_ROLE_KEY": SupabaseTransport.MockTransport.MOCK_SERVICE_ROLE_KEY}
	)
	var uid: String = "00000000-0000-4000-8000-000000000099"
	transport.profiles[uid] = {"id": uid, "handle": "Bench_Pilot", "created_at": "2026-12-08T00:00:00Z"}

	var url: String = SupabaseConfig.rest_table_url(SupabaseConfig.TABLE_LEADERBOARD_RUNS)
	var dummy_hash: String = "a".repeat(64)
	var seed_rows: Array[Dictionary] = [
		{"user_id": uid, "handle": "high_score", "level_id": "E01", "mode": "autopilot", "seed": 101, "capability_mask": 255, "script_source": "fn on_tick(){}", "manual_inputs": null, "run_hash": dummy_hash, "score": 950, "fuel_used": 40.0, "avg_gas_per_tick": 180.0, "script_length": 120, "ticks_elapsed": 800, "verified": true, "verification_status": "verified"},
		{"user_id": uid, "handle": "low_fuel", "level_id": "E01", "mode": "autopilot", "seed": 101, "capability_mask": 255, "script_source": "fn on_tick(){}", "manual_inputs": null, "run_hash": dummy_hash, "score": 820, "fuel_used": 18.5, "avg_gas_per_tick": 210.0, "script_length": 140, "ticks_elapsed": 950, "verified": true, "verification_status": "verified"},
		{"user_id": uid, "handle": "low_gas", "level_id": "E01", "mode": "autopilot", "seed": 101, "capability_mask": 255, "script_source": "fn on_tick(){}", "manual_inputs": null, "run_hash": dummy_hash, "score": 800, "fuel_used": 32.0, "avg_gas_per_tick": 65.0, "script_length": 95, "ticks_elapsed": 900, "verified": true, "verification_status": "verified"},
		{"user_id": uid, "handle": "short_code", "level_id": "E01", "mode": "autopilot", "seed": 101, "capability_mask": 255, "script_source": "fn on_tick(){}", "manual_inputs": null, "run_hash": dummy_hash, "score": 780, "fuel_used": 35.0, "avg_gas_per_tick": 110.0, "script_length": 42, "ticks_elapsed": 910, "verified": true, "verification_status": "verified"},
		{"user_id": uid, "handle": "e01_manual", "level_id": "E01", "mode": "manual", "seed": 101, "capability_mask": 1, "script_source": null, "manual_inputs": [], "run_hash": dummy_hash, "score": 990, "fuel_used": 10.0, "avg_gas_per_tick": 0.0, "script_length": 0, "ticks_elapsed": 700, "verified": true, "verification_status": "verified"},
		{"user_id": uid, "handle": "e02_auto", "level_id": "E02", "mode": "autopilot", "seed": 102, "capability_mask": 255, "script_source": "fn on_tick(){}", "manual_inputs": null, "run_hash": dummy_hash, "score": 999, "fuel_used": 5.0, "avg_gas_per_tick": 10.0, "script_length": 10, "ticks_elapsed": 500, "verified": true, "verification_status": "verified"},
	]
	for r in seed_rows:
		var ins: Dictionary = transport.request("POST", url, svc_headers, JSON.stringify(r))
		_assert_true(bool(ins["ok"]), "Seed row insert should succeed")

	var client = SupabaseLeaderboardClient.new(transport)

	# Act & Assert: Partition isolation & ranking order across all 4 metrics on (E01, autopilot)
	var by_score: Dictionary = client.fetch_top_runs("E01", "autopilot", SupabaseLeaderboardClient.METRIC_SCORE, 10)
	var by_fuel: Dictionary = client.fetch_top_runs("E01", "autopilot", SupabaseLeaderboardClient.METRIC_FUEL_USED, 10)
	var by_gas: Dictionary = client.fetch_top_runs("E01", "autopilot", SupabaseLeaderboardClient.METRIC_AVG_GAS, 10)
	var by_len: Dictionary = client.fetch_top_runs("E01", "autopilot", SupabaseLeaderboardClient.METRIC_SCRIPT_LENGTH, 10)

	_assert_eq(by_score["runs"].size(), 4, "E01 autopilot partition must return strictly 4 rows (excluding E01 manual & E02)")
	_assert_eq(str(by_score["runs"][0]["handle"]), "high_score", "score metric must rank highest score first")
	_assert_eq(str(by_fuel["runs"][0]["handle"]), "low_fuel", "fuel_used metric must rank lowest fuel_used first")
	_assert_eq(str(by_gas["runs"][0]["handle"]), "low_gas", "avg_gas_per_tick metric must rank lowest avg_gas first")
	_assert_eq(str(by_len["runs"][0]["handle"]), "short_code", "script_length metric must rank shortest script first")

	# Negative query validation
	_assert_true(not bool(client.fetch_top_runs("E01", "autopilot", "invalid_metric")["ok"]), "Unsupported metric must fail")
	_assert_true(not bool(client.fetch_top_runs("E01", "turbo", "score")["ok"]), "Unsupported mode must fail")
	_assert_true(not bool(client.fetch_top_runs("UNKNOWN_99", "autopilot", "score")["ok"]), "Unknown level_id must fail")


func _test_persistent_auth_refresh_avoids_409_and_non_landed_submission_rejected() -> void:
	# Arrange: Isolated persistent auth store file
	var auth_path: String = "user://test_tier1_supabase_auth_%d.json" % Time.get_ticks_usec()
	if FileAccess.file_exists(auth_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(auth_path))

	var transport = SupabaseTransport.MockTransport.new()
	var client1 = SupabaseLeaderboardClient.new(transport, {}, auth_path, true)

	# Act 1: First session signs in anonymously, claims handle "Persistent_Ace", and persists tokens
	var s1: Dictionary = client1.ensure_session()
	_assert_true(bool(s1["ok"]), "Initial ensure_session() must sign in anonymously")
	var orig_uid: String = str(s1["user_id"])
	var p1: Dictionary = client1.upsert_profile("Persistent_Ace")
	_assert_true(bool(p1["ok"]), "Initial profile upsert for Persistent_Ace must succeed")
	_assert_true(FileAccess.file_exists(auth_path), "Auth session must persist to user:// auth file")

	# Simulate expired access token on reload by rewriting expires_at in the past
	var s1_data: Dictionary = client1.get_session()
	client1.set_session(orig_uid, str(s1_data["access_token"]), str(s1_data["refresh_token"]), "Persistent_Ace", 1)

	# Act 2: Reload fresh client from same auth file -> ensure_session() must refresh instead of creating new anon user
	var client2 = SupabaseLeaderboardClient.new(transport, {}, auth_path, true)
	var s2: Dictionary = client2.ensure_session()
	var p2: Dictionary = client2.upsert_profile("Persistent_Ace")

	# Assert 1: Same user_id preserved, refreshed=true, and handle re-upsert avoids HTTP 409 conflict
	_assert_true(bool(s2["ok"]), "Reloaded ensure_session() must succeed")
	_assert_true(bool(s2.get("refreshed", false)), "Expired persisted session must refresh via refresh_token")
	_assert_eq(str(s2["user_id"]), orig_uid, "Refreshed session must preserve original user_id")
	_assert_true(bool(p2["ok"]), "Re-upserting saved handle after reload must NOT hit HTTP 409 conflict: %s" % str(p2.get("error", "")))

	# Act & Assert 2: build_submission_payload() rejects non-LANDED runs (DESTROYED, ABORTED, RUNNING)
	var run_data: Dictionary = _run_autopilot_e01()
	for bad_status in [Scoring.STATUS_DESTROYED, Scoring.STATUS_ABORTED, Scoring.STATUS_RUNNING]:
		var bad_summary: Dictionary = run_data["summary"].duplicate(true)
		bad_summary["status"] = bad_status
		var built_bad: Dictionary = SupabaseLeaderboardClient.build_submission_payload(bad_summary, run_data["replay"], "Persistent_Ace", orig_uid)
		_assert_true(not bool(built_bad["ok"]), "build_submission_payload() must reject non-LANDED status '%s'" % bad_status)

	# Act & Assert 3: AsyncHttpTransport reports is_async()=true and refuses blocking sync request()
	var async_tr = SupabaseTransport.AsyncHttpTransport.new(null)
	_assert_true(async_tr.is_async(), "AsyncHttpTransport must report is_async() == true")
	var sync_err: Dictionary = async_tr.request("GET", "https://example.com", PackedStringArray())
	_assert_true(not bool(sync_err["ok"]), "AsyncHttpTransport.request() must reject synchronous blocking calls")

	if FileAccess.file_exists(auth_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(auth_path))
