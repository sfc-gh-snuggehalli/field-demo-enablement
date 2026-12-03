#!/usr/bin/env python3
"""One question through three paths at once, printed as JSON (the app's Compare paths page):

  agent_api       the profile (P2_EXPLICIT) over the Agent REST API: Snowflake routes
  profile_mcp     a host model calling the profile MCP server (one tool): Snowflake routes
  domain_mcp      a host model with the routing skill calling the domain MCP server (five tools):
                  the client routes

    python lab/compare_paths.py "How many merchants churned in Q3 2026?" [--persona CSM]
"""
import argparse
import json
import os
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

LAB = Path(__file__).resolve().parent
sys.path.insert(0, str(LAB))
# The app server starts this without demo.sh's environment; read the module .env the same way
# the notebooks do.
env = LAB.parent / ".env"
if env.exists():
    for line in env.read_text().splitlines():
        if "=" in line and not line.startswith("#"):
            k, v = line.split("=", 1)
            os.environ.setdefault(k, v)

from agent_api import run_agent, summarize, user  # noqa: E402
import host_sim  # noqa: E402


def via_agent_api(question, persona):
    resp, ms = run_agent("MERIDIAN_PROFILE", [user(question)], persona=persona, version="P2_EXPLICIT")
    s = summarize(resp)
    return dict(answer=s["text"], tools=["agent_router"] * len(s["routes"]), routes=[r.split(".")[-1] for r in s["routes"]],
                skipped=len(s["skipped"]), seconds=round(ms / 1000, 1), model_calls=None, error=s["error"])


def via_mcp(door):
    def go(question, persona):
        r = host_sim.ask(door, question, persona)
        return dict(r, skipped=None, error=None)
    return go


PATHS = {"agent_api": via_agent_api, "profile_mcp": via_mcp("profile"), "domain_mcp": via_mcp("domain")}


def safe(fn, question, persona):
    t0 = time.time()
    try:
        return fn(question, persona)
    except Exception as e:  # one failed path must not hide the other two
        msg = f"{type(e).__name__}: {e}"
        if "does not exist or not authorized" in msg:
            # lab/access.sql grants the domain MCP to EXEC only; other personas get the profile MCP.
            msg = "Not granted to this persona: no USAGE on this MCP server (lab/access.sql)."
        return dict(answer="", tools=[], routes=[], skipped=None, model_calls=None,
                    seconds=round(time.time() - t0, 1), error=msg[:400])


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("question")
    p.add_argument("--persona", default=None, choices=["EXEC", "CSM", "PARTNER_MGR"])
    a = p.parse_args()
    with ThreadPoolExecutor(len(PATHS)) as pool:
        futures = {k: pool.submit(safe, fn, a.question, a.persona) for k, fn in PATHS.items()}
        out = {k: f.result() for k, f in futures.items()}
    print(json.dumps({"question": a.question, "persona": a.persona, "paths": out}))


if __name__ == "__main__":
    main()
