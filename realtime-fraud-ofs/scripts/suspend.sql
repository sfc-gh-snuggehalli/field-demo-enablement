-- Fraud detection OFS demo: pause the hourly-billed compute between demos (./demo.sh suspend).
-- Run as the role that owns the demo objects (ACCOUNTADMIN by default).
--
-- The app service is serverless (cannot be suspended) and is left running.
-- What keeps billing after this script:
--   * The Online Feature Store service bills every hour it EXISTS and cannot be
--     suspended. If the gap is long, ./demo.sh teardown --light runs this script and drops it
--     (data, models and app stay); ./demo.sh restore re-creates it (about 10 minutes) and
--     re-registers the feature views.
--   * Storage (tables, model artifacts, inference logs) bills at storage rates.

USE ROLE ACCOUNTADMIN;

ALTER SERVICE IF EXISTS FRAUD_OFS_DEMO_DB.ML_PIPELINE.FRAUD_OFS_SVC_V1 SUSPEND;
ALTER SERVICE IF EXISTS FRAUD_OFS_DEMO_DB.ML_PIPELINE.FRAUD_OFS_SVC_V2 SUSPEND;

ALTER MODEL MONITOR IF EXISTS FRAUD_OFS_DEMO_DB.ML_PIPELINE.FRAUD_OFS_GATEWAY_MONITOR SUSPEND;
ALTER MODEL MONITOR IF EXISTS FRAUD_OFS_DEMO_DB.ML_PIPELINE.FRAUD_OFS_MONITOR SUSPEND;
ALTER DYNAMIC TABLE IF EXISTS FRAUD_OFS_DEMO_DB.ML_PIPELINE.FRAUD_INFERENCE_AUTOCAPTURE SUSPEND;

-- The tiled and continuous feature views refresh every minute on FRAUD_OFS_WH.
ALTER DYNAMIC TABLE IF EXISTS FRAUD_OFS_DEMO_DB.FEATURE_STORE."CUSTOMER_TXN_AGG$V1" SUSPEND;
ALTER DYNAMIC TABLE IF EXISTS FRAUD_OFS_DEMO_DB.FEATURE_STORE."TXN_STREAM_AGG$V1" SUSPEND;
ALTER DYNAMIC TABLE IF EXISTS FRAUD_OFS_DEMO_DB.FEATURE_STORE."CUSTOMER_PROFILE_FEATURES$V1" SUSPEND;

-- Suspend, never STOP ALL: STOP ALL drops the services, and resume.sql could not bring them back.
ALTER COMPUTE POOL IF EXISTS FRAUD_OFS_INFERENCE_POOL SUSPEND;
ALTER COMPUTE POOL IF EXISTS FRAUD_OFS_TRAINING_POOL SUSPEND;
-- SUSPEND errors on a warehouse that is already suspended, so a second run must not stop here.
EXECUTE IMMEDIATE $$
BEGIN
  ALTER WAREHOUSE IF EXISTS FRAUD_OFS_WH SUSPEND;
  RETURN 'FRAUD_OFS_WH suspended';
EXCEPTION
  WHEN STATEMENT_ERROR THEN RETURN 'FRAUD_OFS_WH already suspended';
END;
$$;
