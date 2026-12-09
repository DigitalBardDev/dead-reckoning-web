extends RefCounted

# Minimal v2 modal overlays (Upgrades/Capabilities, Save JSON Export/Import,
# and Supabase Leaderboards) mounted into MainUi's right playfield pane.

const CapabilityCatalog = preload("res://core/progression/capability_catalog.gd")
const ProgressionEconomy = preload("res://core/progression/progression_economy.gd")
const Scoring = preload("res://core/sim/scoring.gd")
const SupabaseLeaderboardClient = preload("res://core/network/supabase_leaderboard_client.gd")

var _parent: Control
var _save_v2: RefCounted
var _lb_client: RefCounted
var _web_bridge: RefCounted
var _on_state_changed: Callable
var _on_console: Callable
var _get_context: Callable

var _upgrades_modal: PanelContainer
var _upgrades_header: Label
var _upgrades_feedback: Label
var _upgrades_list: VBoxContainer

var _save_modal: PanelContainer
var _save_text: TextEdit
var _save_feedback: Label

var _lb_modal: PanelContainer
var _lb_header: Label
var _lb_handle_input: LineEdit
var _lb_metric_select: OptionButton
var _lb_status_label: Label
var _lb_results_text: TextEdit

const LB_METRICS: PackedStringArray = [
	SupabaseLeaderboardClient.METRIC_SCORE,
	SupabaseLeaderboardClient.METRIC_FUEL_USED,
	SupabaseLeaderboardClient.METRIC_AVG_GAS,
	SupabaseLeaderboardClient.METRIC_SCRIPT_LENGTH,
]


func setup(
	parent_node: Control,
	save_v2: RefCounted,
	lb_client: RefCounted,
	on_state_changed: Callable,
	on_console: Callable,
	get_context: Callable,
	web_bridge: RefCounted = null
) -> void:
	_parent = parent_node
	_save_v2 = save_v2
	_lb_client = lb_client
	_web_bridge = web_bridge
	_on_state_changed = on_state_changed
	_on_console = on_console
	_get_context = get_context
	_build_upgrades_modal()
	_build_save_modal()
	_build_leaderboard_modal()


func set_save_manager(save_v2: RefCounted) -> void:
	_save_v2 = save_v2
	if _upgrades_modal != null and _upgrades_modal.visible:
		refresh_upgrades()


func set_leaderboard_client(lb_client: RefCounted) -> void:
	_lb_client = lb_client


func close_all() -> void:
	if _upgrades_modal != null:
		_upgrades_modal.visible = false
	if _save_modal != null:
		_save_modal.visible = false
	if _lb_modal != null:
		_lb_modal.visible = false


func is_any_panel_open() -> bool:
	return (
		(_upgrades_modal != null and _upgrades_modal.visible)
		or (_save_modal != null and _save_modal.visible)
		or (_lb_modal != null and _lb_modal.visible)
	)


func open_upgrades() -> void:
	close_all()
	refresh_upgrades()
	_upgrades_modal.visible = true


func open_save_json() -> void:
	close_all()
	_save_text.text = _save_v2.export_save_json()
	_save_feedback.text = "Ready to copy or paste save_v2 JSON."
	_save_modal.visible = true


func open_leaderboard() -> void:
	close_all()
	var ctx: Dictionary = _get_context.call()
	_lb_header.text = "Leaderboard — %s (%s)" % [str(ctx.get("level_id", "E01")), str(ctx.get("mode", "autopilot")).to_upper()]
	if _lb_handle_input.text.strip_edges().is_empty():
		_lb_handle_input.text = _save_v2.get_player_handle()
	if bool(ctx.get("sandbox_unlock_active", false)):
		_lb_status_label.text = "Sandbox unlock active: leaderboard submissions are disabled."
	else:
		_lb_status_label.text = "Click Refresh to fetch verified runs or Submit Last Run."
	_lb_modal.visible = true


