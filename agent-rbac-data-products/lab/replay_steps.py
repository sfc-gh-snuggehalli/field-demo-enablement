"""Turn one agent run into replay steps for the report.

Shared by lab/record.py (recorded runs) and lab/live_server.py (live runs), so a
live run and its recording look the same. Everything a step shows comes from the
run itself: the request, the SSE events (warnings, tool calls, SQL, rows, answer)
and, once the run is over, query history.

The node and edge ids below are the ids of the architecture diagram in
report/app.js. Edge states: 1 = traversed, 2 = denied, 3 = dropped (warning).
"""
from __future__ import annotations

import re

NODES = {
    # Users and identity
    "users": "Basinview people", "idp": "Identity provider", "extapp": "External assistant app",
    "svcacct": "Shared service account",
    # Access surfaces
    "rest": "Agents REST API", "mcp": "Managed MCP server", "cowork": "Snowsight / CoWork",
    # Snowflake control plane
    "session": "Session and roles", "agent": "Cortex Agent", "precheck": "Tool access check",
    "sv_fin": "SV_FINANCE", "sv_ops": "SV_OPERATIONS", "sv_ref": "SV_ASSET_REFERENCE", "sv_core": "SV_CORE_DIRECT",
    "dp_fin": "Finance data product", "dp_ops": "Operations data product", "certified": "Certified reference",
    "core": "Governed core tables", "policies": "Row access and masking",
    # Observability
    "qh": "QUERY_HISTORY", "ah": "ACCESS_HISTORY", "usage": "Agent usage and traces",
}

EDGES = [
    "users_idp", "users_extapp", "idp_extapp", "users_cowork", "extapp_rest", "extapp_mcp", "extapp_svcacct",
    "svcacct_rest", "rest_session", "mcp_session", "cowork_session", "session_agent", "agent_precheck",
    "precheck_sv_fin", "precheck_sv_ops", "precheck_sv_ref", "precheck_sv_core",
    "sv_fin_dp_fin", "sv_ops_dp_ops", "sv_ref_certified", "sv_core_core",
    "dp_fin_core", "dp_ops_core", "certified_core", "core_policies",
    "policies_qh", "qh_ah",
]

TOOL_SV = {"finance_analyst": "sv_fin", "operations_analyst": "sv_ops", "asset_reference": "sv_ref", "core_analyst": "sv_core"}
SV_NODE = {
    "BASINVIEW_DP_FINANCE.ANALYTICS.SV_FINANCE": "sv_fin",
    "BASINVIEW_DP_OPERATIONS.ANALYTICS.SV_OPERATIONS": "sv_ops",
    "BASINVIEW_CERTIFIED.REFERENCE.SV_ASSET_REFERENCE": "sv_ref",
    "BASINVIEW_CORE.SEMANTIC.SV_CORE_DIRECT": "sv_core",
}
SV_DOWN = {"sv_fin": "dp_fin", "sv_ops": "dp_ops", "sv_ref": "certified", "sv_core": "core"}
AGENT_TOOLS = {
    "main": ["finance_analyst", "operations_analyst", "asset_reference"],
    "direct": ["core_analyst"],
    "assist": ["FINANCE_AGENT", "OPERATIONS_AGENT"],
}
AGENT_NAME = {"main": "FIELD_OPS_ASSISTANT", "direct": "FIELD_OPS_ASSISTANT_DIRECT", "assist": "BASINVIEW_ASSIST"}
TOOL_SV.update({"FINANCE_AGENT": "sv_fin", "OPERATIONS_AGENT": "sv_ops"})
DROPPED_RE = re.compile(r"TOOL_NOT_ACCESSIBLE:\s*([\w.]+)")


def dropped_tools(warnings: list[dict]) -> set[str]:
    """Tool (or routed subagent) names Snowflake dropped with warning 399569; subagents are reported by FQN."""
    return {m.group(1).split(".")[-1] for w in warnings or [] for m in [DROPPED_RE.search(w.get("message") or "")] if m}


