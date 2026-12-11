# Snowflake AI/ML Demo Kit

Hands-on Snowflake AI/ML demo modules

---

## Table of Contents

- [Overview](#overview)
- [Modules](#modules)
- [Repository Structure](#repository-structure)
- [Getting Started](#getting-started)
- [Presentation Format](#presentation-format)

---

## Overview

This repository contains enablement modules covering Snowflake features. Each module
includes an HTML slide deck, companion speaker notes, and (where applicable) a
hands-on lab with SQL setup and a notebook.

Some modules set themselves up in one step, and their README has a prompt to paste
into Cortex Code that does it for you. The Cortex AI Gateway, likely-to-sell and multi-agent MCP
modules: install [uv](https://docs.astral.sh/uv/) (`brew install uv`), then run `./demo.sh setup` in the
module folder (`./demo.sh --help` lists the other commands). The Cortex Agent SDK
module: run `./setup.sh`, then `cd app && npm run dev`.

<!-- MODULE_TABLE_START -->
| Module | Audience | Format | Presentation |
|--------|----------|--------|--------------|
| AI Functions: Customer Experience Telemetry | Data & Analytics teams | Presentation + Hands-on Lab | [View](https://sfc-gh-snuggehalli.github.io/field-demo-enablement/cx-ai-functions/presentations/cx-ai-functions.html) |
| Donor Lapse/Churn Intelligence: Snowflake ML → Agent | Engineering leadership (VP-level) & data science / ML platform teams | Presentation + Hands-on Lab | [View](https://sfc-gh-snuggehalli.github.io/field-demo-enablement/donor-churn-ml/presentations/donor-churn-ml.html) |
| Migrating GTM AI: Claude Code + MCP → Cortex Agents + CoWork | Sales engineers & data/AI teams | Presentation + Hands-on Lab | [View](https://sfc-gh-snuggehalli.github.io/field-demo-enablement/gtm-agents-migration/presentations/gtm-agents-migration.html) |
| Semantic Views & the AI-BI Stack on Snowflake | Field SEs, marketing/analytics teams & data engineers | Presentation + Hands-on Lab | [View](https://sfc-gh-snuggehalli.github.io/field-demo-enablement/sms-marketing-ai/presentations/sms-marketing-ai.html) |
| Proactive Retail Intelligence with Snowflake Cortex | Data & analytics engineers, ML/platform teams & product leaders | Presentation + Hands-on Lab | [View](https://sfc-gh-snuggehalli.github.io/field-demo-enablement/proactive-retail-intelligence/presentations/proactive-retail-intelligence.html) |
| Cortex Search: BYO Embeddings & Cost Optimization | Data engineers, platform teams & solutions architects | Presentation + Hands-on Lab | [View](https://sfc-gh-snuggehalli.github.io/field-demo-enablement/cortex-search-cost/presentations/cortex-search-cost.html) |
| Cortex AI Gateway: Govern, Observe and Optimize Every LLM Call | SEs, platform engineers & AI governance teams | Presentation + Hands-on Lab + App | [View](https://sfc-gh-snuggehalli.github.io/field-demo-enablement/ai-gateway/presentations/ai-gateway.html) |
| Cortex AI Gateway for Retail Analytics: Govern, Observe and Optimize Every LLM Call | SEs, platform engineers & retail analytics teams | Presentation + Hands-on Lab + App | [View](https://sfc-gh-snuggehalli.github.io/field-demo-enablement/ai-gateway-retail/presentations/ai-gateway.html) |
| Cortex AI Gateway for Medical Device Field Sales: Govern, Observe and Optimize Every AI Call | SEs, platform engineers & medtech commercial teams | Presentation + Hands-on Lab + App | [Part 1](https://sfc-gh-snuggehalli.github.io/field-demo-enablement/ai-gateway-medtech/presentations/agent-build.html) · [Part 2](https://sfc-gh-snuggehalli.github.io/field-demo-enablement/ai-gateway-medtech/presentations/ai-gateway.html) |
| Building Agentic AI Applications on the Cortex Agent SDK | SEs, architects & app developers | Presentation + Meta-Prompt + App | [View](https://sfc-gh-snuggehalli.github.io/field-demo-enablement/cortex-agent-sdk-whitelabel/presentations/cortex-agent-sdk-whitelabel.html) |
| Run the likely-to-sell score where the homeowner data already lives | ML engineers & product leaders who own a production score | Presentation + Hands-on Lab + App | [View](https://sfc-gh-snuggehalli.github.io/field-demo-enablement/likely-to-sell-ml/presentations/likely-to-sell-ml.html) |
| Multi-Agent Orchestration over MCP: One Governed Front Door for Any AI Client | SEs, architects & AI platform teams | Presentation + Hands-on Lab + App | [View](https://sfc-gh-snuggehalli.github.io/field-demo-enablement/multi-agent-mcp/presentations/multi-agent-mcp.html) |
| Call-Transcript Topics to Churn, Where the Data Already Lives | ML engineers, data scientists & data engineers | Presentation + Hands-on Lab | [View](https://sfc-gh-snuggehalli.github.io/field-demo-enablement/transcript-churn-ml/presentations/transcript-churn-ml.html) |
| Context Engineering and Agent Orchestration | Data & analytics leaders, analytics engineers, AI platform teams | Presentation + Hands-on Lab + App | [View](https://sfc-gh-snuggehalli.github.io/field-demo-enablement/context-agent-orchestration/presentations/context-agent-orchestration.html) |
| Document Triage with Snowflake Decision: Read Free, Decide Cheap, Parse Only What Matters | Data & AI engineers, document-processing architects & SEs sizing large document runs | Presentation + Hands-on Lab | [View](https://sfc-gh-snuggehalli.github.io/field-demo-enablement/document-triage-decision/presentations/document-triage-decision.html) |
| Real-Time Fraud Detection: Online Feature Store → Gateway A/B → Command Center App | ML engineers, fraud/risk platform teams & SEs showing sub-30 ms decisions | Presentation + Hands-on Lab + App | [View](https://sfc-gh-snuggehalli.github.io/field-demo-enablement/realtime-fraud-ofs/presentations/realtime-fraud-ofs.html) |
| One Agent, Every Department: RBAC for Cortex Agents | Data platform, security & governance teams, AI teams building assistants | Presentation + Hands-on Lab + Replay Report | [View](https://sfc-gh-snuggehalli.github.io/field-demo-enablement/agent-rbac-data-products/presentations/agent-rbac-data-products.html) |
<!-- MODULE_TABLE_END -->

---

## Modules

<!-- MODULE_SECTIONS_START -->
### AI Functions: Customer Experience Telemetry

**Location:** `cx-ai-functions/`

Turn raw chat threads, call transcripts, and support tickets into structured sentiment and
topic telemetry — entirely in SQL with Snowflake AI Functions — optimize a custom function with
AI Function Studio, and govern it with a semantic view and a Cortex Agent. Also shows how an app's
own UX data (chat threads + thumbs up/down) flows in via a stage → raw `VARIANT` → curated tables.

| File | Description |
|------|-------------|
| `presentations/cx-ai-functions.html` | Slide deck (20 slides) |
| `presentations/cx-ai-functions-speaker-notes.md` | Speaker notes |
| `lab/setup.sql` | One-step setup — schemas, warehouse, all structured + unstructured data, app-telemetry ingestion, semantic view, Cortex Search, agent |
| `lab/cleanup.sql` | Tear everything down to start fresh |
| `lab/cx-ai-functions-lab.ipynb` | Notebook 1 — run the AI-function pipeline (+ read-only app-telemetry tour) + AI Function Studio |
| `lab/cx-ai-functions-extensions.ipynb` | Notebook 2 — integrate: semantic view / Analyst / Search / Agent (runs live) + cost & guardrails |

### Donor Lapse/Churn Intelligence: Snowflake ML → Agent

**Location:** `donor-churn-ml/`

The complete Snowflake ML lifecycle for a generic nonprofit fundraising CRM: predict donor
lapse, explain every score, and act on it in natural language. Feature Store → Datasets →
Cortex ML Functions → Snowpark ML + HPO → ML Jobs → Model Registry → Explainability →
Serving → Observability, culminating in a Cortex Agent that calls the deployed model as a
tool, plus a Streamlit chat app.

| File | Description |
|------|-------------|
| `presentations/donor-churn-ml.html` | Slide deck (21 slides — 4-slide executive layer + full lifecycle) |
| `presentations/donor-churn-ml-speaker-notes.md` | Speaker notes |
| `lab/setup.sql` | DB, four schemas, warehouses, synthetic data, Cortex ML Functions, semantic view |
| `lab/donor-churn-01-features.ipynb` | Lab 1/3 — Feature Store, Datasets, Cortex ML Functions |
| `lab/donor-churn-02-model.ipynb` | Lab 2/3 — Snowpark ML + Experiment Tracking + HPO, ML Jobs, Registry, Explainability |
| `lab/donor-churn-03-serve-agent.ipynb` | Lab 3/3 — Serving, Observability, tool functions, Cortex Agent |
| `app/streamlit_app.py` | Streamlit-in-Snowflake chat UI over the agent |

### Migrating GTM AI: Claude Code + MCP → Cortex Agents + CoWork

**Location:** `gtm-agents-migration/`

Migrate an AI-over-sales-email workload from an external brain (Claude Code + the Snowflake-managed MCP
server) to an in-data-plane multi-agent architecture (Cortex Agents + Snowflake CoWork), proving the gains on
four pillars Snowflake can measure — governance/security, cost control, observability, and data locality — over
the same governed tools (the Claude + MCP comparison stays qualitative). A supervisor orchestrates scoring /
recommendation / coaching specialists via agent-to-agent `DATA_AGENT_RUN`, with a cheap-model-plus-escalation
approach and an `AI_FILTER` targeting gate.

| File | Description |
|------|-------------|
| `presentations/gtm-agents-migration.html` | Slide deck (12 slides) |
| `presentations/gtm-agents-migration-speaker-notes.md` | Speaker notes |
| `lab/setup.sql` | Part 0 foundation — DB/schema/warehouse/role, synthetic data, semantic view, Cortex Search, governed UDF, log tables |
| `lab/gtm-01-foundation.ipynb` | Part 0 — data tour + Cortex Analyst |
| `lab/gtm-02-before-mcp.ipynb` | Part A — MCP server + OAuth + Claude connect stubs |
| `lab/gtm-03-after-agents.ipynb` | Part B — multi-agent supervisor + AI_FILTER gate |
| `lab/gtm-04-evals.ipynb` | Part C — evals harness + four-pillar observability/before-after recap |
| `lab/tests/checkpoints.ipynb` | Internal QA (not client-facing) — PASS/FAIL checkpoints for the four notebooks |

### Semantic Views & the AI-BI Stack on Snowflake

**Location:** `sms-marketing-ai/`

Define a business metric once, as a native governed semantic view, then reuse it identically
across Cortex Analyst, Cortex Agents, Cortex Search grounding, SQL, and BI. Grounded in an SMS/MMS
marketing platform for e-commerce brands (opt-in keywords, broadcast vs automated flows, orders
attributed to sends). Shows all three ways to create a semantic view (DDL, YAML/dbt, no-code
wizard), then layers Cortex Analyst, Cortex Search, and a Cortex Agent on the single source of truth.

| File | Description |
|------|-------------|
| `presentations/sms-marketing-ai.html` | Slide deck (13 slides) |
| `presentations/sms-marketing-ai-speaker-notes.md` | Speaker notes |
| `demo_script.md` | Run-of-show live talk track mapped to the positioning |
| `lab/setup.sql` | Idempotent setup — data + semantic view + two Cortex Search services + Cortex Agent |
| `lab/cleanup.sql` | Tear everything down to start fresh |
| `lab/docs/` | 10 real PDFs (playbook/policy corpus) for `SMS_DOCS_SEARCH` |
| `lab/transcripts/` | 24 synthetic call transcripts + manifest for `CALL_TRANSCRIPTS_SEARCH` |
| `lab/sms-marketing-ai-lab.ipynb` | Hands-on lab — semantic view, Analyst, two Search services, Agent |
| `app/streamlit_app.py` | Optional Streamlit-in-Snowflake chat app over the agent |

### Proactive Retail Intelligence with Snowflake Cortex

**Location:** `proactive-retail-intelligence/`

Turn an embedded, reactive analytics assistant into a proactive one — it leads with
unprompted, explained observations and still answers ad-hoc questions on live data — without
paying a language model to scan the whole data estate. Cheap in-warehouse ML
(`ANOMALY_DETECTION`, `TOP_INSIGHTS`) detects and explains; a semantic view + Cortex Analyst
handles ad-hoc questions; and an optimized Cortex Agent narrates only the small flagged slice,
surfaced in Snowflake CoWork / Snowflake Intelligence and via REST `agent:run`.

| File | Description |
|------|-------------|
| `presentations/proactive-retail-intelligence.html` | Slide deck (12 slides) |
| `presentations/proactive-retail-intelligence-speaker-notes.md` | Speaker notes |
| `lab/setup.sql` | One-step setup — data + ML models + findings/drivers + semantic view + Cortex Search + task |
| `lab/cleanup.sql` | Tear everything down to start fresh |
| `lab/proactive-retail-intelligence-lab.ipynb` | Hands-on lab — detect, explain, query, build + optimize the agent, CoWork climax |
| `agent_optimization/` | Baseline vs. optimized agent specs and a diff summary |
### Cortex Search: BYO Embeddings & Cost Optimization

**Location:** `cortex-search-cost/`

Validate the cost behavior of Cortex Search with user-provided (BYO) embeddings. Proves zero
EMBED_TEXT cost for BYO vectors, demonstrates incremental refresh mechanics with PRIMARY KEY,
breaks down the serving cost formula (6.3 cr/GB/mo of indexed data), and walks through
optimization levers (AUTO_SUSPEND, TARGET_LAG, corpus pruning, vector dimension reduction).

| File | Description |
|------|-------------|
| `presentations/cortex-search-cost.html` | Slide deck (9 slides) |
| `presentations/cortex-search-cost-speaker-notes.md` | Speaker notes |
| `lab/setup.sql` | DB, schema, warehouse, document metadata table |
| `lab/cleanup.sql` | Tear everything down to start fresh |
| `lab/data_gen.py` | Generates ~5,000 document chunks with 768-dim embeddings via AI_EMBED |
| `lab/cortex-search-cost-lab.ipynb` | Hands-on lab — create service, validate incremental refresh, measure cost, test optimization levers |

### Cortex AI Gateway: Govern, Observe and Optimize Every LLM Call

**Location:** `ai-gateway/`

A LangChain agent reasons through the Cortex AI Gateway and uses a Snowflake MCP server exposing one governed Cortex Agent tool (Analyst + Search). A Streamlit Trace Analyzer then turns the gateway's traces into a closed optimization loop: diagnose, run an eval-set experiment, compare before and after, and promote.

| File | Description |
|------|-------------|
| `presentations/ai-gateway.html` | Slide deck (14 slides) |
| `presentations/ai-gateway-speaker-notes.md` | Speaker notes |
| `demo_script.md` | Live run-of-show |
| `lab/setup.sql` | Data, semantic view, Cortex Search, MCP server, gateway spec + grants, eval/optimization tables, app access |
| `lab/cleanup.sql` | Tear everything down to start fresh |
| `lab/ai-gateway-lab.ipynb` | Hands-on notebook: gateway + LangChain + MCP, observability, cost controls |
| `lab/live_agent.py` | Send one live prompt through the agent; prints the trace_id |
| `lab/generate_traffic.py` | Generates varied gateway traffic for the dashboards |
| `app/` | Trace Analyzer (Streamlit in Snowflake): live prompt, trace explorer, advisor, experiments, before/after |

### Cortex AI Gateway for Retail Analytics: Govern, Observe and Optimize Every LLM Call

**Location:** `ai-gateway-retail/`

The same gateway, MCP, Trace Analyzer and cost-governance flow on athletic apparel retail data. A LangChain agent reasons through the Cortex AI Gateway and calls one governed Cortex Agent tool with two Cortex Analyst tools (customer + churn, executive KPIs). An XGBoost churn model is trained, logged to the Model Registry, batch-scored in the warehouse and monitored; the agent answers from its scores with no client change.

| File | Description |
|------|-------------|
| `presentations/ai-gateway.html` | Slide deck (15 slides) |
| `presentations/ai-gateway-speaker-notes.md` | Speaker notes |
| `demo_script.md` | Live run-of-show |
| `lab/setup.sql` | Retail data (13 tables), two semantic views, churn predictions, Cortex Agent, MCP server, gateway spec + grants, eval set, app access, cost demo quota |
| `lab/cleanup.sql` | Tear everything down to start fresh |
| `lab/ai-gateway-lab.ipynb` | Hands-on notebook: gateway + LangChain + MCP, churn model, observability, cost controls |
| `lab/live_agent.py` | Send one live prompt through the agent; prints the trace_id |
| `lab/generate_traffic.py` | Generates varied gateway traffic for the dashboards |
| `app/` | Trace Analyzer: live prompt, trace explorer, advisor, experiments, before/after, cost governance |

### Cortex AI Gateway for Medical Device Field Sales: Govern, Observe and Optimize Every AI Call

**Location:** `ai-gateway-medtech/`

The gateway, MCP, Trace Analyzer and cost-governance flow for a medical device field sales team. A LangChain agent reasons through the Cortex AI Gateway and calls one governed Cortex Agent with two Cortex Analyst tools (sales performance; account health and share-loss risk) and Cortex Search over IFU summaries, clinical evidence, battlecards and policy. An XGBoost account share-loss model is trained on H1 signals, registered, batch-scored and monitored. Gateway Tools connects CoCo Desktop to Glean and the same Snowflake MCP server. Every client names itself with a W3C baggage header, a payload-capture exclusion keeps one persona's prompts out of the trace table, and the cost flow adds per-user limit overrides and the blocked user's own `MY_BUDGET_SUMMARY()` view. The Trace Analyzer adds AI diagnosis, a rubric judge, a prompt optimizer with a holdout check, confidence intervals and per-intent routing, and every optimizer call goes through the gateway so it is traced and costed.

| File | Description |
|------|-------------|
| `presentations/agent-build.html` | Part 1 deck: building the agent (8 slides) |
| `presentations/agent-build-speaker-notes.md` | Part 1 speaker notes |
| `presentations/ai-gateway.html` | Part 2 deck: AI Gateway control plane (18 slides) |
| `presentations/ai-gateway-speaker-notes.md` | Part 2 speaker notes |
| `demo_script.md` | Live run-of-show |
| `lab/setup.sql` | Medical device data (13 tables), product knowledge + Cortex Search, two semantic views, share-loss predictions, Cortex Agent, MCP server, gateway spec + grants, Tools OAuth client, eval and optimizer tables, app access, cost demo quota |
| `lab/tools_setup.sql` | Gateway Tools follow-up: OAuth client secret, `MCP$USER` grant, trace check |
| `lab/cleanup.sql` | Tear everything down to start fresh |
| `lab/ai-gateway-lab.ipynb` | Hands-on notebook: gateway + LangChain + MCP, share-loss model, observability, cost controls |
| `lab/live_agent.py` | Send one live prompt through the agent; prints the trace_id |
| `lab/generate_traffic.py` | Generates varied gateway traffic for the dashboards |
| `app/` | Trace Analyzer: live prompt, trace explorer, advisor with AI diagnosis, experiments with prompt optimizer, before/after with CI, routing and cost of optimization, cost governance |

### Building Agentic AI Applications on the Cortex Agent SDK

**Location:** `cortex-agent-sdk-whitelabel/`

How to build a fully branded, CoWork-style agent app (ACME Assist for the fictional ACME Retail) on `@snowflake/cortex-agent-sdk`, generated from one meta-prompt in Cortex Code. It covers config-driven branding with an animated logo, an embedded browser the agent drives through client-side tools, approval cards, Power Mode (`code_toolset_all`), a Studio runner, resumable runs and SSO identity, and deploys to Docker, SPCS and Snowflake App Runtime.

| File | Description |
|------|-------------|
| `presentations/cortex-agent-sdk-whitelabel.html` | Slide deck (12 slides) |
| `presentations/cortex-agent-sdk-whitelabel-speaker-notes.md` | Speaker notes |
| `demo_script.md` | Run-of-show (live one-shot or pre-built walkthrough) |
| `META_PROMPT.md` / `PROMPT.md` | Seed prompt + clarifying Q&A, and the full build spec |
| `lab/setup.sql`, `lab/seed_data.sql`, `lab/history.sql` | Retail ops data, semantic view, two agents, roles, history table |
| `lab/cleanup.sql` | Tear everything down to start fresh |
| `app/` | Reference build: React/Vite client, Express proxy, Next.js App Runtime variant, Store Ops simulator, CoCo runner |

### Run the likely-to-sell score where the homeowner data already lives

**Location:** `likely-to-sell-ml/`

A likely-to-sell XGBoost model that is scored on another platform every night, brought home: every feature defined once in the Snowflake Feature Store with a point-in-time training Dataset, the same model trained inside Snowflake, registered next to the imported artifact under one model name, scored from SQL, retrained by a daily task graph with lineage behind every version, and shown to the business in a Result | Trust | Value app.

| File | Description |
|------|-------------|
| `presentations/likely-to-sell-ml.html` | Slide deck (10 slides) |
| `presentations/likely-to-sell-ml-speaker-notes.md` | Speaker notes |
| `demo.sh`, `pyproject.toml`, `uv.lock` | One-command setup, headless build, notebook, app and teardown |
| `lab/ml_demo_run_the_likely_to_sell_demo.ipynb` | The live demo notebook: Phases 0-7 with a CHECK per phase |
| `lab/setup.sql` | Database, schemas and warehouse (Phase 0) |
| `lab/cleanup.sql` | Tear everything down to start fresh |
| `app/` | Streamlit in Snowflake business app (Result, Trust, Value) |

### Multi-Agent Orchestration over MCP: One Governed Front Door for Any AI Client

**Location:** `multi-agent-mcp/`

Any MCP client (Claude, ChatGPT, Cursor, or the included Claude-style Streamlit app) reaches governed sales and support data through one Snowflake-managed MCP server: an orchestrator agent delegates to specialist agents through caller's-rights bridges, so grants and a row access policy, not prompts, decide each persona's answer. Compares hub and spoke with agent toolsets, measured with Cortex Agent evaluations.

| File | Description |
|------|-------------|
| `presentations/multi-agent-mcp.html` | Slide deck (12 slides) |
| `presentations/multi-agent-mcp-speaker-notes.md` | Speaker notes |
| `demo_script.md` | Live run-of-show |
| `demo.sh`, `pyproject.toml`, `uv.lock` | One-command setup (stack, persona key pairs, PAT), headless build, notebook, app, smoke test and teardown |
| `lab/setup.sql` | The governed stack: data, semantic views, row access policy, bridges, agents, persona grants |
| `lab/multi-agent-mcp-lab.ipynb` | MCP servers, the toolset agent, the persona boundary over MCP, evaluations; a CHECK per section |
| `lab/cleanup.sql` | Tear everything down to start fresh |
| `app/`, `client/` | Claude-style MCP client (Streamlit) and a headless MCP smoke test |

### Call-Transcript Topics to Churn, Where the Data Already Lives

**Location:** `transcript-churn-ml/`

Recorded calls become topics, price sentiment and churn features without the text leaving Snowflake: masked, redacted and embedded in incremental pipelines; business topics in SQL and new ones discovered with UMAP + HDBSCAN, versioned in the Model Registry; call signals in the Feature Store beside product usage; survival models (lifelines, scikit-survival) trained, registered, scored from SQL and monitored; and a data-gravity ledger against the round trip. For presenting, a Streamlit story app with one live step and a Snowflake Intelligence agent tell the same story without code on screen.

| File | Description |
|------|-------------|
| `presentations/transcript-churn-ml.html` | Slide deck (16 slides) |
| `presentations/transcript-churn-ml-speaker-notes.md` | Speaker notes |
| `demo_script.md` | Run of show: 15-minute app path, then the 25-minute notebook deep dive |
| `demo.sh`, `pyproject.toml`, `uv.lock` | One-command setup, headless build of all five notebooks, notebook, ledger and teardown |
| `lab/setup.sql` | Database, warehouse and all synthetic data (calls, turns, CRM, subscriptions, usage, topic taxonomy) |
| `lab/transcript-churn-0[1-5]-*.ipynb` | Segments and governance, topics and registry, insights and semantic view, churn with the Feature Store, ledger and cost; a CHECK per section |
| `lab/app_setup.sql`, `app/` | Presenter path: live January step, account risk, semantic view, search service, agent, and the Streamlit story app |
| `lab/cleanup.sql` | Tear everything down to start fresh |

### Context Engineering and Agent Orchestration

**Location:** `context-agent-orchestration/`

First, give agents the meaning behind the data: a governed semantic view, Business Ontology terms, a Cortex Sense context for the long tail nobody modeled, and one policy instruction, each a versioned agent you can score. Then give every user one front door: a CoWork profile that routes to five team specialists with explicit routing instructions. Grants and a row access policy decide what each persona reaches. The same profile serves CoWork, MCP clients and an Agent SDK app on Snowflake App Runtime, and native evaluations, persona checks and a gate measure every change.

| File | Description |
|------|-------------|
| `presentations/context-agent-orchestration.html` | Slide deck (16 slides) |
| `presentations/context-agent-orchestration-speaker-notes.md` | Speaker notes |
| `demo_script.md` | 60-minute run of show |
| `demo.sh`, `pyproject.toml`, `uv.lock` | Setup, ontology, versioned agents, evals, persona checks, gate, MCP compare, app, CoWork attach and teardown |
| `lab/setup.sql`, `lab/comment_egress.sql`, `lab/access.sql` | Data with planted traps, semantic views, specialists, persona boundary, MCP servers |
| `lab/agents/specs/`, `lab/deploy_agents.py`, `lab/ontology.py` | Context-ladder versions (V0 to V4) and profile versions (P1, P2); Business Ontology terms |
| `lab/0[1-3]-*.ipynb` | Context engineering, orchestration, evals; a CHECK per section |
| `lab/evals/`, `lab/run_evals.py`, `lab/persona_eval.py` | Eval sets, native evaluations, persona checks and the regression gate |
| `app/` | Meridian Assist: Agent SDK app (local and Snowflake App Runtime) |
| `lab/cleanup.sql` | Tear everything down to start fresh |

### Document Triage with Snowflake Decision

**Location:** `document-triage-decision/`

A lender needs about a dozen fields from about 5M pages of legacy loan packets, and LAYOUT on every page costs about $37K before extraction. Read the free text layer, OCR only the scanned pages, triage every page with `snowflake-decision`, select the field pages in SQL, and run LAYOUT plus a small model only there. Measured against LAYOUT on every page on a synthetic corpus with an answer key: 100% field-page recall, 17.5% of pages parsed, estimates that match `ACCOUNT_USAGE` billing, and a 5M-page projection of about $4.9K vs about $45K.

| File | Description |
|------|-------------|
| `presentations/document-triage-decision.html` | Slide deck (15 slides) |
| `presentations/document-triage-decision-speaker-notes.md` | Speaker notes |
| `demo_script.md` | 25-minute run of show |
| `demo.sh`, `pyproject.toml`, `uv.lock` | Setup, headless build, notebook, billing reconcile and teardown |
| `lab/setup.sql` | Synthetic loan packets generated in Snowflake, answer key, text-layer UDTF, rate card, field map |
| `lab/document-triage-decision-lab.ipynb` | Decision route, AGENTIC escalation of the review queue, LAYOUT-every-page baseline, table bake-off (text, LAYOUT, AGENTIC, AI_EXTRACT), scorecard, 5M-page cost projection; a CHECK per section |
| `lab/reconcile.sql` | Estimated vs billed credits per step |
| `lab/cleanup.sql` | Tear everything down to start fresh |

### Real-Time Fraud Detection: Online Feature Store → Gateway A/B → Command Center App

**Location:** `realtime-fraud-ofs/`

Score a card transaction in about 19 ms in-region (p99 about 27 ms) with features read from the
Postgres-backed Snowflake Online Feature Store: batch profile and tiled aggregates plus streaming
velocity features that update seconds after each event. Train V1 (batch features) and V2 (+ stream
features) with ML Jobs and the Tuner, serve both on SPCS behind a Snowflake Gateway, shift traffic
V1→V2, and watch both monitors. The "Sentinel Fraud Command Center" app (Next.js on Snowflake App
Runtime) is a visual front end: per-decision feature reads with latency, SHAP explanations, a live
transaction feed and the Gateway A/B rollout. Generic brand; persona JSON files reskin it per audience.

| File | Description |
|------|-------------|
| `presentations/realtime-fraud-ofs.html` | Slide deck (14 slides) |
| `presentations/realtime-fraud-ofs-speaker-notes.md` | Speaker notes |
| `demo_script.md` | 25-minute run of show |
| `demo.sh`, `pyproject.toml`, `uv.lock` | Setup (PAT, online service), headless build, scoring, app and smoke test, App Runtime deploy, suspend/resume, refresh, light teardown/restore and full teardown |
| `notebooks_ofs/00`–`05` | Setup → feature views (batch + stream) → training and HPO (ML Jobs) → Gateway deploy → monitors and A/B replay → latency benchmark; a CHECK per section |
| `source_ofs/` | Config, synthetic data generator, OFS REST client, infra setup, training, HPO, benchmark job |
| `simulator_ofs/` | CLI: score one transaction, stream-ingest events, load test |
| `app/`, `scripts/smoke_app.py` | Sentinel Fraud Command Center: Next.js App Runtime app, `app.yml`, persona configs; headless route check |
| `scripts/suspend.sql`, `resume.sql`, `teardown.sql` | Pause compute between demos, bring it back, or remove everything |

### One Agent, Every Department: RBAC for Cortex Agents

**Location:** `agent-rbac-data-products/`

One Cortex Agent serves every department of a layered platform (governed core, certified reference, a data product
per department). Grants decide which Analyst tools each caller keeps (warning 399569 for the rest), the generated SQL
runs on the caller's privileges and names the department's views, and core row access and masking follow the caller
through every path, including secondary roles. An external assistant app reaches the same agent over REST or a
managed MCP server with each person's own identity. A replay report (architecture, 13 recorded scenarios, role
model, live runs) shows every path.

| File | Description |
|------|-------------|
| `presentations/agent-rbac-data-products.html` | Slide deck (16 slides) |
| `presentations/agent-rbac-data-products-speaker-notes.md` | Speaker notes |
| `demo_script.md` | 25-minute run of show |
| `report/index.html` | Replay report: architecture, live replay, role model, security checks, best practices |
| `demo.sh` | Setup, build, record, live runs, teardown (OAuth connection, persona key pairs) |
| `lab/bootstrap.sql`, `lab/setup.sql` | Account-level roles and users; layers, policies, semantic views, agents, MCP server |
| `lab/agent-rbac-lab.ipynb` | Hands-on lab notebook (11 sections, each ending in a CHECK) |
| `lab/cleanup.sql` | Tear everything down to start fresh |

<!-- MODULE_SECTIONS_END -->

---

## Repository Structure

```
field-demo-enablement/
├── README.md
├── .github/
│   └── workflows/
│       └── static.yml          # GitHub Pages deploy
<!-- REPO_TREE_START -->
├── cx-ai-functions/            # AI Functions + Conversational BI: CX Intelligence
│   ├── README.md
│   ├── presentations/
│   │   ├── cx-ai-functions.html
│   │   └── cx-ai-functions-speaker-notes.md
│   └── lab/
│       ├── setup.sql
│       ├── cleanup.sql
│       ├── cx-ai-functions-lab.ipynb
│       └── cx-ai-functions-extensions.ipynb
├── donor-churn-ml/             # Donor Lapse/Churn Intelligence: Snowflake ML → Agent
│   ├── README.md
│   ├── presentations/
│   │   ├── donor-churn-ml.html
│   │   └── donor-churn-ml-speaker-notes.md
│   ├── lab/
│   │   ├── setup.sql
│   │   ├── donor-churn-01-features.ipynb
│   │   ├── donor-churn-02-model.ipynb
│   │   └── donor-churn-03-serve-agent.ipynb
│   └── app/
│       └── streamlit_app.py
├── gtm-agents-migration/       # Claude Code + MCP → Cortex Agents + CoWork migration
│   ├── README.md
│   ├── presentations/
│   │   ├── gtm-agents-migration.html
│   │   └── gtm-agents-migration-speaker-notes.md
│   └── lab/
│       ├── setup.sql
│       ├── cleanup.sql
│       ├── gtm-01-foundation.ipynb
│       ├── gtm-02-before-mcp.ipynb
│       ├── gtm-03-after-agents.ipynb
│       ├── gtm-04-evals.ipynb
│       └── tests/
│           └── checkpoints.ipynb
├── sms-marketing-ai/        # Semantic Views & the AI-BI Stack (Analyst + Search + Agent)
│   ├── README.md
│   ├── demo_script.md
│   ├── presentations/
│   │   ├── sms-marketing-ai.html
│   │   └── sms-marketing-ai-speaker-notes.md
│   ├── lab/
│   │   ├── setup.sql
│   │   ├── cleanup.sql
│   │   ├── docs/                # 10 PDFs — SMS_DOCS_SEARCH corpus
│   │   ├── transcripts/         # 24 call transcripts + manifest — CALL_TRANSCRIPTS_SEARCH corpus
│   │   └── sms-marketing-ai-lab.ipynb
│   ├── app/
│   │   └── streamlit_app.py
│   └── agent_optimization/
│       ├── optimization_log.md
│       ├── eval_questions.md
│       └── versions/
│           ├── baseline/agent_spec.yaml
│           └── optimized/agent_spec.yaml
├── proactive-retail-intelligence/  # Proactive Retail Intelligence with Snowflake Cortex
│   ├── README.md
│   ├── presentations/
│   │   ├── proactive-retail-intelligence.html
│   │   └── proactive-retail-intelligence-speaker-notes.md
│   ├── lab/
│   │   ├── setup.sql
│   │   ├── cleanup.sql
│   │   └── proactive-retail-intelligence-lab.ipynb
│   └── agent_optimization/
│       ├── README.md
│       └── versions/
│           ├── baseline/agent_spec.yaml
│           └── optimized/agent_spec.yaml
├── cortex-search-cost/          # Cortex Search: BYO Embeddings & Cost Optimization
│   ├── README.md
│   ├── presentations/
│   │   ├── cortex-search-cost.html
│   │   └── cortex-search-cost-speaker-notes.md
│   └── lab/
│       ├── setup.sql
│       ├── cleanup.sql
│       ├── data_gen.py
│       └── cortex-search-cost-lab.ipynb
├── ai-gateway/                  # Cortex AI Gateway: Govern, Observe and Optimize
│   ├── README.md
│   ├── demo_script.md
│   ├── presentations/
│   │   ├── ai-gateway.html
│   │   └── ai-gateway-speaker-notes.md
│   ├── lab/
│   │   ├── setup.sql
│   │   ├── cleanup.sql
│   │   ├── ai-gateway-lab.ipynb
│   │   ├── live_agent.py
│   │   └── generate_traffic.py
│   └── app/
│       ├── streamlit_app.py
│       ├── gateway_client.py
│       ├── trace_queries.py
│       ├── snowflake.yml
│       └── app_pages/
├── ai-gateway-retail/           # AI Gateway on retail data + churn model
│   ├── README.md
│   ├── demo_script.md
│   ├── presentations/
│   ├── lab/
│   │   ├── setup.sql
│   │   ├── cleanup.sql
│   │   ├── ai-gateway-lab.ipynb
│   │   ├── live_agent.py
│   │   └── generate_traffic.py
│   └── app/
├── ai-gateway-medtech/          # AI Gateway for med-device sales + Tools (Glean) + optimizer
│   ├── README.md
│   ├── demo_script.md
│   ├── presentations/
│   ├── lab/
│   │   ├── setup.sql
│   │   ├── tools_setup.sql
│   │   ├── cleanup.sql
│   │   ├── ai-gateway-lab.ipynb
│   │   ├── live_agent.py
│   │   └── generate_traffic.py
│   └── app/
├── cortex-agent-sdk-whitelabel/  # Branded agentic app on the Cortex Agent SDK (meta-prompt)
│   ├── README.md
│   ├── demo_script.md
│   ├── META_PROMPT.md
│   ├── PROMPT.md
│   ├── presentations/
│   │   ├── cortex-agent-sdk-whitelabel.html
│   │   └── cortex-agent-sdk-whitelabel-speaker-notes.md
│   ├── lab/
│   │   ├── setup.sql
│   │   ├── seed_data.sql
│   │   ├── history.sql
│   │   └── cleanup.sql
│   └── app/                     # React/Vite + Express, app-runtime/ (Next.js), coco-runner/
├── likely-to-sell-ml/
│   ├── README.md
│   ├── demo.sh
│   ├── pyproject.toml, uv.lock
│   ├── presentations/
│   │   ├── likely-to-sell-ml.html
│   │   └── likely-to-sell-ml-speaker-notes.md
│   ├── lab/
│   │   ├── ml_demo_run_the_likely_to_sell_demo.ipynb
│   │   ├── setup.sql
│   │   └── cleanup.sql
│   └── app/                     # streamlit_app.py, queries.py, environment.yml
├── multi-agent-mcp/
│   ├── README.md
│   ├── demo_script.md
│   ├── demo.sh
│   ├── pyproject.toml, uv.lock
│   ├── presentations/
│   │   ├── multi-agent-mcp.html
│   │   └── multi-agent-mcp-speaker-notes.md
│   ├── lab/
│   │   ├── multi-agent-mcp-lab.ipynb
│   │   ├── setup.sql
│   │   └── cleanup.sql
│   ├── app/                     # streamlit_app.py, host_llm.py, snowflake_mcp.py, personas.py
│   └── client/                  # mcp_smoke.py
├── transcript-churn-ml/
│   ├── README.md
│   ├── demo_script.md
│   ├── demo.sh
│   ├── pyproject.toml, uv.lock
│   ├── presentations/
│   │   ├── transcript-churn-ml.html
│   │   └── transcript-churn-ml-speaker-notes.md
│   ├── app/                      # Streamlit story app (snowflake.yml, streamlit_app.py, app_pages/)
│   └── lab/
│       ├── transcript-churn-01-segments-governance.ipynb
│       ├── transcript-churn-02-topics-registry.ipynb
│       ├── transcript-churn-03-insights-semantic-view.ipynb
│       ├── transcript-churn-04-churn-feature-store.ipynb
│       ├── transcript-churn-05-ledger-cost.ipynb
│       ├── setup.sql
│       ├── app_setup.sql
│       └── cleanup.sql
├── context-agent-orchestration/  # Context engineering + CoWork profile orchestration, with evals
│   ├── README.md
│   ├── demo_script.md
│   ├── demo.sh
│   ├── pyproject.toml, uv.lock
│   ├── presentations/
│   │   ├── context-agent-orchestration.html
│   │   └── context-agent-orchestration-speaker-notes.md
│   ├── lab/
│   │   ├── 01-context-engineering.ipynb, 02-orchestration.ipynb, 03-evals.ipynb
│   │   ├── setup.sql, comment_egress.sql, access.sql, cleanup.sql
│   │   ├── agents/specs/, evals/, sense/, routing_skill/, prompts/
│   │   └── deploy_agents.py, ontology.py, run_evals.py, persona_eval.py, ask.py, host_sim.py
│   └── app/                     # Meridian Assist: Agent SDK app + app-runtime/ (Next.js for App Runtime)
├── document-triage-decision/    # Read free, decide cheap (snowflake-decision), parse only the field pages
│   ├── README.md
│   ├── demo_script.md
│   ├── demo.sh
│   ├── pyproject.toml, uv.lock
│   ├── presentations/
│   │   ├── document-triage-decision.html
│   │   └── document-triage-decision-speaker-notes.md
│   └── lab/
│       ├── document-triage-decision-lab.ipynb
│       └── setup.sql, reconcile.sql, cleanup.sql
├── realtime-fraud-ofs/          # Online Feature Store + Gateway A/B fraud scoring, Command Center app
│   ├── README.md
│   ├── demo_script.md
│   ├── demo.sh
│   ├── pyproject.toml, uv.lock
│   ├── presentations/
│   │   ├── realtime-fraud-ofs.html
│   │   └── realtime-fraud-ofs-speaker-notes.md
│   ├── notebooks_ofs/           # 00_setup … 05_simulator
│   ├── source_ofs/, simulator_ofs/
│   ├── scripts/                 # smoke_app.py, suspend.sql, resume.sql, teardown.sql
│   └── app/                     # Sentinel Fraud Command Center (Next.js for App Runtime)
├── agent-rbac-data-products/    # One agent for every department: RBAC, data products, REST + MCP, replay report
│   ├── README.md
│   ├── demo_script.md
│   ├── demo.sh
│   ├── pyproject.toml, uv.lock
│   ├── presentations/
│   │   ├── agent-rbac-data-products.html
│   │   └── agent-rbac-data-products-speaker-notes.md
│   ├── report/                  # index.html, app.js, styles.css, data.js (recorded runs)
│   └── lab/                     # bootstrap.sql, setup.sql, cleanup.sql, notebook, recorder, live server
<!-- REPO_TREE_END -->
```

---

## Getting Started

1. Clone this repository
2. Open any `.html` presentation file in a browser to view slides
3. Reference the corresponding `-speaker-notes.md` file for talking points
4. For hands-on labs, run the module's `lab/setup.sql` in your Snowflake account,
   then open the module's `lab/*.ipynb` in Snowflake Notebooks

---

## Presentation Format

All presentations follow a consistent format:

- **Dark-themed scrolling HTML** with sidebar navigation
- **Snowflake-branded** styling and color palette
- **Paired speaker notes** in Markdown with per-slide talking points, presenter
  notes, common audience questions, and reference URLs

Presentations are published via GitHub Pages at:
`https://sfc-gh-snuggehalli.github.io/field-demo-enablement/<module>/presentations/<slug>.html`
