extends RefCounted

const ThrusterCommand = preload("res://core/sim/thruster_command.gd")
const WindModel = preload("res://core/sim/wind_model.gd")
const LevelDefinitions = preload("res://core/sim/level_definitions.gd")
const Scoring = preload("res://core/sim/scoring.gd")
const DslVm = preload("res://core/vm/vm.gd")

const MASS: float = 1000.0
const INERTIA: float = 1000.0
const MAX_THRUST_UP: float = 18000.0
const MAX_THRUST_LAT: float = 4500.0
const MAX_ANG_ACCEL: float = 90.0
const INITIAL_FUEL: float = 100.0

const LANDER_HALF_WIDTH: float = 16.0
const LANDER_HALF_HEIGHT: float = 18.0
const FIXED_HZ: int = 60
const FIXED_DT: float = 1.0 / 60.0
const RAYCAST_MAX_RANGE: float = 2000.0
const LIDAR_MAX_RANGE: float = 1000.0
const CLEARANCE_ANGLE_DEG: float = 35.0


static func godot_to_aero_pos(godot_pos: Vector2) -> Vector2:
	return Vector2(godot_pos.x, -godot_pos.y)


static func aero_to_godot_pos(aero_pos: Vector2) -> Vector2:
	return Vector2(aero_pos.x, -aero_pos.y)


static func godot_to_aero_vel(godot_vel: Vector2) -> Vector2:
	return Vector2(godot_vel.x, -godot_vel.y)


static func aero_to_godot_force(aero_force: Vector2) -> Vector2:
	return Vector2(aero_force.x, -aero_force.y)


static func wrap_angle_deg(deg: float) -> float:
	return Scoring.wrap_angle_deg(deg)


static func godot_rot_to_aero_angle_deg(rot_rad: float) -> float:
	return wrap_angle_deg(rad_to_deg(rot_rad))


static func compute_godot_forces_and_torque(
	effective_cmd: Dictionary,
	godot_rot: float,
	gravity_mag: float,
	wind_aero: Vector2
) -> Dictionary:
	var local_up: Vector2 = Vector2(0.0, -1.0).rotated(godot_rot)
	var local_right: Vector2 = Vector2(1.0, 0.0).rotated(godot_rot)

	var thrust_up_force: Vector2 = local_up * (float(effective_cmd["up"]) * MAX_THRUST_UP)
	var thrust_lat_force: Vector2 = local_right * (
		(float(effective_cmd["right"]) - float(effective_cmd["left"])) * MAX_THRUST_LAT
	)
	var gravity_force: Vector2 = Vector2(0.0, MASS * gravity_mag)
	var wind_force: Vector2 = aero_to_godot_force(wind_aero)

	var total_force: Vector2 = thrust_up_force + thrust_lat_force + gravity_force + wind_force
	var torque: float = (
		(float(effective_cmd["cw"]) - float(effective_cmd["ccw"]))
		* INERTIA
		* deg_to_rad(MAX_ANG_ACCEL)
	)
	return {
		"force": total_force,
		"torque": torque,
	}


