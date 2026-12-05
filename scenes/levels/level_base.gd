extends Node2D

const LevelDefinitions = preload("res://core/sim/level_definitions.gd")
const SimState = preload("res://core/sim/simulation_state.gd")
const WindModel = preload("res://core/sim/wind_model.gd")

const PAD_THICKNESS: float = 16.0
const TERRAIN_BASE_GODOT_Y: float = 260.0

@export var level_id: String = "calibration"
@export var level_seed: int = -1

var _built: bool = false
var _config: Dictionary = {}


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


func build_geometry() -> void:
	if _built:
		return
	_built = true
	_config = LevelDefinitions.get_level(level_id, level_seed)
	if _config.is_empty():
		push_error("Invalid level_id '%s' in level scene." % level_id)
		return

	_build_localized_wind_zone()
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

	var pad_body := StaticBody2D.new()
	pad_body.name = "LandingPad"
	pad_body.position = Vector2(pad_x, pad_y_godot + PAD_THICKNESS * 0.5)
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

	var visual := Polygon2D.new()
	visual.color = Color(0.76, 0.24, 0.20, 1.0)
	visual.polygon = PackedVector2Array([
		Vector2(-ow * 0.5, -oh * 0.5),
		Vector2(ow * 0.5, -oh * 0.5),
		Vector2(ow * 0.5, oh * 0.5),
		Vector2(-ow * 0.5, oh * 0.5),
	])
	body.add_child(visual)

	var border := Line2D.new()
	border.width = 2.0
	border.default_color = Color(0.98, 0.62, 0.28, 1.0)
	border.closed = true
	border.add_point(Vector2(-ow * 0.5, -oh * 0.5))
	border.add_point(Vector2(ow * 0.5, -oh * 0.5))
	border.add_point(Vector2(ow * 0.5, oh * 0.5))
	border.add_point(Vector2(-ow * 0.5, oh * 0.5))
	body.add_child(border)

	add_child(body)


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
