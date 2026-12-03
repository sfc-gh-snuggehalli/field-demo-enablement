#!/usr/bin/env python3
"""Native Cortex Agent evaluations for the two suites, plus collection and the regression gate.

    python lab/run_evals.py                        # start both suites (context ladder + profile)
    python lab/run_evals.py --suite profile --no-wait
    python lab/run_evals.py --collect [--tag t]    # copy finished scores into EVALS.EVAL_SCORES
    python lab/run_evals.py --gate                 # thresholds on EVALS.SCORECARD; exit 1 on a miss
    python lab/run_evals.py --gate --gate-variant P1_THIN   # hold P1 to P2's bar (expected to fail)

Suites
  context   MERCHANT_INTELLIGENCE_AGENT, every aliased version, over EVALS.CONTEXT_EVAL_SET
            (answer_correctness, logical_consistency, custom governed_definition)
  profile   MERIDIAN_PROFILE P1_THIN and P2_EXPLICIT over EVALS.PROFILE_EVAL_SET, with the expected
            route in ground_truth_invocations (adds tool_selection_accuracy, tool_execution_accuracy
            and custom honest_partial)

Custom metrics are LLM-judged prompts in lab/evals/metrics/*.yaml, added inline to each run's config.

Runs execute in Snowflake in parallel and usually take 10-25 minutes. Evaluations run as the role
that starts them (SYSADMIN here) and cannot impersonate personas; lab/persona_eval.py covers that.
"""
import argparse
import datetime
import json
import os
import sys
import tempfile
import time

import yaml

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sf import DB, Sf  # noqa: E402

METRICS_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "evals", "metrics")

SUITES = {
    "context": dict(agent="MERCHANT_INTELLIGENCE_AGENT", table="CONTEXT_EVAL_SET", case_col="QUESTION_TYPE",
                    metrics=[("answer_correctness", "v3"), ("logical_consistency", "v3")], custom=["governed_definition"]),
    "profile": dict(agent="MERIDIAN_PROFILE", table="PROFILE_EVAL_SET", case_col="TEST_CASE",
                    metrics=[("answer_correctness", "v3"), ("logical_consistency", "v3"),
                             ("tool_selection_accuracy", None), ("tool_execution_accuracy", None)], custom=["honest_partial"]),
}

# Thresholds (the gate). Variant comparisons express the claims: explicit routing beats thin, the
# ontology beats the same semantic view on the contested "active merchants" question (Q1; per question,
# because the merged contested row averages it with Q6, which V1 already answers), and Cortex Sense
# answers the long-tail question the ontology version cannot.
GATES = [
    # (suite, test_case, variant, metric, min score)
    ("profile", "single_domain", "P2_EXPLICIT", "tool_selection_accuracy", 0.9),
    ("profile", "single_domain", "P2_EXPLICIT", "answer_correctness", 0.8),
    ("profile", "ambiguous", "P2_EXPLICIT", "tool_selection_accuracy", 0.75),
    ("profile", "out_of_scope", "P2_EXPLICIT", "answer_correctness", 0.9),
    ("context", "certified_number", "V4_INSTRUCTIONS", "answer_correctness", 0.75),
    ("context", "contested_meaning", "V4_INSTRUCTIONS", "answer_correctness", 0.75),
    ("context", "behavior", "V4_INSTRUCTIONS", "answer_correctness", 0.75),
    ("context", "long_tail", "V3_SENSE", "answer_correctness", 0.5),
    ("personas", "restricted_access", None, "passed", 0.9),
    ("personas", "incomplete_result", None, "passed", 0.9),
]
BETTER = [("profile", "ambiguous", "tool_selection_accuracy", "P2_EXPLICIT", "P1_THIN"),
          ("profile", "across_domains", "answer_correctness", "P2_EXPLICIT", "P1_THIN"),
          ("question", "Q1", "answer_correctness", "V2_ONTOLOGY", "V1_GOVERNED_SV"),
          ("context", "long_tail", "answer_correctness", "V3_SENSE", "V2_ONTOLOGY")]


def custom_metrics(suite):
    """The suite's custom metrics as YAML list items, indented under `metrics:`."""
    out = ""
    for name in SUITES[suite].get("custom", []):
        with open(os.path.join(METRICS_DIR, f"{name}.yaml")) as f:
            m = yaml.safe_load(f)
        out += "".join("  " + line + "\n" for line in yaml.safe_dump([m], sort_keys=False, width=1000).splitlines())
    return out


