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
			var r: float = maxf(3.2, float(proj.get("radius", 6.0)))
			var vel_g := Vector2(float(proj.get("vx", 0.0)), -float(proj.get("vy", 0.0)))
			if vel_g.length_squared() > 1.0:
				var v_dir: Vector2 = vel_g.normalized()
				var tail_far: Vector2 = pos_g - v_dir * (r * 5.2)
				var tail_mid: Vector2 = pos_g - v_dir * (r * 2.5)
				draw_line(tail_far, tail_mid, Color(1.0, 0.36, 0.16, 0.30), maxf(1.6, r * 0.48), true)
				draw_line(tail_mid, pos_g, Color(1.0, 0.62, 0.24, 0.78), maxf(2.4, r * 0.72), true)
				draw_line(pos_g - v_dir * (r * 1.4), pos_g, Color(1.0, 0.92, 0.66, 0.90), maxf(1.4, r * 0.36), true)
			# Soft thermal halo + high-contrast rim + blazing core
			draw_circle(pos_g, r * 1.95, Color(1.0, 0.34, 0.16, 0.22))
			draw_circle(pos_g, r * 1.22, Color(0.08, 0.03, 0.04, 0.85))
			draw_circle(pos_g, r, Color(1.0, 0.30, 0.18, 0.98))
			draw_circle(pos_g, r * 0.54, Color(1.0, 0.84, 0.42, 1.0))
			draw_circle(pos_g, r * 0.28, Color(1.0, 0.98, 0.90, 1.0))


class WindZoneVisual extends Node2D:
	var center_x: float = 0.0
	var radius: float = 200.0
	var top_y: float = -700.0
	var bottom_y: float = TERRAIN_BASE_GODOT_Y

	func configure(p_cx: float, p_radius: float, p_top_y: float, p_bottom_y: float) -> void:
		center_x = p_cx
		radius = p_radius
		top_y = p_top_y
		bottom_y = p_bottom_y
		queue_redraw()

	func _draw() -> void:
		var left_x: float = center_x - radius
		var span_w: float = radius * 2.0
		var span_h: float = bottom_y - top_y
		# Layered atmospheric current column wash (feathered outer + core band)
		draw_rect(Rect2(left_x, top_y, span_w, span_h), Color(0.20, 0.52, 0.88, 0.075), true)
		var core_inset: float = span_w * 0.16
		draw_rect(Rect2(left_x + core_inset, top_y, span_w - core_inset * 2.0, span_h), Color(0.26, 0.62, 0.96, 0.055), true)

		# Dashed perimeter rails with inward altitude ticks
		var rail_col := Color(0.38, 0.78, 1.0, 0.36)
		var tick_col := Color(0.48, 0.86, 1.0, 0.46)
		var y: float = top_y
		while y < bottom_y:
			var seg_end: float = minf(bottom_y, y + 18.0)
			draw_line(Vector2(left_x, y), Vector2(left_x, seg_end), rail_col, 1.4, true)
			draw_line(Vector2(left_x + span_w, y), Vector2(left_x + span_w, seg_end), rail_col, 1.4, true)
			y += 30.0
		var ty: float = top_y + 32.0
		while ty < bottom_y - 16.0:
			draw_line(Vector2(left_x, ty), Vector2(left_x + 7.0, ty), tick_col, 1.2, true)
			draw_line(Vector2(left_x + span_w, ty), Vector2(left_x + span_w - 7.0, ty), tick_col, 1.2, true)
			ty += 64.0


class GravityZoneVisual extends Node2D:
	var zone_rect: Rect2 = Rect2()
	var base_color: Color = Color(0.60, 0.35, 0.92, 1.0)
	var kind: String = "sideways"
	var strength_tier: int = 1

	func configure(p_rect: Rect2, p_kind: String, p_strength_mag: float = 6.0) -> void:
		zone_rect = p_rect
		kind = p_kind
		strength_tier = 3 if p_strength_mag >= 10.0 else (2 if p_strength_mag >= 5.5 else 1)
		if kind == "inverted":
			base_color = Color(0.24, 0.92, 0.84, 1.0)
		elif kind == "high_g":
			base_color = Color(1.0, 0.68, 0.22, 1.0)
		else:
			base_color = Color(0.72, 0.48, 1.0, 1.0)
		queue_redraw()

	func _draw() -> void:
		if zone_rect.size.x <= 2.0 or zone_rect.size.y <= 2.0:
			return
		var x0: float = zone_rect.position.x
		var y0: float = zone_rect.position.y
		var x1: float = x0 + zone_rect.size.x
		var y1: float = y0 + zone_rect.size.y

		# Soft layered field tint + subtle inset contour
		draw_rect(zone_rect, Color(base_color.r, base_color.g, base_color.b, 0.11), true)
		var inset_rect := zone_rect.grow(-5.0)
		if inset_rect.size.x > 8.0 and inset_rect.size.y > 8.0:
			draw_rect(inset_rect, Color(base_color.r, base_color.g, base_color.b, 0.05), true)

		# Clean dashed perimeter + bright corner brackets
		var edge_col := Color(base_color.r, base_color.g, base_color.b, 0.44)
		var bracket_col := Color(base_color.r, base_color.g, base_color.b, 0.88)
		_draw_dashed_seg(Vector2(x0, y0), Vector2(x1, y0), edge_col, 1.4, 10.0, 7.0)
		_draw_dashed_seg(Vector2(x1, y0), Vector2(x1, y1), edge_col, 1.4, 10.0, 7.0)
		_draw_dashed_seg(Vector2(x1, y1), Vector2(x0, y1), edge_col, 1.4, 10.0, 7.0)
		_draw_dashed_seg(Vector2(x0, y1), Vector2(x0, y0), edge_col, 1.4, 10.0, 7.0)

		var brk: float = minf(16.0, minf(zone_rect.size.x, zone_rect.size.y) * 0.24)
		# Top-left, top-right, bottom-right, bottom-left L-brackets
		draw_line(Vector2(x0, y0 + brk), Vector2(x0, y0), bracket_col, 2.2, true)
		draw_line(Vector2(x0, y0), Vector2(x0 + brk, y0), bracket_col, 2.2, true)
		draw_line(Vector2(x1 - brk, y0), Vector2(x1, y0), bracket_col, 2.2, true)
		draw_line(Vector2(x1, y0), Vector2(x1, y0 + brk), bracket_col, 2.2, true)
		draw_line(Vector2(x1, y1 - brk), Vector2(x1, y1), bracket_col, 2.2, true)
		draw_line(Vector2(x1, y1), Vector2(x1 - brk, y1), bracket_col, 2.2, true)
		draw_line(Vector2(x0 + brk, y1), Vector2(x0, y1), bracket_col, 2.2, true)
		draw_line(Vector2(x0, y1), Vector2(x0, y1 - brk), bracket_col, 2.2, true)

		# Midpoint perimeter ticks & static strength-tier pips inside top-left corner
		var mid_x: float = (x0 + x1) * 0.5
		var mid_y: float = (y0 + y1) * 0.5
		draw_line(Vector2(mid_x, y0), Vector2(mid_x, y0 + 5.0), bracket_col, 1.5, true)
		draw_line(Vector2(mid_x, y1), Vector2(mid_x, y1 - 5.0), bracket_col, 1.5, true)
		draw_line(Vector2(x0, mid_y), Vector2(x0 + 5.0, mid_y), bracket_col, 1.5, true)
		draw_line(Vector2(x1, mid_y), Vector2(x1 - 5.0, mid_y), bracket_col, 1.5, true)
		for pip_i in range(strength_tier):
			var px: float = x0 + 8.0 + float(pip_i) * 6.5
			if px + 4.0 < x1 - 6.0 and y0 + 9.0 < y1 - 6.0:
				draw_rect(Rect2(px, y0 + 5.5, 4.0, 2.5), bracket_col, true)

	func _draw_dashed_seg(a: Vector2, b: Vector2, col: Color, width: float, dash: float, gap: float) -> void:
		var delta: Vector2 = b - a
		var total: float = delta.length()
		if total < 1.0:
			return
		var dir: Vector2 = delta / total
		var d: float = 0.0
		var step: float = dash + gap
		while d < total:
			var d_end: float = minf(total, d + dash)
			draw_line(a + dir * d, a + dir * d_end, col, width, true)
			d += step


