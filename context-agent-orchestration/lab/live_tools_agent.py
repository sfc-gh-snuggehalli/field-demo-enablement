#!/usr/bin/env python3
"""A live agent over MCP: one question, the governed data (Meridian Assist) and, optionally,
documents (Glean), with the turn's tool calls recorded by AI Gateway Tools.

The agent is LangGraph's ReAct loop on a Claude model served by Cortex (the Anthropic-compatible
Messages endpoint, your PAT). Routes:

  direct  MERIDIAN_PROFILE_MCP over its own endpoint with your PAT (or a persona's PAT). Works
          right after ./demo.sh setup; no Tools needed.
  tools   Meridian Assist and Glean, both through AI Gateway Tools, exactly as CoCo Desktop calls
          them: OAuth as your Snowflake user (lab/tools_oauth.py). Needs the README's "Optional:
          Tools with Glean" steps. Runs as your DEFAULT_ROLE, so grants still decide the answer.
  glean   Glean through Tools only.

Every MCP request in a turn carries the same W3C traceparent; through Tools, the gateway records
each tool call under that trace_id in AGENT_TRACE_TABLE (step 4 of lab/tools_setup.sql) and on
the Tools Activity page.

    uv run python lab/live_tools_agent.py                       # direct, first vetted prompt
    uv run python lab/live_tools_agent.py --route tools         # Glean + Meridian Assist via Tools
    uv run python lab/live_tools_agent.py --route direct --persona CSM "How much open pipeline do we have?"

Tools server names default to "snowflake" (the catalog Snowflake server holding
MERIDIAN_PROFILE_MCP) and "glean". If yours differ, set TOOLS_MERIDIAN_SERVER / TOOLS_GLEAN_SERVER
to the lower-case names Tools shows; `python lab/tools_oauth.py login <name>` checks one.
"""

from __future__ import annotations

import argparse
import asyncio
import os
import sys
import time
import uuid
import warnings
from pathlib import Path

# create_react_agent moved to langchain.agents.create_agent in LangGraph 1.0 and stays supported until
# 2.0; keeping it avoids adding the langchain package for one import.
warnings.filterwarnings("ignore", message="create_react_agent has been moved")

LAB = Path(__file__).resolve().parent
sys.path.insert(0, str(LAB))
env = LAB.parent / ".env"
if env.exists():
    for line in env.read_text().splitlines():
        if "=" in line and not line.startswith("#"):
            k, v = line.split("=", 1)
            os.environ.setdefault(k, v)

from langchain_anthropic import ChatAnthropic  # noqa: E402
from langchain_mcp_adapters.client import MultiServerMCPClient  # noqa: E402
from langgraph.prebuilt import create_react_agent  # noqa: E402

import tools_oauth  # noqa: E402
from agent_api import pat  # noqa: E402
from host_llm import HOST_MODEL, host_pat  # noqa: E402
from snowflake_mcp import account_host, mcp_server_url  # noqa: E402

DATABASE, SCHEMA, PROFILE_MCP = "CONTEXT_ORCH_DEMO", "AGENTS", "MERIDIAN_PROFILE_MCP"
MERIDIAN_TOOLS = os.environ.get("TOOLS_MERIDIAN_SERVER", "snowflake")
GLEAN_TOOLS = os.environ.get("TOOLS_GLEAN_SERVER", "glean")
# Tools exposes every Glean tool, including writes; this agent only searches and reads.
GLEAN_READ_TOOLS = {"search", "enterprise_search", "read_document", "chat"}
CLIENT_UA = "meridian-tools-agent/1.0 (langgraph)"

SYSTEM = """You are an assistant for Meridian Payments staff.
- For numbers about merchants, GMV, churn, pipeline, partners, products or accounts, call the Meridian
  tool with the user's question; it routes to the governed specialists and returns the answer.
- For playbooks, decisions and internal documents, use Glean if it is available: search first, then
  read the most relevant document, and name the documents you used.
Answer only from what the tools return. If a tool says the user is not entitled to something, say so
plainly and do not work around it."""

ROUTES = {
    "direct": {"servers": ("meridian_direct",),
               "prompts": ["How many at-risk merchants still had open pipeline in October 2026?",
                           "How many partner-sourced deals did we win in October 2026?"]},
    "tools": {"servers": ("meridian_tools", "glean"),
              "prompts": ["What does our CSM playbook say about at-risk merchants, and how many at-risk "
                          "merchants still had open pipeline in October 2026?"]},
    "glean": {"servers": ("glean",),
              "prompts": ["Search for our CSM playbook on at-risk merchants and summarize it in three bullets."]},
}


