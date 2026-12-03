-- Agent access and MCP servers. Run after lab/deploy_agents.py (./demo.sh agents runs both):
-- CREATE OR REPLACE AGENT drops grants, so this file re-applies all of them.
--
-- One profile for everyone. The boundary is agent USAGE (which specialists a persona's run can
-- reach) plus the row access policy from setup.sql (which rows). USAGE on the profile is not USAGE
-- on a subagent: a persona without USAGE on a specialist still reaches the profile, and the run
-- skips that specialist with warning 399569 (orchestration.tool_not_accessible: accept).
--
--   persona                    profile  MI   GTM  Product 360  Partner 360  Journey
--   CONTEXT_ORCH_EXEC          yes      yes  yes  yes          yes          yes
--   CONTEXT_ORCH_CSM           yes      yes  -    yes          -            yes      (NA West rows)
--   CONTEXT_ORCH_PARTNER_MGR   yes      yes  -    -            yes          -
USE ROLE ACCOUNTADMIN;
USE WAREHOUSE CONTEXT_ORCH_WH;

GRANT USAGE ON AGENT CONTEXT_ORCH_DEMO.AGENTS.MERIDIAN_PROFILE TO ROLE CONTEXT_ORCH_EXEC;
GRANT USAGE ON AGENT CONTEXT_ORCH_DEMO.AGENTS.MERIDIAN_PROFILE TO ROLE CONTEXT_ORCH_CSM;
GRANT USAGE ON AGENT CONTEXT_ORCH_DEMO.AGENTS.MERIDIAN_PROFILE TO ROLE CONTEXT_ORCH_PARTNER_MGR;

GRANT USAGE ON AGENT CONTEXT_ORCH_DEMO.AGENTS.MERCHANT_INTELLIGENCE_AGENT TO ROLE CONTEXT_ORCH_EXEC;
GRANT USAGE ON AGENT CONTEXT_ORCH_DEMO.AGENTS.GTM_AGENT                   TO ROLE CONTEXT_ORCH_EXEC;
GRANT USAGE ON AGENT CONTEXT_ORCH_DEMO.AGENTS.PRODUCT_360_AGENT           TO ROLE CONTEXT_ORCH_EXEC;
GRANT USAGE ON AGENT CONTEXT_ORCH_DEMO.AGENTS.PARTNER_360_AGENT           TO ROLE CONTEXT_ORCH_EXEC;
GRANT USAGE ON AGENT CONTEXT_ORCH_DEMO.AGENTS.ACCOUNT_JOURNEY_AGENT       TO ROLE CONTEXT_ORCH_EXEC;

GRANT USAGE ON AGENT CONTEXT_ORCH_DEMO.AGENTS.MERCHANT_INTELLIGENCE_AGENT TO ROLE CONTEXT_ORCH_CSM;
GRANT USAGE ON AGENT CONTEXT_ORCH_DEMO.AGENTS.PRODUCT_360_AGENT           TO ROLE CONTEXT_ORCH_CSM;
GRANT USAGE ON AGENT CONTEXT_ORCH_DEMO.AGENTS.ACCOUNT_JOURNEY_AGENT       TO ROLE CONTEXT_ORCH_CSM;
REVOKE USAGE ON AGENT CONTEXT_ORCH_DEMO.AGENTS.GTM_AGENT                  FROM ROLE CONTEXT_ORCH_CSM;
REVOKE USAGE ON AGENT CONTEXT_ORCH_DEMO.AGENTS.PARTNER_360_AGENT          FROM ROLE CONTEXT_ORCH_CSM;

GRANT USAGE ON AGENT CONTEXT_ORCH_DEMO.AGENTS.MERCHANT_INTELLIGENCE_AGENT TO ROLE CONTEXT_ORCH_PARTNER_MGR;
GRANT USAGE ON AGENT CONTEXT_ORCH_DEMO.AGENTS.PARTNER_360_AGENT           TO ROLE CONTEXT_ORCH_PARTNER_MGR;
REVOKE USAGE ON AGENT CONTEXT_ORCH_DEMO.AGENTS.GTM_AGENT                  FROM ROLE CONTEXT_ORCH_PARTNER_MGR;
REVOKE USAGE ON AGENT CONTEXT_ORCH_DEMO.AGENTS.PRODUCT_360_AGENT          FROM ROLE CONTEXT_ORCH_PARTNER_MGR;
REVOKE USAGE ON AGENT CONTEXT_ORCH_DEMO.AGENTS.ACCOUNT_JOURNEY_AGENT      FROM ROLE CONTEXT_ORCH_PARTNER_MGR;

-- Evals run as the role that starts them and need every agent; the app reads console data only.
GRANT USAGE ON ALL AGENTS IN SCHEMA CONTEXT_ORCH_DEMO.AGENTS TO ROLE CONTEXT_ORCH_EVAL_ROLE;