def config(suite, alias, tag, ds, with_dataset):
    s = SUITES[suite]
    metrics = "".join(f'  - name: "{m}"\n' + (f'    version: "{v}"\n' if v else "") for m, v in s["metrics"]) + custom_metrics(suite)
    dataset = (f'dataset:\n  dataset_type: "CORTEX AGENT"\n  table_name: "{DB}.EVALS.{s["table"]}"\n  dataset_name: "{ds}"\n'
               f'  column_mapping:\n    query_text: "INPUT_QUERY"\n    ground_truth: "GROUND_TRUTH"\n') if with_dataset else ""
    return (f'{dataset}evaluation:\n  agent_params:\n    agent_name: "{DB}.AGENTS.{s["agent"]}"\n    agent_type: "CORTEX AGENT"\n'
            f'    agent_version: "{alias}"\n  run_params:\n    label: "meridian {suite} {alias}"\n    description: "Eval tag {tag}"\n'
            f'  source_metadata:\n    type: "dataset"\n    dataset_name: "{ds}"\nmetrics:\n{metrics}')


def aliases(c, agent):
    return sorted(r["alias"] for r in c.q(f"SHOW VERSIONS IN AGENT {DB}.AGENTS.{agent}") if r.get("alias"))


def start(c, suites, tag, versions, wait):
    runs = {}
    for suite in suites:
        s = SUITES[suite]
        ds = f"DS_{suite.upper()}_{tag.upper()}"
        todo = [v for v in aliases(c, s["agent"]) if not versions or v in versions]
        for i, alias in enumerate(todo):
            tmp = tempfile.mkdtemp()
            path = os.path.join(tmp, f"{suite}_{alias}.yaml")
            with open(path, "w") as f:
                # Only the first config of a suite carries the dataset block; the rest reuse it.
                f.write(config(suite, alias, tag, ds, with_dataset=(i == 0)))
            c.q(f"PUT 'file://{path}' '@{DB}.EVALS.CONFIGS/{tag}/' AUTO_COMPRESS=FALSE OVERWRITE=TRUE")
            run = f"{tag}_{suite}_{alias}"
            cfg = f"@{DB}.EVALS.CONFIGS/{tag}/{suite}_{alias}.yaml"
            c.q(f"CALL EXECUTE_AI_EVALUATION('START', OBJECT_CONSTRUCT('run_name', '{run}'), '{cfg}')")
            c.q(f"INSERT INTO {DB}.EVALS.EVAL_RUNS VALUES ('{tag}', '{suite}', '{s['agent']}', '{alias}', '{run}', CURRENT_TIMESTAMP())")
            runs[run] = cfg
            print(f"started {run}")
            if i == 0:
                time.sleep(20)  # let the first run materialize the shared dataset
    if not wait:
        print(f"\nTag {tag}. When the runs finish: ./demo.sh collect --tag {tag}")
        return
    pending = dict(runs)
    while pending:
        time.sleep(60)
        for run, cfg in list(pending.items()):
            st = str(c.q(f"CALL EXECUTE_AI_EVALUATION('STATUS', OBJECT_CONSTRUCT('run_name', '{run}'), '{cfg}')", check=False)).upper()
            if any(x in st for x in ("COMPLETED", "FAILED", "CANCELLED")):
                print(f"{run}: {'COMPLETED' if 'COMPLETED' in st else 'FAILED'}")
                pending.pop(run)
        if pending:
            print(f"  waiting on {len(pending)} run(s)")
    collect(c, tag)


def collect(c, tag=None):
    tag = tag or c.scalar(f"SELECT MAX(TAG) FROM {DB}.EVALS.EVAL_RUNS")
    runs = c.q(f"SELECT SUITE, AGENT_NAME, VERSION_ALIAS, RUN_NAME FROM {DB}.EVALS.EVAL_RUNS WHERE TAG = '{tag}'")
    c.q(f"DELETE FROM {DB}.EVALS.EVAL_SCORES WHERE TAG = '{tag}'")
    tmp = f"{DB}.EVALS.EVAL_DATA_TMP"
    for r in runs:
        s = SUITES[r["SUITE"]]
        # GET_AI_EVALUATION_DATA is slow (minutes per run): read it once, then derive both inserts.
        c.q(f"""CREATE OR REPLACE TRANSIENT TABLE {tmp} AS SELECT * FROM TABLE(SNOWFLAKE.LOCAL.GET_AI_EVALUATION_DATA(
                '{DB}', 'AGENTS', '{r["AGENT_NAME"]}', 'CORTEX AGENT', '{r["RUN_NAME"]}'))""")
        # Per-row scores joined back to the eval set for the test case / question type. Custom
        # metrics are judged 0-10; divide by 10 so every metric is on the built-ins' 0-1 scale.
        custom = ", ".join(f"'{m}'" for m in s.get("custom", [])) or "''"
        c.q(f"""INSERT INTO {DB}.EVALS.EVAL_SCORES
            SELECT '{tag}', '{r["SUITE"]}', e.{s["case_col"]}, '{r["VERSION_ALIAS"]}', d.METRIC_NAME,
                   IFF(d.METRIC_NAME IN ({custom}), d.EVAL_AGG_SCORE / 10, d.EVAL_AGG_SCORE), e.INPUT_QUERY, CURRENT_TIMESTAMP()
            FROM {tmp} d JOIN {DB}.EVALS.{s["table"]} e ON e.INPUT_QUERY = d.INPUT
            WHERE d.EVAL_AGG_SCORE IS NOT NULL""")
        # Economics per question (one row per record): latency and agent input tokens.
        c.q(f"""INSERT INTO {DB}.EVALS.EVAL_SCORES
            WITH d AS (SELECT DISTINCT RECORD_ID, INPUT, DURATION_MS, TOTAL_INPUT_TOKENS FROM {tmp})
            SELECT '{tag}', '{r["SUITE"]}', e.{s["case_col"]}, '{r["VERSION_ALIAS"]}', 'latency_s', d.DURATION_MS / 1000, e.INPUT_QUERY, CURRENT_TIMESTAMP()
            FROM d JOIN {DB}.EVALS.{s["table"]} e ON e.INPUT_QUERY = d.INPUT
            UNION ALL
            SELECT '{tag}', '{r["SUITE"]}', e.{s["case_col"]}, '{r["VERSION_ALIAS"]}', 'input_tokens', d.TOTAL_INPUT_TOKENS, e.INPUT_QUERY, CURRENT_TIMESTAMP()
            FROM d JOIN {DB}.EVALS.{s["table"]} e ON e.INPUT_QUERY = d.INPUT""")
        print(f"{r['RUN_NAME']}: collected")
    c.q(f"DROP TABLE IF EXISTS {tmp}")
    print(f"\nScores for tag {tag} are in EVALS.EVAL_SCORES; the app's scorecard and notebook 03 read EVALS.SCORECARD.")


