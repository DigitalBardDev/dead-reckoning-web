extends RefCounted

# Pluggable Supabase HTTP transport layer:
# - HttpTransport: Godot HTTPClient polling transport (headless CLI & tests, bounded timeouts).
# - AsyncHttpTransport: Non-blocking SceneTree/HTTPRequest transport (live UI & Web exports).
# - MockTransport: deterministic in-memory Supabase Auth + PostgREST + RLS simulator for offline tests.

class BaseTransport extends RefCounted:
	func is_async() -> bool:
		return false

	func request(_method: String, _url: String, _headers: PackedStringArray, _body: String = "") -> Dictionary:
		return {"ok": false, "status_code": 0, "body": "", "json": null, "error": "BaseTransport.request() must be overridden."}

	func request_async(method: String, url: String, headers: PackedStringArray, body: String = "") -> Dictionary:
		return request(method, url, headers, body)


class HttpTransport extends BaseTransport:
	var timeout_ms: int = 15000

	func _init(p_timeout_ms: int = 15000) -> void:
		timeout_ms = maxi(1000, p_timeout_ms)

	func request(method: String, url: String, headers: PackedStringArray, body: String = "") -> Dictionary:
		var parsed_url: Dictionary = _parse_url(url)
		if not bool(parsed_url["ok"]):
			return {"ok": false, "status_code": 0, "body": "", "json": null, "error": str(parsed_url["error"])}

		var http := HTTPClient.new()
		var tls_opts: TLSOptions = TLSOptions.client() if bool(parsed_url["use_tls"]) else null
		var conn_err: Error = http.connect_to_host(str(parsed_url["host"]), int(parsed_url["port"]), tls_opts)
		if conn_err != OK:
			return {"ok": false, "status_code": 0, "body": "", "json": null, "error": "Failed to connect to %s (err=%d)." % [str(parsed_url["host"]), conn_err]}

		var deadline: int = Time.get_ticks_msec() + timeout_ms
		while http.get_status() in [HTTPClient.STATUS_CONNECTING, HTTPClient.STATUS_RESOLVING]:
			http.poll()
			if Time.get_ticks_msec() > deadline:
				http.close()
				return {"ok": false, "status_code": 0, "body": "", "json": null, "error": "HTTP connection timed out."}

		if http.get_status() != HTTPClient.STATUS_CONNECTED:
			var st: int = http.get_status()
			http.close()
			return {"ok": false, "status_code": 0, "body": "", "json": null, "error": "HTTP connection failed (status=%d)." % st}

		var http_method: HTTPClient.Method = _map_method(method)
		var req_err: Error = http.request(http_method, str(parsed_url["path_and_query"]), headers, body)
		if req_err != OK:
			http.close()
			return {"ok": false, "status_code": 0, "body": "", "json": null, "error": "HTTP request send failed (err=%d)." % req_err}

		while http.get_status() == HTTPClient.STATUS_REQUESTING:
			http.poll()
			if Time.get_ticks_msec() > deadline:
				http.close()
				return {"ok": false, "status_code": 0, "body": "", "json": null, "error": "HTTP response header wait timed out."}

		if not (http.get_status() in [HTTPClient.STATUS_BODY, HTTPClient.STATUS_CONNECTED]):
			var st_after: int = http.get_status()
			http.close()
			return {"ok": false, "status_code": 0, "body": "", "json": null, "error": "HTTP request aborted (status=%d)." % st_after}

		var status_code: int = http.get_response_code()
		var chunks := PackedByteArray()
		while http.get_status() == HTTPClient.STATUS_BODY:
			http.poll()
			var chunk: PackedByteArray = http.read_response_body_chunk()
			if chunk.size() > 0:
				chunks.append_array(chunk)
			if Time.get_ticks_msec() > deadline:
				http.close()
				return {"ok": false, "status_code": status_code, "body": "", "json": null, "error": "HTTP response body read timed out."}

		http.close()
		var body_text: String = chunks.get_string_from_utf8()
		var parsed_json: Variant = null
		if not body_text.strip_edges().is_empty():
			var json := JSON.new()
			if json.parse(body_text) == OK:
				parsed_json = json.data

		var ok: bool = status_code >= 200 and status_code < 300
		return {
			"ok": ok,
			"status_code": status_code,
			"body": body_text,
			"json": parsed_json,
			"error": "" if ok else "HTTP %d: %s" % [status_code, body_text.substr(0, 240)],
		}

	static func _map_method(method: String) -> HTTPClient.Method:
		match method.strip_edges().to_upper():
			"GET":
				return HTTPClient.METHOD_GET
			"POST":
				return HTTPClient.METHOD_POST
			"PATCH":
				return HTTPClient.METHOD_PATCH
			"PUT":
				return HTTPClient.METHOD_PUT
			"DELETE":
				return HTTPClient.METHOD_DELETE
			_:
				return HTTPClient.METHOD_GET

	static func _parse_url(url: String) -> Dictionary:
		var clean: String = url.strip_edges()
		var use_tls: bool = false
		var rest: String = ""
		if clean.begins_with("https://"):
			use_tls = true
			rest = clean.substr(8)
		elif clean.begins_with("http://"):
			use_tls = false
			rest = clean.substr(7)
		else:
			return {"ok": false, "error": "Unsupported URL scheme in '%s'." % clean}

		var slash_idx: int = rest.find("/")
		var host_port: String = rest if slash_idx < 0 else rest.substr(0, slash_idx)
		var path_and_query: String = "/" if slash_idx < 0 else rest.substr(slash_idx)
		if host_port.is_empty():
			return {"ok": false, "error": "Missing host in URL '%s'." % clean}

		var host: String = host_port
		var port: int = 443 if use_tls else 80
		var colon_idx: int = host_port.rfind(":")
		if colon_idx > 0:
			host = host_port.substr(0, colon_idx)
			port = int(host_port.substr(colon_idx + 1))

		return {
			"ok": true,
			"use_tls": use_tls,
			"host": host,
			"port": port,
			"path_and_query": path_and_query,
		}


