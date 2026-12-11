-- =============================================================================
-- One Agent, Every Department: account-level bootstrap
-- =============================================================================
-- Creates what lives outside any database: roles and their hierarchy, the
-- warehouse, the persona users and the layered databases (handed to their
-- owner roles). Each block runs as the narrowest system role that can do it:
--   USERADMIN      creates users and roles
--   SECURITYADMIN  builds the role hierarchy and grants roles to users
--   SYSADMIN       creates the warehouse and databases, then hands ownership
--                  to the owner roles below it
--   ACCOUNTADMIN   only for account-level privileges (policy APPLY, Cortex
--                  database roles)
--
-- Your connection's user must be able to assume these roles. Re-runnable.
-- Run lab/setup.sql afterwards (it runs as the owner roles).
-- =============================================================================

-- ─────────────────────────────────────────────────────────────────────────────
-- 1. ROLES (USERADMIN)
-- ─────────────────────────────────────────────────────────────────────────────
-- Owner roles own objects; nobody signs in with them.
-- Functional roles are what people get; they own nothing.
USE ROLE USERADMIN;

CREATE ROLE IF NOT EXISTS BASINVIEW_PLATFORM_ADMIN   COMMENT = 'Owns the governed core, the certified layer and every data protection policy.';
CREATE ROLE IF NOT EXISTS BASINVIEW_DP_FINANCE_OWNER COMMENT = 'Owns the Finance data product (views and semantic view).';
CREATE ROLE IF NOT EXISTS BASINVIEW_DP_OPS_OWNER     COMMENT = 'Owns the Operations data product (views and semantic view).';
CREATE ROLE IF NOT EXISTS BASINVIEW_AI_ADMIN         COMMENT = 'Owns the agents and the MCP server. Holds no data access.';

CREATE ROLE IF NOT EXISTS BASINVIEW_EMPLOYEE         COMMENT = 'Base functional role: certified data, the agent, the warehouse.';
CREATE ROLE IF NOT EXISTS BASINVIEW_FINANCE_ANALYST  COMMENT = 'Finance department analysts.';
CREATE ROLE IF NOT EXISTS BASINVIEW_OPS_ENGINEER_NORTH COMMENT = 'Operations engineers, North Basin.';
CREATE ROLE IF NOT EXISTS BASINVIEW_OPS_ENGINEER_SOUTH COMMENT = 'Operations engineers, South Basin.';
CREATE ROLE IF NOT EXISTS BASINVIEW_CORE_ANALYST     COMMENT = 'Platform analysts with read access to the governed core. Not an agent role.';
CREATE ROLE IF NOT EXISTS BASINVIEW_CONTRACTOR       COMMENT = 'External contractors: certified reference data only.';
CREATE ROLE IF NOT EXISTS BASINVIEW_APP_SERVICE      COMMENT = 'Shared service account role for an external app. Shown as the pattern to avoid.';

-- ─────────────────────────────────────────────────────────────────────────────
-- 2. ROLE HIERARCHY (SECURITYADMIN)
-- ─────────────────────────────────────────────────────────────────────────────
USE ROLE SECURITYADMIN;

-- Every custom role rolls up to SYSADMIN, so the platform team can manage it.
GRANT ROLE BASINVIEW_PLATFORM_ADMIN   TO ROLE SYSADMIN;
GRANT ROLE BASINVIEW_DP_FINANCE_OWNER TO ROLE SYSADMIN;
GRANT ROLE BASINVIEW_DP_OPS_OWNER     TO ROLE SYSADMIN;
GRANT ROLE BASINVIEW_AI_ADMIN         TO ROLE SYSADMIN;
GRANT ROLE BASINVIEW_FINANCE_ANALYST  TO ROLE SYSADMIN;
GRANT ROLE BASINVIEW_OPS_ENGINEER_NORTH TO ROLE SYSADMIN;
GRANT ROLE BASINVIEW_OPS_ENGINEER_SOUTH TO ROLE SYSADMIN;
GRANT ROLE BASINVIEW_CORE_ANALYST     TO ROLE SYSADMIN;
GRANT ROLE BASINVIEW_CONTRACTOR       TO ROLE SYSADMIN;
GRANT ROLE BASINVIEW_APP_SERVICE      TO ROLE SYSADMIN;

-- Department roles inherit the base employee role.
GRANT ROLE BASINVIEW_EMPLOYEE TO ROLE BASINVIEW_FINANCE_ANALYST;
GRANT ROLE BASINVIEW_EMPLOYEE TO ROLE BASINVIEW_OPS_ENGINEER_NORTH;
GRANT ROLE BASINVIEW_EMPLOYEE TO ROLE BASINVIEW_OPS_ENGINEER_SOUTH;
-- A shared app account ends up holding every department it serves. That is
-- the pattern to avoid: one user's question runs with everyone's access.
GRANT ROLE BASINVIEW_FINANCE_ANALYST    TO ROLE BASINVIEW_APP_SERVICE;
GRANT ROLE BASINVIEW_OPS_ENGINEER_NORTH TO ROLE BASINVIEW_APP_SERVICE;
GRANT ROLE BASINVIEW_OPS_ENGINEER_SOUTH TO ROLE BASINVIEW_APP_SERVICE;

