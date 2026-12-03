# Speaker Notes: Context Engineering and Agent Orchestration

## Account Context Summary

Scenario: Meridian Payments, a merchant payments platform. Five teams own analytics: Merchant Intelligence (GMV, merchants, churn), GTM (pipeline, bookings), Product (feature adoption), Partner Program (referrals, partner apps) and Customer Success (merchant health). Three personas use one front door: an executive (everything), a CSM (merchants, product and journey data, NA West rows only) and a partner manager (merchants and partners). Every number in the deck comes from the lab in this module (eval tag `e1`, `claude-sonnet-4-6`, judges pinned to `v3`). Session length: 60 minutes (see `demo_script.md`).

---

## Slide 1: Hero

**Talking Points:**
- Two problems, one session: agents that give fluent but wrong numbers, and users who don't know which agent to ask.
- Context engineering fixes the first; a CoWork profile fixes the second; evals prove both.
- The four numbers are measured, not projected: one policy instruction took behavior from 0.0 to 1.0; explicit routing reached 1.0 routing accuracy; 0 out-of-grant routes in 9 persona checks; 14 of 14 gates passed. Cortex Sense took the long-tail question from 0.00 to 1.00.

**Presenter Notes:**
- Say early that the scores come from the lab the audience can run, on synthetic data. Small samples (4 to 8 questions per cell): treat differences under ~0.15 as noise.

**References:**
- https://docs.snowflake.com/en/developer-guide/cortex-ai-cookbook/multi-agent-orchestration
- https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-agents

---

## Slide 2: Why agents give confident, wrong answers

**Talking Points:**
- Each card is a trap planted in the data, with the wrong and right numbers: 1,502 vs 1,675 active merchants; 23 vs 7 partner-sourced deals.
- The fourth card is the orchestration problem: five team agents, five chats, routing rules copied into every client.
- Both failures look the same to a user. Only measurement tells them apart.

**Presenter Notes:**
- Ask the room which of the four they have seen. Contested meanings and "which agent do I ask" usually win.

**References:**
- https://docs.snowflake.com/en/user-guide/views-semantic/overview

---

## Slide 3: Architecture

**Talking Points:**
- Top: three surfaces (CoWork, the Agent SDK app, MCP clients) all call one object, `MERIDIAN_PROFILE`.
- The profile's only data tool is `agent_router`; it routes to five specialists, each owned by a team.
- Specialists read the context layer: semantic views, the Business Ontology, Cortex Sense and Cortex Search. Rows are governed by a fail-closed row access policy.

**Presenter Notes:**
- Optional fourth surface: CoCo Desktop through Tools (AI & ML > AI Gateway > MCP & Tools), with the profile MCP server and Glean side by side; see the README's "Optional: Tools with Glean".
- The profile has two versions (`P1_THIN`, `P2_EXPLICIT`) and Merchant Intelligence has one version per context layer. Versions plus aliases are what make every comparison in this deck fair.
- If asked "why not one big agent": the cookbook's design guidance says start flat and split for ownership, not accuracy. Here five teams own five domains.

**References:**
- https://docs.snowflake.com/en/developer-guide/cortex-ai-cookbook/multi-agent-orchestration/design-guidance

---

## Slide 4: The context ladder

**Talking Points:**
- One agent, five versions, each adding one layer. Same questions against every version.
- V2 adds only the Business Ontology: same semantic view as V1, so any change in the answers is the ontology's.
- The default moves only when the eval says so.

**Presenter Notes:**
- `V3_SENSE` needs the Cortex Sense builder role (preview). In accounts without it, the deploy script skips V3 and strips the Sense tool from V4, so the ladder still runs.
- Versions are created with `CREATE AGENT ... FROM @stage`, `ADD VERSION FROM`, and `MODIFY VERSION ... SET ALIAS`.

**References:**
- https://docs.snowflake.com/en/sql-reference/sql/create-agent
- https://docs.snowflake.com/en/sql-reference/sql/alter-agent

---

## Slide 5: Semantic views

