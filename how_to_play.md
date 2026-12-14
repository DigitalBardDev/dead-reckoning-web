# Autopilot.script (v2) — How to Play

Dead Reckoning is a deterministic 60 Hz 2D lander game where you pilot a spacecraft manually or program an onboard autopilot script to navigate 25 campaign levels (`E01`–`EX05`) featuring crosswinds, blast doors, non-standard gravity pockets, directional wall/ceiling pads, and auto-turrets.

---

## 1. Quickstart & Modes

### Launching the Game
- **Playable Web Build (`/v2/`):** Open the hosted GitHub Pages deployment at the `/v2/` path (the site root `/` serves the legacy 4-level v1 build, while `/v2/` serves the 25-level v2 campaign). Multi-threaded WebAssembly is enabled automatically via a Cross-Origin Isolation (`COOP`/`COEP`) service worker.
- **Local Godot Editor / Desktop:** Open `project.godot` in **Godot Engine `4.7.1-stable`** and run the main scene (`res://scenes/ui/main_ui.tscn`).
- **Local Isolated Web Server:** Export the `"Web"` preset to `build/web/index.html` and run `node tests/playwright/server.mjs` to play locally at `http://127.0.0.1:4173`.

### Switching Modes & Selecting Levels
Use the left control pane (toggle visibility anytime with **`◀ Editor` / `▶ Editor`**) to configure your flight:
1. **Tier & Level:** Pick one of the 5 campaign tiers (**Easy** `E01`–`E05`, **Medium** `M01`–`M05`, **Hard** `H01`–`H05`, **Extra Hard** `XH01`–`XH05`, **Extreme** `EX01`–`EX05`) and choose an unlocked level.
2. **Seed (`0`–`999999`):** Every `(level_id, seed)` pair deterministically generates the exact same terrain, pad placement, wind stream, door phases, gravity zones, and turret timings. Use **Default** for the standard campaign seed, **Random** for fresh layouts, or paste a `level_id:seed` challenge / `DR1` receipt into the receipt bar and click **Load**.
3. **Mode (`Manual` vs. `Autopilot`):**
   - **Manual Mode:** Fly with the keyboard. Keyboard thrusters are suppressed whenever a text field or the code editor holds focus (launching in Manual mode automatically releases editor focus).
   - **Autopilot Mode:** Edit your flight script in the built-in code editor. Scripts auto-save per level in your local v2 save (`user://save_v2.json`); click **Reset to Starter Template** to restore the default starter script.

| Action | Manual Keyboard Shortcut | UI Control |
| :--- | :--- | :--- |
| Main nose thruster (`up`) | `W` or `↑` | — |
| Retro / gear thruster (`down`) | `S` or `↓` | — |
| Lateral thrusters (`left` / `right`) | `A` / `D` or `←` / `→` | — |
| Rotate (`ccw` / `cw`) | `Q` / `E` | — |
| Launch (when idle) / Fine thrust `25%` limiter (hold in Manual flight) | `Shift` | **Launch / Run** |
| Reset current flight | `R` (outside text inputs) | **Reset** |
| Pause / playback speed / PB ghost | — | **Pause**, **1x / 2x / 4x**, **Ghost: ON/OFF** |
| Toggle Sandbox Unlock (practice all levels & sensors; disables verified receipts & leaderboards) | `Ctrl+Shift+U` | — |

### The 60 Hz Loop & Tick Budget
- Physics and script execution advance in lockstep at a fixed **60 Hz** (`dt = 1.0 / 60.0 ≈ 0.016667 s` per integer `tick`, starting at `tick = 0`).
- Playback speed buttons (**1x**, **2x**, **4x**) only change visual playback speed; simulation math, `tick` counts, fuel burn, and `run_hash` digests remain identical.
- Every campaign level enforces a per-level **tick timeout (`7,200`–`10,800` ticks / `120`–`180 s`, scaled with corridor length)** and a dynamic tier-scaled spatial flight corridor (from `2,000 × 840` on `E01` up to `3,300 × 1,040` on `EX05`, with `y >= -120`). Upon Launch, the camera smoothly switches from full-level overview to a follow-cam with an on-screen directional pad indicator arrow whenever the landing pad lies off-screen. Exceeding `max_ticks` or leaving the corridor ends the run immediately with status `ABORTED` (`score = 0`).
- Faster completions earn more Time Bonus points (scaled linearly against a `3,600`-tick / `60.0 s` bonus horizon) and help meet Gold medal and secondary objective tick targets.

---

## 2. Thruster Controls (`set_thrust`) & Coordinates

