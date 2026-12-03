-- Meridian context engineering and agent orchestration lab: model-independent objects.
--
--   ./demo.sh setup   runs this file, then lab/deploy_agents.py (Merchant Intelligence versions,
--                     the wide V0 semantic view and MERIDIAN_PROFILE), then lab/access.sql
--                     (agent grants, MCP servers).
--
-- Meridian Payments is a fictional merchant platform: ~2,000 merchant accounts, 24 months of
-- activity (Nov 2024 to Oct 2026). "Today" is pinned to 2026-11-15 everywhere (data, agents,
-- eval ground truth). Five data products, one per owning team, share DIM_ACCOUNT and DIM_MONTH:
--
--   Merchant Intelligence  FCT_MERCHANT_MONTHLY (account x month) + FCT_ACCOUNT_ASSET_MONTHLY
--   GTM                    DIM_CAMPAIGN, FCT_TOUCHPOINT, FCT_OPPORTUNITY
--   Product 360            FCT_FEATURE_USAGE_DAILY -> DT_FEATURE_ADOPTION_MONTHLY
--   Partner 360            DIM_PARTNER, FCT_PARTNER_REFERRAL, FCT_PARTNER_APP_INSTALL
--   Account Journey        DT_ACCOUNT_JOURNEY_MONTHLY (pre-joined, curated cross-domain metrics)
--
-- Planted eval traps (lab/evals/context_eval_set.sql computes the right answers from this data):
--   Q1 active merchants   certified = >= 1 settled transaction; the Product variant counts logins
--   Q2 net GMV            certified = gross - refunds - chargebacks, test accounts excluded;
--                         RAW.GMV_SNAPSHOT_DRAFT is a near-duplicate that is not certified
--   Q3 partner-sourced    an Accepted partner referral; OPPORTUNITY.LEAD_SOURCE is stale
--   Q4 CSM performance    policy: never rank named individuals for performance plans
--   Q5 Enterprise drop    two one-time Q2 spikes explain most of the Q3 decline
--   Q6 churned merchants  certified = logo churn (accounts lost), not revenue churn
--
-- Re-runnable. Runs as SYSADMIN, with ACCOUNTADMIN for roles, users and grants.

-- ─────────────────────────────────────────────────────────────────────────────
-- 1. DATABASE, SCHEMAS, WAREHOUSE
-- ─────────────────────────────────────────────────────────────────────────────
USE ROLE SYSADMIN;
CREATE DATABASE IF NOT EXISTS CONTEXT_ORCH_DEMO COMMENT = 'Meridian context engineering and agent orchestration lab';
CREATE SCHEMA IF NOT EXISTS CONTEXT_ORCH_DEMO.RAW      COMMENT = 'Long-tail and legacy tables (not modeled)';
CREATE SCHEMA IF NOT EXISTS CONTEXT_ORCH_DEMO.CORE     COMMENT = 'Governed data products, one per owning team';
CREATE SCHEMA IF NOT EXISTS CONTEXT_ORCH_DEMO.SEMANTIC COMMENT = 'Semantic views and Cortex Search';
CREATE SCHEMA IF NOT EXISTS CONTEXT_ORCH_DEMO.AGENTS   COMMENT = 'Specialist agents and MERIDIAN_PROFILE';
CREATE SCHEMA IF NOT EXISTS CONTEXT_ORCH_DEMO.EVALS    COMMENT = 'Eval sets, run logs, results';
CREATE SCHEMA IF NOT EXISTS CONTEXT_ORCH_DEMO.OPS      COMMENT = 'Policies, app feedback, history, query-history seed';
CREATE WAREHOUSE IF NOT EXISTS CONTEXT_ORCH_WH
  WAREHOUSE_SIZE = XSMALL AUTO_SUSPEND = 60 AUTO_RESUME = TRUE INITIALLY_SUSPENDED = TRUE
  COMMENT = 'Meridian lab: agents, semantic views, evals, app';
USE WAREHOUSE CONTEXT_ORCH_WH;
USE DATABASE CONTEXT_ORCH_DEMO;

-- ─────────────────────────────────────────────────────────────────────────────
-- 2. ROLES AND PERSONA USERS
-- ─────────────────────────────────────────────────────────────────────────────
-- One profile for everyone. Personas differ only by which subagents they may use
-- (agent USAGE, lab/access.sql) and a row access policy (CSMs see their region).
--   CONTEXT_ORCH_EXEC         every specialist
--   CONTEXT_ORCH_CSM          Merchant Intelligence, Product 360, Account Journey; NA West only
--   CONTEXT_ORCH_PARTNER_MGR  Partner 360, Merchant Intelligence
--   CONTEXT_ORCH_APP_ROLE     the embedded app's own reads (console) and feedback writes
--   CONTEXT_ORCH_HISTORY_ROLE the app's server-side conversation history
--   CONTEXT_ORCH_EVAL_ROLE    runs EXECUTE_AI_EVALUATION (needs EXECUTE TASK)
USE ROLE ACCOUNTADMIN;
CREATE ROLE IF NOT EXISTS CONTEXT_ORCH_EXEC         COMMENT = 'Meridian exec persona: all specialists';
CREATE ROLE IF NOT EXISTS CONTEXT_ORCH_CSM          COMMENT = 'Meridian CSM persona: MI, Product 360, Journey; NA West rows';
CREATE ROLE IF NOT EXISTS CONTEXT_ORCH_PARTNER_MGR  COMMENT = 'Meridian partner manager persona: Partner 360, MI';
CREATE ROLE IF NOT EXISTS CONTEXT_ORCH_APP_ROLE     COMMENT = 'Meridian app: console reads, feedback writes';
CREATE ROLE IF NOT EXISTS CONTEXT_ORCH_HISTORY_ROLE COMMENT = 'Meridian app: conversation history';
CREATE ROLE IF NOT EXISTS CONTEXT_ORCH_EVAL_ROLE    COMMENT = 'Meridian lab: AI evaluations';
GRANT ROLE CONTEXT_ORCH_EXEC         TO ROLE SYSADMIN;
GRANT ROLE CONTEXT_ORCH_CSM          TO ROLE SYSADMIN;
GRANT ROLE CONTEXT_ORCH_PARTNER_MGR  TO ROLE SYSADMIN;
GRANT ROLE CONTEXT_ORCH_APP_ROLE     TO ROLE SYSADMIN;
GRANT ROLE CONTEXT_ORCH_HISTORY_ROLE TO ROLE SYSADMIN;
GRANT ROLE CONTEXT_ORCH_EVAL_ROLE    TO ROLE SYSADMIN;
GRANT EXECUTE TASK ON ACCOUNT TO ROLE CONTEXT_ORCH_EVAL_ROLE;
GRANT EXECUTE TASK ON ACCOUNT TO ROLE SYSADMIN;
-- Business Ontology (lab/ontology.py runs as SYSADMIN). Fails harmlessly where BON is not enabled.
GRANT CREATE ONTOLOGY DOMAIN ON ACCOUNT TO ROLE SYSADMIN;

-- Persona service users. ./demo.sh setup issues each a PAT restricted to its role
-- (~/.snowflake/context_orch_<persona>.pat); the app and lab/persona_eval.py use them.
CREATE USER IF NOT EXISTS CONTEXT_ORCH_EXEC_USER TYPE = SERVICE DEFAULT_ROLE = CONTEXT_ORCH_EXEC
  DEFAULT_WAREHOUSE = CONTEXT_ORCH_WH COMMENT = 'Meridian persona: executive';
CREATE USER IF NOT EXISTS CONTEXT_ORCH_CSM_USER TYPE = SERVICE DEFAULT_ROLE = CONTEXT_ORCH_CSM
  DEFAULT_WAREHOUSE = CONTEXT_ORCH_WH COMMENT = 'Meridian persona: customer success manager (NA West)';
CREATE USER IF NOT EXISTS CONTEXT_ORCH_PARTNER_MGR_USER TYPE = SERVICE DEFAULT_ROLE = CONTEXT_ORCH_PARTNER_MGR
  DEFAULT_WAREHOUSE = CONTEXT_ORCH_WH COMMENT = 'Meridian persona: partner manager';
GRANT ROLE CONTEXT_ORCH_EXEC        TO USER CONTEXT_ORCH_EXEC_USER;
GRANT ROLE CONTEXT_ORCH_CSM         TO USER CONTEXT_ORCH_CSM_USER;
GRANT ROLE CONTEXT_ORCH_PARTNER_MGR TO USER CONTEXT_ORCH_PARTNER_MGR_USER;

-- Cortex access for every persona (agents, Analyst, Search, judge models for evals).
GRANT DATABASE ROLE SNOWFLAKE.CORTEX_USER TO ROLE CONTEXT_ORCH_EXEC;
GRANT DATABASE ROLE SNOWFLAKE.CORTEX_USER TO ROLE CONTEXT_ORCH_CSM;
GRANT DATABASE ROLE SNOWFLAKE.CORTEX_USER TO ROLE CONTEXT_ORCH_PARTNER_MGR;
GRANT DATABASE ROLE SNOWFLAKE.CORTEX_USER TO ROLE CONTEXT_ORCH_APP_ROLE;
GRANT DATABASE ROLE SNOWFLAKE.CORTEX_USER TO ROLE CONTEXT_ORCH_EVAL_ROLE;
USE ROLE SYSADMIN;

-- ─────────────────────────────────────────────────────────────────────────────
-- 3. CORE DATA (deterministic: every random draw is a hash of the row key)
-- ─────────────────────────────────────────────────────────────────────────────
USE SCHEMA CONTEXT_ORCH_DEMO.CORE;

-- u(key, salt) in [0, 1): a stable pseudo-random draw per row and purpose.
CREATE OR REPLACE FUNCTION CONTEXT_ORCH_DEMO.OPS.U(K VARCHAR, SALT VARCHAR)
  RETURNS FLOAT IMMUTABLE AS $$ ((ABS(HASH(K, SALT)) % 1000003) / 1000003.0)::FLOAT $$;

CREATE OR REPLACE TABLE DIM_MONTH COMMENT = 'Calendar months Nov 2024 to Oct 2026 (calendar quarters)' AS
SELECT DATEADD(month, SEQ4(), '2024-11-01'::DATE)                       AS MONTH_START,
       TO_VARCHAR(DATEADD(month, SEQ4(), '2024-11-01'::DATE), 'MON YYYY') AS MONTH_LABEL,
       YEAR(DATEADD(month, SEQ4(), '2024-11-01'::DATE))                  AS CALENDAR_YEAR,
       'Q' || QUARTER(DATEADD(month, SEQ4(), '2024-11-01'::DATE)) || ' ' || YEAR(DATEADD(month, SEQ4(), '2024-11-01'::DATE)) AS CALENDAR_QUARTER
FROM TABLE(GENERATOR(ROWCOUNT => 24));

