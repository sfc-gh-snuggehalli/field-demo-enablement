"""Record every replay scenario from a real run and write report/data.js.

  ./demo.sh record --yes            all scenarios (each one calls the agent)
  ./demo.sh record --only omar-spend
  ./demo.sh record --enrich         add ACCESS_HISTORY base objects and secondary-role
                                    stats to an existing recording (ACCOUNT_USAGE lags
                                    up to about 3 hours; run it later)

Each scenario runs as its persona (key-pair JWT), then its `expect` block is
checked against what happened. The script exits non-zero if any check fails, so
the report never shows an outcome the account didn't produce. Raw runs are kept
in .logs/record/ for inspection. Nothing secret is written.
"""
from __future__ import annotations

import argparse
import json
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

import yaml

import basinview as bv
import replay_steps as rs

HERE = Path(__file__).resolve().parent
REPORT = bv.MODULE_DIR / "report" / "data.js"
RAW = bv.MODULE_DIR / ".logs" / "record"


def load_scenarios() -> dict:
    return yaml.safe_load((HERE / "scenarios.yaml").read_text())


def set_secondary_roles(user: str, mode: str) -> None:
    value = "('ALL')" if mode == "all" else "()"
    with bv.admin_conn() as c:
        c.cursor().execute("USE ROLE USERADMIN")
        c.cursor().execute(f"ALTER USER {user} SET DEFAULT_SECONDARY_ROLES = {value}")


def history_for(user: str, since_ms: int) -> list[dict]:
    with bv.admin_conn() as c:
        c.cursor().execute("USE ROLE ACCOUNTADMIN")
        for _ in range(6):  # INFORMATION_SCHEMA history can take a few seconds to show the last query
            rows = bv.query_history(c, user, since_ms)
            if rows:
                return rows
            time.sleep(5)
    return []


def run_scenario(sc: dict) -> dict:
    p = bv.PERSONAS[sc["persona"]]
    if sc.get("secondary_roles"):
        set_secondary_roles(p.user, sc["secondary_roles"])
    since = int(time.time() * 1000) - 5000
    try:
        if sc.get("via") == "mcp":
            r = bv.run_mcp(p, sc["question"], tool=sc.get("mcp_tool", bv.MCP_TOOL))
            summary = bv.summarize(agent_response=r["agent_response"]) if r.get("agent_response") else bv.summarize(events=[])
        else:
            r = bv.run_agent(p, sc["question"], agent=sc.get("agent", "main"))
            summary = bv.summarize(events=r["events"])
    finally:
        if sc.get("secondary_roles") == "all":
            set_secondary_roles(p.user, "none")
    run = {"status": r["status"], "error": r.get("error"), "elapsed_ms": r["elapsed_ms"], "summary": summary,
           "secondary_roles": sc.get("secondary_roles"), "events": r.get("events", [])}
    run["history"] = history_for(p.user, since) if r["status"] == 200 else []
    # Drop the query text from stored history (the SQL calls carry what the report shows).
    bv.fill_sql_from_history(summary, run["history"])
    for h in run["history"]:
        h.pop("query_text", None)
    return run


def persona_dict(key: str) -> dict:
    p = bv.PERSONAS[key]
    return {"key": p.key, "user": p.user, "login": p.login, "name": p.name, "title": p.title, "role": p.role}


def assemble(sc: dict, run: dict) -> dict:
    persona = persona_dict(sc["persona"])
    if sc.get("asked_by"):
        asker = bv.PERSONAS[sc["asked_by"]]
        sc = {**sc, "asked_by_name": asker.name, "asked_by_title": asker.title}
    f = rs.facts(run)
    checks = rs.check(sc.get("expect") or {}, f)
    return {
        "id": sc["id"], "group": sc["group"], "t": sc["title"], "s": sc["subtitle"], "outcome": sc["outcome"],
        "persona": persona, "via": sc.get("via", "rest"), "agent": rs.AGENT_NAME[sc.get("agent", "main")],
        "question": sc["question"], "lesson": sc.get("lesson", ""),
        "steps": rs.build_steps(sc, persona, run), "trace": rs.trace(run), "elapsed_ms": run["elapsed_ms"],
        "facts": {k: v for k, v in f.items() if k != "answer"}, "checks": checks,
        "passed": all(c["ok"] for c in checks),
        "query_ids": [c.get("query_id") for c in run["summary"].get("sql_calls", []) if c.get("query_id")],
    }


