extends RefCounted

const STATUS_RUNNING: String = "RUNNING"
const STATUS_LANDED: String = "LANDED"
const STATUS_DESTROYED: String = "DESTROYED"
const STATUS_ABORTED: String = "ABORTED"

const LIFTOFF_NOT_REQUIRED: String = "NOT_REQUIRED"
const LIFTOFF_ON_LAUNCH_PAD: String = "ON_LAUNCH_PAD"
const LIFTOFF_CLEARED: String = "CLEARED"
const LIFTOFF_CLEARANCE_HEIGHT: float = 24.0
const LIFTOFF_CLEARANCE_HORIZ_MARGIN: float = 8.0

const OFF_PAD_COOLDOWN_TICKS: int = 10
const OFF_PAD_DAMAGE_FACTOR: float = 10.0
const PAD_VX_DAMAGE_FACTOR: float = 12.0
const PAD_VY_DAMAGE_FACTOR: float = 15.0
const PAD_ANGLE_DAMAGE_FACTOR: float = 4.0
const DESTROY_DAMAGE_THRESHOLD: float = 100.0

const MAX_PRECISION_PTS: float = 400.0
const MAX_FUEL_PTS: float = 350.0
const MAX_TIME_PTS: float = 250.0
const TIME_BONUS_HORIZON_TICKS: float = 3600.0
const DAMAGE_SCORE_PENALTY_FACTOR: float = 3.0
const MIN_SURVIVAL_SCORE: float = 100.0
const MAX_SCORE: float = 1000.0


static func get_time_bonus_horizon(level: Dictionary) -> float:
	if bool(level.get("is_v2_campaign", false)):
		return maxf(TIME_BONUS_HORIZON_TICKS, float(level.get("max_ticks", 7200)) * 0.5)
	return TIME_BONUS_HORIZON_TICKS


static func initial_liftoff_state(level: Dictionary) -> String:
	if bool(level.get("starts_on_launch_pad", false)):
		return LIFTOFF_ON_LAUNCH_PAD
	return LIFTOFF_NOT_REQUIRED


static func is_touchdown_allowed(liftoff_state: String) -> bool:
	return liftoff_state == LIFTOFF_NOT_REQUIRED or liftoff_state == LIFTOFF_CLEARED


static func update_liftoff_state(
	current_state: String,
	aero_pos: Vector2,
	level: Dictionary,
	lander_half_width: float,
	lander_half_height: float
) -> String:
	if current_state != LIFTOFF_ON_LAUNCH_PAD:
		return current_state
	var lp_x: float = float(level.get("launch_pad_x", 0.0))
	var lp_y: float = float(level.get("launch_pad_y", 0.0))
	var lp_w: float = float(level.get("launch_pad_width", 0.0))
	var foot_y: float = aero_pos.y - lander_half_height
	var cleared_vertical: bool = (foot_y - lp_y) >= LIFTOFF_CLEARANCE_HEIGHT
	var cleared_horizontal: bool = absf(aero_pos.x - lp_x) > (lp_w * 0.5 + lander_half_width + LIFTOFF_CLEARANCE_HORIZ_MARGIN)
	if cleared_vertical or cleared_horizontal:
		return LIFTOFF_CLEARED
	return LIFTOFF_ON_LAUNCH_PAD


static func is_inside_pad_footprint(
	pos_x: float,
	pad_x: float,
	pad_width: float,
	lander_half_width: float
) -> bool:
	var max_offset: float = pad_width * 0.5 - lander_half_width
	if max_offset < 0.0:
		return false
	return absf(pos_x - pad_x) <= max_offset


static func wrap_angle_deg(deg: float) -> float:
	var wrapped: float = wrapf(deg, -180.0, 180.0)
	if is_equal_approx(wrapped, -180.0) and deg > 0.0:
		return 180.0
	if absf(wrapped) < 1e-9:
		return 0.0
	return wrapped


static func compute_touchdown_damage(
	vx: float,
	vy: float,
	angle_deg: float,
	safe_vx: float,
	safe_vy: float,
	safe_angle: float
) -> float:
	var wrapped_angle: float = wrap_angle_deg(angle_deg)
	var excess_vx: float = maxf(0.0, (absf(vx) - safe_vx) * PAD_VX_DAMAGE_FACTOR)
	var excess_vy: float = maxf(0.0, (absf(vy) - safe_vy) * PAD_VY_DAMAGE_FACTOR)
	var excess_ang: float = maxf(0.0, (absf(wrapped_angle) - safe_angle) * PAD_ANGLE_DAMAGE_FACTOR)
	return excess_vx + excess_vy + excess_ang


