extends RefCounted

# Minimal v2 modal overlays (Upgrades/Capabilities, Save JSON Export/Import,
# and Supabase Leaderboards) mounted into MainUi's right playfield pane.

const CapabilityCatalog = preload("res://core/progression/capability_catalog.gd")
const ProgressionEconomy = preload("res://core/progression/progression_economy.gd")
const Scoring = preload("res://core/sim/scoring.gd")
const SupabaseLeaderboardClient = preload("res://core/network/supabase_leaderboard_client.gd")
const UiTheme = preload("res://scenes/ui/ui_theme_helpers.gd")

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
var _lb_save_handle_btn: Button
var _lb_refresh_btn: Button
var _lb_submit_btn: Button
var _lb_status_label: Label
var _lb_results_text: TextEdit
var _lb_busy: bool = false
var _lb_request_seq: int = 0

const COLOR_FEEDBACK_OK: Color = Color(0.76, 0.92, 0.84, 1.0)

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
	update_layout()
	refresh_upgrades()
	_upgrades_modal.visible = true


func is_lb_busy() -> bool:
	return _lb_busy


func _set_lb_busy(busy: bool) -> void:
	_lb_busy = busy
	if _lb_save_handle_btn != null:
		_lb_save_handle_btn.disabled = busy
	if _lb_refresh_btn != null:
		_lb_refresh_btn.disabled = busy
	if _lb_submit_btn != null:
		_lb_submit_btn.disabled = busy


func _set_lb_status(msg: String, is_error: bool = false, is_warn: bool = false) -> void:
	if _lb_status_label == null:
		return
	_lb_status_label.text = msg
	if is_error:
		_lb_status_label.modulate = UiTheme.TEXT_DANGER
	elif is_warn:
		_lb_status_label.modulate = UiTheme.TEXT_WARN
	else:
		_lb_status_label.modulate = COLOR_FEEDBACK_OK


func _set_save_feedback(msg: String, is_error: bool = false) -> void:
	if _save_feedback == null:
		return
	_save_feedback.text = msg
	_save_feedback.modulate = UiTheme.TEXT_DANGER if is_error else COLOR_FEEDBACK_OK


func open_save_json() -> void:
	close_all()
	update_layout()
	_save_text.text = _save_v2.export_save_json()
	_set_save_feedback("Ready to copy or paste save_v2 JSON.", false)
	_save_modal.visible = true


func open_leaderboard() -> void:
	close_all()
	update_layout()
	var ctx: Dictionary = _get_context.call()
	_lb_header.text = "Leaderboard — %s (%s)" % [str(ctx.get("level_id", "E01")), str(ctx.get("mode", "autopilot")).to_upper()]
	if _lb_handle_input.text.strip_edges().is_empty():
		_lb_handle_input.text = _save_v2.get_player_handle()
	if bool(ctx.get("sandbox_unlock_active", false)) or bool(ctx.get("unlock_all_sensors_for_testing", false)):
		_set_lb_status("Sandbox unlock active: leaderboard submissions are disabled.", false, true)
	else:
		_set_lb_status("Click Refresh to fetch verified runs or Submit Last Run.", false, false)
	_lb_modal.visible = true


func update_layout() -> void:
	var parent_w: float = _parent.size.x if (_parent != null and _parent.size.x >= 200.0) else 760.0
	var half_w: float = clampf(parent_w * 0.46, 200.0, 310.0)
	for modal in [_upgrades_modal, _save_modal, _lb_modal]:
		if modal != null:
			modal.offset_left = -half_w
			modal.offset_right = half_w


func get_panel_layout_state() -> Dictionary:
	return {
		"upgrades_visible": _upgrades_modal.visible if _upgrades_modal != null else false,
		"save_visible": _save_modal.visible if _save_modal != null else false,
		"leaderboard_visible": _lb_modal.visible if _lb_modal != null else false,
		"upgrades_width": (_upgrades_modal.offset_right - _upgrades_modal.offset_left) if _upgrades_modal != null else 0.0,
		"upgrades_card_count": _upgrades_list.get_child_count() if _upgrades_list != null else 0,
	}