class CorridorBoundsVisual extends Node2D:
	var min_x: float = -900.0
	var max_x: float = 900.0
	var min_y: float = -120.0
	var max_y: float = 840.0

	func configure(corridor: Dictionary) -> void:
		min_x = float(corridor.get("min_x", -900.0))
		max_x = float(corridor.get("max_x", 900.0))
		min_y = float(corridor.get("min_y", -120.0))
		max_y = float(corridor.get("max_y", 840.0))
		queue_redraw()

	func _draw() -> void:
		var top_y: float = -max_y
		var bot_y: float = maxf(TERRAIN_BASE_GODOT_Y, -min_y)
		var span_w: float = max_x - min_x
		var span_h: float = bot_y - top_y
		if span_w <= 20.0 or span_h <= 20.0:
			return

		# Subtle stepped danger wash just outside ceiling and left/right containment walls
		var band_inner: float = 14.0
		var band_outer: float = 36.0
		var wash_inner := Color(0.95, 0.22, 0.20, 0.13)
		var wash_outer := Color(0.95, 0.22, 0.20, 0.055)
		draw_rect(Rect2(min_x - band_outer, top_y - band_outer, span_w + band_outer * 2.0, band_outer - band_inner), wash_outer, true)
		draw_rect(Rect2(min_x - band_inner, top_y - band_inner, span_w + band_inner * 2.0, band_inner), wash_inner, true)
		draw_rect(Rect2(min_x - band_outer, top_y, band_outer - band_inner, span_h), wash_outer, true)
		draw_rect(Rect2(min_x - band_inner, top_y, band_inner, span_h), wash_inner, true)
		draw_rect(Rect2(max_x + band_inner, top_y, band_outer - band_inner, span_h), wash_outer, true)
		draw_rect(Rect2(max_x, top_y, band_inner, span_h), wash_inner, true)

		# Dashed crimson/amber containment rails along ceiling, left wall, and right wall
		var rail_col := Color(0.98, 0.34, 0.28, 0.72)
		var trim_col := Color(1.0, 0.62, 0.28, 0.42)
		_draw_dashed_line(Vector2(min_x, top_y), Vector2(max_x, top_y), rail_col, 2.0, 16.0, 10.0)
		_draw_dashed_line(Vector2(min_x, top_y), Vector2(min_x, bot_y), rail_col, 2.0, 16.0, 10.0)
		_draw_dashed_line(Vector2(max_x, top_y), Vector2(max_x, bot_y), rail_col, 2.0, 16.0, 10.0)
		draw_line(Vector2(min_x, top_y - 3.0), Vector2(max_x, top_y - 3.0), trim_col, 1.0, true)

		# Inward directional chevron & hash marks along ceiling (pointing down) and side walls (pointing inward)
		var chev_col := Color(1.0, 0.56, 0.30, 0.60)
		var step_x: float = 96.0
		var cx: float = min_x + 48.0
		while cx <= max_x - 48.0:
			draw_line(Vector2(cx - 5.0, top_y + 3.0), Vector2(cx, top_y + 9.0), chev_col, 1.4, true)
			draw_line(Vector2(cx + 5.0, top_y + 3.0), Vector2(cx, top_y + 9.0), chev_col, 1.4, true)
			cx += step_x

		var step_y: float = 96.0
		var cy: float = top_y + 52.0
		while cy <= bot_y - 48.0:
			draw_line(Vector2(min_x + 3.0, cy - 5.0), Vector2(min_x + 9.0, cy), chev_col, 1.4, true)
			draw_line(Vector2(min_x + 3.0, cy + 5.0), Vector2(min_x + 9.0, cy), chev_col, 1.4, true)
			draw_line(Vector2(max_x - 3.0, cy - 5.0), Vector2(max_x - 9.0, cy), chev_col, 1.4, true)
			draw_line(Vector2(max_x - 3.0, cy + 5.0), Vector2(max_x - 9.0, cy), chev_col, 1.4, true)
			cy += step_y

		# Corner containment brackets at top-left and top-right
		var brk: float = 22.0
		var brk_col := Color(1.0, 0.42, 0.30, 0.90)
		draw_line(Vector2(min_x, top_y + brk), Vector2(min_x, top_y), brk_col, 2.6, true)
		draw_line(Vector2(min_x, top_y), Vector2(min_x + brk, top_y), brk_col, 2.6, true)
		draw_line(Vector2(max_x - brk, top_y), Vector2(max_x, top_y), brk_col, 2.6, true)
		draw_line(Vector2(max_x, top_y), Vector2(max_x, top_y + brk), brk_col, 2.6, true)

	func _draw_dashed_line(a: Vector2, b: Vector2, col: Color, width: float, dash: float, gap: float) -> void:
		var delta: Vector2 = b - a
		var total: float = delta.length()
		if total < 1.0:
			return
		var dir: Vector2 = delta / total
		var d: float = 0.0
		var step: float = dash + gap
		while d < total:
			var d_end: float = minf(total, d + dash)
			draw_line(a + dir * d, a + dir * d_end, col, width, true)
			d += step