static func build_telemetry(
	godot_pos: Vector2,
	godot_vel: Vector2,
	godot_rot: float,
	godot_ang_vel: float,
	fuel: float,
	hull_damage: float,
	wind_aero: Vector2,
	altitude: float,
	clearance_left: float,
	clearance_right: float,
	level: Dictionary,
	tick: int,
	lidar: Dictionary = {}
) -> Dictionary:
	var aero_pos: Vector2 = godot_to_aero_pos(godot_pos)
	var aero_vel: Vector2 = godot_to_aero_vel(godot_vel)
	var angle_deg: float = godot_rot_to_aero_angle_deg(godot_rot)
	var angular_vel_deg: float = rad_to_deg(godot_ang_vel)

	var pad_x: float = float(level["pad_x"])
	var pad_y: float = float(level["pad_y"])
	var dx_to_pad: float = pad_x - aero_pos.x
	var dy_to_pad: float = pad_y - aero_pos.y

	var lidar_vals: Dictionary = lidar if not lidar.is_empty() else sample_axis_lidar_aero(aero_pos, dx_to_pad, level)
	var obs_vals: Dictionary = sample_obstacle_sensor_aero(aero_pos, dx_to_pad, level)
	var vgate_vals: Dictionary = sample_vgate_sensor_aero(aero_pos, level)
	var lidar_down_val: float = clampf(float(lidar_vals.get("lidar_down", lidar_vals["lidar_y"])), 0.0, LIDAR_MAX_RANGE)

	return {
		"pos_x": aero_pos.x,
		"pos_y": aero_pos.y,
		"vx": aero_vel.x,
		"vy": aero_vel.y,
		"angle": angle_deg,
		"angular_vel": angular_vel_deg,
		"fuel": fuel,
		"hull_damage": hull_damage,
		"pad_x": pad_x,
		"pad_y": pad_y,
		"pad_width": float(level["pad_width"]),
		"dx_to_pad": dx_to_pad,
		"dy_to_pad": dy_to_pad,
		"gravity": -float(level["gravity"]),
		"wind_x": wind_aero.x,
		"wind_y": wind_aero.y,
		"altitude": clampf(altitude, 0.0, RAYCAST_MAX_RANGE),
		"clearance_left": clampf(clearance_left, 0.0, RAYCAST_MAX_RANGE),
		"clearance_right": clampf(clearance_right, 0.0, RAYCAST_MAX_RANGE),
		"lidar_x": clampf(float(lidar_vals["lidar_x"]), 0.0, LIDAR_MAX_RANGE),
		"lidar_y": lidar_down_val,
		"lidar_down": lidar_down_val,
		"lidar_left": clampf(float(lidar_vals["lidar_left"]), 0.0, LIDAR_MAX_RANGE),
		"lidar_right": clampf(float(lidar_vals["lidar_right"]), 0.0, LIDAR_MAX_RANGE),
		"lidar_up": clampf(float(lidar_vals["lidar_up"]), 0.0, LIDAR_MAX_RANGE),
		"obstacle_dist": clampf(float(obs_vals["obstacle_dist"]), 0.0, LIDAR_MAX_RANGE),
		"obstacle_gap_dy": float(obs_vals["obstacle_gap_dy"]),
		"obstacle_gap_height": clampf(float(obs_vals["obstacle_gap_height"]), 0.0, LIDAR_MAX_RANGE),
		"obstacle_gap_y": float(obs_vals["obstacle_gap_y"]),
		"vgate_dist": clampf(float(vgate_vals["vgate_dist"]), 0.0, LIDAR_MAX_RANGE),
		"vgate_dx": float(vgate_vals["vgate_dx"]),
		"vgate_width": clampf(float(vgate_vals["vgate_width"]), 0.0, LIDAR_MAX_RANGE),
		"mass": MASS,
		"max_thrust_up": MAX_THRUST_UP,
		"max_thrust_lat": MAX_THRUST_LAT,
		"max_ang_accel": MAX_ANG_ACCEL,
		"safe_vx": float(level["safe_vx"]),
		"safe_vy": float(level["safe_vy"]),
		"safe_angle": float(level["safe_angle"]),
		"dt": FIXED_DT,
		"tick": float(tick),
	}


static func compute_run_hash(summary: Dictionary) -> String:
	var payload: String = "|".join([
		str(summary.get("level_id", "")),
		str(summary.get("seed", 0)),
		str(summary.get("status", "")),
		str(summary.get("tick", 0)),
		str(summary.get("score", 0)),
		"%.6f" % float(summary.get("pos_x", 0.0)),
		"%.6f" % float(summary.get("pos_y", 0.0)),
		"%.6f" % float(summary.get("vx", 0.0)),
		"%.6f" % float(summary.get("vy", 0.0)),
		"%.6f" % float(summary.get("angle", 0.0)),
		"%.6f" % float(summary.get("angular_vel", 0.0)),
		"%.6f" % float(summary.get("fuel", 0.0)),
		"%.6f" % float(summary.get("initial_fuel", INITIAL_FUEL)),
		"%.6f" % float(summary.get("hull_damage", 0.0)),
		str(summary.get("command_count", 0)),
	])
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(payload.to_utf8_buffer())
	return ctx.finish().hex_encode()


static func sample_terrain_height_at(x: float, level: Dictionary) -> float:
	var pad_x: float = float(level["pad_x"])
	var pad_y: float = float(level["pad_y"])
	var half_pad: float = float(level["pad_width"]) * 0.5
	if x >= pad_x - half_pad and x <= pad_x + half_pad:
		return pad_y

	if bool(level.get("starts_on_launch_pad", false)):
		var lp_x: float = float(level["launch_pad_x"])
		var lp_y: float = float(level["launch_pad_y"])
		var lp_half: float = float(level["launch_pad_width"]) * 0.5
		if x >= lp_x - lp_half and x <= lp_x + lp_half:
			return lp_y

	var segments: Array = level.get("terrain_segments", [])
	for seg in segments:
		var poly: PackedVector2Array = seg
		if poly.size() < 2:
			continue
		if x < poly[0].x or x > poly[poly.size() - 1].x:
			continue
		for i in range(poly.size() - 1):
			var a: Vector2 = poly[i]
			var b: Vector2 = poly[i + 1]
			if x >= a.x and x <= b.x:
				var span: float = b.x - a.x
				if absf(span) < 1e-6:
					return a.y
				return lerpf(a.y, b.y, (x - a.x) / span)

	return pad_y


static func check_obstacle_overlap(aero_pos: Vector2, level: Dictionary) -> Dictionary:
	var obstacles: Array = level.get("obstacles", [])
	var l_min_x: float = aero_pos.x - LANDER_HALF_WIDTH
	var l_max_x: float = aero_pos.x + LANDER_HALF_WIDTH
	var l_min_y: float = aero_pos.y - LANDER_HALF_HEIGHT
	var l_max_y: float = aero_pos.y + LANDER_HALF_HEIGHT

	for obs in obstacles:
		var ox: float = float(obs["center_x"])
		var oy: float = float(obs["center_y"])
		var hw: float = float(obs["width"]) * 0.5
		var hh: float = float(obs["height"]) * 0.5
		var o_min_x: float = ox - hw
		var o_max_x: float = ox + hw
		var o_min_y: float = oy - hh
		var o_max_y: float = oy + hh
		if l_max_x > o_min_x and l_min_x < o_max_x and l_max_y > o_min_y and l_min_y < o_max_y:
			return {
				"hit": true,
				"obstacle": obs,
				"pen_x": minf(l_max_x - o_min_x, o_max_x - l_min_x),
				"pen_y": minf(l_max_y - o_min_y, o_max_y - l_min_y),
			}
	return {"hit": false}


