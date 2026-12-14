# Autopilot.script (v2) — Quickstart & Scripting Guide

Pilot a 60 Hz 2D lander manually or program an autopilot script to clear 25 campaign levels (`E01`–`EX05`) featuring crosswinds, blast doors, gravity pockets, directional wall/ceiling pads, and auto-turrets.

---

## 1. Quickstart

### Playing & Modes
* **Playable Web Build:** Open `/v2/` on the hosted GitHub Pages site (`/` serves legacy v1; `/v2/` serves the 25-level v2 campaign).
* **Controls & Modes:** Toggle the left editor pane with **`◀ Editor` / `▶ Editor`**, select a **Tier / Level** and **Seed** (`0`–`999999`), and pick **Manual** or **Autopilot**.
* **Manual Flight Keys:** `W`/`↑` (`up`), `S`/`↓` (`down`), `A`/`D` or `←`/`→` (`left`/`right`), `Q`/`E` (`ccw`/`cw`), hold `Shift` for `25%` fine thrust, `R` to reset (`Ctrl+Shift+U` toggles practice sandbox unlock, which disables verified receipts/leaderboards).
* **Loop, Starts & Dynamic Corridors:** Physics and `on_tick()` run at **60 Hz** (`dt = 1/60 s`). `21` of `25` levels begin on a launch pad (`E02+`, with aerial drops only on `E01`, `E03`, `H01`, `XH01`). Corridors scale by tier from `2,000 × 840` (`7,200` ticks) on `E01` up to `3,300 × 1,040` (`10,800` ticks) on `EX05`, with a follow-cam and off-screen pad arrow during flight, high-relief terrain, cave overhangs/interior baffles (`E04+`), backed directional pads (`H01+`), and dynamic fuel budgets (`80`–`600` units). Flights abort on timeout or corridor exit.

### Thrusters (`set_thrust`) & Coordinates
Call `set_thrust` inside `on_tick()` with `float` values clamped to `[0.0, 1.0]`:

```text
set_thrust(up, left, right, cw, ccw)
set_thrust(up, left, right, cw, ccw, down)   # optional 6th channel (gear thruster)
```

* **Channels (`mass = 1000 kg`):** `up` (`18,000 N` nose `+local_up`), `down` (`9,000 N` gear `-local_up`), `left`/`right` (`4,500 N` lateral), `cw`/`ccw` (`±90 deg/s²`).
* **Axes & Angles:** `+X` is right, `+Y` is up. `angle` and `pad_angle` are degrees in `(-180, 180]` (`0°` upright `+Y`, `+90°` nose right / left wall, `180°` inverted ceiling, `-90°` nose left / right wall).
* **Language Rules:** Only `float` and `bool` types exist (no truthiness: write `if door_open > 0.5`). Top-level `let` variables persist across ticks; `let` inside `fn` resets every tick. `debug("label", val)` logs up to 8 values/tick. Runtime faults (`GAS_LIMIT`, `DIV_BY_ZERO`, `NAN_INF`) roll back that tick's state writes and zero thrusters.
* **Built-In Math:** `abs`, `min`, `max`, `clamp`, `sign` (starter); `sqrt`, `sin`, `cos`, `atan2`, `deg_to_rad`, `rad_to_deg` (`vm_tier_3_math`, trig uses radians).

---

## 2. Complete Sensor & Telemetry Reference

All **60** telemetry fields are read-only `float`s updated every tick. Equipping capabilities in the **Upgrades** modal unlocks their sensors (`Capability` column).