func refresh_upgrades() -> void:
	if _upgrades_list == null or _save_v2 == null:
		return
	for child in _upgrades_list.get_children():
		child.queue_free()

	var ctx: Dictionary = _get_context.call() if _get_context.is_valid() else {}
	var sandbox_active: bool = bool(ctx.get("sandbox_unlock_active", false))
	var all_test_unlocked: bool = sandbox_active or bool(ctx.get("unlock_all_sensors_for_testing", false))
	var eff_mask: int = int(ctx.get("active_capability_mask", _save_v2.get_capability_mask()))
	var vm_limits: Dictionary = CapabilityCatalog.get_vm_limits_for_mask(eff_mask)
	var test_note: String = "  [SANDBOX UNLOCK]" if sandbox_active else ("  [ALL SENSORS UNLOCKED FOR TESTING]" if all_test_unlocked else "")
	_upgrades_header.text = "Upgrades — Credits: %d  |  VM Tier %d (%d gas / %d ops)  |  Mask: %d%s" % [
		_save_v2.get_credits(),
		int(vm_limits["vm_tier"]),
		int(vm_limits["gas_limit"]),
		int(vm_limits["max_instructions"]),
		eff_mask,
		test_note,
	]

	for cap_id in CapabilityCatalog.CAPABILITY_ORDER:
		var st: Dictionary = ProgressionEconomy.get_capability_shop_status(_save_v2, cap_id)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)

		var lbl := Label.new()
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var state_tag: String = "LOCKED"
		if all_test_unlocked and not bool(st["purchased"]):
			state_tag = "ACTIVE [TEST UNLOCKED]"
		elif bool(st["purchased"]):
			state_tag = "EQUIPPED" if bool(st["equipped"]) else "OWNED"
		elif bool(st["blueprint_unlocked"]):
			state_tag = "BP OPEN (%d Cr)" % int(st["cost"])
		else:
			state_tag = "BP LOCKED (%s)" % str(st["blueprint_gate"])
		lbl.text = "%s — %s" % [str(st["display_name"]), state_tag]
		row.add_child(lbl)

		var act_btn := Button.new()
		if bool(st["purchased"]):
			if cap_id == CapabilityCatalog.CAP_BASE_TELEMETRY:
				act_btn.text = "Starter"
				act_btn.disabled = true
			else:
				var next_eq: bool = not bool(st["equipped"])
				act_btn.text = "Equip" if next_eq else "Unequip"
				act_btn.pressed.connect(func(): toggle_equip_capability(cap_id, next_eq))
		else:
			act_btn.text = "Buy (%d Cr)" % int(st["cost"])
			act_btn.disabled = not bool(st["can_purchase"])
			act_btn.pressed.connect(func(): buy_capability(cap_id))
		row.add_child(act_btn)
		_upgrades_list.add_child(row)


func buy_capability(cap_id: String) -> Dictionary:
	var res: Dictionary = ProgressionEconomy.purchase_capability(_save_v2, cap_id, true)
	if bool(res.get("ok", false)):
		_upgrades_feedback.text = "Purchased & equipped '%s' (-%d Cr)." % [cap_id, int(res["cost"])]
		_on_console.call("[ECON] Purchased '%s' for %d Credits (remaining=%d, mask=%d)." % [
			cap_id, int(res["cost"]), int(res["credits"]), int(res["capability_mask"])
		])
	else:
		_upgrades_feedback.text = str(res.get("error", "Purchase failed."))
		_on_console.call("[ECON] %s" % _upgrades_feedback.text)
	refresh_upgrades()
	_on_state_changed.call()
	return res


func toggle_equip_capability(cap_id: String, equipped: bool) -> Dictionary:
	var res: Dictionary = ProgressionEconomy.set_capability_equipped(_save_v2, cap_id, equipped, true)
	if bool(res.get("ok", false)):
		_upgrades_feedback.text = "%s '%s' (mask=%d)." % ["Equipped" if equipped else "Unequipped", cap_id, int(res["capability_mask"])]
	else:
		_upgrades_feedback.text = str(res.get("error", "Equip update failed."))
	refresh_upgrades()
	_on_state_changed.call()
	return res