static func sample_axis_lidar_aero(
	aero_pos: Vector2,
	dx_to_pad: float,
	level: Dictionary,
	precomputed_center_down: float = -1.0
) -> Dictionary:
	var hw: float = LANDER_HALF_WIDTH
	var hh: float = LANDER_HALF_HEIGHT
	var y_span: float = hh - 2.0
	var x_span: float = hw - 2.0

	var dir_right := Vector2(1.0, 0.0)
	var dir_left := Vector2(-1.0, 0.0)
	var dir_down := Vector2(0.0, -1.0)
	var dir_up := Vector2(0.0, 1.0)

	var d_right: float = minf(
		raycast_terrain_aero(Vector2(aero_pos.x + hw, aero_pos.y), dir_right, level, LIDAR_MAX_RANGE),
		minf(
			raycast_terrain_aero(Vector2(aero_pos.x + hw, aero_pos.y + y_span), dir_right, level, LIDAR_MAX_RANGE),
			raycast_terrain_aero(Vector2(aero_pos.x + hw, aero_pos.y - y_span), dir_right, level, LIDAR_MAX_RANGE)
		)
	)
	var d_left: float = minf(
		raycast_terrain_aero(Vector2(aero_pos.x - hw, aero_pos.y), dir_left, level, LIDAR_MAX_RANGE),
		minf(
			raycast_terrain_aero(Vector2(aero_pos.x - hw, aero_pos.y + y_span), dir_left, level, LIDAR_MAX_RANGE),
			raycast_terrain_aero(Vector2(aero_pos.x - hw, aero_pos.y - y_span), dir_left, level, LIDAR_MAX_RANGE)
		)
	)
	var center_down: float = (
		minf(precomputed_center_down, LIDAR_MAX_RANGE)
		if precomputed_center_down >= 0.0
		else raycast_terrain_aero(Vector2(aero_pos.x, aero_pos.y - hh), dir_down, level, LIDAR_MAX_RANGE)
	)
	var d_down: float = minf(
		center_down,
		minf(
			raycast_terrain_aero(Vector2(aero_pos.x - x_span, aero_pos.y - hh), dir_down, level, LIDAR_MAX_RANGE),
			raycast_terrain_aero(Vector2(aero_pos.x + x_span, aero_pos.y - hh), dir_down, level, LIDAR_MAX_RANGE)
		)
	)
	var d_up: float = minf(
		raycast_terrain_aero(Vector2(aero_pos.x, aero_pos.y + hh), dir_up, level, LIDAR_MAX_RANGE),
		minf(
			raycast_terrain_aero(Vector2(aero_pos.x - x_span, aero_pos.y + hh), dir_up, level, LIDAR_MAX_RANGE),
			raycast_terrain_aero(Vector2(aero_pos.x + x_span, aero_pos.y + hh), dir_up, level, LIDAR_MAX_RANGE)
		)
	)

	var corridor: Dictionary = level.get("corridor", {})
	if corridor.has("max_y"):
		var ceil_dist: float = maxf(0.0, float(corridor["max_y"]) - (aero_pos.y + hh))
		d_up = minf(d_up, ceil_dist)

	var lidar_x_val: float = d_right if dx_to_pad >= 0.0 else d_left
	var d_down_clamped: float = clampf(d_down, 0.0, LIDAR_MAX_RANGE)
	return {
		"lidar_x": clampf(lidar_x_val, 0.0, LIDAR_MAX_RANGE),
		"lidar_y": d_down_clamped,
		"lidar_down": d_down_clamped,
		"lidar_left": clampf(d_left, 0.0, LIDAR_MAX_RANGE),
		"lidar_right": clampf(d_right, 0.0, LIDAR_MAX_RANGE),
		"lidar_up": clampf(d_up, 0.0, LIDAR_MAX_RANGE),
	}


