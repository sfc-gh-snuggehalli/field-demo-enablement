import { useRef, useState, type KeyboardEvent } from "react";
import type { PublicConfig } from "../../shared/protocol";
import type { BrandConfig } from "../brand/brand.config";
import { MODELS } from "../config/app.config";
import { listItems, useExtensions, type SkillItem } from "../plugins/registry";
import { updateSettings, useSettings } from "../settings/settings";

export function Composer({ brand, cfg, busy, onSend, onStop, onTools, powerAvailable, studioAvailable, context, clearContext, docked }: {
  brand: BrandConfig;
  cfg: PublicConfig | null;
  busy: boolean;
  onSend: (text: string) => void;
  onStop: () => void;
  onTools: () => void;
  powerAvailable: boolean;
  studioAvailable: boolean;
  context?: string;
  clearContext: () => void;
  docked: boolean;
}) {
  const s = useSettings();
  useExtensions();
  const [text, setText] = useState("");
  const ref = useRef<HTMLTextAreaElement>(null);
  const activeSkills = listItems<SkillItem>("skill").filter((x) => x.enabled);
  const activeMcp = listItems("mcp").filter((x) => x.enabled);
  const targets = cfg?.targets ?? [];
  const targetId = targets.some((t) => t.id === s.target) ? s.target : cfg?.defaultTarget ?? "";
  // Named agents bring their own models; only the lite path takes a model override.
  const lite = targets.find((t) => t.id === targetId)?.kind === "lite";
  const submit = () => {
    const t = text.trim();
    if (!t || busy) return;
    onSend(t);
    setText("");
  };
  const onKey = (e: KeyboardEvent<HTMLTextAreaElement>) => {
    if (e.key === "Enter" && !e.shiftKey) {
      e.preventDefault();
      submit();
    }
  };
  return (
    <div className={`composer ${docked ? "docked" : "hero"} ${s.powerMode && powerAvailable ? "power-on" : ""}`} data-testid="composer">
      {context && (
        <div className="ctx-chip" title={context}>
          <span className="ctx-text">Context: {context}</span>
          <button className="link-btn" aria-label="Remove context" onClick={clearContext}>×</button>
        </div>
      )}
      <textarea ref={ref} data-testid="composer-input" aria-label="Message" placeholder={brand.emptyPrompt} value={text} onChange={(e) => setText(e.target.value)} onKeyDown={onKey} rows={docked ? 1 : 3} />
      <div className="composer-row">
        <button className="btn ghost" onClick={onTools} data-testid="tools-menu" aria-label="Tools, MCP servers and skills">+ Tools</button>
        {activeSkills.map((k) => <span key={k.id} className="chip">{k.name}</span>)}
        {activeMcp.length ? <span className="chip">{activeMcp.length} MCP</span> : null}
        <span className="spacer" />
        <div className="composer-actions">
        {powerAvailable && (
          <label className={`toggle ${s.powerMode ? "on power" : ""}`} data-testid="power-toggle">
            <input type="checkbox" checked={s.powerMode} onChange={(e) => updateSettings({ powerMode: e.target.checked, studioMode: false })} /> Power Mode <span className="preview-tag">Preview</span>
          </label>
        )}
        {studioAvailable && (
          <label className={`toggle ${s.studioMode ? "on" : ""}`} data-testid="studio-toggle">
            <input type="checkbox" checked={s.studioMode} onChange={(e) => updateSettings({ studioMode: e.target.checked, powerMode: false })} /> Studio
          </label>
        )}
        {!!cfg?.personas.length && (
          <select aria-label="Persona" data-testid="persona-select" value={s.persona} onChange={(e) => updateSettings({ persona: e.target.value })}>
            <option value="">As me</option>
            {cfg.personas.map((p) => <option key={p} value={p}>As {p.replace(/_/g, " ").toLowerCase()}</option>)}
          </select>
        )}
        {targets.length > 0 && (
          <select aria-label="Agent" data-testid="target-select" value={targetId} onChange={(e) => updateSettings({ target: e.target.value })}>
            {[...new Set(targets.map((t) => t.group))].map((g) => (
              <optgroup key={g} label={g}>
                {targets.filter((t) => t.group === g).map((t) => <option key={t.id} value={t.id}>{t.label}</option>)}
              </optgroup>
            ))}
          </select>
        )}
        {lite && <select aria-label="Model" data-testid="model-select" value={s.model} onChange={(e) => updateSettings({ model: e.target.value })}>
          {[...new Set(MODELS.map((m) => m.group))].map((g) => (
            <optgroup key={g} label={g}>
              {MODELS.filter((m) => m.group === g).map((m) => <option key={m.id} value={m.id}>{m.label}</option>)}
            </optgroup>
          ))}
        </select>}
        {busy ? (
          <button className="btn" onClick={onStop} data-testid="stop" aria-label="Stop">Stop</button>
        ) : (
          <button className="btn primary" onClick={submit} disabled={!text.trim()} data-testid="send" aria-label="Send">Send</button>
        )}
        </div>
      </div>
    </div>
  );
}
