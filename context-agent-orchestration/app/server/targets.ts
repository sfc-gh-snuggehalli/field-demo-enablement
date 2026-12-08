// Agent targets the composer can pick, and the persona PATs the presenter can switch between.
//
// "named" targets run on the named-agent endpoint (client.agent.runData / runVersion), so the
// profile's agent_router, the agent's own tools and its grants are what the user gets. Named runs
// take no per-request tools, instructions or model, so the browser tools are not sent.
// "lite" targets hydrate the named agent's spec and run it on the lite endpoint with the browser
// tools merged in (server/agent.ts buildBody), which lets the agent drive the Meridian Console.
//
// Override the list with AGENT_TARGETS (JSON array of AgentTarget). `version` is a version name
// or alias created by lab/deploy_agents.py (ADD VERSION + SET ALIAS).
import { existsSync, readFileSync } from "node:fs";
import type { AgentTargetInfo } from "../shared/protocol";
import { config } from "./config";

export interface AgentTarget extends AgentTargetInfo {
  name: string;
  version?: string;
  kind: "named" | "lite";
}

const DEFAULT_TARGETS: AgentTarget[] = [
  { id: "profile", label: "Meridian profile", group: "Profile", name: "MERIDIAN_PROFILE", version: "P2_EXPLICIT", kind: "named" },
  { id: "profile-p1", label: "Profile, thin routing (P1)", group: "Profile", name: "MERIDIAN_PROFILE", version: "P1_THIN", kind: "named" },
  { id: "mi-v4", label: "Merchant Intelligence V4", group: "Merchant Intelligence", name: "MERCHANT_INTELLIGENCE_AGENT", version: "V4_INSTRUCTIONS", kind: "named" },
  { id: "mi-v3", label: "Merchant Intelligence V3 (+ Cortex Sense)", group: "Merchant Intelligence", name: "MERCHANT_INTELLIGENCE_AGENT", version: "V3_SENSE", kind: "named" },
  { id: "mi-v2", label: "Merchant Intelligence V2 (+ ontology)", group: "Merchant Intelligence", name: "MERCHANT_INTELLIGENCE_AGENT", version: "V2_ONTOLOGY", kind: "named" },
  { id: "mi-v1", label: "Merchant Intelligence V1 (governed SV)", group: "Merchant Intelligence", name: "MERCHANT_INTELLIGENCE_AGENT", version: "V1_GOVERNED_SV", kind: "named" },
  { id: "mi-v0", label: "Merchant Intelligence V0 (wide SV)", group: "Merchant Intelligence", name: "MERCHANT_INTELLIGENCE_AGENT", version: "V0_WIDE_SV", kind: "named" },
  { id: "mi-console", label: "Merchant Intelligence + console tools", group: "Embedded", name: "MERCHANT_INTELLIGENCE_AGENT", kind: "lite" },
];

let cached: AgentTarget[] | undefined;

export function targets(): AgentTarget[] {
  if (cached) return cached;
  const raw = process.env.AGENT_TARGETS;
  const list: AgentTarget[] = raw ? JSON.parse(raw) : DEFAULT_TARGETS;
  for (const t of list) {
    if (!/^[A-Za-z0-9_-]{1,40}$/.test(t.id) || !/^[A-Za-z0-9_$]{1,255}$/.test(t.name) || (t.version && !/^[A-Za-z0-9_$]{1,255}$/.test(t.version))) {
      throw new Error(`invalid AGENT_TARGETS entry: ${JSON.stringify(t)}`);
    }
  }
  return (cached = list);
}

export function defaultTargetId(): string {
  return process.env.DEFAULT_TARGET || targets()[0].id;
}

/** Unknown ids fall back to the default target; the browser never names an agent directly. */
export function resolveTarget(id?: string): AgentTarget {
  const all = targets();
  return all.find((t) => t.id === id) ?? all.find((t) => t.id === defaultTargetId()) ?? all[0];
}

export function targetKey(t: AgentTarget): string {
  const cfg = config();
  return `${cfg.agentDatabase}.${cfg.agentSchema}.${t.name}${t.version ? `!${t.version}` : ""}`;
}

// ------------------------------------------------------------------ personas

/** PERSONA_PAT_FILES="EXEC=/path/exec.pat,CSM=/path/csm.pat,PARTNER_MGR=/path/pm.pat" (local only).
 *  Each file holds a PAT for a persona user whose DEFAULT_ROLE carries that persona's grants. In
 *  App Runtime the signed-in user (caller's rights) is the persona, so no switch is offered. */
function personaFiles(): Record<string, string> {
  const out: Record<string, string> = {};
  for (const part of (process.env.PERSONA_PAT_FILES ?? "").split(",")) {
    const [k, v] = part.split("=").map((s) => s?.trim());
    if (k && v && /^[A-Z0-9_]{1,40}$/.test(k)) out[k] = v;
  }
  return out;
}

export function personas(): string[] {
  return Object.entries(personaFiles())
    .filter(([, f]) => existsSync(f))
    .map(([k]) => k);
}

/** The persona's PAT, or undefined for the presenter's own credentials. */
export function personaPat(persona?: string): string | undefined {
  if (!persona) return undefined;
  const f = personaFiles()[persona];
  return f && existsSync(f) ? readFileSync(f, "utf8").trim() : undefined;
}
