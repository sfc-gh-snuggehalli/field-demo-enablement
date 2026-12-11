"""The external assistant app's call into Snowflake: a token-passthrough relay.

An assistant app that already signs people in (for example with Microsoft Entra
ID) forwards the signed-in user's own access token to Snowflake. Snowflake
validates it against an External OAuth integration (lab/external_oauth.sql),
maps the upn claim to the user's LOGIN_NAME and runs the agent as that person.
The relay holds no Snowflake credential, so every grant and policy in this lab
applies to the person, and usage is attributed to them.

Two ways in, same agent, same governance:
  REST  POST /api/v2/databases/BASINVIEW_AI/schemas/AGENTS/agents/FIELD_OPS_ASSISTANT:run
  MCP   tools/call field_ops_assistant on .../mcp-servers/FIELD_OPS_MCP

Production (token from the user's session, never from the message body, never logged):
  USER_ACCESS_TOKEN=<token> python lab/external_app.py --via mcp "Maintenance spend by basin in Q3 2026?"

Lab (before an IdP is connected): sign in as a persona with a key-pair JWT, the
same request shape with token type KEYPAIR_JWT:
  python lab/external_app.py --as fiona --via rest "Maintenance spend by basin in Q3 2026?"
"""
import argparse
import os
import sys

import basinview as bv


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("question")
    ap.add_argument("--via", choices=["rest", "mcp"], default="mcp")
    ap.add_argument("--as", dest="persona", choices=sorted(bv.PERSONAS), help="lab only: sign in as a persona with a key pair")
    a = ap.parse_args()

    if a.persona:
        auth = bv.KeyPairAuth(bv.PERSONAS[a.persona]).headers()
    else:
        token = os.environ.get("USER_ACCESS_TOKEN")
        if not token:
            sys.exit("Set USER_ACCESS_TOKEN to the signed-in user's access token, or pass --as <persona> in the lab.")
        auth = {"Authorization": f"Bearer {token}", "X-Snowflake-Authorization-Token-Type": "OAUTH"}

    if a.via == "mcp":
        r = bv.run_mcp(None, a.question, auth=auth)
        s = bv.summarize(agent_response=r["agent_response"]) if r.get("agent_response") else {"answer": ""}
    else:
        r = bv.run_agent(None, a.question, auth=auth)
        s = bv.summarize(events=r["events"])
    if r.get("error"):
        # 401 390303: token invalid, expired or for another audience; 399513: no USAGE on the agent.
        sys.exit(f"HTTP {r['status']}: {r['error'][:500]}")
    for w in s.get("warnings", []):
        print(f"[warning {w['code']}] {w['message'][:200]}")
    print(s.get("answer", ""))
    return 0


if __name__ == "__main__":
    sys.exit(main())
