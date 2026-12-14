extends Control

const GravityFieldOverlayScript = preload("res://scenes/ui/gravity_field_overlay.gd")
const HazardSim = preload("res://core/sim/hazard_simulation.gd")

const HUD_BG_COLOR := Color(0.05, 0.08, 0.13, 0.78)
const HUD_BORDER_COLOR := Color(0.24, 0.35, 0.48, 0.72)
const TEXT_MUTED := Color(0.62, 0.72, 0.84, 1.0)
const TEXT_PRIMARY := Color(0.92, 0.96, 1.0, 1.0)
const COLOR_SAFE := Color(0.36, 0.92, 0.58, 1.0)
const COLOR_WARN := Color(0.98, 0.78, 0.28, 1.0)
const COLOR_DANGER := Color(0.98, 0.36, 0.34, 1.0)
const COLOR_FUEL := Color(0.30, 0.84, 0.96, 1.0)
const COLOR_WIND := Color(0.46, 0.86, 1.0, 1.0)
const EDGE_WARN_MARGIN: float = 110.0


class AttitudeDial extends Control:
	var craft_angle_deg: float = 0.0
	var pad_angle_deg: float = 0.0
	var safe_angle_deg: float = 15.0

	func _init() -> void:
		custom_minimum_size = Vector2(44.0, 44.0)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func set_orientation(p_craft_deg: float, p_pad_deg: float, p_safe_deg: float) -> void:
		craft_angle_deg = p_craft_deg
		pad_angle_deg = p_pad_deg
		safe_angle_deg = maxf(1.0, p_safe_deg)
		queue_redraw()

	static func _wrap_deg(err: float) -> float:
		var r: float = fmod(err + 180.0, 360.0)
		if r < 0.0:
			r += 360.0
		return r - 180.0

	static func _bearing_dir(deg: float) -> Vector2:
		var rad: float = deg_to_rad(deg)
		return Vector2(sin(rad), -cos(rad))

	func _draw() -> void:
		var center: Vector2 = size * 0.5
		var radius: float = minf(size.x, size.y) * 0.5 - 3.0
		if radius < 8.0:
			return

		# Dial background and rim
		draw_circle(center, radius, Color(0.03, 0.05, 0.09, 0.88))
		draw_arc(center, radius, 0.0, TAU, 32, Color(0.28, 0.40, 0.54, 0.75), 1.3, true)

		# Subtle cardinal ticks (0, 90, 180, -90)
		for card_deg in [0.0, 90.0, 180.0, -90.0]:
			var d: Vector2 = _bearing_dir(card_deg)
			draw_line(center + d * (radius - 3.5), center + d * (radius - 0.5), Color(0.45, 0.56, 0.70, 0.55), 1.0, true)

		# Target pad docking tolerance arc (+safe_angle around pad_angle)
		var pad_rad_screen: float = deg_to_rad(pad_angle_deg) - PI * 0.5
		var tol_rad: float = deg_to_rad(clampf(safe_angle_deg, 2.0, 90.0))
		draw_arc(center, radius - 1.5, pad_rad_screen - tol_rad, pad_rad_screen + tol_rad, 16, Color(0.32, 0.94, 0.56, 0.85), 2.4, true)

		# Target pad normal chevron on outer rim
		var pad_dir: Vector2 = _bearing_dir(pad_angle_deg)
		var pad_perp := Vector2(-pad_dir.y, pad_dir.x)
		var pad_tip: Vector2 = center + pad_dir * (radius - 4.5)
		var pad_base_l: Vector2 = center + pad_dir * (radius + 1.0) + pad_perp * 3.2
		var pad_base_r: Vector2 = center + pad_dir * (radius + 1.0) - pad_perp * 3.2
		draw_colored_polygon(PackedVector2Array([pad_tip, pad_base_l, pad_base_r]), Color(0.36, 0.96, 0.60, 0.95))

		# Craft attitude pointer (color-coded against pad docking tolerance)
		var rel_err: float = absf(_wrap_deg(craft_angle_deg - pad_angle_deg))
		var craft_color: Color = COLOR_SAFE if rel_err <= safe_angle_deg else (COLOR_WARN if rel_err <= safe_angle_deg * 2.0 else COLOR_DANGER)
		var c_dir: Vector2 = _bearing_dir(craft_angle_deg)
		var c_perp := Vector2(-c_dir.y, c_dir.x)
		var nose: Vector2 = center + c_dir * (radius - 5.5)
		var wing_l: Vector2 = center - c_dir * 5.0 + c_perp * 5.2
		var tail: Vector2 = center - c_dir * 2.2
		var wing_r: Vector2 = center - c_dir * 5.0 - c_perp * 5.2
		draw_colored_polygon(PackedVector2Array([nose, wing_l, tail, wing_r]), craft_color)
		draw_circle(center, 1.6, Color(0.05, 0.08, 0.13, 0.9))