### Calling `set_thrust`
In Autopilot mode, command the craft's thrusters inside `on_tick()` (or a helper function called by `on_tick()`):

```text
set_thrust(up, left, right, cw, ccw)
set_thrust(up, left, right, cw, ccw, down)
```

- The 6th argument (`down`) is optional and defaults to `0.0` when omitted.
- Every argument must be a finite **`float`** (never a `bool`). Values outside `[0.0, 1.0]` are clamped to `[0.0, 1.0]`.
- If `set_thrust` is not called during a tick, all 6 channels default to `0.0` for that tick. Calling `set_thrust` multiple times in the same tick overwrites the staged command with the latest call.
- On the tick where remaining `fuel` is positive but less than the fuel required for that tick, all requested channels scale proportionally by `fuel / burn_needed` before fuel hits `0.0`.

| Argument | Position | Body-Frame Direction | Max Force / Angular Accel (`mass = 1000 kg`) | Fuel Burn at `1.0` |
| :--- | :---: | :--- | :--- | :--- |
| `up` | 1st | Craft nose (`+local_up`) | `18,000 N` (`18.0 m/s²`, `4.84g`) | `2.5 units/s` |
| `left` | 2nd | Port (`-local_right`) | `4,500 N` (`4.5 m/s²`, `1.21g`) | `0.6 units/s` |
| `right` | 3rd | Starboard (`+local_right`) | `4,500 N` (`4.5 m/s²`, `1.21g`) | `0.6 units/s` |
| `cw` | 4th | Clockwise torque (increases `angle`) | `+90.0 deg/s²` | `0.3 units/s` |
| `ccw` | 5th | Counter-clockwise torque (decreases `angle`) | `-90.0 deg/s²` | `0.3 units/s` |
| `down` | 6th *(opt.)* | Landing gear (`-local_up`) | `9,000 N` (`9.0 m/s²`, `2.42g`) | `1.2 units/s` |

Note that opposite channels combine linearly (`net_lateral = (right - left) * max_thrust_lat`, `net_nose = up * max_thrust_up - down * max_thrust_down`, `net_torque = (cw - ccw) * max_ang_accel`), while **burning fuel for every non-zero channel**—so avoid firing opposing thrusters simultaneously.

### World Coordinates, Angles & Pad Orientations
- **Aerospace World Axes:** `+X` points **right**; `+Y` points **up** (`vy > 0.0` climbing, `vy < 0.0` descending). Hull dimensions are `32 × 36` units (`±16.0` half-width, `±18.0` half-height from `(pos_x, pos_y)`).
- **Clockwise Bearing (`angle` & `pad_angle`):** Both `angle` and `pad_angle` are reported in **degrees** wrapped to **`(-180.0, 180.0]`**, where `0.0°` is upright (`+Y`) and **positive degrees rotate clockwise**:

| Pad Type | `pad_angle` | Outward Normal `(pad_nx, pad_ny)` | Pad Tangent `(tx, ty)` | Docked Craft Orientation |
| :--- | :---: | :---: | :---: | :--- |
| **Floor Pad** | `0.0` | `(0.0, 1.0)` | `(1.0, 0.0)` | Upright: nose `+Y`, gear `-Y` |
| **Left-Wall Pad** | `90.0` | `(1.0, 0.0)` | `(0.0, -1.0)` | Tilted right: nose `+X`, gear `-X` |
| **Ceiling Pad** | `180.0` | `(0.0, -1.0)` | `(-1.0, 0.0)` | Inverted: nose `-Y`, gear `+Y` (use `down` thrust to hold against downward gravity!) |
| **Right-Wall Pad** | `-90.0` | `(-1.0, 0.0)` | `(0.0, 1.0)` | Tilted left: nose `-X`, gear `+X` *(level specs at `270°` wrap to `-90.0`)* |

- **Projecting World Force `(fx, fy)` Into Craft Body Thrusters:** Because thrusters rotate with the hull, a world-frame force vector `(fx, fy)` maps onto the craft's body axes via `rad = deg_to_rad(angle)` (requires `vm_tier_3_math`):
  - Craft nose unit vector (`+local_up`): `(sin(rad), cos(rad))`
  - Craft starboard unit vector (`+local_right`): `(cos(rad), -sin(rad))`

---

## 3. DSL Syntax & Script Structure

### Program Layout & Execution Phases
A script may contain `#` line comments, top-level persistent `let` declarations, helper `fn` declarations, and a mandatory zero-argument `fn on_tick()` entry point:

