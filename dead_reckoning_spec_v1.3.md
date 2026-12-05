# Project Benchmark: Programmable 2D Planetary Lander (v1.3 — Complete Process)

## 1. Core Concept, Scope & Prototype Guardrails
* **Engine & Web Target:** **Godot 4** using the **Compatibility (WebGL 2.0)** renderer, targeting browser hosting on platforms like **itch.io** and web portals. Threading / `SharedArrayBuffer` support is acceptable given proven compatibility on target web hosts.
* **Prototype Guardrails (Strictly Enforced):**
  * **2–3 levels only** (reevaluate scope and level count after testing the core loop).
  * **2 input modes only** (Manual flight and Full-Code Autopilot).
  * **No extra or unplanned features** during the prototype phase; begin with the full baseline below and pare back if needed.
* **Post-Prototype / Deferred Roadmap:**
  * Visual or drop-in block-style programming as a **learning mode** after the core prototype and full-code mode are proven.
  * Additional levels beyond the initial 2–3 and competitive leaderboard infrastructure.
* **Career & Portfolio Alignment (QA / SDET):** Designed to double as a concrete engineering and testing artifact demonstrating deterministic simulation, boundary/negative/fuzz testing, browser verification, and sandboxed script execution for Software QA and Automation Engineering roles.

## 2. Controls, Physics, Wind & Landing Rules
* **Unified Thruster Topology:** Both **Manual** and **Autopilot** modes share the exact same physical thruster set—**up**, **left**, **right**, **rotate clockwise (`cw`)**, and **rotate counter-clockwise (`ccw`)** (no downward thrust). Keeping both modes on the same vehicle controls ensures consistent physics, fuel usage, and score comparisons across manual and scripted runs.
* **Wind & Per-Level Tolerances:** Horizontal wind (`wind_x`) remains active all the way down to the surface so pilots and scripts must actively counter crosswinds rather than relying on wind dropping off near touchdown. Per-level landing tolerances (`vx`, `vy`, tilt angle, and pad offset) are tuned per stage to keep harder or windier levels fair.
* **Terrain & Pad Relationship:** Landing pads sit flush on the ground/terrain surface.
* **Baseline Telemetry API (Read-Only Starter Set):**
  * **Lander State:** `pos_x`, `pos_y`, `vx`, `vy`, `angle`, `angular_vel`, `fuel`, `hull_damage`
  * **Pad & Environment:** `pad_x`, `pad_y`, `pad_width`, `gravity`, `wind_x`, `wind_y`, `altitude`, `dx_to_pad`, `dy_to_pad`
* **Clamped Control Outputs:** Scripts and controls output bounded thruster/rotation commands clamped to valid ranges before simulation application.
* **Landing Evaluation, Precision & Hull Damage:**
  * Touchdowns outside safe velocity, tilt, or pad tolerances apply hull damage and/or precision deductions (such as distance from pad center).
  * Reaching **100% or higher** hull damage destroys the lander.
  * Guard against multi-contact bounce double-counting using impact thresholds and short contact/collision debounces or cooldowns.
* **Physics Engine:** Use an existing 2D physics engine (**Godot's built-in 2D physics** or the **Rapier 2D** addon) on a fixed timestep rather than building a custom physics integrator from scratch.

## 3. Scripting Sandbox, Safeguards & Anti-Cheat
* **Scripting Language (Open for `/grill-me` Evaluation):** Keep the exact scripting runtime/language open for evaluation during the `/grill-me` pass before locking in the final parser/VM implementation.
* **Execution Sandbox & Anti-Freeze:**
  * Expose only whitelisted read-only telemetry and bounded control outputs—no OS, filesystem, or network access.
  * Enforce a strict per-tick execution/step cap so infinite loops fault cleanly instead of freezing the game or browser tab.
  * Cap state and memory growth across ticks.
* **Invalid Value / `NaN` Protection:** Catch and sanitize `NaN` or `Inf` outputs (such as from division by zero) by rejecting/zeroing invalid values and recording a runtime warning/fault so simulation state is not poisoned.
* **Leaderboard Anti-Cheat (Future):** Never trust client-submitted scores; if leaderboards are added later, verify runs server-side by replaying `{ level_id, seed, script }` deterministically in a headless runner.

## 4. QA, Test Automation & Quota-Safe Execution Strategy
* **QA / SDET Portfolio Structure:** Organize the simulation around explicit inputs, outputs, and pass/fail assertions so the project demonstrates testability, boundary-value analysis, negative and fuzz testing, and environment checks.
* **Quota-Safe Test & CI Execution:**
  * Keep automated checks triggered on routine commits fast and lightweight (such as basic lint/validation and a short smoke/determinism check).
  * Run heavier suites—such as fuzzing, multi-seed runs, or broader browser/end-to-end checks—locally or on-demand/scheduled triggers so cloud/CI quotas are not exhausted on minor changes.
  * Enforce strict timeouts, queueing/batching, and resource limits on any future verification worker.

## 5. Iterative Review & Refinement Process
1. **Define & Lock Guardrails:** Keep scope bounded (2–3 levels, 2 unified input modes, no extra prototype features) and defer non-essential additions.
2. **Update Benchmark Version:** Incorporate validated fixes and decisions into the next benchmark revision (`v1.4`, etc.) before expanding implementation.
