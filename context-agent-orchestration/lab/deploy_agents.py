#!/usr/bin/env python3
"""Deploy the versioned agents: the wide V0 semantic view, MERCHANT_INTELLIGENCE_AGENT (one version
per context layer) and MERIDIAN_PROFILE (P1_THIN and P2_EXPLICIT).

    python lab/deploy_agents.py                 # everything
    python lab/deploy_agents.py --steps mi      # after the ontology or Sense context becomes available
    python lab/deploy_agents.py --steps profile
    python lab/deploy_agents.py --recreate      # drop history and rebuild from VERSION$1

A new agent is created from the first spec on an SSE stage, its first version is committed and the
duplicate dropped, the remaining specs are added as versions, and every version gets an alias.
An agent that already exists is updated in place, so its evaluation runs, Observability traces and
grants survive a redeploy: an alias whose spec is unchanged is left alone, a changed spec becomes a
new version and the alias moves to it (the old version stays, unaliased, for rollback). V2 needs the
Business Ontology domain (lab/ontology.sql); V3 needs a Cortex Sense context (lab/sense). When either
is missing that version is skipped and V4 is built without the missing tool. ./demo.sh agents
re-runs lab/access.sql afterwards, which a --recreate needs because CREATE OR REPLACE drops grants.
"""
import argparse
import json
import os
import shutil
import sys
import tempfile

import yaml

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sf import DB, LAB, Sf, render  # noqa: E402

SPECS = os.path.join(LAB, "agents", "specs")
STAGE = f"@{DB}.EVALS.SPECS"
MI = f"{DB}.AGENTS.MERCHANT_INTELLIGENCE_AGENT"
PROFILE = f"{DB}.AGENTS.MERIDIAN_PROFILE"
MI_VERSIONS = [("V0_WIDE_SV", "mi_v0_wide_sv"), ("V1_GOVERNED_SV", "mi_v1_governed_sv"), ("V2_ONTOLOGY", "mi_v2_ontology"),
               ("V3_SENSE", "mi_v3_sense"), ("V4_INSTRUCTIONS", "mi_v4_instructions")]
PROFILE_VERSIONS = [("P1_THIN", "profile_p1_thin"), ("P2_EXPLICIT", "profile_p2_explicit")]
ONTOLOGY_DOMAIN, ONTOLOGY_TERM = "Meridian Metrics", "Active Merchant"
SENSE_CONTEXT = (DB, "SENSE", "MERIDIAN")
ONTOLOGY_SENTENCES = ("Before you query any business metric", "If the business_ontology search does not return")
SENSE_SENTENCES = ("If a question needs data the semantic view does not model",)
SCALAR = {"NUMBER", "FLOAT", "TEXT", "BOOLEAN", "DATE", "TIMESTAMP_LTZ", "TIMESTAMP_NTZ", "TIMESTAMP_TZ"}
NUMERIC = {"NUMBER", "FLOAT"}
PKS = {"DIM_ACCOUNT": "ACCOUNT_ID", "DIM_MONTH": "MONTH_START", "DIM_PARTNER": "PARTNER_ID", "DIM_CAMPAIGN": "CAMPAIGN_ID"}


# ---------------------------------------------------------------- wide V0 semantic view