static func sample_obstacle_sensor_aero(aero_pos: Vector2, dx_to_pad: float, level: Dictionary) -> Dictionary:
	var pad_x: float = float(level.get("pad_x", 0.0))
	var pad_y: float = float(level.get("pad_y", 0.0))
	var pad_half: float = float(level.get("pad_width", 120.0)) * 0.5
	var obstacles: Array = level.get("obstacles", [])
	if obstacles.is_empty():
		return {
			"obstacle_dist": LIDAR_MAX_RANGE,
			"obstacle_gap_dy": 0.0,
			"obstacle_gap_height": LIDAR_MAX_RANGE,
			"obstacle_gap_y": pad_y,
		}

	var forward_right: bool = dx_to_pad >= 0.0
	var hw: float = LANDER_HALF_WIDTH
	var clear_margin: float = 12.0

	var nearest_dist: float = LIDAR_MAX_RANGE + 1.0
	var nearest_col_x: float = 0.0
	var found: bool = false

	for obs in obstacles:
		var gkind: String = str(obs.get("gate_kind", "horizontal"))
		if gkind == "vertical" or gkind == "vertical_wall":
			continue
		var cx: float = float(obs["center_x"])
		var ohw: float = float(obs["width"]) * 0.5
		var o_left: float = cx - ohw
		var o_right: float = cx + ohw
		var dist: float = 0.0

		if forward_right:
			if (aero_pos.x - hw) > (o_right + clear_margin):
				continue
			if o_left > (pad_x + pad_half):
				continue
			dist = maxf(0.0, o_left - (aero_pos.x + hw))
		else:
			if (aero_pos.x + hw) < (o_left - clear_margin):
				continue
			if o_right < (pad_x - pad_half):
				continue
			dist = maxf(0.0, (aero_pos.x - hw) - o_right)

		if dist <= LIDAR_MAX_RANGE and dist < nearest_dist:
			nearest_dist = dist
			nearest_col_x = cx
			found = true

	if not found:
		return {
			"obstacle_dist": LIDAR_MAX_RANGE,
			"obstacle_gap_dy": 0.0,
			"obstacle_gap_height": LIDAR_MAX_RANGE,
			"obstacle_gap_y": pad_y,
		}

	# Collect vertical obstacle intervals belonging to the nearest upcoming obstacle column.
	var blocked: Array[Vector2] = []
	for obs in obstacles:
		var gkind: String = str(obs.get("gate_kind", "horizontal"))
		if gkind == "vertical" or gkind == "vertical_wall":
			continue
		var cx: float = float(obs["center_x"])
		if absf(cx - nearest_col_x) <= 24.0:
			var cy: float = float(obs["center_y"])
			var ohh: float = float(obs["height"]) * 0.5
			blocked.append(Vector2(cy - ohh, cy + ohh))
	blocked.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x < b.x)

	var ground_y: float = sample_terrain_height_at(nearest_col_x, level)
	var corridor: Dictionary = level.get("corridor", {})
	var ceiling_y: float = float(corridor.get("max_y", 700.0))

	var best_lo: float = ground_y
	var best_hi: float = ground_y
	var best_h: float = -1.0
	var cursor: float = ground_y
	for seg in blocked:
		if seg.x > cursor:
			var gap_h: float = seg.x - cursor
			if gap_h > best_h:
				best_h = gap_h
				best_lo = cursor
				best_hi = seg.x
		cursor = maxf(cursor, seg.y)
	if ceiling_y > cursor:
		var top_h: float = ceiling_y - cursor
		if top_h > best_h:
			best_h = top_h
			best_lo = cursor
			best_hi = ceiling_y

	if best_h <= 0.0:
		return {
			"obstacle_dist": clampf(nearest_dist, 0.0, LIDAR_MAX_RANGE),
			"obstacle_gap_dy": 0.0,
			"obstacle_gap_height": 0.0,
			"obstacle_gap_y": aero_pos.y,
		}

	var bounded_above: bool = best_hi < (ceiling_y - 1.0)
	var safe_pass_y: float = (best_lo + best_hi) * 0.5 if bounded_above else minf(best_lo + 75.0, (best_lo + best_hi) * 0.5)

	return {
		"obstacle_dist": clampf(nearest_dist, 0.0, LIDAR_MAX_RANGE),
		"obstacle_gap_dy": safe_pass_y - aero_pos.y,
		"obstacle_gap_height": clampf(best_h, 0.0, LIDAR_MAX_RANGE),
		"obstacle_gap_y": safe_pass_y,
	}


static func sample_vgate_sensor_aero(aero_pos: Vector2, level: Dictionary) -> Dictionary:
	var obstacles: Array = level.get("obstacles", [])
	var shelves: Array[Dictionary] = []
	for obs in obstacles:
		if str(obs.get("gate_kind", "")) == "vertical":
			shelves.append(obs)
	if shelves.size() < 2:
		return {
			"vgate_dist": LIDAR_MAX_RANGE,
			"vgate_dx": 0.0,
			"vgate_width": LIDAR_MAX_RANGE,
		}

	shelves.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["center_x"]) < float(b["center_x"]))
	var left_shelf: Dictionary = shelves[0]
	var right_shelf: Dictionary = shelves[1]
	var ap_left: float = float(left_shelf["center_x"]) + float(left_shelf["width"]) * 0.5
	var ap_right: float = float(right_shelf["center_x"]) - float(right_shelf["width"]) * 0.5
	var shelf_cy: float = float(left_shelf["center_y"])
	var shelf_hh: float = float(left_shelf["height"]) * 0.5
	var shelf_bottom: float = shelf_cy - shelf_hh
	var shelf_top: float = shelf_cy + shelf_hh

	# Once the lander's bottom hull clears above the vertical gate shelves (with safety margin), gate is cleared.
	var foot_y: float = aero_pos.y - LANDER_HALF_HEIGHT
	var nose_y: float = aero_pos.y + LANDER_HALF_HEIGHT
	var right_outer: float = float(right_shelf["center_x"]) + float(right_shelf["width"]) * 0.5
	if foot_y > (shelf_top + 16.0) or (aero_pos.x - LANDER_HALF_WIDTH) > (right_outer + 16.0):
		return {
			"vgate_dist": LIDAR_MAX_RANGE,
			"vgate_dx": 0.0,
			"vgate_width": LIDAR_MAX_RANGE,
		}

	var ap_center_x: float = (ap_left + ap_right) * 0.5
	var ap_width: float = maxf(0.0, ap_right - ap_left)
	var v_dist: float = maxf(0.0, shelf_bottom - nose_y)
	return {
		"vgate_dist": clampf(v_dist, 0.0, LIDAR_MAX_RANGE),
		"vgate_dx": ap_center_x - aero_pos.x,
		"vgate_width": clampf(ap_width, 0.0, LIDAR_MAX_RANGE),
	}


