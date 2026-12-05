# Project Benchmark: Programmable 2D Planetary Lander (v1.4 — Complete Process)

## 1. Core Concept, Scope & Prototype Guardrails
* **Engine & Web Target:** **Godot 4** using the **Compatibility (WebGL 2.0)** renderer, targeting browser hosting on platforms like **itch.io** and web portals. Multi-threaded Web exports (`SharedArrayBuffer` with `COOP: same-origin` / `COEP: require-corp` headers) are supported and proven on target hosting.
* **Prototype Guardrails (Strictly Enforced):**
  * **3 progressive levels only** (reevaluate scope and level count only after proving the core loop):
    1. **Level 1 (Calibration):** Calm/zero wind, open valley, forgiving pad tolerances.
    2. **Level 2 (Crosswind):** Steady seeded horizontal crosswind (`wind_x`) active all the way down to the pad surface.
    3. **Level 3 (Turbulence / Shear):** Seeded altitude-layered shear and/or time-varying gusts (plus optional mild vertical draft `wind_y`), testing closed-loop feedback control.
  * **2 input modes only:** Manual keyboard flight and Full-Code Autopilot.
  * **In-Godot Editor Scope:** Minimal in-engine `CodeEdit` UI (syntax highlighting, active error line highlight, ring-buffered debug console) paired with a lightweight `JavaScriptBridge` clipboard/import-export helper so copy/paste works reliably in browsers without building a sprawling IDE.
  * **No extra or unplanned features** during the prototype phase; begin with this locked baseline and pare back if needed.
* **Post-Prototype / Deferred Roadmap:**
  * Visual or drop-in block-style programming as a **learning mode** after the core prototype and full-code mode are proven.
  * Additional levels beyond the initial 3 and competitive leaderboard infrastructure.
* **Career & Portfolio Alignment (QA / SDET):** Architected as a concrete engineering and testing showcase demonstrating deterministic simulation, custom compiler/VM white-box testing, boundary-value analysis, negative/fuzz testing, solvability oracle regression checks, and cross-origin-isolated browser automation.

---

## 2. Controls, Physics, Wind, Telemetry & Scoring Rules
* **Physics Engine & Determinism Contract:**
  * Use **Godot's built-in 2D physics** (`RigidBody2D` on a fixed physics timestep, e.g., `60 Hz`, with **Continuous Collision Detection (CCD)** enabled to prevent high-speed terrain tunneling) and zero third-party physics GDExtensions.
  * **Constant Vehicle Mass:** Lander mass remains constant as fuel burns during the prototype to keep kinematic/PID stopping math predictable.
  * **Seeded RNG Isolation:** All environmental randomness (such as wind profiles/gusts) uses an isolated per-run `RandomNumberGenerator` initialized from `{ seed }`—never global unseeded random calls.
  * **Unified Replay Input Format:** Both Manual and Autopilot modes emit a per-tick `ThrusterCommand` record so runs are deterministically repeatable on the same runtime (`{ level_id, seed, script }` or `{ level_id, seed, input_log }`).
* **Unified Thruster Topology & Input Parity:**
  * Both modes actuate the exact same 5 **body-local** thrusters (no downward thruster):
    * **`up`:** Main bottom engine firing along the lander's belly-to-nose axis.
    * **`left` / `right`:** Lateral RCS thrusters firing perpendicular to the hull **through the Center of Mass** (zero induced torque, keeping translation and rotation cleanly decoupled).
    * **`cw` / `ccw`:** Pure rotational torque thrusters.
  * **Throttle Scaling:** Autopilot outputs continuous clamped floats `[0.0, 1.0]` per thruster. Manual keyboard controls map held keys to `1.0`, with an optional **Fine-Thrust modifier key** (e.g., `Shift` = `0.25`) for gentle manual hovering and precision trim.
  * **Fuel Exhaustion:** At `fuel == 0.0`, all thrusters output zero force/torque. If remaining fuel on a tick is less than the requested burn (`0 < fuel < burn_needed`), thrust for that tick scales proportionally (`fuel / burn_needed`) and clamps `fuel` to `0.0`.
