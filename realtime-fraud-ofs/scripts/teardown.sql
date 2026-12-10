-- Fraud detection OFS demo: remove everything (./demo.sh teardown runs this file). Irreversible:
-- inference logs are deleted with the model, and the online service must be re-created (about
-- 10 minutes) to run again. Every statement uses IF EXISTS, so it is safe to re-run.
--
-- Run the online service drop FIRST: it goes through the Feature Store SDK and needs the
-- FEATURE_STORE schema, which DROP DATABASE removes. ./demo.sh teardown does it for you; by hand:
--   uv run python source_ofs/setup_infra.py --drop-online-service

USE ROLE ACCOUNTADMIN;

-- The app service first (it lives in the demo database).
DROP APPLICATION SERVICE IF EXISTS FRAUD_OFS_DEMO_DB.APP.FRAUD_COMMAND_CENTER;

-- The deployed app's identity and egress (scripts/app_runtime_access.sql). These reference network
-- rules and a secret inside the database, so they go before it. Drop the user before its policy.
DROP USER IF EXISTS FRAUD_CC_SVC;
DROP NETWORK POLICY IF EXISTS FRAUD_CC_SVC_POLICY;
DROP EXTERNAL ACCESS INTEGRATION IF EXISTS FRAUD_CC_EAI;
DROP ROLE IF EXISTS FRAUD_CC_RUNTIME;

-- Model services, gateway, monitors, feature views, ML Job services, secrets and network rules
-- all live in the database.
DROP DATABASE IF EXISTS FRAUD_OFS_DEMO_DB;

-- Account-level objects DROP DATABASE does not cascade to.
DROP COMPUTE POOL IF EXISTS FRAUD_OFS_INFERENCE_POOL;
DROP COMPUTE POOL IF EXISTS FRAUD_OFS_TRAINING_POOL;
DROP WAREHOUSE IF EXISTS FRAUD_OFS_WH;
DROP ROLE IF EXISTS FRAUD_OFS_PRODUCER;
DROP ROLE IF EXISTS FRAUD_OFS_CONSUMER;

-- ./demo.sh teardown also removes your FRAUD_OFS_DEMO_PAT and the local PAT file. By hand:
--   ALTER USER <you> REMOVE PROGRAMMATIC ACCESS TOKEN FRAUD_OFS_DEMO_PAT;
