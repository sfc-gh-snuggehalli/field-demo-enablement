/**
 * The real-time path over REST: Online Feature Store query + ingest, and Gateway scoring.
 * Mirrors source_ofs/ofs_client.py. Endpoint URLs and the model's input columns are read
 * from Snowflake and cached, never hardcoded.
 */
import { DB, FQ_FS, FQ_ML, GATEWAY, ML_SCHEMA, MODEL, REQUEST_FEATURES, STREAM_SOURCE, VIEWS, type Txn } from './catalog';
import { getPat } from './pat';
import { snowflake } from './snowflake';

interface Endpoints {
  query: string;
  ingest: string;
  gateway: string | null;
  inputCols: string[];
  views: string[];
  resolvedAt: number;
}

const TTL_MS = 5 * 60_000;
const g = globalThis as typeof globalThis & { fraudEndpoints?: Endpoints };

/** `internal` uses the SPCS-internal OFS URLs (only reachable from inside Snowflake). */
const ACCESS = process.env.FRAUD_OFS_ENDPOINT_ACCESS === 'internal' ? 'internal_url' : 'url';

async function resolve(): Promise<Endpoints> {
  const [ofs, gw, cols, tables] = await Promise.all([
    snowflake.query(`SELECT SYSTEM$GET_FEATURE_STORE_ONLINE_SERVICE_STATUS('${FQ_FS}') AS S`),
    snowflake.query(`DESC GATEWAY ${FQ_ML}.${GATEWAY}`).catch(() => null),
    // V2 takes the superset of inputs (it adds the stream features); the Gateway ignores
    // columns a version doesn't use, so one record shape serves both during a canary.
    snowflake.query(`SELECT * FROM ${FQ_ML}.FRAUD_TEST_DATA_V2 LIMIT 0`).catch(() =>
      snowflake.query(`SELECT * FROM ${FQ_ML}.FRAUD_TEST_DATA_V1 LIMIT 0`).catch(() => null),
    ),
    snowflake.query(`SHOW ONLINE FEATURE TABLES IN SCHEMA ${FQ_FS}`),
  ]);
  const status = JSON.parse(String(ofs.rows[0]?.S ?? '{}'));
  const eps = Object.fromEntries((status.endpoints ?? []).map((e: Record<string, string>) => [e.name, e]));
  if (!eps.query || !eps.ingest) throw new Error(`Online service is ${status.status ?? 'not available'}`);

  let gateway: string | null = null;
  for (const row of gw?.rows ?? []) {
    const url = String(row.ingress_url ?? '').trim();
    if (url && url.includes('.') && !url.includes(' ')) gateway = url.startsWith('http') ? url : `https://${url}`;
  }

  // train.py writes FRAUD_TEST_DATA_<version> with that version's inputs in signature order.
  const inputCols = (cols?.columns ?? []).map((c) => c.name).filter((n) => n !== 'IS_FRAUD');
  const online = new Set(tables.rows.map((r) => String(r.name).split('$')[0]));
  return {
    query: eps.query[ACCESS].replace(/\/$/, ''),
    ingest: eps.ingest[ACCESS].replace(/\/$/, ''),
    gateway,
    inputCols,
    views: VIEWS.map((v) => v.name).filter((v) => online.has(v)),
    resolvedAt: Date.now(),
  };
}

export async function endpoints(force = false): Promise<Endpoints> {
  const cur = g.fraudEndpoints;
  if (!force && cur && Date.now() - cur.resolvedAt < TTL_MS && cur.gateway && cur.inputCols.length) return cur;
  g.fraudEndpoints = await resolve();
  return g.fraudEndpoints;
}