def _e(a: str, b: str) -> str:
    return f"{a}_{b}"


def _short(text: str, n: int = 600) -> str:
    text = (text or "").strip()
    return text if len(text) <= n else text[: n - 1] + "…"


def _from_objects(sql: str) -> list[str]:
    """Fully qualified objects the generated SQL reads (FROM / JOIN targets)."""
    return sorted(set(re.findall(r"(?:FROM|JOIN)\s+(BASINVIEW_[A-Z_]+\.[A-Z_]+\.[A-Z_]+)", sql or "", re.I)))


def _basins(call: dict) -> list[str]:
    cols = [c.upper() for c in call.get("columns") or []]
    for name in ("BASIN", "PROD_BASIN", "WO_BASIN"):
        if name in cols:
            i = cols.index(name)
            return sorted({r[i] for r in call.get("rows") or [] if r[i]})
    return []


def _masked(call: dict) -> bool:
    cols = [c.upper() for c in call.get("columns") or []]
    idx = [i for i, c in enumerate(cols) if "COST" in c or "SPEND" in c or "RATE" in c]
    return bool(idx) and any(r[i] is None for r in call.get("rows") or [] for i in idx)


def _table(call: dict, limit: int = 8) -> dict:
    return {"columns": call.get("columns") or [], "rows": (call.get("rows") or [])[:limit]}


def facts(run: dict) -> dict:
    """What the expectation checks and the report need from a run."""
    s = run.get("summary") or {}
    sql_calls = s.get("sql_calls") or []
    dropped = sorted(dropped_tools(s.get("warnings")))
    ok_calls = [c for c in sql_calls if not c.get("error")]
    return {
        "http": run.get("status"),
        "dropped_tools": dropped,
        "sql_objects": sorted({o for c in sql_calls for o in _from_objects(c.get("sql"))}),
        "sql_denied": any(c.get("error_code") == "SQL_OBJECT_NOT_FOUND_OR_AUTH" or "not authorized" in (c.get("error") or "")
                          for c in sql_calls),
        "rows": any(c.get("rows") for c in ok_calls),
        "basins": sorted({b for c in ok_calls for b in _basins(c)}),
        "masked": any(_masked(c) for c in ok_calls),
        "answer": s.get("answer") or "",
        "roles": sorted({q.get("role_name") for q in run.get("history") or [] if q.get("role_name")}),
    }


def check(expect: dict, f: dict) -> list[dict]:
    """Compare a scenario's expect block with a run's facts. Each item: {what, ok, detail}."""
    out = []
    http = expect.get("http", 200)
    out.append({"what": f"HTTP {http}", "ok": f["http"] == http, "detail": f"got {f['http']}"})
    for t in expect.get("dropped_tools", []):
        out.append({"what": f"{t} dropped (399569)", "ok": t in f["dropped_tools"], "detail": ", ".join(f["dropped_tools"]) or "none"})
    for frag in expect.get("sql_from", []):
        out.append({"what": f"SQL reads {frag}", "ok": any(frag in o for o in f["sql_objects"]), "detail": ", ".join(f["sql_objects"]) or "no SQL"})
    if "sql_denied" in expect:
        out.append({"what": "SQL denied on privileges", "ok": f["sql_denied"] == expect["sql_denied"], "detail": str(f["sql_denied"])})
    if "rows" in expect:
        out.append({"what": "rows returned", "ok": f["rows"] == expect["rows"], "detail": str(f["rows"])})
    if "basins" in expect:
        out.append({"what": "basins " + "+".join(expect["basins"]), "ok": f["basins"] == sorted(expect["basins"]), "detail": "+".join(f["basins"]) or "none"})
    if "masked" in expect:
        out.append({"what": "cost masked", "ok": f["masked"] == expect["masked"], "detail": str(f["masked"])})
    if expect.get("answer_any"):
        hit = any(a.lower() in f["answer"].lower() for a in expect["answer_any"])
        out.append({"what": "answer names the missing data product", "ok": hit, "detail": _short(f["answer"], 120)})
    return out


