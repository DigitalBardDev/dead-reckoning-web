# AGENTS.md — Universal Engineering & QA Standards

## Core Principles
- **Modularity & Minimal Diffs:** Keep functions small, single-responsibility, and decoupled. Change only what is required for the task—no unrequested refactors, style churn, or speculative features.
- **F.I.R.S.T. Testing:** Every automated test must be **F**ast, **I**ndependent, **R**epeatable, **S**elf-Validating, and **T**imely.
- **AAA Structure:** Organize every test clearly into **Arrange**, **Act**, and **Assert**.

## Anti-Slop & Integrity Rules (Non-Negotiable)
1. **Never Fake a Pass:** NEVER weaken assertions, skip/disable failing tests, mock away the code under test, or catch-and-ignore errors just to turn a run green. Fix the root cause or report the failure clearly.
2. **Fail Loudly:** No silent error swallowing (no empty `catch {}` or bare `except: pass`). CLI scripts, validators, and CI checks must emit clear error messages and exit with a non-zero status code on failure.
3. **No Placeholders or Dead Code:** Do not leave `TODO` stubs, half-wired functions, unused imports, or commented-out blocks behind.
4. **No Agent Meta-References:** Never reference `AGENTS.md`, `dead_reckoning_spec_v1.4.md`, prompts, or AI instructions inside code comments, commit messages, or public `README.md` files.

## Architecture & Separation of Concerns
5. **Isolate Responsibilities:** Keep layers strictly separated:
   - **I/O & External Clients** (API calls, DB queries, file readers): Return typed/structured data only. No test assertions here.
   - **Core Logic & Validators:** Pure, deterministic functions and strict schema/contract validators where possible.
   - **Tests & Specs:** Contain Arrange–Act–Assert flows and assertions only. Do not bury business logic or raw setup boilerplate inside test files.
6. **Validate Contracts & Negative Paths:** Never test only the "happy path" (e.g., checking only HTTP `200` or "script ran without crashing"). Validate data shapes/schemas at boundaries and explicitly test malformed inputs, missing required fields, permission denials, and failure states.

## Reliability & Test Discipline
7. **Zero Arbitrary Sleeps:** NEVER use fixed waits (`sleep()`, `setTimeout`, `waitForTimeout()`). Use deterministic readiness checks, active polling loops with timeouts, or event-driven waits.
8. **Strict Test Isolation:** Tests must never depend on execution order or leftover state from another test. Generate isolated test data/temp directories per test and clean them up in `finally` / fixture teardowns so runs are repeatable and parallel-safe.
9. **UI Selectors (When Applicable):** If writing browser/UI tests, isolate all selectors inside Page Objects and prefer accessible locators (role, label, text, test ID) over fragile CSS chains or XPath.

## Security, Dependencies & Cross-Platform Safety
10. **Zero Hardcoded Secrets or Machine Paths:** Never commit credentials, tokens, service account keys, or hardcoded local paths (e.g., `C:\Users\...`). Read config from environment variables (`.env` locally, CI env/secrets in GitHub Actions) and maintain a committed `.env.example` with safe dummy values.
11. **Pinned Versions:** Pin container images (no `:latest`), CI action versions, and dependency lockfiles for reproducible builds.
12. **Cross-Platform Safety (Windows Dev -> Linux CI):** Enforce `LF` line endings (`.gitattributes`), use OS-agnostic path joins (`path.join`, `pathlib.Path`), and write scripts/commands that run cleanly in both PowerShell and Bash.

## Definition of Done
13. **Verify Before Reporting:** Run the repository's actual linter, typechecker, and test/QA suite before declaring a task complete. Report the exact commands executed and their real outcomes—never assume a pass without running it.

## Project-Specific Overrides (Dead Reckoning)
14. **Locked Spec Authority (`docs/dead_reckoning_spec_v1.4.md`):** Treat `docs/dead_reckoning_spec_v1.4.md` as the strict scope and architecture boundary. Do NOT add post-prototype features (block-coding learning mode, >3 levels, online leaderboards, or third-party physics GDExtensions).
15. **Pure-GDScript VM Isolation (`core/vm/`):** The custom DSL compiler and bytecode VM must remain 100% pure GDScript with zero scene-tree/Node dependencies, scalar-only types (`float`, `bool`), enforced compile/gas/stack caps, and atomic tick rollback + thruster zeroing on any runtime fault (`NaN`, `Inf`, div-by-zero, gas/stack limit).
16. **Determinism & Snake_Case Enforcement:** All files and directories must use lowercase `snake_case`. All simulation randomness must use an isolated per-run `RandomNumberGenerator` seeded from `{ seed }`—never global `randf()`/`randi()` calls.
17. **Godot 4 Web & Headless Parity:** Target Compatibility (WebGL 2.0) renderer with multi-threaded `SharedArrayBuffer` (`COOP: same-origin`, `COEP: require-corp`). Headless CLI test runners (`godot --headless`) must run cleanly with zero display server dependencies and exit non-zero on any failure.