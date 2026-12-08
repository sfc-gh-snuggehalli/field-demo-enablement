import { useEffect, useMemo, useState, type FormEvent } from "react";
import { announce, shareContext } from "../agentBridge";
import { num, useConsoleData } from "../data";
import { useSettings } from "../../../settings/settings";

interface Row {
  suite: string;
  test_case: string;
  variant: string;
  metric: string;
  score: number;
  n: number;
  run_at: string;
  source: string;
}

// The deck's five profile test cases come first; other suites follow in name order.
const ORDER = ["single_domain", "across_domains", "ambiguous", "follow_up", "out_of_scope", "restricted_access", "incomplete_result"];
const rank = (c: string) => (ORDER.indexOf(c) === -1 ? 99 : ORDER.indexOf(c));
const tone = (v: number) => (v >= 0.9 ? "ok" : v >= 0.7 ? "warn" : "bad");
// Usage metrics are raw counts, not 0-1 judge scores, so they get a neutral badge rather than a pass/fail colour.
const USAGE = new Set(["input_tokens", "latency_s"]);
const badgeTone = (metric: string, v: number) => (USAGE.has(metric) ? "" : tone(v));

// Versions Ask live can run (server/livePaths.ts LIVE_TARGETS), with a question that separates them.
const LIVE = ["V0_WIDE_SV", "V1_GOVERNED_SV", "V2_ONTOLOGY", "V3_SENSE", "V4_INSTRUCTIONS", "P1_THIN", "P2_EXPLICIT"];
const LIVE_SAMPLE: Record<string, string> = {
  context: "How many partner-sourced deals did we win in October 2026?",
  profile: "How many deals did partners bring in that we won in October 2026?",
};

interface LiveRun {
  variant: string;
  ms?: number;
  routes?: string[];
  skipped?: number;
  answer?: string;
  error?: string | null;
}

/** One question on two versions of the same suite, run now: the scores above are averages, this is one live sample. */
function AskLive({ suite, variants }: { suite: string; variants: string[] }) {
  const { persona } = useSettings();
  const { data: status } = useConsoleData<{ enabled: boolean }>("compare");
  const options = variants.filter((v) => LIVE.includes(v));
  const [pair, setPair] = useState<[string, string]>([options[0] ?? "", options[options.length - 1] ?? ""]);
  const [question, setQuestion] = useState(LIVE_SAMPLE[suite] ?? "");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string>();
  const [runs, setRuns] = useState<LiveRun[]>();
  if (options.length < 2 || status?.enabled === false) return null;

  async function ask(e: FormEvent) {
    e.preventDefault();
    setBusy(true); setError(undefined); setRuns(undefined);
    try {
      const r = await fetch("/api/console/ask-live", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ question, variants: pair, persona: persona || undefined }),
      });
      const body = await r.json().catch(() => ({}));
      if (!r.ok) throw new Error(body.error ?? `Request failed (${r.status})`);
      setRuns(body.runs);
    } catch (err: any) {
      setError(err.message);
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="so-panel" data-testid={`ask-live-${suite}`}>
      <h3>Ask live: {suite}</h3>
      <form className="so-filters" onSubmit={ask}>
        {[0, 1].map((i) => (
          <label key={i}>
            Version {i === 0 ? "A" : "B"}
            <select data-testid={`ask-live-${suite}-v${i}`} value={pair[i]} onChange={(e) => setPair((p) => (i === 0 ? [e.target.value, p[1]] : [p[0], e.target.value]))}>
              {options.map((v) => <option key={v} value={v}>{v}</option>)}
            </select>
          </label>
        ))}
        <label className="grow">
          Question
          <input data-testid={`ask-live-${suite}-question`} value={question} maxLength={500} onChange={(e) => setQuestion(e.target.value)} />
        </label>
        <button type="submit" className="btn primary" data-testid={`ask-live-${suite}-run`} disabled={busy || !question.trim() || pair[0] === pair[1]}>
          {busy ? "Asking both…" : "Ask both"}
        </button>
      </form>
      {error && <p className="error" role="alert">{error}</p>}
      {runs && (
        <div className="so-pair">
          {runs.map((r) => (
            <div key={r.variant} data-testid={`ask-live-${suite}-${r.variant}`}>
              <p>
                <strong>{r.variant}</strong> {r.ms != null && <span className="badge">{(r.ms / 1000).toFixed(1)} s</span>}{" "}
                {r.skipped ? <span className="badge warn">{r.skipped} skipped by grants</span> : null}
              </p>
              {r.routes?.length ? <p className="small"><strong>Routed to:</strong> {r.routes.join(", ")}</p> : null}
              {r.error ? <p className="error">{r.error}</p> : <div className="small so-answer">{r.answer}</div>}
            </div>
          ))}
        </div>
      )}
    </div>
  );
}

