# Context Engineering and Agent Orchestration

[View Presentation](https://sfc-gh-snuggehalli.github.io/field-demo-enablement/context-agent-orchestration/presentations/context-agent-orchestration.html)

Agents give fluent, wrong numbers when they read uncurated data, and users don't know which agent to ask when every team ships its own. This module covers both problems:

1. **Context engineering.** Semantic views, the Business Ontology and Cortex Sense give each specialist agent the meaning behind the data.
2. **Orchestration.** One CoWork profile routes every question to the right specialist. That same profile serves CoWork, an Agent SDK app and MCP clients.

Evals measure every layer, every routing change and every persona.

Scenario: **Meridian Payments**, a merchant payments platform. Five teams own analytics:

| Team | Owns |
|---|---|
| Merchant Intelligence | GMV, merchants, churn |
| GTM | Pipeline, bookings |
| Product | Feature adoption |
| Partner Program | Referrals, partner apps |
| Customer Success | Merchant health |

Three personas use one front door:

| Persona | Reaches | Rows |
|---|---|---|
| Executive | Everything | All |
| CSM | Merchant, product and journey data | NA West only |
| Partner manager | Merchants and partners | All |

## Audience

Data and analytics leaders, analytics engineers and platform teams building Cortex Agents, Snowflake CoWork profiles and agent apps.

## Topics Covered

- The context ladder: one agent, one version per layer:
  - V0, a semantic view over every table (the anti-pattern);
  - V1, a governed semantic view;
  - V2, the Business Ontology;
  - V3, Cortex Sense;
  - V4, one policy instruction.
- Business Ontology: governed terms bound to semantic view metrics. It is the only place the definitions live, and it settles which team's metric a contested word means.
- Cortex Sense for long-tail questions nobody modeled (preview): a context built from query history and the domain views, which takes the partner-sourced deals question from 0.00 to 1.00.
- CoWork profiles: an agent whose only data tool is `agent_router`, with explicit routing instructions and subagent descriptions.
- One profile for every persona. Agent USAGE and a fail-closed row access policy draw the boundary.
- Two front doors for MCP clients: a domain MCP server with a client-side routing skill, or the profile MCP server.
- The Agent SDK app (Meridian Assist) on Snowflake App Runtime. It runs the profile by version and shows routing chips and thumbs feedback.
- Native agent evaluations per version, with expected routes (`ground_truth_invocations`), persona checks and a regression gate.

## Contents

| File | Description |
|------|-------------|
| `presentations/context-agent-orchestration.html` | Slide deck (16 slides) |
| `presentations/context-agent-orchestration-speaker-notes.md` | Per-slide speaker notes with talking points, presenter notes, and references |
| `demo_script.md` | Timed run of show for the live talk: pre-flight, segments, cuts, recovery, Q&A |
| `demo.sh` | One script for setup, ontology, agents, evals, personas, the app, CoWork and teardown |
| `pyproject.toml`, `uv.lock` | Local Python environment (lab scripts, notebooks, Snowflake CLI), managed by uv |
| `lab/setup.sql` | Data with planted traps, five semantic views, search, four specialist agents, roles, persona users, row access policy, eval and app tables |
| `lab/ontology.py` | Business Ontology domain "Meridian Metrics" (7 terms, 6 relationships) |
| `lab/deploy_agents.py`, `lab/agents/specs/` | Versioned agents: `MERCHANT_INTELLIGENCE_AGENT` (V0 to V4) and `MERIDIAN_PROFILE` (P1_THIN, P2_EXPLICIT) |
| `lab/access.sql` | Persona agent grants, the two MCP servers, the Claude OAuth integration |
| `lab/tools_setup.sql` | Optional: Tools with Glean and the Meridian Assist MCP server (Snowsight steps in the README) |
| `lab/evals/` | Eval sets with SQL-computed ground truth, the reference results snapshot, and two custom LLM-judged metrics (`metrics/governed_definition.yaml`, `metrics/honest_partial.yaml`) |
| `lab/run_evals.py`, `lab/persona_eval.py` | Native evaluations, collection, the gate (`--gate-variant` to hold a candidate to P2's bar); persona test cases as the persona users |
| `lab/consistency.py`, `lab/smoke.py` | The same cross-domain question repeated on the split and journey paths; a 12-check smoke test of both MCP servers and the Agent API as every persona |
| `lab/ask.py`, `lab/host_sim.py`, `lab/compare_paths.py`, `lab/routing_skill/` | One question with its routing trace; front door A vs B with a host model; all three paths at once (the CLI twin of the app's Compare page, which runs the same paths in server/livePaths.ts) |
| `lab/live_tools_agent.py`, `lab/tools_oauth.py` | A LangGraph agent over MCP: the profile MCP directly, or Meridian Assist and Glean through AI Gateway Tools with OAuth (optional segment) |
| `lab/prompts/write_profile_instructions.md` | Cortex Code prompt that drafts the profile's routing instructions |
| `lab/sense/` | Cortex Sense build steps, scope and query-history seed |
| `lab/01-context-engineering.ipynb` | Notebook: the context ladder and the ontology's uplift on contested terms |
| `lab/02-orchestration.ipynb` | Notebook: routing traces, split vs journey, three personas, two front doors, cost |
| `lab/03-evals.ipynb` | Notebook: scorecard, personas, economics, consistency, the gate, the feedback loop |
| `lab/cleanup.sql` | Tear everything down to start fresh |
| `app/` | Meridian Assist: Agent SDK app (Vite + Express locally, Next.js wrapper for Snowflake App Runtime) |

## Hands-On Lab

`setup` builds everything:
- the data, with six planted traps;
- five semantic views and a playbook search service;
- four specialist agents, plus Merchant Intelligence with one version per context layer;
- the profile in two versions, P1_THIN and P2_EXPLICIT;
- the two MCP servers;
- three persona users with PATs.

Then you run questions, evals and persona checks from `demo.sh` or the notebooks, and open the profile in the app and in CoWork.

### Prerequisites

- Enterprise edition or higher (row access policies), Cortex Agents and `claude-sonnet-4-6` (directly or through cross-region inference).
- CoWork profiles and the `agent_router` tool (preview) enabled on the account.
- A Snowflake CLI connection whose user has the SYSADMIN and ACCOUNTADMIN roles.
- Optional and gated:
  - **Business Ontology** (private preview) adds V2_ONTOLOGY; without it, the deploy script strips the ontology tool from V4 and the ladder still runs.
  - **Cortex Sense** (preview, needs the builder role) adds V3_SENSE. Build the context with the cortex-sense skill ([`lab/sense/README.md`](lab/sense/README.md)); without it, V3 is skipped and V4 runs without the Sense tool.
- Node >= 22.22 for the app.
- [uv](https://docs.astral.sh/uv/) (`brew install uv`) and a Snowflake CLI connection (`snow connection add`, or any entry in `~/.snowflake/config.toml`) for the local quick start.

### Quick start

```bash
bash demo.sh setup -c <connection> --create-pat   # objects, agents, MCP servers, PATs, .env (5-10 min)
bash demo.sh ontology                             # Business Ontology terms; adds V2_ONTOLOGY
bash demo.sh ask "How many partner-sourced deals did we win in October 2026?"
bash demo.sh ask --persona CSM "How many partner-sourced deals did we win in October 2026?"
bash demo.sh smoke                                # 12 checks: both MCP servers and the Agent API as every persona (~1 min)
bash demo.sh evals --no-wait                      # native evaluations (10-25 min), then:
bash demo.sh collect && bash demo.sh personas && bash demo.sh gate
bash demo.sh consistency                          # split vs journey, 5 runs each (~15 min)
bash demo.sh build --yes                          # run the three notebooks headless; prints CHECK lines (~15 min)
bash demo.sh cowork                               # show the profile in CoWork (account-level change)
bash demo.sh app                                  # Meridian Assist at http://localhost:5173
bash demo.sh notebook                             # the three lab notebooks
bash demo.sh teardown --yes                       # drop everything
```

`setup` is safe to re-run. If you make the script executable (`chmod +x demo.sh`), `./demo.sh <command>` works too.

`build --yes` runs `lab/01` to `lab/03` with nbconvert, saves the outputs into the notebooks and prints one `CHECK: PASS | ...` line per section. A FAIL stops the run and names the log in `.logs/`. Cortex Sense prints `CHECK: SKIP` while it is gated on the account. Pass `01`, `02` or `03` to run one notebook.

### Gate agent changes in CI

Every spec change is a new agent version, so CI can score it before the alias moves. `gate` exits non-zero when any test case falls below its threshold in `lab/run_evals.py` (`GATES`), or when a version stops beating the one it replaced (`BETTER`, for example P2_EXPLICIT vs P1_THIN on ambiguous routing):

```yaml
# .github/workflows/agent-gate.yml (sketch): needs a CI user with SYSADMIN, a PAT secret and a connections.toml
jobs:
  gate:
    runs-on: ubuntu-latest
    env: { CI: "1" }
    steps:
      - uses: actions/checkout@v4
      - uses: astral-sh/setup-uv@v5
      - run: bash demo.sh agents                       # deploy the changed specs as new versions
      - run: bash demo.sh evals --suite all --tag ci-${{ github.sha }}
      - run: bash demo.sh collect --tag ci-${{ github.sha }}
      - run: bash demo.sh gate                         # non-zero exit fails the job
```

Run `personas` in the same job if the change touches grants or routing, and move the alias (`SET ALIAS` in `lab/deploy_agents.py`) only after the gate passes.

`agents` updates existing agents in place, so evaluation runs, Observability traces and grants survive a redeploy: an unchanged spec is skipped, a changed spec becomes a new version, the alias moves to it, and the old version stays unaliased (comment `superseded by VERSION$N`) for rollback. `bash demo.sh agents --recreate` rebuilds the agents from `VERSION$1` and drops that history.

Besides per-test-case thresholds, the gate holds two comparisons: P2_EXPLICIT beats P1_THIN on routing, and V2_ONTOLOGY beats V1_GOVERNED_SV on contested meaning (same semantic view, so the difference is the ontology's).

To gate a candidate profile version before its alias moves, hold it to P2_EXPLICIT's thresholds: `uv run python lab/run_evals.py --gate --gate-variant <VERSION>`. As a check that the gate catches regressions, `--gate-variant P1_THIN` fails 3 of its 4 profile thresholds and exits 1. `bash demo.sh smoke` is the fast pre-check: 12 checks of both MCP servers and the Agent API as every persona against the grants, in about a minute.

### Show the profile in CoWork

The REST API, MCP servers and the app reach the profile without this step. CoWork admin lists only profiles that are attached to the account's CoWork object. Until then, `MERIDIAN_PROFILE` shows up as an ordinary Cortex Agent.

```bash
bash demo.sh cowork            # attach + grant USAGE on the CoWork object
bash demo.sh cowork --detach   # undo (teardown does this for you)
```

It runs, as ACCOUNTADMIN:

```sql
ALTER SNOWFLAKE INTELLIGENCE SNOWFLAKE_INTELLIGENCE_OBJECT_DEFAULT
  ADD AGENT CONTEXT_ORCH_DEMO.AGENTS.MERIDIAN_PROFILE;
GRANT USAGE ON SNOWFLAKE INTELLIGENCE SNOWFLAKE_INTELLIGENCE_OBJECT_DEFAULT TO ROLE <role>;  -- SYSADMIN and the persona roles
```

- **Listed, not editable.** The profile lives in `CONTEXT_ORCH_DEMO.AGENTS`, not `SNOWFLAKE_INTELLIGENCE.PROFILES`, so CoWork admin lists it but cannot edit or delete it. Change the specs in `lab/agents/specs/` and run `bash demo.sh agents`.
- **Grants.** Seeing the profile needs USAGE on its database, its schema and the profile itself. `lab/access.sql` grants all three to the persona roles. With only the agent grant, CoWork admin reports that it cannot show profiles.
- **Role.** CoWork starts on your default role. Set one that can use the profile, for example `ALTER USER <you> SET DEFAULT_ROLE = SYSADMIN`, or pick SYSADMIN in CoWork.
- **Personas.** The persona users are service users and cannot sign in to CoWork. Test persona behavior with `bash demo.sh ask --persona ...` or `bash demo.sh personas`.

### Optional: Tools with Glean

Tools (AI & ML > AI Gateway > MCP & Tools) gives AI clients one governed list of MCP servers. This segment puts two servers behind it:

- **Meridian Assist**: the profile MCP server, so the client still has one front door to the governed data.
- **Glean**: enterprise documents.

CoCo Desktop can then answer "what did we decide about at-risk merchants, and how many are there?" from both servers, and the gateway records every tool call. Tools is in preview. Only ACCOUNTADMIN administers it, in Snowsight, and its servers are not SQL objects, so `demo.sh` does not run this segment.

1. **Enable Tools.** As ACCOUNTADMIN, open **AI & ML > AI Gateway > MCP & Tools**. This creates the `SNOWFLAKE$OPS` database.
2. **OAuth client.** Run steps 1 and 2 of [`lab/tools_setup.sql`](lab/tools_setup.sql). They create `CONTEXT_ORCH_TOOLS_OAUTH` and show its client id and secret.
3. **Meridian Assist (catalog server "Snowflake").** Enter:
   - host `<org-account>.snowflakecomputing.com` (hyphens);
   - database `CONTEXT_ORCH_DEMO`, schema `AGENTS`, name `MERIDIAN_PROFILE_MCP`;
   - the client id and secret from step 2.

   Then save and enable the server.
4. **Glean (custom server).** In the Glean admin console, copy your Glean MCP server URL from the MCP Configurator. In Tools, choose **Add app > Remote URL**, paste the URL and pick OAuth. The URL must end in `/mcp`. Allow only read tools: search, read document, chat.
5. **Discovery.** Step 3 of `lab/tools_setup.sql` grants `SNOWFLAKE$OPS.MCP$USER` to SYSADMIN. The MCP session runs as your `DEFAULT_ROLE` and needs a `DEFAULT_WAREHOUSE`. That role also needs USAGE on `MERIDIAN_PROFILE_MCP` (SYSADMIN owns it).
6. **Connect.** In CoCo Desktop, **Agent Settings > MCP > Snowflake Managed** lists both servers. Authorize each one with your own identity.
7. **Check.** Ask one combined question. The Tools **Activity** page shows both tool calls, and step 4 of `lab/tools_setup.sql` reads them from `AGENT_TRACE_TABLE`.
8. **Same thing from code (optional).** `bash demo.sh tools --route tools` runs a LangGraph agent (`lab/live_tools_agent.py`) against both servers through Tools. The agent uses Claude through Cortex. The first run opens your browser to sign in to each server; `lab/tools_oauth.py` caches the tokens under `~/.snowflake/context_orch_tools`. It prints a trace_id that you can find in step 4's query. The server names default to `snowflake` and `glean`; set `TOOLS_MERIDIAN_SERVER` or `TOOLS_GLEAN_SERVER` if yours differ, and check one with `uv run python lab/tools_oauth.py login <name>`. Without Tools, `bash demo.sh tools` runs the same agent on `MERIDIAN_PROFILE_MCP` with your PAT. Add `--persona CSM` to see the grant-based refusal.

If your Glean URL doesn't end in `/mcp`, Tools can't register it. You can connect Glean directly in CoCo Desktop as a regular remote MCP server instead, but it is then not governed by Tools, so say so. Teardown: remove both servers in Tools. `lab/cleanup.sql` drops the OAuth client.

### Set up with Cortex Code

Open this repository in Cortex Code and paste:

```text
Set up the Context Engineering and Agent Orchestration lab in the context-agent-orchestration folder on my Snowflake account.
1. If uv is not installed, ask me before installing it (brew install uv).
2. Run bash demo.sh --help, then bash demo.sh setup. Add </dev/null to every demo.sh command
   so it never waits for typed input. When it stops and names a flag (such as
   -c <connection> or --create-pat), show me the options it printed (point out the connection
   marked is_default), ask me which to use, and re-run with that flag. If I have no Snowflake
   CLI connection, help me create one with snow connection add.
3. Judge progress by the lines starting with ==>, PASS, FAIL or ERROR: (SQL output goes to .logs/).
   If it seems stuck on sign-in, tell me to finish the browser sign-in, then re-run the
   same command.
4. When setup prints Done, run bash demo.sh ask "How many partner-sourced deals did we win in October 2026?"
   and show me the routing line and the answer (expect Partner 360 and 23).
5. Ask me before running any command that spends credits or changes account-level objects:
   bash demo.sh ontology, evals, personas, cowork. When one finishes, show me every PASS/FAIL line.
6. Start the app only if I ask (bash demo.sh app, in the background) and give me the URL.
Do not run teardown unless I ask.
```

### Manual setup

Run, in order, with a role that has SYSADMIN and ACCOUNTADMIN:

1. `lab/setup.sql`.
2. `lab/evals/eval_sets.sql`.
3. `lab/evals/results_snapshot.sql`.
4. `python lab/ontology.py` (optional).
5. `python lab/deploy_agents.py`.
7. `lab/access.sql`.

The Python scripts read the connection from `SNOWFLAKE_DEFAULT_CONNECTION_NAME`. Persona PATs come from `demo.sh setup` or `demo.sh pat`; the persona checks and the app need them.

`setup.sql` creates:

- Database `CONTEXT_ORCH_DEMO`, with schemas CORE, RAW, SEMANTIC, AGENTS, EVALS and OPS, and warehouse `CONTEXT_ORCH_WH`.
- Roles `CONTEXT_ORCH_{EXEC, CSM, PARTNER_MGR, APP_ROLE, HISTORY_ROLE, EVAL_ROLE}`, and persona service users with matching default roles.
- About 2,000 merchants with 20 months of activity, opportunities, campaigns, feature usage, partner referrals and partner apps.
- Two dynamic tables (feature adoption, account journey), a long tail of raw tables and draft copies, and a fail-closed `ACCOUNT_ACCESS_POLICY`.
- Semantic views `SV_MERCHANT_INTELLIGENCE`, `SV_GTM`, `SV_PRODUCT_360`, `SV_PARTNER_360` and `SV_ACCOUNT_JOURNEY`.
- Cortex Search service `PLAYBOOK_SEARCH`.
- Agents `GTM_AGENT`, `PRODUCT_360_AGENT`, `PARTNER_360_AGENT` and `ACCOUNT_JOURNEY_AGENT`.
- Eval tables, the `SCORECARD` view, and the app's feedback and history tables.

### Lab Sections

1. **Context engineering** (`01-context-engineering.ipynb`):
   - the planted traps and their ground truth;
   - wide vs governed semantic view;
   - the ladder live (Q2, Q3, Q4 across versions);
   - Business Ontology terms;
   - the same contested questions on V1 and V2 (the ontology's uplift);
   - the same long-tail question on V2 and V3 (Cortex Sense finds the 23 Accepted referrals) and the composable view note.
2. **Orchestration** (`02-orchestration.ipynb`):
   - what the router reads;
   - P1 vs P2 routing traces;
   - split and combine vs the journey metric;
   - one profile and three personas;
   - two MCP front doors;
   - cost readout.
3. **Evals** (`03-evals.ipynb`):
   - start runs;
   - context ladder scorecard;
   - P1 vs P2 profile test cases;
   - persona checks;
   - latency and tokens;
   - the gate;
   - the feedback loop.
4. **App**: `bash demo.sh app`. Pick a persona and a target (profile P2 or P1, or a Merchant Intelligence version), watch the routing chips, leave thumbs feedback, and open the console: Account 360, Compare paths (one question through the Agent API, the profile MCP and the domain MCP, side by side) and the Eval scorecard, whose **Ask live** panel runs one question on two versions next to their scores. Under `demo.sh app` all three Compare paths run with the persona PATs. On App Runtime, Ask live runs as the signed-in user, and Compare runs all three paths as the EXEC persona (its PAT, from a Snowflake secret), because the MCP endpoint does not accept the App Runtime session token.

### Deploy the app to Snowflake App Runtime (optional)

The manifest is `app/app-runtime/app.yml` (version 2). It deploys the service `CONTEXT_ORCH_DEMO.OPS.MERIDIAN_ASSIST` on warehouse `CONTEXT_ORCH_WH`, one instance, with the account's default compute. Deploy as SYSADMIN after `setup`. Run `lab/app_compare_access.sql` as ACCOUNTADMIN first: `app.yml` references its EAI, and the deploy fails without it.

```bash
snow sql -c <conn> -f lab/app_compare_access.sql   # EAI + EXEC persona network policy (once; re-run before the egress ranges expire)
cd app && npm run deploy:sar        # syncs src/server/shared into app-runtime/, then `snow app deploy --verbose`
cd app-runtime && snow app open --print-only    # the .snowflakecomputing.app URL
```

A deploy takes about 2–10 minutes. In App Runtime the app runs with caller's rights (`CALLERS_RIGHTS=true`), so each signed-in user gets their own role's grants. Those privileges must also be covered by caller grants to the app's execution role (SYSADMIN), or every query fails with "does not exist or not authorized". Run `lab/app_caller_grants.sql` as ACCOUNTADMIN once after the first deploy. The session starts in the user's `DEFAULT_ROLE`, and the fail-closed row access policy checks only that primary role, so each user needs a default role listed in `OPS.ROLE_SCOPE` or `OPS.ACCOUNT_SCOPE` (SYSADMIN or a persona role). A user with no default role runs as PUBLIC and sees empty merchant tables. Grant `CONTEXT_ORCH_EXEC`, `_CSM` or `_PARTNER_MGR` to real users to show personas; the local persona PATs aren't used there. Compare on App Runtime: the Snowflake-managed MCP endpoint rejects the App Runtime session token, and an application service cannot enable custom credentials, so a PAT is refused on the internal host too. The app therefore mounts the secret `OPS.MERIDIAN_MCP_PAT` (the EXEC persona's PAT; `demo.sh setup` and `demo.sh pat` write it) and sends the three Compare paths to the account's public host through the EAI `MERIDIAN_SNOWFLAKE_API_EAI`. Those calls arrive from Snowflake's shared egress ranges, so `lab/app_compare_access.sql` gives `CONTEXT_ORCH_EXEC_USER` its own network policy: the account policy's allowed IPs plus those ranges. The account policy itself is unchanged. Set `SNOWFLAKE_PUBLIC_HOST` in `app.yml` to the host the script prints. After `demo.sh pat` the running app picks up the new PAT within about five minutes, without a redeploy. Remove the service with `snow app teardown --force` from `app/app-runtime`; `lab/cleanup.sql` drops it with the database.

### Run in Snowflake (Workspaces / Git) — recommended for demos

Run the SQL inside Snowsight so `get_active_session()` handles auth (no local OAuth / connection setup needed):

1. Snowsight → **Projects → Workspaces → Create Workspace from Git repository**, pointing at `https://github.com/sfc-gh-snuggehalli/field-demo-enablement`.
2. Open and run, in order:
   - `context-agent-orchestration/lab/setup.sql`;
   - `lab/evals/eval_sets.sql`;
   - `lab/evals/results_snapshot.sql`.
3. Deploy the versioned agents and grants from a local terminal (`bash demo.sh agents`). They stage agent specs from local files.
4. Try the profile in **AI & ML → Agents** (`MERIDIAN_PROFILE`), then in CoWork after `bash demo.sh cowork`.

Running locally instead? Use `bash demo.sh setup -c <connection>`, with a connection whose role can create the objects and use a warehouse. If a referenced warehouse already exists under a different owner, grant your role `USAGE, OPERATE` on it.

## Key Concepts

- **Semantic view:** the team-owned contract for a domain. Metrics carry their filters, comments say what each metric means, and verified queries anchor common questions.
- **Business Ontology:** governed terms that span views and teams, bound to the semantic view metrics that compute them. Keep the definitions there and nowhere else; new terms can take hours to index for search, so agents also read a term directly by name.
- **Cortex Sense:** context learned from query history, for questions no view models.
- **Profile:** an agent whose `agent_router` tool lists subagents.
  - **What the router reads:** only each subagent's name, display name and description.
  - **Required fields:** every entry needs all four of name, display_name, description and source. One incomplete entry silently drops the whole list.
  - **Skipping:** `tool_not_accessible: accept` skips specialists the caller cannot use, with warning 399569.
- **Access:** REST and CoWork runs authorize against the user's default role. Native evaluations run as the role that starts them, which is why persona checks run as the persona users.
- **Materialize vs split:** certify cross-domain metrics once in a data product (Account Journey). Let the profile split and combine only independent parts.

## References

- [Multi-agent orchestration with a CoWork profile](https://docs.snowflake.com/en/developer-guide/cortex-ai-cookbook/multi-agent-orchestration) and its [design guidance](https://docs.snowflake.com/en/developer-guide/cortex-ai-cookbook/multi-agent-orchestration/design-guidance)
- [About profiles in Snowflake CoWork](https://docs.snowflake.com/en/user-guide/snowflake-cortex/snowflake-cowork/about-cowork-profiles)
- [Set up profile routing in Snowflake CoWork](https://docs.snowflake.com/en/user-guide/snowflake-cortex/snowflake-cowork/set-up-cowork-profile-routing)
- [Call a CoWork profile from the Cortex Agents API](https://docs.snowflake.com/en/user-guide/snowflake-cortex/snowflake-cowork/call-cowork-profile-from-api)
- [Cortex Agents access control and authentication](https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-agents-setup)
- [Cortex Agent evaluations](https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-agents-evaluations)
- [Cortex Agents MCP server](https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-agents-mcp)
- [CREATE SEMANTIC VIEW](https://docs.snowflake.com/en/sql-reference/sql/create-semantic-view) and [semantic view best practices](https://docs.snowflake.com/en/user-guide/views-semantic/best-practices-dev)
- [CREATE AGENT](https://docs.snowflake.com/en/sql-reference/sql/create-agent) and [ALTER AGENT](https://docs.snowflake.com/en/sql-reference/sql/alter-agent)
- [CoCo bundled skills](https://docs.snowflake.com/en/user-guide/cortex-code/bundled-skills) (business-ontology, agent-studio, snowflake-apps)
