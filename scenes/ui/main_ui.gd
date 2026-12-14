extends Control

const LevelDefinitions = preload("res://core/sim/level_definitions.gd")
const Scoring = preload("res://core/sim/scoring.gd")
const SimControllerScript = preload("res://core/sim/simulation_controller.gd")
const StarterTemplate = preload("res://core/sim/starter_template.gd")
const WebBridgeScript = preload("res://core/sim/web_bridge.gd")
const RunReceipt = preload("res://core/sim/run_receipt.gd")
const CapabilityCatalog = preload("res://core/progression/capability_catalog.gd")
const MedalEvaluator = preload("res://core/progression/medal_evaluator.gd")
const ProgressionEconomy = preload("res://core/progression/progression_economy.gd")
const SaveManagerV2 = preload("res://core/progression/save_manager_v2.gd")
const SupabaseLeaderboardClient = preload("res://core/network/supabase_leaderboard_client.gd")
const SupabaseTransport = preload("res://core/network/supabase_transport.gd")
const DslHighlighterScript = preload("res://scenes/ui/dsl_syntax_highlighter.gd")
const FlightHudScript = preload("res://scenes/ui/flight_hud.gd")
const GameCameraScript = preload("res://scenes/ui/game_camera.gd")
const WindFieldOverlayScript = preload("res://scenes/ui/wind_field_overlay.gd")
const GravityFieldOverlayScript = preload("res://scenes/ui/gravity_field_overlay.gd")
const StarfieldBackdropScript = preload("res://scenes/ui/starfield_backdrop.gd")
const LevelBaseScript = preload("res://scenes/levels/level_base.gd")
const UiTheme = preload("res://scenes/ui/ui_theme_helpers.gd")
const V2PanelsScript = preload("res://scenes/ui/v2_panels_controller.gd")

const TIER_KEYS: PackedStringArray = ["easy", "medium", "hard", "extra_hard", "extreme"]
const TIER_LABELS: PackedStringArray = ["Easy", "Medium", "Hard", "Extra Hard", "Extreme"]
const TIER_PREFIXES: PackedStringArray = ["E", "M", "H", "XH", "EX"]
const UNLOCK_ALL_LEVELS_FOR_TESTING: bool = false
const UNLOCK_ALL_SENSORS_FOR_TESTING: bool = false

const CONSOLE_RING_CAPACITY: int = 1024
const DEFAULT_EDITOR_WIDTH: int = 380
const MIN_EDITOR_WIDTH: float = 300.0
const TOP_AND_BOTTOM_CHROME_HEIGHT: float = 98.0
const ERROR_LINE_BG := Color(0.55, 0.14, 0.16, 0.55)
const CLEAR_LINE_BG := Color(0.0, 0.0, 0.0, 0.0)

var _sim_controller: Node2D = null
var _camera: Camera2D = null
var _wind_field_overlay: Node2D = null
var _gravity_field_overlay: Node2D = null
var _starfield_backdrop: Node2D = null
var _web_bridge = WebBridgeScript.new()
var _save_v2: RefCounted = null
var _leaderboard_client: RefCounted = null
var _v2_panels = V2PanelsScript.new()
var _seed_rng := RandomNumberGenerator.new()

var _level_ids: PackedStringArray = LevelDefinitions.get_v2_level_ids()
var _tier_level_ids: PackedStringArray = PackedStringArray()
var _current_tier_idx: int = 0
var _current_level_id: String = "E01"
var _current_seed: int = 101
var _current_mode: String = SimControllerScript.MODE_AUTOPILOT
var _unlock_all_sensors_for_testing: bool = UNLOCK_ALL_SENSORS_FOR_TESTING
var _sandbox_unlock_active: bool = false
var _active_run_is_sandbox: bool = false
var _summary_submit_busy: bool = false
var _suppress_script_autosave: bool = false
var _sim_speed: float = 1.0
var _is_paused: bool = false

var _console_lines: Array[String] = []
var _highlighted_error_lines: Array[int] = []
var _last_error_line: int = -1
var _console_unread_errors: int = 0
var _last_seen_debug_seq: int = 0
var _last_summary: Dictionary = {}
var _last_verification: Dictionary = {}
var _last_pb_result: Dictionary = {}
var _last_settlement: Dictionary = {}
var _last_pb_replay: Dictionary = {}
var _last_copied_receipt: String = ""

# UI node references
var _toggle_pane_btn: Button
var _sandbox_badge: Label
var _launch_btn: Button
var _pause_btn: Button
var _speed_1x_btn: Button
var _speed_2x_btn: Button
var _speed_4x_btn: Button
var _ghost_toggle_btn: Button
var _reset_btn: Button

var _split: HSplitContainer
var _left_pane: PanelContainer
var _editor_mode_label: Label
var _wrap_toggle_btn: Button
var _editor_console_split: VSplitContainer
var _editor_diag_btn: Button
var _editor_cursor_label: Label
var _console_panel: VBoxContainer
var _console_toggle_btn: Button
var _console_clear_btn: Button
var _right_pane: Control
var _vp_container: SubViewportContainer
var _sub_vp: SubViewport
var _tier_select: OptionButton
var _level_select: OptionButton
var _seed_spin: SpinBox
var _default_seed_btn: Button
var _randomize_seed_btn: Button
var _mode_select: OptionButton
var _receipt_input: LineEdit
var _load_receipt_btn: Button
var _paste_receipt_btn: Button
var _pb_label: Label
var _v2_status_label: Label
var _upgrades_btn: Button
var _leaderboard_btn: Button
var _save_json_btn: Button
var _code_edit: CodeEdit
var _console_output: TextEdit

var _flight_hud: Control
var _hud_grav_badge: Label
var _hud_fault_badge: Label
var _manual_hint_label: Label
var _pad_arrow_root: Node2D
var _pad_arrow_shape: Polygon2D
var _pad_arrow_label: Label
var _last_pad_indicator: Dictionary = {"visible": false, "position": Vector2.ZERO, "rotation": 0.0, "distance": 0.0}

var _summary_modal: PanelContainer
var _summary_status_label: Label
var _summary_score_label: Label
var _summary_verify_label: Label
var _summary_verify_details_label: Label
var _summary_pb_label: Label
var _summary_v2_label: Label
var _summary_hash_field: LineEdit
var _summary_breakdown_label: Label
var _summary_feedback_label: Label
var _summary_copy_receipt_btn: Button
var _summary_submit_lb_btn: Button
var _summary_next_btn: Button


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_seed_rng.seed = 20261205
	Engine.max_physics_steps_per_frame = 16
	if _save_v2 == null:
		_save_v2 = SaveManagerV2.new()

	_build_ui()
	if _leaderboard_client == null:
		_leaderboard_client = SupabaseLeaderboardClient.new(SupabaseTransport.AsyncHttpTransport.new(_right_pane))
		_v2_panels.set_leaderboard_client(_leaderboard_client)
	_wire_signals()
	_configure_web_bridge()

	_load_script_for_current_level()
	_preview_current_selection()
	_web_bridge.set_ready(true)
	if DisplayServer.get_name() != "headless" and _leaderboard_client.is_async_transport():
		var sess: Dictionary = _leaderboard_client.get_session()
		if not str(sess.get("refresh_token", "")).is_empty() and _leaderboard_client.is_session_expired():
			_refresh_persisted_session_on_startup()


func _refresh_persisted_session_on_startup() -> void:
	await _leaderboard_client.ensure_session_async()


func _exit_tree() -> void:
	Engine.time_scale = 1.0
	if get_tree() != null:
		get_tree().paused = false


func _is_text_focus_active() -> bool:
	var vp: Viewport = get_viewport()
	if vp != null:
		var focus_owner: Control = vp.gui_get_focus_owner()
		if (focus_owner is TextEdit) or (focus_owner is LineEdit) or (focus_owner is SpinBox):
			return true
	var tree: SceneTree = get_tree()
	if tree != null and tree.root != null:
		var root_focus: Control = tree.root.gui_get_focus_owner()
		if (root_focus is TextEdit) or (root_focus is LineEdit) or (root_focus is SpinBox):
			return true
	return false


func _is_any_modal_open() -> bool:
	return (_summary_modal != null and _summary_modal.visible) or (_v2_panels != null and _v2_panels.is_any_panel_open())


func _release_gui_focus() -> void:
	if _code_edit != null and _code_edit.has_focus():
		_code_edit.release_focus()
	var vp: Viewport = get_viewport()
	if vp != null:
		vp.gui_release_focus()
	var tree: SceneTree = get_tree()
	if tree != null and tree.root != null:
		tree.root.gui_release_focus()


func _unhandled_input(event: InputEvent) -> void:
	var modal_open: bool = _is_any_modal_open()
	if event is InputEventKey:
		var sandbox_ev: InputEventKey = event
		if sandbox_ev.pressed and not sandbox_ev.echo and sandbox_ev.ctrl_pressed and sandbox_ev.shift_pressed and sandbox_ev.keycode == KEY_U:
			if not _is_text_focus_active() and not modal_open:
				toggle_sandbox_unlock()
				if get_viewport() != null:
					get_viewport().set_input_as_handled()
				return

	if event.is_action_pressed("restart_run"):
		if _is_text_focus_active() or modal_open:
			return
		_on_reset_pressed()
		get_viewport().set_input_as_handled()
		return

	var is_shift_press: bool = false
	if event.is_action_pressed("fine_thrust") and not event.is_echo():
		is_shift_press = true
	elif event is InputEventKey:
		var key_ev: InputEventKey = event
		if key_ev.pressed and not key_ev.echo and (key_ev.keycode == KEY_SHIFT or key_ev.physical_keycode == KEY_SHIFT):
			is_shift_press = true

	if is_shift_press:
		if _sim_controller != null and not _sim_controller.is_running():
			if _is_text_focus_active() or modal_open:
				return
			_on_launch_pressed()
			if get_viewport() != null:
				get_viewport().set_input_as_handled()


func get_web_bridge():
	return _web_bridge


func get_simulation_controller() -> Node2D:
	return _sim_controller


func get_camera() -> Camera2D:
	return _camera


func get_wind_field_overlay() -> Node2D:
	return _wind_field_overlay


func get_gravity_field_overlay() -> Node2D:
	return _gravity_field_overlay


func get_starfield_backdrop() -> Node2D:
	return _starfield_backdrop


func get_hud_text() -> String:
	return _flight_hud.get_hud_text() if _flight_hud != null else ""


func get_flight_hud() -> Control:
	return _flight_hud


func get_hud_gravity_badge_state() -> Dictionary:
	if _hud_grav_badge == null:
		return {"visible": false, "text": "", "color": Color.WHITE}
	return {
		"visible": _hud_grav_badge.visible,
		"text": _hud_grav_badge.text,
		"color": _hud_grav_badge.modulate,
	}


func set_ghost_enabled(enabled: bool) -> void:
	if _ghost_toggle_btn != null:
		_ghost_toggle_btn.set_pressed_no_signal(enabled)
		_ghost_toggle_btn.text = "Ghost: ON" if enabled else "Ghost: OFF"
	if _sim_controller != null:
		_sim_controller.set_ghost_enabled(enabled)


func is_ghost_enabled() -> bool:
	if _sim_controller != null:
		return _sim_controller.is_ghost_enabled()
	return _ghost_toggle_btn != null and _ghost_toggle_btn.button_pressed


func _on_ghost_toggled(toggled_on: bool) -> void:
	set_ghost_enabled(toggled_on)


static func format_gravity_indicator(level_config: Dictionary, tel: Dictionary = {}) -> String:
	var base_g: float = float(level_config.get("gravity", LevelDefinitions.GRAVITY_1G))
	var gx: float = float(tel["grav_x"]) if tel.has("grav_x") else 0.0
	var gy: float = -base_g
	if tel.has("grav_y"):
		gy = float(tel["grav_y"])
	elif tel.has("gravity"):
		gy = float(tel["gravity"])
	var g_vec := Vector2(gx, gy)
	var g_mag: float = g_vec.length()
	var g_units: float = g_mag / LevelDefinitions.GRAVITY_1G
	if g_mag < GravityFieldOverlayScript.CALM_GRAV_EPS:
		return "GRAV: • 0.0g (0.00)"
	var arrows: PackedStringArray = PackedStringArray(["→", "↗", "↑", "↖", "←", "↙", "↓", "↘"])
	var angle_rad: float = atan2(gy, gx)
	var sector: int = posmod(int(round(angle_rad / (PI * 0.25))), 8)
	return "GRAV: %s %.1fg (%.2f)" % [arrows[sector], g_units, g_mag]


static func format_wind_indicator(wind_x: float, wind_y: float) -> String:
	var mag: float = Vector2(wind_x, wind_y).length()
	if mag < 15.0:
		return "WIND: CALM"
	var arrows: PackedStringArray = PackedStringArray(["→", "↗", "↑", "↖", "←", "↙", "↓", "↘"])
	var angle_rad: float = atan2(wind_y, wind_x)
	var sector: int = posmod(int(round(angle_rad / (PI * 0.25))), 8)
	return "WIND: %s %.0f N" % [arrows[sector], mag]


func is_editor_open() -> bool:
	return _left_pane != null and _left_pane.visible


func set_editor_open(open: bool) -> void:
	if _left_pane == null:
		return
	_left_pane.visible = open
	if _toggle_pane_btn != null:
		_toggle_pane_btn.set_pressed_no_signal(open)
		_toggle_pane_btn.text = "◀ Editor" if open else "▶ Editor"
	_on_playfield_layout_changed()


func is_console_open() -> bool:
	return _console_panel != null and _console_panel.visible


func set_console_open(open: bool) -> void:
	if _console_panel == null:
		return
	_console_panel.visible = open
	if open:
		_console_unread_errors = 0
	_refresh_console_toggle_label()


