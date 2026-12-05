extends RefCounted

# Working starter autopilots for Levels 1, 2, and 3.

const LEVEL_1_STARTER: String = """# Dead Reckoning — Level 1 Starter PD Autopilot (1g Elevation Terrain)
let kp_vy = 0.22
let kp_x = 0.28
let kd_vx = 1.65

fn compute_target_vy(alt, abs_dx, clr_r, clr_l) {
	if abs_dx > 42.0 {
		let min_clr = min(alt, min(clr_r, clr_l))
		if min_clr < 70.0 {
			return 16.0
		} elif alt < 110.0 {
			return 4.0
		} elif alt > 200.0 {
			return -14.0
		}
		return -2.0
	}
	if alt > 80.0 {
		return -24.0
	} elif alt > 22.0 {
		return -9.0
	}
	return -2.8
}

fn on_tick() {
	let abs_dx = abs(dx_to_pad)
	let target_vy = compute_target_vy(altitude, abs_dx, clearance_right, clearance_left)
	let hover_up = (-gravity * mass - wind_y) / max_thrust_up
	let up_cmd = clamp(hover_up + (target_vy - vy) * kp_vy, 0.0, 1.0)

	let max_vx = 38.0
	if abs_dx < 60.0 {
		max_vx = 14.0
	}
	let target_vx = clamp(dx_to_pad * kp_x, -max_vx, max_vx)
	let lat_accel = (target_vx - vx) * kd_vx - (wind_x / mass)
	let lat_cmd = (lat_accel * mass) / max_thrust_lat
	let right_cmd = clamp(lat_cmd, 0.0, 1.0)
	let left_cmd = clamp(-lat_cmd, 0.0, 1.0)

	let rot_cmd = (-angle * 0.08) - (angular_vel * 0.04)
	let cw_cmd = clamp(rot_cmd, 0.0, 1.0)
	let ccw_cmd = clamp(-rot_cmd, 0.0, 1.0)

	if tick % 60.0 == 0.0 {
		debug("alt", altitude)
		debug("dx", dx_to_pad)
	}

	set_thrust(up_cmd, left_cmd, right_cmd, cw_cmd, ccw_cmd)
}
"""

const LEVEL_2_STARTER: String = """# Dead Reckoning — Level 2 Starter PD Autopilot (3g Gravity + Steady Crosswind)
fn on_tick() {
	let abs_dx = abs(dx_to_pad)
	let target_vy = -2.2
	if abs_dx > 40.0 and altitude < 80.0 {
		target_vy = 2.0
	} elif altitude > 70.0 {
		target_vy = -14.0
	} elif altitude > 22.0 {
		target_vy = -5.0
	}

	let hover_up = (-gravity * mass - wind_y) / max_thrust_up
	let up_cmd = clamp(hover_up + (target_vy - vy) * 0.24, 0.0, 1.0)

	let max_vx = 22.0
	if abs_dx < 45.0 {
		max_vx = 9.0
	}
	let target_vx = clamp(dx_to_pad * 0.26, -max_vx, max_vx)
	let lat_accel = (target_vx - vx) * 1.75 - (wind_x / mass)
	let lat_cmd = (lat_accel * mass) / max_thrust_lat
	let right_cmd = clamp(lat_cmd, 0.0, 1.0)
	let left_cmd = clamp(-lat_cmd, 0.0, 1.0)

	let rot_cmd = (-angle * 0.10) - (angular_vel * 0.05)
	let cw_cmd = clamp(rot_cmd, 0.0, 1.0)
	let ccw_cmd = clamp(-rot_cmd, 0.0, 1.0)

	set_thrust(up_cmd, left_cmd, right_cmd, cw_cmd, ccw_cmd)
}
"""

const LEVEL_3_STARTER: String = """# Dead Reckoning — Level 3 Starter Autopilot (Lidar Obstacle Avoidance)
# Uses lidar_x (forward X clearance), lidar_y (downward Y clearance), and lidar_up (overhead clearance)
let climbed = false

fn on_tick() {
	let abs_dx = abs(dx_to_pad)
	let cruise_y = pad_y + 245.0

	if pos_y >= pad_y + 165.0 {
		climbed = true
	}

	let target_vy = -2.4
	let target_vx = 0.0

	if not climbed {
		# Phase 1: Vertical liftoff and initial climb clear of the launch pad
		target_vy = clamp((cruise_y - pos_y) * 0.35, -8.0, 34.0)
		target_vx = 0.0
	} elif abs_dx > 36.0 {
		# Phase 2: Lidar-guided obstacle traversal (gate or spire) toward target pad
		target_vy = clamp((cruise_y - pos_y) * 0.45, -14.0, 16.0)
		let max_vx = 42.0
		if abs_dx < 110.0 {
			max_vx = 16.0
		}
		target_vx = clamp(dx_to_pad * 0.34, -max_vx, max_vx)

		# Forward X lidar detects an obstacle wall ahead: brake horizontally and maneuver vertically
		if lidar_x < 145.0 {
			target_vx = clamp(dx_to_pad * 0.10, -8.0, 8.0)
			if lidar_up > 120.0 {
				target_vy = 20.0
			} else {
				target_vy = -12.0
			}
		}

		# Maintain vertical safety margins with Y-axis lidars
		if lidar_y < 52.0 {
			target_vy = max(target_vy, 12.0)
		}
		if lidar_up < 38.0 {
			target_vy = min(target_vy, -10.0)
		}
	} else {
		# Phase 3: Aligned over target pad -> controlled descent using lidar_y
		target_vx = clamp(dx_to_pad * 0.28, -8.0, 8.0)
		if lidar_y > 85.0 {
			target_vy = -26.0
		} elif lidar_y > 22.0 {
			target_vy = -9.0
		} else {
			target_vy = -2.4
		}
	}

	let hover_up = (-gravity * mass - wind_y) / max_thrust_up
	let up_cmd = clamp(hover_up + (target_vy - vy) * 0.28, 0.0, 1.0)

	let lat_accel = (target_vx - vx) * 2.0 - (wind_x / mass)
	let lat_cmd = (lat_accel * mass) / max_thrust_lat
	let right_cmd = clamp(lat_cmd, 0.0, 1.0)
	let left_cmd = clamp(-lat_cmd, 0.0, 1.0)

	let rot_cmd = (-angle * 0.10) - (angular_vel * 0.05)
	let cw_cmd = clamp(rot_cmd, 0.0, 1.0)
	let ccw_cmd = clamp(-rot_cmd, 0.0, 1.0)

	set_thrust(up_cmd, left_cmd, right_cmd, cw_cmd, ccw_cmd)
}
"""


static func get_template_for_level(level_id: String) -> String:
	match level_id:
		"crosswind", "medium":
			return LEVEL_2_STARTER
		"takeoff_obstacle", "hard", "turbulence":
			return LEVEL_3_STARTER
		_:
			return LEVEL_1_STARTER