var _summary_text: String = ""

var _top_left_card: PanelContainer
var _attitude_dial: AttitudeDial
var _alt_val_label: Label
var _vx_val_label: Label
var _vy_val_label: Label
var _ang_val_label: Label
var _fuel_bar: ProgressBar
var _fuel_fill_style: StyleBoxFlat
var _fuel_val_label: Label
var _hull_bar: ProgressBar
var _hull_fill_style: StyleBoxFlat
var _hull_val_label: Label

var _top_right_stack: VBoxContainer
var _env_card: PanelContainer
var _grav_label: Label
var _wind_label: Label
var _tick_mode_label: Label
var _launch_pill: PanelContainer
var _launch_label: Label
var _grav_badge: Label
var _fault_badge: Label

var _manual_hint_pill: PanelContainer
var _manual_hint_label: Label
var _edge_warn_pill: PanelContainer
var _edge_warn_style: StyleBoxFlat
var _edge_warn_label: Label


func _init() -> void:
	name = "FlightHud"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_hud()


func _make_card_style(bg: Color = HUD_BG_COLOR, border: Color = HUD_BORDER_COLOR, pad_x: float = 8.0, pad_y: float = 5.0, radius: int = 6) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = pad_x
	sb.content_margin_right = pad_x
	sb.content_margin_top = pad_y
	sb.content_margin_bottom = pad_y
	return sb


func _make_bar_style(fill_color: Color, is_bg: bool = false) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill_color
	sb.set_corner_radius_all(3)
	if is_bg:
		sb.border_color = Color(0.24, 0.34, 0.46, 0.55)
		sb.set_border_width_all(1)
	return sb


func _make_kv_pair(parent: HBoxContainer, key_text: String, init_val: String, min_val_w: float = 46.0) -> Label:
	var box := HBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 3)
	parent.add_child(box)

	var k := Label.new()
	k.mouse_filter = Control.MOUSE_FILTER_IGNORE
	k.text = key_text
	k.add_theme_font_size_override("font_size", 11)
	k.add_theme_color_override("font_color", TEXT_MUTED)
	box.add_child(k)

	var v := Label.new()
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.text = init_val
	v.custom_minimum_size = Vector2(min_val_w, 0.0)
	v.add_theme_font_size_override("font_size", 12)
	v.add_theme_color_override("font_color", TEXT_PRIMARY)
	box.add_child(v)
	return v