func _refresh_console_toggle_label() -> void:
	if _console_toggle_btn == null:
		return
	var open: bool = is_console_open()
	_console_toggle_btn.set_pressed_no_signal(open)
	if open:
		_console_toggle_btn.text = "Console ▼"
	elif _console_unread_errors > 0:
		_console_toggle_btn.text = "Console ▲ (%d!)" % _console_unread_errors
	else:
		_console_toggle_btn.text = "Console ▲"


func is_code_wrap_enabled() -> bool:
	return _code_edit != null and _code_edit.wrap_mode != TextEdit.LINE_WRAPPING_NONE


func set_code_wrap_enabled(enabled: bool) -> void:
	if _code_edit == null:
		return
	_code_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY if enabled else TextEdit.LINE_WRAPPING_NONE
	if _wrap_toggle_btn != null:
		_wrap_toggle_btn.set_pressed_no_signal(enabled)
		_wrap_toggle_btn.text = "Wrap: ON" if enabled else "Wrap"


func get_editor_diagnostic_text() -> String:
	return _editor_diag_btn.text if _editor_diag_btn != null else ""


func get_editor_cursor_text() -> String:
	return _editor_cursor_label.text if _editor_cursor_label != null else ""


func get_unobstructed_viewport_size() -> Vector2:
	if _right_pane != null and _right_pane.size.x >= 64.0 and _right_pane.size.y >= 64.0:
		return _right_pane.size
	var total_w: float = size.x if size.x >= 200.0 else float(ProjectSettings.get_setting("display/window/size/viewport_width", 1152))
	var total_h: float = size.y if size.y >= 200.0 else float(ProjectSettings.get_setting("display/window/size/viewport_height", 648))
	var editor_w: float = 0.0
	if _left_pane != null and _left_pane.visible:
		var split_w: float = float(_split.split_offset) if (_split != null and _split.split_offset > 0) else float(DEFAULT_EDITOR_WIDTH)
		editor_w = maxf(_left_pane.custom_minimum_size.x, split_w)
	return Vector2(maxf(200.0, total_w - editor_w), maxf(200.0, total_h - TOP_AND_BOTTOM_CHROME_HEIGHT))


func get_pad_indicator_state() -> Dictionary:
	return _last_pad_indicator.duplicate()


func get_console_lines() -> Array[String]:
	return _console_lines.duplicate()


func get_highlighted_error_lines() -> Array[int]:
	return _highlighted_error_lines.duplicate()


func get_save_manager_v2():
	return _save_v2


func set_unlock_all_sensors_for_testing(enabled: bool) -> void:
	_unlock_all_sensors_for_testing = enabled
	_refresh_v2_status_ui()


func is_unlock_all_sensors_for_testing() -> bool:
	return _unlock_all_sensors_for_testing


func is_sandbox_unlock_active() -> bool:
	return _sandbox_unlock_active


func set_sandbox_unlock_active(enabled: bool) -> void:
	var was_sandbox: bool = _sandbox_unlock_active
	_sandbox_unlock_active = enabled
	if not _sandbox_unlock_active and not is_level_accessible(_current_level_id):
		_current_level_id = SaveManagerV2.INITIAL_LEVEL_ID
		_current_seed = LevelDefinitions.get_default_seed(_current_level_id)
		if _seed_spin != null:
			_seed_spin.set_value_no_signal(_current_seed)
		_load_script_for_current_level()
	if was_sandbox and not _sandbox_unlock_active and is_node_ready():
		_preview_current_selection()
	_sync_tier_and_level_dropdowns(_current_level_id)
	_refresh_v2_status_ui()
	if _sandbox_badge != null:
		_sandbox_badge.visible = _sandbox_unlock_active
	if _sandbox_unlock_active:
		_push_console("[SANDBOX] Sandbox unlock ENABLED (in-memory only): all levels & sensors unlocked; leaderboard submissions and verified receipt exports are blocked.")
	else:
		_push_console("[SANDBOX] Sandbox unlock DISABLED: normal progression locks and verified submissions restored.")


func toggle_sandbox_unlock() -> bool:
	set_sandbox_unlock_active(not _sandbox_unlock_active)
	return _sandbox_unlock_active


func is_level_accessible(level_id: String) -> bool:
	var canonical: String = LevelDefinitions.resolve_level_id(level_id)
	if canonical.is_empty():
		return false
	if not LevelDefinitions.is_v2_level(canonical):
		return true
	if UNLOCK_ALL_LEVELS_FOR_TESTING or _sandbox_unlock_active:
		return true
	return _save_v2.is_level_unlocked(canonical)


func get_active_capability_mask(level_id: String = "") -> int:
	var target_lid: String = level_id if not level_id.is_empty() else _current_level_id
	if _sandbox_unlock_active or _unlock_all_sensors_for_testing or not LevelDefinitions.is_v2_level(target_lid):
		return CapabilityCatalog.ALL_MASK
	return _save_v2.get_capability_mask()


func get_leaderboard_client():
	return _leaderboard_client


func get_v2_panels():
	return _v2_panels


func get_current_level_id() -> String:
	return _current_level_id


func get_last_settlement() -> Dictionary:
	return _last_settlement.duplicate(true)


func set_personal_bests_path(store_path: String) -> void:
	var v2_tmp: String = store_path + ".save_v2.json"
	set_save_v2_path(v2_tmp, store_path + ".v1_none.json")
	_refresh_personal_best_label()


func set_save_v2_path(save_path: String, v1_path: String = "user://v1_unused_migration.json") -> void:
	_save_v2 = SaveManagerV2.new(save_path, v1_path, true)
	if not is_node_ready():
		return
	if _v2_panels != null:
		_v2_panels.set_save_manager(_save_v2)
	if not is_level_accessible(_current_level_id):
		_current_level_id = SaveManagerV2.INITIAL_LEVEL_ID
		_current_seed = LevelDefinitions.get_default_seed(_current_level_id)
		if _seed_spin != null:
			_seed_spin.set_value_no_signal(_current_seed)
	_sync_tier_and_level_dropdowns(_current_level_id)
	_load_script_for_current_level(true)
	_refresh_personal_best_label()
	_refresh_v2_status_ui()
	_load_matching_pb_ghost()


func set_leaderboard_client(client: RefCounted) -> void:
	_leaderboard_client = client
	if _v2_panels != null:
		_v2_panels.set_leaderboard_client(_leaderboard_client)


func select_v2_level(level_id: String, run_seed: int = -1) -> bool:
	var canonical: String = LevelDefinitions.resolve_level_id(level_id)
	if canonical.is_empty():
		return false
	if not is_level_accessible(canonical):
		_push_console("[LOCKED] Level '%s' is locked. Clear previous levels to unlock it." % canonical)
		return false
	_current_level_id = canonical
	_current_seed = LevelDefinitions.get_default_seed(canonical) if run_seed < 0 else run_seed
	if _seed_spin != null:
		_seed_spin.set_value_no_signal(_current_seed)
	_sync_tier_and_level_dropdowns(canonical)
	_load_script_for_current_level()
	_preview_current_selection()
	return true


func get_v2_status_text() -> String:
	return _v2_status_label.text if _v2_status_label != null else ""


func get_personal_best_label_text() -> String:
	return _pb_label.text if _pb_label != null else ""


func get_summary_modal_state() -> Dictionary:
	return {
		"visible": _summary_modal.visible if _summary_modal != null else false,
		"status_text": _summary_status_label.text if _summary_status_label != null else "",
		"score_text": _summary_score_label.text if _summary_score_label != null else "",
		"verify_badge": _summary_verify_label.text if _summary_verify_label != null else "",
		"verify_details": _summary_verify_details_label.text if _summary_verify_details_label != null else "",
		"pb_text": _summary_pb_label.text if _summary_pb_label != null else "",
		"v2_text": _summary_v2_label.text if _summary_v2_label != null else "",
		"full_hash": _summary_hash_field.text if _summary_hash_field != null else "",
		"breakdown_text": _summary_breakdown_label.text if _summary_breakdown_label != null else "",
		"feedback_text": _summary_feedback_label.text if _summary_feedback_label != null else "",
		"last_copied_receipt": _last_copied_receipt,
	}


func reframe_level_for_viewport(viewport_size: Vector2 = Vector2.ZERO) -> Dictionary:
	var vp: Vector2 = viewport_size if (viewport_size.x >= 64.0 and viewport_size.y >= 64.0) else get_unobstructed_viewport_size()
	var bounds: Rect2 = LevelBaseScript.compute_framing_bounds(_sim_controller.get_level_config())
	var fit: Dictionary = _camera.frame_level_bounds(bounds, vp, true)
	if _starfield_backdrop != null:
		_starfield_backdrop.set_level_bounds(bounds)
	_sync_starfield_camera(vp)
	_update_pad_arrow(vp)
	return fit


func _process(_delta: float) -> void:
	_sync_starfield_camera()
	_update_pad_arrow()


func _sync_starfield_camera(viewport_size: Vector2 = Vector2.ZERO) -> void:
	if _starfield_backdrop == null or _camera == null:
		return
	var vp: Vector2 = viewport_size if (viewport_size.x >= 64.0 and viewport_size.y >= 64.0) else get_unobstructed_viewport_size()
	_starfield_backdrop.set_camera_state(_camera.global_position, _camera.zoom.x, vp)


func get_code_text() -> String:
	return _code_edit.text if _code_edit != null else ""


func set_code_text(src: String) -> void:
	if _code_edit != null:
		_code_edit.text = src
		_update_editor_cursor_label()


func _make_chrome_style(bg: Color, border_bottom: Color, pad_x: float = 8.0, pad_y: float = 4.0) -> StyleBoxFlat:
	return UiTheme.make_chrome_style(bg, border_bottom, pad_x, pad_y, false, true)


func _make_btn_style(bg: Color, border: Color, pad_x: float = 8.0, pad_y: float = 3.0) -> StyleBoxFlat:
	return UiTheme.make_btn_style(bg, border, pad_x, pad_y)


func _style_button(btn: Button, normal_bg: Color, hover_bg: Color, pressed_bg: Color, border: Color, pad_x: float = 8.0, font_size: int = 12) -> void:
	UiTheme.style_button(btn, normal_bg, hover_bg, pressed_bg, border, pad_x, 3.0, font_size)


func _make_vdivider() -> ColorRect:
	return UiTheme.make_vdivider(18.0)