-- Semantic views. setup.sql grants these once, but CREATE OR REPLACE SEMANTIC VIEW drops grants, and a
-- persona that can't read SV_MERCHANT_INTELLIGENCE gets no error: the agent silently answers from
-- another view or the base tables. Re-granted on every ./demo.sh agents.
EXECUTE IMMEDIATE $$
DECLARE r VARCHAR;
  c CURSOR FOR SELECT column1 FROM VALUES ('CONTEXT_ORCH_EXEC'), ('CONTEXT_ORCH_CSM'), ('CONTEXT_ORCH_PARTNER_MGR'),
    ('CONTEXT_ORCH_APP_ROLE'), ('CONTEXT_ORCH_EVAL_ROLE');
BEGIN
  FOR x IN c DO
    r := x.column1;
    EXECUTE IMMEDIATE 'GRANT SELECT ON ALL SEMANTIC VIEWS IN SCHEMA CONTEXT_ORCH_DEMO.SEMANTIC TO ROLE ' || r;
  END FOR;
  RETURN 'semantic views granted';
END;
$$;

-- ─────────────────────────────────────────────────────────────────────────────
-- MCP SERVERS: the two front doors external clients (Claude, Cursor, the SDK app) can use
-- ─────────────────────────────────────────────────────────────────────────────
-- MERIDIAN_DOMAIN_MCP is today's pattern: five agent tools, and the client's model (plus a routing
-- skill, lab/routing_skill/SKILL.md) picks one. MERIDIAN_PROFILE_MCP is the profile pattern: one
-- tool, Snowflake routes. Both expose agents only (no SQL tool), so clients cannot bypass the
-- semantic views. CREATE OR REPLACE drops grants; they are re-applied below.
USE ROLE SYSADMIN;
CREATE OR REPLACE MCP SERVER CONTEXT_ORCH_DEMO.AGENTS.MERIDIAN_DOMAIN_MCP FROM SPECIFICATION $$
tools:
  - name: ask_merchant_intelligence
    title: "Merchant Intelligence"
    description: "Merchants, certified net GMV, settled transactions, platform revenue, products run, certified active merchants and logo churn. Pass one self-contained question with its time window."
    type: "CORTEX_AGENT_RUN"
    identifier: "CONTEXT_ORCH_DEMO.AGENTS.MERCHANT_INTELLIGENCE_AGENT"
  - name: ask_gtm
    title: "GTM"
    description: "Opportunities, open pipeline, bookings (Closed Won amount), win rate, campaigns and touchpoints."
    type: "CORTEX_AGENT_RUN"
    identifier: "CONTEXT_ORCH_DEMO.AGENTS.GTM_AGENT"
  - name: ask_product_360
    title: "Product 360"
    description: "Feature usage and adoption by merchant and month."
    type: "CORTEX_AGENT_RUN"
    identifier: "CONTEXT_ORCH_DEMO.AGENTS.PRODUCT_360_AGENT"
  - name: ask_partner_360
    title: "Partner 360"
    description: "Partners, referrals, partner-sourced deals (an Accepted referral) and partner apps installed."
    type: "CORTEX_AGENT_RUN"
    identifier: "CONTEXT_ORCH_DEMO.AGENTS.PARTNER_360_AGENT"
  - name: ask_account_journey
    title: "Account Journey"
    description: "Certified cross-domain metrics per merchant and month: health score, journey stage, at-risk merchants with open pipeline, multi-product merchants. Only for questions that span domains."
    type: "CORTEX_AGENT_RUN"
    identifier: "CONTEXT_ORCH_DEMO.AGENTS.ACCOUNT_JOURNEY_AGENT"
$$;

CREATE OR REPLACE MCP SERVER CONTEXT_ORCH_DEMO.AGENTS.MERIDIAN_PROFILE_MCP FROM SPECIFICATION $$
tools:
  - name: ask_meridian
    title: "Meridian Assist"
    description: "Answers any question about Meridian merchants, GMV, active and churned merchants, pipeline and bookings, product adoption, partners and partner-sourced deals, and merchant health. Routes to the right specialist and combines answers. Pass the user's question as the message."
    type: "CORTEX_AGENT_RUN"
    identifier: "CONTEXT_ORCH_DEMO.AGENTS.MERIDIAN_PROFILE"
$$;

