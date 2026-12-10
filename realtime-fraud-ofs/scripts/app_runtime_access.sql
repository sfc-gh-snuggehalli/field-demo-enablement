-- Fraud Command Center on Snowflake App Runtime: the identity and egress the deployed app needs.
-- ./demo.sh deploy runs this (as ACCOUNTADMIN, after build); safe to re-run, and re-run it after
-- notebook 03 recreates the Gateway (new hostname) or before the egress ranges expire. ./demo.sh
-- restore re-runs it because a re-created online service has new hostnames.
--
-- Why: the Online Feature Store REST APIs and the Gateway accept only a PAT or a key-pair JWT, not
-- the app's session token. So the app reads a PAT from a secret and calls the public endpoints
-- through an external access integration, and those calls arrive from Snowflake's egress ranges.
--
-- What this creates (everything except the user, role, policy and integration lives in APP):
--   role FRAUD_CC_RUNTIME             read and ingest features, call the Gateway; nothing else
--   user FRAUD_CC_SVC (SERVICE)       the identity behind the app's PAT (demo.sh issues the PAT)
--   APP.FRAUD_CC_PAT_SECRET           GENERIC_STRING placeholder; demo.sh writes the PAT into it
--   APP.FRAUD_CC_EGRESS_RULE          egress to the OFS query, OFS ingest and Gateway hosts
--   FRAUD_CC_EAI                      the integration app.yml lists
--   APP.FRAUD_CC_SNOWFLAKE_EGRESS_IPS SYSTEM$GET_SNOWFLAKE_EGRESS_IP_RANGES (App Runtime egress)
--   APP.FRAUD_CC_ACCOUNT_IPS          copy of the account policy's allowed IPs (to test the PAT locally)
--   FRAUD_CC_SVC_POLICY               set on FRAUD_CC_SVC only; the account policy is untouched
USE ROLE ACCOUNTADMIN;

CREATE SCHEMA IF NOT EXISTS FRAUD_OFS_DEMO_DB.APP;

-- 1. Least-privilege runtime role and the service user.
CREATE ROLE IF NOT EXISTS FRAUD_CC_RUNTIME COMMENT = 'Fraud Command Center app: OFS REST + Gateway calls only';
GRANT ROLE FRAUD_CC_RUNTIME TO ROLE ACCOUNTADMIN;
GRANT ROLE FRAUD_OFS_CONSUMER TO ROLE FRAUD_CC_RUNTIME;
GRANT ROLE FRAUD_OFS_PRODUCER TO ROLE FRAUD_CC_RUNTIME;
GRANT USAGE ON DATABASE FRAUD_OFS_DEMO_DB TO ROLE FRAUD_CC_RUNTIME;
GRANT USAGE ON SCHEMA FRAUD_OFS_DEMO_DB.FEATURE_STORE TO ROLE FRAUD_CC_RUNTIME;
GRANT USAGE ON SCHEMA FRAUD_OFS_DEMO_DB.ML_PIPELINE TO ROLE FRAUD_CC_RUNTIME;
GRANT USAGE ON WAREHOUSE FRAUD_OFS_WH TO ROLE FRAUD_CC_RUNTIME;
-- CREATE OR REPLACE GATEWAY (notebook 03) drops grants on the Gateway, so these are re-applied here.
GRANT USAGE ON GATEWAY FRAUD_OFS_DEMO_DB.ML_PIPELINE.FRAUD_OFS_GATEWAY TO ROLE FRAUD_CC_RUNTIME;
GRANT SERVICE ROLE FRAUD_OFS_DEMO_DB.ML_PIPELINE.FRAUD_OFS_SVC_V1!ALL_ENDPOINTS_USAGE TO ROLE FRAUD_CC_RUNTIME;
GRANT SERVICE ROLE FRAUD_OFS_DEMO_DB.ML_PIPELINE.FRAUD_OFS_SVC_V2!ALL_ENDPOINTS_USAGE TO ROLE FRAUD_CC_RUNTIME;

