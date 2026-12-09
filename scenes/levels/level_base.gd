extends Node2D

const LevelDefinitions = preload("res://core/sim/level_definitions.gd")
const SimState = preload("res://core/sim/simulation_state.gd")
const WindModel = preload("res://core/sim/wind_model.gd")
const HazardSim = preload("res://core/sim/hazard_simulation.gd")

const PAD_THICKNESS: float = 16.0
const TERRAIN_BASE_GODOT_Y: float = 260.0

@export var level_id: String = "calibration"
@export var level_seed: int = -1

var _built: bool = false
var _config: Dictionary = {}
var _door_visuals: Array[Dictionary] = []
var _turret_visuals: Array[Dictionary] = []
var _projectile_drawer: Node2D = null


class ProjectileLayer extends Node2D:
	var projectiles: Array[Dictionary] = []

	func set_projectiles(p_list: Array[Dictionary]) -> void:
		projectiles = p_list
		queue_redraw()

	func _draw() -> void:
		for proj in projectiles:
			var pos_g: Vector2 = SimState.aero_to_godot_pos(Vector2(float(proj["x"]), float(proj["y"])))
			var r: float = maxf(3.0, float(proj.get("radius", 6.0)))
			var vel_g := Vector2(float(proj.get("vx", 0.0)), -float(proj.get("vy", 0.0)))
			if vel_g.length_squared() > 1.0:
				var tail: Vector2 = pos_g - vel_g.normalized() * (r * 3.0)
				draw_line(tail, pos_g, Color(1.0, 0.45, 0.25, 0.75), 2.5)
			draw_circle(pos_g, r, Color(1.0, 0.28, 0.20, 0.96))
			draw_circle(pos_g, r * 0.45, Color(1.0, 0.92, 0.65, 1.0))


class SwitchTetherLayer extends Node2D:
	var start_pt: Vector2 = Vector2.ZERO
	var end_pt: Vector2 = Vector2.ZERO
	var is_open: bool = false
	var line_color: Color = Color(1.0, 0.92, 0.24, 0.96)
	var dash_length: float = 12.0
	var gap_length: float = 8.0
	var line_width: float = 3.2

	func configure(p_start: Vector2, p_end: Vector2) -> void:
		start_pt = p_start
		end_pt = p_end
		queue_redraw()

	func set_open(p_open: bool) -> void:
		is_open = p_open
		line_color = Color(0.32, 1.0, 0.62, 0.94) if is_open else Color(1.0, 0.92, 0.24, 0.96)
		queue_redraw()

	func _draw() -> void:
		var delta: Vector2 = end_pt - start_pt
		var total_len: float = delta.length()
		if total_len < 4.0:
			return
		var dir: Vector2 = delta / total_len
		var perp := Vector2(-dir.y, dir.x)
		var halo_color := Color(0.04, 0.05, 0.08, 0.85)
		var step: float = dash_length + gap_length
		var dist: float = 0.0
		while dist < total_len:
			var seg_end: float = minf(total_len, dist + dash_length)
			var p0: Vector2 = start_pt + dir * dist
			var p1: Vector2 = start_pt + dir * seg_end
			draw_line(p0, p1, halo_color, line_width + 2.4, true)
			draw_line(p0, p1, line_color, line_width, true)
			dist += step
		# Endpoint anchor nodes and directional midpoint chevron pointing from switch to gate
		draw_circle(start_pt, 4.5, halo_color)
		draw_circle(start_pt, 3.0, line_color)
		draw_circle(end_pt, 5.0, halo_color)
		draw_circle(end_pt, 3.5, line_color)
		if total_len >= 32.0:
			var mid: Vector2 = start_pt + dir * (total_len * 0.5)
			var tip: Vector2 = mid + dir * 7.0
			var wing_l: Vector2 = mid - dir * 5.0 + perp * 6.0
			var wing_r: Vector2 = mid - dir * 5.0 - perp * 6.0
			draw_line(wing_l, tip, halo_color, line_width + 2.0, true)
			draw_line(wing_r, tip, halo_color, line_width + 2.0, true)
			draw_line(wing_l, tip, line_color, line_width, true)
			draw_line(wing_r, tip, line_color, line_width, true)


func _ready() -> void:
	build_geometry()


