# Meridian Assist (Agent SDK app)

An embedded assistant for Meridian's CSMs, partner managers and execs. It is the white-label
Agent SDK app from [`cortex-agent-sdk-whitelabel`](../../cortex-agent-sdk-whitelabel/app/README.md),
including its App Runtime build, rebranded and pointed at this module's agents. Use that README for
the parts unchanged here: resumable runs, history, the CSP, the MCP plugin and identity.

```
React + Vite UI (src/)  ──/api──▶  handlers (server/handlers.ts) ── Express (local) or Next.js route (app-runtime/)
   │ composer: agent target + persona          │
   │ Meridian Console sidebar (src/apps/console)│  named path: client.agent.runVersion / runData  (profile, MI aliases)
   ▼                                           │  lite path:  describe + client.agent.run with browser tools
/api/console/* (fixed SQL, persona PAT)        ▼
                                        Cortex Agent API (SDK 1.0.0, @snowflake/cortex-agent-sdk/api)
```

## What changed from the white-label app

| Area | Change |
|---|---|
| Agent call | Default **named** path: the profile `MERIDIAN_PROFILE!P2_EXPLICIT` (or any alias in `server/targets.ts`) runs on its own endpoint as a background run, so `agent_router` routing, subagent grants and tools behave exactly as in CoWork, MCP and `DATA_AGENT_RUN`. The white-label **lite** path (spec hydration + browser tools) remains for the "Merchant Intelligence + console tools" target. |
| Composer | Agent picker (profile P2 / P1, MI V0 to V4, console-tools target). The model picker shows only on the lite path, because named agents pin their own models. Persona picker (local only). |
| Personas | `PERSONA_PAT_FILES` maps EXEC / CSM / PARTNER_MGR to PAT files. The server swaps in that persona's PAT for the agent run, the console SQL and resumes; the browser only sends the persona name. In App Runtime the signed-in user is the persona (caller's rights). |
| Routing chips | `agent_router` tool_use events (`input.subagent_name`) render as "Routed to" or "Split across" chips above the answer. |
| Feedback | "Helpful" / "Not helpful" writes `OPS.APP_FEEDBACK`; a thumbs down sets `needs_review`, which `lab/evals` turns into candidate eval rows. The agent's own `:feedback` endpoint is also called (`client.feedback.send`, best effort). |
| Sidebar | Store Ops is replaced by the **Meridian Console**: account search, Account 360 (12 months from `CORE.DT_ACCOUNT_JOURNEY_MONTHLY`) with "ask about this account" context chips, and the **eval scorecard** (`EVALS.SCORECARD`: the deck's 5 test cases x P1/P2, the context ladder, personas). |
| SDK | `@snowflake/cortex-agent-sdk` 1.0.0. The REST resources (`agent`, `runs`, `threads`, `feedback`) moved to the `/api` entry, so the import path changed and nothing else did. |
| Removed | Store Ops simulator, the coco-runner container, SPCS deploy, Northwind brand and the ACME-only test scripts. Studio and Power Mode code remain, off unless `COCO_RUNNER_URL` / `POWER_MODE_ENABLED` are set. |

## Run it

From the module root: `./demo.sh app` writes `app/.env` from your connection and the persona PAT
files, then runs `npm run dev` (UI on http://localhost:5173, proxy on :8080). Manually:

```bash
cd app && npm install && cp .env.example .env   # fill SNOWFLAKE_ACCOUNT / USER / PAT file
npm run dev
```

Prerequisites: `../lab/setup.sql` and `./demo.sh agents` (the profile and MI aliases exist).

## Checks

| Script | What it proves |
|---|---|
| `npm test` | Unit tests (no Snowflake): spec merge, run seq mapping, rate limit, CSP, files, target and persona mapping |
| `npm run typecheck` | Client, server, scripts and `app-runtime/` |
| `npm run build` | Vite build plus the initial-chunk budget (300 KB / 90 KB gzip) |
| `npm run spike` | Live: a profile alias run emits `agent_router`, an MI alias resolves on the REST versions path, `feedback.send` is accepted, and each persona PAT can run the profile |
| `npm run build:sar` | Next.js standalone build of `app-runtime/` |

## Deploy to App Runtime

`npm run deploy:sar` (sync, then `snow app deploy --verbose` in `app-runtime/`). Confirm the
connection first. `app-runtime/app.yml` targets `CONTEXT_ORCH_DEMO.OPS` with `CALLERS_RIGHTS=true`,
so grant the persona roles to real users rather than using PATs. The exception is Compare, which runs as
the EXEC persona from the secret `MERIDIAN_MCP_PAT` through the EAI `MERIDIAN_SNOWFLAKE_API_EAI`
(`../lab/app_compare_access.sql`; run it before the first deploy). `server/auth.ts` (`runtimeMcpCredential`,
`patBaseUrl`) and `server/livePaths.ts` (`comparePaths`) hold that logic.