```text
# Top-level persistent state (initialized once on tick 0 before on_tick runs)
let integral_vx = 0.0
let armed = false

fn wrap_deg(err) {
	while err > 180.0 {
		err = err - 360.0
	}
	while err <= -180.0 {
		err = err + 360.0
	}
	return err
}

fn on_tick() {
	# Local variables reset every tick
	let vx_err = -vx
	integral_vx = clamp(integral_vx + vx_err * dt, -5.0, 5.0)
	set_thrust(0.21, 0.0, 0.0, 0.0, 0.0)
}
```

- **Phase A (Tick 0 Initialization):** Top-level `let` initializers run once on the first tick in declaration order. They can read unlocked telemetry and earlier persistent variables, but **cannot** call `set_thrust`.
- **Phase B (`on_tick()` Every Tick):** Runs once per 60 Hz tick. Functions without an explicit `return expr` implicitly return `0.0`. Keep `(` on the same line as the function name (`my_fn(x)`). Optional `;` statement terminators are allowed.

### Types, Operators & Control Flow
- **Strict Scalar Types Only (`float` and `bool`):**
  - Every numeric literal (`0`, `42`, `3.72`, `1e-4`) is a `float`. Decimal points require digits on both sides (`0.5` and `1.0` are valid; `.5` and `1.` are compile errors).
  - Boolean literals are `true` and `false`. There is **no implicit truthiness**—`if`, `elif`, `while`, `and`, `or`, and `not` require `bool` expressions (write `if door_open > 0.5`, never `if door_open`).
  - String literals (`"..."`) are permitted **only** as the first argument to `debug("label", value)`.
- **Operators (Standard Precedence):**
  - Arithmetic (`float -> float`): unary `-`, `*`, `/`, `%` (floating-point modulo), `+`, `-`
  - Ordering (`float, float -> bool`): `<`, `<=`, `>`, `>=`
  - Equality (`T, T -> bool`, matching types): `==`, `!=`
  - Short-circuit logical (`bool -> bool`): `not`, `and`, `or`
  - Assignment: `name = expr` (no `+=` or `-=` shorthand; telemetry identifiers and function names are read-only).
- **Conditionals & Loops:** `if cond { ... } elif cond2 { ... } else { ... }` and `while cond { ... }` (metered by per-tick gas).

### Math Built-Ins & `debug()` Logging
- **Starter Math (`base_telemetry`, always unlocked):**
  - `abs(x)`, `min(a, b)`, `max(a, b)`, `clamp(x, lo, hi)`, `sign(x)`
- **Advanced & Trig Math (requires `vm_tier_3_math`):**
  - `sqrt(x)`, `sin(rad)`, `cos(rad)`, `atan2(y, x)`, `deg_to_rad(deg)`, `rad_to_deg(rad)`
  - *Note:* `sin`, `cos`, and `atan2` operate in **radians**, while `angle`, `angular_vel`, `pad_angle`, and `safe_angle` are in **degrees**.
- **Console Logging:** `debug("label", scalar_value)` logs a `float` or `bool` to the UI console (`[DBG T<tick> L<line>] label = value`), capped at **8 calls per tick** (excess calls in the same tick are silently dropped without faulting).

### Compiler Ceilings, VM Gas Tiers & Atomic Fault Rollback
| Resource / Guardrail | Limit |
| :--- | :--- |
| Max source size / tokens / AST depth | `16,384` UTF-8 bytes / `8,192` tokens / depth `32` |
| Max persistent globals / locals per function | `64` globals / `64` locals |
| Max call stack depth / operand stack | `16` frames / `256` values |
| **VM Tier 1** (`base_telemetry`) | **`400` gas ops/tick**, **`512`** compiled instructions |
| **VM Tier 2** (`vm_tier_2`) | **`700` gas ops/tick**, **`1,024`** compiled instructions |
| **VM Tier 3** (`vm_tier_3_math`) | **`1,000` gas ops/tick**, **`2,048`** compiled instructions |

- **Transactional Tick Rollback:** If any runtime fault occurs during a tick—`GAS_LIMIT` (e.g., runaway `while` loop), `DIV_BY_ZERO` (`/ 0.0` or `% 0.0`), `NAN_INF` (e.g., `sqrt(-1.0)` or float overflow), `TYPE_ERROR`, or `STACK_OVERFLOW`—the VM **discards all persistent variable writes made during that tick**, **zeros all 6 thruster channels for that tick**, highlights the faulting line in the editor/HUD, and resumes cleanly on the next tick.

---

## 4. Sensors & Telemetry Reference