func configure_level(p_level_id: String, p_seed: int) -> void:
	level_id = p_level_id
	level_seed = p_seed
	_built = false
	_config = {}


func get_level_config() -> Dictionary:
	if _config.is_empty():
		_config = LevelDefinitions.get_level(level_id, level_seed)
	return _config


func get_framing_bounds() -> Rect2:
	return compute_framing_bounds(get_level_config())


static func compute_framing_bounds(level_config: Dictionary) -> Rect2:
	if level_config.is_empty():
		return Rect2(Vector2(-400.0, -400.0), Vector2(800.0, 450.0))

	var spawn_aero: Vector2 = level_config.get("spawn_pos", Vector2.ZERO)
	var pad_x: float = float(level_config.get("pad_x", 0.0))
	var pad_y: float = float(level_config.get("pad_y", 0.0))
	var pad_half: float = float(level_config.get("pad_width", 120.0)) * 0.5
	var pad_angle: float = HazardSim.get_pad_angle_deg(level_config)
	var is_wall_pad: bool = is_equal_approx(pad_angle, 90.0) or is_equal_approx(pad_angle, 270.0)
	var pad_min_x: float = (pad_x - PAD_THICKNESS - 48.0) if is_wall_pad else (pad_x - pad_half)
	var pad_max_x: float = (pad_x + PAD_THICKNESS + 48.0) if is_wall_pad else (pad_x + pad_half)
	var pad_min_y: float = (pad_y - pad_half) if is_wall_pad else (pad_y - PAD_THICKNESS)
	var pad_max_y: float = (pad_y + pad_half) if is_wall_pad else (pad_y + 40.0)

	var min_x: float = minf(spawn_aero.x - SimState.LANDER_HALF_WIDTH - 20.0, pad_min_x)
	var max_x: float = maxf(spawn_aero.x + SimState.LANDER_HALF_WIDTH + 20.0, pad_max_x)
	var min_y_aero: float = minf(spawn_aero.y - SimState.LANDER_HALF_HEIGHT, pad_min_y)
	var max_y_aero: float = maxf(spawn_aero.y + SimState.LANDER_HALF_HEIGHT + 24.0, pad_max_y)

	if bool(level_config.get("starts_on_launch_pad", false)):
		var lp_x: float = float(level_config.get("launch_pad_x", 0.0))
		var lp_y: float = float(level_config.get("launch_pad_y", 0.0))
		var lp_half: float = float(level_config.get("launch_pad_width", 120.0)) * 0.5
		min_x = minf(min_x, lp_x - lp_half)
		max_x = maxf(max_x, lp_x + lp_half)
		min_y_aero = minf(min_y_aero, lp_y - PAD_THICKNESS)
		max_y_aero = maxf(max_y_aero, lp_y + 60.0)

	var obstacles: Array = level_config.get("obstacles", [])
	for obs in obstacles:
		var ox: float = float(obs["center_x"])
		var oy: float = float(obs["center_y"])
		var hw: float = float(obs["width"]) * 0.5
		var hh: float = float(obs["height"]) * 0.5
		min_x = minf(min_x, ox - hw)
		max_x = maxf(max_x, ox + hw)
		min_y_aero = minf(min_y_aero, oy - hh)
		max_y_aero = maxf(max_y_aero, oy + hh)

	for door in level_config.get("timed_doors", []):
		var dx: float = float(door["center_x"])
		var dy: float = float(door["center_y"])
		var dhw: float = float(door["width"]) * 0.5
		var dhh: float = float(door["height"]) * 0.5
		min_x = minf(min_x, dx - dhw)
		max_x = maxf(max_x, dx + dhw)
		min_y_aero = minf(min_y_aero, dy - dhh)
		max_y_aero = maxf(max_y_aero, dy + dhh)
		if str(door.get("mode", "timed")) == "switch":
			var tx: float = float(door.get("trigger_x", dx))
			var ty: float = float(door.get("trigger_y", dy))
			var tr: float = float(door.get("trigger_radius", 54.0))
			min_x = minf(min_x, tx - tr)
			max_x = maxf(max_x, tx + tr)
			min_y_aero = minf(min_y_aero, ty - tr)
			max_y_aero = maxf(max_y_aero, ty + tr)

	for gz in level_config.get("gravity_zones", []):
		min_x = minf(min_x, float(gz["min_x"]))
		max_x = maxf(max_x, float(gz["max_x"]))
		min_y_aero = minf(min_y_aero, float(gz["min_y"]))
		max_y_aero = maxf(max_y_aero, float(gz["max_y"]))

	for turret in level_config.get("turrets", []):
		var tx: float = float(turret["pos_x"])
		var ty: float = float(turret["pos_y"])
		min_x = minf(min_x, tx - 24.0)
		max_x = maxf(max_x, tx + 24.0)
		min_y_aero = minf(min_y_aero, ty - 24.0)
		max_y_aero = maxf(max_y_aero, ty + 24.0)

	var span_min_x: float = min_x - 80.0
	var span_max_x: float = max_x + 80.0
	var segments: Array = level_config.get("terrain_segments", [])
	for seg in segments:
		var poly: PackedVector2Array = seg
		for pt in poly:
			if pt.x >= span_min_x and pt.x <= span_max_x:
				min_y_aero = minf(min_y_aero, pt.y)
				max_y_aero = maxf(max_y_aero, pt.y)

	# Convert aerospace (+Y up) bounding box into Godot (+Y down) Rect2 with HUD/edge padding.
	var left_g: float = min_x - 75.0
	var right_g: float = max_x + 75.0
	var top_g: float = -(max_y_aero + 85.0)
	var bottom_g: float = -(min_y_aero - 60.0)
	return Rect2(Vector2(left_g, top_g), Vector2(maxf(200.0, right_g - left_g), maxf(160.0, bottom_g - top_g)))