USE ROLE ACCOUNTADMIN;
GRANT USAGE ON MCP SERVER CONTEXT_ORCH_DEMO.AGENTS.MERIDIAN_DOMAIN_MCP  TO ROLE CONTEXT_ORCH_EXEC;
GRANT USAGE ON MCP SERVER CONTEXT_ORCH_DEMO.AGENTS.MERIDIAN_PROFILE_MCP TO ROLE CONTEXT_ORCH_EXEC;
GRANT USAGE ON MCP SERVER CONTEXT_ORCH_DEMO.AGENTS.MERIDIAN_PROFILE_MCP TO ROLE CONTEXT_ORCH_CSM;
GRANT USAGE ON MCP SERVER CONTEXT_ORCH_DEMO.AGENTS.MERIDIAN_PROFILE_MCP TO ROLE CONTEXT_ORCH_PARTNER_MGR;
GRANT USAGE ON MCP SERVER CONTEXT_ORCH_DEMO.AGENTS.MERIDIAN_DOMAIN_MCP  TO ROLE CONTEXT_ORCH_EVAL_ROLE;
GRANT USAGE ON MCP SERVER CONTEXT_ORCH_DEMO.AGENTS.MERIDIAN_PROFILE_MCP TO ROLE CONTEXT_ORCH_EVAL_ROLE;

-- OAuth client so Claude (claude.ai custom connector) can sign users in to the MCP servers.
-- MCP endpoint: https://<account>.snowflakecomputing.com/api/v2/databases/CONTEXT_ORCH_DEMO/schemas/AGENTS/mcp-servers/MERIDIAN_PROFILE_MCP
-- Client id and secret: SELECT SYSTEM$SHOW_OAUTH_CLIENT_SECRETS('CONTEXT_ORCH_MCP_OAUTH');
CREATE SECURITY INTEGRATION IF NOT EXISTS CONTEXT_ORCH_MCP_OAUTH
  TYPE = OAUTH OAUTH_CLIENT = CUSTOM ENABLED = TRUE OAUTH_CLIENT_TYPE = 'CONFIDENTIAL'
  OAUTH_REDIRECT_URI = 'https://claude.ai/api/mcp/auth_callback'
  COMMENT = 'OAuth client for the Meridian MCP servers (Claude custom connector)';
USE ROLE SYSADMIN;

-- Cortex Sense context (V3_SENSE, V4_INSTRUCTIONS). Agents run as the caller, so every querying role
-- needs USAGE on the context and on its schema (SENSE is created by the context build, after setup.sql
-- granted USAGE ON ALL SCHEMAS); without the schema grant the context "does not exist or is not
-- visible". It grants no data access of its own. Skipped when the context has not been built
-- (lab/sense/README.md).
EXECUTE IMMEDIATE $$
DECLARE r VARCHAR;
  c CURSOR FOR SELECT column1 FROM VALUES ('CONTEXT_ORCH_EXEC'), ('CONTEXT_ORCH_CSM'), ('CONTEXT_ORCH_PARTNER_MGR'),
    ('CONTEXT_ORCH_APP_ROLE'), ('CONTEXT_ORCH_EVAL_ROLE');
BEGIN
  FOR x IN c DO
    r := x.column1;
    EXECUTE IMMEDIATE 'GRANT USAGE ON SCHEMA CONTEXT_ORCH_DEMO.SENSE TO ROLE ' || r;
    EXECUTE IMMEDIATE 'GRANT USAGE ON CORTEX SENSE CONTEXT_ORCH_DEMO.SENSE.MERIDIAN TO ROLE ' || r;
  END FOR;
  RETURN 'cortex sense context granted';
EXCEPTION
  WHEN OTHER THEN RETURN 'cortex sense context not built; skipped';
END;
$$;

-- Business Ontology domain (V2_ONTOLOGY, V3_SENSE, V4_INSTRUCTIONS). Agents run as the caller, and a
-- role without a privilege on the domain gets "Term not found" from SYSTEM$GET_ONTOLOGY_TERM and no
-- ontology search hits, so the agent silently falls back to catalog search. READ is read-only.
-- Skipped when the domain has not been built (lab/ontology.py).
EXECUTE IMMEDIATE $$
DECLARE r VARCHAR;
  c CURSOR FOR SELECT column1 FROM VALUES ('CONTEXT_ORCH_EXEC'), ('CONTEXT_ORCH_CSM'), ('CONTEXT_ORCH_PARTNER_MGR'),
    ('CONTEXT_ORCH_APP_ROLE'), ('CONTEXT_ORCH_EVAL_ROLE');
BEGIN
  FOR x IN c DO
    r := x.column1;
    EXECUTE IMMEDIATE 'GRANT READ ON ONTOLOGY DOMAIN "Meridian Metrics" TO ROLE ' || r;
  END FOR;
  RETURN 'ontology domain granted';
EXCEPTION
  WHEN OTHER THEN RETURN 'ontology domain not built; skipped';
END;
$$;

SHOW GRANTS ON AGENT CONTEXT_ORCH_DEMO.AGENTS.MERIDIAN_PROFILE;