static func _format_capability_subtitle(cap_id: String) -> String:
	var cap: Dictionary = CapabilityCatalog.get_capability(cap_id)
	if cap.is_empty():
		return ""
	if cap_id == CapabilityCatalog.CAP_VM_TIER_2:
		return "Raises VM cap to %d gas/tick & %d instructions" % [CapabilityCatalog.VM_TIER_2_GAS, CapabilityCatalog.VM_TIER_2_INSTRUCTIONS]
	if cap_id == CapabilityCatalog.CAP_VM_TIER_3_MATH:
		var builtins: Array = cap.get("math_builtins", [])
		return "VM %d gas / %d ops  ·  Math: %s" % [CapabilityCatalog.VM_TIER_3_GAS, CapabilityCatalog.VM_TIER_3_INSTRUCTIONS, ", ".join(builtins)]
	if cap_id == CapabilityCatalog.CAP_BASE_TELEMETRY:
		return "Core kinematics, pad target, safe limits, basic math · VM %d gas / %d ops" % [CapabilityCatalog.VM_TIER_1_GAS, CapabilityCatalog.VM_TIER_1_INSTRUCTIONS]
	var tel_list: Array = cap.get("telemetry", [])
	if not tel_list.is_empty():
		var preview: PackedStringArray = PackedStringArray()
		for i in range(mini(tel_list.size(), 6)):
			preview.append(str(tel_list[i]))
		var suffix: String = " (+%d more)" % (tel_list.size() - 6) if tel_list.size() > 6 else ""
		return "Sensors: %s%s" % [", ".join(preview), suffix]
	return ""


