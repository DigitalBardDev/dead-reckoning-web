extends Node2D

# Non-colliding visual representation of a deterministic Personal Best replay ghost.
# Pure Node2D with zero physics bodies or collision shapes.

const GHOST_HULL_COLOR := Color(0.32, 0.88, 1.0, 0.44)
const GHOST_LEG_COLOR := Color(0.28, 0.78, 0.94, 0.42)
const GHOST_OUTLINE_COLOR := Color(0.55, 0.97, 1.0, 0.88)
const GHOST_PLUME_COLOR := Color(0.35, 0.94, 1.0, 0.48)

var _plume_up: Polygon2D
var _plume_down: Polygon2D
var _plume_left: Polygon2D
var _plume_right: Polygon2D
var _plume_cw: Polygon2D
var _plume_ccw: Polygon2D
var _last_pose: Dictionary = {}


func _ready() -> void:
	z_index = 4
	visible = false
	_build_visuals()


func _build_visuals() -> void:
	var hull_pts := PackedVector2Array([
		Vector2(-10, -18),
		Vector2(10, -18),
		Vector2(14, -4),
		Vector2(12, 8),
		Vector2(-12, 8),
		Vector2(-14, -4),
	])
	var hull := Polygon2D.new()
	hull.color = GHOST_HULL_COLOR
	hull.polygon = hull_pts
	add_child(hull)

	var outline := Line2D.new()
	outline.width = 1.5
	outline.default_color = GHOST_OUTLINE_COLOR
	var loop_pts := PackedVector2Array(hull_pts)
	loop_pts.append(hull_pts[0])
	outline.points = loop_pts
	add_child(outline)

	var leg_l := Polygon2D.new()
	leg_l.color = GHOST_LEG_COLOR
	leg_l.polygon = PackedVector2Array([Vector2(-10, 6), Vector2(-6, 6), Vector2(-13, 18), Vector2(-16, 18)])
	add_child(leg_l)

	var leg_r := Polygon2D.new()
	leg_r.color = GHOST_LEG_COLOR
	leg_r.polygon = PackedVector2Array([Vector2(6, 6), Vector2(10, 6), Vector2(16, 18), Vector2(13, 18)])
	add_child(leg_r)

	_plume_up = _make_plume(Vector2(0, 10), PackedVector2Array([Vector2(-6, 0), Vector2(6, 0), Vector2(0, 24)]))
	_plume_down = _make_plume(Vector2(0, -18), PackedVector2Array([Vector2(-4, 0), Vector2(4, 0), Vector2(0, -16)]))
	_plume_left = _make_plume(Vector2(13, 0), PackedVector2Array([Vector2(0, -3), Vector2(14, 0), Vector2(0, 3)]))
	_plume_right = _make_plume(Vector2(-13, 0), PackedVector2Array([Vector2(0, -3), Vector2(-14, 0), Vector2(0, 3)]))
	_plume_cw = _make_plume(Vector2(-10, -14), PackedVector2Array([Vector2(0, -2), Vector2(-10, 0), Vector2(0, 2)]))
	_plume_ccw = _make_plume(Vector2(10, -14), PackedVector2Array([Vector2(0, -2), Vector2(10, 0), Vector2(0, 2)]))


func _make_plume(pos: Vector2, poly: PackedVector2Array) -> Polygon2D:
	var p := Polygon2D.new()
	p.visible = false
	p.position = pos
	p.color = GHOST_PLUME_COLOR
	p.polygon = poly
	add_child(p)
	return p


func sync_pose(pose: Dictionary) -> void:
	_last_pose = pose.duplicate(true)
	var show_ghost: bool = bool(pose.get("visible", false)) and bool(pose.get("loaded", false))
	visible = show_ghost
	if not show_ghost:
		_hide_plumes()
		return

	global_position = pose.get("godot_pos", Vector2.ZERO)
	rotation = float(pose.get("godot_rot", 0.0))
	var thrust: Dictionary = pose.get("thrust", {})
	_update_plume(_plume_up, float(thrust.get("up", 0.0)), true)
	_update_plume(_plume_down, float(thrust.get("down", 0.0)), true)
	_update_plume(_plume_left, float(thrust.get("left", 0.0)), false)
	_update_plume(_plume_right, float(thrust.get("right", 0.0)), false)
	_update_plume(_plume_cw, float(thrust.get("cw", 0.0)), false)
	_update_plume(_plume_ccw, float(thrust.get("ccw", 0.0)), false)


func get_last_pose() -> Dictionary:
	return _last_pose.duplicate(true)


func _hide_plumes() -> void:
	for p in [_plume_up, _plume_down, _plume_left, _plume_right, _plume_cw, _plume_ccw]:
		if p != null:
			p.visible = false


func _update_plume(plume: Polygon2D, throttle: float, vertical: bool) -> void:
	if plume == null:
		return
	plume.visible = throttle > 0.01
	if plume.visible:
		var factor: float = 0.35 + throttle * 0.9
		plume.scale = Vector2(1.0, factor) if vertical else Vector2(factor, 1.0)
