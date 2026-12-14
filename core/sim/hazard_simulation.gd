extends RefCounted

# Deterministic tick-driven hazard mechanics and directional pad helpers.
# Pure GDScript with zero scene-tree or unseeded RNG dependencies.

const Scoring = preload("res://core/sim/scoring.gd")

const MAX_SENSOR_RANGE: float = 1000.0
const MAX_THREAT_TTI: float = 99.0


static func get_pad_angle_deg(level: Dictionary) -> float:
	var raw: float = float(level.get("pad_angle_deg", 0.0))
	var snapped_deg: float = fposmod(roundf(raw / 90.0) * 90.0, 360.0)
	if is_equal_approx(snapped_deg, 360.0):
		return 0.0
	return snapped_deg


static func get_pad_normal(pad_angle_deg: float) -> Vector2:
	var snapped_deg: int = int(roundf(fposmod(pad_angle_deg, 360.0)))
	match snapped_deg:
		0, 360:
			return Vector2(0.0, 1.0)
		90:
			return Vector2(1.0, 0.0)
		180:
			return Vector2(0.0, -1.0)
		270:
			return Vector2(-1.0, 0.0)
		_:
			var rad: float = deg_to_rad(pad_angle_deg)
			return Vector2(sin(rad), cos(rad)).normalized()


static func get_pad_tangent(pad_angle_deg: float) -> Vector2:
	var snapped_deg: int = int(roundf(fposmod(pad_angle_deg, 360.0)))
	match snapped_deg:
		0, 360:
			return Vector2(1.0, 0.0)
		90:
			return Vector2(0.0, -1.0)
		180:
			return Vector2(-1.0, 0.0)
		270:
			return Vector2(0.0, 1.0)
		_:
			var rad: float = deg_to_rad(pad_angle_deg)
			return Vector2(cos(rad), -sin(rad)).normalized()


static func get_pad_segment(level: Dictionary) -> Array[Vector2]:
	var center := Vector2(float(level.get("pad_x", 0.0)), float(level.get("pad_y", 0.0)))
	var half_w: float = float(level.get("pad_width", 120.0)) * 0.5
	var tangent: Vector2 = get_pad_tangent(get_pad_angle_deg(level))
	return [center - tangent * half_w, center + tangent * half_w]


static func wrap_half_open_angle_deg(deg: float) -> float:
	var wrapped: float = Scoring.wrap_angle_deg(deg)
	if is_equal_approx(wrapped, -180.0):
		return 180.0
	return wrapped


static func sample_pad_vector_sensor(level: Dictionary) -> Dictionary:
	var pad_angle: float = get_pad_angle_deg(level)
	var normal: Vector2 = get_pad_normal(pad_angle)
	return {
		"pad_nx": normal.x,
		"pad_ny": normal.y,
		"pad_angle": wrap_half_open_angle_deg(pad_angle),
	}


