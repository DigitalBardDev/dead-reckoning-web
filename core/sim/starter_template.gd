extends RefCounted

# Working starter PD hover and descent controller for Level 1 (Calibration).
const LEVEL_1_STARTER: String = """# Dead Reckoning — Level 1 Starter PD Autopilot
# Telemetry: altitude, vx, vy, angle, angular_vel, dx_to_pad, dy_to_pad,
#            gravity, wind_x, wind_y, fuel, hull_damage, mass, max_thrust_up,
#            max_thrust_lat, safe_vx, safe_vy, safe_angle, dt, tick

let kp_vy = 0.14
let kp_x = 0.18
let kd_vx = 1.35

fn compute_target_vy(alt) {
	if alt > 80.0 {
		return -14.0
	} elif alt > 25.0 {
		return -5.5
	}
	return -2.2
}

fn on_tick() {
	# Vertical PD descent control
	let target_vy = compute_target_vy(altitude)
	let hover_up = (-gravity * mass - wind_y) / max_thrust_up
	let up_cmd = clamp(hover_up + (target_vy - vy) * kp_vy, 0.0, 1.0)

	# Horizontal pad alignment (lateral RCS)
	let target_vx = clamp(dx_to_pad * kp_x, -14.0, 14.0)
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
		debug("vy", vy)
	}

	set_thrust(up_cmd, left_cmd, right_cmd, cw_cmd, ccw_cmd)
}
"""