func export_save_json_text() -> String:
	var text: String = _save_v2.export_save_json()
	if _save_text != null:
		_save_text.text = text
	return text


func import_save_json_text(raw_json: String) -> Dictionary:
	var res: Dictionary = _save_v2.import_save_json(raw_json, true)
	if bool(res.get("ok", false)):
		if _save_feedback != null:
			_save_feedback.text = "Save JSON imported cleanly (Credits=%d, Mask=%d)." % [_save_v2.get_credits(), _save_v2.get_capability_mask()]
		_on_console.call("[SAVE_V2] Imported save JSON (Credits=%d, Mask=%d)." % [_save_v2.get_credits(), _save_v2.get_capability_mask()])
		_on_state_changed.call()
	else:
		if _save_feedback != null:
			_save_feedback.text = "Import failed: %s" % str(res.get("error", "Invalid JSON."))
		_on_console.call("[SAVE_V2] Import failed: %s" % str(res.get("error", "Invalid JSON.")))
	return res


func _resolve_handle_input(raw_handle: String = "") -> String:
	var handle_str: String = raw_handle.strip_edges()
	if handle_str.is_empty() and _lb_handle_input != null:
		handle_str = _lb_handle_input.text.strip_edges()
	if handle_str.is_empty():
		handle_str = _save_v2.get_player_handle()
	if handle_str.is_empty():
		handle_str = "Pilot_%04d" % (absi(Time.get_ticks_usec()) % 10000)
	return handle_str


func ensure_leaderboard_profile(raw_handle: String = "") -> Dictionary:
	var handle_str: String = _resolve_handle_input(raw_handle)
	var valid_h: Dictionary = SupabaseLeaderboardClient.validate_handle(handle_str)
	if not bool(valid_h.get("ok", false)):
		return valid_h

	var auth_res: Dictionary = _lb_client.ensure_session()
	if not bool(auth_res.get("ok", false)):
		return auth_res

	var prof_res: Dictionary = _lb_client.upsert_profile(handle_str)
	if bool(prof_res.get("ok", false)):
		var saved_handle: String = str(prof_res["profile"].get("handle", handle_str))
		_save_v2.set_player_handle(saved_handle, true)
		if _lb_handle_input != null:
			_lb_handle_input.text = saved_handle
	return prof_res


func ensure_leaderboard_profile_async(raw_handle: String = "") -> Dictionary:
	var handle_str: String = _resolve_handle_input(raw_handle)
	var valid_h: Dictionary = SupabaseLeaderboardClient.validate_handle(handle_str)
	if not bool(valid_h.get("ok", false)):
		return valid_h

	var auth_res: Dictionary = await _lb_client.ensure_session_async()
	if not bool(auth_res.get("ok", false)):
		return auth_res

	var prof_res: Dictionary = await _lb_client.upsert_profile_async(handle_str)
	if bool(prof_res.get("ok", false)):
		var saved_handle: String = str(prof_res["profile"].get("handle", handle_str))
		_save_v2.set_player_handle(saved_handle, true)
		if _lb_handle_input != null:
			_lb_handle_input.text = saved_handle
	return prof_res


