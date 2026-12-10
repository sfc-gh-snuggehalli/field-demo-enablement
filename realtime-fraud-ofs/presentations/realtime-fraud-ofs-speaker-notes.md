# Speaker Notes: Real-Time Fraud Decisions on the Snowflake Online Feature Store

## Account Context Summary

Scenario: a card issuer's fraud team (fictional brand **Sentinel Financial** in the app) wants to
decide every authorization on fresh features, ship a better model safely, and prove it on labelled
traffic. The lab builds the whole loop in one database, `FRAUD_OFS_DEMO_DB`, on 100k synthetic
transactions over the trailing 30 days (2% fraud as short account-takeover bursts). V1 is trained on
batch features; V2 adds continuous stream velocity and is tuned with BayesOpt. Every number in the
deck comes from a headless `bash demo.sh build --yes` run (CHECK lines) and the in-region benchmark
table `LATENCY_BENCHMARK`.

---

## Slide 1: Hero

**Talking Points:**
- One transaction, scored on fresh features in about 19.3 ms p50 inside the region: four
  online feature views read in parallel, then one model call.
- The online store's own read time is about 4.0 ms; most of the budget is the model and the hops.
- The tuned V2, with stream features, catches 87.8% of fraud dollars when the team reviews
  2.5% of transactions.
- Rollout is one URL: the Gateway shifts traffic between versions and rolls back in one statement.

**Presenter Notes:**
- Say "in region" every time you quote the 19 ms number. From a laptop the same call measured 670 to
  1,500 ms here, almost all network (slide 9).
- The fraud-dollar metric is the one fraud leaders recognise; AUC is for the ML engineers in the room.

**References:**
- https://docs.snowflake.com/en/developer-guide/snowflake-ml/feature-store/online-feature-store

---

## Slide 2: Fraud Decisions Have No Time and Little Context

**Talking Points:**
- Four problems: a tight latency budget, batch features that miss minutes-scale attacks, training and
  serving pipelines that drift, and the risk of shipping a new model blind.
- The rest of the deck answers each one with a Snowflake object you can point at.

**Presenter Notes:**
- Ask the room what their current decision budget is and where features come from at decision time.
  Many teams run a separate key-value store fed by a second pipeline; that is the skew problem.

**References:**
- https://docs.snowflake.com/en/developer-guide/snowflake-ml/feature-store/overview

---

## Slide 3: Architecture

**Talking Points:**
- Sources: the transaction and profile tables, the live event stream (REST ingest), and late labels.
- The Feature Store defines batch, tiled and stream feature views once; the online service (Snowflake
  Postgres) serves them with query and ingest REST endpoints.
- ML Jobs train V1 and V2 into the Registry; SPCS services serve them behind a Gateway with Auto
  Capture; monitors join labels back on the transaction id.
- The Command Center app is just a client of those endpoints.

**Presenter Notes:**
- Everything here lives in one database plus two compute pools and a warehouse; `bash demo.sh teardown`
  removes it all.
- The online service is created once per feature store; it is the only piece that cannot be suspended.

**References:**
- https://docs.snowflake.com/en/developer-guide/snowflake-ml/feature-store/online-feature-store
- https://docs.snowflake.com/en/developer-guide/snowflake-ml/inference/stable-endpoints-api-reference

---

## Slide 4: One Definition, Two Stores

**Talking Points:**
- Four online feature views, from daily profile attributes to every-event velocity.
- The same feature view feeds the point-in-time training set and the online read, so there is no
  second pipeline to drift.

**Presenter Notes:**
- Batch views sync offline to online on `target_lag` (minimum 1 minute on Postgres); `refresh_freq`
  drives the offline dynamic table. Effective lag is roughly the sum.
- Keep feature view name plus version at 45 characters or fewer with Postgres online serving.
- The tiled view uses the `Feature` aggregation API with 1-hour tiles; min, max and stddev are supported.

**References:**
- https://docs.snowflake.com/en/developer-guide/snowflake-ml/feature-store/online-feature-store

---

## Slide 5: Stream Features That Move on Every Event

**Talking Points:**
- A stream source defines the event schema; a named pandas function transforms each event (and the
  backfill); `FeatureAggregationMethod.CONTINUOUS` keeps 10-minute and 1-hour windows current.