class ObstaclePanelVisual extends Node2D:
	var size_wh: Vector2 = Vector2(40.0, 120.0)
	var is_vgate: bool = false
	var gate_kind: String = "horizontal"

	func configure(p_w: float, p_h: float, p_is_vgate: bool, p_gate_kind: String = "") -> void:
		size_wh = Vector2(p_w, p_h)
		is_vgate = p_is_vgate
		if not p_gate_kind.is_empty():
			gate_kind = p_gate_kind
		else:
			gate_kind = "vertical" if p_is_vgate else "horizontal"
		queue_redraw()

	func _draw() -> void:
		if gate_kind == "cave_roof" or gate_kind == "cave_wall":
			_draw_cave_rock()
			return
		if gate_kind == "pad_structure":
			_draw_pad_structure()
			return
		_draw_gate_pillar()

	func _draw_cave_rock() -> void:
		var hw: float = size_wh.x * 0.5
		var hh: float = size_wh.y * 0.5
		var full_rect := Rect2(-hw, -hh, size_wh.x, size_wh.y)
		var is_roof: bool = gate_kind == "cave_roof"

		# Geological slate/charcoal cavern fill matching terrain palette
		var outer_rock := Color(0.12, 0.13, 0.17, 1.0)
		var body_rock := Color(0.17, 0.18, 0.22, 1.0)
		var deep_recess := Color(0.10, 0.11, 0.15, 0.85)
		var strata_dark := Color(0.09, 0.10, 0.14, 0.55)
		var strata_light := Color(0.27, 0.28, 0.34, 0.36)
		var rim_highlight := Color(0.70, 0.66, 0.62, 0.92)
		var rim_shadow := Color(0.05, 0.06, 0.09, 0.88)

		draw_rect(full_rect, outer_rock, true)
		var inset: float = minf(4.0, minf(size_wh.x, size_wh.y) * 0.18)
		var inner_rect := Rect2(-hw + inset, -hh + inset, maxf(2.0, size_wh.x - inset * 2.0), maxf(2.0, size_wh.y - inset * 2.0))
		draw_rect(inner_rect, body_rock, true)

		# Recessed core band to give depth away from the navigable face
		if is_roof:
			var core_h: float = maxf(4.0, inner_rect.size.y * 0.45)
			draw_rect(Rect2(inner_rect.position.x, inner_rect.position.y, inner_rect.size.x, core_h), deep_recess, true)
		else:
			var core_w: float = maxf(4.0, inner_rect.size.x * 0.44)
			draw_rect(Rect2(-core_w * 0.5, inner_rect.position.y + 8.0, core_w, maxf(2.0, inner_rect.size.y - 8.0)), deep_recess, true)

		# Layered geological strata lines & faceted rock ribs (purely deterministic)
		var y_step: float = 22.0
		var y: float = -hh + 16.0
		var row_idx: int = 0
		while y < hh - 10.0:
			var pts := PackedVector2Array()
			var segs: int = maxi(2, int(size_wh.x / 68.0))
			for s in range(segs + 1):
				var fx: float = float(s) / float(segs)
				var px: float = lerpf(-hw + inset, hw - inset, fx)
				var jag: float = 0.0 if (s == 0 or s == segs) else (4.0 if ((s + row_idx) % 2 == 0) else -3.5)
				pts.append(Vector2(px, clampf(y + jag, -hh + inset, hh - inset)))
			draw_polyline(pts, strata_dark if (row_idx % 2 == 0) else strata_light, 1.5, true)
			y += y_step
			row_idx += 1

		# Vertical structural rib / rock joint seams
		var x_step: float = 84.0 if is_roof else 20.0
		if size_wh.x >= 32.0:
			var x: float = -hw + x_step
			var col_idx: int = 0
			while x < hw - 18.0:
				var rib_top: float = -hh + inset
				var rib_bot: float = hh - inset
				draw_line(Vector2(x, rib_top), Vector2(x + (4.0 if col_idx % 2 == 0 else -4.0), rib_bot), Color(0.08, 0.09, 0.13, 0.45), 1.4, true)
				x += x_step
				col_idx += 1

		# Subtle outer containment stroke + warm mineral highlight along navigable tunnel faces
		draw_rect(full_rect, Color(0.32, 0.34, 0.40, 0.72), false, 1.4)
		if is_roof:
			# Bottom face (+hh in Godot Y-down) is the navigable cave ceiling surface
			draw_line(Vector2(-hw, hh - 2.2), Vector2(hw, hh - 2.2), rim_shadow, 2.2, true)
			draw_line(Vector2(-hw, hh), Vector2(hw, hh), rim_highlight, 2.4, true)
			draw_line(Vector2(-hw, -hh), Vector2(-hw, hh), Color(0.50, 0.49, 0.50, 0.75), 1.8, true)
			draw_line(Vector2(hw, -hh), Vector2(hw, hh), Color(0.50, 0.49, 0.50, 0.75), 1.8, true)
		else:
			# Top (-hh) and left/right faces are the navigable canyon baffle surfaces
			draw_line(Vector2(-hw, -hh + 2.2), Vector2(hw, -hh + 2.2), rim_shadow, 2.2, true)
			draw_line(Vector2(-hw, -hh), Vector2(hw, -hh), rim_highlight, 2.4, true)
			draw_line(Vector2(-hw, -hh), Vector2(-hw, hh), Color(0.54, 0.52, 0.52, 0.80), 1.8, true)
			draw_line(Vector2(hw, -hh), Vector2(hw, hh), Color(0.54, 0.52, 0.52, 0.80), 1.8, true)

	func _draw_pad_structure() -> void:
		var hw: float = size_wh.x * 0.5
		var hh: float = size_wh.y * 0.5
		var full_rect := Rect2(-hw, -hh, size_wh.x, size_wh.y)

		# Industrial dark steel bulkhead / truss housing behind directional pads
		var steel_outer := Color(0.11, 0.15, 0.21, 1.0)
		var steel_plate := Color(0.18, 0.23, 0.31, 1.0)
		var steel_recess := Color(0.09, 0.12, 0.18, 0.90)
		var truss_col := Color(0.32, 0.41, 0.52, 0.72)
		var trim_col := Color(0.48, 0.62, 0.76, 0.90)
		var bolt_col := Color(0.68, 0.78, 0.88, 0.80)

		draw_rect(full_rect, steel_outer, true)
		var inset: float = minf(4.0, minf(size_wh.x, size_wh.y) * 0.16)
		var inner_rect := Rect2(-hw + inset, -hh + inset, maxf(2.0, size_wh.x - inset * 2.0), maxf(2.0, size_wh.y - inset * 2.0))
		draw_rect(inner_rect, steel_plate, true)

		var recess_rect := inner_rect.grow(-minf(4.0, minf(inner_rect.size.x, inner_rect.size.y) * 0.22))
		if recess_rect.size.x > 6.0 and recess_rect.size.y > 6.0:
			draw_rect(recess_rect, steel_recess, true)
			# Cross-bracing industrial truss bays
			var vertical_bay: bool = recess_rect.size.y >= recess_rect.size.x
			if vertical_bay:
				var bay_h: float = maxf(24.0, recess_rect.size.x * 0.95)
				var y0: float = recess_rect.position.y
				var y_end: float = recess_rect.end.y
				while y0 < y_end - 4.0:
					var y1: float = minf(y_end, y0 + bay_h)
					draw_line(Vector2(recess_rect.position.x, y0), Vector2(recess_rect.end.x, y1), truss_col, 1.4, true)
					draw_line(Vector2(recess_rect.end.x, y0), Vector2(recess_rect.position.x, y1), truss_col, 1.4, true)
					draw_line(Vector2(recess_rect.position.x, y1), Vector2(recess_rect.end.x, y1), Color(0.24, 0.31, 0.40, 0.85), 1.4, true)
					y0 = y1
			else:
				var bay_w: float = maxf(24.0, recess_rect.size.y * 0.95)
				var x0: float = recess_rect.position.x
				var x_end: float = recess_rect.end.x
				while x0 < x_end - 4.0:
					var x1: float = minf(x_end, x0 + bay_w)
					draw_line(Vector2(x0, recess_rect.position.y), Vector2(x1, recess_rect.end.y), truss_col, 1.4, true)
					draw_line(Vector2(x0, recess_rect.end.y), Vector2(x1, recess_rect.position.y), truss_col, 1.4, true)
					draw_line(Vector2(x1, recess_rect.position.y), Vector2(x1, recess_rect.end.y), Color(0.24, 0.31, 0.40, 0.85), 1.4, true)
					x0 = x1
			draw_rect(recess_rect, Color(0.30, 0.39, 0.50, 0.72), false, 1.2)

		# Corner mounting bolts and clean metallic perimeter trim
		var bx: float = maxf(2.0, hw - inset - 2.0)
		var by: float = maxf(2.0, hh - inset - 2.0)
		draw_circle(Vector2(-bx, -by), 1.6, bolt_col)
		draw_circle(Vector2(bx, -by), 1.6, bolt_col)
		draw_circle(Vector2(-bx, by), 1.6, bolt_col)
		draw_circle(Vector2(bx, by), 1.6, bolt_col)
		draw_rect(full_rect, trim_col, false, 1.8)

	func _draw_gate_pillar() -> void:
		var hw: float = size_wh.x * 0.5
		var hh: float = size_wh.y * 0.5
		var full_rect := Rect2(-hw, -hh, size_wh.x, size_wh.y)

		var outer_dark: Color = Color(0.24, 0.14, 0.10, 1.0) if is_vgate else Color(0.22, 0.11, 0.12, 1.0)
		var plate_fill: Color = Color(0.68, 0.34, 0.14, 1.0) if is_vgate else Color(0.60, 0.21, 0.19, 1.0)
		var hi_bevel: Color = Color(0.95, 0.68, 0.32, 0.85) if is_vgate else Color(0.94, 0.50, 0.34, 0.82)
		var lo_bevel: Color = Color(0.14, 0.07, 0.08, 0.92)
		var seam_col: Color = Color(0.16, 0.09, 0.10, 0.72)
		var rivet_col: Color = Color(0.92, 0.76, 0.56, 0.55)
		var rim_col: Color = Color(1.0, 0.80, 0.32, 0.95) if is_vgate else Color(0.96, 0.56, 0.30, 0.92)

		# Structural outer casing + inner armored plate
		draw_rect(full_rect, outer_dark, true)
		var inset: float = minf(3.0, minf(size_wh.x, size_wh.y) * 0.18)
		var inner_rect := Rect2(-hw + inset, -hh + inset, maxf(2.0, size_wh.x - inset * 2.0), maxf(2.0, size_wh.y - inset * 2.0))
		draw_rect(inner_rect, plate_fill, true)

		# Subtle longitudinal structural spine + panel grooves
		var vertical_pillar: bool = size_wh.y >= size_wh.x
		if vertical_pillar:
			if size_wh.x >= 18.0:
				var spine_w: float = maxf(4.0, size_wh.x * 0.22)
				draw_rect(Rect2(-spine_w * 0.5, inner_rect.position.y, spine_w, inner_rect.size.y), Color(0.0, 0.0, 0.0, 0.14), true)
			var panel_step: float = 52.0
			var y: float = -hh + panel_step
			while y < hh - 18.0:
				draw_line(Vector2(-hw + inset, y), Vector2(hw - inset, y), seam_col, 1.6, true)
				draw_line(Vector2(-hw + inset, y + 1.5), Vector2(hw - inset, y + 1.5), Color(1.0, 0.82, 0.64, 0.18), 1.0, true)
				if size_wh.x >= 18.0:
					draw_circle(Vector2(-hw + inset + 3.5, y - 5.0), 1.1, rivet_col)
					draw_circle(Vector2(hw - inset - 3.5, y - 5.0), 1.1, rivet_col)
				y += panel_step
			# End-cap warning trims (top & bottom faces facing apertures)
			var cap_h: float = minf(9.0, size_wh.y * 0.16)
			draw_rect(Rect2(-hw + 1.0, -hh + 1.0, size_wh.x - 2.0, cap_h), Color(0.18, 0.12, 0.11, 0.85), true)
			draw_rect(Rect2(-hw + 1.0, hh - cap_h - 1.0, size_wh.x - 2.0, cap_h), Color(0.18, 0.12, 0.11, 0.85), true)
			draw_line(Vector2(-hw + 2.0, -hh + cap_h), Vector2(hw - 2.0, -hh + cap_h), hi_bevel, 1.4, true)
			draw_line(Vector2(-hw + 2.0, hh - cap_h), Vector2(hw - 2.0, hh - cap_h), hi_bevel, 1.4, true)
		else:
			if size_wh.y >= 18.0:
				var spine_h: float = maxf(4.0, size_wh.y * 0.22)
				draw_rect(Rect2(inner_rect.position.x, -spine_h * 0.5, inner_rect.size.x, spine_h), Color(0.0, 0.0, 0.0, 0.14), true)
			var panel_step_x: float = 52.0
			var x: float = -hw + panel_step_x
			while x < hw - 18.0:
				draw_line(Vector2(x, -hh + inset), Vector2(x, hh - inset), seam_col, 1.6, true)
				draw_line(Vector2(x + 1.5, -hh + inset), Vector2(x + 1.5, hh - inset), Color(1.0, 0.86, 0.64, 0.18), 1.0, true)
				if size_wh.y >= 18.0:
					draw_circle(Vector2(x - 5.0, -hh + inset + 3.5), 1.1, rivet_col)
					draw_circle(Vector2(x - 5.0, hh - inset - 3.5), 1.1, rivet_col)
				x += panel_step_x
			var cap_w: float = minf(9.0, size_wh.x * 0.16)
			draw_rect(Rect2(-hw + 1.0, -hh + 1.0, cap_w, size_wh.y - 2.0), Color(0.18, 0.12, 0.11, 0.85), true)
			draw_rect(Rect2(hw - cap_w - 1.0, -hh + 1.0, cap_w, size_wh.y - 2.0), Color(0.18, 0.12, 0.11, 0.85), true)
			draw_line(Vector2(-hw + cap_w, -hh + 2.0), Vector2(-hw + cap_w, hh - 2.0), hi_bevel, 1.4, true)
			draw_line(Vector2(hw - cap_w, -hh + 2.0), Vector2(hw - cap_w, hh - 2.0), hi_bevel, 1.4, true)

		# Inner bevel highlight/shadow + crisp outer perimeter
		draw_line(Vector2(-hw + inset, -hh + inset), Vector2(hw - inset, -hh + inset), Color(1.0, 0.86, 0.72, 0.25), 1.2, true)
		draw_line(Vector2(-hw + inset, -hh + inset), Vector2(-hw + inset, hh - inset), Color(1.0, 0.86, 0.72, 0.20), 1.2, true)
		draw_line(Vector2(-hw + inset, hh - inset), Vector2(hw - inset, hh - inset), lo_bevel, 1.4, true)
		draw_line(Vector2(hw - inset, -hh + inset), Vector2(hw - inset, hh - inset), lo_bevel, 1.4, true)
		draw_rect(full_rect, rim_col, false, 1.8)