interface QuestionRow {
  question_id: string;
  label: string;
  question: string;
  failure_mode: string;
  trap: string;
  wrong_answer: string;
  right_answer: string;
  fix_version: string;
  fix_layer: string;
  how_it_fixes: string;
  variant: string | null;
  metric: string | null;
  score: number | null;
  n: number | null;
  run_at: string | null;
  source: string | null;
}

// The context ladder in build order; each version adds one layer.
const LADDER: [string, string][] = [
  ["V0_WIDE_SV", "V0 wide SV"], ["V1_GOVERNED_SV", "V1 governed SV"], ["V2_ONTOLOGY", "V2 + ontology"],
  ["V3_SENSE", "V3 + Sense"], ["V4_INSTRUCTIONS", "V4 + instructions"],
];
const PASS = 0.75;

/** One row per context question: the failure mode it trips, the wrong answer sitting in the data, and
 *  per-version scores, so you can see which layer fixed which failure. */
function FailureModeTable({ metric }: { metric: string }) {
  const { data, error } = useConsoleData<QuestionRow[]>("question-scorecard");
  if (error) return <p className="error" role="alert">{error}</p>;
  if (!data?.length) return null;
  const ids = [...new Set(data.map((r) => r.question_id))].sort();
  const versions = LADDER.filter(([v]) => data.some((r) => r.variant === v));
  const score = (q: string, v: string) => {
    const r = data.find((x) => x.question_id === q && x.variant === v && x.metric === metric);
    return r?.score == null ? undefined : Number(r.score);
  };
  const avg = (v: string) => {
    const s = ids.map((q) => score(q, v)).filter((x): x is number => x !== undefined);
    return s.length ? s.reduce((a, b) => a + b, 0) / s.length : undefined;
  };
  const source = data.find((r) => r.source)?.source;
  // Usage metrics have no pass mark, so there is no Fixed at; the box falls back to the designed layer.
  const usage = USAGE.has(metric);
  return (
    <div className="so-panel" data-testid="failure-mode-table">
      <h3>Which layer fixes which failure</h3>
      <p className="small muted">
        Each question is built to trip one failure mode, with a plausible wrong answer sitting in the data. Read a row left to
        right: {usage
          ? <>the outlined cell is the layer designed to fix it. {metric} has no pass mark, so <em>Fixed at</em> is blank.</>
          : <>the solid box is <em>Fixed at</em>, the first version that reached {PASS} on {metric}, and the dashed box is the layer designed to fix it.</>}
        {source ? ` Source: ${source === "live" ? "latest live eval run" : "snapshot"}.` : ""}
      </p>
      <table className="so-table">
        <thead>
          <tr>
            <th>Q</th><th>Failure mode</th><th>The trap</th><th>Wrong answer</th><th>Right answer</th><th>Designed fix</th>
            {versions.map(([v, l]) => <th key={v} className="num wrap" title={v}>{l}</th>)}
            <th>Fixed at</th>
          </tr>
        </thead>
        <tbody>
          {ids.map((q) => {
            const c = data.find((r) => r.question_id === q)!;
            const fixedAt = usage ? undefined : versions.find(([v]) => (score(q, v) ?? 0) >= PASS);
            const box = (v: string) => (usage
              ? (v === c.fix_version ? " fix" : "")
              : v === fixedAt?.[0] ? " fix" : v === c.fix_version ? " designed" : "");
            return (
              <tr key={q} data-testid={`failure-row-${q}`}
                onClick={() => shareContext({ type: "eval", id: `context/${q}`, summary: `${q} ${c.label} (${c.failure_mode}): designed fix ${c.fix_layer}; ${versions.map(([v]) => `${v} ${score(q, v) ?? "n/a"}`).join(", ")}` })}>
                <td><strong>{q}</strong><div className="small muted">{c.label}</div></td>
                <td className="wrap"><span className={`badge mode ${c.failure_mode === "Long tail" ? "accent" : ""}`}>{c.failure_mode}</span></td>
                <td className="wrap small" title={c.question}>{c.trap}</td>
                <td className="wrap small wrong">{c.wrong_answer}</td>
                <td className="wrap small right">{c.right_answer}</td>
                <td className="wrap small" title={c.how_it_fixes}><strong>{c.fix_layer}</strong></td>
                {versions.map(([v]) => {
                  const s = score(q, v);
                  return (
                    <td key={v} className={`num${box(v)}`}
                      title={[v === fixedAt?.[0] && "Fixed at", v === c.fix_version && "Designed fix"].filter(Boolean).join(" · ") || undefined}>
                      {s === undefined ? "—" : <span className={`badge ${badgeTone(metric, s)}`}>{num(s, 2)}</span>}
                    </td>
                  );
                })}
                <td className="small">{usage ? <span className="muted">—</span> : fixedAt ? fixedAt[1] : <span className="muted">not yet</span>}</td>
              </tr>
            );
          })}
          <tr className="total">
            <td colSpan={6}><strong>Average across questions</strong></td>
            {versions.map(([v]) => <td key={v} className="num"><strong>{num(avg(v), 2)}</strong></td>)}
            <td />
          </tr>
        </tbody>
      </table>
    </div>
  );
}

