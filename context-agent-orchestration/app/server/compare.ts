// Live console actions: Compare paths (three front doors at once) and Ask live (Eval scorecard).
// Both run in the app server (./livePaths.ts) with the caller's credentials, so they work in App
// Runtime and locally. Runs are slow (up to a few minutes) and spend tokens, so one at a time; set
// COMPARE_PATHS_ENABLED=false to turn them off.
import { askLive as runAskLive, comparePaths as runCompare, LIVE_TARGETS, type Who } from "./livePaths";

export { LIVE_TARGETS };
let inFlight = false;

export interface LabResult {
  status: number;
  body: unknown;
}

export function compareEnabled(): boolean {
  return process.env.COMPARE_PATHS_ENABLED !== "false";
}

async function guarded(work: () => Promise<unknown>): Promise<LabResult> {
  if (!compareEnabled()) return { status: 501, body: { error: "Live runs are turned off (COMPARE_PATHS_ENABLED=false)." } };
  if (inFlight) return { status: 429, body: { error: "A live run is already in progress; wait for it to finish." } };
  inFlight = true;
  try {
    return { status: 200, body: await work() };
  } catch (e: any) {
    return { status: 502, body: { error: e?.message ?? String(e) } };
  } finally {
    inFlight = false;
  }
}

export function comparePaths(question: string, who: Who): Promise<LabResult> {
  return guarded(() => runCompare(question, who));
}

export function askLive(question: string, variants: string[], who: Who): Promise<LabResult> {
  return guarded(() => runAskLive(question, variants, who));
}
