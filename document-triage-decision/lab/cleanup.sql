-- =============================================================================
-- Document Triage with Snowflake Decision Lab: Cleanup Script
-- =============================================================================
-- Tears down everything the module creates so you can start fresh, then re-run
-- lab/setup.sql. DOCUMENT_TRIAGE_DECISION_DEMO is dedicated to this demo, so the
-- fast path drops the database (cascading every schema, table, stage, staged PDF,
-- procedure and function created by setup.sql AND the notebook) plus the warehouse,
-- which a DROP DATABASE does not cascade. The lab creates no roles, integrations,
-- compute pools or PATs, and changes no user defaults.
--
-- Requires the role that owns the objects (the role you ran setup.sql and the
-- notebook with, for example SYSADMIN). All statements use IF EXISTS, so this is
-- safe to run repeatedly or against a partially created demo.
-- =============================================================================

-- ─────────────────────────────────────────────────────────────────────────────
-- FAST PATH — drop the whole demo (recommended for "start fresh")
-- ─────────────────────────────────────────────────────────────────────────────

USE ROLE SYSADMIN;

DROP DATABASE IF EXISTS DOCUMENT_TRIAGE_DECISION_DEMO;
DROP WAREHOUSE IF EXISTS DOCUMENT_TRIAGE_DECISION_WH;

-- ─────────────────────────────────────────────────────────────────────────────
-- Cleanup complete. Re-run lab/setup.sql, then the notebook, to rebuild.
-- ─────────────────────────────────────────────────────────────────────────────


-- =============================================================================
-- ALTERNATIVE — object-by-object teardown (KEEP the database/warehouse)
-- =============================================================================
-- Use this instead of the fast path if DOCUMENT_TRIAGE_DECISION_DEMO holds other
-- work you want to keep. Comment out the two fast-path DROP lines above and run the
-- block below. To re-run only the notebook, you do not need any of this: every
-- notebook table is CREATE OR REPLACE.
--
-- -- Notebook outputs (EVAL and PIPELINE)
-- DROP TABLE IF EXISTS DOCUMENT_TRIAGE_DECISION_DEMO.EVAL.COST_PROJECTION;
-- DROP TABLE IF EXISTS DOCUMENT_TRIAGE_DECISION_DEMO.EVAL.COST_SENSITIVITY;
-- DROP TABLE IF EXISTS DOCUMENT_TRIAGE_DECISION_DEMO.EVAL.SCORES_DECISION;
-- DROP TABLE IF EXISTS DOCUMENT_TRIAGE_DECISION_DEMO.EVAL.SCORES_LAYOUT_EVERY_PAGE;
-- DROP SCHEMA IF EXISTS DOCUMENT_TRIAGE_DECISION_DEMO.PIPELINE;   -- every pipeline table, PAGE_LOG, STEP_METRICS
-- -- setup.sql objects
-- DROP FUNCTION IF EXISTS DOCUMENT_TRIAGE_DECISION_DEMO.RAW.PAGE_TEXT(STRING);
-- DROP PROCEDURE IF EXISTS DOCUMENT_TRIAGE_DECISION_DEMO.RAW.GENERATE_PACKETS(INT, INT);
-- DROP TABLE IF EXISTS DOCUMENT_TRIAGE_DECISION_DEMO.RAW.PACKETS;
-- DROP STAGE IF EXISTS DOCUMENT_TRIAGE_DECISION_DEMO.RAW.PACKETS_STAGE;   -- removes the staged PDFs
-- DROP TABLE IF EXISTS DOCUMENT_TRIAGE_DECISION_DEMO.EVAL.GT_PAGES;
-- DROP TABLE IF EXISTS DOCUMENT_TRIAGE_DECISION_DEMO.EVAL.GT_FIELDS;
-- DROP TABLE IF EXISTS DOCUMENT_TRIAGE_DECISION_DEMO.EVAL.FIELD_MAP;
-- DROP TABLE IF EXISTS DOCUMENT_TRIAGE_DECISION_DEMO.EVAL.RATE_CARD;
-- DROP TABLE IF EXISTS DOCUMENT_TRIAGE_DECISION_DEMO.EVAL.PLANNING_SCENARIOS;
-- =============================================================================
