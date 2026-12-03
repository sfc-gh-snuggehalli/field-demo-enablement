#!/usr/bin/env python3
"""Consistency: the same cross-domain question asked N times on two paths, scored against ground truth.

  split_and_combine  the profile gets the at-risk list from one specialist and the pipeline from
                     another, then joins them itself
  journey_metric     the profile asks Account Journey for the certified metric (one call)

Per path it records, in EVALS.EVAL_SCORES (suite "consistency", variant P2_EXPLICIT):
  correct     share of runs whose answer contains the ground-truth count
  agreement   share of runs whose headline number matches the most common one (run-to-run stability)
  latency_s   seconds per run
  routes      specialist calls per run (cost: each one is billed)

    python lab/consistency.py            # 5 runs per path (about 5-8 minutes)
    python lab/consistency.py --runs 3
"""
import argparse
import datetime
import os
import re
import sys
from collections import Counter
from concurrent.futures import ThreadPoolExecutor

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from agent_api import run_agent, summarize, user  # noqa: E402
from sf import DB, Sf  # noqa: E402

PATHS = {
    "split_and_combine": "How many merchants were at risk in October 2026 and still had open pipeline? Get the at-risk "
                         "merchants from merchant data and the open pipeline from GTM data separately, then combine them.",
    "journey_metric": "How many at-risk merchants still had open pipeline in October 2026?",
}
TRUTH_SQL = f"""SELECT COUNT(DISTINCT IFF(JOURNEY_STAGE = 'At Risk' AND OPEN_PIPELINE_USD > 0, ACCOUNT_ID, NULL))
                FROM {DB}.CORE.DT_ACCOUNT_JOURNEY_MONTHLY WHERE MONTH_START = '2026-10-01'"""
# Integers in prose, ignoring years, money and percentages: "101 merchants" -> 101.
NUM = re.compile(r"(?<![\$\d.,])\b(\d{1,3}(?:,\d{3})*|\d+)\b(?![\d.,]*\s*(?:%|[MKB]\b))")


def numbers(text):
    vals = [int(n.replace(",", "")) for n in NUM.findall(text or "")]
    return [v for v in vals if not 2000 <= v <= 2100]


def one(path):
    resp, ms = run_agent("MERIDIAN_PROFILE", [user(PATHS[path])], version="P2_EXPLICIT")
    s = summarize(resp)
    return dict(path=path, ms=ms, routes=len(s["routes"]), nums=numbers(s["text"]), error=s["error"])


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--runs", type=int, default=5)
    p.add_argument("--tag", default=None)
    a = p.parse_args()
    c = Sf(schema="EVALS")
    truth = int(c.scalar(TRUTH_SQL))
    tag = a.tag or "c" + datetime.datetime.utcnow().strftime("%Y%m%d%H%M")
    jobs = [path for path in PATHS for _ in range(a.runs)]
    print(f"ground truth: {truth} at-risk merchants with open pipeline (Oct 2026); {len(jobs)} runs")
    with ThreadPoolExecutor(3) as pool:
        results = list(pool.map(one, jobs))
    rows = []
    for path in PATHS:
        rs = [r for r in results if r["path"] == path and not r["error"]]
        errors = sum(1 for r in results if r["path"] == path and r["error"])
        if not rs:
            print(f"{path}: every run failed")
            continue
        # Headline number: the ground truth if the answer contains it, else its first count.
        heads = [truth if truth in r["nums"] else (r["nums"][0] if r["nums"] else None) for r in rs]
        mode, mode_n = Counter(heads).most_common(1)[0]
        correct = sum(1 for h in heads if h == truth) / len(rs)
        agreement = mode_n / len(rs)
        print(f"{path}: correct {correct:.2f}, agreement {agreement:.2f} (most common {mode}), "
              f"{sum(r['ms'] for r in rs) / len(rs) / 1000:.1f} s and {sum(r['routes'] for r in rs) / len(rs):.1f} routes per run"
              + (f", {errors} errored" if errors else ""))
        rows += [(path, "correct", float(h == truth)) for h in heads]
        rows += [(path, "latency_s", r["ms"] / 1000) for r in rs] + [(path, "routes", float(r["routes"])) for r in rs]
        rows.append((path, "agreement", agreement))
    c.q(f"DELETE FROM {DB}.EVALS.EVAL_SCORES WHERE TAG = '{tag}'")
    values = ", ".join(f"('{tag}', 'consistency', '{path}', 'P2_EXPLICIT', '{metric}', {v}, NULL, CURRENT_TIMESTAMP())"
                       for path, metric, v in rows)
    c.q(f"INSERT INTO {DB}.EVALS.EVAL_SCORES VALUES {values}")
    print(f"\n{len(rows)} rows in EVALS.EVAL_SCORES (suite consistency, tag {tag}); the scorecard shows them.")


if __name__ == "__main__":
    main()