# ── Role model, read from the account ──────────────────────────────────────

def role_model() -> dict:
    """Role -> role and role -> database-role edges plus the object grants of each database role."""
    nodes, edges, grants = {}, [], {}
    with bv.admin_conn() as c:
        cur = c.cursor(bv.snowflake.connector.DictCursor)
        cur.execute("USE ROLE SECURITYADMIN")
        cur.execute("SHOW ROLES LIKE 'BASINVIEW%'")
        roles = [r["name"] for r in cur.fetchall()]
        for r in roles:
            nodes[r] = {"id": r, "kind": "role"}
            cur.execute(f"SHOW GRANTS TO ROLE {r}")
            for g in cur.fetchall():
                kind, name, priv = g["granted_on"], g["name"], g["privilege"]
                if kind == "ROLE" and priv == "USAGE":
                    edges.append({"from": name, "to": r})
                elif kind == "DATABASE_ROLE" and priv == "USAGE":
                    nodes.setdefault(name, {"id": name, "kind": "database_role"})
                    edges.append({"from": name, "to": r})
                elif priv in ("SELECT", "USAGE") and kind in ("SEMANTIC_VIEW", "CORTEX_AGENT", "MCP_SERVER", "WAREHOUSE", "TABLE", "VIEW"):
                    grants.setdefault(r, []).append(f"{priv} {kind.lower().replace('_', ' ')} {name}")
            cur.execute(f"SHOW GRANTS OF ROLE {r}")
            for g in cur.fetchall():
                if g["granted_to"] == "USER":
                    nodes.setdefault(g["grantee_name"], {"id": g["grantee_name"], "kind": "user"})
                    edges.append({"from": r, "to": g["grantee_name"]})
        for n in [k for k, v in nodes.items() if v["kind"] == "database_role"]:
            if n.startswith("SNOWFLAKE."):  # system database roles: summarize instead of listing every function
                grants[n] = [f"{n}: Cortex {'Agents' if 'AGENT' in n else 'Analyst'} API access"]
                continue
            cur.execute(f"SHOW GRANTS TO DATABASE ROLE {n}")
            grants[n] = sorted({f"{g['privilege']} {g['granted_on'].lower().replace('_', ' ')} {g['name']}"
                                for g in cur.fetchall() if g["privilege"] in ("SELECT", "USAGE")
                                and g["granted_on"] not in ("DATABASE", "SCHEMA")})
    return {"nodes": list(nodes.values()), "edges": edges, "grants": grants}


def write_report(doc: dict) -> None:
    REPORT.parent.mkdir(parents=True, exist_ok=True)
    REPORT.write_text("// Written by lab/record.py from a real run. Do not edit by hand.\nwindow.RECORDING = "
                      + json.dumps(doc, indent=1, default=str) + ";\n")


def read_report() -> dict:
    text = REPORT.read_text()
    return json.loads(text[text.index("=") + 1:].rstrip().rstrip(";"))


# ── Enrich from ACCOUNT_USAGE ──────────────────────────────────────────────