class BlastDoorVisual extends Node2D:
	var size_wh: Vector2 = Vector2(28.0, 120.0)
	var is_open: bool = false
	var closing_soon: bool = false
	var progress_ratio: float = 0.0
	var is_switch_mode: bool = false
	var pulse_phase: float = 0.0

	func configure(p_w: float, p_h: float, p_is_switch: bool) -> void:
		size_wh = Vector2(p_w, p_h)
		is_switch_mode = p_is_switch
		queue_redraw()

	func update_state(p_open: bool, p_closing_soon: bool, p_progress: float, p_tick: int) -> void:
		is_open = p_open
		closing_soon = p_closing_soon
		progress_ratio = clampf(p_progress, 0.0, 1.0)
		pulse_phase = 0.5 + 0.5 * sin(float(p_tick) * 0.28)
		queue_redraw()

	func _draw() -> void:
		var hw: float = size_wh.x * 0.5
		var hh: float = size_wh.y * 0.5
		var full_rect := Rect2(-hw, -hh, size_wh.x, size_wh.y)
		var vertical_gate: bool = size_wh.y >= size_wh.x

		if is_open:
			var lane_col: Color = Color(0.98, 0.76, 0.20, 0.16 + 0.14 * pulse_phase) if closing_soon else Color(0.22, 0.90, 0.56, 0.10)
			var rail_col: Color = Color(1.0, 0.82, 0.26, 0.92) if closing_soon else Color(0.32, 0.96, 0.62, 0.68)
			draw_rect(full_rect, lane_col, true)

			# Retracted shutter stubs at jamb ends so the open aperture reads genuinely clear
			var stub: float = minf(12.0, (size_wh.y if vertical_gate else size_wh.x) * 0.12)
			var stub_col := Color(0.22, 0.30, 0.36, 0.95)
			if vertical_gate:
				draw_rect(Rect2(-hw, -hh, size_wh.x, stub), stub_col, true)
				draw_rect(Rect2(-hw, hh - stub, size_wh.x, stub), stub_col, true)
				draw_line(Vector2(-hw, -hh + stub), Vector2(hw, -hh + stub), rail_col, 2.0, true)
				draw_line(Vector2(-hw, hh - stub), Vector2(hw, hh - stub), rail_col, 2.0, true)
			else:
				draw_rect(Rect2(-hw, -hh, stub, size_wh.y), stub_col, true)
				draw_rect(Rect2(hw - stub, -hh, stub, size_wh.y), stub_col, true)
				draw_line(Vector2(-hw + stub, -hh), Vector2(-hw + stub, hh), rail_col, 2.0, true)
				draw_line(Vector2(hw - stub, -hh), Vector2(hw - stub, hh), rail_col, 2.0, true)

			# Dashed open-frame perimeter + countdown bar along side rail
			draw_rect(full_rect, rail_col, false, 1.6)
			if closing_soon:
				# Inward closing warning arrows
				var warn_col := Color(1.0, 0.84, 0.26, 0.65 + 0.30 * pulse_phase)
				if vertical_gate:
					draw_line(Vector2(-5.0, -hh + stub + 6.0), Vector2(0.0, -hh + stub + 13.0), warn_col, 2.0, true)
					draw_line(Vector2(5.0, -hh + stub + 6.0), Vector2(0.0, -hh + stub + 13.0), warn_col, 2.0, true)
					draw_line(Vector2(-5.0, hh - stub - 6.0), Vector2(0.0, hh - stub - 13.0), warn_col, 2.0, true)
					draw_line(Vector2(5.0, hh - stub - 6.0), Vector2(0.0, hh - stub - 13.0), warn_col, 2.0, true)
				else:
					draw_line(Vector2(-hw + stub + 6.0, -5.0), Vector2(-hw + stub + 13.0, 0.0), warn_col, 2.0, true)
					draw_line(Vector2(-hw + stub + 6.0, 5.0), Vector2(-hw + stub + 13.0, 0.0), warn_col, 2.0, true)
					draw_line(Vector2(hw - stub - 6.0, -5.0), Vector2(hw - stub - 13.0, 0.0), warn_col, 2.0, true)
					draw_line(Vector2(hw - stub - 6.0, 5.0), Vector2(hw - stub - 13.0, 0.0), warn_col, 2.0, true)
		else:
			# Closed armored blast shutter with diagonal hazard stripes & central locking seam
			var base_col := Color(0.56, 0.14, 0.14, 0.96) if not is_switch_mode else Color(0.52, 0.22, 0.10, 0.96)
			var stripe_col := Color(0.98, 0.68, 0.20, 0.52) if not is_switch_mode else Color(1.0, 0.84, 0.24, 0.62)
			var frame_col := Color(1.0, 0.84, 0.32, 0.96)
			draw_rect(full_rect, base_col, true)

			# Diagonal warning hazard chevrons clipped inside door footprint
			if vertical_gate:
				var sy: float = -hh + 10.0
				while sy < hh - 8.0:
					var y_top: float = maxf(-hh + 2.0, sy - 6.0)
					var y_bot: float = minf(hh - 2.0, sy + 6.0)
					draw_line(Vector2(-hw + 3.0, y_bot), Vector2(hw - 3.0, y_top), stripe_col, 3.0, true)
					sy += 16.0
				# Armored twin-leaf lock seam
				draw_line(Vector2(0.0, -hh + 4.0), Vector2(0.0, hh - 4.0), Color(0.10, 0.04, 0.05, 0.92), 4.0, true)
				draw_line(Vector2(0.0, -hh + 4.0), Vector2(0.0, hh - 4.0), Color(1.0, 0.88, 0.68, 0.92), 1.6, true)
				# Center lock bolt diamond
				draw_colored_polygon(PackedVector2Array([
					Vector2(0.0, -6.0), Vector2(5.0, 0.0), Vector2(0.0, 6.0), Vector2(-5.0, 0.0)
				]), Color(1.0, 0.86, 0.34, 0.95))
			else:
				var sx: float = -hw + 10.0
				while sx < hw - 8.0:
					var x_l: float = maxf(-hw + 2.0, sx - 6.0)
					var x_r: float = minf(hw - 2.0, sx + 6.0)
					draw_line(Vector2(x_l, hh - 3.0), Vector2(x_r, -hh + 3.0), stripe_col, 3.0, true)
					sx += 16.0
				draw_line(Vector2(-hw + 4.0, 0.0), Vector2(hw - 4.0, 0.0), Color(0.10, 0.04, 0.05, 0.92), 4.0, true)
				draw_line(Vector2(-hw + 4.0, 0.0), Vector2(hw - 4.0, 0.0), Color(1.0, 0.88, 0.68, 0.92), 1.6, true)
				draw_colored_polygon(PackedVector2Array([
					Vector2(-6.0, 0.0), Vector2(0.0, -5.0), Vector2(6.0, 0.0), Vector2(0.0, 5.0)
				]), Color(1.0, 0.86, 0.34, 0.95))

			draw_rect(full_rect, frame_col, false, 2.0)

		# Live cycle/latch countdown bar along edge for timed or latched doors
		if progress_ratio > 0.01:
			var bar_col: Color = Color(1.0, 0.80, 0.24, 0.92) if closing_soon else (Color(0.32, 0.96, 0.62, 0.92) if is_open else Color(1.0, 0.42, 0.28, 0.88))
			if vertical_gate:
				var bar_h: float = (size_wh.y - 8.0) * progress_ratio
				draw_rect(Rect2(-hw - 4.5, hh - 4.0 - bar_h, 2.8, bar_h), bar_col, true)
			else:
				var bar_w: float = (size_wh.x - 8.0) * progress_ratio
				draw_rect(Rect2(-hw + 4.0, -hh - 4.5, bar_w, 2.8), bar_col, true)