| Capability | Identifiers | Units / Range | What It Reports |
| :--- | :--- | :--- | :--- |
| **`base_telemetry`** *(Starter)* | `pos_x`, `pos_y` | `px` | Hull center position (`+X` right, `+Y` up; hull is `32 × 36`). |
| | `vx`, `vy` | `m/s` | World linear velocity (`vy > 0` climbing, `vy < 0` descending). |
| | `angle`, `angular_vel` | `deg`, `deg/s` | Hull angle `(-180, 180]` (`+` clockwise) and spin rate. |
| | `fuel`, `hull_damage` | units, `%` | Remaining fuel (`80`–`600` dynamic initial budget); damage (`>= 100.0` destroys craft). |
| | `altitude` | `px` `[0, 2000]` | Straight-down (`-Y`) distance from hull bottom (`pos_y - 18`) to surface. |
| | `pad_x`, `pad_y`, `pad_width` | `px` | Target pad center and full surface width. |
| | `dx_to_pad`, `dy_to_pad` | `px` | Signed vector to pad center (`pad_x - pos_x`, `pad_y - pos_y`). |
| | `safe_vx`, `safe_vy`, `safe_angle` | `m/s`, `deg` | Max zero-damage touchdown tangent speed, normal speed, and tilt error. |
| | `mass`, `max_thrust_up`, `max_thrust_down`, `max_thrust_lat`, `max_ang_accel` | `kg`, `N`, `deg/s²` | Craft physical constants (`1000`, `18000`, `9000`, `4500`, `90`). |
| | `tick`, `dt` | ticks, `s` | Current simulation tick (`0, 1, ...`) and timestep (`0.016667`). |
| **`wind_grav_probe`** *(`E03`/`E05`, `150` Cr)* | `wind_x`, `wind_y` | `N` | Aerodynamic wind force on the hull (divide by `mass` for `m/s²`). |
| | `grav_x`, `grav_y`, `gravity` | `m/s²` | Local gravity acceleration including gravity zones (`gravity == grav_y`). |
| **`pad_vector_sensor`** *(`M05`, `450` Cr)* | `pad_nx`, `pad_ny` | unit vec | Outward pad normal: `(0,1)` floor, `(1,0)` left wall, `(0,-1)` ceiling, `(-1,0)` right wall. |
| | `pad_angle` | `deg` `(-180, 180]` | Target docking angle (`0`, `90`, `180`, or `-90`) matching `angle`. |
| **`door_cycle_sensor`** *(`M02`, `300` Cr)* | `door_open`, `door_dist` | `0`/`1`, `px` | Next ahead door state (`1.0` open / `0.0` solid) and distance (`1000.0` when clear). |
| | `door_ticks_to_toggle` | ticks | Timed doors: ticks until flip. Switch doors: `9999.0` while un-triggered & closed. |
| | `door_phase`, `door_period` | `[0,1]`, ticks | Normalized cycle phase and full period (`0.0` on unlatched switch doors). |
| | `door_switch_dx`, `door_switch_dy` | `px` | Relative vector to the proximity trigger ring on `"switch"` doors (`0.0` otherwise). |
| **`lidar_array`** *(`M04`, `400` Cr)* | `clearance_left`, `clearance_right` | `px` `[0, 2000]` | Ray distances `35°` left and `35°` right of straight down. |
| | `lidar_left`, `lidar_right`, `lidar_down`, `lidar_up` | `px` `[0, 1000]` | 3-beam hull-width clearance along `-X`, `+X`, `-Y`, `+Y` (includes terrain, cave overhangs/baffles, pad backing, and corridor walls). |
| | `lidar_x`, `lidar_y` | `px` `[0, 1000]` | Pad-directed horizontal (`right`/`left`) and vertical (`up`/`down`) lidar. |
| | `obstacle_dist`, `obstacle_gap_y`, `obstacle_gap_dy`, `obstacle_gap_height` | `px` | Nearest upcoming obstacle column distance (`1000.0` when clear), gap center `Y`, `gap_y - pos_y`, and gap height. |
| | `vgate_dist`, `vgate_dx`, `vgate_width` | `px` | Vertical shelf-gate clearance (`1000.0` when clear), horizontal offset, and gap width. |
| **`threat_radar`** *(`H05`, `850` Cr)* | `threat_dist`, `threat_tti` | `px`, `s` | Closest collision-course projectile distance (`1000.0` clear) and time to closest approach (`99.0` clear). |
| | `threat_dx`, `threat_dy` | `px` | Relative position `(proj_x - pos_x, proj_y - pos_y)` to tracked shot. |
| | `threat_vx`, `threat_vy` | `m/s` | Tracked projectile's **world-frame** velocity. |

---

## 3. Example Scripts

### 1. Gravity & Wind Hover Hold
Requires: `base_telemetry` + `wind_grav_probe`. Uses `down` thrust when upward inverted gravity zones lift the craft.

```text
fn on_tick() {
	let fx = (-grav_x * mass) - wind_x + (-vx * 1600.0)
	let fy = (-grav_y * mass) - wind_y + (-vy * 2200.0)
	let rot = (-angle * 0.10) - (angular_vel * 0.05)

	set_thrust(
		clamp(fy / max_thrust_up, 0.0, 1.0),
		clamp(-fx / max_thrust_lat, 0.0, 1.0),
		clamp(fx / max_thrust_lat, 0.0, 1.0),
		clamp(rot, 0.0, 1.0),
		clamp(-rot, 0.0, 1.0),
		clamp(-fy / max_thrust_down, 0.0, 1.0)
	)
}
```

