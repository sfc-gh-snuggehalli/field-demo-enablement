-- =============================================================================
-- Document Triage with Snowflake Decision Lab: billing reconcile
-- =============================================================================
-- Compares what each pipeline step should bill at the rate card (estimated in the
-- notebook from pages and tokens) with what Snowflake billed, by query id.
-- ACCOUNT_USAGE views lag by up to a few hours: empty billed columns right after a
-- run just mean the usage has not landed yet. Run with ./demo.sh reconcile.
-- Requires a role that can read SNOWFLAKE.ACCOUNT_USAGE.
-- =============================================================================

USE DATABASE DOCUMENT_TRIAGE_DECISION_DEMO;
USE WAREHOUSE DOCUMENT_TRIAGE_DECISION_WH;

WITH ai AS (
    SELECT query_id, SUM(credits) AS credits
    FROM SNOWFLAKE.ACCOUNT_USAGE.CORTEX_AI_FUNCTIONS_USAGE_HISTORY
    WHERE start_time >= DATEADD(day, -14, CURRENT_TIMESTAMP())
    GROUP BY 1),
docs AS (
    SELECT query_id, SUM(credits_used) AS credits
    FROM SNOWFLAKE.ACCOUNT_USAGE.CORTEX_DOCUMENT_PROCESSING_USAGE_HISTORY
    WHERE start_time >= DATEADD(day, -14, CURRENT_TIMESTAMP())
    GROUP BY 1)
SELECT m.route, m.step, m.pages_in,
       ROUND(m.est_ai_credits, 4) AS estimated_ai_credits,
       ROUND(ai.credits, 4) AS billed_ai_functions_view,
       ROUND(docs.credits, 4) AS billed_document_processing_view,
       ROUND(ai.credits / NULLIF(m.est_ai_credits, 0), 2) AS billed_over_estimate
FROM PIPELINE.STEP_METRICS m
LEFT JOIN ai ON ai.query_id = m.query_id
LEFT JOIN docs ON docs.query_id = m.query_id
WHERE m.est_ai_credits > 0 OR m.route = 'bakeoff'
ORDER BY m.route, m.step;

-- Totals by route: estimated vs billed
WITH ai AS (
    SELECT query_id, SUM(credits) AS credits
    FROM SNOWFLAKE.ACCOUNT_USAGE.CORTEX_AI_FUNCTIONS_USAGE_HISTORY
    WHERE start_time >= DATEADD(day, -14, CURRENT_TIMESTAMP())
    GROUP BY 1)
SELECT m.route, ROUND(SUM(m.est_ai_credits), 4) AS estimated_ai_credits, ROUND(SUM(ai.credits), 4) AS billed_ai_credits
FROM PIPELINE.STEP_METRICS m LEFT JOIN ai ON ai.query_id = m.query_id
GROUP BY 1 ORDER BY 1;
