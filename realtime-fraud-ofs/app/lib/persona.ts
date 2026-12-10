/**
 * Personas re-skin the same app for an audience: titles, nouns, decision labels, presets,
 * feature labels and talk track. Data, models and SQL never change. Add a JSON file under
 * config/personas/, import it here, and select it with DEMO_PERSONA or ?persona=<id>.
 */
import defaultPersona from '@/config/personas/default.json';
import deposits from '@/config/personas/deposits.json';
import type { Txn } from './catalog';

export interface Preset {
  id: string;
  label: string;
  description: string;
  txn: Txn;
}

export interface Persona {
  id: string;
  /** Short name for the audience switcher. */
  label: string;
  audience: string;
  appTitle: string;
  org: string;
  tagline: string;
  entity: { singular: string; plural: string };
  event: { singular: string; plural: string };
  currency: string;
  thresholds: { review: number; decline: number };
  decisions: Record<'APPROVE' | 'REVIEW' | 'DECLINE', { label: string; hint: string }>;
  channel: {
    cardPresent: { on: string; off: string };
    international: { on: string; off: string };
  };
  headlineMetric: { key: string; label: string };
  presets: Preset[];
  burst: { label: string; description: string; count: number; txn: Txn };
  featureLabels: Record<string, string>;
  talkTrack: Record<'decide' | 'feed' | 'rollout' | 'monitor', string>;
}

const ALL_PERSONAS: Persona[] = [defaultPersona as Persona, deposits as Persona];

/**
 * Personas this deployment offers. DEMO_PERSONAS (comma-separated ids) limits the list, so
 * a shared deployment can show only the generic persona and never name a customer; unset
 * (local runs) offers all of them.
 */
export const PERSONAS: Persona[] = (() => {
  const allow = (process.env.DEMO_PERSONAS ?? '').split(',').map((s) => s.trim()).filter(Boolean);
  const list = allow.length ? ALL_PERSONAS.filter((p) => allow.includes(p.id)) : ALL_PERSONAS;
  return list.length ? list : [ALL_PERSONAS[0]];
})();

export function getPersona(id?: string | null): Persona {
  const want = id ?? process.env.DEMO_PERSONA ?? 'default';
  return PERSONAS.find((p) => p.id === want) ?? PERSONAS.find((p) => p.id === 'default') ?? PERSONAS[0];
}