func build_geometry() -> void:
	if _built:
		return
	_built = true
	_config = LevelDefinitions.get_level(level_id, level_seed)
	if _config.is_empty():
		push_error("Invalid level_id '%s' in level scene." % level_id)
		return

	_build_localized_wind_zone()
	_build_gravity_zones()
	_build_landing_pad()
	if bool(_config.get("starts_on_launch_pad", false)):
		_build_launch_pad()

	var segments: Array = _config.get("terrain_segments", [])
	for idx in range(segments.size()):
		var seg_name: String = "TerrainLeft" if idx == 0 else ("TerrainRight" if idx == segments.size() - 1 else "TerrainMid_%d" % idx)
		_build_terrain_side(seg_name, segments[idx])

	var obstacles: Array = _config.get("obstacles", [])
	for obs in obstacles:
		_build_obstacle(obs)

	_build_timed_doors()
	_build_turrets()
	_projectile_drawer = ProjectileLayer.new()
	_projectile_drawer.name = "ProjectileLayer"
	_projectile_drawer.z_index = 6
	add_child(_projectile_drawer)
	var empty_projectiles: Array[Dictionary] = []
	var empty_turrets: Array[Dictionary] = []
	update_hazards(0, empty_projectiles, {}, empty_turrets)


func update_hazards(
	p_tick: int,
	p_projectiles: Array[Dictionary] = [],
	p_door_triggers: Dictionary = {},
	p_turret_states: Array[Dictionary] = []
) -> void:
	for entry in _door_visuals:
		var door_cfg: Dictionary = entry["door"]
		var panel: Polygon2D = entry["panel"]
		var st: Dictionary = HazardSim.evaluate_door_at_tick(door_cfg, p_tick, p_door_triggers)
		var is_open: bool = bool(st["is_open"])
		if panel != null:
			if is_open:
				var rem: int = int(st.get("ticks_to_toggle", 0))
				var closing_soon: bool = str(st.get("mode", "timed")) == "timed" and rem > 0 and rem <= 30
				panel.color = Color(0.95, 0.78, 0.22, 0.34) if closing_soon else Color(0.24, 0.85, 0.52, 0.14)
			else:
				panel.color = Color(0.95, 0.28, 0.20, 0.88)
		var sw_poly: Polygon2D = entry.get("switch_poly", null)
		var sw_ring: Line2D = entry.get("switch_ring", null)
		var sw_link: Node2D = entry.get("switch_link", null)
		if sw_poly != null:
			sw_poly.color = Color(0.24, 0.92, 0.56, 0.34) if is_open else Color(0.98, 0.82, 0.22, 0.30)
		if sw_ring != null:
			sw_ring.default_color = Color(0.35, 1.0, 0.65, 0.98) if is_open else Color(1.0, 0.90, 0.26, 0.98)
		if sw_link != null and sw_link.has_method("set_open"):
			sw_link.call("set_open", is_open)

	for t_idx in range(_turret_visuals.size()):
		var t_entry: Dictionary = _turret_visuals[t_idx]
		var barrel: Line2D = t_entry["barrel"]
		var sightline: Line2D = t_entry["sightline"]
		var dir_aero := Vector2(float(t_entry["init_dir_x"]), float(t_entry["init_dir_y"]))
		if t_idx < p_turret_states.size():
			var st_t: Dictionary = p_turret_states[t_idx]
			dir_aero = Vector2(float(st_t.get("dir_x", dir_aero.x)), float(st_t.get("dir_y", dir_aero.y)))
		if dir_aero.length_squared() > 1e-6:
			dir_aero = dir_aero.normalized()
		var dir_g := Vector2(dir_aero.x, -dir_aero.y)
		if barrel != null and barrel.get_point_count() >= 2:
			barrel.set_point_position(1, dir_g * 22.0)
		if sightline != null and sightline.get_point_count() >= 2:
			sightline.set_point_position(0, dir_g * 22.0)
			sightline.set_point_position(1, dir_g * 78.0)

	if _projectile_drawer != null:
		_projectile_drawer.set_projectiles(p_projectiles)


