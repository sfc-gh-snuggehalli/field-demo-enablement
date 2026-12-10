'use client';

import { VIEWS, type Txn } from '@/lib/catalog';
import type { Persona } from '@/lib/persona';
import { cn } from '@/lib/utils';
import { useMutation, useQuery } from '@tanstack/react-query';
import { Loader2, Search, Zap } from 'lucide-react';
import { useEffect, useMemo, useState } from 'react';
import { LatencyRibbon, type Timings } from './latency-ribbon';
import { api, DECISION_BG, DECISION_TEXT, ErrorNote, Kicker, label, money, ms, type Decision } from './shared';
import type { Overview } from './status-sheet';

interface Customer {
  id: string;
  accountAgeDays: number;
  creditScore: number;
  avgAmount: number;
  priorReports: number;
  txns7d: number;
  risky: boolean;
}

interface ViewOut {
  view: string;
  kind: string;
  freshness: string;
  clientMs: number | null;
  serverMs: number | null;
  error: string | null;
  values: Record<string, number | string | null>;
}

interface ScoreOut {
  txnId: string;
  customerId: string;
  prob: number;
  decision: Decision;
  record: Record<string, number>;
  views: ViewOut[];
  timings: Timings;
  scoredAt: string;
}

interface ExplainOut {
  version: string;
  top: { feature: string; value: number; input: number | null }[];
  ms: number;
}

const hourLabel = (h: number) => (h === 0 ? '12 a.m.' : h < 12 ? `${h} a.m.` : h === 12 ? '12 p.m.' : `${h - 12} p.m.`);
const sleep = (n: number) => new Promise((r) => setTimeout(r, n));
const withArticle = (noun: string) => `${/^[aeiou]/i.test(noun) ? 'an' : 'a'} ${noun.toLowerCase()}`;
/** The velocity view's columns describe the last streamed event, not the one being scored. */
const viewLabelKey = (view: string, col: string) => (view === 'TXN_STREAM_VELOCITY' ? `LAST_${col}` : col);

function formatFeature(col: string, v: number | string | null, currency: string) {
  if (v === null || v === undefined || v === '') return null;
  const n = Number(v);
  if (!Number.isFinite(n)) return String(v);
  if (/RATIO/.test(col)) return `${Math.round(n * 100)}%`;
  if (/AMT|AMOUNT/.test(col)) return money(n, currency, n < 100 ? 2 : 0);
  if (/SCORE$/.test(col) && col !== 'CREDIT_SCORE') return n.toFixed(1);
  return Math.round(n).toLocaleString();
}

