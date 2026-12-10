/** SQL-backed reads and writes for the Command Center. Values always travel as binds. */
import { FQ_FS, FQ_ML, GATEWAY, GATEWAY_MONITOR, GROUND_TRUTH, MODEL, SERVICES, SOURCE_SCHEMA, DB } from './catalog';
import { snowflake } from './snowflake';

const num = (v: unknown) => (v === null || v === undefined || v === '' ? null : Number(v));

function parseJson<T>(v: unknown, fallback: T): T {
  try {
    return typeof v === 'string' ? (JSON.parse(v) as T) : ((v as T) ?? fallback);
  } catch {
    return fallback;
  }
}

// ------------------------------------------------------------------ overview

export interface VersionInfo {
  version: string;
  comment: string;
  isDefault: boolean;
  createdOn: string;
  metrics: Record<string, number>;
  service: string | null;
}

export async function modelVersions(): Promise<VersionInfo[]> {
  const { rows } = await snowflake.query(`SHOW VERSIONS IN MODEL ${FQ_ML}.${MODEL}`);
  return rows.map((r) => {
    const meta = parseJson<{ metrics?: Record<string, number> }>(r.metadata, {});
    const svcs = parseJson<string[]>(r.inference_services, []);
    return {
      version: String(r.name),
      comment: String(r.comment ?? ''),
      isDefault: String(r.is_default_version) === 'true',
      createdOn: String(r.created_on),
      metrics: meta.metrics ?? {},
      service: svcs[0]?.split('.').pop() ?? null,
    };
  });
}

export interface Split {
  V1: number;
  V2: number;
}

/** Current traffic weights, read back from the gateway specification. */
export async function gatewaySplit(): Promise<{ split: Split | null; url: string | null }> {
  try {
    const { rows } = await snowflake.query(`DESC GATEWAY ${FQ_ML}.${GATEWAY}`);
    const row = rows[0] ?? {};
    const spec = String(row.spec ?? row.specification ?? Object.values(row).find((v) => String(v).includes('weight')) ?? '');
    const split: Split = { V1: 0, V2: 0 };
    const re = /(FRAUD_OFS_SVC_V[12])!inference[\s\S]*?weight:\s*(\d+)/gi;
    let m: RegExpExecArray | null;
    while ((m = re.exec(spec))) split[m[1].toUpperCase().endsWith('V1') ? 'V1' : 'V2'] = Number(m[2]);
    const url = String(row.ingress_url ?? '');
    return { split: split.V1 + split.V2 === 100 ? split : null, url: url.includes('.') ? url : null };
  } catch {
    return { split: null, url: null };
  }
}

export async function setGatewaySplit(v1: number, v2: number) {
  if (!Number.isInteger(v1) || !Number.isInteger(v2) || v1 < 0 || v2 < 0 || v1 + v2 !== 100) {
    throw new Error('Weights must be whole numbers that sum to 100');
  }
  // Weights are validated integers; DDL cannot take binds.
  await snowflake.query(`ALTER GATEWAY ${FQ_ML}.${GATEWAY}
  FROM SPECIFICATION $$
    spec:
      type: traffic_split
      split_type: custom
      targets:
        - type: endpoint
          value: ${FQ_ML}.${SERVICES.V1}!inference
          weight: ${v1}
        - type: endpoint
          value: ${FQ_ML}.${SERVICES.V2}!inference
          weight: ${v2}
  $$`);
}