def step_wide_sv(c):
    """SV_MERIDIAN_ALL_TABLES: every CORE and RAW table and column, uncurated. Generated from
    INFORMATION_SCHEMA so it always mirrors what is in the database (~300 columns)."""
    print("• SV_MERIDIAN_ALL_TABLES (V0 anti-pattern)")
    cols = c.q(f"""SELECT TABLE_SCHEMA, TABLE_NAME, COLUMN_NAME, DATA_TYPE FROM {DB}.INFORMATION_SCHEMA.COLUMNS
                   WHERE TABLE_SCHEMA IN ('CORE', 'RAW') ORDER BY TABLE_SCHEMA, TABLE_NAME, ORDINAL_POSITION""")
    tables = {}
    for r in cols:
        tables.setdefault((r["TABLE_SCHEMA"], r["TABLE_NAME"]), []).append((r["COLUMN_NAME"], r["DATA_TYPE"]))
    alias = {k: (k[1] if k[0] == "CORE" else "RAW_" + k[1]).lower() for k in tables}
    tdefs, rels, facts, dims = [], [], [], []
    for k, cs in tables.items():
        pk = PKS.get(k[1]) if k[0] == "CORE" else None
        tdefs.append(f"    {alias[k]} AS {DB}.{k[0]}.{k[1]}" + (f" PRIMARY KEY ({pk})" if pk else ""))
        names = {n for n, _ in cs}
        if k[1] != "DIM_ACCOUNT" and "ACCOUNT_ID" in names:
            rels.append(f"    r_{alias[k]}_acct AS {alias[k]} (ACCOUNT_ID) REFERENCES dim_account")
        for n, t in cs:
            if t not in SCALAR:
                continue
            entry = f"    {alias[k]}.{alias[k]}_{n.lower()} AS {n}"
            (facts if t in NUMERIC and not n.endswith("_ID") else dims).append(entry)
    metrics = ["    raw_gmv_snapshot_draft.gmv_total AS SUM(raw_gmv_snapshot_draft.raw_gmv_snapshot_draft_gmv)",
               "    fct_merchant_monthly.gross_gmv_total AS SUM(fct_merchant_monthly.fct_merchant_monthly_gross_gmv_usd)",
               "    fct_merchant_monthly.merchants AS COUNT(DISTINCT fct_merchant_monthly.fct_merchant_monthly_account_id)"]
    ddl = (f"CREATE OR REPLACE SEMANTIC VIEW {DB}.SEMANTIC.SV_MERIDIAN_ALL_TABLES\n  TABLES (\n" + ",\n".join(tdefs) +
           "\n  )\n  RELATIONSHIPS (\n" + ",\n".join(rels) + "\n  )\n  FACTS (\n" + ",\n".join(facts) +
           "\n  )\n  DIMENSIONS (\n" + ",\n".join(dims) + "\n  )\n  METRICS (\n" + ",\n".join(metrics) +
           "\n  )\n  COMMENT = 'Every Meridian table and column, auto-generated, no curation (V0 anti-pattern)'")
    c.q(ddl)
    for r in ["CONTEXT_ORCH_EXEC", "CONTEXT_ORCH_CSM", "CONTEXT_ORCH_PARTNER_MGR", "CONTEXT_ORCH_EVAL_ROLE"]:
        c.q(f"GRANT SELECT ON SEMANTIC VIEW {DB}.SEMANTIC.SV_MERIDIAN_ALL_TABLES TO ROLE {r}", check=False)
    print(f"    {len(tdefs)} tables, {len(facts) + len(dims)} columns")


# ---------------------------------------------------------------- availability checks

def ontology_ready(c):
    t = c.scalar(f"SELECT SYSTEM$GET_ONTOLOGY_TERM('{ONTOLOGY_DOMAIN}.{ONTOLOGY_TERM}')", check=False)
    if isinstance(t, dict) or not t:
        return False
    try:
        return json.loads(t).get("status") == "ACTIVE"
    except ValueError:
        return False


def sense_ready(c):
    r = c.scalar("""SELECT SYSTEM$CORTEX_AGENT_CORTEX_CONTEXT_BUILDER('{"action":"list-contexts"}')""", check=False)
    if isinstance(r, dict) or not r:
        return False
    try:
        ctxs = json.loads(r).get("response_structured", {}).get("cortex_contexts", [])
    except ValueError:
        return False
    return any((x.get("database_name"), x.get("schema_name"), x.get("name")) == SENSE_CONTEXT for x in ctxs)


def strip_tool(spec, tool_type, sentences):
    """Removes a tool (by type), its tool_resources entry and the instruction sentences that mention it."""
    names = [t["tool_spec"]["name"] for t in spec["tools"] if t["tool_spec"]["type"] == tool_type]
    spec["tools"] = [t for t in spec["tools"] if t["tool_spec"]["type"] != tool_type]
    for n in names:
        spec.get("tool_resources", {}).pop(n, None)
    orch = spec["instructions"]["orchestration"]
    spec["instructions"]["orchestration"] = " ".join(s for s in orch.split(". ") if not s.strip().startswith(sentences)).strip()
    return spec


# ---------------------------------------------------------------- versioned agents