-- ─────────────────────────────────────────────────────────────────────────────
-- 3. ACCOUNT-LEVEL PRIVILEGES (ACCOUNTADMIN)
-- ─────────────────────────────────────────────────────────────────────────────
USE ROLE ACCOUNTADMIN;

-- The platform admin is the governance admin: it sets policies and tags.
GRANT APPLY ROW ACCESS POLICY ON ACCOUNT TO ROLE BASINVIEW_PLATFORM_ADMIN;
GRANT APPLY MASKING POLICY    ON ACCOUNT TO ROLE BASINVIEW_PLATFORM_ADMIN;
GRANT APPLY TAG               ON ACCOUNT TO ROLE BASINVIEW_PLATFORM_ADMIN;

-- Agents and Cortex Analyst, granted to the roles that should call them.
-- (CORTEX_AGENT_USER does not include Cortex Analyst; CORTEX_ANALYST_USER does.)
GRANT DATABASE ROLE SNOWFLAKE.CORTEX_AGENT_USER   TO ROLE BASINVIEW_EMPLOYEE;
GRANT DATABASE ROLE SNOWFLAKE.CORTEX_ANALYST_USER TO ROLE BASINVIEW_EMPLOYEE;
GRANT DATABASE ROLE SNOWFLAKE.CORTEX_AGENT_USER   TO ROLE BASINVIEW_CORE_ANALYST;
GRANT DATABASE ROLE SNOWFLAKE.CORTEX_ANALYST_USER TO ROLE BASINVIEW_CORE_ANALYST;
GRANT DATABASE ROLE SNOWFLAKE.CORTEX_AGENT_USER   TO ROLE BASINVIEW_AI_ADMIN;
GRANT DATABASE ROLE SNOWFLAKE.CORTEX_ANALYST_USER TO ROLE BASINVIEW_AI_ADMIN;

-- ─────────────────────────────────────────────────────────────────────────────
-- 4. WAREHOUSE AND DATABASES (SYSADMIN, then ownership to owner roles)
-- ─────────────────────────────────────────────────────────────────────────────
USE ROLE SYSADMIN;

CREATE WAREHOUSE IF NOT EXISTS BASINVIEW_WH
  WAREHOUSE_SIZE = 'XSMALL' AUTO_SUSPEND = 60 AUTO_RESUME = TRUE INITIALLY_SUSPENDED = TRUE
  COMMENT = 'Basinview agent and lab warehouse.';
GRANT OWNERSHIP ON WAREHOUSE BASINVIEW_WH TO ROLE BASINVIEW_PLATFORM_ADMIN COPY CURRENT GRANTS;

-- One database per layer.
CREATE DATABASE IF NOT EXISTS BASINVIEW_CORE          COMMENT = 'Governed core: conformed tables with row access and masking. No end-user grants.';
CREATE DATABASE IF NOT EXISTS BASINVIEW_CERTIFIED     COMMENT = 'Certified shared reference data for every employee.';
CREATE DATABASE IF NOT EXISTS BASINVIEW_DP_FINANCE    COMMENT = 'Finance data product: secure views over the core plus a semantic view.';
CREATE DATABASE IF NOT EXISTS BASINVIEW_DP_OPERATIONS COMMENT = 'Operations data product: secure views over the core plus a semantic view.';
CREATE DATABASE IF NOT EXISTS BASINVIEW_AI            COMMENT = 'AI surface: agents and the managed MCP server.';

GRANT OWNERSHIP ON DATABASE BASINVIEW_CORE          TO ROLE BASINVIEW_PLATFORM_ADMIN   COPY CURRENT GRANTS;
GRANT OWNERSHIP ON DATABASE BASINVIEW_CERTIFIED     TO ROLE BASINVIEW_PLATFORM_ADMIN   COPY CURRENT GRANTS;
GRANT OWNERSHIP ON DATABASE BASINVIEW_DP_FINANCE    TO ROLE BASINVIEW_DP_FINANCE_OWNER COPY CURRENT GRANTS;
GRANT OWNERSHIP ON DATABASE BASINVIEW_DP_OPERATIONS TO ROLE BASINVIEW_DP_OPS_OWNER     COPY CURRENT GRANTS;
GRANT OWNERSHIP ON DATABASE BASINVIEW_AI            TO ROLE BASINVIEW_AI_ADMIN         COPY CURRENT GRANTS;

