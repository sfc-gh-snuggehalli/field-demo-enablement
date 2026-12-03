// Compare paths and Ask live, run in the app server itself (no lab Python), so they work in App
// Runtime as well as locally. Same three paths as ../lab/compare_paths.py:
//  - agent_api:   the profile (P2_EXPLICIT) over the Agent REST API; Snowflake routes (agent_router)
//  - profile_mcp: a host model calling the profile MCP server (one tool); Snowflake routes
//  - domain_mcp:  a host model with the client routing skill calling the domain MCP server (five tools)
// The host model is Claude through the Cortex REST messages endpoint. Every call uses the caller's
// credentials (App Runtime caller token, or the persona PAT locally), so grants apply as in chat.
// Compare on App Runtime is the exception: the MCP endpoint rejects the session token, so when the
// app.yml secret `MCP_PAT` is mounted all three paths run with that persona PAT instead, sent to the
// account's public host through the EAI MERIDIAN_SNOWFLAKE_API_EAI (lab/app_compare_access.sql).
import { baseUrl, patBaseUrl, authHeaders, inSnowflakeRuntime, runtimeMcpCredential } from "./auth";
import { config } from "./config";
import { ROUTING_SKILL } from "./routingSkill";

export interface Who {
  callerToken?: string;
  persona?: string;
  /** A PAT that overrides both (Compare on App Runtime). */
  pat?: string;
}

export interface PathResult {
  answer: string;
  tools: string[];
  routes: string[];
  skipped: number | null;
  seconds: number;
  model_calls: number | null;
  error: string | null;
  /** Set instead of `error` when a path cannot run from this host by design (not a failure). */
  note?: string;
}

const HOST_MODEL = process.env.HOST_LLM_MODEL || "claude-sonnet-4-6";
const MAX_MODEL_CALLS = 5;
const TIMEOUT_MS = 6 * 60 * 1000;
const MCP_SERVERS = { profile: "MERIDIAN_PROFILE_MCP", domain: "MERIDIAN_DOMAIN_MCP" } as const;
const ASYNC_TOOL = /^(ASYNC_AGENT_RUN_STATUS|AGENT_RUN_RESULT|ASYNC_AGENT_RUN_CANCEL)$/;
const SYSTEM_PROMPT =
  "You are a helpful assistant with a connector to the user's company data. " +
  "Use the connector's tools for any question about the company's business or products, " +
  "and answer from what the tools return. Keep tables intact. If a tool says the user " +
  "is not entitled to something, tell them plainly and do not try to work around it.";

// Scorecard variant (version alias) -> agent. Anything else is rejected by the handler.
export const LIVE_TARGETS: Record<string, { agent: string; version: string }> = {
  V0_WIDE_SV: { agent: "MERCHANT_INTELLIGENCE_AGENT", version: "V0_WIDE_SV" },
  V1_GOVERNED_SV: { agent: "MERCHANT_INTELLIGENCE_AGENT", version: "V1_GOVERNED_SV" },
  V2_ONTOLOGY: { agent: "MERCHANT_INTELLIGENCE_AGENT", version: "V2_ONTOLOGY" },
  V3_SENSE: { agent: "MERCHANT_INTELLIGENCE_AGENT", version: "V3_SENSE" },
  V4_INSTRUCTIONS: { agent: "MERCHANT_INTELLIGENCE_AGENT", version: "V4_INSTRUCTIONS" },
  P1_THIN: { agent: "MERIDIAN_PROFILE", version: "P1_THIN" },
  P2_EXPLICIT: { agent: "MERIDIAN_PROFILE", version: "P2_EXPLICIT" },
};

/** The API root for this caller: PAT calls on App Runtime leave through the EAI (see auth.ts). */
const root = (who: Who) => (who.pat ? patBaseUrl() : baseUrl());
const short = (fqn: string) => fqn.split(".").pop() ?? fqn;
const secondsSince = (t0: number) => Math.round((Date.now() - t0) / 100) / 10;