func _build_ui() -> void:
	var root_bg := ColorRect.new()
	root_bg.color = Color(0.05, 0.07, 0.11, 1.0)
	root_bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(root_bg)

	var outer_vbox := VBoxContainer.new()
	outer_vbox.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	outer_vbox.add_theme_constant_override("separation", 0)
	add_child(outer_vbox)

	# Row 1: Primary Command & Flight Simulation Bar (sized cleanly for 1152x648 with or without SANDBOX badge)
	var top_bar_panel := PanelContainer.new()
	top_bar_panel.name = "TopCommandBar"
	top_bar_panel.add_theme_stylebox_override("panel", _make_chrome_style(Color(0.07, 0.10, 0.15, 1.0), Color(0.18, 0.25, 0.35, 1.0), 6.0, 4.0))
	outer_vbox.add_child(top_bar_panel)

	var top_bar := HBoxContainer.new()
	top_bar.add_theme_constant_override("separation", 4)
	top_bar_panel.add_child(top_bar)

	_toggle_pane_btn = Button.new()
	_toggle_pane_btn.name = "ToggleEditorBtn"
	_toggle_pane_btn.text = "◀ Editor"
	_toggle_pane_btn.toggle_mode = true
	_toggle_pane_btn.button_pressed = true
	_toggle_pane_btn.focus_mode = Control.FOCUS_NONE
	_style_button(_toggle_pane_btn, Color(0.11, 0.16, 0.23, 1.0), Color(0.16, 0.22, 0.31, 1.0), Color(0.14, 0.26, 0.36, 1.0), Color(0.28, 0.40, 0.54, 0.90), 6.0, 11)
	top_bar.add_child(_toggle_pane_btn)

	var title_lbl := Label.new()
	title_lbl.text = "AUTOPILOT.SCRIPT"
	title_lbl.add_theme_font_size_override("font_size", 12)
	title_lbl.add_theme_color_override("font_color", Color(0.84, 0.92, 1.0, 1.0))
	top_bar.add_child(title_lbl)

	_sandbox_badge = Label.new()
	_sandbox_badge.name = "SandboxBadge"
	_sandbox_badge.text = "SANDBOX"
	_sandbox_badge.visible = false
	_sandbox_badge.add_theme_font_size_override("font_size", 10)
	_sandbox_badge.add_theme_color_override("font_color", Color(1.0, 0.84, 0.34, 1.0))
	_sandbox_badge.add_theme_stylebox_override("normal", _make_btn_style(Color(0.26, 0.18, 0.04, 0.95), Color(0.95, 0.72, 0.22, 0.90), 5.0, 2.0))
	top_bar.add_child(_sandbox_badge)

	top_bar.add_child(_make_vdivider())

	_tier_select = OptionButton.new()
	_tier_select.name = "TierSelect"
	_tier_select.focus_mode = Control.FOCUS_NONE
	_tier_select.fit_to_longest_item = false
	_tier_select.custom_minimum_size = Vector2(92.0, 0.0)
	_tier_select.clip_text = true
	_tier_select.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_tier_select.add_theme_font_size_override("font_size", 11)
	for t_lbl in TIER_LABELS:
		_tier_select.add_item(t_lbl)
	_tier_select.select(0)
	top_bar.add_child(_tier_select)

	_level_select = OptionButton.new()
	_level_select.name = "LevelSelect"
	_level_select.focus_mode = Control.FOCUS_NONE
	_level_select.fit_to_longest_item = false
	_level_select.clip_text = true
	_level_select.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_level_select.custom_minimum_size = Vector2(148.0, 0.0)
	_level_select.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_level_select.add_theme_font_size_override("font_size", 11)
	top_bar.add_child(_level_select)
	_populate_levels_for_tier(0)

	_mode_select = OptionButton.new()
	_mode_select.name = "ModeSelect"
	_mode_select.focus_mode = Control.FOCUS_NONE
	_mode_select.fit_to_longest_item = false
	_mode_select.custom_minimum_size = Vector2(84.0, 0.0)
	_mode_select.add_theme_font_size_override("font_size", 11)
	_mode_select.add_item("Manual")
	_mode_select.add_item("Autopilot")
	_mode_select.select(1)
	top_bar.add_child(_mode_select)

	_launch_btn = Button.new()
	_launch_btn.name = "LaunchBtn"
	_launch_btn.text = "Launch / Run"
	_launch_btn.focus_mode = Control.FOCUS_NONE
	_style_button(_launch_btn, Color(0.10, 0.42, 0.28, 1.0), Color(0.14, 0.52, 0.35, 1.0), Color(0.08, 0.34, 0.22, 1.0), Color(0.32, 0.86, 0.56, 0.95), 8.0, 11)
	top_bar.add_child(_launch_btn)

	_pause_btn = Button.new()
	_pause_btn.name = "PauseBtn"
	_pause_btn.text = "Pause"
	_pause_btn.toggle_mode = true
	_pause_btn.focus_mode = Control.FOCUS_NONE
	_style_button(_pause_btn, Color(0.12, 0.16, 0.23, 1.0), Color(0.17, 0.22, 0.30, 1.0), Color(0.42, 0.30, 0.08, 1.0), Color(0.30, 0.40, 0.54, 0.85), 6.0, 11)
	top_bar.add_child(_pause_btn)

	var speed_group := HBoxContainer.new()
	speed_group.name = "SpeedControlsGroup"
	speed_group.add_theme_constant_override("separation", 2)
	top_bar.add_child(speed_group)

	_speed_1x_btn = Button.new()
	_speed_1x_btn.text = "1x"
	_speed_1x_btn.toggle_mode = true
	_speed_1x_btn.button_pressed = true
	_speed_1x_btn.focus_mode = Control.FOCUS_NONE
	_style_button(_speed_1x_btn, Color(0.10, 0.14, 0.20, 1.0), Color(0.16, 0.22, 0.30, 1.0), Color(0.15, 0.34, 0.48, 1.0), Color(0.28, 0.44, 0.60, 0.85), 5.0, 11)
	speed_group.add_child(_speed_1x_btn)

	_speed_2x_btn = Button.new()
	_speed_2x_btn.text = "2x"
	_speed_2x_btn.toggle_mode = true
	_speed_2x_btn.focus_mode = Control.FOCUS_NONE
	_style_button(_speed_2x_btn, Color(0.10, 0.14, 0.20, 1.0), Color(0.16, 0.22, 0.30, 1.0), Color(0.15, 0.34, 0.48, 1.0), Color(0.28, 0.44, 0.60, 0.85), 5.0, 11)
	speed_group.add_child(_speed_2x_btn)

	_speed_4x_btn = Button.new()
	_speed_4x_btn.text = "4x"
	_speed_4x_btn.toggle_mode = true
	_speed_4x_btn.focus_mode = Control.FOCUS_NONE
	_style_button(_speed_4x_btn, Color(0.10, 0.14, 0.20, 1.0), Color(0.16, 0.22, 0.30, 1.0), Color(0.15, 0.34, 0.48, 1.0), Color(0.28, 0.44, 0.60, 0.85), 5.0, 11)
	speed_group.add_child(_speed_4x_btn)

	_ghost_toggle_btn = Button.new()
	_ghost_toggle_btn.name = "GhostToggleBtn"
	_ghost_toggle_btn.text = "Ghost: ON"
	_ghost_toggle_btn.toggle_mode = true
	_ghost_toggle_btn.button_pressed = true
	_ghost_toggle_btn.focus_mode = Control.FOCUS_NONE
	_style_button(_ghost_toggle_btn, Color(0.10, 0.14, 0.20, 1.0), Color(0.16, 0.22, 0.30, 1.0), Color(0.10, 0.28, 0.38, 1.0), Color(0.28, 0.54, 0.68, 0.85), 6.0, 11)
	top_bar.add_child(_ghost_toggle_btn)

	_reset_btn = Button.new()
	_reset_btn.name = "ResetBtn"
	_reset_btn.text = "Reset"
	_reset_btn.focus_mode = Control.FOCUS_NONE
	_style_button(_reset_btn, Color(0.13, 0.16, 0.22, 1.0), Color(0.20, 0.24, 0.32, 1.0), Color(0.10, 0.12, 0.18, 1.0), Color(0.30, 0.38, 0.50, 0.85), 6.0, 11)
	top_bar.add_child(_reset_btn)

	# Row 2: Mission Utility Bar (Seed, Challenge/Receipt, Upgrades/Leaderboard/Save JSON — always fits inside 1152px)
	var util_bar_panel := PanelContainer.new()
	util_bar_panel.name = "MissionUtilityBar"
	util_bar_panel.add_theme_stylebox_override("panel", _make_chrome_style(Color(0.055, 0.08, 0.125, 1.0), Color(0.15, 0.22, 0.31, 1.0), 6.0, 3.0))
	outer_vbox.add_child(util_bar_panel)

	var util_bar := HBoxContainer.new()
	util_bar.add_theme_constant_override("separation", 4)
	util_bar_panel.add_child(util_bar)

	var seed_lbl := Label.new()
	seed_lbl.text = "Seed:"
	seed_lbl.add_theme_font_size_override("font_size", 11)
	seed_lbl.add_theme_color_override("font_color", Color(0.66, 0.76, 0.88, 1.0))
	util_bar.add_child(seed_lbl)

	_seed_spin = SpinBox.new()
	_seed_spin.min_value = 0
	_seed_spin.max_value = 999999
	_seed_spin.step = 1
	_seed_spin.value = _current_seed
	_seed_spin.custom_minimum_size = Vector2(76.0, 0.0)
	util_bar.add_child(_seed_spin)

	_default_seed_btn = Button.new()
	_default_seed_btn.text = "Default"
	_default_seed_btn.focus_mode = Control.FOCUS_NONE
	_style_button(_default_seed_btn, Color(0.10, 0.14, 0.20, 1.0), Color(0.15, 0.20, 0.28, 1.0), Color(0.08, 0.11, 0.16, 1.0), Color(0.24, 0.33, 0.45, 0.85), 6.0, 11)
	util_bar.add_child(_default_seed_btn)

	_randomize_seed_btn = Button.new()
	_randomize_seed_btn.text = "Random"
	_randomize_seed_btn.focus_mode = Control.FOCUS_NONE
	_style_button(_randomize_seed_btn, Color(0.10, 0.14, 0.20, 1.0), Color(0.15, 0.20, 0.28, 1.0), Color(0.08, 0.11, 0.16, 1.0), Color(0.24, 0.33, 0.45, 0.85), 6.0, 11)
	util_bar.add_child(_randomize_seed_btn)

	util_bar.add_child(_make_vdivider())

	_receipt_input = LineEdit.new()
	_receipt_input.name = "ReceiptSeedInput"
	_receipt_input.placeholder_text = "Paste receipt or level:seed (e.g. E01:101)"
	_receipt_input.custom_minimum_size = Vector2(120.0, 0.0)
	_receipt_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UiTheme.style_text_box(_receipt_input, 11, 6.0, 2.0)
	util_bar.add_child(_receipt_input)

	_load_receipt_btn = Button.new()
	_load_receipt_btn.name = "LoadReceiptBtn"
	_load_receipt_btn.text = "Load"
	_load_receipt_btn.focus_mode = Control.FOCUS_NONE
	_style_button(_load_receipt_btn, Color(0.10, 0.14, 0.20, 1.0), Color(0.15, 0.20, 0.28, 1.0), Color(0.08, 0.11, 0.16, 1.0), Color(0.24, 0.33, 0.45, 0.85), 6.0, 11)
	util_bar.add_child(_load_receipt_btn)

	_paste_receipt_btn = Button.new()
	_paste_receipt_btn.name = "PasteReceiptBtn"
	_paste_receipt_btn.text = "Paste Receipt"
	_paste_receipt_btn.focus_mode = Control.FOCUS_NONE
	_style_button(_paste_receipt_btn, Color(0.10, 0.14, 0.20, 1.0), Color(0.15, 0.20, 0.28, 1.0), Color(0.08, 0.11, 0.16, 1.0), Color(0.24, 0.33, 0.45, 0.85), 6.0, 11)
	util_bar.add_child(_paste_receipt_btn)

	util_bar.add_child(_make_vdivider())

	_upgrades_btn = Button.new()
	_upgrades_btn.name = "UpgradesBtn"
	_upgrades_btn.text = "Upgrades"
	_upgrades_btn.focus_mode = Control.FOCUS_NONE
	_style_button(_upgrades_btn, Color(0.11, 0.16, 0.24, 1.0), Color(0.16, 0.24, 0.36, 1.0), Color(0.09, 0.13, 0.20, 1.0), Color(0.30, 0.46, 0.64, 0.90), 7.0, 11)
	util_bar.add_child(_upgrades_btn)

	_leaderboard_btn = Button.new()
	_leaderboard_btn.name = "LeaderboardBtn"
	_leaderboard_btn.text = "Leaderboard"
	_leaderboard_btn.focus_mode = Control.FOCUS_NONE
	_style_button(_leaderboard_btn, Color(0.11, 0.16, 0.24, 1.0), Color(0.16, 0.24, 0.36, 1.0), Color(0.09, 0.13, 0.20, 1.0), Color(0.30, 0.46, 0.64, 0.90), 7.0, 11)
	util_bar.add_child(_leaderboard_btn)

	_save_json_btn = Button.new()
	_save_json_btn.name = "SaveJsonBtn"
	_save_json_btn.text = "Save JSON"
	_save_json_btn.focus_mode = Control.FOCUS_NONE
	_style_button(_save_json_btn, Color(0.11, 0.16, 0.24, 1.0), Color(0.16, 0.24, 0.36, 1.0), Color(0.09, 0.13, 0.20, 1.0), Color(0.30, 0.46, 0.64, 0.90), 7.0, 11)
	util_bar.add_child(_save_json_btn)

	# Main Split-Pane Layout (Collapsible Code/Console Drawer + Generous Flight Viewport)
	_split = HSplitContainer.new()
	_split.name = "MainWorkspaceSplit"
	_split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_split.split_offset = DEFAULT_EDITOR_WIDTH
	outer_vbox.add_child(_split)

	# Left Pane (Dedicated Collapsible Script Editor & Console Drawer)
	_left_pane = PanelContainer.new()
	_left_pane.name = "EditorDrawer"
	_left_pane.custom_minimum_size = Vector2(MIN_EDITOR_WIDTH, 0.0)
	_left_pane.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var drawer_style := StyleBoxFlat.new()
	drawer_style.bg_color = Color(0.06, 0.085, 0.13, 1.0)
	drawer_style.border_color = Color(0.17, 0.24, 0.34, 1.0)
	drawer_style.border_width_right = 1
	drawer_style.content_margin_left = 8.0
	drawer_style.content_margin_right = 8.0
	drawer_style.content_margin_top = 6.0
	drawer_style.content_margin_bottom = 6.0
	_left_pane.add_theme_stylebox_override("panel", drawer_style)
	_split.add_child(_left_pane)

	var left_vbox := VBoxContainer.new()
	left_vbox.add_theme_constant_override("separation", 6)
	_left_pane.add_child(left_vbox)

	# Single-Row Editor Toolbar
	var editor_tools := HBoxContainer.new()
	editor_tools.name = "EditorToolbar"
	editor_tools.add_theme_constant_override("separation", 5)
	left_vbox.add_child(editor_tools)

	_editor_mode_label = Label.new()
	_editor_mode_label.text = "SCRIPT"
	_editor_mode_label.add_theme_font_size_override("font_size", 11)
	_editor_mode_label.add_theme_color_override("font_color", Color(0.68, 0.80, 0.94, 1.0))
	editor_tools.add_child(_editor_mode_label)

	var editor_spacer := Control.new()
	editor_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	editor_tools.add_child(editor_spacer)

	var template_btn := Button.new()
	template_btn.name = "LoadTemplateBtn"
	template_btn.text = "Starter"
	template_btn.tooltip_text = "Reset to Starter Template"
	template_btn.focus_mode = Control.FOCUS_NONE
	_style_button(template_btn, Color(0.10, 0.14, 0.20, 1.0), Color(0.16, 0.22, 0.30, 1.0), Color(0.08, 0.11, 0.16, 1.0), Color(0.24, 0.33, 0.45, 0.85), 6.0)
	template_btn.pressed.connect(_on_load_template_pressed)
	editor_tools.add_child(template_btn)

	var copy_btn := Button.new()
	copy_btn.name = "CopyBtn"
	copy_btn.text = "Copy"
	copy_btn.focus_mode = Control.FOCUS_NONE
	_style_button(copy_btn, Color(0.10, 0.14, 0.20, 1.0), Color(0.16, 0.22, 0.30, 1.0), Color(0.08, 0.11, 0.16, 1.0), Color(0.24, 0.33, 0.45, 0.85), 6.0)
	copy_btn.pressed.connect(_on_copy_pressed)
	editor_tools.add_child(copy_btn)

	var paste_btn := Button.new()
	paste_btn.name = "PasteBtn"
	paste_btn.text = "Paste"
	paste_btn.focus_mode = Control.FOCUS_NONE
	_style_button(paste_btn, Color(0.10, 0.14, 0.20, 1.0), Color(0.16, 0.22, 0.30, 1.0), Color(0.08, 0.11, 0.16, 1.0), Color(0.24, 0.33, 0.45, 0.85), 6.0)
	paste_btn.pressed.connect(_on_paste_pressed)
	editor_tools.add_child(paste_btn)

	_wrap_toggle_btn = Button.new()
	_wrap_toggle_btn.name = "CodeWrapBtn"
	_wrap_toggle_btn.text = "Wrap"
	_wrap_toggle_btn.tooltip_text = "Toggle soft line wrapping vs horizontal scrolling"
	_wrap_toggle_btn.toggle_mode = true
	_wrap_toggle_btn.button_pressed = false
	_wrap_toggle_btn.focus_mode = Control.FOCUS_NONE
	_style_button(_wrap_toggle_btn, Color(0.10, 0.14, 0.20, 1.0), Color(0.16, 0.22, 0.30, 1.0), Color(0.13, 0.24, 0.34, 1.0), Color(0.26, 0.38, 0.52, 0.85), 6.0)
	editor_tools.add_child(_wrap_toggle_btn)

	_console_toggle_btn = Button.new()
	_console_toggle_btn.name = "ConsoleToggleBtn"
	_console_toggle_btn.text = "Console ▼"
	_console_toggle_btn.toggle_mode = true
	_console_toggle_btn.button_pressed = true
	_console_toggle_btn.focus_mode = Control.FOCUS_NONE
	_style_button(_console_toggle_btn, Color(0.10, 0.14, 0.20, 1.0), Color(0.16, 0.22, 0.30, 1.0), Color(0.13, 0.24, 0.34, 1.0), Color(0.26, 0.38, 0.52, 0.85), 6.0)
	editor_tools.add_child(_console_toggle_btn)

	# Vertical split between CodeEdit+StatusStrip and collapsible Console drawer
	_editor_console_split = VSplitContainer.new()
	_editor_console_split.name = "EditorConsoleSplit"
	_editor_console_split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_editor_console_split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left_vbox.add_child(_editor_console_split)

	var editor_top_box := VBoxContainer.new()
	editor_top_box.name = "EditorPaneTop"
	editor_top_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	editor_top_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	editor_top_box.add_theme_constant_override("separation", 3)
	_editor_console_split.add_child(editor_top_box)

	# CodeEdit with Syntax Highlighting, Line Numbers, and Clean Horizontal Scroll / Optional Wrap
	_code_edit = CodeEdit.new()
	_code_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_code_edit.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_code_edit.custom_minimum_size = Vector2(0.0, 160.0)
	_code_edit.gutters_draw_line_numbers = true
	_code_edit.highlight_current_line = true
	_code_edit.highlight_all_occurrences = true
	_code_edit.indent_automatic = true
	_code_edit.indent_size = 4
	_code_edit.auto_brace_completion_enabled = true
	_code_edit.caret_blink = true
	_code_edit.draw_tabs = true
	_code_edit.scroll_smooth = true
	_code_edit.scroll_past_end_of_file = true
	_code_edit.wrap_mode = TextEdit.LINE_WRAPPING_NONE
	_code_edit.syntax_highlighter = DslHighlighterScript.new()
	UiTheme.style_text_box(_code_edit, 13, 6.0, 6.0)
	editor_top_box.add_child(_code_edit)

	# Non-overlapping Editor Status & Diagnostic Strip (clicks jump to error line)
	var editor_status_panel := PanelContainer.new()
	editor_status_panel.name = "EditorStatusStrip"
	editor_status_panel.add_theme_stylebox_override("panel", UiTheme.make_panel_style(Color(0.045, 0.068, 0.105, 1.0), UiTheme.BORDER_SUBTLE, 6.0, 2.0, 4))
	editor_top_box.add_child(editor_status_panel)

	var editor_status_row := HBoxContainer.new()
	editor_status_row.add_theme_constant_override("separation", 8)
	editor_status_panel.add_child(editor_status_row)

	_editor_diag_btn = Button.new()
	_editor_diag_btn.name = "EditorDiagnosticBtn"
	_editor_diag_btn.flat = true
	_editor_diag_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_editor_diag_btn.clip_text = true
	_editor_diag_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_editor_diag_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_editor_diag_btn.focus_mode = Control.FOCUS_NONE
	_editor_diag_btn.text = "Ready"
	_editor_diag_btn.add_theme_font_size_override("font_size", 11)
	_editor_diag_btn.add_theme_color_override("font_color", UiTheme.TEXT_MUTED)
	editor_status_row.add_child(_editor_diag_btn)

	_editor_cursor_label = Label.new()
	_editor_cursor_label.name = "EditorCursorLabel"
	_editor_cursor_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_editor_cursor_label.text = "Ln 1, Col 1"
	_editor_cursor_label.add_theme_font_size_override("font_size", 11)
	_editor_cursor_label.add_theme_color_override("font_color", UiTheme.TEXT_MUTED)
	editor_status_row.add_child(_editor_cursor_label)

	# Collapsible Ring-Buffered Error / Debug Console
	_console_panel = VBoxContainer.new()
	_console_panel.name = "ConsoleDrawer"
	_console_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_console_panel.add_theme_constant_override("separation", 3)
	_editor_console_split.add_child(_console_panel)

	var console_header_row := HBoxContainer.new()
	console_header_row.add_theme_constant_override("separation", 6)
	_console_panel.add_child(console_header_row)

	var console_header := Label.new()
	console_header.text = "Console (Errors & Debug — 1024-line buffer)"
	console_header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	console_header.clip_text = true
	console_header.add_theme_font_size_override("font_size", 11)
	console_header.add_theme_color_override("font_color", Color(0.64, 0.74, 0.86, 1.0))
	console_header_row.add_child(console_header)

	_console_clear_btn = Button.new()
	_console_clear_btn.name = "ClearConsoleBtn"
	_console_clear_btn.text = "Clear"
	_console_clear_btn.focus_mode = Control.FOCUS_NONE
	_style_button(_console_clear_btn, Color(0.09, 0.13, 0.19, 1.0), Color(0.15, 0.20, 0.28, 1.0), Color(0.07, 0.10, 0.15, 1.0), Color(0.22, 0.30, 0.42, 0.80), 6.0)
	console_header_row.add_child(_console_clear_btn)

	_console_output = TextEdit.new()
	_console_output.editable = false
	_console_output.custom_minimum_size = Vector2(0.0, 108.0)
	_console_output.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_console_output.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_console_output.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_console_output.scroll_smooth = true
	UiTheme.style_text_box(_console_output, 11, 6.0, 5.0)
	_console_panel.add_child(_console_output)

	# Right Pane (Generous Flight Viewport + Non-Blocking FlightHud + Pad Arrow + Modals)
	_right_pane = Control.new()
	_right_pane.name = "FlightViewportPane"
	_right_pane.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_right_pane.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_right_pane.clip_contents = true
	_split.add_child(_right_pane)

	_vp_container = SubViewportContainer.new()
	_vp_container.stretch = true
	_vp_container.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_vp_container.gui_input.connect(_on_viewport_gui_input)
	_right_pane.add_child(_vp_container)

	_sub_vp = SubViewport.new()
	_sub_vp.handle_input_locally = false
	_sub_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_vp_container.add_child(_sub_vp)

	# Sky backdrop inside viewport world
	var world_bg := Polygon2D.new()
	world_bg.z_index = -100
	world_bg.color = Color(0.035, 0.055, 0.095, 1.0)
	world_bg.polygon = PackedVector2Array([
		Vector2(-3000.0, -3000.0),
		Vector2(3000.0, -3000.0),
		Vector2(3000.0, 3000.0),
		Vector2(-3000.0, 3000.0),
	])
	_sub_vp.add_child(world_bg)

	_starfield_backdrop = StarfieldBackdropScript.new()
	_starfield_backdrop.name = "StarfieldBackdrop"
	_sub_vp.add_child(_starfield_backdrop)

	_wind_field_overlay = WindFieldOverlayScript.new()
	_wind_field_overlay.name = "WindFieldOverlay"
	_sub_vp.add_child(_wind_field_overlay)

	_gravity_field_overlay = GravityFieldOverlayScript.new()
	_gravity_field_overlay.name = "GravityFieldOverlay"
	_sub_vp.add_child(_gravity_field_overlay)

	_sim_controller = SimControllerScript.new()
	_sim_controller.name = "SimulationController"
	_sub_vp.add_child(_sim_controller)

	_camera = GameCameraScript.new()
	_camera.name = "GameCamera"
	_sub_vp.add_child(_camera)

	# Off-Screen Landing Pad Directional Arrow Overlay (inside unobstructed playfield)
	var arrow_layer := Control.new()
	arrow_layer.name = "PadArrowLayer"
	arrow_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	arrow_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_right_pane.add_child(arrow_layer)

	_pad_arrow_root = Node2D.new()
	_pad_arrow_root.name = "PadDirectionArrow"
	_pad_arrow_root.visible = false
	arrow_layer.add_child(_pad_arrow_root)

	_pad_arrow_shape = Polygon2D.new()
	_pad_arrow_shape.color = Color(0.32, 0.96, 0.58, 0.95)
	_pad_arrow_shape.polygon = PackedVector2Array([
		Vector2(14.0, 0.0),
		Vector2(-10.0, -9.0),
		Vector2(-5.0, 0.0),
		Vector2(-10.0, 9.0),
	])
	_pad_arrow_root.add_child(_pad_arrow_shape)

	_pad_arrow_label = Label.new()
	_pad_arrow_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pad_arrow_label.text = "PAD"
	_pad_arrow_label.modulate = Color(0.75, 1.0, 0.85, 1.0)
	_pad_arrow_label.visible = false
	arrow_layer.add_child(_pad_arrow_label)

	# Structured Split-Corner Flight HUD (strictly mouse-transparent)
	_flight_hud = FlightHudScript.new()
	_right_pane.add_child(_flight_hud)
	_hud_grav_badge = _flight_hud.get_gravity_badge()
	_hud_fault_badge = _flight_hud.get_fault_badge()
	_manual_hint_label = _flight_hud.get_manual_hint_label()

	# End-of-Run Summary Modal & v2 Overlays
	_build_summary_modal(_right_pane)
	_v2_panels.setup(
		_right_pane,
		_save_v2,
		_leaderboard_client,
		Callable(self, "_on_v2_state_changed"),
		Callable(self, "_push_console"),
		Callable(self, "_get_v2_panel_context"),
		_web_bridge
	)

	# Bottom Full-Width Mission Status Strip (balanced spacing & clean right-edge margin at 1152x648)
	var bottom_bar_panel := PanelContainer.new()
	bottom_bar_panel.name = "MissionStatusBar"
	bottom_bar_panel.add_theme_stylebox_override("panel", UiTheme.make_chrome_style(UiTheme.BG_SUBCHROME, UiTheme.BORDER_SUBTLE, 8.0, 5.0, true, false))
	outer_vbox.add_child(bottom_bar_panel)

	var bottom_bar := HBoxContainer.new()
	bottom_bar.add_theme_constant_override("separation", 8)
	bottom_bar_panel.add_child(bottom_bar)

	_pb_label = Label.new()
	_pb_label.name = "PersonalBestLabel"
	_pb_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pb_label.size_flags_stretch_ratio = 1.25
	_pb_label.custom_minimum_size = Vector2(120.0, 0.0)
	_pb_label.clip_text = true
	_pb_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_pb_label.mouse_filter = Control.MOUSE_FILTER_PASS
	_pb_label.add_theme_font_size_override("font_size", 11)
	_pb_label.modulate = Color(0.76, 0.90, 0.82, 1.0)
	_pb_label.text = _save_v2.format_best_summary(_current_level_id, _current_mode, _current_seed)
	_pb_label.tooltip_text = _pb_label.text
	bottom_bar.add_child(_pb_label)

	bottom_bar.add_child(UiTheme.make_vdivider(14.0))

	_v2_status_label = Label.new()
	_v2_status_label.name = "V2StatusLabel"
	_v2_status_label.size_flags_horizontal = Control.SIZE_SHRINK_END
	_v2_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_v2_status_label.mouse_filter = Control.MOUSE_FILTER_PASS
	_v2_status_label.add_theme_font_size_override("font_size", 11)
	_v2_status_label.modulate = Color(0.84, 0.90, 0.98, 1.0)
	bottom_bar.add_child(_v2_status_label)


