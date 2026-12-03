import { lazy, Suspense, useEffect, useRef, useState, useSyncExternalStore, type KeyboardEvent, type PointerEvent } from "react";
import { APPS } from "../config/app.config";
import { browserHost, useBrowser } from "./host";
import { MIN_CONSOLE, type useConsoleLayout } from "./layout";

// The Meridian Console renders inline (same document, in-memory router). App Runtime's ingress sends
// X-Frame-Options: DENY, which blocks iframes even on the same origin.
const InlineConsole = lazy(() => import("../apps/console/ConsoleApp").then((m) => ({ default: m.InlineConsole })));

/** Right-hand drawer with an inline app view, URL bar and app bookmarks. Drag its left edge to resize
 *  (double-click resets), or expand it to fill the window (Esc returns). */
export function BrowserSidebar({ layout }: { layout: ReturnType<typeof useConsoleLayout> }) {
  const st = useBrowser();
  const mount = useSyncExternalStore(browserHost.subscribe, () => browserHost.mount);
  const [draft, setDraft] = useState(st.url);
  const [dragging, setDragging] = useState(false);
  const aside = useRef<HTMLElement>(null);
  useEffect(() => setDraft(st.url), [st.url]);
  const go = (url: string) => browserHost.navigate(url).catch((e) => alert(e.message));
  const cursorFresh = st.cursor && Date.now() - st.cursor.at < 2500;
  const current = () => aside.current?.getBoundingClientRect().width ?? MIN_CONSOLE;

  const startDrag = (e: PointerEvent<HTMLDivElement>) => {
    e.preventDefault();
    e.currentTarget.setPointerCapture(e.pointerId);
    setDragging(true);
  };
  const drag = (e: PointerEvent<HTMLDivElement>) => dragging && layout.setWidth(window.innerWidth - e.clientX);
  const endDrag = (e: PointerEvent<HTMLDivElement>) => {
    e.currentTarget.releasePointerCapture(e.pointerId);
    setDragging(false);
  };
  const nudge = (e: KeyboardEvent<HTMLDivElement>) => {
    const step = e.shiftKey ? 120 : 40;
    if (e.key === "ArrowLeft") (e.preventDefault(), layout.setWidth(current() + step));
    if (e.key === "ArrowRight") (e.preventDefault(), layout.setWidth(current() - step));
  };

  return (
    <aside ref={aside} className={`browser ${dragging ? "resizing" : ""}`} aria-label="Browser sidebar" data-testid="browser-sidebar">
      {!layout.full && (
        <div className="browser-resize" role="separator" aria-orientation="vertical" aria-label="Resize console (drag, arrow keys, double-click to reset)"
          tabIndex={0} data-testid="browser-resize" onPointerDown={startDrag} onPointerMove={drag} onPointerUp={endDrag}
          onDoubleClick={() => layout.setWidth(undefined)} onKeyDown={nudge} />
      )}
      <div className="browser-bar">
        <button className="icon-btn" aria-label="Back" data-testid="browser-back" onClick={() => browserHost.history("back")}>‹</button>
        <button className="icon-btn" aria-label="Forward" data-testid="browser-forward" onClick={() => browserHost.history("forward")}>›</button>
        <button className="icon-btn" aria-label="Refresh" data-testid="browser-refresh" onClick={() => browserHost.history("refresh")}>↻</button>
        <form className="url-form" onSubmit={(e) => (e.preventDefault(), go(draft))}>
          <input aria-label="Address" data-testid="browser-url" value={draft} onChange={(e) => setDraft(e.target.value)} />
        </form>
        <button className="icon-btn" aria-label={layout.full ? "Exit full screen" : "Full screen"} title={layout.full ? "Exit full screen (Esc)" : "Full screen"}
          data-testid="browser-full" aria-pressed={layout.full} onClick={() => layout.setFull(!layout.full)}>{layout.full ? "⤡" : "⤢"}</button>
        <button className="icon-btn" aria-label="Close browser" data-testid="browser-close" onClick={() => (layout.setFull(false), browserHost.setOpen(false))}>×</button>
      </div>
      <div className="bookmarks" role="toolbar" aria-label="Meridian apps">
        {APPS.map((a) => (
          <button key={a.id} className="bookmark" data-testid={`bookmark-${a.id}`} onClick={() => go(a.url)} title={a.url}>
            <span className="bm-icon" aria-hidden>{a.icon}</span>
            {a.name}
          </button>
        ))}
      </div>
      <div className="browser-frame-wrap">
        {st.loading && <div className="browser-loading" aria-live="polite">Loading…</div>}
        {cursorFresh && (
          <div className="agent-cursor" key={st.cursor!.at} aria-live="polite">
            <span className="agent-cursor-dot" /> {st.cursor!.label}
          </div>
        )}
        <div className="browser-frame browser-inline">
          <Suspense fallback={<div className="browser-loading">Loading…</div>}>
            <InlineConsole key={mount.key} initialUrl={mount.url} />
          </Suspense>
        </div>
      </div>
    </aside>
  );
}