static func evaluate_directional_pad_contact(
	aero_pos: Vector2,
	aero_vel: Vector2,
	angle_deg: float,
	fuel: float,
	initial_fuel: float,
	hull_damage: float,
	tick: int,
	last_hit_tick: int,
	liftoff_state: String,
	level: Dictionary,
	lander_half_w: float,
	lander_half_h: float
) -> Dictionary:
	var pad_angle: float = get_pad_angle_deg(level)
	if is_equal_approx(pad_angle, 0.0):
		return {"contact": false}

	var pad_center := Vector2(float(level["pad_x"]), float(level["pad_y"]))
	var pad_width: float = float(level["pad_width"])
	var pad_half: float = pad_width * 0.5
	var normal: Vector2 = get_pad_normal(pad_angle)
	var tangent: Vector2 = get_pad_tangent(pad_angle)

	var rel: Vector2 = aero_pos - pad_center
	var n_dist: float = rel.dot(normal)
	var t_off: float = rel.dot(tangent)

	var contact_depth: float = lander_half_h
	var max_back_pen: float = lander_half_h + 24.0
	if n_dist > contact_depth or n_dist < -max_back_pen:
		return {"contact": false}
	if absf(t_off) > (pad_half + lander_half_w):
		return {"contact": false}

	var inside_footprint: bool = absf(t_off) <= maxf(0.0, pad_half - lander_half_w)
	var front_side: bool = n_dist >= -8.0

	if inside_footprint and front_side and Scoring.is_touchdown_allowed(liftoff_state):
		var v_tangent: float = aero_vel.dot(tangent)
		var v_normal: float = aero_vel.dot(normal)
		var rel_angle: float = wrap_half_open_angle_deg(angle_deg - pad_angle)
		var td_damage: float = Scoring.compute_touchdown_damage(
			v_tangent,
			v_normal,
			rel_angle,
			float(level["safe_vx"]),
			float(level["safe_vy"]),
			float(level["safe_angle"])
		)
		var total_damage: float = hull_damage + td_damage
		var snapped_pos: Vector2 = pad_center + normal * contact_depth + tangent * t_off
		if total_damage >= Scoring.DESTROY_DAMAGE_THRESHOLD:
			return {
				"contact": true,
				"terminal": true,
				"status": Scoring.STATUS_DESTROYED,
				"hull_damage": total_damage,
				"score": 0,
				"aero_pos": snapped_pos,
				"aero_vel": Vector2.ZERO,
				"last_hit_tick": last_hit_tick,
				"touchdown_v_tangent": v_tangent,
				"touchdown_v_normal": v_normal,
				"touchdown_rel_angle": rel_angle,
				"pad_tangent_offset": t_off,
			}

		var score: int = Scoring.compute_composite_score(
			t_off,
			pad_width,
			fuel,
			initial_fuel,
			tick,
			total_damage,
			Scoring.get_time_bonus_horizon(level)
		)
		return {
			"contact": true,
			"terminal": true,
			"status": Scoring.STATUS_LANDED,
			"hull_damage": total_damage,
			"score": score,
			"aero_pos": snapped_pos,
			"aero_vel": Vector2.ZERO,
			"last_hit_tick": last_hit_tick,
			"touchdown_v_tangent": v_tangent,
			"touchdown_v_normal": v_normal,
			"touchdown_rel_angle": rel_angle,
			"pad_tangent_offset": t_off,
		}

	# Edge straddle or back-side impact -> off-pad collision and bounce away from pad surface
	var impact_speed: float = aero_vel.length()
	var hit: Dictionary = Scoring.evaluate_off_pad_contact(impact_speed, hull_damage, tick, last_hit_tick)
	var push_sign: float = 1.0 if n_dist >= 0.0 else -1.0
	var pushed_pos: Vector2 = pad_center + normal * (push_sign * contact_depth) + tangent * t_off
	if hit["status"] == Scoring.STATUS_DESTROYED:
		return {
			"contact": true,
			"terminal": true,
			"status": Scoring.STATUS_DESTROYED,
			"hull_damage": float(hit["hull_damage"]),
			"score": 0,
			"aero_pos": pushed_pos,
			"aero_vel": Vector2.ZERO,
			"last_hit_tick": int(hit["last_hit_tick"]),
		}

	var v_n: float = aero_vel.dot(normal)
	var v_t: float = aero_vel.dot(tangent)
	var bounced_vel: Vector2 = normal * (push_sign * absf(v_n) * 0.35) + tangent * (v_t * 0.8)
	return {
		"contact": true,
		"terminal": false,
		"status": Scoring.STATUS_RUNNING,
		"hull_damage": float(hit["hull_damage"]),
		"score": 0,
		"aero_pos": pushed_pos,
		"aero_vel": bounced_vel,
		"last_hit_tick": int(hit["last_hit_tick"]),
	}


