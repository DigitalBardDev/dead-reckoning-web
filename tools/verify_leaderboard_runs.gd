extends SceneTree

# Headless CLI entrypoint for authoritative Supabase leaderboard replay verification.
# Usage:
#   SUPABASE_URL=... SUPABASE_SERVICE_ROLE_KEY=... godot --headless --path . --script res://tools/verify_leaderboard_runs.gd [-- --limit=50 --dry-run]

const LeaderboardVerifier = preload("res://core/network/leaderboard_verifier.gd")
const SupabaseConfig = preload("res://core/network/supabase_config.gd")

var _ran: bool = false


func _process(_delta: float) -> bool:
	if _ran:
		return true
	_ran = true

	var limit: int = 50
	var dry_run: bool = false
	for arg in OS.get_cmdline_user_args():
		if arg == "--dry-run":
			dry_run = true
		elif arg.begins_with("--limit="):
			limit = clampi(int(arg.substr(8)), 1, 200)

	var url: String = SupabaseConfig.get_supabase_url()
	var svc_key: String = SupabaseConfig.get_service_role_key()
	if url.is_empty() or svc_key.is_empty():
		printerr("[VERIFY_LB] ERROR: SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY environment variables are required.")
		quit(1)
		return true

	var verifier = LeaderboardVerifier.new()
	var res: Dictionary = verifier.process_pending_runs(limit, dry_run)
	if not bool(res.get("ok", false)):
		printerr("[VERIFY_LB] FAIL: %s" % str(res.get("error", "Verification failed.")))
		quit(1)
		return true

	print("[VERIFY_LB] PASS: processed=%d verified=%d rejected=%d dry_run=%s" % [
		int(res["processed"]),
		int(res["verified_count"]),
		int(res["rejected_count"]),
		str(dry_run),
	])
	for item in res.get("results", []):
		print("[VERIFY_LB]   run=%s level=%s mode=%s status=%s" % [
			str(item["id"]),
			str(item["level_id"]),
			str(item["mode"]),
			str(item["verification_status"]),
		])
	quit(0)
	return true
