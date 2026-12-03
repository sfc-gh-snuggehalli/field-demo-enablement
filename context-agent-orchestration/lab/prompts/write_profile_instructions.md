# Cortex Code prompt: draft the profile's routing instructions

Paste this into Cortex Code (connected to the demo account). It drafts the `P2_EXPLICIT`
instructions and subagent descriptions from what the specialists actually do, then you review
the diff against `lab/agents/specs/profile_p2_explicit/agent_spec.yaml` before committing.

---

Draft orchestration instructions and subagent descriptions for the profile
`CONTEXT_ORCH_DEMO.AGENTS.MERIDIAN_PROFILE`, whose router routes to these specialists:
`MERCHANT_INTELLIGENCE_AGENT`, `GTM_AGENT`, `PRODUCT_360_AGENT`, `PARTNER_360_AGENT`,
`ACCOUNT_JOURNEY_AGENT` (all in `CONTEXT_ORCH_DEMO.AGENTS`).

1. For each specialist, run `DESCRIBE AGENT` and read its instructions, tools and the semantic
   view(s) behind its Analyst tool (`DESCRIBE SEMANTIC VIEW`): metrics, their comments, synonyms
   and verified queries.
2. Read the Business Ontology terms in the `Meridian Metrics` domain
   (`SYSTEM$GET_ONTOLOGY_TERM_LIST`) for the governed definitions.
3. Read the last 30 days of questions people asked these agents and the thumbs-down feedback in
   `CONTEXT_ORCH_DEMO.OPS.APP_FEEDBACK` (`NEEDS_REVIEW = TRUE`), and note questions that were
   routed to the wrong specialist.
4. Write the instructions in exactly these sections:
   - `## Specialists`: one entry per specialist with *Covers*, *Tools* and *Send it questions about*.
   - `## Routing rules`: one specialist by default; when to use Account Journey; rewrite follow-ups
     as self-contained questions (specialists do not see the conversation).
   - `## Multi-specialist questions`: split, call, combine; cite each specialist; never invent a join key.
   - `## Consistency rules (carry through all handoffs)`: the governed definitions from step 2 and
     one time window per question.
   - `## Clarification and scope`: one clarifying question when the meaning changes the number;
     decline what no specialist covers; say which part could not be answered instead of presenting
     a partial answer as complete.
5. Write one subagent `description` per specialist (the router reads only name, display name and
   description, and users can see them in refusals, so describe the domain, never who may use it).
6. Show me the result as a diff against `lab/agents/specs/profile_p2_explicit/agent_spec.yaml`.
   Do not deploy it. After I approve, I run `./demo.sh agents` and `./demo.sh evals --suite profile`.
