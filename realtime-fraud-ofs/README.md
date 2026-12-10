# Real-Time Fraud Detection on the Online Feature Store

[View Presentation](https://sfc-gh-snuggehalli.github.io/field-demo-enablement/realtime-fraud-ofs/presentations/realtime-fraud-ofs.html)

A card issuer has to approve, review or decline every transaction in the time it takes the terminal to
wait, on features that include what the customer did in the last few minutes. This module builds that
decision end to end on Snowflake: the **Postgres-backed Online Feature Store** (batch, tiled and
continuous stream feature views), point-in-time training sets, **ML Jobs** and the **Tuner API**, the
**Model Registry**, SPCS inference behind a **Snowflake Gateway** (canary and rollback), **Auto Capture**
inference logs and **model monitors**. A Next.js **Fraud Command Center** app on Snowflake App Runtime
makes it visual.

The story: **V1** is trained on batch features only; **V2** adds the continuous stream features
(velocity in the last 10 minutes and hour) and is tuned with BayesOpt. The canary, the live feed and the
Monitor view show what near-real-time features are worth on live traffic.

## Audience

ML engineers, fraud and risk platform teams, and architects evaluating Snowflake for real-time
decisioning on fresh features.

## Topics Covered

- The Online Feature Store: online service sizes, batch and tiled feature views, stream sources,
  stream feature views and continuous aggregates, REST query and ingest APIs
- Point-in-time correct training sets from the same feature definitions that serve online
- ML Jobs (`submit_directory`) for training and the Tuner API (BayesOpt) for HPO, inside Snowflake
- Model Registry metrics that speak the business (fraud dollars caught at a 0.5% and 2.5% review rate)
- SPCS model services with Auto Capture, a Snowflake Gateway with a stable URL, canary 90/10 to 0/100,
  instant rollback
- Gateway and version model monitors over captured logs joined to late-arriving labels
- In-region latency (an ML Job against internal endpoints) vs laptop latency (network)
- SHAP explanations on the warehouse (`MODEL(...)!EXPLAIN`), since online services serve `predict_proba`

## Contents

| File | Description |
|------|-------------|
| `presentations/realtime-fraud-ofs.html` | Slide deck (14 slides) |
| `presentations/realtime-fraud-ofs-speaker-notes.md` | Per-slide speaker notes with talking points, presenter notes, and references |
| `demo_script.md` | Timed run of show for the live talk: pre-flight, segments, cuts, recovery, Q&A |
| `demo.sh` | One script for setup, build, scoring, the app and its smoke test, App Runtime deploy, suspend/resume, refresh, light teardown/restore and full teardown |
| `pyproject.toml`, `uv.lock` | Local Python environment (notebooks, Feature Store SDK, Snowflake CLI), managed by uv |
| `notebooks_ofs/00`–`05` | Setup → feature views → V1/V2 training (ML Jobs) → services and Gateway → monitors and A/B replay → in-region benchmark; a CHECK per section |
| `source_ofs/` | Config (`demo_config.py`), synthetic data, OFS REST client, `setup_infra.py`, training, HPO and benchmark jobs |
| `simulator_ofs/` | CLI: score one transaction, stream-ingest events, load test |
| `scripts/smoke_app.py` | Headless check of every app API route, locally or on the deployed URL |
| `scripts/app_runtime_access.sql` | The deployed app's service user, egress integration and network policy (`demo.sh deploy` runs it) |
| `scripts/suspend.sql`, `resume.sql`, `teardown.sql` | Pause compute between demos (also the first half of a light teardown), bring it back, or remove everything |
| `app/` | Fraud Command Center: Next.js app for Snowflake App Runtime, `app.yml`, persona configs |

## Hands-On Lab

`setup` prepares the environment and starts the slow part: the database, warehouse, roles and the
**online service** (about 10 minutes the first time). `build` then runs the six notebooks headless,
which create everything else, and prints one CHECK line per section.

### Prerequisites

- A Snowflake account on AWS or Azure in a commercial region (the online store is Snowflake Postgres;
  GCP and government regions are not supported).
- A Snowflake CLI connection whose user has **ACCOUNTADMIN**: the demo creates compute pools, roles, a
  Gateway (`BIND SERVICE ENDPOINT`) and owns the model it monitors.
- A network the account's network policy allows for PATs (the Online Feature Store REST APIs and the
  Gateway accept only a PAT or key-pair JWT, and refuse a PAT from a blocked address).
