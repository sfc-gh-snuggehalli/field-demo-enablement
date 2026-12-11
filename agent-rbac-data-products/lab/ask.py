"""One question to the agent as a persona, over REST or MCP. Used by ./demo.sh ask.

  ./demo.sh ask omar "What was oil production by site in October 2026?"
  ./demo.sh ask fiona --via mcp "Maintenance spend by basin in Q3 2026?"
  ./demo.sh ask dana --agent direct "Average vendor contract rate?"
  ./demo.sh ask omar --json "..."   # full summary as JSON
"""
import argparse
import json
import sys

import basinview as bv


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("persona", choices=sorted(bv.PERSONAS))
    ap.add_argument("question")
    ap.add_argument("--via", choices=["rest", "mcp"], default="rest")
    ap.add_argument("--agent", choices=sorted(bv.AGENTS), default="main")
    ap.add_argument("--json", action="store_true")
    a = ap.parse_args()
    p = bv.PERSONAS[a.persona]
    if a.via == "mcp":
        r = bv.run_mcp(p, a.question)
        s = bv.summarize(agent_response=r["agent_response"]) if r.get("agent_response") else {}
    else:
        r = bv.run_agent(p, a.question, agent=a.agent)
        s = bv.summarize(events=r["events"])
    if a.json:
        print(json.dumps({"status": r["status"], "error": r.get("error"), "elapsed_ms": r["elapsed_ms"], **s}, indent=1, default=str))
        return 0
    print(f"{p.name} ({p.role}) via {a.via.upper()} -> HTTP {r['status']} in {r['elapsed_ms'] / 1000:.1f} s")
    if r.get("error"):
        print("ERROR:", r["error"][:600])
        return 1
    for w in s.get("warnings", []):
        print(f"WARNING {w['code']}: {w['message'][:300]}")
    for c in s.get("sql_calls", []):
        print(f"\nSQL ({c.get('semantic_view')}):\n{(c.get('sql') or '').strip()}")
        if c.get("error"):
            print("  ->", c["error"][:300])
        else:
            print(f"  -> {len(c.get('rows') or [])} rows")
    print("\nANSWER:\n" + s.get("answer", ""))
    return 0


if __name__ == "__main__":
    sys.exit(main())