static func evaluate_pad_touchdown(
	pos_x: float,
	vx: float,
	vy: float,
	angle_deg: float,
	fuel: float,
	initial_fuel: float,
	existing_hull_damage: float,
	tick: int,
	level: Dictionary,
	lander_half_width: float
) -> Dictionary:
	var pad_x: float = float(level["pad_x"])
	var pad_width: float = float(level["pad_width"])
	var inside: bool = is_inside_pad_footprint(pos_x, pad_x, pad_width, lander_half_width)
	if not inside:
		return {
			"on_pad_valid": false,
			"status": STATUS_RUNNING,
			"touchdown_damage": 0.0,
			"hull_damage": existing_hull_damage,
			"score": 0,
			"clean_landing": false,
		}

	var td_damage: float = compute_touchdown_damage(
		vx,
		vy,
		angle_deg,
		float(level["safe_vx"]),
		float(level["safe_vy"]),
		float(level["safe_angle"])
	)
	var total_damage: float = existing_hull_damage + td_damage
	if total_damage >= DESTROY_DAMAGE_THRESHOLD:
		return {
			"on_pad_valid": true,
			"status": STATUS_DESTROYED,
			"touchdown_damage": td_damage,
			"hull_damage": total_damage,
			"score": 0,
			"clean_landing": false,
		}

	var dx_to_pad: float = pad_x - pos_x
	var score: int = compute_composite_score(
		dx_to_pad,
		pad_width,
		fuel,
		initial_fuel,
		tick,
		total_damage,
		get_time_bonus_horizon(level)
	)
	return {
		"on_pad_valid": true,
		"status": STATUS_LANDED,
		"touchdown_damage": td_damage,
		"hull_damage": total_damage,
		"score": score,
		"clean_landing": td_damage == 0.0,
	}


static func evaluate_off_pad_contact(
	impact_speed: float,
	existing_hull_damage: float,
	current_tick: int,
	last_hit_tick: int
) -> Dictionary:
	if (current_tick - last_hit_tick) < OFF_PAD_COOLDOWN_TICKS:
		return {
			"debounced": true,
			"damage_applied": 0.0,
			"hull_damage": existing_hull_damage,
			"last_hit_tick": last_hit_tick,
			"status": STATUS_RUNNING,
			"score": 0,
		}

	var damage: float = maxf(0.0, impact_speed) * OFF_PAD_DAMAGE_FACTOR
	var total_damage: float = existing_hull_damage + damage
	var destroyed: bool = total_damage >= DESTROY_DAMAGE_THRESHOLD
	return {
		"debounced": false,
		"damage_applied": damage,
		"hull_damage": total_damage,
		"last_hit_tick": current_tick,
		"status": STATUS_DESTROYED if destroyed else STATUS_RUNNING,
		"score": 0,
	}


static func check_corridor_or_timeout(
	pos_x: float,
	pos_y: float,
	tick: int,
	level: Dictionary
) -> Dictionary:
	var max_ticks: int = int(level.get("max_ticks", 7200))
	if tick >= max_ticks:
		return {"aborted": true, "reason": "TIMEOUT", "status": STATUS_ABORTED, "score": 0}

	var corridor: Dictionary = level["corridor"]
	if (
		pos_x < float(corridor["min_x"])
		or pos_x > float(corridor["max_x"])
		or pos_y < float(corridor["min_y"])
		or pos_y > float(corridor["max_y"])
	):
		return {"aborted": true, "reason": "OUT_OF_BOUNDS", "status": STATUS_ABORTED, "score": 0}

	return {"aborted": false, "reason": "", "status": STATUS_RUNNING, "score": 0}


static func compute_score_breakdown(
	dx_to_pad: float,
	pad_width: float,
	fuel: float,
	initial_fuel: float,
	tick: int,
	hull_damage: float,
	time_horizon_ticks: float = TIME_BONUS_HORIZON_TICKS
) -> Dictionary:
	if hull_damage >= DESTROY_DAMAGE_THRESHOLD:
		return {
			"precision_pts": 0.0,
			"fuel_pts": 0.0,
			"time_pts": 0.0,
			"damage_penalty": 0.0,
			"raw": 0.0,
			"final_score": 0,
		}
	var half_pad: float = maxf(1e-6, pad_width * 0.5)
	var precision_pts: float = MAX_PRECISION_PTS * clampf(1.0 - absf(dx_to_pad) / half_pad, 0.0, 1.0)
	var fuel_ratio: float = clampf(fuel / maxf(1e-6, initial_fuel), 0.0, 1.0)
	var fuel_pts: float = MAX_FUEL_PTS * fuel_ratio
	var horizon: float = maxf(1.0, time_horizon_ticks)
	var time_pts: float = MAX_TIME_PTS * clampf(1.0 - (float(tick) / horizon), 0.0, 1.0)
	var damage_penalty: float = hull_damage * DAMAGE_SCORE_PENALTY_FACTOR
	var raw: float = precision_pts + fuel_pts + time_pts - damage_penalty
	var final_score: int = int(round(clampf(raw, MIN_SURVIVAL_SCORE, MAX_SCORE)))
	return {
		"precision_pts": precision_pts,
		"fuel_pts": fuel_pts,
		"time_pts": time_pts,
		"damage_penalty": damage_penalty,
		"raw": raw,
		"final_score": final_score,
	}


static func compute_composite_score(
	dx_to_pad: float,
	pad_width: float,
	fuel: float,
	initial_fuel: float,
	tick: int,
	hull_damage: float,
	time_horizon_ticks: float = TIME_BONUS_HORIZON_TICKS
) -> int:
	return int(compute_score_breakdown(dx_to_pad, pad_width, fuel, initial_fuel, tick, hull_damage, time_horizon_ticks)["final_score"])
