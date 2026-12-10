# Sentinel Fraud Command Center

A Next.js app on **Snowflake App Runtime** that makes the `fraud-detection-ofs` demo visual: score a transaction end to end, watch live traffic, shift traffic between model versions behind a Snowflake Gateway, and compare versions on labelled traffic, all against the real Snowflake objects the notebooks create.

It is generic: titles, nouns, decision labels, presets, feature labels and talk track come from a **persona** file. Every persona uses the fictional brand **Sentinel Financial** and never names a customer: `config/personas/default.json` ("Cards & payments") and `deposits.json` ("Deposits & checks", the deposit / funds-availability framing). Add a persona by copying one, importing it in `lib/persona.ts`, and opening `/?persona=<id>` (or set `DEMO_PERSONA`).

`DEMO_PERSONAS` (comma-separated ids) limits which personas a deployment offers (the switcher hides itself when only one is left). Keep personas generic; for a customer-specific talk track, put it in your speaker notes, not in the app.

## Views

| View | What it shows | Snowflake calls |
|---|---|---|
| **Decide** | One transaction scored end to end: verdict, threshold bar, a to-scale latency ribbon (time inside Snowflake vs network), the feature values each online view returned, and SHAP contributions. The burst button fires six rapid events for one customer so the continuous stream features climb and the score moves with no retraining. | OFS Query API (4 views in parallel) → Gateway `/predict-proba` → optional OFS Ingest API; SHAP via `MODEL(...)!EXPLAIN` on the warehouse |
| **Live feed** | Synthetic traffic in batches of up to 10: dollars stopped, decision mix, latency per batch, a rolling decision table. Each event's simulated label lands in `FRAUD_GROUND_TRUTH`. | Batched Query API, one Gateway call, one Ingest call per tick |
| **Rollout** | V1 vs V2 registry metrics, the live Gateway split, canary buttons (100/0, 90/10, 50/50, 0/100, roll back) behind a confirm dialog, requests per minute per version from auto-captured logs. | `SHOW VERSIONS IN MODEL`, `DESC GATEWAY`, `ALTER GATEWAY`, `INFERENCE_TABLE()` |
| **Monitor** | Per-version recall, precision and fraud dollars stopped on labelled live traffic, plus the gateway model monitor's hourly ROC AUC. | `INFERENCE_TABLE()` joined to `FRAUD_GROUND_TRUTH` on the `extra_columns` transaction id; `MODEL_MONITOR_PERFORMANCE_METRIC` |
| **Under the hood** (status button) | Online service, online feature tables, services, Gateway, pools, model versions. | `SYSTEM$GET_FEATURE_STORE_ONLINE_SERVICE_STATUS`, `SHOW ONLINE FEATURE TABLES`, `SHOW SERVICES` |

No mock data: every number comes from the demo objects in `FRAUD_OFS_DEMO_DB`. Endpoint URLs and the model's input columns are resolved from Snowflake at runtime (`lib/realtime.ts`).

## Run locally (the demo path)

Prerequisites: notebooks 00 to 04 have run, and a PAT for a user that owns the demo objects is in `~/.snowflake/fraud_ofs_pat` (or `SNOWFLAKE_PAT`). You must be on a network the account's network policy allows (VPN for the SE demo account).

```bash
npm ci --include=dev
npm run dev -- --port 3417        # http://localhost:3417/?persona=deposits
```

Locally, `lib/snowflake.ts` signs in to SQL with the same PAT (`authenticator=PROGRAMMATIC_ACCESS_TOKEN`, role `ACCOUNTADMIN`, warehouse `FRAUD_OFS_WH`; override with `FRAUD_OFS_ROLE` / `FRAUD_OFS_WH`), so SQL, the Online Feature Store and the Gateway all use one identity. The connection profile comes from the default `connections.toml` entry.

Optional environment: `DEMO_PERSONA`, `FRAUD_OFS_DB`, `FRAUD_OFS_ENDPOINT_ACCESS=internal` (use SPCS-internal OFS URLs; only reachable inside Snowflake).

## Deploy to Snowflake App Runtime

`app.yml` (v2) targets `FRAUD_OFS_DEMO_DB.APP.FRAUD_COMMAND_CENTER` on serverless compute. The deployed app needs three things the local run doesn't:

