# Demo Script: One Agent, Every Department: RBAC for Cortex Agents

About 25 minutes for data platform, security and AI teams, plus Q&A. The [Cuts](#cuts) bring it to 18. It interleaves the deck (`presentations/agent-rbac-data-products.html`) with the replay report (`report/index.html`, or `./demo.sh live` for live runs) and optionally Snowsight. Slide-by-slide detail lives in `presentations/agent-rbac-data-products-speaker-notes.md`; this file is the run of show.

The audience should leave with three points:

1. **One agent can serve every department.** Grants decide which Analyst tools each caller gets (missing ones are dropped with warning 399569), and the existing core policies decide the rows. No agent copies, no new row security.
2. **The agent runs as the person who asked.** The SQL an Analyst tool generates runs on the caller's privileges against the semantic view's base objects; build semantic views on department views and the SQL names them.
3. **When an agent seems to reach a table, look at the session's roles.** A secondary role carried the grant, and policies still applied. External apps must pass each person's token through, not a shared account.

How to read the beats: **Say** is spoken (paraphrase freely), **Do** is a click or keystroke, **Show** is where to point and the value the room should see, **If** is the fallback.

## Pre-flight

### The day before

- `./demo.sh build --yes` has run on the demo account and all 11 CHECK lines passed (README, Quick start).
- `./demo.sh record --yes` printed `CHECK record: PASS | 13/13`, and `./demo.sh record --enrich` has run at least 3 hours later (adds ACCESS_HISTORY base objects to the report).
- Rehearse once end to end, and screenshot each expected result: Fiona's spend table, Omar's 399569 step, Omar vs Sofia production, Omar's denied core-backed SQL, Dana's secondary-roles table with null cost, Fiona over MCP. They are your fallback if the network or a live call fails.
- Your OAuth connection signs in without a browser prompt (refresh token valid for 90 days): `uv run snow connection test -c <connection>`.

### 30 minutes before

- `./demo.sh live` running in a terminal you won't show; open `http://127.0.0.1:8765/#replay`.
- Warm up: `./demo.sh ask omar "What was oil production by basin in October 2026?"` (first agent call of the day is the slowest).
- Tab 1: the deck at slide 1. Tab 2: the report at Architecture. Tab 3: the report at Live replay. Optional Tab 4: Snowsight, AI & ML → Agents → Field Ops Assistant.

### Screen setup

- Browser at 125-150% zoom; results must be readable from the back row.
- Hide bookmarks, notifications and the terminal.
- Start on the deck, slide 1 (Overview), sidebar visible.

## Run of show

| # | Segment | Where | Minutes | Ends at |
|---|---|---|---|---|
| 0 | Frame the questions | Deck, slides 1-2 | 3 | 3:00 |
| 1 | Architecture, layers and roles | Deck, slides 3-5; report Architecture | 4 | 7:00 |
| 2 | One agent, two departments | Deck, slide 6; report replay (Fiona, Omar) | 4 | 11:00 |
| 3 | Policies flow down, department SQL | Deck, slides 7-8; report replay (Omar, Sofia) | 3 | 14:00 |
| 4 | The core-backed semantic view question | Deck, slides 9-10; report replay (Omar core-backed, Dana off/on) | 5 | 19:00 |
| 5 | One front door and the external app | Deck, slides 12-13; report replay (Fiona front door, Omar intranet MCP, shared account) | 4 | 23:00 |
| 6 | One vs many, best practices, close | Deck, slides 11, 14-16 | 2 | 25:00 |

Slide 14 (Live replay) is covered by the report itself; mention it in segment 6.

## 0. Frame the questions (Deck, slides 1-2, 3 min)

**Say:** "Every department reads the same governed core through its own views. You want one agent for all of them. Three questions come with that: can it return only my department's data, can its SQL show my views, and how did an agent once query a table its user couldn't?"

**Do:** Slide 1, then slide 2.

**Show:** Slide 1 stats: 1 agent, 0 new row access policies, 13 / 13 scenarios. Slide 2 warning box: the agent always runs as the caller.

## 1. Architecture, layers and roles (Deck, slides 3-5; report Architecture, 4 min)

**Say:** "One database per layer. The core has no end-user grants. Each department has a data product: secure views over the core plus a semantic view. One agent carries one Analyst tool per data product."

**Do:** Slide 3, then switch to Tab 2 (report Architecture) and click **Tool access check**, then **SV_CORE_DIRECT**, then **Row access + masking**.

**Show:** The enforcement boundary line. In the detail panel for Tool access check: "SELECT on each Analyst tool's semantic view ... Missing → tool dropped, warning 399569". Back to slides 4-5: `CORE_READER` is granted to no department role.

**If:** The report won't load, stay on slide 3; the deck carries the same layers.

## 2. One agent, two departments (Deck, slide 6; report replay, 4 min)

**Say:** "Same agent, same question, two departments. Watch what Snowflake does before the model even plans."

**Do:** Slide 6 (the six checks). Tab 3, pick **Fiona, Finance: maintenance spend**, press Play. Then **Omar, Operations: same question**, press Play (or **● Run live** on Omar).

**Show:** Fiona: step "Tool access check: 1 dropped" (operations_analyst), then the SQL step and the table: South 1,852,263.70, North 1,666,906.00. Omar: "Tool access check: 1 dropped", `finance_analyst`, warning 399569; the answer names the Finance data product and shows no figures.

**Fill while it runs:** "That warning arrives before the first model call. The tool doesn't exist for Omar in this run, so no prompt can bring it back."

**If:** A live run is slow (over 20 s), switch to the recorded scenario; it's the same run.

## 3. Policies flow down, department SQL (Deck, slides 7-8; report replay, 3 min)

**Say:** "Now two engineers in the same department, different basins."

**Do:** Tab 3, play **Omar, North Basin: oil production**, then **Sofia, South Basin: same question**. Then slides 7-8.

**Show:** Omar's policies step: "Basins in result: North", 38,829. Sofia's: "South", 59,039. Same SQL in both code blocks: `FROM BASINVIEW_DP_OPERATIONS.ANALYTICS.PRODUCTION_V`. Slide 8: Fiona's SQL reads `BASINVIEW_DP_FINANCE.ANALYTICS.MAINTENANCE_COST_V`.

**Say:** "That's both answers: department data with the policies you already have, and SQL that names the department's view because the semantic view is built on it."

## 4. The core-backed semantic view question (Deck, slides 9-10; report replay, 5 min)

**Say:** "Here's the semantic view built straight on the core, granted to every employee. Does granting it open the core tables?"

**Do:** Tab 3, play **Omar via a core-backed semantic view**. Then **Dana, secondary roles off**, then **Dana, secondary roles ALL**. Then slide 9 and slide 10.

**Show:** Omar: step "SQL denied on the caller's privileges", SQL reads `BASINVIEW_CORE.COST.WORK_ORDER`. Dana off: same denial. Dana ALL: session step "DEFAULT_SECONDARY_ROLES ('ALL')", "Also active BASINVIEW_CORE_ANALYST"; the result table shows South 235 and North 238 work orders with `maintenance_cost` null (masked).

**Say:** "This is what it looks like when an agent 'reaches the warehouse table'. The grant came from a role Dana also holds, active as a secondary role. And the policies still applied: both basins because that role is entitled to both, cost masked because no active role is entitled to commercial data."

**If:** Asked about direct queries: slide 9 row 1. A direct `SEMANTIC_VIEW()` query behaves like a view and runs for Omar (North only, cost masked), but through the agent the SQL runs on his privileges.

## 5. One front door and the external app (Deck, slides 12-13; report replay, 4 min)

**Say:** "Your intranet assistant will be one front door: a profile that routes to domain agents, called over MCP. The question is whether the routing respects entitlements, and whose identity the app uses."

**Do:** Slide 12. Tab 3, play **Fiona asks the front door**, then **Omar asks the front door from the intranet (MCP)**. Then **Omar through an app on a shared account**. Slide 13.

**Show:** Fiona: "Tool access check: 1 dropped", `OPERATIONS_AGENT`, then "Routed to the Finance domain agent" and the Finance view in the SQL step: South 1,852,263.70, North 1,666,906.00. Omar over MCP: SQL reads `BASINVIEW_DP_OPERATIONS.ANALYTICS.PRODUCTION_V`, North only, 38,829. Shared account: identity step names `BASINVIEW_APP_SVC`, the audit step says "Who actually asked: Omar (not recorded anywhere in Snowflake)", and Finance spend comes back.

**Fill while it runs:** "The router can only route to domain agents this person has USAGE on. The others are removed before it plans, the same way tools are."

**Say:** "One front door, one MCP tool, and every answer still runs as the person who asked."

## 6. One vs many, best practices, close (Deck, slides 11, 14-16, 2 min)

**Say:** "Agent copies don't separate data; grants and policies do. Keep one agent, give each data product a tool, control secondary roles, and pass the person through."

**Do:** Slides 11, 14, 15, 16.

**Show:** Slide 16 closing line: "One agent can serve every department because Snowflake enforces access on every query the agent runs, as the person who asked."

## Cuts

Cut from the top of this list first:

1. Segment 1's report Architecture detour (stay on slide 3): saves 2 min.
2. Segment 3's Omar vs Sofia replay (show slide 7 numbers only): saves 2 min.
3. Segment 5's shared-account scenario (describe it from slide 13): saves 1 min.
4. Segment 6's slides 11 and 15: saves 1 min.
5. Segment 0's slide 2 (state the three questions verbally): saves 1 min.

Never cut segment 4. It is the question the audience brought, and the only one that needs proof rather than a diagram.

## Recovery tips

| Symptom | Likely cause | Recovery |
|---|---|---|
| Live run never starts (button stays "Running…") | Live server stopped or another live run in progress | Use the recorded scenario; restart `./demo.sh live` after the talk |
| Live run fails with 401 and code 390144 | Persona key not registered | Recorded scenario now; later `./demo.sh keys` |
| Live run slower than 20 s | Agent warm-up or warehouse resume | Narrate the step card; switch to the recorded run |
| Agent answer wording differs from the recording | Normal model variation | Point at the tool, SQL and rows steps, which don't vary |
| Browser prompt from `snow` or Python | OAuth refresh token expired | Finish sign-in once; it lasts 90 days |
| Report shows an old layout | Browser cache | Hard reload, or add `?r=1` to the URL |
| Snowsight shows more rows than the report | Your own session has secondary roles ALL | That's slide 9; switch to the report |

## Q&A prep

**Do we need row access policies on every core table for this to work?** No new ones for the agent. Department scope lives in the data product views; whatever policies already exist on the core apply to agent queries on the caller's roles.

**Can the agent show department view names in its SQL?** Yes, by building the department's semantic view on its views. The SQL names the semantic view's base objects; ACCESS_HISTORY still records the core tables underneath.

**Is granting a semantic view the same as granting its tables?** Not through an agent: the generated SQL runs on the caller's privileges against the semantic view's base objects. Queried directly with `SEMANTIC_VIEW()`, it behaves like a view.

**What if a user holds roles in two departments?** With secondary roles ALL both are active: both tools survive the check and policies see both roles. Set `DEFAULT_SECONDARY_ROLES = ()` or use role-scoped tokens if the selected role should be the limit.

**Can we fail a run instead of dropping tools?** `tool_not_accessible: reject` fails the run with one error listing every inaccessible tool.

**Can we have one entry point with domain agents behind it?** Yes: a profile (an agent with an agent router) over the domain agents. Grant USAGE on each domain agent with its department role; the router only sees the ones the caller may use (others are dropped with 399569), and each domain agent runs as the caller.

**Does MCP change any of this?** No. The MCP agent tool runs the same agent as the token's user. Expose only the agent on that server, and remember tool results leave Snowflake for the client and its model provider.

**How does the external app authenticate per user?** External OAuth: the app forwards the user's IdP token; Snowflake maps the upn claim to LOGIN_NAME and takes the role from the token scope. See `lab/external_oauth.sql`.

## After the talk

- Share the deck link and the replay report (`report/` publishes with the repo's GitHub Pages).
- Offer the lab: `./demo.sh setup -c <connection>`, `build --yes`, `record --yes`.
- Stop `./demo.sh live` (Ctrl+C).
- When you're done with the demo for good: `./demo.sh teardown --yes`.