func _update_summary_modal_bounds() -> void:
	if _summary_modal == null:
		return
	var vp_w: float = get_unobstructed_viewport_size().x
	var half_w: float = clampf(vp_w * 0.46, 180.0, 280.0)
	_summary_modal.offset_left = -half_w
	_summary_modal.offset_right = half_w


func _build_summary_modal(parent_node: Control) -> void:
	_summary_modal = PanelContainer.new()
	_summary_modal.name = "RunSummaryModal"
	_summary_modal.visible = false
	_summary_modal.anchor_left = 0.5
	_summary_modal.anchor_top = 0.05
	_summary_modal.anchor_right = 0.5
	_summary_modal.anchor_bottom = 0.95
	_summary_modal.offset_left = -280.0
	_summary_modal.offset_top = 0.0
	_summary_modal.offset_right = 280.0
	_summary_modal.offset_bottom = 0.0
	_summary_modal.add_theme_stylebox_override("panel", UiTheme.make_panel_style(UiTheme.BG_PANEL, UiTheme.BORDER_PANEL, 16.0, 12.0, 8))
	parent_node.add_child(_summary_modal)
	_update_summary_modal_bounds()

	var outer_vbox := VBoxContainer.new()
	outer_vbox.add_theme_constant_override("separation", 8)
	_summary_modal.add_child(outer_vbox)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	outer_vbox.add_child(scroll)

	var vbox := VBoxContainer.new()
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.add_theme_constant_override("separation", 8)
	scroll.add_child(vbox)

	# Hero Outcome & Verification Card
	var hero_card := PanelContainer.new()
	hero_card.name = "SummaryHeroCard"
	hero_card.add_theme_stylebox_override("panel", UiTheme.make_panel_style(UiTheme.BG_CARD, UiTheme.BORDER_CARD, 12.0, 9.0, 6))
	vbox.add_child(hero_card)

	var hero_vbox := VBoxContainer.new()
	hero_vbox.add_theme_constant_override("separation", 4)
	hero_card.add_child(hero_vbox)

	_summary_status_label = Label.new()
	_summary_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_summary_status_label.add_theme_font_size_override("font_size", 20)
	_summary_status_label.text = "LANDED"
	hero_vbox.add_child(_summary_status_label)

	_summary_score_label = Label.new()
	_summary_score_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_summary_score_label.add_theme_font_size_override("font_size", 15)
	_summary_score_label.add_theme_color_override("font_color", UiTheme.TEXT_PRIMARY)
	_summary_score_label.text = "Score: 0 / 1000"
	hero_vbox.add_child(_summary_score_label)

	_summary_verify_label = Label.new()
	_summary_verify_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_summary_verify_label.add_theme_font_size_override("font_size", 12)
	_summary_verify_label.text = "Score Verification: PENDING"
	hero_vbox.add_child(_summary_verify_label)

	_summary_verify_details_label = Label.new()
	_summary_verify_details_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_summary_verify_details_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary_verify_details_label.add_theme_font_size_override("font_size", 11)
	_summary_verify_details_label.modulate = Color(0.84, 0.90, 0.96, 1.0)
	_summary_verify_details_label.text = ""
	hero_vbox.add_child(_summary_verify_details_label)

	# Personal Best & v2 Campaign Settlement Card
	var prog_card := PanelContainer.new()
	prog_card.name = "SummaryProgressionCard"
	prog_card.add_theme_stylebox_override("panel", UiTheme.make_panel_style(Color(0.065, 0.10, 0.155, 0.95), UiTheme.BORDER_SUBTLE, 10.0, 7.0, 6))
	vbox.add_child(prog_card)

	var prog_vbox := VBoxContainer.new()
	prog_vbox.add_theme_constant_override("separation", 4)
	prog_card.add_child(prog_vbox)

	_summary_pb_label = Label.new()
	_summary_pb_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_summary_pb_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary_pb_label.add_theme_font_size_override("font_size", 12)
	_summary_pb_label.modulate = Color(0.95, 0.86, 0.45, 1.0)
	_summary_pb_label.text = ""
	prog_vbox.add_child(_summary_pb_label)

	_summary_v2_label = Label.new()
	_summary_v2_label.name = "SummaryV2Label"
	_summary_v2_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_summary_v2_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary_v2_label.add_theme_font_size_override("font_size", 12)
	_summary_v2_label.modulate = Color(0.70, 0.92, 0.98, 1.0)
	_summary_v2_label.text = ""
	prog_vbox.add_child(_summary_v2_label)

	# Score Breakdown & Full Verification Hash Card
	var detail_card := PanelContainer.new()
	detail_card.name = "SummaryDetailsCard"
	detail_card.add_theme_stylebox_override("panel", UiTheme.make_panel_style(UiTheme.BG_RECESSED, UiTheme.BORDER_SUBTLE, 10.0, 8.0, 6))
	vbox.add_child(detail_card)

	var detail_vbox := VBoxContainer.new()
	detail_vbox.add_theme_constant_override("separation", 6)
	detail_card.add_child(detail_vbox)

	_summary_breakdown_label = Label.new()
	_summary_breakdown_label.add_theme_font_size_override("font_size", 12)
	_summary_breakdown_label.add_theme_color_override("font_color", UiTheme.TEXT_SECONDARY)
	_summary_breakdown_label.text = ""
	detail_vbox.add_child(_summary_breakdown_label)

	detail_vbox.add_child(UiTheme.make_hdivider())

	var hash_row := HBoxContainer.new()
	hash_row.add_theme_constant_override("separation", 6)
	detail_vbox.add_child(hash_row)

	var hash_lbl := Label.new()
	hash_lbl.text = "Run Hash:"
	hash_lbl.add_theme_font_size_override("font_size", 11)
	hash_lbl.add_theme_color_override("font_color", UiTheme.TEXT_MUTED)
	hash_row.add_child(hash_lbl)

	_summary_hash_field = LineEdit.new()
	_summary_hash_field.name = "SummaryFullHashField"
	_summary_hash_field.editable = false
	_summary_hash_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_summary_hash_field.text = ""
	UiTheme.style_text_box(_summary_hash_field, 11, 6.0, 3.0)
	hash_row.add_child(_summary_hash_field)

	# Pinned Action Footer
	outer_vbox.add_child(UiTheme.make_hdivider())

	_summary_feedback_label = Label.new()
	_summary_feedback_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_summary_feedback_label.add_theme_font_size_override("font_size", 11)
	_summary_feedback_label.modulate = Color(0.42, 0.95, 0.65, 1.0)
	_summary_feedback_label.text = ""
	outer_vbox.add_child(_summary_feedback_label)

	var btn_row_top := HBoxContainer.new()
	btn_row_top.alignment = BoxContainer.ALIGNMENT_CENTER
	btn_row_top.add_theme_constant_override("separation", 8)
	outer_vbox.add_child(btn_row_top)

	var verify_btn := Button.new()
	verify_btn.name = "VerifyScoreBtn"
	verify_btn.text = "Verify Score"
	verify_btn.focus_mode = Control.FOCUS_NONE
	UiTheme.style_secondary_button(verify_btn, 10.0, 4.0)
	verify_btn.pressed.connect(_on_verify_score_pressed)
	btn_row_top.add_child(verify_btn)

	_summary_copy_receipt_btn = Button.new()
	_summary_copy_receipt_btn.name = "CopyReceiptBtn"
	_summary_copy_receipt_btn.text = "Copy Receipt"
	_summary_copy_receipt_btn.focus_mode = Control.FOCUS_NONE
	UiTheme.style_secondary_button(_summary_copy_receipt_btn, 10.0, 4.0)
	_summary_copy_receipt_btn.pressed.connect(_on_copy_receipt_pressed)
	btn_row_top.add_child(_summary_copy_receipt_btn)

	_summary_submit_lb_btn = Button.new()
	_summary_submit_lb_btn.name = "SubmitLeaderboardBtn"
	_summary_submit_lb_btn.text = "Submit LB"
	_summary_submit_lb_btn.focus_mode = Control.FOCUS_NONE
	UiTheme.style_accent_button(_summary_submit_lb_btn, 10.0, 4.0)
	_summary_submit_lb_btn.pressed.connect(_on_summary_submit_lb_pressed)
	btn_row_top.add_child(_summary_submit_lb_btn)

	var btn_row_bottom := HBoxContainer.new()
	btn_row_bottom.alignment = BoxContainer.ALIGNMENT_CENTER
	btn_row_bottom.add_theme_constant_override("separation", 8)
	outer_vbox.add_child(btn_row_bottom)

	var retry_btn := Button.new()
	retry_btn.text = "Retry Seed"
	retry_btn.focus_mode = Control.FOCUS_NONE
	UiTheme.style_primary_button(retry_btn, 12.0, 4.0)
	retry_btn.pressed.connect(_on_launch_pressed)
	btn_row_bottom.add_child(retry_btn)

	_summary_next_btn = Button.new()
	_summary_next_btn.text = "Next Level"
	_summary_next_btn.focus_mode = Control.FOCUS_NONE
	UiTheme.style_accent_button(_summary_next_btn, 12.0, 4.0)
	_summary_next_btn.pressed.connect(_on_next_level_pressed)
	btn_row_bottom.add_child(_summary_next_btn)

	var close_btn := Button.new()
	close_btn.text = "Dismiss"
	close_btn.focus_mode = Control.FOCUS_NONE
	UiTheme.style_secondary_button(close_btn, 10.0, 4.0)
	close_btn.pressed.connect(func(): _summary_modal.visible = false)
	btn_row_bottom.add_child(close_btn)