func _apply_fetch_leaderboard_ui(res: Dictionary, lid: String, mode_id: String, chosen_metric: String) -> Dictionary:
	if not bool(res.get("ok", false)):
		if _lb_status_label != null:
			_lb_status_label.text = "Fetch failed: %s" % str(res.get("error", "network error"))
		if _lb_results_text != null:
			_lb_results_text.text = ""
		return res

	var runs: Array = res.get("runs", [])
	if _lb_status_label != null:
		_lb_status_label.text = "Verified runs (%s | %s | %s): %d" % [lid, mode_id, chosen_metric, runs.size()]
	if _lb_results_text != null:
		if runs.is_empty():
			_lb_results_text.text = "No verified runs recorded yet for %s (%s)." % [lid, mode_id]
		else:
			var lines: Array[String] = []
			for i in range(runs.size()):
				var r: Dictionary = runs[i]
				lines.append("#%d  %-16s  score=%d  fuel=%.1f  gas=%.1f  len=%d  ticks=%d" % [
					i + 1,
					str(r.get("handle", "")),
					int(r.get("score", 0)),
					float(r.get("fuel_used", 0.0)),
					float(r.get("avg_gas_per_tick", 0.0)),
					int(r.get("script_length", 0)),
					int(r.get("ticks_elapsed", 0)),
				])
			_lb_results_text.text = "\n".join(lines)
	return res


func fetch_leaderboard(metric: String = "") -> Dictionary:
	var ctx: Dictionary = _get_context.call()
	var lid: String = str(ctx.get("level_id", "E01"))
	var mode_id: String = str(ctx.get("mode", "autopilot"))
	var chosen_metric: String = metric if not metric.is_empty() else LB_METRICS[maxi(0, _lb_metric_select.selected)]
	var res: Dictionary = _lb_client.fetch_top_runs(lid, mode_id, chosen_metric, 25)
	return _apply_fetch_leaderboard_ui(res, lid, mode_id, chosen_metric)


func fetch_leaderboard_async(metric: String = "") -> Dictionary:
	var ctx: Dictionary = _get_context.call()
	var lid: String = str(ctx.get("level_id", "E01"))
	var mode_id: String = str(ctx.get("mode", "autopilot"))
	var chosen_metric: String = metric if not metric.is_empty() else LB_METRICS[maxi(0, _lb_metric_select.selected)]
	if _lb_status_label != null:
		_lb_status_label.text = "Fetching verified runs..."
	var res: Dictionary = await _lb_client.fetch_top_runs_async(lid, mode_id, chosen_metric, 25)
	return _apply_fetch_leaderboard_ui(res, lid, mode_id, chosen_metric)


func _validate_submission_preconditions(ctx: Dictionary) -> Dictionary:
	if bool(ctx.get("sandbox_unlock_active", false)):
		return {"ok": false, "error": "Leaderboard submissions are blocked while sandbox unlock mode is active."}
	var summary: Dictionary = ctx.get("last_summary", {})
	var replay: Dictionary = ctx.get("last_pb_replay", {})
	if summary.is_empty() or replay.is_empty():
		return {"ok": false, "error": "Complete a run before submitting to the leaderboard."}
	var status_str: String = str(summary.get("status", "")).strip_edges().to_upper()
	if status_str != Scoring.STATUS_LANDED:
		return {"ok": false, "error": "Only LANDED runs can be submitted to the leaderboard (got '%s')." % status_str}
	return {"ok": true, "summary": summary, "replay": replay}


func _apply_submit_ui(sub_res: Dictionary, summary: Dictionary) -> Dictionary:
	if bool(sub_res.get("ok", false)):
		var run_id: String = str(sub_res["run"].get("id", ""))
		if _lb_status_label != null:
			_lb_status_label.text = "Submitted pending run (%s). Awaiting replay verification." % run_id.substr(0, 8)
		_on_console.call("[LEADERBOARD] Submitted pending run %s for %s (%s)." % [
			run_id, str(summary.get("level_id", "")), str(summary.get("mode", ""))
		])
	else:
		if _lb_status_label != null:
			_lb_status_label.text = "Submit failed: %s" % str(sub_res.get("error", ""))
		_on_console.call("[LEADERBOARD] Submit failed: %s" % str(sub_res.get("error", "")))
	return sub_res