func _build_hud() -> void:
	# 1. Top-Left Primary Flight Telemetry Card (Attitude Dial + Kinematics + Fuel/Hull Bars)
	_top_left_card = PanelContainer.new()
	_top_left_card.name = "TopLeftTelemetryCard"
	_top_left_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_top_left_card.anchor_left = 0.0
	_top_left_card.anchor_top = 0.0
	_top_left_card.offset_left = 10.0
	_top_left_card.offset_top = 10.0
	_top_left_card.add_theme_stylebox_override("panel", _make_card_style())
	add_child(_top_left_card)

	var tl_hbox := HBoxContainer.new()
	tl_hbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tl_hbox.add_theme_constant_override("separation", 9)
	_top_left_card.add_child(tl_hbox)

	_attitude_dial = AttitudeDial.new()
	_attitude_dial.name = "AttitudeDial"
	_attitude_dial.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tl_hbox.add_child(_attitude_dial)

	var metrics_vbox := VBoxContainer.new()
	metrics_vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	metrics_vbox.add_theme_constant_override("separation", 4)
	tl_hbox.add_child(metrics_vbox)

	var kin_row := HBoxContainer.new()
	kin_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	kin_row.add_theme_constant_override("separation", 8)
	metrics_vbox.add_child(kin_row)

	_alt_val_label = _make_kv_pair(kin_row, "ALT", "--", 44.0)
	_vx_val_label = _make_kv_pair(kin_row, "VX", "--", 44.0)
	_vy_val_label = _make_kv_pair(kin_row, "VY", "--", 48.0)
	_ang_val_label = _make_kv_pair(kin_row, "ANG", "--", 42.0)

	var bars_row := HBoxContainer.new()
	bars_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bars_row.add_theme_constant_override("separation", 10)
	metrics_vbox.add_child(bars_row)

	# Fuel Gauge
	var fuel_box := HBoxContainer.new()
	fuel_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fuel_box.add_theme_constant_override("separation", 5)
	bars_row.add_child(fuel_box)

	var fuel_lbl := Label.new()
	fuel_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fuel_lbl.text = "FUEL"
	fuel_lbl.add_theme_font_size_override("font_size", 11)
	fuel_lbl.add_theme_color_override("font_color", TEXT_MUTED)
	fuel_box.add_child(fuel_lbl)

	_fuel_bar = ProgressBar.new()
	_fuel_bar.name = "FuelProgressBar"
	_fuel_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fuel_bar.show_percentage = false
	_fuel_bar.min_value = 0.0
	_fuel_bar.max_value = 100.0
	_fuel_bar.value = 100.0
	_fuel_bar.custom_minimum_size = Vector2(74.0, 10.0)
	_fuel_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_fuel_fill_style = _make_bar_style(COLOR_FUEL)
	_fuel_bar.add_theme_stylebox_override("background", _make_bar_style(Color(0.09, 0.13, 0.20, 0.92), true))
	_fuel_bar.add_theme_stylebox_override("fill", _fuel_fill_style)
	fuel_box.add_child(_fuel_bar)

	_fuel_val_label = Label.new()
	_fuel_val_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fuel_val_label.text = "--"
	_fuel_val_label.add_theme_font_size_override("font_size", 11)
	_fuel_val_label.add_theme_color_override("font_color", TEXT_PRIMARY)
	fuel_box.add_child(_fuel_val_label)

	# Hull Integrity Gauge
	var hull_box := HBoxContainer.new()
	hull_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hull_box.add_theme_constant_override("separation", 5)
	bars_row.add_child(hull_box)

	var hull_lbl := Label.new()
	hull_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hull_lbl.text = "HULL"
	hull_lbl.add_theme_font_size_override("font_size", 11)
	hull_lbl.add_theme_color_override("font_color", TEXT_MUTED)
	hull_box.add_child(hull_lbl)

	_hull_bar = ProgressBar.new()
	_hull_bar.name = "HullProgressBar"
	_hull_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hull_bar.show_percentage = false
	_hull_bar.min_value = 0.0
	_hull_bar.max_value = 100.0
	_hull_bar.value = 100.0
	_hull_bar.custom_minimum_size = Vector2(56.0, 10.0)
	_hull_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_hull_fill_style = _make_bar_style(COLOR_SAFE)
	_hull_bar.add_theme_stylebox_override("background", _make_bar_style(Color(0.09, 0.13, 0.20, 0.92), true))
	_hull_bar.add_theme_stylebox_override("fill", _hull_fill_style)
	hull_box.add_child(_hull_bar)

	_hull_val_label = Label.new()
	_hull_val_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hull_val_label.text = "0.0%"
	_hull_val_label.add_theme_font_size_override("font_size", 11)
	_hull_val_label.add_theme_color_override("font_color", TEXT_PRIMARY)
	hull_box.add_child(_hull_val_label)

	# 2. Top-Right Environment, Status & Dynamic Alert Cluster
	_top_right_stack = VBoxContainer.new()
	_top_right_stack.name = "TopRightHudCluster"
	_top_right_stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_top_right_stack.anchor_left = 1.0
	_top_right_stack.anchor_right = 1.0
	_top_right_stack.anchor_top = 0.0
	_top_right_stack.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_top_right_stack.offset_left = -10.0
	_top_right_stack.offset_right = -10.0
	_top_right_stack.offset_top = 10.0
	_top_right_stack.add_theme_constant_override("separation", 4)
	add_child(_top_right_stack)

	_env_card = PanelContainer.new()
	_env_card.name = "EnvironmentHudCard"
	_env_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_env_card.size_flags_horizontal = Control.SIZE_SHRINK_END
	_env_card.add_theme_stylebox_override("panel", _make_card_style())
	_top_right_stack.add_child(_env_card)

	var env_vbox := VBoxContainer.new()
	env_vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	env_vbox.add_theme_constant_override("separation", 2)
	_env_card.add_child(env_vbox)

	var env_row := HBoxContainer.new()
	env_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	env_row.add_theme_constant_override("separation", 10)
	env_vbox.add_child(env_row)

	_grav_label = Label.new()
	_grav_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_grav_label.text = "GRAV: ↓ 1.0g (3.72)"
	_grav_label.add_theme_font_size_override("font_size", 12)
	_grav_label.add_theme_color_override("font_color", TEXT_PRIMARY)
	env_row.add_child(_grav_label)

	_wind_label = Label.new()
	_wind_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_wind_label.text = "WIND: CALM"
	_wind_label.add_theme_font_size_override("font_size", 12)
	_wind_label.add_theme_color_override("font_color", TEXT_MUTED)
	env_row.add_child(_wind_label)

	_tick_mode_label = Label.new()
	_tick_mode_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tick_mode_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_tick_mode_label.text = "TICK: 0  |  AUTOPILOT"
	_tick_mode_label.add_theme_font_size_override("font_size", 11)
	_tick_mode_label.add_theme_color_override("font_color", TEXT_MUTED)
	env_vbox.add_child(_tick_mode_label)

	_launch_pill = PanelContainer.new()
	_launch_pill.name = "LaunchStatePill"
	_launch_pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_launch_pill.size_flags_horizontal = Control.SIZE_SHRINK_END
	_launch_pill.visible = false
	_launch_pill.add_theme_stylebox_override("panel", _make_card_style(Color(0.06, 0.11, 0.18, 0.78), Color(0.28, 0.54, 0.78, 0.70), 8.0, 3.0, 5))
	_top_right_stack.add_child(_launch_pill)

	_launch_label = Label.new()
	_launch_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_launch_label.add_theme_font_size_override("font_size", 11)
	_launch_label.add_theme_color_override("font_color", Color(0.76, 0.90, 1.0, 1.0))
	_launch_pill.add_child(_launch_label)

	_grav_badge = Label.new()
	_grav_badge.name = "HudGravityZoneBadge"
	_grav_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_grav_badge.size_flags_horizontal = Control.SIZE_SHRINK_END
	_grav_badge.visible = false
	_grav_badge.text = ""
	_grav_badge.add_theme_font_size_override("font_size", 11)
	_grav_badge.add_theme_stylebox_override("normal", _make_card_style(Color(0.05, 0.08, 0.13, 0.86), Color(0.55, 0.65, 0.80, 0.75), 8.0, 3.0, 5))
	_top_right_stack.add_child(_grav_badge)

	_fault_badge = Label.new()
	_fault_badge.name = "HudFaultBadge"
	_fault_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fault_badge.size_flags_horizontal = Control.SIZE_SHRINK_END
	_fault_badge.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_fault_badge.custom_minimum_size = Vector2(280.0, 0.0)
	_fault_badge.visible = false
	_fault_badge.modulate = Color(1.0, 0.42, 0.36, 1.0)
	_fault_badge.text = ""
	_fault_badge.add_theme_font_size_override("font_size", 11)
	_fault_badge.add_theme_stylebox_override("normal", _make_card_style(Color(0.18, 0.05, 0.06, 0.90), Color(0.92, 0.34, 0.30, 0.85), 8.0, 4.0, 5))
	_top_right_stack.add_child(_fault_badge)

	# 3. Bottom-Center Compact Manual Flight Controls Pill
	_manual_hint_pill = PanelContainer.new()
	_manual_hint_pill.name = "ManualHintPill"
	_manual_hint_pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_manual_hint_pill.anchor_left = 0.5
	_manual_hint_pill.anchor_right = 0.5
	_manual_hint_pill.anchor_top = 1.0
	_manual_hint_pill.anchor_bottom = 1.0
	_manual_hint_pill.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_manual_hint_pill.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_manual_hint_pill.offset_top = -32.0
	_manual_hint_pill.offset_bottom = -8.0
	_manual_hint_pill.visible = false
	_manual_hint_pill.add_theme_stylebox_override("panel", _make_card_style(Color(0.05, 0.08, 0.13, 0.82), Color(0.26, 0.38, 0.52, 0.72), 10.0, 3.0, 12))
	add_child(_manual_hint_pill)

	_manual_hint_label = Label.new()
	_manual_hint_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_manual_hint_label.text = "Manual: W/S/↑/↓ Vert  |  A/D Lat  |  Q/E Rot  |  Shift: Launch / Hold 25%  |  R Reset"
	_manual_hint_label.add_theme_font_size_override("font_size", 11)
	_manual_hint_label.add_theme_color_override("font_color", Color(0.84, 0.91, 0.98, 1.0))
	_manual_hint_pill.add_child(_manual_hint_label)

	# 4. Top-Center Corridor Boundary Proximity Warning Banner (active flight only)
	_edge_warn_pill = PanelContainer.new()
	_edge_warn_pill.name = "EdgeWarningBanner"
	_edge_warn_pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_edge_warn_pill.anchor_left = 0.5
	_edge_warn_pill.anchor_right = 0.5
	_edge_warn_pill.anchor_top = 0.0
	_edge_warn_pill.anchor_bottom = 0.0
	_edge_warn_pill.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_edge_warn_pill.offset_top = 70.0
	_edge_warn_pill.visible = false
	_edge_warn_style = _make_card_style(Color(0.22, 0.08, 0.05, 0.88), COLOR_WARN, 10.0, 4.0, 6)
	_edge_warn_pill.add_theme_stylebox_override("panel", _edge_warn_style)
	add_child(_edge_warn_pill)

	_edge_warn_label = Label.new()
	_edge_warn_label.name = "EdgeWarningLabel"
	_edge_warn_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_edge_warn_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_edge_warn_label.text = ""
	_edge_warn_label.add_theme_font_size_override("font_size", 12)
	_edge_warn_label.add_theme_color_override("font_color", COLOR_WARN)
	_edge_warn_pill.add_child(_edge_warn_label)

	_summary_text = "ALT: -- | VX: -- | VY: -- | ANG: -- | GRAV: ↓ 1.0g (3.72)\nFUEL: -- | HULL: -- | WIND: CALM | TICK: 0 | AUTOPILOT"