1. **A Snowflake SECRET holding the PAT**, mounted as `FRAUD_OFS_PAT` (`secrets:` in `app.yml`): the OFS REST APIs and the Gateway accept only a PAT or key-pair JWT, not the app's session token.
2. **Egress** to the online service and Gateway hosts (`*.snowflakecomputing.app:443`) through an external access integration (`external_access_integrations:`).
3. **A network policy** on the PAT's user that allows the App Runtime egress addresses, not just VPN. A PAT is rejected with HTTP 401 from any address the user's policy doesn't allow.

On the SE demo account these exist already (option A, mirroring the Meridian demo's pattern):

| Object | Purpose |
|---|---|
| user `FRAUD_CC_SVC` (TYPE = SERVICE), role `FRAUD_CC_RUNTIME` | least-privilege identity: `FRAUD_OFS_CONSUMER` + `FRAUD_OFS_PRODUCER`, `USAGE` on the gateway, `ALL_ENDPOINTS_USAGE` on both services |
| network policy `FRAUD_CC_SVC_POLICY` | VPN IPs + Snowflake egress ranges (`SYSTEM$GET_SNOWFLAKE_EGRESS_IP_RANGES`) via the existing Meridian network rules |
| PAT `FRAUD_CC_PAT` (30 days) → SECRET `FRAUD_OFS_DEMO_DB.APP.FRAUD_CC_PAT_SECRET` | mounted as `FRAUD_OFS_PAT` |
| network rule `APP.FRAUD_CC_EGRESS_RULE`, EAI `FRAUD_CC_EAI` | egress to the OFS query, OFS ingest and Gateway hostnames only |

Deploy as the role that owns the demo objects (owner's-rights SQL reads `INFERENCE_TABLE`, which requires model ownership):

```bash
snow app deploy --role ACCOUNTADMIN
snow app open --print-only --role ACCOUNTADMIN
```

If the Gateway is ever re-created its hostname changes: update `FRAUD_CC_EGRESS_RULE` with the new host before redeploying.

## Pitfalls

- **Latency from a laptop is mostly network.** The ribbon separates the Online Feature Store's own server time (`include_diagnostics`) from the round trip; notebook 05 writes in-region p50/p95/p99 to `LATENCY_BENCHMARK`, which the ribbon shows when present.
- **SHAP is not served online.** `EXPLAIN` is a table function, which SPCS inference services skip, so the app runs it on the warehouse against the same registered version (~5 to 15 s; it loads after the score).
- **Stream views start empty online.** A stream feature view's backfill goes to the offline store; online values appear once events are ingested (the feed and burst do that).
- **Same-second events for one customer count once** in continuous aggregates, so the burst spaces events one second apart and the feed staggers timestamps.
- **Captured logs are asynchronous.** Rollout traffic and Monitor results lag by up to a minute.

## Design brief

- **Who and when:** a Snowflake specialist presenting to a fraud or risk engineering team (live, on a shared screen), then that team clicking through on their own.
- **The one question:** "Can Snowflake make a fraud decision on fresh features fast enough, and safely ship a better model?" The Decide view answers it with one scored transaction.
- **Focal element:** the fraud probability, set huge in the display face on a dark measurement-grid stage, coloured by decision, with the to-scale latency ribbon directly beneath it.
- **Direction:** "night-shift risk desk": graphite ink background, ice-blue data accent, signal green / amber / red reserved strictly for decisions. Bricolage Grotesque for display numbers, Instrument Sans for text, JetBrains Mono for milliseconds and ids. Dark by default, with a warm-paper light mode. Deliberately not a stat-card dashboard, no purple gradients, no card around every element.
- **Signature detail:** the latency ribbon: solid segments are time measured inside Snowflake, hatched segments are network to the client, so platform latency is never confused with a laptop's round trip.
- **Next step:** from a decision, stream the event in and score again (or run the burst); from Rollout, shift traffic and then read the result on Monitor. View and persona live in the URL.
- **Trust:** every number names its source (feature view, `INFERENCE_TABLE`, registry metrics, monitor), times are local, captured logs and monitor aggregates state their lag, and the status sheet shows live object health.
