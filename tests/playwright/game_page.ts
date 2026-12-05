import { Page } from "@playwright/test";

export interface QaLoadResult {
  ok: boolean;
  errors?: Array<{ line: number; message: string }>;
}

export interface QaStartResult {
  ok: boolean;
  error?: string;
  errors?: Array<{ line: number; message: string }>;
}

export interface QaRunResult {
  ready: boolean;
  level_id: string;
  seed: number;
  mode: string;
  status: string;
  display_status: string;
  tick: number;
  score: number;
  fuel: number;
  hull_damage: number;
  hash: string;
  fault_count: number;
  score_breakdown: {
    precision_pts: number;
    fuel_pts: number;
    time_pts: number;
    damage_penalty: number;
    raw: number;
    final_score: number;
  };
}

export class GamePage {
  readonly page: Page;
  readonly consoleErrors: string[] = [];
  readonly pageErrors: string[] = [];

  constructor(page: Page) {
    this.page = page;
    this.page.on("console", (msg) => {
      if (msg.type() === "error") {
        this.consoleErrors.push(msg.text());
      }
    });
    this.page.on("pageerror", (err) => {
      this.pageErrors.push(err.message);
    });
  }

  async goto(): Promise<void> {
    await this.page.goto("/", { waitUntil: "domcontentloaded" });
    await this.page.locator("canvas").first().waitFor({ state: "visible", timeout: 45_000 });
  }

  async isCrossOriginIsolated(): Promise<boolean> {
    return this.page.evaluate(() => Boolean(window.crossOriginIsolated));
  }

  async waitUntilQaReady(timeoutMs = 60_000): Promise<void> {
    await this.page.waitForFunction(
      () => {
        const qa = (window as unknown as Record<string, unknown>).__dead_reckoning_qa as
          | { is_ready?: () => boolean }
          | undefined;
        return Boolean(qa && typeof qa.is_ready === "function" && qa.is_ready() === true);
      },
      undefined,
      { timeout: timeoutMs }
    );
  }

  async loadScript(source: string): Promise<QaLoadResult> {
    return this.page.evaluate((src) => {
      const qa = (window as unknown as Record<string, unknown>).__dead_reckoning_qa as {
        load_script: (s: string) => QaLoadResult;
      };
      return qa.load_script(src);
    }, source);
  }

  async startRun(levelId: string, seed: number, mode: "manual" | "autopilot"): Promise<QaStartResult> {
    return this.page.evaluate(
      ({ lvl, s, m }) => {
        const qa = (window as unknown as Record<string, unknown>).__dead_reckoning_qa as {
          start_run: (l: string, seedVal: number, runMode: string) => QaStartResult;
        };
        return qa.start_run(lvl, s, m);
      },
      { lvl: levelId, s: seed, m: mode }
    );
  }

  async getResult(): Promise<QaRunResult> {
    const rawJson = await this.page.evaluate(() => {
      const qa = (window as unknown as Record<string, unknown>).__dead_reckoning_qa as {
        get_result: () => string;
      };
      return qa.get_result();
    });
    return JSON.parse(rawJson) as QaRunResult;
  }

  async waitForRunFinished(timeoutMs = 90_000): Promise<QaRunResult> {
    await this.page.waitForFunction(
      () => {
        const qa = (window as unknown as Record<string, unknown>).__dead_reckoning_qa as
          | { get_result?: () => string }
          | undefined;
        if (!qa || typeof qa.get_result !== "function") {
          return false;
        }
        try {
          const parsed = JSON.parse(qa.get_result()) as { status?: string; tick?: number };
          return (
            parsed.status === "LANDED" ||
            parsed.status === "DESTROYED" ||
            parsed.status === "ABORTED"
          );
        } catch {
          return false;
        }
      },
      undefined,
      { timeout: timeoutMs }
    );
    return this.getResult();
  }
}
