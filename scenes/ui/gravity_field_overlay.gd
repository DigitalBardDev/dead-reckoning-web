extends Node2D

# Grid-based directional gravity field arrow overlay matching WindFieldOverlay style,
# color-coded to the 3 gravity region types (sideways = violet, inverted = teal, high_g = amber).

const HazardSim = preload("res://core/sim/hazard_simulation.gd")
const SimState = preload("res://core/sim/simulation_state.gd")

const DEFAULT_GRID_SPACING: float = 68.0
const MAX_REF_GRAV_ACCEL: float = 14.0
const CALM_GRAV_EPS: float = 0.08

const COLOR_SIDEWAYS := Color(0.76, 0.54, 1.0, 1.0)
const COLOR_INVERTED := Color(0.28, 0.94, 0.86, 1.0)
const COLOR_HIGH_G := Color(1.0, 0.72, 0.26, 1.0)
const COLOR_DEFAULT := Color(0.84, 0.90, 0.96, 1.0)

var _level_config: Dictionary = {}
var _grid_spacing: float = DEFAULT_GRID_SPACING
var _cells: Array[Dictionary] = []
var _active_count: int = 0
var _calm_count: int = 0


func _ready() -> void:
	z_index = -35


static func get_zone_color(kind: String, alpha: float = 1.0) -> Color:
	var base: Color = COLOR_DEFAULT
	match kind:
		"sideways":
			base = COLOR_SIDEWAYS
		"inverted":
			base = COLOR_INVERTED
		"high_g":
			base = COLOR_HIGH_G
		_:
			base = COLOR_DEFAULT
	return Color(base.r, base.g, base.b, alpha)


static func get_zone_label(kind: String) -> String:
	match kind:
		"sideways":
			return "SIDEWAYS WELL"
		"inverted":
			return "INVERTED POCKET"
		"high_g":
			return "HIGH-G WELL"
		_:
			return ""


static func find_active_zone_kind(aero_pos: Vector2, level_config: Dictionary) -> String:
	var zones: Array = level_config.get("gravity_zones", [])
	for gz in zones:
		var min_x: float = float(gz["min_x"])
		var max_x: float = float(gz["max_x"])
		var min_y: float = float(gz["min_y"])
		var max_y: float = float(gz["max_y"])
		if aero_pos.x >= min_x and aero_pos.x <= max_x and aero_pos.y >= min_y and aero_pos.y <= max_y:
			return str(gz.get("kind", "sideways"))
	return ""


func configure_level(level_config: Dictionary, grid_spacing: float = DEFAULT_GRID_SPACING) -> void:
	_level_config = level_config.duplicate(true)
	_grid_spacing = maxf(32.0, grid_spacing)
	_cells.clear()
	_active_count = 0
	_calm_count = 0

	if _level_config.is_empty():
		queue_redraw()
		return

	_cells = build_gravity_cells(_level_config, _grid_spacing)
	for cell in _cells:
		if bool(cell["is_calm"]):
			_calm_count += 1
		else:
			_active_count += 1
	queue_redraw()


func update_time(_time_sec: float) -> void:
	# Gravity field indicators are intentionally static (no animated arrow motion).
	pass


func is_static_display() -> bool:
	return true


func get_cells() -> Array[Dictionary]:
	return _cells.duplicate(true)


func get_active_arrow_count() -> int:
	return _active_count


func get_calm_cell_count() -> int:
	return _calm_count


