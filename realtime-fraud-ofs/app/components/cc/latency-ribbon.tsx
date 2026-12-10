'use client';

import { cn } from '@/lib/utils';
import { ms } from './shared';

export interface Timings {
  featuresMs: number;
  scoreMs: number;
  decisionMs: number;
  ingestMs: number | null;
  ingestServerMs: number | null;
  serverFeatureMs: number;
}

/**
 * The decision's time budget, drawn to scale. Solid = time measured inside Snowflake
 * (Online Feature Store server diagnostics); hatched = network and TLS between this client
 * and Snowflake. The split keeps a laptop's round trip from being read as platform latency.
 */
export function LatencyRibbon({ t, benchmarkP50 }: { t: Timings; benchmarkP50?: number | null }) {
  const total = Math.max(t.featuresMs + t.scoreMs, 1);
  const featW = (t.featuresMs / total) * 100;
  const srvW = Math.min(t.serverFeatureMs / Math.max(t.featuresMs, 1), 1) * 100;

  return (
    <div className="space-y-3" aria-label={`Decision took ${ms(t.decisionMs)}; feature reads took ${ms(t.serverFeatureMs)} inside Snowflake`}>
      <div className="flex h-11 w-full overflow-hidden rounded-md border border-white/10">
        <div className="relative flex h-full items-stretch text-brand" style={{ width: `${featW}%` }}>
          <div className="h-full bg-brand" style={{ width: `${Math.max(srvW, 1.5)}%` }} />
          <div className="hatch h-full flex-1 opacity-40" />
          <span className="absolute inset-0 flex items-center px-3 text-xs font-medium text-stage-foreground">
            <span className="truncate rounded bg-stage/80 px-1.5 py-0.5">Features · {ms(t.featuresMs)}</span>
          </span>
        </div>
        <div className="relative flex-1 border-l border-white/10 bg-white/[0.04] text-review">
          <div className="hatch absolute inset-0 opacity-25" />
          <span className="absolute inset-0 flex items-center px-3 text-xs font-medium text-stage-foreground">
            <span className="truncate rounded bg-stage/80 px-1.5 py-0.5">Model via Gateway · {ms(t.scoreMs)}</span>
          </span>
        </div>
      </div>
      <dl className="grid grid-cols-2 gap-x-6 gap-y-1 text-xs text-stage-muted sm:grid-cols-4">
        <div>
          <dt className="flex items-center gap-1.5">
            <span className="inline-block size-2 rounded-sm bg-brand" aria-hidden /> Feature reads, in Snowflake
          </dt>
          <dd className="font-mono text-sm text-stage-foreground">{ms(t.serverFeatureMs)}</dd>
        </div>
        <div>
          <dt className="flex items-center gap-1.5">
            <span className={cn('hatch inline-block size-2 rounded-sm text-brand')} aria-hidden /> Network to this client
          </dt>
          <dd className="font-mono text-sm text-stage-foreground">{ms(Math.max(t.featuresMs - t.serverFeatureMs, 0))}</dd>
        </div>
        <div>
          <dt>Stream ingest, after the decision</dt>
          <dd className="font-mono text-sm text-stage-foreground">{t.ingestMs === null ? 'off' : ms(t.ingestMs)}</dd>
        </div>
        <div>
          <dt>In-region benchmark, end to end</dt>
          <dd className="font-mono text-sm text-stage-foreground">{benchmarkP50 ? `p50 ${ms(benchmarkP50)}` : 'not run yet'}</dd>
        </div>
      </dl>
    </div>
  );
}