async function post(url: string, body: unknown) {
  const pat = await getPat();
  const t0 = performance.now();
  const res = await fetch(url, {
    method: 'POST',
    headers: { Authorization: `Snowflake Token="${pat}"`, 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
    cache: 'no-store',
  });
  const text = await res.text();
  const ms = performance.now() - t0;
  let json: unknown = null;
  try {
    json = JSON.parse(text);
  } catch {
    /* non-JSON error body */
  }
  return { ok: res.ok, status: res.status, json: json as Record<string, unknown> | null, text, ms };
}

// ------------------------------------------------------------------ OFS query

export type FeatureRow = Record<string, number | string | null>;

export interface ViewRead {
  view: string;
  rows: FeatureRow[];
  clientMs: number;
  serverMs: number | null;
  error?: string;
}

/** Read one feature view for up to 10 customers (the Query API limit). */
export async function readView(view: string, customerIds: string[]): Promise<ViewRead> {
  const ep = await endpoints();
  const info = VIEWS.find((v) => v.name === view);
  const r = await post(`${ep.query}/api/v1/query`, {
    name: view,
    version: info?.version ?? 'V1',
    object_type: 'feature_view',
    metadata_options: { include_names: true },
    include_diagnostics: true,
    request_rows: customerIds.map((c) => ({ entity: { CUSTOMER_ID: c } })),
  });
  if (!r.ok || !r.json) {
    return { view, rows: customerIds.map(() => ({})), clientMs: r.ms, serverMs: null, error: `HTTP ${r.status}` };
  }
  const meta = (r.json.metadata as { features?: { name: string }[] } | undefined)?.features ?? [];
  const names = meta.map((f) => f.name);
  const results = (r.json.results as { features?: (number | string | null)[] }[] | undefined) ?? [];
  const rows = results.map((res) => Object.fromEntries(names.map((n, i) => [n, res.features?.[i] ?? null])));
  const diag = r.json.diagnostics as { server_time_ms?: number } | undefined;
  return { view, rows, clientMs: r.ms, serverMs: diag?.server_time_ms ?? null };
}

/** Every online view in parallel for a batch of ≤10 customers. */
export async function readFeatures(customerIds: string[]) {
  const ep = await endpoints();
  const t0 = performance.now();
  const reads = await Promise.all(ep.views.map((v) => readView(v, customerIds)));
  const merged: FeatureRow[] = customerIds.map(() => ({}));
  for (const read of reads) read.rows.forEach((row, i) => Object.assign(merged[i], row));
  return { features: merged, reads, totalMs: performance.now() - t0 };
}

// ------------------------------------------------------------------ scoring

function num(v: unknown, fallback = 0): number {
  const n = typeof v === 'number' ? v : Number(v);
  return Number.isFinite(n) ? n : fallback;
}

/** One model input row: stored features plus the transaction being scored. */
export function buildRecord(cols: string[], feats: FeatureRow, txn: Txn, at = new Date()): Record<string, number> {
  const dow = (at.getUTCDay() + 6) % 7; // Monday = 0, matching pandas dayofweek
  const request: Record<string, number> = {
    TRANSACTION_AMOUNT: txn.amount,
    TRANSACTION_HOUR: txn.hour,
    TRANSACTION_DAY_OF_WEEK: dow,
    IS_WEEKEND: dow >= 5 ? 1 : 0,
    CARD_PRESENT: txn.cardPresent ? 1 : 0,
    IS_INTERNATIONAL: txn.international ? 1 : 0,
  };
  return Object.fromEntries(cols.map((c) => [c, REQUEST_FEATURES.includes(c) ? request[c] : num(feats[c])]));
}

function probability(row: unknown): number {
  const out = Array.isArray(row) ? row[1] : row;
  if (out && typeof out === 'object') {
    const o = out as Record<string, unknown>;
    return num(o.output_feature_1 ?? o.OUTPUT_FEATURE_1);
  }
  return 0;
}

/** Score rows through the Gateway. `ids` are logged via extra_columns (never sent to the model). */
export async function score(records: Record<string, number>[], ids?: string[]) {
  let ep = await endpoints();
  if (!ep.gateway) throw new Error('Gateway URL is not provisioned yet');
  const rows = records.map((r, i) => (ids ? { ...r, TRANSACTION_ID: ids[i] } : r));
  const body = ids ? { dataframe_records: rows, extra_columns: ['TRANSACTION_ID'] } : { dataframe_records: rows };
  let r = await post(`${ep.gateway}/predict-proba`, body);
  if (r.status === 404) {
    // A re-created gateway gets a new hostname: re-resolve once before failing.
    ep = await endpoints(true);
    if (ep.gateway) r = await post(`${ep.gateway}/predict-proba`, body);
  }
  if (!r.ok || !r.json) throw new Error(`Gateway HTTP ${r.status}: ${r.text.slice(0, 200)}`);
  const data = (r.json.data as unknown[]) ?? [];
  return { probs: data.map(probability), ms: r.ms };
}

/**
 * SHAP contributions for one record. EXPLAIN is a table function, which online services
 * don't serve, so it runs on the warehouse against the same registered model version.
 */
export async function explain(record: Record<string, number>, version = 'V1') {
  const cols = await versionInputs(version);
  if (!/^V\d+$/.test(version)) throw new Error('bad version');
  const select = cols.map((c) => `?::FLOAT AS ${c}`).join(', ');
  const sql = `WITH mv AS MODEL ${FQ_ML}.${MODEL} VERSION ${version}
    SELECT e.* FROM (SELECT ${select}) t, TABLE(mv!EXPLAIN(${cols.join(', ')})) e`;
  const t0 = performance.now();
  const { rows } = await snowflake.query(sql, { binds: cols.map((c) => record[c] ?? 0) });
  const contributions: Record<string, number> = {};
  for (const [k, v] of Object.entries(rows[0] ?? {})) {
    contributions[k.replace(/_EXPLANATION$/i, '').toUpperCase()] = num(v);
  }
  return { contributions, ms: performance.now() - t0 };
}

/** A version's own input columns (V1 has fewer than V2), cached per version. */
const inputCache = new Map<string, string[]>();
async function versionInputs(version: string): Promise<string[]> {
  if (!inputCache.has(version)) {
    const r = await snowflake.query(`SELECT * FROM ${FQ_ML}.FRAUD_TEST_DATA_${version} LIMIT 0`);
    inputCache.set(version, r.columns.map((c) => c.name).filter((n) => n !== 'IS_FRAUD'));
  }
  return inputCache.get(version)!;
}

// ------------------------------------------------------------------ ingest

export interface TxnEvent {
  CUSTOMER_ID: string;
  TRANSACTION_ID: string;
  TRANSACTION_TIMESTAMP: string; // ISO 8601, UTC
  TRANSACTION_AMOUNT: number;
  TRANSACTION_HOUR: number;
  IS_INTERNATIONAL: number;
  CARD_PRESENT: number;
}

export function toEvent(customerId: string, id: string, txn: Txn, at: Date): TxnEvent {
  return {
    CUSTOMER_ID: customerId,
    TRANSACTION_ID: id,
    TRANSACTION_TIMESTAMP: at.toISOString().replace(/\.\d{3}Z$/, 'Z'),
    TRANSACTION_AMOUNT: txn.amount,
    TRANSACTION_HOUR: txn.hour,
    IS_INTERNATIONAL: txn.international ? 1 : 0,
    CARD_PRESENT: txn.cardPresent ? 1 : 0,
  };
}

/** Push ≤50 events to the stream source; returns accepted count and server-side timing. */
export async function ingest(events: TxnEvent[]) {
  const ep = await endpoints();
  const r = await post(`${ep.ingest}/api/v1/ingest`, {
    records: { [STREAM_SOURCE]: events },
    include_diagnostics: true,
  });
  if (!r.ok && r.status !== 207) throw new Error(`Ingest HTTP ${r.status}: ${r.text.slice(0, 200)}`);
  const diag = (r.json?.diagnostics ?? null) as Record<string, unknown> | null;
  return { ok: r.status === 200, ms: r.ms, serverMs: diag ? num(diag.server_time_ms, NaN) : null, status: r.status };
}

export const DATABASE = DB;
export const SCHEMA = ML_SCHEMA;