### 2. Orientation-Aware Pad Docking (Floor, Wall, or Ceiling)
Requires: `base_telemetry` + `wind_grav_probe` + `pad_vector_sensor` + `vm_tier_3_math`. Stages `64 px` out along the pad normal, rotates to `pad_angle`, and projects world thrust onto the rotated hull.

```text
fn wrap_deg(err) {
	while err > 180.0 { err = err - 360.0 }
	while err <= -180.0 { err = err + 360.0 }
	return err
}

fn on_tick() {
	let rx_p = pos_x - pad_x
	let ry_p = pos_y - pad_y
	let n_dist = rx_p * pad_nx + ry_p * pad_ny
	let t_err = -(rx_p * pad_ny - ry_p * pad_nx)

	let goal_x = pad_x + pad_nx * 64.0
	let goal_y = pad_y + pad_ny * 64.0
	let max_spd = 26.0
	if abs(t_err) < 20.0 and n_dist < 95.0 {
		goal_x = pad_x + pad_nx * 14.0
		goal_y = pad_y + pad_ny * 14.0
		max_spd = min(safe_vy * 0.55, 2.2)
	}

	let fx = (-grav_x * mass) - wind_x + (clamp((goal_x - pos_x) * 0.35, -max_spd, max_spd) - vx) * 1800.0
	let fy = (-grav_y * mass) - wind_y + (clamp((goal_y - pos_y) * 0.35, -max_spd, max_spd) - vy) * 1800.0

	let rad = deg_to_rad(angle)
	let f_nose = fx * sin(rad) + fy * cos(rad)
	let f_right = fx * cos(rad) - fy * sin(rad)
	let rot = (wrap_deg(pad_angle - angle) * 0.12) - (angular_vel * 0.05)

	set_thrust(
		clamp(f_nose / max_thrust_up, 0.0, 1.0),
		clamp(-f_right / max_thrust_lat, 0.0, 1.0),
		clamp(f_right / max_thrust_lat, 0.0, 1.0),
		clamp(rot, 0.0, 1.0),
		clamp(-rot, 0.0, 1.0),
		clamp(-f_nose / max_thrust_down, 0.0, 1.0)
	)
}
```

### 3. Navigating Timed/Switch Blast Doors & Dodging Turret Fire
Requires: `base_telemetry` + `wind_grav_probe` + `door_cycle_sensor` + `lidar_array` + `threat_radar` + `vm_tier_3_math`.

```text
fn on_tick() {
	let target_vx = clamp(dx_to_pad * 0.25, -28.0, 28.0)
	let target_vy = clamp(dy_to_pad * 0.20, -12.0, 14.0)

	if obstacle_dist < 999.0 {
		target_vy = clamp(obstacle_gap_dy * 0.45, -18.0, 24.0)
	}

	if door_dist < 999.0 {
		if door_open < 0.5 and door_ticks_to_toggle > 9000.0 {
			# Un-triggered switch door: fly into its trigger ring first
			target_vx = clamp(door_switch_dx * 0.45, -24.0, 24.0)
			target_vy = clamp(door_switch_dy * 0.45, -20.0, 20.0)
		} elif door_dist < 150.0 and (door_open < 0.5 or door_ticks_to_toggle < 30.0) {
			# Closed or closing timed door: hold upstream
			target_vx = -sign(dx_to_pad) * 2.0
		}
	}

	if threat_dist < 420.0 and threat_tti < 2.2 {
		let spd = max(1.0, sqrt(threat_vx * threat_vx + threat_vy * threat_vy))
		let side = 1.0
		if (threat_dx * threat_vy - threat_dy * threat_vx) < 0.0 { side = -1.0 }
		target_vx = clamp(target_vx + (-threat_vy / spd) * side * 34.0, -40.0, 40.0)
		target_vy = clamp((threat_vx / spd) * side * 28.0, -22.0, 32.0)
	}

	let fx = (-grav_x * mass) - wind_x + (target_vx - vx) * 1800.0
	let fy = (-grav_y * mass) - wind_y + (target_vy - vy) * 2200.0
	let rot = (-angle * 0.10) - (angular_vel * 0.05)

	set_thrust(
		clamp(fy / max_thrust_up, 0.0, 1.0),
		clamp(-fx / max_thrust_lat, 0.0, 1.0),
		clamp(fx / max_thrust_lat, 0.0, 1.0),
		clamp(rot, 0.0, 1.0),
		clamp(-rot, 0.0, 1.0),
		clamp(-fy / max_thrust_down, 0.0, 1.0)
	)
}
```