func update_telemetry(
	tel: Dictionary,
	cfg: Dictionary,
	mode_tag: String,
	init_fuel: float,
	grav_tag: String,
	wind_tag: String,
	liftoff_state: String,
	active_zone_kind: String,
	is_active_flight: bool = false
) -> void:
	var alt: float = float(tel.get("altitude", 0.0))
	var vx: float = float(tel.get("vx", 0.0))
	var vy: float = float(tel.get("vy", 0.0))
	var ang: float = float(tel.get("angle", 0.0))
	var cur_fuel: float = float(tel.get("fuel", 0.0))
	var safe_init_fuel: float = maxf(1e-6, init_fuel)
	var fuel_pct: float = clampf((cur_fuel / safe_init_fuel) * 100.0, 0.0, 100.0)
	var hull_dmg: float = float(tel.get("hull_damage", 0.0))
	var hull_intact: float = clampf(100.0 - hull_dmg, 0.0, 100.0)
	var tick_val: int = int(tel.get("tick", 0))
	var safe_vx: float = maxf(0.1, float(tel.get("safe_vx", cfg.get("safe_vx", 4.0))))
	var safe_vy: float = maxf(0.1, float(tel.get("safe_vy", cfg.get("safe_vy", 5.0))))
	var safe_ang: float = maxf(1.0, float(tel.get("safe_angle", cfg.get("safe_angle", 15.0))))
	var pad_ang: float = float(tel.get("pad_angle", HazardSim.get_pad_angle_deg(cfg)))

	var extra_line: String = ""
	var has_launch_pad: bool = bool(cfg.get("starts_on_launch_pad", false))
	if has_launch_pad:
		extra_line = "\nLIFTOFF: %s  |  WIND ZONE: %s" % [
			liftoff_state,
			str(cfg.get("wind_zone", "")).to_upper(),
		]
	_summary_text = (
		"ALT: %6.1f  |  VX: %6.2f  |  VY: %6.2f  |  ANG: %6.1f°  |  %s\n"
		+ "FUEL: %5.1f/%.0f (%4.0f%%)  |  HULL: %5.1f%%  |  %s  |  TICK: %d  |  %s%s"
	) % [
		alt,
		vx,
		vy,
		ang,
		grav_tag,
		cur_fuel,
		safe_init_fuel,
		fuel_pct,
		hull_dmg,
		wind_tag,
		tick_val,
		mode_tag,
		extra_line,
	]

	# Update structured visual readouts
	_attitude_dial.set_orientation(ang, pad_ang, safe_ang)
	_alt_val_label.text = "%.1f" % alt
	_vx_val_label.text = "%+.1f" % vx
	_vy_val_label.text = "%+.1f" % vy
	_ang_val_label.text = "%+.1f°" % ang

	# Near-pad velocity/attitude color cues for landing clarity
	var dx_pad: float = float(tel.get("dx_to_pad", 999.0))
	var dy_pad: float = float(tel.get("dy_to_pad", 999.0))
	var near_pad: bool = Vector2(dx_pad, dy_pad).length() < 180.0
	if near_pad:
		_vx_val_label.add_theme_color_override("font_color", COLOR_SAFE if absf(vx) <= safe_vx else (COLOR_WARN if absf(vx) <= safe_vx * 1.8 else COLOR_DANGER))
		_vy_val_label.add_theme_color_override("font_color", COLOR_SAFE if absf(vy) <= safe_vy else (COLOR_WARN if absf(vy) <= safe_vy * 1.8 else COLOR_DANGER))
		var rel_ang: float = absf(AttitudeDial._wrap_deg(ang - pad_ang))
		_ang_val_label.add_theme_color_override("font_color", COLOR_SAFE if rel_ang <= safe_ang else (COLOR_WARN if rel_ang <= safe_ang * 2.0 else COLOR_DANGER))
	else:
		_vx_val_label.add_theme_color_override("font_color", TEXT_PRIMARY)
		_vy_val_label.add_theme_color_override("font_color", TEXT_PRIMARY)
		_ang_val_label.add_theme_color_override("font_color", TEXT_PRIMARY)

	# Fuel bar & text
	_fuel_bar.value = fuel_pct
	var fuel_col: Color = COLOR_FUEL if fuel_pct > 25.0 else (COLOR_WARN if fuel_pct > 10.0 else COLOR_DANGER)
	_fuel_fill_style.bg_color = fuel_col
	_fuel_val_label.text = "%.0f/%.0f (%d%%)" % [cur_fuel, safe_init_fuel, int(round(fuel_pct))]
	_fuel_val_label.add_theme_color_override("font_color", fuel_col if fuel_pct <= 25.0 else TEXT_PRIMARY)

	# Hull bar & text
	_hull_bar.value = hull_intact
	var hull_col: Color = COLOR_SAFE if hull_dmg <= 0.05 else (COLOR_WARN if hull_dmg < 50.0 else COLOR_DANGER)
	_hull_fill_style.bg_color = hull_col
	_hull_val_label.text = "%.1f%%" % hull_dmg
	_hull_val_label.add_theme_color_override("font_color", hull_col if hull_dmg > 0.05 else TEXT_PRIMARY)

	# Environment & status chips
	_grav_label.text = grav_tag
	if not active_zone_kind.is_empty():
		_grav_label.add_theme_color_override("font_color", GravityFieldOverlayScript.get_zone_color(active_zone_kind, 1.0))
	else:
		_grav_label.add_theme_color_override("font_color", TEXT_PRIMARY)

	_wind_label.text = wind_tag
	_wind_label.add_theme_color_override("font_color", TEXT_MUTED if wind_tag == "WIND: CALM" else COLOR_WIND)

	_tick_mode_label.text = "TICK: %d (%.1fs)  |  %s" % [tick_val, float(tick_val) / 60.0, mode_tag]
	if mode_tag.contains("25%"):
		_tick_mode_label.add_theme_color_override("font_color", COLOR_WARN)
	else:
		_tick_mode_label.add_theme_color_override("font_color", TEXT_MUTED)

	_launch_pill.visible = has_launch_pad
	if has_launch_pad:
		_launch_label.text = "LIFTOFF: %s  |  WIND ZONE: %s" % [liftoff_state, str(cfg.get("wind_zone", "")).to_upper()]

	if not active_zone_kind.is_empty():
		_grav_badge.visible = true
		_grav_badge.text = "GRAVITY FIELD [%s]: %s" % [GravityFieldOverlayScript.get_zone_label(active_zone_kind), grav_tag]
		_grav_badge.modulate = GravityFieldOverlayScript.get_zone_color(active_zone_kind, 1.0)
	else:
		_grav_badge.visible = false
		_grav_badge.text = ""
		_grav_badge.modulate = GravityFieldOverlayScript.COLOR_DEFAULT

	_update_edge_warning(tel, cfg, is_active_flight, tick_val)


