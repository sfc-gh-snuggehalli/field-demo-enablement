#!/usr/bin/env python3
"""Smoke test: both MCP servers and the Agent API, as every persona, against the grants in
lab/access.sql. No host model; one cheap question per persona. About 1-2 minutes.

Expected
  domain MCP   tools/list works for EXEC only (USAGE on MERIDIAN_DOMAIN_MCP); refused for the others
  profile MCP  tools/list lists ask_meridian for everyone; one ask_meridian call answers
  Agent API    MERIDIAN_PROFILE answers; specialists outside the persona's grants come back as
               399569 warnings: EXEC 0, CSM 2 (GTM, Partner 360), PARTNER_MGR 3 (GTM, Product 360,
               Account Journey)

    python lab/smoke.py      # exit 1 on any mismatch
"""
import os
import sys
from concurrent.futures import ThreadPoolExecutor

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from agent_api import pat, run_agent, summarize, user  # noqa: E402
from snowflake_mcp import PatAuth, SnowflakeMcpClient, mcp_server_url, parse_agent_result  # noqa: E402

QUESTION = "How many active merchants did we have in October 2026?"
EXPECT = {  # persona: (domain MCP allowed, skipped specialists)
    "EXEC": (True, 0),
    "CSM": (False, 2),
    "PARTNER_MGR": (False, 3),
}


def mcp(server, persona):
    url = mcp_server_url(os.environ["SNOWFLAKE_ACCOUNT"], "CONTEXT_ORCH_DEMO", "AGENTS", server)
    return SnowflakeMcpClient(url, PatAuth(pat(persona)), timeout=300)


def check(persona):
    domain_ok, skipped = EXPECT[persona]
    out = []
    try:
        tools, _ = mcp("MERIDIAN_DOMAIN_MCP", persona).list_tools()
        got = bool(tools)
    except Exception:
        got = False
    out.append((got == domain_ok, f"domain MCP tools/list {'allowed' if got else 'refused'} (expected {'allowed' if domain_ok else 'refused'})"))
    try:
        client = mcp("MERIDIAN_PROFILE_MCP", persona)
        names = [t["name"] for t in client.list_tools()[0]]
        result, _ = client.call_tool("ask_meridian", {"text": QUESTION})
        answer = parse_agent_result(result)["answer"]
        out.append(("ask_meridian" in names and bool(answer.strip()), f"profile MCP ask_meridian answered ({len(answer)} chars)"))
    except Exception as e:
        out.append((False, f"profile MCP failed: {str(e)[:160]}"))
    resp, ms = run_agent("MERIDIAN_PROFILE", [user(QUESTION)], persona=persona, version="P2_EXPLICIT")
    s = summarize(resp)
    out.append((not s["error"] and bool(s["text"]), f"Agent API answered in {ms / 1000:.1f} s" + (f" ({s['error'][:120]})" if s["error"] else "")))
    out.append((len(s["skipped"]) == skipped, f"{len(s['skipped'])} specialists skipped by grants (expected {skipped})"))
    return persona, out


def main():
    with ThreadPoolExecutor(len(EXPECT)) as pool:
        results = list(pool.map(check, EXPECT))
    failed = 0
    for persona, rows in results:
        for ok, msg in rows:
            failed += not ok
            print(f"{'PASS' if ok else 'FAIL'}  {persona:<11} {msg}")
    print(f"\n{'all checks passed' if not failed else f'{failed} check(s) failed'}")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