def build_steps(sc: dict, persona: dict, run: dict, final: bool = True) -> list[dict]:
    """Steps for one run. `run` = {status, error?, summary, history?, access?, secondary_roles}.
    With final=False (live, still streaming) the answer and audit steps are left out."""
    s = run.get("summary") or {}
    via = sc.get("via", "rest")
    agent = sc.get("agent", "main")
    app_shared = persona["key"] == "app_svc"
    surface = "mcp" if via == "mcp" else "rest"
    asker = sc.get("asked_by_name") or persona["name"]
    steps: list[dict] = []

    # 1. The question
    who = f"{asker} · " + (sc.get("asked_by_title") or persona["title"])
    first_nodes = ["users", "idp", "extapp"] if (via == "mcp" or app_shared) else ["users"]
    steps.append({
        "a": "User", "t": f"{asker} asks a question",
        "d": ("In the external assistant app, after signing in to it with the company identity provider. " if (via == "mcp" or app_shared) else "")
             + f"The question goes to <b>{AGENT_NAME[agent]}</b>, the one agent every department shares.",
        "nodes": first_nodes,
        "edges": [[_e("users", "idp"), 1], [_e("idp", "extapp"), 1]] if len(first_nodes) > 1 else [],
        "chat": {"role": "user", "who": who, "text": sc["question"]},
    })

    # 2. Identity
    if app_shared:
        steps.append({
            "a": "External app", "t": "The app calls as its shared service account",
            "d": f"Instead of passing {asker}'s identity through, the app signs in as <b>{persona['user']}</b>. "
                 "Snowflake only ever sees the service account.",
            "nodes": ["extapp", "svcacct", "rest"], "edges": [[_e("extapp", "svcacct"), 2], [_e("svcacct", "rest"), 1]],
            "kv": [["Snowflake user", persona["user"]], ["Default role", persona["role"]],
                   ["Holds", "Finance + Operations North + Operations South"], ["Real asker", asker]],
            "warn": True,
        })
    else:
        steps.append({
            "a": "Identity", "t": "Signed in as the person",
            "d": "The request carries the person's own token. In this lab it is a key-pair JWT; in production the "
                 "external app passes the user's IdP token through (External OAuth). Either way Snowflake maps it to "
                 "the person's user and default role.",
            "nodes": ["users", "idp", surface] + (["extapp"] if via == "mcp" else []),
            "edges": [[_e("users", "idp"), 1]] + ([[_e("idp", "extapp"), 1], [_e("extapp", "mcp"), 1]] if via == "mcp" else []),
            "kv": [["LOGIN_NAME", persona["login"]], ["Snowflake user", persona["user"]], ["Default role", persona["role"]],
                   ["Token type", "KEYPAIR_JWT (lab) · OAUTH in production"],
                   ["Surface", "MCP tools/call field_ops_assistant" if via == "mcp" else f"POST agents/{AGENT_NAME[agent]}:run"]],
        })

    # 3. Rejected before anything runs
    if run.get("status") and run["status"] >= 400:
        steps.append({
            "a": "Snowflake", "t": f"Request rejected (HTTP {run['status']})",
            "d": "The role has no USAGE on the agent, so no model runs and no data is touched.",
            "nodes": [surface, "session", "agent"], "edges": [[_e(surface, "session"), 1], [_e("session", "agent"), 2]],
            "kv": [["Error", _short(run.get("error"), 260)]], "denied": True,
        })
        return steps

    # 4. Session roles
    sec = run.get("secondary_roles")
    steps.append({
        "a": "Snowflake", "t": "Session opens with the caller's roles",
        "d": "Every privilege check and policy in this run uses these roles."
             + (" Secondary roles are on, so every role granted to the user is active too." if sec == "all" else ""),
        "nodes": [surface, "session"], "edges": [[_e(surface, "session"), 1]],
        "kv": [["Primary role", persona["role"]],
               ["DEFAULT_SECONDARY_ROLES", "('ALL')" if sec == "all" else "()"]]
              + ([["Also active", "BASINVIEW_CORE_ANALYST"]] if sec == "all" else []),
        "warn": sec == "all",
    })

    # 5. Tool access check
    tools = AGENT_TOOLS[agent]
    dropped = dropped_tools(s.get("warnings"))
    profile = agent == "assist"
    if s.get("warnings") or s.get("tool_calls") or final:
        kept = [t for t in tools if t not in dropped]
        if via == "mcp" and not dropped:
            title, kv = "Tool access check", [["Over MCP", "the tool returns the final answer only; the same check runs "
                                                            "as for REST (see the REST run of this persona)"]]
        else:
            title = "Tool access check" + (f": {len(dropped)} dropped" if dropped else ": all tools available")
            kv = [["Available", ", ".join(kept) or "none"], ["Dropped", ", ".join(sorted(dropped)) or "none"]] \
                + [[f"Warning {w.get('code')}", _short(w.get("message"), 220)] for w in s.get("warnings", [])]
        steps.append({
            "a": "Cortex Agent", "t": title,
            "d": ("Before routing, Snowflake checks USAGE on each domain agent behind the profile's router for this "
                  "role. Domain agents the role can't use are removed and reported as warnings, so the router can "
                  "only send the question where this person is entitled.") if profile else
                 ("Before the model plans, Snowflake checks SELECT on each Analyst tool's semantic view for this role "
                  "(tool_not_accessible: accept). Tools the role can't use are removed and reported as warnings."),
            "nodes": ["session", "agent", "precheck"] + [TOOL_SV[t] for t in tools],
            "edges": [[_e("session", "agent"), 1], [_e("agent", "precheck"), 1]]
                     + [[_e("precheck", TOOL_SV[t]), 3 if t in dropped else 1] for t in tools],
            "kv": kv,
            "warn": bool(dropped),
        })

    # 5b. Profile routing
    for rt in s.get("routes") or []:
        sv = TOOL_SV.get((rt.get("agent") or "").split(".")[-1], "sv_ops")
        steps.append({
            "a": "Agent router", "t": f"Routed to the {rt.get('to')} domain agent",
            "d": "The profile's router hands the question to the domain agent. That agent runs as the same caller, "
                 "with its own Analyst tools.",
            "nodes": ["agent", "precheck", sv], "edges": [[_e("agent", "precheck"), 1], [_e("precheck", sv), 1]],
            "kv": [["Domain agent", rt.get("agent") or ""], ["Routed as", persona["user"] + " / " + persona["role"]]],
        })

    # 6. Each SQL the Analyst tool ran
    for c in s.get("sql_calls") or []:
        if c.get("status") is None and not c.get("sql") and not c.get("error"):
            continue  # still running
        sv = SV_NODE.get(c.get("semantic_view") or "") or TOOL_SV.get((c.get("input") or {}).get("semantic_model", ""), "sv_ops")
        down = SV_DOWN[sv]
        objs = _from_objects(c.get("sql"))
        if c.get("error"):
            steps.append({
                "a": "Cortex Analyst", "t": "SQL denied on the caller's privileges",
                "d": "The semantic view generated SQL against its base objects. That SQL runs as the caller, and the "
                     "caller has no grant on them. The agent is told not to substitute other data.",
                "nodes": ["precheck", sv, down], "edges": [[_e("precheck", sv), 1], [_e(sv, down), 2]],
                "code": {"label": f"SQL from {c.get('semantic_view')}", "text": (c.get("sql") or "").strip()},
                "kv": [["Reads", ", ".join(objs)], ["Error", _short(c.get("error"), 260)]], "denied": True,
            })
            continue
        path = [[_e("precheck", sv), 1], [_e(sv, down), 1]]
        nodes = ["precheck", sv, down]
        if down != "core":
            path.append([_e(down, "core"), 1]); nodes.append("core")
        path.append([_e("core", "policies"), 1]); nodes.append("policies")
        steps.append({
            "a": "Cortex Analyst", "t": f"SQL runs as {persona['role']}" + (" plus secondary roles" if sec == "all" else ""),
            "d": "The SQL shown to the user names the objects behind the semantic view"
                 + (": the department's data product views, not the core tables." if down in ("dp_fin", "dp_ops") else ".")
                 + " Snowflake expands secure views with their owner's rights and applies the core policies to the caller.",
            "nodes": nodes, "edges": path,
            "code": {"label": f"SQL from {c.get('semantic_view')}", "text": (c.get("sql") or "").strip()},
            "kv": [["Reads", ", ".join(objs)], ["Query id", c.get("query_id") or ""]],
        })
        basins, masked = _basins(c), _masked(c)
        steps.append({
            "a": "Policies", "t": "Policies evaluated on the caller's roles",
            "d": "Row access (IS_ROLE_IN_SESSION against an entitlement table) and tag-based masking run on the core "
                 "tables for every role active in this session.",
            "nodes": ["core", "policies"], "edges": [[_e("core", "policies"), 1]],
            "kv": [["Rows returned", str(len(c.get("rows") or []))], ["Basins in result", ", ".join(basins) or "n/a"],
                   ["Cost columns", "masked (null)" if masked else "visible"]],
            "table": _table(c), "warn": masked,
        })

    if not final:
        return steps

    # 7. Answer
    steps.append({
        "a": "Cortex Agent", "t": "Answer",
        "d": "The agent answers only from what its tools returned.",
        "nodes": ["agent", surface] + (["extapp"] if via == "mcp" or app_shared else ["users"]),
        "edges": [[_e(surface, "session"), 1], [_e("session", "agent"), 1]],
        "chat": {"role": "assistant", "who": "Field Ops Assistant", "text": _short(s.get("answer"), 1400)},
    })

    # 8. Audit
    hist = run.get("history") or []
    kv = [["Queries by agent", str(len(hist))],
          ["Recorded as user", persona["user"]],
          ["ROLE_NAME", ", ".join(sorted({h.get('role_name') for h in hist if h.get('role_name')})) or persona["role"]],
          ["AGENT_TYPE", ", ".join(sorted({h.get('agent_type') for h in hist if h.get('agent_type')})) or "CORTEX_AGENT"]]
    acc = run.get("access") or {}
    if acc.get("base_objects"):
        kv.append(["Base objects (ACCESS_HISTORY)", ", ".join(acc["base_objects"])])
    if acc.get("secondary_roles"):
        kv.append(["Secondary roles used", acc["secondary_roles"]])
    if app_shared:
        kv.append(["Who actually asked", f"{asker} (not recorded anywhere in Snowflake)"])
    steps.append({
        "a": "Observability", "t": "Every query is attributable",
        "d": "Query history records the user and role that ran each agent query; ACCESS_HISTORY records the base "
             "objects read through the views. Agent usage and traces sit alongside.",
        "nodes": ["policies", "qh", "ah", "usage"], "edges": [[_e("policies", "qh"), 1], [_e("qh", "ah"), 1]],
        "kv": kv, "warn": app_shared,
    })
    return steps


def trace(run: dict) -> list[list]:
    """Span rows [scope, name, start_ms, duration_ms] for the trace waterfall."""
    s = run.get("summary") or {}
    spans = [["request", f"HTTP {run.get('status')}", 0, max(run.get("elapsed_ms") or 0, 1)]]
    for w in s.get("warnings", []):
        spans.append(["denied", "tool_not_accessible", w.get("t") or 0, 40])
    for c in s.get("tool_calls", []):
        if c.get("t") is None:
            continue
        name = c.get("name") or c.get("type")
        scope = "denied" if c.get("error") else ("sql" if c.get("type") == "system_execute_sql" else "tool")
        spans.append([scope, name, c["t"], max((c.get("t_done") or c["t"]) - c["t"], 30)])
    return spans
