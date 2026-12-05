extends Node2D

const LevelDefinitions = preload("res://core/sim/level_definitions.gd")
const SimState = preload("res://core/sim/simulation_state.gd")

const PAD_THICKNESS: float = 16.0
const TERRAIN_BASE_GODOT_Y: float = 240.0

@export var level_id: String = "calibration"

var _built: bool = false
var _config: Dictionary = {}


func _ready() -> void:
	build_geometry()


func get_level_config() -> Dictionary:
	if _config.is_empty():
		_config = LevelDefinitions.get_level(level_id)
	return _config


func build_geometry() -> void:
	if _built:
		return
	_built = true
	_config = LevelDefinitions.get_level(level_id)
	if _config.is_empty():
		push_error("Invalid level_id '%s' in level scene." % level_id)
		return

	_build_landing_pad()
	_build_terrain_side("TerrainLeft", _config["terrain_left"])
	_build_terrain_side("TerrainRight", _config["terrain_right"])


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

	# Safe-zone footprint markers (exact center bounds for clean touchdown)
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


func _build_terrain_side(node_name: String, aero_surface: PackedVector2Array) -> void:
	if aero_surface.size() < 2:
		return

	var body := StaticBody2D.new()
	body.name = node_name
	body.add_to_group("terrain")

	var poly := PackedVector2Array()
	for pt in aero_surface:
		poly.append(SimState.aero_to_godot_pos(pt))
	# Close polygon downward below valley floor for solid CCD collisions.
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
