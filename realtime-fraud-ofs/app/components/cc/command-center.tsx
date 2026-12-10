'use client';

import { ThemeToggle } from '@/components/theme-toggle';
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from '@/components/ui/select';
import type { Persona } from '@/lib/persona';
import { cn } from '@/lib/utils';
import { useQuery } from '@tanstack/react-query';
import { Activity, Gauge, GitBranch, Radar, ShieldCheck } from 'lucide-react';
import { useEffect, useState } from 'react';
import { Decide } from './decide';
import { Feed } from './feed';
import { Monitor } from './monitor';
import { Rollout } from './rollout';
import { api } from './shared';
import { StatusSheet, type Overview } from './status-sheet';

const VIEWS = [
  { id: 'decide', label: 'Decide', icon: Gauge },
  { id: 'feed', label: 'Live feed', icon: Activity },
  { id: 'rollout', label: 'Rollout', icon: GitBranch },
  { id: 'monitor', label: 'Monitor', icon: Radar },
] as const;
type ViewId = (typeof VIEWS)[number]['id'];

export function CommandCenter({
  persona,
  personas,
  initialView,
}: {
  persona: Persona;
  personas: { id: string; label: string; audience: string }[];
  initialView: string;
}) {
  const [view, setView] = useState<ViewId>(
    (VIEWS.find((v) => v.id === initialView)?.id ?? 'decide') as ViewId,
  );
  const overview = useQuery({
    queryKey: ['overview'],
    queryFn: () => api<Overview>('/api/overview'),
    refetchInterval: 30_000,
  });

  // Keep the view in the URL so a tab can be bookmarked, shared and reloaded.
  useEffect(() => {
    const url = new URL(window.location.href);
    url.searchParams.set('view', view);
    window.history.replaceState(null, '', url);
  }, [view]);

  const healthy =
    overview.data &&
    overview.data.onlineService.status === 'RUNNING' &&
    overview.data.services.length > 0 &&
    overview.data.services.every((s) => s.status === 'RUNNING');

  return (
    <div className="mx-auto flex min-h-screen max-w-[1440px] flex-col px-4 pb-10 sm:px-6">
      <header className="flex flex-wrap items-center gap-x-6 gap-y-3 border-b py-4">
        <div className="flex min-w-0 items-center gap-3">
          <ShieldCheck className="size-6 shrink-0 text-brand" aria-hidden />
          <div className="min-w-0">
            <h1 className="truncate font-display text-xl leading-tight font-semibold tracking-tight">{persona.appTitle}</h1>
            <p className="truncate text-xs text-muted-foreground">{persona.org}</p>
          </div>
        </div>

        <nav role="tablist" aria-label="Views" className="order-3 flex w-full gap-1 overflow-x-auto sm:order-none sm:w-auto">
          {VIEWS.map((v) => (
            <button
              key={v.id}
              role="tab"
              aria-selected={view === v.id}
              onClick={() => setView(v.id)}
              className={cn(
                'flex items-center gap-1.5 rounded-md px-3 py-1.5 text-sm whitespace-nowrap transition-colors',
                view === v.id ? 'bg-foreground text-background' : 'text-muted-foreground hover:bg-accent hover:text-foreground',
              )}
            >
              <v.icon className="size-4" aria-hidden />
              {v.label}
            </button>
          ))}
        </nav>

        <div className="flex w-full min-w-0 items-center gap-2 sm:ml-auto sm:w-auto">
          {personas.length > 1 && (
            <Select
              value={persona.id}
              onValueChange={(id) => {
                const url = new URL(window.location.href);
                url.searchParams.set('persona', id);
                window.location.assign(url);
              }}
            >
              <SelectTrigger aria-label="Audience" className="min-w-0 flex-1 sm:w-auto sm:max-w-56 sm:flex-none">
                <SelectValue />
              </SelectTrigger>
              <SelectContent align="end">
                {personas.map((p) => (
                  <SelectItem key={p.id} value={p.id} description={p.audience}>
                    {p.label}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          )}
          <StatusSheet overview={overview.data} loading={overview.isPending} healthy={Boolean(healthy)} />
          <ThemeToggle />
        </div>
      </header>

      <main className="flex-1 pt-6">
        {view === 'decide' && <Decide persona={persona} overview={overview.data} />}
        {view === 'feed' && <Feed persona={persona} />}
        {view === 'rollout' && <Rollout persona={persona} />}
        {view === 'monitor' && <Monitor persona={persona} />}
      </main>
    </div>
  );
}