static func raycast_terrain_aero(
	origin_aero: Vector2,
	dir_aero: Vector2,
	level: Dictionary,
	max_range: float = RAYCAST_MAX_RANGE
) -> float:
	var best_dist: float = max_range
	var pad_x: float = float(level["pad_x"])
	var pad_y: float = float(level["pad_y"])
	var half_pad: float = float(level["pad_width"]) * 0.5

	var pad_hit: float = _ray_segment_dist(
		origin_aero,
		dir_aero,
		Vector2(pad_x - half_pad, pad_y),
		Vector2(pad_x + half_pad, pad_y)
	)
	if pad_hit >= 0.0 and pad_hit < best_dist:
		best_dist = pad_hit

	if bool(level.get("starts_on_launch_pad", false)):
		var lp_x: float = float(level["launch_pad_x"])
		var lp_y: float = float(level["launch_pad_y"])
		var lp_half: float = float(level["launch_pad_width"]) * 0.5
		var lp_hit: float = _ray_segment_dist(
			origin_aero,
			dir_aero,
			Vector2(lp_x - lp_half, lp_y),
			Vector2(lp_x + lp_half, lp_y)
		)
		if lp_hit >= 0.0 and lp_hit < best_dist:
			best_dist = lp_hit

	var ray_min_x: float = origin_aero.x
	var ray_max_x: float = origin_aero.x
	if dir_aero.x > 1e-9:
		ray_max_x = origin_aero.x + dir_aero.x * best_dist
	elif dir_aero.x < -1e-9:
		ray_min_x = origin_aero.x + dir_aero.x * best_dist

	var segments: Array = level.get("terrain_segments", [])
	for seg in segments:
		var poly: PackedVector2Array = seg
		var n_pts: int = poly.size()
		if n_pts < 2:
			continue
		if poly[n_pts - 1].x < ray_min_x - 1e-6 or poly[0].x > ray_max_x + 1e-6:
			continue
		for i in range(n_pts - 1):
			var a: Vector2 = poly[i]
			var b: Vector2 = poly[i + 1]
			if b.x < ray_min_x - 1e-6:
				continue
			if a.x > ray_max_x + 1e-6:
				break
			var d: float = _ray_segment_dist(origin_aero, dir_aero, a, b)
			if d >= 0.0 and d < best_dist:
				best_dist = d
				if dir_aero.x > 1e-9:
					ray_max_x = origin_aero.x + dir_aero.x * best_dist
				elif dir_aero.x < -1e-9:
					ray_min_x = origin_aero.x + dir_aero.x * best_dist

	var obstacles: Array = level.get("obstacles", [])
	for obs in obstacles:
		var ox: float = float(obs["center_x"])
		var oy: float = float(obs["center_y"])
		var hw: float = float(obs["width"]) * 0.5
		var hh: float = float(obs["height"]) * 0.5
		if ox + hw < ray_min_x - 1e-6 or ox - hw > ray_max_x + 1e-6:
			continue
		var d_obs: float = _ray_aabb_dist(origin_aero, dir_aero, ox - hw, oy - hh, ox + hw, oy + hh)
		if d_obs >= 0.0 and d_obs < best_dist:
			best_dist = d_obs
			if dir_aero.x > 1e-9:
				ray_max_x = origin_aero.x + dir_aero.x * best_dist
			elif dir_aero.x < -1e-9:
				ray_min_x = origin_aero.x + dir_aero.x * best_dist

	return best_dist


static func _ray_segment_dist(origin: Vector2, dir: Vector2, a: Vector2, b: Vector2) -> float:
	var v1: Vector2 = origin - a
	var v2: Vector2 = b - a
	var v3: Vector2 = Vector2(-dir.y, dir.x)
	var denom: float = v2.dot(v3)
	if absf(denom) < 1e-9:
		return -1.0
	var t1: float = (v2.x * v1.y - v2.y * v1.x) / denom
	var t2: float = v1.dot(v3) / denom
	if t1 >= 0.0 and t2 >= 0.0 and t2 <= 1.0:
		return t1
	return -1.0