static func sample_gravity_components(aero_pos: Vector2, level: Dictionary) -> Dictionary:
	var eff_x: float = 0.0
	var eff_y: float = -float(level.get("gravity", 3.72))
	var zones: Array = level.get("gravity_zones", [])
	for z in zones:
		var min_x: float = float(z["min_x"])
		var max_x: float = float(z["max_x"])
		var min_y: float = float(z["min_y"])
		var max_y: float = float(z["max_y"])
		if aero_pos.x >= min_x and aero_pos.x <= max_x and aero_pos.y >= min_y and aero_pos.y <= max_y:
			eff_x += float(z.get("gx", 0.0))
			eff_y += float(z.get("gy", 0.0))
	return {"gx": eff_x, "gy": eff_y}


static func sample_gravity_aero(aero_pos: Vector2, level: Dictionary) -> Vector2:
	var comp: Dictionary = sample_gravity_components(aero_pos, level)
	return Vector2(float(comp["gx"]), float(comp["gy"]))


static func update_door_triggers(
	trigger_ticks: Dictionary,
	level: Dictionary,
	aero_pos: Vector2,
	tick: int,
	lander_half_w: float,
	lander_half_h: float
) -> void:
	var doors: Array = level.get("timed_doors", [])
	for door in doors:
		if str(door.get("mode", "timed")) != "switch":
			continue
		var door_id: String = str(door.get("id", "timed_door"))
		var latch_ticks: int = int(door.get("latch_ticks", 0))
		if trigger_ticks.has(door_id):
			var prev_tick: int = int(trigger_ticks[door_id])
			if latch_ticks <= 0 or (tick - prev_tick) < latch_ticks:
				continue
		var tx: float = float(door.get("trigger_x", door.get("center_x", 0.0)))
		var ty: float = float(door.get("trigger_y", door.get("center_y", 0.0)))
		var tr: float = maxf(20.0, float(door.get("trigger_radius", 54.0)))
		var near_x: float = clampf(tx, aero_pos.x - lander_half_w, aero_pos.x + lander_half_w)
		var near_y: float = clampf(ty, aero_pos.y - lander_half_h, aero_pos.y + lander_half_h)
		var dx: float = tx - near_x
		var dy: float = ty - near_y
		if (dx * dx + dy * dy) <= (tr * tr):
			trigger_ticks[door_id] = tick


static func evaluate_door_at_tick(door: Dictionary, tick: int, trigger_ticks: Dictionary = {}) -> Dictionary:
	var door_mode: String = str(door.get("mode", "timed"))
	if door_mode == "switch":
		var door_id: String = str(door.get("id", "timed_door"))
		var triggered_tick: int = int(trigger_ticks.get(door_id, -1))
		var latch_ticks: int = int(door.get("latch_ticks", 0))
		var switch_open: bool = false
		var switch_rem: int = 0
		var switch_phase: float = 0.0
		if triggered_tick >= 0 and tick >= triggered_tick:
			if latch_ticks <= 0:
				switch_open = true
				switch_rem = 0
				switch_phase = 1.0
			else:
				var elapsed: int = tick - triggered_tick
				if elapsed < latch_ticks:
					switch_open = true
					switch_rem = latch_ticks - elapsed
					switch_phase = float(elapsed) / float(latch_ticks)
		return {
			"is_open": switch_open,
			"phase": switch_phase,
			"ticks_to_toggle": switch_rem,
			"cycle_pos": 0,
			"period_ticks": latch_ticks if latch_ticks > 0 else 0,
			"mode": "switch",
			"triggered": triggered_tick >= 0,
		}

	var period: int = maxi(2, int(door.get("period_ticks", 240)))
	var open_start: int = posmod(int(door.get("open_start_tick", 0)), period)
	var open_dur: int = clampi(int(door.get("open_duration_ticks", floori(float(period) * 0.5))), 1, period - 1)
	var phase_off: int = int(door.get("phase_offset_ticks", 0))

	var cycle_pos: int = posmod(tick + phase_off, period)
	var open_end: int = open_start + open_dur
	var is_open: bool = false
	var ticks_to_toggle: int = 1

	if open_end <= period:
		if cycle_pos >= open_start and cycle_pos < open_end:
			is_open = true
			ticks_to_toggle = open_end - cycle_pos
		else:
			is_open = false
			if cycle_pos < open_start:
				ticks_to_toggle = open_start - cycle_pos
			else:
				ticks_to_toggle = (period - cycle_pos) + open_start
	else:
		var wrap_end: int = open_end - period
		if cycle_pos >= open_start:
			is_open = true
			ticks_to_toggle = (period - cycle_pos) + wrap_end
		elif cycle_pos < wrap_end:
			is_open = true
			ticks_to_toggle = wrap_end - cycle_pos
		else:
			is_open = false
			ticks_to_toggle = open_start - cycle_pos

	return {
		"is_open": is_open,
		"phase": float(cycle_pos) / float(period),
		"ticks_to_toggle": maxi(1, ticks_to_toggle),
		"cycle_pos": cycle_pos,
		"period_ticks": period,
		"mode": "timed",
		"triggered": false,
	}


