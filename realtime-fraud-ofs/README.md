# Fraud Detection: Postgres-Backed Online Feature Store

End-to-end Snowflake ML demo of real-time fraud decisioning on the **GA Online Feature Store** (Postgres): batch, tiled and **continuous stream** feature views, point-in-time training sets, ML Jobs and the Tuner API, Model Registry, SPCS inference behind a **Snowflake Gateway** (canary and rollback), Auto Capture inference logs, and gateway / version **model monitors**. A Next.js **Fraud Command Center** app on Snowflake App Runtime makes it all visual.

The demo story: **V1** is trained on batch features only; **V2** adds the continuous stream features (velocity in the last 10 minutes / hour) and is tuned with BayesOpt. The canary, the live feed and the Monitor view show what near-real-time features are worth on live traffic.

---

## Prerequisites

| Requirement | Detail |
|---|---|
| Snowflake account | AWS or Azure commercial region (Postgres online store); role with `CREATE DATABASE`, `CREATE COMPUTE POOL`, `BIND SERVICE ENDPOINT` (ACCOUNTADMIN is used by default) |
| Python | 3.11 with [uv](https://docs.astral.sh/uv/); `uv sync` installs `snowflake-ml-python[feature_store]>=2.6` (GA) |
| Node | 22+ for the app |
| Connection | Default entry in `~/.snowflake/connections.toml`, or set `FRAUD_OFS_CONNECTION` |
| PAT | Programmatic access token for the OFS REST APIs and the Gateway, in `~/.snowflake/fraud_ofs_pat` (or `SNOWFLAKE_PAT`). Create one restricted to the demo role: `ALTER USER <you> ADD PROGRAMMATIC ACCESS TOKEN FRAUD_OFS_DEMO_PAT ROLE_RESTRICTION = 'ACCOUNTADMIN' DAYS_TO_EXPIRY = 30;` |
| Network policy | Your client IP must be allowed by the policy that applies to the PAT's user (VPN on the SE demo accounts) |

Every name (database, warehouse, pools, role, online service size) is in [`source_ofs/demo_config.py`](source_ofs/demo_config.py) with environment overrides; nothing account-specific is hardcoded.

## Run order

All notebooks run locally (`uv run jupyter lab`, or headless with `uv run jupyter nbconvert --execute --inplace`). Training and the in-region benchmark run *inside* Snowflake as ML Jobs, submitted from the notebooks.

| # | Notebook | Time | What it does |
|---|---|---|---|
| 0 | [`00_setup_ofs`](notebooks_ofs/00_setup_ofs.ipynb) | ~10 min | DB, schemas, warehouse, producer/consumer roles, Feature Store, **online service** (size S), 100k synthetic transactions ending now, entity |
| 1 | [`01_features_ofs`](notebooks_ofs/01_features_ofs.ipynb) | ~5 min | 4 online feature views (below), stream ingest freshness demo, point-in-time training set |
| 2 | [`02_train_ofs`](notebooks_ofs/02_train_ofs.ipynb) | ~10 min | ML Job baseline **V1** (no stream features) and Tuner API BayesOpt **V2** (with stream features), registered with AUC and **fraud-$ capture at 0.5% / 2.5% review rates** |
| 3 | [`03_deploy_gateway_ofs`](notebooks_ofs/03_deploy_gateway_ofs.ipynb) | ~15 min | SPCS services for V1/V2 (`autocapture=True`, one warm replica), Gateway 100/0, smoke test, canary 90/10 → 50/50 → 0/100, rollback |
| 4 | [`04_monitor_ofs`](notebooks_ofs/04_monitor_ofs.ipynb) | ~10 min | Ground-truth table, labelled 50/50 A/B replay through the Gateway (`extra_columns` carries the transaction id), gateway model monitor, version monitor |
| 5 | [`05_simulator_ofs`](notebooks_ofs/05_simulator_ofs.ipynb) | ~5 min | In-region latency benchmark as an ML Job → `LATENCY_BENCHMARK`; optional multiprocess QPS test in a Container Runtime notebook |

Then start the app: see [`app/README.md`](app/README.md).

```bash
cd app && npm ci --include=dev && npm run dev -- --port 3417
open "http://localhost:3417/?persona=deposits"
```

## Feature views

| Name | Type | Features | Online freshness |
|---|---|---|---|
| `CUSTOMER_PROFILE_FEATURES` | Batch | tenure, credit score, typical amount, prior reports, ... | daily refresh + 1 min sync |
| `CUSTOMER_TXN_AGG` | Tiled aggregates (`Feature` API, 1h tiles) | avg / sum / count / **min / max / stddev** over 1h, 24h, 7d | 1 min refresh + 1 min sync |
| `TXN_STREAM_VELOCITY` | Stream (REST Ingest) | latest event + derived risk signals | every event |
| `TXN_STREAM_AGG` | Stream, **continuous** aggregates | count 10m / 1h, sum / max 1h, risk-signal sum 1h | every event |

## Measured on SFSENORTHAMERICA-SNUGGEHALLI_AWS1 (AWS us-west-2), 2026-12-09

| Path | Number |
|---|---|
| Online feature read, server time (`include_diagnostics`) | p50 3.0 ms, p99 7.0 ms |
| **In-region decision** (4 views in parallel + V2 model call, ML Job, internal endpoints, n=300) | **p50 19.9 ms, p95 24.1 ms, p99 28.3 ms** (features 8.2 ms p50, model 11.7 ms p50) |
| Decision from a laptop on VPN (same path through the public Gateway), warm | ~150 to 300 ms, almost all network |
| V1 (32 batch features) | AUC 0.982, fraud $ caught at a 2.5% review rate 83.5% |
| V2 (+ 5 continuous stream features, BayesOpt) | AUC 0.989, fraud $ caught at 2.5% 86.2%; on the labelled A/B replay precision 100% vs 81%, FPR 0% vs 5.3% |

## Snowflake objects

| Object | Notes |
|---|---|
| `FRAUD_OFS_DEMO_DB` | `SOURCE_DATA`, `FEATURE_STORE` (feature store + online service), `ML_PIPELINE` (training data, model, services, gateway, monitors), `APP` (app service) |
| `FRAUD_OFS_MODEL` V1 / V2 | registry metrics include `fraud_usd_capture_at_0_5pct` / `_2_5pct`; SHAP via `EXPLAIN` on the warehouse |
| `FRAUD_OFS_SVC_V1` / `_V2` | SPCS services on `ML_INFERENCE_POOL`, Auto Capture on |
| `FRAUD_OFS_GATEWAY` | stable URL, traffic split |
| `FRAUD_OFS_GATEWAY_MONITOR` | gateway model monitor (V1 vs V2, ground truth joined on `TRANSACTION_ID`) |
| `FRAUD_OFS_MONITOR` | version monitor on V1 against its training baseline |
| `FRAUD_GROUND_TRUTH`, `LATENCY_BENCHMARK` | labels written by notebook 04 and the app's live feed; in-region latency |
| `ML_TRAINING_POOL`, `ML_INFERENCE_POOL`, `FRAUD_OFS_WH` | CPU_X64_S pools, XS warehouse |

## Cost control

| Script | Does |
|---|---|
| [`scripts/suspend.sql`](scripts/suspend.sql) | suspends services, app, monitors, feature-view refreshes, pools, warehouse |
| [`scripts/resume.sql`](scripts/resume.sql) | brings it all back (allow ~5 min) |
| [`source_ofs/refresh_recent.py`](source_ofs/refresh_recent.py) | appends a few hours of fresh traffic so the 1h / 24h windows aren't empty on demo day |
| [`scripts/teardown.sql`](scripts/teardown.sql) | removes everything |

The **online service bills every hour it exists** (it cannot be suspended). Drop it if the next demo is days away; re-creating takes ~10 minutes plus re-registering the feature views (notebooks 00 and 01).

## Known gotchas (GA, `snowflake-ml-python` 2.12)

- **Wait for stream backfill before building a training set.** A stream feature view's offline backfill is asynchronous; generating the training set right after registration silently yields all-zero `RT_*` columns and the model ignores velocity. Notebook 01 now waits for it.
- **Stream views start empty online.** Backfill lands in the offline store; online values appear once events are ingested.
- **One event per customer per second** in continuous aggregates: same-timestamp events for one key count once.
- **`EXPLAIN` is not served online** (table function), so SHAP runs on the warehouse with `WITH mv AS MODEL ... VERSION ... SELECT ... TABLE(mv!EXPLAIN(...))`.
- **Postgres batch `target_lag` minimum is 1 minute** (shorter warns); use a stream view for fresher data.
- **The query API returns positional arrays**: request `metadata_options: {include_names: true}` to map values to names.
- **Ingest timestamps must be ISO 8601** (`2026-12-09T22:10:01Z`).
- **The Tuner API needs `uses_snowflake_trainer`** in `TunerConfig` (False for a plain XGBoost trial). It ships in the Container Runtime image (ML Jobs), not the pip wheel.
- **Gateway monitors are case-sensitive** on prediction columns: `PREDICTION_SCORE_COLUMNS = ('output_feature_1')`.
- **A just-registered stream source can take a few seconds** before the online service accepts ingest for it ("Unknown stream source").
- **Calibration matters for canaries.** If HPO lets `scale_pos_weight` drift far from the class ratio, V2's probabilities compress and a shared decision threshold under-flags; `hpo.py` keeps it near 49:1.
- **A model can't be loaded locally** if the ML Job's container had different package pins; register inside the job and score with `mv.run()` on the warehouse.

## Cleanup

```sql
-- scripts/teardown.sql
DROP DATABASE IF EXISTS FRAUD_OFS_DEMO_DB;
DROP COMPUTE POOL IF EXISTS ML_TRAINING_POOL;
DROP COMPUTE POOL IF EXISTS ML_INFERENCE_POOL;
DROP WAREHOUSE IF EXISTS FRAUD_OFS_WH;
```