static func _ray_aabb_dist(
	origin: Vector2,
	dir: Vector2,
	min_x: float,
	min_y: float,
	max_x: float,
	max_y: float
) -> float:
	var tmin: float = 0.0
	var tmax: float = RAYCAST_MAX_RANGE
	if absf(dir.x) < 1e-9:
		if origin.x < min_x or origin.x > max_x:
			return -1.0
	else:
		var inv_x: float = 1.0 / dir.x
		var tx1: float = (min_x - origin.x) * inv_x
		var tx2: float = (max_x - origin.x) * inv_x
		tmin = maxf(tmin, minf(tx1, tx2))
		tmax = minf(tmax, maxf(tx1, tx2))

	if absf(dir.y) < 1e-9:
		if origin.y < min_y or origin.y > max_y:
			return -1.0
	else:
		var inv_y: float = 1.0 / dir.y
		var ty1: float = (min_y - origin.y) * inv_y
		var ty2: float = (max_y - origin.y) * inv_y
		tmin = maxf(tmin, minf(ty1, ty2))
		tmax = minf(tmax, maxf(ty1, ty2))

	if tmax >= tmin and tmin >= 0.0:
		return tmin
	return -1.0


# Deterministic headless simulator executing the exact core rules at 60 Hz.
var level: Dictionary = {}
var seed_value: int = 0
var mode: String = "manual"
var script_source: String = ""
var wind_model = WindModel.new()
var recorder = ThrusterCommand.Recorder.new()
var vm = DslVm.new()

var godot_pos: Vector2 = Vector2.ZERO
var godot_vel: Vector2 = Vector2.ZERO
var godot_rot: float = 0.0
var godot_ang_vel: float = 0.0
var initial_fuel: float = INITIAL_FUEL
var fuel: float = INITIAL_FUEL
var hull_damage: float = 0.0
var tick: int = 0
var status: String = Scoring.STATUS_RUNNING
var liftoff_state: String = Scoring.LIFTOFF_NOT_REQUIRED
var score: int = 0
var last_off_pad_hit_tick: int = -1000
var last_telemetry: Dictionary = {}


func start(level_id: String, p_seed: int = -1, p_script_source: String = "") -> Dictionary:
	var canonical_id: String = LevelDefinitions.resolve_level_id(level_id)
	if canonical_id.is_empty():
		return {"ok": false, "error": "Unknown level_id '%s'." % level_id}
	seed_value = LevelDefinitions.get_default_seed(canonical_id) if p_seed < 0 else p_seed
	level = LevelDefinitions.get_level(canonical_id, seed_value)
	mode = "autopilot" if not p_script_source.is_empty() else "manual"
	script_source = p_script_source

	wind_model.configure(str(level["wind_mode"]), seed_value, canonical_id, level)
	recorder.start(canonical_id, seed_value, mode, script_source)

	godot_pos = aero_to_godot_pos(level["spawn_pos"])
	var spawn_vel_aero: Vector2 = level["spawn_vel"]
	godot_vel = Vector2(spawn_vel_aero.x, -spawn_vel_aero.y)
	godot_rot = deg_to_rad(float(level["spawn_angle_deg"]))
	godot_ang_vel = 0.0
	initial_fuel = float(level.get("initial_fuel", INITIAL_FUEL))
	fuel = initial_fuel
	hull_damage = 0.0
	tick = 0
	status = Scoring.STATUS_RUNNING
	liftoff_state = Scoring.initial_liftoff_state(level)
	score = 0
	last_off_pad_hit_tick = -1000

	if not script_source.is_empty():
		var compile_res: Dictionary = vm.load_source(script_source)
		if not compile_res["ok"]:
			return {"ok": false, "errors": compile_res["errors"]}
	else:
		vm.reset()

	return {"ok": true}


func step_with_script() -> String:
	if status != Scoring.STATUS_RUNNING:
		return status
	var aero_pos_pre: Vector2 = godot_to_aero_pos(godot_pos)
	var oob_pre: Dictionary = Scoring.check_corridor_or_timeout(aero_pos_pre.x, aero_pos_pre.y, tick, level)
	if oob_pre["aborted"]:
		status = str(oob_pre["status"])
		score = 0
		return status
	var tel: Dictionary = _sample_telemetry()
	var vm_res: Dictionary = vm.execute_tick(tel, tick)
	var cmd: Dictionary = vm_res["thrust"]
	return _step_with_telemetry(cmd, tel)


func step_with_command(raw_cmd: Dictionary) -> String:
	if status != Scoring.STATUS_RUNNING:
		return status
	var tel: Dictionary = _sample_telemetry()
	return _step_with_telemetry(raw_cmd, tel)