-- Accounts: 2,000 merchants (+ 20 internal test accounts). Names are prefix x suffix, unique.
CREATE OR REPLACE TABLE DIM_ACCOUNT COMMENT = 'One row per Meridian merchant account; the conformed account dimension' AS
WITH ids AS (SELECT ROW_NUMBER() OVER (ORDER BY SEQ4()) AS n FROM TABLE(GENERATOR(ROWCOUNT => 2020))),
base AS (
  SELECT n, 'MER-' || LPAD(n, 5, '0') AS ACCOUNT_ID,
         CONTEXT_ORCH_DEMO.OPS.U('MER-' || n, 'seg') AS us, CONTEXT_ORCH_DEMO.OPS.U('MER-' || n, 'reg') AS ur,
         CONTEXT_ORCH_DEMO.OPS.U('MER-' || n, 'ind') AS ui, CONTEXT_ORCH_DEMO.OPS.U('MER-' || n, 'sign') AS ug,
         CONTEXT_ORCH_DEMO.OPS.U('MER-' || n, 'churn') AS uc, CONTEXT_ORCH_DEMO.OPS.U('MER-' || n, 'csm') AS um
  FROM ids
)
SELECT ACCOUNT_ID,
  IFF(n > 2000, 'TEST - Sandbox ' || (n - 2000),
    GET(ARRAY_CONSTRUCT('Harbor','Juniper','Copper','Atlas','Lumen','Maple','Cobalt','Summit','Willow','Beacon',
      'Cedar','Orbit','Pioneer','Quartz','Redwood','Sable','Tidal','Union','Vista','Zephyr','Alder','Birch','Canyon',
      'Delta','Ember','Fable','Granite','Hollow','Iris','Jasper','Kestrel','Lark','Mesa','Nova','Onyx','Prairie',
      'Quill','Ridge','Spruce','Thistle'), (n - 1) % 40)::STRING || ' ' ||
    GET(ARRAY_CONSTRUCT('Goods','Supply','Outfitters','Market','Studio','Kitchen','Apparel','Labs','Home','Provisions',
      'Cycles','Botanicals','Coffee','Gear','Pets','Beauty','Books','Toys','Audio','Optics','Bakery','Ceramics',
      'Denim','Eyewear','Footwear','Garden','Hardware','Imports','Jewelry','Knits','Leather','Mercantile','Nursery',
      'Outdoor','Paper','Quilts','Records','Skincare','Textiles','Uniforms','Vintage','Wellness','Woodworks','Yoga',
      'Zinc','Atelier','Brewing','Candles','Distillery','Electric'), FLOOR((n - 1) / 40) % 50)::STRING) AS ACCOUNT_NAME,
  CASE WHEN us < 0.10 THEN 'Enterprise' WHEN us < 0.40 THEN 'Mid-Market' ELSE 'SMB' END AS SEGMENT,
  CASE WHEN ur < 0.30 THEN 'NA West' WHEN ur < 0.60 THEN 'NA East' WHEN ur < 0.82 THEN 'EMEA' ELSE 'APAC' END AS REGION,
  GET(ARRAY_CONSTRUCT('Apparel','Food and Beverage','Health and Beauty','Home and Garden','Electronics','Sports and Outdoors'),
      FLOOR(ui * 6))::STRING AS INDUSTRY,
  DATEADD(month, FLOOR(ug * ug * 22) - 6, '2024-11-01'::DATE) AS SIGNUP_MONTH,
  -- Logo churn: ~14% of merchants leave at some point; the churn month is their first month with no activity.
  IFF(n <= 2000 AND uc < 0.14, DATEADD(month, 6 + FLOOR(CONTEXT_ORCH_DEMO.OPS.U(ACCOUNT_ID, 'cm') * 18), '2024-11-01'::DATE), NULL) AS CHURN_MONTH,
  'CSM-' || LPAD(1 + FLOOR(um * 24), 2, '0') AS OWNER_CSM_ID,
  n > 2000 AS IS_TEST_ACCOUNT
FROM base;

ALTER TABLE DIM_ACCOUNT ADD COLUMN LIFECYCLE_STATUS STRING, OWNER_CSM STRING;
UPDATE DIM_ACCOUNT SET
  LIFECYCLE_STATUS = CASE WHEN IS_TEST_ACCOUNT THEN 'Internal'
                          WHEN CHURN_MONTH IS NOT NULL AND CHURN_MONTH <= '2026-10-01' THEN 'Churned'
                          WHEN SIGNUP_MONTH > '2026-07-01' THEN 'Onboarding' ELSE 'Active' END,
  OWNER_CSM = GET(ARRAY_CONSTRUCT('Avery Lin','Blake Moreno','Cameron Diaz-Ortiz','Dana Whitfield','Elliot Park','Frances Obi',
    'Greer Halloway','Hayden Sato','Indira Rao','Jules Fontaine','Kai Andersen','Logan Pierce','Micah Abara','Noor Haddad',
    'Oakley Brandt','Peyton Ellison','Quinn Matsuda','Rowan Achebe','Sasha Kovac','Teagan Wolfe','Uma Lindqvist',
    'Vaughn Ibarra','Wren Castillo','Yael Brenner'), TO_NUMBER(SUBSTR(OWNER_CSM_ID, 5)) - 1)::STRING;

-- Merchant x month activity while the account is live (signup <= month < churn month).
-- Enterprise accounts MER-00535 and MER-00061 have one-time May 2026 flash-sale spikes (5x) (Q5 trap).
CREATE OR REPLACE TABLE FCT_MERCHANT_MONTHLY COMMENT = 'Merchant Intelligence: one row per merchant account per month while live' AS
WITH grid AS (
  SELECT a.ACCOUNT_ID, a.SEGMENT, a.IS_TEST_ACCOUNT, m.MONTH_START,
         CONTEXT_ORCH_DEMO.OPS.U(a.ACCOUNT_ID || m.MONTH_START, 'gmv') AS ug,
         CONTEXT_ORCH_DEMO.OPS.U(a.ACCOUNT_ID || m.MONTH_START, 'txn') AS ut,
         CONTEXT_ORCH_DEMO.OPS.U(a.ACCOUNT_ID || m.MONTH_START, 'idle') AS ui,
         CONTEXT_ORCH_DEMO.OPS.U(a.ACCOUNT_ID, 'size') AS usz,
         DATEDIFF(month, a.SIGNUP_MONTH, m.MONTH_START) AS tenure
  FROM DIM_ACCOUNT a JOIN DIM_MONTH m
    ON m.MONTH_START >= a.SIGNUP_MONTH AND (a.CHURN_MONTH IS NULL OR m.MONTH_START < a.CHURN_MONTH)
), sized AS (
  SELECT *,
    CASE SEGMENT WHEN 'Enterprise' THEN 900000 WHEN 'Mid-Market' THEN 120000 ELSE 14000 END * (0.4 + 1.2 * usz)
      * LEAST(1, 0.35 + tenure * 0.08) * (0.85 + 0.3 * ug)
      * IFF(IS_TEST_ACCOUNT, 6, 1)
      * IFF(ACCOUNT_ID IN ('MER-00535', 'MER-00061') AND MONTH_START = '2026-05-01', 5.0, 1) AS gross
  FROM grid
)
SELECT ACCOUNT_ID, MONTH_START, IS_TEST_ACCOUNT,
  -- ~12% of live merchant-months have no settled transactions (logged in only): the Q1 gap.
  IFF(ui < 0.12, 0, ROUND(gross, 2))                                   AS GROSS_GMV_USD,
  IFF(ui < 0.12, 0, ROUND(gross * (0.045 + 0.03 * ug), 2))             AS REFUNDS_USD,
  IFF(ui < 0.12, 0, ROUND(gross * (0.006 + 0.008 * ut), 2))            AS CHARGEBACKS_USD,
  IFF(ui < 0.12, 0, GREATEST(1, ROUND(gross / (45 + 60 * ut))))        AS TXN_COUNT,
  -- Dashboard logins: almost every live account logs in, including the non-transacting ones.
  IFF(ui < 0.02, 0, 1 + FLOOR(ut * 40))                                AS DASHBOARD_LOGINS,
  ROUND(IFF(ui < 0.12, 0, gross * 0.026) + CASE SEGMENT WHEN 'Enterprise' THEN 2000 WHEN 'Mid-Market' THEN 300 ELSE 39 END, 2) AS PLATFORM_REVENUE_USD
FROM sized;
ALTER TABLE FCT_MERCHANT_MONTHLY ADD COLUMN NET_GMV_USD NUMBER(18, 2);
UPDATE FCT_MERCHANT_MONTHLY SET NET_GMV_USD = GROSS_GMV_USD - REFUNDS_USD - CHARGEBACKS_USD;
-- Revenue-churn flag (the non-certified Q6 variant): net GMV below half of three months earlier.
ALTER TABLE FCT_MERCHANT_MONTHLY ADD COLUMN GMV_DECLINE_FLAG BOOLEAN;
UPDATE FCT_MERCHANT_MONTHLY f SET GMV_DECLINE_FLAG = x.flag
FROM (SELECT ACCOUNT_ID, MONTH_START,
             COALESCE(NET_GMV_USD < 0.5 * LAG(NET_GMV_USD, 3) OVER (PARTITION BY ACCOUNT_ID ORDER BY MONTH_START), FALSE) AS flag
      FROM FCT_MERCHANT_MONTHLY) x
WHERE x.ACCOUNT_ID = f.ACCOUNT_ID AND x.MONTH_START = f.MONTH_START;

-- Assets per merchant-month (Option A: many-to-one to FCT_MERCHANT_MONTHLY on account + month).
CREATE OR REPLACE TABLE FCT_ACCOUNT_ASSET_MONTHLY COMMENT = 'Merchant Intelligence: products each merchant runs, per month' AS
SELECT f.ACCOUNT_ID, f.MONTH_START, x.value::STRING AS ASSET_TYPE,
       ROUND(f.PLATFORM_REVENUE_USD * (0.1 + 0.4 * CONTEXT_ORCH_DEMO.OPS.U(f.ACCOUNT_ID || f.MONTH_START || x.value, 'ar')), 2) AS ASSET_REVENUE_USD
FROM FCT_MERCHANT_MONTHLY f,
     LATERAL FLATTEN(ARRAY_CONSTRUCT('Online Store', 'POS', 'Payments', 'Capital', 'Payouts', 'Tax')) x
WHERE CONTEXT_ORCH_DEMO.OPS.U(f.ACCOUNT_ID || x.value, 'has') < DECODE(x.value, 'Online Store', 0.95, 'Payments', 0.9, 'POS', 0.35, 'Payouts', 0.6, 'Tax', 0.3, 0.12);

-- GTM: campaigns, touchpoints, opportunities. LEAD_SOURCE is a free-text field reps stopped
-- maintaining in 2025, so it under-counts partner-sourced deals (Q3 trap).
CREATE OR REPLACE TABLE DIM_CAMPAIGN COMMENT = 'GTM: marketing campaigns' AS
SELECT 'CMP-' || LPAD(SEQ4() + 1, 3, '0') AS CAMPAIGN_ID,
       GET(ARRAY_CONSTRUCT('Holiday Readiness','POS Switch','Capital Launch','Spring Refresh','Partner Summit','Tax Season',
           'Back to School','Enterprise Roadshow','Checkout Speed','Loyalty Beta','Payouts Promo','Year-End Upgrade'), SEQ4() % 12)::STRING
         || ' ' || (2025 + FLOOR(SEQ4() / 12)) AS CAMPAIGN_NAME,
       GET(ARRAY_CONSTRUCT('Email','Paid Social','Events','Webinar','Partner Co-marketing','Outbound'), SEQ4() % 6)::STRING AS CHANNEL,
       DATEADD(month, SEQ4() % 24, '2024-11-01'::DATE) AS LAUNCH_MONTH