func refresh_upgrades() -> void:
	if _upgrades_list == null or _save_v2 == null:
		return
	for child in _upgrades_list.get_children():
		_upgrades_list.remove_child(child)
		child.queue_free()

	var ctx: Dictionary = _get_context.call() if _get_context.is_valid() else {}
	var sandbox_active: bool = bool(ctx.get("sandbox_unlock_active", false))
	var all_test_unlocked: bool = sandbox_active or bool(ctx.get("unlock_all_sensors_for_testing", false))
	var eff_mask: int = int(ctx.get("active_capability_mask", _save_v2.get_capability_mask()))
	var vm_limits: Dictionary = CapabilityCatalog.get_vm_limits_for_mask(eff_mask)
	var test_note: String = "  [SANDBOX UNLOCK]" if sandbox_active else ("  [ALL SENSORS UNLOCKED FOR TESTING]" if all_test_unlocked else "")
	_upgrades_header.text = "Credits: %d  |  VM Tier %d (%d gas / %d ops)  |  Mask: %d%s" % [
		_save_v2.get_credits(),
		int(vm_limits["vm_tier"]),
		int(vm_limits["gas_limit"]),
		int(vm_limits["max_instructions"]),
		eff_mask,
		test_note,
	]

	for cap_id in CapabilityCatalog.CAPABILITY_ORDER:
		var st: Dictionary = ProgressionEconomy.get_capability_shop_status(_save_v2, cap_id)
		var is_purchased: bool = bool(st["purchased"])
		var is_equipped: bool = bool(st["equipped"])
		var bp_open: bool = bool(st["blueprint_unlocked"])

		var card := PanelContainer.new()
		var card_border: Color = UiTheme.BORDER_EQUIPPED if (is_equipped or all_test_unlocked) else (UiTheme.BORDER_ACCENT if (is_purchased or bp_open) else UiTheme.BORDER_SUBTLE)
		var card_bg: Color = Color(0.065, 0.12, 0.115, 0.92) if is_equipped else (UiTheme.BG_CARD if (is_purchased or bp_open) else Color(0.05, 0.07, 0.11, 0.88))
		card.add_theme_stylebox_override("panel", UiTheme.make_panel_style(card_bg, card_border, 10.0, 7.0, 5))

		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		card.add_child(row)

		var info_vbox := VBoxContainer.new()
		info_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		info_vbox.add_theme_constant_override("separation", 2)
		row.add_child(info_vbox)

		var lbl := Label.new()
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.add_theme_font_size_override("font_size", 12)
		var state_tag: String = "LOCKED"
		var state_col: Color = UiTheme.TEXT_MUTED
		if all_test_unlocked and not is_purchased:
			state_tag = "ACTIVE [TEST UNLOCKED]"
			state_col = UiTheme.TEXT_WARN
		elif is_purchased:
			state_tag = "EQUIPPED" if is_equipped else "OWNED"
			state_col = UiTheme.TEXT_SAFE if is_equipped else UiTheme.TEXT_CYAN
		elif bp_open:
			state_tag = "BP OPEN (%d Cr)" % int(st["cost"])
			state_col = UiTheme.TEXT_WARN
		else:
			state_tag = "BP LOCKED (%s)" % str(st["blueprint_gate"])
			state_col = UiTheme.TEXT_MUTED
		lbl.text = "%s — %s" % [str(st["display_name"]), state_tag]
		lbl.add_theme_color_override("font_color", state_col)
		info_vbox.add_child(lbl)

		var sub_lbl := Label.new()
		sub_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sub_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		sub_lbl.add_theme_font_size_override("font_size", 11)
		sub_lbl.add_theme_color_override("font_color", UiTheme.TEXT_MUTED)
		sub_lbl.text = _format_capability_subtitle(cap_id)
		info_vbox.add_child(sub_lbl)

		var act_btn := Button.new()
		act_btn.focus_mode = Control.FOCUS_NONE
		act_btn.custom_minimum_size = Vector2(96.0, 0.0)
		act_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		if is_purchased:
			if cap_id == CapabilityCatalog.CAP_BASE_TELEMETRY:
				act_btn.text = "Starter"
				act_btn.disabled = true
				UiTheme.style_secondary_button(act_btn, 8.0, 4.0)
			else:
				var next_eq: bool = not is_equipped
				act_btn.text = "Equip" if next_eq else "Unequip"
				if next_eq:
					UiTheme.style_accent_button(act_btn, 8.0, 4.0)
				else:
					UiTheme.style_secondary_button(act_btn, 8.0, 4.0)
				act_btn.pressed.connect(func(): toggle_equip_capability(cap_id, next_eq))
		else:
			act_btn.text = "Buy (%d Cr)" % int(st["cost"])
			var can_buy: bool = bool(st["can_purchase"])
			act_btn.disabled = not can_buy
			if can_buy:
				UiTheme.style_primary_button(act_btn, 8.0, 4.0)
			else:
				UiTheme.style_secondary_button(act_btn, 8.0, 4.0)
			act_btn.pressed.connect(func(): buy_capability(cap_id))
		row.add_child(act_btn)
		_upgrades_list.add_child(card)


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
		_set_save_feedback("Save JSON imported cleanly (Credits=%d, Mask=%d)." % [_save_v2.get_credits(), _save_v2.get_capability_mask()], false)
		_on_console.call("[SAVE_V2] Imported save JSON (Credits=%d, Mask=%d)." % [_save_v2.get_credits(), _save_v2.get_capability_mask()])
		_on_state_changed.call()
	else:
		_set_save_feedback("Import failed: %s" % str(res.get("error", "Invalid JSON.")), true)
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
		_set_lb_status("Fetch failed: %s" % str(res.get("error", "network error")), true)
		if _lb_results_text != null:
			_lb_results_text.text = ""
		return res

	var runs: Array = res.get("runs", [])
	_set_lb_status("Verified runs (%s | %s | %s): %d" % [lid, mode_id, chosen_metric, runs.size()], false)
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
	if _lb_busy:
		return {"ok": false, "busy": true, "error": "Leaderboard request already in progress."}
	var ctx: Dictionary = _get_context.call()
	var lid: String = str(ctx.get("level_id", "E01"))
	var mode_id: String = str(ctx.get("mode", "autopilot"))
	var chosen_metric: String = metric if not metric.is_empty() else LB_METRICS[maxi(0, _lb_metric_select.selected)]
	_lb_request_seq += 1
	var req_seq: int = _lb_request_seq
	_set_lb_busy(true)
	_set_lb_status("Fetching verified runs...", false)
	var res: Dictionary = await _lb_client.fetch_top_runs_async(lid, mode_id, chosen_metric, 25)
	if req_seq == _lb_request_seq:
		_set_lb_busy(false)
		return _apply_fetch_leaderboard_ui(res, lid, mode_id, chosen_metric)
	return res