func _wire_signals() -> void:
	_toggle_pane_btn.pressed.connect(_on_toggle_pane_pressed)
	_launch_btn.pressed.connect(_on_launch_pressed)
	_pause_btn.toggled.connect(_on_pause_toggled)
	_speed_1x_btn.pressed.connect(func(): _set_sim_speed(1.0))
	_speed_2x_btn.pressed.connect(func(): _set_sim_speed(2.0))
	_speed_4x_btn.pressed.connect(func(): _set_sim_speed(4.0))
	_ghost_toggle_btn.toggled.connect(_on_ghost_toggled)
	_reset_btn.pressed.connect(_on_reset_pressed)

	_tier_select.item_selected.connect(_on_tier_selected)
	_level_select.item_selected.connect(_on_level_selected)
	_seed_spin.value_changed.connect(_on_seed_changed)
	_default_seed_btn.pressed.connect(_on_default_seed_pressed)
	_randomize_seed_btn.pressed.connect(_on_randomize_seed_pressed)
	_mode_select.item_selected.connect(_on_mode_selected)
	_load_receipt_btn.pressed.connect(_on_load_receipt_pressed)
	_paste_receipt_btn.pressed.connect(_on_paste_receipt_pressed)
	_receipt_input.text_submitted.connect(func(txt: String): load_receipt_or_seed_text(txt))
	_receipt_input.gui_input.connect(_on_receipt_input_gui_input)
	_upgrades_btn.pressed.connect(func():
		if _summary_modal != null:
			_summary_modal.visible = false
		_v2_panels.open_upgrades()
	)
	_leaderboard_btn.pressed.connect(func():
		if _summary_modal != null:
			_summary_modal.visible = false
		_v2_panels.open_leaderboard()
	)
	_save_json_btn.pressed.connect(func():
		if _summary_modal != null:
			_summary_modal.visible = false
		_v2_panels.open_save_json()
	)
	_wrap_toggle_btn.toggled.connect(set_code_wrap_enabled)
	_editor_diag_btn.pressed.connect(_on_editor_diag_pressed)
	_console_toggle_btn.pressed.connect(_on_toggle_console_pressed)
	_console_clear_btn.pressed.connect(_on_clear_console_pressed)
	_code_edit.text_changed.connect(_on_code_edit_text_changed)
	_code_edit.caret_changed.connect(_update_editor_cursor_label)

	_sim_controller.telemetry_updated.connect(_on_telemetry_updated)
	_sim_controller.run_finished.connect(_on_run_finished)
	_sim_controller.vm_fault_recorded.connect(_on_vm_fault_recorded)
	_right_pane.resized.connect(_on_playfield_layout_changed)
	_split.dragged.connect(func(_offset: int): _on_playfield_layout_changed())


func _configure_web_bridge() -> void:
	_web_bridge.configure_qa_handlers(
		Callable(self, "_qa_load_script"),
		Callable(self, "_qa_start_run"),
		Callable(self, "_qa_get_result"),
		Callable(self, "_qa_verify_score")
	)


func _qa_verify_score() -> Dictionary:
	return verify_last_run_inline()


func _qa_load_script(src: String) -> Dictionary:
	set_code_text(src)
	_clear_error_highlights()
	var res: Dictionary = _sim_controller.compile_script_preview(src, get_active_capability_mask(_current_level_id))
	if not res["ok"]:
		var first_err: Dictionary = res["errors"][0] if not res["errors"].is_empty() else {}
		if not first_err.is_empty():
			_set_editor_diagnostic("L%d: %s" % [int(first_err["line"]), str(first_err["message"])], true, int(first_err["line"]))
		for err in res["errors"]:
			_highlight_error_line(int(err["line"]))
			_push_console("[COMPILE L%d] %s" % [int(err["line"]), str(err["message"])])
	else:
		_set_editor_diagnostic("Compiled OK")
	return {
		"ok": res["ok"],
		"errors": res["errors"],
	}


func _qa_start_run(level_id: String, seed_val: int, mode: String) -> Dictionary:
	var canonical: String = LevelDefinitions.resolve_level_id(level_id)
	if canonical.is_empty():
		return {"ok": false, "error": "Unknown level_id '%s'." % level_id}
	if not is_level_accessible(canonical):
		return {"ok": false, "error": "Level '%s' is locked." % canonical}
	_current_level_id = canonical
	_sync_tier_and_level_dropdowns(canonical)
	_current_seed = LevelDefinitions.get_default_seed(canonical) if seed_val < 0 else seed_val
	_seed_spin.set_value_no_signal(_current_seed)
	_current_mode = mode if (mode == SimControllerScript.MODE_MANUAL or mode == SimControllerScript.MODE_AUTOPILOT) else SimControllerScript.MODE_AUTOPILOT
	_mode_select.select(0 if _current_mode == SimControllerScript.MODE_MANUAL else 1)
	_sync_mode_ui()
	_refresh_personal_best_label()
	var qa_mask: int = get_active_capability_mask(canonical)
	return _start_active_run(qa_mask)


func _qa_get_result() -> Dictionary:
	var summary: Dictionary = _last_summary if not _last_summary.is_empty() else _sim_controller.get_run_summary()
	var out: Dictionary = summary.duplicate(true)
	out["ready"] = _web_bridge.qa_is_ready()
	return out


func _on_toggle_pane_pressed() -> void:
	set_editor_open(not _left_pane.visible)


func _on_toggle_console_pressed() -> void:
	set_console_open(not is_console_open())


func _on_clear_console_pressed() -> void:
	_console_lines.clear()
	_console_unread_errors = 0
	if _console_output != null:
		_console_output.text = ""
	_refresh_console_toggle_label()


func _on_editor_diag_pressed() -> void:
	if _code_edit == null or _last_error_line <= 0:
		return
	var line_idx: int = clampi(_last_error_line - 1, 0, max(0, _code_edit.get_line_count() - 1))
	_code_edit.set_caret_line(line_idx)
	_code_edit.set_caret_column(0)
	_code_edit.center_viewport_to_caret()
	_code_edit.grab_focus()


func _set_editor_diagnostic(msg: String, is_error: bool = false, error_line: int = -1) -> void:
	_last_error_line = error_line if is_error else -1
	if _editor_diag_btn == null:
		return
	_editor_diag_btn.text = msg
	_editor_diag_btn.tooltip_text = msg
	_editor_diag_btn.add_theme_color_override("font_color", UiTheme.TEXT_DANGER if is_error else UiTheme.TEXT_MUTED)


