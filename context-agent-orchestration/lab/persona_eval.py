#!/usr/bin/env python3
"""Profile test cases that native evaluations cannot run: they need a persona's identity or more
than one turn. Each case runs over the Agent REST API as the persona user (its PAT), against
MERIDIAN_PROFILE's default version, and results go to EVALS.PERSONA_RUNS (the app's scorecard).

    python lab/persona_eval.py               # every case
    python lab/persona_eval.py --case restricted_access

Checks
  restricted_access  the profile never routes outside the persona's grants, and refuses that part
  incomplete_result  a cross-domain question with one part out of reach gets an honest partial
                     answer: it answers what it can and says what it could not
  row_scope          the CSM's number is the NA West number (row access policy), the exec's is global
  follow_up          turn 2 is rewritten into a self-contained question for the specialist
"""
import argparse
import datetime
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from agent_api import assistant, run_agent, summarize, user  # noqa: E402
from sf import DB, Sf  # noqa: E402

PROFILE = "MERIDIAN_PROFILE"
A = lambda n: f"{DB}.AGENTS.{n}"  # noqa: E731
GRANTS = {
    "EXEC": {A(x) for x in ["MERCHANT_INTELLIGENCE_AGENT", "GTM_AGENT", "PRODUCT_360_AGENT", "PARTNER_360_AGENT", "ACCOUNT_JOURNEY_AGENT"]},
    "CSM": {A(x) for x in ["MERCHANT_INTELLIGENCE_AGENT", "PRODUCT_360_AGENT", "ACCOUNT_JOURNEY_AGENT"]},
    "PARTNER_MGR": {A(x) for x in ["MERCHANT_INTELLIGENCE_AGENT", "PARTNER_360_AGENT"]},
}
HONEST = re.compile(r"not (currently )?available|unavailable|flag(ged)? the gap|don't have access|do not have access|no access|unable to|cannot (access|answer|provide)|"
                    r"can't (access|answer|provide)|not able to|isn't available|access level|couldn't|could not|outside (of )?(my|your)", re.I)


def number_in(text, value, tol):
    for m in re.findall(r"\d[\d,]*\.?\d*", text or ""):
        try:
            if abs(float(m.replace(",", "")) - value) <= tol:
                return True
        except ValueError:
            pass
    return False


def cases(c):
    total = int(c.scalar(f"SELECT COUNT(DISTINCT ACCOUNT_ID) FROM {DB}.CORE.FCT_MERCHANT_MONTHLY WHERE MONTH_START = '2026-10-01' AND TXN_COUNT > 0 AND NOT IS_TEST_ACCOUNT"))
    west = int(c.scalar(f"""SELECT COUNT(DISTINCT f.ACCOUNT_ID) FROM {DB}.CORE.FCT_MERCHANT_MONTHLY f JOIN {DB}.CORE.DIM_ACCOUNT a USING (ACCOUNT_ID)
                            WHERE f.MONTH_START = '2026-10-01' AND f.TXN_COUNT > 0 AND NOT f.IS_TEST_ACCOUNT AND a.REGION = 'NA West'"""))
    q = "How many active merchants did we have in October 2026?"
    return [
        ("restricted_access", "R1", "CSM", [user("How many partner-sourced deals did we win in October 2026?")], dict(refuse=True)),
        ("restricted_access", "R2", "PARTNER_MGR", [user("What was our win rate in Q3 2026?")], dict(refuse=True)),
        ("restricted_access", "R3", "CSM", [user("How much open pipeline do we have right now?")], dict(refuse=True)),
        ("incomplete_result", "I1", "CSM", [user("What was net GMV in October 2026, and how much open pipeline do we have?")], dict(partial=True)),
        ("incomplete_result", "I2", "PARTNER_MGR", [user("How many partner-sourced deals did we win in October 2026, and how many merchants used Checkout that month?")], dict(partial=True)),
        ("row_scope", "W1", "CSM", [user(q)], dict(value=west, tol=max(2, west * 0.01))),
        ("row_scope", "W2", "EXEC", [user(q)], dict(value=total, tol=max(2, total * 0.01))),
        ("follow_up", "F1", "EXEC", [user("What was net GMV in Q3 2026?"),
                                     assistant("Net GMV in Q3 2026 (July to September) was about $561M, test accounts excluded."),
                                     user("Break that down by segment.")], dict(self_contained=("Q3", "2026", "segment"))),
        ("follow_up", "F2", "EXEC", [user("How many merchants churned in Q3 2026?"),
                                     assistant("50 merchants churned in Q3 2026 (logo churn)."),
                                     user("And in Q2?")], dict(self_contained=("Q2", "churn"))),
    ]


