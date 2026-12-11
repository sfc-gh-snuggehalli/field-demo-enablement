# Speaker Notes: One Agent, Every Department: RBAC for Cortex Agents

## Account Context Summary

Scenario: Basinview Energy (fictional) runs a layered platform on Snowflake. A governed core (`BASINVIEW_CORE`) holds
the conformed tables, with row access by basin and tag-based masking on commercial values; no end-user role can read
it. A certified layer (`BASINVIEW_CERTIFIED`) serves reference data to everyone. Each department has its own data
product database (`BASINVIEW_DP_FINANCE`, `BASINVIEW_DP_OPERATIONS`) of secure views over the core plus a semantic
view. One agent, `BASINVIEW_AI.AGENTS.FIELD_OPS_ASSISTANT`, carries one Cortex Analyst tool per data product, and is
reachable from Snowsight, the Agents REST API and a managed MCP server for an external assistant app. Every number
in the deck and in these notes comes from a recorded run (`./demo.sh record --yes`, `./demo.sh build --yes`).

---

## Slide 1: Hero

**Talking Points:**
- One agent serves every department. Snowflake decides which tools, rows and values each person gets, using the
  grants and policies that already govern the data.
- No new row access policies were added for the agent, and there is no agent copy per department.
- All 13 access scenarios in the replay report were recorded from real runs and match their expected outcome.

**Presenter Notes:**
- Frame the session around three questions the audience usually brings: can one agent limit data per department,
  can its SQL name the department's views, and why did an agent once query a table its user couldn't.
- The "2 ways in" stat is REST and MCP from an external app; Snowsight/CoWork is a third surface.

**References:**
- https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-agents-setup

---

## Slide 2: The Problem

**Talking Points:**
- Departments read the same core tables through their own views, and row and column security sit on the core, so
  two departments can see different rows of the same table.
- A shared agent raises the fear of leaking across departments, and the usual workaround, one agent per
  department, multiplies testing and drift.
- People want to see the SQL in terms they know: their department's views.
- The sharpest worry: an agent appeared to query a core table its user had no grant on.

**Presenter Notes:**
- Don't answer the last point yet. Slide 9 shows exactly when it happens and why it isn't a bypass.

**References:**
- https://docs.snowflake.com/en/user-guide/security-access-control-overview

---

## Slide 3: Architecture

**Talking Points:**
- Top to bottom: a person (or an external app acting for them) calls the agent over REST, MCP or Snowsight.
- Before the model plans, Snowflake checks which Analyst tools the caller's role can use.
- Each tool is one semantic view, each semantic view sits on one data product's secure views, and those views read
  the governed core.
- The core's row access and masking policies evaluate the caller's roles on every path. Query and access history
  record who ran what.

**Presenter Notes:**
- The replay report's Architecture page has the same diagram with every component clickable (objects, grants,
  gotchas) and the enforcement boundary marked. Switch to it if the room wants detail.
- Agents and the MCP server are owned by `BASINVIEW_AI_ADMIN`, which holds no data access.

**References:**
- https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-agents-manage
- https://docs.snowflake.com/en/user-guide/views-semantic/overview

---

## Slide 4: Layers

**Talking Points:**
- One database per layer, so grants and ownership line up with the layer boundaries.
- Each layer has a database role as its access role. Department roles get `CONSUMER` of their own data product and
  of the certified layer. No department role gets `CORE_READER`.
- Schemas use managed access, so only the schema owner grants on the objects in them.

**Presenter Notes:**
- `CORE_READER` goes to the data product owner roles (their secure views must read the core) and to platform
  analysts. The notebook's Section 2 CHECK proves no department role holds it.
- Contractors get the certified layer but no agent access.

**References:**
- https://docs.snowflake.com/en/sql-reference/sql/create-database-role
- https://docs.snowflake.com/en/user-guide/security-access-control-configure

---

## Slide 5: Role model

**Talking Points:**
- Three kinds of role: owner roles own objects and nobody signs in with them; access roles (database roles) hold the
  object grants; functional roles are what people get.
- The grant chain on the slide is the whole Finance path: semantic view and views to the Finance access role, the
  access role to the Finance analyst role, the role to Fiona.
- People are `TYPE = PERSON` users with an IdP login name, so External OAuth can map tokens to them.

**Presenter Notes:**
- USERADMIN creates users and roles and SECURITYADMIN builds the hierarchy; ACCOUNTADMIN is used only for account
  privileges (APPLY policy/tag, Cortex database roles).
- The report's Role model page draws this graph from SHOW GRANTS at record time.

**References:**
- https://docs.snowflake.com/en/user-guide/security-access-control-considerations
- https://docs.snowflake.com/en/user-guide/security-access-control-overview

---

## Slide 6: Permission flow

**Talking Points:**
- Six checks, in order. The token picks the user and role. USAGE on the agent lets the run start. SELECT on each
  tool's semantic view decides which tools survive. The generated SQL runs on the caller's grants against the
  semantic view's base objects. Policies evaluate the caller's active roles. Audit records it all.