func submit_last_run(raw_handle: String = "") -> Dictionary:
	var ctx: Dictionary = _get_context.call()
	var pre: Dictionary = _validate_submission_preconditions(ctx)
	if not bool(pre.get("ok", false)):
		if _lb_status_label != null:
			_lb_status_label.text = str(pre["error"])
		return pre
	var summary: Dictionary = pre["summary"]
	var replay: Dictionary = pre["replay"]

	var prof_res: Dictionary = ensure_leaderboard_profile(raw_handle)
	if not bool(prof_res.get("ok", false)):
		if _lb_status_label != null:
			_lb_status_label.text = "Profile/auth error: %s" % str(prof_res.get("error", ""))
		return prof_res

	var session: Dictionary = _lb_client.get_session()
	var built: Dictionary = SupabaseLeaderboardClient.build_submission_payload(
		summary,
		replay,
		str(session.get("handle", "")),
		str(session.get("user_id", ""))
	)
	if not bool(built.get("ok", false)):
		if _lb_status_label != null:
			_lb_status_label.text = "Submission error: %s" % str(built.get("error", ""))
		return built

	var sub_res: Dictionary = _lb_client.submit_pending_run(built["payload"])
	return _apply_submit_ui(sub_res, summary)


func submit_last_run_async(raw_handle: String = "") -> Dictionary:
	var ctx: Dictionary = _get_context.call()
	var pre: Dictionary = _validate_submission_preconditions(ctx)
	if not bool(pre.get("ok", false)):
		if _lb_status_label != null:
			_lb_status_label.text = str(pre["error"])
		return pre
	var summary: Dictionary = pre["summary"]
	var replay: Dictionary = pre["replay"]

	if _lb_status_label != null:
		_lb_status_label.text = "Submitting run..."
	var prof_res: Dictionary = await ensure_leaderboard_profile_async(raw_handle)
	if not bool(prof_res.get("ok", false)):
		if _lb_status_label != null:
			_lb_status_label.text = "Profile/auth error: %s" % str(prof_res.get("error", ""))
		return prof_res

	var session: Dictionary = _lb_client.get_session()
	var built: Dictionary = SupabaseLeaderboardClient.build_submission_payload(
		summary,
		replay,
		str(session.get("handle", "")),
		str(session.get("user_id", ""))
	)
	if not bool(built.get("ok", false)):
		if _lb_status_label != null:
			_lb_status_label.text = "Submission error: %s" % str(built.get("error", ""))
		return built

	var sub_res: Dictionary = await _lb_client.submit_pending_run_async(built["payload"])
	return _apply_submit_ui(sub_res, summary)


func _make_modal(modal_name: String, half_w: float, half_h: float) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.name = modal_name
	panel.visible = false
	panel.anchor_left = 0.5
	panel.anchor_top = 0.5
	panel.anchor_right = 0.5
	panel.anchor_bottom = 0.5
	panel.offset_left = -half_w
	panel.offset_top = -half_h
	panel.offset_right = half_w
	panel.offset_bottom = half_h
	_parent.add_child(panel)
	return panel


func _build_upgrades_modal() -> void:
	_upgrades_modal = _make_modal("UpgradesModal", 300.0, 220.0)
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	_upgrades_modal.add_child(vbox)

	_upgrades_header = Label.new()
	_upgrades_header.text = "Upgrades"
	vbox.add_child(_upgrades_header)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_child(scroll)

	_upgrades_list = VBoxContainer.new()
	_upgrades_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_upgrades_list.add_theme_constant_override("separation", 4)
	scroll.add_child(_upgrades_list)

	_upgrades_feedback = Label.new()
	_upgrades_feedback.modulate = Color(0.76, 0.92, 0.84, 1.0)
	vbox.add_child(_upgrades_feedback)

	var close_btn := Button.new()
	close_btn.text = "Close"
	close_btn.pressed.connect(func(): _upgrades_modal.visible = false)
	vbox.add_child(close_btn)