class SwitchBeaconVisual extends Node2D:
	var radius: float = 54.0
	var is_open: bool = false
	var pulse_phase: float = 0.0

	func configure(p_radius: float) -> void:
		radius = p_radius
		queue_redraw()

	func update_state(p_open: bool, p_tick: int) -> void:
		is_open = p_open
		pulse_phase = 0.5 + 0.5 * sin(float(p_tick) * 0.14)
		queue_redraw()

	func _draw() -> void:
		var main_col: Color = Color(0.30, 0.98, 0.62, 1.0) if is_open else Color(1.0, 0.88, 0.24, 1.0)
		var fill_a: float = 0.16 if is_open else (0.12 + 0.08 * pulse_phase)
		draw_circle(Vector2.ZERO, radius, Color(main_col.r, main_col.g, main_col.b, fill_a))
		draw_arc(Vector2.ZERO, radius, 0.0, TAU, 36, Color(main_col.r, main_col.g, main_col.b, 0.94), 2.2, true)
		draw_arc(Vector2.ZERO, radius * 0.66, 0.0, TAU, 28, Color(main_col.r, main_col.g, main_col.b, 0.36), 1.2, true)
		# 4 cardinal alignment ticks + central activation diamond
		for a_deg in [0.0, 90.0, 180.0, 270.0]:
			var d := Vector2(cos(deg_to_rad(a_deg)), sin(deg_to_rad(a_deg)))
			draw_line(d * (radius - 7.0), d * (radius + 3.0), main_col, 2.0, true)
		var core_r: float = 8.5 if is_open else (7.0 + 2.0 * pulse_phase)
		draw_colored_polygon(PackedVector2Array([
			Vector2(0.0, -core_r), Vector2(core_r, 0.0), Vector2(0.0, core_r), Vector2(-core_r, 0.0)
		]), Color(main_col.r, main_col.g, main_col.b, 0.92))
		draw_circle(Vector2.ZERO, 3.0, Color(0.05, 0.08, 0.12, 0.95))