def load_spec(d):
    with open(os.path.join(SPECS, d, "agent_spec.yaml")) as f:
        return yaml.safe_load(render(f.read()))


def stage_spec(c, d, spec):
    tmp = tempfile.mkdtemp()
    with open(os.path.join(tmp, "agent_spec.yaml"), "w") as f:
        json.dump(spec, f, indent=2)  # JSON is valid YAML
    c.q(f"PUT 'file://{os.path.join(tmp, 'agent_spec.yaml')}' '{STAGE}/{d}/' AUTO_COMPRESS=FALSE OVERWRITE=TRUE")
    shutil.rmtree(tmp)


def versions(c, fqn):
    return c.q(f"SHOW VERSIONS IN AGENT {fqn}")


def latest_version(c, fqn):
    named = [r["name"] for r in versions(c, fqn) if str(r["name"]).upper().startswith("VERSION$")]
    return max(named, key=lambda n: int(n.split("$")[1]))


def agent_exists(c, fqn):
    db, schema, name = fqn.split(".")
    return bool(c.q(f"SHOW AGENTS LIKE '{name}' IN SCHEMA {db}.{schema}"))


def set_default(c, fqn, default_alias):
    for r in versions(c, fqn):
        if str(r.get("alias") or "").upper() == default_alias:
            c.q(f"ALTER AGENT {fqn} SET DEFAULT_VERSION = '{r['name']}'")
            print(f"    default version: {r['name']} ({default_alias})")


def create_versioned(c, fqn, plan, comment, display_name, default_alias):
    """First spec creates the agent (VERSION$1); the rest are added as versions."""
    first_alias, first_dir, _ = plan[0]
    c.q(f"CREATE OR REPLACE AGENT {fqn} COMMENT = '{comment}' PROFILE = '{{\"display_name\": \"{display_name}\"}}' "
        f"FROM {STAGE}/{first_dir}/")
    # CREATE makes VERSION$1 plus a LIVE copy; ADD VERSION FROM fails while LIVE exists, so commit it away.
    c.q(f"ALTER AGENT {fqn} COMMIT COMMENT = 'duplicate of VERSION$1'")
    dup = latest_version(c, fqn)
    c.q(f"ALTER AGENT {fqn} MODIFY VERSION VERSION$1 SET ALIAS = {first_alias}")
    c.q(f"ALTER AGENT {fqn} MODIFY VERSION VERSION$1 SET COMMENT = '{first_alias}'")
    print(f"    VERSION$1 -> {first_alias}")
    for alias, d, _ in plan[1:]:
        c.q(f"ALTER AGENT {fqn} ADD VERSION FROM {STAGE}/{d}/ COMMENT = '{alias}'")
        v = latest_version(c, fqn)
        c.q(f"ALTER AGENT {fqn} MODIFY VERSION {v} SET ALIAS = {alias}")
        print(f"    {v} -> {alias}")
    set_default(c, fqn, default_alias)
    # The duplicate is the default until set_default moves it, and the default cannot be dropped.
    if dup != "VERSION$1":
        c.q(f"ALTER AGENT {fqn} DROP VERSION {dup}")


def update_versioned(c, fqn, plan, comment, display_name, default_alias):
    """Keeps the agent object, so its evaluation runs, traces and grants survive. Only changed specs
    become new versions; the alias moves and the old version is kept for rollback."""
    c.q(f"ALTER AGENT {fqn} SET COMMENT = '{comment}', PROFILE = '{{\"display_name\": \"{display_name}\"}}'")
    current = {str(r["alias"]).upper(): r for r in versions(c, fqn) if r.get("alias")}
    for alias, d, spec in plan:
        old = current.get(alias)
        if old and json.loads(old["agent_spec"]) == spec:
            print(f"    {old['name']} -> {alias} (unchanged)")
            continue
        # SHOW VERSIONS lists LIVE with an empty name; only its spec path says so.
        live = any(str(r.get("spec_file_path") or "").rstrip("/").endswith("/versions/live") for r in versions(c, fqn))
        if live:
            # A Snowsight edit leaves a LIVE draft, which blocks ADD VERSION FROM; the repo spec wins.
            c.q(f"ALTER AGENT {fqn} MODIFY LIVE VERSION SET SPECIFICATION = $${json.dumps(spec)}$$")
            c.q(f"ALTER AGENT {fqn} COMMIT COMMENT = '{alias}'")
        else:
            c.q(f"ALTER AGENT {fqn} ADD VERSION FROM {STAGE}/{d}/ COMMENT = '{alias}'")
        v = latest_version(c, fqn)
        c.q(f"ALTER AGENT {fqn} MODIFY VERSION {v} SET ALIAS = {alias}")
        if old:
            c.q(f"ALTER AGENT {fqn} MODIFY VERSION {old['name']} SET COMMENT = '{alias} (superseded by {v})'")
        print(f"    {v} -> {alias}" + (f" (was {old['name']})" if old else " (new)"))
    set_default(c, fqn, default_alias)