class AsyncHttpTransport extends BaseTransport:
	var parent_node: Node = null
	var timeout_sec: float = 15.0

	func _init(p_parent_node: Node = null, p_timeout_sec: float = 15.0) -> void:
		parent_node = p_parent_node
		timeout_sec = maxf(1.0, p_timeout_sec)

	func is_async() -> bool:
		return true

	func request(_method: String, _url: String, _headers: PackedStringArray, _body: String = "") -> Dictionary:
		return {
			"ok": false,
			"status_code": 0,
			"body": "",
			"json": null,
			"error": "AsyncHttpTransport must be called via request_async() to avoid blocking the UI thread.",
		}

	func request_async(method: String, url: String, headers: PackedStringArray, body: String = "") -> Dictionary:
		if parent_node == null or not is_instance_valid(parent_node) or not parent_node.is_inside_tree():
			return {
				"ok": false,
				"status_code": 0,
				"body": "",
				"json": null,
				"error": "AsyncHttpTransport requires a mounted SceneTree node.",
			}

		var http_req := HTTPRequest.new()
		http_req.accept_gzip = false
		http_req.timeout = timeout_sec
		parent_node.add_child(http_req)

		var http_method: HTTPClient.Method = HttpTransport._map_method(method)
		var req_err: Error = http_req.request(url, headers, http_method, body)
		if req_err != OK:
			http_req.queue_free()
			return {
				"ok": false,
				"status_code": 0,
				"body": "",
				"json": null,
				"error": "HTTPRequest send failed (err=%d)." % req_err,
			}

		var completed: Array = await http_req.request_completed
		http_req.queue_free()

		var result_code: int = int(completed[0])
		var status_code: int = int(completed[1])
		var raw_body: PackedByteArray = completed[3]
		var body_text: String = raw_body.get_string_from_utf8()

		if result_code != HTTPRequest.RESULT_SUCCESS:
			return {
				"ok": false,
				"status_code": status_code,
				"body": body_text,
				"json": null,
				"error": "HTTPRequest failed (result=%d, status=%d)." % [result_code, status_code],
			}

		var parsed_json: Variant = null
		if not body_text.strip_edges().is_empty():
			var json := JSON.new()
			if json.parse(body_text) == OK:
				parsed_json = json.data

		var ok: bool = status_code >= 200 and status_code < 300
		return {
			"ok": ok,
			"status_code": status_code,
			"body": body_text,
			"json": parsed_json,
			"error": "" if ok else "HTTP %d: %s" % [status_code, body_text.substr(0, 240)],
		}


