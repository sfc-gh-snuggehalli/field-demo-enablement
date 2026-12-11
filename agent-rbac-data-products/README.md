# One Agent, Every Department: RBAC for Cortex Agents

[View Presentation](https://sfc-gh-snuggehalli.github.io/field-demo-enablement/agent-rbac-data-products/presentations/agent-rbac-data-products.html) · [View Replay Report](https://sfc-gh-snuggehalli.github.io/field-demo-enablement/agent-rbac-data-products/report/index.html)

One Cortex Agent serves every department of a layered data platform, and Snowflake decides what each person gets.
Basinview Energy (fictional) has a governed core that no end user can read, certified reference data for everyone,
and a data product per department (secure views plus a semantic view). The agent carries one Cortex Analyst tool per
data product. Grants decide which tools each caller keeps, the SQL those tools generate runs with the caller's
privileges, and the core's row access and masking policies follow the caller through every view, semantic view and
agent query. An external assistant app reaches the same agent over the REST API or a managed MCP server with each
person's own identity.

Everything the deck and report show was recorded from real runs as each person, and the lab proves it again in your
account.

## Audience

Data platform, security and governance teams, and the AI teams building assistants on Snowflake.

## Topics Covered

- A layered platform with one database per layer, managed-access schemas, owner roles, database roles as access
  roles and functional roles for people
- Semantic views as department data products, built on secure views, so the agent's SQL names the department's views
- One agent for every department: `tool_not_accessible: accept`, warning 399569, and when to use `reject`
- One front door: a profile (agent router) over domain agents, where each person is only routed to the domains
  they're granted, exposed to an external app over MCP
- How Cortex Analyst SQL runs through an agent: on the caller's privileges against the semantic view's base objects
- Row access with `IS_ROLE_IN_SESSION` and an entitlement table; tag-based masking on base columns
- Secondary roles: why an agent can seem to reach a table its user "can't" query
- External assistant apps: token passthrough with External OAuth, REST vs managed MCP, and the shared-account pattern to avoid
- Auditing agent queries: QUERY_HISTORY (user, role, agent type), ACCESS_HISTORY (base objects)

## Contents

| File | Description |
|------|-------------|
| `presentations/agent-rbac-data-products.html` | Slide deck (16 slides) |
| `presentations/agent-rbac-data-products-speaker-notes.md` | Per-slide speaker notes with talking points, presenter notes, and references |
| `demo_script.md` | Timed run of show for the live talk (25 min): pre-flight, segments, cuts, recovery, Q&A |
| `report/index.html` | Replay report: architecture, live replay of 13 recorded scenarios, role model, security checks, best practices |
| `report/data.js` | The recording the report plays (written by `lab/record.py`) |
| `demo.sh` | One script for setup, notebook build, recording, live runs and teardown |
| `pyproject.toml`, `uv.lock` | Local Python environment (lab, notebook, recorder, Snowflake CLI), managed by uv |
| `lab/bootstrap.sql` | Account-level objects: roles and hierarchy, warehouse, layer databases, persona users |
| `lab/setup.sql` | Layers, data, policies and tags, data product views, semantic views, agents, MCP server, grants |
| `lab/external_oauth.sql` | Optional External OAuth (Entra ID) template for the external app; not run by default |
| `lab/cleanup.sql` | Tear everything down to start fresh |
| `lab/diagnose_access.sql` | Why can this person reach this table? Roles, grant paths, agent queries, secondary roles |
| `lab/agent-rbac-lab.ipynb` | Hands-on lab notebook (11 sections, about 6 minutes of agent calls) |
| `lab/basinview.py` | Persona key-pair auth, agent REST and MCP clients, run summaries |
| `lab/scenarios.yaml` | The 13 replay scenarios and their expected outcomes |
| `lab/record.py`, `lab/replay_steps.py` | Recorder and the step builder shared with the live server |
| `lab/live_server.py` | Serves the report locally with live runs |
| `lab/ask.py`, `lab/external_app.py` | One question as a persona; the external app's token-passthrough relay |

## Hands-On Lab

The notebook signs in as each person (Fiona in Finance, Omar and Sofia in Operations North and South, Dana who also
holds a core analyst role) and proves, one CHECK at a time, what they can query directly, what the agent returns for
each of them over REST and MCP, why a core-backed semantic view doesn't open the core, how secondary roles change
that, and that every query is attributed to the person.

### Prerequisites

- A Snowflake account (Enterprise edition or higher, for row access and masking policies) with Cortex Agents and
  `claude-sonnet-4-6` available (directly or through cross-region inference)
- A user that can assume USERADMIN, SECURITYADMIN, SYSADMIN and ACCOUNTADMIN (`lab/bootstrap.sql` uses each for its
  part)
- [uv](https://docs.astral.sh/uv/) (`brew install uv`), `openssl`, and a Snowflake CLI connection (see Connection)

### Connection

Use an OAuth connection with a refresh token so neither the CLI nor Python prompts again after the first sign-in
(the refresh token lasts as long as the account's refresh-token validity, typically 90 days). Add an entry to
`~/.snowflake/config.toml`:

```toml
[connections.basinview]
account = "<org>-<account>"
user = "<your user>"
role = "SYSADMIN"
warehouse = "<any warehouse>"
authenticator = "oauth_authorization_code"
oauth_client_id = "LOCAL_APPLICATION"      # required for the Python connector
oauth_scope = "refresh_token session:role:SYSADMIN"
oauth_enable_refresh_token = true
client_store_temporary_credential = true
```

`demo.sh setup` checks that Python can connect with it and stops with this hint if `oauth_client_id` is missing.
The lab uses no programmatic access tokens. Personas sign in with key pairs that `demo.sh` generates under
`~/.snowflake/keys` (mode 600), registers on each persona user, and deletes on teardown.

### Quick start

```bash
./demo.sh setup -c basinview   # roles, layers, policies, semantic views, agents, MCP server, persona keys
./demo.sh build --yes          # the lab notebook, headless; prints 11 CHECK lines
./demo.sh record --yes         # 13 replay scenarios through the agent -> report/data.js
./demo.sh live                 # the report with live runs at http://127.0.0.1:8765/#replay
./demo.sh teardown --yes       # drop everything
```

`setup` is safe to re-run. Other commands:

```bash
./demo.sh ask omar "What was oil production by basin in October 2026?"
./demo.sh ask fiona --via mcp "What was total maintenance spend by basin in Q3 2026?"
./demo.sh ask dana --agent direct "Maintenance cost by basin in Q3 2026?"
./demo.sh record --only omar-spend   # re-record one scenario
./demo.sh record --enrich            # a few hours later: add ACCESS_HISTORY base objects to the report
./demo.sh notebook                   # open the notebook in JupyterLab
```

### Set up with Cortex Code

Open this repository in Cortex Code and paste:

```text
Set up the One Agent, Every Department lab in the agent-rbac-data-products folder on my Snowflake account.
1. If uv is not installed, ask me before installing it (brew install uv).
2. Run ./demo.sh --help, then ./demo.sh setup. Add </dev/null to every demo.sh command
   so it never waits for typed input. When it stops and names a flag (such as
   -c <connection>), show me the options it printed (point out the connection marked
   is_default), ask me which to use, and re-run with that flag. If it says Python could not
   connect, show me the README's Connection section and help me add oauth_client_id to
   that connection. If I have no Snowflake CLI connection, help me create one.
3. Judge progress by the lines starting with ==>, CHECK or ERROR: (SQL output goes to .logs/).
   If it seems stuck on sign-in, tell me to finish the browser sign-in, then re-run the
   same command.
4. When setup prints Done, ask me before running ./demo.sh build --yes and
   ./demo.sh record --yes (both call the agent and spend credits); when each finishes,
   show me every CHECK line it printed.
5. Then start ./demo.sh live in the background and give me the URL it prints.
Do not run teardown unless I ask.
```

### Manual setup

Run `lab/bootstrap.sql`, then `lab/setup.sql`, in your Snowflake account. They create:

- Roles: owner roles (`BASINVIEW_PLATFORM_ADMIN`, `BASINVIEW_DP_FINANCE_OWNER`, `BASINVIEW_DP_OPS_OWNER`,
  `BASINVIEW_AI_ADMIN`), functional roles (`BASINVIEW_EMPLOYEE`, `BASINVIEW_FINANCE_ANALYST`,
  `BASINVIEW_OPS_ENGINEER_NORTH`, `BASINVIEW_OPS_ENGINEER_SOUTH`, `BASINVIEW_CORE_ANALYST`, `BASINVIEW_CONTRACTOR`,
  `BASINVIEW_APP_SERVICE`), all rolled up to SYSADMIN
- Persona users: `BASINVIEW_FIONA`, `BASINVIEW_OMAR`, `BASINVIEW_SOFIA`, `BASINVIEW_DANA`, `BASINVIEW_CASEY`
  (`TYPE = PERSON`) and `BASINVIEW_APP_SVC` (`TYPE = SERVICE`)
- Warehouse `BASINVIEW_WH` (XSMALL)
- `BASINVIEW_CORE`: sites, equipment, monthly production, work orders, vendor contracts; row access policy
  `BASIN_ACCESS`, tag `DATA_SENSITIVITY` with masking policy `COMMERCIAL_NUMBER_MASK`; core-backed semantic view
  `SV_CORE_DIRECT`; database roles `CORE_READER`, `SEMANTIC_CONSUMER`
- `BASINVIEW_CERTIFIED`: certified site and equipment views, `SV_ASSET_REFERENCE`, database role `CONSUMER`
- `BASINVIEW_DP_FINANCE` and `BASINVIEW_DP_OPERATIONS`: secure views, `SV_FINANCE` / `SV_OPERATIONS`, database role
  `CONSUMER` each
- `BASINVIEW_AI.AGENTS`: agents `FIELD_OPS_ASSISTANT` and `FIELD_OPS_ASSISTANT_DIRECT`; domain agents
  `FINANCE_AGENT` and `OPERATIONS_AGENT` behind the profile `BASINVIEW_ASSIST`; MCP server `FIELD_OPS_MCP`
  (tools `basinview_assist` and `field_ops_assistant`); database roles `AGENT_USER`, `FINANCE_AGENT_USER`,
  `OPERATIONS_AGENT_USER`

Persona key pairs and the notebook need the local environment (`./demo.sh setup`).

### Lab Sections

1. **Connect**: your admin session for inspection only; persona sessions with key-pair JWTs
2. **Layers and access roles**: no department role holds `CORE_READER`
3. **Direct SQL as each person**: core denied; Operations view filtered to each basin by the core policy
4. **A semantic view queried directly**: `SEMANTIC_VIEW(SV_CORE_DIRECT ...)` runs for Omar, North only, cost masked
5. **One agent, every department**: Fiona's Finance tool and SQL on the Finance views; Omar's Finance tool dropped
6. **Policies flow down to the agent**: Omar North, Sofia South, same tool and SQL
7. **The core-backed semantic view through the agent**: denied on Omar's privileges
8. **Secondary roles**: Dana off (denied) vs ALL (core read, both basins, cost masked)
9. **The external assistant app**: MCP matches REST for Fiona; a shared service account leaks Finance data
10. **Every query is attributable**: user, role and agent type in query history
11. **One front door**: the profile routes Fiona to Finance (Operations dropped) and Omar over MCP to Operations
    (North only); Omar's spend question finds no Finance agent

### Run in Snowflake (Workspaces / Git)

The SQL runs anywhere: Snowsight → **Projects → Workspaces → Create Workspace from Git repository**, pointing at
`https://github.com/sfc-gh-snuggehalli/field-demo-enablement`, then run `agent-rbac-data-products/lab/bootstrap.sql`
and `lab/setup.sql`. Try the agent in **AI & ML → Agents → Field Ops Assistant**. Keep in mind that your own
Snowsight session usually has secondary roles ALL, so it shows more than any persona: the notebook, `./demo.sh ask`
and the report sign in as each persona instead, which is why the lab itself runs locally.

### One front door: a profile over domain agents

Two designs give one agent to every department, and both are built and recorded here:

1. **One shared agent** (`FIELD_OPS_ASSISTANT`) with one Analyst tool per data product. Tools the caller can't use
   are dropped before the model plans.
2. **A profile over domain agents** (`BASINVIEW_ASSIST` routing to `FINANCE_AGENT` and `OPERATIONS_AGENT`). USAGE on
   each domain agent is granted with the department role, so the router only sees the domain agents the caller
   may use; the others are dropped with warning 399569 before routing. Each domain agent runs as the caller, so its
   SQL, rows and masking match the shared agent exactly. The MCP server exposes the profile as `basinview_assist`,
   which is the one tool an intranet assistant needs.

```bash
./demo.sh ask fiona --agent assist "What was total maintenance spend by basin in Q3 2026?"
./demo.sh ask omar --agent assist "What was total maintenance spend by basin in Q3 2026?"   # Finance dropped
```

### Diagnose "the agent read a table I can't read"

`lab/diagnose_access.sql` takes a user and a table and shows the user's default and secondary roles, every role they
hold with its path, which of those roles grant SELECT on the table, and the agent's queries on it with the
secondary roles that were active. Run it with `./demo.sh sql lab/diagnose_access.sql` after editing the two `SET`
lines at the top.

### External assistant app

`lab/external_app.py` is the relay an external app runs. In production it forwards the signed-in user's own token
(`X-Snowflake-Authorization-Token-Type: OAUTH`) to the REST API or the MCP server; create the integration with
`lab/external_oauth.sql` after filling in your Entra ID tenant and Application ID URI. In the lab it signs a key-pair
JWT for a persona, the same request shape:

```bash
uv run python lab/external_app.py --as fiona --via mcp "What was total maintenance spend by basin in Q3 2026?"
USER_ACCESS_TOKEN=<user token> uv run python lab/external_app.py --via rest "..."
```

## Key Concepts

- **A semantic view grant is not a table grant through an agent.** Cortex Analyst, called by an agent, generates SQL
  against the semantic view's base objects and runs it with the caller's privileges. Queried directly with
  `SEMANTIC_VIEW()`, a semantic view behaves like a view.
- **Tool access check.** With `tool_not_accessible: accept`, Snowflake drops each Analyst tool whose semantic view
  the caller can't SELECT (warning 399569) before the model plans.
- **Department SQL.** The SQL names the semantic view's base objects, so a semantic view on the department's secure
  views shows the department's views.
- **Policies on the caller's session.** Row access and masking on the core evaluate every active role; use
  `IS_ROLE_IN_SESSION`, deny by default, and decide `DEFAULT_SECONDARY_ROLES` for agent users.
- **Per-person identity.** External apps pass each user's token through (External OAuth); a shared service account
  collapses everyone into one role.

## References

- [Cortex Agents: access control and authentication](https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-agents-setup)
- [Inaccessible tool handling](https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-agents-inaccessible-tool-handling)
- [Querying semantic views](https://docs.snowflake.com/en/user-guide/views-semantic/querying)
- [Understanding row access policies](https://docs.snowflake.com/en/user-guide/security-row-intro)
- [Tag-based masking policies](https://docs.snowflake.com/en/user-guide/tag-based-masking-policies)
- [IS_ROLE_IN_SESSION](https://docs.snowflake.com/en/sql-reference/functions/is_role_in_session)
- [USE SECONDARY ROLES](https://docs.snowflake.com/en/sql-reference/sql/use-secondary-roles)
- [Access control best practices](https://docs.snowflake.com/en/user-guide/security-access-control-considerations)
- [Snowflake-managed MCP server](https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-agents-mcp)
- [OAuth token passthrough to a Cortex Agent](https://docs.snowflake.com/en/developer-guide/cortex-ai-cookbook/oauth-token-passthrough)
- [External OAuth overview](https://docs.snowflake.com/en/user-guide/oauth-ext-overview)
- [ACCESS_HISTORY view](https://docs.snowflake.com/en/sql-reference/account-usage/access_history)