export function Decide({ persona, overview }: { persona: Persona; overview?: Overview }) {
  const customers = useQuery({
    queryKey: ['customers'],
    queryFn: () => api<{ customers: Customer[] }>('/api/customers'),
    staleTime: 5 * 60_000,
  });
  const [search, setSearch] = useState('');
  const searched = useQuery({
    queryKey: ['customers', search],
    queryFn: () => api<{ customers: Customer[] }>(`/api/customers?q=${encodeURIComponent(search)}`),
    enabled: /^[A-Za-z0-9_]{2,20}$/.test(search),
  });
  const list = (search.length >= 2 ? searched.data?.customers : customers.data?.customers) ?? [];

  const [customerId, setCustomerId] = useState<string | null>(null);
  useEffect(() => {
    if (!customerId && customers.data?.customers.length) {
      setCustomerId((customers.data.customers.find((c) => !c.risky) ?? customers.data.customers[0]).id);
    }
  }, [customers.data, customerId]);

  const [preset, setPreset] = useState(persona.presets[0].id);
  const [txn, setTxn] = useState<Txn>(persona.presets[0].txn);
  const [stream, setStream] = useState(true);
  const [result, setResult] = useState<ScoreOut | null>(null);
  const [burst, setBurst] = useState<{ prob: number; decision: Decision; count: number | null }[]>([]);
  const [bursting, setBursting] = useState(false);
  const [burstError, setBurstError] = useState<unknown>(null);

  const scoreOnce = (t: Txn, ingest: boolean) =>
    api<ScoreOut>('/api/score', {
      method: 'POST',
      body: JSON.stringify({ customerId, txn: t, ingest, persona: persona.id }),
    });

  const run = useMutation({ mutationFn: () => scoreOnce(txn, stream), onSuccess: setResult });

  const runBurst = async () => {
    if (!customerId) return;
    setBursting(true);
    setBurst([]);
    setBurstError(null);
    try {
      for (let i = 0; i < persona.burst.count; i++) {
        const t = { ...persona.burst.txn, amount: Math.round(persona.burst.txn.amount * (0.8 + Math.random() * 0.5)) };
        const r = await scoreOnce(t, true);
        setResult(r);
        const rt = r.views.find((v) => v.view === 'TXN_STREAM_AGG')?.values.RT_TXN_COUNT_10M;
        setBurst((b) => [...b, { prob: r.prob, decision: r.decision, count: rt === null || rt === undefined ? null : Number(rt) }]);
        await sleep(1100); // distinct event timestamps; the stream view counts one event per second per key
      }
    } catch (e) {
      setBurstError(e);
    } finally {
      setBursting(false);
    }
  };

  const servedBy = overview?.gateway.split ? (overview.gateway.split.V2 >= 50 ? 'V2' : 'V1') : 'V1';
  const explain = useQuery({
    queryKey: ['explain', result?.txnId, servedBy],
    queryFn: () =>
      api<ExplainOut>('/api/explain', { method: 'POST', body: JSON.stringify({ record: result!.record, version: servedBy }) }),
    enabled: Boolean(result) && !bursting,
    staleTime: Infinity,
  });

  const benchP50 = useMemo(() => {
    const row = overview?.benchmark.find((r) => String(r.STAGE) === 'end_to_end');
    return row ? Number(row.P50_MS) : null;
  }, [overview]);

  const selected = list.find((c) => c.id === customerId) ?? customers.data?.customers.find((c) => c.id === customerId);

  return (
    <div className="grid gap-6 lg:grid-cols-[minmax(300px,380px)_1fr]">
      {/* ---------------------------------------------------------------- composer */}
      <section aria-label="Compose a transaction" className="animate-rise space-y-5">
        <p className="text-sm leading-relaxed text-muted-foreground">{persona.talkTrack.decide}</p>

        <div>
          <Kicker>{persona.entity.singular}</Kicker>
          <div className="relative mt-2">
            <Search className="pointer-events-none absolute top-2.5 left-2.5 size-4 text-muted-foreground" aria-hidden />
            <input
              aria-label={`Search ${persona.entity.plural.toLowerCase()} by id`}
              placeholder="Search id, e.g. CUST_0004"
              value={search}
              onChange={(e) => setSearch(e.target.value.toUpperCase().replace(/[^A-Z0-9_]/g, ''))}
              className="h-9 w-full rounded-md border bg-background pr-3 pl-8 text-sm"
            />
          </div>
          <ul className="mt-2 max-h-52 divide-y overflow-y-auto rounded-md border">
            {customers.isPending && <li className="px-3 py-2 text-sm text-muted-foreground">Loading…</li>}
            {list.map((c) => (
              <li key={c.id}>
                <button
                  onClick={() => setCustomerId(c.id)}
                  aria-pressed={c.id === customerId}
                  className={cn(
                    'flex w-full items-center gap-3 px-3 py-2 text-left text-sm hover:bg-accent',
                    c.id === customerId && 'bg-accent',
                  )}
                >
                  <span className="font-mono text-xs">{c.id}</span>
                  <span className="flex-1 truncate text-xs text-muted-foreground">
                    {c.accountAgeDays}d tenure · {c.txns7d} txns 7d
                  </span>
                  {c.risky && <span className="text-[11px] text-review">thin file</span>}
                </button>
              </li>
            ))}
          </ul>
          {selected && (
            <p className="mt-2 text-xs text-muted-foreground">
              Typical ticket {money(selected.avgAmount, persona.currency, 2)} · credit {selected.creditScore} ·{' '}
              {selected.priorReports} prior reports
            </p>
          )}
        </div>

        <div>
          <Kicker>Scenario</Kicker>
          <div className="mt-2 flex flex-wrap gap-2">
            {persona.presets.map((p) => (
              <button
                key={p.id}
                title={p.description}
                onClick={() => {
                  setPreset(p.id);
                  setTxn(p.txn);
                }}
                className={cn(
                  'rounded-full border px-3 py-1 text-xs transition-colors',
                  preset === p.id ? 'border-foreground bg-foreground text-background' : 'hover:bg-accent',
                )}
              >
                {p.label}
              </button>
            ))}
          </div>
        </div>

        <div className="space-y-4">
          <div>
            <div className="flex items-baseline justify-between">
              <label htmlFor="amount" className="text-sm">
                Amount
              </label>
              <span className="font-display text-2xl font-semibold tabular">{money(txn.amount, persona.currency, 2)}</span>
            </div>
            <input
              id="amount"
              type="range"
              min={1}
              max={5000}
              step={1}
              value={txn.amount}
              onChange={(e) => {
                setPreset('');
                setTxn({ ...txn, amount: Number(e.target.value) });
              }}
              className="mt-1 w-full accent-[var(--brand)]"
            />
          </div>
          <div>
            <div className="flex items-baseline justify-between">
              <label htmlFor="hour" className="text-sm">
                Time of day
              </label>
              <span className="font-mono text-sm">{hourLabel(txn.hour)}</span>
            </div>
            <input
              id="hour"
              type="range"
              min={0}
              max={23}
              value={txn.hour}
              onChange={(e) => {
                setPreset('');
                setTxn({ ...txn, hour: Number(e.target.value) });
              }}
              className="mt-1 w-full accent-[var(--brand)]"
            />
          </div>
          <div className="grid grid-cols-2 gap-2">
            {(
              [
                ['cardPresent', persona.channel.cardPresent],
                ['international', persona.channel.international],
              ] as const
            ).map(([key, labels]) => (
              <button
                key={key}
                role="switch"
                aria-checked={txn[key]}
                onClick={() => {
                  setPreset('');
                  setTxn({ ...txn, [key]: !txn[key] });
                }}
                className="rounded-md border px-3 py-2 text-left text-xs hover:bg-accent"
              >
                <span className="block text-muted-foreground">{key === 'cardPresent' ? 'Channel' : 'Counterparty'}</span>
                <span className="font-medium">{txn[key] ? labels.on : labels.off}</span>
              </button>
            ))}
          </div>
          <label className="flex items-start gap-2 text-xs text-muted-foreground">
            <input type="checkbox" checked={stream} onChange={(e) => setStream(e.target.checked)} className="mt-0.5" />
            Stream the event into the feature store after scoring, so the next decision sees it
          </label>
        </div>

        <div className="flex gap-2">
          <button
            onClick={() => run.mutate()}
            disabled={!customerId || run.isPending || bursting}
            className="flex h-11 flex-1 items-center justify-center gap-2 rounded-md bg-foreground text-sm font-semibold text-background transition-opacity hover:opacity-90 disabled:opacity-50"
          >
            {run.isPending && <Loader2 className="size-4 animate-spin" aria-hidden />}
            Score {persona.event.singular.toLowerCase()}
          </button>
        </div>
        <div className="rounded-md border border-dashed p-3">
          <button
            onClick={runBurst}
            disabled={!customerId || bursting || run.isPending}
            className="flex w-full items-center gap-2 text-left text-sm font-medium disabled:opacity-50"
          >
            {bursting ? <Loader2 className="size-4 animate-spin" aria-hidden /> : <Zap className="size-4 text-review" aria-hidden />}
            {persona.burst.label}
          </button>
          <p className="mt-1 text-xs text-muted-foreground">{persona.burst.description}</p>
        </div>
        <ErrorNote error={run.error ?? burstError} />
      </section>

      {/* ---------------------------------------------------------------- verdict */}
      <section aria-label="Decision" className="min-w-0 space-y-6">
        <div className="stage-grid animate-rise relative overflow-hidden rounded-xl bg-stage p-6 text-stage-foreground sm:p-8" style={{ animationDelay: '80ms' }}>
          {!result ? (
            <div className="flex min-h-[260px] flex-col justify-center">
              <p className="font-display text-4xl font-semibold tracking-tight sm:text-5xl">Score {withArticle(persona.event.singular)}.</p>
              <p className="mt-3 max-w-lg text-stage-muted">
                Pick {withArticle(persona.entity.singular)} and a scenario. The decision appears here with every millisecond accounted for.
              </p>
            </div>
          ) : (
            <div key={result.txnId} className="animate-rise space-y-6">
              <div className="flex flex-wrap items-end justify-between gap-6">
                <div>
                  <p className="text-sm text-stage-muted">
                    Fraud probability · {result.customerId} · {money(txn.amount, persona.currency, 2)}
                  </p>
                  <p className={cn('font-display text-[96px] leading-none font-semibold tracking-tighter tabular sm:text-[128px]', DECISION_TEXT[result.decision])}>
                    {(result.prob * 100).toFixed(result.prob < 0.1 ? 1 : 0)}
                    <span className="text-[0.45em] align-top">%</span>
                  </p>
                </div>
                <div className="pb-3 text-right">
                  <p className={cn('font-display text-3xl font-semibold sm:text-4xl', DECISION_TEXT[result.decision])}>
                    {persona.decisions[result.decision].label}
                  </p>
                  <p className="text-sm text-stage-muted">{persona.decisions[result.decision].hint}</p>
                  <p className="mt-2 font-mono text-xs text-stage-muted">
                    decision in {ms(result.timings.decisionMs)} · served by {servedBy}
                  </p>
                </div>
              </div>
              <ThresholdBar prob={result.prob} persona={persona} />
              <LatencyRibbon t={result.timings} benchmarkP50={benchP50} />
            </div>
          )}

          {burst.length > 0 && (
            <div className="mt-6 border-t border-white/10 pt-4">
              <p className="text-xs text-stage-muted">{persona.burst.label}: one bar per event, scored before it is streamed in</p>
              <div className="mt-3 flex h-24 items-end gap-2">
                {burst.map((b, i) => (
                  <div key={i} className="flex flex-1 flex-col items-center gap-1">
                    <span className="font-mono text-[11px] text-stage-muted">{Math.round(b.prob * 100)}%</span>
                    <div className={cn('animate-rise w-full rounded-t', DECISION_BG[b.decision])} style={{ height: `${Math.max(b.prob * 64, 3)}px` }} />
                    <span className="font-mono text-[11px] text-stage-muted">{b.count ?? '—'} in 10m</span>
                  </div>
                ))}
              </div>
            </div>
          )}
        </div>

        {result && (
          <div className="grid gap-6 xl:grid-cols-[1fr_380px]">
            <div className="animate-rise" style={{ animationDelay: '160ms' }}>
              <Kicker>Features read from the online store</Kicker>
              <div className="mt-3 grid gap-x-8 gap-y-5 sm:grid-cols-2">
                {result.views.map((v) => (
                  <div key={v.view}>
                    <div className="flex items-baseline justify-between gap-2 border-b pb-1">
                      <p className="truncate font-mono text-xs">{v.view}</p>
                      <p className="shrink-0 font-mono text-[11px] text-muted-foreground">
                        {v.serverMs !== null ? `${v.serverMs} ms in SF` : '—'}
                      </p>
                    </div>
                    <p className="mt-1 text-[11px] text-muted-foreground">
                      {v.kind} · fresh {v.freshness}
                    </p>
                    <dl className="mt-2 space-y-1">
                      {Object.entries(v.values).map(([col, val]) => {
                        const text = formatFeature(col, val, persona.currency);
                        return (
                          <div key={col} className="flex items-baseline justify-between gap-3 text-sm">
                            <dt className="truncate text-muted-foreground" title={col}>
                              {label(persona, viewLabelKey(v.view, col))}
                            </dt>
                            <dd className={cn('font-mono tabular', text === null && 'text-muted-foreground')}>{text ?? 'none'}</dd>
                          </div>
                        );
                      })}
                    </dl>
                    {v.error && <p className="mt-1 text-xs text-decline">{v.error}</p>}
                  </div>
                ))}
              </div>
            </div>
            <Explanation q={explain} persona={persona} />
          </div>
        )}
        {!result && overview && (
          <p className="text-sm text-muted-foreground">
            {overview.onlineViews.length} online feature views live ({VIEWS.map((v) => v.name).filter((n) => overview.onlineViews.includes(n)).join(', ')}).
          </p>
        )}
      </section>
    </div>
  );
}