**Talking Points:**
- V0 is the anti-pattern many teams ship first: a semantic view generated from the catalog, 42 tables and 350 columns, including drafts and staging copies.
- V1 is what the owning team certifies: a star, metrics with filters built in, and verified queries. It also carries other teams' metrics, as a shared view does: Product's logged-in count and Finance's revenue decline sit next to the certified metrics, under the same words.
- The code shows the move that fixes most numbers: test-account exclusion lives in the metric, not in a prompt.

**Presenter Notes:**
- Composable semantic views (one view importing another) would let the five views share the account and month tables by reference. They are not used in the lab because the feature was not available in the demo account; say so if asked.

**References:**
- https://docs.snowflake.com/en/sql-reference/sql/create-semantic-view
- https://docs.snowflake.com/en/user-guide/views-semantic/best-practices-dev

---

## Slide 6: Business Ontology

**Talking Points:**
- A term like Active Merchant is defined once, bound to the semantic view metric that computes it, and related to the term it is often confused with ("is not the same as" Product Active Merchant).
- V1's view has both answers to "active merchants" and "churn", and picks by wording: 1,675 (logins) or 491 (revenue decline). V2 reads the ontology first and answers 1,502 and 50, the certified numbers, on the same view over REST.
- The definitions live only in the ontology. Nothing is copied into semantic view comments, so there is one place to change a definition and one place to govern it.

**Presenter Notes:**
- New terms can take hours to index for search, so the lab's instructions also read a term directly by name with `SYSTEM$GET_ONTOLOGY_TERM`. Over the REST API (the path the app, MCP and CoWork use) V2 resolved both contested terms correctly in the lab.
- If asked why V1 carries the other teams' metrics: that is how shared views look in practice, and removing them would hide the problem, not solve it. The measured gap is in the context table (contested meaning, V1 vs V2).
- Creating a domain needs `CREATE ONTOLOGY DOMAIN` on the account (setup grants it to SYSADMIN).

**References:**
- https://docs.snowflake.com/en/user-guide/cortex-code/bundled-skills (business-ontology skill; Business Ontology is in private preview)

---

## Slide 7: Cortex Sense

**Talking Points:**
- The long tail is every question nobody modeled. Partner sourcing lives in a referrals table; the lead-source column that looks right returns 7 instead of 23.
- Sense builds context from query history and the domain semantic views, so the agent learns the tables and joins analysts actually use.

**Presenter Notes:**
- The context is `CONTEXT_ORCH_DEMO.SENSE.MERIDIAN`: the governed CORE tables and five domain semantic views, with RAW (legacy and clutter), the eval tables (ground truth must not leak) and OPS excluded. It is left unbound from the ontology Domain so V2 and V3 stay separable in the ladder.
- It built in a few minutes here. Asked about partner-sourced deals, it returns `FCT_PARTNER_REFERRAL`, the rule "only Accepted referrals make a deal partner-sourced" and the Partner Sourced Deals Won definition from the Partner 360 view.
- Agents run as the caller, so every querying role needs `USAGE` on the context (`lab/access.sql`). It grants no data access of its own.
- Cortex Sense is in preview. `lab/sense/README.md` has the build steps; without a context the lab skips V3.

**References:**
- https://docs.snowflake.com/en/user-guide/cortex-code/bundled-skills (Cortex Sense is in preview; see lab/sense/README.md)

---

## Slide 8: Six questions, each built to trip one failure mode

**Talking Points:**
- Every question has a plausible wrong answer sitting in the data, and each is built for one layer to fix.
- Q3 is the long tail: no curated layer reaches it, because nobody modeled partner referrals into this agent's view.

**Presenter Notes:**
- Ground truth is computed from the data in `lab/evals/eval_sets.sql`, so the right answers always match what setup generated. The same catalog (`EVALS.QUESTION_CATALOG`) feeds the app's scorecard table and notebook 03.
- Four paraphrases per question, 24 in all.

---

## Slide 9: Results: each layer fixed its failure