def enrich() -> int:
    doc = read_report()
    ids = [q for s in doc["scenarios"] for q in s.get("query_ids", [])]
    if not ids:
        print("No query ids in the recording.")
        return 1
    with bv.admin_conn() as c:
        cur = c.cursor(bv.snowflake.connector.DictCursor)
        cur.execute("USE ROLE ACCOUNTADMIN")
        cur.execute(f"""
            SELECT a.QUERY_ID,
                   ARRAY_AGG(DISTINCT b.value:objectName::STRING) AS BASE_OBJECTS,
                   ANY_VALUE(q.SECONDARY_ROLE_STATS) AS SECONDARY_ROLE_STATS
            FROM SNOWFLAKE.ACCOUNT_USAGE.ACCESS_HISTORY a,
                 LATERAL FLATTEN(input => a.BASE_OBJECTS_ACCESSED) b
            LEFT JOIN SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY q ON q.QUERY_ID = a.QUERY_ID
            WHERE a.QUERY_ID IN ({','.join(['%s'] * len(ids))})
            GROUP BY a.QUERY_ID""", ids)
        found = {r["QUERY_ID"]: r for r in cur.fetchall()}
    n = 0
    for s in doc["scenarios"]:
        objs = sorted({o for q in s.get("query_ids", []) if q in found for o in json.loads(found[q]["BASE_OBJECTS"])})
        sec = next((found[q]["SECONDARY_ROLE_STATS"] for q in s.get("query_ids", []) if q in found and found[q]["SECONDARY_ROLE_STATS"]), None)
        if not objs:
            continue
        n += 1
        audit = s["steps"][-1]
        audit["kv"] = [kv for kv in audit["kv"] if not kv[0].startswith(("Base objects", "Secondary roles used"))]
        audit["kv"].append(["Base objects (ACCESS_HISTORY)", ", ".join(objs)])
        if sec:
            roles = json.loads(sec).get("roles") if isinstance(sec, str) else (sec or {}).get("roles")
            if roles:
                audit["kv"].append(["Secondary roles used", roles])
        s["base_objects"] = objs
    doc["enriched_at"] = datetime.now(timezone.utc).isoformat(timespec="seconds")
    write_report(doc)
    print(f"Enriched {n} scenarios from ACCESS_HISTORY ({len(found)} of {len(ids)} queries visible yet).")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--only", action="append", help="scenario id (repeatable); merges into the existing recording")
    ap.add_argument("--enrich", action="store_true")
    ap.add_argument("--rebuild", action="store_true", help="rebuild report/data.js from .logs/record without calling the agent")
    a = ap.parse_args()
    if a.enrich:
        return enrich()

    spec = load_scenarios()
    chosen = [s for s in spec["scenarios"] if not a.only or s["id"] in a.only]
    if a.only and len(chosen) != len(a.only):
        print("Unknown scenario id(s):", set(a.only) - {s["id"] for s in chosen})
        return 2
    RAW.mkdir(parents=True, exist_ok=True)
    recorded = {}
    for sc in chosen:
        print(f"  {sc['id']:<22} {sc['persona']:<8} ", end="", flush=True)
        raw = RAW / f"{sc['id']}.json"
        if a.rebuild:
            run = json.loads(raw.read_text())
        else:
            run = run_scenario(sc)
            raw.write_text(json.dumps(run, indent=1, default=str))
        item = assemble(sc, run)
        recorded[sc["id"]] = item
        bad = [c for c in item["checks"] if not c["ok"]]
        print(f"{'PASS' if not bad else 'FAIL'}  {run['elapsed_ms'] / 1000:5.1f} s"
              + ("" if not bad else "  " + "; ".join(f"{c['what']} ({c['detail']})" for c in bad)))

    if a.only and REPORT.exists():
        doc = read_report()
        existing = {s["id"]: s for s in doc["scenarios"]}
        doc["groups"] = spec["groups"]
        doc["scenarios"] = [recorded.get(s["id"]) or existing[s["id"]] for s in spec["scenarios"]
                            if s["id"] in recorded or s["id"] in existing]
    else:
        doc = {"groups": spec["groups"], "scenarios": [recorded[s["id"]] for s in chosen]}
    print("  reading the role model from the account")
    doc["role_model"] = role_model()
    doc["nodes"] = rs.NODES
    doc["recorded_at"] = datetime.now(timezone.utc).isoformat(timespec="seconds")
    write_report(doc)
    passed = sum(1 for s in doc["scenarios"] if s["passed"])
    print(f"CHECK record: {'PASS' if passed == len(doc['scenarios']) else 'FAIL'} | {passed}/{len(doc['scenarios'])} scenarios match their expected outcome -> {REPORT.relative_to(bv.MODULE_DIR)}")
    return 0 if passed == len(doc["scenarios"]) else 1


if __name__ == "__main__":
    sys.exit(main())