class MockTransport extends BaseTransport:
	const MOCK_SERVICE_ROLE_KEY: String = "mock_service_role_test_key"

	var service_role_key: String = MOCK_SERVICE_ROLE_KEY
	var users: Dictionary = {}
	var tokens_to_uid: Dictionary = {}
	var refresh_to_uid: Dictionary = {}
	var profiles: Dictionary = {}
	var leaderboard_runs: Array[Dictionary] = []
	var request_log: Array[Dictionary] = []
	var force_network_error: String = ""
	var force_http_status: int = 0

	var _next_user_seq: int = 1
	var _next_run_seq: int = 1
	var _next_token_seq: int = 1

	func request(method: String, url: String, headers: PackedStringArray, body: String = "") -> Dictionary:
		var upper_method: String = method.strip_edges().to_upper()
		request_log.append({
			"method": upper_method,
			"url": url,
			"body": body,
		})

		if not force_network_error.is_empty():
			return {"ok": false, "status_code": 0, "body": "", "json": null, "error": force_network_error}
		if force_http_status > 0:
			return {"ok": false, "status_code": force_http_status, "body": "{\"message\":\"forced error\"}", "json": {"message": "forced error"}, "error": "HTTP %d" % force_http_status}

		var auth_ctx: Dictionary = _resolve_auth(headers)
		var q_idx: int = url.find("?")
		var path_part: String = url if q_idx < 0 else url.substr(0, q_idx)
		var query_part: String = "" if q_idx < 0 else url.substr(q_idx + 1)
		var query: Dictionary = _parse_query(query_part)

		var payload: Variant = null
		if not body.strip_edges().is_empty():
			var json := JSON.new()
			if json.parse(body) != OK:
				return _resp(400, {"message": "Invalid JSON body."})
			payload = json.data

		if path_part.ends_with("/auth/v1/signup") and upper_method == "POST":
			return _handle_anon_signup()
		if path_part.ends_with("/auth/v1/token") and upper_method == "POST":
			return _handle_token_refresh(payload)
		if path_part.ends_with("/rest/v1/profiles"):
			return _handle_profiles(upper_method, query, payload, auth_ctx)
		if path_part.ends_with("/rest/v1/leaderboard_runs"):
			return _handle_leaderboard_runs(upper_method, query, payload, auth_ctx)

		return _resp(404, {"message": "Unknown mock endpoint: %s" % path_part})

	func _handle_anon_signup() -> Dictionary:
		var uid: String = "00000000-0000-4000-8000-%012d" % _next_user_seq
		_next_user_seq += 1
		var access: String = "mock_jwt_%d" % _next_token_seq
		var refresh: String = "mock_refresh_%d" % _next_token_seq
		_next_token_seq += 1
		users[uid] = {"id": uid, "is_anonymous": true}
		tokens_to_uid[access] = uid
		refresh_to_uid[refresh] = uid
		return _resp(200, {
			"access_token": access,
			"refresh_token": refresh,
			"token_type": "bearer",
			"expires_in": 3600,
			"user": {"id": uid, "is_anonymous": true},
		})

	func _handle_token_refresh(payload: Variant) -> Dictionary:
		if not (payload is Dictionary):
			return _resp(400, {"message": "Missing refresh payload."})
		var refresh: String = str(payload.get("refresh_token", ""))
		if not refresh_to_uid.has(refresh):
			return _resp(401, {"message": "Invalid refresh token."})
		var uid: String = str(refresh_to_uid[refresh])
		var new_access: String = "mock_jwt_%d" % _next_token_seq
		var new_refresh: String = "mock_refresh_%d" % _next_token_seq
		_next_token_seq += 1
		tokens_to_uid[new_access] = uid
		refresh_to_uid[new_refresh] = uid
		return _resp(200, {
			"access_token": new_access,
			"refresh_token": new_refresh,
			"token_type": "bearer",
			"expires_in": 3600,
			"user": {"id": uid, "is_anonymous": true},
		})

	func _handle_profiles(method: String, query: Dictionary, payload: Variant, auth_ctx: Dictionary) -> Dictionary:
		if method == "GET":
			var out: Array[Dictionary] = []
			for uid in profiles.keys():
				var row: Dictionary = profiles[uid]
				if query.has("id") and ("eq.%s" % uid) != str(query["id"]):
					continue
				if query.has("handle") and ("eq.%s" % str(row["handle"])) != str(query["handle"]):
					continue
				out.append(row.duplicate(true))
			return _resp(200, out)

		if method == "POST":
			if not bool(auth_ctx["is_service_role"]) and str(auth_ctx["uid"]).is_empty():
				return _resp(401, {"message": "Authentication required."})
			if not (payload is Dictionary):
				return _resp(400, {"message": "Profile payload must be an object."})
			var p_uid: String = str(payload.get("id", ""))
			var handle: String = str(payload.get("handle", "")).strip_edges()
			if not bool(auth_ctx["is_service_role"]) and p_uid != str(auth_ctx["uid"]):
				return _resp(403, {"message": "RLS violation: cannot insert profile for another user."})
			if handle.length() < 2 or handle.length() > 24:
				return _resp(400, {"message": "Invalid handle length."})
			for existing_uid in profiles.keys():
				if existing_uid != p_uid and str(profiles[existing_uid]["handle"]) == handle:
					return _resp(409, {"message": "Duplicate handle '%s'." % handle})
			var saved: Dictionary = {
				"id": p_uid,
				"handle": handle,
				"created_at": "2026-12-08T00:00:00Z",
			}
			profiles[p_uid] = saved
			return _resp(201, [saved.duplicate(true)])

		return _resp(405, {"message": "Method not allowed on profiles."})

	func _handle_leaderboard_runs(method: String, query: Dictionary, payload: Variant, auth_ctx: Dictionary) -> Dictionary:
		var is_svc: bool = bool(auth_ctx["is_service_role"])
		var caller_uid: String = str(auth_ctx["uid"])

		if method == "GET":
			var rows: Array[Dictionary] = []
			for row in leaderboard_runs:
				# Enforce RLS SELECT policy for non-service-role clients
				if not is_svc:
					var is_ver: bool = bool(row.get("verified", false)) and str(row.get("verification_status", "")) == "verified"
					var is_owner: bool = not caller_uid.is_empty() and str(row.get("user_id", "")) == caller_uid
					if not is_ver and not is_owner:
						continue
				if not _matches_query_filters(row, query):
					continue
				rows.append(row.duplicate(true))

			if query.has("order"):
				_sort_rows(rows, str(query["order"]))
			if query.has("limit"):
				var lim: int = maxi(0, int(str(query["limit"])))
				if rows.size() > lim:
					rows = rows.slice(0, lim)
			return _resp(200, rows)

		if method == "POST":
			if not is_svc and caller_uid.is_empty():
				return _resp(401, {"message": "Authentication required to submit leaderboard run."})
			if not (payload is Dictionary):
				return _resp(400, {"message": "Run payload must be an object."})

			var row_uid: String = str(payload.get("user_id", ""))
			if not is_svc and row_uid != caller_uid:
				return _resp(403, {"message": "RLS violation: user_id does not match auth.uid()."})
			if not profiles.has(row_uid):
				return _resp(400, {"message": "Foreign key violation: profile missing for user_id."})

			var run_mode: String = str(payload.get("mode", ""))
			if run_mode != "manual" and run_mode != "autopilot":
				return _resp(400, {"message": "Invalid mode '%s'." % run_mode})
			if run_mode == "autopilot" and str(payload.get("script_source", "")).strip_edges().is_empty():
				return _resp(400, {"message": "Autopilot submission requires script_source."})
			if run_mode == "manual" and not (payload.get("manual_inputs", null) is Array):
				return _resp(400, {"message": "Manual submission requires manual_inputs array."})

			var run_id: String = "10000000-0000-4000-8000-%012d" % _next_run_seq
			_next_run_seq += 1

			# Enforce BEFORE INSERT trigger: non-service-role inserts are always pending & unverified
			var verified_flag: bool = bool(payload.get("verified", false)) if is_svc else false
			var ver_status: String = str(payload.get("verification_status", "pending")) if is_svc else "pending"

			var stored: Dictionary = {
				"id": run_id,
				"user_id": row_uid,
				"handle": str(payload.get("handle", "")),
				"level_id": str(payload.get("level_id", "")),
				"mode": run_mode,
				"seed": int(payload.get("seed", 0)),
				"capability_mask": int(payload.get("capability_mask", 1)),
				"script_source": payload.get("script_source", null),
				"manual_inputs": payload.get("manual_inputs", null),
				"run_hash": str(payload.get("run_hash", "")),
				"score": int(payload.get("score", 0)),
				"fuel_used": float(payload.get("fuel_used", 0.0)),
				"avg_gas_per_tick": float(payload.get("avg_gas_per_tick", 0.0)),
				"script_length": int(payload.get("script_length", 0)),
				"ticks_elapsed": int(payload.get("ticks_elapsed", 0)),
				"verified": verified_flag,
				"verification_status": ver_status,
				"verification_notes": payload.get("verification_notes", null),
				"created_at": "2026-12-08T00:00:%02dZ" % (_next_run_seq % 60),
			}
			leaderboard_runs.append(stored)
			return _resp(201, [stored.duplicate(true)])

		if method == "PATCH":
			if not is_svc:
				return _resp(403, {"message": "RLS violation: only service_role may update verification status."})
			if not (payload is Dictionary):
				return _resp(400, {"message": "PATCH payload must be an object."})
			var updated: Array[Dictionary] = []
			for i in range(leaderboard_runs.size()):
				if _matches_query_filters(leaderboard_runs[i], query):
					for k in payload.keys():
						leaderboard_runs[i][k] = payload[k]
					updated.append(leaderboard_runs[i].duplicate(true))
			return _resp(200, updated)

		return _resp(405, {"message": "Method not allowed on leaderboard_runs."})

	func _resolve_auth(headers: PackedStringArray) -> Dictionary:
		var bearer: String = ""
		for raw_h in headers:
			var lower: String = raw_h.to_lower()
			if lower.begins_with("authorization:"):
				var val: String = raw_h.substr(raw_h.find(":") + 1).strip_edges()
				if val.to_lower().begins_with("bearer "):
					bearer = val.substr(7).strip_edges()
		if not service_role_key.is_empty() and bearer == service_role_key:
			return {"is_service_role": true, "uid": ""}
		if tokens_to_uid.has(bearer):
			return {"is_service_role": false, "uid": str(tokens_to_uid[bearer])}
		return {"is_service_role": false, "uid": ""}

	static func _parse_query(raw: String) -> Dictionary:
		var out: Dictionary = {}
		if raw.is_empty():
			return out
		for pair in raw.split("&"):
			var eq: int = pair.find("=")
			if eq <= 0:
				continue
			var k: String = pair.substr(0, eq).uri_decode()
			var v: String = pair.substr(eq + 1).uri_decode()
			out[k] = v
		return out

	static func _matches_query_filters(row: Dictionary, query: Dictionary) -> bool:
		for k in query.keys():
			if k in ["select", "order", "limit", "offset"]:
				continue
			var cond: String = str(query[k])
			if cond.begins_with("eq."):
				var expected: String = cond.substr(3)
				var actual_var: Variant = row.get(k, null)
				var actual_str: String = "true" if (typeof(actual_var) == TYPE_BOOL and actual_var) else ("false" if typeof(actual_var) == TYPE_BOOL else str(actual_var))
				if actual_str != expected:
					return false
		return true

	static func _sort_rows(rows: Array[Dictionary], order_expr: String) -> void:
		var clauses: Array[Dictionary] = []
		for part in order_expr.split(","):
			var pieces: PackedStringArray = part.strip_edges().split(".")
			if pieces.size() >= 1 and not pieces[0].is_empty():
				var col: String = pieces[0]
				var desc: bool = pieces.size() >= 2 and pieces[1].to_lower() == "desc"
				clauses.append({"col": col, "desc": desc})
		if clauses.is_empty():
			return
		rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			for c in clauses:
				var col: String = str(c["col"])
				var desc: bool = bool(c["desc"])
				var va: Variant = a.get(col, 0)
				var vb: Variant = b.get(col, 0)
				if typeof(va) in [TYPE_INT, TYPE_FLOAT] and typeof(vb) in [TYPE_INT, TYPE_FLOAT]:
					var fa: float = float(va)
					var fb: float = float(vb)
					if not is_equal_approx(fa, fb):
						return (fa > fb) if desc else (fa < fb)
				else:
					var sa: String = str(va)
					var sb: String = str(vb)
					if sa != sb:
						return (sa > sb) if desc else (sa < sb)
			return false
		)

	static func _resp(status_code: int, data: Variant) -> Dictionary:
		var body_str: String = JSON.stringify(data)
		var ok: bool = status_code >= 200 and status_code < 300
		return {
			"ok": ok,
			"status_code": status_code,
			"body": body_str,
			"json": data,
			"error": "" if ok else "HTTP %d: %s" % [status_code, body_str],
		}
