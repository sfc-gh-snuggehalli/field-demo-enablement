"""Shared helpers for calling Meridian agents over the Agent REST API with a PAT.

Personas: each persona user's PAT file comes from PERSONA_PAT_FILES (written by ./demo.sh setup).
REST runs authorize against the calling user's default role, which for persona users is the
persona role, so the profile, its subagents and Cortex Analyst all see that persona's grants.
"""
import json
import os
import time

import requests

DB, SCHEMA = "CONTEXT_ORCH_DEMO", "AGENTS"


def base_url():
    acct = os.environ["SNOWFLAKE_ACCOUNT"].lower().replace("_", "-")
    return f"https://{acct}.snowflakecomputing.com"


def persona_files():
    out = {}
    for part in os.environ.get("PERSONA_PAT_FILES", "").split(","):
        if "=" in part:
            k, v = part.split("=", 1)
            out[k.strip()] = v.strip()
    return out


def pat(persona=None):
    path = persona_files()[persona] if persona else os.environ["SNOWFLAKE_PAT_FILE"]
    with open(os.path.expanduser(path)) as f:
        return f.read().strip()


def run_agent(agent, messages, persona=None, version=None, timeout=600):
    """One :run, streamed, keeping only the final aggregated `response` event (the same object a
    non-streaming call returns). Streaming keeps long multi-route runs alive; non-streaming calls
    can end in a 504 stream timeout after about 50 s. Returns (response dict, latency ms).
    version = alias, e.g. P2_EXPLICIT. A timeout or network error comes back as {"error": ...} so a
    suite records it and moves on."""
    path = f"/api/v2/databases/{DB}/schemas/{SCHEMA}/agents/{agent}" + (f"/versions/{version}" if version else "") + ":run"
    headers = {"Authorization": f"Bearer {pat(persona)}", "X-Snowflake-Authorization-Token-Type": "PROGRAMMATIC_ACCESS_TOKEN",
               "Content-Type": "application/json", "Accept": "text/event-stream"}
    t0 = time.time()
    final, error, event = None, None, None
    try:
        with requests.post(base_url() + path, headers=headers, json={"messages": messages, "stream": True},
                           timeout=timeout, stream=True) as r:
            if r.status_code >= 400:
                return {"error": f"{r.status_code} {r.text[:500]}"}, int((time.time() - t0) * 1000)
            r.encoding = "utf-8"  # requests assumes ISO-8859-1 for text/event-stream
            for line in r.iter_lines(decode_unicode=True):
                if line.startswith("event:"):
                    event = line[6:].strip()
                elif line.startswith("data:") and event in ("response", "error"):
                    data = json.loads(line[5:].strip())
                    if event == "response":
                        final = data
                    else:
                        error = data.get("message") or json.dumps(data)[:500]
    except (requests.RequestException, ValueError) as e:
        return {"error": f"{type(e).__name__}: {e}"[:500]}, int((time.time() - t0) * 1000)
    ms = int((time.time() - t0) * 1000)
    if final is None:
        return {"error": error or "stream ended without a response event"}, ms
    return final, ms


def user(text):
    return {"role": "user", "content": [{"type": "text", "text": text}]}


def assistant(text):
    return {"role": "assistant", "content": [{"type": "text", "text": text}]}


def summarize(resp):
    """-> dict(text, routes [subagent FQNs], queries [router queries], skipped [warning messages])."""
    text, routes, queries, skipped = [], [], [], []
    for c in resp.get("content", []) or []:
        if c.get("type") == "text":
            text.append(c.get("text", ""))
        elif c.get("type") == "tool_use":
            tu = c.get("tool_use", c)
            if tu.get("name") == "agent_router" or tu.get("type") == "agent_router":
                routes.append(tu.get("input", {}).get("subagent_name"))
                queries.append(tu.get("input", {}).get("query"))
    for w in resp.get("warnings", []) or []:
        if "399569" in json.dumps(w):
            skipped.append(w.get("message", json.dumps(w))[:200])
    return dict(text="\n".join(text).strip(), routes=[r for r in routes if r], queries=[q for q in queries if q], skipped=skipped,
                error=resp.get("error"))
