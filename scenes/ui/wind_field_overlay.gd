extends Node2D

const WindModel = preload("res://core/sim/wind_model.gd")
const SimState = preload("res://core/sim/simulation_state.gd")

const DEFAULT_GRID_SPACING: float = 96.0
const MAX_REF_WIND_N: float = 1400.0
const CALM_WIND_EPS_N: float = 15.0
const LOCALIZED_REFRESH_DT: float = 0.05

var _level_config: Dictionary = {}
var _wind_model = WindModel.new()
var _grid_spacing: float = DEFAULT_GRID_SPACING
var _grid_points: Array[Dictionary] = []
var _cells: Array[Dictionary] = []
var _wind_mode: String = WindModel.MODE_CALM
var _last_sampled_time: float = -1.0
var _active_count: int = 0
var _calm_count: int = 0


func _ready() -> void:
	z_index = -40


func configure_level(level_config: Dictionary, grid_spacing: float = DEFAULT_GRID_SPACING) -> void:
	_level_config = level_config.duplicate(true)
	_grid_spacing = maxf(32.0, grid_spacing)
	_grid_points.clear()
	_cells.clear()
	_active_count = 0
	_calm_count = 0
	_last_sampled_time = -1.0

	if _level_config.is_empty():
		_wind_mode = WindModel.MODE_CALM
		queue_redraw()
		return

	_wind_mode = str(_level_config.get("wind_mode", WindModel.MODE_CALM))
	_wind_model = WindModel.new()
	_wind_model.configure(
		_wind_mode,
		int(_level_config.get("seed", 0)),
		str(_level_config.get("level_id", "")),
		_level_config
	)

	_grid_points = build_grid_points(_level_config, _grid_spacing)
	update_time(0.0, true)


func update_time(time_sec: float, force: bool = false) -> void:
	if _grid_points.is_empty():
		return
	var clamped_t: float = maxf(0.0, time_sec)
	if not force:
		if _wind_mode != WindModel.MODE_LOCALIZED and _last_sampled_time >= 0.0:
			return
		if _last_sampled_time >= 0.0 and absf(clamped_t - _last_sampled_time) < LOCALIZED_REFRESH_DT:
			return

	_last_sampled_time = clamped_t
	_cells = evaluate_grid_cells(_grid_points, _wind_model, clamped_t)
	_active_count = 0
	_calm_count = 0
	for cell in _cells:
		if bool(cell["is_calm"]):
			_calm_count += 1
		else:
			_active_count += 1
	queue_redraw()


func is_static_display() -> bool:
	return true


func draws_calm_grid() -> bool:
	return false


func get_cells() -> Array[Dictionary]:
	return _cells.duplicate(true)


func get_active_arrow_count() -> int:
	return _active_count


func get_calm_cell_count() -> int:
	return _calm_count


func get_wind_mode() -> String:
	return _wind_mode


static func build_grid_points(level_config: Dictionary, grid_spacing: float = DEFAULT_GRID_SPACING) -> Array[Dictionary]:
	var pts: Array[Dictionary] = []
	var corridor: Dictionary = level_config.get("corridor", {})
	var min_x: float = float(corridor.get("min_x", -720.0)) + grid_spacing * 0.5
	var max_x: float = float(corridor.get("max_x", 720.0)) - grid_spacing * 0.5
	var min_y: float = float(corridor.get("min_y", -80.0))
	var max_y: float = float(corridor.get("max_y", 620.0)) - 28.0

	var cols: int = maxi(1, int(floor((max_x - min_x) / grid_spacing)) + 1)
	var start_y: float = min_y + 24.0
	var rows: int = maxi(1, int(floor((max_y - start_y) / grid_spacing)) + 1)

	for cx in range(cols):
		var aero_x: float = min_x + float(cx) * grid_spacing
		var ground_y: float = SimState.sample_terrain_height_at(aero_x, level_config)
		for ry in range(rows):
			var aero_y: float = start_y + float(ry) * grid_spacing
			if aero_y < (ground_y + 22.0) or aero_y > max_y:
				continue
			pts.append({
				"aero_x": aero_x,
				"aero_y": aero_y,
				"altitude": aero_y - ground_y,
				"godot_pos": SimState.aero_to_godot_pos(Vector2(aero_x, aero_y)),
			})
	return pts