func _step_with_telemetry(raw_cmd: Dictionary, tel: Dictionary) -> String:
	var aero_pos_pre: Vector2 = godot_to_aero_pos(godot_pos)
	var oob_check: Dictionary = Scoring.check_corridor_or_timeout(aero_pos_pre.x, aero_pos_pre.y, tick, level)
	if oob_check["aborted"]:
		status = oob_check["status"]
		score = 0
		return status

	last_telemetry = tel
	var cmd: Dictionary = ThrusterCommand.from_dict(raw_cmd)
	recorder.record(tick, cmd)

	var burn_res: Dictionary = ThrusterCommand.apply_fuel_burn(cmd, fuel, FIXED_DT)
	fuel = float(burn_res["fuel_remaining"])
	var effective_cmd: Dictionary = burn_res["effective"]

	var wind_aero: Vector2 = Vector2(float(tel["wind_x"]), float(tel["wind_y"]))
	var dyn: Dictionary = compute_godot_forces_and_torque(
		effective_cmd,
		godot_rot,
		float(level["gravity"]),
		wind_aero
	)

	var accel: Vector2 = dyn["force"] / MASS
	var ang_accel: float = float(dyn["torque"]) / INERTIA

	# Symplectic Euler fixed step matching Godot 2D rigid body integration.
	godot_vel += accel * FIXED_DT
	godot_pos += godot_vel * FIXED_DT
	godot_ang_vel += ang_accel * FIXED_DT
	godot_rot += godot_ang_vel * FIXED_DT

	var aero_pos: Vector2 = godot_to_aero_pos(godot_pos)
	var aero_vel: Vector2 = godot_to_aero_vel(godot_vel)
	var angle_deg: float = godot_rot_to_aero_angle_deg(godot_rot)

	# Explicitly track liftoff clearance for launch-pad starts (Level 3).
	liftoff_state = Scoring.update_liftoff_state(
		liftoff_state,
		aero_pos,
		level,
		LANDER_HALF_WIDTH,
		LANDER_HALF_HEIGHT
	)

	# Obstacle collision check (always active, even prior to full liftoff clearance).
	var obs_hit: Dictionary = check_obstacle_overlap(aero_pos, level)
	if obs_hit["hit"]:
		var obs: Dictionary = obs_hit["obstacle"]
		var impact_speed: float = aero_vel.length()
		var hit_res: Dictionary = Scoring.evaluate_off_pad_contact(
			impact_speed,
			hull_damage,
			tick,
			last_off_pad_hit_tick
		)
		hull_damage = float(hit_res["hull_damage"])
		last_off_pad_hit_tick = int(hit_res["last_hit_tick"])
		if hit_res["status"] == Scoring.STATUS_DESTROYED:
			status = Scoring.STATUS_DESTROYED
			score = 0
			godot_vel = Vector2.ZERO
			godot_ang_vel = 0.0
			return status
		# Push lander out along minimum penetration axis and bounce (never ejecting underground).
		var push_horizontal: bool = float(obs_hit["pen_x"]) <= float(obs_hit["pen_y"])
		var sign_y: float = 1.0 if aero_pos.y >= float(obs["center_y"]) else -1.0
		var candidate_aero_y: float = float(obs["center_y"]) + sign_y * (float(obs["height"]) * 0.5 + LANDER_HALF_HEIGHT)
		if not push_horizontal and sign_y < 0.0:
			var ground_y: float = sample_terrain_height_at(aero_pos.x, level)
			if (candidate_aero_y - LANDER_HALF_HEIGHT) < ground_y:
				push_horizontal = true

		if push_horizontal:
			var sign_x: float = -1.0 if aero_pos.x < float(obs["center_x"]) else 1.0
			godot_pos.x = float(obs["center_x"]) + sign_x * (float(obs["width"]) * 0.5 + LANDER_HALF_WIDTH)
			godot_vel.x = sign_x * absf(godot_vel.x) * 0.35
		else:
			godot_pos.y = -candidate_aero_y
			godot_vel.y = -sign_y * absf(godot_vel.y) * 0.35
		tick += 1
		return _apply_post_step_corridor_or_timeout()

	# Terrain / pad / launch-pad surface contact check at lander foot elevation.
	var surface_y: float = sample_terrain_height_at(aero_pos.x, level)
	var foot_y: float = aero_pos.y - LANDER_HALF_HEIGHT

	if foot_y <= surface_y:
		var on_launch_pad_surface: bool = false
		if bool(level.get("starts_on_launch_pad", false)):
			var lp_x: float = float(level["launch_pad_x"])
			var lp_half: float = float(level["launch_pad_width"]) * 0.5
			on_launch_pad_surface = absf(aero_pos.x - lp_x) <= (lp_half + LANDER_HALF_WIDTH)

		# Liftoff safeguard: suppress false LANDED or off-pad impact faults on launch pad before liftoff.
		if liftoff_state == Scoring.LIFTOFF_ON_LAUNCH_PAD and on_launch_pad_surface:
			godot_pos.y = -(surface_y + LANDER_HALF_HEIGHT)
			if godot_vel.y > 0.0:
				godot_vel.y = 0.0
			godot_vel.x *= 0.85
			godot_ang_vel *= 0.5
			tick += 1
			return _apply_post_step_corridor_or_timeout()

		var pad_x: float = float(level["pad_x"])
		var half_pad: float = float(level["pad_width"]) * 0.5
		var touches_pad: bool = absf(aero_pos.x - pad_x) <= (half_pad + LANDER_HALF_WIDTH)
		var inside_footprint: bool = Scoring.is_inside_pad_footprint(
			aero_pos.x,
			pad_x,
			float(level["pad_width"]),
			LANDER_HALF_WIDTH
		)

		godot_pos.y = -(surface_y + LANDER_HALF_HEIGHT)
		if touches_pad and inside_footprint and Scoring.is_touchdown_allowed(liftoff_state):
			var td: Dictionary = Scoring.evaluate_pad_touchdown(
				aero_pos.x,
				aero_vel.x,
				aero_vel.y,
				angle_deg,
				fuel,
				initial_fuel,
				hull_damage,
				tick,
				level,
				LANDER_HALF_WIDTH
			)
			hull_damage = float(td["hull_damage"])
			status = str(td["status"])
			score = int(td["score"])
			godot_vel = Vector2.ZERO
			godot_ang_vel = 0.0
			return status
		else:
			var impact_speed: float = aero_vel.length()
			var hit: Dictionary = Scoring.evaluate_off_pad_contact(
				impact_speed,
				hull_damage,
				tick,
				last_off_pad_hit_tick
			)
			hull_damage = float(hit["hull_damage"])
			last_off_pad_hit_tick = int(hit["last_hit_tick"])
			if hit["status"] == Scoring.STATUS_DESTROYED:
				status = Scoring.STATUS_DESTROYED
				score = 0
				godot_vel = Vector2.ZERO
				godot_ang_vel = 0.0
				return status
			# Elastic bounce damped slightly on off-pad impact
			godot_vel.y = -absf(godot_vel.y) * 0.35
			godot_vel.x *= 0.8

	tick += 1
	return _apply_post_step_corridor_or_timeout()