def host_model(host: str) -> ChatAnthropic:
    """Claude on Cortex's Messages endpoint; the SDK appends /v1/messages to the base URL."""
    token = host_pat()
    if not token:
        raise SystemExit("No PAT for the model call: run ./demo.sh setup (or ./demo.sh pat).")
    return ChatAnthropic(model=HOST_MODEL, base_url=f"https://{host}/api/v2/cortex", api_key="unused", max_tokens=4096,
                         default_headers={"Authorization": f"Bearer {token}",
                                          "X-Snowflake-Authorization-Token-Type": "PROGRAMMATIC_ACCESS_TOKEN"})


def connections(route: str, host: str, persona: str | None, traceparent: str) -> dict:
    hdr = {"traceparent": traceparent, "User-Agent": CLIENT_UA}
    out = {}
    for key in ROUTES[route]["servers"]:
        if key == "meridian_direct":
            out[key] = {"transport": "streamable_http", "timeout": 600,
                        "url": mcp_server_url(os.environ["SNOWFLAKE_ACCOUNT"], DATABASE, SCHEMA, PROFILE_MCP),
                        "headers": {**hdr, "Authorization": f"Bearer {pat(persona)}",
                                    "X-Snowflake-Authorization-Token-Type": "PROGRAMMATIC_ACCESS_TOKEN"}}
        else:
            # Same endpoint and OAuth flow as CoCo Desktop; the gateway rejects a PAT here.
            slug = MERIDIAN_TOOLS if key == "meridian_tools" else GLEAN_TOOLS
            out[key] = {"transport": "streamable_http", "timeout": 600, "url": tools_oauth.tools_url(host, slug),
                        "headers": hdr, "auth": tools_oauth.oauth_provider(host, slug)}
    return out


async def run(question: str, route: str = "direct", persona: str | None = None, verbose: bool = True) -> dict:
    if persona and route != "direct":
        raise SystemExit("--persona applies to --route direct; Tools runs as your own user and DEFAULT_ROLE.")
    say = print if verbose else (lambda *a, **k: None)
    host = account_host(os.environ["SNOWFLAKE_ACCOUNT"])
    trace_id = uuid.uuid4().hex
    conns = connections(route, host, persona, f"00-{trace_id}-{uuid.uuid4().hex[:16]}-01")
    mcp = MultiServerMCPClient(conns)
    tools = []
    for key, conn in conns.items():
        server_tools = await mcp.get_tools(server_name=key)
        if key == "glean":
            kept = [t for t in server_tools if t.name in GLEAN_READ_TOOLS]
            if not kept:
                raise SystemExit(f"No read-only Glean tools among {[t.name for t in server_tools]}; adjust GLEAN_READ_TOOLS.")
            server_tools = kept
        say(f"mcp     : {key} -> {conn['url']} ({'OAuth via Tools' if 'auth' in conn else 'PAT'})")
        tools += server_tools
    say(f"tools   : {[t.name for t in tools]}\ntrace_id: {trace_id}\n")
    agent = create_react_agent(model=host_model(host), tools=tools, prompt=SYSTEM)
    t0 = time.perf_counter()
    result = await agent.ainvoke({"messages": [{"role": "user", "content": question}]})
    calls = [tc["name"] for m in result["messages"] if m.type == "ai" for tc in (getattr(m, "tool_calls", None) or [])]
    answer = result["messages"][-1].content
    answer = answer if isinstance(answer, str) else "".join(p.get("text", "") for p in answer if isinstance(p, dict))
    out = {"trace_id": trace_id, "route": route, "tool_calls": calls, "answer": answer,
           "model_calls": sum(1 for m in result["messages"] if m.type == "ai"), "seconds": round(time.perf_counter() - t0, 1)}
    for c in calls:
        say(f"  -> {c}")
    say("\n" + answer)
    say(f"\n{out['model_calls']} model calls, {len(calls)} tool calls in {out['seconds']} s")
    if route != "direct":
        say(f"Find the gateway's record of these calls: step 4 of lab/tools_setup.sql, or the Tools Activity page (trace_id {trace_id}).")
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("question", nargs="?", default=None, help="defaults to the route's first vetted prompt")
    ap.add_argument("--route", choices=list(ROUTES), default="direct")
    ap.add_argument("--persona", default=None, choices=["EXEC", "CSM", "PARTNER_MGR"])
    a = ap.parse_args()
    asyncio.run(run(a.question or ROUTES[a.route]["prompts"][0], a.route, a.persona))


if __name__ == "__main__":
    main()