static func evaluate_grid_cells(
	grid_points: Array[Dictionary],
	wind_model,
	time_sec: float
) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for pt in grid_points:
		var aero_x: float = float(pt["aero_x"])
		var aero_y: float = float(pt["aero_y"])
		var alt: float = float(pt["altitude"])
		var wind_aero: Vector2 = wind_model.sample_wind(alt, time_sec, aero_x)
		var speed: float = wind_aero.length()
		var is_calm: bool = speed < CALM_WIND_EPS_N
		var intensity: float = clampf(speed / MAX_REF_WIND_N, 0.0, 1.0)
		var wind_godot := Vector2(wind_aero.x, -wind_aero.y)
		var angle_rad: float = wind_godot.angle() if not is_calm else 0.0
		var arrow_len: float = lerpf(14.0, 42.0, intensity) if not is_calm else 0.0
		var line_w: float = lerpf(1.4, 2.8, intensity) if not is_calm else 1.0
		var alpha: float = lerpf(0.22, 0.58, intensity) if not is_calm else 0.14

		out.append({
			"aero_x": aero_x,
			"aero_y": aero_y,
			"godot_pos": pt["godot_pos"],
			"wind_aero": wind_aero,
			"speed": speed,
			"intensity": intensity,
			"is_calm": is_calm,
			"angle": angle_rad,
			"length": arrow_len,
			"width": line_w,
			"alpha": alpha,
		})
	return out


func _draw() -> void:
	for cell in _cells:
		# Never draw background grid dots in calm air so the procedural sky backdrop stays clean
		if bool(cell["is_calm"]):
			continue

		var center: Vector2 = cell["godot_pos"]
		var angle_rad: float = float(cell["angle"])
		var length: float = float(cell["length"])
		var line_w: float = float(cell["width"])
		var intensity: float = float(cell["intensity"])
		var alpha: float = float(cell["alpha"])

		var warm_blend: float = clampf((intensity - 0.50) / 0.50, 0.0, 1.0)
		var base_color: Color = Color(0.38, 0.84, 1.0, alpha).lerp(Color(1.0, 0.76, 0.30, alpha), warm_blend)
		var tail_color := Color(base_color.r, base_color.g, base_color.b, alpha * 0.48)
		var dir := Vector2(cos(angle_rad), sin(angle_rad))
		var perp := Vector2(-dir.y, dir.x)

		# Static directional vector + strength-tiered chevrons (zero motion)
		var tail: Vector2 = center - dir * (length * 0.48)
		var tip: Vector2 = center + dir * (length * 0.52)
		var head_len: float = clampf(length * 0.28, 5.0, 10.5)
		var head_w: float = head_len * 0.56
		var wing_l: Vector2 = tip - dir * head_len + perp * head_w
		var wing_r: Vector2 = tip - dir * head_len - perp * head_w

		# Subtle perpendicular anchor tick at tail + static shaft + primary chevron
		draw_line(tail - perp * 2.4, tail + perp * 2.4, tail_color, 1.1, true)
		draw_line(tail, tip, base_color, line_w, true)
		draw_line(tip, wing_l, base_color, line_w, true)
		draw_line(tip, wing_r, base_color, line_w, true)

		# Static strength-tier chevrons (2 chevrons >= 45%, 3 chevrons >= 78%)
		if intensity >= 0.45:
			var tip2: Vector2 = tip - dir * (head_len * 0.85)
			var w2_l: Vector2 = tip2 - dir * (head_len * 0.72) + perp * (head_w * 0.84)
			var w2_r: Vector2 = tip2 - dir * (head_len * 0.72) - perp * (head_w * 0.84)
			var col2 := Color(base_color.r, base_color.g, base_color.b, alpha * 0.78)
			draw_line(tip2, w2_l, col2, maxf(1.2, line_w * 0.86), true)
			draw_line(tip2, w2_r, col2, maxf(1.2, line_w * 0.86), true)
		if intensity >= 0.78:
			var tip3: Vector2 = tip - dir * (head_len * 1.65)
			var w3_l: Vector2 = tip3 - dir * (head_len * 0.65) + perp * (head_w * 0.72)
			var w3_r: Vector2 = tip3 - dir * (head_len * 0.65) - perp * (head_w * 0.72)
			var col3 := Color(base_color.r, base_color.g, base_color.b, alpha * 0.58)
			draw_line(tip3, w3_l, col3, maxf(1.1, line_w * 0.78), true)
			draw_line(tip3, w3_r, col3, maxf(1.1, line_w * 0.78), true)