All **60** read-only telemetry variables are `float`s updated before each tick. Referencing a variable whose capability is not currently equipped fails at compile time with `"Locked sensor '<name>': requires capability '<cap_id>'."`

### A. Lander State, Constants & Target Pad Basics (`base_telemetry` — Starter, Free)
| Identifier | Units / Range | Meaning |
| :--- | :--- | :--- |
| `pos_x`, `pos_y` | `px` (`m`) | Hull center position in aerospace world coordinates (`+X` right, `+Y` up). |
| `vx`, `vy` | `m/s` | World linear velocity (`vx > 0` right, `vy > 0` climbing, `vy < 0` descending). |
| `angle` | `deg` `(-180, 180]` | Hull attitude angle (`0.0` upright `+Y`, `+90.0` nose right, `-90.0` nose left, `180.0` inverted). |
| `angular_vel` | `deg/s` | Angular velocity (`> 0` clockwise, `< 0` counter-clockwise). |
| `fuel` | fuel units | Remaining propellant (`80.0`–`600.0` dynamic initial budget scaled by corridor length, gravity, terrain/cave routing, wind, and hazards). |
| `hull_damage` | `%` `[0, 100)` | Accumulated hull damage (`>= 100.0` destroys the craft). |
| `altitude` | `px` `[0, 2000]` | Straight-down (`-Y`) distance from the lander's bottom (`pos_y - 18.0`) to terrain, pad, obstacle, or closed door. |
| `pad_x`, `pad_y` | `px` | Center coordinates of the target landing pad. |
| `pad_width` | `px` | Full landing pad span along the pad tangent (`118.0`–`168.0` on v2 levels). |
| `dx_to_pad`, `dy_to_pad` | `px` | Signed vector from hull center to pad center (`pad_x - pos_x`, `pad_y - pos_y`). |
| `safe_vx`, `safe_vy` | `m/s` | Max damage-free touchdown speeds along pad tangent (`safe_vx`) and pad normal (`safe_vy`). |
| `safe_angle` | `deg` | Max damage-free touchdown tilt relative to `pad_angle`. |
| `mass` | `kg` | Craft mass (`1000.0`). |
| `max_thrust_up`, `max_thrust_down`, `max_thrust_lat` | `N` | Max thruster forces: `18000.0`, `9000.0`, `4500.0`. |
| `max_ang_accel` | `deg/s²` | Max rotational acceleration (`90.0`). |
| `tick`, `dt` | ticks, `s` | Current simulation tick (`0.0, 1.0, ...`) and fixed step (`0.016667`). |

### B. Environment, Gravity & Wind (`wind_grav_probe` — Blueprint: Clear `E03` or `E05`, Cost: `150` Cr)
| Identifier | Units | Meaning |
| :--- | :--- | :--- |
| `wind_x`, `wind_y` | `N` (force) | Aerodynamic wind **force** acting on the hull at its current position/altitude (divide by `mass` for `m/s²` acceleration). |
| `grav_x`, `grav_y` | `m/s²` (accel) | Effective local gravity **acceleration** at `(pos_x, pos_y)`, combining ambient downward gravity (`-3.72` per `1g`) plus any active gravity zone (`gx`, `gy`). |
| `gravity` | `m/s²` (accel) | Alias for `grav_y` (negative when pulling downward). |

### C. Pad Orientation Vectors (`pad_vector_sensor` — Blueprint: Clear `M05`, Cost: `450` Cr)
| Identifier | Units / Range | Meaning |
| :--- | :--- | :--- |
| `pad_nx`, `pad_ny` | unit vector | Outward unit normal of the landing pad surface: `(0, 1)` floor, `(1, 0)` left wall, `(0, -1)` ceiling, `(-1, 0)` right wall. |
| `pad_angle` | `deg` `(-180, 180]` | Target docking angle (`0.0`, `90.0`, `180.0`, or `-90.0`), matching the craft's `angle` convention. |

### D. Blast Doors & Proximity Switches (`door_cycle_sensor` — Blueprint: Clear `M02`, Cost: `300` Cr)
Tracks the nearest upcoming blast door between the craft and the pad. When no door lies ahead (or all doors have been passed), returns the open sentinel (`door_open = 1.0`, `door_dist = 1000.0`, all other fields `0.0`).