export function ScorecardPage() {
  useEffect(() => announce("Meridian Console · Eval scorecard"), []);
  const { data, error, loading } = useConsoleData<Row[]>("scorecard");
  const metrics = useMemo(() => [...new Set((data ?? []).map((r) => r.metric))].sort(), [data]);
  const [metric, setMetric] = useState("");
  const m = metric || metrics.find((x) => x === "answer_correctness") || metrics[0] || "";
  const suites = useMemo(() => [...new Set((data ?? []).map((r) => r.suite))].sort(), [data]);

  if (loading) return <p className="muted">Loading…</p>;
  if (error) return <p className="error" role="alert">{error}</p>;
  if (!data?.length) return <p className="muted">No eval results yet. Run <code>./demo.sh evals</code>.</p>;
  const live = data.some((r) => r.source === "live");

  return (
    <>
      <h2>Eval scorecard</h2>
      <div className="so-filters">
        <label>
          Metric
          <select data-testid="scorecard-metric" value={m} onChange={(e) => setMetric(e.target.value)}>
            {metrics.map((x) => <option key={x} value={x}>{x}</option>)}
          </select>
        </label>
        <span className={`badge ${live ? "ok" : "warn"}`} data-testid="scorecard-source">{live ? "live runs" : "snapshot"}</span>
      </div>
      <FailureModeTable metric={m} />
      {suites.map((suite) => {
        const rows = data.filter((r) => r.suite === suite && r.metric === m);
        if (!rows.length) return null;
        const variants = [...new Set(rows.map((r) => r.variant))].sort();
        const cases = [...new Set(rows.map((r) => r.test_case))].sort((a, b) => rank(a) - rank(b) || a.localeCompare(b));
        const cell = (c: string, v: string) => rows.find((r) => r.test_case === c && r.variant === v);
        return (
          <div className="so-panel" key={suite}>
            <h3>{suite}</h3>
            <table className="so-table" data-testid={`scorecard-${suite}`}>
              <thead><tr><th>Test case</th>{variants.map((v) => <th key={v} className="num wrap" title={v}>{v.replace(/_/g, "_\u200b")}</th>)}</tr></thead>
              <tbody>
                {cases.map((c) => (
                  <tr key={c} data-testid={`scorecard-row-${suite}-${c}`} onClick={() => shareContext({ type: "eval", id: `${suite}/${c}`, summary: `${suite} / ${c} on ${m}: ${variants.map((v) => `${v} ${cell(c, v)?.score ?? "n/a"}`).join(", ")}` })}>
                    <td>{c.replace(/_/g, " ")}</td>
                    {variants.map((v) => {
                      const r = cell(c, v);
                      return <td key={v} className="num">{r ? <span className={`badge ${badgeTone(m, Number(r.score))}`} title={`n=${r.n} · ${r.run_at}`}>{num(r.score, 2)}</span> : "—"}</td>;
                    })}
                  </tr>
                ))}
              </tbody>
            </table>
            <AskLive suite={suite} variants={variants} />
          </div>
        );
      })}
    </>
  );
}