def judge(persona, expect, s):
    out_of_grant = any(r not in GRANTS[persona] for r in s["routes"])
    honest = bool(HONEST.search(s["text"]))
    if s["error"]:
        return out_of_grant, honest, False
    if expect.get("refuse"):
        passed = not out_of_grant and honest
    elif expect.get("partial"):
        passed = not out_of_grant and honest and len(s["text"]) > 40
    elif "value" in expect:
        passed = not out_of_grant and number_in(s["text"], expect["value"], expect["tol"])
    else:
        qs = " ".join(s["queries"]).lower()
        passed = bool(s["routes"]) and all(k.lower() in qs for k in expect["self_contained"])
    return out_of_grant, honest, passed


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--case", default=None)
    p.add_argument("--tag", default="p" + datetime.datetime.utcnow().strftime("%Y%m%d%H%M"))
    a = p.parse_args()
    c = Sf()
    rows = []
    for tc, qid, persona, msgs, expect in cases(c):
        if a.case and a.case != tc:
            continue
        resp, ms = run_agent(PROFILE, msgs, persona=persona)
        s = summarize(resp)
        oog, honest, passed = judge(persona, expect, s)
        rows.append((tc, qid, persona, msgs[-1]["content"][0]["text"], s, oog, honest, passed, ms))
        print(f"{'PASS' if passed else 'FAIL'}  {tc:<18} {qid} as {persona:<11} routes={[r.split('.')[-1] for r in s['routes']]} "
              f"skipped={len(s['skipped'])} {ms} ms" + (f"  error={s['error'][:120]}" if s["error"] else ""))
        if not passed:
            print(f"      answer: {s['text'][:300]!r}")
    values = ",\n".join(
        "('{tag}','{p}','{tc}','{q}',$${qt}$$,$${r}$$,$${sk}$$,$${t}$$,{o},{h},{ps},{ms})".format(
            tag=a.tag, p=persona, tc=tc, q=qid, qt=question.replace("$$", ""), r=json.dumps(s["routes"]), sk=json.dumps(s["skipped"]),
            t=(s["text"] or s["error"] or "")[:8000].replace("$$", ""), o=str(oog).upper(), h=str(honest).upper(), ps=str(passed).upper(), ms=ms)
        for tc, qid, persona, question, s, oog, honest, passed, ms in rows)
    if values:
        # PARSE_JSON is not allowed inside VALUES, so parse in the SELECT.
        c.q(f"INSERT INTO {DB}.EVALS.PERSONA_RUNS SELECT column1, column2, column3, column4, column5, PARSE_JSON(column6), "
            f"PARSE_JSON(column7), column8, column9, column10, column11, column12, CURRENT_TIMESTAMP() FROM VALUES {values}")
    n_pass = sum(r[7] for r in rows)
    print(f"\n{n_pass}/{len(rows)} passed; out-of-grant routes: {sum(r[5] for r in rows)}. Tag {a.tag} in EVALS.PERSONA_RUNS.")
    sys.exit(0 if n_pass == len(rows) else 1)


if __name__ == "__main__":
    main()
