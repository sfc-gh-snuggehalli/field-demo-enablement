// Framework-neutral Fetch-API handlers: dispatch(Request) => Promise<Response>.
// Express (server/express.ts) and Next.js (app-runtime/app/api/[...path]/route.ts) are
// thin adapters over this one function.
import type { ChatRequest, ConversationRecord, FeedbackRequest, PublicConfig } from "../shared/protocol";
import { AgentUnavailableError, agentSpec, resumeRun, runAgent, splitAgent } from "./agent";
import { getAccount, listAccounts, questionScorecard, saveFeedback, scorecard } from "./console";
import { askLive, compareEnabled, comparePaths, LIVE_TARGETS } from "./compare";
import { defaultTargetId, personas, resolveTarget, targets } from "./targets";
import { agentClient } from "./auth";
import { config } from "./config";
import { historyStore, validId } from "./history";
import { bindMcp, hasMcpCredential, setMcpCredential } from "./mcp";
import { resolveUser, type ResolvedUser } from "./identity";
import { log, logPrompts, requestId } from "./log";
import { rateLimit } from "./ratelimit";
import { cancelRun, createRun, getRun, sseResponse, type Run } from "./runs";
import { persistRun, runStore } from "./runstore";
import { fileResponse } from "./files";
import { runStudio, studioApprove, studioFile } from "./studio";

/** Headers on every API response (HTML pages get CSP from server/security.ts). */
const API_HEADERS = { "X-Content-Type-Options": "nosniff", "Referrer-Policy": "no-referrer", "Cache-Control": "no-store" };

const json = (body: unknown, status = 200, extra: Record<string, string> = {}) => new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json", ...API_HEADERS, ...extra } });
const notFound = () => json({ error: "not found" }, 404);

const g = globalThis as unknown as { __meridianDraining?: boolean };
export const setDraining = (v: boolean) => void (g.__meridianDraining = v);

export function publicConfig(user: ResolvedUser): PublicConfig {
  const cfg = config();
  return {
    brand: cfg.brand,
    user: { name: user.name, source: user.source },
    powerModeEnabled: cfg.powerModeEnabled,
    studioEnabled: !!cfg.cocoRunnerUrl,
    historyStore: cfg.historyStore,
    agent: `${cfg.agentDatabase}.${cfg.agentSchema}.${cfg.agentName}`,
    powerAgent: `${cfg.agentDatabase}.${cfg.agentSchema}.${cfg.powerAgentName}`,
    targets: targets().map(({ id, label, group, kind }) => ({ id, label, group, kind })),
    defaultTarget: defaultTargetId(),
    personas: personas(),
  };
}

async function body<T>(req: Request): Promise<T> {
  return (await req.json()) as T;
}

/** Owner-scoped run lookup: this process first, then the persisted record (restart / other
 *  instance), which is resumed from the upstream run stream. */
async function findRun(id: string, owner: string, after: number, callerToken?: string): Promise<Run | undefined> {
  const local = getRun(id, owner);
  if (local) return local;
  const rec = await runStore().get(id).catch(() => undefined);
  if (!rec || rec.owner !== owner || !rec.upstreamRunId) return undefined;
  return getRun(id, owner) ?? resumeRun(rec, after, callerToken);
}

export async function dispatch(req: Request): Promise<Response> {
  const started = Date.now();
  const rid = requestId(req.headers.get("x-request-id"));
  const url = new URL(req.url);
  const path = url.pathname.replace(/\/+$/, "");
  const method = req.method.toUpperCase();
  let owner = "anonymous";
  let res: Response;
  try {
    res = await route(req, url, path, method, rid, (o) => (owner = o));
  } catch (e: any) {
    log("error", "handler error", { rid, path, method, error: e?.message });
    res = json({ error: "server error", requestId: rid }, 500);
  }
  res.headers.set("X-Request-Id", rid);
  if (path !== "/api/health") log("info", "request", { rid, method, path: path.replace(/[0-9a-f-]{36}/g, ":id"), status: res.status, ms: Date.now() - started, user: owner });
  return res;
}