* **Terrain, Flight Corridor & Pad Relationship:**
  * Prototype levels use **open-valley terrain** (no enclosed caves or overhangs requiring pathfinding) with landing pads sitting flush on flat ground segments.
  * **Out-of-Bounds & Timeout:** Each level defines an explicit flight corridor bounding box (left, right, ceiling) and a maximum run duration (e.g., `120s` / `7,200 ticks`). Exiting the corridor or exceeding the tick limit immediately terminates the run as **Aborted / Lost (`Score = 0`)**.
* **Intuitive Aerospace Telemetry API (Read-Only):**
  * **Coordinate & Unit Conventions:** Mapped cleanly at the telemetry boundary to aerospace intuition: `+X` = right, `+Y` = **upward** (`vy < 0` when descending), `angle` in **degrees** wrapped to `[-180.0, 180.0]` (`0.0` = upright, `+` = tilted clockwise/right, `-` = tilted counter-clockwise/left), `angular_vel` in `deg/s`.
  * **Lander Dynamic State:** `pos_x`, `pos_y`, `vx`, `vy`, `angle`, `angular_vel`, `fuel`, `hull_damage`
  * **Pad & Environment:** `pad_x`, `pad_y`, `pad_width`, `dx_to_pad`, `dy_to_pad`, `gravity`, `wind_x`, `wind_y`
  * **Rangefinders:** `altitude` (straight-down raycast distance to terrain/pad), `clearance_left`, `clearance_right` (angled/lateral terrain clearance sensors)
  * **Vehicle & Level Constants (for adaptive scripts):** `mass`, `max_thrust_up`, `max_thrust_lat`, `max_ang_accel`, `safe_vx`, `safe_vy`, `safe_angle`, `dt`, `tick`
* **Touchdown, Bounce, Hull Damage & Scoring Rules:**
  * **On-Pad Touchdown (Instant Freeze Evaluation):** Contacting the pad with the lander's landing footprint inside `pad_width` **immediately freezes and concludes the run** (preventing post-touchdown surface crosswind drift):
    * **Clean Landing:** Within `safe_vx`, `safe_vy`, and `safe_angle` tolerances → `0` touchdown damage.
    * **Rough Landing:** Exceeding one or more safe tolerances applies excess-velocity/tilt hull damage. If total `hull_damage < 100%`, the run succeeds as a survived **Rough Landing** with a damage score deduction. If total `hull_damage >= 100%`, the lander is **Destroyed (`Score = 0`)**.
  * **Off-Pad Terrain Contact:** Grazing or impacting non-pad terrain (or straddling a pad edge) applies hull damage proportional to impact severity with a short collision debounce/cooldown (e.g., `10 ticks`) to prevent multi-contact double-counting; `< 100%` bounces and remains in flight, while `>= 100%` destroys the lander (`Score = 0`).
  * **Composite Scoring Formula (`0–1,000` pts):**
    * Crashed (`hull_damage >= 100%`), Out-of-Bounds, or Timed Out → **`0` points**.
    * Survived Pad Touchdown → Composite of **Pad-Center Precision** + **Fuel Efficiency** + **Completion Time Bonus** − **Hull Damage Penalty**, floored at a minimum survival score (e.g., `100` pts) so a survived Rough Landing always outscores a crash.

---

## 3. Scripting Language, Sandbox & Anti-Cheat
* **Locked Scripting Architecture (Custom Pure-GDScript DSL & Bytecode VM):**
  * Implement a purpose-built, Python/Lua-inspired imperative DSL compiled to bytecode and executed by a custom VM in **100% pure GDScript** (zero native/WASM language GDExtensions, identical behavior in browser and headless CLI).
  * **Supported Types & Features:**
    * **Scalar types only:** `float` and `bool` (no arrays, dictionaries, or dynamic string variables, eliminating heap-growth and string-concatenation OOM bombs).
    * **Control Flow & Structure:** Top-level persistent scalar state (initialized once at `tick 0`), per-tick `on_tick()` execution, `if / elif / else`, `while` loops, user-defined helper `fn` functions, and a whitelisted deterministic `math` stdlib (`abs`, `min`, `max`, `clamp`, `sqrt`, `sin`, `cos`, `atan2`, `sign`, `deg_to_rad`, `rad_to_deg`).
    * **Debug Output:** Built-in `print(...)` / `debug(label, value)` accepting string literals and scalar values, rate-limited per tick and stored in a fixed-capacity ring buffer.