class TurretZoneVisual extends Node2D:
	var mount_kind: String = ""
	var init_dir_g: Vector2 = Vector2.DOWN
	var cone_half_deg: float = 48.0
	var engage_range: float = 460.0
	var charge_ratio: float = 0.0

	func configure(p_init_dir_g: Vector2, p_mount: String, p_cone_half_deg: float, p_engage_range: float) -> void:
		init_dir_g = p_init_dir_g.normalized() if p_init_dir_g.length_squared() > 1e-6 else Vector2.DOWN
		mount_kind = p_mount
		cone_half_deg = clampf(p_cone_half_deg, 15.0, 85.0)
		engage_range = maxf(60.0, p_engage_range)
		queue_redraw()

	func set_charge(p_charge: float) -> void:
		charge_ratio = clampf(p_charge, 0.0, 1.0)
		queue_redraw()

	func _draw() -> void:
		# Godot Y-down: ceiling shoots downward (+PI/2), floor shoots upward (-PI/2)
		var center_a: float = init_dir_g.angle()
		if mount_kind == "ceiling":
			center_a = PI * 0.5
		elif mount_kind == "floor":
			center_a = -PI * 0.5
		var half_rad: float = deg_to_rad(cone_half_deg)
		var a_start: float = center_a - half_rad
		var a_end: float = center_a + half_rad

		# Very low-alpha translucent engagement sector fill out to full engage_range
		var steps: int = 32
		var poly := PackedVector2Array()
		poly.append(Vector2.ZERO)
		for i in range(steps + 1):
			var a: float = lerpf(a_start, a_end, float(i) / float(steps))
			poly.append(Vector2(cos(a) * engage_range, sin(a) * engage_range))
		var fill_col := Color(1.0, 0.28, 0.22, 0.045 + 0.045 * charge_ratio)
		draw_colored_polygon(poly, fill_col)

		# Subtle mid-range reference arc (0.5 * engage_range)
		var mid_r: float = engage_range * 0.5
		var mid_col := Color(1.0, 0.44, 0.30, 0.14 + 0.10 * charge_ratio)
		_draw_dashed_arc(mid_r, a_start, a_end, mid_col, 1.0, 14.0, 12.0)

		# Crisp dashed outer perimeter arc at engage_range
		var outer_col := Color(1.0, 0.42, 0.28, 0.30 + 0.24 * charge_ratio)
		_draw_dashed_arc(engage_range, a_start, a_end, outer_col, 1.4, 16.0, 10.0)

		# Faint radial boundary lines along +/- cone_half_deg
		var edge_col := Color(1.0, 0.44, 0.30, 0.24 + 0.20 * charge_ratio)
		var edge_l := Vector2(cos(a_start), sin(a_start))
		var edge_r := Vector2(cos(a_end), sin(a_end))
		draw_line(edge_l * 18.0, edge_l * engage_range, edge_col, 1.2, true)
		draw_line(edge_r * 18.0, edge_r * engage_range, edge_col, 1.2, true)

	func _draw_dashed_arc(radius: float, a_start: float, a_end: float, col: Color, width: float, dash_px: float, gap_px: float) -> void:
		var arc_len: float = radius * absf(a_end - a_start)
		if arc_len < 2.0 or radius < 4.0:
			return
		var dash_a: float = dash_px / radius
		var step_a: float = (dash_px + gap_px) / radius
		var a: float = a_start
		while a < a_end:
			var a_seg_end: float = minf(a_end, a + dash_a)
			var sub_steps: int = maxi(2, int(ceil((a_seg_end - a) * radius / 10.0)))
			draw_arc(Vector2.ZERO, radius, a, a_seg_end, sub_steps, col, width, true)
			a += step_a


