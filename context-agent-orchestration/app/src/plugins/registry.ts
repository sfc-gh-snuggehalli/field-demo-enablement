// Plugin registry: composer extensions (MCP servers, skills, ...) behind one interface so
// new extension types can be registered later. Items persist in localStorage for the demo.
import { useSyncExternalStore } from "react";
import type { McpConnection, SkillDef } from "../../shared/protocol";

export interface ExtensionItem {
  id: string;
  name: string;
  enabled: boolean;
}

export interface ExtensionType<T extends ExtensionItem> {
  id: string;
  label: string;
  storageKey: string;
  defaults: T[];
  /** Contribution to the chat request. */
  toRequest(enabled: T[]): Record<string, unknown>;
}

type AnyType = ExtensionType<any>;
const types = new Map<string, AnyType>();
const items = new Map<string, ExtensionItem[]>();
const subs = new Set<() => void>();
let version = 0;

export function registerExtensionType<T extends ExtensionItem>(t: ExtensionType<T>): void {
  types.set(t.id, t);
  let stored: T[] | undefined;
  try {
    stored = JSON.parse(localStorage.getItem(t.storageKey) || "null") ?? undefined;
  } catch {
    stored = undefined;
  }
  items.set(t.id, stored ?? t.defaults);
}

function save(typeId: string) {
  localStorage.setItem(types.get(typeId)!.storageKey, JSON.stringify(items.get(typeId)));
  version++;
  subs.forEach((f) => f());
}

export function listItems<T extends ExtensionItem>(typeId: string): T[] {
  return (items.get(typeId) ?? []) as T[];
}

export function upsertItem(typeId: string, item: ExtensionItem): void {
  const list = listItems(typeId).filter((i) => i.id !== item.id);
  items.set(typeId, [...list, item]);
  save(typeId);
}

export function removeItem(typeId: string, id: string): void {
  items.set(typeId, listItems(typeId).filter((i) => i.id !== id));
  save(typeId);
}

export function toggleItem(typeId: string, id: string, enabled?: boolean): void {
  items.set(typeId, listItems(typeId).map((i) => (i.id === id ? { ...i, enabled: enabled ?? !i.enabled } : i)));
  save(typeId);
}

/** Merged request contribution of every extension type. */
export function requestContributions(): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  for (const t of types.values()) Object.assign(out, t.toRequest(listItems(t.id).filter((i) => i.enabled)));
  return out;
}

export function useExtensions(): number {
  return useSyncExternalStore((f) => (subs.add(f), () => subs.delete(f)), () => version);
}

export function extensionTypes(): AnyType[] {
  return [...types.values()];
}

// ---- Built-in extension types -------------------------------------------------------

/** Stored in localStorage without the auth header: that goes to the proxy once
 *  (PUT /api/mcp/credentials/:id) and is never read back. */
export type McpItem = Omit<McpConnection, "authHeader"> & { hasAuth?: boolean };

export async function saveMcpCredential(id: string, authHeader: string): Promise<boolean> {
  const r = await fetch(`/api/mcp/credentials/${encodeURIComponent(id)}`, { method: "PUT", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ authHeader }) }).catch(() => undefined);
  return !!r?.ok;
}

export async function deleteMcpCredential(id: string): Promise<void> {
  await fetch(`/api/mcp/credentials/${encodeURIComponent(id)}`, { method: "DELETE" }).catch(() => undefined);
}
export type SkillItem = SkillDef & { enabled: boolean; stagePath?: string };

export const SAMPLE_SKILLS: SkillItem[] = [
  // Skills are appended to the instructions on the lite path only ("+ console tools" target).
  // Named agents and the profile carry their own instructions, so skills do not apply there.
  {
    id: "account-brief",
    name: "Account 360 Brief",
    description: "One-screen brief for an account across GMV, adoption, partners and pipeline.",
    enabled: false,
    instructions: "Write an account brief: last 12 months of net GMV with the trend, active features, partner apps, open pipeline and health score, then two risks and two next actions. Use the certified metric definitions and name the definition you used. If the browser tools are available, open /apps/console/accounts/<account id>.",
  },
  {
    id: "explain-the-number",
    name: "Explain the Number",
    description: "State the definition, filters and time window behind every number.",
    enabled: false,
    instructions: "For every number in the answer, add one line: the metric definition (certified or team variant), the filters and the time window. If two definitions exist (for example active merchants), show both and say which one is certified.",
  },
];

registerExtensionType<McpItem>({
  id: "mcp",
  label: "MCP servers",
  storageKey: "meridian.mcp",
  defaults: [],
  toRequest: (enabled) => ({ mcp: enabled.map(({ id, name, url, enabled: on }) => ({ id, name, url, enabled: on })) }),
});

registerExtensionType<SkillItem>({
  id: "skill",
  label: "Skills",
  storageKey: "meridian.skills",
  defaults: SAMPLE_SKILLS,
  toRequest: (enabled) => ({ skills: enabled.map(({ id, name, description, instructions, stagePath }) => ({ id, name, description, instructions, stagePath })) }),
});

// One-time migration: older builds kept MCP auth headers in localStorage. Hand them to the
// proxy and strip them from the browser.
{
  const legacy = listItems<McpItem & { authHeader?: string }>("mcp").filter((c) => c.authHeader);
  if (legacy.length) {
    for (const c of legacy) void saveMcpCredential(c.id, c.authHeader!);
    for (const { authHeader: _a, ...c } of legacy) upsertItem("mcp", { ...c, hasAuth: true } as McpItem);
  }
}
