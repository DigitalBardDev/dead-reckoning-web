import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { test, expect } from "@playwright/test";
import { GamePage } from "./game_page.js";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

interface HeadlessBaseline {
  level_id: string;
  seed: number;
  mode: "autopilot";
  script: string;
  status: string;
  display_status: string;
  liftoff_state: string;
  tick: number;
  score: number;
  fuel: number;
  hull_damage: number;
  hash: string;
  run_hash: string;
  verification_verdict: string;
}

function loadHeadlessBaseline(): HeadlessBaseline {
  const baselinePath = path.resolve(
    process.env.DR_BASELINE_JSON ||
      path.join(__dirname, "..", "..", "build", "headless_baseline.json")
  );
  if (!fs.existsSync(baselinePath)) {
    throw new Error(
      `Missing headless baseline JSON at ${baselinePath}. Run 'godot --headless --path . --script res://tests/playwright/headless_baseline.gd' first.`
    );
  }
  return JSON.parse(fs.readFileSync(baselinePath, "utf-8")) as HeadlessBaseline;
}

test.describe("Dead Reckoning Web E2E (COOP/COEP + Headless Parity + Score Verification)", () => {
  test("boots isolated WASM cleanly, matches headless Level 1 score/ticks/hash, and verifies score", async ({
    page,
  }) => {
    // Arrange
    const baseline = loadHeadlessBaseline();
    const game = new GamePage(page);

    // Act
    await game.goto();
    const isolated = await game.isCrossOriginIsolated();
    await game.waitUntilQaReady();

    // Verify invalid script rejection contract before loading valid script
    const badLoad = await game.loadScript("fn on_tick() {\n  let broken = +\n}");
    const goodLoad = await game.loadScript(baseline.script);
    const startRes = await game.startRun(baseline.level_id, baseline.seed, baseline.mode);
    const result = await game.waitForRunFinished();
    const verification = await game.verifyScore();

    // Assert
    expect(isolated, "Chromium must run with crossOriginIsolated === true (COOP/COEP)").toBe(true);
    expect(game.consoleErrors, "Zero browser console.error messages expected").toEqual([]);
    expect(game.pageErrors, "Zero uncaught browser pageerror exceptions expected").toEqual([]);

    expect(badLoad.ok, "Invalid DSL script must be rejected by QA load_script").toBe(false);
    expect(goodLoad.ok, "Valid starter autopilot script must compile cleanly").toBe(true);
    expect(startRes.ok, "Deterministic autopilot run must start cleanly").toBe(true);

    expect(result.status).toBe(baseline.status);
    expect(result.display_status).toBe(baseline.display_status);
    expect(result.level_id).toBe(baseline.level_id);
    expect(result.seed).toBe(baseline.seed);
    expect(result.fault_count).toBe(0);
    expect(result.score).toBe(baseline.score);
    expect(result.tick).toBe(baseline.tick);
    expect(result.run_hash).toBe(baseline.run_hash);

    expect(result.verification?.verdict).toBe("VERIFIED");
    expect(verification.verdict).toBe("VERIFIED");
    expect(verification.verified).toBe(true);
  });
});