static func get_closed_door_obstacles(
	level: Dictionary,
	tick: int,
	trigger_ticks: Dictionary = {}
) -> Array[Dictionary]:
	var doors: Array = level.get("timed_doors", [])
	var closed: Array[Dictionary] = []
	for door in doors:
		var st: Dictionary = evaluate_door_at_tick(door, tick, trigger_ticks)
		if not bool(st["is_open"]):
			closed.append({
				"id": str(door.get("id", "timed_door")),
				"gate_kind": "timed_door",
				"center_x": float(door["center_x"]),
				"center_y": float(door["center_y"]),
				"width": float(door["width"]),
				"height": float(door["height"]),
			})
	return closed


static func sample_door_sensor(
	aero_pos: Vector2,
	dx_to_pad: float,
	level: Dictionary,
	tick: int,
	max_range: float = MAX_SENSOR_RANGE,
	trigger_ticks: Dictionary = {}
) -> Dictionary:
	var doors: Array = level.get("timed_doors", [])
	if doors.is_empty():
		return {
			"door_open": 1.0,
			"door_ticks_to_toggle": 0.0,
			"door_dist": max_range,
			"door_phase": 0.0,
			"door_period": 0.0,
			"door_switch_dx": 0.0,
			"door_switch_dy": 0.0,
		}

	var forward_right: bool = dx_to_pad >= 0.0
	var best_ahead_dist: float = INF
	var best_ahead_door: Dictionary = {}

	for door in doors:
		var cx: float = float(door["center_x"])
		var cy: float = float(door["center_y"])
		var hw: float = float(door["width"]) * 0.5
		var hh: float = float(door["height"]) * 0.5
		var dx: float = maxf(0.0, absf(aero_pos.x - cx) - hw)
		var dy: float = maxf(0.0, absf(aero_pos.y - cy) - hh)
		var dist: float = sqrt(dx * dx + dy * dy)

		var is_ahead: bool = (cx + hw >= aero_pos.x - 16.0) if forward_right else (cx - hw <= aero_pos.x + 16.0)
		if is_ahead and dist < best_ahead_dist:
			best_ahead_dist = dist
			best_ahead_door = door

	# Once past the last door ahead toward the pad, return the open/no-door sentinel rather than a door behind the craft.
	if best_ahead_door.is_empty():
		return {
			"door_open": 1.0,
			"door_ticks_to_toggle": 0.0,
			"door_dist": max_range,
			"door_phase": 0.0,
			"door_period": 0.0,
			"door_switch_dx": 0.0,
			"door_switch_dy": 0.0,
		}

	var chosen: Dictionary = best_ahead_door
	var chosen_dist: float = best_ahead_dist
	var st: Dictionary = evaluate_door_at_tick(chosen, tick, trigger_ticks)
	var is_switch: bool = str(chosen.get("mode", "timed")) == "switch"
	var sw_dx: float = (float(chosen.get("trigger_x", chosen["center_x"])) - aero_pos.x) if is_switch else 0.0
	var sw_dy: float = (float(chosen.get("trigger_y", chosen["center_y"])) - aero_pos.y) if is_switch else 0.0
	var ticks_to_toggle: float = float(st["ticks_to_toggle"])
	if is_switch and (not bool(st["is_open"])) and (not bool(st.get("triggered", false))):
		ticks_to_toggle = 9999.0
	return {
		"door_open": 1.0 if bool(st["is_open"]) else 0.0,
		"door_ticks_to_toggle": ticks_to_toggle,
		"door_dist": clampf(chosen_dist, 0.0, max_range),
		"door_phase": float(st["phase"]),
		"door_period": float(st.get("period_ticks", 0)),
		"door_switch_dx": sw_dx,
		"door_switch_dy": sw_dy,
	}