export async function platformStatus() {
  const [ofs, tables, services, pools] = await Promise.all([
    snowflake.query(`SELECT SYSTEM$GET_FEATURE_STORE_ONLINE_SERVICE_STATUS('${FQ_FS}') AS S`),
    snowflake.query(`SHOW ONLINE FEATURE TABLES IN SCHEMA ${FQ_FS}`),
    snowflake.query(`SHOW SERVICES LIKE 'FRAUD_OFS_SVC_%' IN SCHEMA ${FQ_ML}`),
    snowflake.query(`SHOW COMPUTE POOLS LIKE 'FRAUD_OFS_%_POOL'`),
  ]);
  const online = parseJson<{ status?: string; size?: string }>(ofs.rows[0]?.S, {});
  return {
    onlineService: { status: online.status ?? 'UNKNOWN', size: online.size ?? null },
    featureTables: tables.rows.map((r) => ({
      name: String(r.name).split('$')[0],
      setupStatus: String(r.setup_status ?? ''),
      targetLag: String(r.target_lag ?? ''),
      schedulingState: String(r.scheduling_state ?? ''),
    })),
    services: services.rows.map((r) => ({ name: String(r.name), status: String(r.status) })),
    pools: pools.rows.map((r) => ({ name: String(r.name), state: String(r.state), family: String(r.instance_family) })),
  };
}

// ------------------------------------------------------------------ customers

export interface CustomerRow {
  id: string;
  accountAgeDays: number;
  creditScore: number;
  avgAmount: number;
  priorReports: number;
  txns7d: number;
  risky: boolean;
}

/** A short list to pick from: a few risky profiles and a few typical ones, or a search. */
export async function customers(q: string | null, limit = 12): Promise<CustomerRow[]> {
  const base = `
    SELECT p.CUSTOMER_ID, p.ACCOUNT_AGE_DAYS, p.CREDIT_SCORE, p.AVG_TRANSACTION_AMOUNT,
           p.NUM_PREVIOUS_FRAUD_REPORTS,
           COUNT_IF(t.TRANSACTION_TIMESTAMP > DATEADD('day', -7, CURRENT_TIMESTAMP()::TIMESTAMP_NTZ)) AS TXNS_7D
    FROM ${DB}.${SOURCE_SCHEMA}.CUSTOMER_PROFILES p
    LEFT JOIN ${DB}.${SOURCE_SCHEMA}.TRANSACTIONS t ON t.CUSTOMER_ID = p.CUSTOMER_ID`;
  const sql = q
    ? `${base} WHERE p.CUSTOMER_ID ILIKE ? GROUP BY 1,2,3,4,5 ORDER BY 1 LIMIT ${Math.min(limit, 50)}`
    : `(${base} WHERE p.ACCOUNT_AGE_DAYS < 180 AND p.NUM_PREVIOUS_FRAUD_REPORTS > 0
        GROUP BY 1,2,3,4,5 HAVING TXNS_7D >= 3 ORDER BY TXNS_7D DESC LIMIT 4)
       UNION ALL
       (${base} WHERE p.ACCOUNT_AGE_DAYS > 900 AND p.NUM_PREVIOUS_FRAUD_REPORTS = 0
        GROUP BY 1,2,3,4,5 HAVING TXNS_7D >= 8 ORDER BY p.CREDIT_SCORE DESC LIMIT ${Math.max(limit - 4, 1)})`;
  const { rows } = await snowflake.query(sql, q ? { binds: [`%${q}%`] } : undefined);
  return rows.map((r) => ({
    id: String(r.CUSTOMER_ID),
    accountAgeDays: Number(r.ACCOUNT_AGE_DAYS),
    creditScore: Number(r.CREDIT_SCORE),
    avgAmount: Number(r.AVG_TRANSACTION_AMOUNT),
    priorReports: Number(r.NUM_PREVIOUS_FRAUD_REPORTS),
    txns7d: Number(r.TXNS_7D),
    risky: Number(r.ACCOUNT_AGE_DAYS) < 180 && Number(r.NUM_PREVIOUS_FRAUD_REPORTS) > 0,
  }));
}

const g = globalThis as typeof globalThis & { fraudCustomerPool?: { ids: string[]; risky: string[] } };

