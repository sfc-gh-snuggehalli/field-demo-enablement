-- =============================================================================
-- One Agent, Every Department: why can this person reach this table?
-- =============================================================================
-- Run when someone reports that an agent returned data from a table the user
-- "doesn't have access to". Set the two variables, then run each step.
-- Needs a role that can read SNOWFLAKE.ACCOUNT_USAGE (ACCOUNTADMIN, or a role
-- with the GOVERNANCE_VIEWER / SECURITY_VIEWER database roles).
-- ACCOUNT_USAGE grant views lag up to about 2 hours and query/access history
-- up to 3 hours; step 1 and the INFORMATION_SCHEMA query in step 4 are live.
-- =============================================================================

SET user_name  = 'BASINVIEW_DANA';
SET table_name = 'BASINVIEW_CORE.COST.WORK_ORDER';

USE ROLE ACCOUNTADMIN;

-- 1. Session defaults: an agent run uses the default role (or the token's role)
--    plus every granted role when DEFAULT_SECONDARY_ROLES is ('ALL').
DESCRIBE USER IDENTIFIER($user_name);
SELECT "property", "value" FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()))
WHERE "property" IN ('DEFAULT_ROLE', 'DEFAULT_SECONDARY_ROLES', 'LOGIN_NAME', 'TYPE');

-- 2. Every role the user holds, directly or inherited, and the path to it.
WITH RECURSIVE user_roles AS (
  SELECT role AS role_name, role::VARCHAR AS path
  FROM SNOWFLAKE.ACCOUNT_USAGE.GRANTS_TO_USERS
  WHERE grantee_name = $user_name AND deleted_on IS NULL
  UNION ALL
  SELECT g.name, ur.path || ' > ' || g.name
  FROM user_roles ur
  JOIN SNOWFLAKE.ACCOUNT_USAGE.GRANTS_TO_ROLES g
    ON g.grantee_name = ur.role_name AND g.granted_on = 'ROLE' AND g.privilege = 'USAGE' AND g.deleted_on IS NULL
)
SELECT DISTINCT role_name, path FROM user_roles ORDER BY path;

-- 3. Which of those roles (account roles or database roles in their tree)
--    hold SELECT on the table, and through which path.
WITH RECURSIVE user_roles AS (
  SELECT role AS role_name, 'ROLE' AS kind, role::VARCHAR AS path
  FROM SNOWFLAKE.ACCOUNT_USAGE.GRANTS_TO_USERS
  WHERE grantee_name = $user_name AND deleted_on IS NULL
  UNION ALL
  SELECT CASE WHEN g.granted_on = 'DATABASE_ROLE' THEN g.table_catalog || '.' || g.name ELSE g.name END,
         g.granted_on, ur.path || ' > ' || g.name
  FROM user_roles ur
  JOIN SNOWFLAKE.ACCOUNT_USAGE.GRANTS_TO_ROLES g
    ON g.grantee_name = ur.role_name AND g.granted_on IN ('ROLE', 'DATABASE_ROLE')
   AND g.privilege = 'USAGE' AND g.deleted_on IS NULL
)
SELECT ur.path, g.privilege, g.granted_on, g.table_catalog || '.' || g.table_schema || '.' || g.name AS object
FROM user_roles ur
JOIN SNOWFLAKE.ACCOUNT_USAGE.GRANTS_TO_ROLES g
  ON (g.grantee_name = ur.role_name OR g.table_catalog || '.' || g.grantee_name = ur.role_name)
 AND g.deleted_on IS NULL AND g.privilege IN ('SELECT', 'OWNERSHIP')
 AND g.table_catalog || '.' || g.table_schema || '.' || g.name = $table_name;
-- No rows: no role the user holds can read the table, so an agent run as this
-- user can't either (check step 4: the data came through a view or a shared account).

-- 4. What the agent actually ran as this user, and with which roles.
--    Live (no secondary role detail):
SELECT start_time, role_name, agent_type, execution_status, LEFT(query_text, 200) AS query_text
FROM TABLE(SNOWFLAKE.INFORMATION_SCHEMA.QUERY_HISTORY_BY_USER(USER_NAME => $user_name, RESULT_LIMIT => 200))
WHERE agent_type IS NOT NULL AND CONTAINS(UPPER(query_text), SPLIT_PART($table_name, '.', 3))
ORDER BY start_time DESC LIMIT 20;

--    With secondary roles and the base objects read through views (lags):
SELECT q.start_time, q.role_name, q.secondary_role_stats, q.agent_type,
       ARRAY_AGG(DISTINCT d.value:objectName::STRING) AS direct_objects,
       ARRAY_AGG(DISTINCT b.value:objectName::STRING) AS base_objects
FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY q
JOIN SNOWFLAKE.ACCOUNT_USAGE.ACCESS_HISTORY a ON a.query_id = q.query_id,
     LATERAL FLATTEN(input => a.direct_objects_accessed) d,
     LATERAL FLATTEN(input => a.base_objects_accessed) b
WHERE q.user_name = $user_name AND q.agent_type IS NOT NULL
  AND q.start_time > DATEADD(day, -7, CURRENT_TIMESTAMP())
GROUP BY 1, 2, 3, 4
HAVING ARRAY_CONTAINS($table_name::VARIANT, ARRAY_AGG(DISTINCT b.value:objectName::STRING))
ORDER BY q.start_time DESC LIMIT 20;

--    SECONDARY_ROLE_STATS lists role ids; name them:
SELECT q.query_id, q.start_time, q.role_name AS primary_role, ARRAY_AGG(r.name) AS secondary_roles
FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY q,
     LATERAL FLATTEN(input => PARSE_JSON(q.secondary_role_stats):roleIds) s
JOIN SNOWFLAKE.ACCOUNT_USAGE.ROLES r ON r.role_id = s.value::NUMBER
WHERE q.user_name = $user_name AND q.agent_type IS NOT NULL
  AND q.start_time > DATEADD(day, -7, CURRENT_TIMESTAMP())
  AND CONTAINS(UPPER(q.query_text), SPLIT_PART($table_name, '.', 3))
GROUP BY 1, 2, 3
ORDER BY q.start_time DESC LIMIT 20;
--   direct object = the table itself      -> a role from step 3 granted it (check SECONDARY_ROLE_STATS)
--   direct object = a view or data product -> the view's owner reads the table; the person only needs
--                                              the view. That is the data product pattern working.
--   user is a shared service account       -> the app is not passing the person's identity through.
