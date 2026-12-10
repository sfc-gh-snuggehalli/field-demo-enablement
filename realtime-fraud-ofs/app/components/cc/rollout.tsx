'use client';

import { ChartTooltip } from '@/components/chart-utils';
import {
  Dialog,
  DialogClose,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from '@/components/ui/dialog';
import type { Persona } from '@/lib/persona';
import { cn } from '@/lib/utils';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { Loader2, Undo2 } from 'lucide-react';
import { useMemo, useState } from 'react';
import { Bar, BarChart, ResponsiveContainer, Tooltip, XAxis, YAxis } from 'recharts';
import { api, ErrorNote, Kicker, ms, pct } from './shared';

interface Version {
  version: string;
  comment: string;
  isDefault: boolean;
  createdOn: string;
  metrics: Record<string, number>;
  service: string | null;
}
interface RolloutOut {
  versions: Version[];
  split: { V1: number; V2: number } | null;
  traffic: { version: string; minute: string; n: number }[];
}

const STEPS = [
  { v1: 100, v2: 0, label: 'All on V1' },
  { v1: 90, v2: 10, label: 'Canary 10%' },
  { v1: 50, v2: 50, label: '50 / 50' },
  { v1: 0, v2: 100, label: 'Promote V2' },
];

export function Rollout({ persona }: { persona: Persona }) {
  const qc = useQueryClient();
  const q = useQuery({ queryKey: ['rollout'], queryFn: () => api<RolloutOut>('/api/rollout'), refetchInterval: 15_000 });
  const [pending, setPending] = useState<{ v1: number; v2: number } | null>(null);
  const shift = useMutation({
    mutationFn: (s: { v1: number; v2: number }) =>
      api<{ split: RolloutOut['split']; ms: number }>('/api/rollout', { method: 'POST', body: JSON.stringify(s) }),
    onSuccess: () => {
      setPending(null);
      qc.invalidateQueries({ queryKey: ['rollout'] });
      qc.invalidateQueries({ queryKey: ['overview'] });
    },
  });

  const split = q.data?.split;
  const versions = q.data?.versions ?? [];
  const v1 = versions.find((v) => v.version === 'V1');
  const v2 = versions.find((v) => v.version === 'V2');

  const traffic = useMemo(() => {
    const byMinute = new Map<string, { minute: string; V1: number; V2: number }>();
    for (const t of q.data?.traffic ?? []) {
      const key = new Date(t.minute).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
      const row = byMinute.get(key) ?? { minute: key, V1: 0, V2: 0 };
      if (t.version === 'V1' || t.version === 'V2') row[t.version] += t.n;
      byMinute.set(key, row);
    }
    return [...byMinute.values()];
  }, [q.data]);

  const metricRows: { key: string; label: string; fmt: (v: number) => string }[] = [
    { key: persona.headlineMetric.key, label: persona.headlineMetric.label, fmt: (v) => pct(v, 1) },
    { key: 'auc_roc', label: 'ROC AUC', fmt: (v) => v.toFixed(3) },
    { key: 'precision', label: 'Precision at 0.5', fmt: (v) => pct(v, 1) },
    { key: 'recall', label: 'Recall at 0.5', fmt: (v) => pct(v, 1) },
    { key: 'false_positive_rate', label: 'False-positive rate', fmt: (v) => pct(v, 2) },
  ];

  return (
    <div className="space-y-6">
      <p className="animate-rise max-w-2xl text-sm leading-relaxed text-muted-foreground">{persona.talkTrack.rollout}</p>
      <ErrorNote error={q.error ?? shift.error} />

      <div className="stage-grid animate-rise rounded-xl bg-stage p-6 text-stage-foreground sm:p-8" style={{ animationDelay: '80ms' }}>
        <div className="grid gap-8 md:grid-cols-2">
          {[v1, v2].map((v, i) =>
            v ? (
              <div key={v.version}>
                <p className="text-sm text-stage-muted">{i === 0 ? 'Production' : 'Challenger'} · {v.service ?? 'no service'}</p>
                <p className="font-display text-5xl font-semibold tracking-tight">
                  {v.version}
                  <span className="ml-3 align-middle font-mono text-base font-normal text-stage-muted">
                    {split ? `${split[v.version as 'V1' | 'V2']}% of traffic` : ''}
                  </span>
                </p>
                <p className="mt-1 text-sm text-stage-muted">{v.comment.split('|')[0]}</p>
                <dl className="mt-4 space-y-1.5">
                  {metricRows.map((m) => {
                    const val = v.metrics[m.key];
                    const other = (i === 0 ? v2 : v1)?.metrics[m.key];
                    const better = val !== undefined && other !== undefined && (m.key === 'false_positive_rate' ? val < other : val > other);
                    return (
                      <div key={m.key} className="flex items-baseline justify-between gap-4 border-b border-white/10 pb-1.5 text-sm">
                        <dt className="text-stage-muted">{m.label}</dt>
                        <dd className={cn('font-mono tabular', better && 'text-approve')}>{val === undefined ? '—' : m.fmt(val)}</dd>
                      </div>
                    );
                  })}
                </dl>
              </div>
            ) : (
              <p key={i} className="text-stage-muted">
                {q.isPending ? 'Loading versions…' : `Version V${i + 1} not registered yet.`}
              </p>
            ),
          )}
        </div>

        <div className="mt-8">
          <div className="flex items-baseline justify-between text-sm">
            <span>Gateway traffic split</span>
            <span className="font-mono text-stage-muted">same URL for every client</span>
          </div>
          <div className="mt-2 flex h-10 w-full overflow-hidden rounded-md" role="img" aria-label={split ? `V1 ${split.V1}%, V2 ${split.V2}%` : 'Split unknown'}>
            {/* Widths come from the split; padding only when a segment is wide enough to label, so a
                0% segment really is zero width. */}
            <div
              className={cn('flex items-center bg-brand font-mono text-sm font-semibold text-stage transition-[width] duration-700', (split?.V1 ?? 50) > 8 && 'px-3')}
              style={{ width: `${split?.V1 ?? 50}%` }}
            >
              {split && split.V1 > 8 ? `V1 ${split.V1}%` : ''}
            </div>
            <div
              className={cn('flex items-center justify-end bg-review font-mono text-sm font-semibold text-stage transition-[width] duration-700', (split?.V2 ?? 50) > 8 && 'px-3')}
              style={{ width: `${split?.V2 ?? 50}%` }}
            >
              {split && split.V2 > 8 ? `V2 ${split.V2}%` : ''}
            </div>
          </div>
          <div className="mt-4 flex flex-wrap gap-2">
            {STEPS.map((s) => {
              const active = split?.V1 === s.v1 && split?.V2 === s.v2;
              return (
                <button
                  key={s.label}
                  disabled={active || shift.isPending}
                  onClick={() => setPending(s)}
                  className={cn(
                    'rounded-md border border-white/15 px-4 py-2 text-sm transition-colors',
                    active ? 'bg-stage-foreground text-stage' : 'hover:bg-white/10',
                  )}
                >
                  {s.label}
                </button>
              );
            })}
            <button
              disabled={shift.isPending || split?.V1 === 100}
              onClick={() => setPending({ v1: 100, v2: 0 })}
              className="ml-auto flex items-center gap-2 rounded-md border border-decline/50 px-4 py-2 text-sm text-decline hover:bg-decline/10 disabled:opacity-40"
            >
              <Undo2 className="size-4" aria-hidden /> Roll back to V1
            </button>
          </div>
          {shift.data && <p className="mt-2 font-mono text-xs text-stage-muted">ALTER GATEWAY applied in {ms(shift.data.ms)}; routing converges within a minute.</p>}
        </div>
      </div>

      <div className="animate-rise" style={{ animationDelay: '160ms' }}>
        <Kicker>Requests per minute by version, from auto-captured inference logs</Kicker>
        <div className="mt-3 h-48">
          {traffic.length ? (
            <ResponsiveContainer width="100%" height="100%">
              <BarChart data={traffic} margin={{ top: 4, right: 4, bottom: 0, left: 0 }}>
                <XAxis dataKey="minute" tick={{ fill: 'var(--chart-axis)', fontSize: 11 }} axisLine={false} tickLine={false} minTickGap={24} />
                <YAxis width={36} tick={{ fill: 'var(--chart-axis)', fontSize: 11 }} axisLine={false} tickLine={false} allowDecimals={false} />
                <Tooltip content={<ChartTooltip />} cursor={{ fill: 'var(--accent)' }} />
                <Bar dataKey="V1" stackId="a" fill="var(--brand)" isAnimationActive={false} />
                <Bar dataKey="V2" stackId="a" fill="var(--review)" radius={[3, 3, 0, 0]} isAnimationActive={false} />
              </BarChart>
            </ResponsiveContainer>
          ) : (
            <p className="text-sm text-muted-foreground">
              {q.isPending ? 'Loading…' : 'No Gateway traffic in the last 30 minutes. Start the live feed to generate some.'}
            </p>
          )}
        </div>
        <p className="mt-1 text-xs text-muted-foreground">Captured logs land asynchronously, typically within a minute.</p>
      </div>

      <Dialog open={pending !== null} onOpenChange={(o) => !o && setPending(null)}>
        <DialogContent>
          <DialogHeader>
            <DialogTitle className="font-display">
              Route {pending?.v1}% to V1 and {pending?.v2}% to V2?
            </DialogTitle>
            <DialogDescription>
              This runs ALTER GATEWAY on FRAUD_OFS_GATEWAY. Live callers keep the same URL; the new split takes effect within about a minute and can be reversed at any time.
            </DialogDescription>
          </DialogHeader>
          <DialogFooter>
            <DialogClose className="rounded-md border px-4 py-2 text-sm">Cancel</DialogClose>
            <button
              onClick={() => pending && shift.mutate(pending)}
              disabled={shift.isPending}
              className="flex items-center gap-2 rounded-md bg-foreground px-4 py-2 text-sm font-semibold text-background"
            >
              {shift.isPending && <Loader2 className="size-4 animate-spin" aria-hidden />}
              Apply split
            </button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </div>
  );
}
