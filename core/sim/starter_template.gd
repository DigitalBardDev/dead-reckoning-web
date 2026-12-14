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

const LEVEL_3_STARTER: String = """# Dead Reckoning — Level 3 Blind-Sensor Starter Autopilot
# Uses obstacle_dist, obstacle_gap_dy, lidar_x, lidar_down, lidar_up, dx_to_pad, dy_to_pad
fn on_tick() {
	let abs_dx = abs(dx_to_pad)
	let target_vy = -2.4
	let target_vx = 0.0

	if obstacle_dist < 999.0 {
		# Phase 1 & 2: Blind obstacle/gate alignment and traversal using sensor gap telemetry
		target_vy = clamp(obstacle_gap_dy * 0.42, -14.0, 32.0)

		if abs(obstacle_gap_dy) < 28.0 and lidar_x > 65.0 {
			let max_vx = 40.0
			if abs_dx < 110.0 {
				max_vx = 16.0
			}
			target_vx = clamp(dx_to_pad * 0.34, -max_vx, max_vx)
		} else {
			# Brake horizontally while aligning vertically with the detected gap
			target_vx = clamp(dx_to_pad * 0.06, -4.0, 4.0)
		}

		if lidar_down < 40.0 and obstacle_dist < 180.0 {
			target_vy = max(target_vy, 12.0)
		}
		if lidar_up < 32.0 {
			target_vy = min(target_vy, -10.0)
		}
	} elif abs_dx > 36.0 {
		# Clear of obstacle: traverse toward landing pad while keeping terrain clearance
		let max_vx = 36.0
		if abs_dx < 100.0 {
			max_vx = 14.0
		}
		target_vx = clamp(dx_to_pad * 0.32, -max_vx, max_vx)
		let desired_dy = -110.0
		target_vy = clamp((dy_to_pad - desired_dy) * 0.25, -14.0, 14.0)
		if lidar_down < 60.0 {
			target_vy = max(target_vy, 12.0)
		}
	} else {
		# Phase 3: Aligned over target pad -> controlled descent using lidar_down
		target_vx = clamp(dx_to_pad * 0.28, -8.0, 8.0)
		if lidar_down > 85.0 {
			target_vy = -26.0
		} elif lidar_down > 22.0 {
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


const LEVEL_4_STARTER: String = """# Dead Reckoning — Level 4 Triple-Gate Starter Autopilot
# Navigates 1 vertical gate (vgate_dist, vgate_dx) + 2 horizontal gates (obstacle_dist, obstacle_gap_dy)
# and lands on the target pad using blind flight and lidar/gap sensors only.
fn on_tick() {
	let abs_dx = abs(dx_to_pad)
	let target_vy = -2.6
	let target_vx = 0.0

	if vgate_dist < 999.0 {
		# Phase 1: Align horizontally with overhead vertical gate aperture and climb briskly through
		target_vx = clamp(vgate_dx * 0.55, -20.0, 20.0)
		if abs(vgate_dx) < 22.0 {
			target_vy = 34.0
		} elif vgate_dist < 50.0 {
			target_vy = 2.0
		} else {
			target_vy = 16.0
		}
	} elif obstacle_dist < 999.0 {
		# Phase 2: Sequential horizontal gates (Gate 2 -> Gate 3) using obstacle gap telemetry
		target_vy = clamp(obstacle_gap_dy * 0.52, -26.0, 32.0)

		if abs(obstacle_gap_dy) < 28.0 and lidar_x > 55.0 {
			let max_vx = 52.0
			if obstacle_dist < 85.0 {
				max_vx = 38.0
			}
			target_vx = clamp(dx_to_pad * 0.42, -max_vx, max_vx)
		} elif obstacle_dist < 155.0 or lidar_x < 105.0 {
			target_vx = clamp(dx_to_pad * 0.05, -4.0, 4.0)
		} else {
			target_vx = clamp(dx_to_pad * 0.24, -26.0, 26.0)
		}

		if lidar_down < 36.0 {
			target_vy = max(target_vy, 14.0)
		}
		if lidar_up < 32.0 {
			target_vy = min(target_vy, -12.0)
		}
	} elif abs_dx > 36.0 {
		# Phase 3a: Cleared all 3 gates -> smooth braking approach to target landing pad
		target_vx = clamp(dx_to_pad * 0.24, -44.0, 44.0)
		let desired_dy = -85.0
		target_vy = clamp((dy_to_pad - desired_dy) * 0.28, -22.0, 16.0)
		if lidar_down < 50.0 {
			target_vy = max(target_vy, 12.0)
		}
	} else {
		# Phase 3b: Final controlled descent onto target landing pad
		target_vx = clamp(dx_to_pad * 0.30, -9.0, 9.0)
		if lidar_down > 75.0 {
			target_vy = -24.0
		} elif lidar_down > 25.0 {
			target_vy = -9.5
		} else {
			target_vy = -2.4
		}
	}

	let hover_up = (-gravity * mass - wind_y) / max_thrust_up
	let up_cmd = clamp(hover_up + (target_vy - vy) * 0.30, 0.0, 1.0)

	let lat_accel = (target_vx - vx) * 2.15 - (wind_x / mass)
	let lat_cmd = (lat_accel * mass) / max_thrust_lat
	let right_cmd = clamp(lat_cmd, 0.0, 1.0)
	let left_cmd = clamp(-lat_cmd, 0.0, 1.0)

	let rot_cmd = (-angle * 0.10) - (angular_vel * 0.05)
	let cw_cmd = clamp(rot_cmd, 0.0, 1.0)
	let ccw_cmd = clamp(-rot_cmd, 0.0, 1.0)

	set_thrust(up_cmd, left_cmd, right_cmd, cw_cmd, ccw_cmd)
}
"""


const V2_BASE_STARTER: String = """# Autopilot.script v2 — Base Telemetry Starter Autopilot (VM Tier 1 compatible)
# Uses only base_telemetry sensors & basic math so it runs on E01 out of the box.
# Thruster API: set_thrust(up, left, right, cw, ccw, [down]) (6th down arg is optional, 0.0..1.0).
fn on_tick() {
	let abs_dx = abs(dx_to_pad)
	let max_vx = 28.0
	if abs_dx < 90.0 {
		max_vx = 10.0
	}
	let target_vx = clamp(dx_to_pad * 0.16, -max_vx, max_vx)
	let vx_err = target_vx - vx
	let lat_cmd = (vx_err * 1.45 * mass) / max_thrust_lat
	let right_cmd = clamp(lat_cmd, 0.0, 1.0)
	let left_cmd = clamp(-lat_cmd, 0.0, 1.0)

	let target_vy = -12.0
	if abs_dx > 50.0 {
		if altitude < 110.0 {
			target_vy = 12.0
		} elif altitude < 150.0 {
			target_vy = 0.0
		}
	} else {
		if altitude < 55.0 {
			target_vy = -2.2
		} elif altitude < 150.0 {
			target_vy = -5.5
		}
	}

	let hover_up = (3.72 * mass) / max_thrust_up
	let up_cmd = clamp(hover_up + (target_vy - vy) * 0.25, 0.0, 1.0)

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


static func is_starter_template(code: String) -> bool:
	var trimmed: String = code.strip_edges()
	if trimmed.is_empty():
		return false
	return (
		trimmed == LEVEL_1_STARTER.strip_edges()
		or trimmed == LEVEL_2_STARTER.strip_edges()
		or trimmed == LEVEL_3_STARTER.strip_edges()
		or trimmed == LEVEL_4_STARTER.strip_edges()
		or trimmed == V2_BASE_STARTER.strip_edges()
	)


static func get_template_for_level(level_id: String) -> String:
	var upper: String = level_id.strip_edges().to_upper()
	if (
		upper.begins_with("E0")
		or upper.begins_with("M0")
		or upper.begins_with("H0")
		or upper.begins_with("XH")
		or upper.begins_with("EX")
	):
		return V2_BASE_STARTER
	match level_id:
		"crosswind", "medium":
			return LEVEL_2_STARTER
		"takeoff_obstacle", "hard", "turbulence":
			return LEVEL_3_STARTER
		"triple_gate", "level_4", "gauntlet":
			return LEVEL_4_STARTER
		_:
			return LEVEL_1_STARTER
