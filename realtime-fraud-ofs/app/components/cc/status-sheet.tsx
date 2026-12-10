'use client';

import { Sheet, SheetContent, SheetDescription, SheetHeader, SheetTitle, SheetTrigger } from '@/components/ui/sheet';
import { cn } from '@/lib/utils';
import { Server } from 'lucide-react';
import { Kicker } from './shared';

export interface Overview {
  onlineService: { status: string; size: string | null };
  featureTables: { name: string; setupStatus: string; targetLag: string; schedulingState: string }[];
  services: { name: string; status: string }[];
  pools: { name: string; state: string; family: string }[];
  versions: { version: string; comment: string; isDefault: boolean; metrics: Record<string, number>; service: string | null }[];
  gateway: { name: string; split: { V1: number; V2: number } | null; provisioned: boolean };
  modelInputs: number;
  onlineViews: string[];
  benchmark: Record<string, unknown>[];
  checkedAt: string;
}

function Dot({ ok }: { ok: boolean }) {
  return <span className={cn('inline-block size-2 shrink-0 rounded-full', ok ? 'bg-approve' : 'bg-review')} aria-hidden />;
}

function Row({ name, value, ok }: { name: string; value: string; ok: boolean }) {
  return (
    <li className="flex items-center gap-3 py-1.5 text-sm">
      <Dot ok={ok} />
      <span className="min-w-0 flex-1 truncate font-mono text-xs">{name}</span>
      <span className="text-muted-foreground">{value}</span>
    </li>
  );
}

/** Everything the demo depends on, read live from Snowflake: the "is it all up?" check. */
export function StatusSheet({ overview, loading, healthy }: { overview?: Overview; loading: boolean; healthy: boolean }) {
  return (
    <Sheet>
      <SheetTrigger asChild>
        <button className="flex h-8 items-center gap-2 rounded-md border px-2.5 text-xs text-muted-foreground hover:bg-accent">
          <span
            className={cn('size-2 rounded-full', loading ? 'bg-muted-foreground animate-pulse-dot' : healthy ? 'bg-approve' : 'bg-review')}
            aria-hidden
          />
          <Server className="size-3.5" aria-hidden />
          <span className="hidden sm:inline">{loading ? 'Checking' : healthy ? 'All systems live' : 'Attention'}</span>
        </button>
      </SheetTrigger>
      <SheetContent className="w-full overflow-y-auto sm:max-w-md">
        <SheetHeader>
          <SheetTitle className="font-display">Under the hood</SheetTitle>
          <SheetDescription>Live status of every Snowflake object this demo uses.</SheetDescription>
        </SheetHeader>
        {overview && (
          <div className="space-y-6 px-4 pb-6">
            <section>
              <Kicker>Online Feature Store</Kicker>
              <ul className="mt-2 divide-y">
                <Row
                  name="Online service (Postgres)"
                  value={`${overview.onlineService.status}${overview.onlineService.size ? ` · ${overview.onlineService.size}` : ''}`}
                  ok={overview.onlineService.status === 'RUNNING'}
                />
                {overview.featureTables.map((t) => (
                  <Row key={t.name} name={t.name} value={`${t.setupStatus.replace('SETUP_', '').toLowerCase()} · lag ${t.targetLag}`} ok={t.setupStatus === 'SETUP_READY'} />
                ))}
              </ul>
            </section>
            <section>
              <Kicker>Model serving</Kicker>
              <ul className="mt-2 divide-y">
                {overview.services.map((s) => (
                  <Row key={s.name} name={s.name} value={s.status.toLowerCase()} ok={s.status === 'RUNNING'} />
                ))}
                <Row
                  name={overview.gateway.name.split('.').pop() ?? 'Gateway'}
                  value={overview.gateway.split ? `V1 ${overview.gateway.split.V1}% · V2 ${overview.gateway.split.V2}%` : 'provisioning'}
                  ok={overview.gateway.provisioned}
                />
                {overview.pools.map((p) => (
                  <Row key={p.name} name={p.name} value={`${p.state.toLowerCase()} · ${p.family}`} ok={['ACTIVE', 'IDLE'].includes(p.state)} />
                ))}
              </ul>
            </section>
            <section>
              <Kicker>Model registry</Kicker>
              <ul className="mt-2 divide-y">
                {overview.versions.map((v) => (
                  <Row key={v.version} name={`FRAUD_OFS_MODEL ${v.version}`} value={`AUC ${(v.metrics.auc_roc ?? 0).toFixed(3)}`} ok />
                ))}
              </ul>
              <p className="mt-2 text-xs text-muted-foreground">
                {overview.modelInputs} model inputs, read from the registered signature. Checked{' '}
                {new Date(overview.checkedAt).toLocaleTimeString()}.
              </p>
            </section>
          </div>
        )}
      </SheetContent>
    </Sheet>
  );
}