func _build_localized_wind_zone() -> void:
	if str(_config.get("wind_mode", "")) != WindModel.MODE_LOCALIZED:
		return
	var cx: float = float(_config.get("wind_zone_center_x", 0.0))
	var radius: float = float(_config.get("wind_zone_radius", 200.0))
	var overlay := Polygon2D.new()
	overlay.name = "WindZoneOverlay"
	overlay.z_index = -50
	overlay.color = Color(0.24, 0.56, 0.92, 0.10)
	overlay.polygon = PackedVector2Array([
		Vector2(cx - radius, -700.0),
		Vector2(cx + radius, -700.0),
		Vector2(cx + radius, TERRAIN_BASE_GODOT_Y),
		Vector2(cx - radius, TERRAIN_BASE_GODOT_Y),
	])
	add_child(overlay)


func _build_landing_pad() -> void:
	var pad_x: float = float(_config["pad_x"])
	var pad_y_godot: float = -float(_config["pad_y"])
	var pad_w: float = float(_config["pad_width"])
	var pad_angle: float = HazardSim.get_pad_angle_deg(_config)
	var pad_normal_aero: Vector2 = HazardSim.get_pad_normal(pad_angle)
	var pad_normal_godot := Vector2(pad_normal_aero.x, -pad_normal_aero.y)

	var pad_body := StaticBody2D.new()
	pad_body.name = "LandingPad"
	pad_body.position = Vector2(pad_x, pad_y_godot) - pad_normal_godot * (PAD_THICKNESS * 0.5)
	pad_body.rotation = deg_to_rad(pad_angle)
	pad_body.add_to_group("landing_pad")

	var col := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = Vector2(pad_w, PAD_THICKNESS)
	col.shape = rect
	pad_body.add_child(col)

	var visual := Polygon2D.new()
	visual.color = Color(0.18, 0.72, 0.44, 1.0)
	visual.polygon = PackedVector2Array([
		Vector2(-pad_w * 0.5, -PAD_THICKNESS * 0.5),
		Vector2(pad_w * 0.5, -PAD_THICKNESS * 0.5),
		Vector2(pad_w * 0.5, PAD_THICKNESS * 0.5),
		Vector2(-pad_w * 0.5, PAD_THICKNESS * 0.5),
	])
	pad_body.add_child(visual)

	var safe_half: float = maxf(0.0, pad_w * 0.5 - SimState.LANDER_HALF_WIDTH)
	var safe_strip := Polygon2D.new()
	safe_strip.color = Color(0.42, 0.96, 0.64, 0.95)
	safe_strip.polygon = PackedVector2Array([
		Vector2(-safe_half, -PAD_THICKNESS * 0.5),
		Vector2(safe_half, -PAD_THICKNESS * 0.5),
		Vector2(safe_half, -PAD_THICKNESS * 0.5 + 3.0),
		Vector2(-safe_half, -PAD_THICKNESS * 0.5 + 3.0),
	])
	pad_body.add_child(safe_strip)

	for side in [-1.0, 1.0]:
		var beacon := Polygon2D.new()
		beacon.color = Color(0.98, 0.82, 0.25, 1.0)
		var bx: float = side * safe_half
		beacon.polygon = PackedVector2Array([
			Vector2(bx - 2.0, -PAD_THICKNESS * 0.5 - 6.0),
			Vector2(bx + 2.0, -PAD_THICKNESS * 0.5 - 6.0),
			Vector2(bx + 2.0, -PAD_THICKNESS * 0.5),
			Vector2(bx - 2.0, -PAD_THICKNESS * 0.5),
		])
		pad_body.add_child(beacon)

	var center_tick := Polygon2D.new()
	center_tick.color = Color(0.95, 1.0, 0.95, 1.0)
	center_tick.polygon = PackedVector2Array([
		Vector2(-4.0, -PAD_THICKNESS * 0.5),
		Vector2(4.0, -PAD_THICKNESS * 0.5),
		Vector2(0.0, -PAD_THICKNESS * 0.5 + 6.0),
	])
	pad_body.add_child(center_tick)

	add_child(pad_body)


