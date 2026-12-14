# Autopilot.script

[![CI](https://github.com/DigitalBardDev/dead-reckoning-web/actions/workflows/ci.yml/badge.svg)](https://github.com/DigitalBardDev/dead-reckoning-web/actions/workflows/ci.yml)

Dead Reckoning is a deterministic 60 Hz 2D lander simulation, sandboxed bytecode virtual machine, and multi-tier verification harness that executes user-authored flight-control scripts across headless CLI and WebAssembly environments with SHA-256 replay verification.

## Overview

### The Business Case

Executing untrusted, user-supplied control scripts inside a real-time browser or headless simulation introduces two common operational and quality-assurance failures: malformed or infinite-looping code stalls the host process, and frame-rate or platform drift makes client-reported outcomes impossible to reproduce and audit across environments. Dead Reckoning isolates user flight logic inside a custom gas-metered stack VM with per-tick transactional state rollback, drives physics on a fixed 60 Hz step with isolated SHA-256-seeded random streams, and gates every build through automated multi-tier verification—combining mutation fuzzing, seeded invariant oracles, headless replay auditing, and cross-platform WebAssembly-to-native parity checks.

### Tech Stack

- **GDScript / Godot Engine 4.7.1-stable** — Fixed-step 60 Hz 2D physics loop, scene-tree-independent custom DSL lexer/parser/compiler/bytecode VM, Compatibility (WebGL 2.0) multi-threaded WebAssembly export, and headless CLI test runners.
- **Python 3.12 (Standard Library)** — Repository `snake_case` path linter (`tools/lint_filenames.py`) and GitHub Pages post-export packager (`tools/web/prepare_github_pages.py`).
- **JavaScript (Service Worker & `JavaScriptBridge`)** — Cross-Origin Isolation service worker (`tools/web/coi_serviceworker.js`) for static-host `SharedArrayBuffer` headers, DOM clipboard fallback modals, and browser QA automation hooks (`core/sim/web_bridge.gd`).
- **TypeScript / Node.js 22.15 / Playwright 1.52.0** — Local `COOP`/`COEP` static HTTP test server (`tests/playwright/server.mjs`) and headless Chromium end-to-end parity suite (`tests/playwright/e2e.spec.ts`).
- **GitHub Actions** — Multi-tier headless Linux verification pipeline (`.github/workflows/ci.yml`) and GitHub Pages build/deployment workflow (`.github/workflows/deploy_pages.yml`).

## Verification & QA Architecture

Quality assurance and deterministic reproducibility are built directly into both the runtime engine and the continuous integration pipeline:

- **Tier 1 — Unit, Fault-Path & Baseline Gate (`tests/tier1/run_tier1.gd`, `tests/playwright/headless_baseline.gd`):** Runs on every push and pull request to validate engine settings, VM compile-time and runtime fault paths, physics and `ScoreVerifier` unit tests, UI wiring, and deterministic baselines across Levels 1, 3, and 4.
- **Tier 2 — Seeded Oracle & Mutation Fuzzer (`tests/tier2/run_tier2.gd`):** Simulates 100 seeds per level requiring a `>= 98%` survival rate plus geometry invariant checks, and runs 1,000 seeded grammar/mutation fuzz cases (`60` ticks each with a `500 ms` per-case timeout guard).
- **Tier 3 — SDET Sandboxing & Level 4 Gate (`tests/tier3/run_tier3.gd`):** Runs on every push and pull request to verify Level 4 triple-gate determinism and end-to-end script sandboxing under headless Linux execution with zero display-server dependencies.
- **Playwright WebAssembly E2E Parity (`tests/playwright/e2e.spec.ts`, `tests/playwright/server.mjs`):** Serves `build/web` with `COOP`/`COEP` headers and verifies in headless Chromium that `window.crossOriginIsolated` is active and WebAssembly `run_hash`, tick count, and score match the native headless baseline.
- **Runtime Replay Audit & Receipt Validation (`core/sim/score_verifier.gd`, `core/sim/run_receipt.gd`):** Re-simulates completed flights at 60 Hz from tick 0 in an isolated `SimulationState` instance, rejecting malformed schemas or drift (`1e-4` float epsilon) with explicit `MISMATCH` failure reasons before accepting scores or exporting `DR1` receipts.
- **Static Path Linting (`tools/lint_filenames.py`):** Enforces repository lowercase `snake_case` path conventions across tracked and untracked files in both CI and Pages workflows, falling back via `try/except OSError` when `git` is absent.

## Architecture & Logic

### Data Flow

```mermaid
flowchart TD
    A["Run Input: level_id, seed, mode, DSL script or manual keys"] --> B["SHA-256 Stream Seeder: isolated layout and wind RNGs"]
    A --> C["DSL Compiler: Lexer -> Parser -> Bytecode Arrays"]
    B --> D["60 Hz Simulation Loop: raycast 41-field telemetry snapshot"]
    C --> E["Stack VM: 1,000-op gas cap + staged globals and thrust"]
    D --> E
    E -->|"Tick OK: commit staged globals"| F["Clamped 5-channel thrust + Recorder log"]
    E -->|"Runtime Fault: discard staged globals"| G["Zero all thrusters + append fault ring buffer"]
    G --> F
    F --> H["Symplectic Euler Step: fuel scale, liftoff guard, collisions"]
    H -->|"status == RUNNING"| D
    H -->|"LANDED, DESTROYED, or ABORTED"| I["Terminal Summary + 15-field SHA-256 run_hash"]
    I --> J["ScoreVerifier: 60 Hz replay from tick 0 -> VERIFIED or MISMATCH"]
    J --> K["DR1 Run Receipt export + PersonalBests JSON store"]
```

### Core Logic & Fault Tolerance

The system runs locally with zero external network APIs or remote databases, eliminating upstream rate-limit failures and concurrent database write locks. Fault containment operates across five boundaries:

1. **Compile-Time Guardrails & Capability Sandboxing (`core/vm/lexer.gd`, `core/vm/parser.gd`, `core/vm/compiler.gd`)**
   - User scripts compile into flat `PackedInt32Array` opcode and operand buffers (`31` opcodes) inside pure `RefCounted` classes with zero references to Godot's `SceneTree`, `OS`, filesystem, or network interfaces. The language permits only `float` and `bool` scalars (restricting string literals to the first argument of `debug(label, value)`), `41` read-only sensor/telemetry slots, `11` math built-ins, and `set_thrust(up, left, right, cw, ccw)`.
   - The pipeline enforces fixed memory and complexity ceilings prior to execution: `16,384` UTF-8 bytes maximum source size, `8,192` tokens, AST nesting depth `32`, `2,048` bytecode instructions, `64` persistent global variables, `64` local variables per function, and `32` accumulated errors.
   - The lexer and compiler reject malformed numbers (`1.2.3`, `12abc`), float literals that overflow to `NaN` or `Inf`, unterminated string escapes, assignments to read-only telemetry identifiers, reads of persistent globals prior to initialization during `__init__`, and `set_thrust` calls inside top-level variable initializers.

2. **Per-Tick Gas Metering & Transactional State Rollback (`core/vm/vm.gd`)**
   - Each 60 Hz tick executes `on_tick()` under a `1,000`-instruction gas limit (`MAX_OPS_PER_TICK`), a `16`-frame call stack cap (`MAX_CALL_DEPTH`), a `256`-entry operand stack cap (`MAX_VALUE_STACK`), and an `8`-entry per-tick debug output cap (`MAX_DEBUG_PER_TICK`).
   - `_build_telemetry_array()` sanitizes incoming telemetry dictionaries into a `PackedFloat64Array`, coercing missing, non-numeric, `NaN`, or `Inf` fields to `0.0`.
   - Before running bytecode, `execute_tick()` duplicates persistent variables into `staged_globals` and allocates a zeroed 5-channel `staged_thrust` buffer. Any runtime fault (`GAS_LIMIT`, `STACK_OVERFLOW`, `TYPE_ERROR`, `DIV_BY_ZERO`, `NAN_INF`, `INVALID_OPCODE`, or `NO_PROGRAM`) aborts the current tick, discards `staged_globals` so partial writes never corrupt subsequent ticks, resets all five thruster outputs to `0.0`, and writes a sequence-stamped fault dictionary into a 64-slot ring buffer (`FAULT_RING_CAPACITY`). The physics engine continues running on the next tick.

3. **Deterministic Physics, Fuel Scaling & Liftoff State Machine (`core/sim/simulation_state.gd`, `core/sim/wind_model.gd`, `core/sim/thruster_command.gd`, `core/sim/scoring.gd`)**
   - Simulation randomness never calls global `randf()` or `randi()`. `WindModel.derive_stream_seed()` hashes `"stream_tag|level_id|seed"` with SHA-256 and extracts a 56-bit integer from the first 7 digest bytes to seed isolated `"layout"` and `"wind"` `RandomNumberGenerator` instances across all four scenarios (`calibration`, `crosswind`, `takeoff_obstacle`, `triple_gate`).
   - `ThrusterCommand` converts `NaN` or `Inf` throttle values to `0.0` and clamps channels to `[0.0, 1.0]`. On the tick where remaining fuel is positive but below `burn_needed`, `apply_fuel_burn()` scales all five thrusters proportionally by `fuel / burn_needed` rather than allowing negative fuel or dropping thrust mid-step. In manual mode, `SimulationController` suppresses keyboard thruster polling whenever a `TextEdit` or `LineEdit` UI control holds focus.
   - Launch-pad scenarios (`takeoff_obstacle` and `triple_gate`) spawn the lander resting on a deck at tick 0 and initialize `liftoff_state` to `ON_LAUNCH_PAD`, preventing premature `LANDED` verdicts or contact damage until the hull clears the pad by `24.0` vertical units or exits its horizontal footprint (`LIFTOFF_CLEARED`). Off-pad terrain and obstacle collisions apply a 10-tick damage cooldown (`OFF_PAD_COOLDOWN_TICKS`) and eject the hull along the minimum penetration axis (switching to horizontal ejection if downward resolution would push the craft below terrain height). Flights that exit corridor bounds or reach `7,200` ticks (`120 s`) terminate as `ABORTED`.

4. **Deterministic Replay Verification & Receipt Parsing (`core/sim/score_verifier.gd`, `core/sim/run_receipt.gd`)**
   - At run completion, `compute_run_hash()` formats 15 canonical state fields (`level_id`, `seed`, `status`, `tick`, `score`, `pos_x`, `pos_y`, `vx`, `vy`, `angle`, `angular_vel`, `fuel`, `initial_fuel`, `hull_damage`, and `command_count`, with floats formatted to `%.6f`) into a pipe-delimited UTF-8 string and computes a SHA-256 hex digest.
   - `ScoreVerifier.verify_run()` checks required schema fields, rejects non-integral seeds/ticks/scores, negative seeds, non-terminal statuses, or manual `input_log` arrays longer than `max_ticks`, and re-simulates the entire flight at 60 Hz from tick 0 in an isolated `SimulationState` instance. Any discrepancy in `status`, `score`, `tick`, `run_hash`, or optional float telemetry (`1e-4` epsilon) produces a `MISMATCH` verdict with explicit failure reasons.
   - `RunReceipt.parse_receipt_or_seed()` parses pasted `DR1` receipts, `key=value` lines, bare seeds, and `level:seed` challenge strings without regular expressions, bounding seeds to `[0, 999999]`.

5. **Local Storage, Clipboard & Static-Host Error Handling (`core/sim/personal_bests.gd`, `core/sim/web_bridge.gd`, `tools/web/`)**
   - **Corrupt persistence recovery (`personal_bests.gd`):** Personal bests persist locally to `user://personal_bests.json`. If the file fails to open, fails `JSON.parse()`, reports an unsupported `schema_version`, or contains malformed or `MISMATCH` records, `load_store()` drops invalid entries (or resets `_data` to an empty v1 dictionary) and flags `_last_load_recovered = true` instead of halting startup. `_is_better_entry()` blocks unverified scores from overwriting `VERIFIED` records.
   - **Static-host isolation & fetch errors (`coi_serviceworker.js`, `prepare_github_pages.py`):** Multi-threaded Godot WebAssembly requires `SharedArrayBuffer`, which browsers gate behind `COOP: same-origin` and `COEP: require-corp` headers. For static hosts like GitHub Pages that cannot set custom HTTP headers, `prepare_github_pages.py` verifies `.wasm`, `.pck`, and `index.html` `<head>` presence—using a plain `try/except Exception` block in `main()` to print `[PAGES] FAIL` to `stderr` and exit `1` on missing artifacts—and injects `coi-serviceworker.js`. The service worker intercepts `fetch` requests to attach `COOP`/`COEP`/`CORP` headers; on a network drop, its `.catch()` logs `[COI-SW] Fetch failed` and rethrows the error. On registration, basic `try/catch` blocks wrap `window.sessionStorage` (`dr_coi_reloaded`) so restricted browser privacy modes do not throw uncaught exceptions while preventing infinite page-reload loops.
   - **Browser clipboard & QA bridge (`web_bridge.gd`, `server.mjs`):** When browser permissions block `navigator.clipboard.writeText` or `readText` inside the WebGL canvas, Promise `.catch()` handlers open a fallback DOM `<textarea>` overlay for manual copy/paste. `window.__dead_reckoning_qa` methods wrap `JSON.parse()` in basic `try/catch` blocks returning `{ ok: false, raw }` on malformed JSON, and `tests/playwright/server.mjs` resolves requested URLs against `WEB_DIR` to return HTTP `403` on path-traversal inputs. Also, `tools/lint_filenames.py` uses a basic `try/except OSError` around `git status` so filename linting still runs when `git` is absent.

## Deployment & Execution

- **GitHub Pages Static Deployment (`.github/workflows/deploy_pages.yml`):** Triggered on pushes to `main` or `workflow_dispatch`. The workflow lints repository filenames (`python3 tools/lint_filenames.py`), runs the Tier 1 headless test gate, exports the `"Web"` preset (`build/web/index.html`) via headless Godot `4.7.1-stable`, runs `python3 tools/web/prepare_github_pages.py build/web` to bundle `coi-serviceworker.js` and `.nojekyll`, and deploys `build/web` to GitHub Pages.
- **Headless CLI & CI Test Suites (`.github/workflows/ci.yml`):** Executed on Ubuntu 24.04 with zero display-server dependencies:
  - **Tier 1 Gate (every push/PR):** `godot --headless --path . --script res://tests/tier1/run_tier1.gd` and `res://tests/playwright/headless_baseline.gd`.
  - **Tier 3 SDET Gate (every push/PR):** `godot --headless --path . --script res://tests/tier3/run_tier3.gd`.
  - **Tier 2 Oracle & Fuzzer (`workflow_dispatch`):** `godot --headless --path . --script res://tests/tier2/run_tier2.gd`.
  - **Playwright Web E2E (`workflow_dispatch`):** `npm run test:e2e` inside `tests/playwright/`.
- **Local Execution:** Open `project.godot` in Godot `4.7.1-stable` (`res://scenes/ui/main_ui.tscn`), or export the `"Web"` preset to `build/web/index.html` and run `node tests/playwright/server.mjs` to serve the isolated WebAssembly build at `http://127.0.0.1:4173`.