static func build_gravity_cells(level_config: Dictionary, grid_spacing: float = DEFAULT_GRID_SPACING) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var zones: Array = level_config.get("gravity_zones", [])
	if zones.is_empty():
		return out

	for gz in zones:
		var min_x: float = float(gz["min_x"])
		var max_x: float = float(gz["max_x"])
		var min_y: float = float(gz["min_y"])
		var max_y: float = float(gz["max_y"])
		var kind: String = str(gz.get("kind", "sideways"))
		var span_x: float = max_x - min_x
		var span_y: float = max_y - min_y
		if span_x <= 10.0 or span_y <= 10.0:
			continue

		var cols: int = maxi(2, int(floor(span_x / grid_spacing)))
		var rows: int = maxi(2, int(floor(span_y / grid_spacing)))
		var step_x: float = span_x / float(cols)
		var step_y: float = span_y / float(rows)

		for cx in range(cols):
			var aero_x: float = min_x + (float(cx) + 0.5) * step_x
			for ry in range(rows):
				var aero_y: float = min_y + (float(ry) + 0.5) * step_y
				var comp: Dictionary = HazardSim.sample_gravity_components(Vector2(aero_x, aero_y), level_config)
				var grav_aero := Vector2(float(comp["gx"]), float(comp["gy"]))
				var mag: float = grav_aero.length()
				var is_calm: bool = mag < CALM_GRAV_EPS
				var intensity: float = clampf(mag / MAX_REF_GRAV_ACCEL, 0.0, 1.0)
				var grav_godot := Vector2(grav_aero.x, -grav_aero.y)
				var angle_rad: float = grav_godot.angle() if not is_calm else 0.0
				var arrow_len: float = lerpf(16.0, 38.0, intensity) if not is_calm else 0.0
				var line_w: float = lerpf(1.6, 2.8, intensity) if not is_calm else 1.2
				var alpha: float = lerpf(0.42, 0.78, intensity) if not is_calm else 0.25

				out.append({
					"zone_id": str(gz.get("id", "gz")),
					"kind": kind,
					"aero_x": aero_x,
					"aero_y": aero_y,
					"godot_pos": SimState.aero_to_godot_pos(Vector2(aero_x, aero_y)),
					"grav_aero": grav_aero,
					"magnitude": mag,
					"intensity": intensity,
					"is_calm": is_calm,
					"angle": angle_rad,
					"length": arrow_len,
					"width": line_w,
					"alpha": alpha,
					"color": get_zone_color(kind, alpha),
				})
	return out


func _draw() -> void:
	for cell in _cells:
		if bool(cell["is_calm"]):
			continue

		var center: Vector2 = cell["godot_pos"]
		var draw_color: Color = cell["color"]
		var angle_rad: float = float(cell["angle"])
		var length: float = float(cell["length"])
		var line_w: float = float(cell["width"])
		var intensity: float = float(cell["intensity"])
		var alpha: float = float(cell["alpha"])

		var dir := Vector2(cos(angle_rad), sin(angle_rad))
		var perp := Vector2(-dir.y, dir.x)

		# Static directional gravity chevron glyph scaled by pull strength (zero motion)
		var tail: Vector2 = center - dir * (length * 0.46)
		var tip: Vector2 = center + dir * (length * 0.50)
		var head_len: float = clampf(length * 0.30, 5.2, 10.5)
		var head_w: float = head_len * 0.56
		var wing_l: Vector2 = tip - dir * head_len + perp * head_w
		var wing_r: Vector2 = tip - dir * head_len - perp * head_w
		var soft_tail_col := Color(draw_color.r, draw_color.g, draw_color.b, alpha * 0.52)

		draw_line(tail - perp * 2.6, tail + perp * 2.6, soft_tail_col, 1.2, true)
		draw_line(tail, tip, draw_color, line_w, true)
		draw_line(tip, wing_l, draw_color, line_w, true)
		draw_line(tip, wing_r, draw_color, line_w, true)

		# Static strength-tier chevrons (2 chevrons >= 38%, 3 chevrons >= 72%)
		if intensity >= 0.38:
			var tip2: Vector2 = tip - dir * (head_len * 0.86)
			var w2_l: Vector2 = tip2 - dir * (head_len * 0.72) + perp * (head_w * 0.84)
			var w2_r: Vector2 = tip2 - dir * (head_len * 0.72) - perp * (head_w * 0.84)
			var col2 := Color(draw_color.r, draw_color.g, draw_color.b, alpha * 0.78)
			draw_line(tip2, w2_l, col2, maxf(1.2, line_w * 0.86), true)
			draw_line(tip2, w2_r, col2, maxf(1.2, line_w * 0.86), true)
		if intensity >= 0.72:
			var tip3: Vector2 = tip - dir * (head_len * 1.66)
			var w3_l: Vector2 = tip3 - dir * (head_len * 0.65) + perp * (head_w * 0.72)
			var w3_r: Vector2 = tip3 - dir * (head_len * 0.65) - perp * (head_w * 0.72)
			var col3 := Color(draw_color.r, draw_color.g, draw_color.b, alpha * 0.58)
			draw_line(tip3, w3_l, col3, maxf(1.1, line_w * 0.78), true)
			draw_line(tip3, w3_r, col3, maxf(1.1, line_w * 0.78), true)