async function route(req: Request, url: URL, path: string, method: string, rid: string, setOwner: (o: string) => void): Promise<Response> {
  if (path === "/api/health") return json({ ok: true, draining: !!g.__meridianDraining }, g.__meridianDraining ? 503 : 200);

  const user = resolveUser(req);
  if (config().requireAuth && !user.name) return json({ error: "authentication required" }, 401);
  const owner = user.name ?? "anonymous";
  setOwner(owner);

  if (path === "/api/config" && method === "GET") return json(publicConfig(user));

  if (path === "/api/chat" && method === "POST") {
    if (g.__meridianDraining) return json({ error: "server is shutting down; retry" }, 503, { "Retry-After": "2" });
    const rl = rateLimit(owner);
    if (!rl.ok) return json({ error: "rate limited", retryAfterSeconds: rl.retryAfterS }, 429, { "Retry-After": String(rl.retryAfterS) });
    const chat = await body<ChatRequest>(req);
    if (!validId(chat.conversationId) || !Array.isArray(chat.content) || !chat.content.length) return json({ error: "bad request" }, 400);
    if (chat.mode === "studio" && !config().cocoRunnerUrl) return json({ error: "studio disabled" }, 400);
    if (chat.mode === "power" && !config().powerModeEnabled) chat.mode = "assist";
    if (chat.persona && !personas().includes(chat.persona)) return json({ error: "unknown persona" }, 400);
    const target = resolveTarget(chat.target);
    chat.target = target.id;
    // Legacy clients may still send MCP auth headers inline: store them, never forward them.
    chat.mcp = (chat.mcp ?? []).map(({ authHeader, ...c }) => {
      if (authHeader) setMcpCredential(owner, c.id, authHeader);
      return c;
    });
    if (logPrompts()) log("debug", "chat prompt", { rid, prompt: chat.content });
    if (chat.mode === "power" || (chat.mode === "assist" && target.kind === "lite")) {
      // Lite path: fail fast with a clear 503 when the agent cannot be described (dropped, no grant).
      // Named runs report the same problem as an error event from the run itself.
      const name = chat.mode === "power" ? config().powerAgentName : target.name;
      try {
        await agentSpec(agentClient(user.callerToken, chat.persona), name);
      } catch (e) {
        if (e instanceof AgentUnavailableError) return json({ error: e.message, requestId: rid }, 503);
        throw e;
      }
    }
    const run = createRun(owner, chat.conversationId);
    log("info", "run start", { rid, runId: run.id, mode: chat.mode, user: owner });
    void persistRun({ runId: run.id, owner, conversationId: chat.conversationId, seqBase: 0, lastSeq: 0, status: "running" });
    // The run lives on independently of this HTTP response.
    void (chat.mode === "studio" ? runStudio(run, chat, owner) : runAgent(run, chat, user.name, user.callerToken));
    return sseResponse(run, 0);
  }

  let m = path.match(/^\/api\/runs\/([0-9a-f-]{36})\/(events|cancel)$/);
  if (m) {
    const after = Number(url.searchParams.get("after") ?? 0) || 0;
    if (m[2] === "events" && method === "GET") {
      const run = await findRun(m[1], owner, after, user.callerToken);
      return run ? sseResponse(run, after) : notFound();
    }
    if (m[2] === "cancel" && method === "POST") {
      const run = getRun(m[1], owner);
      if (run) {
        await cancelRun(run);
        void persistRun({ runId: run.id, owner, conversationId: run.conversationId, threadId: run.threadId, agent: run.agent, upstreamRunId: run.upstreamRunId, seqBase: run.seqBase, lastSeq: run.nextSeq - 1, status: run.status });
        return json({ ok: true, status: run.status });
      }
      // Not in this process: cancel upstream from the persisted record.
      const rec = await runStore().get(m[1]).catch(() => undefined);
      if (!rec || rec.owner !== owner) return notFound();
      if (rec.upstreamRunId && rec.status === "running") await agentClient(user.callerToken, splitAgent(rec.agent).persona).runs.cancel(rec.upstreamRunId).catch(() => undefined);
      await persistRun({ ...rec, status: "cancelled" });
      return json({ ok: true, status: "cancelled" });
    }
  }

  if (path === "/api/conversations" && method === "GET") return json(await historyStore().list(owner));
  m = path.match(/^\/api\/conversations\/([A-Za-z0-9_-]{1,64})$/);
  if (m) {
    const store = historyStore();
    if (method === "GET") {
      const rec = await store.get(owner, m[1]);
      return rec ? json(rec) : notFound();
    }
    if (method === "PUT") {
      const rec = await body<ConversationRecord>(req);
      return json(await store.put(owner, { ...rec, id: m[1], title: String(rec.title ?? "").slice(0, 200) }));
    }
    if (method === "DELETE") {
      await store.remove(owner, m[1]);
      return json({ ok: true });
    }
  }

  // Meridian Console (sidebar app) and answer feedback: fixed statements in server/console.ts.
  const persona = url.searchParams.get("persona") || undefined;
  if (path.startsWith("/api/console/") && persona && !personas().includes(persona)) return json({ error: "unknown persona" }, 400);
  const who = { persona, callerToken: user.callerToken };
  if (path === "/api/console/accounts" && method === "GET") return json(await listAccounts(url.searchParams.get("q") ?? "", who));
  m = path.match(/^\/api\/console\/accounts\/([A-Za-z0-9-]{1,24})$/);
  if (m && method === "GET") {
    const acct = await getAccount(m[1], who);
    return acct ? json(acct) : notFound();
  }
  if (path === "/api/console/scorecard" && method === "GET") return json(await scorecard(who));
  if (path === "/api/console/question-scorecard" && method === "GET") return json(await questionScorecard(who));
  if (path === "/api/console/compare" && method === "GET") return json({ enabled: compareEnabled() });
  if (path === "/api/console/compare" && method === "POST") {
    const c = await body<{ question?: unknown; persona?: unknown }>(req);
    const question = typeof c.question === "string" ? c.question.trim() : "";
    if (!question || question.length > 500 || /[\r\n\0]/.test(question)) return json({ error: "question: 1-500 characters, one line" }, 400);
    const p = typeof c.persona === "string" && c.persona ? c.persona : undefined;
    if (p && !personas().includes(p)) return json({ error: "unknown persona" }, 400);
    const r = await comparePaths(question, { callerToken: user.callerToken, persona: p });
    return json(r.body, r.status);
  }
  if (path === "/api/console/ask-live" && method === "POST") {
    const c = await body<{ question?: unknown; variants?: unknown; persona?: unknown }>(req);
    const question = typeof c.question === "string" ? c.question.trim() : "";
    if (!question || question.length > 500 || /[\r\n\0]/.test(question)) return json({ error: "question: 1-500 characters, one line" }, 400);
    const variants = Array.isArray(c.variants) ? c.variants : [];
    if (variants.length !== 2 || !variants.every((v) => typeof v === "string" && Object.hasOwn(LIVE_TARGETS, v))) return json({ error: `variants: two of ${Object.keys(LIVE_TARGETS).join(", ")}` }, 400);
    const p = typeof c.persona === "string" && c.persona ? c.persona : undefined;
    if (p && !personas().includes(p)) return json({ error: "unknown persona" }, 400);
    const r = await askLive(question, variants as string[], { callerToken: user.callerToken, persona: p });
    return json(r.body, r.status);
  }
  if (path === "/api/feedback" && method === "POST") {
    const f = await body<FeedbackRequest>(req);
    if (!validId(f.conversationId) || typeof f.messageId !== "string" || typeof f.positive !== "boolean") return json({ error: "bad request" }, 400);
    if (f.persona && !personas().includes(f.persona)) return json({ error: "unknown persona" }, 400);
    return json(await saveFeedback(f, owner, user.callerToken));
  }

  if (path === "/api/mcp/test" && method === "POST") {
    const conn = await body<any>(req);
    const b = await bindMcp([{ ...conn, id: conn.id || "test", enabled: true }], owner);
    return json({ tools: b.specs.map((s: any) => s.tool_spec.name), errors: b.errors });
  }

  // MCP auth header: write-only. PUT stores it for this user, GET only says whether one is set.
  m = path.match(/^\/api\/mcp\/credentials\/([A-Za-z0-9_-]{1,64})$/);
  if (m) {
    if (method === "PUT") {
      const b = await body<{ authHeader?: string }>(req);
      if (!setMcpCredential(owner, m[1], String(b.authHeader ?? ""))) return json({ error: "bad request" }, 400);
      return json({ ok: true, hasAuth: hasMcpCredential(owner, m[1]) });
    }
    if (method === "DELETE") {
      setMcpCredential(owner, m[1], "");
      return json({ ok: true, hasAuth: false });
    }
    if (method === "GET") return json({ hasAuth: hasMcpCredential(owner, m[1]) });
  }

  if (path === "/api/studio/approve" && method === "POST") {
    if (!config().cocoRunnerUrl) return notFound();
    const b = await body<{ runId: string; id: string; decision: "allow" | "deny" }>(req);
    if (!getRun(b.runId, owner)) return notFound();
    return studioApprove({ turnId: b.runId, id: b.id, decision: b.decision });
  }

  m = path.match(/^\/api\/files\/([A-Za-z0-9_-]{1,64})\/([^/]{1,200})$/);
  if (m && method === "GET") {
    const name = decodeURIComponent(m[2]);
    const local = fileResponse(owner, m[1], name);
    if (local) return local;
    if (config().cocoRunnerUrl) return studioFile(owner, m[1], name);
  }

  return notFound();
}