func _update_editor_cursor_label() -> void:
	if _editor_cursor_label == null or _code_edit == null:
		return
	var ln: int = _code_edit.get_caret_line() + 1
	var col: int = _code_edit.get_caret_column() + 1
	var total_lines: int = _code_edit.get_line_count()
	_editor_cursor_label.text = "Ln %d, Col %d  ·  %dL" % [ln, col, total_lines]


func _sync_mode_ui() -> void:
	var is_manual: bool = (_current_mode == SimControllerScript.MODE_MANUAL)
	if _flight_hud != null:
		_flight_hud.set_manual_hint_visible(is_manual)
	elif _manual_hint_label != null:
		_manual_hint_label.visible = is_manual
	if _editor_mode_label != null:
		_editor_mode_label.text = "SCRIPT (Manual active)" if is_manual else "AUTOPILOT SCRIPT"


func _on_playfield_layout_changed() -> void:
	_update_summary_modal_bounds()
	if _v2_panels != null and _v2_panels.has_method("update_layout"):
		_v2_panels.update_layout()
	if _camera == null or _sim_controller == null:
		return
	if not _sim_controller.is_running() or _camera.is_in_overview_mode():
		_frame_full_level(true)
	_update_pad_arrow()


func _on_tier_selected(tier_idx: int) -> void:
	_populate_levels_for_tier(tier_idx)
	for i in range(_tier_level_ids.size()):
		if is_level_accessible(_tier_level_ids[i]):
			if _level_select != null:
				_level_select.select(i)
			_current_level_id = _tier_level_ids[i]
			_current_seed = LevelDefinitions.get_default_seed(_current_level_id)
			_seed_spin.set_value_no_signal(_current_seed)
			_load_script_for_current_level()
			_preview_current_selection()
			return
	_push_console("[LOCKED] All levels in tier '%s' are locked." % TIER_LABELS[clampi(tier_idx, 0, TIER_LABELS.size() - 1)])


func _on_level_selected(index: int) -> void:
	if index >= 0 and index < _tier_level_ids.size():
		var target_lid: String = _tier_level_ids[index]
		if not is_level_accessible(target_lid):
			_push_console("[LOCKED] Level '%s' is locked. Clear previous levels to unlock it." % target_lid)
			_sync_tier_and_level_dropdowns(_current_level_id)
			return
		_current_level_id = target_lid
		_current_seed = LevelDefinitions.get_default_seed(_current_level_id)
		_seed_spin.set_value_no_signal(_current_seed)
		_load_script_for_current_level()
		_preview_current_selection()


func _populate_levels_for_tier(tier_idx: int) -> void:
	_current_tier_idx = clampi(tier_idx, 0, TIER_KEYS.size() - 1)
	var target_tier: String = TIER_KEYS[_current_tier_idx]
	_tier_level_ids = PackedStringArray()
	if _level_select != null:
		_level_select.clear()
	for lid in _level_ids:
		if MedalEvaluator.get_level_tier(lid) != target_tier:
			continue
		_tier_level_ids.append(lid)
		if _level_select != null:
			var cfg: Dictionary = LevelDefinitions.get_level(lid)
			var best_m: String = _save_v2.get_highest_medal_for_level(lid)
			var unlocked: bool = is_level_accessible(lid)
			var badge: String = ""
			if best_m == SaveManagerV2.MEDAL_GOLD:
				badge = " [G]"
			elif best_m == SaveManagerV2.MEDAL_SILVER:
				badge = " [S]"
			elif best_m == SaveManagerV2.MEDAL_BRONZE:
				badge = " [B]"
			elif not unlocked:
				badge = " [LOCKED]"
			var item_idx: int = _level_select.item_count
			_level_select.add_item(str(cfg["display_name"]) + badge)
			_level_select.set_item_disabled(item_idx, not unlocked)


func _sync_tier_and_level_dropdowns(level_id: String) -> void:
	if not LevelDefinitions.is_v2_level(level_id):
		return
	var tier_key: String = MedalEvaluator.get_level_tier(level_id)
	var t_idx: int = TIER_KEYS.find(tier_key)
	if t_idx >= 0:
		if _tier_select != null:
			_tier_select.select(t_idx)
		_populate_levels_for_tier(t_idx)
		var l_idx: int = _tier_level_ids.find(level_id)
		if l_idx >= 0 and _level_select != null:
			_level_select.select(l_idx)


func _on_seed_changed(val: float) -> void:
	_current_seed = int(val)
	_refresh_personal_best_label()
	if not _sim_controller.is_running():
		_preview_current_selection()


func _on_default_seed_pressed() -> void:
	_current_seed = LevelDefinitions.get_default_seed(_current_level_id)
	_seed_spin.set_value_no_signal(_current_seed)
	_preview_current_selection()


func _on_randomize_seed_pressed() -> void:
	_current_seed = _seed_rng.randi_range(1, 999999)
	_seed_spin.set_value_no_signal(_current_seed)
	_preview_current_selection()


func _on_mode_selected(index: int) -> void:
	_current_mode = SimControllerScript.MODE_MANUAL if index == 0 else SimControllerScript.MODE_AUTOPILOT
	_preview_current_selection()


func _on_viewport_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			_release_gui_focus()


func _on_receipt_input_gui_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var kev: InputEventKey = event
		if kev.pressed and not kev.echo and (kev.ctrl_pressed or kev.meta_pressed) and kev.keycode == KEY_V:
			if _receipt_input != null:
				_receipt_input.accept_event()
			var raw_clip: String = ""
			if DisplayServer.get_name() != "headless":
				raw_clip = DisplayServer.clipboard_get()
			if not raw_clip.strip_edges().is_empty():
				_on_receipt_pasted(raw_clip)
			elif _web_bridge != null:
				_web_bridge.request_paste(Callable(self, "_on_receipt_pasted"))


func _on_load_receipt_pressed() -> void:
	if _receipt_input == null:
		return
	load_receipt_or_seed_text(_receipt_input.text)


func _on_paste_receipt_pressed() -> void:
	_web_bridge.request_paste(Callable(self, "_on_receipt_pasted"))


func _on_receipt_pasted(pasted: String) -> void:
	if _receipt_input != null:
		_receipt_input.text = pasted.strip_edges()
	load_receipt_or_seed_text(pasted)


func load_receipt_or_seed_text(raw_text: String) -> Dictionary:
	var parsed: Dictionary = RunReceipt.parse_receipt_or_seed(raw_text, _current_level_id)
	if not parsed["ok"]:
		var err_msg: String = str(parsed.get("error", "Invalid receipt or seed."))
		if _hud_fault_badge != null:
			_hud_fault_badge.visible = true
			_hud_fault_badge.text = "RECEIPT ERROR: %s" % err_msg
		_set_editor_diagnostic("RECEIPT ERROR: %s" % err_msg, true, -1)
		_push_console("[RECEIPT] Error: %s" % err_msg)
		return parsed

	var target_level: String = str(parsed["level_id"])
	var target_seed: int = int(parsed["seed"])
	var target_mode: String = str(parsed.get("mode", ""))

	if LevelDefinitions.has_level(target_level):
		if not is_level_accessible(target_level):
			var lock_err := {"ok": false, "error": "Level '%s' is locked. Clear previous levels to unlock it." % target_level}
			if _hud_fault_badge != null:
				_hud_fault_badge.visible = true
				_hud_fault_badge.text = "LOCKED: %s" % str(lock_err["error"])
			_set_editor_diagnostic("LOCKED: %s" % str(lock_err["error"]), true, -1)
			_push_console("[LOCKED] %s" % str(lock_err["error"]))
			return lock_err
		_current_level_id = target_level
		_sync_tier_and_level_dropdowns(target_level)
		_load_script_for_current_level()

	_current_seed = target_seed
	if _seed_spin != null:
		_seed_spin.set_value_no_signal(_current_seed)

	if target_mode == SimControllerScript.MODE_MANUAL or target_mode == SimControllerScript.MODE_AUTOPILOT:
		_current_mode = target_mode
		if _mode_select != null:
			_mode_select.select(0 if _current_mode == SimControllerScript.MODE_MANUAL else 1)

	if _receipt_input != null:
		_receipt_input.text = "%s:%d" % [_current_level_id, _current_seed]

	_preview_current_selection()
	_push_console("[RECEIPT] Loaded %s seed %d (%s) from %s." % [
		_current_level_id,
		_current_seed,
		_current_mode,
		str(parsed.get("source_kind", "input")),
	])
	return parsed


func _on_code_edit_text_changed() -> void:
	_update_editor_cursor_label()
	if _suppress_script_autosave or _save_v2 == null or _code_edit == null:
		return
	if LevelDefinitions.is_v2_level(_current_level_id) and not _save_v2.is_level_unlocked(_current_level_id):
		return
	_save_v2.save_script_draft(_current_level_id, _code_edit.text, true)


func _load_script_for_current_level(force_reload: bool = false) -> void:
	if _code_edit == null:
		return
	var current_text: String = _code_edit.text
	var has_custom_code: bool = (not current_text.strip_edges().is_empty()) and (not StarterTemplate.is_starter_template(current_text))
	if not force_reload and has_custom_code:
		if _save_v2 != null and (not LevelDefinitions.is_v2_level(_current_level_id) or _save_v2.is_level_unlocked(_current_level_id)):
			_save_v2.save_script_draft(_current_level_id, current_text, true)
		_clear_error_highlights()
		_set_editor_diagnostic("Ready")
		_update_editor_cursor_label()
		return
	var saved_draft: String = _save_v2.get_saved_script(_current_level_id) if _save_v2 != null else ""
	_suppress_script_autosave = true
	_code_edit.text = saved_draft if not saved_draft.is_empty() else StarterTemplate.get_template_for_level(_current_level_id)
	_suppress_script_autosave = false
	_clear_error_highlights()
	_set_editor_diagnostic("Ready")
	_update_editor_cursor_label()


func reset_script_to_starter_template() -> String:
	var tmpl: String = StarterTemplate.get_template_for_level(_current_level_id)
	if _save_v2 != null and (not LevelDefinitions.is_v2_level(_current_level_id) or _save_v2.is_level_unlocked(_current_level_id)):
		_save_v2.clear_saved_script(_current_level_id, true)
	if _code_edit != null:
		_suppress_script_autosave = true
		_code_edit.text = tmpl
		_suppress_script_autosave = false
	_clear_error_highlights()
	_set_editor_diagnostic("Starter template loaded")
	_update_editor_cursor_label()
	_push_console("[INFO] Reset script to starter template for '%s'." % _current_level_id)
	return tmpl


func _on_load_template_pressed() -> void:
	reset_script_to_starter_template()


func _on_summary_submit_lb_pressed() -> void:
	if _summary_submit_busy or (_v2_panels != null and _v2_panels.is_lb_busy()):
		return
	_summary_submit_busy = true
	if _summary_submit_lb_btn != null:
		_summary_submit_lb_btn.disabled = true
	if _summary_feedback_label != null:
		_summary_feedback_label.modulate = Color(0.42, 0.95, 0.65, 1.0)
		_summary_feedback_label.text = "Submitting run to leaderboard..."
	var res: Dictionary = await _v2_panels.submit_last_run_async()
	_summary_submit_busy = false
	if _summary_submit_lb_btn != null:
		_summary_submit_lb_btn.disabled = false
	if _summary_feedback_label != null:
		var ok: bool = bool(res.get("ok", false))
		_summary_feedback_label.modulate = Color(0.42, 0.95, 0.65, 1.0) if ok else UiTheme.TEXT_DANGER
		_summary_feedback_label.text = "Submitted pending run to leaderboard" if ok else str(res.get("error", "Submit failed"))


func _on_copy_pressed() -> void:
	_web_bridge.copy_text(_code_edit.text)
	_push_console("[INFO] Script copied to clipboard.")


func _on_paste_pressed() -> void:
	_web_bridge.request_paste(Callable(self, "_on_pasted_text_received"))


func _on_pasted_text_received(pasted: String) -> void:
	if pasted.is_empty():
		return
	_code_edit.text = pasted
	_clear_error_highlights()
	_push_console("[INFO] Script pasted from clipboard.")


func _on_launch_pressed() -> void:
	_start_active_run()


func _start_active_run(cap_mask_override: int = -1) -> Dictionary:
	if not is_level_accessible(_current_level_id):
		var lock_err := {"ok": false, "error": "Level '%s' is locked." % _current_level_id}
		if _hud_fault_badge != null:
			_hud_fault_badge.visible = true
			_hud_fault_badge.text = "LOCKED: %s" % str(lock_err["error"])
		_push_console("[LOCKED] %s" % str(lock_err["error"]))
		return lock_err

	_summary_modal.visible = false
	if _v2_panels != null:
		_v2_panels.close_all()
	_last_summary.clear()
	_last_verification.clear()
	_last_pb_result.clear()
	_last_settlement.clear()
	_last_pb_replay.clear()
	_clear_error_highlights()
	_last_seen_debug_seq = 0
	_set_editor_diagnostic("Running...")
	if _hud_fault_badge != null:
		_hud_fault_badge.visible = false
		_hud_fault_badge.text = ""
	_set_paused(false)

	if _current_mode == SimControllerScript.MODE_MANUAL:
		_code_edit.release_focus()
		if get_viewport() != null:
			get_viewport().gui_release_focus()
	elif get_viewport() != null:
		var focus_owner: Control = get_viewport().gui_get_focus_owner()
		if focus_owner != null and not (focus_owner is TextEdit) and not (focus_owner is LineEdit):
			get_viewport().gui_release_focus()

	_load_matching_pb_ghost(false)
	_active_run_is_sandbox = _sandbox_unlock_active or _unlock_all_sensors_for_testing
	var active_mask: int = cap_mask_override
	if active_mask < 0:
		active_mask = get_active_capability_mask(_current_level_id)

	var script_src: String = _code_edit.text if _current_mode == SimControllerScript.MODE_AUTOPILOT else ""
	var empty_replay_log: Array[Dictionary] = []
	var res: Dictionary = _sim_controller.start_run(_current_level_id, _current_seed, _current_mode, script_src, empty_replay_log, active_mask, _active_run_is_sandbox)
	if not res["ok"]:
		if res.has("errors"):
			var first_err: Dictionary = res["errors"][0] if not res["errors"].is_empty() else {}
			if not first_err.is_empty():
				var first_line: int = int(first_err.get("line", 1))
				var first_msg: String = str(first_err.get("message", ""))
				_set_editor_diagnostic("L%d: %s" % [first_line, first_msg], true, first_line)
				if _hud_fault_badge != null:
					_hud_fault_badge.visible = true
					_hud_fault_badge.text = "COMPILE ERROR L%d: %s" % [first_line, first_msg]
			for err in res["errors"]:
				_highlight_error_line(int(err["line"]))
				_push_console("[COMPILE L%d] %s" % [int(err["line"]), str(err["message"])])
		elif res.has("error"):
			_set_editor_diagnostic("ERROR: %s" % str(res["error"]), true, -1)
			if _hud_fault_badge != null:
				_hud_fault_badge.visible = true
				_hud_fault_badge.text = "ERROR: %s" % str(res["error"])
			_push_console("[ERROR] %s" % str(res["error"]))
		return res

	if _starfield_backdrop != null:
		_starfield_backdrop.configure_seed(_current_level_id, _current_seed)
		_starfield_backdrop.set_level_bounds(LevelBaseScript.compute_framing_bounds(_sim_controller.get_level_config()))
	if _wind_field_overlay != null:
		_wind_field_overlay.configure_level(_sim_controller.get_level_config())
	if _gravity_field_overlay != null:
		_gravity_field_overlay.configure_level(_sim_controller.get_level_config())
	_push_console("[RUN] Started %s (seed=%d, mode=%s)" % [_current_level_id, _current_seed, _current_mode])
	_snap_camera()
	return res