func _update_edge_warning(tel: Dictionary, cfg: Dictionary, is_active_flight: bool, tick_val: int) -> void:
	if _edge_warn_pill == null or _edge_warn_label == null:
		return
	var corridor: Dictionary = cfg.get("corridor", {})
	if not is_active_flight or corridor.is_empty():
		clear_edge_warning()
		return

	var px: float = float(tel.get("pos_x", 0.0))
	var py: float = float(tel.get("pos_y", 0.0))
	var min_x: float = float(corridor.get("min_x", -900.0))
	var max_x: float = float(corridor.get("max_x", 900.0))
	var max_y: float = float(corridor.get("max_y", 840.0))

	var d_ceil: float = max_y - py
	var d_left: float = px - min_x
	var d_right: float = max_x - px

	var tags: Array[String] = []
	var min_dist: float = EDGE_WARN_MARGIN
	if d_ceil < EDGE_WARN_MARGIN:
		tags.append("▲ CEILING LIMIT (%.0fm)" % maxf(0.0, d_ceil))
		min_dist = minf(min_dist, d_ceil)
	if d_left < EDGE_WARN_MARGIN:
		tags.append("◄ LEFT CORRIDOR EDGE (%.0fm)" % maxf(0.0, d_left))
		min_dist = minf(min_dist, d_left)
	if d_right < EDGE_WARN_MARGIN:
		tags.append("RIGHT CORRIDOR EDGE (%.0fm) ►" % maxf(0.0, d_right))
		min_dist = minf(min_dist, d_right)

	if tags.is_empty():
		clear_edge_warning()
		return

	var severity: float = clampf(1.0 - (maxf(0.0, min_dist) / EDGE_WARN_MARGIN), 0.0, 1.0)
	var pulse: float = 0.5 + 0.5 * sin(float(tick_val) * 0.35)
	var tone: Color = COLOR_WARN.lerp(COLOR_DANGER, severity)
	var bg_col := Color(lerpf(0.20, 0.32, severity), lerpf(0.11, 0.05, severity), 0.05, 0.82 + 0.14 * pulse)
	var brd_col := Color(tone.r, tone.g, tone.b, 0.72 + 0.28 * pulse)

	_edge_warn_style.bg_color = bg_col
	_edge_warn_style.border_color = brd_col
	_edge_warn_label.text = "  |  ".join(tags)
	_edge_warn_label.add_theme_color_override("font_color", tone)
	_edge_warn_pill.visible = true