| Identifier | Units / Range | Meaning |
| :--- | :--- | :--- |
| `door_open` | `0.0` or `1.0` | `1.0` when the door is currently open (non-colliding), `0.0` when closed (solid obstacle). |
| `door_ticks_to_toggle` | ticks | Timed doors: ticks (`>= 1.0`) until open/closed state flips. Switch doors: `9999.0` while closed & un-triggered; remaining open latch ticks (or `0.0` if permanently latched) once triggered. |
| `door_dist` | `px` `[0, 1000]` | Euclidean distance from hull center to the door's bounding box (`1000.0` when none ahead). |
| `door_phase` | `[0.0, 1.0]` | Normalized cycle phase (`cycle_pos / period_ticks` on timed doors; `0.0`/`1.0` or latch ratio on switch doors). |
| `door_period` | ticks | Full cycle period in ticks (`0.0` for unlatched switch doors or no door). |
| `door_switch_dx`, `door_switch_dy` | `px` | Relative vector `(trigger_x - pos_x, trigger_y - pos_y)` to the proximity trigger ring on `"switch"` doors (`0.0` on timed doors). |

### E. Lidar, Clearance & Gate Apertures (`lidar_array` — Blueprint: Clear `M04`, Cost: `400` Cr)
| Identifier | Units / Range | Meaning |
| :--- | :--- | :--- |
| `clearance_left`, `clearance_right` | `px` `[0, 2000]` | Ray distances from hull center angled `35°` left and `35°` right of straight down. |
| `lidar_left`, `lidar_right`, `lidar_down`, `lidar_up` | `px` `[0, 1000]` | Minimum distance across 3 parallel hull-width/height rays cast from the hull edge along `-X`, `+X`, `-Y`, `+Y` (includes terrain, pads, obstacles, closed doors, and corridor `min_x`/`max_x`/`max_y` walls). |
| `lidar_x` | `px` `[0, 1000]` | Pad-directed horizontal lidar: equals `lidar_right` when `dx_to_pad >= 0.0`, else `lidar_left`. |
| `lidar_y` | `px` `[0, 1000]` | Pad-directed vertical lidar: equals `lidar_up` when `dy_to_pad > 0.0`, else `lidar_down`. |
| `obstacle_dist` | `px` `[0, 1000]` | Horizontal edge distance to the nearest upcoming obstacle/gate column toward the pad (`1000.0` once clear). |
| `obstacle_gap_y`, `obstacle_gap_dy` | `px` | Safe vertical pass-through elevation (`obstacle_gap_y`) and signed offset `obstacle_gap_y - pos_y` (`obstacle_gap_dy`). |
| `obstacle_gap_height` | `px` `[0, 1000]` | Vertical height of the widest navigable aperture in that obstacle column (`1000.0` when none ahead). |
| `vgate_dist`, `vgate_dx`, `vgate_width` | `px` | Overhead vertical shelf-gate vertical clearance (`1000.0` when none/cleared), horizontal offset to aperture center, and aperture width. |

### F. Turret Projectile Tracking (`threat_radar` — Blueprint: Clear `H05`, Cost: `850` Cr)
Scans active turret projectiles within `1000.0` units, prioritizing closing collision-course shots (`miss_dist < 65.0` and `tti <= 6.0 s`) before harmless passing shots. Returns `threat_dist = 1000.0`, `threat_tti = 99.0`, and `0.0` vectors when clear.

| Identifier | Units / Range | Meaning |
| :--- | :--- | :--- |
| `threat_dist` | `px` `[0, 1000]` | Distance from hull center to the highest-priority projectile (`1000.0` if none in range). |
| `threat_dx`, `threat_dy` | `px` | Relative position `(proj_x - pos_x, proj_y - pos_y)` from craft to projectile. |
| `threat_vx`, `threat_vy` | `m/s` | Projectile's **world-frame** aerospace velocity (`(threat_vx - vx, threat_vy - vy)` gives relative closing velocity). |
| `threat_tti` | `s` `[0, 99]` | Estimated seconds until closest approach (`99.0` if receding or no threat). |

---

## 5. Landing, Hazards, Progression & Leaderboards