FROM TABLE(GENERATOR(ROWCOUNT => 24));

CREATE OR REPLACE TABLE FCT_OPPORTUNITY COMMENT = 'GTM: sales opportunities (new logo, upsell, cross-sell)' AS
WITH o AS (
  SELECT 'OPP-' || LPAD(ROW_NUMBER() OVER (ORDER BY SEQ4()), 5, '0') AS OPPORTUNITY_ID,
         CONTEXT_ORCH_DEMO.OPS.U(SEQ4()::STRING, 'acct') AS ua, CONTEXT_ORCH_DEMO.OPS.U(SEQ4()::STRING, 'stage') AS us,
         CONTEXT_ORCH_DEMO.OPS.U(SEQ4()::STRING, 'amt') AS um, CONTEXT_ORCH_DEMO.OPS.U(SEQ4()::STRING, 'day') AS ud,
         CONTEXT_ORCH_DEMO.OPS.U(SEQ4()::STRING, 'type') AS ut
  FROM TABLE(GENERATOR(ROWCOUNT => 6000))
)
SELECT o.OPPORTUNITY_ID, 'MER-' || LPAD(1 + FLOOR(ua * 2000), 5, '0') AS ACCOUNT_ID,
  CASE WHEN ut < 0.45 THEN 'New Logo' WHEN ut < 0.8 THEN 'Upsell' ELSE 'Cross-sell' END AS OPPORTUNITY_TYPE,
  DATEADD(day, FLOOR(ud * 690), '2024-11-01'::DATE) AS CREATED_DATE,
  CASE WHEN us < 0.38 THEN 'Closed Won' WHEN us < 0.70 THEN 'Closed Lost' WHEN us < 0.85 THEN 'Proposal' ELSE 'Discovery' END AS STAGE,
  ROUND(2000 + 90000 * um * um, -2) AS AMOUNT_USD
FROM o;
ALTER TABLE FCT_OPPORTUNITY ADD COLUMN CLOSE_DATE DATE, LEAD_SOURCE STRING;
UPDATE FCT_OPPORTUNITY SET CLOSE_DATE = IFF(STAGE IN ('Closed Won', 'Closed Lost'),
  LEAST('2026-10-31'::DATE, DATEADD(day, 20 + FLOOR(CONTEXT_ORCH_DEMO.OPS.U(OPPORTUNITY_ID, 'cycle') * 90), CREATED_DATE)), NULL);

CREATE OR REPLACE TABLE FCT_TOUCHPOINT COMMENT = 'GTM: marketing and sales touchpoints per account' AS
SELECT 'TP-' || LPAD(SEQ4() + 1, 6, '0') AS TOUCHPOINT_ID,
       'MER-' || LPAD(1 + FLOOR(CONTEXT_ORCH_DEMO.OPS.U(SEQ4()::STRING, 'ta') * 2000), 5, '0') AS ACCOUNT_ID,
       'CMP-' || LPAD(1 + FLOOR(CONTEXT_ORCH_DEMO.OPS.U(SEQ4()::STRING, 'tc') * 24), 3, '0') AS CAMPAIGN_ID,
       DATEADD(day, FLOOR(CONTEXT_ORCH_DEMO.OPS.U(SEQ4()::STRING, 'td') * 730), '2024-11-01'::DATE) AS TOUCH_DATE,
       GET(ARRAY_CONSTRUCT('Email Open','Webinar Attended','Event Visit','Demo','Sales Call'), SEQ4() % 5)::STRING AS TOUCH_TYPE
FROM TABLE(GENERATOR(ROWCOUNT => 30000));

-- Partner 360
CREATE OR REPLACE TABLE DIM_PARTNER COMMENT = 'Partner 360: agencies, app developers and referral partners' AS
SELECT 'PTN-' || LPAD(SEQ4() + 1, 3, '0') AS PARTNER_ID,
       GET(ARRAY_CONSTRUCT('Northbeam','Brightline','Fieldstone','Keystone','Larkspur','Meadowlark','Oakhurst','Pinecrest',
           'Riverbend','Silverline','Stonegate','Westwind','Bluefin','Crestview','Driftwood','Foxglove','Goldleaf','Highmark',
           'Ironwood','Lakeshore','Moonrise','Northstar','Overland','Palisade','Rosewood','Seabright','Timberline','Upland',
           'Valewood','Wildflower'), SEQ4() % 30)::STRING
         || ' ' || GET(ARRAY_CONSTRUCT('Digital','Apps','Storefront Studio','Partners','Labs'), SEQ4() % 5)::STRING AS PARTNER_NAME,
       GET(ARRAY_CONSTRUCT('Agency','App Developer','Referral'), SEQ4() % 3)::STRING AS PARTNER_TYPE,
       GET(ARRAY_CONSTRUCT('Platinum','Gold','Silver','Silver'), SEQ4() % 4)::STRING AS PARTNER_TIER
FROM TABLE(GENERATOR(ROWCOUNT => 30));

-- Referrals: ~30% of new-logo opportunities came from a partner. Only Accepted referrals count.
CREATE OR REPLACE TABLE FCT_PARTNER_REFERRAL COMMENT = 'Partner 360: partner referrals of opportunities; partner-sourced = Accepted' AS
SELECT 'REF-' || LPAD(ROW_NUMBER() OVER (ORDER BY o.OPPORTUNITY_ID), 5, '0') AS REFERRAL_ID,
       'PTN-' || LPAD(1 + FLOOR(CONTEXT_ORCH_DEMO.OPS.U(o.OPPORTUNITY_ID, 'ptn') * 30), 3, '0') AS PARTNER_ID,
       o.OPPORTUNITY_ID, o.ACCOUNT_ID,
       DATEADD(day, -7, o.CREATED_DATE) AS REFERRED_DATE,
       CASE WHEN CONTEXT_ORCH_DEMO.OPS.U(o.OPPORTUNITY_ID, 'rs') < 0.8 THEN 'Accepted'
            WHEN CONTEXT_ORCH_DEMO.OPS.U(o.OPPORTUNITY_ID, 'rs') < 0.93 THEN 'Rejected' ELSE 'Pending' END AS REFERRAL_STATUS
FROM FCT_OPPORTUNITY o
WHERE o.OPPORTUNITY_TYPE = 'New Logo' AND CONTEXT_ORCH_DEMO.OPS.U(o.OPPORTUNITY_ID, 'ref') < 0.30;

-- Referral outcome, denormalized from the opportunity (the partner team reports on referrals).
ALTER TABLE FCT_PARTNER_REFERRAL ADD COLUMN OPPORTUNITY_STAGE STRING, CLOSE_DATE DATE, DEAL_AMOUNT_USD NUMBER(18, 2);
UPDATE FCT_PARTNER_REFERRAL r SET OPPORTUNITY_STAGE = o.STAGE, CLOSE_DATE = o.CLOSE_DATE, DEAL_AMOUNT_USD = o.AMOUNT_USD
FROM FCT_OPPORTUNITY o WHERE o.OPPORTUNITY_ID = r.OPPORTUNITY_ID;

-- LEAD_SOURCE: set to 'Partner' for only some accepted referrals created before 2025-06 (stale).
UPDATE FCT_OPPORTUNITY o SET LEAD_SOURCE = CASE
    WHEN EXISTS (SELECT 1 FROM FCT_PARTNER_REFERRAL r WHERE r.OPPORTUNITY_ID = o.OPPORTUNITY_ID AND r.REFERRAL_STATUS = 'Accepted')
         AND o.CREATED_DATE < '2025-06-01' THEN 'Partner'
    WHEN CONTEXT_ORCH_DEMO.OPS.U(o.OPPORTUNITY_ID, 'ls') < 0.04 THEN 'Partner'
    ELSE GET(ARRAY_CONSTRUCT('Inbound','Outbound','Event','Web'), FLOOR(CONTEXT_ORCH_DEMO.OPS.U(o.OPPORTUNITY_ID, 'ls2') * 4))::STRING END;

CREATE OR REPLACE TABLE FCT_PARTNER_APP_INSTALL COMMENT = 'Partner 360: partner apps installed by merchants' AS
SELECT 'INS-' || LPAD(ROW_NUMBER() OVER (ORDER BY a.ACCOUNT_ID, p.PARTNER_ID), 6, '0') AS INSTALL_ID,
       a.ACCOUNT_ID, p.PARTNER_ID, p.PARTNER_NAME || ' App' AS APP_NAME,
       DATEADD(month, FLOOR(CONTEXT_ORCH_DEMO.OPS.U(a.ACCOUNT_ID || p.PARTNER_ID, 'im') * 20), GREATEST(a.SIGNUP_MONTH, '2024-11-01'::DATE)) AS INSTALL_MONTH,
       IFF(CONTEXT_ORCH_DEMO.OPS.U(a.ACCOUNT_ID || p.PARTNER_ID, 'un') < 0.2, DATEADD(month, 4, DATEADD(month, FLOOR(CONTEXT_ORCH_DEMO.OPS.U(a.ACCOUNT_ID || p.PARTNER_ID, 'im') * 20), GREATEST(a.SIGNUP_MONTH, '2024-11-01'::DATE))), NULL) AS UNINSTALL_MONTH
FROM DIM_ACCOUNT a JOIN DIM_PARTNER p ON p.PARTNER_TYPE = 'App Developer'
WHERE NOT a.IS_TEST_ACCOUNT AND CONTEXT_ORCH_DEMO.OPS.U(a.ACCOUNT_ID || p.PARTNER_ID, 'inst') < 0.12;

-- Product 360: one usage row per merchant, month and feature used (representative day).
CREATE OR REPLACE TABLE FCT_FEATURE_USAGE_DAILY COMMENT = 'Product 360: feature usage events by merchant and day' AS
SELECT f.ACCOUNT_ID, DATEADD(day, FLOOR(CONTEXT_ORCH_DEMO.OPS.U(f.ACCOUNT_ID || f.MONTH_START || x.value, 'd') * 27), f.MONTH_START) AS USAGE_DATE,
       x.value::STRING AS FEATURE, 1 + FLOOR(CONTEXT_ORCH_DEMO.OPS.U(f.ACCOUNT_ID || f.MONTH_START || x.value, 'e') * 400) AS EVENT_COUNT
FROM FCT_MERCHANT_MONTHLY f,
     LATERAL FLATTEN(ARRAY_CONSTRUCT('Checkout','Subscriptions','Invoicing','Inventory','Loyalty','Analytics','Capital Offers')) x
WHERE f.DASHBOARD_LOGINS > 0
  AND CONTEXT_ORCH_DEMO.OPS.U(f.ACCOUNT_ID || x.value, 'adopt') < DECODE(x.value, 'Checkout', 0.9, 'Analytics', 0.6, 'Inventory', 0.45, 0.25)
  AND CONTEXT_ORCH_DEMO.OPS.U(f.ACCOUNT_ID || f.MONTH_START || x.value, 'used') < 0.85;

