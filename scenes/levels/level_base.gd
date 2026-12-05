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
	visual.color = Color(0.22, 0.82, 0.48, 1.0)
	visual.polygon = PackedVector2Array([
		Vector2(-pad_w * 0.5, -PAD_THICKNESS * 0.5),
		Vector2(pad_w * 0.5, -PAD_THICKNESS * 0.5),
		Vector2(pad_w * 0.5, PAD_THICKNESS * 0.5),
		Vector2(-pad_w * 0.5, PAD_THICKNESS * 0.5),
	])
	pad_body.add_child(visual)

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
	visual.color = Color(0.36, 0.31, 0.28, 1.0)
	visual.polygon = poly
	body.add_child(visual)

	add_child(body)