class TurretEmplacementVisual extends Node2D:
	var aim_dir_g: Vector2 = Vector2.RIGHT
	var mount_kind: String = ""
	var cone_half_deg: float = 81.0
	var engage_range: float = 460.0
	var charge_ratio: float = 0.0

	func configure(p_init_dir_g: Vector2, p_mount: String, p_cone_half_deg: float, p_engage_range: float = 460.0) -> void:
		aim_dir_g = p_init_dir_g.normalized() if p_init_dir_g.length_squared() > 1e-6 else Vector2.RIGHT
		mount_kind = p_mount
		cone_half_deg = clampf(p_cone_half_deg, 15.0, 85.0)
		engage_range = maxf(60.0, p_engage_range)
		queue_redraw()

	func update_turret(p_dir_g: Vector2, p_charge: float) -> void:
		aim_dir_g = p_dir_g.normalized() if p_dir_g.length_squared() > 1e-6 else Vector2.RIGHT
		charge_ratio = clampf(p_charge, 0.0, 1.0)
		queue_redraw()

	func _draw() -> void:
		var dir: Vector2 = aim_dir_g
		var perp := Vector2(-dir.y, dir.x)

		# Laser sightline telegraph (brightens sharply right before firing)
		var sight_len: float = lerpf(78.0, 118.0, charge_ratio)
		var sight_col: Color = Color(1.0, 0.42, 0.28, 0.32).lerp(Color(1.0, 0.90, 0.45, 0.88), charge_ratio)
		draw_line(dir * 24.0, dir * sight_len, sight_col, lerpf(1.2, 2.4, charge_ratio), true)

		# Armored octagonal pedestal mount
		var oct_outer := PackedVector2Array()
		var oct_inner := PackedVector2Array()
		for i in range(8):
			var a: float = (TAU * float(i) / 8.0) + (PI / 8.0)
			oct_outer.append(Vector2(cos(a) * 14.5, sin(a) * 14.5))
			oct_inner.append(Vector2(cos(a) * 11.2, sin(a) * 11.2))
		draw_colored_polygon(oct_outer, Color(0.06, 0.09, 0.14, 0.96))
		draw_colored_polygon(oct_inner, Color(0.24, 0.28, 0.35, 1.0))
		draw_polyline(oct_outer + PackedVector2Array([oct_outer[0]]), Color(0.55, 0.64, 0.76, 0.65), 1.2, true)

		# Rotating turret head shroud & twin rail barrel
		var head_pts := PackedVector2Array([
			-dir * 8.0 + perp * 7.5,
			dir * 10.0 + perp * 6.0,
			dir * 13.0 + perp * 3.5,
			dir * 13.0 - perp * 3.5,
			dir * 10.0 - perp * 6.0,
			-dir * 8.0 - perp * 7.5,
		])
		draw_colored_polygon(head_pts, Color(0.84, 0.28, 0.24, 1.0))
		draw_polyline(head_pts + PackedVector2Array([head_pts[0]]), Color(1.0, 0.78, 0.36, 0.92), 1.3, true)

		# Twin rail barrels + dark muzzle collar
		var rail_col := Color(0.96, 0.80, 0.42, 1.0)
		draw_line(dir * 11.0 + perp * 2.4, dir * 24.0 + perp * 2.0, Color(0.08, 0.06, 0.08, 0.95), 4.0, true)
		draw_line(dir * 11.0 - perp * 2.4, dir * 24.0 - perp * 2.0, Color(0.08, 0.06, 0.08, 0.95), 4.0, true)
		draw_line(dir * 11.0 + perp * 2.4, dir * 24.0 + perp * 2.0, rail_col, 2.0, true)
		draw_line(dir * 11.0 - perp * 2.4, dir * 24.0 - perp * 2.0, rail_col, 2.0, true)

		# Center status core + muzzle charge telegraph glow
		var core_col: Color = Color(1.0, 0.42, 0.28, 0.95).lerp(Color(1.0, 0.96, 0.62, 1.0), charge_ratio)
		draw_circle(Vector2.ZERO, 4.2, Color(0.06, 0.08, 0.12, 0.95))
		draw_circle(Vector2.ZERO, 2.8, core_col)
		if charge_ratio > 0.10:
			var muzzle: Vector2 = dir * 24.5
			draw_circle(muzzle, lerpf(3.0, 7.5, charge_ratio), Color(1.0, 0.56, 0.22, 0.35 * charge_ratio))
			draw_circle(muzzle, lerpf(1.8, 3.8, charge_ratio), Color(1.0, 0.95, 0.72, 0.92 * charge_ratio))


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
	# Ensure the corridor ceiling containment rail stays visible in pre-launch full-level overview.
	var corridor: Dictionary = level_config.get("corridor", {})
	var left_g: float = min_x - 75.0
	var right_g: float = max_x + 75.0
	var top_g: float = -(max_y_aero + 115.0)
	if corridor.has("max_y"):
		top_g = minf(top_g, -(float(corridor["max_y"]) + 42.0))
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
	_build_corridor_bounds()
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
		var door_vis: BlastDoorVisual = entry.get("door_vis", null)
		var st: Dictionary = HazardSim.evaluate_door_at_tick(door_cfg, p_tick, p_door_triggers)
		var is_open: bool = bool(st["is_open"])
		var rem: int = int(st.get("ticks_to_toggle", 0))
		var period_t: int = int(st.get("period_ticks", 0))
		var door_mode: String = str(st.get("mode", "timed"))
		var closing_soon: bool = is_open and door_mode == "timed" and rem > 0 and rem <= 30
		var progress: float = 0.0
		if period_t > 0 and rem > 0:
			var half_span: float = maxf(1.0, float(period_t) * 0.5)
			progress = clampf(float(rem) / half_span, 0.0, 1.0)
		if door_vis != null:
			door_vis.update_state(is_open, closing_soon, progress, p_tick)
		var sw_beacon: SwitchBeaconVisual = entry.get("switch_beacon", null)
		var sw_link: Node2D = entry.get("switch_link", null)
		if sw_beacon != null:
			sw_beacon.update_state(is_open, p_tick)
		if sw_link != null and sw_link.has_method("set_open"):
			sw_link.call("set_open", is_open)

	for t_idx in range(_turret_visuals.size()):
		var t_entry: Dictionary = _turret_visuals[t_idx]
		var turret_vis: TurretEmplacementVisual = t_entry.get("turret_vis", null)
		var dir_aero := Vector2(float(t_entry["init_dir_x"]), float(t_entry["init_dir_y"]))
		if t_idx < p_turret_states.size():
			var st_t: Dictionary = p_turret_states[t_idx]
			dir_aero = Vector2(float(st_t.get("dir_x", dir_aero.x)), float(st_t.get("dir_y", dir_aero.y)))
		if dir_aero.length_squared() > 1e-6:
			dir_aero = dir_aero.normalized()
		var dir_g := Vector2(dir_aero.x, -dir_aero.y)
		# Compute deterministic telegraph charge ratio in the 22 ticks before each shot
		var interval: int = maxi(1, int(t_entry.get("interval_ticks", 90)))
		var delay: int = maxi(0, int(t_entry.get("initial_delay_ticks", 30)))
		var ticks_to_shot: int = 0
		if p_tick < delay:
			ticks_to_shot = delay - p_tick
		else:
			var mod_t: int = (p_tick - delay) % interval
			ticks_to_shot = 0 if mod_t == 0 else (interval - mod_t)
		var telegraph_window: float = minf(22.0, float(interval) * 0.45)
		var charge: float = clampf(1.0 - (float(ticks_to_shot) / maxf(1.0, telegraph_window)), 0.0, 1.0) if float(ticks_to_shot) <= telegraph_window else 0.0
		if turret_vis != null:
			turret_vis.update_turret(dir_g, charge)
		var zone_vis: TurretZoneVisual = t_entry.get("zone_vis", null)
		if zone_vis != null:
			zone_vis.set_charge(charge)

	if _projectile_drawer != null:
		_projectile_drawer.set_projectiles(p_projectiles)


func _build_localized_wind_zone() -> void:
	if str(_config.get("wind_mode", "")) != WindModel.MODE_LOCALIZED:
		return
	var cx: float = float(_config.get("wind_zone_center_x", 0.0))
	var radius: float = float(_config.get("wind_zone_radius", 200.0))
	var corridor: Dictionary = _config.get("corridor", {})
	var top_y_g: float = -float(corridor.get("max_y", 840.0))
	var bot_y_g: float = maxf(TERRAIN_BASE_GODOT_Y, -float(corridor.get("min_y", -120.0)))
	var overlay := WindZoneVisual.new()
	overlay.name = "WindZoneOverlay"
	overlay.z_index = -50
	overlay.configure(cx, radius, top_y_g, bot_y_g)
	add_child(overlay)