func _on_pause_toggled(pressed: bool) -> void:
	_set_paused(pressed)


func _set_paused(paused: bool) -> void:
	_is_paused = paused
	if _pause_btn != null and _pause_btn.button_pressed != paused:
		_pause_btn.set_pressed_no_signal(paused)
	if _pause_btn != null:
		_pause_btn.text = "Resume" if paused else "Pause"
	if _sim_controller != null:
		_sim_controller.set_paused(paused)
	if not paused and _current_mode == SimControllerScript.MODE_MANUAL:
		_release_gui_focus()


func _set_sim_speed(speed: float) -> void:
	_sim_speed = speed
	if _sim_controller != null:
		_sim_controller.set_sim_speed(speed)
	if _speed_1x_btn != null:
		_speed_1x_btn.set_pressed_no_signal(is_equal_approx(speed, 1.0))
	if _speed_2x_btn != null:
		_speed_2x_btn.set_pressed_no_signal(is_equal_approx(speed, 2.0))
	if _speed_4x_btn != null:
		_speed_4x_btn.set_pressed_no_signal(is_equal_approx(speed, 4.0))


func _on_reset_pressed() -> void:
	_preview_current_selection()


func _on_next_level_pressed() -> void:
	var idx: int = _level_ids.find(_current_level_id)
	if idx >= 0 and idx + 1 < _level_ids.size():
		var next_lid: String = _level_ids[idx + 1]
		if not is_level_accessible(next_lid):
			_push_console("[LOCKED] Level '%s' is locked. Clear '%s' to unlock it." % [next_lid, _current_level_id])
			return
		_current_level_id = next_lid
		_sync_tier_and_level_dropdowns(_current_level_id)
		_current_seed = LevelDefinitions.get_default_seed(_current_level_id)
		_seed_spin.set_value_no_signal(_current_seed)
		_load_script_for_current_level()
	_preview_current_selection()


func _preview_current_selection() -> void:
	_set_paused(false)
	if _summary_modal != null:
		_summary_modal.visible = false
	if _v2_panels != null:
		_v2_panels.close_all()
	_last_summary.clear()
	_last_verification.clear()
	_last_pb_result.clear()
	_last_settlement.clear()
	_last_pb_replay.clear()
	_active_run_is_sandbox = false
	if _hud_fault_badge != null:
		_hud_fault_badge.visible = false
		_hud_fault_badge.text = ""
	if _flight_hud != null:
		_flight_hud.clear_edge_warning()
	_set_editor_diagnostic("Ready")
	_load_matching_pb_ghost(false)
	_sim_controller.preview_level(_current_level_id, _current_seed, _current_mode)
	if _starfield_backdrop != null:
		_starfield_backdrop.configure_seed(_current_level_id, _current_seed)
		_starfield_backdrop.set_level_bounds(LevelBaseScript.compute_framing_bounds(_sim_controller.get_level_config()))
	if _wind_field_overlay != null:
		_wind_field_overlay.configure_level(_sim_controller.get_level_config())
	if _gravity_field_overlay != null:
		_gravity_field_overlay.configure_level(_sim_controller.get_level_config())
	_sync_mode_ui()
	_refresh_personal_best_label()
	_refresh_v2_status_ui()
	_frame_full_level(true)


func _load_matching_pb_ghost(sync_now: bool = true) -> void:
	if _sim_controller == null or _save_v2 == null:
		return
	var rec: Dictionary = _save_v2.get_best_replay_for_seed(_current_level_id, _current_mode, _current_seed)
	if not rec.is_empty():
		var load_res: Dictionary = _sim_controller.set_ghost_replay(rec, sync_now)
		if bool(load_res.get("ok", false)):
			return
	_sim_controller.clear_ghost_replay()


func _refresh_v2_status_ui() -> void:
	if _v2_status_label == null or _save_v2 == null:
		return
	var eff_mask: int = get_active_capability_mask(_current_level_id)
	var vm_limits: Dictionary = CapabilityCatalog.get_vm_limits_for_mask(eff_mask)
	var prog: Dictionary = _save_v2.get_level_progress(_current_level_id)
	var best_medal: String = str(prog.get("best_medal", {}).get(_current_mode, SaveManagerV2.MEDAL_NONE)).to_upper()
	var sec_done: int = Array(prog.get("secondary_completed", [])).size()
	var ghost_tag: String = "GHOST:RDY" if (_sim_controller != null and _sim_controller.has_ghost_replay()) else "GHOST:NONE"
	var sensor_tag: String = " [SANDBOX]" if _sandbox_unlock_active else (" [ALL SENSORS]" if _unlock_all_sensors_for_testing else "")
	_v2_status_label.text = "Cr: %d | VM T%d (%dg)%s | Medal: %s | Obj: %d/2 | %s" % [
		_save_v2.get_credits(),
		int(vm_limits["vm_tier"]),
		int(vm_limits["gas_limit"]),
		sensor_tag,
		best_medal,
		sec_done,
		ghost_tag,
	]
	_v2_status_label.tooltip_text = _v2_status_label.text


func _on_v2_state_changed() -> void:
	_sync_tier_and_level_dropdowns(_current_level_id)
	_refresh_v2_status_ui()
	_load_matching_pb_ghost()


func _get_v2_panel_context() -> Dictionary:
	return {
		"level_id": _current_level_id,
		"seed": _current_seed,
		"mode": _current_mode,
		"last_summary": _last_summary,
		"last_pb_replay": _last_pb_replay,
		"unlock_all_sensors_for_testing": _unlock_all_sensors_for_testing,
		"sandbox_unlock_active": _sandbox_unlock_active,
		"active_capability_mask": get_active_capability_mask(_current_level_id),
	}


func _refresh_personal_best_label() -> void:
	if _pb_label != null and _save_v2 != null:
		_pb_label.text = _save_v2.format_best_summary(_current_level_id, _current_mode, _current_seed)
		_pb_label.tooltip_text = _pb_label.text


func _snap_camera() -> void:
	_frame_full_level(true)


func _frame_full_level(snap: bool) -> void:
	if _camera == null or _sim_controller == null:
		return
	var vp_size: Vector2 = get_unobstructed_viewport_size()
	var bounds: Rect2 = LevelBaseScript.compute_framing_bounds(_sim_controller.get_level_config())
	_camera.frame_level_bounds(bounds, vp_size, snap)
	if _starfield_backdrop != null:
		_starfield_backdrop.set_level_bounds(bounds)
	_sync_starfield_camera(vp_size)
	_update_pad_arrow(vp_size)


func _update_pad_arrow(viewport_size: Vector2 = Vector2.ZERO) -> void:
	if _camera == null or _sim_controller == null or _pad_arrow_root == null:
		return
	var vp: Vector2 = viewport_size if (viewport_size.x >= 64.0 and viewport_size.y >= 64.0) else get_unobstructed_viewport_size()
	var pad_godot: Vector2 = _sim_controller.get_pad_godot_pos()
	var state: Dictionary = GameCameraScript.compute_offscreen_pad_indicator(
		_camera.global_position,
		_camera.zoom.x,
		vp,
		pad_godot
	)
	_last_pad_indicator = state
	var show_arrow: bool = bool(state["visible"])
	_pad_arrow_root.visible = show_arrow
	if _pad_arrow_label != null:
		_pad_arrow_label.visible = show_arrow
	if show_arrow:
		var arrow_pos: Vector2 = state["position"]
		_pad_arrow_root.position = arrow_pos
		_pad_arrow_root.rotation = float(state["rotation"])
		if _pad_arrow_label != null:
			var lander: RigidBody2D = _sim_controller.get_lander()
			var dist: float = lander.global_position.distance_to(pad_godot) if lander != null else float(state["distance"])
			_pad_arrow_label.text = "PAD %.0fm" % dist
			var label_offset := Vector2(-28.0, 14.0) if arrow_pos.y < vp.y - 54.0 else Vector2(-28.0, -30.0)
			_pad_arrow_label.position = Vector2(
				clampf(arrow_pos.x + label_offset.x, 8.0, maxf(8.0, vp.x - 84.0)),
				clampf(arrow_pos.y + label_offset.y, 8.0, maxf(8.0, vp.y - 24.0))
			)


func _on_telemetry_updated(tel: Dictionary) -> void:
	var mode_tag: String = _sim_controller.get_mode().to_upper()
	if mode_tag == "MANUAL" and _sim_controller.is_fine_thrust_limiter_active():
		mode_tag = "MANUAL [25% LIMIT]"
	var cfg: Dictionary = _sim_controller.get_level_config()
	var init_fuel: float = maxf(1e-6, _sim_controller.get_initial_fuel())
	var grav_tag: String = format_gravity_indicator(cfg, tel)
	var wind_tag: String = format_wind_indicator(float(tel["wind_x"]), float(tel["wind_y"]))
	var craft_pos := Vector2(float(tel.get("pos_x", 0.0)), float(tel.get("pos_y", 0.0)))
	var active_zone_kind: String = GravityFieldOverlayScript.find_active_zone_kind(craft_pos, cfg)
	if _flight_hud != null:
		_flight_hud.update_telemetry(
			tel,
			cfg,
			mode_tag,
			init_fuel,
			grav_tag,
			wind_tag,
			_sim_controller.get_liftoff_state(),
			active_zone_kind,
			_sim_controller.is_running()
		)

	var sim_time_sec: float = float(int(tel["tick"])) / 60.0
	if _wind_field_overlay != null:
		_wind_field_overlay.update_time(sim_time_sec)

	var lander: RigidBody2D = _sim_controller.get_lander()
	if lander != null and _camera != null and _sim_controller.is_running():
		var vp_size: Vector2 = get_unobstructed_viewport_size()
		var pad_normal_aero := Vector2(float(tel.get("pad_nx", 0.0)), float(tel.get("pad_ny", 1.0)))
		_camera.set_flight_targets(lander.global_position, _sim_controller.get_pad_godot_pos(), float(tel["altitude"]), vp_size, pad_normal_aero)
		_update_pad_arrow(vp_size)

	# Sync newly logged debug() entries from VM ring buffer using monotonic seq IDs.
	var dbg_log: Array[Dictionary] = _sim_controller.get_debug_log()
	for entry in dbg_log:
		var seq: int = int(entry.get("seq", 0))
		if seq > _last_seen_debug_seq:
			_last_seen_debug_seq = seq
			_push_console("[DBG T%d L%d] %s = %s" % [
				int(entry["tick"]),
				int(entry["line"]),
				str(entry["label"]),
				str(entry["value"]),
			])


func _on_vm_fault_recorded(fault: Dictionary) -> void:
	_clear_error_highlights()
	var fault_line: int = int(fault["line"])
	_highlight_error_line(fault_line)
	_set_editor_diagnostic("FAULT T%d L%d [%s]: %s" % [
		int(fault["tick"]),
		fault_line,
		str(fault["code"]),
		str(fault["message"]),
	], true, fault_line)
	if _hud_fault_badge != null:
		_hud_fault_badge.visible = true
		_hud_fault_badge.text = "VM FAULT T%d L%d [%s]: %s" % [
			int(fault["tick"]),
			fault_line,
			str(fault["code"]),
			str(fault["message"]),
		]
	_push_console("[FAULT T%d L%d] %s: %s" % [
		int(fault["tick"]),
		fault_line,
		str(fault["code"]),
		str(fault["message"]),
	])