async function headers(who: Who, accept: string): Promise<Record<string, string>> {
  return { ...(await authHeaders(who.callerToken, who.persona, who.pat)), "Content-Type": "application/json", Accept: accept };
}

/** Server-sent events as (event, data) pairs; data lines of one event are joined. */
async function* sse(res: Response): AsyncGenerator<{ event: string; data: string }> {
  const reader = res.body!.getReader();
  const dec = new TextDecoder("utf-8");
  let buf = "";
  let event = "message";
  let data: string[] = [];
  for (;;) {
    const { done, value } = await reader.read();
    buf += done ? "\n\n" : dec.decode(value, { stream: true });
    let i: number;
    while ((i = buf.indexOf("\n")) >= 0) {
      const line = buf.slice(0, i).replace(/\r$/, "");
      buf = buf.slice(i + 1);
      if (line === "") {
        if (data.length) yield { event, data: data.join("\n") };
        event = "message";
        data = [];
      } else if (line.startsWith("event:")) event = line.slice(6).trim();
      else if (line.startsWith("data:")) data.push(line.slice(5).trim());
    }
    if (done) return;
  }
}

async function failure(res: Response): Promise<Error> {
  const text = (await res.text().catch(() => "")).slice(0, 400);
  let msg = text;
  try {
    msg = JSON.parse(text).message ?? text;
  } catch {
    /* not JSON */
  }
  return new Error(`${res.status} ${msg}`);
}

/** One streamed agent :run, keeping only the final aggregated `response` event. */
async function runAgent(agent: string, version: string, question: string, who: Who): Promise<{ resp: any; ms: number }> {
  const c = config();
  const url = `${root(who)}/api/v2/databases/${c.agentDatabase}/schemas/${c.agentSchema}/agents/${agent}/versions/${version}:run`;
  const t0 = Date.now();
  const res = await fetch(url, {
    method: "POST",
    headers: await headers(who, "text/event-stream"),
    body: JSON.stringify({ messages: [{ role: "user", content: [{ type: "text", text: question }] }], stream: true }),
    signal: AbortSignal.timeout(TIMEOUT_MS),
  });
  if (!res.ok) throw await failure(res);
  let final: any;
  let error: string | undefined;
  for await (const { event, data } of sse(res)) {
    if (event === "response") final = JSON.parse(data);
    else if (event === "error") error = JSON.parse(data).message ?? data.slice(0, 400);
  }
  if (!final) throw new Error(error ?? "stream ended without a response event");
  return { resp: final, ms: Date.now() - t0 };
}

/** Answer text, agent_router routes and grant-skipped specialists from an agent response. */
function summarize(resp: any): { text: string; routes: string[]; skipped: number } {
  const text: string[] = [];
  const routes: string[] = [];
  for (const c of resp?.content ?? []) {
    if (c.type === "text") text.push(c.text ?? "");
    else if (c.type === "tool_use") {
      const tu = c.tool_use ?? c;
      if (tu.name === "agent_router" || tu.type === "agent_router") routes.push(tu.input?.subagent_name);
    }
  }
  const skipped = (resp?.warnings ?? []).filter((w: unknown) => JSON.stringify(w).includes("399569")).length;
  return { text: text.join("\n").trim(), routes: routes.filter(Boolean).map(short), skipped };
}

