// Meridian Console data and answer feedback. Every statement is fixed here with bind parameters;
// the browser only sends ids and search text. Console reads run with the selected persona's PAT
// (default role), so the row access policy on DIM_ACCOUNT gives a CSM their region only, exactly
// what that persona's agent answers see. Feedback is written with the app's own role.
//
// Tables (lab/setup.sql):
//   CORE.DIM_ACCOUNT                 one row per merchant account
//   CORE.DT_ACCOUNT_JOURNEY_MONTHLY  account x month: GMV, pipeline, adoption, partner apps, health
//   EVALS.SCORECARD                  suite x test_case x variant x metric (live runs, else snapshot)
//   EVALS.QUESTION_SCORECARD         context question x variant x metric, with the question catalog
//   OPS.APP_FEEDBACK                 thumbs from this app; rows marked needs_review feed the eval set
import { randomUUID } from "node:crypto";
import type { FeedbackRequest } from "../shared/protocol";
import { agentClient } from "./auth";
import { config } from "./config";
import { log } from "./log";
import { sql } from "./sqlapi";
import { resolveTarget } from "./targets";

const ACCOUNT_ID = /^[A-Za-z0-9-]{1,24}$/;

interface Who {
  persona?: string;
  callerToken?: string;
}

const readOpts = (w: Who) => ({ persona: w.persona, callerToken: w.callerToken, role: w.persona ? undefined : config().sqlReadonlyRole ?? config().role });

export async function listAccounts(q: string, w: Who) {
  const term = q.trim().slice(0, 60) || null;
  return sql(
    `SELECT account_id, account_name, segment, region, industry, lifecycle_status
       FROM ${config().coreSchema}.DIM_ACCOUNT
      WHERE ? IS NULL OR account_name ILIKE '%' || ? || '%' OR account_id = UPPER(?)
      ORDER BY account_name
      LIMIT 50`,
    [term, term, term],
    readOpts(w),
  );
}

export async function getAccount(id: string, w: Who) {
  if (!ACCOUNT_ID.test(id)) return undefined;
  const core = config().coreSchema;
  const [head, trend] = await Promise.all([
    sql(`SELECT account_id, account_name, segment, region, industry, lifecycle_status, owner_csm FROM ${core}.DIM_ACCOUNT WHERE account_id = ?`, [id], readOpts(w)),
    sql(
      `SELECT TO_VARCHAR(month_start, 'YYYY-MM') AS month, net_gmv_usd, txn_count, active_features, open_pipeline_usd, partner_apps, health_score, journey_stage
         FROM ${core}.DT_ACCOUNT_JOURNEY_MONTHLY
        WHERE account_id = ?
        ORDER BY month_start DESC
        LIMIT 12`,
      [id],
      readOpts(w),
    ),
  ]);
  if (!head.length) return undefined; // not visible to this persona, or no such account
  return { account: head[0], trend: trend.reverse() };
}

export async function scorecard(w: Who) {
  return sql(
    `SELECT suite, test_case, variant, metric, score, n, TO_VARCHAR(run_at, 'YYYY-MM-DD HH24:MI') AS run_at, source
       FROM ${config().evalsSchema}.SCORECARD
      ORDER BY suite, test_case, variant, metric`,
    [],
    readOpts(w),
  );
}

/** Per-question context scores with the question catalog (failure mode, trap, wrong/right answer, fixing layer). */
export async function questionScorecard(w: Who) {
  return sql(
    `SELECT question_id, label, question, failure_mode, trap, wrong_answer, right_answer, fix_version, fix_layer, how_it_fixes,
            variant, metric, score, n, TO_VARCHAR(run_at, 'YYYY-MM-DD HH24:MI') AS run_at, source
       FROM ${config().evalsSchema}.QUESTION_SCORECARD
      ORDER BY question_id, variant, metric`,
    [],
    readOpts(w),
  );
}

/** One OPS.APP_FEEDBACK row (needs_review for thumbs down) plus, best effort, the agent's own
 *  :feedback endpoint so the signal also shows up in Snowsight's agent monitoring. */
export async function saveFeedback(f: FeedbackRequest, owner: string, callerToken?: string) {
  const cfg = config();
  const target = resolveTarget(f.target);
  const id = randomUUID();
  await sql(
    `INSERT INTO ${cfg.feedbackTable}
       (feedback_id, user_name, persona, target_id, agent_name, agent_version, thread_id, message_id, positive, comment, question, answer, subagents, needs_review, created_at)
     SELECT ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, PARSE_JSON(?), ?, CURRENT_TIMESTAMP()`,
    [
      id, owner, f.persona ?? null, target.id, target.name, target.version ?? null, f.threadId ?? null, f.messageId,
      !!f.positive, (f.comment ?? "").slice(0, 2000), String(f.question ?? "").slice(0, 4000), String(f.answer ?? "").slice(0, 16000),
      JSON.stringify((f.subagents ?? []).slice(0, 10)), !f.positive,
    ],
    { role: cfg.role, callerToken },
  );
  try {
    await agentClient(callerToken, f.persona).feedback.send(
      { database: cfg.agentDatabase, schema: cfg.agentSchema, name: target.name },
      { positive: !!f.positive, feedback_message: f.comment || undefined, thread_id: f.threadId },
    );
  } catch (e: any) {
    log("warn", "agent feedback endpoint failed (row still saved)", { status: e?.status, error: e?.message });
  }
  return { ok: true, id };
}
