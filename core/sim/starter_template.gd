extends RefCounted

# Working terrain-aware starter PD autopilot for Level 1 (1g side-scrolling elevation terrain).
const LEVEL_1_STARTER: String = """# Dead Reckoning — Level 1 Starter PD Autopilot (Terrain-Aware)
# Telemetry: pos_x, pos_y, altitude, clearance_left, clearance_right,
#            vx, vy, angle, angular_vel, dx_to_pad, dy_to_pad,
#            gravity, wind_x, wind_y, fuel, hull_damage, mass,
#            max_thrust_up, max_thrust_lat, safe_vx, safe_vy, safe_angle, dt, tick

let kp_vy = 0.16
let kp_x = 0.22
let kd_vx = 1.45

fn compute_target_vy(alt, abs_dx, clr_r, clr_l) {
	# Maintain safe terrain clearance while traversing elevation ridges toward the pad
	if abs_dx > 45.0 {
		let min_clr = min(alt, min(clr_r, clr_l))
		if min_clr < 70.0 {
			return 12.0
		} elif alt < 110.0 {
			return 3.0
		} elif alt > 210.0 {
			return -10.0
		}
		return -1.5
	}
	# Final descent once aligned over the landing pad
	if alt > 85.0 {
		return -16.0
	} elif alt > 25.0 {
		return -6.0
	}
	return -2.2
}

fn on_tick() {
	let abs_dx = abs(dx_to_pad)
	let target_vy = compute_target_vy(altitude, abs_dx, clearance_right, clearance_left)
	let hover_up = (-gravity * mass - wind_y) / max_thrust_up
	let up_cmd = clamp(hover_up + (target_vy - vy) * kp_vy, 0.0, 1.0)

	# Horizontal translation toward pad
	let max_vx = 24.0
	if abs_dx < 60.0 {
		max_vx = 12.0
	}
	let target_vx = clamp(dx_to_pad * kp_x, -max_vx, max_vx)
	let lat_accel = (target_vx - vx) * kd_vx - (wind_x / mass)
	let lat_cmd = (lat_accel * mass) / max_thrust_lat
	let right_cmd = clamp(lat_cmd, 0.0, 1.0)
	let left_cmd = clamp(-lat_cmd, 0.0, 1.0)

	# Attitude hold (keep upright at 0 deg)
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
