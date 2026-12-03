-- Seeds analyst query history so Cortex Sense learns how the teams actually answer partner-sourcing
-- questions: always from FCT_PARTNER_REFERRAL (Accepted), never from FCT_OPPORTUNITY.LEAD_SOURCE.
-- Run it six times (lab/sense/README.md), then wait ~45 minutes for ACCOUNT_USAGE before a
-- Sense build so the pattern reads as a habit, not a one-off.
USE ROLE SYSADMIN;
USE WAREHOUSE CONTEXT_ORCH_WH;
USE SCHEMA CONTEXT_ORCH_DEMO.CORE;
-- partner-sourced closed-won deals by month
SELECT DATE_TRUNC('month', r.CLOSE_DATE) AS close_month, COUNT(*) AS partner_sourced_deals, SUM(r.DEAL_AMOUNT_USD) AS amount
FROM FCT_PARTNER_REFERRAL r WHERE r.REFERRAL_STATUS = 'Accepted' AND r.OPPORTUNITY_STAGE = 'Closed Won' GROUP BY 1 ORDER BY 1;
-- partner-sourced deals won last month with merchant and partner
SELECT o.OPPORTUNITY_ID, a.ACCOUNT_NAME, p.PARTNER_NAME, o.AMOUNT_USD, o.CLOSE_DATE
FROM FCT_OPPORTUNITY o JOIN FCT_PARTNER_REFERRAL r ON r.OPPORTUNITY_ID = o.OPPORTUNITY_ID AND r.REFERRAL_STATUS = 'Accepted'
JOIN DIM_ACCOUNT a ON a.ACCOUNT_ID = o.ACCOUNT_ID JOIN DIM_PARTNER p ON p.PARTNER_ID = r.PARTNER_ID
WHERE o.STAGE = 'Closed Won' AND o.CLOSE_DATE BETWEEN '2026-10-01' AND '2026-10-31';
-- partner-sourced share of new-logo wins by quarter
SELECT DATE_TRUNC('quarter', o.CLOSE_DATE) AS q,
       COUNT_IF(r.REFERRAL_STATUS = 'Accepted') / NULLIF(COUNT(*), 0) AS partner_share
FROM FCT_OPPORTUNITY o LEFT JOIN FCT_PARTNER_REFERRAL r ON r.OPPORTUNITY_ID = o.OPPORTUNITY_ID
WHERE o.STAGE = 'Closed Won' AND o.OPPORTUNITY_TYPE = 'New Logo' GROUP BY 1 ORDER BY 1;
-- open partner-sourced pipeline by partner tier
SELECT p.PARTNER_TIER, SUM(o.AMOUNT_USD) AS partner_pipeline
FROM FCT_OPPORTUNITY o JOIN FCT_PARTNER_REFERRAL r ON r.OPPORTUNITY_ID = o.OPPORTUNITY_ID AND r.REFERRAL_STATUS = 'Accepted'
JOIN DIM_PARTNER p ON p.PARTNER_ID = r.PARTNER_ID WHERE o.STAGE IN ('Discovery', 'Proposal') GROUP BY 1 ORDER BY 2 DESC;
