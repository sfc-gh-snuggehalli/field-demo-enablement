import { useEffect, useState } from "react";
import { Link, useNavigate, useParams } from "react-router-dom";
import { announce, shareContext } from "../agentBridge";
import { money, num, useConsoleData } from "../data";

interface AccountRow {
  account_id: string;
  account_name: string;
  segment: string;
  region: string;
  industry: string;
  lifecycle_status: string;
  owner_csm?: string;
}

interface TrendRow {
  month: string;
  net_gmv_usd: number;
  txn_count: number;
  active_features: number;
  open_pipeline_usd: number;
  partner_apps: number;
  health_score: number;
  journey_stage: string;
}

export function AccountsPage() {
  useEffect(() => announce("Meridian Console · Accounts"), []);
  const [q, setQ] = useState("");
  const [query, setQuery] = useState("");
  const navigate = useNavigate();
  const { data, error, loading } = useConsoleData<AccountRow[]>(`accounts?q=${encodeURIComponent(query)}`);
  return (
    <>
      <h2>Accounts</h2>
      <form className="so-filters" onSubmit={(e) => (e.preventDefault(), setQuery(q))}>
        <label>
          Search name or id
          <input data-testid="account-search" value={q} onChange={(e) => setQ(e.target.value)} placeholder="e.g. Harbor or MER-00042" />
        </label>
        <button className="btn" type="submit" data-testid="account-search-go">Search</button>
      </form>
      <div className="so-panel">
        {loading && <p className="muted">Loading…</p>}
        {error && <p className="error" role="alert">{error}</p>}
        {data && (
          <table className="so-table" data-testid="accounts-table">
            <thead><tr><th>Account</th><th>Segment</th><th>Region</th><th>Industry</th><th>Status</th></tr></thead>
            <tbody>
              {data.map((a) => (
                <tr key={a.account_id} data-testid={`account-row-${a.account_id}`} onClick={() => navigate(`/accounts/${a.account_id}`)}>
                  <td>{a.account_name} <span className="muted small">{a.account_id}</span></td>
                  <td>{a.segment}</td><td>{a.region}</td><td>{a.industry}</td><td>{a.lifecycle_status}</td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
        {data && !data.length && <p className="muted">No accounts visible to this persona.</p>}
      </div>
    </>
  );
}

const PROMPTS = [
  "Give me an account 360 for this merchant: GMV trend, product adoption, partner apps and open pipeline.",
  "Is this account at churn risk? Use the certified definition of logo churn.",
  "Which partner sourced this account, and what apps does it run?",
];

export function AccountPage() {
  const { accountId = "" } = useParams();
  const { data, error, loading } = useConsoleData<{ account: AccountRow; trend: TrendRow[] }>(`accounts/${encodeURIComponent(accountId)}`);
  useEffect(() => announce(`Meridian Console · Account ${accountId}`), [accountId]);
  if (loading) return <p className="muted">Loading…</p>;
  if (error || !data) return <p className="error" role="alert">{error ?? "Not found"}</p>;
  const a = data.account;
  const last = data.trend.at(-1);
  const summary = `${a.account_name} (${a.account_id}), ${a.segment}, ${a.region}`;
  const kpis: [string, string, string][] = [
    ["Net GMV (last month)", money(last?.net_gmv_usd), "kpi-gmv"],
    ["Open pipeline", money(last?.open_pipeline_usd), "kpi-pipeline"],
    ["Active features", num(last?.active_features), "kpi-features"],
    ["Partner apps", num(last?.partner_apps), "kpi-apps"],
    ["Health score", num(last?.health_score, 1), "kpi-health"],
  ];
  return (
    <>
      <p className="small"><Link to="/">← Accounts</Link></p>
      <h2 data-testid="account-title">{a.account_name} <span className="muted small">{a.account_id}</span></h2>
      <p className="muted">{[a.segment, a.region, a.industry, a.lifecycle_status, a.owner_csm && `CSM ${a.owner_csm}`, last && `journey stage ${last.journey_stage}`].filter(Boolean).join(" · ")}</p>
      <div className="so-cards">
        {kpis.map(([label, value, id]) => (
          <div key={id} className="so-card" data-testid={id}>
            <div className="muted small">{label}</div>
            <div className="so-kpi">{value}</div>
          </div>
        ))}
      </div>
      <div className="so-panel">
        <h3>Ask about this account</h3>
        <p className="muted small">Adds this account as context in the chat; pick the question there.</p>
        <div className="chips">
          {PROMPTS.map((p, i) => (
            <button key={i} className="chip" data-testid={`account-prompt-${i}`} onClick={() => shareContext({ type: "account", id: a.account_id, summary: `${summary}. Suggested question: ${p}` })}>{p}</button>
          ))}
        </div>
      </div>
      <div className="so-panel">
        <h3>Last 12 months</h3>
        <table className="so-table" data-testid="account-trend">
          <thead><tr><th>Month</th><th className="num">Net GMV</th><th className="num">Transactions</th><th className="num">Features</th><th className="num">Pipeline</th><th className="num">Partner apps</th><th className="num">Health</th><th>Stage</th></tr></thead>
          <tbody>
            {data.trend.map((t) => (
              <tr key={t.month}>
                <td>{t.month}</td><td className="num">{money(t.net_gmv_usd)}</td><td className="num">{num(t.txn_count)}</td><td className="num">{num(t.active_features)}</td>
                <td className="num">{money(t.open_pipeline_usd)}</td><td className="num">{num(t.partner_apps)}</td><td className="num">{num(t.health_score, 1)}</td><td>{t.journey_stage}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </>
  );
}