def deploy_versioned(c, fqn, plan, comment, display_name, default_alias, recreate=False):
    """plan: [(alias, spec_dir, spec_dict)]."""
    for _, d, spec in plan:
        stage_spec(c, d, spec)
    if recreate or not agent_exists(c, fqn):
        create_versioned(c, fqn, plan, comment, display_name, default_alias)
    else:
        update_versioned(c, fqn, plan, comment, display_name, default_alias)


def step_mi(c, recreate=False):
    print("• MERCHANT_INTELLIGENCE_AGENT")
    has_ont, has_sense = ontology_ready(c), sense_ready(c)
    print(f"    business ontology: {'yes' if has_ont else 'no (run ./demo.sh ontology)'}   "
          f"cortex sense context: {'yes' if has_sense else 'no (gated; see lab/sense/README.md)'}")
    plan = []
    for alias, d in MI_VERSIONS:
        if alias == "V2_ONTOLOGY" and not has_ont:
            continue
        if alias == "V3_SENSE" and not has_sense:
            continue
        spec = load_spec(d)
        if alias in ("V3_SENSE", "V4_INSTRUCTIONS"):
            if not has_sense:
                spec = strip_tool(spec, "cortex_sense", SENSE_SENTENCES)
            if not has_ont:
                spec = strip_tool(spec, "snowscope_search", ONTOLOGY_SENTENCES)
                if not has_sense:
                    spec.pop("experimental", None)
        plan.append((alias, d, spec))
    deploy_versioned(c, MI, plan, "Meridian Merchant Intelligence: one tagged version per context layer",
                     "Merchant Intelligence", "V4_INSTRUCTIONS", recreate)
    skipped = [a for a, _ in MI_VERSIONS if a not in [p[0] for p in plan]]
    if skipped:
        print(f"    skipped {', '.join(skipped)}; rerun ./demo.sh agents once the feature is available.")


def step_profile(c, recreate=False):
    print("• MERIDIAN_PROFILE")
    plan = [(alias, d, load_spec(d)) for alias, d in PROFILE_VERSIONS]
    for _, _, spec in plan:
        subs = spec["tool_resources"]["router"]["subagents"]
        # One incomplete entry silently drops the whole list, so check every field here.
        bad = [s.get("name") for s in subs if not all(s.get(k) for k in ("name", "display_name", "description", "source"))
               or s["source"].get("fqn") != s["name"]]
        if bad:
            sys.exit(f"profile subagent entries incomplete: {bad}")
    deploy_versioned(c, PROFILE, plan, "Meridian Assist profile: routes to the five Meridian specialists",
                     "Meridian Assist", "P2_EXPLICIT", recreate)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--steps", default="wide_sv,mi,profile", help="comma-separated subset of wide_sv,mi,profile")
    p.add_argument("--recreate", action="store_true",
                   help="CREATE OR REPLACE the agents (drops evaluation runs, traces and grants)")
    p.add_argument("-c", "--connection", default=None)
    a = p.parse_args()
    c = Sf(a.connection)
    steps = a.steps.split(",")
    if "wide_sv" in steps:
        step_wide_sv(c)
    if "mi" in steps:
        step_mi(c, a.recreate)
    if "profile" in steps:
        step_profile(c, a.recreate)
    print("\nDone. Re-apply grants and MCP servers: ./demo.sh agents does this (lab/access.sql).")


if __name__ == "__main__":
    main()
