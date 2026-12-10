-- Fraud detection OFS demo: remove everything. Irreversible: inference logs are deleted
-- with the model, and the online service must be re-created (about 10 minutes) to run again.

USE ROLE ACCOUNTADMIN;

-- The app service first (it lives in the demo database).
DROP APPLICATION SERVICE IF EXISTS FRAUD_OFS_DEMO_DB.APP.FRAUD_COMMAND_CENTER;

-- Online service: drop through the SDK before the schema disappears, from the repo root:
--   uv run python -c "import sys; sys.path.insert(0,'source_ofs'); import demo_config as c, setup_infra as s; \
--     fs = s.get_feature_store(c.get_session()); fs.drop_online_service()"

DROP DATABASE IF EXISTS FRAUD_OFS_DEMO_DB;
DROP COMPUTE POOL IF EXISTS ML_INFERENCE_POOL;
DROP COMPUTE POOL IF EXISTS ML_TRAINING_POOL;
DROP WAREHOUSE IF EXISTS FRAUD_OFS_WH;
DROP ROLE IF EXISTS FRAUD_OFS_PRODUCER;
DROP ROLE IF EXISTS FRAUD_OFS_CONSUMER;

-- Optional: integrations created for the deployed app.
DROP EXTERNAL ACCESS INTEGRATION IF EXISTS FRAUD_CC_EAI;

-- The demo PAT (created for this user) expires on its own after 30 days; to revoke now:
-- ALTER USER <you> REMOVE PROGRAMMATIC ACCESS TOKEN FRAUD_OFS_DEMO_PAT;