func _validate_submission_preconditions(ctx: Dictionary) -> Dictionary:
	var summary: Dictionary = ctx.get("last_summary", {})
	var replay: Dictionary = ctx.get("last_pb_replay", {})
	if (
		bool(ctx.get("sandbox_unlock_active", false))
		or bool(ctx.get("unlock_all_sensors_for_testing", false))
		or bool(summary.get("is_sandbox", false))
		or bool(replay.get("is_sandbox", false))
	):
		return {"ok": false, "error": "Leaderboard submissions are blocked for sandbox runs."}
	if summary.is_empty() or replay.is_empty():
		return {"ok": false, "error": "Complete a run before submitting to the leaderboard."}
	var status_str: String = str(summary.get("status", "")).strip_edges().to_upper()
	if status_str != Scoring.STATUS_LANDED:
		return {"ok": false, "error": "Only LANDED runs can be submitted to the leaderboard (got '%s')." % status_str}
	return {"ok": true, "summary": summary, "replay": replay}


func _apply_submit_ui(sub_res: Dictionary, summary: Dictionary) -> Dictionary:
	if bool(sub_res.get("ok", false)):
		var run_id: String = str(sub_res["run"].get("id", ""))
		_set_lb_status("Submitted pending run (%s). Awaiting replay verification." % run_id.substr(0, 8), false)
		_on_console.call("[LEADERBOARD] Submitted pending run %s for %s (%s)." % [
			run_id, str(summary.get("level_id", "")), str(summary.get("mode", ""))
		])
	else:
		_set_lb_status("Submit failed: %s" % str(sub_res.get("error", "")), true)
		_on_console.call("[LEADERBOARD] Submit failed: %s" % str(sub_res.get("error", "")))
	return sub_res


func submit_last_run(raw_handle: String = "") -> Dictionary:
	var ctx: Dictionary = _get_context.call()
	var pre: Dictionary = _validate_submission_preconditions(ctx)
	if not bool(pre.get("ok", false)):
		_set_lb_status(str(pre["error"]), true)
		return pre
	var summary: Dictionary = pre["summary"]
	var replay: Dictionary = pre["replay"]

	var prof_res: Dictionary = ensure_leaderboard_profile(raw_handle)
	if not bool(prof_res.get("ok", false)):
		_set_lb_status("Profile/auth error: %s" % str(prof_res.get("error", "")), true)
		return prof_res

	var session: Dictionary = _lb_client.get_session()
	var built: Dictionary = SupabaseLeaderboardClient.build_submission_payload(
		summary,
		replay,
		str(session.get("handle", "")),
		str(session.get("user_id", ""))
	)
	if not bool(built.get("ok", false)):
		_set_lb_status("Submission error: %s" % str(built.get("error", "")), true)
		return built

	var sub_res: Dictionary = _lb_client.submit_pending_run(built["payload"])
	return _apply_submit_ui(sub_res, summary)


func submit_last_run_async(raw_handle: String = "") -> Dictionary:
	if _lb_busy:
		return {"ok": false, "busy": true, "error": "Leaderboard request already in progress."}
	var ctx: Dictionary = _get_context.call()
	var pre: Dictionary = _validate_submission_preconditions(ctx)
	if not bool(pre.get("ok", false)):
		_set_lb_status(str(pre["error"]), true)
		return pre
	var summary: Dictionary = pre["summary"]
	var replay: Dictionary = pre["replay"]

	_lb_request_seq += 1
	var req_seq: int = _lb_request_seq
	_set_lb_busy(true)
	_set_lb_status("Submitting run...", false)
	var prof_res: Dictionary = await ensure_leaderboard_profile_async(raw_handle)
	if req_seq != _lb_request_seq:
		return prof_res
	if not bool(prof_res.get("ok", false)):
		_set_lb_busy(false)
		_set_lb_status("Profile/auth error: %s" % str(prof_res.get("error", "")), true)
		return prof_res

	var session: Dictionary = _lb_client.get_session()
	var built: Dictionary = SupabaseLeaderboardClient.build_submission_payload(
		summary,
		replay,
		str(session.get("handle", "")),
		str(session.get("user_id", ""))
	)
	if not bool(built.get("ok", false)):
		_set_lb_busy(false)
		_set_lb_status("Submission error: %s" % str(built.get("error", "")), true)
		return built

	var sub_res: Dictionary = await _lb_client.submit_pending_run_async(built["payload"])
	if req_seq == _lb_request_seq:
		_set_lb_busy(false)
		return _apply_submit_ui(sub_res, summary)
	return sub_res


