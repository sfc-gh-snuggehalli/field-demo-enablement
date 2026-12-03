// npm run spike: live checks of the named-agent path the app relies on (run after demo.sh agents).
//  1. Profile alias run (client.agent.runVersion, background) streams through client.runs.stream
//     and emits an agent_router tool_use with input.subagent_name.
//  2. A Merchant Intelligence alias resolves on the REST versions path (aliases from deploy_agents.py).
//  3. client.feedback.send accepts thumbs on the profile.
//  4. Each persona PAT in PERSONA_PAT_FILES can run the profile (and is refused nothing it should have).
// Prints one PASS/FAIL line per check and exits non-zero on any failure.
import { loadEnv } from "../server/env";
import { agentClient } from "../server/auth";
import { config } from "../server/config";
import { personas, resolveTarget } from "../server/targets";

loadEnv();
const cfg = config();
const ref = (name: string) => ({ database: cfg.agentDatabase, schema: cfg.agentSchema, name });
let failed = 0;
const report = (ok: boolean, label: string, detail = "") => {
  if (!ok) failed++;
  console.log(`${ok ? "PASS" : "FAIL"}  ${label}${detail ? `  (${detail})` : ""}`);
};

async function runOnce(targetId: string, question: string, persona?: string) {
  const t = resolveTarget(targetId);
  const client = agentClient(undefined, persona);
  const threadId = String(((await client.threads.create({ origin_application: "meridian_assist" } as any)).responseBody as any).thread_id);
  const body: any = { messages: [{ role: "user", content: [{ type: "text", text: question }] }], thread_id: threadId, parent_message_id: "0", stream: false, background: true };
  const kick: any = t.version ? await client.agent.runVersion({ ...ref(t.name), version: t.version }, body) : await client.agent.runData(ref(t.name), body);
  const routes: string[] = [];
  const warnings: string[] = [];
  let text = "";
  for await (const ev of client.runs.stream(String(kick.runId), { startingAfter: 0 }) as AsyncIterable<any>) {
    if (ev.event === "response.tool_use" && (ev.name === "agent_router" || ev.type === "agent_router")) routes.push(String(ev.input?.subagent_name ?? "?"));
    if (ev.event === "response.text.delta") text += ev.text ?? "";
    if (ev.event === "response.status" && /399569|not accessible/i.test(JSON.stringify(ev))) warnings.push(ev.message ?? ev.status);
    if (ev.event === "error") throw new Error(ev.message ?? "agent error");
  }
  return { threadId, routes, warnings, text };
}

async function main() {
  try {
    const r = await runOnce("profile", "How many active merchants did we have last month, and what is the open partner-sourced pipeline?");
    report(r.routes.length > 0, "profile alias run emits agent_router tool_use", r.routes.join(", ") || "no routing events");
    report(r.text.length > 0, "profile answer streamed", `${r.text.length} chars`);
    try {
      await agentClient().feedback.send(ref(resolveTarget("profile").name), { positive: true, feedback_message: "spike", thread_id: r.threadId });
      report(true, "feedback.send accepted");
    } catch (e: any) {
      report(false, "feedback.send accepted", `${e?.status ?? ""} ${e?.message}`);
    }
  } catch (e: any) {
    report(false, "profile alias run", `${e?.status ?? ""} ${e?.message}`);
  }
  try {
    const r = await runOnce("mi-v1", "What was net GMV last month?");
    report(r.text.length > 0, "Merchant Intelligence alias resolves on the REST versions path");
  } catch (e: any) {
    report(false, "Merchant Intelligence alias resolves on the REST versions path", `${e?.status ?? ""} ${e?.message}`);
  }
  for (const p of personas()) {
    try {
      const r = await runOnce("profile", "Which partners sourced the most new merchants this quarter?", p);
      report(r.text.length > 0, `persona ${p} can run the profile`, `routes: ${r.routes.join(", ") || "none"}${r.warnings.length ? `; skipped: ${r.warnings.length}` : ""}`);
    } catch (e: any) {
      report(false, `persona ${p} can run the profile`, `${e?.status ?? ""} ${e?.message}`);
    }
  }
  if (!personas().length) console.log("SKIP  personas (PERSONA_PAT_FILES not set or files missing)");
  process.exit(failed ? 1 : 0);
}

void main();