func _build_launch_pad() -> void:
	var lp_x: float = float(_config["launch_pad_x"])
	var lp_y_godot: float = -float(_config["launch_pad_y"])
	var lp_w: float = float(_config["launch_pad_width"])

	var pad_body := StaticBody2D.new()
	pad_body.name = "LaunchPad"
	pad_body.position = Vector2(lp_x, lp_y_godot + PAD_THICKNESS * 0.5)
	pad_body.add_to_group("launch_pad")

	var col := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = Vector2(lp_w, PAD_THICKNESS)
	col.shape = rect
	pad_body.add_child(col)

	var visual := Polygon2D.new()
	visual.color = Color(0.22, 0.52, 0.78, 1.0)
	visual.polygon = PackedVector2Array([
		Vector2(-lp_w * 0.5, -PAD_THICKNESS * 0.5),
		Vector2(lp_w * 0.5, -PAD_THICKNESS * 0.5),
		Vector2(lp_w * 0.5, PAD_THICKNESS * 0.5),
		Vector2(-lp_w * 0.5, PAD_THICKNESS * 0.5),
	])
	pad_body.add_child(visual)

	var deck := Polygon2D.new()
	deck.color = Color(0.55, 0.85, 1.0, 0.95)
	deck.polygon = PackedVector2Array([
		Vector2(-lp_w * 0.45, -PAD_THICKNESS * 0.5),
		Vector2(lp_w * 0.45, -PAD_THICKNESS * 0.5),
		Vector2(lp_w * 0.45, -PAD_THICKNESS * 0.5 + 3.0),
		Vector2(-lp_w * 0.45, -PAD_THICKNESS * 0.5 + 3.0),
	])
	pad_body.add_child(deck)

	add_child(pad_body)


func _build_obstacle(obs: Dictionary) -> void:
	var ox: float = float(obs["center_x"])
	var oy_godot: float = -float(obs["center_y"])
	var ow: float = float(obs["width"])
	var oh: float = float(obs["height"])

	var body := StaticBody2D.new()
	body.name = "Obstacle_" + str(obs["id"])
	body.position = Vector2(ox, oy_godot)
	body.add_to_group("obstacle")

	var col := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = Vector2(ow, oh)
	col.shape = rect
	body.add_child(col)

	var is_vgate: bool = str(obs.get("gate_kind", "horizontal")) == "vertical"
	var visual := Polygon2D.new()
	visual.color = Color(0.84, 0.42, 0.16, 1.0) if is_vgate else Color(0.76, 0.24, 0.20, 1.0)
	visual.polygon = PackedVector2Array([
		Vector2(-ow * 0.5, -oh * 0.5),
		Vector2(ow * 0.5, -oh * 0.5),
		Vector2(ow * 0.5, oh * 0.5),
		Vector2(-ow * 0.5, oh * 0.5),
	])
	body.add_child(visual)

	var border := Line2D.new()
	border.width = 2.0
	border.default_color = Color(1.0, 0.82, 0.32, 1.0) if is_vgate else Color(0.98, 0.62, 0.28, 1.0)
	border.closed = true
	border.add_point(Vector2(-ow * 0.5, -oh * 0.5))
	border.add_point(Vector2(ow * 0.5, -oh * 0.5))
	border.add_point(Vector2(ow * 0.5, oh * 0.5))
	border.add_point(Vector2(-ow * 0.5, oh * 0.5))
	body.add_child(border)

	add_child(body)


