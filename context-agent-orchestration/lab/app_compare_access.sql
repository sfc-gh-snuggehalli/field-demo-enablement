-- Compare on the deployed app (App Runtime). Run as ACCOUNTADMIN; safe to re-run.
--
-- Why: the Snowflake-managed MCP endpoint rejects the App Runtime session token (the Agent API
-- accepts it), so the deployed Meridian Assist runs Compare with the EXEC persona's PAT instead.
-- Inside App Runtime a PAT is refused on the internal host, because an application service cannot
-- set enableCustomCredentials. So the PAT calls leave through an EAI to this account's public host,
-- and arrive from Snowflake's egress ranges (SYSTEM$GET_SNOWFLAKE_EGRESS_IP_RANGES).
--
-- What this creates, all scoped to the Compare path:
--   OPS.MERIDIAN_SNOWFLAKE_API        egress rule: this account's public host, port 443
--   MERIDIAN_SNOWFLAKE_API_EAI        the EAI the app lists in app.yml (USAGE to SYSADMIN)
--   OPS.MERIDIAN_SNOWFLAKE_EGRESS_IPS ingress rule: Snowflake's current egress ranges
--   OPS.MERIDIAN_PERSONA_IPS          ingress rule: a copy of the account policy's ALLOWED_IP_LIST
--   MERIDIAN_EXEC_PERSONA_POLICY      set on CONTEXT_ORCH_EXEC_USER only (account policy untouched)
-- The network policy part is skipped when the account has no network policy.
-- The secret OPS.MERIDIAN_MCP_PAT holds the PAT itself, so demo.sh writes it (setup, pat).
-- The egress ranges expire (the rule comment has the date): re-run this script before then.
-- app.yml SNOWFLAKE_PUBLIC_HOST must match the host printed at the end.
USE ROLE ACCOUNTADMIN;

EXECUTE IMMEDIATE $$
DECLARE
  host STRING DEFAULT LOWER(REPLACE(CURRENT_ORGANIZATION_NAME() || '-' || CURRENT_ACCOUNT_NAME(), '_', '-')) || '.snowflakecomputing.com';
  acct_host STRING DEFAULT LOWER(CURRENT_ORGANIZATION_NAME() || '-' || CURRENT_ACCOUNT_NAME()) || '.snowflakecomputing.com';
  egress STRING;
  expires STRING;
  acct_policy STRING DEFAULT '';
  acct_ips STRING DEFAULT '';
  acct_rules STRING DEFAULT '';
  allowed STRING;