/** One MCP JSON-RPC call (Streamable HTTP; the reply may be JSON or an SSE stream). */
async function mcp(server: string, method: string, params: unknown, who: Who): Promise<any> {
  const c = config();
  const url = `${root(who)}/api/v2/databases/${c.agentDatabase}/schemas/${c.agentSchema}/mcp-servers/${server}`;
  const id = Date.now();
  const res = await fetch(url, {
    method: "POST",
    headers: await headers(who, "application/json, text/event-stream"),
    body: JSON.stringify({ jsonrpc: "2.0", id, method, ...(params ? { params } : {}) }),
    signal: AbortSignal.timeout(TIMEOUT_MS),
  });
  if (!res.ok) throw await failure(res);
  let msg: any;
  if ((res.headers.get("content-type") ?? "").includes("text/event-stream")) {
    for await (const { data } of sse(res)) {
      if (data === "[DONE]") break;
      try {
        const m = JSON.parse(data);
        if (m.id === id && ("result" in m || "error" in m)) msg = m;
      } catch {
        /* keep-alive or progress */
      }
    }
  } else msg = await res.json();
  if (!msg) throw new Error(`${method}: stream closed without a result`);
  if (msg.error) throw new Error(`${method}: ${msg.error.message ?? JSON.stringify(msg.error)}`.slice(0, 400));
  return msg.result;
}

/** A CORTEX_AGENT_RUN tool result: the agent's whole response as JSON in one text block. Over MCP
 * the content holds only the final text; the specialists a profile ran are in metadata.usage. */
function agentToolResult(result: any): { answer: string; subagents: string[] } {
  const raw = (result?.content ?? []).filter((b: any) => b.type === "text").map((b: any) => b.text).join("\n");
  try {
    const body = JSON.parse(raw);
    const answer = (body.content ?? []).filter((b: any) => b.type === "text").map((b: any) => b.text).join("\n").trim();
    const subagents = (body.metadata?.usage?.subagents ?? []).map((s: any) => s?.subagent_name).filter(Boolean).map(short);
    return { answer: answer || raw, subagents };
  } catch {
    return { answer: raw, subagents: [] };
  }
}

/** One user turn of a host model calling an MCP server's tools. */
async function hostTurn(server: string, question: string, who: Who, skill: string): Promise<PathResult> {
  const t0 = Date.now();
  const list = await mcp(server, "tools/list", undefined, who);
  // The agent tools can run in the background (return a run_id, then poll). The host waits in the
  // call instead, so the polling tools and the `background` flag are hidden: with them the model
  // spends its model calls polling a run that is still going.
  const tools = (list?.tools ?? [])
    .filter((t: any) => !ASYNC_TOOL.test(t.name))
    .map((t: any) => {
      const schema = structuredClone(t.inputSchema ?? { type: "object", properties: {} });
      if (schema.properties) delete schema.properties.background;
      if (Array.isArray(schema.required)) schema.required = schema.required.filter((r: string) => r !== "background");
      return { name: t.name, description: t.description ?? "", input_schema: schema };
    });
  const messages: any[] = [{ role: "user", content: question }];
  const calls: string[] = [];
  const routes: string[] = [];
  let modelCalls = 0;
  while (modelCalls < MAX_MODEL_CALLS) {
    modelCalls++;
    const res = await fetch(`${root(who)}/api/v2/cortex/v1/messages`, {
      method: "POST",
      headers: { ...(await headers(who, "application/json")), "anthropic-version": "2023-06-01" },
      body: JSON.stringify({ model: HOST_MODEL, max_tokens: 2048, system: SYSTEM_PROMPT + (skill ? "\n\n" + skill : ""), tools, messages }),
      signal: AbortSignal.timeout(TIMEOUT_MS),
    });
    if (!res.ok) throw await failure(res);
    const blocks: any[] = (await res.json()).content ?? [];
    messages.push({ role: "assistant", content: blocks });
    const uses = blocks.filter((b) => b.type === "tool_use");
    if (!uses.length) {
      const answer = blocks.filter((b) => b.type === "text").map((b) => b.text).join("\n").trim();
      return { answer, tools: calls, routes: [...new Set(routes)], skipped: null, seconds: secondsSince(t0), model_calls: modelCalls, error: null };
    }
    const results = [];
    for (const tu of uses) {
      calls.push(tu.name);
      let content: string;
      let isError = false;
      try {
        const { background: _bg, ...args } = (tu.input ?? {}) as Record<string, unknown>;
        const r = await mcp(server, "tools/call", { name: tu.name, arguments: args }, who);
        const parsed = agentToolResult(r);
        routes.push(...parsed.subagents);
        content = parsed.answer || "[no text in agent response]";
        isError = Boolean(r?.isError);
      } catch (e: any) {
        content = `Tool call failed: ${String(e?.message ?? e).slice(0, 1500)}`;
        isError = true;
      }
      results.push({ type: "tool_result", tool_use_id: tu.id, content, is_error: isError });
    }
    messages.push({ role: "user", content: results });
  }
  return { answer: `[stopped: the model kept calling tools after ${MAX_MODEL_CALLS} model calls]`, tools: calls, routes: [...new Set(routes)], skipped: null, seconds: secondsSince(t0), model_calls: modelCalls, error: null };
}