func _build_gravity_zones() -> void:
	var zones: Array = _config.get("gravity_zones", [])
	for gz in zones:
		var min_x: float = float(gz["min_x"])
		var max_x: float = float(gz["max_x"])
		var min_y_g: float = -float(gz["max_y"])
		var max_y_g: float = -float(gz["min_y"])
		var kind: String = str(gz.get("kind", "gravity"))
		var fill_color := Color(0.60, 0.35, 0.92, 0.14)
		if kind == "inverted":
			fill_color = Color(0.20, 0.85, 0.78, 0.14)
		elif kind == "high_g":
			fill_color = Color(0.95, 0.62, 0.18, 0.14)

		var zone_poly := Polygon2D.new()
		zone_poly.name = "GravityZone_" + str(gz.get("id", "gz"))
		zone_poly.z_index = -40
		zone_poly.color = fill_color
		zone_poly.polygon = PackedVector2Array([
			Vector2(min_x, min_y_g),
			Vector2(max_x, min_y_g),
			Vector2(max_x, max_y_g),
			Vector2(min_x, max_y_g),
		])
		add_child(zone_poly)

		var border := Line2D.new()
		border.width = 1.5
		border.default_color = Color(fill_color.r, fill_color.g, fill_color.b, 0.55)
		border.closed = true
		border.points = zone_poly.polygon
		zone_poly.add_child(border)


func _build_timed_doors() -> void:
	_door_visuals.clear()
	var doors: Array = _config.get("timed_doors", [])
	for door in doors:
		var cx: float = float(door["center_x"])
		var cy_g: float = -float(door["center_y"])
		var dw: float = float(door["width"])
		var dh: float = float(door["height"])

		var root := Node2D.new()
		root.name = "TimedDoor_" + str(door.get("id", "door"))
		root.position = Vector2(cx, cy_g)
		root.z_index = 2

		var panel := Polygon2D.new()
		panel.color = Color(0.95, 0.28, 0.20, 0.88)
		panel.polygon = PackedVector2Array([
			Vector2(-dw * 0.5, -dh * 0.5),
			Vector2(dw * 0.5, -dh * 0.5),
			Vector2(dw * 0.5, dh * 0.5),
			Vector2(-dw * 0.5, dh * 0.5),
		])
		root.add_child(panel)

		var frame := Line2D.new()
		frame.width = 2.0
		frame.default_color = Color(1.0, 0.86, 0.35, 0.9)
		frame.closed = true
		frame.points = panel.polygon
		root.add_child(frame)

		add_child(root)

		var sw_poly: Polygon2D = null
		var sw_ring: Line2D = null
		var sw_link: SwitchTetherLayer = null
		if str(door.get("mode", "timed")) == "switch":
			var tx: float = float(door.get("trigger_x", cx))
			var ty_g: float = -float(door.get("trigger_y", float(door["center_y"])))
			var tr: float = maxf(20.0, float(door.get("trigger_radius", 54.0)))
			var sw_root := Node2D.new()
			sw_root.name = "SwitchTrigger_" + str(door.get("id", "door"))
			sw_root.position = Vector2(tx, ty_g)
			sw_root.z_index = 3

			var ring_pts := PackedVector2Array()
			var segs: int = 20
			for s_idx in range(segs):
				var ang: float = TAU * float(s_idx) / float(segs)
				ring_pts.append(Vector2(cos(ang) * tr, sin(ang) * tr))

			sw_poly = Polygon2D.new()
			sw_poly.color = Color(0.98, 0.82, 0.22, 0.30)
			sw_poly.polygon = ring_pts
			sw_root.add_child(sw_poly)

			sw_ring = Line2D.new()
			sw_ring.width = 2.4
			sw_ring.closed = true
			sw_ring.default_color = Color(1.0, 0.90, 0.26, 0.98)
			sw_ring.points = ring_pts
			sw_root.add_child(sw_ring)

			var to_gate := Vector2(cx - tx, cy_g - ty_g)
			var tether_start: Vector2 = to_gate.normalized() * tr if to_gate.length() > (tr + 8.0) else Vector2.ZERO
			var gate_trim: float = minf(dw * 0.5, maxf(0.0, to_gate.length() - tr - 6.0))
			var tether_end: Vector2 = to_gate - (to_gate.normalized() * gate_trim if to_gate.length() > 1.0 else Vector2.ZERO)

			sw_link = SwitchTetherLayer.new()
			sw_link.name = "SwitchTether_" + str(door.get("id", "door"))
			sw_link.configure(tether_start, tether_end)
			sw_link.set_open(false)
			sw_root.add_child(sw_link)

			add_child(sw_root)

		_door_visuals.append({
			"door": door,
			"root": root,
			"panel": panel,
			"switch_poly": sw_poly,
			"switch_ring": sw_ring,
			"switch_link": sw_link,
		})