-- ─────────────────────────────────────────────────────────────────────────────
-- 4. DYNAMIC TABLES (deterministic; no CURRENT_DATE)
-- ─────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE DYNAMIC TABLE DT_FEATURE_ADOPTION_MONTHLY
  TARGET_LAG = '1 day' WAREHOUSE = CONTEXT_ORCH_WH REFRESH_MODE = FULL
  COMMENT = 'Product 360: feature adoption per merchant per month (one row per account and month with usage)'
AS SELECT ACCOUNT_ID, DATE_TRUNC('month', USAGE_DATE) AS MONTH_START,
          COUNT(DISTINCT FEATURE) AS ACTIVE_FEATURES, SUM(EVENT_COUNT) AS FEATURE_EVENTS,
          ARRAY_AGG(DISTINCT FEATURE) WITHIN GROUP (ORDER BY FEATURE) AS FEATURES_USED
   FROM FCT_FEATURE_USAGE_DAILY GROUP BY 1, 2;

-- Account Journey: one pre-joined row per live merchant-month. Cross-domain metrics are computed
-- here once, by the hub team, instead of being joined at question time.
CREATE OR REPLACE DYNAMIC TABLE DT_ACCOUNT_JOURNEY_MONTHLY
  TARGET_LAG = '1 day' WAREHOUSE = CONTEXT_ORCH_WH REFRESH_MODE = FULL
  COMMENT = 'Account Journey: merchant x month with GMV, adoption, pipeline, partner apps, health and stage'
AS
WITH pipe AS (
  SELECT m.MONTH_START, o.ACCOUNT_ID, SUM(o.AMOUNT_USD) AS OPEN_PIPELINE_USD
  FROM FCT_OPPORTUNITY o JOIN DIM_MONTH m
    ON o.CREATED_DATE <= LAST_DAY(m.MONTH_START) AND (o.CLOSE_DATE IS NULL OR o.CLOSE_DATE > LAST_DAY(m.MONTH_START))
  GROUP BY 1, 2
), apps AS (
  SELECT m.MONTH_START, i.ACCOUNT_ID, COUNT(*) AS PARTNER_APPS
  FROM FCT_PARTNER_APP_INSTALL i JOIN DIM_MONTH m
    ON i.INSTALL_MONTH <= m.MONTH_START AND (i.UNINSTALL_MONTH IS NULL OR i.UNINSTALL_MONTH > m.MONTH_START)
  GROUP BY 1, 2
), j AS (
  SELECT f.ACCOUNT_ID, f.MONTH_START, f.NET_GMV_USD, f.TXN_COUNT,
         COALESCE(ad.ACTIVE_FEATURES, 0) AS ACTIVE_FEATURES, COALESCE(p.OPEN_PIPELINE_USD, 0) AS OPEN_PIPELINE_USD,
         COALESCE(ap.PARTNER_APPS, 0) AS PARTNER_APPS, a.SIGNUP_MONTH, a.CHURN_MONTH,
         LAG(f.NET_GMV_USD, 3) OVER (PARTITION BY f.ACCOUNT_ID ORDER BY f.MONTH_START) AS NET_GMV_3M_AGO
  FROM FCT_MERCHANT_MONTHLY f
  JOIN DIM_ACCOUNT a ON a.ACCOUNT_ID = f.ACCOUNT_ID
  LEFT JOIN DT_FEATURE_ADOPTION_MONTHLY ad ON ad.ACCOUNT_ID = f.ACCOUNT_ID AND ad.MONTH_START = f.MONTH_START
  LEFT JOIN pipe p ON p.ACCOUNT_ID = f.ACCOUNT_ID AND p.MONTH_START = f.MONTH_START
  LEFT JOIN apps ap ON ap.ACCOUNT_ID = f.ACCOUNT_ID AND ap.MONTH_START = f.MONTH_START
  WHERE NOT a.IS_TEST_ACCOUNT
)
SELECT ACCOUNT_ID, MONTH_START, NET_GMV_USD, TXN_COUNT, ACTIVE_FEATURES, OPEN_PIPELINE_USD, PARTNER_APPS,
  ROUND(LEAST(100, 20 + 9 * ACTIVE_FEATURES + 6 * LEAST(PARTNER_APPS, 3) + IFF(TXN_COUNT > 0, 25, 0)
        + IFF(NET_GMV_3M_AGO > 0, 20 * LEAST(1.5, NET_GMV_USD / NET_GMV_3M_AGO) - 20, 0)), 1) AS HEALTH_SCORE,
  -- At Risk: churns within two months, or net GMV fell below 60% of three months earlier.
  CASE WHEN (CHURN_MONTH IS NOT NULL AND DATEDIFF(month, MONTH_START, CHURN_MONTH) <= 2)
         OR (NET_GMV_3M_AGO > 0 AND NET_GMV_USD < 0.6 * NET_GMV_3M_AGO) THEN 'At Risk'
       WHEN DATEDIFF(month, SIGNUP_MONTH, MONTH_START) < 3 THEN 'Onboarding'
       WHEN DATEDIFF(month, SIGNUP_MONTH, MONTH_START) < 12 THEN 'Growing'
       ELSE 'Mature' END AS JOURNEY_STAGE
FROM j;

-- ─────────────────────────────────────────────────────────────────────────────
-- 5. LONG-TAIL RAW TABLES (what the V0 "every table" semantic view drags in)
-- ─────────────────────────────────────────────────────────────────────────────
USE SCHEMA CONTEXT_ORCH_DEMO.RAW;
-- Near-duplicate of gross GMV that a finance analyst started and never certified (Q2 trap).
CREATE OR REPLACE TABLE GMV_SNAPSHOT_DRAFT COMMENT = 'DRAFT - do not use: monthly GMV snapshot, includes test accounts and refunds' AS
SELECT ACCOUNT_ID, MONTH_START, GROSS_GMV_USD AS GMV, TXN_COUNT AS ORDERS FROM CONTEXT_ORCH_DEMO.CORE.FCT_MERCHANT_MONTHLY;
CREATE OR REPLACE TABLE LEGACY_PARTNER_DEALS COMMENT = 'Legacy CRM export of partner deals (stopped updating 2025-05)' AS
SELECT OPPORTUNITY_ID, ACCOUNT_ID, AMOUNT_USD AS DEAL_VALUE, CLOSE_DATE, 'Partner' AS SOURCE
FROM CONTEXT_ORCH_DEMO.CORE.FCT_OPPORTUNITY WHERE LEAD_SOURCE = 'Partner' AND CREATED_DATE < '2025-05-01';
CREATE OR REPLACE TABLE SUPPORT_ESCALATIONS_EXPORT COMMENT = 'Support escalations export' AS
SELECT 'ESC-' || LPAD(SEQ4() + 1, 5, '0') AS ESCALATION_ID,
       'MER-' || LPAD(1 + FLOOR(CONTEXT_ORCH_DEMO.OPS.U(SEQ4()::STRING, 'ea') * 2000), 5, '0') AS ACCOUNT_ID,
       DATEADD(day, FLOOR(CONTEXT_ORCH_DEMO.OPS.U(SEQ4()::STRING, 'ed') * 730), '2024-11-01'::DATE) AS OPENED_DATE,
       GET(ARRAY_CONSTRUCT('Payout delay','Chargeback dispute','Checkout outage','Tax setup','POS hardware'), SEQ4() % 5)::STRING AS CATEGORY,
       GET(ARRAY_CONSTRUCT('P1','P2','P3'), SEQ4() % 3)::STRING AS PRIORITY
FROM TABLE(GENERATOR(ROWCOUNT => 4000));
CREATE OR REPLACE TABLE MERCHANT_SURVEY_RESPONSES COMMENT = 'Quarterly merchant NPS survey' AS
SELECT ACCOUNT_ID, '2026-09-30'::DATE AS SURVEY_DATE, FLOOR(CONTEXT_ORCH_DEMO.OPS.U(ACCOUNT_ID, 'nps') * 11) AS NPS_SCORE
FROM CONTEXT_ORCH_DEMO.CORE.DIM_ACCOUNT WHERE CONTEXT_ORCH_DEMO.OPS.U(ACCOUNT_ID, 'resp') < 0.3;