func _apply_post_step_corridor_or_timeout() -> String:
	var aero_pos_post: Vector2 = godot_to_aero_pos(godot_pos)
	var post_check: Dictionary = Scoring.check_corridor_or_timeout(aero_pos_post.x, aero_pos_post.y, tick, level)
	if post_check["aborted"]:
		status = str(post_check["status"])
		score = 0
	return status


func _sample_telemetry() -> Dictionary:
	var aero_pos: Vector2 = godot_to_aero_pos(godot_pos)
	var origin_foot: Vector2 = Vector2(aero_pos.x, aero_pos.y - LANDER_HALF_HEIGHT)
	var down_dir: Vector2 = Vector2(0.0, -1.0)
	var left_dir: Vector2 = Vector2(-sin(deg_to_rad(CLEARANCE_ANGLE_DEG)), -cos(deg_to_rad(CLEARANCE_ANGLE_DEG)))
	var right_dir: Vector2 = Vector2(sin(deg_to_rad(CLEARANCE_ANGLE_DEG)), -cos(deg_to_rad(CLEARANCE_ANGLE_DEG)))

	var alt: float = raycast_terrain_aero(origin_foot, down_dir, level)
	var clr_l: float = raycast_terrain_aero(aero_pos, left_dir, level)
	var clr_r: float = raycast_terrain_aero(aero_pos, right_dir, level)
	var lidar: Dictionary = sample_axis_lidar_aero(aero_pos, float(level["pad_x"]) - aero_pos.x, level, alt)
	var wind_aero: Vector2 = wind_model.sample_wind(alt, float(tick) * FIXED_DT, aero_pos.x)

	return build_telemetry(
		godot_pos,
		godot_vel,
		godot_rot,
		godot_ang_vel,
		fuel,
		hull_damage,
		wind_aero,
		alt,
		clr_l,
		clr_r,
		level,
		tick,
		lidar
	)


func get_summary() -> Dictionary:
	var aero_pos: Vector2 = godot_to_aero_pos(godot_pos)
	var aero_vel: Vector2 = godot_to_aero_vel(godot_vel)
	var summary: Dictionary = {
		"level_id": str(level.get("level_id", "")),
		"seed": seed_value,
		"mode": mode,
		"status": status,
		"liftoff_state": liftoff_state,
		"wind_zone": str(level.get("wind_zone", "")),
		"tick": tick,
		"score": score,
		"pos_x": aero_pos.x,
		"pos_y": aero_pos.y,
		"vx": aero_vel.x,
		"vy": aero_vel.y,
		"angle": godot_rot_to_aero_angle_deg(godot_rot),
		"angular_vel": rad_to_deg(godot_ang_vel),
		"initial_fuel": initial_fuel,
		"fuel": fuel,
		"fuel_remaining": fuel,
		"hull_damage": hull_damage,
		"command_count": recorder.input_log.size(),
	}
	var run_hash: String = compute_run_hash(summary)
	summary["hash"] = run_hash
	summary["run_hash"] = run_hash
	return summary


func build_verification_record() -> Dictionary:
	var summary: Dictionary = get_summary()
	var replay: Dictionary = recorder.export_replay()
	return {
		"level_id": str(summary["level_id"]),
		"seed": int(summary["seed"]),
		"mode": str(summary["mode"]),
		"script": str(replay["script"]),
		"input_log": replay["input_log"],
		"status": str(summary["status"]),
		"score": int(summary["score"]),
		"tick": int(summary["tick"]),
		"initial_fuel": float(summary["initial_fuel"]),
		"fuel_remaining": float(summary["fuel_remaining"]),
		"hull_damage": float(summary["hull_damage"]),
		"run_hash": str(summary["run_hash"]),
	}