### Touchdown Rules, Directional Pads & Composite Score
- **Footprint & Approach Side:** Your landing gear must contact the front face of the pad with the hull's `±16.0` half-width completely inside the pad span (`|tangent_offset| <= pad_width * 0.5 - 16.0`). Straddling a pad edge counts as an off-pad impact and bounces.
- **Launch-Pad Liftoff Guard:** `21` of the `25` campaign levels (`E02`, `E04`–`E05`, `M01`–`M05`, `H02`–`H05`, `XH02`–`XH05`, `EX01`–`EX05`) start resting on a launch deck (`ON_LAUNCH_PAD`); only `E01`, `E03`, `H01`, and `XH01` use aerial-drop starts. Touchdown scoring is armed only after climbing `>= 24.0` units above the deck or exiting its horizontal footprint (`CLEARED`).
- **Pad-Relative Touchdown Tolerances:** On any pad orientation (`0°`, `90°`, `180°`, `-90°`), velocity is projected onto the pad tangent (`v_tangent`) and pad normal (`v_normal`), and tilt error is measured relative to the pad (`rel_angle = wrap(angle - pad_angle)`):
  - Zero touchdown damage requires `|v_tangent| <= safe_vx`, `|v_normal| <= safe_vy`, and `|rel_angle| <= safe_angle`.
  - Exceeding tolerances adds `(|v_tangent| - safe_vx) * 12.0 + (|v_normal| - safe_vy) * 15.0 + (|rel_angle| - safe_angle) * 4.0` to `hull_damage`. If total `hull_damage < 100.0`, the run still counts as `LANDED` (`ROUGH LANDING`); reaching `100.0` destroys the craft (`DESTROYED`, `score = 0`).
- **Composite Score (`100`–`1000` on `LANDED`):**
  - **Precision Bonus:** up to `400` pts (`400 * (1 - |tangent_offset| / (pad_width * 0.5))`)
  - **Fuel Efficiency:** up to `350` pts (`350 * (fuel_remaining / initial_fuel)`)
  - **Completion Time:** up to `250` pts (`250 * max(0, 1 - tick / 3600)`)
  - **Hull Damage Penalty:** `-3.0` pts per `1%` of `hull_damage` (floored at `100` pts for any surviving landing).

### Hazards
- **Terrain, Caves, Obstacles & Closed Blast Doors:** High-relief terrain (`rolling`, `canyon`, `mesa`, `alpine`), overhead cave overhangs (`E04+`), interior canyon baffle walls (`E05+`), enclosed vaults (`M05+`), structural backing behind directional wall/ceiling pads, and closed blast doors all act as solid colliders. Off-pad impacts deal `impact_speed * 10.0` hull damage (with a `10`-tick bounce cooldown) and bounce the craft away at `35%` normal / `80%` tangential speed. Use `lidar_up`, `lidar_down`, `lidar_left`, and `lidar_right` to route safely beneath overhangs and over interior canyon baffles.
- **Timed & Switch Blast Doors (`M02+`):** Timed doors cycle open/closed deterministically by `tick` (`>= 50%` open duty cycle, `>= 2.75 s` open window). Switch doors (`M02`) stay closed until your hull overlaps the upstream circular trigger ring (`radius >= 54 px`).
- **Gravity Zones (`XH01+`):** Color-coded spatial regions add `(gx, gy)` acceleration offsets—**High-G** (extra downward pull), **Sideways** (horizontal pull), or **Inverted** (net upward pull). All landing pads maintain a calm gravity-free and landing-wind-sheltered docking pocket.
- **Auto-Turrets (`XH03+`):** Sector-limited turrets track your craft at a bounded turn rate and fire deterministic projectiles (`<= 30` hull damage per hit). Projectiles despawn on corridor walls, terrain, static obstacles, and closed doors, and turrets never cover the pad's `36 px` final docking point.

### Medals, Hybrid Unlock Economy, Ghosts & Leaderboards
- **Medals & Secondary Objectives:** Every level awards **Bronze** (any `LANDED` clear), **Silver** (fuel reserve + low/zero damage within safe tolerances), and **Gold** (`0` damage, high fuel reserve, tick cap, pad-center ratio, and autopilot `avg_gas_per_tick` cap), tracked independently for **Manual** and **Autopilot**, plus **2 secondary objectives** per level (`Soft Touchdown` / `Precision Touchdown`, `Fuel Reserve`, `Pad Bullseye`, or `Efficiency`).
- **Blueprints + Credits (`Upgrades` Modal):** Clearing a level unlocks the next campaign level. First-time clears, medal tiers, and secondary objectives each grant **Credits once** (replaying updates PBs/ghosts without double-farming Credits). Unlocking a capability requires satisfying its **Blueprint Gate** *and* spending Credits to purchase it; purchased capabilities can be toggled **Equipped / Unequipped** anytime, updating your active `capability_mask`.
- **PB Ghosts & Save JSON:** Your best verified run per `(level_id, mode, seed)` automatically drives the non-colliding **Ghost** replay craft in lockstep. Use **Save JSON** to export/import your full `save_v2.json` backup across browsers or machines.
- **`DR1` Receipts & Verified Leaderboards (`Leaderboard` Modal):**
  - Completed flights run through `ScoreVerifier`, re-simulating the flight at 60 Hz from tick 0 to stamp `VERIFIED` and a SHA-256 `run_hash` into copyable `DR1` receipts (recording `level_id`, `seed`, `mode`, `capability_mask`, `ticks`, `fuel`, `hull_damage`, and `score`).
  - Choose a unique pilot handle (`2`–`24` characters: `A-Z`, `a-z`, `0-9`, `_`, `-`) to submit `LANDED` runs (blocked if Sandbox Unlock is active). Submissions enter as `pending` with your `script_source` (Autopilot) or compact `manual_inputs` (Manual) and appear on public boards once headless replay verification confirms `run_hash` and metrics across four rankings: **`score`** (desc), **`fuel_used`** (asc), **`avg_gas_per_tick`** (asc), and **`script_length`** (asc).