- [uv](https://docs.astral.sh/uv/) (`brew install uv`) and Node 22 or later for the app.

### Quick start

```bash
bash demo.sh setup -c <connection> --create-pat   # env, PAT, .env, database, online service (~11 min)
bash demo.sh build --yes                          # notebooks 00-05 headless, CHECK lines (~25 min)
bash demo.sh score --suspicious --ingest          # one decision from this machine
bash demo.sh smoke                                # every app API route against the live objects (~2 min)
bash demo.sh app                                  # http://localhost:3417/?persona=deposits
bash demo.sh deploy --yes                         # the app on Snowflake App Runtime, then a smoke test of its URL (~6 min)
bash demo.sh suspend                              # between demos this week; resume + refresh before the next one
bash demo.sh teardown --light --yes               # not demoing for a while: stop all hourly billing, keep data, models and app
bash demo.sh restore                              # bring a light teardown back (~15 min)
bash demo.sh teardown --yes                       # drop everything
```

`setup` is safe to re-run. `build --yes` saves the outputs into the notebooks and prints one
`CHECK <section>: PASS | ...` line per section; a FAIL stops the run and names the log in `.logs/`. Pass
`00` to `05` to run one notebook. If you make the script executable (`chmod +x demo.sh`), `./demo.sh
<command>` works too.

### Set up with Cortex Code

Open this repository in Cortex Code and paste:

```text
Set up the real-time fraud detection demo in the realtime-fraud-ofs folder on my Snowflake account.
1. If uv is not installed, ask me before installing it (brew install uv).
2. Run bash demo.sh --help, then bash demo.sh setup. Add </dev/null to every demo.sh command
   so it never waits for typed input. When it stops and names a flag (such as -c <connection>
   or --create-pat), show me the options it printed (point out the connection marked
   is_default), ask me which to use, and re-run with that flag. If I have no Snowflake CLI
   connection, help me create one with snow connection add.
3. Judge progress by the lines starting with ==>, CHECK, PASS, FAIL or ERROR: (SQL output goes
   to .logs/). If it seems stuck on sign-in, tell me to finish the browser sign-in, then re-run
   the same command. If the PAT sign-in is refused, tell me to connect to a network my account's
   network policy allows (for example, VPN), then re-run.
4. When setup prints Done, tell me the online service now bills every hour until a teardown (light
   or full), and
   ask before running bash demo.sh build --yes (about 25 minutes, ML Jobs and two SPCS
   services). Run it in the background and show me every CHECK line when it finishes.
5. Then run bash demo.sh score --suspicious and bash demo.sh smoke, and show me the verdict,
   the latency and every PASS/FAIL line.
6. Start the app only if I ask (bash demo.sh app, in the background) and give me the URL.
7. Ask before bash demo.sh deploy --yes (it creates a service user, a network policy and an
   integration, and deploys to App Runtime); when it finishes, show me every PASS/FAIL line and the URL.
Do not run teardown, suspend or resume unless I ask.
```

### Manual setup

With a connection whose user has ACCOUNTADMIN, from this folder:

1. `uv sync`, then `cd app && npm ci --include=dev`.
2. Issue a PAT and save it to `~/.snowflake/fraud_ofs_pat` (mode 600):
   `ALTER USER <you> ADD PROGRAMMATIC ACCESS TOKEN FRAUD_OFS_DEMO_PAT ROLE_RESTRICTION = 'ACCOUNTADMIN' DAYS_TO_EXPIRY = 7;`
3. `export FRAUD_OFS_CONNECTION=<connection>`, then `uv run python source_ofs/setup_infra.py`.
4. Run `notebooks_ofs/00` to `05` in order (`uv run jupyter lab notebooks_ofs/`).
5. `cd app && SNOWFLAKE_DEFAULT_CONNECTION_NAME=<connection> npm run dev -- --port 3417`.

Every name (database, warehouse, pools, roles, online service size) is in
[`source_ofs/demo_config.py`](source_ofs/demo_config.py), with environment overrides.

### Lab sections

| # | Notebook | Headless | CHECK lines |
|---|---|---|---|
| 0 | [`00_setup_ofs`](notebooks_ofs/00_setup_ofs.ipynb) | ~1 min after setup | online service, 100k synthetic transactions ending now, `CUSTOMER` entity |
| 1 | [`01_features_ofs`](notebooks_ofs/01_features_ofs.ipynb) | ~3 min | 4 online feature views, stream freshness, point-in-time training set with stream velocity, online reads |
| 2 | [`02_train_ofs`](notebooks_ofs/02_train_ofs.ipynb) | ~8 min | V1 job (batch features), V2 job (Tuner BayesOpt + stream features), registry metrics |
| 3 | [`03_deploy_gateway_ofs`](notebooks_ofs/03_deploy_gateway_ofs.ipynb) | ~4 min | V1/V2 services RUNNING, Gateway, smoke score + SHAP, canary and rollback |
| 4 | [`04_monitor_ofs`](notebooks_ofs/04_monitor_ofs.ipynb) | ~5 min | labelled 50/50 A/B replay, captured logs per version, gateway and version monitors, ROC AUC |
| 5 | [`05_simulator_ofs`](notebooks_ofs/05_simulator_ofs.ipynb) | ~2 min | in-region decision latency (ML Job) into `LATENCY_BENCHMARK` |

### The app

`bash demo.sh app` serves the Fraud Command Center locally with your PAT. Views: **Decide** (one
transaction scored end to end, feature values per view, a to-scale latency ribbon, SHAP), **Live feed**,
**Rollout** (Gateway split with confirm), **Monitor** (per-version recall and precision on labelled live
traffic, the gateway monitor's AUC) and a status sheet. Personas reskin it (`?persona=default` or
`deposits`). `bash demo.sh deploy --yes` puts it on Snowflake App Runtime (serverless) with its own
service user, PAT secret, egress integration and network policy, then runs the smoke test against the
deployed URL; viewers sign in to Snowflake to open it. Details in [`app/README.md`](app/README.md).

### Run in Snowflake (Workspaces / Git)

Snowsight → **Projects → Workspaces → Create Workspace from Git repository**, pointing at
`https://github.com/sfc-gh-snuggehalli/field-demo-enablement`, gives you the notebooks, `source_ofs/` and
the deck in one place. Training (02) and the benchmark (05) already run inside Snowflake as ML Jobs, and
section 2 of notebook 05 (sustained QPS) runs only on a Container Runtime kernel there. The online reads,
stream ingest and Gateway calls in 01, 03 and 04 need a PAT from a network your policy allows, so the
local `demo.sh` path is the one the CHECK lines above come from.

## Measured results

<!-- RESULTS_START -->
From a fresh `setup` + `build --yes` on an empty AWS account (100k synthetic transactions, 2% fraud).
Every figure is printed by a CHECK line, the registry, `LATENCY_BENCHMARK`, or `bash demo.sh smoke`.

| Measure | Result |
|---|---|
| In-region decision (4 views in parallel + V2 model call, ML Job on internal endpoints, n=300) | **p50 19.3 ms, p95 23.0 ms, p99 26.8 ms** |
| Online feature read, server time (`include_diagnostics`) | p50 4.0 ms, p99 6.0 ms |
| Four views read in parallel / model call, in region | p50 8.1 ms / 11.1 ms |
| The same decision from a laptop through the public endpoints | about 670 to 1,500 ms, almost all network |
| First stream event after registration, ingest to a polled online read (laptop) | 2560 ms |
| Point-in-time training set | 100,007 rows, 41 columns, 11,940 rows with stream velocity |
| V1 (32 inputs, batch features) | AUC 0.984; fraud $ caught at 0.5% / 2.5% review 29.1% / 82.6% |
| V2 (37 inputs, + continuous stream, BayesOpt) | AUC 0.990; fraud $ caught at 0.5% / 2.5% review 26.1% / 87.8% |
| Labelled 50/50 replay through the Gateway (1,000 rows) | At the review threshold V1 recall 99%, precision 82%; V2 recall 96%, precision 100%. |
| App smoke (`bash demo.sh smoke`) | 7/7 routes; a risky customer scored 0.858 (Decline) |
| Wall clock | setup about 11 min (online service), build about 25 min |
<!-- RESULTS_END -->

## Feature views

| Name | Type | Features | Online freshness |
|---|---|---|---|
| `CUSTOMER_PROFILE_FEATURES` | Batch | tenure, credit score, typical amount, prior reports, ... | daily refresh + 1 min sync |
| `CUSTOMER_TXN_AGG` | Tiled aggregates (`Feature` API, 1h tiles) | avg / sum / count / **min / max / stddev** over 1h, 24h, 7d | 1 min refresh + 1 min sync |
| `TXN_STREAM_VELOCITY` | Stream (REST Ingest) | latest event + derived risk signals | every event |
| `TXN_STREAM_AGG` | Stream, **continuous** aggregates | count 10m / 1h, sum / max 1h, risk-signal sum 1h | every event |

## Snowflake objects

| Object | Notes |
|---|---|
| `FRAUD_OFS_DEMO_DB` | `SOURCE_DATA`, `FEATURE_STORE` (feature store + online service), `ML_PIPELINE` (training data, model, services, gateway, monitors), `APP` (app service) |
| `FRAUD_OFS_MODEL` V1 / V2 | registry metrics include `fraud_usd_capture_at_0_5pct` / `_2_5pct`; SHAP via `EXPLAIN` on the warehouse |
| `FRAUD_OFS_SVC_V1` / `_V2` | SPCS services on `FRAUD_OFS_INFERENCE_POOL`, Auto Capture on, one warm replica |
| `FRAUD_OFS_GATEWAY` | stable URL, traffic split |
| `FRAUD_OFS_GATEWAY_MONITOR` | gateway model monitor (V1 vs V2, ground truth joined on `TRANSACTION_ID`) |
| `FRAUD_OFS_MONITOR` | version monitor on V1 against its training baseline |
| `FRAUD_GROUND_TRUTH`, `LATENCY_BENCHMARK` | labels written by notebook 04 and the app's live feed; in-region latency |
| `FRAUD_OFS_TRAINING_POOL`, `FRAUD_OFS_INFERENCE_POOL`, `FRAUD_OFS_WH` | CPU_X64_S pools, XS warehouse |
| `FRAUD_OFS_PRODUCER`, `FRAUD_OFS_CONSUMER` | online service producer and consumer roles, granted to ACCOUNTADMIN |
| PAT `FRAUD_OFS_DEMO_PAT` | on your user, role-restricted to ACCOUNTADMIN, 7 days (`bash demo.sh pat` reissues it) |
| `APP.FRAUD_COMMAND_CENTER` + `FRAUD_CC_SVC`, `FRAUD_CC_RUNTIME`, `FRAUD_CC_SVC_POLICY`, `FRAUD_CC_EAI` | after `deploy`: the App Runtime app (serverless) and its identity; its PAT `FRAUD_CC_PAT` lives in `APP.FRAUD_CC_PAT_SECRET` |

## Cost control

| Command | Does |
|---|---|
| `bash demo.sh suspend` | suspends services, monitors, feature-view refreshes, pools and the warehouse (the app is serverless and idles out on its own) |
| `bash demo.sh resume` | brings it all back (allow about 5 minutes) |
| `bash demo.sh refresh --hours 6` | appends a few hours of fresh traffic so the 1h / 24h windows aren't empty on demo day |
| `bash demo.sh teardown --light --yes` | light teardown: `suspend`, then drops the online service and its feature views and stream source. Keeps the database, data, trained models, model services, Gateway, monitors, the deployed app and its identity, PATs and `.env` |
| `bash demo.sh restore` | brings a light teardown back: reissues the PATs if they expire within a day, re-creates the online service (~10 min), resumes, re-registers the feature views (notebook 01), re-points the deployed app's egress at the new online service hosts, appends 6 hours of traffic and scores one decision |
| `bash demo.sh teardown --yes` | full teardown: drops the feature views and online service, then the app and its identity, the database, pools, warehouse and roles, and revokes the PAT |

The **online service bills every hour it exists** (it cannot be suspended), so `suspend` alone still
bills. Pick by the gap to the next demo:

| Next demo | Run | Still bills | To come back |
|---|---|---|---|
| This week | `suspend` | the online service, hourly | `resume`, then `refresh --hours 6` (~5 min) |
| Weeks away | `teardown --light --yes` | storage only, plus the app while someone opens it | `restore` (~15 min; skips data generation and V1/V2 training) |
| Done for good | `teardown --yes` | nothing | `setup` and `build` (~35 min) |

After `restore`, run `bash demo.sh smoke` (or `smoke --url <deployed app URL>`). The PATs last 7
days; `restore` reissues them when they are due, and `bash demo.sh pat` does it on demand.

## Known gotchas (GA, `snowflake-ml-python` 2.12)

- **The stream backfill is asynchronous.** A training set built right after registering a stream view
  silently gets all-zero `RT_*` columns and the model ignores velocity. Notebook 01 rebuilds the
  training set until the stream columns are populated, and its CHECK fails otherwise.
- **Stream views start empty online.** Backfill lands in the offline store; online values appear once
  events are ingested.
- **One event per customer per second** in continuous aggregates: same-timestamp events for one key count once.
- **`EXPLAIN` is not served online** (table function), so SHAP runs on the warehouse with
  `WITH mv AS MODEL ... VERSION ... SELECT ... TABLE(mv!EXPLAIN(...))`.
- **Postgres batch `target_lag` minimum is 1 minute** (shorter warns); use a stream view for fresher data.
- **The query API returns positional arrays**: request `metadata_options: {include_names: true}` to map values to names.
- **Ingest timestamps must be ISO 8601** (`2026-12-09T22:10:01Z`).
- **The Tuner API needs `uses_snowflake_trainer`** in `TunerConfig` (False for a plain XGBoost trial). It
  ships in the Container Runtime image (ML Jobs), not the pip wheel.
- **Gateway monitors are case-sensitive** on prediction columns: `PREDICTION_SCORE_COLUMNS = ('output_feature_1')`.
- **A just-registered stream source can take a few seconds** before the online service accepts ingest for it ("Unknown stream source").
- **Calibration matters for canaries.** If HPO lets `scale_pos_weight` drift far from the class ratio,
  V2's probabilities compress and a shared decision threshold under-flags; `hpo.py` keeps it near 49:1.
- **A model can't be loaded locally** if the ML Job's container had different package pins; register
  inside the job and score with `mv.run()` on the warehouse.
- **The online service won't drop while feature views exist** (error 608001), and it needs the
  `FEATURE_STORE` schema to drop at all. `demo.sh teardown` deletes the feature views and stream sources,
  drops the service, and only then drops the database.
- **Don't drop the database under a live online service.** After that, a rebuild with the same names
  registered the stream views but every ingest failed offline (HTTP 503 `WRITE_ERROR`, "Failed to
  retrieve pipe ...-STREAMING with role SYSTEM"). Deleting the two stream views and the stream source
  and registering them again (re-run notebook 01) fixed it.
- **Gateway monitor metrics are hourly.** The first ROC AUC per service appears once the hour the
  traffic ran in has closed; until then the monitor is ACTIVE with no rows. Drift and stat functions
  need the score column quoted: `'"output_feature_1"'`.
- **Suspend, don't `STOP ALL`.** `ALTER COMPUTE POOL ... STOP ALL` drops the services in the pool;
  `scripts/suspend.sql` suspends them so `resume` can bring them back.
- **A serverless App Runtime app can't be suspended** (error 094531). It auto-suspends after an hour
  idle, so `suspend` leaves it alone.
- **A re-created online service has new hostnames.** The deployed app's egress rule is built from
  them, so `restore` re-runs `scripts/app_runtime_access.sql`; without that the app can't reach it.
- **The deployed app needs a PAT from Snowflake's egress ranges.** The OFS REST APIs and the Gateway
  refuse the App Runtime session token, so `deploy` gives a service user a PAT (in a secret) and a
  user-level network policy that adds `SYSTEM$GET_SNOWFLAKE_EGRESS_IP_RANGES` to the account's allowed
  IPs. A PAT restricted to a non-ACCOUNTADMIN role must be issued from a session in that role.
- **Rotate with a grace period.** `demo.sh pat` keeps the old token valid for an hour; with
  `EXPIRE_ROTATED_TOKEN_AFTER_HOURS = 0` the running app failed its PAT calls until it re-read the
  secret (it does every 5 minutes).
- **Egress rules must resolve.** A `HOST_PORT` egress rule rejects a placeholder like `localhost:443`,
  so `scripts/app_runtime_access.sql` builds it from the live online service and Gateway hosts.

## Key Concepts

- **Online service:** one managed Snowflake Postgres serving layer per feature store, with query and
  ingest REST endpoints. It is sized (XS to 3XL), autoscales within the size, and bills while it exists.
- **Same definitions, two stores:** a feature view computes once; the offline store feeds point-in-time
  training sets, and the online store serves the latest value per key.
- **Continuous aggregates:** the online service updates 10-minute and 1-hour windows on every ingested
  event, so a burst of transactions moves the score without retraining.
- **Gateway:** a stable URL in front of model services, with a declarative traffic split. Canary and
  rollback are one `ALTER GATEWAY` each; clients never change.
- **Auto Capture + monitors:** every request and response lands in the model's inference table; the
  gateway monitor joins late labels on `TRANSACTION_ID` and compares versions on the same traffic.

## References

- [Serving online features (Online Feature Store)](https://docs.snowflake.com/en/developer-guide/snowflake-ml/feature-store/online-feature-store)
- [Snowflake Feature Store](https://docs.snowflake.com/en/developer-guide/snowflake-ml/feature-store/overview)
- [Snowflake ML Jobs](https://docs.snowflake.com/en/developer-guide/snowflake-ml/ml-jobs/overview)
- [Model Serving in Snowpark Container Services](https://docs.snowflake.com/en/developer-guide/snowflake-ml/model-registry/container)
- [Stable endpoints with Snowflake Gateway](https://docs.snowflake.com/en/developer-guide/snowflake-ml/inference/stable-endpoints-api-reference) and [CREATE GATEWAY](https://docs.snowflake.com/en/sql-reference/sql/create-gateway)
- [Gateway monitoring and A/B testing](https://docs.snowflake.com/en/developer-guide/snowflake-ml/inference/gateway-monitor-and-ab-testing)
- [Model monitoring](https://docs.snowflake.com/en/developer-guide/snowflake-ml/model-registry/model-observability)
- [ALTER COMPUTE POOL](https://docs.snowflake.com/en/sql-reference/sql/alter-compute-pool)
- [Programmatic access tokens](https://docs.snowflake.com/en/user-guide/programmatic-access-tokens)
- [Online Feature Store benchmark kit](https://github.com/Snowflake-Labs/snowflake-feature-store-online-benchmark-kit)
