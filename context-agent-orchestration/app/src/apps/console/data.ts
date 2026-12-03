// Shared fetch for the console pages. The persona travels as a query parameter; the server
// validates it against PERSONA_PAT_FILES and never returns credentials.
import { useEffect, useState } from "react";
import { useSettings } from "../../settings/settings";

export function useConsoleData<T>(path: string | null): { data?: T; error?: string; loading: boolean } {
  const { persona } = useSettings();
  const [state, setState] = useState<{ data?: T; error?: string; loading: boolean }>({ loading: !!path });
  useEffect(() => {
    if (!path) return;
    const ctrl = new AbortController();
    setState({ loading: true });
    const sep = path.includes("?") ? "&" : "?";
    fetch(`/api/console/${path}${persona ? `${sep}persona=${encodeURIComponent(persona)}` : ""}`, { signal: ctrl.signal })
      .then(async (r) => {
        if (r.status === 404) return setState({ loading: false, error: "Not visible to this persona (or not found)." });
        const body = await r.json().catch(() => ({}));
        if (!r.ok) return setState({ loading: false, error: body.error ?? `Request failed (${r.status})` });
        setState({ loading: false, data: body as T });
      })
      .catch((e) => !ctrl.signal.aborted && setState({ loading: false, error: e.message }));
    return () => ctrl.abort();
  }, [path, persona]);
  return state;
}

const usd = new Intl.NumberFormat("en-US", { style: "currency", currency: "USD", maximumFractionDigits: 0, notation: "compact" });
export const money = (v: unknown) => (v === null || v === undefined || v === "" ? "—" : usd.format(Number(v)));
export const num = (v: unknown, digits = 0) => (v === null || v === undefined || v === "" ? "—" : Number(v).toLocaleString("en-US", { maximumFractionDigits: digits }));