- Measured in this build: 2560 ms from the ingest call to the value showing up in a polled
  online read, for the first event after registration, from a laptop (each poll is a public round
  trip). The documented in-region figure is under 200 ms p50 and 500 ms p99.

**Presenter Notes:**
- Same-timestamp events for one key count once in continuous aggregates, so the app's burst spaces
  events one second apart.
- Ingest timestamps must be ISO 8601. Right after registration, ingest can return a retryable 503 or
  "Unknown stream source" for a few seconds; the lab retries.
- Stream views start empty online: the backfill seeds the offline store, and online values appear as
  events arrive.

**References:**
- https://docs.snowflake.com/en/developer-guide/snowflake-ml/feature-store/online-feature-store

---

## Slide 6: Point-in-Time Training from the Same Views

**Talking Points:**
- `generate_training_set` joins every feature as of each transaction's timestamp: 100,007 rows,
  41 columns, no leakage from the future.
- The model trains on exactly the values the online store would have served at that moment.

**Presenter Notes:**
- The warning box is the gotcha worth repeating: a stream view's backfill is asynchronous, and a
  training set built too early has all-zero `RT_*` columns. Notebook 01 rebuilds until
  `RT_TXN_COUNT_1H > 0` rows exist, and its CHECK prints how many (11,940 in this build).

**References:**
- https://docs.snowflake.com/en/developer-guide/snowflake-ml/feature-store/overview

---

## Slide 7: V1 vs V2: Trained and Tuned Inside Snowflake

**Talking Points:**
- V1: XGBoost on batch features only. V2: Tuner API BayesOpt over the same model family, plus five
  continuous stream features.
- Registry metrics include fraud dollars caught at 0.5% and 2.5% review rates; read them with the
  fraud team, not just AUC.

**Presenter Notes:**
- Read the table honestly: in this build V2 catches more fraud dollars at a 2.5% review rate
  (87.8% vs 82.6%) but slightly fewer at 0.5% (26.1% vs 29.1%). The review budget decides which model
  wins, which is exactly why the canary and the labelled monitor matter.
- Both jobs run with `submit_directory()` on `FRAUD_OFS_TRAINING_POOL`; the Tuner ships in the
  Container Runtime image, not the pip wheel. `TunerConfig` needs `uses_snowflake_trainer`.
- `hpo.py` keeps `scale_pos_weight` near the class ratio (about 49:1) so V2 stays calibrated against
  the shared decision threshold.
- Register inside the job: a model built in a container with different pins may not load locally.

**References:**
- https://docs.snowflake.com/en/developer-guide/snowflake-ml/ml-jobs/overview

---

## Slide 8: Serving Behind a Stable Gateway

**Talking Points:**
- Each version is its own SPCS service with Auto Capture and one warm replica.
- The Gateway has a permanent hostname; a canary is an `ALTER GATEWAY` with new weights, and so is
  the rollback. Clients never change URLs.
- SHAP runs on the warehouse against the same registered version.

**Presenter Notes:**
- Weights must sum to 100; a gateway routes to at most 5 endpoints by default; changes take effect
  within about a minute.
- Authorization failures through a gateway return 404, not 401: check the PAT and network policy first.
- Gateway routing with superset features works with `dataframe_records`, which is what the client sends.

**References:**
- https://docs.snowflake.com/en/developer-guide/snowflake-ml/inference/stable-endpoints-api-reference
- https://docs.snowflake.com/en/sql-reference/sql/create-gateway

---

## Slide 9: Where the Milliseconds Go

**Talking Points:**
- Notebook 05 runs the decision path as an ML Job inside the region, on internal endpoints: end to end
  19.3 ms p50, 26.8 ms p99 over 300 decisions.
- The online store's own server time is about 4.0 ms p50; the model call is about
  11.1 ms.
- From a laptop the same decision took about 670 to 1,500 ms: that is network, not Snowflake.

**Presenter Notes:**
- A production decision service runs next to Snowflake (or in SPCS) and calls the internal URLs.
- For sustained QPS, notebook 05 section 2 runs paced multiprocess load on a Container Runtime kernel;
  the Online Feature Store benchmark kit does the same with Locust.