async function viaAgentApi(question: string, who: Who): Promise<PathResult> {
  const { resp, ms } = await runAgent("MERIDIAN_PROFILE", "P2_EXPLICIT", question, who);
  const s = summarize(resp);
  return { answer: s.text, tools: s.routes.map(() => "agent_router"), routes: s.routes, skipped: s.skipped, seconds: Math.round(ms / 100) / 10, model_calls: null, error: resp?.error ?? null };
}

/** One failed path must not hide the other two. */
async function safe(work: () => Promise<PathResult>): Promise<PathResult> {
  const t0 = Date.now();
  try {
    return await work();
  } catch (e: any) {
    let msg = String(e?.message ?? e);
    // lab/access.sql grants the domain MCP to EXEC only; other personas get the profile MCP.
    if (/does not exist or not authorized/i.test(msg)) msg = "Not granted to this persona: no USAGE on this MCP server (lab/access.sql).";
    const base = { answer: "", tools: [], routes: [], skipped: null, model_calls: null, seconds: secondsSince(t0) };
    // On App Runtime the MCP endpoint rejects the app's session token (the Agent API accepts it), so
    // the MCP paths only run where the caller signs in with a PAT or OAuth: demo.sh app or an MCP client.
    if (inSnowflakeRuntime() && /not authorized for this endpoint/i.test(msg)) {
      return { ...base, error: null, note: MCP_ON_RUNTIME };
    }
    return { ...base, error: msg.slice(0, 400) };
  }
}

const MCP_ON_RUNTIME =
  "Not available from the deployed app: the MCP endpoint does not accept the App Runtime session token. " +
  "Set it up with lab/app_compare_access.sql and `bash demo.sh pat` (secret MERIDIAN_MCP_PAT), then redeploy; or run `bash demo.sh app`.";

export async function comparePaths(question: string, who: Who) {
  // One identity for all three paths, so the comparison differs only in the path.
  const cred = runtimeMcpCredential();
  const as: Who = cred ? { pat: cred.pat } : who;
  const [agent_api, profile_mcp, domain_mcp] = await Promise.all([
    safe(() => viaAgentApi(question, as)),
    safe(() => hostTurn(MCP_SERVERS.profile, question, as, "")),
    safe(() => hostTurn(MCP_SERVERS.domain, question, as, ROUTING_SKILL)),
  ]);
  return { question, persona: who.persona ?? null, runAs: cred?.user ?? null, paths: { agent_api, profile_mcp, domain_mcp } };
}

/** Several versions at once; one failed run comes back as its own error, not a failed request. */
export async function askLive(question: string, variants: string[], who: Who) {
  const runs = await Promise.all(
    variants.map(async (variant) => {
      const t = LIVE_TARGETS[variant];
      try {
        const { resp, ms } = await runAgent(t.agent, t.version, question, who);
        const s = summarize(resp);
        return { variant, ms, routes: s.routes, skipped: s.skipped, answer: s.text, error: resp?.error ?? null };
      } catch (e: any) {
        return { variant, error: String(e?.message ?? e).slice(0, 400) };
      }
    }),
  );
  return { question, persona: who.persona ?? null, runs };
}
