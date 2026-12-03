# Cortex Sense (V3_SENSE)

Cortex Sense is in preview. Building a context needs the `SNOWFLAKE.CORTEX_SENSE_BUILDER`
database role. Until your account has it, `deploy_agents.py` skips `V3_SENSE` and removes the
`cortex_sense` tool from `V4_INSTRUCTIONS`, `lab/access.sql` skips the context grant, and every
other part of the lab runs normally.

What V3 adds: Q3 (partner-sourced deals) is the long-tail question. No governed definition in
the merchant semantic view covers it, and the opportunity `LEAD_SOURCE` field that looks right is
stale (7 deals). Sense learns from query history and the Partner 360 model that the teams answer
it from `FCT_PARTNER_REFERRAL` (Accepted referrals, 23 deals).

## Steps once you have access

1. Seed query history, six times, then wait about 45 minutes for `ACCOUNT_USAGE`:

   ```bash
   for i in 1 2 3 4 5 6; do uv run --frozen snow sql -c <conn> -f lab/sense/seed_query_history.sql >/dev/null; done
   ```

2. Build the context `CONTEXT_ORCH_DEMO.SENSE.MERIDIAN` from [`scope.yaml`](scope.yaml). In
   Cortex Code: *"Set up Cortex Sense for MERIDIAN in CONTEXT_ORCH_DEMO.SENSE"* (the cortex-sense
   skill proposes the scope, you type `build`, then accept the description). Use this scope:

   | | Pattern |
   |---|---|
   | Include tables | `CONTEXT_ORCH_DEMO.CORE.*` |
   | Include semantic views | `SV_MERCHANT_INTELLIGENCE`, `SV_PARTNER_360`, `SV_GTM`, `SV_PRODUCT_360`, `SV_ACCOUNT_JOURNEY` (in `CONTEXT_ORCH_DEMO.SEMANTIC`) |
   | Exclude | `CONTEXT_ORCH_DEMO.RAW.*` (legacy and clutter), `CONTEXT_ORCH_DEMO.EVALS.*` (eval ground truth must not leak into the context), `CONTEXT_ORCH_DEMO.OPS.*` |
   | Managing Domain | none. Leave it unbound so the V2 (ontology) and V3 (Sense) layers stay separable in the eval ladder |

   Leave out `SV_MERIDIAN_ALL_TABLES`: it is the V0 anti-pattern. Confirm the context exists with:

   ```sql
   SELECT SYSTEM$CORTEX_AGENT_CORTEX_CONTEXT_BUILDER('{"action":"list-contexts"}');
   ```

   The build processed in a few minutes on the demo account. Check it serves the long tail before
   you deploy: ask the `cortex_sense` tool *"How many partner-sourced deals did we win in October
   2026?"* and look for `FCT_PARTNER_REFERRAL` and the Partner Sourced Deals Won definition.

3. `./demo.sh agents` adds `V3_SENSE`, puts the Sense tool back into `V4_INSTRUCTIONS`, and grants
   `USAGE` on the context to the persona, app and eval roles (`lab/access.sql`). Agents run as the
   caller, so every querying role needs that grant; it gives no data access of its own.

4. `./demo.sh ask --target mi-v3 "How many partner-sourced deals did we win in October 2026?"`
   should answer 23 and cite Cortex Sense.

5. `./demo.sh evals --suite context`, then `./demo.sh collect`. The scorecard's *Which layer fixes
   which failure* table shows Q3 jumping at V3.