* **Compile-Time & Runtime Sandbox Limits:**
  * **Pre-Tick Compile Guards:** Enforce maximum source size (e.g., `16 KB`), maximum token/instruction count, maximum persistent variable count (e.g., `64`), and maximum AST nesting depth (e.g., `32`) so malformed or adversarial scripts fail fast before simulation starts.
  * **Per-Tick Execution Guards:** Enforce strict per-tick bytecode instruction gas limits (e.g., `1,000 ops/tick`) and maximum function call-stack depth (e.g., `16`).
  * **No Ambient Authority:** Zero access to Godot scene tree, `OS`, `FileAccess`, networking, or non-whitelisted identifiers.
* **Fail-Loudly Atomic Tick Rollback:**
  * Writes to persistent variables and thruster outputs are **staged** during `on_tick()`.
  * Any runtime fault—including **division by zero**, **`NaN` / `Inf` math results** (e.g., `sqrt(-1)`), **opcode budget exhaustion**, or **stack overflow**—immediately **aborts the current tick**, **rolls back staged variable writes** from that tick, **zeros all thruster outputs (`0.0`)** for that tick, and logs a clear error with the exact line number (simulation continues on the next tick).
* **Leaderboard Anti-Cheat (Future):**
  * Never trust client-submitted scores. Future leaderboards will verify `{ level_id, seed, script_or_input_log }` server-side by replaying the exact WebAssembly build inside a headless JS/WASM worker (ensuring 100% floating-point parity with browser clients).

---

## 4. QA, Test Automation & Quota-Safe CI Strategy
* **Strict Layered Separation:** Keep pure core logic/VM/validators decoupled from UI/rendering so tests follow Arrange–Act–Assert (`AAA`) and `F.I.R.S.T.` principles with zero arbitrary `sleep` / `waitForTimeout` calls.
* **Tier 1 — Fast PR / Commit Gate (`godot --headless`, `< 10s` per run):**
  * **DSL Compiler & Sandbox Negative Suite:** Valid programs, syntax errors, max source/AST depth bombs, unauthorized globals, infinite loop opcode cutoff, recursion stack overflow, and `NaN`/div-by-zero atomic state rollback + thruster zeroing.
  * **Simulation & Boundary-Value Suite:** Exact equivalence-partition boundaries (`vy == safe_vy` vs `safe_vy + epsilon`, `hull_damage == 99.9%` Rough Landing vs `100.0%` Crash, footprint inside vs straddling `pad_width`, partial last-drop fuel scaling, terrain bounce cooldown, corridor OOB, and max-tick timeout).
  * **Determinism Smoke Check:** Assert two headless runs of `{ level_id, seed, script }` produce identical tick counts, positions, fuel remaining, hull damage, and scores.
* **Tier 2 — On-Demand / Pre-Release Deep Verification (Local or `workflow_dispatch`):**
  * **100-Seed "Solvability Oracle" Regression Suite:** Run a maintained reference PD/PID autopilot script across 100 deterministic seeds per level to verify physics or tolerance tweaks never make a level mathematically unsolvable.
  * **Grammar & Mutation Fuzzing:** Feed randomized/mutated source inputs into the DSL lexer/parser/VM asserting zero unhandled engine crashes, hangs, or sandbox escapes.
* **Tier 3 — Cross-Origin Browser E2E Smoke (Playwright, Manual / Release / Web-Shell Paths):**
  * Serve the exported Godot Web build via a local static server injecting `Cross-Origin-Opener-Policy: same-origin` and `Cross-Origin-Embedder-Policy: require-corp` headers (matching itch.io `SharedArrayBuffer` hosting).
  * Use Page Objects and deterministic `JavaScriptBridge` readiness signals (zero fixed timeouts) to verify clean WASM boot, zero browser console/WebGL errors, clipboard shim operation, and 1 end-to-end flight run.

---

## 5. Iterative Review & Refinement Process
1. **Spike High-Risk Seams First:** Validate the pure-GDScript DSL VM prototype, `RigidBody2D` + CCD pad/terrain contact rules, and Godot Web export + `JavaScriptBridge` clipboard shim before building level polish.
2. **Maintain Living Benchmark:** Treat `v1.4` as the locked prototype baseline; record any scope adjustments or post-prototype expansions in subsequent versioned specs (`v1.5+`).