func _on_run_finished(summary: Dictionary) -> void:
	if _flight_hud != null:
		_flight_hud.clear_edge_warning()
	if _v2_panels != null:
		_v2_panels.close_all()
	var run_is_sandbox: bool = bool(summary.get("is_sandbox", false)) or _active_run_is_sandbox
	_last_summary = summary.duplicate(true)
	_last_summary["is_sandbox"] = run_is_sandbox
	var disp: String = str(summary.get("display_status", summary.get("status", "")))
	var final_score: int = int(summary.get("score", 0))
	var bd: Dictionary = summary.get("score_breakdown", {})

	_summary_status_label.text = disp
	match disp:
		"LANDED":
			_summary_status_label.modulate = Color(0.35, 0.95, 0.55, 1.0)
		"ROUGH LANDING":
			_summary_status_label.modulate = Color(0.98, 0.80, 0.30, 1.0)
		_:
			_summary_status_label.modulate = Color(0.98, 0.35, 0.35, 1.0)

	var ver: Dictionary = summary.get("verification", {})
	_last_verification = ver.duplicate(true)
	_update_verification_badge(ver)

	var is_ver: bool = (not run_is_sandbox) and str(_last_verification.get("verdict", "")) == "VERIFIED"
	_last_pb_replay = _sim_controller.build_pb_replay_record(is_ver)
	_last_pb_replay["is_sandbox"] = run_is_sandbox
	var lvl_id_fin: String = str(_last_summary.get("level_id", _current_level_id))
	var mode_fin: String = str(_last_summary.get("mode", _current_mode))
	var seed_fin: int = int(_last_summary.get("seed", _current_seed))
	var prev_prog: Dictionary = _save_v2.get_level_progress(lvl_id_fin)
	var prev_lm_best: Dictionary = Dictionary(prev_prog.get("best_replay", {}).get(mode_fin, {}))
	var prev_seed_best: Dictionary = _save_v2.get_best_replay_for_seed(lvl_id_fin, mode_fin, seed_fin)

	if run_is_sandbox:
		_last_settlement = {}
		_last_pb_result = {
			"recorded": false,
			"is_new_level_best": false,
			"is_new_seed_best": false,
			"sandbox_blocked": true,
		}
	else:
		var script_src: String = _code_edit.text if _current_mode == SimControllerScript.MODE_AUTOPILOT else ""
		_last_settlement = ProgressionEconomy.process_completed_run(
			_save_v2,
			_last_summary,
			_sim_controller.get_level_config(),
			_last_pb_replay,
			script_src,
			true
		)
		var is_landed: bool = str(_last_summary.get("status", "")) == Scoring.STATUS_LANDED
		if is_landed and not LevelDefinitions.is_v2_level(lvl_id_fin) and str(_last_verification.get("verdict", "")) != "MISMATCH":
			_save_v2.record_level_progress(lvl_id_fin, mode_fin, SaveManagerV2.MEDAL_BRONZE, [], _last_pb_replay, script_src, true)

		var is_new_level_best: bool = false
		var is_new_seed_best: bool = false
		if is_landed and str(_last_verification.get("verdict", "")) != "MISMATCH":
			is_new_level_best = prev_lm_best.is_empty() or SaveManagerV2._is_better_replay(_last_pb_replay, prev_lm_best)
			is_new_seed_best = prev_seed_best.is_empty() or SaveManagerV2._is_better_replay(_last_pb_replay, prev_seed_best)
		_last_pb_result = {
			"recorded": is_new_level_best or is_new_seed_best,
			"is_new_level_best": is_new_level_best,
			"is_new_seed_best": is_new_seed_best,
		}
	_refresh_personal_best_label()
	_update_summary_pb_label(_last_pb_result)
	if run_is_sandbox:
		if _summary_v2_label != null:
			_summary_v2_label.text = "SANDBOX RUN (Unranked — no progression saved)"
			_summary_v2_label.modulate = UiTheme.TEXT_WARN
	else:
		_update_summary_v2_label(_last_settlement)
	_sync_tier_and_level_dropdowns(_current_level_id)
	_load_matching_pb_ghost()
	_refresh_v2_status_ui()

	var full_hash: String = str(summary.get("run_hash", summary.get("hash", "")))
	var ticks: int = int(summary.get("tick", 0))
	var elapsed_sec: float = float(ticks) / 60.0
	var fuel_rem: float = float(summary.get("fuel_remaining", summary.get("fuel", 0.0)))
	var init_fuel: float = float(summary.get("initial_fuel", 100.0))

	_summary_score_label.text = "Score: %d / 1000" % final_score
	if _summary_hash_field != null:
		_summary_hash_field.text = full_hash
	if _summary_feedback_label != null:
		_summary_feedback_label.text = ""
	_summary_breakdown_label.text = (
		"Level: %s (%s)\n"
		+ "Seed: %d  |  Mode: %s  |  Ticks: %d (%.2fs)\n"
		+ "Fuel: %.2f / %.2f  |  Hull Damage: %.2f%%\n"
		+ "----------------------------------------\n"
		+ "Precision Bonus:   +%6.1f / 400\n"
		+ "Fuel Efficiency:   +%6.1f / 350\n"
		+ "Completion Time:   +%6.1f / 250\n"
		+ "Hull Damage Penalty: -%5.1f\n"
		+ "Final Score:        %6d"
	) % [
		str(summary.get("level_name", _current_level_id)),
		str(summary.get("level_id", _current_level_id)),
		int(summary.get("seed", _current_seed)),
		str(summary.get("mode", _current_mode)),
		ticks,
		elapsed_sec,
		fuel_rem,
		init_fuel,
		float(summary.get("hull_damage", 0.0)),
		float(bd.get("precision_pts", 0.0)),
		float(bd.get("fuel_pts", 0.0)),
		float(bd.get("time_pts", 0.0)),
		float(bd.get("damage_penalty", 0.0)),
		final_score,
	]

	var idx: int = _level_ids.find(_current_level_id)
	_summary_next_btn.visible = (idx >= 0 and idx + 1 < _level_ids.size() and is_level_accessible(_level_ids[idx + 1]))
	_update_summary_modal_bounds()
	_summary_modal.visible = true
	_push_console("[FINISH] %s — Score %d | %s (seed=%d, ticks=%d)" % [
		disp,
		final_score,
		str(ver.get("verdict", "UNVERIFIED")),
		int(summary.get("seed", _current_seed)),
		ticks,
	])


func _update_summary_pb_label(pb_res: Dictionary) -> void:
	if _summary_pb_label == null:
		return
	var lvl_id: String = str(_last_summary.get("level_id", _current_level_id))
	var mode_id: String = str(_last_summary.get("mode", _current_mode))
	var seed_id: int = int(_last_summary.get("seed", _current_seed))
	var pb_text: String = _save_v2.format_best_summary(lvl_id, mode_id, seed_id)
	if bool(pb_res.get("is_new_level_best", false)):
		_summary_pb_label.text = "NEW LEVEL PERSONAL BEST!  " + pb_text
		_summary_pb_label.modulate = Color(0.98, 0.88, 0.35, 1.0)
	elif bool(pb_res.get("is_new_seed_best", false)):
		_summary_pb_label.text = "NEW SEED PERSONAL BEST!  " + pb_text
		_summary_pb_label.modulate = Color(0.45, 0.95, 0.65, 1.0)
	else:
		_summary_pb_label.text = pb_text
		_summary_pb_label.modulate = Color(0.76, 0.88, 0.82, 1.0)


func _update_summary_v2_label(settlement: Dictionary) -> void:
	if _summary_v2_label == null:
		return
	_summary_v2_label.modulate = Color(0.62, 0.88, 0.98, 1.0)
	if settlement.is_empty() or not bool(settlement.get("ok", false)):
		_summary_v2_label.text = ""
		return
	var medal_str: String = str(settlement.get("medal", "none")).to_upper()
	var cr_earned: int = int(settlement.get("credits_earned", 0))
	var cr_total: int = int(settlement.get("credits_total", _save_v2.get_credits()))
	var obj_parts: Array[String] = []
	for obj in settlement.get("secondary_objectives", []):
		var mark: String = "[x]" if bool(obj.get("completed", false)) else "[ ]"
		obj_parts.append("%s %s" % [mark, str(obj.get("title", obj.get("id", "")))])
	var unlock_notes: Array[String] = []
	for bp in settlement.get("newly_unlocked_blueprints", []):
		unlock_notes.append("BP:%s" % str(bp))
	for ul in settlement.get("unlocked_levels", []):
		unlock_notes.append("LVL:%s" % str(ul))
	var extra: String = ("  |  Unlocked: " + ", ".join(unlock_notes)) if not unlock_notes.is_empty() else ""
	_summary_v2_label.text = "Medal: %s  |  +%d Cr (Total %d)  |  %s%s" % [
		medal_str,
		cr_earned,
		cr_total,
		"  ".join(obj_parts),
		extra,
	]


func _on_copy_receipt_pressed() -> void:
	copy_last_run_receipt()


func copy_last_run_receipt() -> String:
	var summary: Dictionary = _last_summary if not _last_summary.is_empty() else _sim_controller.get_run_summary()
	if bool(summary.get("is_sandbox", false)) or _active_run_is_sandbox or _sandbox_unlock_active or _unlock_all_sensors_for_testing:
		if _summary_feedback_label != null:
			_summary_feedback_label.modulate = UiTheme.TEXT_DANGER
			_summary_feedback_label.text = "Verified receipt export blocked in sandbox mode"
		_push_console("[SANDBOX] Verified receipt export is blocked for sandbox runs.")
		return ""
	var ver: Dictionary = _last_verification if not _last_verification.is_empty() else _sim_controller.get_last_verification()
	var receipt: String = RunReceipt.format_receipt(summary, ver)
	_last_copied_receipt = receipt
	if DisplayServer.get_name() != "headless":
		DisplayServer.clipboard_set(receipt)
	if OS.has_feature("web"):
		_web_bridge.copy_text(receipt)
	if _summary_feedback_label != null:
		_summary_feedback_label.modulate = Color(0.42, 0.95, 0.65, 1.0)
		_summary_feedback_label.text = "Receipt copied to clipboard"
	_push_console("[RECEIPT] Receipt copied to clipboard (level=%s, seed=%d)." % [
		str(summary.get("level_id", _current_level_id)),
		int(summary.get("seed", _current_seed)),
	])
	return receipt


func _on_verify_score_pressed() -> void:
	verify_last_run_inline()


func verify_last_run_inline() -> Dictionary:
	if bool(_last_summary.get("is_sandbox", false)) or _active_run_is_sandbox or _sandbox_unlock_active or _unlock_all_sensors_for_testing:
		var sb_verdict: Dictionary = {
			"verdict": "UNVERIFIED",
			"skipped": true,
			"sandbox": true,
			"reasons": ["Score verification disabled for sandbox runs."],
			"replayed": {},
		}
		_last_verification = sb_verdict.duplicate(true)
		_update_verification_badge(sb_verdict)
		_push_console("[SANDBOX] Score verification skipped for sandbox run.")
		return sb_verdict
	var verdict: Dictionary = _sim_controller.verify_last_run()
	_last_verification = verdict.duplicate(true)
	_update_verification_badge(verdict)
	if not _last_summary.is_empty():
		var is_ver: bool = str(verdict.get("verdict", "")) == "VERIFIED"
		if is_ver and str(_last_summary.get("status", "")) == Scoring.STATUS_LANDED:
			var updated_replay: Dictionary = _sim_controller.build_pb_replay_record(true)
			_last_pb_replay = updated_replay
			var lvl_id: String = str(_last_summary.get("level_id", _current_level_id))
			var mode_id: String = str(_last_summary.get("mode", _current_mode))
			var script_src: String = _code_edit.text if _current_mode == SimControllerScript.MODE_AUTOPILOT else ""
			_save_v2.record_level_progress(lvl_id, mode_id, SaveManagerV2.MEDAL_NONE, [], updated_replay, script_src, true)
		_refresh_personal_best_label()
		_update_summary_pb_label(_last_pb_result)
	var proof_line: String = RunReceipt.format_verification_proof(verdict, _last_summary)
	_push_console("[VERIFY] %s" % proof_line)
	return verdict


func _update_verification_badge(verdict: Dictionary) -> void:
	if _summary_verify_label == null:
		return
	var label: String = str(verdict.get("verdict", "PENDING"))
	if bool(verdict.get("sandbox", false)):
		_summary_verify_label.text = "Score Verification: UNVERIFIED (SANDBOX)"
		_summary_verify_label.modulate = UiTheme.TEXT_WARN
	elif label == "VERIFIED":
		_summary_verify_label.text = "Score Verification: VERIFIED"
		_summary_verify_label.modulate = Color(0.35, 0.95, 0.55, 1.0)
	elif label == "MISMATCH":
		_summary_verify_label.text = "Score Verification: MISMATCH"
		_summary_verify_label.modulate = Color(0.98, 0.35, 0.35, 1.0)
	else:
		_summary_verify_label.text = "Score Verification: PENDING"
		_summary_verify_label.modulate = Color(0.80, 0.85, 0.92, 1.0)
	if _summary_verify_details_label != null:
		_summary_verify_details_label.text = RunReceipt.format_verification_proof(verdict, _last_summary)


func _highlight_error_line(one_based_line: int) -> void:
	if _code_edit == null or one_based_line <= 0:
		return
	var line_idx: int = clampi(one_based_line - 1, 0, max(0, _code_edit.get_line_count() - 1))
	_code_edit.set_line_background_color(line_idx, ERROR_LINE_BG)
	if not (line_idx in _highlighted_error_lines):
		_highlighted_error_lines.append(line_idx)


func _clear_error_highlights() -> void:
	if _code_edit == null:
		return
	var line_count: int = _code_edit.get_line_count()
	for idx in _highlighted_error_lines:
		if idx >= 0 and idx < line_count:
			_code_edit.set_line_background_color(idx, CLEAR_LINE_BG)
	_highlighted_error_lines.clear()


func _push_console(line: String) -> void:
	_console_lines.append(line)
	while _console_lines.size() > CONSOLE_RING_CAPACITY:
		_console_lines.pop_front()
	if _console_output != null:
		_console_output.text = "\n".join(_console_lines)
		_console_output.scroll_vertical = _console_output.get_line_count()
	var is_err_line: bool = (
		line.begins_with("[COMPILE")
		or line.begins_with("[FAULT")
		or line.begins_with("[ERROR")
		or line.begins_with("[LOCKED]")
		or line.begins_with("[RECEIPT] Error:")
		or line.begins_with("[SAVE_V2] Import failed:")
	)
	if not is_console_open() and is_err_line:
		_console_unread_errors += 1
		_refresh_console_toggle_label()