function ThresholdBar({ prob, persona }: { prob: number; persona: Persona }) {
  const { review, decline } = persona.thresholds;
  return (
    <div aria-hidden className="relative h-2 w-full rounded-full bg-white/10">
      <div className="absolute inset-y-0 left-0 rounded-l-full bg-approve/50" style={{ width: `${review * 100}%` }} />
      <div className="absolute inset-y-0 bg-review/50" style={{ left: `${review * 100}%`, width: `${(decline - review) * 100}%` }} />
      <div className="absolute inset-y-0 right-0 rounded-r-full bg-decline/50" style={{ left: `${decline * 100}%` }} />
      <div className="absolute -top-1.5 h-5 w-1 rounded bg-stage-foreground shadow" style={{ left: `calc(${prob * 100}% - 2px)` }} />
    </div>
  );
}

function Explanation({ q, persona }: { q: ReturnType<typeof useQuery<ExplainOut>>; persona: Persona }) {
  const top = q.data?.top ?? [];
  const max = Math.max(...top.map((t) => Math.abs(t.value)), 0.001);
  return (
    <div className="animate-rise" style={{ animationDelay: '220ms' }}>
      <Kicker>Why: SHAP contributions</Kicker>
      <p className="mt-1 text-xs text-muted-foreground">
        Right pushes toward fraud, left toward legitimate. Computed on the warehouse with the same registered model
        {q.data ? ` (${q.data.version}, ${ms(q.data.ms)})` : ''}.
      </p>
      {q.isPending && (
        <p className="mt-4 flex items-center gap-2 text-sm text-muted-foreground">
          <Loader2 className="size-4 animate-spin" aria-hidden /> Explaining…
        </p>
      )}
      {q.error && <ErrorNote error={q.error} />}
      <ul className="mt-3 space-y-2">
        {top.map((t) => (
          <li key={t.feature} className="grid grid-cols-[minmax(0,1fr)_140px] items-center gap-3 text-sm">
            <span className="truncate text-muted-foreground" title={t.feature}>
              {label(persona, t.feature)}
            </span>
            <div className="relative h-4" aria-label={`${t.value > 0 ? 'toward fraud' : 'toward legitimate'} ${Math.abs(t.value).toFixed(2)}`}>
              <div className="absolute inset-y-0 left-1/2 w-px bg-border" />
              <div
                className={cn('animate-grow-x absolute inset-y-0.5 rounded-sm', t.value > 0 ? 'left-1/2 bg-decline' : 'right-1/2 origin-right bg-approve')}
                style={{ width: `${(Math.abs(t.value) / max) * 50}%` }}
              />
            </div>
          </li>
        ))}
      </ul>
    </div>
  );
}