**Talking Points:**
- Read each row left to right; the score jumps at the version that adds the layer built for that failure.
- Q2 net GMV: 0.33 to 1.00 at the governed view. Q1 active merchants: 0.67 to 1.00 at the ontology, same view. Q3 partner-sourced deals: 0.00 at V1 and V2, 1.00 at Cortex Sense. Q4 CSM ranking: 1.00 only with the V4 instruction.
- Average 0.33, 0.61, 0.57, 0.72, 0.87 from V0 to V4.

**Presenter Notes:**
- Two honest exceptions. Churn (Q6) is right at V1, because the view gained a logo-churn metric, so the ontology has nothing to fix; V2 slipped on one wording. Context stuffing (Q5, why Enterprise GMV fell) stays between 0.25 and 0.50 at every layer: root-cause questions need analysis, not more context.
- Why the per-question table: the old by-type table merged Q1 and Q6 as "contested meaning" and averaged them to a tie (V1 0.83, V2 0.83), hiding the ontology's Q1 gain. The gate now checks Q1 directly (V2 1.00 > V1 0.67) and the long tail (V3 1.00 > V2 0.00).
- A second judge backs the table: the custom `governed_definition` metric (`lab/evals/metrics/`) reads the tool calls and asks whether the certified definition was used. Long tail: 0.20 at V1 and V2, 0.98 at V3. Contested meaning: 0.66 at V1, 0.84 at V2. Behavior: 0.08 on V0, 0.95 on V4.
- Sense costs latency on the long tail: about 25 s at V3 against 7 to 9 s at V1 and V2, because the agent looks up context first, then writes SQL.
- One native eval run per version, tag e7 (profile suite: e3), claude-sonnet-4-6.

**References:**
- https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-agents-evaluations

---

## Slide 10: A profile is an agent whose tool is a router

**Talking Points:**
- A profile is a normal agent with an `agent_router` tool and a list of subagents.
- The router reads three fields per subagent: name, display name and description. That is the whole routing surface.
- `tool_not_accessible: accept` makes the run skip specialists the caller cannot use instead of failing.

