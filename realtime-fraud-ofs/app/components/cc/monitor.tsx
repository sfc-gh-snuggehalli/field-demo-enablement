'use client';

import type { Persona } from '@/lib/persona';
import { cn } from '@/lib/utils';
import { useQuery } from '@tanstack/react-query';
import { api, ErrorNote, Kicker, money, pct } from './shared';

interface AB {
  version: string;
  n: number;
  fraud: number;
  flagged: number;
  caught: number;
  recall: number | null;
  precision: number | null;
  falsePositiveRate: number | null;
  auc: number | null;
  fraudUsd: number;
  caughtUsd: number;
  avgPFraud: number | null;
  avgPLegit: number | null;
}
interface MonitorOut {
  ab: AB[];
  auc: Record<string, { at: string; value: number }[]>;
  threshold: number;
  window: string;
}

/** A pair of horizontal bars, one per version, on a shared 0-100% scale. */
function Compare({ title, a, b, fmt = (v: number) => pct(v, 1), note }: { title: string; a?: number | null; b?: number | null; fmt?: (v: number) => string; note?: string }) {
  const rows = [
    { v: 'V1', x: a, color: 'bg-brand' },
    { v: 'V2', x: b, color: 'bg-review' },
  ];
  return (
    <div>
      <p className="text-sm">{title}</p>
      {note && <p className="text-xs text-stage-muted">{note}</p>}
      <div className="mt-2 space-y-1.5">
        {rows.map((r) => (
          <div key={r.v} className="grid grid-cols-[28px_1fr_64px] items-center gap-3">
            <span className="font-mono text-xs text-stage-muted">{r.v}</span>
            <span className="h-3 overflow-hidden rounded-sm bg-white/10">
              <span className={cn('animate-grow-x block h-full', r.color)} style={{ width: `${Math.min(Math.max((r.x ?? 0) * 100, 0), 100)}%` }} />
            </span>
            <span className="text-right font-mono text-sm tabular">{r.x === null || r.x === undefined ? '—' : fmt(r.x)}</span>
          </div>
        ))}
      </div>
    </div>
  );
}