CREATE USER IF NOT EXISTS FRAUD_CC_SVC TYPE = SERVICE DEFAULT_ROLE = FRAUD_CC_RUNTIME
  DEFAULT_WAREHOUSE = FRAUD_OFS_WH COMMENT = 'Fraud Command Center app service identity (PAT for OFS REST + Gateway)';
GRANT ROLE FRAUD_CC_RUNTIME TO USER FRAUD_CC_SVC;

-- 2. The secret the app mounts (demo.sh replaces the placeholder with the PAT, never on stdout).
CREATE SECRET IF NOT EXISTS FRAUD_OFS_DEMO_DB.APP.FRAUD_CC_PAT_SECRET TYPE = GENERIC_STRING SECRET_STRING = 'unset'
  COMMENT = 'PAT for FRAUD_CC_SVC (OFS REST + Gateway); ./demo.sh deploy and ./demo.sh pat refresh it';

EXECUTE IMMEDIATE $$
DECLARE
  hosts STRING;
  egress STRING;
  expires STRING;
  acct_policy STRING DEFAULT '';
  acct_ips STRING DEFAULT '';
  acct_rules STRING DEFAULT '';
  allowed STRING;
BEGIN
  -- 3. Egress to this deployment's OFS query, OFS ingest and Gateway hosts (resolved now, not hard-coded).
  SELECT LISTAGG('''' || REGEXP_SUBSTR(e.value:url::STRING, '^https?://([^/:]+)', 1, 1, 'e') || ':443''', ',')
    INTO :hosts
    FROM TABLE(FLATTEN(PARSE_JSON(SYSTEM$GET_FEATURE_STORE_ONLINE_SERVICE_STATUS('FRAUD_OFS_DEMO_DB.FEATURE_STORE')):endpoints)) e
    WHERE e.value:name::STRING IN ('query', 'ingest');
  EXECUTE IMMEDIATE 'DESCRIBE GATEWAY FRAUD_OFS_DEMO_DB.ML_PIPELINE.FRAUD_OFS_GATEWAY';
  SELECT :hosts || ',''' || REGEXP_REPLACE("ingress_url", '^https?://|/.*$', '') || ':443'''
    INTO :hosts FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()));
  -- An egress rule can't hold a placeholder host (it must resolve), so create it from the real ones;
  -- the integration is replaced with it so it always points at the current rule.
  EXECUTE IMMEDIATE 'CREATE OR REPLACE NETWORK RULE FRAUD_OFS_DEMO_DB.APP.FRAUD_CC_EGRESS_RULE MODE = EGRESS TYPE = HOST_PORT VALUE_LIST = (' || hosts ||
    ') COMMENT = ''Fraud Command Center: OFS query, OFS ingest, Gateway''';
  CREATE OR REPLACE EXTERNAL ACCESS INTEGRATION FRAUD_CC_EAI
    ALLOWED_NETWORK_RULES = (FRAUD_OFS_DEMO_DB.APP.FRAUD_CC_EGRESS_RULE)
    ALLOWED_AUTHENTICATION_SECRETS = (FRAUD_OFS_DEMO_DB.APP.FRAUD_CC_PAT_SECRET)
    ENABLED = TRUE COMMENT = 'Fraud Command Center app egress';

  -- 4. Nothing to allow when the account has no network policy.
  SHOW PARAMETERS LIKE 'NETWORK_POLICY' IN ACCOUNT;
  SELECT COALESCE(MAX("value"), '') INTO :acct_policy FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()));
  IF (acct_policy = '') THEN
    RETURN 'Egress ready (' || hosts || '); no account network policy, so no user policy';
  END IF;

  -- 5. Snowflake's egress ranges for this region (unexpired only): where App Runtime calls come from.
  SELECT '''' || LISTAGG(f.value:ipv4_prefix::STRING, ''',''') || '''', MIN(f.value:expires::STRING)
    INTO :egress, :expires
    FROM TABLE(FLATTEN(PARSE_JSON(SYSTEM$GET_SNOWFLAKE_EGRESS_IP_RANGES()))) f
    WHERE f.value:expires::TIMESTAMP_TZ > CURRENT_TIMESTAMP();
  CREATE NETWORK RULE IF NOT EXISTS FRAUD_OFS_DEMO_DB.APP.FRAUD_CC_SNOWFLAKE_EGRESS_IPS MODE = INGRESS TYPE = IPV4 VALUE_LIST = ('127.0.0.1');
  EXECUTE IMMEDIATE 'ALTER NETWORK RULE FRAUD_OFS_DEMO_DB.APP.FRAUD_CC_SNOWFLAKE_EGRESS_IPS SET VALUE_LIST = (' || egress || ')';
  EXECUTE IMMEDIATE 'ALTER NETWORK RULE FRAUD_OFS_DEMO_DB.APP.FRAUD_CC_SNOWFLAKE_EGRESS_IPS SET COMMENT = ''SYSTEM$GET_SNOWFLAKE_EGRESS_IP_RANGES (expires ' || LEFT(expires, 10) || '): App Runtime egress''';

  -- 6. Keep what the account policy allows, so the app's PAT can also be tested from a laptop.
  EXECUTE IMMEDIATE 'DESCRIBE NETWORK POLICY ' || acct_policy;
  SELECT COALESCE(MAX(IFF("name" = 'ALLOWED_IP_LIST', "value", NULL)), ''),
         COALESCE(MAX(IFF("name" = 'ALLOWED_NETWORK_RULE_LIST', "value", NULL)), '')
    INTO :acct_ips, :acct_rules FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()));
  allowed := '''FRAUD_OFS_DEMO_DB.APP.FRAUD_CC_SNOWFLAKE_EGRESS_IPS''';
  IF (acct_ips <> '') THEN
    CREATE NETWORK RULE IF NOT EXISTS FRAUD_OFS_DEMO_DB.APP.FRAUD_CC_ACCOUNT_IPS MODE = INGRESS TYPE = IPV4 VALUE_LIST = ('127.0.0.1');
    EXECUTE IMMEDIATE 'ALTER NETWORK RULE FRAUD_OFS_DEMO_DB.APP.FRAUD_CC_ACCOUNT_IPS SET VALUE_LIST = (''' ||
      ARRAY_TO_STRING(ARRAY_DISTINCT(SPLIT(REPLACE(acct_ips, ' ', ''), ',')), ''',''') || ''')';
    EXECUTE IMMEDIATE 'ALTER NETWORK RULE FRAUD_OFS_DEMO_DB.APP.FRAUD_CC_ACCOUNT_IPS SET COMMENT = ''Copy of ' || acct_policy || ' ALLOWED_IP_LIST for FRAUD_CC_SVC''';
    allowed := allowed || ',''FRAUD_OFS_DEMO_DB.APP.FRAUD_CC_ACCOUNT_IPS''';
  END IF;
  IF (acct_rules NOT IN ('', '[]')) THEN
    SELECT :allowed || ',' || LISTAGG('''' || r.value:fullyQualifiedRuleName::STRING || '''', ',')
      INTO :allowed FROM TABLE(FLATTEN(PARSE_JSON(:acct_rules))) r;
  END IF;

  -- 7. A user-level policy on the service user only.
  CREATE NETWORK POLICY IF NOT EXISTS FRAUD_CC_SVC_POLICY
    ALLOWED_NETWORK_RULE_LIST = ('FRAUD_OFS_DEMO_DB.APP.FRAUD_CC_SNOWFLAKE_EGRESS_IPS')
    COMMENT = 'FRAUD_CC_SVC: the account policy''s allowed IPs plus Snowflake egress (App Runtime)';
  EXECUTE IMMEDIATE 'ALTER NETWORK POLICY FRAUD_CC_SVC_POLICY SET ALLOWED_NETWORK_RULE_LIST = (' || allowed || ')';
  ALTER USER FRAUD_CC_SVC SET NETWORK_POLICY = FRAUD_CC_SVC_POLICY;
  RETURN 'Egress (' || hosts || ') and FRAUD_CC_SVC_POLICY ready; egress ranges expire ' || LEFT(expires, 10);
END;
$$;
