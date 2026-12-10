# Demo Script: Real-Time Fraud Decisions on the Snowflake Online Feature Store

About 25 minutes for ML engineers, fraud and risk platform teams and architects, plus Q&A. The [Cuts](#cuts) bring it to 15. It interleaves the deck (`presentations/realtime-fraud-ofs.html`) with the Fraud Command Center app, a terminal and Snowsight. Slide-by-slide detail lives in `presentations/realtime-fraud-ofs-speaker-notes.md`; this file is the run of show.

The audience should leave with three points:

1. **Fresh features, one definition.** The same feature views train the model point in time and serve it online in milliseconds, including stream velocity that moves on every event.
2. **The decision fits the budget in region.** About 19.3 ms p50 for four feature views plus the model, measured inside Snowflake; the 670 to 1,500 ms a laptop sees is network.
3. **A better model ships safely.** V2 goes out behind one Gateway URL, with a canary, a rollback and labelled per-version results.

How to read the beats: **Say** is spoken (paraphrase freely), **Do** is a click or keystroke, **Show** is where to point and the value the room should see, **If** is the fallback.

## Pre-flight

### The day before

- `bash demo.sh build --yes` has run on the demo account and every CHECK line passed (README, Quick start). `bash demo.sh smoke` prints 7/7.
- Rehearse once end to end, and screenshot each expected result: the Decide view for a risky customer (DECLINE), the same customer after the burst, the Rollout view at 90/10, the Monitor view, the registry metrics in Snowsight, and the `LATENCY_BENCHMARK` rows. They are your fallback if the network or a live call fails.
- If the demo was suspended: `bash demo.sh resume` (about 5 minutes), then `bash demo.sh refresh --hours 6` so the 1h and 24h windows reflect now.
- If it had a light teardown (`teardown --light`): `bash demo.sh restore` instead (about 15 minutes). It re-creates the online service, re-registers the feature views, re-points the deployed app, refreshes traffic and reissues the PATs if they are due.
- `bash demo.sh pat` if the PAT expires within a day (setup prints its expiry; it lasts 7 days).

### 30 minutes before

- Connect to a network the account's network policy allows for PATs (VPN on the SE demo accounts).
- `bash demo.sh smoke`: 7/7 PASS. Then start the app: `bash demo.sh app` (leave it running), or present from the App Runtime URL `bash demo.sh deploy` printed (sign in first; re-run `deploy` if notebook 03 ran since).
- Warm-up: score three transactions in the Decide view so the first live call isn't the slowest; open the Monitor view once so its queries are cached.
- Tab 1: the deck at slide 1. Tab 2: the app at `http://localhost:3417/?persona=default`. Tab 3: Snowsight, AI & ML > Models > `FRAUD_OFS_MODEL`. Tab 4: Snowsight, AI & ML > Models > Gateways > `FRAUD_OFS_GATEWAY` > Monitoring.

### Screen setup

- Browser at 125-150% zoom; results must be readable from the back row.
- Hide bookmarks, notifications and the terminal.
- Start on the deck, slide 1. The Gateway is at 100/0 (notebook 04 and the smoke test leave it there).

## Run of show

| # | Segment | Where | Minutes | Ends at |
|---|---|---|---|---|
| 0 | Frame: the problem and the loop | Deck, slides 1-3 | 3 | 3:00 |
| 1 | Features defined once | Deck, slides 4-5 | 3 | 6:00 |
| 2 | One decision, then a burst | App, Decide view | 5 | 11:00 |
| 3 | Training V1 vs V2 | Deck, slides 6-7; Snowsight registry | 3 | 14:00 |
| 4 | Canary and rollback | Deck, slide 8; App, Rollout view | 4 | 18:00 |
| 5 | Where the milliseconds go | Deck, slide 9 | 2 | 20:00 |
| 6 | Labelled A/B and monitors | Deck, slide 10; App, Monitor view; Snowsight gateway monitoring | 3 | 23:00 |
| 7 | Choose, operate, next steps | Deck, slides 12-14 | 2 | 25:00 |

Slide 11 (the Command Center) is shown live in segments 2, 4 and 6, so skip it in the deck.

## 0. Frame: the problem and the loop (Deck, slides 1-3, 3 min)

**Say:** Every authorization waits on this decision. You get tens of milliseconds, the attack happens in minutes, and the model you trust today needs replacing next quarter. We'll run the whole loop on Snowflake: fresh features, a decision, a safer model, and proof on labelled traffic.

**Do:** Slide 1, then 2, then 3.

**Show:** Slide 1: 19.3 ms in-region decision and 87.8% of fraud dollars caught at a 2.5% review rate. Slide 3: point at the online service and the Gateway, the two objects the rest of the talk lives on.

## 1. Features defined once (Deck, slides 4-5, 3 min)

**Say:** Four feature views, from daily profile attributes to every-event velocity. The same definition feeds training and the online read, so there's no second pipeline to drift.

**Do:** Slide 4, then slide 5.

**Show:** Slide 4: the four rows and their freshness. Slide 5: `FeatureAggregationMethod.CONTINUOUS` and the measured 2560 ms for the first event after registration, polled from a laptop (under 200 ms p50 in region per the docs).

## 2. One decision, then a burst (App, Decide view, 5 min)

**Say:** Here's one transaction, scored the way production would: four online reads in parallel, then the Gateway.

**Do:** Tab 2, Decide view. Pick a risky preset customer and the **3 a.m. online, abroad** transaction preset, then **Score**.

**Show:** The verdict and probability (the smoke run scored 0.858, Decline; the app labels decisions Approve, Step-up and Decline). The latency ribbon: the solid segment is time inside Snowflake (the online store's server time was about 4.0 ms), the hatched segments are the laptop's network. The feature values per view, then the SHAP bars when they load (5-20 s).

**Do:** Pick a low-risk preset customer and the **Everyday purchase** preset, score it, then press **Account-takeover burst** (rapid events for that customer, one second apart).

**Show:** `RT_TXN_COUNT_10M` climbs with each event and the score moves, with no retraining.

**If:** SHAP is slow, keep talking: it runs `EXPLAIN` on the warehouse because online services serve `predict_proba` only. **Fill while it runs:** "That's the same registered version, so the explanation matches the score."

## 3. Training V1 vs V2 (Deck, slides 6-7; Snowsight registry, 3 min)

**Say:** Training read the same views point in time: 100,007 rows, each seeing only what was known before it. V1 used batch features; V2 added stream velocity and was tuned with BayesOpt, both as ML Jobs inside Snowflake.

**Do:** Slide 6, slide 7, then Tab 3 (the model's versions and metrics).

**Show:** V1 AUC 0.984, 82.6% of fraud dollars at 2.5% review; V2 AUC 0.990, 87.8%. Point at `fraud_usd_capture_at_2_5pct` in the registry metrics.

## 4. Canary and rollback (Deck, slide 8; App, Rollout view, 4 min)

**Say:** Both versions run as services behind one Gateway URL. Shipping V2 is a weight change, and so is undoing it.

**Do:** Slide 8, then Tab 2, Rollout view. Press **Canary 10%** and confirm; switch to Live feed for a few ticks; back to Rollout.

**Show:** The split reads 90/10 and requests per version start to include V2 (captured logs lag up to a minute). Then press **Roll back to V1** and confirm: 100/0.

**If:** Requests per version don't move yet, say the logs are asynchronous and come back to it in segment 6.

## 5. Where the milliseconds go (Deck, slide 9, 2 min)

**Say:** What you just saw from my laptop is mostly network. Inside the region, the same path is an ML Job calling the internal endpoints.

**Do:** Slide 9.

**Show:** End to end 19.3 ms p50, 23.0 ms p95, 26.8 ms p99 over 300 decisions; online store server time 4.0 ms p50; model call 11.1 ms p50.

## 6. Labelled A/B and monitors (Deck, slide 10; App, Monitor view; Snowsight, 3 min)

**Say:** Every request was captured with its transaction id, so labels join back whenever they arrive.

**Do:** Slide 10, then Tab 2, Monitor view, then Tab 4.

**Show:** The 50/50 replay of 1,000 labelled rows: at the review threshold V1 recall 99%, precision 82%; V2 recall 96%, precision 100%. In Snowsight, the gateway monitor's per-service ROC AUC, one point per hour (the first point appears once the hour the replay ran in has closed, so build the day before).

**If:** The monitor chart is empty, its first refresh can take a few minutes after a resume; show the screenshot.

## 7. Choose, operate, next steps (Deck, slides 12-14, 2 min)

**Say:** Pick the feature view type by how fast the signal moves. The online service is the one piece that bills while it exists; everything else suspends.

**Do:** Slides 12, 13, 14.

**Show:** Slide 14's four next steps; close on the highlight box.

## Cuts

Cut from the top of this list first:

1. Segment 7 down to slide 14 only (saves 1 minute).
2. Segment 5 (saves 2 minutes): say the in-region number in segment 2 instead.
3. Segment 3's Snowsight tab (saves 1 minute): the table on slide 7 has the same numbers.
4. Segment 1 down to slide 5 only (saves 1 minute).
5. Segment 6's Snowsight tab (saves 1 minute).
6. Segment 4's live feed ticks (saves 2 minutes): press Canary 10% and roll back.
7. Segment 2's SHAP wait (saves 2 minutes): score, burst, move on.

That brings the talk to about 15 minutes. Never cut segment 2. It is the only moment the room sees a real decision on fresh features, and the burst is what makes "real time" concrete.

## Recovery tips

| Symptom | Likely cause | Recovery |
|---|---|---|
| Every app call fails with 401 or the score route errors | PAT expired, or the laptop is off the allowed network | `bash demo.sh pat`; reconnect VPN; restart `bash demo.sh app` |
| Gateway calls return 404 | Authorization failure (Gateways answer 404, not 401), or the services are suspended | Check the network, then `bash demo.sh resume` and wait about 5 minutes |
| Online reads time out after a resume | The online service is warming up | Score three transactions to warm it; use the screenshot meanwhile |
| SHAP takes over 20 s | Warehouse resuming | Keep talking (see segment 2), or skip to the burst |
| Burst doesn't move the score | Same-second events count once, or the stream view was just re-registered | Wait 2 s and press Account-takeover burst again; show the screenshot |
| Rollout split doesn't change | `ALTER GATEWAY` takes up to a minute | Refresh the view after 30 s |
| Monitor view empty | Monitors suspended or first refresh pending | `bash demo.sh resume`; show the screenshot |
| 1h / 24h features all zero | History older than the windows (demo built days ago) | `bash demo.sh refresh --hours 6`, wait two minutes for the tiled view |

## Q&A prep

**How fresh are stream features in production?** The docs quote under 200 ms p50 and 500 ms p99 from ingest to queryable in region. From a laptop this build measured 2560 ms for the first event after registration, public round trips included.

**What does the online service cost?** It bills every hour it exists at its size (S here), plus autoscale nodes above the baseline, and it cannot be suspended. Size by working set and QPS; resize later with `alter_online_service`.

**Can we use key-pair auth instead of a PAT?** Yes. The REST APIs and Gateway accept a PAT or a key-pair JWT, not a session token.

**Why not serve SHAP online?** `EXPLAIN` is a table function, which online services don't serve. It runs on the warehouse against the same registered version.

**What if V2 needs features V1 doesn't?** Send the superset with `dataframe_records`; each model ignores inputs it doesn't use. Remove the extras after the cutover.

**Is this the right store for batch-only features?** Hybrid tables can serve batch-only features. The Postgres online service is for stream ingest, real-time views, REST and single-digit-millisecond reads.

## After the talk

- `bash demo.sh suspend` if you'll demo again this week; the online service keeps billing.
- `bash demo.sh teardown --light --yes` if the next demo is weeks away: it stops every hourly charge and keeps the data, models and app; `bash demo.sh restore` brings it back.
- Share the deck link and the repo folder; the README's "Set up with Cortex Code" prompt sets it up from scratch.
- When you're done with the demo for good: `bash demo.sh teardown --yes`.