static func init_turret_states(level: Dictionary) -> Array[Dictionary]:
	var states: Array[Dictionary] = []
	var turrets: Array = level.get("turrets", [])
	for t in turrets:
		var dir := Vector2(float(t.get("dir_x", 1.0)), float(t.get("dir_y", 0.0)))
		if dir.length_squared() < 1e-9:
			dir = Vector2(1.0, 0.0)
		else:
			dir = dir.normalized()
		states.append({
			"id": str(t.get("id", "turret")),
			"dir_x": dir.x,
			"dir_y": dir.y,
			"angle_rad": atan2(dir.y, dir.x),
		})
	return states


static func step_turrets_and_projectiles(
	projectiles: Array[Dictionary],
	level: Dictionary,
	tick: int,
	dt: float,
	aero_pos: Vector2,
	lander_half_w: float,
	lander_half_h: float,
	closed_doors: Array[Dictionary],
	turret_states: Array[Dictionary] = []
) -> Dictionary:
	var corridor: Dictionary = level.get("corridor", {})
	var min_x: float = float(corridor.get("min_x", -1000.0))
	var max_x: float = float(corridor.get("max_x", 1000.0))
	var min_y: float = float(corridor.get("min_y", -200.0))
	var max_y: float = float(corridor.get("max_y", 1000.0))
	var obstacles: Array = level.get("obstacles", [])

	var working: Array[Dictionary] = []
	for p in projectiles:
		working.append(p.duplicate())

	# Deterministic slow aim tracking + tick-cadenced projectile spawning
	var turrets: Array = level.get("turrets", [])
	var next_turret_states: Array[Dictionary] = []
	var base_states: Array[Dictionary] = turret_states if turret_states.size() == turrets.size() else init_turret_states(level)

	for t_idx in range(turrets.size()):
		var t: Dictionary = turrets[t_idx]
		var st_cur: Dictionary = base_states[t_idx]
		var cur_angle: float = float(st_cur.get("angle_rad", atan2(float(t.get("dir_y", 0.0)), float(t.get("dir_x", 1.0)))))
		var turn_rate_deg_s: float = maxf(0.0, float(t.get("turn_rate_deg_s", 12.0)))
		var max_turn_step: float = deg_to_rad(turn_rate_deg_s) * dt

		var t_pos := Vector2(float(t["pos_x"]), float(t["pos_y"]))
		var to_ship: Vector2 = aero_pos - t_pos
		var ship_dist: float = to_ship.length()
		var engage_range: float = float(t.get("engage_range", 0.0))
		var in_range: bool = (engage_range <= 0.0) or (ship_dist <= engage_range)
		var cone_half_rad: float = deg_to_rad(clampf(float(t.get("cone_half_deg", 81.0)), 15.0, 82.0))
		var mount: String = str(t.get("mount", ""))
		var next_angle: float = cur_angle
		var ship_in_cone: bool = true

		if max_turn_step > 0.0 and ship_dist > 1e-2:
			var desired_angle: float = atan2(to_ship.y, to_ship.x)
			if mount == "ceiling":
				var center_a: float = -PI * 0.5
				var off_c: float = wrapf(desired_angle - center_a, -PI, PI)
				ship_in_cone = absf(off_c) <= (cone_half_rad + deg_to_rad(4.0))
				desired_angle = wrapf(center_a + clampf(off_c, -cone_half_rad, cone_half_rad), -PI, PI)
			elif mount == "floor":
				var center_f: float = PI * 0.5
				var off_f: float = wrapf(desired_angle - center_f, -PI, PI)
				ship_in_cone = absf(off_f) <= (cone_half_rad + deg_to_rad(4.0))
				desired_angle = wrapf(center_f + clampf(off_f, -cone_half_rad, cone_half_rad), -PI, PI)

			if in_range:
				var delta_angle: float = wrapf(desired_angle - cur_angle, -PI, PI)
				next_angle = wrapf(cur_angle + clampf(delta_angle, -max_turn_step, max_turn_step), -PI, PI)

		var aim_dir := Vector2(cos(next_angle), sin(next_angle))
		next_turret_states.append({
			"id": str(t.get("id", "turret")),
			"dir_x": aim_dir.x,
			"dir_y": aim_dir.y,
			"angle_rad": next_angle,
		})

		var interval: int = maxi(1, int(t.get("interval_ticks", 90)))
		var delay: int = maxi(0, int(t.get("initial_delay_ticks", 30)))
		if in_range and ship_in_cone and tick >= delay and ((tick - delay) % interval) == 0:
			var speed: float = maxf(10.0, float(t.get("projectile_speed", 180.0)))
			working.append({
				"turret_id": str(t.get("id", "turret")),
				"spawn_tick": tick,
				"x": t_pos.x,
				"y": t_pos.y,
				"vx": aim_dir.x * speed,
				"vy": aim_dir.y * speed,
				"radius": maxf(2.0, float(t.get("projectile_radius", 6.0))),
				"damage": maxf(1.0, float(t.get("projectile_damage", 25.0))),
				"age_ticks": 0,
				"max_lifetime_ticks": maxi(10, int(t.get("max_lifetime_ticks", 360))),
			})

	var next_projectiles: Array[Dictionary] = []
	var damage_dealt: float = 0.0
	var hit_count: int = 0

	for proj in working:
		var nx: float = float(proj["x"]) + float(proj["vx"]) * dt
		var ny: float = float(proj["y"]) + float(proj["vy"]) * dt
		var age: int = int(proj["age_ticks"]) + 1
		var max_life: int = int(proj["max_lifetime_ticks"])
		var r: float = float(proj["radius"])

		if age > max_life or nx < min_x or nx > max_x or ny < min_y or ny > max_y:
			continue

		# Despawn if projectile hits static obstacles, closed timed doors, or terrain surface BEFORE lander check
		if _point_hits_aabb_list(nx, ny, r, obstacles) or _point_hits_aabb_list(nx, ny, r, closed_doors):
			continue
		if (ny - r) <= _sample_terrain_height_at(nx, level):
			continue

		# Check hit against lander AABB expanded by projectile radius
		if (
			nx >= (aero_pos.x - lander_half_w - r)
			and nx <= (aero_pos.x + lander_half_w + r)
			and ny >= (aero_pos.y - lander_half_h - r)
			and ny <= (aero_pos.y + lander_half_h + r)
		):
			damage_dealt += float(proj["damage"])
			hit_count += 1
			continue

		proj["x"] = nx
		proj["y"] = ny
		proj["age_ticks"] = age
		next_projectiles.append(proj)

	return {
		"projectiles": next_projectiles,
		"turret_states": next_turret_states,
		"damage_dealt": damage_dealt,
		"hit_count": hit_count,
	}


