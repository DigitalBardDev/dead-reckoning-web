# Project Benchmark: Programmable 2D Planetary Lander (v1.0 — Finalized Baseline)

## 1. Core Concept & Prototype Scope
* **Engine & Web Target:** **Godot 4** (Compatibility / WebGL 2.0 renderer, single-threaded HTML5/Wasm export for web portals and itch.io).
* **Prototype Guardrails:**
  * **2–3 levels** (reevaluate after testing).
  * **2 input modes** (Manual + Full-Code Autopilot).
  * **No extra/unplanned features** added during the prototype phase; start with the full relevant spec below and pare back if needed.
* **Future / Deferred Items:**
  * Visual/drop-in code blocks as a post-prototype learning mode.
  * Expansion beyond the initial 2–3 levels and competitive leaderboard infrastructure.
* **Career / QA Alignment:** Demonstrates deterministic simulation, headless CI testing, payload/contract validation, and sandboxed script execution for Software QA and Automation Engineering roles.

---

## 2. Controls, Physics & Landing Rules
* **Control Split:**
  * **Manual Mode:** Linear **up, down, left, right** thruster inputs (`[0.0, 1.0]` per direction).
  * **Autopilot Mode (Realistic Attitude Model):** Full-code script controlling **main engine thrust** (along the lander's nose/up axis) plus **clockwise / counter-clockwise rotation** (attitude/torque control).
* **UI Structure:** In-game code editor lives on a **separate UI screen** from the live flight / autopilot-watch viewport.
* **Damage & Precision:** Touchdown outside ideal velocity, tilt, or pad-center tolerances applies **hull damage** and/or **precision score deductions**; hull damage reaching **100% or higher** destroys the lander.
* **Physics Engine:** Start with **Godot's built-in 2D physics** on a fixed timestep; evaluate **Godot Rapier 2D** later only if cross-environment replay determinism requires it.

---

## 3. Baseline Telemetry API (Full Starter Set)
* **Lander State:** `pos_x`, `pos_y`, `vx`, `vy`, `angle`, `angular_vel`, `fuel`, `hull_damage`
* **Pad & Environment:** `pad_x`, `pad_y`, `pad_width`, `gravity`, `wind_x`, `wind_y`, `altitude`, `dx_to_pad`, `dy_to_pad`
* **Clamped Outputs:**
  * **Autopilot:** Main thrust (`[0.0, 1.0]`) and rotation/torque (`[-1.0, 1.0]`).
  * **Manual:** Linear thrust axes (`[0.0, 1.0]` per direction).

---

## 4. Safeguards & Test Automation Suite
* **Sandboxing & Anti-Freeze:**
  * Expose only whitelisted read-only telemetry and clamped control outputs (no OS, filesystem, or network access).
  * Enforce a strict per-tick step/instruction cap so infinite loops abort cleanly without freezing the browser or engine.
* **Anti-Cheat (Future Leaderboards):**
  * Never trust client-submitted scores; verify runs server-side by deterministically replaying `{ level_id, seed, script }` in a headless runner (`godot --headless`).
* **CI & QA Suite:**
  * Headless Godot test runner in **GitHub Actions** covering reference autopilot scripts, determinism repeatability, hull-damage/destruction thresholds (`100%` or higher), loop-budget timeouts, and web export builds.
  * API and payload validation tests once leaderboard submission endpoints exist.