func _make_modal(modal_name: String, _half_w: float, _half_h: float) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.name = modal_name
	panel.visible = false
	panel.anchor_left = 0.5
	panel.anchor_top = 0.06
	panel.anchor_right = 0.5
	panel.anchor_bottom = 0.94
	panel.offset_left = -300.0
	panel.offset_top = 0.0
	panel.offset_right = 300.0
	panel.offset_bottom = 0.0
	panel.add_theme_stylebox_override("panel", UiTheme.make_panel_style(UiTheme.BG_PANEL, UiTheme.BORDER_PANEL, 16.0, 12.0, 8))
	_parent.add_child(panel)
	return panel


func _build_upgrades_modal() -> void:
	_upgrades_modal = _make_modal("UpgradesModal", 300.0, 220.0)
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	_upgrades_modal.add_child(vbox)

	var title_row := HBoxContainer.new()
	title_row.add_theme_constant_override("separation", 8)
	vbox.add_child(title_row)

	var title_lbl := Label.new()
	title_lbl.text = "SHIP UPGRADES & VM CAPABILITIES"
	title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_lbl.add_theme_font_size_override("font_size", 14)
	title_lbl.add_theme_color_override("font_color", UiTheme.TEXT_PRIMARY)
	title_row.add_child(title_lbl)

	var top_close_btn := Button.new()
	top_close_btn.text = "✕"
	top_close_btn.focus_mode = Control.FOCUS_NONE
	UiTheme.style_secondary_button(top_close_btn, 8.0, 2.0)
	top_close_btn.pressed.connect(func(): _upgrades_modal.visible = false)
	title_row.add_child(top_close_btn)

	var stats_bar := PanelContainer.new()
	stats_bar.add_theme_stylebox_override("panel", UiTheme.make_panel_style(UiTheme.BG_CARD, UiTheme.BORDER_SUBTLE, 10.0, 6.0, 5))
	vbox.add_child(stats_bar)

	_upgrades_header = Label.new()
	_upgrades_header.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_upgrades_header.add_theme_font_size_override("font_size", 12)
	_upgrades_header.add_theme_color_override("font_color", UiTheme.TEXT_CYAN)
	_upgrades_header.text = "Upgrades"
	stats_bar.add_child(_upgrades_header)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vbox.add_child(scroll)

	_upgrades_list = VBoxContainer.new()
	_upgrades_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_upgrades_list.add_theme_constant_override("separation", 6)
	scroll.add_child(_upgrades_list)

	vbox.add_child(UiTheme.make_hdivider())

	var footer_row := HBoxContainer.new()
	footer_row.add_theme_constant_override("separation", 8)
	vbox.add_child(footer_row)

	_upgrades_feedback = Label.new()
	_upgrades_feedback.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_upgrades_feedback.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_upgrades_feedback.add_theme_font_size_override("font_size", 11)
	_upgrades_feedback.modulate = Color(0.76, 0.92, 0.84, 1.0)
	footer_row.add_child(_upgrades_feedback)

	var close_btn := Button.new()
	close_btn.text = "Close"
	close_btn.focus_mode = Control.FOCUS_NONE
	UiTheme.style_secondary_button(close_btn, 12.0, 4.0)
	close_btn.pressed.connect(func(): _upgrades_modal.visible = false)
	footer_row.add_child(close_btn)


