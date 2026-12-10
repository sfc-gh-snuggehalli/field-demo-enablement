'use client';

import { ChartTooltip } from '@/components/chart-utils';
import type { Persona } from '@/lib/persona';
import { cn } from '@/lib/utils';
import { Pause, Play } from 'lucide-react';
import { useEffect, useRef, useState } from 'react';
import { Area, AreaChart, ResponsiveContainer, Tooltip, XAxis, YAxis } from 'recharts';
import { api, DECISION_BG, DecisionPill, ErrorNote, Kicker, money, ms, pct, type Decision } from './shared';

interface FeedRow {
  id: string;
  customerId: string;
  at: string;
  amount: number;
  hour: number;
  cardPresent: boolean;
  international: boolean;
  prob: number;
  decision: Decision;
  isFraud: boolean;
}

interface Tick {
  rows: FeedRow[];
  timings: { featuresMs: number; scoreMs: number; decisionMs: number; ingestMs: number; batch: number };
}

interface Totals {
  events: number;
  fraud: number;
  fraudUsd: number;
  stoppedUsd: number; // fraud dollars declined or held
  caught: number;
  falseFlags: number;
  legit: number;
  byDecision: Record<Decision, number>;
}

const EMPTY: Totals = {
  events: 0, fraud: 0, fraudUsd: 0, stoppedUsd: 0, caught: 0, falseFlags: 0, legit: 0,
  byDecision: { APPROVE: 0, REVIEW: 0, DECLINE: 0 },
};