func clear_edge_warning() -> void:
	if _edge_warn_pill != null:
		_edge_warn_pill.visible = false
	if _edge_warn_label != null:
		_edge_warn_label.text = ""


func get_edge_warning_state() -> Dictionary:
	return {
		"visible": _edge_warn_pill.visible if _edge_warn_pill != null else false,
		"text": _edge_warn_label.text if _edge_warn_label != null else "",
	}


func get_hud_text() -> String:
	return _summary_text


func get_gravity_badge() -> Label:
	return _grav_badge


func get_fault_badge() -> Label:
	return _fault_badge


func get_manual_hint_label() -> Label:
	return _manual_hint_label


func set_manual_hint_visible(show_hint: bool) -> void:
	if _manual_hint_pill != null:
		_manual_hint_pill.visible = show_hint
	if _manual_hint_label != null:
		_manual_hint_label.visible = show_hint


func set_fault_message(msg: String) -> void:
	if _fault_badge != null:
		_fault_badge.visible = not msg.is_empty()
		_fault_badge.text = msg


func clear_fault_message() -> void:
	if _fault_badge != null:
		_fault_badge.visible = false
		_fault_badge.text = ""


func get_layout_metrics() -> Dictionary:
	return {
		"mouse_filter": mouse_filter,
		"top_left_mouse_filter": _top_left_card.mouse_filter if _top_left_card != null else -1,
		"top_right_mouse_filter": _top_right_stack.mouse_filter if _top_right_stack != null else -1,
		"attitude_dial_craft_deg": _attitude_dial.craft_angle_deg if _attitude_dial != null else 0.0,
		"attitude_dial_pad_deg": _attitude_dial.pad_angle_deg if _attitude_dial != null else 0.0,
		"fuel_bar_value": _fuel_bar.value if _fuel_bar != null else 0.0,
		"hull_bar_value": _hull_bar.value if _hull_bar != null else 0.0,
		"manual_hint_visible": _manual_hint_pill.visible if _manual_hint_pill != null else false,
		"edge_warning_visible": _edge_warn_pill.visible if _edge_warn_pill != null else false,
		"edge_warning_text": _edge_warn_label.text if _edge_warn_label != null else "",
	}