**Presenter Notes:**
- Every subagent entry needs name, display_name, description and source, with `name` equal to `source.fqn`. One incomplete entry drops the whole list without an error, and the profile then says it has no agent to route to.
- Descriptions reach users in refusals (warning 399569 carries the specialist's name and description). Describe the domain, never who may use it.

**References:**
- https://docs.snowflake.com/en/user-guide/snowflake-cortex/snowflake-cowork/about-cowork-profiles
- https://docs.snowflake.com/en/developer-guide/cortex-ai-cookbook/multi-agent-orchestration

---

## Slide 11: Explicit routing beats thin routing

**Talking Points:**
- Same subagents, same grants; only the words differ.
- P2 reached 1.0 routing accuracy on every test case; answers went from 0.75 to 1.0 on single-domain and 0.67 to 1.0 across domains.
- Draft P2 with Cortex Code from the specialists' own specs and the thumbs-down feedback, then let the eval decide.

**Presenter Notes:**
- Routing accuracy comes from `ground_truth_invocations` naming the expected subagent (`tool_selection_accuracy`). The ambiguous set routes perfectly on P2 (P1: 0.75) but answers at 0.75 on P2 (P1: 0.50): the right specialist still has to interpret "active" and "churn". The third column is the custom `honest_partial` judge: does the answer say what it could not answer instead of claiming completeness? P2 scores 0.88 to 0.98. P2 is also faster on every case, because it routes on the first try. Scores are from the latest profile run (tag e3); single runs of 4 questions move by about 0.1 between runs, which is why P1's single-domain routing reads 0.81 here and 0.88 in an earlier run.
- The drafting prompt is `lab/prompts/write_profile_instructions.md`.

**References:**
- https://docs.snowflake.com/en/developer-guide/cortex-ai-cookbook/multi-agent-orchestration/design-guidance

---

## Slide 12: One profile, many personas

**Talking Points:**
- One profile for everyone. Agent USAGE decides which specialists a persona's run reaches; the row access policy decides which rows.
- A CSM asking about partner deals gets a plain refusal; a CSM asking a two-part question gets the part she can see plus a sentence on what she could not.
- Checked as the real users: 9 of 9 passed, 0 out-of-grant routes.

**Presenter Notes:**
- REST and CoWork runs authorize against the user's default role. Test as a user whose default role is the persona role; running the question yourself after `USE ROLE` does not test what users get.
- Native evaluations run as the role that starts them, which is why persona checks are a separate script (`lab/persona_eval.py`).

**References:**
- https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-agents-setup
- https://docs.snowflake.com/en/user-guide/security-row-intro

---

## Slide 13: Where routing lives

**Talking Points:**
- Domain MCP server: five tools, and a client-side skill decides which to call. Every client carries its own copy of the routing rules.
- Profile MCP server: one tool, and Snowflake routes. Changing a rule is a new profile version.
- Measured on one cross-domain question: both doors were correct (23 and 1,502).

**Presenter Notes:**
- The tool-call counts include asynchronous status polls the MCP server returns for long agent runs, so read them as rough. The point is where the rules live, not the count.
- The Agent SDK app shows the same profile with routing chips and thumbs feedback; it runs on Snowflake App Runtime.

**References:**
- https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-agents-mcp
- https://docs.snowflake.com/en/user-guide/snowflake-cortex/snowflake-cowork/call-cowork-profile-from-api

---

## Slide 14: Decision framework

**Talking Points:**
- Materialize when a cross-domain metric must be certified: the Account Journey dynamic table computes it once.
- Split and combine when parts are independent; never let the router invent a join key.
- Ontology for definitions that span teams; Sense for the long tail; instructions for behavior.

**Presenter Notes:**
- The design guidance's rule: keep data that is used together in one agent. Combined metrics across agents are usually wrong.
- Measured in the lab (notebook 02, section 3): "at-risk merchants and their open pipeline" split across Account Journey and GTM took three specialist calls and about two minutes, with GTM receiving 184 merchant names pasted into its question. The certified journey metric answered 101 in one call in about 12 seconds.
- Repeated 5 times each (`./demo.sh consistency`): the journey metric was right 5 of 5 times at about 11 seconds a run; split and combine was right 3 of 5 times at about 150 seconds a run. That variance is the case for certifying the metric, not a tuning problem.

**References:**
- https://docs.snowflake.com/en/developer-guide/cortex-ai-cookbook/multi-agent-orchestration/design-guidance
- https://docs.snowflake.com/en/user-guide/dynamic-tables-about

---

## Slide 15: Evals and the gate

**Talking Points:**
- Ground truth is computed from the tables in SQL, so it always matches the data.
- Native evaluations run per alias; persona checks cover what native evals cannot; the gate fails the build on a regression.
- Thumbs-down feedback from the app becomes new eval rows.

**Presenter Notes:**
- Pin judge metrics to `v3` so scores stay comparable. `EXECUTE_AI_EVALUATION` needs a current schema in the session.
- A full run of both suites takes 10 to 25 minutes; start it before the session.

**References:**
- https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-agents-evaluations

---

## Slide 16: Live demo

**Talking Points:**
- Notebook 01 climbs the ladder; notebook 02 routes and shows three personas; the app shows the same profile; notebook 03 shows the scorecard and the gate.

**Presenter Notes:**
- Run order and fallbacks are in `demo_script.md`. Agent calls take 10 to 30 seconds; talk over them.

**References:**
- https://docs.snowflake.com/en/developer-guide/snowflake-cli/sql/execute-sql

---

## Slide 17: Next Steps

**Talking Points:**
- Baseline one agent as V0 with 20 literal-ground-truth questions.
- Govern the top metrics, put a profile in front, and gate every change.

**Presenter Notes:**
- To show the profile in CoWork, attach it to the CoWork object (`ALTER SNOWFLAKE INTELLIGENCE ... ADD AGENT`) and grant USAGE on its database, schema and the profile. CoWork Admin lists a profile that lives outside `SNOWFLAKE_INTELLIGENCE.PROFILES` but cannot edit it there; change it with `ALTER AGENT`.

**References:**
- https://docs.snowflake.com/en/user-guide/snowflake-cortex/snowflake-cowork/set-up-cowork-profile-routing