/** Customer ids the live feed draws from (cached for the process). */
export async function customerPool() {
  if (g.fraudCustomerPool) return g.fraudCustomerPool;
  const { rows } = await snowflake.query(`
    SELECT CUSTOMER_ID, (ACCOUNT_AGE_DAYS < 180 OR CREDIT_SCORE < 620 OR NUM_PREVIOUS_FRAUD_REPORTS > 0) AS RISKY
    FROM ${DB}.${SOURCE_SCHEMA}.CUSTOMER_PROFILES`);
  g.fraudCustomerPool = {
    ids: rows.map((r) => String(r.CUSTOMER_ID)),
    risky: rows.filter((r) => String(r.RISKY) === 'true').map((r) => String(r.CUSTOMER_ID)),
  };
  return g.fraudCustomerPool;
}

// ------------------------------------------------------------------ labels + A/B

export async function writeLabels(labels: { id: string; isFraud: boolean }[], source: string) {
  if (!labels.length) return;
  const values = labels.map(() => '(?, ?, ?)').join(', ');
  await snowflake.query(
    `INSERT INTO ${GROUND_TRUTH} (TRANSACTION_ID, IS_FRAUD, LABEL_SOURCE) VALUES ${values}`,
    { binds: labels.flatMap((l) => [l.id, l.isFraud ? 1 : 0, source]) },
  );
}

/**
 * Traffic per version over the last `minutes`, straight from the auto-captured logs. Their
 * TIMESTAMP is NTZ in UTC, so compare with SYSDATE() (UTC) and return an explicit UTC ISO string;
 * CURRENT_TIMESTAMP() would shift the window by the session's time zone offset.
 */
export async function trafficByVersion(minutes = 60) {
  const { rows } = await snowflake.query(
    `SELECT RESOURCE_ATTRIBUTES:"snow.model.version.name"::STRING AS VERSION,
            TO_CHAR(DATE_TRUNC('minute', TIMESTAMP), 'YYYY-MM-DD"T"HH24:MI:SS"Z"') AS MINUTE,
            COUNT(*) AS N
     FROM TABLE(INFERENCE_TABLE('${FQ_ML}.${MODEL}', GATEWAY => '${FQ_ML}.${GATEWAY}'))
     WHERE TIMESTAMP > DATEADD('minute', -?, SYSDATE())
       AND RECORD_ATTRIBUTES:"snow.model_serving.function.name" = 'predict_proba'
     GROUP BY 1, 2 ORDER BY 2`,
    { binds: [minutes] },
  );
  return rows.map((r) => ({ version: String(r.VERSION), minute: String(r.MINUTE), n: Number(r.N) }));
}

/**
 * Live A/B on labelled traffic: join captured requests to ground truth on TRANSACTION_ID
 * (sent as an extra column) and compare versions at the review threshold.
 */