---

## 6. Practical Code Snippets

### (a) 2D Gravity & Wind Compensation Hover
Requires: `base_telemetry` + `wind_grav_probe`. Cancels ambient/zone gravity (`grav_x`, `grav_y`) and wind forces (`wind_x`, `wind_y`)—including upward inverted-gravity pockets via the 6th `down` thruster channel.

```text
fn on_tick() {
	let target_vx = 0.0
	let target_vy = 0.0

	# Net world forces (N) needed to cancel gravity + wind and damp velocity
	let fx = (-grav_x * mass) - wind_x + (target_vx - vx) * 1600.0
	let fy = (-grav_y * mass) - wind_y + (target_vy - vy) * 2200.0

	let up_cmd = clamp(fy / max_thrust_up, 0.0, 1.0)
	let down_cmd = clamp(-fy / max_thrust_down, 0.0, 1.0)
	let right_cmd = clamp(fx / max_thrust_lat, 0.0, 1.0)
	let left_cmd = clamp(-fx / max_thrust_lat, 0.0, 1.0)

	let rot_cmd = (-angle * 0.10) - (angular_vel * 0.05)
	let cw_cmd = clamp(rot_cmd, 0.0, 1.0)
	let ccw_cmd = clamp(-rot_cmd, 0.0, 1.0)

	set_thrust(up_cmd, left_cmd, right_cmd, cw_cmd, ccw_cmd, down_cmd)
}
```

### (b) Orientation-Aware Pad Approach & Docking (Floor, Wall, or Ceiling)
Requires: `base_telemetry` + `wind_grav_probe` + `pad_vector_sensor` + `vm_tier_3_math`. Stages `64 px` out along `(pad_nx, pad_ny)`, aligns `angle` to `pad_angle`, and projects world forces onto the rotated hull.

```text
fn wrap_deg(err) {
	while err > 180.0 {
		err = err - 360.0
	}
	while err <= -180.0 {
		err = err + 360.0
	}
	return err
}

fn on_tick() {
	# Normal distance from pad face and tangential offset along pad surface
	let rel_x = pos_x - pad_x
	let rel_y = pos_y - pad_y
	let n_dist = rel_x * pad_nx + rel_y * pad_ny
	let tx = pad_ny
	let ty = -pad_nx
	let t_err = -(rel_x * tx + rel_y * ty)

	# Stage 64 px out along pad normal until aligned, then ease in below safe_vy
	let goal_x = pad_x + pad_nx * 64.0
	let goal_y = pad_y + pad_ny * 64.0
	let max_spd = 26.0
	if abs(t_err) < 20.0 and n_dist < 95.0 {
		goal_x = pad_x + pad_nx * 14.0
		goal_y = pad_y + pad_ny * 14.0
		max_spd = min(safe_vy * 0.55, 2.2)
	}

	let target_vx = clamp((goal_x - pos_x) * 0.35, -max_spd, max_spd)
	let target_vy = clamp((goal_y - pos_y) * 0.35, -max_spd, max_spd)
	let fx = (-grav_x * mass) - wind_x + (target_vx - vx) * 1800.0
	let fy = (-grav_y * mass) - wind_y + (target_vy - vy) * 1800.0

	# Project world force (fx, fy) onto rotated craft nose (ux, uy) and right (rx, ry)
	let rad = deg_to_rad(angle)
	let ux = sin(rad)
	let uy = cos(rad)
	let rx = cos(rad)
	let ry = -sin(rad)
	let f_nose = fx * ux + fy * uy
	let f_right = fx * rx + fy * ry

	let up_cmd = clamp(f_nose / max_thrust_up, 0.0, 1.0)
	let down_cmd = clamp(-f_nose / max_thrust_down, 0.0, 1.0)
	let right_cmd = clamp(f_right / max_thrust_lat, 0.0, 1.0)
	let left_cmd = clamp(-f_right / max_thrust_lat, 0.0, 1.0)

	let ang_err = wrap_deg(pad_angle - angle)
	let rot_cmd = (ang_err * 0.12) - (angular_vel * 0.05)
	set_thrust(up_cmd, left_cmd, right_cmd, clamp(rot_cmd, 0.0, 1.0), clamp(-rot_cmd, 0.0, 1.0), down_cmd)
}
```

