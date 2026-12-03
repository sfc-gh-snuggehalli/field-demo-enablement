#!/usr/bin/env python3
"""Ask one question through the Agent REST API and print the answer with its routing trace.

    python lab/ask.py "How many partner-sourced deals did we win in October 2026?"
    python lab/ask.py --persona CSM "..."           # as the CSM persona (its PAT and default role)
    python lab/ask.py --target profile-p1 "..."     # thin routing (P1_THIN)
    python lab/ask.py --target mi-v0 "..."          # a Merchant Intelligence context layer
    python lab/ask.py --json "..."                   # one JSON object (the app's Ask live panel)
"""
import argparse
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from agent_api import run_agent, summarize, user  # noqa: E402

TARGETS = {
    "profile": ("MERIDIAN_PROFILE", "P2_EXPLICIT"), "profile-p1": ("MERIDIAN_PROFILE", "P1_THIN"),
    "mi-v0": ("MERCHANT_INTELLIGENCE_AGENT", "V0_WIDE_SV"), "mi-v1": ("MERCHANT_INTELLIGENCE_AGENT", "V1_GOVERNED_SV"),
    "mi-v2": ("MERCHANT_INTELLIGENCE_AGENT", "V2_ONTOLOGY"),
    "mi-v3": ("MERCHANT_INTELLIGENCE_AGENT", "V3_SENSE"),
    "mi-v4": ("MERCHANT_INTELLIGENCE_AGENT", "V4_INSTRUCTIONS"),
}


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("question")
    p.add_argument("--persona", default=None, choices=["EXEC", "CSM", "PARTNER_MGR"])
    p.add_argument("--target", default="profile", choices=list(TARGETS))
    p.add_argument("--json", action="store_true", help="print one JSON object instead of text")
    a = p.parse_args()
    agent, version = TARGETS[a.target]
    resp, ms = run_agent(agent, [user(a.question)], persona=a.persona, version=version)
    s = summarize(resp)
    if a.json:
        print(json.dumps({"target": a.target, "agent": agent, "version": version, "persona": a.persona, "ms": ms,
                          "routes": [r.split(".")[-1] for r in s["routes"]], "skipped": len(s["skipped"]),
                          "answer": s["text"], "error": s["error"]}))
        return
    if s["error"]:
        sys.exit(s["error"])
    print(f"{agent}!{version} as {a.persona or 'you'}  ({ms} ms)")
    for r, q in zip(s["routes"], s["queries"]):
        print(f"  routed to {r.split('.')[-1]}: {q}")
    for w in s["skipped"]:
        print(f"  skipped (399569): {w}")
    print("\n" + s["text"])


if __name__ == "__main__":
    main()