func _build_save_modal() -> void:
	_save_modal = _make_modal("SaveJsonModal", 290.0, 210.0)
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	_save_modal.add_child(vbox)

	var title_row := HBoxContainer.new()
	title_row.add_theme_constant_override("separation", 8)
	vbox.add_child(title_row)

	var hdr := Label.new()
	hdr.text = "SAVE V2 JSON — EXPORT / IMPORT"
	hdr.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr.add_theme_font_size_override("font_size", 14)
	hdr.add_theme_color_override("font_color", UiTheme.TEXT_PRIMARY)
	title_row.add_child(hdr)

	var top_close_btn := Button.new()
	top_close_btn.text = "✕"
	top_close_btn.focus_mode = Control.FOCUS_NONE
	UiTheme.style_secondary_button(top_close_btn, 8.0, 2.0)
	top_close_btn.pressed.connect(func(): _save_modal.visible = false)
	title_row.add_child(top_close_btn)

	var helper_lbl := Label.new()
	helper_lbl.text = "Copy to back up your local campaign progress, medals, credits, and drafts—or paste JSON below to restore."
	helper_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	helper_lbl.add_theme_font_size_override("font_size", 11)
	helper_lbl.add_theme_color_override("font_color", UiTheme.TEXT_MUTED)
	vbox.add_child(helper_lbl)

	_save_text = TextEdit.new()
	_save_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_save_text.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_save_text.scroll_smooth = true
	UiTheme.style_text_box(_save_text, 11, 8.0, 6.0)
	vbox.add_child(_save_text)

	vbox.add_child(UiTheme.make_hdivider())

	_save_feedback = Label.new()
	_save_feedback.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_save_feedback.add_theme_font_size_override("font_size", 11)
	_save_feedback.modulate = Color(0.76, 0.92, 0.84, 1.0)
	vbox.add_child(_save_feedback)

	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_END
	row.add_theme_constant_override("separation", 8)
	vbox.add_child(row)

	var export_btn := Button.new()
	export_btn.text = "Refresh Export"
	export_btn.focus_mode = Control.FOCUS_NONE
	UiTheme.style_secondary_button(export_btn, 10.0, 4.0)
	export_btn.pressed.connect(func():
		export_save_json_text()
		if _web_bridge != null:
			_web_bridge.copy_text(_save_text.text)
		elif DisplayServer.get_name() != "headless":
			DisplayServer.clipboard_set(_save_text.text)
		_set_save_feedback("Export refreshed (copied to clipboard).", false)
	)
	row.add_child(export_btn)

	var import_btn := Button.new()
	import_btn.text = "Import JSON"
	import_btn.focus_mode = Control.FOCUS_NONE
	UiTheme.style_accent_button(import_btn, 10.0, 4.0)
	import_btn.pressed.connect(func(): import_save_json_text(_save_text.text))
	row.add_child(import_btn)

	var close_btn := Button.new()
	close_btn.text = "Close"
	close_btn.focus_mode = Control.FOCUS_NONE
	UiTheme.style_secondary_button(close_btn, 12.0, 4.0)
	close_btn.pressed.connect(func(): _save_modal.visible = false)
	row.add_child(close_btn)


