import { useEffect, useState, type FormEvent } from "react";
import ReactMarkdown from "react-markdown";
import remarkGfm from "remark-gfm";
import { announce, shareContext } from "../agentBridge";
import { useConsoleData } from "../data";
import { useSettings } from "../../../settings/settings";

interface PathResult {
  answer: string;
  tools: string[];
  routes: string[];
  skipped: number | null;
  seconds: number;
  model_calls: number | null;
  error: string | null;
  note?: string;
}

interface Comparison {
  question: string;
  persona: string | null;
  /** Set on App Runtime: the persona user whose PAT ran all three paths (app.yml secret). */
  runAs?: string | null;
  paths: Record<string, PathResult>;
}

// Same three paths as ./demo.sh compare plus the Agent API; lab/compare_paths.py runs them.
// mcp: the host model's calls to the MCP server are shown apart from the specialists the profile ran.
const PATHS: { key: string; title: string; who: string; mcp: boolean }[] = [
  { key: "agent_api", title: "Agent API → profile", who: "Snowflake routes (agent_router)", mcp: false },
  { key: "profile_mcp", title: "Profile MCP (one tool)", who: "Snowflake routes; the host model sees ask_meridian", mcp: true },
  { key: "domain_mcp", title: "Domain MCP + routing skill", who: "The client routes across five tools", mcp: true },
];

const SAMPLE = "How many merchants churned in Q3 2026, and what was our Q3 win rate?";
// Async polling tools are plumbing, not routing decisions; leave them out of the call list.
const visible = (tools: string[]) => tools.filter((t) => !/^(ASYNC_AGENT_RUN_STATUS|AGENT_RUN_RESULT)$/.test(t));
// "ask_meridian ×3" rather than the name three times.
const counted = (names: string[]) =>
  [...names.reduce((m, n) => m.set(n, (m.get(n) ?? 0) + 1), new Map<string, number>())].map(([n, c]) => (c > 1 ? `${n} ×${c}` : n)).join(", ");

export function ComparePage() {
  useEffect(() => announce("Meridian Console · Compare paths"), []);
  const { persona } = useSettings();
  const { data: status } = useConsoleData<{ enabled: boolean }>("compare");
  const [question, setQuestion] = useState(SAMPLE);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string>();
  const [result, setResult] = useState<Comparison>();

  async function run(e: FormEvent) {
    e.preventDefault();
    setBusy(true); setError(undefined); setResult(undefined);
    try {
      const r = await fetch("/api/console/compare", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ question, persona: persona || undefined }),
      });
      const body = await r.json().catch(() => ({}));
      if (!r.ok) throw new Error(body.error ?? `Request failed (${r.status})`);
      setResult(body as Comparison);
      const p = (body as Comparison).paths;
      shareContext({ type: "compare", id: "compare", summary: `Compared "${question}": ` + PATHS.map((x) => `${x.title} ${p[x.key]?.seconds ?? "?"} s`).join(", ") });
    } catch (err: any) {
      setError(err.message);
    } finally {
      setBusy(false);
    }
  }

  return (
    <>
      <h2>Compare paths</h2>
      <p className="muted small">
        One question, three front doors, run at the same time. Same data and grants; what differs is who decides the
        route and how many model calls it takes.
      </p>
      {status && !status.enabled && (
        <p className="muted" data-testid="compare-disabled">
          Live runs are turned off on this server (<code>COMPARE_PATHS_ENABLED=false</code>). Use <code>./demo.sh compare</code> instead.
        </p>
      )}
      <form className="so-filters" onSubmit={run}>
        <label className="grow">
          Question
          <input data-testid="compare-question" value={question} maxLength={500} onChange={(e) => setQuestion(e.target.value)} />
        </label>
        <button type="submit" className="btn primary" data-testid="compare-run" disabled={busy || !question.trim() || status?.enabled === false}>
          {busy ? "Running all three (up to a minute)…" : "Compare"}
        </button>
      </form>
      {error && <p className="error" role="alert">{error}</p>}
      {result?.runAs && (
        <p className="muted small" data-testid="compare-run-as">
          All three paths ran as <code>{result.runAs}</code> (its PAT, from the secret MERIDIAN_MCP_PAT): the MCP
          endpoint does not accept the App Runtime session token, so the deployed app uses one persona for the comparison.
        </p>
      )}
      {result && (
        <div className="so-grid">
          {PATHS.map(({ key, title, who, mcp }) => {
            const r = result.paths[key];
            if (!r) return null;
            const calls = visible(r.tools);
            return (
              <div className="so-panel" key={key} data-testid={`compare-${key}`}>
                <h3>{title}</h3>
                <p className="muted small">{who}</p>
                <p>
                  <span className="badge" data-testid={`compare-${key}-seconds`}>{r.seconds} s</span>{" "}
                  {r.model_calls != null && <span className="badge">{r.model_calls} host model calls</span>}{" "}
                  {r.skipped ? <span className="badge warn">{r.skipped} skipped by grants</span> : null}
                </p>
                {mcp && !r.note && (
                  <p className="small" data-testid={`compare-${key}-calls`}>
                    <strong>MCP tool calls:</strong> {calls.length ? counted(calls) : "none"}
                  </p>
                )}
                {(!mcp || r.routes.length > 0) && (
                  <p className="small" data-testid={`compare-${key}-routes`}>
                    <strong>{mcp ? "Profile routed to:" : "Routed to:"}</strong> {r.routes.length ? r.routes.join(", ") : "none"}
                  </p>
                )}
                {r.note ? (
                  <p className="muted small" data-testid={`compare-${key}-note`}>{r.note}</p>
                ) : r.error ? (
                  <p className="error">{r.error}</p>
                ) : (
                  <div className="md small">
                    <ReactMarkdown remarkPlugins={[remarkGfm]}>{r.answer}</ReactMarkdown>
                  </div>
                )}
              </div>
            );
          })}
        </div>
      )}
    </>
  );
}