func _build_corridor_bounds() -> void:
	var corridor: Dictionary = _config.get("corridor", {})
	if corridor.is_empty():
		return
	var bounds_vis := CorridorBoundsVisual.new()
	bounds_vis.name = "CorridorBoundsOverlay"
	bounds_vis.z_index = -15
	bounds_vis.configure(corridor)
	add_child(bounds_vis)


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
	# Subtle approach lane along outward docking face (-Y in pad local space) for floor/wall/ceiling orientation clarity
	var approach_lane := Polygon2D.new()
	approach_lane.name = "ApproachLane"
	approach_lane.z_index = -1
	approach_lane.color = Color(0.28, 0.94, 0.58, 0.12)
	approach_lane.polygon = PackedVector2Array([
		Vector2(-safe_half, -PAD_THICKNESS * 0.5 - 24.0),
		Vector2(safe_half, -PAD_THICKNESS * 0.5 - 24.0),
		Vector2(safe_half, -PAD_THICKNESS * 0.5),
		Vector2(-safe_half, -PAD_THICKNESS * 0.5),
	])
	pad_body.add_child(approach_lane)

	var approach_chevron := Line2D.new()
	approach_chevron.name = "ApproachChevron"
	approach_chevron.width = 1.8
	approach_chevron.default_color = Color(0.46, 1.0, 0.70, 0.65)
	approach_chevron.add_point(Vector2(-7.0, -PAD_THICKNESS * 0.5 - 16.0))
	approach_chevron.add_point(Vector2(0.0, -PAD_THICKNESS * 0.5 - 9.0))
	approach_chevron.add_point(Vector2(7.0, -PAD_THICKNESS * 0.5 - 16.0))
	pad_body.add_child(approach_chevron)

	var safe_strip := Polygon2D.new()
	safe_strip.color = Color(0.42, 0.96, 0.64, 0.95)
	safe_strip.polygon = PackedVector2Array([
		Vector2(-safe_half, -PAD_THICKNESS * 0.5),
		Vector2(safe_half, -PAD_THICKNESS * 0.5),
		Vector2(safe_half, -PAD_THICKNESS * 0.5 + 3.5),
		Vector2(-safe_half, -PAD_THICKNESS * 0.5 + 3.5),
	])
	pad_body.add_child(safe_strip)

	var pad_outline := Line2D.new()
	pad_outline.width = 1.4
	pad_outline.closed = true
	pad_outline.default_color = Color(0.75, 1.0, 0.85, 0.80)
	pad_outline.points = visual.polygon
	pad_body.add_child(pad_outline)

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

	var lp_outline := Line2D.new()
	lp_outline.width = 1.4
	lp_outline.closed = true
	lp_outline.default_color = Color(0.68, 0.90, 1.0, 0.80)
	lp_outline.points = visual.polygon
	pad_body.add_child(lp_outline)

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

	var obs_kind: String = str(obs.get("gate_kind", "horizontal"))
	var is_vgate: bool = obs_kind == "vertical"
	var panel_vis := ObstaclePanelVisual.new()
	panel_vis.name = "ObstaclePanelVisual"
	panel_vis.configure(ow, oh, is_vgate, obs_kind)
	body.add_child(panel_vis)

	add_child(body)


func _build_gravity_zones() -> void:
	var zones: Array = _config.get("gravity_zones", [])
	for gz in zones:
		var min_x: float = float(gz["min_x"])
		var max_x: float = float(gz["max_x"])
		var min_y_g: float = -float(gz["max_y"])
		var max_y_g: float = -float(gz["min_y"])
		var kind: String = str(gz.get("kind", "sideways"))
		var strength_mag: float = Vector2(float(gz.get("gx", 0.0)), float(gz.get("gy", 0.0))).length()

		var zone_vis := GravityZoneVisual.new()
		zone_vis.name = "GravityZone_" + str(gz.get("id", "gz"))
		zone_vis.z_index = -40
		zone_vis.configure(Rect2(Vector2(min_x, min_y_g), Vector2(max_x - min_x, max_y_g - min_y_g)), kind, strength_mag)
		add_child(zone_vis)


func _build_timed_doors() -> void:
	_door_visuals.clear()
	var doors: Array = _config.get("timed_doors", [])
	for door in doors:
		var cx: float = float(door["center_x"])
		var cy_g: float = -float(door["center_y"])
		var dw: float = float(door["width"])
		var dh: float = float(door["height"])
		var is_switch: bool = str(door.get("mode", "timed")) == "switch"

		var root := Node2D.new()
		root.name = "TimedDoor_" + str(door.get("id", "door"))
		root.position = Vector2(cx, cy_g)
		root.z_index = 2

		var door_vis := BlastDoorVisual.new()
		door_vis.name = "BlastDoorVisual"
		door_vis.configure(dw, dh, is_switch)
		root.add_child(door_vis)

		add_child(root)

		var sw_beacon: SwitchBeaconVisual = null
		var sw_link: SwitchTetherLayer = null
		if is_switch:
			var tx: float = float(door.get("trigger_x", cx))
			var ty_g: float = -float(door.get("trigger_y", float(door["center_y"])))
			var tr: float = maxf(20.0, float(door.get("trigger_radius", 54.0)))
			var sw_root := Node2D.new()
			sw_root.name = "SwitchTrigger_" + str(door.get("id", "door"))
			sw_root.position = Vector2(tx, ty_g)
			sw_root.z_index = 3

			sw_beacon = SwitchBeaconVisual.new()
			sw_beacon.name = "SwitchBeaconVisual"
			sw_beacon.configure(tr)
			sw_root.add_child(sw_beacon)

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
			"door_vis": door_vis,
			"switch_beacon": sw_beacon,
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
		var mount_kind: String = str(turret.get("mount", ""))
		var cone_half_deg: float = float(turret.get("cone_half_deg", 81.0))
		var engage_range: float = float(turret.get("engage_range", 460.0))

		var root := Node2D.new()
		root.name = "Turret_" + str(turret.get("id", "turret"))
		root.position = pos_g
		root.z_index = 5

		var zone_vis := TurretZoneVisual.new()
		zone_vis.name = "TurretZoneVisual"
		zone_vis.z_as_relative = false
		zone_vis.z_index = -10
		zone_vis.configure(dir_g, mount_kind, cone_half_deg, engage_range)
		root.add_child(zone_vis)

		var turret_vis := TurretEmplacementVisual.new()
		turret_vis.name = "TurretEmplacementVisual"
		turret_vis.configure(dir_g, mount_kind, cone_half_deg, engage_range)
		root.add_child(turret_vis)

		add_child(root)
		_turret_visuals.append({
			"root": root,
			"turret_vis": turret_vis,
			"zone_vis": zone_vis,
			"init_dir_x": dir_x_init,
			"init_dir_y": dir_y_init,
			"interval_ticks": int(turret.get("interval_ticks", 90)),
			"initial_delay_ticks": int(turret.get("initial_delay_ticks", 30)),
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
	visual.color = Color(0.16, 0.16, 0.19, 1.0)
	visual.polygon = poly
	body.add_child(visual)

	var ridge_shadow := Line2D.new()
	ridge_shadow.width = 2.0
	ridge_shadow.default_color = Color(0.06, 0.07, 0.10, 0.85)
	for pt in aero_surface:
		ridge_shadow.add_point(SimState.aero_to_godot_pos(pt) + Vector2(0.0, 2.2))
	body.add_child(ridge_shadow)

	var ridge := Line2D.new()
	ridge.width = 2.4
	ridge.default_color = Color(0.72, 0.67, 0.63, 1.0)
	for pt in aero_surface:
		ridge.add_point(SimState.aero_to_godot_pos(pt))
	body.add_child(ridge)

	add_child(body)
