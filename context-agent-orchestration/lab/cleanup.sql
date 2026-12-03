-- Teardown for the Meridian lab. ./demo.sh teardown runs lab/ontology.py --drop first (ontology
-- terms are account-wide and not inside the database), then this file.
-- Order: account-level objects DROP DATABASE does not cascade to, then the database.
USE ROLE ACCOUNTADMIN;

-- CoWork: ./demo.sh teardown detaches the profile first (./demo.sh cowork --detach). By hand:
-- ALTER SNOWFLAKE INTELLIGENCE SNOWFLAKE_INTELLIGENCE_OBJECT_DEFAULT DROP AGENT CONTEXT_ORCH_DEMO.AGENTS.MERIDIAN_PROFILE;

-- Account-level objects
DROP SECURITY INTEGRATION IF EXISTS CONTEXT_ORCH_MCP_OAUTH;
DROP SECURITY INTEGRATION IF EXISTS CONTEXT_ORCH_TOOLS_OAUTH;
-- Optional Tools segment (lab/tools_setup.sql): also remove the Meridian Assist and Glean servers in
-- Snowsight (AI & ML > AI Gateway > MCP & Tools); Tools servers are not SQL objects. The
-- SNOWFLAKE$OPS.MCP$USER grant to SYSADMIN is left in place because other demos may rely on it:
--   REVOKE DATABASE ROLE SNOWFLAKE$OPS.MCP$USER FROM ROLE SYSADMIN;
DROP USER IF EXISTS CONTEXT_ORCH_EXEC_USER;
DROP USER IF EXISTS CONTEXT_ORCH_CSM_USER;
DROP USER IF EXISTS CONTEXT_ORCH_PARTNER_MGR_USER;
-- Compare on App Runtime (lab/app_compare_access.sql). The policy goes after its user; the
-- network rules and the secret go with the database.
DROP NETWORK POLICY IF EXISTS MERIDIAN_EXEC_PERSONA_POLICY;
DROP INTEGRATION IF EXISTS MERIDIAN_SNOWFLAKE_API_EAI;

-- Database: agents, profile, MCP servers, semantic views, search service, dynamic tables, policies,
-- stages, eval datasets and runs.
DROP DATABASE IF EXISTS CONTEXT_ORCH_DEMO;
DROP WAREHOUSE IF EXISTS CONTEXT_ORCH_WH;

DROP ROLE IF EXISTS CONTEXT_ORCH_EXEC;
DROP ROLE IF EXISTS CONTEXT_ORCH_CSM;
DROP ROLE IF EXISTS CONTEXT_ORCH_PARTNER_MGR;
DROP ROLE IF EXISTS CONTEXT_ORCH_APP_ROLE;
DROP ROLE IF EXISTS CONTEXT_ORCH_HISTORY_ROLE;
DROP ROLE IF EXISTS CONTEXT_ORCH_EVAL_ROLE;

-- Left in place on purpose: account grants to SYSADMIN (EXECUTE TASK, CREATE ONTOLOGY DOMAIN).
-- ./demo.sh teardown then revokes your own PAT (context_orch) and deletes the PAT files. By hand:
--   ALTER USER <you> REMOVE PROGRAMMATIC ACCESS TOKEN context_orch;
SHOW DATABASES LIKE 'CONTEXT_ORCH%';