BEGIN
  -- 1. Egress to this account's public host (both spellings of the account name).
  CREATE NETWORK RULE IF NOT EXISTS CONTEXT_ORCH_DEMO.OPS.MERIDIAN_SNOWFLAKE_API MODE = EGRESS TYPE = HOST_PORT VALUE_LIST = ('localhost:443');
  EXECUTE IMMEDIATE 'ALTER NETWORK RULE CONTEXT_ORCH_DEMO.OPS.MERIDIAN_SNOWFLAKE_API SET VALUE_LIST = (''' || host || ':443'', ''' || acct_host || ':443'')';
  ALTER NETWORK RULE CONTEXT_ORCH_DEMO.OPS.MERIDIAN_SNOWFLAKE_API SET COMMENT = 'Meridian Assist: this account''s public API host';
  CREATE EXTERNAL ACCESS INTEGRATION IF NOT EXISTS MERIDIAN_SNOWFLAKE_API_EAI
    ALLOWED_NETWORK_RULES = (CONTEXT_ORCH_DEMO.OPS.MERIDIAN_SNOWFLAKE_API) ENABLED = TRUE
    COMMENT = 'Meridian Assist on App Runtime: Compare calls the Agent, MCP and messages APIs with the EXEC persona PAT';
  GRANT USAGE ON INTEGRATION MERIDIAN_SNOWFLAKE_API_EAI TO ROLE SYSADMIN;

  -- 2. Nothing to allow when the account has no network policy.
  SHOW PARAMETERS LIKE 'NETWORK_POLICY' IN ACCOUNT;
  SELECT COALESCE(MAX("value"), '') INTO :acct_policy FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()));
  IF (acct_policy = '') THEN
    RETURN 'EAI ready; no account network policy, so no user policy. SNOWFLAKE_PUBLIC_HOST = ' || host;
  END IF;

  -- 3. Snowflake's egress ranges for this region (unexpired only).
  SELECT '''' || LISTAGG(f.value:ipv4_prefix::STRING, ''',''') || '''', MIN(f.value:expires::STRING)
    INTO :egress, :expires
    FROM TABLE(FLATTEN(PARSE_JSON(SYSTEM$GET_SNOWFLAKE_EGRESS_IP_RANGES()))) f
    WHERE f.value:expires::TIMESTAMP_TZ > CURRENT_TIMESTAMP();
  CREATE NETWORK RULE IF NOT EXISTS CONTEXT_ORCH_DEMO.OPS.MERIDIAN_SNOWFLAKE_EGRESS_IPS MODE = INGRESS TYPE = IPV4 VALUE_LIST = ('127.0.0.1');
  EXECUTE IMMEDIATE 'ALTER NETWORK RULE CONTEXT_ORCH_DEMO.OPS.MERIDIAN_SNOWFLAKE_EGRESS_IPS SET VALUE_LIST = (' || egress || ')';
  EXECUTE IMMEDIATE 'ALTER NETWORK RULE CONTEXT_ORCH_DEMO.OPS.MERIDIAN_SNOWFLAKE_EGRESS_IPS SET COMMENT = ''SYSTEM$GET_SNOWFLAKE_EGRESS_IP_RANGES (expires ' || LEFT(expires, 10) || '): App Runtime egress for Meridian Assist''';

  -- 4. Keep what the account policy allows, so the persona PAT still works from the laptop.
  EXECUTE IMMEDIATE 'DESCRIBE NETWORK POLICY ' || acct_policy;
  SELECT COALESCE(MAX(IFF("name" = 'ALLOWED_IP_LIST', "value", NULL)), ''),
         COALESCE(MAX(IFF("name" = 'ALLOWED_NETWORK_RULE_LIST', "value", NULL)), '')
    INTO :acct_ips, :acct_rules FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()));
  allowed := '''CONTEXT_ORCH_DEMO.OPS.MERIDIAN_SNOWFLAKE_EGRESS_IPS''';
  IF (acct_ips <> '') THEN
    CREATE NETWORK RULE IF NOT EXISTS CONTEXT_ORCH_DEMO.OPS.MERIDIAN_PERSONA_IPS MODE = INGRESS TYPE = IPV4 VALUE_LIST = ('127.0.0.1');
    EXECUTE IMMEDIATE 'ALTER NETWORK RULE CONTEXT_ORCH_DEMO.OPS.MERIDIAN_PERSONA_IPS SET VALUE_LIST = (''' ||
      ARRAY_TO_STRING(ARRAY_DISTINCT(SPLIT(REPLACE(acct_ips, ' ', ''), ',')), ''',''') || ''')';
    EXECUTE IMMEDIATE 'ALTER NETWORK RULE CONTEXT_ORCH_DEMO.OPS.MERIDIAN_PERSONA_IPS SET COMMENT = ''Copy of ' || acct_policy || ' ALLOWED_IP_LIST for the EXEC persona user policy''';
    allowed := allowed || ',''CONTEXT_ORCH_DEMO.OPS.MERIDIAN_PERSONA_IPS''';
  END IF;
  IF (acct_rules NOT IN ('', '[]')) THEN
    SELECT :allowed || ',' || LISTAGG('''' || r.value:fullyQualifiedRuleName::STRING || '''', ',')
      INTO :allowed FROM TABLE(FLATTEN(PARSE_JSON(:acct_rules))) r;
  END IF;

  -- 5. A user-level policy on the EXEC persona only.
  CREATE NETWORK POLICY IF NOT EXISTS MERIDIAN_EXEC_PERSONA_POLICY
    ALLOWED_NETWORK_RULE_LIST = ('CONTEXT_ORCH_DEMO.OPS.MERIDIAN_SNOWFLAKE_EGRESS_IPS')
    COMMENT = 'CONTEXT_ORCH_EXEC_USER: the account policy''s allowed IPs plus Snowflake egress (App Runtime Compare)';
  EXECUTE IMMEDIATE 'ALTER NETWORK POLICY MERIDIAN_EXEC_PERSONA_POLICY SET ALLOWED_NETWORK_RULE_LIST = (' || allowed || ')';
  ALTER USER CONTEXT_ORCH_EXEC_USER SET NETWORK_POLICY = MERIDIAN_EXEC_PERSONA_POLICY;
  RETURN 'EAI and EXEC persona policy ready (egress ranges expire ' || LEFT(expires, 10) || '). SNOWFLAKE_PUBLIC_HOST = ' || host;
END;
$$;