func _build_turrets() -> void:
	_turret_visuals.clear()
	var turrets: Array = _config.get("turrets", [])
	for turret in turrets:
		var pos_g: Vector2 = SimState.aero_to_godot_pos(Vector2(float(turret["pos_x"]), float(turret["pos_y"])))
		var dir_x_init: float = float(turret.get("dir_x", 1.0))
		var dir_y_init: float = float(turret.get("dir_y", 0.0))
		var dir_g := Vector2(dir_x_init, -dir_y_init).normalized()

		var root := Node2D.new()
		root.name = "Turret_" + str(turret.get("id", "turret"))
		root.position = pos_g
		root.z_index = 5

		var base := Polygon2D.new()
		base.color = Color(0.88, 0.32, 0.28, 1.0)
		base.polygon = PackedVector2Array([
			Vector2(-10, -10),
			Vector2(10, -10),
			Vector2(10, 10),
			Vector2(-10, 10),
		])
		root.add_child(base)

		var sightline := Line2D.new()
		sightline.width = 1.2
		sightline.default_color = Color(1.0, 0.45, 0.32, 0.35)
		sightline.add_point(dir_g * 22.0)
		sightline.add_point(dir_g * 78.0)
		root.add_child(sightline)

		var barrel := Line2D.new()
		barrel.width = 4.0
		barrel.default_color = Color(1.0, 0.78, 0.35, 1.0)
		barrel.add_point(Vector2.ZERO)
		barrel.add_point(dir_g * 22.0)
		root.add_child(barrel)

		add_child(root)
		_turret_visuals.append({
			"root": root,
			"barrel": barrel,
			"sightline": sightline,
			"init_dir_x": dir_x_init,
			"init_dir_y": dir_y_init,
		})


func _build_terrain_side(node_name: String, aero_surface: PackedVector2Array) -> void:
	if aero_surface.size() < 2:
		return

	var body := StaticBody2D.new()
	body.name = node_name
	body.add_to_group("terrain")

	var poly := PackedVector2Array()
	for pt in aero_surface:
		poly.append(SimState.aero_to_godot_pos(pt))
	var last_pt: Vector2 = aero_surface[aero_surface.size() - 1]
	var first_pt: Vector2 = aero_surface[0]
	poly.append(Vector2(last_pt.x, TERRAIN_BASE_GODOT_Y))
	poly.append(Vector2(first_pt.x, TERRAIN_BASE_GODOT_Y))

	var col := CollisionPolygon2D.new()
	col.polygon = poly
	body.add_child(col)

	var visual := Polygon2D.new()
	visual.color = Color(0.24, 0.22, 0.24, 1.0)
	visual.polygon = poly
	body.add_child(visual)

	var ridge := Line2D.new()
	ridge.width = 2.0
	ridge.default_color = Color(0.62, 0.56, 0.52, 1.0)
	for pt in aero_surface:
		ridge.add_point(SimState.aero_to_godot_pos(pt))
	body.add_child(ridge)

	add_child(body)