func _build_leaderboard_modal() -> void:
	_lb_modal = _make_modal("LeaderboardModal", 310.0, 230.0)
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	_lb_modal.add_child(vbox)

	var title_row := HBoxContainer.new()
	title_row.add_theme_constant_override("separation", 8)
	vbox.add_child(title_row)

	_lb_header = Label.new()
	_lb_header.text = "Leaderboard"
	_lb_header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_lb_header.add_theme_font_size_override("font_size", 14)
	_lb_header.add_theme_color_override("font_color", UiTheme.TEXT_PRIMARY)
	title_row.add_child(_lb_header)

	var top_close_btn := Button.new()
	top_close_btn.text = "✕"
	top_close_btn.focus_mode = Control.FOCUS_NONE
	UiTheme.style_secondary_button(top_close_btn, 8.0, 2.0)
	top_close_btn.pressed.connect(func(): _lb_modal.visible = false)
	title_row.add_child(top_close_btn)

	var controls_card := PanelContainer.new()
	controls_card.add_theme_stylebox_override("panel", UiTheme.make_panel_style(UiTheme.BG_CARD, UiTheme.BORDER_SUBTLE, 10.0, 8.0, 5))
	vbox.add_child(controls_card)

	var controls_vbox := VBoxContainer.new()
	controls_vbox.add_theme_constant_override("separation", 6)
	controls_card.add_child(controls_vbox)

	var handle_row := HBoxContainer.new()
	handle_row.add_theme_constant_override("separation", 6)
	controls_vbox.add_child(handle_row)

	var h_lbl := Label.new()
	h_lbl.text = "Handle:"
	h_lbl.add_theme_font_size_override("font_size", 12)
	h_lbl.add_theme_color_override("font_color", UiTheme.TEXT_MUTED)
	handle_row.add_child(h_lbl)

	_lb_handle_input = LineEdit.new()
	_lb_handle_input.placeholder_text = "Pilot_Name"
	_lb_handle_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UiTheme.style_text_box(_lb_handle_input, 12, 8.0, 3.0)
	handle_row.add_child(_lb_handle_input)

	_lb_save_handle_btn = Button.new()
	_lb_save_handle_btn.text = "Save Handle"
	_lb_save_handle_btn.focus_mode = Control.FOCUS_NONE
	UiTheme.style_secondary_button(_lb_save_handle_btn, 10.0, 4.0)
	_lb_save_handle_btn.pressed.connect(_on_save_handle_pressed)
	handle_row.add_child(_lb_save_handle_btn)

	var query_row := HBoxContainer.new()
	query_row.add_theme_constant_override("separation", 6)
	controls_vbox.add_child(query_row)

	var m_lbl := Label.new()
	m_lbl.text = "Metric:"
	m_lbl.add_theme_font_size_override("font_size", 12)
	m_lbl.add_theme_color_override("font_color", UiTheme.TEXT_MUTED)
	query_row.add_child(m_lbl)

	_lb_metric_select = OptionButton.new()
	_lb_metric_select.focus_mode = Control.FOCUS_NONE
	_lb_metric_select.add_theme_font_size_override("font_size", 12)
	for m in LB_METRICS:
		_lb_metric_select.add_item(m)
	_lb_metric_select.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	query_row.add_child(_lb_metric_select)

	_lb_refresh_btn = Button.new()
	_lb_refresh_btn.text = "Refresh"
	_lb_refresh_btn.focus_mode = Control.FOCUS_NONE
	UiTheme.style_accent_button(_lb_refresh_btn, 10.0, 4.0)
	_lb_refresh_btn.pressed.connect(_on_refresh_pressed)
	query_row.add_child(_lb_refresh_btn)

	_lb_submit_btn = Button.new()
	_lb_submit_btn.text = "Submit Last Run"
	_lb_submit_btn.focus_mode = Control.FOCUS_NONE
	UiTheme.style_primary_button(_lb_submit_btn, 10.0, 4.0)
	_lb_submit_btn.pressed.connect(_on_submit_pressed)
	query_row.add_child(_lb_submit_btn)

	_lb_status_label = Label.new()
	_lb_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_lb_status_label.add_theme_font_size_override("font_size", 11)
	_lb_status_label.modulate = Color(0.76, 0.92, 0.84, 1.0)
	vbox.add_child(_lb_status_label)

	_lb_results_text = TextEdit.new()
	_lb_results_text.editable = false
	_lb_results_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_lb_results_text.scroll_smooth = true
	UiTheme.style_text_box(_lb_results_text, 12, 8.0, 6.0)
	vbox.add_child(_lb_results_text)

	vbox.add_child(UiTheme.make_hdivider())

	var footer_row := HBoxContainer.new()
	footer_row.alignment = BoxContainer.ALIGNMENT_END
	vbox.add_child(footer_row)

	var close_btn := Button.new()
	close_btn.text = "Close"
	close_btn.focus_mode = Control.FOCUS_NONE
	UiTheme.style_secondary_button(close_btn, 12.0, 4.0)
	close_btn.pressed.connect(func(): _lb_modal.visible = false)
	footer_row.add_child(close_btn)
	update_layout()


func _on_save_handle_pressed() -> void:
	if _lb_busy:
		return
	_lb_request_seq += 1
	var req_seq: int = _lb_request_seq
	_set_lb_busy(true)
	_set_lb_status("Saving handle...", false)
	var res: Dictionary = await ensure_leaderboard_profile_async(_lb_handle_input.text)
	if req_seq != _lb_request_seq:
		return
	_set_lb_busy(false)
	if bool(res.get("ok", false)):
		_set_lb_status("Handle saved: %s" % str(res["profile"].get("handle", "")), false)
	else:
		_set_lb_status("Handle error: %s" % str(res.get("error", "")), true)


func _on_refresh_pressed() -> void:
	await fetch_leaderboard_async()


func _on_submit_pressed() -> void:
	await submit_last_run_async(_lb_handle_input.text)