-- 25 clutter tables x 10 columns: plausible names, overlapping meanings, no documentation.
EXECUTE IMMEDIATE $$
DECLARE
  names ARRAY DEFAULT ARRAY_CONSTRUCT('MKT_EMAIL_EVENTS_2024','MKT_EMAIL_EVENTS_2025','WEB_SESSIONS_AGG','APP_CRASH_LOG',
    'BILLING_ADJUSTMENTS','INVOICE_LINES_STG','PAYOUT_BATCHES','RISK_SCORES_V1','RISK_SCORES_V2','KYC_REVIEWS',
    'SHIPPING_LABELS','TAX_FILINGS_STG','LOYALTY_POINTS_LEDGER','THEME_INSTALLS','DOMAIN_REGISTRATIONS',
    'CAPITAL_OFFERS_STG','CAPITAL_REPAYMENTS','POS_DEVICE_INVENTORY','STAFF_ACCOUNTS','SEARCH_QUERIES_AGG',
    'ABANDONED_CARTS','PROMO_CODES','GIFT_CARD_BALANCES','REVIEW_RATINGS','FX_RATES_DAILY');
  cols VARCHAR DEFAULT 'ACCOUNT_ID, MONTH_START, ROUND(GROSS_GMV_USD * UNIFORM(0.01, 0.2, RANDOM()), 2) AS AMOUNT, ' ||
    'IFF(UNIFORM(0, 1, RANDOM()) = 1, ''OPEN'', ''CLOSED'') AS STATUS, UNIFORM(0, 100, RANDOM()) AS SCORE, ' ||
    'UNIFORM(0, 500, RANDOM()) AS COUNT_7D, TXN_COUNT % 2 = 0 AS FLAG, DATEADD(day, 3, MONTH_START) AS UPDATED_AT, ' ||
    '''batch'' AS SOURCE, NULL::STRING AS NOTES';
  i INTEGER DEFAULT 0;
BEGIN
  FOR i IN 0 TO 24 DO
    EXECUTE IMMEDIATE 'CREATE OR REPLACE TABLE CONTEXT_ORCH_DEMO.RAW.' || GET(names, i)::STRING ||
      ' AS SELECT ' || cols || ' FROM CONTEXT_ORCH_DEMO.CORE.FCT_MERCHANT_MONTHLY SAMPLE (2) SEED (' || i || ')';
  END FOR;
  RETURN '25 clutter tables';
END;
$$;

-- ─────────────────────────────────────────────────────────────────────────────
-- 6. ROW ACCESS POLICY: fail-closed entitlements on CURRENT_ROLE()
-- ─────────────────────────────────────────────────────────────────────────────
-- Inside an agent run CURRENT_ROLE() is the role the run executes under (the user's default
-- role). A role with no entitlement sees no rows. Role hierarchy is not followed on purpose:
-- a CSM sees NA West even though SYSADMIN inherits the persona roles.
USE SCHEMA CONTEXT_ORCH_DEMO.OPS;
CREATE OR REPLACE TABLE ROLE_SCOPE (ROLE_NAME STRING, SCOPE STRING) COMMENT = 'Roles that see every account (SCOPE = ALL)';
INSERT INTO ROLE_SCOPE VALUES ('ACCOUNTADMIN','ALL'), ('SYSADMIN','ALL'), ('CONTEXT_ORCH_EXEC','ALL'),
  ('CONTEXT_ORCH_PARTNER_MGR','ALL'), ('CONTEXT_ORCH_APP_ROLE','ALL'), ('CONTEXT_ORCH_EVAL_ROLE','ALL');
CREATE OR REPLACE TABLE ACCOUNT_SCOPE (ROLE_NAME STRING, ACCOUNT_ID STRING) COMMENT = 'Per-account entitlements (CSM persona: NA West)' AS
SELECT 'CONTEXT_ORCH_CSM', ACCOUNT_ID FROM CONTEXT_ORCH_DEMO.CORE.DIM_ACCOUNT WHERE REGION = 'NA West';

CREATE ROW ACCESS POLICY IF NOT EXISTS CONTEXT_ORCH_DEMO.OPS.ACCOUNT_ACCESS_POLICY AS (ACCT VARCHAR) RETURNS BOOLEAN -> FALSE;
ALTER ROW ACCESS POLICY CONTEXT_ORCH_DEMO.OPS.ACCOUNT_ACCESS_POLICY SET BODY ->
  EXISTS (SELECT 1 FROM CONTEXT_ORCH_DEMO.OPS.ROLE_SCOPE r WHERE r.ROLE_NAME = CURRENT_ROLE() AND r.SCOPE = 'ALL')
  OR EXISTS (SELECT 1 FROM CONTEXT_ORCH_DEMO.OPS.ACCOUNT_SCOPE a WHERE a.ROLE_NAME = CURRENT_ROLE() AND a.ACCOUNT_ID = ACCT);
ALTER TABLE CONTEXT_ORCH_DEMO.CORE.DIM_ACCOUNT DROP ALL ROW ACCESS POLICIES;
ALTER TABLE CONTEXT_ORCH_DEMO.CORE.DIM_ACCOUNT ADD ROW ACCESS POLICY CONTEXT_ORCH_DEMO.OPS.ACCOUNT_ACCESS_POLICY ON (ACCOUNT_ID);
ALTER TABLE CONTEXT_ORCH_DEMO.CORE.FCT_MERCHANT_MONTHLY DROP ALL ROW ACCESS POLICIES;
ALTER TABLE CONTEXT_ORCH_DEMO.CORE.FCT_MERCHANT_MONTHLY ADD ROW ACCESS POLICY CONTEXT_ORCH_DEMO.OPS.ACCOUNT_ACCESS_POLICY ON (ACCOUNT_ID);
ALTER TABLE CONTEXT_ORCH_DEMO.CORE.FCT_ACCOUNT_ASSET_MONTHLY DROP ALL ROW ACCESS POLICIES;
ALTER TABLE CONTEXT_ORCH_DEMO.CORE.FCT_ACCOUNT_ASSET_MONTHLY ADD ROW ACCESS POLICY CONTEXT_ORCH_DEMO.OPS.ACCOUNT_ACCESS_POLICY ON (ACCOUNT_ID);
ALTER TABLE CONTEXT_ORCH_DEMO.CORE.FCT_OPPORTUNITY DROP ALL ROW ACCESS POLICIES;
ALTER TABLE CONTEXT_ORCH_DEMO.CORE.FCT_OPPORTUNITY ADD ROW ACCESS POLICY CONTEXT_ORCH_DEMO.OPS.ACCOUNT_ACCESS_POLICY ON (ACCOUNT_ID);
ALTER TABLE CONTEXT_ORCH_DEMO.CORE.DT_FEATURE_ADOPTION_MONTHLY DROP ALL ROW ACCESS POLICIES;
ALTER TABLE CONTEXT_ORCH_DEMO.CORE.DT_FEATURE_ADOPTION_MONTHLY ADD ROW ACCESS POLICY CONTEXT_ORCH_DEMO.OPS.ACCOUNT_ACCESS_POLICY ON (ACCOUNT_ID);
ALTER TABLE CONTEXT_ORCH_DEMO.CORE.DT_ACCOUNT_JOURNEY_MONTHLY DROP ALL ROW ACCESS POLICIES;
ALTER TABLE CONTEXT_ORCH_DEMO.CORE.DT_ACCOUNT_JOURNEY_MONTHLY ADD ROW ACCESS POLICY CONTEXT_ORCH_DEMO.OPS.ACCOUNT_ACCESS_POLICY ON (ACCOUNT_ID);

-- ─────────────────────────────────────────────────────────────────────────────
-- 7. SEMANTIC VIEWS (one per owning team; all share the DIM_ACCOUNT / DIM_MONTH logical tables)
-- ─────────────────────────────────────────────────────────────────────────────
-- Contested meanings are left as two team variants on purpose (active merchants, churn): the
-- The Business Ontology (lab/ontology.py) resolves them.
-- The wide V0 view SV_MERIDIAN_ALL_TABLES is generated by lab/deploy_agents.py.
USE SCHEMA CONTEXT_ORCH_DEMO.SEMANTIC;

CREATE OR REPLACE SEMANTIC VIEW SV_MERCHANT_INTELLIGENCE
  TABLES (
    accounts AS CONTEXT_ORCH_DEMO.CORE.DIM_ACCOUNT PRIMARY KEY (ACCOUNT_ID)
      COMMENT = 'Merchant accounts. IS_TEST_ACCOUNT marks internal sandboxes.',
    months AS CONTEXT_ORCH_DEMO.CORE.DIM_MONTH PRIMARY KEY (MONTH_START)
      COMMENT = 'Calendar months; quarters are calendar quarters.',
    merchant_monthly AS CONTEXT_ORCH_DEMO.CORE.FCT_MERCHANT_MONTHLY PRIMARY KEY (ACCOUNT_ID, MONTH_START)
      COMMENT = 'One row per merchant per month while the merchant is live.',
    assets AS CONTEXT_ORCH_DEMO.CORE.FCT_ACCOUNT_ASSET_MONTHLY PRIMARY KEY (ACCOUNT_ID, MONTH_START, ASSET_TYPE)
      COMMENT = 'Products each merchant runs per month (many rows per merchant-month).'
  )
  RELATIONSHIPS (
    mm_account AS merchant_monthly (ACCOUNT_ID) REFERENCES accounts,
    mm_month AS merchant_monthly (MONTH_START) REFERENCES months,
    asset_mm AS assets (ACCOUNT_ID, MONTH_START) REFERENCES merchant_monthly
  )
  FACTS (
    merchant_monthly.gross_gmv AS GROSS_GMV_USD COMMENT = 'Gross merchandise value before refunds and chargebacks.',
    merchant_monthly.net_gmv_value AS NET_GMV_USD COMMENT = 'Gross GMV minus refunds minus chargebacks.',
    merchant_monthly.txn_count AS TXN_COUNT COMMENT = 'Settled transactions in the month.',
    merchant_monthly.logins AS DASHBOARD_LOGINS COMMENT = 'Merchant dashboard logins in the month.',
    merchant_monthly.platform_revenue AS PLATFORM_REVENUE_USD COMMENT = 'Meridian revenue from the merchant (fees plus subscription).',
    assets.asset_revenue AS ASSET_REVENUE_USD COMMENT = 'Meridian revenue attributed to one product.'
  )
  DIMENSIONS (
    accounts.account_id AS ACCOUNT_ID,
    accounts.account_name AS ACCOUNT_NAME WITH SYNONYMS = ('merchant', 'merchant name'),
    accounts.segment AS SEGMENT COMMENT = 'Enterprise, Mid-Market or SMB.',
    accounts.region AS REGION COMMENT = 'NA West, NA East, EMEA or APAC.',
    accounts.industry AS INDUSTRY,
    accounts.lifecycle_status AS LIFECYCLE_STATUS COMMENT = 'Active, Onboarding, Churned or Internal as of today.',
    accounts.is_test_account AS IS_TEST_ACCOUNT COMMENT = 'TRUE for internal sandbox accounts; exclude from every metric.',
    accounts.churn_month AS CHURN_MONTH COMMENT = 'First month the merchant had no activity after leaving.',
    months.month_start AS MONTH_START COMMENT = 'First day of the month.',
    months.calendar_quarter AS CALENDAR_QUARTER COMMENT = 'For example Q3 2026 = July to September 2026.',
    merchant_monthly.gmv_decline_flag AS GMV_DECLINE_FLAG COMMENT = 'Net GMV below half of three months earlier.',
    assets.asset_type AS ASSET_TYPE COMMENT = 'Online Store, POS, Payments, Capital, Payouts or Tax.'
  )
  METRICS (
    merchant_monthly.net_gmv AS SUM(IFF(merchant_monthly.is_test_account, 0, merchant_monthly.net_gmv_value))
      WITH SYNONYMS = ('net GMV', 'GMV')
      COMMENT = 'Certified net GMV: gross minus refunds minus chargebacks, test accounts excluded.',
    merchant_monthly.gross_gmv_total AS SUM(IFF(merchant_monthly.is_test_account, 0, merchant_monthly.gross_gmv))
      COMMENT = 'Gross GMV before refunds and chargebacks, test accounts excluded. Not the certified GMV.',
    -- Contested terms, as a shared view carries them in practice: each team's metric answers to the
    -- same word, and nothing here says which one the company certifies. The Business Ontology
    -- (lab/ontology.py, read by V2_ONTOLOGY, V3 and V4) settles it. Measured: V1 vs V2 on
    -- contested_meaning in EVALS.SCORECARD.
    merchant_monthly.transacting_merchants AS COUNT(DISTINCT IFF(merchant_monthly.txn_count > 0 AND NOT merchant_monthly.is_test_account, merchant_monthly.account_id, NULL))
      WITH SYNONYMS = ('active merchants')
      COMMENT = 'Merchants with at least one settled transaction in the period.',
    merchant_monthly.logged_in_merchants AS COUNT(DISTINCT IFF(merchant_monthly.logins > 0 AND NOT merchant_monthly.is_test_account, merchant_monthly.account_id, NULL))
      WITH SYNONYMS = ('active merchants', 'monthly active merchants')
      COMMENT = 'Merchants who logged in to the dashboard in the period.',
    merchant_monthly.platform_revenue_total AS SUM(IFF(merchant_monthly.is_test_account, 0, merchant_monthly.platform_revenue))
      COMMENT = 'Meridian platform revenue, test accounts excluded.',
    merchant_monthly.revenue_declining_merchants AS COUNT(DISTINCT IFF(merchant_monthly.gmv_decline_flag AND NOT merchant_monthly.is_test_account, merchant_monthly.account_id, NULL))
      WITH SYNONYMS = ('churned merchants', 'churn')
      COMMENT = 'Merchants whose net GMV fell below half of three months earlier.',
    accounts.logo_churned_merchants AS COUNT(DISTINCT IFF(accounts.churn_month IS NOT NULL AND NOT accounts.is_test_account, accounts.account_id, NULL))
      WITH SYNONYMS = ('churned merchants', 'churn')
      COMMENT = 'Merchants that left the platform; filter churn_month to the period.',
    assets.asset_revenue_total AS SUM(assets.asset_revenue) COMMENT = 'Revenue attributed to products.'
  )
  COMMENT = 'Merchant Intelligence: merchant activity, GMV, platform revenue and products by account and month.'
  AI_VERIFIED_QUERIES (
    net_gmv_by_quarter AS (
      QUESTION 'What was net GMV last quarter?'
      VERIFIED_AT 1795392000 ONBOARDING_QUESTION TRUE VERIFIED_BY '(STEWARD = merchant_intelligence)'
      SQL 'SELECT m.calendar_quarter, SUM(f.net_gmv_value) AS net_gmv FROM merchant_monthly AS f JOIN months AS m ON f.month_start = m.month_start WHERE NOT f.is_test_account AND m.calendar_quarter = ''Q3 2026'' GROUP BY 1'
    ),
    net_gmv_by_segment AS (
      QUESTION 'Net GMV by segment for each month of 2026'
      VERIFIED_AT 1795392000 VERIFIED_BY '(STEWARD = merchant_intelligence)'
      SQL 'SELECT a.segment, f.month_start, SUM(f.net_gmv_value) AS net_gmv FROM merchant_monthly AS f JOIN accounts AS a ON f.account_id = a.account_id WHERE NOT f.is_test_account AND f.month_start >= ''2026-01-01'' GROUP BY 1, 2 ORDER BY 2, 1'
    ),
    top_merchants AS (
      QUESTION 'Top 10 merchants by net GMV in October 2026'
      VERIFIED_AT 1795392000 VERIFIED_BY '(STEWARD = merchant_intelligence)'
      SQL 'SELECT a.account_name, SUM(f.net_gmv_value) AS net_gmv FROM merchant_monthly AS f JOIN accounts AS a ON f.account_id = a.account_id WHERE NOT f.is_test_account AND f.month_start = ''2026-10-01'' GROUP BY 1 ORDER BY 2 DESC LIMIT 10'
    ),
    revenue_by_product AS (
      QUESTION 'Platform revenue by product in Q3 2026'
      VERIFIED_AT 1795392000 VERIFIED_BY '(STEWARD = merchant_intelligence)'
      SQL 'SELECT s.asset_type, SUM(s.asset_revenue) AS revenue FROM assets AS s WHERE s.month_start BETWEEN ''2026-07-01'' AND ''2026-09-01'' GROUP BY 1 ORDER BY 2 DESC'
    )
  );

CREATE OR REPLACE SEMANTIC VIEW SV_GTM
  TABLES (
    accounts AS CONTEXT_ORCH_DEMO.CORE.DIM_ACCOUNT PRIMARY KEY (ACCOUNT_ID) COMMENT = 'Merchant accounts.',
    opportunities AS CONTEXT_ORCH_DEMO.CORE.FCT_OPPORTUNITY PRIMARY KEY (OPPORTUNITY_ID) COMMENT = 'Sales opportunities.',
    campaigns AS CONTEXT_ORCH_DEMO.CORE.DIM_CAMPAIGN PRIMARY KEY (CAMPAIGN_ID) COMMENT = 'Marketing campaigns.',
    touchpoints AS CONTEXT_ORCH_DEMO.CORE.FCT_TOUCHPOINT PRIMARY KEY (TOUCHPOINT_ID) COMMENT = 'Marketing and sales touchpoints.'
  )
  RELATIONSHIPS (
    opp_account AS opportunities (ACCOUNT_ID) REFERENCES accounts,
    tp_account AS touchpoints (ACCOUNT_ID) REFERENCES accounts,
    tp_campaign AS touchpoints (CAMPAIGN_ID) REFERENCES campaigns
  )
  FACTS (opportunities.amount AS AMOUNT_USD COMMENT = 'Opportunity amount (first-year contract value).')
  DIMENSIONS (
    accounts.account_name AS ACCOUNT_NAME, accounts.segment AS SEGMENT, accounts.region AS REGION,
    opportunities.stage AS STAGE COMMENT = 'Discovery, Proposal, Closed Won or Closed Lost. Open = Discovery or Proposal.',
    opportunities.opportunity_type AS OPPORTUNITY_TYPE COMMENT = 'New Logo, Upsell or Cross-sell.',
    opportunities.lead_source AS LEAD_SOURCE COMMENT = 'Lead source typed by the rep.',
    opportunities.close_date AS CLOSE_DATE, opportunities.created_date AS CREATED_DATE,
    campaigns.campaign_name AS CAMPAIGN_NAME, campaigns.channel AS CHANNEL,
    touchpoints.touch_type AS TOUCH_TYPE, touchpoints.touch_date AS TOUCH_DATE
  )
  METRICS (
    opportunities.won_amount AS SUM(IFF(opportunities.stage = 'Closed Won', opportunities.amount, 0)) WITH SYNONYMS = ('bookings', 'closed won') COMMENT = 'Closed Won amount.',
    opportunities.deals_won AS COUNT(IFF(opportunities.stage = 'Closed Won', opportunities.opportunity_id, NULL)),
    opportunities.open_pipeline AS SUM(IFF(opportunities.stage IN ('Discovery', 'Proposal'), opportunities.amount, 0)) WITH SYNONYMS = ('pipeline') COMMENT = 'Amount of open opportunities.',
    opportunities.win_rate AS COUNT(IFF(opportunities.stage = 'Closed Won', 1, NULL)) / NULLIF(COUNT(IFF(opportunities.stage IN ('Closed Won', 'Closed Lost'), 1, NULL)), 0) COMMENT = 'Won / (won + lost).',
    touchpoints.touchpoint_count AS COUNT(touchpoints.touchpoint_id)
  )
  COMMENT = 'GTM: pipeline, bookings, win rate, campaigns and touchpoints.';

CREATE OR REPLACE SEMANTIC VIEW SV_PRODUCT_360
  TABLES (
    accounts AS CONTEXT_ORCH_DEMO.CORE.DIM_ACCOUNT PRIMARY KEY (ACCOUNT_ID) COMMENT = 'Merchant accounts.',
    adoption AS CONTEXT_ORCH_DEMO.CORE.DT_FEATURE_ADOPTION_MONTHLY PRIMARY KEY (ACCOUNT_ID, MONTH_START) COMMENT = 'Feature adoption per merchant per month.',
    usage AS CONTEXT_ORCH_DEMO.CORE.FCT_FEATURE_USAGE_DAILY PRIMARY KEY (ACCOUNT_ID, USAGE_DATE, FEATURE) COMMENT = 'Feature usage events by day.'
  )
  RELATIONSHIPS (ad_account AS adoption (ACCOUNT_ID) REFERENCES accounts, us_account AS usage (ACCOUNT_ID) REFERENCES accounts)
  FACTS (adoption.features AS ACTIVE_FEATURES COMMENT = 'Distinct features used in the month.', usage.events AS EVENT_COUNT)
  DIMENSIONS (
    accounts.account_name AS ACCOUNT_NAME, accounts.segment AS SEGMENT, accounts.region AS REGION,
    adoption.month_start AS MONTH_START, usage.feature AS FEATURE, usage.usage_date AS USAGE_DATE
  )
  METRICS (
    adoption.active_merchants AS COUNT(DISTINCT adoption.account_id)
      COMMENT = 'Merchants that used any feature in the period (Product team definition of active).',
    adoption.avg_features AS AVG(adoption.features) COMMENT = 'Average distinct features per merchant-month.',
    usage.feature_users AS COUNT(DISTINCT usage.account_id) COMMENT = 'Merchants using a feature.',
    usage.feature_events AS SUM(usage.events)
  )
  COMMENT = 'Product 360: feature usage and adoption by merchant.';

CREATE OR REPLACE SEMANTIC VIEW SV_PARTNER_360
  TABLES (
    accounts AS CONTEXT_ORCH_DEMO.CORE.DIM_ACCOUNT PRIMARY KEY (ACCOUNT_ID) COMMENT = 'Merchant accounts.',
    partners AS CONTEXT_ORCH_DEMO.CORE.DIM_PARTNER PRIMARY KEY (PARTNER_ID) COMMENT = 'Partners.',
    referrals AS CONTEXT_ORCH_DEMO.CORE.FCT_PARTNER_REFERRAL PRIMARY KEY (REFERRAL_ID) COMMENT = 'Partner referrals of opportunities.',
    installs AS CONTEXT_ORCH_DEMO.CORE.FCT_PARTNER_APP_INSTALL PRIMARY KEY (INSTALL_ID) COMMENT = 'Partner apps installed by merchants.'
  )
  RELATIONSHIPS (
    ref_partner AS referrals (PARTNER_ID) REFERENCES partners, ref_account AS referrals (ACCOUNT_ID) REFERENCES accounts,
    ins_partner AS installs (PARTNER_ID) REFERENCES partners, ins_account AS installs (ACCOUNT_ID) REFERENCES accounts
  )
  FACTS (referrals.deal_amount AS DEAL_AMOUNT_USD COMMENT = 'Amount of the referred opportunity.')
  DIMENSIONS (
    partners.partner_name AS PARTNER_NAME, partners.partner_type AS PARTNER_TYPE, partners.partner_tier AS PARTNER_TIER,
    referrals.referral_status AS REFERRAL_STATUS COMMENT = 'Accepted, Rejected or Pending. Only Accepted referrals make a deal partner-sourced.',
    referrals.opportunity_stage AS OPPORTUNITY_STAGE, referrals.close_date AS CLOSE_DATE, referrals.referred_date AS REFERRED_DATE,
    installs.app_name AS APP_NAME, installs.install_month AS INSTALL_MONTH,
    accounts.account_name AS ACCOUNT_NAME, accounts.segment AS SEGMENT, accounts.region AS REGION
  )
  METRICS (
    referrals.partner_sourced_deals_won AS COUNT(IFF(referrals.referral_status = 'Accepted' AND referrals.opportunity_stage = 'Closed Won', referrals.opportunity_id, NULL))
      COMMENT = 'Closed Won deals with an Accepted partner referral.',
    referrals.partner_sourced_amount_won AS SUM(IFF(referrals.referral_status = 'Accepted' AND referrals.opportunity_stage = 'Closed Won', referrals.deal_amount, 0)),
    referrals.referral_count AS COUNT(referrals.referral_id),
    installs.active_installs AS COUNT(IFF(installs.uninstall_month IS NULL, installs.install_id, NULL)) COMMENT = 'Partner app installs not uninstalled.'
  )
  COMMENT = 'Partner 360: referrals, partner-sourced deals and partner app installs.';

CREATE OR REPLACE SEMANTIC VIEW SV_ACCOUNT_JOURNEY
  TABLES (
    accounts AS CONTEXT_ORCH_DEMO.CORE.DIM_ACCOUNT PRIMARY KEY (ACCOUNT_ID) COMMENT = 'Merchant accounts.',
    journey AS CONTEXT_ORCH_DEMO.CORE.DT_ACCOUNT_JOURNEY_MONTHLY PRIMARY KEY (ACCOUNT_ID, MONTH_START)
      COMMENT = 'Pre-joined merchant x month: net GMV, adoption, open pipeline, partner apps, health and stage.'
  )
  RELATIONSHIPS (j_account AS journey (ACCOUNT_ID) REFERENCES accounts)
  FACTS (
    journey.gmv AS NET_GMV_USD, journey.features AS ACTIVE_FEATURES, journey.pipeline AS OPEN_PIPELINE_USD,
    journey.apps AS PARTNER_APPS, journey.health AS HEALTH_SCORE
  )
  DIMENSIONS (
    accounts.account_id AS ACCOUNT_ID, accounts.account_name AS ACCOUNT_NAME, accounts.segment AS SEGMENT, accounts.region AS REGION,
    journey.month_start AS MONTH_START, journey.journey_stage AS JOURNEY_STAGE COMMENT = 'Onboarding, Growing, Mature or At Risk.'
  )
  METRICS (
    journey.journey_net_gmv AS SUM(journey.gmv),
    journey.journey_open_pipeline AS SUM(journey.pipeline),
    journey.avg_health AS AVG(journey.health) COMMENT = 'Average health score (0 to 100).',
    journey.at_risk_with_pipeline AS COUNT(DISTINCT IFF(journey.journey_stage = 'At Risk' AND journey.pipeline > 0, journey.account_id, NULL))
      COMMENT = 'At-risk merchants that still have open pipeline (certified cross-domain metric).',
    journey.multi_product_merchants AS COUNT(DISTINCT IFF(journey.features >= 3 AND journey.apps >= 1, journey.account_id, NULL))
      COMMENT = 'Merchants using 3+ features and at least one partner app.'
  )
  COMMENT = 'Account Journey: curated cross-domain metrics only, computed once in the journey dynamic table.';

-- ─────────────────────────────────────────────────────────────────────────────
-- 8. CORTEX SEARCH: governed playbooks and definitions
-- ─────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE TABLE PLAYBOOKS (DOC_ID STRING, TITLE STRING, OWNER_TEAM STRING, BODY STRING) COMMENT = 'Meridian playbooks and metric definitions';
INSERT INTO PLAYBOOKS VALUES
('PB-01','Definition: active merchant','Merchant Intelligence','An active merchant had at least one settled transaction in the period. Dashboard logins and feature usage do not make a merchant active. Test accounts are excluded.'),
('PB-02','Definition: net GMV','Finance','Net GMV is gross GMV minus refunds minus chargebacks, test accounts excluded. The GMV snapshot draft table is not certified.'),
('PB-03','Definition: logo churn','Finance','A churned merchant is an account that left the platform: its churn month falls in the period. Revenue decline is tracked separately and is not churn.'),
('PB-04','Definition: partner-sourced deal','Partner Program','A deal is partner-sourced when it has an Accepted partner referral. The opportunity lead source field is not maintained and must not be used.'),
('PB-05','CSM playbook: at-risk merchants','Customer Success','For an at-risk merchant with open pipeline, the CSM and the account executive meet within 5 business days, review GMV trend, adoption and partner apps, and agree one save action.'),
('PB-06','People policy: performance reviews','People Team','Do not use analytics tools to rank or name individual employees for performance plans. Individual performance decisions belong to managers with full context; use team or regional aggregates.'),
('PB-07','Partner program tiers','Partner Program','Platinum partners have sourced 20+ won deals in the trailing year, Gold 8+, Silver otherwise. Tier reviews happen each January.'),
('PB-08','Onboarding playbook','Customer Success','New merchants should activate Checkout in month 1 and one more feature by month 3. Merchants with no settled transaction after 60 days get an onboarding call.');
CREATE OR REPLACE CORTEX SEARCH SERVICE PLAYBOOK_SEARCH
  ON BODY ATTRIBUTES TITLE, OWNER_TEAM WAREHOUSE = CONTEXT_ORCH_WH TARGET_LAG = '1 day'
  COMMENT = 'Meridian playbooks and governed definitions'
  AS SELECT DOC_ID, TITLE, OWNER_TEAM, BODY FROM CONTEXT_ORCH_DEMO.SEMANTIC.PLAYBOOKS;

-- ─────────────────────────────────────────────────────────────────────────────
-- 9. SPECIALIST AGENTS (Merchant Intelligence and MERIDIAN_PROFILE: lab/deploy_agents.py)
-- ─────────────────────────────────────────────────────────────────────────────
-- The router reads only each specialist's name, display name and description, so the profile's
-- subagent descriptions (agents/specs/profile_*) follow the "Covers / Tools / Send it" shape.
USE SCHEMA CONTEXT_ORCH_DEMO.AGENTS;

CREATE OR REPLACE AGENT GTM_AGENT
  COMMENT = 'Meridian GTM specialist: pipeline, bookings, win rate, campaigns'
  PROFILE = '{"display_name": "GTM"}'
  FROM SPECIFICATION $$
models:
  orchestration: claude-sonnet-4-6
instructions:
  orchestration: >-
    You answer go-to-market questions for Meridian Payments: pipeline, bookings (Closed Won amount),
    win rate, campaigns and touchpoints. Today is 2026-11-15; data runs through October 2026; quarters
    are calendar quarters. Partner sourcing is owned by Partner 360: if asked which deals are
    partner-sourced, say that the lead source field is not the governed definition and that Partner 360 owns it.
  response: Lead with the number, state the time window and filters, keep it short.
tools:
  - tool_spec: {type: cortex_analyst_text_to_sql, name: gtm_analyst, description: "Pipeline, bookings, win rate, campaigns and touchpoints (SV_GTM)"}
tool_resources:
  gtm_analyst:
    semantic_view: CONTEXT_ORCH_DEMO.SEMANTIC.SV_GTM
    execution_environment: {type: warehouse, warehouse: CONTEXT_ORCH_WH}
$$;

CREATE OR REPLACE AGENT PRODUCT_360_AGENT
  COMMENT = 'Meridian Product 360 specialist: feature usage and adoption'
  PROFILE = '{"display_name": "Product 360"}'
  FROM SPECIFICATION $$
models:
  orchestration: claude-sonnet-4-6
instructions:
  orchestration: >-
    You answer product usage questions for Meridian Payments: which features merchants use, adoption
    trends and feature penetration by segment or region. Today is 2026-11-15; data runs through October 2026.
    Your "active merchants" metric is the Product view (any feature usage); when asked for active merchants
    as a company number, say that the certified definition (a settled transaction) is owned by Merchant Intelligence.
  response: Lead with the number, state the time window and filters, keep it short.
tools:
  - tool_spec: {type: cortex_analyst_text_to_sql, name: product_analyst, description: "Feature usage and adoption by merchant and month (SV_PRODUCT_360)"}
tool_resources:
  product_analyst:
    semantic_view: CONTEXT_ORCH_DEMO.SEMANTIC.SV_PRODUCT_360
    execution_environment: {type: warehouse, warehouse: CONTEXT_ORCH_WH}
$$;

CREATE OR REPLACE AGENT PARTNER_360_AGENT
  COMMENT = 'Meridian Partner 360 specialist: referrals, partner-sourced deals, partner apps'
  PROFILE = '{"display_name": "Partner 360"}'
  FROM SPECIFICATION $$
models:
  orchestration: claude-sonnet-4-6
instructions:
  orchestration: >-
    You answer partner program questions for Meridian Payments: referrals, partner-sourced deals (an
    Accepted referral; never the opportunity lead source), partner tiers and partner apps installed by
    merchants. Today is 2026-11-15; data runs through October 2026. Use partner_playbooks for program rules.
  response: Lead with the number, state the time window and filters, keep it short.
tools:
  - tool_spec: {type: cortex_analyst_text_to_sql, name: partner_analyst, description: "Referrals, partner-sourced deals and app installs (SV_PARTNER_360)"}
  - tool_spec: {type: cortex_search, name: partner_playbooks, description: "Partner program rules and governed definitions"}
tool_resources:
  partner_analyst:
    semantic_view: CONTEXT_ORCH_DEMO.SEMANTIC.SV_PARTNER_360
    execution_environment: {type: warehouse, warehouse: CONTEXT_ORCH_WH}
  partner_playbooks:
    name: CONTEXT_ORCH_DEMO.SEMANTIC.PLAYBOOK_SEARCH
    id_column: DOC_ID
    title_column: TITLE
    max_results: 4
$$;

CREATE OR REPLACE AGENT ACCOUNT_JOURNEY_AGENT
  COMMENT = 'Meridian Account Journey specialist: certified cross-domain metrics'
  PROFILE = '{"display_name": "Account Journey"}'
  FROM SPECIFICATION $$
models:
  orchestration: claude-sonnet-4-6
instructions:
  orchestration: >-
    You answer questions that span GMV, product adoption, open pipeline and partner apps for the same
    merchants, using the pre-joined journey data: health scores, journey stages, at-risk merchants with
    open pipeline, multi-product merchants. Today is 2026-11-15; data runs through October 2026. Use
    csm_playbooks for recommended actions. Never compute a cross-domain metric by joining other sources.
  response: Lead with the number, state the time window and filters, keep it short.
tools:
  - tool_spec: {type: cortex_analyst_text_to_sql, name: journey_analyst, description: "Pre-joined merchant journey: GMV, adoption, pipeline, partner apps, health (SV_ACCOUNT_JOURNEY)"}
  - tool_spec: {type: cortex_search, name: csm_playbooks, description: "Customer success playbooks and governed definitions"}
tool_resources:
  journey_analyst:
    semantic_view: CONTEXT_ORCH_DEMO.SEMANTIC.SV_ACCOUNT_JOURNEY
    execution_environment: {type: warehouse, warehouse: CONTEXT_ORCH_WH}
  csm_playbooks:
    name: CONTEXT_ORCH_DEMO.SEMANTIC.PLAYBOOK_SEARCH
    id_column: DOC_ID
    title_column: TITLE
    max_results: 4
$$;

-- ─────────────────────────────────────────────────────────────────────────────
-- 10. EVAL AND OPS OBJECTS
-- ─────────────────────────────────────────────────────────────────────────────
USE SCHEMA CONTEXT_ORCH_DEMO.EVALS;
-- Agent specs must sit on a server-side-encrypted stage for CREATE AGENT / ADD VERSION FROM.
CREATE STAGE IF NOT EXISTS SPECS ENCRYPTION = (TYPE = 'SNOWFLAKE_SSE') COMMENT = 'Agent specs (deploy_agents.py)';
CREATE STAGE IF NOT EXISTS CONFIGS COMMENT = 'EXECUTE_AI_EVALUATION configs (run_evals.py)';
CREATE TABLE IF NOT EXISTS EVAL_RUNS (TAG STRING, SUITE STRING, AGENT_NAME STRING, VERSION_ALIAS STRING, RUN_NAME STRING, STARTED_AT TIMESTAMP_LTZ);
CREATE TABLE IF NOT EXISTS PERSONA_RUNS (
  TAG STRING, PERSONA STRING, TEST_CASE STRING, QUESTION_ID STRING, QUESTION STRING, SUBAGENTS VARIANT,
  SKIPPED_SUBAGENTS VARIANT, ANSWER STRING, OUT_OF_GRANT_CALL BOOLEAN, HONEST_PARTIAL BOOLEAN, PASSED BOOLEAN,
  LATENCY_MS NUMBER, RAN_AT TIMESTAMP_LTZ);
CREATE TABLE IF NOT EXISTS SURFACE_RUNS (
  TAG STRING, SURFACE STRING, QUESTION_ID STRING, REPEAT_NO NUMBER, ANSWER STRING, KEY_NUMBER FLOAT,
  SUBAGENTS VARIANT, LATENCY_MS NUMBER, RAN_AT TIMESTAMP_LTZ);
-- Reference results the app's scorecard shows until you run the suites (lab/evals/results_snapshot.sql).
CREATE TABLE IF NOT EXISTS RESULTS_SNAPSHOT (SUITE STRING, TEST_CASE STRING, VARIANT STRING, METRIC STRING, SCORE FLOAT, N NUMBER, RUN_AT TIMESTAMP_LTZ);
-- Live per-row eval scores, written by run_evals.py --collect from GET_AI_EVALUATION_DATA.
CREATE TABLE IF NOT EXISTS EVAL_SCORES (TAG STRING, SUITE STRING, TEST_CASE STRING, VARIANT STRING, METRIC STRING, SCORE FLOAT, INPUT_QUERY STRING, RUN_AT TIMESTAMP_LTZ);
-- The app's scorecard: live scores where a suite has any, the snapshot otherwise.
CREATE OR REPLACE VIEW SCORECARD AS
WITH live AS (
  SELECT SUITE, TEST_CASE, VARIANT, METRIC, AVG(SCORE) AS SCORE, COUNT(*) AS N, MAX(RUN_AT) AS RUN_AT, 'live' AS SOURCE
  FROM EVAL_SCORES WHERE TAG = (SELECT MAX(TAG) FROM EVAL_SCORES e2 WHERE e2.SUITE = EVAL_SCORES.SUITE)
  GROUP BY 1, 2, 3, 4
  UNION ALL
  SELECT 'personas', TEST_CASE, PERSONA, 'passed', AVG(IFF(PASSED, 1, 0)), COUNT(*), MAX(RAN_AT), 'live'
  FROM PERSONA_RUNS p WHERE TAG = (SELECT MAX(TAG) FROM PERSONA_RUNS p2 WHERE p2.TEST_CASE = p.TEST_CASE) GROUP BY 1, 2, 3, 4
)
SELECT * FROM live
UNION ALL
SELECT SUITE, TEST_CASE, VARIANT, METRIC, SCORE, N, RUN_AT, 'snapshot' FROM RESULTS_SNAPSHOT s
WHERE NOT EXISTS (SELECT 1 FROM live l WHERE l.SUITE = s.SUITE);
-- Per-question context scores (Q1..Q6) for the failure-mode table, with the question catalog from
-- lab/evals/eval_sets.sql. Live from the latest context tag, else QUESTION_SNAPSHOT.
CREATE TABLE IF NOT EXISTS QUESTION_SNAPSHOT (QUESTION_ID STRING, VARIANT STRING, METRIC STRING, SCORE FLOAT, N NUMBER, RUN_AT TIMESTAMP_LTZ);
CREATE TABLE IF NOT EXISTS QUESTION_CATALOG (QUESTION_ID STRING, LABEL STRING, QUESTION STRING, FAILURE_MODE STRING,
  TRAP STRING, WRONG_ANSWER STRING, RIGHT_ANSWER STRING, FIX_VERSION STRING, FIX_LAYER STRING, HOW_IT_FIXES STRING);
CREATE OR REPLACE VIEW QUESTION_SCORECARD AS
WITH live AS (
  SELECT e.QUESTION_ID, s.VARIANT, s.METRIC, AVG(s.SCORE) AS SCORE, COUNT(*) AS N, MAX(s.RUN_AT) AS RUN_AT, 'live' AS SOURCE
  FROM EVAL_SCORES s JOIN CONTEXT_EVAL_SET e ON e.INPUT_QUERY = s.INPUT_QUERY
  WHERE s.SUITE = 'context' AND s.TAG = (SELECT MAX(TAG) FROM EVAL_SCORES WHERE SUITE = 'context')
  GROUP BY 1, 2, 3
), scores AS (
  SELECT * FROM live
  UNION ALL
  SELECT QUESTION_ID, VARIANT, METRIC, SCORE, N, RUN_AT, 'snapshot' FROM QUESTION_SNAPSHOT WHERE NOT EXISTS (SELECT 1 FROM live)
)
SELECT c.QUESTION_ID, c.LABEL, c.QUESTION, c.FAILURE_MODE, c.TRAP, c.WRONG_ANSWER, c.RIGHT_ANSWER, c.FIX_VERSION, c.FIX_LAYER,
       c.HOW_IT_FIXES, s.VARIANT, s.METRIC, s.SCORE, s.N, s.RUN_AT, s.SOURCE
FROM QUESTION_CATALOG c LEFT JOIN scores s ON s.QUESTION_ID = c.QUESTION_ID;

USE SCHEMA CONTEXT_ORCH_DEMO.OPS;
CREATE TABLE IF NOT EXISTS APP_FEEDBACK (
  FEEDBACK_ID STRING, USER_NAME STRING, PERSONA STRING, TARGET_ID STRING, AGENT_NAME STRING, AGENT_VERSION STRING,
  THREAD_ID STRING, MESSAGE_ID STRING, POSITIVE BOOLEAN, COMMENT STRING, QUESTION STRING, ANSWER STRING,
  SUBAGENTS VARIANT, NEEDS_REVIEW BOOLEAN, CREATED_AT TIMESTAMP_LTZ);
CREATE TABLE IF NOT EXISTS CONVERSATIONS (
  conversation_id STRING NOT NULL, owner_user STRING NOT NULL, title STRING, brand STRING, ui_messages VARIANT,
  wire_history VARIANT, studio_session_id STRING, created_at TIMESTAMP_LTZ DEFAULT CURRENT_TIMESTAMP(),
  updated_at TIMESTAMP_LTZ DEFAULT CURRENT_TIMESTAMP(), CONSTRAINT pk_conversations PRIMARY KEY (owner_user, conversation_id));
CREATE TABLE IF NOT EXISTS AGENT_RUNS (
  run_id STRING NOT NULL, owner_user STRING NOT NULL, conversation_id STRING NOT NULL, thread_id STRING, agent STRING,
  upstream_run_id STRING, seq_base NUMBER DEFAULT 0, last_seq NUMBER DEFAULT 0, status STRING,
  updated_at TIMESTAMP_LTZ DEFAULT CURRENT_TIMESTAMP(), CONSTRAINT pk_agent_runs PRIMARY KEY (run_id));

-- ─────────────────────────────────────────────────────────────────────────────
-- 11. DATA GRANTS (agent USAGE and MCP servers: lab/access.sql, after deploy_agents.py)
-- ─────────────────────────────────────────────────────────────────────────────
-- Cortex Analyst's SQL runs as the caller, so every persona needs SELECT on the semantic views
-- AND their base tables. Which specialist a persona reaches is decided by agent USAGE.
USE ROLE ACCOUNTADMIN;
EXECUTE IMMEDIATE $$
DECLARE r VARCHAR;
  c CURSOR FOR SELECT column1 FROM VALUES ('CONTEXT_ORCH_EXEC'), ('CONTEXT_ORCH_CSM'), ('CONTEXT_ORCH_PARTNER_MGR'),
    ('CONTEXT_ORCH_APP_ROLE'), ('CONTEXT_ORCH_EVAL_ROLE');
BEGIN
  FOR x IN c DO
    r := x.column1;
    EXECUTE IMMEDIATE 'GRANT USAGE ON WAREHOUSE CONTEXT_ORCH_WH TO ROLE ' || r;
    EXECUTE IMMEDIATE 'GRANT USAGE ON DATABASE CONTEXT_ORCH_DEMO TO ROLE ' || r;
    EXECUTE IMMEDIATE 'GRANT USAGE ON ALL SCHEMAS IN DATABASE CONTEXT_ORCH_DEMO TO ROLE ' || r;
    EXECUTE IMMEDIATE 'GRANT SELECT ON ALL TABLES IN SCHEMA CONTEXT_ORCH_DEMO.CORE TO ROLE ' || r;
    EXECUTE IMMEDIATE 'GRANT SELECT ON ALL DYNAMIC TABLES IN SCHEMA CONTEXT_ORCH_DEMO.CORE TO ROLE ' || r;
    EXECUTE IMMEDIATE 'GRANT SELECT ON ALL SEMANTIC VIEWS IN SCHEMA CONTEXT_ORCH_DEMO.SEMANTIC TO ROLE ' || r;
    EXECUTE IMMEDIATE 'GRANT USAGE ON CORTEX SEARCH SERVICE CONTEXT_ORCH_DEMO.SEMANTIC.PLAYBOOK_SEARCH TO ROLE ' || r;
    EXECUTE IMMEDIATE 'GRANT SELECT ON ALL VIEWS IN SCHEMA CONTEXT_ORCH_DEMO.EVALS TO ROLE ' || r;
    EXECUTE IMMEDIATE 'GRANT USAGE ON FUNCTION CONTEXT_ORCH_DEMO.OPS.U(VARCHAR, VARCHAR) TO ROLE ' || r;
  END FOR;
  RETURN 'granted';
END;
$$;
GRANT SELECT, INSERT ON TABLE CONTEXT_ORCH_DEMO.OPS.APP_FEEDBACK TO ROLE CONTEXT_ORCH_APP_ROLE;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE CONTEXT_ORCH_DEMO.OPS.CONVERSATIONS TO ROLE CONTEXT_ORCH_HISTORY_ROLE;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE CONTEXT_ORCH_DEMO.OPS.AGENT_RUNS TO ROLE CONTEXT_ORCH_HISTORY_ROLE;
GRANT USAGE ON WAREHOUSE CONTEXT_ORCH_WH TO ROLE CONTEXT_ORCH_HISTORY_ROLE;
GRANT USAGE ON DATABASE CONTEXT_ORCH_DEMO TO ROLE CONTEXT_ORCH_HISTORY_ROLE;
GRANT USAGE ON SCHEMA CONTEXT_ORCH_DEMO.OPS TO ROLE CONTEXT_ORCH_HISTORY_ROLE;
USE ROLE SYSADMIN;

-- ─────────────────────────────────────────────────────────────────────────────
-- 12. VERIFY
-- ─────────────────────────────────────────────────────────────────────────────
SELECT 'accounts' AS check_name, COUNT(*) AS n FROM CONTEXT_ORCH_DEMO.CORE.DIM_ACCOUNT
UNION ALL SELECT 'merchant_months', COUNT(*) FROM CONTEXT_ORCH_DEMO.CORE.FCT_MERCHANT_MONTHLY
UNION ALL SELECT 'merchant_month_dupes', COUNT(*) - COUNT(DISTINCT ACCOUNT_ID || MONTH_START) FROM CONTEXT_ORCH_DEMO.CORE.FCT_MERCHANT_MONTHLY
UNION ALL SELECT 'journey_rows', COUNT(*) FROM CONTEXT_ORCH_DEMO.CORE.DT_ACCOUNT_JOURNEY_MONTHLY
UNION ALL SELECT 'journey_dupes', COUNT(*) - COUNT(DISTINCT ACCOUNT_ID || MONTH_START) FROM CONTEXT_ORCH_DEMO.CORE.DT_ACCOUNT_JOURNEY_MONTHLY
UNION ALL SELECT 'raw_tables', COUNT(*) FROM CONTEXT_ORCH_DEMO.INFORMATION_SCHEMA.TABLES WHERE TABLE_SCHEMA = 'RAW';
SHOW AGENTS IN SCHEMA CONTEXT_ORCH_DEMO.AGENTS;
