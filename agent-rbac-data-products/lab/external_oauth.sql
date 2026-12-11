-- =============================================================================
-- One Agent, Every Department: External OAuth for the external assistant app
-- =============================================================================
-- OPTIONAL and NOT run by ./demo.sh. Use it when the external assistant app
-- signs people in with Microsoft Entra ID and should call the agent as each
-- person (token passthrough). Snowflake validates the Entra token, maps its
-- upn claim to the user's LOGIN_NAME (set in lab/bootstrap.sql) and runs the
-- agent as that user, so every grant and policy in this lab applies unchanged.
--
-- Replace <entra_tenant_id> (twice) and <snowflake_application_id_uri> with
-- values from your Entra ID app registration. Snowflake rejects the statement
-- while the keys URL still holds the placeholder. The last query must return
-- no rows. Account-level change: run as ACCOUNTADMIN with your admin's consent.
--
-- EXTERNAL_OAUTH_ANY_ROLE_MODE stays DISABLE: the role comes from the token's
-- scope (session:role:<ROLE>), and the session cannot switch to another role.
-- The relay sends the token unchanged with
--   Authorization: Bearer <user token>
--   X-Snowflake-Authorization-Token-Type: OAUTH
-- to POST /api/v2/databases/BASINVIEW_AI/schemas/AGENTS/agents/FIELD_OPS_ASSISTANT:run
-- or to the MCP server  /api/v2/databases/BASINVIEW_AI/schemas/AGENTS/mcp-servers/FIELD_OPS_MCP
-- =============================================================================

USE ROLE ACCOUNTADMIN;

CREATE OR REPLACE SECURITY INTEGRATION BASINVIEW_ENTRA_OAUTH
  TYPE = EXTERNAL_OAUTH
  ENABLED = TRUE
  EXTERNAL_OAUTH_TYPE = AZURE
  EXTERNAL_OAUTH_ISSUER = 'https://sts.windows.net/<entra_tenant_id>/'
  EXTERNAL_OAUTH_JWS_KEYS_URL = 'https://login.microsoftonline.com/<entra_tenant_id>/discovery/v2.0/keys'
  EXTERNAL_OAUTH_AUDIENCE_LIST = ('<snowflake_application_id_uri>')
  EXTERNAL_OAUTH_TOKEN_USER_MAPPING_CLAIM = 'upn'
  EXTERNAL_OAUTH_SNOWFLAKE_USER_MAPPING_ATTRIBUTE = 'login_name'
  COMMENT = 'Entra ID tokens from the external assistant app, mapped to Basinview users by UPN.';

DESCRIBE SECURITY INTEGRATION BASINVIEW_ENTRA_OAUTH;

-- Expect no rows. A row is a placeholder you missed.
SELECT "property", "property_value" AS placeholder_still_set
FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()))
WHERE CONTAINS("property_value", '<');