### (c) Handling Timed Blast Doors & Switch-Activated Gates
Requires: `base_telemetry` + `wind_grav_probe` + `door_cycle_sensor` + `lidar_array`. Detours to the trigger ring on un-triggered switch doors (`door_ticks_to_toggle > 9000.0`), waits upstream for timed doors that are closed or about to close, and flies through once clear.

```text
fn on_tick() {
	let target_vx = clamp(dx_to_pad * 0.25, -30.0, 30.0)
	let target_vy = clamp(dy_to_pad * 0.20, -12.0, 14.0)

	if obstacle_dist < 999.0 {
		target_vy = clamp(obstacle_gap_dy * 0.45, -18.0, 24.0)
	}

	if door_dist < 999.0 {
		if door_open < 0.5 and door_ticks_to_toggle > 9000.0 {
			# Un-triggered switch door: fly into the proximity trigger ring first
			target_vx = clamp(door_switch_dx * 0.45, -24.0, 24.0)
			target_vy = clamp(door_switch_dy * 0.45, -20.0, 20.0)
		} elif door_dist < 150.0 and (door_open < 0.5 or door_ticks_to_toggle < 30.0) {
			# Door is closed or about to shut: hold station upstream of the gate
			target_vx = -sign(dx_to_pad) * 2.0
		}
	}

	if altitude < 45.0 and abs(dx_to_pad) > 45.0 {
		target_vy = max(target_vy, 10.0)
	}

	let up_cmd = clamp(((-grav_y * mass) - wind_y + (target_vy - vy) * 2000.0) / max_thrust_up, 0.0, 1.0)
	let lat_cmd = (((-grav_x * mass) - wind_x + (target_vx - vx) * 1700.0)) / max_thrust_lat
	let rot_cmd = (-angle * 0.10) - (angular_vel * 0.05)
	set_thrust(up_cmd, clamp(-lat_cmd, 0.0, 1.0), clamp(lat_cmd, 0.0, 1.0), clamp(rot_cmd, 0.0, 1.0), clamp(-rot_cmd, 0.0, 1.0))
}
```

### (d) Dodging Incoming Turret Projectiles
Requires: `base_telemetry` + `wind_grav_probe` + `threat_radar` + `vm_tier_3_math`. Detects closing threats within `2.2 s` TTI and jinks perpendicular to the projectile's velocity vector while avoiding ground dives.

```text
fn on_tick() {
	let target_vx = clamp(dx_to_pad * 0.22, -26.0, 26.0)
	let target_vy = 0.0
	if altitude < 90.0 {
		target_vy = 10.0
	}

	if threat_dist < 420.0 and threat_tti < 2.2 {
		let spd = max(1.0, sqrt(threat_vx * threat_vx + threat_vy * threat_vy))
		# Unit vector perpendicular to projectile travel
		let perp_x = -threat_vy / spd
		let perp_y = threat_vx / spd

		# Pick the side away from the projectile's line of fire
		let cross = threat_dx * threat_vy - threat_dy * threat_vx
		let side = 1.0
		if cross < 0.0 {
			side = -1.0
		}
		if altitude < 95.0 and (perp_y * side) < 0.0 {
			side = -side
		}

		target_vx = clamp(target_vx + perp_x * side * 34.0, -40.0, 40.0)
		target_vy = clamp(perp_y * side * 28.0, -22.0, 32.0)
	}

	let fy = (-grav_y * mass) - wind_y + (target_vy - vy) * 2200.0
	let fx = (-grav_x * mass) - wind_x + (target_vx - vx) * 1800.0
	let up_cmd = clamp(fy / max_thrust_up, 0.0, 1.0)
	let down_cmd = clamp(-fy / max_thrust_down, 0.0, 1.0)
	let rot_cmd = (-angle * 0.10) - (angular_vel * 0.05)

	set_thrust(up_cmd, clamp(-fx / max_thrust_lat, 0.0, 1.0), clamp(fx / max_thrust_lat, 0.0, 1.0), clamp(rot_cmd, 0.0, 1.0), clamp(-rot_cmd, 0.0, 1.0), down_cmd)
}
```

