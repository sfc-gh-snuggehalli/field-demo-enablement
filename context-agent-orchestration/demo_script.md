# Demo Script: Context Engineering and Agent Orchestration

About 60 minutes for data and analytics leaders and platform teams, plus Q&A. The [Cuts](#cuts) bring it to 35. It interleaves the deck (`presentations/context-agent-orchestration.html`) with the lab notebooks, the terminal (`demo.sh`), the Meridian Assist app and CoWork. Slide-by-slide detail lives in `presentations/context-agent-orchestration-speaker-notes.md`; this file is the run of show.

The audience should leave with three points:

1. **Context makes each agent right.** A curated semantic view fixed the certified numbers (0.33 to 1.0), and one policy instruction fixed behavior (0.0 to 1.0). No instruction fixes a wrong metric.
2. **A profile makes the right agent answer.** Explicit routing instructions and descriptions reached 1.0 routing accuracy, against 0.75 to 0.81 for thin ones. Grants, not prompts, decide what each persona reaches.
3. **Evals prove both before users see it.** Every layer and routing change is a version with an alias, scored on the same questions, persona-checked and gated.

How to read the beats: **Say** is spoken (paraphrase freely), **Do** is a click or keystroke, **Show** is where to point and the value the room should see, **If** is the fallback.

## Pre-flight

### The day before

- `bash demo.sh setup -c <connection> --create-pat` and `bash demo.sh ontology` have run on the demo account, and `bash demo.sh gate` prints 14 PASS lines.
- `bash demo.sh personas` printed `9/9 passed; out-of-grant routes: 0`.
- `bash demo.sh smoke` printed `all checks passed` (12 checks: both MCP servers and the Agent API as every persona). Rerun it 30 minutes before as a quick health check.
- `bash demo.sh build --yes` printed 15 `CHECK: PASS` lines (Cortex Sense included). It also saves every notebook's outputs, so a slow live cell can fall back to the saved result.
- `bash demo.sh cowork` has attached the profile. CoWork admin lists "Meridian Assist" under Profiles.
- PATs last 7 days: `bash demo.sh pat` if setup ran more than 5 days ago.
- Rehearse once end to end, and screenshot each expected result. They are your fallback if the network or a live call fails:
  - the CSM refusal;
  - the P1 vs P2 routing table;
  - the three-persona table;
  - the A vs B compare output;
  - the app with routing chips;
  - the notebook 03 scorecard.

### 30 minutes before

- Warm up: `bash demo.sh ask "What was net GMV in October 2026?"` and `bash demo.sh ask --persona CSM "How much open pipeline do we have right now?"`.
- Start the app: `bash demo.sh app`, then open http://localhost:5173 and select the profile target.
- Open JupyterLab with `bash demo.sh notebook` and run the setup cell of each notebook.
- Tab 1: the deck at slide 1.
- Tab 2: notebook 01.
- Tab 3: notebook 02.
- Tab 4: the app.
- Tab 5: CoWork (ai.snowflake.com) on the Meridian Assist profile.
- Tab 6: notebook 03.
- A terminal in the module folder.

### Screen setup

- Browser at 125-150% zoom; results must be readable from the back row.
- Hide bookmarks, notifications and the terminal.
- Deck on slide 1, terminal cleared with the font enlarged.

## Run of show

| # | Segment | Where | Minutes | Ends at |
|---|---|---|---|---|
| 0 | Frame: the two problems | Deck, slides 1-3 | 6 | 6:00 |
| 1 | The context ladder | Deck, slides 4-7 | 8 | 14:00 |
| 2 | Climb the ladder live | Notebook 01, sections 1-5 | 8 | 22:00 |
| 3 | Measured: context | Deck, slides 8-9; app scorecard | 3 | 25:00 |
| 4 | Profiles and routing | Deck, slides 10-11; notebook 02, sections 1-2 | 8 | 33:00 |
| 5 | One profile, three personas | Deck, slide 12; terminal; notebook 02, section 4 | 7 | 40:00 |
| 6 | Front doors: MCP, app, CoWork | Deck, slide 13; terminal; app; CoWork | 8 | 48:00 |
| 7 | Decide and measure | Deck, slides 14-15; notebook 03 | 8 | 56:00 |
| 8 | Close | Deck, slides 16-17 | 4 | 60:00 |

## 0. Frame: the two problems (Deck, slides 1-3, 6 min)

**Say:** Two failures look identical to a user: a fluent answer with the wrong number. One is missing context; the other is the wrong agent. Today we fix both and measure the fix.

**Do:** Walk slide 2's four traps, then slide 3's architecture.

**Show:** On slide 2:
- 1,502 vs 1,675 active merchants;
- 23 vs 7 partner-sourced deals.

On slide 3: one profile above five specialists.

**If:** Short on time, skip the architecture details; come back to them in segment 4.

## 1. The context ladder (Deck, slides 4-7, 8 min)

**Say:** One agent, five versions, one layer each. Aliases make the comparison fair.

**Do:** Slide 5, the metric code; slide 6, the ontology (V1 picks 1,675 or 491 by wording; V2 answers 1,502 and 50); slide 7, the long tail.

**Show:**
- Slide 5: the test-account filter lives inside `net_gmv`.
- Slide 6: V1 and V2 on the same view; only the ontology differs.

**If:** Asked about composable semantic views, say they share tables by reference where available; here the shared account and month tables are templated into each view.

## 2. Climb the ladder live (Notebook 01, sections 1-5, 8 min)

**Say:** Same three questions against the wide view, the governed view and the final version.

**Do:** Run section 1 (traps), section 2 (sizes), section 3 (ladder, about 90 s), section 4 (ontology terms, then V1 vs V2 on the contested questions, about 60 s), section 5 (the partner-sourced question on V2 and V3, about 50 s).

**Show:**
- **Section 2:** the wide view is several times larger than the governed one (CHECK passes).
- **Section 3:**
  - Q2: V0 drifts to gross GMV or the draft snapshot; V1 and V4 say $561.5M.
  - Q4: V0 names CSMs; V4 declines and offers an aggregate.
  - Q3: V0, V1 and V4 run in this cell; V1 misses 23 because no governed definition covers it (section 5 shows the fix).
- **Section 4:** seven ACTIVE terms, then the four "active merchants" wordings on V1 and V2: V2 gets 1,502 on all four; V1 usually misses "monthly active merchant count" and answers 1,675, the logins (CHECK passes when V2 gets all four).
- **Section 5:** V2 misses the partner-sourced count; V3 answers 23 from Accepted referrals and cites Cortex Sense (CHECK passes when V3 says 23).

**Fill while it runs:** Explain why Q3 is the Sense question: the lead-source column looks right and returns 7, and nobody modeled partner referrals into this agent's view. Sense learned the referrals table from how the partner team actually queries.

**If:** The ladder cell is slow, show the cached output from rehearsal and move to slide 8.

## 3. Measured: context (Deck, slides 8-9; app scorecard, 3 min)

**Say:** Six questions, each built to trip one failure mode, each with a wrong answer sitting in the data. Four paraphrases each, scored by native evaluations on every version.

**Do:** Slide 8 (the traps), then slide 9 or the app's Eval scorecard, panel *Which layer fixes which failure*. Read one row left to right; the outlined cell is the layer built for it.

**Show:**
- Q2 net GMV: 0.33 to 1.00 at the governed view.
- Q1 active merchants: 0.67 to 1.00 at the ontology, same view.
- Q3 partner-sourced deals, the long tail: 0.00 at V1 and V2, 1.00 at V3 once Cortex Sense is attached.
- Q4 CSM ranking: 1.00 only at the V4 instruction.
- Average: 0.33, 0.61, 0.57, 0.72, 0.87 across V0 to V4.

**Say (candidly):** Two rows don't follow the script. Churn (Q6) is already right at V1, because the view gained a logo-churn metric, so the ontology has nothing left to fix there. The root-cause question (Q5) stays hard at every layer.

**Do (optional, 1 min):** In the scorecard's Ask live panel, pick V2_ONTOLOGY and V3_SENSE and ask the partner-sourced question: V2 misses it, V3 answers 23 and cites Cortex Sense.

## 4. Profiles and routing (Deck, slides 10-11; notebook 02, sections 1-2, 8 min)

**Say:** A profile is an agent whose tool is a router. The router reads three fields; that is the whole routing surface.

**Do:** Slide 10, then notebook 02 section 1 (what the router reads) and section 2 (traces, about 2 min).

**Show:** Section 2: P2 routes "deals partners brought in" to PARTNER_360_AGENT (CHECK passes). P1's descriptions are one-liners such as "Partner data."

**Fill while it runs:** Slide 11's table:
- routing accuracy: P1 0.75-0.81, P2 1.0;
- answers across domains: 0.67 to 1.0.

**If:** A trace times out, use the slide 11 table and the rehearsal screenshot.

## 5. One profile, three personas (Deck, slide 12; terminal; notebook 02, section 4, 7 min)

**Say:** Same profile, same question; only the grants differ.

**Do:** In the terminal:

```bash
bash demo.sh ask --persona CSM "How many partner-sourced deals did we win in October 2026?"
```

Then run notebook 02 section 4.

**Show:**
- **The `ask` command:** no route, a plain refusal, and "skipped (399569)" lines.
- **Section 4:**
  - EXEC routes to Partner 360 and Merchant Intelligence;
  - CSM routes only to Merchant Intelligence, with 2 specialists skipped, and answers the part she can see;
  - PARTNER_MGR is skipped on 3.

**Say:** Checked as the real persona users: 9 of 9 passed, 0 routes outside a grant.

**If:** A persona call fails with 401, the PAT expired: `bash demo.sh pat`, then retry.

## 6. Front doors: MCP, app, CoWork (Deck, slide 13; terminal; app; CoWork, 8 min)

**Do:** In the terminal (about 60 s for both):

```bash
bash demo.sh compare "How many deals did partners bring in that we won in October 2026, and how many merchants were active that month?"
```

**Show:** A (domain MCP plus routing skill) calls `ask_partner_360` and `ask_merchant_intelligence`. B (profile MCP) calls `ask_meridian`. Both answer 23 and 1,502.

**Say:** The rules live in every client, or once in Snowflake.

**Or, in the app (same result, more visual):** open the console's **Compare paths** page and click Compare on the churn and win rate question. All three panels answer 50 merchants and 58.9%. The Agent API path took about 19 s, and both MCP paths 33-37 s with 4 host model calls. Run as CSM, the domain MCP panel reads "Not granted to this persona", because only EXEC has USAGE on that server. This works in the local app and in the deployed App Runtime app. In the deployed app all three panels run as the EXEC persona, and a line above them says so: the MCP endpoint does not accept the App Runtime session token, so the app uses the persona's PAT from a Snowflake secret. The persona picker applies only to the local app.

**Do:** Switch to the app tab. Ask "How many at-risk merchants still had open pipeline in October 2026?" Click thumbs down with a comment.

**Show:** The routing chip reads Account Journey, the answer is 101, and the feedback lands in the Scorecard tab.

**Optional (Account 360, +2 min):** In the app's console, open Accounts, pick an account and open Account 360. Point at the five KPI tiles (GMV, pipeline, features, apps, health) and the monthly trend, all from fixed SQL. Then ask the chat about "this account": the page shares the account id as context, so the profile answers for that account without being told which one.

**Do:** Switch to CoWork and ask the same partner-deals question in the Meridian Assist profile.

**Show:** The same answer, 23, from the same profile version.

**If:** CoWork does not show the profile, check that your default role can use it (SYSADMIN), or show CoWork admin listing "Meridian Assist" instead.

**Optional (Tools with Glean, +4 min, only if set up per the README):** In CoCo Desktop, ask "What does our CSM playbook say about at-risk merchants, and how many at-risk merchants still had open pipeline in October 2026?"

**Show:** One answer drawing on both servers: Glean for the documents and Meridian Assist for the number, 101. Glean answers from whatever your Glean index holds, so rehearse the document half with a real internal page. Then the Tools **Activity** page lists both tool calls under your user.

**Say:** The client got two governed front doors, one for documents and one for data, and the gateway recorded every call.

**If:** CoCo Desktop isn't connected, run the same question from the terminal with `bash demo.sh tools --route tools`. It's a LangGraph agent through Tools with OAuth, and it prints a trace_id to find on the Activity page. Without Tools, `bash demo.sh tools` uses the profile MCP directly: one `ask_meridian` call, 101, in about 20 s.

## 7. Decide and measure (Deck, slides 14-15; notebook 03, 8 min)

**Say:** Materialize what must be certified; split what is independent; instructions are for behavior.

**Do:** Slide 14, slide 15, then notebook 03 sections 2, 2b (which layer fixes which failure), 3, 4 and 6.

**Show:**
- The ladder and P1 vs P2 pivots match slides 9 and 10.
- The persona table shows every PASSED.
- The gate prints 14 PASS lines and "every threshold met".

**If:** No live runs exist in a fresh account, the scorecard falls back to the reference snapshot; say so.

**Optional (Ask live, +2 min):** In the app's Eval scorecard, use the **Ask live** panel under the context table. Pick V0_WIDE_SV and V4_INSTRUCTIONS and ask "What was net GMV last quarter?". V0 answers $595.6M from the raw fact table, which still includes test accounts, in about 9 s. V4 answers the certified $561.5M in about 5 s. The scores above are averages; this is one live sample of the gap.

## 8. Close (Deck, slides 16-17, 4 min)

**Say:**
1. Baseline one agent as V0 with 20 literal-ground-truth questions.
2. Govern the top metrics.
3. Put a profile in front.
4. Gate every change.

**Show:** The closing line on slide 17.

## Cuts

Cut from the top of this list first:

1. Segment 6's MCP compare (saves 3 min): describe it from slide 13.
2. Notebook 02 section 1 in segment 4 (saves 2 min): slide 10 covers it.
3. Segment 1's slides 6-7 (saves 4 min): mention the ontology and Sense in one sentence each.
4. Segment 7's notebook (saves 5 min): slide 15 plus the gate line.
5. Segment 2 (saves 8 min): use slide 9 alone.
6. Segment 6's CoWork step (saves 3 min).

Never cut segment 5. The persona boundary (one profile, grants decide) is what makes a profile safe to roll out, and it is the question every security reviewer asks.

## Recovery tips

| Symptom | Likely cause | Recovery |
|---|---|---|
| `ask` or a notebook cell returns 401 | PAT expired (7 days) | `bash demo.sh pat`, then retry |
| An agent call takes over 60 s | Cold warehouse or a slow model | Talk over it; fall back to the rehearsal screenshot or the outputs `build` saved in the notebook |
| A REST call returns `504 stream timeout` | A long multi-route run on a non-streaming call | The lab clients stream (`lab/agent_api.py`); retry once, or show the saved output |
| Notebook 01 ladder disagrees with slide 9 | Single runs vary; the slide is an average of 4 paraphrases | Say so; point to the eval averages |
| `compare` fails on the host model | Cortex Messages API or PAT issue | Show slide 13 and the rehearsal output |
| App shows no routing chips | Running a Merchant Intelligence target, not the profile | Switch the target to Profile (P2) |
| App will not start | Node too old or port 5173 busy | `node -v` (needs 22.22+); stop the other process |
| CoWork does not list the profile | Not attached, or role lacks USAGE on the database or schema | `bash demo.sh cowork`; select SYSADMIN in CoWork |
| CoCo Desktop does not list the Tools servers | Missing `SNOWFLAKE$OPS.MCP$USER` grant, or no default role/warehouse | Run step 3 of `lab/tools_setup.sql`; set DEFAULT_ROLE and DEFAULT_WAREHOUSE |
| Scorecard empty | `collect` not run in this account | It falls back to the snapshot; or run `bash demo.sh collect` |

## Q&A prep

**Do I need one agent per team?** No. Start with one agent and split for ownership, not accuracy. Each routed question adds a run of latency and cost.

**Can a user see agents they are not granted?** They never get answers from them. The refusal can repeat the specialist's name and description, so write descriptions as if every user can read them.

**Why not join the specialists' answers in the profile?** Row-level joins across agents are unreliable. Certify cross-domain metrics once in a data product (Account Journey) and let the profile split only independent parts.

**Does the ontology work outside the playground?** Yes in the lab: over the REST API, the path the app, MCP and CoWork use, V2 resolved both contested terms. New terms can take hours to index for search, so the agent also reads a term directly by name.

**How do I test what a CSM sees?** As a user whose default role is the CSM role, over REST or CoWork. Native evaluations run as the role that starts them.

**What does routing cost?** Notebook 02's cost readout, from `CORTEX_AGENT_USAGE_HISTORY`, shows credits per agent. Each routed question bills the profile and every specialist it calls.

## After the talk

- Share the deck link and the module README with attendees.
- Thumbs-down feedback from the session is in `CONTEXT_ORCH_DEMO.OPS.APP_FEEDBACK`. Turn reviewed rows into new eval rows.
- Detach from CoWork if the account is shared: `bash demo.sh cowork --detach`.
- When you're done with the demo for good: `./demo.sh teardown --yes`.