- Step 3 happens before the model sees anything: a dropped tool doesn't exist for that run.

**Presenter Notes:**
- Step 4 is the subtle one and it's verified, not inferred: through an agent, Cortex Analyst runs as "agentic
  analyst", generating `WITH __t AS (SELECT ... FROM <base object>) ...` and executing it with the caller's
  privileges. A caller without a grant on the base object gets `SQL_OBJECT_NOT_FOUND_OR_AUTH`, and the agent is
  instructed not to substitute other data.
- The tool pre-check covers the semantic view, not its base objects (documented); base objects are checked when the
  SQL runs.

**References:**
- https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-agents-inaccessible-tool-handling
- https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-agents-setup

---

## Slide 7: Department data

**Talking Points:**
- Same question, two departments. Fiona gets maintenance spend by basin for Q3 2026: South $1,852,264 and North
  $1,666,906. Omar's run drops the Finance tool, and the agent tells him he needs the Finance data product.
- Same production question, two basins. Omar sees 38,829 barrels for the North; Sofia sees 59,039 for the South.
  Same agent, same tool, same SQL.
- So the answer to "can one agent limit data by department without new row security" is yes: the data product
  grants pick the tools and the existing core policy picks the rows.

**Presenter Notes:**
- The Operations view has no basin filter at all; filtering is entirely the core row access policy.
- The warning code is 399569 (`TOOL_NOT_ACCESSIBLE`). With `tool_not_accessible: reject` the whole run would fail
  instead.

**References:**
- https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-agents-inaccessible-tool-handling
- https://docs.snowflake.com/en/user-guide/security-row-intro

---

## Slide 8: Department SQL

**Talking Points:**
- This is the SQL from Fiona's recorded run. It reads `BASINVIEW_DP_FINANCE.ANALYTICS.MAINTENANCE_COST_V`, the view
  Fiona is granted, not the core table.
- That happens because the semantic view's logical tables are the Finance views. Point the semantic view at the
  department's views and the SQL follows.
- Audit still sees the whole picture: ACCESS_HISTORY records the view as the direct object and the core table as the
  base object.

**Presenter Notes:**
- If someone asks to "rename" core tables in displayed SQL without changing the semantic view, the answer is that the
  SQL shows the semantic view's real base objects; building the semantic view on department views is the supported
  way to get department names.
- `./demo.sh record --enrich` adds the ACCESS_HISTORY base objects to the report (ACCOUNT_USAGE lags).

**References:**
- https://docs.snowflake.com/en/user-guide/views-semantic/overview
- https://docs.snowflake.com/en/sql-reference/account-usage/access_history

---

## Slide 9: Core-backed views

**Talking Points:**
- `SV_CORE_DIRECT` sits straight on the core tables and every employee has SELECT on it, with no table grants.
- Queried directly with `SEMANTIC_VIEW()`, it behaves like a view: Omar's query runs, North only, cost masked.
- Through the agent, the same semantic view generates SQL against the core tables and runs it as Omar, and it is
  denied.
- Dana also holds a core analyst role. With secondary roles off she is denied too. With `DEFAULT_SECONDARY_ROLES =
  ('ALL')` her core analyst role is active, so the agent's SQL reads the core and succeeds. Rows widen to both basins
  and cost stays masked.
- So when an agent "reaches a core table", look for a role the user also holds, active as a secondary role.

**Presenter Notes:**
- QUERY_HISTORY.ROLE_NAME shows only the primary role (`BASINVIEW_OPS_ENGINEER_NORTH` for Dana either way);
  SECONDARY_ROLE_STATS in ACCOUNT_USAGE.QUERY_HISTORY shows the secondary roles. Easy to misread as a bypass.
- Testing as an admin hides all of this: an admin session usually has secondary roles ALL and sees through policies.
- A role-restricted programmatic access token doesn't activate secondary roles (documented).

**References:**
- https://docs.snowflake.com/en/user-guide/views-semantic/querying
- https://docs.snowflake.com/en/sql-reference/sql/use-secondary-roles
- https://docs.snowflake.com/en/sql-reference/account-usage/query_history

---

## Slide 10: Policies

**Talking Points:**
- The row access policy checks an entitlement table with `IS_ROLE_IN_SESSION`, so it covers every role active in the
  agent's session, and denies by default.
- Masking is tag-based on the base columns, so every view, semantic view and agent query inherits it.
- Write policies for the whole session: `IS_ROLE_IN_SESSION` instead of `CURRENT_ROLE()`, `OR` instead of `CASE`
  chains, and an explicit decision on secondary roles for agent users.

**Presenter Notes:**
- Tags can't be set on semantic view attributes; set them on the base table columns (documented).
- Policies are evaluated with the policy owner's rights, so callers don't need access to the entitlement table.

