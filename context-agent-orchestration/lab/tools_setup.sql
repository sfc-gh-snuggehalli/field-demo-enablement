-- =============================================================================
-- Optional: Tools (AI & ML > AI Gateway > MCP & Tools) with Glean and Meridian Assist
-- =============================================================================
-- Tools gives AI clients (CoCo Desktop, Claude, Cursor) one governed list of MCP servers. Here it
-- carries two: Meridian Assist (this account's MERIDIAN_PROFILE_MCP, so the client still gets one
-- front door to the governed data) and Glean (enterprise documents). A client can then answer
-- "what did we decide about at-risk merchants, and how many are there?" from both, with every
-- tool call recorded by the gateway.
--
-- Tools is administered in Snowsight by ACCOUNTADMIN and its servers are not SQL objects. Do the UI
-- steps in the README ("Optional: Tools with Glean") first: enabling Tools creates the SNOWFLAKE$OPS
-- database used in step 3 below. Run this file by hand; ./demo.sh does not run it.
--
-- Snowflake server entry values (Tools > Snowflake):
--   host     <org-account>.snowflakecomputing.com   (hyphens, not underscores)
--   database CONTEXT_ORCH_DEMO
--   schema   AGENTS
--   name     MERIDIAN_PROFILE_MCP
--   client id / secret: from step 2 below
-- =============================================================================

USE ROLE ACCOUNTADMIN;

-- 1. OAuth client for the Snowflake server entry. Its redirect URI is the Tools callback.
CREATE SECURITY INTEGRATION IF NOT EXISTS CONTEXT_ORCH_TOOLS_OAUTH
  TYPE = OAUTH
  OAUTH_CLIENT = CUSTOM
  ENABLED = TRUE
  OAUTH_CLIENT_TYPE = 'CONFIDENTIAL'
  OAUTH_REDIRECT_URI = 'https://identity.snowflake.com/oauth2/callback'
  OAUTH_ISSUE_REFRESH_TOKENS = TRUE
  COMMENT = 'OAuth client for the Meridian Assist server entry (MERIDIAN_PROFILE_MCP) in AI Gateway Tools';

-- 2. Copy both values into the Snowflake server's configuration in Tools. Treat the secret like a password.
SELECT PARSE_JSON(SYSTEM$SHOW_OAUTH_CLIENT_SECRETS('CONTEXT_ORCH_TOOLS_OAUTH')):OAUTH_CLIENT_ID::STRING     AS OAUTH_CLIENT_ID,
       PARSE_JSON(SYSTEM$SHOW_OAUTH_CLIENT_SECRETS('CONTEXT_ORCH_TOOLS_OAUTH')):OAUTH_CLIENT_SECRET::STRING AS OAUTH_CLIENT_SECRET;

-- 3. Discovery in CoCo Desktop and the CLI: grant the Tools user database role to every account role
--    that should see the enabled servers. The MCP session runs as the user's DEFAULT_ROLE and needs a
--    DEFAULT_WAREHOUSE; that role also needs USAGE on MERIDIAN_PROFILE_MCP (SYSADMIN owns it).
--      ALTER USER <you> SET DEFAULT_ROLE = SYSADMIN DEFAULT_WAREHOUSE = CONTEXT_ORCH_WH;
GRANT DATABASE ROLE SNOWFLAKE$OPS.MCP$USER TO ROLE SYSADMIN;

-- 4. After one prompt in CoCo Desktop that uses both servers, the gateway's record of each tool call:
USE ROLE SYSADMIN;
SELECT TIMESTAMP,
       SCOPE:"name"::STRING                         AS SCOPE_NAME,
       RECORD:"name"::STRING                        AS SPAN_NAME,
       RESOURCE_ATTRIBUTES:"snow.user.name"::STRING AS USER_NAME,
       RECORD_ATTRIBUTES                            AS ATTRS
FROM TABLE(AGENT_TRACE_TABLE('SNOWFLAKE'))
WHERE TIMESTAMP > DATEADD('hour', -1, CURRENT_TIMESTAMP())
ORDER BY TIMESTAMP DESC
LIMIT 50;