def gate(c, variant=None):
    """variant: hold that profile version to P2_EXPLICIT's thresholds (e.g. a candidate before its alias moves)."""
    rows = c.q(f"SELECT SUITE, TEST_CASE, VARIANT, METRIC, SCORE, SOURCE FROM {DB}.EVALS.SCORECARD")
    idx = {(r["SUITE"], r["TEST_CASE"], r["VARIANT"], r["METRIC"]): float(r["SCORE"]) for r in rows}
    # Per-question context scores (EVALS.QUESTION_SCORECARD) under suite "question", test case = Q1..Q6.
    for r in c.q(f"SELECT QUESTION_ID, VARIANT, METRIC, SCORE FROM {DB}.EVALS.QUESTION_SCORECARD WHERE SCORE IS NOT NULL"):
        idx[("question", r["QUESTION_ID"], r["VARIANT"], r["METRIC"])] = float(r["SCORE"])
    gates = GATES if not variant else [(s, t, variant if v == "P2_EXPLICIT" else v, m, f) for s, t, v, m, f in GATES]
    failed = 0
    for suite, case, variant_, metric, floor in gates:
        hits = [v for (s, t, var, m), v in idx.items() if s == suite and t == case and m == metric and (variant_ is None or var == variant_)]
        if not hits:
            print(f"SKIP  {suite}/{case}/{variant_ or '*'}/{metric}: no results yet")
            continue
        score = min(hits)
        ok = score >= floor
        failed += not ok
        print(f"{'PASS' if ok else 'FAIL'}  {suite}/{case}/{variant_ or 'every persona'}/{metric}: {score:.2f} (min {floor})")
    for suite, case, metric, a, b in BETTER if not variant else []:
        va, vb = idx.get((suite, case, a, metric)), idx.get((suite, case, b, metric))
        if va is None or vb is None:
            print(f"SKIP  {suite}/{case}/{metric}: {a} vs {b} not both present")
            continue
        ok = va > vb
        failed += not ok
        print(f"{'PASS' if ok else 'FAIL'}  {suite}/{case}/{metric}: {a} {va:.2f} > {b} {vb:.2f}")
    sys.exit(1 if failed else 0)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--suite", default="all", choices=["context", "profile", "all"])
    p.add_argument("--versions", default=None, help="comma-separated aliases (default: every aliased version)")
    p.add_argument("--tag", default=None)
    p.add_argument("--no-wait", action="store_true")
    p.add_argument("--collect", action="store_true")
    p.add_argument("--gate", action="store_true")
    p.add_argument("--gate-variant", default=None, help="with --gate: hold this profile version to P2_EXPLICIT's thresholds")
    p.add_argument("-c", "--connection", default=None)
    a = p.parse_args()
    c = Sf(a.connection, schema="EVALS")
    if a.gate:
        return gate(c, a.gate_variant)
    if a.collect:
        return collect(c, a.tag)
    tag = a.tag or "e" + datetime.datetime.utcnow().strftime("%Y%m%d%H%M")
    suites = list(SUITES) if a.suite == "all" else [a.suite]
    start(c, suites, tag, a.versions.upper().split(",") if a.versions else None, wait=not a.no_wait)


if __name__ == "__main__":
    main()