static func sample_threat_radar(
	aero_pos: Vector2,
	aero_vel: Vector2,
	projectiles: Array[Dictionary],
	max_range: float = MAX_SENSOR_RANGE
) -> Dictionary:
	if projectiles.is_empty():
		return {
			"threat_dist": max_range,
			"threat_dx": 0.0,
			"threat_dy": 0.0,
			"threat_vx": 0.0,
			"threat_vy": 0.0,
			"threat_tti": MAX_THREAT_TTI,
		}

	var best_found: bool = false
	var best_is_threat: bool = false
	var best_tti: float = MAX_THREAT_TTI + 1.0
	var best_miss: float = INF
	var best_dist: float = INF
	var best_proj: Dictionary = {}

	for proj in projectiles:
		var rel_pos := Vector2(float(proj["x"]) - aero_pos.x, float(proj["y"]) - aero_pos.y)
		var dist: float = rel_pos.length()
		if dist > max_range:
			continue
		var rel_vel := Vector2(float(proj["vx"]) - aero_vel.x, float(proj["vy"]) - aero_vel.y)
		var tti: float = MAX_THREAT_TTI
		var miss_dist: float = dist
		var closing: float = rel_pos.dot(rel_vel)
		var vel_sq: float = rel_vel.length_squared()
		var is_closing: bool = false
		if closing < -1e-6 and vel_sq > 1e-6:
			is_closing = true
			tti = clampf(-closing / vel_sq, 0.0, MAX_THREAT_TTI)
			miss_dist = (rel_pos + rel_vel * tti).length()

		# Prioritize collision-course projectiles (< 65.0 px miss distance) before falling back to harmless shots
		var is_threat: bool = (is_closing and miss_dist < 65.0 and tti <= 6.0) or (dist < 65.0)

		var better: bool = false
		if not best_found:
			better = true
		elif is_threat != best_is_threat:
			better = is_threat
		elif tti < best_tti - 1e-4:
			better = true
		elif absf(tti - best_tti) <= 1e-4 and miss_dist < best_miss - 1e-4:
			better = true
		elif absf(tti - best_tti) <= 1e-4 and absf(miss_dist - best_miss) <= 1e-4 and dist < best_dist:
			better = true

		if better:
			best_found = true
			best_is_threat = is_threat
			best_tti = tti
			best_miss = miss_dist
			best_dist = dist
			best_proj = proj

	if not best_found:
		return {
			"threat_dist": max_range,
			"threat_dx": 0.0,
			"threat_dy": 0.0,
			"threat_vx": 0.0,
			"threat_vy": 0.0,
			"threat_tti": MAX_THREAT_TTI,
		}

	return {
		"threat_dist": clampf(best_dist, 0.0, max_range),
		"threat_dx": float(best_proj["x"]) - aero_pos.x,
		"threat_dy": float(best_proj["y"]) - aero_pos.y,
		"threat_vx": float(best_proj["vx"]),
		"threat_vy": float(best_proj["vy"]),
		"threat_tti": clampf(best_tti, 0.0, MAX_THREAT_TTI),
	}


