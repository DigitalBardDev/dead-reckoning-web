extends RefCounted

# Single public Supabase client configuration module with optional environment overrides.
# Service-role credentials are never hardcoded and are only read from environment variables.

const DEFAULT_SUPABASE_URL: String = "https://xhvedmqpxvdkodxiptvc.supabase.co"
const DEFAULT_PUBLISHABLE_KEY: String = "sb_publishable_60Ju_YC-3Ti9i9V6hEUbVg_BkYQuVqY"

const ENV_SUPABASE_URL: String = "SUPABASE_URL"
const ENV_ANON_KEY: String = "SUPABASE_ANON_KEY"
const ENV_PUBLISHABLE_KEY: String = "SUPABASE_PUBLISHABLE_KEY"
const ENV_SERVICE_ROLE_KEY: String = "SUPABASE_SERVICE_ROLE_KEY"

const TABLE_PROFILES: String = "profiles"
const TABLE_LEADERBOARD_RUNS: String = "leaderboard_runs"


static func _get_web_runtime_value(key: String) -> String:
	if not OS.has_feature("web"):
		return ""
	if key != ENV_SUPABASE_URL and key != ENV_ANON_KEY and key != ENV_PUBLISHABLE_KEY:
		return ""
	var js: String = "(function(){var c=window.__DEAD_RECKONING_CONFIG__;return (c&&typeof c['%s']==='string')?c['%s']:'';})()" % [key, key]
	var val: Variant = JavaScriptBridge.eval(js, true)
	return str(val).strip_edges() if val != null else ""


static func get_supabase_url(env_override: Dictionary = {}) -> String:
	var candidate: String = ""
	if env_override.has(ENV_SUPABASE_URL):
		candidate = str(env_override[ENV_SUPABASE_URL]).strip_edges()
	if candidate.is_empty():
		candidate = OS.get_environment(ENV_SUPABASE_URL).strip_edges()
	if candidate.is_empty():
		candidate = _get_web_runtime_value(ENV_SUPABASE_URL)
	if candidate.is_empty():
		candidate = DEFAULT_SUPABASE_URL
	while candidate.ends_with("/"):
		candidate = candidate.substr(0, candidate.length() - 1)
	return candidate


static func get_publishable_key(env_override: Dictionary = {}) -> String:
	var candidate: String = ""
	if env_override.has(ENV_PUBLISHABLE_KEY):
		candidate = str(env_override[ENV_PUBLISHABLE_KEY]).strip_edges()
	if candidate.is_empty() and env_override.has(ENV_ANON_KEY):
		candidate = str(env_override[ENV_ANON_KEY]).strip_edges()
	if candidate.is_empty():
		candidate = OS.get_environment(ENV_PUBLISHABLE_KEY).strip_edges()
	if candidate.is_empty():
		candidate = OS.get_environment(ENV_ANON_KEY).strip_edges()
	if candidate.is_empty():
		candidate = _get_web_runtime_value(ENV_PUBLISHABLE_KEY)
	if candidate.is_empty():
		candidate = _get_web_runtime_value(ENV_ANON_KEY)
	if candidate.is_empty():
		candidate = DEFAULT_PUBLISHABLE_KEY
	return candidate


static func get_service_role_key(env_override: Dictionary = {}) -> String:
	if env_override.has(ENV_SERVICE_ROLE_KEY):
		return str(env_override[ENV_SERVICE_ROLE_KEY]).strip_edges()
	return OS.get_environment(ENV_SERVICE_ROLE_KEY).strip_edges()


static func auth_signup_url(env_override: Dictionary = {}) -> String:
	return "%s/auth/v1/signup" % get_supabase_url(env_override)


static func auth_token_refresh_url(env_override: Dictionary = {}) -> String:
	return "%s/auth/v1/token?grant_type=refresh_token" % get_supabase_url(env_override)


static func rest_table_url(table_name: String, query: String = "", env_override: Dictionary = {}) -> String:
	var base: String = "%s/rest/v1/%s" % [get_supabase_url(env_override), table_name]
	if query.strip_edges().is_empty():
		return base
	return "%s?%s" % [base, query]


static func build_client_headers(
	access_token: String = "",
	extra_headers: PackedStringArray = PackedStringArray(),
	env_override: Dictionary = {}
) -> PackedStringArray:
	var pub_key: String = get_publishable_key(env_override)
	var bearer: String = access_token.strip_edges() if not access_token.strip_edges().is_empty() else pub_key
	var headers := PackedStringArray([
		"apikey: %s" % pub_key,
		"Authorization: Bearer %s" % bearer,
		"Content-Type: application/json",
		"Accept: application/json",
	])
	for h in extra_headers:
		headers.append(h)
	return headers


static func build_service_role_headers(
	extra_headers: PackedStringArray = PackedStringArray(),
	env_override: Dictionary = {}
) -> PackedStringArray:
	var svc_key: String = get_service_role_key(env_override)
	var headers := PackedStringArray([
		"apikey: %s" % svc_key,
		"Authorization: Bearer %s" % svc_key,
		"Content-Type: application/json",
		"Accept: application/json",
	])
	for h in extra_headers:
		headers.append(h)
	return headers