export async function liveAB(reviewThreshold: number, hours = 24) {
  const { rows } = await snowflake.query(
    `WITH logs AS (
       SELECT RESOURCE_ATTRIBUTES:"snow.model.version.name"::STRING AS VERSION,
              RECORD_ATTRIBUTES:"snow.model_serving.request.extra_columns.TRANSACTION_ID"::STRING AS TXN_ID,
              RECORD_ATTRIBUTES:"snow.model_serving.response.data.output_feature_1"::FLOAT AS P,
              RECORD_ATTRIBUTES:"snow.model_serving.request.data.TRANSACTION_AMOUNT"::FLOAT AS AMT
       FROM TABLE(INFERENCE_TABLE('${FQ_ML}.${MODEL}', GATEWAY => '${FQ_ML}.${GATEWAY}'))
       WHERE TIMESTAMP > DATEADD('hour', -?, SYSDATE())  -- TIMESTAMP is NTZ in UTC
         AND RECORD_ATTRIBUTES:"snow.model_serving.function.name" = 'predict_proba'
     ), labelled AS (
       SELECT l.*, gt.IS_FRAUD FROM logs l
       JOIN (SELECT TRANSACTION_ID, ANY_VALUE(IS_FRAUD) AS IS_FRAUD FROM ${GROUND_TRUTH} GROUP BY 1) gt
         ON gt.TRANSACTION_ID = l.TXN_ID
     ), ranked AS (
       -- Rank-sum (Mann-Whitney) form of ROC AUC: threshold-free, so versions with
       -- different score calibration compare fairly.
       SELECT *, RANK() OVER (PARTITION BY VERSION ORDER BY P) AS R FROM labelled
     )
     SELECT VERSION,
            COUNT(*) AS N,
            SUM(IS_FRAUD) AS FRAUD,
            COUNT_IF(P >= ?) AS FLAGGED,
            COUNT_IF(P >= ? AND IS_FRAUD = 1) AS CAUGHT,
            COUNT_IF(P >= ? AND IS_FRAUD = 0) AS FALSE_FLAGS,
            SUM(IFF(IS_FRAUD = 1, AMT, 0)) AS FRAUD_USD,
            SUM(IFF(IS_FRAUD = 1 AND P >= ?, AMT, 0)) AS CAUGHT_USD,
            DIV0(SUM(IFF(IS_FRAUD = 1, R, 0)) - SUM(IS_FRAUD) * (SUM(IS_FRAUD) + 1) / 2,
                 SUM(IS_FRAUD) * (COUNT(*) - SUM(IS_FRAUD))) AS AUC,
            AVG(IFF(IS_FRAUD = 1, P, NULL)) AS AVG_P_FRAUD,
            AVG(IFF(IS_FRAUD = 0, P, NULL)) AS AVG_P_LEGIT
     FROM ranked GROUP BY 1 ORDER BY 1`,
    { binds: [hours, reviewThreshold, reviewThreshold, reviewThreshold, reviewThreshold] },
  );
  return rows.map((r) => {
    const n = Number(r.N), fraud = Number(r.FRAUD), flagged = Number(r.FLAGGED), caught = Number(r.CAUGHT);
    const legit = n - fraud;
    return {
      version: String(r.VERSION),
      n,
      fraud,
      flagged,
      caught,
      recall: fraud ? caught / fraud : null,
      precision: flagged ? caught / flagged : null,
      falsePositiveRate: legit ? Number(r.FALSE_FLAGS) / legit : null,
      auc: fraud && legit ? num(r.AUC) : null,
      fraudUsd: num(r.FRAUD_USD) ?? 0,
      caughtUsd: num(r.CAUGHT_USD) ?? 0,
      avgPFraud: num(r.AVG_P_FRAUD),
      avgPLegit: num(r.AVG_P_LEGIT),
    };
  });
}

/** Hourly ROC AUC per service from the gateway model monitor (empty until its first refresh). */
export async function monitorAuc() {
  const out: Record<string, { at: string; value: number }[]> = {};
  for (const [version, svc] of Object.entries(SERVICES)) {
    try {
      const { rows } = await snowflake.query(
        `SELECT * FROM TABLE(MODEL_MONITOR_PERFORMANCE_METRIC(
           '${FQ_ML}.${GATEWAY_MONITOR}', 'ROC_AUC', '1 HOUR',
           DATEADD('day', -1, CURRENT_TIMESTAMP()), CURRENT_TIMESTAMP(),
           SERVICE => '${FQ_ML}.${svc}'))`,
      );
      out[version] = rows
        .map((r) => ({ at: String(r.EVENT_TIMESTAMP ?? r.event_timestamp ?? ''), value: Number(r.METRIC_VALUE ?? r.metric_value) }))
        .filter((p) => Number.isFinite(p.value));
    } catch {
      out[version] = [];
    }
  }
  return out;
}

export async function latencyBenchmark() {
  try {
    const { rows } = await snowflake.query(
      `SELECT * FROM ${FQ_ML}.LATENCY_BENCHMARK QUALIFY RUN_AT = MAX(RUN_AT) OVER () ORDER BY STAGE`,
    );
    return rows;
  } catch {
    return [];
  }
}