export function Monitor({ persona }: { persona: Persona }) {
  const q = useQuery({
    queryKey: ['monitor', persona.id],
    queryFn: () => api<MonitorOut>(`/api/monitor?persona=${persona.id}`),
    refetchInterval: 30_000,
  });
  const v1 = q.data?.ab.find((r) => r.version === 'V1');
  const v2 = q.data?.ab.find((r) => r.version === 'V2');
  const usd = (r?: AB) => (r && r.fraudUsd ? r.caughtUsd / r.fraudUsd : null);
  const lead = v1?.auc != null && v2?.auc != null ? v2.auc - v1.auc : null;
  const aucV1 = q.data?.auc.V1?.at(-1)?.value;
  const aucV2 = q.data?.auc.V2?.at(-1)?.value;

  return (
    <div className="space-y-6">
      <p className="animate-rise max-w-2xl text-sm leading-relaxed text-muted-foreground">{persona.talkTrack.monitor}</p>
      <ErrorNote error={q.error} />

      <div className="stage-grid animate-rise rounded-xl bg-stage p-6 text-stage-foreground sm:p-8" style={{ animationDelay: '80ms' }}>
        {q.isPending ? (
          <p className="text-stage-muted">Joining captured inference logs to ground truth…</p>
        ) : !v1 && !v2 ? (
          <div className="max-w-xl">
            <p className="font-display text-3xl font-semibold">No labelled traffic yet.</p>
            <p className="mt-2 text-stage-muted">
              Run notebook 04, or set the Gateway to 50/50 on the Rollout tab and start the live feed: every simulated {persona.event.singular.toLowerCase()} writes its label, and results appear here within a minute.
            </p>
          </div>
        ) : (
          <div className="grid gap-10 lg:grid-cols-[1fr_1.2fr]">
            <div>
              <p className="text-sm text-stage-muted">Live ROC AUC on labelled traffic, {q.data?.window}</p>
              <div className="mt-1 flex items-baseline gap-6">
                {[v1, v2].map((r, i) => (
                  <div key={i}>
                    <p className="font-mono text-xs text-stage-muted">V{i + 1}</p>
                    <p className={cn('font-display text-6xl font-semibold tracking-tight tabular sm:text-7xl', i === 1 && lead !== null && lead > 0 ? 'text-approve' : '')}>
                      {r?.auc != null ? r.auc.toFixed(3) : '—'}
                    </p>
                  </div>
                ))}
              </div>
              <p className="mt-2 text-sm text-stage-muted">
                Threshold-free ranking quality, computed from the captured requests and their labels.
                {lead !== null && ` V2 ${lead >= 0 ? 'leads' : 'trails'} by ${Math.abs(lead).toFixed(3)}.`}
              </p>
              <dl className="mt-6 grid grid-cols-2 gap-4 text-sm">
                {[v1, v2].map((r, i) =>
                  r ? (
                    <div key={r.version}>
                      <dt className="font-mono text-xs text-stage-muted">{r.version}</dt>
                      <dd className="mt-1 space-y-0.5">
                        <p>
                          <span className="font-mono">{r.n.toLocaleString()}</span> labelled requests
                        </p>
                        <p>
                          <span className="font-mono">{r.caught}</span>/<span className="font-mono">{r.fraud}</span> fraud caught
                        </p>
                        <p>
                          {money(r.caughtUsd, persona.currency)} of {money(r.fraudUsd, persona.currency)}
                        </p>
                      </dd>
                    </div>
                  ) : (
                    <div key={i} className="text-stage-muted">
                      V{i + 1}: no labelled traffic in window
                    </div>
                  ),
                )}
              </dl>
            </div>
            <div className="space-y-6">
              <p className="text-sm text-stage-muted">At the operating threshold ({Math.round((q.data?.threshold ?? 0.5) * 100)}% fraud probability)</p>
              <Compare title="Fraud dollars stopped" a={usd(v1)} b={usd(v2)} />
              <Compare title="Recall (fraud caught)" a={v1?.recall} b={v2?.recall} />
              <Compare title="Precision (flags that were fraud)" a={v1?.precision} b={v2?.precision} />
              <Compare title="False-positive rate (good customers flagged)" a={v1?.falsePositiveRate} b={v2?.falsePositiveRate} fmt={(v) => pct(v, 2)} />
              <Compare
                title="ROC AUC, gateway model monitor"
                note="Hourly aggregate; appears after the monitor's first refresh"
                a={aucV1}
                b={aucV2}
                fmt={(v) => v.toFixed(3)}
              />
            </div>
          </div>
        )}
      </div>

      <div className="animate-rise grid gap-6 text-sm text-muted-foreground md:grid-cols-3" style={{ animationDelay: '160ms' }}>
        <div>
          <Kicker>Where these numbers come from</Kicker>
          <p className="mt-2">
            <span className="font-mono text-xs">INFERENCE_TABLE(&apos;FRAUD_OFS_MODEL&apos;)</span> joined to{' '}
            <span className="font-mono text-xs">FRAUD_GROUND_TRUTH</span> on the transaction id each request carries in{' '}
            <span className="font-mono text-xs">extra_columns</span>. Computed live on every refresh.
          </p>
        </div>
        <div>
          <Kicker>Monitors</Kicker>
          <p className="mt-2">
            <span className="font-mono text-xs">FRAUD_OFS_GATEWAY_MONITOR</span> compares services behind the Gateway (drift and performance).{' '}
            <span className="font-mono text-xs">FRAUD_OFS_MONITOR</span> tracks production V1 against its training baseline.
          </p>
        </div>
        <div>
          <Kicker>In Snowsight</Kicker>
          <p className="mt-2">AI &amp; ML › Models › Gateways › FRAUD_OFS_GATEWAY › Monitoring, for drift charts, confidence intervals and per-service latency.</p>
        </div>
      </div>
    </div>
  );
}
