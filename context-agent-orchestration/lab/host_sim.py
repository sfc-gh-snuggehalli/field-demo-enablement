#!/usr/bin/env python3
"""Front door A vs B: the same question through the two MCP servers, as an MCP client would send it.

    python lab/host_sim.py "How many merchants were active last month?"
    python lab/host_sim.py --persona CSM "..."        # tool calls as a persona (its PAT)
    python lab/host_sim.py --only profile "..."

  A  domain   MERIDIAN_DOMAIN_MCP (five agent tools). A host Claude model, given the client-side
              routing skill (lab/routing_skill/SKILL.md), picks the tool: routing lives in the client.
  B  profile  MERIDIAN_PROFILE_MCP (one tool). The host model just forwards the question and the
              profile routes inside Snowflake: one set of routing rules for every client.

The host model runs on Cortex's Anthropic-compatible Messages API with the presenter's PAT; the tool
calls use the persona's PAT, the identity the MCP server and the agents see.
"""
import argparse
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from agent_api import pat  # noqa: E402
from host_llm import host_client, run_turn  # noqa: E402
from snowflake_mcp import PatAuth, SnowflakeMcpClient, mcp_server_url  # noqa: E402

LAB = os.path.dirname(os.path.abspath(__file__))
SERVERS = {"domain": "MERIDIAN_DOMAIN_MCP", "profile": "MERIDIAN_PROFILE_MCP"}


def ask(front_door, question, persona=None):
    account = os.environ["SNOWFLAKE_ACCOUNT"]
    mcp = SnowflakeMcpClient(mcp_server_url(account, "CONTEXT_ORCH_DEMO", "AGENTS", SERVERS[front_door]), PatAuth(pat(persona)))
    tools, _ = mcp.list_tools()
    skill = open(os.path.join(LAB, "routing_skill", "SKILL.md")).read() if front_door == "domain" else ""
    t0 = time.time()
    result = run_turn(host_client(account), mcp, tools, [], question, skill=skill)
    calls = [s.tool_name for s in result.steps if s.kind == "tool"]
    routes = []
    for s in result.steps:
        if s.kind == "tool" and s.parsed:
            found = [(d.get("input") or {}).get("subagent_name", "") for d in s.parsed.get("delegations", []) or []
                     if isinstance(d, dict)]
            routes += [r.split(".")[-1] for r in (found if any(found) else s.parsed.get("subagents") or [])]
    routes = list(dict.fromkeys(r for r in routes if r))
    return dict(answer=result.answer, tools=calls, routes=routes, seconds=round(time.time() - t0, 1),
                model_calls=sum(1 for s in result.steps if s.kind == "model"))


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("question")
    p.add_argument("--persona", default=None, choices=["EXEC", "CSM", "PARTNER_MGR"])
    p.add_argument("--only", default=None, choices=list(SERVERS))
    a = p.parse_args()
    for door in [a.only] if a.only else ["domain", "profile"]:
        r = ask(door, a.question, a.persona)
        label = "A  domain MCP + client routing skill" if door == "domain" else "B  profile MCP (Snowflake routes)"
        print(f"\n=== {label} ===")
        print(f"tool calls: {r['tools'] or 'none'}   host model calls: {r['model_calls']}   {r['seconds']} s")
        if r["routes"]:
            print(f"profile routed to: {r['routes']}")
        print(r["answer"])


if __name__ == "__main__":
    main()
