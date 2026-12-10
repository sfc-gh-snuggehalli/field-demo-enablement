'use client';

import type { Persona } from '@/lib/persona';
import { cn } from '@/lib/utils';

export type Decision = 'APPROVE' | 'REVIEW' | 'DECLINE';

export async function api<T>(path: string, init?: RequestInit): Promise<T> {
  const res = await fetch(path, {
    ...init,
    headers: { 'Content-Type': 'application/json', ...(init?.headers ?? {}) },
    cache: 'no-store',
  });
  const body = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error((body as { error?: string }).error ?? `Request failed (${res.status})`);
  return body as T;
}

export const DECISION_TEXT: Record<Decision, string> = {
  APPROVE: 'text-approve',
  REVIEW: 'text-review',
  DECLINE: 'text-decline',
};
export const DECISION_BG: Record<Decision, string> = {
  APPROVE: 'bg-approve',
  REVIEW: 'bg-review',
  DECLINE: 'bg-decline',
};

export function DecisionPill({ decision, persona, className }: { decision: Decision; persona: Persona; className?: string }) {
  return (
    <span
      className={cn(
        'inline-flex items-center gap-1.5 rounded-full border px-2 py-0.5 text-xs font-medium whitespace-nowrap',
        decision === 'APPROVE' && 'border-approve/40 text-approve',
        decision === 'REVIEW' && 'border-review/40 text-review',
        decision === 'DECLINE' && 'border-decline/40 text-decline',
        className,
      )}
    >
      <span className={cn('size-1.5 rounded-full', DECISION_BG[decision])} aria-hidden />
      {persona.decisions[decision].label}
    </span>
  );
}

export function label(persona: Persona, col: string) {
  return persona.featureLabels[col] ?? col.replaceAll('_', ' ').toLowerCase();
}

export function ms(v: number | null | undefined) {
  if (v === null || v === undefined || !Number.isFinite(v)) return '—';
  return v >= 1000 ? `${(v / 1000).toFixed(2)} s` : `${Math.round(v)} ms`;
}

export function money(v: number, currency = 'USD', digits = 0) {
  return new Intl.NumberFormat('en-US', { style: 'currency', currency, maximumFractionDigits: digits }).format(v);
}

export function pct(v: number | null | undefined, digits = 0) {
  if (v === null || v === undefined || !Number.isFinite(v)) return '—';
  return `${(v * 100).toFixed(digits)}%`;
}

/** Small uppercase kicker used sparingly for section labels. */
export function Kicker({ children, className }: { children: React.ReactNode; className?: string }) {
  return <p className={cn('text-[11px] font-medium tracking-[0.14em] text-muted-foreground uppercase', className)}>{children}</p>;
}

export function ErrorNote({ error }: { error: unknown }) {
  if (!error) return null;
  return (
    <p role="alert" className="rounded-md border border-decline/30 bg-decline/10 px-3 py-2 text-sm text-decline">
      {error instanceof Error ? error.message : String(error)}
    </p>
  );
}