- Warm up for at least 10 seconds before measuring; the first calls after idle are slower.

**References:**
- https://github.com/Snowflake-Labs/snowflake-feature-store-online-benchmark-kit

---

## Slide 10: Monitoring and a Labelled A/B

**Talking Points:**
- Auto Capture logs every request and response. The transaction id rides along in `extra_columns`,
  so labels that arrive days later join back.
- Notebook 04 replays 1,000 labelled held-out rows at 50/50: at the review threshold V1 recall 99%, precision 82%; V2 recall 96%, precision 100%.
- The gateway monitor compares versions on the same live traffic; the version monitor watches V1's
  drift against its training baseline.

**Presenter Notes:**
- Gateway monitors are case-sensitive on prediction columns: `PREDICTION_SCORE_COLUMNS = ('output_feature_1')`.
- Captured logs and monitor refreshes lag by up to a minute or two; the first monitor refresh runs a
  few minutes after creation.
- In Snowsight: AI & ML > Models > Gateways > FRAUD_OFS_GATEWAY > Monitoring.

**References:**
- https://docs.snowflake.com/en/developer-guide/snowflake-ml/inference/gateway-monitor-and-ab-testing
- https://docs.snowflake.com/en/developer-guide/snowflake-ml/model-registry/model-observability

---

## Slide 11: The Fraud Command Center

**Talking Points:**
- Four views over the real objects: Decide, Live feed, Rollout, Monitor, plus a status sheet.
- The latency ribbon draws time inside Snowflake solid and network hatched, so nobody confuses a
  laptop round trip with platform latency.

**Presenter Notes:**
- Locally it signs in with the demo PAT (`bash demo.sh app`). `bash demo.sh deploy --yes` puts it on
  App Runtime (serverless): a service user whose PAT sits in a SECRET, an external access integration
  to the online service and Gateway hosts, and a user-level network policy that allows App Runtime
  egress. Viewers sign in to Snowflake; see `app/README.md`.
- Personas reskin titles, nouns and presets (`?persona=default` or `deposits`) without naming a customer.

**References:**
- https://docs.snowflake.com/en/developer-guide/snowflake-ml/feature-store/online-feature-store

---

## Slide 12: Which Feature View for Which Signal?

**Talking Points:**
- Batch for slow attributes, tiled for rolling windows, stream with continuous aggregates for
  minutes-scale velocity, and request-time fields for the transaction itself.
- Hybrid tables can serve batch-only features; the Postgres online service is for freshness and
  single-digit-millisecond reads.

**Presenter Notes:**
- Real-time feature views compute at query time from request inputs plus upstream views; this lab
  sends request fields from the caller instead, which keeps the Gateway payload explicit.

**References:**
- https://docs.snowflake.com/en/developer-guide/snowflake-ml/feature-store/online-feature-store

---

## Slide 13: Cost and Operations

**Talking Points:**
- The online service bills every hour it exists and cannot be suspended; everything else suspends.
- `bash demo.sh suspend` and `resume` pause and restore the rest; `refresh` tops up recent traffic
  before a demo so the 1h and 24h windows aren't empty.

**Presenter Notes:**
- `ALTER COMPUTE POOL ... STOP ALL` drops the services in the pool; suspend instead.
- The online service refuses to drop while feature views exist (error 608001), and needs its schema
  to drop at all. `demo.sh teardown` deletes the views, drops the service, then the database.
- Dropping the database underneath a live online service, then rebuilding with the same names, left
  the stream views unable to write offline (HTTP 503, missing streaming pipe) until they were deleted
  and registered again.

**References:**
- https://docs.snowflake.com/en/sql-reference/sql/alter-compute-pool

---

## Slide 14: Next Steps

**Talking Points:**
- Run it (`bash demo.sh setup`, `build --yes`), map your own signals onto the four feature view
  types, measure in region, and put your current model behind a Gateway with Auto Capture first.

**Presenter Notes:**
- A fresh build from an empty account takes about 35 minutes; tear down when the next demo is days away.

**References:**
- https://docs.snowflake.com/en/developer-guide/snowflake-ml/feature-store/online-feature-store
- https://docs.snowflake.com/en/developer-guide/snowflake-ml/ml-jobs/overview