export function Feed({ persona }: { persona: Persona }) {
  const [running, setRunning] = useState(false);
  const [batch, setBatch] = useState(5);
  const [fraudRate, setFraudRate] = useState(0.12);
  const [rows, setRows] = useState<FeedRow[]>([]);
  const [lat, setLat] = useState<{ t: number; decision: number; features: number; score: number }[]>([]);
  const [totals, setTotals] = useState<Totals>(EMPTY);
  const [error, setError] = useState<unknown>(null);
  const busy = useRef(false);
  const tickNo = useRef(0);

  useEffect(() => {
    if (!running) return;
    let stop = false;
    const loop = async () => {
      while (!stop) {
        if (!busy.current) {
          busy.current = true;
          try {
            const tick = await api<Tick>('/api/feed', {
              method: 'POST',
              body: JSON.stringify({ count: batch, fraudRate, persona: persona.id }),
            });
            setError(null);
            setRows((r) => [...tick.rows.slice().reverse(), ...r].slice(0, 60));
            tickNo.current += 1;
            setLat((l) =>
              [...l, { t: tickNo.current, decision: tick.timings.decisionMs, features: tick.timings.featuresMs, score: tick.timings.scoreMs }].slice(-40),
            );
            setTotals((t) => {
              const n = { ...t, byDecision: { ...t.byDecision } };
              for (const r of tick.rows) {
                n.events += 1;
                n.byDecision[r.decision] += 1;
                const flagged = r.decision !== 'APPROVE';
                if (r.isFraud) {
                  n.fraud += 1;
                  n.fraudUsd += r.amount;
                  if (flagged) {
                    n.caught += 1;
                    n.stoppedUsd += r.amount;
                  }
                } else {
                  n.legit += 1;
                  if (flagged) n.falseFlags += 1;
                }
              }
              return n;
            });
          } catch (e) {
            setError(e);
            setRunning(false);
          } finally {
            busy.current = false;
          }
        }
        await new Promise((r) => setTimeout(r, 1200));
      }
    };
    loop();
    return () => {
      stop = true;
    };
  }, [running, batch, fraudRate, persona.id]);

  const share = (d: Decision) => (totals.events ? totals.byDecision[d] / totals.events : 0);
  const last = lat.at(-1);

  return (
    <div className="space-y-6">
      <div className="animate-rise flex flex-wrap items-end gap-x-8 gap-y-4">
        <p className="max-w-xl text-sm leading-relaxed text-muted-foreground">{persona.talkTrack.feed}</p>
        <div className="ml-auto flex flex-wrap items-end gap-6">
          <label className="text-xs text-muted-foreground">
            {persona.event.plural} per tick <span className="font-mono text-foreground">{batch}</span>
            <input type="range" min={1} max={10} value={batch} onChange={(e) => setBatch(Number(e.target.value))} className="mt-1 block w-32 accent-[var(--brand)]" />
          </label>
          <label className="text-xs text-muted-foreground">
            Fraud injected <span className="font-mono text-foreground">{Math.round(fraudRate * 100)}%</span>
            <input type="range" min={0} max={0.5} step={0.02} value={fraudRate} onChange={(e) => setFraudRate(Number(e.target.value))} className="mt-1 block w-32 accent-[var(--brand)]" />
          </label>
          <button
            onClick={() => setRunning((r) => !r)}
            className={cn(
              'flex h-10 items-center gap-2 rounded-md px-5 text-sm font-semibold',
              running ? 'border bg-background' : 'bg-foreground text-background',
            )}
          >
            {running ? <Pause className="size-4" aria-hidden /> : <Play className="size-4" aria-hidden />}
            {running ? 'Pause traffic' : 'Start live traffic'}
          </button>
        </div>
      </div>
      <ErrorNote error={error} />

      <div className="stage-grid animate-rise grid gap-8 rounded-xl bg-stage p-6 text-stage-foreground sm:p-8 lg:grid-cols-[1.1fr_1fr]" style={{ animationDelay: '80ms' }}>
        <div className="space-y-6">
          <div>
            <p className="text-sm text-stage-muted">Fraud dollars stopped (declined or held)</p>
            <p className="font-display text-7xl font-semibold tracking-tight tabular text-approve sm:text-8xl">
              {money(totals.stoppedUsd, persona.currency)}
            </p>
            <p className="mt-1 text-sm text-stage-muted">
              of {money(totals.fraudUsd, persona.currency)} attempted · {totals.caught}/{totals.fraud} fraudulent {persona.event.plural.toLowerCase()} caught ·{' '}
              {totals.falseFlags} of {totals.legit} legitimate flagged ({pct(totals.legit ? totals.falseFlags / totals.legit : null, 1)})
            </p>
          </div>
          <div>
            <div className="flex h-3 w-full overflow-hidden rounded-full bg-white/10" role="img" aria-label={`Approve ${pct(share('APPROVE'))}, review ${pct(share('REVIEW'))}, decline ${pct(share('DECLINE'))}`}>
              {(['APPROVE', 'REVIEW', 'DECLINE'] as Decision[]).map((d) => (
                <div key={d} className={cn('h-full transition-[width] duration-500', DECISION_BG[d])} style={{ width: `${share(d) * 100}%` }} />
              ))}
            </div>
            <div className="mt-2 flex flex-wrap gap-x-5 gap-y-1 text-xs text-stage-muted">
              {(['APPROVE', 'REVIEW', 'DECLINE'] as Decision[]).map((d) => (
                <span key={d} className="flex items-center gap-1.5">
                  <span className={cn('size-2 rounded-full', DECISION_BG[d])} aria-hidden />
                  {persona.decisions[d].label} <span className="font-mono text-stage-foreground">{totals.byDecision[d]}</span>
                </span>
              ))}
              <span className="ml-auto font-mono">{totals.events} scored</span>
            </div>
          </div>
        </div>
        <div>
          <div className="flex items-baseline justify-between">
            <p className="text-sm text-stage-muted">Decision latency per batch, from this client</p>
            <p className="font-mono text-sm">{last ? ms(last.decision) : '—'}</p>
          </div>
          <div className="mt-2 h-40">
            {lat.length > 1 ? (
              <ResponsiveContainer width="100%" height="100%">
                <AreaChart data={lat} margin={{ top: 6, right: 4, bottom: 0, left: 0 }}>
                  <defs>
                    <linearGradient id="latfill" x1="0" x2="0" y1="0" y2="1">
                      <stop offset="0%" stopColor="var(--brand)" stopOpacity={0.45} />
                      <stop offset="100%" stopColor="var(--brand)" stopOpacity={0} />
                    </linearGradient>
                  </defs>
                  <XAxis dataKey="t" hide />
                  <YAxis width={44} tickFormatter={(v) => `${v}`} tick={{ fill: 'var(--stage-muted)', fontSize: 11 }} axisLine={false} tickLine={false} unit="ms" />
                  <Tooltip content={<ChartTooltip />} />
                  <Area type="monotone" dataKey="decision" name="Decision (ms)" stroke="var(--brand)" strokeWidth={2} fill="url(#latfill)" isAnimationActive={false} />
                  <Area type="monotone" dataKey="features" name="Feature reads (ms)" stroke="var(--review)" strokeWidth={1} fill="none" strokeDasharray="3 3" isAnimationActive={false} />
                </AreaChart>
              </ResponsiveContainer>
            ) : (
              <p className="flex h-full items-center text-sm text-stage-muted">Start live traffic to draw latency.</p>
            )}
          </div>
          <p className="mt-2 text-xs text-stage-muted">
            Each batch: one Query API call per feature view for up to 10 {persona.entity.plural.toLowerCase()}, one Gateway call, one Ingest call.
          </p>
        </div>
      </div>

      <div className="animate-rise" style={{ animationDelay: '160ms' }}>
        <Kicker>Decisions as they happen</Kicker>
        {rows.length === 0 ? (
          <p className="mt-3 text-sm text-muted-foreground">No traffic yet.</p>
        ) : (
          <div className="mt-2 overflow-x-auto">
            <table className="w-full min-w-[640px] text-sm">
              <thead>
                <tr className="border-b text-left text-xs text-muted-foreground">
                  <th className="py-2 font-normal">Time</th>
                  <th className="py-2 font-normal">{persona.entity.singular}</th>
                  <th className="py-2 text-right font-normal">Amount</th>
                  <th className="py-2 pl-4 font-normal">Channel</th>
                  <th className="py-2 font-normal">Risk</th>
                  <th className="py-2 font-normal">Decision</th>
                  <th className="py-2 font-normal">Truth</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((r) => (
                  <tr key={r.id} className="animate-slide-in border-b border-border/60">
                    <td className="py-1.5 font-mono text-xs text-muted-foreground">{new Date(r.at).toLocaleTimeString()}</td>
                    <td className="py-1.5 font-mono text-xs">{r.customerId}</td>
                    <td className="py-1.5 text-right font-mono tabular">{money(r.amount, persona.currency, 2)}</td>
                    <td className="py-1.5 pl-4 text-xs text-muted-foreground">
                      {r.cardPresent ? persona.channel.cardPresent.on : persona.channel.cardPresent.off}
                      {r.international ? ` · ${persona.channel.international.on}` : ''}
                    </td>
                    <td className="py-1.5">
                      <span className="flex items-center gap-2">
                        <span className="h-1.5 w-20 overflow-hidden rounded-full bg-muted">
                          <span className={cn('block h-full', DECISION_BG[r.decision])} style={{ width: `${Math.max(r.prob * 100, 2)}%` }} />
                        </span>
                        <span className="font-mono text-xs tabular">{Math.round(r.prob * 100)}%</span>
                      </span>
                    </td>
                    <td className="py-1.5">
                      <DecisionPill decision={r.decision} persona={persona} />
                    </td>
                    <td className="py-1.5 text-xs">
                      {r.isFraud ? <span className="text-decline">fraud</span> : <span className="text-muted-foreground">legit</span>}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </div>
    </div>
  );
}