func _build_save_modal() -> void:
	_save_modal = _make_modal("SaveJsonModal", 290.0, 210.0)
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	_save_modal.add_child(vbox)

	var hdr := Label.new()
	hdr.text = "Save v2 JSON Export / Import"
	vbox.add_child(hdr)

	_save_text = TextEdit.new()
	_save_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_child(_save_text)

	_save_feedback = Label.new()
	_save_feedback.modulate = Color(0.76, 0.92, 0.84, 1.0)
	vbox.add_child(_save_feedback)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	vbox.add_child(row)

	var export_btn := Button.new()
	export_btn.text = "Refresh Export"
	export_btn.pressed.connect(func():
		export_save_json_text()
		if _web_bridge != null:
			_web_bridge.copy_text(_save_text.text)
		elif DisplayServer.get_name() != "headless":
			DisplayServer.clipboard_set(_save_text.text)
		_save_feedback.text = "Export refreshed (copied to clipboard)."
	)
	row.add_child(export_btn)

	var import_btn := Button.new()
	import_btn.text = "Import JSON"
	import_btn.pressed.connect(func(): import_save_json_text(_save_text.text))
	row.add_child(import_btn)

	var close_btn := Button.new()
	close_btn.text = "Close"
	close_btn.pressed.connect(func(): _save_modal.visible = false)
	row.add_child(close_btn)


func _build_leaderboard_modal() -> void:
	_lb_modal = _make_modal("LeaderboardModal", 310.0, 230.0)
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	_lb_modal.add_child(vbox)

	_lb_header = Label.new()
	_lb_header.text = "Leaderboard"
	vbox.add_child(_lb_header)

	var handle_row := HBoxContainer.new()
	handle_row.add_theme_constant_override("separation", 6)
	vbox.add_child(handle_row)

	var h_lbl := Label.new()
	h_lbl.text = "Handle:"
	handle_row.add_child(h_lbl)

	_lb_handle_input = LineEdit.new()
	_lb_handle_input.placeholder_text = "Pilot_Name"
	_lb_handle_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	handle_row.add_child(_lb_handle_input)

	var save_h_btn := Button.new()
	save_h_btn.text = "Save Handle"
	save_h_btn.pressed.connect(_on_save_handle_pressed)
	handle_row.add_child(save_h_btn)

	var query_row := HBoxContainer.new()
	query_row.add_theme_constant_override("separation", 6)
	vbox.add_child(query_row)

	var m_lbl := Label.new()
	m_lbl.text = "Metric:"
	query_row.add_child(m_lbl)

	_lb_metric_select = OptionButton.new()
	for m in LB_METRICS:
		_lb_metric_select.add_item(m)
	_lb_metric_select.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	query_row.add_child(_lb_metric_select)

	var refresh_btn := Button.new()
	refresh_btn.text = "Refresh"
	refresh_btn.pressed.connect(_on_refresh_pressed)
	query_row.add_child(refresh_btn)

	var submit_btn := Button.new()
	submit_btn.text = "Submit Last Run"
	submit_btn.pressed.connect(_on_submit_pressed)
	query_row.add_child(submit_btn)

	_lb_status_label = Label.new()
	_lb_status_label.modulate = Color(0.76, 0.92, 0.84, 1.0)
	vbox.add_child(_lb_status_label)

	_lb_results_text = TextEdit.new()
	_lb_results_text.editable = false
	_lb_results_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_child(_lb_results_text)

	var close_btn := Button.new()
	close_btn.text = "Close"
	close_btn.pressed.connect(func(): _lb_modal.visible = false)
	vbox.add_child(close_btn)


func _on_save_handle_pressed() -> void:
	if _lb_status_label != null:
		_lb_status_label.text = "Saving handle..."
	var res: Dictionary = await ensure_leaderboard_profile_async(_lb_handle_input.text)
	if _lb_status_label != null:
		_lb_status_label.text = "Handle saved: %s" % str(res["profile"].get("handle", "")) if bool(res.get("ok", false)) else "Handle error: %s" % str(res.get("error", ""))


func _on_refresh_pressed() -> void:
	await fetch_leaderboard_async()


func _on_submit_pressed() -> void:
	await submit_last_run_async(_lb_handle_input.text)