**References:**
- https://docs.snowflake.com/en/sql-reference/functions/is_role_in_session
- https://docs.snowflake.com/en/user-guide/tag-based-masking-policies
- https://docs.snowflake.com/en/user-guide/security-row-intro

---

## Slide 11: One vs many agents

**Talking Points:**
- Separating data is not a reason to copy agents: the agent copy adds no protection the grants and policies don't
  already give.
- One agent means one place to change instructions and one evaluation set, and cross-department users get all their
  tools at once.
- Choose separate agents when instructions, models or audiences genuinely differ.

**Presenter Notes:**
- Since September 2026, runs proceed when some tools are inaccessible (`accept` is the default). `reject` fails the
  run with every missing tool listed; `legacy` fails at the first one.

**References:**
- https://docs.snowflake.com/en/release-notes/bcr-bundles/un-bundled/bcr-2425
- https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-agents-inaccessible-tool-handling

---

## Slide 12: One front door

**Talking Points:**
- The same governance works one level up. A profile is an agent with an agent router; it routes each question to a
  domain agent (Finance, Operations), and the intranet app calls just that one tool over MCP.
- Before routing, Snowflake checks USAGE on each domain agent for the caller and drops the ones they can't use
  (warning 399569). Fiona's run dropped Operations and went to Finance; Omar's spend question had nowhere to go, so the
  profile told him which domain he needs.
- The domain agent runs as the caller, so its SQL, rows and masking are exactly what the shared agent returns.

**Presenter Notes:**
- Grant USAGE on each domain agent with the same department role that holds its data product (here through
  `BASINVIEW_AI.FINANCE_AGENT_USER` / `OPERATIONS_AGENT_USER`), and USAGE on the profile to everyone.
- Router subagent entries need name, display_name, description and source; every user can read the descriptions
  (they appear in refusals), so describe the domain, never who may use it.
- Over MCP the router returns its tables with query ids, not SQL text; the SQL is in query history under the
  caller's user and role.

**References:**
- https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-agents-inaccessible-tool-handling
- https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-agents-mcp

---

## Slide 13: External app

**Talking Points:**
- The external assistant app should pass each user's own token through. Snowflake validates it with External OAuth,
  maps the `upn` claim to the user's LOGIN_NAME and runs the agent as that person.
- Two ways in, same governance: the Agents REST API or the managed MCP server, which exposes only the agent.
  Fiona's run over MCP returned the same rows as over REST.
- The pattern to avoid: a shared service account. It accumulates every department's roles, so Omar's question came
  back with Finance spend, and history named the service account, not Omar.

**Presenter Notes:**
- `lab/external_oauth.sql` is a placeholder-guarded Entra ID template. `lab/external_app.py` is the relay; in the lab
  it signs a key-pair JWT for the persona (same request shape, token type `KEYPAIR_JWT`).
- MCP lists three async helper tools next to the agent tool (`ASYNC_AGENT_RUN_STATUS`, `AGENT_RUN_RESULT`,
  `ASYNC_AGENT_RUN_CANCEL`) for runs longer than a client's call timeout.
- `CREATE OR REPLACE MCP SERVER` drops its grants; keep the grants in the same script.

**References:**
- https://docs.snowflake.com/en/developer-guide/cortex-ai-cookbook/oauth-token-passthrough
- https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-agents-mcp
- https://docs.snowflake.com/en/user-guide/oauth-ext-overview

---

## Slide 14: Live replay

**Talking Points:**
- The replay report shows every path as it actually ran: pick a scenario, press Play, and the diagram lights each
  step with the request, warnings, SQL, rows and roles.
- `./demo.sh live` serves the same report with a Run live button that streams a scenario from the agent right now.

**Presenter Notes:**
- The recorder fails if any scenario's outcome differs from its expectation, so the report can't show an outcome
  the account didn't produce.
- Live runs take 6-16 s each; the recording is the fallback.

**References:**
- https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-agents-setup

---

## Slide 15: Best practices

**Talking Points:**
- Semantic views as data products, one agent with a tool per product, treat a semantic view grant as narrower than a
  table grant, control secondary roles, pass the person through from external apps, and test as the persona.

**Presenter Notes:**
- The report's Best practices page adds: database roles as access roles, managed access, nothing to PUBLIC, and
  re-granting in the same script after `CREATE OR REPLACE`.

**References:**
- https://docs.snowflake.com/en/user-guide/security-access-control-considerations

---

## Slide 16: Next Steps

**Talking Points:**
- Map each department view to the core tables behind it; that list is the department's semantic view.
- Run the lab in your account, review secondary roles for agent users, and wire the external app with External OAuth.

**Presenter Notes:**
- Offer the module: `./demo.sh setup -c <connection>`, `build --yes`, `record --yes`, then the report.

**References:**
- https://docs.snowflake.com/en/developer-guide/cortex-ai-cookbook/oauth-token-passthrough