-- Warehouse use for every role that runs queries.
USE ROLE BASINVIEW_PLATFORM_ADMIN;
GRANT USAGE ON WAREHOUSE BASINVIEW_WH TO ROLE BASINVIEW_EMPLOYEE;
GRANT USAGE ON WAREHOUSE BASINVIEW_WH TO ROLE BASINVIEW_CORE_ANALYST;
GRANT USAGE ON WAREHOUSE BASINVIEW_WH TO ROLE BASINVIEW_CONTRACTOR;
GRANT USAGE ON WAREHOUSE BASINVIEW_WH TO ROLE BASINVIEW_DP_FINANCE_OWNER;
GRANT USAGE ON WAREHOUSE BASINVIEW_WH TO ROLE BASINVIEW_DP_OPS_OWNER;
GRANT USAGE ON WAREHOUSE BASINVIEW_WH TO ROLE BASINVIEW_AI_ADMIN;

-- ─────────────────────────────────────────────────────────────────────────────
-- 5. PERSONA USERS (USERADMIN creates, SECURITYADMIN grants roles)
-- ─────────────────────────────────────────────────────────────────────────────
-- People are TYPE = PERSON with an IdP-style LOGIN_NAME, no password, and
-- DEFAULT_SECONDARY_ROLES = () so an agent runs with the selected role only.
-- In production an External OAuth integration maps the IdP's upn claim to
-- LOGIN_NAME; the lab signs them in with key-pair JWTs (same request shape).
USE ROLE USERADMIN;

CREATE USER IF NOT EXISTS BASINVIEW_FIONA TYPE = PERSON COMMENT = 'Fiona, Finance analyst.';
CREATE USER IF NOT EXISTS BASINVIEW_OMAR  TYPE = PERSON COMMENT = 'Omar, Operations engineer, North Basin.';
CREATE USER IF NOT EXISTS BASINVIEW_SOFIA TYPE = PERSON COMMENT = 'Sofia, Operations engineer, South Basin.';
CREATE USER IF NOT EXISTS BASINVIEW_DANA  TYPE = PERSON COMMENT = 'Dana, Operations engineer North who also holds the core analyst role.';
CREATE USER IF NOT EXISTS BASINVIEW_CASEY TYPE = PERSON COMMENT = 'Casey, external contractor.';
CREATE USER IF NOT EXISTS BASINVIEW_APP_SVC TYPE = SERVICE COMMENT = 'Shared service account for an external app. Shown as the pattern to avoid.';

ALTER USER BASINVIEW_FIONA SET LOGIN_NAME = 'fiona.finance@basinview.example' DEFAULT_ROLE = BASINVIEW_FINANCE_ANALYST   DEFAULT_WAREHOUSE = BASINVIEW_WH DEFAULT_SECONDARY_ROLES = ();
ALTER USER BASINVIEW_OMAR  SET LOGIN_NAME = 'omar.ops@basinview.example'      DEFAULT_ROLE = BASINVIEW_OPS_ENGINEER_NORTH DEFAULT_WAREHOUSE = BASINVIEW_WH DEFAULT_SECONDARY_ROLES = ();
ALTER USER BASINVIEW_SOFIA SET LOGIN_NAME = 'sofia.ops@basinview.example'     DEFAULT_ROLE = BASINVIEW_OPS_ENGINEER_SOUTH DEFAULT_WAREHOUSE = BASINVIEW_WH DEFAULT_SECONDARY_ROLES = ();
ALTER USER BASINVIEW_DANA  SET LOGIN_NAME = 'dana.ops@basinview.example'      DEFAULT_ROLE = BASINVIEW_OPS_ENGINEER_NORTH DEFAULT_WAREHOUSE = BASINVIEW_WH DEFAULT_SECONDARY_ROLES = ();
ALTER USER BASINVIEW_CASEY SET LOGIN_NAME = 'casey.contractor@basinview.example' DEFAULT_ROLE = BASINVIEW_CONTRACTOR     DEFAULT_WAREHOUSE = BASINVIEW_WH DEFAULT_SECONDARY_ROLES = ();
ALTER USER BASINVIEW_APP_SVC SET DEFAULT_ROLE = BASINVIEW_APP_SERVICE DEFAULT_WAREHOUSE = BASINVIEW_WH DEFAULT_SECONDARY_ROLES = ();

USE ROLE SECURITYADMIN;
GRANT ROLE BASINVIEW_FINANCE_ANALYST    TO USER BASINVIEW_FIONA;
GRANT ROLE BASINVIEW_OPS_ENGINEER_NORTH TO USER BASINVIEW_OMAR;
GRANT ROLE BASINVIEW_OPS_ENGINEER_SOUTH TO USER BASINVIEW_SOFIA;
GRANT ROLE BASINVIEW_OPS_ENGINEER_NORTH TO USER BASINVIEW_DANA;
GRANT ROLE BASINVIEW_CORE_ANALYST       TO USER BASINVIEW_DANA;
GRANT ROLE BASINVIEW_CONTRACTOR         TO USER BASINVIEW_CASEY;
GRANT ROLE BASINVIEW_APP_SERVICE        TO USER BASINVIEW_APP_SVC;

-- Bootstrap complete. Next: lab/setup.sql
