// Lazy chunk: Meridian Console at /apps/console/*, shown in the chat's browser sidebar.
// Pages: account search, Account 360 (one account across the five domains), Compare paths (one
// question through the Agent API and both MCP servers, server/compare.ts) and the eval
// scorecard. Data comes from /api/console/* (fixed SQL in server/console.ts) with the
// composer's persona, so a CSM sees the same rows here as in the agent's answers.
import { useEffect, useRef, type RefObject } from "react";
import { BrowserRouter, MemoryRouter, NavLink, Route, Routes, useLocation, useNavigate } from "react-router-dom";
import { getBrand } from "../../brand/brand.config";
import { ThinkingLogo } from "../../brand/Logo";
import { applyTheme } from "../../brand/theme";
import { getSettings, useSettings } from "../../settings/settings";
import { startAgentBridge } from "./agentBridge";
import { AccountPage, AccountsPage } from "./pages/Accounts";
import { ComparePage } from "./pages/Compare";
import { ScorecardPage } from "./pages/Scorecard";

const BASE = "/apps/console";
const strip = (url: string) => url.replace(/^\/apps\/console/, "") || "/";

function Bridge({ rootRef }: { rootRef?: RefObject<HTMLDivElement | null> }) {
  const navigate = useNavigate();
  const loc = useLocation();
  const locRef = useRef(loc);
  locRef.current = loc;
  useEffect(
    () =>
      startAgentBridge({
        navigate: (url) => navigate(strip(url)),
        history: (dir) => (dir === "back" ? navigate(-1) : navigate(1)),
        inline: rootRef?.current ? { root: rootRef.current, url: () => BASE + (locRef.current.pathname === "/" ? "" : locRef.current.pathname) + locRef.current.search } : undefined,
      }),
    [navigate, rootRef],
  );
  return null;
}

function Shell() {
  const brand = getBrand();
  const { persona } = useSettings();
  return (
    <div className="so">
      <header className="so-head">
        <ThinkingLogo brand={brand} state="idle" size={24} />
        <span className="so-title">Meridian Console</span>
        <nav aria-label="Meridian Console">
          <NavLink to="/" end data-testid="nav-accounts">Accounts</NavLink>
          <NavLink to="/compare" data-testid="nav-compare">Compare paths</NavLink>
          <NavLink to="/evals" data-testid="nav-evals">Eval scorecard</NavLink>
        </nav>
        <span className="spacer" />
        <span className="muted small" data-testid="console-persona">Viewing as {persona ? persona.replace(/_/g, " ").toLowerCase() : "you"}</span>
      </header>
      <main className="so-main">
        <Routes>
          <Route path="/" element={<AccountsPage />} />
          <Route path="/accounts/:accountId" element={<AccountPage />} />
          <Route path="/compare" element={<ComparePage />} />
          <Route path="/evals" element={<ScorecardPage />} />
        </Routes>
      </main>
    </div>
  );
}

/** Rendered inside the chat's browser sidebar: same document, in-memory router, no iframe. */
export function InlineConsole({ initialUrl }: { initialUrl: string }) {
  const rootRef = useRef<HTMLDivElement>(null);
  const u = new URL(initialUrl, location.origin);
  return (
    <div ref={rootRef} className="so-inline" data-testid="browser-frame">
      <MemoryRouter initialEntries={[strip(u.pathname) + u.search]}>
        <Bridge rootRef={rootRef} />
        <Shell />
      </MemoryRouter>
    </div>
  );
}

export default function ConsoleApp() {
  useEffect(() => void applyTheme(getBrand(), getSettings().theme), []);
  return (
    <BrowserRouter basename="/apps/console">
      <Bridge />
      <Shell />
    </BrowserRouter>
  );
}