static func _point_hits_aabb_list(x: float, y: float, radius: float, boxes: Array) -> bool:
	for obs in boxes:
		var ox: float = float(obs["center_x"])
		var oy: float = float(obs["center_y"])
		var hw: float = float(obs["width"]) * 0.5 + radius
		var hh: float = float(obs["height"]) * 0.5 + radius
		if x >= (ox - hw) and x <= (ox + hw) and y >= (oy - hh) and y <= (oy + hh):
			return true
	return false


static func _sample_terrain_height_at(x: float, p_level: Dictionary) -> float:
	var pad_x: float = float(p_level.get("pad_x", 0.0))
	var pad_y: float = float(p_level.get("pad_y", 0.0))
	var half_pad: float = float(p_level.get("pad_width", 120.0)) * 0.5
	if is_equal_approx(get_pad_angle_deg(p_level), 0.0):
		if x >= pad_x - half_pad and x <= pad_x + half_pad:
			return pad_y

	if bool(p_level.get("starts_on_launch_pad", false)):
		var lp_x: float = float(p_level.get("launch_pad_x", 0.0))
		var lp_y: float = float(p_level.get("launch_pad_y", 0.0))
		var lp_half: float = float(p_level.get("launch_pad_width", 0.0)) * 0.5
		if x >= lp_x - lp_half and x <= lp_x + lp_half:
			return lp_y

	var segments: Array = p_level.get("terrain_segments", [])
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

	var corridor: Dictionary = p_level.get("corridor", {})
	return float(corridor.get("min_y", -200.0))
